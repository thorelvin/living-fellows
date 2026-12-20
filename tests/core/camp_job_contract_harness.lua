-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local jobs = SC.CampJobs
local function count(rows)
    local total = 0
    for _ in pairs(rows) do total = total + 1 end
    return total
end

assert(count(jobs.contract) == 69 and count(jobs.types) == 29 and jobs.updateContract.method.type == "method",
    "the catalog must expose the full definition and worker update contracts")
for field, shape in pairs(jobs.contract) do
    assert(type(shape.type) == "string" and type(shape.meaning) == "string" and shape.meaning ~= "", field)
end
assert(jobs.definition("haul") == jobs.definition("sort")
    and jobs.definition("maintain") == jobs.definition("repair"), "old save aliases must still resolve")
assert(jobs.upkeepKinds[1] == "inflate_tires" and jobs.upkeepKinds[2] == "wash_vehicle",
    "upkeep menu ranks changed during registration")

do
    local originalPrint = print
    local logCount = 0
    print = function(line)
        if string.find(line, "[LivingFellows][camp-jobs]", 1, true) then logCount = logCount + 1 end
    end
    local function refused(definition, expected)
        local previousLogs = logCount
        local ok, reason = jobs.define("test.invalid", definition)
        assert(ok == false and reason == expected, tostring(reason) .. " expected " .. expected)
        assert(logCount == previousLogs + 1, "a rejected definition must produce a single diagnostic")
        assert(not jobs.types["test.invalid"] and jobs.upkeepKinds[3] == nil
            and not jobs.definition("test.invalid").affinity and #jobs.zoneRules("fixture") == 0,
            "validation must publish no part of a bad definition")
    end
    refused({ typo = true, upkeepOrder = 3 }, "unknown_field:definition.typo")
    refused(false, "invalid_type:definition")
    refused({ owner = 12 }, "invalid_type:definition.owner")
    refused({ owner = "wrong owner" }, "invalid_value:definition.owner")
    refused({ actorCancel = "missing" }, "invalid_value:definition.actorCancel")
    refused({ update = "missing" }, "invalid_type:definition.update")
    refused({ update = { arg = "runtime" } }, "missing_field:definition.update.method")
    refused({ update = { method = "works", arg = "unused" } }, "invalid_value:definition.update.arg")
    refused({ watchDuty = 1 }, "invalid_type:definition.watchDuty")
    refused({ defaultRetryMs = math.huge }, "invalid_value:definition.defaultRetryMs")
    refused({ upkeepOrder = 1.5 }, "invalid_value:definition.upkeepOrder")
    refused({ affinity = true }, "invalid_type:definition.affinity")
    refused({ affinity = { farmer = "heavy" } }, "invalid_type:definition.affinity.farmer")
    refused({ affinity = { [7] = 3 } }, "invalid_key:definition.affinity")
    refused({ cancelMethod = 1 }, "invalid_type:definition.cancelMethod")
    refused({ leaveDutyCheck = { role = "porter" } }, "missing_field:definition.leaveDutyCheck.method")
    refused({ leaveDutyCheck = { role = "chef", method = "cancelJob" } }, "duplicate_leave_duty_role")
    refused({ longRetryReasons = { {} } }, "missing_field:definition.longRetryReasons.1.exact")
    refused({ longRetryReasons = { [2] = { exact = "blocked" } } }, "invalid_key:definition.longRetryReasons")
    refused({ affinity = setmetatable({}, {}) }, "invalid_type:definition.affinity")
    refused({ upkeepOrder = 1 }, "duplicate_upkeep_order")
    refused({ aliasOf = "test.unavailable" }, "invalid_alias")
    refused({ aliasOf = "haul" }, "invalid_alias")
    refused({ aliasOf = "sort", watchDuty = true }, "alias_has_policy")
    refused({ cancel = { method = "works", arg = "unused" } }, "invalid_value:definition.cancel.arg")
    refused({ retire = { arg = "jobWorker" } }, "missing_field:definition.retire.method")
    refused({ restore = { target = 1 } }, "invalid_type:definition.restore.target")
    refused({ validate = { afterLimit = true } }, "missing_field:definition.validate.method")
    refused({ validate = { method = "check", afterLimit = "later" } }, "invalid_type:definition.validate.afterLimit")
    refused({ targetLimit = 0 }, "invalid_value:definition.targetLimit")
    refused({ zoneRule = { rank = 1 } }, "missing_field:definition.zoneRule.zones")
    refused({ zoneRule = { rank = 1, zones = { fixture = true }, inUse = "check" } }, "invalid_value:definition.zoneRule")
    refused({ zoneRule = { rank = 1, zones = { fixture = true }, removeTargetsFrom = "other" } },
        "invalid_value:definition.zoneRule")
    assert(logCount == 33)
    print = originalPrint
end

