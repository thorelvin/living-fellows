-- SPDX-License-Identifier: MIT
-- Throw after one of this add-on's orders has already reached the live registry.
local fixture = LFDefinitionStatusFixture
fixture.guideIssues, fixture.logs = {}, {}
local originalPrint = print
print = function(line)
    fixture.logs[#fixture.logs + 1] = line
    originalPrint(line)
end
assert(LFDefinitionTimingExamples.checkDefinitions(fixture.edge, function(row)
    fixture.guideIssues[#fixture.guideIssues + 1] = row
end))
-- The live run (-DefinitionProbe) uses the game's own translations, without faults.
local mods = type(getActivatedMods) == "function" and getActivatedMods() or nil
if mods and (mods:contains("SCRealSandboxHarness") or mods:contains("\\SCRealSandboxHarness")) then return end
SC_ADDON_HARNESS_ACTIVE = true
-- This offline boot has no native item factory. Supply only the detached
-- blank paper needed at binding. The live probe uses the game factory.
if type(instanceItem) ~= "function" then
    function instanceItem(kind)
        if kind ~= "Base.Note" then return nil end
        return {
            getFullType = function() return kind end,
            getCategory = function() return "Literature" end,
            canBeWrite = function() return false end,
            getContainer = function() return nil end,
        }
    end
end
SCBridge = SCBridge or {}
SCBridge.addonEnglishText = function() return nil end
local SC = LivingFellows
local defineJob, defineActivity = SC.CampJobs.defineAddon, SC.Downtime.defineAddon
SC.CampJobs.defineAddon = function(kind, ...)
    if kind == "fixture.g-definition-atomic:bad" then return false, "duplicate_kind" end
    return defineJob(kind, ...)
end
SC.Downtime.defineAddon = function(spec)
    if spec.kind == "fixture.g-definition-atomic:bad" then return false, "downtime_kind_duplicate" end
    return defineActivity(spec)
end

local sort = table.sort
table.sort = function(list, compare)
    for _, item in ipairs(list) do
        if type(item) == "table" and item.id == "fixture.aa-definition-work-fault:two" then
            table.sort = sort
            error("fixture work binder fault")
        end
    end
    return sort(list, compare)
end
