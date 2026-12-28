-- SPDX-License-Identifier: MIT
local SC, f = LivingFellows, LivingFellows.TestFixture
local B = SC.BaseLife
local dead, alive = "sc-former-resident", "sc-living-resident"
local actor = f.actor(alive, 2, 3, {})
f.registry[alive] = actor
SC.Persistence = {restoreStatus=function() return true end, isPending=function() return false end}
local checks = 0
local function check(value, label)
    checks = checks + 1
    assert(value, "resident work " .. checks .. ": " .. label)
end
local function camp()
    B.reset()
    local okay, base = B.create({x=2,y=3,z=0}, "Resident recovery")
    assert(okay and B.assign(dead, "maintainer", true) and B.assign(alive, "generalist", true))
    return base
end
local function enqueue(kind, id, target)
    local okay, job = B.enqueueJob({type=kind, assignedId=id, target=target or {}})
    assert(okay, tostring(job))
    return job
end
local function retire()
    if B.forgetGoneResident then return B.forgetGoneResident(dead) end
end

local base = camp()
local barrier = enqueue("barricade", dead, {objectId="object:1", maintenanceId="maintenance:1"})
barrier.state, barrier.reservedBy, barrier.leaseUntil = "active", dead, f.clock+60000
local repair, craft = enqueue("repair", dead), enqueue("craft_supply", dead)
local selfCare = enqueue("replace_bandage", dead)
local playerJob = enqueue("build", dead)
playerJob.state = "manual"
local otherJob = enqueue("barricade", dead, {objectId="object:other"})
otherJob.state, otherJob.reservedBy, otherJob.leaseUntil = "active", alive, f.clock+65000
local blocked = enqueue("haul", dead, {yardUnstack={ownerId=dead,x=42,y=21,z=0}})
local floor = enqueue("sort_floor", dead, {floorCargo={zoneId="zone:former",x=42,y=21,z=0,itemId=213}})
local visit = enqueue("replace_bandage", dead, {patientId=alive, medicalVisit={
    medicId=dead,owner=dead,phase="recovery",careKey=alive..":0:remove_glass",careKind="remove_glass"}})
local patientVisit = enqueue("replace_bandage", alive, {patientId=dead, medicalVisit={owner=alive}})
local another = enqueue("repair",alive)
local oldCancel, attempts = SC.Commands.cancelBaseJob, 0
SC.Commands.cancelBaseJob = function(id, reason)
    if id==barrier.id then attempts=attempts+1 end
    return oldCancel(id, reason)
end
local oldSquare = SC.GameplayUtil.gridSquare
local shelfLoaded = false
SC.GameplayUtil.gridSquare = function(x,y,z)
    if x==42 and y==21 and not shelfLoaded then return nil end
    return oldSquare(x,y,z)
end
B.setRestriction(dead,"quarantine","crisis:test")
local revision=B.workConsistencyRevision()
local removed=retire()
check(B.job(barrier.id)==barrier and barrier.state=="pending" and not barrier.assignedId
    and not barrier.reservedBy and barrier.leaseUntil==0 and barrier.target.objectId=="object:1",
    "the dead maintainer's exact marked target is immediately open")
check(attempts==1, "release cancels only the matching barricade command")
check(B.job(repair.id)==nil and B.job(craft.id)==nil, "personal repair and crafting requests are retired")
check(B.job(selfCare.id)==nil, "legacy self-care is removed with its patient")
check(B.job(patientVisit.id)==nil, "an active medic visit to the deceased patient is cancelled through MedicalVisits")
check(B.job(visit.id)==visit and visit.assignedId==alive and not visit.reservedBy
    and visit.target.medicalVisit.careKey==alive..":0:remove_glass" and not visit.target.medicalVisit.owner
    and visit.target.medicalVisit.selfFallback, "a surviving patient keeps exact recovery after its medic dies")
