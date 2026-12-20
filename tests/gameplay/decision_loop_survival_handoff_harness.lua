-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local fixture = assert(SC_TEST_DECISION_LOOP_FIXTURE)
local supervisor = assert(SC.ActionSupervisor)
local currentIntent = assert(SC_TEST_CAPTURED_LOCALS.SCCommands.currentIntent)
local kinds = assert(SC_TEST_CAPTURED_LOCALS.SCDecision.DECISION_KINDS)
local stateText = assert(SC.UIFormat.stateText)

local exit = fixture()
exit.actor.vehicle = { id = "car" }
exit:contact(true)
exit.state.intent = "prior_holding_formation"
exit.state.minimumUntil = exit.current + 1000
local exitCalls = 0
exit:spy("Vehicle.finishEmergencyExit", function(actor, snapshot)
    assert(actor == exit.actor and actor.vehicle and snapshot.immediateCount == 1)
    exitCalls = exitCalls + 1
    actor.vehicle = nil
    return true
end)
local result = exit:beat("emergency_vehicle_exit")
assert(result.n == 3 and result[1] and result[2] and result[3] == "emergency_vehicle_exit",
    "successful exit retains the existing return reason")
assert(exitCalls == 1 and exit.actor.vehicle == nil and exit.candidates == nil,
    "successful exit still returns before candidate evaluation")
assert(exit.state.current == "follow" and exit.state.currentKey == "follow"
    and exit.state.lastHandledAt == 90000 and exit.state.minimumUntil == 101000,
    "successful exit preserves selection, timing and its minimum window")
local shown = currentIntent(exit.actor)
assert(shown == "emergency_vehicle_exit" and stateText(shown) == "Emergency vehicle exit",
    "companion status refreshes to Emergency vehicle exit")

local urgent = fixture()
supervisor.reset()
urgent.state.minimumUntil = urgent.current + 1000
SC.Config._setForTests("decisionHysteresis", 50)
urgent:contact(true)
urgent:set("NativeActions.activityStatus", "active", "visual", "read")
urgent:set("NativeActions.interruptOwnedActivity", false, "native_transfer_pending")
urgent:spy("ActionSupervisor.queueUrgent", supervisor.queueUrgent)
result = urgent:beat("urgent_waiting_on_native_action")
local queued = supervisor.urgentStatus(urgent.actor)
assert(result[1] and result[2] and result[3] == "urgent_queued"
    and queued and queued.state == "queued" and urgent.state.current == "activity"
    and urgent.state.urgentReleasedAt == nil,
    "queueing defers the real callback until the native activity releases")

-- A retained candidate key isolates dispatch from the waiting owner's key.
-- With this Follow key and the scores below, hysteresis would retain Follow.
urgent.state.currentKey = "follow"
urgent.current = urgent.current + 100
urgent:set("NativeActions.activityStatus", "none")
local accepted, reason = supervisor.update(urgent.actor)
local dispatched = supervisor.urgentStatus(urgent.actor)
assert(accepted and reason == "survival_reassess_dispatched" and dispatched.state == "dispatched",
    "the real action supervisor releases and dispatches the callback")
assert(urgent.state.current == "urgent"
    and currentIntent(urgent.actor) == "survival_reassess_released"
    and urgent.state.lastHandledAt == 0 and urgent.state.urgentReleasedAt == urgent.current
    and urgent.state.minimumUntil == 101000,
    "release preserves the existing intent and timing contract")
local releasedKey = urgent.state.currentKey

urgent.snapshot.threats, urgent.snapshot.immediateAttackers = {}, {}
urgent.snapshot.threatCount, urgent.snapshot.immediateCount = 0, 0
urgent:set("Logistics.status", { shouldManage = true, overloaded = true })
urgent.current = urgent.current + 100
result = urgent:beat("urgent_release_next_beat")
local choices = urgent.candidates
assert(choices and #choices == 2
    and choices[1].key == "logistics" and choices[1].score == 92
    and choices[2].key == "follow" and choices[2].score == 48,
    "hysteresis uses the same scored logistics and Follow candidates")
assert(result[1] and result[2] and urgent.state.current == "logistics"
    and urgent.state.currentKey == "logistics",
    "release key " .. tostring(releasedKey) .. " must let Logistics win the next beat")
assert(releasedKey == "urgent_reassessment" and not kinds[releasedKey],
    "the release key cannot collide with a selectable decision kind")

