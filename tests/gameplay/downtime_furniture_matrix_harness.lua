-- SPDX-License-Identifier: MIT
-- Run the real Stay update against deterministic native furniture adapters.
local SC = LivingFellows
local D, U = SC.Downtime, SC.GameplayUtil
local _, seatActivity, _, _, coolFurniture, _, _, _, _, reserve, _, stateFor =
    D._furnitureForTests()
local quiet = { snapshot = { indoors = false, threatCount = 0, immediateCount = 0 } }
local tiles, rows = {}, {}
local counters

local function objectAt(square, id, options)
    options = options or {}
    local properties = {
        get = function(_, name)
            if name == "BedType" then return options.bedType end
            if name == "CustomName" then return options.name end
        end,
        has = function(_, flag) return flag == "solidfloor" and options.floor == true end,
    }
    local sprite = {
        getName = function() return options.sprite or id end,
        getProperties = function()
            if counters then counters.properties = counters.properties + 1 end
            return properties
        end,
        getSpriteGrid = function() return options.grid end,
        gridX = options.gridX,
    }
    local object = {
        id = id, square = square, seats = options.seats or 0,
        x = square.x, y = square.y, z = square.z,
        occupied = options.occupied == true,
        getName = function()
            if counters then counters.names = counters.names + 1 end
            return options.name
        end,
        getSprite = function() return sprite end,
        getType = function() return options.nativeType or "normal" end,
        hasProperty = function(_, flag) return properties:has(flag) end,
        isFurnitureOccupied = function(self) return self.occupied end,
    }
    square.objects[#square.objects + 1] = object
    if options.floor then square.floor = object end
    return object
end

local function squareAt(x, y, z)
    x, y, z = math.floor(x), math.floor(y), math.floor(z)
    local key = x .. "," .. y .. "," .. z
    if not tiles[key] then
        local square = {
            x = x, y = y, z = z, objects = {},
            getRoom = function()
                if counters then counters.rooms = counters.rooms + 1 end
                return nil
            end,
            getFloor = function(self) return self.floor end,
            getObjects = function(self) return self.objects end,
        }
        tiles[key] = square
        objectAt(square, "grass_floor", { floor = true })
        if (x + y) % 5 == 0 then
            objectAt(square, "tall_grass", { nativeType = "vegetation" })
        end
    end
    return tiles[key]
end

local function chairAt(x, y, id, options)
    options = options or {}
    options.seats = 1
    return objectAt(squareAt(x, y, 0), id, options)
end

local function mattressAt(x, y, id, name, bedType)
    local grid = {
        getWidth = function() return 2 end,
        getHeight = function() return 1 end,
        getSpriteGridPosX = function(_, sprite) return sprite.gridX end,
        getSpriteGridPosY = function() return 0 end,
    }
    local first = objectAt(squareAt(x, y, 0), id,
        { name = name, bedType = bedType, grid = grid, gridX = 0 })
    objectAt(squareAt(x + 1, y, 0), id .. "_other_half",
        { name = name, bedType = bedType, grid = grid, gridX = 1 })
    return first
end

local seating = {
    getTilePositionCount = function(_, object) return object.seats end,
    getFacingDirection = function() return "E" end,
}
SeatingManager = { getInstance = function() return seating end }
SC.NativeList = {
    size = function(list) return #list end,
    get = function(list, index) return list[index + 1] end,
}
SC.Navigation = {
    requestAny = function() return true, "native_path_owned" end,
}
U.gridSquare = squareAt
U.squareObjects = function(square, visit, limit)
    if counters then
        counters.squares = counters.squares + 1
        counters.objects = counters.objects + #square.objects
        counters.counts[#square.objects] = (counters.counts[#square.objects] or 0) + 1
    end
    for index = 1, math.min(#square.objects, limit or #square.objects) do
        if visit(square.objects[index]) == false then return end
    end
end
U.stableHash = function() return 1 end
U.isDue = function() return false end
U.movingBlocker = function() return nil end
U.isClearActorSpawnSquare = function() return true end
U.directInteractionAccess = function(actor, object)
    return actor.square == object.square, { object.square }, "approaching"
end
U.sameSquare = function(a, b) return U.squareOf(a) == U.squareOf(b) end
U.sameFloor = function(a, b) return a.z == b.z end
U.distance = function(a, b) return math.sqrt((a.x - b.x)^2 + (a.y - b.y)^2) end
U.characterStatValue = function(actor, stat, fallback)
    if stat == "FATIGUE" then return actor.fatigue end
    return fallback
end
U.moodleLevel = function(_, _, fallback) return fallback end
U.sortByScoreDescending = function(candidates)
    table.sort(candidates, function(a, b) return a.score > b.score end)
end

local function fixture(id, fatigue)
    tiles = {}
    SC_READING_CLOCK = SC_READING_CLOCK + 10000
    local actor = SC_READING_ACTOR("stay-furniture:" .. id)
    actor.fatigue = fatigue or 0
    actor.square = squareAt(actor.x, actor.y, actor.z)
    return actor
end

local matrix = SC_DOWNTIME_MATRIX
if matrix then
    matrix.furniture = {
        reset = function() tiles = {} end,
        square = squareAt, object = objectAt, chair = chairAt, mattress = mattressAt,
    }
    return
end

local function observe(id, actor, expected, desired)
    local accepted, status = D.update(actor, nil, quiet, desired)
    assert(not accepted and status == "settling", id .. ": " .. tostring(status))
    SC_READING_CLOCK = SC_READING_CLOCK + assert(U.config("downtimeSafeMs"))
    accepted, status = D.update(actor, nil, quiet, desired)
    local active = D.peek(actor).active
    if expected then
        assert(accepted and active and active.object == expected,
            id .. ": wrong object " .. tostring(active and active.object and active.object.id)
                .. ", reason " .. tostring(status))
    else
        assert(active == nil, id .. ": " .. tostring(active and active.kind))
    end
    local position = active and active.square
    local diagnostic = D.status(actor)
    rows[#rows + 1] = table.concat({
        id, diagnostic.kind, active and active.object and active.object.id or "-",
        position and (position.x .. "," .. position.y .. "," .. position.z) or "-",
        tostring(accepted), tostring(status), diagnostic.phase,
    }, "|")
end

local actor = fixture("open_ground")
counters = { squares = 0, objects = 0, names = 0, properties = 0, rooms = 0, counts = {} }
local activity, status = seatActivity(actor, stateFor(actor), SC_READING_CLOCK)
local open = counters
counters = nil
assert(not activity and not status, "plain floor and grass never select a seat")
assert(open.squares == 200 and open.counts[1] + open.counts[2] == 200,
    "open fixture census must cover exactly the 200-square furniture budget")
assert(open.names == 0 and open.properties == 0,
    "ordinary terrain must bypass furniture metadata")
assert(open.rooms <= open.squares + 1,
    "the scan must share the observer room read")
observe("open_ground", actor)

actor = fixture("free_chair")
observe("free_chair", actor, chairAt(10, 10, "free_chair", { name = "Wooden Chair" }))

actor = fixture("occupied_only")
chairAt(10, 10, "occupied_only", { occupied = true })
observe("occupied_only", actor)

actor = fixture("occupied_chair")
chairAt(10, 10, "occupied_chair", { occupied = true })
observe("occupied_chair", actor, chairAt(11, 10, "outdoor_bench", { name = "Bench" }))

actor = fixture("reserved_chair")
local reserved = chairAt(10, 10, "reserved_chair")
assert(reserve(reserved, SC_READING_ACTOR("other_companion"), SC_READING_CLOCK))
observe("reserved_chair", actor, chairAt(11, 10, "chair_on_grass", { name = "Lawn Chair" }))

actor = fixture("cooling_chair")
local cooling = chairAt(10, 10, "cooling_chair")
coolFurniture(stateFor(actor), cooling, SC_READING_CLOCK)
observe("cooling_chair", actor, chairAt(11, 10, "other_chair"))

actor = fixture("bed_tier_one", 0.8)
chairAt(10, 10, "sofa", { name = "Sofa", bedType = "badBed" })
mattressAt(11, 11, "sleeping_bag", "Sleeping Bag", "badBed")
local bed = mattressAt(12, 10, "bed_mattress", "Twin Bed", "goodBed")
assert(seating.getTilePositionCount(seating, bed) == 0, "real mattress need not be a chair")
observe("bed_tier_one", actor, bed)

actor = fixture("bed_tier_two", 0.8)
chairAt(10, 10, "sofa", { name = "Sofa", bedType = "badBed" })
observe("bed_tier_two", actor, mattressAt(11, 11, "sleeping_bag", "Sleeping Bag", "badBed"))

actor = fixture("bed_tier_three", 0.8)
observe("bed_tier_three", actor, chairAt(10, 10, "sofa", { name = "Sofa", bedType = "badBed" }))

actor = fixture("fresh_sofa")
observe("fresh_sofa", actor, chairAt(10, 10, "sofa", { name = "Sofa", bedType = "badBed" }))

-- Radius seven begins after the first 169 squares. Its left edge is
-- fifteen squares. The first eight interior columns add two tiles each.
actor = fixture("budget_last_chair")
observe("budget_last_chair", actor, chairAt(11, 17, "chair_at_200"))

actor = fixture("budget_excluded_chair")
chairAt(12, 3, "chair_at_201")
observe("budget_excluded_chair", actor)

-- Native seat membership comes from the tileset catalogue, independent of
-- floor flags or object type. These model seating.txt overrides of such tiles.
actor = fixture("catalogue_floor_seat")
local floorSeat = actor.square:getFloor()
floorSeat.seats = 1
assert(floorSeat:hasProperty("solidfloor"))
observe("catalogue_floor_seat", actor, floorSeat)

actor = fixture("catalogue_vegetation_seat")
local vegetationSeat = actor.square.objects[2]
assert(vegetationSeat:getType() == "vegetation")
vegetationSeat.seats = 1
observe("catalogue_vegetation_seat", actor, vegetationSeat)

do
    actor = fixture("live_catalogue")
    local receiveDirection = seating.getFacingDirection
    local directionReads = 0
    seating.getFacingDirection = function()
        directionReads = directionReads + 1
        return "S"
    end
    local classify = D._furnitureForTests()
    local decorative = actor.square:getFloor()
    assert(classify(decorative) == nil, "a default facing does not admit a seat")
    decorative.seats = 1
    assert(classify(decorative) == "sit", "catalogue changes take effect on the next proof")
    decorative.seats = 0
    assert(classify(decorative) == nil, "catalogue removal takes effect on the next proof")
    assert(directionReads == 0, "furniture discovery leaves direction to the seating action")
    seating.getFacingDirection = receiveDirection

    actor = fixture("indoor_context")
    local ownBuilding, otherBuilding = {}, {}
    local function roomAt(building)
        return { getBuilding = function() return building end }
    end
    local ownRoom = roomAt(ownBuilding)
    actor.square.getRoom = function() return ownRoom end
    local outdoor = chairAt(9, 9, "outdoor")
    local unknown = chairAt(9, 10, "room_query_failed")
    unknown.square.getRoom = nil
    local different = chairAt(9, 11, "different_building")
    different.square.getRoom = function() return roomAt(otherBuilding) end
    local sameBuilding = chairAt(11, 10, "same_building")
    sameBuilding.square.getRoom = function() return roomAt(ownBuilding) end
    local candidate = seatActivity(actor, stateFor(actor), SC_READING_CLOCK, true)
    assert(candidate and candidate.object == sameBuilding,
        "indoor furniture must be in the observer's building")
    actor.square.getRoom = function() return nil end
    candidate = seatActivity(actor, stateFor(actor), SC_READING_CLOCK, true)
    assert(candidate and candidate.object == outdoor,
        "outdoor observation continues to skip indoor and unreadable tiles")
end

SC_TEST_GOLDEN = table.concat(rows, "\n")
SC_TEST_REPORT = "DOWNTIME_FURNITURE_MATRIX_PASS rows=" .. #rows
    .. " open_squares=" .. open.squares .. " open_objects=" .. open.objects
    .. " floor_only=" .. open.counts[1] .. " floor_and_vegetation=" .. open.counts[2]
    .. " native_names_read=" .. open.names .. " sprite_properties_read=" .. open.properties
    .. " room_reads=" .. open.rooms
