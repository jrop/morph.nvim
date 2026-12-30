# morph.nvim

Build interactive text user interfaces in Neovim with a React-like component model.

![Blob](./morph.jpg)

## TUIs.nvim

For in-depth examples/demos, go check out the plugin I made built on top of morph.nvim: [tuis.nvim](https://github.com/jrop/tuis.nvim). It includes interactive plugins for managing Docker, Kubernetes, Process Management, Bitwarden, and more.

## Demo

Show, don't tell: If you want to see the kinds of things you can make with **morph.nvim**, see the following screencast, that demos [one of the examples](./examples/docker-containers.lua) from this repo.

[![asciicast](https://asciinema.org/a/sErPWJAgYge1DSskj5zrgNJZM.svg)](https://asciinema.org/a/sErPWJAgYge1DSskj5zrgNJZM)

## Table of Contents

- [What is morph.nvim?](#what-is-morphnvim)
- [Quick Start](#quick-start)
- [Key Features](#key-features)
  - [Component-Based Architecture](#-component-based-architecture)
  - [Efficient Reconciliation](#-efficient-reconciliation)
  - [Rich Text Styling](#-rich-text-styling)
  - [Interactive Event Handling](#-interactive-event-handling)
  - [Text Change Detection](#-text-change-detection)
  - [Editable Text Without State](#-editable-text-without-state)
- [Real-World Example](#real-world-example)
- [Installation](#installation)
- [Hyperscript Syntax](#hyperscript-syntax)
  - [Element Types](#element-types)
  - [Special Attributes](#special-attributes)
- [API Reference](#api-reference)
  - [Core Functions](#core-functions)
  - [Component Context](#component-context)
  - [Event Handlers](#event-handlers)
- [Why morph.nvim?](#why-morphnvim)
- [Similar Projects](#similar-projects)
- [License (MIT)](#license-mit)

## What is morph.nvim?

morph.nvim transforms Neovim into a powerful **TUI (Terminal User Interface) framework**, letting you create dynamic, interactive buffers using familiar React patterns like components, state, and event handlers. Perfect for building custom UIs, forms, dashboards, file explorers, or any interactive text-based interface within Neovim's editing environment.

## Quick Start

```lua
local Morph = require('morph')
local h = Morph.h

-- Create a simple counter component
--- @param ctx morph.Ctx<{}, { count: integer }>
local function Counter(ctx)
  if ctx.phase == 'mount' then 
    ctx.state = { count = 0 }
  end
  
  return {
    h.Title({}, 'Count: '),
    h.Number({}, tostring(ctx.state.count)),
    '\n',
    h.Keyword({
      nmap = {
        ['<CR>'] = function()
          ctx:update({ count = ctx.state.count + 1 })
          return '' -- consume the keypress
        end
      }
    }, '[Press Enter to increment]')
  }
end

-- Render to current buffer
local renderer = Morph.new()
renderer:mount(h(Counter, {}, {}))
```

## Key Features

### **Component-Based Architecture**
Write reusable components with props, state, and lifecycle methods. Components can render other components, creating a composable hierarchy:

<details>
<summary>View TodoList component example</summary>

```lua
--- @param ctx morph.Ctx<{ todo: { id: integer, text: string, done: boolean }, on_toggle: fun(id: integer) }, {}>
local function TodoItem(ctx)
  local todo = ctx.props.todo
  
  return {
    h('text', { 
      hl = todo.done and 'Comment' or 'Normal',
      nmap = {
        ['<Space>'] = function()
          ctx.props.on_toggle(todo.id)
          return ''
        end
      }
    }, todo.done and '✓ ' or '○ '),
    todo.text
  }
end

--- @param ctx morph.Ctx<{}, { todos: table[] }>
local function TodoList(ctx)
  if ctx.phase == 'mount' then
    ctx.state = { 
      todos = {
        { id = 1, text = 'Learn morph.nvim', done = false },
        { id = 2, text = 'Build awesome UI', done = false }
      }
    }
  end
  
  return {
    h.Title({}, 'My Todos'),
    '\n\n',
    vim.tbl_map(function(todo)
      return {
        h(TodoItem, { 
          todo = todo,
          on_toggle = function(id)
            -- Update todo state...
          end
        }),
        '\n'
      }
    end, ctx.state.todos)
  }
end
```

</details>

### **Efficient Reconciliation**
Only updates what changed, using keyed reconciliation plus a minimal line-level text diff. The renderer patches only the specific text regions that have actually changed, preserving cursor position and avoiding disruptive window jumps. This means smooth, flicker-free updates even for complex UIs with frequent state changes.

### **Rich Text Styling**
Apply highlight groups and extmarks with simple attributes:

<details>
<summary>View styling examples</summary>

```lua
h.ErrorMsg({ 
  extmark = { 
    virt_text = { { ' ← Error here', 'Comment' } }
  }
}, 'Invalid input')
```

</details>

### **Interactive Event Handling**
Respond to keypresses with mode-specific handlers:

<details>
<summary>View event handling examples</summary>

```lua
h('text', {
  nmap = { ['<CR>'] = handle_enter },
  imap = { ['<Tab>'] = handle_tab },
  on_change = function(e) 
    print('Text changed to:', e.text)
  end
}, 'Interactive text')
```

</details>

### **Text Change Detection**
Automatically detect when users edit text within tags:

<details>
<summary>View text change detection example</summary>

```lua
h('text', {
  on_change = function(e)
    -- e.text contains the new content
    validate_input(e.text)
  end
}, 'Editable content')
```

</details>

### **Editable Text Without State**

An `on_change` region is controlled: the app stores the text in its state and
passes it back in. A `Morph.Slot` does that itself, so the app stores nothing. An example of this is a
commit message with a live character count above it:

```lua
--- @param ctx morph.Ctx<{}, { count: integer, message?: morph.SlotHandle }>
local function CommitMessage(ctx)
  if ctx.phase == 'mount' then ctx.state = { count = 0 } end
  local state = assert(ctx.state)

  return {
    h.Comment({}, state.count .. ' characters'),
    '\n',
    h('text', {
      readonly = false,
      on_change = function(e)
        state.count = vim.fn.strchars(e.text)
        ctx:update(state)
      end,
    }, h(Morph.Slot, {
      on_mount = function(slot) state.message = slot end,
    })),
  }
end
```

`on_mount` receives a handle to read and change the text from code:

- `slot:get()` returns the text, including a change that is not on screen yet.
- `slot:set(text)` replaces the text.
- `slot:set(function(text) return text .. '\nmore' end)` changes the text that
  is there when the render runs, so nothing the user types in the meantime is
  lost. The function can run more than once, so it must only return the new
  text.

The other props are `initial`, the text of the first render, and `readonly`,
which stops the user's edits but not `slot:set`. Give each slot a `key` when it
sits in a list that can change, as with any component. A slot that leaves the
tree takes its text with it.

A tag around a slot gets an `on_change` for what the user types, but not for
`slot:set`. It can also miss the undo of an edit from before the last
`slot:set`.

## Real-World Example

<details>
<summary>View SearchForm component example</summary>

```lua
--- @param ctx morph.Ctx<{}, { query: string, results: table[] }>
local function SearchForm(ctx)
  if ctx.phase == 'mount' then
    ctx.state = { query = '', results = {} }
  end
  
  return {
    h.Title({}, 'Search: '),
    h('text', {
      on_change = function(e)
        ctx:update({ 
          query = e.text,
          results = performSearch(e.text)
        })
      end
    }, ctx.state.query),
    '\n\n',
    
    -- Results
    vim.tbl_map(function(result)
      return {
        h.Directory({
          nmap = {
            ['<CR>'] = function()
              vim.cmd('edit ' .. result.path)
              return ''
            end
          }
        }, result.name),
        '\n'
      }
    end, ctx.state.results)
  }
end
```

</details>

## Installation

### If you are a _Plugin Author_

Neovim has no package manager for the libraries a plugin depends on, so a
plugin that uses morph.nvim should carry its own copy. The recommended way to
do that is [nvelope](https://github.com/jrop/nvelope.nvim), which vendors
morph, and the libraries morph itself vendors, into your plugin and pins them
in a lock file. An example of this is a plugin named `my_plugin`:

```sh
nvl install jrop/morph.nvim morph
```

This writes `lua/my_plugin/vendor/morph.lua`, records the release in
`nvelope.json` and `nvelope.lock.json`, and vendors morph's own dependencies,
such as img.nvim, beside it. Your plugin then requires its own copy:

```lua
local Morph = require('my_plugin.vendor.morph')
```

Only you, the plugin's developer, run `nvl`. The vendored files are ordinary
Lua that you commit with your plugin, so the people who install it need
neither nvelope nor morph.nvim. The copy lives under your plugin's name, so it
never conflicts with a morph.nvim the user installed.

`nvl update morph` moves the copy to a newer release, and `nvl install`
restores `vendor/` from the lock. See nvelope's
[README](https://github.com/jrop/nvelope.nvim#install) to install `nvl`.

<details>
<summary>Without nvelope: artifact tags and a git submodule</summary>

morph's source is `lua/morph.lua` plus the libraries it vendors under
`lua/morph/vendor/`. Each release is also published as an artifact tag,
`artifact-vX.Y.Z`, whose only file is `init.lua`: morph and those libraries
bundled into one file. So a plugin can add morph as a git submodule.

> [!WARNING]
> Artifact tags will be published for a limited time only. morph.nvim is
> moving to nvelope as its only supported way to vendor morph, so a plugin
> that uses a submodule today should plan to switch to `nvl install`.

```bash
# In your plugin repository
git submodule add -- https://github.com/jrop/morph.nvim lua/my_plugin/morph
cd lua/my_plugin/morph/
git checkout artifact-v0.1.0 # put whatever version of morph.nvim you want to pin here
# ... commit the submodule within your repo

# This would place morph@v0.1.0 at:
# lua/my_plugin/morph/init.lua
```

Then in your plugin code:
```lua
local Morph = require('my_plugin.morph')
```

</details>

### If you are a _User_ wanting to use morph.nvim in your config

<details>
<summary>vim.pack</summary>

```lua
vim.pack.add { 'https://github.com/jrop/morph.nvim' }
```

</details>

<details>
<summary>lazy.nvim</summary>

```lua nocheck
{ 'jrop/morph.nvim' }
```

</details>

<details>
<summary>packer.nvim</summary>

```lua
use({ 'jrop/morph.nvim' })
```

</details>

### Image support

`Morph.Img` delegates drawing to [img.nvim](https://github.com/jrop/img.nvim),
which speaks the kitty graphics protocol to the terminal directly. morph
vendors img.nvim, so the component needs no extra plugin and works on every
Neovim version morph supports. The image comes from exactly one of three props:
`png` takes PNG bytes, `rgba` takes raw pixels as
`{ bytes = …, width = …, height = … }` with the size in pixels, and `src` takes
the path of a PNG file. A file rewritten at the same path shows its new pixels
on the next render.

When the terminal shows Unicode placeholders, the component prefers a virtual
image. The placeholder cells are overlay virtual text colored with the image
id, so the terminal moves the image with the text and clips it under floats.
This needs `termguicolors` and single-width cells (`ambiwidth` is not `double`).
The component falls back to a buffer placement when either condition fails, or
when an image is wider or taller than 297 cells.

`width` and `height` are in screen cells. When they are left out, the image
takes the cells it covers at its own pixel size, so each image pixel lands on
one screen pixel. An example of this is a 300x160 canvas on 10x20-pixel cells,
which reserves 30x8 cells. A font size change resizes the terminal, so the
component measures the cells again and re-renders.

The component reserves its cells by default: it renders `height` lines of
`width` spaces, so nothing else can share those rows. With `reserve = false`,
it renders no text and anchors the image's top-left cell where it renders, so
the app lays out the cells the image covers, and text or other images can sit
beside it. An example of this is two cards side by side on one row:

```lua nocheck
{
  h(Morph.Img, { src = 'a.png', width = 24, height = 7, reserve = false }),
  string.rep(' ', 26),
  h(Morph.Img, { src = 'b.png', width = 24, height = 7, reserve = false }),
  string.rep('\n', 7),
  'a.png', string.rep(' ', 21), 'b.png',
}
```

The image paints over any text under it. Cells past the end of a line are
already blank on screen, so the lines below the anchor only need to exist.
When the terminal cannot show images, the alt text appears at the anchor.

The terminal must support the kitty graphics protocol. Inside tmux, img.nvim
turns on `allow-passthrough` for Neovim's pane, so the images reach the outer
terminal. On Neovim 0.12 and later, outside tmux, img.nvim asks the terminal
whether it supports the protocol, and the component renders its alt text when
the answer is no. Before 0.12, and inside tmux, the terminal's answer cannot
reach Neovim, so img.nvim assumes the terminal supports it.

img.nvim finds Unicode placeholder support in one of two ways. Kitty says so in
its answer to the same probe. Ghostty does not say so, so img.nvim reads
`$TERM_PROGRAM`, which is not set over SSH. img.nvim finds no support in kitty
before Neovim 0.12, inside tmux, or in Ghostty over SSH, so the component uses a
buffer placement there. Set `vim.g.img_placeholders` to `true` or `false` to
override that detection.

## Hyperscript Syntax

morph.nvim uses a hyperscript-like syntax for creating elements, similar to React's JSX but in Lua:

### Element Types

Currently, morph.nvim understands only one type of string-based element: `'text'`.

### Special Attributes

Several attributes have special meaning in morph.nvim:

- `id` - Unique identifier for the element (used with `renderer:get_element_by_id()`)
- `hl` - Highlight group name for styling the text
- `readonly` - 3-state edit guard. `true` locks the element's text (and its entire subtree): edits are detected, reverted, and the region flashes briefly. `false` carves an editable hole, even under a locked ancestor. Absent (nil) inherits from the enclosing region. Readonly elements never fire `on_change` -- their text cannot change by contract. With `Morph.new(bufnr, { readonly = true })` the entire rendered buffer is locked by default (top-level bare strings and numbers are wrapped in implicit `text` tags, so every rendered character is guarded). See ARCHITECTURE.md ("Readonly Guard") for the detection/revert mechanics.
- `extmark` - Raw extmark options passed to `nvim_buf_set_extmark()`
- `key` - Helps the reconciler identify matchup old elements in arrays with new ones during updates (similar to React keys)

```lua nocheck
-- Basic text element
h('text', { hl = 'Comment' }, 'Hello world')

-- Readonly text (edits are reverted automatically)
h('text', { readonly = true }, 'Name: ')

-- Editable hole carved out of a locked-by-default app
local r = Morph.new(bufnr, { readonly = true })
r:render {
  h('text', {}, 'Name: '), -- locked by the renderer default
  h('text', { readonly = false, on_change = function(e) ... end }, ''), -- editable hole
}

-- Shorthand for highlight groups
h.Comment({}, 'Hello world')  -- equivalent to above

-- Nested elements
h('text', {}, {
  'Outer text ',
  h.Keyword({}, 'highlighted'),
  ' more text'
})

-- With event handlers
h.Directory({
  nmap = {
    ['<CR>'] = function() 
      vim.cmd('edit ' .. filename)
      return ''  -- consume keypress
    end
  }
}, filename)

-- With extmark options for advanced styling
h.ErrorMsg({
  extmark = {
    virt_text = { { ' ← Error here', 'Comment' } },
    virt_text_pos = 'eol',
    priority = 100
  }
}, 'Invalid input')

-- Arrays of elements
{
  h.Title({}, 'Header'),
  '\n',
  h.Normal({}, 'Body text'),
  '\n\n',
  h.Comment({}, 'Footer')
}
```

The `h` function creates virtual elements that get rendered to buffer text with associated extmarks for styling and interactivity. Use `h.HighlightGroup({...}, children)` as shorthand when you don't need conditional highlighting. The `extmark` attribute accepts any options supported by `nvim_buf_set_extmark()` for advanced text decoration.

## API Reference

### Key Concepts

Understanding morph.nvim's core data structures:

- **Tree** - A declarative description of what you want to render. A Tree can be `nil`, `boolean`, `string`, a `Tag` (created by calling `h()`), or an array (even nested) of any combination of these types. Trees are returned from components and describe the structure and attributes but don't have physical presence in the buffer yet.

- **Element** - An instantiated Tree that has been rendered to the buffer. Elements have an associated `extmark` that tracks their actual position and bounds in the buffer text. When you call `renderer:get_elements_at()`, you get Elements, not Trees.

- **Tag** - The result of calling `h(name, attributes, children)`. Tags are a type of Tree node that represents a single element with its properties.

- **Component** - A function that takes a context and returns a Tree. Components can have state and lifecycle methods, making them the building blocks for interactive UIs.

- **Context (ctx)** - The persistent object passed to components that holds props, state, and lifecycle information. Unlike React hooks, the same context instance is reused across renders.

The flow: `Tree → render() → Element → buffer text + extmarks`

### Core Functions

- `h(name, attributes?, children?)` - Create elements
- `Morph.new(bufnr?, { readonly?, nowait? })` - Create a new renderer for a buffer. `readonly` locks all text by default (see [`readonly`](#special-attributes)), and `nowait` (default `true`) runs key handlers without waiting for longer global mappings (see [Event Handlers](#event-handlers))
- `renderer:mount(tree)` - Mount a component tree
- `renderer:unmount()` - Unmount the component tree (fires all unmount phases). Leaves buffer content as-is; idempotent; the buffer/instance can be re-mounted afterwards
- `renderer:render(tree)` - Render static markup
- `renderer:get_element_by_id(id)` - Find an element by its `id` attribute
- `renderer:get_elements_at(pos, mode?)` - Get all elements at a cursor position, sorted from innermost to outermost
- `Morph.markup_to_string({ tree, readonly_default? })` - Convert a static Tree to a plain string (used to measure or inspect rendered text without touching a buffer)
- `Morph.markup_to_lines({ tree, readonly_default?, on_tag? })` - Same conversion, returning an array of lines

### Component Context

Instead of React-style hooks like `useState` and `useEffect`, morph.nvim uses a **context object** (`ctx`) that persists across renders. This approach is simpler and more predictable - your component receives the same context instance on every render, maintaining state automatically.

The context acts as your component's "memory" between renders:

<details>
<summary>View StatefulCounter component example</summary>

```lua
--- @param ctx morph.Ctx<{ initial: number }, { count: number, history: number[] }>
local function StatefulCounter(ctx)
  -- Initialize state only on first render
  if ctx.phase == 'mount' then
    ctx.state = { 
      count = ctx.props.initial or 0,
      history = {}
    }
  end
  
  local state = ctx.state
  
  return {
    'Count: ', tostring(state.count), '\n',
    'History: ', table.concat(state.history, ', '), '\n',
    h.Keyword({
      nmap = {
        ['<CR>'] = function()
          -- Update state and trigger re-render
          ctx:update({
            count = state.count + 1,
            history = vim.list_extend({}, state.history, { state.count })
          })
          return ''
        end
      }
    }, '[Press Enter to increment]')
  }
end
```

</details>

**Key Properties:**

- `ctx.props` - Component properties (read-only, updated by parent)
- `ctx.state` - Component state (your persistent data between renders)
- `ctx.children` - Child elements passed to this component
- `ctx:update(new_state)` - Update state and trigger re-render
- `ctx.phase` - Current lifecycle phase ('mount', 'update', 'unmount')

**Why this approach?** No hook dependency arrays, no stale closures, no complex effect cleanup. Just straightforward state management that's easy to reason about and debug. If this simple approach doesn't meet your needs, you can easily integrate more sophisticated state management solutions (like Redux-style reducers, state machines, or reactive stores) by calling `ctx:update()` whenever your external state changes.

### Event Handlers

- `nmap`, `imap`, `vmap`, `xmap`, `omap` - Mode-specific key handlers
- `on_change` - Text change callback

Key handlers are buffer-local mappings with `nowait` (see `:help :map-nowait`), so a handler for `d` runs at once, even if the user has a global mapping such as `ds`. It waits (for `timeoutlen`) only if your app also handles `ds` in that buffer. To wait for global mappings too, use `Morph.new(bufnr, { nowait = false })`. Portals and floating windows inherit the setting.

## Why morph.nvim?

Neovim is already an exceptional text editor, but morph.nvim unlocks its potential as a **full-featured TUI application host**. Instead of being limited to traditional plugin UIs, you can build rich, interactive applications that feel native to the terminal while leveraging Neovim's powerful text manipulation capabilities.

Building interactive UIs in Neovim traditionally requires managing buffer content, extmarks, keymaps, and autocmds manually. morph.nvim abstracts this complexity behind a declarative, component-based API that feels familiar to web developers while being optimized for Neovim's unique capabilities.

## Similar Projects

- [fibrous.nvim](https://github.com/mbrea-c/fibrous.nvim)
- [neoink](https://github.com/NicholasZolton/neoink)
- [reactive.nvim](https://github.com/rasulomaroff/reactive.nvim)
- [nvim-react](https://github.com/s1n7ax/nvim-react)
- [magenta.nvim](https://github.com/dlants/magenta.nvim) - [custom rendering engine](https://github.com/dlants/magenta.nvim/blob/main/node/tea/render.ts)

## License (MIT)

Copyright (c) 2025 jrapodaca@gmail.com

Permission is hereby granted, free of charge, to any person obtaining a copy of
this software and associated documentation files (the "Software"), to deal in
the Software without restriction, including without limitation the rights to
use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies
of the Software, and to permit persons to whom the Software is furnished to do
so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

## Development

The source is on the branch `src`, and `main` holds the releases. The source
needs Neovim 0.13 or later, and a release does not. After a
clone, `nvl install` makes the files that git ignores.
