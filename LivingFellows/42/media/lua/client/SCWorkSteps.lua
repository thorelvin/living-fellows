-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local Steps = {}
SC.WorkSteps = Steps

-- Stock work never enters this module. The map contains only owned companion runs.
local active, activeCount = nil, 0
local speech, jobCancellation
local poseActions = {
    work_hands = "api_work_hands",
    search = "api_work_search",
    kneel = "api_work_kneel",
    read = "api_work_read",
    look_around = "room_sweep",
}
local moveKeys = { [1] = true, x = true, y = true, z = true }
local stepKeys = {
    pose = { [1] = true, [2] = true, [3] = true },
    wait = { [1] = true, [2] = true },
    say = { [1] = true, [2] = true },
    emote = { [1] = true, [2] = true },
}
local movementPhases = { approaching = true, animating = true }
local timeouts = { selected = 0, approaching = 0, animating = 0, waiting = 0 }
local arrival = { targetKind = "position", distance = 1.5 }
local maxSteps, maxDurationMs, moveTimeoutMs = 16, 30000, 60000
local routeIntervalMs, maxActivityDurationMs = 250, 1200000
-- A stock emote plays about two seconds; the looped ones are released later.
local emoteMs, loopedEmoteMs = 2000, { clap = 2300, surrender = 3000 }

local function wholeNumber(value, lower, upper)
    return type(value) == "number" and value >= lower and value <= upper and value % 1 == 0
end

local function coordinate(value)
    return type(value) == "number" and value >= -1000000 and value <= 1000000
end

local function reachable(step)
    return SC.BaseLife and SC.BaseLife.withinWorkReach(step) == true
end

-- Copy and validate at admission. Restore can check shape before the camp has
-- been published. The executor always rechecks live reach before moving.
local function copySteps(steps, requireReach, moveName, allowEmote)
    if type(steps) ~= "table" or getmetatable(steps) ~= nil then return nil, "invalid_steps" end
    local count = 0
    for key in pairs(steps) do
        if not wholeNumber(key, 1, 1000000) then return nil, "invalid_steps" end
        if key > maxSteps then return nil, "step_limit" end
        count = count + 1
    end
    if count == 0 then return nil, "invalid_steps" end
    local result = {}
    for index = 1, count do
        local step = steps[index]
        local name = type(step) == "table" and getmetatable(step) == nil and step[1] or nil
        local keys = name == moveName and moveKeys or stepKeys[name]
        if not keys or name == "emote" and not allowEmote then return nil, "invalid_steps" end
        for key in pairs(step) do
            if not keys[key] then return nil, "invalid_steps" end
        end
        if name == moveName then
            if not coordinate(step.x) or not coordinate(step.y) or not wholeNumber(step.z, -32, 32) then
                return nil, "invalid_steps"
            end
            if requireReach and not reachable(step) then return nil, "addon_target_out_of_reach" end
            result[index] = { "moveTo", x = step.x, y = step.y, z = step.z }
        elseif name == "pose" then
            if not poseActions[step[2]] then return nil, "unknown_pose" end
            if not wholeNumber(step[3], 1, maxDurationMs) then return nil, "invalid_steps" end
            result[index] = { name, step[2], step[3] }
        elseif name == "wait" then
            if not wholeNumber(step[2], 1, maxDurationMs) then return nil, "invalid_steps" end
            result[index] = { name, step[2] }
        elseif name == "emote" then
            if not SC.Relationship or not SC.Relationship.isEmote(step[2]) then return nil, "unknown_emote" end
            result[index] = { name, step[2] }
        else
            local topic = step[2]
            if type(topic) ~= "string" or #topic > 112
                or not string.match(topic, "^[%w_%.%-][%w_:%.%-]*$") then
                return nil, "invalid_steps"
            end
            result[index] = { name, topic }
        end
    end
    return result
end

function Steps.copy(steps, requireReach)
    return copySteps(steps, requireReach, "moveTo", true)
end

-- API 1.4 plans may add { "emote", name } steps.
function Steps.copyPlan(steps, allowEmote)
    -- The public token changes independently of stored plans and their runner.
    return copySteps(steps, true, "move_to", allowEmote == true)
end

-- This is wired only by LF's API adapter. A step never executes add-on code.
function Steps.bindSpeech(say)
    if type(say) ~= "function" or speech then return false end
    speech = say
    return true
