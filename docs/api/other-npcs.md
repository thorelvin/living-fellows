<!-- SPDX-License-Identifier: MIT -->

# NPCs from other mods

Register the mod-data keys your NPC mod writes on its zombie-bodied actors. Set the mark only on bodies that represent people, and set the optional hostility flag to the boolean `true` while they are hostile. Register at file load.

```lua
local API = require "LivingFellowsAPI"
local lf = assert(API.addon {
    id = "example.other-npcs", name = "Road Watch", version = "1.0", api = "1.0",
})

assert(lf.npcs.define {
    name = "road_watch",
    modDataKey = "RoadWatch_IsGuard",
    hostileKey = "RoadWatch_AttacksParty",
})
```

Living Fellows leaves ordinary zombies on the normal zombie combat path. Recognized neutral bodies are treated as people and protected from companion attacks. A recognized hostile body enters the companion threat checks. A neutral that hits a party member can be treated as hostile until the party has gone 30 seconds without seeing it.

The registration reads the bodies' mod data. The NPC mod remains responsible for its actors and their behavior. This support is for zombie-bodied actors. Two kinds per add-on and eight overall can bind. `lf.npcs.status(name)` reports observed neutral and hostile counts for your kind.

[Complete kit fixture](../../tests/api/fixtures/guide/other-npcs/42/media/lua/shared/LFGuideOtherNpcs.lua) · [API reference](reference.md)
