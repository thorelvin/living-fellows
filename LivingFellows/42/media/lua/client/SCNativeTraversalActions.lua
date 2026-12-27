-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows

SC.NativeTraversalActions = SC.NativeTraversalActions or {}
local Traversal = SC.NativeTraversalActions
local context
local pending = setmetatable({}, { __mode = "k" })
local tallFenceRetryAt = setmetatable({}, { __mode = "k" })
local lastWallClimbReactionAt = -math.huge

function Traversal.configure(value)
    assert(type(value) == "table", "native traversal context is required")
    context = value
    return Traversal
end

local function invoke(object, name, ...)
    return context.invoke(object, name, ...)
end

local function useProvider(provider, operation, ...)
    return context.useProvider(provider, operation, ...)
end

local function nowMs()
    return SC.GameplayUtil and SC.GameplayUtil.nowMs() or getTimestampMs()
end

function Traversal.tallFenceRetryPending(actor, current)
    local retryAt = tallFenceRetryAt[actor]
    return retryAt ~= nil and (current or nowMs()) < retryAt
end

local function climbing(actor)
    local observed, active = invoke(actor, "isCompanionTraversalActive")
    if observed and type(active) == "boolean" then return active end
    -- B42's isClimbing() is a legacy boolean, not a StateMachine query.
    -- Fence/wall/window states set their own animation variables without
    -- setting that field, so observing only it cancels genuine vaults.
    local _, nativeState = invoke(actor, "getCurrentState")
    local stateName = SC.GameplayUtil and SC.GameplayUtil.objectLabel(nativeState) or tostring(nativeState)
    local _, actionState = invoke(actor, "getCompanionActionStateName")
    local names = string.lower(tostring(stateName) .. ":" .. tostring(actionState))
    for _, name in ipairs({ "climboverfence", "climboverwall", "climbthroughwindow",
        "climbfence", "climbwall", "climbwindow", "climbsheetrope",
        "climbdownsheetrope", "climbrope", "climbdownrope", "climbstate", "climbdownstate" }) do
        if string.find(names, name, 1, true) then return true end
    end
    local ok, value = invoke(actor, "isClimbing")
    if ok and value == true then return true end
    ok, value = invoke(actor, "isClimbingRope")
    return ok and value == true
end

local function position(actor)
    local _, x = invoke(actor, "getX")
    local _, y = invoke(actor, "getY")
    local _, z = invoke(actor, "getZ")
    return tonumber(x), tonumber(y), tonumber(z)
end

local function effectDone(record)
    local methodName = ({ open_window = "IsOpen", smash_window = "isSmashed",
        remove_glass = "isGlassRemoved" })[record.action]
    if not methodName then return false end
    local ok, result = invoke(record.object, methodName)
    return ok and result == true
end

-- A climb submitted through an open window may sit in the native event queue
-- for a frame or two.  Re-read the portal before the animation owns the actor;
-- another survivor can close the window during that gap.  Unknown native state
-- remains admissible so compatibility adapters without every getter do not fail
-- closed on an observation we could not make.
local function windowClimbStillValid(record)
    if record.action ~= "climb_window" or record.object == nil then return true end
    if record.hoppableThumpable == true then
        local observed, climbable = invoke(record.object, "canClimbOver", record.actor)
        return not observed or climbable == true
    end
    local openObserved, open = invoke(record.object, "IsOpen")
    if not openObserved then openObserved, open = invoke(record.object, "isOpen") end
    if openObserved and open == true then return true end
    local smashedObserved, smashed = invoke(record.object, "isSmashed")
    if smashedObserved and smashed == true then
        local glassObserved, glassRemoved = invoke(record.object, "isGlassRemoved")
        return not glassObserved or glassRemoved == true
    end
    if openObserved and smashedObserved then return false end
    return true
end

local function windowAnimationActive(actor, action)
    if action == "remove_glass" then
        local visual = SC.NativeActions
        if visual and type(visual.visualStatus) == "function" then
            return visual.visualStatus(actor, "remove_broken_glass") == "active"
        end
        return false
    end
    local observed, active = invoke(actor, "isCompanionTraversalActive")
    if observed and type(active) == "boolean" then return active end
    local flag = action == "open_window" and "bOpenWindow" or "bSmashWindow"
    local ok, value = invoke(actor, "getVariableBoolean", flag)
    if ok and value == true then return true end
    local _, nativeState = invoke(actor, "getCurrentState")
    local stateName = SC.GameplayUtil and SC.GameplayUtil.objectLabel(nativeState) or tostring(nativeState)
    local _, actionState = invoke(actor, "getCompanionActionStateName")
    local names = string.lower(tostring(stateName) .. ":" .. tostring(actionState))
    return string.find(names, "openwindow", 1, true) ~= nil
        or string.find(names, "smashwindow", 1, true) ~= nil
end

local function cancelNative(actor, record, current)
    if current < (record.cancelNextAt or 0) then return false end
    record.cancelNextAt = current + 250
    if record.action == "remove_glass" then
        local visual = SC.NativeActions
        if visual and type(visual.cancelVisual) == "function" then
            return visual.cancelVisual(actor, "glass_removal_interrupted") == true
        end
        return false
    end
    local methodName = "cancelCompanionStuckClimb"
    if SC.GameplayUtil and SC.GameplayUtil.hasMethod(actor, "cancelCompanionTraversal") then
        methodName = "cancelCompanionTraversal"
    elseif record.effectOnly then
        -- The legacy climb-only adapter cannot cancel window opening/smashing.
        return false
    end
    local ok, cancelled = invoke(actor, methodName)
    return ok and cancelled == true
end

