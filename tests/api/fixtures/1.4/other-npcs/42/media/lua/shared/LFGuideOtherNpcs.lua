-- SPDX-License-Identifier: MIT
local API = require "LivingFellowsAPI"
local lf = assert(API.addon {
    id = "example.other-npcs", name = "Road Watch", version = "1.0", api = "1.4",
})

assert(lf.npcs.define {
    name = "road_watch",
    modDataKey = "RoadWatch_IsGuard",
    hostileKey = "RoadWatch_AttacksParty",
})

local progress = assert(lf.save.data({}))
assert(lf.events.on("game.ready", function(event)
    if event.firstLoad then progress.seen = true end
end))
