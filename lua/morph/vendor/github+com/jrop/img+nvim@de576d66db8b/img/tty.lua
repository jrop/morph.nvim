local __loading = package.loaded['nvelope/2'] or {} package.loaded['nvelope/2'] = __loading local __arg = arg local __main = __arg ~= nil and __arg[0] ~= nil and debug.getinfo(1, 'S').source == '@' .. __arg[0] local __load = (function(key, body, ...) local cached = package.loaded[key] if cached == __loading then if __loading.script == key then return body({}, ...) end error("loop or previous error loading module '" .. key .. "'", 2) end if cached ~= nil then return cached end package.loaded[key] = __loading if __main then __loading.script = key package.path = './lua/?.lua;./lua/?/init.lua;' .. package.path if vim then vim.opt.rtp:prepend '.' end end local value = body(__main and __arg or {}, ...) if value == nil then value = true end package.loaded[key] = value return value end) --[[@as fun<T>(key: string, body: fun(arg: string[], ...): T, ...): T]] return __load("nvelope/2:https://github.com/jrop/img.nvim@de576d66db8b739ce4556f7c1ebd77f9433648f6:img/tty.lua", function(__arg, ...) local arg = __arg --- The terminal window's geometry: how many pixels one cell holds, which an
--- image needs to fill its box of cells without being resampled.
---
--- It lives apart from the kitty protocol module because it is not part of
--- the protocol: any image, whatever carries it, looks sharp only when it is
--- sized from the cells it covers.

--- @type table
local ffi = require 'ffi'

local M = {}

-- C declarations share one namespace per Lua state, and two vendored copies
-- of img run this file in that one state, so every declaration here must
-- survive being made again. A named struct tag cannot survive it -- LuaJIT
-- refuses a second definition -- while an identical typedef and function
-- declaration are silently ignored, so the first copy's declarations stand.
-- The private names also keep a plain `ioctl` declared elsewhere, possibly
-- with other types, from deciding how this call is marshalled.
ffi.cdef [[
  typedef struct { unsigned short ws_row, ws_col, ws_xpixel, ws_ypixel; } img_winsize;
  int img_ioctl(int fd, unsigned long request, ...) __asm__("ioctl");
]]

-- The request number differs per platform; BSD-derived systems share macOS's.
local TIOCGWINSZ = ((ffi.os == 'Linux') and {0x5413} or {0x40087468})[1]

--- `img_winsize`, as the type checker should see it.
--- @class img.tty.Winsize
--- @field ws_row integer
--- @field ws_col integer
--- @field ws_xpixel integer
--- @field ws_ypixel integer

--- The terminal window's size, in cells and in pixels.
--- @class img.tty.Window
--- @field rows integer
--- @field cols integer
--- @field width integer Pixels.
--- @field height integer Pixels.

--- Ask the kernel for the terminal window's size.
---
--- The terminal answers CSI 16 t with its cell size, but Neovim's UI keeps
--- such replies to itself, so `TermResponse` never sees them. The window size
--- the kernel holds for the terminal carries the same pixels, and the server's
--- stdout is that terminal on every supported version.
---
--- This is the one system call the module makes, so the specs replace it.
--- @return img.tty.Window? window Nil when stdout is not a terminal.
function M._window()
  -- Windows has no such call; its consoles do not show kitty graphics anyway.
  if ffi.os == 'Windows' then return nil end
  local ws = ffi.new('img_winsize', 0) --[[@as img.tty.Winsize]]
  if ffi.C.img_ioctl(1, TIOCGWINSZ, ws) ~= 0 then return nil end
  return { rows = ws.ws_row, cols = ws.ws_col, width = ws.ws_xpixel, height = ws.ws_ypixel }
end

-- The most common cell size, for a terminal that keeps its pixels to itself.
local FALLBACK_W, FALLBACK_H = 8, 16

--- The window's size, or nil when the terminal keeps its pixels to itself: some
--- leave the pixel fields at zero.
--- @return img.tty.Window?
local function measured_window()
  local window = M._window()
  if not window or window.width == 0 or window.height == 0 then return nil end
  return window
end

--- Whether `cell_size` is the terminal's own answer, not the fallback.
--- @return boolean
function M.reports_pixels() return measured_window() ~= nil end

--- The size of one cell, in pixels.
--- @return integer w
--- @return integer h
function M.cell_size()
  local window = measured_window()
  if not window then return FALLBACK_W, FALLBACK_H end
  return math.floor(window.width / window.cols), math.floor(window.height / window.rows)
end

return M
end, ...)
---@diagnostic disable
