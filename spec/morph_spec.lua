--- @diagnostic disable: assign-type-mismatch
--- @diagnostic disable: inject-field
--- @diagnostic disable: missing-fields
--- @diagnostic disable: need-check-nil
--- @diagnostic disable: param-type-mismatch
--- @diagnostic disable: redundant-parameter

local Test = require 'nvl.test'
local describe, it = Test.describe, Test.it
local assert = Test.assert

-- Real nvim makes vim.version callable via a __call metatable, which the
-- analyzer's bundled std does not model, so the call is typed as a plain table.
vim.print(tostring(vim.version()))

-- Set NVIM_TEST to enable testing of internal functions
vim.env.NVIM_TEST = 'true'

local Morph = require 'morph'
local h = Morph.h
local Pos00 = Morph.Pos00
local Extmark = Morph.Extmark
--- @type spec.util
local util = dofile 'spec/util.lua'

--------------------------------------------------------------------------------
-- TEST HELPERS
--------------------------------------------------------------------------------

local function get_lines() return vim.api.nvim_buf_get_lines(0, 0, -1, true) end
local function get_text() return vim.iter(vim.api.nvim_buf_get_lines(0, 0, -1, true)):join '\n' end
local function line_count() return vim.api.nvim_buf_line_count(0) end

--- @param start_row integer
--- @param start_col integer
--- @param end_row integer
--- @param end_col integer
--- @param repl string[]
local function set_text(start_row, start_col, end_row, end_col, repl)
  vim.api.nvim_buf_set_text(0, start_row, start_col, end_row, end_col, repl)
end

--- @param pos [integer, integer]
local function set_cursor(pos) vim.api.nvim_win_set_cursor(0, pos) end

-- Execute a test within a temporary buffer that is cleaned up afterward
-- (the shared implementation lives in spec/util.lua).
local with_buf = util.with_buf

--------------------------------------------------------------------------------
-- ASSERTION HELPERS
--------------------------------------------------------------------------------

--- Assert that get_elements_at returns elements with the expected IDs (in order).
--- @param renderer morph.Morph
--- @param pos [integer, integer]
--- @param expected_ids string[]
local function assert_elements_at(renderer, pos, expected_ids)
  local elements = renderer:get_elements_at(pos)
  local actual_ids = vim.tbl_map(function(e) return e.attributes.id end, elements)
  assert.deep_equal(actual_ids, expected_ids)
end

--- Assert that an element has the expected start and stop positions.
--- @param renderer morph.Morph
--- @param id string
--- @param expected_start table
--- @param expected_stop table
local function assert_element_bounds(renderer, id, expected_start, expected_stop)
  local elem = renderer:get_element_by_id(id)
  assert.ok(elem, 'Element with id "' .. id .. '" not found')
  assert.deep_equal(elem.extmark.start, expected_start)
  assert.deep_equal(elem.extmark.stop, expected_stop)
end

--------------------------------------------------------------------------------
-- REUSABLE COMPONENT FIXTURES
--------------------------------------------------------------------------------

--- Creates a component that captures its context for later inspection.
--- @param captured_contexts table<string, morph.Ctx<{id: string}, {phase: string, count: integer}>> Table to store contexts by id
--- @return fun(ctx: morph.Ctx<{id: string}, {phase: string, count: integer}>): morph.Tree
local function make_counter(captured_contexts)
  return function(ctx)
    if ctx.phase == 'mount' then ctx.state = { phase = ctx.phase, count = 1 } end
    local state = assert(ctx.state)
    state.phase = ctx.phase
    captured_contexts[ctx.props.id] = ctx
    return { { 'Value: ', h.Number({}, tostring(state.count)) } }
  end
end

--------------------------------------------------------------------------------
-- TESTS
--------------------------------------------------------------------------------

