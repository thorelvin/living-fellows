-- SPDX-License-Identifier: MIT
local SC, clock, hour = LivingFellows, 0, 12
local records, seen, events, logs, speeches, fates = {}, {}, {}, {}, {}, {}
local player, other = { id = "player" }, { id = "other" }
local nativeRemovals, pendingCount, refusal, fateReadable = 0, 0, false, true
local knownOwners = { ["example.woods"] = true }
getGameTime = function() return { getWorldAgeHours = function() return hour end } end
getSpecificPlayer = function(slot) return slot == 0 and player or slot == 1 and other or nil end
SC.GameplayUtil = {
    isDead = function(actor) return actor.dead == true end,
    nowMs = function() return clock end,
    squareOf = function(actor) return actor end,
    canSee = function(observer, target) return seen[observer.id] == target end,
    gridSquare = function(x, y, z) if x == 100 then return { x = x, y = y, z = z } end end,
    unseenDepartureDelay = function(visible, previous, now)
        if visible then return nil, false end
        previous = previous or now
        return previous, now - previous >= 2000
    end,
}
SC.Actor = { remove = function(actor)
    nativeRemovals = nativeRemovals + 1
    if refusal == "prepare" then return false, "native_preflight_refused" end
    if refusal == true then records[actor.id].runtime.removalPending = true; return false, "cleanup_pending" end
    records[actor.id] = nil
    return true
end }
SC.Registry = { byId = function(id) return records[id] end, records = function()
    local result = {}
    for _, record in pairs(records) do result[#result + 1] = record end
    return result
end }
SC.Dialogue = { has = function() return true end, say = function(actor, topic)
    speeches[#speeches + 1] = { actor = actor, topic = topic }
    return true
end }
SC.Diagnostics = { report = function(_, id, topic, detail)
    logs[#logs + 1] = { id = id, topic = topic, detail = detail }
end }
SC.People = {
    personFate = function(subject) return fates[subject.id] end,
    markFate = function(subject, fate)
        if not fateReadable then return false end
        fates[subject.id] = fate
        return true
    end,
}
SC.Persistence = { pendingStrangerCount = function() return pendingCount end }
SC.Lifecycle = { has = function() return true end, notify = function(channel, payload)
    events[#events + 1] = { channel = channel, value = payload }
    SC.PeopleStrangers.pulse()
end }
SC.Factions = {
    group = function(id)
        if id == "sf-addon" then return { oddball = { id = "example.woods:hermit" } } end
        if id == "sf-stock" then return { oddball = { id = "stock_hermit" } } end
    end,
    affiliation = function(record)
        if not record.factionId then return nil end
        local group = SC.Factions.group(record.factionId)
        local id = record.id == "sc-stale-folk" and "sc-other-member" or record.id
        return group and { group = group, member = { actorId = id } } or nil
    end,
}
SC.CompanionView = { snapshot = function(id, _, public, includePeople)
    assert(public and includePeople and records[id])
    return { id = id, activity = "moving", order = "wander", role = "generalist" }
end }

local S = assert(SC.PeopleStrangers)
local owner = "example.woods"
local function actor(id, source, key)
    local result = { id = id, source = source, key = key, recruited = false,
        actor = { id = id }, runtime = {} }
    records[id] = result
    return result
end
local function request(duration, callback)
    return { owner = owner, recruited = false, stayGameHours = duration, canRecruit = callback,
        greeting = "example.woods:greeting", refusal = "example.woods:refusal" }
end

local callbackCalls = 0
local options = assert(S.validate(request(nil, function(id)
    callbackCalls = callbackCalls + 1
    assert(id == "sc-first" and not S.canRecruit(records[id]), "reentrant callback ran as another request")
    if callbackCalls == 1 then error("fixture callback error") end
    return callbackCalls == 3
end)))
assert(options.hours == 24, "default stay must use native world hours")
assert(not S.validate(request(0)) and not S.validate(request(73)) and not S.validate(request(0/0)))
assert(not S.validate({ owner = owner, recruited = true, stayGameHours = 1 }))
assert(not S.validate({ owner = owner, recruited = false, greeting = "another.owner:greeting" }))
local first = actor("sc-first", owner, "woodsman")
assert(S.initialize(first, options) and first.personStayUntil == 36 and first.personRecruitGuarded == true)
S.activated(first, options)
local stock = actor("sc-stock", "builtin")
assert(not S.is(stock) and S.canRecruit(stock))
-- Four add-on strangers at once, all add-ons together (0.27.471; two before).
assert(S.canAdmit(2) and not S.canAdmit(3), "one active and three reserved strangers must take all four add-on slots")
pendingCount = 3
assert(not S.canAdmit(0), "cold parked strangers count before native activation")
pendingCount = 0
assert(S.get(first.id).recruited == false and S.get(first.id).order == nil
    and S.get(first.id).activity == nil and S.get(first.id).role == nil)

S.greet(first.id)
S.greet(first.id)
assert(#speeches == 1 and speeches[1].topic == "example.woods:greeting")
assert(not S.canRecruit(first) and not S.canRecruit(first) and S.canRecruit(first) and callbackCalls == 3)
assert(#speeches == 2 and speeches[2].topic == "example.woods:refusal" and #logs == 1, "greeting/refusal limited and one callback diagnostic")

hour, clock = 36, 1000
seen[other.id] = first.actor
assert(not S.expire(first, player, clock), "second local viewer must hold departure")
seen[other.id], clock = nil, 2000
assert(not S.expire(first, player, clock))
seen[player.id], clock = first.actor, 3900
assert(not S.expire(first, player, clock), "new sighting resets unseen interval")
seen[player.id], clock = nil, 4000
assert(not S.expire(first, player, clock))
clock, refusal, fateReadable = 6100, "prepare", false
assert(S.expire(first, player, clock) and nativeRemovals == 1 and S.is(first))
seen[player.id], clock = first.actor, 6200
assert(not S.expire(first, player, clock) and nativeRemovals == 1,
    "a native preflight refusal requires another unseen interval if the stranger is seen again")
seen[player.id], clock = nil, 7000
assert(not S.expire(first, player, clock))
clock, refusal = 9100, true
assert(S.expire(first, player, clock) and nativeRemovals == 2 and S.is(first))
assert(not S.canRecruit(first), "pending native retirement protects ownership")
S.pulse()
assert(#events == 0, "no terminal receipt until native removal has settled")
refusal = false
assert(S.retryDeparture(first) and nativeRemovals == 3 and records[first.id] == nil)
S.pulse()
assert(#events == 0, "no terminal receipt before named fate journal succeeds")
fateReadable = true
S.pulse()
assert(#events == 1 and events[1].channel == "person.left"
    and events[1].value.reason == "stay_ended" and events[1].value.key == "woodsman")
assert(fates[first.id] == "left")

local saved = actor("sc-saved", owner, "guarded")
assert(S.initialize(saved, assert(S.validate(request(1, function() return true end)))))
S.reset()
assert(not S.canRecruit(saved), "saved guarded recruit cannot bypass a missing callback")
assert(S.setCanRecruit(owner, "guarded", function(id) return id == saved.id end))
assert(S.canRecruit(saved), "rebound checked callback works on the exact cold ID")
S.recruited(saved)
saved.recruited = true
assert(not S.is(saved) and saved.personStayUntil == nil and saved.personRecruitGuarded == nil
    and S.get(saved.id).order == "wander")
S.noteDeath(saved)
S.pulse()
assert(#events == 1, "stock companion death stream remains authoritative after normal recruitment")

local abandoned = actor("sc-unloaded", "example.missing", "aged")
assert(S.initialize(abandoned, { hours = 72 }))
abandoned.position = { x = 500, y = 600, z = 0 }
S.bindOwnerCheck(function(addon) return knownOwners[addon] == true end)
clock = 7000
assert(S.pendingDeparture(abandoned, player) == nil)
clock = 9100
local reason = S.pendingDeparture(abandoned, player)
assert(reason == "addon_missing")
S.notePendingLeft(abandoned, reason)
S.pulse()
assert(events[2].value.id == abandoned.id and events[2].value.reason == "addon_missing")

local dead = actor("sc-neutral-dead", owner, "lost")
assert(S.initialize(dead, { hours = 1 }))
S.noteDeath(dead)
S.pulse()
S.noteDeath(dead)
S.pulse()
assert(#events == 3 and events[3].channel == "person.died" and events[3].value.reason == nil
    and events[3].value.source == owner and fates[dead.id] == "died", "one exact neutral death")
S.noteDeath({ id = "sc-folk", factionId = "sf-addon" })
S.noteDeath({ id = "sc-stock-folk", factionId = "sf-stock" })
local staleFolk = { id = "sc-stale-folk", factionId = "sf-addon" }
assert(S.source(staleFolk) == nil and not S.isFolk(staleFolk), "a different indexed Folk actor cannot grant provenance")
S.noteDeath(staleFolk)
S.noteFolkLeft(SC.Factions.group("sf-addon"), { "sc-vanished" })
S.pulse()
assert(#events == 5, "only add-on Folk yield person receipts")
local byId = {}
for _, event in ipairs(events) do byId[event.value.id] = event end
assert(byId["sc-folk"].channel == "person.died" and byId["sc-folk"].value.key == nil)
assert(byId["sc-vanished"].channel == "person.left" and byId["sc-vanished"].value.reason == "addon_missing")
records = {}
local addon = actor("sc-separate-slot", owner)
assert(S.initialize(addon, { hours = 24 }))
SC.Actor.checkBridge = function() return true end
local attempts = 0
SC.Spawn.attempt = function() attempts = attempts + 1; return {} end
SC.Spawn.reset()
SC.Spawn.productionPulse(player, { active = true }, 0)
assert(SC.Spawn.productionPulse(player, { active = true }, 60000) and attempts == 1,
    "an add-on stranger must not spend the stock neutral slot")
actor("sc-stock-slot", "builtin")
SC.Spawn.reset()
SC.Spawn.productionPulse(player, { active = true }, 0)
local spawned, why = SC.Spawn.productionPulse(player, { active = true }, 60000)
assert(not spawned and why == "neutral encounter already active" and attempts == 1,
    "a stock neutral still uses the stock slot")
SC.Spawn.reset()
print("C2_STRANGERS_PASS receipts=" .. #events .. " native_removals=" .. nativeRemovals .. " stock_slot=true")
