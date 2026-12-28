-- SPDX-License-Identifier: MIT
-- Add-on protections (API 1.4 lf.places.protect): a building, or one room in
-- it, kept shut against zombies until the player comes within 12 m, for at
-- most 7 game days. SCDoorProtection locks and strengthens the doors and
-- windows; this owns the records, their limits, the pulse that ends them and
-- their save (world document section doorProtection).
--
-- A room protection's own doors stay locked after the 12 m, until the player
-- stands within 3.5 m of each, as the Evacuation Shelter's safe room does.
--
-- A placed Folk's home (lf.folk.define protect) uses the same records with
-- the Folk's ID: no day limit and no share of the add-on's four, and it also
-- ends once the Folk no longer holds the house (died, left or joined). A
-- placed household's home (lf.groups.define protect) does the same with the
-- group's ID, until nobody unrecruited lives there.
require "SCDoorProtection"
local SC = LivingFellows
local Protect = {}
SC.PlaceProtection = Protect

local RELEASE_METERS, TALK_METERS, LIFETIME_HOURS = 12, 3.5, 168
local PER_OWNER, TOTAL, HISTORY_PER_OWNER = 4, 16, 32
local OPENING_LIMIT, OBJECT_LIMIT, ROOM_DOORS, PART_ROOM = 96, 128, 8, 8
-- Measured live (42.23): about 0.03 ms an object, so a pulse stays under 1 ms.
local VISITS_PER_PULSE = 24
local CARDINAL = { { 0, -1 }, { -1, 0 }, { 1, 0 }, { 0, 1 } }
local rules = {
    point = "must be a plain table with x, y and z",
    coordinate = "must be a whole map coordinate",
    level = "must be a whole map level from -32 to 31",
    options = "must be a plain table with only scope",
    scope = "must be building or room",
}
-- Living Fellows' house checks, as add-ons see them.
local HOUSE_REASONS = {
    not_a_candidate_house = "player_nearby",
    house_bounds_unavailable = "building_too_large",
    player_base_house = "place_in_camp",
    safehouse_reserved = "place_safehouse",
    house_claimed_by_faction = "place_claimed",
    house_too_close_to_faction = "place_claimed",
    house_burned = "nothing_to_protect",
    house_has_no_ground_floor = "nothing_to_protect",
    house_has_no_exterior_openings = "nothing_to_protect",
    house_protected = "place_protected",
    house_reserved = "place_claimed",
}

local active, ended, history = {}, {}, {}
local order = {}
local prefix, serial, unreadable, ownerPresent = nil, 0, false, nil

local function U() return SC.GameplayUtil end
local function DP() return SC.DoorProtection end

local function plain(value) return type(value) == "table" and getmetatable(value) == nil end

-- An add-on ID, as the API host checks it at registration.
local function addonId(value)
    return type(value) == "string" and #value >= 3 and #value <= 48 and value:match("^[a-z0-9.%-]+$") ~= nil
end

local function whole(value, lower, upper)
    return type(value) == "number" and value == value and value >= lower and value <= upper and value % 1 == 0
end

local function worldHours()
    local time = type(getGameTime) == "function" and getGameTime() or nil
    local hours = time and U().call(time, "getWorldAgeHours")
    if type(hours) == "number" and hours == hours then return hours end
end

local function localPlayer()
    if type(getSpecificPlayer) ~= "function" then return nil end
    local okay, player = pcall(getSpecificPlayer, 0)
    if okay and player and not U().isDead(player) then return player end
end

-- The player's flat distance to the building's footprint, any floor.
local function metersToBounds(player, bounds)
    local x, y = U().position(player)
    if not x then return math.huge end
    local dx = math.max(bounds.x1 - x, 0, x - (bounds.x2 + 1))
    local dy = math.max(bounds.y1 - y, 0, y - (bounds.y2 + 1))
    return math.sqrt(dx * dx + dy * dy)
end

local function doorKey(locator)
    return locator.x .. ":" .. locator.y .. ":" .. (locator.z or 0) .. ":" .. tostring(locator.north)
end

