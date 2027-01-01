-- SPDX-License-Identifier: MIT
-- Real quota accounting + incremental navigation at the highest load tier.
local SC, checks = LivingFellows, 0
local U, N, Perf = SC.GameplayUtil, SC.Navigation, SC.Performance
local function check(value, message)
    checks = checks + 1
    assert(value, "navigation liveness check " .. checks .. ": " .. message)
end
local current, edgeCost = 100000, 4
function getTimestampMs() return current end
Perf._setClock(function() return current end)
SC.Config._setForTests("performanceLoadEvaluationFrames", 15)
SC.Config._setForTests("performanceLoadChangeCooldownFrames", 15)
SC.Config._setForTests("performanceNavigationNodesPerFrame", 64)
SC.Config._setForTests("performanceUrgentUnitFloor", 96)
SC.Config._setForTests("navigationSliceBudgetMs", 3)
Perf.reset()
for _ = 1, 45 do Perf.beginFrame(3, current) Perf.endFrame(10) end
check(Perf.loadLevel() == 3, "the fairness regression exercises actual load tier3")
local grid = {}
local function square(x, y)
    if x < 0 or x > 15 or y < 0 or y > 15 then return nil end
    local key = x .. ":" .. y
    if grid[key] then return grid[key] end
    local value = { x = x, y = y, z = 0 }
    function value:getX() return self.x end
    function value:getY() return self.y end
    function value:getZ() return self.z end
    function value:getObjects() return {} end
    function value:getSpecialObjects() return {} end
    function value:getMovingObjects() return {} end
    function value:isFree() return true end
    function value:isSolid() return false end
    function value:isSolidTrans() return false end
    function value:TreatAsSolidFloor() return true end
    grid[key] = value
    return value
end
local function actor(id, x, y)
    local value = { __class = "IsoPlayer", x = x + 0.5, y = y + 0.5, z = 0,
        square = square(x, y), data = { SC_Id = id } }
    function value:getSquare() return self.square end
    function value:getCurrentSquare() return self.square end
    function value:getModData() return self.data end
    function value:isDead() return false end
    return value
end
U.gridSquare = function(x, y, z) return (z or 0) == 0 and square(x, y) or nil end
U.stop = function() return true end
U.move = function(value, _, intent) value.lastIntent = intent return true end
SC.NativeActions.stopDirect = function() return true end
SC.Topology.classifyEdge = function()
    current = current + edgeCost
    return { traversable = true, cost = 1, affordance = "open" }
end
local critical, ordinary = actor("sc-nav-critical", 0, 0), actor("sc-nav-ordinary", 0, 2)
Perf.beginFrame(3, current)
local before = current
local criticalOkay, criticalReason = N.request(critical, square(12, 0), "walk",
    { action = "combat_approach", urgent = true })
local criticalState = N.peek(critical)
local criticalElapsed = current - before
check(criticalOkay and criticalReason == "path_searching"
        and criticalState.pathSearch.route.search.expanded == 1 and criticalElapsed <= 4,
    "a critical3ms slice uses one expansion with only one indivisible-edge overrun")
local ordinaryOkay, ordinaryReason = N.request(ordinary, square(12, 2), "walk",
    { action = "ordinary_route", stealthAvoidance = false })
local ordinaryState = N.peek(ordinary)
check(ordinaryOkay and ordinaryReason == "path_searching"
        and ordinaryState.pathSearch.route.search.expanded == 1,
    "the reserved ordinary decision can plan in the same frame after an urgent96-unit claim used one")
check(Perf.claimUnits("navigation", 220, false) == 20,
    "only the two consumed nodes remain charged against the load3 allowance of22")
Perf.endFrame(current - before)

-- Re-enter the same pending node after four seconds per dispatch. Processing
-- neighbors is real progress even though no new node has been expanded.
local frontier = ordinaryState.pathSearch.route
local startProgress = ordinaryState.pathSearch.progressAt
current = current + 4000
Perf.beginFrame(3, current)
N.request(ordinary, square(12, 2), "walk", { action = "ordinary_route", stealthAvoidance = false })
check(ordinaryState.pathSearch and ordinaryState.pathSearch.route == frontier
        and ordinaryState.pathSearch.route.search.expanded == 1
        and ordinaryState.pathSearch.progressAt > startProgress,
    "pending edge continuation renews the progress lease without a new expansion")
check(Perf.claimUnits("navigation", 220, false) == 21,
    "a substantive zero-new-node continuation is charged one unit rather than free CPU")
Perf.endFrame(4)
current = current + 4000
Perf.beginFrame(3, current)
N.request(ordinary, square(12, 2), "walk", { action = "ordinary_route", stealthAvoidance = false })
check(ordinaryState.pathSearch and ordinaryState.pathSearch.route == frontier
        and current - ordinaryState.pathSearch.startedAt > 6500,
    "a genuinely advancing frontier survives beyond the idle lease instead of restarting")
Perf.endFrame(4)

-- Finish A* in the first dispatch, then make each evaluation edge expensive.
-- The completed search reports usedNodes0 on continuation while its scoring
-- cursor still advances and must renew exactly the same lease.
local evaluator = actor("sc-nav-evaluation", 0, 5)
SC.Topology.classifyEdge = function()
    local state = N.peek(evaluator)
    local route = state and state.pathSearch and state.pathSearch.route
    if route and route.search and route.search.complete then current = current + 4 end
    return { traversable = true, cost = 1, affordance = "open" }
end
Perf.beginFrame(3, current)
N.request(evaluator, square(10, 5), "walk",
    { action = "evaluation_route", stealthAvoidance = false })
local evaluationState = N.peek(evaluator)
local evaluationRoute = evaluationState.pathSearch and evaluationState.pathSearch.route
check(evaluationRoute and evaluationRoute.search.complete and evaluationRoute.pendingEvaluation,
    "the fixture reaches real completed-path evaluation under the slice deadline")
Perf.endFrame(4)
for _ = 1, 2 do
    local previousIndex = evaluationRoute.pendingEvaluation.index
    local previousProgress = evaluationState.pathSearch.progressAt
    current = current + 4000
    Perf.beginFrame(3, current)
    N.request(evaluator, square(10, 5), "walk",
        { action = "evaluation_route", stealthAvoidance = false })
    check(evaluationState.pathSearch and evaluationState.pathSearch.route == evaluationRoute
            and evaluationRoute.pendingEvaluation.index > previousIndex
            and evaluationState.pathSearch.progressAt > previousProgress,
        "completed-path evaluation progress renews the same frontier lease")
    check(Perf.claimUnits("navigation", 220, false) == 21,
        "completed-path scoring with zero expansions still consumes one quota unit")
    Perf.endFrame(4)
end
check(N._noteSearchSliceProgress({ route = {}, lastExpanded = 0 }, 0, 0, current) == false,
    "an untouched deadline yield is not fabricated search progress")

-- Claims cannot be settled twice, forged, or carried into a later frame.
Perf.beginFrame(3, current)
local granted, receipt = Perf.claimUnits("navigation", 10, false, true)
check(granted == 10 and Perf.claimUnits("navigation", 5, false) == 5,
    "a tracked claim coexists with another caller's reservation")
check(Perf.settleUnits(receipt, 2) == true and Perf.settleUnits(receipt, 0) == false
        and Perf.settleUnits({}, 0) == false,
    "only an issued receipt can refund its unused allowance exactly once")
check(Perf.claimUnits("navigation", 220, false) == 15,
    "settling one reservation cannot refund the other caller's five units")
Perf.endFrame(3)
Perf.beginFrame(3, current)
local _, expired = Perf.claimUnits("navigation", 10, false, true)
Perf.endFrame(3)
Perf.beginFrame(3, current)
Perf.claimUnits("navigation", 5, false)
check(Perf.settleUnits(expired, 0) == false
        and Perf.claimUnits("navigation", 220, false) == 17,
    "an old frame's receipt cannot alter a new frame's charged work")
Perf.endFrame(3)

-- Collision steering can cross a source-tile boundary while the planner is
-- stationary. Those nudges must not replace a useful same-owner frontier.
SC.Config._setForTests("navigationProvisionalStepping", false)
SC.Topology.classifyEdge = function()
    current = current + 4
    return { traversable = true, cost = 1, affordance = "open" }
end
local nudged = actor("sc-nav-crowd-drift", 3, 8)
local driftGoal = square(14, 8)
local function requestDrift(value, goal, intent)
    current = current + 100
    Perf.beginFrame(3, current)
    local accepted, reason = N.request(value, goal, "walk", intent or { action = "drift_route" })
    Perf.endFrame(4)
    return accepted, reason
end
requestDrift(nudged, driftGoal)
local driftState = N.peek(nudged)
local originalPending = driftState.pathSearch
check(originalPending ~= nil, "the crowd fixture begins with an actual sliced search")
for _, point in ipairs({ {4,8}, {3,9}, {2,8}, {3,7}, {4,9}, {3,8},
        {4,8}, {3,9}, {2,8}, {3,7}, {4,9}, {3,8} }) do
    nudged.x, nudged.y, nudged.square = point[1] + 0.5, point[2] + 0.5,
        square(point[1], point[2])
    requestDrift(nudged, driftGoal)
    check(driftState.pathSearch == originalPending,
        "one-tile crowd nudges preserve the exact original frontier")
