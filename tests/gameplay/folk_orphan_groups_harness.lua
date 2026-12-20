-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local O, F, U = SC.Oddballs, SC.Factions, SC.GameplayUtil
local liveId, pendingId = "living-orphan", "waiting-orphan"
local viewer = { x = 10, y = 30, z = 0 }
local memberActor = { x = 30, y = 30, z = 0, seen = true, square = { x = 30, y = 30, z = 0 } }
local activeRecords, hiddenSquare, diagnostics, roomGuard = {}, { x = 45, y = 50, z = 0, seen = true }, {}, 0
local removed, retiredPending, readyToRemove = 0, 0, false
local secondary, secondarySees = {}, true
function getNumActivePlayers() return 2 end
function getSpecificPlayer(index) if index == 0 then return viewer end return secondary end
U.isDead = function(value) return value == nil end
U.canSee = function(observer, target)
    return (observer == viewer and target.seen == true)
        or (observer == memberActor and target == viewer and memberActor.seen)
        or (observer == secondary and target == hiddenSquare and secondarySees)
end
U.position = function(value) return value and value.x, value and value.y, value and value.z end
U.distance = function(a, b)
    return a and b and math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) or math.huge
end
U.gridSquare = function(x, y, z)
    if x == hiddenSquare.x and y == hiddenSquare.y then return hiddenSquare end
    return { x = x, y = y, z = z }
end
U.isClearActorSpawnSquare = function(square) return square ~= nil end
U.isSafeSpawnSquare = U.isClearActorSpawnSquare
SC.Registry = { byId = function(id) return activeRecords[id] end, records = function() return {} end,
    idOf = function(actor) if actor == memberActor then return liveId end end,
    isValidId = function(value) return type(value) == "string" end }
