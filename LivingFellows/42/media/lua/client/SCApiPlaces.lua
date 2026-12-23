-- SPDX-License-Identifier: MIT
-- API 1.4 lf.places: watched spots and place words (SCPlaces).
local SC = LivingFellows
local Host = SC.ApiHost
local Api = {}
SC.ApiPlaces = Api

local function active(record)
    return Host.isPublic14(record) and Host.isActive(record) and not Host.disabledReason(record, "places")
end

function Api.watch(record, area, onEnter)
    local places = SC.Places
    if not active(record) or not places then return nil, "api_unavailable" end
    local callback
    if onEnter ~= nil then
        if type(onEnter) ~= "function" then
            return Host.fieldFailure(record.id, nil, "place_invalid", "onEnter", "must be a function")
        end
        -- Errors count against the add-on like any other callback.
        callback = function(payload)
            Host.guard(record, "places", "watch", onEnter, payload)
        end
    end
    local handle, reason, path, rule = places.watch(record.id, area, callback)
    if handle then return handle end
    if path then return Host.fieldFailure(record.id, nil, reason, path, rule) end
    return nil, reason
end

function Api.unwatch(record, handle)
    local places = SC.Places
    if not active(record) or not places then return false, "api_unavailable" end
    return places.unwatch(record.id, handle)
end

function Api.describe(record, point)
    local places = SC.Places
    if not active(record) or not places then return nil, "api_unavailable" end
    local result, reason, path, rule = places.describe(point)
    if result then return result end
    if path then return Host.fieldFailure(record.id, nil, reason, path, rule) end
    return nil, reason
end

Host.onDisable("places", function(record)
    if SC.Places then SC.Places.dropOwner(record.id) end
end)

return Api
