# md-utils.nvim

*AI Disclaimer: This entire project, including the README, is largely LLM-generated.*

Markdown editing helpers for Neovim (0.10+; tested on 0.12).

Structure comes from the treesitter `markdown` and `markdown_inline` parsers
that ship with Neovim — no plugins or language server needed. The markdown
grammar nests content in `section` nodes by heading level, so headings form a
real hierarchy.

## Expanding selection

In a markdown buffer, `v` and `V` in visual mode expand the selection instead
of leaving visual mode (`<Esc>` still leaves). From normal mode they work as
usual. Each press grows the selection to the next enclosing object:

character → smallest block (paragraph, list item line, table row, code
block…) → enclosing objects (list item with its nested items, list, table,
quote) → section → parent section → whole document.

Every stop is selected linewise. Each press picks
the smallest object that strictly contains the selection, so a step is skipped
when it would select the same text. A nested list isn't a separate stop (it
goes with its item), and a top-level section that spans the whole document
apart from frontmatter is skipped in favor of the document. `3v` expands three
steps at once, and `<BS>` steps back down to the previous selection.

Which node types are stops is set by `object_modes` in
`lua/md-utils/structure.lua`. Inline formatting, links, table cells and code
without its fences are left out, but can be added back there.

## Moving objects

In visual mode, `K` / `J` swap the selected objects with their previous / next
sibling (normal-mode `J` still joins lines):

- list items within their list (an item moves with its nested children;
  ordered lists keep their numbering)
- sections among sibling sections at the same level, subsections included
- table rows within a table
- blocks (paragraphs, lists, code blocks, quotes, tables) among each other

What moves is the innermost run of consecutive siblings covering the
selection: on one line of a list item it's the item, on a heading line the
section, and with three list items selected (`Vjj`) they move together. If those siblings can't move as a group (nothing outside them to swap
with), the enclosing object moves instead. The selection follows what moved,
so you can keep pressing `J`. A count moves several places, and a move is one
undo step.

Moves repeat with `.`: after a visual move, `<Esc>` then `.` moves the same
objects again (the cursor is left on their first line) without re-entering
visual mode, and `3.` repeats with a new count.

Moves also work in normal mode, on the object at the cursor, if you map keys
for them (see `move_up` / `move_down` below), e.g. `[e` / `]e`.

Visual-mode `J` and `K` replace vim's "join selected lines" and "look up
keyword" there; `:join` and `gJ` still join.

## Install

With [paq](https://github.com/savq/paq-nvim):

```lua
require('paq')({ 'paulpage/md-utils.nvim' })
require('md-utils').setup()
```

With [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{ 'paulpage/md-utils.nvim', ft = 'markdown', opts = {} }
```

## Setup

These are the defaults; every key accepts a key, a list of keys, or `false`.

```lua
require('md-utils').setup({
  filetypes = { 'markdown' },
  keymaps = {
    expand = { 'v', 'V' }, -- visual-mode keys that expand
    shrink = '<BS>',       -- visual-mode keys that undo an expansion
    -- a key, a list, false, or per-mode { n = ..., x = ... }
    move_up = { x = 'K' },   -- e.g. { n = '[e', x = 'K' } to add normal mode
    move_down = { x = 'J' },
  },
})
```

## Structure API

`require('md-utils.structure')`:

- `sections(buf)`: the section tree (`level`, `title`, `range`, `children`, `parent`)
- `section_at(buf, row)`: the innermost section containing a row
- `headings(buf)`: flat list of `{ level, title, row }`
- `objects_at(buf, row, col)`: selectable object ranges at a position, innermost first
- `nodes_at(buf, row, col)`: the raw treesitter nodes there, inline and block

## Tests

```
nvim --headless -u NONE -l tests/run.lua
nvim --headless -u NONE -l tests/move.lua
```
