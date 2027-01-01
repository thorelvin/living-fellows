-- SPDX-License-Identifier: MIT
-- Stock engine seams for the ten recipe chunks in docs/modding-guide.
local onMerge
local dead = {}
Events = { OnPreDistributionMerge = { Add = function(callback) onMerge = callback end },
    OnZombieDead = {
        Add = function(callback) dead[#dead + 1] = callback end,
        Remove = function(callback)
            for index = #dead, 1, -1 do if dead[index] == callback then table.remove(dead, index) end end
        end,
    } }

local function tunedRadio(radio, frequency)
    local data = radio and radio:getDeviceData()
    return data ~= nil and not data:getIsTelevision()
        and data:getIsTurnedOn() and data:getChannel() == frequency
end

local function playingTape(television)
    local data = television and television:getDeviceData()
    return data ~= nil and data:getIsTelevision()
        and data:getIsTurnedOn() and data:isPlayingMedia()
end

local function playRummage(player)
    if not player then return end
    return player:getEmitter():playSound("RummageInInventory")
end

local function spawnTestHorde(x, y)
    local cell = getCell()
    local square = cell and cell:getGridSquare(x, y, 0)
    if not square or not square:isOutside() or not square:isFree(false) then return end
    return addZombiesInOutfit(x, y, 0, 3, nil, 50)
end

local function makeNoise(player, x, y)
    if not player then return end
    addSound(player, x, y, 0, 40, 40)
end

-- Goes through every loaded zombie. Call it now and then, not every tick.
local function zombiesNear(x, y, radius)
    local found = {}
    local cell = getCell()
    local zombies = cell and cell:getZombieList()
    if not zombies then return found end
    for index = 0, zombies:size() - 1 do
        local zombie = zombies:get(index)
        local dx, dy = zombie:getX() - x, zombie:getY() - y
        if not zombie:isDead() and dx * dx + dy * dy <= radius * radius then
            found[#found + 1] = zombie
        end
    end
    return found
end

local function watchForDeath(zombie, onDeath)
    local function died(body)
        if body ~= zombie then return end
        Events.OnZombieDead.Remove(died)
        onDeath(body)
    end
    Events.OnZombieDead.Add(died)
    return function() Events.OnZombieDead.Remove(died) end
end

local function spawnTestCar(x, y)
    local cell = getCell()
    local square = cell and cell:getGridSquare(x, y, 0)
    if not square or not square:isOutside() or not square:isFree(false) then return end
    return addVehicleDebug("Base.SUV", IsoDirections.N, nil, square)
end

Events.OnPreDistributionMerge.Add(function()
    local lists = ProceduralDistributions and ProceduralDistributions.list
    local clinic = lists and lists.MedicalClinicDrugs
    local items = clinic and clinic.items
    if not items then return end

    local item = "YourName.FieldDressing"
    -- The list goes item, chance, item, chance. Stop if it is there already.
    for index = 1, #items, 2 do
        if items[index] == item then return end
    end
    items[#items + 1] = item
    items[#items + 1] = 2
end)

local function addMeetingMark(mapAPI, x, y)
    if not mapAPI then return end
    local symbols = mapAPI:getSymbolsAPIv2()
    return symbols:addUntranslatedText("Meet here.", symbols:getDefaultTextLayerID(), x, y)
end

local powered, tv, tape = false, false, false
local device = {
    getIsTurnedOn = function() return powered end,
    getIsTelevision = function() return tv end,
    getChannel = function() return 88000 end,
    isPlayingMedia = function() return tape end,
}
local radio = { getDeviceData = function() return device end }
assert(not tunedRadio(nil, 88000) and not tunedRadio(radio, 88000), "no tuned radio when off")
powered = true
assert(tunedRadio(radio, 88000) and not tunedRadio(radio, 89000), "radio needs the right frequency")
tv = true
assert(not tunedRadio(radio, 88000) and not playingTape(radio), "TV must be playing a tape")
tape = true
assert(playingTape(radio), "TV recognizes active playback")
powered = false
assert(not playingTape(radio), "TV must be on")
tv, powered = false, true
assert(not playingTape(radio), "radio playback is not a television")

local player = { getEmitter = function()
    return { playSound = function(_, name)
        assert(name == "RummageInInventory", "stock sound identifier")
        return 17
    end }
end }
assert(playRummage(nil) == nil and playRummage(player) == 17, "sound uses the player emitter")

local noise
function addSound(...) noise = { ... } end
makeNoise(nil, 5, 6)
assert(noise == nil, "no noise without a player")
makeNoise(player, 5, 6)
assert(#noise == 6 and noise[1] == player and noise[2] == 5 and noise[3] == 6 and noise[4] == 0
    and noise[5] == 40 and noise[6] == 40, "stock world sound arguments")

local function body(x, y, isDead)
    return { getX = function() return x end, getY = function() return y end, isDead = function() return isDead end }
end
local crowd = { body(10, 10), body(13, 14), body(13.1, 14), body(10, 11, true) }
function getCell() return nil end
assert(#zombiesNear(10, 10, 5) == 0, "no cell means no zombies")
function getCell()
    return { getZombieList = function()
        return { size = function() return #crowd end, get = function(_, index) return assert(crowd[index + 1]) end }
    end }
end
local close = zombiesNear(10, 10, 5)
assert(#close == 2 and close[1] == crowd[1] and close[2] == crowd[2], "only living zombies within the distance")

local calls = 0
local stop = watchForDeath(crowd[1], function(zombie) assert(zombie == crowd[1]); calls = calls + 1 end)
assert(#dead == 1, "one listener")
dead[1](crowd[2])
assert(calls == 0 and #dead == 1, "another zombie's death changes nothing")
dead[1](crowd[1])
assert(calls == 1 and #dead == 0, "called once, then removed")
stop()
stop = watchForDeath(crowd[2], function() calls = calls + 1 end)
stop()
assert(calls == 1 and #dead == 0, "stopped before the death")

local outside, free = true, true
local square = {
    isOutside = function() return outside end,
    isFree = function(_, ignoreCharacters) assert(ignoreCharacters == false); return free end,
}
function getCell()
    return { getGridSquare = function(_, x, y, z)
        assert(x == 100 and y == 200 and z == 0, "ground coordinates reach the cell")
        return square
    end }
end
function addZombiesInOutfit(x, y, z, count, outfit, femaleChance)
    assert(x == 100 and y == 200 and z == 0 and count == 3 and outfit == nil and femaleChance == 50,
        "bounded stock zombie spawn arguments")
    return "horde"
end
IsoDirections = { N = {} }
function addVehicleDebug(model, direction, skin, target)
    assert(model == "Base.SUV" and direction == IsoDirections.N and skin == nil and target == square,
        "stock vehicle arguments")
    return "car"
end
free = false
assert(spawnTestHorde(100, 200) == nil and spawnTestCar(100, 200) == nil, "occupied square blocks spawning")
free, outside = true, false
assert(spawnTestHorde(100, 200) == nil and spawnTestCar(100, 200) == nil, "indoor square blocks spawning")
outside = true
assert(spawnTestHorde(100, 200) == "horde", "horde calls native creation")
assert(spawnTestCar(100, 200) == "car", "vehicle calls native creation")
square = nil
assert(spawnTestHorde(100, 200) == nil and spawnTestCar(100, 200) == nil, "unloaded square blocks spawning")

assert(type(onMerge) == "function", "loot registers before the merge")
onMerge()
local items = { "Base.Bandage", 1 }
ProceduralDistributions = { list = { MedicalClinicDrugs = { items = items } } }
onMerge()
onMerge()
assert(#items == 4 and items[3] == "YourName.FieldDressing" and items[4] == 2, "loot appends exactly one pair")

local map = { getSymbolsAPIv2 = function()
    return {
        getDefaultTextLayerID = function() return "test-layer" end,
        addUntranslatedText = function(_, text, layer, x, y)
            assert(text == "Meet here." and layer == "test-layer" and x == 100 and y == 200,
                "map text uses world coordinates and the native text layer")
            return "mark"
        end,
    }
end }
assert(addMeetingMark(nil, 100, 200) == nil and addMeetingMark(map, 100, 200) == "mark", "map calls symbol API")

SC_TEST_REPORT = "MODDING_GUIDE_RECIPES_PASS count=7"
