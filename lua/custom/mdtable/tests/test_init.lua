-- Init path tests: the first render of a file opened through FileType with
-- render-markdown loaded (it sets 'conceallevel'/'concealcursor' later, in a
-- scheduled update), option changes, render-markdown's render callback,
-- error recovery, a missing parser and the version guard.
-- The render-markdown cases run in a child nvim with a UI (tests/uidriver.lua)
-- and load the real plugin from stdpath("data")/lazy (MDTABLE_RM overrides);
-- without it they print SKIP and count as neither pass nor fail.
local here = vim.fn.fnamemodify(_G.arg[0], ":p:h")
local H = dofile(here .. "/helpers.lua")
local D = dofile(here .. "/uidriver.lua")
local api = vim.api
local ONLY = os.getenv("ONLY")
D.timeout_ms = 20000

local function lazy_dir(name)
  local d = vim.fn.stdpath("data") .. "/lazy/" .. name
  return vim.fn.isdirectory(d) == 1 and d or nil
end
local RM = os.getenv("MDTABLE_RM")
if RM then RM = vim.fn.isdirectory(RM) == 1 and RM or nil else RM = lazy_dir("render-markdown.nvim") end
local MINI = lazy_dir("mini.icons")

local function want(name) return not ONLY or name:find(ONLY, 1, true) end

-- the render-markdown spec of lua/custom/plugins.lua
local function rm_spec()
  for _, p in ipairs(dofile(H.cfg .. "/lua/custom/plugins.lua")) do
    if p[1] == "MeanderingProgrammer/render-markdown.nvim" then return p end
  end
end

-- Child: the config's FileType autocmd (lua/custom/init.lua) first, then
-- render-markdown loaded as lazy.nvim does (plugin/ file, then setup(opts)),
-- so its FileType handler runs after mdtable's. Options stay at their
-- global defaults.
local CHILD_SETUP = [[
local here, rm, mini = ...
_G.S = dofile(here .. "/screen.lua")
vim.o.laststatus, vim.o.showtabline, vim.o.cmdheight = 0, 0, 1
vim.o.ruler, vim.o.showmode, vim.o.shortmess, vim.o.more = false, false, "aoOstTWIcCF", false
-- the config's gutter (lua/core/init.lua): with signcolumn=auto the heading
-- signs render-markdown places later widen it after every render
vim.o.number, vim.o.numberwidth, vim.o.signcolumn = true, 2, "yes"
vim.api.nvim_create_autocmd("FileType", {
  group = vim.api.nvim_create_augroup("JgMdTable", { clear = true }),
  pattern = { "markdown", "markdown.mdx" },
  callback = function(ev) require("custom.mdtable").attach(ev.buf) end,
})
_G.M = require("custom.mdtable")
-- count the hook's calls (the spec reaches M.refresh through package.loaded)
_G.NREF, _G.NRM = 0, 0
local orig = M.refresh
if orig then M.refresh = function(...) NREF = NREF + 1; return orig(...) end end
if mini then vim.opt.rtp:append(mini); require("mini.icons").setup({}) end
vim.opt.rtp:append(rm)
vim.cmd("runtime! plugin/render-markdown.lua")
local spec
for _, p in ipairs(dofile(S.H.cfg .. "/lua/custom/plugins.lua")) do
  if p[1] == "MeanderingProgrammer/render-markdown.nvim" then spec = p end
end
local opts = vim.deepcopy(spec.opts)
opts.on = opts.on or {}
local r = opts.on.render
-- (N_AT_RM: mdtable's renders up to render-markdown's first display, its
-- window options set included)
opts.on.render = function(ctx) NRM = NRM + 1; _G.N_AT_RM = _G.N_AT_RM or M.stats.n; if r then r(ctx) end end
require("render-markdown").setup(opts)
]]

