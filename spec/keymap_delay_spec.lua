local Test = require 'nvl.test'
local describe, it = Test.describe, Test.it
local before_each, after_each = Test.before_each, Test.after_each
local assert = Test.assert
--- @type spec.util
local util = dofile 'spec/util.lua'

describe('key handlers', function()
  --- @type nvl.test.Nvim
  local nv

  before_each(function()
    nv = util.start {}
    nv:run(function()
      vim.o.timeoutlen = 1000
      _G.keys = {}
      --- @param key string
      function _G.record(key)
        return function()
          table.insert(_G.keys, key)
          return ''
        end
      end
    end)
  end)

  after_each(function() nv:stop() end)

  it('runs a handler at once when a longer global mapping starts with its key', function()
    nv:run(function()
      local h = require('morph').h
      vim.keymap.set('n', 'ds', '<Nop>')
      require('morph')
        .new(dofile('spec/util.lua').scratch_buf { focus = true })
        :render { h('text', { nmap = { d = _G.record 'd' } }, 'row') }
    end)

    local started_ms = vim.uv.hrtime() / 1e6
    nv:input 'd'

    assert.deep_equal(nv:run(function() return _G.keys end), { 'd' })
    local waited_ms = vim.uv.hrtime() / 1e6 - started_ms
    assert(waited_ms < 500, ('the handler ran after %d ms'):format(waited_ms))
  end)

  it('does not run a mapping of the user for the keys that a handler returns', function()
    nv:run(function()
      local h = require('morph').h
      vim.keymap.set('n', 'x', _G.record 'user x')
      require('morph')
        .new(dofile('spec/util.lua').scratch_buf { focus = true })
        :render { h('text', { nmap = { d = function() return 'x' end } }, 'row') }
      vim.api.nvim_win_set_cursor(0, { 1, 0 })
    end)

    nv:input 'd'

    assert.deep_equal(nv:run(function() return _G.keys end), {})
    assert.deep_equal(nv:run(function() return vim.api.nvim_get_current_line() end), 'ow')
  end)

  --- Whether the child's mapping of `d` in the current buffer has `nowait`.
  --- @return boolean
  local function d_has_nowait()
    return nv:run(function() return vim.fn.maparg('d', 'n', false, true).nowait == 1 end)
  end

  for _, outer in ipairs { 'd', 'ds' } do
    it(('waits for a longer handler of the app (%s on the outer element)'):format(outer), function()
      nv:run(function(...)
        local outer = ... --- @type string
        local h = require('morph').h
        local inner = outer == 'd' and 'ds' or 'd'
        require('morph').new(dofile('spec/util.lua').scratch_buf { focus = true }):render {
          h('text', { nmap = { [outer] = _G.record(outer) } }, {
            h('text', { nmap = { [inner] = _G.record(inner) } }, 'row'),
          }),
        }
      end, outer)

      nv:input 'd'
      vim.wait(100)
      nv:input 's'
      vim.wait(100)

      assert.deep_equal(nv:run(function() return _G.keys end), { 'ds' })
    end)
  end

  it('waits for a longer global mapping when the app sets nowait = false', function()
    nv:run(function()
      local h = require('morph').h
      vim.keymap.set('n', 'ds', _G.record 'ds')
      require('morph')
        .new(dofile('spec/util.lua').scratch_buf { focus = true }, { nowait = false })
        :render { h('text', { nmap = { d = _G.record 'd' } }, 'row') }
    end)

    nv:input 'd'
    vim.wait(100)
    nv:input 's'
    vim.wait(100)

    assert.deep_equal(nv:run(function() return _G.keys end), { 'ds' })
  end)

  for _, nowait in ipairs { true, false } do
    it(('gives a portal the nowait of its app (%s)'):format(nowait), function()
      nv:run(function(...)
        local nowait = ... --- @type boolean
        local Morph = require 'morph'
        local h, util = Morph.h, dofile 'spec/util.lua' --- @type morph.H, spec.util
        local inner = util.scratch_buf { focus = true }
        Morph.new(util.scratch_buf {}, { nowait = nowait })
          :mount(h(Morph.Portal, { bufnr = inner }, {
            h('text', { nmap = { d = _G.record 'd' } }, 'row'),
          }))
      end, nowait)
      nv:drain()

      assert.equal(d_has_nowait(), nowait)
    end)
  end
end)
