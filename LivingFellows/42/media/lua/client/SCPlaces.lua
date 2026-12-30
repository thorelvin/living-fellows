-- SPDX-License-Identifier: MIT
-- Places for add-ons: confirmed crossings and a spot described in words
-- from streets and rooms. Watches last one session. Add-ons set them
-- again when the game is ready.

local SC = LivingFellows
local Places = {}
SC.Places = Places

local WATCHES_PER_OWNER, RADIUS_MAX, SIDE_MAX = 64, 100, 200
-- A building whose middle is this close to a street is "on" it.
local NEAR_STREET_M = 20
local CACHE_LIMIT = 128
local rules = {
    area = "must be a plain table: x, y and radius, or x1, y1, x2 and y2, with optional z and who",
    who = "must be player, companions or people",
    coordinate = "must be a whole map coordinate",
    level = "must be a whole map level from -32 to 31",
    radius = "must be a number of meters from 1 to 100",
    side = "must be at least the first corner and at most 200 meters past it",
    point = "must be a plain table with whole-number x and y and an optional z",
}
-- LF's building classes, as add-ons see them, and as words.
local KINDS = {
    residence = "house", store = "store", gas_station = "gas_station", police = "police",
    fire = "fire_station", unclassified = "building",
}
local WORDS = {
    house = "house", store = "store", gas_station = "gas station", police = "police station",
    fire_station = "fire station", building = "building",
}
local DIRECTIONS = {
    N = "north", S = "south", E = "east", W = "west",
    NE = "northeast", NW = "northwest", SE = "southeast", SW = "southwest",
}

local watches, byHandle, counts = {}, {}, {}
local scopes, pending = {}, nil
local zoneCount, zoneClock, zonePass = 0, nil, 0
local prefix, serial = nil, 0
local cache, cacheOrder = {}, {}

local function U() return SC.GameplayUtil end

local function whole(value, lower, upper)
    return type(value) == "number" and value == value and value >= lower and value <= upper and value % 1 == 0
end

local function localPlayer()
    if type(getSpecificPlayer) ~= "function" then return nil end
    local okay, player = pcall(getSpecificPlayer, 0)
    if okay then return player end
end

local function plain(value)
    return type(value) == "table" and getmetatable(value) == nil
end

-- Returns a copied circle { circle, x, y, z, radius } or box { x1, y1, x2, y2, z }.
local function checkArea(area)
    if not plain(area) then return nil, "area", rules.area end
    local circle = area.radius ~= nil
    for key in pairs(area) do
        local allowed = key == "z" or key == "who"
            or circle and (key == "x" or key == "y" or key == "radius")
            or not circle and (key == "x1" or key == "y1" or key == "x2" or key == "y2")
        if not allowed then return nil, "area", rules.area end
    end
    if area.who ~= nil and area.who ~= "player" and area.who ~= "companions" and area.who ~= "people" then
        return nil, "area.who", rules.who
    end
    if area.z ~= nil and not whole(area.z, -32, 31) then return nil, "area.z", rules.level end
    if circle then
        if not whole(area.x, -1000000, 1000000) then return nil, "area.x", rules.coordinate end
        if not whole(area.y, -1000000, 1000000) then return nil, "area.y", rules.coordinate end
        local radius = area.radius
        if type(radius) ~= "number" or radius ~= radius or radius < 1 or radius > RADIUS_MAX then
            return nil, "area.radius", rules.radius
        end
        return { circle = true, x = area.x, y = area.y, z = area.z, radius = radius }
    end
    if not whole(area.x1, -1000000, 1000000) then return nil, "area.x1", rules.coordinate end
    if not whole(area.y1, -1000000, 1000000) then return nil, "area.y1", rules.coordinate end
    if not whole(area.x2, area.x1, area.x1 + SIDE_MAX) then return nil, "area.x2", rules.side end
    if not whole(area.y2, area.y1, area.y1 + SIDE_MAX) then return nil, "area.y2", rules.side end
    return { x1 = area.x1, y1 = area.y1, x2 = area.x2, y2 = area.y2, z = area.z }
end