check(B.job(another.id)==another and another.assignedId==alive and B.job(playerJob.id)==playerJob
    and playerJob.state=="manual" and otherJob.state=="active" and otherJob.reservedBy==alive,
    "other residents' leases and a manual player build survive")
check(removed and not B.resident(dead) and B.resident(alive) and B.restriction(dead)=="quarantine",
    "the roster drops the dead resident even when a separate cargo receipt must wait")
check(B.workConsistencyRevision()>revision and not retire(), "roster retirement invalidates work and is idempotent")
check(B.job(blocked.id)==blocked and blocked.assignedId==dead, "the independent blocked cargo still has its exact owner")
check(B.job(floor.id)==floor and not floor.assignedId and not floor.target.floorCargo,
    "the floor sorter releases its own saved cargo before worker affinity is cleared")
shelfLoaded = true
for i=1,#base.jobs+1 do B.auditJobRecovery() end
check(B.job(blocked.id)==blocked and not blocked.assignedId and blocked.state=="pending",
    "a later recovery pulse releases the previously unavailable cargo job")
SC.Commands.cancelBaseJob, SC.GameplayUtil.gridSquare = oldCancel, oldSquare
otherJob.state, otherJob.reservedBy = "pending", nil
local taken=B.claimJob(alive,function(job) return job==barrier end)
check(taken==barrier and barrier.reservedBy==alive, "a living generalist can claim the old barricade immediately")

