-- Markdown document structure, backed by Neovim's bundled treesitter parsers
-- (`markdown` for blocks, `markdown_inline` injected for inline content).
--
-- The markdown grammar already nests content under `section` nodes by heading
-- level, so the section hierarchy comes straight from the tree.

local M = {}

-- Node types that count as selectable "objects", with the visual mode used to
-- select them: block objects are selected linewise, inline ones charwise.
M.object_modes = {
  -- blocks (markdown tree)
  document = 'V',
  section = 'V',
  atx_heading = 'V',
  setext_heading = 'V',
  paragraph = 'V',
  list = 'V',
  list_item = 'V',
  block_quote = 'V',
  fenced_code_block = 'V',
  indented_code_block = 'V',
  html_block = 'V',
  pipe_table = 'V',
  pipe_table_header = 'V',
  pipe_table_row = 'V',
  link_reference_definition = 'V',
  minus_metadata = 'V', -- YAML frontmatter
  plus_metadata = 'V', -- TOML frontmatter
  -- Left out to keep expansion coarse: code_fence_content ('V'),
  -- pipe_table_cell ('v'), and inline nodes from the markdown_inline tree
  -- (emphasis, strong_emphasis, code_span, inline_link, link_text, ... all
  -- 'v'). Add any of them here to make them stops again.
}

--- The visual mode for selecting `node` as an object, or nil if it isn't one.
function M.object_mode(node)
  local kind = node:type()
  -- A nested list is part of its item, not a separate stop.
  if kind == 'list' then
    local parent = node:parent()
    if parent and parent:type() == 'list_item' then
      return nil
    end
  end
  return M.object_modes[kind]
end

