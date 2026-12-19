-- SPDX-License-Identifier: MIT
local api = require "LivingFellowsAPI"
local handle = assert(api.addon {
    id = "fixture.event-runtime", name = "Event runtime fixture", version = "1.0", api = "1.0",
})
local observed = { handle = handle, ready = 0, orders = 0 }
assert(handle.events.on("game.ready", function() observed.ready = observed.ready + 1 end))
assert(handle.events.on("order.changed", function() observed.orders = observed.orders + 1 end))
AddonEventRuntimeFixture = observed
