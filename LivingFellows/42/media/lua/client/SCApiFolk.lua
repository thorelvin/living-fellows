-- SPDX-License-Identifier: MIT
-- The saved state of one of the add-on's own Folk, addressed
-- by its local name (SCAddonFolk.status). Built-in Folk and other add-ons'
-- Folk are never readable.
local SC = LivingFellows
local Host = SC.ApiHost
local Api = {}
SC.ApiFolk = Api

local function resolve(record, name)
    local folk = SC.AddonFolk
    if not Host.isActive(record) or Host.disabledReason(record, "folk")
        or not folk then
        return nil, "api_unavailable"
    end
    if not SC.StableValue.isAddonName(name) then return nil, "folk_not_found" end
    return folk, record.id .. ":" .. name
end

function Api.get(record, name)
    local folk, id = resolve(record, name)
    if not folk then return nil, id end
    local status = folk.status(id)
    if status then return status end
    return nil, "folk_not_found"
end

function Api.setStage(record, name, stage)
    local folk, id = resolve(record, name)
    if not folk then return false, id end
    return folk.setStage(id, stage)
end

function Api.leave(record, name)
    local folk, id = resolve(record, name)
    if not folk then return false, id end
    return folk.leave(id)
end

return Api
