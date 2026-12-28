# morph.nvim - Agent Development Guide

## General Methodology

When asked to add a feature, start with adding a failing test, then the feature.

## Build/Lint/Test Commands

- `nvl run ci` - `fmt:check` → `lint` → `test:all`
- `nvl run lint` - Typecheck with `nvl check`. It skips the hidden folder
  `spec/.types/`, whose fixtures carry deliberate errors:
  `spec/types_spec.lua` checks them as their own project
- `nvl run fmt` - Format code with `nvl fmt`
- `nvl run fmt:check` - Check code formatting
- `nvl run test` - Run the specs against Neovim 0.13.0
- `nvl run test:all` - Run the specs against 0.10.4, 0.11.7, 0.12.5, 0.13.0, and
  nightly
- `nvl run test:coverage` - run the specs with line coverage of `lua/`
- `nvl run --neovim <version> test` - Run the specs against one
  Neovim version, which `nvl` installs first
- `nvl run bench` - Run the headless benchmarks

`nvl test` runs the specs, each file in a Neovim of its own, so the suite needs no
Lua, luarocks, or busted install. Run one spec file, or narrow by case name (a plain
substring of the full name), with:

```sh
mise exec -- nvl test spec/on_change_spec.lua
mise exec -- nvl test --filter 'region-aware undo'
```

## Branches and releases

- `src` holds what people write. Work there, and open pull requests against it.
- Git ignores what `nvl` makes, i.e., `lua/morph/vendor/`. Run
  `nvl install` after a clone, a pull, or a switch of branches.
- `main` holds the releases, which is what users install. Each of its commits is
  a complete copy that `nvl publish` makes: Lua 5.1, with the vendored and generated
  files, and without the specs. Never commit to it by hand.
- The source uses syntax that only the LuaJIT of Neovim 0.13 and later loads: `const`,
  `?.`, `??`, `continue`, `+=`, ternaries (`a ? b : c`), and short functions (`x -> x.id`).
  A release is plain Lua, so `nvl run test:all` tests that on the older versions, with
  `--lower`. Three rules are easy to miss:
  - Nothing below a `const` in its block can declare its name again, not even a
    parameter. If something does, keep the `local`.
  - A short function returns its value. Write `|| -> do close() end` for a callback of
    one statement that must return nothing, and `function` for a longer one.
  - A method call in the middle of a ternary needs parentheses: `a ? (b:c()) : d`.
- `nvl publish <version> --dry-run` shows a release, and without `--dry-run` makes the
  commit and its tags. It does not push. Only the maintainer releases.

## Vendored Dependencies

`lua/morph/vendor/` belongs to nvelope: every file in it is generated from
`nvelope.json` and pinned by `nvelope.lock.json`, so change a pin and run
`nvl install` rather than editing a file there. `lua/morph/vendor/img.lua` is
img.nvim, a runtime dependency: `Morph.Img` draws through it, so it ships in
every release and in the bundled artifact.

## Test Framework

`nvl` supplies the test framework while it runs the specs, so nothing is vendored:
`nvl.test` has the spec API and the assertions, and `nvl.test.neovim` has `Nvim`, which
drives a child Neovim.

Specs import the spec API from `nvl.test`, i.e., `describe`, `it`, the hooks, and
`assert` are file locals, not busted globals. Two consequences follow:

