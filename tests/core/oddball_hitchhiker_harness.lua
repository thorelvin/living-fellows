-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local now = 5000000
local hours = 24 * 4 + 19
local player = { id = "player", x = 40, y = 0, z = 0 }
local ruth = { id = "ruth", x = 0, y = 0, z = 0, shelter = false }
local fellow = { id = "fellow", x = 41, y = 1, z = 0 }
local car = { id = "car", x = 6, y = 0, z = 0, stationary = false, driver = nil }
local doorSquare = { x = 5, y = 2, z = 0 }
local visibleRuth, floorSeen = true, false
local emotes, routes, boards, exits, marks, spawned = {}, {}, {}, {}, {}, {}
local hibernated, retiredReason = false, nil
local houseFound = true
local tiles = {}
local deadBody
local otherBodies = {}
local floorLoaded, spawnFails, spawnThrows = true, false, false
local spawnAttempts = 0
local corpsesVisited = 0
SandboxVars = { HoursForCorpseRemoval = 216 }

local function tile(x, y, z)
    local key = x .. ":" .. y .. ":" .. (z or 0)
    if not tiles[key] then
        tiles[key] = { x = x, y = y, z = z or 0, room = nil }
    end
    return tiles[key]
end
tile(101, 50, 0).room = { getName = function() return "LivingRoom" end }
tile(104, 52, 0).room = { getName = function() return "Bedroom" end }

local house = { anchor = { x = 100, y = 50, z = 0 }, primaryEntry = { x = 99, y = 50, z = 0 },
    interior = { { x = 101, y = 50, z = 0 }, { x = 104, y = 52, z = 0 } },
    openings = { { kind = "door", x = 99, y = 50, z = 0, objectIndex = 0 },
        { kind = "window", x = 99, y = 52, z = 0, objectIndex = 0 } },
    bounds = { x1 = 99, y1 = 48, x2 = 106, y2 = 54 } }
-- Her front door comes locked, as most doors in the county do.
local frontDoor = { door = true, locked = true, lockedByKey = true }
tile(99, 50, 0).objects = { frontDoor }
local secured = {}

