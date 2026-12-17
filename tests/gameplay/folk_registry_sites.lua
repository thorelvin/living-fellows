-- SPDX-License-Identifier: MIT

local R = SC_TEST_FOLK_REGISTRY
local siteHelpers = "siteForResident bedriddenSite smokerSite survivalistSite churchUnderSiege coopIn nearbyTruck "
    .. "otherRoomTile partyOpening rabbitSpawns shopWindowToOutside shopDoorToOutside streetPostsBeyond feudPositions "
    .. "siteForDefenseLeague siteForRadioVan siteForForestSoldier siteForKnight siteForRoyce siteForMose "
    .. "siteForVisitors siteForRivals siteForEbb siteForBigChris siteForRed"

R.capture("isResidentRoom siteForResident ambientSiteFor residentSiteConfigurators")
R.wrap(siteHelpers)

function R.sites(registry)
    local SC = LivingFellows
    local locals = registry.locals
    local origin = { x = 20, y = 40, z = 0 }
    local cell = { x = 21, y = 40, z = 0 }
    local building = {}
    local player = { getPlayerNum = function() return 0 end }
    local requested, trace
    local identities = { [origin] = "sample", [cell] = "captive-cell",
        [building] = "building", [player] = "player" }

    function origin:getBuilding() return building end
    function origin:getRoom() return { getName = function() return requested.room end } end
    function origin:isCanSee() return false end
    function cell:getRoom() return { getName = function() return "cells" end } end
    function cell:isCanSee() return false end

    local function record(name, ...)
        local arguments = {}
        for index = 1, select("#", ...) do
            local value = select(index, ...)
            if type(value) == "table" then
                value = identities[value] or value.id or value.route or "point"
            end
            arguments[index] = value == nil and "nil" or value
        end
        trace[#trace + 1] = { name, arguments }
        return { route = name }
    end

    local overrides = {}
    for name in string.gmatch(siteHelpers, "%S+") do
        overrides[name] = function(...) return record(name, ...) end
    end
    overrides.siteForResident = nil
    overrides.churchUnderSiege = function(...)
        record("churchUnderSiege", ...)
        return not requested.calmChurch
    end
    overrides.coopIn = function(...)
        local coop = record("coopIn", ...)
        if requested.noCoop then return nil end
        coop.x, coop.y, coop.z = origin.x, origin.y, origin.z
        return coop
    end
    overrides.otherRoomTile = function(...)
        local tile = record("otherRoomTile", ...)
        tile.x, tile.y, tile.z = cell.x, cell.y, cell.z
        return tile
    end
    overrides.partyOpening = function(house, spawn, opening)
        local door = record("partyOpening", house, spawn, opening)
        door.route = opening
        return door
    end
    overrides.streetPostsBeyond = function(opening)
        local posts = record("streetPostsBeyond", opening)
        if opening and (not requested.noGlass or opening.route == "shopDoorToOutside") then
            for index = 1, 4 do posts[index] = origin end
        end
        return posts
    end

    local oldUtility, oldFactions = SC.GameplayUtil, SC.Factions
    local oldBitesInfect = SC.OddballBitten.bitesInfect
    local oldOverrides = R.setLocalOverrides(overrides)
    SC.GameplayUtil = {
        call = function(object, method, ...)
            local fn = object and object[method]
            if type(fn) ~= "function" then return nil, false end
            return fn(object, ...), true
        end,
        gridSquare = function(x) return x == origin.x and origin or cell end,
        position = function(square) return square.x, square.y, square.z end,
        canSee = function() return false end,
        isClearActorSpawnSquare = function() return true end,
    }
    SC.Factions = {
        oddballHouseAt = function(square, visitor, allowSeen)
            local house = record("oddballHouseAt", square, visitor, allowSeen)
            if requested.noHouse then return nil end
            house.interior = requested.noCell and { origin } or { origin, cell }
            house.anchor = origin
            house.bounds = { x1 = 20, y1 = 40, x2 = requested.largeRoom and 40 or 24, y2 = 44 }
            return house
        end,
    }
    SC.OddballBitten.bitesInfect = function()
        record("bitesInfect")
        return not requested.harmlessBite
    end

    -- Setup effects have their own rows. Keep them out of site selection
    -- here so this replay can see the routing around their placement work.
    local configurators = locals.residentSiteConfigurators
    local savedConfigurators = {}
    for index, configure in ipairs(configurators) do
        savedConfigurators[index] = configure
        configurators[index] = function() return false end
    end

    local definitionsById, preferredRooms = {}, {}
    for _, definition in ipairs(registry.definitions) do
        definitionsById[definition.id] = definition
        for _, room in ipairs(registry.roomNames) do
            if locals.isResidentRoom(definition.id, room) then
                preferredRooms[definition.id] = room
                break
            end
        end
    end

    local function run(definition, phase, scenario, options)
        requested, trace = options or {}, {}
        if requested.room == nil then requested.room = preferredRooms[definition.id] end
        identities[definition] = definition.id
        local behavior = assert(SC[definition.module], "missing site module " .. definition.module)
        local oldSiteFor, oldAvailable = behavior.siteFor, behavior.available
        if requested.noModuleSite then
            behavior.siteFor = nil
        elseif type(oldSiteFor) == "function" then
            behavior.siteFor = function(...) return record(definition.module .. ".siteFor", ...) end
        end
        if type(oldAvailable) == "function" or requested.unavailable then
            behavior.available = function()
                record(definition.module .. ".available")
                return not requested.unavailable
            end
        end
        local site
        if phase == "ambient" then
            local seen = requested.visited and { [definition.id] = { [building] = true } } or {}
            local ambientBuilding = building
            if requested.noBuilding then ambientBuilding = nil end
            site = locals.ambientSiteFor(origin, player, definition, requested.room, ambientBuilding, seen)
        else
            site = locals.siteForResident(origin, player, definition, requested.room, true)
        end
        behavior.siteFor, behavior.available = oldSiteFor, oldAvailable
        local destination = false
        if site then
            destination = { kind = site.route or site.kind,
                spawn = site.spawn and { site.spawn.x, site.spawn.y, site.spawn.z } }
        end
        registry.emit("site-" .. phase, definition.id, scenario, requested.room or false, destination, trace)
        identities[definition] = nil
    end

    for _, definition in ipairs(registry.definitions) do
        run(definition, "resident", "default")
    end
    run(definitionsById.seer_aunt_velma_crisp, "resident", "large-bedroom", { room = "bedroom", largeRoom = true })
    run(definitionsById.seer_aunt_velma_crisp, "resident", "large-motel-room", { room = "motelroom", largeRoom = true })
    run(definitionsById.preacher_reverend_amos, "resident", "calm-church", { calmChurch = true })
    run(definitionsById.bitten_hershel_combs, "resident", "harmless-bite", { harmlessBite = true })
    run(definitionsById.gunshop_bob_kenley, "resident", "street-door", { noGlass = true })
    run(definitionsById.shotgun_farmer_wendell, "resident", "missing-coop", { noCoop = true })
    run(definitionsById.checkpoint_deputy_rhonda, "resident", "missing-captive-cell", { noCell = true })
    run(definitionsById.milli_tea_and_trouble, "resident", "missing-house", { noHouse = true })
    run(definitionsById.milli_tea_and_trouble, "resident", "missing-module-site", { noModuleSite = true })
    run(definitionsById.milli_tea_and_trouble, "resident", "unavailable", { unavailable = true })

    overrides.siteForResident = function(...) return record("siteForResident", ...) end
    R.setLocalOverrides(overrides)
    for _, definition in ipairs(registry.definitions) do
        run(definition, "ambient", "default")
    end
    run(definitionsById.gunshop_bob_kenley, "ambient", "no-building", { noBuilding = true })
    run(definitionsById.gunshop_bob_kenley, "ambient", "visited-building", { visited = true })
    run(definitionsById.gunshop_bob_kenley, "ambient", "unmatched-room", { room = "kitchen" })

    for index, configure in ipairs(savedConfigurators) do
        configurators[index] = configure
    end
    SC.OddballBitten.bitesInfect = oldBitesInfect
    SC.GameplayUtil, SC.Factions = oldUtility, oldFactions
    R.setLocalOverrides(oldOverrides)
end
