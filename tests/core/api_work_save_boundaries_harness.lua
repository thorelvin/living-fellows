-- SPDX-License-Identifier: MIT
-- Real persistence, camp jobs, downtime and supervisor. The gameplay fixture
-- supplies actors and the native chair and animation acknowledgements.
local SC = LivingFellows
local F, API, Host = SC.TestFixture, SC.API, SC.ApiHost
local P, Life, Down, Steps = SC.Persistence, SC.BaseLife, SC.Downtime, SC.WorkSteps
local S, U = SC.ActionSupervisor, SC.GameplayUtil
local checks = 0
local function check(value, message)
    checks = checks + 1
    assert(value, "API work save check " .. checks .. ": " .. message)
end

SC.Registry.records = SC.Registry.snapshot
SC.State.active = true
local store = SC_TEST_SET_WORLD_STORE({})
assert(P.restore(F.player))
local room = {}
local function indoor(x, y)
    local square = F.cell:getGridSquare(x, y, 0)
    square.room, square.outside = room, false
    return square
end
local centre, seatSquare = indoor(2, 3), indoor(3, 3)
local chair = { square = seatSquare }
function chair:getName() return "Chair" end
function chair:getSquare() return self.square end
function chair:isFurnitureOccupied() return false end
seatSquare.objects[#seatSquare.objects + 1] = chair
SeatingManager = { getInstance = function()
    return { getTilePositionCount = function(_, value) return value == chair and 1 or 0 end }
end }
assert(Life.create(centre, "Work across saves"))

local function companion(id, y)
    local actor = F.actor(id, 2, y, {})
    F.registry[id] = { id = id, actor = actor, name = id, recruited = true, state = {}, runtime = {} }
    assert(Life.assign(id, "generalist", true))
    local cmd = SC.Commands.peek(actor)
    cmd.order, cmd.commandSerial, cmd.recruited = "base_duty", 1, true
    return actor
end
local worker = companion("sc-save-worker", 4)
local sitter = companion("sc-save-sitter", 3)
function sitter:getSitOnFurnitureObject() return self.seated and chair or nil end

local oldAccess, oldMove = U.directInteractionAccess, U.move
U.directInteractionAccess = function(actor, object, ...)
    if actor == sitter and object == chair then return true, {}, "arrived" end
    return oldAccess(actor, object, ...)
end
U.move = function(actor, mode, intent)
    if actor ~= sitter then return oldMove(actor, mode, intent) end
    if intent.action == "sit" then
        assert(intent.object == chair and S.isCurrent(intent.supervisorToken))
        sitter.seated, sitter.enteredAt = true, F.clock
        return true
    elseif intent.action == "api_work_hands" then
        assert(sitter.seated and S.isCurrent(intent.supervisorToken))
        local allowed, why = S.movementPermission(actor, intent.action, intent)
        if not allowed then return false, why end
        sitter.visual = { action = intent.action, owner = intent.supervisorToken }
        return true
    end
    return oldMove(actor, mode, intent)
end
SC.NativeActions = {}
SC.NativeActions.activityStatus = function() return "none" end
SC.NativeActions.seatingStatus = function(actor) return actor.seated and "furniture" or "standing" end
SC.NativeActions.furnitureStatus = function(actor)
    return actor.seated and "entered" or "entering", actor.enteredAt
end
SC.NativeActions.leaveSeating = function(actor)
    actor.exitRequested = true
    if actor.holdGetUp then return false, "standing_from_furniture" end
    actor.seated = nil
    return true
end
SC.NativeActions.visualToken = function(actor, action)
    local visual = actor.visual
    return visual and (action == nil or action == visual.action) and visual or nil
end
SC.NativeActions.visualStatus = function(actor) return actor.visual and "active" or "none" end
SC.NativeActions.visualStarted = function(actor, visual) return visual == actor.visual end
SC.NativeActions.visualCompleted = function() return false end
SC.NativeActions.cancelVisualOwned = function(actor, visual)
    if actor.visual == visual then actor.visual = nil end
    return true
end

local jobKind, activityKind = "example.save:patrol", "example.save:whittle"
local author = assert(API.addon({ id = "example.save", name = "Work save fixture", version = "1", api = "1.1" }))
local callbacks, jobEvents, activityEvents, tasks = {}, {}, {}, {}
assert(author.jobs.define({
    name = "patrol", label = "Patrol", affinity = { generalist = 25 }, plan = function() end,
    limit = 1, intervalMs = 30000, retryMs = 30000,
    finish = function(job, outcome) callbacks[#callbacks + 1] = { job.id, outcome } end,
}))
local duration = 120000
assert(author.downtime.define({
    name = "whittle", label = "Whittling", family = "habits", place = "seat", pose = "work_hands",
    durationMs = duration, cooldownMs = 900000,
    candidate = function(id) return id == sitter.id end,
    finish = function(id, outcome) callbacks[#callbacks + 1] = { id, outcome } end,
}))
assert(author.events.on("job.finished", function(event) jobEvents[#jobEvents + 1] = event end))
assert(author.events.on("activity.finished", function(event) activityEvents[#activityEvents + 1] = event end))
Host.bindCampWork(SC.CampJobs, Life, Steps)
Host.bindDowntime(Down)
assert(Host.seal())
SC.CampJobs.seal()
SC.DowntimeActivities.seal()
Host.startRuntime({
    lowestStockPriority = function() return 8 end,
    register = function(name, _, _, callback) tasks[name] = callback return true end,
    unregister = function(name) tasks[name] = nil return true end,
})

local function deliver()
    if tasks["api.events"] then tasks["api.events"](F.clock, 100) end
end
local function enqueue(steps)
    local ok, job = Life.enqueueJob({ type = jobKind, target = {
        x = 2, y = 3, z = 0, payload = {}, steps = steps, failures = 0,
    } })
    assert(ok, job)
    return job
end

local long = enqueue({ { "wait", 30000 }, { "wait", 30000 }, { "wait", 30000 }, { "wait", 30000 } })
local runtime = { snapshot = { indoors = true, threatCount = 0, immediateCount = 0 } }
local origin = F.clock
assert(SC.BaseWork.update(worker, nil, runtime))
local workerOwner = assert(S.current(worker))
for _ = 1, 6 do
    assert(Down.update(sitter, F.player, runtime))
    if sitter.visual then break end
    F.clock = F.clock + 10
end
local activityOwner = assert(S.current(sitter))
check(Steps.owns(worker, long.id) and workerOwner.owner == "api.work:example.save"
    and Steps.ownsAdopted(sitter) and sitter.visual and sitter.visual.owner == activityOwner,
    "genuine wait job and seated activity hold separate tokens")

local function ownsBoth()
    return S.current(worker) == workerOwner and Steps.owns(worker, long.id)
        and S.current(sitter) == activityOwner and Steps.ownsAdopted(sitter)
end
local function savedJob(document, id)
    local baseLife = assert(document.baseLife)
    for _, job in ipairs(baseLife.bases[baseLife.activeBaseId].jobs) do
        if job.id == id then return job end
    end
end

local scheduled, synchronous = 0, 0
sitter.holdGetUp = true
for elapsed = 250, 122000, 250 do
    F.clock = origin + elapsed
    if Life.job(long.id) then assert(SC.BaseWork.update(worker, nil, runtime)) end
    if not sitter.exitRequested then assert(Down.update(sitter, F.player, runtime)) end
    if elapsed % 30000 == 7500 then
        local prior = store.document
        local started, reason = P.requestScheduledSave(F.player)
        check(started and reason == "requested" and store.document == prior and ownsBoth(),
            "a scheduled request leaves both running owners current")
        local status, result
        for _ = 1, 100 do
            status, result = P.pulse()
            if status ~= "yielded" then break end
        end
        check(status == "complete" and result == store.document and store.document ~= prior
            and ownsBoth(), "a scheduled publication preserves both owners: " .. tostring(result))
        local captured = savedJob(result, long.id)
        check(captured and captured.state == "active" and #captured.target.steps == 4
            and captured.target.steps[1][2] == 30000,
            "the staged document stores the active job and complete step list")
        local savedCompanion = result.companions[sitter.id]
        check(savedCompanion and savedCompanion.downtime and savedCompanion.downtime.lastCompleted == nil,
            "an in-progress seat activity is not written as completed history")
        scheduled = scheduled + 1
    elseif elapsed == 60000 then
        local saved, result = P.save(F.player)
        check(saved and result == store.document and ownsBoth(),
            "a synchronous save preserves both running owners: " .. tostring(result))
        synchronous = synchronous + 1
    end
    if elapsed < duration then check(ownsBoth(), "each active tick keeps one exact owner") end
end
check(scheduled == 4 and synchronous == 1 and not Life.job(long.id) and workerOwner.phase == "completed",
    "the two-minute job finishes once across four scheduled pairs and one synchronous save")
check(sitter.exitRequested and sitter.seated and not sitter.visual and Steps.ownsAdopted(sitter)
    and S.current(sitter) == activityOwner, "the two-minute activity is getting up under its original token")
local beforeQuit = store.document
local saved, result = P.save(F.player)
check(saved and result == store.document and result ~= beforeQuit and sitter.seated
    and S.current(sitter) == activityOwner and Steps.ownsAdopted(sitter),
    "the quit-style synchronous save succeeds while native get-up is pending: " .. tostring(result))
sitter.holdGetUp = false
assert(Down.update(sitter, F.player, runtime))
deliver()
check(activityOwner.phase == "completed" and not Steps.hasActive() and not sitter.seated
    and #jobEvents == 1 and jobEvents[1].job == long.id and jobEvents[1].outcome == "completed"
    and #activityEvents == 1 and activityEvents[1].kind == activityKind
    and activityEvents[1].outcome == "completed" and #callbacks == 2
    and callbacks[1][2] == "completed" and callbacks[2][2] == "completed",
    "both long attempts finish once, without cancellation events")

local short = enqueue({ { "wait", 1000 } })
assert(SC.BaseWork.update(worker, nil, runtime))
local interrupted = assert(S.current(worker))
F.clock = F.clock + 600
assert(SC.BaseWork.update(worker, nil, runtime))
local captured, midJob = P.save(F.player)
check(captured and savedJob(midJob, short.id).state == "active" and Steps.owns(worker, short.id),
    "mid-job save captures an active job without releasing the original holder")
assert(P.restore(F.player))
local restored = Life.job(short.id)
check(restored and restored ~= short and restored.state == "pending" and restored.reservedBy == nil
    and restored.leaseUntil == 0 and #Life.active().jobs == 1 and #restored.target.steps == 1
    and restored.target.steps[1][1] == "wait" and restored.target.steps[1][2] == 1000
    and not Steps.hasActive() and interrupted.phase == "cancelled",
    "real restore settles the old runner and installs exactly one pending unheld job with its steps")
deliver()
check(#jobEvents == 2 and jobEvents[2].job == short.id and jobEvents[2].outcome == "cancelled",
    "the real restore interruption closes only the former attempt")
assert(SC.BaseWork.reset(worker))
-- The fixture retains the actor object as the post-load native companion.
assert(SC.BaseWork.update(worker, nil, runtime))
local newOwner = assert(S.current(worker))
F.clock = F.clock + 999
assert(SC.BaseWork.update(worker, nil, runtime))
check(newOwner ~= interrupted and Steps.owns(worker, restored.id) and S.current(worker) == newOwner,
    "the restored attempt spends a full first step, independent of time used before save")
F.clock = F.clock + 1
assert(SC.BaseWork.update(worker, nil, runtime))
deliver()
check(newOwner.phase == "completed" and not Life.job(restored.id) and not Steps.hasActive()
    and #jobEvents == 3 and jobEvents[3].job == restored.id and jobEvents[3].outcome == "completed"
    and #callbacks == 4 and callbacks[4][1] == restored.id and callbacks[4][2] == "completed",
    "the restored job runs to one completion")

SC_TEST_REPORT = "API_WORK_SAVE_BOUNDARIES_PASS checks=" .. checks
