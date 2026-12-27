-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local Lifecycle = SC.Lifecycle or {}
local Host = SC.ApiHost
local Jobs = {}
Host.jobs = Jobs
SC.ApiJobs = Jobs

local catalog, camp, steps
local registered, planners, attempts = {}, {}, {}
local cursor, schedulerOwner = 0, nil
local payloadLimits = { depth = 2, entries = 64, stringBytes = 189 }
local workRefusal = {
    invalid_steps = "work_steps_invalid",
    step_limit = "work_steps_limit_reached",
    unknown_pose = "pose_not_found",
    addon_target_out_of_reach = "work_target_unavailable",
    work_step_move_timeout = "work_step_arrival_unavailable",
    work_step_destination_unloaded = "work_step_destination_unavailable",
    work_step_turn_rejected = "work_step_turn_unavailable",
    work_step_turn_timeout = "work_step_turn_completion_unavailable",
    work_step_pose_rejected = "work_step_pose_unavailable",
    work_step_pose_timeout = "work_step_pose_completion_unavailable",
    work_step_pose_interrupted = "work_step_pose_continuation_unavailable",
    unknown_emote = "emote_invalid",
    work_step_emote_rejected = "work_step_emote_unavailable",
    work_step_owner_lost = "work_step_owner_unavailable",
    work_step_handle_missing = "work_step_handle_not_found",
    invalid_work_step_owner = "work_step_owner_invalid",
    invalid_companion = "companion_unavailable",
    actor_busy = "work_actor_unavailable",
}

local function resetAttempts()
    for job in pairs(attempts) do attempts[job] = nil end
end

local function capacity(base, entry)
    if not base then return false, "camp_unavailable" end
    local total, sameKind, sameAddon = 0, 0, 0
    for _, job in ipairs(base.jobs) do
        if job.state ~= "completed" and job.state ~= "cancelled" then
            total = total + 1
            if job.type == entry.kind then sameKind = sameKind + 1 end
            local other = registered[job.type]
            if other and other.record == entry.record then sameAddon = sameAddon + 1 end
        end
    end
    if total >= SC.GameplayUtil.config("baseMaxJobs")
        or sameKind >= entry.limit or sameAddon >= 8 then return false, "job_limit_reached" end
    return true
end

local function savedTarget(target, requireReach)
    if type(target) ~= "table" or getmetatable(target) ~= nil
        or type(target.payload) ~= "table" then return nil, "job_plan_target_invalid" end
    local copy, reason = steps.copy(target.steps, requireReach)
    if not copy then return nil, reason end
    local payload = Host.copyData(target.payload, payloadLimits)
    local coords = Host.copyData({ x = target.x, y = target.y, z = target.z },
        { depth = 1, entries = 4, stringBytes = 8 })
    local failures = target.failures
    if not payload or not coords or type(coords.x) ~= "number" or type(coords.y) ~= "number"
        or type(coords.z) ~= "number" or type(failures) ~= "number"
        or failures < 0 or failures > 3 or failures % 1 ~= 0 then return nil, "job_plan_target_invalid" end
    coords.steps, coords.payload, coords.failures = copy, payload, failures
    return coords
end

local function validateAdmission(spec)
    local entry = registered[spec.type]
    if not entry then return false, "job_kind_not_found" end
    local room, reason = capacity(camp.active(), entry)
    if not room then return false, reason end
    local target, why = savedTarget(spec.target, true)
    if not target then return false, workRefusal[why] or why end
    if not camp.withinWorkReach(target) then return false, "work_target_unavailable" end
    return true
end

local function recordFinish(job, attempt, outcome)
    if attempt.reported then return end
    attempt.reported = true
    local entry = attempt.entry
    if entry.finish and Host.events then
        Host.events.defer(entry.record, "jobs", entry.kind, entry.finish, {
            id = job.id, kind = job.type, companion = attempt.worker, target = job.target.payload,
        }, outcome)
    end
end

