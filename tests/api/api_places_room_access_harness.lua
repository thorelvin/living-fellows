-- SPDX-License-Identifier: MIT
local W, SC = LFPlaceTest, LivingFellows
local addon = W.addon("places.access")
local identity = { forename = "Jo", surname = "Price", gender = "female" }
assert(addon.groups.define { name = "family", kind = "household", spawn = "manual",
    members = { { identity = identity }, { identity = { gender = "male" } } } })
assert(addon.groups.define { name = "hall_family", kind = "household", spawn = "manual",
    members = { { identity = identity }, { identity = { gender = "male" } } } })
for _, name in ipairs({ "visible_family", "retry_family" }) do
    assert(addon.groups.define { name = name, kind = "household", spawn = "manual",
        members = { { identity = identity }, { identity = { gender = "male" } } } })
end
assert(addon.notes.define { name = "letter", title = "A letter", text = "Under the stairs." })
W.start()

local function between(a, b, barrier)
    a.edges[b], b.edges[a] = barrier, barrier
end

local function enclose(x, y, z, length)
    local first = W.square(x, y, z)
    between(first, W.square(x, y - 1, z), "wall")
    for offset = 0, length - 1 do
        local tile = W.square(x, y + offset, z)
        between(tile, W.square(x - 1, y + offset, z), "wall")
        between(tile, W.square(x + 1, y + offset, z), "wall")
    end
    local last = W.square(x, y + length - 1, z)
    between(last, W.square(x, y + length, z), "wall")
    return first, last
end

local function house(x, rooms, height)
    W.player.x, W.player.y = x - 8, 100
    return W.house(x, 100, rooms, { height = height or 2 })
end

local function prepare(name, home, thing)
    local count = #W.things
    assert(addon.places.prepare { name = name, place = home.id, things = { thing } })
    for _ = 1, 12 do
        if addon.places.prepareStatus(name) ~= "pending" then break end
        W.pulse()
    end
    local status, reason = addon.places.prepareStatus(name)
    return W.things[count + 1], status, reason
end

local function sealed()
    local home = house(80, { "closet", "pantry", "hall", "kitchen" })
    enclose(80, 100, 0, 2)
    enclose(81, 100, 0, 2)
    local thing = prepare("sealed", home, { body = { gender = "male" }, room = "closet" })
    assert(thing and thing.square.x == 82, "sealed closet must fall back to the nearest usable room")
end

local function no_exit()
    local only = house(90, { "closet" })
    local first = enclose(90, 100, 0, 2)
    local count = #W.things
    local _, status, reason = prepare("only", only, { blood = 1, room = "closet" })
    assert(status == "failed" and reason == "home_no_clear_square" and #W.things == count,
        "a building with no way out must fail with home_no_clear_square")
    local thing = prepare("exact", only, { blood = 1, at = { x = 90, y = 100, z = 0 } })
    assert(thing and thing.square == first, "exact prepared coordinates should bypass room access")
end

local function same_name()
    local home = house(100, { "closet", "closet", "hall" })
    local first = enclose(100, 100, 0, 2)
    local sealedCupboard = W.cupboard(first)
    local openCupboard = W.cupboard(W.square(101, 100, 0))
    local thing = prepare("cupboard", home, { note = "letter", room = "closet", inside = true })
    assert(thing and thing.inside and #sealedCupboard.items == 0 and openCupboard.items[1] == thing.item,
        "a sealed cupboard must yield to an accessible cupboard of the same room name")
end

local function door()
    local home = house(110, { "closet", "closet", "hall" })
    enclose(110, 100, 0, 2)
    local first, far = enclose(111, 100, 0, 2)
    between(far, W.square(112, 101, 0), { kind = "door", locked = true })
    local thing = prepare("door", home, { item = "Base.Pen", room = "closet" })
    assert(thing and thing.square == first, "a closed locked door must give the other closet access")
end

local function window()
    local home = house(120, { "closet", "hall" })
    local _, far = enclose(120, 100, 0, 2)
    between(far, W.square(121, 101, 0), "window")
    local thing = prepare("window", home, { item = "Base.Pen", room = "closet" })
    assert(thing and thing.square.x == 121, "a window alone must not make a closet accessible")
end