-- o.preset: 'conceallevel'/'concealcursor' set (globally) before the file is
-- opened, the control. o.args: { "+N", file } on the command line (startup
-- path; the setup runs from --cmd).
local function child(W, Hh, o)
  o = o or {}
  local preset = o.preset and "\nvim.o.conceallevel, vim.o.concealcursor = 3, 'nvic'" or ""
  if o.args then
    local f = vim.fn.tempname() .. ".lua"
    vim.fn.writefile(vim.split(("assert(loadstring(%q))(%q, %q, %s)%s"):format(CHILD_SETUP, here, RM,
      MINI and ("%q"):format(MINI) or "nil", preset), "\n"), f)
    D.args = { "--embed", "--clean", "--cmd", "luafile " .. f, o.args[1], o.args[2] }
  end
  local ok, c = pcall(D.start, W, Hh + 1)
  D.args = nil
  if not ok then error(c, 0) end
  if not o.args then c.lua(CHILD_SETUP .. preset, here, RM, MINI) end
  local t = { c = c }
  function t.lua(code, ...) return c.lua(code, ...) end
  -- let render-markdown's scheduled update run, then redraw
  function t.settle(ms)
    c.lua("vim.wait(...)", ms or 400)
    c.request("nvim_input", "<Ignore>")
    c.lua("return 1")
  end
  -- what a render left: the screen, the below-block budgets, the view, the
  -- cursor's screen row, the sticky header float's height, and whether the
  -- cursor is on a table row (row) drawn as a grid that fits (grid: not a
  -- tall / virtual row)
  function t.snap()
    return c.lua([[
      local ws = M._ws(0)
      local m = M._last_model(0)
      local v = vim.fn.winsaveview()
      local f = require("custom.mdtable.header")._floats[vim.api.nvim_get_current_win()]
      return { screen = S.screen(0), bkeep = ws and ws.bkeep, view = { v.topline, v.topfill }, lnum = v.lnum,
        wsview = ws and ws.view and { ws.view.topline, ws.view.topfill },
        cl = vim.wo.conceallevel, cc = vim.wo.concealcursor, n = M.stats.n, winline = vim.fn.winline(),
        h = vim.api.nvim_win_get_height(0), row = (m and m.active) ~= nil, grid = (m and m.cursor) ~= nil,
        need = m and m.cursor and M.grid({ tbl = m.cursor.tbl, lay = m.cursor.lay }).count[m.cursor.r],
        last = m and m.cursor and m.cursor.r == #m.cursor.tbl.rows,
        fh = f and vim.api.nvim_win_is_valid(f.win) and vim.api.nvim_win_get_height(f.win) or 0 }
    ]])
  end
  -- a forced render at the view the window has (nofit: it does not move it)
  function t.forced_here()
    c.lua("M.render(0, { force = true, nofit = true })")
    c.request("nvim_input", "<Ignore>")
    c.lua("return 1")
    return t.snap()
  end
  function t.edit(pos, file)
    c.request("nvim_input", ":edit " .. pos .. " " .. vim.fn.fnameescape(file):gsub("<", "<lt>") .. "<CR>")
  end
  function t.stop() c.stop() end
  return t
end

local function skip(name)
  if RM then return false end
  print("SKIP " .. name .. ": render-markdown.nvim not found (" .. (os.getenv("MDTABLE_RM") or
    (vim.fn.stdpath("data") .. "/lazy/render-markdown.nvim")) .. "; set MDTABLE_RM)")
  return true
end

local function ucase(name, W, Hh, fn)
  if not want(name) or skip(name) then return end
  H.run(name, function()
    local t = child(W, Hh)
    local ok, err = xpcall(fn, debug.traceback, t)
    t.stop()
    if not ok then error(err, 0) end
  end)
end

