-- SPDX-License-Identifier: MIT
local API = require "LivingFellowsAPI"
local lf = assert(API.addon {
    id = "example.placed-people", name = "Porch Lookout", version = "1.0", api = "1.4",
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

local progress = assert(lf.save.data({}))
assert(lf.events.on("game.ready", function(event)
    if event.firstLoad then progress.seen = true end
end))
