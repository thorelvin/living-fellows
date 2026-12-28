-- SPDX-License-Identifier: MIT
-- API 1.0 step Q4c through the public facade, with all calls available:
-- lf.places.watch / unwatch with the owner-only place.entered event, and
-- lf.places.describe. The street lookup and building rooms are fakes here
-- with the shapes SCFactions.describeLocation and
-- SCExpeditionPlaces.describeBuilding return.

local SC = LivingFellows
local API, Host, Places = SC.API, SC.ApiHost, SC.Places
local checks = 0
-- The group loads every module up front; registration's requires are no-ops.
function require() return true end

local function check(value, message)
    checks = checks + 1
    assert(value, "api places check " .. tostring(checks) .. ": " .. message)
end

local clock = 100000
SC.GameplayUtil.nowMs = function() return clock end
local player = { x = 0.5, y = 0.5, z = 0 }
local playerGone = false
function getSpecificPlayer() if not playerGone then return player end end
SC.GameplayUtil.isDead = function(value) return value ~= nil and value.dead == true end
local function standAt(x, y, z) player.x, player.y, player.z = x, y, z or 0 end

-- Map fakes: buildings by footprint square, streets by the asked position.
local buildings, streets, located = {}, {}, {}
local grid = { getBuildingAt = function(_, x, y, z) return buildings[x .. ":" .. y .. ":" .. z] end }
function getWorld() return { getMetaGrid = function() return grid end } end
SC.ExpeditionPlaces = { describeBuilding = function(building, deferStreet)
    assert(deferStreet == true, "places asks for the building without its street")
    return { kind = building.kind, anchor = building.anchor, label = "fixture" }
end }
SC.Factions = { describeLocation = function(position)
    located[#located + 1] = { x = position.x, y = position.y }
    local street = streets[position.x .. ":" .. position.y]
    if not street then return { x = position.x, y = position.y, address = "House near" } end
    return { x = position.x, y = position.y, direction = street.direction, distance = street.distance,
        nearestStreet = { name = street.name, distance = street.distance, x = 0, y = 0 } }
end }

-- Add-ons: three with the same API.
local one = assert(API.addon({ id = "pl.one", name = "Places one", version = "1", api = "1.0" }))
local two = assert(API.addon({ id = "pl.two", name = "Places two", version = "1", api = "1.0" }))
local three = assert(API.addon({ id = "pl.three", name = "Places three", version = "1", api = "1.0" }))
check(type(one.places) == "table" and type(one.places.watch) == "function"
    and type(one.places.unwatch) == "function" and type(one.places.describe) == "function",
    "a 1.0 add-on has lf.places.watch, unwatch and describe")
local heardOne, heardTwo = {}, {}
check(one.events.on("place.entered", function(data) heardOne[#heardOne + 1] = data end)
    and two.events.on("place.entered", function(data) heardTwo[#heardTwo + 1] = data end),
    "a 1.0 add-on can listen to place.entered")

SC.State = SC.State or {}
SC.State.active = false
-- A readable cell cannot make an inactive owner or a pre-ready call valid.
local originalCell = getCell
getCell = function() return { getGridSquare = function() return nil end } end
check(select(2, one.places.inspect({ x = 1, y = 2, z = 0 })) == "api_unavailable",
    "tile inspection requires an active add-on")
check(Host.seal(), "the add-ons seal")
SC.State.active = true
check(select(2, one.places.inspect({ x = 1, y = 2, z = 0 })) == "api_unavailable",
    "tile inspection waits for game.ready after the add-on binds")
getCell = originalCell
local delivered
Host.startRuntime({
    lowestStockPriority = function() return 2 end,
    register = function(_, _, _, callback) delivered = callback; return true end,
    unregister = function() delivered = nil; return true end,
}, { preciseNowMs = function() return 0 end })
local function drain()
    for _ = 1, 20 do
        if not delivered then return end
        local _, _, more = delivered(nil, 1000)
        if not more then return end
    end
end
local function recordOf(id)
    for _, record in ipairs(Host.ordered()) do
        if record.id == id then return record end
    end
end
local function field(result, reason, path)
    return result[1] == nil and result[2] == reason and result[3] == path
end
local function pulse() Places.pulse(clock) end

-- Inspect exactly one selected square without looking at neighboring levels or
-- creating a missing one. An engine read can fail without saying anything about
-- the square's occupants.
do
    local inspect, priorCell = one.places.inspect, getCell
    local reads, created = {}, 0
    local inside = {
        getBuilding = function() return {} end,
        getRoom = function() return { getName = function() return "bedroom" end } end,
        TreatAsSolidFloor = function() return true end, isOutside = function() return false end,
        isFree = function(_, moving) return moving == false end,
        getMovingObjects = function() return { size = function() return 1 end } end,
    }
    local outside = {
        getBuilding = function() return nil end, getRoom = function() return nil end,
        isOutside = function() return true end, TreatAsSolidFloor = function() return true end,
        getMovingObjects = function() return { size = function() return 0 end } end,
        isFree = function() return false end,
    }
    local failed = {
        getMovingObjects = function() return { size = function() error("no object count") end } end,
        isOutside = function() error("no outside information") end,
        getBuilding = function() error("no building information") end,
        TreatAsSolidFloor = function() return false end, isFree = function() return true end,
    }
    local cell = {
        getGridSquare = function(_, x, y, z)
            reads[#reads + 1] = { x, y, z }
            if z == -1 then return inside end
            if z == 0 then return outside end
            if z == 2 then return failed end
            if z == 3 then error("grid unavailable") end
        end,
        getOrCreateGridSquare = function() created = created + 1 end,
    }
    local selected = { x = -42, y = 123, z = -1 }
    local calls = 0
    function getCell() calls = calls + 1; return cell end
    local function invalid(point, path)
        check(field({ inspect(point) }, "place_invalid", path), "reject " .. path .. " before lookup")
    end
    invalid(false, "point")
    invalid({ x = 1, y = 2 }, "point.z")
    invalid({ x = 1.25, y = 2, z = 0 }, "point.x")
    invalid({ x = 1, y = -1000001, z = 0 }, "point.y")
    invalid({ x = 1000001, y = 1, z = 0 }, "point.x")
    invalid({ x = 1, y = 1, z = 32 }, "point.z")
    invalid({ x = 1, y = 1, z = -33 }, "point.z")
    invalid({ x = 1, y = 1, z = -0.5 }, "point.z")
    invalid({ x = 1, y = 1, z = 0, floor = 3 }, "point")
    invalid(setmetatable({}, { __index = selected }), "point")
    check(calls == 0 and #reads == 0, "no world access for invalid coordinates")
    local a = assert(inspect(selected))
    check(a.loaded and a.x == -42 and a.y == 123 and a.z == -1 and #reads == 1
        and reads[1][1] == -42 and reads[1][2] == 123 and reads[1][3] == -1, "inspect the selected basement")
    check(a.hasFloor and a.hasBuilding and a.outside == false and a.room == "bedroom"
        and a.walkable and a.occupied, "movement and occupancy are separate observations")
    a.room, a.z, a.loaded, a.occupied = "edited", 1, false, false
    local b = inspect(selected)
    check(b.room == "bedroom" and b.z == -1 and b.loaded and b.occupied and b ~= a
        and selected.loaded == nil and selected.z == -1, "detached result and unchanged point")
    b = inspect({ x = -42, y = 123, z = 0 })
    check(b.loaded and b.room == nil and b.outside and b.hasBuilding == false
        and b.occupied == false and b.walkable == false, "blocked exterior with no moving objects")
    b = inspect({ x = -42, y = 123, z = 2 })
    check(b.loaded and b.hasFloor == false and b.walkable == false and b.outside == nil
        and b.occupied == nil and b.hasBuilding == nil, "unreadable properties are unknown")
    for _, level in ipairs({ -32, 31 }) do
        b = inspect({ x = 1000000, y = -1000000, z = level })
        check(b.loaded == false and b.z == level and b.x == 1000000 and b.y == -1000000
            and b.hasBuilding == nil and b.outside == nil and b.room == nil and b.hasFloor == nil
            and b.occupied == nil and b.walkable == nil, "absent square at the inclusive limits")
    end
    check(#reads == 6 and created == 0, "one read per valid point and no square creation")
    check(field({ inspect({ x = 1, y = 1, z = 3 }) }, "api_unavailable"), "failed grid read")
    getCell = function() return nil end
    check(field({ inspect(selected) }, "api_unavailable"), "missing cell")
    getCell = priorCell
end

-- Shapes: a circle or a box, z optional.
local areaCases = {
    { 5, "area" }, { {}, "area.x1" }, { setmetatable({ x = 1, y = 1, radius = 3 }, {}), "area" },
    { { x = 1, y = 1, radius = 0 }, "area.radius" }, { { x = 1, y = 1, radius = 101 }, "area.radius" },
    { { x = 1, y = 1, radius = 0 / 0 }, "area.radius" }, { { x = 1, y = 1, radius = "3" }, "area.radius" },
    { { x = 1.5, y = 1, radius = 3 }, "area.x" }, { { x = 1, radius = 3 }, "area.y" },
    { { x = 1, y = 1, radius = 3, z = 32 }, "area.z" }, { { x = 1, y = 1, radius = 3, x2 = 4 }, "area" },
    { { x1 = 1, y1 = 1, x2 = 3, y2 = 3, w = 1 }, "area" }, { { x1 = 1, y1 = 1, x2 = 0, y2 = 3 }, "area.x2" },
    { { x1 = 1, y1 = 1, x2 = 202, y2 = 3 }, "area.x2" }, { { x1 = 1, y1 = 1, x2 = 3, y2 = 202 }, "area.y2" },
    { { x1 = 1, y1 = 1, x2 = 3 }, "area.y2" }, { { x1 = 1, y1 = 1.5, x2 = 3, y2 = 3 }, "area.y1" },
    { { x = 1, y = 1, radius = 3, z = 0.5 }, "area.z" },
}
for _, case in ipairs(areaCases) do
    check(field({ one.places.watch(case[1]) }, "place_invalid", case[2]), "a bad area names " .. case[2])
end
check(field({ one.places.watch({ x = 1, y = 1, radius = 3 }, 7) }, "place_invalid", "onEnter"),
    "a callback that is not a function is refused")
check(Places.watchCount() == 0, "a bad watch is not kept")
local wide = one.places.watch({ x1 = 1, y1 = 1, x2 = 201, y2 = 201 })
local round = one.places.watch({ x = 1, y = 1, radius = 100, z = -32 })
check(type(wide) == "string" and type(round) == "string" and string.match(wide, "^lf%-place:%d+:%d+$") ~= nil,
    "the largest box and circle are accepted, with session handles")
check(one.places.unwatch(wide) == true and one.places.unwatch(round) == true and Places.watchCount() == 0,
    "unwatch removes a watch")

-- Every entry from outside fires once: callback and event.
local entries = {}
local house = one.places.watch({ x = 10, y = 10, radius = 3 }, function(data) entries[#entries + 1] = data end)
pulse()
check(#entries == 0, "nothing fires while the player is away")
standAt(10.5, 11.5)
pulse()
drain()
check(#entries == 1 and entries[1].handle == house and entries[1].x == 10 and entries[1].y == 11 and entries[1].z == 0,
    "stepping in calls back with the handle and the player's square")
check(#heardOne == 1 and heardOne[1].handle == house and heardOne[1].x == 10 and heardOne[1].y == 11,
    "place.entered reports the same entry")
local keys = 0
for _ in pairs(heardOne[1]) do keys = keys + 1 end
check(keys == 4, "place.entered carries handle, x, y and z only")
check(#heardTwo == 0, "another add-on never hears it")
pulse(); pulse()
check(#entries == 1, "staying inside does not fire again")
standAt(20.5, 20.5)
pulse()
standAt(11.5, 10.5)
pulse()
check(#entries == 2, "leaving and coming back fires again")

-- A circle is measured from the middle of its square.
standAt(20.5, 20.5)
pulse()
standAt(13.4, 10.5)
pulse()
check(#entries == 3, "2.9 m from the middle is inside a 3 m circle")
standAt(13.6, 10.5)
pulse()
standAt(13.6, 10.5)
pulse()
check(#entries == 3, "3.1 m from the middle is outside")
check(one.places.unwatch(house) == true, "the house watch ends")

-- A box holds whole squares.
local boxed = 0
local box = one.places.watch({ x1 = 30, y1 = 30, x2 = 32, y2 = 31 }, function() boxed = boxed + 1 end)
standAt(33.0, 31.0); pulse()
check(boxed == 0, "the square past the box is outside")
standAt(32.9, 31.9); pulse()
check(boxed == 1, "the far edge of the last square is inside")
standAt(29.9, 30.5); pulse()
standAt(30.0, 30.0); pulse()
check(boxed == 2, "the first corner is inside")
one.places.unwatch(box)

-- z: a level matches only that floor; none matches any floor.
local upstairs, anyFloor = 0, 0
local floorOne = one.places.watch({ x = 50, y = 50, radius = 2, z = 1 }, function() upstairs = upstairs + 1 end)
local allFloors = one.places.watch({ x = 50, y = 50, radius = 2 }, function() anyFloor = anyFloor + 1 end)
standAt(50.5, 50.5, 0); pulse()
check(upstairs == 0 and anyFloor == 1, "the ground floor does not enter a first-floor watch")
standAt(50.5, 50.5, 1.4); pulse()
check(upstairs == 1 and anyFloor == 1, "climbing to the first floor enters it")
one.places.unwatch(floorOne)
one.places.unwatch(allFloors)

-- Already inside when set: fires only after leaving and entering again.
standAt(60.5, 60.5)
local setInside = 0
local inside = one.places.watch({ x = 60, y = 60, radius = 2 }, function() setInside = setInside + 1 end)
pulse(); pulse()
check(setInside == 0, "a watch set while the player is inside waits for the next entry")
standAt(70.5, 70.5); pulse()
standAt(60.5, 60.5); pulse()
check(setInside == 1, "then it fires on entry")

-- No player, or a dead one: nothing fires and nothing fails.
standAt(70.5, 70.5); pulse()
playerGone = true
standAt(60.5, 60.5)
check(Places.pulse(clock) == true and setInside == 1, "no player, no entry")
playerGone = false
player.dead = true
pulse()
check(setInside == 1, "a dead player enters nothing")
player.dead = nil
pulse()
check(setInside == 2, "the entry counts once the player is back")
one.places.unwatch(inside)

-- unwatch refusals.
local mine = one.places.watch({ x = 80, y = 80, radius = 2 })
check(select(2, two.places.unwatch(mine)) == "watch_not_found" and Places.watchCount() == 1,
    "an add-on cannot unwatch another's watch")
check(one.places.unwatch(mine) == true and select(2, one.places.unwatch(mine)) == "watch_not_found"
    and select(2, one.places.unwatch(7)) == "watch_not_found"
    and select(2, one.places.unwatch("lf-place:0:0")) == "watch_not_found", "an unknown handle is not found")

-- 64 watches per add-on.
local many = {}
for index = 1, 64 do many[index] = one.places.watch({ x = 100 + index, y = 100, radius = 1 }) end
check(many[64] ~= nil and select(2, one.places.watch({ x = 99, y = 99, radius = 1 })) == "watch_limit_reached",
    "the 65th watch is refused")
local theirs = two.places.watch({ x = 99, y = 99, radius = 1 })
check(theirs ~= nil, "another add-on has its own 64")
one.places.unwatch(many[1])
local again = one.places.watch({ x = 99, y = 99, radius = 1 })
check(again ~= nil, "unwatching frees a place")
one.places.unwatch(again)
for index = 2, 64 do one.places.unwatch(many[index]) end
two.places.unwatch(theirs)
check(Places.watchCount() == 0, "every watch is gone")

-- Callbacks run after every check: one that unwatches another stops it, one
-- that watches the same spot does not fire for the entry under way.
standAt(0.5, 0.5); pulse()
local order, late, later = {}, nil, nil
local first = one.places.watch({ x = 90, y = 90, radius = 2 }, function()
    order[#order + 1] = "first"
    one.places.unwatch(later)
    late = one.places.watch({ x = 90, y = 90, radius = 2 }, function() order[#order + 1] = "late" end)
end)
later = one.places.watch({ x = 90, y = 90, radius = 2 }, function() order[#order + 1] = "later" end)
standAt(90.5, 90.5); pulse()
check(#order == 1 and order[1] == "first", "a watch removed by an earlier callback does not fire")
pulse()
check(#order == 1, "a watch added inside the spot waits for the next entry")
one.places.unwatch(first)
one.places.unwatch(late)

-- A callback runs without a listener; errors count, and five disable places.
standAt(0.5, 0.5); pulse()
local quiet = 0
local silent = three.places.watch({ x = 5, y = 5, radius = 1 }, function() quiet = quiet + 1 end)
standAt(5.5, 5.5); pulse()
check(quiet == 1, "a callback runs without a place.entered listener")
three.places.unwatch(silent)
local recordTwo = recordOf("pl.two")
local failing = two.places.watch({ x = 7, y = 7, radius = 1 }, function() error("fixture place failure") end)
two.places.watch({ x = 200, y = 200, radius = 1 })
for _ = 1, 5 do
    standAt(0.5, 0.5); pulse()
    standAt(7.5, 7.5); pulse()
end
check(recordTwo.errors.places == 5 and Host.disabledReason(recordTwo, "places") == "callback_errors",
    "five callback errors disable the add-on's places")
check(Places.watchCount() == 0 and select(2, two.places.unwatch(failing)) == "api_unavailable"
    and select(2, two.places.watch({ x = 1, y = 1, radius = 1 })) == "api_unavailable"
    and select(2, two.places.describe({ x = 1, y = 1 })) == "api_unavailable",
    "a disabled add-on's watches end and its calls are refused")
do
    local point = { x = 7, y = 7, z = 0 }
    local prior = getCell
    getCell = function() return { getGridSquare = function() return nil end } end
    check(one.places.inspect(point).loaded == false
        and field({ two.places.inspect(point) }, "api_unavailable"),
        "only a places-enabled owner may inspect a tile after game.ready")
    getCell = prior
end

-- Watches are never saved, and teardown forgets every handle.
local saved = false
for _, row in ipairs(SC.SaveSections.definitions()) do
    saved = saved or row.ownerKey == "Places"
end
check(not saved and Places.export == nil and Places.restore == nil, "watches have no save section")
local before = one.places.watch({ x = 3, y = 3, radius = 1 })
Places.reset()
clock = clock + 5000
check(Places.watchCount() == 0 and select(2, one.places.unwatch(before)) == "watch_not_found",
    "teardown forgets every watch")
local after = one.places.watch({ x = 3, y = 3, radius = 1 })
local function prefixOf(value) return string.match(value, "^(lf%-place:%d+:)") end
check(prefixOf(after) ~= prefixOf(before), "a new session's handles cannot match an old session's")
one.places.unwatch(after)

-- describe ---------------------------------------------------------------
local pointCases = {
    { 5, "point" }, { { x = 1 }, "point.y" }, { { x = 1.5, y = 1 }, "point.x" },
    { { x = 1, y = 1, z = 40 }, "point.z" }, { { x = 1, y = 1, w = 1 }, "point" },
    { setmetatable({ x = 1, y = 1 }, {}), "point" },
}
for _, case in ipairs(pointCases) do
    check(field({ one.places.describe(case[1]) }, "place_invalid", case[2]), "a bad point names " .. case[2])
end

local function building(x, y, kind, ax, ay)
    buildings[x .. ":" .. y .. ":0"] = { kind = kind, anchor = { x = ax, y = ay, z = 0 } }
end
local function street(x, y, name, distance, direction)
    streets[x .. ":" .. y] = { name = name, distance = distance, direction = direction }
end
building(400, 400, "residence", 405, 406)
street(405, 406, "Ash Street", 8, "N")
located = {}
local described = one.places.describe({ x = 400, y = 400, z = 0 })
check(described.kind == "house" and described.street == "Ash Street" and described.meters == 8
    and described.direction == "north" and described.text == "the house on Ash Street",
    "a house near its street is the house on that street")
check(#located == 1 and located[1].x == 405 and located[1].y == 406, "the street is measured from the building's middle")
keys = 0
for _ in pairs(described) do keys = keys + 1 end
check(keys == 5, "describe returns kind, street, meters, direction and text")

local words = {
    { "store", "store", "the store" }, { "gas_station", "gas_station", "the gas station" },
    { "police", "police", "the police station" }, { "fire", "fire_station", "the fire station" },
    { "unclassified", "building", "the building" },
}
for index, case in ipairs(words) do
    local x = 500 + index * 10
    building(x, 500, case[1], x + 1, 501)
    street(x + 1, 501, "Main Street", 60, "N")
    local result = one.places.describe({ x = x, y = 500 })
    check(result.kind == case[2] and result.text == case[3] .. " 60 meters north of Main Street",
        case[2] .. " far from the street reads " .. case[3] .. " 60 meters north of Main Street")
end

street(600, 600, "Main Street", 60, "NE")
local outdoors = one.places.describe({ x = 600, y = 600 })
check(outdoors.kind == "outdoors" and outdoors.direction == "northeast"
    and outdoors.text == "60 meters northeast of Main Street", "outdoors reads meters, direction and street")
street(601, 600, "Main Street", 20, "SE")
check(one.places.describe({ x = 601, y = 600 }).text == "on Main Street", "outdoors within 20 m is on the street")
street(602, 600, "Main Street", 21, "SW")
check(one.places.describe({ x = 602, y = 600 }).text == "21 meters southwest of Main Street",
    "21 m is off the street")
building(610, 600, "residence", 611, 600)
street(611, 600, "Elm Road", 20, "W")
check(one.places.describe({ x = 610, y = 600 }).text == "the house on Elm Road", "a house at 20 m is on the street")

building(700, 700, "residence", 701, 701)
local lonely = one.places.describe({ x = 700, y = 700 })
check(lonely.kind == "house" and lonely.street == nil and lonely.meters == nil and lonely.direction == nil
    and lonely.text == "the house", "with no street data the house is just the house")
local nowhere = one.places.describe({ x = 710, y = 700 })
check(nowhere.kind == "outdoors" and nowhere.street == nil and nowhere.text == nil, "outdoors with no street has no text")
street(720, 700, "Odd Lane", 40, "X")
check(one.places.describe({ x = 720, y = 700 }).street == nil, "a street with an unknown direction is left out")

-- Repeated words come from the session's cache, as copies.
located = {}
local cached = one.places.describe({ x = 400, y = 400 })
cached.text = "changed"
local upstairsWords = one.places.describe({ x = 400, y = 400, z = 2 })
check(#located == 0 and upstairsWords.text == "the house on Ash Street", "a described square is kept, as a copy, for every floor")
Places.reset()
one.places.describe({ x = 400, y = 400 })
for index = 1, 127 do one.places.describe({ x = 2000 + index, y = 2000 }) end
located = {}
one.places.describe({ x = 400, y = 400 })
check(#located == 0, "128 described squares are all kept")
one.places.describe({ x = 3000, y = 2000 })
located = {}
one.places.describe({ x = 400, y = 400 })
check(#located == 1, "the 129th pushes out the oldest")

SC_TEST_REPORT = "API_PLACES_PASS checks=" .. tostring(checks)
