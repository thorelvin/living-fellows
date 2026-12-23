-- SPDX-License-Identifier: MIT
-- API 1.4 lf.people.escort, stopEscort and escortStatus (SCPeopleEscort), and
-- lf.people.leave (SCPeopleStrangers).
local SC = LivingFellows
local Host = SC.ApiHost
local Api = {}
SC.ApiPeopleEscort = Api

local function active(record)
    return Host.isPublic14(record) and Host.isActive(record) and not Host.disabledReason(record, "people")
end

function Api.escort(record, id, target, onFinished)
    local escort = SC.PeopleEscort
    if not active(record) or not escort then return nil, "api_unavailable" end
    local callback
    if onFinished ~= nil then
        if type(onFinished) ~= "function" then
            return Host.fieldFailure(record.id, nil, "escort_invalid", "onFinished", "must be a function")
        end
        -- Errors count against the add-on like any other callback.
        callback = function(payload)
            Host.guard(record, "people", "escort", onFinished, payload)
        end
    end
    local handle, reason, path, rule = escort.start(record.id, id, target, callback)
    if handle then return handle end
    if path then return Host.fieldFailure(record.id, nil, reason, path, rule) end
    return nil, reason
end

function Api.stopEscort(record, handle)
    local escort = SC.PeopleEscort
    if not active(record) or not escort then return false, "api_unavailable" end
    return escort.stop(record.id, handle)
end

function Api.escortStatus(record, handle)
    local escort = SC.PeopleEscort
    if not active(record) or not escort then return nil, "api_unavailable" end
    return escort.status(record.id, handle)
end

-- The add-on's own stranger walks away and is removed once unseen.
function Api.leave(record, id)
    local strangers = SC.PeopleStrangers
    if not active(record) or not strangers then return nil, "api_unavailable" end
    return strangers.leave(record.id, id)
end

Host.onDisable("people", function(record)
    if SC.PeopleEscort then SC.PeopleEscort.dropOwner(record.id) end
end)

return Api
