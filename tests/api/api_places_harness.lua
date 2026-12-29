-- SPDX-License-Identifier: MIT
-- API 1.0 step Q4c through the public facade, with all calls available:
-- lf.places.watch / unwatch with the owner-only place.entered and place.left events, and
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
local leftOne, leftTwo = {}, {}
check(one.events.on("place.entered", function(data) heardOne[#heardOne + 1] = data end)
    and two.events.on("place.entered", function(data) heardTwo[#heardTwo + 1] = data end),
    "a 1.0 add-on can listen to place.entered")
check(one.events.on("place.left", function(data) leftOne[#leftOne + 1] = data end)
    and two.events.on("place.left", function(data) leftTwo[#leftTwo + 1] = data end),
    "an add-on can listen to place.left")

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
local function pulse()
    for _ = 1, 100 do
        local ok, _, more = Places.pulse(clock)
        assert(ok)
        if not more then return end
        drain()
    end
    error("watch did not finish its sample")
end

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
    { { x = 1, y = 1, radius = 3, who = "person" }, "area.who" },
    { { x1 = 1, y1 = 1, x2 = 2, y2 = 2, who = false }, "area.who" },
}
for _, case in ipairs(areaCases) do
    check(field({ one.places.watch(case[1]) }, "place_invalid", case[2]), "a bad area names " .. case[2])
end
check(field({ one.places.watch({ x = 1, y = 1, radius = 3 }, 7) }, "place_invalid", "onEnter"),
    "a callback that is not a function is refused")
check(field({ one.places.watch({ x = 1, y = 1, radius = 3 }, nil, false) }, "place_invalid", "onLeave"),
    "an invalid leave callback is refused")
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
check(keys == 5 and heardOne[1].who == "player" and entries[1].who == "player" and not entries[1].id,
    "the default crossing reports the player without a person ID")
check(#heardTwo == 0, "another add-on never hears it")
pulse(); pulse()
check(#entries == 1, "staying inside does not fire again")
standAt(20.5, 20.5)
pulse()
drain()
check(#leftOne == 1 and #leftTwo == 0 and leftOne[1].handle == house and leftOne[1].who == "player"
    and not leftOne[1].id and leftOne[1].x == 20 and leftOne[1].y == 20 and #entries == 1,
    "the exit event reports the first outside square only to its owner")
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
check(setInside == 1, "first sight after death is silent")
standAt(70.5, 70.5); pulse()
standAt(60.5, 60.5); pulse()
check(setInside == 2, "a new crossing after the gap counts")
one.places.unwatch(inside)

do
    local left, snapshots = 0, 0
    local original = SC.Registry.snapshot
    SC.Registry.snapshot = function() snapshots = snapshots + 1; return original() end
    local handle = one.places.watch({ x = 60, y = 60, radius = 2, who = "player" }, nil, function(event)
        if event.x == 72 and event.who == "player" and not event.id then left = left + 1 end
    end)
    playerGone = true; pulse()
    playerGone = false; standAt(72.5, 60.5); pulse()
    check(left == 0, "disappearance and first sight outside are silent")
    standAt(60.5, 60.5); pulse()
    player.dead = true; standAt(72.5, 60.5); pulse()
    player.dead = nil; pulse()
    check(left == 0, "death cannot produce an exit on the next observation")
    standAt(60.5, 60.5); pulse()
    player = { x = 72.5, y = 60.5, z = 0 }; pulse()
    check(left == 0, "another player body cannot inherit a crossing")
    standAt(60.5, 60.5); pulse()
    standAt(72.5, 60.5); pulse(); pulse()
    check(left == 1 and snapshots == 0, "a leave-only player watch avoids all roster reads")
    local prior = player
    player = { px = 60.5, level = 0, floor = {},
        getSquare = function(self) return self.floor end,
        getX = function(self) return self.px end, getY = function() return 60.5 end,
        getZ = function(self) return self.level end }
    pulse()
    player.floor = nil; player.px = 72.5; pulse()
    player.floor = {}; pulse()
    player.px = 60.5; pulse()
    player.level = nil; player.px = 72.5; pulse()
    player.level = 0; pulse()
    check(left == 1, "a player without a square or readable level cannot leave")
    player.px = 60.5; pulse()
    player.px = 72.5; pulse()
    check(left == 2, "an observed player exit still counts after a missing square")
    player = prior
    one.places.unwatch(handle)
    SC.Registry.snapshot = original
end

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

-- The real registry, stranger classification and restored escort binding
-- run against test bodies and a small affiliation directory.
local function register(id, recruited, source, group)
    local actor = { __class = "IsoSurvivor", data = {}, x = 110, y = 100, z = 0, square = {} }
    function actor:getModData() return self.data end
    return assert(SC.Registry.register(actor, { id = id, recruited = recruited, source = source,
        key = source and "visitor", factionId = group and "faction-" .. id,
        personStayUntil = source and not group and not recruited and 50 or nil }))
end

local function forgetEvents()
    drain()
    heardOne, heardTwo, leftOne, leftTwo = {}, {}, {}, {}
end

local function crossings()
    forgetEvents()
    local registry, escort, strangers = SC.Registry, SC.PeopleEscort, SC.PeopleStrangers
    local directory = {}
    SC.Factions.affiliation = function(record) return directory[record.id] end
    local function group(id, definition, source)
        local record = register(id, false, source, true)
        directory[id] = { group = definition, member = { actorId = id, alive = true } }
        return record
    end
    local visitor = register("sc-visitor", false, "pl.one")
    local other = register("sc-other", false, "pl.two")
    local mate = register("sc-mate", true, "pl.one")
    local folk = group("sc-folk", { oddball = { id = "pl.one:walker" } })
    local foreign = group("sc-foreign", { oddball = { id = "pl.two:vendor" } })
    local home = group("sc-home", { addon = { id = "pl.one:house" } })
    local bandit = group("sc-bandit", { addon = { id = "pl.one:bandits" } })
    group("sc-mismatch", { oddball = { id = "pl.two:another" } }, "pl.one")
    group("sc-builtin", { oddball = { id = "builtin" } })
    group("sc-sleeping", { oddball = { id = "pl.one:asleep" } })
    directory["sc-sleeping"].member.hibernated = true
    check(strangers.isFolk(home) and strangers.isFolk(bandit) and not select(2, strangers.source(home))
        and select(2, strangers.source(folk)) == "pl.one:walker", "a source alone does not prove Folk identity")
    local entered, left = {}, {}
    local area = { x1 = 100, y1 = 100, x2 = 101, y2 = 101, z = 0, who = "people" }
    local watch = assert(one.places.watch(area, function(event)
        entered[#entered + 1] = event.id
        event.id, event.who, event.x = "sc-mutated", "player", -1
    end, function(event) left[#left + 1] = event end))
    local theirs = assert(two.places.watch(area))
    area.who, area.x1 = "companions", 500
    local team = assert(one.places.watch({ x = 100, y = 100, radius = 2, who = "companions" }))
    playerGone = true
    pulse()
    local priorEndings = SC.AddonEndings
    SC.AddonEndings = { get = function() return nil end }
    visitor.recruited, visitor.personStayUntil = true, nil
    assert(escort.bindRestored(visitor, { handle = "esc", key = visitor.key, source = "pl.one", phase = "escort" }))
    check(escort.isEscorted(visitor), "the visitor has an active escort")
    for _, record in ipairs(registry.snapshot()) do record.actor.x = 100.7 end
    pulse(); pulse()
    check(#entered == 2 and entered[1] == folk.id and entered[2] == visitor.id and #heardOne == 0,
        "only genuine Folk and the author's escorted stranger call back before event delivery")
    drain()
    local keys = 0
    for _ in pairs(heardOne[1] or {}) do keys = keys + 1 end
    check(#heardOne == 3 and keys == 6 and heardOne[1].id == folk.id and heardOne[1].x == 100
        and heardOne[1].who == "person" and heardOne[1].handle == watch and heardOne[2].id == visitor.id
        and heardOne[2].who == "person" and heardOne[3].handle == team and heardOne[3].id == mate.id
        and heardOne[3].who == "companion", "payload copies identify each person and exclude escorts from companions")
    check(#heardTwo == 2 and heardTwo[1].handle == theirs and heardTwo[1].id == foreign.id
        and heardTwo[2].id == other.id, "a second author hears only their own people")
    escort.reset()
    visitor.recruited, visitor.personStayUntil = false, 80
    visitor.actor.x, folk.actor.z, other.actor.x, mate.actor.x = 105.6, 1.1, 108.4, 110.1
    pulse(); drain()
    check(#left == 2 and left[1].id == folk.id and left[1].z == 1 and left[2].id == visitor.id
        and left[2].x == 105 and left[2].who == "person", "a floor exit and escort release preserve real crossings")
    check(#leftOne == 3 and leftOne[3].who == "companion" and leftOne[3].id == mate.id
        and #leftTwo == 1 and leftTwo[1].id == other.id, "exit reports keep owner and category")
    forgetEvents()

    local newcomer = register("sc-arriving", false, "pl.one")
    newcomer.actor.x = 100.3
    pulse()
    visitor.recruited, visitor.actor.x = true, 100.5
    mate.actor.dead, mate.actor.x = true, 100.5
    newcomer.actor.square, newcomer.actor.x = nil, 110
    folk.runtime.inactive, folk.actor.z = true, 0
    other.runtime.removalPending, other.actor.x = true, 100.5
    pulse()
    visitor.recruited, visitor.actor.x = false, 110
    mate.actor.dead, newcomer.actor.square = nil, {}
    folk.runtime.inactive, other.runtime.removalPending = nil, nil
    pulse()
    local id = newcomer.id
    assert(registry.unregister(newcomer.actor))
    newcomer = register(id, false, "pl.one")
    newcomer.actor.x = 100.3
    pulse()
    newcomer.actor.z = 0 / 0; pulse()
    newcomer.actor.z, newcomer.actor.x = 0, 110; pulse()
    drain()
    check(#heardOne + #heardTwo + #leftOne + #leftTwo == 0 and #entered == 2 and #left == 2,
        "first sight, replacement, changed role, inactive, removal, death and unreadable samples all reseed silently")
    newcomer.actor.x = 100.4
    pulse(); drain()
    check(#heardOne == 1 and heardOne[1].id == id, "a replacement can cross after its own baseline")
    Places.reset()
    forgetEvents()
    local renewed = assert(one.places.watch({ x = 100, y = 100, radius = 2, who = "people" }))
    pulse(); drain()
    check(renewed ~= watch and select(2, one.places.unwatch(watch)) == "watch_not_found"
        and #heardOne + #leftOne == 0, "recreating watches after reload cannot invent an arrival")
    one.places.unwatch(renewed)
    for _, record in ipairs(registry.snapshot()) do assert(registry.unregister(record.actor)) end
    playerGone, SC.AddonEndings, SC.Factions.affiliation = false, priorEndings, nil
end
crossings()

-- Overlapping watches can produce more crossings than the 256-event
-- shared queue holds. Pause delivery, then let it catch up one slice at
-- a time. The actors move back out before the first batch has drained.
local function burst()
    forgetEvents()
    local oldScheduler, enabled, wakes = SC.Scheduler, false, 0
    SC.Scheduler = { setEnabled = function(task, on)
        assert(task == "place-watches")
        enabled, wakes = on, wakes + 1
    end }
    local actors, watches, visits = {}, {}, {}
    for i = 1, 5 do actors[i] = register("sc-burst-" .. i, true).actor end
    local zone = { x = 100, y = 100, radius = 1, who = "companions" }
    local function note(data) visits[#visits + 1] = data end
    for i = 1, 64 do watches[i] = assert(one.places.watch(zone, note, note)) end
    check(enabled and wakes == 1, "only the first watch wakes the task")
    local dropped = Host.events.dropped()
    pulse()
    check(#visits == 0, "the shared initial observation is silent")
    for _, actor in ipairs(actors) do actor.x = 100.5 end
    local remaining = 3
    local ok, _, more = Places.pulse(clock, function() remaining = remaining - 1; return remaining end)
    check(ok and more and #visits == 0, "continued sampling respects a spent frame budget")
    for i = 1, 15 do
        ok, _, more = Places.pulse(clock)
        assert(ok and more and #visits == i * 16, "at most 16 direct callbacks per slice")
    end
    for _, actor in ipairs(actors) do actor.x = 110 end
    ok, _, more = Places.pulse(clock)
    check(ok and more and #visits == 240 and #heardOne == 0,
        "a full delivery backlog pauses new reports without evicting earlier events")
    for _ = 1, 40 do
        delivered(nil, 100)
        if more then ok, _, more = Places.pulse(clock) end
        if not more then break end
    end
    drain()
    check(not more and #visits == 320 and #heardOne == 320 and #heardTwo == 0
        and Host.events.dropped() == dropped, "all 320 original entries reach only their owner without overflow")
    local function complete(events, offset, x)
        for i = 1, 320 do
            local handle = watches[math.floor((i - 1) / 5) + 1]
            local id = "sc-burst-" .. tostring((i - 1) % 5 + 1)
            for _, row in ipairs({ events[i], visits[offset + i] }) do
                if row.handle ~= handle or row.id ~= id or row.x ~= x or row.y ~= 100 or row.z ~= 0
                    or row.who ~= "companion" then return false end
            end
        end
        return true
    end
    check(complete(heardOne, 0, 100), "the original crossing positions and order survive continuation")
    pulse(); drain()
    check(#visits == 640 and #leftOne == 320 and #leftTwo == 0 and complete(leftOne, 320, 110)
        and Host.events.dropped() == dropped, "the next observation delivers every exit exactly once")
    for _, actor in ipairs(actors) do actor.x = 100.5 end
    check(select(3, Places.pulse(clock)) == true and #visits == 656, "a fresh crossing can pause mid-watch")
    Places.reset()
    pulse(); drain()
    check(not enabled and wakes == 2 and #visits == 656 and #heardOne == 336,
        "reset drops the continuation, while events already sent use the ordinary queue")
    forgetEvents()
    local cancel, called = nil, 0
    cancel = assert(one.places.watch(zone, nil, function()
        called = called + 1
        one.places.unwatch(cancel)
    end))
    pulse()
    for _, actor in ipairs(actors) do actor.x = 111 end
    pulse(); drain()
    check(called == 1 and #leftOne == 1 and leftOne[1].id == "sc-burst-1" and not enabled,
        "a self-cancelled leave fires once and stops the remaining actors")
    for _, actor in ipairs(actors) do assert(SC.Registry.unregister(actor)) end
    SC.Scheduler = oldScheduler
end
burst()

-- Invalid identity combinations cannot reach a listener through the bus.
forgetEvents()
SC.Lifecycle.publishPlaceEntered("pl.one", "bad", 1, 2, 3, "player", "sc-wrong")
SC.Lifecycle.publishPlaceEntered("pl.one", "bad", 1, 2, 3, "companion")
SC.Lifecycle.publishPlaceLeft("pl.one", "bad", 1, 2, 3, "person", "unknown")
SC.Lifecycle.publishPlaceLeft("pl.one", "bad", 1, 2, 3, "people", "sc-person")
drain()
check(#heardOne + #leftOne == 0, "event validation refuses malformed person and player payloads")
do
    local count = 0
    local spot = one.places.watch({ x = 72, y = 60, radius = 1 }, nil, function() count = count + 1 end)
    standAt(80.5, 60.5); pulse()
    assert(one.events.off("place.left"))
    assert(one.events.on("place.left", function(data) leftOne[#leftOne + 1] = data end))
    drain()
    check(count == 1 and #leftOne == 0, "a queued exit cannot reach a replacement listener")
    standAt(72.5, 60.5); pulse()
    standAt(80.5, 60.5); pulse(); drain()
    check(count == 2 and #leftOne == 1, "the next exit reaches the replacement listener")
    assert(one.places.unwatch(spot))
end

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
local leaveFailure = three.places.watch({ x = 5, y = 5, radius = 1 }, nil, function()
    error("fixture leave failure")
end)
standAt(0.5, 0.5); pulse()
check(recordOf("pl.three").errors.places == 1, "leave errors count against places even without a listener")
three.places.unwatch(leaveFailure)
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
