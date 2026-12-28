-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local API, Host, Life, Steps = SC.API, SC.ApiHost, SC.BaseLife, SC.WorkSteps
local F = SC.TestFixture
local checks = 0
local function check(value, message)
    checks = checks + 1
    assert(value, message)
end

local workerId = "sc-api-job-worker"
local worker = F.actor(workerId, 2, 3, {})
F.registry[workerId] = worker
local workerCamp = { x = 2, y = 3, z = 0 }
SC.State.active = true
local originalCompanion = SC.GameplayUtil.isCompanion
SC.GameplayUtil.isCompanion = function(subject)
    return subject == worker or originalCompanion(subject)
end

local now, callPlan, extraPlans, failedPlans = 100000, true, true, 0
local available = { ["api.jobs"] = nil }
local delivered, planInputs, planMatches = {}, {}, {}
local nextPlanSteps
local plannable, broken = assert(API.addon({
    id = ".perimeter", name = "Perimeter fixture", version = "1", api = "1.0",
})), assert(API.addon({ id = "broken.plan", name = "Broken plan", version = "1", api = "1.0" }))
local function equalPlain(left, right)
    if type(left) ~= type(right) then return false end
    if type(left) ~= "table" then return left == right end
    if getmetatable(left) ~= nil or getmetatable(right) ~= nil then return false end
    for key, value in pairs(left) do
        if not equalPlain(value, right[key]) then return false end
    end
    for key in pairs(right) do
        if left[key] == nil then return false end
    end
    return true
end