local function workStepsCase(target)
    local worker = fixture()
    supervisor.reset()
    worker.commands.order = "base_duty"
    worker.lease, worker.polls = true, 0
    worker.nativePhase = "none"
    worker:spy("ActionSupervisor.current", supervisor.current)
    worker:spy("ActionSupervisor.cancel", supervisor.cancel)
    worker:spy("ActionSupervisor.queueUrgent", supervisor.queueUrgent)
    worker:spy("NativeActions.activityStatus", function()
        return worker.nativePhase, "visual", "api_work_hands"
    end)
    worker:spy("BaseWork.ownsWorkSteps", function(actor, id)
        assert(actor == worker.actor and id == target)
        return worker.lease
    end)
    worker:spy("BaseWork.update", function(actor, player)
        assert(actor == worker.actor and player == worker.player)
        worker.polls = worker.polls + 1
        return true, "step_polled"
    end)
    worker.token = assert(supervisor.begin(worker.actor, {
        owner = "api.work:fixture", action = "api_work_steps", targetKey = target,
        priority = supervisor.Priority.WORK,
        onCancel = function(_, reason)
            worker.cancelReason = reason
            if worker.refuseCancel then return false, "visual_still_active" end
            worker.nativePhase = "none"
            return true
        end,
    }))
    worker.nativePhase = "active"
    function worker:hold()
        return SC.Decision._holdOwnedActivityOrPacingForTests(self.actor, self.player,
            self.snapshot, self.assessment, self.needs, self.commands, self.state,
            self.current, self.runtime)
    end
    return worker
end

local worker = workStepsCase("job:21")
for _, phase in ipairs({ "active", "result_pending", "none" }) do
    worker.nativePhase = phase
    local held, why = worker:hold()
    assert(held and why == "step_polled" and worker.state.current == "base_work"
        and supervisor.isCurrent(worker.token), "an exact camp job advances through native phase " .. phase)
end
assert(worker.polls == 3, "one job update per decision beat")

local outsideJob = workStepsCase("activity:21")
local held, why = outsideJob:hold()
assert(held and why == "visual:api_work_hands" and outsideJob.polls == 0,
    "another step owner cannot update a camp job")

for _, interrupt in ipairs({ "combat", "needs", "lease", "order", "vehicle" }) do
    local subject = workStepsCase("job:21")
    local emergency = interrupt == "combat" or interrupt == "needs"
    if interrupt == "combat" then subject:contact(true) end
    if interrupt == "needs" then subject.needs.emergency = true end
    if interrupt == "lease" then subject.lease = false end
    if interrupt == "order" then subject.commands.order = "follow" end
    if interrupt == "vehicle" then subject.actor.vehicle = { id = "car" } end
    assert(not subject:hold() and subject.polls == 0 and subject.token.phase == "cancelled"
        and subject.cancelReason == (emergency and "survival_priority" or "base_job_released"),
        interrupt .. " releases the exact camp job before another decision")
end

local refused = workStepsCase("job:21")
refused:contact(true)
refused.refuseCancel = true
held, why = refused:hold()
local queuedSurvival = supervisor.urgentStatus(refused.actor)
assert(held and why == "urgent_queued" and refused.polls == 0
    and supervisor.isCurrent(refused.token) and queuedSurvival and queuedSurvival.state == "queued",
    "urgent work waits for the exact job's unconfirmed native release")

do
    local follower = fixture()
    supervisor.reset()
    follower.commands.order = "follow"
    follower.player.vehicle = { id = "stationary-player-car" }
    follower:spy("ActionSupervisor.current", supervisor.current)
    follower:spy("ActionSupervisor.cancel", supervisor.cancel)
    follower:spy("NativeActions.activityStatus", function() return "none" end)
    local blocked, observed = true, nil
    local token = assert(supervisor.begin(follower.actor, {
        owner = "downtime", action = "fixture:whittle", priority = supervisor.Priority.DOWNTIME,
        metadata = { addonDowntime = true, commandSerial = follower.commands.commandSerial or 0 },
        onCancel = function(_, cause)
            observed = cause
            if blocked then return false, "visual_still_active" end
            return true
        end,
    }))
    local function holdFollower()
        return SC.Decision._holdOwnedActivityOrPacingForTests(follower.actor, follower.player,
            follower.snapshot, follower.assessment, follower.needs, follower.commands,
            follower.state, follower.current, follower.runtime)
    end
    assert(holdFollower() and supervisor.isCurrent(token) and observed == "vehicle_boarding",
        "a stationary player's car waits for the exact add-on activity release")
    blocked = false
    assert(not holdFollower() and token.phase == "cancelled" and observed == "vehicle_boarding",
        "the native activity releases before the ordinary Follow boarding decision")
end

supervisor.reset()
assert(SC_TEST_DECISION_LOOP_RESTORE)()
SC_TEST_REPORT = "DECISION_SURVIVAL_HANDOFF_PASS exit_intent=" .. shown
    .. " exit_timestamp=90000 release_key=" .. releasedKey
    .. " release_timestamp=0 next=logistics logistics_score=92 follow_score=48 work_steps=10"
