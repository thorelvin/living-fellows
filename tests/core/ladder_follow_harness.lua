-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local traffic, positioning, U = SC.NavTraffic, SC.Positioning, SC.GameplayUtil
local time, primary, checks = 1000, nil, 0
local observed, actors, map = {}, {}, {}
local function check(condition, label)
    assert(condition, label)
    checks = checks + 1
end
local function square(x, y, z, floor)
    local key = x .. ":" .. y .. ":" .. z
    local value = map[key]
    if value then return value end
    value = { x = x, y = y, z = z, floor = floor ~= false }
    function value:TreatAsSolidFloor() return self.floor end
    map[key] = value
    return value
end
local function setPosition(actor, at, height)
    actor.x, actor.y, actor.z, actor.square = at.x + 0.5, at.y + 0.5, height or at.z, at
end
local function actor(id, at)
    local value = { id = id }
    function value:getCurrentSquare() return self.square end
    function value:isClimbingLadder() return self.climb == "up" end
    function value:isClimbingDownLadder() return self.climb == "down" end
    function value:isDead() return self.dead == true end
    setPosition(value, at)
    return value
end
local function tick(amount)
    time = time + (amount or 250)
    return time
end

local originalId, originalBlocker, originalFree = U.idOf, U.movingBlocker, U.isSquareFree
local originalGrid, originalLiving, originalTime = U.gridSquare, U.registryLiving, U.nowMs
local originalTopology, originalNavigation, originalCommands = SC.Topology, SC.Navigation, SC.Commands
local originalPlayer = getSpecificPlayer
U.idOf = function(other) return other and other.id end
U.isSquareFree = function(at) return at and at.floor == true end
U.gridSquare = function(x, y, z) return square(math.floor(x), math.floor(y), math.floor(z)) end
U.registryLiving = function() return actors end
U.nowMs = function() return time end
U.movingBlocker = function(at, mover)
    for _, other in ipairs(actors) do
        if other ~= mover and U.sameSquare(at, other) then return other end
    end
end
getSpecificPlayer = function(index) return index == 0 and primary or nil end
local command = { recruited = true, order = "follow", group = "alpha" }
SC.Commands = { peek = function() return command end }
local bottom, middle, top = square(40, 40, 0), square(40, 40, 1, false), square(40, 39, 2)
local link = { key = "ladder:40:40:0:2", bottom = bottom, top = top, x = 40, y = 40,
    dx = 0, dy = -1, facing = "N", upObject = {}, downObject = {} }
