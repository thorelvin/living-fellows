-- SPDX-License-Identifier: MIT
-- lf.places: watched spots and place words (SCPlaces), one-time
-- zombie clearing (SCPlaceClearing) and protected buildings
-- (SCPlaceProtection).
local SC = LivingFellows
local Host = SC.ApiHost
local Api = {}
SC.ApiPlaces = Api

local function active(record)
    return Host.isActive(record) and not Host.disabledReason(record, "places")
end

function Api.warmStreets()
    if SC.Places then SC.Places.warmStreets() end
end

function Api.find(record, options)
    local buildings = SC.PlaceBuildings
    if not active(record) or not buildings then return nil, "api_unavailable" end
    local result, reason, path, rule = buildings.find(options)
    if path then return Host.fieldFailure(record.id, nil, reason, path, rule) end
    return result, reason
end

function Api.prepare(record, request)
    local prepared = SC.PreparedPlaces
    if not active(record) or not prepared then return false, "api_unavailable" end
    local accepted, reason, path, rule = prepared.prepare(record.id, request)
    if path then return Host.fieldFailure(record.id, false, reason, path, rule) end
    return accepted, reason
end

function Api.prepareStatus(record, name)
    local prepared = SC.PreparedPlaces
    if not active(record) or not prepared then return nil, "api_unavailable" end
    return prepared.status(record.id, name)
end

local function guarded(record, callback)
    if callback then
        return function(payload)
            Host.guard(record, "places", "watch", callback, payload)
        end
    end
end

function Api.watch(record, area, onEnter, onLeave)
    local places = SC.Places
    if not active(record) or not places then return nil, "api_unavailable" end
    if onEnter ~= nil and type(onEnter) ~= "function" then
        return Host.fieldFailure(record.id, nil, "place_invalid", "onEnter", "must be a function")
    end
    if onLeave ~= nil and type(onLeave) ~= "function" then
        return Host.fieldFailure(record.id, nil, "place_invalid", "onLeave", "must be a function")
    end
    local handle, reason, path, rule = places.watch(record.id, area,
        guarded(record, onEnter), guarded(record, onLeave), Host.events and Host.events.canQueuePlace)
    if handle then return handle end
    if path then return Host.fieldFailure(record.id, nil, reason, path, rule) end
    return nil, reason
end

function Api.unwatch(record, handle)
    local places = SC.Places
    if not active(record) or not places then return false, "api_unavailable" end
    return places.unwatch(record.id, handle)
end

local function readyToInspect(record)
    return active(record) and SC.Places and Host.save and Host.save.readyFacts()[record.id] ~= nil
end

local function zoneFailure(record, name)
    if not readyToInspect(record) or not Host.save.areas or not Host.events
        or not Host.events.worldAgeHours then return "api_unavailable" end
    if not SC.StableValue.isAddonName(name) then return "zone_name_invalid" end
end

function Api.trackZone(record, name, area)
    local failure = zoneFailure(record, name)
    if failure then return false, failure end
    local ok, reason, path, rule = SC.Places.trackZone(record.id, name, area,
        Host.save.areas, Host.events.worldAgeHours)
    if path then return Host.fieldFailure(record.id, false, reason, path, rule) end
    return ok, reason
end

function Api.zoneStatus(record, name)
    local failure = zoneFailure(record, name)
    if failure then return nil, failure end
    return SC.Places.zoneStatus(record.id, name, Host.save.areas)
end

function Api.stopZone(record, name)
    local failure = zoneFailure(record, name)
    if failure then return false, failure end
    return SC.Places.stopZone(record.id, name, Host.save.areas)
end

function Api.door(record, point, side)
    if not readyToInspect(record) then return nil, "api_unavailable" end
    return SC.Places.door(point, side)
end

function Api.stove(record, point)
    if not readyToInspect(record) then return nil, "api_unavailable" end
    return SC.Places.stove(point)
end

function Api.inspect(record, point)
    if not readyToInspect(record) then return nil, "api_unavailable" end
    return SC.Places.inspect(point)
end

function Api.describe(record, point)
    local places = SC.Places
    if not active(record) or not places then return nil, "api_unavailable" end
    local result, reason, path, rule = places.describe(point)
    if result then return result end
    if path then return Host.fieldFailure(record.id, nil, reason, path, rule) end
    return nil, reason
end

function Api.clear(record, area, onFinished)
    local clearing = SC.PlaceClearing
    if not active(record) or not clearing then return nil, "api_unavailable" end
    -- SCPlaceClearing checks the callback's type; a function runs guarded.
    local callback = onFinished
    if type(onFinished) == "function" then
        callback = function(payload)
            Host.guard(record, "places", "clear", onFinished, payload)
        end
    end
    local handle, reason, path, rule = clearing.start(record.id, area, callback)
    if handle then return handle end
    if path then return Host.fieldFailure(record.id, nil, reason, path, rule) end
    return nil, reason
end

function Api.clearStatus(record, handle)
    local clearing = SC.PlaceClearing
    if not active(record) or not clearing then return nil, "api_unavailable" end
    return clearing.status(record.id, handle)
end

function Api.protect(record, point, options)
    local protection = SC.PlaceProtection
    if not active(record) or not protection then return nil, "api_unavailable" end
    local handle, reason, path, rule = protection.start(record.id, point, options)
    if handle then return handle end
    if path then return Host.fieldFailure(record.id, nil, reason, path, rule) end
    return nil, reason
end

function Api.release(record, handle)
    local protection = SC.PlaceProtection
    if not active(record) or not protection then return false, "api_unavailable" end
    return protection.release(record.id, handle)
end

function Api.protectStatus(record, handle)
    local protection = SC.PlaceProtection
    if not active(record) or not protection then return nil, "api_unavailable" end
    return protection.status(record.id, handle)
end

Host.onDisable("places", function(record)
    if SC.Places then SC.Places.dropOwner(record.id) end
    if SC.PlaceClearing then SC.PlaceClearing.dropOwner(record.id) end
    if SC.PlaceProtection then SC.PlaceProtection.dropOwner(record.id) end
end)

return Api
