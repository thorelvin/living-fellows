-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local Supervisor = SC.ActionSupervisor

local assertions = 0
local function check(condition, message)
    assertions = assertions + 1
    if not condition then error("ACTION_SUPERVISOR_TEST_FAILED: " .. tostring(message)) end
end

local function testActor(id)
    local value = { id = id, x = 10, y = 10, z = 0, modData = {}, dead = false }
    function value:getX() return self.x end
    function value:getY() return self.y end
    function value:getZ() return self.z end
    function value:getModData() return self.modData end
    function value:isDead() return self.dead == true end
    return value
end

Supervisor.reset(nil, "fixture")
local actor = testActor("supervisor-a")
local exitingChair = testActor("chair-exit-without-seat-flag")
function exitingChair:isSittingOnFurniture() return false end
function exitingChair:getCurrentActionContextStateName() return self.context end
exitingChair.context = "SitOnFurniture"
check(SC.NativeActions.seatingStatus(exitingChair) == "furniture",
    "a failed chair entry still counts as seated until its native pose exits")
exitingChair.context = "Idle"
check(SC.NativeActions.seatingStatus(exitingChair) == "standing",
    "the same actor becomes movable once the chair pose exits")
local cancelled = 0
local work = assert(Supervisor.begin(actor, {
    owner = "scavenge", action = "loot_container", targetKey = "container:1",
    priority = Supervisor.Priority.WORK, interruptible = true,
    allowedActions = { loot_container = true },
    onCancel = function(_, reason)
        cancelled = cancelled + 1
        return true, reason
    end,
}))
check(Supervisor.current(actor) == work and work.phase == "selected",
    "begin creates one actor-wide owner")
local duplicate, duplicateReason = Supervisor.begin(actor, {
    owner = "scavenge", action = "loot_container", targetKey = "container:1",
    priority = Supervisor.Priority.WORK,
})
check(duplicate == work and duplicateReason == "already_active",
    "same action reuses its token")
local rejected, rejectedReason = Supervisor.begin(actor, {
    owner = "downtime", action = "read", priority = Supervisor.Priority.DOWNTIME,
})
check(rejected == nil and string.find(rejectedReason, "actor_owned_by", 1, true) ~= nil,
    "lower-priority action cannot replace an owner")
local urgent = assert(Supervisor.begin(actor, {
    owner = "combat", action = "escape", priority = Supervisor.Priority.SURVIVAL,
    interruptible = true,
}))
check(cancelled == 1 and Supervisor.current(actor) == urgent,
    "survival pre-emption invokes rollback before ownership transfer")
check(Supervisor.complete(urgent, "safe") == true and Supervisor.current(actor) == nil,
    "completion releases actor ownership")

local unconfirmedCancelActor = testActor("unconfirmed-cancel")
local unconfirmedToken = assert(Supervisor.begin(unconfirmedCancelActor, {
    owner = "downtime", action = "read", ignoreRetry = true,
    interruptible = true, onCancel = function() return nil end,
}))
local unconfirmedResource = {}
assert(Supervisor.reserve(unconfirmedToken, unconfirmedResource, "book"))
local cancelAccepted = Supervisor.cancel(unconfirmedCancelActor, "interrupt")
check(cancelAccepted == false and Supervisor.current(unconfirmedCancelActor) == unconfirmedToken
        and Supervisor.reservationCount(unconfirmedCancelActor) == 1,
    "a cancellation without explicit acceptance retains its owner and reservation")
assert(Supervisor.fail(unconfirmedToken, "fixture_cleanup"))

local unconfirmedUrgentActor = testActor("unconfirmed-urgent")
local dispatchAccepted = Supervisor.queueUrgent(unconfirmedUrgentActor, {
    owner = "locomotion", action = "retreat", ignoreRetry = true,
    dispatch = function() return nil end,
})
check(dispatchAccepted == false
        and Supervisor.urgentStatus(unconfirmedUrgentActor).state == "failed",
    "an urgent callback without explicit acceptance is not reported as dispatched")

local invalidOrder = assert(Supervisor.begin(actor, {
    owner = "test", action = "invalid_order", ignoreRetry = true,
}))
local invalidAccepted, invalidReason = Supervisor.transition(invalidOrder, "verifying")
check(invalidAccepted ~= true
        and invalidReason == "illegal_phase_transition:selected:verifying",
    "the explicit phase graph rejects verification before commit")