-- Tall-wall success and struggle are separate vanilla rolls. Keep the values
-- captured at dispatch so the reaction still matches the animation after
-- ClimbOverWallState clears its variables on exit. Speech is deliberately a
-- terminal side effect: it never owns movement and cannot delay urgent combat.
local function considerWallClimbReaction(record, current)
    if record.action ~= "climb_wall" or record.reactionConsidered == true
        or (record.phase ~= "completed" and record.phase ~= "failed") then return end
    record.reactionConsidered = true
    -- The vanilla roll predicts the animation branch, but the terminal native
    -- observation is authoritative. A timeout or same-side landing must never
    -- speak a success line merely because the initial roll succeeded.
    local outcome = record.phase == "failed" and "fail" or record.wallClimbOutcome
    if record.phase == "completed" and outcome == "fail" then outcome = "success" end
    if outcome ~= "success" and outcome ~= "struggle" and outcome ~= "fail" then return end

    local commands = SC.role("orders")
    local state
    if type(commands) == "table" and type(commands.peek) == "function" then
        local ok, value = pcall(commands.peek, record.actor)
        if ok and type(value) == "table" then state = value end
    end
    if type(state) ~= "table" or state.recruited ~= true or state.order == "retreat" then return end
    local token = record.supervisorToken
    local critical = SC.ActionSupervisor and SC.ActionSupervisor.Priority
        and tonumber(SC.ActionSupervisor.Priority.COMBAT_RESCUE) or 500
    if type(token) == "table" and (tonumber(token.priority) or 0) >= critical then return end

    local dialogue = SC.role("companionSpeech")
    local utility = SC.GameplayUtil
    if type(dialogue) ~= "table" or type(dialogue.say) ~= "function"
        or type(utility) ~= "table" or type(utility.stableHash) ~= "function" then return end
    local actorGap = SC.Config.get("wallClimbReactionActorCooldownMs")
    if type(dialogue.lastSpokenAt) == "function"
        and current - (tonumber(dialogue.lastSpokenAt(record.actor)) or -math.huge)
            < actorGap then return end
    if current - lastWallClimbReactionAt
        < SC.Config.get("wallClimbReactionGroupCooldownMs") then return end

    local chance = math.max(0, math.min(100,
        SC.Config.get("wallClimbReactionChancePercent")))
    local salt = tostring(utility.idOf(record.actor)) .. ":wall-climb:"
        .. outcome .. ":" .. tostring(record.startedAt)
    if utility.stableHash(salt) % 100 >= chance then return end
    local topic = "traversal.wall." .. outcome
    local spoken = dialogue.say(record.actor, topic, nil, nil, {
        state = state, recentLimit = 4, salt = salt,
    })
    if spoken == true then lastWallClimbReactionAt = current end
end

-- Build 42 clears every ActionContext event at the end of each update
-- (ActionContext.postUpdateInternal -> clearActionContextEvents). The stock
-- graph drops a traversal event if the current state has no matching
-- transition. In particular, stopping at a window can leave the last
-- movement state in charge for another update. Only idle accepts opening.
local traversalAcceptingStates = {
    climb_fence = { idle = true, movement = true, run = true, sprint = true, climbrope = true },
    climb_wall = { idle = true, movement = true, run = true },
    climb_window = { idle = true, movement = true, climbrope = true,
        openwindow = true, smashwindow = true },
    open_window = { idle = true },
    climb_ladder = { idle = true },
    climb_down_ladder = { idle = true },
}

-- Returns the current action state when it cannot consume the event,
-- or nil when submission is safe or the state is not observable (adapters).
local function traversalStateBlocker(actor, action)
    local accepting = traversalAcceptingStates[action]
    if accepting == nil then return nil end
    local observed, name = invoke(actor, "getCompanionActionStateName")
    if not observed or type(name) ~= "string" or name == "" then return nil end
    local state = string.lower(name)
    if accepting[state] then return nil end
    return state
end

local function startTimeoutMs(effectOnly)
    if effectOnly then return SC.Config.get("nativeTraversalEffectStartTimeoutMs") end
    return SC.Config.get("nativeTraversalStartTimeoutMs")
end

local function finishTimeoutMs(rope)
    if rope then return SC.Config.get("nativeTraversalRopeTimeoutMs") end
    return SC.Config.get("nativeTraversalTimeoutMs")
end

-- Submit a deferred climb once the stock graph can consume its event. The
-- wait is bounded by the original start lease; a submitted climb receives a
-- fresh lease so a late submission is not mistaken for a failed start.
local function submitDeferred(actor, record, current)
    if current >= record.startDeadline then
        record.deferredSubmit = nil
        record.phase, record.finishedAt = "failed", current
        record.reason = "traversal_start_timeout:" .. record.action
        return record.phase, record.reason
    end
    local blocker = traversalStateBlocker(actor, record.action)
    if blocker ~= nil then
        record.deferredState = blocker
        return "starting", record.reason
    end
    local submit = record.deferredSubmit
    record.deferredSubmit, record.deferredState = nil, nil
    local submitted, failure, outcome = submit()
    if not submitted then
        if failure=="window_verification_pending" and current<record.startDeadline then
            record.deferredSubmit=submit
            return "starting",failure
        end
        record.phase, record.finishedAt = "failed", current
        record.reason = tostring(failure or ("native " .. record.action .. " submission failed"))
        return record.phase, record.reason
    end
    if record.kind == "ladder" then record.ladderRollback = outcome
    else record.wallClimbOutcome = outcome end
    record.x, record.y, record.z = position(actor)
    record.startDeadline = current + startTimeoutMs(record.effectOnly)
    record.finishDeadline = current + finishTimeoutMs(record.rope)
    record.reason = "traversal_starting:" .. record.action
    return nil
end

local ladderDescentOffsets = {
    N = { .5, .7 }, S = { .5, .2 }, E = { .2, .5 }, W = { .8, .5 },
}

function Traversal.ladderPose(link, down)
    if type(link) ~= "table" then return nil end
    local x, y, z = position(down and link.top or link.bottom)
    local offset = down and ladderDescentOffsets[link.facing] or { .5, .5 }
    if not x or not offset then return nil end
    return math.floor(x) + offset[1], math.floor(y) + offset[2], math.floor(z)