end

function Steps.bindJobCancellation(observer)
    if type(observer) ~= "function" or jobCancellation then return false end
    jobCancellation = observer
    return true
end

local function releaseRoute(actor, run, reason)
    local navigation = SC.Navigation
    local route = navigation and navigation.peek(actor)
    if not route or route.actionTokenSerial ~= run.token.serial then return true end
    local stopped, why = navigation.cancel(actor, reason)
    return stopped == true and why ~= "ladder_finishing", why
end

local function releaseVisual(actor, run, reason)
    if not run.visual then return true end
    local released, why = SC.NativeActions.cancelVisualOwned(actor, run.visual, reason)
    if released then run.visual = nil end
    return released, why
end

local function releaseStep(actor, run, reason)
    local route, why = releaseRoute(actor, run, reason)
    if route ~= true then return false, why end
    return releaseVisual(actor, run, reason)
end

local function forget(actor, run)
    if not active or active[actor] ~= run then return end
    active[actor] = nil
    activeCount = activeCount - 1
    if activeCount == 0 then active = nil end
end

local function rememberRun(actor, id, token)
    local run = {
        id = id, token = token, index = 1, candidates = {},
        moveIntent = {
            action = "move", arrivalDistance = 0.75, supervisorToken = token,
            continuousApproach = true, workCampOnly = true, workReach = true,
        },
        poseIntent = { supervisorToken = token, downtime = true },
        emoteIntent = { action = "hand_signal", supervisorToken = token },
    }
    if not active then active = {} end
    active[actor] = run
    activeCount = activeCount + 1
    return run
end

local function retiring(reason)
    return reason == "explicit actor removal" or reason == "death roster cleanup"
        or reason == "actor_unload"
end

local function cancelOwned(actor, reason, token)
    local run = active and active[actor]
    if not run or run.token ~= token then return true end
    local released, why = releaseStep(actor, run, reason)
    if released or retiring(reason) then forget(actor, run) end
    if released and jobCancellation then
        SC.Call.checked("work-steps", "cancelled", jobCancellation, actor, run.id, reason)
    end
    return released, why
end

function Steps.hasActive()
    return activeCount > 0
end

function Steps.owns(actor, runId)
    local run = active and actor and active[actor]
    return run ~= nil and (runId == nil or run.id == runId) and SC.ActionSupervisor.isCurrent(run.token)
end

function Steps.ownsAdopted(actor, runId)
    local run = active and actor and active[actor]
    return run ~= nil and run.adopted == true and (runId == nil or run.id == runId)
        and SC.ActionSupervisor.isCurrent(run.token)
end

-- The native downtime owner stays responsible for furniture and for the token.
-- Enrol now so persistence can cancel even while the companion is approaching.
function Steps.adopt(actor, runId, token)
    local supervisor = SC.ActionSupervisor
    if type(runId) ~= "string" or #runId > 120 or string.sub(runId, 1, 9) ~= "activity:"
        or #runId == 9 or type(token) ~= "table" or token.actor ~= actor or token.owner ~= "downtime"
        or not supervisor or not supervisor.isCurrent(token) then return false, "work_step_owner_lost" end
    local run = active and active[actor]
    if run then
        if run.adopted and run.id == runId and run.token == token then return true end
        return false, "actor_busy"
    end
    run = rememberRun(actor, runId, token)
    run.adopted = true
    return true
end

-- Called by the parent on completion or cancellation. Do not recursively
-- cancel the supervisor, including while inside its native rollback callback.
function Steps.detach(actor, runId, reason, keepEnrollment)
    local run = active and actor and active[actor]
    if not run or not run.adopted or run.id ~= runId then return true end
    if keepEnrollment == true then run.detaching = true end
    local released, why = releaseStep(actor, run, reason or "work_steps_released")
    if retiring(reason) or released and keepEnrollment ~= true then forget(actor, run) end
    return released, why
end

function Steps.poseAvailableForPlace(pose, place)
    if place == "point" then return poseActions[pose] ~= nil end
    return (place == "seat" or place == "floor")
        and (pose == "work_hands" or pose == "search" or pose == "read")
end

-- Internal callers can keep the handle while higher-priority game work
-- interrupts the token. The handle is never passed to an add-on.
function Steps.status(run)
    local token = run and run.token
    if not token then return "failed", "work_step_handle_missing" end
    if token.terminalAt then return token.phase, token.reason end
    if not SC.ActionSupervisor.isCurrent(token) then return "cancelled", "work_step_owner_lost" end
    return "running", token.reason
