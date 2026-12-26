-- SPDX-License-Identifier: MIT
-- Real Commands + ActionSupervisor + BaseWork cancellation. Move here, Check
-- room and the door orders ask Navigation at once, and Navigation refuses while
-- an activity holds the companion. The order must end routine activities first,
-- leave treatment, firefighting and player actions alone, and stop nothing when
-- the order itself is not possible.
local SC, checks = LivingFellows, 0
local C, S = SC.Commands, SC.ActionSupervisor
local actors, records, residents = {}, {}, {}
local base = { id = "move-camp", core = { x = 0, y = 0, z = 0 }, zones = {}, jobs = {},
    settings = { routines = false } }
local current, serial = 10000, 0
local requests, interactions, calls, campHeld = {}, {}, {}, nil
local function check(value, message)
    checks = checks + 1
    assert(value, "move order handoff check " .. checks .. ": " .. message)
end
local function shallow(value)
    local result = {}
    for key, item in pairs(value or {}) do result[key] = item end
    return result
end
local function square(x, y, z)
    return { x = x, y = y, z = z or 0, getRoom = function() return "room" end }
end
SC.GameplayUtil = {
    nowMs = function() return current end,
    config = SC.Config.get,
    idOf = function(value) return value.id end,
    isDead = function() return false end,
    isValidActor = function(value) return value ~= nil end,
    isSquareFree = function(value) return value.blocked ~= true end,
    modData = function(value) return value:getModData() end,
    position = function(value) return value.x, value.y, value.z or 0 end,
    gridSquare = square,
    squareOf = function(value) return square(value.x, value.y, value.z) end,
    loadedSquare = function(value) return value end,
    characterStatValue = function() return 0 end,
    distance = function(a, b) return math.sqrt((a.x - b.x)^2 + (a.y - b.y)^2) end,
    resolveActor = function(id) return records[id] and records[id].actor, records[id] end,
    registryLiving = function() return actors end,
    copyShallow = shallow,
    call = function(value, method, ...)
        if value and type(value[method]) == "function" then return value[method](value, ...), true end
        return nil, false
    end,
    safeSubsystem = function(_, _, callback, ...)
        local okay, first, second, third = pcall(callback, ...)
        return okay, first, second, third
    end,
}
SC.Registry = { byId = function(id) return records[id] end }
SC.BaseLife = {
    active = function() return base end,
    resident = function(id) return residents[id] end,
    jobFor = function() return nil end,
    job = function() return nil end,
    isInside = function() return true end,
    setDuty = function() error("a move never takes a resident off duty") end,
}
-- As the real ones: refused while somebody else owns the companion.
SC.Navigation = {
    peek = function() return nil end,
    cancel = function() return true end,
    request = function(actor, target, _, intent)
        local free, reason = S.movementPermission(actor, intent.action, intent)
        if not free then return false, reason end
        requests[#requests + 1] = { actor = actor, target = target, action = intent.action }
        return true, "path_searching"
    end,
    interact = function(actor, object, action)
        local free, reason = S.movementPermission(actor, action, {})
        if not free then return false, "locomotion_" .. reason end
        interactions[#interactions + 1] = { actor = actor, object = object, action = action }
        return true, "done"
    end,
}
SC.FloorSort = { cancelActor = function(actor)
    calls[#calls + 1] = "camp"
    return actor ~= campHeld, actor == campHeld and "exact_stock_return_pending" or nil
end }
local function owned(actor, owner)
    local token = S.current(actor)
    return token and token.owner == owner and token or nil
end
SC.Downtime = { cancel = function(actor, reason)
    calls[#calls + 1] = "downtime"
    if owned(actor, "downtime") then S.cancel(actor, reason) end
    return true
end }
SC.Decision = { cancelWork = function() calls[#calls + 1] = "work" return true end }
SC.Encounter = { cancelScavenge = function(actor, reason)
    calls[#calls + 1] = "scavenge"
    if owned(actor, "encounter") then S.cancel(actor, reason) end
    return true
end }
SC.Logistics = { reset = function(actor)
    calls[#calls + 1] = "logistics"
    if owned(actor, "logistics") then S.cancel(actor, "logistics_reset") end
    return true
end }

local function companion(order)
    serial, current = serial + 1, current + 60000
    local actor = { id = "move-" .. serial, x = 12, y = 0, z = 0,
        data = { SC_Recruited = true, SC_Order = order, SC_MoveMode = "walk", SC_MoveModeVersion = 2,
            SC_Scavenge = false, SC_RideWithPlayer = false, SC_AnchorX = 0, SC_AnchorY = 0, SC_AnchorZ = 0,
            SC_CommandSerial = 10, SC_Group = "Alpha" } }
    function actor:getModData() return self.data end
    actors[#actors + 1] = actor
    records[actor.id] = { actor = actor, id = actor.id, recruited = true, state = {} }
    if order == "base_duty" then residents[actor.id] = { baseId = base.id, role = "generalist", duty = true } end
    check(C.peek(actor).order == order, "the fixture starts on " .. order)
    requests, interactions, calls = {}, {}, {}
    return actor
end
local function holds(actor, owner, priority, phase, specification)
    local spec = specification or {}
    spec.owner, spec.action, spec.priority, spec.targetKey = owner, owner .. "_act", priority, "held:" .. serial
    local token, reason = S.begin(actor, spec)
    check(token ~= nil, owner .. " holds the companion: " .. tostring(reason))
    if phase then check(S.transition(token, phase), owner .. " reaches " .. phase) end
    check(S.movementPermission(actor, "ordered_move", {}) == false, owner .. " keeps routes away")
    return token
end
local far, door = square(30, 0, 0), { x = 24, y = 0, z = 0 }
local orders = {
    { "move_to", { square = far }, "ordered_move", "move_to" },
    { "check_room", { square = far }, "check_room", "check_room" },
    { "open_door", { object = door }, "approach_interaction", "interact" },
}

-- Each routine activity ends, whichever order it is and wherever they live.
-- What knows how to stop it does so first, as with Follow; the third value is
-- the reason it gives. The last two are left to the owner service.
local routine = {
    { "logistics", S.Priority.WORK, "logistics_reset" }, { "downtime", S.Priority.DOWNTIME, "command" },
    { "encounter", S.Priority.WORK, "new_command" },
    { "fishing_net", S.Priority.WORK, "new_command" }, { "radio_work", 58, "new_command" },
}
for _, home in ipairs({ "follow", "stay", "base_duty" }) do
    for _, activity in ipairs(routine) do
        for _, order in ipairs(orders) do
            local actor, ended = companion(home), nil
            local token = holds(actor, activity[1], activity[2], "approaching",
                { onCancel = function(_, why) ended = why return true end })
            local label = order[1] .. " against " .. activity[1] .. " on " .. home
            local accepted, why = C.issue(actor.id, order[1], order[2], nil)
            check(accepted == true and why == "path_searching", label .. ": " .. tostring(why))
            check(ended == activity[3] and not S.isCurrent(token), label .. " ends it through its owner: " .. tostring(ended))
            check(#requests == 1 and requests[1].action == order[3], label .. " asks for one route")
            check(C.peek(actor).order == order[4], label .. " leaves the order in place")
        end
    end
end
-- A door within reach.
local near = companion("stay")
holds(near, "logistics", S.Priority.WORK, "approaching", {})
check(C.issue(near.id, "close_door", { object = { x = 13, y = 0, z = 0 } }, nil) == true
    and #interactions == 1 and S.current(near) == nil, "a door beside them ends it too")

-- Above routine work: the owner stays, nothing else is stopped, and it is said.
for _, home in ipairs({ "follow", "base_duty" }) do
    for _, held in ipairs({ { "camp_fire", S.Priority.NEEDS - 1 }, { "medical", S.Priority.NEEDS },
        { "drive", S.Priority.TRAVEL }, { "player_control", S.Priority.PLAYER },
        { "medical", S.Priority.COMBAT_RESCUE } }) do
        for _, order in ipairs(orders) do
            local actor = companion(home)
            local token = holds(actor, held[1], held[2], "approaching", {})
            local label = order[1] .. " against " .. held[1] .. " on " .. home
            local accepted, why = C.issue(actor.id, order[1], order[2], nil)
            check(accepted == false and string.sub(tostring(why), 1, 13) == "action_owned:", label .. ": " .. tostring(why))
            check(S.isCurrent(token) and #calls == 0 and #requests == 0, label .. " leaves it alone")
            check(C.peek(actor).order == home and C.pendingBaseOrder(actor) == false, label .. " changes no order")
        end
    end
end

-- An impossible order stops nothing.
local wall = square(31, 0, 0)
wall.blocked = true
local outside = square(32, 0, 0)
outside.getRoom = function() return nil end
for _, case in ipairs({ { "move_to", { square = wall }, "invalid_destination" },
    { "check_room", { square = outside }, "room_check_requires_room" }, { "open_door", nil, "missing_door" } }) do
    local actor = companion("follow")
    local token = holds(actor, "logistics", S.Priority.WORK, "approaching", {})
    local accepted, why = C.issue(actor.id, case[1], case[2], nil)
    check(accepted == false and why == case[3] and S.isCurrent(token) and #calls == 0,
        case[1] .. " that cannot be done: " .. tostring(why))
end

-- A chore's last moment cannot be cut. A follower's order is refused, a
-- resident's is carried out as soon as the chore lets go.
for _, home in ipairs({ "follow", "base_duty" }) do
    local actor = companion(home)
    local token = holds(actor, "logistics", S.Priority.WORK, "committing", {})
    local accepted, why = C.issue(actor.id, "move_to", { square = far }, nil)
    check(S.isCurrent(token) and #requests == 0 and C.peek(actor).order == home, "a commit is never cut")
    if home == "follow" then
        check(accepted == false and string.sub(why, 1, 13) == "action_owned:", "the follower's order is refused: " .. tostring(why))
    else
        check(accepted == true and why == "base_order_pending" and C.pendingBaseOrder(actor) == true,
            "the resident's order waits: " .. tostring(why))
        check(S.fail(token, "storage_full"), "the chore lets go")
        current = current + 600
        C.updatePendingOrder(actor, nil, current)
        check(#requests == 1 and requests[1].target == far and C.peek(actor).order == "move_to",
            "the waiting order follows")
    end
end
-- Camp work that must hand something back first.
local sorter = companion("base_duty")
local token = holds(sorter, "logistics", S.Priority.WORK, "approaching", {})
campHeld = sorter
local accepted, why, detail = C.issue(sorter.id, "move_to", { square = far }, nil)
check(accepted == true and why == "base_order_pending" and detail == "exact_stock_return_pending"
    and S.isCurrent(token), "camp work that cannot stop yet keeps the order waiting")
campHeld = nil
current = current + 600
C.updatePendingOrder(sorter, nil, current)
check(C.peek(sorter).order == "move_to" and residents[sorter.id].duty == true and not S.isCurrent(token),
    "then they go, and still live at camp")

-- Nobody holds them: as before, nothing is asked of camp work first.
local free = companion("base_duty")
check(C.issue(free.id, "move_to", { square = far }, nil) == true and #requests == 1,
    "an idle resident goes at once")
check(table.concat(calls, " ") == "downtime work scavenge logistics",
    "an accepted order ends each kind of activity once: " .. table.concat(calls, " "))

print("MOVE_ORDER_HANDOFF_PASS checks=" .. checks)