local function objectKey(object)
    local locator = DP().locator(object)
    return locator and doorKey(locator) or nil
end

local function countOwner(owner)
    local count = 0
    for _, record in pairs(active) do
        if record.owner == owner and record.state == "protected" and not record.folk then count = count + 1 end
    end
    return count
end

local function protectedCount()
    local count = 0
    for _, record in pairs(active) do
        if record.state == "protected" then count = count + 1 end
    end
    return count
end

local function remember(record)
    local list = history[record.owner] or {}
    history[record.owner] = list
    list[#list + 1] = record.handle
    ended[record.handle] = record
    while #list > HISTORY_PER_OWNER do
        ended[table.remove(list, 1)] = nil
    end
end

local function locators(record)
    local list = {}
    for _, locator in ipairs(record.objects) do list[#list + 1] = locator end
    for _, locator in ipairs(record.roomDoors) do list[#list + 1] = locator end
    return list
end

local function roomPending(record)
    if record.state ~= "ended" or record.reason ~= "player_arrived" then return false end
    for _, locator in ipairs(record.roomDoors) do
        if not record.unlocked[doorKey(locator)] then return true end
    end
    return false
end

local function drop(record)
    active[record.handle] = nil
    for index = #order, 1, -1 do
        if order[index] == record.handle then table.remove(order, index) end
    end
end

-- Unlocks every room door still waiting for the player and forgets the
-- record; its objects are put back now or as their squares load.
local function openRoom(record)
    for _, locator in ipairs(record.roomDoors) do record.unlocked[doorKey(locator)] = true end
    DP().reconcileOwner("addon:" .. record.handle, locators(record))
    drop(record)
end

-- Ends a protection: its objects get their health and locks back (a room's
-- doors after player_arrived only at talk distance). Loaded objects are put
-- back now; the rest as their squares load. At most 16 rooms wait for the
-- player at once; the oldest opens when another would make 17.
local function finish(record, reason)
    if record.state ~= "protected" then return end
    record.state, record.reason = "ended", reason
    remember(record)
    DP().reconcileOwner("addon:" .. record.handle, locators(record))
    if not roomPending(record) then return drop(record) end
    local waiting = {}
    for _, handle in ipairs(order) do
        if active[handle] and roomPending(active[handle]) then waiting[#waiting + 1] = active[handle] end
    end
    for index = 1, #waiting - TOTAL do openRoom(waiting[index]) end
end

-- What each marked object of an add-on protection should be now.
local function resolve(handle, marker, object)
    if unreadable then return nil end
    local record = active[handle] or ended[handle]
    if record == nil then return "ended" end
    if record.state == "protected" then return "protected" end
    if marker.room and record.reason == "player_arrived" then
        local key = object and objectKey(object)
        if key and not record.unlocked[key] then return "locked" end
    end
    return "ended"
end

-- Checks -------------------------------------------------------------------

local function checkPoint(point)
    if not plain(point) then return nil, "point", rules.point end
    for key in pairs(point) do
        if key ~= "x" and key ~= "y" and key ~= "z" then return nil, "point", rules.point end
    end
    if not whole(point.x, -1000000, 1000000) then return nil, "point.x", rules.coordinate end
    if not whole(point.y, -1000000, 1000000) then return nil, "point.y", rules.coordinate end
    if not whole(point.z, -32, 31) then return nil, "point.z", rules.level end
    return { x = point.x, y = point.y, z = point.z }
end

local function checkOptions(options)
    if options == nil then return "building" end
    if not plain(options) then return nil, "options", rules.options end
    for key in pairs(options) do
        if key ~= "scope" then return nil, "options", rules.options end
    end
    if options.scope == nil then return "building" end
    if options.scope ~= "building" and options.scope ~= "room" then return nil, "options.scope", rules.scope end
    return options.scope
end

-- The doors of the room at square: every door between it and another room
-- or the outside, on its floor, inside the building's footprint.
local function roomDoorsAt(square, bounds)
    local room = U().call(square, "getRoom")
    if room == nil then return nil end
    local _, _, z = U().position(square)
    local doors, seen = {}, {}
    for x = bounds.x1, bounds.x2 + 1 do
        for y = bounds.y1, bounds.y2 + 1 do
            local here = U().gridSquare(x, y, z)
            if here and U().call(here, "getRoom") == room then
                for _, offset in ipairs(CARDINAL) do
                    local other = U().gridSquare(x + offset[1], y + offset[2], z)
                    if other and U().call(other, "getRoom") ~= room then
                        local opening, kind = SC.Topology.barrierBetween(here, other)
                        if kind == "door" and opening and not seen[opening] then
                            seen[opening] = true
                            doors[#doors + 1] = opening
                            if #doors > ROOM_DOORS then return doors end
                        end
                    end
                end
            end
        end
    end
    return doors
end

-- Protects one object for record and records the locators of every part
-- that now carries record's marker.
local function protectObject(record, object, options, seen)
    -- Room for every part of the biggest door, so no marked object goes untracked.
    if seen[object] or #record.objects + #record.roomDoors + PART_ROOM > OBJECT_LIMIT then return end
    local count, parts = DP().protect(object, "addon:" .. record.handle, options)
    if not count then return end
    local list = options.room and record.roomDoors or record.objects
    for _, part in ipairs(parts) do
        local locator = not seen[part] and DP().locator(part)
        if locator then
            seen[part] = true
            list[#list + 1] = locator
            if locator.kind == "window" then record.windows = record.windows + 1
            else record.doors = record.doors + 1 end
        end
    end
end

-- Public calls -----------------------------------------------------------

function Protect.start(owner, point, options)
    local position, path, rule = checkPoint(point)
    if not position then return nil, "place_invalid", path, rule end
    local scope
    scope, path, rule = checkOptions(options)
    if not scope then return nil, "place_invalid", path, rule end
    if unreadable then return nil, "api_unavailable" end
    if countOwner(owner) >= PER_OWNER or protectedCount() >= TOTAL then return nil, "protect_limit_reached" end
    local square = U().gridSquare(position.x, position.y, position.z)
    if not square then return nil, "place_unloaded" end
    if U().call(square, "getBuilding") == nil then return nil, "not_in_building" end
    local player, hours = localPlayer(), worldHours()
    if not player or not hours or not SC.Factions or type(SC.Factions.oddballHouseAt) ~= "function" then
        return nil, "api_unavailable"
    end
    local house, why = SC.Factions.oddballHouseAt(square, player, true)
    if not house then return nil, HOUSE_REASONS[why] or "api_unavailable" end
    return Protect.begin(owner, position, scope, square, house, player, hours)
end

-- Shared by add-on calls and placed Folk homes: the house is already chosen.
function Protect.begin(owner, position, scope, square, house, player, hours, folk)
    if metersToBounds(player, house.bounds) <= RELEASE_METERS then return nil, "player_nearby" end
    for _, record in pairs(active) do
        if record.state == "protected" and record.houseId == house.id then return nil, "place_protected" end
    end
    if #(house.openings or {}) > OPENING_LIMIT then return nil, "building_too_large" end
    local roomDoors
    if scope == "room" then
        roomDoors = roomDoorsAt(square, house.bounds)
        if not roomDoors or #roomDoors == 0 then return nil, "room_has_no_door" end
        if #roomDoors > ROOM_DOORS then return nil, "building_too_large" end
    end

    if not prefix then prefix = "lf-protect:" .. tostring(math.floor(U().nowMs())) .. ":" end
    serial = serial + 1
    local record = { handle = prefix .. serial, owner = owner, scope = scope, point = position,
        houseId = house.id, bounds = { x1 = house.bounds.x1, y1 = house.bounds.y1,
            x2 = house.bounds.x2, y2 = house.bounds.y2, z = house.bounds.z or 0 },
        objects = {}, roomDoors = {}, unlocked = {}, doors = 0, windows = 0,
        startedHours = hours, state = "protected", folk = folk }
    local seen, eyes = {}, DP().viewers()
    for _, door in ipairs(roomDoors or {}) do protectObject(record, door, { room = true, viewers = eyes }, seen) end
    if scope == "room" and #record.roomDoors == 0 then
        DP().reconcileOwner("addon:" .. record.handle, locators(record))
        return nil, "room_has_no_door"
    end
    for _, opening in ipairs(house.openings or {}) do
        if opening.kind == "door" or opening.kind == "window" then
            local object = DP().objectAt(opening)
            if object then protectObject(record, object, { viewers = eyes }, seen) end
        end
    end
    if #record.objects + #record.roomDoors == 0 then return nil, "nothing_to_protect" end
    active[record.handle] = record
    order[#order + 1] = record.handle
    return record.handle
end

-- A placed Folk's home (API 1.4 protect option), started by SCPlacedSites
-- before the Folk's group claims the house. house is the Folk's descriptor;
-- its anchor is the home square.
function Protect.startHome(folk, owner, scope, house)
    if unreadable then return nil, "api_unavailable" end
    if protectedCount() >= TOTAL then return nil, "protect_limit_reached" end
    local home = house and house.anchor
    if type(home) ~= "table" or (scope ~= "room" and scope ~= "building") then return nil, "place_invalid" end
    local square = U().gridSquare(home.x, home.y, home.z or 0)
    if not square then return nil, "place_unloaded" end
    local player, hours = localPlayer(), worldHours()
    if not player or not hours then return nil, "api_unavailable" end
    return Protect.begin(owner, { x = home.x, y = home.y, z = home.z or 0 }, scope, square, house,
        player, hours, folk)
end

-- The Folk's group was never made: put the house back now.
function Protect.releaseHome(handle)
    local record = type(handle) == "string" and active[handle] or nil
    if not record or not record.folk then return false end
    if record.state == "protected" then finish(record, "folk_gone") end
    if active[handle] then openRoom(record) end
    return true
end

function Protect.release(owner, handle)
    local record = type(handle) == "string" and (active[handle] or ended[handle]) or nil
    if not record or record.owner ~= owner or record.folk then return false, "protection_not_found" end
    if record.state == "protected" then finish(record, "released") end
    -- A room's doors still waiting for the player open now.
    if active[handle] and roomPending(record) then openRoom(record) end
    return true
end

function Protect.status(owner, handle)
    local record = type(handle) == "string" and (active[handle] or ended[handle]) or nil
    if not record or record.owner ~= owner or record.folk then return nil, "protection_not_found" end
    local bounds = record.bounds
    return { handle = record.handle, state = record.state, reason = record.reason, scope = record.scope,
        doors = record.doors, windows = record.windows,
        bounds = { x1 = bounds.x1, y1 = bounds.y1, x2 = bounds.x2, y2 = bounds.y2, z = bounds.z } }
end

-- Every protection of an add-on that was disabled ends.
function Protect.dropOwner(owner)
    for _, handle in ipairs({ unpack(order) }) do
        local record = active[handle]
        if record and record.owner == owner then
            if record.state == "protected" then finish(record, "addon_disabled") end
            if active[handle] then openRoom(record) end
        end
    end
end

function Protect.bindOwnerCheck(check) ownerPresent = check end

-- An add-on's building held by a protection is never picked for LF's own
-- households or Folk.
function Protect.protects(houseId, exceptOwner)
    for _, record in pairs(active) do
        if record.state == "protected" and record.houseId == houseId and (not exceptOwner or record.owner ~= exceptOwner) then return true end
    end
    return false
end

-- Pulse (1 s) ---------------------------------------------------------------

local visitCursor = 0

-- Whether a placed Folk or household still holds its home.
local function homeHeld(id)
    local groups = SC.AddonGroups
    local held = groups and groups.holding(id)
    if held ~= nil then return held end
    return SC.Oddballs.placedHolding(id)
end

function Protect.pulse()
    if unreadable or #order == 0 then return end
    local player, hours = localPlayer(), worldHours()
    for _, handle in ipairs({ unpack(order) }) do
        local record = active[handle]
        if record and record.state == "protected" then
            if ownerPresent and ownerPresent(record.owner) == false then
                finish(record, "addon_missing")
            elseif record.folk and not homeHeld(record.folk) then
                finish(record, "folk_gone")
            elseif not record.folk and hours and hours - record.startedHours >= LIFETIME_HOURS then
                finish(record, "expired")
            elseif player and metersToBounds(player, record.bounds) <= RELEASE_METERS then
                finish(record, "player_arrived")
            end
        end
        record = active[handle]
        if record and roomPending(record) then
            if not record.folk and hours and hours - record.startedHours >= LIFETIME_HOURS
                or ownerPresent and ownerPresent(record.owner) == false
                or record.folk and not homeHeld(record.folk) then
                openRoom(record)
            elseif player then
                for _, locator in ipairs(record.roomDoors) do
                    local key = doorKey(locator)
                    if not record.unlocked[key] and U().sameFloor(locator, player)
                        and U().distance(locator, player) <= TALK_METERS then
                        record.unlocked[key] = true
                        DP().reconcileOwner("addon:" .. handle, { locator })
                    end
                end
                if not roomPending(record) then drop(record) end
            end
        end
    end
    -- Keep the reserve topped up: a bounded number of objects a pulse, in turn.
    local budget = VISITS_PER_PULSE
    local count = #order
    for _ = 1, count do
        if budget <= 0 then break end
        visitCursor = visitCursor % math.max(1, #order) + 1
        local record = active[order[visitCursor]]
        if record and record.state == "protected" then
            local list = locators(record)
            record.next = record.next or 1
            local steps = math.min(budget, #list)
            local slice = {}
            for _ = 1, steps do
                if record.next > #list then record.next = 1 end
                slice[#slice + 1] = list[record.next]
                record.next = record.next + 1
            end
            budget = budget - steps
            DP().reconcileOwner("addon:" .. record.handle, slice)
        end
    end
end

function Protect.activeCount()
    local count = 0
    for _ in pairs(active) do count = count + 1 end
    return count
end

-- Save ---------------------------------------------------------------------

local function copyLocators(list)
    local copy = {}
    for index, locator in ipairs(list) do
        copy[index] = { x = locator.x, y = locator.y, z = locator.z, objectIndex = locator.objectIndex,
            kind = locator.kind, north = locator.north }
    end
    return copy
end

function Protect.export()
    -- Some Build 42 Kahlua paths have no global next().
    if Protect.activeCount() == 0 then return nil end
    local saved = { version = 1, records = {} }
    for handle, record in pairs(active) do
        local unlocked = {}
        for key in pairs(record.unlocked) do unlocked[#unlocked + 1] = key end
        table.sort(unlocked)
        saved.records[handle] = { owner = record.owner, scope = record.scope, houseId = record.houseId,
            point = { x = record.point.x, y = record.point.y, z = record.point.z },
            bounds = { x1 = record.bounds.x1, y1 = record.bounds.y1, x2 = record.bounds.x2,
                y2 = record.bounds.y2, z = record.bounds.z },
            objects = copyLocators(record.objects), roomDoors = copyLocators(record.roomDoors),
            unlocked = unlocked, doors = record.doors, windows = record.windows,
            startedHours = record.startedHours, state = record.state, reason = record.reason,
            folk = record.folk }
    end
    return saved
end

local recordFields = { owner = true, scope = true, houseId = true, point = true, bounds = true, objects = true,
    roomDoors = true, unlocked = true, doors = true, windows = true, startedHours = true, state = true,
    reason = true, folk = true }
local REASONS = { player_arrived = true }

local function readLocators(list, limit)
    if not plain(list) or #list > limit then return nil end
    local copy, count = {}, 0
    for _ in pairs(list) do count = count + 1 end
    if count ~= #list then return nil end
    for index, locator in ipairs(list) do
        if not plain(locator) or not whole(locator.x, -1000000, 1000000) or not whole(locator.y, -1000000, 1000000)
            or not whole(locator.z, -32, 31) or not whole(locator.objectIndex, 0, 65535)
            or (locator.kind ~= "door" and locator.kind ~= "window") or type(locator.north) ~= "boolean" then
            return nil
        end
        copy[index] = { x = locator.x, y = locator.y, z = locator.z, objectIndex = locator.objectIndex,
            kind = locator.kind, north = locator.north }
    end
    return copy
end

local function readRecord(handle, saved)
    if type(handle) ~= "string" or not string.match(handle, "^lf%-protect:%d+:%d+$") or not plain(saved) then
        return nil
    end
    for field in pairs(saved) do
        if not recordFields[field] then return nil end
    end
    if not addonId(saved.owner) or (saved.scope ~= "building" and saved.scope ~= "room")
        or type(saved.houseId) ~= "string" or type(saved.startedHours) ~= "number"
        or saved.startedHours ~= saved.startedHours or not whole(saved.doors, 0, OBJECT_LIMIT)
        or not whole(saved.windows, 0, OBJECT_LIMIT) then return nil end
    local isEnded = saved.state == "ended"
    if saved.state ~= "protected" and not (isEnded and REASONS[saved.reason]) then return nil end
    if not isEnded and saved.reason ~= nil then return nil end
    -- A placed Folk's home: the Folk's qualified ID, under the same add-on.
    local folk = saved.folk
    if folk ~= nil and (not SC.StableValue.isAddonKind(folk) or folk:sub(1, #saved.owner + 1) ~= saved.owner .. ":") then
        return nil
    end
    local point = checkPoint(saved.point)
    local bounds = saved.bounds
    if not point or not plain(bounds) then return nil end
    for _, key in ipairs({ "x1", "y1", "x2", "y2" }) do
        if not whole(bounds[key], -1000000, 1000000) then return nil end
    end
    if not whole(bounds.z, -32, 31) then return nil end
    local objects = readLocators(saved.objects, OBJECT_LIMIT)
    local roomDoors = readLocators(saved.roomDoors, OBJECT_LIMIT)
    if not objects or not roomDoors or #objects + #roomDoors > OBJECT_LIMIT then return nil end
    if (saved.scope == "room") ~= (#roomDoors > 0) then return nil end
    if not plain(saved.unlocked) or #saved.unlocked > OBJECT_LIMIT then return nil end
    local unlocked = {}
    for _, key in ipairs(saved.unlocked) do
        if type(key) ~= "string" or #key > 64 then return nil end
        unlocked[key] = true
    end
    return { handle = handle, owner = saved.owner, scope = saved.scope, houseId = saved.houseId, point = point,
        bounds = { x1 = bounds.x1, y1 = bounds.y1, x2 = bounds.x2, y2 = bounds.y2, z = bounds.z },
        objects = objects, roomDoors = roomDoors, unlocked = unlocked, doors = saved.doors,
        windows = saved.windows, startedHours = saved.startedHours, state = saved.state, reason = saved.reason,
        folk = folk }
end

-- An unreadable section is quarantined by SCPersistence and saved back
-- unchanged; until a readable one loads, no protection starts and no marked
-- object is touched, so a door is never put back on a guess.
function Protect.restore(saved)
    active, ended, history, order = {}, {}, {}, {}
    prefix, serial, unreadable, visitCursor = nil, 0, false, 0
    if saved == nil then return true end
    local okay = plain(saved) and saved.version == 1 and plain(saved.records)
    if okay then
        for field in pairs(saved) do
            if field ~= "version" and field ~= "records" then okay = false end
        end
    end
    local restored, count = {}, 0
    if okay then
        for handle, entry in pairs(saved.records) do
            count = count + 1
            local record = count <= TOTAL * 2 and readRecord(handle, entry)
            if not record then okay = false break end
            restored[handle] = record
        end
    end
    if not okay then
        unreadable = true
        return false, "door protections are unreadable"
    end
    active = restored
    for handle in pairs(active) do order[#order + 1] = handle end
    table.sort(order)
    for _, handle in ipairs(order) do
        if active[handle].state == "ended" then remember(active[handle]) end
    end
    return true
end

function Protect.reset() return Protect.restore(nil) end

Protect.VISITS_PER_PULSE = VISITS_PER_PULSE
DP().registerKind("addon", resolve)
SC.SaveSections.publish("PlaceProtection", Protect)
return Protect