end

function Steps.cancelActor(actor, reason)
    local run = active and actor and active[actor]
    if not run then return true end
    local supervisor = SC.ActionSupervisor
    if not supervisor.isCurrent(run.token) then
        if run.adopted then return Steps.detach(actor, run.id, reason) end
        return cancelOwned(actor, reason or "work_steps_cancelled", run.token)
    end
    return supervisor.cancel(actor, reason or "work_steps_cancelled")
end

function Steps.cancel(actor, runId, reason)
    local run = active and actor and active[actor]
    if not run or run.id ~= runId then return true end
    return Steps.cancelActor(actor, reason)
end

function Steps.cancelAll(reason)
    if not active then return true end
    for actor in pairs(active) do
        local cancelled, why = Steps.cancelActor(actor, reason)
        if cancelled ~= true then return false, why end
    end
    return true
end

local function failRun(actor, run, reason)
    run.failure = reason
    local cleared, why = releaseStep(actor, run, reason)
    if cleared ~= true then return "running", why end
    if run.adopted then return "failed", reason end
    local failed, failure = SC.ActionSupervisor.fail(run.token, reason)
    if failed then
        forget(actor, run)
        return "failed", reason
    end
    return "running", failure
end

local function finishStep(actor, run)
    run.finishing = true
    local supervisor = SC.ActionSupervisor
    local cleared, reason = releaseStep(actor, run, "work_step_finished")
    if cleared ~= true then return "running", reason end
    if run.token.phase == "animating" then
        local marked, why = supervisor.markVisualVerified(run.token)
        if marked ~= true then return "running", why end
    end
    if not run.adopted and run.index == #run.steps then
        local completed, why = supervisor.complete(run.token, "work_steps_completed")
        if completed then
            forget(actor, run)
            return "completed", "work_steps_completed"
        end
        return "running", why
    end
    local waiting, why = supervisor.transition(run.token, "waiting")
    if waiting ~= true then return "running", why end
    if not run.adopted then run.index = run.index + 1 end
    run.startedAt, run.nextPollAt, run.turn, run.spoken, run.finishing = nil, nil, nil, nil, nil
    run.emoted = nil
    run.candidates[1] = nil
    return run.adopted and "step_complete" or "running"
end

local function moveTo(actor, run, step, now)
    if now - run.startedAt >= moveTimeoutMs then return failRun(actor, run, "work_step_move_timeout") end
    local camp, watch = SC.BaseLife, SC.BaseWatch
    local indoorReason
    if run.campJob or run.adopted then
        if watch and type(watch.isLeader) == "function" and watch.isLeader(actor) == true then
            indoorReason = "base_watch_indoor_duty"
        elseif camp and camp.outdoorNightRestricted and camp.outdoorNightRestricted() == true then
            indoorReason = "outdoor_night"
        end
    end
    local indoorOnly = indoorReason ~= nil
    if (run.moveIntent.workIndoorOnly == true) ~= indoorOnly then
        -- A reused search or installed path may still carry its previous policy.
        local released, why = releaseRoute(actor, run, "indoor_work_policy_changed")
        if released ~= true then return "running", why end
        run.moveIntent.workIndoorOnly, run.nextPollAt = indoorOnly, now
    end
    local arrived = SC.GameplayUtil.arrived(actor, step, arrival)
    if not arrived and now < run.nextPollAt then return "running" end
    if not reachable(step) then return failRun(actor, run, "addon_target_out_of_reach") end
    if indoorOnly then
        if camp.isOutdoorSquare(step) ~= false then
            if run.adopted then return failRun(actor, run, indoorReason) end
            local cancelled, why = Steps.cancel(actor, run.id, indoorReason)
            if cancelled == true then return Steps.status(run) end
            return "running", why
        end
        arrived = arrived and camp.isOutdoorSquare(actor) == false
    end
    if arrived then return finishStep(actor, run) end
    run.nextPollAt = now + routeIntervalMs
    local square = SC.GameplayUtil.gridSquare(step.x, step.y, step.z)
    if not square then return "running", "work_step_destination_unloaded" end
    local navigation = SC.Navigation
    if not navigation then return failRun(actor, run, "navigation_unavailable") end
    run.candidates[1] = square
    local accepted, why = navigation.requestAny(actor, run.candidates, "walk", run.moveIntent)
    if accepted ~= true then return "running", why end
    return "running"
