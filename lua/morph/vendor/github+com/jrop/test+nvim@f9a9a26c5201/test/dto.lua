local __loading = package.loaded['nvelope/2'] or {} package.loaded['nvelope/2'] = __loading local __path = vim.uv.fs_realpath(debug.getinfo(1, 'S').source:sub(2)) local __main = __path ~= nil and arg ~= nil and arg[0] ~= nil and vim.uv.fs_realpath(arg[0]) == __path local __load = (function(key, body, ...) local cached = package.loaded[key] if cached == __loading then if __main then return body({}, ...) end error("loop or previous error loading module '" .. key .. "'", 2) end if cached ~= nil then return cached end package.loaded[key] = __loading if __main then vim.opt.rtp:prepend '.' end local value = body(__main and arg or {}, ...) if value == nil then value = true end package.loaded[key] = value return value end) --[[@as fun<T>(key: string, body: fun(arg: string[], ...): T, ...): T]] return __load("nvelope/2:https://github.com/jrop/test.nvim@f9a9a26c52019a86603972d252d3a5b37ed1f68b:test/dto.lua", function(arg, ...) --- The shapes of the data a run produces and passes between processes: the
--- events every executor emits, the job a worker reads, and the lines it
--- writes back. Each schema both validates at runtime and, through guard's
--- generator, produces the LuaCATS class of the same name in `dto.types.lua`,
--- so the checks and the types cannot drift apart. Requires nothing but guard,
--- because the generator loads this file on its own.
local guard = require 'morph.vendor.github+com.jrop.guard+nvim@5f6e30ec890c.guard'

local M = {}

--- @param kind string
--- @param fields table<string, Guard>
--- @return Guard
local function event(kind, fields)
  return guard.object(
    vim.tbl_extend('error', fields, { kind = guard.literal(kind) }),
    { strict = true }
  )
end

--- A spec file's events start; every event after it, up to the next, is that
--- file's.
M.FileEvent = event('file', { path = guard.string() })
--- The file failed to load or to collect, so none of its cases ran.
M.LoadErrorEvent = event('load_error', { path = guard.string(), message = guard.string() })
--- A case is about to run, with its `before_each` hooks.
M.StartEvent = event('start', { id = guard.integer(), name = guard.string() })
M.PassEvent = event('pass', { id = guard.integer(), name = guard.string(), ms = guard.number() })
--- A case failed, or something that is not a case did, such as an
--- `after_all`, which has no `id`. `ms` is nil for a case that never ran.
--- `output` is what the case printed, when it ran in a worker.
M.FailEvent = event('fail', {
  id = guard.integer():optional(),
  name = guard.string(),
  message = guard.string(),
  ms = guard.number():optional(),
  output = guard.string():optional(),
})
M.PendingEvent = event('pending', { id = guard.integer(), name = guard.string() })

M.Event = guard.one_of(
  M.FileEvent,
  M.LoadErrorEvent,
  M.StartEvent,
  M.PassEvent,
  M.FailEvent,
  M.PendingEvent
)

--- One worker's assignment: which cases of which file to run, by id. The
--- worker writes its lines beside the job file.
M.Job = guard.object({ path = guard.string(), ids = guard.integer():array() }, { strict = true })

--- One line a worker writes: an event, and the worker's output-file position
--- when it happened, so the bytes between two lines' offsets are what was
--- printed between them.
M.WorkerLine = guard.object({ offset = guard.integer(), event = M.Event }, { strict = true })

return M
end, ...)
---@diagnostic disable
