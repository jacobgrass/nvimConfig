-- Loaded by the repo-root init.lua (dofile) before plugins are set up.

-- Markdown pipe tables: wrapped, in-place editable grid (lua/custom/mdtable).
vim.api.nvim_create_autocmd("FileType", {
  group = vim.api.nvim_create_augroup("JgMdTable", { clear = true }),
  pattern = { "markdown", "markdown.mdx" },
  callback = function(ev)
    require("custom.mdtable").attach(ev.buf)
  end,
})
pcall(require, "custom.mdtable.celledit") -- floating cell editor: :MdTableCellEdit
-- <leader>te, <leader>rm, <leader>rM, <leader>mo (outline, gO), <leader>mj /
-- <leader>mk (next / previous heading, ]] / [[): the mdtable section of
-- lua/core/mappings.lua (plugin = true, so it is loaded here and listed by
-- :NvCheatsheet)
require("core.utils").load_mappings("mdtable")