local function finish(job, outcome)
    delivered[#delivered + 1] = { job = job, outcome = outcome }
end

local weights = { generalist = 25, guard = 9 }
local jobLabelKey, jobLocale = "UI_Test_PerimeterLabel", "EN"
SCBridge = SCBridge or {}
SCBridge.addonEnglishText = function(key)
    if key == jobLabelKey then return "walking the perimeter" end
end
SCBridge.addonLocaleText = function(key)
    if key ~= jobLabelKey then return nil end
    if jobLocale == "EN" then return "walking the perimeter" end
    if jobLocale == "PTBR" then return "andando pelo perimetro" end
end
local specification = {
    name = "perimeter-walk", label = { translate = jobLabelKey }, affinity = weights,
    intervalMs = 30000, retryMs = 30000, limit = 1, outdoor = true,
    plan = function(view)
        planInputs[#planInputs + 1] = view
        local queried = plannable.camp.get()
        planMatches[#planInputs] = view ~= queried and equalPlain(view, queried)
        view.center.x = -200
        view.areas[1].x1 = -200
        view.residents[1].role = "mutation"
        if not callPlan then return nil end
        return { target = { round = 1 }, steps = nextPlanSteps or { { "wait", 100 } } }
    end,
    finish = finish,
}
local function rejectShortJobTime(field)
    specification[field] = 29999
    local accepted, reason, path = plannable.jobs.define(specification)
    check(accepted == false and reason == "job_definition_invalid" and path == field,
        "job " .. field .. " refuses 29999 ms and names the exact field")
    specification[field] = 30000
end
rejectShortJobTime("intervalMs")
rejectShortJobTime("retryMs")
check(plannable.jobs.define(specification), "job accepts 30000 ms interval and retry after both refusals")
weights.generalist = 1
specification.label = "later mutation"
check(not plannable.jobs.define(specification), "duplicate kind before seal is refused")
for i = 1, 3 do
    assert(plannable.jobs.define({
        name = "cap" .. i, label = "keeping busy", affinity = { generalist = 1 },
        intervalMs = 30000, retryMs = i == 3 and 180000 or i == 1 and 30000 or nil,
        limit = 3, plan = function() return nil end,
    }))
end
assert(broken.jobs.define({
    name = "refusal", label = "keeping busy", affinity = { generalist = 1 },
    intervalMs = 30000, retryMs = 30000, limit = 1,
    plan = function()
        if extraPlans then failedPlans = failedPlans + 1 error("fixture planner fault") end
    end,
}))
check(not plannable.jobs.define({
    name = "bad-role", label = "keeping busy", affinity = { imaginary = 10 },
    intervalMs = 30000, retryMs = 30000, limit = 1, plan = function() end,
}), "invalid affinity is refused during collection")

check(plannable.camp.get() == nil, "an add-on cannot read camp facts before seal")
Host.bindCampWork(SC.CampJobs, Life, Steps)
assert(Host.seal())
check(plannable.isActive() and plannable.camp.get() == nil,
    "an active handle returns nil until the world has a camp")
assert(Life.create(workerCamp, "Job fixture"))
assert(Life.assign(workerId, "generalist", true))

do
    local offDutyId = "sc-api-job-off-duty"
    F.registry[offDutyId] = F.actor(offDutyId, 2, 3, {})
    assert(Life.assign(offDutyId, "guard", false))
    assert(Life.beginZone("area", { x = 7, y = 4, z = 0 }))
    local extraMarked, extra = Life.finishZone({ x = 8, y = 5, z = 0 }, "Extra area")
    assert(extraMarked)
    assert(Life.beginZone("rest", { x = 2, y = 3, z = 0 }))
    assert(Life.finishZone({ x = 3, y = 4, z = 0 }, "Rest zone"))
    local base = Life.active()
    local main = base.zones[1]
    local function rectangle(zone)
        return { x1 = zone.x1, y1 = zone.y1, x2 = zone.x2, y2 = zone.y2, z = zone.z }
    end
    local onDuty = { companion = workerId, role = "generalist", onDuty = true }
    local offDuty = { companion = offDutyId, role = "guard", onDuty = false }
    local previousHour = F.worldHour
    local allowAtNight = base.settings.workOutsideAtNight
    F.worldHour = 12
    local snapshot = assert(plannable.camp.get())
    local areas = equalPlain(snapshot.areas[1], rectangle(main)) and { rectangle(main), rectangle(extra) }
        or { rectangle(extra), rectangle(main) }
    local residents = equalPlain(snapshot.residents[1], onDuty) and { onDuty, offDuty } or { offDuty, onDuty }
    local expected = {
        id = base.id, active = true, center = { x = 2, y = 3, z = 0 },
        areas = areas, residents = residents, outdoorWorkAllowed = true,
    }
    check(equalPlain(snapshot, expected), "the exact plain snapshot describes the camp, only areas, and both residents")
    local another = plannable.camp.get()
    check(snapshot ~= another and snapshot.center ~= another.center
        and snapshot.areas[1] ~= another.areas[1] and snapshot.residents[1] ~= another.residents[1],
        "each camp read allocates fresh nested facts")
    snapshot.id, snapshot.center.x = "changed", -100
    snapshot.areas[1].x1, snapshot.residents[1].role = -100, "changed"
    check(equalPlain(another, expected) and equalPlain(plannable.camp.get(), expected),
        "mutating any view cannot change an earlier view or saved camp facts")
    SC.State.active = false
    check(plannable.camp.get() == nil, "a bound handle is inert when the game is inactive")
    SC.State.active = true
    assert(Life.setDuty(offDutyId, true))
    local afterDuty = plannable.camp.get()
    local function offDutyResident(view)
        for _, resident in ipairs(view.residents) do
            if resident.companion == offDutyId then return resident end
        end
    end
    check(offDutyResident(afterDuty).onDuty == true and offDutyResident(another).onDuty == false,
        "fresh facts reflect duty changes without mutating their earlier copies")
    assert(Life.setDuty(offDutyId, false))

    F.worldHour = 22
    assert(Life.setPolicy("workOutsideAtNight", false))
    check(plannable.camp.get().outdoorWorkAllowed == false, "camp facts respect the outdoor night restriction")
    assert(Life.setPolicy("workOutsideAtNight", true))
    check(plannable.camp.get().outdoorWorkAllowed == true, "night work policy is reflected without caching")
    assert(Life.setPolicy("workOutsideAtNight", allowAtNight))
    F.worldHour = previousHour
end

SC.CampJobs.seal()
assert(SC.CampJobs.isSealed())
check(SC.CampJobs.label(".perimeter:perimeter-walk") == "walking the perimeter"
    and SC.CampJobs.definition(".perimeter:perimeter-walk").affinity.generalist == 25,
    "seal uses copied affinity and approved label and preserves punctuation namespaces")
jobLocale = "PTBR"
check(SC.CampJobs.label(".perimeter:perimeter-walk") == "andando pelo perimetro"
    and SC.CampJobs.isAddonKind(".perimeter:perimeter-walk"),
    "job labels resolve on read without changing camp job identity")
jobLocale = "RU"
check(SC.CampJobs.label(".perimeter:perimeter-walk") == "walking the perimeter",
    "a missing locale keeps the English label for the same bound job")
local late, why = plannable.jobs.define(specification)
check(not late and why == "api_sealed", "definitions close before world restoration")

local schedule = {
    lowestStockPriority = function() return 20 end,
    register = function(name, _, priority, callback, options)
        assert(options.lane == "background" and priority == 19)
        available[name] = callback
        return true
    end,
    unregister = function(name) available[name] = nil return true end,
}
local nowMs, metricCost = 0, {}
Host.startRuntime(schedule, {
    preciseNowMs = function()
        nowMs = nowMs + 2
        return nowMs
    end,
    startSystemMinuteRates = function() end,
    record = function(system, _, ms)
        assert(string.sub(system, 1, 9) == "api.jobs.")
        metricCost[system] = (metricCost[system] or 0) + ms
    end,
    systemMinuteRate = function(system) return (metricCost[system] or 0) / 2 end,
})
local function planOnce()
    assert(available["api.jobs"])(now, 100)
end
local function deliver()
    assert(available["api.events"])(now, 100)
end

local function rawJob(kind, work)
    return { type = kind, target = {
        x = 2, y = 3, z = 0, payload = { count = 16 }, steps = work, failures = 0,
    } }
end
local competitorOkay, competitor = Life.enqueueJob(rawJob(".perimeter:cap1", { { "wait", 100 } }))
assert(competitorOkay)
for _ = 1, 5 do planOnce() end
check(#Life.active().jobs == 2 and #planInputs == 1, "planning enqueues one exact kind in a background slice")
local workReport = {}
Host.appendSupportSummary(workReport)
check(metricCost["api.jobs..perimeter"] == 8 and string.find(table.concat(workReport, "\n"),
    "API work .perimeter: 4 jobs, 0 activities, plan 4.000 ms/game minute", 1, true),
    "jobs-only add-ons report bound jobs and planner cost over two game minutes")
local afterPlan = plannable.camp.get()
check(planMatches[1] and planInputs[1].center.x == -200 and afterPlan.center.x == workerCamp.x
    and afterPlan.areas[1].x1 ~= -200 and afterPlan.residents[1].role ~= "mutation",
    "plan receives the same detached facts as camp.get and can freely mutate its copy")
local job = Life.active().jobs[2]
check(job.type == ".perimeter:perimeter-walk" and job.target.steps[1][1] == "wait",
    "the admitted job owns a durable plain work-step list")
SC_TEST_CLOCK = 100000
local runtime = {}
check(SC.BaseWork.update(worker, nil, runtime)
    and Steps.owns(worker, job.id) and SC.BaseWork.ownsWorkSteps(worker, job.id)
    and not SC.BaseWork.ownsWorkSteps(worker, "job:wrong"), "ordinary worker ranking claims and advances only its own job")
check(#delivered == 0 and Life.job(job.id).reservedBy == workerId, "finish does not run before settlement")
SC_TEST_CLOCK = SC_TEST_CLOCK + 100
check(SC.BaseWork.update(worker, nil, runtime)
    and Life.job(job.id) == nil and not Steps.owns(worker, job.id) and #delivered == 0,
    "completed steps clear the lease and queue finish only after normal completion")
deliver()
check(#delivered == 1 and delivered[1].outcome == "completed"
    and delivered[1].job.kind == job.type and delivered[1].job.target.round == 1
    and delivered[1].job.companion == workerId, "deferred callback sees the exact plain job result")
check(Life.job(competitor.id) == competitor and competitor.reservedBy == nil,
    "the higher affinity beat an earlier available job at the same priority")
assert(Life.cancelJob(competitor.id))

callPlan = false
for _ = 1, 6 do
    now = now + 30000
    for _ = 1, 5 do planOnce() end
end
check(failedPlans == 5 and Host.disabledReason(Host.ordered()[2], "jobs") == "callback_errors",
    "only five planner errors run before that add-on's job surface is disabled")
workReport = {}
Host.appendSupportSummary(workReport)
check(string.find(table.concat(workReport, "\n"),
    "API add-on broken.plan 1: bound, jobs disabled (callback_errors)", 1, true),
    "support reports disabled jobs for the affected add-on")
check(#planInputs > 1 and planInputs[1] ~= planInputs[2] and planMatches[2],
    "the planner receives fresh camp facts on subsequent attempts")
extraPlans = false

local oldMove = SC.GameplayUtil.move
SC.GameplayUtil.move = function(subject, mode, intent)
    if subject == worker and intent.action == "api_work_hands" then return false, "fixture_pose_refused" end
    return oldMove(subject, mode, intent)
end
local queuedFailure, testFailure = Life.enqueueJob(rawJob(".perimeter:perimeter-walk",
    { { "pose", "work_hands", 200 } }))
assert(queuedFailure)
for failure = 1, 3 do
    check(SC.BaseWork.update(worker, nil, runtime), "worker settles the exact failed pose attempt")
    if failure < 3 then
        check(Life.job(testFailure.id) == testFailure and testFailure.state == "blocked"
            and testFailure.target.failures == failure and testFailure.retryAt == SC_TEST_CLOCK + 30000
            and testFailure.blocker == "native_actions_unavailable",
            "failed execution leaves the configured retry delay and counts the failure once: " .. tostring(testFailure.blocker))
        check(#delivered == 1, "intermediate retries do not send a terminal finish")
        SC_TEST_CLOCK = testFailure.retryAt + 1
    end
end
check(Life.job(testFailure.id) == nil and #delivered == 1, "the third consecutive failure removes the job")
deliver()
check(#delivered == 2 and delivered[2].outcome == "failed" and delivered[2].job.companion == workerId,
    "the removed job reports exactly one failed outcome through deferred delivery")
SC.GameplayUtil.move = oldMove

do
    local queued, before = Life.enqueueJob(rawJob(".perimeter:perimeter-walk", { { "wait", 100 } }))
    assert(queued)
    before.target.failures = 1
    local attempts = assert(SC_TEST_CAPTURED_LOCALS.SCApiJobs.attempts)
    check(SC.BaseWork.update(worker, nil, runtime) and Steps.owns(worker, before.id)
        and attempts[before] and attempts[before].actor == worker and attempts[before].handle,
        "a claimed saved job has an exact running attempt before the save boundary")
    local savedCamp = assert(Life.export())
    assert(Steps.cancelAll("world_restore"))
    check(attempts[before] and attempts[before].cancelled
        and attempts[before].actor == nil and attempts[before].handle == nil
        and before.target.failures == 0,
        "a confirmed interruption drops native references and resets the failure streak")
    assert(Life.restore(savedCamp))
    local reset = true
    for _ in pairs(attempts) do reset = false break end
    check(reset, "camp restore discards the former row's runtime attempt")
    assert(SC.BaseWork.reset(worker))
    local restored = Life.job(before.id)
    check(restored and restored ~= before and not Steps.owns(worker, before.id) and #delivered == 2,
        "restore replaces the job row and leaves the old attempt's finish queued")
    deliver()
    check(#delivered == 3 and delivered[3].outcome == "cancelled"
        and delivered[3].job.id == before.id, "the old job's interrupted attempt delivers a single cancellation")
    check(SC.BaseWork.update(worker, nil, runtime) and Steps.owns(worker, restored.id),
        "the restored row starts a fresh attempt despite keeping the same job ID")
    SC_TEST_CLOCK = SC_TEST_CLOCK + 100
    assert(SC.BaseWork.update(worker, nil, runtime))
    deliver()
    check(#delivered == 4 and delivered[4].outcome == "completed" and Life.job(restored.id) == nil,
        "the fresh attempt finishes once without inheriting the discarded attempt")
end

do
    local queued, interrupted = Life.enqueueJob(rawJob(".perimeter:perimeter-walk",
        { { "wait", 1 }, { "pose", "work_hands", 200 } }))
    assert(queued)
    SC.GameplayUtil.move = function(subject, mode, intent)
        if subject == worker and intent.action == "api_work_hands" then return false, "fixture_pose_refused" end
        return oldMove(subject, mode, intent)
    end
    local function reachFailure()
        assert(SC.BaseWork.update(worker, nil, runtime))
        SC_TEST_CLOCK = SC_TEST_CLOCK + 1
        assert(SC.BaseWork.update(worker, nil, runtime))
        assert(SC.BaseWork.update(worker, nil, runtime))
    end
    for failure = 1, 2 do
        reachFailure()
        check(interrupted.state == "blocked" and interrupted.target.failures == failure,
            "consecutive failures build the add-on retry streak")
        SC_TEST_CLOCK = interrupted.retryAt + 1
    end
    assert(SC.BaseWork.update(worker, nil, runtime) and Steps.owns(worker, interrupted.id))
    local deliveries = #delivered
    check(Life.setDuty(workerId, false) and interrupted.state == "pending"
        and interrupted.target.failures == 0 and #delivered == deliveries,
        "successful duty cancellation resets the failure streak before deferred delivery")
    assert(Life.setDuty(workerId, true))
    reachFailure()
    check(Life.job(interrupted.id) == interrupted and interrupted.state == "blocked"
        and interrupted.target.failures == 1,
        "one failure after an interruption cannot drop the job")
    deliver()
    check(#delivered == deliveries + 1 and delivered[#delivered].outcome == "cancelled"
        and delivered[#delivered].job.id == interrupted.id,
        "the interrupted attempt fires exactly one cancellation")
    assert(Life.cancelJob(interrupted.id))
    SC.GameplayUtil.move = oldMove
end

local span = {}
for i = 1, 16 do span[i] = { "moveTo", x = 2 + i / 16, y = 3, z = 0 } end
local admitted, saved = Life.enqueueJob(rawJob(".perimeter:perimeter-walk", span))
check(admitted and #saved.target.steps == 16, "the maximum sixteen move steps fit ordinary admission")
local allowed, refusal = Life.enqueueJob(rawJob(saved.type, span))
check(not allowed and refusal == "job_limit_reached", "the same-kind open cap is enforced at enqueue")
local document = Life.export()
check(Life.restore(document) and #Life.job(saved.id).target.steps == 16,
    "the full step list and plain target survive the real camp save adapter")
check(Life.job(saved.id).target.payload.count == 16 and Life.job(saved.id).target.steps[16].x == 3,
    "the exact saved endpoint and add-on payload survive the round trip")
SC.CampJobs.types[saved.type] = nil
check(Life.restore(document) and Life.job(saved.id) == nil,
    "the exact previously saved namespaced job settles when its add-on type is unavailable")
SC.CampJobs.types[saved.type] = true

local outside, outsideReason = Life.enqueueJob(rawJob(".perimeter:perimeter-walk",
    { { "moveTo", x = 500, y = 500, z = 0 } }))
check(not outside and outsideReason == "work_target_unavailable", "an add-on cannot enqueue movement outside camp work reach")
do
    local indoors = F.cell:getGridSquare(5, 3, 0)
    local outdoors = F.cell:getGridSquare(6, 3, 0)
    local startingSquare = worker.square
    startingSquare.outside, indoors.outside, outdoors.outside = false, false, true
    Life.active().settings.workOutsideAtNight = false
    local watch, oldWatch = false, SC.BaseWatch
    SC.BaseWatch = {
        isLeader = function(subject) return watch and subject == worker end,
        isLeaderId = function(id) return watch and id == workerId end,
    }
    local function waypoint(x)
        return { "moveTo", x = x, y = 3, z = 0 }
    end
    local queuedMixed, mixed = Life.enqueueJob(rawJob(".perimeter:cap1", { waypoint(5), waypoint(6) }))
    assert(queuedMixed)
    check(Life.claimJob(workerId) == mixed, "an outdoor route without an outdoor declaration remains eligible by day")
    assert(Life.releaseJob(mixed.id, workerId))
    F.worldHour = 22
    check(Life.claimJob(workerId) == nil and mixed.reservedBy == nil,
        "a later outdoor waypoint cannot hide behind the indoor anchor at night")
    F.worldHour, watch = 12, true
    check(Life.claimJob(workerId) == nil and mixed.reservedBy == nil,
        "a later outdoor waypoint cannot draw the Base Watch leader outside")
    local originalGridSquare = F.cell.getGridSquare
    F.cell.getGridSquare = function(cell, x, y, z)
        if x == 6 and y == 3 and z == 0 then return nil end
        return originalGridSquare(cell, x, y, z)
    end
    check(Life.claimJob(workerId) == nil, "Base Watch fails closed when a later waypoint is unloaded")
    F.worldHour, watch = 22, false
    check(Life.claimJob(workerId) == nil, "night work also fails closed when a later waypoint is unloaded")
    F.worldHour = 12
    check(Life.claimJob(workerId) == mixed, "an unloaded waypoint stays queueable without indoor restrictions")
    F.cell.getGridSquare = originalGridSquare
    assert(Life.cancelJob(mixed.id))

    local request, peek, cancel = SC.Navigation.requestAny, SC.Navigation.peek, SC.Navigation.cancel
    local routes, route, refuseRoute, releases = {}, nil, false, 0
    SC.Navigation.requestAny = function(subject, targets, _, intent)
        assert(subject == worker)
        if not intent.supervisorToken then return true, "shelter" end
        check(targets[1] == indoors, "an add-on route is aimed at the exact known indoor waypoint")
        routes[#routes + 1] = Life.admitsWork(outdoors, intent)
        route = { actionTokenSerial = intent.supervisorToken.serial }
        return true
    end
    SC.Navigation.peek = function(subject)
        assert(subject == worker)
        return route
    end
    SC.Navigation.cancel = function(subject, reason)
        assert(subject == worker)
        if refuseRoute then return false, "fixture_route_refused" end
        releases = releases + 1
        route = nil
        return true, reason
    end
    local queuedIndoor, indoorJob = Life.enqueueJob(rawJob(".perimeter:cap1", { waypoint(5) }))
    assert(queuedIndoor)
    check(SC.BaseWork.update(worker, nil, runtime) and #routes == 1 and routes[1] == true,
        "daytime routes use normal camp work reach")
    F.worldHour, refuseRoute = 22, true
    F.clock = F.clock + 250
    check(SC.BaseWork.update(worker, nil, runtime) and #routes == 1 and releases == 0
        and Steps.owns(worker, indoorJob.id), "tightening waits for confirmed release of the old route")
    refuseRoute = false
    check(SC.BaseWork.update(worker, nil, runtime) and #routes == 2 and routes[2] == false and releases == 1
        and Steps.owns(worker, indoorJob.id), "nighttime replans the exact route without outdoor waypoints")
    F.worldHour = 12
    check(SC.BaseWork.update(worker, nil, runtime) and #routes == 3 and routes[3] == true and releases == 2,
        "lifting the restriction restores ordinary work reach")
    watch = true
    check(SC.BaseWork.update(worker, nil, runtime) and #routes == 4 and routes[4] == false and releases == 3,
        "new Base Watch leadership also tightens the active route")
    worker.square = outdoors
    check(Life.outdoorJob(indoorJob), "the restricted job accounts for its worker already outside")
    SC.BaseWork.update(worker, nil, runtime)
    check(#routes == 4 and releases == 4
        and not Steps.owns(worker, indoorJob.id) and indoorJob.reservedBy == nil,
        "a restricted worker already outside releases the job before returning to shelter")
    worker.square, watch = startingSquare, false

    check(SC.BaseWork.update(worker, nil, runtime) and Steps.owns(worker, indoorJob.id),
        "the released job can be claimed again in normal conditions")
    refuseRoute = true
    local assignedRole, roleReason = Life.assign(workerId, "builder", true)
    check(not assignedRole and roleReason == "fixture_route_refused"
        and Life.resident(workerId).role == "generalist" and indoorJob.reservedBy == workerId
        and Steps.owns(worker, indoorJob.id), "role changes preserve the exact job while release refuses")
    local removedDuty, dutyReason = Life.setDuty(workerId, false)
    check(not removedDuty and dutyReason == "fixture_route_refused"
        and Life.resident(workerId).duty and indoorJob.reservedBy == workerId
        and Steps.owns(worker, indoorJob.id), "duty changes also preserve the resident and its exact job")
    refuseRoute = false
    check(Life.setDuty(workerId, false) and not Life.resident(workerId).duty
        and indoorJob.reservedBy == nil and not Steps.owns(worker, indoorJob.id),
        "confirmed release leaves the camp job queued and the worker off duty")
    assert(Life.assign(workerId, "generalist", true))
    assert(Life.cancelJob(indoorJob.id))
    SC.Navigation.requestAny, SC.Navigation.peek, SC.Navigation.cancel = request, peek, cancel
    SC.BaseWatch = oldWatch
end

do
    local kind = ".perimeter:perimeter-walk"
    local function planSteps(candidate)
        callPlan, nextPlanSteps = true, candidate
        now = now + 30000
        for _ = 1, 5 do planOnce() end
        for _, row in ipairs(Life.active().jobs) do
            if row.type == kind then return row end
        end
    end
    check(not planSteps({ { "moveTo", x = 5, y = 3, z = 0 } }),
        "the public planner does not accept the old movement token")
    local publicSteps = { { "move_to", x = 5, y = 3, z = 0 }, { "wait", 100 } }
    local admittedMove = planSteps(publicSteps)
    check(admittedMove and #admittedMove.target.steps == 2 and admittedMove.target.x == 5
        and admittedMove.target.steps[1][1] == "moveTo" and publicSteps[1][1] == "move_to",
        "the public move_to plan is copied to the established saved token and route point")
    local originalId = admittedMove.id
    assert(Life.restore(assert(Life.export())))
    local restoredMove = Life.job(originalId)
    check(restoredMove and restoredMove.target.steps[1][1] == "moveTo" and restoredMove.target.x == 5,
        "the movement plan uses the existing token after a camp save round trip")
    assert(Life.cancelJob(originalId))
    local emoting = planSteps({ { "emote", "wavehi" }, { "wait", 100 } })
    check(emoting and emoting.target.steps[1][1] == "emote" and emoting.target.steps[1][2] == "wavehi",
        "an add-on's plan keeps its emote step")
    assert(Life.cancelJob(emoting.id))
    nextPlanSteps, callPlan = nil, false

    local malformed = rawJob(kind, { { "wait", 100 } })
    malformed.target.payload = false
    local okay, reason = Life.enqueueJob(malformed)
    check(not okay and reason == "job_plan_target_invalid", "the saved-shaped admission reports a malformed payload")
    okay, reason = Life.enqueueJob(rawJob(kind, { { "pose", "unregistered", 100 } }))
    check(not okay and reason == "pose_not_found", "a missing pose has its own admission refusal")
    okay, reason = Life.enqueueJob(rawJob(kind, { [17] = { "wait", 100 } }))
    check(not okay and reason == "work_steps_limit_reached", "the admission reports the exact step-count limit")
end

do
    local accepted, job = Life.enqueueJob(rawJob(".perimeter:cap2", { { "pose", "work_hands", 200 } }))
    check(accepted, "a job definition can omit retryMs")
    SC.GameplayUtil.move = function(subject, mode, intent)
        if subject == worker and intent.action == "api_work_hands" then return false, "fixture_pose_refused" end
        return oldMove(subject, mode, intent)
    end
    for failure = 1, 3 do
        assert(SC.BaseWork.update(worker, nil, runtime))
        if failure < 3 then
            check(job.state == "blocked" and job.target.failures == failure
                and job.retryAt == SC_TEST_CLOCK + failure * 60000,
                "omitted retryMs uses the camp schedule on failure " .. failure)
            SC_TEST_CLOCK = job.retryAt + 1
        else
            check(Life.job(job.id) == nil, "the third failure still ends an add-on job without retryMs")
        end
    end
    SC.GameplayUtil.move = oldMove

    local ok, fixed = Life.enqueueJob(rawJob(".perimeter:cap3", { { "wait", 100 } }))
    assert(ok and Life.blockJob(fixed.id, nil, "worker_exhausted"))
    local deadline = SC_TEST_CLOCK + 180000
    check(fixed.retryAt == deadline, "explicit retryMs takes precedence over a prerequisite check")
    assert(Life.restore(assert(Life.export())))
    check(Life.job(fixed.id).retryAt == deadline, "restoring an add-on job keeps its explicit deadline")
    assert(Life.cancelJob(fixed.id))

    local _, ordinary = Life.enqueueJob(rawJob(".perimeter:cap2", { { "wait", 100 } }))
    local _, timed = Life.enqueueJob(rawJob(".perimeter:cap3", { { "wait", 100 } }))
    assert(Life.blockJob(ordinary.id, nil, "no_path"))
    assert(Life.blockJob(timed.id, nil, "no_path"))
    assert(ordinary.retryAt > SC_TEST_CLOCK and Life.noteWorkAccessChanged(workerCamp))
    check(ordinary.retryAt == SC_TEST_CLOCK and timed.retryAt == deadline,
        "restored access wakes only the job with no explicit retryMs")
    assert(Life.cancelJob(ordinary.id))
    assert(Life.cancelJob(timed.id))
end

for index = 1, 8 do
    local kind = ".perimeter:cap" .. math.floor((index - 1) / 3 + 1)
    check(Life.enqueueJob(rawJob(kind, { { "wait", 10 } })), "an open job counts toward the add-on cap")
end
local ninth, capReason = Life.enqueueJob(rawJob(".perimeter:cap3", { { "wait", 10 } }))
check(not ninth and capReason == "job_limit_reached", "the add-on cap stops a ninth open job across kinds")
SC_TEST_REPORT = "API_JOBS_PASS checks=" .. checks
