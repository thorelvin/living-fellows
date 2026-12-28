-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local API, Host, Life, Steps = SC.API, SC.ApiHost, SC.BaseLife, SC.WorkSteps
local F, Lifecycle = SC.TestFixture, SC.Lifecycle
local id = "sc-event-worker"
local worker = F.actor(id, 2, 3, {})
F.registry[id] = { id = id, actor = worker, recruited = true }
SC.State.active = true
assert(Life.create({ x = 2, y = 3, z = 0 }, "Job event fixture"))
assert(Life.assign(id, "generalist", true))

local addon = assert(API.addon({ id = "event.worker", name = "Job event fixture", version = "1", api = "1.0" }))
local kind = "event.worker:patrol"
local private = {}
assert(addon.jobs.define({
    name = "patrol", label = "Patrol", affinity = { generalist = 25 },
    limit = 1, intervalMs = 30000, retryMs = 120000, plan = function() end,
    finish = function(job, outcome) private[#private + 1] = { job.id, outcome } end,
}))
local rows, received, tasks = {}, {}, {}
local function listener(name)
    return function(payload)
        assert(payload.companion == id and type(payload.kind) == "string" and type(payload.job) == "string")
        assert(payload.at == nil and payload.state == nil and payload.target == nil)
        received[#received + 1] = { name, payload }
    end
end
assert(addon.events.on("job.started", listener("start")))
assert(addon.events.on("job.finished", listener("finish")))
Host.bindCampWork(SC.CampJobs, Life, Steps)
assert(Host.seal())
SC.CampJobs.seal()
Host.startRuntime({
    lowestStockPriority = function() return 8 end,
    register = function(task, _, _, callback) tasks[task] = callback return true end,
    unregister = function(task) tasks[task] = nil return true end,
}, { preciseNowMs = function() return 0 end, startSystemMinuteRates = function() end })

local function record(label, job, expected, state)
    assert(#received == 0, label .. ": event delivered before the commit and event task")
    if tasks["api.events"] then assert(tasks["api.events"])(F.clock, 100) end
    local current = Life.job(job.id)
    local committed = current and current.state or "absent"
    assert(committed == state, label .. ": unexpected committed state " .. committed)
    local observed = {}
    for _, value in ipairs(received) do
        local name, payload = value[1], value[2]
        assert(payload.job == job.id and payload.kind == job.type, label .. ": wrong job identity")
        assert((name == "start") == (payload.outcome == nil), label .. ": wrong outcome shape")
        observed[#observed + 1] = payload.outcome and name .. ":" .. payload.outcome or name
    end
    local sequence = table.concat(observed, ",")
    assert(sequence == expected, label .. ": expected " .. expected .. " but got " .. sequence)
    rows[#rows + 1] = table.concat({ label, job.type, committed, sequence ~= "" and sequence or "-" }, " | ")
    received = {}
end

local function enqueue(request)
    local ok, job = Life.enqueueJob(request or { type = "sort", target = {} })
    assert(ok, tostring(job))
    return job
end

local function claim(job)
    local leased, why = Life.claimJob(id, function(candidate) return candidate == job end)
    assert(leased == job and job.reservedBy == id, job.type .. ": claim failed " .. tostring(why))
    return why
end

local pending = enqueue()
assert(Life.cancelJob(pending.id))
record("unclaimed cancel", pending, "", "absent")

local finished = enqueue()
assert(claim(finished) == "job_claimed" and claim(finished) == "existing_job")
assert(Life.touchJob(finished.id, id, "active"))
assert(Life.touchJob(finished.id, id, "active"))
record("claim and heartbeat", finished, "start", "active")
assert(not Life.completeJob(finished.id, "sc-other", "wrong worker"))
record("refused completion", finished, "", "active")
assert(Life.completeJob(finished.id, id, "fixture sorted"))
assert(not Life.cancelJob(finished.id))
record("completion", finished, "finish:completed", "absent")

local refused = enqueue()
claim(refused)
local stopped, reason = Life.cancelJob(refused.id)
assert(not stopped and reason == "base_job_owner_state_missing")
record("refused native cancellation", refused, "start", "reserved")
assert(Life.releaseJob(refused.id, id))
assert(Life.cancelJob(refused.id))
record("release after cancellation refusal", refused, "finish:cancelled", "absent")

local cancelled = enqueue({ type = "repair", target = {} })
claim(cancelled)
assert(Life.cancelJob(cancelled.id))
record("reserved cancel", cancelled, "start,finish:cancelled", "absent")

local construction = enqueue({ type = "build", target = { x = 2, y = 3, z = 0 },
    recipeId = "FixtureFoundation", stages = { "FixtureFoundation", "FixtureWall" }, buildKind = "wall" })
claim(construction)
assert(Life.advanceBuildStage(construction.id, id))
record("build stage ends the lease", construction, "start,finish:completed", "pending")
claim(construction)
local cancelNativeBuild = SC.BaseWork.cancelJob
SC.BaseWork.cancelJob = function(job, holder, why)
    assert(job == construction.id and holder == id and why == "player_takeover")
    return true
end
assert(Life.takeOverBuild(construction.id))
SC.BaseWork.cancelJob = cancelNativeBuild
record("player takes over the next build stage", construction, "start,finish:cancelled", "manual")
assert(Life.releaseManualBuild(construction.id))
assert(Life.cancelJob(construction.id))
record("player releases an unclaimed build", construction, "", "absent")

local blocked = enqueue()
claim(blocked)
assert(Life.blockJob(blocked.id, id, "fixture job blocked", 1000))
assert(Life.blockJob(blocked.id, nil, "fixture still blocked", 1000))
record("block and repeated block", blocked, "start,finish:failed", "blocked")
assert(Life.retryJob(blocked.id))
claim(blocked)
assert(Life.completeJob(blocked.id, id, "success on retry"))
record("blocked job reclaims same id", blocked, "start,finish:completed", "absent")

local elapsed = enqueue()
claim(elapsed)
record("reserve to expire", elapsed, "start", "reserved")
F.clock = elapsed.leaseUntil + 1
assert(Life.jobFor(id) == nil)
record("reserved lease expires", elapsed, "finish:cancelled", "pending")
claim(elapsed)
assert(Life.touchJob(elapsed.id, id, "active"))
record("start recovered lease", elapsed, "start", "active")
F.clock = elapsed.leaseUntil + 1
local reconcile = SC.BaseWork.reconcileExpiredJob
SC.BaseWork.reconcileExpiredJob = function() return false, "fixture_recovery_refused" end
assert(Life.jobFor(id) == elapsed and elapsed.reservedBy == id)
record("active lease expiry refuses", elapsed, "", "active")
SC.BaseWork.reconcileExpiredJob = function() return true end
assert(claim(elapsed) == "job_claimed")
record("active expiry and reclaim same beat", elapsed, "finish:cancelled,start", "reserved")
SC.BaseWork.reconcileExpiredJob = reconcile
assert(Life.releaseJob(elapsed.id, id, "fixture release"))
record("ordinary release", elapsed, "finish:cancelled", "pending")
assert(Life.cancelJob(elapsed.id))
record("released row removal", elapsed, "", "absent")

local stale = enqueue()
claim(stale)
local saved = assert(Life.export())
assert(not Life.restore({ activeBaseId = "base:unknown" }))
record("refused camp restore", stale, "start", "reserved")
assert(Life.restore(saved))
assert(Life.job(stale.id) ~= stale and Life.job(stale.id).reservedBy == nil)
record("restore cancels old row", stale, "finish:cancelled", "pending")
local new = assert(Life.job(stale.id))
claim(new)
assert(Life.completeJob(new.id, id, "after restore"))
record("restored row owns a fresh attempt", new, "start,finish:completed", "absent")

local function apiJob(steps)
    return enqueue({ type = kind, target = { x = 2, y = 3, z = 0, payload = {}, failures = 0, steps = steps } })
end
local running = apiJob({ { "wait", 100 } })
local runtime = {}
assert(SC.BaseWork.update(worker, nil, runtime) and Steps.owns(worker, running.id))
record("add-on begins", running, "start", "active")
assert(Life.setDuty(id, false) and not Steps.owns(worker, running.id))
record("add-on duty exit cancellation", running, "finish:cancelled", "pending")
assert(#private == 1 and private[1][1] == running.id and private[1][2] == "cancelled")
assert(Life.cancelJob(running.id))
record("add-on final cancel deduplicates duty exit", running, "", "absent")
assert(Life.setDuty(id, true))
assert(SC.BaseWork.reset(worker))

local failure = apiJob({ { "pose", "work_hands", 100 } })
local move = SC.GameplayUtil.move
SC.GameplayUtil.move = function(subject, mode, intent)
    if subject == worker and intent.action == "api_work_hands" then return false, "fixture_pose_refused" end
    return move(subject, mode, intent)
end
for number = 1, 3 do
    assert(SC.BaseWork.update(worker, nil, runtime))
    record("add-on failure " .. number, failure, "start,finish:failed", number == 3 and "absent" or "blocked")
    if number < 3 then
        assert(#private == 1 and failure.target.failures == number)
        assert(failure.retryAt == F.clock + 120000, "the add-on's two-minute delay applies to both attempts")
        F.clock = failure.retryAt + 1
    end
end
SC.GameplayUtil.move = move
assert(#private == 2 and private[2][1] == failure.id and private[2][2] == "failed")

do
    local timed = apiJob({ { "moveTo", x = 6, y = 3, z = 0 } })
    local update = SC.CampJobs.definition(kind).update.method
    local requestAny = SC.Navigation.requestAny
    SC.Navigation.requestAny = function(subject, ...)
        if subject == worker then return true, "path_pending" end
        return requestAny(subject, ...)
    end
    assert(claim(timed) == "job_claimed" and Life.touchJob(timed.id, id, "active"))
    local startedAt = F.clock
    assert(update(worker, nil, timed) and Steps.owns(worker, timed.id))
    tasks["api.events"](F.clock, 100)
    assert(#received == 1 and received[1][1] == "start" and received[1][2].job == timed.id)
    received = {}
    F.clock = startedAt + 59900
    assert(Life.touchJob(timed.id, id, "active"))
    assert(update(worker, nil, timed) and Steps.owns(worker, timed.id))
    assert(timed.target.failures == 0 and timed.state == "active")
    F.clock = startedAt + 60000
    assert(update(worker, nil, timed) and not Steps.owns(worker, timed.id))
    SC.Navigation.requestAny = requestAny
    assert(timed.target.failures == 1 and timed.state == "blocked"
        and timed.blocker == "work_step_arrival_unavailable", "the 60-second timeout counts as one failed job attempt")
    tasks["api.events"](F.clock, 100)
    assert(#received == 1 and received[1][1] == "finish" and received[1][2].job == timed.id
        and received[1][2].outcome == "failed", "the timeout queues exactly one failed event")
    received = {}
    assert(Life.cancelJob(timed.id))
    assert(SC.BaseWork.reset(worker))
end

local function zone(zoneType, x, y)
    local point = F.cell:getGridSquare(x, y, 0)
    assert(Life.beginZone(zoneType, point))
    local ok, row = Life.finishZone(point, zoneType)
    assert(ok, tostring(row))
    return row
end

local function storage(category, x, y)
    local _, owner = F.containerObject(F.cell:getGridSquare(x, y, 0), {})
    function owner:getObjectIndex()
        for index, value in ipairs(self.square.objects) do
            if value == self then return index - 1 end
        end
        return -1
    end
    local ok, row = Life.registerStorage(owner, category)
    assert(ok, tostring(row))
    return row, owner
end

local workZone = zone("work", 4, 3)
local source, rack = storage("construction", 5, 3)
local output = storage("output", 6, 3)
local function orderJob(order, jobKind)
    for _, job in ipairs(Life.active().jobs) do
        if job.type == jobKind and job.target.orderId == order.id then return job end
    end
    error("No job for " .. order.id)
end

local function gather()
    local ok, order = Life.createGatherOrder({ material = "logs", zoneId = workZone.id,
        destinationStorageId = source.id, requested = 1, workers = { id } })
    assert(ok, tostring(order))
    return order, orderJob(order, "gather_materials")
end
local gatherOrder, gatherJob = gather()
claim(gatherJob)
assert(Life.pauseGatherOrder(gatherOrder.id))
record("gather parent pauses", gatherJob, "start,finish:cancelled", "pending")
assert(Life.resumeGatherOrder(gatherOrder.id))
claim(gatherJob)
assert(Life.removeGatherWorkerJobs(gatherOrder.id, id, "gather_worker_removed"))
record("gather worker removal journal is a cancellation", gatherJob, "start,finish:cancelled", "absent")
assert(Life.cancelGatherOrder(gatherOrder.id))

local deliveryOrder, deliveryJob = gather()
claim(deliveryJob)
local reserved, receipt = Life.allocateWorkReceipt({ orderId = deliveryOrder.id, actorId = id, jobId = deliveryJob.id,
    source = { x = 4, y = 3, z = 0 }, snapshot = {} })
assert(reserved, tostring(receipt))
receipt.phase, receipt.owner = "delivered", "destination"
assert(Life.accountGatherDelivery(deliveryOrder.id, receipt.id))
record("gather parent completes verified delivery", deliveryJob, "start,finish:completed", "absent")

local function production()
    local ok, order = Life.createProductionOrder({ operation = "saw_planks", sourceStorageId = source.id,
        destinationStorageId = output.id, requested = 1, workers = { id } })
    assert(ok, tostring(order))
    return order, orderJob(order, "production")
end
local productionOrder, productionJob = production()
claim(productionJob)
assert(Life.pauseProductionOrder(productionOrder.id))
record("production parent pauses", productionJob, "start,finish:cancelled", "pending")
assert(Life.resumeProductionOrder(productionOrder.id))
claim(productionJob)
assert(Life.cancelProductionOrder(productionOrder.id))
record("production parent cancels", productionJob, "start,finish:cancelled", "absent")

local quotaOrder, quotaJob = production()
claim(quotaJob)
assert(Life.recordProductionProgress(quotaOrder.id, 1))
assert(Life.completeProductionOrder(quotaOrder.id))
record("production parent completes", quotaJob, "start,finish:completed", "absent")

local treatment = enqueue({ type = "replace_bandage", assignedId = id,
    target = { patientId = id, medicalVisit = { owner = id } } })
claim(treatment)
assert(SC.MedicalVisits.releaseGoneMedic(treatment, id))
record("medical worker fallback", treatment, "start,finish:cancelled", "pending")
assert(Life.cancelJob(treatment.id))

assert(Life.assign(id, "chef", true))
local preserve = enqueue({ type = "preserve", assignedId = id, target = {
    method = "rack", phase = "gather", station = assert(Life.describeObject(rack, true)),
    recipe = "Dry Produce", outputType = "Base.DriedMint", produceType = "Base.Mint",
    entries = { { id = "lf-item:job-events", storageId = source.id, group = 1 } },
} })
claim(preserve)
assert(SC.Preserve.retireWorker(preserve, id))
record("preservation retirement parks saved work", preserve, "start,finish:cancelled", "blocked")
assert(Life.cancelJob(preserve.id))
assert(Life.assign(id, "generalist", true))

assert(addon.events.off("job.started"))
local finishOnly = enqueue()
claim(finishOnly)
assert(Life.completeJob(finishOnly.id, id, "finish only"))
record("only finish channel watched", finishOnly, "finish:completed", "absent")
local retiring = enqueue({ type = "repair", target = {}, assignedId = id })
claim(retiring)
F.registry[id] = nil
assert(Life.forgetGoneResident(id))
record("worker retirement", retiring, "finish:cancelled", "absent")
F.registry[id] = { id = id, actor = worker, recruited = true }
assert(Life.assign(id, "generalist", true))

local leaving = enqueue({ type = "repair", target = {} })
claim(leaving)
assert(Life.setDuty(id, false))
record("companion leaves camp duty", leaving, "finish:cancelled", "pending")
assert(Life.setDuty(id, true))
claim(leaving)
assert(Life.abandon())
record("camp abandon", leaving, "finish:cancelled", "absent")
assert(Life.create({ x = 2, y = 3, z = 0 }, "Unwatched job fixture"))
assert(Life.assign(id, "generalist", true))

assert(addon.events.off("job.finished") and Lifecycle.jobEvents == nil)
local without = enqueue()
claim(without)
assert(Life.completeJob(without.id, id, "no observers"))
record("no job watchers", without, "", "absent")

SC_TEST_GOLDEN = table.concat(rows, "\n")
SC_TEST_REPORT = "API_JOB_EVENTS_PASS rows=" .. #rows
