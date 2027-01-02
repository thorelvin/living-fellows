-- SPDX-License-Identifier: MIT
-- lf.groups.get: the state of one of the add-on's own groups, read
-- by its local name (SCAddonGroups.status). LF's own households and camps
-- and other add-ons' groups are never readable.
local SC = LivingFellows
local Host = SC.ApiHost
local Api = {}
SC.ApiGroups = Api

local function active(record)
    return Host.isActive(record) and not Host.disabledReason(record, "groups")
end

function Api.get(record, name)
    local groups = SC.AddonGroups
    if not active(record) or not groups then return nil, "api_unavailable" end
    if not SC.StableValue.isAddonName(name) then return nil, "group_not_found" end
    local status = groups.status(record.id .. ":" .. name)
    if status then return status end
    return nil, "group_not_found"
end

-- A draft is checked without registering it. Malformed definitions keep
-- their ordinary field paths, even when there is no world to look in yet.
function Api.checkSite(record, definition, place)
    local draft, reason, path = Host.copyGroupDraft(record, definition)
    if not draft then return nil, reason, path end
    if place == nil and not draft.placed then return nil, "group_definition_invalid", "where.at" end
    local groups = SC.AddonGroups
    if not active(record) or not groups or not Host.save or Host.save.readyFacts()[record.id] == nil then
        return nil, "api_unavailable"
    end
    return groups.checkSite(draft, place)
end

function Api.invite(record, name, hours)
    local groups = SC.AddonGroups
    if not active(record) or not groups then return false, "api_unavailable" end
    return groups.invite(record.id, name, hours)
end

function Api.setStanding(record, name, standing, options)
    local groups = SC.AddonGroups
    if not active(record) or not groups then return false, "api_unavailable" end
    return groups.setStanding(record.id, name, standing, options)
end

function Api.place(record, name, id)
    local groups = SC.AddonGroups
    if not active(record) or not groups then return false, "api_unavailable" end
    return groups.place(record.id, name, id)
end

return Api
