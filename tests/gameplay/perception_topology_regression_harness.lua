-- SPDX-License-Identifier: MIT
-- Real topology/perception code with instrumented native-world boundaries.
local SC, checks = LivingFellows, 0
local U, T, S, Scan = SC.GameplayUtil, SC.Topology, SC.Senses, SC.PerceptionScan
local function check(value, message)
    checks = checks + 1
    assert(value, "perception/topology regression " .. checks .. ": " .. message)
end
local current, calls = 100000, 0
function getTimestampMs() return current end
local nativeCall = U.call
U.call = function(...) calls = calls + 1 return nativeCall(...) end
local grid, zombies = {}, {}
local function square(x, y, z)
    z = z or 0
    local key = x .. ":" .. y .. ":" .. z
    if grid[key] then return grid[key] end
    local value = { x=x, y=y, z=z, objects={}, moving={}, portals={} }
    function value:getX() return self.x end
    function value:getY() return self.y end
    function value:getZ() return self.z end
    function value:getObjects() return self.objects end
    function value:getSpecialObjects() return self.objects end
    function value:getMovingObjects() return self.moving end
    function value:getVehicleContainer() return self.vehicle end
    function value:isSolid() return self.solid == true end
    function value:isSolidTrans() return false end
    function value:TreatAsSolidFloor() return true end
    function value:isFree() return not self.solid end
    function value:isBlockedTo(other) return self.blockAll == true end
    function value:getDoorTo(other) return self.portals[other] end
    function value:getRoom() return self.room end
    function value:has() return false end
    function value:testPathFindAdjacent() return false end
    grid[key] = value
    return value
end
local list = { reads = 0 }
function list:size() return #zombies end
function list:get(index) self.reads = self.reads + 1 return zombies[index + 1] end
local cell = {}
function cell:getGridSquare(x, y, z) return square(math.floor(x), math.floor(y), math.floor(z)) end
function cell:getZombieList() return list end
function getCell() return cell end
local function actor(x, y, z, class)
    local value = { x=x, y=y, z=z or 0, __class=class or "IsoPlayer", data={} }
    function value:getX() return self.x end
    function value:getY() return self.y end
    function value:getZ() return self.z end
    function value:getSquare() return square(math.floor(self.x), math.floor(self.y), math.floor(self.z)) end
    function value:getModData() return self.data end
    function value:getHealth() return 100 end
    function value:isDead() return self.dead == true end
    function value:getVariableBoolean() return false end
    function value:CanSee(target) return target.hidden ~= true end
    return value
end
local observer, origin = actor(0.5, 0.5), square(0, 0)
local function readGrid()
    local passed = 0
    for x = 0, 4 do
        for y = 0, 4 do
            for _, delta in ipairs({{1,0},{0,1},{-1,0},{0,-1},{1,1},{1,-1},{-1,1},{-1,-1}}) do
                for _ = 1, 2 do
                    if T.classifyEdge(observer, square(x,y), square(x+delta[1],y+delta[2]), {}).traversable then
                        passed = passed + 1
                    end
                end
            end
        end
    end
    return passed
end
calls = 0
local plainResult = readGrid()
local plainCalls = calls
calls = 0
local batchedResult = T.withReadBatch(readGrid)
local batchCalls = calls
check(plainResult == 400 and batchedResult == plainResult, "batching preserves all eight-direction edge results")
check(batchCalls < plainCalls * 0.55 and T.lastBatch.hits > 0,
    "read batching removes repeated native topology work without changing passability")
local destination = square(1,0)
local door = { open = true, locked = false }
function door:IsOpen() return self.open end
function door:isLocked() return self.locked end
origin.portals[destination] = door
check(T.withReadBatch(T.classifyEdge, observer, origin, destination, {}).traversable,
    "open door is traversable in one read batch")
door.open, door.locked = false, true
check(not T.withReadBatch(T.classifyEdge, observer, origin, destination, {}).traversable,
    "a door locked between slices cannot retain cached passability")
do
    local room = {}
    local owner = square(20, 20)
    local northSide, westSide = square(20, 19), square(19, 20)
    local player = actor(20.5, 20.5)
    local properties = { GarageDoor = false, InteriorSide = false, forceLocked = false }
    function properties:has(name) return self[name] == true end
    local nativeDoor = { __class = "IsoDoor", north = true, keyId = -1, data = {} }
    function nativeDoor:getSquare() return owner end
    function nativeDoor:getNorth() return self.north end
    function nativeDoor:getProperties() return properties end
    function nativeDoor:getSprite() return { getProperties = function() return properties end } end
    function nativeDoor:getModData() return self.data end
    function nativeDoor:getKeyId() return self.keyId end
    function nativeDoor:isLockedByKey() return self.keyLocked == true end
    function nativeDoor:isPermaLocked() return self.permanent == true end
    function nativeDoor:getLockedByCode() return self.code or 0 end
    function nativeDoor:isLocked() return true end
    function nativeDoor:IsOpen() return false end
    check(nativeDoor.getOppositeSquare == nil,
        "native-shaped door does not invent the optional interface-default Lua method")
    for _, north in ipairs({ true, false }) do
        nativeDoor.north = north
        local opposite = north and northSide or westSide
        opposite.room, owner.room = room, nil
        check(T.doorOpensFromInside(player, nativeDoor, opposite)
                and T.actorCanUnlock(player, nativeDoor, opposite),
            "north/west public orientation resolves a loaded interior opposite square: " .. tostring(north))
        check(not T.actorCanUnlock(player, nativeDoor, owner),
            "the same locked regular door remains closed to its exterior side: " .. tostring(north))
        opposite.portals[owner], owner.portals[opposite] = nativeDoor, nativeDoor
        check(T.classifyEdge(player, opposite, owner, {}).traversable
                and not T.classifyEdge(player, owner, opposite, {}).traversable,
            "live topology shares the native-shaped inside/outside permission: " .. tostring(north))
        opposite.portals[owner], owner.portals[opposite] = nil, nil
        opposite.room = nil
        owner.room = room
        check(T.doorOpensFromInside(player, nativeDoor, owner),
            "the owning room can open its door without an exposed opposite-square method")
        owner.room = nil
    end
    properties.GarageDoor = true
    for _, north in ipairs({ true, false }) do
        nativeDoor.north = north
        local opposite = north and northSide or westSide
        for _, interior in ipairs({ true, false }) do
            properties.InteriorSide = interior
            local allowed, refused = interior and owner or opposite, interior and opposite or owner
            check(T.actorCanUnlock(player, nativeDoor, allowed)
                    and not T.actorCanUnlock(player, nativeDoor, refused),
                "roomless garage respects its native orientation and InteriorSide: "
                    .. tostring(north) .. ":" .. tostring(interior))
        end
    end
    nativeDoor.north, properties.InteriorSide = true, true
    properties.forceLocked = true
    check(not T.actorCanUnlock(player, nativeDoor, owner), "garage side allowance never bypasses forceLocked")
    properties.forceLocked = false
    nativeDoor.data.CustomLock = true
    check(not T.actorCanUnlock(player, nativeDoor, owner), "garage side allowance never bypasses a custom lock")
    nativeDoor.data.CustomLock, nativeDoor.keyLocked = nil, true
    check(not T.actorCanUnlock(player, nativeDoor, owner), "garage side allowance never bypasses a key lock")
    nativeDoor.keyLocked, nativeDoor.keyId = false, 42
    check(not T.actorCanUnlock(player, nativeDoor, owner),
        "a real key ID still requires the actor's matching key before the garage-side exception")
    function player:getInventory()
        return { haveThisKeyId = function(_, id) return id == 42 and {} or nil end }
    end
    check(T.actorCanUnlock(player, nativeDoor, northSide), "a physically held key retains its ordinary permission")
    nativeDoor.keyId, player.getInventory = -1, nil
    nativeDoor.permanent = true
    check(not T.actorCanUnlock(player, nativeDoor, owner), "garage allowance keeps permanent locks closed")
    nativeDoor.permanent, nativeDoor.code = false, 123
    check(not T.actorCanUnlock(player, nativeDoor, owner), "garage allowance keeps code locks closed")
    nativeDoor.code = nil
    local zombie = actor(20.5, 20.5, 0, "IsoZombie")
    check(not T.actorCanUnlock(zombie, nativeDoor, owner), "native garage inside allowance is limited to player-shaped actors")
    local northGetter = nativeDoor.getNorth
    nativeDoor.getNorth = nil
    check(not T.actorCanUnlock(player, nativeDoor, owner), "missing orientation fails closed instead of guessing a garage side")
    nativeDoor.getNorth = northGetter
    properties.GarageDoor = false
    check(not T.actorCanUnlock(player, nativeDoor, owner), "ordinary roomless doors never inherit garage permissions")
