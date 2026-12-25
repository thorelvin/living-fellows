-- SPDX-License-Identifier: MIT
-- API 1.4 step Q6b0: the shared door protection (SCDoorProtection) and an
-- add-on's protected buildings (SCPlaceProtection) through the public
-- facade, before 1.4 is published: lf.places.protect / release /
-- protectStatus. The world is a stand-in: squares with object lists, doors
-- with health, locks and key locks, double doors whose middle parts the game
-- replaces when they move, garage doors, player-built doors and windows.

local SC = LivingFellows
local API, Host = SC.API, SC.ApiHost
local Protection, Protect = SC.DoorProtection, SC.PlaceProtection
local U = SC.GameplayUtil
local checks = 0
-- The group loads every module up front; registration's requires are no-ops.
function require() return true end

local function check(value, message)
    checks = checks + 1
    assert(value, "api place protection check " .. tostring(checks) .. ": " .. message)
end

local clock, hour = 100000, 500
U.nowMs = function() return clock end
function getGameTime() return { getWorldAgeHours = function() return hour end } end
local player = { x = 50.5, y = 50.5, z = 0 }
function player:getPlayerNum() return 0 end
local playerGone = false
function getSpecificPlayer(index) if index == 0 and not playerGone then return player end end
function getNumActivePlayers() return 1 end
U.canSee = function() return false end
local function moveTo(x, y, z) player.x, player.y, player.z = x, y, z or 0 end

-- Squares --------------------------------------------------------------------

local squares = {}
local function squareKey(x, y, z) return x .. ":" .. y .. ":" .. (z or 0) end
local function tile(x, y, z, building, room)
    local square = { x = x, y = y, z = z, building = building, room = room, objects = {}, special = {} }
    function square:getRoom() return self.room end
    function square:getBuilding() return self.building end
    function square:getObjects() return self.objects end
    function square:getSpecialObjects() return self.special end
    function square:isCanSee() return self.seen == true end
    squares[squareKey(x, y, z)] = square
    return square
end
U.gridSquare = function(x, y, z) return squares[squareKey(x, y, z)] end
local function at(x, y, z) return squares[squareKey(x, y, z)] end

local function remove(list, value)
    for index = #list, 1, -1 do
        if list[index] == value then table.remove(list, index) end
    end
end

