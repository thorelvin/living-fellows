-- SPDX-License-Identifier: MIT

-- Companions name the car a ground key fits: bounded slices, one line per key,
-- and silence for camp, held copies, walls, danger, house keys and strangers.
local spotter = LivingFellows.KeySpotter
local clock = 100000
local squares, gridReads = {}, 0
local roomA, roomB = { name = "kitchen" }, { name = "garage" }

local function square(x, y, z, room)
    local value = { x = x, y = y, z = z or 0, room = room, objects = {} }
    function value:getWorldObjects() return self.objects end
    function value:getRoom() return self.room end
    squares[x .. ":" .. y .. ":" .. (z or 0)] = value
    return value
end

local function item(fullType, keyId, inner)
    local value = { fullType = fullType, keyId = keyId, inner = inner }
    function value:getFullType() return self.fullType end
    function value:getKeyId() return self.keyId end
    function value:getInventory()
        local items = self.inner
        return { getItems = function() return items end }
    end
    return value
end

local function drop(at, value)
    local holder = { value = value }
    function holder:getItem() return self.value end
    at.objects[#at.objects + 1] = holder
    return holder
end

local function clear()
    for _, value in pairs(squares) do value.objects = {} end
end

local function actorAt(id, x, y)
    local value = { id = id, x = x, y = y, z = 0 }
    function value:getVehicle() return nil end
    function value:isAsleep() return false end
    function value:isDead() return false end
    function value:getCurrentSquare() return squares[math.floor(self.x) .. ":" .. math.floor(self.y) .. ":0"] end
    return value
end

for x = 80, 120 do
    for y = 80, 120 do square(x, y, 0, nil) end
end

local companion = actorAt("companion", 100.5, 100.5)
local stranger = actorAt("stranger", 101.5, 100.5)
local player = actorAt("player", 104.5, 100.5)
player.data, player.held = {}, {}
function player:getModData() return self.data end
function player:getInventory()
    local held = self.held
    return { haveThisKeyId = function(_, id) return held[id] end }
end

local vehicles = {}
local function car(keyId, x, y, name)
    local value = { keyId = keyId, x = x, y = y, z = 0, name = name }
    function value:getKeyId() return self.keyId end
    vehicles[#vehicles + 1] = value
    return value
end

local danger, campSquares, spoken, lastSpoke = 0, {}, {}, {}
LivingFellows.GameplayUtil = {
    call = function(value, name, ...)
        local method = value and value[name]
        if type(method) ~= "function" then return nil, false end
        local ok, result = pcall(method, value, ...)
        return result, ok
    end,
    isValidActor = function(value) return value == companion or value == stranger or value == player end,
    sameFloor = function() return true end,
    distance = function(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end,
    position = function(value) return value.x, value.y, value.z end,
    gridSquare = function(x, y, z)
        gridReads = gridReads + 1
        return squares[x .. ":" .. y .. ":" .. z]
    end,
    nowMs = function() return clock end,
    inventoryItemsDeep = function() return {} end,
}
-- Senses live on the roster record's runtime, as Decision.update stores them;
-- a lookup by actor alone finds nothing in the real game.
local runtimes = {}
LivingFellows.Senses = { cached = function(actor, runtime)
    if runtime == nil or runtime ~= runtimes[actor] or runtime.unsensed then return nil end
    return { threatCount = danger, immediateCount = 0, pressure = 0, player = { danger = 0 } }
end }
local function record(actor, recruited)
    runtimes[actor] = runtimes[actor] or {}
    return { actor = actor, recruited = recruited, runtime = runtimes[actor] }
end
LivingFellows.BaseLife = { isInside = function(at) return campSquares[at.x .. ":" .. at.y] == true end }
LivingFellows.Vehicle = { loadedVehicles = function() return vehicles end }
LivingFellows.ExpeditionCar = { displayName = function(vehicle) return vehicle.name end }
LivingFellows.Dialogue = {
    say = function(actor, topic, _, arguments)
        spoken[#spoken + 1] = { actor = actor, topic = topic, arguments = arguments }
        lastSpoke[actor] = clock
        return true
    end,
    lastSpokenAt = function(actor) return lastSpoke[actor] or -math.huge end,
}

local roster = { record(companion, true) }

-- Run pulses until a line or the limit; each pulse advances past every gap.
local function run(limit)
    local before = #spoken
    for _ = 1, limit or 4 do
        clock = clock + 21000
        spotter.pulse(player, roster, clock)
        if #spoken > before then return spoken[#spoken] end
    end
    return nil
end

-- Directions follow the map: north is -Y, east is +X.
assert(spotter.direction(0, -10) == "north" and spotter.direction(10, 0) == "east"
    and spotter.direction(-7, 7) == "southwest" and spotter.direction(3, -10) == "north",
    "compass directions follow map north")

-- A ground key names its car and where it stands.
car(5501, 100, 80, "Chevalier Nyala")
local key = drop(squares["103:102:0"], item("Base.CarKey", 5501))
local line = run()
assert(line and line.topic == "spot.carkey" and line.arguments[1] == "Chevalier Nyala"
    and line.arguments[2] == "north", "a ground key names its car and direction")
assert(player.data.SC_SpottedCarKeys[1] == 5501, "the spotted key number is remembered in the save")
assert(run() == nil, "the same key is never named twice")

-- Bounded cost: a pulse reads at most one slice of squares.
spotter.reset()
clear()
gridReads = 0
clock = clock + 21000
spotter.pulse(player, roster, clock)
assert(gridReads > 0 and gridReads <= 60, "one pulse reads at most sixty squares: " .. gridReads)
local firstPulse = gridReads
clock = clock + 21000
spotter.pulse(player, roster, clock)
assert(gridReads - firstPulse <= 60 and gridReads <= 113, "a sweep covers the circle in slices: " .. gridReads)

-- A car right beside the key is "this car".
car(5502, 102, 101, "Franklin Valuline")
drop(squares["99:99:0"], item("Base.CarKey", 5502))
line = run()
assert(line and line.topic == "spot.carkey.near" and line.arguments[1] == "Franklin Valuline",
    "a car beside the speaker is named as this car")

-- A key ring on the ground holding a car key counts.
clear()
car(5503, 110, 100, "Dash Rancher")
drop(squares["101:104:0"], item("Base.KeyRing", -1, { item("Base.Key1", 77), item("Base.CarKey", 5503) }))
line = run()
assert(line and line.topic == "spot.carkey" and line.arguments[2] == "east",
    "a car key on a ground key ring is named")

-- A key with no loaded car still gets a plain line.
clear()
drop(squares["98:101:0"], item("Base.CarKey", 5504))
line = run()
assert(line and line.topic == "spot.carkey.unknown" and line.arguments == nil,
    "a key without a loaded car gets the unmatched line")

-- Silence cases. Each one leaves a fresh key that would otherwise be named.
local function silent(label, setup, undo)
    clear()
    spotter.reset()
    setup()
    assert(run(6) == nil, label)
    undo()
end
silent("house keys are not car keys", function()
    drop(squares["101:101:0"], item("Base.Key1", 6001))
end, function() end)
silent("a key the player already carries is not news", function()
    player.held[6002] = {}
    drop(squares["101:101:0"], item("Base.CarKey", 6002))
end, function() player.held[6002] = nil end)
silent("keys at camp are not news", function()
    campSquares["101:101"] = true
    drop(squares["101:101:0"], item("Base.CarKey", 6003))
end, function() campSquares["101:101"] = nil end)
silent("a key behind a wall is not seen", function()
    squares["101:101:0"].room = roomB
    squares["100:100:0"].room = roomA
    drop(squares["101:101:0"], item("Base.CarKey", 6004))
end, function() squares["101:101:0"].room = nil; squares["100:100:0"].room = nil end)
silent("nobody points out keys while threatened", function()
    danger = 1
    drop(squares["101:101:0"], item("Base.CarKey", 6005))
end, function() danger = 0 end)
silent("a companion whose senses have not run yet stays quiet", function()
    runtimes[companion].unsensed = true
    drop(squares["101:101:0"], item("Base.CarKey", 6009))
end, function() runtimes[companion].unsensed = nil end)
silent("strangers do not point out keys", function()
    roster = { record(stranger, false) }
    drop(squares["101:101:0"], item("Base.CarKey", 6006))
end, function() roster = { record(companion, true) } end)
silent("a companion out of earshot stays quiet", function()
    player.x = 140.5
    drop(squares["101:101:0"], item("Base.CarKey", 6007))
end, function() player.x = 104.5 end)
silent("a key beyond six meters is outside the look", function()
    drop(squares["108:100:0"], item("Base.CarKey", 6008))
end, function() end)

-- The party speaks at most once per gap, even with two fresh keys and two
-- companions who could each name one.
clear()
spotter.reset()
roster = { record(companion, true), record(stranger, true) }
drop(squares["101:101:0"], item("Base.CarKey", 7001))
drop(squares["99:101:0"], item("Base.CarKey", 7002))
local before = #spoken
for step = 1, 8 do
    clock = clock + 1000
    spotter.pulse(player, roster, clock)
end
assert(#spoken == before + 1, "one key line per party gap: " .. (#spoken - before))
clock = clock + 21000
local after = run(4)
assert(after and after.actor == stranger, "the second companion names the other key after the gap")
roster = { record(companion, true) }

-- A line that cannot be spoken is retried later and not remembered.
clear()
spotter.reset()
local say = LivingFellows.Dialogue.say
LivingFellows.Dialogue.say = function() return false end
drop(squares["101:101:0"], item("Base.CarKey", 7003))
run(2)
local saved = player.data.SC_SpottedCarKeys
for _, value in ipairs(saved) do assert(value ~= 7003, "an unspoken key is not remembered") end
LivingFellows.Dialogue.say = say
line = run()
assert(line and line.topic == "spot.carkey.unknown", "an unspoken key is named on a later pulse")

-- The remembered list stays bounded.
for id = 1, 80 do
    clear()
    spotter.reset()
    drop(squares["101:101:0"], item("Base.CarKey", 9000 + id))
    run(2)
end
assert(#player.data.SC_SpottedCarKeys == 64, "remembered key numbers are capped at 64")

spotter.reset()
SC_TEST_REPORT = "Key spotting: car name and direction, key rings, bounded slices, silence cases, party gap"
