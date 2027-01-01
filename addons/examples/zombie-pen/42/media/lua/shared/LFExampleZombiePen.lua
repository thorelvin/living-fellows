-- SPDX-License-Identifier: MIT
-- Mark two corners and companions leave the zombies in between alone. Now and
-- then one zombie in a work jacket is wanted first. Shows target marks, and how
-- to go through many zombies without slowing the game down.
local API = require "LivingFellowsAPI"
if not API or not API.supports("1.0") then return end
local lf = API.addon { id = "example.zombie-pen", name = "Zombie Pen", version = "1.0.0", api = "1.0" }
if not lf then return end

local stakesType = "LFExampleZombiePen.StockyardStakes"
-- A mark is a value on the zombie itself. Use your own prefix, or another mod
-- may use the same name.
local ignoreKey, priorityKey = "LFExampleZombiePen.ignore", "LFExampleZombiePen.priority"
-- Living Fellows reads the marks. You only put them on and take them off.
assert(lf.targets.define { name = "inside_pen", modDataKey = ignoreKey, rule = "ignore" })
assert(lf.targets.define { name = "wanted", modDataKey = priorityKey, rule = "priority" })
local warning = assert(lf.voice.define("wanted", { common = {
    "See that work jacket? Deal with that one first if the way's clear.",
} }))

local pen, corner, nextBounty
local bounty, bountyEnds
local cursor, scanned, needsCleanup = 0, 0, true
local everMarked, cleanChunkX, cleanChunkY, cleanFloor = false
-- Look at 48 zombies each time, never all of them at once.
local batchSize, maxSide = 48, 24

local function worldHour()
    local clock = getGameTime()
    return clock and clock:getWorldAgeHours()
end

local function validCoordinate(value)
    return type(value) == "number" and math.abs(value) <= 1000000 and value % 1 == 0
end

-- Used for loading: three whole numbers, or nothing.
local function position(value)
    if type(value) == "table" and validCoordinate(value.x) and validCoordinate(value.y)
        and validCoordinate(value.z) then
        return { x = value.x, y = value.y, z = value.z }
    end
end

-- Two corners in any order, on the same floor, at most 24 squares a side.
local function rectangle(first, last)
    if not first or not last or first.z ~= last.z then return end
    local x1, x2 = math.min(first.x, last.x), math.max(first.x, last.x)
    local y1, y2 = math.min(first.y, last.y), math.max(first.y, last.y)
    if x2 - x1 < maxSide and y2 - y1 < maxSide then
        return { first = { x = x1, y = y1, z = first.z }, last = { x = x2, y = y2, z = first.z } }
    end
end

-- Something changed, so start the round from the beginning.
local function resetScan()
    bounty, bountyEnds = nil, nil
    cursor, scanned, needsCleanup = 0, 0, true
end

local function hasStakes(player, item)
    if not item or item:getFullType() ~= stakesType then return false end
    local container = item:getContainer()
    return container and container:isInCharacterInventory(player) and container:contains(item)
end

local function markCorner(player, item)
    if not lf.isActive() or player:isDead() or not hasStakes(player, item) then return end
    local square = player:getSquare()
    if not square then return end
    local here = { x = square:getX(), y = square:getY(), z = square:getZ() }
    -- First corner. A second click on the same square removes the pen.
    if not corner or corner.z ~= here.z then
        corner = here
    elseif corner.x == here.x and corner.y == here.y then
        pen, corner, nextBounty = nil, nil, nil
        resetScan()
    else
        local bounds = rectangle(corner, here)
        if not bounds then
            corner = here
            return
        end
        pen, corner, everMarked = bounds, nil, true
        local hour = worldHour()
        nextBounty = hour and hour + 1 or nil
        resetScan()
    end
end

-- Adds the choice to the stakes in the player's own inventory.
if Events.OnFillInventoryObjectContextMenu then
    Events.OnFillInventoryObjectContextMenu.Add(function(playerIndex, context, items)
        if not lf.isActive() or not ISInventoryPane then return end
        local player = getSpecificPlayer(playerIndex)
        if not player or player:isDead() then return end
        for _, item in ipairs(ISInventoryPane.getActualItems(items)) do
            if hasStakes(player, item) then
                context:addOption("Mark this corner", player, markCorner, item)
                return
            end
        end
    end)
end

local function inPen(square)
    if not pen or not square or square:getZ() ~= pen.first.z then return false end
    local x, y = square:getX(), square:getY()
    return x >= pen.first.x and x <= pen.last.x and y >= pen.first.y and y <= pen.last.y
end

