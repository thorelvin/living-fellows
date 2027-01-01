-- SPDX-License-Identifier: MIT

-- Small movements while nothing happens: shifting about, a hand to the brow,
-- a look at the floor. Also which way a resident faces where they stand.
-- Animation only. Work, orders, danger, talks and sleep always come first.

LivingFellows = LivingFellows or {}
local SC = LivingFellows

SC.Idle = SC.Idle or {}
local Idle = SC.Idle

local function U() return SC.GameplayUtil end

local actors = setmetatable({}, { __mode = "k" })
local SIDES = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }
-- Action states in which the body is free for a small movement.
local FREE_STATE = { idle = true, sitonfurniture = true }
local RANGE = 20
local NEIGHBOUR_RANGE, NEIGHBOUR_MS = 8, 2500
local WORRIED_MS = 180000
-- A short stop on the way somewhere is not a rest.
local SETTLED_MS, FOLLOW_RANGE = 4000, 8

local function pace()
    local mode = SC.UserOptions and type(SC.UserOptions.get) == "function"
        and SC.UserOptions.get("naturalBehaviour") or "full"
    if mode == "off" then return nil end
    return mode == "calm" and 2.5 or 1
end

local function random(limit)
    limit = math.max(1, math.floor(limit))
    return type(ZombRand) == "function" and math.floor(tonumber(ZombRand(limit)) or 0) or 0
end

local function nextGap(scale)
    local least, most = U().config("idleMovementMinMs"), U().config("idleMovementMaxMs")
    return (least + random(math.max(1, most - least))) * scale
end

