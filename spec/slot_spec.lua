--- Morph.Slot: text that the buffer owns, inside a tree that morph renders.
local Test = require 'morph.vendor.test'
local describe, it = Test.describe, Test.it
local assert = Test.assert
--- @type spec.util
local util = dofile 'spec/util.lua'
local Morph = require 'morph'
local h = Morph.h

--- @class spec.slot.Note
--- @field name string
--- @field text? string

--- Mount a locked page of titled notes, each with its text in a slot.
--- @param notes spec.slot.Note[]
--- @param debounce_ms? integer
--- @return { slots: table<string, morph.SlotHandle>, show: fun(notes: spec.slot.Note[]) }
local function mount(notes, debounce_ms)
  local slots = {} --- @type table<string, morph.SlotHandle>
  local app --- @type morph.Ctx<{}, spec.slot.Note[]>?

  --- @param ctx morph.Ctx<{}, spec.slot.Note[]>
  local function Page(ctx)
    if ctx.phase == 'mount' then
      ctx.state = notes
      app = ctx
    end
    local out = {} --- @type morph.Node[]
    for _, note in ipairs(assert(ctx.state)) do
      table.insert(
        out,
        h('text', { key = note.name }, {
          note.name .. ':',
          h(Morph.Slot, {
            initial = note.text,
            on_mount = function(slot) slots[note.name] = slot end,
          }),
          '\n',
        })
      )
    end
    return out
  end

  Morph.new(0, { readonly = true }):mount(h(Page), { debounce_ms = debounce_ms or 0 })
  return { slots = slots, show = function(new_notes) assert(app):update(new_notes) end }
end

--- Insert text as a user edit, and let morph see it.
--- @param row integer 0-based
--- @param col integer
--- @param text string
local function type_at(row, col, text)
  vim.api.nvim_buf_set_text(0, row, col, row, col, vim.split(text, '\n'))
  vim.cmd.doautocmd 'TextChanged'
  util.drain()
end

