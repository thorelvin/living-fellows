-- SPDX-License-Identifier: MIT

local SC = LivingFellows
if not SC.SaveSections and type(require) == "function" then require "SCSaveSections" end
if not SC.Lifecycle and type(require) == "function" then pcall(require, "SCLifecycle") end
if not SC.SpeechColors then require "SCSpeechColors" end
if not SC.Performance and type(require) == "function" then pcall(require, "SCPerformance") end
if not SC.StableValue and type(require) == "function" then pcall(require, "SCStableValue") end
if not SC.NativeList and type(require) == "function" then pcall(require, "SCNativeList") end
if not SC.Allegiance and type(require) == "function" then pcall(require, "SCAllegiance") end
SC.Factions = SC.Factions or {}

local Factions = SC.Factions
local SCHEMA = 2
local LEGACY_SCHEMA = 1
local MAX_SAVED_GROUPS = 128
-- Two levels below the factions row in SCSaveSections, for groups[id].
local SAVED_GROUP_DEPTH = 31
local groups = {}
local groupOrder = {}
local membersByActorId = {}
local sequence = 0
local lastWorldSpawnDay = -math.huge
local lastProductionCheckDay = -math.huge
local productionHouseSearch = nil
local banditHouseSearch = nil
local lastBanditSpawnDay = -math.huge
local lastBanditCheckDay = -math.huge
local spawnQueue = {}
local spawnTicket = nil
local spawnEntry = nil
local restored = false
local observedContainers = setmetatable({}, { __mode = "k" })
local recentPlayerAttacks = {}
local recentCompanionHits = {}
local PLAYER_CONFLICT_STOP_HEALTH = 25
local hitHookInstalled = false
local swingHookInstalled = false
local deathHookInstalled = false
local fallbackRandomSequence = 0
local backgroundPulse
local pulseRemainingBudget
local function budgetAvailable(remainingBudget)
    return type(remainingBudget) ~= "function" or (tonumber(remainingBudget()) or 0) > 0
end
local function backgroundCount(name)
    if SC.Performance and SC.Performance.count then SC.Performance.count(name) end
end

local lifecycleValues = {
    forming = true, fortifying = true, settled = true,
    alert = true, hostile = true, destroyed = true, dispersed = true, departed = true,
}

function Factions.isActiveGroup(groupOrId)
    local group = type(groupOrId) == "table" and groupOrId or groups[groupOrId]
    return group ~= nil and group.lifecycle ~= "destroyed" and group.lifecycle ~= "dispersed"
        and group.lifecycle ~= "departed"
end

local standingValues = {
    Wary = true, Tolerated = true, Trusted = true, Hostile = true,
}

local archetypeProfiles = {
    barricaded_household = {
        social = true, trade = true, recruitment = true,
        patrol = false, permanentlyHostile = false,
    },
    bandit_camp = {
        social = false, trade = false, recruitment = false,
        patrol = true, permanentlyHostile = true,
    },
    oddball_resident = {
        social = false, trade = false, recruitment = true,
        patrol = false, permanentlyHostile = false,
    },
    oddball_roamer = {
        social = false, trade = false, recruitment = true,
        patrol = false, permanentlyHostile = false,
    },
    oddball_psycho = {
        social = false, trade = false, recruitment = false,
        patrol = false, permanentlyHostile = false,
    },
}

local requestKinds = { "food", "water", "medicine", "tools", "materials", "ammunition" }

local requestDefinitions = {
    food = {
        label = "Food supplies",
        required = { { category = "food", count = 6 } },
        reward = { { type = "Base.Battery", count = 2 }, { type = "Base.Lighter", count = 1 } },
    },
    water = {
        label = "Clean water",
        required = { { category = "water", count = 4 } },
        reward = { { type = "Base.NailsBox", count = 1 } },
    },
    medicine = {
        label = "Medical supplies",
        required = { { type = "Base.Bandage", count = 4 }, { type = "Base.Disinfectant", count = 1 } },
        reward = { { type = "Base.Hammer", count = 1 }, { type = "Base.NailsBox", count = 1 } },
    },
    tools = {
        label = "Tools",
        required = { { type = "Base.Saw", count = 1 }, { type = "Base.Screwdriver", count = 1 } },
        reward = { { type = "Base.CannedSardines", count = 3 } },
    },
    materials = {
        label = "Barricade materials",
        required = { { type = "Base.Plank", count = 4 }, { type = "Base.Nails", count = 8 } },
        reward = { { type = "Base.FirstAidKit", count = 1 } },
    },
    ammunition = {
        label = "Ammunition",
        required = { { type = "Base.Bullets9mmBox", count = 1 } },
        reward = { { type = "Base.CannedCornedBeef", count = 3 }, { type = "Base.WaterBottle", count = 1 } },
    },
}

local roles = { "leader", "watch", "builder" }

-- Grounded names that sound like survivor groups could have coined them in
-- rural Kentucky.  Pairing the pools yields enough unique names for every
-- persistent household allowed by the sandbox settings.
local factionLandmarks = {
    "Ashwood", "Blacktop", "Bluegrass", "Briar", "Cedar", "County Line",
    "Creekside", "Crossroads", "Depot", "Hilltop", "Ironwood", "Lantern",
    "Last Stop", "Old Mill", "Orchard", "Pine Ridge", "Quarry", "Rail Yard",
    "Red Oak", "Riverbend", "Sawmill", "Southbound", "Water Tower", "West Fork",
}

local factionCollectives = {
    "Circle", "Co-op", "Crew", "Guard", "Holdouts", "Household",
    "Neighbors", "Refuge", "Survivors", "Union", "Ward", "Watch",
}

local banditLandmarks = {
    "Ash Creek", "Blacktop", "Briar", "County Line", "Dead End",
    "Ironwood", "Quarry", "Rail Yard", "Red River", "West Fork",
}

local banditCollectives = {
    "Jackals", "Marauders", "Outlaws", "Raiders",
    "Rattlers", "Reavers", "Runners", "Wolves",
}

local streetLookup = {
    api = nil,
    bridge = nil,
    retryAt = 0,
}

local function U()
    return SC.GameplayUtil
end

local function nowMs()
    return U().nowMs()
end

local function worldAgeHours()
    if type(getGameTime) == "function" then
        local ok, gameTime = pcall(getGameTime)
        if ok and gameTime ~= nil then
            local hours, called = U().call(gameTime, "getWorldAgeHours")
            if called and tonumber(hours) then return tonumber(hours) end
        end
    end
    return nowMs() / 3600000
end

local function worldDay()
    return math.floor(worldAgeHours() / 24)
end

local function localPlayer()
    if type(getPlayer) ~= "function" then return nil end
    local ok, value = pcall(getPlayer)
    return ok and value or nil
end

local function random(maximum)
    maximum = math.max(1, math.floor(tonumber(maximum) or 1))
    if type(ZombRand) == "function" then
        local ok, value = pcall(ZombRand, maximum)
        if ok and tonumber(value) then return math.floor(tonumber(value)) end
    end
    fallbackRandomSequence = fallbackRandomSequence + 1
    local clockValue = type(os) == "table" and type(os.clock) == "function"
        and tonumber(os.clock()) or nil
    if clockValue ~= nil then return math.floor((clockValue * 1000000) % maximum) end
    return (fallbackRandomSequence * 1103515245 + 12345) % maximum
end

local function stableCopy(value, depth, budget)
    return SC.StableValue.copyStrict(value, {
        maxDepth = math.max(0, tonumber(depth) or 8),
        maxEntries = type(budget) == "table" and budget.count or 8192,
        path = "$.factions",
    })
end