local function onCancelled(actor, id, reason)
    local job = camp.job(id)
    local attempt = job and attempts[job]
    if not attempt or attempt.actor ~= actor or attempt.settling then return end
    -- Deadline/invariant failures are handled by the job's retry policy.
    if reason == "protected_pose_moved" then return end
    attempt.cancelled, attempt.actor, attempt.handle = true, nil, nil
    job.target.failures = 0
    recordFinish(job, attempt, "cancelled")
    if Lifecycle.jobEvents then Lifecycle.jobEvents.endJob(job, "cancelled") end
end

local function settle(job, worker, reason)
    local attempt = attempts[job]
    if not attempt or worker and attempt.worker ~= worker then return true end
    attempt.settling = true
    local called, cancelled, why = pcall(steps.cancel, attempt.actor, job.id, reason)
    attempt.settling = nil
    if not called then error(cancelled, 0) end
    if cancelled ~= true then return false, why end
    local outcome = attempt.dropping and "failed" or "cancelled"
    if outcome == "cancelled" then job.target.failures = 0 end
    recordFinish(job, attempt, outcome)
    attempts[job] = nil
    return true
end

function Jobs.pauseJob(job, worker, reason)
    return settle(job, worker, reason or "job_released")
end

function Jobs.forgetGoneJob(job)
    return settle(job, nil, "worker_retired")
end

local function update(actor, _, job)
    local entry, worker = registered[job.type], job.reservedBy
    if not entry then return false, "job_kind_not_found" end
    if not worker then return false, "job_worker_unavailable" end
    local attempt = attempts[job]
    if not attempt or attempt.worker ~= worker then
        attempt = { worker = worker, entry = entry, actor = actor }
        attempts[job] = attempt
    end
    local outcome, reason
    if attempt.cancelled then
        outcome, reason = "cancelled", "work_steps_cancelled"
    elseif attempt.handle then
        outcome, reason = steps.status(attempt.handle)
    end
    if outcome == nil or outcome == "running" then
        local handle
        outcome, reason, handle = steps.run(actor, job.id, job.target.steps, entry.record.id, entry.label)
        attempt.handle = handle or attempt.handle
    end
    -- Keep the native or supervisor reason for cancellation and ownership.
    -- Normalize the add-on-facing work detail without rewriting stock errors.
    local detail = workRefusal[reason] or reason
    if outcome == "running" then return true, detail or "addon_job_running" end
    if outcome == "completed" then
        local completed, why = camp.completeJob(job.id, worker, "addon_job_completed")
        if not completed then return true, why end
        recordFinish(job, attempt, "completed")
    elseif outcome == "cancelled" then
        local released, why = camp.releaseJob(job.id, worker, reason)
        if not released then return true, why end
        recordFinish(job, attempt, "cancelled")
    else
        if not attempt.counted then
            attempt.counted = true
            job.target.failures = math.min(3, job.target.failures + 1)
        end
        if job.target.failures >= 3 then
            attempt.dropping = true
            local cancelled, why = camp.cancelJob(job.id, "failed")
            if not cancelled then return true, why end
            recordFinish(job, attempt, "failed")
        else
            local blocked, why = camp.blockJob(job.id, worker, detail or "addon_job_unavailable", entry.retryMs)
            if not blocked then return true, why end
        end
    end
    attempts[job] = nil
    return true, detail or "addon_job_settled", false, true
end

function Host.bindCampWork(jobCatalog, campLife, workSteps)
    catalog, camp, steps = jobCatalog, campLife, workSteps
    if jobCatalog and jobCatalog.bindAddonLabels then
        jobCatalog.bindAddonLabels(SC.AddonText and SC.AddonText.resolve)
    end
    if Host.views then Host.views.bindCamp(campLife and campLife.campSnapshot) end
end

local function say(owner, actor, topic)
    local records = Host.ordered()
    for _, record in ipairs(records) do
        if record.id == owner and Host.isActive(record) and not Host.disabledReason(record, "voice") then
            local id = SC.Registry.idOf(actor)
            return Host.sayVoice and Host.sayVoice(record, id, topic)
        end
    end
    return false