SC.Actor = { remove = function(actor)
    assert(actor == memberActor and readyToRemove == true, "removed a visible or foreign actor")
    activeRecords[liveId] = nil
    removed = removed + 1
    return true
end }
SC.Persistence = {
    pendingFactionPosition = function(id, groupId)
        if id == pendingId and groupId ~= nil then return hiddenSquare.x, hiddenSquare.y, 0 end
    end,
    retirePendingFactionActor = function(id)
        if id == pendingId then retiredPending = retiredPending + 1 end
        return true
    end,
}
SC.Diagnostics = { report = function(_, id, message, reason)
    diagnostics[#diagnostics + 1] = { id = id, message = message, reason = reason }
end }
local function guard() roomGuard = roomGuard + 1 end
SC.OddballRoomGuard = { pulse = guard, register = guard, release = guard, abort = guard }

local function newGroup(slug, x, y, memberId)
    local point = { x = x, y = y, z = 0 }
    local id = "fixture.orphan:" .. slug
    local house = { id = slug, anchor = point, interior = { { x = x, y = y, z = 0 } }, openings = {},
        bounds = { x1 = x, y1 = y, x2 = x + 2, y2 = y + 2, z = 0 } }
    local group, reason = F.createOddballGroup({ kind = "resident", room = "kitchen", house = house,
        spawn = point, anchor = point }, {
        id = id, name = "Orphan " .. slug, identity = { forename = "Orphan", surname = slug, gender = "female" },
        archetype = "oddball_resident", kind = "resident", recruitment = true,
    })
    assert(group, tostring(reason))
    group.members[1].actorId, group.oddball.spawned = memberId, true
    return group
end

local pending = newGroup("waiting", 30, 42, pendingId)
local active = newGroup("living", 30, 30, liveId)
assert(F.forceStanding(active.id, "Hostile"))
local prepared = assert(F.export())
assert(F.restore(prepared))
pending, active = assert(F.group(pending.id)), assert(F.group(active.id))
activeRecords[liveId] = { id = liveId, actor = memberActor, recruited = false, factionId = active.id }

assert(O.isMissingAddon(pending) and O.isMissingAddon(active))
assert(O.intentFor(memberActor, viewer, {}, active) == nil)
assert(active.standing == "Hostile" and active.lifecycle == "hostile"
    and assert(F.hostileTargetFor(memberActor, viewer)).actor == viewer,
    "cold restored hostile orphan needs a visible human target for this control")
local fallback = assert(SC.FactionBehavior.intentFor(memberActor, viewer, { threatCount = 0 }))
assert(fallback.mode == "oddball_idle" and fallback.humanThreat == nil,
    "hostile missing add-on group must idle instead of attacking the visible player")
assert(O.pulseGroup(active, viewer, 0) == false)
assert(O.spawned(active, memberActor) == true and roomGuard == 0)
assert(O.pulseMissingAddon(pending, viewer, 0) == false)
hiddenSquare.seen = false
assert(O.pulseMissingAddon(pending, viewer, 3000) == false and retiredPending == 0,
    "visible pending orphan retired without first being unseen")
assert(O.pulseMissingAddon(active, viewer, 0) == false)
assert(O.pulseMissingAddon(active, viewer, 3000) == false and removed == 0,
    "visible native orphan was removed")
memberActor.seen = false
assert(O.pulseMissingAddon(active, viewer, 3500) == false)
memberActor.seen = true
assert(O.pulseMissingAddon(active, viewer, 6000) == false, "seeing the actor did not restart the unseen interval")
memberActor.seen, secondarySees = false, false
assert(O.pulseMissingAddon(pending, viewer, 6500) == false)
assert(O.pulseMissingAddon(active, viewer, 6500) == false)
assert(O.pulseMissingAddon(pending, viewer, 8499) == false)
assert(O.pulseMissingAddon(active, viewer, 8499) == false)
readyToRemove = true
-- Supply the one unfinished return through the Trade boundary. Real
-- FolkExchange and orphan/faction retirement decide when it may settle.
local item = { type = "Base.Nails" }
local pendingReturn, returnedItem, returnReady, attempts = item, nil, false, 0
SC.Trade = {
    hasPendingFaction = function(id) return id == active.id and pendingReturn ~= nil end,
    recoverPending = function(player, budget)
        assert(player == viewer and budget == U.config("tradeRecoveryPerPulse"))
        assert(removed == 0 and pendingReturn == item)
        attempts = attempts + 1
        if not returnReady then return false end
        returnedItem, pendingReturn = pendingReturn, nil
        return true
    end,
}
assert(O.pulseMissingAddon(pending, viewer, 8500) == true and retiredPending == 1 and attempts == 0)
local retired, reason = O.pulseMissingAddon(active, viewer, 8500)
assert(retired == false and reason == "folk_trade_recovery_pending" and removed == 0 and attempts == 1
    and active.lifecycle ~= "destroyed" and activeRecords[liveId] and pendingReturn == item,
    "unseen orphan retired while its Folk item return was still pending")
retired, reason = O.pulseMissingAddon(active, viewer, 8800)
assert(retired == false and reason == "folk_trade_recovery_pending"
    and removed == 0 and attempts == 2 and returnedItem == nil,
    "unseen orphan did not stay through an unsuccessful Folk return")
returnReady = true
assert(O.pulseMissingAddon(active, viewer, 9000) == true and removed == 1
    and attempts == 3 and pendingReturn == nil and returnedItem == item,
    "unseen orphan did not retire after returning the exact item")
assert(pending.lifecycle == "destroyed" and active.lifecycle == "destroyed")
assert(O.pulseMissingAddon(active, viewer, 9999) == false and removed == 1)
assert(O.export().retired[active.oddball.id] == "addon_missing"
    and O.export().retired[pending.oddball.id] == "addon_missing"
    and #diagnostics == 2 and diagnostics[1].reason == "addon_missing"
    and diagnostics[2].reason == "addon_missing" and roomGuard == 0,
    "orphan settlement did not commit one retirement per group")
SC_TEST_REPORT = "FOLK_ORPHAN_GROUPS_PASS primary_and_secondary_visible=kept continuous_unseen_ms=2000 pending=settled native=settled trade=waited_and_returned hostile=idle_then_retired logs=2 room_guard=0"