local function dump(s)
  local d = {}
  for i, l in ipairs(s.screen) do d[#d + 1] = ("%2d|%s"):format(i, l) end
  return table.concat(d, "\n")
end

local function same(label, a, b, bname)
  if not vim.deep_equal(a.screen, b.screen) or not vim.deep_equal(a.view, b.view) then
    error(("%s: screen or view differs\n-- tested (cl %s cc %q, view %s):\n%s\n-- %s (cl %s cc %q, view %s):\n%s"):format(label,
      a.cl, a.cc, vim.inspect(a.view), dump(a), bname, b.cl, b.cc, vim.inspect(b.view), dump(b)), 2)
  end
  H.eq(b.bkeep, a.bkeep, label .. ": ws.bkeep")
  H.eq(b.lnum, a.lnum, label .. ": cursor line")
end

-- (the clip marker test of screen.lua, loaded in the child)
local function S_is_marker(s)
  return s:find("…", 1, true) ~= nil and (s:find("more row", 1, true) ~= nil or s:match("│%s*…%d*…?%s*│%s*$") ~= nil)
end

-- The first box character of a screen row after the line-number gutter.
local function edge(s)
  local ch = s:gsub("^%s*%d*%s*", ""):match("^[%z\1-\127\194-\244][\128-\191]*")
  return ch
end

-- The settled state's invariants. (i) the screen and clip budgets equal a
-- forced render at the window's view; (ii) the cursor's own line is on
-- screen, below the sticky header float; (iii) a cursor row drawn as a grid
-- that can fit below the float is whole in the window: its top edge (├ or ┌)
-- below the float, then its screen lines, then on the last row the bottom
-- border (an edge or a clip marker on screen ends it too).
local function invariants(label, t, a)
  H.eq(a.view, a.wsview, label .. " (i) ws.view is the window's view")
  local b = t.forced_here()
  same(label .. " (i) forced render at this view", a, b, "forced render, nofit")
  H.ok(a.winline >= 1 and a.winline <= a.h and a.winline > a.fh,
    ("%s (ii): cursor screen row %d, window height %d, header float %d rows\n%s"):format(label, a.winline, a.h, a.fh, dump(a)))
  if a.grid and a.fh + 1 + a.need + (a.last and 1 or 0) <= a.h then
    local top, bot
    for r = a.winline, a.fh + 1, -1 do
      local e = edge(a.screen[r])
      if e == "├" or e == "┌" then top = r; break end
    end
    for r = math.max(a.winline, (top or 0) + 1), a.h do
      local e = edge(a.screen[r])
      if e == "├" or e == "└" or S_is_marker(a.screen[r]) then bot = r; break end
    end
    local whole = top and (bot or top + a.need + (a.last and 1 or 0) <= a.h)
    H.ok(whole, ("%s (iii): cursor row (%d lines%s) edges top %s bottom %s, float %d\n%s"):format(label, a.need,
      a.last and ", last" or "", tostring(top), tostring(bot), a.fh, dump(a)))
  end
end

local fixture = H.fixtures .. "/ledger.md"

-- path "edit": typed, as at startup: the command, then the main loop's
-- CursorMoved (mdtable renders again), then render-markdown's scheduled
-- update. path "cmdline": `nvim +N file` (no OptionSet during startup).
-- (+N: the cursor starts in a table row, as with a restored last position;
-- scroll-to-fit then measures with the options of that render.)
local function open_settled(path, pos, Hh, preset, check, file)
  file = file or fixture
  local t = child(80, Hh, { preset = preset, args = path == "cmdline" and { pos ~= "" and pos or "+1", file } })
  local ok, res = pcall(function()
    if path == "edit" then t.edit(pos, file) end
    t.settle(path == "cmdline" and 500 or 400)
    local pre = t.lua("return { vim.bo.filetype, M.attached(vim.api.nvim_get_current_buf()) }")
    H.eq({ "markdown", true }, pre, "opened through FileType")
    local a = t.snap()
    H.eq({ 3, "nvic" }, { a.cl, a.cc }, "render-markdown set its window options")
    H.ok(#t.lua("return S.errors()") == 0, "no errors")
    if check then invariants("first open", t, a) end
    return a
  end)
  t.stop()
  if not ok then error(res, 0) end
  return res
end

-- First open: the invariants, and (iv) the view, screen, clip budgets and
-- cursor line of the control, the same open with the options set before it.
-- (soft.md +13: review N1; the delimiter rows +7, +18 and the prose and
-- header lines +17, +21, +22, +25: the former residue)
for _, c in ipairs({ { "edit", "", 14 }, { "edit", "+13", 10 }, { "edit", "+13", 14 }, { "edit", "+10", 8 },
    { "cmdline", "+13", 10 }, { "cmdline", "+10", 8 },
    { "edit", "+13", 14, "soft.md" }, { "edit", "+13", 14, "huge.md" }, { "edit", "+13", 14, "needs.md" },
    { "edit", "+7", 10 }, { "edit", "+18", 14 },
    { "edit", "+17", 10 }, { "edit", "+21", 14 }, { "edit", "+21", 20 }, { "edit", "+25", 20 }, { "edit", "+22", 10 },
    { "cmdline", "+22", 10 }, { "cmdline", "+21", 20 } }) do
  local path, pos, Hh, fname = c[1], c[2], c[3], c[4] or "ledger.md"
  local name = ("first open (%s %s %s 80x%d): invariants; equals options-preset open"):format(
    path == "edit" and ":edit" or "nvim", pos == "" and "top" or pos, fname, Hh)
  if want(name) and not skip(name) then
    H.run(name, function()
      local file = H.fixtures .. "/" .. fname
      local a = open_settled(path, pos, Hh, false, true, file)
      same("first open (iv)", a, open_settled(path, pos, Hh, true, false, file), "options-preset open")
    end)
  end
end

-- Opening at a line of a table whose rows are about as tall as the window
-- (needs.md: 18 screen rows a line at 75 columns, drawn raw) ends with the
-- cursor on that line, or on the park line with that row active: `:edit +N`,
-- `nvim +N`, and `:b +N` of a buffer opened before (review L1).
local TXT0 = vim.fn.tempname() .. ".txt"
vim.fn.writefile({ "plain text" }, TXT0)
local function landed(path, n, Hh)
  local file = H.fixtures .. "/needs.md"
  local t = child(80, Hh, { args = path == "cmdline" and { "+" .. n, file } })
  local ok, res = pcall(function()
    local function ex(cmd) t.c.request("nvim_input", ":" .. cmd:gsub("<", "<lt>") .. "<CR>"); t.settle() end
    if path == "edit" then t.edit("+" .. n, file); t.settle()
    elseif path == "cmdline" then t.settle(500)
    else
      ex("edit " .. vim.fn.fnameescape(file)); ex("edit " .. vim.fn.fnameescape(TXT0))
      ex("buffer +" .. n .. " " .. t.lua("return vim.fn.bufnr(...)", file))
    end
    H.ok(#t.lua("return S.errors()") == 0, "no errors")
    return t.lua([[local p = M.park_of(0)
      return { vim.fn.line("."), p and p.lnum and p.lnum + 1 or -1, vim.fn.winline(), vim.api.nvim_win_get_height(0) }]])
  end)
  t.stop()
  if not ok then error(res, 0) end
  return res
end
for _, path in ipairs({ "edit", "cmdline", "buffer" }) do
  for _, c in ipairs({ { 11, 14 }, { 12, 14 }, { 13, 14 }, { 9, 18 }, { 11, 18 }, { 12, 18 }, { 13, 18 } }) do
    local name = ("lands on the line: %s +%d needs.md 80x%d"):format(path == "edit" and ":edit" or path == "cmdline" and "nvim" or ":b", c[1], c[2])
    if want(name) and not skip(name) then
      H.run(name, function()
        local r = landed(path, c[1], c[2])
        H.ok(r[1] == c[1] or r[2] == c[1], ("cursor line %d, parked active row %d; want %d"):format(r[1], r[2], c[1]))
        H.ok(r[3] >= 1 and r[3] <= r[4], ("cursor screen row %d in a window of %d"):format(r[3], r[4]))
      end)
    end
  end
end

-- `:e` repeated: every reload gives the view of the first one, the cursor on
-- its line and its row whole. After a reload the cursor comes back with no
-- CursorMoved; render-markdown's refresh and the WinScrolled re-clip see it
-- first, in an order that depends on the view before the reload (review F1).
for _, c in ipairs({ { 13, 10 }, { 13, 14 }, { 18, 10 }, { 18, 14 }, { 19, 10 }, { 19, 14 },
    { 20, 14, "soft.md" }, { 24, 20, "soft.md" }, { 18, 14, "edge.md" }, { 19, 14, "edge.md" } }) do
  local n, Hh, fname = c[1], c[2], c[3] or "ledger.md"
  local name = (":e three times: the view of the first :e, invariants (%s +%d 80x%d)"):format(fname, n, Hh)
  if want(name) and not skip(name) then
    H.run(name, function()
      local t = child(80, Hh)
      local ok, err = pcall(function()
        t.edit("+" .. n, H.fixtures .. "/" .. fname)
        t.settle()
        local first
        for i = 1, 3 do
          t.c.request("nvim_input", ":e<CR>")
          t.settle()
          local b = t.snap()
          H.eq(n, b.lnum, ":e " .. i .. ": cursor line")
          first = first or b
          H.eq(first.view, b.view, ":e " .. i .. ": view of the first :e")
          invariants(":e " .. i, t, b)
        end
      end)
      t.stop()
      if not ok then error(err, 0) end
    end)
  end
end

-- The options are in place before the first render: attach renders once
-- (the OptionSet of its preset renders nothing and does not recurse), and up
-- to render-markdown's first display mdtable renders as often as in the
-- options-preset open (render-markdown finds them set). (Both also render on
-- BufWinEnter: Neovim moves the changedtick after FileType.)
local NAME = "first open renders as often as options-preset open before render-markdown's first update (top 80x14)"
if want(NAME) and not skip(NAME) then
  H.run(NAME, function()
    local function count(preset)
      local t = child(80, 14, { preset = preset })
      local ok, res = pcall(function()
        t.lua([[vim.api.nvim_create_autocmd("FileType", { once = true, callback = function() _G.N_FT = M.stats.n end })]])
        t.edit("", fixture)
        t.settle()
        return t.lua("return { NRM, N_FT, N_AT_RM }")
      end)
      t.stop()
      if not ok then error(res, 0) end
      return res
    end
    local a, b = count(false), count(true)
    H.ok(a[1] >= 1, "render-markdown rendered")
    H.eq(1, a[2], "renders in the FileType event (attach)")
    H.eq(b[3], a[3], "renders up to render-markdown's first display; want: the options-preset open's")
  end)
end

-- A Markdown buffer shown later in another window: that window's first
-- render (BufWinEnter) measures with the options too. `:b +13 N` in a window
-- that showed a non-Markdown buffer: (split) a split of the Markdown window,
-- (hidden) a split made after the Markdown buffer was hidden, (bufload) a
-- buffer a plugin loaded with no window (FileType attached it; the window
-- keeps its own values). SEEN: the window's options when the buffer arrived.
local TXT = vim.fn.tempname() .. ".txt"
vim.fn.writefile({ "plain text", "", "more text" }, TXT)

local function shown_later(how, preset, check)
  local t = child(80, 20, { preset = preset })
  local ok, res = pcall(function()
    local function ex(cmd) t.c.request("nvim_input", ":" .. cmd:gsub("<", "<lt>") .. "<CR>"); t.settle() end
    local md, txt = vim.fn.fnameescape(fixture), vim.fn.fnameescape(TXT)
    if how == "split" then ex("edit +13 " .. md); ex("split " .. txt)
    elseif how == "hidden" then ex("edit +13 " .. md); ex("edit " .. txt); ex("split")
    else
      ex("edit " .. txt)
      t.lua("local b = vim.fn.bufadd(...); vim.fn.bufload(b); vim.bo[b].buflisted = true", fixture)
    end
    local n = t.lua("local b = vim.fn.bufnr(...); return M.attached(b) and vim.fn.bufwinid(b) ~= vim.api.nvim_get_current_win() and b or -1", fixture)
    H.ok(n > 0, "the Markdown buffer is attached and not in this window")
    t.lua([[_G.SEEN = nil
      vim.api.nvim_create_autocmd("BufEnter", { once = true, callback = function() SEEN = vim.wo.conceallevel .. ":" .. vim.wo.concealcursor end })]])
    ex("buffer +13 " .. n)
    local a = t.snap()
    a.seen = t.lua("return SEEN")
    H.eq({ n, 3, "nvic" }, { t.lua("return vim.api.nvim_get_current_buf()"), a.cl, a.cc }, "shown, with render-markdown's options")
    H.ok(#t.lua("return S.errors()") == 0, "no errors")
    if check then invariants(":b (" .. how .. ", options on arrival " .. a.seen .. ")", t, a) end
    return a
  end)
  t.stop()
  if not ok then error(res, 0) end
  return res
end

for _, how in ipairs({ "split", "hidden", "bufload" }) do
  local name = (":b +13 ledger.md into a window that showed a non-Markdown buffer (%s, 80x20): invariants; equals options-preset"):format(how)
  if want(name) and not skip(name) then
    H.run(name, function()
      local a = shown_later(how, false, true)
      same(":b (iv)", a, shown_later(how, true, false), "options-preset")
    end)
  end
end

ucase("render-markdown render callback refreshes without looping", 80, 14, function(t)
  t.edit("", fixture)
  t.settle()
  local c1 = t.lua("return { NREF, NRM, M.stats.n }")
  t.settle(600)
  local c2 = t.lua("return { NREF, NRM, M.stats.n }")
  H.ok(c1[1] >= 1, ("the spec's on.render reached M.refresh (calls %d, render-markdown renders %d)"):format(c1[1], c1[2]))
  H.eq(c1, c2, "{refresh calls, render-markdown renders, mdtable renders} stable once idle")
  H.ok(c1[1] <= 10, "refresh calls bounded: " .. c1[1])
end)

ucase("<leader>rM off then on: invariants; the view and screen of before (+13 80x10)", 80, 10, function(t)
  t.edit("+13", fixture) -- (a cursor row: the fit measures with the options)
  t.settle()
  local a0 = t.snap()
  t.lua([[_G.RM_FN = dofile(S.H.cfg .. "/lua/core/mappings.lua").mdtable.n["<leader>rM"][1] ]])
  t.lua("RM_FN()")
  t.settle()
  H.eq(false, t.lua("return M.is_enabled()"), "off")
  -- (from a mapping, not an autocmd: the preset's OptionSet fires; counted in
  -- one call: render-markdown's own updates run between two)
  H.eq(1, t.lua("local n0 = M.stats.n; RM_FN(); return M.stats.n - n0"), "renders when turned on")
  t.settle()
  H.eq(true, t.lua("return M.is_enabled()"), "on")
  local a = t.snap()
  H.eq({ 3, "nvic" }, { a.cl, a.cc }, "render-markdown restored its window options")
  H.ok(t.lua("local _, b = S.check(S.screen(0), 0); return #b") > 0, "tables rendered")
  H.ok(a.grid, "the cursor row is drawn as a grid")
  invariants("<leader>rM", t, a)
  same("<leader>rM", a, a0, "before the toggle")
end)

-- In-process cases (no UI): a scratch markdown buffer in the current window.
local M = require("custom.mdtable")
local scan = require("custom.mdtable.scan")
local draw = require("custom.mdtable.draw")

local LINES = { "intro", "", "| a | b |", "|---|---|", "| xx | y |", "| z | w |", "", "outro" }

local notes = {}
local orig_notify = vim.notify
vim.notify = function(msg, level) notes[#notes + 1] = { msg = tostring(msg), level = level } end

local function case(name, fn)
  if not want(name) then return end
  H.run(name, function()
    H.with_buffer(LINES, function(buf)
      local win = api.nvim_get_current_win()
      vim.wo[win].wrap, vim.wo[win].conceallevel, vim.wo[win].concealcursor = true, 3, "nvic"
      api.nvim_win_set_cursor(win, { 1, 0 })
      local ok, err = xpcall(fn, debug.traceback, buf, win)
      pcall(M.detach, buf)
      if not ok then error(err, 0) end
    end)
  end)
end

local function ntables(win)
  local m = M._last_model(win)
  return m and #m.tables or -1
end

case("conceallevel / concealcursor change re-renders with a new key", function(buf, win)
  M.attach(buf)
  local k0, n0 = M._ws(win).key, M.stats.n
  vim.wo[win].conceallevel = 2
  local k1, n1 = M._ws(win).key, M.stats.n
  H.ok(n1 > n0, "conceallevel: a render ran")
  H.ok(k1 ~= k0, "conceallevel: new key (" .. tostring(k0) .. " -> " .. tostring(k1) .. ")")
  vim.wo[win].concealcursor = "nc"
  H.ok(M.stats.n > n1, "concealcursor: a render ran")
  H.ok(M._ws(win).key ~= k1, "concealcursor: new key")
end)

-- (M.attach called directly, not from FileType: autocommands do not nest, so
-- only here and on toggle does the preset's OptionSet fire)
case("attach sets the conceal options before its render; their OptionSet renders nothing", function(buf, win)
  vim.wo[win].conceallevel, vim.wo[win].concealcursor = 0, ""
  local n0 = M.stats.n
  M.attach(buf)
  H.eq({ 3, "nvic" }, { vim.wo[win].conceallevel, vim.wo[win].concealcursor }, "options set")
  H.eq(1, M.stats.n - n0, "renders")
  H.ok(M._ws(win).key:find(":3:nvic", 1, true), "rendered with them: " .. M._ws(win).key)
end)

case("attach leaves the conceal options while render-markdown is loaded and off", function(buf, win)
  vim.wo[win].conceallevel, vim.wo[win].concealcursor = 0, ""
  local rm = package.loaded["render-markdown"]
  package.loaded["render-markdown"] = { get = function() return false end }
  local ok, err = pcall(M.attach, buf)
  package.loaded["render-markdown"] = rm
  if not ok then error(err, 0) end
  H.eq({ 0, "" }, { vim.wo[win].conceallevel, vim.wo[win].concealcursor }, "options kept")
end)

case("an option set on a window of another buffer renders nothing", function(buf, win)
  M.attach(buf)
  local n0 = M.stats.n
  local b = api.nvim_create_buf(false, true)
  local fw = api.nvim_open_win(b, false, { relative = "win", win = win, row = 0, col = 0, width = 10, height = 1,
    style = "minimal", noautocmd = true })
  vim.wo[fw].wrap = false -- as header.lua does for its float (OptionSet type "global")
  vim.wo[fw].conceallevel = 0
  api.nvim_win_close(fw, true)
  H.eq(n0, M.stats.n, "no render")
end)

case("render-markdown callback picks up foreign inline marks", function(buf, win)
  M.attach(buf)
  local ns = api.nvim_create_namespace("test.icons")
  api.nvim_buf_set_extmark(buf, ns, 4, 2, { virt_text = { { "ICON ", "Normal" } }, virt_text_pos = "inline" })
  local spec = rm_spec()
  local hook = spec and spec.opts and spec.opts.on and spec.opts.on.render
  H.ok(hook, "the render-markdown spec has an on.render hook")
  hook({ buf = buf, win = win })
  local found = false
  for name, id in pairs(api.nvim_get_namespaces()) do
    if name:sub(1, 8) == "mdtable." then
      for _, m in ipairs(api.nvim_buf_get_extmarks(buf, id, 0, -1, { details = true })) do
        for _, vl in ipairs(m[4].virt_lines or {}) do
          for _, ch in ipairs(vl) do if (ch[1] or ""):find("ICON", 1, true) then found = true end end
        end
      end
    end
  end
  H.ok(found, "the grid drawn after the hook carries the inline icon")
end)

case("render-markdown callback does not render in cmdline mode", function(buf, win)
  M.attach(buf)
  local hook = rm_spec().opts.on.render
  -- (render-markdown updates on CmdlineChanged: the hook runs while typing;
  -- mode() stubbed: typing a command line in `nvim -l` echoes to stdout)
  local mode = vim.fn.mode
  vim.fn.mode = function() return "c" end
  local n0 = M.stats.n
  local ok, err = pcall(hook, { buf = buf, win = win })
  vim.fn.mode = mode
  if not ok then error(err, 0) end
  H.eq(0, M.stats.n - n0, "renders while the command line is open")
  n0 = M.stats.n
  hook({ buf = buf, win = win })
  H.ok(M.stats.n > n0, "renders again in normal mode")
end)

case("a render that throws once is retried and counted", function(buf, win)
  local apply, thrown = draw.apply, 0
  draw.apply = function(...)
    if thrown == 0 then thrown = 1; error("injected failure") end
    return apply(...)
  end
  local e0 = M.stats.errors or 0
  local ok, err = pcall(function()
    M.attach(buf) -- first render throws
    H.eq(1, thrown, "the injected throw ran")
    local n0 = M.stats.n
    api.nvim_exec_autocmds("CursorMoved", { buffer = buf }) -- same cursor: the same key
    H.ok(M.stats.n > n0, "retried on the next event with the same key")
    H.eq(1, ntables(win), "drawn after the retry")
  end)
  draw.apply = apply
  if not ok then error(err, 0) end
  H.eq(e0 + 1, M.stats.errors, "error count")
  local out = api.nvim_exec2("MdTable stats", { output = true }).output
  H.ok(out:find("errors " .. (e0 + 1), 1, true), ":MdTable stats shows the error count: " .. out)
  H.ok(out:find("injected failure", 1, true), ":MdTable stats shows the last message: " .. out)
end)

case("a failed parser lookup is not cached as no tables", function(buf, win)
  local gp = vim.treesitter.get_parser
  vim.treesitter.get_parser = function() error("no parser yet") end
  local ok, err = pcall(function()
    local t, ready = scan.tables(buf, 0, #LINES)
    H.eq({}, t, "no tables")
    H.eq(false, ready, "scan.tables reports not ready")
    M.attach(buf)
  end)
  vim.treesitter.get_parser = gp
  if not ok then error(err, 0) end
  H.ok(M._ws(win) and M._ws(win).scan == nil, "ws.scan left unset")
  M.render(win) -- same key
  H.eq(1, ntables(win), "scanned again")
  local _, ready = scan.tables(buf, 0, #LINES)
  H.eq(true, ready, "ready with a parser")
end)

case("attach refuses Neovim older than 0.12", function(buf, win)
  local has = vim.fn.has
  local n0 = #notes
  vim.fn.has = function(f) if f == "nvim-0.12" then return 0 end return has(f) end
  local ok, err = pcall(function()
    M.attach(buf)
    local b2 = api.nvim_create_buf(false, true)
    M.attach(b2)
    api.nvim_buf_delete(b2, { force = true })
  end)
  vim.fn.has = has
  if not ok then error(err, 0) end
  H.eq(false, M.attached(buf), "not attached")
  local warn = {}
  for i = n0 + 1, #notes do warn[#warn + 1] = notes[i] end
  H.eq(1, #warn, "one notification for two attaches")
  H.eq(vim.log.levels.WARN, warn[1].level, "at WARN")
  H.ok(warn[1].msg:find("0.12", 1, true), "names the required version: " .. warn[1].msg)
end)

vim.notify = orig_notify
H.done()
