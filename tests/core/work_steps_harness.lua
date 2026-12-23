-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local Steps, Supervisor = SC.WorkSteps, SC.ActionSupervisor
local checks = 0
local function check(value, detail)
    checks = checks + 1
    assert(value, detail)
end

local function actor()
    return { id = "sc-work-steps", x = 100, y = 100, z = 0, dx = 1, dy = 0 }
end

local campOpen = true
local dispatches = 0
local speechCalls = 0
SC.BaseLife = {
    withinWorkReach = function(point) return campOpen and point.x <= 115 end,
}
SC.GameplayUtil = {
    nowMs = function() return SC_TEST_CLOCK end,
    isCompanion = function(subject) return subject.companion ~= false end,
    isDead = function(subject) return subject.dead == true end,
    position = function(subject) return subject.x, subject.y, subject.z end,
    gridSquare = function(x, y, z) return { x = x, y = y, z = z } end,
    arrived = function(subject, point, policy)
        local dx, dy = subject.x - point.x, subject.y - point.y
        return subject.z == point.z and dx * dx + dy * dy <= policy.distance * policy.distance
    end,
    call = function(subject, method)
        if method == "getForwardDirectionX" then return subject.dx, true end
        if method == "getForwardDirectionY" then return subject.dy, true end
    end,
    move = function(subject, _, intent)
        assert(Supervisor.isCurrent(intent.supervisorToken))
        assert(Supervisor.movementPermission(subject, intent.action, intent))
        dispatches = dispatches + 1
        if intent.action == "room_sweep" then
            local side = intent.sweepSide == "left" and 1 or -1
            subject.dx, subject.dy = -intent.sweepForwardY * side, intent.sweepForwardX * side
        elseif intent.action == "hand_signal" then
            -- A hand signal is no timed visual; it only plays the emote.
            subject.emotes = (subject.emotes or 0) + 1
            subject.emote = intent.emote
            return subject.refuseEmote ~= true, "fixture_emote"
        else
            subject.visual = { name = intent.action, duration = intent.durationMs }
            if subject.admitVisual == false then return false, "native_enqueue_rejected" end
        end
        return true
    end,
}
SC.Navigation = {
    peek = function(subject) return subject.route end,
    requestAny = function(subject, targets, mode, intent)
        assert(Supervisor.isCurrent(intent.supervisorToken)
            and Supervisor.movementPermission(subject, intent.action, intent))
        assert(intent.workCampOnly and intent.workReach and mode == "walk" and #targets == 1)
        subject.route = { actionTokenSerial = intent.supervisorToken.serial }
        subject.moving = true
        dispatches = dispatches + 1
        return true, "path_pending"
    end,
    cancel = function(subject)
        if subject.finishLadder then return true, "ladder_finishing" end
        subject.route, subject.moving = nil, nil
        return true
    end,
}
SC.NativeActions = {
    activityStatus = function() return "none" end,
    visualToken = function(subject, name)
        local visual = subject.visual
        return visual and (not name or visual.name == name) and visual or nil
    end,
    visualCompleted = function(subject, visual, name)
        return visual == subject.visual and visual.name == name and visual.completed == true
    end,
    visualStarted = function(subject, visual, name)
        return visual == subject.visual and visual.name == name and visual.started == true
    end,
    visualStatus = function(subject) return subject.visual and "active" or "none" end,
    cancelVisualOwned = function(subject, visual)
        if subject.visual ~= visual then return true end
        if subject.holdVisual then return false, "visual_still_queued" end
        subject.visual = nil
        return true
    end,
}
assert(Steps.bindSpeech(function(owner, subject, topic)
    check(owner == "example.perimeter" and subject.id == "sc-work-steps"
        and topic == "example.perimeter:all_clear", "say keeps the trusted LF speech route")
    speechCalls = speechCalls + 1
    return false, "speech_budget"
end))

local owner = "example.perimeter"
local journey = { { "moveTo", x = 106, y = 100, z = 0 }, { "pose", "search", 2000 },
    { "wait", 300 }, { "say", "example.perimeter:all_clear" } }
local walker = actor()
local status, reason, run = Steps.run(walker, "job:1", journey, owner)
check(status == "running" and Steps.owns(walker) and walker.moving and run.index == 1,
    "first update starts one supervised route")
local token = run.token
check(token.owner == "api.work:example.perimeter", "supervisor label preserves the add-on id")
journey[2][2] = "not_registered"
walker.x = 104.55
check(Steps.run(walker, "job:1", journey, owner) == "running"
    and run.index == 2 and walker.route == nil and not walker.moving and walker.visual == nil,
    "arrival within 1.5 metres stops the route and advances only the current step")
check(Steps.run(walker, "job:1", journey, owner) == "running"
    and walker.visual.name == "api_work_search" and run.token == token,
    "admission copies the plain steps and reuses the one token")
walker.visual.completed = true
check(Steps.run(walker, "job:1", journey, owner) == "running"
    and run.index == 3 and not walker.visual and run.token == token,
    "exact completed native visual is released before the wait")
local beforeWait = dispatches
check(Steps.run(walker, "job:1", journey, owner) == "running", "wait retains its own phase")
SC_TEST_CLOCK = SC_TEST_CLOCK + 299
check(Steps.run(walker, "job:1", journey, owner) == "running"
    and run.index == 3 and dispatches == beforeWait, "wait schedules no native work")
SC_TEST_CLOCK = SC_TEST_CLOCK + 1
check(Steps.run(walker, "job:1", journey, owner) == "running" and run.index == 4,
    "wait expires without advancing the next step on the same update")
check(Steps.run(walker, "job:1", journey, owner) == "completed"
    and Steps.status(run) == "completed" and speechCalls == 1 and not Steps.hasActive()
    and Supervisor.peekOwner(walker) == nil, "a refused line still completes the job and releases the token")

check(Steps.copy({ { "say", ".example:all_clear" }, { "say", "-example:all_clear" } }),
    "say admits the same punctuation-led add-on namespaces as the voice API")

local longOwner = string.rep("a", 48)
local sleepy = actor()
status, reason, run = Steps.run(sleepy, "job:long", { { "wait", 100 } }, longOwner)
check(status == "running" and Supervisor.peekOwner(sleepy) == "api.work:" .. longOwner,
    "the full maximum-length add-on id is present in native ownership")
check(Steps.cancelActor(sleepy, "job_cancelled") and Steps.status(run) == "cancelled"
    and Supervisor.peekOwner(sleepy) == nil and not Steps.hasActive(), "explicit cancellation releases its token")

local mover = { { "moveTo", x = 106, y = 100, z = 0 } }

do
    local subject = actor()
    status, reason, run = Steps.run(subject, "job:move_timeout", mover, owner)
    assert(status == "running" and subject.moving)
    SC_TEST_CLOCK = SC_TEST_CLOCK + 59900
    check(Steps.run(subject, "job:move_timeout", mover, owner) == "running"
        and Supervisor.isCurrent(run.token), "an unarrived route still owns the mover at 59.9 seconds")
    SC_TEST_CLOCK = SC_TEST_CLOCK + 100
    status, reason = Steps.run(subject, "job:move_timeout", mover, owner)
    check(status == "failed" and reason == "work_step_move_timeout"
        and not subject.route and not Steps.owns(subject) and not Supervisor.isCurrent(run.token),
        "an unarrived route fails and releases the exact owner at 60 seconds")
end
for _, cause in ipairs({ "worker_retired", "role_changed", "off_duty", "camp_abandoned",
    "restore_boundary", "base_job_released", "death roster cleanup", "explicit actor removal" }) do
    local subject = actor()
    status, reason, run = Steps.run(subject, cause, mover, owner)
    assert(status == "running" and subject.moving)
    if cause == "death roster cleanup" or cause == "explicit actor removal" then
        assert(Supervisor.releaseActor(subject, cause))
    elseif cause == "camp_abandoned" or cause == "restore_boundary" then
        assert(Steps.cancelAll(cause))
    else
        assert(Steps.cancelActor(subject, cause))
    end
    status, reason = Steps.status(run)
    check(status == "cancelled" and reason == cause and not subject.moving and not subject.route
        and not Supervisor.peekOwner(subject) and not Steps.hasActive(), cause .. " releases the exact route and owner")
end

for _, cause in ipairs({ "combat", "vehicle_boarding" }) do
    local subject = actor()
    status, reason, run = Steps.run(subject, cause, mover, owner)
    assert(status == "running")
    local nextOwner = assert(Supervisor.begin(subject, {
        owner = cause, action = "interrupt", priority = Supervisor.Priority.TRAVEL,
    }))
    check(Steps.status(run) == "cancelled" and not subject.moving and not subject.route
        and Supervisor.isCurrent(nextOwner) and not Steps.hasActive(), cause .. " takes over after exact cancellation")
    check(Steps.run(subject, "job:after", mover, owner) == "failed"
        and Supervisor.isCurrent(nextOwner), "a busy actor keeps its current owner")
    assert(Supervisor.complete(nextOwner))
end

do
    local subject = actor()
    status, reason, run = Steps.run(subject, "job:old", mover, owner)
    assert(status == "running")
    subject.route = { actionTokenSerial = run.token.serial + 1 }
    check(Steps.cancelActor(subject, "replaced") and subject.route and subject.moving,
        "old work must never stop another owner's route")
end

do
    local subject = actor()
    local look = { { "pose", "look_around", 1000 } }
    status, reason, run = Steps.run(subject, "look", look, owner)
    check(status == "running" and subject.dy == 1, "look around starts a native-facing request left")
    SC_TEST_CLOCK = SC_TEST_CLOCK + 500
    check(Steps.run(subject, "look", look, owner) == "running" and subject.dy == -1,
        "look around verifies left and requests the other side")
    SC_TEST_CLOCK = SC_TEST_CLOCK + 500
    check(Steps.run(subject, "look", look, owner) == "completed" and not Steps.owns(subject),
        "facing both sides finishes without a native item action")
end

do
    local subject = actor()
    local pose = { { "pose", "work_hands", 3000 } }
    status, reason, run = Steps.run(subject, "pose", pose, owner)
    check(status == "running" and subject.visual.name == "api_work_hands", "pose is a native visual intent")
    subject.holdVisual = true
    check(not Steps.cancelActor(subject, "native_busy") and Steps.owns(subject),
        "an unconfirmed native rollback keeps exact ownership for retry")
    subject.holdVisual = nil
    check(Steps.cancelActor(subject, "pose_interrupted") and not subject.visual
        and Steps.status(run) == "cancelled", "confirmed rollback clears the animation and token")
end

do
    local subject = actor()
    local pose = { { "pose", "read", 20 } }
    status, reason, run = Steps.run(subject, "timeout", pose, owner)
    assert(status == "running")
    SC_TEST_CLOCK = SC_TEST_CLOCK + 20
    status, reason = Steps.run(subject, "timeout", pose, owner)
    check(status == "failed" and reason == "work_step_pose_timeout" and not subject.visual
        and not Supervisor.peekOwner(subject), "visual duration is a bounded hard timeout")
    local started = actor()
    status, reason = Steps.run(started, "pose-deadline", pose, owner)
    assert(status == "running")
    started.visual.started = true
    SC_TEST_CLOCK = SC_TEST_CLOCK + 20
    check(Steps.run(started, "pose-deadline", pose, owner) == "completed" and not started.visual,
        "a verified playing visual is stopped on the public duration boundary")
    local reject = actor()
    reject.admitVisual = false
    status, reason = Steps.run(reject, "reject", pose, owner)
    check(status == "failed" and reason == "native_enqueue_rejected" and not reject.visual
        and not Supervisor.peekOwner(reject), "partial native admission rolls back its exact visual")
end

do
    local subject = actor()
    local outside = { { "moveTo", x = 116, y = 100, z = 0 } }
    status, reason = Steps.run(subject, "outside", outside, owner)
    check(status == "failed" and reason == "addon_target_out_of_reach"
        and not Supervisor.peekOwner(subject) and not subject.moving, "outside camp is refused before native work")
    status, reason, run = Steps.run(subject, "changed", mover, owner)
    assert(status == "running")
    campOpen = false
    SC_TEST_CLOCK = SC_TEST_CLOCK + 250
    status, reason = Steps.run(subject, "changed", mover, owner)
    check(status == "failed" and reason == "addon_target_out_of_reach" and not subject.moving,
        "a changed camp also bounds already admitted movement")
    campOpen = true
end

do
    local invalid = {
        { { { "take", "Base.Nails" } }, "invalid_steps" },
        { { { "pose", "unregistered", 200 } }, "unknown_pose" },
        { { { "wait", 30001 } }, "invalid_steps" },
        { { [2] = { "wait", 100 } }, "invalid_steps" },
        { { [17] = { "say", "foo" } }, "step_limit" },
        { { { "moveTo", x = 110, y = 100, z = 0, extra = true } }, "invalid_steps" },
    }
    for _, entry in ipairs(invalid) do
        local result, why = Steps.copy(entry[1], true)
        check(result == nil and why == entry[2], "invalid or non-light step rejects atomically")
    end
    local nonCompanion = actor()
    nonCompanion.companion = false
    check(Steps.run(nonCompanion, "job:invalid", mover, owner) == "failed"
        and not Supervisor.peekOwner(nonCompanion), "native work is restricted to companions")
end

do
    local subject = actor()
    local pose = { { "pose", "read", 200 } }
    assert(Steps.run(subject, "unload", pose, owner) == "running")
    subject.holdVisual = true
    assert(Supervisor.releaseActor(subject, "actor_unload"))
    check(not Steps.hasActive() and not Supervisor.peekOwner(subject),
        "native actor teardown cannot leave runner state behind after a refused rollback")
end

do
    local verified = {
        point = { work_hands = true, search = true, kneel = true, read = true, look_around = true },
        seat = { work_hands = true, search = true, read = true },
        floor = { work_hands = true, search = true, read = true },
        bed = {},
    }
    for place, poses in pairs(verified) do
        for _, pose in ipairs({ "work_hands", "search", "kneel", "read", "look_around" }) do
            check(Steps.poseAvailableForPlace(pose, place) == (poses[pose] == true),
                "native qualification agrees for " .. pose .. " at " .. place)
        end
    end

    local function adopt(subject, id, hasPosture)
        local parent = assert(Supervisor.begin(subject, {
            owner = "downtime", action = id, priority = Supervisor.Priority.DOWNTIME,
            allowedMovementPhases = { approaching = true, animating = true },
            deadlines = { selected = 0, approaching = 0, waiting = 0, animating = 0 },
            onCancel = function(actor, why)
                local stopped, refusal = Steps.detach(actor, id, why, hasPosture)
                if stopped ~= true then return false, refusal end
                if hasPosture and actor.holdSeat then return false, "seat_still_active" end
                return Steps.detach(actor, id, why)
            end,
        }))
        assert(Steps.adopt(subject, id, parent))
        return parent
    end

    local paused = actor()
    local startingCalls = dispatches
    local pauseId = "activity:before_entry"
    local parent = adopt(paused, pauseId)
    check(Steps.ownsAdopted(paused) and Steps.ownsAdopted(paused, pauseId)
        and not Steps.ownsAdopted(paused, "activity:another")
        and Steps.adopt(paused, pauseId, parent) and dispatches == startingCalls,
        "enrolment is exact, idempotent and starts no native work")
    check(Steps.cancelActor(paused, "left_base_duty") and parent.phase == "cancelled"
        and not Steps.hasActive() and not Supervisor.isCurrent(parent),
        "leaving base duty releases a downtime owner before any approach or body dispatch")

    local subject = actor()
    local id = "activity:point"
    local target = { x = 106, y = 100, z = 0 }
    parent = adopt(subject, id)
    check(not Steps.adopt(subject, "activity:replacement", parent)
        and Steps.run(subject, id, {}, nil) == "failed", "adoption cannot replace another exact runner")
    check(Steps.runAdopted(subject, id, target, "search", 65000, "point") == "running"
        and subject.route and subject.route.actionTokenSerial == parent.serial and not subject.visual,
        "point approach uses the exact parent owner without beginning a pose")
    SC_TEST_CLOCK = SC_TEST_CLOCK + 5000
    subject.x = 104.6
    target.x = 115
    check(Steps.runAdopted(subject, id, target, "search", 65000, "point") == "running"
        and not subject.route and not subject.visual and parent.phase == "waiting",
        "a copied position gates arrival and route release before the body")
    for _, slice in ipairs({ 30000, 30000, 5000 }) do
        check(Steps.runAdopted(subject, id, target, "search", 65000, "point") == "running"
            and subject.visual.name == "api_work_search" and subject.visual.duration == slice
            and Supervisor.isCurrent(parent), "native body slices share the parent and its deadline")
        subject.visual.started = true
        SC_TEST_CLOCK = SC_TEST_CLOCK + slice
        local outcome = Steps.runAdopted(subject, id, target, "search", 65000, "point")
        check(outcome == (slice == 5000 and "completed" or "running")
            and not subject.visual, "each confirmed body slice stops without leaking a native pose")
    end
    check(Steps.runAdopted(subject, id, target, "search", 65000, "point") == "completed"
        and Steps.ownsAdopted(subject, id) and Supervisor.isCurrent(parent),
        "logical completion leaves the parent responsible for native exit and final settlement")
    check(Steps.detach(subject, id, "standing_from_activity", true)
        and Steps.ownsAdopted(subject, id)
        and Steps.runAdopted(subject, id, target, "search", 65000, "point") == "completed",
        "native exit can keep a completed body enrolled without starting another visual")
    check(Steps.detach(subject, id, "body_complete") and Supervisor.isCurrent(parent)
        and not Steps.hasActive(), "detach forgets the runner without cancelling its parent")
    assert(Supervisor.complete(parent))

    local longest = actor()
    id = "activity:longest"
    parent = adopt(longest, id)
    for slice = 1, 40 do
        check(Steps.runAdopted(longest, id, nil, "work_hands", 1200000, "seat") == "running"
            and longest.visual.duration == 30000 and Supervisor.isCurrent(parent),
            "the 20-minute activity keeps one owner in each permitted slice")
        longest.visual.started = true
        SC_TEST_CLOCK = SC_TEST_CLOCK + 30000
        check(Steps.runAdopted(longest, id, nil, "work_hands", 1200000, "seat")
            == (slice == 40 and "completed" or "running") and not longest.visual,
            "the longest permitted activity completes on its exact deadline")
    end
    assert(Steps.detach(longest, id, "body_complete"))
    assert(Supervisor.complete(parent))

    local tooLong = actor()
    id = "activity:too_long"
    parent = adopt(tooLong, id)
    local invalid, why = Steps.runAdopted(tooLong, id, nil, "work_hands", 1200001, "seat")
    check(invalid == "failed" and why == "invalid_steps" and not tooLong.visual,
        "the runner refuses a duration one millisecond over the cap before native work")
    assert(Steps.detach(tooLong, id, why))
    assert(Supervisor.complete(parent))

    local overshoot = actor()
    id = "activity:floor"
    parent = adopt(overshoot, id)
    assert(Steps.runAdopted(overshoot, id, nil, "work_hands", 65000, "floor") == "running")
    overshoot.visual.completed = true
    SC_TEST_CLOCK = SC_TEST_CLOCK + 1000
    assert(Steps.runAdopted(overshoot, id, nil, "work_hands", 65000, "floor") == "running")
    startingCalls = dispatches
    SC_TEST_CLOCK = SC_TEST_CLOCK + 65000
    check(Steps.runAdopted(overshoot, id, nil, "work_hands", 65000, "floor") == "completed"
        and dispatches == startingCalls and not overshoot.visual,
        "a delayed continuation cannot start another body slice after its wall deadline")
    assert(Steps.detach(overshoot, id, "body_complete"))
    assert(Supervisor.complete(parent))

    local blocked = actor()
    id = "activity:seat"
    parent = adopt(blocked, id, true)
    assert(Steps.runAdopted(blocked, id, nil, "read", 200, "seat") == "running")
    local held = blocked.visual
    blocked.holdVisual, blocked.holdSeat = true, true
    local released, refusal = Steps.cancelAll("restore_boundary")
    check(not released and refusal == "visual_still_queued" and blocked.visual == held
        and Steps.ownsAdopted(blocked, id), "a refused native rollback retains the exact adopted owner")
    check(Steps.detach(blocked, "activity:unrelated", "wrong_activity") and blocked.visual == held,
        "a different activity ID cannot detach the current visual")
    blocked.holdVisual = false
    released, refusal = Steps.cancelAll("restore_boundary")
    check(not released and refusal == "seat_still_active" and not blocked.visual
        and Steps.ownsAdopted(blocked, id), "save retries can find the parent while native get-up is pending")
    startingCalls = dispatches
    local pending, pendingReason = Steps.runAdopted(blocked, id, nil, "read", 200, "seat")
    check(pending == "running" and pendingReason == "work_step_release_pending" and dispatches == startingCalls,
        "a parent pending get-up cannot restart its released visual")
    blocked.holdSeat = false
    check(Steps.cancelAll("restore_boundary") and parent.phase == "cancelled"
        and not Steps.hasActive() and not blocked.visual, "native rollback retry releases once it is confirmed")

    local failed = actor()
    id = "activity:failed"
    parent = adopt(failed, id)
    assert(Steps.runAdopted(failed, id, nil, "search", 200, "seat") == "running")
    SC_TEST_CLOCK = SC_TEST_CLOCK + 200
    local outcome, why = Steps.runAdopted(failed, id, nil, "search", 200, "seat")
    check(outcome == "failed" and why == "work_step_pose_timeout" and not failed.visual
        and Supervisor.isCurrent(parent) and Steps.ownsAdopted(failed),
        "a body failure remains with the parent for posture cleanup and final failure")
    assert(Steps.detach(failed, id, "body_failed"))
    assert(Supervisor.fail(parent, "body_failed"))

    local unloaded = actor()
    id = "activity:unloaded"
    parent = adopt(unloaded, id, true)
    assert(Steps.runAdopted(unloaded, id, nil, "search", 200, "floor") == "running")
    unloaded.holdVisual = true
    assert(Supervisor.releaseActor(unloaded, "actor_unload"))
    check(not Steps.hasActive() and not Supervisor.isCurrent(parent),
        "a forced native actor teardown clears enrollment even when get-up cannot be polled")
end

-- API 1.4 emote steps: only 1.4 plans may add them; each plays once.
local knownEmotes = { wavehi = true, clap = true, surrender = true }
SC.Relationship = { isEmote = function(name) return knownEmotes[name] == true end }
do
    local copied = Steps.copy({ { "emote", "wavehi" } })
    check(copied and copied[1][1] == "emote" and copied[1][2] == "wavehi", "a stored emote step copies back")
    check(select(2, Steps.copyPlan({ { "emote", "wavehi" } })) == "invalid_steps",
        "a plan without the 1.4 flag refuses an emote step")
    local planned = Steps.copyPlan({ { "emote", "wavehi" }, { "wait", 10 } }, true)
    check(planned and planned[1][1] == "emote" and planned[1][2] == "wavehi" and planned[2][1] == "wait",
        "a 1.4 plan keeps its emote step")
    check(select(2, Steps.copyPlan({ { "emote", "dance" } }, true)) == "unknown_emote",
        "an unknown emote is refused")
    check(select(2, Steps.copyPlan({ { "emote", "wavehi", 300 } }, true)) == "invalid_steps",
        "an emote step takes only its name")

    local subject = actor()
    local steps = { { "emote", "clap" }, { "wait", 100 } }
    local started = SC_TEST_CLOCK
    status, reason, run = Steps.run(subject, "job:emote", steps, owner)
    check(status == "running" and subject.emote == "clap" and subject.emotes == 1
        and run.token.phase == "animating" and subject.visual == nil,
        "an emote step plays the hand signal under the job's own token")
    SC_TEST_CLOCK = started + 2299
    check(Steps.run(subject, "job:emote", steps, owner) == "running" and run.index == 1 and subject.emotes == 1,
        "a looped clap holds its step for 2.3 seconds and plays once")
    SC_TEST_CLOCK = started + 2300
    check(Steps.run(subject, "job:emote", steps, owner) == "running" and run.index == 2,
        "then the next step starts")
    assert(Steps.cancelActor(subject, "emote_done"))

    local plain = actor()
    started = SC_TEST_CLOCK
    status, reason, run = Steps.run(plain, "job:wave", { { "emote", "wavehi" }, { "wait", 50 } }, owner)
    SC_TEST_CLOCK = started + 1999
    check(Steps.run(plain, "job:wave", { { "emote", "wavehi" }, { "wait", 50 } }, owner) == "running"
        and run.index == 1, "a plain emote holds two seconds")
    SC_TEST_CLOCK = started + 2000
    check(Steps.run(plain, "job:wave", { { "emote", "wavehi" }, { "wait", 50 } }, owner) == "running"
        and run.index == 2, "and then moves on")
    assert(Steps.cancelActor(plain, "emote_done"))

    local refusing = actor()
    refusing.refuseEmote = true
    status, reason, run = Steps.run(refusing, "job:refused", { { "emote", "surrender" } }, owner)
    check(status == "failed" and reason == "work_step_emote_rejected" and not Supervisor.isCurrent(run.token)
        and not Steps.hasActive(), "a refused hand signal fails the run and releases its token")
end

SC_TEST_REPORT = "WORK_STEPS_PASS checks=" .. checks

if SC_TEST_THREAD_ALLOCATED_BYTES then
    local probe = actor()
    local waiting = { { "wait", 30000 } }
    assert(Steps.run(probe, "worker-probe", waiting, owner) == "running")
    local iterations = 6000
    local allocation = SC_TEST_THREAD_ALLOCATED_BYTES
    local samples = {}
    for round = -2, 7 do
        local before = allocation()
        for _ = 1, iterations do
            assert(Steps.run(probe, "worker-probe", waiting, owner) == "running")
        end
        local meanBytes = (allocation() - before) / iterations
        if round > 0 then samples[round] = meanBytes end
    end
    assert(Steps.cancelActor(probe, "benchmark_complete"))
    table.sort(samples)
    SC_TEST_GOLDEN = SC_TEST_REPORT
    SC_TEST_REPORT = SC_TEST_REPORT .. string.format(
        "\nWORK_STEPS_ALLOCATION rounds=7 calls=%d median_bytes=%.3f", iterations, samples[4])
end
