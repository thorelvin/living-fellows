-- SPDX-License-Identifier: MIT
-- Replay resident setup through the current dispatcher and owning modules.
local R = assert(SC_TEST_FOLK_REGISTRY)
R.capture("state configureResident residentSetupTools")
R.wrap("partyOpening")

local handlers = {
    "configureResidentRescueAndGrave",
    "configureResidentCommunity",
    "configureResidentRural",
    "configureResidentRooms",
    "configureResidentCellarAndStage",
}

local roomNames = {
    garage_rescue_eli_rourke = "garage",
    radio_rescue_nate_duvall = "storage",
    spiffo_dressup_ambush = "livingroom",
    cult_brother_silas = "church",
    wedding_lonnie_tackett = "church",
    sniper_purdy_clan = "gunstore",
    christmas_kris_kimbrough = "toystore",
    watcher_pettigrew_lusk = "livingroom",
    slot_lester_voss = "bar",
    tupelo_boys = "bar",
    rosewood_auxiliary = "kitchen",
    bledsoe_brothers_still = "farmstorage",
    crabtree_sheep_farm = "barn",
    jedediah_cattle_drive = "barn",
    gideon_mister_buttons = "kitchen",
    renfro_rat_king = "butcher",
    tolliver_farm_siege = "barn",
    man_in_the_chair = "livingroom",
    tommy_two_lengths = "stable",
    morton_buster = "theatre",
}

local function coordinates(x, y, z)
    return { x = x, y = y, z = z }
end

local function squareKey(x, y, z)
    return x .. ":" .. y .. ":" .. (z or 0)
end

local function named(self) return self.name end

local function furnishing(name, texture)
    return {
        name = name, texture = { name = texture, getName = named },
        getName = named, getSprite = function(self) return self.texture end,
        getTextureName = function(self) return self.texture.name end,
    }
end

local function opening(class)
    return {
        class = class, north = true, open = false, smashed = false,
        getNorth = function(self) return self.north end,
        IsOpen = function(self) return self.open end,
        isSmashed = function(self) return self.smashed end,
    }
end

local squareMethods = {
    getRoom = function(self) return self.room end,
    getBuilding = function(self) return self.building end,
    getObjects = function(self) return self.objects end,
    getFloor = function(self) return self.floor end,
    getTree = function(self) return self.tree end,
    isCanSee = function(self) return self.visible == true end,
}

