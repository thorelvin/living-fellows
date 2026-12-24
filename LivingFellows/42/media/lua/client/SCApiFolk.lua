-- SPDX-License-Identifier: MIT
-- API 1.4 lf.folk.get: the saved state of one of the add-on's own Folk, read
-- by its local name (SCAddonFolk.status). Built-in Folk and other add-ons'
-- Folk are never readable.
local SC = LivingFellows
local Host = SC.ApiHost
local Api = {}
SC.ApiFolk = Api

function Api.get(record, name)
    local folk = SC.AddonFolk
    if not (Host.isPublic14(record) and Host.isActive(record)) or Host.disabledReason(record, "folk")
        or not folk then
        return nil, "api_unavailable"
    end
    if not SC.StableValue.isAddonName(name) then return nil, "folk_not_found" end
    local status = folk.status(record.id .. ":" .. name)
    if status then return status end
    return nil, "folk_not_found"
end

return Api