for _,kind in ipairs({"production","gather_materials"}) do
    for workers=1,2 do
        base=camp()
        local ledger=kind=="production" and base.production or base.work
        local order={id="orphan-order",workers={dead},state="running",completed=1,delivered=1,requested=4,
            settings={autoCorpsekeeper=true},operation="collect_bodies",material="logs"}
        ledger.orders[1]=order
        local surviving
        if workers==2 then
            order.workers[2]=alive
            order.state,order.blocker="blocked","storage_unloaded"
            surviving=enqueue(kind,alive,{orderId=order.id})
        end
        -- Retiring work cannot rely on finding a matching job in an old save.
        retire()
        check(#order.workers==workers-1,kind.." frees the missing job's worker slot")
        if workers==1 then
            check(order.state=="cancelled",kind.." closes an orphaned single-worker order")
        else
            check(order.workers[1]==alive and B.job(surviving.id)==surviving
                and order.state=="blocked" and order.blocker=="storage_unloaded",
                kind.." keeps the living worker and the pre-existing blocker")
            local newcomer="sc-new-worker"
            f.registry[newcomer]={actor=f.actor(newcomer,2,3,{}),recruited=true}
            assert(B.assign(newcomer,"generalist",true))
            local add=kind=="production" and B.addProductionWorker or B.addGatherWorker
            check(add(order.id,newcomer) and order.workers[2]==newcomer,
                kind.." accepts a new recruit through its ordinary two-worker cap")
        end
        check(order.delivered==1 and order.completed==1,kind.." does not credit a unit for the lost worker")
    end
end
base=camp()
local mixed={id="mixed-order",workers={dead},state="running",operation="dig_graves",requested=3,completed=0}
base.production.orders[1]=mixed
local leased=enqueue("production",dead,{orderId=mixed.id})
leased.state,leased.reservedBy,leased.leaseUntil="active",alive,f.clock+60000
retire()
check(B.job(leased.id)==leased and leased.assignedId==alive and leased.reservedBy==alive
    and leased.state=="active" and mixed.state=="running" and #mixed.workers==1 and mixed.workers[1]==alive,
    "a real surviving lease wins over conflicting legacy assignment metadata")

-- The version-one reader accepts several saved camps. Identical old per-camp
-- IDs must never send one camp's cleanup to a different camp's runtime.
base=camp()
local activeJob=enqueue("barricade",alive,{objectId="object:1"})
base.zones[2]={id="zone:lumber",kind="lumber",x1=0,x2=2,y1=0,y2=3,z=0}
base.zones[3]={id="zone:yard",kind="log_yard",x1=4,x2=5,y1=4,y2=5,z=0}
base.work.orders[1]={id="work-order:1",operation="gather",material="logs",workers={alive},state="running",
    requested=2,delivered=0,zoneId="zone:lumber",destinationZoneId="zone:yard",itemType="Base.Log"}
local logJob=enqueue("gather_materials",alive,{orderId="work-order:1"})
local ok,cargo=B.allocateWorkReceipt({orderId="work-order:1",jobId=logJob.id,actorId=alive,
    source={x=1,y=2,z=0},destinationZoneId="zone:yard",destinationPoint={x=4,y=4,z=0},nativeId=181,snapshot={}})
assert(ok,tostring(cargo))
cargo.id,cargo.token="work-receipt:1","work-receipt:1"
local saved=B.export()
local inactive=B.export().bases[base.id]
inactive.id="base:99"
saved.bases[inactive.id]=inactive
saved.residents[dead].baseId=inactive.id
inactive.jobs[1].assignedId=dead
inactive.jobs[2].assignedId=dead
inactive.work.orders[1].workers={dead}
inactive.work.receipts[1].actorId=dead
local restored,restoreReason=B.restore(saved)
assert(restored,tostring(restoreReason))
retire()
saved=B.export()
check(not saved.residents[dead] and saved.bases["base:99"].jobs[1].assignedId==nil
    and B.job(activeJob.id).assignedId==alive, "a detached camp releases only its own saved assignment")
local retiredCamp,activeCamp=saved.bases["base:99"],saved.bases[saved.activeBaseId]
check(retiredCamp.work.receipts[1].phase=="cancelled" and retiredCamp.work.receipts[1].accounted
    and retiredCamp.work.orders[1].state=="cancelled" and retiredCamp.work.orders[1].delivered==0,
    "a detached camp settles its dead carrier's receipt without a physical delivery")
check(activeCamp.work.receipts[1].phase=="selected" and activeCamp.work.orders[1].workers[1]==alive
    and B.job(logJob.id).assignedId==alive, "the active camp retains its own identical legacy receipt and worker")
check(B.restore(saved), "the independently retired ledgers round-trip through the save validator")

base=camp()
f.registry[dead]={actor=f.actor(dead,2,3,{}),recruited=true}
local cached=B.auditOperations(true)
check(cached and B.auditOperations(false), "the camp can publish staffing derived from the old roster")
f.registry[dead]=nil
revision=B.workConsistencyRevision()
retire()
local previousReport, pendingReason, pending = B.auditOperations(false)
check(B.resident(dead)==nil and pending and pendingReason=="base_operations_pending"
    and previousReport and previousReport.stock[1].target==cached.stock[1].target,
    "retirement updates the live roster and leaves the last complete report visible while pending")
local refreshed, _, stillPending = B.auditOperations(false, function() return 1 end)
check(refreshed and not stillPending and refreshed.stock[1].target<previousReport.stock[1].target
    and previousReport.stock[1].target==cached.stock[1].target,
    "the next maintenance turn publishes the smaller staffing target without mutating the previous report")
check(B.workConsistencyRevision()==revision+1, "a roster-only death changes the work revision once")
do
    camp()
    local second = "sc-sort-second-resident"
    f.registry[second] = f.actor(second, 2, 3, {})
    check(B.assign(second, "generalist", true), "register a second available sorter")
    local blocked = enqueue("sort", alive, { stockBatch = { owner = alive,
        ids = { 80 }, sourceId = "storage:1", destinationId = "storage:2", phase = "deposit" } })
    blocked.state, blocked.blocker, blocked.attempts, blocked.retryAt =
        "blocked", "haul_cargo_owner_unknown", 6, 0
    local fresh = enqueue("sort", nil)
    check(B.restore(B.export()), "round-trip the legacy blocked receipt before scheduling")
    blocked, fresh = B.job(blocked.id), B.job(fresh.id)
    check(blocked.target.stockBatch.ids[1] == 80 and not B.jobParked(blocked)
            and B.jobAutoRetry(blocked) and blocked.retryAt > SC.GameplayUtil.nowMs(),
        "a legacy parked receipt gets a future retry with the same exact cargo")
    check(B.claimJob(second) == fresh, "fresh sorting is available during the retry wait")
    SC_TEST_CLOCK = blocked.retryAt
    check(B.claimJob(alive) == blocked and blocked.target.stockBatch.ids[1] == 80,
        "the same resident reclaims the exact receipt automatically")
    f.registry[second] = nil
end
do
    local base = camp()
    local workers = { alive }
    for index = 2, 8 do
        local id = "sc-retry-worker-" .. index
        workers[index] = id
        f.registry[id] = f.actor(id, 2, 3, {})
        check(B.assign(id, "generalist", true), "assign a worker to the retry backlog")
    end
    for _, id in ipairs(workers) do
        local job = enqueue("build", id)
        check(B.blockJob(job.id, nil, "no_path"), "block each job in the same frame")
    end
    local saved = B.export()
    for _, job in ipairs(saved.bases[saved.activeBaseId].jobs) do
        job.retryAt, job.retryScheduled, job.attempts = 0, nil, 6
    end
    check(B.restore(saved), "load a backlog from the legacy parking policy")
    base = B.active()
    local previous = SC_TEST_CLOCK
    for _, job in ipairs(base.jobs) do
        check(job.retryAt > previous, "legacy retry deadlines are staggered")
        previous = job.retryAt
    end
    local originalRuntime, originalPause = SC.Runtime, isGamePaused
    local frame = 1
    SC.Runtime = { frameSerial = function() return frame end }
    SC_TEST_CLOCK = base.jobs[#base.jobs].retryAt + 60000
    isGamePaused = function() return true end
    check(B.claimJob(alive) == nil, "an expired wall-clock deadline waits for unpause")
    isGamePaused = function() return false end
    for index, id in ipairs(workers) do
        check(B.claimJob(id) ~= nil, "one overdue job can wake in each frame")
        if workers[index + 1] then
            SC_TEST_CLOCK = SC_TEST_CLOCK + 200
            check(B.claimJob(workers[index + 1]) == nil, "a second retry waits even in a long frame")
        end
        frame = frame + 1
    end
    SC.Runtime, isGamePaused = originalRuntime, originalPause
end
do
    local oldBase, oldNav, util = SC.BaseLife, SC.Navigation, SC.GameplayUtil
    local oldGrid, oldLoaded, oldFree, oldSame =
        util.gridSquare, util.loadedSquare, util.isSquareFree, util.sameSquare
    local oldClock, clock, surveyed = util.nowMs, 1000, 0
    local shelter, rally = { x = 3, y = 3, z = 0 }, { x = 4, y = 3, z = 0 }
    local camp = { id = "base:parking", zones = {
        { kind = "area", x1 = 3, y1 = 3, x2 = 3, y2 = 3, z = 0 },
    } }
    local indoors, rallied, rallyInParking = true, false, false
    SC.BaseLife = {
        active = function() return camp end,
        isOutdoorSquare = function(square) return square ~= shelter or not indoors end,
        isInside = function(square, kind) return kind ~= "parking" or rallyInParking end,
        zoneCenter = function() return rally end,
        withinWorkReach = function() return true end,
    }
    util.nowMs = function() return clock end
    util.gridSquare = function() surveyed = surveyed + 1 return shelter end
    util.loadedSquare = function(value) return value end
    util.isSquareFree = function() return true end
    util.sameSquare = function(_, target) return rallied and target == rally end
    local goal
    SC.Navigation = { requestAny = function(_, choices, _, intent)
        check(intent.action == "return_to_base" and intent.requireSameSquare
                and intent.workCampOnly, "parking departure uses ordinary checked base navigation")
        goal = choices[1]
        return true, "moving"
    end }
    local approach = SC.BaseWork.approachCampShelter
    local route = {}
    check(approach(actor, route, true) and goal == shelter, "parking departure prefers a covered camp tile")
    clock = clock + 11000
    check(approach(actor, route, true) and surveyed == 1, "a slow route keeps its shelter goals across refresh time")
    indoors = false
    check(approach(actor, {}, true) and goal == rally, "an open-air camp routes to its off-lot rally")
    rallied = true
    local handled, reason = approach(actor, {}, true)
    check(not handled and reason == "camp_rally_reached", "the rally must be reached before outdoor downtime")
    rallyInParking = true
    handled, reason = approach(actor, {}, true)
    check(not handled and reason == "camp_shelter_unavailable", "a rally in parking cannot end the departure")
    local oldDowntime = SC.Downtime
    SC.BaseLife.resident = function() return { duty = false } end
    SC.Downtime = {
        parkingExitCamp = function(owner) return owner == actor and camp or nil end,
        update = function() return true, "heading_for_shelter" end,
    }
    handled, reason = SC.BaseWork.update(actor, nil, {})
    check(handled and reason == "heading_for_shelter",
        "an off-duty resident with a parked Base duty order gets the route instead of a job claim")
    SC.Downtime = oldDowntime
    SC.BaseLife, SC.Navigation = oldBase, oldNav
    util.gridSquare, util.loadedSquare, util.isSquareFree, util.sameSquare =
        oldGrid, oldLoaded, oldFree, oldSame
    util.nowMs = oldClock
end
do
    camp()
    local floorJob = enqueue("sort_floor", alive, {
        floorCargo = {zoneId = "zone:floor", itemId = 371, x = 2, y = 3, z = 0},
    })
    local originalPause = SC.FloorSort.pauseJob
    local receipt, leaseUntil = floorJob.target.floorCargo, f.clock + 60000
    floorJob.reservedBy, floorJob.state, floorJob.leaseUntil = alive, "active", leaseUntil
    local calls = 0
    SC.FloorSort.pauseJob = function(row, workerId, reason)
        calls = calls + 1
        check(row == floorJob and workerId == alive and reason == "floor_test"
            and row.reservedBy == alive and row.state == "active",
            "floor release verifies the exact lease before its pickup pauses")
        return false, "floor_native_stop_pending"
    end
    check(B.releaseJob(floorJob.id, dead, "floor_test") == false and calls == 0,
        "floor release refuses a different lease holder before calling the controller")
    local released, reason = B.releaseJob(floorJob.id, nil, "floor_test")
    check(released == false and reason == "floor_native_stop_pending" and calls == 1
        and floorJob.reservedBy == alive and floorJob.leaseUntil == leaseUntil
        and floorJob.state == "active" and floorJob.target.floorCargo == receipt,
        "floor release keeps the exact lease and cargo on native pause refusal")
    SC.FloorSort.pauseJob = function(row)
        row.reservedBy, row.leaseUntil = dead, leaseUntil + 1
        return true
    end
    released, reason = B.releaseJob(floorJob.id, alive, "floor_test")
    check(released == false and reason == "camp_job_changed_during_pause"
        and floorJob.reservedBy == dead and floorJob.leaseUntil == leaseUntil + 1,
        "floor release cannot overwrite a lease changed inside native cleanup")
    floorJob.reservedBy = alive
    SC.FloorSort.pauseJob = function() return true end
    check(B.releaseJob(floorJob.id, alive, "floor_test") == true
        and floorJob.state == "pending" and floorJob.reservedBy == nil
        and floorJob.assignedId == alive and floorJob.target.floorCargo == receipt,
        "floor release retains exact picked-up cargo for the original worker")
    local unleased = enqueue("sort_floor", alive, {})
    SC.FloorSort.pauseJob = function(row, workerId)
        check(row == unleased and workerId == alive and row.reservedBy == nil,
            "unleased floor release scopes cleanup to the assigned worker and exact row")
        row.assignedId = dead
        return true
    end
    released, reason = B.releaseJob(unleased.id, nil, "unleased_floor_test")
    check(released == false and reason == "camp_job_changed_during_pause"
        and unleased.assignedId == dead and unleased.blocker == nil,
        "floor release preserves an assignment changed inside the unleased pause")
    SC.FloorSort.pauseJob = originalPause
end
do
    -- Every oven meal records camp heat while its Chef tends it. An idle
    -- resident runs the cleanup-only claim pass only for a queued chore.
    local base = camp()
    base.chefOwnedOvens = { { jobId = "job:tended-meal", kind = "cook", switchedOnAt = 0,
        station = { objectId = "object:camp-oven", x = 2, y = 3, z = 0 } } }
    local claim, ensure = B.claimJob, SC.ChefWork.ensureFireCleanup
    local ensured, cleanupClaims = 0, 0
    SC.ChefWork.ensureFireCleanup = function() ensured = ensured + 1 return false end
    B.claimJob = function(actorId, accept)
        if accept == SC.CampJobs.heatCleanup then cleanupClaims = cleanupClaims + 1 end
        return claim(actorId, accept)
    end
    pcall(SC.BaseWork.update, actor, nil, {})
    check(ensured == 1 and cleanupClaims == 0,
        "an idle resident skips the cleanup claim pass while a Chef tends the oven")
    local okay, chore = B.enqueueJob({ type = "cook", priority = 5,
        target = { ovenCleanup = "object:camp-oven" } })
    assert(okay, tostring(chore))
    pcall(SC.BaseWork.update, actor, nil, {})
    check(ensured == 2 and cleanupClaims == 1 and chore.state == "completed",
        "an idle resident claims and settles a queued oven cleanup")
    SC.ChefWork.ensureFireCleanup, B.claimJob = ensure, claim
end

do
    local base = camp()
    f.registry[alive] = { id = alive, actor = actor, recruited = true }
    local orders = {}
    SC.Lifecycle.on("order.changed", "event-camp-work", function(event)
        orders[#orders + 1] = event
    end)
    local state = SC.Commands.peek(actor)
    local serial = state.commandSerial
    state.order, state.returnOrder, state.workTarget = "work", "follow", { baseJobId = "job:barricade-event" }

    local decision, stop = SC.Decision, SC.GameplayUtil.stop
    local canStop = false
    SC.Decision = { cancelWork = function() return true end }
    SC.GameplayUtil.stop = function() return canStop end
    check(not SC.Commands.cancelBaseJob("job:barricade-event") and #orders == 0,
        "a refused barricade stop keeps the old order without publishing")
    canStop = true
    check(SC.Commands.cancelBaseJob("job:barricade-event"), "barricade stop accepts the exact worker")
    SC.Decision, SC.GameplayUtil.stop = decision, stop
    check(#orders == 1 and orders[1].companion == alive and orders[1].previous == "work"
        and orders[1].order == "follow" and orders[1].serial == serial + 1
        and actor:getModData().SC_Order == "follow",
        "cancelling camp work publishes the persisted return order")
    check(SC.Commands.cancelBaseJob("job:barricade-event") and #orders == 1,
        "repeating cancellation with no owned work leaves orders silent")

    local assignment = B.applyResidentAssignment
    B.applyResidentAssignment = function() return false, "fixture_assignment_refused" end
    check(not SC.Commands.resumeBaseDutyIfUnchanged(alive, serial + 1, base.id) and #orders == 1,
        "refused duty assignment publishes no change")
    B.applyResidentAssignment = assignment
    check(not SC.Commands.resumeBaseDutyIfUnchanged(alive, serial, base.id) and #orders == 1,
        "an intervening command serial prevents duty resumption")
    local resumed, reason = SC.Commands.resumeBaseDutyIfUnchanged(alive, serial + 1, base.id)
    check(resumed, "matching duty restoration uses the real resident assignment: " .. tostring(reason))
    check(#orders == 2 and orders[2].previous == "follow" and orders[2].order == "base_duty"
        and orders[2].serial == serial + 2 and actor:getModData().SC_Order == "base_duty",
        "duty restoration publishes its committed order and new serial")
    check(SC.Commands.resumeBaseDutyIfUnchanged(alive, serial + 2, base.id) and #orders == 2,
        "an already-restored resident does not publish another order")
end

local function verifyWorkStepDuty()
    camp()
    f.registry[alive] = { id = alive, actor = actor, recruited = true }
    local state = SC.Commands.peek(actor)
    state.order = "base_duty"
    local priorSteps = SC.WorkSteps
    local accepts, calls = false, {}
    SC.WorkSteps = {
        cancelActor = function(worker, reason)
            check(worker == actor, "step cancellation uses the exact worker")
            calls[#calls + 1] = reason
            if not accepts then return false, "fixture_step_cancel_pending" end
            return true
        end,
        pauseJob = function(job, worker, reason)
            check(job.reservedBy == worker and worker == alive,
                "role loss settles its exact job lease before releasing it")
            return SC.WorkSteps.cancelActor(actor, reason)
        end,
    }

    local changed, why = SC.Commands.stayAtExpeditionCamp(actor, state.commandSerial)
    check(not changed and why == "fixture_step_cancel_pending" and B.resident(alive).duty
        and state.order == "base_duty" and calls[1] == "left_base_duty",
        "leaving duty keeps the existing order when step cleanup refuses")
    accepts = true
    check(SC.Commands.stayAtExpeditionCamp(actor, state.commandSerial) == true and not B.resident(alive).duty
        and state.order == "stay" and calls[2] == "left_base_duty", "leaving duty cancels the actor's steps")

    camp()
    local kind = "fixture.step:work"
    check(SC.CampJobs.define(kind, {
        owner = "WorkSteps",
        affinity = { generalist = 10 },
        pauseOnRelease = true,
        requirePauseOwner = true,
        roleLoss = { ["*"] = "cancel_assigned_release_leased" },
        cancel = { arg = "jobWorker", method = function(job, worker)
            check(job.type == kind and worker == alive, "the job settlement keeps the exact worker and kind")
            return SC.WorkSteps.cancelActor(actor, "job_cancelled")
        end },
    }) == true, "test job uses the existing settlement and lease hooks")
    local queued, job = B.enqueueJob({ type = kind })
    check(queued and B.claimJob(alive, function(candidate) return candidate == job end) == job,
        "the test job acquires an ordinary camp lease")
    accepts = false
    changed, why = B.assign(alive, "maintainer", true)
    check(changed == false and why == "fixture_step_cancel_pending" and job.reservedBy == alive
        and B.resident(alive).role == "generalist", "role loss waits for the old worker to settle its steps")
    accepts = true
    check(B.assign(alive, "maintainer", true) == true and not job.reservedBy and job.state == "pending",
        "role loss releases the lease after the steps stop")

    check(B.assign(alive, "generalist", true) == true
        and B.claimJob(alive, function(candidate) return candidate == job end) == job,
        "the same job may be leased again after a role change")
    accepts = false
    local cancelled
    cancelled, why = B.cancelJob(job.id)
    check(cancelled == false and why == "fixture_step_cancel_pending" and B.job(job.id) == job,
        "explicit job cancellation keeps the job when cleanup refuses")
    accepts = true
    check(B.cancelJob(job.id) == true and B.job(job.id) == nil and calls[#calls] == "job_cancelled",
        "explicit job cancellation releases the steps before removing the job")
    SC.WorkSteps = priorSteps
end
verifyWorkStepDuty()

SC_TEST_REPORT = "CAMP_RESIDENT_WORK_PASS checks=" .. checks
