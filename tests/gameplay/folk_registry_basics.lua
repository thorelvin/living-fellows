-- SPDX-License-Identifier: MIT
local R = assert(SC_TEST_FOLK_REGISTRY)
R.capture("isResidentRoom moduleFor")

-- Freeze the room vocabulary from 0.27.301. These include residential
-- comparisons, site room names and the tokens used by substring checks.
R.roomNames = {
    "bakery", "bar", "barn", "basement", "bathroom", "bedroom", "brewery", "butcher",
    "cellar", "cells", "church", "classroom", "clothingstore", "coop", "cornerstore",
    "diningroom", "electronicsstorage", "electronicstore", "factory", "farmstorage",
    "garage", "garagestorage", "gasstation", "gasstationstore", "gasstore", "gigamart",
    "grocery", "gunstore", "gym", "hallway", "hunterstorage", "hunting", "jailcell",
    "jailcells", "kitchen", "laboratory", "laundry", "liquorstore", "livingroom", "lounge",
    "medical", "medicalstorage", "metalshop", "motelroom", "office", "pawnshop",
    "pizzawhirled", "policecells", "policelocker", "policestorage", "porch", "post",
    "postoffice", "prisoncells", "radiofactory", "radioshipping", "radiostorage",
    "rangerhall", "rangeroffice", "road junction", "shed", "spiff", "spiffos", "stall",
    "station van", "stockroom", "storage", "theater", "theatre", "toystorage", "toystore",
    "utility", "warehouse", "whiskeybottling", "woods",
}

local roomEdges = {
    { label = "nil" },
    { label = "number", value = 12 },
    { label = "empty", value = "" },
    { label = "unknown", value = "outside_room_fixture" },
    { label = "embedded-spiff", value = "shop_spiff_service" },
    { label = "embedded-clothingstore", value = "annex_clothingstore_front" },
    { label = "embedded-barn", value = "old_barn_east" },
    { label = "embedded-farmstorage", value = "west_farmstorage_annex" },
    { label = "near-spiff", value = "shop_spif_service" },
    { label = "near-clothingstore", value = "annex_clothingstor_front" },
    { label = "near-barn", value = "old_bar_east" },
    { label = "near-farmstorage", value = "old_farmstorag_east" },
    { label = "uppercase", value = "BARN" },
}

local hookNames = {
    "action", "avoidsZombieCombat", "canRecruit", "canTalkFromVehicle", "intentFor",
    "menuOptions", "onAnimalDeath", "onKeeperDeath", "onMemberDeath", "onRetire",
    "onSpawn", "onSpawnFailed", "onWildAnimalHurt", "onZombieDead", "ownsCorpseDrag",
    "pulse", "pulseRecruited", "update", "zombiesIgnore",
}

local function bit(value)
    assert(value == nil or type(value) == "boolean", "expected a Boolean observation")
    if value == nil then return "-" end
    return value and "1" or "0"
end

local function recordRooms(registry, definition)
    local isResidentRoom = registry.locals.isResidentRoom
    local names, edges = {}, {}
    for index, name in ipairs(registry.roomNames) do
        names[index] = bit(isResidentRoom(definition.id, name))
    end
    for index, probe in ipairs(roomEdges) do
        edges[index] = bit(isResidentRoom(definition.id, probe.value))
    end
    registry.emit("room", definition.id, table.concat(names), table.concat(edges))
end

local function recordHooks(registry, definition)
    local module = registry.locals.moduleFor({ oddball = { id = definition.id } })
    assert(type(module) == "table", "folk module did not load: " .. definition.module)
    local flags = {}
    for index, method in ipairs(hookNames) do
        flags[index] = bit(type(module[method]) == "function")
    end
    registry.emit("hooks", definition.id, definition.module, table.concat(flags))
end