end
check(driftState.pathSearch.route.search.expanded > 1 and driftState.routeReplanCount == 1,
    "retained drift accumulates work instead of repeatedly paying for its first node")
nudged.x, nudged.y, nudged.square = 5.5, 8.5, square(5,8)
requestDrift(nudged, driftGoal)
check(driftState.pathSearch ~= originalPending
        and driftState.pathSearch.route.startSquare == nudged.square,
    "two-tile displacement restarts from the actor rather than cumulatively walking the anchor away")
local newPending = driftState.pathSearch
check(N._searchSourceIdentity(driftState, {x=5,y=8,z=1}) ~= newPending.anchorKey,
    "floor changes cannot retain a nearby old-floor source")
driftState.provisionalAdvances = 1
check(N._searchSourceIdentity(driftState, square(8,8)) == newPending.anchorKey,
    "one intentional provisional pulse retains a source inside its configured reach")
check(N._searchSourceIdentity(driftState, square(9,8)) ~= newPending.anchorKey
        and N._searchSourceIdentity(driftState, {x=5,y=8,z=1}) ~= newPending.anchorKey,
    "a prior provisional pulse does not exempt large displacement or a floor change")
driftState.provisionalAdvances = 0
requestDrift(nudged, driftGoal, { action = "new_route_owner" })
check(driftState.pathSearch ~= newPending,
    "a new owner still replaces a retained frontier for the same coordinates")
newPending = driftState.pathSearch
requestDrift(nudged, driftGoal, { action = "new_route_owner", draggingBody = true })
check(driftState.pathSearch ~= newPending
        and driftState.pathSearch.route.pathOptions.draggingBody == true,
    "hauling policy changes still replace the ordinary frontier")
N.cancel(nudged, "crowd_fixture_complete")

local joining = actor("sc-nav-crowd-join", 3, 10)
requestDrift(joining, square(14,10))
local joinState = N.peek(joining)
local joinPending = joinState.pathSearch
joining.x, joining.y, joining.square = 3.5, 11.5, square(3,11)
SC.Topology.classifyEdge = function(_, from, to)
    return { traversable = true, cost = 1,
        affordance = from.x ~= to.x and from.y ~= to.y and "diagonal_open" or "open" }
end
local joinAccepted, joinReason = requestDrift(joining, square(14,10))
local dispatched = joinState.path and joinState.path[joinState.pathIndex]
check(joinAccepted and joinState.pathSearch == nil and joinPending.route.complete
        and (joinState.routeReuseCount or 0) > 0 and dispatched
        and math.abs(dispatched.x - joining.square.x) <= 1
        and math.abs(dispatched.y - joining.square.y) <= 1,
    "the completed original frontier joins a freshly validated adjacent suffix before moving: "
        .. tostring(joinReason) .. " complete=" .. tostring(joinPending.route.complete)
        .. " pending=" .. tostring(joinState.pathSearch ~= nil)
        .. " reused=" .. tostring(joinState.routeReuseCount)
        .. " next=" .. tostring(dispatched))
N.cancel(joining, "join_fixture_complete")

SC.Topology.classifyEdge = function()
    current = current + 4
    return { traversable = true, cost = 1, affordance = "open" }
end
local walled = actor("sc-nav-crowd-wall", 8, 11)
requestDrift(walled, square(14,11))
local wallState = N.peek(walled)
local wallPending = wallState.pathSearch
walled.x, walled.y, walled.square = 8.5, 12.5, square(8,12)
SC.Topology.classifyEdge = function(_, from)
    return { traversable = from ~= walled.square, cost = 1, affordance = "open" }
end
local wallAccepted, wallReason = requestDrift(walled, square(14,11))
check(wallAccepted and wallReason == "path_deviation_replan"
        and wallPending.route.complete and wallState.path == nil
        and wallState.pathSearch == nil and wallState.nextRepathAt == 0
        and walled.lastIntent == nil and wallState.nativeLease == nil,
    "a geometrically nearby source behind a wall cannot execute or native-fallback through an unsafe join")
SC.Topology.classifyEdge = function()
    current = current + 4
    return { traversable = false, cost = 1, affordance = "open" }
end
requestDrift(walled, square(14,11))
check(wallState.pathSearch and wallState.pathSearch.route.startSquare == walled.square,
    "the rejected join starts its next bounded search at the actual current square")
N.cancel(walled, "wall_fixture_complete")

-- Exact suffix matches still validate their next edge against current camp
-- admission. A camp redraw cannot be bypassed by joining an old search.
local priorBase = SC.BaseLife
SC.BaseLife = { admitsWork = function() return false end }
local policyState = { path = { square(1,1), square(2,1), square(3,1) }, pathIndex = 2 }
local policyIntent = { action = "drift_route", workCampOnly = true }
check(N._joinCompletedSearchPath(ordinary, policyState, square(2,1),
        { startSquare = square(1,1) }, policyIntent, current) == false
        and policyState.path == nil and policyIntent.pathSearchReason == "path_deviation",
    "a completed drift join rechecks work-square admission even when the actor exactly matches a suffix node")
SC.BaseLife = priorBase

SC.Topology.classifyEdge = function(_, from, to)
    return { traversable = true, cost = 1,
        affordance = from.x ~= to.x and from.y ~= to.y and "diagonal_open" or "open" }
end
local haulState = { path = { square(3,8), square(4,8), square(5,8), square(6,8) }, pathIndex = 2 }
check(N._joinCompletedSearchPath(ordinary, haulState, square(4,9),
        { startSquare = square(3,8) }, { action = "drag_body", draggingBody = true }, current)
        and haulState.path[haulState.pathIndex] == square(4,8),
    "a completed hauling frontier joins only a cardinal-adjacent suffix")
SC.BaseLife = { admitsWork = function(value) return value ~= square(3,2) end }
check(N._suffixWorkAdmitted(square(2,2), square(3,1), {workCampOnly=true}) == false,
    "a diagonal join cannot cross an intermediate corner square outside camp")
SC.BaseLife = priorBase