end
do
    local zombie = actor(1.5, 0.5, 0, "IsoZombie")
    local originalFacts = SC.ZombieFacts.get
    local factsSquare, factsX = destination, 1.5
    SC.ZombieFacts.get = function()
        return { square = factsSquare, x = factsX, y = 0.5, z = 0,
            floor = 0, posture = "standing", climbing = false,
            attacking = false, target = observer }
    end
    local protected = S._threatRecordForTests(observer, observer, zombie, origin)
    check(protected.safeBarrier == true
            and not SC.ThreatSet.isImmediate(protected, 4, 1.5),
        "a closed door does not make a nearby zombie immediately attackable")
    door.open, door.locked = true, false
    local crossed = S._threatRecordForTests(observer, observer, zombie, origin)
    check(crossed.safeBarrier ~= true
            and SC.ThreatSet.isImmediate(crossed, 4, 1.5),
        "an opened door restores immediate threat classification")
    local originalBarrier = T.barrierBetween
    local highFence = {}
    function highFence:isTallHoppable() return true end
    T.barrierBetween = function(from, to)
        if from == origin and to == destination then return highFence, "fence" end
        return originalBarrier(from, to)
    end
    local fenced = S._threatRecordForTests(observer, observer, zombie, origin)
    check(fenced.safeBarrier == true
            and not SC.ThreatSet.isImmediate(fenced, 4, 1.5),
        "a tall fence keeps the adjacent zombie outside immediate danger")
    zombie.x, factsSquare, factsX = 0.7, origin, 0.7
    local crossedFence = S._threatRecordForTests(observer, observer, zombie, origin)
    check(crossedFence.safeBarrier ~= true
            and SC.ThreatSet.isImmediate(crossedFence, 4, 1.5),
        "a zombie reaching the squad's side of the fence becomes immediate")
    T.barrierBetween = originalBarrier
    SC.ZombieFacts.get = originalFacts
    door.open, door.locked = false, true
end
origin.portals[destination] = nil
destination.vehicle = {}
check(T.withReadBatch(T.classifyEdge, observer, origin, destination, {}).affordance == "vehicle",
    "a newly parked vehicle is read in the next batch")
destination.vehicle = nil
destination.objects = { { __class = "IsoTrap" } }
T.withReadBatch(function()
    check(not T.classifyEdge(observer, origin, destination, {}).traversable
            and T.classifyEdge(observer, origin, destination, {allowHazards=true}).traversable,
        "emergency hazard policy never shares an ordinary-safe memo entry")
end)
destination.objects = {}
check(not pcall(T.withReadBatch, function()
    T.classifyEdge(observer, origin, destination, {})
    error("fixture interruption")
end), "a failed read slice propagates failure")
destination.solid = true
check(not T.classifyEdge(observer, origin, destination, {}).traversable,
    "failure releases its memo before the next world read")
destination.solid = false
(function()
    local savedOccupying = U.squareOccupyingObject
    U.squareOccupyingObject = function(candidate)
        if candidate == destination then return {} end
        return nil
    end
    check(not T.withReadBatch(T.classifyEdge, observer, origin, destination, {}).traversable,
        "a tile whose centre is occupied by furniture is not a route edge")
    U.squareOccupyingObject = savedOccupying
    check(T.withReadBatch(T.classifyEdge, observer, origin, destination, {}).traversable,
        "moving furniture clears the edge on the next read batch")
end)()

local function testNativeFastPaths()
-- Protocol-8 edge facts are authoritative only inside the synchronous read
-- batch. Prove the native table is consumed, reused and discarded before the
-- following world read rather than merely being populated beside the Lua path.
local originalSCBridge = SCBridge
local edgeFactCalls = 0
SCBridge = {
    fillEdgeFacts = function(_, fromSquare, toSquare, out)
        edgeFactCalls = edgeFactCalls + 1
        for key in pairs(out) do out[key] = nil end
        out.tree, out.fire, out.brokenGlass = false, false, false
        out.squareFree = true
        out.barrierKind = "open"
        out.nativeBlocked = false
        out.stairsFrom, out.stairsTo = false, false
        out.slopeFrom, out.slopeTo = false, false
        return true
    end,
}
destination.solid = true
local nativeOpen = T.withReadBatch(function()
    local first = T.classifyEdge(observer, origin, destination, {})
    local second = T.classifyEdge(observer, origin, destination, {})
    return first, second
end)
check(nativeOpen.traversable == true and edgeFactCalls == 1,
    "protocol-8 edge facts drive one cached classification inside a read batch")
SCBridge = originalSCBridge
check(not T.withReadBatch(T.classifyEdge, observer, origin, destination, {}).traversable,
    "native edge facts never survive into a later read batch")
destination.solid = false

-- A body on the square fails native isFree(true). Only a teammate or the
-- player is moving traffic; a zombie standing there remains a blocked edge,
-- or a column route that ignores crowd cost would plan straight through it.
local savedBlocker, blockerKind = U.movingBlocker, "zombie_crowd"
U.movingBlocker = function() return {}, blockerKind end
SCBridge = { fillEdgeFacts = function(_, _, _, out)
    for key in pairs(out) do out[key] = nil end
    out.tree, out.fire, out.brokenGlass = false, false, false
    out.squareFree = false
    out.barrierKind = "open"
    out.nativeBlocked = false
    out.stairsFrom, out.stairsTo = false, false
    out.slopeFrom, out.slopeTo = false, false
    return true
end }
check(not T.withReadBatch(T.classifyEdge, observer, origin, destination, {}).traversable,
    "a zombie standing on a square keeps the native blocked edge")
blockerKind = "companion_crowd"
check(T.withReadBatch(T.classifyEdge, observer, origin, destination, {}).traversable == true,
    "a teammate on the square stays dynamic traffic for the route")
U.movingBlocker = savedBlocker
SCBridge = originalSCBridge

-- A coherent protocol-8 zombie copy is immediately complete and shared for
-- its 250 ms cadence. Overflow must reject a partial prefix and use the sliced
-- roster, which cannot claim negative evidence from the discarded prefix.
local bulkNear = actor(3, 2, 0, "IsoZombie")
local bulkFar = actor(200, 200, 0, "IsoZombie")
local bulkCalls = 0
SCBridge = {
    fillZombieSnapshot = function(out, maximum)
        bulkCalls = bulkCalls + 1
        for key in pairs(out) do out[key] = nil end
        local values = { bulkNear, bulkNear.x, bulkNear.y, bulkNear.z,
            bulkFar, bulkFar.x, bulkFar.y, bulkFar.z }
        for index, value in ipairs(values) do out[index] = value end
        return 2
    end,
}
Scan.reset()
current = current + 300
local bulkState = {}
local bulkResult, bulkMeta = Scan.nativeCandidates(observer, bulkState, 24, 64)
check(#bulkResult == 1 and bulkResult[1] == bulkNear
        and bulkMeta.freshComplete == true and bulkCalls == 1
        and bulkState.nativeRosterSource[1] == bulkNear
        and bulkState.nativeRosterSource[2] == bulkNear.x,
    "protocol-8 coherent flat snapshot publishes nearby threats without per-zombie wrappers")
current = current + 100
Scan.nativeCandidates(observer, {}, 24, 64)
check(bulkCalls == 1, "protocol-8 zombie snapshot is shared during its 250 ms cadence")

-- Producer sequence numbers advance twice as fast as an ordinary observer. A
-- stable identity revision must therefore let 129 and 1000 distant entries
-- finish without chasing the newest publication forever. The current spatial
-- supplement still exposes a same-identity zombie that moves into range.
local cadenceRoster = {}
local function publishCadenceRoster(out)
    bulkCalls = bulkCalls + 1
    for key in pairs(out) do out[key] = nil end
    for index, value in ipairs(cadenceRoster) do
        local base = (index - 1) * 4 + 1
        out[base], out[base + 1], out[base + 2], out[base + 3] =
            value, value.x, value.y, value.z
    end
    return #cadenceRoster
end
SCBridge.fillZombieSnapshot = publishCadenceRoster
for index = 1, 129 do cadenceRoster[index] = actor(100 + index, 100, 0, "IsoZombie") end
Scan.reset()
local cadenceState, cadenceMeta = {}, nil
for pulse = 1, 2 do
    current = current + 500
    _, cadenceMeta = Scan.nativeCandidates(observer, cadenceState, 24, 64)
end
check(cadenceMeta.complete == true and cadenceMeta.freshComplete == true
        and cadenceMeta.cycle ~= cadenceMeta.publishedCycle,
    "129 unchanged distant zombies eventually certify clearance across newer producer cycles")

cadenceRoster = {}
for index = 1, 1000 do cadenceRoster[index] = actor(100 + index, 120, 0, "IsoZombie") end
Scan.reset()
cadenceState, cadenceMeta = {}, nil
for pulse = 1, 8 do
    current = current + 500
    _, cadenceMeta = Scan.nativeCandidates(observer, cadenceState, 24, 64)
