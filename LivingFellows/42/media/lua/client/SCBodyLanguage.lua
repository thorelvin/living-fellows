-- SPDX-License-Identifier: MIT

-- The body tells how someone is, and that they noticed you: heavy breath
-- after a run, shivers, a hand on what hurts, a turn towards you when you
-- come in, a wave after a long time apart, a goodnight.
-- It never walks anyone anywhere. Work, orders and danger come first.

LivingFellows = LivingFellows or {}
local SC = LivingFellows

SC.BodyLanguage = SC.BodyLanguage or {}
local Body = SC.BodyLanguage

local function U() return SC.GameplayUtil end

local actors = setmetatable({}, { __mode = "k" })
local BREATH = "LFBreath"
local RANGE, ROOM = 20, 7
local LOOKS_MS = 600000
-- How each nature shows it. wait: before they react. away: how long you must
-- have been gone to be worth a look, at most looks times in ten minutes.
-- look: how long it lasts. hours: apart before a greeting. near and far: the
-- sign up close and across a room. shows: how much cold and pain they show.
local NATURE = {
    cautious = { wait = 250, away = 60000, looks = 5, look = 3500, hours = 5, near = "yes", far = "yes", shows = 1.2 },
    brave = { wait = 900, away = 180000, looks = 2, look = 4500, hours = 5, near = "thumbsup", far = "wavehi", shows = 0.35 },
    caring = { wait = 400, away = 90000, looks = 4, look = 4000, hours = 3, near = "wavehi", far = "wavehi", shows = 1 },
    practical = { wait = 500, away = 150000, looks = 2, look = 1800, hours = 6, near = "yes", far = "yes", shows = 0.7 },
}
local PLAIN = { wait = 500, away = 120000, looks = 3, look = 3000, hours = 5, near = "yes", far = "wavehi", shows = 1 }
-- These run until somebody ends them.
local ENDS = { Shiver = 3500, PainArmL = 4000, PainArmR = 4000, PainHandL = 4000, PainHandR = 4000,
    PainLegL = 4000, PainLegR = 4000, PainTorso = 4000, PainHead1 = 4000 }
local HURTS = { Hand_L = "PainHandL", Hand_R = "PainHandR", ForeArm_L = "PainArmL", ForeArm_R = "PainArmR",
    UpperArm_L = "PainArmL", UpperArm_R = "PainArmR", UpperLeg_L = "PainLegL", UpperLeg_R = "PainLegR",
    LowerLeg_L = "PainLegL", LowerLeg_R = "PainLegR", Foot_L = "PainLegL", Foot_R = "PainLegR",
    Torso_Upper = "PainTorso", Torso_Lower = "PainTorso", Head = "PainHead1", Neck = "PainHead1" }
local GOODNIGHT = {
    common = { "Goodnight.", "I'm going to lie down. Goodnight.", "That's me done for today. Goodnight.",
        "Night. Wake me if anything happens." },
    brave = { "Goodnight. Tomorrow we do it again." },
    cautious = { "Goodnight. The doors are shut, aren't they?" },
    caring = { "Goodnight. Get some sleep yourself, all right?" },
    practical = { "Goodnight. Early start tomorrow." },
}
local defined = false

local function on()
    local mode = SC.UserOptions and type(SC.UserOptions.get) == "function"
        and SC.UserOptions.get("naturalBehaviour") or "full"
    return mode ~= "off", mode == "calm"
end

local function random(limit)
    return type(ZombRand) == "function" and math.floor(tonumber(ZombRand(math.max(1, math.floor(limit)))) or 0) or 0
end

local function stateOf(actor)
    local state = actors[actor]
    if not state then
        state = { breath = 0, shown = 0, looks = 0, looksFrom = -math.huge }
        actors[actor] = state
    end
    return state
end

local function clock()
    local time = type(getGameTime) == "function" and getGameTime() or nil
    return tonumber((U().call(time, "getWorldAgeHours"))) or 0, tonumber((U().call(time, "getHour"))) or 12
end

local function commandsOf(actor)
    return SC.Commands and type(SC.Commands.peek) == "function" and SC.Commands.peek(actor) or nil
end

local function natureOf(commands)
    local profile = type(commands) == "table" and commands.personalityProfile
    local name = string.lower(tostring(type(profile) == "table" and profile.archetype or ""))
    return NATURE[name] or PLAIN, name
end

