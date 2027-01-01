-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local Studio = assert(SC.BroadcastStudio)
local passed = 0
local function check(value, message) assert(value, message) passed = passed + 1 end

local squares, doors
local function key(x, y, z) return x .. ":" .. y .. ":" .. z end
local function build()
    squares, doors = {}, {}
    local building = { getDef = function() return { getKeyId = function() return 85401392 end } end }
    local previous
    for _, step in ipairs(Studio.way()) do
        local square = { x = step.x, y = step.y, z = step.z, stairs = step.stairs, here = true, blocked = {} }
        function square:getCell() return self.here and {} or nil end
        function square:getChunk() return self.here and {} or nil end
        function square:TreatAsSolidFloor() return not self.hole end
        function square:isSolid() return self.solid == true end
        function square:isSolidTrans() return false end
        function square:haveFire() return self.fire == true end
        function square:HasStairsNorth() return self.stairs == "north" end
        function square:HasStairsWest() return self.stairs == "west" end
        function square:getBuilding() return building end
        function square:isBlockedTo(other) return self.blocked[other] == true end
        squares[key(step.x, step.y, step.z)] = square
        if step.door then
            doors[#doors + 1] = { from = previous, to = square, isBarricaded = function(self) return self.boarded == true end,
                isLockedByPadlock = function(self) return self.padlock == true end, isPermaLocked = function() return false end,
                getLockedByCode = function(self) return self.code or 0 end }
        end
        previous = square
    end
end
SC.GameplayUtil = {
    gridSquare = function(x, y, z) return squares[key(x, y, z)] end,
    roomName = function(square) return square.room or "broadcasting" end,
    call = function(object, name, ...) local method = object and object[name] if not method then return nil, false end return method(object, ...), true end,
}
SC.Topology = {
    squareHazards = function(square) return { fire = square.fire, brokenGlass = square.glass } end,
    squareHasStairs = function(square) return square.stairs ~= nil end,
    barrierBetween = function(from, to)
        for _, door in ipairs(doors) do if door.from == from and door.to == to then return door, "door" end end
        if from.wall == to then return {}, "wall" end
        return nil, "open"
    end,
}

-- The list itself: one step at a time, and down one floor only over stairs.
local way = Studio.way()
for index = 2, #way do
    local a, b = way[index - 1], way[index]
    check(math.abs(a.x - b.x) + math.abs(a.y - b.y) == 1, "step " .. index .. " jumps")
    check(a.z == b.z or a.z - b.z == 1 and b.stairs ~= nil, "step " .. index .. " changes floor without stairs")
