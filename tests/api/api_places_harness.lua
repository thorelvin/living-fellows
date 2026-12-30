-- SPDX-License-Identifier: MIT
-- API 1.0 step Q4c through the public facade, with all calls available:
-- lf.places.watch / unwatch with the owner-only place.entered and place.left events, and
-- lf.places.describe, inspections and named player clocks. The street lookup and building rooms are fakes here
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
local function zonesUnavailable(api, why)
    local ok, reason = api.trackZone("home", { x = 1, y = 1, radius = 1 })
    local row, read = api.zoneStatus("home")
    local removed, stop = api.stopZone("home")
    check(ok == false and reason == "api_unavailable" and row == nil and read == reason
        and removed == false and stop == reason, why)
end
zonesUnavailable(one.places, "player zones need an active add-on")
local originalCell = getCell
getCell = function() return { getGridSquare = function() return nil end } end
check(select(2, one.places.inspect({ x = 1, y = 2, z = 0 })) == "api_unavailable",
    "tile inspection requires an active add-on")
check(select(2, one.places.door({ x = 1, y = 2, z = 0 }, "west")) == "api_unavailable"
    and select(2, one.places.stove({ x = 1, y = 2, z = 0 })) == "api_unavailable",
    "door and stove inspection requires an active add-on")
check(Host.seal(), "the add-ons seal")
SC.State.active = true
zonesUnavailable(one.places, "player zones wait for game.ready even after registration")
check(select(2, one.places.inspect({ x = 1, y = 2, z = 0 })) == "api_unavailable",
    "tile inspection waits for game.ready after the add-on binds")
check(select(2, one.places.door({ x = 1, y = 2, z = 0 }, "west")) == "api_unavailable"
    and select(2, one.places.stove({ x = 1, y = 2, z = 0 })) == "api_unavailable",
    "door and stove inspection waits for game.ready")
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
        check(field({ one.places.door(point, "west") }, "place_invalid", path)
            and field({ one.places.stove(point) }, "place_invalid", path),
            "both object queries reject " .. path .. " before lookup")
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

