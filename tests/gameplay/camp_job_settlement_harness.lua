-- SPDX-License-Identifier: MIT
local SC, F = LivingFellows, CampJobSettlement
local Life, Jobs = SC.BaseLife, SC.CampJobs
local score = SC_TEST_CAPTURED_LOCALS.SCBaseLife.jobScore
local rows, gaps, coverage = {}, {}, {}

local actions = {
    { name = "mark", run = function() return true end },
    { name = "cancel", run = function(ctx) return Life.cancelJob(ctx.id) end },
    { name = "retry", run = function(ctx) return Life.retryJob(ctx.id) end },
    { name = "role", run = function(ctx)
        local role = Life.resident(ctx.worker).role == "generalist" and "guard" or "generalist"
        return Life.assign(ctx.worker, role, true)
    end },
    { name = "offduty", run = function(ctx) return Life.setDuty(ctx.worker, false) end },
    { name = "death", run = function(ctx)
        ctx.gone(ctx.worker)
        return Life.forgetGoneResident(ctx.worker)
    end },
    { name = "abandon", run = function() return Life.abandon() end },
}

local function playerAction(reason)
    return reason ~= nil and Jobs.PLAYER_ACTION_REASONS[reason] ~= nil
end

local function show(value)
    if value == nil then return "-" end
    if type(value) == "table" then return "record" end
    return tostring(value)
end