end

local function ladderLandingStatus(square, radius)
    local bridge = rawget(_G, "SCBridge")
    if not bridge or not SC.Call then return "unknown" end
    local called, status = SC.Call.static(bridge, "ladderLandingStatus", square, radius)
    return called and status or "unknown"
end

local function ladderLandingClear(square, radius, dangerReason)
    local status = ladderLandingStatus(square, radius)
    if status == "clear" then return true end
    return false, status == "danger" and dangerReason or "ladder_danger_unassessed"
end

local function ladderGeometry(actor, link, down)
    local topology = SC.Topology
    if not topology or not topology.ladderLink or type(link) ~= "table" then
        return false, "ladder_unavailable"
    end
    local result, reason = topology.ladderLink(down and link.top or link.bottom, actor)
    if not result then return false, reason end
    if result.key ~= link.key or result.bottom ~= link.bottom or result.top ~= link.top
        or result.upObject ~= link.upObject or result.downObject ~= link.downObject then
        return false, "ladder_shaft_changed"
    end
    return true
end

function Traversal.ladderSafety(actor, link, down, intent)
    local valid, reason = ladderGeometry(actor, link, down)
    if not valid then return false, reason end
    local utility = SC.GameplayUtil
    local _, vehicle = invoke(actor, "getVehicle")
    local _, animals = invoke(actor, "getAttachedAnimals")
    if vehicle ~= nil or select(2, invoke(actor, "isDraggingCorpse")) == true
        or select(2, invoke(actor, "isBeingGrappled")) == true
        or select(2, invoke(actor, "isPerformingGrappleAnimation")) == true
        or select(2, invoke(actor, "isCompanionExclusiveGrappleActive")) == true
        or select(2, invoke(actor, "isCompanionNativeReactionActive")) == true
        or (animals ~= nil and utility.listSize(animals) > 0) then
        return false, "ladder_actor_busy"
    end
    local escaping = not down and type(intent) == "table" and intent.ladderEscape == true
    if not escaping then
        local clear, why = ladderLandingClear(link.bottom, down and 8 or 2, "ladder_danger_below")
        if not clear then return false, why end
    end
    if not down then
        return ladderLandingClear(link.top, escaping and 4 or 0, "ladder_danger_above")
    end
    return true
end

local function ladderAtFooting(actor, square)
    local utility = SC.GameplayUtil
    local x, y, z = position(actor)
    if x == nil or z == nil or math.abs(z - math.floor(z + .5)) > .04 then return false end
    local current = utility.gridSquare(x, y, z + .04)
    if current == nil or (square ~= nil and current ~= square) then return false end
    return select(2, invoke(current, "TreatAsSolidFloor")) == true
        and select(2, invoke(actor, "isFalling")) ~= true
        and select(2, invoke(actor, "isbFalling")) ~= true
end

local function ladderRollback(record)
    local rollback = record.ladderRollback
    record.ladderRollback = nil
    if rollback then rollback() end
end

local function finishLadder(record, phase, reason, current)
    record.phase, record.reason, record.finishedAt = phase, reason, current
    return phase, reason, record
end

local function ladderState(actor)
    -- The isClimbingLadder getters contain queued swing data too. Require the
    -- corresponding native action graph to be running before treating it as entry.
    local _, action = invoke(actor, "getCompanionActionStateName")
    local _, state = invoke(actor, "getCurrentState")
    local actionName = string.lower(tostring(action or ""))
    local stateName = string.lower(tostring(state or ""))
    if select(2, invoke(actor, "isClimbingLadder")) == true
        and (actionName == "climbladder" or string.find(stateName, "climbstate", 1, true)) then
        return "up"
    end
    if select(2, invoke(actor, "isClimbingDownLadder")) == true
        and (actionName == "climbladderdown" or string.find(stateName, "climbdownstate", 1, true)) then
        return "down"
    end
end

local function pollLadder(actor, record, current)
    local state = ladderState(actor)
    local _, protected = invoke(actor, "isCompanionVerticalClimbProtected")
    local link = record.ladderLink
    if record.phase == "starting" and not state then
        if not record.ladderCheckAt or current >= record.ladderCheckAt then
            record.ladderCheckAt = current + 250
            local valid, why = Traversal.ladderSafety(actor, link, record.ladderDown, record.ladderIntent)
            if not valid then record.ladderPreEntryFailure = why end
        end
        local failure = record.ladderPreEntryFailure
            or current >= record.startDeadline and "ladder_start_timeout"
        if failure then
            if cancelNative(actor, record, current) then
                ladderRollback(record)
                return finishLadder(record, "failed", failure, current)
            end
            record.reason = "ladder_recovery_pending"
        end
        return record.phase, record.reason, record
    end

    if state then
        record.phase, record.observedAt = "active", record.observedAt or current
        record.ladderRollback = nil
        local _, _, height = position(actor)
        if height and (not record.ladderProgressZ or math.abs(height - record.ladderProgressZ) >= .03) then
            record.ladderProgressZ, record.ladderProgressAt = height, current
        end
        if not record.ladderCheckAt or current >= record.ladderCheckAt then
            record.ladderCheckAt = current + 250
            if not record.ladderRetreat then
                local valid, why = ladderGeometry(actor, link, record.ladderDown)
                if valid then
                    if record.ladderDown then
                        valid, why = ladderLandingClear(link.bottom, 8, "ladder_danger_below")
                    else
                        valid, why = ladderLandingClear(link.top,
                            record.ladderIntent.ladderEscape and 4 or 0, "ladder_danger_above")
                    end
                end
                record.ladderObstruction = not valid and why or nil
                local _, travel = invoke(actor, "getVariableString", "ladderDirection")
                local idle = string.upper(tostring(travel or "")) == "IDLE"
                local stalled = current - (record.ladderProgressAt or record.observedAt) >= 2500
                if (record.ladderObstruction or (idle and stalled)) and not record.ladderDown
                    and state == "up" and select(2, invoke(actor, "getVariableBoolean", "climbLadderLoop")) == true
                    and select(2, invoke(actor, "getVariableBoolean", "climbLadderEnd")) ~= true
                    and SC.Topology.ladderRetreatClear(link, actor)
                    and ladderLandingStatus(link.bottom, 2) == "clear" then
                    -- The exercised stock reverse transition reacquires the exact
                    -- rung on the current square. Never change the state machine,
                    -- actor coordinates or collision flags to recover a climb.
                    local sent, value = invoke(actor, "reportEvent", "EventClimbDown")
                    if sent and value ~= false then record.ladderRetreat = true end
                end
                record.ladderStalled = stalled
            end
        end
        record.reason = record.ladderRetreat and "ladder_retreating"
            or (record.ladderObstruction or record.ladderStalled
                or current >= record.finishDeadline) and "ladder_recovery_pending"
            or "ladder_climbing"
    elseif protected == true or not ladderAtFooting(actor) then
        -- Closing the action graph is not proof of safe ground. The bridge
        -- guard retains the native owner until two updates confirm footing.
        record.reason = "ladder_recovery_pending"
    elseif ladderAtFooting(actor, record.toSquare) then
        if record.ladderObstruction then
            return finishLadder(record, "failed", record.ladderObstruction, current)
        end
        return finishLadder(record, "completed", "ladder_destination_verified", current)
    elseif ladderAtFooting(actor, record.fromSquare) then
        return finishLadder(record, "failed",
            record.ladderRetreat and "ladder_retreated" or "ladder_no_crossing", current)
    else
        return finishLadder(record, "failed", "ladder_wrong_landing", current)
    end
    return record.phase, record.reason, record