end

local function plannedTarget(base, value, allowEmote)
    if type(value) ~= "table" or getmetatable(value) ~= nil then return nil, "job_plan_invalid" end
    if type(value.target) ~= "table" then return nil, "job_plan_target_invalid" end
    local payload = Host.copyData(value.target, payloadLimits)
    if not payload then return nil, "job_plan_target_invalid" end
    local copied, reason = steps.copyPlan(value.steps, allowEmote)
    if not copied then return nil, workRefusal[reason] or reason end
    local point = base.core
    for _, step in ipairs(copied) do
        if step[1] == "moveTo" then point = step break end
    end
    return { x = point.x, y = point.y, z = point.z, steps = copied, payload = payload, failures = 0 }
end

local function planOne(now, performance)
    local base = camp.active()
    if not base then return end
    cursor = cursor % #planners + 1
    local entry = planners[cursor]
    if entry.nextPlanAt and now < entry.nextPlanAt or not Host.isActive(entry.record)
        or Host.disabledReason(entry.record, "jobs") or not capacity(base, entry) then return end
    if entry.outdoor and camp.outdoorNightRestricted() then return end
    local started = performance and performance.preciseNowMs()
    local snapshot = Host.views and Host.views.camp()
    if snapshot then
        entry.nextPlanAt = now + entry.intervalMs
        local okay, planned = Host.guard(entry.record, "jobs", "plan." .. entry.kind, entry.plan, snapshot)
        if okay and planned ~= nil then
            local target = plannedTarget(base, planned, Host.isPublic14(entry.record))
            if target and camp.active() == base then
                camp.enqueueJob({ type = entry.kind, target = target })
            end
        end
    end
    if started then
        performance.record(entry.metric, nil, performance.preciseNowMs() - started, 1)
    end
end

function Jobs.startRuntime(scheduler, performance)
    if #planners == 0 or not scheduler then return end
    schedulerOwner = scheduler
    scheduler.register("api.jobs", 1000, scheduler.lowestStockPriority("background") - 1,
        function(now)
            if schedulerOwner == scheduler then planOne(now, performance) end
        end, { lane = "background", addon = true })
    if performance then performance.startSystemMinuteRates() end
end

Host.bindAtSeal("jobs", function(record, summary)
    local definitions = record.jobDefinitions
    if not definitions then return true end
    if not catalog or not camp or not steps then return false end
    if #planners == 0 then
        if not camp.bindAddonJobReset(resetAttempts) then return false end
        steps.bindSpeech(say)
        steps.bindJobCancellation(onCancelled)
    end
    for _, entry in ipairs(definitions) do
        local cancelled = { arg = "jobWorker", method = settle, unavailable = "base_work_cancel_unavailable" }
        local accepted, reason, path = catalog.defineAddon(entry.kind, {
            owner = "ApiJobs",
            affinity = entry.affinity,
            outdoorRule = entry.outdoor and "always" or nil,
            reach = "point", requiresReach = true,
            defaultRetryMs = entry.retryMs, enqueueLimit = 192,
            restore = { target = savedTarget },
            validate = { method = validateAdmission, afterLimit = true },
            update = { method = update, completes = true, selfSettles = true },
            pauseOnRelease = true, requirePauseOwner = true,
            roleLoss = { ["*"] = "cancel_assigned_release_leased" },
            cancel = cancelled, retire = cancelled,
            retireManaged = true, forgetGone = true,
        }, entry.label)
        Host.reportDefinition(record, entry, accepted, not accepted and (reason or "bind_failed") or nil, path)
        if not accepted then return false end
        entry.record, entry.metric = record, "api.jobs." .. record.id
        registered[entry.kind] = entry
        planners[#planners + 1] = entry
    end
    summary.jobs = #definitions
    return true
end)

return Jobs
