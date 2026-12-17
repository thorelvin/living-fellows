-- SPDX-License-Identifier: MIT

local checks = 0
local function check(value, message)
    checks = checks + 1
    assert(value, "performance check " .. tostring(checks) .. " failed: " .. tostring(message))
end

local SC = LivingFellows
check(type(SC.Performance) == "table", "performance service is loaded")

local clock = 0
SC.Performance._setClock(function() return clock end)
SC.Scheduler._setClock(function() return clock end)

do
    SC.Scheduler.reset(true)
    local order = {}
    SC.Scheduler.register("background-test", 1, 1,
        function() order[#order + 1] = "background" end, { lane = "background" })
    SC.Scheduler.register("critical-test", 1, 100,
        function() order[#order + 1] = "critical" end, { lane = "critical" })
    SC.Scheduler.tick()
    clock = clock + 1
    SC.Scheduler.tick()
    check(order[1] == "critical" and order[2] == "background",
        "scheduler always runs combat/survival lanes before background work")
    check(SC.Scheduler.register("bad-lane", 1, 1, function() end,
            { lane = "urgent-ish" }) == false,
        "scheduler rejects undocumented lane names")

    local firstCallback = function() end
    SC.Scheduler.register("replace-test", 10, 10, firstCallback, { lane = "normal" })
    clock = clock + 10
    SC.Scheduler.tick()
    local dueBefore
    for _, task in ipairs(SC.Scheduler.getStats().tasks) do
        if task.name == "replace-test" then dueBefore = task.nextDue end
    end
    SC.Scheduler.register("replace-test", 100, 10, function() end, { lane = "normal" })
    local dueAfter
    for _, task in ipairs(SC.Scheduler.getStats().tasks) do
        if task.name == "replace-test" then dueAfter = task.nextDue end
    end
    check(dueBefore ~= nil and dueAfter == nil,
        "re-registering changed scheduling parameters resets stale nextDue")
end

do
    -- A heavy critical callback cannot keep the visible panel from receiving
    -- a bounded slice. Ordinary background work retains its original order.
    SC.Scheduler.reset(true)
    local decisionRuns, uiRuns = 0, 0
    SC.Scheduler.register("heavy-decision", 1, 100, function()
        decisionRuns = decisionRuns + 1
        clock = clock + 5
    end, { lane = "critical" })
    SC.Scheduler.register("visible-ui", 50, 20, function()
        uiRuns = uiRuns + 1
    end, { lane = "background", fixedInterval = true, maxDelayMs = 150 })
    for _ = 1, 20 do
        SC.Scheduler.tick()
        clock = clock + 16
    end
    check(decisionRuns > 0 and uiRuns > 0,
        "an overdue UI slice runs despite a repeatedly over-budget decision")
end

do
    SC.Scheduler.reset(true)
    local uiRuns, criticalRuns = 0, 0
    SC.Scheduler.register("ui-refresh", 50, 20, function() uiRuns = uiRuns + 1 end,
        { lane = "background", fixedInterval = true, maxDelayMs = 1, enabled = false })
    SC.Scheduler.register("panel-guard-test", 1, 100, function()
        criticalRuns = criticalRuns + 1
    end)
    for _ = 1, 60 do
        clock = clock + 1000
        SC.Scheduler.tick()
    end
    check(uiRuns == 0 and criticalRuns == 59, "a hidden panel never enters runnable scheduling")
    SC.Scheduler.setEnabled("ui-refresh", true)
    SC.Scheduler.tick()
    check(uiRuns == 1, "reopening schedules one immediate slice without replaying missed slices")
    SC.Scheduler.tick()
    check(uiRuns == 1, "a visible panel keeps its fifty millisecond cadence")
    clock = clock + 50
    SC.Scheduler.tick()
    check(uiRuns == 2, "the next visible slice runs on its original cadence")
    SC.Scheduler.setEnabled("ui-refresh", false)
    clock = clock + 50
    SC.Scheduler.tick()
    check(uiRuns == 2, "suspending again discards the previous deadline")
end

do
    SC.Scheduler.reset(true)
    local saves = 0
    SC.Scheduler.register("critical-traffic", 1, 100, function() clock = clock + 5 end)
    SC.Scheduler.register("persistence", 50, 9, function() saves = saves + 1 end,
        { lane = "background", fixedInterval = true })
    SC.Scheduler.tick()
    clock = clock + 100
    SC.Scheduler.tick()
    check(saves == 0, "ordinary autosave retains its background cadence during heavy work")
    check(SC.Scheduler.setMaxDelay("persistence", 24), "return temporarily sets a deadline")
    clock = clock + 30
    SC.Scheduler.tick()
    check(saves == 1, "an overdue camp checkpoint receives a bounded turn under load")
    check(SC.Scheduler.setMaxDelay("persistence", 1), "late recapture can use the next turn")
    clock = clock + 51
    SC.Scheduler.tick()
    check(saves == 2, "late recapture runs on the next due frame under heavy work")
    check(SC.Scheduler.setMaxDelay("persistence", nil), "return settlement restores ordinary scheduling")
    clock = clock + 150
    SC.Scheduler.tick()
    check(saves == 2, "the cleared deadline stops boosting later autosaves")
end

do
    local function replay(staggered)
        SC.Scheduler.reset(true)
        local origin, runs = clock, {}
        for _, row in ipairs({
            { name = "nearby-inventory", interval = 250, delay = 220 },
            { name = "computer-services", interval = 1000, delay = 890 },
            { name = "base-maintenance", interval = 2000, delay = 1810 },
        }) do
            local name = row.name
            local samples = {}
            runs[name] = samples
            SC.Scheduler.register(name, row.interval, 20, function()
                samples[#samples + 1] = clock - origin
            end, { initialDelayMs = staggered and row.delay or nil })
        end
        for frame = 0, 240 do
            clock = origin + math.floor(frame * 1000 / 60)
            SC.Scheduler.tick()
        end
        return runs
    end
    local aligned = replay(false)
    check(aligned["nearby-inventory"][8] == aligned["computer-services"][2]
            and aligned["computer-services"][2] == aligned["base-maintenance"][1],
        "without a first phase the three periodic requests align")
    local staggered = replay(true)
    for name, samples in pairs(staggered) do
        for other, otherSamples in pairs(staggered) do
            if name ~= other then
                for _, time in ipairs(samples) do
                    for _, otherTime in ipairs(otherSamples) do
                        check(math.abs(time - otherTime) >= 30,
                            "startup phases separate periodic checks by at least 30 ms at 60 FPS")
                    end
                end
            end
        end
    end
    check(staggered["nearby-inventory"][2] - staggered["nearby-inventory"][1] == 250
            and staggered["computer-services"][2] - staggered["computer-services"][1] == 1000
            and staggered["base-maintenance"][2] - staggered["base-maintenance"][1] == 2000,
        "startup phases leave all later intervals unchanged")
end

do
    SC.Scheduler.reset(true)
    SC.Diagnostics.reset()
    SC.Diagnostics.disable("skip-task", nil, "fixture circuit")
    SC.Scheduler.register("skip-task", 1, 80, function() error("must not run") end,
        { lane = "critical" })
    SC.Scheduler.register("reported-task", 1, 70,
        function() return false, "reported failure" end,
        { lane = "critical", reportFailure = true })
    SC.Scheduler.register("exception-task", 1, 60,
        function() error("fixture exception") end, { lane = "critical" })
    SC.Scheduler.tick()
    clock = clock + 1
    SC.Scheduler.tick()
    local schedulerStats = SC.Scheduler.getStats()
    check(schedulerStats.circuitSkips == 1 and schedulerStats.exceptions == 1
            and schedulerStats.reportedFailures == 1,
        "scheduler separates circuit skips, exceptions, and reported failures")

    SC.Diagnostics.reset()
    SC_TEST_CLOCK = 1000
    for _ = 1, 3 do
        SC.Diagnostics.guard("snapshot-test", nil, function() error("fixture") end)
    end
    SC_TEST_CLOCK = 40000
    local afterExpiry = SC.Diagnostics.snapshot()["snapshot-test:global"]
    SC_TEST_CLOCK = 2000
    local beforeExpiry = SC.Diagnostics.snapshot()["snapshot-test:global"]
    check(afterExpiry.state == "half_open" and beforeExpiry.state == "open",
        "diagnostic snapshot derives half-open state without mutating the circuit")
    SC.Diagnostics.reset()
    SC_TEST_CLOCK = 1000
end

for _, companionCount in ipairs({ 1, 4, 8, 16 }) do
    SC.Performance.reset()
    local progress = {}
    for index = 1, companionCount do progress[index] = 0 end

    -- Production decisions rotate through actors. This simulation proves that
    -- the shared quota remains bounded while every actor receives work.
    for frame = 1, companionCount * 4 do
        SC.Performance.beginFrame(2, clock)
        local actorIndex = ((frame - 1) % companionCount) + 1
        local granted = SC.Performance.claimUnits("perception", 240, false)
        progress[actorIndex] = progress[actorIndex] + granted
        SC.Performance.record("scale.perception", "actor-" .. tostring(actorIndex),
            1, granted, false)
        clock = clock + 1
        SC.Performance.endFrame(1, false)
    end
    for index = 1, companionCount do
        check(progress[index] > 0,
            tostring(companionCount) .. " companion rotation must not starve actor " .. tostring(index))
    end

    SC.Performance.beginFrame(2, clock)
    local shared = 0
    for _ = 1, companionCount do
        shared = shared + SC.Performance.claimUnits("navigation", 220, false)
    end
    check(shared <= SC.Config.get("performanceNavigationNodesPerFrame"),
        tostring(companionCount) .. " companions share one navigation quota")
    clock = clock + 1
    SC.Performance.endFrame(1, false)

    local snapshot = SC.Performance.snapshot()
    check(snapshot.frames == companionCount * 4 + 1 and snapshot.p95FrameMs <= 2,
        tostring(companionCount) .. " companion nominal profile stays inside budget")
end

do
    SC.Performance.reset()
    for elapsed = 1, 200 do
        SC.Performance.beginFrame(2, clock)
        SC.Performance.record("ring-window", nil, elapsed)
        clock = clock + 1
        SC.Performance.endFrame(elapsed, false)
    end
    local snapshot = SC.Performance.snapshot()
    local ringMetric
    for _, metric in ipairs(snapshot.topSystems) do
        if metric.key == "ring-window" then ringMetric = metric break end
    end
    check(snapshot.frameSamples == 120 and snapshot.lastFrameMs == 200
            and snapshot.p50FrameMs == 140 and snapshot.p95FrameMs == 194
            and ringMetric and ringMetric.recentSamples == 120
            and ringMetric.p95Ms == 194,
        "the rolling profiler keeps the newest 120 samples and their last-frame value")
    local originalWindow = SC.Config._setForTests("performanceSampleWindow", 16)
    for elapsed = 201, 216 do
        SC.Performance.beginFrame(2, clock)
        SC.Performance.record("ring-window", nil, elapsed)
        clock = clock + 1
        SC.Performance.endFrame(elapsed, false)
    end
    local resized = SC.Performance.snapshot()
    SC.Config._setForTests("performanceSampleWindow", originalWindow)
    check(resized.frameSamples == 16 and resized.lastFrameMs == 216
            and resized.p50FrameMs == 208 and resized.p95FrameMs == 216,
        "changing the profiler window discards old ring values and keeps new percentiles")
end

SC.Performance.reset()
for _ = 1, 360 do
    SC.Performance.beginFrame(2, clock)
    clock = clock + 5
    SC.Performance.endFrame(5, true)
end
check(SC.Performance.loadLevel() >= 2, "sustained overload raises adaptive load shedding")
check(SC.Performance.intervalScale("critical") == 1,
    "combat and survival lanes retain their original cadence under load")
check(SC.Performance.intervalScale("background") > 1,
    "background work slows down under sustained load")

do
    -- Fixed background slices keep their 50 ms pulse under load; ordinary
    -- background work still sheds load. The panel's optional max delay is
    -- exercised separately above.
    local fixedRuns, scaledRuns = 0, 0
    SC.Scheduler.register("fixed-background", 50, 2,
        function() fixedRuns = fixedRuns + 1 end,
        { lane = "background", fixedInterval = true })
    SC.Scheduler.register("scaled-background", 50, 1,
        function() scaledRuns = scaledRuns + 1 end,
        { lane = "background" })
    SC.Scheduler.tick()
    clock = clock + 50
    SC.Scheduler.tick()
    clock = clock + 50
    SC.Scheduler.tick()
    check(fixedRuns == 2 and scaledRuns == 1,
        "bounded background pulses keep fixed cadence while ordinary background work sheds load")
    SC.Scheduler.unregister("fixed-background")
    SC.Scheduler.unregister("scaled-background")
end

SC.Performance.record("perception", "actor-profile", 1, 72, false)
SC.Performance.record("tick.pre-scheduler", nil, 0.375)
SC.Performance.record("tick.total", nil, 1.625)
SC.Performance.markYield("navigation", "actor-profile", 64)
local report, snapshot = SC.Performance.summary()
check(type(report) == "string" and string.find(report, "Top systems", 1, true) ~= nil,
    "performance report is exportable")
check(#snapshot.topSystems > 0 and #snapshot.topActors > 0,
    "profiler exposes expensive systems and companions")
check(#snapshot.topActors == 1 and snapshot.topActors[1].key == "actor-profile"
        and snapshot.topActors[1].yielded == 1,
    "per-companion metrics aggregate work and yields across subsystems")
check(snapshot.wholeTick.p95Ms == 1.625
        and snapshot.preSchedulerTick.p95Ms == 0.375
        and string.find(report, "Whole mod tick", 1, true) ~= nil,
    "whole-tick and pre-scheduler durations stay visible outside top-system truncation")

SC.Performance.cachePut("test", "square", "cached", 75, clock)
check(SC.Performance.cacheGet("test", "square", clock + 50) == "cached",
    "short-lived shared cache returns fresh data")
check(SC.Performance.cacheGet("test", "square", clock + 100) == nil,
    "short-lived shared cache expires stale data")

SC.Performance.reset()
local namespaceLimit = SC.Config.get("performanceCacheNamespaceLimit")
local totalLimit = SC.Config.get("performanceCacheTotalLimit")
for index = 1, totalLimit * 8 do
    SC.Performance.cachePut("perception-square", "dynamic:" .. tostring(index), index,
        10, clock)
end
local cacheStats = SC.Performance.cacheStats()
check(cacheStats.entries <= totalLimit
        and cacheStats.namespaces["perception-square"] <= namespaceLimit
        and cacheStats.evictions > 0,
    "dynamic perception-square cache stays within namespace and total caps")
check(cacheStats.queueTokens == cacheStats.entries
        and cacheStats.trackedQueueTokens == cacheStats.entries
        and cacheStats.namespaceQueueTokens == cacheStats.entries
        and cacheStats.queueTombstones == 0
        and cacheStats.namespaceQueueTombstones == 0
        and cacheStats.queueCycle == false,
    "namespace eviction unlinks every physical global and namespace queue token")

SC.Performance.reset()
local churnNamespaces = math.ceil((totalLimit * 4) / namespaceLimit) + 1
for index = 1, totalLimit * 4 do
    local namespace = "global-churn:" .. tostring((index - 1) % churnNamespaces)
    SC.Performance.cachePut(namespace, "dynamic:" .. tostring(index), index, 10, clock)
end
cacheStats = SC.Performance.cacheStats()
check(cacheStats.entries == totalLimit and cacheStats.evictions > 0
        and cacheStats.queueTokens == cacheStats.entries
        and cacheStats.trackedQueueTokens == cacheStats.entries
        and cacheStats.namespaceQueueTokens == cacheStats.entries
        and cacheStats.queueTombstones == 0
        and cacheStats.namespaceQueueTombstones == 0
        and cacheStats.queueCycle == false,
    "global eviction unlinks physical tokens from every namespace queue")

SC.Performance.sweepCache(clock + 1000, totalLimit)
cacheStats = SC.Performance.cacheStats()
check(cacheStats.entries == 0 and cacheStats.expired > 0
        and cacheStats.queueTokens == 0 and cacheStats.trackedQueueTokens == 0
        and cacheStats.namespaceQueueTokens == 0,
    "bounded incremental sweep removes expired dynamic cache entries")

do
    SC.Scheduler.reset(true)
    local steps, urgent = 0, 0
    SC.Scheduler.register("chunked-audit", 500, 19, function(_, remaining)
        check(type(remaining) == "number" and remaining > 0,
            "a continuation receives the current frame's available budget")
        steps = steps + 1
        clock = clock + 0.25
        return true, "audit_pending", steps < 3
    end, { lane = "background", continuations = true })
    SC.Scheduler.register("urgent-between-chunks", 1, 100, function()
        urgent = urgent + 1
    end, { lane = "critical" })
    SC.Scheduler.tick()
    clock = clock + 500
    for _ = 1, 3 do SC.Scheduler.tick(); clock = clock + 1 end
    check(steps == 3 and urgent == 3,
        "bounded work resumes next frame while urgent decisions keep running")
    SC.Scheduler.tick()
    check(steps == 3, "a completed audit returns to its ordinary interval")
    SC.Scheduler.reset(true)
    local legacy = 0
    SC.Scheduler.register("legacy-third-return", 500, 19, function()
        legacy = legacy + 1
        return true, "legacy", true
    end, { lane = "background" })
    SC.Scheduler.tick(); clock = clock + 500; SC.Scheduler.tick()
    clock = clock + 1; SC.Scheduler.tick()
    check(legacy == 1, "an unrelated third return cannot opt a legacy task into continuations")
end

do
    local performance = SC.Performance
    local actor, nativePrint, nativeId = {}, print, SC.GameplayUtil.idOf
    local reports = {}
    SC.GameplayUtil.idOf = function(subject)
        if subject == actor then return "follow-fixture" end
        return nativeId(subject)
    end
    print = function(line) reports[#reports + 1] = line end
    check(performance.beginSlowFollow(actor) == nil
            and performance.slowFollowTraceFor(actor) == nil,
        "ordinary decisions allocate no slow Follow trace")
    check(performance.configureSlowFollowTracing(true) == true,
        "slow Follow tracing is separately opt-in")
    local frameId = performance.beginFrame(3, clock)
    local fast = performance.beginSlowFollow(actor)
    fast:mark("follow.formation_target")
    clock = clock + 4
    check(performance.endSlowFollow(fast, true, "holding_formation", false) == false
            and #reports == 0, "a normal Follow pass does not emit a report")

    local slow = performance.beginSlowFollow(actor)
    clock = clock + 3
    slow:mark("follow.formation_target")
    clock = clock + 61.25
    slow:mark("nav.native_lease")
    clock = clock + 2
    check(performance.endSlowFollow(slow, true, "moving", true) == true
            and performance.slowFollowTraceFor(actor) == nil,
        "a slow Follow report releases the actor's trace")
    local report = reports[1] or ""
    check(string.find(report, "[LivingFellows][follow-slow]", 1, true)
            and string.find(report, "wall_ms=", 1, true)
            and string.find(report, "lf_frame=" .. frameId .. " actor=follow-fixture", 1, true)
            and string.find(report, "expedition=true total_ms=66.250 handled=true reason=moving", 1, true)
            and string.find(report, "delegate.enter=3.000,follow.formation_target=61.250,nav.native_lease=2.000",
                1, true),
        "log has correlatable frame, clock, owner, result and ordered precise stage durations")

    local outer = performance.beginSlowFollow(actor)
    local nested = performance.beginSlowFollow(actor)
    check(performance.slowFollowTraceFor(actor) == nested, "nested Follow owns its own trace")
    performance.endSlowFollow(nested, true)
    check(performance.slowFollowTraceFor(actor) == outer, "finishing a nested trace restores its owner")
    performance.endSlowFollow(outer, true)

    for _ = 1, 7 do
        local burst = performance.beginSlowFollow(actor)
        clock = clock + 51
        performance.endSlowFollow(burst, false, "circuit open")
    end
    check(#reports == 4 and performance.snapshot().counters["diagnostics.follow_slow.suppressed"] == 4,
        "a sustained slow burst is capped and counts suppressed reports")
    clock = clock + 10000
    local later = performance.beginSlowFollow(actor)
    clock = clock + 51
    check(performance.endSlowFollow(later, false, "later stall") == true and #reports == 5,
        "a fresh report window captures later stalls")
    performance.endFrame(3, false)
    performance.configureSlowFollowTracing(false)
    SC.GameplayUtil.idOf, print = nativeId, nativePrint
end

do
    local performance = SC.Performance
    local actor, originalPrint = {}, print
    local reports = {}
    print = function(line) reports[#reports + 1] = line end
    local function hasStages(snapshot)
        for _ in pairs(snapshot.stages) do return true end
        return false
    end
    local empty = performance.followTotalsSnapshot()
    check(not empty.enabled and empty.calls == 0 and not hasStages(empty)
            and performance.beginSlowFollow(actor) == nil,
        "Follow totals are off by default")
    check(performance.configureFollowTotals(true) == true,
        "Follow totals can start without slow diagnostics")
    local trace = performance.beginSlowFollow(actor, clock)
    clock = clock + 0.25
    trace:mark("nav.plan_search_slice")
    clock = clock + 0.5
    trace:mark("nav.plan_search_slice")
    clock = clock + 0.75
    trace:mark("nav.plan_publish_search")
    clock = clock + 0.125
    check(performance.endSlowFollow(trace, true, "moving", false, clock) == false,
        "totals-only completion does not report a slow diagnostic")
    local longTrace = performance.beginSlowFollow(actor, clock)
    clock = clock + 66
    performance.endSlowFollow(longTrace, false, "blocked", false, clock)

    local result = performance.followTotalsSnapshot()
    check(result.calls == 2 and result.total.count == 2 and result.total.sumMs == 67.625
            and result.total.meanMs == 33.8125 and result.total.maxMs == 66
            and result.total.p50Ms == 1.625 and result.total.p95Ms == 66 and #reports == 0,
        "fast and stalled Follow calls share a precise total without diagnostic logs")
    local steps = result.stages
    check(steps["delegate.enter"].count == 2 and steps["delegate.enter"].sumMs == 66.25
            and steps["nav.plan_search_slice"].count == 2
            and steps["nav.plan_search_slice"].sumMs == 1.25
            and steps["nav.plan_search_slice"].p50Ms == 0.5
            and steps["nav.plan_search_slice"].p95Ms == 0.75
            and steps["nav.plan_publish_search"] and steps["nav.plan_publish_search"].sumMs == 0.125,
        "entry, repeated stage names and the final stage interval are all accounted for")

    local stopping = performance.beginSlowFollow(actor, clock)
    check(performance.configureFollowTotals(false) == false,
        "stopping disables totals")
    clock = clock + 4
    performance.endSlowFollow(stopping, true, "stopped", false, clock)
    result.total.count, steps["delegate.enter"].count = 999, 999
    local stopped = performance.followTotalsSnapshot()
    check(not stopped.enabled and stopped.calls == 2 and stopped.stages["delegate.enter"].count == 2
            and performance.beginSlowFollow(actor, clock) == nil,
        "stopping retains a detached snapshot and excludes incomplete calls")

    performance.configureFollowTotals(true)
    local stale = performance.beginSlowFollow(actor, clock)
    performance.configureFollowTotals(true)
    clock = clock + 1
    performance.endSlowFollow(stale, true, "stale", false, clock)
    check(performance.followTotalsSnapshot().calls == 0,
        "calls from the previous window cannot cross into a restarted window")

    performance.configureSlowFollowTracing(true, 5)
    local both = performance.beginSlowFollow(actor, clock)
    clock = clock + 8
    check(performance.endSlowFollow(both, true, "both", false, clock) == true
            and performance.followTotalsSnapshot().calls == 1 and #reports == 1,
        "slow diagnostics and totals can collect the same call")
    local totalsOnly = performance.beginSlowFollow(actor, clock)
    performance.configureSlowFollowTracing(false)
    clock = clock + 8
    check(performance.slowFollowTraceFor(actor) == totalsOnly
            and performance.endSlowFollow(totalsOnly, true, "totals only", false, clock) == false
            and performance.followTotalsSnapshot().calls == 2 and #reports == 1,
        "turning off slow reports leaves in-flight totals collection active")

    performance.configureFollowTotals(true)
    for index = 1, 516 do
        local pass = performance.beginSlowFollow(actor, clock)
        clock = clock + (index <= 4 and 1000 or (index - 4) / 4)
        performance.endSlowFollow(pass, true, "sample", false, clock)
    end
    local bounded = performance.followTotalsSnapshot()
    check(bounded.calls == 516 and bounded.total.sampleCount == 512
            and bounded.total.sumMs == 36832 and bounded.total.maxMs == 1000
            and bounded.total.p50Ms == 64 and bounded.total.p95Ms == 121.75
            and bounded.stages["delegate.enter"].sampleCount == 512,
        "percentiles use a bounded recent sample while whole-window totals retain outliers")

    performance.configureFollowTotals(true)
    for _ = 1, 512 do
        local pass = performance.beginSlowFollow(actor, clock)
        clock = clock + 1.25
        performance.endSlowFollow(pass, true, "tied sample", false, clock)
    end
    local tied = performance.followTotalsSnapshot().total
    check(tied.sampleCount == 512 and tied.p50Ms == 1.25 and tied.p95Ms == 1.25,
        "a full window of identical intervals also has finite percentile work")

    performance.reset()
    local reset = performance.followTotalsSnapshot()
    check(reset.enabled and reset.calls == 0 and not hasStages(reset),
        "reset clears measurements while retaining the active mode")
    performance.configureFollowTotals(false)
    print = originalPrint
end

SC.Performance._setClock(nil)
SC.Scheduler._setClock(nil)
local priorBridge = rawget(_G, "SCBridge")
_G.SCBridge = { nowMsPrecise = function() return 123.375 end }
check(SC.Performance.preciseNowMs() == 123.375,
    "duration clock preserves sub-millisecond values from the bridge")
_G.SCBridge = priorBridge
print("PERFORMANCE_SCALABILITY_PASS checks=" .. tostring(checks)
    .. " companions=1,4,8,16 critical-latency=preserved")
