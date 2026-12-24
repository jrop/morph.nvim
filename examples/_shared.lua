--- Shared components for the morph examples.
---
--- Examples are launched with `:luafile %`, so each example that needs this
--- module loads it by path with `dofile` from its own directory. Loading by
--- path rather than `require` keeps working when a session replaces
--- `package.loaders` (which would make `package.path` irrelevant).

local Morph = require 'morph'

local Shared = {}

---
--- Table component: renders a grid of cells as text trees, padding each
--- column to the width of its widest cell. The per-cell text is computed
--- once and cached, since markup_to_string is the expensive part.
---
--- @param ctx morph.Ctx<{ cells: morph.Tree[][] }, {}>
--- @return morph.Tree
function Shared.Table(ctx)
  local cells = ctx.props.cells
  local max_widths = {} --- @type integer[]

  -- Cache for cell text to avoid calling markup_to_string twice per cell
  local cell_text_cache = {} --- @type string[][]

  -- Calculate max width for each column
  for col_idx = 1, #assert(cells[1]) do
    local max_width = 0
    for row_idx, row in ipairs(cells) do
      local texts = cell_text_cache[row_idx] or {}
      cell_text_cache[row_idx] = texts
      local cell_text = Morph.markup_to_string { tree = row[col_idx] }
      texts[col_idx] = cell_text
      local width = #cell_text + 1
      if width > max_width then max_width = width end
    end
    max_widths[col_idx] = max_width
  end

  local result = {} --- @type morph.Tree[]

  for row_idx, row in ipairs(cells) do
    if row_idx > 1 then table.insert(result, '\n') end

    for col_idx, cell in ipairs(row) do
      table.insert(result, cell)

      if col_idx < #row then
        -- Padding uses the cached cell text instead of recalculating
        local cell_text = assert(assert(cell_text_cache[row_idx])[col_idx])
        local needed_padding = assert(max_widths[col_idx]) - #cell_text

        if needed_padding > 0 then table.insert(result, string.rep(' ', needed_padding)) end
      end
    end
  end

  return result
end

return Shared
