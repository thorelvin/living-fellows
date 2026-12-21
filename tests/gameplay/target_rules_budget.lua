-- SPDX-License-Identifier: MIT
-- 200 distinct native contacts, four repeated observer passes in each world frame.
local SC = LivingFellows
local f, rules, facts = SC.TestFixture, SC.TargetRules, SC.ZombieFacts
local frame, presenceReads, dataReads, keyReads, grappleReads = 0, 0, 0, 0, 0
local mode, population, batches, frames = "absent", {}, 4, 24
SC.Runtime = { frameSerial = function() return frame end }
-- Stock compatibility adapters can read ownership while their mod load is unknown
-- in a synthetic world. The target rule budget covers its own reads.
SC.GameplayUtil.isExternalHuman = function(actor)
    return actor.externalHuman == true
end

local modData = setmetatable({}, { __index = function(_, key)
    keyReads = keyReads + 1
    return mode == "last" and key == "marker_8" or nil
end })
for index = 1, 200 do
    local zombie = f.zombie(index % 20, math.floor(index / 20), {})
    function zombie:hasModData()
        presenceReads = presenceReads + 1
        return mode ~= "absent"
    end
    function zombie:getModData() dataReads = dataReads + 1; return modData end
    function zombie:getGrapplingTarget() grappleReads = grappleReads + 1; return nil end
    population[index] = zombie
end

local function workload()
    local marked = 0
    for _ = 1, frames do
        frame = frame + 1
        for _ = 1, batches do
            for _, zombie in ipairs(population) do
                if facts.get(zombie).targetRule == "priority" then marked = marked + 1 end
            end
        end
    end
    return marked
end

local timings = {}
local function collect(name, entries, keyCount, expectedMarks)
    presenceReads, dataReads, keyReads, grappleReads = 0, 0, 0, 0
    local stamp = SC_TEST_NANO_TIME and SC_TEST_NANO_TIME() or 0
    assert(workload() == expectedMarks, name .. " matched count changed")
    local milliseconds = SC_TEST_NANO_TIME and (SC_TEST_NANO_TIME() - stamp) / 1000000 or 0
    assert(presenceReads == entries and dataReads == (keyCount > 0 and entries or 0),
        name .. " must inspect the native table at most once per zombie per frame")
    assert(keyReads == keyCount and grappleReads == 0, name .. " exceeded its rule or grapple lookup budget")
    if SC_TEST_NANO_TIME then
        timings[#timings + 1] = string.format("C3_BUDGET_TIMING case=%s ms=%.3f frames=%d",
            name, milliseconds, frames)
    end
end

workload()
collect("no_addon", 0, 0, 0)
for index = 1, 8 do
    local owner = "c3.bench" .. math.ceil(index / 2)
    assert(rules.define({ owner = owner, name = "r" .. index, modDataKey = "marker_" .. index,
        rule = index == 8 and "priority" or "ignore" }))
end
assert(not rules.define({ owner = "c3.extra", name = "ninth", modDataKey = "ninth", rule = "ignore" }),
    "the ninth active target rule must be refused")
collect("no_mod_data", frames * 200, 0, 0)
mode = "unmatched"
collect("unmatched", frames * 200, frames * 1600, 0)
mode = "last"
collect("eighth_key", frames * 200, frames * 1600, frames * 200 * batches)
SC_TEST_GOLDEN = "target-rule-budget -> 200 distinct zombies, 8 keys, 4 reads per frame; exact bounds held"
SC_TEST_REPORT = table.concat(timings, "\n")