Supervisor.cancel(actor, "invalid_order_fixture", nil, true)

local reacquire = assert(Supervisor.begin(actor, {
    owner = "scavenge", action = "loot_reacquire", ignoreRetry = true,
}))
check(Supervisor.transition(reacquire, "approaching") == true
        and Supervisor.transition(reacquire, "settling") == true
        and Supervisor.transition(reacquire, "approaching") == true,
    "a pre-commit reach check can return from settling to approach")
Supervisor.cancel(actor, "reacquire_fixture", nil, true)

local resting = assert(Supervisor.begin(actor, {
    owner = "downtime", action = "rest_bed", ignoreRetry = true,
}))
check(Supervisor.transition(resting, "approaching") == true
        and Supervisor.transition(resting, "animating") == true
        and Supervisor.transition(resting, "waiting") == true
        and Supervisor.transition(resting, "committing") == true,
    "an entered furniture-rest pose can commit after its waiting duration")
Supervisor.cancel(actor, "resting_fixture", nil, true)

local resource = {}
local transaction = assert(Supervisor.begin(actor, {
    owner = "medical", action = "replace_dirty_bandage", targetKey = "arm:left",
    priority = Supervisor.Priority.NEEDS, requiresVisual = true,
}))
check(Supervisor.reserve(transaction, resource, "bandage") == true
    and Supervisor.reservationCount(actor) == 1, "reservation belongs to action token")
check(not Supervisor.transition(transaction, "committing"),
    "commit is rejected before required visual verification")
check(Supervisor.transition(transaction, "animating") == true,
    "transaction enters protected visual phase")
actor.x = actor.x + 0.4
Supervisor.update(actor)
local movedSnapshot = Supervisor.snapshot(actor)
check(movedSnapshot and movedSnapshot.phase == "idle"
        and not Supervisor.isCurrent(transaction)
        and Supervisor.reservationCount(actor) == 0,
    "protected-pose displacement cancels its stale transaction and releases reservations")
actor.x = actor.x - 0.4
transaction = assert(Supervisor.begin(actor, {
    owner = "medical", action = "replace_dirty_bandage_commit", targetKey = "arm:left",
    priority = Supervisor.Priority.NEEDS, requiresVisual = true, ignoreRetry = true,
}))
check(Supervisor.reserve(transaction, resource, "bandage") == true
        and Supervisor.transition(transaction, "animating") == true,
    "a clean replacement transaction reacquires its protected visual phase")
check(Supervisor.markVisualVerified(transaction) == true
    and Supervisor.transition(transaction, "committing") == true,
    "verified visual permits one commit phase")
local physicalCommits = 0
local committed, commitReason, commitReceipt = Supervisor.commit(transaction, function()
    physicalCommits = physicalCommits + 1
    return true, "bandage_effect_committed", { mutation = "bandage", serial = 1 }
end)
check(committed == true and commitReason == "bandage_effect_committed"
        and commitReceipt.mutation == "bandage" and physicalCommits == 1,
    "commit receipt records one accepted physical mutation")
local duplicateCommit, duplicateCommitReason = Supervisor.commit(transaction, function()
    physicalCommits = physicalCommits + 1
    return true
end)
check(duplicateCommit ~= true and duplicateCommitReason == "commit_already_attempted"
        and physicalCommits == 1,
    "the exactly-once commit API never invokes a second mutation")
check(Supervisor.transition(transaction, "verifying") == true
    and Supervisor.complete(transaction, "bandaged", { verified = true }) == true,
    "verified transaction reaches one terminal result")
check(Supervisor.reservationCount(actor) == 0 and Supervisor.leakedReservations() == 0,
    "terminal action releases every supervisor reservation")
check(not Supervisor.complete(transaction, "again"), "terminal token cannot commit twice")

local urgentActor = testActor("supervisor-urgent")
local commitOwner = assert(Supervisor.begin(urgentActor, {
    owner = "medical", action = "apply_treatment", targetKey = "patient:1",
    priority = Supervisor.Priority.NEEDS, interruptible = true,
}))
check(Supervisor.transition(commitOwner, "committing") == true,
    "urgent queue fixture enters its non-cancellable phase")