end

-- Native traversal requests queue action events. A false isClimbing result in
-- the dispatch frame is not a rejection; retain ownership until a later update
-- observes entry, completion, or a bounded failure.
function Traversal.poll(actor, current)
    local record = pending[actor]
    if not record then return "none", nil, nil end
    current = tonumber(current) or nowMs()
    if record.phase == "completed" or record.phase == "failed"
        or record.phase == "cancelled" then
        if current - (record.finishedAt or current) > 30000 then pending[actor] = nil end
        return record.phase, record.reason, record
    end
    if record.deferredSubmit ~= nil and record.phase == "starting" then
        local deferredPhase, deferredReason = submitDeferred(actor, record, current)
        if deferredPhase ~= nil then return deferredPhase, deferredReason, record end
    end
    if record.kind == "ladder" then return pollLadder(actor, record, current) end
    local active = climbing(actor)
    if not active and record.rope and record.observedAt then
        -- The native state can end a frame before support settles. A protected
        -- rope already observed in motion still owns the actor in that gap.
        local observed, protected = invoke(actor, "isCompanionVerticalClimbProtected")
        active = observed and protected == true
    end
    if not active and record.phase == "starting"
        and not windowClimbStillValid(record) then
        if cancelNative(actor, record, current) then
            record.phase = "cancelled"
            record.reason = "traversal_portal_changed:" .. record.action
        else
            record.reason = "traversal_cancel_pending:" .. record.action
        end
    elseif record.effectOnly then
        if record.action == "remove_glass" and not record.glassCommitted then
            local visual = SC.NativeActions
            local visualPhase = visual and type(visual.visualStatus) == "function"
                and visual.visualStatus(actor, "remove_broken_glass") or "none"
            if visualPhase == "completed" then
                record.glassCommitted = true
                invoke(record.object, "removeBrokenGlass")
                record.effectVerified = effectDone(record)
                if type(visual.clearVisual) == "function" then
                    visual.clearVisual(actor)
                end
            elseif visualPhase == "stopped" or visualPhase == "interrupted" then
                record.phase, record.reason = "failed", "glass_removal_interrupted"
            end
        end
        record.effectVerified = record.effectVerified or effectDone(record)
        if record.phase == "failed" then
            -- The timed pose ended without its effect; do not mark a clear pane.
        elseif windowAnimationActive(actor, record.action) then
            record.phase, record.observedAt = "active", record.observedAt or current
            record.reason = "traversal_active:" .. record.action
        elseif record.effectVerified and (record.observedAt or record.action == "remove_glass") then
            record.phase, record.reason = "completed", "traversal_effect_verified"
        elseif record.observedAt then
            record.phase, record.reason = "failed", "traversal_exited_without_effect:" .. record.action
        end
    elseif active then
        record.phase = "active"
        record.observedAt = record.observedAt or current
        record.reason = "traversal_active:" .. record.action
    elseif record.observedAt then
        local x, y, z = position(actor)
        local moved = x and record.x and ((x - record.x)^2 + (y - record.y)^2 > 0.04
            or math.abs((z or 0) - (record.z or 0)) > 0.1)
        local tx, ty, tz = position(record.toSquare)
        local destinationReached = record.rope == true or record.toSquare == nil
            or (x and tx and math.floor(x) == math.floor(tx)
                and math.floor(y) == math.floor(ty)
                and math.floor(z or 0) == math.floor(tz or 0))
        if not destinationReached and x and record.fromSquare and record.toSquare then
            local fx, fy, fz = position(record.fromSquare)
            if fx and tx and math.floor(z or 0) == math.floor(tz or 0) then
                local dx, dy = math.floor(tx) - math.floor(fx),
                    math.floor(ty) - math.floor(fy)
                local thresholdX, thresholdY = (fx + tx) * 0.5 + 0.5,
                    (fy + ty) * 0.5 + 0.5
                destinationReached = dx * (x - thresholdX)
                    + dy * (y - thresholdY) > 0.02
                    and math.floor(fz or 0) == math.floor(tz or 0)
            end
        end
        record.phase = moved and destinationReached and "completed" or "failed"
        record.reason = not moved and "traversal_exited_without_progress"
            or destinationReached and "traversal_completed"
            or "traversal_exited_without_destination"
        local utility = SC.GameplayUtil
        if record.phase == "failed" and record.action == "climb_wall"
            and utility and utility.isCompanion and utility.isCompanion(actor) then
            tallFenceRetryAt[actor] = current + SC.Config.get("navigationTraversalRetryWindowMs")
        end
        if record.phase == "completed" then record.destinationVerifiedAt = current end
    elseif record.toSquare and current >= record.startDeadline then
        -- A low-frequency observer can miss a whole short animation. Actual
        -- arrival across the requested boundary is also authoritative evidence.
        local x, y, z = position(actor)
        local tx, ty, tz = position(record.toSquare)
        local fx, fy, fz = position(record.fromSquare)
        local differentCell = fx and tx and (math.floor(fx) ~= math.floor(tx)
            or math.floor(fy) ~= math.floor(ty) or math.floor(fz or 0) ~= math.floor(tz or 0))
        local ropeArrival = record.rope and x and record.x
            and math.floor(z or 0) ~= math.floor(record.z or 0)
            and (x - record.x)^2 + (y - record.y)^2 <= 1
        if differentCell and x and record.x
            and ((math.floor(x) == math.floor(tx) and math.floor(y) == math.floor(ty)) or ropeArrival)
            and math.floor(z or 0) == math.floor(tz or 0)
            and ((x - record.x)^2 + (y - record.y)^2 > 0.04
                or math.abs((z or 0) - (record.z or 0)) > 0.1) then
            if cancelNative(actor, record, current) then
                record.phase, record.reason = "completed", "traversal_destination_verified"
                record.destinationVerifiedAt = current
            else record.reason = "traversal_cancel_pending:" .. record.action end
        end
    end
    if record.phase == "starting" and current >= record.startDeadline then
        if cancelNative(actor, record, current) then
            record.phase = record.effectVerified and "completed" or "failed"
            record.reason = record.effectVerified and "traversal_effect_verified_after_cancel"
                or "traversal_start_timeout:" .. record.action
        else record.reason = "traversal_cancel_pending:" .. record.action end
    elseif record.phase == "active" and current >= record.finishDeadline then
        if cancelNative(actor, record, current) then
            record.phase = record.effectVerified and "completed" or "failed"
            record.reason = record.effectVerified and "traversal_effect_verified_after_cancel"
                or "traversal_state_timeout:" .. record.action
        else
            -- Keep ownership if native state could not be safely released.
            record.reason = "traversal_cancel_pending:" .. record.action
        end
    end
    if record.phase == "completed" or record.phase == "failed"
        or record.phase == "cancelled" then
        record.finishedAt = current
        if record.phase ~= "cancelled" then considerWallClimbReaction(record, current) end
    end
    return record.phase, record.reason, record