describe('Morph', function()
  ------------------------------------------------------------------------------
  -- BASIC RENDERING
  ------------------------------------------------------------------------------

  describe('basic rendering', function()
    it('renders text in an empty buffer', function()
      with_buf({}, function()
        local r = Morph.new(0)
        r:render { 'hello', ' ', 'world' }
        assert.deep_equal(get_lines(), { 'hello world' })
      end)
    end)

    it('reconciles correctly across multiple renders', function()
      with_buf({}, function()
        local r = Morph.new(0)
        r:render { 'hello', ' ', 'world' }
        assert.deep_equal(get_lines(), { 'hello world' })

        r:render { 'goodbye', ' ', 'world' }
        assert.deep_equal(get_lines(), { 'goodbye world' })

        r:render { 'hello', ' ', 'universe' }
        assert.deep_equal(get_lines(), { 'hello universe' })
      end)
    end)

    it('renders h() tags with highlight groups', function()
      with_buf({}, function()
        local r = Morph.new(0)
        r:render {
          h('text', { hl = 'HighlightGroup' }, 'hello '),
          h('text', { hl = 'HighlightGroup' }, 'world'),
        }
        assert.deep_equal(get_lines(), { 'hello world' })
      end)
    end)

    it('renders numbers as strings', function()
      with_buf({}, function()
        local r = Morph.new(0)
        r:render { 'count: ', 42 }
        assert.deep_equal(get_lines(), { 'count: 42' })
      end)
    end)

    it('renders negative and decimal numbers', function()
      with_buf({}, function()
        local r = Morph.new(0)
        r:render { 'negative: ', -5, ', decimal: ', 3.14 }
        assert.deep_equal(get_lines(), { 'negative: -5, decimal: 3.14' })
      end)
    end)

    it('renders numbers within tags', function()
      with_buf({}, function()
        local r = Morph.new(0)
        r:render {
          h('text', { hl = 'Number' }, { 'Value: ', 123 }),
        }
        assert.deep_equal(get_lines(), { 'Value: 123' })
      end)
    end)

    it('treats vim.NIL as nil (produces no output)', function()
      with_buf({}, function()
        local r = Morph.new(0)
        r:render { 'before', vim.NIL, 'after' }
        assert.deep_equal(get_lines(), { 'beforeafter' })
      end)
    end)

    it('treats boolean false and true as nil (produces no output)', function()
      with_buf({}, function()
        local r = Morph.new(0)
        r:render { 'before', false, 'after' }
        assert.deep_equal(get_lines(), { 'beforeafter' })

        r:render { 'start', true, 'end' }
        assert.deep_equal(get_lines(), { 'startend' })
      end)
    end)

    it('flattens deeply nested arrays', function()
      with_buf({}, function()
        local r = Morph.new(0)
        r:render {
          { { { 'deep' } } },
          { { 'medium' } },
          { 'shallow' },
        }
        assert.deep_equal(get_lines(), { 'deepmediumshallow' })
      end)
    end)

    it('handles empty content gracefully', function()
      with_buf({}, function()
        local r = Morph.new(0)
        r:render {}
        assert.deep_equal(get_lines(), { '' })
      end)
    end)

    it('handles tree with only newlines', function()
      with_buf({}, function()
        local r = Morph.new(0)
        r:render { '\n\n\n' }
        assert.deep_equal(get_lines(), { '', '', '', '' })
      end)
    end)
  end)

  ------------------------------------------------------------------------------
  -- LINE MANAGEMENT
  ------------------------------------------------------------------------------

  describe('line management', function()
    it('adds lines when content grows', function()
      with_buf({}, function()
        local r = Morph.new(0)
        r:render { 'line 1', '\n', 'line 2' }
        assert.deep_equal(get_lines(), { 'line 1', 'line 2' })

        r:render { 'line 1', '\n', 'line 2\n', 'line 3' }
        assert.deep_equal(get_lines(), { 'line 1', 'line 2', 'line 3' })
      end)
    end)

    it('removes lines when content shrinks', function()
      with_buf({}, function()
        local r = Morph.new(0)
        r:render { 'line 1', '\nline 2', '\nline 3' }
        assert.deep_equal(get_lines(), { 'line 1', 'line 2', 'line 3' })

        r:render { 'line 1', '\nline 3' }
        assert.deep_equal(get_lines(), { 'line 1', 'line 3' })
      end)
    end)

    it('handles multiple consecutive newlines', function()
      with_buf({}, function()
        local r = Morph.new(0)
        r:render { 'line1\n\n\nline4' }
        assert.deep_equal(get_lines(), { 'line1', '', '', 'line4' })
      end)
    end)
  end)

  ------------------------------------------------------------------------------
  -- NESTED ELEMENTS
  ------------------------------------------------------------------------------

  describe('nested elements', function()
    it('renders and updates nested h() tags', function()
      with_buf({}, function()
        local r = Morph.new(0)
        r:render {
          h('text', {}, { 'first line' }),
          '\n',
          h('text', {}, 'second line'),
        }
        assert.deep_equal(get_lines(), { 'first line', 'second line' })

        r:render {
          h('text', {}, 'updated first line'),
          '\n',
          h('text', {}, 'third line'),
        }
        assert.deep_equal(get_lines(), { 'updated first line', 'third line' })
      end)
    end)

    it('renders h.HighlightGroup shorthand with nested children', function()
      with_buf({}, function()
        local r = Morph.new(0)
        r:render {
          h.Comment({ id = 'merged-attrs' }, {
            'comment start ',
            h.String({}, 'string'),
            ' comment end',
          }),
        }
        assert.deep_equal(get_text(), 'comment start string comment end')

        local comment_elem = r:get_elements_at { 0, 0 }
        assert.deep_equal(#comment_elem, 1)
        assert.deep_equal(comment_elem[1].attributes.hl, 'Comment')

        local string_elem = r:get_elements_at { 0, 14 }
        assert.deep_equal(#string_elem, 2)
        assert.deep_equal(string_elem[1].attributes.hl, 'String')
        assert.deep_equal(string_elem[2].attributes.hl, 'Comment')
      end)
    end)
  end)

  ------------------------------------------------------------------------------
  -- PATCH_LINES
  ------------------------------------------------------------------------------

  describe('patch_lines', function()
    it('is idempotent when content unchanged', function()
      local lines = {
        [[{ {]],
        [[    bounds = {]],
        [[      start1 = { 1, 1 },]],
        [[      stop1 = { 4, 1 }]],
        [[    },]],
        [[    end_right_gravity = true,]],
        [[    id = 1,]],
        [[    ns_id = 623,]],
        [[    ns_name = "morph:91",]],
        [[    right_gravity = false]],
        [[  } }]],
        [[]],
      }
      with_buf(lines, function()
        Morph.patch_lines(0, nil, lines)
        assert.deep_equal(get_lines(), lines)

        Morph.patch_lines(0, lines, lines)
        assert.deep_equal(get_lines(), lines)

        Morph.patch_lines(0, lines, lines)
        assert.deep_equal(get_lines(), lines)
      end)
    end)

    it('handles complete content replacement', function()
      with_buf({ 'old line 1', 'old line 2', 'old line 3' }, function()
        Morph.patch_lines(0, { 'old line 1', 'old line 2', 'old line 3' }, { 'new content' })
        assert.deep_equal(get_lines(), { 'new content' })
      end)
    end)

    it('handles expanding content', function()
      with_buf({ 'single' }, function()
        Morph.patch_lines(0, { 'single' }, { 'line 1', 'line 2', 'line 3', 'line 4' })
        assert.deep_equal(get_lines(), { 'line 1', 'line 2', 'line 3', 'line 4' })
      end)
    end)

    it('restores the view on the first render only', function()
      -- A write that inserts above the cursor leaves the cursor at the end of
      -- the inserted block, and nvim scrolls to follow it. On the first render
      -- the buffer holds scaffolding that is about to be replaced wholesale,
      -- so following it parks the cursor at the bottom of the new document and
      -- the viewport with it. Later renders must keep nvim's own behaviour: the
      -- cursor stays on the text it was on, which is what an incremental edit
      -- wants.
      with_buf({ '' }, function()
        local new = {}
        for i = 1, 60 do
          new[i] = 'line ' .. i
        end

        Morph.patch_lines(0, { '' }, new, { first = true })
        assert.deep_equal(get_lines(), new)
        assert.deep_equal(vim.api.nvim_win_get_cursor(0)[1], 1, 'the first render must not scroll')

        -- A later render grows the document below the cursor. nvim moves the
        -- cursor onto the line it was on, and patch_lines must not undo that.
        set_cursor { 10, 0 }
        local grown = vim.deepcopy(new)
        for i = 1, 20 do
          grown[#grown + 1] = 'appended ' .. i
        end
        Morph.patch_lines(0, new, grown)
        assert.deep_equal(get_lines(), grown)
        assert.deep_equal(
          vim.api.nvim_win_get_cursor(0)[1],
          10,
          'a later render must not move the cursor'
        )
      end)
    end)

    it('pulls the view back when first-render inserts push the cursor off screen', function()
      -- The scaffold's only line survives as the common suffix, so every new
      -- line is inserted above the cursor, and nvim scrolls to follow it.
      with_buf({ 'end' }, function()
        local new = {}
        for i = 1, 60 do
          new[i] = 'line ' .. i
        end
        new[#new + 1] = 'end'
        assert.ok(
          vim.api.nvim_win_get_height(0) < 60,
          'the window must be shorter than the inserts'
        )

        Morph.patch_lines(0, { 'end' }, new, { first = true })
        assert.deep_equal(get_lines(), new)
        assert.deep_equal(vim.api.nvim_win_get_cursor(0)[1], 1)
        assert.deep_equal(vim.fn.winsaveview().topline, 1)
      end)
    end)

    it('uses full buffer replace when line count delta exceeds threshold', function()
      with_buf({}, function()
        local old = {}
        for i = 1, 600 do
          table.insert(old, 'old line ' .. i)
        end
        local new = {}
        for i = 1, 1000 do
          table.insert(new, 'new line ' .. i)
        end
        Morph.patch_lines(0, old, new)
        local lines = get_lines()
        assert.deep_equal(#lines, 1000)
        assert.deep_equal(lines[1], 'new line 1')
        assert.deep_equal(lines[1000], 'new line 1000')
      end)
    end)
  end)

  ------------------------------------------------------------------------------
  -- CHANGEDTICK DIFF-BASE REUSE
  --
  -- render() may pass text_content.lines to patch_lines instead of letting it
  -- fetch the buffer, but only when b:changedtick proves the snapshot is still
  -- current. These tests count the fetches directly.
  ------------------------------------------------------------------------------

  describe('changedtick diff-base reuse', function()
    --- Run fn while counting nvim_buf_get_lines calls, restoring the API after.
    --- @param fn fun()
    --- @return integer calls
    local function count_fetches(fn)
      local original = vim.api.nvim_buf_get_lines
      local calls = 0
      vim.api.nvim_buf_get_lines = function(bufnr, start, stop, strict)
        calls = calls + 1
        return original(bufnr, start, stop, strict)
      end
      local ok, err = pcall(fn)
      vim.api.nvim_buf_get_lines = original
      if not ok then error(err, 0) end
      return calls
    end

    it('reuses the snapshot when the buffer is unchanged', function()
      with_buf({}, function()
        local r = Morph.new(0)
        r:render { 'alpha\nbeta' }

        local calls = count_fetches(function() r:render { 'alpha\nbeta' } end)
        assert.deep_equal(calls, 0)
        assert.deep_equal(get_lines(), { 'alpha', 'beta' })
      end)
    end)

    it('fetches again after an external buffer change', function()
      with_buf({}, function()
        local r = Morph.new(0)
        r:render { 'alpha\nbeta' }
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'external' })

        local calls = count_fetches(function() r:render { 'alpha\nbeta' } end)
        assert.deep_equal(calls, 1)
        assert.deep_equal(get_lines(), { 'alpha', 'beta' })
      end)
    end)

    it('reuses the lines the guard read after an accepted burst', function()
      with_buf({}, function()
        local r = Morph.new(0)
        local function tree(text)
          return { h('text', { id = 'editable', on_change = function() end }, text) }
        end
        r:render(tree 'hello')

        set_text(0, 0, 0, 5, { 'HELLO' })
        vim.cmd.doautocmd 'TextChanged'

        local calls = count_fetches(function() r:render(tree 'HELLO') end)
        assert.deep_equal(calls, 0)
        assert.deep_equal(get_lines(), { 'HELLO' })
      end)
    end)
  end)

  ------------------------------------------------------------------------------
  -- GET_ELEMENTS_AT
  --
  -- Tests for querying elements at cursor positions. Elements are returned
  -- sorted from innermost to outermost.
  ------------------------------------------------------------------------------

  describe('get_elements_at', function()
    it('returns empty array for empty buffer', function()
      with_buf({}, function()
        local r = Morph.new(0)
        local pos_infos = r:get_elements_at { 0, 0 }
        assert.deep_equal(pos_infos, {})
      end)
    end)

    it('returns empty array for position beyond buffer end', function()
      with_buf({}, function()
        local r = Morph.new(0)
        r:render { h('text', { id = 'tag' }, 'short') }

        local elems = r:get_elements_at { 0, 100 }
        assert.deep_equal(#elems, 0)

        elems = r:get_elements_at { 10, 0 }
        assert.deep_equal(#elems, 0)
      end)
    end)

    it('returns correct element for position within bounds', function()
      with_buf({}, function()
        local r = Morph.new(0)
        -- Text:
        --   00000000001
        --   01234567890
        --   Hello World
        r:render {
          h('text', { hl = 'HighlightGroup1' }, 'Hello'),
          h('text', { hl = 'HighlightGroup2' }, ' World'),
        }

        local tags = r:get_elements_at { 0, 2 }
        assert.deep_equal(#tags, 1)
        assert.deep_equal(tags[1].attributes.hl, 'HighlightGroup1')
        assert.deep_equal(tags[1].extmark.start, Pos00.new(0, 0))
        assert.deep_equal(tags[1].extmark.stop, Pos00.new(0, 5))

        tags = r:get_elements_at { 0, 4 }
        assert.deep_equal(#tags, 1)
        assert.deep_equal(tags[1].attributes.hl, 'HighlightGroup1')
        assert.deep_equal(tags[1].extmark.start, Pos00.new(0, 0))
        assert.deep_equal(tags[1].extmark.stop, Pos00.new(0, 5))

        tags = r:get_elements_at { 0, 5 }
        assert.deep_equal(#tags, 1)
        assert.deep_equal(tags[1].attributes.hl, 'HighlightGroup2')
        assert.deep_equal(tags[1].extmark.start, Pos00.new(0, 5))
        assert.deep_equal(tags[1].extmark.stop, Pos00.new(0, 11))
      end)
    end)

    it('includes both adjacent elements in insert mode', function()
      with_buf({}, function()
        local r = Morph.new(0)
        -- Text:
        --   00000000001
        --   01234567890
        --   Hello World
        r:render {
          h('text', { hl = 'HighlightGroup1' }, 'Hello'),
          h('text', { hl = 'HighlightGroup2' }, ' World'),
        }

        local tags = r:get_elements_at({ 0, 5 }, 'i')
        assert.deep_equal(#tags, 2)
        assert.deep_equal(tags[1].attributes.hl, 'HighlightGroup1')
        assert.deep_equal(tags[2].attributes.hl, 'HighlightGroup2')
      end)
    end)

    it('returns elements enclosing empty lines', function()
      with_buf({}, function()
        local r = Morph.new(0)
        -- Text:
        --   012345
        -- 0 Header
        -- 1
        -- 2

        local lines = Morph.markup_to_lines { tree = h('text', {}, { 'Header\n\n' }) }
        assert.deep_equal(lines, { 'Header', '', '' })

        r:render(h('text', {}, { 'Header\n\n' }))

        local tags = r:get_elements_at { 0, 2 }
        assert.deep_equal(#tags, 1)
        assert.deep_equal(tags[1].extmark.start, Pos00.new(0, 0))
        assert.deep_equal(tags[1].extmark.stop, Pos00.new(2, 0))
      end)
    end)

    it('returns multiple elements for overlapping text (innermost first)', function()
      with_buf({}, function()
        local r = Morph.new(0)
        r:render {
          h('text', { hl = 'HighlightGroup1' }, {
            'Hello',
            h(
              'text',
              { hl = 'HighlightGroup2', extmark = { hl_group = 'HighlightGroup2' } },
              ' World'
            ),
          }),
        }

        local tags = r:get_elements_at { 0, 5 }
        assert.deep_equal(#tags, 2)
        assert.deep_equal(tags[1].attributes.hl, 'HighlightGroup2')
        assert.deep_equal(tags[2].attributes.hl, 'HighlightGroup1')
      end)
    end)

    it('returns elements sorted innermost to outermost for nested tags', function()
      with_buf({}, function()
        local r = Morph.new(0)
        -- Text:
        --   00000000001111111111222222222
        --   0123456789012345678901234567890
        --   startmiddleinnermostafterend
        r:render {
          h('text', { id = 'level1', hl = 'Level1' }, {
            'start',
            h('text', { id = 'level2', hl = 'Level2' }, {
              'middle',
              h('text', { id = 'level3', hl = 'Level3' }, { 'innermost' }),
              'after',
            }),
            'end',
          }),
        }

        -- Position in 'innermost' -> all three levels
        assert_elements_at(r, { 0, 11 }, { 'level3', 'level2', 'level1' })

        -- Position in 'middle' -> two levels
        assert_elements_at(r, { 0, 7 }, { 'level2', 'level1' })

        -- Position in 'start' -> outermost only
        assert_elements_at(r, { 0, 2 }, { 'level1' })
      end)
    end)

    it('excludes sibling elements (only returns ancestors)', function()
      with_buf({}, function()
        local r = Morph.new(0)
        -- Text:
        --   0123456789012345678901234567890
        --   preinner-preinner-textinner-postpost
        r:render {
          'pre',
          h('text', { id = 'outer' }, {
            'inner-pre',
            h('text', { id = 'inner' }, { 'inner-text' }),
            'inner-post',
          }),
          'post',
        }

        local tags = r:get_elements_at { 0, 11 }
        assert.deep_equal(#tags, 1)
        assert.deep_equal(tags[1].attributes.id, 'outer')

        tags = r:get_elements_at { 0, 12 }
        assert.deep_equal(#tags, 2)
        assert.deep_equal(tags[1].attributes.id, 'inner')
        assert.deep_equal(tags[2].attributes.id, 'outer')
      end)
    end)

    it('does not return sibling elements in complex nested structures', function()
      with_buf({}, function()
        local r = Morph.new(0)
        local captured_events = {}

        -- Text:
        --   0         1         2
        --   0123456789012345678901234567890
        --   sibling outer middle inner
        r:render {
          h('text', {
            id = 'sibling',
            on_change = function(e)
              table.insert(captured_events, { id = 'sibling', text = e.text })
            end,
          }, 'sibling'),
          ' ',
          h('text', {
            id = 'outer',
            on_change = function(e)
              table.insert(captured_events, { id = 'outer', text = e.text })
            end,
          }, {
            'outer ',
            h('text', { id = 'middle' }, {
              'middle ',
              h('text', {
                id = 'inner',
                on_change = function(e)
                  table.insert(captured_events, { id = 'inner', text = e.text })
                end,
              }, 'inner'),
            }),
          }),
        }

        -- Position in 'inner' -> inner, middle, outer (not sibling)
        assert_elements_at(r, { 0, 23 }, { 'inner', 'middle', 'outer' })

        -- Position in 'sibling' -> sibling only
        assert_elements_at(r, { 0, 3 }, { 'sibling' })

        -- Position in 'outer ' text -> outer only
        assert_elements_at(r, { 0, 9 }, { 'outer' })
      end)
    end)

    it('handles tags with same boundaries (both returned, inner first)', function()
      with_buf({}, function()
        local r = Morph.new(0)
        r:render {
          h('text', { id = 'outer', hl = 'Outer' }, {
            h('text', { id = 'inner', hl = 'Inner' }, { 'same-bounds' }),
          }),
        }

        local tags = r:get_elements_at { 0, 5 }
        assert.deep_equal(#tags, 2)
        assert.deep_equal(tags[1].attributes.id, 'inner')
        assert.deep_equal(tags[2].attributes.id, 'outer')
      end)
    end)

    it('handles empty tags at boundaries', function()
      with_buf({}, function()
        local r = Morph.new(0)
        r:render {
          'prefix',
          h('text', { id = 'empty', hl = 'Empty' }, {}),
          h('text', { id = 'normal', hl = 'Normal' }, 'content'),
          'suffix',
        }

        local tags = r:get_elements_at { 0, 8 }
        assert.deep_equal(#tags, 1)
        assert.deep_equal(tags[1].attributes.id, 'normal')

        tags = r:get_elements_at { 0, 6 }
        local ids = vim.tbl_map(function(tag) return tag.attributes.id end, tags)
        assert.deep_equal(ids, { 'empty', 'normal' })
      end)
    end)

    it('returns correct extmark positions for complex nested structures', function()
      with_buf({}, function()
        local r = Morph.new(0)
        -- Text:
        --    00000000001111111111
        --    0123456789_123456789
        -- 0: Section 1: important
        -- 1: Section 2: critical
        r:render {
          h('text', { id = 'container', hl = 'Container' }, {
            h('text', { id = 'section1', hl = 'Section' }, {
              'Section 1: ',
              h('text', { id = 'highlight1', hl = 'Highlight' }, 'important'),
            }),
            '\n',
            h('text', { id = 'section2', hl = 'Section' }, {
              'Section 2: ',
              h('text', { id = 'highlight2', hl = 'Highlight' }, 'critical'),
            }),
          }),
        }

        -- Test extmark positions:
        local extmarks = r:get_elements_at { 0, 15 } -- position in 'important'
        assert.deep_equal(#extmarks, 3)
        assert.deep_equal(extmarks[1].attributes.id, 'highlight1') -- innermost first
        assert.deep_equal(extmarks[2].attributes.id, 'section1')
        assert.deep_equal(extmarks[3].attributes.id, 'container') -- outermost last

        -- Verify extmark bounds
        assert.deep_equal(extmarks[1].extmark.start, Pos00.new(0, 11)) -- highlight1 start
        assert.deep_equal(extmarks[1].extmark.stop, Pos00.new(0, 20)) -- highlight1 stop
        assert.deep_equal(extmarks[2].extmark.start, Pos00.new(0, 0)) -- section1 start
        assert.deep_equal(extmarks[2].extmark.stop, Pos00.new(0, 20)) -- section1 stop
        assert.deep_equal(extmarks[3].extmark.start, Pos00.new(0, 0)) -- container start
        assert.deep_equal(extmarks[3].extmark.stop, Pos00.new(1, 19)) -- container stop

        -- Test position in second highlight (after newline)
        extmarks = r:get_elements_at { 1, 15 } -- position in 'critical'
        assert.deep_equal(#extmarks, 3)
        assert.deep_equal(extmarks[1].attributes.id, 'highlight2')
        assert.deep_equal(extmarks[2].attributes.id, 'section2')
        assert.deep_equal(extmarks[3].attributes.id, 'container')

        -- Test position in section text but not in highlight
        extmarks = r:get_elements_at { 0, 5 } -- position in 'Section 1: '
        assert.deep_equal(#extmarks, 2)
        assert.deep_equal(extmarks[1].attributes.id, 'section1')
        assert.deep_equal(extmarks[2].attributes.id, 'container')
      end)
    end)

    it('handles complex nested structures with multiple siblings', function()
      with_buf({}, function()
        local r = Morph.new(0)
        -- Text:
        --    00000000001111111111
        --    0123456789_123456789
        -- 0: Section 1: important
        -- 1: Section 2: critical
        r:render {
          h('text', { id = 'container', hl = 'Container' }, {
            h('text', { id = 'section1', hl = 'Section' }, {
              'Section 1: ',
              h('text', { id = 'highlight1', hl = 'Highlight' }, 'important'),
            }),
            '\n',
            h('text', { id = 'section2', hl = 'Section' }, {
              'Section 2: ',
              h('text', { id = 'highlight2', hl = 'Highlight' }, 'critical'),
            }),
          }),
        }

        --- @param id string
        local function get_tag_bounds(id)
          local tag = r:get_element_by_id(id)
          return tag and { start = tag.extmark.start, stop = tag.extmark.stop }
        end

        -- Test positions via get_element_by_id:
        assert.deep_equal(
          get_tag_bounds 'container',
          { start = Pos00.new(0, 0), stop = Pos00.new(1, 19) }
        )
        assert.deep_equal(
          get_tag_bounds 'section1',
          { start = Pos00.new(0, 0), stop = Pos00.new(0, 20) }
        )
        assert.deep_equal(
          get_tag_bounds 'highlight1',
          { start = Pos00.new(0, 11), stop = Pos00.new(0, 20) }
        )
        assert.deep_equal(
          get_tag_bounds 'section2',
          { start = Pos00.new(1, 0), stop = Pos00.new(1, 19) }
        )
        assert.deep_equal(
          get_tag_bounds 'highlight2',
          { start = Pos00.new(1, 11), stop = Pos00.new(1, 19) }
        )

        local tags = r:get_elements_at { 0, 15 } -- position in 'important'
        assert.deep_equal(#tags, 3)
        assert.deep_equal(tags[1].attributes.id, 'highlight1')
        assert.deep_equal(tags[2].attributes.id, 'section1')
        assert.deep_equal(tags[3].attributes.id, 'container')

        -- Test position in second highlight (after newline)
        tags = r:get_elements_at { 1, 15 } -- position in 'critical'
        assert.deep_equal(#tags, 3)
        assert.deep_equal(tags[1].attributes.id, 'highlight2')
        assert.deep_equal(tags[2].attributes.id, 'section2')
        assert.deep_equal(tags[3].attributes.id, 'container')

        -- Test position in section text but not in highlight
        tags = r:get_elements_at { 0, 5 } -- position in 'Section 1: '
        assert.deep_equal(#tags, 2)
        assert.deep_equal(tags[1].attributes.id, 'section1')
        assert.deep_equal(tags[2].attributes.id, 'container')
      end)
    end)
  end)

  ------------------------------------------------------------------------------
  -- GET_ELEMENT_BY_ID
  ------------------------------------------------------------------------------

  describe('get_element_by_id', function()
    it('finds element by id', function()
      with_buf({}, function()
        local r = Morph.new(0)
        r:render {
          h('text', { id = 'outer' }, {
            'inner-pre',
            h('text', { id = 'inner' }, { 'inner-text' }),
            'inner-post',
          }),
          'post',
        }

        assert_element_bounds(r, 'outer', Pos00.new(0, 0), Pos00.new(0, 29))
        assert_element_bounds(r, 'inner', Pos00.new(0, 9), Pos00.new(0, 19))
      end)
    end)

    it('returns nil for non-existent id', function()
      with_buf({}, function()
        local r = Morph.new(0)
        r:render { h('text', { id = 'exists' }, 'content') }

        assert.ok(r:get_element_by_id 'exists')
        assert.is_nil(r:get_element_by_id 'does-not-exist')
      end)
    end)
  end)

  ------------------------------------------------------------------------------
  -- EXTMARK EDGE CASES
  ------------------------------------------------------------------------------

  describe('extmark edge cases', function()
    it('handles extmarks at buffer boundaries', function()
      with_buf({}, function()
        local r = Morph.new(0)
        r:render {
          h('text', { id = 'start-boundary' }, 'start'),
          ' middle ',
          h('text', { id = 'end-boundary' }, 'end'),
        }

        assert.deep_equal(get_lines(), { 'start middle end' })
        assert_element_bounds(r, 'start-boundary', Pos00.new(0, 0), Pos00.new(0, 5))
        assert_element_bounds(r, 'end-boundary', Pos00.new(0, 13), Pos00.new(0, 16))

        r:render {
          'prefix ',
          h('text', { id = 'buffer-end' }, 'at-end'),
        }

        assert_element_bounds(r, 'buffer-end', Pos00.new(0, 7), Pos00.new(0, 13))
      end)
    end)

    it('handles zero-width extmarks', function()
      with_buf({}, function()
        local r = Morph.new(0)
        local captured_events = {}

        r:render {
          'before',
          h('text', {
            id = 'zero-width',
            on_change = function(e)
              table.insert(captured_events, { id = 'zero-width', text = e.text })
            end,
          }, ''),
          'after',
        }

        assert.deep_equal(get_lines(), { 'beforeafter' })

        local zero_elem = r:get_element_by_id 'zero-width'
        assert.ok(zero_elem)
        assert.deep_equal(zero_elem.extmark.start, Pos00.new(0, 6))
        assert.deep_equal(zero_elem.extmark.stop, Pos00.new(0, 6))

        -- Can detect zero-width extmark at its position (top-level strings
        -- also get implicit text tags now, so filter by id)
        local elements = r:get_elements_at { 0, 6 }
        local ids = vim.tbl_map(function(el) return el.attributes.id end, elements)
        assert.equal(vim.tbl_contains(ids, 'zero-width'), true)

        -- Inserting text triggers on_change
        set_text(0, 6, 0, 6, { 'inserted' })
        vim.cmd.doautocmd 'TextChanged'

        assert.deep_equal(get_text(), 'beforeinsertedafter')
        assert.deep_equal(#captured_events, 1)
        assert.deep_equal(captured_events[1].text, 'inserted')
      end)
    end)

    it('handles extmark spanning multiple lines', function()
      with_buf({}, function()
        local r = Morph.new(0)
        r:render {
          h('text', { id = 'multiline' }, {
            'line 1\n',
            'line 2\n',
            'line 3',
          }),
        }

        assert.deep_equal(get_lines(), { 'line 1', 'line 2', 'line 3' })

        local elem = r:get_element_by_id 'multiline'
        assert.ok(elem)
        assert.deep_equal(elem.extmark.start, Pos00.new(0, 0))
        assert.deep_equal(elem.extmark.stop, Pos00.new(2, 6))
        assert.deep_equal(elem.extmark:_text(), 'line 1\nline 2\nline 3')
      end)
    end)

    it('handles blank lines at end of buffer text', function()
      with_buf({}, function()
        local r = Morph.new(0)
        local captured_changed_text = ''

        r:render {
          h('text', {
            on_change = function(e) captured_changed_text = e.text end,
          }, {
            'line 1\n',
            'line 2\n',
            '\n',
          }),
        }

        assert.deep_equal(get_lines(), { 'line 1', 'line 2', '', '' })

        local elems = r:get_elements_at { 0, 1 }
        assert.deep_equal(#elems, 1)
        assert.deep_equal(elems[1].extmark.start, Pos00.new(0, 0))
        assert.deep_equal(elems[1].extmark.stop, Pos00.new(3, 0))

        -- extmark:_text() handles blank lines at end correctly
        assert.deep_equal(elems[1].extmark:_text(), 'line 1\nline 2\n\n')

        set_text(0, 0, 3, 0, { 'modified content' })
        vim.cmd.doautocmd 'TextChanged'

        assert.deep_equal(get_text(), 'modified content')
        assert.deep_equal(captured_changed_text, 'modified content')
      end)
    end)

    it('extracts only the newline for an extmark covering just a trailing newline', function()
      -- Extmark start (0,1) stop (1,0) covers exactly the '\n' at end of line 0.
      -- The needs_trailing_newline adjustment makes stop == start, producing
      -- inverted same-line getregion positions (start col > end col), which
      -- getregion silently normalizes -- returning the character BEFORE the
      -- extmark instead of just the newline.
      with_buf({}, function()
        local r = Morph.new(0)
        r:render {
          'x',
          h('text', { id = 'nl' }, '\n'),
        }
        assert.deep_equal(get_lines(), { 'x', '' })

        local elem = r:get_element_by_id 'nl'
        assert.ok(elem)
        assert.deep_equal(elem.extmark.start, Pos00.new(0, 1))
        assert.deep_equal(elem.extmark.stop, Pos00.new(1, 0))
        assert.deep_equal(elem.extmark:_text(), '\n')
      end)
    end)

    it('handles inverted extmark positions gracefully', function()
      -- This test verifies that extmark positions becoming inverted
      -- (start > stop) is handled gracefully by returning empty string.
      -- The error message was:
      --   (morph.nvim:getregion:invalid-pos) { start, end } = { { 9, 4, 1 }, { 9, 3, 9 } }
      -- Note how line 4 > line 3, which is inverted.
      with_buf({ 'line1', 'line2', 'line3' }, function()
        -- Create an Extmark directly with inverted positions (start > stop)
        -- This simulates what happens when extmarks get corrupted
        local extmark = {
          bufnr = 0,
          ns = vim.api.nvim_create_namespace 'test',
          -- Inverted: start at row 2, stop at row 1 (0-based)
          -- This is the bug condition
          start = Pos00.new(2, 0),
          stop = Pos00.new(1, 5),
        }
        setmetatable(extmark, { __index = Extmark })

        -- Calling _text() with inverted positions should return empty string
        local result = extmark:_text()

        assert.equal(
          result,
          '',
          'Extmark:_text() should handle inverted positions gracefully (return empty string), but got: '
            .. vim.inspect(result)
        )
      end)
    end)

    it('reads a span past the buffer end only because _from_raw clamped it', function()
      -- An extmark can end one row past the last line at column 0 after a
      -- truncating edit. nvim_buf_get_text errors on end_row == line_count, so
      -- _text cannot be handed that stop row unaided; _from_raw is what keeps
      -- the read in bounds and drops the phantom newline the extra row implied.
      with_buf({}, function()
        vim.api.nvim_buf_set_lines(0, 0, -1, true, { 'abc', 'def' })

        -- Raw stop (2,0) is one past the last row; _from_raw clamps it to the
        -- last line's end before _text runs.
        local extmark = Extmark._from_raw(0, 1, 0, 0, { end_row = 2, end_col = 0 })
        assert.deep_equal(extmark.stop, Pos00.new(1, 3))
        assert.deep_equal(extmark:_text(), 'abc\ndef')
      end)
    end)

    it('reads an in-bounds span ending at column 0 as including its newline', function()
      -- The same stop shape, but on a row that exists, is the "region text ends
      -- with a newline" case: get_text returns the trailing empty line, so the
      -- newline survives the read.
      with_buf({}, function()
        vim.api.nvim_buf_set_lines(0, 0, -1, true, { 'abc', 'def', 'g' })

        local extmark = Extmark._from_raw(0, 1, 0, 0, { end_row = 2, end_col = 0 })
        assert.deep_equal(extmark.stop, Pos00.new(2, 0))
        assert.deep_equal(extmark:_text(), 'abc\ndef\n')
      end)
    end)
  end)

  ------------------------------------------------------------------------------
  -- MULTI-BYTE CHARACTER HANDLING
  ------------------------------------------------------------------------------

  describe('multi-byte characters', function()
    it('calculates correct extmark boundaries for emojis, CJK, and combining chars', function()
      with_buf({}, function()
        local r = Morph.new(0)

        local emoji_text = '🚀🌟'
        local cjk_text = '你好世界'
        local combining_text = 'é' -- e + combining acute accent

        r:render {
          h('text', { id = 'emoji-tag' }, emoji_text),
          ' ',
          h('text', { id = 'cjk-tag' }, cjk_text),
          ' ',
          h('text', { id = 'combining-tag' }, combining_text),
        }

        local expected_text = emoji_text .. ' ' .. cjk_text .. ' ' .. combining_text
        assert.deep_equal(get_text(), expected_text)

        local emoji_elem = r:get_element_by_id 'emoji-tag'
        local cjk_elem = r:get_element_by_id 'cjk-tag'
        local combining_elem = r:get_element_by_id 'combining-tag'

        assert.ok(emoji_elem)
        assert.ok(cjk_elem)
        assert.ok(combining_elem)

        assert.deep_equal(emoji_elem.extmark:_text(), emoji_text)
        assert.deep_equal(cjk_elem.extmark:_text(), cjk_text)
        assert.deep_equal(combining_elem.extmark:_text(), combining_text)
      end)
    end)

    it('handles cursor positioning in multi-byte sequences', function()
      with_buf({}, function()
        local r = Morph.new(0)

        r:render {
          'ASCII',
          h('text', { id = 'mixed', hl = 'Test' }, '🎯中文'),
          'more',
        }

        assert.deep_equal(get_text(), 'ASCII🎯中文more')

        local mixed_elem = r:get_element_by_id 'mixed'
        assert.ok(mixed_elem)

        local elements_at_start = r:get_elements_at { 0, 5 }
        assert.deep_equal(#elements_at_start, 1)
        assert.deep_equal(elements_at_start[1].attributes.id, 'mixed')

        local elements_in_middle = r:get_elements_at { 0, 7 }
        assert.deep_equal(#elements_in_middle, 1)
        assert.deep_equal(elements_in_middle[1].attributes.id, 'mixed')
      end)
    end)
  end)

  -- Bug: Deleting trailing blank line causes getregion invalid-pos error
  -- Error: (morph.nvim:getregion:invalid-pos) { start, end } = { { 9, 4, 1 }, { 9, 3, 9 } }
  --
  -- Root cause: Extmark._from_raw clamps stop but NOT start.
  -- When an extmark's start is past buffer end after deletion, we get start > stop.

  it('clamps extmark start position to buffer bounds', function()
    with_buf({}, function()
      local ns = vim.api.nvim_create_namespace 'test_extmark_clamp'

      -- Buffer: 4 lines (0-3)
      vim.api.nvim_buf_set_lines(0, 0, -1, true, { 'line 0', 'line 1', 'line 2', '' })
      assert.deep_equal(line_count(), 4)

      -- Extmark at line 3 (the last line)
      local ext_id = vim.api.nvim_buf_set_extmark(0, ns, 3, 0, { end_row = 3, end_col = 0 })

      -- Delete the last line → buffer now has 3 lines (0-2)
      vim.api.nvim_buf_set_lines(0, 3, 4, true, {})
      assert.deep_equal(line_count(), 3)

      -- Neovim returns extmark with stale position (line 3 doesn't exist)
      local raw = vim.api.nvim_buf_get_extmark_by_id(0, ns, ext_id, { details = true })
      local start_row, start_col, details = raw[1], raw[2], raw[3]

      -- BUG: _from_raw clamps stop to buffer bounds but NOT start
      local extmark = Extmark._from_raw(0, ext_id, start_row, start_col, details)

      -- start should be clamped to valid buffer line
      local last_line_idx = line_count() - 1
      assert.equal(
        extmark.start[1] <= last_line_idx,
        true,
        ('extmark.start[1] (%d) should be <= last_line_idx (%d)'):format(
          extmark.start[1],
          last_line_idx
        )
      )
    end)
  end)

  ------------------------------------------------------------------------------
  -- KEYPRESS DISPATCH
  --
  -- Tests for _dispatch_keypress routing keypresses to element handlers.
  ------------------------------------------------------------------------------

  describe('keypress dispatch', function()
    it('returns original key when no elements at cursor', function()
      with_buf({}, function()
        local r = Morph.new(0)
        r:render { 'plain text without handlers' }

        set_cursor { 1, 5 }
        local result = r:_dispatch_keypress('n', '<CR>')
        assert.deep_equal(result, '<CR>')
      end)
    end)

    it('only triggers handlers in defined regions', function()
      with_buf({}, function()
        local r = Morph.new(0)
        local captured_events = {}

        -- Text:
        --   0         1         2
        --   01345678901234567890123
        --   prefix clickable suffix
        r:render {
          'prefix ',
          h('text', {
            id = 'clickable',
            nmap = {
              ['<CR>'] = function(e)
                table.insert(captured_events, { tag_id = e.tag.attributes.id, key = e.lhs })
                return ''
              end,
            },
          }, 'clickable'),
          ' suffix',
        }

        -- Inside clickable region
        set_cursor { 1, 12 }
        local result = r:_dispatch_keypress('n', '<CR>')
        assert.deep_equal(result, '')
        assert.deep_equal(#captured_events, 1)
        assert.deep_equal(captured_events[1].tag_id, 'clickable')
        assert.deep_equal(captured_events[1].key, '<CR>')

        -- In prefix (outside)
        captured_events = {}
        set_cursor { 1, 2 }
        result = r:_dispatch_keypress('n', '<CR>')
        assert.deep_equal(result, '<CR>')
        assert.deep_equal(#captured_events, 0)

        -- In suffix (outside)
        captured_events = {}
        set_cursor { 1, 17 }
        result = r:_dispatch_keypress('n', '<CR>')
        assert.deep_equal(result, '<CR>')
        assert.deep_equal(#captured_events, 0)
      end)
    end)

    it('triggers innermost handler first for overlapping regions', function()
      with_buf({}, function()
        local r = Morph.new(0)
        local captured_events = {}

        -- Text:
        --   0         1
        --   01234567890123456789
        --   outer inner text end
        r:render {
          h('text', {
            id = 'outer',
            nmap = {
              ['x'] = function(e)
                table.insert(captured_events, { tag_id = e.tag.attributes.id })
                return 'outer-x'
              end,
            },
          }, {
            'outer ',
            h('text', {
              id = 'inner',
              nmap = {
                ['x'] = function(e)
                  table.insert(captured_events, { tag_id = e.tag.attributes.id })
                  return 'inner-x'
                end,
              },
            }, 'inner'),
            ' text',
          }),
          ' end',
        }

        -- In inner region
        set_cursor { 1, 8 }
        local result = r:_dispatch_keypress('n', 'x')
        assert.deep_equal(result, 'inner-x')
        assert.deep_equal(#captured_events, 1)
        assert.deep_equal(captured_events[1].tag_id, 'inner')

        -- In outer region but not inner
        captured_events = {}
        set_cursor { 1, 2 }
        result = r:_dispatch_keypress('n', 'x')
        assert.deep_equal(result, 'outer-x')
        assert.deep_equal(#captured_events, 1)
        assert.deep_equal(captured_events[1].tag_id, 'outer')

        -- Outside both regions
        captured_events = {}
        set_cursor { 1, 18 }
        result = r:_dispatch_keypress('n', 'x')
        assert.deep_equal(result, 'x')
        assert.deep_equal(#captured_events, 0)
      end)
    end)

    describe('event bubbling', function()
      it('bubbles to outer when bubble_up is true', function()
        with_buf({}, function()
          local r = Morph.new(0)
          local captured_events = {}

          -- Text:
          --   0         1
          --   012345678901234
          --   start inner end
          r:render {
            h('text', {
              id = 'outer',
              nmap = {
                ['b'] = function(e)
                  table.insert(captured_events, { tag_id = e.tag.attributes.id })
                  return 'b'
                end,
              },
            }, {
              'start ',
              h('text', {
                id = 'inner',
                nmap = {
                  ['b'] = function(e)
                    table.insert(captured_events, { tag_id = e.tag.attributes.id })
                    e.bubble_up = true
                    return ''
                  end,
                },
              }, 'inner'),
              ' end',
            }),
          }

          set_cursor { 1, 8 }
          local result = r:_dispatch_keypress('n', 'b')
          assert.deep_equal(result, 'b')
          assert.deep_equal(#captured_events, 2)
          assert.deep_equal(captured_events[1].tag_id, 'inner')
          assert.deep_equal(captured_events[2].tag_id, 'outer')
        end)
      end)

      it('stops at inner when bubble_up is false', function()
        with_buf({}, function()
          local r = Morph.new(0)
          local captured_events = {}

          r:render {
            h('text', {
              id = 'outer',
              nmap = {
                ['c'] = function(e)
                  table.insert(captured_events, { tag_id = e.tag.attributes.id })
                  return 'outer-handled'
                end,
              },
            }, {
              'start ',
              h('text', {
                id = 'inner',
                nmap = {
                  ['c'] = function(e)
                    table.insert(captured_events, { tag_id = e.tag.attributes.id })
                    e.bubble_up = false
                    return 'inner-handled'
                  end,
                },
              }, 'inner'),
              ' end',
            }),
          }

          set_cursor { 1, 8 }
          local result = r:_dispatch_keypress('n', 'c')
          assert.deep_equal(result, 'inner-handled')
          assert.deep_equal(#captured_events, 1)
          assert.deep_equal(captured_events[1].tag_id, 'inner')
        end)
      end)
    end)

    describe('mode-specific handlers', function()
      it('uses nmap for normal mode and imap for insert mode', function()
        with_buf({}, function()
          local r = Morph.new(0)
          local captured_events = {}

          r:render {
            h('text', {
              id = 'multi-mode',
              nmap = {
                ['m'] = function(e)
                  table.insert(captured_events, { mode = e.mode })
                  return 'normal-mode'
                end,
              },
              imap = {
                ['m'] = function(e)
                  table.insert(captured_events, { mode = e.mode })
                  return 'insert-mode'
                end,
              },
            }, 'text'),
          }

          set_cursor { 1, 2 }

          local result = r:_dispatch_keypress('n', 'm')
          assert.deep_equal(result, 'normal-mode')
          assert.deep_equal(#captured_events, 1)
          assert.deep_equal(captured_events[1].mode, 'n')

          captured_events = {}
          result = r:_dispatch_keypress('i', 'm')
          assert.deep_equal(result, 'insert-mode')
          assert.deep_equal(#captured_events, 1)
          assert.deep_equal(captured_events[1].mode, 'i')

          -- Mode with no handler returns original key
          captured_events = {}
          result = r:_dispatch_keypress('v', 'm')
          assert.deep_equal(result, 'm')
          assert.deep_equal(#captured_events, 0)
        end)
      end)
    end)

    it('cancels keypress when handler returns empty string', function()
      with_buf({}, function()
        local r = Morph.new(0)

        -- Text:
        --   0         1
        --   01234567890123456
        --   cancelable normal
        r:render {
          h('text', {
            id = 'cancel-key',
            nmap = { ['z'] = function() return '' end },
          }, 'cancelable'),
          ' normal',
        }

        set_cursor { 1, 3 }
        local result = r:_dispatch_keypress('n', 'z')
        assert.deep_equal(result, '')

        set_cursor { 1, 12 }
        result = r:_dispatch_keypress('n', 'z')
        assert.deep_equal(result, 'z')
      end)
    end)

    it('triggers handler on trailing empty line when element ends with newline', function()
      with_buf({}, function()
        local r = Morph.new(0)
        local handler_called = false

        -- Buffer has single element ending with newline:
        --   Line 0: "hello"
        --   Line 1: "" (empty, from trailing \n)
        -- Extmark covers (0,0) to (1,0)
        r:render {
          h('text', {
            id = 'with-newline',
            nmap = {
              ['<CR>'] = function()
                handler_called = true
                return ''
              end,
            },
          }, 'hello\n'),
        }

        assert.deep_equal(get_lines(), { 'hello', '' })

        -- Cursor on the trailing empty line should still trigger the handler
        set_cursor { 2, 0 } -- 1-based: row 2, col 0 (the empty line)
        local result = r:_dispatch_keypress('n', '<CR>')

        assert.deep_equal(result, '')
        assert.equal(handler_called, true, 'Handler should be called on trailing empty line')
      end)
    end)

    it('triggers second element handler when first ends with newline and second follows', function()
      with_buf({}, function()
        local r = Morph.new(0)
        local first_called = false
        local second_called = false

        -- Buffer:
        --   Line 0: "hello"
        --   Line 1: "world"
        -- Element 'first': (0,0) to (1,0) - ends at start of line 1
        -- Element 'second': (1,0) to (1,5) - covers "world"
        r:render {
          h('text', {
            id = 'first',
            nmap = {
              ['<CR>'] = function()
                first_called = true
                return 'first'
              end,
            },
          }, 'hello\n'),
          h('text', {
            id = 'second',
            nmap = {
              ['<CR>'] = function()
                second_called = true
                return 'second'
              end,
            },
          }, 'world'),
        }

        assert.deep_equal(get_lines(), { 'hello', 'world' })

        -- Cursor at start of "world" line - should be in second element only
        set_cursor { 2, 0 } -- 1-based: row 2, col 0
        local result = r:_dispatch_keypress('n', '<CR>')

        assert.deep_equal(result, 'second')
        assert.equal(first_called, false, 'First handler should NOT be called')
        assert.equal(second_called, true, 'Second handler should be called')

        -- Verify get_elements_at returns only second element in normal mode
        local elems = r:get_elements_at { 1, 0 } -- 0-based
        assert.deep_equal(#elems, 1)
        assert.deep_equal(elems[1].attributes.id, 'second')
      end)
    end)

    it('returns both elements at boundary in insert mode', function()
      with_buf({}, function()
        local r = Morph.new(0)

        -- Same setup: first element ends with newline, second follows
        r:render {
          h('text', { id = 'first' }, 'hello\n'),
          h('text', { id = 'second' }, 'world'),
        }

        assert.deep_equal(get_lines(), { 'hello', 'world' })

        -- In insert mode, cursor at boundary should see both elements
        local elems = r:get_elements_at({ 1, 0 }, 'i') -- 0-based, insert mode
        assert.deep_equal(#elems, 2)
        -- Second element is "innermost" (starts at cursor), first is "outer" (ends at cursor)
        local ids = vim.tbl_map(function(e) return e.attributes.id end, elems)
        assert.equal(vim.tbl_contains(ids, 'first'), true)
        assert.equal(vim.tbl_contains(ids, 'second'), true)
      end)
    end)

    it('does not trigger first element on non-empty line even if extmark ends there', function()
      with_buf({}, function()
        local r = Morph.new(0)
        local first_called = false

        -- Element 'first' ends at (1,0) but line 1 has content
        r:render {
          h('text', {
            id = 'first',
            nmap = {
              ['x'] = function()
                first_called = true
                return ''
              end,
            },
          }, 'hello\n'),
          'world', -- plain text, no handler
        }

        assert.deep_equal(get_lines(), { 'hello', 'world' })

        -- Cursor on "world" line - first element's handler should NOT fire
        set_cursor { 2, 0 }
        local result = r:_dispatch_keypress('n', 'x')

        -- Should return original key (no handler matched)
        assert.deep_equal(result, 'x')
        assert.equal(first_called, false)
      end)
    end)
  end)

  ------------------------------------------------------------------------------
  -- KEYMAP MANAGEMENT
  ------------------------------------------------------------------------------

  describe('keymap management', function()
    it('cleans up keymaps without error when no original mapping existed', function()
      with_buf({}, function()
        --- @type morph.Ctx<{}, integer>
        local leaked_context
        --- @param ctx morph.Ctx<{}, integer>
        local function TestComponent(ctx)
          leaked_context = ctx
          if ctx.phase == 'mount' then ctx.state = 1 end

          if ctx.state == 1 then
            return h('text', {
              nmap = { ['<Leader>nonexistent'] = function() return '' end },
            }, { 'with keymap' })
          end
          return h('text', {}, { 'without keymap' })
        end

        local r = Morph.new(0)
        r:mount(h(TestComponent))
        assert.deep_equal(get_text(), 'with keymap')

        local mapping = vim.fn.maparg('<Leader>nonexistent', 'n', false, true)
        assert.equal(vim.tbl_isempty(mapping), false)

        leaked_context:update(2)
        assert.deep_equal(get_text(), 'without keymap')

        mapping = vim.fn.maparg('<Leader>nonexistent', 'n', false, true)
        assert.equal(vim.tbl_isempty(mapping), true)
      end)
    end)

    it('restores original keymaps when component unmounts', function()
      with_buf({}, function()
        local my_orig_callback = function() end
        local my_component_callback_count = 0
        local my_component_callback = function()
          my_component_callback_count = my_component_callback_count + 1
        end
        vim.keymap.set('n', '<Leader>abc', my_orig_callback, { buffer = true })

        --- @type morph.Ctx<{}, integer>
        local leaked_context
        --- @param ctx morph.Ctx<{}, integer>
        local function TestComponent(ctx)
          leaked_context = ctx
          if ctx.phase == 'mount' then ctx.state = 1 end

          if ctx.state == 1 then
            return h('text', {
              nmap = { ['<Leader>abc'] = my_component_callback },
            }, { 'Hello World!' })
          end
          return h('text', {}, { 'Hello World (II)!' })
        end

        local r = Morph.new(0)
        local result = r:_dispatch_keypress('n', '<Leader>abc')
        assert.deep_equal(result, '<Leader>abc')
        assert.deep_equal(my_component_callback_count, 0)

        r:mount(h(TestComponent))
        assert.deep_equal(get_text(), 'Hello World!')
        assert.not_deep_equal(
          vim.fn.maparg('<Leader>abc', 'n', false, true).callback,
          my_orig_callback
        )

        -- Position cursor inside the rendered text: patch_lines leaves the
        -- cursor at an incidental position that depends on prior global state,
        -- so set it explicitly (see the sibling test above which does the same).
        set_cursor { 1, 0 }
        result = r:_dispatch_keypress('n', '<Leader>abc')
        assert.deep_equal(result, nil)
        assert.deep_equal(my_component_callback_count, 1)

        leaked_context:update(2)
        assert.deep_equal(get_text(), 'Hello World (II)!')

        set_cursor { 1, 0 }
        result = r:_dispatch_keypress('n', '<Leader>abc')
        assert.deep_equal(result, '<Leader>abc')
        assert.deep_equal(vim.fn.maparg('<Leader>abc', 'n', false, true).callback, my_orig_callback)
      end)
    end)

    it(
      'restores buffer-local keymaps into correct buffer when another buffer is current',
      function()
        -- Regression test for: Buffer-local keymaps restored into the wrong buffer
        -- When Morph renders while another buffer is current, buffer-local maps
        -- should still be restored into Morph's target buffer, not the current one.
        vim.cmd.new()
        local buf_a = vim.api.nvim_get_current_buf()
        vim.api.nvim_buf_set_lines(buf_a, 0, -1, false, { 'Buffer A' })

        -- Set up a raw buffer-local keymap in buffer A
        vim.keymap.set('n', '<Esc>', function() return '' end, { buffer = buf_a })

        -- Create Morph document in buffer A
        --- @type morph.Ctx<{}, { count: integer }>
        local leaked_ctx
        --- @param ctx morph.Ctx<{}, { count: integer }>
        local function TestComponent(ctx)
          if ctx.phase == 'mount' then
            ctx.state = { count = 1 }
            leaked_ctx = ctx
          end
          return h('text', {
            id = 'test',
            nmap = {
              ['x'] = function() return '' end,
            },
          }, 'Content: ' .. ctx.state.count)
        end

        local r = Morph.new(buf_a)
        r:mount(h(TestComponent))

        -- Verify buffer A has the Morph keymap
        local buf_a_mapping = vim.fn.maparg('x', 'n', false, true)
        assert.equal(vim.tbl_isempty(buf_a_mapping), false, 'Buffer A should have x mapping')

        -- Create buffer B and make it current
        vim.cmd.new()
        local buf_b = vim.api.nvim_get_current_buf()
        vim.api.nvim_buf_set_lines(buf_b, 0, -1, false, { 'Buffer B' })

        -- Ensure we're in buffer B
        assert.deep_equal(vim.api.nvim_get_current_buf(), buf_b)

        -- Trigger a rerender of Morph while buffer B is current
        leaked_ctx:update { count = 2 }

        -- Verify buffer A still has its original <Esc> mapping
        -- Use nvim_buf_get_keymap to check specific buffer's mappings
        local buf_a_keymaps = vim.api.nvim_buf_get_keymap(buf_a, 'n')
        local buf_a_has_esc = vim.tbl_filter(function(m) return m.lhs == '<Esc>' end, buf_a_keymaps)
        assert.deep_equal(
          #buf_a_has_esc,
          1,
          'Buffer A should still have <Esc> mapping after render from buffer B'
        )

        -- Verify buffer B does NOT have buffer A's <Esc> mapping leaked into it
        local buf_b_keymaps = vim.api.nvim_buf_get_keymap(buf_b, 'n')
        local buf_b_has_esc = vim.tbl_filter(function(m) return m.lhs == '<Esc>' end, buf_b_keymaps)
        assert.deep_equal(
          #buf_b_has_esc,
          0,
          "Buffer B should NOT have buffer A's <Esc> mapping leaked into it"
        )

        -- Cleanup
        pcall(vim.api.nvim_buf_delete, buf_a, { force = true })
        pcall(vim.api.nvim_buf_delete, buf_b, { force = true })
      end
    )
  end)

  ------------------------------------------------------------------------------
  -- MOUNT INTO NON-EMPTY BUFFER
  --
  -- Regression: mount() into a non-empty buffer once let TextChanged fire after
  -- the initial render with no captured on_bytes edit, so the guard ran on an
  -- empty change and crashed. create_buf_watcher now gates on a pending-edit
  -- count, so a TextChanged with no captured user edit is a no-op.
  ------------------------------------------------------------------------------

  describe('mount into non-empty buffer', function()
    it('handles TextChanged firing when on_bytes has no captured args', function()
      with_buf({ 'existing content', 'multiple lines' }, function()
        --- @param ctx morph.Ctx<{}, { text: string }>
        local function App(ctx)
          if ctx.phase == 'mount' then ctx.state = { text = 'morph content' } end
          return h('text', {}, { ctx.state.text })
        end

        local r = Morph.new()
        r:mount(h(App))
        assert.deep_equal(get_lines(), { 'morph content' })

        -- Simulate the bug: clear the captured on_bytes args, then fire TextChanged.
        -- This can happen if TextChanged fires without a corresponding on_bytes event,
        -- e.g., when a plugin or user action triggers TextChanged without actual changes.
        r.buf_watcher.last_user_bytes_args = nil

        -- This should NOT throw "attempt to perform arithmetic on local 'start_row0' (a nil value)"
        vim.cmd.doautocmd 'TextChanged'
      end)
    end)

    it('works correctly when buffer is empty', function()
      with_buf({}, function()
        --- @param ctx morph.Ctx<{}, { text: string }>
        local function App(ctx)
          if ctx.phase == 'mount' then ctx.state = { text = 'morph content' } end
          return h('text', {}, { ctx.state.text })
        end

        local r = Morph.new()
        local ok, err = pcall(function() r:mount(h(App)) end)

        assert.equal(ok, true, 'Mount should succeed when buffer is empty: ' .. tostring(err))
        assert.deep_equal(get_lines(), { 'morph content' })
      end)
    end)
  end)

  ------------------------------------------------------------------------------
  -- KEYED LIST RECONCILIATION
  ------------------------------------------------------------------------------

  describe('keyed list reconciliation', function()
    it('correctly identifies same component across renders', function()
      with_buf({}, function()
        local mount_count = {}
        --- @type morph.Ctx<{}, { items: {key: string, comp: morph.Component<{ key: string }, { count: integer }>}[] }>
        local app_ctx

        --- @param ctx morph.Ctx<{ key: string }, { count: integer }>
        local function Counter(ctx)
          if ctx.phase == 'mount' then
            mount_count[ctx.props.key] = (mount_count[ctx.props.key] or 0) + 1
            ctx.state = { count = 1 }
          end
          return h('text', { key = ctx.props.key }, { 'Count: ' .. ctx.state.count })
        end

        --- @param ctx morph.Ctx<{}, { items: {key: string, comp: morph.Component<{ key: string }, { count: integer }>}[] }>
        local function App(ctx)
          app_ctx = ctx
          if ctx.phase == 'mount' then
            ctx.state = {
              items = {
                { key = 'a', comp = Counter },
                { key = 'b', comp = Counter },
              },
            }
          end
          return vim.tbl_map(
            function(item) return h(item.comp, { key = item.key }, {}) end,
            ctx.state.items
          )
        end

        local r = Morph.new()
        r:mount(h(App))

        -- Re-render with same components - should reuse contexts
        local old_items = app_ctx.state.items
        app_ctx:update { items = old_items }

        -- Each component should have been mounted only once
        assert.deep_equal(mount_count.a, 1, 'Component a should be mounted once')
        assert.deep_equal(mount_count.b, 1, 'Component b should be mounted once')
      end)
    end)

    it('correctly handles reordering of keyed components', function()
      with_buf({}, function()
        local key_to_init_value = {
          a = 1,
          b = 2,
          c = 3,
        }
        --- @type morph.Ctx<{}, { order: string[] }>
        local app_ctx

        --- @param ctx morph.Ctx<{ key: string }, { value: integer }>
        local function Counter(ctx)
          if ctx.phase == 'mount' then ctx.state = { value = key_to_init_value[ctx.props.key] } end
          return h('text', { key = ctx.props.key }, { ctx.props.key .. ': ' .. ctx.state.value })
        end

        --- @param ctx morph.Ctx<{}, { order: string[] }>
        local function App(ctx)
          app_ctx = ctx
          if ctx.phase == 'mount' then ctx.state = { order = { 'a', 'b', 'c' } } end
          return vim.tbl_map(function(id) return h(Counter, { key = id }, {}) end, ctx.state.order)
        end

        local r = Morph.new()
        r:mount(h(App))
        assert.deep_equal(get_lines(), { 'a: 1b: 2c: 3' })

        -- Reverse order - components should be reused
        app_ctx:update { order = { 'c', 'b', 'a' } }
        assert.deep_equal(get_lines(), { 'c: 3b: 2a: 1' })
      end)
    end)
  end)

  ------------------------------------------------------------------------------
  -- MOUNT MULTIPLE TIMES
  ------------------------------------------------------------------------------

  describe('mount multiple times', function()
    it('throws error on second mount call', function()
      with_buf({}, function()
        --- @param ctx morph.Ctx<{}, { text: string }>
        local function App(ctx)
          if ctx.phase == 'mount' then ctx.state = { text = 'initial' } end
          return h('text', {}, { ctx.state.text })
        end

        local r = Morph.new()
        r:mount(h(App))

        local ok, err = pcall(function() r:mount(h(App)) end)

        assert.equal(ok, false, 'Second mount should fail')
        assert.ok(err, 'Error should be thrown')
        assert.contains(tostring(err), 'once per buffer', 'Should show helpful error message')
      end)
    end)

    it('throws error when second Morph instance mounts on same buffer', function()
      with_buf({}, function()
        --- @param ctx morph.Ctx<{}, { text: string }>
        local function App(ctx)
          if ctx.phase == 'mount' then ctx.state = { text = 'initial' } end
          return h('text', {}, { ctx.state.text })
        end

        local r1 = Morph.new()
        r1:mount(h(App))

        local r2 = Morph.new()
        local ok, err = pcall(function() r2:mount(h(App)) end)

        assert.equal(ok, false, 'Second Morph instance should fail')
        assert.ok(err, 'Error should be thrown')
        assert.contains(tostring(err), 'once per buffer', 'Should show helpful error message')
      end)
    end)
  end)

  ------------------------------------------------------------------------------
  -- COMPONENT LIFECYCLE
  ------------------------------------------------------------------------------

  describe('component lifecycle', function()
    describe('mount phase', function()
      it('calls component with phase=mount on first render', function()
        local mount_calls = {}
        local unmount_calls = {}

        --- @param ctx morph.Ctx<{ name: string }, { value: string }>
        local function TestComponent(ctx)
          if ctx.phase == 'mount' then
            ctx.state = { value = 'Hello ' .. ctx.props.name }
            table.insert(mount_calls, ctx.props.name)
          elseif ctx.phase == 'unmount' then
            table.insert(unmount_calls, ctx.props.name)
          end
          return {
            h('text', { hl = 'TestHL' }, ctx.state.value),
            '!',
          }
        end

        local tree = {
          'Prefix: ',
          h(TestComponent, { name = 'World' }, {}),
          ' Suffix',
        }

        local lines = Morph.markup_to_lines { tree = tree }
        assert.deep_equal(lines, { 'Prefix: Hello World! Suffix' })
        assert.deep_equal(mount_calls, { 'World' })
        assert.deep_equal(unmount_calls, { 'World' })
      end)

      it('executes do_after_render callbacks immediately after mount', function()
        with_buf({}, function()
          local r = Morph.new(0)
          local callback_executed = false
          local callback_execution_order = {}

          --- @param ctx morph.Ctx<{}, {}>
          local function TestComponent(ctx)
            if ctx.phase == 'mount' then
              ctx:do_after_render(function()
                callback_executed = true
                table.insert(callback_execution_order, 'callback')
              end)
              table.insert(callback_execution_order, 'component-render')
            end
            return { h('text', { id = 'test-text' }, 'Hello World') }
          end

          r:mount(h(TestComponent))
          table.insert(callback_execution_order, 'after-mount')

          assert.equal(callback_executed, true)
          assert.deep_equal(callback_execution_order, {
            'component-render',
            'callback',
            'after-mount',
          })
          assert.deep_equal(get_text(), 'Hello World')
        end)
      end)

      it('executes multiple do_after_render callbacks in registration order', function()
        with_buf({}, function()
          local r = Morph.new(0)
          local execution_order = {}

          --- @param ctx morph.Ctx<{}, {}>
          local function TestComponent(ctx)
            if ctx.phase == 'mount' then
              ctx:do_after_render(function() table.insert(execution_order, 'first') end)
              ctx:do_after_render(function() table.insert(execution_order, 'second') end)
              ctx:do_after_render(function() table.insert(execution_order, 'third') end)
            end
            return { h('text', { id = 'test' }, 'Multiple callbacks') }
          end

          r:mount(h(TestComponent))

          assert.deep_equal(execution_order, { 'first', 'second', 'third' })
        end)
      end)

      it(
        'executes do_after_render callbacks even when update is called during update phase',
        function()
          with_buf({}, function()
            local callback_executed = false
            --- @type morph.Ctx<{}, { open: boolean, updated: boolean }>
            local capture_ctx

            --- @param ctx morph.Ctx<{}, { open: boolean, updated: boolean }>
            local function ComponentWithCallback(ctx)
              if ctx.phase == 'mount' then
                ctx.state = { open = false, updated = false }
                capture_ctx = ctx
              end
              -- Only schedule callback and call update on the first update when open becomes true
              if ctx.state.open and ctx.phase == 'update' and not ctx.state.updated then
                ctx:do_after_render(function() callback_executed = true end)
                -- Mark as updated to prevent infinite loop
                ctx.state.updated = true
                ctx:update(ctx.state)
              end
              return { ctx.state.open and 'open' or 'closed' }
            end

            local r = Morph.new(0)
            r:mount(h(ComponentWithCallback))
            assert.deep_equal(get_text(), 'closed')
            assert.equal(callback_executed, false)

            -- Now trigger the update that causes the issue
            capture_ctx.state.open = true
            capture_ctx:refresh()

            -- The callback should have been executed
            assert.equal(
              callback_executed,
              true,
              'do_after_render callback should be executed even when ctx:update is called during update phase'
            )
          end)
        end
      )

      it('does not re-render when update called during mount phase', function()
        with_buf({}, function()
          local render_count = 0

          --- @param ctx morph.Ctx<{}, { value: number }>
          local function TestComponent(ctx)
            render_count = render_count + 1
            if ctx.phase == 'mount' then
              ctx.state = { value = 1 }
              ctx:update { value = 2 }
            end
            return { 'Value: ' .. ctx.state.value }
          end

          local r = Morph.new(0)
          r:mount(h(TestComponent))

          assert.deep_equal(render_count, 1)
          assert.deep_equal(get_text(), 'Value: 2')
        end)
      end)
    end)

    describe('update phase', function()
      it('re-renders components when state changes', function()
        with_buf({}, function()
          local leaked_ctx = {} --- @type table<string, morph.Ctx<{id: string}, {phase: string, count: integer}>>
          local Counter = make_counter(leaked_ctx)

          --- @param ctx morph.Ctx<{}, { toggle1: boolean, show2: boolean }>
          local function App(ctx)
            if ctx.phase == 'mount' then ctx.state = { toggle1 = false, show2 = true } end
            leaked_ctx.app = ctx
            return {
              ctx.state.toggle1 and 'Toggle1' or h(Counter, { id = 'c1' }, {}),
              '\n',
              ctx.state.show2 and { '\n', h(Counter, { id = 'c2' }, {}) },
            }
          end

          local renderer = Morph.new()
          renderer:mount(h(App, {}, {}))

          assert.deep_equal(get_lines(), { 'Value: 1', '', 'Value: 1' })
          assert.deep_equal(leaked_ctx.c1.state.phase, 'mount')
          assert.deep_equal(leaked_ctx.c2.state.phase, 'mount')

          leaked_ctx.app:update { toggle1 = true, show2 = true }
          assert.deep_equal(get_lines(), { 'Toggle1', '', 'Value: 1' })
          assert.deep_equal(leaked_ctx.c1.state.phase, 'unmount')
          assert.deep_equal(leaked_ctx.c2.state.phase, 'update')

          leaked_ctx.app:update { toggle1 = true, show2 = false }
          assert.deep_equal(get_lines(), { 'Toggle1', '' })
          assert.deep_equal(leaked_ctx.c1.state.phase, 'unmount')
          assert.deep_equal(leaked_ctx.c2.state.phase, 'unmount')

          leaked_ctx.app:update { toggle1 = false, show2 = true }
          assert.deep_equal(get_lines(), { 'Value: 1', '', 'Value: 1' })
          assert.deep_equal(leaked_ctx.c1.state.phase, 'mount')
          assert.deep_equal(leaked_ctx.c2.state.phase, 'mount')

          leaked_ctx.c1:update { count = 2 }
          assert.deep_equal(get_lines(), { 'Value: 2', '', 'Value: 1' })
          assert.deep_equal(leaked_ctx.c1.state.phase, 'update')
          assert.deep_equal(leaked_ctx.c2.state.phase, 'update')

          leaked_ctx.c2:update { count = 3 }
          assert.deep_equal(get_lines(), { 'Value: 2', '', 'Value: 3' })
          assert.deep_equal(leaked_ctx.c1.state.phase, 'update')
          assert.deep_equal(leaked_ctx.c2.state.phase, 'update')
        end)
      end)

      it('persists child state across parent re-renders', function()
        with_buf({}, function()
          --- @type morph.Ctx<{}, { count: number }>
          local child_ctx_ref

          --- @param ctx morph.Ctx<{}, { count: number }>
          local function Child(ctx)
            if ctx.phase == 'mount' then ctx.state = { count = 0 } end
            child_ctx_ref = ctx
            return { 'Count: ' .. ctx.state.count }
          end

          --- @type morph.Ctx<{}, { label: string }>
          local parent_ctx_ref
          --- @param ctx morph.Ctx<{}, { label: string }>
          local function Parent(ctx)
            if ctx.phase == 'mount' then ctx.state = { label = 'A' } end
            parent_ctx_ref = ctx
            return {
              'Label: ' .. ctx.state.label .. '\n',
              h(Child),
            }
          end

          local r = Morph.new(0)
          r:mount(h(Parent))

          assert.deep_equal(get_text(), 'Label: A\nCount: 0')

          child_ctx_ref:update { count = 5 }
          assert.deep_equal(get_text(), 'Label: A\nCount: 5')

          parent_ctx_ref:update { label = 'B' }
          assert.deep_equal(get_text(), 'Label: B\nCount: 5')
        end)
      end)

      it('preserves sibling component state when conditional array sibling changes', function()
        -- This tests a bug where sibling components wrapped in arrays get incorrectly
        -- matched during reconciliation when a conditional sibling changes from
        -- false/nil to an array. All plain arrays have identity key 'array', so
        -- the Levenshtein algorithm can match the wrong arrays together, causing
        -- components inside to be unmounted/remounted and lose state.
        with_buf({}, function()
          --- @type morph.Ctx<{}, { filter: string }>
          local services_ctx_ref
          local services_mount_count = 0

          --- @param ctx morph.Ctx<{}, { filter: string }>
          local function Services(ctx)
            if ctx.phase == 'mount' then
              ctx.state = { filter = '' }
              services_mount_count = services_mount_count + 1
            end
            services_ctx_ref = ctx
            return { 'Filter: [' .. ctx.state.filter .. ']' }
          end

          --- @param _ctx morph.Ctx<{}, {}>
          local function Help(_ctx) return { 'Help content' } end

          --- @type morph.Ctx<{}, { show_help: boolean }>
          local parent_ctx_ref
          --- @param ctx morph.Ctx<{}, { show_help: boolean }>
          local function App(ctx)
            if ctx.phase == 'mount' then ctx.state = { show_help = false } end
            parent_ctx_ref = ctx
            return {
              'Header\n',
              -- Conditional sibling: false when hidden, array when shown
              ctx.state.show_help and { h(Help), '\n' },
              -- Services wrapped in array - this is the component whose state should persist
              { h(Services) },
            }
          end

          local r = Morph.new(0)
          r:mount(h(App))

          assert.deep_equal(get_text(), 'Header\nFilter: []')
          assert.deep_equal(services_mount_count, 1, 'Services should mount once initially')

          -- Update Services state
          services_ctx_ref:update { filter = 'docker' }
          assert.deep_equal(get_text(), 'Header\nFilter: [docker]')

          -- Toggle help ON - this should NOT cause Services to remount
          parent_ctx_ref:update { show_help = true }
          assert.deep_equal(get_text(), 'Header\nHelp content\nFilter: [docker]')
          assert.deep_equal(
            services_mount_count,
            1,
            'Services should NOT remount when sibling conditional changes'
          )
          assert.deep_equal(
            services_ctx_ref.state.filter,
            'docker',
            'Services state should be preserved'
          )

          -- Toggle help OFF - state should still be preserved
          parent_ctx_ref:update { show_help = false }
          assert.deep_equal(get_text(), 'Header\nFilter: [docker]')
          assert.deep_equal(services_mount_count, 1, 'Services should still not have remounted')
          assert.deep_equal(
            services_ctx_ref.state.filter,
            'docker',
            'Services state still preserved'
          )
        end)
      end)

      it('handles Ctx:update when on_change is nil without errors', function()
        with_buf({}, function()
          local r = Morph.new(0)
          --- @type morph.Ctx<{}, { count: integer }>
          local leaked_context = nil
          local called = 0

          --- @param ctx morph.Ctx<{}, { count: integer }>
          local function TestComponent(ctx)
            called = called + 1
            if ctx.phase == 'mount' then
              ctx.state = { count = 1 }
              leaked_context = ctx
              ctx.on_change = nil
            end
            return { h('text', { id = 'test-component' }, 'Count: ' .. ctx.state.count) }
          end

          r:mount(h(TestComponent))
          assert.deep_equal(get_text(), 'Count: 1')
          assert.deep_equal(called, 1)

          local orig_schedule = vim.schedule
          vim.schedule = function(f) return f() end
          leaked_context:update { count = 2 }
          vim.schedule = orig_schedule
        end)
      end)

      it('handles state update via do_after_render', function()
        with_buf({}, function()
          local render_count = 0

          --- @param ctx morph.Ctx<{}, { initialized: boolean }>
          local function TestComponent(ctx)
            render_count = render_count + 1
            if ctx.phase == 'mount' then
              ctx.state = { initialized = false }
              ctx:do_after_render(function()
                if not ctx.state.initialized then ctx:update { initialized = true } end
              end)
            end
            return { ctx.state.initialized and 'ready' or 'loading' }
          end

          local r = Morph.new(0)
          local orig_schedule = vim.schedule
          vim.schedule = function(f) f() end

          r:mount(h(TestComponent))

          vim.schedule = orig_schedule

          assert.deep_equal(render_count, 2)
          assert.deep_equal(get_text(), 'ready')
        end)
      end)

      it('unmounts old and mounts new when component function changes', function()
        with_buf({}, function()
          local phases_a = {}
          local phases_b = {}

          --- @param ctx morph.Ctx<{}, {}>
          local function CompA(ctx)
            table.insert(phases_a, ctx.phase)
            return { 'CompA' }
          end

          --- @param ctx morph.Ctx<{}, {}>
          local function CompB(ctx)
            table.insert(phases_b, ctx.phase)
            return { 'CompB' }
          end

          --- @type morph.Ctx<{}, { use_b: boolean }>
          local parent_ctx
          --- @param ctx morph.Ctx<{}, { use_b: boolean }>
          local function App(ctx)
            if ctx.phase == 'mount' then ctx.state = { use_b = false } end
            parent_ctx = ctx
            if ctx.state.use_b then return h(CompB) end
            return h(CompA)
          end

          local r = Morph.new(0)
          r:mount(h(App))

          -- Phase 1: Initial mount -> CompA mounts
          assert.deep_equal(phases_a, { 'mount' }, 'CompA mounts on initial render')
          assert.deep_equal(phases_b, {}, 'CompB not called yet')
          assert.deep_equal(get_text(), 'CompA')

          -- Phase 2: Switch to CompB -> CompA unmounts, CompB mounts
          parent_ctx:update { use_b = true }

          assert.deep_equal(
            phases_a,
            { 'mount', 'unmount' },
            'CompA unmounts when component function changes'
          )
          assert.deep_equal(phases_b, { 'mount' }, 'CompB mounts when component function changes')
          assert.deep_equal(get_text(), 'CompB')

          -- Phase 3: Switch back to CompA -> CompB unmounts, CompA mounts fresh
          parent_ctx:update { use_b = false }

          assert.deep_equal(
            phases_a,
            { 'mount', 'unmount', 'mount' },
            'CompA mounts fresh when switched back'
          )
          assert.deep_equal(phases_b, { 'mount', 'unmount' }, 'CompB unmounts when switched away')
          assert.deep_equal(get_text(), 'CompA')
        end)
      end)
    end)

    describe('unmount phase', function()
      it('unmounts components when buffer is deleted', function()
        local unmount_calls = {}
        local mount_calls = {}

        --- @param ctx morph.Ctx<{ name: string }, { value: string }>
        local function TestComponent(ctx)
          if ctx.phase == 'mount' then
            table.insert(mount_calls, ctx.props.name)
          elseif ctx.phase == 'unmount' then
            table.insert(unmount_calls, ctx.props.name)
          end
          return { h('text', { id = ctx.props.name }, 'Component ' .. ctx.props.name) }
        end

        --- @param ctx morph.Ctx<{}, { show_second: boolean }>
        local function App(ctx)
          if ctx.phase == 'mount' then
            ctx.state = { show_second = true }
          elseif ctx.phase == 'unmount' then
            table.insert(unmount_calls, 'app')
          end
          return {
            h(TestComponent, { name = 'first' }),
            '\n',
            ctx.state.show_second and h(TestComponent, { name = 'second' }) or nil,
          }
        end

        vim.cmd.new()
        local bufnr = vim.api.nvim_get_current_buf()
        local r = Morph.new(bufnr)
        r:mount(h(App))

        assert.deep_equal(get_lines(), { 'Component first', 'Component second' })
        assert.equal(vim.tbl_contains(mount_calls, 'first'), true)
        assert.equal(vim.tbl_contains(mount_calls, 'second'), true)
        assert.deep_equal(unmount_calls, {})

        vim.api.nvim_buf_delete(bufnr, { force = true })

        assert.equal(vim.tbl_contains(unmount_calls, 'first'), true)
        assert.equal(vim.tbl_contains(unmount_calls, 'second'), true)
        assert.equal(vim.tbl_contains(unmount_calls, 'app'), true)
      end)

      it('executes do_after_render callbacks registered during a terminal unmount', function()
        vim.cmd.new()
        local bufnr = vim.api.nvim_get_current_buf()
        local r = Morph.new(bufnr)
        local order = {}

        --- @param ctx morph.Ctx<{}, {}>
        local function TestComponent(ctx)
          if ctx.phase == 'unmount' then
            table.insert(order, 'unmount')
            ctx:do_after_render(function() table.insert(order, 'callback') end)
          end
          return { 'Hello' }
        end

        r:mount(h(TestComponent))
        assert.deep_equal(order, {})

        vim.api.nvim_buf_delete(bufnr, { force = true })

        assert.deep_equal(order, { 'unmount', 'callback' })
      end)

      it('unmounts on demand and can be remounted on the same buffer', function()
        vim.cmd.new()
        local bufnr = vim.api.nvim_get_current_buf()
        local r = Morph.new(bufnr)
        local unmount_calls = 0

        --- @param ctx morph.Ctx<{}, {}>
        local function TestComponent(ctx)
          if ctx.phase == 'unmount' then unmount_calls = unmount_calls + 1 end
          return { 'Hello' }
        end

        r:mount(h(TestComponent))
        assert.equal(get_text(), 'Hello')

        r:unmount()
        assert.equal(unmount_calls, 1)

        r:mount(h(TestComponent))
        assert.equal(get_text(), 'Hello')
      end)

      it('unmount is idempotent', function()
        vim.cmd.new()
        local bufnr = vim.api.nvim_get_current_buf()
        local r = Morph.new(bufnr)
        local unmount_calls = 0

        --- @param ctx morph.Ctx<{}, {}>
        local function TestComponent(ctx)
          if ctx.phase == 'unmount' then unmount_calls = unmount_calls + 1 end
          return { 'Hello' }
        end

        r:mount(h(TestComponent))
        r:unmount()
        r:unmount()
        r:unmount()

        assert.equal(unmount_calls, 1)
      end)

      it('executes do_after_render callbacks registered during an explicit unmount', function()
        vim.cmd.new()
        local bufnr = vim.api.nvim_get_current_buf()
        local r = Morph.new(bufnr)
        local order = {}

        --- @param ctx morph.Ctx<{}, {}>
        local function TestComponent(ctx)
          if ctx.phase == 'unmount' then
            table.insert(order, 'unmount')
            ctx:do_after_render(function() table.insert(order, 'callback') end)
          end
          return { 'Hello' }
        end

        r:mount(h(TestComponent))
        r:unmount()

        assert.deep_equal(order, { 'unmount', 'callback' })
      end)

      it('restores pre-morph keymaps on unmount', function()
        vim.cmd.new()
        local bufnr = vim.api.nvim_get_current_buf()

        local original_callback = function() return 'original' end
        vim.keymap.set('n', '<Leader>x', original_callback, { buffer = bufnr })
        assert.ok(vim.fn.maparg('<Leader>x', 'n', false, true).callback)

        local r = Morph.new(bufnr)

        local function TestComponent(_ctx)
          return {
            h('text', {
              nmap = { ['<Leader>x'] = function() return 'morph' end },
            }, 'Hello'),
          }
        end

        r:mount(h(TestComponent))
        assert.equal(vim.fn.maparg('<Leader>x', 'n', false, true).callback(), 'morph')

        r:unmount()
        assert.equal(vim.fn.maparg('<Leader>x', 'n', false, true).callback(), 'original')
      end)

      it('unmounts deeply nested components on state change', function()
        with_buf({}, function()
          local r = Morph.new(0)
          local unmount_calls = {}
          local leaked_contexts = {}

          --- @param ctx morph.Ctx<{ name: string }, {}>
          local function Level3Component(ctx)
            if ctx.phase == 'unmount' then
              table.insert(unmount_calls, 'level3-' .. ctx.props.name)
            end
            return { h('text', { id = 'level3-' .. ctx.props.name }, 'Level3: ' .. ctx.props.name) }
          end

          --- @param ctx morph.Ctx<{ name: string }, {}>
          local function Level2Component(ctx)
            if ctx.phase == 'unmount' then
              table.insert(unmount_calls, 'level2-' .. ctx.props.name)
            end
            return {
              h('text', {}, {
                'Level2: ' .. ctx.props.name,
                '\n',
                {
                  h('text', {}, 'Container: '),
                  {
                    h(Level3Component, { name = ctx.props.name .. '-child1' }),
                    '\n',
                    h(Level3Component, { name = ctx.props.name .. '-child2' }),
                  },
                },
              }),
            }
          end

          --- @param ctx morph.Ctx<{ name: string }, {}>
          local function Level1Component(ctx)
            if ctx.phase == 'unmount' then
              table.insert(unmount_calls, 'level1-' .. ctx.props.name)
            end
            return {
              h('text', {}, 'Level1: ' .. ctx.props.name),
              '\n',
              { h(Level2Component, { name = ctx.props.name .. '-sub' }) },
            }
          end

          --- @param ctx morph.Ctx<{}, { show_nested: boolean }>
          local function App(ctx)
            if ctx.phase == 'mount' then
              ctx.state = { show_nested = true }
              leaked_contexts.app = ctx
            elseif ctx.phase == 'unmount' then
              table.insert(unmount_calls, 'app')
            end
            return {
              'App Root',
              '\n',
              ctx.state.show_nested and {
                h(Level1Component, { name = 'main' }),
                '\n',
                h(Level1Component, { name = 'secondary' }),
              } or 'No nested components',
            }
          end

          r:mount(h(App))

          assert.deep_equal(get_lines(), {
            'App Root',
            'Level1: main',
            'Level2: main-sub',
            'Container: Level3: main-sub-child1',
            'Level3: main-sub-child2',
            'Level1: secondary',
            'Level2: secondary-sub',
            'Container: Level3: secondary-sub-child1',
            'Level3: secondary-sub-child2',
          })

          leaked_contexts.app:update { show_nested = false }

          assert.equal(vim.tbl_contains(unmount_calls, 'level3-main-sub-child1'), true)
          assert.equal(vim.tbl_contains(unmount_calls, 'level3-main-sub-child2'), true)
          assert.equal(vim.tbl_contains(unmount_calls, 'level2-main-sub'), true)
          assert.equal(vim.tbl_contains(unmount_calls, 'level1-main'), true)
          assert.equal(vim.tbl_contains(unmount_calls, 'level3-secondary-sub-child1'), true)
          assert.equal(vim.tbl_contains(unmount_calls, 'level3-secondary-sub-child2'), true)
          assert.equal(vim.tbl_contains(unmount_calls, 'level2-secondary-sub'), true)
          assert.equal(vim.tbl_contains(unmount_calls, 'level1-secondary'), true)

          assert.deep_equal(get_text(), 'App Root\nNo nested components')

          unmount_calls = {}
          leaked_contexts.app:update { show_nested = true }
          assert.deep_equal(unmount_calls, {})
        end)
      end)

      it('unmounts components positioned after a nil hole in the children array', function()
        -- morph.Tree allows nil nodes; mount/render iterate arrays with
        -- table.maxn (skipping holes), but unmount_tree uses ipairs, which
        -- stops at the first nil. Components after a hole never receive
        -- their unmount lifecycle.
        with_buf({}, function()
          local r = Morph.new(0)
          local unmount_calls = {}
          --- @type morph.Ctx<{}, { show: boolean }>
          local app_ctx = nil

          --- @param ctx morph.Ctx<{ name: string }, {}>
          local function Leaf(ctx)
            if ctx.phase == 'unmount' then table.insert(unmount_calls, ctx.props.name) end
            return ctx.props.name
          end

          --- @param ctx morph.Ctx<{}, { show: boolean }>
          local function App(ctx)
            if ctx.phase == 'mount' then
              ctx.state = { show = true }
              app_ctx = ctx
            end
            if ctx.state.show then
              return { h(Leaf, { name = 'A' }), nil, h(Leaf, { name = 'B' }) }
            end
            return 'gone'
          end

          r:mount(h(App))
          assert.deep_equal(get_lines(), { 'AB' })

          app_ctx:update { show = false }

          assert.deep_equal(get_lines(), { 'gone' })
          assert.deep_equal(unmount_calls, { 'A', 'B' })
        end)
      end)
    end)

    describe('lifecycle transitions', function()
      it('never has illegal transitions (mount->update->unmount only)', function()
        with_buf({}, function()
          local lifecycle_history = {} --- @type table<string, string[]>
          local illegal_transitions = {}

          local legal_transitions = {
            mount = { update = true, unmount = true },
            update = { update = true, unmount = true },
          }

          --- @param ctx morph.Ctx<{ id: string }, {}>
          local TrackedComponent = function(ctx)
            local id = ctx.props.id
            lifecycle_history[id] = lifecycle_history[id] or {}
            local history = lifecycle_history[id]

            if #history > 0 then
              local prev = history[#history]
              local curr = ctx.phase
              if not (legal_transitions[prev] and legal_transitions[prev][curr]) then
                table.insert(illegal_transitions, string.format('%s: %s -> %s', id, prev, curr))
              end
            end

            table.insert(history, ctx.phase)
            return { id }
          end

          --- @type morph.Ctx<{}, { items: string[] }>
          local leaked_ctx
          --- @param ctx morph.Ctx<{}, { items: string[] }>
          local function App(ctx)
            if ctx.phase == 'mount' then
              ctx.state = { items = { 'a', 'b' } }
              leaked_ctx = ctx
            end
            return vim.tbl_map(
              function(item) return h(TrackedComponent, { id = item, key = item }) end,
              ctx.state.items
            )
          end

          local r = Morph.new(0)
          r:mount(h(App))

          assert.deep_equal(get_text(), 'ab')
          assert.deep_equal(illegal_transitions, {})

          leaked_ctx:update { items = { 'a' } }

          assert.deep_equal(get_text(), 'a')
          assert.deep_equal(illegal_transitions, {})

          local a_has_unmount = vim.tbl_contains(lifecycle_history['a'] or {}, 'unmount')
          assert.equal(a_has_unmount, false)

          local b_unmounts = vim.tbl_filter(
            function(phase) return phase == 'unmount' end,
            lifecycle_history['b'] or {}
          )
          assert.deep_equal(#b_unmounts, 1)
        end)
      end)
    end)
  end)

  ------------------------------------------------------------------------------
  -- IMG COMPONENT
  ------------------------------------------------------------------------------

  describe('Img component', function()
    local img = require 'morph.vendor.img'

    --- The smallest PNG img.nvim accepts: the signature, then an IHDR chunk for
    --- a 1x1 image.
    local PNG = '\137PNG\r\n\26\n\0\0\0\13IHDR\0\0\0\1\0\0\0\1'

    --- The same header for an image of `width` by `height` pixels.
    --- @param width integer
    --- @param height integer
    --- @return string
    local function png_sized(width, height)
      --- @param n integer
      local function be32(n)
        return string.char(
          bit.rshift(n, 24) % 256,
          bit.rshift(n, 16) % 256,
          bit.rshift(n, 8) % 256,
          n % 256
        )
      end
      return '\137PNG\r\n\26\n\0\0\0\13IHDR' .. be32(width) .. be32(height)
    end

    --- Terminal cells of `cell[1]` by `cell[2]` pixels for the duration of `f`,
    --- measured at each call, so `f` can change them.
    --- @param cell integer[]
    --- @param f fun()
    local function with_cells(cell, f)
      local measure = img.cell_size
      img.cell_size = function() return assert(cell[1]), assert(cell[2]) end
      local ok, err = pcall(f)
      img.cell_size = measure
      if not ok then error(err, 0) end
    end

    --- Headless Neovim has no terminal to answer img.nvim's graphics probe, so
    --- the answer is stubbed for the duration of `f`.
    --- @param available boolean
    --- @param f fun()
    --- @param opts? { placeholders?: boolean }
    local function with_terminal(available, f, opts)
      opts = opts or {}
      local probe_available = img.available
      local probe_placeholders = img.placeholders
      img.available = function() return available end
      img.placeholders = function() return opts.placeholders == true end
      local ok, err = pcall(with_buf, {}, f)
      img.available = probe_available
      img.placeholders = probe_placeholders
      if not ok then error(err, 0) end
    end

    --- Before 0.12, img.nvim paints by writing to stdout as a tty, and under the
    --- test runner stdout is a pipe, so specs that paint run only on 0.12+.
    local it_paints = vim.fn.has 'nvim-0.12' == 1 and it or Test.pending

    it_paints('reserves a block of spaces between the surrounding lines', function()
      with_terminal(true, function()
        local r = Morph.new(0)
        r:mount { 'header\n', h(Morph.Img, { png = PNG, width = 3, height = 2 }), '\nfooter' }
        assert.deep_equal(get_lines(), { 'header', '   ', '   ', 'footer' })
        r:unmount()
      end)
    end)

    it_paints('reserves a block for raw pixels', function()
      with_terminal(true, function()
        local r = Morph.new(0)
        local rgba = { bytes = string.rep('\255', 2 * 2 * 4), width = 2, height = 2 }
        r:mount(h(Morph.Img, { rgba = rgba, width = 3, height = 1 }))
        assert.deep_equal(get_lines(), { '   ' })
        r:unmount()
      end)
    end)

    it_paints('reserves the cells the image fills at its own size', function()
      with_terminal(true, function()
        with_cells({ 10, 20 }, function()
          local r = Morph.new(0)
          r:mount(h(Morph.Img, { png = png_sized(25, 30) }))
          assert.deep_equal(get_lines(), { '   ', '   ' })
          r:unmount()
        end)
      end)
    end)

    it_paints('re-measures its own size when the terminal resizes', function()
      with_terminal(true, function()
        local cell = { 10, 20 }
        with_cells(cell, function()
          local r = Morph.new(0)
          r:mount(h(Morph.Img, { png = png_sized(25, 30) }))
          cell[1], cell[2] = 5, 10
          vim.api.nvim_exec_autocmds('VimResized', {})
          vim.wait(200, function() return #get_lines() == 3 end)
          assert.deep_equal(get_lines(), { '     ', '     ', '     ' })
          r:unmount()
        end)
      end)
    end)

    it_paints('resizes the reserved block', function()
      with_terminal(true, function()
        --- @type morph.Ctx<{}, { w: integer }>
        local app_ctx
        --- @param ctx morph.Ctx<{}, { w: integer }>
        local function App(ctx)
          if ctx.phase == 'mount' then ctx.state = { w = 4 } end
          app_ctx = ctx
          return h(Morph.Img, { png = PNG, width = ctx.state.w, height = 2 })
        end

        local r = Morph.new(0)
        r:mount(h(App))
        app_ctx:update { w = 6 }
        assert.deep_equal(get_lines(), { '      ', '      ' })
        r:unmount()
      end)
    end)

    it_paints('takes up no text when it reserves no cells', function()
      with_terminal(true, function()
        local r = Morph.new(0)
        r:mount { 'ab', h(Morph.Img, { png = PNG, width = 3, height = 2, reserve = false }), 'cd' }
        assert.deep_equal(get_lines(), { 'abcd' })
        r:unmount()
      end)
    end)

    it('anchors each image where it renders, so two can share a row', function()
      with_terminal(true, function()
        local anchors = {} --- @type integer[][]
        local created = 0
        local buffer = img.buffer
        img.buffer = function(opts)
          created = created + 1
          local i = created
          return {
            update = function(_, o)
              if not o.extmark then return end
              anchors[i] =
                vim.api.nvim_buf_get_extmark_by_id(opts.bufnr, o.extmark.ns, o.extmark.id, {})
            end,
            delete = function() end,
          }
        end
        local ok, err = pcall(function()
          local r = Morph.new(0)
          r:mount {
            'ab',
            h(Morph.Img, { png = PNG, width = 3, height = 2, reserve = false }),
            '    ',
            h(Morph.Img, { png = PNG, width = 3, height = 2, reserve = false }),
            '\n',
          }
          r:unmount()
        end)
        img.buffer = buffer
        if not ok then error(err, 0) end
        assert.deep_equal(anchors, { { 0, 2 }, { 0, 6 } })
      end)
    end)

    it('rejects more than one source', function()
      with_terminal(true, function()
        local r = Morph.new(0)
        assert.raises(
          function() r:mount(h(Morph.Img, { png = PNG, src = 'x.png', width = 4, height = 2 })) end,
          'Morph.Img: pass only one of png, rgba and src'
        )
      end)
    end)

    it('renders the default alt text when the terminal is unsupported', function()
      with_terminal(false, function()
        local r = Morph.new(0)
        r:mount(h(Morph.Img, { png = PNG, width = 4, height = 2 }))
        assert.deep_equal(get_lines(), { 'Could not display image' })
        r:unmount()
      end)
    end)

    it('honours the alt prop when the terminal is unsupported', function()
      with_terminal(false, function()
        local r = Morph.new(0)
        r:mount(h(Morph.Img, { png = PNG, width = 4, height = 2, alt = 'no pic' }))
        assert.deep_equal(get_lines(), { 'no pic' })
        r:unmount()
      end)
    end)

    it_paints('replaces the placeholder with the error when the source cannot be read', function()
      local path = vim.fn.tempname() .. '.png'
      local f = assert(io.open(path, 'wb'))
      f:write(PNG)
      f:close()
      with_terminal(true, function()
        --- @type morph.Ctx<{}, { src: string }>
        local app_ctx
        --- @param ctx morph.Ctx<{}, { src: string }>
        local function App(ctx)
          if ctx.phase == 'mount' then ctx.state = { src = path } end
          app_ctx = ctx
          return h(Morph.Img, { src = ctx.state.src, width = 4, height = 2 })
        end

        local r = Morph.new(0)
        r:mount(h(App))
        assert.deep_equal(get_lines(), { '    ', '    ' })

        app_ctx:update { src = path .. '.missing' }
        assert.contains(get_lines()[1], 'cannot read')
        r:unmount()
      end)
      vim.fn.delete(path)
    end)

    it_paints('uploads a file again only after it is rewritten', function()
      local path = vim.fn.tempname() .. '.png'
      --- @param bytes string
      local function write(bytes)
        local f = assert(io.open(path, 'wb'))
        f:write(bytes)
        f:close()
      end
      write(PNG)
      local uploads, send = 0, vim.api.nvim_ui_send
      vim.api.nvim_ui_send = function(s)
        for _ in s:gmatch '\027_G[^;\027]*a=t[,;\027]' do
          uploads = uploads + 1
        end
      end
      local ok, err = pcall(with_terminal, true, function()
        --- @type morph.Ctx<{}, {}>
        local app_ctx
        --- @param ctx morph.Ctx<{}, {}>
        local function App(ctx)
          app_ctx = ctx
          return h(Morph.Img, { src = path, width = 4, height = 2 })
        end

        local r = Morph.new(0)
        r:mount(h(App))
        app_ctx:refresh()
        assert.equal(uploads, 1)

        write(PNG .. 'rewritten')
        app_ctx:refresh()
        assert.equal(uploads, 2)
        r:unmount()
      end)
      vim.api.nvim_ui_send = send
      vim.fn.delete(path)
      if not ok then error(err, 0) end
    end)

    it('prefers the alt prop over the error when the source cannot be read', function()
      with_terminal(true, function()
        local r = Morph.new(0)
        local missing = vim.fn.tempname() .. '.png'
        r:mount(h(Morph.Img, { src = missing, width = 4, height = 2, alt = 'no pic' }))
        assert.deep_equal(get_lines(), { 'no pic' })
        r:unmount()
      end)
    end)

    it_paints(
      'renders alt text while the source is absent, and the block when it returns',
      function()
        with_terminal(true, function()
          --- @type morph.Ctx<{}, { png: string? }>
          local app_ctx
          --- @param ctx morph.Ctx<{}, { png: string? }>
          local function App(ctx)
            if ctx.phase == 'mount' then ctx.state = { png = PNG } end
            app_ctx = ctx
            return h(Morph.Img, { png = ctx.state.png, width = 4, height = 2 })
          end

          local r = Morph.new(0)
          r:mount(h(App))

          app_ctx:update { png = nil }
          assert.deep_equal(get_lines(), { 'Could not display image' })

          app_ctx:update { png = PNG }
          assert.deep_equal(get_lines(), { '    ', '    ' })
          r:unmount()
        end)
      end
    )

    local FAKE_FG = 42
    local FAKE_NEXT_FG = FAKE_FG + 1

    --- @param cols integer
    --- @param rows integer
    --- @return string[]
    local function fake_placeholder_lines(cols, rows)
      local lines = {}
      for row = 1, rows do
        lines[row] = tostring(row - 1):rep(cols)
      end
      return lines
    end

    --- @param f fun(fake: { created: integer, deleted: integer, opts?: img.VirtualOpts, updates: table[] })
    local function with_virtual(f)
      local fake = { created = 0, deleted = 0, updates = {} }
      local termguicolors, virtual = vim.o.termguicolors, img.virtual
      vim.o.termguicolors = true
      img.virtual = function(o)
        fake.created = fake.created + 1
        fake.opts = o
        local cols, rows = o.cols, o.rows
        return {
          fg = FAKE_FG,
          update = function(self, u)
            fake.updates[#fake.updates + 1] = u
            if u.src and u.src.bytes ~= o.src.bytes then self.fg = FAKE_NEXT_FG end
            cols, rows = u.cols or cols, u.rows or rows
          end,
          lines = function() return fake_placeholder_lines(cols, rows) end,
          delete = function() fake.deleted = fake.deleted + 1 end,
        }
      end
      local ok, err = pcall(with_terminal, true, function() f(fake) end, { placeholders = true })
      img.virtual = virtual
      vim.o.termguicolors = termguicolors
      if not ok then error(err, 0) end
    end

    --- @return { row: integer, col: integer, text: string, hl: string }[]
    local function overlays()
      local found = {}
      for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, -1, 0, -1, { details = true })) do
        local details = mark[4]
        if details.virt_text and details.virt_text_pos == 'overlay' then
          local chunk = details.virt_text[1]
          found[#found + 1] = { row = mark[2], col = mark[3], text = chunk[1], hl = chunk[2] }
        end
      end
      return found
    end

    it('prefers a virtual image when the terminal shows placeholders', function()
      local buffer = img.buffer
      img.buffer = function() error 'expected a virtual image' end
      local ok, err = pcall(with_virtual, function(fake)
        local r = Morph.new(0)
        r:mount(h(Morph.Img, { png = PNG, width = 2, height = 2 }))
        assert.deep_equal(get_lines(), { '  ', '  ' })
        r:unmount()
        assert.deep_equal(
          { fake.created, fake.deleted, fake.opts.cols, fake.opts.rows },
          { 1, 1, 2, 2 }
        )
      end)
      img.buffer = buffer
      if not ok then error(err, 0) end
    end)

    it("overlays the image's placeholder lines on its cells, in its color", function()
      with_virtual(function()
        local r = Morph.new(0)
        r:mount(h(Morph.Img, { png = PNG, width = 2, height = 2 }))
        local found = overlays()
        local hl = found[1].hl
        assert.deep_equal(found, {
          { row = 0, col = 0, text = '00', hl = hl },
          { row = 1, col = 0, text = '11', hl = hl },
        })
        assert.equal(vim.api.nvim_get_hl(0, { name = hl }).fg, FAKE_FG)
        r:unmount()
      end)
    end)

    it('keeps the placeholder color through a colorscheme change', function()
      with_virtual(function()
        local r = Morph.new(0)
        r:mount(h(Morph.Img, { png = PNG, width = 2, height = 2 }))
        local hl = overlays()[1].hl
        vim.cmd.colorscheme 'default'
        vim.wait(100, function() return vim.api.nvim_get_hl(0, { name = hl }).fg == FAKE_FG end)
        assert.equal(vim.api.nvim_get_hl(0, { name = hl }).fg, FAKE_FG)
        r:unmount()
      end)
    end)

    it('lays virtual placeholders over cells the app lays out when it reserves none', function()
      with_virtual(function()
        local r = Morph.new(0)
        r:mount {
          'ab',
          h(Morph.Img, { png = PNG, width = 2, height = 2, reserve = false }),
          'cd\nx',
        }
        assert.deep_equal(get_lines(), { 'abcd', 'x' })
        local found = overlays()
        local hl = found[1].hl
        assert.deep_equal(found, {
          { row = 0, col = 2, text = '00', hl = hl },
          { row = 1, col = 1, text = ' 11', hl = hl },
        })
        r:unmount()
      end)
    end)

    it('falls back to a buffer image without true color', function()
      local buffer = img.buffer
      local buffer_calls = 0
      img.buffer = function()
        buffer_calls = buffer_calls + 1
        return { update = function() end, delete = function() end }
      end
      local ok, err = pcall(with_virtual, function(fake)
        vim.o.termguicolors = false
        local r = Morph.new(0)
        r:mount(h(Morph.Img, { png = PNG, width = 2, height = 2 }))
        assert.deep_equal(get_lines(), { '  ', '  ' })
        r:unmount()
        assert.deep_equal({ fake.created, buffer_calls }, { 0, 1 })
      end)
      img.buffer = buffer
      if not ok then error(err, 0) end
    end)

    it('hands a new source to the same virtual image', function()
      with_virtual(function(fake)
        --- @type morph.Ctx<{}, { png: string }>
        local app_ctx
        --- @param ctx morph.Ctx<{}, { png: string }>
        local function App(ctx)
          if ctx.phase == 'mount' then ctx.state = { png = PNG } end
          app_ctx = ctx
          return h(Morph.Img, { png = ctx.state.png, width = 2, height = 2 })
        end

        local r = Morph.new(0)
        r:mount(h(App))
        local next_png = PNG .. 'chain'
        app_ctx:update { png = next_png }
        assert.equal(fake.created, 1)
        assert.equal(fake.updates[#fake.updates].src.bytes, next_png)
        local hl = overlays()[1].hl
        assert.equal(vim.api.nvim_get_hl(0, { name = hl }).fg, FAKE_NEXT_FG)
        r:unmount()
      end)
    end)

    it('removes virtual placeholder marks and highlight when unmounted', function()
      with_virtual(function()
        local r = Morph.new(0)
        r:mount(h(Morph.Img, { png = PNG, width = 2, height = 2 }))
        local hl = overlays()[1].hl
        r:unmount()
        assert.deep_equal(overlays(), {})
        assert.deep_equal(vim.api.nvim_get_hl(0, { name = hl }), vim.empty_dict())
      end)
    end)
  end)

  ------------------------------------------------------------------------------
  -- RENDERS THAT RUN THE EVENT LOOP
  ------------------------------------------------------------------------------

  describe('a render that runs the event loop', function()
    it('finishes before the render a component triggers in the meantime', function()
      with_buf({}, function()
        local mounts, live = 0, 0
        --- @type morph.Ctx<{}, { show: boolean }>
        local app_ctx
        --- @param ctx morph.Ctx<{}, {}>
        local function Child(ctx)
          if ctx.phase == 'mount' then
            mounts, live = mounts + 1, live + 1
            -- An example of this is img.available(), which waits for the
            -- terminal's reply with vim.wait.
            if mounts == 1 then
              vim.schedule(function() app_ctx:refresh() end)
              vim.wait(20)
            end
          end
          if ctx.phase == 'unmount' then live = live - 1 end
          return 'child'
        end
        --- @param ctx morph.Ctx<{}, { show: boolean }>
        local function App(ctx)
          app_ctx = ctx
          if ctx.phase == 'mount' then ctx.state = { show = false } end
          return ctx.state.show and h(Child) or 'none'
        end

        local r = Morph.new()
        r:mount(h(App))
        app_ctx:update { show = true }
        vim.wait(50)

        assert.equal(get_text(), 'child')
        assert.equal(live, 1, 'every mounted child is in the tree')
        r:unmount()
        assert.equal(live, 0)
      end)
    end)

    it('renders again after a render throws', function()
      with_buf({}, function()
        --- @type morph.Ctx<{}, { text: string }>
        local app_ctx
        --- @param ctx morph.Ctx<{}, { text: string }>
        local function App(ctx)
          app_ctx = ctx
          if ctx.phase == 'mount' then ctx.state = { text = 'one' } end
          if ctx.state.text == 'boom' then error 'boom' end
          return ctx.state.text
        end

        local r = Morph.new()
        r:mount(h(App))
        assert.ok(not pcall(app_ctx.update, app_ctx, { text = 'boom' }))
        app_ctx:update { text = 'two' }
        assert.equal(get_text(), 'two')
        r:unmount()
      end)
    end)
  end)

  ------------------------------------------------------------------------------
  -- DEBOUNCED RENDERING
  ------------------------------------------------------------------------------

  describe('debounced rendering', function()
    it('fires at most once per debounce_ms under streaming updates', function()
      with_buf({}, function()
        local render_count = 0
        --- @type morph.Ctx<{}, { count: integer }>
        local ctx_ref
        --- @param ctx morph.Ctx<{}, { count: integer }>
        local function Counter(ctx)
          if ctx.phase == 'mount' then ctx.state = { count = 0 } end
          ctx_ref = ctx
          render_count = render_count + 1
          return { 'Count: ' .. ctx.state.count }
        end
        local r = Morph.new()
        r:mount(h(Counter), { debounce_ms = 100 })

        assert.deep_equal(render_count, 1)
        assert.deep_equal(get_text(), 'Count: 0')

        -- Simulate a stream of updates
        ctx_ref:update { count = 1 }
        ctx_ref:update { count = 2 }
        ctx_ref:update { count = 3 }

        -- State is updated immediately, but no rerender yet
        assert.deep_equal(ctx_ref.state.count, 3)
        assert.deep_equal(render_count, 1)
        assert.deep_equal(get_text(), 'Count: 0')

        -- Wait for the debounced render to fire AND update the buffer
        local ok = vim.wait(500, function() return get_text():find 'Count: 3' ~= nil end, 10)
        assert.equal(ok, true, 'debounce should render latest state, got: ' .. get_text())
        assert.deep_equal(get_text(), 'Count: 3')
        vim.wait(150)
        assert.deep_equal(render_count, 2, 'three updates in one window make one render')
      end)
    end)

    it('debounces refresh() calls with same timer', function()
      with_buf({}, function()
        local render_count = 0
        --- @type morph.Ctx<{}, { count: integer }>
        local ctx_ref
        --- @param ctx morph.Ctx<{}, { count: integer }>
        local function Counter(ctx)
          if ctx.phase == 'mount' then ctx.state = { count = 0 } end
          ctx_ref = ctx
          render_count = render_count + 1
          return { 'Count: ' .. ctx.state.count }
        end

        local r = Morph.new()
        r:mount(h(Counter), { debounce_ms = 30 })

        assert.deep_equal(render_count, 1)

        ctx_ref:refresh()
        ctx_ref:refresh()

        local ok = vim.wait(200, function() return render_count >= 2 end, 5)
        assert.equal(ok, true, 'debounce should fire trailing render after refresh')
        assert.deep_equal(render_count, 2)
      end)
    end)

    it('waits a full window for an update that arrives after an idle stretch', function()
      -- Time spent idle past the window does not count toward the next one,
      -- so the first update after it still renders one window later, not at
      -- once.
      with_buf({}, function()
        local render_count = 0
        --- @type morph.Ctx<{}, {}>
        local ctx_ref
        --- @param ctx morph.Ctx<{}, {}>
        local function Counter(ctx)
          if ctx.phase == 'mount' then ctx.state = {} end
          ctx_ref = ctx
          render_count = render_count + 1
          return { 'Count: ' .. render_count }
        end

        Morph.new():mount(h(Counter), { debounce_ms = 100 })
        vim.wait(150)

        ctx_ref:refresh()
        vim.wait(20)
        assert.deep_equal(render_count, 1, 'the render must not fire before its window')

        local ok = vim.wait(500, function() return render_count >= 2 end, 5)
        assert.equal(ok, true, 'the trailing render never fired')
      end)
    end)

    it('updates synchronously when debounce_ms is 0 (default)', function()
      with_buf({}, function()
        local render_count = 0
        --- @type morph.Ctx<{}, { count: integer }>
        local ctx_ref
        --- @param ctx morph.Ctx<{}, { count: integer }>
        local function Counter(ctx)
          if ctx.phase == 'mount' then ctx.state = { count = 0 } end
          ctx_ref = ctx
          render_count = render_count + 1
          return { 'Count: ' .. ctx.state.count }
        end

        local r = Morph.new()
        r:mount(h(Counter)) -- no opts

        assert.deep_equal(render_count, 1)
        ctx_ref:update { count = 1 }
        assert.deep_equal(render_count, 2) -- immediate
        ctx_ref:refresh()
        assert.deep_equal(render_count, 3) -- immediate
      end)
    end)

    it('does not error when buffer is deleted during debounce window', function()
      -- with_buf helper deletes the buffer on exit; pending timer should be
      -- cleaned up by the BufDelete autocmd without errors
      vim.v.errmsg = ''
      local phases = {} --- @type string[]
      with_buf({}, function()
        --- @type morph.Ctx<{}, { count: integer }>
        local ctx_ref
        --- @param ctx morph.Ctx<{}, { count: integer }>
        local function Counter(ctx)
          if ctx.phase == 'mount' then ctx.state = { count = 0 } end
          ctx_ref = ctx
          table.insert(phases, ctx.phase)
          return { 'Count: ' .. ctx.state.count }
        end

        local r = Morph.new()
        r:mount(h(Counter), { debounce_ms = 100 })
        ctx_ref:update { count = 1 } -- starts debounce timer
      end)
      vim.wait(200)
      assert.equal(vim.v.errmsg, '')
      assert.deep_equal(phases, { 'mount', 'unmount' })
    end)

    it('renders with latest state after coalescing', function()
      with_buf({}, function()
        --- @type morph.Ctx<{}, { count: integer }>
        local ctx_ref
        --- @param ctx morph.Ctx<{}, { count: integer }>
        local function Counter(ctx)
          if ctx.phase == 'mount' then ctx.state = { count = 0 } end
          ctx_ref = ctx
          return { 'Count: ' .. ctx.state.count }
        end

        local r = Morph.new()
        r:mount(h(Counter), { debounce_ms = 30 })

        ctx_ref:update { count = 5 }
        ctx_ref:update { count = 42 }

        local ok = vim.wait(200, function()
          local text = get_text()
          return text:find 'Count: 42'
        end, 5)
        assert.equal(ok, true, 'debounced render should use latest state')
        assert.deep_equal(get_text(), 'Count: 42')
      end)
    end)
  end)

  ------------------------------------------------------------------------------
  -- COMPONENT CHILDREN
  ------------------------------------------------------------------------------

  describe('component children', function()
    it('passes children via ctx.children', function()
      with_buf({}, function()
        --- @param ctx morph.Ctx<{}, {}>
        local function Wrapper(ctx) return { '[', ctx.children, ']' } end

        local r = Morph.new(0)
        r:mount(h(Wrapper, {}, { 'child content' }))
        assert.deep_equal(get_text(), '[child content]')
      end)
    end)

    it('handles component returning empty table', function()
      with_buf({}, function()
        --- @param _ctx morph.Ctx<{}, {}>
        local function EmptyComponent(_ctx) return {} end

        local r = Morph.new(0)
        r:mount { 'before', h(EmptyComponent), 'after' }
        assert.deep_equal(get_text(), 'beforeafter')
      end)
    end)

    it('handles component returning nil', function()
      with_buf({}, function()
        --- @param _ctx morph.Ctx<{}, {}>
        local function NilComponent(_ctx) return nil end

        local r = Morph.new(0)
        r:mount { 'before', h(NilComponent), 'after' }
        assert.deep_equal(get_text(), 'beforeafter')
      end)
    end)

    it('renders numbers in component children', function()
      --- @param ctx morph.Ctx<{ value: number }, {}>
      local function NumberDisplay(ctx)
        return { h('text', { hl = 'Number' }, { 'The value is: ', ctx.props.value }) }
      end

      with_buf({}, function()
        local r = Morph.new(0)
        r:mount(h(NumberDisplay, { value = 99 }))
        assert.deep_equal(get_lines(), { 'The value is: 99' })
      end)
    end)
  end)

  ------------------------------------------------------------------------------
  -- KEYED RECONCILIATION
  ------------------------------------------------------------------------------

  describe('keyed reconciliation', function()
    it('uses key attribute for component identity', function()
      with_buf({}, function()
        local mount_count = 0
        local unmount_count = 0

        --- @param ctx morph.Ctx<{ id: string }, {}>
        local function KeyedComponent(ctx)
          if ctx.phase == 'mount' then
            mount_count = mount_count + 1
          elseif ctx.phase == 'unmount' then
            unmount_count = unmount_count + 1
          end
          return { ctx.props.id }
        end

        --- @type morph.Ctx<{}, { items: string[] }>
        local leaked_ctx
        --- @param ctx morph.Ctx<{}, { items: string[] }>
        local function App(ctx)
          if ctx.phase == 'mount' then
            ctx.state = { items = { 'a', 'b', 'c' } }
            leaked_ctx = ctx
          end
          return vim.tbl_map(
            function(item) return h(KeyedComponent, { id = item, key = item }) end,
            ctx.state.items
          )
        end

        local r = Morph.new(0)
        r:mount(h(App))

        assert.deep_equal(get_text(), 'abc')
        assert.deep_equal(mount_count, 3)
        assert.deep_equal(unmount_count, 0)

        -- Same items - no mounts/unmounts
        mount_count = 0
        unmount_count = 0
        leaked_ctx:update { items = { 'a', 'b', 'c' } }

        assert.deep_equal(get_text(), 'abc')
        assert.deep_equal(mount_count, 0)
        assert.deep_equal(unmount_count, 0)

        -- Different items - remounting occurs
        mount_count = 0
        unmount_count = 0
        leaked_ctx:update { items = { 'x', 'y' } }

        assert.deep_equal(get_text(), 'xy')
        assert.deep_equal(mount_count, 2)
        assert.deep_equal(unmount_count, 3)
      end)
    end)

    it('optimally reconciles when removing items from end', function()
      with_buf({}, function()
        local events = {} --- @type { id: string, phase: string }[]

        --- @param ctx morph.Ctx<{ id: string }, {}>
        local function TrackedComponent(ctx)
          table.insert(events, { id = ctx.props.id, phase = ctx.phase })
          return { ctx.props.id }
        end

        --- @type morph.Ctx<{}, { items: string[] }>
        local leaked_ctx
        --- @param ctx morph.Ctx<{}, { items: string[] }>
        local function App(ctx)
          if ctx.phase == 'mount' then
            ctx.state = { items = { 'a', 'b', 'c' } }
            leaked_ctx = ctx
          end
          return vim.tbl_map(
            function(item) return h(TrackedComponent, { id = item, key = item }) end,
            ctx.state.items
          )
        end

        local r = Morph.new(0)
        r:mount(h(App))
        assert.deep_equal(get_text(), 'abc')

        -- Clear events from initial mount
        events = {}
        leaked_ctx:update { items = { 'a', 'b' } }

        assert.deep_equal(get_text(), 'ab')

        local mounts = vim.tbl_filter(function(e) return e.phase == 'mount' end, events)
        local unmounts = vim.tbl_filter(function(e) return e.phase == 'unmount' end, events)

        assert.deep_equal(#mounts, 0)
        assert.deep_equal(#unmounts, 1)
        assert.deep_equal(unmounts[1].id, 'c')
      end)
    end)

    it('optimally reconciles when removing items from middle', function()
      with_buf({}, function()
        local events = {} --- @type { id: string, phase: string }[]

        --- @param ctx morph.Ctx<{ id: string }, {}>
        local function TrackedComponent(ctx)
          table.insert(events, { id = ctx.props.id, phase = ctx.phase })
          return { ctx.props.id }
        end

        --- @type morph.Ctx<{}, { items: string[] }>
        local leaked_ctx
        --- @param ctx morph.Ctx<{}, { items: string[] }>
        local function App(ctx)
          if ctx.phase == 'mount' then
            ctx.state = { items = { 'a', 'b', 'c' } }
            leaked_ctx = ctx
          end
          return vim.tbl_map(
            function(item) return h(TrackedComponent, { id = item, key = item }) end,
            ctx.state.items
          )
        end

        local r = Morph.new(0)
        r:mount(h(App))
        assert.deep_equal(get_text(), 'abc')

        -- Clear events from initial mount
        events = {}
        leaked_ctx:update { items = { 'a', 'c' } }

        assert.deep_equal(get_text(), 'ac')

        local mounts = vim.tbl_filter(function(e) return e.phase == 'mount' end, events)
        local unmounts = vim.tbl_filter(function(e) return e.phase == 'unmount' end, events)

        assert.deep_equal(#mounts, 0)
        assert.deep_equal(#unmounts, 1)
        assert.deep_equal(unmounts[1].id, 'b')
      end)
    end)

    it('treats same component with different keys as different components', function()
      with_buf({}, function()
        local mount_ids = {}
        local unmount_ids = {}

        --- @param ctx morph.Ctx<{ id: string }, {}>
        local function Item(ctx)
          if ctx.phase == 'mount' then
            table.insert(mount_ids, ctx.props.id)
          elseif ctx.phase == 'unmount' then
            table.insert(unmount_ids, ctx.props.id)
          end
          return { ctx.props.id }
        end

        --- @type morph.Ctx<{}, { show_first: boolean }>
        local leaked_ctx
        --- @param ctx morph.Ctx<{}, { show_first: boolean }>
        local function App(ctx)
          if ctx.phase == 'mount' then ctx.state = { show_first = true } end
          leaked_ctx = ctx
          return {
            ctx.state.show_first and h(Item, { id = 'first', key = 'first' })
              or h(Item, { id = 'second', key = 'second' }),
          }
        end

        local r = Morph.new(0)
        r:mount(h(App))

        assert.deep_equal(get_text(), 'first')
        assert.deep_equal(mount_ids, { 'first' })

        leaked_ctx:update { show_first = false }

        assert.deep_equal(get_text(), 'second')
        assert.deep_equal(unmount_ids, { 'first' })
        assert.deep_equal(mount_ids, { 'first', 'second' })
      end)
    end)

    it('preserves component context when re-rendering with same key', function()
      with_buf({}, function()
        local lifecycle_events = {} --- @type { id: string, phase: string }[]
        local component_ctxs = {} --- @type table<string, morph.Ctx<{ id: string }, { value: integer }>>

        --- @param ctx morph.Ctx<{ id: string }, { value: integer }>
        local function TrackedComponent(ctx)
          table.insert(lifecycle_events, { id = ctx.props.id, phase = ctx.phase })
          if ctx.phase == 'mount' then
            ctx.state = { value = 0 }
            component_ctxs[ctx.props.id] = ctx
          end
          return { ctx.props.id .. ': ' .. ctx.state.value }
        end

        --- @type morph.Ctx<{}, { counter: integer }>
        local leaked_ctx
        --- @param ctx morph.Ctx<{}, { counter: integer }>
        local function App(ctx)
          if ctx.phase == 'mount' then ctx.state = { counter = 1 } end
          leaked_ctx = ctx
          return {
            h(TrackedComponent, { id = 'comp', key = 'stable-key' }),
          }
        end

        local r = Morph.new(0)
        r:mount(h(App))

        assert.deep_equal(get_text(), 'comp: 0')
        assert.deep_equal(#lifecycle_events, 1)
        local original_ctx = component_ctxs['comp']

        lifecycle_events = {}
        leaked_ctx:update { counter = 2 }

        local mounts = vim.tbl_filter(function(e) return e.phase == 'mount' end, lifecycle_events)
        local unmounts = vim.tbl_filter(
          function(e) return e.phase == 'unmount' end,
          lifecycle_events
        )

        assert.deep_equal(#mounts, 0, 'Should not mount when key is same')
        assert.deep_equal(#unmounts, 0, 'Should not unmount when key is same')
        assert.deep_equal(component_ctxs['comp'], original_ctx, 'Context should be preserved')

        lifecycle_events = {}
        original_ctx:update { value = 42 }

        assert.deep_equal(get_text(), 'comp: 42')

        mounts = vim.tbl_filter(function(e) return e.phase == 'mount' end, lifecycle_events)
        unmounts = vim.tbl_filter(function(e) return e.phase == 'unmount' end, lifecycle_events)

        assert.deep_equal(#mounts, 0, 'Should not mount when key is same')
        assert.deep_equal(#unmounts, 0, 'Should not unmount when key is same')
        assert.deep_equal(component_ctxs['comp'], original_ctx, 'Context should be preserved')
      end)
    end)

    it('produces delete+add (unmount+mount) when component keys differ', function()
      with_buf({}, function()
        local lifecycle_events = {} --- @type { id: string, phase: string }[]

        --- @param ctx morph.Ctx<{ id: string }, {}>
        local function TrackedComponent(ctx)
          table.insert(lifecycle_events, { id = ctx.props.id, phase = ctx.phase })
          return { ctx.props.id }
        end

        --- @type morph.Ctx<{}, { show_variant: string }>
        local leaked_ctx
        --- @param ctx morph.Ctx<{}, { show_variant: string }>
        local function App(ctx)
          if ctx.phase == 'mount' then ctx.state = { show_variant = 'a' } end
          leaked_ctx = ctx
          return {
            h(TrackedComponent, { id = ctx.state.show_variant, key = ctx.state.show_variant }),
          }
        end

        local r = Morph.new(0)
        r:mount(h(App))

        assert.deep_equal(get_text(), 'a')
        assert.deep_equal(#lifecycle_events, 1)
        assert.deep_equal(lifecycle_events[1].id, 'a')
        assert.deep_equal(lifecycle_events[1].phase, 'mount')

        lifecycle_events = {}
        leaked_ctx:update { show_variant = 'b' }

        assert.deep_equal(get_text(), 'b')

        local mounts = vim.tbl_filter(function(e) return e.phase == 'mount' end, lifecycle_events)
        local unmounts = vim.tbl_filter(
          function(e) return e.phase == 'unmount' end,
          lifecycle_events
        )

        assert.deep_equal(
          #mounts,
          1,
          'Should mount new component when key differs (delete+add in levenshtein)'
        )
        assert.deep_equal(
          #unmounts,
          1,
          'Should unmount old component when key differs (delete+add in levenshtein)'
        )
        assert.deep_equal(mounts[1].id, 'b')
        assert.deep_equal(unmounts[1].id, 'a')
      end)
    end)
  end)

  ------------------------------------------------------------------------------
  -- TYPE TRANSITIONS IN RECONCILIATION
  ------------------------------------------------------------------------------

  describe('type transitions in reconciliation', function()
    it('handles transitioning from string to array', function()
      with_buf({}, function()
        local r = Morph.new(0)
        --- @type morph.Ctx<{}, {show_array: boolean}>
        local leaked_ctx

        --- @param ctx morph.Ctx<{}, {show_array: boolean}>
        local function Root(ctx)
          if ctx.phase == 'mount' then
            leaked_ctx = ctx
            ctx.state = { show_array = false }
          end
          if ctx.state.show_array then return { 'item1', ' ', 'item2' } end
          return 'single string'
        end

        r:mount { h(Root) }
        assert.deep_equal(get_text(), 'single string')

        leaked_ctx:update { show_array = true }
        assert.deep_equal(get_text(), 'item1 item2')
      end)
    end)

    it('handles transitioning from array to string', function()
      with_buf({}, function()
        local r = Morph.new(0)
        --- @type morph.Ctx<{}, {show_array: boolean}>
        local leaked_ctx

        --- @param ctx morph.Ctx<{}, {show_array: boolean}>
        local function Root(ctx)
          if ctx.phase == 'mount' then
            leaked_ctx = ctx
            ctx.state = { show_array = true }
          end
          if ctx.state.show_array then return { 'item1', ' ', 'item2' } end
          return 'single string'
        end

        r:mount { h(Root) }
        assert.deep_equal(get_text(), 'item1 item2')

        leaked_ctx:update { show_array = false }
        assert.deep_equal(get_text(), 'single string')
      end)
    end)

    it('unmounts component when transitioning from component to array', function()
      with_buf({}, function()
        local r = Morph.new(0)
        --- @type morph.Ctx<{}, {show_array: boolean}>
        local leaked_ctx
        local child_unmounted = false

        --- @param ctx morph.Ctx<{}, {}>
        local function Child(ctx)
          if ctx.phase == 'unmount' then child_unmounted = true end
          return 'child component'
        end

        --- @param ctx morph.Ctx<{}, {show_array: boolean}>
        local function Root(ctx)
          if ctx.phase == 'mount' then
            leaked_ctx = ctx
            ctx.state = { show_array = false }
          end
          if ctx.state.show_array then return { 'item1', ' ', 'item2' } end
          return h(Child)
        end

        r:mount { h(Root) }
        assert.deep_equal(get_text(), 'child component')
        assert.equal(child_unmounted, false)

        leaked_ctx:update { show_array = true }
        assert.deep_equal(get_text(), 'item1 item2')
        assert.equal(child_unmounted, true)
      end)
    end)

    it('unmounts old tree BEFORE reconciling new array', function()
      with_buf({}, function()
        local r = Morph.new(0)
        --- @type morph.Ctx<{}, {show_array: boolean}>
        local leaked_ctx
        local events = {}

        --- @param ctx morph.Ctx<{}, {}>
        local function Child(ctx)
          if ctx.phase == 'mount' then
            table.insert(events, 'child:mount')
          elseif ctx.phase == 'unmount' then
            table.insert(events, 'child:unmount')
          end
          return 'child'
        end

        --- @param ctx morph.Ctx<{}, {}>
        local function ArrayItem(ctx)
          if ctx.phase == 'mount' then table.insert(events, 'array-item:mount') end
          return 'array item'
        end

        --- @param ctx morph.Ctx<{}, {show_array: boolean}>
        local function Root(ctx)
          if ctx.phase == 'mount' then
            leaked_ctx = ctx
            ctx.state = { show_array = false }
          end
          if ctx.state.show_array then return { h(ArrayItem) } end
          return h(Child)
        end

        r:mount { h(Root) }
        assert.deep_equal(events, { 'child:mount' })

        leaked_ctx:update { show_array = true }
        assert.deep_equal(events, { 'child:mount', 'child:unmount', 'array-item:mount' })
      end)
    end)

    it('handles render when buffer is deleted before scheduled update', function()
      local render_error = nil
      --- @param ctx morph.Ctx<{}, {}>
      local function App(ctx)
        if ctx.phase == 'mount' then ctx.state = {} end
        return 'test'
      end

      vim.cmd.new()
      local bufnr = vim.api.nvim_get_current_buf()
      local r = Morph.new(bufnr)
      r:mount(h(App))

      vim.api.nvim_buf_delete(bufnr, { force = true })

      local schedule_called = false
      vim.schedule(function()
        local ok, err = pcall(function() r:render { 'hello' } end)
        if not ok then render_error = err end
        schedule_called = true
      end)

      vim.wait(100, function() return schedule_called end)

      assert.equal(schedule_called, true, 'the scheduled callback never fired')
      assert.is_nil(render_error, 'render should not error when buffer is deleted')
    end)

    it('handles mount when buffer is deleted before scheduled update', function()
      local schedule_called = false
      local update_error = nil
      --- @type morph.Ctx<{}, {}>
      local leaked_ctx

      --- @param ctx morph.Ctx<{}, {}>
      local function App(ctx)
        if ctx.phase == 'mount' then
          ctx.state = {}
          leaked_ctx = ctx
        end
        if ctx.phase == 'update' then
          vim.schedule(function()
            local ok, err = pcall(ctx.update, ctx, ctx.state)
            if not ok then update_error = err end
            schedule_called = true
          end)
        end
        return 'test'
      end

      vim.cmd.new()
      local bufnr = vim.api.nvim_get_current_buf()
      local r = Morph.new(bufnr)
      r:mount(h(App))

      leaked_ctx:update {}

      vim.api.nvim_buf_delete(bufnr, { force = true })

      vim.wait(100, function() return schedule_called end)

      assert.equal(schedule_called, true, 'the scheduled callback never fired')
      assert.is_nil(update_error, 'mount should not error when buffer is deleted')
    end)
  end)

  ------------------------------------------------------------------------------
  -- MARKUP UTILITIES
  ------------------------------------------------------------------------------

  describe('markup utilities', function()
    it('converts tree to string via markup_to_string', function()
      local result = Morph.markup_to_string {
        tree = {
          'line 1\n',
          h('text', { hl = 'Comment' }, 'styled'),
          '\nline 3',
        },
      }
      assert.deep_equal(result, 'line 1\nstyled\nline 3')
    end)

    it('gives a component no buffer and no document in markup_to_string', function()
      local seen = {} --- @type { bufnr?: integer, document?: morph.Morph }[]
      --- @param ctx morph.Ctx<{}, nil>
      local function Component(ctx)
        table.insert(seen, { bufnr = ctx.bufnr, document = ctx.document })
        return 'text'
      end

      assert.equal(Morph.markup_to_string { tree = h(Component) }, 'text')
      assert.deep_equal(seen, { {}, {} })
    end)

    it('handles arrays with nil holes in markup_to_lines', function()
      local lines = Morph.markup_to_lines {
        tree = {
          'before',
          nil,
          'after',
        },
      }
      assert.deep_equal(lines, { 'beforeafter' })
    end)

    it('handles multiple nil holes in markup_to_lines', function()
      local lines = Morph.markup_to_lines {
        tree = {
          nil,
          'a',
          nil,
          'b',
          nil,
        },
      }
      assert.deep_equal(lines, { 'ab' })
    end)

    it('handles conditional rendering with nil holes', function()
      with_buf({}, function()
        --- @type morph.Ctx<{}, { show_optional: boolean }>
        local leaked_ctx
        --- @param ctx morph.Ctx<{}, { show_optional: boolean }>
        local function App(ctx)
          if ctx.phase == 'mount' then ctx.state = { show_optional = false } end
          leaked_ctx = ctx
          return {
            h('text', {}, 'first'),
            '\n',
            ctx.state.show_optional and h('text', {}, 'optional') or nil,
            '\n',
            h('text', {}, 'last'),
          }
        end

        local r = Morph.new(0)
        r:mount(h(App))
        assert.deep_equal(get_lines(), { 'first', '', 'last' })

        leaked_ctx:update { show_optional = true }
        assert.deep_equal(get_lines(), { 'first', 'optional', 'last' })

        leaked_ctx:update { show_optional = false }
        assert.deep_equal(get_lines(), { 'first', '', 'last' })
      end)
    end)

    it('detects external buffer changes and resyncs', function()
      with_buf({}, function()
        local r = Morph.new(0)
        r:render { 'initial content' }
        assert.deep_equal(get_text(), 'initial content')

        vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'external change' })

        r:render { 'new morph content' }
        assert.deep_equal(get_text(), 'new morph content')
      end)
    end)
  end)

  ------------------------------------------------------------------------------
  -- MODE PRESERVATION
  --
  -- Tests that rendering doesn't disrupt the current Vim mode.
  ------------------------------------------------------------------------------

  describe('mode preservation during rendering', function()
    local function test_mode_preservation(mode_char, enter_mode_fn, exit_mode_fn)
      with_buf({ 'test content' }, function()
        local r = Morph.new(0)
        r:render { h('text', {}, 'initial content') }

        set_cursor { 1, 0 }
        enter_mode_fn()

        local initial_mode = vim.api.nvim_get_mode().mode:sub(1, 1)
        assert.deep_equal(initial_mode, mode_char)

        r:render { h('text', {}, 'updated content') }

        local final_mode = vim.api.nvim_get_mode().mode:sub(1, 1)
        assert.deep_equal(final_mode, mode_char)

        exit_mode_fn()
      end)
    end

    it('preserves normal mode', function()
      test_mode_preservation('n', vim.cmd.stopinsert, function() end)
    end)

    it('preserves visual mode', function()
      test_mode_preservation(
        'v',
        function() vim.cmd.normal { args = { 'v' }, bang = true } end,
        function() vim.cmd.normal { args = { '<Esc>' }, bang = true } end
      )
    end)

    it('preserves visual line mode', function()
      with_buf({ 'line 1', 'line 2' }, function()
        local r = Morph.new(0)
        r:render { h('text', {}, 'line 1\nline 2') }

        set_cursor { 1, 0 }
        vim.cmd.normal { args = { 'V' }, bang = true }
        local initial_mode = vim.api.nvim_get_mode().mode:sub(1, 1)
        assert.deep_equal(initial_mode, 'V')

        r:render { h('text', {}, 'updated line 1\nupdated line 2') }

        local final_mode = vim.api.nvim_get_mode().mode:sub(1, 1)
        assert.deep_equal(final_mode, 'V')

        vim.cmd.normal { args = { '<Esc>' }, bang = true }
      end)
    end)

    it('preserves visual mode in focused split during render in unfocused buffer', function()
      vim.cmd.new()
      local morph_buf = vim.api.nvim_get_current_buf()
      vim.api.nvim_buf_set_lines(morph_buf, 0, -1, false, { '' })
      local r = Morph.new(morph_buf)
      r:render { h('text', {}, 'morph buffer content') }

      vim.cmd.vsplit()
      local focus_buf = vim.api.nvim_get_current_buf()
      local focus_win = vim.api.nvim_get_current_win()
      vim.api.nvim_buf_set_lines(focus_buf, 0, -1, false, { 'line 1', 'line 2', 'line 3' })

      set_cursor { 1, 0 }
      vim.cmd.normal { args = { 'v' }, bang = true }
      local initial_mode = vim.api.nvim_get_mode().mode:sub(1, 1)
      assert.deep_equal(initial_mode, 'v')

      assert.deep_equal(vim.api.nvim_get_current_win(), focus_win)
      assert.deep_equal(vim.api.nvim_get_current_buf(), focus_buf)

      r:render { h('text', {}, 'updated morph content') }

      local final_mode = vim.api.nvim_get_mode().mode:sub(1, 1)
      assert.deep_equal(final_mode, 'v')

      assert.deep_equal(vim.api.nvim_get_current_win(), focus_win)
      assert.deep_equal(vim.api.nvim_get_current_buf(), focus_buf)

      local morph_lines = vim.api.nvim_buf_get_lines(morph_buf, 0, -1, false)
      assert.deep_equal(morph_lines, { 'updated morph content' })

      vim.cmd.normal { args = { '<Esc>' }, bang = true }
      pcall(vim.api.nvim_win_close, focus_win, true)
      pcall(vim.api.nvim_buf_delete, morph_buf, { force = true })
      pcall(vim.api.nvim_buf_delete, focus_buf, { force = true })
    end)
  end)

  ------------------------------------------------------------------------------
  -- POS00 COMPARISONS
  ------------------------------------------------------------------------------

  describe('Pos00 comparisons', function()
    it('compares with __lt correctly', function()
      assert.equal(Pos00.new(0, 0) < Pos00.new(0, 1), true)
      assert.equal(Pos00.new(0, 0) < Pos00.new(1, 0), true)
      assert.equal(Pos00.new(0, 5) < Pos00.new(1, 0), true)
      assert.equal(Pos00.new(1, 0) < Pos00.new(0, 5), false)
      assert.equal(Pos00.new(0, 0) < Pos00.new(0, 0), false)
    end)

    it('compares greater-than correctly (routes through __lt)', function()
      assert.equal(Pos00.new(0, 1) > Pos00.new(0, 0), true)
      assert.equal(Pos00.new(1, 0) > Pos00.new(0, 0), true)
      assert.equal(Pos00.new(1, 0) > Pos00.new(0, 5), true)
      assert.equal(Pos00.new(0, 5) > Pos00.new(1, 0), false)
      assert.equal(Pos00.new(0, 0) > Pos00.new(0, 0), false)
    end)

    it('compares with __eq correctly', function()
      assert.equal(Pos00.new(0, 0) == Pos00.new(0, 0), true)
      assert.equal(Pos00.new(5, 10) == Pos00.new(5, 10), true)
      assert.equal(Pos00.new(0, 0) == Pos00.new(0, 1), false)
      assert.equal(Pos00.new(0, 0) == Pos00.new(1, 0), false)
    end)
  end)

  ------------------------------------------------------------------------------
  -- LEVENSHTEIN
  ------------------------------------------------------------------------------

  describe('levenshtein', function()
    local levenshtein = Morph._levenshtein

    it('handles sparse arrays with gaps correctly', function()
      -- Create sparse arrays with gaps (non-contiguous indices)
      -- The # operator has undefined behavior for sparse arrays,
      -- but table.maxn correctly returns the highest numeric index
      local sparse_from = { [1] = 'a', [3] = 'c' } -- gap at index 2
      local sparse_to = { [1] = 'x', [3] = 'z' } -- same structure, different values

      -- #sparse_from might return 1 (Lua sees no contiguous sequence beyond index 1)
      -- table.maxn(sparse_from) correctly returns 3
      assert.deep_equal(table.maxn(sparse_from), 3, 'test setup: maxn should be 3')

      local changes = levenshtein { from = sparse_from, to = sparse_to }

      -- If levenshtein correctly uses table.maxn, it should see elements at indices 1 and 3
      -- and produce changes for both. With the # bug, it may only see index 1.
      local change_changes = vim.tbl_filter(function(c) return c.kind == 'change' end, changes)

      -- We expect 2 changes: 'a' -> 'x' at index 1, and 'c' -> 'z' at index 3
      assert.deep_equal(
        #change_changes,
        2,
        'should produce changes for both indices 1 and 3, not just index 1'
      )
    end)
  end)

  ------------------------------------------------------------------------------
  -- IS_TEXTLOCK
  ------------------------------------------------------------------------------

  describe('is_textlock', function()
    local is_textlock = Morph._is_textlock

    it('returns false when not in textlock', function()
      with_buf({}, function() assert.equal(is_textlock(), false) end)
    end)

    it('returns true during expression mapping', function()
      local result = nil
      vim.keymap.set('n', '<F12>', function()
        result = is_textlock()
        return ''
      end, { expr = true })

      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes('<F12>', true, false, true), 'x', false)

      vim.keymap.del('n', '<F12>')
      assert.equal(result, true)
    end)

    it('returns true during foldexpr evaluation', function()
      vim.cmd.new()
      local result = nil
      _G._test_foldexpr_textlock = function()
        result = is_textlock()
        return '0'
      end

      vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'line1', 'line2' })
      vim.wo.foldmethod = 'expr'
      vim.wo.foldexpr = 'v:lua._test_foldexpr_textlock()'
      vim.cmd.normal { args = { 'zx' }, bang = true }

      _G._test_foldexpr_textlock = nil
      vim.cmd.bdelete { bang = true }

      assert.equal(result, true)
    end)

    it('returns true during vim.in_fast_event (luv callback)', function()
      local result = nil
      local timer = vim.uv.new_timer()
      timer:start(0, 0, function()
        result = is_textlock()
        timer:close()
      end)

      vim.wait(100, function() return result ~= nil end)

      assert.equal(result, true)
    end)

    it('preserves window after check', function()
      with_buf({}, function()
        local win_before = vim.api.nvim_get_current_win()
        is_textlock()
        local win_after = vim.api.nvim_get_current_win()
        assert.deep_equal(win_after, win_before)
      end)
    end)
  end)

  ----------------------------------------------------------------------------
  -- REGRESSION TEST: Rendering empty tree should not cause blank lines
  --
  -- Bug: When rendering an empty tree ({}) between non-empty renders,
  -- the next render would have old.lines = {} (empty array) instead of
  -- {""}, causing patch_lines to add an extra blank line.
  ----------------------------------------------------------------------------

  it('should not add blank lines when rendering empty tree between content', function()
    with_buf({}, function()
      local r = Morph.new(0)

      -- First render: non-empty content
      r:render { 'First' }
      assert.deep_equal(get_lines(), { 'First' })

      -- Second render: empty tree (may or may not clear buffer)
      r:render {}

      -- Third render: new non-empty content
      -- The key assertion: no blank line should appear after the content
      r:render { 'Second' }
      local lines = get_lines()
      assert.deep_equal(#lines, 1, 'Buffer should have exactly 1 line, no blank lines')
      assert.deep_equal(lines[1], 'Second')
    end)
  end)

  ----------------------------------------------------------------------------
  -- STARTUP PHASE BUFFER HANDLING
  --
  -- Bug: When mounting during Neovim startup (before VimEnter), the buffer
  -- has a filename but isn't loaded yet. nvim_buf_attach fails silently,
  -- breaking on_change handlers.
  ----------------------------------------------------------------------------

  describe('_is_buffer_api_ready', function()
    it('returns true for normal buffers after VimEnter', function()
      with_buf({ 'content' }, function() assert.equal(Morph._is_buffer_api_ready(0), true) end)
    end)

    it('returns true for scratch buffers (no filename)', function()
      local buf = vim.api.nvim_create_buf(false, true)
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'scratch' })
      assert.equal(Morph._is_buffer_api_ready(buf), true)
      vim.api.nvim_buf_delete(buf, { force = true })
    end)
  end)

  it('auto-defers mount when buffer not yet loaded during startup', function()
    local tmpdir = vim.fn.tempname()
    vim.fn.mkdir(tmpdir .. '/morph_test/lua/my', 'p')

    local morph_path = vim.fn.getcwd() .. '/lua/morph.lua'
    vim.fn.system { 'ln', '-sf', morph_path, tmpdir .. '/morph_test/lua/my/morph.lua' }

    local init_content = [=[
vim.o.runtimepath = vim.o.runtimepath .. ',.'
local Morph = require 'my.morph'
local h = Morph.h

local function App(ctx)
  if ctx.phase == 'mount' then ctx.state = { text = 'RENDERED' } end
  return h('text', {}, { ctx.state.text })
end

Morph.new(0):mount(h(App))
vim.defer_fn(function()
  local f = io.open('RESULT', 'w')
  f:write(table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n'))
  f:close()
  vim.cmd('qall!')
end, 100)
]=]
    init_content = init_content:gsub('RESULT', tmpdir .. '/result.txt')
    vim.fn.writefile(vim.split(init_content, '\n'), tmpdir .. '/morph_test/init.lua')
    vim.fn.writefile({ '-- original content' }, tmpdir .. '/test.lua')

    vim.system({
      'nvim',
      '--headless',
      tmpdir .. '/test.lua',
    }, {
      env = {
        XDG_CONFIG_HOME = tmpdir,
        NVIM_APPNAME = 'morph_test',
      },
      text = true,
    }):wait()

    vim.wait(2000, function() return vim.fn.filereadable(tmpdir .. '/result.txt') == 1 end, 100)

    local result = vim.fn.filereadable(tmpdir .. '/result.txt') == 1
      and vim.fn.readfile(tmpdir .. '/result.txt')[1]
      or ''
    vim.fn.delete(tmpdir, 'rf')

    assert.deep_equal(result, 'RENDERED')
  end)
end)

-------------------------------------------------------------------------------
-- RENDERERROR
-------------------------------------------------------------------------------

describe('RenderError', function()
  it('produces expected string from tostring with render trace', function()
    local RenderError = Morph.RenderError
    local err = RenderError.new('msg', 'Comp', 'mount', { 'Root', 'Middle' })
    assert.deep_equal(tostring(err), 'Error in Comp@mount: msg\nRender trace: Root > Middle')
  end)

  it('produces expected string without render trace', function()
    local RenderError = Morph.RenderError
    local err = RenderError.new('msg', 'Comp', 'mount', {})
    assert.deep_equal(tostring(err), 'Error in Comp@mount: msg')
  end)

  it('exposes component_name and phase fields directly', function()
    local RenderError = Morph.RenderError
    local err = RenderError.new('msg', 'Comp', 'update', { 'Root' })
    assert.deep_equal(err.component_name, 'Comp')
    assert.deep_equal(err.phase, 'update')
    assert.deep_equal(err.message, 'msg')
    assert.deep_equal(err.render_trace, { 'Root' })
  end)

  it('nested component error has string names in render_trace', function()
    local RenderError = Morph.RenderError

    --- @param ctx morph.Ctx<{}, {}>
    local function DeepChild(ctx)
      ctx.name = 'DeepChild'
      error 'deep error'
    end

    --- @param ctx morph.Ctx<{}, {}>
    local function Middle(ctx)
      ctx.name = 'Middle'
      return h(DeepChild)
    end

    --- @param ctx morph.Ctx<{}, {}>
    local function Root(ctx)
      ctx.name = 'Root'
      return h(Middle)
    end

    with_buf({}, function()
      local r = Morph.new(0)
      local ok, err = pcall(function() r:mount(h(Root)) end)
      assert.equal(ok, false)
      assert.equal(getmetatable(err) == RenderError, true, 'should be a RenderError object')
      assert.deep_equal(
        --- @diagnostic disable-next-line: unchecked-cast The assertion above tests the metatable.
        (err --[[@as morph.RenderError]]).render_trace,
        { 'Root', 'Middle' },
        'render_trace should be string names'
      )
    end)
  end)
end)
-------------------------------------------------------------------------------
-- ERROR MESSAGES
-------------------------------------------------------------------------------

describe('error messages', function()
  it('uses <anonymous> as fallback name when debug.getinfo has no name', function()
    local function AnonymousComponent(_ctx) error 'fail' end

    with_buf({}, function()
      local r = Morph.new(0)
      local ok, err = pcall(function() r:mount(h(AnonymousComponent)) end)
      assert.equal(ok, false)
      assert.ok(
        tostring(err):match 'Error in <anonymous>@mount',
        'expected <anonymous> in error: ' .. tostring(err)
      )
    end)
  end)

  it('includes component name and update phase when component throws during update', function()
    --- @type morph.Ctx<{}, { count: integer }>
    local captured_ctx

    --- @param ctx morph.Ctx<{}, { count: integer }>
    local function UpdatingComponent(ctx)
      ctx.name = 'UpdatingComponent'
      if ctx.phase == 'mount' then
        ctx.state = { count = 0 }
        captured_ctx = ctx
      end
      if ctx.phase == 'update' then error 'update error' end
      return { 'ok' }
    end

    with_buf({}, function()
      local r = Morph.new(0)
      r:mount(h(UpdatingComponent))
      -- Trigger update which throws
      local ok, err = pcall(function() captured_ctx:update { count = 1 } end)
      assert.equal(ok, false)
      assert.ok(
        tostring(err):match 'UpdatingComponent@update',
        'expected component name and update phase in error: ' .. vim.inspect(err)
      )
      assert.ok(
        tostring(err):match 'update error',
        'expected original error message: ' .. vim.inspect(err)
      )
    end)
  end)

  it('includes component name and unmount phase when component throws during unmount', function()
    --- @type morph.Ctx<{}, { show: boolean }>
    local parent_ctx

    --- @param ctx morph.Ctx<{}, {}>
    local function UnmountingComponent(ctx)
      ctx.name = 'UnmountingComponent'
      if ctx.phase == 'unmount' then error 'unmount error' end
      return { 'ok' }
    end

    --- @param ctx morph.Ctx<{}, { show: boolean }>
    local function App(ctx)
      if ctx.phase == 'mount' then
        ctx.state = { show = true }
        parent_ctx = ctx
      end
      if ctx.state.show then return h(UnmountingComponent) end
      return 'hidden'
    end

    with_buf({}, function()
      local r = Morph.new(0)
      r:mount(h(App))
      -- Toggle show to false, triggering unmount of UnmountingComponent
      local ok, err = pcall(function() parent_ctx:update { show = false } end)
      assert.equal(ok, false, 'unmount should fail. err=' .. tostring(err))
      assert.ok(
        tostring(err):match 'UnmountingComponent@unmount',
        'expected component name and unmount phase in error: ' .. vim.inspect(err)
      )
      assert.ok(
        tostring(err):match 'unmount error',
        'expected original error message: ' .. vim.inspect(err)
      )
    end)
  end)

  it('includes render trace for nested components', function()
    --- @param ctx morph.Ctx<{}, {}>
    local function DeepChild(ctx)
      ctx.name = 'DeepChild'
      error 'deep error'
    end

    --- @param ctx morph.Ctx<{}, {}>
    local function Middle(ctx)
      ctx.name = 'Middle'
      return h(DeepChild)
    end

    --- @param ctx morph.Ctx<{}, {}>
    local function Root(ctx)
      ctx.name = 'Root'
      return h(Middle)
    end

    with_buf({}, function()
      local r = Morph.new(0)
      local ok, err = pcall(function() r:mount(h(Root)) end)
      assert.equal(ok, false)
      assert.ok(
        tostring(err):match 'Error in DeepChild@mount',
        'expected error in DeepChild: ' .. vim.inspect(err)
      )
      assert.ok(
        tostring(err):match 'Render trace: Root > Middle$',
        'expected render trace Root > Middle: ' .. vim.inspect(err)
      )
    end)
  end)

  it('uses explicit ctx.name when set by component', function()
    --- @param ctx morph.Ctx<{}, {}>
    local function NamedComponent(ctx)
      ctx.name = 'MyCustomName'
      error 'named error'
    end

    with_buf({}, function()
      local r = Morph.new(0)
      local ok, err = pcall(function() r:mount(h(NamedComponent)) end)
      assert.equal(ok, false)
      assert.ok(
        tostring(err):match 'MyCustomName@mount',
        'expected custom name: ' .. vim.inspect(err)
      )
    end)
  end)

  it('includes component name and mount phase when component throws during mount', function()
    --- @param ctx morph.Ctx<{}, {}>
    local function CrashyComponent(ctx)
      ctx.name = 'CrashyComponent'
      error 'something went wrong'
    end

    with_buf({}, function()
      local r = Morph.new(0)
      local ok, err = pcall(function() r:mount(h(CrashyComponent)) end)
      assert.equal(ok, false, 'mount should fail. err=' .. tostring(err))
      assert.ok(
        tostring(err):match 'CrashyComponent@mount',
        'should include component name and mount phase. err=' .. vim.inspect(err)
      )
      assert.ok(
        tostring(err):match 'something went wrong',
        'should include original error message. err=' .. vim.inspect(err)
      )
    end)
  end)
end)

describe('h() argument validation', function()
  it('rejects a nil name at the h() call site', function()
    local ok, err = pcall(h, nil)
    assert.equal(ok, false, 'h(nil) should raise instead of returning a nameless tag')
    assert.ok(tostring(err):match 'h%(%)', 'expected the error to name h(): ' .. tostring(err))
    assert.ok(
      tostring(err):match 'nil',
      'expected the error to report the nil name: ' .. tostring(err)
    )
  end)

  it('rejects a name that is neither a string nor a component function', function()
    local ok, err = pcall(h, {})
    assert.equal(ok, false, 'h({}) should raise')
    assert.ok(
      tostring(err):match 'string or a component function',
      'expected the error to name the accepted kinds: ' .. tostring(err)
    )
  end)

  it('rejects non-table attributes', function()
    local ok, err = pcall(h, 'text', 'not-a-table')
    assert.equal(ok, false, 'h(name, "string") should raise')
    assert.ok(
      tostring(err):match 'attributes',
      'expected the error to name attributes: ' .. tostring(err)
    )
  end)

  it('names the highlight group when the shorthand gets non-table attributes', function()
    local ok, err = pcall(h.Comment, 'not-a-table')
    assert.equal(ok, false, 'h.Comment("string") should raise')
    assert.ok(
      tostring(err):match 'h%.Comment%(%)',
      'expected the error to name the builder that was called: ' .. tostring(err)
    )
  end)
end)

describe('raw component function in tree', function()
  it('reports raw component function in mount tree', function()
    local function MyComponent(_ctx) return 'hello' end
    with_buf({}, function()
      local r = Morph.new(0)
      local ok, err = pcall(function() r:mount { MyComponent } end)
      assert.equal(ok, false)
      assert.ok(
        tostring(err):match '<anonymous>',
        'expected <anonymous> in error: ' .. tostring(err)
      )
      assert.ok(tostring(err):match 'Wrap it', 'expected suggestion in error: ' .. tostring(err))
    end)
  end)

  it('reports raw component function in render tree', function()
    local function MyComponent(_ctx) return 'hello' end
    with_buf({}, function()
      local r = Morph.new(0)
      local ok, err = pcall(function() r:render { MyComponent } end)
      assert.equal(ok, false)
      assert.ok(
        tostring(err):match '<anonymous>',
        'expected <anonymous> in error: ' .. tostring(err)
      )
      assert.ok(tostring(err):match 'Wrap it', 'expected suggestion in error: ' .. tostring(err))
    end)
  end)

  it('uses <anonymous> for unnamed functions', function()
    with_buf({}, function()
      local r = Morph.new(0)
      local ok, err = pcall(function()
        r:mount { function(_ctx) return '' end }
      end)
      assert.equal(ok, false)
      assert.ok(
        tostring(err):match '<anonymous>',
        'expected <anonymous> in error: ' .. tostring(err)
      )
      assert.ok(tostring(err):match 'Wrap it', 'expected suggestion in error: ' .. tostring(err))
    end)
  end)
end)

-------------------------------------------------------------------------------
-- ERROR BOUNDARIES
-------------------------------------------------------------------------------

describe('error boundaries', function()
  it('catches child mount error and renders fallback', function()
    --- @param _ctx morph.Ctx<{}, {}>
    local function CrashyComponent(_ctx) error 'mount error' end

    with_buf({}, function()
      local r = Morph.new(0)
      -- Test without h() wrapper - direct ErrorBoundary
      local ok, err = pcall(function()
        r:mount {
          h(Morph.ErrorBoundary, { fallback = h('text', {}, 'Oops') }, {
            h(CrashyComponent),
          }),
        }
      end)
      assert.equal(ok, true, 'mount should not throw: ' .. tostring(err))
      assert.deep_equal(get_text(), 'Oops')
    end)
  end)

  it('catches child update error and renders fallback', function()
    --- @type morph.Ctx<{}, {}>
    local child_ctx

    --- @param ctx morph.Ctx<{}, {}>
    local function CrashyComponent(ctx)
      if ctx.phase == 'mount' then
        ctx.state = {}
        child_ctx = ctx
      end
      if ctx.phase == 'update' then error 'update error' end
      return { 'normal' }
    end

    with_buf({}, function()
      local r = Morph.new(0)
      r:mount(h(Morph.ErrorBoundary, { fallback = h('text', {}, 'Fallback') }, {
        h(CrashyComponent),
      }))
      assert.deep_equal(get_text(), 'normal')

      child_ctx:update {}
      assert.deep_equal(get_text(), 'Fallback')
    end)
  end)

  it('catches child unmount error', function()
    --- @type morph.Ctx<{}, { show: boolean }>
    local parent_ctx

    --- @param ctx morph.Ctx<{}, {}>
    local function CrashyChild(ctx)
      if ctx.phase == 'unmount' then error 'unmount error' end
      return { 'child' }
    end

    --- @param ctx morph.Ctx<{}, { show: boolean }>
    local function App(ctx)
      if ctx.phase == 'mount' then
        ctx.state = { show = true }
        parent_ctx = ctx
      end
      return {
        h(Morph.ErrorBoundary, { fallback = h('text', {}, 'Fallback') }, {
          ctx.state.show and h(CrashyChild) or nil,
        }),
      }
    end

    with_buf({}, function()
      local r = Morph.new(0)
      r:mount(h(App))
      assert.deep_equal(get_text(), 'child')

      parent_ctx:update { show = false }
      assert.deep_equal(get_text(), 'Fallback')
    end)
  end)

  it('renders custom fallback prop', function()
    local function CrashyComponent(_ctx) error 'fail' end

    with_buf({}, function()
      local r = Morph.new(0)
      r:mount(h(Morph.ErrorBoundary, {
        fallback = h('text', { hl = 'ErrorMsg' }, 'Custom Fallback'),
      }, {
        h(CrashyComponent),
      }))
      assert.deep_equal(get_text(), 'Custom Fallback')
    end)
  end)

  it('passes error info to fallback function', function()
    --- @type morph.RenderError
    local captured_error

    --- @param _ctx morph.Ctx<{}, {}>
    local function CrashyComponent(_ctx) error 'boom' end

    with_buf({}, function()
      local r = Morph.new(0)
      r:mount(h(Morph.ErrorBoundary, {
        --- @param error_info morph.RenderError
        fallback = function(error_info)
          captured_error = error_info
          return h('text', {}, 'Caught: ' .. error_info.message)
        end,
      }, {
        h(CrashyComponent),
      }))
      assert.ok(captured_error, 'error_info should be passed to fallback')
      assert.ok(
        captured_error.message:match 'boom',
        'fallback should receive error message containing original error'
      )
    end)
  end)

  it('passes structured error info with component_name and phase to fallback', function()
    --- @type morph.RenderError
    local captured_error

    --- @param ctx morph.Ctx<{}, {}>
    local function CrashyComponent(ctx)
      ctx.name = 'CrashyComponent'
      error 'boom'
    end

    --- @param ctx morph.Ctx<{}, {}>
    local function App(ctx)
      ctx.name = 'App'
      return h(Morph.ErrorBoundary, {
        --- @param error_info morph.RenderError
        fallback = function(error_info)
          captured_error = error_info
          return h('text', {}, 'Caught')
        end,
      }, {
        h(CrashyComponent),
      })
    end

    with_buf({}, function()
      local r = Morph.new(0)
      r:mount(h(App))
      assert.ok(captured_error)
      assert.deep_equal(captured_error.component_name, 'CrashyComponent')
      assert.deep_equal(captured_error.phase, 'mount')
      assert.ok(captured_error.message:match 'boom')
      assert.deep_equal(
        captured_error.render_trace,
        { 'App', 'ErrorBoundary' },
        'render_trace should be string names of ancestors'
      )
    end)
  end)

  it('shows default error UI when no fallback prop', function()
    --- @param _ctx morph.Ctx<{}, {}>
    local function CrashyComponent(_ctx) error 'default ui test' end

    with_buf({}, function()
      local r = Morph.new(0)
      r:mount(h(Morph.ErrorBoundary, {}, {
        h(CrashyComponent),
      }))
      local text = get_text()
      assert.ok(text:match 'Error', 'should show Error heading')
      assert.ok(text:match 'default ui test', 'should show error message')
    end)
  end)

  it('does not interfere with normal rendering', function()
    --- @param ctx morph.Ctx<{}, { text: string }>
    local function StableComponent(ctx)
      if ctx.phase == 'mount' then ctx.state = { text = 'hello' } end
      return { h('text', {}, ctx.state.text) }
    end

    with_buf({}, function()
      local r = Morph.new(0)
      r:mount(h(Morph.ErrorBoundary, {}, {
        h(StableComponent),
      }))
      assert.deep_equal(get_text(), 'hello')
    end)
  end)

  it('retries child rendering on state update', function()
    local child_attempts = 0

    --- @param ctx morph.Ctx<{}, {}>
    local function SometimesCrashy(ctx)
      if ctx.phase == 'mount' then
        ctx.state = {}
        child_attempts = child_attempts + 1
        if child_attempts == 1 then error 'first attempt fails' end
      end
      return { 'attempt ' .. child_attempts }
    end

    --- @type morph.Ctx<{}, {}>
    local boundary_ctx

    --- @param ctx morph.Ctx<{}, {}>
    local function App(ctx)
      if ctx.phase == 'mount' then
        ctx.state = {}
        boundary_ctx = ctx
      end
      return {
        h(Morph.ErrorBoundary, { fallback = h('text', {}, 'Fallback') }, {
          h(SometimesCrashy),
        }),
      }
    end

    with_buf({}, function()
      local r = Morph.new(0)
      r:mount(h(App))
      assert.deep_equal(get_text(), 'Fallback')

      -- Retry: child should succeed on second attempt (new ctx, fresh mount)
      boundary_ctx:update {}
      assert.deep_equal(get_text(), 'attempt 2')
    end)
  end)

  it('nested boundary: inner catches first, outer unaffected', function()
    with_buf({}, function()
      local r = Morph.new(0)

      --- @param _ctx morph.Ctx<{}, {}>
      local function InnerCrashy(_ctx) error 'inner error' end

      r:mount(h(Morph.ErrorBoundary, {
        fallback = h('text', {}, 'Outer OK'),
      }, {
        h(Morph.ErrorBoundary, {
          fallback = h('text', {}, 'Inner Caught'),
        }, {
          h(InnerCrashy),
        }),
      }))
      assert.deep_equal(get_text(), 'Inner Caught')
    end)
  end)
end)

--------------------------------------------------------------------------------
-- Ctx:update textlock bypass (E565) during expr mappings
--------------------------------------------------------------------------------
describe('ctx:update during expr mappings', function()
  it('does not throw E565 when called from an expr keymap handler', function()
    with_buf({}, function()
      local r = Morph.new(0)
      local navigated = {}
      local caught_error = nil

      -- A component with state and an expr keymap that calls ctx:update
      -- This reproduces the pattern used by Table pagination.
      --- @param ctx morph.Ctx<{}, { page: integer }>
      local Component = function(ctx)
        if ctx.phase == 'mount' then ctx.state = { page = 1 } end
        if ctx.phase == 'unmount' then return nil end

        local page = ctx.state.page

        return h('text', {
          nmap = {
            [']]'] = function(e)
              e.bubble_up = false
              table.insert(navigated, page + 1)
              ctx.state.page = page + 1
              -- This should NOT throw E565, but it does (Bug: debounce_ms=0
              -- is truthy in Lua, and the debounce path skips is_textlock()).
              local ok, err = pcall(function() ctx:update(ctx.state) end)
              if not ok then caught_error = err end
              return ''
            end,
          },
        }, 'Page ' .. page)
      end

      r:mount(h(Component))
      -- default mount sets debounce_ms = 0, which is truthy in Lua,
      -- so the debounce path is taken, which skips is_textlock() → E565

      vim.api.nvim_feedkeys(']]', 'x', false)

      -- The handler should have caught any E565 internally and still
      -- completed. If ctx:update threw E565, caught_error is non-nil.
      assert.is_nil(caught_error, 'ctx:update threw: ' .. tostring(caught_error))
      assert.deep_equal(navigated, { 2 }, 'handler should have updated state to page 2')
    end)
  end)
end)
