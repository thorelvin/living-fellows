-- SPDX-License-Identifier: MIT
-- API 1.4 lf.people.escort, stopEscort and escortStatus (SCPeopleEscort),
-- lf.people.leave (SCPeopleStrangers), and lf.people.standoff, stopStandoff
-- and standoffStatus (SCAddonStandoff).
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

-- One to four of the add-on's own strangers rob the player with LF's
-- challenge and toll; onFinished hears the one ending.
function Api.standoff(record, ids, demand, onFinished)
    local standoff = SC.AddonStandoff
    if not active(record) or not standoff then return nil, "api_unavailable" end
    local callback
    if onFinished ~= nil then
        if type(onFinished) ~= "function" then
            return Host.fieldFailure(record.id, nil, "standoff_invalid", "onFinished", "must be a function")
        end
        callback = function(payload)
            Host.guard(record, "people", "standoff", onFinished, payload)
        end
    end
    local handle, reason, path, rule = standoff.start(record.id, ids, demand, callback)
    if handle then return handle end
    if path then return Host.fieldFailure(record.id, nil, reason, path, rule) end
    return nil, reason
end

function Api.stopStandoff(record, handle)
    local standoff = SC.AddonStandoff
    if not active(record) or not standoff then return false, "api_unavailable" end
    return standoff.stop(record.id, handle)
end

function Api.standoffStatus(record, handle)
    local standoff = SC.AddonStandoff
    if not active(record) or not standoff then return nil, "api_unavailable" end
    return standoff.status(record.id, handle)
end

function Api.say(record, id, text)
    if not active(record) or not SC.AddonDialogue or not SC.AddonScenes then return false, "api_unavailable" end
    local ok, reason, path, rule = SC.AddonDialogue.say(record.id, id, text)
    if path then return Host.fieldFailure(record.id, false, reason, path, rule) end
    return ok, reason
end

function Api.playScene(record, scene, onFinished)
    local scenes = SC.AddonScenes
    if not active(record) or not scenes then return nil, "api_unavailable" end
    local callback
    if onFinished ~= nil then
        if type(onFinished) ~= "function" then
            return Host.fieldFailure(record.id, nil, "scene_invalid", "onFinished", "must be a function")
        end
        callback = function(payload)
            Host.guard(record, "people", "playScene", onFinished, payload)
        end
    end
    local handle, reason, path, rule = scenes.start(record.id, scene, callback)
    if path then return Host.fieldFailure(record.id, nil, reason, path, rule) end
    return handle, reason
end

function Api.stopScene(record, handle)
    if not active(record) or not SC.AddonScenes then return false, "api_unavailable" end
    return SC.AddonScenes.stop(record.id, handle)
end

function Api.sceneStatus(record, handle)
    if not active(record) or not SC.AddonScenes then return nil, "api_unavailable" end
    return SC.AddonScenes.status(record.id, handle)
end

Host.onDisable("people", function(record)
    if SC.AddonScenes then SC.AddonScenes.dropOwner(record.id) end
    if SC.PeopleEscort then SC.PeopleEscort.dropOwner(record.id) end
    if SC.AddonStandoff then SC.AddonStandoff.dropOwner(record.id) end
end)

return Api
