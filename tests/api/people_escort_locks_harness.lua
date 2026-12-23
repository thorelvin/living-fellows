-- SPDX-License-Identifier: MIT
-- API 1.4 escorts: the doors that pick companions treat someone on an
-- add-on's escort as a person. SCPeopleEscort is a stub here naming one
-- escorted person; each door is the real module.

local SC = LivingFellows
local U = SC.GameplayUtil
local checks = 0

local function check(value, message)
    checks = checks + 1
    assert(value, "escort locks check " .. tostring(checks) .. ": " .. message)
end

local escorted = { ["sc-ada"] = true }
SC.PeopleEscort = {
    isEscorted = function(record) return type(record) == "table" and escorted[record.id] == true end,
    isEscortedId = function(id) return escorted[id] == true end,
    lockFor = function(id)
        if escorted[id] then return "UI_SC_Escort_Locked", "the house on Ash Street" end
    end,
}
local actors, records = {}, {}
local function person(id, fields)
    local actor = { id = id, x = 10.5, y = 10.5, z = 0 }
    local record = { id = id, actor = actor, recruited = true, source = "test.people", key = id .. "-key",
        personStayUntil = 40, state = {} }
    for key, value in pairs(fields or {}) do record[key] = value end
    actors[actor], records[id] = record, record
    return record, actor