local function place(square, object)
    object.square = square
    square.objects[#square.objects + 1] = object
    square.special[#square.special + 1] = object
    return object
end

local function unplace(object)
    remove(object.square.objects, object)
    remove(object.square.special, object)
    object.square = nil
end

local function opening(class, fields)
    local object = { __class = class, mods = {}, health = 500, open = false, locked = false, north = true }
    for field, value in pairs(fields or {}) do object[field] = value end
    function object:getModData() return self.mods end
    function object:getObjectIndex()
        for index, candidate in ipairs(self.square.objects) do
            if candidate == self then return index - 1 end
        end
        return -1
    end
    function object:getNorth() return self.north end
    function object:getHealth() return self.health end
    function object:setHealth(value) self.health = value end
    function object:IsOpen() return self.open end
    function object:isLocked() return self.locked end
    function object:setIsLocked(value) self.locked = value end
    return object
end

local function door(square, fields)
    local object = opening("IsoDoor", fields)
    object.keyLocked = object.keyLocked == true
    function object:isLockedByKey() return self.keyLocked end
    function object:setLockedByKey(value) self.keyLocked = value end
    function object:ToggleDoorSilent() self.open = not self.open end
    return place(square, object)
end

local function thumpable(square, fields)
    local object = opening("IsoThumpable", fields)
    function object:isDoor() return true end
    function object:isLockedByPadlock() return self.padlocked == true end
    return place(square, object)
end

local function window(square, fields)
    local object = opening("IsoWindow", fields)
    function object:isSmashed() return self.smashed == true end
    function object:isGlassRemoved() return false end
    function object:ToggleWindow(actor) self.open, self.toggledBy = not self.open, actor end
    return place(square, object)
end

-- The game's double doors: four parts; opening or closing one moves parts
-- 2 and 3 to other squares as new objects with fresh health, no lock and
-- no modData. Garage doors: a chain of parts.
local CLOSED_X, OPEN_X, CLOSED_Y, OPEN_Y = { 0, 1, 2, 3 }, { 0, 0, 3, 3 }, { 0, 0, 0, 0 }, { 0, 1, 1, 0 }
local function partSquare(family, index, open)
    return at(family.x + (open and OPEN_X or CLOSED_X)[index], family.y + (open and OPEN_Y or CLOSED_Y)[index], 0)
end
local function doubleDoor(x, y, open, health)
    local family = { x = x, y = y, parts = {}, toggles = 0 }
    for index = 1, 4 do
        family.parts[index] = door(partSquare(family, index, open),
            { ddIndex = index, family = family, open = open, health = health })
    end
    return family
end
IsoDoor = {
    getDoubleDoorIndex = function(object) return object.ddIndex or -1 end,
    getDoubleDoorObject = function(object, index) return object.family.parts[index] end,
    isDoubleDoorObstructed = function(object) return object.family.obstructed == true end,
    toggleDoubleDoor = function(object)
        local family = object.family
        local open = not family.parts[1].open
        for index = 1, 4 do family.parts[index].open, family.parts[index].keyLocked = open, false end
        for _, index in ipairs({ 2, 3 }) do
            unplace(family.parts[index])
            family.parts[index] = door(partSquare(family, index, open),
                { ddIndex = index, family = family, open = open, health = 700 })
        end
        family.toggles = family.toggles + 1
    end,
    getGarageDoorIndex = function(object) return object.gdIndex or -1 end,
    getGarageDoorPrev = function(object) return object.previous end,
    getGarageDoorNext = function(object) return object.following end,
}

-- Buildings: squares inside the bounds belong to the building; a ring of
-- outside squares around them. The house descriptor is LF's own, stood in.
local houses, houseRefusal = {}, nil
local function building(x1, y1, x2, y2)
    local house = { id = table.concat({ x1, y1, x2, y2 }, ":"),
        bounds = { x1 = x1, y1 = y1, x2 = x2, y2 = y2 }, openings = {} }
    local owner = { house = house }
    for x = x1 - 1, x2 + 1 do
        for y = y1 - 1, y2 + 1 do
            local inside = x >= x1 and x <= x2 and y >= y1 and y <= y2
            tile(x, y, 0, inside and owner or nil, inside and "hall" or nil)
        end
    end
    houses[#houses + 1] = house
    return house
end
local function listed(house, object, kind)
    house.openings[#house.openings + 1] = { x = object.square.x, y = object.square.y, z = 0,
        objectIndex = object:getObjectIndex(), kind = kind or "door" }
    return object
end

SC.Factions = {
    oddballHouseAt = function(square, _, allowSeen)
        assert(allowSeen == true, "a protection may cover a house the player has seen")
        if houseRefusal then return nil, houseRefusal end
        local owner = square:getBuilding()
        if not owner then return nil, "not_a_candidate_house" end
        return owner.house
    end,
}
local edges = {}
SC.Topology = {
    objectBarricaded = function(object) return object.barricaded == true end,
    barrierBetween = function(from, to)
        local object = edges[from] and edges[from][to]
        if object then return object, "door" end
        return nil, "wall"
    end,
}
local function edge(a, b, object)
    edges[a] = edges[a] or {}
    edges[b] = edges[b] or {}
    edges[a][b], edges[b][a] = object, object
end

-- House A: a front door, an unseen open door, a seen open door, a window
-- left open, a smashed window, a barricaded door, a padlocked and a plain
-- player-built door, a door locked with a key, a door another owner holds,
-- and a back room behind one inside door.
local houseA = building(100, 100, 105, 104)
local front = listed(houseA, door(at(102, 100), { health = 500 }))
local openDoor = listed(houseA, door(at(104, 100), { health = 450, open = true }))
local seenDoor = listed(houseA, door(at(103, 101), { health = 480, open = true }))
at(103, 101).seen = true
local openWindow = listed(houseA, window(at(100, 101), { health = 100, open = true }), "window")
local smashed = listed(houseA, window(at(101, 100), { health = 60, smashed = true }), "window")
local barricaded = listed(houseA, door(at(103, 100), { barricaded = true }))
local padlocked = listed(houseA, thumpable(at(105, 101), { padlocked = true, health = 300 }))
local built = listed(houseA, thumpable(at(105, 102), { health = 300 }))
local keyed = listed(houseA, door(at(100, 103), { locked = true, health = 520 }))
local held = listed(houseA, door(at(101, 104), { health = 610 }))
held.mods.LF_DoorProtection = { owner = "evacuation:someone", health = 610 }
for _, position in ipairs({ { 101, 102 }, { 102, 102 }, { 101, 103 }, { 102, 103 } }) do
    at(position[1], position[2]).room = "back room"
end
local roomDoor = door(at(101, 102), { health = 400 })
edge(at(101, 101), at(101, 102), roomDoor)

-- House B: a closed double door and an open garage door.
local houseB = building(200, 200, 208, 205)
local family = doubleDoor(201, 201, false, 900)
for index = 1, 4 do listed(houseB, family.parts[index]) end
local garage = {}
for index = 1, 3 do
    garage[index] = listed(houseB, door(at(204 + index, 201), { gdIndex = index, open = true, health = 1000 }))
end
garage[1].following, garage[2].previous, garage[2].following, garage[3].previous = garage[2], garage[1], garage[3], garage[2]

-- Add-ons ---------------------------------------------------------------------

check(Host.preview("1.4"), "the preview hook opens 1.4 before any add-on")
local addons = {}
for index = 1, 6 do
    addons[index] = assert(API.addon({ id = "pp.a" .. index, name = "Protect " .. index, version = "1", api = "1.4" }))
end
local one, two = addons[1], addons[2]
local old = assert(API.addon({ id = "pp.old", name = "Protect old", version = "1", api = "1.3" }))
check(type(one.places.protect) == "function" and type(one.places.release) == "function"
    and type(one.places.protectStatus) == "function" and type(one.places.clear) == "function",
    "a 1.4 add-on has lf.places.protect, release and protectStatus beside clear")
check(old.places == nil, "a 1.3 add-on has no lf.places")
SC.State = SC.State or {}
SC.State.active = false
check(Host.seal(), "the add-ons seal")
SC.State.active = true
local function recordOf(id)
    for _, record in ipairs(Host.ordered()) do
        if record.id == id then return record end
    end
end
local function field(result, reason, path)
    return result[1] == nil and result[2] == reason and result[3] == path
end
local function pulses(count) for _ = 1, count or 1 do Protect.pulse() end end

-- Shapes and refusals before anything is touched -------------------------------

local shapes = {
    { 5, nil, "point" }, { setmetatable({ x = 1, y = 1, z = 0 }, {}), nil, "point" },
    { { x = 1, y = 1, z = 0, radius = 2 }, nil, "point" }, { { x = 1.5, y = 1, z = 0 }, nil, "point.x" },
    { { x = 1, z = 0 }, nil, "point.y" }, { { x = 1, y = 1 }, nil, "point.z" },
    { { x = 1, y = 1, z = 32 }, nil, "point.z" }, { { x = 1, y = 1, z = 0 }, 7, "options" },
    { { x = 1, y = 1, z = 0 }, { scope = "room", radius = 1 }, "options" },
    { { x = 1, y = 1, z = 0 }, { scope = "street" }, "options.scope" },
}
for _, case in ipairs(shapes) do
    check(field({ one.places.protect(case[1], case[2]) }, "place_invalid", case[3]), "a bad call names " .. case[3])
end
check(select(2, one.places.protect({ x = 900, y = 900, z = 0 })) == "place_unloaded", "an unloaded spot is refused")
check(select(2, one.places.protect({ x = 99, y = 99, z = 0 })) == "not_in_building", "a spot outdoors is refused")
local houseReasons = {
    { "house_bounds_unavailable", "building_too_large" }, { "player_base_house", "place_in_camp" },
    { "safehouse_reserved", "place_safehouse" }, { "house_claimed_by_faction", "place_claimed" },
    { "house_burned", "nothing_to_protect" }, { "not_a_candidate_house", "player_nearby" },
    { "house_protected", "place_protected" }, { "some_new_reason", "api_unavailable" },
}
for _, case in ipairs(houseReasons) do
    houseRefusal = case[1]
    check(select(2, one.places.protect({ x = 102, y = 102, z = 0 })) == case[2], case[1] .. " reads as " .. case[2])
end
houseRefusal = nil
moveTo(94, 102)
check(select(2, one.places.protect({ x = 102, y = 102, z = 0 })) == "player_nearby",
    "a player within 12 m of the building is too near")
moveTo(50.5, 50.5)
playerGone = true
check(select(2, one.places.protect({ x = 102, y = 102, z = 0 })) == "api_unavailable", "no player, no protection")
playerGone = false
local hallOnly = building(400, 400, 402, 402)
listed(hallOnly, door(at(401, 400)))
at(401, 401).room = "closet"
check(select(2, one.places.protect({ x = 401, y = 401, z = 0 }, { scope = "room" })) == "room_has_no_door",
    "a room with no door of its own is refused")
local bare = building(420, 420, 422, 422)
listed(bare, window(at(421, 420), { health = 0, smashed = true }), "window")
listed(bare, door(at(422, 420), { barricaded = true }))
check(select(2, one.places.protect({ x = 421, y = 421, z = 0 })) == "nothing_to_protect",
    "a building with only smashed windows and barricaded doors has nothing to protect")
check(Protect.activeCount() == 0 and front.health == 500 and not front.locked, "a refused call touches nothing")

-- One building -----------------------------------------------------------------

local handle = one.places.protect({ x = 102, y = 102, z = 0 })
check(type(handle) == "string" and string.match(handle, "^lf%-protect:%d+:%d+$"), "a protection returns a handle")
check(front.locked and front.health == 4500 and front.mods.LF_DoorProtection.owner == "addon:" .. handle
    and front.mods.LF_DoorProtection.locked == false and front.mods.LF_DoorProtection.health == 500,
    "the front door is locked and strengthened, its own values kept in its marker")
check(not openDoor.open and openDoor.locked and openDoor.health == 4450, "an unseen open door closes and locks")
check(seenDoor.open and not seenDoor.locked and seenDoor.health == 4480,
    "a door the player can see stays open but is strengthened")
check(not openWindow.open and openWindow.toggledBy == nil and openWindow.locked and openWindow.health == 4100,
    "an unseen open window closes with no one at it, locks and is strengthened")
check(smashed.mods.LF_DoorProtection == nil and smashed.health == 60 and not smashed.locked
    and barricaded.mods.LF_DoorProtection == nil
    and padlocked.mods.LF_DoorProtection == nil and not padlocked.locked and padlocked.health == 300,
    "smashed windows, barricaded doors and padlocked doors are left alone")
check(built.locked and built.health == 4300, "a player-built door is locked and strengthened")
check(keyed.locked and keyed.health == 4520 and keyed.mods.LF_DoorProtection.locked == true
    and keyed.mods.LF_DoorProtection.keyLocked == false, "a door already locked keeps its lock and its key lock is noted")
check(held.health == 610 and held.mods.LF_DoorProtection.owner == "evacuation:someone",
    "a door another owner protects is not taken over")
check(roomDoor.mods.LF_DoorProtection == nil and not roomDoor.locked, "a building protection leaves inside doors alone")
local status = one.places.protectStatus(handle)
check(status.state == "protected" and status.reason == nil and status.scope == "building" and status.doors == 5
    and status.windows == 1 and status.bounds.x1 == 100 and status.bounds.y2 == 104 and status.handle == handle,
    "its status names the doors and windows it holds")
check(select(2, two.places.protectStatus(handle)) == "protection_not_found"
    and two.places.release(handle) == false, "another add-on can neither see nor release it")
check(select(2, two.places.protect({ x = 102, y = 102, z = 0 })) == "place_protected" and Protect.protects(houseA.id),
    "a protected building cannot be protected twice")

-- While protected: top-ups, damage, a door that comes into view, streamed squares.
front.health = 2400
openWindow.health = 2700
pulses()
check(front.health == 4500 and openWindow.health == 2700,
    "health below the original plus 2000 is topped up; above it, it is left")
check(seenDoor.open, "a seen door is still not closed")
at(103, 101).seen = false
pulses()
check(not seenDoor.open and seenDoor.locked, "once no one sees it, the door closes and locks")
keyed.keyLocked = true
table.insert(built.square.objects, 1, { __class = "IsoObject" })
check(built.mods.LF_DoorProtection and Protection.objectAt(houseA.openings[8]) == nil,
    "a shifted object list no longer finds the player-built door at its old index")

-- The player comes within 12 m.
openWindow.health = 90
moveTo(93.5, 102)
pulses()
status = one.places.protectStatus(handle)
check(status.state == "ended" and status.reason == "player_arrived" and not Protect.protects(houseA.id),
    "at 12 m the protection ends")
check(not front.locked and front.health == 500 and front.mods.LF_DoorProtection == nil,
    "the front door gets its own lock and health back and loses the marker")
check(not openDoor.locked and openDoor.health == 450 and not openDoor.open, "a closed door is not reopened")
check(not openWindow.locked and openWindow.health == 90, "damage below the original stays")
check(keyed.locked and keyed.keyLocked == false and keyed.health == 520,
    "a key-locked door gets both its lock and its key lock back")
check(not built.locked and built.health == 300 and built.mods.LF_DoorProtection == nil,
    "the player-built door is put back although its index moved")
check(held.mods.LF_DoorProtection.owner == "evacuation:someone" and held.health == 610,
    "another owner's door is still untouched")
check(Protect.activeCount() == 0 and one.places.release(handle) == true, "an ended protection can still be released")
moveTo(50.5, 50.5)

-- Double and garage doors.
local handleB = one.places.protect({ x = 203, y = 203, z = 0 })
check(handleB ~= nil, "house B is protected")
local allParts = true
for index = 1, 4 do
    local part = family.parts[index]
    allParts = allParts and part.locked and part.health == 4900
        and part.mods.LF_DoorProtection.owner == "addon:" .. handleB
end
check(allParts and family.toggles == 0, "every part of a closed double door is locked and strengthened")
check(garage[1].open and garage[2].open and not garage[1].locked and garage[3].health == 5000
    and garage[2].mods.LF_DoorProtection ~= nil, "an open garage door is strengthened but never closed")
status = one.places.protectStatus(handleB)
check(status.doors == 7 and status.windows == 0, "the status counts every part")
moveTo(195, 202)
pulses()
check(family.parts[2].health == 900 and not family.parts[3].locked and garage[3].health == 1000
    and family.parts[1].mods.LF_DoorProtection == nil, "every part gets its own values back")
moveTo(50.5, 50.5)

-- An open double door seen when protected closes later as one, and the two
-- parts the game makes new get the same protection.
local houseC = building(240, 240, 248, 245)
local swing = doubleDoor(241, 241, true, 800)
at(241, 241).seen = true
for index = 1, 4 do listed(houseC, swing.parts[index]) end
local handleC = one.places.protect({ x = 243, y = 243, z = 0 })
check(handleC and swing.toggles == 0 and swing.parts[2].open and swing.parts[2].health == 4800,
    "a seen open double door stays open, every part strengthened")
at(241, 241).seen = false
pulses()
local newParts = swing.toggles == 1 and not swing.parts[1].open
for index = 1, 4 do
    local part = swing.parts[index]
    newParts = newParts and part.locked and part.health >= 4700
        and part.mods.LF_DoorProtection and part.mods.LF_DoorProtection.owner == "addon:" .. handleC
end
check(newParts, "once unseen it closes as one; the new middle parts are locked and strengthened too")
swing.parts[2].health = 1000
pulses()
check(swing.parts[2].health == 4700, "a new part is topped up from the parts the locators still find")
check(one.places.release(handleC) and swing.parts[2].health == 700 and not swing.parts[3].locked
    and swing.parts[1].health == 800 and swing.parts[2].mods.LF_DoorProtection == nil,
    "release puts back every part, the new ones to their own fresh values")
check(one.places.protectStatus(handleC).reason == "released", "the status says it was released")

-- An open double door nobody sees closes at once as one; the new middle
-- parts are protected with the rest.
local houseE = building(270, 240, 278, 245)
local unseenSwing = doubleDoor(271, 241, true, 600)
for index = 1, 4 do listed(houseE, unseenSwing.parts[index]) end
local handleE = one.places.protect({ x = 273, y = 243, z = 0 })
local closedAll = handleE ~= nil and unseenSwing.toggles == 1
for index = 1, 4 do
    local part = unseenSwing.parts[index]
    closedAll = closedAll and not part.open and part.locked and part.mods.LF_DoorProtection
        and part.mods.LF_DoorProtection.owner == "addon:" .. handleE
end
check(closedAll and one.places.protectStatus(handleE).doors == 4,
    "an unseen open double door closes as one and all four parts, the new ones too, are protected")
one.places.release(handleE)

-- A double door one of whose parts another owner holds is not taken at all.
local houseD = building(300, 240, 308, 245)
local shared = doubleDoor(301, 241, false, 500)
for index = 1, 4 do listed(houseD, shared.parts[index]) end
shared.parts[3].mods.LF_DoorProtection = { owner = "evacuation:other", health = 500 }
local extraDoor = listed(houseD, door(at(306, 241), { health = 200 }))
local handleD = one.places.protect({ x = 303, y = 243, z = 0 })
check(handleD ~= nil and extraDoor.locked and not shared.parts[1].locked and not shared.parts[2].locked
    and shared.parts[1].mods.LF_DoorProtection == nil and shared.parts[4].health == 500,
    "a double door partly held by another owner is left whole; the building's other door is protected")
one.places.release(handleD)

-- A pulse looks at no more than 24 objects (measured live at about 0.03 ms
-- each); the next pulse goes on where it stopped.
local houseF = building(330, 240, 344, 245)
local panes = {}
for x = 330, 344 do
    panes[#panes + 1] = listed(houseF, window(at(x, 240), { health = 50 }), "window")
    panes[#panes + 1] = listed(houseF, window(at(x, 245), { health = 50 }), "window")
end
local handleF = one.places.protect({ x = 337, y = 242, z = 0 })
local onlyF = Protect.activeCount() == 1
for _, pane in ipairs(panes) do pane.health = 100 end
local function toppedPanes()
    local count = 0
    for _, pane in ipairs(panes) do if pane.health == 4050 then count = count + 1 end end
    return count
end
pulses(1)
local firstPulse = toppedPanes()
pulses(1)
check(handleF ~= nil and onlyF and one.places.protectStatus(handleF).windows == 30
    and firstPulse == 24 and toppedPanes() == 30,
    "one pulse tops up 24 of 30 worn windows, the next pulse the other 6 (first " .. firstPulse .. ")")
one.places.release(handleF)

-- A room: its doors stay locked after 12 m until the player is at each.
local handleR = one.places.protect({ x = 102, y = 103, z = 0 }, { scope = "room" })
check(handleR and roomDoor.locked and roomDoor.health == 4400 and roomDoor.mods.LF_DoorProtection.room == true
    and front.locked, "a room protection locks the room's door and the building's outside")
check(one.places.protectStatus(handleR).scope == "room", "its status says room")
moveTo(93.5, 102)
pulses()
check(not front.locked and front.health == 500 and roomDoor.locked and roomDoor.health == 400,
    "at 12 m the outside opens; the room door stays locked with its own health back")
check(one.places.protectStatus(handleR).state == "ended" and Protect.activeCount() == 1,
    "the protection has ended while the room door waits")
moveTo(101.5, 97)
pulses()
check(roomDoor.locked, "a player 5 m from the room door does not open it")
-- Right above the door: 3.05 m counting the floor as 3 m, within reach but not on its floor.
moveTo(101.5, 102.2, 1)
pulses()
check(roomDoor.locked, "a player right above the room door, one floor up, does not open it")
moveTo(101.5, 99.5)
pulses()
check(not roomDoor.locked and roomDoor.mods.LF_DoorProtection == nil and Protect.activeCount() == 0,
    "within 3.5 m the room door unlocks and the record is done")
check(one.places.protectStatus(handleR).reason == "player_arrived", "its status keeps the reason")
moveTo(50.5, 50.5)
-- A waiting room the add-on releases opens at once.
local handleR2 = one.places.protect({ x = 102, y = 103, z = 0 }, { scope = "room" })
moveTo(93.5, 102)
pulses()
moveTo(50.5, 50.5)
check(roomDoor.locked and one.places.release(handleR2) and not roomDoor.locked
    and roomDoor.mods.LF_DoorProtection == nil and Protect.activeCount() == 0,
    "releasing a room that waits for the player unlocks its door at once")

-- A streamed-out door is put back when its square loads, not before LF is ready.
local handleS = one.places.protect({ x = 102, y = 102, z = 0 })
local frontSquare = front.square
squares[squareKey(102, 100, 0)] = nil
check(one.places.release(handleS) and front.locked and front.health == 4500,
    "a door in an unloaded square keeps its protection for now")
squares[squareKey(102, 100, 0)] = frontSquare
SC.State.active = false
Protection.onSquareLoaded(frontSquare)
check(front.locked, "a square loading before LF is ready changes nothing")
SC.State.active = true
Protection.reconcileLoaded()
check(not front.locked and front.health == 500 and front.mods.LF_DoorProtection == nil,
    "once ready, the door gets its own values back")
local stray = door(at(104, 103), { health = 333, locked = false })
stray.locked, stray.health = true, 4333
stray.mods.LF_DoorProtection = { owner = "addon:lf-protect:1:999", health = 333, locked = false, keyLocked = false }
Protection.onSquareLoaded(stray.square)
check(not stray.locked and stray.health == 333, "a marker of a protection no one knows is put back")
local unknownKind = door(at(104, 102), { health = 200, locked = true })
unknownKind.mods.LF_DoorProtection = { owner = "someday:1", health = 100, locked = false }
Protection.onSquareLoaded(unknownKind.square)
check(unknownKind.locked and unknownKind.health == 200, "a marker of an unknown kind is left as it is")

-- Endings: release, expiry, an add-on gone or disabled ---------------------------

local released = one.places.protect({ x = 102, y = 102, z = 0 })
check(one.places.release(released) and not front.locked
    and one.places.protectStatus(released).reason == "released", "release ends it at once")
check(select(2, one.places.release("lf-protect:1:1")) == "protection_not_found"
    and select(2, one.places.release(7)) == "protection_not_found", "unknown handles are not found")
local expiring = one.places.protect({ x = 102, y = 102, z = 0 })
hour = hour + 167.5
pulses()
check(one.places.protectStatus(expiring).state == "protected", "after six days and 23 hours it still holds")
hour = hour + 0.5
pulses()
check(one.places.protectStatus(expiring).reason == "expired" and not front.locked, "after seven game days it ends")
local gone = two.places.protect({ x = 102, y = 102, z = 0 })
Protect.bindOwnerCheck(function(owner) if owner == "pp.a2" then return false end return true end)
pulses()
check(two.places.protectStatus(gone).reason == "addon_missing" and not front.locked,
    "an add-on missing from the load ends its protections")
Protect.bindOwnerCheck(function() return true end)
local mine = addons[3].places.protect({ x = 102, y = 102, z = 0 })
local theirs = addons[4].places.protect({ x = 203, y = 203, z = 0 })
Host.disable(recordOf("pp.a3"), "places", "fixture_disabled")
check(Protect.status("pp.a3", mine).reason == "addon_disabled" and not front.locked
    and addons[4].places.protectStatus(theirs).state == "protected" and family.parts[1].locked,
    "disabling one add-on's places ends only its protections")
check(select(2, addons[3].places.protect({ x = 102, y = 102, z = 0 })) == "api_unavailable",
    "a disabled add-on cannot protect")
addons[4].places.release(theirs)

-- Limits: four per add-on, sixteen in all -------------------------------------

local small = {}
for index = 1, 18 do
    local house = building(500 + index * 10, 500, 503 + index * 10, 503)
    listed(house, door(at(501 + index * 10, 500), { health = 100 }))
    small[index] = { x = 501 + index * 10, y = 501, z = 0 }
end
local held4 = {}
for index = 1, 4 do held4[index] = addons[4].places.protect(small[index]) end
check(held4[4] ~= nil and select(2, addons[4].places.protect(small[5])) == "protect_limit_reached",
    "a fifth protection of one add-on is refused")
local extra = {}
local slot = 5
for _, addon in ipairs({ addons[1], addons[2], addons[5] }) do
    for _ = 1, 4 do
        extra[#extra + 1] = addon.places.protect(small[slot])
        slot = slot + 1
    end
end
check(#extra == 12 and Protect.activeCount() == 16, "sixteen protections run at once")
check(select(2, addons[6].places.protect(small[18])) == "protect_limit_reached",
    "the seventeenth is refused, from an add-on that holds none")
check(addons[4].places.release(held4[1]) and addons[1].places.protect(small[18]) == nil
    and select(2, addons[1].places.protect(small[18])) == "protect_limit_reached",
    "a released slot is freed but the per-add-on limit still holds")
check(addons[4].places.protect(small[1]) ~= nil, "the add-on that released one may protect again")

-- Save and restore -------------------------------------------------------------

local saved = Protect.export()
check(type(saved) == "table" and saved.version == 1, "the protections are saved")
local count = 0
for _ in pairs(saved.records) do count = count + 1 end
check(count == 16, "every running protection is in the save")
local copy = SC.StableValue.copyStrict(saved, { maxDepth = 6, maxEntries = 40960 })
check(copy ~= nil, "the save fits its section's depth and size")
local sampleHandle = held4[2]
local sampleDoor = at(521, 500).objects[1]
check(sampleDoor.locked and sampleDoor.health == 4100, "a small house's door is protected before the load")
clock = clock + 1000
check(Protect.restore(copy) == true and Protect.activeCount() == 16
    and addons[4].places.protectStatus(sampleHandle).state == "protected", "a saved protection loads and answers")
moveTo(530, 495)
pulses()
check(not sampleDoor.locked and sampleDoor.health == 100, "a loaded protection still ends at 12 m")
moveTo(50.5, 50.5)

local broken = SC.StableValue.copyStrict(Protect.export(), { maxDepth = 6, maxEntries = 40960 })
local anyHandle
for key in pairs(broken.records) do
    anyHandle = key
    break
end
broken.records[anyHandle].scope = "street"
local otherDoor = at(551, 500).objects[1]
check(otherDoor.locked, "another small house is still protected")
local loaded, why = Protect.restore(broken)
check(loaded == false and type(why) == "string", "an unreadable section is refused")
Protection.onSquareLoaded(otherDoor.square)
Protection.reconcile(otherDoor)
check(otherDoor.locked and otherDoor.health == 4100, "until a readable one loads, no marked door is touched")
check(select(2, one.places.protect({ x = 102, y = 102, z = 0 })) == "api_unavailable",
    "and no new protection starts")
check(Protect.restore(nil) == true and Protect.activeCount() == 0, "a save without the section starts empty")
Protection.reconcile(otherDoor)
check(not otherDoor.locked and otherDoor.health == 100, "then a marker with no protection is put back")

local function badRecord(change)
    local good = { version = 1, records = { ["lf-protect:5:1"] = {
        owner = "pp.a1", scope = "building", houseId = "1:1:2:2", point = { x = 1, y = 1, z = 0 },
        bounds = { x1 = 1, y1 = 1, x2 = 2, y2 = 2, z = 0 },
        objects = { { x = 1, y = 1, z = 0, objectIndex = 0, kind = "door", north = true } },
        roomDoors = {}, unlocked = {}, doors = 1, windows = 0, startedHours = 1, state = "protected" } } }
    change(good.records["lf-protect:5:1"], good)
    return good
end
check(Protect.restore(badRecord(function() end)) == true, "a well-formed record loads")
local malformed = {
    function(record) record.owner = "Bad Owner" end,
    function(record) record.state = "paused" end,
    function(record) record.state, record.reason = "ended", "released" end,
    function(record) record.reason = "player_arrived" end,
    function(record) record.objects[1].kind = "fence" end,
    function(record) record.objects[1].objectIndex = -1 end,
    function(record) record.scope = "room" end,
    function(record) record.extra = true end,
    function(record) record.startedHours = 0 / 0 end,
    function(_, whole) whole.version = 2 end,
    function(_, whole) whole.records["bad"] = whole.records["lf-protect:5:1"] end,
}
for index, change in ipairs(malformed) do
    check(Protect.restore(badRecord(change)) == false, "malformed save " .. index .. " is refused")
end
check(Protect.restore(badRecord(function(record)
    record.scope, record.state, record.reason = "room", "ended", "player_arrived"
    record.roomDoors = { { x = 1, y = 2, z = 0, objectIndex = 0, kind = "door", north = true } }
end)) == true, "a room waiting for the player loads")
check(Protect.status("pp.a1", "lf-protect:5:1").reason == "player_arrived", "and answers with its reason")
Protect.reset()

-- Sixteen rooms wait at most; the oldest opens when another would wait.
clock = clock + 1000
Protect.reset()
moveTo(50.5, 50.5)
local roomHouses = {}
for index = 1, 17 do
    local x = 1000 + index * 12
    local house = building(x, 1000, x + 4, 1004)
    listed(house, door(at(x + 2, 1000), { health = 100 }))
    at(x + 1, 1002).room = "room"
    local inner = door(at(x + 1, 1002), { health = 100 })
    edge(at(x + 1, 1001), at(x + 1, 1002), inner)
    roomHouses[index] = { point = { x = x + 1, y = 1002, z = 0 }, inner = inner, x = x }
end
local waits = {}
local adders = { addons[1], addons[2], addons[4], addons[5] }
for index = 1, 17 do
    local addon = adders[(index - 1) % 4 + 1]
    waits[index] = addon.places.protect(roomHouses[index].point, { scope = "room" })
    check(waits[index] ~= nil, "room " .. index .. " is protected")
    -- Within 12 m of this house only, and far from every room door.
    moveTo(roomHouses[index].x + 2, 996)
    pulses()
    moveTo(50.5, 50.5)
    check(roomHouses[index].inner.locked, "room " .. index .. " waits for the player")
end
check(not roomHouses[1].inner.locked and roomHouses[2].inner.locked and Protect.activeCount() == 16,
    "with a seventeenth waiting room the oldest opens; sixteen still wait")
local waitSave = SC.StableValue.copyStrict(Protect.export(), { maxDepth = 6, maxEntries = 40960 })
check(Protect.restore(waitSave) == true and Protect.activeCount() == 16, "sixteen waiting rooms save and load")
Host.disable(recordOf("pp.a5"), "places", "fixture_disabled")
check(not roomHouses[4].inner.locked and not roomHouses[8].inner.locked and roomHouses[5].inner.locked,
    "disabling an add-on opens its waiting rooms")
Protect.reset()

-- Placed Folk homes (0.27.467, lf.folk.define protect) ---------------------
-- Started by SCPlacedSites with the Folk's own house: no day limit, no share
-- of the add-on's four (but inside the sixteen), never visible to the
-- add-on's protectStatus / release, and over once the Folk no longer holds
-- the house.
Protect.reset()
clock = clock + 1000
moveTo(50.5, 50.5)
local holding = {}
SC.Oddballs = { placedHolding = function(id) return holding[id] == true end }
local function homeHouse(x, scope)
    local house = building(x, 3000, x + 4, 3004)
    local front = listed(house, door(at(x + 2, 3000), { health = 100 }))
    local pane = listed(house, window(at(x, 3002), { health = 60 }), "window")
    house.anchor = { x = x + 1, y = 3002, z = 0 }
    local inner
    if scope == "room" then
        at(x + 1, 3002).room = "bedroom"
        inner = door(at(x + 1, 3002), { health = 100 })
        edge(at(x + 1, 3001), at(x + 1, 3002), inner)
    end
    return house, front, pane, inner
end
local homeA, frontA, paneA = homeHouse(3000)
holding["pp.a1:lowell"] = true
local homeHandle = Protect.startHome("pp.a1:lowell", "pp.a1", "building", homeA)
check(homeHandle ~= nil and frontA.locked and frontA.health > 4000 and paneA.health > 4000,
    "a placed Folk's home is locked and strengthened")
local hidden = { one.places.protectStatus(homeHandle) }
check(field(hidden, "protection_not_found", nil), "the add-on cannot read the home's protection")
check(one.places.release(homeHandle) == false and frontA.locked, "nor release it")
check(Protect.protects(homeA.id), "LF's own groups see the home as protected")
-- Not in the add-on's four.
local spare = {}
for index = 1, 4 do
    local house = building(3100 + index * 10, 3000, 3104 + index * 10, 3004)
    listed(house, door(at(3102 + index * 10, 3000), { health = 100 }))
    spare[index] = one.places.protect({ x = 3102 + index * 10, y = 3002, z = 0 })
    check(spare[index] ~= nil, "the add-on still has protection " .. index .. " of 4 beside the home")
end
-- No day limit: the add-on's own protections expire after 7 days, the home does not.
hour = hour + 169
pulses()
check(one.places.protectStatus(spare[1]).reason == "expired" and frontA.locked and frontA.health > 4000,
    "after 7 game days the add-on's protections expire; the home holds")
-- Saved and loaded with the Folk's ID.
local homeSave = SC.StableValue.copyStrict(Protect.export(), { maxDepth = 6, maxEntries = 40960 })
check(homeSave.records[homeHandle].folk == "pp.a1:lowell", "the home is saved with the Folk's ID")
check(Protect.restore(homeSave) == true and Protect.protects(homeA.id), "and loads")
local wrongFolk = SC.StableValue.copyStrict(homeSave, { maxDepth = 6, maxEntries = 40960 })
wrongFolk.records[homeHandle].folk = "pp.a2:lowell"
check(Protect.restore(wrongFolk) == false, "a home saved under another add-on's Folk is refused")
local badFolk = SC.StableValue.copyStrict(homeSave, { maxDepth = 6, maxEntries = 40960 })
badFolk.records[homeHandle].folk = 12
check(Protect.restore(badFolk) == false, "a home with a malformed Folk ID is refused")
check(Protect.restore(homeSave) == true, "the good save loads again")
-- The player comes within 12 m: the home is put back exactly.
moveTo(3002.5, 2992.5)
pulses()
check(not frontA.locked and frontA.health == 100 and paneA.health == 60 and not Protect.protects(homeA.id),
    "at 12 m the home's doors and windows are put back")
moveTo(50.5, 50.5)
-- The Folk no longer holds the house (died, left or joined): put back at once,
-- room doors included.
local homeB, frontB, _, innerB = homeHouse(3300, "room")
holding["pp.a2:roy"] = true
local roomHome = Protect.startHome("pp.a2:roy", "pp.a2", "room", homeB)
check(roomHome and frontB.locked and innerB.locked, "a room home locks its room door and the outside")
holding["pp.a2:roy"] = false
pulses()
check(not frontB.locked and not innerB.locked and not Protect.protects(homeB.id),
    "once the Folk no longer holds the house, every door is put back")
-- The add-on gone ends it too.
local homeC, frontC = homeHouse(3400)
holding["pp.a3:bev"] = true
check(Protect.startHome("pp.a3:bev", "pp.a3", "building", homeC) and frontC.locked, "a third home is protected")
Protect.bindOwnerCheck(function(owner) return owner ~= "pp.a3" end)
pulses()
check(not frontC.locked, "a home of an add-on that is gone is put back")
Protect.bindOwnerCheck(function() return true end)
-- The player came within 12 m, so the room door waits for them; then the
-- Folk no longer holds the house: the waiting room door opens too.
local homeF, frontF, _, innerF = homeHouse(3700, "room")
holding["pp.a2:gus"] = true
check(Protect.startHome("pp.a2:gus", "pp.a2", "room", homeF) and innerF.locked, "a room home for the wait case")
moveTo(3702.5, 2990.5)
pulses()
check(not frontF.locked and innerF.locked, "at 12 m the outside is put back and the room door waits")
holding["pp.a2:gus"] = false
pulses()
check(not innerF.locked, "once the Folk no longer holds the house, the waiting room door opens")
moveTo(50.5, 50.5)
-- releaseHome (the Folk's group was never made) puts it back at once.
local homeD, frontD = homeHouse(3500)
holding["pp.a4:kit"] = true
local doomed = Protect.startHome("pp.a4:kit", "pp.a4", "building", homeD)
check(doomed and frontD.locked and Protect.releaseHome(doomed) == true and not frontD.locked,
    "releaseHome puts the house back at once")
check(Protect.releaseHome(spare[2]) == false, "releaseHome never touches an add-on's own protection")
-- Refusals: player within 12 m, bad scope, the sixteen.
moveTo(3602.5, 2995.5)
local homeE = homeHouse(3600)
local near = { Protect.startHome("pp.a1:near", "pp.a1", "building", homeE) }
check(near[1] == nil and near[2] == "player_nearby", "no home protection with the player within 12 m")
moveTo(50.5, 50.5)
local badScope = { Protect.startHome("pp.a1:near", "pp.a1", "garden", homeE) }
check(badScope[1] == nil and badScope[2] == "place_invalid", "a bad scope is refused")
Protect.reset()
local filled = 0
for index = 1, 16 do
    local house = homeHouse(4000 + index * 10)
    holding["pp.a5:f" .. index] = true
    if Protect.startHome("pp.a5:f" .. index, "pp.a5", "building", house) then filled = filled + 1 end
end
local extra = homeHouse(4300)
local over = { Protect.startHome("pp.a5:f17", "pp.a5", "building", extra) }
check(filled == 16 and over[1] == nil and over[2] == "protect_limit_reached",
    "homes count toward the sixteen: 16 start, the 17th is refused")
local overAddon = { addons[6].places.protect({ x = extra.anchor.x, y = 3002, z = 0 }) }
check(overAddon[1] == nil and overAddon[2] == "protect_limit_reached", "and an add-on's call sees the same sixteen")
Protect.reset()

-- A placed household's home (0.27.469): the household's own word decides
-- (SCAddonGroups.holding), never the Folk ledger, which knows nothing of it.
local households = {}
SC.AddonGroups = { holding = function(id) return households[id] end }
local homeG, frontG = homeHouse(4600)
households["pp.a6:kirbys"] = true
holding["pp.a6:kirbys"] = false
check(Protect.startHome("pp.a6:kirbys", "pp.a6", "building", homeG) and frontG.locked, "a placed household's home is protected")
pulses()
check(frontG.locked and Protect.protects(homeG.id), "it holds while the household lives there (the Folk ledger says no)")
households["pp.a6:kirbys"] = false
pulses()
check(not frontG.locked and not Protect.protects(homeG.id), "once nobody unrecruited is home it is put back")
-- A Folk's home is still the Folk ledger's (holding nil: not a group).
local homeH, frontH = homeHouse(4700)
holding["pp.a6:lowell"] = true
check(Protect.startHome("pp.a6:lowell", "pp.a6", "building", homeH) and frontH.locked, "a Folk home beside it")
pulses()
check(frontH.locked, "a Folk's home follows the Folk ledger")
Protect.reset()
SC.AddonGroups = nil
SC.Oddballs = nil

SC_TEST_REPORT = "API place protection PASS: " .. checks .. " checks"
