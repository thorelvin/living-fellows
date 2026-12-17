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
        if active and job.reservedBy == ctx.id and (not state or state.jobId ~= job.id) then return true end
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

SC_TEST_GOLDEN = table.concat(rows, "\n")
SC_TEST_REPORT = "CAMP_WORKER_LOOP rows=" .. #rows .. " known_gaps=" .. #gaps
    .. " parked_retry_checks=" .. #parkedRetries
