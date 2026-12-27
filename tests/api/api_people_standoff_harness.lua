-- SPDX-License-Identifier: MIT
-- API 1.4 step Q7c through the public facade, before 1.4 is published:
-- lf.people.standoff / stopStandoff / standoffStatus and the owner-only
-- standoff.finished event. People are fakes with the shapes SCRegistry and
-- SCPeopleStrangers give; the scene itself (challenge, toll, fight, endings,
-- save) is covered in the addon-standoff group.

local SC = LivingFellows
local API, Host, Standoff = SC.API, SC.ApiHost, SC.AddonStandoff
local U = SC.GameplayUtil
local checks = 0
-- The group loads every module up front; registration's requires are no-ops.
function require() return true end

local function check(value, message)
    checks = checks + 1
    assert(value, "api standoff check " .. tostring(checks) .. ": " .. message)
end

local clock = 100000
U.nowMs = function() return clock end
function getGameTime() return { getWorldAgeHours = function() return 500 end } end
U.isDead = function(value) return value ~= nil and value.dead == true end
U.squareOf = function(value) if value and value.loaded ~= false then return {} end end
U.position = function(value) if value and value.x then return value.x, value.y, value.z or 0 end end
U.sameFloor = function(a, b) return (a.z or 0) == (b.z or 0) end
U.distance = function(a, b)
    local dx, dy = a.x - b.x, a.y - b.y
    return math.sqrt(dx * dx + dy * dy)
end
local player = { x = 0.5, y = 0.5, z = 0 }
function getSpecificPlayer() return player end
local known = { ["Base.Bandage"] = true, ["Base.TinnedBeans"] = true }
function getScriptManager()
    return { FindItem = function(_, name) if known[name] then return {} end end }
end

local people, byActor = {}, {}
SC.Registry.byId = function(id) return people[id] end
U.idOf = function(actor) local record = byActor[actor] return record and record.id end
local function person(id, owner, x)
    local actor = { x = x or 4.5, y = 0.5, z = 0 }
    local record = { id = id, actor = actor, source = owner, recruited = false, personStayUntil = 520, runtime = {} }
    people[id], byActor[actor] = record, record
    return record, actor