end

local function facing(actor)
    local utility = SC.GameplayUtil
    local x = utility.call(actor, "getForwardDirectionX")
    local y = utility.call(actor, "getForwardDirectionY")
    if not coordinate(x) or not coordinate(y) or x * x + y * y < 0.000001 then return nil end
    return x, y
end

local function lookAround(actor, run, step, now)
    local intent = run.poseIntent
    if run.turn == nil then
        local forwardX, forwardY = facing(actor)
        if forwardX == nil then return failRun(actor, run, "work_step_facing_unavailable") end
        intent.sweepForwardX, intent.sweepForwardY, intent.sweepSide = forwardX, forwardY, "left"
        local accepted, reason = SC.GameplayUtil.move(actor, "walk", intent)
        if not accepted then return failRun(actor, run, reason or "work_step_turn_rejected") end
        run.turn = 1
    end
    local elapsed = now - run.startedAt
    local x, y = facing(actor)
    local dot = x and (-intent.sweepForwardY * x + intent.sweepForwardX * y) or 0
    if run.turn == 1 and elapsed >= step[3] / 2 and dot >= 0.75 then
        intent.sweepSide = "right"
        local accepted, reason = SC.GameplayUtil.move(actor, "walk", intent)
        if not accepted then return failRun(actor, run, reason or "work_step_turn_rejected") end
        run.turn = 2
    end
    if elapsed < step[3] then return "running" end
    if run.turn == 2 and dot <= -0.75 then return finishStep(actor, run) end
    return failRun(actor, run, "work_step_turn_timeout")
end

local function pose(actor, run, step, now)
    local native = SC.NativeActions
    if not native then return failRun(actor, run, "native_actions_unavailable") end
    local action = poseActions[step[2]]
    if action == "room_sweep" then return lookAround(actor, run, step, now) end
    if not run.visual then
        local previous = native.visualToken(actor)
        if previous then return failRun(actor, run, "actor_busy") end
        local accepted, reason = SC.GameplayUtil.move(actor, "walk", run.poseIntent)
        run.visual = native.visualToken(actor, action)
        if accepted ~= true or not run.visual then
            return failRun(actor, run, reason or "work_step_pose_rejected")
        end
    end
    if native.visualCompleted(actor, run.visual, action) then return finishStep(actor, run) end
    local status = native.visualStatus(actor)
    if now - run.startedAt >= step[3] then
        if native.visualStarted(actor, run.visual, action) then return finishStep(actor, run) end
        return failRun(actor, run, "work_step_pose_timeout")
    end
    if status ~= "active" then return failRun(actor, run, "work_step_pose_interrupted") end
    return "running"
end

-- The owner's token admits this one hand signal while the step animates.
local function emote(actor, run, step, now)
    if not run.emoted then
        run.emoted = true
        run.emoteIntent.emote = step[2]
        local accepted = SC.GameplayUtil.move(actor, "walk", run.emoteIntent)
        if accepted ~= true then return failRun(actor, run, "work_step_emote_rejected") end
    end
    if now - run.startedAt < (loopedEmoteMs[step[2]] or emoteMs) then return "running" end
    return finishStep(actor, run)
end

local function advance(actor, run, current)
    local utility, supervisor = SC.GameplayUtil, SC.ActionSupervisor
    if not supervisor.isCurrent(run.token) then
        if run.adopted then return "failed", "work_step_owner_lost" end
        cancelOwned(actor, "work_step_owner_lost", run.token)
        return Steps.status(run)
    end
    if run.failure then return failRun(actor, run, run.failure) end
    if run.finishing then return finishStep(actor, run) end
    local step, now = run.steps[run.index], current or utility.nowMs()
    local name = step[1]
    if not run.startedAt then
        local phase = name == "moveTo" and "approaching"
            or (name == "pose" or name == "emote") and "animating" or "waiting"
        local entered, why = supervisor.transition(run.token, phase)
        if entered ~= true then return "running", why end
        if name == "pose" then
            local expected, reason = supervisor.expectVisual(run.token)
            if expected ~= true then return "running", reason end
            run.poseIntent.action, run.poseIntent.durationMs = poseActions[step[2]], step[3]
        end
        run.startedAt, run.nextPollAt = now, now
    end
    if name == "moveTo" then return moveTo(actor, run, step, now) end
    if name == "pose" then return pose(actor, run, step, now) end
    if name == "emote" then return emote(actor, run, step, now) end
    if name == "wait" then
        if now - run.startedAt < step[2] then return "running" end
    elseif speech and not run.spoken then
        run.spoken = true
        speech(run.owner, actor, step[2])
    end
    return finishStep(actor, run)
