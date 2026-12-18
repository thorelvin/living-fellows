-- SPDX-License-Identifier: MIT
-- Pin the stock scheduler boundary used by the expedition pulse.
local M = SC_TEST_EXPEDITION_MATRIX

function M.runtimeGuard()
    local SC = LivingFellows
    local scheduler, diagnostics = SC.Scheduler, SC.Diagnostics
    local clock, attempted, continued = 1000, 0, 0
    local throws = true
    scheduler.reset(true)
    diagnostics.reset()
    M.withOverrides(function(set)
        set(_G, "getTimestampMs", function() return clock end)
        set(SC, "Performance", nil)
        set(SC, "BaseWatch", { pulse = function() continued = continued + 1 end })
        set(SC.Registry, "records", function() return {} end)
        set(SC.Registry, "snapshot", function() return {} end)
        set(SC.Registry, "version", function() return 0 end)
        set(SC.Expedition, "pulse", function()
            attempted = attempted + 1
            if throws then error("fixture_expedition_failure", 0) end
        end)
        assert(scheduler.register("decision", 1, 100, SC.Runtime._decisionTaskForTests,
            { lane = "critical" }))
        scheduler.tick()
        for _ = 1, SC.Config.get("circuitBreakerErrors") do
            clock = clock + 1
            scheduler.tick()
        end
        local failure = diagnostics.snapshot()["decision:global"]
        local openedAt = clock
        clock = clock + 1
        scheduler.tick()
        local skipped = scheduler.getStats()
        assert(failure and failure.retryAt)
        M.emit("runtime_guard", "expedition_error_opens_decision_circuit",
            attempted, continued, skipped.exceptions, skipped.circuitSkips,
            failure.state, failure.retryAt - openedAt)
        throws = false
        clock = failure.retryAt
        scheduler.tick()
        local recovered = diagnostics.snapshot()["decision:global"]
        M.emit("runtime_guard", "decision_runs_after_reset_interval",
            attempted, continued, recovered.state, recovered.recoveries)
    end)
    scheduler.reset(true)
    diagnostics.reset()
end
