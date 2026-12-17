-- SPDX-License-Identifier: MIT
local F = CampWorkerLoop
local work = LivingFellows.BaseWork
local rows, gaps, names = {}, {}, {}

local function value(result)
    if type(result) == "table" then return result.id or "table" end
    return (string.gsub(tostring(result), "[\r\n]+", " "))
end

local function tuple(values, start)
    local parts = {}
    for i = start or 1, values.n do parts[#parts + 1] = value(values[i]) end
    return table.concat(parts, ",")
end

local function stateText(state)
    if not state then return "absent" end
    local tool = state.pendingToolRequest and state.pendingToolRequest.kind
    return table.concat({ value(state.jobId), value(state.phase),
        "floor=" .. value(state.floorCandidate ~= nil), "cargo=" .. value(state.cargo ~= nil),
        "tool=" .. value(tool), "visual=" .. value(state.storageTransferVisual ~= nil),
        "action=" .. value(state.action ~= nil) }, "/")
        .. (state.floorHandoffJobId and "/handoff=" .. state.floorHandoffJobId or "")
end

local function jobText(job)
    local target = job.target or {}
    return table.concat({ job.id, job.type, value(job.state), value(job.reservedBy),
        value(job.assignedId), value(job.blocker), value(job.retryAt),
        "stage=" .. value(target.stage), "clean=" .. value(target.cleanLoans ~= nil),
        "floor=" .. value(target.floorCargo ~= nil or target.floorStack ~= nil),
        "stock=" .. value(target.stockBatch ~= nil) }, "/")
end

local function showJobs(ctx)
    local jobs = {}
    local included = {}
    for _, job in ipairs(ctx.base.jobs) do
        included[job.id] = true
        jobs[#jobs + 1] = jobText(job)
    end
    for _, job in ipairs(ctx.jobs) do
        if not included[job.id] then jobs[#jobs + 1] = job.id .. "/" .. job.type .. "/removed" end
    end
    if #jobs == 0 then return "-" end
    return table.concat(jobs, ";")
end

local function leaseMismatch(ctx, state)
    for _, job in ipairs(ctx.base.jobs) do
        local active = job.state == "reserved" or job.state == "active"
        if active and job.reservedBy == ctx.id
            and (not state or (state.jobId ~= job.id and state.floorHandoffJobId ~= job.id)) then return true end
        if active and job.reservedBy and job.reservedBy ~= ctx.id and state and state.jobId == job.id then
            return true
        end
    end
    return false
end

table.sort(F.cases, function(a, b) return a.name < b.name end)
for _, case in ipairs(F.cases) do
    assert(not names[case.name], "duplicate worker case " .. case.name)
    names[case.name] = true
    local ctx = F.new()
    local setup, reason = pcall(case.setup, ctx)
    if setup ~= true then
        ctx.cleanup()
        error(case.name .. " setup failed: " .. tostring(reason))
    end
    ctx.running = true
    local result
    if case.action == "cancel" then
        result = F.pack(pcall(work.cancel, ctx.actor, ctx.cancelReason))
    else
        assert(case.action == "update", "unknown worker action " .. case.action)
        result = F.pack(pcall(work.update, ctx.actor, ctx.player, ctx.runtime))
    end
    local status = {}
    local resultText = tuple(result, 2)
    if result[1] ~= true then
        status[#status + 1] = "L1"
        resultText = "error=" .. value(result[2])
    end
    local state = ctx.currentState()
    if result[1] == true and case.action == "update" and leaseMismatch(ctx, state) then
        status[#status + 1] = "L2"
    end
    for _, code in ipairs(status) do gaps[#gaps + 1] = case.name .. " | " .. code end
    rows[#rows + 1] = table.concat({ case.name, resultText, table.concat(ctx.trace, ","),
        showJobs(ctx), stateText(state), #status > 0 and table.concat(status, ",") or "-" }, " | ")
    ctx.cleanup()
end

local seen, expected, errors = {}, {}, {}
for line in string.gmatch(assert(SC_TEST_WORKER_LOOP_GAPS), "[^\n]+") do
    assert(not expected[line], "duplicate worker loop gap " .. line)
    expected[line] = true
end
for _, line in ipairs(gaps) do
    seen[line] = true
    if not expected[line] then errors[#errors + 1] = "new gap " .. line end
end
for _, line in ipairs(F.keys(expected)) do
    if not seen[line] then errors[#errors + 1] = "closed gap " .. line end
end

assert(#errors == 0, table.concat(errors, "\n"))
assert(#rows > 312, "worker cases did not load")
-- Job retry eligibility also applies when the worker has no active lease.
-- Check it separately from the worker tick observations above.
local missingFuel = "missing_supply:Base.PetrolCan"
local missingPump = "base_tire_pump_missing"
local upkeepPreparationMs = 180000
local parkedRetries = {
    { kind = "refuel_generator", reason = missingFuel, retry = false },
    { kind = "repair", reason = missingFuel, retry = true },
    { kind = "cook", reason = missingFuel, retry = true },
    { kind = "cook", reason = "chef_native_action_missing", retry = true },
    { kind = "cook", reason = "chef_native_queue_rejected", retry = false },
    { kind = "repair", reason = missingFuel .. ":chef_native_queue_rejected", retry = false },
    { kind = "generator_service", reason = "generator_service_unloaded", retry = true },
    { kind = "inflate_tires", reason = missingPump, retry = true,
        target = {}, supplyDelay = upkeepPreparationMs },
    { kind = "inflate_tires", reason = missingPump, retry = false, target = { stage = "working" } },
    { kind = "inflate_tires", reason = missingPump, retry = false,
        target = { stage = "selecting", before = 0 } },
}
for _, case in ipairs(parkedRetries) do
    local ctx = F.new()
    local job = ctx.job(case.kind, { target = case.target })
    job.state, job.attempts, job.blocker = "blocked", 6, case.reason
    local retry = ctx.life.jobAutoRetry(job)
    local supplyDelay = ctx.life.upkeepSupplyRetryMs(job, job.blocker)
    ctx.cleanup()
    local name = case.kind .. "/" .. case.reason
    assert(retry == case.retry,
        "parked retry " .. name .. " expected " .. tostring(case.retry) .. ", got " .. tostring(retry))
    assert(supplyDelay == case.supplyDelay,
        "upkeep preparation retry delay " .. name .. " expected " .. tostring(case.supplyDelay)
            .. ", got " .. tostring(supplyDelay))
end

local function expectStageTuple(label, actual, ...)
    local expected = F.pack(...)
    assert(actual.n == expected.n, label .. " return count expected " .. expected.n .. ", got " .. actual.n)
    for i = 1, expected.n do
        assert(actual[i] == expected[i], label .. " return value changed at position " .. i)
    end
end

local function sameWorkerReentry(ctx, failInner, warm)
    local worker = ctx.actor
    local player, runtime = ctx.player, ctx.runtime
    local innerPlayer, innerRuntime = {}, {}
    local reenter, inside, reachedFailure = false, false, false
    local innerDelegations, outerDelegations = 0, 0

    ctx.spy("Downtime", "peek", { active = { kind = "rest_bed" } })
    ctx.spy("Downtime", "update", function(actor, actualPlayer, actualRuntime, kind)
        assert(actor == worker and kind == "rest_bed", "rest delegation changed worker or activity")
        if inside then
            assert(actualPlayer == innerPlayer and actualRuntime == innerRuntime, "nested update lost its arguments")
            innerDelegations = innerDelegations + 1
            return nil, "inner rest", innerRuntime, nil
        end
        assert(actualPlayer == player and actualRuntime == runtime, "outer update lost its arguments")
        outerDelegations = outerDelegations + 1
        return false, nil, runtime, nil
    end)
    ctx.spy("Commands", "pendingBaseOrder", function(actor)
        assert(actor == worker, "pending order changed worker")
        if inside and failInner then
            reachedFailure = true
            error("nested order check failed")
        end
        if reenter then
            reenter, inside = false, true
            local result = F.pack(pcall(work.update, actor, innerPlayer, innerRuntime))
            inside = false
            if failInner then
                assert(reachedFailure and result[1] == false,
                    "expected the nested stage error to propagate")
            else
                expectStageTuple("nested rest", result, true, nil, "inner rest", innerRuntime, nil)
            end
        end
        return false
    end)

    if warm then
        expectStageTuple("rest before reentry", F.pack(work.update(worker, player, runtime)), false, nil, runtime, nil)
    end
    reenter = true
    expectStageTuple("outer rest", F.pack(work.update(worker, player, runtime)), false, nil, runtime, nil)
    player, runtime = {}, {}
    expectStageTuple("following rest", F.pack(work.update(worker, player, runtime)), false, nil, runtime, nil)
    assert(innerDelegations == (failInner and 0 or 1) and outerDelegations == (warm and 3 or 2),
        "same-worker updates delegated an unexpected number of times")
end

-- These exercise callbacks and return tuples directly without changing golden rows.
local stageChecks = {
    { name = "floor handoff retains the new lease and old cargo", run = function(ctx)
        local job = ctx.job("repair", { lease = true })
        local cargo = {}
        ctx.state.jobId, ctx.state.cargo = "previous_sort", cargo
        ctx.spy("FloorSort", "pause", false, "floor_pickup_cancel_pending")
        ctx.spy("Downtime", "update", true, "repair_active")

        local handled, reason = work.update(ctx.actor, ctx.player, ctx.runtime)
        assert(handled == true and reason == "floor_job_handoff_pending", "floor handoff must be visible")
        assert(ctx.state.jobId == "previous_sort" and ctx.state.floorHandoffJobId == job.id,
            "the new reservation must be separate from the old work state")
        assert(ctx.state.cargo == cargo and job.reservedBy == ctx.id and job.leaseUntil > SC_TEST_CLOCK,
            "the handoff must keep the new lease and the exact old cargo")
        assert(ctx.life.claimJob("other") == nil, "another worker must not take the waiting job")

        local floors = ctx.SC.FloorSort
        ctx.dropModule("FloorSort")
        local _, unavailable = work.update(ctx.actor, ctx.player, ctx.runtime)
        assert(unavailable == "floor_job_handoff_pending" and ctx.state.jobId == "previous_sort",
            "an unavailable Floor Sort module must not bypass a known pending handoff")
        ctx.override(ctx.SC, "FloorSort", floors)
        ctx.spy("FloorSort", "pause", true)
        local _, running = work.update(ctx.actor, ctx.player, ctx.runtime)
        assert(running == "repair_active" and ctx.state.jobId == job.id and ctx.state.floorHandoffJobId == nil,
            "the reserved job must start after the old pose releases")
        assert(ctx.state.cargo == cargo and job.reservedBy == ctx.id, "job adoption changed custody")
    end },
    { name = "leaving duty releases a pending floor handoff", run = function(ctx)
        local job = ctx.job("repair", { lease = true })
        ctx.state.jobId = "previous_sort"
        ctx.spy("FloorSort", "pause", false, "floor_pickup_cancel_pending")
        work.update(ctx.actor, ctx.player, ctx.runtime)
        assert(ctx.state.floorHandoffJobId == job.id and job.reservedBy == ctx.id)
        assert(work.cancel(ctx.actor, "left_base_duty") == true)
        assert(job.reservedBy == nil and job.state == "pending",
            "settled duty cancellation must release the reserved handoff job")
    end },
    { name = "same worker recurses", run = function(ctx) sameWorkerReentry(ctx, false, true) end },
    { name = "cold nested stage error", run = function(ctx) sameWorkerReentry(ctx, true, false) end },
    { name = "warm nested stage error", run = function(ctx) sameWorkerReentry(ctx, true, true) end },
    { name = "parking delegates zero results", run = function(ctx)
        ctx.configureRole("generalist", false)
        ctx.spy("Downtime", "parkingExitCamp", true)
        ctx.spy("Downtime", "update", function(...)
            expectStageTuple("parking arguments", F.pack(...), ctx.actor, ctx.player, ctx.runtime)
        end)
        expectStageTuple("parking", F.pack(work.update(ctx.actor, ctx.player, ctx.runtime)))
    end },
    { name = "outside delegates one result", run = function(ctx)
        ctx.predicate("isInside", false)
        ctx.predicate("withinWorkReach", false)
        local square = ctx.actor:getSquare()
        ctx.spy("GameplayUtil", "loadedSquare", square)
        ctx.spy("Navigation", "request", function(actor, target, mode, intent)
            assert(actor == ctx.actor and target == square and mode == "walk"
                and intent.action == "return_to_base" and intent.targetSquare == square, "outside route changed")
            return true
        end)
        expectStageTuple("outside", F.pack(work.update(ctx.actor, ctx.player, ctx.runtime)), true)
    end },
    { name = "quiet delegates nil values", run = function(ctx)
        ctx.spy("Downtime", "peek", { active = { kind = "window_watch" } })
        ctx.spy("Downtime", "update", function(...)
            expectStageTuple("quiet arguments", F.pack(...), ctx.actor, ctx.player, ctx.runtime, nil)
            return nil, "quiet", nil, ctx.runtime, nil
        end)
        expectStageTuple("quiet", F.pack(work.update(ctx.actor, ctx.player, ctx.runtime)),
            nil, "quiet", nil, ctx.runtime, nil)
    end },
}

for _, case in ipairs(stageChecks) do
    local ctx = F.new()
    local okay, reason = pcall(case.run, ctx)
    ctx.cleanup()
    assert(okay, case.name .. " failed: " .. tostring(reason))
end

SC_TEST_GOLDEN = table.concat(rows, "\n")
SC_TEST_REPORT = "CAMP_WORKER_LOOP rows=" .. #rows .. " known_gaps=" .. #gaps
    .. " parked_retry_checks=" .. #parkedRetries
    .. " stage_callback_checks=" .. #stageChecks
