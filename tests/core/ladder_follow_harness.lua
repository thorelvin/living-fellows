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

-- An ordinary formation slot can pass the movement check while a shelf
-- occupies it or blocks the only way out. Keep those facts local to one
-- update. A changing formation must still use clear floor as soon as it opens.
do
    positioning.reset()
    local free, occupied, boxed = U.isSquareFree, U.squareOccupyingObject, U.isBoxedInByFurniture
    local allowed, furniture, enclosed, reads = {}, {}, {}, {}
    U.isSquareFree = function(at) return allowed[at] == true end
    U.squareOccupyingObject = function(at) return furniture[at] end
    U.isBoxedInByFurniture = function(at)
        reads[at] = (reads[at] or 0) + 1
        return enclosed[at] == true
    end
    local follower = actor("01", square(69, 68, 0))
    actors = { follower }
    local corner, shelf, open = square(65, 65, 0), square(65, 66, 0), square(66, 66, 0)
    primary = actor("player", square(66, 67, 0))
    allowed[shelf], furniture[shelf] = true, {}
    local regroup = { order = "regroup", expeditionCohesionHold = true }
    check(not positioning.formationTarget(follower, primary, regroup, {}),
        "regroup claimed an occupied shelf")
    allowed[corner], enclosed[corner] = true, true
    check(not positioning.formationTarget(follower, primary, command, {}),
        "bootstrap accepted a boxed corner")
    allowed[open] = true
    check(positioning.formationTarget(follower, primary, regroup, {}) == open,
        "regroup missed the clear slot next to the shelf")

    positioning.reset()
    setPosition(primary, corner)
    sample(primary)
    setPosition(primary, square(67, 65, 0))
    tick()
    reads = {}
    local target, detail = positioning.formationTarget(follower, primary, command, {})
    check(detail.mode == "trail" and target == open, "trail or fallback used the boxed breadcrumb")
    check(reads[corner] == 1, "trail fallback inspected the same corner twice")
    enclosed[corner] = nil
    tick()
    check(positioning.formationTarget(follower, primary, command, {}) == corner,
        "a newly open breadcrumb stayed blocked")

    positioning.reset()
    primary = actor("player", square(80, 80, 0))
    function primary:isMoving() return true end
    setPosition(follower, square(80, 84, 0))
    SC.Navigation._fastOpenRouteForRequest = function(from, goal) return { from, goal } end
    U.isSquareFree = free
    local slot, column = positioning.formationTarget(follower, primary, command, {})
    check(slot and column.mode == "open" and column.shape == "column", "missing moving column slot")
    local beside = square(slot.x + 1, slot.y, slot.z)
    allowed = { [slot] = true, [beside] = true }
    U.isSquareFree = function(at) return allowed[at] == true end
    enclosed[slot], reads = true, {}
    tick()
    check(positioning.formationTarget(follower, primary, command, {}) == beside,
        "column fast path or hysteresis retained a blocked slot")
    check(reads[slot] == 1, "column fallback inspected the same slot twice")
    SC.Navigation._fastOpenRouteForRequest = nil
    U.isSquareFree, U.squareOccupyingObject, U.isBoxedInByFurniture = free, occupied, boxed
    positioning.reset()
end

