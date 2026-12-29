-- SPDX-License-Identifier: MIT
-- One read-only admission survey. Each job belongs to a single loaded world.
local SC = LivingFellows
local Sites = {}
SC.StorySites = Sites
local U, B, T, call
local UNLOADED, MISMATCH = "home_unloaded", "home_not_a_house"
local BLOCKED, FULL = "home_inaccessible", "home_no_clear_square"
local dirs = { { 0, -1 }, { -1, 0 }, { 0, 1 }, { 1, 0 } }

local function xyz(p)
    return { x = p.x, y = p.y, z = p.z }
end

local function key(x, y, z)
    return x .. ":" .. y .. ":" .. z
end

local function loaded(square)
    return square and call(square, "getCell") ~= nil and call(square, "getChunk") ~= nil
end

local function sameSite(job)
    local square = U.gridSquare(job.at.x, job.at.y, job.at.z)
    if not loaded(square) or not B.loaded(job.place) then return false, UNLOADED end
    -- A room can be streamed while a western or northern approach is not.
    local b = job.place.bounds
    for _, x in ipairs({ b.x1 - 1, b.x2 + 1 }) do
        for _, y in ipairs({ b.y1 - 1, b.y2 + 1 }) do
            if not loaded(U.gridSquare(x, y, 0)) then return false, UNLOADED end
        end
    end
    if call(square, "getBuilding") ~= job.building or call(square, "getRoom") ~= job.room
        or call(job.building, "getDef") ~= job.place.def
        or B.roomName(U.roomName(square)) ~= job.name then return false, MISMATCH end
    local ok, reason, alarm = SC.StorySiteSafety.check(job.place, job.player, job.building, job.alarm)
    if ok then job.alarm = alarm end
    return ok, reason
end

local function resolve(job)
    local place, reason = B.resolve(job.id, true, true)
    if not place then return false, reason and UNLOADED or MISMATCH end
    local p = job.at
    local square = U.gridSquare(p.x, p.y, p.z)
    if not loaded(square) then return false, UNLOADED end
    job.place, job.building, job.room = place, call(square, "getBuilding"), call(square, "getRoom")
    if not job.building or not job.room then return false, MISMATCH end
    local valid, issue = sameSite(job)
    if not valid then return false, issue end
    job.rooms = call(place.def, "getRooms")
    job.total = SC.NativeList.checkedSize(job.rooms)
    if not job.total or job.total < 1 or job.total > 128 then return false, MISMATCH end
    job.index, job.area, job.phase = 0, 0, "rooms"
end

-- Validate every native rectangle, including those on other floors. A broken
-- rectangle or missing list is not an empty room. Upper air outside rooms is
-- never counted as usable floor.
local function rooms(job)
    if job.rects and job.rect < job.size then
        local r = SC.NativeList.get(job.rects, job.rect)
        job.rect = job.rect + 1
        local b = job.place.bounds
        local x, y = call(r, "getX"), call(r, "getY")
        local w, h = call(r, "getW"), call(r, "getH")
        if not B.whole(x, b.x1, b.x2) or not B.whole(y, b.y1, b.y2)
            or not B.whole(w, 1, b.x2 - x + 1) or not B.whole(h, 1, b.y2 - y + 1) then
            return false, MISMATCH
        end
        job.area = job.area + w * h
        if job.area > 2048 then return false, BLOCKED end
        job.parts[#job.parts + 1] = { x1 = x, y1 = y, x2 = x + w - 1, y2 = y + h - 1,
            z = job.level, def = job.definition }
    elseif job.index < job.total then
        job.definition = SC.NativeList.get(job.rooms, job.index)
        job.index = job.index + 1
        job.level = call(job.definition, "getZ")
        job.rects = call(job.definition, "getRects")
        job.size, job.rect = SC.NativeList.checkedSize(job.rects), 0
        if not B.whole(job.level, -32, 31) or not job.size or job.size < 1 or job.size > 128 then
            return false, MISMATCH
        end
    else
        job.phase = "survey"
    end
end

local function dangerous(square)
    local hazards = T.squareHazards(square)
    return hazards.fire or hazards.brokenGlass or hazards.explosiveTrap
end

-- squareOccupyingObject reads at most 32 entries. A longer object list
-- cannot prove that furniture leaves this square clear.
local function clearOfFurniture(square)
    local size = SC.NativeList.checkedSize(call(square, "getObjects"))
    return size and size <= 32 and not U.squareOccupyingObject(square)
