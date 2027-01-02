-- SPDX-License-Identifier: MIT

-- Somebody walks past, and now and then a head follows them for a moment.
-- Only the head moves. Work, orders, danger, talks and gestures come first.

LivingFellows = LivingFellows or {}
local SC = LivingFellows

SC.Gaze = SC.Gaze or {}
local Gaze = SC.Gaze

local function U() return SC.GameplayUtil end

local LOOK = "LFLook"
local NEAR, FAR = 1, 6
-- Angles in radians. Someone is noticed within NOTICE of straight ahead and
-- lost past LOSE. The head is at its limit at REACH.
local NOTICE, LOSE, REACH = math.rad(60), math.rad(80), math.rad(35)
local SCAN_MS, NEW_PASS_MS, LINGER_MS = 500, 4000, 500
-- A whole turn from one side to the other takes about two thirds of a second.
local SPEED = 3
local WATCHERS = 2
-- chance: in percent for each time someone passes. look: for how long.
local NATURE = {
    cautious = { chance = 60, look = 2600 },
    caring = { chance = 40, look = 2000 },
    practical = { chance = 30, look = 1100 },
    brave = { chance = 15, look = 1500 },
}
local PLAIN = { chance = 30, look = 1800 }

local people = setmetatable({}, { __mode = "k" })
local scanAt = 0

local function random(limit)
    return type(ZombRand) == "function" and math.floor(tonumber(ZombRand(math.max(1, math.floor(limit)))) or 0) or 0
end

local function mode()
    return SC.UserOptions and type(SC.UserOptions.get) == "function"
        and SC.UserOptions.get("naturalBehaviour") or "full"
end

-- How far to the side someone is: negative to the left, positive to the right.
local function side(actor, other)
    local x, y = U().position(actor)
    local ox, oy = U().position(other)
    local ahead = U().call(actor, "getForwardDirection")
    local fx, fy = tonumber((U().call(ahead, "getX"))), tonumber((U().call(ahead, "getY")))
    if not x or not ox or not fx or not fy then return nil end
    local dx, dy = ox - x, oy - y
    return math.atan2(fx * dy - fy * dx, fx * dx + fy * dy)
end

local function near(actor, other, range)
    return U().sameFloor(actor, other) and U().distance(actor, other) <= range
end

local function interest(actor, walker, player)
    local commands = SC.Commands and type(SC.Commands.peek) == "function" and SC.Commands.peek(actor) or nil
    commands = type(commands) == "table" and commands or {}
    local profile = type(commands.personalityProfile) == "table" and commands.personalityProfile or {}
    local name = string.lower(tostring(profile.archetype or ""))
    local nature = NATURE[name] or PLAIN
    local chance, look = nature.chance, nature.look
    if walker == player and commands.recruited ~= true then
        -- Strangers keep an eye on you.
        chance, look = chance + 25, look + 1500
    elseif name == "caring" and (tonumber((U().call(walker, "getHealth"))) or 1) < 0.75 then
        chance, look = chance + 30, look + 1000
    end
    local mood = SC.Relationship and type(SC.Relationship.mood) == "function" and SC.Relationship.mood(commands)
    if mood == "shaken" or mood == "low" then chance, look = chance / 5, look / 2 end
    if mode() == "calm" then chance = chance / 2 end
    return chance, look + random(900)
end

local function turn(actor, state, value)
    state.head = value
    return select(2, U().call(actor, "setHeadLookAroundDirection", value, 0)) == true
end

local function finish(actor, state, current)
    local gaze = state.gaze
    state.gaze = nil
    state.restUntil = current + 6000 + random(9000)
    turn(actor, state, 0)
    -- Another gesture may have taken over. That one ends by itself.
    if gaze.standing and SC.NativeVisualActions.extPlaying(actor) == LOOK then
        SC.NativeVisualActions.endExtGesture(actor)
    end
end