end
person("sc-ada")
person("sc-bob")
SC.Registry.byId = function(id) return records[id] end
SC.Registry.idOf = function(actor) local record = actors[actor] return record and record.id end
SC.Registry.snapshot = function()
    local list = {}
    for _, id in ipairs({ "sc-ada", "sc-bob" }) do list[#list + 1] = records[id] end
    return list
end
U.idOf = SC.Registry.idOf
U.isDead = function(value) return value ~= nil and value.dead == true end
U.position = function(value) if value and value.x then return value.x, value.y, value.z or 0 end end
SC.Commands = { issue = function() return true end, peek = function() return {} end }
SC.Persistence = SC.Persistence or { pendingRestoreStatus = function() return nil end }
local player = { x = 10.5, y = 11.5, z = 0 }

-- Player orders.
local function row(id)
    return { id = id, actor = records[id].actor, name = id, recruited = true, alive = true, available = true }
end
local open, reason, place = SC.Interaction.availability(row("sc-ada"), "stay", player)
check(open == false and reason == "UI_SC_Escort_Locked" and place == "the house on Ash Street",
    "an order on the escorted person is closed with the lock line and its place")
open, reason = SC.Interaction.availability(row("sc-ada"), "send_home", player)
check(open == false and reason == "UI_SC_Escort_Locked", "a trip home is closed too")
open, reason = SC.Interaction.availability(row("sc-ada"), "status", player)
check(reason ~= "UI_SC_Escort_Locked", "talk stays open")
open, reason = SC.Interaction.availability(row("sc-bob"), "stay", player)
check(reason ~= "UI_SC_Escort_Locked", "a companion's orders are not locked")

-- Add-on companion calls. A companion gets past the first check, wherever the
-- fixture's missing native layer stops it.
local function refused(fn, ...)
    local okay, _, reason = pcall(fn, ...)
    return okay and reason == "companion_not_found"
end
check(refused(SC.CompanionControl.order, "sc-ada", "stay") and not refused(SC.CompanionControl.order, "sc-bob", "stay"),
    "lf.companions.order does not reach the escorted person")
check(refused(SC.CompanionAdjust.adjust, "sc-ada", { health = 50 })
    and not refused(SC.CompanionAdjust.adjust, "sc-bob", { health = 50 }), "lf.companions.adjust does not reach them")
check(refused(SC.CompanionExchange.list, "sc-ada") and not refused(SC.CompanionExchange.list, "sc-bob"),
    "lf.inventory.list does not reach them")
check(refused(SC.CompanionLife.sendAway, "sc-ada", "test") and not refused(SC.CompanionLife.sendAway, "sc-bob", "test"),
    "lf.companions.sendAway does not reach them")

-- Views: a person, not a companion.
local ids = SC.CompanionView.listIds()
check(#ids == 1 and ids[1] == "sc-bob", "the companion list leaves the escorted person out")
SC.UI = SC.UI or {}
SC.UI.describeSnapshotEntry = function(value)
    local record = actors[value] or value
    return { id = record.id, name = record.id, alive = true, order = "follow", activity = "idle" }, false
end
local strangerIs = SC.PeopleStrangers.is
SC.PeopleStrangers.is = function(record) return record.recruited == false and record.personStayUntil ~= nil end
check(SC.CompanionView.snapshot("sc-ada", nil, true) == nil, "lf.companions.get does not see them")
local seen = SC.CompanionView.snapshot("sc-ada", nil, true, true)
check(seen and seen.recruited == false and seen.order == nil, "lf.people.get sees a person who is not recruited")
local companion = SC.CompanionView.snapshot("sc-bob", nil, true, true)
check(companion and companion.recruited == true, "a companion still reads as recruited")
local stranger = SC.PeopleStrangers.get("sc-ada")
check(stranger and stranger.recruited == false and stranger.source == "test.people",
    "the stranger view keeps the person unrecruited")

-- Their death is told as a person's.
local told = {}
SC.Lifecycle.on("person.died", "locks", function(data) told[#told + 1] = data end)
local personFate = SC.People.personFate
SC.People.personFate = function() return "died" end
SC.PeopleStrangers.noteDeath(records["sc-ada"])
SC.PeopleStrangers.noteDeath(records["sc-bob"])
SC.PeopleStrangers.pulse()
SC.People.personFate = personFate
check(#told == 1 and told[1].id == "sc-ada" and told[1].source == "test.people",
    "an escorted person's death is a person's death; a companion's is not")

-- A stranger told to stay holds the spot.
SC.PeopleStrangers.is = strangerIs
local walked, stopped = {}, 0
SC.Navigation = { request = function(actor, square, mode, options)
    walked[#walked + 1] = { actor = actor, square = square, mode = mode, options = options }
    return true, "walking"
end }
local squares = {}
U.gridSquare = function(x, y, z)
    local key = x .. ":" .. y .. ":" .. z
    squares[key] = squares[key] or { x = x, y = y, z = z }
    return squares[key]
end
U.squareOf = function(value) return value and U.gridSquare(math.floor(value.x), math.floor(value.y), math.floor(value.z or 0)) end
U.sameSquare = function(a, b) return a ~= nil and a == b end
U.stop = function() stopped = stopped + 1 end
local cal, calActor = person("sc-cal", { recruited = false })
local holding = { order = "stay", anchor = { x = 10.5, y = 10.5, z = 0 } }
local held, why = SC.People.holdNeutral(calActor, holding, {})
check(held == true and why == "person_holding" and stopped == 1, "on the spot, the stranger stands still")
calActor.x = 14.5
held, why = SC.People.holdNeutral(calActor, holding, {})
check(held == true and #walked == 1 and walked[1].square == squares["10:10:0"] and walked[1].mode == "walk",
    "off the spot, they walk back to it")
check(SC.People.holdNeutral(calActor, holding, { threatCount = 1 }) == nil and #walked == 1,
    "in danger they take cover instead")
check(SC.People.holdNeutral(calActor, { order = "wander", anchor = holding.anchor }, {}) == nil,
    "a wandering stranger is left alone")
check(SC.People.holdNeutral(records["sc-bob"].actor, holding, {}) == nil, "a companion is left alone")
cal.source = "builtin"
check(SC.People.holdNeutral(calActor, holding, {}) == nil, "LF's own strangers are left alone")

SC_TEST_REPORT = "PEOPLE_ESCORT_LOCKS_PASS checks=" .. tostring(checks)
