-- SPDX-License-Identifier: MIT
-- API 1.4 lf.groups.get: the state of one of the add-on's own groups, read
-- by its local name (SCAddonGroups.status). LF's own households and camps
-- and other add-ons' groups are never readable.
local SC = LivingFellows
local Host = SC.ApiHost
local Api = {}
SC.ApiGroups = Api

function Api.get(record, name)
    local groups = SC.AddonGroups
    if not (Host.isPublic14(record) and Host.isActive(record)) or Host.disabledReason(record, "groups")
        or not groups then
        return nil, "api_unavailable"
    end
    if not SC.StableValue.isAddonName(name) then return nil, "group_not_found" end
    local status = groups.status(record.id .. ":" .. name)
    if status then return status end
    return nil, "group_not_found"
end

return Api