end

local function flat(square)
    return call(square, "TreatAsSolidFloor") == true and not T.squareHasStairs(square)
        and clearOfFurniture(square) and U.isSquareFree(square)
        and not call(square, "getVehicleContainer") and not dangerous(square)
end

local function inspect(job, square)
    if not loaded(square) then return false, UNLOADED end
    if call(square, "getBuilding") ~= job.building then return false, MISMATCH end
    return SC.StorySiteSafety.square(square, job.player, job.place)
end

local function survey(job)
    local rect = job.parts[job.cursor.rect or 1]
    if not rect then
        if not job.anchor then return false, MISMATCH end
        if #job.spots <= job.count then return false, FULL end
        job.index, job.phase = 1, "doors"
        return
    end
    local x, y, z = B.step(job.parts, job.cursor)
    local square = U.gridSquare(x, y, z)
    local valid, why = inspect(job, square)
    if not valid then return false, why end
    local room = call(square, "getRoom")
    if not room or call(room, "getRoomDef") ~= rect.def then return false, MISMATCH end
    local id = key(x, y, z)
    if job.tiles[id] then return end
    local node = { x = x, y = y, z = z, square = square, room = room }
    job.tiles[id] = node
    job.all[#job.all + 1] = node
    local at = job.at
    if x == at.x and y == at.y and z == at.z then job.anchor = node end
    if z < 0 or z > at.z or not flat(square) then return end
    node.clear = true
    if z == 0 then job.ground[#job.ground + 1] = node end
    if z == at.z and room == job.room and U.isClearActorSpawnSquare(square) then
        if SC.SpawnSafety.checkArrival(square) then
            node.spot = true
            job.spots[#job.spots + 1] = node
        else
            job.unsafe = job.unsafe + 1
        end
    end
end

-- An ordinary latch on a native door works from a room side. Check that
-- exact side, as in Topology.doorOpensFromInside, without allocating door
-- mod data, reading the player's keys or changing any lock.
local function ordinaryFrame(job, object, from, to)
    if not U.instanceOf(job.player, "IsoPlayer") or not U.instanceOf(object, "IsoDoor")
        or call(from, "getBuilding") ~= job.building or not call(from, "getRoom")
        or call(object, "isObstructed") ~= false then
        return false
    end
    local owner, north = call(object, "getSquare"), call(object, "getNorth")
    if (owner ~= from and owner ~= to) or type(north) ~= "boolean" then return false end
    local x, y, z = U.position(owner)
    if not x or not y or not z then return false end
    local opposite = U.gridSquare(x - (north and 0 or 1), y - (north and 1 or 0), z)
    return opposite == (owner == from and to or from)
end

local function doorway(job, object, from, to)
    if not object or call(object, "isBarricaded") ~= false
        or call(object, "isLockedByPadlock") == true
        or call(object, "isPermaLocked") == true or call(object, "isObstructed") == true
        or (tonumber((call(object, "getLockedByCode"))) or 0) > 0 then return false end
    local properties = call(object, "getProperties")
    if call(properties, "has", "forceLocked") ~= false
        or call(properties, "has", "GarageDoor") ~= false then return false end
    local exists = call(object, "hasModData")
    if exists == true then
        local data = call(object, "getModData")
        if not data or data.CustomLock == true then return false end
    elseif exists ~= false then
        return false
    end
    -- An open door can retain both lock bits. Require the same frame in both
    -- directions and real, two-way collision clearance. A swung door leaf on a
    -- different edge is not the frame. Never treat a closed keyed door this way.
    if call(object, "IsOpen") == true then
        if not ordinaryFrame(job, object, from, to) then return false end
        local reverse, kind = T.barrierBetween(to, from)
        return kind == "door" and reverse == object and call(from, "isBlockedTo", to) == false
            and call(to, "isBlockedTo", from) == false
    end
    if call(object, "isLockedByKey") ~= false then return false end
    local locked = call(object, "isLocked")
    return locked == false or locked == true and ordinaryFrame(job, object, from, to)
end

local function passage(job, a, b, onlyOpen)
    local object, kind = T.barrierBetween(a, b)
    if kind == "door" then return not onlyOpen and doorway(job, object, a, b) end
    return kind == "open" and call(a, "isBlockedTo", b) == false
end

local function exteriorClear(square)
    local room, roomRead = call(square, "getRoom")
    local building, buildingRead = call(square, "getBuilding")
    if not roomRead or room or not buildingRead or building then return false end
    return flat(square) and call(square, "isFree", true) == true
        and call(square, "haveFire") == false and call(square, "haveBlood") == false
        and call(square, "has", IsoFlagType.burntOut) == false
        and SC.NativeList.checkedSize(call(square, "getMovingObjects")) == 0
        and SC.NativeList.checkedSize(call(square, "getStaticMovingObjects")) == 0
end

-- One real door, either straight outdoors or across one covered square
-- outside all rooms. The second edge must be clear in both directions.
local function exterior(job, node, edge)
    local square = U.gridSquare(edge.x, edge.y, 0)
    if not loaded(square) then return false, UNLOADED end
    local object, kind = T.barrierBetween(node.square, square)
    if kind ~= "door" or not doorway(job, object, node.square, square)
        or not exteriorClear(square) then return false end
    local outside = call(square, "isOutside")
    if outside == true then return true, nil, edge end
    if outside ~= false then return false end
    local beyond = { x = 2 * edge.x - node.x, y = 2 * edge.y - node.y, z = 0 }
    local last = U.gridSquare(beyond.x, beyond.y, 0)
    if not loaded(last) then return false, UNLOADED end
    if call(last, "isOutside") ~= true or not exteriorClear(last)
        or not passage(job, square, last, true) or not passage(job, last, square, true) then return false end
    return true, nil, beyond
end

local function reach(job, node, toward)
    node.toward = toward
    job.queue[#job.queue + 1] = node
end

local function doors(job)
    local node = job.ground[job.index]
    if not node then
        job.index, job.phase = 1, "route"
        return
    end
    job.index = job.index + 1
    for _, d in ipairs(dirs) do
        local outside = { x = node.x + d[1], y = node.y + d[2], z = 0 }
        if not job.tiles[key(outside.x, outside.y, 0)] then
            local open, reason = exterior(job, node, outside)
            if reason then return false, reason end
            if open then
                node.outside = outside
                reach(job, node, outside)
                return
            end
        end
    end
end

-- A stair is one oriented continuous column. The lower approach is three
-- steps behind the top tread. The landing is one step ahead, a floor higher.
local function connected(job, lower, upper)
    local dx, dy = (upper.x - lower.x) / 4, (upper.y - lower.y) / 4
    local top = U.gridSquare(upper.x - dx, upper.y - dy, lower.z)
    if not loaded(top) or call(top, dx == 0 and "HasStairTopNorth" or "HasStairTopWest") ~= true then
        return false
    end
    local previous = lower.square
    for n = 1, 3 do
        local x, y = lower.x + n * dx, lower.y + n * dy
        local square = U.gridSquare(x, y, lower.z)
        if not loaded(square) or call(square, "getBuilding") ~= job.building
            or call(square, dx == 0 and "HasStairsNorth" or "HasStairsWest") ~= true
            or dangerous(square) or not clearOfFurniture(square) or call(square, "getVehicleContainer")
            or n < 3 and call(top, "isSameStaircase", x, y, lower.z) ~= true
            or not passage(job, previous, square, true) then return false end
        previous = square
    end
    local mouth = U.gridSquare(upper.x - dx, upper.y - dy, upper.z)
    return loaded(mouth) and not dangerous(mouth) and passage(job, upper.square, mouth, true)
end

-- Reverse search from actual exterior doors. A route can neither leave the
-- building through a different room on another site nor jump a missing floor.
local function route(job)
    local node = job.queue[job.index]
    if not node then
        job.index, job.phase = 1, "select"
        return
    end
    job.index = job.index + 1
    for i, d in ipairs(dirs) do
        local nextNode = job.tiles[key(node.x + d[1], node.y + d[2], node.z)]
        if nextNode and nextNode.clear and not nextNode.toward and passage(job, nextNode.square, node.square) then
            reach(job, nextNode, node)
        end
        if i <= 2 and node.z < job.at.z then
            local upper = job.tiles[key(node.x + d[1] * 4, node.y + d[2] * 4, node.z + 1)]
            if upper and upper.clear and not upper.toward and connected(job, node, upper) then
                reach(job, upper, node)
            end
        end
    end
end

local function selectRoom(job)
    local first = job.spots[job.index]
    if not first then return false, job.reachable and FULL or BLOCKED end
    job.index = job.index + 1
    if not first.toward or first.seen then return end
    job.reachable, first.seen = true, true
    job.batch, job.slot, job.phase = { first }, 1, "cluster"
end

-- The first person is one open edge from the player. Keep a connected spare
-- position for putting someone down instead of filling a room to capacity.
local function cluster(job)
    local batch, node = job.batch, job.batch[job.slot]
    if not node then job.phase = "select" return end
    job.slot = job.slot + 1
    for _, d in ipairs(dirs) do
        local other = job.tiles[key(node.x + d[1], node.y + d[2], node.z)]
        if other and other.spot and other.toward and not other.seen and passage(job, node.square, other.square, true) then
            other.seen, other.join = true, node
            batch[#batch + 1] = other
            if #batch == job.count + 1 then
                job.plan = { player = xyz(batch[1]), people = {}, spare = xyz(other), stairs = {} }
                for n = 1, job.count - 1 do job.plan.people[n] = xyz(batch[n + 1]) end
                job.index, job.phase = 1, "sweep"
                return
            end
        end
    end
end

local function stillPresent(job, node)
    local square = U.gridSquare(node.x, node.y, node.z)
    if square ~= node.square then return false, UNLOADED end
    if call(square, "getRoom") ~= node.room then return false, MISMATCH end
    return inspect(job, square)
end

-- A claim, occupant or obstruction may have appeared while searching. Read
-- every real room tile again, then revisit the route and each actual post.
local function sweep(job)
    local node = job.all[job.index]
    if not node then
        job.verify, job.phase = job.batch[1], "verify"
        return
    end
    job.index = job.index + 1
    local valid, reason = stillPresent(job, node)
    if not valid then return false, reason end
end

local function stillClear(job, node)
    local valid, reason = stillPresent(job, node)
    if not valid then return false, reason end
    if not flat(node.square) then return false, BLOCKED end
    return true
end

local function verify(job)
    local node, plan = job.verify, job.plan
    local valid, reason = stillClear(job, node)
    if not valid then return false, reason end
    local nextNode = node.toward
    if node.outside then
        local open, why, outside = exterior(job, node, node.outside)
        if not open then return false, why or BLOCKED end
        plan.exit, plan.outside = xyz(node), xyz(outside)
        if outside ~= node.outside then plan.porch = xyz(node.outside) end
        job.slot, job.phase = #job.batch, "confirm"
        return
    end
    if nextNode.z ~= node.z then
        if not connected(job, nextNode, node) then return false, BLOCKED end
        plan.stairs[#plan.stairs + 1] = { landing = xyz(node), exit = xyz(nextNode) }
    elseif not passage(job, node.square, nextNode.square) then
        return false, BLOCKED
    end
    job.verify = nextNode
end

local function confirm(job)
    local node = job.batch[job.slot]
    if node then
        local valid, reason = stillClear(job, node)
        if not valid then return false, reason end
        if not U.isClearActorSpawnSquare(node.square) or not SC.SpawnSafety.checkArrival(node.square)
            or node.join and not passage(job, node.join.square, node.square, true) then return false, FULL end
        job.slot = job.slot - 1
        return
    end
    local valid, reason = sameSite(job)
    if not valid then return false, reason end
    return true, job.plan
end

local work = { resolve = resolve, rooms = rooms, survey = survey, doors = doors, route = route,
    select = selectRoom, cluster = cluster, sweep = sweep, verify = verify, confirm = confirm }

function Sites.start(site, count, player)
    U, B, T = SC.GameplayUtil, SC.PlaceBuildings, SC.Topology
    if not U or not B or not T or not SC.StorySiteSafety or not SC.SpawnSafety then return nil, "api_unavailable" end
    call = U.call
    if type(site) ~= "table" or not B.bounds(site.building) or not B.whole(count, 1, 5) then
        return nil, MISMATCH
    end
    local at, name = B.point(site.at, "at"), B.roomName(site.room)
    if not at or not name or at.z < 0 then return nil, MISMATCH end
    if not player then return nil, UNLOADED end
    return { id = site.building, at = at, name = name, count = count, player = player,
        phase = "resolve", cursor = {}, parts = {}, all = {}, tiles = {}, ground = {}, queue = {}, spots = {}, unsafe = 0 }
end

function Sites.step(job)
    if type(job) ~= "table" or not work[job.phase] then return false, MISMATCH end
    local started, phase = U.nowMs(), job.phase
    for _ = 1, 6 do
        local ready, result = work[job.phase](job)
        if ready ~= nil then
            job.phase = "done"
            return ready, result
        end
        if phase ~= job.phase or U.nowMs() - started >= 1 then break end
    end
    return nil
end