SC.Topology = { ladderLink = function(at)
    if U.sameSquare(at, bottom) or U.sameSquare(at, top) then return link end
end }
SC.Navigation = {
    edgeAffordance = function(from, to)
        if not U.sameFloor(from, to) then
            return { kind = "stairs", key = "unverified_floor_change", fromSquare = from, toSquare = to }
        end
    end,
    observeGroupPassage = function(leader, edge, cohort, roster, now)
        observed[#observed + 1] = edge
        return traffic.observeGroupPassage(leader, edge, cohort, roster, now)
    end,
}
local function sample(leader)
    return positioning._sampleLeaderForTests(leader, tick(), actors, "party")
end

-- The native climb records one exact directional passage with no synthetic
-- stair samples during the climb. The transfer is provisional until grounded.
do
    primary = actor("player", bottom)
    local first = actor("01", square(40, 43, 0))
    local second = actor("02", square(41, 43, 0))
    actors = { first, second }
    local state = sample(primary)
    primary.climb = "up"
    setPosition(primary, middle, 1.23)
    sample(primary)
    check(#state.trail == 1 and #observed == 0, "rungs entered ordinary breadcrumb trail")
    local wait1, firstStage = positioning.formationTarget(first, primary, command, {})
    local wait2, secondStage = positioning.formationTarget(second, primary, command, {})
    check(firstStage.mode == "ladder_wait" and secondStage.mode == "ladder_wait",
        "a follower chased an unverified landing")
    check(U.sameFloor(wait1, bottom) and U.distance(wait1, bottom) >= 2
        and U.sameFloor(wait2, bottom) and U.distance(wait2, bottom) >= 2
        and not U.sameSquare(wait1, wait2), "followers shared or blocked the landing")
    primary.climb = nil
    setPosition(primary, top)
    sample(primary)
    check(#state.trail == 2 and #observed == 1, "the completed ladder did not publish precisely one edge")
    local up = observed[1]
    check(up.kind == "ladder" and up.fromSquare == bottom and up.toSquare == top
        and up.ladder == link and up.down == false, "the ascent lost direction or exact geometry")
    local target, formation = positioning.formationTarget(first, primary, command, {})
    check(target == top and formation.portal == up and formation.mode == "ladder_crossing",
        "the follower did not use the exact completed passage")
    check(not positioning.shouldHold(first, target, formation), "cross-floor target was treated as a hold")
    primary.climb = "down"
    setPosition(primary, middle, 1.36)
    sample(primary)
    check(#state.trail == 2 and #observed == 1, "descent rungs entered the trail")
    primary.climb = nil
    setPosition(primary, bottom)
    sample(primary)
    local down = observed[2]
    check(#observed == 2 and down.key == up.key and down.fromSquare == top
        and down.toSquare == bottom and down.down, "opposite directions lost the common physical key")
end

-- A rope and an aborted climb are both negative controls for learning a route.
do
    local source = actor("rope", bottom)
    local originalCount = #observed
    sample(source)
    setPosition(source, middle, 1.4)
    sample(source)
    setPosition(source, top)
    sample(source)
    for index = originalCount + 1, #observed do
        check(observed[index].kind ~= "ladder", "rope or other vertical movement was learned as a ladder")
    end
    local aborting = actor("abort", bottom)
    observed = {}
    sample(aborting)
    aborting.climb = "up"
    sample(aborting)
    aborting.climb = nil
    setPosition(aborting, bottom)
    sample(aborting)
    check(#observed == 0, "return to departure recorded a fictional landing")
    local mismatched = actor("mismatch", bottom)
    sample(mismatched)
    mismatched.climb = "up"
    sample(mismatched)
    mismatched.climb = nil
    setPosition(mismatched, square(40, 38, 2))
    sample(mismatched)
    check(#observed == 0, "wrong ladder landing produced a ladder or stair passage")
end

-- Physical ownership differs from a short horizontal navigation reservation.
-- It survives an expired lease, command cancellation, and the exit animation.
do
    traffic.reset()
    primary = nil
    local climber, other = actor("01", bottom), actor("02", square(42, 39, 2))
    actors = { climber, other }
    check(traffic.reserveLadder(link, climber, {}, tick()), "first ladder lease was refused")
    check(traffic.markLadderStarted(link, climber, bottom, top), "did not retain the native commit")
    climber.climb = "up"
    setPosition(climber, middle, 1.4)
    check(not traffic.releaseLadder(link, climber, true), "queued-cancel override released a physical climb")
    local accepted, reason, wait = traffic.reserveLadder(link, other, { ladderDown = true }, tick(9000))
    check(not accepted and reason == "ladder_waiting" and wait ~= nil and U.distance(wait, top) >= 2,
        "lease expiry let an opposite climber in")
    climber.climb = nil
    setPosition(climber, top)
    check(traffic.pulseLadder(climber, tick()), "landing occupancy was released before clearance")
    check(not traffic.reserveLadder(link, other, { ladderDown = true }, tick()),
        "opposite entry was allowed while the first actor stood on the landing")
    local nextSquare = square(40, 38, 2)
    setPosition(climber, nextSquare)
    climber.y = top.y + 0.01
    check(not traffic.ladderCleared(link, climber)
        and not traffic.reserveLadder(link, other, { ladderDown = true }, tick()),
        "a leading square reference released the ladder while the actor was still on the landing")
    setPosition(climber, nextSquare)
    check(traffic.ladderCleared(link, climber), "a supported step off the landing did not clear it")
    check(traffic.reserveLadder(link, other, { ladderDown = true }, tick()), "safe clearance did not promote the waiter")
end

-- Observing the native primary directly protects the shaft even before a
-- follower has sampled a trail. Idle initial reservations can still be cancelled.
do
    traffic.reset()
    primary = actor("player", middle)
    primary.climb = "down"
    setPosition(primary, middle, 1.6)
    local waiting = actor("01", square(40, 42, 0))
    actors = { waiting }
    check(not traffic.reserveLadder(link, waiting, {}, tick()), "missed the stock primary in the shaft")
    primary.climb = nil
    setPosition(primary, bottom)
    check(not traffic.reserveLadder(link, waiting, {}, tick()), "native primary landing was not reserved")
    setPosition(primary, square(41, 40, 0))
    check(traffic.reserveLadder(link, waiting, {}, tick()), "native primary did not release the clear shaft")
    check(traffic.releaseLadder(link, waiting), "uncommitted queue could not be cancelled")
    check(traffic.reserveLadder(link, waiting, {}, tick()), "cancelled pre-entry reservation blocked retry")
end

do
    traffic.reset()
    primary = actor("player", bottom)
    primary.climb = "up"
    local first = actor("01", square(40, 43, 0))
    local second = actor("02", square(41, 43, 0))
    actors = { first, second }
    local roster = { first, second }
    local intent = { groupParticipants = roster, cohortKey = "party", ladderDown = false }
    check(not traffic.reserveLadder(link, second, intent, tick()), "late member entered ahead of primary")
    check(not traffic.reserveLadder(link, first, intent, tick()), "front member entered ahead of primary")
    primary.climb = nil
    setPosition(primary, square(40, 38, 2))
    check(not traffic.reserveLadder(link, second, intent, tick()), "poll order overrode roster order")
    check(traffic.reserveLadder(link, first, intent, tick()), "roster head did not receive a free shaft")
end

-- A geometrically nearby queue tile may be on the wrong side of a wall.
-- Prefer an open route to the ladder and preserve that reservation while walking.
do
    traffic.reset()
    local waiting = actor("01", square(42, 44, 0))
    local fenced = square(40, 42, 0)
    local reachable = square(41, 42, 0)
    local probes = 0
    actors = { waiting }
    SC.Navigation._fastOpenRouteForRequest = function(from, goal, options)
        probes = probes + 1
        check(options.maximumSteps == 8 and options.ignoreLivingCrowds,
            "staging consulted an unrestricted route search")
        if from == fenced and goal == bottom then return nil end
        if from == reachable and goal == bottom or from == waiting.square and goal == reachable then
            return { from, goal }
        end
    end
    check(traffic.ladderWaitingSquare(link, waiting, bottom, tick(), 1) == reachable,
        "waiting tile across a wall was preferred to the clear approach")
    local firstProbes = probes
    setPosition(waiting, square(41, 43, 0))
    check(traffic.ladderWaitingSquare(link, waiting, bottom, tick(), 1) == reachable
        and probes == firstProbes, "moving toward the wait square triggered a fresh scan")
    SC.Navigation._fastOpenRouteForRequest = nil
end

U.idOf, U.movingBlocker, U.isSquareFree = originalId, originalBlocker, originalFree
U.gridSquare, U.registryLiving, U.nowMs = originalGrid, originalLiving, originalTime
SC.Topology, SC.Navigation, SC.Commands = originalTopology, originalNavigation, originalCommands
getSpecificPlayer = originalPlayer
SC_TEST_REPORT = "LADDER_FOLLOW_PASS checks=" .. checks