end

function Traversal.activityStatus(actor, current)
    local phase, reason, record = Traversal.poll(actor, current)
    if phase == "starting" or phase == "active" then
        return "active", "traversal", record.action, record.startedAt, record
    end
    return "none", nil, nil, nil, record
end

function Traversal.cancel(actor, reason)
    if pending[actor] and pending[actor].deferredSubmit then
        pending[actor] = nil
        return true, reason or "traversal_cleared"
    end
    local phase, _, record = Traversal.poll(actor)
    if phase == "active" then
        -- Opening/smashing a window has no cross-boundary motion and can yield
        -- to survival combat.  Once a climb owns the capsule, cancellation is
        -- unsafe and the urgent action must wait for the short native traversal.
        if not record.effectOnly or not cancelNative(actor, record, nowMs()) then
            return false, "traversal_active"
        end
    end
    if phase == "starting" then
        if not cancelNative(actor, record, nowMs()) then return false, "traversal_starting" end
        if record.kind == "ladder" then ladderRollback(record) end
    end
    pending[actor] = nil
    return true, reason or "traversal_cleared"
end

function Traversal.reset(actor)
    if actor then pending[actor] = nil
        invoke(actor,"clearCompanionWindowApproval")
    else
        pending = setmetatable({}, { __mode = "k" })
        tallFenceRetryAt = setmetatable({}, { __mode = "k" })
        lastWallClimbReactionAt = -math.huge
    end
end

local function existingRequest(actor, action, object)
    local phase, reason, record = Traversal.poll(actor)
    if not record then return nil end
    if phase == "starting" or phase == "active" then
        return record.action == action and record.object == object,
            record.action == action and (reason or "traversal_starting") or "traversal_owned"
    end
    if record.action == action and record.object == object and phase == "failed" then
        return false, reason
    end
    pending[actor] = nil
    return nil
end

local function retainRequest(actor, action, intent, startedReason, effectOnly)
    local current = nowMs()
    local x, y, z = position(actor)
    local rope = action == "climb_sheet_rope" or action == "climb_down_sheet_rope"
    local ladder = intent.ladderLink ~= nil
    local active = not ladder and (effectOnly and windowAnimationActive(actor, action)
        or not effectOnly and climbing(actor))
    pending[actor] = {
        kind = ladder and "ladder" or nil,
        ladderLink = intent.ladderLink, ladderDown = intent.ladderDown,
        ladderIntent = ladder and { ladderEscape = intent.ladderEscape == true } or nil,
        actor = actor,
        action = action, object = intent.object, fromSquare = intent.fromSquare,
        toSquare = intent.toSquare or intent.nextSquare or intent.targetSquare,
        mode = intent.mode or "walk", supervisorToken = intent.supervisorToken,
        approachToken = intent.approachToken,
        phase = active and "active" or "starting", startedAt = current,
        observedAt = active and current or nil, x = x, y = y, z = z,
        effectOnly = effectOnly == true, rope = rope,
        hoppableThumpable = intent.hoppableThumpable == true,
        startDeadline = current + startTimeoutMs(effectOnly),
        finishDeadline = current + finishTimeoutMs(rope),
        reason = active and startedReason or "traversal_starting:" .. action,
    }
    if effectOnly then pending[actor].effectVerified = effectDone(pending[actor]) end
    if effectOnly and action == "remove_glass" and pending[actor].effectVerified then
        pending[actor].phase, pending[actor].finishedAt = "completed", current
        pending[actor].reason = startedReason
    end
    return true, pending[actor].reason
