-- SPDX-License-Identifier: MIT
local W, SC = LFPlaceTest, LivingFellows
local addon, other, old = W.addon("places.family"), W.addon("places.neighbour"), W.addon("places.legacy", "1.3")
local moving = W.addon("places.relocating")
local identity = { forename = "Jo", surname = "Price", gender = "female" }
local members = { { identity = identity }, { identity = { gender = "male" } } }
assert(addon.groups.define { name = "family", kind = "household", spawn = "manual", members = members,
    protect = "building", clear = 4 })
assert(other.groups.define { name = "family", kind = "household", spawn = "manual", members = members })
assert(moving.groups.define { name = "family", kind = "household", spawn = "manual", members = members, clear = 4 })
local accepted, reason, path = addon.groups.define { name = "both", kind = "household", spawn = "manual", members = members,
    where = { at = { x = 1, y = 2, z = 0 } } }
assert(not accepted and reason == "group_definition_invalid" and path == "where")
LFGuideExamples.manual_family()
W.start()
assert(SC.AddonGroups.nextRandom(2) == nil, "manual groups entered the daily roll")
assert(addon.groups.get("family").state == "waiting" and not addon.groups.get("family").home)
local house = W.house(80, 100, { "kitchen", "bedroom" })
local reserved = W.house(95, 100, { "kitchen", "bedroom" })
assert(other.places.prepare { name = "claim", place = reserved.id, things = { { blood = 1, room = "bedroom" } } })
accepted, reason = addon.groups.place("family", reserved.id)
assert(not accepted and reason == "place_taken", "prepare did not reserve against groups.place")
assert(addon.groups.place("family", house.id))
assert(addon.groups.place("family", house.id))
assert(not addon.groups.place("family", "bogus"))
accepted, reason = other.groups.place("family", house.id)
assert(not accepted and reason == "place_taken", "groups.place did not reserve against another group")
accepted, reason = other.places.prepare { name = "block", place = house.id, things = { { blood = 1, room = "kitchen" } } }
assert(not accepted and reason == "place_taken", "groups.place did not reserve against prepare")
W.reload()
assert(addon.groups.get("family").state == "waiting" and addon.groups.get("family").home.x == 80)
local currentTemplates = SC.AddonGroups.placedTemplates
SC.AddonGroups.placedTemplates = function() return {} end
assert(SC.PlacedSites.reserves(SC.PlaceBuildings.bounds(house.id), "places.neighbour"),
    "the persisted waiting home lost its reservation without a loaded template")
SC.AddonGroups.placedTemplates = currentTemplates
assert(addon.places.prepare { name = "clues", place = house.id, things = { { blood = 1, room = "kitchen" } } })

local groups, created, clears, protections = {}, 0, 0, 0
SC.Actor = { checkBridge = function() return true end }
SC.Factions.placedHouseholdAt = function(square, _, owner)
    assert(owner == "places.family" and square.x == 80)
    return { id = house.id, anchor = { x = 80, y = 100, z = 0 }, interior = {
        { x = 80, y = 100, z = 0 }, { x = 81, y = 100, z = 0 } }, bounds = SC.PlaceBuildings.bounds(house.id) }
