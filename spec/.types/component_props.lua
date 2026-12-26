-- h() must check a component's props against the component's own annotation,
-- and must give a callback's parameters the types that annotation declares.

local Morph = require 'morph'
local h = Morph.h

local _ok = h(Morph.Slot, {
  key = 'a',
  readonly = true,
  initial = 'text',
  on_mount = function(slot)
    slot:set 'new'
    slot:set(function(text) return text:upper() end)
    slot:set(1) -- expect: param-type-mismatch
    slot:clear() -- expect: undefined-field
    --- @type integer
    local _text = slot:get() -- expect: assign-type-mismatch
  end,
})

local _wrong_type = h(Morph.Slot, { initial = 1 }) -- expect: assign-type-mismatch
local _misspelled = h(Morph.Slot, { inital = 'text' }) -- expect: inject-field
local _missing = h(Morph.FloatingWindow, { open = true }) -- expect: missing-fields
