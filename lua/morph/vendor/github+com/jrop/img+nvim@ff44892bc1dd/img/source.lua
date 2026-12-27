local __loading = package.loaded['nvelope/2'] or {} package.loaded['nvelope/2'] = __loading local __arg = arg local __main = __arg ~= nil and __arg[0] ~= nil and debug.getinfo(1, 'S').source == '@' .. __arg[0] local __load = (function(key, body, ...) local cached = package.loaded[key] if cached == __loading then if __loading.script == key then return body({}, ...) end error("loop or previous error loading module '" .. key .. "'", 2) end if cached ~= nil then return cached end package.loaded[key] = __loading if __main then __loading.script = key package.path = './lua/?.lua;./lua/?/init.lua;' .. package.path if vim then vim.opt.rtp:prepend '.' end end local value = body(__main and __arg or {}, ...) if value == nil then value = true end package.loaded[key] = value return value end) --[[@as fun<T>(key: string, body: fun(arg: string[], ...): T, ...): T]] return __load("nvelope/2:https://github.com/jrop/img.nvim@ff44892bc1dd8f3b2a83c2008e2471ce9fa7e2c5:img/source.lua", function(__arg, ...) local arg = __arg --- The pixels an image shows, checked once when the caller names them.
---
--- A source knows its pixel size because cropping needs it: the terminal crops
--- in source pixels, while placement works in screen cells.

local M = {}

--- Pixels held in memory.
--- @class img.Source.Bytes
--- @field kind 'png'|'rgba'
--- @field bytes string
--- @field width integer Pixels.
--- @field height integer Pixels.

--- A PNG on disk, whose pixels are never loaded unless the terminal cannot read it.
--- @class img.Source.File
--- @field kind 'file'
--- @field path string
--- @field stamp string The file's mtime and size when named, standing in for its pixels.
--- @field width integer Pixels.
--- @field height integer Pixels.

--- @alias img.Source img.Source.Bytes|img.Source.File

--- @param s string
--- @param at integer 1-based offset of a big-endian 32-bit integer.
--- @return integer
local function be32(s, at)
  local value = 0
  for i = at, at + 3 do
    value = value * 256 + assert(s:byte(i))
  end
  return value
end

local PNG_SIGNATURE = '\137PNG\r\n\26\n'

--- The pixel size from a PNG's first 24 bytes: the signature, then the IHDR
--- chunk, which the format requires to come first.
--- @param header string
--- @param who string The constructor to name in the error.
--- @return integer width
--- @return integer height
local function png_size(header, who)
  if header:sub(1, 8) ~= PNG_SIGNATURE or header:sub(13, 16) ~= 'IHDR' or #header < 24 then
    error(who .. ': not a PNG', 3)
  end
  return be32(header, 17), be32(header, 21)
end

--- @param bytes string
--- @return img.Source.Bytes
function M.png(bytes)
  local width, height = png_size(bytes, 'img.png')
  return { kind = 'png', bytes = bytes, width = width, height = height }
end

--- Raw pixels carry no header, so the caller states the size, and a length that
--- disagrees with it fails here rather than as a garbled image.
--- @param bytes string Four bytes per pixel, row-major.
--- @param width integer
--- @param height integer
--- @return img.Source.Bytes
function M.rgba(bytes, width, height)
  local want = width * height * 4
  if #bytes ~= want then
    error(
      ('img.rgba: %d bytes is not %dx%d RGBA (%d bytes)'):format(#bytes, width, height, want),
      2
    )
  end
  return { kind = 'rgba', bytes = bytes, width = width, height = height }
end

--- A file source reads only the header: the terminal can read the file itself,
--- so loading the pixels here would be wasted on a local terminal.
--- @param path string
--- @return img.Source.File
function M.file(path)
  local f = io.open(path, 'rb')
  if not f then error('img.file: cannot read ' .. path, 2) end
  local header = f:read(24) or ''
  f:close()
  local width, height = png_size(header, 'img.file')
  local stat = assert(vim.uv.fs_stat(path))
  local stamp = ('%d.%d:%d'):format(stat.mtime.sec, stat.mtime.nsec, stat.size)
  return { kind = 'file', path = path, width = width, height = height, stamp = stamp }
end

--- Whether two sources hold the same pixels, so an image need not upload again.
--- LuaJIT interns strings, so comparing two frames' bytes is a pointer compare.
--- A file's pixels are never loaded, so its stamp stands in for them.
--- @param a img.Source
--- @param b img.Source
--- @return boolean
function M.same(a, b)
  return a.kind == b.kind and a.bytes == b.bytes and a.path == b.path and a.stamp == b.stamp
end

return M
end, ...)
---@diagnostic disable
