-- SPDX-License-Identifier: MIT

local Host = LivingFellows.ApiHost
local defineAddon
local pointLimits = { depth = 0, entries = 4, stringBytes = 1 }

function Host.bindDowntime(downtime)
    defineAddon = downtime and downtime.defineAddon
end

local function candidate(record, entry, companionId)
    if not Host.isActive(record) or Host.disabledReason(record, "downtime") or not Host.views
        or type(companionId) ~= "string" or #companionId < 4 or #companionId > 96
        or string.sub(companionId, 1, 3) ~= "sc-" then return false end
    local camp = Host.views.camp()
    if not camp then return false end
    local okay, choice = Host.guard(record, "downtime", entry.kind, entry.candidate, companionId, camp)
    if not okay then return false end
    if entry.place ~= "point" then return choice == true end
    local point = Host.copyData(choice, pointLimits)
    if type(point) ~= "table" or type(point.x) ~= "number" or type(point.y) ~= "number"
        or type(point.z) ~= "number" then return false end
    return point
end

local function bindTemplate(record, entry)
    local finish
    if entry.finish then
        finish = function(companionId, outcome)
            if Host.events then
                return Host.events.defer(record, "downtime", entry.kind, entry.finish, companionId, outcome)
            end
        end
    end
    return defineAddon({
        kind = entry.kind, label = entry.label, family = entry.family, place = entry.place, pose = entry.pose,
        durationMs = entry.durationMs, cooldownMs = entry.cooldownMs, priority = entry.priority,
        candidate = function(companionId) return candidate(record, entry, companionId) end,
        finish = finish,
    })
end

Host.bindAtSeal("downtime", function(record, summary)
    local definitions = record.downtimeDefinitions
    if not definitions then return true end
    if type(defineAddon) ~= "function" then return false end
    for _, entry in ipairs(definitions) do
        local accepted, reason, path = bindTemplate(record, entry)
        Host.reportDefinition(record, entry, accepted == true, accepted ~= true and
            (reason or "bind_failed") or nil, path)
        if accepted ~= true then return false end
    end
    summary.activities = #definitions
    return true
end)