local method = function(...) return select("#", ...) end
local spec = {
    owner = "ContractFixture",
    abandonMethod = "prepareAbandon",
    affinity = { farmer = 5 },
    watchDuty = false,
    longRetryReasons = { { contains = "receipt", blocksAutoRetry = false } },
    leaveDutyCheck = { role = "porter", method = "check" },
    settleAbandon = { busy = method },
    cancel = { method = method, arg = "jobWorker" },
    zoneRule = { rank = 9, zones = { fixture = true, ignored = false }, inUse = method, inUseReason = "busy" },
    upkeepOrder = 3,
    update = { method = method, arg = "runtime" },
}
assert(jobs.define("test.fixture:porter", spec))
local row = jobs.definition("test.fixture:porter")
assert(jobs.types["test.fixture:porter"] and jobs.upkeepKinds[3] == "test.fixture:porter"
    and row ~= spec and row.affinity ~= spec.affinity and row.watchDuty == false
    and row.longRetryReasons[1].blocksAutoRetry == false and row.settleAbandon.busy == method
    and row.update ~= spec.update and row.update.method == method,
    "one atomic registration must publish the detached definition and all secondary indexes")
local job = { type = "test.fixture:porter" }
assert(jobs.runSettlement(jobs.cancelHook(job), job) == 2,
    "direct settlement hooks receive the original argument count, including an absent worker")
local indexed = jobs.zoneRules("fixture")
assert(#indexed == 1 and indexed[1].kind == "test.fixture:porter"
    and indexed[1].policy == row.zoneRule and row.zoneRule ~= spec.zoneRule
    and #jobs.zoneRules("ignored") == 0, "zone rules must index only enabled zones from the detached definition")
spec.zoneRule.zones.fixture = false
assert(indexed[1].policy.zones.fixture == true, "input changes must not reach the indexed zone rules")
spec.affinity.farmer = 99
spec.longRetryReasons[1].contains = "mutated"
spec.leaveDutyCheck.role = "medic"
assert(row.affinity.farmer == 5 and row.longRetryReasons[1].contains == "receipt",
    "late caller mutation must not change a registered policy")

local prepared
SC.ContractFixture = {
    check = function(id) return false, id end,
    prepareAbandon = function(reason) prepared = reason return true end,
}
assert(jobs.prepareAbandon() and prepared == "camp_abandoned",
    "a newly declared camp-wide job hook must enter the abandonment index")
local allowed, actor = jobs.canLeaveDuty("sc-porter", "porter")
assert(allowed == false and actor == "sc-porter", "the role index uses the detached declaration")
assert(jobs.resolveMethod("ContractFixture", "check") == SC.ContractFixture.check)
SC.ContractFixture = { check = true }
local rawMethod, owner = jobs.resolveMethod("ContractFixture", "check", true)
assert(rawMethod == true and owner == SC.ContractFixture
    and jobs.resolveMethod("ContractFixture", "check") == nil, "only raw lookup admits a non-callable method")
SC.ContractFixture = {}
assert(jobs.resolveMethod("ContractFixture", "check") == nil, "lookups must observe missing methods")
SC.ContractFixture = { check = method }
assert(jobs.resolveMethod("ContractFixture", "check") == method
    and jobs.resolveMethod("MissingOwner", "check") == nil
    and jobs.resolveMethod(nil, method)(nil, nil) == 2,
    "late owner replacement, missing owners and direct callbacks must keep caller arguments")
local ok, reason = jobs.define("test.fixture:porter", { watchDuty = true })
assert(ok == false and reason == "duplicate_kind" and jobs.definition("test.fixture:porter") == row)
-- A follower planner must rank after the planner it names, whichever registers first.
local function planner(name, rank, after)
    return { name = name, role = "fixture", rank = rank, owner = "FixtureWork", method = "plan", after = after }
end
assert(jobs.registerRolePlanner(planner("testLead", 110)))
local plannerOk, plannerReason = jobs.registerRolePlanner(planner("testEarly", 105, "testLead"))
assert(plannerOk == false and plannerReason == "planner_must_rank_after_its_target",
    "a follower ranked before its registered target must be refused")
assert(jobs.registerRolePlanner(planner("testFollow", 130, "testLead")))
assert(jobs.registerRolePlanner(planner("testBetween", 120)), "a planner may rank between a pair")
assert(jobs.registerRolePlanner(planner("testTail", 150, "testHead")))
plannerOk, plannerReason = jobs.registerRolePlanner(planner("testHead", 155))
assert(plannerOk == false and plannerReason == "planner_must_rank_after_its_target",
    "a target ranked after its already registered follower must be refused")
assert(jobs.registerRolePlanner(planner("testHead", 140)))
local plannerNames = {}
for _, row in ipairs(jobs.rolePlanners()) do plannerNames[#plannerNames + 1] = row.name end
assert(table.concat(plannerNames, ",") == "testLead,testBetween,testFollow,testHead,testTail",
    "planners run in rank order: " .. table.concat(plannerNames, ","))

assert(not jobs.isSealed())
jobs.seal()
jobs.seal()
assert(jobs.isSealed())
ok, reason = jobs.define("test.late", {})
assert(ok == false and reason == "sealed" and not jobs.types["test.late"],
    "the irreversible seal must refuse new types atomically")

SC_TEST_REPORT = "CAMP_JOB_CONTRACT_PASS kinds=29 fields=69 bad_definitions=33 planners=5"
