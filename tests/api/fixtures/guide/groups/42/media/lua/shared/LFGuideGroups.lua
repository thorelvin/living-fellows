-- SPDX-License-Identifier: MIT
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

local progress = assert(lf.save.data({}))
assert(lf.events.on("game.ready", function(event)
    if event.firstLoad then progress.seen = true end
end))