-- Read both ends of a real edge, and only the stove's root container.
do
    local api, priorCell, priorFlags = one.places, getCell, IsoFlagType
    local lookups = 0
    local function unreadable() error("unreadable fixture value") end
    local function square(x, y)
        return { x = x, y = y, z = -1, chunk = {}, objects = {}, blocked = false,
            getX = function(self) return self.x end, getY = function(self) return self.y end,
            getZ = function(self) return self.z end, getChunk = function(self) return self.chunk end,
            getObjects = function(self) return self.objects end,
            special = {}, hasDoor = false,
            getGarageDoor = function(self, north) if north then return self.garage end end,
            getDoorOrWindow = function(self, north) if north then return self.context end end,
            isDoorTo = function(self, to) if to == self.other then return self.hasDoor end end,
            getSpecialObjects = function(self) return self.special end,
            getDoorTo = function(self, to) if to == self.other then return self.door end end,
            isBlockedTo = function(self, to) if to == self.other then return self.blocked end end }
    end
    local a, b = square(37, 83), square(37, 82)
    a.other, b.other = b, a
    local p, q = { x = 37, y = 83, z = -1 }, { x = 37, y = 82, z = -1 }
    local function cell()
        lookups = lookups + 1
        return { getGridSquare = function(_, x, y, z)
            if z == a.z and x == a.x and y == a.y then return a end
            if z == b.z and x == b.x and y == b.y then return b end
        end }
    end
    local function door() return assert(api.door(p, "north")) end
    local function stove() return assert(api.stove(p)) end
    getCell = function() return nil end
    check(field({ api.door(p, "north") }, "api_unavailable")
        and field({ api.stove(p) }, "api_unavailable"), "object queries need a cell")
    getCell = function() return { getGridSquare = unreadable } end
    check(field({ api.door(p, "north") }, "api_unavailable")
        and field({ api.stove(p) }, "api_unavailable"), "failed grid reads do not mean unloaded")
    getCell = cell
    for _, side in ipairs({ false, "North", "up", "west " }) do
        check(field({ api.door(p, side) }, "place_invalid", "side"), "reject non-cardinal or untrimmed side")
    end
    check(field({ api.door(p) }, "place_invalid", "side") and lookups == 0, "validate side before lookup")
    local missing = { x = 37, y = 83, z = 0 }
    check(api.door(missing, "north").loaded == false and api.stove(missing).loaded == false
        and api.door(p, "south").loaded == false, "each required square must exist at the exact level")
    local readChunk = a.getChunk
    a.getChunk = unreadable
    check(field({ api.door(p, "north") }, "api_unavailable")
        and field({ api.stove(p) }, "api_unavailable"), "failed chunk reads do not mean unloaded")
    a.getChunk = readChunk
    a.chunk = nil
    check(door().loaded == false and stove().loaded == false, "missing source chunk")
    a.chunk, b.chunk = {}, nil
    check(door().loaded == false and stove().loaded == true, "only a door needs the neighboring chunk")
    b.chunk = {}
    check(door().loaded and door().present == false and stove().present == false, "confirmed empty fixtures")
    -- A garage or player-built door can live only on the owning edge.
    a.garage = { __class = "IsoDoor" }
    check(door().present == nil and api.door(q, "south").present == nil,
        "garage door on owning edge prevents a false absence")
    a.garage, a.context = nil, { __class = "IsoDoor" }
    check(door().present == nil, "context door on owning edge prevents a false absence")
    a.context, b.hasDoor = nil, true
    check(door().present == nil, "contradictory reverse collision reports are inconclusive")
    local built = { __class = "IsoThumpable", isDoor = function() return true end,
        getNorth = function(self) return self.north end, north = true }
    b.hasDoor, a.special = false, { built }
    check(door().present == nil, "a built door can appear only in special objects")
    built.north = false
    check(door().present == false, "an object facing another edge does not claim this one")
    built.north = nil
    check(door().present == nil, "an unknown direction prevents a false absence")
    a.special = {}
    for i = 1, 33 do a.special[i] = { __class = "IsoObject" } end
    check(door().present == nil, "stop an oversized special object scan")
    local fetch = a.getGarageDoor
    a.special, a.getGarageDoor = {}, unreadable
    check(door().present == nil, "failed garage inspection stays unknown")
    a.getGarageDoor = fetch
    getCell = function() return { getGridSquare = function(_, x, y)
        if x == a.x and y == a.y then return a end
        error("no neighbor lookup")
    end } end
    check(field({ api.door(p, "north") }, "api_unavailable"), "failed neighbor lookup is a service error")
    getCell = cell

    IsoFlagType = { burning = {}, burntOut = {} }
    local reported, flames, ruin = false, false, false
    function a:haveFire() return reported end
    function a:has(flag)
        if flag == IsoFlagType.burning then return flames end
        if flag == IsoFlagType.burntOut then return ruin end
    end
    local view = api.inspect(p)
    check(view.onFire == false and view.burntOut == false, "negative fire and damage observations")
    reported, flames, ruin = nil, true, true
    view = api.inspect(p)
    check(view.onFire == true and view.burntOut == true, "burning flag suffices when haveFire is unreadable")
    reported, flames = false, nil
    check(api.inspect(p).onFire == nil, "unknown burning flag is not a negative")
    reported, flames = nil, false
    check(api.inspect(p).onFire == nil, "unknown haveFire is not a negative")
    reported, a.has = true, unreadable
    view = api.inspect(p)
    check(view.onFire == true and view.burntOut == nil, "known fire survives a failed flag read")
    IsoFlagType = priorFlags

    local function frame(north)
        local d = { __class = "IsoDoor", north = north, owner = a, other = b, sight = "NoEffect",
            open = true, locked = true, destroyed = false,
            getSquare = function(self) return self.owner end, getObjectIndex = function() return 1 end,
            getOppositeSquare = function(self) return self.other end, getNorth = function(self) return self.north end,
            isDestroyed = function(self) return self.destroyed end, IsOpen = function(self) return self.open end,
            isLocked = function(self) return self.locked end, isLockedByKey = function(self) return self.locked end,
            isBarricaded = function(self) return self.same ~= nil or self.far ~= nil end,
            getBarricadeOnSameSquare = function(self) return self.same end,
            getBarricadeOnOppositeSquare = function(self) return self.far end,
            TestVision = function(self, from, to) if from.other == to then return self.sight end end }
        a.objects, b.objects = { { __class = "IsoObject" }, d }, {}
        a.door, b.door = d, d
        return d
    end
    local function boards(s, n)
        local index = #s.objects
        local board = { __class = "IsoBarricade", getSquare = function() return s end,
            getObjectIndex = function() return index end, getNumPlanks = function() return n end,
            isDestroyed = function() return false end }
        s.objects[index + 1] = board
        return board
    end
    local d = frame(true)
    view = door()
    local first = view.instance
    check(view.present == true and type(first) == "number" and view.open and view.locked == false
        and view.barricaded == false and view.planks == 0 and view.passageBlocked == false
        and view.doorBlocksSight == false, "open frame ignores retained latch bits")
    view.open, view.instance = false, -1
    view = api.door(q, "south")
    check(view.open and view.instance == first, "the opposite face reads the same door as a fresh copy")
    d.open, d.sight, a.blocked, b.blocked = false, "Blocked", true, true
    view = door()
    check(view.open == false and view.locked and view.doorBlocksSight and view.passageBlocked
        and view.barricaded == false and view.instance == first, "closed opaque locked door without planks")
    d.locked, d.sight = false, "Unblocked"
    local byKey = d.isLockedByKey
    d.isLockedByKey = function() return true end
    check(door().locked == true, "a separate key lock still holds a closed door")
    d.isLockedByKey = unreadable
    check(door().locked == nil, "a failed key read cannot confirm an unlocked door")
    d.locked = true
    check(door().locked == true, "a known lock survives an unreadable key bit")
    d.locked, d.isLockedByKey = false, byKey
    d.same, d.far = boards(a, 1), boards(b, 2)
    view = door()
    check(view.locked == false and view.barricaded and view.planks == 3 and view.passageBlocked
        and view.doorBlocksSight == false and view.visible == nil and view.secure == nil,
        "count both barricades independently of passage and sight")
    b.objects[1] = nil
    check(door().planks == nil, "stale barricade is not counted")
    b.objects[1], d.far.isDestroyed = d.far, function() return true end
    check(door().planks == nil, "destroyed barricade is not counted")
    d.far.isDestroyed, d.far.getNumPlanks = function() return false end, function() return 5 end
    check(door().planks == nil, "one face cannot hold five planks")
    d.sight, d.far.getNumPlanks = "unexpected", unreadable
    a.blocked, b.blocked = nil, nil
    view = door()
    check(view.present and view.planks == nil and view.passageBlocked == nil and view.doorBlocksSight == nil,
        "omit incomplete door details")
    b.door = nil
    check(door().present == nil, "one matching edge lookup is insufficient")
    a.door, b.getDoorTo = nil, unreadable
    check(door().present == nil, "one empty lookup cannot prove absence")
    b.getDoorTo = a.getDoorTo
    local replacement = frame(true)
    view = door()
    check(view.present and type(view.instance) == "number" and view.instance ~= first,
        "another door at the same object index receives a fresh identity")
    b.door = d
    check(door().present == nil, "two different door references are ambiguous")
    b.door, a.objects[2] = replacement, d
    check(door().present == nil, "stale door no longer belongs to the object list")
    a.objects[2], replacement.other = replacement, a
    check(door().present == nil, "the door must lead to the actual neighbor")
    replacement.other, replacement.north = b, false
    check(door().present == nil, "the door must face this edge")
    replacement.north, replacement.destroyed = true, true
    check(door().present == false, "a confirmed destroyed frame is no longer a usable door")
    replacement.destroyed = nil
    check(door().present == nil, "unknown door condition cannot confirm presence")
    replacement.destroyed, replacement.__class = false, "IsoThumpable"
    check(door().present == nil, "unsupported door-like object is inconclusive")
    b.x, b.y, q.x, q.y = 36, 83, 36, 83
    frame(false)
    view = api.door(q, "east")
    check(view.present and api.door(p, "west").instance == view.instance, "east and west match the same frame")

    local function oven(microwave)
        local s = { __class = "IsoStove", square = a,
            getObjectIndex = function() return 0 end, getSquare = function(self) return self.square end,
            isMicrowave = function() return microwave end, Activated = function() return false end,
            isBroken = function() return false end, getCurrentTemperature = function() return 99.5 end,
            getContainer = function(self) return self.bin end }
        s.bin = { parent = s, getParent = function(self) return self.parent end,
            isPowered = function() return true end, items = {}, getItems = function(self) return self.items end }
        return s
    end
    local hob = oven(false)
    local bin = hob.bin
    a.objects, a.door, b.door = { hob }, nil, nil
    local function food(id)
        return { __class = "Food", id = id, container = bin, getID = function(self) return self.id end,
            getContainer = function(self) return self.container end, getFullType = function() return "Base.PotOfSoup" end,
            getCookingTime = function() return 1.5 end, isCooked = function() return true end,
            isBurnt = function() return false end, isRotten = function() return false end }
    end
    local soup, other = food(-22), food(40)
    local bag = { __class = "InventoryContainer", getContainer = function() return bin end,
        getID = function() return 37 end, getFullType = function() return "Base.Bag_Schoolbag" end,
        getInventory = function() return { getItems = function() return { food(99) } end } end }
    bin.items = { bag, soup, other }
    view = stove()
    first = view.instance
    check(view.loaded and view.present and type(first) == "number" and view.microwave == false
        and view.active == false and view.powered and view.broken == false and view.temperature == 99.5,
        "read a powered oven without switching it on")
    local row = view.foods and view.foods[1]
    check(row and #view.foods == 2 and row.itemId == -22 and view.foods[2].itemId == 40
        and row.fullType == "Base.PotOfSoup" and row.cookingTime == 1.5 and row.cooked
        and row.burnt == false and row.rotten == false, "only root foods in a dense list with signed item IDs")
    row.itemId, view.foods[2], view.active = 55, nil, true
    view = stove()
    check(view.instance == first and view.active == false and #view.foods == 2 and view.foods[1].itemId == -22,
        "each oven read returns fresh food rows")
    other.id = -22
    check(stove().foods == nil, "duplicate food identity rejects the whole list")
    other.id = nil
    check(stove().foods == nil, "unreadable food identity rejects the whole list")
    other.id = 37
    check(stove().foods == nil, "food and non-food cannot share one identity")
    other.id = 40
    local originalClass = instanceof
    local fault = soup
    instanceof = function(object, className)
        if object == fault then return nil end
        return originalClass(object, className)
    end
    check(stove().foods == nil, "a failed food classification leaves the list unknown")
    fault = hob
    check(stove().present == nil, "a failed appliance classification leaves presence unknown")
    instanceof = originalClass
    other.id, other.container = 40, {}
    check(stove().foods == nil, "food moved to another container")
    other.container, bin.parent = bin, {}
    view = stove()
    check(view.foods == nil and view.powered == nil, "the container must belong to this oven")
    bin.parent = hob
    for i = 4, 16 do bin.items[i] = food(i) end
    check(#stove().foods == 15, "sixteen root items are within the limit")
    bin.items[17] = food(17)
    check(stove().foods == nil, "count all root items toward the limit before filtering foods")
    hob.square = b
    check(stove().present == nil, "stale stove on the wrong square")
    local micro = oven(true)
    a.objects[1] = micro
    micro.Activated, micro.isBroken = function() return true end, unreadable
    micro.bin.isPowered = function() return false end
    view = stove()
    check(view.present and view.instance ~= first and type(view.instance) == "number" and view.microwave
        and view.active and view.powered == false and view.broken == nil and #view.foods == 0,
        "replacement microwave at the same index with known empty tray and unknown damage")
    a.objects[2] = oven(false)
    a.objects[2].getObjectIndex = function() return 1 end
    check(stove().present == nil, "multiple stoves do not select an arbitrary object")
    for i = 2, 32 do a.objects[i] = { __class = "IsoObject" } end
    check(stove().present == true, "a complete list with 32 objects can confirm a stove")
    a.objects[33] = { __class = "IsoObject" }
    check(stove().present == nil, "an incomplete scan cannot rule out another stove")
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
zonesUnavailable(two.places, "a disabled places surface cannot start, read or stop a zone")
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
    check(field({ two.places.door(point, "east") }, "api_unavailable")
        and field({ two.places.stove(point) }, "api_unavailable"),
        "disabling places blocks both object queries")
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

-- Drive the actual places task and save hooks. Only the game's clocks, character
-- and world storage are substitutes. The times in these checks are game minutes.
local function playerZones()
    local api, other = one.places, three.places
    local priorPlayer, priorTime, priorData = player, getGameTime, ModData
    local priorScheduler, enabled = SC.Scheduler, false
    local world, minutes = {}, 0
    local function copy(value)
        if type(value) ~= "table" then return value end
        local result = {}
        for k, v in pairs(value) do result[k] = copy(v) end
        return result
    end
    local function character(data)
        return { x = player.x, y = player.y, z = player.z, square = {}, data = data or {},
            getModData = function(self) return self.data end,
            getCurrentSquare = function(self) return self.square end }
    end
    ModData = {
        get = function(key) return world[key] end,
        add = function(key, value) world[key] = value; return true end,
    }
    getGameTime = function()
        return { getWorldAgeHours = function() if minutes then return minutes / 60 end end }
    end
    SC.Scheduler = { setEnabled = function(name, on)
        assert(name == "place-watches")
        enabled = on
    end }
    local function sample(minute)
        minutes, clock = minute, clock + 1100
        pulse()
    end
    local function save()
        SC.Lifecycle.notify("persistence-after-save")
        return world.LF_AddonsV1
    end
    local function reopen(checkReady)
        world, player = copy(world), character(copy(player.data))
        clock = clock + 86400000
        SC.Lifecycle.notify("persistence-after-restore")
        if checkReady then zonesUnavailable(api, "restoring a valid world still waits for game.ready") end
        Host.save.reachReady()
    end
    local function refused(first, why, actual, reason)
        return first == actual and why == reason
    end
    local function missing(handle, name)
        return refused(nil, "zone_not_found", handle.zoneStatus(name))
    end
    local function near(hours, expected)
        if expected == nil then return hours == nil end
        return type(hours) == "number" and math.abs(hours * 60 - expected) < 0.000001
    end
    local function expect(label, view, inside, current, totalIn, totalOut, lastIn, lastOut)
        check(view and view.known == true and view.inside == inside
            and near(view.insideHours, inside and current or 0)
            and near(view.outsideHours, inside and 0 or current)
            and near(view.totalInsideHours, totalIn) and near(view.totalOutsideHours, totalOut)
            and near(view.lastInsideHours, lastIn) and near(view.lastOutsideHours, lastOut), label)
    end
    local function unknown(label)
        local v = api.zoneStatus("home")
        check(v and v.known == false and v.inside == nil and v.insideHours == nil and v.outsideHours == nil
            and v.totalInsideHours == nil and v.totalOutsideHours == nil
            and v.lastInsideHours == nil and v.lastOutsideHours == nil, label)
    end
    local box = { x1 = 10744, y1 = 9407, x2 = 10753, y2 = 9416 }
    local ring = { x = 10748, y = 9414, radius = 2.5, z = 1, who = "player" }
    local function resume()
        save()
        reopen()
        check(missing(api, "home"), "restoring saved zones alone does not arm them")
        check(api.trackZone("home", box) == true, "the same owner re-arms the same boundary")
        return api.zoneStatus("home")
    end

    forgetEvents()
    standAt(10744, 9407)
    player = character()
    reopen(true)
    for _, name in ipairs({ false, 3, {}, "", "Home", "-home", "a:b", "a b", string.rep("a", 48) }) do
        check(refused(false, "zone_name_invalid", api.trackZone(name, box))
            and refused(nil, "zone_name_invalid", api.zoneStatus(name))
            and refused(false, "zone_name_invalid", api.stopZone(name)), "invalid zone name rejected on every call")
    end
    for _, row in ipairs(areaCases) do
        local ok, why, path = api.trackZone("home", row[1])
        check(ok == false and why == "place_invalid" and path == row[2], "a bad zone names " .. row[2])
    end
    for _, who in ipairs({ "companions", "people" }) do
        local ok, why, path = api.trackZone("home", { x = 5, y = 6, radius = 1, who = who })
        check(ok == false and why == "place_invalid" and path == "area.who", "timing is player-only: " .. who)
    end
    check(missing(api, "home") and refused(false, "zone_not_found", api.stopZone("home")) and not enabled,
        "refused zones neither arm nor wake the task")
    local name = "a_" .. string.rep("x", 44) .. "9"
    check(api.trackZone(name, ring) == true and enabled, "a 47-byte zone name wakes the task")
    expect("the first observation can be outside", api.zoneStatus(name), false, 0, 0, 0)
    standAt(10751, 9414.5, 1)
    sample(1)
    expect("a circle includes its exact radius from the tile centre", api.zoneStatus(name), true, 0, 0, 1, nil, 1)
    standAt(10751.01, 9414.5, 1)
    sample(2)
    expect("circle comparisons keep the unrounded position", api.zoneStatus(name), false, 0, 1, 1, 1, 1)
    standAt(10748.5, 9414.5, 0)
    sample(3)
    expect("the same point on a different floor stays outside", api.zoneStatus(name), false, 1, 1, 2, 1, 1)
    standAt(10748.5, 9414.5, 1)
    sample(4)
    expect("the chosen floor counts as a return", api.zoneStatus(name), true, 0, 1, 3, 1, 2)
    check(api.stopZone(name) and missing(api, name) and not enabled, "stopping the only zone lets the task sleep")

    -- Interrupt the shared pass after its first task. A later read or save
    -- must consume the pending observation before looking at the player now.
    local function splitPass(mode)
        standAt(10754, 9413)
        local start = minutes
        assert(api.trackZone("first", box) and api.trackZone("second", box))
        sample(start + 5)
        if mode == "gap" then player.square = nil else standAt(10753, 9413) end
        minutes, clock = start + 8, clock + 1100
        local calls = 0
        local ok, _, more = Places.pulse(clock, function()
            calls = calls + 1
            return calls == 1 and 1 or 0
        end)
        check(ok and more, "the two-zone pass yields on a one-step budget")
        player.square, minutes = {}, start + 11
        standAt(10754, 9413)
        if mode == "gap" then
            pulse()
            expect("the first zone saw the gap", api.zoneStatus("first"), false, 0, 0, 5)
            expect("a deferred zone cannot miss the gap", api.zoneStatus("second"), false, 0, 0, 5)
        else
            if mode == "save" then
                local row = save().areas["pl.one"].second
                check(row.inside == false and near(row.hours, 0) and near(row.totalInsideHours, 3)
                    and near(row.totalOutsideHours, 8) and near(row.lastInsideHours, 3) and near(row.lastOutsideHours, 8),
                    "a save consumes the deferred crossing before sampling again")
            elseif mode == "track" then
                assert(api.trackZone("second", box))
                minutes = start + 12
                expect("matching track consumes the deferred crossing and samples now",
                    api.zoneStatus("second"), false, 1, 3, 9, 3, 8)
            else
                expect("a read consumes the deferred crossing before sampling again",
                    api.zoneStatus("second"), false, 0, 3, 8, 3, 8)
            end
            sample(start + 13)
            expect("continuation after " .. mode .. " cannot replay a crossing",
                api.zoneStatus("second"), false, 2, 3, 10, 3, 8)
        end
        assert(api.stopZone("first") and api.stopZone("second"))
    end
    splitPass("gap")
    splitPass("read")
    splitPass("save")
    splitPass("track")
    assert(api.trackZone("again", box))
    sample(minutes + 3)
    player.square = nil
    assert(api.trackZone("again", box))
    player.square = {}
    sample(minutes + 2)
    expect("a repeated track observes a missing square immediately", api.zoneStatus("again"), false, 0, 0, 3)
    assert(api.stopZone("again"))
    minutes = 4

    -- Home includes the whole last tile and all floors. No watch is needed
    -- to record a crossing between two reads.
    standAt(10744, 9407)
    local supplied = copy(box)
    check(api.trackZone("home", supplied) == true, "a named box starts on the corner tile")
    supplied.x2 = 10744
    expect("first inside sample starts both clocks at zero", api.zoneStatus("home"), true, 0, 0, 0)
    standAt(10753.99, 9416.99, 1)
    sample(6)
    standAt(10748, 9417, 0)
    sample(8)
    minutes = 14
    local half = api.zoneStatus("home")
    expect("pulse records the first exit before status is read", half, false, 6, 4, 6, 4)
    half.inside, half.outsideHours, half.totalOutsideHours = true, -1, 90
    local explicit = copy(box)
    explicit.who = "player"
    check(api.trackZone("home", explicit) and refused(false, "zone_name_taken", api.trackZone("home", ring)),
        "equivalent tracking is idempotent and a new boundary requires an explicit stop")
    expect("snapshots and input shapes are detached", api.zoneStatus("home"), false, 6, 4, 6, 4)
    check(missing(other, "home") and refused(false, "zone_not_found", other.stopZone("home")),
        "a different owner cannot read or stop this zone")
    check(other.trackZone("home", box), "a second owner can reuse the same local name")
    expect("the second owner's first trip has its own baseline", other.zoneStatus("home"), false, 0, 0, 0)
    sample(14)
    expect("paused game time accrues nothing", api.zoneStatus("home"), false, 6, 4, 6, 4)
    expect("a partial absence survives a full day of wall time", resume(), false, 6, 4, 6, 4)
    check(other.trackZone("home", box), "the second owner resumes independently")
    sample(20)
    expect("twelve minutes out, no extra time on reopening", resume(), false, 12, 4, 12, 4)
    check(other.trackZone("home", box), "the second owner's save remains present")
    expect("only the second owner's own six minutes count", other.zoneStatus("home"), false, 6, 0, 6)
    check(other.stopZone("home"), "a second owner can stop its own zone")
    standAt(10748, 9416.99, 0)
    expect("immediate status observes a return without another pulse", api.zoneStatus("home"), true, 0, 4, 12, 4, 12)
    sample(25)
    expect("time back home does not add to absence", resume(), true, 5, 9, 12, 4, 12)
    standAt(10743.99, 9413)
    sample(25)
    sample(43)
    expect("trip eighteen, total thirty after two absences", resume(), false, 18, 9, 30, 5, 12)
    sample(55)
    expect("trip thirty, total forty-two including the current trip once", resume(), false, 30, 9, 42, 5, 12)
    standAt(10744, 9413)
    sample(55)
    expect("return preserves the completed thirty and all forty-two", resume(), true, 0, 9, 42, 5, 30)
    drain()
    check(#heardOne + #leftOne + #heardTwo + #leftTwo == 0, "tracking alone never emits a watch crossing")

    -- The ordinary watch still hears each transition exactly once. Queue
    -- delivery can be delayed until after both clocks have been read.
    local w = assert(api.watch(box))
    standAt(10754, 9413)
    sample(56)
    standAt(10750, 9413)
    sample(86)
    expect("a return sampled at the deadline credits the prior side", api.zoneStatus("home"), true, 0, 10, 72, 1, 30)
    drain()
    drain()
    check(#leftOne == 1 and leftOne[1].handle == w and #heardOne == 1 and heardOne[1].handle == w
        and #leftTwo + #heardTwo == 0, "delayed delivery leaves the original watch crossings intact")
    check(api.unwatch(w) and enabled, "a tracked zone keeps the task awake after the last watch")

    -- A lost sample is neither a return nor an absence. Preserve completed
    -- trips but never connect observations across a blind interval.
    standAt(10754, 9413)
    sample(89)
    sample(94)
    expect("a partial trip before a gap", api.zoneStatus("home"), false, 5, 13, 77, 3, 30)
    playerGone = true
    sample(98)
    unknown("no player hides current, completed and total hours")
    local gap = save().areas["pl.one"].home
    check(gap.inside == nil and gap.hours == nil and near(gap.totalOutsideHours, 77)
        and near(gap.lastInsideHours, 3), "a save during a gap keeps only confirmed history")
    reopen()
    check(api.trackZone("home", box), "a zone can re-arm before the player appears")
    unknown("re-arming cannot manufacture a player")
    playerGone = false
    sample(130)
    expect("same side after a gap starts a fresh interval", api.zoneStatus("home"), false, 0, 13, 77, 3, 30)
    sample(132)
    sample(nil)
    unknown("unavailable game time breaks continuity")
    standAt(10745, 9413)
    sample(166)
    sample(170)
    expect("a change during a gap does not complete a trip", api.zoneStatus("home"), true, 4, 17, 79, 3, 30)
    sample(169)
    expect("backwards time resets just the current interval", api.zoneStatus("home"), true, 0, 17, 79, 3, 30)
    player.square = nil
    sample(173)
    unknown("no player square is not a trip")
    player.square, player.z = {}, nil
    sample(176)
    unknown("an unreadable level cannot imply ground level")
    player.z, player.dead = 0, true
    sample(182)
    unknown("a dead player accrues no time")
    player.dead = false
    sample(-1)
    unknown("negative world age is unknown")
    standAt(10754, 9415)
    sample(190)
    expect("unobserved time stays out of both totals", api.zoneStatus("home"), false, 0, 17, 79, 3, 30)

    -- The save itself samples the live clock even when no pulse was due.
    minutes = 193
    local before = save().areas["pl.one"].home
    check(near(before.hours, 3) and type(before.character) == "string"
        and before.character == player.data.SC_ZoneCharacter, "the save samples this character at the last instant")
    standAt(10745, 9413)
    minutes = 235
    reopen()
    check(refused(false, "zone_name_taken", api.trackZone("home", ring)) and api.trackZone("home", box),
        "a dormant name also rejects a changed boundary")
    expect("a new side on load discards the current interval, not the totals",
        api.zoneStatus("home"), true, 0, 17, 82, 3, 30)
    sample(237)
    save()
    reopen()
    sample(265)
    save()
    reopen()
    check(api.trackZone("home", box), "a skipped session preserves the name")
    expect("a session without tracking breaks the saved interval", api.zoneStatus("home"), true, 0, 19, 82, 3, 30)
    sample(266)
    save()
    reopen()
    check(missing(api, "other"), "reading another name before re-arming is harmless")
    minutes = 295
    save()
    check(api.trackZone("home", box), "tracking can start after an intervening save")
    expect("a cached dormant interval cannot revive after an intervening save",
        api.zoneStatus("home"), true, 0, 20, 82, 3, 30)
    player = character()
    sample(296)
    expect("a new survivor in the same player slot inherits no history", api.zoneStatus("home"), true, 0, 0, 0)
    sample(300)
    local replacement = save().areas["pl.one"].home
    check(replacement.character ~= before.character and near(replacement.totalInsideHours, 4),
        "a replacement survivor has a distinct saved identity")
    player = character()
    reopen()
    check(api.trackZone("home", box), "a new survivor may re-arm an existing name")
    expect("character replacement also starts at zero on load", api.zoneStatus("home"), true, 0, 0, 0)

    -- The sixteen-name quota includes dormant names but is independent of
    -- other owners and the ordinary 64-watch limit.
    for i = 2, 16 do assert(api.trackZone("area" .. tostring(i), box)) end
    local handles = {}
    for i = 1, 64 do handles[i] = assert(api.watch(box)) end
    check(refused(nil, "watch_limit_reached", api.watch(box)) and api.trackZone("home", box)
        and refused(false, "zone_limit_reached", api.trackZone("extra", box)), "zone and watch limits are independent")
    for i = 1, 64 do assert(api.unwatch(handles[i])) end
    check(other.trackZone("home", box), "one owner's quota does not consume another's")
    sample(302)
    save()
    reopen()
    check(not enabled and missing(api, "home") and refused(false, "zone_limit_reached", api.trackZone("extra", box)),
        "dormant names still count but do not run")
    check(api.stopZone("home") and api.trackZone("home", ring), "forgetting a dormant name allows new bounds")
    expect("an explicitly replaced boundary starts fresh", api.zoneStatus("home"), false, 0, 0, 0)
    check(api.stopZone("area2") and api.trackZone("extra", box), "stopping a dormant zone frees one slot")
    local rows = save().areas["pl.one"]
    check(not rows.area2 and rows.extra and rows.home.radius == 2.5 and rows.home.z == 1 and not rows.home.x1,
        "only the requested names change in the save")
    reopen()
    check(missing(api, "area2") and refused(false, "zone_not_found", api.stopZone("area2"))
        and api.trackZone("home", ring), "forgotten names stay gone on reload")
    check(api.stopZone("home") and not enabled, "no stale task after the last active zone stops")

    local store = save()
    local available = ModData.get
    ModData.get = function() error("world data unavailable") end
    reopen()
    zonesUnavailable(api, "an unreadable world cannot start a zone")
    ModData.get = available
    zonesUnavailable(api, "an unreadable restore remains unavailable until the next restore")
    store = world.LF_AddonsV1
    store.areas["pl.one"].area3.totalOutsideHours = -1
    reopen()
    zonesUnavailable(api, "a damaged sibling row blocks the owner's zones")
    check(other.trackZone("home", box), "one damaged owner does not affect a healthy owner")
    expect("the healthy owner retains confirmed hours", other.zoneStatus("home"), true, 0, 2, 0)
    sample(305)
    Host.disable(recordOf("pl.three"), "places", "callback_errors")
    zonesUnavailable(other, "a disabled owner cannot read, stop or resume a zone")
    check(not enabled, "disabling the last owner also drops its active zone")
    sample(310)
    local final = save().areas["pl.three"].home
    check(near(final.totalInsideHours, 5) and final.inside == nil and final.hours == nil,
        "disabling an owner saves confirmed totals without continuing the clock")

    SC.Scheduler, ModData, getGameTime, player = priorScheduler, priorData, priorTime, priorPlayer
end
playerZones()

SC_TEST_REPORT = "API_PLACES_PASS checks=" .. tostring(checks)
