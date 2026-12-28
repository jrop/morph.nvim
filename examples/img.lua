--[[
Img Example - Displaying the README banner as an actual image

This example demonstrates:
- The built-in Img component: an image drawn at the buffer position its tag
  renders at
- Placeholder text that reserves the image's cell rectangle, so the document
  reads sensibly even where no image can be shown
- Alt-text degradation: the same render, with a caption, when images are
  unavailable

To run this example:
1. Install morph.nvim
2. Open this file in Neovim 0.10 or later, in a terminal that supports the
   kitty graphics protocol
3. Execute: :luafile %
4. A new buffer opens showing the README banner and its caption
5. Resize the window or scroll: the image tracks the banner's position

Image placement is delegated to img.nvim, which morph vendors, so nothing else
needs to be installed. Img takes PNG bytes, a PNG file, or raw RGBA pixels,
while the README banner is a JPEG. This example therefore converts the banner
to PNG in memory at mount time and passes the bytes as `png`, so nothing has to
be committed to the repo and no temporary file is created. Where the terminal
cannot show images, the banner area renders its alt text instead -- the layout
still works, which is the point of the placeholder.
--]]

--- The example's own directory, captured at load time. `debug.getinfo` names
--- this file reliably; `<sfile>` does not survive `:luafile` and would resolve
--- to "command line" instead.
local function example_dir()
  local info = debug.getinfo(1, 'S')
  local source = (((info ~= nil or nil) and info.source) or ''):gsub('^@', '')
  return vim.fs.dirname(vim.fs.normalize(vim.fn.fnamemodify(source, ':p')))
end
local EXAMPLE_DIR = example_dir()

vim.o.rtp = ('%s,%s'):format(vim.fs.dirname(EXAMPLE_DIR), vim.o.rtp)

package.loaded.morph = nil
local Morph = require 'morph'
local h = Morph.h

--- The banner lives at the repo root, one level up from this file. Reading the
--- README to find it keeps the example honest about which image it is showing:
--- a renamed banner is followed rather than silently replaced by a stale file.
--- @return string? banner_path
local function banner_path()
  local root = vim.fs.dirname(EXAMPLE_DIR)
  local readme = vim.fs.joinpath(root, 'README.md')
  if not vim.uv.fs_stat(readme) then return nil end

  local line = vim.iter(io.lines(readme)):find(function(l) return ((l ~= nil or nil) and l:match '^!%[') end)
  local base = ((line ~= nil or nil) and line:match '^!%[[^%]]*%]%(%./?(.-)%)')
  if not base then return nil end

  local path = vim.fs.joinpath(root, base)
  return ((vim.uv.fs_stat(path)) and {path} or {nil})[1]
end

--- The PNG magic number, used to skip conversion when the banner is already a
--- PNG (which it need not be; the README's happens to be a JPEG).
local PNG_MAGIC = '\137PNG\r\n\26\n'

--- Command lines that convert an arbitrary image to PNG bytes on stdout, in
--- preference order. Each is tried only if its executable exists; the first one
--- that exits cleanly wins.
--- @param src string
--- @return string[][]?
local function converter_commands(src)
  local candidates = {
    { 'magick', src, '-strip', 'png:-' },
    { 'convert', src, '-strip', 'png:-' },
    { 'ffmpeg', '-v', 'quiet', '-i', src, '-f', 'image2pipe', '-vcodec', 'png', '-' },
  }
  local runnable = {}
  for _, cmd in ipairs(candidates) do
    if vim.fn.executable(cmd[1]) == 1 then table.insert(runnable, cmd) end
  end
  return ((#runnable > 0) and {runnable} or {nil})[1]
end

--- Read the banner as PNG bytes, converting in memory when it is not already a
--- PNG. Synchronous on purpose: this is an example, and the one-time cost at
--- mount is clearer than an async conversion would be. Nothing is written to
--- disk -- the converter streams to stdout and vim.system captures it.
--- @param src string
--- @return string? bytes
--- @return string? err
local function banner_png(src)
  local f = io.open(src, 'rb')
  if not f then return nil, 'could not open ' .. src end
  local head = f:read(8) or ''
  f:close()
  if head == PNG_MAGIC then return vim.fn.readblob(src) end

  local commands = converter_commands(src)
  if not commands then return nil, 'no image converter found (tried magick, convert, ffmpeg)' end

  for _, cmd in ipairs(commands) do
    local result = vim.system(cmd, { text = false }):wait()
    if result.code == 0 and result.stdout and result.stdout ~= '' then return result.stdout end
  end
  return nil, 'could not convert ' .. vim.fs.basename(src) .. ' to PNG'
end

--- @param ctx morph.Ctx<{}, { count: integer, bytes: string?, err: string? }>
--- @return morph.Tree
local function App(ctx)
  -- Convert once per mount, not once per render: re-reading (and re-converting)
  -- the banner on every keystroke would stall the UI on the sync conversion.
  -- This is lifecycle state, not a cross-mount cache.
  if ctx.phase == 'mount' then
    local src = banner_path()
    local bytes, err
    if src then
      bytes, err = banner_png(src)
    else
      err = 'could not find the README banner'
    end
    ctx.state = { count = 0, bytes = bytes, err = err }
  end
  local state = assert(ctx.state)

  -- The banner is 1080x675 (16:10). A terminal cell is roughly twice as tall as
  -- it is wide, so 40 columns of width boxes the banner nicely and the terminal
  -- letterboxes whatever aspect does not divide evenly.
  local width, height = 40, 14

  return {
    h['RenderMarkdownH1']({}, '# morph.nvim'),
    '\n\n',

    ('...\n'):rep(state.count),

    ((state.bytes) and {h(Morph.Img, {
        png = state.bytes,
        width = width,
        height = height,
        alt = 'Could not display image',
      })} or {h.Comment({}, 'Could not display image: ' .. tostring(state.err))})[1],
    '\n\n',

    -- Decrement:
    h.DiffDelete({
      nmap = {
        ['<CR>'] = function()
          state.count = math.max(0, state.count - 1)
          ctx:refresh()
          return ''
        end,
      },
    }, { ' - ' }),
    ' ',
    -- Increment:
    h.DiffAdd({
      nmap = {
        ['<CR>'] = function()
          do local __nvl_object = state; __nvl_object.count = __nvl_object.count + (1) end
          ctx:refresh()
          return ''
        end,
      },
    }, { ' + ' }),

    '\n\n',
    h.Comment({}, 'The README banner, drawn over the reserved block above.'),
    '\n',
    h.Comment({}, 'Scroll this buffer: the image follows its placeholder.'),
  } --[[@as morph.Tree]]
end

-- Create a new split buffer for the demo, matching the other examples.
vim.cmd.vnew()
vim.bo.bufhidden = 'delete'
vim.bo.buflisted = false
vim.bo.buftype = 'nowrite'

Morph.new():mount(h(App, {}))
