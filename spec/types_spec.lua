-- Type tests: each file in spec/.types/ is checked by `nvl check`, and every
-- finding it reports must be announced by an `-- expect: <code>[, <code>]`
-- comment on the flagged line. The match runs both ways, so a fixture fails on
-- 1. a finding nobody expected, and 2. an expectation nothing triggered,
-- i.e., a type that silently widened to `any` fails as loudly as one that
-- broke.

local Test = require 'nvl.test'
local describe, it, before_all = Test.describe, Test.it, Test.before_all
local assert = Test.assert

local ROOT = vim.fn.getcwd()
local FIXTURES = ROOT .. '/spec/.types'

--- Reads each fixture's `-- expect:` markers as sorted `line:code` keys, so
--- duplicates on one line count separately.
--- @param path string
--- @return string[]
local function expected_keys(path)
  local keys = {}
  for lnum, line in ipairs(vim.fn.readfile(path)) do
    local codes = line:match '%-%- expect: (.*)$'
    for code in (codes or ''):gmatch '[%w-]+' do
      table.insert(keys, lnum .. ':' .. code)
    end
  end
  table.sort(keys)
  return keys
end

--- @param from string
--- @param to string
local function copy_files(from, to)
  for name, kind in vim.fs.dir(from, { depth = 20 }) do
    if kind == 'file' then
      local target = to .. '/' .. name
      vim.fn.mkdir(vim.fs.dirname(target), 'p')
      assert.ok(vim.uv.fs_copyfile(from .. '/' .. name, target))
    end
  end
end

describe('types', function()
  --- @type table<string, string[]>
  local reported = {}

  before_all(function()
    -- The fixtures form their own project beside a copy of morph's code,
    -- because the repo's lint must not see their deliberate errors.
    local project = vim.fn.tempname()
    vim.fn.mkdir(project, 'p')
    vim.fn.writefile({ '{ "name": "fixtures", "libs": ["neovim"] }' }, project .. '/nvelope.json')
    copy_files(ROOT .. '/lua', project .. '/lua')
    copy_files(FIXTURES, project)

    -- The exit code is ignored, because it is nonzero whenever a fixture has
    -- its expected findings.
    local result = vim.system({ 'nvl', 'check' }, { cwd = project, text = true }):wait()
    local output, summary = result.stdout or '', result.stderr or ''
    assert.ok(summary:find '%d+ errors?, %d+ warnings? in ', output .. summary)

    for name, lnum, code in output:gmatch '([%w_/.]+):(%d+):%d+: %a+: ([%w-]+):' do
      reported[name] = reported[name] or {}
      table.insert(reported[name], lnum .. ':' .. code)
    end
    for _, keys in pairs(reported) do
      table.sort(keys)
    end
  end)

  for name in vim.fs.dir(FIXTURES) do
    if name:match '%.lua$' then
      local expected = expected_keys(FIXTURES .. '/' .. name)
      it(name, function() assert.deep_equal(reported[name] or {}, expected) end)
    end
  end
end)
