-- Shim: nvim-treesitter master's query predicates and directives on Neovim 0.12+.
--
-- master registers its handlers (set-lang-from-info-string!, set-lang-from-mimetype!,
-- downcase!, kind-eq?, is?, nth?, make-range!) with `{ all = false }` and reads
-- `match[id]` as one TSNode. Neovim 0.10/0.11 honoured `all = false`. From 0.12 the
-- option is gone (news-0.12.txt), so every handler gets `TSNode[]` and
-- get_node_text(list) fails with "attempt to call method 'range' (a nil value)".
-- Markdown fences, <script type=...> in HTML and bash/ruby/hcl/php heredocs break.
--
-- Fix: run master's query_predicates.lua a second time with a `require` that hands
-- it a proxy of vim.treesitter.query. The proxy re-registers each handler with
-- `force = true`, wrapped so that a list-valued capture reads as its last node. That
-- is what `all = false` did in Neovim 0.10-0.11. The plugin checkout is not edited.
--
-- Not needed on Neovim < 0.12: setup() returns before it does anything. On 0.12+
-- the wrapper still passes a single TSNode through unchanged, so a runtime that
-- passes nodes is not affected.
local M = {}

M.wrapped = {}

-- A read-only view of a match in which `view[id]` is one TSNode (the last one).
local function last_node_view(match)
  return setmetatable({}, {
    __index = function(_, id)
      local v = match[id]
      if type(v) == "table" then
        return v[#v]
      end
      return v
    end,
  })
end

local function wrap(handler)
  return function(match, ...)
    return handler(last_node_view(match), ...)
  end
end

local function forced(opts)
  if type(opts) == "table" then
    return vim.tbl_extend("force", opts, { force = true })
  end
  return { force = true }
end

function M.setup()
  if vim.fn.has "nvim-0.12" == 0 then
    return
  end

  local path = vim.api.nvim_get_runtime_file("lua/nvim-treesitter/query_predicates.lua", false)[1]
  if not path then
    return
  end

  -- Register the originals first, so that the wrapped ones replace them.
  require "nvim-treesitter.query_predicates"

  local query = require "vim.treesitter.query"
  local proxy = setmetatable({
    add_predicate = function(name, handler, opts)
      M.wrapped[#M.wrapped + 1] = name
      query.add_predicate(name, wrap(handler), forced(opts))
    end,
    add_directive = function(name, handler, opts)
      M.wrapped[#M.wrapped + 1] = name
      query.add_directive(name, wrap(handler), forced(opts))
    end,
  }, { __index = query })

  local env = setmetatable({
    require = function(name)
      if name == "vim.treesitter.query" then
        return proxy
      end
      return require(name)
    end,
  }, { __index = _G })

  local chunk = assert(loadfile(path))
  setfenv(chunk, env)
  chunk()
end

return M
