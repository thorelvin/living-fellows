-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local decision = SC.Decision
local probes = assert(SC_TEST_CAPTURED_LOCALS.SCDecision)
local kinds = probes.DECISION_KINDS

local function refuse(kind, definition, expected)
    local accepted, reason = decision.define(kind, definition)
    assert(accepted == false and reason == expected, tostring(kind) .. " returned " .. tostring(reason))
end

local stockCount = 0
for _, entry in pairs(kinds) do
    assert(type(entry.run) == "function", "stock kind without a delegate")
    stockCount = stockCount + 1
end
assert(stockCount == 35, "incomplete stock decision registry")

local calls = {}
local kind = "example.lab:hold_door"
local actor, player, runtime, commands, snapshot, state, assessment = {}, {}, {}, {}, {}, {}, {}
local candidate = { kind = kind }
local function run(actual, subject, leader, r, command, senses, s, patient)
    assert(actual == candidate and subject == actor and leader == player)
    assert(r == runtime and command == commands and senses == snapshot and s == state and patient == assessment)
    calls[#calls + 1] = "run"
    return true, "door_held"
end
local function leave(selected, recheck, subject, decisionState)
    assert(selected.kind == "follow" and recheck == false and subject == actor and decisionState == state)
    calls[#calls + 1] = "leave"
    return false, "door_action_pending"
end

local definition = {
    tier = "ROUTINE", run = run, keepsDrag = true,
    interval = { default = 411, emergency = { default = 51 } },
    leave = { slot = "afterWork", run = leave },
}
refuse("unregistered_bare_name", definition, "decision_kind_invalid")
refuse("example.lab:bad interval", definition, "decision_kind_invalid")
refuse("example.lab:bad_tier", { tier = "routine", run = run }, "decision_definition_invalid")
refuse("example.lab:no_run", { tier = "ROUTINE" }, "decision_definition_invalid")
refuse("example.lab:bad_drag", { tier = "ROUTINE", run = run, keepsDrag = "true" }, "decision_definition_invalid")
refuse("example.lab:bad_interval", { tier = "ROUTINE", run = run, interval = { default = math.huge } },
    "decision_interval_invalid")
refuse("example.lab:bad_interval_key", { tier = "ROUTINE", run = run, interval = { default = 1, configKey = {} } },
    "decision_interval_invalid")
local recursive = { default = 10 }
recursive.emergency = recursive
refuse(kind, { tier = "ROUTINE", run = run, interval = recursive }, "decision_interval_invalid")
refuse(kind, { tier = "ROUTINE", run = run, leave = { slot = "afterDanger", run = leave } }, "decision_leave_invalid")
assert(kinds[kind] == nil, "invalid definition leaked into the decision index")

assert(decision.define(kind, definition) == true, "extension could not register before seal")
refuse(kind, definition, "decision_kind_duplicate")
refuse("follow", definition, "decision_kind_duplicate")
definition.tier, definition.keepsDrag = "SURVIVAL", false
definition.run = function() error("definition leaked to the registry") end
definition.interval.default, definition.interval.emergency.default = 0, 0
definition.leave.slot, definition.leave.run = "early", definition.run

assert(decision.seal() == true)
assert(decision.seal() == true, "second world init could not seal the same definitions")
refuse("example.lab:late", { tier = "ROUTINE", run = run }, "decision_registry_sealed")
assert(kinds["example.lab:late"] == nil, "late definition leaked into the decision index")
assert(probes.safetyTierFor(kind, false) == decision.SafetyTier.ROUTINE)
assert(probes.candidateInterval(candidate) == 411)
assert(probes.candidateInterval({ kind = kind, emergency = true }) == 51)

SC.Production = { releaseDrag = function() error("keepsDrag changed") end }
local handled, reason = probes.delegate(candidate, actor, player, runtime, commands, snapshot, state, assessment)
assert(handled == true and reason == "door_held")
local selected = { kind = "follow" }
assert(probes.leaveDecisionAt("early", kind, selected, false, actor, state) == true)
local released, releaseReason = probes.leaveDecisionAt("afterWork", kind, selected, false, actor, state)
assert(released == false and releaseReason == "door_action_pending")
assert(table.concat(calls, ",") == "run,leave", "wrong registered callback sequence")

decision.reset()
assert(kinds[kind] and kinds.follow, "actor-state reset erased the sealed definitions")
refuse("example.lab:after_reset", { tier = "ROUTINE", run = run }, "decision_registry_sealed")
SC_TEST_REPORT = "DECISION_REGISTRY_PASS stock=35 registered_control=1 detached_intervals=true sealed=true"
