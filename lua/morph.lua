--                                             _                  _
--                  _ __ ___   ___  _ __ _ __ | |__    _ ____   _(_)_ __ ___
--                 | '_ ` _ \ / _ \| '__| '_ \| '_ \  | '_ \ \ / / | '_ ` _ \
--                 | | | | | | (_) | |  | |_) | | | |_| | | \ V /| | | | | | |
--                 |_| |_| |_|\___/|_|  | .__/|_| |_(_)_| |_|\_/ |_|_| |_| |_|
--                                      |_|
--
--                      .:   :
--                   =.:=:      :
--                 %#      +#    =               :::::::
--               %   #@@=    +   .            ..  :++=.  .:
--              :  %@@@      %    : .====.   : +%       %=  :
--            :    @@@:      %  .=         := %   @@@     #=  =
--           .     @@@@      # =       .   =.%   @@@        %  =               .:..:
--           #              #.=     ....   =.%   @@@@ #      %  :             :      =
--          .              += =    ...  =  =.%    @@@@        #  :           :       =
--          #             %:  =.        ==   %                %  :     =    .:         :
--          =%           #     .==::==##%%#=.:%               %   =   .     .:         =
--          :.%       +#   ..... =###%%%%%%.  =.              %   ===+=.     =.       :
--          =   =%%#.      ...... +##%%%%%%.   :%            %.   =.= = :=  ..:======
--           .             ...... :##%%%%%%:...  +%         %.   .=  = =.  ......   :
--           =:       .=   ...... .##%%%%%%....    .#%+==##.     =      =:........  .
--          =  :=:.:=:     .....   ##%%%%%#....  :.             = .:    .=.::::.... .
--          :             .....    ##%%%%%...      ==         :=  =. ...:::::::.... .
--          =            . .. =   .##%%%%+  =          :====:   :=...:::::::::.==.  .
--                            ######%%%%%  .: ...            .=:...::::=:::::..:=   .
--           ..             =####%%%%%%%   ==.    =:           ..:::=======::..:=   :
--             =    .=:..:=:%#+#+++++%+  =         :+==+=      ..::::=====:::. ::   :
--             .   =.       .#%###%#=  .=     .......          ..:::=======::. ::  :
--                =. ...      :==      =    ...:......        ..::::======::.. =   .
--                .........    .==    .:  ........... . . . ....::::======::. .=  :
--             : ...:::......   :. :::.=:  . ..:=:.... . . ....::::::::=:::.  :..
--              : .....=:....   ::  .....======. ..  . .  . ....::::::::::.. .=
--               .:.. ..==:    :=...:.::.... .= .... .  .  . ....:::::::::.  =
--                 ::       .:...::::::::::...=:   .  .  .    ............  =
--                    .=.     ...::::::::::::...... .. . ...      . ...   .:
--                       :     ..:::::=:==::::............. .       :.   :
--                        =    ...::::=====:::::............       =.  =
--                          =    ..:::=====::::::::::.:.....      ==
--                            =.    ..::::::::::::::::.:...     .
--                               :.    ......:.::::..:....    ..
--                                  =:..   . . ........     :.
--                                       +=====:         =:
--                                           :=::::==.
--
-- Morph, the shapeshifter, doing what he does best.
--

-- A React-like component library for Neovim buffers.
--
-- A morph document turns a tree of tags into buffer text, then keeps that
-- text, its extmarks, keymaps, and undo behavior in sync as the tree changes
-- and the user types. Each part of the file owns one step of that loop:
--
--   I    the tree model and h()                   V    the Morph instance
--   II   core types (Pos00, Extmark, Ctx,         VI   the change guard
--        RenderError)                              VII  the undo probe
--   III  reconciliation                           annex components built on
--   IV   text generation and diffing                    the public API
--
-- House rules for new code: a chapter is contiguous; each banner states its
-- role and why it sits where it does; code uses only names already introduced
-- (Lua's `local` scoping enforces this, and type annotations are erased
-- comments that may therefore name a type early).
--
-- Public API (see the exports at the end of the file): h, Pos00, Extmark,
-- RenderError, the Morph instance methods, and the ErrorBoundary / Portal /
-- FloatingWindow components.

--------------------------------------------------------------------------------
-- PART I -- THE TREE MODEL
--------------------------------------------------------------------------------
-- The data model: what a UI tree is made of, how nodes are classified and
-- matched, and h(), the one constructor user code calls.

--------------------------------------------------------------------------------
-- Types
--------------------------------------------------------------------------------
-- Tag = recipe (an h() result); Element = instantiated tag with an extmark;
-- Node/Tree = composable structures; Component = a function producing a Tree.
-- Nothing here runs at runtime.
--------------------------------------------------------------------------------

--- @alias morph.TagEventHandler fun(e: { tag: morph.Element, mode: string, lhs: string, bubble_up: boolean }): string

--- Tag attributes. `readonly` is 3-state: `true` locks the region, `false`
--- carves an editable hole (even under a locked ancestor), and nil inherits
--- from the enclosing region (ultimately Morph.new's `readonly` option).
--- @alias morph.TagAttributes {
---   [string]?: unknown,
---   on_change?: (fun(e: { text: string,  bubble_up: boolean }): unknown),
---   readonly?: boolean,
---   id?: string,
---   key?: string|integer,
---   imap?: table<string, morph.TagEventHandler>,
---   nmap?: table<string, morph.TagEventHandler>,
---   vmap?: table<string, morph.TagEventHandler>,
---   xmap?: table<string, morph.TagEventHandler>,
---   omap?: table<string, morph.TagEventHandler>,
---   extmark?: vim.api.keyset.set_extmark
--- }

--- What h() takes for any component, besides the component's own props. A tag
--- attribute that the component would ignore, such as `nmap`, is an error.
--- @alias morph.ComponentAttributes { key?: string|integer, readonly?: boolean }

--- A tag is the result of calling h(...): a recipe for creating an element.
--- @class morph.Tag
--- @field kind 'tag'
--- @field name string | morph.Component<unknown, unknown>
--- @field attributes morph.TagAttributes
--- @field children morph.Tree
--- @field parent? morph.Tag Enclosing tag recorded at render time; the guard
---   walks it to ask "is this editable tag inside that readonly one?" The
---   relation must be structural, not positional: a deleted line collapses
---   every tag's marks to one point, so bounds-containment would let a
---   destroyed editable sibling "explain" a destroyed readonly tag.
--- @field literal? boolean True on the implicit tag wrapping a bare literal
--- @field private ctx? morph.Ctx<unknown, unknown>
--- @field private curr_text? string
--- @field private readonly? boolean
--- @field private stamp? string Hex sequence id minted by the reconciler and
---   copied along matches: the node's identity chain. The undo probe chains a
---   region's history across renders by matching stamps, then requiring the
---   stored tip to still describe the region's content.

--- An element is an instantiated Tag.
--- @class morph.Element : morph.Tag
--- @field extmark morph.Extmark

--- A tree node is any renderable value. Arrays are nodes too: rendering,
--- reconciliation, and unmounting recurse through arbitrarily nested arrays.
--- @alias morph.Node nil | boolean | string | number | morph.Tag | morph.Tree[]
--- @alias morph.Tree morph.Node
--- @alias morph.Component<TProps, TState> fun(ctx: morph.Ctx<TProps, TState>): morph.Tree

--- One changed tag: its live extmark and the tag's new (live or recovered)
--- content.
--- @alias morph.TagChange { extmark: morph.Extmark, tag: morph.Tag, text: string }

--------------------------------------------------------------------------------
-- Tree Utilities
--------------------------------------------------------------------------------
-- Pure functions over the tree model: node classification and readonly
-- resolution. Nothing here reaches past the tree.

--- Resolve a tag's effective readonly state (3-state; see morph.TagAttributes).
--- @param tag morph.Tag
--- @param inherited boolean?
--- @return boolean?
local function resolve_readonly(tag, inherited)
  local own = tag.attributes.readonly
  if own ~= nil then return own end
  return inherited
end

--- Determine the type of a tree node.
--- @param tree morph.Tree
--- @return 'nil'|'boolean'|'string'|'number'|'array'|'tag'|'component'
local function tree_kind(tree)
  if tree == nil or tree == vim.NIL then return 'nil' end
  if type(tree) == 'boolean' then return 'boolean' end
  if type(tree) == 'string' then return 'string' end
  if type(tree) == 'number' then return 'number' end
  if type(tree) == 'function' then
    -- getinfo returns nil when the function has no debug info; degrade to a
    -- placeholder name rather than crashing inside the error builder.
    local info = debug.getinfo(tree, 'n')
    local name = ((info ~= nil or nil) and info.name) or '<anonymous>'
    error(
      'morph.nvim: raw component function "'
        .. name
        .. '" found in vnode tree. '
        .. 'Wrap it: h('
        .. name
        .. ', ...)'
    )
  end
  if type(tree) == 'table' then
    if tree.kind ~= 'tag' then return 'array' end
    return ((vim.is_callable(tree.name)) and {'component'} or {'tag'})[1]
  end
  error('unknown tree node type: ' .. type(tree))
end

--------------------------------------------------------------------------------
-- h(): Hyperscript
--------------------------------------------------------------------------------
-- The one constructor user code calls; everything downstream consumes what
-- it produces.
--
--   h('text', { hl = 'Comment' }, { 'Hello' })  -- explicit text tag
--   h.Comment({}, { 'Hello' })                  -- shorthand: h.<highlight>
--   h(MyComponent, { prop = 1 }, { ... })       -- component tag

--- @class morph.H
--- @field [string] fun(attributes?: morph.TagAttributes, children?: morph.Tree): morph.Tag
--- @overload fun(name: string, attributes?: morph.TagAttributes, children?: morph.Tree): morph.Tag
--- @overload fun<TProps, TState>(name: morph.Component<TProps, TState>, attributes?: TProps & morph.ComponentAttributes, children?: morph.Tree): morph.Tag

--- @type morph.H
local h = setmetatable({}, {
  -- h('text', attrs, children) - create a tag directly
  --- @generic TProps, TState
  --- @param name string|morph.Component<TProps, TState>
  --- @param attributes? morph.TagAttributes
  --- @param children? morph.Tree
  __call = function(_, name, attributes, children)
    -- Validate at the call site: a nameless tag is otherwise only rejected in
    -- the reconciler's key builder, whose error names neither h() nor the bad
    -- argument. The usual cause is a component that resolved to nil (e.g.
    -- `h(Morph.Img, ...)` when the loaded morph predates Img), which is
    -- fixable only where the call was written.
    if type(name) ~= 'string' and not vim.is_callable(name) then
      local got = ((name == nil) and {'nil (is the component nil?)'} or {type(name)})[1]
      error('morph.nvim: h(): name must be a string or a component function, got ' .. got, 2)
    end
    if attributes ~= nil and type(attributes) ~= 'table' then
      error('morph.nvim: h(): attributes must be a table, got ' .. type(attributes), 2)
    end
    return { kind = 'tag', name = name, attributes = attributes or {}, children = children or {} }
  end,

  -- h.Comment(attrs, children) - shorthand for h('text', { hl = 'Comment', ...attrs }, children)
  --- @param self morph.H
  --- @param highlight_group string
  __index = function(self, highlight_group)
    --- @param attributes? morph.TagAttributes
    --- @param children? morph.Tree
    return function(attributes, children)
      -- Checked before the merge loop, which would otherwise fail with "bad
      -- argument to 'pairs'" and hide which builder was called.
      if attributes ~= nil and type(attributes) ~= 'table' then
        error(
          'morph.nvim: h.'
            .. highlight_group
            .. '(): attributes must be a table, got '
            .. type(attributes),
          2
        )
      end
      attributes = attributes or {}
      local merged_attrs = { hl = highlight_group } --- @type morph.TagAttributes
      for k, v in pairs(attributes) do
        merged_attrs[k] = v
      end
      return self('text', merged_attrs, children or {})
    end
  end,
})

--------------------------------------------------------------------------------
-- PART II -- CORE TYPES
--------------------------------------------------------------------------------
-- The runtime objects the loop manipulates: a position type, the moving region
-- markers nvim tracks for us, the per-component context, and the error value a
-- failing component becomes. The environment checks they depend on come first.

--------------------------------------------------------------------------------
-- Interlude: Environment Checks
--------------------------------------------------------------------------------
-- Two checks that answer "may I act right now?", one per reason. is_textlock
-- detects Neovim's textlock -- buffer/window changes are forbidden during it,
-- e.g. inside an autocmd callback -- so updates can be scheduled instead of
-- erroring. is_buffer_api_ready detects a startup buffer whose content is not
-- loaded yet, where a render would prepend instead of replace.

--- A lazily-created scratch buffer reused to probe for textlock.
--- @type integer?
local textlock_probe_buf = nil

--- Check if we're currently in a textlock (can't modify buffers).
--- Uses nvim_buf_set_lines on a hidden probe buffer.
--- @return boolean
local function is_textlock()
  if vim.in_fast_event() then return true end

  -- Lazily create the probe buffer. We can't create it during textlock,
  -- but that's fine - if we're in textlock, this pcall will fail and we'll
  -- know we're in textlock. The buffer persists for future checks.
  if not textlock_probe_buf or not vim.api.nvim_buf_is_valid(textlock_probe_buf) then
    local ok, buf = pcall(vim.api.nvim_create_buf, false, true)
    if not ok then
      -- Buffer creation failed - we're definitely in textlock
      return true
    end
    textlock_probe_buf = buf
  end

  -- Try to set lines - this will fail with E565 if textlock is active.
  -- Setting the same content is a no-op in terms of buffer state.
  local ok, err = pcall(vim.api.nvim_buf_set_lines, textlock_probe_buf, 0, -1, false, { '' })

  if not ok and type(err) == 'string' and err:find 'E565' then return true end

  return false
end

--- True when the buffer has a filename but its content is not loaded yet. This
--- is the one not-ready cause that never clears on its own.
--- @param bufnr integer
--- @return boolean
local function needs_load(bufnr)
  return vim.api.nvim_buf_get_name(bufnr) ~= '' and vim.fn.bufloaded(bufnr) == 0
end

--- Check if the buffer API is in a consistent state for rendering.
--- @param bufnr integer
--- @return boolean
local function is_buffer_api_ready(bufnr)
  -- Vim hasn't finished startup - buffer state may be inconsistent
  if vim.v.vim_did_enter == 0 then return false end

  return not needs_load(bufnr)
end

--- Run `on_ready` once the buffer can accept a render, or fail loudly.
---
--- The predicate can be false for two reasons. Before VimEnter the buffer is
--- mid-setup and clears itself when VimEnter fires, so the wait rides that
--- event instead of polling. A named-but-unloaded buffer never clears on its
--- own, so load it once (which is what mounting into it means). If the
--- predicate is still false after both, error rather than loop forever.
--- @param bufnr integer
--- @param on_ready fun()
local function when_buffer_ready(bufnr, on_ready)
  -- A buffer can be deleted between the wait being registered and the wait
  -- resolving (e.g. a pre-VimEnter mount whose buffer is wiped first), and
  -- every predicate below would error on it. Fail with a message that names
  -- the real cause instead of a raw "Invalid buffer id".
  if not vim.api.nvim_buf_is_valid(bufnr) then
    error('morph.nvim: buffer ' .. tostring(bufnr) .. ' no longer exists', 0)
  end

  if is_buffer_api_ready(bufnr) then
    on_ready()
    return
  end

  -- Startup: the predicate flips on its own at VimEnter, so wait for the event.
  if vim.v.vim_did_enter == 0 then
    vim.api.nvim_create_autocmd('VimEnter', {
      once = true,
      callback = function() when_buffer_ready(bufnr, on_ready) end,
    })
    return
  end

  -- Past startup the only remaining blocker is the named-but-unloaded buffer,
  -- which never clears by itself; loading it once is the caller's intent.
  if needs_load(bufnr) then pcall(vim.fn.bufload, bufnr) end

  if is_buffer_api_ready(bufnr) then
    on_ready()
    return
  end

  error(
    'morph.nvim: buffer '
      .. tostring(bufnr)
      .. ' is not ready to render into; '
      .. 'load the buffer or wrap the call in vim.schedule()',
    0
  )
end

--------------------------------------------------------------------------------
-- Pos00: Zero-Based Buffer Positions
--------------------------------------------------------------------------------
-- One zero-based position type for the whole file, so nvim's mix of 0- and
-- 1-based indexing is restated in exactly one place.

--- @class morph.Pos00
--- @field [1] integer 0-based row
--- @field [2] integer 0-based column
local Pos00 = {}
Pos00.__index = Pos00

--- @param row integer 0-based row
--- @param col integer 0-based column
--- @return morph.Pos00
function Pos00.new(row, col) return setmetatable({ row, col }, Pos00) end

--- @param other unknown
function Pos00:__eq(other)
  return type(other) == 'table' and self[1] == other[1] and self[2] == other[2]
end

--- @param other unknown
function Pos00:__lt(other)
  if type(other) ~= 'table' then return false end
  if self[1] ~= other[1] then return self[1] < other[1] end
  return self[2] < other[2]
end

--- @param other unknown
function Pos00:__le(other)
  if type(other) ~= 'table' then return false end
  if self[1] ~= other[1] then return self[1] < other[1] end
  return self[2] <= other[2]
end

--- Render as a `row:col` string, so a position can key a set collision-free.
--- @return string
function Pos00:__tostring() return ('%d:%d'):format(self[1], self[2]) end

--------------------------------------------------------------------------------
-- Extmark: Wrapper Around Neovim's Extmark API
--------------------------------------------------------------------------------
-- Extmarks are the moving bookmarks nvim keeps for us: text regions that
-- travel as the buffer is edited. This wrapper normalizes their quirks
-- (inverted or past-EOF bounds, degenerate spans).

--- @class morph.Extmark
--- @field id integer
--- @field start morph.Pos00
--- @field stop morph.Pos00
--- @field private bufnr integer
local Extmark = {}
Extmark.__index = Extmark

--- Create a new extmark in the buffer.
--- Uses left gravity for start (stays put when text inserted before) and
--- right gravity for end (expands when text inserted at end).
--- @param bufnr integer
--- @param ns integer
--- @param start morph.Pos00
--- @param stop morph.Pos00
--- @param opts? vim.api.keyset.set_extmark
--- @return morph.Extmark
function Extmark.new(bufnr, ns, start, stop, opts)
  local extmark_opts = {
    end_row = stop[1],
    end_col = stop[2],
    right_gravity = false,
    end_right_gravity = true,
  }
  if opts then
    for k, v in next, opts do
      -- Caller opts may override any keyset field; the dynamic key defeats
      -- per-field checking, so the value is trusted as-is.
      extmark_opts[k] = v
    end
  end

  local id = vim.api.nvim_buf_set_extmark(bufnr, ns, start[1], start[2], extmark_opts)
  return setmetatable({ id = id, start = start, stop = stop, bufnr = bufnr }, Extmark)
end
--- Retrieve an existing extmark by its ID.
--- @param bufnr integer
--- @param ns integer
--- @param id integer
--- @return morph.Extmark?
function Extmark.by_id(bufnr, ns, id)
  local raw = vim.api.nvim_buf_get_extmark_by_id(bufnr, ns, id, { details = true })
  if not raw then return nil end

  local start_row0, start_col0, details = unpack(raw)
  return Extmark._from_raw(bufnr, id, start_row0, start_col0, assert(details))
end

--- @private
--- @param bufnr integer
--- @param id integer
--- @param start_row0 integer
--- @param start_col0 integer
--- @param details { end_row: integer?, end_col: integer? }? Present when the
---   source API call requested details; the body treats absent details as "no
---   known end". A full extmark-details keyset satisfies this narrower shape.
--- Construct an Extmark from raw API data, normalizing bounds that extend past buffer end.
function Extmark._from_raw(bufnr, id, start_row0, start_col0, details)
  local start = Pos00.new(start_row0, start_col0)
  local stop = Pos00.new(start_row0, start_col0)

  if details and details.end_row ~= nil and details.end_col ~= nil then
    stop = Pos00.new(details.end_row, details.end_col)
  end

  local extmark = setmetatable({ id = id, start = start, stop = stop, bufnr = bufnr }, Extmark)

  -- Clamp extmark bounds to actual buffer size (extmarks can overshoot after deletions)
  local last_line_idx = math.max(0, vim.api.nvim_buf_line_count(bufnr) - 1)
  local last_line = vim.api.nvim_buf_get_lines(bufnr, last_line_idx, last_line_idx + 1, true)[1]
    or ''
  if extmark.start[1] > last_line_idx then extmark.start = Pos00.new(last_line_idx, #last_line) end
  if extmark.stop[1] > last_line_idx then extmark.stop = Pos00.new(last_line_idx, #last_line) end

  return extmark
end

--- @private
--- Find all extmarks that overlap with the given region.
--- @param bufnr integer
--- @param ns integer
--- @param start morph.Pos00
--- @param stop morph.Pos00
--- @return morph.Extmark[]
function Extmark._get_in_range(bufnr, ns, start, stop)
  local raw_extmarks = vim.api.nvim_buf_get_extmarks(
    bufnr,
    ns,
    { start[1], start[2] },
    { stop[1], stop[2] },
    { details = true, overlap = true }
  )

  return vim
    .iter(raw_extmarks)
    :map(function(ext) return Extmark._from_raw(bufnr, ext[1], ext[2], ext[3], assert(ext[4])) end)
    :totable()
end

--- @private
--- The live text covered by this extmark's span. The constructors (new and
--- _from_raw) already clamp the bounds, so no row fixup is needed here; a
--- degenerate or inverted span reads empty. The trailing-newline behavior (an
--- end on the next line's column 0 includes the previous line's newline) comes
--- from nvim_buf_get_text itself.
--- @return string
function Extmark:_text()
  local start, stop = self.start, self.stop
  if not (start < stop) then return '' end
  return table.concat(
    vim.api.nvim_buf_get_text(self.bufnr, start[1], start[2], stop[1], stop[2], {}),
    '\n'
  )
end

--------------------------------------------------------------------------------
-- Ctx: Component Context (Props, State, Lifecycle)
--------------------------------------------------------------------------------
-- Every component receives a Ctx: props, state, phase, and the update /
-- refresh / do_after_render controls.

--- @generic TProps
--- @generic TState
--- @class morph.Ctx<TProps, TState>
--- @field bufnr integer
--- @field document? morph.Morph
--- @field name string
--- @field phase 'mount'|'update'|'unmount'
--- @field props TProps
--- @field state? TState
--- @field children morph.Tree
--- @field private on_change? fun()
--- @field private prev_rendered_children? morph.Tree
--- @field private _register_after_render_callback? fun(cb: function)
local Ctx = {}
Ctx.__index = Ctx

--- @param bufnr? integer
--- @param document? morph.Morph
--- @param props TProps
--- @param state? TState
--- @param children morph.Tree
function Ctx.new(bufnr, document, props, state, children)
  return setmetatable({
    -- Nil only while markup renders without a buffer, where no component may
    -- touch one.
    bufnr = bufnr --[[@as integer]],
    document = document,
    name = '',
    phase = 'mount',
    props = props,
    state = state,
    children = children,
  }, Ctx)
end

--- Update state and trigger a re-render (mount phase only updates state, to
--- avoid infinite loops). When the buffer cannot be touched right now -- a
--- textlock, or the guard's dispatch batch -- the re-render is scheduled
--- instead of run synchronously.
--- @param new_state TState
function Ctx:update(new_state)
  self.state = new_state

  -- Don't trigger re-render during mount (component is still being set up)
  if self.phase == 'mount' then return end
  if not self.on_change then return end

  -- Scheduling is safe in debounce mode too: on_change only arms a timer, so
  -- this moves when the timer is armed, never when the buffer is written.
  local locked = (function(__nvl_value1) if __nvl_value1 == nil then return nil end return __nvl_value1.textlock end)(self.document) or is_textlock()
  if locked then
    vim.schedule(self.on_change)
  else
    self.on_change()
  end
end

--- Re-render with current state (convenience wrapper around update).
function Ctx:refresh()
  self:update(self.state --[[@as TState]])
end

--- Schedule a callback to run after the current render completes.
--- Useful for focus management, scrolling, etc.
--- @param fn function
function Ctx:do_after_render(fn)
  if self._register_after_render_callback then self._register_after_render_callback(fn) end
end

--- @private
--- Build the fallback tree for error display. Checks props.fallback first,
--- then falls back to a default error UI.
--- @return morph.Tree
function Ctx:build_error_fallback()
  local boundary = self --[[@as unknown]]
  --- @cast boundary morph.Ctx<morph.ErrorBoundaryProps, morph.ErrorBoundaryState>
  local fallback = boundary.props.fallback
  local render_error = assert(boundary.state).error --[[@as morph.RenderError]]
  if type(fallback) == 'function' then return fallback(render_error) end
  if fallback ~= nil then return fallback end

  local name_part = ((render_error.component_name ~= '') and {(' in ' .. render_error.component_name .. '@' .. render_error.phase)} or {''})[1]
  return {
    h('text', { hl = 'ErrorMsg' }, 'Error' .. name_part),
    '\n',
    h('text', { hl = 'Comment' }, render_error.message),
  }
end

--------------------------------------------------------------------------------
-- RenderError
--------------------------------------------------------------------------------
-- The value a failing component's error becomes: message, component, phase,
-- and the ancestor trace.

--- @class morph.RenderError
--- @field message string original error message
--- @field component_name string component that threw
--- @field phase string lifecycle phase
--- @field render_trace string[] ancestor component names
local RenderError = {}
RenderError.__index = RenderError

--- @param message string
--- @param component_name string
--- @param phase string
--- @param render_trace string[]
--- @return morph.RenderError
function RenderError.new(message, component_name, phase, render_trace)
  return setmetatable({
    message = message,
    component_name = component_name,
    phase = phase,
    render_trace = render_trace,
  }, RenderError)
end

--- @return string
function RenderError:__tostring()
  local lines = {
    'Error in ' .. self.component_name .. '@' .. self.phase .. ': ' .. self.message,
  }
  if #self.render_trace > 0 then
    table.insert(lines, 'Render trace: ' .. table.concat(self.render_trace, ' > '))
  end
  return table.concat(lines, '\n')
end

--------------------------------------------------------------------------------
-- PART III -- RECONCILIATION
--------------------------------------------------------------------------------
-- The Reconciler owns everything a single mount() tracks across renders: the
-- mounted tree, the last reconciled tree, the render trace, the after-render
-- callback queue, and the debounce timer. Morph owns buffers, extmarks, and
-- keymaps; the Reconciler owns components and their lifecycle. They meet at
-- Reconciler:rerender(), which calls Morph:render().
--
-- Morph's declaration rides here because the reconciler names it:
-- reconcile_component gives ErrorBoundary descendants their catch-and-fallback
-- treatment. Morph's behavior is built in Part V.

--- @alias morph.MorphTextState {
---   lines: string[],
---   tags_to_extmark_ids: table<morph.Tag, integer?>,
---   extmark_ids_to_tag: table<integer, morph.Tag?>,
---   top_level_tag?: morph.Tag,
--- }

--- Read a buffer's undo tree. `undotree()` reports on the current buffer, so
--- hidden buffers need the `nvim_buf_call` hop.
--- @param bufnr integer
--- @return vim.fn.undotree.ret
local function undotree(bufnr)
  local tree --- @type vim.fn.undotree.ret
  vim.api.nvim_buf_call(bufnr, function() tree = vim.fn.undotree() end)
  return tree
end

--- @class morph.Morph
--- @field private bufnr integer
--- @field private ns integer
--- @field private changedtick? integer -- buffer tick recorded after we last synced text_content.lines
--- @field private changing boolean
--- @field private textlock boolean
--- @field private original_keymaps table<string, table<string, vim.api.keyset.get_keymap>>
--- @field private text_content morph.MorphTextState
--- @field private cleanup_hooks function[]
--- @field private buf_watcher morph.BufWatcher? -- Created lazily
--- @field private reconciler? morph.Reconciler -- mount-scoped reconciliation, set by mount()
--- @field private readonly_default? boolean -- renderer-level readonly default (nil = unlocked)
--- @field private nowait boolean -- whether key handlers' mappings set `nowait`
--- @field private last_tree? morph.Tree -- last tree passed to :render (static revert source)
--- @field private probe? morph.Probe -- hidden region-text buffer owning region undo/redo
--- @field private _probe_cmdline_autocmd? integer -- CmdlineLeave handler id for ex-command interception
--- @field private _last_changed_rows? integer[] Rows read by the last judged burst
local Morph = {}
Morph.__index = Morph

--------------------------------------------------------------------------------
-- The Reconciler
--------------------------------------------------------------------------------
-- Walks old and new trees together, mounting, updating, and unmounting
-- components. Why here: it sits between the tree model (Part I) and text
-- generation (Part IV); its output is what render draws.

--- @class morph.Reconciler
--- @field document morph.Morph The renderer instance this mount renders into
--- @field tree morph.Tree The root tree passed to mount; rerenders re-reconcile against it
--- @field old_tree morph.Tree? The last tree this mount reconciled (nil until the first render)
--- @field trace morph.Ctx<unknown, unknown>[] Component ancestry stack, feeding RenderError traces
--- @field after_render_callbacks function[] Queued ctx:do_after_render callbacks
--- @field debounce_ms integer Resolved debounce for this mount (0 = synchronous)
--- @field debounce_timer table? Pending maxWait debounce timer
--- @field last_invoke_time integer uv.now() of the last render, seeding the debounce window
--- @field mounted boolean True while mounted; stale rerenders no-op after unmount
--- @field rendering boolean True while a render runs
--- @field render_again boolean A rerender was asked for while one ran
--- @field unmount_autocmd_id integer? BufDelete/BufUnload/BufWipeout autocmd that tears the mount down
--- @field private stamp_seq integer Counter for minted region stamps (hex sequence ids)
local Reconciler = {}
Reconciler.__index = Reconciler

--- Create a reconciler for one mount. Installs the buffer-deletion autocmd but
--- does not render; call start() for that.
--- @param document morph.Morph
--- @param tree morph.Tree
--- @param opts { debounce_ms: integer }
--- @return morph.Reconciler
function Reconciler.new(document, tree, opts)
  local self = setmetatable({
    document = document,
    tree = tree,
    old_tree = nil,
    trace = {},
    after_render_callbacks = {},
    debounce_ms = opts.debounce_ms or 0,
    debounce_timer = nil,
    last_invoke_time = 0,
    mounted = false,
    rendering = false,
    render_again = false,
    stamp_seq = 0,
  }, Reconciler)

  -- Don't track this autocmd in cleanup_hooks, because the prior
  -- BufDelete/BufUnload/BufWipeout will take priority, and will delete this
  -- autocmd before it even has a chance to run:
  self.unmount_autocmd_id = vim.api.nvim_create_autocmd(
    { 'BufDelete', 'BufUnload', 'BufWipeout' },
    { buffer = document.bufnr, callback = function() self:teardown() end }
  )

  return self
end

--- Mint a region stamp: a session-unique hex sequence id. A counter, not a
--- content hash: the stamp must be render-invariant for matched nodes, and
--- hashing content or position breaks on the reorders identity exists for.
--- @return string
function Reconciler:_mint_stamp()
  do local __nvl_object = self; __nvl_object.stamp_seq = __nvl_object.stamp_seq + (1) end
  return ('%016x'):format(self.stamp_seq)
end

--- Mount the tree: mark mounted, render synchronously, and record the render
--- time so the maxWait debounce measures from the mount render.
function Reconciler:start()
  self.mounted = true
  self:rerender()
  self.last_invoke_time = vim.uv.now()
end

--- Collect the ancestor component names currently on the trace, for
--- RenderError. The failing component itself is popped by the caller first.
--- @return string[]
function Reconciler:_trace_names()
  local names = {} --- @type string[]
  for _, c in ipairs(self.trace) do
    table.insert(names, c.name)
  end
  return names
end

--- Run all queued after-render callbacks, then clear the queue. The queue is
--- swapped out before running, so a callback that triggers a nested rerender
--- (via ctx:update during the update phase) sees a fresh one.
function Reconciler:_run_after_render_callbacks()
  local callbacks = self.after_render_callbacks
  self.after_render_callbacks = {}
  for _, callback in ipairs(callbacks) do
    callback()
  end
end

--- Unmount a tree, calling unmount lifecycle on all components (depth-first).
--- @param old_tree morph.Tree
function Reconciler:_unmount_tree(old_tree)
  local node_type = tree_kind(old_tree)

  if node_type == 'array' then
    local arr = old_tree --[[@as morph.Node[] ]]
    for i = 1, table.maxn(arr) do
      local child = arr[i]
      if child ~= nil then self:_unmount_tree(child) end
    end
  elseif node_type == 'tag' then
    -- Tag children can be any tree type, so recurse with _unmount_tree
    self:_unmount_tree((old_tree --[[@as morph.Tag]]).children)
  elseif node_type == 'component' then
    local tag = old_tree --[[@as morph.Tag]]
    local Component = tag.name --[[@as morph.Component<unknown, unknown>]]

    -- Skip if already unmounted (a prior unmount error can leave old_tree stale).
    if not tag.ctx then return end
    local ctx = tag.ctx

    -- Unmount children first (depth-first)
    self:_unmount_tree(ctx.prev_rendered_children)

    -- Then unmount this component
    ctx.phase = 'unmount'
    local ok, err = pcall(Component, ctx)
    ctx.on_change = nil
    ctx._register_after_render_callback = nil
    tag.ctx = nil
    if not ok then
      error(RenderError.new(tostring(err), ctx.name, 'unmount', self:_trace_names()), 0)
    end
  end
end

--- Reconcile old and new trees, handling mount/update/unmount.
--- Returns the rendered (simplified) tree.
--- @param old_tree morph.Tree
--- @param new_tree morph.Tree
--- @return morph.Tree
function Reconciler:reconcile(old_tree, new_tree)
  local old_type = tree_kind(old_tree)
  local new_type = tree_kind(new_tree)

  -- If type changed, unmount old tree first
  if old_type ~= new_type then self:_unmount_tree(old_tree) end

  -- Primitives pass through untouched: no lifecycle, nothing to match.
  if new_type == 'nil' or new_type == 'boolean' or new_type == 'string' or new_type == 'number' then
    return new_tree
  end

  if new_type == 'array' then
    local old_array = (old_type == 'array') and old_tree --[[@as morph.Node[]?]] or nil
    return self:reconcile_array(old_array, new_tree --[[@as morph.Node[] ]])
  end

  if new_type == 'tag' then
    local new_tag = new_tree --[[@as morph.Tag]]
    local old_children = (old_type == new_type) and (old_tree --[[@as morph.Tag]]).children or nil
    local rendered = h(
      new_tag.name --[[@as string]],
      new_tag.attributes,
      self:reconcile(old_children, new_tag.children)
    )
    -- Identity is a value: a hex id minted on mount and copied along matches.
    -- It lives on the app-side node (the graph the next diff sees); the
    -- wrapper mirrors it for the probe.
    local stamp = (old_type == 'tag') and (old_tree --[[@as morph.Tag]]).stamp or nil
    if not stamp then stamp = self:_mint_stamp() end
    new_tag.stamp = stamp
    rendered.stamp = stamp
    return rendered
  end

  -- Components are the only remaining node type.
  return self:reconcile_component(old_tree, new_tree --[[@as morph.Tag]])
end

--- Reconcile arrays of nodes by matching old to new on identity keys (node
--- type, component function, explicit key attribute). This is where the
--- "diffing" magic happens for lists.
--- @param old_nodes morph.Node[]?
--- @param new_nodes morph.Node[]?
--- @return morph.Node[]
function Reconciler:reconcile_array(old_nodes, new_nodes)
  --- Compute an identity key for a node, used to match old/new nodes during reconciliation.
  --- Includes the node type, component function (if any), and explicit key attribute.
  --- For primitive types without explicit keys, uses index to distinguish positions.
  --- @param node morph.Node
  --- @param index integer fallback key if no explicit key
  --- @return string
  local function node_kind_key(node, index)
    local t = tree_kind(node)
    if t == 'nil' or t == 'boolean' or t == 'string' or t == 'number' then
      return t .. '-' .. tostring(index)
    elseif t == 'array' then
      return 'array-' .. tostring(index)
    elseif t == 'tag' then
      local tag = node --[[@as morph.Tag]]
      return 'tag-' .. tostring(tag.name) .. '-' .. tostring(tag.attributes.key or index)
    elseif t == 'component' then
      local tag = node --[[@as morph.Tag]]
      return 'component-' .. tostring(tag.name) .. '-' .. tostring(tag.attributes.key or index)
    end
    error 'unreachable'
  end

  --- @type morph.Node[]
  old_nodes = old_nodes or {}
  --- @type morph.Node[]
  new_nodes = new_nodes or {}

  -- Build key -> node map for old nodes (React-style reconciliation)
  -- This is O(n) and much faster than Levenshtein O(n²) for large lists
  local old_by_key = {}
  for i = 1, table.maxn(old_nodes) do
    local node = old_nodes[i]
    if node ~= nil then
      local key = node_kind_key(node --[[@as morph.Node]], i)
      old_by_key[key] = node
    end
  end

  -- Scan new list, reusing nodes by key or mounting new ones
  local result = {} --- @type morph.Node[]
  for i = 1, table.maxn(new_nodes) do repeat
    local new_node = new_nodes[i]
    if new_node == nil then do break end end

    local key = node_kind_key(new_node --[[@as morph.Node]], i)
    local old_node = old_by_key[key]

    if old_node then
      -- Key match: update existing node
      table.insert(result, self:reconcile(old_node, new_node))
      old_by_key[key] = nil -- Mark as used
    else
      -- No key match: mount new node
      table.insert(result, self:reconcile(nil, new_node))
    end
  until true end

  -- Unmount any old nodes that weren't reused
  for _, old_node in pairs(old_by_key) do
    self:reconcile(old_node, nil)
  end

  return result
end

--- Reconcile a component node (mount, update, or reuse existing context).
--- @param old_tree morph.Tree
--- @param new_tag morph.Tag
function Reconciler:reconcile_component(old_tree, new_tag)
  local Component = new_tag.name --[[@as morph.Component<unknown, unknown>]]

  -- Try to reuse existing context from old tree
  local ctx --- @type morph.Ctx<unknown, unknown>?
  local old_type = tree_kind(old_tree)
  if old_type == 'component' then
    local old_tag = old_tree --[[@as morph.Tag]]
    -- Only reuse context when the component function is the same
    if old_tag.name == Component then
      ctx = old_tag.ctx
    else
      -- Component function changed: unmount old, mount fresh
      self:_unmount_tree(old_tree)
    end
  end

  if ctx then
    ctx.phase = 'update'
  else
    local props = new_tag.attributes --[[@as unknown]]
    ctx = Ctx.new(self.document.bufnr, self.document, props, nil, new_tag.children)
  end

  -- Set the name before calling Component so ctx.name is populated if it
  -- throws. A self-naming component (ctx.name = 'X') overrides this.
  --- @diagnostic disable-next-line: need-check-nil
  if ctx.name == '' then ctx.name = debug.getinfo(Component, 'n').name or '<anonymous>' end

  -- Update props/children and wire the callbacks; the closures are stable for
  -- the mount's lifetime.
  ctx.props = new_tag.attributes
  ctx.children = new_tag.children
  ctx.on_change = function() self:schedule_rerender() end
  ctx._register_after_render_callback = function(cb)
    table.insert(self.after_render_callbacks, cb)
  end

  -- Render the component
  new_tag.ctx = ctx
  table.insert(self.trace, ctx)
  local ok, rendered_children = pcall(Component, ctx)
  if not ok then
    table.remove(self.trace)
    error(RenderError.new(tostring(rendered_children), ctx.name, ctx.phase, self:_trace_names()), 0)
  end

  -- ErrorBoundary: catch descendant render errors, show fallback instead of crashing
  local result
  if Component == Morph.ErrorBoundary then
    local reconciled, res =
      pcall(self.reconcile, self, ctx.prev_rendered_children, rendered_children)
    if not reconciled then
      local state = ctx.state --[[@as morph.ErrorBoundaryState]]
      state.has_error = true
      local is_render_error = getmetatable(res) == RenderError
      -- The short-circuits below only read RenderError fields after the
      -- metatable check proved the shape; the cast records that for the
      -- analyzer, which cannot narrow through getmetatable.
      local render_error = res --[[@as morph.RenderError]]
      state.error = {
        message = ((is_render_error) and {render_error.message} or {tostring(res)})[1],
        component_name = ((is_render_error) and {render_error.component_name} or {''})[1],
        phase = ((is_render_error) and {render_error.phase} or {''})[1],
        render_trace = ((is_render_error) and {render_error.render_trace} or {self:_trace_names()})[1],
      }
      rendered_children = ctx:build_error_fallback()
      result = self:reconcile(ctx.prev_rendered_children, rendered_children)
    else
      result = res
    end
  else
    result = self:reconcile(ctx.prev_rendered_children, rendered_children)
  end

  ctx.prev_rendered_children = rendered_children
  table.remove(self.trace)

  -- Move past 'mount' right after the first render: Ctx:update no-ops while
  -- the phase is still 'mount' (to avoid stack overflows).
  ctx.phase = 'update'

  return result
end

--- Perform a full re-render of the component tree. A rerender asked for
--- while one runs waits for it, and then runs once. A render can run the event
--- loop, e.g. a component that calls vim.wait, and a render that started in
--- the middle of it would reconcile against the tree the first one has not
--- finished, so each would mount its own copy of the new components, and the
--- first one's copies would never unmount.
function Reconciler:rerender()
  -- Stale rerenders (e.g. a vim.schedule'd on_change from before an unmount)
  -- are dropped once the document is no longer mounted.
  if not self.mounted then return end
  if self.rendering then
    self.render_again = true
    return
  end

  -- A render takes the live text as its new baseline, so an edit that waits
  -- for TextChanged must be judged first. An example is a macro that types
  -- and then presses a key that renders: the text would otherwise be lost, or
  -- undo would miss it. The edit's on_change can unmount the document.
  self.document:_flush_edits()
  if not self.mounted then return end

  self.rendering = true
  local ok, err = pcall(function()
    repeat
      self.render_again = false
      local simplified_tree = self:reconcile(self.old_tree, self.tree)
      self.old_tree = self.tree
      self.document:render(simplified_tree)
      self:_run_after_render_callbacks()
    until not (self.render_again and self.mounted)
  end)
  self.rendering = false
  if not ok then error(err, 0) end
end

--- MaxWait debounce: at most one rerender per debounce_ms while updates
--- arrive, plus a trailing render once they stop. A pending timer makes the
--- call a no-op, because Ctx:update already set state before calling us;
--- otherwise schedule a timer for the time left until the next allowed slot.
function Reconciler:schedule_rerender()
  -- A zero debounce renders synchronously; only positive values rate-limit.
  if self.debounce_ms <= 0 then
    self:rerender()
    return
  end

  if ((function(__nvl_value) if __nvl_value == nil then return nil end return __nvl_value:is_active() end)(self.debounce_timer)) then return end

  -- Elapsed time past a full window still waits one window: the trailing
  -- render keeps its spacing rather than firing the instant work arrives.
  local ms_since_last_invoke = vim.uv.now() - self.last_invoke_time
  local delay
  if ms_since_last_invoke >= self.debounce_ms then
    delay = self.debounce_ms
  else
    delay = self.debounce_ms - ms_since_last_invoke
  end

  self.debounce_timer = vim.defer_fn(function()
    self.debounce_timer = nil
    self.last_invoke_time = vim.uv.now()
    self:rerender()
  end, delay)
end

--- Terminal teardown: fires all unmount phases and frees every resource of
--- this mount (the unmount autocmd and Morph:unmount both call it). Leaves
--- buffer content as-is. Idempotent, because buffer deletion and an explicit
--- unmount can both run it.
function Reconciler:teardown()
  if not self.mounted then return end
  self.mounted = false

  if vim.api.nvim_buf_is_valid(self.document.bufnr) then
    vim.b[self.document.bufnr]._morph_mounted = nil
  end

  local timer = self.debounce_timer
  if timer then
    timer:stop()
    timer:close()
    self.debounce_timer = nil
  end

  self:reconcile(self.old_tree, nil)
  -- Drain after-render callbacks registered during the unmount phase (no
  -- rerender follows to drain them).
  self:_run_after_render_callbacks()

  -- Remove the unmount autocmd, then hand the buffer-side resources (cleanup
  -- hooks, keymaps, namespace, watcher, probe, diff state) back to Morph.
  --- @diagnostic disable-next-line: param-type-mismatch
  vim.api.nvim_del_autocmd(self.unmount_autocmd_id)
  self.document:_release_mount_resources()
  self.old_tree = nil
end

--------------------------------------------------------------------------------
-- PART IV -- TEXT GENERATION
--------------------------------------------------------------------------------
-- From reconciled tree to buffer bytes: the diff algorithm, the generator that
-- flattens a tree into lines while caching each tag's text for the guard, and
-- the patcher that writes the difference with minimal edits.

--------------------------------------------------------------------------------
-- Interlude: The Levenshtein Diff
--------------------------------------------------------------------------------
-- The minimal edit sequence between two lists. patch_lines is the only
-- consumer (lines, then characters within a changed line).

--- @alias morph.LevenshteinChangeAdd<T> { kind: 'add', item: T, index: integer }
--- @alias morph.LevenshteinChangeDelete<T> { kind: 'delete', item: T, index: integer }
--- @alias morph.LevenshteinChangeChange<T> { kind: 'change', from: T, to: T, index: integer }
--- @alias morph.LevenshteinChange<T> morph.LevenshteinChangeAdd<T> | morph.LevenshteinChangeDelete<T> | morph.LevenshteinChangeChange<T>

--- @class morph.LevenshteinOpts<T>
--- @field from T[]
--- @field to T[]
--- @field are_any_equal? boolean
--- @field cost? morph.LevenshteinCost<T>

--- @class morph.LevenshteinCost<T>
--- @field of_add? integer
--- @field of_delete? integer
--- @field of_change? fun(a: T, b: T, ai: integer, bi: integer): integer

--- Compute the minimal edit sequence to transform `from` into `to`.
--- @generic T
--- @param opts morph.LevenshteinOpts<T>
--- @return morph.LevenshteinChange<T>[]
local function levenshtein(opts)
  local are_any_equal = (function(__nvl_value1) if __nvl_value1 == nil then return (true) end return __nvl_value1 end)(opts.are_any_equal)
  local cost_of_add = (function(__nvl_value1) if __nvl_value1 == nil then return nil end return __nvl_value1.of_add end)(opts.cost) or 1
  local cost_of_delete = (function(__nvl_value1) if __nvl_value1 == nil then return nil end return __nvl_value1.of_delete end)(opts.cost) or 1
  local cost_of_change = (function(__nvl_value1) if __nvl_value1 == nil then return nil end return __nvl_value1.of_change end)(opts.cost) or function() return 1 end

  local from, to = opts.from, opts.to
  local m, n = table.maxn(from), table.maxn(to)

  -- Each cell dp[i][j] is the minimum cost to transform from[1..i] into
  -- to[1..j].
  local dp = {} --- @type table<integer, table<integer, integer>>
  for i = 0, m do
    dp[i] = { [0] = i * cost_of_delete }
  end
  local first_row = assert(dp[0])
  for j = 1, n do
    first_row[j] = j * cost_of_add
  end
  for i = 1, m do
    local row, above = assert(dp[i]), assert(dp[i - 1])
    for j = 1, n do
      local a, b = from[i], to[j]
      if are_any_equal and a == b then
        row[j] = assert(above[j - 1])
      else
        row[j] = math.min(
          assert(above[j]) + cost_of_delete,
          assert(row[j - 1]) + cost_of_add,
          -- A list may hold nils, which `T` does not say.
          assert(above[j - 1]) + cost_of_change(a --[[@as T]], b --[[@as T]], i, j)
        )
      end
    end
  end

  -- Backtrack to extract the changes. Verify which operation actually reached
  -- each cell (prev_cell + operation_cost == current_cell) rather than
  -- comparing the cell values, since variable costs make a cheaper path
  -- invisible in the values alone. Ties prefer delete > add > change, so
  -- removing 'b' from ['a','b'] deletes it rather than substituting it.
  local changes = {} --- @type morph.LevenshteinChange<T>[]
  local i, j = m, n

  while i > 0 or j > 0 do
    local row, above = assert(dp[i]), dp[i - 1]
    local current = assert(row[j])
    local can_delete = above ~= nil and assert(above[j]) + cost_of_delete == current
    local can_add = j > 0 and assert(row[j - 1]) + cost_of_add == current
    local can_diag = false
    if above and j > 0 then
      local a, b = from[i], to[j]
      local change_cost =
        ((are_any_equal and a == b) and {0} or {cost_of_change(a --[[@as T]], b --[[@as T]], i, j)})[1]
      can_diag = assert(above[j - 1]) + change_cost == current
    end

    -- Choose operation with priority: delete > add > diagonal (change/keep)
    if can_delete then
      table.insert(changes, { kind = 'delete', item = from[i] --[[@as T]], index = i })
      i = i - (1)
    elseif can_add then
      table.insert(changes, { kind = 'add', item = to[j] --[[@as T]], index = i + 1 })
      j = j - (1)
    elseif can_diag then
      if not are_any_equal or from[i] ~= to[j] then
        table.insert(
          changes,
          { kind = 'change', from = from[i] --[[@as T]], to = to[j] --[[@as T]], index = i }
        )
      end
      i, j = i - 1, j - 1
    else
      -- This should never happen with a valid DP table
      error('levenshtein backtrack: no valid operation found at (' .. i .. ',' .. j .. ')')
    end
  end

  return changes
end

--------------------------------------------------------------------------------
-- From Tree to Lines
--------------------------------------------------------------------------------
-- markup_to_lines flattens a tree into buffer lines, caching every tag's text
-- (curr_text) along the way -- the snapshot the guard later decides with.

--- Convert a tree to an array of lines, optionally calling on_tag for each tag.
--- This is the core "rendering" logic that flattens the tree into text.
--- @param opts { tree: morph.Tree, readonly_default?: boolean, on_tag?: fun(tag: morph.Tag, start0: morph.Pos00, stop0: morph.Pos00) }
--- @return string[]
function Morph.markup_to_lines(opts)
  local lines = {} --- @type string[]
  local line_buffers = {} --- @type string[][]
  local curr_line1, curr_col1 = 1, 1 -- 1-based position tracking

  -- Stack of text accumulators - each tag tracks its own text content
  -- so we can cache it for on_change handlers later
  local text_accumulators = {} --- @type { text: string[] }[]

  -- Stack of tags currently being rendered. A tag records its enclosing tag
  -- as `parent`, so the guard can later ask whether a changed editable tag
  -- sits inside a changed readonly one (content question, no positions).
  local tag_stack = {} --- @type morph.Tag[]

  --- @param s string
  local function emit_text(s)
    local buf = line_buffers[curr_line1]
    if not buf then
      buf = {}
      line_buffers[curr_line1] = buf
    end
    table.insert(buf, s)
    curr_col1 = curr_col1 + (#s)
    -- Append to all active accumulators (for nested tags)
    for _, acc in ipairs(text_accumulators) do
      table.insert(acc.text, s)
    end
  end

  local function emit_newline()
    curr_line1 = curr_line1 + (1)
    curr_col1 = 1
    for _, acc in ipairs(text_accumulators) do
      table.insert(acc.text, '\n')
    end
  end

  --- @param node morph.Tree
  --- @param parent_readonly? boolean
  local function visit(node, parent_readonly)
    local node_type = tree_kind(node)

    if node_type == 'string' then
      -- Readonly text needs extmarks of its own, or the guard could not see an
      -- edit to it. So a readonly string gets an implicit text tag, both at the
      -- top level of a locked render and under a readonly parent, where the
      -- guard must see the parent's OWN text change even when an editable tag
      -- inside it also changed (a write spanning that tag's edge). An editable
      -- string gets no tag: its text belongs to whatever surrounds it, and a
      -- tag of its own would sit next to the editable tags beside it, so an
      -- edit at that edge would have two tags competing for it.
      local wrap = parent_readonly
      local enclosing = tag_stack[#tag_stack]
      if wrap and not ((enclosing ~= nil or nil) and enclosing.literal) then
        local lit = h('text', {}, node)
        lit.literal = true
        return visit(lit, parent_readonly)
      end
      -- Split on newlines and emit each part. The fast path matters: trees
      -- like big tables emit one single-line string per cell, and vim.split
      -- spins up a gsplit closure plus segment bookkeeping for every one of
      -- them. A plain find skips all of that when there is nothing to split.
      local s = node --[[@as string]]
      if not s:find('\n', 1, true) then
        emit_text(s)
      else
        local parts = vim.split(s, '\n')
        for i, part in ipairs(parts) do
          if i > 1 then emit_newline() end
          emit_text(part)
        end
      end
    elseif node_type == 'number' then
      -- Numbers render as their string form and share the string path's
      -- implicit-tag treatment; a stringified number holds no newline, so the
      -- delegation below never reaches the split path.
      return visit(tostring(node --[[@as number]]), parent_readonly)
    elseif node_type == 'array' then
      local nodes = node --[[@as morph.Node[] ]]
      for i = 1, table.maxn(nodes) do
        local child = nodes[i]
        if child ~= nil then visit(child, parent_readonly) end
      end
    elseif node_type == 'tag' then
      local tag = node --[[@as morph.Tag]]
      table.insert(text_accumulators, { text = {} })

      -- A readonly tag locks its entire subtree: every element inside
      -- inherits the flag, so the guard reverts edits anywhere in the locked
      -- region (resolve_readonly owns the 3-state semantics).
      tag.readonly = resolve_readonly(tag, parent_readonly)

      tag.parent = tag_stack[#tag_stack]
      tag_stack[#tag_stack + 1] = tag

      local start0 = Pos00.new(curr_line1 - 1, curr_col1 - 1)
      visit(tag.children, tag.readonly)
      local stop0 = Pos00.new(curr_line1 - 1, curr_col1 - 1)

      tag_stack[#tag_stack] = nil

      -- Cache the rendered text on the tag: the guard decides what changed
      -- by comparing live content against this expectation.
      local acc = assert(table.remove(text_accumulators))
      tag.curr_text = table.concat(acc.text)

      if opts.on_tag then opts.on_tag(tag, start0, stop0) end
    elseif node_type == 'component' then
      local tag = node --[[@as morph.Tag]]
      local Component = tag.name --[[@as morph.Component<unknown, unknown>]]
      local ctx = Ctx.new(nil, nil, tag.attributes, nil, tag.children)

      local start0 = Pos00.new(curr_line1 - 1, curr_col1 - 1)
      -- A component tag's own readonly attribute gates its output tree; tags
      -- inside the component can still override with their own attribute.
      local component_readonly = resolve_readonly(tag, parent_readonly)
      visit(Component(ctx), component_readonly)
      local stop0 = Pos00.new(curr_line1 - 1, curr_col1 - 1)

      -- Immediately unmount (this is stateless rendering)
      ctx.phase = 'unmount'
      Component(ctx)

      if opts.on_tag then opts.on_tag(tag, start0, stop0) end
    end
    -- nil/boolean nodes produce no output
  end

  visit(opts.tree, opts.readonly_default)

  -- Finalize: concatenate line buffers into final lines table.
  -- table.concat is O(n) and single-allocation in LuaJIT.
  for i = 1, curr_line1 do
    local buf = line_buffers[i]
    lines[i] = ((buf) and {table.concat(buf)} or {''})[1]
  end

  return lines
end

--- Convert a tree to a single string (convenience wrapper).
--- @param opts { tree: morph.Tree }
--- @return string
function Morph.markup_to_string(opts) return table.concat(Morph.markup_to_lines(opts), '\n') end

--------------------------------------------------------------------------------
-- Reading the Difference / Writing the Difference
--------------------------------------------------------------------------------
-- changed_rows finds which lines differ between the render's snapshot and the
-- live buffer, so the guard re-reads only the tags there. patch_lines writes a
-- computed difference with minimal buffer edits.

--- Trim the common prefix/suffix lines from two line arrays: the changed
--- region both consumers work on. patch_lines writes that region;
--- changed_rows reads it. The region is old[prefix+1..#old_lines-suffix]
--- rewritten as new[prefix+1..#new_lines-suffix] (1-based, inclusive).
--- @param old_lines string[]
--- @param new_lines string[]
--- @return integer prefix Common leading lines (the region's 0-based top row)
--- @return integer suffix Common trailing lines
local function trim_common_edges(old_lines, new_lines)
  local n, m = #old_lines, #new_lines
  local prefix = 0
  while prefix < n and prefix < m and old_lines[prefix + 1] == new_lines[prefix + 1] do
    prefix = prefix + (1)
  end
  local suffix = 0
  while
    suffix < n - prefix
    and suffix < m - prefix
    and old_lines[n - suffix] == new_lines[m - suffix]
  do
    suffix = suffix + (1)
  end
  return prefix, suffix
end

--- The trimmed middle both diff consumers feed their DP: the slice of `lines`
--- between the common prefix and suffix, i.e. what trim_common_edges leaves.
--- @param lines string[]
--- @param prefix integer
--- @param suffix integer
--- @return string[]
local function middle_lines(lines, prefix, suffix)
  local out = {}
  for i = prefix + 1, #lines - suffix do
    out[#out + 1] = lines[i]
  end
  return out
end

--- The rows whose tags the guard must re-read after an edit: the lines that
--- differ between the render's snapshot and the live buffer, widened at both
--- ends to reach every extmark the edit could have moved. Re-reading every tag
--- instead costs too much on large documents (see benches/change_pipeline.lua).
---
--- The widening follows extmark behaviour. A delete moves the marks of removed
--- lines up to the row below the deletion, and a tag that started above it may
--- have owned those lines, so the top moves up by the net removed lines (the
--- extmark query matches by start position). The bottom is not clamped to the
--- buffer, because an append moves marks one row past the last line.
--- @param old_lines string[] The render's line snapshot
--- @param new_lines string[] The live buffer lines
--- @return integer? top0 nil when the arrays are identical
--- @return integer? bottom0
function Morph.changed_rows(old_lines, new_lines)
  local n, m = #old_lines, #new_lines
  local prefix, suffix = trim_common_edges(old_lines, new_lines)
  local region_old, region_new = n - suffix - prefix, m - suffix - prefix
  if region_old == 0 and region_new == 0 then return nil, nil end

  local removed = math.max(0, region_old - region_new)
  local top0 = math.max(0, prefix - removed)
  local bottom0 = m - suffix
  if region_old == region_new and suffix > 0 then bottom0 = bottom0 - (1) end
  -- Deleting every line leaves one empty line and moves all marks past it. When
  -- the old text ended in a blank line, the trim takes the two for the same one.
  if m == 1 and new_lines[1] == '' then bottom0 = 1 end
  return top0, bottom0
end

--- Apply minimal edits to transform buffer content from old_lines to new_lines.
--- Uses a two-stage strategy:
---   1. (O(1)) If line count delta >30% on a large buffer (>500 lines), skip
---      diffing entirely and do a full buffer replace.
---   2. (O(n)) Trim common prefix/suffix lines, then run Levenshtein on the
---      (much smaller) middle section for character-precise edits.
--- @param bufnr integer
--- @param old_lines string[]?
--- @param new_lines string[]
--- @param opts? { first?: boolean } first: this is the render that replaces the
---   buffer's initial scaffolding, so the view is restored afterwards.
function Morph.patch_lines(bufnr, old_lines, new_lines, opts)
  -- bufwinid() does not read 0 as the current buffer, so an unresolved 0
  -- would silently switch off the first-render view guard below.
  if bufnr == 0 then bufnr = vim.api.nvim_get_current_buf() end
  old_lines = old_lines or vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)

  local max_lines = math.max(#old_lines, #new_lines)

  -- Stage 1 (O(1)): check if the line count changed enough that
  -- Levenshtein would be wasteful - if so, do a full buffer replace.
  if max_lines > 500 then
    local len_delta = math.abs(#old_lines - #new_lines) / max_lines
    if len_delta > 0.3 then
      local view = vim.fn.winsaveview()
      vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, new_lines)
      vim.fn.winrestview(view)
      return
    end
  end

  -- Trim common prefix/suffix lines so Levenshtein only sees the changed
  -- middle. A one-line insertion deep in a 1000-line list would otherwise
  -- balloon its O(n^2) cost; most tree-view edits are localised.
  local prefix, suffix = trim_common_edges(old_lines, new_lines)

  --- @type morph.LevenshteinChange<string>[]
  local line_changes = levenshtein {
    from = middle_lines(old_lines, prefix, suffix),
    to = middle_lines(new_lines, prefix, suffix),
  }

  -- A write that inserts above the cursor leaves the cursor at the end of the
  -- inserted block, and nvim scrolls to keep the cursor visible. Between
  -- renders that is exactly right -- the cursor should stay on the text it was
  -- on -- but the first render has no such text to stay on: whatever the buffer
  -- held is scaffolding the render is about to replace, so following it parks
  -- the cursor (and the viewport) at the bottom of the document just rendered.
  --
  -- The guard is deliberately narrow. It applies to the first render only, and
  -- even then only puts the viewport back when the writes actually pushed the
  -- cursor out of the range that was on screen. A cursor that merely moved
  -- within the visible window is left exactly where nvim put it, so short
  -- documents and ordinary first renders keep their normal cursor placement.
  local visible_top, visible_bottom = nil, nil
  if ((opts ~= nil or nil) and opts.first) and vim.fn.bufwinid(bufnr) == vim.api.nvim_get_current_win() then
    local view = vim.fn.winsaveview()
    visible_top = view.topline
    visible_bottom = view.topline + vim.api.nvim_win_get_height(0) - 1
  end

  for _, change in ipairs(line_changes) do
    local line0 = prefix + change.index - 1

    if change.kind == 'add' then
      --- @cast change morph.LevenshteinChangeAdd<string>
      vim.api.nvim_buf_set_lines(bufnr, line0, line0, true, { change.item })
    elseif change.kind == 'delete' then
      --- @cast change morph.LevenshteinChangeDelete<string>
      vim.api.nvim_buf_set_lines(bufnr, line0, line0 + 1, true, {})
    elseif change.kind == 'change' then
      --- @cast change morph.LevenshteinChangeChange<string>
      -- For changed lines, do character-level diffing for minimal edits
      local char_changes = levenshtein {
        from = vim.split(change.from, ''),
        to = vim.split(change.to, ''),
      }

      for _, char_change in ipairs(char_changes) do
        local col0 = char_change.index - 1
        if char_change.kind == 'add' then
          --- @cast char_change morph.LevenshteinChangeAdd<string>
          vim.api.nvim_buf_set_text(bufnr, line0, col0, line0, col0, { char_change.item })
        elseif char_change.kind == 'delete' then
          --- @cast char_change morph.LevenshteinChangeDelete<string>
          vim.api.nvim_buf_set_text(bufnr, line0, col0, line0, col0 + 1, {})
        elseif char_change.kind == 'change' then
          --- @cast char_change morph.LevenshteinChangeChange<string>
          vim.api.nvim_buf_set_text(bufnr, line0, col0, line0, col0 + 1, { char_change.to })
        end
      end
    end
  end

  -- Put the scroll back only if the writes pushed the cursor outside the range
  -- that was visible before them. The cursor is then returned to the line it
  -- started on, but its column is left alone: only the line was ever at issue,
  -- and a restore that also rewrote the column would move the cursor on
  -- documents that never scrolled at all. Restoring the whole saved view is not
  -- an option -- it would undo a cursor that legitimately moved within the
  -- window, which is the behaviour ordinary renders depend on.
  if not visible_top or not visible_bottom then return end
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  if row >= visible_top and row <= visible_bottom then return end
  vim.api.nvim_win_set_cursor(0, { visible_top, col })
  local view = vim.fn.winsaveview()
  vim.fn.winrestview { topline = visible_top, leftcol = view.leftcol }
end

--------------------------------------------------------------------------------
-- PART V -- THE MORPH INSTANCE
--------------------------------------------------------------------------------
-- One Morph per buffer, owning its text, extmarks, keymaps, and undo
-- interception. Provides render (static markup), mount (component lifecycle),
-- the element queries, and keypress dispatch.

--------------------------------------------------------------------------------
-- Shared Helpers
--------------------------------------------------------------------------------
-- Keymap constants and the two helpers Morph's methods share: the
-- innermost-first element sort and the buffer-keymap restore.

-- Keymap modes paired with the tag attributes that hold their handlers. One
-- table instead of two index-linked arrays, which could desynchronize.
local KEYMAP_MODES = {
  { mode = 'i', attr = 'imap' },
  { mode = 'n', attr = 'nmap' },
  { mode = 'v', attr = 'vmap' },
  { mode = 'x', attr = 'xmap' },
  { mode = 'o', attr = 'omap' },
}

--- Sort element records (tables with an `extmark` field) innermost first:
--- smallest span before larger containing spans; ties broken by extmark id.
--- @param list { extmark: morph.Extmark }[]
local function sort_innermost_first(list)
  table.sort(list, function(a, b)
    local ea, eb = a.extmark, b.extmark
    if ea.start == eb.start and ea.stop == eb.stop then return ea.id < eb.id end
    return ea.start >= eb.start and ea.stop <= eb.stop
  end)
end

--- @private
--- Clear all buffer-local keymaps, then restore the pre-morph snapshot. Shared
--- by render (before each pass) and teardown, so a live buffer never keeps
--- stale morph-installed keymaps.
--- @param self morph.Morph
local function restore_buffer_keymaps(self)
  for _, keymap in ipairs(KEYMAP_MODES) do
    for _, map in ipairs(vim.api.nvim_buf_get_keymap(self.bufnr, keymap.mode)) do
      local opts = { buffer = self.bufnr } --[[@as vim.keymap.del.Opts]]
      --- @diagnostic disable-next-line: param-type-mismatch
      pcall(vim.keymap.del, keymap.mode, map.lhs, opts)
    end
    for _, map in pairs(self.original_keymaps[keymap.mode] or {}) do
      -- Wrap mapset in nvim_buf_call to ensure buffer-local maps are restored
      -- to self.bufnr, regardless of which buffer is currently focused
      vim.api.nvim_buf_call(self.bufnr, function() vim.fn.mapset(map) end)
    end
  end
end

--------------------------------------------------------------------------------
-- Constructor
--------------------------------------------------------------------------------
-- Morph.new binds the instance to a buffer: namespace, keymap snapshot, the
-- diff-state shell, and the buffer-deletion cleanup.

-- emmylua reads a bare `readonly` in `@field` as a modifier, so the key is quoted.

--- `readonly` locks every tag that has no explicit readonly attribute, so
--- tags can carve editable holes with readonly = false. Undo/redo is then
--- region-aware: traversal keys route through a hidden probe buffer and govern
--- only the editable regions, while app chrome renders stay independent of
--- history.
---
--- `nowait` sets that option on the mapping of every key handler, so a handler
--- for `d` runs at once even when a global mapping, such as `ds`, starts with
--- its key. It waits only when the app also handles `ds`. Defaults to true.
--- @class (exact) morph.NewOpts
--- @field ["readonly"] boolean?
--- @field nowait? boolean

--- Create a new Morph instance bound to a buffer.
--- @param bufnr integer? Buffer number (nil or 0 means current buffer)
--- @param opts? morph.NewOpts
--- @return morph.Morph
function Morph.new(bufnr, opts)
  local init_opts = opts or {}
  if bufnr == nil or bufnr == 0 then bufnr = vim.api.nvim_get_current_buf() end

  -- Each buffer gets its own namespace for extmarks
  local buffer_vars = assert(vim.b[bufnr])
  local ns = buffer_vars._renderer_ns --[[@as integer?]]
  if ns == nil then
    ns = vim.api.nvim_create_namespace('morph:' .. tostring(bufnr))
    buffer_vars._renderer_ns = ns
  end

  local self = setmetatable({
    bufnr = bufnr,
    ns = ns,
    -- Renderer-level readonly default: when true, every tag without an
    -- explicit readonly attribute is locked (readonly = false carves holes).
    readonly_default = init_opts.readonly,
    nowait = init_opts.nowait ~= false,
    -- nil means "no snapshot is proven current": the first render fetches.
    changedtick = nil,
    changing = false,
    textlock = false,
    -- The rows the last judged burst re-read (test/debug introspection).
    _last_changed_rows = nil,
    probe = nil,
    _probe_cmdline_autocmd = nil,
    original_keymaps = {},
    text_content = { lines = { '' }, tags_to_extmark_ids = {}, extmark_ids_to_tag = {} },
    cleanup_hooks = {},
    buf_watcher = nil, -- Created lazily in _ensure_buf_watcher()
    reconciler = nil, -- Created by mount()
  } --[[@as morph.Morph]], Morph)

  -- Snapshot all buffer-local keymaps so we can restore them before each render
  for _, keymap in ipairs(KEYMAP_MODES) do
    self.original_keymaps[keymap.mode] = {}
    for _, map in ipairs(vim.api.nvim_buf_get_keymap(bufnr, keymap.mode)) do
      self.original_keymaps[keymap.mode][assert(map.lhs)] = map
    end
  end

  -- Clean up when buffer is deleted
  local cleanup_autocmd = vim.api.nvim_create_autocmd({ 'BufDelete', 'BufUnload', 'BufWipeout' }, {
    buffer = self.bufnr,
    callback = function()
      -- Delete the probe buffer too: it is per-instance state, and a
      -- render-only instance has no mount teardown to do it.
      self:_teardown_probe()
      for _, cleanup in ipairs(self.cleanup_hooks) do
        cleanup()
      end
    end,
  })
  table.insert(self.cleanup_hooks, function() vim.api.nvim_del_autocmd(cleanup_autocmd) end)

  return self
end

--------------------------------------------------------------------------------
-- Render
--------------------------------------------------------------------------------
-- One pass: flatten the tree, patch the delta, place extmarks under the
-- seam-gravity rules, refresh probe bookkeeping, and reinstall keymaps.

--- An extmark queued for creation after the buffer text is patched.
--- @alias morph.PendingExtmark { tag: morph.Tag, start: morph.Pos00, stop: morph.Pos00, opts: vim.api.keyset.set_extmark }

--- Set the boundary gravity of editable spans that touch. At a seam between
--- two adjacent editable spans a keystroke must land in exactly one: an
--- editable span's start yields forward when another editable span ends there
--- (holding the seam to the left), except a zero-width span, which never
--- yields its start (typing at an empty hole must enter the hole).
---
--- An editable span's end instead holds when a zero-width editable span starts
--- there: the hole's bytes must go only to the hole, and a riding left end
--- would balloon over them (the probe's writeback would then erase the hole).
--- @param pending_extmarks morph.PendingExtmark[]
local function apply_boundary_gravity(pending_extmarks)
  local editable_stop_keys = {}
  local editable_zero_start_keys = {}
  for _, pending in ipairs(pending_extmarks) do
    if not pending.tag.readonly then
      editable_stop_keys[tostring(pending.stop)] = true
      if pending.start == pending.stop then
        editable_zero_start_keys[tostring(pending.start)] = true
      end
    end
  end
  for _, pending in ipairs(pending_extmarks) do
    local zero_width = pending.start == pending.stop
    if
      not pending.tag.readonly
      and not zero_width
      and editable_stop_keys[tostring(pending.start)]
    then
      pending.opts = vim.tbl_extend('force', pending.opts, { right_gravity = true })
    end
    if
      not pending.tag.readonly
      and not zero_width -- a zero-width span's stop is its own start, not a neighbor's
      and editable_zero_start_keys[tostring(pending.stop)]
    then
      pending.opts = vim.tbl_extend('force', pending.opts, { end_right_gravity = false })
    end
  end
end

--- Render static markup to the buffer.
--- This is a "one-shot" render - no lifecycle, no state, just text + extmarks.
--- @param tree morph.Tree
function Morph:render(tree)
  self.last_tree = tree
  -- Guard: buffer may have been deleted while render was scheduled
  if not vim.api.nvim_buf_is_valid(self.bufnr) then return end

  -- Buffer may not be ready during startup; see when_buffer_ready.
  if not is_buffer_api_ready(self.bufnr) then
    when_buffer_ready(self.bufnr, function() self:render(tree) end)
    return
  end

  -- Ensure buffer watcher is created (for on_change handlers)
  self:_ensure_buf_watcher()

  -- We need to collect extmarks during tree traversal, but can't create them
  -- until after the buffer text is updated (extmarks need valid positions)
  local pending_extmarks = {} --- @type morph.PendingExtmark[]
  -- Every resolved-editable tag, in render order: the probe's regions.
  local probe_regions = {} --- @type morph.Tag[]
  -- Every key that some tag handles, in every mode.
  local handled_keys = {} --- @type { mode: string, lhs: string }[]

  -- Clear all buffer-local keymaps, then restore originals
  restore_buffer_keymaps(self)

  -- Traverse the tree, collecting text lines and extmark info
  local lines = Morph.markup_to_lines {
    tree = tree,
    readonly_default = self.readonly_default,
    on_tag = function(tag, start, stop)
      if tag.name ~= 'text' then return end

      -- Every resolved-editable tag is an undo region. Entries snapshot the
      -- whole region set, so a nested editable tag neither splits undo steps
      -- nor disagrees with the region embedding it on replay.
      if not tag.readonly then table.insert(probe_regions, tag) end

      -- Convert hl attribute to extmark highlight
      if type(tag.attributes.hl) == 'string' then
        tag.attributes.extmark = tag.attributes.extmark or {}
        tag.attributes.extmark.hl_group = tag.attributes.extmark.hl_group or tag.attributes.hl
      end

      local extmark_opts = tag.attributes.extmark or {}
      if tag.readonly then
        -- Locked spans reject boundary inserts: inverted gravity (start
        -- yields forward, end holds) lands a typed edge character in the
        -- adjacent hole, not inside the lock.
        extmark_opts = vim.tbl_extend('force', extmark_opts, {
          right_gravity = true,
          end_right_gravity = false,
        })
      end

      table.insert(pending_extmarks, {
        tag = tag,
        start = start,
        stop = stop,
        opts = extmark_opts,
      })

      for _, keymap in ipairs(KEYMAP_MODES) do
        for lhs, _ in pairs(tag.attributes[keymap.attr] or {}) do
          table.insert(handled_keys, { mode = keymap.mode, lhs = lhs })
        end
      end
    end,
  }

  -- Neovim tries the newest mapping first, and `nowait` runs a complete match
  -- as soon as it is found. Shorter keys go in first, so that `ds` is found
  -- before `d` and `d` waits for it.
  table.sort(handled_keys, function(a, b) return #a.lhs < #b.lhs end)
  for _, key in ipairs(handled_keys) do
    local mode, lhs = key.mode, key.lhs
    vim.keymap.set(mode, lhs, function()
      local result = self:_dispatch_keypress(mode, lhs)

      -- '' swallows the keypress; normal mode needs the g@ no-op trick.
      if result == '' and mode ~= 'i' then
        vim.go.operatorfunc = 'v:lua.MorphOpFuncNoop'
        return 'g@ '
      end
      return result
    end, {
      buffer = self.bufnr,
      expr = true,
      nowait = self.nowait,
      replace_keycodes = true,
    } --[[@as vim.keymap.set.Opts]])
  end

  -- Buffers always have one line, so an empty tree yields { '' }.
  if #lines == 0 then lines = { '' } end

  -- Reuse the last render's snapshot as the diff base only while the buffer
  -- still matches it. changedtick is the proof: every write (ours, a user's,
  -- undo, the probe) bumps it, so a match means text_content.lines is still
  -- the live text and patch_lines need not fetch it again.
  local diff_base = nil
  if self.changedtick == vim.b[self.bufnr].changedtick then diff_base = self.text_content.lines end

  -- Update buffer text with minimal edits
  self.text_content = { lines = lines, tags_to_extmark_ids = {}, extmark_ids_to_tag = {} }

  -- The first render replaces whatever scaffolding the buffer started with, so
  -- there is no text for the cursor to legitimately follow; see patch_lines.
  local first_render = self.changedtick == nil

  -- Clear extmarks BEFORE patching to avoid Neovim's auto-deletion overhead
  -- when lines with extmarks are deleted by patch_lines
  vim.api.nvim_buf_clear_namespace(self.bufnr, self.ns, 0, -1)

  self.changing = true
  -- A nil base makes patch_lines read the live buffer; a recorded base is the
  -- snapshot the tick proved current, so the fetch is skipped.
  Morph.patch_lines(self.bufnr, diff_base, lines, { first = first_render })
  self.changing = false
  self.changedtick = vim.b[self.bufnr].changedtick

  apply_boundary_gravity(pending_extmarks)

  -- Create extmarks for the new tree
  for _, pending in ipairs(pending_extmarks) do
    local extmark = Extmark.new(self.bufnr, self.ns, pending.start, pending.stop, pending.opts)
    self.text_content.extmark_ids_to_tag[extmark.id] = pending.tag
    self.text_content.tags_to_extmark_ids[pending.tag] = extmark.id
  end
  -- First pending_extmark is the outermost <text> node (DFS order).
  -- If it spans the full buffer, it's the top-level tag.
  local first = pending_extmarks[1]
  local rendered_end = Pos00.new(#lines - 1, #(lines[#lines] or ''))
  if ((first ~= nil or nil) and first.start[1]) == 0 and first.start[2] == 0 and first.stop == rendered_end then
    self.text_content.top_level_tag = first.tag
  end

  -- Sync the probe with this render's editable regions. Its content and undo
  -- tree persist across renders; only the tag/id bookkeeping is refreshed,
  -- since a render mints brand-new extmarks. No holes means native undo.
  self:_sync_probe(probe_regions)

  -- Re-arm traversal interception: unmount's cleanup deletes the autocmd, so
  -- a remount must re-install it (the installer is idempotent).
  self:_install_probe_cmdline()

  -- Install the probe's traversal mappings after the keymap wipe above, which
  -- is also what removes them on a later fully-unlocked render.
  if self.probe then self:_install_probe_keymaps() end
end

--------------------------------------------------------------------------------
-- Mount and Unmount
--------------------------------------------------------------------------------
-- mount() hands a tree to a Reconciler for full lifecycle; unmount() tears it
-- down and _release_mount_resources() frees the buffer-side state.

--- Mount a component tree with full lifecycle management.
--- Components can have state, respond to updates, and run cleanup on unmount.
--- @class (exact) morph.MountOpts
--- @field debounce_ms? integer Milliseconds to debounce rerenders; 0 renders synchronously.

--- @param tree morph.Tree
--- @param opts? morph.MountOpts
function Morph:mount(tree, opts)
  opts = opts or {}
  local debounce_ms = opts.debounce_ms or (((vim.env.NVIM_TEST) and {0} or {16})[1])
  if vim.b[self.bufnr]._morph_mounted then
    error('Morph:mount() can only be called once per buffer', 0)
  end

  -- May not be ready during startup; re-entering mount preserves opts.
  if not is_buffer_api_ready(self.bufnr) then
    when_buffer_ready(self.bufnr, function() self:mount(tree, opts) end)
    return
  end

  -- Ensure buffer watcher is created (for on_change handlers)
  self:_ensure_buf_watcher()

  vim.b[self.bufnr]._morph_mounted = true

  -- Mount-scoped state (trace, after-render queue, debounce timer, the mounted
  -- tree) lives on a Reconciler; Morph keeps buffers, extmarks, and keymaps.
  self.reconciler = Reconciler.new(self, tree, { debounce_ms = debounce_ms })
  self.reconciler:start()
end

--- Unmount the component tree, firing all unmount phases. Leaves buffer
--- content as-is. After unmounting, the same buffer/instance can be re-mounted.
--- Idempotent: calling when already unmounted is a no-op.
function Morph:unmount()
  if self.reconciler then self.reconciler:teardown() end
end

--- @private
--- Free the buffer-side resources a mounted document holds: cleanup hooks,
--- keymaps, the extmark namespace, the watcher, the probe, and the diff state.
--- Reconciler:teardown calls this after the lifecycle phases. Content stays.
function Morph:_release_mount_resources()
  for _, cleanup in ipairs(self.cleanup_hooks) do
    cleanup()
  end
  self.cleanup_hooks = {}

  -- Restore pre-morph keymaps and clear morph extmarks. Content text stays.
  if vim.api.nvim_buf_is_valid(self.bufnr) then
    restore_buffer_keymaps(self)
    vim.api.nvim_buf_clear_namespace(self.bufnr, self.ns, 0, -1)
  end

  -- Reset instance state for re-mountability.
  self.buf_watcher = nil
  self.changedtick = nil
  -- The probe buffer is per-mount state; leaving it loaded would leak a hidden
  -- buffer and its undo tree every mount/unmount cycle.
  self:_teardown_probe()
  self.text_content = { lines = {}, tags_to_extmark_ids = {}, extmark_ids_to_tag = {} }
end

--------------------------------------------------------------------------------
-- Element Queries
--------------------------------------------------------------------------------
-- get_elements_at(pos) and get_element_by_id(id) map buffer positions back to
-- elements, innermost first; position_intersects_extmark corrects nvim's
-- over-inclusive extmark ranges.

--- Check if a position truly intersects an extmark (Neovim's API is over-inclusive).
--- @param pos morph.Pos00
--- @param extmark morph.Extmark
--- @param mode? string
--- @return boolean
local function position_intersects_extmark(pos, extmark, mode)
  local start, stop = extmark.start, extmark.stop

  -- Zero-width extmarks at cursor position are considered intersecting
  if pos == start and pos == stop then return true end

  -- Check row bounds
  if pos[1] < start[1] or pos[1] > stop[1] then return false end

  -- Check column bounds on start row
  if pos[1] == start[1] and pos[2] < start[2] then return false end

  -- Check column bounds on stop row
  if pos[1] == stop[1] then
    -- An element ending in a newline strands the cursor on the following
    -- empty line, where it has nowhere else to be; treat it as inside.
    if pos[2] == 0 and stop[2] == 0 then
      local line = vim.api.nvim_buf_get_lines(extmark.bufnr, pos[1], pos[1] + 1, true)[1] or ''
      if #line == 0 then return true end
    end

    -- In insert mode the cursor is "thin" (between characters), so we include
    -- the position if it's <= stop (cursor can sit "on" the boundary)
    -- In normal mode the cursor is "wide" (occupies a character), so we only
    -- include if strictly < stop
    if mode == 'i' then
      if pos[2] > stop[2] then return false end
    else
      if pos[2] >= stop[2] then return false end
    end
  end

  return true
end

--- Find all elements that contain the given position, sorted innermost to outermost.
--- @param pos [integer, integer]|morph.Pos00 0-based position
--- @param mode string? Vim mode ('i', 'n', etc.) - affects cursor width semantics
--- @return morph.Element[]
function Morph:get_elements_at(pos, mode)
  pos = Pos00.new(pos[1], pos[2])
  mode = (mode or vim.api.nvim_get_mode().mode):sub(1, 1)

  -- Get candidate extmarks and convert to elements
  local candidates = Extmark._get_in_range(self.bufnr, self.ns, pos, pos)

  local elements = {} --- @type morph.Element[]
  for _, extmark in ipairs(candidates) do
    local tag = self.text_content.extmark_ids_to_tag[extmark.id]
    if tag and position_intersects_extmark(pos, extmark, mode) then
      table.insert(elements, vim.tbl_extend('force', {}, tag, { extmark = extmark }))
    end
  end

  -- Sort innermost (smallest) to outermost (largest)
  sort_innermost_first(elements)

  return elements
end

--- Find an element by its id attribute.
--- @param id string
--- @return morph.Element?
function Morph:get_element_by_id(id)
  for tag, extmark_id in pairs(self.text_content.tags_to_extmark_ids) do
    if tag.attributes.id == id then
      local extmark = assert(Extmark.by_id(self.bufnr, self.ns, extmark_id))
      return vim.tbl_extend('force', {}, tag, { extmark = extmark }) --[[@as morph.Element]]
    end
  end
end

--------------------------------------------------------------------------------
-- Keypress Dispatch
--------------------------------------------------------------------------------
-- Element handlers (imap/nmap/vmap/xmap/omap) receive keypresses innermost
-- first; returning '' swallows the key, routed through the no-op operator
-- below because normal mode lacks an empty-rhs trick.

-- The no-op operator behind the normal-mode swallow: render's expr mappings
-- return 'g@ ' with this as operatorfunc, and the operator-pending no-op
-- consumes the key. Only the operatorfunc assignment happens per keypress.
-- Every copy of morph can share the name, because each defines the same no-op.
--- @diagnostic disable-next-line: shared-name
function _G.MorphOpFuncNoop() end

--- @private
--- Handle a keypress by dispatching to element handlers (innermost first).
--- Returns the key to execute, or '' to swallow the keypress.
--- @param mode string
--- @param lhs string
--- @return string?
function Morph:_dispatch_keypress(mode, lhs)
  local cursor = vim.api.nvim_win_get_cursor(0)
  local pos0 = { cursor[1] - 1, cursor[2] } --- @type [integer, integer]

  local elements = self:get_elements_at(pos0)
  if #elements == 0 then return lhs end

  -- Dispatch to handlers, bubbling up until one handles it
  local should_cancel = false
  for _, elem in ipairs(elements) do local __nvl_break = false repeat
    --- @type unknown
    local handler = vim.tbl_get(elem.attributes, mode .. 'map', lhs)
    if not vim.is_callable(handler) then do break end end

    --- @cast handler fun(event: table): string?
    local event = { tag = elem, mode = mode, lhs = lhs, bubble_up = true }
    local result = handler(event)

    if result == '' then
      -- Handler wants to cancel, but let event bubble in case parent handles it
      should_cancel = true
      if not event.bubble_up then do __nvl_break = true break end end
    else
      return result
    end
  until true if __nvl_break then break end end

  return ((should_cancel) and {''} or {lhs})[1]
end

--------------------------------------------------------------------------------
-- PART VI -- CHANGE HANDLING
--------------------------------------------------------------------------------
-- User edits arrive through the watcher, and the guard decides what was aimed
-- at an editable region and what violated the tree.

--------------------------------------------------------------------------------
-- The Buffer Watcher
--------------------------------------------------------------------------------
-- The watcher counts user edits as they stream through nvim_buf_attach's
-- on_bytes (excluding morph's own render writes) and reports the burst once
-- TextChanged says the buffer is stable. Detection only: it reads no event
-- coordinates; the guard finds the changed rows by comparing its own line
-- snapshot with the live lines (see changed_rows).

--- @class morph.BufWatcher
--- @field pending_edits integer User on_bytes events captured while morph was
---   not rendering, still unprocessed. Fast typing batches several into one
---   TextChanged window, judged together when it closes. Doubles as the
---   change-in-flight flag (cursor movements inside a burst belong to the
---   change, not to navigation).
--- @field cursor_sample? [integer, integer] Last settled cursor position (win_get_cursor
---   format), the pre-edit snapshot for readonly reverts. Sampled on genuine
---   navigation, never on a change in flight.
--- @field text_changed_autocmd_id integer
--- @field cursor_moved_autocmd_id integer
--- @field flush fun() Report the edits so far now, instead of at TextChanged
--- @field cleanup fun() Remove the watcher

--- Create a buffer watcher that calls `callback` once per burst of user edits
--- (the on_bytes events between TextChanged windows) after the buffer is
--- stable. A burst need not mean the content changed (type-and-delete diffs to
--- nothing); the consumer decides against its own baseline.
--- @param bufnr integer
--- @param is_rendering fun(): boolean Whether morph is mid-render (its own writes)
--- @param callback fun() Called once per closed user-edit burst, no payload
--- @return morph.BufWatcher
local function create_buf_watcher(bufnr, is_rendering, callback)
  -- Guard: buffer API must be ready for nvim_buf_attach to work
  if not is_buffer_api_ready(bufnr) then
    error(
      'morph.nvim: Cannot create buffer watcher - buffer not yet loaded. '
        .. 'Buffer must be loaded before mounting.',
      0
    )
  end

  local watcher = { pending_edits = 0 }

  -- Count on_bytes events but judge nothing yet; only events from while morph
  -- is not rendering count as user edits, since policing morph's own writes
  -- would revert the app's legitimate re-render.
  -- NOTE: must NOT return true -- a true return from a Lua nvim_buf_listen
  -- callback DETACHES the listener (nil continues), the opposite of the C
  -- API's Boolean.
  local attach_ok = vim.api.nvim_buf_attach(bufnr, false, {
    on_bytes = function(...)
      if is_rendering() then return end
      do local __nvl_object1 = watcher; __nvl_object1.pending_edits = __nvl_object1.pending_edits + (1) end
    end,
  })

  -- Safety check: attach may fail for other reasons
  if not attach_ok then
    error(
      'morph.nvim: Failed to attach buffer change detection. '
        .. 'on_change handlers will not work.',
      0
    )
  end

  function watcher.flush()
    if watcher.pending_edits == 0 then
      -- No change, or the window held only morph's own render writes
      -- (already accounted for); policing that would revert a legitimate
      -- re-render. Mixed windows still run -- the diff reads what came out.
      return
    end
    watcher.pending_edits = 0
    -- One TextChanged window is the unit of user action; the count's only
    -- job was to prove a user edit happened.
    callback()
  end

  -- Report the closed burst once TextChanged says the buffer is stable.
  watcher.text_changed_autocmd_id = vim.api.nvim_create_autocmd(
    { 'TextChanged', 'TextChangedI', 'TextChangedP' },
    { buffer = bufnr, callback = function() watcher.flush() end }
  )

  -- Track the settled cursor for readonly reverts' pre-edit snapshot: by the
  -- time TextChanged fires, nvim has already clamped the cursor, so the
  -- original is unrecoverable. Skip movements caused by a change in flight
  -- (morph's own patch, a pending edit's adjustment); sample the rest.
  watcher.cursor_moved_autocmd_id = vim.api.nvim_create_autocmd({ 'CursorMoved', 'CursorMovedI' }, {
    buffer = bufnr,
    callback = function()
      if is_rendering() then return end
      -- Keep the pre-edit sample while a user edit is pending.
      if watcher.pending_edits > 0 then return end
      watcher.cursor_sample = vim.api.nvim_win_get_cursor(0)
    end,
  })

  function watcher.cleanup()
    vim.api.nvim_del_autocmd(watcher.text_changed_autocmd_id)
    vim.api.nvim_del_autocmd(watcher.cursor_moved_autocmd_id)
  end

  return watcher
end

--- @private
--- Lazily create the buffer watcher and register its cleanup hook.
function Morph:_ensure_buf_watcher()
  if self.buf_watcher then return end

  self.buf_watcher = create_buf_watcher(
    self.bufnr,
    function() return self.changing end,
    -- Called once per closed burst; the guard then reads the live lines and
    -- judges the tags on the changed rows (see changed_rows).
    function() self:_on_bytes_burst() end
  )
  table.insert(self.cleanup_hooks, self.buf_watcher.cleanup)
end

--- @private
--- Judge an edit that still waits for TextChanged.
function Morph:_flush_edits()
  if self.buf_watcher then self.buf_watcher.flush() end
end

--------------------------------------------------------------------------------
-- The Guard
--------------------------------------------------------------------------------
-- Polices text changes: reverts edits that touched locked text or landed
-- outside the tree (flash + full-tree restore), attributes accepted edits to
-- the editable tags that own them, and fires their on_change handlers.
-- Each tag's text is whatever sits between its two extmarks. A tag whose text
-- differs from tag.curr_text (what was last rendered or accepted) changed: a
-- changed readonly tag means revert, and a changed editable tag gets on_change.
-- text_content.lines (the render's line snapshot) only narrows which rows to
-- re-read (see changed_rows), and watcher.cursor_sample is the pre-edit
-- cursor a revert restores.

--- @private
--- Revert an edit that violated the tree: flash the touched regions, then let
--- the normal render pipeline rebuild every span from scratch (surgical repair
--- would fight extmark mark-adjustment). Runs on a scheduler tick, so it never
--- mutates the buffer mid-handler.
--- @param violated morph.TagChange[] Changed readonly tags whose extmarks get
---   flashed; empty when the edit landed outside every span.
function Morph:_revert_violation(violated)
  for _, m in ipairs(violated) do
    self:_flash_readonly(m.extmark.start, m.extmark.stop)
  end
  -- Restore the pre-edit cursor: nvim has already adjusted (and clamped) the
  -- live position by handler time.
  local restore_cursor = (function(__nvl_value1) if __nvl_value1 == nil then return nil end return __nvl_value1.cursor_sample end)(self.buf_watcher) or nil
  local function restore()
    if not restore_cursor then return end
    local win = vim.fn.bufwinid(self.bufnr)
    if win ~= -1 then pcall(vim.api.nvim_win_set_cursor, win, restore_cursor) end
  end
  vim.schedule(function()
    -- Render now rather than through the debounce, because the reverted text
    -- and its extmarks must come back before the next redraw. An example is
    -- an <Img /> placeholder, which disappears while its line is deleted.
    if self.reconciler then
      self.reconciler:rerender()
    elseif self.last_tree then
      self:render(self.last_tree)
    end
    restore()
  end)
end

--- @private
--- Flash a readonly region that just got reverted. Best effort: hl
--- signature variations across nvim versions must never break the guard.
--- @param start morph.Pos00
--- @param stop morph.Pos00
function Morph:_flash_readonly(start, stop)
  pcall(function()
    --- @type { range: function }
    local hl = vim.hl or vim.highlight
    local ns = vim.api.nvim_create_namespace('morph_flash_' .. self.bufnr)
    hl.range(self.bufnr, ns, 'Search', { start[1], start[2] }, { stop[1], stop[2] }, {
      timeout = 300,
    })
  end)
end

--- True when `inner` descends from `outer`, walking the parent links recorded
--- at render time.
--- @param inner morph.Tag
--- @param outer morph.Tag
--- @return boolean
local function is_inside(inner, outer)
  local tag = inner.parent
  while tag do
    if tag == outer then return true end
    tag = tag.parent
  end
  return false
end

--- True when some readonly tag's content changed and no changed editable tag
--- sits inside it. This is the whole guard: nesting, not position. A hole's own
--- edit explains every readonly ancestor whose growth it caused, but never an
--- editable tag it is not part of -- which is how a write over the hole's edge
--- is caught (the chrome literal is a readonly sibling with no changed editable
--- child). Example:
---
---   `Name: [x]`
---   0000000000
---   0123456789
---   A="Name: [" readonly  B="x" editable  C="]" readonly
---
---   write [5,8)->'Y'  ->  A's content changed (it lost " ["); B is not
---   inside A (sibling) -> violation. ciw on B alone leaves A unchanged ->
---   accepted.
--- @param editable morph.TagChange[]
--- @param locked morph.TagChange[]
--- @return boolean
local function readonly_violated(editable, locked)
  for _, suspect in ipairs(locked) do
    local explained = false
    for _, hole in ipairs(editable) do
      if is_inside(hole.tag, suspect.tag) then
        explained = true
        break
      end
    end
    if not explained then return true end
  end
  return false
end

--- Fire one tag's on_change with the standard event shape and return the
--- (handler-mutable) event, nil when the tag has no handler. Callers hold
--- `self.textlock` across a batch of these via _with_textlock.
--- @param tag morph.Tag
--- @param text string
--- @return table? event
local function fire_tag_on_change(tag, text)
  local on_change = tag.attributes.on_change
  if not vim.is_callable(on_change) then return nil end
  local event = { text = text, bubble_up = true }
  --- @diagnostic disable-next-line: need-check-nil
  on_change(event)
  return event
end

--- @private
--- Judge one TextChanged burst -- the unit of user action, since fast typing
--- batches several edits into one window and all are already applied when it
--- fires. The guard re-reads the tags on the changed rows once: collect the
--- changed tags, decide (a readonly change that no editable descendant
--- explains reverts the whole tree), accept (advance each tag's curr_text and
--- the line snapshot), then dispatch the edits to on_change.
function Morph:_on_bytes_burst()
  -- The watcher already drops morph's own writes at capture; this also
  -- deflects a re-entrant call during a render. Deferring is sound: the diff
  -- base stands, so the next drain re-diffs and still contains this burst.
  if self.changing then return end

  local lines = vim.api.nvim_buf_get_lines(self.bufnr, 0, -1, false)
  local top0, bottom0 = Morph.changed_rows(self.text_content.lines, lines)
  -- No changed rows means content identical to the snapshot: type-and-delete
  -- bursts land here and correctly police nothing.
  if not top0 then return end

  -- The rows that judged this burst, for tests and debugging.
  self._last_changed_rows = { top0, bottom0 }

  -- A non-nil top0 guarantees a real bottom0; the checker cannot narrow
  -- multi-returns, so cast it.
  local editable, locked = self:_collect_changed_tags(top0, bottom0 --[[@as integer]])

  -- A changed readonly tag with no changed editable descendant is a
  -- violation (the edit touched locked text that no hole's edit explains).
  -- No baseline commit: the revert restores the standing snapshot, so the
  -- next drain's diff comes back empty.
  if readonly_violated(editable, locked) then
    self:_revert_violation(locked)
    return
  end

  -- No tag changed: the edit landed outside every span. The tree is the whole
  -- document, so locked apps revert that too.
  if #editable == 0 and self.readonly_default then
    self:_revert_violation {}
    return
  end

  -- Accept: advance every changed tag's expectation to its live content
  -- (editable so dispatch announces it, locked so the next burst does not
  -- re-read it as a violation), and move the diff base to the live lines.
  for _, list in ipairs { editable, locked } do
    for _, m in ipairs(list) do
      m.tag.curr_text = m.text
    end
  end
  self.text_content.lines = lines
  -- The guard just read these exact lines, so the rerender it triggers can
  -- reuse them as its diff base instead of fetching the buffer again.
  self.changedtick = vim.b[self.bufnr].changedtick

  -- Keep probe entries in step with main entries, before on_change fires.
  if self.probe then self.probe:mirror(undotree(self.bufnr).seq_cur) end

  -- A changed editable tag owns the edit: fire its on_change innermost first.
  -- The textlock defers handler-triggered re-renders, and the captured tag
  -- stays the right target even if an earlier handler updated app state.
  if #editable > 0 then
    sort_innermost_first(editable)
    self:_with_textlock(function()
      for _, m in ipairs(editable) do
        local event = fire_tag_on_change(m.tag, m.text)
        if event and not event.bubble_up then break end
      end
    end)
    -- The accepted edit's cursor move was gated out of the snapshot; refresh
    -- it so the next revert restores here.
    if self.buf_watcher and vim.fn.bufwinid(self.bufnr) ~= -1 then
      self.buf_watcher.cursor_sample = vim.api.nvim_win_get_cursor(0)
    end
    return
  end

  -- Classic apps have no locked tree: the whole buffer is the top-level tag's
  -- content, so hand the change to its on_change.
  local top = self.text_content.top_level_tag
  if not (top and vim.is_callable(top.attributes.on_change)) then return end
  local content = table.concat(lines, '\n')
  if top.curr_text == content then return end
  top.curr_text = content
  self:_with_textlock(function() fire_tag_on_change(top, content) end)
end

--- @private
--- Collect the tags whose text between their extmarks differs from what was
--- last rendered or accepted. Every changed tag overlaps the changed rows, so
--- querying those rows returns every candidate plus harmless neighbours;
--- comparing the live text against `curr_text` is the whole change test.
--- @param top0 integer
--- @param bottom0 integer
--- @return morph.TagChange[] editable
--- @return morph.TagChange[] locked
function Morph:_collect_changed_tags(top0, bottom0)
  local editable = {} --- @type morph.TagChange[]
  local locked = {} --- @type morph.TagChange[]
  local last_row = vim.api.nvim_buf_line_count(self.bufnr) - 1
  if top0 > last_row then return editable, locked end
  -- The bottom row may sit past the buffer end (a delete moves marks there),
  -- but the line read must stay in bounds.
  local bottom_line = vim.api.nvim_buf_get_lines(
    self.bufnr,
    math.min(bottom0, last_row),
    math.min(bottom0 + 1, last_row + 1),
    true
  )[1]
    or ''

  local raw = vim.api.nvim_buf_get_extmarks(
    self.bufnr,
    self.ns,
    { top0, 0 },
    { bottom0, #bottom_line },
    { details = true, overlap = true }
  )
  for _, ext in ipairs(raw) do repeat
    local tag = self.text_content.extmark_ids_to_tag[ext[1]]
    if not tag then do break end end

    local extmark = Extmark._from_raw(self.bufnr, ext[1], ext[2], ext[3], ext[4])
    local new_text = extmark:_text()
    if tag.curr_text ~= new_text then
      local mismatch = { extmark = extmark, tag = tag, text = new_text }
      table.insert(((tag.readonly) and {locked} or {editable})[1], mismatch)
    end
  until true end
  return editable, locked
end

--------------------------------------------------------------------------------
-- PART VII -- UNDO AND REDO
--------------------------------------------------------------------------------
-- The undo probe: region-scoped undo/redo. Last of the machinery, because it
-- stands on everything before it -- regions come from the generator, writebacks
-- reuse the guard's re-placement, traversal reuses its on_change dispatch.

--------------------------------------------------------------------------------
-- The Undo Probe
--------------------------------------------------------------------------------

-- Principle: Neovim scopes undo per buffer, but the renderer wants it scoped
-- per editable region. A hidden scratch buffer owns an undo tree whose entries
-- correspond to the user's region edits, while the main buffer keeps a full
-- undo tree of chrome renders independent of traversals. A render with two
-- holes, `[aaa]` and `[bbb]`, stores the whole region set as one JSON line
-- (ids minted here; a declared `attributes.id` is used verbatim); typing into
-- either hole rewrites that line, and `u` undoes it, decodes the previous
-- line, and writes the result back into the main buffer's spans.
--
-- Two directions keep the buffers in agreement. The mirror copies the accepted
-- main edit into the probe, opening or joining a probe entry so probe entries
-- track main entries. The replay moves the probe's undo pointer (never the
-- main buffer's) and copies every region's text back, so an app chrome render
-- between `u` and `<C-r>` changes only the main tree and leaves the probe's
-- redo tip intact.
--
-- The probe keeps all regions in a single JSON line (id -> text) rather than
-- one line per region: that drops per-region extmark bookkeeping at the cost
-- of rewriting the line on every edit. Identity is resolved per render in sync
-- (declared id > stamp while the tip still matches > render order for static
-- renders > mint), so adding, removing, reordering, or swapping regions is a
-- plain id-set diff -- new ids enter at birth, orphaned ids go inert, and no
-- structural change needs a rebuild.

--- @class morph.probe.Region
--- @field tag morph.Tag
--- @field id string The region's identity in stored entries: the declared
---   `attributes.id`, or a minted id.
--- @field declared? string The tag's own `attributes.id`. It differs from `id`
---   once the region has been locked and unlocked.
--- @field stamp? string The reconciler's hex sequence id for the node chain,
---   matched by the next render's resolution.

--- @class morph.Probe
--- @field bufnr integer The hidden probe buffer
--- @field regions morph.probe.Region[] Region records, in render order.
--- @field private birth {[string]: string} Per-id birth text: the deepest state
---   undo reaches for a region whose id has no recorded entry.
--- @field private id_seq integer Counter for minted region ids
--- @field last_main_seq integer Main `seq_cur` as of the last mirror/replay
--- @field entry_open boolean Whether the probe tip matches the main's current entry
--- @field private _tip_cache? {[string]: string} Last written tip states; see _texts()
local Probe = {}
Probe.__index = Probe

--- The probe buffer's one line: each region's id and text.
--- @alias morph.probe.States {[string]: string}

--- Mint a region id unused by anything the probe knows: ids claimed this sync,
--- every birth entry, and the stored tip -- the latter two keep minted ids off
--- app-declared strings that are only temporarily absent from the region set.
--- @param taken {[string]: boolean} ids already claimed during this sync
--- @param tip {[string]: string} stored tip states
--- @return string
function Probe:_mint(taken, tip)
  local id = 'r' .. self.id_seq
  while taken[id] or self.birth[id] or tip[id] do
    do local __nvl_object = self; __nvl_object.id_seq = __nvl_object.id_seq + (1) end
    id = 'r' .. self.id_seq
  end
  return id
end

--- The region states currently stored in the probe: id -> text. The cache is
--- authoritative between writes: only _write (which refreshes it) and replay's
--- traversal (which clears it) touch the buffer, so reads never re-decode the
--- whole region set.
--- @return {[string]: string}
function Probe:_texts()
  if self._tip_cache then return self._tip_cache end
  -- A fresh buffer holds one empty line (not zero lines); treat both that
  -- and a truly empty read as an empty store.
  local line = vim.api.nvim_buf_get_lines(self.bufnr, 0, 1, false)[1] or ''
  if line == '' then return {} end
  return vim.json.decode(line) --[[@as morph.probe.States]]
end

--- Replace the stored region states, opening a new undo entry or joining the
--- current one. `undojoin` merges into the previous entry, and setting the local
--- 'undolevels' forces a fresh one. The global option would also end the undo
--- step of an insert in progress in the main buffer, on Neovim 0.13 and later.
--- @param states {[string]: string} Region states keyed by region id
--- @param join? boolean Whether to merge into the current probe entry
function Probe:_write(states, join)
  vim.api.nvim_buf_call(self.bufnr, function()
    if join then
      pcall(vim.api.nvim_command, 'undojoin')
    else
      vim.bo[self.bufnr].undolevels = vim.bo[self.bufnr].undolevels
    end
    vim.api.nvim_buf_set_lines(self.bufnr, 0, -1, false, { vim.json.encode(states) })
  end)
  self.entry_open = true
  -- The written states ARE the new tip; keep them so later reads never
  -- decode what we just encoded.
  self._tip_cache = states
end

--- Create the probe buffer and record the initial region set as one entry.
--- `sync` resolves identities from the very first render.
--- @param tags morph.Tag[] Region tags, in render order
--- @return morph.Probe
function Probe.new(tags)
  local bufnr = vim.api.nvim_create_buf(false, true)
  vim.bo[bufnr].buftype = 'nofile'
  vim.bo[bufnr].bufhidden = 'hide'
  vim.bo[bufnr].swapfile = false
  vim.bo[bufnr].buflisted = false

  local self = setmetatable({
    bufnr = bufnr,
    regions = {},
    birth = {},
    id_seq = 0,
    last_main_seq = 0,
    entry_open = false,
  }, Probe)

  -- Resolve identities, then write the mount state. The empty store always
  -- differs, so mirror writes it.
  self:sync(tags)
  -- Without undo levels, the write clears the history, so undo stops here.
  local undolevels = vim.bo[bufnr].undolevels
  vim.bo[bufnr].undolevels = -1
  self:mirror(0)
  vim.bo[bufnr].undolevels = undolevels
  self.entry_open = false
  return self
end

--- Resolve each rendered region's identity and re-point the probe's records.
--- Resolution, in order of authority:
--- 1. A declared `attributes.id` keeps its history from render to render (no
---    content check), so app-side text normalization cannot break history. A
---    region that comes back, such as one that was locked for a while, mints
---    instead: its text may have changed in the meantime, and undoing an old
---    entry would take that change back.
--- 2. A node carrying a reconciler stamp inherits the id recorded for that
---    stamp -- but only while the stored tip still describes the region, which
---    is what makes refills safe (a swap or prepend fails the check and remints
---    instead of inheriting foreign history).
--- 3. A node with no stamp comes from a static render, so it matches by render
---    order under the same tip-equality rule.
--- Anything unresolved mints with its current text as birth. A region that
--- disappears needs no handling -- its history simply stops being referenced.
--- @param tags morph.Tag[] Region tags, in render order
function Probe:sync(tags)
  local tip = self:_texts()
  local id_by_stamp = {} --- @type {[string]: string}
  for _, rec in ipairs(self.regions) do
    if rec.stamp then id_by_stamp[rec.stamp] = rec.id end
  end
  local prev_regions = self.regions
  local id_by_declared = {} --- @type {[string]: string}
  for _, rec in ipairs(prev_regions) do
    if rec.declared then id_by_declared[rec.declared] = rec.id end
  end

  local taken = {} --- @type {[string]: boolean}
  local regions = {} --- @type morph.probe.Region[]
  for i, tag in ipairs(tags) do
    local text = tag.curr_text or ''
    local id
    local declared = tag.attributes.id
    if declared then
      id = id_by_declared[declared]
      if not id and not self.birth[declared] then id = declared end
    elseif tag.stamp then
      local prev_id = id_by_stamp[tag.stamp]
      if prev_id and tip[prev_id] == text then id = prev_id end
    else
      local prev = prev_regions[i]
      if prev and tip[prev.id] == text then id = prev.id end
    end
    if not id then id = self:_mint(taken, tip) end
    taken[id] = true
    -- First sighting of an id records its floor: entries that predate it
    -- leave the region at this text.
    self.birth[id] = self.birth[id] or text
    table.insert(regions, { tag = tag, id = id, declared = declared, stamp = tag.stamp })
  end
  self.regions = regions
end

--- Mirror the accepted main-buffer edit into the probe: open a new probe entry
--- exactly when the main buffer did (its `seq_cur` advanced since the last
--- mirror batch), join otherwise.
--- @param main_seq integer The main buffer's current `seq_cur`
function Probe:mirror(main_seq)
  local fresh = main_seq ~= self.last_main_seq
  local stored = self:_texts()
  local states = {} --- @type {[string]: string}
  local differs = false
  for _, rec in ipairs(self.regions) do
    local text = rec.tag.curr_text or ''
    states[rec.id] = text
    if stored[rec.id] ~= text then differs = true end
  end
  if differs then
    -- First write of a fresh main entry opens a probe entry; later writes of
    -- the same entry join it.
    self:_write(states, self.entry_open and not fresh)
  end
  self.last_main_seq = main_seq
end

--- Run a native undo command in the probe, and return the resulting region
--- states (id -> text).
--- @param command vim.api.keyset.cmd
--- @return {[string]: string}? states nil when the probe did not move
function Probe:replay(command)
  local before = undotree(self.bufnr).seq_cur
  -- Silent, because Neovim's messages would describe this hidden buffer.
  command.mods = { silent = true, emsg_silent = true }
  vim.api.nvim_buf_call(self.bufnr, function()
    -- While an entry is open, a counted `u` only closes it and undoes one step.
    vim.bo[self.bufnr].undolevels = vim.bo[self.bufnr].undolevels
    pcall(vim.api.nvim_cmd, command, {})
  end)
  if undotree(self.bufnr).seq_cur == before then return nil end

  -- The writeback will write the main buffer, so the main tree advances; mark
  -- the probe disconnected from the current main entry so the next user edit
  -- opens a fresh probe entry rather than joining a stale one.
  self.entry_open = false
  -- Undo moved the probe's content out from under the tip cache.
  self._tip_cache = nil
  return self:_texts()
end

--- Ex-commands that move the undo pointer.
local TRAVERSALS = { undo = true, redo = true, earlier = true, later = true }

--- @private
--- Install buffer-local mappings that reroute traversal keys through the probe:
--- `u`/`<C-r>`/`g-`/`g+` move the probe's undo pointer and write region text
--- back rather than traversing the main buffer's chrome-contaminated tree.
--- Called after `restore_buffer_keymaps`, which wipes buffer keymaps each render.
function Morph:_install_probe_keymaps()
  local opts = { buffer = self.bufnr, nowait = true, silent = true } --[[@as vim.keymap.set.Opts]]
  for _, lhs in ipairs { 'u', '<C-r>', 'g-', 'g+' } do
    local keys = vim.keycode(lhs)
    vim.keymap.set(
      'n',
      lhs,
      function()
        self:_probe_traverse { cmd = 'normal', bang = true, args = { vim.v.count1 .. keys } }
      end,
      opts
    )
  end
end

--- @private
--- Intercept the ex-command traversal forms (`:undo`, `:redo`, `:earlier`,
--- `:later`), which cannot be shadowed by buffer-local user commands because
--- Neovim rejects lowercase user command names; a `CmdlineLeave` handler
--- detects the pending command and redirects it before it runs. Parsing goes
--- through `nvim_parse_cmd`, so recognition is by command name and arguments
--- rather than string matching, and a count or range is honored. Installed on
--- the first render and self-gated thereafter; it also gates on whether the
--- current buffer has a live probe.
function Morph:_install_probe_cmdline()
  if self._probe_cmdline_autocmd then return end
  -- The id is the handle: teardown deletes it, so no augroup is needed.
  self._probe_cmdline_autocmd = vim.api.nvim_create_autocmd('CmdlineLeave', {
    callback = function()
      -- Only act while this instance's buffer is current and a probe exists.
      if vim.api.nvim_get_current_buf() ~= self.bufnr or not self.probe then return end
      local ok, parsed = pcall(vim.api.nvim_parse_cmd, vim.fn.getcmdline(), {})
      if not ok or not TRAVERSALS[parsed.cmd] then return end

      -- Neutralize the pending command so Neovim's own traversal never runs
      -- (rewriting the command line shadows the builtin), then run it in the
      -- probe once the command line has closed.
      pcall(vim.fn.setcmdline, 'echo ""')
      vim.schedule(function()
        self:_probe_traverse(parsed --[[@as vim.api.keyset.cmd]])
      end)
    end,
  })
  table.insert(self.cleanup_hooks, function()
    if not self._probe_cmdline_autocmd then return end
    pcall(vim.api.nvim_del_autocmd, self._probe_cmdline_autocmd)
    self._probe_cmdline_autocmd = nil
  end)
end

--- @private
--- Run a native undo command in the probe, and apply the result to the main buffer.
--- Writing a region back also fires its `on_change`, so the app re-syncs state
--- and any chrome embedding the region text re-renders to match.
--- @param command vim.api.keyset.cmd
function Morph:_probe_traverse(command)
  local probe = self.probe
  if not probe then return end
  local states = probe:replay(command)
  if not states then return end

  -- Determine which regions actually changed, then apply them under `changing`
  -- so the guard treats the write as morph's own render.
  local changed = {} --- @type { tag: morph.Tag, text: string }[]
  for _, rec in ipairs(probe.regions) do
    local extmark = self:_region_extmark(rec.tag)
    -- Entries that predate a region's id have nothing to say about it; the id's
    -- birth text is the deepest state undo reaches for the region.
    local target = states[rec.id] or probe.birth[rec.id]
    if extmark and target and extmark:_text() ~= target then
      table.insert(changed, { tag = rec.tag, text = target })
    end
  end
  if #changed == 0 then return end

  self.changing = true
  for _, change in ipairs(changed) do
    local extmark = self:_region_extmark(change.tag)
    -- An earlier write in this batch may have restored this region's text
    -- already: a containing region's snapshot embeds its children's text, so
    -- once the child is written the parent matches too. Writing anyway would
    -- drag the contained region's marks to the parent's start.
    if not extmark or extmark:_text() ~= change.text then
      self:_write_region_text(change.tag, change.text)
    end
  end
  self.changing = false

  -- Fire the changed regions' on_change so app state (and any chrome that
  -- embeds the region text) re-syncs with the reverted content.
  self:_with_textlock(function()
    for _, change in ipairs(changed) do
      fire_tag_on_change(change.tag, change.text)
    end
  end)
end

--- @private
--- Hold `self.textlock` across `fn` so handler-triggered re-renders defer
--- instead of mutating extmark spans mid-dispatch (see fire_tag_on_change).
--- @param fn fun()
function Morph:_with_textlock(fn)
  local prev_textlock = self.textlock
  self.textlock = true
  fn()
  self.textlock = prev_textlock
end

--- @private
--- The live extmark for a region tag, if the tag is still part of the render.
--- @param tag morph.Tag
--- @return morph.Extmark?
function Morph:_region_extmark(tag)
  local id = self.text_content.tags_to_extmark_ids[tag]
  return id and Extmark.by_id(self.bufnr, self.ns, id)
end

--- @private
--- Replace one region's main-buffer text with `text` and re-place its extmark
--- over the new span. Re-placing keeps the span exact: a replacement collapses
--- the mark to zero width, so the guard would otherwise read an empty span next
--- batch.
--- @param tag morph.Tag
--- @param text string
function Morph:_write_region_text(tag, text)
  local extmark = self:_region_extmark(tag)
  if not extmark then return end
  local lines = vim.split(text, '\n', { plain = true })
  vim.api.nvim_buf_set_text(
    self.bufnr,
    extmark.start[1],
    extmark.start[2],
    extmark.stop[1],
    extmark.stop[2],
    lines
  )
  local end_row = extmark.start[1] + #lines - 1
  local end_col = #assert(lines[#lines])
  if #lines == 1 then end_col = extmark.start[2] + end_col end
  -- Re-place through the shared extmark builder so gravity semantics stay
  -- defined in one place.
  Extmark.new(self.bufnr, self.ns, extmark.start, Pos00.new(end_row, end_col), { id = extmark.id })
  tag.curr_text = text
end

--- @private
--- Delete the probe buffer and drop the reference. Every path that stops using a
--- probe -- disengagement, a structural region-set change, unmount, buffer wipe
--- -- funnels through here, so the hidden buffer and its undo tree never
--- outlive their region set.
function Morph:_teardown_probe()
  if self.probe and vim.api.nvim_buf_is_valid(self.probe.bufnr) then
    vim.api.nvim_buf_delete(self.probe.bufnr, { force = true })
  end
  self.probe = nil
end

--- @private
--- Build or refresh the undo probe after a render (region set in DFS order).
--- Entries are keyed by region id, so every structural change -- add, remove,
--- reorder, swap -- is an id-set diff rather than a rebuild trigger: regions
--- that keep their id keep their history, an unidentifiable region mints a
--- fresh id whose history starts at its current text, and a removed region's
--- history goes inert.
--- @param regions morph.Tag[] Outermost intentional holes, in render order
function Morph:_sync_probe(regions)
  -- A render with no editable tags (fully locked chrome) has nothing
  -- region-scoped to govern, so the probe must not intercept traversal keys
  -- there; native undo is correct.
  if #regions == 0 then
    self:_teardown_probe()
    return
  end

  if not self.probe then
    self.probe = Probe.new(regions)
    return
  end

  -- Fresh tag objects every pass: resolve each region's identity and re-point
  -- the probe's records (a render rebuilds the tree every pass).
  self.probe:sync(regions)
end

--------------------------------------------------------------------------------
-- THE ANNEX -- CLIENTS OF THE PUBLIC API
--------------------------------------------------------------------------------
-- Components and hook helpers built on the public surface user code sees:
-- nothing here reaches into private state, except that Slot asks the document
-- to judge the latest edit first. FloatingWindow depends on Portal and
-- on the hook helpers, so read the hooks first.

--------------------------------------------------------------------------------
-- ErrorBoundary
--------------------------------------------------------------------------------
-- Catches descendant render errors and shows a fallback; reconcile_component
-- (Part III) gives it that special treatment.

--- @class morph.ErrorBoundaryProps
--- @field fallback? morph.Tree|fun(err: morph.RenderError): morph.Tree

--- @class morph.ErrorBoundaryState
--- @field has_error boolean
--- @field error? morph.RenderError

--- React-style error boundary that catches render errors in its children
--- and displays a fallback UI instead of crashing the entire render tree.
--- @param ctx morph.Ctx<morph.ErrorBoundaryProps, morph.ErrorBoundaryState>
--- @return morph.Tree
Morph.ErrorBoundary = function(ctx)
  ctx.name = 'ErrorBoundary'
  if ctx.phase == 'mount' then ctx.state = { has_error = false, error = nil } end
  local state = assert(ctx.state)

  if state.has_error and ctx.phase == 'update' then
    state.has_error = false
    state.error = nil
  end

  if state.has_error then return ctx:build_error_fallback() end

  return ctx.children
end

--------------------------------------------------------------------------------
-- Portal
--------------------------------------------------------------------------------
-- Renders children into a different buffer through an inner document.

--- @class morph.PortalProps
--- @field bufnr integer
--- @field on_buf_create? fun(bufnr: integer, document: morph.Morph)

--- Portal component: Renders children to a different buffer (like React portals)
--- @param ctx morph.Ctx<morph.PortalProps, { document: morph.Morph, update?: fun(children: morph.Tree?) }>
function Morph.Portal(ctx)
  --- Mount the children into `bufnr` through a fresh inner document.
  --- @param bufnr integer
  local function mount_into(bufnr)
    -- Forward the enclosing renderer's options, so that a locked-by-default app
    -- stays locked inside portals, and its keys wait there as they do outside.
    local outer = ctx.document
    local document =
      Morph.new(bufnr, outer and { readonly = outer.readonly_default, nowait = outer.nowait })
    ctx.state = { document = document, update = nil }

    if ctx.props.on_buf_create then ctx.props.on_buf_create(bufnr, document) end

    --- Renders children from state; exposes its ctx:update as ctx.state.update
    --- @param inner morph.Ctx<{}, { children: morph.Tree }>
    local function Content(inner)
      if inner.phase == 'mount' then
        inner.state = { children = inner.children }
        assert(ctx.state).update = function(children) inner:update { children = children } end
      end
      return assert(inner.state).children
    end

    document:mount(h(Content, {}, ctx.children), { debounce_ms = 0 })
  end

  if ctx.phase == 'mount' then
    mount_into(ctx.props.bufnr)
    return nil
  end

  local portal_state = assert(ctx.state)
  if ctx.phase == 'unmount' then
    -- Release the inner document. Content stays in the portal buffer; a fresh
    -- Morph.new(bufnr) + mount is legal on re-mount because unmount cleared the
    -- buffer's mounted flag.
    portal_state.document:unmount()
    return nil
  end

  -- The inner document is bound to the buffer it mounted into, so a new
  -- buffer (e.g. one recreated after a wipe) needs a new document; updating
  -- the old one would render into the old buffer.
  if ctx.props.bufnr ~= portal_state.document.bufnr then
    portal_state.document:unmount()
    mount_into(ctx.props.bufnr)
    return nil
  end

  if portal_state.update then portal_state.update(ctx.children) end
  return nil
end

--------------------------------------------------------------------------------
-- Slot
--------------------------------------------------------------------------------
-- An editable region that stores its own text, so the app does not have to.
-- It is an ordinary component: on_change keeps what the user typed.

--- The new text, or a function from the current text to the new text.
--- @alias morph.SlotChange string|fun(text: string): string

--- What `on_mount` gets, to read and change the slot's text later.
--- @class morph.SlotHandle
--- @field get fun(self: morph.SlotHandle): string
--- @field set fun(self: morph.SlotHandle, change: morph.SlotChange)

--- @class (exact) morph.SlotProps
--- @field readonly? boolean Stops the user's edits, but not `set`.
--- @field initial? string The text of the first render. Later values are ignored.
--- @field on_mount? fun(slot: morph.SlotHandle)

--- @class morph.SlotState
--- @field id string Keeps the slot's undo history when `set` changes its text.
--- @field text string
--- @field pending morph.SlotChange[] Changes from `set` that the next render writes.

--- Distinguishes each Slot instance's element from every other element's id.
local slot_seq = 0

--- An editable region whose text the user and the app share.
--- @param ctx morph.Ctx<morph.SlotProps, morph.SlotState>
--- @return morph.Tree
function Morph.Slot(ctx)
  if ctx.phase == 'unmount' then return nil end

  --- @return string
  local function get()
    local state = assert(ctx.state)
    local text = state.text
    -- What the user types between `set` and the render changes `state.text`, so
    -- a change waits and runs on the text at that time.
    for _, change in ipairs(state.pending) do
      if type(change) == 'function' then
        text = change(text)
      else
        text = change
      end
    end
    return text
  end

  if ctx.phase == 'mount' then
    slot_seq = slot_seq + (1)
    ctx.state = {
      id = 'morph-slot-' .. tostring(slot_seq),
      text = ctx.props.initial or '',
      pending = {},
    }
    if ctx.props.on_mount then
      ctx.props.on_mount {
        get = function()
          if ctx.document then ctx.document:_flush_edits() end
          return get()
        end,
        set = function(_, change)
          if ctx.phase == 'unmount' then return end
          table.insert(assert(ctx.state).pending, change)
          ctx:refresh()
        end,
      }
    end
  end

  local state = assert(ctx.state)
  state.text, state.pending = get(), {}
  return h('text', {
    id = state.id,
    readonly = ctx.props.readonly or false,
    on_change = function(e)
      state.text = e.text
      ctx:refresh()
    end,
  }, state.text)
end

--------------------------------------------------------------------------------
-- Hook Helpers
--------------------------------------------------------------------------------
-- One small, self-contained utility FloatingWindow uses: a mode transition
-- confirmed by autocmd rather than a timer.

--- Transition to target_mode (via stopinsert/startinsert) and call callback
--- once the mode change takes effect, confirmed via ModeChanged autocmd
--- (no timing dependency). If already in target_mode, or target_mode is
--- neither 'n' nor 'i', calls callback immediately. Safety fallback: if
--- ModeChanged never fires, proceeds after 500ms.
--- @param target_mode string  Single-char mode the opener was in
--- @param callback fun()
local function restore_mode_and_wait(target_mode, callback)
  --- @type string
  local current_mode = vim.fn.mode():sub(1, 1)
  -- Only normal and insert have a command that enters them, so any other
  -- target proceeds at once. That check must come before the fallback timer is
  -- armed, or the timer fires the callback a second time 500ms later.
  if current_mode == target_mode or (target_mode ~= 'n' and target_mode ~= 'i') then
    callback()
    return
  end

  local mode_pattern = current_mode .. ':' .. target_mode
  local mode_changed_id
  -- Defer the callback onto a clean event-loop tick so it runs OUTSIDE the
  -- ModeChanged autocmd: a nested action (e.g. on_closed opening another float
  -- that startinserts) would otherwise run while the mode transition is still
  -- on the autocmd stack, and its startinsert would not stick.
  local function schedule_callback() vim.schedule(callback) end
  local fallback_timer = vim.defer_fn(function()
    -- mode_changed_id reads as nil here because the closure may run before the
    -- autocmd below is created; the pcall swallows that (and any close race).
    pcall(vim.api.nvim_del_autocmd, mode_changed_id --[[@as integer]])
    schedule_callback()
  end, 500)

  mode_changed_id = vim.api.nvim_create_autocmd('ModeChanged', {
    pattern = mode_pattern,
    once = true,
    nested = true,
    callback = function()
      fallback_timer:stop()
      pcall(vim.api.nvim_del_autocmd, mode_changed_id --[[@as integer]])
      schedule_callback()
    end,
  })

  if target_mode == 'n' then
    vim.cmd.stopinsert()
  else
    vim.cmd.startinsert()
  end
end

--------------------------------------------------------------------------------
-- FloatingWindow
--------------------------------------------------------------------------------
-- Manages a floating window whose children render through Portal: open and
-- close transitions, focus/cursor/mode restore, and config updates.

--- @class components.FloatingWindowProps
--- @field open boolean
--- @field config vim.api.keyset.win_config | fun(): vim.api.keyset.win_config
--- @field children morph.Tree
--- @field on_win_create? fun(winnr: integer, bufnr: integer, document: morph.Morph)
--- @field on_buf_create? fun(bufnr: integer, document: morph.Morph)
--- @field on_closed? fun()  @ fires exactly once per open→closed transition, after the window
--- is closed and the previous window/cursor/mode have been restored. If the component is
--- unmounted while still open, that unmount IS the transition and on_closed fires there.

--- @class components.FloatingWindowState
--- @field bufnr integer
--- @field winnr integer?
--- @field document morph.Morph?
--- @field autocmd_id integer?
--- @field prev_winnr integer?
--- @field prev_cursor [integer, integer]?
--- @field prev_mode string?
--- @field prev_open boolean
--- @field prev_config? vim.api.keyset.win_config

--- @param ctx morph.Ctx<components.FloatingWindowProps, components.FloatingWindowState>
function Morph.FloatingWindow(ctx)
  local open = ctx.props.open

  if ctx.phase == 'mount' then
    -- Create autocmd to refresh on window resize
    local autocmd_id = vim.api.nvim_create_autocmd('VimResized', {
      callback = vim.schedule_wrap(function() ctx:refresh() end),
    })

    local bufnr = vim.api.nvim_create_buf(false, true)
    ctx.state = {
      bufnr = bufnr,
      winnr = nil,
      document = nil,
      autocmd_id = autocmd_id,
      prev_winnr = nil,
      prev_cursor = nil,
      prev_mode = nil,
      prev_open = false,
      prev_config = nil,
    }
  end

  --- @type components.FloatingWindowState
  local state = assert(ctx.state)
  local config = ctx.props.config
  if type(config) == 'function' then config = config() end
  -- Capture the previous render's values, then store this render's, so the
  -- transition branches below compare against what the user last saw.
  local prev_open, prev_config = state.prev_open, state.prev_config
  state.prev_open, state.prev_config = open, config

  --- Shared open→closed teardown for both the prop-driven close transition and
  --- unmount. Restores the previous window/cursor (if alive), transitioning back
  --- to the captured mode first when the float still holds focus; never steals
  --- focus back. On unmount also tears down the resize autocmd and float buffer.
  --- on_closed fires only for a real transition (prev_open true).
  local function close_transition()
    local is_unmount = ctx.phase == 'unmount'
    local focused = state.winnr ~= nil
      and vim.api.nvim_win_is_valid(state.winnr)
      and vim.api.nvim_get_current_win() == state.winnr
    local prev_winnr = state.prev_winnr
    local prev_cursor = state.prev_cursor
    local prev_mode = state.prev_mode

    --- @param restore_focus boolean
    local function work(restore_focus)
      if is_unmount and state.autocmd_id then pcall(vim.api.nvim_del_autocmd, state.autocmd_id) end
      -- Forget the window before closing it, so the WinClosed watcher sees a
      -- close that morph made and does not report it as the user's.
      local winnr = state.winnr
      state.winnr = nil
      if winnr and vim.api.nvim_win_is_valid(winnr) then vim.api.nvim_win_close(winnr, true) end
      if is_unmount and vim.api.nvim_buf_is_valid(state.bufnr) then
        vim.api.nvim_buf_delete(state.bufnr, { force = true })
      end
      if restore_focus and prev_winnr and vim.api.nvim_win_is_valid(prev_winnr) then
        pcall(vim.api.nvim_set_current_win, prev_winnr)
        if prev_cursor then pcall(vim.api.nvim_win_set_cursor, prev_winnr, prev_cursor) end
      end
      if prev_open and ctx.props.on_closed then ctx.props.on_closed() end
    end

    local function run()
      if focused and prev_mode then
        restore_mode_and_wait(prev_mode, function() work(true) end)
      else
        work(false)
      end
    end

    if is_unmount then
      run()
    else
      ctx:do_after_render(run)
    end
  end

  if ctx.phase == 'update' or ctx.phase == 'mount' then
    --
    -- Buffer:
    --
    if not vim.api.nvim_buf_is_valid(state.bufnr) then
      state.bufnr = vim.api.nvim_create_buf(false, true)
    end

    --
    -- Window transitions:
    --
    -- Window is opening now.
    if not prev_open and open then
      if config.focusable ~= false then
        state.prev_winnr = vim.api.nvim_get_current_win()
        state.prev_cursor = vim.api.nvim_win_get_cursor(state.prev_winnr)
        state.prev_mode = vim.fn.mode():sub(1, 1)
      end

      local enter = config.focusable ~= false
      local winnr = vim.api.nvim_open_win(state.bufnr, enter, config)
      state.winnr = winnr
      -- The user can close the float behind the app's back (:q, or wiping its
      -- buffer). The app still says open, so report the close the way an
      -- app-driven close is reported, and let the app decide what comes next.
      vim.api.nvim_create_autocmd('WinClosed', {
        pattern = tostring(winnr),
        once = true,
        callback = function()
          if state.winnr ~= winnr then return end
          -- Record the float as closed, so a later render that still says open
          -- takes the opening branch and reopens it.
          state.winnr = nil
          state.prev_open = false
          state.prev_winnr, state.prev_cursor, state.prev_mode = nil, nil, nil
          -- on_closed usually re-renders the app. When a wipe closed the float,
          -- this callback runs while the buffer is still being wiped, and a
          -- render from here hangs nvim, so wait until the close has finished.
          if ctx.props.on_closed then vim.schedule(ctx.props.on_closed) end
        end,
      })
      -- Call on_win_create callback if provided
      if ctx.props.on_win_create then
        ctx:do_after_render(function()
          -- document is set by the Portal child's on_buf_create during this
          -- same render, which always precedes do_after_render callbacks.
          local on_win_create = assert(ctx.props.on_win_create)
          on_win_create(
            state.winnr --[[@as integer]],
            state.bufnr,
            state.document --[[@as morph.Morph]]
          )
        end)
      end
    elseif prev_open and not open then
      close_transition()

      state.prev_winnr = nil
      state.prev_cursor = nil
      state.prev_mode = nil

      -- Window stays open; just update its config (skip unchanged configs to avoid UI flicker).
    elseif open then
      if state.winnr and vim.api.nvim_win_is_valid(state.winnr) then
        if not vim.deep_equal(config, prev_config) then
          vim.api.nvim_win_set_config(state.winnr, config)
        end
      end
    end
  end

  if ctx.phase == 'unmount' then close_transition() end

  return h(Morph.Portal, {
    bufnr = state.bufnr,
    --- @param bufnr integer
    --- @param document morph.Morph
    on_buf_create = function(bufnr, document)
      state.document = document
      if ctx.props.on_buf_create then ctx.props.on_buf_create(bufnr, document) end
    end,
  }, ctx.children)
end

--------------------------------------------------------------------------------
-- Img Component
--------------------------------------------------------------------------------

local img = require 'morph.vendor.img'

--- @diagnostic disable-next-line: shared-name
local IMG_OVERLAY_NS = vim.api.nvim_create_namespace 'morph.img'

--- @class morph.ImgProps
--- @field png? string PNG bytes, e.g. from vim.fn.readblob.
--- @field rgba? { bytes: string, width: integer, height: integer } Raw RGBA
---   pixels, four bytes each, with the image's size in pixels.
--- @field src? string Path to a PNG file.
--- @field width? integer Width to reserve, in screen cells. Defaults to the
---   cells the image covers at its own pixel size.
--- @field height? integer Height to reserve, in screen cells. Defaults like
---   width.
--- @field alt? string Text shown when the image cannot be displayed. Defaults
---   to 'Could not display image'.
--- @field reserve? boolean Whether the image reserves its own cells: a block
---   of `height` lines of `width` spaces. Defaults to true. With false, the
---   image is anchored where the component renders and takes up no text, so
---   the app lays out the cells it covers, and text or other images can share
---   its rows. The image paints over whatever text sits under it.
--- @field zindex? integer Stacking order among images. Defaults to 0.
--- @field hl? string Highlight for the alt text. Defaults to 'Comment'.

--- @class morph.ImgState
--- @field buffer_image? img.Image
--- @field virtual_image? img.Virtual
--- @field available boolean Whether the terminal can display images at all.
--- @field placeholders boolean
--- @field id string Placeholder element id (locates the anchor after render).
--- @field overlays integer[]
--- @field rerender integer

--- Distinguishes each Img instance's placeholder from every other element's id.
local img_seq = 0

--- @param state morph.ImgState
local function img_drop_buffer(state)
  if not state.buffer_image then return end
  state.buffer_image:delete()
  state.buffer_image = nil
end

--- @param state morph.ImgState
--- @param bufnr integer
local function img_clear_overlays(state, bufnr)
  local overlays = state.overlays
  state.overlays = {}
  if not vim.api.nvim_buf_is_valid(bufnr) then return end
  for _, id in ipairs(overlays) do
    vim.api.nvim_buf_del_extmark(bufnr, IMG_OVERLAY_NS, id)
  end
end

--- @param state morph.ImgState
--- @param bufnr integer
local function img_drop_virtual(state, bufnr)
  img_clear_overlays(state, bufnr)
  if not state.virtual_image then return end
  state.virtual_image:delete()
  state.virtual_image = nil
end

--- The img.nvim source the props name, or nil when they name none.
--- @param props morph.ImgProps
--- @return img.Source?
local function img_source(props)
  if props.png then return img.png(props.png) end
  if props.rgba then return img.rgba(props.rgba.bytes, props.rgba.width, props.rgba.height) end
  if props.src then return img.file(props.src) end
end

--- @param props morph.ImgProps
--- @return img.Source?
--- @return string? err
local function img_resolve_source(props)
  local ok, source = pcall(img_source, props)
  if not ok then return nil, tostring(source) end
  return source
end

--- Whether a virtual image can show this box: placeholders need true color and
--- single-width cells, and img.nvim bounds each side of the box.
--- @param state morph.ImgState
--- @param width integer
--- @param height integer
--- @return boolean
local function img_virtual_usable(state, width, height)
  if not (state.placeholders and vim.o.termguicolors and vim.o.ambiwidth ~= 'double') then
    return false
  end
  return width <= img.VIRTUAL_MAX and height <= img.VIRTUAL_MAX
end

--- @param line string
--- @param anchor_col integer
--- @return integer col
--- @return string pad
local function img_overlay_start(line, anchor_col)
  if anchor_col <= #line then return anchor_col, '' end
  return #line, string.rep(' ', anchor_col - #line)
end

--- @param state morph.ImgState
--- @param bufnr integer
--- @param image img.Virtual
--- @param anchor_row integer
--- @param anchor_col integer
local function img_draw_placeholders(state, bufnr, image, anchor_row, anchor_col)
  img_clear_overlays(state, bufnr)
  vim.api.nvim_set_hl(0, state.id, { fg = image.fg })
  local line_count = vim.api.nvim_buf_line_count(bufnr)
  for row, placeholders in ipairs(image:lines()) do
    local line_nr = anchor_row + row - 1
    if line_nr >= line_count then return end
    local line = assert(vim.api.nvim_buf_get_lines(bufnr, line_nr, line_nr + 1, true)[1])
    local col, pad = img_overlay_start(line, anchor_col)
    local mark = vim.api.nvim_buf_set_extmark(bufnr, IMG_OVERLAY_NS, line_nr, col, {
      virt_text = { { pad .. placeholders, state.id } },
      virt_text_pos = 'overlay',
    })
    state.overlays[#state.overlays + 1] = mark
  end
end

--- @param ctx morph.Ctx<morph.ImgProps, morph.ImgState>
function Morph.Img(ctx)
  local document = assert(ctx.document)
  local named = vim.tbl_count { ctx.props.png, ctx.props.rgba, ctx.props.src }
  if named > 1 then error('Morph.Img: pass only one of png, rgba and src', 0) end

  if ctx.phase == 'mount' then
    img_seq = img_seq + (1)
    local available = img.available()
    ctx.state = {
      available = available,
      placeholders = available and img.placeholders(),
      id = 'morph-img-' .. tostring(img_seq),
      overlays = {},
      -- A font size change resizes the terminal, which changes the cell size
      -- an image's own size is measured in. A colorscheme change clears the
      -- highlight whose color names a virtual image.
      rerender = vim.api.nvim_create_autocmd({ 'VimResized', 'ColorScheme' }, {
        callback = vim.schedule_wrap(function() ctx:refresh() end),
      }),
    }
  end
  local state = assert(ctx.state)

  if ctx.phase == 'unmount' then
    vim.api.nvim_del_autocmd(state.rerender)
    img_drop_buffer(state)
    img_drop_virtual(state, document.bufnr)
    vim.api.nvim_set_hl(0, state.id, {})
    return {}
  end

  local source, err
  if state.available then
    source, err = img_resolve_source(ctx.props)
  end
  if not source then
    img_drop_buffer(state)
    img_drop_virtual(state, document.bufnr)
    local alt = ctx.props.alt or err or 'Could not display image'
    return { h('text', { hl = ctx.props.hl or 'Comment' }, alt) }
  end

  -- A size left out is the image's own, so each image pixel lands on one
  -- screen pixel.
  local cell_w, cell_h = img.cell_size()
  local width = ctx.props.width or math.ceil(source.width / cell_w)
  local height = ctx.props.height or math.ceil(source.height / cell_h)

  if img_virtual_usable(state, width, height) then
    img_drop_buffer(state)
    ctx:do_after_render(function()
      local element = document:get_element_by_id(state.id)
      if not element then return end
      local image = state.virtual_image
      if image then
        image:update { src = source, cols = width, rows = height }
      else
        image = img.virtual { src = source, cols = width, rows = height }
        state.virtual_image = image
      end
      img_draw_placeholders(
        state,
        document.bufnr,
        image,
        element.extmark.start[1],
        element.extmark.start[2]
      )
    end)
  else
    img_drop_virtual(state, document.bufnr)
    local image = state.buffer_image or img.buffer { bufnr = document.bufnr }
    state.buffer_image = image
    local zindex = ctx.props.zindex or 0
    ctx:do_after_render(function()
      local element = document:get_element_by_id(state.id)
      if not element then return end
      image:update {
        src = source,
        extmark = { ns = document.ns, id = element.extmark.id },
        width = width,
        height = height,
        zindex = zindex,
      }
    end)
  end

  local reserved =
    ((ctx.props.reserve == false) and {''} or {(string.rep(' ', width) .. '\n'):rep(height):sub(1, -2)})[1]
  return { h('text', { readonly = true, id = state.id }, reserved) }
end

--------------------------------------------------------------------------------
-- Exports
--------------------------------------------------------------------------------

Morph.h = h
Morph.Pos00 = Pos00
Morph.RenderError = RenderError

-- Export internal functions for testing when NVIM_TEST=true
if vim.env.NVIM_TEST then
  Morph._is_buffer_api_ready = is_buffer_api_ready
  Morph._is_textlock = is_textlock
  Morph._levenshtein = levenshtein
  Morph.Extmark = Extmark
end

return Morph
