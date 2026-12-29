-- SPDX-License-Identifier: MIT
-- Admission checks for a freshly resolved place and each of its room squares.
local SC = LivingFellows
local Safety = {}
SC.StorySiteSafety = Safety
local UNLOADED, UNSAFE = "home_unloaded", "site_unsafe"

-- Check first and again at handoff. Claims may change while the survey is sliced.
local function check(place, player, building, priorAlarm)
    local def = place and place.def
    local call, list = SC.GameplayUtil.call, SC.NativeList
    if not player or not def or call(def, "isFullyStreamedIn") ~= true then return false, UNLOADED end
    if call(building, "getDef") ~= def then return false, UNLOADED end
    local unsafe = call(building, "isToxic")
    if unsafe == true then return false, "site_toxic" end
    if unsafe ~= false then return false, UNSAFE end
    -- The native armed state is allowed. A change during the survey is not.
    local alarm = call(def, "isAlarmed")
    if type(alarm) ~= "boolean" then return false, UNSAFE end
    if priorAlarm ~= nil and alarm ~= priorAlarm then return false, "site_alarm_changed" end
    local visited = call(def, "isHasBeenVisited")
    if visited == true then return false, "site_visited" end
    if visited ~= false then return false, UNSAFE end
    local prepared = SC.PreparedPlaces
    if not SC.Factions or not SC.PlacedSites or not prepared then return false, UNSAFE end
    local floors = prepared.hasOrders() and {} or nil
    local rooms = call(def, "getRooms")
    local count = list.checkedSize(rooms)
    if not count or count < 1 or count > 128 then return false, UNLOADED end
    for index = 0, count - 1 do
        local room = list.get(rooms, index)
        local explored = call(room, "isExplored")
        if explored == true then return false, "site_explored" end
        if explored ~= false then return false, UNLOADED end
        if floors then
            local level = call(room, "getZ")
            if not SC.PlaceBuildings.whole(level, -32, 31) then return false, UNLOADED end
            floors[level] = true
        end
    end
    local read, stash = SC.Call.static(StashSystem, "isStashBuilding", def)
    if not read or type(stash) ~= "boolean" then return false, UNSAFE end
    if stash then return false, "site_stash" end
    if SC.Factions.authoredHouseBlocked(place) or SC.PlacedSites.reserves(place.bounds, nil, true) then
        return false, "site_claimed"
    end
    if prepared.reservesInterior then
        local exact, issue = prepared.reservesInterior(def, floors)
        if exact == true then return false, "site_claimed" end
        if exact ~= false then return false, issue or UNSAFE end
    elseif prepared.hasOrders() then
        return false, UNSAFE
    end
    return true, nil, alarm
end

function Safety.check(place, player, building, priorAlarm)
    local called, ok, reason, alarm = pcall(check, place, player, building, priorAlarm)
    if not called then return false, UNSAFE end
    return ok, reason, alarm
end

-- An unavailable type check must never make a hazardous object disappear.
-- The caller protects this complete, bounded square inspection with pcall.
local function is(object, class)
    local value = instanceof(object, class)
    if type(value) ~= "boolean" then error(UNSAFE) end
    return value
end

-- Doors, window frames and windows can own barricades on either side.
-- On exterior tiles inspect only the edge facing this room.
local function objects(square, north)
    local list, call = SC.NativeList, SC.GameplayUtil.call
    local items = call(square, "getObjects")
    local size = list.checkedSize(items)
    if not size or size > 64 then return UNSAFE end
    for index = 0, size - 1 do
        local object = list.get(items, index)
        if not object then return UNSAFE end
        if north == nil then
            if is(object, "IsoFire") then return "site_fire" end
            if is(object, "IsoTrap") then return UNSAFE end
        end
        if is(object, "IsoBarricade") then
            if north == nil then return "site_barricaded" end
            local dir = call(object, "getDir")
            if not dir or not IsoDirections or not IsoDirections.N or not IsoDirections.W then return UNSAFE end
            if dir == (north and IsoDirections.N or IsoDirections.W) then return "site_barricaded" end
        elseif SC.Call.resolve(object, "isBarricaded") or is(object, "IsoDoor") or is(object, "IsoWindow")
            or is(object, "IsoThumpable") or is(object, "IsoWindowFrame") then
            local blocked = call(object, "isBarricaded")
            if type(blocked) ~= "boolean" then return UNSAFE end
            if blocked then
                if north == nil then return "site_barricaded" end
                local facing = call(object, "isNorth")
                if type(facing) ~= "boolean" then return UNSAFE end
                if facing == north then return "site_barricaded" end
            end
        end
    end
end

-- East and south walls can belong to the next tile. Upper air can be absent
-- even when every chunk and every square of the actual rooms is loaded.
local function edge(cell, place, x, y, z, north)
    local call = SC.GameplayUtil.call
    local neighbor, read = call(cell, "getGridSquare", x, y, z)
    if not read then return UNLOADED end
    if not neighbor then
        local ground = z ~= 0 and call(cell, "getGridSquare", x, y, 0)
        if not ground or not call(ground, "getChunk") then return UNLOADED end
        return
    end
    if not call(neighbor, "getChunk") then return UNLOADED end
    local def, known = call(neighbor, "getBuildingDef")
    if not known then return UNLOADED end
    if def ~= place.def then return objects(neighbor, north) end
end

local function inspect(square, player, place)
    local call, list = SC.GameplayUtil.call, SC.NativeList
    if not square or not player or not place or not place.def then return false, UNLOADED end
    if not call(square, "getChunk") or call(square, "getBuildingDef") ~= place.def then return false, UNLOADED end
    if not IsoFlagType or not IsoFlagType.burning or not IsoFlagType.burntOut then return false, UNSAFE end
    local fire = call(square, "haveFire")
    local burning = call(square, "has", IsoFlagType.burning)
    local burned = call(square, "has", IsoFlagType.burntOut)
    if fire or burning or burned then return false, "site_fire" end
    if fire ~= false or burning ~= false or burned ~= false then return false, UNSAFE end
    local moving = call(square, "getMovingObjects")
    local count = list.checkedSize(moving)
    if not count then return false, UNSAFE end
    if count > 1 or count == 1 and list.get(moving, 0) ~= player then return false, "site_occupied" end
    local static = call(square, "getStaticMovingObjects")
    local size = list.checkedSize(static)
    if not size then return false, UNSAFE end
    if size > 0 then
        local first = list.get(static, 0)
        if not first then return false, UNSAFE end
        if is(first, "IsoDeadBody") then return false, "site_remains" end
        return false, "site_occupied"
    end
    local blood = call(square, "haveBlood")
    if blood == true then return false, "site_special" end
    if blood ~= false then return false, UNSAFE end
    local cell = call(square, "getCell")
    local x, y, z = call(square, "getX"), call(square, "getY"), call(square, "getZ")
    if not cell or not x or not y or not z then return false, UNLOADED end
    local reason = objects(square) or edge(cell, place, x + 1, y, z, false)
        or edge(cell, place, x, y + 1, z, true)
    if reason then return false, reason end
    return true
end

function Safety.square(square, player, place)
    local called, ok, reason = pcall(inspect, square, player, place)
    if not called then return false, UNSAFE end
    return ok, reason
end