end
SC.PeopleStrangers = { is = function(record)
    return record.recruited == false and record.factionId == nil and record.personStayUntil ~= nil
end }
SC.CompanionLife = { ownsDeparture = function() return false end, ownsTurning = function() return false end }
local settled = {}
SC.BanditEncounter = { settle = function(scene, state) settled[#settled + 1] = state end }
SC.BanditToll = { forgetRuntime = function() end }

local one = assert(API.addon({ id = "sp.one", name = "Standoff one", version = "1", api = "1.4" }))
local two = assert(API.addon({ id = "sp.two", name = "Standoff two", version = "1", api = "1.4" }))
local old = assert(API.addon({ id = "sp.old", name = "Standoff old", version = "1", api = "1.3" }))
check(type(one.people.standoff) == "function" and type(one.people.stopStandoff) == "function"
    and type(one.people.standoffStatus) == "function", "a 1.4 add-on has lf.people.standoff, stopStandoff and standoffStatus")
check(old.people.standoff == nil and old.people.stopStandoff == nil and old.people.standoffStatus == nil,
    "a 1.3 add-on has no standoff calls")
local heardOne, heardTwo = {}, {}
check(one.events.on("standoff.finished", function(data) heardOne[#heardOne + 1] = data end)
    and two.events.on("standoff.finished", function(data) heardTwo[#heardTwo + 1] = data end),
    "a 1.4 add-on can listen to standoff.finished")
local oldListens, oldReason = old.events.on("standoff.finished", function() error("1.3 heard 1.4") end)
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
local function field(result, reason, path)
    return result[1] == nil and result[2] == reason and result[3] == path
end

-- Shapes, through the facade's field failures.
person("sc-ann", "sp.one")
person("sc-bob", "sp.one")
person("sc-cal", "sp.two")
local toll = { take = "toll" }
local cases = {
    { {}, toll, "ids" }, { { "sc-ann", "sc-bob", "sc-x", "sc-y", "sc-z" }, toll, "ids" },
    { { "sc-ann", [3] = "sc-bob" }, toll, "ids" }, { "sc-ann", toll, "ids" },
    { { "sc-ann" }, nil, "demand" }, { { "sc-ann" }, { take = "toll", tip = 1 }, "demand" },
    { { "sc-ann" }, { take = "all" }, "demand.take" }, { { "sc-ann" }, { take = {} }, "demand.take" },
    { { "sc-ann" }, { take = { { type = "Base.Nope", count = 1 } } }, "demand.take[1].type" },
    { { "sc-ann" }, { take = { { type = "Base.Bandage", count = 0 } } }, "demand.take[1].count" },
    { { "sc-ann" }, { take = { { type = "Base.Bandage", count = 1.5 } } }, "demand.take[1].count" },
    { { "sc-ann" }, { take = { { type = "Base.Bandage", count = 1, note = "x" } } }, "demand.take[1]" },
    { { "sc-ann" }, { take = { { type = "Base.Bandage", count = 4 }, { type = "Base.TinnedBeans", count = 4 } } },
        "demand.take" },
    { { "sc-ann" }, { take = "toll", seconds = 9 }, "demand.seconds" },
    { { "sc-ann" }, { take = "toll", seconds = 61 }, "demand.seconds" },
    { { "sc-ann" }, { take = "toll", seconds = 0 / 0 }, "demand.seconds" },
    { { "sc-ann" }, { take = "toll", after = "linger" }, "demand.after" },
    { { "sc-ann", "sc-ann" }, toll, "ids[2]" }, { { 7 }, toll, "ids[1]" },
}
for index, case in ipairs(cases) do
    check(field({ one.people.standoff(case[1], case[2]) }, "standoff_invalid", case[3]),
        "shape case " .. index .. " is refused at " .. case[3])
end
check(field({ one.people.standoff({ "sc-ann" }, toll, "later") }, "standoff_invalid", "onFinished"),
    "a callback that is not a function is refused")
check(select(2, one.people.standoff({ "sc-cal" }, toll)) == "person_not_found",
    "another add-on's stranger is not this add-on's to send")
check(select(2, one.people.standoff({ "sc-nobody" }, toll)) == "person_not_found", "an unknown id is not found")
people["sc-ann"].actor.x = 40
people["sc-bob"].actor.x = 40
check(select(2, one.people.standoff({ "sc-ann", "sc-bob" }, toll)) == "player_too_far",
    "robbers more than 30 m from the player are refused")
people["sc-ann"].actor.x, people["sc-bob"].actor.x = 4.5, 30

-- A standoff, its status and the stop, with the callback and the event.
local finished = {}
SC.AddonScenes = { hasPerson = function(id) return id == "sc-bob" end }
check(select(2, one.people.standoff({ "sc-ann", "sc-bob" }, toll)) == "person_busy",
    "nobody turns on the player out of a scene")
SC.AddonScenes = nil
SC.AddonEndings.remember("other", "lf-standoff:100000:1", "interrupted")
local handle = one.people.standoff({ "sc-ann", "sc-bob" },
    { take = { { type = "Base.Bandage", count = 2 } }, seconds = 15, after = "stay" },
    function(data) finished[#finished + 1] = data end)
check(handle ~= "lf-standoff:100000:1", "the standoff skips another owner when the clock repeats")
check(type(handle) == "string" and handle:sub(1, 12) == "lf-standoff:", "the standoff starts and returns a handle")
check(one.people.standoffStatus(handle) == "pending", "its status reads pending")
check(select(2, two.people.standoffStatus(handle)) == "standoff_not_found"
    and select(2, two.people.stopStandoff(handle)) == "standoff_not_found", "another add-on cannot read or stop it")
person("sc-dee", "sp.one")
check(select(2, one.people.standoff({ "sc-dee" }, toll)) == "standoff_busy", "one standoff at a time")
check(select(2, one.people.standoff({ "sc-ann" }, toll)) ~= nil, "a robber is not sent twice")
check(one.people.stopStandoff(handle) == true, "the owner stops it")
drain()
check(#finished == 1 and finished[1].handle == handle and finished[1].outcome == "interrupted"
    and finished[1].reason == "standoff_stopped", "the callback hears interrupted standoff_stopped")
check(#heardOne == 1 and heardOne[1].handle == handle and heardOne[1].outcome == "interrupted"
    and heardOne[1].reason == "standoff_stopped" and #heardOne[1].people == 2 and heardOne[1].people[1] == "sc-ann"
    and #heardOne[1].items == 0, "standoff.finished carries handle, outcome, reason, people and items")
local keys = 0
for _ in pairs(heardOne[1]) do keys = keys + 1 end
check(keys == 5, "and nothing else")
check(#heardTwo == 0, "another add-on never hears it")
check(one.people.standoffStatus(handle) == "interrupted"
    and select(2, one.people.standoffStatus(handle)) == "standoff_stopped", "the ending is kept for status")
check(select(2, one.people.stopStandoff(handle)) == "standoff_not_found", "a finished standoff cannot be stopped")
check(settled[#settled] == "unaware", "the encounter is settled calm")

-- A callback that errors counts against the add-on, not LF.
local second = one.people.standoff({ "sc-dee" }, toll, function() error("add-on bug") end)
check(type(second) == "string" and one.people.stopStandoff(second) == true, "an erroring callback does not stop LF")
drain()
check(#heardOne == 2 and heardOne[2].handle == second, "the event still arrives")

-- The event's payload check: a bad payload is not delivered.
local bad = {
    { handle = "", outcome = "paid", people = { "sc-ann" }, items = {} },
    { handle = "h", outcome = "won", people = { "sc-ann" }, items = {} },
    { handle = "h", outcome = "paid", people = {}, items = {} },
    { handle = "h", outcome = "paid", people = { "sc-a", "sc-b", "sc-c", "sc-d", "sc-e" }, items = {} },
    { handle = "h", outcome = "paid", people = { "nobody" }, items = {} },
    { handle = "h", outcome = "paid", people = { "sc-ann" } },
    { handle = "h", outcome = "paid", people = { "sc-ann" }, items = { { type = "Base.Bandage", count = 8 } } },
    { handle = "h", outcome = "paid", people = { "sc-ann" }, items = { { type = "Base.Bandage" } } },
    { handle = "h", outcome = "paid", reason = 5, people = { "sc-ann" }, items = {} },
}
for _, payload in ipairs(bad) do SC.Lifecycle.publishStandoffFinished("sp.one", payload.handle, payload.outcome,
    payload.reason, payload.people, payload.items) end
drain()
check(#heardOne == 2, "a malformed standoff.finished is never delivered")
SC.Lifecycle.publishStandoffFinished("sp.one", "h", "paid", nil, { "sc-ann" }, { { type = "Base.Bandage", count = 2 } })
drain()
check(#heardOne == 3 and heardOne[3].items[1].type == "Base.Bandage" and heardOne[3].items[1].count == 2,
    "a good one is")

-- While the robbers are still loading, their standoff reads pending and can
-- be stopped; whoever loads afterwards is an ordinary stranger.
SC.AddonEndings.remember("sp.one", "lf-escort:8:9", "arrived")
local foreign, missing = one.people.standoffStatus("lf-escort:8:9")
check(foreign == nil and missing == "standoff_not_found", "a standoff status query rejects an escort handle")

local waiting = {}
SC.Persistence = { pendingHold = function(kind, owner, wanted)
    for id, held in pairs(waiting) do
        if kind == "standoff" and held.source == owner and held.handle == wanted then return held, id end
    end
end }
local function saved(id, wanted, outcome, reason)
    waiting[id] = { handle = wanted, source = "sp.one", members = { { key = "sc-fay", role = "leader" },
        { key = "sc-gil", role = "robber" } }, outcome = outcome, reason = reason,
        house = { anchor = { x = 1, y = 1, z = 0 } }, bandit = {} }
    return waiting[id]
end
local fay, gil = saved("sc-fay", "lf-standoff:3:1"), saved("sc-gil", "lf-standoff:3:1")
saved("sc-old", "lf-standoff:3:2", "fled")
check(one.people.standoffStatus("lf-standoff:3:1") == "pending"
    and one.people.standoffStatus("lf-standoff:3:2") == "fled", "a standoff can be read while its people load")
check(select(2, two.people.standoffStatus("lf-standoff:3:1")) == "standoff_not_found"
    and select(2, two.people.stopStandoff("lf-standoff:3:1")) == "standoff_not_found"
    and select(2, one.people.stopStandoff("lf-standoff:3:2")) == "standoff_not_found",
    "but not by another add-on, and an ended one can't be stopped")
local heard = #heardOne
check(one.people.stopStandoff("lf-standoff:3:1") == true, "it stops while they load")
drain()
check(#heardOne == heard + 1 and heardOne[#heardOne].outcome == "interrupted"
    and heardOne[#heardOne].reason == "standoff_stopped" and #heardOne[#heardOne].people == 2, "with its event")
check(one.people.standoffStatus("lf-standoff:3:1") == "interrupted" and fay.outcome == nil and gil.outcome == nil,
    "the ending is kept beside the saved rows")
waiting = {}
local fayRecord = person("sc-fay", "sp.one")
check(not Standoff.bindRestored(fayRecord, fay) and not Standoff.holds(fayRecord), "nobody is held after loading")
table.remove(heardOne)
SC.Persistence = nil

-- Disabling the add-on ends its standoff quietly.
local third = one.people.standoff({ "sc-ann" }, toll)
check(type(third) == "string", "a third standoff starts")
Standoff.dropOwner("sp.one")
drain()
check(#heardOne == 3 and select(2, one.people.standoffStatus(third)) == "addon_disabled",
    "a disabled add-on's standoff ends interrupted addon_disabled without an event")

assert(checks == 56, "api standoff checks ran: " .. checks)