addZombiesInOutfit = function(x, y, z, count, outfit, female)
    spawnAttempts = spawnAttempts + 1
    if spawnThrows then error("injected native spawn failure") end
    if spawnFails then return {} end
    local zombie = { x = x, y = y, z = z, outfit = outfit, female = female, data = {}, killed = false }
    spawned[#spawned + 1] = zombie
    return { zombie }
end
local function bodiesAt(square)
    local list = {}
    if square.x == 104 and square.y == 52 then
        for _, body in ipairs(otherBodies) do list[#list + 1] = body end
        if deadBody then list[#list + 1] = deadBody end
    end
    return list
end
getGameTime = function() return {} end
SC.NativeList = {
    size = function(list) return #list end,
    get = function(list, index) return list[index + 1] end,
}

SC.GameplayUtil = {
    nowMs = function() return now end,
    isValidActor = function(value) return value ~= nil end,
    isDead = function(value) return value == nil or value.dead == true end,
    idOf = function(value) return value and value.id end,
    position = function(value) return value.x, value.y, value.z end,
    distance = function(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end,
    sameFloor = function(a, b) return (a.z or 0) == (b.z or 0) end,
    canSee = function(observer, target)
        if target == ruth then return visibleRuth end
        return true
    end,
    gridSquare = function(x, y, z)
        if not floorLoaded and x == 104 and y == 52 then return nil end
        return tile(x, y, z)
    end,
    instanceOf = function(value, name) return value.__class == name end,
    each = function(list, limit, callback, offset)
        offset = offset or 0
        for index = offset + 1, math.min(#list, offset + limit) do
            corpsesVisited = corpsesVisited + 1
            if callback(list[index]) == false then break end
        end
    end,
    isSafeSpawnSquare = function(square) return square ~= nil end,
    modData = function(value) return value.data end,
    addItem = function(container, kind)
        local item = { kind = kind, pages = {} }
        container.items[#container.items + 1] = item
        return item
    end,
    say = function(actor, line) actor.lastLine = line return true end,
    stop = function(actor) actor.stopped = (actor.stopped or 0) + 1 return true end,
    call = function(value, method, a, b)
        if method == "getWorldAgeHours" then return hours, true end
        if type(value) == "table" and value.objects and method == "getObjects" then
            return value.objects, true
        end
        if type(value) == "table" and value.door == true then
            if method == "setLockedByKey" then value.lockedByKey = a return nil, true end
            if method == "setLocked" then value.locked = a return nil, true end
            if method == "isLocked" then return value.locked or value.lockedByKey, true end
        end
        if value == ruth then
            if method == "isZombiesDontAttack" then return ruth.shelter, true end
            if method == "getVehicle" then return ruth.vehicle, true end
        end
        if value == player then
            if method == "getVehicle" then return player.vehicle, true end
            if method == "getPlayerNum" then return 0, true end
        end
        if value == car and method == "getDriver" then return car.driver, true end
        if type(value) == "table" and value.room ~= nil and method == "getRoom" then
            return value.room, true
        end
        if type(value) == "table" and value.x and method == "isCanSee" then
            return floorSeen and value.x == 104, true
        end
        if type(value) == "table" and value.x and method == "getDeadBody" then
            return bodiesAt(value)[1], true
        end
        if type(value) == "table" and value.x and method == "getStaticMovingObjects" then
            return bodiesAt(value), true
        end
        if method == "hasModData" then return value.data ~= nil, true end
        if method == "getModData" then return value.data, true end
        if method == "getName" and type(value) == "table" and value.getName then
            return value.getName(), true
        end
        if method == "Kill" then value.killed = true return nil, true end
        if method == "setDeathTime" then value.deathTime = a return nil, true end
        if method == "getContainer" and value.container then return value.container, true end
        if method == "setName" then value.name = a return nil, true end
        if method == "addPage" then value.pages[a] = b return nil, true end
        return nil, false
    end,
}
SC.Registry = {
    byId = function(id)
        if id == "ruth" and not hibernated then return { actor = ruth } end
        if id == "fellow" then return { actor = fellow, recruited = true } end
        return nil
    end,
    living = function() return { ruth, fellow } end,
}
SC.Oddballs = {
    say = SC.Oddballs and SC.Oddballs.say,
    setZombieShelter = function(actor, wanted) actor.shelter = wanted return true end,
    retire = function(group, reason) retiredReason = reason return true end,
    secureScene = function(group, player, options)
        secured[#secured + 1] = options
        return 0, 1
    end,
}
SC.Relationship = { playEmote = function(actor, emote)
    emotes[#emotes + 1] = emote
    return true
end }
SC.Navigation = { request = function(actor, square, gait, options)
    routes[#routes + 1] = { square = square, gait = gait, action = options.action,
        engine = options.engineRoute }
    return true, "moving"
end, requestAny = function(actor, squares, gait, options)
    routes[#routes + 1] = { square = squares[1], gait = gait, action = options.action,
        token = options.supervisorToken, arrival = options.arrivalDistance }
    return true, "moving"
end }
-- Like SCVehicle: a transaction per boarding, and the door preflight passes
-- within 1.6 m of the door itself.
local transaction
SC.Vehicle = {
    isStationary = function(vehicle) return vehicle.stationary == true end,
    boardingSquare = function(actor, vehicle) return doorSquare, 2 end,
    boardingSquares = function(actor, vehicle, seat) return { doorSquare }, seat end,
    beginBoarding = function(actor, vehicle, seat)
        transaction = transaction or { supervisorToken = "board-token", seat = seat }
        return transaction, "already_active"
    end,
    failTransaction = function() transaction = nil return true end,
    preflightBoard = function(actor, vehicle, seat)
        local reach = math.sqrt((actor.x - doorSquare.x) ^ 2 + (actor.y - doorSquare.y) ^ 2)
        if reach > 1.6 then return nil, "companion is not at the passenger door" end
        return { seat = seat, token = transaction and transaction.supervisorToken }
    end,
    board = function(actor, vehicle, seat, intent)
        assert(intent.allowVirtualSeat == false, "never a virtual seat")
        assert(intent.preflight and intent.supervisorToken == "board-token",
            "boards through its own preflight and transaction")
        boards[#boards + 1] = { seat = seat }
        actor.vehicle = vehicle
        transaction = nil
        return true
    end,
    exit = function(actor, vehicle, seat)
        exits[#exits + 1] = { seat = seat }
        actor.vehicle = nil
        return true
    end,
}
SC.Factions = {
    findHouse = function(_, options)
        assert(options.purpose == "oddball" and options.minimumDistance == 60)
        return houseFound and house or nil
    end,
    -- The real describer's shape: every point is a "House ... of Street".
    describeLocation = function(position)
        assert(position == house.anchor)
        return { address = "House 40 meters N of Locust Street", distance = 40,
            direction = "N", nearestStreet = { name = "Locust Street" } }
    end,
    hibernateOddballRoamer = function()
        if visibleRuth then return false end
        hibernated = true
        return true
    end,
}
SC.FactionLife = { addMapAnnotation = function(text, x, y)
    marks[#marks + 1] = { text = text, x = x, y = y }
    return true
end }

local H = SC.OddballHitchhiker
local LINES = H.LINES

local function newGroup()
    return { id = "ruth-group", standing = "Neutral", lifecycle = "active",
        members = { { actorId = "ruth" } },
        oddball = { id = "hitchhiker_ruth_ann", stage = "unmet",
            site = { kind = "roamer", spawn = { x = 0, y = 0, z = 0 } } } }
end
local group = newGroup()
assert(H.onSpawn(group) == true and #spawned == 0, "Ruth's optional setup is immediately ready")
local function contains(pool, line)
    for _, entry in ipairs(LINES[pool]) do if entry == line then return true end end
    return false
end
local function said()
    local line = ruth.lastLine
    ruth.lastLine = nil
    return line
end
local function tick()
    local intent = H.intentFor(ruth, player, {}, group)
    return H.update(ruth, player, {}, intent, group)
end

-- Lines and the letter: ASCII, short, no game words.
do
    local banned = { "tile", "player", "save", "mod", "moodle", "reload", "game" }
    local function lint(line, label)
        assert(not string.find(line, "[^\032-\126]"), label .. " is printable ASCII: " .. line)
        local words = 0
        for _ in string.gmatch(line, "%S+") do words = words + 1 end
        assert(words <= 18, label .. " stays at eighteen words or fewer: " .. line)
        for _, word in ipairs(banned) do
            assert(not string.find(string.lower(line), "%f[%a]" .. word .. "s?%f[%A]"),
                label .. " avoids the game word '" .. word .. "': " .. line)
        end
    end
    for pool, list in pairs(LINES) do
        for index, line in ipairs(list) do lint(line, pool .. "[" .. index .. "]") end
    end
    lint(H.LETTER, "letter")
end

-- The dead never notice her, from the first moment.
H.pulse(group, player, now)
assert(ruth.shelter == true, "zombies ignore her")
assert(#emotes == 0 and group.discovered ~= true, "forty meters out, nothing yet")

-- Thumbing: an emote at thirty meters, words at ten, not every pulse.
player.x = 25
H.pulse(group, player, now)
assert(emotes[1] == "thumbsup" and group.discovered == true and said() == nil)
player.x = 8
H.pulse(group, player, now + 1000)
assert(#emotes == 1, "the thumb waits its turn")
now = now + 16000
H.pulse(group, player, now)
assert(#emotes == 2 and contains("thumb", said()), "close by on foot, she asks")

-- A moving car is not a ride; a stopped one is.
player.vehicle, car.driver = car, player
player.x = 6
now = now + 1000
H.pulse(group, player, now)
assert(group.oddball.stage == "thumbing", "she waits for the car to stop")
car.stationary = true
H.pulse(group, player, now)
assert(group.oddball.stage == "boarding" and said() == LINES.board[1])

-- She walks to the passenger door, then really boards.
assert(tick())
assert(routes[#routes].square.x == doorSquare.x and routes[#routes].square.y == doorSquare.y
        and routes[#routes].action == "approach_vehicle" and routes[#routes].token == "board-token"
        and #boards == 0, "first the walk to the door, inside the boarding transaction")
-- Live she stopped 1.4 m short of the door square; the door's own reach decides.
ruth.x, ruth.y = 5, 3.4
assert(tick())
assert(#boards == 1 and boards[1].seat == 2 and group.oddball.stage == "riding"
        and ruth.vehicle == car, "a real passenger seat")
assert(said() == "It's the house 40 meters N of Locust Street. I'll show you.", "a real address")
assert(marks[1].text == "[LF] Ruth Ann's house" and marks[1].x == 100)
assert(group.oddball.home.floor.x == 104 and group.oddball.home.floor.y == 52,
    "what waits inside waits in the bedroom")

-- The ride: one unsettling line every thirty seconds; a companion notices once.
car.stationary = false
fellow.x, fellow.y = 6, 1
now = now + 31000
H.pulse(group, player, now)
assert(contains("ride", said()) and fellow.lastLine == LINES.fellowRide[1])
fellow.lastLine = nil
now = now + 5000
H.pulse(group, player, now)
assert(said() == nil)
now = now + 26000
H.pulse(group, player, now)
assert(contains("ride", said()) and fellow.lastLine == nil)

-- Stopping short of the house is not arriving.
car.x, car.stationary = 50, true
now = now + 1000
H.pulse(group, player, now)
assert(group.oddball.stage == "riding" and #exits == 0)
car.x, car.y = 95, 52
H.pulse(group, player, now)
assert(group.oddball.stage == "walking_home" and #exits == 1 and exits[1].seat == 2
        and said() == LINES.arrive[1], "at the house she gets out")
assert(frontDoor.locked == false and frontDoor.lockedByKey == false
        and group.oddball.doorsUnlocked == 1,
    "her own front door: she has the key, so a locked door never strands her outside")

-- She walks in to the bedroom, and goes when nobody is looking.
assert(tick())
assert(routes[#routes].square.x == 104 and routes[#routes].square.y == 52
        and routes[#routes].engine == true,
    "the engine routes her round the car, not a planner that keeps her standing by it")
ruth.x, ruth.y = 104, 52
H.pulse(group, player, now)
assert(not hibernated, "in plain sight she is still there")
visibleRuth = false
H.pulse(group, player, now)
assert(not hibernated, "a blink out of view is not enough")
now = now + 2100
H.pulse(group, player, now)
assert(hibernated and group.oddball.stage == "gone_inside" and group.oddball.departed == true,
    "unseen, she is gone permanently while the body story remains active")

-- The body is placed only where the player cannot see.
floorSeen = true
now = now + 1000
H.pulse(group, player, now)
assert(#spawned == 0, "no body appears in view")
assert(#secured == 1 and secured[1].closeDoors == true
        and secured[1].center.x == 104 and secured[1].center.y == 52
        and secured[1].house.openings[1].x == 99 and secured[1].house.bounds.x2 == 106,
    "behind her the house is cleared of the dead and its doors pulled shut")
H.pulse(group, player, now)
assert(#secured == 1, "once")
floorSeen = false
H.pulse(group, player, now)
assert(#spawned == 1 and spawned[1].outfit == "Backpacker" and spawned[1].female == 100
        and spawned[1].killed == true and spawned[1].data.lfHitchhikerGroupId == group.id,
    "a walker in her clothes, put down out of sight")
now = now + 1000
otherBodies = {
    { __class = "IsoDeadBody", container = { items = {} } },
    { __class = "IsoDeadBody", data = { lfHitchhikerGroupId = "another-group" }, container = { items = {} } },
    { __class = "IsoObject", data = { lfHitchhikerGroupId = group.id }, container = { items = {} } },
}
H.pulse(group, player, now)
assert(group.oddball.stage == "gone_inside", "the body takes a moment")
deadBody = { __class = "IsoDeadBody", data = { lfHitchhikerGroupId = group.id }, container = { items = {} } }
H.pulse(group, player, now)
assert(group.oddball.stage == "waiting_to_be_found")
assert(math.abs(deadBody.deathTime - (hours - 216 * 0.66)) < 0.001,
    "aged by the sandbox's own rot clock, short of removal")
local letter = deadBody.container.items[1]
assert(letter and letter.kind == "Base.LetterHandwritten" and letter.name == "Ruth Ann's letter home"
        and letter.pages[1] == H.LETTER, "her letter home is on her")
for _, body in ipairs(otherBodies) do
    assert(body.deathTime == nil and #body.container.items == 0,
        "untagged, foreign and non-corpse objects sharing her tile stay untouched")
end
otherBodies = {}

-- Found: a companion says what everyone is thinking, and it ends.
player.x, player.y = 110, 52
fellow.x, fellow.y = 111, 52
H.pulse(group, player, now)
assert(group.oddball.stage == "waiting_to_be_found")
player.x = 106
fellow.x = 107
H.pulse(group, player, now)
assert(group.oddball.stage == "found" and contains("fellowFound", fellow.lastLine)
        and retiredReason == "found_home" and group.lifecycle == "destroyed")

-- Corpse removal off: no rot to borrow, so the body stays as it fell.
SandboxVars.HoursForCorpseRemoval = 0
local quiet = newGroup()
quiet.oddball.stage = "gone_inside"
quiet.oddball.bodyPlaced = true
quiet.oddball.home = { anchor = house.anchor, floor = { x = 104, y = 52, z = 0 } }
deadBody = { __class = "IsoDeadBody", data = { lfHitchhikerGroupId = quiet.id }, container = { items = {} } }
H.pulse(quiet, player, now)
assert(deadBody.deathTime == nil and quiet.oddball.stage == "waiting_to_be_found")
SandboxVars.HoursForCorpseRemoval = 216

-- The driver pulls away while she walks over: she gives up and walks off.
H._resetForTests()
hibernated, retiredReason = false, nil
visibleRuth = true
ruth.x, ruth.y, ruth.vehicle = 0, 0, nil
group = newGroup()
player.x, player.y = 6, 0
player.vehicle, car.driver, car.stationary, car.x, car.y = car, player, true, 6, 0
H.pulse(group, player, now)
assert(group.oddball.stage == "boarding")
player.vehicle = nil
tick()
assert(group.oddball.stage == "walking_off" and said() == LINES.walkOff[1])
assert(tick() and routes[#routes].action == "faction_retreat" and routes[#routes].engine == nil)
visibleRuth = false
H.pulse(group, player, now)
now = now + 2100
H.pulse(group, player, now)
assert(hibernated and retiredReason == "walked_off" and group.lifecycle == "destroyed")

-- No house in reach at pickup: she rides on and names it when one loads.
H._resetForTests()
hibernated, retiredReason = false, nil
visibleRuth = true
ruth.x, ruth.y, ruth.vehicle = 5, 2, nil
houseFound = false
group = newGroup()
player.vehicle, car.driver, car.stationary, car.x, car.y = car, player, true, 6, 0
H.pulse(group, player, now)
tick()
assert(group.oddball.stage == "riding" and group.oddball.home == nil, "she gets in anyway")
houseFound = true
now = now + 31000
H.pulse(group, player, now)
assert(group.oddball.home and said() == "It's the house 40 meters N of Locust Street. I'll show you.")

-- Taking too long to stop for her ends it.
H._resetForTests()
group = newGroup()
ruth.x, ruth.y, ruth.vehicle = 0, 0, nil
car.x, car.stationary = 6, true
H.pulse(group, player, now)
now = now + 61000
car.stationary = false
tick()
assert(group.oddball.stage == "walking_off", "a minute is long enough to wait")
assert(select(1, H.canRecruit()) == false and H.avoidsZombieCombat() == true)

-- Crowded corpse piles are searched in bounded slices, including an old tagged
-- second body that getDeadBody() and a latest-only scan would both miss.
do
    H._resetForTests()
    local crowded = newGroup()
    crowded.oddball.stage, crowded.oddball.bodyPlaced = "gone_inside", true
    crowded.oddball.home = { anchor = house.anchor, floor = { x = 104, y = 52, z = 0 } }
    hibernated, deadBody, otherBodies = true, nil, {}
    for index = 1, 160 do
        otherBodies[index] = { __class = "IsoDeadBody", container = { items = {} } }
    end
    otherBodies[2].data = { lfHitchhikerGroupId = crowded.id }
    local before = corpsesVisited
    H.pulse(crowded, player, now)
    assert(crowded.oddball.stage == "gone_inside" and corpsesVisited - before == 128,
        "one pulse examines at most the newest 128 corpses per square")
    H.pulse(crowded, player, now)
    assert(crowded.oddball.stage == "waiting_to_be_found"
        and #otherBodies[2].container.items == 1 and otherBodies[1].deathTime == nil,
        "the retained cursor finds the tagged second corpse on a later pulse")
    otherBodies = {}
end

-- Losing a seat is bounded, including after an unloaded rider wakes on foot.
H._resetForTests()
hibernated, visibleRuth, houseFound = false, true, true
group = newGroup()
group.oddball.stage = "riding"
group.oddball.home = { anchor = house.anchor, floor = { x = 104, y = 52, z = 0 }, doors = house.openings }
ruth.x, ruth.y, ruth.vehicle = 95, 52, nil
H.pulse(group, player, now)
now = now + 4999
H.pulse(group, player, now)
assert(group.oddball.stage == "riding", "a brief missing seat does not abandon the ride")
ruth.vehicle = car
H.pulse(group, player, now)
now = now + 6000
ruth.vehicle = nil
H.pulse(group, player, now)
assert(group.oddball.stage == "riding", "getting back into the car reset the grace")
now = now + 5001
H.pulse(group, player, now)
assert(group.oddball.stage == "walking_home", "on foot near her known home, she walks inside")

H._resetForTests()
group = newGroup()
group.oddball.stage = "riding"
houseFound, hibernated = false, true
H.pulse(group, player, now)
now = now + 6000
H.pulse(group, player, now)
assert(group.oddball.stage == "riding", "an unloaded rider is not proof of vehicle loss")
hibernated = false
ruth.x, ruth.y, ruth.vehicle = 0, 0, nil
H.pulse(group, player, now)
assert(group.oddball.stage == "riding", "a waking rider gets her own grace")
now = now + 5001
H.pulse(group, player, now)
assert(group.oddball.stage == "walking_off", "on foot without a nearby home, she leaves")

-- Only failed physical spawn attempts consume the persisted body-placement bound.
H._resetForTests()
group = newGroup()
group.oddball.stage = "gone_inside"
group.oddball.home = { anchor = house.anchor, floor = { x = 104, y = 52, z = 0 } }
hibernated, floorSeen, spawnFails, deadBody = true, true, true, nil
local attemptsBefore = spawnAttempts
for _ = 1, 4 do now = now + 30000; H.pulse(group, player, now) end
assert(spawnAttempts == attemptsBefore and group.oddball.bodySpawnFailures == nil,
    "a visible floor can wait indefinitely without spending spawn attempts")
floorSeen, floorLoaded = false, false
for _ = 1, 4 do now = now + 30000; H.pulse(group, player, now) end
assert(spawnAttempts == attemptsBefore and group.oddball.bodySpawnFailures == nil,
    "an unloaded floor does not spend spawn attempts either")
floorLoaded = true
spawnFails = false
H.pulse(group, player, now)
now = now + 1000
H.pulse(group, player, now)
assert(group.oddball.bodyPlaced and group.oddball.stage == "gone_inside",
    "a long visible/unloaded wait does not consume the later corpse-search window")
H._resetForTests()
group = newGroup()
group.oddball.stage = "gone_inside"
group.oddball.home = { anchor = house.anchor, floor = { x = 104, y = 52, z = 0 } }
spawnFails = true
attemptsBefore = spawnAttempts
for index = 1, 2 do
    spawnThrows = index == 2
    H.pulse(group, player, now)
    assert(group.oddball.bodySpawnFailures == index and group.oddball.stage == "gone_inside")
end
-- Runtime reset models a reload; the story's failure count remains authoritative.
H._resetForTests()
spawnThrows = false
H.pulse(group, player, now)
assert(spawnAttempts == attemptsBefore + 3 and group.oddball.bodySpawnFailures == 3
    and group.oddball.bodyUnavailable and group.oddball.stage == "waiting_to_be_found"
    and group.oddball.departed == true and group.lifecycle ~= "destroyed",
    "three actual failed attempts end placement, preserve departure and keep discovery pulsing")
H.pulse(group, player, now)
assert(spawnAttempts == attemptsBefore + 3, "an abandoned body placement never retries")
spawnFails = false

print("Hitchhiker PASS: ghost shelter, ready setup, real boarding, vehicle-loss recovery, unseen departure, exact corpse, bounded placement, rot, letter, found")
