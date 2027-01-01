-- SPDX-License-Identifier: MIT
-- The Last Broadcast starts in the Irvington radio studio. That building has
-- more than a hundred rooms, so the ordinary story survey (SCStorySites)
-- refuses it. This reads one hand-listed way instead: the studio, the stairs
-- and the terraces down to the street. It only reads. It changes no lock,
-- square or zombie, and nothing but this story uses it.
local SC = LivingFellows
local Studio = {}
SC.BroadcastStudio = Studio

local UNLOADED, CHANGED, DANGER = "studio_unloaded", "studio_changed", "studio_dangerous"

Studio.room = "broadcasting"
Studio.player = { x = 880, y = 13045, z = 3 }
-- The chair in the glass booth, in front of the radio.
Studio.marla = { x = 883, y = 13044, z = 3 }
Studio.radio = { x = 884, y = 13044, z = 3 }
Studio.street = { x = 896, y = 13043, z = 0 }

-- Every square in walking order. door: the edge from the square before has a
-- keyed or latched door. stairs: a tread, and which way is up.
local way = {
    { 880, 13045, 3 }, { 879, 13045, 3 }, { 879, 13044, 3 }, { 879, 13043, 3 }, { 879, 13042, 3 },
    { 878, 13042, 3 }, { 877, 13042, 3 }, { 877, 13041, 3 }, { 876, 13041, 3 }, { 876, 13040, 3 },
    { 876, 13039, 3, door = true }, { 875, 13039, 3 },
    { 875, 13040, 2, stairs = "north" }, { 875, 13041, 2, stairs = "north" }, { 875, 13042, 2, stairs = "north" },
    { 875, 13043, 2 }, { 876, 13043, 2 }, { 877, 13043, 2 }, { 878, 13043, 2 }, { 879, 13043, 2 }, { 879, 13044, 2 },
    { 880, 13044, 2, door = true }, { 881, 13044, 2 }, { 882, 13044, 2 }, { 883, 13044, 2 }, { 884, 13044, 2 },
    { 884, 13045, 2 }, { 885, 13045, 2, door = true }, { 886, 13045, 2 }, { 887, 13045, 2 }, { 888, 13045, 2 },
    { 888, 13044, 2 }, { 888, 13043, 2 },
    { 889, 13043, 1, stairs = "west" }, { 890, 13043, 1, stairs = "west" }, { 891, 13043, 1, stairs = "west" },
    { 892, 13043, 1 },
    { 893, 13043, 0, stairs = "west" }, { 894, 13043, 0, stairs = "west" }, { 895, 13043, 0, stairs = "west" },
    { 896, 13043, 0 },
}

function Studio.way()
    local result = {}
    for index, step in ipairs(way) do
        result[index] = { x = step[1], y = step[2], z = step[3], door = step.door == true, stairs = step.stairs }
    end
    return result
end

local call

local function loaded(square)
    return square ~= nil and call(square, "getCell") ~= nil and call(square, "getChunk") ~= nil
end

local function dangerous(square)
    local hazards = SC.Topology.squareHazards(square)
    return hazards.fire or hazards.brokenGlass or hazards.explosiveTrap or call(square, "haveFire") == true
end

local function tread(square, step)
    if not step.stairs then
        return call(square, "TreatAsSolidFloor") == true and not SC.Topology.squareHasStairs(square)
            and call(square, "isSolid") == false and call(square, "isSolidTrans") == false
    end
    return call(square, step.stairs == "north" and "HasStairsNorth" or "HasStairsWest") == true
end

-- Marla has the keys, so a locked door is fine here. A boarded, padlocked or
-- code-locked one is not.
local function passes(from, to, step)
    local object, kind = SC.Topology.barrierBetween(from, to)
    if kind == "door" then
        return step.door == true and call(object, "isBarricaded") == false
            and call(object, "isLockedByPadlock") ~= true and call(object, "isPermaLocked") ~= true
            and (tonumber((call(object, "getLockedByCode"))) or 0) == 0
    end
    return kind == "open" and call(from, "isBlockedTo", to) == false
end

-- Accepted and the building's key number, or false and a reason.
function Studio.check()
    call = SC.GameplayUtil.call
    local previous, last, building
    for _, step in ipairs(way) do
        local square = SC.GameplayUtil.gridSquare(step[1], step[2], step[3])
        if not loaded(square) then return false, UNLOADED end
        if dangerous(square) then return false, DANGER end
        if not tread(square, step) then return false, CHANGED end
        -- Between floors the stairs themselves are the connection.
        if previous and last[3] == step[3] and not passes(previous, square, step) then return false, CHANGED end
        if not previous then
            building = call(square, "getBuilding")
            if not building or SC.GameplayUtil.roomName(square) ~= Studio.room then return false, CHANGED end
        end
        previous, last = square, step
    end
    local definition = call(building, "getDef")
    local key = definition and tonumber((call(definition, "getKeyId")))
    if not key or key < 0 then return false, CHANGED end
    return true, key
end

-- Circles that together cover the way, for one clear before the player
-- appears. The doors keep the rest of the building's dead where they are.
function Studio.clearing()
    return {
        { x = 880, y = 13044, z = 3, radius = 8 },
        { x = 878, y = 13042, z = 2, radius = 8 },
        { x = 887, y = 13044, z = 2, radius = 6 },
        { x = 890, y = 13043, z = 1, radius = 8 },
        { x = 896, y = 13043, z = 0, radius = 20 },
    }
end

return Studio