local function follow(actor, state, player, current)
    local gaze = state.gaze
    -- After a stutter the head goes on from where it was. It never jumps.
    local passed = math.max(0, math.min(70, current - gaze.at)) / 1000
    gaze.at = current
    if mode() == "off" or not SC.Idle.isFree(actor, player)
        or gaze.standing and SC.NativeVisualActions.extPlaying(actor) ~= LOOK then
        -- Something else wants the body: let go at once.
        finish(actor, state, current)
        return
    end
    local target = 0
    if not gaze.back then
        local walker = gaze.walker
        if U().isValidActor(walker) and U().call(walker, "isMoving") == true then gaze.movedAt = current end
        local angle = U().isValidActor(walker) and near(actor, walker, FAR + 2) and side(actor, walker) or nil
        if current >= gaze.till or angle == nil or math.abs(angle) > LOSE
            or current - gaze.movedAt > LINGER_MS then
            gaze.back = true
        else
            target = math.max(-1, math.min(1, angle / REACH))
        end
    end
    local step = SPEED * passed
    turn(actor, state, state.head + math.max(-step, math.min(step, target - state.head)))
    if gaze.back and state.head == 0 then finish(actor, state, current) end
end

local function begin(actor, state, walker, look, current)
    local seated = U().call(actor, "isSittingOnFurniture") == true
    -- Seated people turn the head by themselves. Standing ones need our pose.
    if not turn(actor, state, 0) then return false end
    if not seated and U().move(actor, "walk", {
        action = "ext_gesture", ext = LOOK, humanAnimationOnly = true }) ~= true then return false end
    state.gaze = { walker = walker, standing = not seated, at = current, movedAt = current, till = current + look }
    return true
end

-- Each time someone passes counts once, whether anybody looks or not.
local function scan(player, list, current)
    local walkers, watched = {}, {}
    if U().call(player, "isMoving") == true and U().call(player, "getVehicle") == nil then walkers[1] = player end
    for _, record in ipairs(list) do
        local actor = record.actor
        if actor ~= nil and U().isValidActor(actor) then
            if U().call(actor, "isMoving") == true then walkers[#walkers + 1] = actor end
            local gaze = people[actor] and people[actor].gaze
            if gaze then watched[gaze.walker] = (watched[gaze.walker] or 0) + 1 end
        end
    end
    if #walkers == 0 then return end
    for _, record in ipairs(list) do
        local actor = record.actor
        if actor ~= nil and U().isValidActor(actor) and not U().isDead(actor) then
            local state = people[actor]
            if not state then
                state = { head = 0, restUntil = 0, seen = setmetatable({}, { __mode = "k" }) }
                people[actor] = state
            end
            for _, walker in ipairs(walkers) do
                if walker ~= actor and near(actor, walker, FAR) and U().distance(actor, walker) >= NEAR then
                    local angle = side(actor, walker)
                    if angle and math.abs(angle) <= NOTICE then
                        local fresh = current - (state.seen[walker] or -math.huge) > NEW_PASS_MS
                        state.seen[walker] = current
                        if fresh and not state.gaze and current >= state.restUntil
                            and (watched[walker] or 0) < WATCHERS then
                            local chance, look = interest(actor, walker, player)
                            if random(100) < chance and SC.Idle.isCalm(record) and SC.Idle.isFree(actor, player)
                                and SC.NativeVisualActions.extPlaying(actor) == nil
                                and U().canSee(actor, walker) == true
                                and begin(actor, state, walker, look, current) then
                                watched[walker] = (watched[walker] or 0) + 1
                            end
                        end
                    end
                end
            end
        end
    end
end

-- Many times a second, so that the head moves evenly.
function Gaze.update(player, list, current)
    if player == nil then return false end
    local looking = false
    for actor, state in pairs(people) do
        if state.gaze then
            if U().isValidActor(actor) and not U().isDead(actor) then
                follow(actor, state, player, current)
                looking = true
            else
                people[actor] = nil
            end
        end
    end
    if current >= scanAt or scanAt - current > SCAN_MS then
        scanAt = current + SCAN_MS
        if mode() ~= "off" then scan(player, list, current) end
    end
    return looking
end

function Gaze.active(actor) return people[actor] ~= nil and people[actor].gaze ~= nil end

function Gaze.reset()
    people, scanAt = setmetatable({}, { __mode = "k" }), 0
end

return Gaze
