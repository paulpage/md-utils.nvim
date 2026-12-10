-- Try md-utils with no other config:
--   nvim --clean -u try.lua sample.md
local root = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h')
vim.opt.rtp:prepend(root)
vim.cmd('syntax on')
require('md-utils').setup()