end
SC.Factions.placedHouseReady = function() end
SC.Factions.createAddonGroup = function(candidate, template, spawns)
    assert(candidate.id == house.id and #spawns == 2)
    local group = { id = "family_record", addon = { id = template.id }, house = candidate,
        members = { {}, {} }, lifecycle = "active" }
    assert(SC.AddonGroups.noteCreated(template, group))
    created, groups[group.id] = created + 1, group
    return group
end
SC.Factions.group = function(id) return groups[id] end
SC.PlaceClearing = { begin = function(area) assert(area.radius == 4) clears = clears + 1 return "clear" end,
    finished = function(job) return job == "clear" end }
SC.PlaceProtection = { startHome = function(id, owner, scope)
    assert(id == "places.family:family" and owner == "places.family" and scope == "building")
    protections = protections + 1
    return "protect"
end }

W.unloaded = true
SC.PlacedSites.pulse(W.player, 1000)
W.unloaded, W.seeAll = false, true
SC.PlacedSites.pulse(W.player, 4000)
SC.PlacedSites.pulse(W.player, 8000)
assert(clears == 1 and created == 0, "group appeared in view")
W.seeAll = false
SC.PlacedSites.pulse(W.player, 42000)
SC.PlacedSites.pulse(W.player, 44000)
assert(created == 1 and protections == 1 and addon.groups.get("family").state == "active")
accepted, reason = addon.groups.place("family", house.id)
assert(not accepted and reason == "group_already_created")
W.reload()
SC.PlacedSites.pulse(W.player, 50000)
assert(created == 1)

local actorSquare
SC.Actor.beginSpawn = function(square) actorSquare = square return "ticket" end
SC.SpawnSafety.checkArrival = function() return true end
SC.Persistence = { stagePeopleJournal = function() return true end }
SC.PeopleSetup.profile = function() return {} end
local request = { how = "appear", recruited = true, identity = identity, at = { place = house.id, room = "BeDrOoM" } }
W.square(81, 100, 0).visible = true
local handle, why = addon.people.spawn(request)
assert(handle and actorSquare and actorSquare.room == "bedroom" and not actorSquare.visible, tostring(why))
request.how = "walk_in"
handle, why, path = addon.people.spawn(request)
assert(not handle and why == "spawn_invalid" and path == "at")
request.how = "appear"
assert(not old.people.spawn(request), "API 1.3 accepted a building arrival")
W.unloaded = true
handle, why, path = addon.people.spawn(request)
assert(not handle and why == "square_unavailable" and path == "at")
W.unloaded = false
request.at = { place = house.id }
assert(addon.people.spawn(request) and actorSquare.room == "kitchen")

W.house(120, 100, { "kitchen", "bedroom" })
SC.Lifecycle.notify("game.ready", {})
W.drain()
assert(SC.AddonGroups.status("yourname.manual-family:family").home.x == 120)

local first = W.house(145, 100, { "kitchen" })
local second = W.house(155, 100, { "kitchen" })
local third = W.house(165, 100, { "kitchen" })
local fourth = W.house(175, 100, { "kitchen" })
local movingId = "places.relocating:family"
assert(moving.groups.place("family", first.id))
W.owned = { [first.id] = "places.relocating" }
accepted, reason = moving.groups.place("family", second.id)
assert(not accepted and reason == "place_taken", "the owner's own claim should not allow a move")

local clearAt, cancelledAt
SC.Factions.placedHouseholdAt = function(square, home, owner)
    assert(owner == "places.relocating" and square.x == home.x)
    return { id = home.place, anchor = home, interior = { home, { x = home.x, y = home.y + 1, z = 0 } },
        bounds = SC.PlaceBuildings.bounds(home.place) }
end
SC.PlaceClearing = {
    begin = function(area) clearAt = area.x return area end,
    finished = function() return false end,
    cancel = function(area) cancelledAt = area.x end,
}
W.player.x = 150
SC.PlacedSites.pulse(W.player, 60000)
assert(clearAt == 145 and SC.PlacedSites.waitingReason(movingId) == "clearing")

W.owned[first.id] = "places.neighbour"
second.rejected = "home_safehouse"
accepted, reason = moving.groups.place("family", second.id)
assert(not accepted and reason == "place_taken" and moving.groups.get("family").home.x == 145)
second.rejected = nil
W.rejectWrite = function(value)
    for _, row in ipairs(value.manualGroups or {}) do
        if row.id == movingId and row.place == second.id then return true end
    end
end
accepted, reason = moving.groups.place("family", second.id)
assert(reason == "api_unavailable", "a foreign claim must allow a new home to reach the save")
assert(not accepted and moving.groups.get("family").home.x == 145
    and not cancelledAt, "failed save changed the home or cancelled its work")
W.rejectWrite = nil
assert(moving.groups.place("family", second.id), "a foreign claim must allow a new home")
assert(cancelledAt == 145 and SC.PlacedSites.waitingReason(movingId) == nil, "the old home's attempt was retained")
SC.PlacedSites.pulse(W.player, 60001)
assert(clearAt == 155, "the group did not start fresh at its new home")
assert(not SC.PlacedSites.reserves(SC.PlaceBuildings.bounds(first.id), "places.neighbour"))
assert(SC.PlacedSites.reserves(SC.PlaceBuildings.bounds(second.id), "places.neighbour"))
W.reload()
assert(moving.groups.get("family").home.x == 155)

W.square(155, 101, 0).burned = true
assert(moving.groups.place("family", third.id), "a burned home must allow a new home")
assert(SC.PlaceBuildings.resolve(third.id), "cache the next home before removing it from map metadata")
for index, building in ipairs(W.buildings) do
    if building == third then table.remove(W.buildings, index) break end
end
assert(moving.groups.place("family", fourth.id), "an unresolved home must allow a new home")
W.reload()
assert(moving.groups.get("family").home.x == 175)
accepted, reason = addon.groups.place("family", first.id)
assert(not accepted and reason == "group_already_created")
SC_TEST_REPORT = "API_PLACES_ARRIVALS_PASS"
