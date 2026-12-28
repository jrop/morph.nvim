local __loading = package.loaded['nvelope/2'] or {} package.loaded['nvelope/2'] = __loading local __arg = arg local __main = __arg ~= nil and __arg[0] ~= nil and debug.getinfo(1, 'S').source == '@' .. __arg[0] local __load = (function(key, body, ...) local cached = package.loaded[key] if cached == __loading then if __loading.script == key then return body({}, ...) end error("loop or previous error loading module '" .. key .. "'", 2) end if cached ~= nil then return cached end package.loaded[key] = __loading if __main then __loading.script = key package.path = './lua/?.lua;./lua/?/init.lua;' .. package.path if vim then vim.opt.rtp:prepend '.' end end local value = body(__main and __arg or {}, ...) if value == nil then value = true end package.loaded[key] = value return value end) --[[@as fun<T>(key: string, body: fun(arg: string[], ...): T, ...): T]] return __load("nvelope/2:https://github.com/jrop/img.nvim@de576d66db8b739ce4556f7c1ebd77f9433648f6:img/kitty.lua", function(__arg, ...) local arg = __arg --- The kitty graphics protocol: the messages img sends and the one path they take
--- to the terminal.
---
--- The terminal keeps an uploaded image under an id until it is deleted, and a
--- put shows a source rectangle of it in a box of cells. Uploading once and
--- putting on every redraw keeps scrolling under a hundred bytes per window.

local M = {}

--------------------------------------------------------------------------------
-- tmux
--------------------------------------------------------------------------------

--- Run a tmux command and return its trimmed output, or nil when it fails.
--- @param args string[]
--- @return string?
local function tmux(args)
  local result = vim.system(vim.list_extend({ 'tmux' }, args), { text = true }):wait()
  if result.code ~= 0 then return nil end
  return vim.trim(result.stdout or '')
end

--- The tmux pane Neovim runs in, set up to pass kitty graphics through.
--- @class img.TmuxPane
--- @field id string The pane id, as in `$TMUX_PANE`.
--- @field row integer Screen rows above the pane in the outer terminal.
--- @field col integer Screen columns left of the pane in the outer terminal.

local pane --- @type img.TmuxPane?

-- Named after an anonymous namespace, whose id is unique in the session, so
-- setting up a pane never clears the handlers of another vendored copy of img.
local TMUX_GROUP = 'img.tmux.' .. vim.api.nvim_create_namespace ''

--- Where the pane sits in the outer terminal. A status line at the top is above
--- `#{pane_top}`, which only counts rows inside the window.
--- @param id string
--- @return integer row
--- @return integer col
local function pane_offset(id)
  local out =
    tmux { 'display', '-p', '-t', id, '#{pane_top} #{pane_left} #{status} #{status-position}' }
  local top, left, status, position = (out or ''):match '^(%d+) (%d+) (%S+) (%S+)$'
  if not top then return 0, 0 end
  local row = tonumber(top) --[[@as integer]]
  local col = tonumber(left) --[[@as integer]]
  if position ~= 'top' or status == 'off' then return row, col end
  -- `#{status}` is `on` for one line, or the number of lines.
  local status_rows = (tonumber(status) or 1) --[[@as integer]]
  return row + status_rows, col
end

--- tmux drops the protocol's messages unless the pane allows passthrough. Turn it
--- on for this pane only, and on exit put back what the pane had: no value of its
--- own means unset it, so the user's global setting applies again. A value
--- someone else set in the meantime is theirs, so it stays.
--- @param id string
--- @param group integer
local function allow_passthrough(id, group)
  local effective = tmux { 'show', '-Apv', '-t', id, 'allow-passthrough' }
  if effective == 'on' or effective == 'all' then return end
  local own = tmux { 'show', '-pv', '-t', id, 'allow-passthrough' } or ''
  tmux { 'set', '-p', '-t', id, 'allow-passthrough', 'on' }

  -- Every copy of img deletes its images at `VimLeavePre`, and tmux must still
  -- pass those deletes through, so the pane's value goes back at `VimLeave`.
  vim.api.nvim_create_autocmd('VimLeave', {
    group = group,
    once = true,
    callback = function()
      if tmux { 'show', '-pv', '-t', id, 'allow-passthrough' } ~= 'on' then return end
      if own == '' then
        tmux { 'set', '-pu', '-t', id, 'allow-passthrough' }
      else
        tmux { 'set', '-p', '-t', id, 'allow-passthrough', own }
      end
    end,
  })
end

--- The pane Neovim runs in, set up on first use, or nil outside tmux.
--- @return img.TmuxPane?
local function tmux_pane()
  local id = vim.env.TMUX_PANE
  if not vim.env.TMUX or not id then return nil end
  if pane and pane.id == id then return pane end

  -- Setting up a pane replaces any earlier pane's exit and resize handlers. A
  -- session's pane never changes, but specs give each run its own, and an
  -- earlier pane's exit handler would otherwise run against the current one.
  local group = vim.api.nvim_create_augroup(TMUX_GROUP, { clear = true })
  allow_passthrough(id, group)
  local row, col = pane_offset(id)
  pane = { id = id, row = row, col = col }
  -- Resizing a split or zooming moves the pane, and Neovim sees both as a resize.
  vim.api.nvim_create_autocmd('VimResized', {
    group = group,
    callback = function()
      local current = pane
      if current then
        current.row, current.col = pane_offset(current.id)
      end
    end,
  })
  return pane
end

--------------------------------------------------------------------------------
-- Writing to the terminal
--------------------------------------------------------------------------------

local tty --- @type uv.uv_tty_t?

--- Send bytes to the terminal.
---
--- From 0.12 on, they go through Neovim's own UI output, which keeps them in
--- order with the redraws they belong to. Older versions have no such path, but
--- when Neovim runs in a terminal, the server's stdout is that terminal. Inside
--- tmux, each write is wrapped so tmux forwards it untouched.
--- @param s string
local function write(s)
  if tmux_pane() then s = '\027Ptmux;' .. s:gsub('\027', '\027\027') .. '\027\\' end
  if vim.api.nvim_ui_send then return vim.api.nvim_ui_send(s) end
  tty = tty or assert(vim.uv.new_tty(1, false))
  tty:write(s)
end

--------------------------------------------------------------------------------
-- Compression
--------------------------------------------------------------------------------

--- The system zlib, or nil when the host has none. The private names bind to
--- zlib's symbols, so they cannot collide with another module's declarations.
--- @type table
local ffi = require 'ffi'

--- @return ffi.namespace*?
local function load_zlib()
  ffi.cdef [[
    unsigned long img_zlib_compressBound(unsigned long sourceLen) __asm__("compressBound");
    int img_zlib_compress2(uint8_t *dest, unsigned long *destLen,
                           const uint8_t *source, unsigned long sourceLen, int level)
      __asm__("compress2");
  ]]
  -- Linux has an unversioned `libz.so` only with zlib's dev package installed.
  for _, name in ipairs { 'z', 'libz.so.1' } do
    --- @type boolean, table
    local ok, lib = pcall(ffi.load, name)
    if ok and pcall(function() return lib.img_zlib_compress2, lib.img_zlib_compressBound end) then
      return lib
    end
  end
end

local zlib = load_zlib()

--- `bytes` as a zlib stream, or nil without a system zlib.
--- @param bytes string
--- @return string?
local function deflate(bytes)
  if not zlib then return nil end
  local size = ffi.new('unsigned long[1]', zlib.img_zlib_compressBound(#bytes)) --[[@as integer[] ]]
  --- @type table
  local out = ffi.new('uint8_t[?]', size[0])
  local rc = zlib.img_zlib_compress2(out, size, bytes, #bytes, -1)
  if rc ~= 0 then error('img: zlib compression failed with code ' .. rc) end
  return ffi.string(out, size[0])
end

--------------------------------------------------------------------------------
-- Messages
--------------------------------------------------------------------------------

--- @param control table<string, string|integer>
--- @param payload? string
--- @return string
local function apc(control, payload)
  local keys = {}
  for key, value in pairs(control) do
    table.insert(keys, key .. '=' .. value)
  end
  return '\027_G' .. table.concat(keys, ',') .. (((payload) and {';' .. payload} or {''})[1]) .. '\027\\'
end

--- Every copy of img, and any other program on the terminal, shares the
--- terminal's one id space, so each copy counts up from its own random start.
--- The start stays below 2^31, which leaves 2^31 ids before the protocol's
--- 32-bit limit.
local next_id = 0
for _, byte in ipairs { assert(vim.uv.random(4)):byte(1, 4) } do
  next_id = (next_id * 256 + byte) % 2147483648
end

--- A fresh image id.
--- @return integer
function M.new_id()
  next_id = next_id + (1)
  return next_id
end

--- The terminal limits one message's payload to 4096 bytes of base64.
local CHUNK = 4096

--- @param control table<string, string|integer>
--- @param bytes string
local function send_base64(control, bytes)
  local data = vim.base64.encode(bytes)
  for at = 1, #data, CHUNK do
    -- Only the first chunk carries the keys; each chunk says whether more follow.
    local keys = ((at == 1) and {control} or {{}})[1]
    keys.m = ((at + CHUNK <= #data) and {1} or {0})[1]
    write(apc(keys, data:sub(at, at + CHUNK - 1)))
  end
end

--- @param bytes string
--- @return string path A temp file holding `bytes`, which the terminal deletes once read.
local function temp_file(bytes)
  -- The terminal only deletes a file whose name carries this marker; Neovim's
  -- own temp directory, removed on exit, catches any file it never reads.
  local path = vim.fn.tempname() .. '-tty-graphics-protocol'
  local f = assert(io.open(path, 'wb'))
  f:write(bytes)
  f:close()
  return path
end

--- @type boolean?
M._reads_files = nil

--- The terminal's answer to the graphics query, once asked.
--- @type boolean?
M._supported = nil

--- Whether the terminal's answer to the feature query named Unicode
--- placeholders, once asked.
--- @type boolean?
M._placeholders = nil

--- Whether the terminal runs on this machine, i.e. not over SSH, where it
--- cannot see our files.
--- @return boolean
local function local_terminal() return vim.env.SSH_CONNECTION == nil and vim.env.SSH_TTY == nil end

--- Upload a source under `id` without showing it.
--- @param id integer
--- @param source img.Source
function M.transmit(id, source)
  local control = { a = 't', f = 100, i = id, q = 2 }
  if source.kind == 'rgba' then
    control.f, control.s, control.v = 32, source.width, source.height
  end

  local files = M._reads_files
  files = (function(__nvl_value) if __nvl_value == nil then return (local_terminal()) end return __nvl_value end)(files)
  if not files then
    control.t = 'd'
    -- PNG and file sources are compressed already, but raw pixels would cross
    -- the terminal's one channel at full size.
    local bytes --- @type string
    if source.kind == 'file' then
      bytes = vim.fn.readblob(source.path)
    else
      bytes = source.bytes
    end
    local packed = source.kind == 'rgba' and deflate(bytes)
    if packed then
      control.o, bytes = 'z', packed
    end
    send_base64(control, bytes)
    return
  end
  if source.kind == 'file' then
    control.t = 'f'
    write(apc(control, vim.base64.encode(source.path)))
    return
  end
  control.t = 't'
  write(apc(control, vim.base64.encode(temp_file(source.bytes))))
end

--- Show part of an image in a box of cells.
--- @param id integer
--- @param placement integer
--- @param slot img.Slot
--- @param zindex integer
function M.put(id, placement, slot, zindex)
  local control = {
    a = 'p',
    i = id,
    p = placement,
    c = slot.width,
    r = slot.height,
    x = slot.x,
    y = slot.y,
    w = slot.w,
    h = slot.h,
    z = zindex,
    C = 1,
    q = 2,
  }
  -- A put lands at the cursor, so park the cursor there and restore it after;
  -- `C=1` keeps the terminal from moving it past the image in between. Inside
  -- tmux the cursor move reaches the outer terminal, so it counts from there.
  local p = tmux_pane()
  local row, col = slot.row + (((p ~= nil or nil) and p.row) or 0), slot.col + (((p ~= nil or nil) and p.col) or 0)
  write(('\0277\027[%d;%dH%s\0278'):format(row, col, apc(control)))
end

--- Show an image wherever Unicode placeholder cells name its id, fitted to a box
--- of `cols` by `rows` cells. Placing again under the same placement id replaces
--- it.
--- @param id integer
--- @param placement integer
--- @param cols integer
--- @param rows integer
function M.place_virtual(id, placement, cols, rows)
  write(apc { a = 'p', U = 1, i = id, p = placement, c = cols, r = rows, q = 2 })
end

--- Remove one placement and keep the image for later puts.
--- @param id integer
--- @param placement integer
function M.delete_placement(id, placement)
  write(apc { a = 'd', d = 'i', i = id, p = placement, q = 2 })
end

--- Remove an image, its placements, and the terminal's copy of its pixels.
--- @param id integer
function M.delete(id) write(apc { a = 'd', d = 'I', i = id, q = 2 }) end

--- Whether the terminal answers the graphics query with OK. As `_reads_files`,
--- also whether it reads pixels from a file, and as `_placeholders`, whether it
--- shows Unicode placeholders. The first call
--- blocks until the reply arrives or a second passes, since a terminal
--- without the protocol never replies, and later calls reuse its answer.
---
--- Inside tmux, and before Neovim 0.12, the reply never reaches us: tmux keeps
--- replies from the terminal to itself, and older versions do not report them.
--- @return boolean? # Nil there, where the terminal cannot be asked.
function M.supported()
  if vim.env.TMUX or vim.fn.has 'nvim-0.12' == 0 then return nil end
  if M._supported ~= nil then return M._supported end

  local file_id, feature_id, bytes_id = M.new_id(), M.new_id(), M.new_id()
  local replies = {} --- @type table<number, string>
  local feature_keys = ''
  local autocmd = vim.api.nvim_create_autocmd('TermResponse', {
    callback = function(ev)
      -- Neovim strips the reply's closing ESC \, so the status runs to the end.
      --- @type string?, string?
      local keys, reply = assert(ev.data).sequence:match '^\027_G([^;]*);([^\027]*)'
      local id = keys and tonumber(keys:match 'i=(%d+)')
      if keys and id == feature_id then feature_keys = keys end
      if id ~= file_id and id ~= bytes_id then return end
      replies[id] = reply
      return id == bytes_id
    end,
  })
  -- The protocol's own probe: a one-pixel RGB upload that is checked, not
  -- stored, once through a file and once as base64. A terminal answers in
  -- order, so a file query still unanswered when the base64 one is answered
  -- never will be, and waiting for the second is enough. The feature query
  -- between them is answered with U=1 only by a terminal that shows Unicode
  -- placeholders and says so (kitty 0.50 and later).
  local through_file = vim.base64.encode(temp_file '\0\0\0')
  write(apc({ a = 'q', i = file_id, s = 1, v = 1, f = 24, t = 't' }, through_file))
  write(apc { a = 'q', i = feature_id, e = 'T', U = 1 })
  write(apc({ a = 'q', i = bytes_id, s = 1, v = 1, f = 24, t = 'd' }, 'AAAA'))
  vim.wait(1000, function() return replies[bytes_id] ~= nil end, 10)
  pcall(vim.api.nvim_del_autocmd, autocmd)
  M._reads_files = replies[file_id] == 'OK'
  M._supported = replies[bytes_id] == 'OK'
  M._placeholders = M._supported and vim.list_contains(vim.split(feature_keys, ','), 'U=1')
  return M._supported
end

--------------------------------------------------------------------------------
-- Unicode placeholders
--------------------------------------------------------------------------------

--- Kitty's row and column diacritics, from `rowcolumn-diacritics.txt`: the nth
--- code point encodes the number n - 1. No rule derives them, so the protocol
--- fixes the list, and its length bounds a virtual image to 297 cells a side.
local DIACRITICS = vim.tbl_map(
  function(code) return vim.fn.nr2char(assert(tonumber(code, 16))) end,
  vim.split(vim.trim [[
0305 030D 030E 0310 0312 033D 033E 033F 0346 034A 034B 034C 0350 0351 0352 0357 035B
0363 0364 0365 0366 0367 0368 0369 036A 036B 036C 036D 036E 036F 0483 0484 0485 0486
0487 0592 0593 0594 0595 0597 0598 0599 059C 059D 059E 059F 05A0 05A1 05A8 05A9 05AB
05AC 05AF 05C4 0610 0611 0612 0613 0614 0615 0616 0617 0657 0658 0659 065A 065B 065D
065E 06D6 06D7 06D8 06D9 06DA 06DB 06DC 06DF 06E0 06E1 06E2 06E4 06E7 06E8 06EB 06EC
0730 0732 0733 0735 0736 073A 073D 073F 0740 0741 0743 0745 0747 0749 074A 07EB 07EC
07ED 07EE 07EF 07F0 07F1 07F3 0816 0817 0818 0819 081B 081C 081D 081E 081F 0820 0821
0822 0823 0825 0826 0827 0829 082A 082B 082C 082D 0951 0953 0954 0F82 0F83 0F86 0F87
135D 135E 135F 17DD 193A 1A17 1A75 1A76 1A77 1A78 1A79 1A7A 1A7B 1A7C 1B6B 1B6D 1B6E
1B6F 1B70 1B71 1B72 1B73 1CD0 1CD1 1CD2 1CDA 1CDB 1CE0 1DC0 1DC1 1DC3 1DC4 1DC5 1DC6
1DC7 1DC8 1DC9 1DCB 1DCC 1DD1 1DD2 1DD3 1DD4 1DD5 1DD6 1DD7 1DD8 1DD9 1DDA 1DDB 1DDC
1DDD 1DDE 1DDF 1DE0 1DE1 1DE2 1DE3 1DE4 1DE5 1DE6 1DFE 20D0 20D1 20D4 20D5 20D6 20D7
20DB 20DC 20E1 20E7 20E9 20F0 2CEF 2CF0 2CF1 2DE0 2DE1 2DE2 2DE3 2DE4 2DE5 2DE6 2DE7
2DE8 2DE9 2DEA 2DEB 2DEC 2DED 2DEE 2DEF 2DF0 2DF1 2DF2 2DF3 2DF4 2DF5 2DF6 2DF7 2DF8
2DF9 2DFA 2DFB 2DFC 2DFD 2DFE 2DFF A66F A67C A67D A6F0 A6F1 A8E0 A8E1 A8E2 A8E3 A8E4
A8E5 A8E6 A8E7 A8E8 A8E9 A8EA A8EB A8EC A8ED A8EE A8EF A8F0 A8F1 AAB0 AAB2 AAB3 AAB7
AAB8 AABE AABF AAC1 FE20 FE21 FE22 FE23 FE24 FE25 FE26 10A0F 10A38 1D185 1D186 1D187
1D188 1D189 1D1AA 1D1AB 1D1AC 1D1AD 1D242 1D243 1D244
]], '%s+')
) --[[@as string[] ]]

local PLACEHOLDER = vim.fn.nr2char(0x10EEEE)

--- The most cells a virtual image spans in either direction.
M.VIRTUAL_MAX = #DIACRITICS

--- The text that shows image `id` in a box of `cols` by `rows` cells: one
--- string per row. Each cell is the placeholder followed by its row, its column,
--- and the id's high byte as diacritics; the cell's foreground color carries
--- the id's low 24 bits.
--- @param id integer
--- @param cols integer
--- @param rows integer
--- @return string[]
function M.placeholder_lines(id, cols, rows)
  local high = assert(DIACRITICS[math.floor(id / 2 ^ 24) + 1])
  local lines = {}
  for row = 1, rows do
    local prefix = PLACEHOLDER .. assert(DIACRITICS[row])
    local cells = {}
    for col = 1, cols do
      cells[col] = prefix .. assert(DIACRITICS[col]) .. high
    end
    lines[row] = table.concat(cells)
  end
  return lines
end

return M
end, ...)
---@diagnostic disable
