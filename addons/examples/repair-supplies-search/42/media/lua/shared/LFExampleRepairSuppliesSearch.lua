-- SPDX-License-Identifier: MIT

-- Adds one choice to the list of things a search expedition can look for, and
-- prints when such a trip leaves and comes home.
-- To make your own: change the id, the name, the label and the three item
-- types. "category" further down is the id and the name together.
local api = require "LivingFellowsAPI"
if not api then return end

-- Sign in first. Without lf there is nothing more to do here.
local lf, reason = api.addon {
    id = "example.repair-search",
    name = "Repair Supplies Search",
    version = "1.0.0",
    api = "1.0",
}
if not lf then
    print("[Repair Supplies Search] " .. tostring(reason))
    return
end

-- "items" uses full item types, such as Base.Twine. The name a player sees in
-- the game won't work here.
assert(lf.supplies.define {
    name = "repair_supplies",
    label = "Repair supplies",
    items = { "Base.NailsBox", "Base.Woodglue", "Base.Twine" },
})

-- Events use the full name: your add-on ID, a colon, then the name above.
local category = "example.repair-search:repair_supplies"
-- Every trip sends this event, also those of other add-ons. Check the category
-- first, or you react to somebody else's trip.
assert(lf.events.on("trip.departed", function(event)
    if event.category == category then
        print("[Repair Supplies Search] departed " .. event.trip)
    end
end))
-- "outcome" says how the trip ended. Don't assume everyone found something.
assert(lf.events.on("trip.returned", function(event)
    if event.category == category then
        print("[Repair Supplies Search] returned " .. event.trip .. " (" .. event.outcome .. ")")
    end
end))
