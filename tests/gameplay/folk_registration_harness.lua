-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local O, U, F = SC.Oddballs, SC.GameplayUtil, SC.Factions
local captured = SC_TEST_CAPTURED_LOCALS
local definitions = captured.SCOddballs.definitions
local pollSpawn = captured.SCFactions.pollSpawn
local id = "fixture.folk:sample"
local stockId = "window_spiffo_kevin"
local roomName = "clothingstore"

assert(#definitions == 83 and #SC_TEST_FOLK_REGISTRATION_MESSAGES == 0)
for _, row in ipairs(definitions) do
    assert(O.definition(row.id) == row, "stock definition failed validation: " .. row.id)
end

local function resident(key, room)
    return {
        id = key, name = "Registration Sample", recruitment = true,
        identity = { forename = "June", surname = "Sample", gender = "female" },
        archetype = "oddball_resident", kind = "resident", rooms = { [room] = true },
    }
end

local function reject(row, behavior, reason, field)
    local ok, problem, detail = O.add(row, behavior)
    assert(ok == false and problem == reason and (field == nil or detail == field),
        "wrong refusal for " .. row.id .. ": " .. tostring(problem) .. " / " .. tostring(detail))
    assert(O.definition(row.id) == nil and #definitions == 83,
        "refused definition changed registry: " .. row.id)
end

local candidate = resident(id, roomName)
candidate.inventedField = true
reject(candidate, {}, "folk_definition_invalid", "inventedField")
candidate.inventedField = nil
candidate.name = 17
reject(candidate, {}, "folk_definition_invalid", "name")
candidate.name = "Registration Sample"
candidate.roomGuard = true
reject(candidate, {}, "folk_definition_invalid", "roomGuard")
candidate.roomGuard = nil
candidate.scene = { radius = 10 }
reject(candidate, {}, "folk_definition_invalid", "scene")
candidate.scene = nil
reject(resident("fixture_without_namespace", roomName), {}, "folk_definition_invalid", "id")
reject(candidate, { onRetire = function() end }, "folk_behavior_invalid", "onRetire")
reject(candidate, { onSpawn = true }, "folk_behavior_invalid", "onSpawn")

local calls = { spawn = 0, guard = 0, scene = 0, draw = 0 }
local player = { x = 100, y = 100, z = 0, getPlayerNum = function() return 0 end }
local actor = { id = "registration-actor" }
local behavior = {
    onSpawn = function(group, value)
        assert(group.oddball.id == id and value == actor)
        calls.spawn = calls.spawn + 1
        return true
    end,
    intentFor = function(value, viewer, snapshot, group)
        assert(value == actor and viewer == player and group.oddball.id == id and snapshot.threatCount == 0)
        return { mode = "hold_position", priority = 30 }
    end,
    update = function(value, viewer, _, intent, group)
        assert(value == actor and viewer == player and group.oddball.id == id and intent.priority == 30)
        return true, "sample_update"
    end,
    canRecruit = function(group) return group.oddball.id == id end,
}

assert(O.add(candidate, behavior) == true)
local registered = O.definition(id)
assert(registered and registered.roomGuard == false)
candidate.rooms[roomName] = nil
candidate.identity.forename = "Mutated"
behavior.onSpawn = function() error("uncommitted callback replaced the installed one") end
assert(registered.identity.forename == "June" and registered.rooms[roomName] == true,
    "changed registration input reached the admitted definition")

local alternateId = "another.folk:sample"
assert(O.add(resident(alternateId, "fixture-unused"), {
    canRecruit = function() return false end,
}) == true and O.definition(alternateId) ~= nil)
assert(O.canRecruit({ oddball = { id = id } }))
assert(O.canRecruit({ oddball = { id = alternateId } }) == false, "namespaces shared callback state")
local duplicate, duplicateReason = O.add(resident(id, "duplicate-room"), {})
assert(duplicate == false and duplicateReason == "folk_name_taken" and O.definition(id) == registered,
    "duplicate definition changed the installed row")
for number = 3, 32 do
    assert(O.add(resident("fixture.folk:spare" .. tostring(number), "fixture-unused"), {}) == true)
end
local overflowId = "fixture.folk:overflow"
local overflow, overflowReason = O.add(resident(overflowId, roomName), {})
assert(overflow == false and overflowReason == "folk_limit_reached"
    and O.definition(overflowId) == nil and #definitions == 115,
    "33rd added definition crossed the cap or leaked into the pool")
assert(O.seal() == true)

-- Supply loaded geometry and a native actor ticket. Selection, faction
-- creation, spawn receipts and behavior dispatch all use the real modules.
local room = { getName = function() return roomName end }
local building = {}
U.position = function(value) return value and value.x, value and value.y, value and value.z end
U.canSee = function() return false end
U.isClearActorSpawnSquare = function(square) return square ~= nil end
U.isSafeSpawnSquare = U.isClearActorSpawnSquare
U.gridSquare = function(x, y, z)
    if z ~= 0 then return nil end
    return {
        x = x, y = y, z = z,
        getBuilding = function() return building end,
        getRoom = function() return room end,
        isCanSee = function() return false end,
    }
end
F.oddballHouseAt = function(square)
    local post = { x = square.x, y = square.y, z = 0 }
    return { id = "registration-shop", anchor = post, interior = { post }, openings = {},
        bounds = { x1 = post.x, y1 = post.y, x2 = post.x + 2, y2 = post.y + 2, z = 0 } }
end

SC.Config._setForTests("oddballsEnabled", true)
SC.Config._setForTests("oddballFirstEligibleDay", 0)
SC.Config._setForTests("oddballMaxActive", 2)
SC.Config._setForTests("oddballScanSampleBudget", 12)
SC_TEST_CLOCK = 1000
function getGameTime()
    return { getWorldAgeHours = function() return 0 end }
end
function ZombRand(count)
    calls.draw = calls.draw + 1
    assert(count == 2, "one stock and one added Folk should share the ordinary pool, got " .. tostring(count))
    return count - 1
end

local ticket = {}
local record = { actor = actor }
SC.Registry = { byId = function(actorId) return actorId == actor.id and record or nil end }
U.idOf = function(value) return value.id end
SC.Actor = {
    checkBridge = function() return true end,
    beginSpawn = function(square, profile)
        assert(square.x ~= nil and profile.recruited == false)
        assert(profile.identity.forename == "June" and profile.state.order.current == "faction_duty")
        assert(profile.initialize(actor, record) == true)
        return ticket
    end,
    pollSpawn = function(value)
        assert(value == ticket)
        return actor
    end,
}
local function guard()
    calls.guard = calls.guard + 1
    return true
end
SC.OddballRoomGuard = { register = guard, pulse = guard, release = guard }
O.secureScene = function()
    calls.scene = calls.scene + 1
    return 0, 0, true
end

local admitted, groupId = O.pulse(player, SC_TEST_CLOCK)
assert(admitted == true and calls.draw == 1, "ordinary Folk pulse did not select the added row: " .. tostring(groupId))
local group = assert(F.group(groupId))
assert(group.oddball.id == id and group.oddball.site.room == roomName
    and group.oddball.spawned == false and group.discovered == false and #group.members == 1,
    "ordinary pulse did not queue the undiscovered add-on resident")
assert(group.members[1].spawnQueued == true and O.export().pending.groupId == group.id)
assert(pollSpawn(player) == true, "queued Folk did not reach native spawn")
assert(pollSpawn(player) == true, "native spawn result did not reach the authored callback")
local receipt = O.export()
assert(receipt.pending == nil and receipt.seeded[id].groupId == group.id and group.oddball.spawned == true
    and group.members[1].actorId == actor.id and group.members[1].spawnFailure == nil
    and record.factionId == group.id and calls.spawn == 1,
    "ordinary spawn did not commit the native actor and namespaced callback")
assert(O.pulseGroup(group, player, SC_TEST_CLOCK) == true)
local intent = assert(O.intentFor(actor, player, { threatCount = 0 }, group))
assert(intent.kind == "faction" and intent.factionId == group.id and intent.mode == "hold_position")
local handled, result = O.update(actor, player, {}, intent, group)
assert(handled == true and result == "sample_update")
assert(O.approachPreparation(id) == nil and calls.guard == 0 and calls.scene == 0,
    "added Folk entered a stock scene guard or zombie clearing path")
assert(O.definition(stockId).identity.forename == "Kevin", "added Folk altered the stock pool definition")

-- Repeat the real random arrival at the same mixed site in a fresh
-- world. The story leaves only the registered add-on ticket in the pool.
local scenarios = SC.Scenarios
SC.Scenarios = { blocks = function() return true end }
F.reset()
O.reset()
function ZombRand(count)
    calls.draw = calls.draw + 1
    assert(count == 1, "the story removes the stock ticket from a mixed Folk pool")
    return 0
end
local added, nextGroup = O.pulse(player, SC_TEST_CLOCK)
assert(added and calls.draw == 2 and F.group(nextGroup).oddball.id == id, "the story permits the authored random Folk")
assert(pollSpawn(player) and pollSpawn(player) and calls.spawn == 2, "the authored Folk reaches its body under the veto")
assert(O.pulseGroup(F.group(nextGroup), player, SC_TEST_CLOCK) == true, "an existing Folk still runs")
-- Yield with both candidates discovered, then suspend the stock one
-- before drawing. This exercises the final check on a retained ticket.
F.reset()
O.reset()
local sampled, houseAt = 0, F.oddballHouseAt
F.oddballHouseAt = function(...)
    sampled = sampled + 1
    return houseAt(...)
end
SC.Scenarios.blocks = function(name) return name == "households" end
local _, _, pending = O.pulse(player, SC_TEST_CLOCK, function() return sampled < 2 and 1 or 0 end)
F.oddballHouseAt = houseAt
assert(pending == true and calls.draw == 2, "the ordinary mixed pool yields after discovering both candidates")
SC.Scenarios.blocks = function(name) return name == "strangeFolk" end
function ZombRand(count)
    calls.draw = calls.draw + 1
    assert(count == 5 - calls.draw, "the retained stock ticket is drawn first and then excluded")
    return 0
end
added, nextGroup = O.pulse(player, SC_TEST_CLOCK)
assert(added and calls.draw == 4 and F.group(nextGroup).oddball.id == id, "a stale LF ticket cannot seed a stock Folk")
SC.Scenarios = scenarios
SC_TEST_REPORT = "FOLK_REGISTRATION_PASS stock=83 admitted=32 cap=32 pool=stock_and_added native_spawn=committed guard=0"
