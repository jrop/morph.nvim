local __loading = package.loaded['nvelope/2'] or {} package.loaded['nvelope/2'] = __loading local __path = vim.uv.fs_realpath(debug.getinfo(1, 'S').source:sub(2)) local __main = __path ~= nil and arg ~= nil and arg[0] ~= nil and vim.uv.fs_realpath(arg[0]) == __path local __load = (function(key, body, ...) local cached = package.loaded[key] if cached == __loading then if __main then return body({}, ...) end error("loop or previous error loading module '" .. key .. "'", 2) end if cached ~= nil then return cached end package.loaded[key] = __loading if __main then vim.opt.rtp:prepend '.' end local value = body(__main and arg or {}, ...) if value == nil then value = true end package.loaded[key] = value return value end) --[[@as fun<T>(key: string, body: fun(arg: string[], ...): T, ...): T]] return __load("nvelope/2:https://github.com/jrop/test.nvim@f9a9a26c52019a86603972d252d3a5b37ed1f68b:test/color.lua", function(arg, ...) --- ANSI styling for the command line's output.

--- @alias test.color.Style 'bold'|'dim'|'red'|'green'|'yellow'

--- @type table<test.color.Style, string>
local CODES = { bold = '1', dim = '2', red = '31', green = '32', yellow = '33' }

--- @alias test.color.Paint fun(style: test.color.Style, text: string): string

--- Return a function that wraps text in a style's escape codes when `enabled`,
--- and returns the text unchanged otherwise.
--- @param enabled boolean
--- @return test.color.Paint
return function(enabled)
  return function(style, text)
    if not enabled then return text end
    return ('\27[%sm%s\27[0m'):format(CODES[style], text)
  end
end
end, ...)
---@diagnostic disable
