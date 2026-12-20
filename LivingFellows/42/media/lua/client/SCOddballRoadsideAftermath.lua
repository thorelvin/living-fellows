-- SPDX-License-Identifier: MIT
-- The two crash endings share a verified, stopped wreck.
local SC = LivingFellows
local Aftermath = {}
SC.OddballRoadsideAftermath = Aftermath

local exits = setmetatable({}, { __mode = "k" })
local falls = setmetatable({}, { __mode = "k" })
local function U() return SC.GameplayUtil end

local function call(object, name, ...)
    return U().call(object, name, ...)
end

local function native(name, ...)
    local bridge = SCBridge
    local method = bridge and bridge[name]
    if type(method) ~= "function" then return false end
    local ok, result = pcall(method, ...)
    if not ok and SC.Call and type(SC.Call.logEngineFailure) == "function" then
        SC.Call.logEngineFailure(name, result)
    end
    return ok and result == true
end

function Aftermath.fireAllowed()
    return native("roadsideFireAllowed")
end

local function transition(value, stage, now)
    value.aftermath, value.aftermathAt = stage, now
    return stage == "complete"
end

local function elapsed(value, now)
    return now - (tonumber(value.aftermathAt) or now)
end

local function setDoor(car, part, door, locked, open)
    call(door, "setLocked", locked)
    call(door, "setOpen", open)
    call(car, "transmitPartDoor", part)
    return call(door, "isLocked") == locked and call(door, "isOpen") == open
end

local function exitDriver(actor, car, now)
    if call(actor, "getVehicle") ~= car
        or call(car, "getSeat", actor) ~= 0 then return false end
    local part = call(car, "getPassengerDoor", 0)
    local door = call(part, "getDoor")
    if door == nil then return false end
    local started = exits[actor]
    if started == nil then
        if not setDoor(car, part, door, false, true) then return false end
        call(actor, "setVariable", "bExitingVehicle", true)
        call(car, "playPassengerSound", 0, "exit")
        exits[actor] = now
    end
    call(car, "playPassengerAnim", 0, "exit")
    if call(actor, "getVariableString", "ExitAnimationFinished") ~= "true"
        and now - (started or now) < 1200 then return false end
    call(actor, "clearVariable", "bExitingVehicle")
    call(actor, "clearVariable", "ExitAnimationFinished")
    exits[actor] = nil
    if SC.Vehicle.exit(actor, car, 0, { immediateExit = true }) == true
        and call(actor, "getVehicle") == nil then return true end
    -- An obstructed native exit leaves the driver seated. Retry from a
    -- closed door once the game can supply a safe square.
    setDoor(car, part, door, true, false)
    call(car, "playPassengerAnim", 0, "idle")
    return false
end

local function requestFall(actor, token)
    if call(actor, "getVehicle") ~= nil or SC.Actor.stop(actor) ~= true then return false end
    -- The stock front-fall animation sets BumpDone on its last frame.
    call(actor, "setHitFromBehind", true)
    call(actor, "setFallOnFront", true)
    call(actor, "setBumpDone", false)
    call(actor, "setKnockedDown", true)
    if call(actor, "isKnockedDown") ~= true or call(actor, "isBumpDone") ~= false then
        return false
    end
    falls[actor] = token
    return true
end

local function poleCrash(value, actor, car, now, say)
    if value.aftermath == "impact" then
        say("impact")
        if elapsed(value, now) >= 1900 and exitDriver(actor, car, now) then
            return transition(value, "standing", now)
        end
    elseif value.aftermath == "standing" then
        say("standing")
        if elapsed(value, now) >= 1300 and requestFall(actor, value.token) then
            return transition(value, "falling", now)
        end
    elseif value.aftermath == "falling" then
        -- Native animation state is rebuilt on a cold load. Let the restored
        -- actor fall before completing the death that was still pending.
        if falls[actor] ~= value.token then
            requestFall(actor, value.token)
        elseif native("finishRoadsideFallDeath", actor, car, value.token) then
            return transition(value, "complete", now)
        end
    end
    return false
end

local function fireCrash(value, actor, car, now, say)
    if value.aftermath == "impact" then
        say("impact")
        if elapsed(value, now) >= 2000 and call(actor, "getVehicle") == car
            and call(car, "getSeat", actor) == 0
            and native("igniteRoadsideWreck", car, value.token) then
            return transition(value, "burning", now)
        end
    elseif value.aftermath == "burning" then
        if elapsed(value, now) < 2600 then
            say("ignition")
        else
            say("last")
        end
        if elapsed(value, now) >= 5000
            and native("finishRoadsideSeatedDeath", actor, car, value.token) then
            return transition(value, "complete", now)
        end
    end
    return false
end

function Aftermath.update(kind, value, actor, car, now, say)
    if value.aftermath == "complete" then return true end
    if car ~= nil and native("roadsideDeathDone", car, value.token) then
        return transition(value, "complete", now)
    end
    if actor == nil or car == nil or U().isDead(actor) then return false end
    local speed = tonumber((call(car, "getCurrentSpeedKmHour")))
    if speed == nil or math.abs(speed) > 0.5 then return false end
    if value.aftermath == nil then transition(value, "impact", now) end
    if call(car, "isEngineStarted") == true then call(car, "shutOff") end
    if kind == "pole" then return poleCrash(value, actor, car, now, say) end
    if kind == "fire" then return fireCrash(value, actor, car, now, say) end
    return false
end

return Aftermath
