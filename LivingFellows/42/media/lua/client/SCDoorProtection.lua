-- SPDX-License-Identifier: MIT
-- Door and window protection, shared by the Evacuation Shelter and add-on
-- protections (SCPlaceProtection). A protected opening is locked, given a
-- large health reserve and, when no player can see it, quietly closed. When
-- its protection ends it gets its own health and lock back: health is never
-- raised above the original, and damage taken below it stays.
--
-- Each object carries one marker in its modData with its owner and its
-- original values, so an object in a square that was not loaded is put back
-- when the square loads. An owner kind answers what each marked object should
-- be now: "protected" (reserve and lock), "locked" (lock only: a room door
-- after the reserve is released) or "ended" (everything put back).
local SC = LivingFellows
local Protection = {}
SC.DoorProtection = Protection

local MARKER, LEGACY = "LF_DoorProtection", "LF_EvacuationDoor"
local RESERVE = 4000
local PART_LIMIT = 8

local kinds = {}
local deferred = setmetatable({}, { __mode = "k" })

local function U() return SC.GameplayUtil end

local function read(value, method, ...)
    return (U().call(value, method, ...))
end

local function isDoor(object)
    if U().instanceOf(object, "IsoDoor") then return true end
    return U().instanceOf(object, "IsoThumpable") and read(object, "isDoor") == true
end

local function kindOf(object)
    if isDoor(object) then return "door" end
    if U().instanceOf(object, "IsoWindow") then return "window" end
end

-- Only intact, unbarricaded, unpadlocked doors and windows can be protected.
-- Anything else stays exactly as it is.
local function eligible(object)
    local kind = kindOf(object)
    if not kind then return nil end
    local health = read(object, "getHealth")
    if type(health) ~= "number" or health <= 0 or read(object, "isDestroyed") == true then return nil end
    if SC.Topology.objectBarricaded(object) or read(object, "isLockedByPadlock") == true
        or read(object, "isPermaLocked") == true then return nil end
    if kind == "window" and (read(object, "isSmashed") == true or read(object, "isGlassRemoved") == true) then
        return nil
    end
    return kind
end
Protection.eligible = eligible

local function isOpen(object) return read(object, "IsOpen") == true end

local function hasKeyLock(object)
    return U().hasMethod(object, "isLockedByKey") and U().hasMethod(object, "setLockedByKey")
end

-- A door the game locks with a key keeps two flags; trying a locked door that
-- has a key turns the key lock on, so both are put back, key lock first.
local function setLock(object, locked, keyLocked)
    if keyLocked ~= nil and hasKeyLock(object) then U().call(object, "setLockedByKey", keyLocked == true, false) end
    U().call(object, "setIsLocked", locked == true)
    if read(object, "isLocked") ~= (locked == true) then return false end
    return keyLocked == nil or not hasKeyLock(object) or read(object, "isLockedByKey") == (keyLocked == true)
end

-- The game's own double and garage door helpers (static, on IsoDoor).
local function doorStatic(name, ...)
    if IsoDoor == nil then return nil end
    local okay, value = SC.Call.static(IsoDoor, name, ...)
    if okay then return value end
end

