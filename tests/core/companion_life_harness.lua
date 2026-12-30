-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local Life = assert(SC.CompanionLife)
local checks = 0
local function check(value, label)
    assert(value, label)
    checks = checks + 1
end
local records, events, fates = {}, {}, {}
local seat, trip, stored, pending, notReady, fake
local primary = { visible = true }
local second = { visible = false }
local hours, transmission, endCalls, failedEnd, removeBlocked, retry = 10, 1, 0
function getGameTime() return { getWorldAgeHours = function() return hours end } end
function getSandboxOptions()
    return { getOptionByName = function(_, name)
        check(name == "ZombieLore.Transmission", "exact stock infection option")
        return { getValue = function() return transmission end }
    end }
end
function getSpecificPlayer(slot) if slot == 1 then return second end end
CharacterStat = { ZOMBIE_INFECTION = {} }
SC.Registry = {
    isValidId = function(id) return type(id) == "string" and id:match("^sc%-") ~= nil end,
    byId = function(id) return records[id] end,
}
SC.Commands = { dismissForDeparture = function(id)
    check(Life.ownsDeparture(records[id]), "departure reserved before interrupting work")
    if retry then return false, "native_action_owned" end
    records[id].recruited = false
    return true, "dismissed"
end }
SC.GameplayUtil = {
    call = function(object, name, ...)
        local okay, value = SC.Call.method(object, name, ...)
        if okay then return value, true end
        return nil, false
    end,
    isDead = function(actor) return not actor or actor.dead == true end,
    squareOf = function(actor) return actor.square end,
    canSee = function(viewer) return viewer.visible end,
    unseenDepartureDelay = function(visible, since, now)
        if visible then return nil, false end
        since = since or now
        return since, now >= since + 2000
    end,
}
SC.Persistence = {
    pendingRestoreStatus = function(id) return id == pending end,
    restoreStatus = function() return not notReady end,
}
SC.Actor = {
    validateNative = function(actor) return actor.square == true end,
    remove = function(actor)
        if removeBlocked then return false, "ownership_retained" end
        records[actor.id] = nil
        return true
    end,
    endLife = function(actor)
        endCalls = endCalls + 1
        if failedEnd then return false end
        check(actor.infection >= 0.001, "real infection landed before native damage")
        actor.health = 0
        return true
    end,
}
SC.Lifecycle.on("companion.left", "companion-life-fixture", function(payload, additions)
    check(records[payload.companion] == nil, "departure follows exact native unregister")
    events[#events + 1] = { payload.companion, payload.reason, additions.source }
end)
local fateBlocked
SC.People = { personFate = function(record)
    return fates[1] and fates[1][1] == record.id and fates[1][4] or nil
end, markFate = function(record, fate)
    if fateBlocked then return false end
    fates[#fates + 1] = { record.id, record.source, record.key, fate }
    return true
end }
SC.Expedition = { isMemberId = function(id) return id == trip end }
SC.Vehicle = { contains = function(id) return id == stored end }
SC.Diagnostics = { report = function() return true end }
local function make(id, source)
    local actor = { id = id, square = true, health = 100, infection = 0 }
    function actor:getVehicle() return self.id == seat and {} or nil end
    function actor:getStats()
        return { get = function() return self.infection end,
            set = function(_, key, value) self.infection = value end }
    end
    function actor:getBodyDamage()
        return { IsFakeInfected = function() return fake == true end,
            calculateOverallHealth = function() return self.health end,
            getOverallBodyHealth = function() return self.health end }
    end
    local row = { id = id, actor = actor, recruited = true, source = source,
        key = source and "hire" or nil, runtime = {} }
    records[id] = row
    return row
end

local departing = make("sc-away", "addon.owner")
local exact = departing.actor
SC.BaseWatch = { isLeader = function(actor) return actor == exact end }
check(Life.sendAway(departing.id) == false and not Life.ownsDeparture(departing),
    "an active Base Watch leader refuses before acquiring departure ownership")
SC.BaseWatch = nil
departing.rescueLeg = "right"
SC.Registry.blocksMovement = function(actor)
    return actor == exact and departing.rescueLeg ~= nil
end
local refused, rescueReason = Life.sendAway(departing.id)
check(refused == false and rescueReason == "companion_unavailable"
    and not Life.ownsDeparture(departing) and departing.recruited,
    "do not reserve dismissal while the companion needs help walking")
departing.rescueLeg = nil
retry = true
check(Life.sendAway("sc-away", "Contract ended") == true and Life.sendAway("sc-away") == true,
    "one send away receipt")
Life.pulse(primary, 0)
check(departing.recruited and #events == 0, "owned action can refuse without losing the companion")
retry = false
Life.pulse(primary, 250)
check(not departing.recruited and Life.ownsDeparture(departing), "normal dismissal enters the retained walk")
local receipt = assert(Life.departureData(departing))
check(receipt.source == "addon.owner" and receipt.key == "hire" and receipt.phase == "walk",
    "cold receipt keeps original owner and key")
check(Life.copyDeparture(receipt, "different", "hire") == nil, "bad provenance cannot claim a saved departure")
Life.pulse(primary, 1000)
primary.visible = false
Life.pulse(primary, 1250)
second.visible = true
Life.pulse(primary, 2200)
second.visible = false
Life.pulse(primary, 2450)
Life.pulse(primary, 4300)
check(#events == 0 and records["sc-away"].actor == exact, "renewed sighting resets the entire grace period")
removeBlocked = true
Life.pulse(primary, 4500)
check(#events == 0 and Life.ownsDeparture(departing), "unconfirmed native removal retains custody")
removeBlocked, fateBlocked = false, true
Life.pulse(primary, 4800)
check(records["sc-away"] == nil and #events == 0, "named fate must settle before the departure notice")
fateBlocked = false
Life.pulse(primary, 5100)
check(#events == 1 and events[1][2] == "sent_away" and events[1][3] == "addon.owner" and fates[1][2] == "addon.owner"
    and fates[1][4] == "left", "once-only confirmed named departure")
Life.pulse(primary, 6000)
check(#events == 1, "retirement removal cannot publish twice")

local lost = make("sc-departing-death")
check(Life.sendAway(lost.id) == true, "prepare second departure")
Life.pulse(primary, 7000)
lost.actor.dead = true
Life.pulse(primary, 10000)
Life.retired(lost)
check(#events == 1 and not Life.ownsDeparture(lost), "death wins over a pending departure")

local one, other = make("sc-one"), make("sc-other")
transmission = 4
check(Life.zombify(one.id) == false and endCalls == 0 and one.actor.infection == 0,
    "Transmission None refuses before touching native body")
transmission, fake = 1, true
check(Life.zombify(one.id) == false and one.actor.infection == 0, "native fake infection refuses")
fake, seat, trip, stored, pending = false, one.id, other.id, "sc-stored", "sc-pending"
check(Life.zombify(one.id) == false and Life.zombify(other.id) == false
    and Life.zombify(stored) == false and Life.zombify(pending) == false and endCalls == 0,
    "seated, expedition, stored and cold-pending records refuse")
seat, trip = nil, nil
failedEnd = true
check(Life.zombify(one.id) == false and one.actor.infection == 0
    and Life.deathCause(one) == nil and Life.export() == nil, "no-effect fatal failure is compensated")
failedEnd = false
check(Life.zombify(one.id) == true and Life.deathCause(one) == "zombified", "one exact native fatal receipt")
check(Life.deathCause(other) == nil and Life.zombify(other.id) == false, "no cause on a different actor")
check(Life.deathCause({ id = one.id, actor = other.actor }) == nil, "reused IDs cannot inherit the native death cause")
local turnReceipt = assert(Life.turnedData(one))
local save = Life.export()
check(Life.restore(save) == true and Life.zombify(other.id) == false, "per-world cooldown survives cold restore")
local loaded = make("sc-one")
Life.bindRestored(loaded, nil, turnReceipt)
Life.pulse(primary, 11000)
check(loaded.actor.health == 0 and Life.deathCause(loaded) == "zombified", "exact accepted fatal action resumes cold")
local afterCold = endCalls
Life.pulse(primary, 11500)
check(endCalls == afterCold, "no repeated native fatal action after successful cold resume")
Life.retired(loaded)
hours = 11
check(Life.zombify(other.id) == true and Life.deathCause(other) == "zombified", "rolling hour reopens")
-- The bridge applies the fatal injury on a later native update, so the
-- companion is still alive in the frame zombify returns. An add-on must not
-- start a dismissal on the dying companion in that frame.
local leftBeforeTurn, fatalCalls = #events, endCalls
check(not SC.GameplayUtil.isDead(other.actor), "fixture: the zombify frame still has a living actor")
local sentWhileTurning, turningRefusal = Life.sendAway(other.id, "Contract ended")
check(sentWhileTurning == false and turningRefusal == "companion_unavailable"
    and not Life.ownsDeparture(other) and Life.departurePhase(other) == nil,
    "sendAway in the zombify frame refuses the dying companion")
-- One pulse on the existing 250 ms cadence; the Folk case below keeps its 12000 ms slot.
Life.pulse(primary, 11750)
check(#events == leftBeforeTurn and not Life.ownsDeparture(other), "no sent_away departure starts while turning")
other.actor.dead = true
check(Life.deathCause(other) == "zombified" and not Life.ownsDeparture(other) and #events == leftBeforeTurn,
    "the landed death keeps the zombified cause and no departure")
Life.retired(other)
check(Life.deathCause(other) == nil and not Life.ownsTurning(other) and endCalls == fatalCalls
    and #events == leftBeforeTurn, "the ordinary death flow settles the turning once")
local folk = make("sc-folk-away")
folk.state = { folk = "addon.folk:resident" }
check(Life.sendAway(folk.id), "accepted departure for an already recruited Folk member")
Life.pulse(primary, 12000)
Life.pulse(primary, 12250)
Life.pulse(primary, 14500)
check(#events == 2 and events[2][1] == folk.id and events[2][3] == "addon.folk",
    "the creating Folk add-on is retained when the departure event settles")
SC_TEST_REPORT = "COMPANION_LIFE_PASS checks=" .. checks