local function place(world, x, y, z, name, objects, texture)
    local room = name and world.rooms[name]
    if name and not room then
        room = { name = name, getName = named }
        world.rooms[name] = room
    end
    local square = setmetatable({
        x = x, y = y, z = z, room = room, building = world.building,
        objects = objects or {}, floor = texture and furnishing(texture, texture),
    }, { __index = squareMethods })
    world.map[squareKey(x, y, z)] = square
    if name and z == 0 then
        local interior = world.house.interior
        interior[#interior + 1] = coordinates(x, y, z)
    end
    return square
end

local function neighbors()
    local result = {}
    for index, x in ipairs({ 103, 110, 120, 140, 160, 200 }) do
        result[index] = {
            id = "neighbor-" .. index, name = index ~= 4 and "Neighbor " .. index or nil,
            lifecycle = index == 3 and "destroyed" or "active",
            house = { id = "yard-" .. index, anchor = coordinates(x, 200, 0) },
        }
    end
    return result
end

local function fixture(definition, scenario)
    local id = definition.id
    local name = scenario and scenario.room or roomNames[id] or "bedroom"
    local world = {
        id = id, name = name, map = {}, rooms = {}, building = {}, calls = {},
        neighbors = neighbors(), scenario = scenario or {},
        house = { id = "fixture-house", bounds = {
            x1 = 98, y1 = 198, x2 = id == "bledsoe_brothers_still" and 105 or 109, y2 = 207,
        }, interior = {} },
    }
    world.spawn = coordinates(100, 200, 0)
    place(world, 100, 200, 0, name)
    for _, offset in ipairs({
        { -1, 0 }, { 0, -1 }, { 0, 1 }, { 1, 0 }, { 1, 1 }, { 2, 1 },
        { -1, 1 }, { -1, -1 }, { 2, 0 }, { -2, -1 }, { -2, 0 }, { 2, -1 },
        { 3, 0 }, { 3, 1 },
    }) do
        local x, y = 100 + offset[1], 200 + offset[2]
        place(world, x, y, 0, name)
    end
    world.map[squareKey(99, 201, 0)].objects = {
        furnishing("Bedside cabinet", "furniture_tables"),
        furnishing("Single bed", "furniture_bedding"),
    }
    world.map[squareKey(100, 201, 0)].objects = { furnishing("Stage chair", "seating_01") }
    place(world, 104, 200, 0, "storage").water = true
    place(world, 102, 202, 0, "livingroom", { furnishing("Armchair", "furniture_seating_indoor") })
    place(world, 103, 202, 0, "bedroom")
    local doorPost = { x = 101, y = 200, z = 0, kind = "door", objectIndex = 0 }
    local windowPost = { x = 100, y = 200, z = 0, kind = "window", objectIndex = 0 }
    world.door, world.window = opening("IsoDoor"), opening("IsoWindow")
    world.map[squareKey(101, 200, 0)].objects = { world.door }
    world.map[squareKey(100, 200, 0)].objects = { world.window }
    place(world, 101, 199, 0)
    world.house.openings = { doorPost, windowPost }
    world.house.primaryEntry = doorPost
    world.cellarDoor = opening("IsoDoor")
    place(world, 99, 198, -1, "cellar", { world.cellarDoor })
    place(world, 99, 197, -1)
    for _, x in ipairs({ 97, 98 }) do
        place(world, x, 196, 0, nil, nil, "floors_exterior_natural_01")
    end
    place(world, 98, 195, 0)
    place(world, 106, 200, 0, nil, nil, "blends_street_01")
    place(world, 112, 200, 0, nil, nil, "floors_exterior_street_01")
    place(world, 108, 200, 0, nil, nil, "rail_track")
    place(world, 109, 200, 0)
    place(world, 115, 200, 0).tree = true
    place(world, 116, 200, 0)
    local case = world.scenario
    if case.change then case.change(world) end
    return world
end

local function note(world, name, ...)
    world.calls[#world.calls + 1] = { name, ... }
end

local function posts(x, y, count)
    local result = {}
    for index = 1, count do
        result[index] = coordinates(x + index, y, 0)
    end
    return result
end

local function helperOverrides(active)
    return {
        partyOpening = function(_, spawn, kind)
            local world = active()
            note(world, "partyOpening", kind, spawn)
            if kind == world.scenario.noOpening then return nil end
            if kind == "door" then return world.house.openings[1] end
            if kind == "window" and world.scenario.allowWindow then return world.house.openings[2] end
            return nil
        end,
        livingRoomPackPositions = function(_, _, allowSeen, spawn)
            local world = active()
            note(world, "livingRoomPackPositions", spawn, allowSeen)
            if not world.scenario.noPosts then return posts(201, 220, 3) end
        end,
        cultPositions = function(_, _, allowSeen, spawn, count, room, spacing)
            local world = active()
            note(world, "cultPositions", spawn, count, room or false, spacing or false, allowSeen)
            if not world.scenario.noPosts and count <= (world.scenario.cultMax or 5) then
                return posts(211, 230, count)
            end
        end,
        altarIn = function(_, spawn)
            local world = active()
            note(world, "altarIn", spawn)
            return { x = 201, y = 231, z = 0, objectIndex = 2, kind = "altar" }
        end,
        vestryIn = function(house, building)
            local world = active()
            note(world, "vestryIn", house.id, building == world.building)
            if not world.scenario.noPosts then
                return coordinates(219, 231, 0),
                    { x = 218, y = 230, z = 0, objectIndex = 1, kind = "door" }
            end
        end,
        mailTargetsNear = function(house, building, player)
            local world = active()
            note(world, "mailTargetsNear", house.id, building == world.building, player ~= nil)
            if not world.scenario.noPosts then
                return posts(221, 233, 3), coordinates(228, 233, 0), coordinates(229, 234, 0)
            end
        end,
        duelGroundNear = function(house, building)
            local world = active()
            note(world, "duelGroundNear", house.id, building == world.building)
            if not world.scenario.noPosts then return coordinates(232, 234, 0) end
        end,
        purdyPerches = function(house, building, player, allowSeen)
            local world = active()
            note(world, "purdyPerches", house.id, building == world.building, player ~= nil, allowSeen)
            if not world.scenario.noPosts then return posts(240, 234, 3) end
        end,
        auxiliaryKitchenPositions = function(house, _, allowSeen, spawn)
            local world = active()
            note(world, "auxiliaryKitchenPositions", house.id, spawn, allowSeen)
            if not world.scenario.noPosts then return posts(249, 238, 4) end
        end,
        animalPostsIn = function(_, room, _, allowSeen, count, avoid)
            local world = active()
            note(world, "animalPostsIn", room, count, avoid or false, allowSeen)
            if not world.scenario.noAnimals then return posts(260, 239, count) end
        end,
    }
end

local function call(object, method, ...)
    local callback = object and object[method]
    if type(callback) ~= "function" then return nil, false end
    return callback(object, ...), true
end

local function utility(active)
    return {
        call = call,
        gridSquare = function(x, y, z) return active().map[squareKey(x, y, z)] end,
        position = function(square)
            if square then return square.x, square.y, square.z end
        end,
        isSquareFree = function(square) return square.free ~= false end,
        isClearActorSpawnSquare = function(square) return square.clear ~= false end,
        isSafeSpawnSquare = function(square) return square.safe ~= false end,
        canSee = function(_, square) return square.visible == true end,
        instanceOf = function(value, class) return value.class == class end,
        squareObjects = function(square, visitor, maximum)
            for index = 1, math.min(maximum, #square.objects) do
                if visitor(square.objects[index], index - 1) == false then break end
            end
        end,
        stableHash = function(value)
            local scenario = active().scenario
            if string.find(value, ":cult-count", 1, true)
                or string.find(value, ":deputy-captives", 1, true) then return scenario.odd and 1 or 2 end
            if string.find(value, ":pyro-fuel", 1, true) then return 2 end
            local hash = 0
            for index = 1, #value do hash = (hash * 31 + string.byte(value, index)) % 65521 end
            return hash
        end,
    }
end

local function changeSquare(x, y, z, field, value)
    return function(world)
        world.map[squareKey(x, y, z)][field] = value
    end
end

-- Additional inputs pin variants of the old handler, including partial writes
-- before a rejected placement and the precedence of alternate geometry.
local cases = {
    garage_rescue_eli_rourke = {
        { "open-door", 1, change = function(world) world.door.open = true end },
    },
    radio_rescue_nate_duvall = { { "missing-door", 1, noOpening = "door" } },
    spiffo_dressup_ambush = { { "missing-pack", 1, noPosts = true } },
    pyromaniac_earl_kessler = {
        { "oversized", 1, change = function(world) world.house.bounds.x2 = 250 end },
    },
    voice_actor_vera_quill = {
        { "smashed-bedroom-window", 1, change = function(world) world.window.smashed = true end },
    },
    digger_merle_lusby = {
        { "blocked-grave", 1, change = changeSquare(98, 196, 0, "free", false) },
    },
    cult_brother_silas = {
        { "minimum-party", 2, odd = true },
        { "fallback-to-three", 2, cultMax = 3 },
    },
    wedding_lonnie_tackett = { { "no-vestry", 2, noPosts = true } },
    postman_virgil_toombs = { { "no-mail-route", 2, noPosts = true } },
    duelist_clem_sutter = { { "no-duel-ground", 2, noPosts = true } },
    sniper_purdy_clan = { { "no-perches", 2, noPosts = true } },
    christmas_kris_kimbrough = {
        { "visible-elves-room", 2, change = changeSquare(104, 200, 0, "visible", true) },
    },
    watcher_pettigrew_lusk = {
        { "too-few-neighbors", 2, change = function(world) world.neighbors = {} end },
    },
    slot_lester_voss = {
        { "blocked-outside", 2, change = function(world)
            world.map[squareKey(101, 199, 0)] = nil
        end },
    },
    tupelo_boys = { { "fallback-to-three", 2, cultMax = 3 } },
    rosewood_auxiliary = {
        { "too-small", 2, change = function(world) world.house.bounds.x2 = 105 end },
    },
    bledsoe_brothers_still = { { "no-water", 3, change = changeSquare(104, 200, 0, "water", false) } },
    crabtree_sheep_farm = { { "no-animal-posts", 3, noAnimals = true } },
    jedediah_cattle_drive = { { "no-animal-posts", 3, noAnimals = true } },
    gideon_mister_buttons = { { "no-kitchen-door", 3, noOpening = "door" } },
    renfro_rat_king = { { "room-has-window", 3, allowWindow = true } },
    trestle_goatman = {
        { "woods-instead-of-rail", 3, change = function(world)
            local tile = world.map[squareKey(108, 200, 0)]
            tile.floor, tile.tree = nil, true
        end },
    },
    tolliver_farm_siege = {
        { "too-small", 3, change = function(world) world.house.bounds.x2 = 105 end },
    },
    sleeping_it_off = {
        { "no-bed", 4, change = changeSquare(99, 201, 0, "objects", {}) },
    },
    man_in_the_chair = { { "no-front-door", 4, change = function(world) world.house.primaryEntry = nil end } },
    tommy_two_lengths = { { "no-animal-post", 4, noAnimals = true } },
    gordon_pettibone = { { "unsafe-bunker-exit", 5, change = changeSquare(99, 197, -1, "safe", false) } },
    morton_buster = {
        { "rusty-owns-theatre", 5, rusty = true },
        { "bar-when-rusty-is-seeded", 5, rusty = true, room = "bar" },
        { "theater-alias", 5, room = "theater" },
    },
    werewolf_dalton_reese = { { "no-tree-post", 5, change = changeSquare(115, 200, 0, "tree", nil) } },
}

function R.setup(registry)
    local SC = LivingFellows
    local state = assert(registry.locals.state, "missing Oddballs state capture")
    local previousSeed = state.seeded.ringmaster_rusty_pell
    local previousUtility, previousFactions, previousTopology = SC.GameplayUtil, SC.Factions, SC.Topology
    local world
    local function active() return assert(world, "no active resident setup fixture") end
    local overrides = helperOverrides(active)
    local tools = assert(registry.locals.residentSetupTools, "missing resident setup tools")
    local savedTools = {}
    for name, adapter in pairs(overrides) do
        savedTools[name] = assert(tools[name], "missing resident setup helper " .. name)
        tools[name] = adapter
    end
    local oldOverrides = registry.setLocalOverrides({ partyOpening = overrides.partyOpening })
    SC.GameplayUtil = utility(active)
    SC.Factions = { list = function(includeDestroyed)
        local current = active()
        note(current, "factionList", includeDestroyed)
        return current.neighbors
    end }
    SC.Topology = { squareIsWater = function(square) return square.water == true end }

    local function replay(definition, family, scenario)
        world = fixture(definition, scenario)
        state.seeded.ringmaster_rusty_pell = scenario and scenario.rusty == true or nil
        local name, spawn, house = world.name, world.spawn, world.house
        local site = { kind = "resident", room = name, house = house, anchor = spawn, spawn = spawn }
        local previous = { kind = site.kind, room = name, house = house, anchor = spawn, spawn = spawn }
        local player = { getPlayerNum = function() return 0 end }
        local captivePosts = posts(270, 240, scenario and scenario.captiveCount or 2)
        -- Keep the historical row names. Each case pins the old family
        -- that owned its writes, while the current dispatcher selects the hook.
        local definitionCases = cases[definition.id]
        local formerFamily = definitionCases and handlers[definitionCases[1][2]] or handlers[1]
        local result = false
        if family == formerFamily then
            result = registry.locals.configureResident(
                site, house, spawn, definition, name, player, false, world.building, captivePosts)
        end
        assert(result == nil or result == false or result == site,
            family .. " returned an unknown setup value for " .. definition.id)
        local changes = {}
        for key, value in pairs(site) do
            if value ~= previous[key] then changes[key] = value end
        end
        for key in pairs(previous) do
            if site[key] == nil then changes[key] = "<removed>" end
        end
        local outcome = result == nil and "rejected" or result == false and "other" or "configured"
        registry.emit("setup", definition.id, family, scenario and scenario[1] or "typical",
            outcome, changes, world.calls)
    end

    local called, reason = pcall(function()
        for _, definition in ipairs(registry.definitions) do
            for _, family in ipairs(handlers) do replay(definition, family) end
            if definition.captives then
                replay(definition, handlers[1], { "one-captive-post", captiveCount = 1 })
                replay(definition, handlers[1], { "odd-captive-quota", odd = true })
            end
            for _, scenario in ipairs(cases[definition.id] or {}) do
                replay(definition, handlers[scenario[2]], scenario)
            end
        end
    end)
    registry.setLocalOverrides(oldOverrides)
    for name, original in pairs(savedTools) do tools[name] = original end
    state.seeded.ringmaster_rusty_pell = previousSeed
    SC.GameplayUtil, SC.Factions, SC.Topology = previousUtility, previousFactions, previousTopology
    if not called then error(reason) end
end
