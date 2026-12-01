-- SPDX-License-Identifier: MIT
LivingFellows = LivingFellows or {}
local SC = LivingFellows
local Guard = SC.TraderVehicleGuard or {}
SC.TraderVehicleGuard = Guard
local wrapped = setmetatable({}, { __mode = "k" })
local deathInstalled = false

function Guard.allows(actor, vehicle)
    local visits = SC.TraderVisits
    return vehicle == nil or not visits or visits.mayDrive(actor, vehicle) == true
end

local function enter(action)
    return action.seat ~= 0 or Guard.allows(action.character, action.vehicle)
end

local function switch(action)
    return action.seatTo ~= 0 or Guard.allows(action.character, action.character:getVehicle())
end

local function drive(action)
    return Guard.allows(action.character, action.character:getVehicle())
end

local function tow(action)
    return Guard.allows(action.character, action.vehicleA)
        and Guard.allows(action.character, action.vehicleB)
end

local function canMoveKey(item)
    if not item or (item.hasModData and not item:hasModData()) then return true end
    local visits = SC.TraderVisits
    return not visits or not visits.isPrivateKey(item)
end

local function transfer(action, item)
    return canMoveKey(item or action.item)
end

local function grab(action)
    return canMoveKey(action.item and action.item:getItem())
end

local function wrap(class, permits, additional)
    if type(class) ~= "table" or wrapped[class] then return end
    local methods = { "isValid", "start", "perform", "complete", additional }
    for _, name in ipairs(methods) do
        local original = class[name]
        if type(original) == "function" then
            class[name] = function(action, ...)
                if permits(action, ...) then return original(action, ...) end
                if (name == "start" or name == "perform") and type(action.forceStop) == "function" then
                    action:forceStop()
                end
                return false
            end
        end
    end
    wrapped[class] = true
end

local function onDeath(actor)
    if SC.TraderVisits and SC.TraderVisits.onActorDeath then SC.TraderVisits.onActorDeath(actor) end
end

function Guard.install()
    wrap(ISEnterVehicle, enter)
    wrap(ISSwitchVehicleSeat, switch)
    wrap(ISStartVehicleEngine, drive)
    wrap(ISHotwireVehicle, drive)
    wrap(ISAttachTrailerToVehicle, tow, "attachTrailer")
    wrap(ISInventoryTransferAction, transfer, "transferItem")
    wrap(ISGrabItemAction, grab)
    if not deathInstalled and Events and Events.OnCharacterDeath and Events.OnCharacterDeath.Add then
        Events.OnCharacterDeath.Add(onDeath)
        deathInstalled = true
    end
end

if Events and Events.OnGameStart and Events.OnGameStart.Add then Events.OnGameStart.Add(Guard.install) end