-- Blocks whose trailing blank lines belong to them (like vim's `ap`).
local keep_trailing_blanks = { section = true, document = true }

local function line(buf, row)
  return vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ''
end
M.line = line

--- Byte offset of (row, col) from the start of the buffer.
function M.offset(buf, row, col)
  return vim.api.nvim_buf_get_offset(buf, row) + col
end

--- Returns the markdown LanguageTree for `buf`, parsed (with injections in
--- `rows`: a {start, end} row range, false for none, nil for all), or nil.
function M.parser(buf, rows)
  local ok, parser = pcall(vim.treesitter.get_parser, buf, 'markdown', { error = false })
  if not ok or not parser then
    return nil
  end
  if rows == nil then
    rows = true
  end
  parser:parse(rows)
  return parser
end

---@class md_utils.Range
---@field mode 'v'|'V'
---@field srow integer 0-based
---@field scol integer 0-based byte
---@field erow integer 0-based
---@field ecol integer 0-based byte, exclusive (charwise only)
---@field s integer buffer byte offset of start
---@field e integer buffer byte offset of end, exclusive (newline included for linewise)
---@field kind string? node type or 'word'

--- Linewise range covering rows srow..erow.
function M.linewise(buf, srow, erow, kind)
  return {
    mode = 'V',
    srow = srow,
    scol = 0,
    erow = erow,
    ecol = #line(buf, erow),
    s = M.offset(buf, srow, 0),
    e = vim.api.nvim_buf_get_offset(buf, erow + 1),
    kind = kind,
  }
end

--- Charwise range from (srow, scol) to (erow, ecol) with ecol exclusive.
function M.charwise(buf, srow, scol, erow, ecol, kind)
  return {
    mode = 'v',
    srow = srow,
    scol = scol,
    erow = erow,
    ecol = ecol,
    s = M.offset(buf, srow, scol),
    e = M.offset(buf, erow, ecol),
    kind = kind,
  }
end

local function is_blank(s)
  return s:match('^%s*$') ~= nil
end

--- The selection range for a treesitter node, or nil if it isn't an object.
--- `trim_all` drops trailing blank lines even from sections.
---@return md_utils.Range?
function M.node_range(buf, node, trim_all)
  local kind = node:type()
  local mode = M.object_modes[kind]
  if not mode then
    return nil
  end
  local sr, sc, er, ec = node:range()
  local last = vim.api.nvim_buf_line_count(buf) - 1

  if mode == 'v' then
    if ec == 0 and er > sr then
      er = er - 1
      ec = #line(buf, er)
    end
    er = math.min(er, last)
    -- Trim padding (e.g. table cells are parsed with surrounding spaces).
    local first, last_text = line(buf, sr), line(buf, er)
    while sc < #first and (sr < er or sc < ec) and first:sub(sc + 1, sc + 1):match('%s') do
      sc = sc + 1
    end
    while ec > 0 and (sr < er or ec > sc) and last_text:sub(ec, ec):match('%s') do
      ec = ec - 1
    end
    return M.charwise(buf, sr, sc, er, ec, kind)
  end

  -- Linewise: drop an end row the node only reaches into via indentation
  -- (block continuations), or at column 0.
  if er > sr and is_blank(line(buf, er):sub(1, ec)) then
    er = er - 1
  end
  er = math.min(er, last)
  if trim_all or not keep_trailing_blanks[kind] then
    while er > sr and is_blank(line(buf, er)) do
      er = er - 1
    end
  end
  return M.linewise(buf, sr, er, kind)
end

local function chain(node, out)
  while node do
    out[#out + 1] = node
    node = node:parent()
  end
end

--- All named treesitter nodes containing (row, col), innermost first: inline
--- nodes from the markdown_inline tree, then blocks from the markdown tree.
---@return TSNode[]
function M.nodes_at(buf, row, col, parser)
  parser = parser or M.parser(buf, { row, row + 1 })
  if not parser then
    return {}
  end
  local out = {}
  local range = { row, col, row, col }
  local inline = parser:children().markdown_inline
  if inline then
    chain(inline:named_node_for_range(range), out)
  end
  chain(parser:named_node_for_range(range, { ignore_injections = true }), out)
  return out
end

--- Selectable object ranges containing (row, col), innermost first.
---@return md_utils.Range[]
function M.objects_at(buf, row, col, parser)
  local out = {}
  for _, node in ipairs(M.nodes_at(buf, row, col, parser)) do
    local r = M.object_mode(node) and M.node_range(buf, node)
    if r then
      out[#out + 1] = r
    end
  end
  return out
end

--- First and last non-blank rows of the document body, i.e. excluding
--- frontmatter. Returns nil for an empty body.
---@return integer?, integer?
function M.body_rows(buf, parser)
  parser = parser or M.parser(buf, false)
  local first, last = 0, vim.api.nvim_buf_line_count(buf) - 1
  if parser then
    local child = parser:trees()[1]:root():named_child(0)
    if child and (child:type() == 'minus_metadata' or child:type() == 'plus_metadata') then
      local er, ec = select(3, child:range())
      first = ec == 0 and er or er + 1
    end
  end
  while first <= last and is_blank(line(buf, first)) do
    first = first + 1
  end
  while last >= first and is_blank(line(buf, last)) do
    last = last - 1
  end
  if first > last then
    return nil
  end
  return first, last
end

---@class md_utils.Section
---@field level integer 1-6 (0 for content before the first heading)
---@field title string
---@field node TSNode the `section` node
---@field heading TSNode? the heading node
---@field range md_utils.Range linewise
---@field children md_utils.Section[]
---@field parent md_utils.Section?

local function heading_info(buf, h)
  local level, title = 0, ''
  for child in h:iter_children() do
    local t = child:type()
    local n = t:match('^atx_h(%d)_marker$')
    if n then
      level = tonumber(n)
    elseif t == 'setext_h1_underline' then
      level = 1
    elseif t == 'setext_h2_underline' then
      level = 2
    elseif t == 'inline' or t == 'paragraph' then
      title = vim.trim(vim.treesitter.get_node_text(child, buf))
    end
  end
  return level, title
end

--- The document's section tree. Returns the root (a pseudo-section for the
--- whole document, level 0) whose `children` are the top-level sections.
---@return md_utils.Section?
function M.sections(buf)
  local parser = M.parser(buf, false)
  if not parser then
    return nil
  end
  local root = parser:trees()[1]:root()
  local last = math.max(vim.api.nvim_buf_line_count(buf) - 1, 0)
  local doc = { level = 0, title = '', node = root, range = M.linewise(buf, 0, last, 'document'), children = {} }

  local function walk(node, parent)
    for child in node:iter_children() do
      if child:type() == 'section' then
        local sec = { node = child, level = 0, title = '', children = {}, parent = parent }
        sec.range = M.node_range(buf, child)
        local first = child:named_child(0)
        if first and first:type():match('_heading$') then
          sec.heading = first
          sec.level, sec.title = heading_info(buf, first)
        end
        table.insert(parent.children, sec)
        walk(child, sec)
      end
    end
  end
  walk(root, doc)
  return doc
end

--- The innermost section containing `row` (0-based), or nil.
---@return md_utils.Section?
function M.section_at(buf, row)
  local doc = M.sections(buf)
  local found
  local function walk(sec)
    for _, c in ipairs(sec.children) do
      if c.range.srow <= row and row <= c.range.erow then
        found = c
        walk(c)
        return
      end
    end
  end
  if doc then
    walk(doc)
  end
  return found
end

--- Flat list of headings in document order.
---@return { level: integer, title: string, row: integer }[]
function M.headings(buf)
  local out = {}
  local function walk(sec)
    for _, c in ipairs(sec.children) do
      if c.heading then
        out[#out + 1] = { level = c.level, title = c.title, row = c.range.srow }
      end
      walk(c)
    end
  end
  local doc = M.sections(buf)
  if doc then
    walk(doc)
  end
  return out
end

return M
