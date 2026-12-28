-- SPDX-License-Identifier: MIT
-- World metadata and building IDs shared by searches, prepared places and arrivals.
local SC = LivingFellows
local Buildings = {}
SC.PlaceBuildings = Buildings

local LIMIT, META_CELL_SIZE = 41, 256
local cache, byId, footprints = {}, {}, {}
local function U() return SC.GameplayUtil end

function Buildings.whole(value, low, high)
    return SC.StableValue.isFinite(value) and value >= low and value <= high and value == math.floor(value)
end

function Buildings.point(value, path)
    if type(value) ~= "table" or getmetatable(value) ~= nil then return nil, path end
    for key in pairs(value) do if key ~= "x" and key ~= "y" and key ~= "z" then return nil, path end end
    if not Buildings.whole(value.x, -1000000, 1000000) then return nil, path .. ".x" end
    if not Buildings.whole(value.y, -1000000, 1000000) then return nil, path .. ".y" end
    if not Buildings.whole(value.z, -32, 31) then return nil, path .. ".z" end
    return { x = value.x, y = value.y, z = value.z }
end

function Buildings.roomName(value)
    if SC.StableValue.isAddonText(value, 64) then return string.lower(value) end
end

function Buildings.bounds(id)
    if type(id) ~= "string" or #id > 32 then return end
    local x, y, x2, y2 = string.match(id, "^(%d+):(%d+):(%d+):(%d+)$")
    x, y, x2, y2 = tonumber(x), tonumber(y), tonumber(x2), tonumber(y2)
    if x and x2 > x and y2 > y and x2 - x < LIMIT and y2 - y < LIMIT
        and x2 <= 30000 and y2 <= 30000 and id == table.concat({ x, y, x2, y2 }, ":") then
        return { x1 = x, y1 = y, x2 = x2, y2 = y2, z = 0 }
    end
end

local function grid()
    return type(getWorld) == "function" and U().call(getWorld(), "getMetaGrid") or nil
end

function Buildings.onMap(point)
    local meta = grid()
    return not meta or U().call(meta, "isValidSquare", point.x, point.y) ~= false
end

function Buildings.player()
    local player = type(getSpecificPlayer) == "function" and getSpecificPlayer(0) or nil
    if player and not U().isDead(player) then return player end
end

local function query(meta, x, y, width, height)
    if not meta or not ArrayList then return end
    local made, list = pcall(function() return ArrayList.new() end)
    if not made or not list then return end
    local _, ok = U().call(meta, "getBuildingsIntersecting", x, y, width, height, list)
    if ok and SC.NativeList.size(list) <= 4096 then return list end
end

