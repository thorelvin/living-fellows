<!-- SPDX-License-Identifier: MIT -->

# Households and bandit camps

Define a group while Lua loads with `kind = "household"` or `kind = "bandits"`. This household can enter the ordinary random pool between world days 2 and 12, inclusive. A group appears at most once per world.

```lua
local API = require "LivingFellowsAPI"
local lf = assert(API.addon {
    id = "example.groups", name = "Roadside Household", version = "1.0", api = "1.0",
})

assert(lf.groups.define {
    name = "roadside_household",
    kind = "household",
    label = "Roadside household",
    members = {
        {
            identity = { gender = "female" },
            appearance = { outfit = "Farmer" },
            skills = { Woodwork = 3 },
            kit = { "Base.Hammer", "Base.Plank", "Base.Nails" },
        },
    },
    firstDay = 2,
    lastDay = 12,
})
```

Supply `where = { at = { x, y, z }, radius = number }` to place a group at a loaded building. Placed groups use that home and its chase radius. The defaults are 20 metres for a household and 24 for bandits. A placed camp takes no random camp slot.

Use `spawn = "manual"` to choose a home at runtime with `lf.groups.place(name, id)`. The assignment is saved. Before the group is created, the add-on can use the same group name to replace a home that becomes blocked for it or whose building ID no longer resolves.

Each definition has one to four members. Each member can bring skills by their exact game ID (carpentry is `Woodwork`), starting trust and bond, clothes, up to 20 items and a weapon. A supplied kit or weapon replaces the default gear for that member. A camp's arms affect how its members confront the player. Add up to four groups per add-on and sixteen overall.

`firstDay` and `lastDay` control when a group may first appear. Living Fellows still checks the sandbox and the site. `lf.groups.get(name)` reads the saved group and member states. Permanent recruits stay if the add-on is removed. See [Compatibility and saves](compatibility.md).

[Complete kit fixture](../../tests/api/fixtures/guide/groups/42/media/lua/shared/LFGuideGroups.lua) · [API reference](reference.md)