local function arrival()
    local home = house(130, { "closet" })
    local first = enclose(130, 100, 0, 2)
    local spawned
    SC.Actor = { checkBridge = function() return true end,
        beginSpawn = function(square) spawned = square return "ticket" end }
    SC.SpawnSafety.checkArrival = function() return true end
    SC.Persistence = { stagePeopleJournal = function() return true end }
    SC.PeopleSetup.profile = function() return {} end
    local request = { how = "appear", recruited = true, identity = identity,
        at = { place = home.id, room = "closet" } }
    local handle, reason, field = addon.people.spawn(request)
    assert(not handle and reason == "square_unsafe" and field == "at" and not spawned,
        "a room arrival must refuse a wholly sealed home")
    home = house(140, { "closet", "hall", "kitchen" })
    enclose(140, 100, 0, 2)
    request.at = { place = home.id, room = "closet" }
    assert(addon.people.spawn(request) and spawned and spawned.x == 141,
        "a room arrival must try the nearest usable room")
    request.at = { x = first.x, y = first.y, z = first.z }
    assert(addon.people.spawn(request) and spawned == first, "exact arrival coordinates should bypass room access")
end

local function manual()
    local home = house(150, { "closet", "hall" })
    local first, far = enclose(150, 100, 0, 2)
    assert(addon.groups.place("family", home.id))
    SC.Actor = { checkBridge = function() return true end }
    SC.Factions.placedHouseholdAt = function()
        return { id = home.id, interior = { first, far, W.square(151, 100, 0), W.square(151, 101, 0) } }
    end
    local spawns
    SC.Factions.createAddonGroup = function(_, _, points)
        spawns = points
        return { id = "manual_access_test" }
    end
    SC.PlacedSites.pulse(W.player, W.time)
    assert(spawns and #spawns == 2 and spawns[1].x == 151 and spawns[2].x == 151,
        "manual group members must skip sealed squares")
end

local function stairs()
    local home = house(160, { "closet", "closet", "hall" })
    enclose(160, 100, 0, 2)
    local first, far = enclose(161, 100, 0, 2)
    far.stairs = true
    local thing = prepare("stairs", home, { item = "Base.Pen", room = "closet" })
    assert(thing and thing.square == first, "a reachable stair tread must count as a way out")
end

local function stairs_down()
    W.player.x, W.player.y = 192, 100
    local home = W.house(200, 100, { "closet", "closet" }, { height = 2, z = 1, min = 0 })
    enclose(200, 100, 1, 2)
    local first, far = enclose(201, 100, 1, 2)
    local opening = W.square(202, 101, 1)
    between(far, opening)
    opening.unloaded = true
    W.square(202, 101, 0).stairTopWest = true
    local thing = prepare("stairs_down", home, { item = "Base.Pen", room = "closet" })
    assert(thing and thing.square == first, "an upper landing with a descending stair must count as a way out")
end

local function budget()
    local home = house(170, { "closet", "hall" }, 22)
    local _, far = enclose(170, 100, 0, 22)
    local thing = prepare("long_sealed", home, { item = "Base.Pen", room = "closet" })
    local edges = 0
    for y = 100, 121 do edges = edges + (W.square(170, y, 0).edgeChecks or 0) end
    assert(thing and thing.square.x == 171 and edges > 0 and edges <= 67,
        "a yielding search must reuse the result throughout the sealed component")
    between(far, W.square(171, 121, 0), { kind = "door", locked = true })
    thing = prepare("long_open", home, { item = "Base.Pen", room = "closet" })
    assert(thing and thing.square.x == 170, "a later order must see a new exit")
end

local function largeHall(x)
    local y, width, height = 100, 20, 15
    W.player.x, W.player.y = x - 8, y
    local home = W.house(x, y, { "hall" },
        { width = width, height = height, roomWidth = width })
    -- Put a separately mapped, sealed two-square closet alongside the hall.
    local rect = { getX = function() return x + width end, getY = function() return y end,
        getW = function() return 1 end, getH = function() return 2 end }
    local closet = { getName = function() return "closet" end, getZ = function() return 0 end,
        getRects = function() return { size = function() return 1 end, get = function() return rect end } end }
    home:getRooms():add(closet)
    for dy = 0, height - 1 do
        between(W.square(x, y + dy, 0), W.square(x - 1, y + dy, 0), "wall")
        between(W.square(x + width - 1, y + dy, 0), W.square(x + width, y + dy, 0), "wall")
    end
    for dx = 0, width - 1 do
        between(W.square(x + dx, y, 0), W.square(x + dx, y - 1, 0), "wall")
        between(W.square(x + dx, y + height - 1, 0), W.square(x + dx, y + height, 0), "wall")
    end
    local first, second = enclose(x + width, y, 0, 2)
    first.room, first.roomObject = "closet", closet
    second.room, second.roomObject = "closet", closet
    between(W.square(x + width - 1, y + height - 1, 0), W.square(x + width, y + height - 1, 0),
        { kind = "door", locked = true })
    return home, W.square(x, y, 0), W.square(x + 1, y, 0), first, second