-- Only the nearest companion speaks, within eight squares.
local function sayWarning(player)
    local closest, best = nil, 64
    for _, id in ipairs(lf.companions.list()) do
        local companion = lf.companions.get(id)
        if companion and companion.alive and companion.x and companion.y and companion.z == player:getZ() then
            local dx, dy = companion.x - player:getX(), companion.y - player:getY()
            local distance = dx * dx + dy * dy
            if distance < best then closest, best = id, distance end
        end
    end
    if closest then lf.voice.say(closest, warning) end
end

local function bountyCandidate(zombie, square, player)
    if not square or not player or square:getZ() ~= player:getZ() or zombie:getOutfitName() ~= "Mechanic" then return false end
    local dx, dy = zombie:getX() - player:getX(), zombie:getY() - player:getY()
    return dx * dx + dy * dy <= 400
end

-- Write only when the value changes. nil removes the mark completely.
local function mark(data, key, active)
    if active then
        if data[key] ~= true then data[key] = true end
    elseif data[key] ~= nil then
        data[key] = nil
    end
end

-- Runs twice a second. remainingMs is the time left for add-on work. With too
-- little left, "pending" asks to come back soon.
local function refresh(remainingMs)
    if not pen and not everMarked then return end
    if type(remainingMs) == "number" and remainingMs < 0.75 then return "pending" end
    -- The pen is gone, but marks may be left on zombies further away. Clean up once
    -- around each new place the player comes to.
    if not pen then
        local player = getSpecificPlayer(0)
        if not player or not player:getSquare() then return end
        local chunkX, chunkY = math.floor(player:getX() / 10), math.floor(player:getY() / 10)
        local floor = player:getZ()
        if chunkX ~= cleanChunkX or chunkY ~= cleanChunkY or floor ~= cleanFloor then
            cleanChunkX, cleanChunkY, cleanFloor = chunkX, chunkY, floor
            resetScan()
        end
        if not needsCleanup then return end
    end
    local cell = getCell()
    local zombies = cell and cell:getZombieList()
    if not zombies then return end
    local count = zombies:size()
    if count == 0 then
        scanned, cursor = 0, 0
        return
    end
    local hour = pen and worldHour()
    if bounty and (not hour or hour >= bountyEnds) then bounty, bountyEnds = nil, nil end
    if hour and not nextBounty then nextBounty = hour + 1 end
    -- Choose a wanted zombie only when everybody has been looked at.
    local choosing = hour and not bounty and hour >= nextBounty and scanned >= count
    local player = choosing and getSpecificPlayer(0) or nil
    local limit = math.min(count, batchSize)
    for _ = 1, limit do
        if cursor >= count then cursor = 0 end
        local zombie = zombies:get(cursor)
        cursor = cursor + 1
        local square = not zombie:isDead() and zombie:getSquare() or nil
        local ignore = inPen(square)
        -- The wanted one died or walked into the pen: no longer wanted.
        if zombie == bounty and (ignore or not square) then bounty, bountyEnds = nil, nil end
        if choosing and not bounty and not ignore and bountyCandidate(zombie, square, player) then
            bounty, bountyEnds, nextBounty = zombie, hour + 1, hour + 6
            sayWarning(player)
        end
        local priority = zombie == bounty
        -- Most zombies carry no data. Don't create any for them.
        if ignore or priority or zombie:hasModData() then
            local data = zombie:getModData()
            mark(data, ignoreKey, ignore)
            mark(data, priorityKey, priority)
        end
    end
    scanned = math.min(count, scanned + limit)
    if not pen and scanned >= count then needsCleanup = false end
end

assert(lf.tasks.every { name = "update_pen", intervalMs = 500, lane = "background", run = refresh })
-- The marks aren't saved here. They are put on again after a load.
assert(lf.save.section {
    depth = 3, entries = 16,
    capture = function()
        return { pen = pen, corner = corner, nextBounty = nextBounty, everMarked = everMarked or nil }
    end,
    restore = function(saved)
        pen, corner, nextBounty, everMarked = nil, nil, nil, false
        cleanChunkX, cleanChunkY, cleanFloor = nil, nil, nil
        if type(saved) == "table" then
            corner = position(saved.corner)
            if type(saved.pen) == "table" then
                pen = rectangle(position(saved.pen.first), position(saved.pen.last))
            end
            everMarked = pen ~= nil or saved.everMarked == true
            if type(saved.nextBounty) == "number" and saved.nextBounty >= 0 and saved.nextBounty < math.huge then
                nextBounty = saved.nextBounty
            end
        end
        resetScan()
    end,
})
