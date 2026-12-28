-- SPDX-License-Identifier: MIT
-- Places for add-ons: watched spots that call back when the player steps in
-- from outside, and a spot described in words from the map's street data and
-- the rooms of the building there. Watches last one session and are never
-- saved; add-ons set them again when the game is ready.

local SC = LivingFellows
local Places = {}
SC.Places = Places

local WATCHES_PER_OWNER, RADIUS_MAX, SIDE_MAX = 64, 100, 200
-- A building whose middle is this close to a street is "on" it.
local NEAR_STREET_M = 20
local CACHE_LIMIT = 128
local rules = {
    area = "must be a plain table: x, y and radius, or x1, y1, x2 and y2, with an optional z",
    coordinate = "must be a whole map coordinate",
    level = "must be a whole map level from -32 to 31",
    radius = "must be a number of meters from 1 to 100",
    side = "must be at least the first corner and at most 200 meters past it",
    point = "must be a plain table with whole-number x and y and an optional z",
}
-- LF's building classes, as add-ons see them, and as words.
local KINDS = {
    residence = "house", store = "store", gas_station = "gas_station", police = "police",
    fire = "fire_station", unclassified = "building",
}
local WORDS = {
    house = "house", store = "store", gas_station = "gas station", police = "police station",
    fire_station = "fire station", building = "building",
}
local DIRECTIONS = {
    N = "north", S = "south", E = "east", W = "west",
    NE = "northeast", NW = "northwest", SE = "southeast", SW = "southwest",
}

local watches, byHandle, counts = {}, {}, {}
local prefix, serial = nil, 0
local cache, cacheOrder = {}, {}

local function U() return SC.GameplayUtil end

local function whole(value, lower, upper)
    return type(value) == "number" and value == value and value >= lower and value <= upper and value % 1 == 0
end

local function localPlayer()
    if type(getSpecificPlayer) ~= "function" then return nil end
    local okay, player = pcall(getSpecificPlayer, 0)
    if okay then return player end
end

local function plain(value)
    return type(value) == "table" and getmetatable(value) == nil
end

-- Returns a copied circle { circle, x, y, z, radius } or box { x1, y1, x2, y2, z }.
local function checkArea(area)
    if not plain(area) then return nil, "area", rules.area end
    local circle = area.radius ~= nil
    for key in pairs(area) do
        local allowed = key == "z"
            or circle and (key == "x" or key == "y" or key == "radius")
            or not circle and (key == "x1" or key == "y1" or key == "x2" or key == "y2")
        if not allowed then return nil, "area", rules.area end
    end
    if area.z ~= nil and not whole(area.z, -32, 31) then return nil, "area.z", rules.level end
    if circle then
        if not whole(area.x, -1000000, 1000000) then return nil, "area.x", rules.coordinate end
        if not whole(area.y, -1000000, 1000000) then return nil, "area.y", rules.coordinate end
        local radius = area.radius
        if type(radius) ~= "number" or radius ~= radius or radius < 1 or radius > RADIUS_MAX then
            return nil, "area.radius", rules.radius
        end
        return { circle = true, x = area.x, y = area.y, z = area.z, radius = radius }
    end
    if not whole(area.x1, -1000000, 1000000) then return nil, "area.x1", rules.coordinate end
    if not whole(area.y1, -1000000, 1000000) then return nil, "area.y1", rules.coordinate end
    if not whole(area.x2, area.x1, area.x1 + SIDE_MAX) then return nil, "area.x2", rules.side end
    if not whole(area.y2, area.y1, area.y1 + SIDE_MAX) then return nil, "area.y2", rules.side end
    return { x1 = area.x1, y1 = area.y1, x2 = area.x2, y2 = area.y2, z = area.z }
end

-- A circle is measured from the middle of its square; a box holds whole squares.
local function inside(area, x, y, z)
    if area.z ~= nil and math.floor(z) ~= area.z then return false end
    if area.circle then
        local dx, dy = x - (area.x + 0.5), y - (area.y + 0.5)
        return dx * dx + dy * dy <= area.radius * area.radius
    end
    return x >= area.x1 and x < area.x2 + 1 and y >= area.y1 and y < area.y2 + 1
