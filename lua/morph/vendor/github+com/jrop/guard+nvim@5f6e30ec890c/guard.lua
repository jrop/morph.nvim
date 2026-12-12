local __loading = package.loaded['nvelope/2'] or {} package.loaded['nvelope/2'] = __loading local __path = vim.uv.fs_realpath(debug.getinfo(1, 'S').source:sub(2)) local __main = __path ~= nil and arg ~= nil and arg[0] ~= nil and vim.uv.fs_realpath(arg[0]) == __path local __load = (function(key, body, ...) local cached = package.loaded[key] if cached == __loading then if __main then return body({}, ...) end error("loop or previous error loading module '" .. key .. "'", 2) end if cached ~= nil then return cached end package.loaded[key] = __loading if __main then vim.opt.rtp:prepend '.' end local value = body(__main and arg or {}, ...) if value == nil then value = true end package.loaded[key] = value return value end) --[[@as fun<T>(key: string, body: fun(arg: string[], ...): T, ...): T]] return __load("nvelope/2:https://github.com/jrop/guard.nvim@5f6e30ec890cae037ce19595c6af6f5039a80ee7:guard.lua", function(arg, ...) -- vim: set ft=lua:
-- guard: schema validation plus a LuaCATS type generator.
--
-- The module is unified: requiring it gives you the library, while running it
-- as the main `-l` script runs the generator. The vendored argument parser is
-- loaded only on the CLI path, so a library consumer needs no other files.

--- @return boolean
local function is_main()
  local info = debug.getinfo(1, 'S')
  local argv0 = arg and arg[0]
  if not info or not argv0 or info.source:sub(1, 1) ~= '@' then return false end
  local this = vim.fs.normalize(vim.fn.fnamemodify(info.source:sub(2), ':p'))
  return this == vim.fs.normalize(vim.fn.fnamemodify(argv0, ':p'))
end

-- A checkout runs this file directly, so `lua/` is not on `package.path`. The
-- published bundle links its requires statically and needs no bootstrap. The
-- vendor-file check keeps a bundled copy from touching the host's path.
local running_as_main = is_main()
if running_as_main and arg and arg[0] then
  local script_dir = vim.fs.dirname(vim.fn.fnamemodify(arg[0], ':p'))
  if vim.uv.fs_stat(script_dir .. '/guard/vendor/args.lua') then
    package.path = script_dir .. '/?.lua;' .. script_dir .. '/?/init.lua;' .. package.path
  end
end

local M = {}

-- The version a checkout reports. The release task stamps the tag into the
-- published `guard.lua`, so the artifact always names the release it came from.
local VERSION = '0.0.0'

--- @alias guard.ParseResult<T> guard.ParseOk<T>|guard.ParseError
--- @alias guard.ParseOk<T> { ok: true, value: T }

---@class guard.ParseProblem
---@field path string[] Path to the problematic value
---@field message string Description of what went wrong
---@field actual any? The actual value that failed (for verbose mode)

---@class guard.ParseError
---@field ok false
---@field problems guard.ParseProblem[]
---@field actual any The root value that was being parsed
local ParseError = {}
ParseError.__index = ParseError

function ParseError.new(actual, problems)
  return setmetatable({
    ok = false,
    actual = actual,
    problems = problems,
  }, ParseError)
end

--- Helper to create a successful result
---@param value any
---@return guard.ParseResult<any>
local function ok(value) return { ok = true, value = value } end

--- Helper to create a failed result
---@param actual any
---@param problems guard.ParseProblem[]
---@return guard.ParseResult<any>
local function err(actual, problems) return ParseError.new(actual, problems) end

--- Format the error for display
---@param verbose boolean? Show actual values in error
---@return string
function ParseError:format(verbose)
  local lines = {}
  local n = #self.problems
  table.insert(lines, string.format('Validation failed (%d problem%s):', n, n > 1 and 's' or ''))

  for i, p in ipairs(self.problems) do
    local path_str = #p.path > 0 and table.concat(p.path, '') or '(root)'
    local line = string.format('  %d. `%s`: %s', i, path_str, p.message)
    if verbose and p.actual ~= nil then
      local ok, encoded = pcall(vim.json.encode, p.actual)
      if ok then
        line = line .. string.format(' (got: %s)', encoded)
      else
        line = line .. string.format(' (got: %s)', tostring(p.actual))
      end
    end
    table.insert(lines, line)
  end

  return table.concat(lines, '\n')
end

function ParseError:__tostring() return self:format(false) end

M.ParseError = ParseError

--------------------------------------------------------------------------------
-- Schema
--------------------------------------------------------------------------------

-- Schema metadata for type generation
-- These mirror the guard structure for introspection

---@alias SchemaType
---| 'any'
---| 'nil'
---| 'string'
---| 'number'
---| 'integer'
---| 'boolean'
---| 'table'
---| 'function'
---| 'userdata'
---| 'thread'
---| 'literal'
---| 'pattern'
---| 'object'
---| 'record'
---| 'array'
---| 'tuple'
---| 'one_of'
---| 'all_of'
---| 'optional'
---| 'default'
---| 'map'
---| 'custom'

---@class Schema
---@field type SchemaType
---@field values? any[] For literal
---@field pattern? string For pattern
---@field fields? table<string, Guard> For object
---@field key_guard? Guard For record
---@field value_guard? Guard For record
---@field item_guard? Guard For array
---@field guards? Guard[] For tuple, one_of, all_of
---@field inner? Guard For optional, default, map
---@field opts? table Additional options

---@class Guard
---@field _parse fun(x: unknown): guard.ParseResult<any>
---@field _schema Schema? Schema metadata for type generation
local Guard = {}
Guard.__index = Guard

--- Create a new Guard
---@param schema Schema? Optional schema metadata
---@param parse fun(x: unknown): guard.ParseResult<any> Returns parse result
---@return Guard
function Guard.new(schema, parse) return setmetatable({ _parse = parse, _schema = schema }, Guard) end

--- Helper to create a single problem
---@param msg string
---@param actual any?
---@return guard.ParseProblem[]
local function problem(msg, actual) return { { path = {}, message = msg, actual = actual } } end

--- Prepend a path segment to all problems
---@param segment string
---@param problems guard.ParseProblem[]
---@return guard.ParseProblem[]
local function prepend_path(segment, problems)
  local result = {}
  for _, p in ipairs(problems) do
    table.insert(result, {
      path = vim.list_extend({ segment }, p.path),
      message = p.message,
      actual = p.actual,
    })
  end
  return result
end

--- A failed result as a ParseError with at least one problem. A custom guard
--- may fail without listing any, and a reader should never see an empty list.
---@param result guard.ParseResult<any> a failed one
---@return guard.ParseError
local function failure(result)
  -- emmylua does not narrow the result union on `ok`.
  --- @cast result guard.ParseError
  return ParseError.new(
    result.actual,
    result.problems or problem('Validation failed', result.actual)
  )
end

--- Parse a value, raising the formatted error on failure. Invalid input is the
--- caller's bug here, so the message names the caller's line.
---@param x unknown
---@return any
function Guard:parse(x)
  local result = self._parse(x)
  if not result.ok then error(failure(result):format(false), 2) end
  return result.value
end

--- Parse a value that may be invalid, such as a file or a user's input, and
--- return the failure for the caller to report. A valid value can be nil, so a
--- caller tests `err`, not `value`.
---@param x unknown
---@return any value nil on failure
---@return guard.ParseError? err nil on success
function Guard:try_parse(x)
  local result = self._parse(x)
  if not result.ok then return nil, failure(result) end
  return result.value, nil
end

--- Check if a value matches this guard (no coercion)
---@param x unknown
---@return boolean
function Guard:is(x)
  local result = self._parse(x)
  return result.ok and rawequal(x, result.value) or false
end

--- Check if a value can be parsed by this guard (allows coercion)
---@param x unknown
---@return boolean
function Guard:matches(x)
  local result = self._parse(x)
  return result.ok or false
end

--- Make this guard optional (allows nil)
---@return Guard
function Guard:optional()
  local inner = self._parse
  return Guard.new({ type = 'optional', inner = self }, function(x)
    if x == nil then return ok(nil) end
    return inner(x)
  end)
end

--- Decode nil as `make()`, and parse any other value with this guard. Unlike
--- `optional`, the generated type is the inner type, not nil-able, so readers
--- need not handle a nil that parsing already ruled out. `make` returns the
--- parsed value itself, and it runs on every parse, so a table default is never
--- shared between results.
---@param make fun(): any
---@return Guard
function Guard:default(make)
  local inner = self._parse
  return Guard.new({ type = 'default', inner = self }, function(x)
    if x == nil then return ok(make()) end
    return inner(x)
  end)
end

--- Transform to array guard
---@param opts? { from_nil: boolean }
---@return Guard
function Guard:array(opts)
  local inner = self._parse
  return Guard.new({ type = 'array', item_guard = self, opts = opts }, function(x)
    if opts and opts.from_nil and x == nil then return ok {} end
    if type(x) ~= 'table' then return err(x, problem('Expected array', x)) end

    local result = {}
    local all_problems = {}

    for i, v in ipairs(x) do
      local res = inner(v)
      if not res.ok then
        vim.list_extend(
          all_problems,
          prepend_path(string.format('[%d]', i), res.problems or problem('Invalid', v))
        )
      else
        result[i] = res.value
      end
    end

    if #all_problems > 0 then return err(x, all_problems) end
    return ok(result)
  end)
end

--- Transform to non-empty array guard
---@return Guard
function Guard:array_nonempty()
  local arr_guard = self:array()
  local g = arr_guard:map(function(x)
    if #x == 0 then return err(x, problem('Expected non-empty array', x)) end
    return ok(x)
  end)
  -- Preserve array schema but mark as non-empty
  g._schema = { type = 'array', item_guard = self, opts = { nonempty = true } }
  return g
end

--- Map/transform the parsed value
---@param fn fun(x: any): guard.ParseResult<any>
---@return Guard
function Guard:map(fn)
  local inner = self._parse
  return Guard.new({ type = 'map', inner = self }, function(x)
    local res = inner(x)
    if not res.ok then return res end
    return fn(res.value)
  end)
end

--- Add an invariant (predicate that must be true)
---@param pred fun(x: any): boolean
---@param msg string
---@return Guard
function Guard:invariant(pred, msg)
  local g = self:map(function(x)
    if not pred(x) then return err(x, problem(msg, x)) end
    return ok(x)
  end)
  -- Invariants don't change the type, preserve inner schema
  g._schema = self._schema
  return g
end

--- Combine with another guard (must match both)
---@param other Guard
---@return Guard
function Guard:and_(other) return M.all_of(self, other) end

--- Alternative guard (must match either)
---@param other Guard
---@return Guard
function Guard:or_(other) return M.one_of(self, other) end

-- Primitives --

--- Match any value
---@return Guard
function M.any()
  return Guard.new({ type = 'any' }, function(x) return ok(x) end)
end

--- Match nil
---@return Guard
function M.nil_()
  return Guard.new({ type = 'nil' }, function(x)
    if x == nil then return ok(nil) end
    return err(x, problem('Expected nil', x))
  end)
end

--- Match string
---@return Guard
function M.string()
  return Guard.new({ type = 'string' }, function(x)
    if type(x) == 'string' then return ok(x) end
    return err(x, problem('Expected string', x))
  end)
end

--- Match number
---@return Guard
function M.number()
  return Guard.new({ type = 'number' }, function(x)
    if type(x) == 'number' then return ok(x) end
    return err(x, problem('Expected number', x))
  end)
end

--- Match integer
---@return Guard
function M.integer()
  return Guard.new({ type = 'integer' }, function(x)
    if type(x) == 'number' and x == math.floor(x) then return ok(x) end
    return err(x, problem('Expected integer', x))
  end)
end

--- Match boolean
---@return Guard
function M.boolean()
  return Guard.new({ type = 'boolean' }, function(x)
    if type(x) == 'boolean' then return ok(x) end
    return err(x, problem('Expected boolean', x))
  end)
end

--- Match table (any table)
---@return Guard
function M.table()
  return Guard.new({ type = 'table' }, function(x)
    if type(x) == 'table' then return ok(x) end
    return err(x, problem('Expected table', x))
  end)
end

--- Match function
---@return Guard
function M.func()
  return Guard.new({ type = 'function' }, function(x)
    if type(x) == 'function' then return ok(x) end
    return err(x, problem('Expected function', x))
  end)
end

--- Match userdata
---@return Guard
function M.userdata()
  return Guard.new({ type = 'userdata' }, function(x)
    if type(x) == 'userdata' then return ok(x) end
    return err(x, problem('Expected userdata', x))
  end)
end

--- Match thread (coroutine)
---@return Guard
function M.thread()
  return Guard.new({ type = 'thread' }, function(x)
    if type(x) == 'thread' then return ok(x) end
    return err(x, problem('Expected thread', x))
  end)
end

-- Literals and patterns --

--- Match exact literal value(s)
---@param ... any Values to match
---@return Guard
function M.literal(...)
  local values = { ... }
  local set = {}
  for _, v in ipairs(values) do
    set[v] = true
  end
  local expected = table.concat(
    vim.tbl_map(function(v)
      if type(v) == 'string' then return string.format('%q', v) end
      return tostring(v)
    end, values),
    ', '
  )
  return Guard.new({ type = 'literal', values = values }, function(x)
    if set[x] then return ok(x) end
    return err(x, problem('Expected one of: ' .. expected, x))
  end)
end

--- Match string against pattern
---@param pat string Lua pattern
---@return Guard
function M.pattern(pat)
  return Guard.new({ type = 'pattern', pattern = pat }, function(x)
    if type(x) ~= 'string' then return err(x, problem('Expected string', x)) end
    if x:match(pat) then return ok(x) end
    return err(x, problem(string.format('String does not match pattern: %s', pat), x))
  end)
end

-- Composite types --

--- Match object with specific shape
---@param spec table<string, Guard>
---@param opts? { strict: boolean }
---@return Guard
function M.object(spec, opts)
  local options = opts or {}
  return Guard.new({ type = 'object', fields = spec, opts = options }, function(x)
    if type(x) ~= 'table' then return err(x, problem('Expected table', x)) end

    local result = {}
    local all_problems = {}

    -- Check specified fields
    for k, guard in pairs(spec) do
      local res = guard._parse(x[k])
      if not res.ok then
        vim.list_extend(
          all_problems,
          prepend_path('.' .. k, res.problems or problem('Invalid', x[k]))
        )
      else
        result[k] = res.value
      end
    end

    -- Handle extra keys
    for k, v in pairs(x) do
      if spec[k] == nil and options.strict then
        table.insert(all_problems, { path = { '.' .. k }, message = 'Unexpected key', actual = v })
      elseif spec[k] == nil then
        result[k] = v -- passthrough
      end
    end

    if #all_problems > 0 then return err(x, all_problems) end
    return ok(result)
  end)
end

--- Match record (dictionary with uniform key/value types)
---@param key_guard Guard
---@param value_guard Guard
---@return Guard
function M.record(key_guard, value_guard)
  return Guard.new(
    { type = 'record', key_guard = key_guard, value_guard = value_guard },
    function(x)
      if type(x) ~= 'table' then return err(x, problem('Expected table', x)) end

      local result = {}
      local all_problems = {}

      for k, v in pairs(x) do
        local k_res = key_guard._parse(k)
        local v_res = value_guard._parse(v)

        if not k_res.ok then
          vim.list_extend(
            all_problems,
            prepend_path(
              string.format('[key %q]', tostring(k)),
              k_res.problems or problem('Invalid key', k)
            )
          )
        end
        if not v_res.ok then
          vim.list_extend(
            all_problems,
            prepend_path(
              string.format('[%q]', tostring(k)),
              v_res.problems or problem('Invalid value', v)
            )
          )
        end
        if k_res.ok and v_res.ok then result[k_res.value] = v_res.value end
      end

      if #all_problems > 0 then return err(x, all_problems) end
      return ok(result)
    end
  )
end

--- Match array with specific item type
---@param guard Guard
---@return Guard
function M.array(guard) return guard:array() end

--- Match tuple with specific types at each position
---@param ... Guard Guards for each position
---@return Guard
function M.tuple(...)
  local guards = { ... }
  local n = #guards
  return Guard.new({ type = 'tuple', guards = guards }, function(x)
    if type(x) ~= 'table' then return err(x, problem('Expected tuple (table)', x)) end
    if #x ~= n then
      return err(x, problem(string.format('Expected tuple of length %d, got %d', n, #x), x))
    end

    local result = {}
    local all_problems = {}

    for i, guard in ipairs(guards) do
      local res = guard._parse(x[i])
      if not res.ok then
        vim.list_extend(
          all_problems,
          prepend_path(string.format('[%d]', i), res.problems or problem('Invalid', x[i]))
        )
      else
        result[i] = res.value
      end
    end

    if #all_problems > 0 then return err(x, all_problems) end
    return ok(result)
  end)
end

-- Combinators --

--- The names `type()` can return, so a misspelled `by_type` key fails when the
--- guard is built rather than silently never matching.
local LUA_TYPES = {
  ['nil'] = true,
  boolean = true,
  number = true,
  string = true,
  table = true,
  ['function'] = true,
  userdata = true,
  thread = true,
}

--- Choose one guard by the input's Lua type, so a failure reports only the
--- problems of the shape the input was written in. `one_of` instead reports
--- every alternative: an object with one bad field is also told that it is not
--- a string. The schema is still a `one_of`, so the generated type is the same
--- union.
---@param alternatives table<type, Guard>
---@return Guard
function M.by_type(alternatives)
  local kinds = vim.tbl_keys(alternatives)
  -- Sorted, so the generated union reads the same on every run.
  table.sort(kinds)
  for _, kind in ipairs(kinds) do
    if not LUA_TYPES[kind] then error('by_type: not a Lua type: ' .. kind, 2) end
  end
  local guards = vim.tbl_map(function(kind) return alternatives[kind] end, kinds)
  local expected = 'Expected ' .. table.concat(kinds, ' or ')

  return Guard.new({ type = 'one_of', guards = guards }, function(x)
    local chosen = alternatives[type(x)]
    if not chosen then return err(x, problem(expected, x)) end
    return chosen._parse(x)
  end)
end

--- Match if any guard matches
---@param ... Guard
---@return Guard
function M.one_of(...)
  local guards = { ... }
  return Guard.new({ type = 'one_of', guards = guards }, function(x)
    local all_problems = {}
    for i, guard in ipairs(guards) do
      local res = guard._parse(x)
      if res.ok then return ok(res.value) end
      -- Collect problems from each failed alternative
      vim.list_extend(
        all_problems,
        prepend_path(string.format('(alt %d)', i), res.problems or problem('Did not match', x))
      )
    end
    -- Return a summary problem + all the alternatives
    local summary =
      { { path = {}, message = 'Expected one of the alternatives to match', actual = x } }
    vim.list_extend(summary, all_problems)
    return err(x, summary)
  end)
end

--- Match if all guards match (intersection)
---@param ... Guard
---@return Guard
function M.all_of(...)
  local guards = { ... }
  return Guard.new({ type = 'all_of', guards = guards }, function(x)
    local curr = x
    for _, guard in ipairs(guards) do
      local res = guard._parse(curr)
      if not res.ok then return res end
      curr = res.value
    end
    return ok(curr)
  end)
end

-- Converters ("into" functions) --

--- Coerce to number
---@return Guard
function M.into_number()
  return Guard.new({ type = 'number' }, function(x)
    if type(x) == 'number' then return ok(x) end
    if type(x) == 'string' then
      local n = tonumber(x)
      if n then return ok(n) end
      return err(x, problem('Cannot parse string as number', x))
    end
    return err(x, problem('Expected number or numeric string', x))
  end)
end

--- Coerce to string
---@return Guard
function M.into_string()
  return Guard.new({ type = 'string' }, function(x)
    if type(x) == 'string' then return ok(x) end
    if type(x) == 'number' or type(x) == 'boolean' then return ok(tostring(x)) end
    return err(x, problem('Cannot convert to string', x))
  end)
end

--- Coerce to boolean
---@return Guard
function M.into_boolean()
  return Guard.new({ type = 'boolean' }, function(x)
    if type(x) == 'boolean' then return ok(x) end
    if type(x) == 'string' then
      local lower = x:lower()
      if lower == 'true' or lower == '1' or lower == 'yes' then return ok(true) end
      if lower == 'false' or lower == '0' or lower == 'no' or lower == '' then return ok(false) end
      return err(x, problem('Cannot parse string as boolean (expected true/false/yes/no/1/0)', x))
    end
    if type(x) == 'number' then return ok(x ~= 0) end
    return err(x, problem('Cannot convert to boolean', x))
  end)
end

--- Parse JSON string
---@param guard Guard Guard to apply to parsed value
---@return Guard
function M.from_json(guard)
  return Guard.new(guard._schema, function(x)
    if type(x) ~= 'string' then return err(x, problem('Expected JSON string', x)) end
    local ok_decode, parsed = pcall(
      function() return vim.json.decode(x, { luanil = { object = true, array = true } }) end
    )
    if not ok_decode then return err(x, problem('Invalid JSON: ' .. tostring(parsed), x)) end
    local g_res = guard._parse(parsed)
    if not g_res.ok then
      return err(x, prepend_path('(json)', g_res.problems or problem('Invalid', parsed)))
    end
    return g_res
  end)
end

--- Serialize to JSON
---@return Guard
function M.into_json()
  return Guard.new({ type = 'string' }, function(x)
    local ok_encode, json = pcall(vim.json.encode, x)
    if not ok_encode then
      return err(x, problem('Cannot serialize to JSON: ' .. tostring(json), x))
    end
    return ok(json)
  end)
end

--- Match instance of class (checks metatable)
---@param mt table The metatable to check against
---@param name string? Optional name for error messages
---@return Guard
function M.instance_of(mt, name)
  local type_name = name or 'specific metatable'
  return Guard.new({ type = 'custom', opts = { name = type_name } }, function(x)
    if type(x) == 'table' and getmetatable(x) == mt then return ok(x) end
    return err(x, problem('Expected instance of ' .. type_name, x))
  end)
end

--------------------------------------------------------------------------------
-- LuaCATS
--------------------------------------------------------------------------------

-- LuaCATS type generation from schema metadata

--- Infer the LuaCATS type string for this guard
---@param name string? Name for complex types (classes)
---@param visited table<Guard, string>? Track visited guards to avoid cycles
---@param named table<Guard, string>? Guards registered under a qualified name
---@return string type_str The LuaCATS type string
---@return string[]? class_defs Additional class definitions needed
function Guard:infer_type(name, visited, named)
  visited = visited or {}

  -- Cycle detection
  if visited[self] then return visited[self], nil end

  local schema = self._schema
  if not schema then return 'any', nil end

  -- A schema registered in the namespace keeps that name wherever it is
  -- referenced. Regenerating it under the positional name would produce a
  -- structurally identical but distinct type, which no call site can satisfy.
  local registered = named and named[self]
  if registered and registered ~= name then return registered, nil end

  local t = schema.type
  local class_defs = {}

  -- Primitives
  if t == 'any' then return 'any', nil end
  if t == 'nil' then return 'nil', nil end
  if t == 'string' then return 'string', nil end
  if t == 'number' then return 'number', nil end
  if t == 'integer' then return 'integer', nil end
  if t == 'boolean' then return 'boolean', nil end
  if t == 'table' then return 'table', nil end
  if t == 'function' then return 'function', nil end
  if t == 'userdata' then return 'userdata', nil end
  if t == 'thread' then return 'thread', nil end

  -- Literal (union of literal types)
  if t == 'literal' then
    local parts = {}
    for _, v in ipairs(schema.values or {}) do
      if type(v) == 'string' then
        table.insert(parts, string.format("'%s'", v:gsub("'", "\\'")))
      elseif type(v) == 'boolean' or type(v) == 'number' then
        table.insert(parts, tostring(v))
      else
        table.insert(parts, 'any')
      end
    end
    return table.concat(parts, '|'), nil
  end

  -- Pattern (just string)
  if t == 'pattern' then return 'string', nil end

  -- Optional
  if t == 'optional' then
    local inner = schema.inner
    if inner then
      local inner_type, inner_defs = inner:infer_type(name, visited, named)
      if inner_defs then vim.list_extend(class_defs, inner_defs) end
      return inner_type .. '?', #class_defs > 0 and class_defs or nil
    end
    return 'any?', nil
  end

  -- Array
  if t == 'array' then
    local item = schema.item_guard
    if item then
      local item_type, item_defs = item:infer_type(name and (name .. '_item'), visited, named)
      if item_defs then vim.list_extend(class_defs, item_defs) end
      return item_type .. '[]', #class_defs > 0 and class_defs or nil
    end
    return 'any[]', nil
  end

  -- Tuple
  if t == 'tuple' then
    local parts = {}
    for i, guard in ipairs(schema.guards or {}) do
      local part_type, part_defs = guard:infer_type(name and (name .. '_' .. i), visited, named)
      if part_defs then vim.list_extend(class_defs, part_defs) end
      table.insert(parts, part_type)
    end
    return '[' .. table.concat(parts, ', ') .. ']', #class_defs > 0 and class_defs or nil
  end

  -- Record
  if t == 'record' then
    local key_type = 'string'
    local val_type = 'any'
    if schema.key_guard then key_type = schema.key_guard:infer_type(nil, visited, named) end
    if schema.value_guard then
      local vt, vd = schema.value_guard:infer_type(name and (name .. '_value'), visited, named)
      val_type = vt
      if vd then vim.list_extend(class_defs, vd) end
    end
    return string.format('table<%s, %s>', key_type, val_type), #class_defs > 0 and class_defs or nil
  end

  -- Anonymous object: nothing to hang a class off, so inline it as a table.
  if t == 'object' and not name then return 'table', nil end

  -- Object (generates a class)
  if t == 'object' then
    local class_name = name --[[@as string]]
    visited[self] = class_name

    local lines = { '---@class ' .. class_name }
    for k, guard in pairs(schema.fields or {}) do
      local field_name = class_name .. '_' .. k
      local is_optional = guard._schema and guard._schema.type == 'optional'

      -- For optional fields, get the inner type to avoid double '?'
      local type_guard = (is_optional and guard._schema) and guard._schema.inner or guard
      local field_type, field_defs = type_guard:infer_type(field_name, visited, named)
      if field_defs then vim.list_extend(class_defs, field_defs) end

      local field_annotation = is_optional and (k .. '?') or k
      table.insert(lines, string.format('---@field %s %s', field_annotation, field_type))
    end

    table.insert(class_defs, 1, table.concat(lines, '\n'))
    return class_name, class_defs
  end

  -- Union (one_of)
  if t == 'one_of' then
    local parts = {}
    for i, guard in ipairs(schema.guards or {}) do
      local part_type, part_defs = guard:infer_type(name and (name .. '_alt' .. i), visited, named)
      if part_defs then vim.list_extend(class_defs, part_defs) end
      table.insert(parts, part_type)
    end
    return table.concat(parts, '|'), #class_defs > 0 and class_defs or nil
  end

  -- Intersection (all_of)
  if t == 'all_of' then
    -- LuaCATS doesn't have true intersection, use first type or merge
    local first = (schema.guards or {})[1]
    if first then return first:infer_type(name, visited, named) end
    return 'any', nil
  end

  -- Default and map both produce the inner type.
  if t == 'default' or t == 'map' then
    local inner = schema.inner
    if inner then return inner:infer_type(name, visited, named) end
    return 'any', nil
  end

  -- Custom
  if t == 'custom' then
    local custom_name = schema.opts and schema.opts.name
    return custom_name or 'any', nil
  end

  return 'any', nil
end

--- Generate LuaCATS annotations for this guard
---@param name string The type name
---@return string annotations The full LuaCATS annotation block
function Guard:to_luacats(name, named)
  local type_str, class_defs = self:infer_type(name, {}, named)

  if not class_defs or #class_defs == 0 then
    -- Simple type, just alias
    return string.format('---@alias %s %s', name, type_str)
  end

  -- Return all class definitions
  return table.concat(class_defs, '\n\n')
end

-- Export Guard class for extension
M.Guard = Guard

--- Helper to create a successful result (exported for external use in :map())
M.ok = ok

--- Helper to create a failed result (exported for external use in :map())
M.err = err

--- Helper to create a single problem (exported for external use in :map())
M.problem = problem

--------------------------------------------------------------------------------
-- CLI
--------------------------------------------------------------------------------

local USAGE = [[
Usage: guard [options] <file.lua|glob> [...]

Writes a .types.lua file next to each target file. The target file must export
a table containing guard schemas; every guard found in that table becomes a
---@class or ---@alias annotation.

The generated type-name prefix comes from the target path: everything through
the last `lua/` is stripped, `.lua` is dropped, and `/` becomes `.`. So
`lua/foo/bar.lua` and `/repo/lua/foo/bar.lua` both emit types named
`foo.bar.*`.

Options:
  --module <name>   Module name target files require guard as (repeatable;
                    default: guard)
  -h, --help        Show this help
  -V, --version     Print the guard and Neovim versions

Examples:
  guard lua/foo/schemas.lua
  guard 'lua/foo/*.lua'
  guard --module myplugin.guard lua/myplugin/schemas.lua
]]

--- @type table<string, any>
local ARGS_SPEC = {
  ['--module'] = { 'string' },
  ['--help'] = 'boolean',
  ['-h'] = '--help',
  ['--version'] = 'boolean',
  ['-V'] = '--version',
}

--- Report a CLI failure and stop. The CLI is the process boundary, so every
--- fatal path ends here instead of raising through the library.
--- @param msg string
local function fail(msg)
  io.stderr:write('guard: ' .. tostring(msg) .. '\n')
  os.exit(1)
end

--- Derive a dotted module name from a file path: `lua/a/b.lua` -> `a.b`.
--- Stripping through the last `lua/` segment keeps an absolute target path
--- under a project's `lua/` directory equivalent to a relative one.
--- @param p string
--- @return string
local function module_path_of(p)
  local path = p:gsub('^%.?/', ''):gsub('^.*/lua/', ''):gsub('^lua/', '')
  return (path:gsub('%.lua$', ''):gsub('/', '.'))
end

--- Every guard in the namespace, mapped to the qualified name it is registered
--- under. Collected before generating so that a schema reused in several places
--- is emitted once and referenced by name everywhere.
--- @param tbl table
--- @param pfx string
--- @param named table<table, string>
--- @param seen table<table, boolean>
local function collect_names(tbl, pfx, named, seen)
  for name, value in pairs(tbl) do
    local full_name = pfx .. name
    if type(value) == 'table' and getmetatable(value) == Guard then
      named[value] = full_name
    elseif type(value) == 'table' and not seen[value] then
      seen[value] = true
      collect_names(value, full_name .. '.', named, seen)
    end
  end
end

--- @param tbl table
--- @param pfx string
--- @param lines string[]
--- @param visited table<table, boolean>
--- @param named table<table, string>
local function process_table(tbl, pfx, lines, visited, named)
  visited[tbl] = true
  for name, value in pairs(tbl) do
    local full_name = pfx .. name
    if type(value) == 'table' and getmetatable(value) == Guard then
      table.insert(lines, '')
      table.insert(lines, value:to_luacats(full_name, named))
    elseif type(value) == 'table' and not visited[value] then
      process_table(value, full_name .. '.', lines, visited, named)
    end
  end
end

--- @param src string
--- @param modules string[]
--- @return boolean ok
local function process_file(src, modules)
  local module_path = module_path_of(src)
  local output_file = src:gsub('%.lua$', '.types.lua')

  local chunk, load_err = loadfile(src)
  if not chunk then
    io.stderr:write(('guard: error loading %s: %s'):format(src, tostring(load_err)) .. '\n')
    return false
  end
  local ran, module = pcall(chunk)
  if not ran then
    io.stderr:write(('guard: error running %s: %s'):format(src, tostring(module)) .. '\n')
    return false
  end
  if type(module) ~= 'table' then
    io.stdout:write('Skipping (no table exported): ' .. src .. '\n')
    return true
  end

  local command = { 'nvim', '-l', arg[0] }
  for _, module in ipairs(modules) do
    if module ~= 'guard' then
      command[#command + 1] = '--module'
      command[#command + 1] = module
    end
  end
  command[#command + 1] = src

  local lines = {
    '---@meta',
    '-- AUTO-GENERATED FILE - DO NOT EDIT',
    '-- Generated from: ' .. src,
    '-- Module prefix: ' .. module_path,
    '-- Generated at: ' .. os.date '%Y-%m-%d %H:%M:%S',
    '',
    '-- To regenerate, run: ' .. table.concat(command, ' '),
    '',
  }

  local named = {}
  collect_names(module, module_path .. '.', named, {})
  process_table(module, module_path .. '.', lines, {}, named)

  local f, open_err = io.open(output_file, 'w')
  if not f then fail(('cannot write %s: %s'):format(output_file, tostring(open_err))) end
  --- @cast f file
  f:write(table.concat(lines, '\n'))
  f:write '\n'
  f:close()

  local type_count = 0
  for _, line in ipairs(lines) do
    if line:match '^%-%-%-@class' or line:match '^%-%-%-@alias' then type_count = type_count + 1 end
  end

  io.stdout:write(('Generated: %s (%d types)\n'):format(output_file, type_count))
  return true
end

--- Process boundary: parse argv, expand globs, generate each source file, and
--- turn failures into an exit status. `package.loaded` is shared by every
--- target file.
--- @param argv string[]
local function main(argv)
  -- A checkout resolves the vendored parser through package.path, while the
  -- released guard.lua has it inlined. If neither exists, this copy was moved
  -- without its parser, so name the artifact that does support the CLI.
  local args_ok, args = pcall(function(...) return require 'morph.vendor.github+com.jrop.args+nvim@d3f79feff8cd.args' end, 'guard.vendor.args')
  if not args_ok then fail 'args.nvim is not available; use the released guard.lua' end

  local parsed_ok, parsed = pcall(args.parse, ARGS_SPEC, argv)
  if not parsed_ok then fail(parsed) end
  --- @cast parsed table

  if parsed['--version'] then
    -- The type stubs model `vim.version` as a table, but Neovim exposes it as
    -- a callable table.
    --- @diagnostic disable-next-line: call-non-callable
    local v = vim.version()
    local neovim = ('%d.%d.%d'):format(v.major, v.minor, v.patch)
    if v.prerelease then neovim = neovim .. '-' .. v.prerelease end
    io.stdout:write(('guard %s (Neovim %s)\n'):format(VERSION, neovim))
    return
  end
  if parsed['--help'] then
    io.stdout:write(USAGE)
    return
  end

  local files = parsed._
  if #files == 0 then fail 'missing schema file (for example: lua/foo/schemas.lua)' end

  local modules = parsed['--module']
  if not modules or #modules == 0 then modules = { 'guard' } end
  for _, module in ipairs(modules) do
    package.loaded[module] = M
  end

  local all_ok = true
  for _, pattern in ipairs(files) do
    local hits = vim.fn.glob(pattern, false, true)
    if #hits == 0 then hits = { pattern } end
    for _, src in ipairs(hits) do
      if src:match '%.lua$' and not src:match '%.types%.lua$' then
        if not process_file(src, modules) then all_ok = false end
      end
    end
  end
  if not all_ok then os.exit(1) end
end

if running_as_main then main(arg) end

return M
end, ...)
---@diagnostic disable