end

-- Submit a native climb now when the stock player graph can consume its event;
-- otherwise retain the same bounded ownership and let poll() submit it once the
-- graph leaves strafe/aim/turning. Navigation keeps waiting on a "starting"
-- traversal, so a transient pose never blacklists a valid fence or window.
local function submitOrDefer(actor, action, intent, submit, startedReason, effectOnly)
    local blocker = traversalStateBlocker(actor, action)
    if blocker ~= nil then
        local retained, retainReason = retainRequest(actor, action, intent, startedReason, effectOnly)
        local record = pending[actor]
        if not retained or record == nil then return retained, retainReason end
        record.phase, record.observedAt = "starting", nil
        record.deferredSubmit, record.deferredState = submit, blocker
        record.reason = "traversal_waiting_for_action_state:" .. action
        return true, record.reason
    end
    local submitted, failure, outcome = submit()
    if not submitted then
        if failure=="window_verification_pending" then
            local retained,why=retainRequest(actor,action,intent,startedReason,effectOnly)
            if retained then pending[actor].deferredSubmit=submit end
            return retained,why
        end
        return false, failure
    end
    local retained, retainReason = retainRequest(actor, action, intent, startedReason, effectOnly)
    if retained and pending[actor] then
        if pending[actor].kind == "ladder" then pending[actor].ladderRollback = outcome
        else pending[actor].wallClimbOutcome = outcome end
    end
    return retained, retainReason
end

-- Traversal owns the portal and commits glass removal only after this
-- effect-free native pose has completed. This is the same Loot/Mid animation
-- vanilla ISRemoveBrokenGlass uses.
function Traversal.startGlassRemovalVisual(actor, window, provider)
    if not context or type(context.startVerifiedVisual) ~= "function" then
        return false, "glass removal visual unavailable"
    end
    return context.startVerifiedVisual(actor, "remove_broken_glass",
        { faceTarget = window }, provider)
end

function Traversal.window(actor, action, intent, provider)
    local object = intent.object
    if object == nil then return false, "window action has no object" end
    local existing, existingReason = existingRequest(actor, action, object)
    if existing ~= nil then return existing, existingReason end
    local handled, reason = useProvider(provider, "window", actor, action, object, intent)
    if handled ~= nil then return handled, reason end
    if not provider.directNative then return false, reason end
    if effectDone({ action = action, object = object }) then
        return true, action == "open_window" and "window_opened"
            or action == "smash_window" and "window_smashed" or "glass_removed"
    end
    if context.stopDirect(actor) ~= true then return false, "window action could not acquire stationary actor" end

    if action == "open_window" then
        if not SC.Topology.windowOpensFromSide(object,intent.fromSquare) then return false,"window_open_not_permitted" end
        return submitOrDefer(actor, action, intent, function()
            if intent.fromSquare and not SC.GameplayUtil.sameSquare(actor, intent.fromSquare) then
                return false, "window_stand_changed"
            end
            if effectDone({ action = action, object = object }) then return true end
            if not SC.Topology.windowOpensFromSide(object, intent.fromSquare) then
                return false, "window_open_not_permitted"
            end
            local started, failure = invoke(actor, "openWindow", object)
            if not started or failure == false then return false, failure or "native window open rejected" end
            return true
        end, "window_opened", true)
    elseif action == "smash_window" then
        local approved,why=SC.NavTraversal.authorizeWindowSubmission(actor,action,intent)
        if not approved then return false,why end
        local started, failure = invoke(actor, "smashWindow", object)
        if not started or failure == false then return false, failure or "native window smash rejected" end
        return retainRequest(actor, action, intent, "window_smashed", true)
    elseif action == "remove_glass" then
        local started, failure = Traversal.startGlassRemovalVisual(actor, object, provider)
        if not started then return false, failure end
        return retainRequest(actor, action, intent, "glass_removal_started", true)
    end

    -- The stock E action reaches ISClimbThroughWindow for windows, empty frames
    -- and hoppable IsoThumpables alike, and its perform() calls these inherited
    -- methods directly. The player's ContextualAction hook is never used: its
    -- handler resolves getSpecificPlayer(getIndex()), which is nil here.
    local methodName = intent.emptyFrame == true
        and "climbThroughWindowFrame" or "climbThroughWindow"
    return submitOrDefer(actor, action, intent, function()
        local approved,why=SC.NavTraversal.authorizeWindowSubmission(actor,action,intent)
        if not approved then return false,why end
        local started, failure = invoke(actor, methodName, object)
        if not started or failure == false then
            return false, failure or "native window climb rejected"
        end
        return true
    end, "window_climb_started")
end

local function fenceDirection(intent)
    local name = string.lower(tostring(intent and intent.direction or ""))
    local key = ({ north = "N", south = "S", east = "E", west = "W" })[name]
    local directions = type(_G) == "table" and rawget(_G, "IsoDirections") or nil
    if key == nil or directions == nil then return nil end
    local ok, value = pcall(function() return directions[key] end)
    return ok and value or nil
end

-- ClimbOverFenceState snapshots isRunning()/isSprinting() synchronously in
-- setParams().  A run-state action graph can survive stopDirect() for another
-- frame, and deferred traversal submits later than that initial stop.  If
-- either movement flag has been restored meanwhile, vanilla selects a vault
-- and may roll the actor into its fall/trip outcome (fatigue, load, pain and
-- traits all increase that chance).  Reassert and verify the walking flags at
-- the exact native call so companion navigation never turns an ordinary fence
-- crossing into a risky player-style running vault.
local function prepareWalkingFenceCrossing(actor)
    invoke(actor, "setRunning", false)
    invoke(actor, "setSprinting", false)
    local runningObserved, running = invoke(actor, "isRunning")
    if runningObserved and running == true then
        return false, "fence crossing could not clear running state"
    end
    local sprintingObserved, sprinting = invoke(actor, "isSprinting")
    if sprintingObserved and sprinting == true then
        return false, "fence crossing could not clear sprinting state"
    end
    return true
