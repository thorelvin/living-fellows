-- SPDX-License-Identifier: MIT
-- API 1.4 lf.groups.get: the state of one of the add-on's own groups, read
-- by its local name (SCAddonGroups.status). LF's own households and camps
-- and other add-ons' groups are never readable.
local SC = LivingFellows
local Host = SC.ApiHost
local Api = {}
SC.ApiGroups = Api

local function active(record)
    return Host.isPublic14(record) and Host.isActive(record) and not Host.disabledReason(record, "groups")
end

function Api.get(record, name)
    local groups = SC.AddonGroups
    if not active(record) or not groups then return nil, "api_unavailable" end
    if not SC.StableValue.isAddonName(name) then return nil, "group_not_found" end
    local status = groups.status(record.id .. ":" .. name)
    if status then return status end
    return nil, "group_not_found"
end

function Api.place(record, name, id)
    local groups = SC.AddonGroups
    if not active(record) or not groups then return false, "api_unavailable" end
    return groups.place(record.id, name, id)
end

return Api
