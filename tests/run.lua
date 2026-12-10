-- Headless test: nvim --headless -u NONE -l tests/run.lua
local print = function(s) io.stdout:write(s, "\n") end
local root = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
vim.opt.rtp:prepend(root)
require('md-utils').setup()
vim.cmd('edit ' .. root .. '/tests/sample.md')
vim.bo.filetype = 'markdown'

local function sel()
  local a, b = vim.fn.getpos('v'), vim.fn.getpos('.')
  local mode = vim.fn.mode()
  local lines = vim.fn.getregion(a, b, { type = mode })
  return mode .. ' ' .. table.concat(lines, '\\n')
end

local fails = 0
local function run(name, pos, keys)
  print('== ' .. name)
  vim.api.nvim_win_set_cursor(0, pos)
  local t = vim.api.nvim_replace_termcodes
  vim.api.nvim_feedkeys(keys:sub(1, 1), 'xt', false)
  print('  ' .. sel())
  for i = 2, #keys do
    local k = keys:sub(i, i)
    if k == 'B' then k = t('<BS>', true, false, true) end
    vim.api.nvim_feedkeys(k, 'xt', false)
    print('  ' .. sel())
  end
  vim.api.nvim_feedkeys(t('<Esc>', true, false, true), 'xt', false)
end

run('nested bold', { 9, 14 }, 'vvvvvvvvv')
run('link text', { 3, 35 }, 'vvvvvv')
run('shrink', { 3, 35 }, 'vvvvBB')
run('linewise start', { 8, 0 }, 'VVVVV')
run('code', { 17, 2 }, 'vvvvv')
run('table', { 14, 2 }, 'vvvvv')
run('count', { 7, 3 }, 'v')
vim.api.nvim_feedkeys('v3v', 'xt', false)
print('  count 3: ' .. sel())
print(vim.inspect(require('md-utils.structure').headings(0)))
