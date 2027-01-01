-- SPDX-License-Identifier: MIT
-- The Last Broadcast starts in the Irvington radio studio. That building has
-- more than a hundred rooms, so the ordinary story survey (SCStorySites)
-- refuses it. This reads one hand-listed way instead: the studio, the stairs
-- and the terraces down to the street. It changes no lock or square. Zombies
-- on that way are removed once, behind the black screen, before the player
-- appears, and never again. Nothing but this story uses it.
local SC = LivingFellows
local Studio = {}
SC.BroadcastStudio = Studio

local UNLOADED, CHANGED, DANGER = "studio_unloaded", "studio_changed", "studio_dangerous"

Studio.room = "broadcasting"
Studio.player = { x = 880, y = 13045, z = 3 }
-- In the glass booth, beside the radio and her chair.
Studio.marla = { x = 883, y = 13045, z = 3 }
Studio.radio = { x = 884, y = 13044, z = 3 }
-- The lower terrace: open air, out of the street's reach, nobody on it.
Studio.approach = { x = 890, y = 13045, z = 1 }
Studio.settleMs = 4000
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

-- Circles for one clear before the player appears. The building is a whole
-- block, 18 by 158 metres, and about 500 dead stood in it, 135 on Marla's own
-- floor. The three upper floors are emptied as far as the world is loaded
-- around the station. On the ground only the part below it and the street
-- outside are, so the rest of the block still has its dead.
local BLOCK, REACH = { x = 884, 13045, 13005, 13085 }, 30

function Studio.clearing()
    local circles = {}
    for z = 3, 1, -1 do
        for _, y in ipairs(BLOCK) do circles[#circles + 1] = { x = BLOCK.x, y = y, z = z, radius = REACH } end
    end
    circles[#circles + 1] = { x = BLOCK.x, y = BLOCK[1], z = 0, radius = REACH }
    circles[#circles + 1] = { x = Studio.street.x, y = Studio.street.y, z = 0, radius = REACH }
    return circles
end

function Studio.loaded()
    local okay, reason = Studio.check()
    return okay or reason ~= UNLOADED
end

-- The game puts a room's zombies in it once, when somebody first sees it.
-- Let it do that now for every room in the block, so the one clear finds
-- them. Filling only the rooms on the way left 137 to turn up on Marla's
-- floor the moment the player arrived.
function Studio.prepare()
    call = SC.GameplayUtil.call
    local building = call(SC.GameplayUtil.gridSquare(Studio.player.x, Studio.player.y, Studio.player.z), "getBuilding")
    local rooms = call(call(building, "getDef"), "getRooms")
    local cell, count = getCell(), 0
    for index = 0, math.min(tonumber((call(rooms, "size"))) or 0, 400) - 1 do
        local room = call(call(rooms, "get", index), "getIsoRoom")
        if room then
            count = count + 1
            SC.GameplayUtil.call(cell, "roomSpotted", room)
        end
    end
    return count
end

-- SCStoryAdmission's survey calls: one small step a frame while the game
-- stands still. The way is read, cleared, then read again.
local REFUSALS = { [UNLOADED] = "home_unloaded", [CHANGED] = "home_inaccessible", [DANGER] = "site_fire" }

function Studio.start(_, count, player)
    if count ~= 2 or not player then return nil, "site_unsafe" end
    return { player = player, circles = Studio.clearing(), index = 0, removed = 0 }
end

function Studio.step(job)
    if job.index == 0 then
        local okay, reason = Studio.check()
        if not okay then return false, REFUSALS[reason] end
        job.index = 1
        return nil
    end
    local circle = job.circles[job.index]
    if circle then
        if not job.clear then
            -- The far ends may be out of the loaded world. Nobody there can
            -- reach the station yet; the way itself was read just before.
            local square = SC.GameplayUtil.gridSquare(circle.x, circle.y, circle.z)
            if not square and circle.y ~= BLOCK[1] and circle.y ~= Studio.street.y then
                job.index = job.index + 1
                return nil
            end
            job.clear = square and SC.SpawnSafety.begin(square, job.player, circle.radius,
                { skip = true, anyFloor = true, middle = true, covered = true })
            if not job.clear then return false, "home_unloaded" end
        end
        -- A few small steps a frame: the circles are wide.
        local state
        for _ = 1, 4 do
            state = SC.SpawnSafety.step(job.clear)
            if state ~= "pending" then break end
        end
        if state == "pending" then return nil end
        if state ~= "ready" then return false, "site_unsafe" end
        job.removed = job.removed + (job.clear.removed or 0)
        job.index, job.clear = job.index + 1, nil
        return nil
    end
    local okay, result = Studio.check()
    if not okay then return false, REFUSALS[result] end
    job.room = SC.GameplayUtil.call(SC.GameplayUtil.gridSquare(Studio.player.x, Studio.player.y, Studio.player.z), "getRoom")
    local player, marla = Studio.player, Studio.marla
    return true, { player = { x = player.x, y = player.y, z = player.z },
        people = { { x = marla.x, y = marla.y, z = marla.z } }, key = result }
end

return Studio