end

local function inHall(point)
    return point and W.square(point.x, point.y, point.z).room == "hall"
end

local function spawnInHall(home)
    SC.People.reset()
    local spawned
    SC.Actor = { checkBridge = function() return true end,
        beginSpawn = function(square) spawned = square return "ticket" end }
    SC.SpawnSafety.checkArrival = function() return true end
    SC.Persistence = { stagePeopleJournal = function() return true end }
    SC.PeopleSetup.profile = function() return {} end
    local request = { how = "appear", recruited = true, identity = identity,
        at = { place = home.id, room = "hall" } }
    local handle, reason = addon.people.spawn(request)
    return handle, spawned, reason
end

local function hall_arrival()
    local home, first = largeHall(230)
    local handle, spawned, reason = spawnInHall(home)
    assert(handle and spawned == first, "a room arrival must choose the hall: " .. tostring(reason))
end

local function hall_late_arrival()
    local home, first = largeHall(380)
    -- The first clear, hidden candidate uses the last read of the arrival scan.
    for offset = 0, 122 do
        W.square(first.x + offset % 20, first.y + math.floor(offset / 20), 0).visible = true
    end
    local candidate = W.square(first.x + 3, first.y + 6, 0)
    local handle, spawned = spawnInHall(home)
    assert(handle and spawned == candidate, "a late hall candidate must get a full look")
end

local function hall_prepare()
    local home = largeHall(430)
    local count = #W.things
    assert(addon.places.prepare { name = "hall_floor", place = home.id,
        things = { { item = "Base.Pen", room = "hall" } } })
    -- Allow for the whole floor survey plus the bounded room look.
    for _ = 1, 7 do W.pulse() end
    local thing, status = W.things[count + 1], addon.places.prepareStatus("hall_floor")
    assert(status == "placed" and thing and inHall(thing.square),
        "a prepared floor must choose the hall within seven updates: " .. tostring(status))
end

local function hall_manual()
    local home, first, second, closetFirst, closetSecond = largeHall(480)
    assert(addon.groups.place("hall_family", home.id))
    SC.Actor = { checkBridge = function() return true end }
    SC.Factions.placedHouseholdAt = function()
        return { id = home.id, interior = { closetFirst, closetSecond, first, second } }
    end
    local spawns
    SC.Factions.createAddonGroup = function(_, _, points)
        spawns = points
        return { id = "manual_hall_test" }
    end
    local _, reason = SC.PlacedSites.pulse(W.player, W.time)
    assert(spawns and #spawns == 2 and inHall(spawns[1]) and inHall(spawns[2]),
        "manual group members must choose the hall and skip the sealed closet on the first update: " .. tostring(reason))
end

local function manual_visible()
    local home = house(620, { "hall" }, 3)
    assert(addon.groups.place("visible_family", home.id))
    SC.Actor = { checkBridge = function() return true end }
    local first = W.square(620, 100, 0)
    -- The player's visibility map can see the first square despite blocked LOS.
    local prior = W.player.getPlayerNum
    W.player.getPlayerNum = function() return 0 end
    first.isCanSee = function(_, index) return index == 0 end
    assert(not SC.GameplayUtil.canSee(W.player, first) and not SC.PlaceBuildings.hidden(W.player, first))
    SC.Factions.placedHouseholdAt = function()
        return { id = home.id, interior = { first, W.square(620, 101, 0), W.square(620, 102, 0) } }
    end
    local spawns
    SC.Factions.createAddonGroup = function(_, _, points)
        spawns = points
        return { id = "manual_visible_test" }
    end
    SC.PlacedSites.pulse(W.player, W.time)
    W.player.getPlayerNum = prior
    assert(spawns and #spawns == 2 and spawns[1].y == 101 and spawns[2].y == 102,
        "manual groups must skip a visible first square when two hidden squares remain")
