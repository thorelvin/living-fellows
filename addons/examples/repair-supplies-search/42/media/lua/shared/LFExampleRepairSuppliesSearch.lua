-- SPDX-License-Identifier: MIT

local api = require "LivingFellowsAPI"
if not api then return end

local lf, reason = api.addon {
    id = "example.repair-search",
    name = "Repair Supplies Search",
    version = "1.0.0",
    api = "1.2",
}
if not lf then
    print("[Repair Supplies Search] " .. tostring(reason))
    return
end

assert(lf.supplies.define {
    name = "repair_supplies",
    label = "Repair supplies",
    items = { "Base.NailsBox", "Base.Woodglue", "Base.Twine" },
})

local category = "example.repair-search:repair_supplies"
assert(lf.events.on("trip.departed", function(event)
    if event.category == category then
        print("[Repair Supplies Search] departed " .. event.trip)
    end
end))
assert(lf.events.on("trip.returned", function(event)
    if event.category == category then
        print("[Repair Supplies Search] returned " .. event.trip .. " (" .. event.outcome .. ")")
    end
end))