end

function Traversal.fence(actor, action, intent, provider)
    local existing, existingReason = existingRequest(actor, action, intent.object)
    if existing ~= nil then return existing, existingReason end
    local utility = SC.GameplayUtil
    local blockReason = action == "climb_wall" and utility and utility.companionTallFenceBlock
    local blocked = blockReason and blockReason(actor)
    if blocked then return false, blocked end
    local direction = fenceDirection(intent)
    if direction == nil then return false, "fence direction is unavailable" end
    local handled, reason = useProvider(provider, "fence", actor, action,
        intent.object, direction, intent)
    if handled ~= nil then return handled, reason end
    if not provider.directNative then return false, reason end
    if context.stopDirect(actor) ~= true then
        return false, "fence climb could not acquire stationary actor"
    end

    local submit
    if action == "climb_wall" then
        local checked, climbable = invoke(actor, "canClimbOverWall", direction)
        if not checked then return false, "native tall-wall climb check is unavailable" end
        if climbable ~= true then return false, "native tall wall is not climbable" end
        submit = function()
            local blocked = blockReason and blockReason(actor)
            if blocked then return false, blocked end
            local prepared, prepareReason = prepareWalkingFenceCrossing(actor)
            if not prepared then return false, prepareReason end
            -- Native companions are intentionally non-local IsoPlayers. Their
            -- bridge entry grants only ClimbOverWallState.setParams() the temporary
            -- local context it needs to roll vanilla success/struggle/fail. Ordinary
            -- IsoPlayers and compatibility adapters retain the inherited fallback.
            local invoked, started = invoke(actor, "climbCompanionOverWall", direction)
            if not invoked then invoked, started = invoke(actor, "climbOverWall", direction) end
            if not invoked then return false, started or "native tall-wall climb failed" end
            if started == false then return false, "native tall-wall climb was rejected" end
            local successObserved, success = invoke(actor, "isClimbOverWallSuccess")
            local struggleObserved, struggle = invoke(actor, "isClimbOverWallStruggle")
            if successObserved and type(success) == "boolean"
                and struggleObserved and type(struggle) == "boolean" then
                return true, nil, success ~= true and "fail"
                    or struggle == true and "struggle" or "success"
            end
            return true
        end
    else
        if intent.objectlessFenceFallback ~= true then
            -- IsoPlayer:hopFence(dir, false) is not a native climb in 42.20.4: it
            -- only fires the player's ContextualAction Lua hook, whose stock
            -- handler resolves getSpecificPlayer(getIndex()) (nil for this
            -- reserved non-local index) and queues ISClimbOverFence; that
            -- action's perform() finally calls climbOverFence(dir). Keep
            -- hopFence(dir, true) as the exact low-fence edge test only.
            local tested, hoppable = invoke(actor, "hopFence", direction, true)
            if tested and hoppable ~= true then return false, "native fence is not hoppable" end
        end
        -- Objectless square edges skip hopFence(test): it checks only the
        -- HoppableN/HoppableW flags, while climbOverFence() validates those
        -- affordances with isPlayerAbleToHopWallTo(). Both kinds submit the
        -- engine's inherited climb under the same bounded startup verification.
        submit = function()
            local prepared, prepareReason = prepareWalkingFenceCrossing(actor)
            if not prepared then return false, prepareReason end
            local invoked, failure = invoke(actor, "climbOverFence", direction)
            if not invoked or failure == false then
                return false, failure or "native fence climb failed"
            end
            return true
        end
    end
    return submitOrDefer(actor, action, intent, submit,
        action == "climb_wall" and "wall_climb_started" or "fence_climb_started")
end

local climbHands = {
    { get = "getPrimaryHandItem", set = "setPrimaryHandItem" },
    { get = "getSecondaryHandItem", set = "setSecondaryHandItem" },
}

local function ownsClimbItem(inventory, item)
    local _, source = invoke(item, "getContainer")
    if inventory == nil or source == nil then return false end
    local worldKnown, worldItem = invoke(item, "getWorldItem")
    if not worldKnown or worldItem ~= nil then return false end
    if source ~= inventory and select(2, invoke(item, "getOutermostContainer")) ~= inventory then return false end
    return SC.GameplayUtil.containerContainsIdentity(source, item) == true
end

