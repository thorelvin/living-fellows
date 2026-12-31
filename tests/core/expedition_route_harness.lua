-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local Route = SC.ExpeditionRoute
local checks = 0
local function check(ok, message)
    checks = checks + 1
    assert(ok, "route check " .. tostring(checks) .. ": " .. message)
end
SC.Config._setForTests("expeditionRoadRoutingEnabled", true)
local source = { x = 10, y = 10 }
local indoorRoom = {}
source.getRoom = function() return indoorRoom end
local entry = { x = 20, y = 10 }
SC.GameplayUtil = {
    position = function(object) return object.x, object.y, object.z or 0 end,
    isSquareFree = function() return true end,
}
SC.Navigation = { findPath = function(first, last)
    if first == source and last == entry then return { source, entry } end
end }
local streetApi = {}
SC.Factions = { streetDataApi = function() return streetApi end }
SCBridge = {}
local routeCalls = 0
local nativeStatus = "READY"
local nativeGeometry = "20.0,10.0,Oak St;60.0,10.0,Oak St;90.0,10.0,Pine Rd"
local actor
SC.Call = { static = function(_, method, _, sx, sy, tx, ty, ...)
    routeCalls = routeCalls + 1
    local args = { ... }
    local out = args[#args]
    check((method == "planRoadRoute"
            or method == "planRoadRouteAvoiding")
            and sx == actor.x and sy == 10
            and tx == 100 and ty == 10, "native request has actor and goal")
    if method == "planRoadRouteAvoiding" then
        check(args[1] == 35 and args[2] == 10 and args[3] == 9,
            "horde area is passed to the native road planner")
    end
    out.status = nativeStatus
    out.reason = "missing"
    out.geometry = nativeGeometry
    out.roadLength = 70
    out.fingerprint = "abc123"
    out.inferredJunctions = 1
    return true, true
end }
local cell = {
    getGridSquare = function(_, x, y)
        if x == 20 and y == 10 then return entry end
    end,
}
local world = { getCell = function() return cell end }
function getWorld() return world end
actor = { x = 10, y = 10,
    getCurrentSquare = function() return source end }
local route, reason = Route.plan(actor, { x = 100, y = 10, z = 0 })
check(route ~= nil and reason == nil and #route.points == 3
        and route.roadLength == 70, "bounded native geometry becomes a route")
check(Route.verifyEntry(route, actor) == true,
    "entry connector needs a loaded local path")
local goal = { x = 100, y = 10, z = 0 }
local before = routeCalls
Route.withQueryReuse(function()
    local first, _, firstNative = Route.plan(actor, goal)
    first.points[1].x, firstNative.geometry = 800, "edited"
    local again, _, againNative = Route.planFromPoint({ x = 10, y = 10, z = 0 }, goal, true)
    local driving = Route.planAvoidingAll(actor, goal, {}, { x = 10, y = 10, z = 0 })
    check(routeCalls == before + 1 and again.points[1].x == 20
            and driving.points[1].x == 20 and againNative.geometry == nativeGeometry,
        "equal launch and drive queries share only immutable native road data")
    Route.plan(actor, goal, false, { x = 35, y = 10, radius = 9 })
    check(routeCalls == before + 2, "different avoidance gets a fresh route")
    streetApi = {}
    Route.plan(actor, goal)
    check(routeCalls == before + 3, "a changed street source gets a fresh route")
end)
Route.plan(actor, goal)
check(routeCalls == before + 4, "same-dispatch reuse expires before the next request")
local failure = pcall(Route.withQueryReuse, function()
    Route.plan(actor, goal)
    error("fixture failure")
end)
Route.plan(actor, goal)
check(not failure and routeCalls == before + 6, "throwing exits the reuse scope")
do
    local originalCall = SC.Call.static
    local bytecodeSource, pollCount, completed, cancelled, starts = 1, 0, 0, 0, 0
    SCBridge.beginRoadPreparation = true
    SC.Call.static = function(owner, method, ...)
        local args = { ... }
        if method == "beginRoadPreparation" then
            starts = starts + 1
            return true, bytecodeSource
        elseif method == "endRoadPreparation" then
            cancelled = cancelled + 1
            return true
        elseif method == "roadPreparationIsCurrent" then
            return true, args[1] == bytecodeSource
        elseif method == "pollRoadPreparation" then
            check(args[1] == bytecodeSource and args[2] == streetApi and args[3] == 10
                and args[4] == 10 and args[5] == 100 and args[6] == 10 and args[7] == "",
                "native preparation polls the exact copied request")
            pollCount = pollCount + 1
            local out = args[8]
            if pollCount % 2 == 1 then out.status = "PENDING"
            else
                out.status, out.geometry, out.fingerprint = "READY", nativeGeometry, "abc123"
                completed = completed + 1
            end
            return true, true
        end
        return originalCall(owner, method, ...)
    end
    local prep = Route.newLaunchPreparation()
    local function planned()
        return Route.withPreparation(prep, Route.plan, actor, goal)
    end
    local initial, status = planned()
    check(not initial and status == "DATA_NOT_READY" and prep.pending.kind == "road"
        and pollCount == 0 and routeCalls == before + 6, "launch queues a cold native request without computing")
    check(not Route.advanceLaunchPreparation(prep) and Route.advanceLaunchPreparation(prep),
        "native map capture remains pending across UI pulses")
    local got = planned()
    check(got and completed == 1 and starts == 1 and routeCalls == before + 6,
        "launch retry consumes the background answer without a synchronous solve")
    bytecodeSource = 2
    check(not planned() and prep.pending and cancelled == 1,
        "an in-place native street change invalidates a completed prepared answer")

    local innerCalls, entryCalls = 0, 0
    SC.Navigation.beginBoundedPathSearch = function(first, last, options)
        innerCalls = innerCalls + 1
        assert(first == source and last == entry and options.actor == actor
            and options.nodeBudget == 2500 and options.sliceBudgetMs == 2)
        return {}
    end
    SC.Navigation.resumeBoundedPathSearch = function(_, quota)
        assert(quota == 96)
        entryCalls = entryCalls + 1
        if entryCalls == 1 then return "pending" end
        return "complete", {source, entry}
    end
    local prefixValid = true
    SC.Navigation.verifyBoundedPathStart = function() return prefixValid end
    local entryPreparation = Route.newLaunchPreparation()
    local function checked()
        return Route.withPreparation(entryPreparation, Route.verifyEntry, route, actor)
    end
    check(not checked() and innerCalls == 1 and entryCalls == 0
        and not Route.advanceLaunchPreparation(entryPreparation),
        "near foot entry starts a bounded search without running it on the launch frame")
    check(Route.advanceLaunchPreparation(entryPreparation) and checked(),
        "the exact fresh local path completes on a later pulse")
    prefixValid = false
    check(not checked() and innerCalls == 2 and entryPreparation.pending,
        "a moved gate invalidates the prepared entry before ownership")
    Route.cancelLaunchPreparation(entryPreparation)
    check(not entryPreparation.pending, "local path cancellation clears the staged ownership")
    check(not Route.advanceLaunchPreparation(prep) and starts == 2,
        "the changed street source starts its own capture")
    Route.cancelLaunchPreparation(prep)
    check(not prep.pending and cancelled == 2, "cancelling an active launch drops its native request")
    SC.Navigation.beginBoundedPathSearch, SC.Navigation.resumeBoundedPathSearch = nil, nil
    SC.Navigation.verifyBoundedPathStart = nil
    SCBridge.beginRoadPreparation, SC.Call.static = nil, originalCall
end
do
    local originalCall = SC.Call.static
    local polls, starts, stops, entries = 0, 0, 0, 0
    local lastPoll, livePrefix
    local later = { x = 11, y = 10 }
    local blocked = { x = 11, y = 11 }
    local leader = { x = 10, y = 10, square = source,
        getCurrentSquare = function(self) return self.square end }
    local replacement = { x = 10, y = 10, square = source, getCurrentSquare = leader.getCurrentSquare }
    SCBridge.beginRoadPreparation = true
    SC.Call.static = function(_, method, ...)
        local args = { ... }
        if method == "beginRoadPreparation" then
            starts = starts + 1
            return true, starts
        elseif method == "endRoadPreparation" then
            stops = stops + 1
            return true
        elseif method == "roadPreparationIsCurrent" then
            return true, true
        elseif method == "pollRoadPreparation" then
            polls, lastPoll = polls + 1, args
            args[8].status, args[8].geometry, args[8].fingerprint = "READY", nativeGeometry, "moving"
            return true, true
        end
        error(method)
    end
    SC.Navigation.beginBoundedPathSearch = function(first, last, options)
        entries = entries + 1
        assert(last == entry and options.actor ~= nil and options.nodeBudget == 2500)
        return { first = first }
    end
    SC.Navigation.resumeBoundedPathSearch = function(job)
        if job.first == source then return "complete", {source, later, entry} end
        if job.first == later then return "complete", {later, entry} end
        return "failed"
    end
    SC.Navigation.verifyBoundedPathStart = function(path)
        livePrefix = path[1]
        return true
    end

    local prep = Route.newLaunchPreparation()
    local function planFrom(walker, destination, avoidance)
        return Route.withPreparation(prep, Route.plan, walker or leader, destination or goal, false, avoidance)
    end
    local ready, why = planFrom()
    check(not ready and why == "DATA_NOT_READY", "moving foot planning queues its first graph request")
    leader.x = leader.x + 0.01
    check(Route.advanceLaunchPreparation(prep), "moving foot graph reply is ready")
    ready, why = planFrom()
    check(not ready and why == "DATA_NOT_READY" and entries == 1,
        "moving leader reuses the graph reply and starts its exact loaded entry check")
    leader.x, leader.square = 11.01, later
    check(Route.advanceLaunchPreparation(prep), "a tile change does not discard the pending entry search")
    ready, why = planFrom()
    check(ready and not why and polls == 1 and starts == 1 and entries == 1
            and lastPoll[3] == 10 and livePrefix == later,
        "a moving leader consumes the original graph plus a verified suffix from its current tile")

    leader.square = blocked
    ready, why = planFrom()
    check(not ready and why == "DATA_NOT_READY" and entries == 2 and polls == 1,
        "movement off the known entry starts a new local check, keeping the graph")
    check(Route.advanceLaunchPreparation(prep), "invalid entry search finishes")
    ready, why = planFrom()
    check(not ready and why == "NO_ENTRY_CANDIDATE",
        "the graph answer cannot admit a leader behind a new obstruction")

    leader.z = 1
    ready, why = planFrom()
    check(not ready and why == "road_source_unavailable" and polls == 1,
        "a leader on another floor cannot reuse the ground route")
    leader.z, leader.x, leader.square = 0, 25, source
    ready, why = planFrom()
    check(not ready and why == "DATA_NOT_READY" and prep.pending.kind == "road",
        "material origin drift starts a fresh native request")
    check(Route.advanceLaunchPreparation(prep) and lastPoll[3] == 25, "fresh request uses the moved origin")

    leader.x = 10
    ready, why = planFrom(replacement)
    check(not ready and why == "DATA_NOT_READY" and prep.pending.kind == "road",
        "a different leader never inherits a nearby prepared graph")
    check(Route.advanceLaunchPreparation(prep) and lastPoll[3] == 10, "changed leader gets its own request")
    ready, why = planFrom(leader, { x = 101, y = 10, z = 0 })
    check(not ready and why == "DATA_NOT_READY" and Route.advanceLaunchPreparation(prep)
        and lastPoll[5] == 101, "changed destination requests new native geometry")
    ready, why = planFrom(leader, goal, { x = 35, y = 10, radius = 9 })
    check(not ready and why == "DATA_NOT_READY" and Route.advanceLaunchPreparation(prep)
        and lastPoll[7] == "35,10,9", "changed avoidance requests new native geometry")

    local oldWorld = world
    world = { getCell = function() return cell end }
    ready, why = planFrom()
    check(not ready and why == "DATA_NOT_READY" and prep.pending.kind == "road" and stops == 1,
        "an otherwise identical street API in a new world invalidates the graph and local entry")
    check(Route.advanceLaunchPreparation(prep) and starts == 2, "the new world starts a new graph capture")
    world = oldWorld
    Route.cancelLaunchPreparation(prep)
    check(not planFrom() and prep.pending.kind == "road" and stops == 2,
        "canceled preparation clears every old answer for an immediate retry")
    Route.cancelLaunchPreparation(prep)

    leader.x = 64.5
    check(not planFrom() and Route.advanceLaunchPreparation(prep), "near-entry crossing fixture has a native answer")
    leader.x = 65.5
    ready, why = planFrom()
    check(not ready and why == "DATA_NOT_READY" and prep.pending.kind == "road",
        "a moving leader cannot bypass a formerly nearby entry check")
    check(Route.advanceLaunchPreparation(prep) and lastPoll[3] == 65.5,
        "the deferred entry follows a fresh query from beyond loaded entry range")
    leader.x = 65.51
    check(planFrom(), "the newest compatible query lets an originally distant entry use normal local legs")
    Route.cancelLaunchPreparation(prep)

    local carPrep = Route.newLaunchPreparation()
    local origin = { x = 10, y = 10, z = 0 }
    local function carPlan()
        return Route.withPreparation(carPrep, Route.planFromPoint, origin, goal)
    end
    check(not carPlan() and Route.advanceLaunchPreparation(carPrep),
        "parked vehicle queues its exact fixed coordinate")
    leader.x = 12
    check(carPlan() and lastPoll[3] == 10, "crew movement leaves the same parked-car route ready")
    origin.x = 10.01
    check(not carPlan() and carPrep.pending.kind == "road", "even a small vehicle move requires a new route")
    Route.cancelLaunchPreparation(carPrep)

    local fastCalls, searches = 0, entries
    local openEntry = Route.newLaunchPreparation()
    SC.Navigation._fastOpenRouteForRequest = function(first, last, options)
        if options.maximumSteps == 4 then return nil end
        fastCalls = fastCalls + 1
        check(last == entry and options.actor == leader and options.maximumSteps == 8
            and options.allowOccupiedFinal == false, "entry proof uses the short safe native-topology contract")
        if first == later then return {later, entry} end
    end
    local function openPlan(target)
        return Route.withPreparation(openEntry, Route.plan, leader, goal, false, target)
    end
    leader.x, leader.square = 10, source
    check(not openPlan() and Route.advanceLaunchPreparation(openEntry), "fast entry fixture prepares a graph")
    leader.x, leader.square = 11, later
    ready = openPlan()
    check(ready and fastCalls == 1 and entries == searches and not openEntry.pending,
        "a moving leader admits a proved short open entry without waiting for the broad search")
    check(Route.withPreparation(openEntry, Route.verifyEntry, ready, leader) and fastCalls == 1,
        "launch reuses its checked short entry and revalidates its live prefix")
    leader.x, leader.square = 11.1, blocked
    ready, why = openPlan()
    check(not ready and why == "DATA_NOT_READY" and fastCalls == 2 and entries == searches + 1,
        "a blocked short entry still requires the ordinary bounded search")
    check(Route.advanceLaunchPreparation(openEntry), "the blocked fallback settles")
    ready, why = openPlan()
    check(not ready and why == "NO_ENTRY_CANDIDATE" and fastCalls == 2,
        "a failed exact fallback cannot trigger the direct proof again from the same square")
    Route.cancelLaunchPreparation(openEntry)

    leader.x, leader.square = 11, later
    local hazard = { x = 11, y = 10, radius = 4 }
    check(not openPlan(hazard) and Route.advanceLaunchPreparation(openEntry),
        "hazard control prepares its own graph")
    ready, why = openPlan(hazard)
    check(not ready and why == "DATA_NOT_READY" and entries == searches + 2,
        "a physically open path across avoidance is not accepted")
    check(Route.advanceLaunchPreparation(openEntry), "the avoidance fallback settles")
    ready, why = openPlan(hazard)
    check(not ready and why == "LOCAL_ACCESS_BLOCKED", "fallback keeps the same avoidance protection")
    Route.cancelLaunchPreparation(openEntry)

    local joinPrep = Route.newLaunchPreparation()
    local older = { x = 17, y = 10 }
    local beside = { x = 16, y = 10 }
    local away = { x = 12, y = 10 }
    local farther = { x = 7, y = 10 }
    local oldPath = { older, { x = 18, y = 10 }, { x = 19, y = 10 }, entry }
    local verifiedOld, callsToJoin, pathOptions, oldEdgesOpen = nil, 0, nil, true
    SC.Navigation.beginBoundedPathSearch = function(first, last, options)
        pathOptions = options
        return { first = first, last = last }
    end
    SC.Navigation.resumeBoundedPathSearch = function(job)
        if job.first == older then return "complete", oldPath end
        if job.first == away then return "complete", { away, beside, older, oldPath[2], oldPath[3], entry } end
        return "failed"
    end
    SC.Navigation._fastOpenRouteForRequest = function(first, last, options)
        if first == beside and last == older then
            callsToJoin = callsToJoin + 1
            check(options.maximumSteps == 4 and options.actor == leader
                and options.allowOccupiedFinal == false, "late connection uses the checked four-tile helper")
            return {beside, older}
        end
    end
    SC.Navigation.verifyBoundedPathStart = function(path)
        if path == oldPath then
            verifiedOld = true
            return oldEdgesOpen
        end
        return true
    end
    local function joinPlan()
        return Route.withPreparation(joinPrep, Route.plan, leader, goal)
    end
    local function finishEarlierEntryAt(current)
        leader.x, leader.square = older.x, older
        check(not joinPlan() and Route.advanceLaunchPreparation(joinPrep), "detached-entry case has a prepared graph")
        ready, why = joinPlan()
        check(not ready and why == "DATA_NOT_READY" and joinPrep.pending.kind == "entry",
            "the older square starts a bounded entry proof")
        leader.x, leader.square = current.x, current
        check(Route.advanceLaunchPreparation(joinPrep), "the prior entry proof settles after the actor moves")
    end

    finishEarlierEntryAt(beside)
    ready = joinPlan()
    check(ready and verifiedOld and callsToJoin == 1 and not joinPrep.pending,
        "a moving leader attaches to a short old connector only after rechecking all its edges")
    check(pathOptions.reachabilityOnly == true, "entry admission requests geometric-cost reachability")
    Route.cancelLaunchPreparation(joinPrep)

    oldEdgesOpen, verifiedOld = false, nil
    finishEarlierEntryAt(beside)
    ready, why = joinPlan()
    check(not ready and why == "DATA_NOT_READY" and verifiedOld and joinPrep.pending.kind == "entry",
        "a changed old connector is rejected in favor of a fresh local search")
    Route.cancelLaunchPreparation(joinPrep)

    oldEdgesOpen = true
    finishEarlierEntryAt(away)
    ready, why = joinPlan()
    check(not ready and why == "DATA_NOT_READY" and joinPrep.pending.kind == "road"
        and Route.advanceLaunchPreparation(joinPrep) and lastPoll[3] == away.x,
        "material movement remakes the same road query once from the current actor")
    ready, why = joinPlan()
    check(not ready and why == "DATA_NOT_READY" and joinPrep.pending.kind == "entry",
        "the fresh graph starts its local entry proof")
    leader.x, leader.square = farther.x, farther
    check(Route.advanceLaunchPreparation(joinPrep), "the second local proof settles after another move")
    ready, why = joinPlan()
    check(not ready and why == "DATA_NOT_READY" and joinPrep.pending.kind == "entry",
        "a later stale connector keeps the bounded search and cannot restart the native graph again")
    Route.cancelLaunchPreparation(joinPrep)

    SC.Navigation._fastOpenRouteForRequest = nil
    SC.Navigation.beginBoundedPathSearch, SC.Navigation.resumeBoundedPathSearch = nil, nil
    SC.Navigation.verifyBoundedPathStart = nil
    SCBridge.beginRoadPreparation, SC.Call.static = nil, originalCall
end
check(Route.verifyEntry({ index = 1,
        points = { { x = 70, y = 10, street = "Oak St" } } }, actor) == true,
    "a road entry beyond loaded range is walked in local legs, not refused")
check(Route.verifyEntry({ index = 1,
        points = { { x = 40, y = 10, street = "Oak St" } } }, actor) == false,
    "a nearby road entry still needs a loaded local path")
check(Route.target(route, actor).x == 20, "first leg reaches road entry")
actor.x = 20
check(Route.target(route, actor).x == 20 and route.index == 1,
    "being close to a road point through an interior wall does not advance it")
source.getRoom = function() return nil end
check(Route.target(route, actor).x == 60, "reaching entry advances to road")
check(Route.withinCorridor(route, { { x = 30, y = 10 } }),
    "on-road path remains inside corridor")
check(Route.withinCorridor(route, {
        { x = 30, y = 20 }, { x = 30, y = 23 }, { x = 30, y = 12 } }),
    "exterior reentry may curve around a blocked road verge")
check(not Route.withinCorridor(route, { { x = 30, y = 30 } }),
    "a long detour outside the road corridor is rejected")
check(Route.allowInteriorAccess(route, "search", "outbound", false) == false,
    "a Search team may not cut through an unrelated house between roads")
route.index = 1
check(not Route.allowInteriorAccess(route, "search", "outbound", true),
    "an indoor departure seeks an exterior path to the road entry")
check(not Route.allowInteriorAccess(route, "search", "outbound", false),
    "an outdoor road-entry leg does not cross an unrelated house")
route.index = #route.points + 1
check(Route.allowInteriorAccess(route, "search", "outbound", false),
    "final site access may use the building's door")
route.index = 2
check(not Route.allowInteriorAccess(route, "search", "inbound", true),
    "an indoor return seeks an exterior path before the road")
check(not Route.allowInteriorAccess(route, "search", "inbound", false),
    "road return does not enter an unrelated building")
check(Route.allowInteriorAccess(nil, "search", "outbound", false),
    "legacy straight Search retains its site-approach permission")
check(not Route.allowInteriorAccess(nil, "scout", "outbound", false),
    "ordinary straight Scout keeps exterior travel")
check(Route.allowInteriorAccess(nil, "scout", "inbound", false),
    "the final local return leg can approach a player indoors")
actor.x = 60
check(Route.target(route, actor).x == 90, "junction advances to next road")
actor.x = 90
check(Route.target(route, actor).x == 100, "exit advances to final approach")
check(Route.validDescriptor(Route.descriptor(route, "outbound")),
    "restart descriptor keeps only bounded stable data")
route.index = 2
actor.x = 20
local threats = {}
for index = 1, 12 do
    threats[index] = { x = 35, y = 10,
        visible = true, obstructed = false }
end
local snapshot = { valid = true, reflexTime = 1000, threats = threats }
check(Route.visibleHorde(route, actor, snapshot, 4, 1100) == nil,
    "three zombies per living member does not trigger a detour")
threats[13] = { x = 35, y = 10,
    visible = true, obstructed = false }
local avoid = Route.visibleHorde(route, actor, snapshot, 4, 1100)
check(avoid ~= nil and avoid.x == 35 and avoid.y == 10
        and avoid.radius == 8 and avoid.seen == 13,
    "more than three visible zombies per member identifies a road hazard")
local woundedContacts = {}
for index = 1, 4 do
    woundedContacts[index] = { x = 35, y = 10,
        visible = true, obstructed = false }
end
check(Route.visibleHorde(route, actor,
        { valid = true, reflexTime = 1000, threats = woundedContacts },
        4, 1100) == nil
        and Route.visibleHorde(route, actor,
            { valid = true, reflexTime = 1000, threats = woundedContacts },
            4, 1100, 2).seen == 4,
    "a wounded squad can avoid a smaller road group without changing the ordinary horde threshold")
check(Route.visibleHorde(route, actor, snapshot, 4, 4000) == nil,
    "old sight data cannot change the expedition route")
local scattered = { { x = 35, y = 10,
    visible = true, obstructed = false } }
for index = 2, 13 do
    scattered[index] = { x = 20, y = 25,
        visible = true, obstructed = false }
end
check(Route.visibleHorde(route, actor,
        { valid = true, reflexTime = 1000, threats = scattered },
        4, 1100) == nil,
    "scattered visible contacts do not count as one road horde")
local fartherGroup = { { x = 20, y = 10,
    visible = true, obstructed = false } }
for index = 2, 14 do
    fartherGroup[index] = { x = 44, y = 10,
        visible = true, obstructed = false }
end
local fartherHazard = Route.visibleHorde(route, actor,
    { valid = true, reflexTime = 1000, threats = fartherGroup }, 4, 1100)
check(fartherHazard ~= nil and fartherHazard.seen == 13
        and fartherHazard.x == 44,
    "one closer contact does not hide a larger group along the road")
actor.x = 50
local rearContacts, aheadContacts = {}, {}
for index = 1, 4 do
    rearContacts[index] = { x = 35, y = 10,
        visible = true, obstructed = false }
    aheadContacts[index] = { x = 55, y = 10,
        visible = true, obstructed = false }
end
check(Route.visibleHorde(route, actor,
        { valid = true, reflexTime = 1000, threats = rearContacts },
        1, 1100) == nil
        and Route.visibleHorde(route, actor,
            { valid = true, reflexTime = 1000, threats = aheadContacts },
            1, 1100).seen == 4,
    "only the untraversed road ahead can trigger a horde detour")
actor.x = 20
local detour = Route.plan(actor, { x = 100, y = 10, z = 0 }, true,
    { x = 35, y = 10, radius = 9 })
check(detour ~= nil and Route.validDescriptor(
        Route.descriptor(detour, "outbound")),
    "detour geometry and bounded avoidance survive route description")
check(not Route.withinCorridor(detour, { { x = 35, y = 10 } }),
    "a local shortcut through the visible horde is rejected")
local trailEscape = { points = {}, index = 1,
    avoidance = { x = 35, y = 10, radius = 8 },
    allowEscapeFromAvoidance = true }
check(Route.withinCorridor(trailEscape, {
        { x = 35, y = 12 }, { x = 35, y = 16 }, { x = 35, y = 21 } }),
    "trail return can leave a hazard circle from inside")
check(not Route.withinCorridor(trailEscape, {
        { x = 35, y = 12 }, { x = 35, y = 10 }, { x = 35, y = 21 } }),
    "trail return cannot dive closer to the hazard before escaping")
check(not Route.withinCorridor(trailEscape, {
        { x = 35, y = 12 }, { x = 35, y = 21 }, { x = 35, y = 16 } }),
    "trail return cannot reenter the hazard after escaping")
check(not Route.withinCorridor(trailEscape, {
        { x = 35, y = 21 }, { x = 35, y = 16 } }),
    "trail return cannot enter a hazard from a safe start")
nativeGeometry = "20,10,8,0,Oak St;100,10,8,1,Oak St"
actor.x = 10
local oldRandom = ZombRand
ZombRand = function() return 2 end
local spread = Route.plan(actor, { x = 100, y = 10, z = 0 })
check(spread and #spread.points == 4
        and spread.points[2].width == 8
        and spread.points[4].junction == true,
    "wide street is divided into bounded lane runs without losing junctions")
actor.x = 20
local side = Route.target(spread, actor)
check(side.x > 20 and side.x < 47 and side.y > 10,
    "one chosen lane uses the road width instead of the centerline")
actor.x = 10
local displaced = Route.plan(actor, { x = 100, y = 10, z = 0 })
actor.x = 20
Route.target(displaced, actor)
actor.x = 35
local nextLane = Route.target(displaced, actor)
check(nextLane.x >= 35 and nextLane.y > 10,
    "displacement past the first lane anchor advances to the next anchor")
actor.x = 45
local forwardPoint = Route.target(displaced, actor)
check(forwardPoint.x >= 45,
    "displacement past both lane anchors cannot send the leader backward")
actor.x = 30
check(Route.formationSegment(spread, actor) ~= nil,
    "shared formation receives current road width and heading")
check(Route.skipLane(spread) and Route.target(spread, actor).y == 10,
    "a blocked lane target falls back to the centerline")
actor.x = 10
local threatened = Route.plan(actor, { x = 100, y = 10, z = 0 })
actor.x = 20
check(Route.target(threatened, actor, { threats = { {
        x = 27, y = 14, visible = true, obstructed = false,
    } } }).y == 10,
    "a side lane toward a visible zombie yields to the road center")
spread.index = #spread.points
actor.x = 100
Route.target(spread, actor)
local crossing = Route.takeJunction(spread)
check(crossing and crossing.x == 100 and crossing.street == "Oak St"
        and Route.takeJunction(spread) == nil,
    "crossed junction is emitted once for optional dialogue")
actor.x = 10
ZombRand = function() return 1 end
local center = Route.plan(actor, { x = 100, y = 10, z = 0 })
actor.x = 20
check(Route.target(center, actor).y == 10,
    "center remains one of the randomized road positions")
ZombRand = oldRandom
nativeGeometry = "20.0,10.0,Oak St;60.0,10.0,Oak St;90.0,10.0,Pine Rd"
nativeStatus = "INCOMPLETE_MAP_DATA"
local unavailable, failure = Route.plan(actor, { x = 100, y = 10, z = 0 })
check(unavailable == nil and failure == "INCOMPLETE_MAP_DATA",
    "missing connector cannot become a direct path")
SC.Config._setForTests("expeditionRoadRoutingEnabled", false)
unavailable, failure = Route.plan(actor, { x = 100, y = 10, z = 0 })
check(unavailable == nil and failure == "road_routing_unavailable",
    "public gate keeps unaccepted routing disabled")
nativeStatus = "READY"
local resumed = Route.plan(actor, { x = 100, y = 10, z = 0 }, true)
check(resumed ~= nil,
    "an already saved road mission may safely replan after restart")

do
    local grid, hidden, unloaded = {}, nil, nil
    local cell = {}
    function cell:getGridSquare(x, y)
        local key = x .. ":" .. y
        if key == unloaded then return nil end
        grid[key] = grid[key] or { x = x, y = y, z = 0,
            getRoom = function(square) return square.room end }
        return grid[key]
    end
    local U = SC.GameplayUtil
    U.gridSquare = function(x, y, z) return z == 0 and cell:getGridSquare(x, y) or nil end
    local now = 10000
    U.cell = function() return cell end
    U.nowMs = function() return now end
    U.canSee = function(_, square) return square ~= hidden end
    SC.Senses = { isCompleteObservation = function(snapshot)
        return snapshot and snapshot.complete and now - snapshot.time <= 1500
    end }
    actor.x, actor.y = 10, 10
    local first, last = cell:getGridSquare(10, 10), cell:getGridSquare(22, 10)
    actor.getCurrentSquare = function() return first end
    SC.Navigation.findPath = function(start, finish)
        return { start, cell:getGridSquare(18, 10), finish }
    end
    local distant = { points = { { x = 80, y = 10, z = 0 } }, index = 1 }
    unloaded = "22:10"
    local verified, issue = Route.verifyReturnEntry(distant, actor)
    check(verified == nil and issue == "return_entry_unloaded_or_occupied",
        "a far road anchor cannot supply an unchecked local return leg")
    unloaded = nil
    local path
    verified, _, path = Route.verifyReturnEntry(distant, actor)
    check(verified.x == 22 and path[#path] == last, "a bounded loaded first leg can be verified")
    do
        -- The same proof in slices: one search, kept until it is known.
        local nav, oldFind = SC.Navigation, SC.Navigation.findPath
        local oldBegin, oldResume = nav.beginBoundedPathSearch, nav.resumeBoundedPathSearch
        local begun, slices, search = 0, 0, {}
        nav.findPath = function() error("a search in one go") end
        nav.beginBoundedPathSearch = function(start, finish, options)
            begun = begun + 1
            check(options.nodeBudget == 600 and options.sliceBudgetMs == 6, "the slice has a time limit")
            return { start = start, finish = finish }
        end
        nav.resumeBoundedPathSearch = function(job)
            slices = slices + 1
            if slices % 3 ~= 0 then return "pending", nil, "searching" end
            return "complete", { job.start, cell:getGridSquare(18, 10), job.finish }
        end
        for _ = 1, 2 do
            local none, why = Route.verifyReturnEntry(distant, actor, search)
            check(none == nil and why == "return_entry_searching", "an unfinished search is not a refusal")
        end
        local entry, _, sliced = Route.verifyReturnEntry(distant, actor, search)
        check(entry and entry.x == 22 and sliced[#sliced] == last and begun == 1 and search.job == nil,
            "one search finishes over three frames")
        Route.verifyReturnEntry(distant, actor, search)
        search.source = last
        Route.verifyReturnEntry(distant, actor, search)
        check(begun == 3, "a leader who moved starts a new search")
        -- A way found a moment ago is checked step by step instead of searched again.
        local oldStep, oldEdge = nav._adjacentStepForWorkRoutes, nav._passableEdgeForWorkRoutes
        local known, open, edges = {}, true, 0
        for x = 10, 22 do known[#known + 1] = cell:getGridSquare(x, 10) end
        nav._adjacentStepForWorkRoutes = function() return true end
        nav._passableEdgeForWorkRoutes = function() edges = edges + 1 return open end
        slices = 0
        local _, _, kept = Route.verifyReturnEntry(distant, actor, {}, known)
        check(kept == known and edges == #known - 1 and slices == 0 and begun == 3,
            "an open known way needs no new search")
        open = false
        local _, why = Route.verifyReturnEntry(distant, actor, {}, known)
        check(why == "return_entry_searching" and begun == 4, "a closed step on the known way starts a search")
        nav._adjacentStepForWorkRoutes, nav._passableEdgeForWorkRoutes = oldStep, oldEdge
        nav.findPath, nav.beginBoundedPathSearch, nav.resumeBoundedPathSearch = oldFind, oldBegin, oldResume
    end
    check(Route.stalledReturnPathKey(actor, last, path) == "10:10:0>18:10:0>22:10:0",
        "a generic return signs the complete exact exterior geometry")
    unloaded = "18:10"
    local invalidPath, invalidReason = Route.stalledReturnPathKey(actor, last, path)
    check(not invalidPath and invalidReason == "return_entry_square_unloaded",
        "a streamed-away interior node invalidates exact proof")
    unloaded = nil
    path[2].room = {}
    invalidPath, invalidReason = Route.stalledReturnPathKey(actor, last, path)
    check(not invalidPath and invalidReason == "return_entry_not_exterior",
        "the recovery cannot cut back into a building")
    path[2].room = nil
    invalidPath, invalidReason = Route.stalledReturnPathKey(actor, last, path,
        { points = {}, index = 1, avoidance = { x = 18, y = 10, radius = 2 } })
    check(not invalidPath and invalidReason == "return_entry_crosses_hazard",
        "a different path crossing a retained avoidance area remains unsafe")
    distant.recoveryEntry = verified
    check(Route.target(distant, actor) == verified, "the verified entry steers the first actual leg")
    local snapshot = { complete = true, valid = true, scanComplete = true,
        scanDiscoveryComplete = true, scanVisualComplete = true, time = now, radius = 24,
        threatOverflow = 0, immediateOverflow = 0,
        threats = {}, origin = { x = 10, y = 10, z = 0, square = first } }
    check(Route.returnEntryObserved(actor, path, snapshot, now, 2) == true,
        "SCThreatSet numeric zero overflow admits a fresh seen entry")
    snapshot.immediateOverflow = 1
    check(not Route.returnEntryObserved(actor, path, snapshot, now, 2),
        "SCThreatSet positive immediate overflow defers a return entry")
    snapshot.immediateOverflow = 0
    snapshot.threatOverflow = 2
    check(not Route.returnEntryObserved(actor, path, snapshot, now, 2),
        "SCThreatSet positive threat overflow defers a return entry")
    snapshot.threatOverflow = 0
    check(not Route.returnEntryObserved(actor, path, snapshot, now + 1501, 2), "stale sight cannot resume travel")
    snapshot.threats = { { x = 17, y = 11, visible = true },
        { x = 18, y = 11, visible = true }, { x = 19, y = 11, visible = true } }
    local open, block = Route.returnEntryObserved(actor, path, snapshot, now, 2)
    check(not open and block == "return_entry_horde", "contacts are tested against actual first geometry")
    snapshot.threats = {}
    local hazard = { x = 14, y = 14, radius = 4 }
    local function observe()
        local cursor, status
        for _ = 1, 15 do
            status, cursor = Route.observeReturnClearance(actor, hazard, path, cursor, snapshot)
            if status ~= "pending" then return status end
        end
        return status
    end
    check(observe() == "clear", "SCThreatSet numeric zero overflow admits full old-hazard and path observation")
    snapshot.threatOverflow = 2
    check(observe() == "unobserved", "SCThreatSet positive threat overflow cannot retire the old hazard")
    snapshot.threatOverflow, snapshot.immediateOverflow = 0, 1
    check(observe() == "unobserved", "SCThreatSet positive immediate overflow cannot retire the old hazard")
    snapshot.immediateOverflow = 0
    hidden = cell:getGridSquare(14, 14)
    check(observe() == "unobserved", "one occluded tile keeps the hazard in force")
    hidden, unloaded = nil, "14:14"
    check(observe() == "unobserved", "one unloaded tile keeps the hazard in force")
end
print("EXPEDITION_ROUTE_PASS checks=" .. tostring(checks))
