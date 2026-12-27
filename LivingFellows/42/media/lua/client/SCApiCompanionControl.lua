-- SPDX-License-Identifier: MIT
-- API 1.4 lf.companions moves and routes, built-in orders and emotes
-- (SCCompanionControl).
local SC = LivingFellows
local Host = SC.ApiHost
local Api = {}
SC.ApiCompanionControl = Api

local function active(record)
    return Host.isPublic14(record) and Host.isActive(record) and not Host.disabledReason(record, "companions")
end

function Api.moveTo(record, id, target, onFinished)
    local control = SC.CompanionControl
    if not active(record) or not control then return nil, "api_unavailable" end
    local callback
    if onFinished ~= nil then
        if type(onFinished) ~= "function" then
            return Host.fieldFailure(record.id, nil, "move_invalid", "onFinished", "must be a function")
        end
        -- Errors count against the add-on like any other callback.
        callback = function(payload)
            Host.guard(record, "companions", "moveTo", onFinished, payload)
        end
    end
    local handle, reason, path, rule = control.moveTo(record.id, id, target, callback)
    if handle then return handle end
    if path then return Host.fieldFailure(record.id, nil, reason, path, rule) end
    return nil, reason
end

function Api.moveStatus(record, handle)
    local control = SC.CompanionControl
    if not active(record) or not control then return nil, "api_unavailable" end
    return control.moveStatus(record.id, handle)
end

function Api.stopMove(record, handle)
    local control = SC.CompanionControl
    if not active(record) or not control then return false, "api_unavailable" end
    return control.stopMove(record.id, handle)
end

function Api.order(record, id, name)
    local control = SC.CompanionControl
    if not active(record) or not control then return false, "api_unavailable" end
    return control.order(id, name)
end

function Api.emote(record, id, name)
    local control = SC.CompanionControl
    if not active(record) or not control then return false, "api_unavailable" end
    return control.emote(id, name)
end

function Api.remember(record, id, text)
    local control = SC.CompanionControl
    if not active(record) or not control or not SC.AddonDialogue or not SC.Commands then
        return false, "api_unavailable"
    end
    local ok, reason, path, rule = control.remember(record.id, id, text)
    if path then return Host.fieldFailure(record.id, false, reason, path, rule) end
    return ok, reason
end

Host.onDisable("companions", function(record)
    if SC.CompanionControl then SC.CompanionControl.dropOwner(record.id) end
end)

return Api