-- A circle is measured from the middle of its square; a box holds whole squares.
local function inside(area, x, y, z)
    if area.z ~= nil and math.floor(z) ~= area.z then return false end
    if area.circle then
        local dx, dy = x - (area.x + 0.5), y - (area.y + 0.5)
        return dx * dx + dy * dy <= area.radius * area.radius
    end
    return x >= area.x1 and x < area.x2 + 1 and y >= area.y1 and y < area.y2 + 1
end

local function wake(on)
    local scheduler = SC.Scheduler
    if scheduler and scheduler.setEnabled then scheduler.setEnabled("place-watches", on) end
end

-- Keep the unrounded position for the shape test. A missing square or
-- unreadable level is a gap in observation, never a move to ground level.
local function observe(list, actor, who, id)
    local u = U()
    if not actor or u.isDead(actor) then return end
    if (id or u.hasMethod(actor, "getSquare") or u.hasMethod(actor, "getCurrentSquare"))
        and not u.squareOf(actor) then return end
    local x, y, z
    if type(actor) == "table" and actor.x ~= nil then
        x, y, z = actor.x, actor.y, actor.z
    else
        x = u.call(actor, "getX")
        y = u.call(actor, "getY")
        z = u.call(actor, "getZ")
    end
    local finite = SC.StableValue.isFinite
    if not finite(x) or not finite(y) or not finite(z) or math.abs(math.floor(x)) > 1000000
        or math.abs(math.floor(y)) > 1000000 or z < -32 or z >= 32 then return end
    local point = { actor = actor, who = who, id = id, x = x, y = y, z = z }
    list[#list + 1] = point
    list[id or "player"] = point
end

local function personScope(owner)
    if type(owner) == "string" then return "people:" .. owner end
end

-- Escorts retain their original owner while temporarily recruited. A
-- household or bandit can have an add-on source without being Strange Folk.
local function scopeOf(record)
    if SC.PeopleEscort and SC.PeopleEscort.isEscorted(record) then
        return personScope(record.source)
    end
    if record.recruited == true then return "companions" end
    local strangers = SC.PeopleStrangers
    if not strangers or record.recruited ~= false then return nil end
    local owner, folk = strangers.source(record)
    if folk then
        if strangers.folkOwner(folk) == owner then return personScope(owner) end
    elseif strangers.is(record) then
        return personScope(owner)
    end
end

local function enroll(watch)
    scopes[watch.scope] = (scopes[watch.scope] or 0) + 1
    watches[#watches + 1] = watch
    byHandle[watch.handle] = watch
    if #watches == 1 then wake(true) end
end

-- Seed the player immediately. Multiple people watches share their first
-- scheduled observation instead of scanning the roster during registration.
function Places.watch(owner, area, onEnter, onLeave, canQueue)
    local copy, path, rule = checkArea(area)
    if not copy then return nil, "place_invalid", path, rule end
    if onEnter ~= nil and type(onEnter) ~= "function" then
        return nil, "place_invalid", "onEnter", "must be a function"
    end
    if onLeave ~= nil and type(onLeave) ~= "function" then
        return nil, "place_invalid", "onLeave", "must be a function"
    end
    if (counts[owner] or 0) >= WATCHES_PER_OWNER then return nil, "watch_limit_reached" end
    if not prefix then prefix = "lf-place:" .. tostring(math.floor(U().nowMs())) .. ":" end
    serial = serial + 1
    local handle = prefix .. tostring(serial)
    local scope = area.who == "people" and personScope(owner) or area.who or "player"
    local watch = { handle = handle, owner = owner, area = copy, scope = scope,
        onEnter = onEnter, onLeave = onLeave, canQueue = canQueue, previous = {} }
    if scope == "player" then observe(watch.previous, localPlayer(), "player") end
    enroll(watch)
    counts[owner] = (counts[owner] or 0) + 1
    return handle
end

local function drop(index, watch)
    -- A callback can remove itself or a later watch mid-pass. Preserve
    -- iteration order only when the live list is about to shift.
    if pending and pending.watches == watches then
        local copy = {}
        for i, entry in ipairs(watches) do copy[i] = entry end
        watches = copy
    end
    table.remove(watches, index)
    scopes[watch.scope] = scopes[watch.scope] - 1
    if scopes[watch.scope] == 0 then scopes[watch.scope] = nil end
    byHandle[watch.handle] = nil
    if watch.row then
        zoneCount = zoneCount - 1
        if zoneCount == 0 then zoneClock = nil end
    else
        counts[watch.owner] = (counts[watch.owner] or 1) - 1
        if counts[watch.owner] <= 0 then counts[watch.owner] = nil end
    end
    if #watches == 0 then
        pending = nil
        wake(false)
    end
end

function Places.unwatch(owner, handle)
    local watch = type(handle) == "string" and byHandle[handle] or nil
    if not watch or watch.owner ~= owner then return false, "watch_not_found" end
    for index, entry in ipairs(watches) do
        if entry == watch then
            drop(index, watch)
            return true
        end
    end
    return false, "watch_not_found"
end

-- Named player zones use the same shapes, player observations and bounded
-- scheduler as watches. Only an explicit watch emits crossing events.
local zoneOwners, characterSerial = {}, 0
local MAX_ZONES = 16

local function zonesFor(owner, read)
    local state = zoneOwners[owner]
    if state then return state end
    local rows = read(owner)
    if not rows then return nil end
    state = { rows = rows, active = {}, prior = {}, removed = {}, changed = {}, count = 0 }
    for name in pairs(rows) do
        state.count = state.count + 1
        state.prior[name] = true
    end
    zoneOwners[owner] = state
    return state
end

local function sameBounds(row, area)
    return row.z == area.z and row.x == area.x and row.y == area.y and row.radius == area.radius
        and row.x1 == area.x1 and row.y1 == area.y1 and row.x2 == area.x2 and row.y2 == area.y2
end

-- In single player the local player ID is shared by successive survivors.
-- Stamp only a character that participates in a timed zone.
local function zoneCharacter(actor)
    local data = U().modData(actor)
    if not data then return nil end
    local key = data.SC_ZoneCharacter
    if key == nil then
        characterSerial = characterSerial + 1
        key = "z" .. tostring(math.floor(U().nowMs())) .. "-" .. tostring(characterSerial)
        data.SC_ZoneCharacter = key
    end
    if type(key) == "string" and #key > 0 and #key <= 96 then return key end
end

local function stamp(point)
    if not point then return false end
    point.time = zoneClock()
    if point.time then point.character = zoneCharacter(point.actor) end
    return point
end

local function zoneSample()
    local list = {}
    observe(list, localPlayer(), "player")
    return stamp(list.player)
end

local function breakInterval(zone)
    zone.time, zone.row.inside, zone.row.hours = nil, nil, nil
end

local function advanceZone(zone, point)
    if not point or not point.character then
        breakInterval(zone)
        return
    end
    local row, now = zone.row, point.time
    local here = inside(zone.area, point.x, point.y, point.z)
    if row.character ~= point.character then
        breakInterval(zone)
        row.character = point.character
        row.totalInsideHours, row.totalOutsideHours = 0, 0
        row.lastInsideHours, row.lastOutsideHours = nil, nil
    end
    if zone.time and now < zone.time then breakInterval(zone) end
    if zone.time then
        -- Attribute an observed crossing to the instant it was seen.
        local delta = now - zone.time
        local total = row.inside and "totalInsideHours" or "totalOutsideHours"
        row[total] = row[total] + delta
        row.hours = row.hours + delta
        if here ~= row.inside then
            row[row.inside and "lastInsideHours" or "lastOutsideHours"] = row.hours
        end
    end
    -- On re-arm a matching saved side resumes from its confirmed hours.
    -- No clock value persists across observations lost to a reload.
    if here ~= row.inside then row.hours = 0 end
    row.inside, zone.time = here, now
end

-- A budget limit can split one observation across several updates. Drain
-- it before a direct read or save, once, even when that observation was
-- a missing player. A zone added partway through starts at the live read.
local function applyPending(zone)
    if pending and zone.pass ~= zonePass then
        zone.pass = zonePass
        advanceZone(zone, pending.zonePoint)
    end
end

local function newZone(area)
    return { x = area.x, y = area.y, radius = area.radius, z = area.z,
        x1 = area.x1, x2 = area.x2, y1 = area.y1, y2 = area.y2,
        totalInsideHours = 0, totalOutsideHours = 0 }
end

function Places.trackZone(owner, name, area, read, clock)
    local bounds, path, rule = checkArea(area)
    if not bounds then return false, "place_invalid", path, rule end
    if area.who and area.who ~= "player" then
        return false, "place_invalid", "area.who", "must be player for a timed zone"
    end
    local state = zonesFor(owner, read)
    if not state then return false, "api_unavailable" end
    local row = state.rows[name]
    if row and not sameBounds(row, bounds) then return false, "zone_name_taken" end
    local current = state.active[name]
    if current then
        applyPending(current)
        advanceZone(current, zoneSample())
        return true
    end
    if not row then
        if state.count >= MAX_ZONES then return false, "zone_limit_reached" end
        row = newZone(bounds)
        state.rows[name] = row
        state.count = state.count + 1
    end
    local zone = { owner = owner, scope = "player", area = bounds, name = name,
        row = row, pass = zonePass, handle = {} }
    zoneClock, zoneCount = clock, zoneCount + 1
    state.active[name], state.changed[name], state.removed[name] = zone, true, nil
    advanceZone(zone, zoneSample())
    enroll(zone)
    return true
end

function Places.zoneStatus(owner, name, read)
    local state = zonesFor(owner, read)
    if not state then return nil, "api_unavailable" end
    local zone = state.active[name]
    if not zone then return nil, "zone_not_found" end
    applyPending(zone)
    advanceZone(zone, zoneSample())
    local row = zone.row
    if row.inside == nil then return { known = false } end
    return { known = true, inside = row.inside,
        insideHours = row.inside and row.hours or 0,
        outsideHours = row.inside and 0 or row.hours,
        totalInsideHours = row.totalInsideHours, totalOutsideHours = row.totalOutsideHours,
        lastInsideHours = row.lastInsideHours, lastOutsideHours = row.lastOutsideHours }
end

function Places.stopZone(owner, name, read)
    local state = zonesFor(owner, read)
    if not state then return false, "api_unavailable" end
    if not state.rows[name] then return false, "zone_not_found" end
    local zone = state.active[name]
    if zone then
        for index, entry in ipairs(watches) do
            if entry == zone then drop(index, zone) break end
        end
    end
    state.count = state.count - 1
    state.active[name], state.rows[name], state.changed[name] = nil, nil, nil
    if state.prior[name] then state.removed[name] = true end
    return true
end

-- Do not retain live players, handles, timestamps or callbacks in the save.
function Places.captureZones(owner)
    local state = zoneOwners[owner]
    local result = {}
    if not state then return result, {} end
    local point
    for name in pairs(state.changed) do
        local zone = state.active[name]
        if zone then
            applyPending(zone)
            if point == nil then point = zoneSample() end
            advanceZone(zone, point)
        end
        local copy = {}
        for key, value in pairs(state.rows[name]) do copy[key] = value end
        result[name] = copy
    end
    local removed = {}
    for name in pairs(state.removed) do removed[name] = true end
    return result, removed
end

-- Only a successful save consumes removal markers. Keep at most the
-- previous sixteen names unacknowledged when a save fails.
function Places.zonesSaved(owner)
    local state = zoneOwners[owner]
    if state then
        state.prior, state.removed = {}, {}
        for name, row in pairs(state.rows) do
            state.prior[name] = true
            -- A save without tracking this name broke continuity on disk.
            if not state.active[name] then row.inside, row.hours = nil, nil end
        end
    end
end

function Places.resetZones()
    for index = #watches, 1, -1 do
        if watches[index].row then drop(index, watches[index]) end
    end
    zoneOwners = {}
end

local function beginPass()
    local groups = {}
    if scopes.player then
        groups.player = {}
        observe(groups.player, localPlayer(), "player")
    end
    local zonePoint
    if zoneCount > 0 then
        zonePass = zonePass + 1
        zonePoint = stamp(groups.player.player)
    end
    local roster
    if #watches > (scopes.player or 0) then roster = SC.Registry.snapshot() end
    return { watches = watches, last = #watches, groups = groups, roster = roster,
        zonePoint = zonePoint, record = 1, watch = 1, point = 1 }
end

local function sample(groups, record)
    if not record.actor or record.runtime and record.runtime.removalPending
        or not SC.Registry.isActive(record.actor, record.id) then return end
    local scope = scopeOf(record)
    if not scope or not scopes[scope] then return end
    local list = groups[scope] or {}
    groups[scope] = list
    observe(list, record.actor, scope == "companions" and "companion" or "person", record.id)
end

local function report(watch, point, entering)
    local x, y, z = math.floor(point.x), math.floor(point.y), math.floor(point.z)
    local callback = watch.onLeave
    if entering then
        if SC.Lifecycle then
            SC.Lifecycle.publishPlaceEntered(watch.owner, watch.handle, x, y, z, point.who, point.id)
        end
        callback = watch.onEnter
    elseif SC.Lifecycle then
        SC.Lifecycle.publishPlaceLeft(watch.owner, watch.handle, x, y, z, point.who, point.id)
    end
    if callback then
        pcall(callback, { handle = watch.handle, x = x, y = y, z = z, who = point.who, id = point.id })
    end
end

-- Sample each actor once before any callbacks. For a burst keep the cursor
-- and shared observations, never a second queue of every matching pair.
local empty = {}
function Places.pulse(_, budget)
    if #watches == 0 then return true end
    if budget and budget() <= 0 then return true, nil, true end
    pending = pending or beginPass()
    local pass, sent = pending, 0
    for step = 1, 128 do
        if pending ~= pass then return true end
        if sent == 16 or step > 1 and budget and budget() <= 0 then break end
        local record = pass.roster and pass.roster[pass.record]
        if record then
            sample(pass.groups, record)
            pass.record = pass.record + 1
        elseif pass.watch > pass.last then
            pending = nil
            return true
        else
            local watch = pass.watches[pass.watch]
            local points = pass.groups[watch.scope] or empty
            local point = points[pass.point]
            if watch.row then
                if byHandle[watch.handle] == watch then applyPending(watch) end
                pass.watch, pass.point = pass.watch + 1, 1
            elseif not point or byHandle[watch.handle] ~= watch then
                watch.previous = points
                pass.watch, pass.point = pass.watch + 1, 1
            else
                local prior = watch.previous[point.id or "player"]
                local entering = inside(watch.area, point.x, point.y, point.z)
                if prior and prior.actor == point.actor
                    and entering ~= inside(watch.area, prior.x, prior.y, prior.z) then
                    if watch.canQueue and not watch.canQueue(watch.owner, entering) then break end
                    sent = sent + 1
                    report(watch, point, entering)
                end
                pass.point = pass.point + 1
            end
        end
    end
    return true, nil, true
end

-- A disabled add-on's watches end at once.
function Places.dropOwner(owner)
    local index = 1
    while index <= #watches do
        local watch = watches[index]
        if watch.owner == owner then
            if watch.row then
                breakInterval(watch)
                zoneOwners[owner].active[watch.name] = nil
            end
            drop(index, watch)
        else index = index + 1 end
    end
end

local function buildingKind(x, y)
    local world = type(getWorld) == "function" and getWorld() or nil
    local grid = world and select(1, U().call(world, "getMetaGrid")) or nil
    local building = grid and select(1, U().call(grid, "getBuildingAt", x, y, 0)) or nil
    local places = SC.ExpeditionPlaces
    if not building or not places or type(places.describeBuilding) ~= "function" then return nil end
    local place = places.describeBuilding(building, true)
    if type(place) ~= "table" then return nil end
    return KINDS[place.kind] or "building", place.anchor
end

local function phrase(kind, street, meters, direction)
    local word = WORDS[kind]
    if street then
        if meters <= NEAR_STREET_M then
            return word and ("the " .. word .. " on " .. street) or ("on " .. street)
        end
        local where = tostring(meters) .. " meters " .. direction .. " of " .. street
        return word and ("the " .. word .. " " .. where) or where
    end
    return word and ("the " .. word) or nil
end

function Places.publicKind(kind) return KINDS[kind] or "building" end

function Places.isBuildingKind(kind) return WORDS[kind] ~= nil end

local function wordsAt(kind, anchor)
    local factions = SC.Factions
    local location = factions and type(factions.describeLocation) == "function"
        and factions.describeLocation(anchor) or nil
    local nearest = type(location) == "table" and location.nearestStreet or nil
    local street = type(nearest) == "table" and type(nearest.name) == "string" and nearest.name ~= ""
        and nearest.name or nil
    local meters = street and tonumber(location.distance) or nil
    local direction = street and DIRECTIONS[location.direction] or nil
    if not meters or not direction then street, meters, direction = nil, nil, nil end
    return { kind = kind, street = street, meters = meters, direction = direction,
        text = phrase(kind, street, meters, direction) }
end

function Places.warmStreets()
    if SC.Factions and SC.Factions.streetDataApi then SC.Factions.streetDataApi(true) end
end

function Places.describeBuildingText(place)
    return wordsAt(Places.publicKind(place.kind), place.anchor).text
end

local function build(x, y, z)
    local kind, anchor = buildingKind(x, y)
    return wordsAt(kind or "outdoors", anchor or { x = x, y = y, z = 0 })
end

local function copy(result)
    return { kind = result.kind, street = result.street, meters = result.meters,
        direction = result.direction, text = result.text }
end

-- Identify one physical object while this world is open. The game can reuse
-- both an object index and a sprite. A different or expired observation needs
-- a fresh check. Nothing is written to the object, container or save.
local observed = setmetatable({}, { __mode = "k" })
local nextInstance, observedCount = 0, 0
local function instance(object)
    local known = observed[object]
    if known then return known end
    if observedCount >= CACHE_LIMIT then
        observed = setmetatable({}, { __mode = "k" })
        observedCount = 0
    end
    nextInstance, observedCount = nextInstance + 1, observedCount + 1
    observed[object] = nextInstance
    return nextInstance
end

local function fact(object, method, ...)
    local answer, read = U().call(object, method, ...)
    if read and type(answer) == "boolean" then return answer end
end

local function measure(object, method)
    local value, read = U().call(object, method)
    if read and type(value) == "number" and value > -math.huge and value < math.huge then return value end
end

local function fireStatus(square, result)
    local fire = fact(square, "haveFire")
    local burning
    if IsoFlagType then
        if IsoFlagType.burning then burning = fact(square, "has", IsoFlagType.burning) end
        if IsoFlagType.burntOut then result.burntOut = fact(square, "has", IsoFlagType.burntOut) end
    end
    if fire or burning then result.onFire = true
    elseif fire == false and burning == false then result.onFire = false end
end

local function partOf(object, square)
    local call = U().call
    if not object or call(object, "getSquare") ~= square then return false end
    local index = call(object, "getObjectIndex")
    if not whole(index, 0, 2147483647) then return false end
    local objects = call(square, "getObjects")
    local count = SC.NativeList.checkedSize(objects)
    return count and index < count and SC.NativeList.get(objects, index) == object
end

-- In particular, a failed query is different from an empty edge. Never
-- request or create a square in order to complete an observation.
local function loadedSquare(cell, point, dx, dy)
    local square, read = U().call(cell, "getGridSquare", point.x + dx, point.y + dy, point.z)
    if not read then return nil, "api_unavailable" end
    if not square then return nil end
    local chunk, known = U().call(square, "getChunk")
    if not known then return nil, "api_unavailable" end
    if chunk then return square end
    return nil
end

local function plankCount(door, method, square)
    local board, read = U().call(door, method)
    if not read then return nil end
    if board == nil then return 0 end
    if not partOf(board, square) or fact(board, "isDestroyed") ~= false then return nil end
    local count = U().call(board, "getNumPlanks")
    if whole(count, 0, 4) then return count end
end

local edges = { north = {0, -1}, south = {0, 1}, west = {-1, 0}, east = {1, 0} }

-- A failed native classification cannot rule out a stove, food or door.
local function matches(object, className)
    if type(instanceof) ~= "function" then return nil end
    local ok, value = pcall(instanceof, object, className)
    if ok and type(value) == "boolean" then return value end
end

-- A nil getDoorTo in both directions still misses some garage doors
-- and player-built gates. Only report absence when the edge is clear of
-- door evidence. A different fixture may still block movement.
local function noDoor(owner, opposite, north)
    local utility, list = U(), SC.NativeList
    local garage, read = utility.call(owner, "getGarageDoor", north)
    if not read or garage then return false end
    local object, known = utility.call(owner, "getDoorOrWindow", north)
    if not known or object and not utility.instanceOf(object, "IsoWindow") then return false end
    if fact(owner, "isDoorTo", opposite) ~= false or fact(opposite, "isDoorTo", owner) ~= false then return false end
    local specials = utility.call(owner, "getSpecialObjects")
    local count = list.checkedSize(specials)
    if not count or count > 32 then return false end
    for i = 0, count - 1 do
        local candidate, ok = list.get(specials, i)
        if not ok or not candidate then return false end
        if matches(candidate, "IsoDoor") ~= false
            or matches(candidate, "IsoThumpable") ~= false and fact(candidate, "isDoor") ~= false then
            local facing = fact(candidate, "getNorth")
            if facing == nil or facing == north then return false end
        end
    end
    return true
end

function Places.door(point, side)
    local selected, key = SC.GroupDefinition.copyPoint(point)
    if not selected then
        local path = key and ("point." .. key) or "point"
        return nil, "place_invalid", path
    end
    local offset = type(side) == "string" and edges[side]
    if not offset then return nil, "place_invalid", "side" end
    local utility = U()
    local cell = utility and utility.cell()
    if not cell then return nil, "api_unavailable" end
    local here, reason = loadedSquare(cell, selected, 0, 0)
    if reason then return nil, reason end
    if not here then return { loaded = false } end
    local there, why = loadedSquare(cell, selected, offset[1], offset[2])
    if why then return nil, why end
    if not there then return { loaded = false } end

    local result = { loaded = true }
    local door, read = utility.call(here, "getDoorTo", there)
    local reverse, checked = utility.call(there, "getDoorTo", here)
    if not read or not checked or door ~= reverse then return result end
    local near = side == "north" or side == "west"
    local owner, opposite = near and here or there, near and there or here
    if door == nil then
        if noDoor(owner, opposite, offset[2] ~= 0) then result.present = false end
        return result
    end
    if not utility.instanceOf(door, "IsoDoor") or not partOf(door, owner)
        or utility.call(door, "getOppositeSquare") ~= opposite
        or fact(door, "getNorth") ~= (offset[2] ~= 0) then return result end
    local destroyed = fact(door, "isDestroyed")
    if destroyed == nil then return result end
    result.present = not destroyed
    if destroyed then return result end
    result.instance = instance(door)
    result.open = fact(door, "IsOpen")
    -- A wide open door can still report its old lock bits.
    if result.open == true then result.locked = false
    elseif result.open == false then
        local lock, keyLock = fact(door, "isLocked"), fact(door, "isLockedByKey")
        if lock or keyLock then result.locked = true
        elseif lock == false and keyLock == false then result.locked = false end
    end
    result.passageBlocked = fact(here, "isBlockedTo", there)
    result.barricaded = fact(door, "isBarricaded")
    local first = plankCount(door, "getBarricadeOnSameSquare", owner)
    local second = plankCount(door, "getBarricadeOnOppositeSquare", opposite)
    if first and second then result.planks = first + second end
    local vision = utility.call(door, "TestVision", here, there)
    if vision ~= nil then
        local effect = tostring(vision)
        if effect == "Blocked" then result.doorBlocksSight = true
        elseif effect == "Unblocked" or effect == "NoEffect" then result.doorBlocksSight = false end
    end
    return result
end

local function stoveFood(container)
    local utility, list = U(), SC.NativeList
    local items = utility.call(container, "getItems")
    local count = list.checkedSize(items)
    if not count or count > 16 then return nil end
    local food, seen = {}, {}
    for i = 0, count - 1 do
        local item, read = list.get(items, i)
        if not read or not item or utility.call(item, "getContainer") ~= container then return nil end
        local id = utility.call(item, "getID")
        if not whole(id, -2147483648, 2147483647) or seen[id] then return nil end
        seen[id] = true
        local edible = matches(item, "Food")
        if edible == nil then return nil end
        if edible then
            local name = utility.call(item, "getFullType")
            if type(name) ~= "string" or name == "" or #name > 128 then return nil end
            food[#food + 1] = { itemId = id, fullType = name, cookingTime = measure(item, "getCookingTime"),
                cooked = fact(item, "isCooked"), burnt = fact(item, "isBurnt"), rotten = fact(item, "isRotten") }
        end
    end
    return food
end

function Places.stove(point)
    local selected, key = SC.GroupDefinition.copyPoint(point)
    if not selected then
        local path = key and ("point." .. key) or "point"
        return nil, "place_invalid", path
    end
    local utility = U()
    local cell = utility and utility.cell()
    if not cell then return nil, "api_unavailable" end
    local square, reason = loadedSquare(cell, selected, 0, 0)
    if reason then return nil, reason end
    if not square then return { loaded = false } end
    local result = { loaded = true }
    local objects = utility.call(square, "getObjects")
    local count = SC.NativeList.checkedSize(objects)
    if not count or count > 32 then return result end
    local stove
    for i = 0, count - 1 do
        local object, read = SC.NativeList.get(objects, i)
        if not read or not object then return result end
        local appliance = matches(object, "IsoStove")
        if appliance == nil then return result end
        if appliance then
            if stove or not partOf(object, square) then return result end
            stove = object
        end
    end
    if not stove then result.present = false; return result end
    result.present, result.instance = true, instance(stove)
    result.microwave = fact(stove, "isMicrowave")
    result.active = fact(stove, "Activated")
    result.broken = fact(stove, "isBroken")
    result.temperature = measure(stove, "getCurrentTemperature")
    local container = utility.call(stove, "getContainer")
    if container and utility.call(container, "getParent") == stove then
        result.powered = fact(container, "isPowered")
        result.foods = stoveFood(container)
    end
    return result
end

-- One exact square. A missing square is inconclusive, unlike a missing world.
-- Walkability describes the tile itself. Room access is a separate site check.
function Places.inspect(point)
    local result, key = SC.GroupDefinition.copyPoint(point)
    if not result then
        local path = key and ("point." .. key) or "point"
        return nil, "place_invalid", path
    end
    local utility = U()
    local cell = utility and utility.cell()
    if not cell then return nil, "api_unavailable" end
    local square, found = utility.call(cell, "getGridSquare", result.x, result.y, result.z)
    if not found then return nil, "api_unavailable" end
    result.loaded = square ~= nil
    if not square then return result end

    fireStatus(square, result)
    local floor = utility.call(square, "TreatAsSolidFloor")
    if type(floor) == "boolean" then result.hasFloor = floor end
    local outside = utility.call(square, "isOutside")
    if type(outside) == "boolean" then result.outside = outside end
    local building, known = utility.call(square, "getBuilding")
    if known then result.hasBuilding = building ~= nil end
    result.room = utility.roomName(square)

    local free = utility.call(square, "isFree", false)
    if floor == false or free == false then result.walkable = false
    elseif floor == true and free == true then result.walkable = true end
    local moving = utility.call(square, "getMovingObjects")
    local count = SC.NativeList.checkedSize(moving)
    if count then result.occupied = count > 0 end
    return result
end

-- The street lookup reads the whole map's street data, so the last 128
-- described squares are kept for the session.
function Places.describe(point)
    if not plain(point) then return nil, "place_invalid", "point", rules.point end
    for key in pairs(point) do
        if key ~= "x" and key ~= "y" and key ~= "z" then return nil, "place_invalid", "point", rules.point end
    end
    if not whole(point.x, -1000000, 1000000) then return nil, "place_invalid", "point.x", rules.coordinate end
    if not whole(point.y, -1000000, 1000000) then return nil, "place_invalid", "point.y", rules.coordinate end
    if point.z ~= nil and not whole(point.z, -32, 31) then return nil, "place_invalid", "point.z", rules.level end
    local key = tostring(point.x) .. ":" .. tostring(point.y)
    local known = cache[key]
    if not known then
        known = build(point.x, point.y, point.z or 0)
        cache[key] = known
        cacheOrder[#cacheOrder + 1] = key
        while #cacheOrder > CACHE_LIMIT do cache[table.remove(cacheOrder, 1)] = nil end
    end
    return copy(known)
end

function Places.reset()
    zoneOwners, zoneCount, zoneClock, zonePass = {}, 0, nil, 0
    observed, observedCount = setmetatable({}, { __mode = "k" }), 0
    watches, byHandle, counts = {}, {}, {}
    scopes, pending, prefix = {}, nil, nil
    wake(false)
    cache, cacheOrder = {}, {}
end

function Places.watchCount()
    return #watches
end

return Places
