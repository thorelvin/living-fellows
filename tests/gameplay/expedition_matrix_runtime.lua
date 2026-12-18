-- SPDX-License-Identifier: MIT
-- Verify the expedition pulse has its own circuit inside the decision task.
local M = SC_TEST_EXPEDITION_MATRIX

local function checkTuple(called, ...)
    local first, second, third, fourth = ...
    assert(called == true and select("#", ...) == 4
        and first == nil and second == "fixture_value" and third == false and fourth == nil,
        "the guard must retain all results, including interior and trailing nils")
end

local function verifyGuardResults(diagnostics)
    local function results()
        return nil, "fixture_value", false, nil
    end
    assert(select("#", diagnostics.guard("fixture_results", nil, function() end)) == 1,
        "the guard must retain an empty return list")
    checkTuple(diagnostics.guard("fixture_results", nil, results))

    local called, reason = diagnostics.guard("fixture_results", nil, function()
        error("fixture_guard_failure", 0)
    end)
    assert(called == false and reason == "fixture_guard_failure")
    checkTuple(diagnostics.guard("fixture_results", nil, results))
    assert(diagnostics.snapshot()["fixture_results:global"].recoveries == 1)
end

function M.runtimeGuard()
    local SC = LivingFellows
    local scheduler, diagnostics = SC.Scheduler, SC.Diagnostics
    local companion = { id = "sc-expedition-guard", actor = {}, runtime = { downed = true } }
    local records, primary = { companion }, {}
    local clock, attempted, watchBeats, decisionBeats = 1000, 0, 0, 0
    local throws = true
    scheduler.reset(true)
    diagnostics.reset()
    M.withOverrides(function(set)
        set(_G, "getTimestampMs", function() return clock end)
        set(_G, "getPlayer", function() return primary end)
        set(SC, "Performance", nil)
        set(SC, "PickupService", nil)
        set(SC, "TaxiService", nil)
        set(SC, "TraderVisits", nil)
        set(SC, "ZombieAttack", nil)
        set(SC, "ZombieTargeting", nil)
        set(SC, "BaseWatch", {
            current = function() return nil end,
            contextFor = function(_, player) return player end,
            pulse = function() watchBeats = watchBeats + 1 end,
        })
        set(SC.Registry, "snapshot", function() return records end)
        set(SC.Decision, "update", function(actor, player, runtime)
            assert(actor == companion.actor and player == primary and runtime == companion.runtime)
            decisionBeats = decisionBeats + 1
            return true, "fixture_companion_decision"
        end)
        set(SC.Expedition, "pulse", function()
            attempted = attempted + 1
            if throws then error("fixture_expedition_failure", 0) end
            return false, "expedition_idle"
        end)
        assert(scheduler.register("decision", 1, 100, SC.Runtime._decisionTaskForTests,
            { lane = "critical" }))
        local interval = SC.Config.get("decisionCriticalIntervalMs")
        local threshold = SC.Config.get("circuitBreakerErrors")
        scheduler.tick()
        for _ = 1, threshold do
            clock = clock + interval
            scheduler.tick()
        end
        local snapshot = diagnostics.snapshot()
        local failure = snapshot["expedition:global"]
        local openedAt = clock
        assert(failure and failure.disabled and failure.state == "open" and failure.retryAt
            and failure.consecutiveFailures == threshold and snapshot["decision:global"] == nil
            and failure.lastMessage == "subsystem exception" and failure.lastDetail == "fixture_expedition_failure",
            "expedition failures must open only the expedition circuit")
        clock = clock + interval
        scheduler.tick()
        local skipped = scheduler.getStats()
        assert(attempted == threshold and watchBeats == threshold + 1 and decisionBeats == threshold + 1
            and companion.runtime.lastDecisionHandled and skipped.exceptions == 0 and skipped.circuitSkips == 0,
            "Base Watch and companion decisions must continue during expedition failures and cooldown")
        M.emit("runtime_guard", "expedition_error_opens_decision_circuit",
            attempted, watchBeats, decisionBeats, skipped.exceptions, skipped.circuitSkips,
            failure.state, failure.retryAt - openedAt)

        throws = false
        clock = failure.retryAt
        scheduler.tick()
        snapshot = diagnostics.snapshot()
        local recovered = snapshot["expedition:global"]
        assert(attempted == threshold + 1 and watchBeats == threshold + 2 and decisionBeats == threshold + 2
            and recovered.state == "closed" and recovered.recoveries == 1
            and recovered.consecutiveFailures == 0 and snapshot["decision:global"] == nil,
            "a normal expedition return must close its own circuit without disturbing companion decisions")
        M.emit("runtime_guard", "decision_runs_after_reset_interval",
            attempted, watchBeats, decisionBeats, recovered.state, recovered.recoveries)

        verifyGuardResults(diagnostics)
    end)
    scheduler.reset(true)
    diagnostics.reset()
end