end

local function manual_retry()
    local home = house(760, { "hall" })
    assert(addon.groups.place("retry_family", home.id))
    SC.Actor = { checkBridge = function() return true end }
    local first, second = W.square(760, 100, 0), W.square(760, 101, 0)
    second.occupied = true
    -- Like SCFactions.descriptorFor, list only safe ground-floor squares at survey time.
    SC.Factions.placedHouseholdAt = function()
        local interior = { first }
        if SC.GameplayUtil.isSafeSpawnSquare(second) then interior[2] = second end
        return { id = home.id, interior = interior }
    end
    SC.Factions.placedHouseReady = function() end
    local spawns
    SC.Factions.createAddonGroup = function(_, _, points)
        spawns = points
        return { id = "manual_retry_test" }
    end
    local _, reason = SC.PlacedSites.pulse(W.player, W.time)
    assert(not spawns and reason == "home_no_clear_square", "a manual household needs space for both members")
    second.occupied = false
    SC.PlacedSites.pulse(W.player, W.time + 31000)
    assert(spawns and #spawns == 2 and spawns[1].y == 100 and spawns[2].y == 101,
        "manual groups must retry a previously occupied square without reloading the world")
end

local function component_limit()
    local buildings = SC.PlaceBuildings
    for length = 24, 25 do
        local x = 270 + (length - 24) * 10
        house(x, { "hall" }, length)
        local first = enclose(x, 100, 0, length)
        local air = W.square(x + 1, 100, 0)
        between(first, air)
        air.noFloor = true
        local full = { remaining = 124, access = {} }
        local reachable = length > 24
        assert(buildings.roomAccess(full, first, first) == reachable,
            "only a component larger than 24 connected squares qualifies without an exit")
        local split, answer = { access = {} }
        local reads = W.squareChecks
        for _ = 1, 124 do
            split.remaining = 1
            answer = buildings.roomAccess(split, first, first)
            if answer ~= nil then break end
        end
        assert(answer == reachable and W.squareChecks - reads == 124 - full.remaining,
            "yielding even between a landing and stair read must give the same answer and read count")
        local visited = W.square(x, 101, 0)
        full.remaining = 0
        assert(buildings.roomAccess(full, visited, visited) == reachable,
            "the room look must remember the answer for other visited squares")
    end
end

local function cupboard_components()
    for _, length in ipairs({ 27, 39 }) do
        local x = 300 + length
        house(x, { "hall" }, length)
        enclose(x, 100, 0, length)
        local cupboard = W.square(x, 112, 0)
        W.cupboard(cupboard)
        local search = { remaining = 248, access = {} }
        assert(SC.PlaceBuildings.roomAccess(search, cupboard, cupboard) == (length == 39),
            "a cupboard must reach one large component without joining floors on its opposite sides")
        local sealed = W.square(x, 111, 0)
        assert(SC.PlaceBuildings.roomAccess(search, sealed, sealed) == false,
            "the cupboard must leave the other component sealed")
    end
end

local cases = { sealed = sealed, no_exit = no_exit, same_name = same_name, door = door, window = window, arrival = arrival,
    manual = manual, stairs = stairs, stairs_down = stairs_down, budget = budget,
    hall_arrival = hall_arrival, hall_prepare = hall_prepare, hall_manual = hall_manual,
    manual_visible = manual_visible, manual_retry = manual_retry,
    hall_late_arrival = hall_late_arrival, component_limit = component_limit, cupboard_components = cupboard_components }
if LFRoomAccessCase then
    assert(cases[LFRoomAccessCase])()
else
    for _, name in ipairs({ "sealed", "no_exit", "same_name", "door", "window", "arrival", "manual", "stairs",
        "stairs_down", "budget", "hall_arrival", "hall_prepare", "hall_manual", "hall_late_arrival",
        "manual_visible", "manual_retry", "component_limit", "cupboard_components" }) do
        cases[name]()
    end
end
SC_TEST_REPORT = "API_PLACES_ROOM_ACCESS_PASS"