end
check(cadenceMeta.complete == true and cadenceMeta.freshComplete == true,
    "1000 unchanged distant zombies obtain bounded fresh negative evidence")
current = current + 500
local heldResult, heldMeta = Scan.nativeCandidates(observer, cadenceState, 24, 64)
check(#heldResult == 0 and heldMeta.freshComplete == true,
    "unchanged completed bulk evidence remains continuously usable")

local movedNear = cadenceRoster[1000]
movedNear.x, movedNear.y = 2, 2
current = current + 500
local movedResult, movedMeta = Scan.nativeCandidates(observer, cadenceState, 24, 64)
check(movedResult[1] == movedNear and movedMeta.freshComplete == true,
    "the current spatial supplement discovers same-identity movement into range")

local replacementNear = actor(3, 2, 0, "IsoZombie")
cadenceRoster[1000] = replacementNear
current = current + 500
local replacementResult, replacementMeta = Scan.nativeCandidates(
    observer, cadenceState, 24, 64)
check(replacementResult[1] == replacementNear
        and replacementMeta.freshComplete ~= true,
    "same-count identity replacement invalidates negative evidence and exposes the newcomer (found="
        .. tostring(replacementResult[1] == replacementNear) .. ", fresh="
        .. tostring(replacementMeta.freshComplete) .. ")")

-- A coherent native producer may publish faster than an observer can consume
-- its bounded 64-entry candidate queue. Delivered identities must remain part
-- of the same fair assignment until the tail has received one evaluation.
local function verifyLocalCoverage(amount)
    cadenceRoster = {}
    for index = 1, amount do
        cadenceRoster[index] = actor(2 + (index % 20) * 0.03,
            2 + (math.floor(index / 20) % 20) * 0.03, 0, "IsoZombie")
    end
    Scan.reset()
    local state, seen, seenCount, meta = {}, {}, 0, nil
    local peakInspected = 0
    local maximumPulses = math.ceil(amount / 12) + 4
    for _ = 1, maximumPulses do
        current = current + 500
        local result
        result, meta = Scan.nativeCandidates(observer, state, 24, 64)
        peakInspected = math.max(peakInspected, tonumber(meta.inspected) or 0)
        for _, candidate in ipairs(result) do
            if not seen[candidate] then
                seen[candidate], seenCount = true, seenCount + 1
            end
        end
        if seenCount == amount and meta.freshComplete == true then break end
    end
    check(seenCount == amount and meta.freshComplete == true,
        tostring(amount) .. " local native candidates receive bounded fair evaluation (seen="
            .. tostring(seenCount) .. ", pending=" .. tostring(meta and meta.pending)
            .. ", fresh=" .. tostring(meta and meta.freshComplete) .. ")")
    check(peakInspected <= (SC.GameplayUtil.config(
            "perceptionNativeRosterQueryPerSlice") or 128),
        tostring(amount) .. " local spatial candidates obey the per-slice inspection budget")
end
verifyLocalCoverage(65)
verifyLocalCoverage(128)
verifyLocalCoverage(1000)

-- The spatial bucket walk shares both the query budget and deadline with the
-- fallback roster walk. Its exact bucket/entry cursor must survive the yield.
Scan.reset()
cadenceRoster = {}
for index = 1, 1000 do
    cadenceRoster[index] = actor(2 + (index % 20) * 0.03,
        2 + (math.floor(index / 20) % 20) * 0.03, 0, "IsoZombie")
end
current = current + 500
local spatialDeadlineState = {}
local function expiredSpatialClock() return current + 100 end
local spatialDeadlineResult, spatialDeadlineMeta = Scan.nativeCandidates(
    observer, spatialDeadlineState, 24, 64, current, expiredSpatialClock)
check(spatialDeadlineMeta.inspected == 4
        and spatialDeadlineMeta.spatialComplete == false
        and spatialDeadlineMeta.freshComplete == false
        and #spatialDeadlineResult == 4,
    "expired spatial admission performs only its bounded four-entry progress floor")
local observerX, observerY = observer.x, observer.y
observer.x, observer.y = 1000, 1000
current = current + 500
local movedObserverResult, movedObserverMeta = Scan.nativeCandidates(
    observer, spatialDeadlineState, 24, 64)
check(#movedObserverResult == 0 and movedObserverMeta.spatialComplete == true
        and movedObserverMeta.freshComplete == true,
    "observer movement resets the spatial cursor and discards its old queued candidates")
observer.x, observer.y = observerX, observerY

-- Malformed native coordinates are rejected as a whole; the discarded flat
-- prefix must never be accepted merely because the helper returned success.
SCBridge.fillZombieSnapshot = function(out)
    for key in pairs(out) do out[key] = nil end
    out[1], out[2], out[3], out[4] = bulkNear, { boxed = true }, bulkNear.y, bulkNear.z
    return 1
end
zombies = { bulkFar }
Scan.reset()
current = current + 500
local malformedReads = list.reads
local malformedResult, malformedMeta = Scan.nativeCandidates(observer, {}, 24, 64)
check(#malformedResult == 0 and malformedMeta.freshComplete ~= true
        and list.reads > malformedReads,
    "malformed native numeric output falls back without publishing negative evidence")

local discardedPrefix = actor(2, 2, 0, "IsoZombie")
SCBridge.fillZombieSnapshot = function(out, maximum)
    bulkCalls = bulkCalls + 1
    for key in pairs(out) do out[key] = nil end
    out[1], out[2], out[3], out[4] = discardedPrefix, 2, 2, 0
    out.requiredCount = maximum + 1
    return -2
end
zombies = { bulkFar }
Scan.reset()
current = current + 300
local overflowReads = list.reads
local overflowResult, overflowMeta = Scan.nativeCandidates(observer, {}, 24, 64)
check(#overflowResult == 0 and overflowMeta.freshComplete ~= true
        and list.reads > overflowReads,
    "protocol-8 overflow discards its prefix and falls back without false negative proof")
SCBridge = originalSCBridge
Scan.reset()
end
testNativeFastPaths()

local job = T.newEscapeSearch(observer, origin, {nodeBudget=64, radius=5})
local timeReads = 0
local raw, exits, meta = T.resumeEscapeSearch(job, 24, 1, function()
    timeReads = timeReads + 1 return 100
end)
check(meta.used == 4 and #raw == 4 and not meta.complete,
    "expired emergency deadline still establishes four neighbors, then yields")
local pulses = 1
repeat
    raw, exits, meta = T.resumeEscapeSearch(job, 24)
    check(meta.used <= 24, "each escape continuation respects its edge quota")
    pulses = pulses + 1
