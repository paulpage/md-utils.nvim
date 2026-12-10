local M = {}

M.config = {
  -- Filetypes the plugin attaches to (must be parsed with the markdown parser).
  filetypes = { 'markdown' },
  -- Each key accepts a key, a list of keys, or false to disable.
  keymaps = {
    -- Visual mode: expand the selection (replaces vim's v/V there).
    expand = { 'v', 'V' },
    -- Visual mode: undo the last expansion.
    shrink = '<BS>',
    -- Move the selected objects (visual) past their previous / next sibling.
    -- Also usable in normal mode, on the object at the cursor, e.g.
    -- { n = '[e', x = 'K' }; there are no normal-mode keys by default.
    move_up = { x = 'K' },
    move_down = { x = 'J' },
  },
}

-- Keymap entries replace the defaults wholesale instead of merging.
local keymap_keys = { 'expand', 'shrink', 'move_up', 'move_down' }

local function as_list(v)
  if not v then
    return {}
  end
  return type(v) == 'table' and v or { v }
end

local function map(buf, mode, keys, fn, desc, expr)
  for _, lhs in ipairs(as_list(keys)) do
    vim.keymap.set(mode, lhs, fn, { buffer = buf, desc = 'md-utils: ' .. desc, expr = expr })
  end
end

--- Map a move key spec: a key/list for both modes, or { n = ..., x = ... }.
--- Moves are expression mappings returning `g@`, so `.` repeats them.
local function map_move(buf, spec, fn, desc)
  if type(spec) == 'table' and (spec.n ~= nil or spec.x ~= nil) then
    map(buf, 'n', spec.n, fn, desc, true)
    map(buf, 'x', spec.x, fn, desc, true)
  else
    map(buf, { 'n', 'x' }, spec, fn, desc, true)
  end
end

--- Set up buffer-local mappings for `buf`.
function M.attach(buf)
  local expand = require('md-utils.expand')
  local move = require('md-utils.move')
  local k = M.config.keymaps
  map(buf, 'x', k.expand, expand.expand, 'expand selection')
  map(buf, 'x', k.shrink, expand.shrink, 'shrink selection')
  map_move(buf, k.move_up, move.up, 'move object up')
  map_move(buf, k.move_down, move.down, 'move object down')
end

function M.setup(opts)
  opts = opts or {}
  M.config = vim.tbl_deep_extend('force', M.config, opts)
  for _, key in ipairs(keymap_keys) do
    if opts.keymaps and opts.keymaps[key] ~= nil then
      M.config.keymaps[key] = opts.keymaps[key]
    end
  end
  local group = vim.api.nvim_create_augroup('md-utils', { clear = true })
  vim.api.nvim_create_autocmd('FileType', {
    group = group,
    pattern = M.config.filetypes,
    callback = function(ev)
      M.attach(ev.buf)
    end,
  })
  -- Buffers already open when setup runs.
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) and vim.tbl_contains(M.config.filetypes, vim.bo[buf].filetype) then
      M.attach(buf)
    end
  end
end

return M
