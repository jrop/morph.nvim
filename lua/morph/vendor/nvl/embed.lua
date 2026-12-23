local M = {}

---@param path string
---@return string
function M.text(path)
  local info = debug.getinfo(1, 'S')
  local source = info and info.source or ''
  local cwd = vim.fn.getcwd()
  local dir = source:sub(1, 1) == '@' and vim.fs.dirname(source:sub(2)) or cwd
  local root
  while dir do
    if vim.fn.filereadable(dir .. '/nvelope.json') == 1 then
      root = dir
      break
    end
    local parent = vim.fs.dirname(dir)
    if parent == dir then break end
    dir = parent
  end
  local file, err = io.open((root or cwd) .. '/' .. path, 'rb')
  if not file then error(('morph.vendor.nvl.embed: cannot read %s: %s'):format(path, err), 2) end
  local content = file:read '*a'
  file:close()
  return content
end

return M