until meta.complete or pulses > 20
check(meta.complete and #raw > 20 and pulses > 1, "bounded continuations complete a useful deeper escape map")
local deepNode
for _, node in ipairs(raw) do
    if (tonumber(node.distance) or 0) >= 2 then deepNode = node break end
end
check(deepNode ~= nil and T.validateEscapeNode(observer, deepNode, {}),
    "a completed escape node retains a live-verifiable parent route")

local function routeNode(parent, x, y, distance)
    return {
        square = square(x, y), x = x, y = y, z = 0,
        fromSquare = parent.square, parent = parent,
        distance = distance, traversalCost = distance,
    }
end
local corridorRoot = { square = origin, x = 0, y = 0, z = 0, distance = 0 }
local exposedOne = routeNode(corridorRoot, 1, 0, 1)
local exposedTwo = routeNode(exposedOne, 1, 1, 2)
local exposedThree = routeNode(exposedTwo, 1, 2, 3)
local exposedFour = routeNode(exposedThree, 1, 3, 4)
local exposedEnd = routeNode(exposedFour, 0, 3, 5)
local shelteredOne = routeNode(corridorRoot, -1, 0, 1)
local shelteredTwo = routeNode(shelteredOne, -1, -1, 2)
local shelteredThree = routeNode(shelteredTwo, -1, -2, 3)
local shelteredFour = routeNode(shelteredThree, -1, -3, 4)
local shelteredEnd = routeNode(shelteredFour, 0, -3, 5)
local corridorState = {
    escapeImmediateCount = 1,
    escapeTopology = {
        raw = { exposedEnd, shelteredEnd }, exits = {}, complete = true,
        originKey = U.squareKey(origin), signature = "corridor-fixture",
        computedAt = current, processed = 10,
    },
}
local corridorThreat = actor(5, 0, 0, "IsoZombie")
local savedValidatedCandidateLimit = SC.Config._overrides.escapeValidatedCandidateLimit
SC.Config._overrides.escapeValidatedCandidateLimit = 2
local corridorCandidates = S._collectEscapeSquaresForTests(observer, {
    { actor = corridorThreat, x = 5, y = 0, z = 0 },
}, corridorState, current, 1)
SC.Config._overrides.escapeValidatedCandidateLimit = savedValidatedCandidateLimit
check(#corridorCandidates == 2
        and corridorCandidates[1].square == shelteredEnd.square
        and corridorCandidates[1].danger == 0
        and corridorCandidates[1].corridorDanger == 0
        and corridorCandidates[2].danger == 0
        and corridorCandidates[2].corridorDanger == 1,
    "escape scoring rejects an empty endpoint whose actual parent corridor brushes a zombie")

SC.Config._overrides.escapeValidatedCandidateLimit = 2
local twoThreatCandidates = S._collectEscapeSquaresForTests(observer, {
    { actor = corridorThreat, x = 5, y = 0, z = 0 },
    { actor = actor(5, 1, 0, "IsoZombie"), x = 5, y = 1, z = 0 },
}, corridorState, current, 1)
SC.Config._overrides.escapeValidatedCandidateLimit = savedValidatedCandidateLimit
check(#twoThreatCandidates == 2
        and twoThreatCandidates[1].square == shelteredEnd.square
        and twoThreatCandidates[1].corridorDanger == 0
        and twoThreatCandidates[2].square == exposedEnd.square
        and twoThreatCandidates[2].danger == 0
        and twoThreatCandidates[2].corridorDanger == 2,
    "shared corridor traversal counts each distinct threat once without endpoint danger")

deepNode.square.vehicle = {}
check(not T.validateEscapeNode(observer, deepNode, {}),
    "a vehicle inserted on an earlier escape result invalidates that route")
local blockerState = {
    escapeImmediateCount = 1,
    escapeTopology = {
        raw = { deepNode }, exits = {}, complete = true,
        originKey = U.squareKey(origin), signature = "fixture", computedAt = current,
        processed = 1,
    },
}
local blockedCandidates = S._collectEscapeSquaresForTests(observer,
    { { actor = actor(-1, 0.5, 0, "IsoZombie"), x = -1, y = 0.5, z = 0 } },
    blockerState, current, 1)
check(#blockedCandidates == 0,
    "a stale cached escape square is never exposed after blocker insertion")
deepNode.square.vehicle = nil

local doorA, doorB = { open = true, locked = false }, { open = true, locked = false }
function doorA:IsOpen() return self.open end
function doorA:isLocked() return self.locked end
function doorB:IsOpen() return self.open end
function doorB:isLocked() return self.locked end
local corridorMiddle, corridorEnd = square(1, 0), square(2, 0)
origin.portals[corridorMiddle], corridorMiddle.portals[corridorEnd] = doorA, doorB
local rootNode = { square = origin }
local middleNode = { square = corridorMiddle, fromSquare = origin, parent = rootNode }
local endNode = { square = corridorEnd, fromSquare = corridorMiddle, parent = middleNode }
local portalJob = {
    portals = {
        { object = doorA, fromSquare = origin, toSquare = corridorMiddle,
            signature = T.objectStateSignature(doorA) },
        { object = doorB, fromSquare = corridorMiddle, toSquare = corridorEnd,
            signature = T.objectStateSignature(doorB) },
    },
}
local validationClockReads = 0
local valid, validationComplete = T.escapeSearchValid(portalJob, 1, function()
    validationClockReads = validationClockReads + 1
    return validationClockReads
end)
check(valid and not validationComplete,
    "two-portal cache validation yields with a resumable deadline cursor")
doorA.open, doorA.locked = false, true
valid, validationComplete = T.escapeSearchValid(portalJob)
check(valid and validationComplete and not T.validateEscapeNode(observer, endNode, {}),
    "final selected-route validation catches an early portal changed across validation slices")
doorA.open, doorA.locked = true, false
origin.portals[corridorMiddle], corridorMiddle.portals[corridorEnd] = nil, nil
local inner, outer = square(1,0), square(2,0)
door.open, door.locked = true, false
inner.portals[outer] = door
local changingJob = T.newEscapeSearch(observer, origin, {nodeBudget=64, radius=5})
T.resumeEscapeSearch(changingJob, 8)
check(#changingJob.portals == 1, "an escape continuation tracks the actual door beyond its origin")
door.open, door.locked = false, true
raw, exits, meta = T.resumeEscapeSearch(changingJob, 8)
check(meta.invalidated and #raw == 0 and not T.escapeSearchValid(changingJob),
    "a deeper door closed between escape slices invalidates the partial route")
inner.portals[outer] = nil

local runtime = {}
local quiet = S.snapshot(observer, nil, runtime)
check(quiet.threatCount == 0 and #quiet.escapeSquares == 0 and runtime.senses.escapeSearch == nil,
    "quiet companions skip combat escape geometry entirely")
-- Off-axis 20-tile contacts were outside the old radius and starved by near/ray
-- grid scheduling. Native-list discovery must reach them without weakening LOS.
for index = 1, 160 do zombies[index] = actor(100 + index, 100, 0, "IsoZombie") end
local distant = actor(12.5,16.5,0,"IsoZombie")
local hidden = actor(20.5,0.5,0,"IsoZombie") hidden.hidden = true
local upstairs = actor(0.5,20.5,1,"IsoZombie")
local tooFar = actor(25.5,0.5,0,"IsoZombie")
zombies[161], zombies[162], zombies[163], zombies[164] = distant, hidden, upstairs, tooFar
local seenAt, snapshot = nil, quiet
for pulse = 1, 5 do
    current = current + 100
    local before = list.reads
    snapshot = S.refreshImmediate(observer, nil, snapshot, runtime)
    check(list.reads - before <= 64, "native distant discovery is cursor-bounded per reflex")
    for _, threat in ipairs(snapshot.threats) do
        check(threat.actor ~= hidden and threat.actor ~= upstairs and threat.actor ~= tooFar,
            "walls, floors, and visual radius remain strict")
        if threat.actor == distant then seenAt = seenAt or pulse * 100 end
    end
end
check(seenAt ~= nil and seenAt <= 300, "off-axis twenty-tile zombie is acquired within three bounded pulses")
check((snapshot.heardThreatCount or 0) == 0, "extended sight does not extend distant hearing")
distant.hidden = true
current = current + 100
snapshot = S.refreshImmediate(observer, nil, snapshot, runtime)
check(snapshot.threatCount == 0, "a newly blocked visual contact is removed on the next reflex")

-- The LOS budget is applied as a resumable candidate window. A dozen closer
-- contacts behind a wall must not permanently mask the visible thirteenth one
-- every time the native list wraps.
local occluded = {}
for index = 1, 12 do
    occluded[index] = actor(index, 0.5, 0, "IsoZombie")
    occluded[index].hidden = true
end
local visibleTail = actor(20.5, 0.5, 0, "IsoZombie")
zombies = occluded
zombies[13] = visibleTail
local starvationRuntime = {}
current = current + 100
local starvationSnapshot = S.snapshot(observer, nil, starvationRuntime)
check(starvationSnapshot.threatCount == 0,
    "the first bounded LOS window contains only the nearer occluded contacts")
current = current + 100
starvationSnapshot = S.refreshImmediate(observer, nil, starvationSnapshot, starvationRuntime)
local tailSeen = false
for _, threat in ipairs(starvationSnapshot.threats or {}) do
    if threat.actor == visibleTail then tailSeen = true end
end
check(tailSeen and starvationRuntime.senses.nativeDiscovery.pending == 0,
    "a visible candidate behind a full occluded window is resumed, not starved")

-- More established contacts than the LOS slice may contain must not blink out.
-- The actual combat target is reserved even when it is not the nearest record,
-- while the remaining validation tail resumes ahead of already checked actors.
local crowd, crowdRecords = {}, {}
for index = 1, 24 do
    local angle = index * math.pi * 2 / 24
    local range = 5 + index * 0.4
    crowd[index] = actor(observer.x + math.cos(angle) * range,
        observer.y + math.sin(angle) * range, 0, "IsoZombie")
    local dx, dy = crowd[index].x - observer.x, crowd[index].y - observer.y
    local distanceSq = dx * dx + dy * dy
    crowdRecords[index] = {
        actor = crowd[index], square = crowd[index]:getSquare(),
        x = crowd[index].x, y = crowd[index].y, z = 0,
        distanceSq = distanceSq, distance = math.sqrt(distanceSq),
        visible = true, obstructed = false, score = 40 - index,
        attacking = false, targeting = false, grounded = false,
        posture = "standing", visualValidatedAt = current,
    }
end
zombies = crowd
local crowdSnapshot = {
    valid = true, time = current, threats = crowdRecords,
    stealthThreats = crowdRecords, groundedThreats = {},
    immediateAttackers = {}, fencedThreats = {}, nearestThreat = crowdRecords[1],
    threatCount = #crowdRecords, pressure = #crowdRecords * 0.35,
    escapeSquares = {}, exits = {}, sounds = {}, allies = {}, protectedActors = {},
    player = { available = false, danger = 0 },
}
local crowdRuntime = { senses = { current = crowdSnapshot }, combatTarget = crowd[24] }
local originalObserverCanSee = observer.CanSee
function observer:CanSee(target)
    target.losChecks = (target.losChecks or 0) + 1
    return originalObserverCanSee(self, target)
end
crowd[24].hidden = true
current = current + 100
crowdSnapshot = S.refreshImmediate(observer, nil, crowdSnapshot, crowdRuntime)
local hiddenCommittedRetained = false
local resumedActor
for _, record in ipairs(crowdSnapshot.threats or {}) do
    if record.actor == crowd[24] then hiddenCommittedRetained = true end
    if record.visualDeferred == true then resumedActor = resumedActor or record.actor end
end
check(not hiddenCommittedRetained and (crowd[24].losChecks or 0) == 1,
    "a non-nearest committed combat target is force-revalidated in the same pulse")
check(crowdSnapshot.threatCount == 23 and resumedActor ~= nil
        and crowdSnapshot.reflexVisualDeferred > 0,
    "fresh established contacts survive one bounded deferred LOS pulse without flicker")
local resumedBefore = resumedActor.losChecks or 0
crowdRuntime.combatTarget = nil
current = current + 100
crowdSnapshot = S.refreshImmediate(observer, nil, crowdSnapshot, crowdRuntime)
check((resumedActor.losChecks or 0) > resumedBefore,
    "the persistent LOS queue resumes its deferred tail before recycling checked contacts")

local closeActors, closeRecords = {}, {}
for index = 1, 13 do
    local angle = index * math.pi * 2 / 13
    closeActors[index] = actor(observer.x + math.cos(angle) * 1.4,
        observer.y + math.sin(angle) * 1.4, 0, "IsoZombie")
    closeRecords[index] = {
        actor = closeActors[index], square = closeActors[index]:getSquare(),
        x = closeActors[index].x, y = closeActors[index].y, z = 0,
        distanceSq = 1.96, distance = 1.4, visible = true, obstructed = false,
        attacking = false, targeting = false, grounded = false,
        posture = "standing", score = 50 - index, visualValidatedAt = current,
    }
end
zombies = closeActors
local closeSnapshot = {
    valid = true, time = current, threats = closeRecords, stealthThreats = closeRecords,
    groundedThreats = {}, immediateAttackers = closeRecords, fencedThreats = {},
    nearestThreat = closeRecords[1], threatCount = 13, pressure = 19.5,
    escapeSquares = {}, exits = {}, sounds = {}, allies = {}, protectedActors = {},
    player = { available = false, danger = 0 },
}
local closeRuntime = { senses = { current = closeSnapshot } }
current = current + 100
closeSnapshot = S.refreshImmediate(observer, nil, closeSnapshot, closeRuntime)
check((closeActors[13].losChecks or 0) == 0
        and #(closeRuntime.senses.visualValidationQueue or {}) >= 1,
    "the urgent hard cap defers rather than drops contact thirteen")
current = current + 100
closeSnapshot = S.refreshImmediate(observer, nil, closeSnapshot, closeRuntime)
check((closeActors[13].losChecks or 0) > 0,
    "deferred urgent contacts rotate ahead of the sustained immediate set")

local established, establishedRecords, newcomers = {}, {}, {}
for index = 1, 20 do
    local angle = index * math.pi * 2 / 20
    local range = 6 + index * 0.2
    established[index] = actor(observer.x + math.cos(angle) * range,
        observer.y + math.sin(angle) * range, 0, "IsoZombie")
    establishedRecords[index] = {
        actor = established[index], square = established[index]:getSquare(),
        x = established[index].x, y = established[index].y, z = 0,
        distanceSq = range * range, distance = range,
        visible = true, obstructed = false, attacking = false, targeting = false,
        grounded = false, posture = "standing", score = 60 - index,
        visualValidatedAt = current,
    }
end
for index = 1, 20 do
    local angle = (index + 0.5) * math.pi * 2 / 20
    local range = 13 + index * 0.2
    newcomers[index] = actor(observer.x + math.cos(angle) * range,
        observer.y + math.sin(angle) * range, 0, "IsoZombie")
end
established[20].x, established[20].y = observer.x + 1.2, observer.y
square(1, 0).moving = { established[20] }
zombies = {}
for _, value in ipairs(established) do zombies[#zombies + 1] = value end
for _, value in ipairs(newcomers) do zombies[#zombies + 1] = value end
local mixedSnapshot = {
    valid = true, time = current, threats = establishedRecords,
    stealthThreats = establishedRecords, groundedThreats = {},
    immediateAttackers = {}, fencedThreats = {}, nearestThreat = establishedRecords[1],
    threatCount = 20, pressure = 7, escapeSquares = {}, exits = {}, sounds = {},
    allies = {}, protectedActors = {}, player = { available = false, danger = 0 },
}
local mixedRuntime = { senses = { current = mixedSnapshot } }
local movedChecks = established[20].losChecks or 0
local establishedSet, hadDeferredEstablished, acquiredNew = {}, false, false
local minimumEstablishedRetained = #established
for _, value in ipairs(established) do establishedSet[value] = true end
for pulse = 1, 5 do
    current = current + 100
    mixedSnapshot = S.refreshImmediate(observer, nil, mixedSnapshot, mixedRuntime)
    local retainedThisPulse = 0
    for _, record in ipairs(mixedSnapshot.threats or {}) do
        if establishedSet[record.actor] then
            retainedThisPulse = retainedThisPulse + 1
            if record.visualDeferred == true then hadDeferredEstablished = true end
        end
        for _, newcomer in ipairs(newcomers) do
            if record.actor == newcomer then acquiredNew = true break end
        end
    end
    minimumEstablishedRetained = math.min(minimumEstablishedRetained, retainedThisPulse)
end
local allEstablishedValidated = true
for _, value in ipairs(established) do
    if (value.losChecks or 0) <= 0 then allEstablishedValidated = false break end
end
check((established[20].losChecks or 0) > movedChecks,
    "an established ordinary contact entering melee is promoted to urgent that pulse")
check(hadDeferredEstablished and acquiredNew and allEstablishedValidated
        and minimumEstablishedRetained >= 16,
    "mixed contacts retain most established pressure and give every old and new cohort fair LOS turns")
square(1, 0).moving = {}

local dense = {}
for index = 1, 200 do dense[index] = actor(0.75, 0.75, 0, "IsoZombie") end
zombies, origin.moving = dense, dense
local denseSnapshot = {
    valid = true, time = current, threats = {}, stealthThreats = {},
    groundedThreats = {}, immediateAttackers = {}, fencedThreats = {},
    threatCount = 0, pressure = 0, escapeSquares = {}, exits = {}, sounds = {},
    allies = {}, protectedActors = {}, player = { available = false, danger = 0 },
}
local denseRuntime = { senses = { current = denseSnapshot } }
local denseReads = list.reads
current = current + 100
denseSnapshot = S.refreshImmediate(observer, nil, denseSnapshot, denseRuntime)
local denseLos = 0
for _, value in ipairs(dense) do denseLos = denseLos + (value.losChecks or 0) end
check(denseLos <= 12 and list.reads - denseReads <= 64
        and #(denseRuntime.senses.visualValidationQueue or {}) <= 64,
    "two hundred close candidates keep LOS, discovery, and deferred queues hard-bounded")
origin.moving = {}

local clutter = {}
for index = 1, 60 do clutter[index] = actor(0.7, 0.7, 0, "IsoPlayer") end
local clutterAttacker = actor(1.1, 0.5, 0, "IsoZombie")
clutter[#clutter + 1] = clutterAttacker
zombies, origin.moving = {}, clutter
local clutterSnapshot = {
    valid = true, time = current, threats = {}, stealthThreats = {},
    groundedThreats = {}, immediateAttackers = {}, fencedThreats = {},
    threatCount = 0, pressure = 0, escapeSquares = {}, exits = {}, sounds = {},
    allies = {}, protectedActors = {}, player = { available = false, danger = 0 },
}
local clutterRuntime = { senses = { current = clutterSnapshot } }
current = current + 100
clutterSnapshot = S.refreshImmediate(observer, nil, clutterSnapshot,
    clutterRuntime)
check(clutterSnapshot.threatCount == 0,
    "a crowded square respects its per-pulse moving-object cap")
current = current + 100
clutterSnapshot = S.refreshImmediate(observer, nil, clutterSnapshot,
    clutterRuntime)
check(clutterSnapshot.threatCount == 1
        and clutterSnapshot.threats[1].actor == clutterAttacker,
    "the per-square object cursor reaches an attacker behind irrelevant bodies next pulse")
origin.moving = {}
observer.CanSee = originalObserverCanSee

local heard = actor(2,0.5,0,"IsoZombie") heard.hidden = true
zombies = { heard }
current = current + 100
snapshot = S.refreshImmediate(observer, nil, snapshot, runtime)
check(snapshot.threatCount == 0 and snapshot.heardThreatCount == 1
        and snapshot.heardThreats[1].actor == nil and snapshot.heardThreats[1].square == nil,
    "nearby hidden noise remains non-targetable hearing information"
        .. " threats=" .. tostring(snapshot.threatCount)
        .. " heard=" .. tostring(snapshot.heardThreatCount)
        .. " discovery=" .. tostring(runtime.senses.nativeDiscovery
            and runtime.senses.nativeDiscovery.evaluated)
        .. " processed=" .. tostring(runtime.senses.nativeDiscovery
            and runtime.senses.nativeDiscovery.processed)
        .. " reused=" .. tostring(runtime.senses.nativeDiscovery
            and runtime.senses.nativeDiscovery.reused)
        .. " verify=" .. tostring(runtime.senses.nativeDiscovery
            and runtime.senses.nativeDiscovery.verificationPending)
        .. " count=" .. tostring(runtime.senses.nativeDiscovery
            and runtime.senses.nativeDiscovery.count)
        .. " cycle=" .. tostring(runtime.senses.nativeDiscovery
            and runtime.senses.nativeDiscovery.cycle)
        .. " published=" .. tostring(runtime.senses.nativeDiscovery
            and runtime.senses.nativeDiscovery.publishedCycle))
local deadlineState, reads = {}, list.reads
for index = 1, 160 do zombies[index] = actor(100+index,100,0,"IsoZombie") end
local results, limited = Scan.nativeCandidates(observer, deadlineState, 24, 64, 1, function() return 100 end)
check(limited.processed == 4 and list.reads - reads == 4 and #results == 0,
    "native discovery also observes an elapsed-time deadline with bounded minimum progress")

Scan.reset()
zombies = {}
current = current + 100
local emptyResults, emptyMeta = Scan.nativeCandidates(observer, {}, 24, 64)
check(#emptyResults == 0 and emptyMeta.complete == true
        and emptyMeta.freshComplete == true and (emptyMeta.cycle or 0) > 0,
    "an available empty native roster publishes authoritative fresh completion")
local emptySnapshot = S.snapshot(observer, nil, {})
check(emptySnapshot.scanDiscoveryComplete == true
        and emptySnapshot.scanVisualComplete == true
        and emptySnapshot.scanComplete == true,
    "a verified empty room can produce a complete negative perception observation")

-- A sequential cursor gave a target at the tail of a 1000-zombie cell list a
-- roughly 25-second worst case when every slice hit its time limit. The shared
-- outside-in roster must discover that tail under the very first costly slice.
Scan.reset()
zombies = {}
for index = 1, 999 do zombies[index] = actor(100 + index, 100, 0, "IsoZombie") end
local lateTarget = actor(12.5, 16.5, 0, "IsoZombie")
zombies[1000] = lateTarget
local costlyNow, costlyReads = 1000, list.reads
local function advancingClock()
    costlyNow = costlyNow + 0.25
    return costlyNow
end
local lateResults, lateMeta = Scan.nativeCandidates(observer, {}, 24, 64,
    costlyNow + 0.5, advancingClock)
local lateSeen = false
for _, candidate in ipairs(lateResults) do
    if candidate == lateTarget then lateSeen = true break end
end
check(lateSeen and lateMeta.processed == 4 and list.reads - costlyReads == 4
        and lateMeta.complete == false,
    "a late relevant zombie in a 1000-entry list is acquired in one bounded costly slice")

-- An in-flight fallback pass keeps its original extent so count churn cannot
-- starve progress. If the Java list shrinks, however, old tail indices must be
-- skipped before calling ArrayList.get or Kahlua will log caught exceptions.
Scan.reset()
zombies = {}
for index = 1, 8 do zombies[index] = actor(100 + index, 100, 0, "IsoZombie") end
local originalShrinkingGet, invalidShrinkReads = list.get, 0
function list:get(index)
    self.reads = self.reads + 1
    if index >= #zombies then
        invalidShrinkReads = invalidShrinkReads + 1
        error("out of range " .. tostring(index))
    end
    return zombies[index + 1]
end
local shrinkingState = {}
current = current + 100
Scan.nativeCandidates(observer, shrinkingState, 24, 4)
while #zombies > 3 do table.remove(zombies) end
current = current + 100
local _, shrinkingMeta = Scan.nativeCandidates(observer, shrinkingState, 24, 4)
list.get = originalShrinkingGet
check(invalidShrinkReads == 0 and shrinkingMeta.complete == false
        and shrinkingMeta.freshComplete == false,
    "a shrinking native roster skips captured tail indices without exceptions or false completion")

-- Busy cells change size continuously as zombies die, spawn, and unload. A
-- cycle keeps its captured extent and clamps failed reads instead of restarting.
Scan.reset()
zombies = {}
local churnHead = actor(2, 2, 0, "IsoZombie")
local churnTail = actor(3, 2, 0, "IsoZombie")
zombies[1] = churnHead
for index = 2, 999 do zombies[index] = actor(300 + index, 300, 0, "IsoZombie") end
zombies[1000] = churnTail
local churnState, churnSeen, churnMeta = {}, {}, nil
for pulse = 1, 220 do
    if pulse % 2 == 0 then zombies[1001] = actor(9000 + pulse, 9000, 0, "IsoZombie")
    else zombies[1001] = nil end
    current = current + 100
    local found
    found, churnMeta = Scan.nativeCandidates(observer, churnState, 24, 64)
    for _, candidate in ipairs(found) do
        churnSeen[candidate] = true
    end
end
check(churnSeen[churnHead] and churnSeen[churnTail]
        and (churnMeta.rejectedCycles or 0) > 0,
    "continuous roster churn preserves progressive threat discovery without false completion")
zombies[1001] = nil
for pulse = 1, 80 do
    current = current + 100
    local found
    found, churnMeta = Scan.nativeCandidates(observer, churnState, 24, 64)
    for _, candidate in ipairs(found) do churnSeen[candidate] = true end
    if churnMeta.freshComplete then break end
end
check(churnMeta.complete and churnMeta.freshComplete
        and churnSeen[churnHead] and churnSeen[churnTail]
        and churnMeta.sourceCount == 1000,
    "discovery converges after two matching bounded rosters once churn settles")

-- The completed-hold interval controls producer cadence, not the validity of
-- unchanged negative evidence. Trade and other safety consumers must retain a
-- completed proof while the next two-pass roster is still being assembled.
local stablePublishedCycle = churnMeta.publishedCycle
current = current + 1200
local _, retainedEvidence = Scan.nativeCandidates(observer, churnState, 24, 64)
check(retainedEvidence.freshComplete == true
        and retainedEvidence.evidenceValid == true
        and retainedEvidence.publishedCycle == stablePublishedCycle,
    "unchanged completed native evidence remains valid during the next bounded rescan")
zombies[1001] = actor(12001, 12001, 0, "IsoZombie")
current = current + 100
local _, invalidatedEvidence = Scan.nativeCandidates(observer, churnState, 24, 64)
check(invalidatedEvidence.freshComplete == false
        and invalidatedEvidence.evidenceValid == false
        and invalidatedEvidence.evidenceInvalidatedAt == current,
    "a native zombie-count change immediately invalidates completed negative evidence")
zombies[1001] = nil

-- R4: an older complete negative proof must also become stale when a sliced
-- pass detects same-count identity churn. Count equality is not roster proof.
Scan.reset()
local stableRoster = {}
for index = 1, 8 do
    stableRoster[index] = actor(200 + index, 200, 0, "IsoZombie")
end
zombies = stableRoster
local sameCountState, sameCountMeta = {}, nil
for pulse = 1, 12 do
    current = current + 100
    _, sameCountMeta = Scan.nativeCandidates(observer, sameCountState, 24, 4)
    if sameCountMeta.freshComplete then break end
end
check(sameCountMeta.freshComplete and sameCountMeta.evidenceValid,
    "R4 fixture first establishes a coherent negative roster")
current = current + 1200
Scan.nativeCandidates(observer, sameCountState, 24, 4)
local unseenClose = actor(3, 2, 0, "IsoZombie")
zombies = {
    stableRoster[3], stableRoster[2], stableRoster[1], unseenClose,
    stableRoster[5], stableRoster[6], stableRoster[7], stableRoster[8],
}
current = current + 100
local sameCountFound
sameCountFound, sameCountMeta = Scan.nativeCandidates(observer, sameCountState, 24, 4)
check(sameCountMeta.freshComplete == false
        and sameCountMeta.evidenceValid == false
        and sameCountMeta.evidenceInvalidatedAt == current
        and (sameCountMeta.rejectedCycles or 0) >= 1,
    "same-count mixed-pass rejection immediately invalidates held negative evidence")
local unseenCloseFound = false
for _, candidate in ipairs(sameCountFound) do
    if candidate == unseenClose then unseenCloseFound = true end
end
for pulse = 1, 12 do
    current = current + 100
    local found
    found, sameCountMeta = Scan.nativeCandidates(observer, sameCountState, 24, 4)
    for _, candidate in ipairs(found) do
        if candidate == unseenClose then unseenCloseFound = true end
    end
    if sameCountMeta.freshComplete then break end
end
check(unseenCloseFound and sameCountMeta.freshComplete,
    "same-count roster stabilizes and exposes the new nearby threat before recertification")

-- A remove-and-append can keep the count unchanged while shifting every later
-- index. The mixed pass must not certify a negative observation that omitted C.
Scan.reset()
local a = actor(100, 100, 0, "IsoZombie")
local b = actor(101, 100, 0, "IsoZombie")
local c = actor(3, 2, 0, "IsoZombie")
local d = actor(103, 100, 0, "IsoZombie")
local e = actor(104, 100, 0, "IsoZombie")
local f = actor(105, 100, 0, "IsoZombie")
local g = actor(106, 100, 0, "IsoZombie")
local h = actor(107, 100, 0, "IsoZombie")
zombies = { a, b, c, d, e, f, g, h }
local originalListGet, mutationReads = list.get, 0
function list:get(index)
    self.reads = self.reads + 1
    mutationReads = mutationReads + 1
    local value = zombies[index + 1]
    if mutationReads == 4 then
        table.remove(zombies, 1)
        zombies[#zombies + 1] = actor(108, 100, 0, "IsoZombie")
    end
    return value
end
current = current + 100
local mutationState = {}
local mutationResult, mutationMeta = Scan.nativeCandidates(
    observer, mutationState, 24, 64)
list.get = originalListGet
check(mutationMeta.complete == false and mutationMeta.freshComplete == false
        and (mutationMeta.rejectedCycles or 0) == 1,
    "a same-count replacement invalidates the mixed roster instead of certifying absence")
local mutationSeen = false
for _, candidate in ipairs(mutationResult) do
    if candidate == c then mutationSeen = true end
end
for pulse = 1, 8 do
    current = current + 100
    local found
    found, mutationMeta = Scan.nativeCandidates(observer, mutationState, 24, 64)
    for _, candidate in ipairs(found) do if candidate == c then mutationSeen = true end end
    if mutationMeta.freshComplete then break end
end
check(mutationSeen and mutationMeta.freshComplete,
    "the stabilized verification passes discover the skipped nearby survivor before completion")

-- Reaching the end with more candidates than one LOS window used to reset the
-- cursor to zero before the tail drained, so completion was never observable.
Scan.reset()
zombies = {}
for index = 1, 40 do zombies[index] = actor(3 + index * 0.05, 1, 0, "IsoZombie") end
local completionState, completionMeta, sawEndWithTail = {}, nil, false
for pulse = 1, 6 do
    current = current + 100
    _, completionMeta = Scan.nativeCandidates(observer, completionState, 24, 64)
    if completionMeta.endReached and completionMeta.pending > 0 then
        sawEndWithTail = true
    end
    if completionMeta.complete then break end
end
check(sawEndWithTail and completionMeta.complete and completionMeta.listComplete
        and completionMeta.pending == 0 and completionMeta.cursor == 40,
    "native completion remains pending until the observer drains the final candidate tail")

-- The producer must be free to lap observers without invalidating an adopted
-- immutable roster. Exercise two observers at deliberately different cadences.
Scan.reset()
zombies = {}
for index = 1, 400 do
    zombies[index] = actor(3 + (index % 20) * 0.02,
        2 + (math.floor(index / 20) % 20) * 0.02, 0, "IsoZombie")
end
local fastState, slowState = {}, {}
local fastSeen, slowSeen, fastCount, slowCount = {}, {}, 0, 0
local fastCompletedCycle, slowCompletedCycle = 0, 0
for pulse = 1, 900 do
    current = current + 100
    local fastResult, fastMeta = Scan.nativeCandidates(observer, fastState, 24, 64)
    for _, candidate in ipairs(fastResult) do
        if not fastSeen[candidate] then fastSeen[candidate], fastCount = true, fastCount + 1 end
    end
    if fastMeta.complete then fastCompletedCycle = math.max(fastCompletedCycle, fastMeta.cycle or 0) end
    if pulse % 4 == 0 then
        local slowResult, slowMeta = Scan.nativeCandidates(observer, slowState, 24, 64)
        for _, candidate in ipairs(slowResult) do
            if not slowSeen[candidate] then slowSeen[candidate], slowCount = true, slowCount + 1 end
        end
        if slowMeta.complete then slowCompletedCycle = math.max(slowCompletedCycle, slowMeta.cycle or 0) end
    end
    check(not fastState.nativeCandidateQueue or #fastState.nativeCandidateQueue <= 64,
        "fast observer retains the native candidate queue hard cap")
    check(not slowState.nativeCandidateQueue or #slowState.nativeCandidateQueue <= 64,
        "slow observer retains the native candidate queue hard cap")
    if fastCount == 400 and slowCount == 400
        and fastCompletedCycle >= 2 and slowCompletedCycle >= 2 then break end
end
check(fastCount == 400 and slowCount == 400
        and fastCompletedCycle >= 2 and slowCompletedCycle >= 2,
    "producer cycles may pass observers at different cadences without losing roster tails")

-- scanComplete is an evidence claim: producer discovery and the per-observer LOS
-- queue must both be complete in the currently published cycle.
Scan.reset()
local savedLosPerSlice = SC.Config._overrides.perceptionNativeLosPerSlice
local savedVisualPerSlice = SC.Config._overrides.perceptionVisualChecksPerSlice
SC.Config._overrides.perceptionNativeLosPerSlice = 32
SC.Config._overrides.perceptionVisualChecksPerSlice = 4
zombies = {}
for index = 1, 48 do zombies[index] = actor(4 + index * 0.01, 2, 0, "IsoZombie") end
local coverageRuntime, coverageSnapshot = {}, nil
current = current + 100
coverageSnapshot = S.snapshot(observer, nil, coverageRuntime)
check(coverageSnapshot.nativeDiscovery.complete ~= true
        and coverageSnapshot.scanDiscoveryComplete ~= true
        and coverageSnapshot.scanComplete == false,
    "unfinished native discovery is never advertised as complete room coverage")
local sawDeferredCompleteDiscovery = false
for pulse = 1, 80 do
    current = current + 100
    coverageSnapshot = S.snapshot(observer, nil, coverageRuntime)
    if coverageSnapshot.scanDiscoveryComplete == true
        and coverageSnapshot.visualDeferred > 0 then
        sawDeferredCompleteDiscovery = true
        check(coverageSnapshot.scanVisualComplete == false
                and coverageSnapshot.scanComplete == false,
            "pending LOS validation blocks complete room coverage")
        break
    end
end
SC.Config._overrides.perceptionNativeLosPerSlice = savedLosPerSlice
SC.Config._overrides.perceptionVisualChecksPerSlice = savedVisualPerSlice
check(sawDeferredCompleteDiscovery,
    "room-coverage fixture reaches complete discovery with a deliberately deferred LOS tail")

-- Cancelling danger must also cancel its partial topology result. Otherwise a
-- returning threat inside the cache TTL would treat a four-edge prefix as a
-- complete escape map.
zombies = { actor(1.5, 0.5, 0, "IsoZombie") }
local interruptedRuntime = {}
current = current + 100
local dangerSnapshot = S.snapshot(observer, nil, interruptedRuntime)
local partialJob = interruptedRuntime.senses.escapeSearch
check(partialJob ~= nil and interruptedRuntime.senses.escapeTopology.complete ~= true,
    "threatened escape planning exposes a partial bounded continuation")
zombies[1].dead = true
current = current + 100
local calmSnapshot = S.snapshot(observer, nil, interruptedRuntime)
check(calmSnapshot.threatCount == 0 and interruptedRuntime.senses.escapeSearch == nil
        and interruptedRuntime.senses.escapeTopology == nil,
    "calm cancellation discards partial escape geometry")
zombies = { actor(1.5, 0.5, 0, "IsoZombie") }
current = current + 100
S.snapshot(observer, nil, interruptedRuntime)
check(interruptedRuntime.senses.escapeSearch ~= partialJob,
    "returning danger starts a newly verified escape search")

zombies = {}
for index = 1, 160 do zombies[index] = actor(100+index,100,0,"IsoZombie") end
zombies[161], distant.hidden = distant, false
local party, partyStates, partySnapshots, partySeen = {}, {}, {}, {}
for index = 1, 4 do
    party[index], partyStates[index] = actor(0.5,0.5), {}
    partySnapshots[index] = S.snapshot(party[index], nil, partyStates[index])
    check(partySnapshots[index].discoveryMode == "native_cursor"
            and partySnapshots[index].scanCoverage.native == true,
        "native discovery avoids allocating the old square schedule for each companion")
end
local partyPeak = 0
for pulse = 1, 3 do
    current = current + 100
    local before = list.reads
    for index = 1, 4 do
        partySnapshots[index] = S.refreshImmediate(party[index], nil,
            partySnapshots[index], partyStates[index])
        for _, threat in ipairs(partySnapshots[index].threats) do
            if threat.actor == distant then partySeen[index] = true end
        end
    end
    partyPeak = math.max(partyPeak, list.reads - before)
end
check(partySeen[1] and partySeen[2] and partySeen[3] and partySeen[4] and partyPeak <= 64,
    "four companions share one native-list chunk while retaining independent perception")
local destinationScanCounts
do
    local previousBridge, previousMoving, previousFree = SCBridge, U.movingBlocker, U.isSquareFree
    local destination, west, north = square(40, 40), square(39, 40), square(40, 39)
    local scans, occupyingReads = 0, 0
    local floor = { surface = 0 }
    function floor:getSurfaceOffset()
        occupyingReads = occupyingReads + 1
        return self.surface
    end
    function floor:isMoveAble() return false end
    function floor:getContainer() return nil end
    destination.objects = { floor }
    function destination:getObjects()
        scans = scans + 1
        return self.objects
    end
    local friendly = {}
    U.movingBlocker = function(value, ...)
        if value == destination then return friendly, "companion_crowd" end
        return previousMoving(value, ...)
    end
    U.isSquareFree = function(value)
        if value == destination then return true end
        return previousFree(value)
    end
    SCBridge = { fillEdgeFacts = function(_, from, to, out)
        for key in pairs(out) do out[key] = nil end
        out.tree, out.fire, out.brokenGlass = false, false, false
        out.squareFree = false -- The friendly body explains the occupied-square fact.
        out.barrierKind, out.nativeBlocked = "open", false
        return true
    end }
    local bothOpen = T.withReadBatch(function()
        return T.classifyEdge(observer, west, destination, {}).traversable
            and T.classifyEdge(observer, north, destination, {}).traversable
    end)
    destinationScanCounts = " two_edge_object_scans=" .. scans
        .. " occupancy_reads=" .. occupyingReads
    check(bothOpen and scans == 2 and occupyingReads == 1,
        "two distinct native edges share one trap scan and one furniture scan per destination"
            .. " scans=" .. scans .. " occupying=" .. occupyingReads)

    destination.objects[2] = { __class = "IsoTrap" }
    local trapped = T.withReadBatch(T.classifyEdge, observer, west, destination, {})
    check(trapped.traversable ~= true and trapped.reason == "explosive_trap_hazard",
        "a trap added after the read callback is observed by the next callback")
    destination.objects[2], floor.surface = nil, 12
    local furnished = T.withReadBatch(T.classifyEdge, observer, west, destination, {})
    check(furnished.traversable ~= true and furnished.reason == "square_blocked",
        "new furniture after the read callback cannot reuse its negative occupancy fact")
    floor.surface = 0
    check(T.withReadBatch(T.classifyEdge, observer, west, destination, {}).traversable == true,
        "removing both obstructions after a callback restores current passability")
    SCBridge, U.movingBlocker, U.isSquareFree = previousBridge, previousMoving, previousFree
end
U.call = nativeCall

do
    local interval = S._reflexIntervalForTests
    local certified = { freshComplete = true }
    local calm = { threatCount = 0, stairIncoming = {} }
    check(interval(U, {}, calm, true, {}, certified) == 400,
        "a certified empty roster with nothing seen or heard waits the quiet reflex interval")
    check(interval(U, {}, calm, true, { {} }, certified) == 100,
        "a zombie in perception range keeps the ordinary reflex interval")
    check(interval(U, {}, calm, false, {}, certified) == 100,
        "a capped or unfinished nearby-square scan keeps the ordinary reflex interval")
    check(interval(U, {}, calm, true, {}, { freshComplete = false, complete = true }) == 100
            and interval(U, {}, calm, true, {}, nil) == 100,
        "an uncertified or missing roster never proves absence")
    check(interval(U, { lastKnownDanger = {} }, calm, true, {}, certified) == 100
            and interval(U, { lastHeardDanger = {} }, calm, true, {}, certified) == 100,
        "a recently seen or heard zombie keeps the ordinary reflex interval")
    check(interval(U, {}, { threatCount = 1, stairIncoming = {} }, true, {}, certified) == 100
            and interval(U, {}, { threatCount = 0, stairIncoming = { {} } }, true, {}, certified) == 100,
        "a visible threat or a stair approach keeps the ordinary reflex interval")
end
(function()
    local read, discard = T.newReadScope()
    local left, right = square(40, 40), square(41, 40)
    local gate = { open = true, locked = false }
    function gate:IsOpen() return self.open end
    function gate:isLocked() return self.locked end
    left.portals[right] = gate
    local function edge(from, to, options)
        return T.withReadBatch(T.classifyEdge, observer, from, to, options or {})
    end
    check(read(edge, left, right).traversable, "an open door starts a shared read scope")
    check(read(edge, left, right).traversable and T.lastBatch.classifications == 1
            and T.lastBatch.hits > 0, "later read phases reuse earlier topology work")
    local oldCounts = T.lastBatch
    read(T.classifyEdge, observer, left, right, {})
    check(T.lastBatch == oldCounts, "read scope does not turn on batching for unbatched clients")

    discard()
    gate.open, gate.locked = false, true
    check(not T.withReadBatch(T.classifyEdge, observer, left, right, {}).traversable
            and not read(edge, left, right).traversable,
        "a world action between phases cannot retain earlier open geometry")
    gate.open, gate.locked = true, false
    local laterRead = T.newReadScope()
    check(laterRead(edge, left, right).traversable, "a new decision has no previous scope facts")
    check(not pcall(laterRead, function()
        edge(left, right)
        error("scope interruption")
    end), "interrupted scoring propagates its error")
    gate.open, gate.locked = false, true
    check(not laterRead(edge, left, right).traversable, "a failed phase discards its shared facts")

    left.portals[right] = nil
    local previousTraversal, previousFence = SC.NavTraversal, U.companionTallFenceBlock
    local window = { __class = "IsoWindow" }
    function window:IsOpen() return true end
    function window:canClimbThrough() return true end
    function left:getWindowTo(other) return other == right and window or nil end
    function left:getWindowFrameTo(other) return nil end
    SC.NavTraversal = { windowEdgeHeld = function(_, object, _, now)
        return object == window and now < 200
    end }
    local timeRead = T.newReadScope()
    check(timeRead(edge, left, right, { now = 100 }).reason == "window_cycle",
        "a held window starts blocked")
    check(timeRead(edge, left, right, { now = 201 }).traversable,
        "resumed scoring reads a window lease again after it expires")
    left.getWindowTo = nil
    local fenceLeft, fenceRight = square(42, 40), square(43, 40)
    local fence = {}
    function fence:isTallHoppable() return true end
    function fenceLeft:getWallHoppableTo(other) return other == fenceRight and fence or nil end
    U.companionTallFenceBlock = function(_, now)
        return now < 200 and "tall_fence_retry_wait" or nil
    end
    check(timeRead(edge, fenceLeft, fenceRight, { now = 100 }).reason == "tall_fence_retry_wait",
        "a tall fence starts blocked by its retry wait")
    check(timeRead(edge, fenceLeft, fenceRight, { now = 201 }).traversable,
        "resumed scoring reads a tall-fence retry again after it expires")
    SC.NavTraversal, U.companionTallFenceBlock = previousTraversal, previousFence

    local cappedRead = T.newReadScope()
    for index = 1, 2 do
        cappedRead(T.withReadBatch, function()
            for x = 1, 1025 do
                T.classifyEdge(observer, square(x, 100 + index),
                    square(x + 1, 100 + index), {})
            end
        end)
    end
    check(T.lastBatch.classifications == 2048, "the same scope shares the 2,048 cache cap across phases")
end)()

SC_TEST_REPORT = "PERCEPTION_TOPOLOGY_REGRESSION_PASS checks=" .. checks
    .. " native_boundary_calls=" .. plainCalls .. "->" .. batchCalls
    .. " detection_20m_ms=" .. tostring(seenAt) .. " escape_pulses=" .. pulses
    .. " four_actor_peak_native_reads=" .. partyPeak
    .. destinationScanCounts
