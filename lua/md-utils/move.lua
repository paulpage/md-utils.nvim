-- Move markdown objects past their previous/next sibling: list items within
-- their list, sections among sections, table rows within a table, and other
-- blocks (paragraphs, code blocks, quotes, lists, tables) among each other.
--
-- What moves is a "run": one or more consecutive siblings of the same group
-- (e.g. several selected list items), swapped as a unit with the neighbor.

local S = require('md-utils.structure')

local M = {}

local api = vim.api

-- Movable node types, grouped: a node only swaps with a sibling of its group.
local groups = {
  section = 'section',
  list_item = 'list_item',
  pipe_table_row = 'pipe_table_row',
  paragraph = 'block',
  list = 'block',
  fenced_code_block = 'block',
  indented_code_block = 'block',
  block_quote = 'block',
  pipe_table = 'block',
  html_block = 'block',
  thematic_break = 'block',
  link_reference_definition = 'block',
}

-- Nodes that sit between siblings without being content.
local skippable = { block_continuation = true }

local function group(node)
  local g = groups[node:type()]
  -- A list item's own text and nested list move with the item, not apart.
  if g and g ~= 'list_item' then
    local parent = node:parent()
    if parent and parent:type() == 'list_item' then
      return nil
    end
  end
  return g
end

local function step(node, dir)
  repeat
    if dir < 0 then
      node = node:prev_named_sibling()
    else
      node = node:next_named_sibling()
    end
  until not node or not skippable[node:type()]
  return node
end

--- The sibling of `node` it would swap with in direction `dir` (-1/1), or nil.
local function sibling(node, dir)
  local g = group(node)
  local s = g and step(node, dir)
  if s and group(s) == g then
    return s
  end
end

local function range(buf, node)
  -- Ranges for kinds not in object_modes (e.g. thematic_break).
  local r = S.node_range(buf, node, true)
  if r then
    return r
  end
  local sr, _, er, ec = node:range()
  if ec == 0 and er > sr then
    er = er - 1
  end
  return S.linewise(buf, sr, er, node:type())
end

