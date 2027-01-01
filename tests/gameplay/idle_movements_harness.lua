-- SPDX-License-Identifier: MIT
-- Small idle movements and where residents stand.

local SC = LivingFellows
local checks = 0
local function check(value, message)
    checks = checks + 1
    assert(value, "idle check " .. checks .. ": " .. message)
end

local seed = 7
function ZombRand(limit)
    seed = (seed * 16807) % 2147483647
    return seed % limit
end
local hour = 12
function getGameTime() return { getHour = function() return hour end } end

local config = { idleMovementMinMs = 15000, idleMovementMaxMs = 60000, yawnFatigue = 0.5,
    yawnEveningHour = 21, yawnMorningHour = 6 }
local played, clock = {}, 0
local mode = "full"
local squares, doors, windows, walls, taken = {}, {}, {}, {}, {}
local function at(x, y) return squares[x .. "," .. y] end
local function edge(map, a, b) return a and b and (map[a.x .. "," .. a.y .. ">" .. b.x .. "," .. b.y]) end
SC.UserOptions = { get = function(key) return key == "naturalBehaviour" and mode or nil end }
SC.Commands = { peek = function(actor) return actor.commands end }
SC.Topology = { barrierBetween = function(a, b)
    if edge(doors, a, b) then return {}, "door" end
    if edge(windows, a, b) then return {}, "window" end
    return nil, "none"
end }
SC.GameplayUtil = {
    config = function(key) return assert(config[key], key) end,
    isValidActor = function() return true end,
    isDead = function(actor) return actor.dead == true end,
    call = function(target, name, ...)
        local method = target and target[name]
        if method then return method(target, ...), true end
        return nil, false
    end,
    distance = function(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end,
    characterStatValue = function(actor, stat, fallback) return actor[stat] or fallback end,
    position = function(target) return target.x, target.y, target.z or 0 end,
    gridSquare = function(x, y) return at(x, y) end,
    edgeBlocked = function(a, b) return edge(walls, a, b) == true or edge(windows, a, b) == true end,
    isSquareFree = function(square) return square ~= nil and not taken[square.x .. "," .. square.y] end,
    move = function(actor, _, intent)
        played[#played + 1] = { actor = actor, name = intent.ext, at = clock }
        return true
    end,
}

local function person(x, state)
    local actor = { x = x, y = 0, commands = {}, state = state or "idle" }
    function actor:getCurrentActionContextStateName() return self.state end
    function actor:isMoving() return self.moving == true end
    function actor:isAiming() return self.aiming == true end
    function actor:isSneaking() return self.sneaking == true end
    function actor:isAsleep() return self.asleep == true end
    return actor
end
local player = person(0)
local people = { person(1), person(2), person(3, "sitonfurniture"), person(4) }
local list = {}
for index, actor in ipairs(people) do list[index] = { actor = actor, runtime = {} } end
local function run(seconds)
    for _ = 1, seconds do
        clock = clock + 1000
        SC.Idle.update(player, list, clock)
    end
end

-- Ten quiet minutes.
run(600)
local last, count = {}, {}
for index, entry in ipairs(played) do
    local before = last[entry.actor]
    if before then
        check(before.name ~= entry.name, "never the same movement twice in a row")
        check(entry.at - before.at >= 15000, "at least fifteen seconds between two movements")
    end
    if played[index - 1] then
        check(entry.at - played[index - 1].at >= 2500, "neighbours never start together")
    end
    last[entry.actor] = entry
    count[entry.actor] = (count[entry.actor] or 0) + 1
    check(entry.name ~= "Yawn" and entry.name ~= "ChewNails" and entry.name ~= "WipeBrow",
        "no yawning, worry or sweat on a mild, safe day")
end
for _, actor in ipairs(people) do check(count[actor] and count[actor] >= 8, "everyone moves now and then") end

-- Anything else comes first.
local function silent(change, undo, message)
    change()
    local before = #played
    run(180)
    check(#played == before, message)
    undo()
end
local function each(key, value, prior)
    return function() for _, actor in ipairs(people) do actor[key] = value end end,
        function() for _, actor in ipairs(people) do actor[key] = prior end end
end
for _, key in ipairs({ "moving", "aiming", "sneaking", "asleep", "dead" }) do
    local change, undo = each(key, true, nil)
    silent(change, undo, "nothing while " .. key)
end
silent(function() for _, actor in ipairs(people) do actor.was, actor.state = actor.state, "actions" end end,
    function() for _, actor in ipairs(people) do actor.state = actor.was end end, "nothing during an action")
silent(function() SC.ActionSupervisor = { current = function() return { owner = "medical", action = "bandage" } end } end,
    function() SC.ActionSupervisor = nil end, "nothing while work owns them")
silent(function() SC.Positioning = { activeConversation = function() return {} end } end,
    function() SC.Positioning = nil end, "nothing during a talk")
silent(function() player.x = 100 end, function() player.x = 0 end, "nothing far from the player")
silent(function() mode = "off" end, function() mode = "full" end, "nothing when switched off")
silent(function()
    player.moving = true
    for _, actor in ipairs(people) do actor.commands.order = "follow" end
end, function()
    player.moving = nil
    for _, actor in ipairs(people) do actor.commands.order = nil end
end, "nothing while they follow a walking player")
silent(function()
    for _, actor in ipairs(people) do actor.commands.order, actor.home, actor.x = "follow", actor.x, actor.x + 11 end
end, function()
    for _, actor in ipairs(people) do actor.commands.order, actor.x = nil, actor.home end
end, "nothing while a follower still has a way to go")
do -- Stopping for a moment on the way is not a rest.
    local before = #played
    for _ = 1, 60 do
        for _, actor in ipairs(people) do actor.x = actor.x + 0.01 end
        run(3)
    end
    check(#played == before, "nothing between two steps")
end
silent(function() for _, record in ipairs(list) do record.runtime.snapshot = { threatCount = 1 } end end,
    function() for _, record in ipairs(list) do record.runtime.snapshot = nil end end, "nothing in danger")

-- After danger they bite their nails; the evening makes them yawn.
local function names(seconds)
    local first, found = #played + 1, {}
    run(seconds)
    for index = first, #played do found[played[index].name] = (found[played[index].name] or 0) + 1 end
    return found, #played - first + 1
end
check(names(170).ChewNails ~= nil, "worry shows for a while after danger")
run(300)
hour = 22
local late = names(600)
check(late.Yawn ~= nil or late.TiredStretch ~= nil, "late in the evening they look tired")
hour = 12
local _, full = names(900)
mode = "calm"
local _, quiet = names(900)
check(quiet > 0 and quiet < full * 0.7, "Calm moves less often than Full")
mode = "full"

-- A room of 7 by 7: walls around, a window in the north, a door in the west.
local room = {}
for x = 1, 7 do for y = 1, 7 do squares[x .. "," .. y] = { x = x, y = y, getRoom = function() return room end } end end
squares["4,0"] = { x = 4, y = 0, getRoom = function() end }
squares["0,4"] = { x = 0, y = 4, getRoom = function() end }
windows["4,1>4,0"], doors["1,4>0,4"] = true, true
local middle, middleFace = SC.Idle.place(at(4, 4))
local wall, wallFace = SC.Idle.place(at(7, 4))
local view, viewFace = SC.Idle.place(at(4, 1))
local door = SC.Idle.place(at(1, 4))
local corner, cornerFace = SC.Idle.place(at(7, 7))
check(wall > middle and view > wall and door < middle, "window, wall, middle, doorway: in that order")
check(middleFace == nil, "nothing to lean on in the middle, so no forced direction")
check(wallFace.x < 7 and wallFace.y == 4.5, "back to the wall, facing the room")
check(viewFace.y < 1 and viewFace.x == 4.5, "at the window they look out")
check(corner == wall and cornerFace.x < 7 and cornerFace.y < 7, "from a corner they face the room")
local _, workFace = SC.Idle.place(at(7, 4), true)
check(workFace.x > 7, "with work in hand they face the wall")

-- Someone who has to go ends the movement first, once.
local told, now = {}, 1000
local body = { setVariable = function() end, reportEvent = function(_, event) told[#told + 1] = event end }
local visual = SC.NativeVisualActions
visual.configure({ nowMs = function() return now end, useProvider = function() end,
    invoke = function(object, name, ...) object[name](object, ...) return true end })
check(not visual.endExtGesture(body) and #told == 0, "nothing to end")
check(visual.extGesture(body, { ext = "WipeBrow" }, { directNative = true }), "a movement starts")
now = 2000
check(visual.endExtGesture(body) and told[2] == "ExtFinishing", "walking off ends it")
check(not visual.endExtGesture(body) and #told == 2, "and only once")
visual.extGesture(body, { ext = "WipeBrow" }, { directNative = true })
now = 30000
check(not visual.endExtGesture(body) and #told == 3, "a movement long over needs no ending")
visual.extGesture(body, { ext = "LFLook" }, { directNative = true })
check(visual.extPlaying(body) == "LFLook" and not visual.extGesture(body, { ext = "Yawn" }, { directNative = true }), "no yawn while the head follows someone")
visual.endExtGesture(body) check(visual.extPlaying(body) == nil and visual.extGesture(body, { ext = "Yawn" }, { directNative = true }), "afterwards it may")

print("IDLE_MOVEMENTS_PASS checks=" .. checks)