local function collectClaims(ctx, job)
    local names, set = {}, {}
    if job and job.state ~= "manual" then
        for _, id in ipairs(F.keys(ctx.actors)) do
            local resident = Life.resident(id)
            if resident and resident.duty and SC.CampJobs.involvesActor(job, id) then
                if score(id, job) > -math.huge then names[#names + 1], set[id] = id, true end
            elseif resident and resident.duty and not job.reservedBy and score(id, job) > -math.huge then
                names[#names + 1], set[id] = id, true
            end
        end
    end
    return table.concat(names, ","), set
end

local function markRows(ctx, codes)
    local marks = {}
    for index, item in ipairs(ctx.items) do
        for _, mark in ipairs(F.keys(ctx.marks[item] or {})) do
            local value = item:getModData()[mark]
            local state = "clear"
            if value ~= nil then
                local held = ctx.marks[item][mark](value)
                local accepts
                if ctx.markProbe then accepts = ctx.markProbe(item, mark, value) end
                if held then
                    state = accepts == true and "live-overwritable" or "held"
                else
                    state = accepts == true and "stale-free" or accepts == false and "stale-blocking"
                        or "stale-unprobed"
                end
                if state == "stale-blocking" or state == "live-overwritable" then codes.S5 = true end
            end
            marks[#marks + 1] = tostring(index) .. ":" .. mark .. "=" .. state
        end
    end
    return table.concat(marks, ",")
end

local function restoreCase(ctx, case)
    local options = case.options
    local job = {
        id = "job:41", type = case.kind, priority = 2, version = 1,
        target = { x = 100, y = 100, z = 0 }, state = options.state or (options.blocked and "blocked" or "pending"),
        attempts = options.blocked and 3 or 0, retryAt = options.blocked and SC_TEST_CLOCK + 30000 or 0,
        blocker = options.blocked, createdAt = SC_TEST_CLOCK, updatedAt = SC_TEST_CLOCK,
    }
    if options.assigned then job.assignedId = ctx.worker end
    ctx.id, ctx.job = job.id, job
    ctx.base.jobs[#ctx.base.jobs + 1] = job
    if case.setup then case.setup(ctx) end
    local saved = assert(Life.export())
    Life.reset()
    local restored, reason = Life.restore(saved)
    assert(restored, reason)
    ctx.base = assert(Life.active())
    local restoredJob = Life.job(ctx.id)
    if case.options.replanned then
        assert(not restoredJob, "transient job unexpectedly survived a cold restore")
        restoredJob = assert(ctx.replan(job), "transient job did not replan")
        ctx.id = restoredJob.id
    end
    ctx.job = assert(restoredJob, "saved job disappeared on restore")
    if options.leased then
        -- Saves deliberately shed native action leases. Recreate the active
        -- lease after loading to exercise the same settled receipt in play.
        ctx.job.state, ctx.job.reservedBy, ctx.job.leaseUntil = "active", ctx.worker, SC_TEST_CLOCK + 5000
    end
    if ctx.afterRestore then ctx.afterRestore(ctx) end
end

local function safety(reason)
    return reason ~= nil and Jobs.ABANDON_SAFETY_REASONS[reason] == true
end

local function needsReview(job)
    return job and (job.type == "preserve" and job.target.phase == "review"
        or SC.BandageWashing.needsReview(job))
end

local function observe(ctx, case, action)
    restoreCase(ctx, case)
    local heatBefore = ctx.heat and ctx.heat() == true or false
    local reviewBefore = needsReview(ctx.job)
    local first, second, third = action.run(ctx)
    local job = Life.job(ctx.id)
    local claimNames, claimable = collectClaims(ctx, job)
    local heat = ctx.heat and ctx.heat() == true or false
    local codes, actionName = {}, action.name
    local visibleReview = needsReview(job) and job.state == "blocked" and not heat and job.blocker ~= nil
    local heatRecovery = actionName == "death" and heat and ctx.heatRecovery
        and ctx.heatRecovery(ctx) == true
    local canResume = claimNames ~= ""
    if actionName == "death" and job and not canResume and (tonumber(job.target.nextCheck) or 0) > ctx.hour then
        -- A valid passive batch with a scheduled check can still be settled
        -- by another worker. Keep the actual current claims in the golden.
        local before = ctx.hour
        ctx.hour = job.target.nextCheck
        canResume = collectClaims(ctx, job) ~= ""
        ctx.hour = before
    end
    if actionName == "cancel" and (first == true and job ~= nil or first ~= true and not playerAction(second)) then
        codes.S1 = true
    elseif (actionName == "role" or actionName == "offduty") and first == true and job
        and (job.reservedBy == ctx.worker or job.assignedId == ctx.worker and not claimable[ctx.worker]) then
        codes.S2 = true
    elseif actionName == "death" and (first ~= true
        or job and (job.assignedId == ctx.worker or job.reservedBy == ctx.worker
            or not canResume and job.state ~= "manual" and not playerAction(job.blocker)
                and not visibleReview and not heatRecovery)
        or heatBefore and heat and not canResume and not heatRecovery) then
        codes.S3 = true
    elseif actionName == "abandon" and (first ~= true and not safety(second) or first == true and heat) then
        codes.S4 = true
    elseif actionName == "retry" and reviewBefore and needsReview(job)
        and (first ~= true or job.state == "pending" or claimNames == "") then
        codes.S6 = true
    end
    local jobState = job and table.concat({job.type, job.state, show(job.assignedId), show(job.reservedBy),
        show(job.blocker), show(job.target.phase), needsReview(job) and "review" or "-"}, "/") or "gone"
    local marks = markRows(ctx, codes)
    local codeNames = F.keys(codes)
    local label = case.kind .. " | " .. case.name .. " | " .. actionName
    for _, code in ipairs(codeNames) do gaps[#gaps + 1] = label .. " | " .. code end
    rows[#rows + 1] = table.concat({label, table.concat({show(first), show(second), show(third)}, ","),
        jobState, claimNames ~= "" and claimNames or "none", marks ~= "" and marks or "none",
        heat and "on" or "off", #codeNames > 0 and table.concat(codeNames, ",") or "-",
        case.options.replanned and "replanned" or case.options.fixture and "fixture" or "owner"}, " | ")
end

local names = {}
table.sort(F.cases, function(a, b)
    if a.kind ~= b.kind then return a.kind < b.kind end
    return a.name < b.name
end)
for _, case in ipairs(F.cases) do
    local caseName = case.kind .. " | " .. case.name
    assert(Jobs.types[case.kind], "wrong job type: " .. case.kind)
    assert(not names[caseName], "duplicate settlement case: " .. caseName)
    names[caseName], coverage[case.kind] = true, true
    for _, action in ipairs(actions) do
        local selected = case.options.markOnly and action.name == "mark"
            or not case.options.markOnly and action.name ~= "mark"
                and (action.name ~= "retry" or case.options.blocked)
        if selected then
            local ctx = F.new(case)
            local okay, reason = pcall(observe, ctx, case, action)
            ctx.cleanup()
            assert(okay, caseName .. " | " .. action.name .. ": " .. tostring(reason))
        end
    end
end
for _, kind in ipairs(F.keys(Jobs.types)) do
    assert(coverage[kind], "missing settlement fixture: " .. kind)
end
for reason, translation in pairs(Jobs.PLAYER_ACTION_REASONS) do
    assert(SC.UI.baseFailureReason(reason, true) == translation, "missing player action text for " .. reason)
end
-- Abandon settles exact carried work only with its worker in reach. A worker
-- who cannot be found is away, which the player can fix, not still working.
local away = { id = "job:settle-away", type = "cook", target = { cookPhase = "supplies_withdrawn" } }
for _, settle in ipairs({ { "BaseWork", "abandonBuild" }, { "ChefWork", "abandonWithdrawnSupplies" },
    { "VehicleUnload", "abandonLockedTrunk" }, { "BandageWashing", "abandonCarriedBatch" } }) do
    local okay, why = SC[settle[1]][settle[2]](away, "sc-settle-away")
    assert(okay == false and why == "base_abandon_worker_unavailable",
        settle[2] .. " reports a worker out of reach as away: " .. tostring(why))
end
assert(Jobs.ABANDON_SAFETY_REASONS.base_abandon_worker_unavailable
    and SC.UI.baseFailureReason("base_abandon_worker_unavailable", true) == "UI_SC_Base_AbandonWorkerAway",
    "an away worker keeps the camp with text the player can act on")

table.sort(gaps)
local seen, expected, errors = {}, {}, {}
for line in string.gmatch(assert(SC_TEST_SETTLEMENT_GAPS), "[^\n]+") do
    assert(not expected[line], "duplicate settlement gap: " .. line)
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
SC_TEST_GOLDEN = table.concat(rows, "\n")
SC_TEST_REPORT = "CAMP_JOB_SETTLEMENT types=" .. #F.keys(coverage)
    .. " cases=" .. #F.cases .. " rows=" .. #rows .. " known_gaps=" .. #gaps
    .. " owned_oven_checks=" .. SC_TEST_OWNED_OVEN_CHECKS
