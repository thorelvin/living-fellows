-- SPDX-License-Identifier: MIT
-- API 1.4 step Q4d through the public facade, before 1.4 is published:
-- lf.people.escort / stopEscort / escortStatus with the owner-only
-- escort.finished event. People, commands and place words are fakes with the
-- shapes SCRegistry, SCCommands.beginEscort/endEscort, SCPeopleStrangers and
-- SCPlaces.describe give; the real transition and save round trip are
-- covered in the character-depth persistence harness.

local SC = LivingFellows
local API, Host, Escort = SC.API, SC.ApiHost, SC.PeopleEscort
local U = SC.GameplayUtil
local checks = 0
-- The group loads every module up front; registration's requires are no-ops.
function require() return true end

local function check(value, message)
    checks = checks + 1
    assert(value, "api escort check " .. tostring(checks) .. ": " .. message)
end

local clock, hour = 100000, 500
U.nowMs = function() return clock end
function getGameTime() return { getWorldAgeHours = function() return hour end } end
U.isDead = function(value) return value ~= nil and value.dead == true end
U.squareOf = function(value) if value and value.loaded ~= false then return {} end end
U.position = function(value) if value and value.x then return value.x, value.y, value.z or 0 end end
U.distance = function(a, b)
    local dx, dy = a.x - b.x, a.y - b.y
    return math.sqrt(dx * dx + dy * dy)
end
local function vehicleOf(self) return self.vehicle end
local player = { x = 0.5, y = 0.5, z = 0, getVehicle = vehicleOf }
function getSpecificPlayer() if not player.gone then return player end end
local function stand(who, x, y, z) who.x, who.y, who.z = x, y, z or 0 end

-- People: registry records with native-looking actors.
local people, byActor = {}, {}
SC.Registry.byId = function(id) return people[id] end
U.idOf = function(actor) local record = byActor[actor] return record and record.id end
local function person(id, owner, fields)
    local actor = { x = 0.5, y = 0.5, z = 0, getVehicle = vehicleOf }
    local record = { id = id, actor = actor, source = owner, key = id .. "-key", recruited = false,
        personStayUntil = 520, runtime = {} }
    for key, value in pairs(fields or {}) do record[key] = value end
    people[id], byActor[actor] = record, record
    return record, actor
