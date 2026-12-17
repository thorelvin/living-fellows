-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local Decision, Call = SC.Decision, SC.Call
local fixture = assert(SC_TEST_DECISION_LOOP_FIXTURE)

local stateFields = {
    "current", "currentKey", "intent", "lastHandledAt", "quietHold",
    "workAction", "workAssignedAt", "workFetches", "workCommandSerial",
    "workProgressKey", "workSideKey", "workApproachSide", "workSideBusyAt",
    "guardPatrolTarget", "guardPatrolDue", "guardPatrolIndex",
    "roomCheckAt", "roomCheckReported",
}
local rows, seen = {}, {}
local drives = {}

function drives.follow(c)
    return Decision._doFollowForTests(c.actor, c.player, c.runtime,
        c.commands, c.snapshot, c.boardingWithdrawal)
end

function drives.exit(c)
    return Decision._enforceVehicleExitPolicyForTests(c.actor, c.player, c.commands, c.snapshot)
end

function drives.hold(c)
    return Decision._holdOwnedActivityOrPacingForTests(c.actor, c.player,
        c.snapshot, c.assessment, c.needs, c.commands, c.state, c.current, c.runtime)
end

function drives.tactical(c)
    return Decision._doTacticalForTests(c.actor, c.player, c.runtime, c.commands, c.snapshot, c.state)
end

function drives.work(c)
    return Decision._doWorkForTests(c.actor, c.player, c.commands, c.snapshot, c.state)
end

local function encode(value, identities, visited)
    local kind = type(value)
    if kind == "nil" then return "-" end
    if kind == "string" then return string.format("%q", value) end
    if kind == "boolean" or kind == "number" then return tostring(value) end
    if kind == "function" then return "@callback" end
    assert(kind == "table", "unsupported captured value " .. kind)
    if identities[value] then return "@" .. identities[value] end
    assert(not visited[value], "delegate fixture must name cyclic object identities")
    visited[value] = true
    local fields = {}
    for key, entry in pairs(value) do
        fields[#fields + 1] = encode(key, identities, visited) .. "=" .. encode(entry, identities, visited)
    end
    visited[value] = nil
    table.sort(fields)
    return "{" .. table.concat(fields, ",") .. "}"
end

local function arguments(identities, ...)
    local parts = {}
    for index = 1, select("#", ...) do
        parts[index] = encode(select(index, ...), identities, {})
    end
    return "(" .. table.concat(parts, ",") .. ")"
end

function SC_TEST_DECISION_DELEGATE_CASE(family, scenario, prepare)
    local name = family .. "/" .. scenario
    assert(not seen[name], "duplicate delegate case " .. name)
    seen[name] = true
    local c = fixture()
    local trace, marks = {}, {}
    local identities = { [c.actor] = "companion", [c.player] = "leader" }
    local clock, clockReads = nil, 0
    c.clockStep = 1
    c.identities = identities
    c:spy("GameplayUtil.nowMs", function()
        local current = clock or c.current
        clock = current + c.clockStep
        clockReads = clockReads + 1
        return current
    end)
    c:set("Performance.slowFollowTraceFor", {
        mark = function(_, label) marks[#marks + 1] = label end,
    })
    if prepare then prepare(c) end
    c.traceArgs = function(label, ...)
        trace[#trace + 1] = label .. arguments(identities, ...)
    end
    local result = Call.pack(pcall(assert(drives[family]), c))
    assert(result[1] == true, name .. ": " .. tostring(result[2]) .. " after " .. table.concat(trace, ";"))
    SC_TEST_DECISION_LOOP_CONTRACTS.assertPoolsIdle(c.state)
    local state = {}
    for index, key in ipairs(stateFields) do
        state[index] = key .. "=" .. encode(c.state[key], identities, {})
    end
    rows[#rows + 1] = table.concat({
        name, "returns=" .. arguments(identities, Call.unpack(result, 2, result.n)),
        "calls=" .. table.concat(trace, ";"), "marks=" .. table.concat(marks, ","),
        "clockReads=" .. clockReads, "state=" .. table.concat(state, ","),
    }, " | ")
end

function SC_TEST_DECISION_DELEGATE_FINISH()
    assert(#rows > 0, "decision delegates recorded no cases")
    SC_TEST_DECISION_LOOP_RESTORE()
    assert((SC_TEST_DECISION_LOOP_CONTRACTS.idleChecks or 0) == #rows, "delegate pool checks did not run")
    SC_TEST_REPORT = "DECISION_DELEGATES_PASS rows=" .. #rows
        .. " idle_pool_checks=" .. SC_TEST_DECISION_LOOP_CONTRACTS.idleChecks
    SC_TEST_GOLDEN = table.concat(rows, "\n")
end