describe('Morph.Slot', function()
  it('keeps what the user typed when the tree around it changes', function()
    util.with_buf(nil, function()
      local page = mount { { name = 'a', text = 'milk' }, { name = 'b' } }
      assert.equal(util.text(), 'a:milk\nb:\n')

      type_at(0, 6, ' and eggs')
      type_at(1, 2, 'one\ntwo')
      page.show { { name = 'new' }, { name = 'a', text = 'ignored' }, { name = 'b' } }

      assert.equal(util.text(), 'new:\na:milk and eggs\nb:one\ntwo\n')
      assert.equal(assert(page.slots.b):get(), 'one\ntwo')
    end)
  end)

  it('replaces the text, and reads it back before it is on screen', function()
    util.with_buf(nil, function()
      local slot = assert(mount({ { name = 'a', text = 'old' } }, 20).slots.a)

      slot:set 'new\ntext'
      assert.equal(slot:get(), 'new\ntext')
      assert.equal(util.text(), 'a:old\n')

      vim.wait(1000, function() return util.text() ~= 'a:old\n' end, 5)
      assert.equal(util.text(), 'a:new\ntext\n')
      assert.equal(slot:get(), 'new\ntext')
    end)
  end)

  it('changes the text that is there when the render runs', function()
    util.with_buf(nil, function()
      local slot = assert(mount({ { name = 'a', text = 'one' } }, 20).slots.a)

      slot:set(function(text) return text .. ' two' end)
      slot:set(function(text) return text .. ' three' end)
      assert.equal(slot:get(), 'one two three')
      vim.api.nvim_buf_set_text(0, 0, 2, 0, 2, { 'typed ' })

      vim.wait(1000, function() return util.text():find 'three' ~= nil end, 5)
      assert.equal(util.text(), 'a:typed one two three\n')
    end)
  end)

  it('moves its text with its key, and removes the text when it leaves the tree', function()
    util.with_buf(nil, function()
      local a, b = { name = 'a', text = 'one' }, { name = 'b', text = 'two' }
      local page = mount { a, b }
      type_at(0, 5, '!')

      page.show { b, a }
      assert.equal(util.text(), 'b:two\na:one!\n')

      page.show { b }
      assert.equal(util.text(), 'b:two\n')
    end)
  end)

  it('ignores changes after it leaves the tree', function()
    util.with_buf(nil, function()
      local page = mount { { name = 'a', text = 'one' }, { name = 'b', text = 'two' } }
      page.show { { name = 'b' } }

      local gone = assert(page.slots.a)
      gone:set 'late'
      assert.equal(gone:get(), 'one')
      assert.equal(util.text(), 'b:two\n')
    end)
  end)

  it('reports edits to the on_change of the tag around it, but not set', function()
    util.with_buf(nil, function()
      local seen = {} --- @type string[]
      local slot --- @type morph.SlotHandle?
      Morph.new(0, { readonly = true }):mount({
        'note: ',
        h('text', {
          readonly = false,
          on_change = function(e) table.insert(seen, e.text) end,
        }, h(Morph.Slot, { on_mount = function(s) slot = s end })),
      }, { debounce_ms = 0 })

      assert(slot):set 'hi'
      type_at(0, 8, ' there')
      assert.deep_equal(seen, { 'hi there' })
    end)
  end)

  it('renders its initial text without a buffer', function()
    local tree = h(Morph.Slot, { initial = 'one' })
    assert.equal(Morph.markup_to_string { tree = tree }, 'one')
  end)

  it('undoes typed text after a render', function()
    local nv = util.start()
    nv:run(function()
      local util = dofile 'spec/util.lua'
      local Morph = require 'morph'
      local h = Morph.h
      --- @param ctx morph.Ctx<{}, { title: string }>
      local function App(ctx)
        if ctx.phase == 'mount' then ctx.state = { title = 'draft' } end
        _G.retitle = function() ctx:update { title = 'final' } end
        return { _G.assert(ctx.state).title, '\n', h(Morph.Slot, { initial = 'one' }) }
      end
      _G.m = Morph.new(util.scratch_buf { focus = true }, { readonly = true })
      _G.m:mount(h(App), { debounce_ms = 0 })
      vim.api.nvim_win_set_cursor(0, { 2, 0 })
    end)
    nv:input 'A two<Esc>'
    assert.equal(util.settled(nv, { ms = 150 }).text, 'draft\none two')

    nv:run(function() _G.retitle() end)
    nv:input 'u'
    assert.equal(util.settled(nv, { ms = 150 }).text, 'final\none')

    nv:input '<C-r>'
    assert.equal(util.settled(nv, { ms = 150 }).text, 'final\none two')
    nv:stop()
  end)

  it('reports that everything was deleted when the text ends in a blank line', function()
    local nv = util.start()
    nv:run(function()
      local util = dofile 'spec/util.lua'
      local Morph = require 'morph'
      local h = Morph.h
      _G.seen = {}
      local function App()
        return {
          h(
            'text',
            { on_change = function(e) _G.seen.first = e.text end },
            h(Morph.Slot, { initial = 'one\n' })
          ),
          h(
            'text',
            { on_change = function(e) _G.seen.last = e.text end },
            h(Morph.Slot, { initial = 'two\n' })
          ),
        }
      end
      Morph.new(util.scratch_buf { focus = true }):mount(h(App), { debounce_ms = 0 })
    end)
    nv:input 'ggdG'
    assert.equal(util.settled(nv, { ms = 150 }).text, '')
    assert.deep_equal(nv:run(function() return _G.seen end), { first = '', last = '' })
    nv:stop()
  end)

  --- A locked title above a slot, where <C-s> renders a new title at once.
  --- @return test.Nvim
  local function start_with_title()
    local nv = util.start()
    nv:run(function()
      local util = dofile 'spec/util.lua'
      local Morph = require 'morph'
      local h = Morph.h
      util.scratch_buf { focus = true }
      --- @param ctx morph.Ctx<{}, { title: string }>
      local function App(ctx)
        if ctx.phase == 'mount' then
          ctx.state = { title = 'draft' }
          vim.keymap.set({ 'n', 'i' }, '<C-s>', function() ctx:update { title = 'final' } end)
        end
        return { _G.assert(ctx.state).title, '\n', h(Morph.Slot, { initial = 'one' }) }
      end
      Morph.new(0, { readonly = true }):mount(h(App), { debounce_ms = 0 })
      vim.api.nvim_win_set_cursor(0, { 2, 0 })
    end)
    return nv
  end

  it('undoes text that was typed just before a render', function()
    local nv = start_with_title()
    nv:input 'A two<C-s><Esc>'
    assert.equal(util.settled(nv, { ms = 150 }).text, 'final\none two')
    nv:input 'u'
    assert.equal(util.settled(nv, { ms = 150 }).text, 'final\none')
    nv:stop()
  end)

  it('reverts a delete past its edge that was made just before a render', function()
    local nv = start_with_title()
    nv:input 'ggdG<C-s>'
    assert.equal(util.settled(nv, { ms = 150 }).text, 'final\none')
    nv:stop()
  end)

  --- Type into a region whose text is app state, and render in the same burst.
  --- @param unmounts boolean Whether the region's on_change unmounts the app.
  --- @return string text
  --- @return string[] phases Every phase of a child component after the mount.
  local function type_and_render(unmounts)
    local nv = util.start()
    nv:run(function(...)
      local unmounts = ... --- @type boolean
      local util = dofile 'spec/util.lua'
      local Morph = require 'morph'
      local h = Morph.h
      util.scratch_buf { focus = true }
      local m = Morph.new(0, { readonly = true })
      --- @param ctx morph.Ctx<{}, {}>
      local function Child(ctx)
        table.insert(_G.phases, ctx.phase)
        return ''
      end
      --- @param ctx morph.Ctx<{}, { text: string }>
      local function App(ctx)
        if ctx.phase == 'mount' then
          ctx.state = { text = 'one' }
          vim.keymap.set('i', '<C-s>', function() ctx:refresh() end)
        end
        --- @param e { text: string }
        local function on_change(e)
          if unmounts then return m:unmount() end
          ctx:update { text = e.text }
        end
        return {
          h('text', { readonly = false, on_change = on_change }, _G.assert(ctx.state).text),
          h(Child),
        }
      end
      _G.phases = {}
      m:mount(h(App), { debounce_ms = 0 })
      _G.phases = {}
    end, unmounts)
    nv:input 'A two<C-s><Esc>'
    local text = util.settled(nv, { ms = 150 }).text
    local phases = nv:run(function() return _G.phases end) --[[@as string[] ]]
    nv:stop()
    return text, phases
  end

  it(
    'keeps text typed just before a render when the app stores the text',
    function() assert.equal((type_and_render(false)), 'one two') end
  )

  it('stays unmounted when on_change unmounts the app just before a render', function()
    local text, phases = type_and_render(true)
    assert.equal(text, 'one two')
    assert.deep_equal(phases, { 'unmount' })
  end)

  it('rejects typing while readonly, but still takes set', function()
    util.with_buf(nil, function()
      local slot --- @type morph.SlotHandle?
      Morph.new(0)
        :mount(
          h(Morph.Slot, { readonly = true, initial = 'one', on_mount = function(s) slot = s end }),
          { debounce_ms = 0 }
        )

      type_at(0, 1, 'typed')
      assert.equal(util.text(), 'one')
      assert(slot):set 'two'
      assert.equal(util.text(), 'two')
    end)
  end)

  it('gets back all its text when a delete reaches past its edge', function()
    util.with_buf(nil, function()
      mount { { name = 'a', text = 'one' }, { name = 'b', text = 'two' } }
      type_at(0, 5, ' more')
      assert.equal(util.text(), 'a:one more\nb:two\n')

      vim.api.nvim_buf_set_text(0, 0, 4, 1, 3, {})
      vim.cmd.doautocmd 'TextChanged'
      util.drain()
      assert.equal(util.text(), 'a:one more\nb:two\n')
    end)
  end)

  -- Slots that touch share their edges, so a delete across them leaves them
  -- all at one position. Undo must still give each one its own text back.
  --- @param wrapped boolean Whether an editable tag surrounds the slots
  local function undoes_a_delete_across_slots(wrapped)
    local nv = util.start()
    nv:run(function(...)
      local util = dofile 'spec/util.lua'
      local Morph = require 'morph'
      local h = Morph.h
      local in_wrapper = ... --- @type boolean
      local slots = {} --- @type table<string, morph.SlotHandle>
      _G.slot_texts = function()
        local texts = {} --- @type string[]
        for _, name in ipairs { 'a', 'b', 'c', 'locked' } do
          table.insert(texts, _G.assert(slots[name]):get())
        end
        return texts
      end
      --- @param text string
      _G.append = function(text)
        _G.assert(slots.locked):set(function(old) return old .. text end)
      end

      --- @param name string
      --- @param initial string
      --- @param readonly? boolean
      local function slot(name, initial, readonly)
        return h(Morph.Slot, {
          key = name,
          initial = initial,
          readonly = readonly,
          on_mount = function(handle) slots[name] = handle end,
        })
      end
      local tree = {
        slot('a', 'a1\na2\n'),
        slot('b', 'b1\nb2\n'),
        slot('c', 'c1\nc2\n'),
        slot('locked', 'end', true),
      }
      if in_wrapper then tree = { h('text', { readonly = false }, tree) } end
      _G.m = Morph.new(util.scratch_buf { focus = true }, { readonly = true })
      _G.m:mount(tree, { debounce_ms = 0 })
      vim.api.nvim_win_set_cursor(0, { 2, 0 })
    end, wrapped)

    --- @param keys string
    --- @return string text
    --- @return string[] slots
    local function press(keys)
      nv:input(keys)
      local after = util.settled(nv, { ms = 150 })
      return after.text, nv:run(function() return _G.slot_texts() end)
    end

    local text, slots = press 'V3jd'
    assert.equal(text, 'a1\nc2\nend')
    assert.deep_equal(slots, { 'a1\n', '', 'c2\n', 'end' })
    nv:run(function() _G.append '!' end)

    for _ = 1, 2 do
      text, slots = press 'u'
      assert.equal(text, 'a1\na2\nb1\nb2\nc1\nc2\nend!')
      assert.deep_equal(slots, { 'a1\na2\n', 'b1\nb2\n', 'c1\nc2\n', 'end!' })

      text, slots = press '<C-r>'
      assert.equal(text, 'a1\nc2\nend!')
      assert.deep_equal(slots, { 'a1\n', '', 'c2\n', 'end!' })
    end
    nv:stop()
  end

  it('undoes a delete across slots that touch', function() undoes_a_delete_across_slots(false) end)

  it(
    'undoes a delete across slots inside an editable tag',
    function() undoes_a_delete_across_slots(true) end
  )
end)