function Traversal.stowHeavyClimbHands(actor)
    local utility = SC.GameplayUtil
    local rows, inventory = {}, nil
    for _, hand in ipairs(climbHands) do
        local readable, item = invoke(actor, hand.get)
        if not readable then return false, "climb_hands_full" end
        local heavy = false
        if item ~= nil then
            -- The stock climb also drops InventoryContainer items, which
            -- isForceDropHeavyItem() alone does not identify as heavy.
            heavy = utility.instanceOf(item, "InventoryContainer")
            if not heavy then
                local known, forceDrop = invoke(item, "isForceDropHeavyItem")
                if not known or type(forceDrop) ~= "boolean" then return false, "climb_hands_full" end
                heavy = forceDrop
            end
        end
        if heavy then
            inventory = inventory or utility.inventory(actor)
            if utility.instanceOf(item, "AnimalInventoryItem") or not ownsClimbItem(inventory, item) then
                return false, "climb_hands_full"
            end
        end
        rows[#rows + 1] = { hand = hand, item = item, heavy = heavy }
    end
    if inventory == nil then return true end

    local function rollback()
        for _, row in ipairs(rows) do
            if row.attempted and ownsClimbItem(inventory, row.item) then
                local readable, current = invoke(actor, row.hand.get)
                if readable and current == nil then invoke(actor, row.hand.set, row.item) end
            end
        end
    end

    for _, row in ipairs(rows) do
        if row.heavy then
            local readable, current = invoke(actor, row.hand.get)
            if not readable or current ~= row.item then
                rollback()
                return false, "climb_hands_full"
            end
            row.attempted = true
            local cleared, result = invoke(actor, row.hand.set, nil)
            if not cleared or result == false then
                rollback()
                return false, "climb_hands_full"
            end
        end
    end
    for _, row in ipairs(rows) do
        local expected
        if not row.heavy then expected = row.item end
        local readable, current = invoke(actor, row.hand.get)
        if not readable or current ~= expected or (row.heavy and not ownsClimbItem(inventory, row.item)) then
            rollback()
            return false, "climb_hands_full"
        end
    end
    return true, rollback
end

function Traversal.sheetRope(actor, action, intent, provider)
    local existing, existingReason = existingRequest(actor, action, intent.object)
    if existing ~= nil then return existing, existingReason end
    local observed, protected = invoke(actor, "isCompanionVerticalClimbProtected")
    if observed and protected == true then return false, "traversal_owned" end
    local down = action == "climb_down_sheet_rope"
    local handled, reason = useProvider(provider, "sheetRope", actor, action, down, intent)
    if handled ~= nil then return handled, reason end
    if not provider.directNative then return false, reason end
    if context.stopDirect(actor) ~= true then
        return false, "sheet-rope climb could not acquire stationary actor"
    end
    local squareOk, square = invoke(actor, "getCurrentSquare")
    if not squareOk or square == nil then return false, "actor square is unavailable" end
    local check = down and "canClimbDownSheetRope" or "canClimbSheetRope"
    local checked, climbable = invoke(actor, check, square)
    if not checked then return false, "native sheet-rope climb check is unavailable" end
    if climbable ~= true then return false, "native sheet rope is not climbable" end
    local safe, rollback = Traversal.stowHeavyClimbHands(actor)
    if not safe then return false, rollback end
    local methodName = down and "climbDown" or "climb"
    local invoked, failure = invoke(actor, methodName)
    if invoked and failure ~= false then
        -- The guarded native methods can refuse without throwing or returning
        -- a value. A queued climb immediately takes protection when admitted.
        observed, protected = invoke(actor, "isCompanionVerticalClimbProtected")
        if observed and protected == false then invoked = false end
    end
    if not invoked or failure == false then
        if rollback then rollback() end
        return false, failure or "native sheet-rope climb failed"
    end
    return retainRequest(actor, action, intent,
        down and "sheet_rope_descent_started" or "sheet_rope_climb_started")
end

function Traversal.ladder(actor, action, intent, provider)
    local down = action == "climb_down_ladder"
    local link = intent.ladderLink
    if type(link) ~= "table" then return false, "ladder_unavailable" end
    local fromSquare, toSquare = link.bottom, link.top
    if down then fromSquare, toSquare = toSquare, fromSquare end
    local object = down and link.downObject or link.upObject
    local existing, existingReason = existingRequest(actor, action, object)
    if existing ~= nil then return existing, existingReason end
    local observed, protected = invoke(actor, "isCompanionVerticalClimbProtected")
    if observed and protected == true then return false, "traversal_owned" end
    if not observed or type(protected) ~= "boolean" then return false, "native_ladder_unavailable" end
    local valid, reason = Traversal.ladderSafety(actor, link, down, intent)
    if not valid then return false, reason end
    local handled, why = useProvider(provider, "ladder", actor, action, link, intent)
    if handled ~= nil then return handled, why end
    if not provider.directNative then return false, why end
    if context.stopDirect(actor) ~= true then return false, "ladder_actor_busy" end

    local request = {
        object = object, fromSquare = fromSquare, toSquare = toSquare,
        mode = intent.mode, supervisorToken = intent.supervisorToken,
        approachToken = intent.approachToken,
        ladderLink = link, ladderDown = down, ladderEscape = intent.ladderEscape == true,
    }
    return submitOrDefer(actor, action, request, function()
        local okay, failure = Traversal.ladderSafety(actor, link, down, request)
        if not okay then return false, failure end
        if not ladderAtFooting(actor, fromSquare) then return false, "ladder_not_at_entrance" end
        if down then
            local x, y = position(actor)
            local tx, ty = Traversal.ladderPose(link, true)
            if not x or not tx or (x - tx)^2 + (y - ty)^2 > .18^2 then
                return false, "ladder_not_at_entrance"
            end
        end
        local prepared = prepareWalkingFenceCrossing(actor)
        if not prepared then return false, "ladder_actor_busy" end
        local ropeMethod = down and "canClimbDownSheetRope" or "canClimbSheetRope"
        local checked, rope = invoke(actor, ropeMethod, fromSquare)
        if not checked or rope ~= false then return false, "ladder_rope_conflict" end
        local stowed, rollback = Traversal.stowHeavyClimbHands(actor)
        if not stowed then return false, "ladder_hands_full" end
        local called, climbed = invoke(actor, down and "climbDown" or "climb")
        if not called or climbed == false
            or select(2, invoke(actor, "isCompanionVerticalClimbProtected")) ~= true then
            if rollback then rollback() end
            return false, "native_ladder_start_refused"
        end
        return true, nil, rollback
    end, "ladder_climbing")
end

function Traversal.setDowned(actor, downed, provider)
    local handled, reason = useProvider(provider, "setDowned", actor, downed)
    if handled ~= nil then return handled, reason end
    if not provider.directNative then return false, reason end
    if downed then context.stopDirect(actor) end
    local setOk, failure = invoke(actor, "setKnockedDown", downed)
    if not setOk then return false, failure end
    local checkOk, current = invoke(actor, "isKnockedDown")
    if not checkOk or current ~= downed then
        return false, "native downed state was not retained"
    end
    return true, downed and "downed" or "recovered"
end

return Traversal
