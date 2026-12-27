-- SPDX-License-Identifier: MIT
local API = require "LivingFellowsAPI"
local lf = assert(API.addon {
    id = "example.story-starts", name = "Leave Together", version = "1.0", api = "1.4",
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

local progress = assert(lf.save.data({}))
assert(lf.events.on("game.ready", function(event)
    if event.firstLoad then progress.seen = true end
end))
