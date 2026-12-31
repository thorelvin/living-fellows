-- SPDX-License-Identifier: MIT
-- Standalone real-Kahlua regression: production route repair and incremental A*.
local SC, checks = LivingFellows, 0
local N, P, U = SC.Navigation, SC.PathSearch, SC.GameplayUtil
local function check(value, message)
    checks = checks + 1
    assert(value, "navigation stability regression " .. checks .. ": " .. message)
end
do
    local nodes = {
        start = { id = "start" }, near = { id = "near" }, far = { id = "far" },
        nearStep = { id = "nearStep" }, farStep = { id = "farStep" },
    }
    local links = {
        start = { nodes.nearStep, nodes.farStep },
        nearStep = { nodes.near }, farStep = { nodes.far },
    }
    local adapter = {
        sameSquare = function(a, b) return a == b end,
        key = function(value) return value.id end,
        heuristic = function() return 0 end,
        neighbors = function(value) return links[value.id] or {} end,
        edge = function(from, to)
            return true, from == nodes.nearStep and to == nodes.near and 9 or 1
        end,
    }
    local job = P.new(nodes.start, nodes.near,
        { goalSquares = { nodes.near, nodes.far } }, adapter)
    local status, path = P.resume(job, 20)
    check(status == "complete" and path[#path] == nodes.far,
        "multi-goal search chooses the sink with the shorter walking route")
end
local grid = {}
local function square(x, y, z)
    z = z or 0
    if (z ~= 0 and z ~= 1) or math.abs(x) > 300 or math.abs(y) > 8 then return nil end
    local key = tostring(x) .. ":" .. tostring(y) .. ":" .. tostring(z)
    if grid[key] then return grid[key] end
    local value = { x = x, y = y, z = z, objects = {}, moving = {} }
    function value:getX() return self.x end
    function value:getY() return self.y end
    function value:getZ() return self.z end
    function value:getObjects() return self.objects end
    function value:getSpecialObjects() return self.objects end
    function value:getMovingObjects() return self.moving end
    function value:isFree() return true end
    function value:isSolid() return false end
    function value:isSolidTrans() return false end
    function value:TreatAsSolidFloor() return true end
    grid[key] = value
    return value
end
local cell = { getGridSquare = function(_, x, y, z) return square(x, y, z) end }
function getCell() return cell end
local actor = { __class = "IsoPlayer", x = 0.5, y = 0.5, data = {} }
function actor:getX() return self.x end
function actor:getY() return self.y end
function actor:getZ() return 0 end
function actor:getSquare() return square(math.floor(self.x), math.floor(self.y)) end
function actor:getCurrentSquare() return self:getSquare() end
function actor:getModData() return self.data end
function actor:isDead() return false end
SC.Config._setForTests("movementRecorderEnabled", true)
do
    -- A nearby driver door is across a kitchen wall. Use the real topology
    -- classifier and A-star, with two blocked transparent tiles and one real
    -- closed, unlocked door well to the west. The actor must remain untouched.
    local door = { __class = "IsoDoor", open = false, locked = false }
    function door:IsOpen() return self.open end
    function door:isLocked() return self.locked end
    function door:isBarricaded() return false end
    local function crossing(a, b)
        return a.z == 0 and b.z == 0 and math.min(a.y, b.y) == 1 and math.max(a.y, b.y) == 2
    end
    local function contact(a, b) return crossing(a, b) and a.x == -3 and b.x == -3 end
    for x = -300, 300 do for y = -8, 8 do
        local tile = square(x, y, 0)
        function tile:isBlockedTo(other) return crossing(self, other) and not contact(self, other) end
        function tile:getDoorTo(other) if contact(self, other) then return door end end
        function tile:isSolidTrans() return self.y == 2 and (self.x == 0 or self.x == 1) end
    end end
    local source, goal = square(0, 0), square(3, 4)
    local generic = {}
    N._seedVerifiedRoute(actor, generic, source, goal, {
        preferVerifiedPath = true, multiGoalFallback = true,
        goalCandidates = { goal, square(4, 4) },
    }, 1000)
    check(generic.path == nil, "ordinary multi-goal requests retain incremental route selection")
    local state = {}
    N._seedVerifiedRoute(actor, state, source, goal, {
        preferVerifiedPath = true, verifiedSelectedGoal = true,
        multiGoalFallback = true, goalCandidates = { goal, square(4, 4) },
    }, 1000)
    check(state.path and state.path[1] == source and state.path[#state.path] == goal,
        "assigned car door gets a real route despite multiple contact candidates")
    local doorCrossed, safe = false, true
    for index = 2, #(state.path or {}) do
        local from, to = state.path[index - 1], state.path[index]
        local edge = SC.Topology.classifyEdge(actor, from, to)
        if edge.traversable ~= true then safe = false end
        if contact(from, to) and edge.affordance == "door" and edge.requiresNative then doorCrossed = true end
        if to.y == 2 and (to.x == 0 or to.x == 1) then safe = false end
    end
    check(safe and doorCrossed and door.open == false,
        "verified boarding route uses native closed-door affordance and never cuts transparent wall tiles")
    check(actor.x == 0.5 and actor.y == 0.5 and actor:getSquare() == source,
        "route verification neither teleports actor nor opens its door")
    do
        local outside, inside = square(-3, 1), square(-3, 2)
        local previousFinder = N.findPath
        N.findPath = function() return nil end
        local entry = {preferVerifiedPath=true, expeditionEntryFrom=outside}
        local crossing = {}
        N._seedVerifiedRoute(actor, crossing, outside, inside, entry, 1000)
        check(crossing.path and #crossing.path == 2 and crossing.path[2] == inside,
            "the checked expedition threshold seeds its exact native crossing before a general search")
        door.locked = true
        local blocked = {}
        N._seedVerifiedRoute(actor, blocked, outside, inside, entry, 1001)
        check(blocked.path == nil, "a locked threshold cannot seed that crossing")
        N.findPath = previousFinder
    end
    door.locked = true
    local sealed = {}
    N._seedVerifiedRoute(actor, sealed, source, goal, {
        preferVerifiedPath = true, verifiedSelectedGoal = true,
        multiGoalFallback = true, goalCandidates = { goal, square(4, 4) },
    }, 1001)
    check(sealed.path == nil, "locked only exit never becomes a fabricated boarding route")
    for _, tile in pairs(grid) do
        tile.isBlockedTo, tile.getDoorTo = nil, nil
        tile.isSolidTrans = function() return false end
    end
end
do
    -- Playtest: a player could squeeze between two parked cars, but the
    -- companion repeatedly restarted a native edge through the same gap.
    -- Both walking tiles are free; only the continuous capsule probe rejects it.
    local from, gap, goal = square(232, 0), square(233, 0), square(234, 0)
    local firstCar, secondCar = square(233, -1), square(233, 1)
    local cars = { { id = "parked-a" }, { id = "parked-b" } }
    firstCar.getVehicleContainer = function() return cars[1] end
    secondCar.getVehicleContainer = function() return cars[2] end
    local oldProbe = actor.isCompanionPathEdgeClear
    local tight, probes = true, 0
    local function crossesGap(a, b)
        return a.y == 0 and b.y == 0
            and math.min(a.x, b.x) == 232 and math.max(a.x, b.x) == 233
    end
    actor.isCompanionPathEdgeClear = function(_, a, b)
        probes = probes + 1
        return not (tight and crossesGap(a, b))
    end
    check(SC.Topology.classifyEdge(actor, from, gap).traversable == true,
        "the tight car gap is open to grid topology alone")
    local allowed, _, reason = N._passableEdgeForWorkRoutes(from, gap, 1, { actor = actor })
    check(allowed == false and reason == "vehicle_clearance" and probes > 0,
        "native capsule clearance rejects the gap before a movement is issued")
    check(N._passableEdgeForWorkRoutes(gap, from, 1, { actor = actor }) == false,
        "the same narrow gap is rejected in the opposite direction")
    local track = { from, gap, goal }
    check(N._followTrackRouteForTests(from, goal, track, { actor = actor }) == nil,
        "following the player's trail cannot bypass vehicle clearance")
    local route = N.findPath(from, goal, { actor = actor, nodeBudget = 500 })
    check(route and route[1] == from and route[#route] == goal,
        "the ordinary planner finds a route around the parked cars")
    local clear = true
    for index = 2, #(route or {}) do
        if crossesGap(route[index - 1], route[index])
            or N._passableEdgeForWorkRoutes(route[index - 1], route[index], 1,
                { actor = actor }) ~= true then clear = false end
    end
    check(clear and #route > #track,
        "the detour uses only validated edges instead of retrying the narrow gap")

    local failure = { blockedEdges = {}, blockedSquares = {}, routeMemory = {} }
    local blocker = N._rememberFailureForTests(actor, failure, from, gap,
        "native_path_restart_stalled", 1000)
    local blockedSquares = 0
    for _ in pairs(failure.blockedSquares) do blockedSquares = blockedSquares + 1 end
    check(blocker.type == "vehicle_clearance" and blocker.evidenceClass == "dynamic"
            and failure.blockedEdgeCount == 1 and blockedSquares == 0,
        "a stalled vehicle edge retains measured collision evidence without closing the whole square")

    tight = false
    check(N._passableEdgeForWorkRoutes(from, gap, 1, { actor = actor }) == true,
        "changed vehicle geometry is re-read even within the nearby-vehicle cache lifetime")
    local reopened = N._followTrackRouteForTests(from, goal, track, { actor = actor })
    check(reopened and reopened[#reopened] == goal,
        "a gap with sufficient clearance remains a usable player trail")

    tight = true
    local door = { __class = "IsoDoor" }
    function door:IsOpen() return false end
    function door:isLocked() return false end
    function door:isBarricaded() return false end
    from.getDoorTo = function(_, other) if other == gap then return door end end
    local beforeDoor = probes
    check(N._passableEdgeForWorkRoutes(from, gap, 1, { actor = actor }) == true
            and probes == beforeDoor,
        "a door beside a vehicle keeps its native open-and-cross affordance")
    from.getDoorTo = nil
    local beforeOpen = probes
    check(N._passableEdgeForWorkRoutes(square(270, 0), square(271, 0), 1,
            { actor = actor }) == true and probes == beforeOpen,
        "open ground does not add vehicle polygon probes")
    check(N._vehicleEdgeBlocked(actor, from, square(234, 0)) == false,
        "a failed nonlocal native route is not evidence of a blocked vehicle edge")
    actor.isCompanionPathEdgeClear = nil
    check(N._passableEdgeForWorkRoutes(from, gap, 1, { actor = actor }) == true,
        "an unavailable native clearance helper preserves the compatibility fallback")
    actor.isCompanionPathEdgeClear = oldProbe
    firstCar.getVehicleContainer, secondCar.getVehicleContainer = nil, nil
end
local edgeCalls, edgeDelay, elapsed = 0, 0, 0
-- These tests isolate search bookkeeping from physical obstacle classification;
-- the separate traversal suite exercises the real world-edge implementation.
SC.Topology.classifyEdge = function(_, from, to)
    edgeCalls, elapsed = edgeCalls + 1, elapsed + edgeDelay
    return { traversable = true, cost = from.x ~= to.x and from.y ~= to.y and math.sqrt(2) or 1 }
end
do
    local usual = SC.Topology.classifyEdge
    SC.Topology.classifyEdge = function(_, from, to)
        local crossing = from.x ~= to.x and (from.x == 1 or to.x == 1)
        return { traversable = true, cost = crossing and 20 or 1 }
    end
    local nearObject = { target = square(2, 0) }
    local farObject = { target = square(0, 5) }
    function nearObject:getSquare() return self.target end
    function farObject:getSquare() return self.target end
    local targets = N.interactionTargets
    N.interactionTargets = function(_, object) return { object.target } end
    local owner, chosen, reason = {}, nil, nil
    for _ = 1, 120 do
        chosen, reason = N.selectInteraction(actor, owner, "water_sources", {
            { id = "near", object = nearObject },
            { id = "far", object = farObject },
        }, { nodeBudget = 700, nodeQuota = 24 })
        if chosen then break end
    end
    check(chosen and chosen.id == "far",
        "shared interaction choice waits for a route and selects the farther easy source")
    N.interactionTargets = function(_, object) return { object.target } end
    local many = {}
    for y = -3, 4 do
        local blocked = { target = square(2, y) }
        function blocked:getSquare() return self.target end
        many[#many + 1] = { id = "blocked:" .. tostring(y), object = blocked }
    end
    local later = { target = square(0, 6) }
    function later:getSquare() return self.target end
    many[#many + 1] = { id = "open:ninth", object = later }
    local savedBegin, savedResume = N.beginPathSearch, N.resumePathSearch
    N.beginPathSearch = function(origin, goal)
        return { origin = origin, goal = goal, search = { nodes = {} } }
    end
    N.resumePathSearch = function(job)
        job.search.nodes[N._pathNodeKey(job.goal)] = {
            g = job.goal.x == 0 and 6 or 20,
        }
        return "complete", { job.origin, job.goal }
    end
    local manyOwner = {}
    chosen, reason = nil, nil
    for _ = 1, 8 do
        chosen, reason = N.selectInteraction(actor, manyOwner, "many_water_sources", many,
            { nodeBudget = 700, nodeQuota = 24 })
        if chosen then break end
    end
    check(chosen and chosen.id == "open:ninth",
        "a later source with a short route beats eight nearer sources behind a costly edge")
    local shortOnly = {}
    chosen, reason = nil, nil
    for _ = 1, 8 do
        chosen, reason = N.selectInteraction(actor, shortOnly, "paused_refill", many,
            { nodeBudget = 700, nodeQuota = 24, maxRouteCost = 4.5 })
        if chosen or reason ~= "pending" then break end
    end
    check(chosen == nil and reason == "unreachable",
        "nearby refills reject a source whose walking route exceeds the pause detour")
    N.beginPathSearch, N.resumePathSearch = savedBegin, savedResume
    N.interactionTargets = targets
    SC.Topology.classifyEdge = usual
end
local context = { action = "follow_formation", followRecovery = true }
do
    local savedX, savedY = actor.x, actor.y
    local target = square(14, 0)
    for _, position in ipairs({
        { 13.924, 0.540 }, { 15.076, 0.540 },
        { 14.540, -0.076 }, { 14.540, 1.076 },
        { 13.99, -0.01, 0.85 }, { 15.01, 1.01, 0.85 },
    }) do
        actor.x, actor.y = position[1], position[2]
        local lease = { targets = { target }, ultimateGoal = target,
            arrivalDistance = position[3] or 0.6, requireSameSquare = true }
        check(N._nativeLeaseArrivalForTests(actor, lease) == nil,
            "an exact-tile native lease keeps moving at an adjacent boundary")
        lease.requireSameSquare = false
        check(N._nativeLeaseArrivalForTests(actor, lease) == target,
            "an ordinary native lease retains centre-radius arrival")
        actor.x, actor.y = 14.1, 0.54
        lease.requireSameSquare = true
        check(N._nativeLeaseArrivalForTests(actor, lease) == target,
            "an exact native lease finishes after the actor crosses onto its tile")
    end
    local routeState = {}
    actor.x, actor.y = 13.924, 0.54
    N._beginNativeLeaseForTests(routeState, { target }, actor:getSquare(), target,
        target, 1000, "exact_work", false, false, nil, actor,
        { requireSameSquare = true, arrivalDistance = 0.6 })
    check(routeState.nativeLease.requireSameSquare == true
            and N._nativeLeaseArrivalForTests(actor, routeState.nativeLease) == nil,
        "a real native lease preserves the work intent's exact-tile requirement")
    N._beginNativeLeaseForTests(routeState, { target }, actor:getSquare(), target,
        target, 1100, "ordinary_work", false, false, nil, actor,
        { requireSameSquare = false, arrivalDistance = 0.6 })
    check(routeState.nativeLease.requireSameSquare == false
            and N._nativeLeaseArrivalForTests(actor, routeState.nativeLease) == target,
        "replacing an exact native lease with an ordinary lease clears the requirement")
    actor.x, actor.y = 14.01, 0.01
    routeState.nativeLease.requireSameSquare = true
    routeState.nativeLease.arrivalDistance = 0.25
    check(N._nativeLeaseArrivalForTests(actor, routeState.nativeLease) == nil,
        "an exact native lease still requires its explicit arrival radius")
    actor.x, actor.y = savedX, savedY
end
check(SC.NavTraffic.priority({ action = "move_to_base_storage",
        movementPriority = 60 }) > SC.NavTraffic.priority({ action = "base_work" }),
    "expedition delivery route wins right of way over routine kitchen work")
local function line(first, last)
    local path = {}
    for x = first, last do path[#path + 1] = square(x, 0) end
    return path
end
local function state(path, index)
    return { path = path, pathIndex = index or 2, pathGoalSquare = path[#path],
        blockedEdges = {}, blockedSquares = {}, routeMemory = {} }
end
do
    local blocker = setmetatable({ x = 2.5, y = 0.5, data = {} }, { __index = actor })
    local selected = square(2, 0)
    local alternate = square(3, 0)
    N._stateForTests(blocker).multiGoalSelected = selected
    local preferred = N._preferUnclaimedGoals(actor, { selected, alternate })
    check(#preferred == 1 and preferred[1] == alternate,
        "a second storage standing tile remains preferred while another companion occupies the first")
    N.cancel(blocker, "test_finished")
end
do
    local blocker = setmetatable({ x = 10.5, y = 0.5, data = {} }, { __index = actor })
    local requester = setmetatable({ x = 9.5, y = 0.5, data = {} }, { __index = actor })
    local occupied = square(12, 0)
    occupied.moving[1] = setmetatable({ x = 12.5, y = 0.5, data = {} },
        { __index = actor })
    local clearance = N._crowdClearanceSquareForRequest(
        blocker, requester, square(10, 0), nil, false)
    check(clearance ~= occupied,
        "a requested crowd yield does not move a kitchen blocker onto another companion")
    occupied.moving = {}
    local middle = square(11, 0)
    middle.isBlockedTo = function(_, nextSquare)
        return nextSquare == square(10, 0) or nextSquare == square(12, 0)
    end
    clearance = N._crowdClearanceSquareForRequest(
        blocker, requester, square(10, 0), nil, false)
    check(clearance ~= occupied,
        "a two-tile crowd yield cannot jump over a blocked kitchen edge")
    middle.isBlockedTo = nil
end
local route = state(line(0, 3))
route.routeCrossTrack, route.routeProjection, route.lastRouteProjection = 4, 9, 9
route.crossTrackSince, route.reverseProgressSince = 100, 100
check(N._repairMovingPathForTests(actor, route, square(0, 0), square(2, 0), context, 1000),
    "D to unconsumed C repairs without rebuilding")
check(#route.path == 3 and route.path[3] == square(2, 0) and route.pathIndex == 2
    and route.lastRouteRepairKind == "trimmed" and route.lastRouteRepairTrimmed == 1,
    "existing C trims D instead of creating A B C D C")
check(route.routeCrossTrack == nil and route.lastRouteProjection == nil
    and route.crossTrackSince == nil and route.reverseProgressSince == nil,
    "repair clears projection and instability history from the old segment")
for cycle = 1, 100 do
    local goal = cycle % 2 == 1 and square(3, 0) or square(2, 0)
    check(N._repairMovingPathForTests(actor, route, square(0, 0), goal, context, 1000 + cycle),
        "oscillating C/D goal remains repairable")
    local unique = {}
    for _, node in ipairs(route.path) do
        check(not unique[node], "oscillating goal never repeats a retained node")
        unique[node] = true
    end
    check(#route.path <= 4 and route.path[#route.path] == goal and route.pathIndex == 2,
        "100 moving-goal repairs do not grow the path or move its active edge")
end
local consumed = state(line(0, 10), 9)
check(N._repairMovingPathForTests(actor, consumed, square(7, 0), square(11, 0), context, 1200)
    and #consumed.path == 5 and consumed.path[1] == square(7, 0)
    and consumed.path[2] == square(8, 0) and consumed.pathIndex == 2
    and consumed.lastRouteRepairCompacted == 7,
    "consumed prefix compacts while preserving predecessor and exact next edge")
local backwards = state(line(0, 3), 4)
local originalPath = backwards.path
check(not N._repairMovingPathForTests(actor, backwards, square(2, 0), square(1, 0), context, 1300)
    and backwards.path == originalPath and #backwards.path == 4,
    "consumed/behind goal is not appended as a retracing repair")
SC.Config._setForTests("navigationMovingRouteMaxNodes", 8)
local capped = state(line(0, 7))
check(not N._repairMovingPathForTests(actor, capped, square(0, 0), square(8, 0), context, 1400)
    and #capped.path == 8 and capped.pathGoalSquare == square(7, 0),
    "tail extension exceeding retained path cap fails atomically for normal replanning")
local compactCap = state(line(0, 10), 9)
check(N._repairMovingPathForTests(actor, compactCap, square(7, 0), square(11, 0), context, 1400),
    "consumed history does not falsely exhaust retained path cap")
SC.Config._setForTests("navigationMovingRouteMaxNodes", nil)
local projected = state(line(0, 3))
projected.routeCrossTrack, projected.lastRouteProjection, projected.nativeLease = 4, 7, {}
N._correctRouteProjectionForTests(actor, projected, square(0, 0), context, 1500)
check(projected.routeCrossTrack == nil and projected.lastRouteProjection == nil,
    "native-owned path cannot report stale Lua cross-track evidence")
projected.nativeLease = nil
actor.x = 0.9
N._correctRouteProjectionForTests(actor, projected, square(0, 0), context, 1600)
projected.pathIndex, projected.reverseProgressSince, actor.x = 3, 1, 1.6
check(N._correctRouteProjectionForTests(actor, projected, square(1, 0), context, 2000)
    and projected.path ~= nil and projected.reverseProgressSince == nil,
    "new segment cannot inherit old projection reverse-progress timeout")
actor.x = 0.5
local oldPeek = N.peek
N.peek = function() return route end
local report = SC.Locomotion.report(actor)
N.peek = oldPeek
check(string.find(report, "Event window: last 30 seconds", 1, true)
    and string.find(report, "Path stability (since navigation reset)", 1, true),
    "event time window and cumulative navigation counters are explicitly distinct")
check(string.find(report, "trimmed=1", 1, true) and string.find(report, "appended=1", 1, true)
    and string.find(report, "cross-track unavailable", 1, true),
    "repair events retain kind/count details and missing projection is not fabricated zero")

-- Deadline expiry inside a node must retain unprocessed neighbors, not mark the
-- node closed and silently lose edges. Compare its result with unlimited A*.
local nodes = { A = { id = "A" }, B = { id = "B" }, C = { id = "C" }, D = { id = "D" } }
local links = { A = { "B", "C", "D" }, B = { "D" }, C = { "D" }, D = {} }
local costs = { A = { B = 1, C = 2, D = 9 }, B = { D = 4 }, C = { D = 1 } }
local graphCalls, neighborCalls, clockValue, costPerEdge = {}, {}, 0, 2
local adapter = {
    sameSquare = function(a, b) return a == b end,
    key = function(node) return node.id end,
    heuristic = function() return 0 end,
    neighbors = function(node)
        neighborCalls[node.id] = (neighborCalls[node.id] or 0) + 1
        local result = {}
        for _, id in ipairs(links[node.id]) do result[#result + 1] = nodes[id] end
        return result
    end,
    edge = function(a, b)
        local key = a.id .. b.id
        graphCalls[key] = (graphCalls[key] or 0) + 1
        clockValue = clockValue + costPerEdge
        return true, costs[a.id][b.id]
    end,
}
local options = { nodeBudget = 20, sliceBudgetMs = 3, clock = function() return clockValue end }
local job = P.new(nodes.A, nodes.D, options, adapter)
local status, path, reason, expanded, used = P.resume(job, 100)
check(status == "pending" and job.lastYieldReason == "deadline" and used == 1
    and job.pendingExpansion and job.pendingExpansion.index == 3 and clockValue == 4,
    "two expensive edges yield mid-node at deadline before third edge runs")
local slices = 1
while status == "pending" and slices < 30 do
    local before = clockValue
    status, path, reason, expanded, used = P.resume(job, 100)
    check(clockValue - before <= 4, "slice overshoot is bounded to one indivisible edge query")
    slices = slices + 1
end
check(status == "complete" and #path == 3 and path[2] == nodes.C and job.nodes.D.g == 3,
    "time-sliced A* preserves the optimal route through the last pending neighbors")
check(neighborCalls.A == 1 and graphCalls.AB == 1 and graphCalls.AC == 1 and graphCalls.AD == 1,
    "resuming a node does not repeat its native neighbor/edge calls")
costPerEdge = 0
local baseline = P.new(nodes.A, nodes.D, { nodeBudget = 20 }, adapter)
local baselineStatus, baselinePath = P.resume(baseline, 100)
check(baselineStatus == status and baseline.nodes.D.g == job.nodes.D.g
    and baselinePath[2] == path[2], "deadline and unrestricted searches produce the same optimum")
local keyedCalls = 0
local keyedAdapter = {
    sameSquare = adapter.sameSquare,
    key = function(node)
        keyedCalls = keyedCalls + 1
        return node.id
    end,
    heuristic = adapter.heuristic,
    neighbors = function(node)
        local result, keys = {}, {}
        for _, id in ipairs(links[node.id]) do
            result[#result + 1], keys[#keys + 1] = nodes[id], id
        end
        return result, keys
    end,
    edge = adapter.edge,
}
local keyedJob = P.new(nodes.A, nodes.D, { nodeBudget = 20 }, keyedAdapter)
local keyedStatus, keyedPath = P.resume(keyedJob, 100)
check(keyedStatus == "complete" and keyedPath[2] == nodes.C
        and keyedJob.nodes.D.g == 3 and keyedCalls == 2,
    "precomputed neighbor keys preserve the route without rereading square coordinates")
local budgetJob = P.new(nodes.A, nodes.D, { nodeBudget = 1, sliceBudgetMs = 1,
    clock = function() return clockValue end }, adapter)
costPerEdge = 2
status = P.resume(budgetJob, 1)
check(status == "pending" and budgetJob.pendingExpansion and budgetJob.expanded == 1,
    "deadline does not prematurely fail a partially expanded final-budget node")
for _ = 1, 8 do
    if status ~= "pending" then break end
    status = P.resume(budgetJob, 1)
end
check(status == "failed" and budgetJob.reason == "budget" and budgetJob.nodes.D ~= nil,
    "node-budget failure occurs only after every remaining neighbor was processed")
local staleClock = 0
local staleJob = P.new(nodes.A, nodes.D, { nodeBudget = 20 }, adapter)
for index = 1, 30 do
    P.heapPush(staleJob.open, { key = "A", f = -1, h = -1, seq = index })
end
local staleCount = #staleJob.open
status = P.resume(staleJob, 100, P.newSlice({ sliceBudgetMs = 3,
    clock = function() staleClock = staleClock + 1 return staleClock end }))
check(status == "pending" and staleJob.lastYieldReason == "deadline"
    and #staleJob.open >= staleCount - 3 and staleJob.expanded == 0,
    "lazy-deleted heap entries are time bounded even though they consume no node quota")
local correctedClock = 100
local correctedSlice = P.newSlice({ clock = function() return correctedClock end, sliceBudgetMs = 2 })
correctedClock = 90
check(P.sliceExpired(correctedSlice), "backward wall-clock adjustment yields instead of extending frame budget")

-- Production route wrapper: one deadline and one topology-read batch per slice,
-- including primary/alternative transition work. Actual clocks are not modified.
elapsed, edgeDelay, edgeCalls = 0, 0.6, 0
local savedBatch, batchCalls, insideBatch = SC.Topology.withReadBatch, 0, false
SC.Topology.withReadBatch = function(callback, ...)
    batchCalls, insideBatch = batchCalls + 1, true
    local values = { callback(...) }
    insideBatch = false
    return unpack(values, 1, 6)
end
local oldClassify = SC.Topology.classifyEdge
SC.Topology.classifyEdge = function(...)
    check(insideBatch, "all route edge reads stay inside the slice-local topology batch")
    return oldClassify(...)
end
local routeJob = N.beginPathSearch(square(0, 0), square(7, 0), { threats = {}, allies = {} }, {
    nodeBudget = 80, alternatives = true, sliceBudgetMs = 2, clock = function() return elapsed end,
})
status, slices = "pending", 0
local deadlineSeen = false
while status == "pending" and slices < 500 do
    local before = elapsed
    status, path = N.resumePathSearch(routeJob, 1000)
    check(elapsed - before < 2.61, "primary and alternative jobs cannot each replenish slice time")
    deadlineSeen = deadlineSeen or routeJob.lastYieldReason == "deadline"
    slices = slices + 1
end
check(status == "complete" and path[1] == square(0, 0) and path[#path] == square(7, 0)
    and slices > 1 and deadlineSeen and routeJob.attempt > 1,
    "production alternative-route job completes across bounded real-time slices")
check(type(routeJob.search.startKey) == "number"
        and type(routeJob.search.goalKey) == "number"
        and type(routeJob.startKey) == "string",
    "A* node keys are numeric while public route identities remain strings")
local penaltyKeyCount = 0
local numericPenaltyCount = 0
for key in pairs(routeJob.penalties) do
    check(type(key) == "number" or type(key) == "string"
            and string.find(key, "-", 1, true) ~= nil,
        "alternative-route penalties use numeric map keys or out-of-bounds fallbacks: "
            .. tostring(key))
    if type(key) == "number" then numericPenaltyCount = numericPenaltyCount + 1 end
    penaltyKeyCount = penaltyKeyCount + 1
end
check(penaltyKeyCount > 0 and numericPenaltyCount > 0,
    "alternative-route penalties were populated with numeric map keys")
check(batchCalls == slices and not insideBatch, "each resumed route releases its topology read batch")
do
    -- Slices of one search keep what they read for five seconds at most.
    local U, realScope, scopes, at = SC.GameplayUtil, SC.Topology.newReadScope, 0, 50000
    local realNow = U.nowMs
    U.nowMs = function() return at end
    SC.Topology.newReadScope = function() scopes = scopes + 1 return realScope() end
    edgeDelay = 0
    local kept = N.beginPathSearch(square(0, 0), square(7, 0), { threats = {}, allies = {} }, { nodeBudget = 80 })
    N.resumePathSearch(kept, 1)
    at = at + 4999
    N.resumePathSearch(kept, 1)
    check(scopes == 1 and not kept.complete, "the next slice of a search uses the same reads")
    at = at + 1
    N.resumePathSearch(kept, 1)
    check(scopes == 2 and not kept.complete, "reads older than five seconds are read again")
    at = at - 500
    N.resumePathSearch(kept, 1)
    check(scopes == 3, "a clock that goes back does not keep old reads")
    local other = N.beginPathSearch(square(0, 0), square(7, 0), { threats = {}, allies = {} }, { nodeBudget = 80 })
    N.resumePathSearch(other, 1)
    check(scopes == 4, "another search never sees those reads")
    U.nowMs, SC.Topology.newReadScope = realNow, realScope
end
-- A search in one go and the bounded search share their reads the same way.
edgeDelay, batchCalls = 0, 0
local straight = N.findPath(square(0, 0), square(7, 0), { nodeBudget = 80 })
check(straight and straight[#straight] == square(7, 0) and batchCalls == 1 and not insideBatch,
    "a search in one go reads the squares once")
local boundedJob = N.beginBoundedPathSearch(square(0, 0), square(7, 0), { nodeBudget = 80 })
N.resumeBoundedPathSearch(boundedJob, 2)
N.resumeBoundedPathSearch(boundedJob, 2)
check(batchCalls == 3 and not insideBatch, "each bounded slice reads the squares once")
SC.Topology.withReadBatch, SC.Topology.classifyEdge = savedBatch, oldClassify
local baselineReport = N.evaluateRoutes(square(0, 0), square(7, 0),
    { threats = {}, allies = {} }, { nodeBudget = 80 })
check(routeJob.report.candidateCount == baselineReport.candidateCount
    and routeJob.report.selectedScore == baselineReport.selectedScore,
    "incremental scoring preserves synchronous route ranking and total cost")

-- Route completion must publish work already performed inside the sliced
-- evaluation. A long path with live threat/ally references used to multiply
-- native position reads per node, then rebuild danger/signature/vegetation once
-- more after the search returned complete.
local savedPosition, savedDistanceSq = U.position, U.distanceSq
local completionThreat = { x = 12.5, y = 0.5, z = 0 }
local completionAlly = { x = 4.5, y = 0.5, z = 0 }
local completionPlayer = { x = 2.5, y = 0.5, z = 0 }
local actorPositionReads, distanceCalls = 0, 0
U.position = function(value)
    if value == completionThreat or value == completionAlly or value == completionPlayer then
        actorPositionReads = actorPositionReads + 1
        elapsed = elapsed + 0.2
    end
    return savedPosition(value)
end
U.distanceSq = function(...)
    distanceCalls = distanceCalls + 1
    elapsed = elapsed + 0.2
    return savedDistanceSq(...)
end
local bushProperties = { has = function(_, name) return name == "canBeCut" end }
local bushSprite = { getProperties = function() return bushProperties end }
square(20, 0).objects = { { getSprite = function() return bushSprite end } }
local completionClassify = SC.Topology.classifyEdge
SC.Topology.classifyEdge = function(_, from, to)
    elapsed = elapsed + 0.45
    if to.y ~= 0 then return { traversable = false, reason = "test_corridor" } end
    return { traversable = true, cost = 1 }
end
elapsed = 0
local completionSnapshot = {
    threats = { { actor = completionThreat, visible = true } },
    allies = { { actor = completionAlly } },
    player = { actor = completionPlayer },
}
local completionJob = N.beginPathSearch(square(0, 0), square(30, 0),
    completionSnapshot, { nodeBudget = 180, sliceBudgetMs = 2,
        clock = function() return elapsed end })
local capturedReads = actorPositionReads
local completionStatus, completionPath, completionSlices = "pending", nil, 0
while completionStatus == "pending" and completionSlices < 500 do
    local before = elapsed
    completionStatus, completionPath = N.resumePathSearch(completionJob, 1000)
    check(elapsed - before <= 2.5,
        "completion scoring cannot append an unsliced native-call tail")
    completionSlices = completionSlices + 1
end
local selected = completionJob.report and completionJob.report.routes[1]
check(completionStatus == "complete" and completionPath[#completionPath] == square(30, 0)
        and completionSlices > 1,
    "advancing-clock route completes through bounded search/evaluation slices")
check(capturedReads == 0 and actorPositionReads == 3 and distanceCalls == 0,
    "threat, ally, and player coordinates are captured once inside slices, not at construction or per node")
check(completionJob.report.selectedDanger == selected.danger
        and completionJob.report.selectedSignature == selected.signature
        and completionJob.report.selectedEmergencyVegetation == true
        and selected.emergencyVegetation == true
        and selected.signature == "0:0:0>1:0:0>2:0:0>3:0:0>4:0:0>5:0:0>6:0:0>7:0:0>8:0:0>9:0:0>10:0:0>11:0:0>12:0:0>13:0:0>14:0:0>15:0:0>16:0:0>17:0:0>18:0:0>19:0:0>20:0:0>21:0:0>22:0:0>23:0:0>24:0:0>25:0:0>26:0:0>27:0:0>28:0:0>29:0:0>30:0:0",
    "selected danger, signature, and vegetation evidence are carried from sliced evaluation")
U.position, U.distanceSq = savedPosition, savedDistanceSq
SC.Topology.classifyEdge = completionClassify
square(20, 0).objects = {}

-- Indoor emergency movement already owns a strictly validated, ranked local
-- escape from Senses. It must not run the synchronous 160-node outdoor search
-- before returning that square.
local retreatEdgeCalls = 0
local retreatClassify = SC.Topology.classifyEdge
SC.Topology.classifyEdge = function(...)
    retreatEdgeCalls = retreatEdgeCalls + 1
    return retreatClassify(...)
end
local localEscape = square(1, 0)
local retreatTarget, retreatPlan = N.retreatTarget(actor, {
    time = 9000,
    escapeSquares = { { square = localEscape, danger = 0, distance = 1,
        traversalCost = 1, outdoors = false } },
})
check(retreatTarget == localEscape and retreatPlan.source == "validated_local_escape"
        and retreatPlan.validated == true and retreatEdgeCalls == 0,
    "indoor retreat returns the validated local escape without synchronous egress search")
SC.Topology.classifyEdge = retreatClassify

-- More than sixteen dynamic portals may cap recurring cache validation, but
-- must never truncate the reachable escape flood-fill itself.
local portalObjects = {}
local portalClassify = SC.Topology.classifyEdge
SC.Topology.classifyEdge = function(_, from, to)
    local key = tostring(from.x) .. ":" .. tostring(from.y) .. ">"
        .. tostring(to.x) .. ":" .. tostring(to.y)
    portalObjects[key] = portalObjects[key] or {}
    return { traversable = true, cost = 1, affordance = "door",
        object = portalObjects[key], requiresNative = true }
end
local manyPortalJob = SC.Topology.newEscapeSearch(actor, square(0, 0), {
    radius = 10, nodeBudget = 40, exitLimit = 40,
})
local reachable, _, manyPortalMeta = SC.Topology.resumeEscapeSearch(manyPortalJob, 500)
check(manyPortalMeta.complete == true and #reachable == 39
        and #manyPortalJob.portals == 16
        and manyPortalMeta.portalValidationTruncated == true,
    "the seventeenth portal caps validation metadata without truncating escape reachability")
SC.Topology.classifyEdge = portalClassify

-- 0.25.5 playtest, dense forest: one companion replanned the same square
-- twenty-four times and never moved on. Any motion over a fifth of a tile
-- zeroed the recovery attempt ladder, and collision jitter inside a thicket is
-- motion, so recovery restarted at its first step forever and never reached
-- the lateral-clearance or terminal steps that exist for exactly this.
do
    local anchored = { stuckAttempts = 2,
        recoveryAnchorX = 10, recoveryAnchorY = 10, recoveryAnchorZ = 0 }
    check(N._recoveryAnchorClearedForTests(anchored, 10.3, 10.2, 0) == false,
        "collision jitter inside the anchor radius is not progress")
    check(N._recoveryAnchorClearedForTests(anchored, 12.5, 10, 0) == true,
        "leaving the anchor radius is progress")
    check(N._recoveryAnchorClearedForTests(anchored, 10, 10, 1) == true,
        "a different floor is always progress")
    check(N._recoveryAnchorClearedForTests({}, 10, 10, 0) == true,
        "an unanchored state is never held back")

    local savedX, savedY = actor.x, actor.y
    local jitter = { stuckAttempts = 2,
        recoveryAnchorX = 10, recoveryAnchorY = 10, recoveryAnchorZ = 0 }
    actor.x, actor.y = 10.3, 10.2
    check(N._resetRecoveryLadder(actor, jitter, true) == false
            and jitter.stuckAttempts == 2 and jitter.recoveryAnchorX == 10,
        "a goal change raised while the companion is still stuck keeps its ladder")
    actor.x, actor.y = 12.5, 10
    check(N._resetRecoveryLadder(actor, jitter, true) == true
            and jitter.stuckAttempts == 0 and jitter.recoveryAnchorX == nil,
        "the ladder clears once the companion has actually got away")
    local arrival = { stuckAttempts = 3,
        recoveryAnchorX = 10, recoveryAnchorY = 10, recoveryAnchorZ = 0 }
    actor.x, actor.y = 10.1, 10.1
    check(N._resetRecoveryLadder(actor, arrival) == true and arrival.stuckAttempts == 0
            and arrival.recoveryAnchorX == nil,
        "an ungated reset -- arrival, or a genuinely new episode -- clears the ladder")

    -- The reset the playtest actually hit: ordinary motion bookkeeping.
    local shuffling = { stuckAttempts = 2, lastX = 10, lastY = 10, lastZ = 0,
        recoveryAnchorX = 10, recoveryAnchorY = 10, recoveryAnchorZ = 0 }
    actor.x, actor.y = 10.3, 10.2
    check(N._updateProgressForTests(actor, shuffling, 1000) == true
            and shuffling.stuckAttempts == 2,
        "shuffling on the spot registers as motion without crediting the recovery ladder")
    actor.x, actor.y = 13, 10
    check(N._updateProgressForTests(actor, shuffling, 1100) == true
            and shuffling.stuckAttempts == 0 and shuffling.recoveryAnchorX == nil,
        "walking clear of the anchor credits the ladder as it always did")

    actor.x, actor.y = 10.3, 10.2
    local delayed = {}
    check(N._directRouteNoNetMotionForTests(actor, delayed, 6900, 5000) == false,
        "waiting for a route has no direct movement to watch")
    delayed.path = { square(10, 10), square(9, 10) }
    delayed.lastDirectMotionCommandAt = 25484
    actor.x, actor.y = 10.5, 10.28
    check(N._directRouteNoNetMotionForTests(actor, delayed, 25588, 5000) == false,
        "18 seconds of search cannot turn 104 ms of steering into a stall")

    -- Renewed commands without net motion still reach the existing recovery
    -- ladder, even if heading bookkeeping keeps crediting small shuffles.
    local direct = { path = delayed.path }
    local dispatch = N._noteDirectMotionCommand
    actor.x, actor.y = 10.3, 10.2
    dispatch(direct, 2000, true, "moving")
    check(N._directRouteNoNetMotionForTests(actor, direct, 2000, 5000) == false,
        "direct-route net-motion timer starts with accepted steering")
    actor.x, actor.y = 10.49, 10.21
    for pulse = 2250, 7000, 250 do dispatch(direct, pulse, true, "moving") end
    check(N._directRouteNoNetMotionForTests(actor, direct, 7000, 5000) == true,
        "five seconds of accepted commands and confined jitter is a direct-route stall")
    dispatch(direct, 7001, true, "path_started")
    check(N._directRouteNoNetMotionForTests(actor, direct, 7001, 5000) == true,
        "a native provider path acknowledgement still exposes direct-route no-motion")
    check(N.stalledLocalStep(square(10, 2), square(18, 6), square(18, 6))
            == square(11, 3)
            and N.stalledLocalStep(square(10, 2), square(9, 2), square(18, 6))
                == square(9, 2)
            and N.stalledLocalStep(square(10, 2), square(10, 2), square(18, 6))
                == square(11, 3),
        "whole-goal and failed recovery attempts identify the physical local edge")
    direct.directStallNativeGoalKey = "12:5:0"
    direct.directStallNativeUntil = 9000
    check(N._directStallNeedsNativeEdgeForTests(direct, square(12, 5), 7001) == true
            and N._directStallNeedsNativeEdgeForTests(direct, square(13, 5), 7001) == false
            and N._directStallNeedsNativeEdgeForTests(direct, square(12, 5), 9001) == false,
        "a stalled direct route grants a bounded native edge only for its original goal")
    direct.directStallNativeEdgeKey = "10:2:0>11:3:0"
    check(N._directStallNeedsNativeEdgeForTests(direct, square(12, 5), 7001,
            square(10, 2), square(11, 3)) == true
            and N._directStallNeedsNativeEdgeForTests(direct, square(12, 5), 7001,
                square(10, 2), square(11, 2)) == false,
        "the engine fallback is limited to the physically stalled edge")
    dispatch(direct, 7100, true, "turning_for_movement")
    check(direct.lastDirectMotionCommandAt == nil and direct.directMotionAnchorAt == nil,
        "a turn-only acknowledgement ends the steering episode")
    dispatch(direct, 7200, true, "moving")
    N._directRouteNoNetMotionForTests(actor, direct, 7250, 5000)
    dispatch(direct, 12800, true, "moving")
    check(N._directRouteNoNetMotionForTests(actor, direct, 12900, 5000) == false
            and direct.directMotionAnchorAt == 12800,
        "a fresh command after a dispatch gap cannot inherit old steering time")
    dispatch(direct, 13000, true, "activity_continues:loot_container")
    check(direct.lastDirectMotionCommandAt == nil,
        "an activity acknowledgement cannot renew steering")

    dispatch(direct, 13100, true, "moving")
    N._directRouteNoNetMotionForTests(actor, direct, 13100, 5000)
    actor.x, actor.y = 11.1, 10.2
    dispatch(direct, 13200, true, "moving")
    check(N._directRouteNoNetMotionForTests(actor, direct, 13200, 5000) == false
            and direct.directMotionAnchorAt == 13200,
        "leaving the tile resets the direct-route stall anchor")
    check(N._directRouteNoNetMotionForTests(actor, direct, 14000, 5000) == false
            and direct.lastDirectMotionCommandAt == nil,
        "an old movement command cannot trigger direct-route recovery")
    actor.x, actor.y = savedX, savedY
end

-- A base worker at a corner used to report the same no-motion recovery every
-- twelve seconds. The generic unknown edge lasted half a second, so the next
-- route selected the identical edge. The physical stall must survive long
-- enough to route around it, including when the last attempt was a whole-goal
-- native fallback rather than an adjacent step.
do
    local savedStop = U.stop
    U.stop = function() return true end
    actor.x, actor.y = 10.3, 2.2
    local corner = {
        path = { square(10, 2), square(11, 3) },
        blockedEdges = {}, blockedSquares = {}, routeMemory = {},
        lastAttemptFrom = square(10, 2), lastAttemptTo = square(18, 6),
        lastDirectMotionCommandAt = 7000,
        directMotionAnchorX = 10.3, directMotionAnchorY = 2.2,
        directMotionAnchorZ = 0, directMotionAnchorAt = 1000,
        lastProgressAt = 7000,
    }
    local handled, accepted = N._recoverFromStuckForTests(actor, corner,
        square(18, 6), "walk", { action = "move_to_base_storage" }, 7000)
    check(handled and accepted and corner.blockedEdges["10:2:0>11:3:0"] == nil
            and corner.directStallNativeTriedEdges["10:2:0>11:3:0"] == 7000
            and corner.directStallNativeGoalKey == "18:6:0"
            and corner.blockedEdges["10:2:0>18:6:0"] == nil,
        "first physical stall gives the native pathfinder one local edge attempt")
    corner.path = { square(10, 2), square(11, 3) }
    corner.lastAttemptFrom, corner.lastAttemptTo = square(10, 2), square(18, 6)
    corner.lastDirectMotionCommandAt = 14000
    corner.directMotionAnchorX, corner.directMotionAnchorY = 10.3, 2.2
    corner.directMotionAnchorAt, corner.lastProgressAt = 8000, 14000
    N._recoverFromStuckForTests(actor, corner, square(18, 6), "walk",
        { action = "move_to_base_storage" }, 14000)
    check(corner.blockedEdges["10:2:0>11:3:0"] ~= nil
            and corner.blockedEdges["10:2:0>18:6:0"] == nil,
        "repeated physical stall remembers its local corner edge")
    check(N._edgeBlacklistEntryForTests(corner.blockedEdges, square(10, 2),
            square(11, 3), 25000, actor, corner.blockedEdgeCount, corner) ~= nil,
        "a corner stall stays avoided across repeated base-work decisions")
    local around = N.findPath(square(10, 2), square(18, 6), {
        actor = actor, blockedEdges = corner.blockedEdges,
        blockedSquares = corner.blockedSquares, routeMemory = corner.routeMemory,
        nodeBudget = 300, now = 8000,
    })
    check(type(around) == "table" and #around > 1
            and around[2] ~= square(11, 3),
        "the next route takes a different first step around the stalled corner")
    check(N._edgeBlacklistEntryForTests(corner.blockedEdges, square(10, 2),
            square(11, 3), 135001, actor, corner.blockedEdgeCount, corner) == nil,
        "the physical-stall detour expires so a changed scene can be retried")
    U.stop = savedStop
    actor.x, actor.y = 0.5, 0.5
end

-- The same playtest stood still before taking its first step in woodland. The
-- route search asks whether a square holds a tree for every neighbour of every
-- expanded node, and each of those asks again for its own eight-square
-- clearance, so one slice re-read the same squares dozens of times and spent
-- its whole 2 ms budget doing it.
do
    local fromSquare, toSquare = square(90, 2), square(91, 2)
    local memory = { blockedEdges = {}, blockedSquares = {}, routeMemory = {},
        blockedEdgeCount = 0, blockedSquareCount = 0, routeMemoryCount = 0 }
    local originalKey, keyBuilds = U.squareKey, 0
    U.squareKey = function(value)
        keyBuilds = keyBuilds + 1
        return originalKey(value)
    end
    check(N._edgeBlacklistEntryForTests(memory.blockedEdges,
            fromSquare, toSquare, 1000, actor, memory.blockedEdgeCount, memory) == nil,
        "an empty edge blacklist has no entry")
    check(N._squareBlacklistEntryForTests(memory.blockedSquares,
            toSquare, 1000, memory.blockedSquareCount, memory) == nil,
        "an empty square blacklist has no entry")
    local penalty, familiarity = N._routeMemoryAdjustmentForTests(
        memory.routeMemory, fromSquare, toSquare, 1000,
        memory.routeMemoryCount, memory)
    check(penalty == 0 and familiarity == 0 and keyBuilds == 0,
        "empty navigation memories build no square or edge keys")
    local owned = N._stateForTests(actor)
    local passable = N._passableEdgeForTests(fromSquare, toSquare, 1, {
        actor = actor, blockedEdges = owned.blockedEdges,
        blockedSquares = owned.blockedSquares, routeMemory = owned.routeMemory,
        allowOccupiedGoal = true, now = 1000,
    })
    check(passable == true and keyBuilds == 0,
        "the production edge adapter passes its empty-memory counts")
    U.squareKey = originalKey

    N._blacklistEdgeForTests(owned, fromSquare, toSquare,
        "unknown", nil, 1000, "unknown", "low", 50)
    local admitted, _, reason = N._passableEdgeForTests(fromSquare, toSquare, 1, {
        actor = actor, blockedEdges = owned.blockedEdges,
        blockedSquares = owned.blockedSquares, routeMemory = owned.routeMemory,
        allowOccupiedGoal = true, now = 1020,
    })
    check(admitted == false and string.find(tostring(reason), "blacklisted", 1, true),
        "the production edge adapter still rejects a remembered blocker")
    N._edgeBlacklistEntryForTests(owned.blockedEdges,
        fromSquare, toSquare, 1051, actor, owned.blockedEdgeCount, owned)

    N._blacklistEdgeForTests(memory, fromSquare, toSquare, "unknown", nil,
        1000, "unknown", "low", 50)
    check(memory.blockedEdgeCount == 1
            and N._edgeBlacklistEntryForTests(memory.blockedEdges,
                fromSquare, toSquare, 1020, actor,
                memory.blockedEdgeCount, memory) ~= nil,
        "adding one blocked edge opens its keyed lookup")
    check(N._edgeBlacklistEntryForTests(memory.blockedEdges,
            fromSquare, toSquare, 1051, actor,
            memory.blockedEdgeCount, memory) == nil
            and memory.blockedEdgeCount == 0,
        "expiry closes the edge lookup gate")
    N._blacklistSquareForTests(memory, toSquare, "unknown", nil,
        1000, "unknown", "low")
    check(memory.blockedSquareCount == 1
            and N._squareBlacklistEntryForTests(memory.blockedSquares,
                toSquare, 1020, memory.blockedSquareCount, memory) ~= nil,
        "adding one blocked square opens its keyed lookup")
    check(N._squareBlacklistEntryForTests(memory.blockedSquares,
            toSquare, 100000, memory.blockedSquareCount, memory) == nil
            and memory.blockedSquareCount == 0,
        "expiry closes the square lookup gate")
    local previousX, previousY = actor.x, actor.y
    actor.x, actor.y = toSquare.x + 0.5, toSquare.y + 0.5
    N._blacklistSquareForTests(memory, toSquare, "player_crowd", actor,
        1000, "dynamic_square", "high", 30000)
    check(N._squareBlacklistEntryForTests(memory.blockedSquares,
            toSquare, 6000, memory.blockedSquareCount, memory) ~= nil,
        "an occupied player tile remains excluded while a detour search runs")
    actor.x, actor.y = toSquare.x + 1.5, toSquare.y + 0.5
    check(N._squareBlacklistEntryForTests(memory.blockedSquares,
            toSquare, 6001, memory.blockedSquareCount, memory) == nil
            and memory.blockedSquareCount == 0,
        "the route reopens immediately when the player leaves the tile")
    actor.x, actor.y = toSquare.x + 0.5, toSquare.y + 0.5
    local companionBefore = U.isCompanion
    U.isCompanion = function(value) return value == actor end
    check(N.rememberCrowdedSquare(memory, actor, toSquare, 7000)
            and memory.blockedSquares[U.squareKey(toSquare)].type == "companion_crowd"
            and N._squareBlacklistEntryForTests(memory.blockedSquares,
                toSquare, 9000, memory.blockedSquareCount, memory) ~= nil,
        "a companion occupying a doorway is excluded during the detour search")
    actor.x = toSquare.x + 1.5
    check(N._squareBlacklistEntryForTests(memory.blockedSquares,
            toSquare, 9001, memory.blockedSquareCount, memory) == nil,
        "the doorway reopens when the companion moves away")
    U.isCompanion = companionBefore
    actor.x, actor.y = previousX, previousY
    N._rememberRouteEdgeForTests(memory, fromSquare, toSquare,
        true, "open", nil, 1000)
    penalty, familiarity = N._routeMemoryAdjustmentForTests(
        memory.routeMemory, fromSquare, toSquare, 1020,
        memory.routeMemoryCount, memory)
    check(memory.routeMemoryCount == 1 and penalty == 0 and familiarity > 0,
        "one remembered route opens its keyed lookup")
    N._routeMemoryAdjustmentForTests(memory.routeMemory,
        fromSquare, toSquare, 100000, memory.routeMemoryCount, memory)
    check(memory.routeMemoryCount == 0,
        "expiry closes the route-memory lookup gate")
end

do
    local probes = 0
    local wooded = square(20, 3)
    function wooded:HasTree() probes = probes + 1 return true end
    SC.Topology.withReadBatch(function()
        check(SC.Topology.squareHasTree(wooded) == true, "a wooded square reads as a tree")
        SC.Topology.squareHasTree(wooded)
        SC.Topology.squareHasTree(wooded)
    end)
    check(probes == 1,
        "one tree read per square per search slice, not one per edge: probes=" .. tostring(probes))
    local batched = probes
    SC.Topology.squareHasTree(wooded)
    SC.Topology.squareHasTree(wooded)
    check(probes == batched + 2,
        "outside a batch every tree read still reaches the world: probes=" .. tostring(probes))

    local clearanceProbes = 0
    local centre, neighbour = square(40, 3), square(41, 3)
    function neighbour:HasTree() clearanceProbes = clearanceProbes + 1 return true end
    local oldClock = SC.GameplayUtil.nowMs
    local oldCacheGet, oldCachePut = SC.Performance.cacheGet, SC.Performance.cachePut
    local now = 100000
    SC.GameplayUtil.nowMs = function() return now end
    SC.Performance.cacheGet = function() error("clearance used the shared cache") end
    SC.Performance.cachePut = function() error("clearance used the shared cache") end
    local first = N._treeClearanceCostForTests(centre)
    local second = N._treeClearanceCostForTests(centre)
    check(first > 0 and second == first and clearanceProbes == 1,
        "neighbouring-tree clearance is computed once in the dedicated cache: probes="
            .. tostring(clearanceProbes) .. " cost=" .. tostring(first))
    local vehicleProbes = 0
    local vehicleCentre, vehicleNeighbour = square(50, 3), square(51, 3)
    function vehicleNeighbour:getVehicleContainer()
        vehicleProbes = vehicleProbes + 1
        return { id = "clearance-vehicle" }
    end
    local vehicleFirst = N._vehicleClearanceCostForTests(vehicleCentre)
    local vehicleSecond = N._vehicleClearanceCostForTests(vehicleCentre)
    check(vehicleFirst > 0 and vehicleSecond == vehicleFirst and vehicleProbes == 1,
        "vehicle clearance also reuses the dedicated square facts")
    now = now + 501
    function neighbour:HasTree() clearanceProbes = clearanceProbes + 1 return false end
    function vehicleNeighbour:getVehicleContainer()
        vehicleProbes = vehicleProbes + 1
        return nil
    end
    check(N._treeClearanceCostForTests(centre) == 0 and clearanceProbes == 2,
        "expired tree clearance reads changed world state")
    check(N._vehicleClearanceCostForTests(vehicleCentre) == 0
            and vehicleProbes == 2,
        "expired vehicle clearance reads changed world state")
    -- Two outdoor seats can leave the neighbouring square open to the grid
    -- while a diagonal clips their collision footprint in the live save.
    local oldOccupying = U.squareOccupyingObject
    U.squareOccupyingObject = function(candidate)
        if candidate and candidate.y == 2
            and (candidate.x == 69 or candidate.x == 70) then
            return { kind = "outdoor_seat" }
        end
        return oldOccupying(candidate)
    end
    local seatRoute = N.findPath(square(70, 3), square(69, 4), {
        actor = actor, nodeBudget = 100, now = now,
    })
    check(type(seatRoute) == "table" and seatRoute[2] == square(70, 4),
        "a route next to outdoor seating takes the clear cardinal step")
    check(N._continuousFollowVectorForTests(actor,
            { path = seatRoute, pathIndex = 2 }, square(70, 3),
            { continuousApproach = true }) == nil,
        "continuous approach keeps the selected cardinal corner by furniture")
    U.squareOccupyingObject = oldOccupying
    check(N._clearanceKey(1, 2, -1) ~= N._clearanceKey(1, 2, 0)
            and N._clearanceKey(1, 2, 0) ~= N._clearanceKey(2, 1, 0)
            and type(N._clearanceKey(-1, 2, 0)) == "string",
        "numeric clearance keys preserve floors and fall back outside map bounds")
    for index = 1, 2100 do
        N._clearanceEntry(index + 1000, 7, 0, now, 500)
    end
    local retained = 0
    for _ in pairs(N._clearance.facts) do retained = retained + 1 end
    check(retained <= N._clearance.limit,
        "the clearance ring bounds its retained square facts")
    SC.GameplayUtil.nowMs = oldClock
    SC.Performance.cacheGet, SC.Performance.cachePut = oldCacheGet, oldCachePut
end

-- A cross-floor goal is handed to the engine whole, so when it comes back with
-- nothing the blocker record could not say whether the handoff had even been
-- attempted -- the 21 September playtest shows companions idle upstairs with
-- no native path and nothing on their own floor to classify. The record now
-- carries which route the request took, what the engine did with its lease,
-- and where the companion was ultimately trying to get to.
do
    local upstairsGoal = { x = 6, y = 0, z = 1 }
    local fallback = {}
    N.noteMultiLevelFailure(fallback, upstairsGoal)
    local first, changed = N._stairFallbackGoalForTests(actor, fallback,
        upstairsGoal, 1000)
    check(first == upstairsGoal and not changed,
        "one native cross-floor failure still permits the engine's direct route")
    local originalStage = N.stairTransitionTarget
    N.stairTransitionTarget = function(plan)
        plan.descent = { key = "stair-a" }
        return { x = 2, y = 0, z = 0 }
    end
    N.noteMultiLevelFailure(fallback, upstairsGoal)
    local staged, adjusted = N._stairFallbackGoalForTests(actor, fallback,
        upstairsGoal, 1200)
    N.stairTransitionTarget = originalStage
    check(staged == square(2, 0) and adjusted and fallback.stairTransition
            and fallback.stairTransition.descent.key == "stair-a",
        "repeated cross-floor failures stage a verified same-floor stair entry")
end

-- The stair fallback follows the same rules as Navigation itself. Each case
-- below reproduces a follower stalled by the survey that was meant to help it.
do
    local T = SC.StairTransition
    local savedX, savedY, savedZ = actor.x, actor.y, actor.z
    local savedHasStairs = SC.Topology.squareHasStairs
    SC.Topology.squareHasStairs = function() return false end
    local function ascent(key)
        local exit, landing = { x = 10, y = 0, z = 0 }, { x = 14, y = 0, z = 1 }
        return { key = key, lowerZ = 0, fromZ = 0, toZ = 1, exit = exit,
            landing = landing, approach = exit, crossing = landing }
    end

    -- Navigation arrives within its radius of a tile's centre. A follower
    -- stopped half a tile east of the stair approach is more than a tile
    -- from that tile's corner, and used to be re-sent to the same tile.
    local upstairs = { x = 20, y = 0, z = 1 }
    for _, arrival in ipairs({ { 11.0, 0.5 }, { 10.5, 1.05 }, { 11.5, 0.5 } }) do
        local plan = { descent = ascent("east") }
        actor.x, actor.y, actor.z = arrival[1], arrival[2], 0
        local staged = T.target(plan, actor, upstairs, 1000)
        check(staged == plan.descent.crossing and plan.descent.approachReached == true,
            "a follower Navigation considers arrived at the stair approach starts the climb from "
                .. tostring(arrival[1]) .. "," .. tostring(arrival[2]))
    end
    local distant = { descent = ascent("east") }
    actor.x, actor.y = 13.0, 0.5
    check(T.target(distant, actor, upstairs, 1000) == distant.descent.approach,
        "a follower still walking toward the stair keeps its approach")

    -- Descending reports the lower floor from the first step down. The
    -- native crossing must keep the companion until it has left the slope.
    local exit, top = { x = 10, y = 0, z = 0 }, { x = 14, y = 0, z = 1 }
    local descending = {
        multiLevelFailureCount = 2, multiLevelFailedGoal = { x = 2, y = 0, z = 0 },
        stairTransition = { descent = { key = "down", lowerZ = 0, fromZ = 1, toZ = 0,
            exit = exit, landing = top, approach = top, crossing = exit,
            approachReached = true } },
    }
    local downstairs = square(2, 0)
    actor.x, actor.y, actor.z = 12.5, 0.5, 0.9
    local onSlope, slopeAdjusted, slopeReason =
        N._stairFallbackGoalForTests(actor, descending, downstairs, 2000)
    check(onSlope == square(10, 0) and slopeAdjusted and slopeReason == "stair_fallback"
            and descending.stairTransition ~= nil,
        "a companion halfway down the stairs keeps the native crossing: "
            .. tostring(onSlope and U.squareKey(onSlope)))
    actor.x, actor.z = 10.5, 0
    local settled, settledAdjusted =
        N._stairFallbackGoalForTests(actor, descending, downstairs, 2100)
    check(settled == downstairs and not settledAdjusted
            and descending.stairTransition == nil,
        "the original goal returns once the companion stands on the goal floor")
    local ascending = { multiLevelFailureCount = 2,
        multiLevelFailedGoal = { x = 20, y = 0, z = 1 },
        stairTransition = { descent = ascent("up") } }
    ascending.stairTransition.descent.approachReached = true
    actor.x, actor.z = 12.5, 0.6
    local upperGoal = { x = 20, y = 0, z = 1 }
    local climbing, climbingAdjusted = N._stairFallbackGoalForTests(
        actor, ascending, upperGoal, 2150)
    check(climbing == square(14, 0, 1) and climbingAdjusted,
        "ascending keeps the landing as its goal while on the slope")
    actor.z = 1
    local beforeLanding = N._stairFallbackGoalForTests(
        actor, ascending, upperGoal, 2160)
    check(beforeLanding == square(14, 0, 1)
            and ascending.stairTransition.descent ~= nil,
        "standing height alone does not redirect a climber before the landing")
    actor.x = 14.5
    local reachedLanding, landingAdjusted = N._stairFallbackGoalForTests(
        actor, ascending, upperGoal, 2170)
    check(reachedLanding == upperGoal and not landingAdjusted,
        "the upstairs task resumes from the solid landing")
    local arrivalLease = { targets = { square(14, 0, 1) },
        affordance = "multi_level", arrivalDistance = 0.6 }
    actor.z = 0.9
    check(N._nativeLeaseArrivalForTests(actor, arrivalLease) == nil,
        "the native path is not stopped inside the vertical arrival radius")
    actor.z = 1
    check(N._nativeLeaseArrivalForTests(actor, arrivalLease) == square(14, 0, 1),
        "the native path may finish after reaching the upstairs landing")
    local upper = { descent = { key = "upper", lowerZ = 1, fromZ = 2, toZ = 1,
        exit = { x = 10, y = 0, z = 1 }, landing = { x = 14, y = 0, z = 2 },
        approach = { x = 14, y = 0, z = 2 }, crossing = { x = 10, y = 0, z = 1 },
        approachReached = true } }
    actor.x, actor.z = 12.5, 1.5
    local upperCrossing = upper.descent.crossing
    check(T.target(upper, actor, { x = 2, y = 0, z = 0 }, 2200) == upperCrossing
            and upper.descent ~= nil,
        "an intermediate storey does not start the next flight from the slope")

    -- A stair behind a wall or a locked door never fails the cross-floor
    -- route, because the follower never reaches it. The approach itself has
    -- to stop closing for twenty seconds of trying before the stair is dropped.
    local function walledState(key)
        return { multiLevelFailureCount = 2,
            multiLevelFailedGoal = { x = 20, y = 0, z = 1 },
            stairTransition = { descent = ascent(key) } }
    end
    actor.x, actor.y, actor.z = 0.5, 0.5, 0
    local walled = walledState("walled")
    local startedAt, rejectedAt = 10000, nil
    for call = 0, 60 do
        local now = startedAt + call * 500
        local goal, _, reason = N._stairFallbackGoalForTests(actor, walled, upstairs, now)
        if goal == nil then
            rejectedAt = now
            check(reason == "planning", "a dropped stair returns to the survey")
            break
        end
        check(goal == square(10, 0), "the walled stair is approached until it is dropped")
    end
    check(rejectedAt ~= nil and rejectedAt - startedAt >= 20000
            and walled.stairTransition.descent == nil
            and walled.stairTransition.descentRejected.walled == true,
        "an unreachable stair approach is rejected after twenty seconds without progress: "
            .. tostring(rejectedAt and rejectedAt - startedAt))
    local paused = walledState("paused")
    N._stairFallbackGoalForTests(actor, paused, upstairs, 50000)
    for step = 1, 9 do
        N._stairFallbackGoalForTests(actor, paused, upstairs, 50000 + step * 500)
    end
    N._stairFallbackGoalForTests(actor, paused, upstairs, 120000)
    check(paused.stairTransition.descent ~= nil
            and paused.stairTransition.descentRejected == nil,
        "a minute spent in combat or a hold is not charged against the stair")
    local walking = walledState("walking")
    for step = 0, 30 do
        actor.x = 0.5 + step * 0.3
        N._stairFallbackGoalForTests(actor, walking, upstairs, 60000 + step * 1000)
    end
    check(walking.stairTransition.descent ~= nil
            and walking.stairTransition.descentRejected == nil,
        "a slow but steady approach keeps its stair")

    -- With no stair in reach, the completed empty survey stands for this
    -- spot. Each fresh survey holds an ordinary request for about forty calls.
    local empty = {}
    actor.x, actor.y, actor.z = 50.5, 0.5, 0
    local calls, point, reason = 0, nil, nil
    repeat
        calls = calls + 1
        point, reason = T.target(empty, actor, upstairs, 20000 + calls)
    until reason ~= "planning" or calls > 100
    check(point == upstairs and calls <= 41,
        "the first survey completes without a stair: calls=" .. tostring(calls))
    local surveyed = 20000 + calls
    local again, againReason = T.target(empty, actor, upstairs, surveyed + 3500)
    check(again == upstairs and againReason == nil,
        "an empty survey is not repeated every three seconds at the same spot")
    actor.x = 52.5
    local nearby, nearbyReason = T.target(empty, actor, upstairs, surveyed + 13000)
    check(nearby == upstairs and nearbyReason == nil,
        "a couple of tiles from the empty survey still uses it")
    actor.x = 56.5
    local _, movedReason = T.target(empty, actor, upstairs, surveyed + 16000)
    check(movedReason == "planning", "a companion that has moved on surveys the new area")
    actor.x = 50.5
    local _, expiredReason = T.target(empty, actor, upstairs, surveyed + 31000)
    check(expiredReason == "planning", "an empty survey expires after thirty seconds")

    -- An escape or a rush to another floor cannot wait for those calls.
    local fleeing = { multiLevelFailureCount = 2,
        multiLevelFailedGoal = { x = 20, y = 0, z = 1 } }
    local fleeGoal, fleeAdjusted = N._stairFallbackGoalForTests(actor, fleeing,
        upstairs, 40000, { action = "flee", urgent = true })
    check(fleeGoal == upstairs and not fleeAdjusted
            and fleeing.stairTransition.descentScan ~= nil,
        "an urgent request keeps moving while its survey advances")
    local calm = { multiLevelFailureCount = 2,
        multiLevelFailedGoal = { x = 20, y = 0, z = 1 } }
    local calmGoal, _, calmReason = N._stairFallbackGoalForTests(actor, calm,
        upstairs, 40000, { action = "follow_formation" })
    check(calmGoal == nil and calmReason == "planning",
        "an ordinary follow request still waits for the survey")

    SC.Topology.squareHasStairs = savedHasStairs
    actor.x, actor.y, actor.z = savedX, savedY, savedZ
end
do
    local captured
    local realDiagnostic = U.diagnostic
    U.diagnostic = function(subsystem, _, message)
        if subsystem == "navigation-blocker" then captured = message end
    end
    local goal = square(6, 0)
    local handedOff = {
        pathReason = "native_multi_level", goalSquare = goal,
        lastMovementReason = "native_path_failed",
        blockedEdges = {}, blockedSquares = {}, routeMemory = {},
        lastAttemptFrom = square(0, 0), lastAttemptTo = square(1, 0),
        nativeLease = {
            reason = "native_multi_level", affordance = "multi_level",
            startedAt = 500, expires = 900,
            fromSquare = square(0, 0), toSquare = goal,
        },
    }
    N._recordBlockerForTests(actor, handedOff, "unknown", nil, square(1, 0),
        nil, "stop_and_replan", 1500)
    local handedOffMessage = captured
    captured = nil
    local ordinary = {
        blockedEdges = {}, blockedSquares = {}, routeMemory = {},
        lastAttemptFrom = square(0, 0), lastAttemptTo = square(1, 0),
    }
    N._recordBlockerForTests(actor, ordinary, "unknown", nil, square(1, 0),
        nil, "stop_and_replan", 1500)
    local ordinaryMessage = captured
    U.diagnostic = realDiagnostic

    check(handedOffMessage ~= nil
            and string.find(handedOffMessage, "route=native_multi_level", 1, true) ~= nil,
        "a blocker record names the route the request took: " .. tostring(handedOffMessage))
    check(string.find(handedOffMessage,
            "lease=native_multi_level:multi_level:1000ms:expired", 1, true) ~= nil,
        "a blocker record names what the engine did with its lease: "
            .. tostring(handedOffMessage))
    check(string.find(handedOffMessage, "goal=" .. tostring(U.squareKey(goal)), 1, true) ~= nil,
        "a blocker record names the goal the companion could not reach: "
            .. tostring(handedOffMessage))
    check(ordinaryMessage ~= nil
            and string.find(ordinaryMessage, "route=none", 1, true) ~= nil
            and string.find(ordinaryMessage, "lease=none", 1, true) ~= nil
            and string.find(ordinaryMessage, "goal=none", 1, true) ~= nil,
        "an ordinary same-floor blocker says so plainly: " .. tostring(ordinaryMessage))
end

-- 0.25.5 playtest: 126 of 171 blockers came back as an unknown obstacle with
-- low confidence, and only 7 as vegetation across a session spent in woodland.
do
    -- A tree supplied by a tile mod: the square's own flag stays down, and the
    -- tile carries the property that makes the game treat it as a tree.
    local modded = square(24, 3)
    function modded:HasTree() return false end
    function modded:getTree() return nil end
    local function spriteObject(tree)
        local properties = { has = function(_, name) return name == "tree" and tree end }
        local sprite = { getProperties = function() return properties end }
        return { getSprite = function() return sprite end }
    end
    modded.objects[#modded.objects + 1] = spriteObject(true)
    check(SC.Topology.squareHasTree(modded) == true,
        "a native tree property identifies a generic modded sprite")
    local bare = square(26, 3)
    function bare:HasTree() return false end
    bare.objects[#bare.objects + 1] = spriteObject(false)
    check(SC.Topology.squareHasTree(bare) == false, "a sprite without the tree property is not a tree")

    -- A forest is undergrowth as well as trunks.
    local leafySquare = square(31, 3)
    function leafySquare:hasBush() return true end
    local leafy = N._classifyMovementBlockerForTests(actor, square(30, 3),
        leafySquare, "movement_rejected")
    check(leafy.type == "vegetation" and leafy.bush == true,
        "undergrowth is vegetation, not an unknown obstacle: " .. tostring(leafy.type))

    -- The engine failing to produce a route is not an obstacle on this edge.
    local routed = N._classifyMovementBlockerForTests(actor, square(28, 3),
        square(29, 3), "native_path_failed")
    check(routed.type == "native_route" and routed.confidence == "high"
            and routed.passageOnly == true,
        "a native routing failure is reported as routing, and never blacklists the edge: "
            .. tostring(routed.type) .. "/" .. tostring(routed.passageOnly))
end

-- 25 September playtest: five of eight navigation records said route=budget on
-- nine- and ten-tile follow goals in dense forest. A flat ceiling assumes a
-- route costs about one expansion per tile, which holds in the open and not in
-- woodland, where most neighbours are trees and the frontier has to snake.
do
    local base = SC.Config.get("navigationNodeBudget")
    check(N._derivedNodeBudget(nil) == base and N._derivedNodeBudget(0) == base
            and N._derivedNodeBudget(-3) == base,
        "an unmeasurable reach keeps the flat budget")
    check(N._derivedNodeBudget(2) == base,
        "a hop shorter than the flat budget does not shrink it")
    local ten = N._derivedNodeBudget(10)
    check(ten == 600 and ten > base,
        "a ten-tile goal is allowed the area it may have to sweep: " .. tostring(ten))
    local ceiling = SC.Config.get("navigationNodeBudgetMaximum")
    check(N._derivedNodeBudget(400) == ceiling,
        "an impossible goal still gives up at the ceiling: "
            .. tostring(N._derivedNodeBudget(400)))

    -- Running out of expansions is not proof the goal is unreachable.
    local retryJob = N.beginPathSearch(square(0, 0), square(20, 0), nil, {})
    local originalSearch = retryJob.search
    retryJob.search.expanded = retryJob.search.nodeBudget
    retryJob.search.complete, retryJob.search.reason = true, "budget"
    retryJob.totalExpanded = retryJob.search.expanded
    check(N._startBudgetRetrySearch(retryJob) == true
            and retryJob.budgetRetried == true and retryJob.phase == "primary"
            and retryJob.search == originalSearch and retryJob.search.complete == false
            and retryJob.totalExpanded == 0,
        "a budget-exhausted route continues its frontier without double-counting work")
    check(retryJob.search.nodeBudget
            >= (SC.Config.get("navigationBudgetRetryNodeBudget")),
        "the retry is given room to finish: " .. tostring(retryJob.search.nodeBudget))
    check(N._startBudgetRetrySearch(retryJob) == false,
        "a second exhaustion is a real answer and is not retried again")

    -- Through a real job, not the helpers: the reach has to reach the search.
    local wired = N.beginPathSearch(square(0, 0), square(20, 0), nil, {})
    check(wired.search ~= nil and wired.search.nodeBudget == N._derivedNodeBudget(20),
        "a new route job takes the budget its reach earns: "
            .. tostring(wired.search and wired.search.nodeBudget)
            .. " vs " .. tostring(N._derivedNodeBudget(20)))

    -- Squeeze the derived budget rather than pinning one: a pinned budget is a
    -- caller's explicit answer and must not be overridden.
    local savedBudget = SC.Config._setForTests("navigationNodeBudget", 1)
    local savedCeiling = SC.Config._setForTests("navigationNodeBudgetMaximum", 1)
    local exhausted = N.beginPathSearch(square(0, 0), square(60, 0), nil, {})
    local exhaustedStatus, exhaustedSlices = "pending", 0
    while exhaustedStatus == "pending" and exhaustedSlices < 300 do
        exhaustedStatus = select(1, N.resumePathSearch(exhausted, 1000))
        exhaustedSlices = exhaustedSlices + 1
    end
    SC.Config._setForTests("navigationNodeBudget", savedBudget)
    SC.Config._setForTests("navigationNodeBudgetMaximum", savedCeiling)
    check(exhausted.budgetRetried == true and exhaustedStatus == "complete",
        "a search that ran out of nodes retries and completes instead of reporting no route: "
            .. tostring(exhaustedStatus) .. "/" .. tostring(exhausted.budgetRetried))
    local pinned = { startSquare = square(0, 0), goalSquare = square(9, 0),
        pathOptions = { nodeBudget = 12 } }
    check(N._startBudgetRetrySearch(pinned) == false,
        "a caller that pinned its own budget is never overridden by the retry")
end

-- Playtest 25 September: a companion three tiles from its goal exhausted its
-- whole node budget and reported no route, then did it again, standing still
-- between attempts. A search that cannot reach the goal still knows the closest
-- ground it did reach; walking there is progress and leaves the next attempt a
-- shorter problem. Squeeze both the first budget and the retry so the search
-- genuinely runs out twice, which is the only way to reach this branch.
do
    local savedBudget = SC.Config._setForTests("navigationNodeBudget", 6)
    local savedCeiling = SC.Config._setForTests("navigationNodeBudgetMaximum", 6)
    local savedRetry = SC.Config._setForTests("navigationBudgetRetryNodeBudget", 6)

    local function runToEnd(goalX)
        local job = N.beginPathSearch(square(0, 0), square(goalX, 0), nil, {})
        local status, path, reason, slices = "pending", nil, nil, 0
        while status == "pending" and slices < 300 do
            status, path, reason = N.resumePathSearch(job, 1000)
            slices = slices + 1
        end
        return job, status, path, reason
    end

    local job, status, path, reason = runToEnd(60)
    local endpoint = type(path) == "table" and path[#path] or nil
    check(job.budgetRetried == true and status == "complete" and reason == "partial"
            and type(path) == "table" and #path >= 3,
        "a search that runs out twice hands back the closest ground it reached: "
            .. tostring(status) .. "/" .. tostring(reason)
            .. "/" .. tostring(type(path) == "table" and #path or path))
    check(endpoint ~= nil and endpoint:getX() > 0 and endpoint:getX() < 60,
        "a partial route ends nearer the goal than the start and short of the goal: "
            .. tostring(endpoint ~= nil and endpoint:getX()))

    -- The gain floor is what stops a route going nowhere being walked.
    local savedGain = SC.Config._setForTests("navigationPartialRouteMinimumGain", 500)
    local _, starvedStatus, starvedPath, starvedReason = runToEnd(60)
    SC.Config._setForTests("navigationPartialRouteMinimumGain", savedGain)
    check(starvedStatus == "failed" and starvedPath == nil and starvedReason == "budget",
        "a partial route that closes too little of the gap is still a failure: "
            .. tostring(starvedStatus) .. "/" .. tostring(starvedReason))

    SC.Config._setForTests("navigationNodeBudget", savedBudget)
    SC.Config._setForTests("navigationNodeBudgetMaximum", savedCeiling)
    SC.Config._setForTests("navigationBudgetRetryNodeBudget", savedRetry)

    -- Review R4: the hold flag recorded two different things at once. It means
    -- "this search's stale pulse was cancelled", which is why an ordinary
    -- waiting pass does not stop again -- but provisional movement issued
    -- afterwards is live input under that same flag, so returning to a wait
    -- silently declined to stop it.
    do
        local hold = N._holdForPathSearchForTests
        local previousNative = SC.NativeActions
        local stops = 0
        SC.NativeActions = { stopDirect = function() stops = stops + 1 return true end }

        local waiting = { pathSearchHolding = true }
        check(hold(actor, waiting) == true and stops == 0,
            "an ordinary waiting pass does not stop an actor that is already held")

        local moving = { pathSearchHolding = true, provisionalMoving = true }
        local held = hold(actor, moving)
        check(held == true and stops == 1 and moving.provisionalMoving == nil,
            "returning to a search hold stops outstanding provisional movement exactly once")
        check(hold(actor, moving) == true and stops == 1,
            "further stationary waiting does not stop again")

        SC.NativeActions = { stopDirect = function() stops = stops + 1 return false end }
        local refused = { pathSearchHolding = nil, provisionalMoving = true }
        check(hold(actor, refused) == false and refused.pathSearchHolding == false,
            "a refused stop is not reported as an acquired hold")
        SC.NativeActions = previousNative
    end

    -- Review R5: a provisional advance moves the actor on purpose while the
    -- search runs. Measuring the search against where the actor now stands
    -- discarded the very progress the advance was meant to overlap with.
    do
        local identity = N._searchSourceIdentity
        local here = SC.GameplayUtil.squareKey(square(0, 0))
        check(identity({}, square(0, 0)) == tostring(here),
            "a search with no anchor is identified by the actor's own square")
        check(identity({ pathSearch = { anchorKey = "9:9:0" }, provisionalAdvances = 0 },
                square(0, 0)) == tostring(here),
            "an anchor without a verified original start cannot retain source identity")
        check(identity({ pathSearch = { anchorKey = "9:9:0" }, provisionalAdvances = 1 },
                square(0, 0)) == tostring(here),
            "a provisional flag alone cannot retain an unknown or arbitrarily distant origin")
        check(identity({ pathSearch = { anchorKey = "9:1:0",
                    route = { startSquare = square(9,1) } }, provisionalAdvances = 1 },
                square(8, 1)) == "9:1:0",
            "a search that the actor has advanced under keeps its original anchor as its identity")
    end

    -- Playtest 26 September: one companion spent twelve minutes wedged in a
    -- chair and another eighteen minutes against a flowerpot, neither moving a
    -- tile. The engine path failed, we replanned, it failed again -- 54 and 35
    -- records from one position. The recovery ladder was never reached, because
    -- the native-failure branch returned before it.
    do
        local streakState = {}
        local stuckActor = { __class = "IsoPlayer", x = 4.3, y = 7.8, data = {} }
        function stuckActor:getX() return self.x end
        function stuckActor:getY() return self.y end
        function stuckActor:getZ() return 0 end
        function stuckActor:getModData() return self.data end
        function stuckActor:isDead() return false end

        check(N._noteNativeFailureStuck(stuckActor, streakState, 1000) == false,
            "one engine failure is not being stuck")
        check(N._noteNativeFailureStuck(stuckActor, streakState, 2000) == false,
            "two failures from the same spot is not yet being stuck")
        check(N._noteNativeFailureStuck(stuckActor, streakState, 3000) == true,
            "a third failure from ground the companion has not left is stuck")

        -- Sub-tile movement counts: being wedged never changes the square.
        stuckActor.x = 4.9
        check(N._noteNativeFailureStuck(stuckActor, streakState, 4000) == false,
            "moving within the tile restarts the count")
        check(N._noteNativeFailureStuck(stuckActor, streakState, 5000) == false
                and N._noteNativeFailureStuck(stuckActor, streakState, 6000) == true,
            "the count builds again from the new position")

        N._clearNativeFailureStreak(streakState)
        check(N._noteNativeFailureStuck(stuckActor, streakState, 7000) == false,
            "real progress clears the streak")

        local saved = SC.Config._setForTests("navigationNativeFailureStuckAttempts", 1)
        local eager = {}
        check(N._noteNativeFailureStuck(stuckActor, eager, 8000) == false
                and N._noteNativeFailureStuck(stuckActor, eager, 9000) == true,
            "the threshold is configurable")
        SC.Config._setForTests("navigationNativeFailureStuckAttempts", saved)
    end

    -- Playtest: a companion on the far side of a house stood against the wall
    -- while the player was audible on the other side. Going round means
    -- exploring away from the goal first, which a distance-led search does last
    -- and a modest budget never reaches. After a couple of honest failures for
    -- the same goal, spend properly once.
    do
        local detourState = {}
        local goal = square(40, 0)
        check(N._noteBudgetFailure(detourState, goal, 1000) == 1,
            "the first failure for a goal is counted")
        check(N._noteBudgetFailure(detourState, goal, 2000) == 2,
            "and the second")
        -- A different goal starts its own count: this is about one destination
        -- being awkward, not about a companion having a bad day.
        check(N._noteBudgetFailure(detourState, square(41, 0), 3000) == 1,
            "a different goal counts separately")
        -- Back to the awkward goal: the count starts again from one, so it
        -- takes two more failures to earn the bigger budget.
        check(N._noteBudgetFailure(detourState, goal, 4000) == 1,
            "returning to the awkward goal starts its count afresh")
        check(N._noteBudgetFailure(detourState, goal, 5000) == 2,
            "and reaches the threshold on the second")

        local derived = N._derivedNodeBudget(20)
        local fresh = {}
        check(N._detourNodeBudget(fresh, derived) == derived,
            "a goal that has not failed keeps the ordinary budget")
        check(N._detourNodeBudget(detourState, derived) > derived,
            "a goal that keeps failing is given room to go round: "
                .. tostring(N._detourNodeBudget(detourState, derived)))

        -- Real progress clears it, so one awkward corner does not make every
        -- later route expensive.
        N._clearBudgetFailures(detourState)
        check(N._detourNodeBudget(detourState, derived) == derived,
            "arriving somewhere resets the escalation")

        -- A caller that pinned its own ceiling asked for exactly that.
        local pinned = N._detourPathOptions({ budgetFailureCount = 9 },
            { nodeBudget = 12 }, square(0, 0), square(20, 0))
        check(pinned.nodeBudget == 12,
            "a pinned budget is never raised behind the caller's back")

        -- The escalation belongs to the goal that earned it. The count is only
        -- rewritten when the *next* failure is recorded, so between failing at
        -- A and first failing at B the count still read A's -- and B's very
        -- first search was handed the ceiling A had paid for.
        local leakState = {}
        local awkward, elsewhere = square(40, 0), square(-30, 12)
        N._noteBudgetFailure(leakState, awkward, 1000)
        N._noteBudgetFailure(leakState, awkward, 2000)
        local ordinary = N._detourPathOptions(leakState, {}, square(0, 0), elsewhere)
        local earned = N._detourPathOptions(leakState, {}, square(0, 0), awkward)
        check(ordinary.nodeBudget == nil
                and earned.nodeBudget ~= nil and earned.nodeBudget > N._derivedNodeBudget(40),
            "a fresh goal searches on its own budget while the awkward one keeps its detour")
    end

    -- A search that never left its start square has nothing to offer.
    check(P.partialPath({ bestKey = "0:0:0", startKey = "0:0:0" }, 0) == nil,
        "a search still on its start square offers no partial route")
    check(P.partialPath(nil, 0) == nil and P.partialPath({}, 0) == nil,
        "the partial route helper tolerates an absent search")
end

-- Playtest: a companion smashed a window and climbed straight through it,
-- glass and all, beside a player who was clearing theirs by hand. IsoWindow
-- keeps its smashed state in the same `destroyed` flag the generic "is this
-- opening passable" test reads as open, so the glass branch was unreachable.
do
    local pane = {}
    function pane:isLocked() return self.locked == true end
    local function windowContext(smashed, glassRemoved, open, locked)
        pane.locked = locked == true
        return {
            windowSmashed = function() return smashed end,
            windowGlassRemoved = function() return glassRemoved end,
            objectOpen = function() return open end,
            objectLocked = function() return locked == true end,
        }
    end
    check(SC.NavTraversal.chooseWindowAction(pane, math.huge,
            windowContext(true, false, true)) == "remove_glass",
        "a smashed window reporting itself open still has its glass cleared first")
    check(SC.NavTraversal.chooseWindowAction(pane, math.huge,
            windowContext(true, false, false)) == "remove_glass",
        "a smashed window with glass clears it when there is time")
    check(SC.NavTraversal.chooseWindowAction(pane, 200,
            windowContext(true, false, true)) == "climb_window_emergency",
        "a threat arriving first still buys the injury deliberately")
    check(SC.NavTraversal.chooseWindowAction(pane, math.huge,
            windowContext(true, true, true)) == "climb_window",
        "a smashed window whose glass is gone is simply climbed")
    check(SC.NavTraversal.chooseWindowAction(pane, math.huge,
            windowContext(false, false, true)) == "climb_window",
        "an ordinary open window is simply climbed")
    check(SC.NavTraversal.chooseWindowAction(pane, math.huge,
            windowContext(false, false, false)) == "open_window",
        "a closed unlocked window is opened when there is time")
    local outside, inside = square(0, 0), square(1, 0)
    local oldWindowTo, oldOutside = outside.getWindowTo, outside.isOutside
    local oldNative, oldX, oldY = SC.NativeActions, actor.x, actor.y
    local stopped = 0
    function outside:getWindowTo(to) if to == inside then return pane end end
    function outside:isOutside() return true end
    actor.x, actor.y = .5, .5
    SC.NativeActions = { stopDirect = function() stopped = stopped + 1; return true end }
    local action = SC.NavTraversal.chooseWindowAction(pane, math.huge,
        windowContext(false, false, false, true), actor, outside, {})
    local lease = { affordance = "multi_level", nativeNextSquare = inside,
        ultimateGoal = square(1, 0, 1), windowIntent = { action = "follow_formation" } }
    local state = { nativeLease = lease }
    local phase, reason = N._windowForNativeLease(actor, state, lease, 1000)
    check(action == nil and phase == "failed" and reason == "window_smash_not_emergency"
            and state.nativeLease == nil and stopped == 1,
        "a routine exterior latch refuses smashing and stops its native lease with the precise policy reason")
    outside.getWindowTo, outside.isOutside, SC.NativeActions, actor.x, actor.y =
        oldWindowTo, oldOutside, oldNative, oldX, oldY
    check(SC.NavTraversal.chooseWindowAction(pane, 200,
            windowContext(false, false, false)) == "open_window",
        "a short arrival estimate without a verified immediate hostile still opens an unlocked window")
end

-- Planning holds the companion still, which is invisible on open ground and
-- seconds of standing in woodland. Heading at the goal while the route is
-- worked out is only safe on ground already proved open, and only briefly.
do
    local savedX, savedY = actor.x, actor.y
    actor.x, actor.y = 0.5, 0.5
    local advanceState = { blockedEdges = {}, blockedSquares = {}, routeMemory = {} }

    local savedFlag = SC.Config._setForTests("navigationProvisionalStepping", false)
    check(N._provisionalAdvance(actor, advanceState, square(8, 0), {}, 1000) == nil,
        "the advance stays off until it is asked for")

    SC.Config._setForTests("navigationProvisionalStepping", true)
    check(N._provisionalAdvance(actor, advanceState, square(8, 0),
            { action = "move_to_base_storage", requireSameSquare = true }, 1000) == nil,
        "an exact storage approach keeps its origin while the route is unproven")
    local dx, dy, aim = N._provisionalAdvance(actor, advanceState, square(8, 0),
        { action = "follow_formation" }, 1000)
    check(dx ~= nil and dx > 0 and math.abs(dy) < 0.001 and aim ~= nil,
        "an open bearing produces a vector toward the goal: "
            .. tostring(dx) .. "," .. tostring(dy))
    local reach = SC.Config.get("navigationProvisionalReach")
    check(math.sqrt(dx * dx + dy * dy) <= reach + 0.001,
        "the advance never reaches past its bound: " .. tostring(math.sqrt(dx * dx + dy * dy)))

    local occupyingObject = U.squareOccupyingObject
    U.squareOccupyingObject = function(candidate)
        if candidate.x == 1 and candidate.y == 0 then return { kind = "office_desk" } end
        return nil
    end
    check(N._provisionalAdvance(actor, advanceState, square(8, 0), {}, 1000) == nil,
        "a partial furniture collider blocks direct planning steps toward a corner")
    U.squareOccupyingObject = occupyingObject

    check(N._provisionalAdvance(actor, advanceState, square(0, 0), {}, 1000) == nil,
        "a goal already underfoot is not worth advancing toward")

    advanceState.provisionalAdvances = SC.Config.get("navigationProvisionalAdvanceLimit")
    check(N._provisionalAdvance(actor, advanceState, square(8, 0), {}, 1000) == nil,
        "the advance stops after its bounded number of attempts")
    advanceState.provisionalAdvances = 0

    -- A bearing the ground does not support falls back to waiting, as before.
    local savedSegment = SC.Topology.classifyEdge
    SC.Topology.classifyEdge = function(_, from, to)
        if to ~= nil and to.x ~= nil and to.x > 0 then
            return { traversable = false, reason = "blocked" }
        end
        return { traversable = true, cost = 1 }
    end
    check(N._provisionalAdvance(actor, advanceState, square(8, 0), {}, 1000) == nil,
        "a blocked bearing waits for the route instead of walking into it")
    SC.Topology.classifyEdge = savedSegment

    SC.Config._setForTests("navigationProvisionalStepping", savedFlag)
    actor.x, actor.y = savedX, savedY
end

-- Playtest: companions moved a tile at a time in forest. Each short follow
-- step fell through to a full search, because the straight-line shortcut
-- compared the whole edge cost against bare floor and a woodland edge is never
-- free. Undergrowth is subtracted now; a fence still sends it to the planner.
do
    local bushy = square(52, 4)
    function bushy:hasBush() return true end
    local from = square(51, 4)
    local passable, cost, _, _, _, hasBush, foliage =
        N._passableEdgeForTests(from, bushy, 1, { now = 1000 })
    check(passable == true and hasBush == true and (tonumber(foliage) or 0) > 0,
        "a bushy edge is passable and reports what the undergrowth costs: "
            .. tostring(cost) .. "/" .. tostring(foliage))
    check((tonumber(cost) or 0) - (tonumber(foliage) or 0) <= 1.001,
        "with the undergrowth taken off, a bushy edge costs bare floor: "
            .. tostring((tonumber(cost) or 0) - (tonumber(foliage) or 0)))

    local plain = square(54, 4)
    local plainFrom = square(53, 4)
    local _, plainCost, _, _, _, _, plainFoliage =
        N._passableEdgeForTests(plainFrom, plain, 1, { now = 1000 })
    check((tonumber(plainFoliage) or 0) == 0 and (tonumber(plainCost) or 0) <= 1.001,
        "open ground carries no undergrowth share: " .. tostring(plainFoliage))

    -- The shortcut itself: a line through undergrowth resolves without the
    -- planner, which is what stops the tile-at-a-time stepping in woods.
    local leafyMiddle = square(57, 4)
    function leafyMiddle:hasBush() return true end
    local throughBushes = N._fastOpenRouteForTests(square(56, 4), square(58, 4),
        { now = 1000 })
    check(type(throughBushes) == "table" and #throughBushes == 3,
        "a straight line through undergrowth is taken without planning: "
            .. tostring(throughBushes and #throughBushes
                or select(2, N._fastOpenRouteForTests(square(56, 4), square(58, 4),
                    { now = 1000 }))))
end

-- Playtest: companions in combat walked into fences and windows and kept
-- walking. Combat steers by a probe under half a tile, which lands back inside
-- the actor's own square, so the edge where a fence actually sits was never
-- examined and the native clearance test does not report one.
do
    local savedEdge = SC.Topology.classifyEdge
    local savedX, savedY = actor.x, actor.y
    actor.x, actor.y = 60.5, 4.5
    local quarry = { x = 64.5, y = 4.5 }
    function quarry:getX() return self.x end
    function quarry:getY() return self.y end
    function quarry:getZ() return 0 end
    function quarry:isDead() return false end
    function quarry:getSquare() return square(64, 4) end

    -- Open ground first: a vector toward the target, as before.
    local openX = N.combatVector(actor, quarry, "approach", nil)
    check(openX ~= nil and openX > 0,
        "an unobstructed approach still steers straight at the target: " .. tostring(openX))
    local ally = { x = 61.1, y = 4.5 }
    function ally:getX() return self.x end
    function ally:getY() return self.y end
    function ally:getZ() return 0 end
    function ally:isDead() return false end
    local spacedX, spacedY, spacedSteered = N.combatVector(actor, quarry,
        "approach", { allies = { { actor = ally } } })
    check(spacedX ~= nil and math.abs(spacedY) > 0.5
            and spacedSteered == true,
        "combat approach steers sideways around a companion blocking its short step")
    local bystander = { x = 66.5, y = 6.5 }
    function bystander:getX() return self.x end
    function bystander:getY() return self.y end
    function bystander:getZ() return 0 end
    function bystander:isDead() return false end
    local oldIsDead, oldProbe = U.isDead, actor.isCompanionMovementClear
    local deathReads, probeReads = 0, 0
    U.isDead = function(value)
        if value == bystander then deathReads = deathReads + 1 end
        return oldIsDead(value)
    end
    actor.isCompanionMovementClear = function(_, _, toY)
        probeReads = probeReads + 1
        return math.abs(toY - actor.y) > 0.05
    end
    local sideX, sideY, sideSteered = N.combatVector(actor, quarry, "approach",
        { threats = { { actor = bystander } } })
    actor.isCompanionMovementClear, U.isDead = oldProbe, oldIsDead
    check(sideX ~= nil and sideY ~= nil and sideSteered == true
            and probeReads > 1 and deathReads == 1,
        "combat steering checks each nearby threat once while probing several headings")
    check(U.bodyBlocksSegmentAt(actor.x, actor.y, bystander.x, bystander.y,
            61, 4.5, 0.6) == U.bodyBlocksSegment(bystander, actor, 61, 4.5, 0.6)
            and U.bodyBlocksSegmentAt(actor.x, actor.y, bystander.x, bystander.y,
                60.5, 5, 0.6) == U.bodyBlocksSegment(bystander, actor, 60.5, 5, 0.6),
        "combat's coordinate-only body clearance matches the existing actor probe")

    -- Now put a fence on every edge leaving the actor's tile.
    local savedBarrier = SC.Topology.barrierBetween
    SC.Topology.barrierBetween = function(from, to)
        if from ~= nil and to ~= nil and from.x == 60 and from.y == 4 then
            return {}, "fence"
        end
        return nil, "open"
    end
    local fencedX, _, _, fencedReason = N.combatVector(actor, quarry, "approach", nil)
    SC.Topology.barrierBetween = savedBarrier
    check(fencedX == nil and type(fencedReason) == "string"
            and string.sub(fencedReason, 1, 8) == "barrier:",
        "a fence across the approach is reported as something to climb, not a dead end: "
            .. tostring(fencedReason))
    local openDoor = { opened = true }
    function openDoor:IsOpen() return self.opened end
    SC.Topology.barrierBetween = function(from, to)
        if from ~= nil and to ~= nil and from.x == 60 and from.y == 4 then
            return openDoor, "door"
        end
        return nil, "open"
    end
    local doorX = N.combatVector(actor, quarry, "approach", nil)
    check(doorX ~= nil and doorX > 0,
        "combat steering crosses an already open doorway")
    openDoor.opened = false
    local closedX, _, _, closedReason = N.combatVector(actor, quarry, "approach", nil)
    check(closedX == nil and closedReason == "barrier:door",
        "combat steering rechecks a door that closes")
    SC.Topology.barrierBetween = savedBarrier
    actor.x, actor.y = savedX, savedY
end

do
    local oldX, oldY = actor.x, actor.y
    local oldProbe, oldMove = actor.isCompanionMovementClear, U.move
    actor.x, actor.y = 60.2, 4.5
    local goal = square(60, 4)
    local moveIntent
    actor.isCompanionMovementClear = function() return true end
    U.move = function(_, _, intent) moveIntent = intent return true end
    local route = { path = { goal }, pathGoalSquare = goal }
    local moved, reason = N.moveFormationIntercept(actor, goal, goal,
        { x = 60.8, y = 4.5, z = 0 },
        { mode = "walk", action = "follow_formation" }, route, 1000)
    check(moved == true and reason == "moving_formation_intercept"
            and moveIntent.direct == true and moveIntent.continuousFollow == true
            and math.abs(moveIntent.dx - 0.6) < 0.001 and route.path == nil,
        "a moving formation crosses the remaining distance inside its goal tile")
    moveIntent = nil
    actor.isCompanionMovementClear = function() return false end
    local blocked = N.moveFormationIntercept(actor, goal, goal,
        { x = 60.8, y = 4.5, z = 0 },
        { mode = "walk", action = "follow_formation" }, {}, 1100)
    check(blocked == nil and moveIntent == nil,
        "an in-tile formation advance needs native collision clearance")
    actor.x, actor.y = oldX, oldY
    actor.isCompanionMovementClear, U.move = oldProbe, oldMove
end

do
    -- Waiting searches get one slice a frame, in turn, between the decisions.
    local U = SC.GameplayUtil
    local realNow, at, tick = U.nowMs, 90000, 0.4
    U.nowMs = function() return at end
    for _ = 1, 60 do N.pumpSearch() at = at + 16 end
    local function waiting()
        local who = setmetatable({ data = {} }, { __index = actor })
        local state = N._stateForTests(who)
        state.pathSearch = { startedAt = at, progressAt = at, requestedAt = at, lastExpanded = 0,
            route = N.beginPathSearch(square(0, 0), square(7, 0), { threats = {}, allies = {} },
                { nodeBudget = 80, sliceBudgetMs = 1, clock = function() elapsed = elapsed + tick return elapsed end }) }
        return state.pathSearch
    end
    local first, second = waiting(), waiting()
    local function work() return first.route.progressSerial or 0, second.route.progressSerial or 0 end
    N.pumpSearch() N.pumpSearch()
    local one, two = work()
    check(one == 1 and two == 1, "two waiting searches take turns")
    for _ = 1, 60 do first.requestedAt, second.requestedAt, at = nil, nil, at + 100 N.pumpSearch() end
    first.requestedAt, second.requestedAt = at, at
    first.progressAt, first.startedAt, second.progressAt, second.startedAt = at, at, at, at
    N.pumpSearch()
    one, two = work()
    check(one == 1 and two == 1, "a game below twenty frames a second gets no extra search work")
    for _ = 1, 60 do first.requestedAt, second.requestedAt, at = nil, nil, at + 16 N.pumpSearch() end
    first.requestedAt, second.requestedAt = at, at - 1001
    first.progressAt, first.startedAt = at, at
    N.pumpSearch() N.pumpSearch()
    one, two = work()
    check(one == 3 and two == 1, "a search nobody asks for any more is left alone")
    tick = 0.01
    for _ = 1, 400 do if not N.pumpSearch() then break end end
    check(first.route.complete and first.route.path and N.pumpSearch() == false,
        "a finished search keeps its answer for the next request")
    U.nowMs = realNow
end

SC_TEST_REPORT = "NAVIGATION_STABILITY_REGRESSION_PASS checks=" .. tostring(checks)