local function recordApproach(registry, definition)
    local oddballs = LivingFellows.Oddballs
    local prepare = oddballs.approachPreparation(definition.id)
    if prepare == nil then
        registry.emit("approach", definition.id, false)
        return
    end

    local group = { oddball = { id = definition.id, site = {
        roadside = { start = { x = 11, y = 12, z = 0 } },
    } } }
    local player, square = {}, { x = 8, y = 9, z = 0 }
    local captured
    local previous = oddballs.secureScene
    oddballs.secureScene = function(owner, caller, options)
        assert(owner == group and caller == player, "approach passed the wrong group or player")
        assert(options.center == square, "approach passed the wrong center square")
        assert(captured == nil, "approach prepared its scene twice")
        captured = options
        return 0, 0, true
    end
    local okay, result, reason = pcall(prepare, group, player, square)
    oddballs.secureScene = previous
    assert(okay, result)
    assert(captured, "approach missed its scene setup for " .. definition.id)
    registry.emit("approach", definition.id, true, result, reason, group.oddball.sceneSecured, captured)
end

local function recordKitchens(registry)
    local sc = LivingFellows
    local selectPosts = assert(sc.Oddballs._auxiliaryKitchenPositionsForTests)
    local originalUtility = sc.GameplayUtil
    local kitchen, sameNameOtherRoom = { name = "kitchen" }, { name = "kitchen" }
    local anotherRoom = { name = "livingroom" }
    local tiles = {}
    local function key(x, y, z) return x .. ":" .. y .. ":" .. z end
    local function put(x, y, z, room, container)
        local square = { x = x, y = y, z = z, room = room }
        square.objects = container and { { container = { kind = container } } } or {}
        tiles[key(x, y, z)] = square
        return square
    end
    sc.GameplayUtil = {
        gridSquare = function(x, y, z) return tiles[key(x, y, z)] end,
        position = function(square) return square.x, square.y, square.z end,
        isClearActorSpawnSquare = function(square) return square ~= nil end,
        squareObjects = function(square, visit)
            for _, object in ipairs(square.objects) do visit(object) end
        end,
        instanceOf = function() return false end,
        call = function(value, method)
            if not value then return nil, false end
            if method == "getRoom" then return value.room, true end
            if method == "getName" then return value.name, true end
            if method == "getContainer" then return value.container, true end
            if method == "getType" then return value.kind, true end
            return nil, false
        end,
    }
    local okay, failure = pcall(function()
        local player = {}
        local function setup()
            tiles = {}
            local spawn = put(0, 0, 0, kitchen)
            local first = put(4, 0, 0, kitchen)
            return spawn, first
        end
        local function posts(spawn, ...)
            local interior = {}
            for index = 1, select("#", ...) do
                local square = select(index, ...)
                interior[index] = { x = square.x, y = square.y, z = square.z }
            end
            return selectPosts({ interior = interior }, player, true, spawn)
        end
        local function candidate(label, room, floor)
            local spawn, first = setup()
            local other = put(0, 4, floor, room)
            registry.emit("same-kitchen", label, posts(spawn, first, other))
        end
        candidate("same-room-floor", kitchen, 0)
        candidate("same-room-other-floor", kitchen, 1)
        candidate("same-name-different-room", sameNameOtherRoom, 0)
        candidate("different-room", anotherRoom, 0)
        candidate("no-room", nil, 0)

        local function workstation(label, fixtureRoom)
            local spawn, first = setup()
            local second = put(0, 4, 0, kitchen)
            local third = put(4, 4, 0, kitchen)
            put(5, 0, 0, kitchen, "stove")
            put(0, 5, 0, kitchen, "counter")
            put(5, 4, 0, fixtureRoom, "fridge")
            registry.emit("same-kitchen", label, posts(spawn, first, second, third))
        end
        workstation("fixture-in-kitchen", kitchen)
        workstation("fixture-in-other-kitchen", sameNameOtherRoom)
    end)
    sc.GameplayUtil = originalUtility
    if not okay then error(failure, 0) end
end

function R.basics(registry)
    local edgeLabels = {}
    for index, probe in ipairs(roomEdges) do edgeLabels[index] = probe.label end
    registry.emit("room-columns", registry.roomNames, edgeLabels)
    registry.emit("hook-columns", hookNames)
    for _, definition in ipairs(registry.definitions) do
        recordRooms(registry, definition)
        recordHooks(registry, definition)
        registry.emit("kit", definition.id, definition.kit)
        recordApproach(registry, definition)
    end
    recordKitchens(registry)
end