end

local function playerPosition()
    local player = localPlayer()
    if not player or U().isDead(player) then return nil end
    return U().position(player)
end

-- A watch set while the player is already inside fires the next time they enter.
function Places.watch(owner, area, onEnter)
    local copy, path, rule = checkArea(area)
    if not copy then return nil, "place_invalid", path, rule end
    if onEnter ~= nil and type(onEnter) ~= "function" then
        return nil, "place_invalid", "onEnter", "must be a function"
    end
    if (counts[owner] or 0) >= WATCHES_PER_OWNER then return nil, "watch_limit_reached" end
    if not prefix then prefix = "lf-place:" .. tostring(math.floor(U().nowMs())) .. ":" end
    serial = serial + 1
    local handle = prefix .. tostring(serial)
    local x, y, z = playerPosition()
    local watch = { handle = handle, owner = owner, area = copy, onEnter = onEnter,
        inside = x ~= nil and inside(copy, x, y, z or 0) }
    watches[#watches + 1] = watch
    byHandle[handle] = watch
    counts[owner] = (counts[owner] or 0) + 1
    return handle
end

local function drop(index, watch)
    table.remove(watches, index)
    byHandle[watch.handle] = nil
    counts[watch.owner] = (counts[watch.owner] or 1) - 1
    if counts[watch.owner] <= 0 then counts[watch.owner] = nil end
end

function Places.unwatch(owner, handle)
    local watch = type(handle) == "string" and byHandle[handle] or nil
    if not watch or watch.owner ~= owner then return false, "watch_not_found" end
    for index, entry in ipairs(watches) do
        if entry == watch then
            drop(index, watch)
            return true
        end
    end
    return false, "watch_not_found"
end

-- Runs on the existing one-second services slice. Every watch is a few
-- arithmetic checks; callbacks run after all of them, so a callback that
-- watches or unwatches cannot skip another watch.
function Places.pulse()
    if #watches == 0 then return true end
    local x, y, z = playerPosition()
    if x == nil then return true end
    z = z or 0
    local entered = {}
    for _, watch in ipairs(watches) do
        local now = inside(watch.area, x, y, z)
        if now and not watch.inside then entered[#entered + 1] = watch end
        watch.inside = now
    end
    local px, py, pz = math.floor(x), math.floor(y), math.floor(z)
    for _, watch in ipairs(entered) do
        if byHandle[watch.handle] == watch then
            if SC.Lifecycle then SC.Lifecycle.publishPlaceEntered(watch.owner, watch.handle, px, py, pz) end
            if watch.onEnter then pcall(watch.onEnter, { handle = watch.handle, x = px, y = py, z = pz }) end
        end
    end
    return true
end

-- A disabled add-on's watches end at once.
function Places.dropOwner(owner)
    local index = 1
    while index <= #watches do
        local watch = watches[index]
        if watch.owner == owner then drop(index, watch) else index = index + 1 end
    end
end

local function buildingKind(x, y)
    local world = type(getWorld) == "function" and getWorld() or nil
    local grid = world and select(1, U().call(world, "getMetaGrid")) or nil
    local building = grid and select(1, U().call(grid, "getBuildingAt", x, y, 0)) or nil
    local places = SC.ExpeditionPlaces
    if not building or not places or type(places.describeBuilding) ~= "function" then return nil end
    local place = places.describeBuilding(building, true)
    if type(place) ~= "table" then return nil end
    return KINDS[place.kind] or "building", place.anchor
end

local function phrase(kind, street, meters, direction)
    local word = WORDS[kind]
    if street then
        if meters <= NEAR_STREET_M then
            return word and ("the " .. word .. " on " .. street) or ("on " .. street)
        end
        local where = tostring(meters) .. " meters " .. direction .. " of " .. street
        return word and ("the " .. word .. " " .. where) or where
    end
    return word and ("the " .. word) or nil
end

function Places.publicKind(kind) return KINDS[kind] or "building" end

function Places.isBuildingKind(kind) return WORDS[kind] ~= nil end

local function wordsAt(kind, anchor)
    local factions = SC.Factions
    local location = factions and type(factions.describeLocation) == "function"
        and factions.describeLocation(anchor) or nil
    local nearest = type(location) == "table" and location.nearestStreet or nil
    local street = type(nearest) == "table" and type(nearest.name) == "string" and nearest.name ~= ""
        and nearest.name or nil
    local meters = street and tonumber(location.distance) or nil
    local direction = street and DIRECTIONS[location.direction] or nil
    if not meters or not direction then street, meters, direction = nil, nil, nil end
    return { kind = kind, street = street, meters = meters, direction = direction,
        text = phrase(kind, street, meters, direction) }
end

function Places.warmStreets()
    if SC.Factions and SC.Factions.streetDataApi then SC.Factions.streetDataApi(true) end
end

function Places.describeBuildingText(place)
    return wordsAt(Places.publicKind(place.kind), place.anchor).text
end

local function build(x, y, z)
    local kind, anchor = buildingKind(x, y)
    return wordsAt(kind or "outdoors", anchor or { x = x, y = y, z = 0 })
end

local function copy(result)
    return { kind = result.kind, street = result.street, meters = result.meters,
        direction = result.direction, text = result.text }
end

-- One exact square. A missing square is inconclusive, unlike a missing world.
-- Walkability describes the tile itself. Room access is a separate site check.
function Places.inspect(point)
    local result, key = SC.GroupDefinition.copyPoint(point)
    if not result then
        local path = key and ("point." .. key) or "point"
        return nil, "place_invalid", path
    end
    local utility = U()
    local cell = utility and utility.cell()
    if not cell then return nil, "api_unavailable" end
    local square, found = utility.call(cell, "getGridSquare", result.x, result.y, result.z)
    if not found then return nil, "api_unavailable" end
    result.loaded = square ~= nil
    if not square then return result end

    local floor = utility.call(square, "TreatAsSolidFloor")
    if type(floor) == "boolean" then result.hasFloor = floor end
    local outside = utility.call(square, "isOutside")
    if type(outside) == "boolean" then result.outside = outside end
    local building, known = utility.call(square, "getBuilding")
    if known then result.hasBuilding = building ~= nil end
    result.room = utility.roomName(square)

    local free = utility.call(square, "isFree", false)
    if floor == false or free == false then result.walkable = false
    elseif floor == true and free == true then result.walkable = true end
    local moving = utility.call(square, "getMovingObjects")
    local count = SC.NativeList.checkedSize(moving)
    if count then result.occupied = count > 0 end
    return result
end

-- The street lookup reads the whole map's street data, so the last 128
-- described squares are kept for the session.
function Places.describe(point)
    if not plain(point) then return nil, "place_invalid", "point", rules.point end
    for key in pairs(point) do
        if key ~= "x" and key ~= "y" and key ~= "z" then return nil, "place_invalid", "point", rules.point end
    end
    if not whole(point.x, -1000000, 1000000) then return nil, "place_invalid", "point.x", rules.coordinate end
    if not whole(point.y, -1000000, 1000000) then return nil, "place_invalid", "point.y", rules.coordinate end
    if point.z ~= nil and not whole(point.z, -32, 31) then return nil, "place_invalid", "point.z", rules.level end
    local key = tostring(point.x) .. ":" .. tostring(point.y)
    local known = cache[key]
    if not known then
        known = build(point.x, point.y, point.z or 0)
        cache[key] = known
        cacheOrder[#cacheOrder + 1] = key
        while #cacheOrder > CACHE_LIMIT do cache[table.remove(cacheOrder, 1)] = nil end
    end
    return copy(known)
end

function Places.reset()
    watches, byHandle, counts = {}, {}, {}
    prefix, serial = nil, 0
    cache, cacheOrder = {}, {}
end

function Places.watchCount()
    return #watches
end

return Places