-- Every object of a double door (four) or a garage door (a chain); one
-- object otherwise.
function Protection.parts(object)
    if not U().instanceOf(object, "IsoDoor") and not U().instanceOf(object, "IsoThumpable") then
        return { object }
    end
    local parts, seen = {}, {}
    local function add(part)
        if part ~= nil and not seen[part] and #parts < PART_LIMIT then
            seen[part] = true
            parts[#parts + 1] = part
        end
    end
    local index = doorStatic("getDoubleDoorIndex", object)
    if type(index) == "number" and index ~= -1 then
        for part = 1, 4 do add(doorStatic("getDoubleDoorObject", object, part)) end
        add(object)
        return parts, "double"
    end
    index = doorStatic("getGarageDoorIndex", object)
    if type(index) == "number" and index ~= -1 then
        local first, steps = object, 0
        while steps < PART_LIMIT do
            local previous = doorStatic("getGarageDoorPrev", first)
            if previous == nil then break end
            first, steps = previous, steps + 1
        end
        local part = first
        while part ~= nil and #parts < PART_LIMIT do
            add(part)
            part = doorStatic("getGarageDoorNext", part)
        end
        add(object)
        return parts, "garage"
    end
    return { object }
end

-- The local players: an open door closes only where none of them can see.
function Protection.viewers()
    local list = {}
    if type(getSpecificPlayer) ~= "function" then return list end
    local count = type(getNumActivePlayers) == "function" and getNumActivePlayers() or 1
    for index = 0, math.min(4, count) - 1 do
        local okay, player = pcall(getSpecificPlayer, index)
        if okay and player and not U().isDead(player) then list[#list + 1] = player end
    end
    return list
end

-- Parts 1 and 4 of a double door stay where they are; the game removes
-- parts 2 and 3 and makes new ones (no modData, lock or health of their own)
-- each time the door opens or closes.
local function stablePart(parts)
    for _, part in ipairs(parts) do
        local index = doorStatic("getDoubleDoorIndex", part)
        if index == 1 or index == 4 then return part end
    end
end

local function squareSeen(square, viewers)
    for _, viewer in ipairs(viewers or {}) do
        local number = read(viewer, "getPlayerNum")
        if type(number) == "number" and read(square, "isCanSee", number) ~= false then return true end
        if U().canSee(viewer, square) then return true end
    end
    return false
end
Protection.squareSeen = squareSeen

-- Closes an open object nobody can see. A double door moves as one, so the
-- game's own toggle closes it, never part by part, and only when nothing is
-- in its way. An open garage door stays open: the game's check for a car or
-- a crate under it is not reachable from Lua.
local function closeUnseen(object, family, viewers)
    if not isOpen(object) then return true end
    if family == "garage" or squareSeen(U().squareOf(object), viewers) then return false end
    if family == "double" then
        if doorStatic("isDoubleDoorObstructed", object) ~= false then return false end
        doorStatic("toggleDoubleDoor", object, false)
    elseif kindOf(object) == "window" then
        U().call(object, "ToggleWindow", nil)
    else
        U().call(object, "ToggleDoorSilent")
    end
    return not isOpen(object)
end

local function point(square)
    local x, y, z = U().position(square)
    if x ~= nil then return { x = x, y = y, z = z } end
end

function Protection.locator(object)
    local position = point(U().squareOf(object))
    local index, north = read(object, "getObjectIndex"), read(object, "getNorth")
    local kind = kindOf(object)
    if not position or not kind or type(index) ~= "number" or index < 0
        or type(north) ~= "boolean" then return nil end
    position.objectIndex, position.kind, position.north = index, kind, north
    return position
end

function Protection.objectAt(locator)
    if type(locator) ~= "table" then return nil end
    local square = U().gridSquare(locator.x, locator.y, locator.z or 0)
    local objects = read(square, "getObjects")
    local object = objects and SC.NativeList.get(objects, locator.objectIndex)
    if object and kindOf(object) == locator.kind
        and (locator.north == nil or read(object, "getNorth") == locator.north) then
        return object
    end
end

-- Markers -----------------------------------------------------------------

-- The marker an older save left on an Evacuation Shelter door becomes the
-- shared marker: the shelter locked only doors that were unlocked, and never
-- locked an outside door.
local function adopt(data)
    local old = data[LEGACY]
    if type(old) ~= "table" or type(old.owner) ~= "string" then return nil end
    local marker = { owner = "evacuation:" .. old.owner, health = old.health }
    if old.locked == true then marker.locked, marker.keyLocked, marker.room = false, false, true end
    data[LEGACY], data[MARKER] = nil, marker
    return marker
end

local function markerOf(object)
    local data = U().modData(object)
    if not data then return nil end
    local marker = data[MARKER]
    if marker == nil then marker = adopt(data) end
    if type(marker) == "table" and type(marker.owner) == "string" then return marker, data end
    return nil, data
end
Protection.markerOf = markerOf

local function ownerOf(object)
    local marker = markerOf(object)
    return marker and marker.owner or nil
end
Protection.ownerOf = ownerOf

-- Visits every object on a square that carries a marker (new or older).
function Protection.markedOn(square, callback)
    local list = read(square, "getSpecialObjects")
    if not list or SC.NativeList.size(list) == 0 then return end
    SC.NativeList.each(list, function(object)
        if kindOf(object) then
            local marker = markerOf(object)
            if marker then callback(object, marker) end
        end
    end)
end

-- Kinds ------------------------------------------------------------------

-- resolve(id, marker, object) -> "protected", "locked", "ended" or nil while
-- the owner's state is not known yet (nothing changes).
function Protection.registerKind(kind, resolve)
    kinds[kind] = resolve
end

local function desiredFor(object, marker)
    local kind, id = string.match(marker.owner, "^([%w_]+):(.+)$")
    local resolve = kind and kinds[kind]
    if not resolve then return nil end
    return resolve(id, marker, object)
end

-- State ------------------------------------------------------------------

local function restoreHealth(object, marker)
    if marker.health == nil then return true end
    local current = read(object, "getHealth")
    if type(current) == "number" and current > marker.health then
        U().call(object, "setHealth", marker.health)
        if read(object, "getHealth") ~= marker.health then return false end
    end
    marker.health = nil
    return true
end

local function pad(object, marker)
    local current = read(object, "getHealth")
    if type(current) ~= "number" or current <= 0 or type(marker.health) ~= "number" then return end
    if current < marker.health + RESERVE / 2 then U().call(object, "setHealth", marker.health + RESERVE) end
end

local function holdLock(object, marker)
    if marker.locked == nil or isOpen(object) or read(object, "isLocked") == true then return end
    U().call(object, "setIsLocked", true)
end

local function restoreLock(object, marker)
    if marker.locked == nil then return true end
    if isOpen(object) then
        -- An open object keeps no lock; one that was locked stays unlocked.
        if read(object, "isLocked") == true then U().call(object, "setIsLocked", false) end
    elseif not setLock(object, marker.locked, marker.keyLocked) then
        return false
    end
    marker.locked, marker.keyLocked = nil, nil
    return true
end

-- Applies one desired state; returns false while a write did not stick.
-- A protected object left open (seen when it was protected, or opened since)
-- closes as soon as no player can see it.
function Protection.apply(object, marker, desired, viewers)
    if desired == "protected" then
        if isOpen(object) then
            local parts, family = Protection.parts(object)
            local stable = family == "double" and stablePart(parts)
            if closeUnseen(object, family, viewers or Protection.viewers()) and stable then
                -- The new parts get the same protection as the rest.
                Protection.protect(stable, marker.owner, { room = marker.room, lock = marker.locked ~= nil })
                return true
            end
        end
        pad(object, marker)
        holdLock(object, marker)
        return true
    end
    if desired == "locked" then
        local health = restoreHealth(object, marker)
        holdLock(object, marker)
        return health
    end
    if desired ~= "ended" then return true end
    local health = restoreHealth(object, marker)
    local lock = restoreLock(object, marker)
    if health and lock then
        local data = U().modData(object)
        if data then data[MARKER] = nil end
        return true
    end
    return false
end

function Protection.reconcile(object)
    local marker = markerOf(object)
    if not marker then return true end
    local desired = desiredFor(object, marker)
    if desired == nil then return true end
    return Protection.apply(object, marker, desired)
end

-- Protects one object (all parts of a double or garage door) for owner.
-- options: room (locked until the owner says otherwise), viewers (who must
-- not see a door close), lock (default true). Returns the number of objects
-- protected and the list of them, or nil and a reason when none could be.
function Protection.protect(object, owner, options)
    options = options or {}
    if not eligible(object) then return nil, "not_protectable" end
    local parts, family = Protection.parts(object)
    for _, part in ipairs(parts) do
        local other = ownerOf(part)
        if other and other ~= owner then return nil, "in_use" end
    end
    -- An open object someone can see stays open for now; the pulse closes it
    -- once nobody does.
    local stable = family == "double" and stablePart(parts)
    if closeUnseen(object, family, options.viewers or Protection.viewers()) and stable then
        parts = Protection.parts(stable)
    end
    local protected = {}
    for _, part in ipairs(parts) do
        local data = U().modData(part)
        if data and eligible(part) then
            local marker = markerOf(part)
            if not marker then
                marker = { owner = owner, health = read(part, "getHealth") }
                if options.lock ~= false then
                    marker.locked = read(part, "isLocked") == true
                    if hasKeyLock(part) then marker.keyLocked = read(part, "isLockedByKey") == true end
                end
                if options.room then marker.room = true end
                data[MARKER] = marker
            end
            if marker.owner == owner then
                pad(part, marker)
                holdLock(part, marker)
                protected[#protected + 1] = part
            end
        end
    end
    if #protected == 0 then return nil, "not_protectable" end
    return #protected, protected
end

-- Calls back once for each loaded object of owner at the given locators,
-- also when its object index moved (the marker, not the index, decides) and
-- for every part of a double or garage door found there, wherever the game
-- has moved its parts since.
function Protection.forObjects(owner, locators, callback)
    local seen = {}
    local function visit(object)
        for _, part in ipairs((Protection.parts(object))) do
            if not seen[part] then
                local marker = markerOf(part)
                if marker and marker.owner == owner then
                    seen[part] = true
                    callback(part, marker)
                end
            end
        end
    end
    for _, locator in ipairs(locators or {}) do
        local object = Protection.objectAt(locator)
        local found = object and ownerOf(object) == owner
        if found then visit(object) end
        local square = not found and U().gridSquare(locator.x, locator.y, locator.z or 0)
        if square then
            Protection.markedOn(square, function(marked, marker)
                if marker.owner == owner then visit(marked) end
            end)
        end
    end
end

-- Brings every loaded object of owner to its desired state; false while a
-- write did not stick (the caller tries again on its next pulse).
function Protection.reconcileOwner(owner, locators)
    local settled, viewers = true, nil
    Protection.forObjects(owner, locators, function(object, marker)
        local desired = desiredFor(object, marker)
        if desired == "protected" and viewers == nil and isOpen(object) then viewers = Protection.viewers() end
        if desired ~= nil and not Protection.apply(object, marker, desired, viewers) then settled = false end
    end)
    return settled
end

-- Streamed squares --------------------------------------------------------

function Protection.onSquareLoaded(square)
    Protection.markedOn(square, function(object)
        if SC.State and SC.State.active == true then Protection.reconcile(object)
        else deferred[object] = true end
    end)
end

function Protection.reconcileLoaded()
    for object in pairs(deferred) do Protection.reconcile(object) end
    Protection.reset()
end

function Protection.reset()
    deferred = setmetatable({}, { __mode = "k" })
end

Protection.MARKER, Protection.RESERVE = MARKER, RESERVE
return Protection