end
SC.PeopleStrangers = { is = function(record)
    return record.recruited == false and record.factionId == nil and record.personStayUntil ~= nil
end }
local departing, turning = {}, {}
SC.CompanionLife = {
    ownsDeparture = function(record) return departing[record.id] == true end,
    ownsTurning = function(record) return turning[record.id] == true end,
}
local begun, ended, refuseBegin, refuseEnd = {}, {}, false, false
SC.Commands = {
    beginEscort = function(actor, who)
        if refuseBegin then return false, "faction_transition_rollback" end
        begun[#begun + 1] = { actor = actor, player = who }
        byActor[actor].recruited, byActor[actor].order = true, "follow"
        return true, "escort_started"
    end,
    endEscort = function(actor)
        if refuseEnd then return false, "recruitment_state_changed" end
        ended[#ended + 1] = actor
        byActor[actor].recruited, byActor[actor].order = false, "stay"
        return true, "escort_ended"
    end,
}
local described, words = 0, {}
SC.Places.describe = function(point)
    described = described + 1
    return words[point.x .. ":" .. point.y]
end

-- Add-ons: three on 1.4, one on 1.3.
local one = assert(API.addon({ id = "es.one", name = "Escort one", version = "1", api = "1.4" }))
local two = assert(API.addon({ id = "es.two", name = "Escort two", version = "1", api = "1.4" }))
local three = assert(API.addon({ id = "es.three", name = "Escort three", version = "1", api = "1.4" }))
local old = assert(API.addon({ id = "es.old", name = "Escort old", version = "1", api = "1.3" }))
check(type(one.people.escort) == "function" and type(one.people.stopEscort) == "function"
    and type(one.people.escortStatus) == "function" and type(one.people.spawn) == "function",
    "a 1.4 add-on has lf.people.escort, stopEscort and escortStatus beside the 1.3 calls")
check(old.people.escort == nil and old.people.stopEscort == nil and old.people.escortStatus == nil,
    "a 1.3 add-on has no escort calls")
local heardOne, heardTwo = {}, {}
check(one.events.on("escort.finished", function(data) heardOne[#heardOne + 1] = data end)
    and two.events.on("escort.finished", function(data) heardTwo[#heardTwo + 1] = data end),
    "a 1.4 add-on can listen to escort.finished")
local oldListens, oldReason = old.events.on("escort.finished", function() error("1.3 heard 1.4") end)
check(not oldListens and oldReason == "event_not_public", "a 1.3 add-on cannot listen to it")

SC.State = SC.State or {}
SC.State.active = false
check(Host.seal(), "the add-ons seal")
SC.State.active = true
local delivered
Host.startRuntime({
    lowestStockPriority = function() return 2 end,
    register = function(_, _, _, callback) delivered = callback; return true end,
    unregister = function() delivered = nil; return true end,
}, { preciseNowMs = function() return 0 end })
local function drain()
    for _ = 1, 20 do
        if not delivered then return end
        local _, _, more = delivered(nil, 1000)
        if not more then return end
    end
end
local function recordOf(id)
    for _, record in ipairs(Host.ordered()) do
        if record.id == id then return record end
    end
end
local function field(result, reason, path)
    return result[1] == nil and result[2] == reason and result[3] == path
end
local function pulse() Escort.pulse(clock); drain() end
local here = { at = { x = 40, y = 40 }, radius = 5 }

-- Shapes.
local cases = {
    { 5, "target" }, { setmetatable({ at = { x = 1, y = 1 }, radius = 3 }, {}), "target" },
    { { at = { x = 1, y = 1 }, radius = 3, speed = 2 }, "target" }, { { radius = 3 }, "target.at" },
    { { at = { x = 1, y = 1, w = 2 }, radius = 3 }, "target.at" }, { { at = { x = 1.5, y = 1 }, radius = 3 }, "target.at.x" },
    { { at = { x = 1 }, radius = 3 }, "target.at.y" }, { { at = { x = 1, y = 1, z = 32 }, radius = 3 }, "target.at.z" },
    { { at = { x = 1, y = 1 } }, "target.radius" }, { { at = { x = 1, y = 1 }, radius = 0.5 }, "target.radius" },
    { { at = { x = 1, y = 1 }, radius = 101 }, "target.radius" }, { { at = { x = 1, y = 1 }, radius = 0 / 0 }, "target.radius" },
    { { at = { x = 1, y = 1 }, radius = "3" }, "target.radius" }, { { at = { x = 1, y = 1 }, radius = 3, hours = 0.5 }, "target.hours" },
    { { at = { x = 1, y = 1 }, radius = 3, hours = 73 }, "target.hours" },
    { { at = { x = 1, y = 1 }, radius = 3, stayGameHours = 0 }, "target.stayGameHours" },
    { { at = { x = 1, y = 1 }, radius = 3, stayGameHours = 73 }, "target.stayGameHours" },
}
person("sc-ann", "es.one")
for _, case in ipairs(cases) do
    check(field({ one.people.escort("sc-ann", case[1]) }, "escort_invalid", case[2]), "a bad target names " .. case[2])
end
check(field({ one.people.escort("sc-ann", here, 7) }, "escort_invalid", "onFinished"),
    "a callback that is not a function is refused")
check(#begun == 0, "a refused escort changes nobody")

-- Who can be escorted.
person("sc-bea", "es.two")
person("sc-cal", "es.one", { recruited = true })
person("sc-dee", "es.one", { factionId = "faction-1" })
local dead = person("sc-eve", "es.one")
dead.actor.dead = true
check(select(2, one.people.escort("sc-nobody", here)) == "person_not_found"
    and select(2, one.people.escort(7, here)) == "person_not_found", "an unknown person is not found")
check(select(2, one.people.escort("sc-bea", here)) == "person_not_found", "another add-on's stranger is not found")
check(select(2, one.people.escort("sc-cal", here)) == "person_not_found", "an own companion is not a stranger")
check(select(2, one.people.escort("sc-dee", here)) == "person_not_found", "a household member is not a stranger")
check(select(2, one.people.escort("sc-eve", here)) == "person_not_found", "a dead stranger is not found")
local fay = person("sc-fay", "es.one")
fay.runtime.removalPending = true
check(select(2, one.people.escort("sc-fay", here)) == "person_unavailable", "a stranger being removed is unavailable")
fay.runtime.removalPending = nil
fay.actor.loaded = false
check(select(2, one.people.escort("sc-fay", here)) == "person_unavailable", "a stranger with no square is unavailable")
fay.actor.loaded, fay.actor.vehicle = nil, {}
check(select(2, one.people.escort("sc-fay", here)) == "person_unavailable", "a seated stranger is unavailable")
fay.actor.vehicle = nil
departing["sc-fay"] = true
check(select(2, one.people.escort("sc-fay", here)) == "person_unavailable", "a stranger being sent away is unavailable")
departing["sc-fay"], turning["sc-fay"] = nil, true
check(select(2, one.people.escort("sc-fay", here)) == "person_unavailable", "a turning stranger is unavailable")
turning["sc-fay"] = nil
player.gone = true
check(select(2, one.people.escort("sc-fay", here)) == "api_unavailable", "no player, no escort")
player.gone, player.dead = nil, true
check(select(2, one.people.escort("sc-fay", here)) == "api_unavailable", "a dead player cannot escort")
player.dead = nil
refuseBegin = true
check(select(2, one.people.escort("sc-fay", here)) == "escort_refused" and not Escort.isEscortedId("sc-fay"),
    "a refused trial transition refuses the escort")
refuseBegin = false
local savedHour = hour
hour = nil
check(select(2, one.people.escort("sc-fay", here)) == "escort_refused", "no world clock refuses the escort")
hour = savedHour
check(#begun == 0, "no refusal starts a trial")

-- Start and arrive.
local finishedAnn = {}
local ann = people["sc-ann"]
local staged = { ["sc-ann"] = true }
SC.AddonScenes = { hasPerson = function(id) return staged[id] == true end }
check(select(2, one.people.escort("sc-ann", here)) == "person_busy" and #begun == 0,
    "nobody is led out of a scene")
staged["sc-ann"] = nil
SC.AddonEndings.remember("other", "lf-escort:100000:1", "interrupted")
local handleAnn = one.people.escort("sc-ann", here, function(data) finishedAnn[#finishedAnn + 1] = data end)
check(handleAnn ~= "lf-escort:100000:1", "the escort skips another owner when the clock repeats")
check(type(handleAnn) == "string" and string.match(handleAnn, "^lf%-escort:%d+:%d+$") ~= nil,
    "an escort returns a session handle")
check(#begun == 1 and begun[1].actor == ann.actor and begun[1].player == player and ann.recruited == true,
    "the stranger follows the player on trial")
check(Escort.isEscorted(ann) and Escort.isEscortedId("sc-ann") and one.people.escortStatus(handleAnn) == "pending",
    "the escort is under way")
check(select(2, one.people.escort("sc-ann", here)) == "person_busy", "one escort at a time")
check(select(2, two.people.escortStatus(handleAnn)) == "escort_not_found"
    and select(2, two.people.stopEscort(handleAnn)) == "escort_not_found", "another add-on cannot see or stop it")
stand(ann.actor, 42.5, 40.5)
pulse()
check(#heardOne == 0 and one.people.escortStatus(handleAnn) == "pending", "the person alone inside is not there yet")
stand(ann.actor, 0.5, 0.5); stand(player, 40.5, 40.5)
pulse()
check(#heardOne == 0 and one.people.escortStatus(handleAnn) == "pending", "the player alone inside is not there yet")
stand(ann.actor, 42.5, 40.5)
stand(player, 40.5, 45.6)
pulse()
check(#heardOne == 0, "the player 5.1 m from the middle of the spot is outside a 5 m circle")
stand(player, 40.5, 45.4)
ann.actor.vehicle = {}
pulse()
check(#heardOne == 0, "a seated person has not arrived")
ann.actor.vehicle = nil
player.vehicle = {}
pulse()
check(#heardOne == 0 and one.people.escortStatus(handleAnn) == "pending", "a seated player has not arrived")
player.vehicle = nil
hour = 510
staged["sc-ann"] = true
pulse()
check(#heardOne == 0 and #ended == 0 and one.people.escortStatus(handleAnn) == "pending",
    "a scene at the spot plays out before the arrival")
SC.AddonScenes = nil
pulse()
check(#heardOne == 1 and heardOne[1].id == "sc-ann" and heardOne[1].handle == handleAnn
    and heardOne[1].outcome == "arrived" and heardOne[1].reason == nil, "both on foot inside: arrived")
local keys = 0
for _ in pairs(heardOne[1]) do keys = keys + 1 end
check(keys == 3, "escort.finished carries id, handle and outcome, and a reason when there is one")
check(#heardTwo == 0, "another add-on never hears it")
check(#finishedAnn == 1 and finishedAnn[1].outcome == "arrived" and finishedAnn[1].handle == handleAnn,
    "the callback hears the same ending")
check(#ended == 1 and ended[1] == ann.actor and ann.recruited == false and ann.personStayUntil == 534,
    "the person is a stranger again with a fresh 24-hour stay")
check(not Escort.isEscorted(ann) and one.people.escortStatus(handleAnn) == "arrived",
    "the escort is over and its status kept")
check(select(2, one.people.stopEscort(handleAnn)) == "escort_not_found", "a finished escort cannot be stopped")

-- Someone else under the same id (a new key) is not the escorted person.
local quin = person("sc-quin", "es.one")
local handleQuin = one.people.escort("sc-quin", here)
local other = { id = "sc-quin", actor = quin.actor, source = "es.one", key = "another-key", recruited = true }
people["sc-quin"] = other
check(not Escort.isEscorted(other) and not Escort.isEscortedId("sc-quin") and Escort.lockFor("sc-quin") == nil,
    "an escort is held by the exact person it began with")
people["sc-quin"] = quin
check(one.people.stopEscort(handleQuin) == true and quin.recruited == false, "and their own escort still ends")
drain()

-- Floors, custom stays, and arrival the moment the escort starts.
local gus = person("sc-gus", "es.one")
stand(gus.actor, 60.5, 60.5); stand(player, 60.5, 61.5)
local handleGus = one.people.escort("sc-gus", { at = { x = 60, y = 60, z = 1 }, radius = 3, stayGameHours = 6 })
pulse()
check(one.people.escortStatus(handleGus) == "pending", "the ground floor is not a first-floor spot")
stand(gus.actor, 60.5, 60.5, 1.2); stand(player, 60.5, 61.5, 1)
pulse()
check(one.people.escortStatus(handleGus) == "arrived" and gus.personStayUntil == hour + 6,
    "on that floor both arrive, and the add-on's own stay applies")

-- Seated after the end: the release waits until they are on foot.
local hal = person("sc-hal", "es.one")
stand(hal.actor, 0.5, 0.5); stand(player, 0.5, 0.5)
local handleHal = one.people.escort("sc-hal", { at = { x = 900, y = 900 }, radius = 2, hours = 2 })
hal.actor.vehicle = {}
hour = 511.9
pulse()
check(one.people.escortStatus(handleHal) == "pending", "the time limit has not run out")
hour = 512
pulse()
check(heardOne[#heardOne].handle == handleHal and heardOne[#heardOne].outcome == "timed_out"
    and heardOne[#heardOne].reason == "time_limit", "the time limit ends it")
check(one.people.escortStatus(handleHal) == "timed_out" and Escort.isEscorted(hal) and hal.recruited == true,
    "a seated person stays aboard until they get out")
check(Escort.lockFor("sc-hal") ~= nil, "and stays closed to orders meanwhile")
hal.actor.vehicle = nil
pulse()
check(not Escort.isEscorted(hal) and hal.recruited == false, "on foot, they are released")

-- A release that fails is tried again five seconds later.
local ida = person("sc-ida", "es.one")
local handleIda = one.people.escort("sc-ida", here)
refuseEnd = true
check(one.people.stopEscort(handleIda) == true, "the add-on stops its escort")
drain()
check(heardOne[#heardOne].outcome == "interrupted" and heardOne[#heardOne].reason == "escort_stopped",
    "stopping ends it as interrupted")
check(Escort.isEscorted(ida) and one.people.escortStatus(handleIda) == "interrupted", "the release is pending")
refuseEnd = false
clock = clock + 4999
pulse()
check(Escort.isEscorted(ida), "not retried before five seconds")
clock = clock + 1
pulse()
check(not Escort.isEscorted(ida) and ida.recruited == false, "retried and released")

-- Abandoned: the player more than 100 m away for two minutes, or dead.
local jo = person("sc-jo", "es.one")
stand(jo.actor, 0.5, 0.5); stand(player, 0.5, 0.5)
local handleJo = one.people.escort("sc-jo", here)
stand(player, 101.5, 0.5)
pulse()
clock = clock + 60000
pulse()
stand(player, 50.5, 0.5)
pulse()
stand(player, 101.5, 0.5)
pulse()
clock = clock + 119999
pulse()
check(one.people.escortStatus(handleJo) == "pending", "coming back within 100 m starts the two minutes again")
local playMs = U.playMs
clock = clock + 600000
U.playMs = function() return clock - 600000 end
pulse()
check(one.people.escortStatus(handleJo) == "pending", "a paused game is not two minutes away")
clock, U.playMs = clock - 600000, playMs
clock = clock + 1
pulse()
check(heardOne[#heardOne].handle == handleJo and heardOne[#heardOne].outcome == "abandoned"
    and heardOne[#heardOne].reason == "player_far", "two minutes away abandons them")
check(jo.recruited == false and not Escort.isEscorted(jo), "an abandoned person is a stranger where they stand")
local kit = person("sc-kit", "es.one")
stand(player, 0.5, 0.5)
local handleKit = one.people.escort("sc-kit", here)
player.dead = true
pulse()
check(heardOne[#heardOne].handle == handleKit and heardOne[#heardOne].outcome == "abandoned"
    and heardOne[#heardOne].reason == "player_died", "the player's death abandons them")
player.dead = nil

-- Died: told once; the hold lasts until the body is retired, and nothing is saved.
local lou = person("sc-lou", "es.one")
local handleLou = one.people.escort("sc-lou", here)
local releasedBefore = #ended
lou.actor.dead = true
pulse()
check(heardOne[#heardOne].handle == handleLou and heardOne[#heardOne].outcome == "died"
    and heardOne[#heardOne].reason == "person_died", "the person's death ends it")
check(#ended == releasedBefore and Escort.isEscorted(lou) and Escort.savedData(lou) == nil,
    "a body is not released, stays held until retired, and is never saved")
people["sc-lou"] = nil
pulse()
check(not Escort.isEscortedId("sc-lou") and one.people.escortStatus(handleLou) == "died", "retirement drops the hold")

-- The add-on gone (after a load without it) ends escorts quietly.
local max = person("sc-max", "es.one")
local quietCalls = 0
local handleMax = one.people.escort("sc-max", here, function() quietCalls = quietCalls + 1 end)
local heardBefore = #heardOne
Escort.bindOwnerCheck(function(owner) return owner ~= "es.one" end)
pulse()
check(#heardOne == heardBefore and quietCalls == 0 and max.recruited == false
    and one.people.escortStatus(handleMax) == "interrupted", "a missing add-on's escort ends with no event")
check(select(2, one.people.escortStatus(handleMax)) == "addon_missing", "its reason is addon_missing")
Escort.bindOwnerCheck(nil)

-- Place words on the closed options.
local function lockedWith(id, x, y, value)
    words[x .. ":" .. y] = value
    local record = person(id, "es.one")
    one.people.escort(id, { at = { x = x, y = y }, radius = 3 })
    return record, Escort.lockFor(id)
end
local _, key, place = lockedWith("sc-w1", 300, 1, { kind = "house", street = "Ash Street", meters = 8,
    direction = "north", text = "the house on Ash Street" })
check(key == "UI_SC_Escort_Locked" and place == "the house on Ash Street", "a house reads as its words")
_, key, place = lockedWith("sc-w2", 301, 1, { kind = "store", street = "Main Street", meters = 60,
    direction = "north", text = "the store 60 meters north of Main Street" })
check(place == "the store 60 meters north of Main Street", "a store far from its street keeps the distance")
_, key, place = lockedWith("sc-w3", 302, 1, { kind = "outdoors", street = "Main Street", meters = 20,
    direction = "south", text = "on Main Street" })
check(place == "Main Street", "outdoors near a street is the street")
_, key, place = lockedWith("sc-w4", 303, 1, { kind = "outdoors", street = "Main Street", meters = 60,
    direction = "north", text = "60 meters north of Main Street" })
check(place == "a spot 60 meters north of Main Street", "outdoors further off is a spot")
_, key, place = lockedWith("sc-w8", 307, 1, { kind = "outdoors", street = "Main Street", meters = 21,
    direction = "east", text = "21 meters east of Main Street" })
check(place == "a spot 21 meters east of Main Street", "21 m from the street is already a spot")
_, key, place = lockedWith("sc-w5", 304, 1, { kind = "outdoors" })
check(key == "UI_SC_Escort_LockedSomewhere" and place == nil, "outdoors with no street is somewhere")
_, key, place = lockedWith("sc-w6", 305, 1, nil)
check(key == "UI_SC_Escort_LockedSomewhere", "no words at all is somewhere")
_, key, place = lockedWith("sc-w7", 306, 1, { kind = "house", text = "the house" })
check(place == "the house", "a house with no street is the house")
local asked = described
Escort.lockFor("sc-w1"); Escort.lockFor("sc-w5")
check(described == asked, "the words are worked out once per escort")
check(Escort.lockFor("sc-ann") == nil and Escort.lockFor("sc-nobody") == nil and Escort.lockFor(7) == nil,
    "nobody else is locked")

local heardCount = #heardOne
SC.Lifecycle.publishEscortFinished("es.one", "sc-ann", handleAnn, "vanished", nil)
drain()
check(#heardOne == heardCount, "an ending with an unknown outcome is never delivered")

-- Save and load.
local nan = person("sc-nan", "es.one", { key = "nan-key" })
local handleNan = one.people.escort("sc-nan", { at = { x = 70, y = 71, z = 0 }, radius = 4, hours = 3,
    stayGameHours = 8 }, function() error("an old session's callback must not run") end)
local saved = Escort.savedData(nan)
check(saved and saved.source == "es.one" and saved.key == "nan-key" and saved.handle == handleNan
    and saved.at.x == 70 and saved.at.y == 71 and saved.at.z == 0 and saved.radius == 4
    and saved.untilHour == hour + 3 and saved.stayHours == 8 and saved.phase == "escort"
    and saved.outcome == nil and saved.onFinished == nil and saved.actor == nil, "the escort saves as plain data")
local copied = Escort.copySaved(saved, "es.one", "nan-key")
check(copied and copied.handle == handleNan and copied.at ~= saved.at, "a saved escort copies cleanly")
local function rejects(change, label)
    local bad = Escort.copySaved(saved, "es.one", "nan-key")
    change(bad)
    check(Escort.copySaved(bad, "es.one", "nan-key") == nil, "a saved escort is refused: " .. label)
end
check(Escort.copySaved(saved, "es.two", "nan-key") == nil and Escort.copySaved(saved, "es.one", "other") == nil,
    "a saved escort belongs to its person")
rejects(function(bad) bad.handle = "lf-move:1:1" end, "foreign handle")
rejects(function(bad) bad.phase = "walking" end, "unknown phase")
rejects(function(bad) bad.radius = 101 end, "radius")
rejects(function(bad) bad.stayHours = 0 end, "stay")
rejects(function(bad) bad.at.x = 1.5 end, "spot")
rejects(function(bad) bad.outcome = "arrived" end, "outcome under way")
rejects(function(bad) bad.phase, bad.outcome = "release", "died" end, "a death")
rejects(function(bad) bad.phase = "release" end, "release with no outcome")
rejects(function(bad) bad.extra = true; setmetatable(bad, {}) end, "metatable")
local released = Escort.copySaved(saved, "es.one", "nan-key")
released.phase, released.outcome, released.reason = "release", "timed_out", "time_limit"
check(Escort.copySaved(released, "es.one", "nan-key") ~= nil, "a pending release copies")
Escort.reset()
check(Escort.activeCount() == 0 and not Escort.isEscorted(nan) and select(2, one.people.escortStatus(handleNan))
    == "escort_not_found", "teardown forgets every escort")
check(Escort.bindRestored(nan, copied) and not Escort.bindRestored(nan, copied),
    "a loaded escort binds once")
check(Escort.isEscorted(nan) and one.people.escortStatus(handleNan) == "pending", "the loaded escort goes on")
stand(nan.actor, 70.5, 71.5); stand(player, 71.5, 71.5)
pulse()
check(heardOne[#heardOne].handle == handleNan and heardOne[#heardOne].outcome == "arrived"
    and nan.personStayUntil == hour + 8, "after a load the add-on hears the arrival through the event")
local pip = person("sc-pip", "es.one")
check(Escort.bindRestored(pip, { source = "es.one", key = "sc-pip-key", handle = "lf-escort:1:9",
    at = { x = 1, y = 1 }, radius = 2, stayHours = 24, phase = "release", outcome = "abandoned",
    reason = "player_far" }), "a pending release loads")
check(one.people.escortStatus("lf-escort:1:9") == "abandoned", "its outcome is known after loading")
pulse()
check(not Escort.isEscorted(pip) and pip.recruited == false, "and it is released")

-- Five callback errors disable people; escorts end quietly. Another add-on's
-- escort goes on, and an ending already told keeps its outcome.
local yan = person("sc-yan", "es.one")
local handleYan = one.people.escort("sc-yan", here)
local yul = person("sc-yul", "es.two")
local handleYul = two.people.escort("sc-yul", here)
refuseEnd = true
check(two.people.stopEscort(handleYul) == true and Escort.isEscorted(yul), "a stopped escort waits for its release")
refuseEnd = false
local failing = {}
for index = 1, 6 do
    local record = person("sc-z" .. index, "es.two")
    failing[index] = { record = record, handle = two.people.escort(record.id, here, function()
        error("fixture escort failure")
    end) }
end
for index = 1, 5 do two.people.stopEscort(failing[index].handle) end
local recordTwo = recordOf("es.two")
check(recordTwo.errors.people == 5 and Host.disabledReason(recordTwo, "people") == "callback_errors",
    "five callback errors disable the add-on's people")
check(failing[6].record.recruited == false and not Escort.isEscorted(failing[6].record)
    and select(2, two.people.escort("sc-bea", here)) == "api_unavailable"
    and select(2, two.people.stopEscort(failing[6].handle)) == "api_unavailable"
    and select(2, two.people.escortStatus(failing[6].handle)) == "api_unavailable",
    "a disabled add-on's escorts end and its calls are refused")
check(select(2, Escort.status("es.two", handleYul)) == "escort_stopped",
    "an ending already told keeps its reason when the add-on is disabled")
check(Escort.isEscorted(yan) and one.people.escortStatus(handleYan) == "pending",
    "another add-on's escort goes on")

-- Escorts that end on the same pulse end in the order of their handles.
local endedOrder, begunHandles = {}, {}
for _, id in ipairs({ "sc-o6", "sc-o2", "sc-o9", "sc-o1", "sc-o5", "sc-o3", "sc-o8" }) do
    local record = person(id, "es.three")
    stand(record.actor, 500.5, 500.5)
    begunHandles[#begunHandles + 1] = three.people.escort(id, { at = { x = 500, y = 500 }, radius = 3 },
        function(data) endedOrder[#endedOrder + 1] = data.handle end)
end
stand(player, 500.5, 500.5)
pulse()
table.sort(begunHandles)
local inOrder = #endedOrder == #begunHandles
for index, handle in ipairs(begunHandles) do inOrder = inOrder and endedOrder[index] == handle end
check(inOrder, "same-pulse endings follow handle order")

-- While the person is still loading, the escort reads pending, can be
-- stopped, and its ending outlives a reload.
SC.AddonEndings.remember("es.one", "lf-standoff:8:9", "paid")
local foreign, missing = one.people.escortStatus("lf-standoff:8:9")
check(foreign == nil and missing == "escort_not_found", "an escort status query rejects a standoff handle")

local waiting = {}
SC.Persistence = { pendingHold = function(field, owner, handle)
    for id, held in pairs(waiting) do
        if field == "escort" and held.source == owner and held.handle == handle then return held, id end
    end
end }
local function saved(id, handle, phase, outcome, why)
    waiting[id] = { source = "es.one", key = id .. "-key", handle = handle, at = { x = 1, y = 1 }, radius = 2,
        stayHours = 24, phase = phase or "escort", outcome = outcome, reason = why }
    return waiting[id]
end
local late = saved("sc-late", "lf-escort:2:1")
check(one.people.escortStatus("lf-escort:2:1") == "pending", "an escort reads pending while the person loads")
check(select(2, three.people.escortStatus("lf-escort:2:1")) == "escort_not_found"
    and select(2, three.people.stopEscort("lf-escort:2:1")) == "escort_not_found", "but only for its own add-on")
saved("sc-over", "lf-escort:2:2", "release", "timed_out", "time_limit")
local overOutcome, overReason = one.people.escortStatus("lf-escort:2:2")
check(overOutcome == "timed_out" and overReason == "time_limit"
    and select(2, one.people.stopEscort("lf-escort:2:2")) == "escort_not_found", "an ended one tells how")
local before = #heardOne
check(one.people.stopEscort("lf-escort:2:1") == true, "an escort stops while the person loads")
drain()
check(#heardOne == before + 1 and heardOne[#heardOne].id == "sc-late" and heardOne[#heardOne].outcome == "interrupted"
    and heardOne[#heardOne].reason == "escort_stopped", "with its event")
check(one.people.escortStatus("lf-escort:2:1") == "interrupted"
    and select(2, one.people.stopEscort("lf-escort:2:1")) == "escort_not_found" and late.phase == "escort",
    "once, without touching the saved row")
local lateRecord = person("sc-late", "es.one", { recruited = true })
check(Escort.bindRestored(lateRecord, late), "the stopped person loads")
waiting = {}
pulse()
check(not Escort.isEscorted(lateRecord) and lateRecord.recruited == false and #heardOne == before + 1
    and select(2, one.people.escortStatus("lf-escort:2:1")) == "escort_stopped", "and is let go without a second event")
SC.Persistence = nil

-- The last 32 endings per add-on are kept.
clock = clock + 1
Escort.reset()
SC.AddonEndings.reset()
local first
for index = 1, 33 do
    local record = person("sc-j" .. index, "es.three")
    local handle = three.people.escort(record.id, here)
    if index == 1 then first = handle end
    three.people.stopEscort(handle)
end
check(select(2, three.people.escortStatus(first)) == "escort_not_found", "the 33rd ending forgets the first")
check(first ~= handleAnn and string.match(first, "^lf%-escort:(%d+):") ~= string.match(handleAnn, "^lf%-escort:(%d+):"),
    "a new session never reuses an old session's handles")

SC_TEST_REPORT = "API_PEOPLE_ESCORT_PASS checks=" .. tostring(checks)