local urgentDispatches = 0
local queued, queueReason = Supervisor.queueUrgent(urgentActor, {
    owner = "locomotion", action = "combat_retreat",
    priority = Supervisor.Priority.SURVIVAL,
    dispatch = function(_, queuedIntent)
        urgentDispatches = urgentDispatches + 1
        return true, "retreat_dispatched", { serial = queuedIntent.serial }
    end,
})
check(queued == true and queueReason == "urgent_queued"
        and urgentDispatches == 0
        and Supervisor.urgentStatus(urgentActor).state == "queued",
    "one bounded urgent intent waits instead of overwriting a commit owner")
local secondUrgent, secondUrgentReason = Supervisor.queueUrgent(urgentActor, {
    owner = "combat", action = "shove", dispatch = function() return true end,
})
check(secondUrgent ~= true and secondUrgentReason == "urgent_queue_occupied",
    "the per-actor urgent queue is bounded to one intent")
check(Supervisor.commit(commitOwner, { mutation = "treatment" }) == true
        and Supervisor.transition(commitOwner, "verifying") == true
        and Supervisor.complete(commitOwner, "verified") == true,
    "the original commit finishes through its legal receipt and verification")
local dispatchedUrgent = Supervisor.urgentStatus(urgentActor)
check(urgentDispatches == 1 and dispatchedUrgent.state == "dispatched"
        and dispatchedUrgent.reason == "retreat_dispatched",
    "the queued urgent intent is eventually dispatched and observable")

local redirectedActor = testActor("urgent-retarget")
local redirectedOwner = assert(Supervisor.begin(redirectedActor, {
    owner = "medical", action = "bandage", ignoreRetry = true,
}))
assert(Supervisor.transition(redirectedOwner, "committing"))
local dispatchedTarget
local queuedRedirect, _, firstRedirect = Supervisor.queueUrgent(redirectedActor, {
    owner = "locomotion", action = "flee", targetKey = "tile:old",
    dispatch = function() dispatchedTarget = "old"; return true end,
})
assert(queuedRedirect)
local retargeted, retargetReason, updatedRedirect = Supervisor.queueUrgent(redirectedActor, {
    owner = "locomotion", action = "flee", targetKey = "tile:new",
    dispatch = function() dispatchedTarget = "new"; return true end,
})
check(retargeted == true and retargetReason == "urgent_retargeted"
        and updatedRedirect.expiresAt == firstRedirect.expiresAt,
    "a queued escape adopts the latest target without replacing the owner")
assert(Supervisor.commit(redirectedOwner, { handled = true }))
assert(Supervisor.transition(redirectedOwner, "verifying"))
assert(Supervisor.complete(redirectedOwner, "done"))
check(dispatchedTarget == "new",
    "the queued escape dispatches its updated destination after medical work exits")

do
    -- Review 2.5: when begin() itself services a queued urgent (its update() pass
    -- dispatches it), begin must defer to that urgent instead of stacking a normal
    -- token in the same call.
    local urgentBeginActor = testActor("supervisor-urgent-begin")
    local originalStatus = SC.NativeActions.activityStatus
    local nativeHeld = true
    SC.NativeActions.activityStatus = function(candidate)
        if candidate == urgentBeginActor and nativeHeld then
            return "active", "native", "held_action", SC_TEST_CLOCK, {}
        end
        return originalStatus(candidate)
    end
    local urgentRan = 0
    local queuedWaiting = Supervisor.queueUrgent(urgentBeginActor, {
        owner = "locomotion", action = "combat_retreat",
        priority = Supervisor.Priority.SURVIVAL,
        dispatch = function() urgentRan = urgentRan + 1 return true, "retreat_dispatched" end,
    })
    check(queuedWaiting == true and urgentRan == 0
            and Supervisor.urgentStatus(urgentBeginActor).state == "queued",
        "a queued urgent waits while a native activity owns the actor")
    nativeHeld = false
    local racedToken, racedReason = Supervisor.begin(urgentBeginActor, {
        owner = "work", action = "loot_container", priority = Supervisor.Priority.WORK,
        ignoreRetry = true,
    })
    SC.NativeActions.activityStatus = originalStatus
    check(racedToken == nil and urgentRan == 1
            and string.find(tostring(racedReason), "urgent_dispatched", 1, true) == 1
            and Supervisor.current(urgentBeginActor) == nil,
        "begin dispatches the queued urgent and defers instead of stacking a normal token")
end

