-- SPDX-License-Identifier: MIT
-- Exercise the production expedition publishers and the public event queue.
local SC = LivingFellows
local E, P, API, Host = SC.Expedition, SC.ExpeditionPhases, SC.API, SC.ApiHost
local named, removed = "fixture.herbs:plants", "fixture.herbs:roots"
local function actor(id, x, y)
    return {
        id = id, x = x, y = y,
        getX = function(self) return self.x end,
        getY = function(self) return self.y end,
        getZ = function() return 0 end,
        isDead = function() return false end,
    }
end

local player = actor("player", 100, 100)
local crew = actor("sc-trip-crew", 103, 100)
local member = { id = crew.id, actor = crew }
local slot
SC.GameplayUtil = {
    nameOf = function() return "Crew" end,
    nowMs = function() return 1000 end,
    position = function(value) return value.x, value.y, 0 end,
}
SC.Registry = {
    byId = function(id) if id == member.id then return member end end,
    isActive = function(value, id) return value == crew and id == member.id end,
    isValidId = function(id) return id == member.id end,
}
SC.BaseLife = { active = function() return {} end }
SC.ViewSession = {
    owner = function() return slot and "expedition" or nil end,
    slotSqlId = function() return slot and 2 or nil end,
    rememberSlotSqlId = function(sqlId) assert(sqlId == 2) end,
    claim = function(owner, value)
        assert(owner == "expedition" and slot == nil)
        slot = value
        return true
    end,
    adopt = function(owner, value, sqlId)
        return owner == "expedition" and slot == value and sqlId == 2
    end,
    released = function() return true end,
}
local function release()
    slot = nil
    return true
end
SCSplitScreenProbe = {
    isLeader = function(value) return slot ~= nil and slot == value end,
    leaderSqlId = function() return 2 end,
    canReleaseJoinedLeader = function() return slot == crew end,
    persistJoinedLeaderSlotForReuse = function() return 2 end,
    releaseJoinedLeader = release,
    releaseForWorldExit = release,
}
function destroyPlayerData() end
function getSpecificPlayer(index) return index == 0 and player or index == 1 and slot or nil end

for _, category in ipairs({ named, removed }) do
    assert(SC.SupplyCategories.add({ id = category, label = "Plants", items = { "Base.Plantain" } }))
end
SC.SupplyCategories.seal()

local pulse
Host.startRuntime({
    lowestStockPriority = function() return 2 end,
    register = function(_, _, _, callback) pulse = callback return true end,
    unregister = function() pulse = nil return true end,
})
local writer = assert(API.addon({ id = "fixture.a", name = "Writer", version = "1", api = "1.0" }))
local reader = assert(API.addon({ id = "fixture.b", name = "Reader", version = "1", api = API.version }))
local observed = {}
for _, event in ipairs({ "trip.departed", "trip.returned" }) do
    local name = event
    assert(writer.events.on(name, function(payload)
        payload.category, payload.members[1] = "fixture.a:changed", "sc-altered"
    end))
    assert(reader.events.on(name, function(payload)
        observed[#observed + 1] = { name = name, payload = payload, active = E.current() }
    end))
end
assert(Host.seal())
SC.State = { active = true }

local function start(category)
    local okay, active = E.start({ member }, {
        kind = "search", travelMode = "straight",
        destination = { x = 145, y = 100, z = 0 },
        request = { category = category, quantity = 2 },
    })
    assert(okay, tostring(active))
    return active
end

local function finish()
    P.restore(E.current().scout, "awaiting_player")
    local okay, reason = E.finishAtPlayer(player)
    assert(okay and reason == "returned", tostring(reason))
end

local function pair(category, active)
    local prior = #observed
    finish()
    assert(#observed == prior, "trip events must enqueue without invoking listeners inline")
    pulse(0, 3)
    assert(#observed == prior + 2, "departure and return must both reach the public queue")
    local outgoing, incoming = observed[prior + 1], observed[prior + 2]
    assert(outgoing.name == "trip.departed" and incoming.name == "trip.returned" and not incoming.active,
        "the return event must arrive after the real expedition commits")
    for _, event in ipairs({ outgoing, incoming }) do
        local value = event.payload
        assert(value.kind == "search" and value.trip == active.radioSession and value.category == category,
            "public Search identity changed at " .. event.name)
        assert(#value.members == 1 and value.members[1] == member.id,
            "an earlier listener changed the next listener's crew")
        local keys = 0
        for _ in pairs(value) do keys = keys + 1 end
        local expected = (event.name == "trip.returned" and 4 or 3) + (category and 1 or 0)
        assert(keys == expected, "stock payload keys or named extension changed")
    end
    assert(outgoing.payload.outcome == nil and incoming.payload.outcome == "returned")
end

pair(nil, start("food"))
pair(named, start(named))

-- Save a real named departure, then expose the same registry as a cold load
-- after that registration has gone away. The saved trip itself is untouched.
local active = start(removed)
local saved = assert(E.export())
assert(E.prepareReset() and E.reset())
local missingBefore = SC.SupplyCategories.isMissingAddon
SC.SupplyCategories.isMissingAddon = function(id) return id == removed or missingBefore(id) end
SC.SupplyCategories.requestIds[removed] = nil
assert(E.restore(saved))
assert(E.current().orphanedTrip.id == removed and E.current().scout.kind == "scout",
    "the missing Search category must use the ordinary Scout return controller")
slot = crew
local resumed, reason = E.pulse()
assert(resumed and reason == "expedition_resumed", tostring(reason))
pair(removed, active)

-- Verify validation and a snapshot of a real bus payload captured at enqueue.
local before = #observed
local input = { trip = "fixture:fixture", kind = "search", members = { member.id }, category = named }
SC.Lifecycle.notify("trip.departed", input)
input.members[1], input.category = "sc-changed", removed
SC.Lifecycle.notify("trip.departed", { trip = "fixture:invalid-id", kind = "search", members = { member.id }, category = "food" })
SC.Lifecycle.notify("trip.departed", { trip = "fixture:invalid-kind", kind = "wood", members = { member.id }, category = named })
pulse(0, 3)
local received = observed[before + 1] and observed[before + 1].payload
assert(#observed == before + 1 and received and received.category == named and received.members[1] == member.id,
    "malformed payload escaped validation or publish-time data was mutable")
print("API_TRIP_EVENT_PASS stock=1 named=1 orphan=1")
