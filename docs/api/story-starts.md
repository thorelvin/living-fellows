<!-- SPDX-License-Identifier: MIT -->

# Story starts

Define a story start while Lua loads. Living Fellows asks once in a world that has no Living Fellows save document and is within one game hour of its own starting time. The question returns after reload if the player has yet to choose.

```lua
local API = require "LivingFellowsAPI"
local lf = assert(API.addon {
    id = "example.story-starts", name = "Leave Together", version = "1.0", api = "1.0",
})

assert(lf.scenarios.define {
    name = "leave_together",
    label = "Leave together",
    description = "A neighbour joins you for the walk out.",
    people = {
        {
            key = "neighbour",
            identity = { gender = "female" },
            appearance = { outfit = "Farmer" },
            kit = { "Base.Bandage" },
        },
    },
})
```

The answer is saved before an optional `run({ name = ... })` callback. Use that callback for one-time work and `lf.scenarios.current()` to read the answer later. The owner sees the local name and other add-ons see the qualified ID. An unanswered question reads `waiting`.

Bring up to four starting companions. The default `how = "appear"` uses a safe square near the player. `"walk_in"` uses a walk-in arrival. A story above the player's companion limit is listed with an explanation and cannot be chosen. Pending people retry for one in-game day, across reloads.

Listen for the owner-only `scenario.started` after all the arrivals settle. Use the person keys with `lf.people.find` when you need an ID again. People who joined stay when you remove the add-on. The saved answer remains.

[Complete kit fixture](../../tests/api/fixtures/guide/story-starts/42/media/lua/shared/LFGuideStoryStarts.lua) · [API reference](reference.md)