end
check(way[1].x == Studio.player.x and way[1].y == Studio.player.y and way[1].z == 3
    and way[#way].x == Studio.street.x and way[#way].z == 0, "the way runs from the player to the street")
local function covered(step)
    for _, circle in ipairs(Studio.clearing()) do
        if circle.z == step.z and (circle.x - step.x) ^ 2 + (circle.y - step.y) ^ 2 <= circle.radius ^ 2 then return true end
    end
end
for index, step in ipairs(way) do check(covered(step), "step " .. index .. " is never cleared") end
-- Not just the way: about 500 dead stood in the rest of the block.
for z = 1, 3 do for y = 12985, 13105, 5 do for _, x in ipairs({ 875, 884, 893 }) do
    check(covered({ x = x, y = y, z = z }), "nobody is left upstairs at " .. key(x, y, z))
end end end
for y = 13020, 13070, 5 do check(covered({ x = 884, y = y, z = 0 }), "nor right below the station at " .. y) end

build()
local ok, number = Studio.check()
check(ok == true and number == 85401392, "an untouched studio passes with its key: " .. tostring(number))

local function refused(expected, change)
    build()
    change()
    local accepted, reason = Studio.check()
    check(accepted == false and reason == expected, "expected " .. expected .. ", got " .. tostring(reason))
end
local function at(index) local step = way[index] return squares[key(step.x, step.y, step.z)] end
refused("studio_unloaded", function() at(#way).here = false end)
refused("studio_unloaded", function() squares[key(way[20].x, way[20].y, way[20].z)] = nil end)
refused("studio_dangerous", function() at(13).fire = true end)
refused("studio_dangerous", function() at(25).glass = true end)
refused("studio_changed", function() at(14).stairs = nil end)
refused("studio_changed", function() at(5).hole = true end)
refused("studio_changed", function() at(30).solid = true end)
refused("studio_changed", function() at(6).wall = at(7) end)
refused("studio_changed", function() at(6).blocked[at(7)] = true end)
refused("studio_changed", function() doors[1].boarded = true end)
refused("studio_changed", function() doors[2].padlock = true end)
refused("studio_changed", function() doors[3].code = 123 end)
refused("studio_changed", function() doors[#doors + 1] = { from = at(2), to = at(3), isBarricaded = function() return false end } end)
refused("studio_changed", function() at(1).room = "kitchen" end)
-- The start's own steps: fill the rooms, read, clear while covered, read again.
build()
local spotted, kitchen = {}, {}
local cell = { roomSpotted = function(_, room) spotted[#spotted + 1] = room end }
getCell = function() return cell end
local studio, hall = { "studio" }, { "hall" }
for index, step in ipairs(way) do
    local room = step.z == 3 and studio or step.z == 2 and index < 28 and hall or nil
    at(index).getRoom = function() return room end
end
local far = { "far office" }
local function room(iso) return { getIsoRoom = function() return iso end } end
local list = { room(studio), room(hall), room(nil), room(far) }
at(1).getBuilding = function() return { getDef = function() return { getKeyId = function() return 85401392 end,
    getRooms = function() return { size = function() return #list end, get = function(_, index) return list[index + 1] end } end } end } end
check(Studio.prepare() == 3 and spotted[1] == studio and spotted[2] == hall and spotted[3] == far,
    "every loaded room in the block is filled once, not just those on the way")
local begun, outcome = {}, "ready"
SC.SpawnSafety = { begin = function(square, player, radius, options)
        check(options.covered and options.skip and options.anyFloor and options.middle, "a covered clear on every floor")
        begun[#begun + 1] = radius return { removed = 3, waits = 1 } end,
    step = function(job) if job.waits > 0 then job.waits = job.waits - 1 return "pending" end return outcome end }
for _, circle in ipairs(Studio.clearing()) do squares[key(circle.x, circle.y, circle.z)] = squares[key(circle.x, circle.y, circle.z)] or {} end
local function run()
    local job = assert(Studio.start(nil, 2, {}))
    begun = {}
    for _ = 1, 60 do local ready, result = Studio.step(job) if ready ~= nil then return ready, result, job end end
    error("the start never ends")
end
local ready, plan, job = run()
check(ready and job.removed == 33 and #begun == 11 and job.room == studio, "all eleven circles, then the plan")
check(plan.player.x == Studio.player.x and #plan.people == 1 and plan.people[1].x == Studio.marla.x
    and plan.people[1] ~= Studio.marla, "the player and Marla have their places")
squares[key(884, 13085, 3)], squares[key(884, 13005, 1)] = nil, nil
ready, plan, job = run()
check(ready and #begun == 9 and job.removed == 27, "far ends that aren't loaded don't stop the story")
local middle = squares[key(884, 13045, 2)]
squares[key(884, 13045, 2)] = nil
check(run() == false, "the station's own floor must be there")
squares[key(884, 13045, 2)], squares[key(884, 13085, 3)], squares[key(884, 13005, 1)] = middle, {}, {}
outcome = "failed"
ready, plan = run()
check(ready == false and plan == "site_unsafe", "a clear that fails refuses the start")
outcome = "ready"
at(13).fire = true
ready, plan = run()
check(ready == false and plan == "site_fire" and #begun == 0, "nothing is cleared when the way is bad")
check(Studio.start(nil, 1, {}) == nil, "only the player and Marla")
check(Studio.loaded(), "a bad way is still loaded")
at(13).fire, at(#way).here = nil, false
check(not Studio.loaded(), "a missing street is not")
print("BROADCAST_STUDIO_PASS checks=" .. passed)
