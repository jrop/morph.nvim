local __loading = package.loaded['nvelope/2'] or {} package.loaded['nvelope/2'] = __loading local __arg = arg local __main = __arg ~= nil and __arg[0] ~= nil and debug.getinfo(1, 'S').source == '@' .. __arg[0] local __load = (function(key, body, ...) local cached = package.loaded[key] if cached == __loading then if __loading.script == key then return body({}, ...) end error("loop or previous error loading module '" .. key .. "'", 2) end if cached ~= nil then return cached end package.loaded[key] = __loading if __main then __loading.script = key package.path = './lua/?.lua;./lua/?/init.lua;' .. package.path if vim then vim.opt.rtp:prepend '.' end end local value = body(__main and __arg or {}, ...) if value == nil then value = true end package.loaded[key] = value return value end) --[[@as fun<T>(key: string, body: fun(arg: string[], ...): T, ...): T]] return __load("nvelope/2:https://github.com/jrop/img.nvim@de576d66db8b739ce4556f7c1ebd77f9433648f6:img/placement.lua", function(__arg, ...) local arg = __arg --- Project an image's anchor into concrete screen placements.
---
--- A placement is a function from a box to the slots it occupies on screen,
--- grouped by where they are: a window id, or `editor` for the grid. The image
--- owns the placement map and the drawing loop; these functions only answer where
--- the image should appear right now, which keeps the flicker-free replacement
--- and stale-placement cleanup in one place.
---
--- Each resolver finds the image's full box and the region it may paint in, such
--- as a window's text area. The slot is their overlap: a box that runs past the
--- region shows only the part inside it, so an image scrolling out of a window
--- stays visible until its last row leaves, and never paints over a statusline.
--- With `under_floats`, the floats above the box are left out too, so one box
--- can occupy several slots in one window.

local M = {}

--- One concrete placement on the terminal grid, and the part of the source it
--- shows.
--- @class img.Slot
--- @field row integer 1-based screen row.
--- @field col integer 1-based screen column.
--- @field width integer Width in screen cells.
--- @field height integer Height in screen cells.
--- @field x integer Left edge of the source rectangle shown, in source pixels.
--- @field y integer Top edge of the source rectangle shown, in source pixels.
--- @field w integer Width of the source rectangle shown, in source pixels.
--- @field h integer Height of the source rectangle shown, in source pixels.

--- A rectangle of screen cells.
--- @class img.Rect
--- @field row integer 1-based screen row.
--- @field col integer 1-based screen column.
--- @field width integer
--- @field height integer

--- What a placement places: an image's box, as of one projection.
--- @class img.Box
--- @field bufnr? integer The buffer a buffer placement anchors in.
--- @field win? integer The window a window placement anchors in.
--- @field row integer 0-based row in the placement's space.
--- @field col integer 0-based column in the placement's space.
--- @field width integer Screen cells.
--- @field height integer Screen cells.
--- @field source img.Source The pixels the box shows, which a slot crops.
--- @field under_floats boolean Leave out the cells floats above the box cover.

--- @alias img.Placement fun(box: img.Box, screen: img.Screen): table<string|integer, img.Slot[]>

--- @param v number
--- @return integer
local function round(v) return math.floor(v + 0.5) end

--- The cells two rectangles share, or nil when they share none.
--- @param a img.Rect
--- @param b img.Rect
--- @return img.Rect?
local function intersect(a, b)
  local top = math.max(a.row, b.row)
  local bottom = math.min(a.row + a.height, b.row + b.height)
  local left = math.max(a.col, b.col)
  local right = math.min(a.col + a.width, b.col + b.width)
  if bottom <= top or right <= left then return nil end
  return { row = top, col = left, width = right - left, height = bottom - top }
end

--- `rect` without the cells of `hole`, as up to four rectangles: the full-width
--- rows above and below the hole, then the parts left and right of it.
--- @param rect img.Rect
--- @param hole img.Rect
--- @return img.Rect[]
local function subtract(rect, hole)
  local shared = intersect(rect, hole)
  if not shared then return { rect } end
  local pieces = {}
  local rect_bottom, rect_right = rect.row + rect.height, rect.col + rect.width
  local shared_bottom, shared_right = shared.row + shared.height, shared.col + shared.width
  if rect.row < shared.row then
    table.insert(
      pieces,
      { row = rect.row, col = rect.col, width = rect.width, height = shared.row - rect.row }
    )
  end
  if shared_bottom < rect_bottom then
    table.insert(pieces, {
      row = shared_bottom,
      col = rect.col,
      width = rect.width,
      height = rect_bottom - shared_bottom,
    })
  end
  if rect.col < shared.col then
    table.insert(
      pieces,
      { row = shared.row, col = rect.col, width = shared.col - rect.col, height = shared.height }
    )
  end
  if shared_right < rect_right then
    table.insert(pieces, {
      row = shared.row,
      col = shared_right,
      width = rect_right - shared_right,
      height = shared.height,
    })
  end
  return pieces
end

--- The screen cells that floats stacked above `zindex` cover, borders and
--- winbars included. A window that is not a float stacks at 0.
--- @param wins integer[]
--- @param zindex integer
--- @return img.Rect[]
local function floats_above(wins, zindex)
  local covers = {}
  for _, win in ipairs(wins) do
    local config = vim.api.nvim_win_get_config(win)
    if config.relative ~= '' and not config.hide and (config.zindex or 0) > zindex then
      local info = assert(vim.fn.getwininfo(win)[1])
      -- getwininfo() places the window at its outer corner but sizes only its
      -- text, so add the border's sides back. The border lists 8 characters
      -- clockwise from the top-left corner, so 2, 4, 6, and 8 are the top,
      -- right, bottom, and left sides; a side is drawn unless it is empty.
      local border = config.border or {}
      local function side(i)
        --- @type string|string[]|nil
        local char = border[i]
        if type(char) == 'table' then char = char[1] end
        return (((char and char ~= '')) and {1} or {0})[1]
      end
      table.insert(covers, {
        row = info.winrow,
        col = info.wincol,
        width = side(8) + info.width + side(4),
        height = side(2) + info.winbar + info.height + side(6),
      })
    end
  end
  return covers
end

--- One window's geometry, as of a screen snapshot.
--- @class img.View
--- @field region img.Rect The window's text area on screen.
--- @field topline integer 1-based first line in view.
--- @field lastline integer 1-based last line fully in view.
--- @field leftcol integer
--- @field zindex integer What the window stacks at: its zindex, or 0.

--- A window's geometry, or nil when the window is not on the grid.
---
--- The first visible text cell is the origin. screenpos() already accounts for
--- borders, winbars, number/sign columns, folds, and the current scroll, which
--- manual winrow/wincol arithmetic cannot do for a bordered float.
--- @param winid integer
--- @return img.View?
local function read_view(winid)
  -- `update` can project before the redraw that recomputes w_botline, and
  -- screenpos() judges visibility against w_botline. An anchor that just
  -- scrolled into view from below would read as invisible (row 0). line('w$')
  -- runs validate_botline_win(), which recomputes it without moving the view,
  -- and it gives the last line in view.
  local lastline = vim.fn.line('w$', winid)
  local info = vim.fn.getwininfo(winid)[1]
  if not info then return nil end
  -- getwininfo() only reports leftcol from 0.11 on.
  --- @type vim.fn.winsaveview.ret
  local saved = vim.api.nvim_win_call(winid, vim.fn.winsaveview)
  local origin = vim.fn.screenpos(winid, saved.topline, saved.leftcol + 1)
  if origin.row == 0 then return nil end
  return {
    region = {
      row = origin.row,
      col = origin.col,
      width = info.width - info.textoff,
      height = info.height,
    },
    topline = saved.topline,
    lastline = lastline,
    leftcol = saved.leftcol,
    zindex = vim.api.nvim_win_get_config(winid).zindex or 0,
  }
end

--- The screen as of one projection pass. Every image projected in the pass
--- shares it, so each window's geometry is read once rather than once per
--- image.
--- @class img.Screen
--- @field wins integer[] The current tabpage's windows.
--- @field private views table<integer, img.View|false>
--- @field private covers table<integer, img.Rect[]>
local Screen = {}
Screen.__index = Screen

--- A snapshot of the screen as it is now. It goes stale as soon as the layout
--- changes, so take one per pass.
--- @return img.Screen
function M.screen()
  return setmetatable({ wins = vim.api.nvim_tabpage_list_wins(0), views = {}, covers = {} }, Screen)
end

--- @param winid integer
--- @return img.View?
function Screen:view(winid)
  local view = self.views[winid]
  if view == nil then
    view = read_view(winid) or false
    self.views[winid] = view
  end
  return view or nil
end

--- @param zindex integer
--- @return img.Rect[]
function Screen:floats_above(zindex)
  local covers = self.covers[zindex] or floats_above(self.wins, zindex)
  self.covers[zindex] = covers
  return covers
end

--- The parts of `rect` inside `region` and, when the box asks, outside the
--- floats stacked above `zindex`, as slots.
---
--- The terminal crops in source pixels, so each visible cell edge maps to the
--- source pixel at the same fraction of the box. Rounding both edges, rather
--- than an edge and a width, keeps the rectangle inside the source's edges.
--- @param box img.Box
--- @param rect img.Rect Where the whole image would be on screen.
--- @param region img.Rect
--- @param zindex integer What the box stacks at: its window's zindex, or 0.
--- @param screen img.Screen
--- @return img.Slot[]
local function clip(box, rect, region, zindex, screen)
  local visible = intersect(rect, region)
  if not visible then return {} end
  local pieces = { visible }
  for _, cover in ipairs(box.under_floats and screen:floats_above(zindex) or {}) do
    local uncovered = {}
    for _, piece in ipairs(pieces) do
      vim.list_extend(uncovered, subtract(piece, cover))
    end
    pieces = uncovered
  end

  local px_per_col = box.source.width / rect.width
  local px_per_row = box.source.height / rect.height
  return vim.tbl_map(function(piece)
    local x0 = round((piece.col - rect.col) * px_per_col)
    local x1 = round((piece.col + piece.width - rect.col) * px_per_col)
    local y0 = round((piece.row - rect.row) * px_per_row)
    local y1 = round((piece.row + piece.height - rect.row) * px_per_row)
    return {
      row = piece.row,
      col = piece.col,
      width = piece.width,
      height = piece.height,
      x = x0,
      y = y0,
      w = x1 - x0,
      h = y1 - y0,
    }
  end, pieces)
end

--- @param winid integer
--- @param first integer 0-based.
--- @param last integer 0-based, inclusive.
--- @return integer
local function text_rows(winid, first, last)
  return vim.api.nvim_win_text_height(winid, { start_row = first, end_row = last }).all
end

--- Screen rows from the window's first text row down to buffer line `row`
--- (0-based), negative when the line is above the window, or nil when an image
--- `height` rows tall starting there ends above the window.
---
--- Counting rows costs time in proportion to the lines counted, and an anchor
--- far above the window has hundreds. The `height` lines just above the window
--- fill at least `height` rows unless folds or conceal collapse them, so they
--- settle most anchors, and only a collapsed stretch needs the full count.
--- @param winid integer
--- @param topline integer 1-based.
--- @param row integer
--- @param height integer
--- @return integer?
local function rows_below_top(winid, topline, row, height)
  local top = topline - 1
  if row >= top then return ((row == top) and {0} or {text_rows(winid, top, row - 1)})[1] end
  local near = math.max(row, top - height)
  local rows = text_rows(winid, near, top - 1)
  if rows >= height then return nil end
  if near > row then rows = text_rows(winid, row, top - 1) end
  return -rows
end

--- The pieces of a buffer box in one window showing its buffer.
--- @param box img.Box
--- @param bufnr integer
--- @param winid integer
--- @param screen img.Screen
--- @return img.Slot[]
local function buffer_slots(box, bufnr, winid, screen)
  local view = screen:view(winid)
  -- The line after the last full one may still show its top rows.
  if not view or box.row > view.lastline then return {} end
  -- Deleting every line leaves the buffer's extmarks one row past its end.
  if box.row >= vim.api.nvim_buf_line_count(bufnr) then return {} end

  local rect = { row = 0, col = 0, width = box.width, height = box.height }
  local pos = vim.fn.screenpos(winid, box.row + 1, box.col + 1)
  if pos.row > 0 then
    rect.row, rect.col = pos.row, pos.col
  else
    -- screenpos() only answers for a cell on screen. An anchor scrolled out of
    -- view may still have part of its image in view, so count the rows and
    -- columns between it and the window's first text cell instead.
    local rows = rows_below_top(winid, view.topline, box.row, box.height)
    if not rows then return {} end
    local line = vim.api.nvim_buf_get_lines(bufnr, box.row, box.row + 1, false)[1] or ''
    rect.row = view.region.row + rows
    rect.col = view.region.col + vim.fn.strdisplaywidth(line:sub(1, box.col)) - view.leftcol
  end
  return clip(box, rect, view.region, view.zindex, screen)
end

--- Paint at a buffer cell in every window on the current tabpage showing it.
--- @param box img.Box
--- @param screen img.Screen
--- @return table<integer, img.Slot[]>
local function buffer(box, screen)
  local slots = {} --- @type table<integer, img.Slot[]>
  local bufnr = box.bufnr
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then return slots end

  for _, winid in ipairs(screen.wins) do
    if vim.api.nvim_win_get_buf(winid) == bufnr then
      slots[winid] = buffer_slots(box, bufnr, winid, screen)
    end
  end
  return slots
end

--- Paint at a fixed offset inside one window's text area.
---
--- Scrolling does not move the image: a window placement is for HUDs and other
--- overlays that belong to the window rectangle, not to its buffer text.
--- @param box img.Box
--- @param screen img.Screen
--- @return table<integer, img.Slot[]>
local function window(box, screen)
  local winid = box.win
  if not winid or not vim.tbl_contains(screen.wins, winid) then return {} end
  local view = screen:view(winid)
  if not view then return {} end

  local rect = {
    row = view.region.row + box.row,
    col = view.region.col + box.col,
    width = box.width,
    height = box.height,
  }
  return { [winid] = clip(box, rect, view.region, view.zindex, screen) }
end

--- Paint at an offset from the editor grid's top-left corner.
--- @param box img.Box
--- @param screen img.Screen
--- @return table<string, img.Slot[]>
local function editor(box, screen)
  local ui = vim.api.nvim_list_uis()[1]
  local grid = {
    row = 1,
    col = 1,
    width = ((ui ~= nil or nil) and ui.width) or vim.o.columns,
    height = ((ui ~= nil or nil) and ui.height) or vim.o.lines,
  }
  local rect = { row = box.row + 1, col = box.col + 1, width = box.width, height = box.height }
  -- An editor image belongs to no window, so every float stacks above it.
  return { editor = clip(box, rect, grid, 0, screen) }
end

M.buffer = buffer
M.window = window
M.editor = editor

return M
end, ...)
---@diagnostic disable