local externalActor = testActor("supervisor-external")
local originalActivityStatus = SC.NativeActions.activityStatus
SC.NativeActions.activityStatus = function(candidate)
    if candidate == externalActor then
        return "active", "native", "third_party_timed_action", SC_TEST_CLOCK, {}
    end
    return originalActivityStatus(candidate)
end
local externalToken, externalReason, externalSnapshot = Supervisor.begin(externalActor, {
    owner = "work", action = "loot_container", ignoreRetry = true,
})
check(externalToken == nil
        and string.find(externalReason, "external_action_owned:native:third_party_timed_action", 1, true) == 1
        and externalSnapshot.external == true,
    "begin refuses an unknown native or third-party timed-action owner")
SC.NativeActions.activityStatus = originalActivityStatus

local combatActor = testActor("supervisor-combat-unowned")
local combatAuthorized, combatReason = SC.Locomotion.authorize(combatActor, "walk", {
    action = "attack_melee", urgent = true,
})
check(combatAuthorized == true and combatReason == "interact",
    "an unowned production combat action needs no supervisorToken")

do
    local traversalActor = testActor("supervisor-combat-after-traversal")
    local originalActivity = SC.NativeActions.activityStatus
    local originalMovement = SC.Actor.setMovement
    local crossing = true
    local combatDispatches = 0
    SC.NativeActions.activityStatus = function(candidate)
        if candidate == traversalActor and crossing then
            return "active", "traversal", "climb_window", SC_TEST_CLOCK, {}
        end
        if candidate == traversalActor then return "none" end
        return originalActivity(candidate)
    end
    SC.Actor.setMovement = function(candidate, mode, intent)
        if candidate == traversalActor then
            combatDispatches = combatDispatches + 1
            return true, tostring(intent.action) .. "_dispatched"
        end
        return originalMovement(candidate, mode, intent)
    end
    local combatNow, combatWaitReason = SC.Locomotion.authorize(
        traversalActor, "walk", { action = "attack_melee", urgent = true })
    local waiting = Supervisor.urgentStatus(traversalActor)
    crossing = false
    local dispatched, dispatchReason = Supervisor.update(traversalActor)
    SC.NativeActions.activityStatus = originalActivity
    SC.Actor.setMovement = originalMovement
    check(combatNow == false
            and string.find(tostring(combatWaitReason), "urgent", 1, true) ~= nil
            and waiting.state == "queued" and dispatched == true
            and dispatchReason == "attack_melee_dispatched"
            and combatDispatches == 1,
        "urgent combat waits through an uninterruptible crossing and dispatches first on release")
end

local failure = assert(Supervisor.begin(actor, {
    owner = "logistics", action = "wear_armor", targetKey = "vest:1",
    priority = Supervisor.Priority.WORK, retryCategory = "transaction",
}))
check(Supervisor.fail(failure, "verification_failed") == true,
    "failure reaches a terminal state")
local retry = Supervisor.retryStatus(actor, "wear_armor", "vest:1", "transaction")
check(retry and retry.attempts == 1 and retry.remainingMs > 0,
    "failure creates a bounded retry record")
local cooled, cooledReason = Supervisor.begin(actor, {
    owner = "logistics", action = "wear_armor", targetKey = "vest:1",
    priority = Supervisor.Priority.WORK, retryCategory = "transaction",
})
check(cooled == nil and cooledReason == "retry_cooldown",
    "unchanged failure cannot restart every scheduler tick")
local cooledAny, cooledAnyReason = Supervisor.begin(actor, {
    owner = "logistics", action = "wear_armor", targetKey = "vest:1",
    priority = Supervisor.Priority.WORK, retryCategory = "*",
})
check(cooledAny == nil and cooledAnyReason == "retry_cooldown",
    "transaction start can honor any active failure category for its target")
local cooledDefault, cooledDefaultReason = Supervisor.begin(actor, {
    owner = "logistics", action = "wear_armor", targetKey = "vest:1",
    priority = Supervisor.Priority.WORK,
})
check(cooledDefault == nil and cooledDefaultReason == "retry_cooldown",
    "default transaction retry policy cannot bypass a differently classified failure")
SC_TEST_CLOCK = SC_TEST_CLOCK + (SC.Config.get("actionRetryBaseMs") or 1500) + 1
check(Supervisor.begin(actor, {
    owner = "logistics", action = "wear_armor", targetKey = "vest:1",
    priority = Supervisor.Priority.WORK, retryCategory = "transaction",
}) ~= nil, "action becomes eligible after its bounded cooldown")
Supervisor.reset(actor, "fixture_done")

