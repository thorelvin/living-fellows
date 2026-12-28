<!-- SPDX-License-Identifier: MIT -->

# Placed Folk

Supply `where = { at, radius }` to give one Folk a home. The home is a whole map square with a floor, and the radius defaults to 20 metres. The game tries when the player approaches and the home is loaded. It needs a safe square that the player cannot see.

```lua
local API = require "LivingFellowsAPI"
local lf = assert(API.addon {
    id = "example.placed-people", name = "Porch Lookout", version = "1.0", api = "1.0",
})

assert(lf.folk.define {
    name = "lookout",
    identity = { forename = "Mara", surname = "Vale", gender = "female" },
    appearance = { outfit = "Farmer" },
    skills = { Aiming = 3 },
    relationship = { trust = 10 },
    where = { at = { x = 8140, y = 11735, z = 0 }, radius = 20 },
    protect = "building",
    clear = 10,
    moves = "post",
    lines = { greet = { "I saw you from the porch." } },
})
```

Find coordinates in game debug mode at the square you want. Record x, y and the floor z, with 0 for ground level. For an already registered Folk, the add-on debug menu can show their home coordinates.

`protect` can reserve a house's eligible doors and windows until the player nears it. Choose `"room"` to keep the room doors locked until the player comes closer. `clear` asks for a best-effort clear in the given radius before arrival. Visible or chasing zombies stay.

`post` holds the home and `pace` moves around it. To walk a route, use `moves = "route"` and supply two to sixteen points inside the home radius. A point can wait, emote or say a line. Set `route.hours = { from, to }` to bring them home outside those hours.

A placed Folk occupies no random encounter slot and appears once per save. Death is permanent. Use `lf.folk.get` to read the saved stage and state. A Folk choice can advance the story by returning `stage` with its result. Save separate add-on progress with `lf.save.data`.

[Old Friends](../../addons/examples/old-friends) places three Folk in Knox County and shows how a delivery or a meeting can open recruitment.

[Complete kit fixture](../../tests/api/fixtures/guide/placed-people/42/media/lua/shared/LFGuidePlacedPeople.lua) · [API reference](reference.md)