local function calm(record)
    local runtime = type(record.runtime) == "table" and record.runtime or nil
    local snapshot = runtime and (type(runtime.senses) == "table" and runtime.senses.current or runtime.snapshot)
    if type(snapshot) ~= "table" then return true end
    local leader = type(snapshot.player) == "table" and snapshot.player or {}
    return (tonumber(snapshot.threatCount) or #(snapshot.threats or {})) == 0
        and (tonumber(snapshot.immediateCount) or 0) == 0
        and (tonumber(snapshot.pressure) or 0) == 0
        and (tonumber(leader.danger) or 0) == 0
end

local function commandsOf(actor)
    return SC.Commands and type(SC.Commands.peek) == "function" and SC.Commands.peek(actor) or nil
end

local function free(actor, commands, player)
    local utility = U()
    if not utility.isValidActor(actor) or utility.isDead(actor)
        or utility.call(actor, "getVehicle") ~= nil or utility.call(actor, "isAsleep") == true
        or utility.call(actor, "isMoving") == true or utility.call(actor, "isTurning") == true
        or utility.call(actor, "isAiming") == true or utility.call(actor, "isSneaking") == true then
        return false
    end
    local context = select(1, utility.call(actor, "getCurrentActionContextStateName"))
    if FREE_STATE[string.lower(tostring(context or ""))] ~= true then return false end
    if commands and commands.order == "follow" and utility.call(player, "isMoving") == true then return false end
    if SC.ZombieAttack and SC.ZombieAttack.isGrabbed and SC.ZombieAttack.isGrabbed(actor) == true then return false end
    if SC.Positioning and SC.Positioning.activeConversation
        and SC.Positioning.activeConversation(actor) ~= nil then return false end
    local native = SC.NativeActions
    if native and native.visualStatus and native.visualStatus(actor) == "active" then return false end
    local owner = SC.ActionSupervisor and SC.ActionSupervisor.current and SC.ActionSupervisor.current(actor)
    return owner == nil or owner.owner == "downtime" and owner.action == "sit"
end

local function warm(actor)
    local endurance = tonumber(U().characterStatValue(actor, "ENDURANCE", 1)) or 1
    if endurance < 0.7 then return true end
    if type(getClimateManager) ~= "function" then return false end
    local degrees = tonumber((U().call(getClimateManager(), "getAirTemperatureForCharacter", actor)))
    return degrees ~= nil and degrees >= 27
end

local function tired(actor)
    if (tonumber(U().characterStatValue(actor, "FATIGUE", 0)) or 0) >= U().config("yawnFatigue") then return true end
    local hour = type(getGameTime) == "function" and tonumber((U().call(getGameTime(), "getHour"))) or 12
    return hour >= U().config("yawnEveningHour") or hour < U().config("yawnMorningHour")
end

-- What suits this moment. The deep bend (ShiftWeight) is big, so it stays rare.
local function choices(actor, commands, state, current)
    local list = { { "1", 2 }, { "2", 3 }, { "3", 3 }, { "4", 3 }, { "BridgeNose", 1 },
        { "PullAtColar", 1 }, { "WipeTorso1", 1 }, { "ShiftWeight", 0.5 } }
    local function add(...)
        for _, entry in ipairs({ ... }) do list[#list + 1] = entry end
    end
    local profile = commands and commands.personalityProfile
    local nature = string.lower(tostring(type(profile) == "table" and profile.archetype or ""))
    if nature == "cautious" or current - (state.dangerAt or -math.huge) < WORRIED_MS then
        add({ "ChewNails", 4 }, { "PullAtColar", 3 })
    end
    if nature == "brave" then add({ "WipeTorso1", 2 }, { "2", 2 }) end
    if nature == "practical" then add({ "WipeArmL", 2 }, { "WipeTorso1", 2 }) end
    if nature == "caring" then add({ "3", 2 }, { "4", 2 }) end
    if warm(actor) then add({ "WipeBrow", 5 }, { "WipeHead", 2 }, { "WipeArmL", 1 }, { "WipeTorso1", 2 }) end
    if tired(actor) then add({ "Yawn", 2 }, { "TiredStretch", 3 }, { "BridgeNose", 3 }) end
    if SC.BodyLanguage then
        for _, entry in ipairs(SC.BodyLanguage.hints(actor)) do list[#list + 1] = entry end
    end
    return list
end

local function pick(list, last)
    local total = 0
    for _, entry in ipairs(list) do if entry[1] ~= last then total = total + entry[2] end end
    local mark = random(total * 100) / 100
    for _, entry in ipairs(list) do
        if entry[1] ~= last then
            mark = mark - entry[2]
            if mark < 0 then return entry[1] end
        end
    end
end

local function neighbourJustMoved(actor, list, current)
    for _, record in ipairs(list) do
        local other = record.actor
        local state = other ~= actor and other ~= nil and actors[other] or nil
        if state and state.playedAt and current - state.playedAt < NEIGHBOUR_MS
            and U().distance(actor, other) <= NEIGHBOUR_RANGE then return true end
    end
    return false
end

-- Once a second: at most one person starts a movement.
function Idle.update(player, list, current)
    local scale = pace()
    if scale == nil or player == nil then return false, "idle_off" end
    local due, dueState, dueCommands
    for _, record in ipairs(list) do
        local actor = record.actor
        if actor ~= nil then
            local state = actors[actor]
            if not state then
                -- Everyone starts at their own moment.
                state = { nextAt = current + 2000 + random(nextGap(scale)) }
                actors[actor] = state
            end
            if not calm(record) then
                state.dangerAt = current
                state.nextAt = math.max(state.nextAt, current + 8000 + random(8000))
            elseif current >= state.nextAt and (due == nil or state.nextAt < dueState.nextAt) then
                local commands = commandsOf(actor)
                local x, y = U().position(actor)
                local range = commands and commands.order == "follow" and FOLLOW_RANGE or RANGE
                if x ~= state.x or y ~= state.y then
                    state.x, state.y, state.nextAt = x, y, current + SETTLED_MS
                elseif U().distance(actor, player) <= range and free(actor, commands, player)
                    and not neighbourJustMoved(actor, list, current) then
                    due, dueState, dueCommands = actor, state, commands
                else
                    -- Busy or too far away: look again in a while, not at once.
                    state.nextAt = current + 2000 + random(5000)
                end
            end
        end
    end
    if due == nil then return false, "idle_nobody" end
    local name = pick(choices(due, dueCommands, dueState, current), dueState.last)
    dueState.nextAt = current + nextGap(scale)
    if name == nil or U().move(due, "walk", {
        action = "ext_gesture", ext = name, humanAnimationOnly = true,
    }) ~= true then return false, "idle_rejected" end
    dueState.last, dueState.playedAt = name, current
    if SC.BodyLanguage then SC.BodyLanguage.started(due, name, current) end
    return true, name
end

-- How good a tile is to stand on, and where to look from there. A wall at the
-- back or a window is good; a doorway or the middle of the room is not.
-- With work in hand people face the wall or the furniture instead.
function Idle.place(square, working)
    local x, y, z = U().position(square)
    if x == nil then return 0 end
    x, y = math.floor(x), math.floor(y)
    local score, walls, backX, backY, window = 0, 0, 0, 0, nil
    for _, side in ipairs(SIDES) do
        local beside = U().gridSquare(x + side[1], y + side[2], z or 0)
        local _, kind = SC.Topology.barrierBetween(square, beside)
        if kind == "door" then
            score = score - 12
        elseif kind == "window" then
            window = side
        elseif beside == nil or U().edgeBlocked(square, beside) or not U().isSquareFree(beside) then
            walls = walls + 1
            backX, backY = backX + side[1], backY + side[2]
        elseif select(1, U().call(beside, "getRoom")) ~= select(1, U().call(square, "getRoom")) then
            score = score - 12 -- An opening without a door.
        end
    end
    if window then score = score + 4 elseif walls == 0 then score = score - 9 else score = score + 3 end
    local lookX, lookY
    if window and not working then
        lookX, lookY = window[1], window[2]
    elseif backX ~= 0 or backY ~= 0 then
        local turn = working and 1 or -1
        lookX, lookY = backX * turn, backY * turn
    end
    return score, lookX and { x = x + 0.5 + lookX * 3, y = y + 0.5 + lookY * 3, z = z or 0 } or nil
end

-- No danger around this person.
function Idle.isCalm(record) return calm(record) end

-- Whether someone's body is free for a small movement right now.
function Idle.isFree(actor, player) return free(actor, commandsOf(actor), player) end

function Idle.reset() actors = setmetatable({}, { __mode = "k" }) end

return Idle