local exhaustionActor = testActor("supervisor-exhaustion")
local exhaustionAction, exhaustionTarget = "stable_failure", "target:stable"
local maximumAttempts = tonumber(SC.Config.get("actionRetryMaxAttempts")) or 4
check(maximumAttempts == 4, "retry exhaustion fixture uses the configured four attempts")
for attempt = 1, maximumAttempts do
    local attemptToken, attemptReason = Supervisor.begin(exhaustionActor, {
        owner = "test", action = exhaustionAction, targetKey = exhaustionTarget,
        retryCategory = "transaction",
    })
    check(attemptToken ~= nil, "configured retry attempt " .. tostring(attempt)
        .. " begins after its prior cooldown: " .. tostring(attemptReason))
    check(Supervisor.fail(attemptToken, "verification_failed") == true,
        "configured retry attempt " .. tostring(attempt) .. " records failure")
    local attemptStatus = Supervisor.retryStatus(exhaustionActor,
        exhaustionAction, exhaustionTarget, "transaction")
    check(attemptStatus and attemptStatus.attempts == attempt,
        "retry ledger counts attempt " .. tostring(attempt))
    if attempt < maximumAttempts then
        SC_TEST_CLOCK = (tonumber(attemptStatus.retryAt) or SC_TEST_CLOCK) + 1
    end
end
local exhaustedToken, exhaustedReason = Supervisor.begin(exhaustionActor, {
    owner = "test", action = exhaustionAction, targetKey = exhaustionTarget,
    retryCategory = "transaction",
})
check(exhaustedToken == nil and exhaustedReason == "retry_exhausted",
    "the configured fourth failure is terminal until an explicit reset")
local priorGeneration = Supervisor.retryResetStatus(exhaustionActor).generation
local cleared, resetReceipt = Supervisor.resetRetry(exhaustionActor,
    "target_generation_changed", exhaustionAction, exhaustionTarget)
check(cleared == 1 and resetReceipt.generation == priorGeneration + 1
        and resetReceipt.reason == "target_generation_changed",
    "retry reset is explicit, generation-stamped, and reasoned")
local afterReset = assert(Supervisor.begin(exhaustionActor, {
    owner = "test", action = exhaustionAction, targetKey = exhaustionTarget,
    retryCategory = "transaction",
}))
Supervisor.cancel(exhaustionActor, "reset_fixture_done", nil, true)
check(not Supervisor.isCurrent(afterReset), "explicit reset makes a fresh attempt eligible")

local timeoutActor = testActor("supervisor-timeout")
local timeoutCancelled = 0
local timeout = assert(Supervisor.begin(timeoutActor, {
    owner = "work", action = "approach_job", phase = "approaching",
    priority = Supervisor.Priority.WORK, deadlines = { approaching = 10 },
    onCancel = function() timeoutCancelled = timeoutCancelled + 1 return true end,
}))
SC_TEST_CLOCK = SC_TEST_CLOCK + 11
Supervisor.update(timeoutActor)
check(timeoutCancelled == 1 and not Supervisor.isCurrent(timeout),
    "phase timeout invokes cancellation and releases the owner")
local timeoutHistory = Supervisor.history(timeoutActor, 4)
check(#timeoutHistory > 0 and timeoutHistory[#timeoutHistory].phase == "failed",
    "public bounded history records terminal timeout evidence")
local timeoutSummary = Supervisor.summary(timeoutActor)
local supervisorHealth = Supervisor.health()
check(timeoutSummary.active == false
        and timeoutSummary.lastFailure.action == "approach_job"
        and timeoutSummary.lastFailure.failureCategory ~= nil
        and timeoutSummary.retry.remainingMs > 0,
    "public action summary exposes the latest stable failure and retry window")
check(timeoutSummary.lastFailure.failureCategory ~= "unknown",
    "terminal stable failures never expose an unknown category")
check(supervisorHealth.active == 0 and supervisorHealth.reservations == 0
        and supervisorHealth.leakedReservations == 0
        and supervisorHealth.coolingDown >= 1
        and supervisorHealth.invariantViolations == 0,
    "actor release removes retired history while health retains live retry evidence")

