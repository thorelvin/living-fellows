-- SPDX-License-Identifier: MIT
-- Runtime API 1.4 notebook facade and its world-save binding.
local SC = LivingFellows
local Host = SC.ApiHost
local Api = {}
SC.ApiQuests = Api

local function active(record)
    return Host.isPublic14(record) and Host.isActive(record) and not Host.disabledReason(record, "quests")
end

local function ownerStatus(owner)
    for _, record in ipairs(Host.ordered()) do
        if record.id == owner then
            return true, active(record) and Host.addonName(record) or nil
        end
    end
    return Host.refusedAddons[owner] ~= nil
end

function Api.bindHost()
    -- Root + 300 rows at up to 54 values each (including all Text boxes).
    -- The deepest table is a step's Text box, at depth five.
    SC.Quests.bindHost(Host.save.field("quests", {
        depth = 5, entries = 1 + 300 * 54, stringBytes = 400,
        arrayLength = 300, rowEntries = 54,
    }), ownerStatus)
end

function Api.call(record, method, refused, ...)
    local quests = SC.Quests
    if not active(record) or not quests or not quests.available() then return refused, "api_unavailable" end
    local result, reason, path, rule = quests[method](record.id, ...)
    if path then return Host.fieldFailure(record.id, refused, reason, path, rule) end
    return result, reason
end

Host.onDisable("quests", function() SC.Quests.ownerChanged() end)

return Api
