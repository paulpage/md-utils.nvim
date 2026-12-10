-- Expanding visual selection: char -> smallest markdown object ->
-- enclosing objects (list item, list, section, parent section...) -> document.

local S = require('md-utils.structure')

local M = {}

local api = vim.api

-- Per-buffer history so `shrink` can walk back down.
-- history[buf] = { last = <range we selected>, stack = { <previous ranges> } }
local history = {}

local function char_len(text, col)
  if col >= #text then
    return 1
  end
  return vim.str_utf_end(text, col + 1) + 1
end

--- The current visual selection as a range.
---@return md_utils.Range
local function current_selection(buf)
  local mode = vim.fn.mode()
  local a, b = vim.fn.getpos('v'), vim.fn.getpos('.')
  local sr, sc, er, ec = a[2] - 1, a[3] - 1, b[2] - 1, b[3] - 1
  if sr > er or (sr == er and sc > ec) then
    sr, sc, er, ec = er, ec, sr, sc
  end
  if mode == 'V' then
    return S.linewise(buf, sr, er)
  end
  if mode == '\22' then -- blockwise: use its bounding columns
    sc, ec = math.min(sc, ec), math.max(sc, ec)
  end
  local text = S.line(buf, er)
  if ec >= #text then
    -- Selection reaches the end of line, newline included.
    local r = S.charwise(buf, sr, sc, er, #text)
    r.e = r.e + 1
    return r
  end
  return S.charwise(buf, sr, sc, er, ec + char_len(text, ec))
end

--- A point inside the selection to look up nodes from. On linewise
--- selections the column is moved past indentation so nested blocks
--- (which start at their marker) are found.
local function probe(buf, row, col, linewise)
  local text = S.line(buf, row)
  local indent = #(text:match('^%s*'))
  if linewise or col < indent then
    col = math.max(col, indent)
  end
  return row, math.min(col, math.max(#text - 1, 0))
end

local function contains(outer, inner)
  return outer.s <= inner.s and outer.e >= inner.e
end

local function same(a, b)
  return a and b and a.s == b.s and a.e == b.e and a.mode == b.mode
end

--- Candidate ranges that could follow `sel`.
---@param sel md_utils.Range
---@return md_utils.Range[]
function M.candidates(buf, sel)
  local out = {}
  local linewise = sel.mode == 'V'
  local parser = S.parser(buf, { sel.srow, sel.erow + 1 })

  local points = {
    { probe(buf, sel.srow, sel.scol, linewise) },
    { probe(buf, sel.erow, math.max(sel.ecol - 1, 0), linewise) },
  }
  -- A section spanning the whole body (everything but frontmatter and
  -- blank lines) is effectively the document: skip it as a separate stop.
  local first, last = S.body_rows(buf, parser)
  for _, p in ipairs(points) do
    for _, r in ipairs(S.objects_at(buf, p[1], p[2], parser)) do
      if not (r.kind == 'section' and first and r.srow <= first and r.erow >= last) then
        out[#out + 1] = r
      end
    end
  end
  -- Always end at the whole buffer, even without a parser.
  out[#out + 1] = S.linewise(buf, 0, api.nvim_buf_line_count(buf) - 1, 'buffer')
  return out
end

--- The smallest candidate that strictly contains `sel`.
---@param sel md_utils.Range
---@return md_utils.Range?
function M.next_range(buf, sel)
  local best
  for _, c in ipairs(M.candidates(buf, sel)) do
    local bigger = contains(c, sel) and (c.s < sel.s or c.e > sel.e)
    if bigger and (not best or (c.e - c.s) < (best.e - best.s)) then
      best = c
    end
  end
  return best
end

--- Visually select `r`, replacing the current selection.
---@param r md_utils.Range
function M.select(r)
  if vim.fn.mode():match('^[vV\22]') then
    vim.cmd('normal! \27')
  end
  api.nvim_win_set_cursor(0, { r.srow + 1, r.scol })
  vim.cmd('normal! ' .. r.mode)
  if r.mode == 'V' then
    api.nvim_win_set_cursor(0, { r.erow + 1, 0 })
  else
    -- ecol is exclusive: move back to the first byte of the last character.
    local text = S.line(0, r.erow)
    local ecol = math.max(r.ecol, 1)
    local col = ecol - 1
    if ecol <= #text then
      col = ecol + vim.str_utf_start(text, ecol) - 1
    end
    api.nvim_win_set_cursor(0, { r.erow + 1, col })
  end
end

--- Expand the visual selection one step (or [count] steps).
function M.expand()
  local buf = api.nvim_get_current_buf()
  local sel = current_selection(buf)
  local h = history[buf]
  if not (h and same(h.last, sel)) then
    h = { stack = {} }
    history[buf] = h
  end
  local r
  for _ = 1, vim.v.count1 do
    local nxt = M.next_range(buf, sel)
    if not nxt then
      break
    end
    table.insert(h.stack, sel)
    sel, r = nxt, nxt
  end
  if r then
    M.select(r)
    h.last = current_selection(buf)
  end
end

--- Undo the last expansion(s), if the selection hasn't changed since.
function M.shrink()
  local buf = api.nvim_get_current_buf()
  local h = history[buf]
  if not (h and #h.stack > 0 and same(h.last, current_selection(buf))) then
    return
  end
  local r
  for _ = 1, vim.v.count1 do
    r = table.remove(h.stack) or r
  end
  if r then
    M.select(r)
    h.last = current_selection(buf)
  end
end

return M