local function appendBounded(list, value, maximum)
    list[#list + 1] = value
    while #list > maximum do table.remove(list, 1) end
end

local function invoke(object, methodName, ...)
    local value, called, b, c = U().call(object, methodName, ...)
    return called, value, b, c
end

local listSize = SC.NativeList.size
local listGet = SC.NativeList.get

local function trimmed(value)
    return tostring(value or ""):match("^%s*(.-)%s*$") or ""
end

local function isCoordinateFactionName(value)
    if type(value) ~= "string" then return false end
    return value:match("^%s*Household near%s+%-?%d+%.?%d*,%s*%-?%d+%.?%d*%s*$") ~= nil
end

local function occupiedFactionNames(source)
    local occupied = {}
    for _, group in pairs(type(source) == "table" and source or groups) do
        if type(group) == "table" and trimmed(group.name) ~= "" then
            occupied[group.name] = true
        end
    end
    return occupied
end

local function generatedFactionName(group, occupied)
    local anchor = type(group.house) == "table" and group.house.anchor or {}
    local seed = table.concat({
        tostring(group.id or "faction"), tostring(anchor.x or 0),
        tostring(anchor.y or 0), tostring(anchor.z or 0),
    }, ":")
    local landmarks = group.archetype == "bandit_camp" and banditLandmarks or factionLandmarks
    local collectives = group.archetype == "bandit_camp" and banditCollectives or factionCollectives
    local total = #landmarks * #collectives
    local first = U().stableHash(seed .. ":name") % total
    local stride = group.archetype == "bandit_camp" and 37 or 73
    for attempt = 0, total - 1 do
        local pair = (first + attempt * stride) % total
        local landmark = landmarks[(pair % #landmarks) + 1]
        local collective = collectives[(math.floor(pair / #landmarks)
            % #collectives) + 1]
        local candidate = "The " .. landmark .. " " .. collective
        if not occupied[candidate] then return candidate end
    end
    return "The " .. landmarks[(first % #landmarks) + 1] .. " "
        .. collectives[(math.floor(first / #landmarks)
            % #collectives) + 1] .. " " .. tostring(U().stableHash(seed) % 1000)
end

local function archetypeProfile(groupOrArchetype)
    local archetype = type(groupOrArchetype) == "table" and groupOrArchetype.archetype
        or groupOrArchetype
    return archetypeProfiles[archetype] or archetypeProfiles.barricaded_household
end

function Factions.supports(groupOrId, capability)
    local group = type(groupOrId) == "table" and groupOrId or groups[groupOrId]
    if not group or type(capability) ~= "string" then return false end
    -- An authored restriction overrides the archetype, while older stories
    -- without one retain their original recruitment rules.
    if type(group.oddball) == "table"
        and (capability == "recruitment" or capability == "trade")
        and group.oddball[capability] ~= nil then
        return group.oddball[capability] == true
    end
    return archetypeProfile(group)[capability] == true
end

function Factions.archetypeProfile(archetype)
    return stableCopy(archetypeProfile(archetype), 2)
end

local function ensureBanditState(group)
    if type(group) ~= "table" or group.archetype ~= "bandit_camp" then return nil end
    local state = type(group.bandit) == "table" and group.bandit or {}
    group.bandit = state
    state.schema = 1
    if state.threatTier ~= "mixed" and state.threatTier ~= "armed"
        and state.threatTier ~= "melee" then state.threatTier = "melee" end
    state.armed = state.armed == true
    if state.firearmKind ~= "pistol" and state.firearmKind ~= "shotgun" then
        state.firearmKind = nil
    end
    if not state.armed then state.firearmKind, state.firearmMemberKey = nil, nil end
    state.nextPatrolHour = math.max(0, tonumber(state.nextPatrolHour) or worldAgeHours() + 1)
    state.patrolSerial = math.max(0, math.floor(tonumber(state.patrolSerial) or 0))
    if SC.BanditEncounter and type(SC.BanditEncounter.normalize) == "function" then
        SC.BanditEncounter.normalize(group)
    elseif state.engagement ~= "challenging" and state.engagement ~= "attacking" then
        state.engagement = "unaware"
    end
    if state.patrolMemberKey ~= nil then state.patrolMemberKey = tostring(state.patrolMemberKey) end
    -- Pre-schema prototypes stored process-relative millisecond clocks here.
    -- They are deliberately discarded because they are invalid after reload.
    state.attackedAt, state.challengeStartedAt, state.engagedAt = nil, nil, nil
    return state
end

local function ensureFactionIdentity(group, occupied)
    if type(group) ~= "table" then return false end
    occupied = type(occupied) == "table" and occupied or occupiedFactionNames()
    local currentName = trimmed(group.name)
    if currentName == "" or isCoordinateFactionName(currentName) then
        group.name = generatedFactionName(group, occupied)
    else
        group.name = currentName
    end
    occupied[group.name] = true

    if group.location == nil then group.location = {} end
    if type(group.location) == "table" and group.location.coordinates == nil
        and type(group.house) == "table" and type(group.house.anchor) == "table" then
        group.location.coordinates = {
            x = math.floor(tonumber(group.house.anchor.x) or 0),
            y = math.floor(tonumber(group.house.anchor.y) or 0),
            z = math.floor(tonumber(group.house.anchor.z) or 0),
        }
    end
    return true
end

local function streetDataApi(warming)
    local current = nowMs()
    if streetLookup.api ~= nil then return streetLookup.api end
    if current < (tonumber(streetLookup.retryAt) or 0) then return nil end
    -- An optional early lookup must not delay the first real request.
    if not warming then streetLookup.retryAt = current + 10000 end

    local mapApi, mapUI
    local existing = type(_G) == "table" and rawget(_G, "ISWorldMap_instance") or nil
    if existing ~= nil then
        local okay, value = pcall(function() return existing.mapAPI end)
        if okay then mapApi = value end
        mapUI = existing
        if mapApi == nil then
            local javaObject
            okay, javaObject = pcall(function() return existing.javaObject end)
            if okay and javaObject ~= nil then
                mapApi = select(1, U().call(javaObject, "getAPIv3"))
            end
        end
    end

    if mapApi == nil then
        local uiType = type(_G) == "table" and rawget(_G, "UIWorldMap") or nil
        if uiType ~= nil and type(uiType.new) == "function" then
            local owner = {}
            local created, javaObject = pcall(uiType.new, owner)
            if created and javaObject ~= nil then
                mapUI = { owner = owner, javaObject = javaObject }
                mapApi = select(1, U().call(javaObject, "getAPIv3"))
                streetLookup.bridge = mapUI
            end
        end
    end
    if mapApi == nil then return nil end

    local api, apiCalled = U().call(mapApi, "getStreetsAPI")
    if not apiCalled or api == nil then return nil end
    local count, countCalled = U().call(api, "getStreetDataCount")
    if not countCalled or (tonumber(count) or 0) <= 0 then
        local mapUtils = type(_G) == "table" and rawget(_G, "MapUtils") or nil
        if (type(mapUtils) ~= "table" or type(mapUtils.initDefaultStreetData) ~= "function")
            and type(require) == "function" then
            pcall(require, "ISUI/Maps/ISMapDefinitions")
            mapUtils = type(_G) == "table" and rawget(_G, "MapUtils") or nil
        end
        if mapUI ~= nil and type(mapUtils) == "table"
            and type(mapUtils.initDefaultStreetData) == "function" then
            pcall(mapUtils.initDefaultStreetData, mapUI)
            count, countCalled = U().call(api, "getStreetDataCount")
        end
    end
    if not countCalled or (tonumber(count) or 0) <= 0 then return nil end
    streetLookup.api = api
    return api
end

-- The road planner shares the same active, lazily initialized map-street source.
-- It never requires the player to open the world-map panel.
function Factions.streetDataApi(warming)
    return streetDataApi(warming)
end

local function closestPointOnSegment(px, py, x1, y1, x2, y2)
    local dx, dy = x2 - x1, y2 - y1
    local lengthSq = dx * dx + dy * dy
    local factor = 0
    if lengthSq > 0 then
        factor = ((px - x1) * dx + (py - y1) * dy) / lengthSq
        factor = math.max(0, math.min(1, factor))
    end
    local x, y = x1 + factor * dx, y1 + factor * dy
    local offsetX, offsetY = px - x, py - y
    return offsetX * offsetX + offsetY * offsetY, x, y
end

local function streetLowerBoundSq(street, x, y)
    local minX, minXCalled = U().call(street, "getMinX")
    local minY, minYCalled = U().call(street, "getMinY")
    local maxX, maxXCalled = U().call(street, "getMaxX")
    local maxY, maxYCalled = U().call(street, "getMaxY")
    minX, minY, maxX, maxY = tonumber(minX), tonumber(minY), tonumber(maxX), tonumber(maxY)
    if not minXCalled or not minYCalled or not maxXCalled or not maxYCalled
        or minX == nil or minY == nil or maxX == nil or maxY == nil then return nil end
    local dx = x < minX and minX - x or x > maxX and x - maxX or 0
    local dy = y < minY and minY - y or y > maxY and y - maxY or 0
    return dx * dx + dy * dy
end

local function streetName(street)
    local name, called = U().call(street, "getTranslatedText")
    name = called and trimmed(name) or ""
    if name == "" then
        name, called = U().call(street, "getUntranslatedText")
        name = called and trimmed(name) or ""
    end
    return name
end

-- Build 42 exposes the map's street API to Lua but not the street files behind
-- it: every call on one failed, so a lookup ended in coordinates and a logged
-- stack trace. The native bridge walks those files instead. The Lua walk below
-- stays for a build, or a fixture, whose street files Lua can read.
local function nearestStreetFromBridge(api, x, y)
    local bridge = type(_G) == "table" and rawget(_G, "SCBridge") or nil
    if bridge == nil or not SC.Call or type(SC.Call.static) ~= "function" then
        return nil, false
    end
    local maximum = tonumber(SC.Config and U().config("factionStreetMaxDistance")) or 300
    local called, packed = SC.Call.static(bridge, "nearestStreet", api, x, y, maximum)
    if not called then return nil, false end
    if type(packed) ~= "string" then return nil, true end
    local name, distance, streetX, streetY = string.match(packed,
        "^([^\t]+)\t([^\t]+)\t([^\t]+)\t([^\t]+)$")
    name = type(name) == "string" and trimmed(name) or ""
    distance, streetX, streetY = tonumber(distance), tonumber(streetX), tonumber(streetY)
    if name == "" or distance == nil or streetX == nil or streetY == nil
        or distance ~= distance or streetX ~= streetX or streetY ~= streetY then
        return nil, true
    end
    local function tenth(value) return math.floor(value * 10 + 0.5) / 10 end
    return {
        name = string.sub(name, 1, 128),
        distance = tenth(distance), x = tenth(streetX), y = tenth(streetY),
        source = "world_map_streets",
    }, true
end

local function nearestStreetFromApi(api, x, y)
    x, y = tonumber(x), tonumber(y)
    if api == nil or x == nil or y == nil then return nil end
    local bridged, handled = nearestStreetFromBridge(api, x, y)
    if handled then return bridged end
    local dataCount, dataCountCalled = U().call(api, "getStreetDataCount")
    if not dataCountCalled then return nil end
    local bestDistanceSq, bestName, bestX, bestY = math.huge, nil, nil, nil
    for dataIndex = 0, math.min(127, math.max(0, tonumber(dataCount) or 0) - 1) do
        local data, dataCalled = U().call(api, "getStreetDataByIndex", dataIndex)
        local streetCount, streetCountCalled = U().call(data, "getStreetCount")
        if dataCalled and streetCountCalled then
            for streetIndex = 0, math.min(65535,
                math.max(0, tonumber(streetCount) or 0) - 1) do
                local street, streetCalled = U().call(data, "getStreetByIndex", streetIndex)
                local name = streetCalled and streetName(street) or ""
                local lowerBound = name ~= "" and streetLowerBoundSq(street, x, y) or nil
                if name ~= "" and (lowerBound == nil or lowerBound <= bestDistanceSq) then
                    local pointCount, pointsCalled = U().call(street, "getNumPoints")
                    pointCount = pointsCalled and math.min(4096,
                        math.max(0, tonumber(pointCount) or 0)) or 0
                    local previousX, previousY
                    for pointIndex = 0, pointCount - 1 do
                        local pointX, xCalled = U().call(street, "getPointX", pointIndex)
                        local pointY, yCalled = U().call(street, "getPointY", pointIndex)
                        pointX, pointY = tonumber(pointX), tonumber(pointY)
                        if xCalled and yCalled and pointX ~= nil and pointY ~= nil then
                            local distanceSq, closestX, closestY
                            if previousX == nil then
                                local dx, dy = x - pointX, y - pointY
                                distanceSq, closestX, closestY = dx * dx + dy * dy, pointX, pointY
                            else
                                distanceSq, closestX, closestY = closestPointOnSegment(
                                    x, y, previousX, previousY, pointX, pointY)
                            end
                            if distanceSq < bestDistanceSq then
                                bestDistanceSq, bestName = distanceSq, name
                                bestX, bestY = closestX, closestY
                            end
                            previousX, previousY = pointX, pointY
                        end
                    end
                end
            end
        end
    end
    if bestName == nil then return nil end
    local function tenth(value)
        return math.floor(value * 10 + 0.5) / 10
    end
    return {
        name = bestName,
        distance = tenth(math.sqrt(bestDistanceSq)),
        x = tenth(bestX), y = tenth(bestY),
        source = "world_map_streets",
    }
end

local function ensureNearestStreet(group)
    if type(group) ~= "table" then return nil end
    ensureFactionIdentity(group)
    local location = group.location
    if type(location) ~= "table" then return nil end
    if type(location.nearestStreet) == "table" then return location.nearestStreet end
    if location.streetLookupComplete == true then return nil end
    local coordinates = location.coordinates
    if type(coordinates) ~= "table" then return nil end
    local api = streetDataApi()
    if api == nil then return nil end
    location.nearestStreet = nearestStreetFromApi(api, coordinates.x, coordinates.y)
    location.streetLookupComplete = true
    return location.nearestStreet
end

Factions._nearestStreetFromApiForTests = nearestStreetFromApi

local function compassDirection(dx, dy)
    local horizontal = math.abs(dx) >= 0.38 * math.max(0.001, math.abs(dy))
    local vertical = math.abs(dy) >= 0.38 * math.max(0.001, math.abs(dx))
    local northSouth = dy < 0 and "N" or "S"
    local eastWest = dx < 0 and "W" or "E"
    if horizontal and vertical then return northSouth .. eastWest end
    if horizontal then return eastWest end
    return northSouth
end

-- Returns a stable, player-readable location without inventing a house number.
-- Map street data is optional, so coordinates always remain the final fallback.
function Factions.describeLocation(position)
    if type(position) ~= "table" then return nil, "position_unavailable" end
    local x, y, z = tonumber(position.x), tonumber(position.y), tonumber(position.z) or 0
    if x == nil or y == nil then return nil, "position_unavailable" end
    local result = {
        x = math.floor(x), y = math.floor(y), z = math.floor(z),
        coordinates = math.floor(x) .. ", " .. math.floor(y) .. ", " .. math.floor(z),
    }
    local api = streetDataApi()
    local street = api and nearestStreetFromApi(api, x, y) or nil
    if street then
        result.nearestStreet = street
        result.direction = compassDirection(x - street.x, y - street.y)
        result.distance = math.max(0, math.floor((tonumber(street.distance) or 0) + 0.5))
        result.address = "House " .. tostring(result.distance) .. " meters "
            .. result.direction .. " of " .. street.name
    else
        result.address = "House near " .. result.coordinates
    end
    return result
end

local function objectKind(object)
    if object == nil then return nil end
    if type(instanceof) == "function" then
        local ok, result = pcall(instanceof, object, "IsoWindow")
        if ok and result == true then return "window" end
        ok, result = pcall(instanceof, object, "IsoWindowFrame")
        if ok and result == true then return "window" end
        ok, result = pcall(instanceof, object, "IsoDoor")
        if ok and result == true then return "door" end
        ok, result = pcall(instanceof, object, "IsoThumpable")
        if ok and result == true then
            local doorOk, door = invoke(object, "isDoor")
            if doorOk and door == true then return "door" end
            local northOk, northWindow = invoke(object, "isWindowN")
            local westOk, westWindow = invoke(object, "isWindowW")
            if northOk and northWindow == true or westOk and westWindow == true then
                return "window"
            end
        end
    end
    return nil
end

local function buildingAt(square)
    local ok, building = invoke(square, "getBuilding")
    return ok and building or nil
end

local function boundsFor(building)
    if building == nil then return nil end
    local defOk, definition = invoke(building, "getDef")
    local xOk, x, yOk, y, x2Ok, x2, y2Ok, y2 = false, nil, false, nil, false, nil, false, nil
    if defOk and definition then
        xOk, x = invoke(definition, "getX")
        yOk, y = invoke(definition, "getY")
        x2Ok, x2 = invoke(definition, "getX2")
        y2Ok, y2 = invoke(definition, "getY2")
    end
    if not xOk or not yOk or not x2Ok or not y2Ok
        or not tonumber(x) or not tonumber(y) or not tonumber(x2) or not tonumber(y2) then
        x, y, x2, y2 = math.huge, math.huge, -math.huge, -math.huge
        local roomsOk, rooms = invoke(building, "getRooms")
        if (not roomsOk or rooms == nil) and definition ~= nil then
            roomsOk, rooms = invoke(definition, "getRooms")
        end
        if not roomsOk or rooms == nil then return nil end
        for index = 0, listSize(rooms) - 1 do
            local room = listGet(rooms, index)
            local roomDef, roomDefOk = U().call(room, "getRoomDef")
            if not roomDefOk or roomDef == nil then roomDef = room end
            local rxOk, rx = invoke(roomDef, "getX")
            local ryOk, ry = invoke(roomDef, "getY")
            local rx2Ok, rx2 = invoke(roomDef, "getX2")
            local ry2Ok, ry2 = invoke(roomDef, "getY2")
            if rxOk and ryOk and rx2Ok and ry2Ok and tonumber(rx) and tonumber(ry)
                and tonumber(rx2) and tonumber(ry2) then
                x, y = math.min(x, tonumber(rx)), math.min(y, tonumber(ry))
                x2, y2 = math.max(x2, tonumber(rx2)), math.max(y2, tonumber(ry2))
            end
        end
        if x == math.huge then return nil end
    end
    x, y, x2, y2 = math.floor(x), math.floor(y), math.floor(x2), math.floor(y2)
    if x2 < x then x, x2 = x2, x end
    if y2 < y then y, y2 = y2, y end
    if x2 - x > 40 or y2 - y > 40 or x2 == x or y2 == y then return nil end
    return { x1 = x, y1 = y, x2 = x2, y2 = y2, z = 0 }
end

local function sameBuilding(square, building, survey)
    if not square then return false end
    local read, candidate = invoke(square, "getBuilding")
    if survey and not read then survey.incomplete = true end
    return read and candidate == building
end

local function squareSeen(square)
    local ok, seen = invoke(square, "isSeen", 0)
    if ok and seen == true then return true end
    local roomOk, room = invoke(square, "getRoom")
    if roomOk and room then
        local defOk, definition = invoke(room, "getRoomDef")
        if defOk and definition then
            local exploredOk, explored = invoke(definition, "isExplored")
            if exploredOk and explored == true then return true end
        end
    end
    return false
end

local function squareBurned(square)
    local burntOut = IsoFlagType and IsoFlagType.burntOut
    if not burntOut then return false end
    local ok, burned = invoke(square, "has", burntOut)
    return ok and burned == true
end

local function objectIndex(square, object)
    local ok, objects = invoke(square, "getObjects")
    if not ok or objects == nil then return nil end
    for index = 0, listSize(objects) - 1 do
        if listGet(objects, index) == object then return index end
    end
    return nil
end

local function openingExterior(object, square, building, x, y, z)
    -- B42 doors, windows and thumpable openings occupy the north or west edge
    -- of their square. They do not expose an instance getOppositeSquare().
    local northOk, north = invoke(object, "getNorth")
    if not northOk or type(north) ~= "boolean" then return false end
    local opposite = U().gridSquare(x - (north and 0 or 1),
        y - (north and 1 or 0), z)
    if opposite == nil then return false end
    local hereInside = sameBuilding(square, building)
    local thereInside = sameBuilding(opposite, building)
    return hereInside ~= thereInside
end

function Factions.collectionDoor(home)
    local house = home and home.house
    local anchor = house and U().loadedSquare(house.anchor)
    local building = buildingAt(anchor)
    if not building then return nil end
    for _, opening in ipairs(house.openings or {}) do
        if opening.kind == "door" and (opening.z or 0) == 0 then
            local square = U().loadedSquare(opening)
            local ok, objects = invoke(square, "getObjects")
            local object = ok and objects and listGet(objects, opening.objectIndex)
            if objectKind(object) == "door" then
                local north, known = U().call(object, "getNorth")
                if known and type(north) == "boolean" then
                    local other = U().gridSquare(opening.x - (north and 0 or 1),
                        opening.y - (north and 1 or 0), 0)
                    local outside = sameBuilding(square, building) and other or square
                    if other and sameBuilding(square, building) ~= sameBuilding(other, building)
                        and U().call(outside, "isOutside") == true and U().isSquareFree(outside) then
                        local x, y = U().position(outside)
                        if x ~= nil then return { x = math.floor(x), y = math.floor(y), z = 0 } end
                    end
                end
            end
        end
    end
end

local questContainerPreference = {
    crate = 1, counter = 2, cabinet = 2, wardrobe = 3, dresser = 3,
    desk = 4, filingcabinet = 4, metal_shelves = 5, shelves = 5,
}

-- Appliances and bins never hold a bandit stash.
local stashExcludedContainers = {
    stove = true, fridge = true, freezer = true, microwave = true, toaster = true,
    coffeemaker = true, clothingwasher = true, clothingdryer = true, barbecue = true,
    fireplace = true, woodstove = true, bin = true, garbage = true, dumpster = true,
    toilet = true,
}

local function containerType(container)
    local value, called = U().call(container, "getType")
    return called and tostring(value or "") or ""
end

local function sortQuestContainers(choices)
    table.sort(choices, function(left, right)
        if left.preference ~= right.preference then return left.preference < right.preference end
        if left.z ~= right.z then return left.z < right.z end
        if left.x ~= right.x then return left.x < right.x end
        return left.y < right.y
    end)
    local selected = choices[1]
    if selected then selected.preference = nil end
    return selected
end

-- home: a placed Folk's home square. Their house may be seen,
-- upstairs or without an opening the scan can name; the anchor is the home.
local function descriptorFor(building, bounds, allowSeen, collectQuestContainer, stashOnly, home, survey)
    local preview = survey and survey.preview
    local openings, interior, seen, burned = {}, {}, false, false
    local questContainers = {}
    local budget = 0
    local roomGroup
    -- A south or east wall is the north or west edge of the square outside
    -- it, so a shop's street door or window belongs to that outside square.
    -- Scan one row and column past the bounds for openings into the building.
    local function outsideOpenings(square, x, y, z)
        local objectsOk, objects = invoke(square, "getObjects")
        if not objectsOk or objects == nil then return end
        for index = 0, listSize(objects) - 1 do
            local object = listGet(objects, index)
            local kind = objectKind(object)
            if kind and openingExterior(object, square, building, x, y, z) then
                openings[#openings + 1] = { x = x, y = y, z = z,
                    objectIndex = objectIndex(square, object) or index, kind = kind }
            end
        end
    end
    for z = 0, 2 do
        for x = bounds.x1, bounds.x2 + 1 do
            for y = bounds.y1, bounds.y2 + 1 do
                local square = U().gridSquare(x, y, z)
                local inside = square ~= nil and sameBuilding(square, building, survey)
                if survey and z == 0 and not square and x <= bounds.x2 and y <= bounds.y2 then
                    survey.incomplete = true
                end
                if not preview and square ~= nil and not inside then
                    outsideOpenings(square, x, y, z)
                end
                if inside then
                    budget = budget + 1
                    if not preview and roomGroup == nil then
                        local room, roomOk = U().call(square, "getRoom")
                        local name, nameOk = U().call(roomOk and room or nil, "getName")
                        if nameOk and type(name) == "string" and SC.Spawn
                            and type(SC.Spawn.isThemedRoom) == "function"
                            and SC.Spawn.isThemedRoom(name) then
                            roomGroup = name
                        end
                    end
                    if not preview and squareSeen(square) then seen = true end
                    if squareBurned(square) then burned = true end
                    if z == 0 then
                        if survey then survey.ground = true end
                        local safe, reason = U().isSafeSpawnSquare(square)
                        if safe then
                            interior[#interior + 1] = { x = x, y = y, z = z }
                        elseif survey and (reason == "cell_unloaded" or reason == "chunk_unloaded") then
                            survey.incomplete = true
                        end
                    end
                    -- Drafts need the same ground and fire survey, never a stash or openings.
                    local objectsOk, objects
                    if not preview then objectsOk, objects = invoke(square, "getObjects") end
                    if objectsOk and objects ~= nil then
                        for index = 0, listSize(objects) - 1 do
                            local object = listGet(objects, index)
                            local kind = objectKind(object)
                            if kind and openingExterior(object, square, building,
                                x, y, z) then
                                openings[#openings + 1] = {
                                    x = x, y = y, z = z,
                                    objectIndex = objectIndex(square, object) or index,
                                    kind = kind,
                                }
                            end
                            if collectQuestContainer then
                                local container, called = U().call(object, "getContainer")
                                if called and container ~= nil then
                                    local containerKind = string.lower(containerType(container))
                                    if not stashOnly or (not stashExcludedContainers[containerKind]
                                        and index < 64 and x <= bounds.x2 and y <= bounds.y2) then
                                        questContainers[#questContainers + 1] = {
                                            x = x, y = y, z = z,
                                            objectIndex = index, containerType = containerKind,
                                            preference = questContainerPreference[containerKind] or 20,
                                        }
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    if burned then return nil, "house_burned" end
    if not home then
        if not allowSeen and seen then return nil, "house_seen" end
        if #interior == 0 then return nil, "house_has_no_ground_floor" end
        if #openings == 0 then return nil, "house_has_no_exterior_openings" end
    end
    table.sort(openings, function(a, b)
        if a.kind ~= b.kind then return a.kind == "door" end
        if a.x ~= b.x then return a.x < b.x end
        return a.y < b.y
    end)
    table.sort(interior, function(a, b)
        local ac = math.abs(a.x - (bounds.x1 + bounds.x2) / 2)
            + math.abs(a.y - (bounds.y1 + bounds.y2) / 2)
        local bc = math.abs(b.x - (bounds.x1 + bounds.x2) / 2)
            + math.abs(b.y - (bounds.y1 + bounds.y2) / 2)
        return ac < bc
    end)
    local anchor = home or interior[1]
    local descriptor = {
        id = table.concat({ bounds.x1, bounds.y1, bounds.x2, bounds.y2 }, ":"),
        bounds = bounds,
        anchor = { x = anchor.x, y = anchor.y, z = anchor.z },
        interior = interior,
        openings = openings,
        primaryEntry = openings[1],
        squareCount = budget,
        roomGroup = roomGroup,
    }
    if collectQuestContainer then
        descriptor.questContainer = sortQuestContainers(questContainers)
    end
    return descriptor
end

local function distanceSqPosition(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return math.huge end
    local dx, dy = (tonumber(a.x) or 0) - (tonumber(b.x) or 0),
        (tonumber(a.y) or 0) - (tonumber(b.y) or 0)
    return dx * dx + dy * dy
end

-- Debug spawns use a shorter distance. Authored stories and contracts can
-- request zero radius while still respecting another faction's house claim.
local function conflictsWithExisting(house, spacing, archetype, owner)
    local ownBandit = archetype == "bandit_camp"
    local householdSpacing = U().config("factionHouseSpacing")
    local mixedSpacing = U().config("banditHouseSpacing")
    local campSpacing = U().config("factionMinHouseDistance")
    for _, id in ipairs(groupOrder) do
        local group = groups[id]
        if Factions.isActiveGroup(group) and group.house then
            if house.id ~= nil and group.house.id == house.id then
                local addonId = group.addon and group.addon.id or group.oddball and group.oddball.id
                if not owner or not addonId or addonId:match("^([^:]+):") ~= owner then
                    return true, "house_claimed_by_faction"
                end
            end
            local minimum = spacing
            if minimum == nil and not group.oddball then
                local otherBandit = group.archetype == "bandit_camp"
                if ownBandit ~= otherBandit then
                    minimum = mixedSpacing
                else
                    minimum = ownBandit and campSpacing or householdSpacing
                end
            end
            if minimum and minimum > 0
                and distanceSqPosition(group.house.anchor, house.anchor) < minimum * minimum then
                return true, "house_too_close_to_faction"
            end
        end
    end
    return false
end

local function playerBuilding(player)
    local square = U().squareOf(player)
    return buildingAt(square)
end

local function activeCamp()
    if not SC.BaseLife or type(SC.BaseLife.active) ~= "function" then return nil end
    local ok, base = pcall(SC.BaseLife.active)
    if not ok or type(base) ~= "table" then return nil end
    local core = base.core
    if type(core) ~= "table" or not SC.StableValue.isFinite(core.x)
        or not SC.StableValue.isFinite(core.y) then return nil end
    return base, core
end

local function productionCampOrigin(player)
    local _, core = activeCamp()
    if not core or not SC.StableValue.isFinite(core.z or 0) then return nil end
    local px, py = U().position(player)
    if not SC.StableValue.isFinite(px) or not SC.StableValue.isFinite(py) then return nil end
    if distanceSqPosition(core, { x = px, y = py }) <= 150 * 150 then return core end
end

local function overlapsPlayerBase(bounds)
    local base, core = activeCamp()
    if not core then return false end
    local radius = tonumber(base.radius) or U().config("baseDefaultAreaRadius")
    return core.x + radius >= bounds.x1 and core.x - radius <= bounds.x2
        and core.y + radius >= bounds.y1 and core.y - radius <= bounds.y2
end

local function safehouseAt(anchor, bounds)
    local safeHouse = type(_G) == "table" and rawget(_G, "SafeHouse") or nil
    if safeHouse == nil then return false end
    local method = safeHouse.getSafehouseList
    if type(method) ~= "function" then return false end
    local ok, list = pcall(method)
    if not ok or list == nil then return false end
    for index = 0, listSize(list) - 1 do
        local house = listGet(list, index)
        local containsOk, contains = invoke(house, "containsLocation", anchor.x, anchor.y)
        if containsOk and contains == true then return true end
        if bounds then
            local x, y = U().call(house, "getX"), U().call(house, "getY")
            local x2, y2 = U().call(house, "getX2"), U().call(house, "getY2")
            if x and y and x2 and y2 and x <= bounds.x2 and y <= bounds.y2
                and x2 > bounds.x1 and y2 > bounds.y1 then return true end
        end
    end
    return false
end

local function replacementQuestContainer(bounds, expectedBuilding)
    if type(bounds) ~= "table" or expectedBuilding == nil then return nil, nil end
    local choices = {}
    for z = 0, 2 do
        for x = tonumber(bounds.x1) or 0, tonumber(bounds.x2) or -1 do
            for y = tonumber(bounds.y1) or 0, tonumber(bounds.y2) or -1 do
                local square = U().gridSquare(x, y, z)
                if sameBuilding(square, expectedBuilding) then
                    U().squareObjects(square, function(object, index)
                        local container, called = U().call(object, "getContainer")
                        if called and container ~= nil then
                            local kind = string.lower(containerType(container))
                            choices[#choices + 1] = {
                                x = x, y = y, z = z, objectIndex = index,
                                containerType = kind,
                                preference = questContainerPreference[kind] or 20,
                                value = container,
                            }
                        end
                    end, 64)
                end
            end
        end
    end
    local selected = sortQuestContainers(choices)
    if selected == nil then return nil, nil end
    local container = selected.value
    selected.value = nil
    return container, selected
end

function Factions.resolveQuestContainer(locator, bounds, anchor)
    if type(locator) ~= "table" then return nil, "container_locator_unavailable" end
    local square = U().gridSquare(locator.x, locator.y, locator.z or 0)
    if not square then return nil, "container_square_unloaded" end
    local selected
    U().squareObjects(square, function(object, index)
        if selected ~= nil then return end
        local container, called = U().call(object, "getContainer")
        if called and container ~= nil then
            local exactIndex = tonumber(locator.objectIndex)
            local sameType = locator.containerType == nil
                or string.lower(containerType(container)) == string.lower(tostring(locator.containerType))
            if (exactIndex ~= nil and index == exactIndex and sameType)
                or (exactIndex == nil and sameType) then
                selected = container
            end
        end
    end, 64)
    if selected == nil and locator.containerType ~= nil then
        U().squareObjects(square, function(object)
            if selected ~= nil then return end
            local container, called = U().call(object, "getContainer")
            if called and container ~= nil and string.lower(containerType(container))
                == string.lower(tostring(locator.containerType)) then selected = container end
        end, 64)
    end
    if selected ~= nil then return selected, nil, locator end
    local anchorSquare = type(anchor) == "table"
        and U().gridSquare(anchor.x, anchor.y, anchor.z or 0) or nil
    local expectedBuilding = buildingAt(anchorSquare) or buildingAt(square)
    local replacement, replacementLocator = replacementQuestContainer(bounds, expectedBuilding)
    if replacement ~= nil then
        return replacement, "quest_container_relocated", replacementLocator
    end
    return nil, "quest_container_missing"
end

local function candidateAt(square, player, allowSeen, options)
    options = type(options) == "table" and options or {}
    local building = buildingAt(square)
    if building == nil or building == playerBuilding(player) then return nil, "not_a_candidate_house" end
    local bounds = boundsFor(building)
    if bounds == nil then return nil, "house_bounds_unavailable" end
    if overlapsPlayerBase(bounds) then return nil, "player_base_house" end
    -- A building holding a waiting placed Folk's home is theirs.
    if SC.PlacedSites and SC.PlacedSites.reserves(bounds) then return nil, "house_reserved" end
    local houseId = table.concat({ bounds.x1, bounds.y1, bounds.x2, bounds.y2 }, ":")
    if options.excludeHouseIds and options.excludeHouseIds[houseId] then return nil, "house_already_reported" end
    local stashOnly = options.purpose == nil
    local descriptor, reason = descriptorFor(building, bounds, allowSeen,
        options.purpose == "quest" or stashOnly, stashOnly and options.archetype ~= "bandit_camp")
    if descriptor == nil then return nil, reason end
    if safehouseAt(descriptor.anchor) then return nil, "safehouse_reserved" end
    local spacing = options.factionSpacing
    if options.purpose == "quest" or options.purpose == "oddball" then spacing = 0 end
    local blocked, claimReason = conflictsWithExisting(descriptor, spacing, options.archetype)
    if blocked then return nil, claimReason end
    -- A building an add-on is holding shut (lf.places.protect) is theirs.
    if SC.PlaceProtection and SC.PlaceProtection.protects(descriptor.id) then return nil, "house_protected" end
    if options.purpose == "quest" and descriptor.questContainer == nil then
        return nil, "house_has_no_quest_container"
    end
    return descriptor
end

-- Landmark encounters need a real, unvisited building but do not inherit the
-- household spacing rule or require a quest container.
function Factions.oddballHouseAt(square, player, allowSeen)
    return candidateAt(square, player, allowSeen == true, { purpose = "oddball" })
end

-- Placed Folk (SCPlacedSites): the building at the home square as
-- the Folk's house. A seen house, an upper floor and the player's own
-- building are all fine; the player's camp, a safehouse, another group's
-- house and an add-on's protected building are not. Nil without a reason:
-- no building LF can hold (none, or over 41 x 41), so the home is the square.
-- Whether a placed home's house can take its Folk now. It needs only the
-- bounds, id and anchor, so every refusal comes before the house scan (about
-- 8 ms for a two-storey house): a home that waits never reads its house.
function Factions.authoredHouseBlocked(descriptor, owner)
    if overlapsPlayerBase(descriptor.bounds) then return "home_in_camp" end
    if safehouseAt(descriptor.anchor, descriptor.bounds) then return "home_safehouse" end
    if conflictsWithExisting(descriptor, 0, "oddball_resident", owner) then return "home_claimed" end
    if SC.PlaceProtection and SC.PlaceProtection.protects(descriptor.id, owner) then return "home_protected" end
end

function Factions.placedHouseReady(descriptor, owner, manual)
    local bounds = descriptor.bounds
    -- The whole house must be loaded, or its far doors would be missed. The
    -- loaded area is a rectangle of chunks, so four corners settle it.
    for _, corner in ipairs({ { bounds.x1, bounds.y1 }, { bounds.x2 + 1, bounds.y1 },
        { bounds.x1, bounds.y2 + 1 }, { bounds.x2 + 1, bounds.y2 + 1 } }) do
        if U().gridSquare(corner[1], corner[2], 0) == nil then return "home_unloaded" end
    end
    local prepared = SC.PreparedPlaces
    if prepared and prepared.reserves(descriptor.id) then
        if prepared.reserves(descriptor.id, owner) then return "home_claimed" end
        return Factions.authoredHouseBlocked(descriptor, owner)
    end
    if manual then return Factions.authoredHouseBlocked(descriptor, owner) end
    if overlapsPlayerBase(bounds) then return "home_in_camp" end
    if safehouseAt(descriptor.anchor) then return "home_safehouse" end
    if conflictsWithExisting(descriptor, 0, "oddball_resident") then return "home_claimed" end
    if SC.PlaceProtection and SC.PlaceProtection.protects(descriptor.id) then return "home_protected" end
end

function Factions.placedHouseAt(square, home, owner)
    local building = buildingAt(square)
    local bounds = building and boundsFor(building)
    if bounds == nil then return nil end
    local anchor = { x = home.x, y = home.y, z = home.z }
    local refused = Factions.placedHouseReady({ bounds = bounds, anchor = anchor,
        id = table.concat({ bounds.x1, bounds.y1, bounds.x2, bounds.y2 }, ":") }, owner)
    if refused then return nil, refused end
    local descriptor, reason = descriptorFor(building, bounds, true, false, false, anchor)
    if descriptor == nil then return nil, reason == "house_burned" and "home_burned" or tostring(reason) end
    return descriptor
end

-- A placed add-on household's house (SCPlacedSites): the building at the
-- home square, with the same refusals as a placed Folk's, read as LF reads a
-- household's house (ground-floor squares for its people, openings for its
-- barricades, a shelf for its stash). nil, why: no house yet.
function Factions.placedHouseholdAt(square, home, owner, manual, survey)
    local known, building = invoke(square, "getBuilding")
    if survey and not known then return nil, "home_unloaded" end
    local bounds = building and boundsFor(building)
    if bounds == nil then return nil, "home_not_a_house" end
    local anchor = { x = home.x, y = home.y, z = home.z }
    local refused = Factions.placedHouseReady({ bounds = bounds, anchor = anchor,
        id = table.concat({ bounds.x1, bounds.y1, bounds.x2, bounds.y2 }, ":") }, owner, manual)
    if refused then return nil, refused end
    local descriptor, reason = descriptorFor(building, bounds, true, true, true, anchor, survey)
    if descriptor == nil then return nil, reason == "house_burned" and "home_burned" or tostring(reason) end
    if survey and survey.incomplete then return nil, "home_unloaded" end
    if #descriptor.interior == 0 then
        return nil, survey and survey.ground and "home_no_clear_square" or "home_has_no_ground_floor", 0
    end
    return descriptor
end

-- People who live in a house have switched its burglar alarm off. The building
-- is in the map's list before its squares load.
function Factions.quietHome(home)
    local world = type(getWorld) == "function" and getWorld() or nil
    local grid = world and U().call(world, "getMetaGrid") or nil
    local building = grid and U().call(grid, "getBuildingAt", home.x, home.y, home.z or 0) or nil
    if building == nil or U().call(building, "isAlarmed") ~= true then return false end
    return select(2, U().call(building, "setAlarmed", false)) == true
end

-- The same camp and safehouse rules for a home with no building.
function Factions.placedSquareBlocked(home)
    if overlapsPlayerBase({ x1 = home.x, y1 = home.y, x2 = home.x, y2 = home.y }) then return "home_in_camp" end
    if safehouseAt(home) then return "home_safehouse" end
end

local function newHouseSearch(player, options)
    options = type(options) == "table" and options or {}
    if player == nil then return nil, "player_unavailable" end
    local px, py, pz
    if type(options.origin) == "table" then
        px, py, pz = tonumber(options.origin.x), tonumber(options.origin.y),
            tonumber(options.origin.z) or 0
    else
        px, py, pz = U().position(player)
    end
    if px == nil then return nil, "player_position_unavailable" end
    local minimum = tonumber(options.minimumDistance)
        or U().config("factionSpawnMinDistance")
    local maximum = tonumber(options.maximumDistance)
        or U().config("factionSpawnMaxDistance")
    local budget = tonumber(options.sampleBudget)
        or U().config("factionHouseSampleBudget")
    local allowSeen = options.allowSeen == true
    return {
        player = player,
        px = px, py = py, pz = pz or 0,
        minimum = minimum, maximum = maximum, budget = budget,
        allowSeen = allowSeen,
        purpose = options.purpose,
        archetype = options.archetype,
        sourceFactionId = options.sourceFactionId,
        excludeHouseIds = options.excludeHouseIds,
        factionSpacing = tonumber(options.factionSpacing),
        attempt = 1,
        visited = {},
        rejections = {},
        best = nil,
        bestDistance = math.huge,
    }
end

-- The reason most candidate houses were turned down, so a failed search says
-- why (the debug tab shows it) instead of a bare "no valid house".
function Factions.houseSearchFailureReason(job)
    local best, bestCount
    local rejections = type(job) == "table" and type(job.rejections) == "table"
        and job.rejections or {}
    for reason, count in pairs(rejections) do
        if bestCount == nil or count > bestCount
            or (count == bestCount and tostring(reason) < tostring(best)) then
            best, bestCount = reason, count
        end
    end
    if best == nil then return "no_valid_loaded_house" end
    return "no_valid_loaded_house:" .. tostring(best)
end

local function resumeHouseSearch(job, quota, remainingBudget)
    if type(job) ~= "table" then return "failed", nil, "invalid_house_search", 0 end
    job.rejections = type(job.rejections) == "table" and job.rejections or {}
    local function reject(reason)
        reason = tostring(reason or "unknown")
        job.rejections[reason] = (job.rejections[reason] or 0) + 1
    end
    local processed = 0
    quota = math.max(1, math.floor(tonumber(quota) or job.budget or 1))
    while job.attempt <= job.budget and processed < quota do
        if not budgetAvailable(remainingBudget) then break end
        local attempt = job.attempt
        job.attempt = job.attempt + 1
        processed = processed + 1
        local angle = (attempt * 2.399963229728653) + random(1000) / 1000
        local distance = job.minimum
            + ((attempt - 1) % math.max(1, job.maximum - job.minimum + 1))
        local x = math.floor(job.px + math.cos(angle) * distance)
        local y = math.floor(job.py + math.sin(angle) * distance)
        local square = U().gridSquare(x, y, job.pz)
        local building = buildingAt(square)
        if building ~= nil and not job.visited[building] then
            job.visited[building] = true
            local house, rejected = candidateAt(square, job.player, job.allowSeen, job)
            if not house then
                reject(rejected)
            else
                local actual = math.sqrt(distanceSqPosition(
                    house.anchor, { x = job.px, y = job.py }))
                if actual < job.minimum or actual > job.maximum then
                    reject("house_outside_search_ring")
                elseif actual < job.bestDistance then
                    job.best, job.bestDistance = house, actual
                end
            end
        end
    end
    if job.attempt <= job.budget then return "pending", nil, "house_searching", processed end
    if job.best then return "complete", job.best, nil, processed end
    return "failed", nil, Factions.houseSearchFailureReason(job), processed
end

Factions._conflictsWithExistingForTests = conflictsWithExisting
Factions._searchFailureReasonForTests = Factions.houseSearchFailureReason

function Factions.findHouse(player, options)
    local job, reason = newHouseSearch(player, options)
    if not job then return nil, reason end
    local _, house, searchReason = resumeHouseSearch(job, job.budget)
    return house, searchReason
end

function Factions.pollHouseSearch(player, options, job)
    local reason
    if type(job) ~= "table" then
        job, reason = newHouseSearch(player, options)
        if not job then return "failed", nil, reason, nil end
    end
    local requested = math.max(0, job.budget - job.attempt + 1)
    local granted = requested
    if SC.Performance and type(SC.Performance.claimUnits) == "function" then
        granted = SC.Performance.claimUnits("factionSamples", requested, false)
    end
    if granted <= 0 then
        if SC.Performance and type(SC.Performance.markYield) == "function" then
            SC.Performance.markYield("faction.house_search", nil, 0)
        end
        return "pending", nil, "house_search_deferred", job
    end
    local startedAt = nowMs()
    local status, house, searchReason, processed = resumeHouseSearch(job, granted, pulseRemainingBudget)
    if SC.Performance and type(SC.Performance.record) == "function" then
        SC.Performance.record("faction.house_search", nil,
            nowMs() - startedAt, processed or 0, false)
    end
    if status == "pending" and SC.Performance and type(SC.Performance.markYield) == "function" then
        SC.Performance.markYield("faction.house_search", nil, processed or 0)
    end
    return status, house, searchReason, status == "pending" and job or nil
end

local function nextGroupId(archetype)
    sequence = sequence + 1
    local stamp = math.floor(worldAgeHours() * 1000)
    local kind = archetype == "bandit_camp" and "bandit"
        or (type(archetype) == "string" and archetype:match("^oddball_")
            and "oddball") or "household"
    return "faction-" .. kind .. "-" .. tostring(stamp) .. "-" .. tostring(sequence)
end

local function standingForReputation(reputation, permanentHostility)
    if permanentHostility or reputation <= -60 then return "Hostile" end
    if reputation >= 40 then return "Trusted" end
    if reputation >= 0 then return "Tolerated" end
    return "Wary"
end

local function buildJobs(house)
    local jobs = {}
    for index, opening in ipairs(house.openings or {}) do
        local secondaryDoor = opening.kind ~= "door"
            or house.primaryEntry == nil
            or opening.x ~= house.primaryEntry.x or opening.y ~= house.primaryEntry.y
                or opening.objectIndex ~= house.primaryEntry.objectIndex
        if opening.kind == "window" or secondaryDoor then
            jobs[#jobs + 1] = {
                id = house.id .. ":opening:" .. tostring(index) .. ":first",
                kind = "barricade", phase = "first", targetPlanks =
                    U().config("factionBarricadeFirstPassPlanks"),
                target = stableCopy(opening, 2), status = "open", attempts = 0,
            }
        end
    end
    for index, opening in ipairs(house.openings or {}) do
        local secondaryDoor = opening.kind ~= "door"
            or house.primaryEntry == nil
            or opening.x ~= house.primaryEntry.x or opening.y ~= house.primaryEntry.y
                or opening.objectIndex ~= house.primaryEntry.objectIndex
        if opening.kind == "window" or secondaryDoor then
            jobs[#jobs + 1] = {
                id = house.id .. ":opening:" .. tostring(index) .. ":final",
                kind = "barricade", phase = "final", targetPlanks =
                    U().config("factionBarricadeFinalPlanks"),
                target = stableCopy(opening, 2), status = "open", attempts = 0,
            }
        end
    end
    return jobs
end

local function makeRequest(group)
    local kind = group.shortageKind
    if not requestDefinitions[kind] then
        local index = ((sequence + #group.members) % #requestKinds) + 1
        kind = requestKinds[index]
    end
    local definition = requestDefinitions[kind]
    local required = stableCopy(definition.required, 3)
    if kind == "materials" and type(group.materialNeed) == "table" then
        required = {
            { type = "Base.Plank", count = math.max(4,
                math.floor(tonumber(group.materialNeed.planks) or 4)) },
            { type = "Base.Nails", count = math.max(8,
                math.floor(tonumber(group.materialNeed.nails) or 8)) },
        }
    end
    return {
        kind = kind,
        label = definition.label,
        required = required,
        reward = stableCopy(definition.reward, 3),
        status = "available",
        rewardReserved = true,
        createdDay = worldDay(),
    }
end

local function banditTierForDay(day, forced)
    if forced == "armed" then return "armed", true end
    if forced == "melee" then return "melee", false end
    day = math.max(0, math.floor(tonumber(day) or worldDay()))
    if day < 14 then return "melee", false end
    if day < 30 then return "mixed", random(100) < 20 end
    return "armed", random(100) < 40
end

Factions._banditTierForDayForTests = banditTierForDay

local banditMeleeWeapons = {
    "Base.Crowbar", "Base.BaseballBat", "Base.HandAxe", "Base.HuntingKnife",
}

local function addGear(actor, role, group)
    local inventory, inventoryOk = U().call(actor, "getInventory")
    if not inventoryOk or inventory == nil then return false, "inventory_unavailable" end
    local required = {}
    if group and group.archetype == "bandit_camp" then
        local memberIndex = 1
        for index, member in ipairs(group.members or {}) do
            if member.role == role then memberIndex = index break end
        end
        required[#required + 1] = banditMeleeWeapons[
            (U().stableHash(group.id .. ":" .. tostring(memberIndex)) % #banditMeleeWeapons) + 1]
        required[#required + 1] = "Base.WaterBottle"
        required[#required + 1] = "Base.Bandage"
        required[#required + 1] = "Base.CannedSardines"
        if group.bandit and group.bandit.firearmMemberKey
            and group.bandit.firearmMemberKey == "member-" .. tostring(memberIndex) then
            if group.bandit.firearmKind == "shotgun" then
                required[#required + 1] = "Base.DoubleBarrelShotgun"
                for _ = 1, 4 do required[#required + 1] = "Base.ShotgunShells" end
            else
                required[#required + 1] = "Base.Pistol"
                for _ = 1, 15 do required[#required + 1] = "Base.Bullets9mm" end
            end
        end
    else
        required[#required + 1] = "Base.Hammer"
    end
    local materialShortage = type(group) == "table" and group.shortageKind == "materials"
    local planks = materialShortage and 1
        or math.max(4, math.floor(tonumber(group and group.materialsPerMemberPlanks) or 4))
    local nails = materialShortage and 2
        or math.max(8, math.floor(tonumber(group and group.materialsPerMemberNails) or 8))
    if not group or group.archetype ~= "bandit_camp" then
        for _ = 1, planks do required[#required + 1] = "Base.Plank" end
        for _ = 1, nails do required[#required + 1] = "Base.Nails" end
        if role == "watch" then required[#required + 1] = "Base.BaseballBat"
        elseif role == "leader" then required[#required + 1] = "Base.KitchenKnife"
        else required[#required + 1] = "Base.HandAxe" end
        if role == "leader" and group and group.shortageKind == "ammunition" then
            required[#required + 1] = "Base.Pistol"
        end
    end
    -- Build 42's randomized book entries returned nil from
    -- ItemContainer:AddItem in a real sandbox.  A notebook is concrete
    -- literature, needs no OnCreate randomization, and fits a leader's gear.
    if not group or group.archetype ~= "bandit_camp" then
        if role == "leader" then required[#required + 1] = "Base.Notebook" end
        if not group or group.shortageKind ~= "water" then required[#required + 1] = "Base.WaterBottle" end
        if not group or group.shortageKind ~= "food" then required[#required + 1] = "Base.CannedSardines" end
        if not group or group.shortageKind ~= "medicine" then required[#required + 1] = "Base.Bandage" end
    end
    -- A single item type that Build 42 renamed or that a mod removed (seen in a
    -- real save: a literature template would not instantiate) must not abort the whole faction
    -- member's initialization. Add what is available, and record the rest so the
    -- member still spawns instead of the household coming up short.
    local missing
    local function tryAdd(itemType)
        local _, added = invoke(inventory, "AddItem", itemType)
        if added == nil then
            missing = missing or {}
            missing[#missing + 1] = tostring(itemType)
        end
    end
    for _, itemType in ipairs(required) do tryAdd(itemType) end
    if role == "leader" and type(group) == "table" and group.archetype ~= "bandit_camp"
        and type(group.request) == "table" then
        for _, reward in ipairs(group.request.reward or {}) do
            for _ = 1, math.max(0, math.floor(tonumber(reward.count) or 0)) do
                tryAdd(reward.type)
            end
        end
    end
    if missing and SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
        SC.Diagnostics.report("faction", tostring(U().idOf(actor)),
            "faction member gear items unavailable", table.concat(missing, ","))
    end
    return true
end
-- Test seam: a member's gear-add must tolerate an item that cannot instantiate.
Factions._addGearForTests = addGear

local function profileFor(group, member, snapshot)
    local identity = snapshot and snapshot.identity or member.identity
    local profile = {
        id = snapshot and snapshot.id or member.actorId,
        recruited = false,
        restored = snapshot ~= nil,
        identity = stableCopy(identity, 3),
        nickname = snapshot and snapshot.nickname or member.nickname,
        nicknameMeta = snapshot and snapshot.nicknameMeta or member.nicknameMeta,
        speechColorKey = snapshot and snapshot.speechColorKey or member.speechColorKey,
        state = snapshot or {
            order = {
                current = "faction_duty", scavenge = false,
                movementMode = group.archetype == "bandit_camp" and "jog" or "walk",
                combatStance = group.archetype == "bandit_camp" and "aggressive" or "defensive",
                combatDoctrine = group.archetype == "bandit_camp" and "weapons_free"
                    or "close_defense", weaponPriority = "best",
                workMode = "build",
            },
        },
    }
    -- Apply add-on style only when creating an actor. Rehydrated members
    -- already restore their item visuals and keep any later player changes.
    -- Add-on Folk can also start with a background, a relationship and skills.
    local skills
    if not snapshot and group.oddball and SC.AddonFolk then
        profile.clothingStyles = SC.AddonFolk.clothingStyles(group.oddball.id)
        local start = SC.AddonFolk.startingProfile(group.oddball.id)
        if start then
            profile.background = start.background and { profession = start.background } or nil
            local relationship = start.relationship
            if relationship then
                profile.state.personality = { trust = relationship.trust, bond = relationship.bond }
            end
            skills = start.skills
        end
    end
    -- An add-on household member starts as lf.people.spawn would
    -- make them; their kit or weapon replaces LF's role gear (user,
    -- 2026-12-24).
    local setup = not snapshot and group.addon and SC.AddonGroups
        and SC.AddonGroups.memberSetup(group, member) or nil
    if setup then
        local authored = setup.identity
        profile.background = authored.background and { profession = authored.background } or nil
        profile.state.personality = SC.PeopleSetup.startingPersonality(setup)
        profile.dressFromAppearance = setup.appearance.outfit == nil and setup.appearance.clothes ~= nil
    end
    profile.initialize = function(actor, recordInput)
        recordInput.factionId = group.id
        recordInput.factionRole = member.role
        recordInput.factionLeader = member.role == "leader"
        local ownItems = setup and (setup.kit ~= nil or setup.weapon ~= nil)
        if not snapshot and group.oddball == nil and not ownItems then
            local okay, reason = addGear(actor, member.role, group)
            if not okay then return false, reason end
            if SC.HouseholdStash then SC.HouseholdStash.balanceBoards(group, member, actor) end
        end
        if setup then
            -- A value the game refuses on this body (an outfit or hair it
            -- lacks) is reported; the person still appears.
            local okay, field = SC.PeopleSetup.apply(actor, setup, ownItems)
            if not okay and SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
                SC.Diagnostics.report("factions", group.id, "add-on household member setup incomplete",
                    tostring(member.key) .. " " .. tostring(field))
            end
        end
        local data, called = U().call(actor, "getModData")
        if called and type(data) == "table" then
            data.SC_FactionId = group.id
            data.SC_FactionRole = member.role
        end
        if snapshot then
            if not SC.Persistence or type(SC.Persistence.initializeRestoredActor) ~= "function" then
                return false, "resident_snapshot_restore_unavailable"
            end
            local restored, why = SC.Persistence.initializeRestoredActor(actor, recordInput, snapshot)
            -- Families saved before 0.27.533 carry all their planks.
            if restored and SC.HouseholdStash then SC.HouseholdStash.balanceBoards(group, member, actor) end
            return restored, why
        end
        -- After the background's own levels, as lf.people.spawn does.
        if skills and #skills > 0 and not (SC.Persistence and SC.Persistence.applySkills(actor, skills)) then
            return false, "folk_skills_unavailable"
        end
        return true
    end
    return profile
end
-- Test seam: an add-on Folk's first creation carries its background,
-- relationship and skills; a restored member does not.
Factions._profileForTests = profileFor

local function spawnPositionKey(position)
    if type(position) ~= "table" then return nil end
    local x, y, z = tonumber(position.x), tonumber(position.y),
        tonumber(position.z or 0)
    if not x or not y or not z or x ~= x or y ~= y or z ~= z
        or math.abs(x) == math.huge or math.abs(y) == math.huge
        or math.abs(z) == math.huge then return nil end
    return table.concat({ tostring(math.floor(x)), tostring(math.floor(y)),
        tostring(math.floor(z)) }, ":")
end

local function reservedSpawnPositions(group, excludeEntry)
    local reserved = {}
    local function reserveEntry(entry)
        if entry ~= nil and entry ~= excludeEntry and entry.groupId == group.id then
            local key = spawnPositionKey(entry.square)
            if key then reserved[key] = true end
        end
    end
    reserveEntry(spawnEntry)
    for _, entry in ipairs(spawnQueue) do reserveEntry(entry) end
    for _, member in ipairs(group.members or {}) do
        if member.actorId ~= nil and member.away == nil and member.departed ~= true
            and SC.Registry and type(SC.Registry.byId) == "function" then
            local record = SC.Registry.byId(member.actorId)
            local x, y, z
            if record and record.actor then x, y, z = U().position(record.actor) end
            local key = x ~= nil and spawnPositionKey({ x = x, y = y, z = z }) or nil
            if key then reserved[key] = true end
        end
    end
    return reserved
end

-- A visit can be far from its original house. A first walk interrupted by
-- hibernation keeps a wake tile, without turning it into a permanent post.
local function usesActorPosition(group, member)
    local story = group.oddball
    if type(story) ~= "table" or not story.site then return false end
    if story.site.kind == "roamer" or story.movePost then return true end
    if story.site.wake and SC.StableValue.isAddonKind(story.id) then return true end
    local id, control = member and member.actorId, SC.CompanionControl
    if not id then return false end
    if member.hibernated then
        if member.snapshot and member.snapshot.rescueLeg then return true end
    elseif not member.away then
        local current = SC.Registry.byId(id)
        if current and current.rescueLeg then return true end
    end
    if story.addonLeaving == id or control and control.movingPerson and control.movingPerson(id) then return true end
    -- After waking away from home the first walk is over. Do not put the
    -- body straight back to sleep beside the player on the way home.
    if not member.hibernated and SC.StableValue.isAddonKind(story.id) then
        local record = SC.Registry.byId(id)
        return record and record.actor and U().distance(record.actor, group.house.anchor) > U().config("factionWakeDistance")
    end
    return false
end

local function chooseMemberSquare(group, memberIndex, excludeEntry, offset)
    local interior = group and group.house and group.house.interior or {}
    if #interior == 0 then return nil, nil, "house_has_no_safe_spawn_square" end
    local reserved = reservedSpawnPositions(group, excludeEntry)
    local story = type(group.oddball) == "table" and group.oddball or nil
    local member = group.members and group.members[memberIndex]
    if member and member.hibernated and member.snapshot and member.snapshot.rescueLeg
        and (not SC.FolkRescue or not SC.FolkRescue.seeded(group)
            or not SC.FolkRescue.wake(group, member.snapshot)) then
        return nil, nil, "oddball_member_post_unavailable"
    end
    if story and member and member.captive == true then
        local positions = story.site and story.site.captiveSpawns
        local position = type(positions) == "table" and positions[memberIndex - 1] or nil
        local key = spawnPositionKey(position)
        local square = key and not reserved[key]
            and U().gridSquare(position.x, position.y, position.z or 0) or nil
        if square and U().isClearActorSpawnSquare(square) then
            return square, position, "safe"
        end
        -- A prisoner must not respawn loose in another room when the cell is
        -- obstructed or streamed out. Retry at the saved cell later.
        return nil, nil, "captive_cell_unavailable"
    end
    if story and type(story.site) == "table"
        and type(story.site.memberSpawns) == "table"
        and not (member and member.snapshot and member.snapshot.rescueLeg) then
        local position = story.site.memberSpawns[memberIndex]
        local key = spawnPositionKey(position)
        local square = key and not reserved[key]
            and U().gridSquare(position.x, position.y, position.z or 0) or nil
        if square and U().isClearActorSpawnSquare(square) then
            return square, position, "safe"
        end
        -- Members of a staged scene wake at their own saved post. Do not
        -- collapse several cultists or an upstairs sniper onto one tile.
        return nil, nil, "oddball_member_post_unavailable"
    end
    if story and story.site and (story.movePost
        or member and member.hibernated == true and usesActorPosition(group, member)) then
        -- A displaced resident's home remains protected. Wake where the
        -- actor was last seen, not at an unrelated square in the old house.
        local position = member and member.hibernated and story.site.wake or story.movePost
        local key = type(position) == "table" and spawnPositionKey(position) or nil
        local square = key and not reserved[key]
            and U().gridSquare(position.x, position.y, position.z or 0) or nil
        if member and member.snapshot and member.snapshot.rescueLeg then
            if square and SC.Actor.canRestorePatient and SC.Actor.canRestorePatient(square) then
                return square, position, "safe"
            end
            return nil, nil, "oddball_member_post_unavailable"
        end
        if square and U().isClearActorSpawnSquare(square) then
            return square, position, "safe"
        end
        return nil, nil, "roamer_wake_square_unavailable"
    end
    local authoredSpawn = type(group.oddball) == "table"
        and type(group.oddball.site) == "table"
        and type(group.oddball.site.spawn) == "table"
        and group.oddball.site.spawn or nil
    local authoredRoom
    if authoredSpawn then
        local authoredSquare = U().gridSquare(authoredSpawn.x,
            authoredSpawn.y, authoredSpawn.z or 0)
        if not authoredSquare then
            return nil, nil, "oddball_spawn_square_unloaded"
        end
        authoredRoom = select(1, U().call(authoredSquare, "getRoom"))
    end
    if authoredSpawn and (offset or 0) == 0 then
        local position = authoredSpawn
        local key = spawnPositionKey(position)
        local square = key and not reserved[key]
            and U().gridSquare(position.x, position.y, position.z or 0) or nil
        if square and U().isClearActorSpawnSquare(square) then
            return square, position, "safe"
        end
    end
    local start = ((math.max(1, tonumber(memberIndex) or 1) - 1
        + math.max(0, tonumber(offset) or 0)) % #interior) + 1
    for step = 0, #interior - 1 do
        local position = interior[((start + step - 1) % #interior) + 1]
        local key = spawnPositionKey(position)
        if key and not reserved[key] then
            local square = U().gridSquare(position.x, position.y, position.z or 0)
            local safe = U().isClearActorSpawnSquare(square)
            if safe and (not authoredSpawn or authoredRoom ~= nil
                and (position.z or 0) == (authoredSpawn.z or 0)
                and select(1, U().call(square, "getRoom")) == authoredRoom) then
                return square, position, "safe"
            end
        end
    end
    return nil, nil, "no_unique_safe_member_square"
end

Factions._chooseMemberSquareForTests = chooseMemberSquare

-- A Strange Folk story's own answer to a faction question
-- (SC.Oddballs.storyRules(id)[name]), or nil when it has none. A hook that
-- throws counts as no answer, so the faction default applies.
local function storyCallback(story, name)
    local rules = type(story) == "table" and SC.Oddballs
        and type(SC.Oddballs.storyRules) == "function"
        and SC.Oddballs.storyRules(story.id) or nil
    local hook = rules and rules[name]
    return type(hook) == "function" and hook or nil
end

local function storyHook(story, name, ...)
    local hook = storyCallback(story, name)
    if hook then
        local called, result, reason = pcall(hook, ...)
        if called then return result, reason end
    end
    return nil
end

-- An encounter whose authored member has left for good says so
-- (memberDeparted); nothing then spawns that member again.
local function authoredMemberDeparted(group, readOnly)
    local story = group and group.oddball
    return storyHook(story, "memberDeparted", story, readOnly == true) == true
end

local function queueMemberSpawn(group, member, square, snapshot, debugCreated)
    if authoredMemberDeparted(group) then return false, "member_departed" end
    local safe, safeReason = U().isClearActorSpawnSquare(square)
    if not safe then return false, "member_square_" .. tostring(safeReason) end
    local x, y, z = U().position(square)
    if x == nil or y == nil then return false, "member_square_unavailable" end
    local memberIndex = 1
    for index, candidate in ipairs(group.members or {}) do
        if candidate == member or candidate.key == member.key then memberIndex = index break end
    end
    member.spawnQueued = true
    spawnQueue[#spawnQueue + 1] = {
        groupId = group.id,
        memberKey = member.key,
        -- Never retain an IsoGridSquare across streaming or save transitions.
        -- Resolve a fresh native square immediately before beginning the spawn.
        square = { x = math.floor(x), y = math.floor(y), z = math.floor(z or 0) },
        snapshot = snapshot,
        debugCreated = debugCreated == true,
        memberIndex = memberIndex,
        attempts = 0,
    }
    return true, "member_spawn_queued"
end

local function advanceSpawnSquare(entry, group)
    if entry.householdRefugee or entry.collectionHomeId or entry.nightParty then return false end
    local _, position = chooseMemberSquare(group, entry.memberIndex, entry, entry.attempts)
    if position == nil then return false end
    entry.square = { x = position.x, y = position.y, z = position.z or 0 }
    return true
end

local function clearGroupSpawnQueue(group)
    for index = #spawnQueue, 1, -1 do
        if spawnQueue[index].groupId == group.id then table.remove(spawnQueue, index) end
    end
    for _, member in ipairs(group.members or {}) do member.spawnQueued = false end
end

local function rollbackGroupCreation(group)
    clearGroupSpawnQueue(group)
    groups[group.id] = nil
    for index = #groupOrder, 1, -1 do
        if groupOrder[index] == group.id then table.remove(groupOrder, index) break end
    end
    if SC.FactionWorld and type(SC.FactionWorld.onGroupRemoved) == "function" then
        SC.FactionWorld.onGroupRemoved(group.id)
    end
end

local function discardUnspawnedOddball(group, entry, reason)
    if group == nil or type(group.oddball) ~= "table"
        or group.oddball.spawned == true or entry and entry.snapshot ~= nil then
        return false
    end
    rollbackGroupCreation(group)
    if SC.Oddballs and type(SC.Oddballs.spawnFailed) == "function" then
        pcall(SC.Oddballs.spawnFailed, group, reason)
    end
    return true
end

-- A dispersed camp has nothing left to show. Neither does a household that
-- moved away with nobody still on the road and no trade owed on its shelf.
local function reclaimableRecord(group)
    if group.lifecycle == "dispersed" then return true end
    if group.lifecycle ~= "departed" then return false end
    for _, member in ipairs(group.members or {}) do
        if member.householdLeaving or member.spawnQueued or member.waking then return false end
    end
    return not (SC.Trade and type(SC.Trade.hasPendingFaction) == "function"
        and SC.Trade.hasPendingFaction(group.id))
end

-- An add-on household member (lf.groups.define): their authored
-- gender, names and outfit over a generated identity. A member without names
-- gets the game's (and the household's family surname, as LF's own do). The
-- generator knows only the game's surnames, so an add-on's family surname
-- (found live: "Tester") is given after a free draw; never LF's stock
-- placeholder, which dropped the authored names and gender.
local function addonMemberIdentity(setup, options, index)
    local authored, appearance = setup.identity, setup.appearance
    local family = options.surname
    options.gender = authored.gender
    if authored.surname ~= nil then options.surname, options.allowSurnameReuse = nil, false end
    local identity = SC.Spawn.generateIdentity(options)
    if type(identity) ~= "table" and options.surname ~= nil then
        options.surname, options.allowSurnameReuse = nil, false
        identity = SC.Spawn.generateIdentity(options)
        if type(identity) == "table" then identity.surname = family end
    end
    if type(identity) ~= "table" then
        identity = { forename = "Fellow", surname = family or tostring(index), outfit = "Survivalist" }
    end
    identity.gender = authored.gender
    for _, name in ipairs({ "forename", "surname" }) do
        local value = authored[name]
        if type(value) == "table" then
            identity.nameText = identity.nameText or {}
            identity.nameText[name] = value
        end
        if value ~= nil then identity[name] = SC.AddonText.resolve(value, 48) or identity[name] end
    end
    if appearance.outfit ~= nil then
        identity.outfit = appearance.outfit
    elseif appearance.clothes ~= nil then
        identity.outfit = nil
    end
    return identity
end

-- addonSpec: an add-on group's { template, spawns? } (SCAddonGroups;
-- spawns: the placed group's member squares).
local function createGroup(house, size, debugCreated, archetype, loadoutOverride, oddballSpec, addonSpec)
    archetype = archetypeProfiles[archetype] and archetype or "barricaded_household"
    local isOddball = type(oddballSpec) == "table"
    local template = type(addonSpec) == "table" and addonSpec.template or nil
    if template and not SC.AddonGroups.canRecord(template.id) then
        return nil, "faction_save_limit_reached"
    end
    local authored = template ~= nil or isOddball and SC.StableValue.isAddonKind(oddballSpec.state.id)
    -- A yielded production search may have picked a house before another
    -- faction claimed it. Recheck using the same reservations at creation.
    -- A placed household keeps only the claim rule (no spacing).
    if not isOddball and not debugCreated then
        local placedOwner = template and addonSpec.spawns and template.owner or nil
        local blocked, claimReason = conflictsWithExisting(house,
            template and addonSpec.spawns and 0 or nil, archetype, template and template.manual and template.owner)
        if blocked then return nil, claimReason end
        if SC.PreparedPlaces and SC.PreparedPlaces.reserves(house.id, placedOwner) then
            return nil, "house_reserved"
        end
        if SC.AddonGroups and SC.AddonGroups.manualReserves and SC.AddonGroups.manualReserves(house.bounds, placedOwner) then
            return nil, "house_reserved"
        end
    end
    local expiredIndex, expiredId
    if #groupOrder >= MAX_SAVED_GROUPS then
        for index, id in ipairs(groupOrder) do
            if reclaimableRecord(groups[id]) then
                expiredIndex, expiredId = index, id
                break
            end
        end
        if not expiredIndex then return nil, "faction_save_limit_reached" end
    end
    size = isOddball and (oddballSpec.state.captives == true
        and (1 + #oddballSpec.state.site.captiveSpawns)
        or type(oddballSpec.state.site.memberSpawns) == "table"
            and #oddballSpec.state.site.memberSpawns or 1)
        or template and #template.setups
        or math.max(U().config("factionMemberMin"),
        math.min(U().config("factionMemberMax"),
            math.floor(tonumber(size) or 1)))
    local active = SC.Registry and type(SC.Registry.living) == "function"
        and #SC.Registry.living() or 0
    local stored = SC.Vehicle and type(SC.Vehicle.storedCount) == "function"
        and SC.Vehicle.storedCount() or 0
    if active + stored + size > (U().config("maxCompanions")) then
        return nil, "native_actor_capacity_reached"
    end
    local profile = archetypeProfile(archetype)
    -- An add-on household that attacks visitors starts out hostile, not for good.
    local attacks = template ~= nil and template.visitors == "attack"
    local group = {
        id = nextGroupId(archetype), archetype = archetype,
        name = isOddball and oddballSpec.name or template and template.label
            and SC.AddonText.resolve(template.label, 48) or nil,
        lifecycle = "forming", standing = (profile.permanentlyHostile or attacks) and "Hostile" or "Wary",
        reputation = profile.permanentlyHostile and -100 or attacks and -70 or -20,
        -- An add-on author's debug spawn still has to be met (folk.met).
        discovered = debugCreated == true and not authored, debugCreated = debugCreated == true,
        createdDay = worldDay(), lastInteractionDay = worldDay(),
        permanentHostility = profile.permanentlyHostile == true, barterUnlocked = false,
        shortageKind = not isOddball
            and requestKinds[((sequence + size) % #requestKinds) + 1] or nil,
        house = stableCopy(house, 5, { count = 4096 }),
        members = {},
        jobs = archetype == "barricaded_household" and buildJobs(house) or {},
        offenses = {}, history = {},
    }
    if isOddball then
        group.oddball = stableCopy(oddballSpec.state, 6, { count = 256 })
    end
    if template then group.addon = { id = template.id } end
    if archetype == "bandit_camp" then
        local createdHour = worldAgeHours()
        -- An add-on camp whose people bring gear is armed by that gear
        -- (SCAddonGroups.arms, user 2026-12-25); LF then hands nobody a gun.
        local arms = template and template.arms
        local tier, armed = banditTierForDay(group.createdDay, arms and arms.tier or loadoutOverride)
        group.bandit = {
            schema = 1, threatTier = tier, armed = armed == true,
            firearmKind = arms and arms.firearmKind
                or armed and (random(4) == 0 and "shotgun" or "pistol") or nil,
            createdHour = createdHour, nextPatrolHour = createdHour + 1,
            patrolSerial = 0, engagement = "unaware",
        }
        if armed and not arms then group.bandit.firearmMemberKey = "member-1" end
        local questKind = group.house.questContainer and group.house.questContainer.containerType
        if group.house.questContainer and not stashExcludedContainers[questKind or ""] then
            local locator = stableCopy(group.house.questContainer, 3)
            if locator.containerType == "" then locator.containerType = nil end
            group.bandit.stash = { locator = locator }
        end
        ensureBanditState(group)
    end
    ensureFactionIdentity(group)
    if not isOddball then
        local finalJobs = 0
        for _, job in ipairs(group.jobs) do
            if job.phase == "final" then finalJobs = finalJobs + 1 end
        end
        local totalPlanks = finalJobs
            * (U().config("factionBarricadeFinalPlanks"))
        local seededPerMember = group.shortageKind == "materials" and 1
            or math.max(4, math.ceil(totalPlanks / size))
        group.materialsPerMemberPlanks = seededPerMember
        group.materialsPerMemberNails = seededPerMember * 2
        if group.shortageKind == "materials" then
            group.materialNeed = {
                planks = math.max(4, totalPlanks - seededPerMember * size),
                nails = math.max(8, totalPlanks * 2 - seededPerMember * size * 2),
            }
        end
    end
    local familySurname
    local usedFirstNames, usedSurnames, usedOutfits = {}, {}, {}
    for index = 1, size do
        local captive = isOddball and index > 1 and oddballSpec.state.captives == true
        local authoredIdentity = isOddball and not captive
            and (type(oddballSpec.memberIdentities) == "table"
                and oddballSpec.memberIdentities[index]
                or index == 1 and oddballSpec.identity) or nil
        local shareFamilySurname = not isOddball
            and archetype == "barricaded_household" and index > 1
            and random(100) >= 20
        local roomGroup = house.roomGroup
        if captive then roomGroup = nil end
        local generatedOptions = {
            roomGroup = roomGroup,
            surname = shareFamilySurname and familySurname or nil,
            allowSurnameReuse = shareFamilySurname,
            usedFirstNames = usedFirstNames,
            usedSurnames = usedSurnames,
            usedOutfits = usedOutfits,
        }
        local identity = authoredIdentity
            or template and addonMemberIdentity(template.setups[index], generatedOptions, index)
            or SC.Spawn and type(SC.Spawn.generateIdentity) == "function"
                and SC.Spawn.generateIdentity(generatedOptions) or {
                forename = "Fellow", surname = tostring(index), gender = "male", outfit = "Survivalist",
            }
        if not isOddball and archetype == "barricaded_household" and index == 1 then
            familySurname = identity.surname
        end
        if type(identity.forename) == "string" then
            usedFirstNames[identity.forename] = true
        end
        if type(identity.surname) == "string" then
            usedSurnames[identity.surname] = true
        end
        if type(identity.outfit) == "string" then
            usedOutfits[identity.outfit] = true
        end
        group.members[#group.members + 1] = {
            key = "member-" .. tostring(index),
            role = captive and "captive" or isOddball
                and type(oddballSpec.memberRoles) == "table"
                and oddballSpec.memberRoles[index] or roles[index] or "resident",
            captive = captive or nil,
            identity = stableCopy(identity, 3), actorId = nil,
            alive = true, hibernated = false, snapshot = nil,
            addonIndex = template and index or nil,
        }
    end
    if not isOddball then group.request = makeRequest(group) end
    if not isOddball and SC.FactionLife and type(SC.FactionLife.initialize) == "function" then
        SC.FactionLife.initialize(group)
    end
    if not isOddball and SC.FactionContracts
        and type(SC.FactionContracts.initialize) == "function" then
        SC.FactionContracts.initialize(group)
    end
    if SC.FactionRecruitment and type(SC.FactionRecruitment.initialize) == "function" then
        SC.FactionRecruitment.initialize(group)
    end
    groups[group.id] = group
    groupOrder[#groupOrder + 1] = group.id
    if SC.FactionWorld and type(SC.FactionWorld.onGroupAdded) == "function" then
        SC.FactionWorld.onGroupAdded(group)
    end
    for index, member in ipairs(group.members) do
        local square, squareReason
        if isOddball then
            local point = member.captive == true
                and oddballSpec.state.site.captiveSpawns[index - 1]
                or type(oddballSpec.state.site.memberSpawns) == "table"
                    and oddballSpec.state.site.memberSpawns[index]
                or oddballSpec.state.site.spawn
            square = U().gridSquare(point.x, point.y, point.z or 0)
            if square == nil then squareReason = "oddball_spawn_square_unloaded" end
        elseif template and addonSpec.spawns then
            local point = addonSpec.spawns[index]
            square = point and U().gridSquare(point.x, point.y, point.z or 0)
        else
            local _
            square, _, squareReason = chooseMemberSquare(group, index)
        end
        if square == nil then
            rollbackGroupCreation(group)
            return nil, squareReason or "house_member_square_unloaded"
        end
        local queued, queueReason = queueMemberSpawn(group, member, square, nil, debugCreated)
        if not queued then
            rollbackGroupCreation(group)
            return nil, queueReason
        end
    end
    group.lifecycle = archetype == "barricaded_household" and "fortifying" or "settled"
    if archetype == "barricaded_household" and SC.HouseholdStash then
        SC.HouseholdStash.choose(group, group.house.questContainer)
    end
    -- Older undiscovered camps have no actors or visible history. Reclaim
    -- their records only if needed to keep the save document reloadable.
    if expiredIndex then
        groups[expiredId] = nil
        table.remove(groupOrder, expiredIndex)
    end
    if template then SC.AddonGroups.noteCreated(template, group) end
    return group
end

-- An add-on group (SCAddonGroups): LF's own household or bandit camp with
-- the add-on's people. spawns: a placed group's member squares (no spacing
-- rule).
function Factions.createAddonGroup(house, template, spawns)
    if type(house) ~= "table" or type(template) ~= "table" or type(template.setups) ~= "table"
        or (template.archetype ~= "barricaded_household" and template.archetype ~= "bandit_camp") then
        return nil, "invalid_addon_group"
    end
    return createGroup(house, #template.setups, false, template.archetype, nil, nil,
        { template = template, spawns = spawns })
end

local function storyBlocks(name)
    return SC.Scenarios and SC.Scenarios.blocks and SC.Scenarios.blocks(name)
end

-- An add-on can become unavailable while the search yields. Only fall
-- back to LF's own group if the current story still allows it.
local function createRolledGroup(house, count, archetype, addonId, day)
    local addons = SC.AddonGroups
    local template = addonId and addons and addons.template(addonId)
    if template and addons.ready(template, day) then return Factions.createAddonGroup(house, template) end
    local camp = archetype == "bandit_camp"
    if storyBlocks(camp and "bandits" or "households") then
        return nil, camp and "bandit_factions_disabled" or "factions_disabled"
    end
    return createGroup(house, count, false, archetype)
end

function Factions.createOddballGroup(site, definition, debugCreated)
    if type(site) ~= "table" or type(site.house) ~= "table"
        or type(site.spawn) ~= "table" or type(definition) ~= "table"
        or type(definition.id) ~= "string" or type(definition.name) ~= "string"
        or type(definition.identity) ~= "table"
        or (definition.archetype ~= "oddball_resident"
            and definition.archetype ~= "oddball_roamer"
            and definition.archetype ~= "oddball_psycho") then
        return nil, "invalid_oddball_site_or_definition"
    end
    for _, id in ipairs(groupOrder) do
        local existing = groups[id]
        if existing and type(existing.oddball) == "table"
            and existing.oddball.id == definition.id then
            return nil, "oddball_already_created"
        end
    end
    if definition.captives == true then
        if type(site.captiveSpawns) ~= "table" or #site.captiveSpawns < 1
            or #site.captiveSpawns > 2 then
            return nil, "invalid_captive_cells"
        end
        local spawnKey = spawnPositionKey(site.spawn)
        if spawnKey == nil then return nil, "invalid_oddball_spawn_square" end
        local seen = { [spawnKey] = true }
        for _, position in ipairs(site.captiveSpawns) do
            local key = spawnPositionKey(position)
            if key == nil or seen[key] then return nil, "invalid_captive_cells" end
            local square = U().gridSquare(position.x, position.y, position.z or 0)
            if not U().isSafeSpawnSquare(square) then
                return nil, "captive_cell_unavailable"
            end
            seen[key] = true
        end
    end
    if site.memberSpawns ~= nil then
        if definition.captives == true or type(site.memberSpawns) ~= "table"
            or #site.memberSpawns < 2 or #site.memberSpawns > 4
            or #site.memberSpawns < (tonumber(definition.memberCountMin) or 2)
            or #site.memberSpawns > (tonumber(definition.memberCountMax) or 4) then
            return nil, "invalid_oddball_member_posts"
        end
        local seen = {}
        for index, position in ipairs(site.memberSpawns) do
            local key = spawnPositionKey(position)
            local square = key and U().gridSquare(position.x, position.y,
                position.z or 0) or nil
            if key == nil or seen[key] or not U().isSafeSpawnSquare(square)
                or index == 1 and key ~= spawnPositionKey(site.spawn) then
                return nil, "invalid_oddball_member_posts"
            end
            seen[key] = true
        end
    elseif (tonumber(definition.memberCountMin) or 1) > 1 then
        return nil, "oddball_member_posts_required"
    end
    -- What only this encounter's site needs is checked by its module
    -- (SC.Oddballs.storyRules), against the live world, before anything is
    -- created. A check that throws refuses the site.
    local rules = SC.Oddballs and type(SC.Oddballs.storyRules) == "function"
        and SC.Oddballs.storyRules(definition.id) or nil
    if rules and type(rules.acceptSite) == "function" then
        local called, accepted, reason = pcall(rules.acceptSite, site, definition,
            { positionKey = spawnPositionKey })
        if not called then return nil, "oddball_site_check_failed" end
        if accepted ~= true then return nil, reason or "oddball_site_unavailable" end
    end
    local compactHouse = {
        id = site.house.id,
        anchor = stableCopy(site.house.anchor, 2),
        bounds = stableCopy(site.house.bounds, 2),
    }
    local storySite = {
        kind = site.kind, room = site.room,
        anchor = stableCopy(site.anchor or site.spawn, 2),
        spawn = stableCopy(site.spawn, 2),
        captiveSpawns = definition.captives == true
            and stableCopy(site.captiveSpawns, 4, { count = 16 }) or nil,
        memberSpawns = site.memberSpawns
            and stableCopy(site.memberSpawns, 4, { count = 24 }) or nil,
        house = compactHouse,
    }
    -- The encounter's own site fields, as the Strange Folk registry and the
    -- encounter modules declare them (SC.Oddballs.siteFields). An exhausted
    -- copy budget must not quietly erase a required scene target: keep the
    -- failure local to this encounter instead of persisting a scene which
    -- cannot complete its work after the next load.
    local siteFields = SC.Oddballs and type(SC.Oddballs.siteFields) == "function"
        and SC.Oddballs.siteFields() or {}
    for _, entry in ipairs(siteFields) do
        local field = entry.field
        local value = site[field]
        if entry.value == true then
            storySite[field] = value
        elseif value then
            storySite[field] = stableCopy(value, entry.depth,
                entry.count and { count = entry.count } or nil)
        end
        if entry.required == true and value ~= nil and storySite[field] == nil then
            return nil, "oddball_site_copy_failed_" .. field
        end
    end
    if site.memberSpawns ~= nil and storySite.memberSpawns == nil then
        return nil, "oddball_site_copy_failed_memberSpawns"
    end
    return createGroup(site.house, 1, debugCreated == true,
        definition.archetype, nil, {
        name = definition.name,
        identity = definition.identity,
        state = { id = definition.id, stage = "unmet", site = storySite,
            captives = definition.captives == true or nil,
            recruitment = definition.recruitment,
            trade = definition.trade,
            spawned = false },
        memberIdentities = definition.memberIdentities,
        memberRoles = definition.memberRoles,
    })
end

local function hasOpenJobs(group)
    for _, job in ipairs(group.jobs or {}) do
        if job.status ~= "completed" and job.status ~= "cancelled" then return true end
    end
    return false
end

local function beginNextSpawn(player)
    if spawnTicket ~= nil or #spawnQueue == 0 then return false, "spawn_queue_idle" end
    local entry = table.remove(spawnQueue, 1)
    local group = groups[entry.groupId]
    if not Factions.isActiveGroup(group) and not (group and group.departure
        and group.departure.destination and entry.householdRefugee) then return false, "group_unavailable" end
    local member
    for _, candidate in ipairs(group.members or {}) do
        if candidate.key == entry.memberKey then member = candidate break end
    end
    if member == nil or member.alive == false or member.away ~= nil or member.departed == true
        or authoredMemberDeparted(group) then
        if member then member.spawnQueued, member.waking = false, false end
        return false, "member_unavailable"
    end
    local story = group.oddball
    local prepare
    if entry.snapshot == nil and type(story) == "table" and story.spawned ~= true then
        prepare = storyCallback(story, "prepareFirstSpawn")
        if not prepare and SC.Oddballs and SC.Oddballs.approachPreparation then
            prepare = SC.Oddballs.approachPreparation(story.id)
        end
    end
    -- Scenes with first-spawn preparation keep their first authored member in
    -- front even when its tile streams out and other groups get a turn to spawn.
    if prepare and entry.memberIndex ~= 1 then
        spawnQueue[#spawnQueue + 1] = entry
        return false, "waiting_for_first_scene_member"
    end
    local square = entry.square
    if type(square) == "table" and square.x ~= nil then
        square = U().gridSquare(square.x, square.y, square.z or 0)
    end
    if entry.snapshot and entry.snapshot.rescueLeg then
        local wake = story and story.site and story.site.wake
        local index, called = U().call(player, "getPlayerNum")
        if not SC.FolkRescue or not SC.FolkRescue.seeded(group)
            or not SC.FolkRescue.wake(group, entry.snapshot) or member.snapshot ~= entry.snapshot
            or not square or entry.square.x ~= wake.x or entry.square.y ~= wake.y or entry.square.z ~= wake.z
            or not SC.Actor.canRestorePatient or not SC.Actor.canRestorePatient(square)
            or U().canSee(player, square) ~= false
            or not called or not tonumber(index) or U().call(square, "isCanSee", math.floor(index)) ~= false then
            member.spawnQueued, member.waking = false, false
            return false, "oddball_member_post_unavailable"
        end
    end
    if (entry.collectionHomeId and (not SC.FactionCollection
        or not SC.FactionCollection.mayWake(group, member, square, player)))
        or (entry.nightParty and (not SC.BanditRaidParty
            or not SC.BanditRaidParty.mayWake(group, member, square, player))) then
        member.spawnQueued, member.waking = false, false
        return false, "collection_spawn_no_longer_hidden"
    end
    if square == nil then
        if prepare then
            spawnQueue[#spawnQueue + 1] = entry
            return false, "member_square_unloaded"
        end
        -- Streaming is temporary. Release the queue claim so lifecyclePulse can
        -- retry once the household is loaded instead of losing this member.
        member.spawnQueued = false
        member.waking = false
        if discardUnspawnedOddball(group, entry, "member_square_unloaded") then
            return false, "member_square_unloaded"
        end
        if entry.snapshot then
            member.hibernated = true
            member.snapshot = entry.snapshot
        end
        return false, "member_square_unloaded"
    end
    -- Furniture may be moved onto a queued post while the spawn is pending.
    -- Resolve and check the tile again before the native actor is constructed.
    local clear, clearReason = U().isClearActorSpawnSquare(square)
    local ticket, reason
    if clear then
        if prepare and story.sceneSecured ~= true then
            local called, status, detail = pcall(prepare, group, player, square)
            if called and status == "pending" then
                spawnQueue[#spawnQueue + 1] = entry
                return false, detail or "oddball_scene_pending"
            end
            if not called or status ~= "ready" or story.sceneSecured ~= true then
                local failure = called and (detail or "oddball_scene_unavailable") or status
                discardUnspawnedOddball(group, entry, failure)
                return false, failure
            end
        end
        local profile = profileFor(group, member, entry.snapshot)
        ticket, reason = SC.Actor.beginSpawn(square, profile)
    else
        reason = "member_square_" .. tostring(clearReason)
    end
    if ticket == nil then
        member.spawnFailure = tostring(reason)
        -- An obstruction is temporary. Keep the encounter and try a clear
        -- post in its own room; fixed staged posts wait until they clear.
        if clear and discardUnspawnedOddball(group, entry, reason) then
            return false, reason
        end
        entry.attempts = (entry.attempts or 0) + 1
        if entry.attempts < 3 then
            if advanceSpawnSquare(entry, group) then
                spawnQueue[#spawnQueue + 1] = entry
            else
                member.spawnQueued, member.waking = false, false
                member.spawnRetryAt = nowMs() + (group.debugCreated and 5000 or 30000)
            end
        elseif entry.snapshot then
            member.waking, member.spawnQueued = false, false
            member.hibernated, member.snapshot = true, entry.snapshot
            member.spawnRetryAt = nowMs() + (group.debugCreated and 5000 or 30000)
        else
            member.spawnQueued = false
            member.waking = false
            member.actorId = nil
            member.spawnRetryAt = nowMs() + (group.debugCreated and 5000 or 30000)
        end
        if entry.attempts >= 3 and SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
            SC.Diagnostics.report("faction-spawn", group.id,
                "resident spawn deferred without declaring a death", member.spawnFailure)
        end
        return false, reason
    end
    spawnTicket, spawnEntry = ticket, entry
    return true, reason
end

Factions._beginNextSpawnForTests = beginNextSpawn

local function pollSpawn(player)
    local departingGroup = spawnEntry and groups[spawnEntry.groupId]
    local collectionInvalid = spawnEntry and spawnEntry.collectionHomeId
        and (not SC.FactionCollection or not SC.FactionCollection.mayWake(departingGroup,
            Factions.member(departingGroup, spawnEntry.memberKey),
            U().loadedSquare(spawnEntry.square), player, true))
    local nightPartyInvalid = spawnEntry and spawnEntry.nightParty
        and (not SC.BanditRaidParty or not SC.BanditRaidParty.mayWake(departingGroup,
            Factions.member(departingGroup, spawnEntry.memberKey),
            U().loadedSquare(spawnEntry.square), player, true))
    if spawnTicket ~= nil and (collectionInvalid or nightPartyInvalid or authoredMemberDeparted(departingGroup)) then
        local cancelled, reason = SC.Actor.cancelSpawn(spawnTicket)
        if cancelled ~= true then return false, reason or "departed_spawn_cleanup_pending" end
        for _, member in ipairs(departingGroup and departingGroup.members or {}) do
            if member.key == spawnEntry.memberKey then
                member.spawnQueued, member.waking = false, false
                break
            end
        end
        spawnTicket, spawnEntry = nil, nil
        return false, "member_departed"
    end
    if spawnTicket == nil then return beginNextSpawn(player) end
    local actor, reason = SC.Actor.pollSpawn(spawnTicket)
    if actor == nil and reason == "spawn_pending" then return false, reason end
    local entry = spawnEntry
    spawnTicket, spawnEntry = nil, nil
    local group = entry and groups[entry.groupId] or nil
    local member
    if group then
        for _, candidate in ipairs(group.members or {}) do
            if candidate.key == entry.memberKey then member = candidate break end
        end
    end
    if actor == nil then
        if member then member.spawnFailure = tostring(reason) end
        if discardUnspawnedOddball(group, entry, reason) then return false, reason end
        if entry then
            entry.attempts = (entry.attempts or 0) + 1
            if entry.attempts < 3 then
                if advanceSpawnSquare(entry, group) then
                    spawnQueue[#spawnQueue + 1] = entry
                elseif member then
                    member.spawnQueued, member.waking = false, false
                    member.spawnRetryAt = nowMs() + (group and group.debugCreated and 5000 or 30000)
                end
            elseif member then
                member.waking = false
                member.spawnQueued = false
                if entry.snapshot then
                    member.hibernated = true
                    member.snapshot = entry.snapshot
                    member.spawnRetryAt = nowMs() + (group.debugCreated and 5000 or 30000)
                else
                    member.actorId = nil
                    member.spawnRetryAt = nowMs() + (group and group.debugCreated and 5000 or 30000)
                end
                if SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
                    SC.Diagnostics.report("faction-spawn", group and group.id,
                        "resident spawn deferred without declaring a death", member.spawnFailure)
                end
            end
        end
        return false, reason
    end
    local actorId = U().idOf(actor)
    if entry and entry.snapshot and SC.Persistence
        and type(SC.Persistence.finishRestoredActor) == "function" then
        SC.Persistence.finishRestoredActor(actor, entry.snapshot)
    end
    if member then
        member.actorId = actorId
        local record = SC.Registry.byId(actorId)
        -- The body can unload before Runtime's first health pulse (found
        -- live: the player went far within 3 s of a spawn, and every save
        -- then failed on "no stable position"). Record its verified square
        -- now, as a restore does.
        if record and SC.Persistence and type(SC.Persistence.noteStablePosition) == "function" then
            pcall(SC.Persistence.noteStablePosition, record)
        end
        member.speechColorKey = record and record.speechColorKey or member.speechColorKey
        local story = group and group.oddball
        if entry.snapshot and story and story.site and story.site.kind ~= "roamer"
            and story.site.wake and (entry.snapshot.rescueLeg or SC.StableValue.isAddonKind(story.id)) then
            story.site.wake = nil
        end
        member.hibernated = false
        member.waking = false
        member.spawnQueued = false
        member.snapshot = nil
        member.spawnFailure = nil
        member.spawnRetryAt = nil
        membersByActorId[actorId] = { groupId = group.id, member = member }
    end
    if group then
        if group.lifecycle ~= "departed" and not entry.collectionHomeId and not entry.nightParty then
            group.lifecycle = hasOpenJobs(group) and "fortifying" or "settled"
        end
        if type(group.oddball) == "table" then
            group.oddball.spawned = true
            if SC.Oddballs and type(SC.Oddballs.spawned) == "function" then
                local called, ready, setupReason = pcall(SC.Oddballs.spawned,
                    group, actor)
                if not called or ready ~= true then
                    local problem = tostring(called and setupReason or ready)
                    if member then member.spawnFailure = problem end
                    if SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
                        SC.Diagnostics.report("faction-spawn", group.id,
                            "encounter setup deferred", problem)
                    end
                end
            end
        end
        appendBounded(group.history, {
            day = worldDay(), kind = "member_spawned", member = member and member.key,
        }, 256)
    end
    return true, actor
end

local function aliveCount(group)
    local count = 0
    for _, member in ipairs(group.members or {}) do
        if member.alive ~= false and member.away == nil and member.departed ~= true then
            count = count + 1
        end
    end
    return count
end

local function householdLivingCount(group)
    local count = 0
    for _, member in ipairs(group.members or {}) do
        if member.alive ~= false and member.departed ~= true then count = count + 1 end
    end
    return count
end

local function activeCount(group)
    local count = 0
    for _, member in ipairs(group.members or {}) do
        if member.alive ~= false and member.away == nil and member.departed ~= true
            and member.actorId and SC.Registry.byId(member.actorId) then
            count = count + 1
        end
    end
    return count
end

-- Groups counted toward LF's limits for its own random groups: a placed
-- add-on group never counts (user, 2026-12-25).
local function livingGroupCount(archetype, origin)
    local count, addons = 0, SC.AddonGroups
    for _, id in ipairs(groupOrder) do
        local group = groups[id]
        if Factions.isActiveGroup(group) and (archetype == nil or group.archetype == archetype)
            and not (group.addon and addons and addons.isPlaced(group))
            and (not origin or distanceSqPosition(origin, group.house.anchor) <= 300 * 300) then
            count = count + 1
        end
    end
    return count
end

function Factions.count(archetype, origin)
    return livingGroupCount(archetype, origin)
end

local function groupAtPosition(position)
    if type(position) ~= "table" then return nil end
    for _, id in ipairs(groupOrder) do
        local group = groups[id]
        local bounds = Factions.isActiveGroup(group) and group.house and group.house.bounds
        if bounds and position.x >= bounds.x1 and position.x <= bounds.x2
            and position.y >= bounds.y1 and position.y <= bounds.y2
            and (position.z or 0) >= 0 and (position.z or 0) <= 2 then
            return group
        end
    end
    return nil
end

local function containerFingerprint(container)
    local itemsOk, items = invoke(container, "getItems")
    if not itemsOk or items == nil then return nil end
    local result = { total = 0, types = {}, items = {} }
    for index = 0, math.min(listSize(items), 512) - 1 do
        local item = listGet(items, index)
        local typeOk, itemType = invoke(item, "getFullType")
        if typeOk and type(itemType) == "string" then
            result.total = result.total + 1
            result.types[itemType] = (result.types[itemType] or 0) + 1
            result.items[item] = itemType
        end
    end
    return result
end

local function belongsToInventory(container, root, depth)
    if container == root then return true end
    if container == nil or root == nil or (depth or 0) > 5 then return false end
    local itemOk, containingItem = invoke(container, "getContainingItem")
    if not itemOk or containingItem == nil then return false end
    local parentOk, parent = invoke(containingItem, "getContainer")
    if not parentOk or parent == container then return false end
    return belongsToInventory(parent, root, (depth or 0) + 1)
end

function Factions.noteTradedContainerItem(factionId, player, container, item)
    local observation = observedContainers[container]
    local fingerprint = observation and observation.fingerprint
    local itemType = fingerprint and fingerprint.items[item]
    if not itemType or observation.factionId ~= factionId or observation.player ~= player then return end
    fingerprint.items[item] = nil
    fingerprint.total = fingerprint.total - 1
    fingerprint.types[itemType] = (fingerprint.types[itemType] or 1) - 1
    observation.backgroundScan = nil
end

local function addObservedItem(observation, item)
    local fingerprint = observation.fingerprint
    if fingerprint.items[item] ~= nil then return end
    local okay, itemType = invoke(item, "getFullType")
    if not okay or type(itemType) ~= "string" then return end
    fingerprint.items[item] = itemType
    fingerprint.types[itemType] = (fingerprint.types[itemType] or 0) + 1
    fingerprint.total = fingerprint.total + 1
    observation.backgroundScan = nil
end

function Factions.noteTradedContainerDeposit(factionId, player, container, item)
    local observation = observedContainers[container]
    if not observation or not observation.fingerprint or observation.factionId ~= factionId
        or observation.player ~= player then return end
    addObservedItem(observation, item)
end

-- A household restocking its shelf while the player has it open did not take
-- anything. Count each new item as already there, so taking it is noticed
-- like taking anything else on the shelf.
function Factions.noteRestockedItem(factionId, container, item)
    local observation = observedContainers[container]
    if not observation or not observation.fingerprint or observation.factionId ~= factionId then return end
    addObservedItem(observation, item)
end

function Factions.observeContainerOpened(container, player)
    if container == nil then return false, "container_unavailable" end
    local squareOk, square = invoke(container, "getSourceGrid")
    if not squareOk or square == nil then
        local parentOk, parent = invoke(container, "getParent")
        if parentOk and parent then square = U().squareOf(parent) end
    end
    local x, y, z = U().position(square)
    local group = x and groupAtPosition({ x = x, y = y, z = z or 0 }) or nil
    if not group then return false, "container_outside_faction_territory" end
    observedContainers[container] = {
        factionId = group.id, fingerprint = containerFingerprint(container),
        openedAt = nowMs(), player = player,
    }
    return true, group.id
end

local function observeContainerTransfers(current, remainingBudget, cursor)
    if not cursor.containers then
        cursor.containers, cursor.containerIndex = {}, 1
        for container in pairs(observedContainers) do cursor.containers[#cursor.containers + 1] = container end
    end
    while cursor.containerIndex <= #cursor.containers do
        if not budgetAvailable(remainingBudget) then return false, "faction_observations_pending", true end
        local container = cursor.containers[cursor.containerIndex]
        local observation = observedContainers[container]
        if observation == nil then
            cursor.containerIndex = cursor.containerIndex + 1
        elseif current - (observation.openedAt or 0) > 60000 then
            observedContainers[container] = nil
            cursor.containerIndex = cursor.containerIndex + 1
        else
            local scan = observation.backgroundScan
            if not scan then
                scan = { print = { total = 0, types = {}, items = {} }, index = 0 }
                observation.backgroundScan = scan
            end
            scan.authorized = scan.authorized == true or SC.Trade
                and type(SC.Trade.isAuthorizedTransfer) == "function"
                and SC.Trade.isAuthorizedTransfer(observation.factionId) == true
            if scan.length == nil then
                local itemsOk, items = invoke(container, "getItems")
                scan.items, scan.itemsOk = items, itemsOk
                scan.length = itemsOk and items and math.min(listSize(items), 512) or 0
            end
            local itemsOk, items, length = scan.itemsOk, scan.items, scan.length
            while scan.index < length do
                if not budgetAvailable(remainingBudget) then return false, "faction_observations_pending", true end
                local item = listGet(items, scan.index)
                scan.index = scan.index + 1
                local typeOk, itemType = invoke(item, "getFullType")
                if typeOk and type(itemType) == "string" then
                    scan.print.total = scan.print.total + 1
                    scan.print.types[itemType] = (scan.print.types[itemType] or 0) + 1
                    scan.print.items[item] = itemType
                end
                backgroundCount("faction_observation_item")
            end
            local currentPrint = itemsOk and items and scan.print or nil
            local prior = observation.fingerprint
            if currentPrint and prior then
                -- A count decrease only proves that the container changed. It
                -- becomes theft evidence when the exact removed item now lives
                -- in the inventory of the player who opened this container.
                if not scan.priorItems then
                    scan.priorItems, scan.priorIndex, scan.removed = {}, 1, 0
                    for item in pairs(prior.items or {}) do scan.priorItems[#scan.priorItems + 1] = item end
                end
                local inventoryOk, inventory = invoke(observation.player, "getInventory")
                while scan.priorIndex <= #scan.priorItems do
                    if not budgetAvailable(remainingBudget) then return false, "faction_observations_pending", true end
                    local item = scan.priorItems[scan.priorIndex]
                    scan.priorIndex = scan.priorIndex + 1
                    if inventoryOk and inventory and currentPrint.items[item] == nil then
                        local ownerOk, owner = invoke(item, "getContainer")
                        if ownerOk and belongsToInventory(owner, inventory, 0) then scan.removed = scan.removed + 1 end
                    end
                end
                local removed = scan.removed
                local observedGroup = groups[observation.factionId]
                local story = observedGroup and observedGroup.oddball
                -- A story may let the player take freely (takingAllowed), or
                -- answer a theft itself instead of the faction (shoplifted).
                local takingAllowed = storyHook(story, "takingAllowed", story) == true
                if removed > 0 and not takingAllowed and not scan.authorized and not (SC.Trade
                    and type(SC.Trade.isAuthorizedTransfer) == "function"
                    and SC.Trade.isAuthorizedTransfer(observation.factionId)) then
                    local handled = storyHook(story, "shoplifted", observedGroup,
                        observation.player, removed)
                    if handled ~= true then
                        Factions.noteOffense(observation.factionId, "theft", math.min(2, removed))
                    end
                    observation.openedAt = current
                end
                observation.fingerprint = currentPrint
            end
            observation.backgroundScan = nil
            cursor.containerIndex = cursor.containerIndex + 1
            backgroundCount("faction_observation_complete")
        end
    end
    return true
end
-- Test seam: one full pass of the opened-container transfer check alone.
Factions._observeContainerTransfersForTests = function(current)
    return observeContainerTransfers(current, nil, {})
end

local function noteCompanionHit(attacker, target, record)
    if record.recruited ~= true or record.factionId ~= nil
        or not SC.Commands or not SC.Relationship then return false end
    local current = nowMs()
    local prior = recentCompanionHits[record.id]
    if prior and current - prior < 350 then return false end
    recentCompanionHits[record.id] = current
    local state = SC.Commands.peek(target)
    if not state then return false end
    SC.Relationship.initialize(target, state)
    -- A stray swing or shot while the dead (or a hostile) are on the companion
    -- is an accident in a melee, not an attack. It earns a complaint and no
    -- strike, or a crowded fight would turn a loyal follower against the
    -- player. Hits in a quiet moment count, and an open fight keeps counting.
    if state.care.playerHostile ~= true
        and state.care.playerCeasefire ~= true then
        local runtime = type(record.runtime) == "table" and record.runtime or nil
        local snapshot = runtime and (runtime.snapshot
            or (type(runtime.senses) == "table" and runtime.senses.current)) or nil
        if type(snapshot) == "table"
            and ((tonumber(snapshot.threatCount)
                    or (type(snapshot.threats) == "table" and #snapshot.threats) or 0) > 0
                or (tonumber(snapshot.immediateCount) or 0) > 0
                or snapshot.humanThreat ~= nil) then
            if SC.Dialogue and type(SC.Dialogue.say) == "function" then
                SC.Dialogue.say(target, "player_hit.warning")
            end
            return true
        end
    end
    -- Somebody gentle ends a trial run at the first real blow. Once they are
    -- part of the group they bear as much as others do, but then they leave
    -- where others would fight.
    local gentle = SC.FolkIdentity and SC.FolkIdentity.neverHitsBack
        and SC.FolkIdentity.neverHitsBack(state.folk)
    if gentle and SC.FactionRecruitment and SC.Oddballs then
        local origin = SC.FactionRecruitment.originForActor(record.id)
        if origin and origin.status == "trial" then
            return SC.Oddballs.storyAction(origin.factionId, "hurt", attacker, { target = target })
        end
    end
    if type(SC.Relationship.coolPlayerStrikes) == "function" then
        SC.Relationship.coolPlayerStrikes(state)
    end
    state.care.playerStrikeHour = worldAgeHours()
    local hits = (tonumber(state.care.playerStrikes) or 0) + 1
    local kind, topic = "player_hit_warning", "player_hit.warning"
    if state.care.playerCeasefire == true then
        state.care.playerHostile = true
        state.care.playerFightToDeath = true
        kind, topic = "player_hit_after_ceasefire", "player_hit.after_ceasefire"
    elseif hits == 2 then
        kind, topic = "player_hit_angered", "player_hit.angered"
    elseif hits == 3 then
        kind, topic = "player_hit_last_warning", "player_hit.last_warning"
    elseif hits >= 4 then
        if not gentle and U().nativeHealth(attacker) > PLAYER_CONFLICT_STOP_HEALTH then
            state.care.playerHostile = true
            kind, topic = "player_hit_hostile", "player_hit.hostile"
        else
            kind, topic = "player_hit_angered", "player_hit.angered"
        end
    end
    if hits >= 2 then
        -- Keep the player's own setting so it returns when the strikes fade.
        if state.care.followDistanceBeforeStrikes == nil then
            state.care.followDistanceBeforeStrikes = state.followDistance
        end
        state.followDistance = 8
    end
    if hits >= 2 and SC.Medical and type(SC.Medical.peek) == "function"
        and type(SC.Medical.cancel) == "function" then
        local treatment = SC.Medical.peek(target)
        if treatment and treatment.patient == attacker then
            SC.Medical.cancel(target, "player_hit", true)
        end
    end
    SC.Relationship.noteEvent(state, kind, {
        counter = "playerStrikes", trust = hits == 1 and -5 or -12,
        bond = hits == 1 and -2 or -6, stress = hits >= 4 and 20 or 10,
    })
    SC.Commands.persist(target)
    if SC.Dialogue and type(SC.Dialogue.say) == "function" then
        SC.Dialogue.say(target, topic)
    end
    -- It waits for a moment when they can go, and they are gone once out of sight.
    if gentle and hits >= 4 and SC.CompanionLife then SC.CompanionLife.sendAway(record.id, "player_hit") end
    return true
end

function Factions.onWeaponHitCharacter(attacker, target, weapon, damage)
    local currentPlayer = localPlayer()
    local namedAnimal = target and SC.Oddballs
        and type(SC.Oddballs.isProtectedAnimal) == "function"
        and SC.Oddballs.isProtectedAnimal(target) == true
    if namedAnimal then
        local companion = attacker ~= currentPlayer and SC.Registry
            and SC.Registry.byId(U().idOf(attacker)) or nil
        if attacker ~= nil and (attacker == currentPlayer
            or companion and companion.recruited == true) then
            local data = U().modData(target)
            local owner = data and data.lfOddballGroupId
            if owner and SC.Oddballs
                and type(SC.Oddballs.storyAction) == "function" then
                SC.Oddballs.storyAction(owner, "animal_hurt", attacker,
                    { target = target, weapon = weapon, damage = damage })
            end
        end
        -- The owning story receives the strike once. The loose-animal
        -- reaction below is for unowned wildlife, not another resident's pet.
        return
    end
    if attacker and target and SC.Oddballs
        and type(SC.Oddballs.wildAnimalHurt) == "function" then
        local animalType = select(1, U().call(target, "getAnimalType"))
        if animalType ~= nil then
            local companion = attacker ~= currentPlayer and SC.Registry
                and SC.Registry.byId(U().idOf(attacker)) or nil
            if attacker == currentPlayer
                or companion and companion.recruited == true then
                SC.Oddballs.wildAnimalHurt(target, animalType, attacker,
                    { target = target, weapon = weapon, damage = damage })
            end
            if attacker ~= currentPlayer then return end
        end
    end
    if target ~= nil and target == currentPlayer and attacker ~= nil
        and attacker ~= currentPlayer and SC.Oddballs
        and type(SC.Oddballs.groupForActor) == "function"
        and type(SC.Oddballs.storyAction) == "function" then
        local oddball = SC.Oddballs.groupForActor(attacker)
        if oddball then
            SC.Oddballs.storyAction(oddball.id, "hit_player", currentPlayer,
                { attacker = attacker, weapon = weapon, damage = damage })
        end
    end
    -- Another mod's NPC that strikes the party is hostile to it for a while.
    if attacker and target and attacker ~= target and SC.role("addonNpcRecognition")
        and U().isAddonNpc(attacker) then
        SC.role("addonNpcRecognition").noteHit(attacker, target, currentPlayer)
    end
    -- A strike on a robber in an add-on's standoff turns it into a fight.
    if attacker and target and attacker ~= target and SC.AddonStandoff then
        SC.AddonStandoff.noteHit(attacker, target, currentPlayer)
    end
    if attacker and target and attacker ~= target and SC.BanditEncounter then
        local targetId = U().idOf(target)
        local entry = targetId and membersByActorId[targetId]
        local camp = entry and groups[entry.groupId]
        if camp and camp.archetype == "bandit_camp" and Factions.memberIsPresent(entry.member) then
            local attackerId = attacker ~= currentPlayer and U().idOf(attacker) or nil
            local record = attackerId and SC.Registry.byId(attackerId) or nil
            if attacker == currentPlayer or (record and record.recruited == true
                and record.factionId == nil) then
                -- A struck scout or raider answers its own attacker.
                if SC.BanditRaidParty and SC.BanditRaidParty.noteAttack then
                    SC.BanditRaidParty.noteAttack(camp, entry.member, attacker)
                end
                if SC.BanditRaidParty and SC.BanditRaidParty.activeRaider(camp, entry.member) then
                    -- Camp defense still owns credit for a kill. Its scoped
                    -- attackers do not trigger a separate camp-wide offense.
                    recentPlayerAttacks[targetId] = nowMs()
                    return
                end
                SC.BanditEncounter.onHit(camp, attacker, currentPlayer, target)
                if attacker ~= currentPlayer then recentPlayerAttacks[targetId] = nowMs() end
            end
        end
    end
    if attacker == nil or attacker ~= currentPlayer or target == nil then return end
    local id = U().idOf(target)
    local record = id and SC.Registry.byId(id) or nil
    if not record then return end
    if record.recruited == true and record.factionId == nil then
        noteCompanionHit(attacker, target, record)
        return
    end
    local factionId = record.factionId
    if type(factionId) ~= "string" and SC.FactionRecruitment
        and type(SC.FactionRecruitment.originForActor) == "function" then
        local origin = SC.FactionRecruitment.originForActor(id)
        factionId = origin and origin.factionId or nil
    end
    if type(factionId) ~= "string" then return end
    local current = nowMs()
    local group = groups[factionId]

    local prior = recentPlayerAttacks[id]
    recentPlayerAttacks[id] = current
    if prior == nil or current - prior > 3000 then
        local storyHandled = false
        if group and type(group.oddball) == "table" and SC.Oddballs
            and type(SC.Oddballs.storyAction) == "function" then
            storyHandled = SC.Oddballs.storyAction(group.id, "hurt", attacker,
                { target = target, weapon = weapon, damage = damage })
        end
        if storyHandled ~= true then Factions.noteOffense(factionId, "damage", 1) end
    end
end

function Factions.onWeaponSwingHitPoint(attacker, weapon)
    local currentPlayer = localPlayer()
    if attacker == nil or attacker ~= currentPlayer or not SC.Senses
        or type(SC.Senses.hear) ~= "function" then return end
    local x, y, z = U().position(attacker)
    if x == nil then return end
    local ranged, rangedOk = nil, false
    if weapon then ranged, rangedOk = U().call(weapon, "isRanged") end
    local radius = 8
    if rangedOk and ranged == true then
        local nativeRadius, radiusOk = U().call(weapon, "getSoundRadius")
        radius = radiusOk and math.max(12, math.min(100, tonumber(nativeRadius) or 24)) or 24
    end
    SC.Senses.hear(attacker, x, y, z, radius,
        rangedOk and ranged == true and 30 or 8, "player_attack")
end

function Factions.onCharacterDeath(actor)
    if SC.Oddballs and type(SC.Oddballs.onCharacterDeath) == "function" then
        SC.Oddballs.onCharacterDeath(actor)
    end
    local traders = SC.TraderVehicleGuard
    if traders and type(traders.onActorDeath) == "function" then traders.onActorDeath(actor) end
end

function Factions.installHooks()
    if hitHookInstalled then return true end
    if type(Events) ~= "table" or not Events.OnWeaponHitCharacter
        or type(Events.OnWeaponHitCharacter.Add) ~= "function" then
        return false, "OnWeaponHitCharacter event is unavailable"
    end
    if not Events.OnCharacterDeath
        or type(Events.OnCharacterDeath.Add) ~= "function" then
        return false, "OnCharacterDeath event is unavailable"
    end
    local ok, reason = pcall(Events.OnWeaponHitCharacter.Add, Factions.onWeaponHitCharacter)
    if not ok then return false, tostring(reason) end
    local deathOk, deathReason = pcall(Events.OnCharacterDeath.Add,
        Factions.onCharacterDeath)
    if not deathOk then
        pcall(Events.OnWeaponHitCharacter.Remove, Factions.onWeaponHitCharacter)
        return false, tostring(deathReason)
    end
    deathHookInstalled = true
    hitHookInstalled = true
    if Events.OnWeaponSwingHitPoint
        and type(Events.OnWeaponSwingHitPoint.Add) == "function" then
        local swingOk = pcall(Events.OnWeaponSwingHitPoint.Add,
            Factions.onWeaponSwingHitPoint)
        swingHookInstalled = swingOk == true
    end
    return true
end

function Factions.removeHooks()
    if not hitHookInstalled then return true end
    if type(Events) ~= "table" or not Events.OnWeaponHitCharacter
        or type(Events.OnWeaponHitCharacter.Remove) ~= "function" then
        return false, "OnWeaponHitCharacter removal is unavailable"
    end
    if deathHookInstalled and (not Events.OnCharacterDeath
        or type(Events.OnCharacterDeath.Remove) ~= "function") then
        return false, "OnCharacterDeath removal is unavailable"
    end
    if swingHookInstalled then
        if not Events.OnWeaponSwingHitPoint
            or type(Events.OnWeaponSwingHitPoint.Remove) ~= "function" then
            return false, "OnWeaponSwingHitPoint removal is unavailable"
        end
        local swingOk, swingReason = pcall(Events.OnWeaponSwingHitPoint.Remove,
            Factions.onWeaponSwingHitPoint)
        if not swingOk then return false, tostring(swingReason) end
        swingHookInstalled = false
    end
    local ok, reason = pcall(Events.OnWeaponHitCharacter.Remove, Factions.onWeaponHitCharacter)
    if not ok then return false, tostring(reason) end
    if deathHookInstalled then
        local deathOk, deathReason = pcall(Events.OnCharacterDeath.Remove,
            Factions.onCharacterDeath)
        if not deathOk then return false, tostring(deathReason) end
        deathHookInstalled = false
    end
    hitHookInstalled = false
    return true
end

function Factions.hooksInstalled()
    return hitHookInstalled
end

function Factions.isFactionRecord(record)
    return type(record) == "table" and type(record.factionId) == "string"
        and groups[record.factionId] ~= nil
end

-- detached: the subject is a record whose body the registry has let go of,
-- as it does once somebody is dead.
function Factions.affiliation(subject, detached)
    if subject == nil then return nil end
    local record = subject
    if type(subject) ~= "table" or subject.id == nil or subject.actor == nil and detached ~= true then
        local id = U().idOf(subject)
        record = id and SC.Registry.byId(id) or nil
    end
    local factionId = record and record.factionId
    if not factionId and record and record.id then
        local entry = membersByActorId[record.id]
        if entry and not entry.member.hibernated then factionId = entry.groupId end
    end
    local group = factionId and groups[factionId] or nil
    if not group then return nil end
    local entry = record and membersByActorId[record.id]
    return {
        factionId = factionId, group = group, role = record.factionRole,
        member = entry and entry.groupId == factionId and entry.member or nil,
        standing = group.standing, reputation = group.reputation,
    }
end

local function recordForSubject(subject)
    if subject == nil or not SC.Registry or type(SC.Registry.byId) ~= "function" then return nil end
    local id = type(subject) == "table" and subject.id or U().idOf(subject)
    return id and SC.Registry.byId(id) or nil
end

local function isPlayerPartyMember(subject, player)
    if subject == nil then return false end
    if player ~= nil and subject == player then return true end
    local record = recordForSubject(subject)
    return record ~= nil and record.recruited == true and record.factionId == nil
end

local ordinaryAffiliation = Factions.affiliation

local function plainPartyRecord(actor, record)
    if not record or record.actor ~= actor or record.recruited ~= true
        or record.factionId ~= nil then return false end
    -- A Lua record passed directly to affiliation may carry different facts
    -- than its registered actor. Resolve it through the ordinary path.
    if type(actor) == "table" and (actor.actor ~= nil or U().idOf(actor) ~= record.id) then
        return false
    end
    local membership = membersByActorId[record.id]
    return membership == nil or membership.member.hibernated
end

local function plainPartyPair(source, target, player)
    return Factions.affiliation == ordinaryAffiliation
        and source ~= target and source ~= player and target ~= player
        and plainPartyRecord(source, recordForSubject(source))
        and plainPartyRecord(target, recordForSubject(target))
        and not U().isExternalHuman(source) and not U().isExternalHuman(target)
end

function Factions.playerConflictHostile(companion, player, observeOnly)
    if companion == nil or player == nil or companion == player then return false end
    local record = recordForSubject(companion)
    if not record or record.recruited ~= true or record.factionId ~= nil
        or not SC.Commands then return false end
    local readCommands = SC.Commands.peek
    if observeOnly then readCommands = SC.Commands.peekExisting end
    local state = readCommands and readCommands(companion)
    if not state or type(state.care) ~= "table"
        or state.care.playerHostile ~= true then return false end
    if state.care.playerFightToDeath == true
        or U().nativeHealth(player) > PLAYER_CONFLICT_STOP_HEALTH then return true end
    if observeOnly then return false end
    state.care.playerHostile = false
    state.care.playerCeasefire = true
    if SC.Relationship then
        SC.Relationship.noteEvent(state, "player_hit_ceasefire", { stress = -5 })
    end
    SC.Commands.persist(companion)
    U().stop(companion)
    if SC.Dialogue and type(SC.Dialogue.say) == "function" then
        SC.Dialogue.say(companion, "player_hit.ceasefire")
    end
    return false
end

local function allegianceFacts(source, target, player, observeOnly)
    -- SWM owns these people even when another compatibility mod temporarily
    -- annotates their zombie bodies. Never infer hostility from those fields.
    if U().isStayWithMeNpc(source) or U().isStayWithMeNpc(target) then
        return { sourceExists = source ~= nil, targetExists = target ~= nil,
            same = source ~= nil and source == target }
    end
    local sourceParty = isPlayerPartyMember(source, player)
    local targetParty = isPlayerPartyMember(target, player)
    local playerConflictHostile = (source == player and targetParty
        and Factions.playerConflictHostile(target, player, observeOnly))
        or (target == player and sourceParty
            and Factions.playerConflictHostile(source, player, observeOnly)) or false
    local externalHostile = false
    if SC.BanditsAdapter and target ~= nil and U().isBanditsNpc(target) then
        externalHostile = SC.BanditsAdapter.relationship(target, source) == "hostile"
    elseif SC.BanditsAdapter and source ~= nil and U().isBanditsNpc(source) then
        externalHostile = SC.BanditsAdapter.relationship(source, target) == "hostile"
    elseif source ~= nil and target ~= nil and U().isALifeNpc(target) then
        externalHostile = U().isALifeHostileToParty(target, player, source)
    elseif target ~= nil and source ~= nil and U().isALifeNpc(source) then
        externalHostile = U().isALifeHostileToParty(source, player, target)
    elseif target ~= nil and source ~= nil and U().isAddonNpc(target) then
        externalHostile = SC.role("addonNpcRecognition").relationship(target, source, player) == "hostile"
    elseif target ~= nil and source ~= nil and U().isAddonNpc(source) then
        externalHostile = SC.role("addonNpcRecognition").relationship(source, target, player) == "hostile"
    end
    local sourceAffiliation, targetAffiliation = Factions.affiliation(source), Factions.affiliation(target)
    local extortion = SC.FactionExtortion
    local activeRaid = sourceAffiliation and targetAffiliation and extortion and extortion.activeRaid
        and extortion.activeRaid(sourceAffiliation.group, targetAffiliation.group,
            sourceAffiliation.member, targetAffiliation.member) == true or false
    local night = SC.BanditRaidParty
    local sourceRaider = night and sourceAffiliation and night.activeRaider(sourceAffiliation.group, sourceAffiliation.member)
    local targetRaider = night and targetAffiliation and night.activeRaider(targetAffiliation.group, targetAffiliation.member)
    local quietSource = night and sourceAffiliation and targetParty
        and night.quietMember(sourceAffiliation.group, sourceAffiliation.member)
    return {
        sourceExists = source ~= nil,
        targetExists = target ~= nil,
        same = source ~= nil and source == target,
        sourceParty = sourceParty,
        targetParty = targetParty,
        externalHostile = externalHostile,
        playerConflictHostile = playerConflictHostile,
        sourceAffiliation = sourceAffiliation, targetAffiliation = targetAffiliation,
        activeRaid = activeRaid,
        playerCampRaid = sourceRaider and targetParty or targetRaider and sourceParty or false,
        quietBandit = quietSource == true,
        -- An add-on's standoff: the phase holding each side.
        sourceStandoff = SC.AddonStandoff and SC.AddonStandoff.phaseOf(source) or nil,
        targetStandoff = SC.AddonStandoff and SC.AddonStandoff.phaseOf(target) or nil,
    }
end

function Factions.isHostileBetween(source, target, player)
    player = player or localPlayer()
    return SC.Allegiance.isHostile(allegianceFacts(source, target, player))
end
local ordinaryHostilityCheck = Factions.isHostileBetween

-- One relationship contract feeds perception, support, rescue and line-of-fire
-- policy. "Neutral" deliberately does not mean combat cooperation: a tolerated
-- household may be protected from a careless shot without contributing morale,
-- formation support, or medical obligations.
function Factions.relationshipBetween(source, target, player)
    player = player or localPlayer()
    if plainPartyPair(source, target, player) then return "party_ally" end
    return SC.Allegiance.relationship(allegianceFacts(source, target, player))
end

local ordinaryRelationship = Factions.relationshipBetween

-- The observer proof lives only for a read-only roster pass. Recheck the
-- public providers and the target's exact registration on each comparison.
function Factions.preparePartyAllyCheck(source, player)
    if not player or source == player
        or Factions.relationshipBetween ~= ordinaryRelationship
        or Factions.affiliation ~= ordinaryAffiliation
        or not plainPartyRecord(source, recordForSubject(source))
        or U().isExternalHuman(source) then return nil end
    return function(target)
        return SC.Factions == Factions
            and Factions.relationshipBetween == ordinaryRelationship
            and Factions.affiliation == ordinaryAffiliation
            and target ~= player and target ~= source
            and plainPartyRecord(target, recordForSubject(target))
            and not U().isExternalHuman(target)
    end
end

function Factions.areAlliesBetween(source, target, player)
    player = player or localPlayer()
    if plainPartyPair(source, target, player) then return true end
    return SC.Allegiance.areAllies(allegianceFacts(source, target, player))
end

function Factions.isProtectedBetween(source, target, player)
    player = player or localPlayer()
    if plainPartyPair(source, target, player) then return true end
    return SC.Allegiance.isProtected(allegianceFacts(source, target, player))
end

-- The native hit loop must never settle a conflict or stop an actor while
-- deciding which targets this already committed collision can damage.
function Factions.firearmTargetProtected(source, target, player)
    player = player or localPlayer()
    local facts = allegianceFacts(source, target, player, true)
    local extortion = SC.FactionExtortion
    local sourceAffiliation = facts.sourceAffiliation
    if sourceAffiliation and extortion and extortion.raidOpponent
        and extortion.raidOpponent(sourceAffiliation.group, sourceAffiliation.member) then
        return facts.activeRaid ~= true
    end
    return SC.Allegiance.isProtected(facts)
end

local function visibleHumanCandidate(observer, candidate, maximumDistance)
    if candidate == nil or candidate == observer or U().isDead(candidate)
        or not U().sameFloor(observer, candidate) then return nil end
    local distance = U().distance(observer, candidate)
    if distance > maximumDistance or not U().canSee(observer, candidate) then return nil end
    return { actor = candidate, id = U().idOf(candidate), distance = distance,
        visible = true }
end

function Factions.hostileTargetFor(actor, player, filter)
    if actor == nil then return nil end
    player = player or localPlayer()
    local sourceAffiliation = Factions.affiliation(actor)
    -- A robber in an add-on's standoff looks for the player and the party.
    local robber = SC.AddonStandoff and SC.AddonStandoff.phaseOf(actor) ~= nil
    local includePlayer = sourceAffiliation or robber or Factions.playerConflictHostile(actor, player)
    local registry = SC.Registry
    local records = (sourceAffiliation or robber or isPlayerPartyMember(actor, player))
        and registry and type(registry.snapshot) == "function" and registry.snapshot() or nil
    local best
    local function consider(candidate)
        if candidate and candidate ~= actor and (not filter or filter(candidate) == true)
            and Factions.isHostileBetween(actor, candidate, player) then
            local row = visibleHumanCandidate(actor, candidate,
                U().config("banditFactionAwarenessRadius"))
            if row and (not best or row.distance < best.distance) then best = row end
        end
    end
    if includePlayer then consider(player) end
    -- Share ordered membership but admit live actors anew for every observer.
    if records then
        -- Public filters and replacement hostility checks must still see the
        -- original sequence. Plain unfiltered pairs cannot become targets.
        local plainSource = not filter and Factions.isHostileBetween == ordinaryHostilityCheck
            and Factions.affiliation == ordinaryAffiliation
            and actor ~= player and plainPartyRecord(actor, recordForSubject(actor))
            and not U().isExternalHuman(actor)
        for _, record in ipairs(records) do
            local candidate = record.actor
            if candidate and candidate ~= actor and (candidate ~= player or not includePlayer)
                and not (type(record.runtime) == "table" and record.runtime.inactive == true) then
                local alive = true
                if type(candidate.isDead) == "function" then
                    local ok, dead = pcall(candidate.isDead, candidate)
                    alive = ok and dead ~= true
                end
                if alive and not (plainSource and candidate ~= player
                    and plainPartyRecord(candidate, record) and not U().isExternalHuman(candidate)) then
                    consider(candidate)
                end
            end
        end
    end
    return best
end

function Factions.group(id)
    return type(id) == "string" and groups[id] or nil
end

function Factions.member(id, memberKey)
    local group = type(id) == "table" and id or groups[id]
    if not group or type(memberKey) ~= "string" then return nil end
    for _, member in ipairs(group.members or {}) do
        if member.key == memberKey then return member end
    end
    return nil
end

function Factions.memberIsPresent(member)
    return type(member) == "table" and member.alive ~= false
        and member.away == nil and member.departed ~= true
end

-- A sleeping household member keeps their exact actor snapshot outside the
-- registry and companion spawn queue until the faction wakes them.
function Factions.retainsActor(id)
    local entry = membersByActorId[id]
    local group = entry and groups[entry.groupId]
    if not group or authoredMemberDeparted(group, true) then return false end
    local member = entry.member
    if not Factions.isActiveGroup(group) and not member.householdLeaving then return false end
    return Factions.memberIsPresent(member) and member.hibernated == true
        and member.actorId == id and type(member.snapshot) == "table"
        and member.snapshot.id == id
end

function Factions.presentCount(id)
    local group = type(id) == "table" and id or groups[id]
    return group and aliveCount(group) or 0
end

local function finishBanditCamp(group, playerCaused)
    if group.lifecycle == "destroyed" or householdLivingCount(group) ~= 0 then return end
    group.lifecycle = "destroyed"
    if SC.FactionWorld then
        if playerCaused and SC.FactionWorld.notePlayerAction then
            SC.FactionWorld.notePlayerAction(group.id, "rescue")
        end
        if SC.FactionWorld.onGroupRemoved then SC.FactionWorld.onGroupRemoved(group.id) end
    end
end

local function departBanditMember(group, member, disposition)
    local actorId = member.actorId
    if actorId then membersByActorId[actorId] = nil end
    member.actorId, member.snapshot, member.hibernated = nil, nil, false
    member.surrendered, member.banditLeaving, member.leavingRemoval = nil, nil, nil
    member.departed, member.departedActorId, member.departedDay = true, actorId, worldDay()
    appendBounded(group.history, { day = worldDay(), kind = disposition,
        member = member.key, actorId = actorId }, 256)
    -- An add-on camp's person: captured, or let go (user, 2026-12-25).
    if group.addon and actorId and SC.PeopleStrangers then
        SC.PeopleStrangers.noteFolkLeft(group, { actorId }, disposition == "bandit_captured" and "captured" or "departed")
    end
    finishBanditCamp(group, true)
end

-- A member's later event in their group's history (SCAddonGroups: a captured
-- add-on bandit who joined the player).
function Factions.noteMemberEvent(group, member, kind, actorId)
    if type(group) ~= "table" or groups[group.id] ~= group or type(member) ~= "table"
        or type(kind) ~= "string" or type(actorId) ~= "string" then return false end
    group.history = type(group.history) == "table" and group.history or {}
    appendBounded(group.history, { day = worldDay(), kind = kind, member = member.key, actorId = actorId }, 256)
    return true
end

function Factions.takeBanditPrisoner(id, memberKey, formerBandit)
    local group = groups[id]
    local member = Factions.member(group, memberKey)
    if not Factions.isActiveGroup(group) or group.archetype ~= "bandit_camp"
        or not Factions.memberIsPresent(member) or member.surrendered ~= true
        or member.banditLeaving == true then return false, "bandit_prisoner_unavailable" end
    local actorId = member.actorId
    local record = actorId and SC.Registry.byId(actorId)
    if not record or not record.actor or record.factionId ~= id or record.recruited == true then
        return false, "bandit_prisoner_unavailable"
    end
    if not SC.Commands or not SC.Commands.releaseBanditPrisoner then
        return false, "bandit_prisoner_unavailable"
    end
    local accepted, reason = SC.Commands.releaseBanditPrisoner(record.actor, id,
        record.factionRole, formerBandit)
    if not accepted then return false, reason end
    departBanditMember(group, member, "bandit_captured")
    return true, actorId
end


local function releaseMemberJobs(group, actorId)
    for _, job in ipairs(group.jobs or {}) do
        if job.assignedId == actorId and job.status == "active" then
            job.status, job.assignedId = "open", nil
        end
    end
end

-- Captives are neutral survivors after release, not recruits by fiat. Keep
-- the command/registry transition transactional and only detach the authored
-- faction member once that transition has reached persistent actor state.
function Factions.releaseCaptiveMember(id, memberKey)
    local group = groups[id]
    local member = Factions.member(group, memberKey)
    if not group or type(group.oddball) ~= "table" or group.oddball.captives ~= true
        or not member or member.captive ~= true or member.role ~= "captive" then
        return false, "faction_captive_unavailable"
    end
    if not Factions.memberIsPresent(member) then return false, "faction_captive_not_present" end
    local actorId = member.actorId
    local record = actorId and SC.Registry and SC.Registry.byId(actorId) or nil
    if not record or not record.actor then return false, "faction_captive_not_loaded" end
    if record.factionId ~= id or record.recruited == true then
        return false, "faction_captive_membership_changed"
    end
    if not SC.Commands or type(SC.Commands.releaseFactionCaptive) ~= "function" then
        return false, "faction_captive_transition_unavailable"
    end
    local released, reason = SC.Commands.releaseFactionCaptive(record.actor, id)
    if released ~= true then return false, reason end
    membersByActorId[actorId] = nil
    releaseMemberJobs(group, actorId)
    member.away = nil
    member.departed = true
    member.departedActorId = actorId
    member.departedDay = worldDay()
    member.actorId = nil
    member.hibernated = false
    member.snapshot = nil
    appendBounded(group.history, {
        day = worldDay(), kind = "captive_released", member = member.key,
        actorId = actorId,
    }, 256)
    return true, actorId
end

-- The surviving cultists have an authored ending of their own. Detaching
-- them goes through Commands first, so a save cannot retain a neutral actor
-- whose registry still claims hostile faction membership.
function Factions.releaseOddballMember(id, memberKey, order)
    local group = groups[id]
    local member = Factions.member(group, memberKey)
    if not group or type(group.oddball) ~= "table" or not member
        or member.role == "leader" or member.role == "captive"
        or member.captive == true or (order ~= "stay" and order ~= "wander") then
        return false, "oddball_member_unavailable"
    end
    if not Factions.memberIsPresent(member) then
        return false, "oddball_member_not_present"
    end
    local actorId = member.actorId
    local record = actorId and SC.Registry and SC.Registry.byId(actorId) or nil
    if not record or not record.actor then
        return false, "oddball_member_not_loaded"
    end
    if record.factionId ~= id or record.recruited == true or record.rescueLeg then
        return false, "oddball_member_membership_changed"
    end
    if not SC.Commands or type(SC.Commands.releaseOddballMember) ~= "function" then
        return false, "oddball_member_transition_unavailable"
    end
    local released, reason = SC.Commands.releaseOddballMember(
        record.actor, id, member.role, order)
    if released ~= true then return false, reason end
    membersByActorId[actorId] = nil
    releaseMemberJobs(group, actorId)
    member.away = nil
    member.departed = true
    member.departedActorId = actorId
    member.departedDay = worldDay()
    member.actorId = nil
    member.hibernated = false
    member.snapshot = nil
    appendBounded(group.history, {
        day = worldDay(), kind = "oddball_member_released", member = member.key,
        actorId = actorId, order = order,
    }, 256)
    return true, actorId
end

function Factions.detachMemberForRecruitment(id, memberKey)
    local group = groups[id]
    local member = Factions.member(group, memberKey)
    if not group or not member then return false, "faction_member_unavailable" end
    if not Factions.memberIsPresent(member) then return false, "faction_member_not_present" end
    if group.oddball == nil and aliveCount(group) <= 1 then
        return false, "last_household_resident"
    end
    local actorId = member.actorId
    local record = actorId and SC.Registry and SC.Registry.byId(actorId) or nil
    if not record or not record.actor then return false, "faction_member_not_loaded" end
    if record.rescueLeg and (not SC.FolkRescue or not SC.FolkRescue.patient(record, record.actor)
        or not SC.Commands.patientAtRest(record.actor, record)) then return false, "candidate_unavailable" end
    if SC.Trade and type(SC.Trade.reconcileQuestRewardHolder) == "function" then
        local reconciled, reconcileReason = SC.Trade.reconcileQuestRewardHolder(group, actorId)
        if not reconciled then return false, reconcileReason end
    end
    local snapshot = {
        actorId = actorId, role = member.role, away = member.away,
        departed = member.departed, hibernated = member.hibernated,
    }
    member.away = "recruitment_trial"
    member.departed = false
    member.hibernated = false
    member.snapshot = nil
    membersByActorId[actorId] = nil
    releaseMemberJobs(group, actorId)
    appendBounded(group.history, {
        day = worldDay(), kind = "recruitment_trial_started", member = member.key,
        actorId = actorId,
    }, 256)
    return true, snapshot
end

function Factions.restoreMemberFromRecruitment(id, memberKey, actorId, reason)
    local group = groups[id]
    local member = Factions.member(group, memberKey)
    if not group or not member or member.alive == false or member.departed == true then
        return false, "faction_member_unavailable"
    end
    if type(actorId) ~= "string" or member.actorId ~= actorId then
        return false, "faction_actor_identity_changed"
    end
    local record = SC.Registry and SC.Registry.byId(actorId) or nil
    if not record or not record.actor then return false, "faction_member_not_loaded" end
    member.away = nil
    member.hibernated = false
    member.snapshot = nil
    membersByActorId[actorId] = { groupId = id, member = member }
    appendBounded(group.history, {
        day = worldDay(), kind = "recruitment_trial_returned", member = member.key,
        actorId = actorId, reason = tostring(reason or "returned"),
    }, 256)
    return true, member
end

function Factions.completeMemberRecruitment(id, memberKey, actorId)
    local group = groups[id]
    local member = Factions.member(group, memberKey)
    if not group or not member or member.alive == false then
        return false, "faction_member_unavailable"
    end
    if member.away ~= "recruitment_trial" or member.actorId ~= actorId then
        return false, "recruitment_trial_identity_changed"
    end
    membersByActorId[actorId] = nil
    releaseMemberJobs(group, actorId)
    member.away = nil
    member.departed = true
    member.departedActorId = actorId
    member.departedDay = worldDay()
    member.actorId = nil
    member.hibernated = false
    member.snapshot = nil
    appendBounded(group.history, {
        day = worldDay(), kind = "member_joined_player", member = member.key,
        actorId = actorId,
    }, 256)
    if type(group.oddball) == "table" and SC.Oddballs
        and type(SC.Oddballs.retire) == "function" then
        group.lifecycle = "destroyed"
        SC.Oddballs.retire(group, "recruited")
    end
    return true, member
end

-- Native actor removal belongs to the story. Releasing these persistent rows
-- beforehand could let a partly retired scene spawn another copy of a member.
function Factions.retireOddballMembers(group, reason)
    if type(group) ~= "table" or groups[group.id] ~= group
        or type(group.oddball) ~= "table" then return false, "oddball_group_unavailable" end
    if group.lifecycle == "destroyed" then return true, "oddball_already_retired" end
    if spawnEntry and spawnEntry.groupId == group.id then return false, "oddball_spawn_active" end
    for _, member in ipairs(group.members or {}) do
        local actorId = member.actorId
        if actorId and ((SC.Registry and SC.Registry.byId(actorId))
            or (SC.Persistence and type(SC.Persistence.isPending) == "function"
                and SC.Persistence.isPending(actorId))) then return false, "oddball_actor_active" end
    end

    clearGroupSpawnQueue(group)
    local requested = reason == "left" and group.oddball.addonLeaving ~= nil
    local leaving = (requested or reason == "addon_missing") and SC.PeopleStrangers and {} or nil
    for _, member in ipairs(group.members or {}) do
        local actorId = member.actorId
        if actorId then
            if leaving and member.alive ~= false then leaving[#leaving + 1] = actorId end
            membersByActorId[actorId] = nil
            releaseMemberJobs(group, actorId)
        end
        if member.alive ~= false then
            member.departed = true
            member.departedActorId = actorId or member.departedActorId
            member.departedDay = member.departedDay or worldDay()
        end
        member.actorId, member.away, member.snapshot = nil, nil, nil
        member.waking, member.hibernated = false, false
        member.oddballKitPending, member.oddballScenePending = nil, nil
        member.oddballSetupModuleReady = nil
    end
    group.lifecycle = "destroyed"
    if SC.Oddballs and type(SC.Oddballs.retire) == "function" then
        SC.Oddballs.retire(group, reason or "evacuated")
    end
    if leaving then SC.PeopleStrangers.noteFolkLeft(group, leaving, requested and "addon_leave" or nil) end
    return true, reason or "evacuated"
end

function Factions.atPosition(position)
    return groupAtPosition(position)
end

function Factions.list(discoveredOnly)
    local result = {}
    for _, id in ipairs(groupOrder) do
        local group = groups[id]
        if group and group.lifecycle ~= "dispersed" and group.lifecycle ~= "departed"
            and (not discoveredOnly or group.discovered == true) then
            result[#result + 1] = group
        end
    end
    return result
end

function Factions.displayName(group, locale)
    local member = group.oddball and group.members and group.members[1]
    local identity = member and member.identity
    if identity and identity.nameText and SC.FolkIdentity then
        local first, last = SC.FolkIdentity.nameParts(identity, locale)
        if first and last then return first .. " " .. last end
    end
    return group.name
end

function Factions.summary(id)
    local group = groups[id]
    if not group then return nil end
    ensureFactionIdentity(group)
    ensureNearestStreet(group)
    local unresolved, restitution = 0, 0
    for _, offense in ipairs(group.offenses or {}) do
        if offense.forgiven ~= true then
            unresolved = unresolved + 1
            restitution = restitution + (tonumber(offense.restitution) or 0)
        end
    end
    local capabilities = stableCopy(archetypeProfile(group), 2)
    for _, capability in ipairs({ "social", "trade", "recruitment",
        "patrol", "permanentlyHostile" }) do
        capabilities[capability] = Factions.supports(group, capability)
    end
    local summary = {
        id = group.id, name = Factions.displayName(group), archetype = group.archetype,
        capabilities = capabilities,
        lifecycle = group.lifecycle, standing = group.standing,
        reputation = group.reputation, discovered = group.discovered == true,
        barterUnlocked = group.barterUnlocked == true,
        alive = aliveCount(group), active = activeCount(group),
        request = stableCopy(group.request, 4), house = stableCopy(group.house, 3),
        location = stableCopy(group.location, 3),
        unresolvedOffenses = unresolved, restitutionRequired = restitution,
        permanentHostility = group.permanentHostility == true,
        debugCreated = group.debugCreated == true,
    }
    if group.archetype == "bandit_camp" then
        summary.bandit = stableCopy(group.bandit, 4)
    end
    if group.oddball == nil and SC.FactionLife
        and type(SC.FactionLife.summary) == "function" then
        summary.life = SC.FactionLife.summary(group)
    end
    if type(group.oddball) == "table" then
        summary.oddball = stableCopy(group.oddball, 6, { count = 256 })
    end
    if Factions.supports(group, "social") and SC.FactionContracts
        and type(SC.FactionContracts.summary) == "function" then
        summary.social = SC.FactionContracts.summary(group)
    end
    if SC.FactionWorld and type(SC.FactionWorld.summary) == "function" then
        summary.world = SC.FactionWorld.summary(group.id)
    end
    if Factions.supports(group, "recruitment") and SC.FactionRecruitment
        and type(SC.FactionRecruitment.summary) == "function" then
        summary.recruitment = SC.FactionRecruitment.summary(group.id)
    end
    return summary
end

function Factions.markDiscovered(id)
    local group = groups[id]
    if not group or group.lifecycle == "dispersed" or group.lifecycle == "departed" then
        return false, "faction_unavailable"
    end
    group.discovered = true
    group.lastInteractionDay = worldDay()
    ensureNearestStreet(group)
    return true
end

local function standingMoved(group, before, reason)
    if group.addon and SC.AddonGroups then SC.AddonGroups.noteStanding(group, before, reason) end
end

function Factions.adjustStanding(id, delta, reason)
    local group = groups[id]
    if not group then return false, "faction_unavailable" end
    if group.permanentHostility then return false, "permanent_hostility" end
    local before = group.standing
    group.reputation = math.max(-100, math.min(100,
        (tonumber(group.reputation) or -20) + (tonumber(delta) or 0)))
    group.standing = standingForReputation(group.reputation, group.permanentHostility)
    standingMoved(group, before, reason)
    group.lastInteractionDay = worldDay()
    appendBounded(group.history, {
        day = worldDay(), kind = "standing_changed", delta = delta, reason = tostring(reason or "unknown"),
    }, 256)
    if SC.FactionWorld and type(SC.FactionWorld.onStandingChanged) == "function" then
        SC.FactionWorld.onStandingChanged(id, tonumber(delta) or 0, reason)
    end
    return true, group.standing
end

-- reason: an offense kind, for the add-on whose group this is.
function Factions.forceStanding(id, standing, reason)
    local group = groups[id]
    if not group or group.lifecycle == "departed" or not standingValues[standing] then
        return false, "invalid_standing"
    end
    if group.permanentHostility == true and standing ~= "Hostile" then
        return false, "permanent_hostility"
    end
    group.permanentHostility = standing == "Hostile" and group.permanentHostility or false
    group.reputation = standing == "Trusted" and 40 or standing == "Tolerated" and 10
        or standing == "Hostile" and -70 or -20
    local before = group.standing
    group.standing = standing
    standingMoved(group, before, reason)
    group.lifecycle = standing == "Hostile" and "hostile" or "settled"
    return true, standing
end

-- A story decides how its own household feels (lf.groups.setStanding). To
-- forgive clears everything that would turn them again at once: old offenses, a
-- running trespass and a blow struck just before somebody dies.
function Factions.settleStanding(group, standing)
    if standing ~= "Hostile" then
        for _, offense in ipairs(group.offenses or {}) do offense.forgiven = true end
        for _, member in ipairs(group.members or {}) do
            if member.actorId then recentPlayerAttacks[member.actorId] = nil end
        end
        group.permanentHostility = false
        group.warningLevel, group.trespassRecorded, group.alertUntil = nil, nil, nil
        group.trespassStartedAt, group.trespassElapsedMs = nil, nil
    end
    return Factions.forceStanding(group.id, standing, "story")
end

function Factions.noteOffense(id, kind, severity)
    local group = groups[id]
    if not Factions.isActiveGroup(group) then return false, "faction_unavailable" end
    if Factions.supports(group, "social") and SC.FactionContracts
        and type(SC.FactionContracts.noteAction) == "function" then
        pcall(SC.FactionContracts.noteAction, group, kind, tostring(severity or 1))
    end
    local deltas = { trespass = -12, aim = -28, theft = -40, damage = -55, barricade = -45, murder = -100 }
    local delta = (deltas[kind] or -10) * math.max(1, tonumber(severity) or 1)
    local permanent = kind == "murder"
    local offense = {
        kind = kind, day = worldDay(), restitution = math.abs(delta)
            * ((kind == "theft" or kind == "damage") and 2 or 1),
        forgiven = false, permanent = permanent,
    }
    if #group.offenses >= 64 then
        for index = #group.offenses, 1, -1 do
            local prior = group.offenses[index]
            if prior.kind == kind and prior.forgiven ~= true then
                prior.day = worldDay()
                prior.restitution = (tonumber(prior.restitution) or 0) + offense.restitution
                offense = nil
                break
            end
        end
    end
    if offense then appendBounded(group.offenses, offense, 64) end
    if permanent then
        group.permanentHostility = true
        group.reputation = -100
        local before = group.standing
        group.standing = "Hostile"
        standingMoved(group, before, kind)
        group.lifecycle = "hostile"
        return true, "permanent_hostility"
    end
    Factions.adjustStanding(id, delta, kind)
    if group.reputation <= -60 then group.lifecycle = "hostile" else group.lifecycle = "alert" end
    return true, group.standing
end

function Factions.canReconcile(id)
    local group = groups[id]
    if not Factions.isActiveGroup(group) then return false, "faction_unavailable" end
    if group.permanentHostility then return false, "murder_is_not_forgiven" end
    local waiting, unresolved = 0, 0
    for _, offense in ipairs(group.offenses or {}) do
        if offense.forgiven ~= true then
            unresolved = unresolved + 1
            local days = offense.kind == "trespass"
                and (U().config("factionTrespassForgivenessDays"))
                or (U().config("factionOffenseForgivenessDays"))
            waiting = math.max(waiting, (offense.day or worldDay()) + days - worldDay())
        end
    end
    if unresolved == 0 then return false, "no_restitution_due" end
    return waiting <= 0, waiting > 0 and ("wait_" .. tostring(waiting) .. "_days") or "restitution_due"
end

function Factions.restitutionRequired(id)
    local group = groups[id]
    if not group then return nil, "faction_unavailable" end
    local required = 0
    for _, offense in ipairs(group.offenses or {}) do
        if offense.forgiven ~= true then
            required = required + (tonumber(offense.restitution) or 0)
        end
    end
    return required
end

function Factions.reconcile(id, parcelValue)
    local ready, reason = Factions.canReconcile(id)
    if not ready then return false, reason end
    local group = groups[id]
    local required = Factions.restitutionRequired(id) or 0
    if (tonumber(parcelValue) or 0) < required then return false, "restitution_too_small" end
    for _, offense in ipairs(group.offenses or {}) do offense.forgiven = true end
    group.reputation = -20
    local before = group.standing
    group.standing = "Wary"
    standingMoved(group, before, "reconciled")
    group.lifecycle = "settled"
    return true, "relations_reopened"
end

function Factions.fulfillRequest(id, player)
    local group = groups[id]
    if not group or type(group.request) ~= "table" then return false, "request_unavailable" end
    if not Factions.supports(group, "trade") then return false, "faction_does_not_trade" end
    if group.request.status == "completed" then return false, "request_already_completed" end
    if not SC.Trade or type(SC.Trade.completeRequest) ~= "function" then
        return false, "trade_unavailable"
    end
    local ok, reason = SC.Trade.completeRequest(group, player)
    if not ok then return false, reason end
    group.request.status = "completed"
    group.request.completedDay = worldDay()
    group.barterUnlocked = true
    Factions.adjustStanding(id, 30, "request_completed")
    if SC.FactionLife and type(SC.FactionLife.noteEvent) == "function" then
        SC.FactionLife.noteEvent(group, "request_completed", group.request.kind)
    end
    if SC.FactionContracts and type(SC.FactionContracts.noteAction) == "function" then
        SC.FactionContracts.noteAction(group, "request_completed", group.request.kind)
    end
    if SC.FactionLife and type(SC.FactionLife.shareRumour) == "function" then
        -- A completed need earns one piece of imperfect map intelligence. A
        -- map API failure must never roll back the already committed trade.
        pcall(SC.FactionLife.shareRumour, group, player, false)
    end
    return true, "barter_unlocked"
end

function Factions.setNeed(id, kind, reason)
    local group = groups[id]
    if not group then return false, "faction_unavailable" end
    if not requestDefinitions[kind] then return false, "invalid_request_kind" end
    group.shortageKind = kind
    group.request = makeRequest(group)
    appendBounded(group.history, {
        day = worldDay(), kind = "need_changed", need = kind,
        reason = tostring(reason or "faction_life"),
    }, 256)
    return true, kind
end

function Factions.memberDied(record)
    local factionId = type(record) == "table" and record.factionId or nil
    if type(factionId) ~= "string" and type(record) == "table"
        and SC.FactionRecruitment and type(SC.FactionRecruitment.originForActor) == "function" then
        local origin = SC.FactionRecruitment.originForActor(record.id)
        factionId = origin and origin.factionId or nil
    end
    local group = factionId and groups[factionId] or nil
    if not group then return false, "not_a_faction_member" end
    local playerCaused = nowMs() - (tonumber(recentPlayerAttacks[record.id]) or -math.huge) <= 10000
    recentPlayerAttacks[record.id] = nil
    local entry = membersByActorId[record.id]
    local raiding = entry and SC.BanditRaidParty and SC.BanditRaidParty.activeRaider(group, entry.member)
    if playerCaused and not raiding then Factions.noteOffense(factionId, "murder", 1) end
    membersByActorId[record.id] = nil
    for _, job in ipairs(group.jobs or {}) do
        if job.assignedId == record.id and job.status == "active" then
            job.status, job.assignedId = "open", nil
        end
    end
    local deadMemberKey
    if SC.Trade and type(SC.Trade.reconcileQuestRewardHolder) == "function" then
        -- Reassign exact tagged rewards while the dying actor and inventory are
        -- still resolvable. Death itself continues if recovery is impossible;
        -- the contract then carries an explicit no-blame resolution.
        pcall(SC.Trade.reconcileQuestRewardHolder, group, record.id)
    end
    for _, member in ipairs(group.members or {}) do
        if member.actorId == record.id or member.departedActorId == record.id then
            deadMemberKey = member.key
            if member.surrendered and playerCaused and SC.BanditCaptivity
                and SC.BanditCaptivity.onSurrenderedKilled then
                SC.BanditCaptivity.onSurrenderedKilled(localPlayer(), group, member)
            end
            member.surrendered, member.banditLeaving, member.leavingRemoval = nil, nil, nil
            member.householdLeaving = nil
            member.alive, member.hibernated, member.snapshot = false, false, nil
            member.away = nil
            member.actorId = nil
            member.diedDay = worldDay()
            break
        end
    end
    if group.oddball == nil and SC.FactionLife
        and type(SC.FactionLife.noteEvent) == "function" then
        SC.FactionLife.noteEvent(group, "member_died", deadMemberKey or record.id)
    end
    -- A story may keep its household settled after the last death while it
    -- still has something to show (keepsAfterDeath).
    local keptAfterDeath = storyHook(group.oddball, "keepsAfterDeath", group.oddball) == true
    if group.archetype == "bandit_camp" then
        finishBanditCamp(group, playerCaused)
    elseif group.lifecycle ~= "departed" and householdLivingCount(group) == 0 then
        group.lifecycle = keptAfterDeath and "settled" or "destroyed"
    end
    if type(group.oddball) == "table" and group.lifecycle == "destroyed"
        and SC.Oddballs and type(SC.Oddballs.retire) == "function" then
        SC.Oddballs.retire(group, "dead")
    end
    if Factions.supports(group, "social") and SC.FactionContracts
        and type(SC.FactionContracts.memberDied) == "function" then
        SC.FactionContracts.memberDied(group, deadMemberKey or record.id)
    elseif Factions.supports(group, "social") and SC.FactionContracts
        and type(SC.FactionContracts.noteAction) == "function" then
        SC.FactionContracts.noteAction(group, "member_died", record.id)
    end
    if Factions.supports(group, "recruitment") and SC.Lifecycle then
        SC.Lifecycle.notify("faction-actor-death", record.id, factionId)
    end
    return true
end

local function actorHiddenFromPlayer(actor, player, runtime)
    if player == nil then return false end
    local visible = U().canSee and U().canSee(player, actor)
    if visible == true then return false end
    -- The player may be far away while a recruited companion is in contact with
    -- this resident. Never hibernate an actor out from under active human combat.
    if Factions.hostileTargetFor(actor, player) ~= nil then return false end
    local threatCount = 0
    if SC.Senses and type(SC.Senses.snapshot) == "function" then
        -- Hibernation is destructive actor removal, so absence of a completed
        -- danger scan is not evidence of safety. Reuse the registry runtime and
        -- wait for the bounded native/grid cursor instead of restarting it.
        local ok, snapshot = pcall(SC.Senses.snapshot, actor, player, runtime)
        if not ok or type(snapshot) ~= "table" or snapshot.valid == false then return false end
        threatCount = tonumber(snapshot.threatCount) or 0
        if type(SC.Senses.isCompleteObservation) == "function" then
            -- Actor removal is at least as safety-sensitive as barter: require
            -- fresh, fully validated negative evidence, not merely the end of
            -- native discovery while LOS candidates are still queued.
            local complete = SC.Senses.isCompleteObservation(snapshot)
            if complete ~= true then return false end
        else
            if type(snapshot.nativeDiscovery) == "table"
                and snapshot.nativeDiscovery.complete ~= true then return false end
            if snapshot.nativeDiscovery == nil and snapshot.scanComplete == false then return false end
        end
    end
    return threatCount == 0
end

Factions._actorHiddenFromPlayerForTests = actorHiddenFromPlayer

-- Once a streamed-out resident has no native square, Senses.snapshot cannot
-- produce the complete observation required by actorHiddenFromPlayer. Allow
-- that specific recovery to capture and hibernate the actor only when its last
-- verified position is also unloaded and well outside the player's area.
local function detachedMemberSafeToHibernate(record, player)
    local actor = record and record.actor
    local runtime = record and record.runtime
    local stable = type(runtime) == "table" and runtime.lastStablePosition or nil
    if actor == nil or player == nil or type(stable) ~= "table" then return false end
    local square, squareCalled = U().call(actor, "getCurrentSquare")
    if not squareCalled or square ~= nil then return false end
    local vehicle, vehicleCalled = U().call(actor, "getVehicle")
    if not vehicleCalled or vehicle ~= nil then return false end
    local attacking, attackCalled = U().call(actor, "isAttacking")
    if attackCalled and attacking == true then return false end
    if runtime.combatTarget ~= nil or runtime.combatRole ~= nil
        or runtime.combatAction ~= nil then return false end
    local x, y, z = tonumber(stable.x), tonumber(stable.y), tonumber(stable.z)
    local px, py = U().position(player)
    if x == nil or y == nil or z == nil or px == nil or py == nil
        or x ~= x or y ~= y or z ~= z or px ~= px or py ~= py
        or x == math.huge or x == -math.huge
        or y == math.huge or y == -math.huge
        or z == math.huge or z == -math.huge then return false end
    local distance = U().distance(player, stable)
    local minimum = math.max(120,
        U().config("factionHibernationDistance"))
    if distance <= minimum or distance ~= distance
        or distance == math.huge then return false end
    -- A detached actor may still report native coordinates. A far old stable
    -- position must never hide one that has since moved near the player.
    local ax, ay, az = U().position(actor)
    ax, ay, az = tonumber(ax), tonumber(ay), tonumber(az)
    if ax and ay and az and ax == ax and ay == ay and az == az
        and math.abs(ax) ~= math.huge and math.abs(ay) ~= math.huge
        and math.abs(az) ~= math.huge then
        if (ax - px) ^ 2 + (ay - py) ^ 2 <= minimum * minimum
            or U().gridSquare(math.floor(ax), math.floor(ay),
                math.floor(az)) ~= nil then return false end
    end
    if U().gridSquare(math.floor(x), math.floor(y), math.floor(z)) ~= nil then
        return false
    end
    if U().canSee(player, actor) == true then return false end
    return true
end

Factions._detachedMemberSafeToHibernateForTests = detachedMemberSafeToHibernate

local function hibernateMember(group, member, player, allowDetachedRecovery)
    local record = member.actorId and SC.Registry.byId(member.actorId) or nil
    if not record or not record.actor then
        return false, "member_not_safe_to_hibernate"
    end
    if record.rescueLeg and (not SC.FolkRescue or not SC.FolkRescue.patient(record, record.actor)
        or not SC.Rescue.atRest(record.actor)) then return false, "member_not_safe_to_hibernate" end
    local safe = actorHiddenFromPlayer(record.actor, player, record.runtime)
    local detachedSafe = false
    if not safe and allowDetachedRecovery == true then
        detachedSafe = detachedMemberSafeToHibernate(record, player)
        safe = detachedSafe
    end
    if not safe then
        return false, "member_not_safe_to_hibernate"
    end
    local wakePosition
    if usesActorPosition(group, member) then
        local x, y, z
        if detachedSafe then
            local stable = record.runtime.lastStablePosition
            x, y, z = stable.x, stable.y, stable.z
        else
            x, y, z = U().position(record.actor)
        end
        if not tonumber(x) or not tonumber(y) then
            return false, "roamer_position_unavailable"
        end
        wakePosition = { x = math.floor(x), y = math.floor(y),
            z = math.floor(tonumber(z) or 0) }
    end
    if SC.Lifecycle and SC.Lifecycle.has("actor-transfer") then
        local called, released, releaseReason = pcall(
            SC.Lifecycle.call, "actor-transfer", record.actor, player)
        if not called or released ~= true then
            return false, "member_trade_recovery_pending:" .. tostring(
                called and releaseReason or released)
        end
    end
    local prepare = storyCallback(group.oddball, "prepareHibernate")
    if prepare then
        local called, ready, why = pcall(prepare, group, record, player)
        if not called or ready ~= true then
            return false, called and why or "authored_hibernation_pending"
        end
    end
    local snapshot, reason = SC.Persistence.captureRecord(record, nil, { preserveNativeIds = true })
    if not snapshot then return false, reason end
    if snapshot.rescueLeg or record.rescueLeg then
        if not wakePosition or not SC.FolkRescue.saved(group, snapshot)
            or not SC.Rescue.atRest(record.actor) then return false, "member_not_safe_to_hibernate" end
        local point = snapshot.position
        if not point or wakePosition.x ~= math.floor(point.x) or wakePosition.y ~= math.floor(point.y)
            or wakePosition.z ~= math.floor(point.z) then return false, "member_not_safe_to_hibernate" end
    end
    local removed, result = SC.Actor.remove(record.actor)
    if not removed then return false, result end
    member.snapshot = snapshot
    member.nickname = snapshot.nickname
    member.nicknameMeta = snapshot.nicknameMeta
    member.speechColorKey = snapshot.speechColorKey
    member.hibernated = true
    if wakePosition then group.oddball.site.wake = wakePosition end
    member.actorId = snapshot.id
    membersByActorId[snapshot.id] = { groupId = group.id, member = member }
    for _, job in ipairs(group.jobs or {}) do
        if job.assignedId == snapshot.id and job.status == "active" then
            job.status, job.assignedId = "open", nil
        end
    end
    return true, "hibernated"
end

Factions._hibernateMemberForTests = hibernateMember

function Factions.collectionCapacity()
    local active = #SC.Registry.living()
    local stored = SC.Vehicle and SC.Vehicle.storedCount and SC.Vehicle.storedCount() or 0
    return math.max(0, (U().config("maxCompanions"))
        - active - stored - #spawnQueue - (spawnEntry and 1 or 0))
end

function Factions.queueBanditPartyWake(group, member, square, player, service, field, value)
    if not service or not service.mayWake(group, member, square, player)
        or member.spawnQueued or member.waking or Factions.collectionCapacity() < 1
        or nowMs() < (member.spawnRetryAt or 0) then
        return false, "collection_wake_unavailable"
    end
    local x, y, z = U().position(square)
    local key = spawnPositionKey({ x = x, y = y, z = z })
    if not key or reservedSpawnPositions(group)[key] then return false, "collection_stage_reserved" end
    if member.actorId and (SC.Registry.byId(member.actorId)
        or SC.Persistence and SC.Persistence.isPending and SC.Persistence.isPending(member.actorId)) then
        return false, "collection_actor_already_owned"
    end
    if member.actorId and (not member.hibernated or not member.snapshot or member.snapshot.id ~= member.actorId) then
        return false, "collection_snapshot_unavailable"
    end
    local queued, reason = queueMemberSpawn(group, member, square, member.snapshot, group.debugCreated)
    if queued then
        spawnQueue[#spawnQueue][field] = value
        member.waking = true
    end
    return queued, reason
end

function Factions.wakeCollector(group, member, square, player)
    local homeId = group.extortionCollection and group.extortionCollection.homeId
    if not homeId then return false, "collection_unavailable" end
    return Factions.queueBanditPartyWake(group, member, square, player,
        SC.FactionCollection, "collectionHomeId", homeId)
end

function Factions.wakeNightBandit(group, member, square, player)
    return Factions.queueBanditPartyWake(group, member, square, player,
        SC.BanditRaidParty, "nightParty", true)
end

function Factions.hibernateNightBandit(group, member, player, allowDetached)
    if not SC.BanditRaidParty or not SC.BanditRaidParty.includes(group, member) then
        return false, "night_party_member_unavailable"
    end
    return hibernateMember(group, member, player, allowDetached)
end

function Factions.hibernateCollector(group, member, player, allowDetached)
    if not SC.FactionCollection or not SC.FactionCollection.includes(group, member) then
        return false, "collection_member_unavailable"
    end
    return hibernateMember(group, member, player, allowDetached)
end

-- A recurring authored roamer may leave only through the same hidden-actor
-- snapshot path used by normal faction hibernation. This keeps inventory,
-- injuries, identity, and the unique encounter ledger intact.
function Factions.hibernateOddballRoamer(groupId, player)
    local group = type(groupId) == "string" and groups[groupId] or nil
    local member = group and group.members and group.members[1] or nil
    if not member or type(group.oddball) ~= "table"
        or not group.oddball.site
        or group.oddball.site.kind ~= "roamer" then
        return false, "roamer_unavailable"
    end
    return hibernateMember(group, member, player)
end

-- The caller has already verified the shared unseen interval. Recheck
-- actor ownership and leave pending/active rows intact when retirement cannot
-- be confirmed. No movement order is needed for an off-screen departure.
-- Shared by missing add-on Folk and households. prefix names the refusals.
-- inSight: the debug menu also takes people the player is looking at.
local function removeAddonActors(group, player, prefix, inSight)
    if spawnEntry and spawnEntry.groupId == group.id then return false, prefix .. "_spawn_active" end
    for _, member in ipairs(group.members or {}) do
        local id = member.actorId
        local record = id and SC.Registry.byId(id) or nil
        if record and (record.recruited == true or record.factionId ~= group.id
            or not record.actor or (not inSight
                and not actorHiddenFromPlayer(record.actor, player, record.runtime)
                and not detachedMemberSafeToHibernate(record, player))) then
            return false, prefix .. "_actor_not_safe_to_retire"
        end
    end
    for _, member in ipairs(group.members or {}) do
        local id = member.actorId
        local record = id and SC.Registry.byId(id) or nil
        if record then
            if SC.Lifecycle and SC.Lifecycle.has("actor-transfer") then
                local called, released, reason = pcall(SC.Lifecycle.call, "actor-transfer", record.actor, player)
                if not called or released ~= true then return false, called and reason or released end
            end
            local removed, reason = SC.Actor.remove(record.actor)
            if removed ~= true then return false, reason end
        end
        if id then
            local retired, reason = SC.Persistence.retirePendingFactionActor(id, group.id)
            if retired ~= true then return false, reason end
        end
    end
    return true
end

function Factions.retireAddonOddball(group, player)
    if not group or groups[group.id] ~= group or not group.oddball
        or not SC.AddonFolk.readyToLeave(group) then return false, "oddball_group_unavailable" end
    local removed, reason = removeAddonActors(group, player, "oddball")
    if not removed then return false, reason end
    return Factions.retireOddballMembers(group, "left")
end

function Factions.retireMissingOddball(group, player)
    if not SC.Oddballs or not SC.Oddballs.isMissingAddon(group) or groups[group.id] ~= group then
        return false, "oddball_group_unavailable"
    end
    local removed, reason = removeAddonActors(group, player, "oddball")
    if not removed then return false, reason end
    return Factions.retireOddballMembers(group, "addon_missing")
end

-- A missing add-on's group leaves: its unrecruited people go
-- (person.left, addon_missing); a household ends ("destroyed", as a retired
-- Folk's group), a camp disperses (restore allows "dispersed" only for bandit
-- camps). The caller has already waited out the unseen interval.
function Factions.retireMissingGroup(group, player)
    if not SC.AddonGroups or not SC.AddonGroups.isMissing(group) or groups[group.id] ~= group
        or not Factions.isActiveGroup(group) then
        return false, "group_unavailable"
    end
    for _, member in ipairs(group.members or {}) do
        if member.away == "recruitment_trial" then return false, "household_trial_active" end
    end
    local removed, reason = removeAddonActors(group, player, "group")
    if not removed then return false, reason end
    clearGroupSpawnQueue(group)
    local leaving = {}
    for _, member in ipairs(group.members or {}) do
        local actorId = member.actorId
        if actorId then
            if member.alive ~= false then leaving[#leaving + 1] = actorId end
            membersByActorId[actorId] = nil
            releaseMemberJobs(group, actorId)
        end
        if member.alive ~= false and member.departed ~= true then
            member.departed = true
            member.departedActorId = actorId or member.departedActorId
            member.departedDay = member.departedDay or worldDay()
        end
        member.actorId, member.away, member.snapshot = nil, nil, nil
        member.waking, member.hibernated = false, false
        member.surrendered, member.banditLeaving, member.leavingRemoval = nil, nil, nil
    end
    group.lifecycle = group.archetype == "bandit_camp" and "dispersed" or "destroyed"
    if SC.FactionWorld and type(SC.FactionWorld.onGroupRemoved) == "function" then
        SC.FactionWorld.onGroupRemoved(group.id)
    end
    if SC.PeopleStrangers then SC.PeopleStrangers.noteFolkLeft(group, leaving, "addon_missing") end
    return true, "addon_missing"
end

local function wakeMember(group, member, player)
    if member.waking == true then return false, "wake_already_queued" end
    if not member.hibernated or type(member.snapshot) ~= "table" then return false end
    local memberIndex
    for index, candidate in ipairs(group.members or {}) do
        if candidate == member then memberIndex = index break end
    end
    if memberIndex == nil then return false, "faction_member_unavailable" end
    local square = chooseMemberSquare(group, memberIndex)
    if not square then return false, "house_unloaded" end
    if usesActorPosition(group, member) then
        if not U().canSee or U().canSee(player, square) ~= false then
            return false, "roamer_wake_square_visible"
        end
        local index, indexCalled = U().call(player, "getPlayerNum")
        if indexCalled and tonumber(index) then
            local seen, seenCalled = U().call(square, "isCanSee", math.floor(index))
            if seenCalled and seen == true then
                return false, "roamer_wake_square_visible"
            end
        end
    end
    local queued, reason = queueMemberSpawn(group, member, square, member.snapshot, group.debugCreated)
    if not queued then return false, reason end
    member.waking = true
    return true, "wake_queued"
end

local function retireLeavingBandit(group, member, player, detached)
    if member.hibernated then
        departBanditMember(group, member, "bandit_let_go")
        return true, "bandit_departed"
    end
    local actorId = member.actorId
    local record = actorId and SC.Registry.byId(actorId)
    if not record or not record.actor then
        local restoring = actorId and SC.Persistence and SC.Persistence.isPending
            and SC.Persistence.isPending(actorId)
        if not member.leavingRemoval or restoring then return false, "member_not_loaded" end
        departBanditMember(group, member, "bandit_let_go")
        return true, "bandit_departed"
    end

    local actor = record.actor
    local retry = member.leavingRemoval and record.runtime and record.runtime.removalPending
    if not retry then
        local hidden = U().distance(player, actor) >= 12 and actorHiddenFromPlayer(actor, player, record.runtime)
        if not hidden and detached then hidden = detachedMemberSafeToHibernate(record, player) end
        if not hidden then
            member.leavingRemoval = nil
            return false, "bandit_still_nearby"
        end
        member.leavingRemoval = true
    end
    local removed, reason = SC.Actor.remove(actor)
    if not removed then return false, reason end
    departBanditMember(group, member, "bandit_let_go")
    return true, "bandit_departed"
end


function Factions.beginResidentDeparture(group, member)
    if not Factions.isActiveGroup(group) or group.archetype ~= "barricaded_household"
        or not Factions.memberIsPresent(member) then return false, "household_resident_unavailable" end
    if member.spawnQueued or member.waking then return false, "household_resident_waking" end
    member.householdLeaving = true
    releaseMemberJobs(group, member.actorId)
    return true
end

function Factions.beginHouseholdDeparture(group, destination)
    if not Factions.isActiveGroup(group) or group.archetype ~= "barricaded_household" then
        return false, "household_unavailable"
    end
    if spawnEntry and spawnEntry.groupId == group.id then return false, "household_resident_waking" end
    local gate
    if destination then
        if not SC.StableValue.isFinite(destination.x) or not SC.StableValue.isFinite(destination.y)
            or not SC.StableValue.isFinite(destination.z or 0) then return false, "household_gate_unavailable" end
        gate = { x = math.floor(destination.x), y = math.floor(destination.y), z = math.floor(destination.z or 0) }
    end
    clearGroupSpawnQueue(group)
    for _, member in ipairs(group.members) do
        if Factions.memberIsPresent(member) then
            member.householdLeaving, member.waking = true, false
        end
    end
    for _, job in ipairs(group.jobs) do
        if job.status == "open" or job.status == "active" then job.status, job.assignedId = "cancelled", nil end
    end
    group.departure, group.lifecycle = { destination = gate }, "departed"
    if SC.FactionWorld and SC.FactionWorld.onGroupRemoved then SC.FactionWorld.onGroupRemoved(group.id) end
    return true
end

function Factions.finishHouseholdMemberDeparture(group, member, kind)
    local actorId = member.actorId
    if actorId then membersByActorId[actorId] = nil end
    member.actorId, member.snapshot, member.hibernated = nil, nil, false
    member.householdLeaving, member.waking, member.spawnQueued = nil, nil, nil
    member.departed, member.departedActorId, member.departedDay = true, actorId, worldDay()
    appendBounded(group.history, { day = worldDay(), kind = kind, member = member.key, actorId = actorId }, 256)
    -- An add-on household's person moved on (user 2026-12-25).
    if group.addon and actorId and SC.PeopleStrangers then
        SC.PeopleStrangers.noteFolkLeft(group, { actorId }, "departed")
    end
    if Factions.isActiveGroup(group) and householdLivingCount(group) == 0 then
        group.departure, group.lifecycle = {}, "departed"
        -- The last resident walked out after an illness. Close the house's
        -- contract and its map marker, as an abandonment does.
        if SC.FactionContracts and SC.FactionContracts.onHouseholdDeparture then
            SC.FactionContracts.onHouseholdDeparture(group)
        end
        if SC.FactionWorld and SC.FactionWorld.onGroupRemoved then SC.FactionWorld.onGroupRemoved(group.id) end
    end
end

function Factions.releaseHouseholdRecruit(group, member)
    local gate = group.departure and group.departure.destination
    local record = member and member.actorId and SC.Registry.byId(member.actorId)
    if not gate or not Factions.memberIsPresent(member) or not member.householdLeaving
        or not record or not record.actor or not SC.Commands or not SC.Commands.releaseHouseholdRefugee then
        return false, "household_refugee_unavailable"
    end
    local _, _, z = U().position(record.actor)
    if math.floor(z or -1) ~= gate.z or U().distance(record.actor, gate) > 2 then
        return false, "household_refugee_approaching"
    end
    local ok, reason = SC.Commands.releaseHouseholdRefugee(record.actor, group.id, record.factionRole)
    if not ok then return false, reason end
    Factions.finishHouseholdMemberDeparture(group, member, "household_refugee_arrived")
    return true, "household_refugee_arrived"
end

function Factions.retireHouseholdMember(group, member, player, detached)
    if not member.householdLeaving or not Factions.memberIsPresent(member) then
        return false, "household_resident_unavailable"
    end
    local gate = group.departure and group.departure.destination
    local record = member.actorId and SC.Registry.byId(member.actorId)
    if record and record.actor then
        if gate and U().distance(record.actor, gate) <= 2 then return Factions.releaseHouseholdRecruit(group, member) end
        local actor = record.actor
        local home = group.house.bounds
        local x, y = U().position(actor)
        local inside = x and y and x >= home.x1 and x < home.x2 + 1 and y >= home.y1 and y < home.y2 + 1
        local wakeDistance = U().config("factionWakeDistance")
        if not detached and (U().distance(player, actor) < 12
            or (inside and U().distance(player, actor) <= wakeDistance)
            or (gate and U().distance(player, gate) <= 24 and U().distance(actor, gate) < wakeDistance)) then
            return false, "household_resident_still_nearby"
        end
        local stored, reason = hibernateMember(group, member, player, detached)
        if not stored then return false, reason end
    elseif member.actorId and not member.hibernated then
        if SC.Persistence and SC.Persistence.isPending and SC.Persistence.isPending(member.actorId) then
            return false, "household_resident_restoring"
        end
        -- A missing active record has no native snapshot to move to camp.
    end
    if gate and (member.hibernated or not member.actorId) then return false, "household_refugee_pending" end
    Factions.finishHouseholdMemberDeparture(group, member, "household_resident_left")
    return true, "household_resident_left"
end

function Factions.stageHouseholdRefugee(group, member, player, gate)
    if member.waking or member.spawnQueued or nowMs() < (member.spawnRetryAt or 0) then return end
    if U().distance(player, gate) > 48 or not U().gridSquare(gate.x, gate.y, gate.z) then return end
    local active = #SC.Registry.living()
    local stored = SC.Vehicle and SC.Vehicle.storedCount and SC.Vehicle.storedCount() or 0
    if active + stored + #spawnQueue + (spawnEntry and 1 or 0)
        >= (U().config("maxCompanions")) then return end
    local index, called = U().call(player, "getPlayerNum")
    local reserved = reservedSpawnPositions(group)
    for _, offset in ipairs({ { 4, 0 }, { -4, 0 }, { 0, 4 }, { 0, -4 },
        { 5, 5 }, { -5, 5 }, { -5, -5 }, { 5, -5 } }) do
        local x, y = gate.x + offset[1], gate.y + offset[2]
        local square = U().gridSquare(x, y, gate.z)
        if square and U().call(square, "isOutside") == true and U().isClearActorSpawnSquare(square)
            and not reserved[spawnPositionKey({ x = x, y = y, z = gate.z })]
            and U().canSee(player, square) == false
            and (not called or U().call(square, "isCanSee", index) ~= true) then
            if queueMemberSpawn(group, member, square, member.snapshot, group.debugCreated) then
                spawnQueue[#spawnQueue].householdRefugee, member.waking = true, true
                return
            end
        end
    end
end

function Factions.handleMissingSquare(record, player)
    local affiliation = Factions.affiliation(record)
    if not affiliation then return false, "not_a_faction_member" end
    local group = affiliation.group
    if storyHook(group.oddball, "ownsLifecycle", group.oddball) == true then
        local recovered, reason = storyHook(group.oddball, "recoverMember", group, record, player)
        if recovered == true then return true, reason or "authored_member_recovered" end
        return true, reason or "authored_recovery_deferred"
    end
    for index, member in ipairs(group.members or {}) do
        if member.actorId == record.id then
            if member.banditLeaving then return retireLeavingBandit(group, member, player, true) end
            if member.householdLeaving then return Factions.retireHouseholdMember(group, member, player, true) end
            if SC.FactionCollection and SC.FactionCollection.includes(group, member) then
                return Factions.hibernateCollector(group, member, player, true)
            end
            if SC.BanditRaidParty and SC.BanditRaidParty.includes(group, member) then
                return Factions.hibernateNightBandit(group, member, player, true)
            end
            if usesActorPosition(group, member) then
                return hibernateMember(group, member, player, true)
            end
            local square = chooseMemberSquare(group, index)
            if square and SC.Actor.recover(record.actor, square) == true then
                return true, "recovered_at_territory"
            end
            return hibernateMember(group, member, player, true)
        end
    end
    return false, "faction_member_missing"
end

local function disperseExpiredBanditCamp(group)
    if group.archetype ~= "bandit_camp" or group.discovered == true
        or group.extortionCollection ~= nil or group.nightParty ~= nil then return false end
    local createdDay = tonumber(group.createdDay)
    local createdHour = (group.bandit and group.bandit.createdHour) or (createdDay and createdDay * 24)
    -- A household's tip-off gives the player a full week to follow it up.
    local tipHour = group.life and tonumber(group.life.banditTipHour)
    if createdHour and tipHour and tipHour > createdHour then createdHour = tipHour end
    if not createdHour or worldAgeHours() - createdHour < 7 * 24 then return false end

    local hasLiving = false
    for _, member in ipairs(group.members or {}) do
        if Factions.memberIsPresent(member) then
            if member.hibernated ~= true or type(member.snapshot) ~= "table"
                or member.spawnQueued or member.waking
                or (member.actorId and SC.Registry.byId(member.actorId)) then return false end
            hasLiving = true
        end
    end
    if not hasLiving then return false end
    for _, member in ipairs(group.members) do
        if member.actorId then membersByActorId[member.actorId] = nil end
        member.actorId, member.snapshot, member.hibernated = nil, nil, nil
        member.spawnRetryAt, member.spawnFailure = nil, nil
        if Factions.memberIsPresent(member) then member.departed = true end
    end
    group.lifecycle = "dispersed"
    -- The camp has gone, so the tip-off's map note would now point at nothing.
    if SC.FactionLife and type(SC.FactionLife.forgetBanditTip) == "function" then
        SC.FactionLife.forgetBanditTip(group)
    end
    if SC.FactionWorld and type(SC.FactionWorld.onGroupRemoved) == "function" then
        SC.FactionWorld.onGroupRemoved(group.id)
    end
    return true
end

local function lifecyclePulse(group, player, remainingBudget, cursor)
    if player == nil or not group.house then return end
    cursor = cursor or {}
    if group.archetype == "barricaded_household" then
        local gate = group.departure and group.departure.destination
        cursor.departureIndex = cursor.departureIndex or 1
        while cursor.departureIndex <= #group.members do
            if not budgetAvailable(remainingBudget) then return false, "faction_lifecycle_pending", true end
            local member = group.members[cursor.departureIndex]
            cursor.departureIndex = cursor.departureIndex + 1
            if member.householdLeaving and Factions.memberIsPresent(member) then
                if gate and (member.hibernated or not member.actorId) then
                    Factions.stageHouseholdRefugee(group, member, player, gate)
                else
                    Factions.retireHouseholdMember(group, member, player)
                end
            end
        end
    end
    if group.extortionCollection and SC.FactionCollection then
        SC.FactionCollection.pulseCamp(group, player)
    end
    if not Factions.isActiveGroup(group) then return end
    if group.archetype == "bandit_camp" then
        for _, member in ipairs(group.members) do
            if member.banditLeaving == true then retireLeavingBandit(group, member, player) end
        end
        if not Factions.isActiveGroup(group) then return end
    end
    if disperseExpiredBanditCamp(group) then return end
    -- An accepted departure keeps its exact actor or snapshot. The Folk
    -- pulse below checks all viewers before retirement. Ordinary hibernation
    -- checks only the first player, and wake may recreate a lost actor.
    if group.oddball and group.oddball.addonLeaving then return end
    if storyHook(group.oddball, "ownsLifecycle", group.oddball) == true then return end
    local departed = authoredMemberDeparted(group)
    -- Old saves already in the body scene have no departure flag. Keep their
    -- story pulsing, but never recreate the living passenger beside her body.
    local reference = group.house.anchor
    local member = group.members and group.members[1]
    if usesActorPosition(group, member) then
        local record = member and member.actorId and SC.Registry.byId(member.actorId)
        if record and record.actor then
            local x, y, z = U().position(record.actor)
            reference = x and { x = x, y = y, z = z or 0 } or nil
        else
            reference = group.oddball.site.wake or group.oddball.movePost or group.oddball.site.spawn
        end
        if not reference then return end
    end
    local distance = U().distance(player, reference)
    local hibernateDistance = U().config("factionHibernationDistance")
    local wakeDistance = U().config("factionWakeDistance")
    if distance > hibernateDistance or departed then
        cursor.memberIndex = cursor.memberIndex or 1
        while cursor.memberIndex <= #(group.members or {}) do
            if not budgetAvailable(remainingBudget) then return false, "faction_lifecycle_pending", true end
            local member = group.members[cursor.memberIndex]
            cursor.memberIndex = cursor.memberIndex + 1
            if Factions.memberIsPresent(member) and not member.banditLeaving and not member.householdLeaving and member.actorId
                and not (SC.FactionCollection and SC.FactionCollection.includes(group, member))
                and not (SC.BanditRaidParty and SC.BanditRaidParty.includes(group, member))
                and SC.Registry.byId(member.actorId) then
                hibernateMember(group, member, player)
            end
        end
        if disperseExpiredBanditCamp(group) then return end
    elseif distance < wakeDistance
        and not departed
        and not (group.oddball and group.oddball.awaitingStageSite == true) then
        cursor.memberIndex = cursor.memberIndex or 1
        while cursor.memberIndex <= #(group.members or {}) do
            if not budgetAvailable(remainingBudget) then return false, "faction_lifecycle_pending", true end
            local index = cursor.memberIndex
            local member = group.members[index]
            cursor.memberIndex = cursor.memberIndex + 1
            local present = Factions.memberIsPresent(member) and not member.leavingRemoval and not member.householdLeaving
                and not (SC.FactionCollection and SC.FactionCollection.includes(group, member))
                and not (SC.BanditRaidParty and SC.BanditRaidParty.includes(group, member))
            if present and member.hibernated then
                wakeMember(group, member, player)
            elseif present and member.actorId ~= nil
                and SC.Registry.byId(member.actorId) == nil
                and member.spawnQueued ~= true
                and not (SC.Persistence and type(SC.Persistence.isPending) == "function"
                    and SC.Persistence.isPending(member.actorId)) then
                -- A valid faction document may outlive a missing/corrupt actor
                -- snapshot. Recreate that resident at its territory once the
                -- persistence queue confirms it has nothing left to restore.
                membersByActorId[member.actorId] = nil
                member.actorId = nil
                local square = chooseMemberSquare(group, index)
                if square then queueMemberSpawn(group, member, square, nil, group.debugCreated) end
            elseif present and member.actorId == nil
                and member.spawnQueued ~= true
                and nowMs() >= (tonumber(member.spawnRetryAt) or 0) then
                local square = chooseMemberSquare(group, index)
                if square then queueMemberSpawn(group, member, square, nil, group.debugCreated) end
            end
        end
    end
    if group.lifecycle == "alert" and group.standing ~= "Hostile"
        and nowMs() > (tonumber(group.alertUntil) or 0) then
        group.lifecycle = hasOpenJobs(group) and "fortifying" or "settled"
    end
end

function Factions.productionPulse(player)
    if U().config("factionEnabled") ~= true
        or productionHouseSearch and not productionHouseSearch.addon and storyBlocks("households") then
        productionHouseSearch = nil
        return false, "factions_disabled"
    end
    if not SC.Actor or type(SC.Actor.checkBridge) ~= "function" then
        return false, "actor_provider_unavailable"
    end
    local ready, providerReason = SC.Actor.checkBridge(false)
    if ready ~= true then return false, providerReason or "actor_provider_unavailable" end
    local origin = productionHouseSearch and productionHouseSearch.origin or productionCampOrigin(player)
    if not origin then
        local x, y, z = U().position(player)
        if not x then return false, "player_position_unavailable" end
        origin = { x = x, y = y, z = z or 0 }
    end
    if livingGroupCount("barricaded_household") >= 12 then
        productionHouseSearch = nil
        return false, "faction_world_cap_reached"
    end
    if livingGroupCount("barricaded_household", origin)
        >= (U().config("factionMaxHouseholds")) then
        productionHouseSearch = nil
        return false, "faction_cap_reached"
    end
    if productionHouseSearch then
        local status, house, searchReason, nextJob = Factions.pollHouseSearch(
            player, { allowSeen = false }, productionHouseSearch.job)
        productionHouseSearch.job = nextJob or productionHouseSearch.job
        if status == "pending" then return false, searchReason or "house_searching", true end
        local pending = productionHouseSearch
        productionHouseSearch = nil
        if status ~= "complete" or not house then return false, searchReason end
        local group, createReason = createRolledGroup(house, pending.memberCount, nil, pending.addon, pending.day)
        if not group then return false, createReason end
        lastWorldSpawnDay = pending.day
        return true, group.id
    end
    local day = worldDay()
    if day < (U().config("factionFirstEligibleDay")) then
        return false, "world_too_young"
    end
    if day - lastWorldSpawnDay < (U().config("factionSpawnCooldownDays")) then
        return false, "faction_spawn_cooldown"
    end
    if day == lastProductionCheckDay then return false, "daily_roll_already_made" end
    -- A waiting add-on household is made first (user, 2026-12-24).
    local template = SC.AddonGroups and SC.AddonGroups.nextRandom(day)
    if not template and storyBlocks("households") then return false, "factions_disabled" end
    lastProductionCheckDay = day
    if random(100) >= (U().config("factionDailySpawnChancePercent")) then
        return false, "daily_roll_missed"
    end
    local minimum = U().config("factionMemberMin")
    local maximum = U().config("factionMemberMax")
    local memberCount = minimum + random(maximum - minimum + 1)
    local status, house, reason, job = Factions.pollHouseSearch(player, {
        allowSeen = false, origin = origin,
    }, nil)
    if status == "pending" then
        productionHouseSearch = { job = job, day = day, memberCount = memberCount, origin = origin,
            addon = template and template.id }
        return false, reason or "house_searching", true
    end
    if status ~= "complete" or not house then return false, reason end
    local group, createReason = createRolledGroup(house, memberCount, nil, template and template.id, day)
    if not group then return false, createReason end
    lastWorldSpawnDay = day
    return true, group.id
end

local function banditMemberCount(day)
    day = math.max(0, math.floor(tonumber(day) or worldDay()))
    if day < 14 then return 1 + random(2) end
    return 2 + random(2)
end

Factions._banditMemberCountForTests = banditMemberCount

function Factions.banditProductionPulse(player)
    if U().config("banditFactionEnabled") ~= true
        or banditHouseSearch and not banditHouseSearch.addon and storyBlocks("bandits") then
        banditHouseSearch = nil
        return false, "bandit_factions_disabled"
    end
    if not SC.Actor or type(SC.Actor.checkBridge) ~= "function" then
        return false, "actor_provider_unavailable"
    end
    local ready, providerReason = SC.Actor.checkBridge(false)
    if ready ~= true then return false, providerReason or "actor_provider_unavailable" end
    if livingGroupCount("bandit_camp")
        >= (U().config("banditFactionMaxCamps")) then
        banditHouseSearch = nil
        return false, "bandit_camp_cap_reached"
    end
    if banditHouseSearch then
        local status, house, searchReason, nextJob = Factions.pollHouseSearch(player, {
            allowSeen = false,
            minimumDistance = U().config("banditFactionSpawnMinDistance"),
            maximumDistance = U().config("banditFactionSpawnMaxDistance"),
        }, banditHouseSearch.job)
        banditHouseSearch.job = nextJob or banditHouseSearch.job
        if status == "pending" then return false, searchReason or "house_searching", true end
        local pending = banditHouseSearch
        banditHouseSearch = nil
        if status ~= "complete" or not house then return false, searchReason end
        local group, createReason = createRolledGroup(house, pending.memberCount, "bandit_camp",
            pending.addon, pending.day)
        if not group then return false, createReason end
        lastBanditSpawnDay = pending.day
        return true, group.id
    end
    local day = worldDay()
    if day < (U().config("banditFactionFirstEligibleDay")) then
        return false, "world_too_young_for_bandits"
    end
    if day - lastBanditSpawnDay
        < (U().config("banditFactionSpawnCooldownDays")) then
        return false, "bandit_spawn_cooldown"
    end
    if day == lastBanditCheckDay then return false, "bandit_daily_roll_already_made" end
    -- A waiting add-on camp is made first (user, 2026-12-25).
    local template = SC.AddonGroups and SC.AddonGroups.nextRandom(day, "bandits")
    if not template and storyBlocks("bandits") then return false, "bandit_factions_disabled" end
    lastBanditCheckDay = day
    if random(100) >= (U().config("banditFactionDailySpawnChancePercent")) then
        return false, "bandit_daily_roll_missed"
    end
    local memberCount = banditMemberCount(day)
    local status, house, reason, job = Factions.pollHouseSearch(player, {
        allowSeen = false, archetype = "bandit_camp", origin = productionCampOrigin(player),
        minimumDistance = U().config("banditFactionSpawnMinDistance"),
        maximumDistance = U().config("banditFactionSpawnMaxDistance"),
    }, nil)
    if status == "pending" then
        banditHouseSearch = { job = job, day = day, memberCount = memberCount, addon = template and template.id }
        return false, reason or "house_searching", true
    end
    if status ~= "complete" or not house then return false, reason end
    local group, createReason = createRolledGroup(house, memberCount, "bandit_camp", template and template.id, day)
    if not group then return false, createReason end
    lastBanditSpawnDay = day
    return true, group.id
end

local function debugActorsReady()
    if not SC.Actor or type(SC.Actor.checkBridge) ~= "function" then
        return false, "actor_provider_unavailable"
    end
    local ready, reason = SC.Actor.checkBridge(false)
    if ready ~= true then return false, reason or "actor_provider_unavailable" end
    return true
end

local function debugHouse(player, archetype)
    return Factions.findHouse(player, {
        allowSeen = true, minimumDistance = 8, maximumDistance = 55, sampleBudget = 160,
        archetype = archetype, factionSpacing = U().config("debugFactionMinHouseDistance"),
    })
end

-- The add-on debug menu's Spawn near me (SCAddonDebug): a random add-on
-- group in a fitting house near the player, seen or not. LF's daily roll,
-- its limits and the group's days don't matter; the rest does.
function Factions.debugSpawnAddonGroup(player, id)
    if not U().debugMode() then return false, "debug_mode_required" end
    local template, blocked = SC.AddonGroups.startable(id)
    if not template then return false, blocked end
    if template.placed then return false, "placed_home" end
    local ready, reason = debugActorsReady()
    if not ready then return false, reason end
    local house, searchReason = debugHouse(player, template.archetype)
    if not house then return false, searchReason end
    local group, createReason = createGroup(house, #template.setups, true, template.archetype, nil, nil,
        { template = template })
    return group ~= nil, group and group.id or createReason
end

-- Its Remove and start over: an add-on's Folk or group leaves the world at
-- once, seen or not, and LF's record of it goes. The caller (SCOddballs,
-- SCAddonGroups) keeps anyone who joined the player and forgets the
-- appearance. Boards, a camp's stash and dropped things stay.
function Factions.debugRemoveAddonGroup(group, player)
    if not U().debugMode() then return false, "debug_mode_required" end
    if type(group) ~= "table" or groups[group.id] ~= group then return false, "group_unavailable" end
    if SC.Trade and SC.Trade.hasPendingFaction(group.id) then return false, "trade_unfinished" end
    local removed, reason = removeAddonActors(group, player, "group", true)
    if not removed then return false, reason end
    local leaving = {}
    for _, member in ipairs(group.members or {}) do
        local actorId = member.actorId
        if actorId then
            if member.alive ~= false then leaving[#leaving + 1] = actorId end
            membersByActorId[actorId] = nil
            releaseMemberJobs(group, actorId)
        end
    end
    if group.archetype == "barricaded_household" and SC.FactionContracts then
        SC.FactionContracts.onHouseholdDeparture(group)
    elseif group.archetype == "bandit_camp" and SC.FactionLife then
        SC.FactionLife.forgetBanditTip(group)
    end
    if SC.PeopleStrangers then SC.PeopleStrangers.noteFolkLeft(group, leaving, "departed") end
    rollbackGroupCreation(group)
    return true
end

function Factions.debugSpawnHousehold(player, size)
    if U().config("debugSpawnEnabled") ~= true then return false, "debug_tools_disabled" end
    local ready, providerReason = debugActorsReady()
    if not ready then return false, providerReason end
    local x, y, z = U().position(player)
    if not x then return false, "player_position_unavailable" end
    local origin = { x = x, y = y, z = z or 0 }
    if livingGroupCount("barricaded_household") >= 12 then
        return false, "faction_world_cap_reached"
    end
    if livingGroupCount("barricaded_household", origin)
        >= (U().config("factionMaxHouseholds")) then
        return false, "faction_cap_reached"
    end
    local house, reason = debugHouse(player)
    if not house then return false, reason end
    local minimum = U().config("factionMemberMin")
    local maximum = U().config("factionMemberMax")
    if size == "random" or size == nil then size = minimum + random(maximum - minimum + 1) end
    local group, createReason = createGroup(house, size, true)
    return group ~= nil, group and group.id or createReason
end

function Factions.debugSpawnBanditCamp(player, size, loadoutOverride)
    if U().config("debugSpawnEnabled") ~= true then return false, "debug_tools_disabled" end
    local ready, providerReason = debugActorsReady()
    if not ready then return false, providerReason end
    if livingGroupCount("bandit_camp")
        >= (U().config("banditFactionMaxCamps")) then
        return false, "bandit_camp_cap_reached"
    end
    local house, reason = debugHouse(player, "bandit_camp")
    if not house then return false, reason end
    if size == "random" or size == nil then size = banditMemberCount(worldDay()) end
    local group, createReason = createGroup(
        house, size, true, "bandit_camp", loadoutOverride)
    return group ~= nil, group and group.id or createReason
end

function Factions.debugSetBanditEngagement(id, engagement)
    if U().config("debugSpawnEnabled") ~= true then return false, "debug_tools_disabled" end
    local group = groups[id]
    if not group or group.archetype ~= "bandit_camp" then
        return false, "bandit_camp_unavailable"
    end
    if SC.BanditEncounter and SC.BanditEncounter.debugSet then
        return SC.BanditEncounter.debugSet(group, engagement)
    end
    if engagement ~= "unaware" and engagement ~= "challenging"
        and engagement ~= "attacking" then return false, "invalid_bandit_engagement" end
    ensureBanditState(group)
    group.bandit.engagement = engagement
    if engagement == "unaware" then
        group.bandit.attackedHour, group.bandit.engagedHour = nil, nil
    elseif engagement == "attacking" then
        group.bandit.engagedHour = worldAgeHours()
    end
    return true, engagement
end

function Factions.debugStartBanditPatrol(id)
    if U().config("debugSpawnEnabled") ~= true then return false, "debug_tools_disabled" end
    local group = groups[id]
    if not group or group.archetype ~= "bandit_camp" then
        return false, "bandit_camp_unavailable"
    end
    ensureBanditState(group)
    group.bandit.patrolMemberKey = nil
    group.bandit.patrolStartedHour = nil
    group.bandit.patrolReturnHour = nil
    group.bandit.patrolPhase = nil
    group.bandit.nextPatrolHour = 0
    return true, "bandit_patrol_due"
end

function Factions.debugSpawnLone(player)
    return Factions.debugSpawnHousehold(player, 1)
end

function Factions.debugDelete(id)
    if U().config("debugSpawnEnabled") ~= true then return false, "debug_tools_disabled" end
    local group = groups[id]
    if not group or group.debugCreated ~= true then return false, "only_debug_groups_can_be_deleted" end
    if group.recruitment and group.recruitment.status == "trial" then
        return false, "cannot_delete_household_during_recruitment_trial"
    end
    for _, member in ipairs(group.members or {}) do
        local record = member.actorId and SC.Registry.byId(member.actorId) or nil
        if record and record.actor then
            local removed, reason = SC.Actor.remove(record.actor)
            if not removed then return false, reason end
        end
        membersByActorId[member.actorId] = nil
    end
    groups[id] = nil
    for index = #groupOrder, 1, -1 do
        if groupOrder[index] == id then table.remove(groupOrder, index) end
    end
    if SC.FactionWorld and type(SC.FactionWorld.onGroupRemoved) == "function" then
        SC.FactionWorld.onGroupRemoved(id)
    end
    return true, "debug_group_deleted"
end

function Factions.debugAdvanceJob(id)
    if U().config("debugSpawnEnabled") ~= true then return false, "debug_tools_disabled" end
    local group = groups[id]
    if not group then return false, "faction_unavailable" end
    for _, job in ipairs(group.jobs or {}) do
        if job.status ~= "completed" then
            job.status, job.completedDay = "completed", worldDay()
            return true, job.id
        end
    end
    return false, "no_open_fortification_job"
end

function Factions.debugForceRequest(id, kind)
    if U().config("debugSpawnEnabled") ~= true then return false, "debug_tools_disabled" end
    local group = groups[id]
    local definition = requestDefinitions[kind]
    if not group or not definition then return false, "invalid_request_kind" end
    group.request = {
        kind = kind, label = definition.label,
        required = stableCopy(definition.required, 3), reward = stableCopy(definition.reward, 3),
        status = "available", rewardReserved = true, createdDay = worldDay(),
    }
    return true, kind
end

function Factions.debugSetBarter(id, unlocked)
    if U().config("debugSpawnEnabled") ~= true then return false, "debug_tools_disabled" end
    local group = groups[id]
    if not group then return false, "faction_unavailable" end
    if not Factions.supports(group, "trade") then return false, "faction_does_not_trade" end
    group.barterUnlocked = unlocked == true
    if unlocked == true and group.request then group.request.status = "completed" end
    return true, unlocked == true and "barter_unlocked" or "barter_locked"
end

local legacyStashScans = setmetatable({}, { __mode = "k" })

function Factions.restockHousehold(group, player, current)
    local stash = SC.HouseholdStash
    if not stash or not Factions.isActiveGroup(group) or group.archetype ~= "barricaded_household" then return end
    local house = group.house
    if not U().gridSquare(house.anchor.x, house.anchor.y, house.anchor.z or 0) then return end
    local scan = legacyStashScans[group]
    if scan and current < (scan.retryAt or 0) then return end
    local lost = scan and scan.lost
    if lost and lost ~= group.stash then scan, lost = nil, nil end
    if not group.stash or lost then
        scan = scan or { index = 0 }
        legacyStashScans[group] = scan
        local home = house.bounds
        local height, width = home.y2 - home.y1 + 1, home.x2 - home.x1 + 1
        local area = height * width
        for _ = 1, 12 do
            if scan.index >= 3 * area then
                if not stash.choose(group, scan.best, lost) then
                    scan.index, scan.best, scan.preference, scan.retryAt = 0, nil, nil, current + 30000
                    return
                end
                break
            end
            local offset = scan.index % area
            local x, y, z = home.x1 + math.floor(offset / height), home.y1 + offset % height,
                math.floor(scan.index / area)
            scan.index = scan.index + 1
            local square = U().gridSquare(x, y, z)
            local actual = square and boundsFor(buildingAt(square))
            if actual and actual.x1 == home.x1 and actual.x2 == home.x2
                and actual.y1 == home.y1 and actual.y2 == home.y2 then
                U().squareObjects(square, function(object, index)
                    local container, called = U().call(object, "getContainer")
                    if not called or not container then return end
                    local kind = string.lower(containerType(container))
                    local preference = questContainerPreference[kind] or 20
                    if not stashExcludedContainers[kind] and (not scan.best or preference < scan.preference) then
                        scan.best, scan.preference = { x = x, y = y, z = z, objectIndex = index,
                            containerType = kind }, preference
                    end
                end, 64)
            end
        end
    end
    -- Still looking for the replacement.
    if not group.stash or group.stash == lost then return end
    local okay, reason = stash.restock(group, worldDay(), player)
    if reason == "household_stash_missing" then
        -- The furniture is gone: picked up, moved or broken. Make sure on a
        -- second look half a minute later, then search the house for another
        -- shelf. A stash trade still under way settles on the old record first.
        local pending = SC.Trade and type(SC.Trade.hasPendingFaction) == "function"
            and SC.Trade.hasPendingFaction(group.id)
        if scan and scan.missingSince and not pending then
            legacyStashScans[group] = { index = 0, lost = group.stash }
        else
            legacyStashScans[group] = { retryAt = current + 30000, missingSince = scan and scan.missingSince or current }
        end
    elseif not okay and reason ~= "household_stock_current" then
        legacyStashScans[group] = { retryAt = current + 30000 }
    else
        legacyStashScans[group] = nil
    end
end

local function seedBanditStash(group)
    if group.archetype ~= "bandit_camp" or not SC.BanditToll then return end
    local bandit = group.bandit
    local actor
    for _, member in ipairs(group.members) do
        if Factions.memberIsPresent(member) and not member.hibernated and not member.banditLeaving then
            local row = member.actorId and SC.Registry.byId(member.actorId)
            if row and row.actor and not U().isDead(row.actor) then actor = row.actor break end
        end
    end
    if not actor then return end
    if not (bandit.stash and bandit.stash.locator) then
        -- Older camps never chose a container. Check a few loaded interior
        -- squares per pass and keep the best storage seen, ranked like a new
        -- camp's choice. Appliances and bins never qualify. At the end of the
        -- house take the best one, or look again later.
        local scan = legacyStashScans[group] or {index = 1}
        legacyStashScans[group] = scan
        if nowMs() < (scan.retryAt or 0) then return end
        local interior = group.house.interior
        for _ = 1, 12 do
            local point = interior[scan.index]
            if not point then
                if scan.best then
                    bandit.stash = bandit.stash or {}
                    bandit.stash.locator = scan.best.locator
                    legacyStashScans[group] = nil
                else
                    scan.index, scan.retryAt = 1, nowMs() + 30000
                end
                break
            end
            scan.index = scan.index + 1
            local square = U().gridSquare(point.x, point.y, point.z)
            local building = buildingAt(square)
            local bounds = building and boundsFor(building)
            local home = group.house.bounds
            if bounds and bounds.x1 == home.x1 and bounds.y1 == home.y1
                and bounds.x2 == home.x2 and bounds.y2 == home.y2 then
                local okay, objects = invoke(square, "getObjects")
                if okay and objects then
                    for index = 0, math.min(63, listSize(objects) - 1) do
                        local container = U().call(listGet(objects, index), "getContainer")
                        local kind = container and string.lower(containerType(container)) or ""
                        if container and not stashExcludedContainers[kind] then
                            local preference = questContainerPreference[kind] or 20
                            if not scan.best or preference < scan.best.preference then
                                scan.best = { preference = preference, locator = {
                                    x = point.x, y = point.y, z = point.z, objectIndex = index,
                                    containerType = kind ~= "" and kind or nil } }
                            end
                        end
                    end
                end
            end
        end
    end
    if bandit.stash and bandit.stash.locator then SC.BanditToll.seedStash(group, actor) end
end


local function pulseBackground(player, current, remainingBudget)
    current = current or nowMs()
    -- A pending native spawn gets its bounded poll even if optional work used
    -- this frame's allowance. The queue itself retains exact member ownership.
    pollSpawn(player)
    local pulse = backgroundPulse
    if not pulse or pulse.orderRef ~= groupOrder then
        pulse = { order = {}, orderRef = groupOrder, groupIndex = 1, groupPhase = 1, phase = "observations", lifecycle = {} }
        for _, id in ipairs(groupOrder) do pulse.order[#pulse.order + 1] = id end
        backgroundPulse = pulse
    end
    local function pending(reason)
        backgroundCount("faction_background_yield")
        return false, reason or "faction_background_pending", true
    end
    if pulse.phase == "observations" then
        local _, reason, incomplete = observeContainerTransfers(current, remainingBudget, pulse)
        if incomplete then return pending(reason) end
        if SC.AddonGroups and SC.AddonGroups.tell then SC.AddonGroups.tell() end
        pulse.phase = "groups"
    end
    while pulse.phase == "groups" and pulse.groupIndex <= #pulse.order do
        if not budgetAvailable(remainingBudget) then return pending() end
        local group = groups[pulse.order[pulse.groupIndex]]
        local incomplete
        if group then
            local live = Factions.isActiveGroup(group)
            if group.oddball and SC.Oddballs and type(SC.Oddballs.isMissingAddon) == "function"
                and SC.Oddballs.isMissingAddon(group) then
                SC.Oddballs.pulseMissingAddon(group, player, current)
                pulse.groupPhase = 5
            elseif group.addon and SC.AddonGroups and pulse.groupPhase == 1
                and SC.AddonGroups.pulseGroup(group, player, current) ~= true then
                -- A missing add-on's household only waits to leave.
                pulse.groupPhase = 5
            elseif pulse.groupPhase == 1 then
                local _, _, more = lifecyclePulse(group, player, remainingBudget, pulse.lifecycle)
                incomplete = more
            elseif pulse.groupPhase == 2 and live and group.oddball == nil
                and SC.FactionLife and SC.FactionLife.pulseGroup then
                local _, _, more = SC.FactionLife.pulseGroup(group, player, current, remainingBudget)
                incomplete = more
            elseif pulse.groupPhase == 3 and live and group.oddball == nil
                and Factions.supports(group, "social") and SC.FactionContracts and SC.FactionContracts.pulseGroup then
                SC.FactionContracts.pulseGroup(group, player, current)
            elseif pulse.groupPhase == 4 and Factions.supports(group, "recruitment")
                and SC.FactionRecruitment and SC.FactionRecruitment.pulseGroup then
                SC.FactionRecruitment.pulseGroup(group, player, current)
            elseif pulse.groupPhase == 5 and group.archetype == "bandit_camp" then
                if live then seedBanditStash(group) end
                if SC.BanditRaids and SC.BanditRaids.pulse then SC.BanditRaids.pulse(group, player, current) end
                local toll = SC.BanditToll
                if toll and toll.resumeRefund then
                    local holder = group.bandit.refund and group.bandit or group.bandit.demand
                    if holder and holder.refund then toll.resumeRefund(player, holder) end
                end
            elseif pulse.groupPhase == 5 and live and group.archetype == "barricaded_household" then
                local extortion = SC.FactionExtortion
                if extortion and extortion.pulse then
                    local _, _, more = extortion.pulse(group, player, current, remainingBudget)
                    incomplete = more
                end
                if not incomplete then Factions.restockHousehold(group, player, current) end
            elseif pulse.groupPhase == 5 and live and type(group.oddball) == "table"
                and SC.Oddballs and SC.Oddballs.pulseGroup then
                local _, _, more = SC.Oddballs.pulseGroup(group, player, current, remainingBudget)
                incomplete = more
            end
        end
        if incomplete then return pending() end
        backgroundCount("faction_background_group_phase_" .. pulse.groupPhase)
        pulse.groupPhase = pulse.groupPhase + 1
        if not group or pulse.groupPhase > 5 then
            pulse.groupIndex, pulse.groupPhase, pulse.lifecycle = pulse.groupIndex + 1, 1, {}
        end
    end
    if pulse.phase == "groups" then pulse.phase = "households" end
    while pulse.phase ~= "done" do
        if not budgetAvailable(remainingBudget) then return pending() end
        if pulse.phase == "households" then
            pulse.productionDue = not Factions._nextProductionAt or current >= Factions._nextProductionAt
            if pulse.productionDue then
                local _, _, more = Factions.productionPulse(player)
                if more and type(remainingBudget) == "function" then return pending("house_searching") end
            end
            pulse.phase = "bandits"
        elseif pulse.phase == "bandits" then
            if pulse.productionDue then
                local _, _, more = Factions.banditProductionPulse(player)
                if more and type(remainingBudget) == "function" then return pending("house_searching") end
                Factions._nextProductionAt = current + (U().config("factionProductionCheckIntervalMs"))
            end
            pulse.phase = "world"
        elseif pulse.phase == "world" then
            if SC.FactionWorld and type(SC.FactionWorld.pulse) == "function" then
                local _, reason, more = SC.FactionWorld.pulse(worldAgeHours(), remainingBudget)
                if more then return pending(reason) end
            end
            pulse.phase = "placed"
        elseif pulse.phase == "placed" then
            -- Placed Folk wake at their homes before the random pool
            -- rolls; both share the one pending first spawn.
            if SC.PlacedSites and type(SC.PlacedSites.pulse) == "function" then
                SC.PlacedSites.pulse(player, current)
            end
            pulse.phase = "oddballs"
        else
            if SC.Oddballs and type(SC.Oddballs.pulse) == "function" then
                local _, reason, more = SC.Oddballs.pulse(player, current, remainingBudget)
                if more then return pending(reason) end
            end
            pulse.phase = "done"
        end
    end
    backgroundPulse = nil
    backgroundCount("faction_background_complete")
    return true, "faction_background_complete", false
end

function Factions.pulse(player, current, remainingBudget)
    local previous = pulseRemainingBudget
    pulseRemainingBudget = remainingBudget
    local okay, result, reason, pending = pcall(pulseBackground, player, current, remainingBudget)
    pulseRemainingBudget = previous
    if not okay then error(result, 0) end
    return result, reason, pending
end

function Factions.savedGroupLimit() return MAX_SAVED_GROUPS end

function Factions.export()
    local orderCopy, orderReason = stableCopy(groupOrder, 3, { count = 256 })
    if orderCopy == nil then return nil, orderReason end
    local result = {
        schema = SCHEMA, sequence = sequence,
        order = orderCopy, groups = {},
    }
    -- Lua's common `condition and value or fallback` idiom cannot produce nil:
    -- the nil immediately selects the fallback and used to leak -math.huge into
    -- the JSON save document. Omit unset days explicitly so persistence remains
    -- finite and restore can map the absent fields back to its internal sentinel.
    if lastWorldSpawnDay ~= -math.huge then
        result.lastWorldSpawnDay = lastWorldSpawnDay
    end
    if lastProductionCheckDay ~= -math.huge then
        result.lastProductionCheckDay = lastProductionCheckDay
    end
    if lastBanditSpawnDay ~= -math.huge then result.lastBanditSpawnDay = lastBanditSpawnDay end
    if lastBanditCheckDay ~= -math.huge then result.lastBanditCheckDay = lastBanditCheckDay end
    for _, id in ipairs(groupOrder) do
        local group = groups[id]
        if group then
            local copy, copyReason = stableCopy(group, SAVED_GROUP_DEPTH, { count = 131072 })
            if copy == nil then
                return nil, "faction " .. tostring(id) .. " export failed: "
                    .. tostring(copyReason)
            else
                -- Save time spent inside, including play since the last decision.
                -- Before the first decision after load the copy already has it.
                if copy.trespassStartedAt ~= nil then
                    local played = U().playMs and U().playMs() or nowMs()
                    copy.trespassElapsedMs = math.max(0, played - copy.trespassStartedAt)
                    copy.trespassStartedAt = nil
                end
                -- Active native actors are captured transactionally by
                -- SCPersistence.factionActors. Only hibernated snapshots live
                -- inside faction state.
                for _, member in ipairs(copy.members or {}) do
                    local source
                    for _, original in ipairs(group.members or {}) do
                        if original.key == member.key then source = original break end
                    end
                    if source and source.hibernated ~= true then member.snapshot = nil end
                    member.spawnQueued = nil
                    member.waking = nil
                    member.spawnRetryAt = nil
                    member.spawnFailure = nil
                end
                if copy.life then
                    copy.life.nextPulseAt = nil
                    if copy.life.representative then
                        copy.life.representative.requested = false
                        copy.life.representative.state = "inside"
                        copy.life.representative.memberKey = nil
                        copy.life.representative.greetedVisit = nil
                    end
                end
                if copy.social then copy.social.nextPulseAt = nil end
                if copy.recruitment then copy.recruitment.nextPulseAt = nil end
                result.groups[id] = copy
            end
        end
    end
    return result
end

local finiteNumber = SC.StableValue.isFinite

local function restoreFailure(path, detail)
    return false, "invalid faction state at " .. tostring(path) .. ": " .. tostring(detail)
end

local function denseArray(value, path, minimum, maximum)
    return SC.StableValue.denseArray(value, path, restoreFailure, maximum, minimum)
end

local function validPosition(value, path, requireObject)
    if type(value) ~= "table" then return restoreFailure(path, "expected position") end
    if not finiteNumber(value.x) then return restoreFailure(path .. ".x", "expected finite number") end
    if not finiteNumber(value.y) then return restoreFailure(path .. ".y", "expected finite number") end
    if not finiteNumber(value.z or 0) then return restoreFailure(path .. ".z", "expected finite number") end
    if requireObject == true and (not finiteNumber(value.objectIndex)
        or value.objectIndex < 0
        or value.objectIndex ~= math.floor(value.objectIndex)) then
        return restoreFailure(path .. ".objectIndex", "expected non-negative integer")
    end
    return true
end

local function validRecordArray(value, path, maximum)
    local okay, countOrReason = denseArray(value, path, 0, maximum)
    if not okay then return false, countOrReason end
    for index = 1, countOrReason do
        if type(value[index]) ~= "table" then
            return restoreFailure(path .. "[" .. tostring(index) .. "]", "expected record")
        end
    end
    return true, countOrReason
end

-- Helpers handed to an encounter module's own save checks
-- (SC.Oddballs.storyRules), so they report with this restore's wording.
local saveKit = {
    fail = restoreFailure,
    finite = finiteNumber,
    denseArray = denseArray,
    position = validPosition,
    positionKey = function(position) return spawnPositionKey(position) end,
}

-- A dense list of minimum..maximum positions. options.object requires saved
-- object indexes; options.accept(position, positionPath) adds the encounter's
-- own test; options.duplicate names a repeated position, and options.seen
-- holds keys that are already taken.
function saveKit.positions(list, listPath, minimum, maximum, options)
    options = options or {}
    local okay, count = denseArray(list, listPath, minimum, maximum)
    if not okay then return false, count end
    local seen = options.seen or {}
    for index = 1, count do
        local position = list[index]
        local positionPath = listPath .. "[" .. tostring(index) .. "]"
        local valid, reason = validPosition(position, positionPath, options.object == true)
        if not valid then return false, reason end
        if options.accept then
            valid, reason = options.accept(position, positionPath)
            if not valid then return false, reason end
        end
        if options.duplicate then
            local key = spawnPositionKey(position)
            if seen[key] then return restoreFailure(positionPath, options.duplicate) end
            seen[key] = true
        end
    end
    return true, count
end

-- A door or window saved with its object index and the expected kind.
function saveKit.opening(value, openingPath, kind, detail)
    local valid, reason = validPosition(value, openingPath, true)
    if not valid then return false, reason end
    if value.kind ~= kind then return restoreFailure(openingPath .. ".kind", detail) end
    return true
end

-- An animal encounter's exact number of distinct posts on one floor.
function saveKit.animalPosts(story, storyPath, count, floor)
    floor = floor or 0
    return saveKit.positions(story.site.animalSpawns, storyPath .. ".site.animalSpawns",
        count, count, {
            duplicate = "duplicate animal position",
            accept = function(position, positionPath)
                if position.z ~= floor then
                    return restoreFailure(positionPath .. ".z", "animal post on wrong floor")
                end
                return true
            end,
        })
end

-- The encounter's own checks. A module that throws is a failed check, never
-- an error out of the restore.
local function encounterSaveValid(rules, story, path)
    local storyPath = path .. ".oddball"
    for field in pairs(SC.Oddballs.claimedSiteFields()) do
        if story.site[field] ~= nil
            and not (type(rules.claims) == "table" and rules.claims[field] == true) then
            return restoreFailure(storyPath .. ".site." .. field, "kept by another encounter")
        end
    end
    if type(rules.validate) ~= "function" then return true end
    local called, valid, reason = pcall(rules.validate, story, storyPath, saveKit)
    if not called then
        return restoreFailure(storyPath, "encounter check failed: " .. tostring(valid))
    end
    if valid ~= true then
        return false, reason or select(2, restoreFailure(storyPath, "encounter check failed"))
    end
    return true
end

local addonFields = { id = true }
local function unexpectedKey(value, allowed)
    for key in pairs(value) do
        if not allowed[key] then return true end
    end
    return false
end

local function validGroup(source, id, path)
    path = path or ("$.factions.groups[" .. tostring(id) .. "]")
    if type(source) ~= "table" or source.id ~= id
        or type(id) ~= "string" or #id < 8 or #id > 96
        or type(source.name) ~= "string" or #source.name < 1 or #source.name > 96
        or archetypeProfiles[source.archetype] == nil
        or not lifecycleValues[source.lifecycle]
        or not standingValues[source.standing]
        or type(source.house) ~= "table" or type(source.location) ~= "table" then
        return restoreFailure(path, "invalid group header")
    end
    if source.lifecycle == "dispersed"
        and (source.archetype ~= "bandit_camp" or source.discovered == true) then
        return restoreFailure(path .. ".lifecycle", "invalid dispersed camp")
    end
    if source.lifecycle == "departed" then
        if source.archetype ~= "barricaded_household" or type(source.departure) ~= "table" then
            return restoreFailure(path .. ".departure", "invalid departed household")
        end
        if source.departure.destination ~= nil then
            local okay, reason = validPosition(source.departure.destination, path .. ".departure.destination", false)
            if not okay then return false, reason end
        end
    elseif source.departure ~= nil then
        return restoreFailure(path .. ".departure", "departure outside a departed household")
    end
    if source.stash ~= nil and (not SC.HouseholdStash or not SC.HouseholdStash.validate(source)) then
        return restoreFailure(path .. ".stash", "invalid household stash")
    end
    local isOddball = type(source.archetype) == "string"
        and source.archetype:match("^oddball_") ~= nil
    if isOddball ~= (type(source.oddball) == "table") then
        return restoreFailure(path .. ".oddball", "odd encounter type mismatch")
    end
    -- An add-on household or camp: the add-on's qualified group ID only.
    local addon = source.addon
    if addon ~= nil and (type(addon) ~= "table"
        or (source.archetype ~= "barricaded_household" and source.archetype ~= "bandit_camp")
        or not SC.StableValue.isAddonKind(addon.id) or unexpectedKey(addon, addonFields)) then
        return restoreFailure(path .. ".addon", "invalid add-on group")
    end
    if isOddball then
        local story = source.oddball
        if type(story.id) ~= "string" or #story.id < 3 or #story.id > 96
            or type(story.stage) ~= "string" or #story.stage > 64
            or type(story.site) ~= "table"
            or (story.spawned ~= nil and type(story.spawned) ~= "boolean")
            or (story.kitSeeded ~= nil and type(story.kitSeeded) ~= "boolean")
            or (story.captives ~= nil and type(story.captives) ~= "boolean")
            or (story.recruitment ~= nil and type(story.recruitment) ~= "boolean")
            or (story.trade ~= nil and type(story.trade) ~= "boolean")
            or (story.roomGuardDone ~= nil
                and type(story.roomGuardDone) ~= "boolean") then
            return restoreFailure(path .. ".oddball", "invalid odd encounter state")
        end
        -- What only one encounter saves is checked by that encounter's module.
        -- A story whose module is not loaded gets only the checks every
        -- encounter shares, including a resident or roamer site.
        local rules = SC.Oddballs and type(SC.Oddballs.storyRules) == "function"
            and SC.Oddballs.storyRules(story.id) or nil
        local kind = story.site.kind
        if kind ~= "resident" and kind ~= "roamer"
            and not (rules and rules.siteKind ~= nil and rules.siteKind == kind) then
            return restoreFailure(path .. ".oddball.site.kind", "invalid site kind for " .. story.id)
        end
        if story.addonActorId ~= nil and (not SC.StableValue.isAddonKind(story.id)
            or not SC.Registry.isValidId(story.addonActorId)) then
            return restoreFailure(path .. ".oddball.addonActorId", "invalid add-on person")
        end
        if story.addonLeaving ~= nil then
            local member = type(source.members) == "table" and source.members[1]
            local state = type(source.recruitment) == "table" and source.recruitment.status
            if not SC.StableValue.isAddonKind(story.id) or story.spawned ~= true
                or not Factions.isActiveGroup(source) or not Factions.memberIsPresent(member)
                or source.members[2] or not SC.Registry.isValidId(story.addonLeaving)
                or story.addonLeaving ~= member.actorId
                or story.addonActorId and story.addonActorId ~= story.addonLeaving
                or state == "candidate" or state == "trial" or state == "joined" or state == "dead" then
                return restoreFailure(path .. ".oddball.addonLeaving", "invalid add-on departure")
            end
        end
        if story.roomGuardElapsedMs ~= nil
            and (not finiteNumber(story.roomGuardElapsedMs)
                or story.roomGuardElapsedMs < 0
                or story.roomGuardElapsedMs > 300000) then
            return restoreFailure(path .. ".oddball.roomGuardElapsedMs",
                "expected 0..300000 milliseconds")
        end
        local siteOkay, siteReason = validPosition(story.site.anchor,
            path .. ".oddball.site.anchor", false)
        if not siteOkay then return false, siteReason end
        siteOkay, siteReason = validPosition(story.site.spawn,
            path .. ".oddball.site.spawn", false)
        if not siteOkay then return false, siteReason end
        if story.movePost ~= nil and (not SC.StableValue.isAddonKind(story.id)
            or not SC.StableValue.copyMovePost(story.movePost)) then
            return restoreFailure(path .. ".oddball.movePost", "invalid Folk post")
        end
        if story.site.wake ~= nil and SC.StableValue.isAddonKind(story.id)
            and not SC.StableValue.copyMovePost(story.site.wake) then
            return restoreFailure(path .. ".oddball.site.wake", "invalid Folk wake tile")
        end
        -- Encounter site fields that are a single position when present
        -- (SC.Oddballs.siteFields, position = true).
        for _, entry in ipairs(SC.Oddballs and type(SC.Oddballs.siteFields) == "function"
            and SC.Oddballs.siteFields() or {}) do
            local field = entry.field
            if entry.position == true and story.site[field] ~= nil then
                siteOkay, siteReason = validPosition(story.site[field],
                    path .. ".oddball.site." .. field, false)
                if not siteOkay then return false, siteReason end
            end
        end
        if rules then
            local encounterOkay, encounterReason = encounterSaveValid(rules, story, path)
            if not encounterOkay then return false, encounterReason end
        end
        if story.site.coop ~= nil
            and story.site.coop.enclosed ~= nil
            and type(story.site.coop.enclosed) ~= "boolean" then
            return restoreFailure(path .. ".oddball.site.coop.enclosed",
                "expected boolean")
        end
        if story.animals ~= nil then
            if type(story.animals) ~= "table"
                or type(story.animals.slots) ~= "table" then
                return restoreFailure(path .. ".oddball.animals",
                    "invalid native animal ledger")
            end
            local validSlots, slotCount = denseArray(story.animals.slots,
                path .. ".oddball.animals.slots", 0, 10)
            if not validSlots then return false, slotCount end
            for index = 1, slotCount do
                local animal = story.animals.slots[index]
                local animalPath = path .. ".oddball.animals.slots["
                    .. tostring(index) .. "]"
                if type(animal) ~= "table" or not finiteNumber(animal.id)
                    or animal.id < 0 or animal.id ~= math.floor(animal.id)
                    or (animal.onlineId ~= nil and (not finiteNumber(animal.onlineId)
                        or animal.onlineId < -32768 or animal.onlineId > 32767
                        or animal.onlineId == -1
                        or animal.onlineId ~= math.floor(animal.onlineId)))
                    or type(animal.name) ~= "string" or #animal.name > 80
                    or type(animal.kind) ~= "string"
                    or type(animal.breed) ~= "string"
                    or (animal.dead ~= nil and type(animal.dead) ~= "boolean") then
                    return restoreFailure(animalPath, "invalid named animal")
                end
                siteOkay, siteReason = validPosition(animal,
                    animalPath, false)
                if not siteOkay then return false, siteReason end
            end
        end
        if story.captives == true then
            local cells, cellCount = denseArray(story.site.captiveSpawns,
                path .. ".oddball.site.captiveSpawns", 1, 2)
            if not cells then return false, cellCount end
            local seen = { [spawnPositionKey(story.site.spawn)] = true }
            for index = 1, cellCount do
                local position = story.site.captiveSpawns[index]
                local cellPath = path .. ".oddball.site.captiveSpawns["
                    .. tostring(index) .. "]"
                local valid, validReason = validPosition(position, cellPath, false)
                if not valid then return false, validReason end
                local key = spawnPositionKey(position)
                if seen[key] then return restoreFailure(cellPath, "duplicate captive cell") end
                seen[key] = true
            end
        elseif story.site.captiveSpawns ~= nil then
            return restoreFailure(path .. ".oddball.site.captiveSpawns",
                "cells without captive encounter")
        end
        if story.site.memberSpawns ~= nil then
            if story.captives == true then
                return restoreFailure(path .. ".oddball.site.memberSpawns",
                    "member posts conflict with captives")
            end
            local posts, postCount = denseArray(story.site.memberSpawns,
                path .. ".oddball.site.memberSpawns", 2, 4)
            if not posts then return false, postCount end
            local seen = {}
            for index = 1, postCount do
                local position = story.site.memberSpawns[index]
                local postPath = path .. ".oddball.site.memberSpawns["
                    .. tostring(index) .. "]"
                local valid, validReason = validPosition(position, postPath, false)
                if not valid then return false, validReason end
                local key = spawnPositionKey(position)
                if seen[key] or index == 1
                    and key ~= spawnPositionKey(story.site.spawn) then
                    return restoreFailure(postPath, "duplicate or mismatched member post")
                end
                seen[key] = true
            end
        end
        if story.site.mailTargets ~= nil then
            local targets, targetCount = denseArray(story.site.mailTargets,
                path .. ".oddball.site.mailTargets", 3, 3)
            if not targets then return false, targetCount end
            local seen = {}
            for index = 1, targetCount do
                local target = story.site.mailTargets[index]
                local targetPath = path .. ".oddball.site.mailTargets["
                    .. tostring(index) .. "]"
                local valid, validReason = validPosition(target, targetPath, false)
                if not valid then return false, validReason end
                if type(target.label) ~= "string" or #target.label > 160
                    or type(target.houseId) ~= "string" or #target.houseId > 128
                    or seen[target.houseId] then
                    return restoreFailure(targetPath, "invalid mail destination")
                end
                seen[target.houseId] = true
            end
        end
    end
    if source.archetype == "bandit_camp" then
        local bandit = source.bandit
        if type(bandit) ~= "table" or bandit.schema ~= 1
            or (bandit.threatTier ~= "melee" and bandit.threatTier ~= "mixed"
                and bandit.threatTier ~= "armed")
            or (bandit.engagement ~= "unaware" and bandit.engagement ~= "challenging"
                and bandit.engagement ~= "attacking" and bandit.engagement ~= "demanding"
                and bandit.engagement ~= "paid" and bandit.engagement ~= "grudge")
            or (bandit.createdHour ~= nil and not finiteNumber(bandit.createdHour))
            or not finiteNumber(bandit.nextPatrolHour)
            or not finiteNumber(bandit.patrolSerial) then
            return restoreFailure(path .. ".bandit", "invalid bandit state")
        end
        local encounter = SC.BanditEncounter
        if encounter then
            local valid, reason = encounter.validate(source)
            if not valid then return restoreFailure(path .. ".bandit", reason or "invalid encounter") end
        end
        local toll = SC.BanditToll
        if toll and bandit.demand ~= nil and not toll.validateDemand(bandit.demand) then
            return restoreFailure(path .. ".bandit.demand", "invalid toll demand")
        end
        if toll and bandit.drop ~= nil and not toll.validateDrop(bandit.drop) then
            return restoreFailure(path .. ".bandit.drop", "invalid toll drop")
        end
        if toll and bandit.refund ~= nil and not toll.validateDrop(bandit.refund) then
            return restoreFailure(path .. ".bandit.refund", "invalid toll rollback receipt")
        end
        if toll and bandit.stash ~= nil and not toll.validateStash(bandit.stash) then
            return restoreFailure(path .. ".bandit.stash", "invalid stash")
        end
    end
    local okay, reason = validPosition(source.house.anchor, path .. ".house.anchor", false)
    if not okay then return false, reason end
    okay, reason = validPosition(source.location.coordinates,
        path .. ".location.coordinates", false)
    if not okay then return false, reason end
    if source.location.streetLookupComplete ~= nil
        and type(source.location.streetLookupComplete) ~= "boolean" then
        return restoreFailure(path .. ".location.streetLookupComplete",
            "expected boolean")
    end
    local nearestStreet = source.location.nearestStreet
    if nearestStreet ~= nil then
        if type(nearestStreet) ~= "table" or type(nearestStreet.name) ~= "string"
            or #nearestStreet.name < 1 or #nearestStreet.name > 128
            or not finiteNumber(nearestStreet.distance)
            or tonumber(nearestStreet.distance) < 0
            or not finiteNumber(nearestStreet.x) or not finiteNumber(nearestStreet.y)
            or (nearestStreet.source ~= nil and type(nearestStreet.source) ~= "string") then
            return restoreFailure(path .. ".location.nearestStreet",
                "invalid nearest-street record")
        end
    end
    if type(source.house.bounds) ~= "table" then
        return restoreFailure(path .. ".house.bounds", "expected bounds")
    end
    for _, field in ipairs({ "x1", "y1", "x2", "y2" }) do
        if not finiteNumber(source.house.bounds[field]) then
            return restoreFailure(path .. ".house.bounds." .. field, "expected finite number")
        end
    end
    if tonumber(source.house.bounds.x1) > tonumber(source.house.bounds.x2)
        or tonumber(source.house.bounds.y1) > tonumber(source.house.bounds.y2) then
        return restoreFailure(path .. ".house.bounds", "inverted bounds")
    end
    okay, reason = denseArray(source.house.interior, path .. ".house.interior", 1, 16384)
    if not okay then return false, reason end
    for index = 1, reason do
        local pointOkay, pointReason = validPosition(source.house.interior[index],
            path .. ".house.interior[" .. tostring(index) .. "]", false)
        if not pointOkay then return false, pointReason end
    end
    local openingCount
    okay, openingCount = denseArray(source.house.openings, path .. ".house.openings", 0, 4096)
    if not okay then return false, openingCount end
    for index = 1, openingCount do
        local opening = source.house.openings[index]
        local openingPath = path .. ".house.openings[" .. tostring(index) .. "]"
        local openingOkay, openingReason = validPosition(opening, openingPath, true)
        if not openingOkay then return false, openingReason end
        if opening.kind ~= "door" and opening.kind ~= "window" then
            return restoreFailure(openingPath .. ".kind", "invalid opening kind")
        end
    end
    if source.house.primaryEntry ~= nil then
        okay, reason = validPosition(source.house.primaryEntry,
            path .. ".house.primaryEntry", true)
        if not okay then return false, reason end
    end
    local memberCount
    okay, memberCount = denseArray(source.members, path .. ".members", 1,
        (isOddball or addon ~= nil) and 4 or 3)
    if not okay then return false, memberCount end
    if isOddball and type(source.oddball.site.memberSpawns) == "table"
        and memberCount ~= #source.oddball.site.memberSpawns then
        return restoreFailure(path .. ".members", "member post count mismatch")
    end
    if isOddball and source.oddball.captives == true then
        local captiveCount = #source.oddball.site.captiveSpawns
        if memberCount ~= captiveCount + 1 then
            return restoreFailure(path .. ".members", "captive membership count mismatch")
        end
    end
    local memberKeys, actorIds = {}, {}
    for index = 1, memberCount do
        local member = source.members[index]
        local memberPath = path .. ".members[" .. tostring(index) .. "]"
        if type(member) ~= "table" or type(member.key) ~= "string" or memberKeys[member.key]
            or type(member.identity) ~= "table"
            or (member.captive ~= nil and type(member.captive) ~= "boolean")
            or (member.addonIndex ~= nil and (addon == nil or member.addonIndex ~= index))
            or (member.surrendered ~= nil and (source.archetype ~= "bandit_camp"
                or type(member.surrendered) ~= "boolean"))
            or (member.banditLeaving ~= nil and (source.archetype ~= "bandit_camp"
                or type(member.banditLeaving) ~= "boolean"))
            or (member.actorId ~= nil and (not SC.Registry
                or type(SC.Registry.isValidId) ~= "function"
                or not SC.Registry.isValidId(member.actorId)))
            or (member.actorId ~= nil and actorIds[member.actorId])
            or (member.oddballKitPending ~= nil
                and type(member.oddballKitPending) ~= "boolean")
            or (member.oddballScenePending ~= nil
                and type(member.oddballScenePending) ~= "boolean")
            or (member.oddballSetupFailures ~= nil
                and (not finiteNumber(member.oddballSetupFailures)
                    or member.oddballSetupFailures < 0 or member.oddballSetupFailures > 5
                    or member.oddballSetupFailures ~= math.floor(member.oddballSetupFailures)))
            or (member.oddballSetupStopped ~= nil
                and type(member.oddballSetupStopped) ~= "boolean")
            or (member.oddballSetupModuleReady ~= nil
                and type(member.oddballSetupModuleReady) ~= "boolean")
            or (member.householdLeaving ~= nil and (source.archetype ~= "barricaded_household"
                or member.householdLeaving ~= true or not Factions.memberIsPresent(member)))
            or (member.leavingRemoval ~= nil and (source.archetype ~= "bandit_camp"
                or type(member.leavingRemoval) ~= "boolean"
                or (member.leavingRemoval == true and member.banditLeaving ~= true)))
            or (member.hibernated == true and type(member.snapshot) ~= "table") then
            return restoreFailure(memberPath, "invalid or duplicate member")
        end
        if source.lifecycle == "departed" and Factions.memberIsPresent(member) and not member.householdLeaving then
            return restoreFailure(memberPath, "departed household retains a resident")
        end
        if source.lifecycle == "dispersed" and (Factions.memberIsPresent(member)
            or member.actorId ~= nil or member.snapshot ~= nil or member.hibernated == true) then
            return restoreFailure(memberPath, "dispersed camp retains a member")
        end
        if isOddball and source.oddball.captives == true then
            if index == 1 and (member.role ~= "leader" or member.captive == true)
                or index > 1 and (member.role ~= "captive" or member.captive ~= true) then
                return restoreFailure(memberPath, "invalid captive member role")
            end
        elseif member.captive == true then
            return restoreFailure(memberPath, "captive outside captive encounter")
        end
        if type(member.snapshot) == "table" and member.snapshot.rescueLeg
            and (not member.hibernated or not SC.FolkRescue or not SC.FolkRescue.wake(source, member.snapshot)) then
            return restoreFailure(memberPath, "invalid patient or wake position")
        end
        memberKeys[member.key] = true
        if member.actorId then actorIds[member.actorId] = true end
    end
    if source.nightParty ~= nil and (not SC.BanditRaidParty or not SC.BanditRaidParty.validate(source)) then
        return restoreFailure(path .. ".nightParty", "invalid bandit raid party")
    end
    if ((type(source.bandit) == "table" and (source.bandit.scout ~= nil or source.bandit.raid ~= nil))
        or (source.nightParty and source.nightParty.phase ~= "returning"))
        and (not SC.BanditRaids or not SC.BanditRaids.validate(source)) then
        return restoreFailure(path .. ".bandit.raid", "invalid bandit raid schedule")
    end
    if source.extortionCollection ~= nil and (not SC.FactionCollection or not SC.FactionCollection.validate(source)) then
        return restoreFailure(path .. ".extortionCollection", "invalid collection party")
    end
    if source.extortion ~= nil and (not SC.FactionExtortion or not SC.FactionExtortion.validate(source)) then
        return restoreFailure(path .. ".extortion", "invalid household extortion")
    end
    okay, reason = validRecordArray(source.jobs, path .. ".jobs", 256)
    if not okay then return false, reason end
    okay, reason = validRecordArray(source.offenses, path .. ".offenses", 64)
    if not okay then return false, reason end
    okay, reason = validRecordArray(source.history, path .. ".history", 256)
    if not okay then return false, reason end
    if not isOddball then
        if type(source.request) ~= "table" then
            return restoreFailure(path .. ".request", "expected request")
        end
        for _, field in ipairs({ "required", "reward" }) do
            okay, reason = validRecordArray(source.request[field],
                path .. ".request." .. field, 64)
            if not okay then return false, reason end
        end
    end
    if not isOddball and SC.FactionLife
        and type(SC.FactionLife.validate) == "function" then
        local called, accepted = pcall(SC.FactionLife.validate, source)
        if not called or accepted ~= true then
            return restoreFailure(path .. ".life", called
                and "invalid faction-life extension" or accepted)
        end
    end
    if not isOddball and SC.FactionContracts
        and type(SC.FactionContracts.validate) == "function" then
        local called, accepted = pcall(SC.FactionContracts.validate, source)
        if not called or accepted ~= true then
            return restoreFailure(path .. ".social", called
                and "invalid faction-contract extension" or accepted)
        end
    end
    if SC.FactionRecruitment and type(SC.FactionRecruitment.validate) == "function" then
        local called, accepted = pcall(SC.FactionRecruitment.validate, source)
        if not called or accepted ~= true then
            return restoreFailure(path .. ".recruitment", called
                and "invalid faction-recruitment extension" or accepted)
        end
    end
    return true
end

local function captureRestoreState()
    return {
        groups = groups, order = groupOrder, members = membersByActorId,
        sequence = sequence, worldDay = lastWorldSpawnDay,
        checkDay = lastProductionCheckDay,
        banditWorldDay = lastBanditSpawnDay, banditCheckDay = lastBanditCheckDay,
        houseSearch = productionHouseSearch, banditHouseSearch = banditHouseSearch,
        queue = spawnQueue, ticket = spawnTicket, entry = spawnEntry,
        restored = restored,
        observed = observedContainers, attacks = recentPlayerAttacks,
        hookInstalled = hitHookInstalled, randomSequence = fallbackRandomSequence,
        nextProductionAt = Factions._nextProductionAt,
    }
end

local function reinstateRestoreState(previous)
    groups, groupOrder, membersByActorId = previous.groups, previous.order, previous.members
    sequence, lastWorldSpawnDay, lastProductionCheckDay = previous.sequence,
        previous.worldDay, previous.checkDay
    lastBanditSpawnDay, lastBanditCheckDay = previous.banditWorldDay, previous.banditCheckDay
    productionHouseSearch, banditHouseSearch = previous.houseSearch, previous.banditHouseSearch
    spawnQueue, spawnTicket, spawnEntry = previous.queue, previous.ticket, previous.entry
    restored = previous.restored
    observedContainers, recentPlayerAttacks = previous.observed, previous.attacks
    hitHookInstalled, fallbackRandomSequence = previous.hookInstalled, previous.randomSequence
    Factions._nextProductionAt = previous.nextProductionAt
end

local function cancelRestoreSpawn(ticket)
    if ticket == nil then return true end
    if not SC.Actor or type(SC.Actor.cancelSpawn) ~= "function" then
        return false, "faction spawn cancellation unavailable"
    end
    local called, cancelled, reason = pcall(SC.Actor.cancelSpawn, ticket)
    if not called or cancelled ~= true then
        return false, "faction spawn cancellation failed: "
            .. tostring(called and (reason or cancelled) or cancelled)
    end
    return true
end

local function commitRestoredTransients()
    productionHouseSearch, banditHouseSearch = nil, nil
    spawnQueue, spawnTicket, spawnEntry = {}, nil, nil
    observedContainers = setmetatable({}, { __mode = "k" })
    recentPlayerAttacks = {}
    recentCompanionHits = {}
    fallbackRandomSequence = 0
    Factions._nextProductionAt = nil
end

function Factions.restore(document)
    local candidateGroups, candidateOrder, candidateMembers = {}, {}, {}
    local candidateSequence, candidateWorldDay, candidateCheckDay = 0, -math.huge, -math.huge
    local candidateBanditWorldDay, candidateBanditCheckDay = -math.huge, -math.huge
    if document == nil then
        local previous = captureRestoreState()
        local cancelled, cancelReason = cancelRestoreSpawn(previous.ticket)
        if not cancelled then return false, cancelReason end
        groups, groupOrder, membersByActorId = candidateGroups, candidateOrder, candidateMembers
        sequence, lastWorldSpawnDay, lastProductionCheckDay = 0, -math.huge, -math.huge
        lastBanditSpawnDay, lastBanditCheckDay = -math.huge, -math.huge
        restored = true
        commitRestoredTransients()
        return true, "no_faction_state"
    end
    if type(document) ~= "table"
        or (document.schema ~= SCHEMA and document.schema ~= LEGACY_SCHEMA)
        or type(document.groups) ~= "table" then
        return false, "invalid_faction_state"
    end
    local sourceOrder, copyReason = stableCopy(document.order, 3, { count = 256 })
    if sourceOrder == nil then
        return restoreFailure("$.factions.order", copyReason or "copy failed")
    end
    local orderOkay, orderCount = denseArray(sourceOrder, "$.factions.order", 0, MAX_SAVED_GROUPS)
    if not orderOkay then return false, orderCount end
    if not finiteNumber(document.sequence) or tonumber(document.sequence) < 0 then
        return restoreFailure("$.factions.sequence", "expected non-negative finite number")
    end
    if document.lastWorldSpawnDay ~= nil and not finiteNumber(document.lastWorldSpawnDay) then
        return restoreFailure("$.factions.lastWorldSpawnDay", "expected finite number")
    end
    if document.lastProductionCheckDay ~= nil
        and not finiteNumber(document.lastProductionCheckDay) then
        return restoreFailure("$.factions.lastProductionCheckDay", "expected finite number")
    end
    if document.lastBanditSpawnDay ~= nil and not finiteNumber(document.lastBanditSpawnDay) then
        return restoreFailure("$.factions.lastBanditSpawnDay", "expected finite number")
    end
    if document.lastBanditCheckDay ~= nil and not finiteNumber(document.lastBanditCheckDay) then
        return restoreFailure("$.factions.lastBanditCheckDay", "expected finite number")
    end
    candidateSequence = math.max(0, math.floor(tonumber(document.sequence)))
    candidateWorldDay = document.lastWorldSpawnDay ~= nil
        and tonumber(document.lastWorldSpawnDay) or -math.huge
    candidateCheckDay = document.lastProductionCheckDay ~= nil
        and tonumber(document.lastProductionCheckDay) or -math.huge
    candidateBanditWorldDay = document.lastBanditSpawnDay ~= nil
        and tonumber(document.lastBanditSpawnDay) or -math.huge
    candidateBanditCheckDay = document.lastBanditCheckDay ~= nil
        and tonumber(document.lastBanditCheckDay) or -math.huge
    local seenGroups, seenActors, occupiedNames = {}, {}, {}
    -- Reserve every authored name before migrating legacy entries so a
    -- generated name can never displace a custom name that appears later.
    for orderIndex = 1, orderCount do
        local source = document.groups[sourceOrder[orderIndex]]
        local sourceName = type(source) == "table" and trimmed(source.name) or ""
        if sourceName ~= "" and not isCoordinateFactionName(sourceName) then
            occupiedNames[sourceName] = true
        end
    end
    for orderIndex = 1, orderCount do
        local id = sourceOrder[orderIndex]
        local source = document.groups[id]
        -- Sandbox maximums govern future spawns only. Lowering the setting
        -- must never prune already-persistent households on the next save.
        if type(id) ~= "string" or seenGroups[id] or source == nil then
            return restoreFailure("$.factions.order[" .. tostring(orderIndex) .. "]",
                "missing or duplicate group id")
        end
        local group, groupCopyReason = stableCopy(source, SAVED_GROUP_DEPTH, { count = 131072 })
        if group == nil then
            return restoreFailure("$.factions.groups[" .. tostring(id) .. "]",
                groupCopyReason or "copy failed")
        end
        -- Older visits saved wall timestamps without a reliable stop time.
        -- Keep the offense, but give those visits a fresh countdown.
        if finiteNumber(group.trespassRecordedAt) then group.trespassRecorded = true end
        if group.trespassRecorded ~= true then group.trespassRecorded = nil end
        group.trespassStartedAt, group.trespassRecordedAt = nil, nil
        if not finiteNumber(group.trespassElapsedMs) or group.trespassElapsedMs < 0 then
            group.trespassElapsedMs = nil
        end
        ensureFactionIdentity(group, occupiedNames)
        if ensureBanditState(group) then
            -- Older bandit jobs were barricades, emergency seals and reopenings.
            -- The native action queue is not saved.
            group.jobs = {}
            if group.lifecycle == "fortifying" then group.lifecycle = "settled" end
        end
        -- An encounter brings its own older saves up to date first
        -- (storyRules.upgrade), on this restore's private copy.
        local story = group.oddball
        local storyRules = type(story) == "table" and SC.Oddballs
            and type(SC.Oddballs.storyRules) == "function"
            and SC.Oddballs.storyRules(story.id) or nil
        if storyRules and type(storyRules.upgrade) == "function" then
            local upgraded, upgradeReason = pcall(storyRules.upgrade, story, group, saveKit)
            if not upgraded then
                return restoreFailure("$.factions.groups[" .. tostring(id) .. "].oddball",
                    "encounter upgrade failed: " .. tostring(upgradeReason))
            end
        end
        local groupOkay, groupReason = validGroup(group, id,
            "$.factions.groups[" .. tostring(id) .. "]")
        if groupOkay then
            local unique = true
            for _, member in ipairs(group and group.members or {}) do
                if member.actorId and seenActors[member.actorId] then unique = false break end
            end
            if unique then
                seenGroups[id] = true
                candidateGroups[id], candidateOrder[#candidateOrder + 1] = group, id
                if group.oddball == nil and not requestDefinitions[group.shortageKind] then
                    group.shortageKind = requestDefinitions[group.request.kind]
                        and group.request.kind or requestKinds[((candidateSequence + #group.members)
                            % #requestKinds) + 1]
                end
                if group.oddball == nil and SC.FactionLife
                    and type(SC.FactionLife.initialize) == "function" then
                    local called, initialized = pcall(SC.FactionLife.initialize, group)
                    if not called or initialized == nil then
                        return restoreFailure("$.factions.groups[" .. tostring(id) .. "].life",
                            called and "initialization rejected" or initialized)
                    end
                    group.life.nextPulseAt = nil
                    group.life.representative.requested = false
                    group.life.representative.state = "inside"
                    group.life.representative.memberKey = nil
                end
                if group.oddball == nil and SC.FactionContracts
                    and type(SC.FactionContracts.initialize) == "function" then
                    local called, initialized = pcall(SC.FactionContracts.initialize, group)
                    if not called or initialized == nil then
                        return restoreFailure("$.factions.groups[" .. tostring(id) .. "].social",
                            called and "initialization rejected" or initialized)
                    end
                    group.social.nextPulseAt = nil
                end
                if SC.FactionRecruitment and type(SC.FactionRecruitment.initialize) == "function" then
                    local called, initialized = pcall(SC.FactionRecruitment.initialize, group)
                    if not called or initialized == nil then
                        return restoreFailure("$.factions.groups[" .. tostring(id)
                            .. "].recruitment", called and "initialization rejected" or initialized)
                    end
                end
                for _, member in ipairs(group.members or {}) do
                    member.spawnQueued, member.waking = nil, nil
                    member.spawnRetryAt, member.spawnFailure = nil, nil
                    if member.hibernated ~= true then member.snapshot = nil end
                    if member.actorId and Factions.memberIsPresent(member) then
                        seenActors[member.actorId] = true
                        candidateMembers[member.actorId] = { groupId = id, member = member }
                    end
                end
            else
                return restoreFailure("$.factions.groups[" .. tostring(id) .. "].members",
                    "actor id also belongs to an earlier group")
            end
        else
            return false, groupReason
        end
    end
    for id in pairs(document.groups) do
        if type(id) ~= "string" then
            return restoreFailure("$.factions.groups[" .. tostring(id) .. "]",
                "group map key must be a string")
        end
        if not seenGroups[id] then
            return restoreFailure("$.factions.groups[" .. tostring(id) .. "]",
                "unordered group is absent from order")
        end
    end
    SC.SpeechColors.prepareFactions({ groups = candidateGroups })
    local previous = captureRestoreState()
    local world = SC.FactionWorld
    if world and type(world.reconcile) == "function"
        and type(world.transaction) ~= "function" then
        return false, "faction world transaction unavailable"
    end
    groups, groupOrder, membersByActorId = candidateGroups, candidateOrder, candidateMembers
    sequence, lastWorldSpawnDay, lastProductionCheckDay = candidateSequence,
        candidateWorldDay, candidateCheckDay
    lastBanditSpawnDay, lastBanditCheckDay = candidateBanditWorldDay, candidateBanditCheckDay
    restored = true

    local function reconcileAndCancel()
        if world and type(world.reconcile) == "function" then
            local called, reconciled, reason = pcall(world.reconcile)
            if not called or reconciled ~= true then
                return false, "faction reconcile failed: "
                    .. tostring(called and (reason or reconciled) or reconciled)
            end
        end
        return cancelRestoreSpawn(previous.ticket)
    end

    local committed, commitReason
    if world and type(world.reconcile) == "function" then
        local called
        called, committed, commitReason = pcall(world.transaction, reconcileAndCancel)
        if not called then committed, commitReason = false, committed end
    else
        committed, commitReason = reconcileAndCancel()
    end
    if committed ~= true then
        reinstateRestoreState(previous)
        return false, tostring(commitReason or "faction restore transaction failed")
    end
    commitRestoredTransients()
    return true, #groupOrder
end

function Factions.reset()
    if spawnTicket and SC.Actor and type(SC.Actor.cancelSpawn) == "function" then
        SC.Call.checked("factions", "reset-spawn-ticket", SC.Actor.cancelSpawn, spawnTicket)
    end
    groups, groupOrder, membersByActorId = {}, {}, {}
    sequence, lastWorldSpawnDay, lastProductionCheckDay = 0, -math.huge, -math.huge
    lastBanditSpawnDay, lastBanditCheckDay = -math.huge, -math.huge
    productionHouseSearch, banditHouseSearch = nil, nil
    spawnQueue, spawnTicket, spawnEntry = {}, nil, nil
    observedContainers = setmetatable({}, { __mode = "k" })
    recentPlayerAttacks = {}
    recentCompanionHits = {}
    fallbackRandomSequence = 0
    backgroundPulse, pulseRemainingBudget = nil, nil
    streetLookup = { api = nil, bridge = nil, retryAt = 0 }
    Factions._nextProductionAt = nil
    if SC.FactionContracts and type(SC.FactionContracts.reset) == "function" then
        SC.FactionContracts.reset()
    end
    if SC.FactionWorld and type(SC.FactionWorld.reset) == "function" then
        SC.FactionWorld.reset()
    end
    if SC.Oddballs and type(SC.Oddballs.reset) == "function" then
        SC.Oddballs.reset()
    end
    if SC.PlacedSites and type(SC.PlacedSites.reset) == "function" then SC.PlacedSites.reset() end
    restored = false
    if SC.FactionLife and type(SC.FactionLife.reset) == "function" then SC.FactionLife.reset() end
end

if SC.SaveSections then SC.SaveSections.publish("Factions", Factions) end

SC.provideRole("survivorGroups", "Factions")

return Factions