local function definitionsIn(meta, left, top, right, bottom)
    local definitions, seen = {}, {}
    if left >= right or top >= bottom then return definitions end
    -- In 42.23 the native walk across cells uses the grid's dimensions.
    -- Start one query in each intersecting cell to cover the whole rectangle.
    for y = math.floor(top / META_CELL_SIZE) * META_CELL_SIZE, bottom - 1, META_CELL_SIZE do
        for x = math.floor(left / META_CELL_SIZE) * META_CELL_SIZE, right - 1, META_CELL_SIZE do
            local sx, sy = math.max(x, left), math.max(y, top)
            local ex, ey = math.min(x + META_CELL_SIZE, right), math.min(y + META_CELL_SIZE, bottom)
            local list = query(meta, sx, sy, ex - sx, ey - sy)
            if not list then return end
            for index = 0, SC.NativeList.size(list) - 1 do
                local def = SC.NativeList.get(list, index)
                if def and not seen[def] then definitions[#definitions + 1], seen[def] = def, true end
            end
        end
    end
    return definitions
end

local function readFootprint(def)
    local x, y = U().call(def, "getX"), U().call(def, "getY")
    local x2, y2 = U().call(def, "getX2"), U().call(def, "getY2")
    if not x or not y or not x2 or not y2 then return end
    local id = table.concat({ x, y, x2, y2 }, ":")
    local bounds = Buildings.bounds(id)
    if not bounds then return end
    return { id = id, def = def, bounds = bounds,
        anchor = { x = math.floor((x + x2) / 2), y = math.floor((y + y2) / 2), z = 0 } }
end

local function footprint(def, readOnly)
    if readOnly then return readFootprint(def) end
    if footprints[def] == nil then footprints[def] = readFootprint(def) or false end
    return footprints[def] or nil
end

local function describe(def, readOnly)
    local area = footprint(def, readOnly)
    if not area then return end
    local place = SC.ExpeditionPlaces.describeBuilding(def, true)
    if not place or not place.groundFloor or place.id ~= area.id then return end
    if place.minLevel < 0 and place.maxLevel > 0 then
        local rooms, ground = U().call(def, "getRooms"), false
        for index = 0, SC.NativeList.size(rooms) - 1 do
            if U().call(SC.NativeList.get(rooms, index), "getZ") == 0 then ground = true break end
        end
        if not ground then return end
    end
    place.def, place.bounds, place.roomNames = def, area.bounds, {}
    for _, room in ipairs(place.rooms) do place.roomNames[room] = true end
    return place
end

local function description(def, readOnly)
    if readOnly then return describe(def, true) end
    if cache[def] == nil then
        local place = describe(def)
        cache[def] = place or false
        if place then byId[place.id] = place end
    end
    return cache[def] or nil
end

-- A draft preview resolves the exact footprint without changing any search
-- cache. Its room rectangles belong only to the new descriptor.
function Buildings.resolve(id, refresh, readOnly)
    local bounds = Buildings.bounds(id)
    if not bounds then return end
    if not readOnly and not refresh and byId[id] then return byId[id] end
    local meta = grid()
    if not meta then return nil, "api_unavailable" end
    local centerX, centerY = math.floor((bounds.x1 + bounds.x2) / 2), math.floor((bounds.y1 + bounds.y2) / 2)
    local def = U().call(meta, "getBuildingAt", centerX, centerY, 0)
    local place = def and description(def, readOnly)
    if place and place.id == id then return place end
    local nearby = definitionsIn(meta, bounds.x1, bounds.y1, bounds.x2 + 1, bounds.y2 + 1)
    if not nearby then return nil, "api_unavailable" end
    for _, candidate in ipairs(nearby) do
        local area = footprint(candidate, readOnly)
        if area and area.id == id then return description(candidate, readOnly) end
    end
end

function Buildings.stash(place)
    local called, stash = SC.Call.static(StashSystem, "isStashBuilding", place.def)
    return called and stash == true
end

function Buildings.blocked(place, owner, readOnly)
    local factions = SC.Factions
    local reason = factions and factions.authoredHouseBlocked(place, owner)
    if reason then return reason end
    if SC.PlacedSites and SC.PlacedSites.reserves(place.bounds, owner, readOnly) then return "home_claimed" end
    if Buildings.stash(place) then return "home_claimed" end
end

function Buildings.loaded(place)
    local b = place.bounds
    local utility = U()
    return utility.gridSquare(b.x1, b.y1, 0) and utility.gridSquare(b.x2 + 1, b.y1, 0)
        and utility.gridSquare(b.x1, b.y2 + 1, 0) and utility.gridSquare(b.x2 + 1, b.y2 + 1, 0)
end

function Buildings.rectangles(place)
    if place.rectangles then return place.rectangles end
    local utility, result = U(), {}
    local rooms = utility.call(place.def, "getRooms")
    for index = 0, SC.NativeList.size(rooms) - 1 do
        local room = SC.NativeList.get(rooms, index)
        local name = Buildings.roomName(utility.call(room, "getName"))
        local z = utility.call(room, "getZ")
        local rects = utility.call(room, "getRects")
        local count = SC.NativeList.size(rects)
        if count > 128 then return {} end
        for slot = 0, count - 1 do
            local rect = SC.NativeList.get(rects, slot)
            local x, y = utility.call(rect, "getX"), utility.call(rect, "getY")
            local w, h = utility.call(rect, "getW"), utility.call(rect, "getH")
            local b = place.bounds
            if Buildings.whole(z, -32, 31) and Buildings.whole(x, b.x1, b.x2)
                and Buildings.whole(y, b.y1, b.y2) and Buildings.whole(w, 1, b.x2 - x + 1)
                and Buildings.whole(h, 1, b.y2 - y + 1) then
                result[#result + 1] = { x1 = x, y1 = y, x2 = x + w - 1, y2 = y + h - 1, z = z, room = name }
            end
        end
    end
    place.rectangles = result
    return result
end

function Buildings.home(place)
    for _, rect in ipairs(Buildings.rectangles(place)) do
        if rect.z == 0 then return { x = rect.x1, y = rect.y1, z = 0 } end
    end
end

function Buildings.burned(square)
    local flag = IsoFlagType and IsoFlagType.burntOut
    return flag and U().call(square, "has", flag) == true
end

-- Advance room rectangles without building a list of their squares.
function Buildings.step(rects, cursor)
    local index = cursor.rect or 1
    local rect = rects[index]
    if not rect then return end
    local x, y = cursor.x or rect.x1, cursor.y or rect.y1
    if x < rect.x2 then
        cursor.x, cursor.y = x + 1, y
    elseif y < rect.y2 then
        cursor.x, cursor.y = rect.x1, y + 1
    else
        cursor.rect, cursor.x, cursor.y = index + 1, nil, nil
    end
    return x, y, rect.z, rect.room
end

function Buildings.hasBurnedSquare(place)
    if not Buildings.loaded(place) then return false end
    local rects, cursor, utility = Buildings.rectangles(place), {}, U()
    while true do
        local x, y, z = Buildings.step(rects, cursor)
        if not x then return false end
        local square = utility.gridSquare(x, y, z)
        if square and Buildings.burned(square) then return true end
    end
end

function Buildings.hidden(player, square)
    if not player or U().canSee(player, square) then return false end
    local playerNum = U().call(player, "getPlayerNum")
    return playerNum == nil or U().call(square, "isCanSee", playerNum) ~= true
end

local cardinal = { { -1, 0 }, { 0, -1 }, { 1, 0 }, { 0, 1 } }
local ROOM_COMPONENT_LIMIT = 24

function Buildings.readSquare(search, x, y, z)
    search.remaining = search.remaining - 1
    return U().gridSquare(x, y, z)
end

local function roomSquareKey(x, y, z)
    return x .. ":" .. y .. ":" .. z
end

local function walkable(square)
    return U().isSquareFree(square) and not U().squareOccupyingObject(square)
end

local function rememberComponent(walk, reachable)
    for _, node in ipairs(walk.queue) do walk.access[node.key] = reachable end
end

-- Return a connected floor square, true for an exit, false for a dead end,
-- or nil to resume this edge when the caller renews the read budget.
local function roomNeighbor(search, walk, here, side, z)
    local offset = cardinal[side]
    local x, y = here.x + offset[1], here.y + offset[2]
    local key = roomSquareKey(x, y, z)
    if walk.seen[key] or walk.access[key] == false then return false end
    if not walk.checkBelow then
        if search.remaining <= 0 and not search.finishWalk then return nil end
        local square = Buildings.readSquare(search, x, y, z)
        if not square and z == 0 then search.incomplete = true end
        local topology = SC.Topology
        if square then
            local _, barrier = topology.barrierBetween(here.square, square)
            if barrier ~= "open" and barrier ~= "door" then return false end
            if topology.squareHasStairs(square) then return true end
        end
        if U().call(square, "TreatAsSolidFloor") == true then
            if not walkable(square) then return false end
            local room = U().call(square, "getRoom")
            if room ~= nil and room ~= walk.room or U().call(square, "isOutside") == true
                or walk.access[key] == true then return true end
            walk.seen[key] = true
            return { x = x, y = y, square = square, key = key }
        end
        if side < 3 then return false end
        -- A descending stair can be below an east or south opening in the floor.
        walk.checkBelow = true
    end
    if search.remaining <= 0 and not search.finishWalk then return nil end
    local tread = Buildings.readSquare(search, x, y, z - 1)
    walk.checkBelow = nil
    local facing = side == 3 and "HasStairTopWest" or "HasStairTopNorth"
    return U().call(tread, facing) == true
end

-- A large connected floor area qualifies even before an exit is found. A
-- cupboard can touch several components, so look at each one separately.
function Buildings.roomAccess(search, square, point)
    local key = roomSquareKey(point.x, point.y, point.z)
    local topology = SC.Topology
    local walk = search.walk
    if not walk or walk.key ~= key then
        local room = U().call(square, "getRoom")
        local access = search.access[room or false]
        if not access then
            access = {}
            search.access[room or false] = access
        end
        if access[key] ~= nil then return access[key] end
        if topology.squareHasStairs(square) then
            access[key] = true
            return true
        end
        local origin = { x = point.x, y = point.y, square = square, key = key }
        local clear = walkable(square)
        walk = { key = key, room = room, head = 1, side = 1, access = access, origin = origin,
            originSide = clear and #cardinal + 1 or 1, queue = clear and { origin } or {}, seen = { [key] = true } }
        search.walk = walk
    end
    while true do
        local here = walk.queue[walk.head]
        if not here and #walk.queue > 0 then
            rememberComponent(walk, false)
            walk.queue, walk.head = {}, 1
        end
        if not here and walk.originSide > #cardinal then
            walk.access[key], search.walk = false, nil
            return false
        end
        local side = here and walk.side or walk.originSide
        local neighbor = roomNeighbor(search, walk, here or walk.origin, side, point.z)
        if neighbor == nil then return nil end
        if type(neighbor) == "table" then walk.queue[#walk.queue + 1] = neighbor end
        if neighbor == true or #walk.queue > ROOM_COMPONENT_LIMIT then
            rememberComponent(walk, true)
            walk.access[key], search.walk = true, nil
            return true
        end
        if here then
            walk.side = walk.side + 1
            if walk.side > #cardinal then walk.head, walk.side = walk.head + 1, 1 end
        else
            walk.originSide = walk.originSide + 1
        end
    end
end

function Buildings.roomDistance(rects, room, x, y, z)
    local best = math.huge
    for _, rect in ipairs(rects) do
        if rect.room == room then
            local dx = math.max(rect.x1 - x, x - rect.x2, 0)
            local dy = math.max(rect.y1 - y, y - rect.y2, 0)
            best = math.min(best, dx * dx + dy * dy + (rect.z - z)^2)
        end
    end
    return best
end

function Buildings.spawnPoint(value, player, usable)
    if type(value) ~= "table" or getmetatable(value) ~= nil then return nil, "spawn_invalid" end
    for key in pairs(value) do if key ~= "place" and key ~= "room" then return nil, "spawn_invalid" end end
    local place = Buildings.resolve(value.place)
    local room = Buildings.roomName(value.room)
    if not place or value.room ~= nil and (not room or not place.roomNames[room]) then return nil, "spawn_invalid" end
    if not player or not Buildings.loaded(place) then return nil, "square_unavailable" end
    -- An arrival is synchronous. Let the last candidate finish the bounded
    -- access check even if reading that candidate spent the scan budget.
    local rects, search = Buildings.rectangles(place), { remaining = 124, access = {}, finishWalk = true }
    local rejected, fallback, nearest
    for pass = 1, 2 do
        if pass == 2 and (not room or not rejected) then break end
        local cursor = {}
        while search.remaining > 0 do
            local rect = rects[cursor.rect or 1]
            if not rect then break end
            if (not room or rect.room == room) == (pass == 1) then
                local x, y, z = Buildings.step(rects, cursor)
                local distance = pass == 2 and Buildings.roomDistance(rects, room, x, y, z)
                if pass == 1 or not nearest or distance < nearest then
                    local square = Buildings.readSquare(search, x, y, z)
                    local point = { x = x, y = y, z = z }
                    if square and usable(square, point) and U().isClearActorSpawnSquare(square)
                        and Buildings.hidden(player, square) then
                        local accessible = Buildings.roomAccess(search, square, point)
                        if accessible then
                            if pass == 1 then return point end
                            fallback, nearest = point, distance
                        elseif accessible == false then
                            rejected = true
                        end
                    end
                end
            else
                cursor.rect = (cursor.rect or 1) + 1
            end
        end
    end
    if fallback then return fallback end
    return nil, "square_unsafe"
end

local findFields = { kind = true, rooms = true, near = true, minDistance = true, maxDistance = true, allowVisited = true }

local function wallDistanceSq(b, x, y)
    local dx, dy = math.max(b.x1 - x, x - b.x2, 0), math.max(b.y1 - y, y - b.y2, 0)
    if dx == 0 and dy == 0 then return math.min(x - b.x1, b.x2 - x, y - b.y1, b.y2 - y)^2 end
    return dx * dx + dy * dy
end

local function wrong(path, rule) return nil, "place_invalid", path, rule end

local function available(place, request, x, y, minSq, maxSq)
    local distance = wallDistanceSq(place.bounds, x, y)
    if distance < minSq or distance > maxSq then return false end
    if not request.allowVisited and U().call(place.def, "isHasBeenVisited") == true then return false end
    return not Buildings.blocked(place)
end

local function matches(place, kind, rooms)
    if kind and SC.Places.publicKind(place.kind) ~= kind then return false end
    for _, room in ipairs(rooms) do if not place.roomNames[room] then return false end end
    return true
end

-- BuildingDef.getRoom(name) checks names without case. A definite miss
-- avoids reading the rest of the building, even on a cold search.
local function roomPossible(def, name)
    if not name then return true end
    local ok, room = SC.Call.method(def, "getRoom", name)
    return not ok or room ~= nil
end

local function roll(n)
    if type(ZombRand) == "function" then return ZombRand(n) end
    return math.random(n) - 1
end

function Buildings.find(request)
    if type(request) ~= "table" or getmetatable(request) ~= nil then return wrong("request", "must be a plain table") end
    for key in pairs(request) do
        if not findFields[key] then return wrong(type(key) == "string" and key or "request", "is not a search field") end
    end
    if request.kind ~= nil and not SC.Places.isBuildingKind(request.kind) then return wrong("kind", "must be a building kind") end
    if request.allowVisited ~= nil and type(request.allowVisited) ~= "boolean" then return wrong("allowVisited", "must be a boolean") end
    local min, max = request.minDistance, request.maxDistance
    if min == nil then min = 0 end
    if max == nil then max = 500 end
    if not SC.StableValue.isFinite(max) or max < 0 or max > 500 then return wrong("maxDistance", "must be from 0 to 500") end
    if not SC.StableValue.isFinite(min) or min < 0 or min > max then return wrong("minDistance", "must be from 0 to maxDistance") end
    local rooms = {}
    if request.rooms ~= nil then
        local dense, count = SC.StableValue.denseArray(request.rooms, "rooms", nil, 256, 0)
        if not dense or getmetatable(request.rooms) ~= nil then return wrong("rooms", "must be a list of room names") end
        for index = 1, count do
            rooms[index] = Buildings.roomName(request.rooms[index])
            if not rooms[index] then return wrong("rooms[" .. index .. "]", "must be a room name") end
        end
    end
    local x, y
    if request.near ~= nil then
        local near = request.near
        if type(near) ~= "table" or getmetatable(near) ~= nil then return wrong("near", "must give x and y") end
        for key in pairs(near) do if key ~= "x" and key ~= "y" then return wrong("near", "must give x and y") end end
        x, y = near.x, near.y
        if not SC.StableValue.isFinite(x) or math.abs(x) > 1000000 then return wrong("near.x", "must be a map coordinate") end
        if not SC.StableValue.isFinite(y) or math.abs(y) > 1000000 then return wrong("near.y", "must be a map coordinate") end
    else
        local player = Buildings.player()
        if player then x, y = U().position(player) end
        if x == nil then return nil, "api_unavailable" end
    end
    local meta = grid()
    if not meta then return nil, "api_unavailable" end
    -- The native query intersects rooms. A wall of the bounding box can be
    -- a full building width from the nearest room on an irregular footprint.
    local margin = LIMIT
    local left, top = math.max(0, math.floor(x - max) - margin), math.max(0, math.floor(y - max) - margin)
    local right, bottom = math.min(30001, math.ceil(x + max) + margin), math.min(30001, math.ceil(y + max) + margin)
    local definitions = definitionsIn(meta, left, top, right, bottom)
    if not definitions then return nil, "api_unavailable" end
    local picked, seenIds = nil, {}
    local minSq, maxSq = min * min, max * max
    -- Draw without replacement. The first match in a random permutation
    -- is uniform among eligible buildings, even when there is only one.
    for remaining = #definitions, 1, -1 do
        local slot = roll(remaining) + 1
        local def = definitions[slot]
        definitions[slot] = definitions[remaining]
        local place = cache[def]
        if place ~= false and (place or roomPossible(def, rooms[1])) then
            local area = place or footprint(def)
            if area and not seenIds[area.id] then
                seenIds[area.id] = true
                if (not place or matches(place, request.kind, rooms))
                    and available(area, request, x, y, minSq, maxSq) then
                    place = place or description(def)
                    if place and matches(place, request.kind, rooms) then
                        picked = place
                        break
                    end
                end
            end
        end
    end
    if not picked then return nil, "place_not_found" end
    if not picked.text then picked.text = SC.Places.describeBuildingText(picked) end
    local names = {}
    for i, name in ipairs(picked.rooms) do names[i] = name end
    return { id = picked.id, kind = SC.Places.publicKind(picked.kind), rooms = names,
        x = picked.anchor.x, y = picked.anchor.y, z = picked.anchor.z, text = picked.text }
end

function Buildings.reset() cache, byId, footprints = {}, {}, {} end

return Buildings