1. **Assertions take `(got, want)`.** `assert.deep_equal(got, want)` and
   `assert.equal(got, want)` put the observed value first, which is the
   reverse of busted's `assert.are.same(want, got)`. `assert.matches(str,
   pattern)` likewise takes the string first.
2. **Child closures must spell `_G.assert`.** Every `nv:run` closure is
   `string.dump`'d, so it keeps no upvalues. A bare `assert(...)` inside one
   refers to the file's `local assert`, i.e., an upvalue that is nil in the
   child, so the call raises with an empty RPC error. `_G.assert` reaches the
   child's builtin instead.

Prefer `assert.ok` over a `nil` check for a value that must be present: it
fails on `false` as well, so a predicate like `type(x) == 'string' and
x:match(...)` cannot pass vacuously.

Specs drive children through `Nvim` directly. The one morph-specific
layer is `spec/util.lua`, which holds the helpers that only make sense for
morph. An example of this is `util.settled(nv, opts)`: it waits out the
guard's burst window, then reads back the child's text and recorded
`on_change` events. The file serves both sides of the RPC boundary:

1. **Host side:** a spec loads it once at the top with
   `local util = dofile 'spec/util.lua'`, typed by a `--- @type spec.util`
   line above it, and starts each child with `util.start(opts)`. That call is `Nvim.start` with
   `NVIM_TEST` set in the child's environment.
2. **Child side:** each `nv:run` closure loads it again itself with
   `local util = dofile 'spec/util.lua'`, because the closure cannot see the
   host's copy.

It is loaded with `dofile`, not `require`, because neither nvim puts `spec/`
on its module path. The runner only collects `*_spec.lua` files, so it never
runs this file as a spec.

## Test Environment Notes

Tests run across two distinct neovim instances. **Both are headless**, but they
behave differently — the word "headless" alone is NOT the distinguishing axis;
the host/child boundary is.

- **Host (test runner) nvim**: the process running the spec suite. Its
  event loop is driven by the test runner, not real input.
- **Child (embedded) nvim**: a fresh `nvim --headless --embed` spawned per test
  via `Nvim` (`util.start`), driven over msgpack-RPC. It has a real event
  loop, real autocmds, and real input — the host's limitations do NOT transfer
  to the child.

**Decision rule**: if a test needs real autocmd/input timing or genuine mode
changes, use the child-nvim harness; otherwise in-process host tests are fine.
When in doubt, prefer the child-nvim mode since it exercises the real event
loop end to end.

### Host: TextChanged autocmds never fire

`TextChanged` autocmds don't fire in the **host** (test runner) nvim due to
typeahead/operator pending behavior:

- **`TextChanged`/`TextChangedI`/`TextChangedP` autocmds**: Do NOT fire in the
  host, regardless of whether changes are programmatic (`nvim_buf_set_lines`)
  or simulated user input (`feedkeys`, `vim.cmd.normal`). According to
  `:help TextChanged`: *"Not triggered when there is typeahead or when an
  operator is pending."*
- **`nvim_buf_attach` with `on_bytes` callback**: DOES fire reliably in all
  scenarios (host, child, interactive, programmatic, user input).
- **`changedtick`**: Does increment for all buffer changes, providing a way to
  detect that changes occurred.

This is why host-side tests require manual `vim.cmd.doautocmd 'TextChanged'`
calls — the current implementation uses `TextChanged` to batch `on_bytes`
events, but that autocmd never fires in the host test environment.

**Current workaround in tests**: Call `vim.cmd.doautocmd 'TextChanged'` manually
after programmatic buffer changes to simulate the autocmd that would fire with
real user input.

### Host: insert-pending state leaks across specs

In the **host** nvim, `:startinsert` sets nvim's internal insert-pending state
even though headless scripts never truly enter insert mode (`mode()` reports
`n`). The float-close path short-circuits (mode already `n`), so `:stopinsert`
is never called and the state leaks into later specs, flipping how nvim anchors
the cursor on subsequent `nvim_buf_set_text` calls. This is why host-side specs
(see `spec/floating_window_spec.lua`'s in-process block) clear it with
`after_each(function() vim.cmd.stopinsert() end)`.

**This is a host-only artifact. The child does not have it** (see below).

### Child: real autocmds, real input, RPC round-trips flush

The **child** (`Nvim`) is also `--headless`, but it has a real
event loop driven by RPC. Key consequences — all proven by green tests:

- **Programmatic `:startinsert` DOES enter insert** in the child. It is just
  not visible within the *same* `run` call that issued it; the mode
  change is only observable across an **RPC round-trip** (a later `run`),
  which acts as the event-loop flush point. So: read mode/insert observability
  *after* a round-trip, never in the same `run`.
- **Real input** (`nv:input 'i'`, `nv:input 'w'`) drives genuine mode changes
  and inserts into buffers — observable via buffer content or `mode()` after a
  round-trip.
- **`TextChanged`/`TextChangedI` fire naturally** from real keystrokes, as do
  real undo/redo (`u`, `<C-r>`). Programmatic child-side edits
  (`nvim_buf_set_text`, `nvim_buf_set_lines`) still fire events on the next
  round-trip; `util.drain(ms)` flushes scheduled re-renders.
- **No insert-pending leak**: the host's `after_each stopinsert` guard is
  unnecessary for child-only specs; each child is fresh and torn down per test.

### Buffer Event Testing

- **Buffer cleanup**: Tests use `with_buf()` wrapper that explicitly calls
  `vim.cmd.bdelete { bang = true }`, which fires all deletion events
  (`BufUnload`, `BufDelete`, `BufWipeout`) regardless of `bufhidden` settings
- **Event testing**: To test buffer deletion events, use explicit
  `vim.api.nvim_buf_delete(bufnr, { force = true })` rather than Vim commands
  like `:enew` or `:tabclose`, which have inconsistent behavior depending on
  `bufhidden`

**Note**: Interactive nvim commands with input (like `nvim --headless -c "..."`
where commands expect user input) will hang. Always use non-interactive commands
or scripts.

### Two Testing Modes for Text-Change (on_change) Behavior

Text-change behavior (`on_change`, `TextChanged`-driven reconciliation) is
tested in two different ways depending on what is under test:

1. **In-process + fake autocmd** (`spec/morph_spec.lua`): The morph instance,
   buffer, and event loop all live in the **host** (test runner) nvim.
   Because `TextChanged` never fires in the host, the test itself triggers it
   manually with `vim.cmd.doautocmd 'TextChanged'` after a programmatic buffer
   change (`nvim_buf_set_text`/`nvim_buf_set_lines`). This is the right choice
   when the *handler logic* is the subject under test (e.g., which elements
   fire, bubbling, batching) and no real user-input timing matters.

2. **Child-nvim + real input** (`spec/on_change_spec.lua`): A fresh **child**
   nvim (via `Nvim`) receives real typed input through
   `nv:input`; real `TextChanged`/`TextChangedI` autocmds and `on_bytes` events
   fire naturally (see "Child" above). Choose this when the behavior depends
   on real input timing or genuine autocmd firing (undo/redo granularity, typed
   insert-mode changes).

Choose per-test on a "what am I actually testing?" basis; when in doubt, prefer
the child-nvim mode since it exercises the real autocmd path end to end.

## Code Style Guidelines

### Runtime
- LuaJIT, do **NOT** use goto

### Formatting
- Use `nvl fmt`: 2-space indentation, 100 char column width
- Prefer single quotes, auto-prefer single quotes
- No call parentheses for simple statements
- Collapse simple statements always
- Sort requires automatically

### Type Annotations
- Use EmmyLua type annotations (`--- @param`, `--- @return`, `--- @type`)
- Follow patterns in existing code: `morph.Ctx<Props, State>`
- Component functions should annotate props and state types

### Naming Conventions
- Components: PascalCase (e.g., `Counter`, `TodoList`)
- Functions/variables: snake_case
- Constants: UPPER_SNAKE_CASE
- Local variables: concise but descriptive

### Imports
- Use `require 'module'` (single quotes, no parentheses)
- Group imports at top of file
- Use local aliases: `local Morph = require 'morph'`

### Error Handling
- Use pcall for error boundaries in tests
- Return empty string from event handlers to consume keypress
- Validate inputs in component functions

### Component Patterns
- Use context object (`ctx`) for state management
- Initialize state in `ctx.phase == 'mount'` condition
- Use `ctx:update(new_state)` to trigger re-renders (`ctx:refresh()` is short-hand for `ctx:update(ctx.state)`)
- Return arrays/tables of elements, not strings with concatenation

### ASCII/Index Diagrams
- When a comment or doc needs to show a sample line alongside the indices of
  its characters, "diagram" it with three stacked lines: the text, then the
  tens digit of each character's index, then the ones digit. An example of
  this is a 20-character sample whose columns run 0-19:

  ```text
  The quick brown fox 
  00000000001111111111
  01234567890123456789
  ```

  The tens line stays `0` across the first ten columns and then turns to `1`;
  the ones line cycles `0` through `9`. Pad the text line with spaces so every
  digit sits directly under the character it indexes.