-- Keep a safe place while the leader is working nearby. A doorway is
-- still a column crossing. A full room leaves the tail on its own side.
do
    local room, hall = {}, {}
    local function tile(x, y, inside)
        local at = square(x, y, 0)
        at.room = inside
        function at:getRoom() return self.room end
        function at:isBlockedTo(other) return self.wall == other end
        return at
    end
    local lead, here = tile(100, 100, room), tile(102, 100, room)
    local alternate, hallTile = tile(102, 101, room), tile(98, 100, hall)
    local follower = actor("01", here)
    primary, actors = actor("player", lead), { follower }
    function primary:isMoving() return self.walking == true end
    local free, occupied, boxed = U.isSquareFree, U.squareOccupyingObject, U.isBoxedInByFurniture
    U.isSquareFree = function(at) return at ~= nil and at.room ~= nil end
    U.squareOccupyingObject = function(at) return at.shelf end
    U.isBoxedInByFurniture = function(at) return at.boxed == true end
    SC.Topology.squareHasStairs = function(at) return at.stairs == true end
    SC.Navigation.doorThresholdSquare = function(at) return at.door == true end
    SC.Navigation._fastOpenRouteForRequest = function(from, to) return { from, to } end
    local function choose(order, scene)
        tick()
        return positioning.formationTarget(follower, primary, order or command, scene or {})
    end
    local target, detail = choose()
    check(target == here and detail.mode == "indoor_hold" and positioning.shouldHold(follower, target, detail),
        "nearby safe spot was abandoned")
    primary.walking, primary.x = true, primary.x + 0.3
    target, detail = choose()
    check(target == here and positioning.shouldHold(follower, target, detail),
        "small step by the leader restarted movement")
    primary.walking, primary.x = false, primary.x - 0.3
    local _, danger = choose(nil, { threats = { { visible = true, x = 101, y = 101 } } })
    check(not danger.indoor, "visible threat allowed a casual indoor hold")
    local _, forced = choose({ order = "follow", tacticalTarget = alternate })
    check(not forced.indoor, "indoor hold intercepted a tactical move")
    local _, group = choose({ order = "regroup", expeditionCohesionHold = true })
    check(not group.indoor and group.mode == "regroup", "indoor hold intercepted regroup")

    here.door, follower.y = true, 100.95
    target, detail = choose()
    check(target == alternate and detail.mode == "indoor_space",
        "formation parked on a threshold or crossed rooms for a slot")
    check(not positioning.shouldHold(follower, target, detail), "proximity stopped a step off the threshold")
    here.door, here.stairs = nil, true
    check(choose() == alternate, "formation parked on stairs")
    here.stairs, here.boxed = nil, true
    check(choose() == alternate, "indoor hold kept a boxed tile")
    here.boxed, here.shelf = nil, {}
    check(choose() == alternate, "indoor hold kept a shelf")
    here.shelf = nil
    setPosition(follower, tile(101, 100, room))
    check(choose() ~= follower.square, "indoor hold crowded the leader")
    follower.square.shelf = {}

    positioning.reset()
    setPosition(follower, hallTile)
    local door = tile(99, 100, hall)
    door.door = true
    setPosition(primary, door)
    local state = sample(primary)
    setPosition(primary, lead)
    state.latestPortal = { key = "inside", kind = "door", fromSquare = door, toSquare = lead }
    state.latestPortalAt = time
    target, detail = choose()
    check((target == alternate or target == here) and detail.mode == "trail" and detail.shape == "column",
        "doorway approach lost its column or stopped short")
    alternate.shelf, here.shelf = {}, {}
    target, detail = choose()
    check(target == hallTile and detail.mode == "indoor_hold" and positioning.shouldHold(follower, target, detail),
        "full room did not leave the follower safely outside")
    setPosition(follower, door)
    target, detail = choose()
    check(target == hallTile and detail.mode == "indoor_space", "full room left the follower in the doorway")
    hallTile.wall = door
    target, detail = choose()
    check(not target and detail.mode == "indoor_wait", "no space in either room produced a false route")
    here.shelf = nil
    check(choose() == here, "new space did not admit the waiting follower")

    positioning.reset()
    setPosition(primary, tile(110, 110, room))
    primary.x, primary.y = 110.02, 110.02
    setPosition(follower, tile(115, 110, room))
    for x = 108, 112 do
        for y = 108, 112 do tile(x, y, room) end
    end
    target, detail = choose({ order = "follow", followDistance = 1 }, { player = { actor = primary } })
    local _, gap = U.arrived(primary, target, { targetKind = "square" })
    check(target and detail.mode == "indoor_space" and gap >= 1.25 and gap <= 2,
        "short follow waited in an empty room with the leader between tile centres")

    positioning.reset()
    setPosition(primary, tile(130, 130, room))
    setPosition(follower, tile(135, 130, room))
    local close = tile(132, 130, room)
    local neighbour = actor("02", square(133, 130, 0))
    local scene = { allies = { { actor = neighbour } } }
    check(choose(nil, scene) == follower.square, "indoor landing crowded a neighbour at its centre")
    setPosition(neighbour, square(131, 129, 0))
    check(choose(nil, scene) == close, "a clear landing was rejected by its tile corner")
    SC.Navigation.doorThresholdSquare, SC.Navigation._fastOpenRouteForRequest = nil, nil
    SC.Topology.squareHasStairs = nil
    U.isSquareFree, U.squareOccupyingObject, U.isBoxedInByFurniture = free, occupied, boxed
    positioning.reset()
end

U.idOf, U.movingBlocker, U.isSquareFree = originalId, originalBlocker, originalFree
U.gridSquare, U.registryLiving, U.nowMs = originalGrid, originalLiving, originalTime
SC.Topology, SC.Navigation, SC.Commands = originalTopology, originalNavigation, originalCommands
getSpecificPlayer = originalPlayer
SC_TEST_REPORT = "LADDER_FOLLOW_PASS checks=" .. checks