-- Marked-car pickup uses the same bounded camp admission as storage return.
-- Keep real incremental frontiers alive long enough to finish an indoor door
-- detour, while retaining the ordinary idle lease and all native-path policy.
do
    local savedBase, savedTopology = SC.BaseLife, SC.Topology.classifyEdge
    local created = {}
    SC.BaseLife = {admitsWork=function() return true end}
    SC.Topology.classifyEdge = function()
        current = current + 4
        return {traversable=true,cost=1,affordance="open"}
    end
    local function requestAt(value, goal, intent, at)
        current = at or current + 100
        Perf.beginFrame(3, current)
        local accepted, reason = N.request(value, goal, "walk", intent)
        Perf.endFrame(4)
        return accepted, reason
    end
    local function trunkIntent(camp,reach)
        return {action="move_to_car_trunk",workCampOnly=camp,workReach=reach,
            requireSameSquare=true,arrivalDistance=.35,stealthAvoidance=false}
    end
    local function fixture(id,intent,goalX)
        local value,goal=actor(id,0,4),square(goalX or 12,4)
        created[#created+1]=value
        local accepted,reason=requestAt(value,goal,intent)
        local state=N.peek(value)
        check(accepted and reason=="path_searching" and state.pathSearch,
            "the trunk deadline fixture begins with the actual bounded incremental planner for "
                ..id.." ("..tostring(accepted)..", "..tostring(reason)..")")
        return value,goal,state,state.pathSearch
    end
    local intent=trunkIntent(true,true)
    local worker,goal,state,pending=fixture("sc-camp-trunk-productive",intent,4)
    for _,age in ipairs({6000,12000,18000,24000,30000,36000}) do
        local accepted,reason=requestAt(worker,goal,intent,pending.startedAt+age)
        check(accepted and reason=="path_searching" and state.pathSearch==pending
            and pending.workCampOnly==true and pending.workReach==true
            and state.nativeLease==nil and pending.route.lastSliceBudgetMs==3,
            "productive camp-trunk edge work retains the same 3ms frontier at age "..age)
    end
    local finished=false
    for _=1,200 do
        requestAt(worker,goal,intent,current+100)
        if state.pathSearch==nil then finished=true break end
    end
    check(finished and pending.route.complete and state.path and state.routeReplanCount==1
        and current-pending.startedAt>30000 and current-pending.startedAt<75000
        and state.nativeLease==nil and state.arrivedAt==nil
        and worker.lastIntent and worker.lastIntent.enginePath~=true,
        "productive camp trunk search completes its real route after30s and before75s without native bypass or restart")

    local idle,idleGoal,idleState,idlePending=fixture("sc-camp-trunk-idle",intent)
    check(not N._pathSearchOverdue(idlePending,idlePending.startedAt+6500)
        and N._pathSearchOverdue(idlePending,idlePending.startedAt+6501),
        "camp trunk extension leaves the exact6.5s idle lease unchanged")
    local accepted,reason=requestAt(idle,idleGoal,intent,idlePending.startedAt+6501)
    check(not accepted and reason=="path_blocked:budget_exhausted"
        and idleState.pathSearch==nil and idleState.nativeLease==nil and idle.lastIntent==nil,
        "a genuinely idle camp trunk search still expires without bypassing camp policy")

    local bounded,boundedGoal,boundedState,boundedPending=fixture("sc-camp-trunk-hard",intent)
    for age=6000,72000,6000 do
        accepted,reason=requestAt(bounded,boundedGoal,intent,boundedPending.startedAt+age)
        check(accepted and reason=="path_searching" and boundedState.pathSearch==boundedPending,
            "real work renews the idle lease without removing the75s hard ceiling")
    end
    check(not N._pathSearchOverdue(boundedPending,boundedPending.startedAt+75000)
        and N._pathSearchOverdue(boundedPending,boundedPending.startedAt+75001),
        "the extended camp trunk hard limit is exactly75s while recent edge work remains productive")
    check(not N._pathSearchOverdue({action="expedition_wood_storage",workCampOnly=true,workReach=true,
        startedAt=0,progressAt=44000},45000)
        and N._pathSearchOverdue({action="expedition_wood_storage",workCampOnly=true,workReach=true,
            startedAt=0,progressAt=75000},75001)
        and N._pathSearchOverdue({action="expedition_wood_storage",workCampOnly=true,workReach=false,
            startedAt=0,progressAt=30000},30001),
        "wood delivery shares the finite storage allowance only with both camp-work proofs")
    accepted,reason=requestAt(bounded,boundedGoal,intent,boundedPending.startedAt+75001)
    check(not accepted and reason=="path_blocked:budget_exhausted"
        and boundedState.pathSearch==nil and boundedState.pathFailure.failureClass=="budget_exhausted"
        and boundedState.nativeLease==nil and bounded.lastIntent==nil,
        "productive camp trunk work still stops at75s and never uses an opaque native route")

    for index,flags in ipairs({{false,false},{true,false},{false,true}}) do
        local ordinaryIntent=trunkIntent(flags[1],flags[2])
        local ordinary,ordinaryGoal,ordinaryState,ordinaryPending=
            fixture("sc-trunk-ordinary-"..index,ordinaryIntent)
        for age=6000,30000,6000 do
            accepted,reason=requestAt(ordinary,ordinaryGoal,ordinaryIntent,ordinaryPending.startedAt+age)
            check(accepted and reason=="path_searching" and ordinaryState.pathSearch==ordinaryPending,
                "a trunk action without both camp-work proofs retains its original productive allowance")
        end
        accepted,reason=requestAt(ordinary,ordinaryGoal,ordinaryIntent,ordinaryPending.startedAt+30001)
        check(ordinaryState.pathSearch==nil and ordinaryState.pathFailure.failureClass=="budget_exhausted"
            and (flags[1] and not accepted and ordinaryState.nativeLease==nil
                or not flags[1] and accepted and ordinaryState.nativeLease~=nil),
            "ordinary or partially flagged trunk work keeps its30s hard limit and existing native policy")
    end
    check(N._pathSearchOverdue({action="field_travel",workCampOnly=true,workReach=true,
        startedAt=0,progressAt=30000},30001)
        and N._pathSearchOverdue({action="follow_formation",workCampOnly=true,workReach=true,
            followRouting=true,startedAt=0,progressAt=5000},5001),
        "work flags do not extend a different field action or the existing bounded Follow search")

    -- These physical Home cargo routes can exceed the ordinary camp-work
    -- deadline while their admitted frontier keeps doing real sliced work.
    for _,action in ipairs({"move_to_base_storage","move_to_car_trunk"}) do
        local homeIntent=trunkIntent(true,true)
        homeIntent.action,homeIntent.homeCargoRoute=action,true
        homeIntent.stationaryFastRoute=false
        local cargo,cargoGoal,cargoState,cargoPending=fixture("sc-home-cargo-"..action,homeIntent,15)
        check(cargoPending.homeCargoRoute==true and cargoPending.route.pathOptions.nodeBudget==1800,
            "the real bounded Home cargo request builds a frontier with the explicit1800-node cap")
        for age=6000,144000,6000 do
            accepted,reason=requestAt(cargo,cargoGoal,homeIntent,cargoPending.startedAt+age)
            check(accepted and reason=="path_searching" and cargoState.pathSearch==cargoPending
                and cargoPending.workCampOnly and cargoPending.workReach and cargoState.nativeLease==nil,
                "productive Home cargo keeps the same camp-only frontier for "..action.." at age "..age)
        end
        check(not N._pathSearchOverdue(cargoPending,cargoPending.startedAt+150000)
            and N._pathSearchOverdue(cargoPending,cargoPending.startedAt+150001),
            "the Home cargo allowance expires just after150s even with recent edge progress")
        accepted,reason=requestAt(cargo,cargoGoal,homeIntent,cargoPending.startedAt+150001)
        check(not accepted and reason=="path_blocked:budget_exhausted"
            and cargoState.pathSearch==nil and cargoState.nativeLease==nil and cargo.lastIntent==nil,
            "an expired Home cargo frontier ends at the hard limit without asking for a native bypass")
    end

    local cargoIntent=trunkIntent(true,true)
    cargoIntent.homeCargoRoute=true
    local cargoIdle,cargoIdleGoal,cargoIdleState,cargoIdlePending=fixture("sc-home-cargo-idle",cargoIntent)
    check(not N._pathSearchOverdue(cargoIdlePending,cargoIdlePending.startedAt+6500)
        and N._pathSearchOverdue(cargoIdlePending,cargoIdlePending.startedAt+6501),
        "Home cargo preserves the original6.5s idle lease")
    accepted,reason=requestAt(cargoIdle,cargoIdleGoal,cargoIntent,cargoIdlePending.startedAt+6501)
    check(not accepted and reason=="path_blocked:budget_exhausted" and cargoIdleState.pathSearch==nil,
        "Home cargo stops an idle frontier rather than extending its lease")

    local changed,changedGoal,changedState,ordinaryPending=fixture("sc-home-cargo-identity",intent)
    accepted,reason=requestAt(changed,changedGoal,cargoIntent)
    local homePending=changedState.pathSearch
    check(accepted and reason=="path_searching" and homePending~=ordinaryPending
        and homePending.homeCargoRoute==true and homePending.route.pathOptions.nodeBudget==1800,
        "a Home cargo request builds a distinct frontier at the same source and goal")
    accepted,reason=requestAt(changed,changedGoal,intent)
    check(accepted and reason=="path_searching" and changedState.pathSearch~=homePending
        and changedState.pathSearch.homeCargoRoute~=true
        and changedState.pathSearch.route.pathOptions.nodeBudget~=1800,
        "an ordinary request at the same coordinates drops the Home deadline and node cap")

    for index,invalid in ipairs({trunkIntent(true,false),trunkIntent(false,true),
            {action="field_travel",workCampOnly=true,workReach=true}}) do
        invalid.homeCargoRoute=true
        local _,_,_,rejected=fixture("sc-home-cargo-invalid-"..index,invalid)
        check(rejected.homeCargoRoute~=true and rejected.route.pathOptions.nodeBudget~=1800,
            "the Home cargo allowance requires both work proofs and a supported action")
    end

    local revoked,revokedGoal,revokedState,revokedPending=fixture("sc-trunk-policy-revoked",intent)
    for age=6000,36000,6000 do
        requestAt(revoked,revokedGoal,intent,revokedPending.startedAt+age)
    end
    accepted,reason=requestAt(revoked,revokedGoal,trunkIntent(false,false),current+100)
    check(accepted and reason=="engine_path" and revokedState.pathSearch==nil
        and revokedPending.workCampOnly==false and revokedPending.workReach==false,
        "dropping camp-work intent revokes the longer allowance on a retained frontier")

    local claimed,claimedGoal,claimedState,claimedPending=
        fixture("sc-trunk-policy-claimed",trunkIntent(false,false))
    for age=6000,30000,6000 do
        requestAt(claimed,claimedGoal,trunkIntent(false,false),claimedPending.startedAt+age)
    end
    accepted,reason=requestAt(claimed,claimedGoal,intent,claimedPending.startedAt+30001)
    check(not accepted and reason=="path_blocked:budget_exhausted" and claimedState.pathSearch==nil
        and claimedPending.workCampOnly==false and claimedPending.workReach==false
        and claimedState.nativeLease==nil,
        "later flags cannot grant75s to an old frontier created without bounded camp admission")
    for _,value in ipairs(created) do N.cancel(value,"camp_trunk_search_fixture_complete") end
    SC.BaseLife,SC.Topology.classifyEdge=savedBase,savedTopology
end

-- Exercise the real request -> sliced search -> exhausted-budget -> native
-- lease chain. The native movement adapter remains the fixture's receipt;
-- neither the pending frontier nor Navigation.request is replaced by a mock.
do
    local priorHome, priorTopology, savedBase = SC.HomeTrip, SC.Topology.classifyEdge, SC.BaseLife
    local homeActive, changedCamp
    local created = {}
    local function homeFixture(id, y)
        local value = actor(id, 0, y or 13)
        local core = square(12, y or 13)
        created[#created + 1] = value
        homeActive = { leader = { actor = value }, routeWaypoint = {x=core.x,y=core.y,z=0},
            scout = {kind="home",phase="inbound",home={camp={core={x=core.x,y=core.y,z=0}}}} }
        changedCamp = false
        return value, core
    end
    SC.HomeTrip = {
        current = function() return homeActive end,
        finalApproachFor = function(value) return homeActive and homeActive.leader.actor == value end,
        campUnchanged = function(camp) return not changedCamp and homeActive and camp == homeActive.scout.home.camp end,
    }
    SC.Topology.classifyEdge = function()
        current = current + 4
        return {traversable=true,cost=1,affordance="open"}
    end
    local function requestAt(value, goal, intent, at)
        current = at or current + 100
        Perf.beginFrame(3, current)
        local accepted, reason = N.request(value, goal, "walk", intent)
        Perf.endFrame(4)
        return accepted, reason
    end
    local function homeIntent()
        return {action="ordered_move",expeditionHomeApproach=true,arrivalDistance=.35,
            requireSameSquare=true,stealthAvoidance=false}
    end
    local homeActor, core = homeFixture("sc-home-early-native")
    local intent = homeIntent()
    local accepted, reason = requestAt(homeActor, core, intent)
    local state = N.peek(homeActor)
    local pending = state.pathSearch
    check(accepted and reason == "path_searching" and pending and pending.homeFinalApproach == true
            and state.nativeLease == nil and state.arrivedAt == nil,
        "only the verified Home core approach begins with the shorter actual sliced search")
    check(not N._pathSearchOverdue(pending, pending.startedAt + 6000)
            and N._pathSearchOverdue(pending, pending.startedAt + 6001),
        "the Home allowance clamps both idle lease and hard ceiling to six seconds")
    accepted, reason = requestAt(homeActor, core, intent, pending.startedAt + 6001)
    check(accepted and reason == "engine_path" and state.pathSearch == nil
            and state.pathFailure.failureClass == "budget_exhausted" and state.pathFailure.nativeFallbackAllowed == true
            and homeActor.lastIntent.enginePath == true and state.nativeLease
            and state.nativeLease.ultimateGoal == core and state.nativeLease.arrivalDistance == .35
            and state.nativeLease.requireSameSquare == true and state.routeReplanCount == 1
            and state.arrivedAt == nil and homeActor.x == .5 and homeActor.y == 13.5,
        "the elapsed Home search becomes the existing native-owned exact arrival path without restarting or claiming arrival")

    local ordinaryActor, ordinaryGoal = homeFixture("sc-ordinary-full-search", 12)
    local ordinaryIntent = {action="ordered_move",stealthAvoidance=false}
    requestAt(ordinaryActor, ordinaryGoal, ordinaryIntent)
    local ordinaryPending = N.peek(ordinaryActor).pathSearch
    for _, age in ipairs({6001,12002,18003,24004,29999}) do
        accepted, reason = requestAt(ordinaryActor, ordinaryGoal, ordinaryIntent, ordinaryPending.startedAt + age)
        check(accepted and reason == "path_searching" and N.peek(ordinaryActor).pathSearch == ordinaryPending
                and ordinaryPending.homeFinalApproach == false and ordinaryActor.lastIntent == nil,
            "an ordinary productive search retains the original thirty-second allowance at age " .. age)
    end
    accepted, reason = requestAt(ordinaryActor, ordinaryGoal, ordinaryIntent, ordinaryPending.startedAt + 30001)
    check(accepted and reason == "engine_path" and N.peek(ordinaryActor).nativeLease ~= nil,
        "the ordinary thirty-second search still hands its exhausted budget to normal native pathing")

    local selected, selectedCore = homeFixture("sc-home-selected", 11)
    local wrongActor = actor("sc-home-spoofed", 0, 11)
    created[#created + 1] = wrongActor
    requestAt(wrongActor, selectedCore, homeIntent())
    local wrongPending = N.peek(wrongActor).pathSearch
    check(wrongPending and wrongPending.homeFinalApproach == false,
        "a claimed Home hint for a different actor cannot shorten that actor's search")
    accepted, reason = requestAt(wrongActor, selectedCore, homeIntent(), wrongPending.startedAt + 6001)
    check(accepted and reason == "path_searching" and N.peek(wrongActor).pathSearch == wrongPending,
        "a spoofed actor receives no early native fallback")
    requestAt(selected, square(11,11), homeIntent())
    local wrongGoalPending = N.peek(selected).pathSearch
    check(wrongGoalPending and wrongGoalPending.homeFinalApproach == false,
        "a Home leader's hint for a different goal cannot shorten the search")
    check(not N._homeApproachSearchForRequest(selected, selected.square, selectedCore, square(11,11), homeIntent(), selectedCore),
        "an adjusted effective goal must still be the exact captured Home core")
    check(not N._homeApproachSearchForRequest(selected, selected.square, selectedCore, selectedCore, homeIntent(), square(11,11)),
        "a retained planning goal must also be the exact captured Home core")
    check(N._homeApproachSearchForRequest(selected, selected.square, selectedCore, selectedCore, homeIntent(), selectedCore),
        "all three exact core goals admit the selected nearby Home leader")

    local reused, reusedCore = homeFixture("sc-home-revoked", 10)
    requestAt(reused, reusedCore, homeIntent())
    local reusedPending = N.peek(reused).pathSearch
    check(reusedPending.homeFinalApproach == true, "the stale-hint fixture begins with verified admission")
    requestAt(reused, reusedCore, ordinaryIntent)
    check(N.peek(reused).pathSearch == reusedPending and reusedPending.homeFinalApproach == false,
        "reusing the frontier for an ordinary order removes the previous Home-only deadline")
    changedCamp = true
    check(not N._homeApproachSearchForRequest(reused, reused.square, reusedCore, reusedCore, homeIntent(), reusedCore),
        "a changed captured camp rejects the early fallback allowance")
    changedCamp = false
    reused.z = .2
    check(not N._homeApproachSearchForRequest(reused, reused.square, reusedCore, reusedCore, homeIntent(), reusedCore),
        "an actor lifted off the ground cannot receive the final ground-floor allowance")
    reused.z = 0

    local boundary, boundaryCore = homeFixture("sc-home-approach-range", 6)
    boundary.x, boundary.y = boundaryCore.x - 18, boundaryCore.y
    boundary.square = {x=boundary.x,y=boundary.y,z=0}
    check(N._homeApproachSearchForRequest(boundary, boundary.square, boundaryCore, boundaryCore, homeIntent(), boundaryCore),
        "the exact eighteen-metre final-approach boundary admits the bounded Home search")
    boundary.x = boundary.x - .001
    boundary.square = {x=math.floor(boundary.x),y=boundary.y,z=0}
    check(not N._homeApproachSearchForRequest(boundary, boundary.square, boundaryCore, boundaryCore, homeIntent(), boundaryCore),
        "a Home core waypoint beyond eighteen metres keeps the ordinary search allowance")

    local worker, workCore = homeFixture("sc-home-work-policy", 9)
    SC.BaseLife = {admitsWork=function() return true end}
    local workIntent = homeIntent() workIntent.workCampOnly = true
    requestAt(worker, workCore, workIntent)
    local workState, workPending = N.peek(worker), N.peek(worker).pathSearch
    check(workPending and workPending.homeFinalApproach == false,
        "work-area requests never inherit a Home-only early native allowance")
    accepted, reason = requestAt(worker, workCore, workIntent, workPending.startedAt + 30001)
    check(not accepted and reason == "path_blocked:budget_exhausted" and workState.nativeLease == nil
            and worker.lastIntent == nil,
        "even an exhausted search cannot bypass the existing workCampOnly native-path barrier")

    local lockedActor, lockedCore = homeFixture("sc-home-locked-room", 8)
    requestAt(lockedActor, lockedCore, homeIntent())
    local lockedPending = N.peek(lockedActor).pathSearch
    function lockedCore:getRoomIDString() return "home-locked-test" end
    local locked = N._lockedRoomsForTests()
    locked["home-locked-test"] = {expires=current+100000,door={isOpen=function() return false end,
        isLocked=function() return true end,isPermaLocked=function() return true end}}
    accepted, reason = requestAt(lockedActor, lockedCore, homeIntent(), lockedPending.startedAt + 6001)
    check(not accepted and reason == "path_blocked:door_locked" and N.peek(lockedActor).nativeLease == nil
            and lockedActor.lastIntent == nil,
        "a known locked room still refuses native pathing at the Home search deadline")
    locked["home-locked-test"], lockedCore.getRoomIDString = nil, nil

    local staticActor, staticCore = homeFixture("sc-home-static-block", 7)
    SC.Topology.classifyEdge = function()
        current = current + 4
        return {traversable=false,affordance="wall",reason="blocked_edge"}
    end
    for _ = 1, 12 do
        accepted, reason = requestAt(staticActor, staticCore, homeIntent())
        if not accepted then break end
    end
    local staticState = N.peek(staticActor)
    check(not accepted and staticState.pathFailure and staticState.pathFailure.failureClass == "blocked_static"
            and staticState.pathFailure.nativeFallbackAllowed == false and staticState.nativeLease == nil
            and staticActor.lastIntent == nil,
        "a proven static failure is not relabelled as Home budget exhaustion or opaque native pathing")
    for _, value in ipairs(created) do N.cancel(value, "home_search_fixture_complete") end
    SC.HomeTrip, SC.Topology.classifyEdge, SC.BaseLife = priorHome, priorTopology, savedBase
end

-- A player's Move here and an add-on's moveTo use this same ordered request.
-- Under load, a nearby open route needs just the checked edges it will use.
do
    local priorTopology = SC.Topology.classifyEdge
    local function ordered(id, y, distance, mode, intent, blocked, edgeMs)
        local walker = actor(id, 0, y)
        SC.Topology.classifyEdge = function(_, _, to)
            current = current + (edgeMs or 0.25)
            if to.x == 4 and blocked then
                return { traversable = false, affordance = blocked, reason = blocked }
            end
            return { traversable = true, cost = 1, affordance = "open" }
        end
        current = current + 100
        Perf.beginFrame(3, current)
        local accepted, reason = N.request(walker, square(distance, y), mode, intent)
        Perf.endFrame(3)
        return walker, accepted, reason
    end
    local intent = { action = "ordered_move", ladderOrder = true }
    local walker, accepted, reason = ordered("sc-short-order", 3, 10, "walk", intent)
    local state = N.peek(walker)
    check(accepted and reason == "moving" and state.pathReason == "fast_ordered_route"
            and state.pathSearch == nil and walker.lastIntent and walker.lastIntent.enginePath ~= true,
        "a 10 m ordered move dispatches a checked step on its first request")
    local oldTarget = walker.lastIntent.targetSquare
    local movingBlocker = U.movingBlocker
    local playerInWay = actor("sc-short-order-blocker", 1, 3)
    U.movingBlocker = function(target, ...)
        if target == playerInWay.square then return playerInWay, "player_crowd" end
        return movingBlocker(target, ...)
    end
    walker.lastIntent = nil
    current = current + 100
    Perf.beginFrame(3, current)
    accepted, reason = N.request(walker, square(10, 3), "walk", intent)
    Perf.endFrame(3)
    check(accepted and reason == "holding_personal_space" and walker.lastIntent == nil,
        "someone stepping onto a proved route still stops the next movement")
    U.movingBlocker = movingBlocker
    N.cancel(walker, "new_command")
    check(N.peek(walker) == nil and oldTarget ~= nil,
        "cancelling the short move releases the route")

    for _, sample in ipairs({
        -- 13 steps fit in the 3 ms slice here, so only the 12 m rule holds this one back.
        { "long", 13, "walk", intent, nil, 0.2 },
        { "sneak", 10, "sneak", intent },
        { "danger", 10, "walk", { action = "ordered_move", ladderOrder = true, snapshot = { threatCount = 1 } } },
        { "close danger", 10, "walk", { action = "ordered_move", ladderOrder = true, snapshot = { immediateCount = 1 } } },
        { "remembered danger", 10, "walk", { action = "ordered_move", ladderOrder = true,
            snapshot = { lastKnownDanger = { x = 6, y = 4, z = 0 } } } },
        { "taken spot", 10, "walk", intent, nil, nil, true },
        { "expedition", 10, "walk", { action = "ordered_move", ladderExpedition = true } },
        { "wall", 10, "walk", intent, "wall" },
        { "locked door", 10, "walk", intent, "door_locked" },
        { "fence", 10, "walk", intent, "fence" },
        { "fire", 10, "walk", intent, "fire" },
        { "vehicle", 10, "walk", intent, "vehicle" },
    }) do
        local taken = sample[7] and actor("sc-short-order-taken", sample[2], 4)
        U.movingBlocker = taken and function(target, ...)
            if target == taken.square then return taken, "player_crowd" end
            return movingBlocker(target, ...)
        end or movingBlocker
        walker, accepted, reason = ordered("sc-short-order-" .. sample[1], 4,
            sample[2], sample[3], sample[4], sample[5], sample[6])
        U.movingBlocker = movingBlocker
        state = N.peek(walker)
        check(accepted and reason == "path_searching" and state.pathSearch ~= nil
                and state.nativeLease == nil and walker.lastIntent == nil,
            "the ordinary planner owns the " .. sample[1] .. " case")
        N.cancel(walker, "short_order_fixture_complete")
    end

    walker, accepted, reason = ordered("sc-short-order-deadline", 4, 10, "walk", intent, nil, 1)
    state = N.peek(walker)
    check(accepted and reason == "path_searching" and walker.lastIntent == nil
            and state.pathSearch.route.search.expanded == 0,
        "a short proof that spends the slice leaves planning for the next request")
    N.cancel(walker, "short_order_fixture_complete")

    -- In a crowded camp the planner gets through some ten squares a second. The order goes to the
    -- engine's pathfinder after five seconds, near or far, but not past danger.
    for _, sample in ipairs({
        { "near", 10, intent, true }, { "far", 15, intent, true },
        { "danger", 10, { action = "ordered_move", ladderOrder = true, snapshot = { threatCount = 1 } }, false },
        { "expedition", 10, { action = "ordered_move", ladderExpedition = true }, false },
    }) do
        walker = actor("sc-slow-order-" .. sample[1], 0, 6)
        SC.Topology.classifyEdge = function(_, _, to)
            current = current + 3
            if to.x == 4 then return { traversable = false, affordance = "wall", reason = "wall" } end
            return { traversable = true, cost = 1, affordance = "open" }
        end
        local began, tookOver = current, nil
        while current - began < 9000 and not tookOver do
            current = current + 250
            Perf.beginFrame(3, current)
            accepted, reason = N.request(walker, square(sample[2], 6), "walk", sample[3])
            Perf.endFrame(3)
            state = N.peek(walker) or {}
            if state.nativeLease or walker.lastIntent and walker.lastIntent.enginePath then tookOver = current - began end
        end
        check(sample[4] and tookOver and tookOver >= 4500 and tookOver <= 6500 or not sample[4] and not tookOver,
            "a slow search for the " .. sample[1] .. " order: engine took over after " .. tostring(tookOver) .. " ms, last "
                .. tostring(reason) .. ", " .. tostring(state.pathReason))
        N.cancel(walker, "short_order_fixture_complete")
    end

    -- Someone stands in the only way in to a job. The worker hears so and the job waits, where the
    -- search used to look over the whole camp for another way. A room with a second way in is still found.
    local priorAdmitted = N._workSquareAdmitted
    N._workSquareAdmitted = function() return true end
    local work = { action = "move_to_floor_item", workCampOnly = true, workReach = true, requireSameSquare = true }
    -- A closet of 3 by 3 squares with a doorway at 9,6, and a second one at 9,8 when it is open at the back.
    local function closetWall(x, y, second)
        local inside = x >= 10 and x <= 12 and y >= 5 and y <= 7
        local edge = x >= 9 and x <= 13 and y >= 4 and y <= 8
        return edge and not inside and not (x == 9 and y == 6) and not (second and x == 13 and y == 6)
    end
    for _, sample in ipairs({
        { name = "goal", person = { 9, 6 }, goals = { { 9, 6 } }, told = true },
        { name = "goal and what lies behind", person = { 9, 6 }, goals = { { 9, 6 }, { 11, 6 } }, told = true },
        { name = "doorway", person = { 9, 6 }, goals = { { 11, 6 } }, told = true },
        { name = "doorway of a closet with a window", person = { 9, 6 }, goals = { { 11, 6 } }, second = true,
            window = true, told = true },
        { name = "one of two doorways", person = { 9, 6 }, goals = { { 11, 6 } }, second = true, arrives = true },
        { name = "way over open ground", person = { 5, 6 }, goals = { { 8, 6 } }, arrives = true },
        { name = "doorway on an expedition", person = { 9, 6 }, goals = { { 11, 6 } },
            intent = { action = "ordered_move", ladderExpedition = true } },
        { name = "way to a walled-in goal", person = { 5, 6 }, goals = { { 11, 6 } }, walled = true },
    }) do
        walker = actor("sc-shut-out-" .. sample.name, 2, 6)
        local inWay = actor("sc-shut-out-person-" .. sample.name, sample.person[1], sample.person[2])
        SC.Topology.classifyEdge = function(_, from, to)
            current = current + 0.1
            local wall = closetWall(to.x, to.y, sample.second) or closetWall(from.x, from.y, sample.second)
                or sample.window and to.y ~= from.y and math.max(to.x, from.x) == 13 and math.min(to.x, from.x) == 12
                or sample.walled and (to.x == 9 and to.y == 6 or from.x == 9 and from.y == 6)
            if wall then return { traversable = false, affordance = "wall", reason = "wall" } end
            local window = sample.window and (to.x == 13 or from.x == 13) and to.y == 6 and from.y == 6
                and (to.x == 12 or from.x == 12)
            return { traversable = true, cost = window and 35 or 1, affordance = window and "window" or "open" }
        end
        local goals = {}
        for index, at in ipairs(sample.goals) do goals[index] = square(at[1], at[2]) end
        local taken = { [sample.person[1] .. ":" .. sample.person[2] .. ":0"] = { type = "player_crowd", object = inWay,
            evidenceClass = "dynamic_square", confidence = "high", expires = current + 60000 } }
        local began, told, found = current, nil, nil
        while current - began < 20000 and not told and not found do
            current = current + 200
            local held = N.peek(walker)
            if held and held.blockedSquares ~= taken then
                -- The worker has bumped into the person: a new search knows it.
                held.blockedSquares, held.blockedSquareCount, held.pathSearch, held.path = taken, 1, nil, nil
            end
            Perf.beginFrame(3, current)
            local intentNow = SC.GameplayUtil.copyShallow(sample.intent or work)
            if #goals > 1 then accepted, reason = N.requestAny(walker, goals, "walk", intentNow)
            else accepted, reason = N.request(walker, goals[1], "walk", intentNow) end
            Perf.endFrame(3)
            held = N.peek(walker)
            if accepted == false and reason == "path_blocked:blocked_dynamic" then told = current - began end
            if held and held.blockedSquares == taken and held.path and #held.path > 1 then found = current - began end
        end
        check(sample.told == (told ~= nil or nil) and (sample.arrives == nil or found ~= nil),
            "a person on the " .. sample.name .. ": told after " .. tostring(told) .. " ms, a way after " .. tostring(found)
                .. " ms, last " .. tostring(accepted) .. " " .. tostring(reason))
        N.cancel(walker, "short_order_fixture_complete")
    end
    N._workSquareAdmitted = priorAdmitted

    local player = actor("sc-order-viewer", 0, 8)
    local priorPlayer = getSpecificPlayer
    function getSpecificPlayer(index) if index == 0 then return player end end
    local nativeActors = {}
    assert(SC.Actor._setProviderForTests({
        testOnly = true, isActor = function(_, candidate) return nativeActors[candidate] == true end,
    }))
    SC.Topology.classifyEdge = function()
        current = current + 0.25
        return { traversable = true, cost = 1, affordance = "open" }
    end
    for _, fromAddon in ipairs({ false, true }) do
        local id = fromAddon and "sc-short-addon" or "sc-short-player"
        local orderedActor = actor(id, 0, 8)
        nativeActors[orderedActor] = true
        orderedActor.data.SC_Recruited = true
        orderedActor.data.SC_Order = "stay"
        local record, why = SC.Registry.register(orderedActor, { id = id, recruited = true })
        check(record, "register " .. id .. ": " .. tostring(why))
        local target = { x = 10, y = 8, z = 0 }
        current = current + 100
        Perf.beginFrame(3, current)
        if fromAddon then
            accepted, reason = SC.CompanionControl.moveTo("test", id, target)
        else
            accepted, reason = SC.Commands.issue(id, "move_to", target, player)
        end
        Perf.endFrame(3)
        state = N.peek(orderedActor)
        check(accepted and state and state.pathReason == "fast_ordered_route"
                and orderedActor.lastIntent and SC.Commands.peek(orderedActor).order == "move_to",
            id .. " dispatches a checked step through the real order entry: " .. tostring(reason))
        N.cancel(orderedActor, "short_order_fixture_complete")
        SC.Registry.unregister(orderedActor)
    end
    SC.CompanionControl.reset()
    assert(SC.Actor.reset())
    getSpecificPlayer = priorPlayer
    SC.Topology.classifyEdge = priorTopology
end

-- A scripted walk that asks for the engine gets it on the first request,
-- through the same native lease; without the flag the sliced search runs.
-- Live, a hitchhiker stood thirty seconds beside the car she had just left.
do
    local priorTopology = SC.Topology.classifyEdge
    SC.Topology.classifyEdge = function()
        current = current + 4
        return {traversable=true,cost=1,affordance="open"}
    end
    local function requestAt(value, goal, intent)
        current = current + 100
        Perf.beginFrame(3, current)
        local accepted, reason = N.request(value, goal, "walk", intent)
        Perf.endFrame(4)
        return accepted, reason
    end
    local walker, walkerGoal = actor("sc-engine-route", 0, 2), square(12, 2)
    local accepted, reason = requestAt(walker, walkerGoal,
        {action="faction_home",arrivalDistance=1.2,engineRoute=true})
    local state = N.peek(walker)
    check(accepted and reason == "engine_path" and state.pathSearch == nil
            and state.nativeLease and state.nativeLease.ultimateGoal == walkerGoal
            and walker.lastIntent and walker.lastIntent.enginePath == true,
        "an engineRoute walk starts on the engine at once, without a stationary search")
    local plain, plainGoal = actor("sc-engine-route-plain", 0, 3), square(12, 3)
    accepted, reason = requestAt(plain, plainGoal, {action="faction_home",arrivalDistance=1.2})
    check(accepted and reason == "path_searching" and N.peek(plain).pathSearch ~= nil
            and N.peek(plain).nativeLease == nil and plain.lastIntent == nil,
        "the same walk without the flag still begins with the sliced search")
    check(N._followUsesEngine({engineRoute=true}, walker.square, walkerGoal, false)
            and not N._followUsesEngine({engineRoute=true,workCampOnly=true}, walker.square, walkerGoal, false)
            and not N._followUsesEngine({engineRoute=true,stealthAvoidance=true}, walker.square, walkerGoal, false)
            and not N._followUsesEngine({engineRoute=true,draggingBody=true}, walker.square, walkerGoal, false)
            and not N._followUsesEngine({}, walker.square, walkerGoal, false),
        "engineRoute never overrides camp-work, stealth or body-dragging routes")
    N.cancel(walker, "engine_route_fixture_complete")
    N.cancel(plain, "engine_route_fixture_complete")
    SC.Topology.classifyEdge = priorTopology
end
do
    -- Three companions approach parked cars on foot, with the leader less
    -- than the long-distance engine threshold away. A tile-centre collision
    -- proof rejects the tight gap; native polygon pathing must own the whole
    -- detour, rather than receiving that same adjacent blocked tile again.
    local oldTopology, oldCost = SC.Topology.classifyEdge, edgeCost
    local parked = { {__class="BaseVehicle"}, {__class="BaseVehicle"}, {__class="BaseVehicle"} }
    local footprints, actors = {}, {}
    SC.Topology.classifyEdge = function(_, _, to)
        local vehicle = U.call(to, "getVehicleContainer")
        if vehicle then return {traversable=false,affordance="vehicle",reason="vehicle_footprint",object=vehicle} end
        return {traversable=true,cost=1,affordance="open"}
    end
    edgeCost = 0
    -- Coarse vehicle footprints close the tile-centre corridor. The engine
    -- owns the fractional polygon route; a grid failure cannot prove it shut.
    for row=0,15 do
        local tile,car=square(1,row),parked[math.min(3,math.floor(row/6)+1)]
        footprints[#footprints+1]=tile
        function tile:getVehicleContainer() return car end
    end
    current=current+1000
    for slot=1,3 do
        local row=slot*3
        local value,goal=actor("sc-parked-car-follower-"..slot,0,row),square(12,row)
        actors[#actors+1]=value
        local start=value.square
        function start:getRoom() return nil end
        function goal:getRoom() return nil end
        function value:isCompanionPathEdgeClear(from,to)
            return not (math.min(from.x,to.x)==0 and math.max(from.x,to.x)==1
                and math.abs(from.y-row)<=1 and math.abs(to.y-row)<=1)
        end
        local intent={action="follow_formation",followRecovery=true,stealthAvoidance=false}
        local accepted,reason
        for _=1,40 do
            current=current+100
            Perf.beginFrame(3,current)
            accepted,reason=N.request(value,goal,"walk",intent)
            Perf.endFrame(1)
            if not tostring(reason):find("^checking_") then break end
        end
        local state=N.peek(value)
        check(accepted and reason=="engine_path" and state.pathSearch==nil
            and state.nativeLease and state.nativeLease.ultimateGoal==goal
            and value.lastIntent and value.lastIntent.enginePath==true
            and value.lastIntent.targetSquare==goal and value.lastIntent.followExitVehicle==nil,
            "parked-car follower "..slot.." gives the full detour to native pathing without an exit ticket: "..tostring(reason))
        check(N._followUsesEngine(intent,start,goal,true)
            and not N._followUsesEngine({action="follow_formation",workCampOnly=true},start,goal,true)
            and not N._followUsesEngine({action="follow_formation",stealthAvoidance=true},start,goal,true)
            and not N._followUsesEngine({action="follow_formation",draggingBody=true},start,goal,true)
            and not N._followUsesEngine({action="follow_formation",preferVerifiedPath=true},start,goal,true),
            "parked-car routing retains camp, stealth, dragging and verified-route boundaries")
        function start:getRoom() return {} end
        check(not N._followUsesEngine(intent,start,goal,true),
            "a nearby car cannot replace an indoor approach with an outdoor detour")
        function start:getRoom() return nil end
        N.cancel(value,"parked_car_fixture_complete")
    end
    for _,tile in ipairs(footprints) do tile.getVehicleContainer=nil end
    current=current+1000 -- Expire only the test's vehicle-neighbour cache.
    local value,goal=actor("sc-open-follow-after-car",0,7),square(12,7)
    function value.square:getRoom() return nil end
    function goal:getRoom() return nil end
    check(not N._followUsesEngine({action="follow_formation"},value.square,goal,true),
        "ordinary short open-ground following keeps its existing planner")
    SC.Topology.classifyEdge,edgeCost=oldTopology,oldCost
end
-- A floor item can be ready while the preceding Loot effect is still claimable.
-- Exercise the normal interaction route so a false failed tile stays observable.
do
    local savedBase, savedMove = SC.BaseLife, U.move
    local savedActivity = SC.NativeActions.activityStatus
    SC.BaseLife = {admitsWork=function() return true end}
    local worker, goal = actor("sc-loot-handoff",6,5), square(8,5)
    local intent = {action="move_to_floor_item", workCampOnly=true, workReach=true, arrivalDistance=0.45}
    local completedAt, moved = current, 0
    SC.NativeActions.activityStatus = function(subject)
        if subject==worker then return "result_pending","visual","loot_container",completedAt end
        return "none"
    end
    U.move = function(subject, mode, request)
        local allowed, reason = SC.Locomotion.authorize(subject,mode,request)
        if not allowed then return false,reason end
        moved = moved + 1
        return true
    end
    local status
    for i=1,12 do
        Perf.beginFrame(3,current)
        local accepted
        accepted,status=N.requestAny(worker,{goal},"walk",intent)
        Perf.endFrame(1)
        if not accepted or status=="waiting_for_visual_result" then break end
        current=current+5
    end
    local state=N.peek(worker)
    check(status=="waiting_for_visual_result" and moved==0 and not state.multiGoalFailures[U.squareKey(goal)]
        and not state.nativeLease, "a pending loot effect retains the only floor approach without recording a route failure: "..tostring(status))
    current=completedAt+math.max(SC.Config.get("visualEffectClaimMs"),SC.Config.get("navigationStuckMs"))+200
    Perf.beginFrame(3,current)
    local accepted,reason=N.requestAny(worker,{goal},"walk",intent)
    Perf.endFrame(1)
    check(accepted and moved>0 and not state.multiGoalFailures[U.squareKey(goal)],
        "the same worker resumes the same approach when the loot claim expires: "..tostring(reason))
    N.cancel(worker,"finished")
    SC.BaseLife,U.move,SC.NativeActions.activityStatus=savedBase,savedMove,savedActivity
end
-- A busy decision scheduler can skip the entire interval between the first
-- request for clearance and the traffic deadlock deadline.
do
    local savedGrid,savedFree,savedBlocker = U.gridSquare,U.isSquareFree,U.movingBlocker
    local savedCompanion,savedTopology,savedBase = U.isCompanion,SC.Topology.classifyEdge,SC.BaseLife
    local worker,blocker=actor("sc-crowd-first",3,3),actor("sc-crowd-second",4,3)
    local contested,goal=square(4,3),square(6,3)
    local function floor(x,y) return y==3 and x>=3 and x<=6 or x==5 and y==4 end
    U.gridSquare=function(x,y,z) return (not z or z==0) and floor(x,y) and square(x,y) or nil end
    U.isSquareFree=function(q) return q and floor(q.x,q.y) end
    U.isCompanion=function(a) return a==worker or a==blocker end
    U.movingBlocker=function(q,mover)
        if q==contested and mover~=blocker then return blocker,"companion_crowd" end
    end
    SC.BaseLife={admitsWork=function() return true end}
    SC.Topology.classifyEdge=function(_,a,b)
        return {traversable=floor(b.x,b.y) and (a.x==b.x or a.y==b.y),cost=1,affordance="open"}
    end
    local intent={action="move_to_base_storage",workCampOnly=true,workReach=true}
    local function request()
        Perf.beginFrame(3,current)
        local accepted,why=N.request(worker,goal,"walk",intent)
        Perf.endFrame(1)
        return accepted,why
    end
    for i=1,16 do
        request()
        if N.peek(worker).yieldBlocker==blocker then break end
        current=current+10
    end
    local nav=N.peek(worker)
    check(nav.yieldBlocker==blocker,"camp route meets the other worker in a single-file corridor")
    current=nav.yieldSince+(SC.Config.get("navigationTrafficDeadlockMs"))+200
    local accepted,why=request()
    local session=SC.NavTraffic.pollYield(worker,current,{})
    check(accepted and session and session.blocker==blocker,
        "a late worker asks for its only corridor clearance before rerouting: "..tostring(why))
    local permission=SC.ActionSupervisor.movementPermission
    SC.ActionSupervisor.movementPermission=function(subject,...)
        if subject==blocker then return false,"owner_verifying" end
        return permission(subject,...)
    end
    local yielded=N.serviceCrowdYield(blocker,{})
    check(not yielded and not blocker.lastIntent,"a clearance request cannot move a worker with a protected action")
    SC.ActionSupervisor.movementPermission=permission
    -- A native walker may stop inside the old tile while already within 0.7 m
    -- of the bay's centre. The service and its route must both require entry.
    local bay = session.clearance
    blocker.x, blocker.y = bay.x + 0.5, bay.y - 0.07
    blocker.square = square(bay.x, bay.y - 1)
    Perf.beginFrame(3,current)
    N.serviceCrowdYield(blocker,{})
    Perf.endFrame(1)
    check(not session.clearanceReached, "standing just outside the bay cannot release the lane")
    local approach = N.peek(blocker).lastApproachRequest
    check(approach and approach.goal == bay and approach.intent.requireSameSquare
        and approach.intent.arrivalDistance == 0.7,
        "the blocker must enter the bay through its ordinary navigation request")
    blocker.x, blocker.y, blocker.square = bay.x + 0.5, bay.y + 0.2, bay
    local held, holdReason = N.serviceCrowdYield(blocker,{})
    check(held and holdReason == "holding_clearance_for_passage" and session.clearanceReached,
        "the blocker can hold for the passing worker once physically inside the bay")
    N.cancel(worker,"finished")
    N.cancel(blocker,"finished")
    local originalClearance=N._crowdClearanceSquareForRequest
    local attempts=0
    N._crowdClearanceSquareForRequest=function()
        attempts=attempts+1
        return nil
    end
    for i=1,2 do
        worker,blocker=actor("sc-late-worker-"..i,3,3),actor("sc-blocking-worker-"..i,4,3)
        N._stateForTests(blocker).trafficPriority=i==1 and 1 or 10000
        for j=1,16 do
            request()
            if N.peek(worker).yieldBlocker==blocker then break end
            current=current+10
        end
        current=assert(N.peek(worker).yieldSince)+(SC.Config.get("navigationTrafficDeadlockMs"))+200
        accepted,why=request()
        if i==1 then
            check(attempts==1 and accepted,"a late priority worker checks for a bay once")
            current=current+20
            accepted,why=request()
            check(attempts==1 and why=="rerouting_around_crowd",
                "an unavailable bay falls through to the bounded detour: "..tostring(why))
        else
            check(attempts==1 and not SC.NavTraffic.pollYield(worker,current,{}),
                "a delayed worker without right of way never asks the other worker to move")
        end
        N.cancel(worker,"finished")
        N.cancel(blocker,"finished")
    end
    -- Someone with a broken leg sits in the passage. Nobody asks them to move,
    -- and the detour starts after the short wait.
    do
        N._crowdClearanceSquareForRequest=originalClearance
        local registry=SC.Registry
        worker,blocker=actor("sc-leg-worker",3,3),actor("sc-leg-patient",4,3)
        N._stateForTests(blocker).trafficPriority=1
        SC.Registry=setmetatable({blocksMovement=function(a) return a==blocker end},{__index=registry})
        for j=1,16 do
            request()
            if N.peek(worker).yieldBlocker==blocker then break end
            current=current+10
        end
        current=assert(N.peek(worker).yieldSince)+(SC.Config.get("navigationCrowdRequestMs"))+100
        accepted,why=request()
        check(why=="rerouting_around_crowd" and not SC.NavTraffic.pollYield(worker,current,{}),
            "someone who cannot walk is walked around, not asked: "..tostring(why))
        local entry=N.peek(worker).blockedSquares[U.squareKey(contested)]
        check(entry and entry.expires-current>=30000,"their spot is remembered for the whole detour")
        SC.Registry=registry
        N.cancel(worker,"finished")
        N.cancel(blocker,"finished")
    end
    N._crowdClearanceSquareForRequest=originalClearance
    U.gridSquare,U.isSquareFree,U.movingBlocker=savedGrid,savedFree,savedBlocker
    U.isCompanion,SC.Topology.classifyEdge,SC.BaseLife=savedCompanion,savedTopology,savedBase
end
do
    local pick = N._retainedLeaseGoalForTests
    local goal = { x = 5, y = 5, z = 0 }
    local state = { nativeLease = { ultimateGoal = goal } }
    local same, near = { x = 5, y = 5, z = 0 }, { x = 6, y = 5, z = 0 }
    local far, upstairs = { x = 8, y = 5, z = 0 }, { x = 5, y = 5, z = 1 }
    local moving = { action = "move_to_treat", movingTarget = true }
    check(pick(state, { far, same }, {}) == same, "a route whose own tile is still offered keeps it")
    check(pick(state, { near }, moving) == goal and pick(state, { near }, {}) == nil,
        "a moving target keeps the route while a current tile lies within the reset distance")
    check(pick(state, { far }, moving) == nil and pick(state, { upstairs }, moving) == nil,
        "a target that moved beyond the reset distance or to another floor re-paths")
    check(pick({}, { same }, moving) == nil, "without an engine route there is nothing to keep")
end
-- A held Follow frontier counts ticks that actually reach the world, even when
-- the actor is deferred. One delayed frame cannot use seconds of its lease.
do
    local previousTopology = SC.Topology.classifyEdge
    SC.Topology.classifyEdge = function(from, to)
        current = current + 4
        local crossesWall = from.x <= 2 and to.x >= 3 or from.x >= 3 and to.x <= 2
        local inWall = from.y >= 3 and from.y <= 9 or to.y >= 3 and to.y <= 9
        if crossesWall and inWall then
            return { traversable = false, affordance = "solid", reason = "fixture_wall" }
        end
        return { traversable = true, cost = 1, affordance = "open" }
    end

    local intent = { action = "regroup", stealthAvoidance = false }
    local goal = square(12, 6)
    local function tick(delta)
        current = current + delta
        U.advanceActiveClock()
    end
    local function dispatch(value)
        Perf.beginFrame(3, current)
        local accepted, reason = N.request(value, goal, "walk", intent)
        Perf.endFrame(4)
        return accepted, reason
    end
    local function start(id)
        local value = actor(id, 1, 6)
        tick(100)
        local accepted, reason = dispatch(value)
        local state = N.peek(value)
        check(accepted and reason == "path_searching" and state.pathSearch.followRouting,
            "the wall detour starts a real incremental Follow search")
        return value, state, state.pathSearch
    end

    for _, delay in ipairs({ 0, 1500, 2600, 5100 }) do
        local value, state, pending = start("sc-follow-hitch-" .. delay)
        tick(delay)
        local accepted, reason = dispatch(value)
        check(accepted and reason == "path_searching" and state.pathSearch == pending,
            "one delayed world update preserves the same search at " .. delay .. "ms")
        N.cancel(value, "fixture_finished")
    end

    local stalled, stalledState = start("sc-follow-unserviced")
    for _ = 1, 26 do tick(100) end
    local accepted, reason = dispatch(stalled)
    check(accepted and reason == "engine_path" and stalledState.pathSearch == nil
            and stalledState.pathFailure.failureClass == "budget_exhausted",
        "normal world ticks still expire an unserviced search at the2.5s idle limit")
    N.cancel(stalled, "fixture_finished")

    local active, activeState, activeSearch = start("sc-follow-hard-limit")
    for _ = 1, 4 do
        for _ = 1, 10 do tick(100) end
        local priorProgress = activeSearch.progressAt
        accepted, reason = dispatch(active)
        check(accepted and reason == "path_searching" and activeState.pathSearch == activeSearch
                and activeSearch.progressAt > priorProgress,
            "service on normal ticks refreshes the same search's progress")
    end
    for _ = 1, 11 do tick(100) end
    accepted, reason = dispatch(active)
    check(accepted and reason == "engine_path" and activeState.pathSearch == nil
            and activeState.pathFailure.failureClass == "budget_exhausted",
        "a productive search still expires at the5s active hard limit")
    N.cancel(active, "fixture_finished")
    SC.Topology.classifyEdge = previousTopology
end

do
    local previousTopology = SC.Topology.classifyEdge
    local previousStop, previousNativeStop = U.stop, SC.NativeActions.stopDirect
    local stopped, blockedTail = 0, false
    U.stop = function(...) stopped = stopped + 1 return previousStop(...) end
    SC.NativeActions.stopDirect = function(...)
        stopped = stopped + 1
        return previousNativeStop(...)
    end
    SC.Topology.classifyEdge = function(from, to)
        if blockedTail and from.x <= 8 and to.x >= 9 then
            return { traversable = false, affordance = "solid", reason = "fixture_wall" }
        end
        return { traversable = true, cost = 1, affordance = "open" }
    end

    local function request(value, goal, intent)
        current = current + 100
        U.advanceActiveClock()
        local started = current
        Perf.beginFrame(3, started)
        local accepted, reason = N.request(value, goal, "walk", intent)
        Perf.endFrame(current - started)
        return accepted, reason
    end

    local function leader(id, x)
        -- The native actor's string identity survives a move. A headless
        -- Kahlua table's default string representation includes its fields.
        return setmetatable(actor("sc-follow-leader-" .. id, x, 13), {
            __tostring = function(value) return value.data.SC_Id end,
        })
    end

    local function start(action, id)
        local value = actor("sc-follow-route-" .. id, 0, 13)
        local player = leader(id, 7)
        local intent = { action = action, player = player, followRecovery = true,
            formationMode = "open", formationShape = "column", stealthAvoidance = false,
            doorBashAsLastResort = action == "regroup", preferVerifiedPath = action == "regroup" }
        local originalGoal = square(6, 13)
        local accepted, reason = request(value, originalGoal, intent)
        local state = N.peek(value)
        check(accepted and state.path and state.pathGoalSquare == originalGoal and state.nativeLease == nil,
            "the original public Follow request establishes a Lua route: " .. tostring(reason))
        return value, state, intent
    end

    for _, action in ipairs({ "follow_formation", "regroup" }) do
        local value, state, intent = start(action, action)
        local nextStep, replans, initialStops = state.path[2], state.routeReplanCount, stopped
        local astar = Perf.snapshot().counters["navigation.astar.started"]
        for index, x in ipairs({ 8, 12, 9 }) do
            local goal = square(x, 13)
            intent.player.x, intent.player.square = x + 1.5, square(x + 1, 13)
            local accepted, reason = request(value, goal, intent)
            local kind = index == 3 and "trimmed" or "extended"
            check(accepted and state.path and state.pathGoalSquare == goal and state.path[2] == nextStep
                    and state.routeRepairCount == index and state.lastRouteRepairKind == kind
                    and state.routeReplanCount == replans and state.pathSearch == nil and stopped == initialStops
                    and Perf.snapshot().counters["navigation.astar.started"] == astar,
                action .. " repairs the public route above the 1.5-tile reset without a replan: " .. tostring(reason))
        end
        N.cancel(value, "fixture_finished")
    end

    for _, change in ipairs({ "leader", "formation", "stealth", "policy", "blocked", "reverse", "out_of_range" }) do
        local value, state, intent = start("follow_formation", change)
        local previous = state.path
        local targetX = change == "out_of_range" and 11 or 10
        if change == "leader" then intent.player = leader("replacement", 11) end
        if change == "formation" then intent.formationShape = "wedge" end
        if change == "stealth" then intent.stealthAvoidance = true end
        if change == "policy" then intent.preferVerifiedPath = true end
        if change == "reverse" then
            targetX = 2
            value.x, value.square, state.pathIndex = 4.5, square(4, 13), 5
        end
        intent.player.x, intent.player.square = targetX + 1.5, square(targetX + 1, 13)
        blockedTail = change == "blocked"
        local goal = square(targetX, 13)
        request(value, goal, intent)
        check(state.path ~= previous and state.routeRepairCount == nil,
            "a " .. change .. " change still discards the old route through the ordinary planner")
        blockedTail = false
        N.cancel(value, "fixture_finished")
    end
    SC.Topology.classifyEdge, U.stop, SC.NativeActions.stopDirect = previousTopology, previousStop, previousNativeStop
end

-- A fresh search may select a farther standing tile. Its movement and the
-- next request must own the same result, even though the closest tile is first.
do
    local worker = actor("sc-publish-multiple-goals", 1, 1)
    local blocked, reachable = square(3, 1), square(1, 5)
    local oldEdge, oldTrace = SC.Topology.classifyEdge, Perf.slowFollowTraceFor
    local marks, samples = {}, {}
    local fraction = 0
    local previousClock, previousRecord = Perf.preciseNowMs, Perf.record
    Perf.preciseNowMs = function() return current + fraction end
    Perf.record = function(system, actorId, elapsed, ...)
        if system == "navigation" and actorId == U.idOf(worker) then
            samples[#samples + 1] = elapsed
        end
        return previousRecord(system, actorId, elapsed, ...)
    end
    SC.Topology.classifyEdge = function(_, from, to)
        if from == blocked or to == blocked or (from.x ~= to.x and from.y ~= to.y) then
            return { traversable = false, affordance = "solid", reason = "fixture_wall" }
        end
        return { traversable = true, cost = 1, affordance = "open" }
    end
    Perf.slowFollowTraceFor = function(value)
        local existing = oldTrace(value)
        if value ~= worker then return existing end
        return { mark = function(_, name)
            marks[#marks + 1] = name
            if name == "nav.plan_publish_search" then fraction = 0.375 end
            if existing then existing:mark(name) end
        end }
    end
    local intent = { action = "multi_goal_publish", preferVerifiedPath = true,
        requireSameSquare = true, stealthAvoidance = false }
    local accepted, reason, selected, state
    for _ = 1, 16 do
        current = current + 100
        marks, fraction = {}, 0
        Perf.beginFrame(3, current)
        accepted, reason, selected = N.requestAny(worker, { blocked, reachable }, "walk", intent)
        Perf.endFrame(1)
        state = N.peek(worker)
        if state and state.path then break end
    end
    check(accepted and state and state.path and state.path[#state.path] == reachable
        and selected == reachable and state.goalSquare == reachable
        and state.pathGoalSquare == reachable and state.lastApproachRequest.goal == reachable
        and state.nativeLease == nil,
        "a fresh multi-goal search publishes the reachable tile before moving: " .. tostring(reason))
    check(#samples > 0 and samples[#samples] == 0.375,
        "the published search metric preserves a submillisecond slice")
    local trace = table.concat(marks, ",")
    check(trace:find("nav.plan_options,nav.plan_route_choice,nav.plan_engine_eligibility,"
        .. "nav.plan_prepare_search,nav.plan_hold_or_provisional_step,nav.plan_search_slice,"
        .. "nav.plan_publish_search,nav.project_and_check_step", 1, true) ~= nil,
        "fresh multi-goal publication keeps the planning-to-movement trace order")
    current = current + 100
    local retained = state.path
    Perf.beginFrame(3, current)
    accepted, reason, selected = N.requestAny(worker, { blocked, reachable }, "walk", intent)
    Perf.endFrame(1)
    check(accepted and selected == reachable and state.path == retained,
        "the next request retains the published multi-goal route: " .. tostring(reason))
    N.cancel(worker, "fixture_finished")
    SC.Topology.classifyEdge, Perf.slowFollowTraceFor = oldEdge, oldTrace
    Perf.preciseNowMs, Perf.record = previousClock, previousRecord
end

SC_TEST_REPORT = "NAVIGATION_LIVENESS_PASS checks=" .. checks