local chairActor = testActor("chair-pose")
local chair = assert(Supervisor.begin(chairActor, {
    owner = "downtime", action = "sit", ignoreRetry = true,
    poseMaximumDisplacement = 0.5,
    onCancel = function() return true end,
}))
check(Supervisor.transition(chair, "approaching") == true
        and Supervisor.transition(chair, "animating") == true
        and Supervisor.transition(chair, "waiting") == true,
    "chair rest enters the protected waiting pose")
chairActor.x = chairActor.x + 0.30
Supervisor.update(chairActor)
check(Supervisor.isCurrent(chair),
    "native chair settling must not cancel a seated companion")
chairActor.x = chairActor.x + 0.30
Supervisor.update(chairActor)
check(not Supervisor.isCurrent(chair),
    "real movement away from the chair still cancels the protected pose")

do
    local preemptActor = testActor("supervisor-preemption-reentrancy")
    local rejectOnce = true
    assert(Supervisor.begin(preemptActor, {
        owner = "work", action = "chop", priority = Supervisor.Priority.WORK,
        onCancel = function()
            if rejectOnce then rejectOnce = false return false end
            return true
        end,
    }))
    local survivalToken
    assert(Supervisor.queueUrgent(preemptActor, {
        owner = "survival", action = "flee", priority = Supervisor.Priority.SURVIVAL,
        dispatch = function(candidate)
            survivalToken = assert(Supervisor.begin(candidate, {
                owner = "survival", action = "flee",
                priority = Supervisor.Priority.SURVIVAL, ignoreRetry = true,
            }))
            assert(Supervisor.reserve(survivalToken, "door:1", "door"))
            return true, "flee_started"
        end,
    }))
    local follow, followReason = Supervisor.begin(preemptActor, {
        owner = "player", action = "follow", priority = Supervisor.Priority.PLAYER,
        ignoreRetry = true,
    })
    check(follow == nil
            and string.find(tostring(followReason), "actor_owned_after_preemption", 1, true) == 1
            and Supervisor.current(preemptActor) == survivalToken
            and Supervisor.reservationCount(preemptActor) == 1,
        "preemption re-reads ownership after an urgent dispatch instead of orphaning it")
    check(Supervisor.cancel(preemptActor, "fixture_done", nil, true) == true
            and Supervisor.leakedReservations() == 0,
        "the re-entrant urgent owner reaches a terminal phase and releases reservations")
end