-- Up while running or fighting, down again over about a minute. Someone worn
-- out breathes hard for longer. The Java part shows it in the standing pose.
local function breathe(actor, state, seconds)
    local call = U().call
    local worn = 1 - math.max(0, math.min(1, tonumber(U().characterStatValue(actor, "ENDURANCE", 1)) or 1))
    if call(actor, "isMoving") == true and (call(actor, "isRunning") == true or call(actor, "isSprinting") == true)
        or call(actor, "isAttacking") == true then
        state.breath = math.min(1, state.breath + 0.07 * seconds)
    else
        state.breath = math.max(0, state.breath - (worn > 0.4 and 0.01 or 0.017) * seconds)
    end
    local value = math.min(0.9, state.breath)
    if value ~= state.shown and (value == 0 or math.abs(value - state.shown) >= 0.03) then
        state.shown = value
        call(actor, "setVariable", BREATH, value)
    end
end

-- What to add to the small movements right now (SCIdle).
function Body.hints(actor)
    local call, list, shows = U().call, {}, natureOf(commandsOf(actor)).shows
    local body = call(actor, "getBodyDamage")
    local warmth = tonumber(U().characterStatValue(actor, "TEMPERATURE", 37)) or 37
    if warmth > 20 and warmth < 36.5 then
        list[#list + 1] = { "Shiver", (warmth < 35.5 and 30 or 12) * shows }
    end
    local parts, worst, name = call(body, "getBodyParts"), 20, nil
    for index = 0, math.min(tonumber((call(parts, "size"))) or 0, 32) - 1 do
        local part = call(parts, "get", index)
        local pain = tonumber((call(part, "getPain"))) or 0
        local kind = pain > worst and HURTS[tostring((call(part, "getType")))] or nil
        if kind then worst, name = pain, kind end
    end
    if name then list[#list + 1] = { name, math.min(20, worst / 3) * shows } end
    return list
end

-- SCIdle tells us what it started, so that it also ends.
function Body.started(actor, name, current)
    if ENDS[name] then stateOf(actor).endAt = current + ENDS[name] end
end

local function free(actor, player)
    return SC.Idle ~= nil and SC.Idle.isFree(actor, player) == true
end

local function face(actor, where)
    return U().move(actor, "walk", { action = "face_alert", stableFacing = true, targetPosition = where }) == true
end

local function signal(actor, emote)
    return SC.Relationship ~= nil and type(SC.Relationship.playEmote) == "function"
        and SC.Relationship.playEmote(actor, emote) == true
end

local function heavyHearted(commands)
    local mood = SC.Relationship and type(SC.Relationship.mood) == "function" and SC.Relationship.mood(commands)
    return mood == "shaken" or mood == "low"
end

local function friendly(commands)
    return type(commands) == "table" and commands.recruited == true and not heavyHearted(commands)
end

-- After a short absence: how long is worth a look, how many, how long each.
-- A heavy heart barely looks up. A stranger keeps an eye on you. Low trust
-- alone says nothing: it starts near zero for everyone who joins.
local function attention(nature, commands)
    if type(commands) ~= "table" then return nature.away, nature.looks, nature.look end
    if heavyHearted(commands) then return nature.away * 2, 1, 1200 end
    if commands.recruited ~= true then return nature.away / 2, nature.looks + 3, nature.look + 1500 end
    return nature.away, nature.looks, nature.look
end

-- Whether the player just came in, and how much that means.
local function notice(actor, state, player, current, calmMode)
    local here = U().sameFloor(actor, player) and U().distance(actor, player) <= ROOM
        and U().canSee(actor, player) == true
    local age, hour = clock()
    local commands = commandsOf(actor)
    local nature, name = natureOf(commands)
    if not here then
        state.awayFrom = state.awayFrom or current
        return
    end
    -- The first sight after a load is no arrival.
    local away = state.seenAge and state.awayFrom and current - state.awayFrom or 0
    local apart = state.seenAge and age - state.seenAge or 0
    state.awayFrom, state.seenAge = nil, age
    state.greetAge = state.greetAge or age
    local morning = hour >= 5 and hour < 11 and age - state.greetAge >= 9
    local close = type(commands) == "table" and (tonumber(commands.bond) or 0) >= 70
    local worth, looks, look = attention(nature, commands)
    -- Caring people see that you are hurt.
    if name == "caring" and friendly(commands) and (tonumber((U().call(player, "getHealth"))) or 1) < 0.75 then look = look + 2500 end
    if apart >= nature.hours - (close and 2 or 0) or morning then
        state.react = { greet = friendly(commands), nature = nature, look = look,
            at = current + nature.wait + random(700), till = current + 8000 }
        state.greetAge = age
    elseif away >= worth then
        if current - state.looksFrom > LOOKS_MS then state.looks, state.looksFrom = 0, current end
        if state.looks < (calmMode and 1 or looks) then
            state.looks = state.looks + 1
            state.react = { nature = nature, look = look, at = current + nature.wait + random(700), till = current + 5000 }
        end
    end
end

-- Turn, maybe a sign, then back to where they looked before.
local function react(actor, state, player, current)
    local plan = state.react
    if current > plan.till then state.react = nil return false end
    if current < plan.at or not free(actor, player) then return false end
    state.react = nil
    local seated = U().call(actor, "isSittingOnFurniture") == true
    -- Any turn makes a seated person stand up, so they only look up once.
    if seated then return false end
    local x, y, z = U().position(actor)
    local px, py = U().position(player)
    local ahead = U().call(actor, "getForwardDirection")
    local dx, dy = tonumber((U().call(ahead, "getX"))), tonumber((U().call(ahead, "getY")))
    if not face(actor, { x = px, y = py, z = z }) then return false end
    if plan.greet then
        state.signAt, state.sign = current + 700, U().distance(actor, player) > 3 and plan.nature.far or plan.nature.near
    end
    if dx and dy and not plan.greet then
        state.back = { at = current + plan.look + random(1000), x = x, y = y,
            to = { x = x + dx * 3, y = y + dy * 3, z = z } }
    end
    return true
end

-- Once a second, before the small movements. One person turns at a time.
function Body.update(player, list, current)
    local enabled, calmMode = on()
    if player == nil then return false end
    local busy = false
    for _, record in ipairs(list) do
        local actor = record.actor
        if actor ~= nil and U().isValidActor(actor) and not U().isDead(actor) then
            local state = stateOf(actor)
            local seconds = math.max(0, math.min(5, (current - (state.at or current)) / 1000))
            state.at = current
            if not enabled then
                if state.shown ~= 0 then
                    state.shown, state.breath = 0, 0
                    U().call(actor, "setVariable", BREATH, 0)
                end
                state.react, state.back, state.sign, state.awayFrom = nil, nil, nil, nil
            elseif U().distance(actor, player) <= RANGE then
                breathe(actor, state, seconds)
                notice(actor, state, player, current, calmMode)
                if state.react and not busy then busy = react(actor, state, player, current) end
                if state.sign and current >= state.signAt then
                    if free(actor, player) then signal(actor, state.sign) end
                    state.sign = nil
                end
                if state.back and current >= state.back.at then
                    local x, y = U().position(actor)
                    if x == state.back.x and y == state.back.y and free(actor, player) then face(actor, state.back.to) end
                    state.back = nil
                end
            else
                state.awayFrom = state.awayFrom or current
            end
            if state.endAt and current >= state.endAt then
                state.endAt = nil
                SC.NativeVisualActions.endExtGesture(actor)
            end
        end
    end
    return busy
end

-- The end of a talk: a nod, not just the last word.
function Body.talkEnded(actor)
    if not on() or actor == nil then return false end
    local state = stateOf(actor)
    state.sign, state.signAt = "yes", U().nowMs() + 400
    return true
end

-- On the way to bed in the evening, to whoever is awake and near.
function Body.bedtime(actor)
    if not on() or actor == nil then return false end
    local age, hour = clock()
    if hour < 20 and hour >= 4 then return false end
    local state = stateOf(actor)
    if state.nightAge and age - state.nightAge < 10 then return false end
    local player = type(getSpecificPlayer) == "function" and getSpecificPlayer(0) or nil
    if player == nil or U().isDead(player) or U().call(player, "isAsleep") == true
        or not U().sameFloor(actor, player) or U().distance(actor, player) > ROOM
        or not U().canSee(actor, player) then return false end
    local commands, current = commandsOf(actor), U().nowMs()
    if not friendly(commands) or not SC.Dialogue
        or SC.Banter and SC.Banter.budgetAllows and not SC.Banter.budgetAllows(current) then return false end
    if not defined then
        SC.Dialogue.define("body.goodnight", GOODNIGHT, "BodyLanguage")
        defined = true
    end
    local ok, spoken = pcall(SC.Dialogue.say, actor, "body.goodnight", nil, nil,
        { state = commands, recentLimit = 3, salt = "goodnight:" .. tostring(math.floor(age)) })
    if not ok or spoken ~= true then return false end
    state.nightAge = age
    if SC.Banter and SC.Banter.spendBudget then SC.Banter.spendBudget(current) end
    return true
end

-- SCDowntime tells us what someone begins.
function Body.begun(actor, activity)
    return SC.DowntimeActivities.activityPosture(activity) == "bed" and Body.bedtime(actor)
end

function Body.reset() actors = setmetatable({}, { __mode = "k" }) end

return Body
