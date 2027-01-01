-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows
SC.NavRequest = SC.NavRequest or {}
local Request = SC.NavRequest
local SHORT_ORDER_METRES = 12

-- The player's Move here or an add-on's moveTo, on this floor, with nothing dangerous about.
local function calmOrder(utility, intent, source, goal, options)
    if intent.action ~= "ordered_move" or intent.ladderOrder ~= true
        or intent.mode == "sneak" or intent.stealthAvoidance
        or intent.urgent or intent.emergency or intent.survivalCritical
        or intent.workCampOnly or intent.draggingBody or intent.multiGoalFallback
        or intent.recoveryWaypoint or intent.goalAdjustedForObstacle
        or intent.expeditionHomeApproach or intent.stalledReturnReceipt
        or not utility.sameFloor(source, goal) then return false end
    local senses = SC.Senses
    local snapshot = intent.snapshot or (senses and senses.cached and senses.cached(options.actor))
    return type(snapshot) ~= "table" or not ((tonumber(snapshot.threatCount) or 0) > 0
        or (tonumber(snapshot.immediateCount) or 0) > 0 or snapshot.lastKnownDanger)
end

-- Run one bounded planning slice. The actor state owns the route and its
-- admission callbacks between requests.
local function searchAndPublish(operations, utility, trace, actor, state,
        sourceSquare, goalSquare, requestIntent, now, service, token,
        requestedGoalSquare, multipleGoals, pathOptions, followRouting, evaluateAlternatives, shortRouteSlice)
    if trace then trace:mark("nav.plan_prepare_search") end
    local planningGoal = goalSquare
    if state.pathSearch and state.pathSearch.route
        and tostring(state.pathSearch.route.startKey)
            == SC.Navigation._searchSourceIdentity(state, sourceSquare)
        and (utility.distance(state.pathSearch.route.goalSquare, goalSquare)
                < operations.goalResetDistance(requestIntent)
            or SC.Navigation._usefulPendingMovingSearchForRequest(
                actor, state, goalSquare, requestIntent, now))
        and state.pathSearch.stealthAvoidance == (requestIntent.stealthAvoidance == true)
        and state.pathSearch.followRouting == (followRouting == true)
        and state.pathSearch.alternatives == (evaluateAlternatives == true) then
        planningGoal = state.pathSearch.route.goalSquare
    end
    -- Provisional advances and bounded crowd drift keep the original
    -- anchor. Ownership, goal and policy still participate in this key.
    local searchKey = SC.Navigation._searchSourceIdentity(state, sourceSquare) .. ">" .. tostring(operations.squareKey(planningGoal))
        .. ":" .. tostring(requestIntent.stealthAvoidance == true)
        .. ":" .. tostring(followRouting == true)
        .. ":" .. tostring(evaluateAlternatives == true)
        .. (requestIntent.draggingBody == true and ":dragging_body" or "")
        .. (pathOptions.homeCargoRoute == true and ":home-cargo" or "")
    if not state.pathSearch or state.pathSearch.key ~= searchKey then
        state.provisionalAdvances = 0
        state.pathSearch = {
            key = searchKey,
            anchorKey = tostring(operations.squareKey(sourceSquare)),
            route = operations.newRouteSearchJob(sourceSquare, planningGoal, requestIntent.snapshot,
                SC.Navigation._detourPathOptions(state, pathOptions,
                    sourceSquare, planningGoal),
                evaluateAlternatives),
            startedAt = now,
            progressAt = now,
            activeStartedAt = followRouting and utility.activeNowMs() or nil,
            action = requestIntent.action,
            workCampOnly = requestIntent.workCampOnly == true,
            workReach = requestIntent.workReach == true,
            homeCargoRoute = pathOptions.homeCargoRoute == true,
            lastExpanded = 0,
            stealthAvoidance = requestIntent.stealthAvoidance == true,
            followRouting = followRouting == true,
            calmOrder = calmOrder(utility, requestIntent, sourceSquare, goalSquare, pathOptions),
            alternatives = evaluateAlternatives == true,
        }
        state.routeReplanCount = (state.routeReplanCount or 0) + 1
        state.pathSearchHolding = nil
        state.activeWorkRoute = nil
        SC.WorkRoutes.count("navigation.astar.started")
    end
    state.pathSearch.requestedAt = now
    -- Only a frontier created with the actual camp admission may retain
    -- its longer trunk allowance. Reuse can revoke that proof, not grant
    -- it to an earlier ungated search through a later caller's flags.
    state.pathSearch.workCampOnly = state.pathSearch.workCampOnly == true
        and requestIntent.workCampOnly == true
    state.pathSearch.workReach = state.pathSearch.workReach == true
        and requestIntent.workReach == true
    -- Recheck on reuse as well: a later ordinary order cannot inherit a
    -- Home-only deadline from a retained frontier for these coordinates.
    state.pathSearch.homeFinalApproach = SC.Navigation._homeApproachSearchForRequest(
        actor, sourceSquare, requestedGoalSquare, goalSquare, requestIntent, planningGoal)
    -- A direct MoveForward pulse from the discarded route otherwise remains
    -- active while this Lua search yields. Acquire a stationary, posture-safe
    -- hold once per search; the first completed route can start immediately.
    -- An overdue search is closed as an exhausted budget so the engine
    -- pathfinder below may try the route (it sees a vehicle as a polygon,
    -- not as whole blocked tiles) instead of restarting the same search.
    if trace then trace:mark("nav.plan_hold_or_provisional_step") end
    local overdue = SC.Navigation._pathSearchOverdue(state.pathSearch, now)
    if not overdue then
        -- The discarded route's forward pulse is cancelled first and
        -- exactly once, which is what the hold is for; only a search that
        -- has already been quietened may start advancing. Without that
        -- order the stale vector and the new bearing would both be live
        -- on the frame the search begins.
        local quietened = state.pathSearchHolding == true
        local advanceX, advanceY, advanceSquare
        if quietened and not requestIntent.expeditionEntryPortal then
            advanceX, advanceY, advanceSquare = SC.Navigation._provisionalAdvance(
                actor, state, planningGoal, requestIntent, now)
        end
        local advanced = false
        if advanceX ~= nil then
            advanced = utility.move(actor, requestIntent.mode or "walk", {
                action = requestIntent.action,
                dx = advanceX, dy = advanceY,
                draggingBody = requestIntent.draggingBody,
                continuousFollow = true,
                continuousApproach = true,
                continuousAimSquare = advanceSquare,
                direct = true,
                targetSquare = planningGoal,
                snapshot = requestIntent.snapshot,
                supervisorToken = requestIntent.supervisorToken,
            }) == true
        end
        if advanced then
            -- pathSearchHolding stays set: it records that this search's
            -- stale input was already cancelled, not that the actor is
            -- standing still. Clearing it would stop and start every pass.
            state.provisionalAdvances = (tonumber(state.provisionalAdvances) or 0) + 1
            state.provisionalMoving = true
            state.lastProgressAt = now
        else
            operations.holdForPathSearch(actor, state)
        end
    end
    local requestedNodes = tonumber(pathOptions.nodeBudget)
        or utility.config("navigationNodeBudget")
    local grantedNodes = requestedNodes
    local unitClaim
    if not overdue and SC.Performance and type(SC.Performance.claimUnits) == "function" then
        grantedNodes, unitClaim = SC.Performance.claimUnits(
            "navigation", requestedNodes, requestIntent.urgent == true, true)
    end
    if not overdue and grantedNodes <= 0 then
        if SC.Performance and type(SC.Performance.markYield) == "function" then
            SC.Performance.markYield("navigation", utility.idOf(actor), 0)
        end
        state.pathReason = "path_search_deferred"
        return true, "path_search_deferred"
    end
    if trace then trace:mark("nav.plan_search_slice") end
    local performance = SC.Performance
    local searchClock = performance and type(performance.preciseNowMs) == "function"
        and performance.preciseNowMs or utility.nowMs
    local searchStarted = searchClock()
    local searchStatus, path, reason, expanded, routeReport, usedNodes
    if overdue then
        state.pathSearch.route.failure = {
            failureClass = "budget_exhausted", nativeFallbackAllowed = true, rejections = {},
        }
        searchStatus, path, reason = "failed", nil, "budget"
        expanded, usedNodes = tonumber(state.pathSearch.lastExpanded) or 0, 0
    else
        searchStatus, path, reason, expanded, routeReport, usedNodes =
            operations.resumeRouteSearch(state.pathSearch.route, grantedNodes, shortRouteSlice)
    end
    if trace then trace:mark("nav.plan_publish_search") end
    local search = state.pathSearch
    local sliceProgress = SC.Navigation._noteSearchSliceProgress(search, expanded, usedNodes, now)
    if unitClaim and SC.Performance and type(SC.Performance.settleUnits) == "function" then
        -- Finishing pending edges or scoring a route can use zero new
        -- expansions while still doing real work. Charge one unit for that
        -- progress; the existing wall-clock slice and scheduler bound CPU.
        SC.Performance.settleUnits(unitClaim,
            math.max(tonumber(usedNodes) or 0, sliceProgress and 1 or 0))
    end
    if performance and type(performance.record) == "function" then
        performance.record("navigation", utility.idOf(actor),
            searchClock() - searchStarted, usedNodes or 0, false)
    end
    SC.WorkRoutes.count("navigation.astar.nodes", tonumber(usedNodes) or 0)
    state.pathReason = reason
    state.pathSearchYieldReason = state.pathSearch.route.lastYieldReason
    state.expandedNodes = expanded
    if searchStatus == "pending" then
        SC.WorkRoutes.count("navigation.astar.yields")
        if SC.Performance and type(SC.Performance.markYield) == "function" then
            SC.Performance.markYield("navigation", utility.idOf(actor), usedNodes or 0)
        end
        if service and token and type(service.progress) == "function" then
            service.progress(token, "path_search:" .. tostring(expanded or 0), {
                expanded = expanded, target = operations.squareKey(planningGoal),
            })
        end
        return true, "path_searching"
    end

    local completedSearch = state.pathSearch and state.pathSearch.route or nil
    if requestIntent.expeditionEntryPortal and reason == "partial" then path = nil end
    state.lastSearchSliceBudgetMs = completedSearch and completedSearch.lastSliceBudgetMs
    state.lastSearchSliceBudgetReason = completedSearch and completedSearch.lastSliceBudgetReason
    local completedSearchStartedAt = state.pathSearch and state.pathSearch.startedAt or now
    state.pathSearch = nil
    state.pathSearchHolding = nil
    state.provisionalAdvances = 0
    state.lastProgressAt = now
    state.path = path
    state.pathDoorBashTool = path and completedSearch
        and completedSearch.pathOptions.allowDoorBash == true
        and completedSearch.pathOptions.doorBashTool or nil
    state.lastPlanDurationMs = math.max(0, now - completedSearchStartedAt)
    SC.WorkRoutes.count(path and "navigation.astar.completed"
        or "navigation.astar.failed")
    SC.Navigation._resetRouteProjection(state)
    -- `path and nil or fallback` always evaluates the fallback, because the
    -- middle operand is falsy: a successful route was recording a failure.
    if path ~= nil then
        state.pathFailure = nil
    else
        state.pathFailure = completedSearch and completedSearch.failure or {
            failureClass = reason == "budget" and "budget_exhausted" or "blocked_static",
            nativeFallbackAllowed = reason == "budget",
            rejections = {},
        }
    end
    -- The goal stays the real one: arriving at the end of a partial route
    -- is not arriving, so the next request plans the rest of the way.
    if reason == "budget" or reason == "partial" or reason == "unreachable" then
        SC.Navigation._noteBudgetFailure(state, planningGoal, now)
    elseif path ~= nil then
        SC.Navigation._clearBudgetFailures(state)
    end
    state.pathIsPartial = (path ~= nil and reason == "partial") or nil
    -- A multi-target search ends at the first reachable standing tile by
    -- walking cost. Make that endpoint the owned goal before the next
    -- requestAny pulse, or its old nearest-tile goal would discard the path.
    if path and not state.pathIsPartial and multipleGoals then
        local endpoint = path[#path]
        for _, candidate in ipairs(requestIntent.goalCandidates) do
            if operations.sameSquare(endpoint, candidate) then
                goalSquare = candidate
                requestedGoalSquare = candidate
                requestIntent.targetSquare = candidate
                requestIntent.requestedGoalSquare = candidate
                state.goalSquare = candidate
                state.multiGoalSelected = candidate
                local currentTargetSignature = operations.routeTargetSignature(candidate, requestIntent)
                state.routeTargetSignature = currentTargetSignature
                local requestedWorkRouteKey = SC.WorkRoutes.key(actor, candidate,
                    requestIntent)
                state.workRouteKey = requestedWorkRouteKey
                if state.lastApproachRequest then
                    state.lastApproachRequest.goal = candidate
                end
                break
            end
        end
    end
    state.pathGoalSquare = path and planningGoal or nil
    if path and not state.pathIsPartial and multipleGoals then
        state.pathGoalSquare = goalSquare
    end
    state.pathStealthAvoidance = requestIntent.stealthAvoidance
    state.stealthRouteExposure = path and routeReport
        and routeReport.selectedDanger or nil
    state.nextStealthRepathAt = requestIntent.stealthAvoidance
        and now + (utility.config("navigationStealthRepathMs")) or nil
    state.pathEmergencyVegetation = requestIntent.urgent == true and routeReport
        and routeReport.selectedEmergencyVegetation == true
    state.pathIndex = path and 2 or 1
    state.routeCandidateCount = routeReport and routeReport.candidateCount or (path and 1 or 0)
    state.routeSelectedIndex = routeReport and routeReport.selectedOriginalIndex or 1
    state.routeSelectedScore = routeReport and routeReport.selectedScore or nil
    state.routeEvaluations = routeReport and routeReport.routes or nil
    state.nextRepathAt = now + (utility.config("navigationRepathMs"))
    SC.Navigation._joinCompletedSearchPath(actor, state, sourceSquare,
        completedSearch, requestIntent, now)
    return nil, goalSquare
end

local function shortOrderRoute(utility, intent, source, goal, options)
    if utility.distance(source, goal) > SHORT_ORDER_METRES
        or not calmOrder(utility, intent, source, goal, options) then return nil end
    local performance = SC.Performance
    local remaining = performance and performance.remainingBudgetMs and performance.remainingBudgetMs()
    local budget = math.min(remaining or math.huge, utility.config("navigationSliceBudgetMs"))
    if budget <= 0 then return nil end
    local slice = SC.PathSearch.newSlice({ clock = performance and performance.preciseNowMs }, budget)
    options.shortRouteSlice, options.allowOccupiedFinal = slice, false
    local path = SC.Navigation._fastOpenRouteForRequest(source, goal, options)
    options.shortRouteSlice, options.allowOccupiedFinal = nil, nil
    return path, slice
end

-- Try immediate routes before opening or resuming a bounded search. A non-nil
-- first result finishes the request. Otherwise movement uses the returned goal.
function Request.planRoute(operations, utility, trace, actor, state, sourceSquare,
        goalSquare, requestIntent, now, service, token, requestedGoalSquare,
        multipleGoals, requestedWorkRouteKey, knownLockedRoom)
    if trace then trace:mark("nav.plan_options") end
    local followRouting = operations.navigation._isFollowRouting(requestIntent)
    -- A moving formation goal values first response over route diversity. The
    -- old code waited for up to two optional alternatives after the primary
    -- route was already usable, adding several follow ticks of visible delay.
    local evaluateAlternatives = followRouting and not operations.isMovingTargetIntent(requestIntent)
    local pathOptions = {
        actor = actor,
        action = requestIntent.action,
        urgent = requestIntent.urgent == true,
        emergency = requestIntent.emergency == true,
        survivalCritical = requestIntent.survivalCritical == true,
        snapshot = requestIntent.snapshot,
        blockedEdges = state.blockedEdges,
        blockedSquares = state.blockedSquares,
        routeMemory = state.routeMemory,
        now = now,
        vegetationScale = requestIntent.urgent == true
            and (utility.config("navigationEmergencyVegetationScale")) or 1,
        -- Ordinary travel never enters active fire or a live trap. A
        -- survival-critical route may do so only at a deliberately large
        -- cost when topology finds no safe alternative.
        allowHazards = requestIntent.urgent == true,
    }
    if multipleGoals then pathOptions.goalSquares = requestIntent.goalCandidates end
    if requestIntent.expeditionEntryPortal then
        pathOptions.nodeBudget = 650
        pathOptions.squareAdmission = function(square)
            local _, _, floor = utility.position(square)
            local room, known = utility.call(square, "getRoom")
            return floor == 0 and known and room == nil
        end
    end
    if requestIntent.doorBashAsLastResort == true
        and requestIntent.draggingBody ~= true
        and SC.NativeActions
        and type(SC.NativeActions.doorBashTool) == "function" then
        if trace then trace:mark("nav.plan_bash_tool") end
        pathOptions.doorBashTool = SC.NativeActions.doorBashTool(actor)
        pathOptions.doorBashAsLastResort = pathOptions.doorBashTool ~= nil
        -- The normal incremental search may expire before exhausting a
        -- large outdoor component. A fully inspected nearby room with no
        -- ordinary entrance has already proved the last-resort case.
        if trace then trace:mark("nav.plan_sealed_room") end
        if state.pathSearch == nil
            and pathOptions.doorBashAsLastResort
            and SC.Navigation._sealedGoalRoomForBash(actor,
                sourceSquare, goalSquare, pathOptions.doorBashTool) then
            pathOptions.allowDoorBash = true
            pathOptions.doorBashTargetRoom =
                select(1, utility.call(goalSquare, "getRoom"))
        end
    end
    -- A companion dragging a body walks backwards through the stock
    -- grapple: no climbing, windows, stairs or slopes, doors only.
    if requestIntent.draggingBody == true then pathOptions.draggingBody = true end
    if requestIntent.workCampOnly == true then
        -- A job can wait for the person who stands in its only way in.
        pathOptions.tellWhenShutOut = true
        pathOptions.squareAdmission = function(square)
            return SC.Navigation._workSquareAdmitted(square, requestIntent)
        end
    end
    if requestIntent.homeCargoRoute == true and requestIntent.workCampOnly == true
        and requestIntent.workReach == true and (requestIntent.action == "move_to_base_storage"
            or requestIntent.action == "move_to_car_trunk") then
        pathOptions.homeCargoRoute = true
        pathOptions.nodeBudget = 1800
    end
    if requestIntent.stealthAvoidance then
        pathOptions.stealthAvoidance = true
        pathOptions.nodeBudget = utility.config("navigationStealthNodeBudget")
        -- Score against a small refreshable overlay rather than the frozen
        -- request snapshot, so a threat that dies or leaves during this
        -- multi-frame search stops distorting the route (review 3.5).
        local overlay = operations.buildStealthOverlay(requestIntent.snapshot)
        pathOptions.stealthOverlay = overlay
        pathOptions.squarePenalty = function(square)
            return operations.stealthThreatPenalty(square, overlay)
        end
    end
    if trace then trace:mark("nav.plan_route_choice") end
    local stationaryRouting = SC.WorkRoutes.stationaryFastRouteRequested(requestIntent)
    local shortRouteSlice
    if state.pathSearch == nil then
        local immediatePath, immediateReason, cachedEntry
        if not knownLockedRoom and not requestIntent.engineRoute
            and not followRouting and not stationaryRouting and requestedWorkRouteKey == nil then
            immediatePath, shortRouteSlice = shortOrderRoute(
                utility, requestIntent, sourceSquare, goalSquare, pathOptions)
            if immediatePath ~= nil then immediateReason = "fast_ordered_route" end
        end
        if (followRouting or stationaryRouting or requestedWorkRouteKey ~= nil)
            and requestIntent.formationMode == "trail"
            and type(requestIntent.followTrack) == "table" then
            if trace then trace:mark("nav.plan_follow_track") end
            immediatePath = SC.Navigation._followTrackRouteForRequest(
                sourceSquare, goalSquare, requestIntent.followTrack, pathOptions)
            if immediatePath ~= nil then immediateReason = "player_track_route" end
        end
        if immediatePath == nil and (followRouting or stationaryRouting or requestedWorkRouteKey ~= nil) then
            if trace then trace:mark("nav.plan_fast_open_route") end
            if stationaryRouting then
                pathOptions.maximumSteps = utility.config(
                    "navigationStationaryFastRouteMaximumSteps")
                SC.WorkRoutes.count("navigation.stationary-fast.lookups")
            end
            -- In a verified open-ground column, a moving teammate on a
            -- route square is traffic handled by tacticalStep, not a
            -- static reason to start a new A-star search every pulse.
            -- Keep ordinary routes and the planner's crowd costs intact.
            local columnFlow = requestIntent.formationMode == "open"
                and requestIntent.formationShape == "column"
            local priorIgnoreLivingCrowds = pathOptions.ignoreLivingCrowds
            if columnFlow then pathOptions.ignoreLivingCrowds = true end
            immediatePath = SC.Navigation._fastOpenRouteForRequest(
                sourceSquare, goalSquare, pathOptions)
            if columnFlow then
                pathOptions.ignoreLivingCrowds = priorIgnoreLivingCrowds
            end
            if immediatePath ~= nil then
                immediateReason = stationaryRouting
                    and "fast_stationary_route" or "fast_open_route"
                if stationaryRouting then
                    SC.WorkRoutes.count("navigation.stationary-fast.hits")
                end
            elseif stationaryRouting then
                SC.WorkRoutes.count("navigation.stationary-fast.misses")
            end
        end
        if immediatePath == nil and requestedWorkRouteKey ~= nil then
            if trace then trace:mark("nav.plan_cached_work_route") end
            if multipleGoals and SC.WorkRoutes.storageRouteRequested(requestIntent) then
                local endpoint, endpointKey
                immediatePath, cachedEntry, endpoint, endpointKey = SC.WorkRoutes.lookupCandidates(
                    actor, sourceSquare, requestIntent.goalCandidates, requestIntent, pathOptions, now)
                if immediatePath ~= nil then
                    goalSquare, requestedGoalSquare = endpoint, endpoint
                    requestIntent.targetSquare, requestIntent.requestedGoalSquare = endpoint, endpoint
                    state.goalSquare, state.multiGoalSelected = endpoint, endpoint
                    local currentTargetSignature = operations.routeTargetSignature(endpoint, requestIntent)
                    state.routeTargetSignature = currentTargetSignature
                    requestedWorkRouteKey = endpointKey
                    if state.lastApproachRequest then state.lastApproachRequest.goal = endpoint end
                end
            elseif not multipleGoals then
                immediatePath, cachedEntry = SC.WorkRoutes.lookup(
                    actor, sourceSquare, requestedWorkRouteKey, pathOptions, now)
            end
            if immediatePath ~= nil then immediateReason = "work_route_cache" end
        end
        if immediatePath ~= nil then
            if trace then trace:mark("nav.plan_install_route") end
            state.path = immediatePath
            state.pathDoorBashTool = nil
            state.pathFailure = nil
            state.pathGoalSquare = goalSquare
            state.pathStealthAvoidance = false
            state.pathEmergencyVegetation = false
            state.pathIndex = 2
            state.pathSearchHolding = nil
            state.pathReason = immediateReason
            state.activeWorkRoute = cachedEntry
            state.workRouteKey = requestedWorkRouteKey
            state.expandedNodes = 0
            state.lastPlanDurationMs = 0
            state.routeCandidateCount = 1
            state.routeSelectedIndex = 1
            state.routeSelectedScore = nil
            state.routeEvaluations = nil
            state.lastProgressAt = now
            state.nextRepathAt = now
                + (utility.config("navigationRepathMs"))
            state.routeReplanCount = (state.routeReplanCount or 0) + 1
            SC.Navigation._resetRouteProjection(state)
        end
    end
    -- Distant Follow, outdoor vehicle detours and engineRoute walks use
    -- the engine without spending a stationary Lua search first. The native
    -- lease below still owns live door, hazard, crowd and progress checks.
    if trace then trace:mark("nav.plan_engine_eligibility") end
    local longRangeEngine = not knownLockedRoom
        and not state.path and state.pathSearch == nil
        and SC.Navigation._followUsesEngine(requestIntent, sourceSquare, goalSquare,
            followRouting)
    if longRangeEngine then
        state.pathReason = "budget"
        state.pathFailure = {
            failureClass = "budget_exhausted", nativeFallbackAllowed = true, rejections = {},
        }
    end
    if not state.path and not longRangeEngine then
        return searchAndPublish(operations, utility, trace, actor, state, sourceSquare,
            goalSquare, requestIntent, now, service, token, requestedGoalSquare,
            multipleGoals, pathOptions, followRouting, evaluateAlternatives, shortRouteSlice)
    end
    return nil, goalSquare
end

local function U()
    return SC.GameplayUtil
end

local function configureTacticalRetreat(operations, actor, sourceSquare, nextSquare,
        afterSquare, kind, intent)
    local action = tostring(intent.action or "")
    if action ~= "combat_retreat" and action ~= "ordered_retreat" then return false end
    if intent.survivalCritical == true then
        -- An overrun is an escape, not a fighting withdrawal. Turning toward
        -- the route lets vanilla use the run blend instead of a slower aimed
        -- backstep while the companion is already being overwhelmed.
        intent.tacticalRetreat = nil
        intent.tacticalStrafe = nil
        intent.keepFacing = nil
        intent.facingTarget = nil
        intent.weaponReady = false
        return false
    end

    -- Backward movement is reserved for flat, visible, obstacle-free ground.
    -- At a choke point the companion must watch its feet, turn normally and
    -- let the door/window/stair/vegetation animation own the crossing.
    local snapshot = type(intent.snapshot) == "table" and intent.snapshot or {}
    local threat = intent.awayFrom or intent.facingTarget
    local immediate = tonumber(snapshot.closeImmediateCount)
        or tonumber(snapshot.immediateCount) or #(snapshot.immediateAttackers or {})
    local unsafe = kind ~= "open" or operations.squareHasStairs(sourceSquare) or operations.squareHasStairs(nextSquare)
        or operations.squareHasBush(sourceSquare) or operations.squareHasBush(nextSquare)
        or operations.squareNearTree(sourceSquare) or operations.squareNearTree(nextSquare)
        or operations.squareNearVehicle(sourceSquare) or operations.squareNearVehicle(nextSquare)
        or snapshot.encircled == true
        or immediate > (U().config("combatTacticalRetreatMaxImmediate"))
    local distance = threat and U().distance(actor, threat) or math.huge
    unsafe = unsafe or threat == nil or not U().sameFloor(actor, threat)
        or not U().canSee(actor, threat)
        or distance < (U().config("combatTacticalRetreatMinDistance"))
        or distance > (U().config("combatTacticalRetreatMaxDistance"))
        or U().edgeBlocked(sourceSquare, nextSquare)
        or operations.turnAt(sourceSquare, nextSquare, afterSquare) ~= nil

    if unsafe then
        intent.tacticalRetreat = nil
        intent.tacticalStrafe = nil
        intent.keepFacing = nil
        intent.facingTarget = nil
        intent.weaponReady = false
        return false
    end
    intent.tacticalRetreat = true
    intent.tacticalStrafe = true
    intent.keepFacing = true
    intent.facingTarget = threat
    intent.weaponReady = true
    intent.mode = "walk"
    return true
end

-- Recheck the live affordance, resolve traffic, and submit a legal step.
local function traverseEdge(operations, utility, trace, actor, state, sourceSquare,
        goalSquare, requestIntent, now, service, token, nextSquare, afterSquare,
        emergencyBushStep)
    if trace then trace:mark("nav.validate_live_edge") end
    local barrier, kind = operations.barrierBetween(sourceSquare, nextSquare)
    -- Recheck a retained edge against the hauling policy before any traversal
    -- action. A route cached before the grab, or a changed window/door, must
    -- never make a worker climb while holding a corpse.
    if requestIntent.draggingBody == true then
        local permitted, dragReason = SC.Navigation.dragEdgeAllowed(
            actor, sourceSquare, nextSquare, now)
        if permitted ~= true then
            operations.rememberFailure(actor, state, sourceSquare, nextSquare,
                dragReason or "drag_edge_blocked", now, "drag_route_replan")
            return false, dragReason or "drag_edge_blocked"
        end
    end
    if requestIntent.workCampOnly == true
        and not SC.Navigation._workSquareAdmitted(nextSquare, requestIntent) then
        state.path, state.pathGoalSquare, state.pathSearch = nil, nil, nil
        return false, "work_path_outside_camp"
    end
    if kind == "open" then
        local edge = SC.Navigation.edgeAffordance(sourceSquare, nextSquare)
        if edge and edge.kind == "slope" then kind = "slope" end
    end
    if kind == "diagonal" then
        local diagonal = SC.Topology and type(SC.Topology.classifyEdge) == "function"
            and SC.Topology.classifyEdge(actor, sourceSquare, nextSquare, {
                blockedEdges = state.blockedEdges,
                blockedSquares = state.blockedSquares,
                routeMemory = state.routeMemory,
                now = now,
                allowHazards = requestIntent.urgent == true,
            }) or nil
        if not diagonal or diagonal.traversable ~= true
            or diagonal.affordance ~= "diagonal_open" then
            operations.rememberFailure(actor, state, sourceSquare, nextSquare,
                "diagonal_corner", now, "map_replan")
            return false, "diagonal_corner"
        end
        -- Execution can use the ordinary normalized MoveForward vector once the
        -- topology service has proved the whole corner clear.
        barrier, kind = nil, "open"
        requestIntent.diagonalStep = true
    end
    local passageAccepted, passageStatus = SC.Navigation._ensureGroupPassageForRequest(
        actor, state, sourceSquare, nextSquare, kind, requestIntent, now)
    if passageAccepted ~= true then
        -- `x == false and false or true` always yields true, because the middle
        -- operand is itself false. The helper is deliberately tri-state -- true
        -- admits, nil is a successful hold, false means the stop could not be
        -- established -- and a genuine failure was being reported as accepted
        -- work. Same Lua pitfall as the pathFailure expression, different site.
        return passageAccepted ~= false,
            passageStatus or "holding_group_passage"
    end
    if kind == "door" then
        if not barrier then return false, "missing_door" end
        if SC.Topology.objectLocked(barrier) and not operations.objectOpen(barrier)
            and not SC.Topology.actorCanUnlock(actor, barrier, sourceSquare)
            and state.pathDoorBashTool ~= nil then
            local started, status = SC.Navigation._beginDoorBashForRequest(
                actor, state, barrier, sourceSquare, now, requestIntent)
            if not started then
                operations.rememberFailure(actor, state, sourceSquare, nextSquare,
                    status, now, "door_bash_replan")
                return false, status
            end
            return true, status
        end
        local canCross, status = operations.handleDoor(actor, state, barrier, sourceSquare, nextSquare, now)
        if canCross == false then
            operations.rememberFailure(actor, state, sourceSquare, nextSquare, status, now, "door_replan")
            return false, status
        elseif canCross == nil then
            return true, status
        end
    elseif kind == "window" then
        if not barrier then return false, "missing_window" end
        local canCross, status = operations.handleWindow(actor, state, barrier, sourceSquare, nextSquare, now, requestIntent)
        if canCross == false then
            operations.rememberFailure(actor, state, sourceSquare, nextSquare, status, now, "window_replan")
            return false, status
        end
        return true, status
    elseif kind == "window_frame" then
        if not barrier then return false, "missing_window_frame" end
        local canCross, status = operations.handleWindowFrame(
            actor, barrier, sourceSquare, nextSquare, now, requestIntent)
        if canCross == false then
            operations.rememberFailure(actor, state, sourceSquare, nextSquare, status, now, "window_frame_replan")
            return false, status
        end
        return true, status
    elseif kind == "blocked" or kind == "invalid" then
        operations.rememberFailure(actor, state, sourceSquare, nextSquare, "edge_blocked", now, "map_replan")
        return false, "edge_blocked"
    end

    if kind == "fence" and utility.companionTallFenceBlock and SC.Topology
        and SC.Topology.fenceHeight and SC.Topology.fenceHeight(barrier, sourceSquare, nextSquare) == "tall" then
        local blocked = utility.companionTallFenceBlock(actor, now)
        if blocked then
            operations.rememberFailure(actor, state, sourceSquare, nextSquare, blocked, now)
            return false, blocked
        end
    end

    local tacticalAccepted, tacticalStatus = operations.tacticalStep(
        actor, state, sourceSquare, nextSquare, afterSquare, kind, requestIntent, now
    )
    if tacticalAccepted == false then return false, tacticalStatus end
    if tacticalAccepted == nil then return true, tacticalStatus end
    if kind == "door" or kind == "fence" then
        local aligned, alignmentStatus = operations.alignDoorApproach(
            actor, sourceSquare, nextSquare, requestIntent, kind, state)
        if aligned == false then
            operations.rememberFailure(actor, state, sourceSquare, nextSquare,
                alignmentStatus or (kind .. "_approach_rejected"), now,
                kind .. "_alignment_replan")
            return false, alignmentStatus or (kind .. "_approach_rejected")
        elseif aligned == nil then
            return true, alignmentStatus or ("aligning_" .. kind .. "_approach")
        end
    end
    if kind == "fence" then
        local climbed, climbStatus = SC.Navigation._handleFenceForRequest(
            actor, barrier, sourceSquare, nextSquare, requestIntent)
        if climbed ~= true then
            operations.rememberFailure(actor, state, sourceSquare, nextSquare,
                climbStatus or "fence_climb_rejected", now, "fence_replan")
            return false, climbStatus or "fence_climb_rejected"
        end
        return true, climbStatus
    end
    configureTacticalRetreat(operations, actor, sourceSquare, nextSquare, afterSquare, kind, requestIntent)

    if trace then trace:mark("nav.scan_crowd") end
    local blocker = (not requestIntent.urgent
            or requestIntent.action == "combat_approach")
        and operations.personalSpaceBlocker(actor, nextSquare, requestIntent.snapshot) or nil
    local crowdChoke = kind == "door" or kind == "fence"
        or kind == "stairs" or kind == "slope"
    local blockerType = blocker and (utility.isCompanion(blocker)
        and "companion_crowd" or "player_crowd") or nil
    if not blocker then blocker, blockerType = utility.movingBlocker(nextSquare, actor, { swept = true }) end
    if blocker then
        if trace then trace:mark("nav.crowd_recovery") end
        if state.yieldBlocker ~= blocker or state.yieldSquare ~= nextSquare then
            state.yieldBlocker = blocker
            state.yieldSince = now
            state.yieldSquare, state.triedCrowdClearance = nextSquare, nil
            operations.recordMovement(actor, "traffic_blocked", {
                blocker = blockerType, nextSquare = nextSquare,
                status = "blocked_by:" .. tostring(utility.idOf(blocker)),
            })
        end
        local waited = now - (state.yieldSince or now)
        local forced = state.forcedYieldFor
        local forcedActive = forced == blocker and not utility.isDead(forced)
            and utility.sameFloor(actor, forced)
            and utility.distanceSq(actor, forced) <= 9
        if forcedActive then
            state.yieldBlocker = forced
            if operations.lateralYield(actor, state, sourceSquare, nextSquare, requestIntent, now) then
                operations.recordMovement(actor, "forced_yield", {
                    status = "yielded_for:" .. tostring(utility.idOf(forced)),
                    nextSquare = nextSquare,
                })
                state.forcedYieldFor = nil
                return true, "yielding_to_higher_priority"
            end
            if not utility.stop(actor) then return false, "forced_yield_stop_rejected" end
            return true, "holding_forced_yield"
        elseif forced then
            state.forcedYieldFor = nil
        end
        local companionBlocker = utility.isCompanion(blocker)
        -- Asking someone with a broken leg to step aside is waiting for nothing.
        local cannotMove = companionBlocker and SC.Registry and SC.Registry.blocksMovement
            and SC.Registry.blocksMovement(blocker) == true
        local ownRightOfWay = companionBlocker and not cannotMove
            and operations.hasRightOfWay(actor, requestIntent, blocker)
        if ownRightOfWay and SC.NavTraffic.pollYield(actor, now, requestIntent.snapshot) then
            if not utility.stop(actor) then return false, "traffic_priority_stop_rejected" end
            return true, "waiting_for_companion_clearance"
        end
        local yieldAfter = utility.config("navigationYieldMs")
        if blockerType == "player_crowd" and waited >= yieldAfter
            and utility.sameSquare(blocker, nextSquare) then
            -- The route planner only charges a modest crowd cost, so it can
            -- repeatedly choose the shortest route through a player who is
            -- standing still. Temporarily exclude that tile and search for a
            -- real way around; the memory clears as soon as the player moves.
            SC.Navigation.rememberCrowdedSquare(state, blocker, nextSquare, now)
            state.path, state.pathGoalSquare, state.pathSearch = nil, nil, nil
            state.pathIndex, state.nextRepathAt = 1, 0
            if not utility.stop(actor) then return false, "player_crowd_stop_rejected" end
            return true, "rerouting_around_player"
        end
        -- In open terrain the moving actor first steps around silently. A spoken
        -- "move" request is appropriate only after that failed, while a true
        -- door/fence/stair choke may request clearance sooner.
        if ownRightOfWay and not crowdChoke and waited >= yieldAfter
            and operations.lateralYield(actor, state, sourceSquare, nextSquare, requestIntent, now) then
            SC.Navigation.rememberCrowdedSquare(state, blocker, nextSquare, now)
            operations.recordMovement(actor, "silent_lateral_avoidance", {
                blocker = blockerType, nextSquare = nextSquare,
                status = "avoided:" .. tostring(utility.idOf(blocker)),
            })
            return true, "yielding_personal_space"
        end
        local requestAfter = crowdChoke
            and (utility.config("navigationChokeCrowdRequestMs"))
            or (utility.config("navigationCrowdRequestMs"))
        -- A delayed decision may first see this occupied square after the
        -- deadlock deadline. Give the priority worker one clearance attempt
        -- in that case, then fall back to the normal detour if it still fails.
        if ownRightOfWay and waited >= requestAfter and (not state.triedCrowdClearance
            or waited < (utility.config("navigationTrafficDeadlockMs"))) then
            state.triedCrowdClearance = true
            local otherState = operations.stateFor(blocker)
            if otherState.forcedYieldFor ~= actor then
                local clearance = SC.Navigation._crowdClearanceSquareForRequest(blocker, actor, nextSquare,
                    requestIntent.snapshot, not crowdChoke)
                if clearance then
                    local session, started = SC.NavTraffic.beginYield(actor, blocker,
                        state, otherState, clearance, nextSquare, requestIntent, now, not crowdChoke)
                    if session and started and SC.role("crowdYield") and type(SC.role("crowdYield").crowdYield) == "function" then
                        pcall(SC.role("crowdYield").crowdYield, actor, blocker, now)
                    end
                    operations.recordMovement(actor, "yield_requested", {
                        status = "asked:" .. tostring(utility.idOf(blocker)),
                        nextSquare = nextSquare,
                    })
                    operations.recordMovement(blocker, "yield_received", {
                        status = "requested_by:" .. tostring(utility.idOf(actor)),
                    })
                end
            end
            if not utility.stop(actor) then return false, "traffic_priority_stop_rejected" end
            return true, "waiting_for_companion_yield"
        end
        if waited >= yieldAfter
            and operations.lateralYield(actor, state, sourceSquare, nextSquare, requestIntent, now) then
            SC.Navigation.rememberCrowdedSquare(state, blocker, nextSquare, now)
            operations.blacklistEdge(state, sourceSquare, nextSquare, blockerType, blocker, now,
                "dynamic_square", "high")
            operations.recordBlocker(actor, state, blockerType, blocker, nextSquare, nil,
                "lateral_yield", now, "dynamic_square", "high")
            return true, "yielding_personal_space"
        end
        if waited >= (cannotMove and yieldAfter or utility.config("navigationTrafficDeadlockMs"))
            and SC.Navigation.rememberCrowdedSquare(state, blocker, nextSquare, now) then
            state.path, state.pathGoalSquare, state.pathSearch = nil, nil, nil
            state.pathIndex, state.nextRepathAt = 1, 0
            if not utility.stop(actor) then return false, "crowd_detour_stop_rejected" end
            return true, "rerouting_around_crowd"
        end
        if not utility.stop(actor) then return false, "personal_space_stop_rejected" end
        return true, "holding_personal_space"
    end
    if trace then trace:mark("nav.prepare_motion") end
    -- Time spent waiting for someone to step aside is not a stalled walk.
    -- Counting it dropped the route the moment the way was clear.
    if state.yieldBlocker and SC.NavTraffic.resumeAfterYield(actor, now) then state.lastProgressAt = now end
    SC.NavTraffic.pollYield(actor, now, requestIntent.snapshot)
    if SC.role("crowdYield") and type(SC.role("crowdYield").crowdYieldClear) == "function" then
        pcall(SC.role("crowdYield").crowdYieldClear, actor, now)
    end
    state.yieldSince = nil
    state.yieldBlocker = nil
    state.yieldSquare, state.triedCrowdClearance = nil, nil
    state.forcedYieldFor = nil
    if not requestIntent.urgent and not operations.reserveStep(nextSquare, actor, state, requestIntent, now) then
        if not utility.stop(actor) then return false, "right_of_way_stop_rejected" end
        return true, "yielding_right_of_way"
    end

    requestIntent.action = requestIntent.action or "move"
    requestIntent.nextSquare = nextSquare
    requestIntent.direction = operations.directionBetween(sourceSquare, nextSquare)
    requestIntent.path = state.path
    requestIntent.pathIndex = state.pathIndex
    local nextDistance = utility.distance(actor, nextSquare)
    if nextDistance <= (utility.config("navigationMicroDistance"))
        and not utility.edgeBlocked(sourceSquare, nextSquare) and kind == "open" then
        requestIntent.direct = true
        requestIntent.collisionValidated = true
    else
        requestIntent.direct = false
    end
    if kind == "open" then
        local vegetationClearance = operations.squareNearTree(sourceSquare)
            or operations.squareNearTree(nextSquare)
        local vehicleClearance = operations.squareNearVehicle(sourceSquare)
            or operations.squareNearVehicle(nextSquare)
        if vegetationClearance or vehicleClearance then
            -- Let the stock path behavior steer the collision capsule through
            -- the remaining clearance instead of pushing toward the tile centre.
            requestIntent.direct = false
            requestIntent.enginePath = true
            requestIntent.vegetationClearance = vegetationClearance
            requestIntent.vehicleClearance = vehicleClearance
        end
    end
    if kind == "open" and SC.Navigation._directStallNeedsNativeEdgeForTests(
            state, goalSquare, now, sourceSquare, nextSquare) then
        requestIntent.direct = false
        requestIntent.enginePath = true
        requestIntent.directStallFallback = true
    end
    if kind == "open" and requestIntent.direct == true
        and requestIntent.enginePath ~= true then
        local aimX, aimY, aimSquare = SC.Navigation._continuousFollowVectorForRequest(
            actor, state, sourceSquare, requestIntent)
        if aimX ~= nil then
            requestIntent.dx, requestIntent.dy = aimX, aimY
            requestIntent.continuousFollow = true
            requestIntent.continuousAimSquare = aimSquare
        end
        -- Every ordinary step on open ground turns on the move, not only
        -- blended follow steps. A plain tile step used the 37-degree
        -- stop-and-turn, so a companion walking to a sink or a container
        -- stopped and turned at every bend of an indoor route. Doorways,
        -- windows, stairs and tactical moves keep their own alignment.
        requestIntent.continuousFollow = true
    end
    if now > (tonumber(state.openDoorDirectUntil) or 0) then
        state.openDoorDirectKey = nil
        state.openDoorDirectUntil = nil
    end
    local openDoorFallback = kind == "door" and operations.objectOpen(barrier)
        and state.openDoorDirectKey == operations.edgeKey(sourceSquare, nextSquare)
        and now <= (tonumber(state.openDoorDirectUntil) or 0)
    if openDoorFallback then
        requestIntent.direct = true
        requestIntent.collisionValidated = true
        requestIntent.openDoorFallback = true
        requestIntent.enginePath = nil
        requestIntent.nativeAffordance = nil
    elseif kind == "door" or kind == "stairs" or kind == "slope" or kind == "fence" then
        -- Once Lua has approved the affordance and any explicit door action,
        -- let PathFindBehavior2 own the complete collision capsule transition.
        -- Reclaiming it as a one-tile MoveForward step is what caused doorway,
        -- stair and fence oscillation in earlier playtests.
        requestIntent.direct = false
        requestIntent.enginePath = true
        requestIntent.nativeAffordance = kind
    end
    if emergencyBushStep then
        -- Build 42 owns collision, slowdown and bush animation for this edge.
        -- Tactical strafe resumes automatically after both squares are clear.
        requestIntent.direct = false
        requestIntent.enginePath = true
        requestIntent.vegetationClearance = true
    end
    if SC.role("camp") and SC.role("camp").watchMovementPermitted
        and not SC.role("camp").watchMovementPermitted(actor, nextSquare, requestIntent) then
        utility.stop(actor)
        return false, "watch_indoor_duty"
    end
    state.lastAttemptFrom, state.lastAttemptTo = sourceSquare, nextSquare
    if trace then trace:mark("nav.submit_step") end
    local moved, movementReason = utility.move(actor, requestIntent.mode, requestIntent)
    state.lastMovementReason = movementReason
    if requestIntent.enginePath ~= true then
        operations.navigation._noteDirectMotionCommand(state, now, moved, movementReason)
    end
    if not moved then
        if SC.Navigation._waitingForVisualResult(movementReason) then return true, "waiting_for_visual_result" end
        if requestIntent.enginePath == true
            and SC.Navigation._scheduleNativeRetryForRequest(
                state, nextSquare, movementReason, now) then
            return true, "native_verification_retry"
        end
        operations.rememberFailure(actor, state, sourceSquare, nextSquare,
            movementReason or "movement_rejected", now, "direct_replan")
        return false, "movement_rejected"
    end
    SC.WorkRoutes.noteFirstMotion(actor, state, now, state.pathReason or "route_step")
    if service and token then
        if token.phase == "recovering" and type(service.transition) == "function" then
            service.transition(token, "approaching", { strategy = "route_step" })
        end
        if type(service.progress) == "function" then
            service.progress(token, "move:" .. tostring(operations.squareKey(sourceSquare))
                .. ">" .. tostring(operations.squareKey(nextSquare)), {
                    strategy = requestIntent.enginePath == true and "native_edge" or "direct",
                })
        end
    end
    if requestIntent.enginePath == true then
        if requestIntent.directStallFallback == true then
            state.directStallNativeGoalKey = nil
            state.directStallNativeUntil = nil
            state.directStallNativeEdgeKey = nil
        end
        operations.beginNativeLease(state, { nextSquare }, sourceSquare, nextSquare,
            goalSquare, now, requestIntent.vegetationClearance
                and "vegetation_corridor"
                or requestIntent.vehicleClearance and "vehicle_corridor"
                or "native_edge", false,
            operations.isMovingTargetIntent(requestIntent), requestIntent.nativeAffordance,
            actor, requestIntent)
        SC.NavTraffic.extendChoke(state, actor, state.nativeLease and state.nativeLease.expires)
    end
    return true, "moving"
end

-- Project the retained route onto the current square. Without a playable
-- edge, the verified native fallback owns the move or reports the terminal reason.
function Request.advanceRoute(operations, utility, trace, actor, state, sourceSquare,
        goalSquare, requestIntent, now, service, token, knownLockedRoom, returnReceipt)
    if trace then trace:mark("nav.project_and_check_step") end
    local nextSquare, afterSquare
    -- A projected turn can discard a proof while the actor is physically
    -- entering its next tile. Verified shelter progress follows real squares.
    if state.path and not (returnReceipt and returnReceipt.shelterPause) then
        SC.Navigation._correctRouteProjectionForTests(actor, state, sourceSquare, requestIntent, now)
    end
    if state.path then
        if returnReceipt and returnReceipt.shelterPause
            and not SC.Navigation._advanceShelterCursor(state, sourceSquare) then
            return false, "shelter_route_changed"
        end
        while state.pathIndex <= #state.path and operations.sameSquare(sourceSquare, state.path[state.pathIndex]) do
            state.pathIndex = state.pathIndex + 1
            SC.Navigation._resetRouteProjection(state)
        end
        nextSquare = state.path[state.pathIndex]
        afterSquare = state.path[state.pathIndex + 1]
        if nextSquare and not operations.adjacentStep(sourceSquare, nextSquare,
                requestIntent.draggingBody == true)
            and not (returnReceipt and returnReceipt.shelterPause)
            and operations.tryReusePathSuffix(actor, state, sourceSquare, requestIntent, now) then
            while state.pathIndex <= #state.path
                and operations.sameSquare(sourceSquare, state.path[state.pathIndex]) do
                state.pathIndex = state.pathIndex + 1
            end
            nextSquare = state.path[state.pathIndex]
            afterSquare = state.path[state.pathIndex + 1]
        end
        if nextSquare and not operations.adjacentStep(sourceSquare, nextSquare,
                requestIntent.draggingBody == true) then
            -- A native local detour can move the actor off the Lua path while
            -- clearing a collision capsule. Discard that stale edge instead of
            -- issuing a non-adjacent manual step through world geometry.
            SC.NavTraffic.releaseStep(state, actor)
            state.path = nil
            state.pathGoalSquare = nil
            state.pathSearch = nil
            state.pathIndex = 1
            state.nextRepathAt = 0
            nextSquare, afterSquare = nil, nil
            requestIntent.pathSearchReason = "path_deviation"
        end
    end
    if returnReceipt and returnReceipt.shelterPause then
        if state.path ~= returnReceipt.path then return false, "shelter_route_changed" end
        if nextSquare then
            local x, y, z = utility.position(nextSquare)
            if x == nil or utility.gridSquare(x, y, z) ~= nextSquare then
                return false, "shelter_route_unloaded"
            end
            if sourceSquare ~= state.path[state.pathIndex - 1] then
                -- A diagonal walk can briefly touch the neighboring tile.
                -- Rejoin only over open ground, under the step rule the route
                -- was proved with: a leader escaping from inside the hazard
                -- may rejoin while still inside it, never moving back in.
                local _, edge = operations.barrierBetween(sourceSquare, nextSquare)
                if edge ~= "open" and edge ~= "diagonal" then return false, "shelter_route_changed" end
                local path = { sourceSquare, nextSquare }
                -- Judge the drift off the route as well as the step back.
                if not SC.role("roads").escapeRouteAllowed(returnReceipt.hazard,
                    { state.path[state.pathIndex - 1] or sourceSquare, sourceSquare, nextSquare },
                    state.path[1]) then
                    return false, "shelter_route_crosses_hazard"
                end
                local valid, reason = SC.WorkRoutes.validateReceiptPath(path, sourceSquare, nextSquare, {
                    actor = actor, blockedEdges = state.blockedEdges, blockedSquares = state.blockedSquares,
                    routeMemory = state.routeMemory, now = now, allowHazards = false, vegetationScale = 1,
                })
                if not valid then return false, reason or "shelter_route_changed" end
            end
        end
    end

    -- Cached coordinates remain candidates: the route service re-runs full
    -- topology and policy immediately before every retained edge.
    if nextSquare and state.activeWorkRoute then
        local stillPassable, changedReason = SC.WorkRoutes.validateNext(
            actor, state, sourceSquare, nextSquare, goalSquare, requestIntent, now)
        if stillPassable ~= true then
            SC.NavTraffic.releaseStep(state, actor)
            SC.Navigation._releaseChokeForRequest(state, actor)
            state.path, state.pathGoalSquare, state.pathSearch = nil, nil, nil
            state.pathIndex, state.nextRepathAt = 1, 0
            state.activeWorkRoute = nil
            state.pathSearchHolding = nil
            state.pathReason = "work_route_changed:"
                .. tostring(changedReason or "route_edge_changed")
            operations.recordMovement(actor, "work_route_changed", {
                status = changedReason or "route_edge_changed",
                targetSquare = goalSquare, nextSquare = nextSquare,
            })
            if not operations.holdForPathSearch(actor, state) then
                return false, "work_route_stop_rejected"
            end
            return true, "work_route_changed"
        end
    end
    if operations.poorSight(actor, sourceSquare, nextSquare or goalSquare, afterSquare, requestIntent) then
        state.weaponReadyUntil = now + (utility.config("navigationWeaponReadyHoldMs"))
    end
    -- Continuous approaches cross several room edges without a tactical
    -- pause. Raising the weapon here puts a local-player companion into
    -- PlayerAimState; it can stop at a clear door and trigger an "unknown"
    -- stuck recovery. A threat decision takes ownership and aims separately.
    requestIntent.weaponReady = requestIntent.draggingBody ~= true
        and requestIntent.continuousApproach ~= true
        and not operations.insideSecureBase(actor, requestIntent.snapshot)
        and now < (state.weaponReadyUntil or 0)
    if requestIntent.weaponReady and requestIntent.mode == "run" then requestIntent.mode = "walk" end

    local emergencyBushStep = requestIntent.urgent == true
        and (operations.squareHasBush(sourceSquare) or operations.squareHasBush(nextSquare))
    if emergencyBushStep then
        requestIntent.emergencyVegetation = true
        requestIntent.weaponReady = false
        requestIntent.mode = "walk"
    end

    if not nextSquare then
        if requestIntent.stalledReturnReceipt then return false, "return_entry_proof_lost" end
        if requestIntent.pathSearchReason == "path_deviation" then
            state.pathIsPartial, state.pathFailure = nil, nil
            if not operations.holdForPathSearch(actor, state) then
                return false, "path_deviation_stop_rejected"
            end
            return true, "path_deviation_replan"
        end
        -- A partial route is a promise of more planning, not a destination.
        -- Walking to its end left the exhausted table in place, and the planning
        -- gate requires `not state.path`, so no new search could start and the
        -- request fell through to terminal handling -- reporting a perfectly
        -- reachable goal as blocked after the companion had done exactly what
        -- the partial route asked of it. Clear it and plan the rest from where
        -- it actually got to. A search that then gains nothing fails for real,
        -- which is what ends the sequence.
        if state.pathIsPartial == true then
            state.path, state.pathIndex = nil, 1
            state.pathIsPartial, state.pathGoalSquare = nil, nil
            state.pathFailure, state.nextRepathAt = nil, 0
            SC.Navigation._resetRouteProjection(state)
            operations.recordMovement(actor, "partial_route_continues", {
                status = "partial",
                targetSquare = goalSquare,
                detail = state.pathReason,
            })
            return true, "partial_route_continues"
        end
        -- Native pathing is a deliberate fallback for an exhausted bounded
        -- search or an edge which specifically needs the engine. A proven
        -- static/policy failure must not become an opaque engine path.
        local failure = state.pathFailure
        local allowNative = not knownLockedRoom
            and not requestIntent.expeditionEntryPortal
            and requestIntent.workCampOnly ~= true and (state.pathReason == "budget"
            or operations.sameSquare(sourceSquare, goalSquare)
            or (type(failure) == "table" and failure.nativeFallbackAllowed == true)
            or requestIntent.nativeAffordance ~= nil)
        if not allowNative then
            local failureClass = type(failure) == "table" and failure.failureClass
                or "blocked_static"
            state.nextRepathAt = now
                + (utility.config("navigationTerminalRetryMs"))
            operations.recordMovement(actor, "path_terminal", {
                status = failureClass,
                targetSquare = goalSquare,
                detail = state.pathReason,
            })
            return false, "path_blocked:" .. tostring(failureClass)
        end
        requestIntent.action = requestIntent.action or "path"
        requestIntent.targetSquare = goalSquare
        requestIntent.enginePath = true
        requestIntent.pathSearchReason = state.pathReason
        requestIntent.nextSquare = goalSquare
        state.lastAttemptFrom, state.lastAttemptTo = sourceSquare, goalSquare
        if trace then trace:mark("nav.submit_native_path") end
        local moved, movementReason = utility.move(actor, requestIntent.mode, requestIntent)
        state.lastMovementReason = movementReason
        if not moved then
            if SC.Navigation._waitingForVisualResult(movementReason) then return true, "waiting_for_visual_result" end
            if SC.Navigation._scheduleNativeRetryForRequest(
                state, goalSquare, movementReason, now) then
                return true, "native_verification_retry"
            end
            operations.rememberFailure(actor, state, sourceSquare, goalSquare,
                movementReason or "engine_path_rejected", now, "engine_replan")
            return false, "engine_path_rejected"
        end
        SC.WorkRoutes.noteFirstMotion(actor, state, now, "engine_path")
        if service and token then
            if token.phase == "recovering" and type(service.transition) == "function" then
                service.transition(token, "approaching", { strategy = "engine_path" })
            end
            if type(service.progress) == "function" then
                service.progress(token, "move:" .. tostring(operations.squareKey(sourceSquare))
                    .. ">" .. tostring(operations.squareKey(goalSquare)), {
                        strategy = "engine_path",
                    })
            end
        end
        operations.beginNativeLease(state, { goalSquare }, sourceSquare, goalSquare,
            goalSquare, now, "engine_goal", false,
            operations.isMovingTargetIntent(requestIntent), nil, actor, requestIntent)
        return true, "engine_path"
    end

    return traverseEdge(operations, utility, trace, actor, state, sourceSquare,
        goalSquare, requestIntent, now, service, token, nextSquare, afterSquare,
        emergencyBushStep)
end

return Request