do
    local rollbackActor = testActor("supervisor-rollback-quarantine")
    local resource, attempts, cleaned, urgentRuns = {}, 0, false, 0
    local rollbackToken = assert(Supervisor.begin(rollbackActor, {
        owner = "work", action = "partial_cleanup", ignoreRetry = true,
        allowedActions = { cleanup_move = true },
        onCancel = function()
            attempts = attempts + 1
            if attempts == 1 then error("cleanup interrupted after partial rollback") end
            cleaned = true
            return true, "cleanup_verified"
        end,
        cancelVerified = function() return cleaned == true end,
    }))
    assert(Supervisor.reserve(rollbackToken, resource, "exclusive fixture"))
    local cancelledRollback, rollbackReason = Supervisor.cancel(
        rollbackActor, "fixture_cancel", nil, false)
    local quarantineTransition, quarantineTransitionReason = Supervisor.transition(
        rollbackToken, "selected")
    local quarantineProgress, quarantineProgressReason = Supervisor.progress(
        rollbackToken, "must-not-progress")
    local quarantineReserve, quarantineReserveReason = Supervisor.reserve(
        rollbackToken, {}, "must-not-reserve")
    local quarantineRelease, quarantineReleaseReason = Supervisor.release(
        rollbackToken, resource, "must-not-release")
    local quarantineComplete, quarantineCompleteReason = Supervisor.complete(
        rollbackToken, "must-not-complete")
    local quarantineFail, quarantineFailReason = Supervisor.fail(
        rollbackToken, "must-not-fail")
    local quarantineMove, quarantineMoveReason = Supervisor.movementPermission(
        rollbackActor, "cleanup_move", { supervisorToken = rollbackToken })
    assert(Supervisor.queueUrgent(rollbackActor, {
        owner = "survival", action = "retreat_after_cleanup",
        dispatch = function() urgentRuns = urgentRuns + 1 return true, "retreat_started" end,
    }))
    local blockedOwner, blockedReason = Supervisor.begin(rollbackActor, {
        owner = "player", action = "replacement", priority = Supervisor.Priority.PLAYER,
        ignoreRetry = true,
    })
    check(cancelledRollback ~= true and rollbackReason == "rollback_failed"
            and Supervisor.current(rollbackActor) == rollbackToken
            and Supervisor.reservationCount(rollbackActor) == 1
            and urgentRuns == 0 and Supervisor.urgentStatus(rollbackActor).state == "queued"
            and blockedOwner == nil
            and (blockedReason == "rollback_recovery_pending"
                or string.find(tostring(blockedReason), "actor_owned_by", 1, true) ~= nil),
        "a throwing partial rollback quarantines actor and resources and blocks every successor: "
            .. tostring(cancelledRollback) .. "/" .. tostring(rollbackReason)
            .. " current=" .. tostring(Supervisor.current(rollbackActor) == rollbackToken)
            .. " reservations=" .. tostring(Supervisor.reservationCount(rollbackActor))
            .. " urgent=" .. tostring(urgentRuns) .. "/"
            .. tostring(Supervisor.urgentStatus(rollbackActor)
                and Supervisor.urgentStatus(rollbackActor).state)
            .. " blocked=" .. tostring(blockedOwner) .. "/" .. tostring(blockedReason))
    check(quarantineTransition ~= true
            and quarantineTransitionReason == "rollback_recovery_pending"
            and quarantineProgress ~= true
            and quarantineProgressReason == "rollback_recovery_pending"
            and quarantineReserve ~= true
            and quarantineReserveReason == "rollback_recovery_pending"
            and quarantineRelease ~= true
            and quarantineReleaseReason == "rollback_recovery_pending"
            and quarantineComplete ~= true
            and quarantineCompleteReason == "rollback_recovery_pending"
            and quarantineFail ~= true
            and quarantineFailReason == "rollback_recovery_pending"
            and quarantineMove ~= true
            and quarantineMoveReason == "rollback_recovery_pending"
            and Supervisor.current(rollbackActor) == rollbackToken
            and Supervisor.reservationCount(rollbackActor) == 1,
        "rollback quarantine blocks the former owner's mutation and movement APIs")
    SC_TEST_CLOCK = SC_TEST_CLOCK + 300
    local recovered, recoveryReason = Supervisor.update(rollbackActor)
    check(recovered == true and recoveryReason == "cancelled" and attempts == 2
            and cleaned == true and Supervisor.current(rollbackActor) == nil
            and Supervisor.reservationCount(rollbackActor) == 0 and urgentRuns == 1
            and Supervisor.urgentStatus(rollbackActor).state == "dispatched",
        "bounded rollback recovery releases ownership and dispatches queued urgent work once")

    local reconciledActor = testActor("supervisor-rollback-reconcile")
    local effectGone, cleanupCalls = false, 0
    local reconciledToken = assert(Supervisor.begin(reconciledActor, {
        owner = "work", action = "cleanup_then_throw", ignoreRetry = true,
        onCancel = function()
            cleanupCalls = cleanupCalls + 1
            effectGone = true
            error("callback threw after cleanup committed")
        end,
        cancelVerified = function() return effectGone == true, "effect_absent" end,
    }))
    assert(Supervisor.reserve(reconciledToken, {}, "reconciled fixture"))
    local reconciled, reconciledReason = Supervisor.cancel(
        reconciledActor, "fixture_reconcile", nil, false)
    check(reconciled == true and reconciledReason == "cancelled" and cleanupCalls == 1
            and Supervisor.current(reconciledActor) == nil
            and Supervisor.reservationCount(reconciledActor) == 0,
        "a cleanup that committed before throwing is reconciled by postcondition without replay")

    local unverifiedActor = testActor("supervisor-rollback-without-verifier")
    local unverifiedResource = {}
    local unverifiedToken = assert(Supervisor.begin(unverifiedActor, {
        owner = "work", action = "deterministic_cleanup_error", ignoreRetry = true,
        onCancel = function() error("deterministic cleanup failure") end,
    }))
    assert(Supervisor.reserve(unverifiedToken, unverifiedResource, "unverified fixture"))
    local unverifiedCancelled, unverifiedReason = Supervisor.cancel(
        unverifiedActor, "fixture_unverified", nil, false)
    local replacement, replacementReason = Supervisor.begin(unverifiedActor, {
        owner = "player", action = "replacement_after_failure", ignoreRetry = true,
    })
    check(unverifiedCancelled == true and unverifiedReason == "failed"
            and unverifiedToken.phase == "failed"
            and unverifiedToken.reason == "rollback_failed"
            and Supervisor.reservationCount(unverifiedActor) == 0
            and replacement ~= nil,
        "a throwing rollback without a verifier fails terminally and frees the actor: "
            .. tostring(unverifiedCancelled) .. "/" .. tostring(unverifiedReason)
            .. " replacement=" .. tostring(replacement) .. "/" .. tostring(replacementReason))
    assert(Supervisor.cancel(unverifiedActor, "fixture_done", nil, true))
