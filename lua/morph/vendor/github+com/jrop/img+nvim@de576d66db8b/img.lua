local __loading = package.loaded['nvelope/2'] or {} package.loaded['nvelope/2'] = __loading local __arg = arg local __main = __arg ~= nil and __arg[0] ~= nil and debug.getinfo(1, 'S').source == '@' .. __arg[0] local __load = (function(key, body, ...) local cached = package.loaded[key] if cached == __loading then if __loading.script == key then return body({}, ...) end error("loop or previous error loading module '" .. key .. "'", 2) end if cached ~= nil then return cached end package.loaded[key] = __loading if __main then __loading.script = key package.path = './lua/?.lua;./lua/?/init.lua;' .. package.path if vim then vim.opt.rtp:prepend '.' end end local value = body(__main and __arg or {}, ...) if value == nil then value = true end package.loaded[key] = value return value end) --[[@as fun<T>(key: string, body: fun(arg: string[], ...): T, ...): T]] return __load("nvelope/2:https://github.com/jrop/img.nvim@de576d66db8b739ce4556f7c1ebd77f9433648f6:img.lua", function(__arg, ...) local arg = __arg --- Translate a placement anchor into kitty graphics placements.
---
--- The library supports three anchors: a buffer cell painted in every window
--- showing that buffer, a fixed offset inside one window's text area, and an
--- absolute offset on the editor grid. A placement is a plain function that
--- answers which screen cells the image occupies right now; this module owns the
--- placement-to-window map, the drawing loop, and the redraw that drives it.
---
--- The library owns the map because the terminal paints in absolute screen cells:
--- a window that scrolls the anchor out of view, closes, or moves to another
--- tabpage must have its placement deleted, and callers should not have to
--- reimplement that bookkeeping.
--- @class img
local M = {}

local Kitty = require 'morph.vendor.github+com.jrop.img+nvim@de576d66db8b.img.kitty'
local Placements = require 'morph.vendor.github+com.jrop.img+nvim@de576d66db8b.img.placement'
local Source = require 'morph.vendor.github+com.jrop.img+nvim@de576d66db8b.img.source'
local Tty = require 'morph.vendor.github+com.jrop.img+nvim@de576d66db8b.img.tty'
local types = require 'morph.vendor.github+com.jrop.img+nvim@de576d66db8b.img.types'

M.png = Source.png
M.rgba = Source.rgba
M.file = Source.file

--- Every image not yet deleted, which the pass after each redraw projects.
--- @type table<img.Image, true>
local live = {}

local PIN = vim.api.nvim_create_namespace ''

-- Each plugin that vendors img loads its own copy, and creating an augroup by a
-- name another copy uses would clear that copy's handlers. An anonymous
-- namespace's id is unique in the session, so it makes this copy's group so too.
local LAYOUT = vim.api.nvim_create_namespace ''
local GROUP = vim.api.nvim_create_augroup('img.' .. LAYOUT, {})

--- The placement id of the virtual placement that keeps an upload's pixels. A
--- visible placement counts up from 1 and never reaches it.
local KEEPALIVE = 0xFFFFFFFF

-- Images must go with Neovim, but on exit the window and buffer events that
-- delete them do not fire for every window and buffer. Outside tmux, the
-- terminal drops them anyway with the alternate screen Neovim leaves. Inside
-- tmux, the outer terminal never sees that screen switch, so the images stay on
-- its normal screen until a delete removes them.
--
-- The deletes must reach tmux while passthrough is still on, so `img.kitty`
-- restores `allow-passthrough` only at `VimLeave`, which comes later.
vim.api.nvim_create_autocmd('VimLeavePre', {
  group = GROUP,
  callback = function()
    for image in pairs(live) do
      image:delete()
    end
  end,
})

--- How many times the terminal may have cleared its screen. An upload made
--- before the latest clear may be gone from the terminal.
local clears = 0

-- After a terminal resize, Neovim's UI clears the whole screen, and some
-- terminals (Ghostty) delete the images on screen with it, pixels included. A
-- put of such an id then shows nothing, and `q=2` hides the error. So treat
-- every upload as gone and send the pixels again. The resize's redraw, and the
-- pass that goes with it, come after this count goes up.
vim.api.nvim_create_autocmd('VimResized', {
  group = GROUP,
  callback = function() clears = clears + (1) end,
})

--- Virtual images replaced by new pixels, which the caller's text named until
--- the update. Each goes after the next redraw, which draws the new text.
--- @type integer[]
local replaced_virtual = {}

local function after_redraw()
  local screen = Placements.screen()
  for image in pairs(live) do
    image:_project(screen)
  end
  for _, id in ipairs(replaced_virtual) do
    Kitty.delete(id)
  end
  replaced_virtual = {}
end

local pending = false

-- Anything that moves text on screen makes Neovim redraw: a scroll, a resize, a
-- tab switch, a float, `:wincmd H`, a sign column that opens, an edit that moves
-- an extmark. So after each redraw, project every image against one snapshot
-- of the screen. A pass puts every piece again, about 75 bytes each, so a full
-- clear cannot leave one missing, and it causes no redraw.
--
-- The pass waits for the event loop, so the redraws before it share it, and
-- the redraw has settled its geometry: Neovim positions a float it just opened
-- only after the redraw's last callback, and reads it one row off until then.
-- Older versions also write to the terminal directly, and a write in the middle
-- of a redraw can split Neovim's own output.
--
-- From 0.12 on, the writes go out in order with the redraw's text, so the pass
-- also runs at the end of the redraw itself. A scrolled image then moves on the
-- same frame as its text, and the later pass corrects a new float's cut.
vim.api.nvim_set_decoration_provider(LAYOUT, {
  on_end = function()
    if vim.api.nvim_ui_send then after_redraw() end
    if pending then return end
    pending = true
    vim.schedule(function()
      pending = false
      after_redraw()
    end)
  end,
})

--- An image's anchor is fixed when it is created. To show one somewhere else,
--- delete it and create another.
--- @class (exact) img.NewOpts
--- @field bufnr? integer Buffer to anchor in, or the image's lifetime owner.
--- @field win? integer Window to anchor in; for a window image only.

--- Geometry and source fields for an update. Omitted fields keep their current
--- values.
---
--- `row` and `col` are 0-based positions in the placement's space: a buffer
--- cell, an offset from a window's text area, or an offset from the editor grid.
--- `width` and `height` are always screen cells.
---
--- A buffer image always follows an extmark, so edits carry it along with its
--- text. A buffer `row` and `col` place an extmark the library owns and deletes
--- with the image; the row must exist, and a column past the end of the line
--- means the end of the line. An `extmark` of the caller's is followed instead,
--- and the library never deletes it. Edits move either one on screen by
--- themselves, but moving or deleting the caller's extmark through the extmark
--- API redraws nothing, so call `update` after doing so.
--- @class (exact) img.UpdateOpts
--- @field src? img.Source From `img.png`, `img.rgba`, or `img.file`.
--- @field row? integer 0-based row in the placement's space.
--- @field col? integer 0-based column in the placement's space.
--- @field extmark? { ns: integer, id: integer } An extmark in a buffer image's buffer to follow, in place of `row` and `col`.
--- @field width? integer Box width, in screen cells.
--- @field height? integer Box height, in screen cells.
--- @field zindex? integer Stacking order among images.
--- @field under_floats? boolean Leave out the cells that floating windows above
--- the image's window cover, so the image never paints over them. On unless set
--- to false.

--- @class img.Image
--- @field private placement img.Placement
--- @field private bufnr? integer
--- @field private win? integer
--- @field private row? integer A window or editor image's offset.
--- @field private col? integer A window or editor image's offset.
--- @field private mark? { bufnr: integer, ns: integer, id: integer } The extmark a buffer image follows, which it deletes only when it is in the library's own namespace.
--- @field private width? integer
--- @field private height? integer
--- @field private zindex integer
--- @field private under_floats boolean
--- @field private source? img.Source
--- @field private upload? { id: integer, source: img.Source, clears: integer } The terminal's copy of a source, and the screen clears it has seen.
--- @field private placements table<string, integer> Slot key -> placement id.
--- @field private next_placement integer
--- @field private alive boolean
--- @field private buffer_autocmd_id? integer
--- @field private window_autocmd_id? integer
local Image = {}
Image.__index = Image

--- A user setting that turns a feature on or off, where nil means "find out".
--- @alias img.Setting boolean?

--- The setting `vim.g[name]`, which must be a boolean or nil.
--- @param name 'img'|'img_placeholders'
--- @return boolean?
local function setting(name) return types.check(vim.g[name], 'img.Setting', 'vim.g.' .. name) end

--- Whether the terminal shows kitty graphics. The probe blocks for up to a
--- second, so callers should do this once per mount, not per render.
---
--- Before Neovim 0.12, and inside tmux, the terminal cannot be asked, so this
--- assumes it shows graphics and warns once per session. `vim.g.img = true`
--- silences the warning, and `vim.g.img = false` turns graphics off without
--- asking, e.g. for a terminal that answers the probe and then draws nothing.
--- @return boolean
function M.available()
  local enabled = setting 'img'
  if enabled == false then return false end
  local supported = Kitty.supported()
  if supported ~= nil then return supported end
  if enabled == nil and not M._warned then
    M._warned = true
    vim.api.nvim_echo({
      {
        'img: this Neovim (before 0.12) or tmux cannot ask the terminal whether it shows images. '
          .. 'Set vim.g.img = true if images show, or false to turn them off.',
        'WarningMsg',
      },
    }, true, {})
  end
  return true
end

M._warned = false

--- Whether the terminal is known to show Unicode placeholders, from what is
--- known already, without asking it.
--- @return boolean
local function shows_placeholders()
  local placeholders = setting 'img_placeholders'
  if placeholders ~= nil then return placeholders end
  return vim.env.TERM_PROGRAM == 'ghostty' or Kitty._placeholders == true
end

--- Whether to show images through Unicode placeholders, with `img.virtual`. Kitty says
--- so in its answer to the probe `available` makes, and Ghostty is known by
--- `$TERM_PROGRAM`, since it does not say.
---
--- Elsewhere, and where the terminal cannot be asked (before Neovim 0.12, inside
--- tmux, Ghostty over SSH), this is false. It is also false where the terminal
--- does not report its size in pixels, such as Herdr. An image is then drawn for a
--- guessed cell size and scaled, and a terminal that scales each row of
--- placeholders by itself shows a seam between rows.
---
--- `vim.g.img_placeholders` overrides it in either direction; a wrong `true`
--- shows private-use glyphs, not an image.
--- @return boolean
function M.placeholders()
  if setting 'img_placeholders' == nil then
    if setting 'img' == false or not Tty.reports_pixels() then return false end
    Kitty.supported()
  end
  return shows_placeholders()
end

--- The size of one terminal cell, in pixels. An image of `cols * w` by
--- `rows * h` pixels fills a box of `cols` by `rows` cells exactly, so the
--- terminal shows it without scaling.
--- @return integer w
--- @return integer h
function M.cell_size() return Tty.cell_size() end

--- @param bufnr? integer
--- @return integer
local function resolve_bufnr(bufnr)
  if bufnr == nil or bufnr == 0 then return vim.api.nvim_get_current_buf() end
  return bufnr
end

--- @param win? integer
--- @return integer
local function resolve_win(win)
  if win == nil or win == 0 then return vim.api.nvim_get_current_win() end
  return win
end

--- @param placement img.Placement
--- @param bufnr? integer
--- @param win? integer
--- @return img.Image
local function new(placement, bufnr, win)
  local self = setmetatable({
    placement = placement,
    bufnr = bufnr,
    win = win,
    zindex = 0,
    under_floats = true,
    placements = {},
    next_placement = 0,
    alive = true,
  }, Image)
  self:_attach()
  return self
end

--- Create an image anchored to a buffer cell. Nothing is painted until a source
--- and a complete box have been supplied to `update`.
--- @class (exact) img.BufferOpts
--- @field bufnr? integer Buffer to anchor in, or the image's lifetime owner.

--- @param opts? img.BufferOpts
--- @return img.Image
function M.buffer(opts)
  opts = opts or {}
  types.check(opts, 'img.BufferOpts', 'img.buffer opts')
  return new(Placements.buffer, resolve_bufnr(opts.bufnr))
end

--- Create an image anchored to a fixed offset inside one window.
--- @param opts? img.NewOpts
--- @return img.Image
function M.window(opts)
  opts = opts or {}
  types.check(opts, 'img.NewOpts', 'img.window opts')
  return new(Placements.window, opts.bufnr, resolve_win(opts.win))
end

--- Create an image anchored to the editor grid.
--- @param opts? img.BufferOpts
--- @return img.Image
function M.editor(opts)
  opts = opts or {}
  types.check(opts, 'img.BufferOpts', 'img.editor opts')
  return new(Placements.editor, opts.bufnr)
end

--- Merge the provided fields and redraw.
--- @param opts? img.UpdateOpts
function Image:update(opts)
  if not self.alive then return end
  opts = opts or {}
  types.check(opts, 'img.UpdateOpts', 'image:update opts')

  -- A partial update leaves an omitted source alone. Removing the image is
  -- `delete()`, not an update with an empty source.
  if opts.src ~= nil then self.source = opts.src end
  self:_anchor(opts)
  if opts.width ~= nil then self.width = opts.width end
  if opts.height ~= nil then self.height = opts.height end
  if opts.zindex ~= nil then self.zindex = opts.zindex end
  if opts.under_floats ~= nil then self.under_floats = opts.under_floats end

  self:_project(Placements.screen())
end

--- Remove every placement and tracking autocmd. Idempotent.
function Image:delete()
  if not self.alive then return end
  self.alive = false
  self:_remove_all()
  self:_detach()
end

--- Project the current box and source onto every slot the placement resolves.
--- Runs from `update` and from the pass after each redraw.
--- @param screen img.Screen
function Image:_project(screen)
  if not self.alive then return end
  local row, col = self:_cell()

  -- Nothing to paint, or no complete box yet: remove whatever is on screen.
  local source = self.source
  if not source or row == nil or col == nil or self.width == nil or self.height == nil then
    self:_remove_all()
    return
  end

  --- @type img.Box
  local box = {
    bufnr = self.bufnr,
    win = self.win,
    row = row,
    col = col,
    width = self.width,
    height = self.height,
    source = source,
    under_floats = self.under_floats,
  }
  -- Key each slot by where it is and its place there, so a slot that stays
  -- keeps its placement from one projection to the next.
  local slots = {} --- @type table<string, img.Slot>
  for where, pieces in pairs(self.placement(box, screen)) do
    for i, piece in ipairs(pieces) do
      slots[where .. ':' .. i] = piece
    end
  end
  local upload = self.upload
  local current =
    ((upload and upload.clears == clears and Source.same(upload.source, source)) and {upload} or {nil})[1]
  if next(slots) == nil then
    -- Keep pixels that are still current, so scrolling back needs only a put.
    if current then
      self:_remove_placements(current.id)
    else
      self:_remove_all()
    end
    return
  end

  -- New pixels go up under a new id, and the old image is deleted only after
  -- every slot shows the new one. Deleting first would let the terminal paint a
  -- frame with nothing there, which reads as a flicker on every animated frame.
  local replaced --- @type integer?
  if not current then
    replaced = ((upload ~= nil or nil) and upload.id)
    current = { id = Kitty.new_id(), source = source, clears = clears }
    self.upload = current
    Kitty.transmit(current.id, source)
    -- A full clear drops the visible placements, and the terminal then frees an
    -- image left with none, pixels included. It never drops a virtual one, so
    -- one that draws nothing keeps the pixels, for the next pass to put again.
    -- A terminal without placeholders would draw it at the cursor instead.
    if shows_placeholders() then Kitty.place_virtual(current.id, KEEPALIVE, 1, 1) end
    -- The old placements belong to the replaced image and go with it below.
    self.placements = {}
  end

  -- Every slot is put again, even one that did not move: Neovim's full clears
  -- (<C-l>, :redraw!, startup) fire no event, and the terminal drops the
  -- visible placements with them.
  for key, slot in pairs(slots) do
    if not self.placements[key] then
      do local __nvl_object = self; __nvl_object.next_placement = __nvl_object.next_placement + (1) end
      self.placements[key] = self.next_placement
    end
    Kitty.put(current.id, self.placements[key], slot, self.zindex)
  end

  -- Slots that closed, stopped showing the buffer, or moved off-grid.
  for key, placement in pairs(self.placements) do
    if not slots[key] then
      Kitty.delete_placement(current.id, placement)
      self.placements[key] = nil
    end
  end
  if replaced then Kitty.delete(replaced) end
end

--- @private
--- Apply the anchor fields of an update.
--- @param opts img.UpdateOpts
function Image:_anchor(opts)
  if self.placement ~= Placements.buffer then
    if opts.extmark then error('img: only a buffer image can follow an extmark', 3) end
    if opts.row ~= nil then self.row = opts.row end
    if opts.col ~= nil then self.col = opts.col end
    return
  end
  if opts.extmark then
    if opts.row ~= nil or opts.col ~= nil then
      error('img: pass extmark or row/col, not both', 3)
    end
    self:_follow(opts.extmark)
    return
  end
  if opts.row ~= nil or opts.col ~= nil then self:_pin(opts.row, opts.col) end
end

--- @private
--- The anchor cell now. A buffer image's is where its extmark is, and it has
--- none before it is placed or after the caller deletes the extmark.
--- @return integer? row
--- @return integer? col
function Image:_cell()
  if self.placement ~= Placements.buffer then return self.row, self.col end
  local mark = self.mark
  if not mark then return nil, nil end
  local pos = vim.api.nvim_buf_get_extmark_by_id(mark.bufnr, mark.ns, mark.id, {})
  return pos[1], pos[2]
end

--- @private
--- Place the library's own extmark at a buffer cell. An omitted row or column
--- keeps the current one.
--- @param row? integer
--- @param col? integer
function Image:_pin(row, col)
  local now_row, now_col = self:_cell()
  row, col = row or now_row, col or now_col
  if row == nil or col == nil then error('img: place a buffer image with both row and col', 4) end
  local bufnr = self.bufnr --[[@as integer]]
  local line = vim.api.nvim_buf_get_lines(bufnr, row, row + 1, true)[1] or ''
  local own = ((self.mark and self.mark.ns == PIN) and {self.mark.id} or {nil})[1]
  local id = vim.api.nvim_buf_set_extmark(bufnr, PIN, row, math.min(col, #line), { id = own })
  self.mark = { bufnr = bufnr, ns = PIN, id = id }
end

--- @private
--- Follow the caller's extmark in place of the library's own.
--- @param extmark { ns: integer, id: integer }
function Image:_follow(extmark)
  local bufnr = self.bufnr --[[@as integer]]
  if not vim.api.nvim_buf_get_extmark_by_id(bufnr, extmark.ns, extmark.id, {})[1] then
    error(
      ('img: buffer %d has no extmark %d in namespace %d'):format(bufnr, extmark.id, extmark.ns),
      4
    )
  end
  self:_unmark()
  self.mark = { bufnr = bufnr, ns = extmark.ns, id = extmark.id }
end

--- @private
--- Stop following the extmark, and delete it when it is the library's own.
function Image:_unmark()
  local mark = self.mark
  if not mark then return end
  self.mark = nil
  if mark.ns == PIN then vim.api.nvim_buf_del_extmark(mark.bufnr, PIN, mark.id) end
end

--- @private
--- Remove every placement and keep the uploaded image for later puts.
--- @param id integer The uploaded image.
function Image:_remove_placements(id)
  for key, placement in pairs(self.placements) do
    Kitty.delete_placement(id, placement)
    self.placements[key] = nil
  end
end

--- @private
--- Remove every placement and the uploaded image.
function Image:_remove_all()
  if self.upload then Kitty.delete(self.upload.id) end
  self.upload = nil
  self.placements = {}
end

--- @private
--- Include the image in the pass after each redraw, and register its lifetime
--- autocmds.
function Image:_attach()
  live[self] = true

  -- A placement cannot outlive the buffer that owns it, and a standalone caller
  -- may never call delete(). Tear it down when the buffer goes away.
  if self.bufnr and vim.api.nvim_buf_is_valid(self.bufnr) then
    self.buffer_autocmd_id = vim.api.nvim_create_autocmd(
      { 'BufDelete', 'BufUnload', 'BufWipeout' },
      { buffer = self.bufnr, callback = function() self:delete() end }
    )
  end

  -- A window placement is bound to one window; closing that window has the same
  -- terminal effect as wiping a buffer.
  if self.win and vim.api.nvim_win_is_valid(self.win) then
    self.window_autocmd_id = vim.api.nvim_create_autocmd('WinClosed', {
      pattern = tostring(self.win),
      callback = function() self:delete() end,
    })
  end
end

--- @private
--- Stop tracking the image, and remove its lifetime autocmds.
function Image:_detach()
  live[self] = nil
  self:_unmark()
  if self.buffer_autocmd_id then
    pcall(vim.api.nvim_del_autocmd, self.buffer_autocmd_id)
    self.buffer_autocmd_id = nil
  end
  if not self.window_autocmd_id then return end
  pcall(vim.api.nvim_del_autocmd, self.window_autocmd_id)
  self.window_autocmd_id = nil
end

--------------------------------------------------------------------------------
-- Virtual images
--------------------------------------------------------------------------------

--- @class (exact) img.VirtualOpts
--- @field src img.Source
--- @field cols integer
--- @field rows integer

--- The most cells a virtual image spans in either direction.
M.VIRTUAL_MAX = Kitty.VIRTUAL_MAX

--- An image the terminal shows in the Unicode placeholder cells that name its
--- id. The caller writes `lines()` in cells whose foreground color is `fg`, so
--- the terminal moves the image with them and no pass after a redraw is needed.
--- New pixels change `id` and `fg`, so the caller writes the text again after
--- each update. Nothing ties the image to a buffer or a window, so only
--- `delete` removes it.
--- @class img.Virtual
--- @field id integer The id the placeholder cells encode.
--- @field fg integer The cells' foreground color, as a 24-bit RGB number.
--- @field private source img.Source
--- @field private cols integer
--- @field private rows integer
local Virtual = {}
Virtual.__index = Virtual

--- @param cols integer
--- @param rows integer
local function check_box(cols, rows)
  if cols > M.VIRTUAL_MAX or rows > M.VIRTUAL_MAX then
    error(
      ('img: a virtual image spans at most %d cells a side, not %dx%d'):format(
        M.VIRTUAL_MAX,
        cols,
        rows
      )
    )
  end
end

--- Upload `src` and place it for the placeholder cells, in a box of `cols` by
--- `rows` cells, at most `VIRTUAL_MAX` a side.
--- @param opts img.VirtualOpts
--- @return img.Virtual
function M.virtual(opts)
  types.check(opts, 'img.VirtualOpts', 'img.virtual opts')
  check_box(opts.cols, opts.rows)
  local id = Kitty.new_id()
  local self = setmetatable(
    { id = id, fg = id % 2 ^ 24, source = opts.src, cols = opts.cols, rows = opts.rows },
    Virtual
  )
  Kitty.transmit(self.id, self.source)
  Kitty.place_virtual(self.id, 1, self.cols, self.rows)
  return self
end

--- Merge the provided fields, and send only what changed.
---
--- New pixels go up under a new id, and the old image stays until the next
--- redraw, so the caller must write the new `lines()` in the new `fg` before
--- it yields. Pixels sent under the old id would drop its placement, and the
--- terminal could paint a frame of empty cells before the place that follows,
--- which reads as a flicker on every animated frame.
--- @class (exact) img.VirtualUpdateOpts
--- @field src? img.Source
--- @field cols? integer
--- @field rows? integer

--- @param opts img.VirtualUpdateOpts
function Virtual:update(opts)
  types.check(opts, 'img.VirtualUpdateOpts', 'virtual:update opts')
  local cols, rows = opts.cols or self.cols, opts.rows or self.rows
  check_box(cols, rows)
  local src = opts.src
  if src and Source.same(src, self.source) then src = nil end
  if not src and cols == self.cols and rows == self.rows then return end
  if src then
    table.insert(replaced_virtual, self.id)
    self.id = Kitty.new_id()
    self.fg = self.id % 2 ^ 24
    self.source = src
    Kitty.transmit(self.id, src)
  end
  self.cols, self.rows = cols, rows
  Kitty.place_virtual(self.id, 1, self.cols, self.rows)
end

--- The placeholder text for the current box: one string of `cols` cells for
--- each of its `rows` rows.
--- @return string[]
function Virtual:lines() return Kitty.placeholder_lines(self.id, self.cols, self.rows) end

--- Remove the image and the terminal's copy of its pixels.
function Virtual:delete() Kitty.delete(self.id) end

return M
end, ...)
---@diagnostic disable