end

function Steps.runAdopted(actor, runId, point, pose, durationMs, place)
    local run = active and actor and active[actor]
    if not run or not run.adopted or run.id ~= runId or not SC.ActionSupervisor.isCurrent(run.token) then
        return "failed", "work_step_owner_lost"
    end
    if run.bodyComplete then return "completed", "work_steps_completed" end
    if run.failure then return failRun(actor, run, run.failure) end
    if run.detaching then return "running", "work_step_release_pending" end
    if not run.steps then
        if not Steps.poseAvailableForPlace(pose, place) then
            return failRun(actor, run, "pose_unavailable_for_place")
        end
        if not wholeNumber(durationMs, 1, maxActivityDurationMs) then
            return failRun(actor, run, "invalid_steps")
        end
        run.bodyPose, run.bodyDuration = { "pose", pose }, durationMs
        if place == "point" then
            if type(point) ~= "table" or getmetatable(point) ~= nil then
                return failRun(actor, run, "invalid_steps")
            end
            local steps, why = Steps.copy({ { "moveTo", x = point.x, y = point.y, z = point.z } }, true)
            if not steps then return failRun(actor, run, why) end
            run.steps = steps
        else
            if point ~= nil then return failRun(actor, run, "invalid_steps") end
            run.steps = { run.bodyPose }
        end
    end

    local now = SC.GameplayUtil.nowMs()
    local body = run.steps[1] == run.bodyPose
    if body and not run.startedAt then
        run.bodyDeadline = run.bodyDeadline or now + run.bodyDuration
        local remaining = run.bodyDeadline - now
        if remaining <= 0 then
            if not run.bodyVerified then return failRun(actor, run, "work_step_pose_timeout") end
            run.bodyComplete = true
            return "completed", "work_steps_completed"
        end
        run.bodyPose[3] = math.min(maxDurationMs, remaining)
    end

    local outcome, reason = advance(actor, run, now)
    if outcome ~= "step_complete" then return outcome, reason end
    if not body then
        run.steps[1] = run.bodyPose
        run.bodyDeadline = now + run.bodyDuration
    else
        run.bodyVerified = true
        if now >= run.bodyDeadline then
            run.bodyComplete = true
            return "completed", "work_steps_completed"
        end
    end
    return "running"
end

function Steps.run(actor, runId, steps, owner, label)
    if not actor then return "failed", "invalid_companion" end
    local run = active and active[actor]
    if run then
        if run.adopted or run.id ~= runId or run.owner ~= owner then return "failed", "actor_busy" end
    else
        if type(runId) ~= "string" or #runId == 0 or #runId > 120
            or type(owner) ~= "string" or #owner < 3 or #owner > 48
            or not string.match(owner, "^[a-z0-9%.%-]+$") then
            return "failed", "invalid_work_step_owner"
        end
        local utility, supervisor = SC.GameplayUtil, SC.ActionSupervisor
        if not utility or not utility.isCompanion(actor) or utility.isDead(actor) then
            return "failed", "invalid_companion"
        end
        if not supervisor then return "failed", "action_supervisor_unavailable" end
        if supervisor.peekOwner(actor) then return "failed", "actor_busy" end
        local validated, why = Steps.copy(steps, true)
        if not validated then return "failed", why end
        local token = supervisor.begin(actor, {
            owner = "api.work:" .. owner, action = "api_work_steps",
            targetKey = runId, targetLabel = label,
            priority = supervisor.Priority.WORK, onCancel = cancelOwned, ignoreRetry = true,
            allowedMovementPhases = movementPhases, deadlines = timeouts,
        })
        if not token then return "failed", "actor_busy" end
        run = rememberRun(actor, runId, token)
        run.owner, run.steps = owner, validated
        run.campJob = string.sub(runId, 1, 4) == "job:"
    end
    local outcome, reason = advance(actor, run)
    return outcome, reason, run
end

return Steps
