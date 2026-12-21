-- SPDX-License-Identifier: MIT
local API = require "LivingFellowsAPI"
local lf = assert(API.addon {
    id = "fixture.search-kit", name = "Search Kit Fixture", version = "1.0.0", api = "1.2",
})
assert(lf.supplies.define {
    name = "herbs", label = "Gather herbs",
    items = { "Base.Plantain", "tag:base:herbaltea" },
})
assert(lf.events.on("trip.departed", function(payload)
    assert(payload.kind == "scout" and payload.category == nil,
        "the kit stock Scout sample must keep its original event payload")
end))