end

local provider = {
    testOnly = true,
    isActor = function(_, candidate) return candidate ~= nil end,
    remove = function() return true end,
    retireDead = function() return true end,
}
check(SC.Actor._setProviderForTests(provider) == true,
    "actor cleanup fixture installs its bounded provider")
local removeActor = testActor("remove-cleanup")
removeActor.modData.SC_Id = "sc-remove-cleanup"
assert(SC.Registry.register(removeActor, { id = removeActor.modData.SC_Id }))
local removeCancelled = 0
local removeToken = assert(Supervisor.begin(removeActor, {
    owner = "work", action = "remove_cleanup", ignoreRetry = true,
    onCancel = function() removeCancelled = removeCancelled + 1 return true end,
}))
local removeResource = {}
Supervisor.reserve(removeToken, removeResource, "remove-resource")
check(Supervisor.actorStateCount(removeActor) >= 2,
    "live actor has explicit supervisor ownership state before retirement")
check(SC.Actor.remove(removeActor) == true
        and removeCancelled == 1 and Supervisor.current(removeActor) == nil
        and Supervisor.reservationCount(removeActor) == 0
        and Supervisor.leakedReservations() == 0
        and Supervisor.actorStateCount(removeActor) == 0,
    "actor removal cancels ownership and releases reservations exactly once")

local deadActor = testActor("death-cleanup")
deadActor.dead = true
deadActor.modData.SC_Id = "sc-death-cleanup"
assert(SC.Registry.register(deadActor, { id = deadActor.modData.SC_Id }))
local deathCancelled = 0
local deathToken = assert(Supervisor.begin(deadActor, {
    owner = "medical", action = "death_cleanup", ignoreRetry = true,
    onCancel = function() deathCancelled = deathCancelled + 1 return true end,
}))
Supervisor.reserve(deathToken, {}, "death-resource")
-- Camp chore items on the body are unmarked at death; a failure there is
-- tidying only and must never hold up the death itself.
local choreSwept
SC.Lifecycle.on("actor-retired-items", "base-fuel", function(actor)
    if actor ~= deadActor then return end
    choreSwept = actor
    error("fixture chore sweep failure")
end, { order = 10 })
local deadRetired = SC.Actor.retireDead(deadActor)
check(choreSwept == deadActor,
    "permanent death unmarks the camp chore items its body carries")
check(deadRetired == true
        and deathCancelled == 1 and Supervisor.current(deadActor) == nil
        and Supervisor.reservationCount(deadActor) == 0
        and Supervisor.leakedReservations() == 0,
    "permanent death cleanup releases actor-wide ownership and reservations")

local unloadActor = testActor("unload-cleanup")
unloadActor.modData.SC_Id = "sc-unload-cleanup"
assert(SC.Registry.register(unloadActor, { id = unloadActor.modData.SC_Id }))
local unloadCancelled = 0
local unloadToken = assert(Supervisor.begin(unloadActor, {
    owner = "downtime", action = "unload_cleanup", ignoreRetry = true,
    onCancel = function() unloadCancelled = unloadCancelled + 1 return true end,
}))
Supervisor.reserve(unloadToken, {}, "unload-resource")
check(SC.Actor.disposeAll() == true
        and unloadCancelled == 1 and Supervisor.current(unloadActor) == nil
        and Supervisor.reservationCount(unloadActor) == 0
        and Supervisor.leakedReservations() == 0,
    "world unload clears every per-actor owner before provider disposal")
SC.Registry.reset()

print("ACTION_SUPERVISOR_PASS assertions=" .. tostring(assertions))