--- If `first`..`last` are siblings forming a run of one group, returns the
--- run's nodes in order.
---@return TSNode[]?
local function run_between(first, last)
  local g = group(first)
  if not g or group(last) ~= g then
    return nil
  end
  local p1, p2 = first:parent(), last:parent()
  if not (p1 and p2 and p1:equal(p2)) then
    return nil
  end
  local nodes = { first }
  local n = first
  while not n:equal(last) do
    n = step(n, 1)
    if not n or group(n) ~= g then
      return nil
    end
    nodes[#nodes + 1] = n
  end
  return nodes
end

local function chain_at(buf, row, parser)
  local text = S.line(buf, row)
  local col = math.min(#(text:match('^%s*')), math.max(#text - 1, 0))
  return S.nodes_at(buf, row, col, parser)
end

--- The innermost run of sibling objects covering rows srow..erow that has a
--- sibling to swap with in either direction.
---@return TSNode[]?
function M.find(buf, srow, erow)
  -- Ignore blank lines at the edges of the selection.
  while erow > srow and S.line(buf, erow):match('^%s*$') do
    erow = erow - 1
  end
  while srow < erow and S.line(buf, srow):match('^%s*$') do
    srow = srow + 1
  end
  local parser = S.parser(buf, { srow, erow + 1 })
  local starts, ends = chain_at(buf, srow, parser), chain_at(buf, erow, parser)
  for _, a in ipairs(starts) do
    for _, b in ipairs(ends) do
      local nodes = run_between(a, b)
      if nodes and (sibling(a, -1) or sibling(b, 1)) then
        local ra, rb = range(buf, a), range(buf, b)
        if ra.srow <= srow and rb.erow >= erow then
          return nodes
        end
      end
    end
  end
end

local ordered_markers = { list_marker_dot = true, list_marker_parenthesis = true }

--- Marker texts of an ordered list's items, in order, or nil.
local function ordered_markers_of(buf, list)
  local out = {}
  for item in list:iter_children() do
    if item:type() == 'list_item' then
      local m = item:named_child(0)
      if not (m and ordered_markers[m:type()]) then
        return nil
      end
      out[#out + 1] = vim.treesitter.get_node_text(m, buf)
    end
  end
  return #out > 0 and out or nil
end

--- Rewrite the markers of the list starting at `row` with `markers`, so
--- numbering stays in order after items moved.
local function renumber(buf, row, col, markers)
  local parser = S.parser(buf, false)
  local root = parser:trees()[1]:root()
  local list = root:named_descendant_for_range(row, col, row, col)
  while list and not (list:type() == 'list' and list:start() == row) do
    list = list:parent()
  end
  if not list then
    return
  end
  local items = {}
  for item in list:iter_children() do
    if item:type() == 'list_item' then
      items[#items + 1] = item:named_child(0)
    end
  end
  -- Bottom-up so earlier positions stay valid.
  for i = math.min(#items, #markers), 1, -1 do
    local m = items[i]
    local sr, sc, er, ec = m:range()
    if vim.treesitter.get_node_text(m, buf) ~= markers[i] then
      vim.cmd('undojoin')
      api.nvim_buf_set_text(buf, sr, sc, er, ec, { markers[i] })
    end
  end
end

--- Swap the run `nodes` with its sibling in direction `dir`. Returns the
--- run's new row range, or nil if it can't move that way.
---@param nodes TSNode[]
---@return integer?, integer?
function M.move_run(buf, nodes, dir)
  local first, last = nodes[1], nodes[#nodes]
  local other
  if dir < 0 then
    other = sibling(first, -1)
  else
    other = sibling(last, 1)
  end
  if not other then
    return nil
  end
  local run = { srow = range(buf, first).srow, erow = range(buf, last).erow }
  local o = range(buf, other)
  local a, b = run, o -- a above b
  if dir < 0 then
    a, b = o, run
  end

  local parent = first:parent()
  local markers = parent and parent:type() == 'list' and ordered_markers_of(buf, parent)
  local list_row, list_col
  if markers then
    list_row, list_col = parent:start()
  end

  local function get(r1, r2)
    return api.nvim_buf_get_lines(buf, r1, r2 + 1, false)
  end
  local la, lb = get(a.srow, a.erow), get(b.srow, b.erow)
  local gap = b.srow > a.erow + 1 and get(a.erow + 1, b.srow - 1) or {}
  local new = {}
  vim.list_extend(new, lb)
  vim.list_extend(new, gap)
  vim.list_extend(new, la)
  api.nvim_buf_set_lines(buf, a.srow, b.erow + 1, false, new)

  if markers then
    renumber(buf, list_row, list_col, markers)
  end

  local size = run.erow - run.srow + 1
  local start = dir < 0 and a.srow or a.srow + #lb + #gap
  return start, start + size - 1
end

--- Move the run of objects covering rows srow..erow (0-based) by one sibling
--- in `dir`, `count` times. Returns the run's new row range, or nil.
---@param dir -1|1
---@return integer?, integer?
function M.move_rows(buf, dir, srow, erow, count)
  local nodes = M.find(buf, srow, erow)
  if not nodes then
    return nil
  end
  local ns, ne
  for i = 1, count do
    if i > 1 then
      -- Re-find the moved run in the updated tree.
      nodes = M.find(buf, ns, ne)
      if not nodes or range(buf, nodes[1]).srow ~= ns or range(buf, nodes[#nodes]).erow ~= ne then
        break
      end
      vim.cmd('undojoin')
    end
    local s, e = M.move_run(buf, nodes, dir)
    if not s then
      break
    end
    ns, ne = s, e
  end
  return ns, ne
end

-- Moves go through `g@` so that `.` repeats them (with the same count, or a
-- new one as in `3.`). State for the pending operator:
local pending = { dir = 1, reselect = false }

--- 'operatorfunc' for moves. `kind` is 'line' after a visual move and 'char'
--- for the normal-mode `g@l`; either way `'[` and `']` give the rows.
function M.opfunc(kind)
  local buf = api.nvim_get_current_buf()
  local cursor = api.nvim_win_get_cursor(0)
  local srow = vim.fn.line("'[") - 1
  local erow = math.max(srow, vim.fn.line("']") - 1)
  if kind == 'char' then
    -- Normal mode: the object at the cursor.
    srow, erow = cursor[1] - 1, cursor[1] - 1
  end
  -- Reselect only when invoked from visual mode, not on a `.` repeat.
  local reselect = pending.reselect
  pending.reselect = false

  local nodes = M.find(buf, srow, erow)
  local offset = nodes and cursor[1] - 1 - range(buf, nodes[1]).srow or 0
  local ns, ne = M.move_rows(buf, pending.dir, srow, erow, vim.v.count1)
  if not ns then
    if reselect then
      vim.cmd('normal! gv')
    end
    return
  end

  if reselect then
    -- Cursor on the top line, so `<Esc>` then `.` covers the same lines.
    api.nvim_win_set_cursor(0, { ne + 1, 0 })
    vim.cmd('normal! V')
    api.nvim_win_set_cursor(0, { ns + 1, 0 })
  elseif kind == 'char' then
    api.nvim_win_set_cursor(0, { math.min(ns + offset, ne) + 1, cursor[2] })
  else
    api.nvim_win_set_cursor(0, { ns + 1, cursor[2] })
  end
end

--- Expression mapping: start the move operator in direction `dir`.
---@param dir -1|1
function M.operator(dir)
  pending.dir = dir
  local visual = vim.fn.mode():match('^[vV\22]') ~= nil
  pending.reselect = visual
  vim.o.operatorfunc = "v:lua.require'md-utils.move'.opfunc"
  return visual and 'g@' or 'g@l'
end

function M.up()
  return M.operator(-1)
end

function M.down()
  return M.operator(1)
end

return M
