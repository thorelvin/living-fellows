-- SPDX-License-Identifier: MIT
-- API 1.0 step Q4e through the public facade, with all calls available:
-- lf.places.clear / clearStatus with the owner-only clear.finished event.
-- The real SCSpawnSafety pass runs over a fake world: squares with moving
-- object lists, zombies that can be seen, chase, die or refuse removal.

local SC = LivingFellows
local API, Host, Clearing = SC.API, SC.ApiHost, SC.PlaceClearing
local U = SC.GameplayUtil
local checks = 0
-- The group loads every module up front; registration's requires are no-ops.
function require() return true end

local function check(value, message)
    checks = checks + 1
    assert(value, "api place clearing check " .. tostring(checks) .. ": " .. message)
end

-- The runtime task: woken by a clear, asleep when none is left.
local taskOn
SC.Scheduler = { setEnabled = function(name, on)
    assert(name == "place-clearing", "the clear woke another task")
    taskOn = on
    return true
end }
local clock, hour = 100000, 500
U.nowMs = function() return clock end
function getGameTime() return { getWorldAgeHours = function() return hour end } end
local player = { x = 0.5, y = 0.5, z = 0 }
function player:getPlayerNum() return 0 end
local playerGone = false
function getSpecificPlayer() if not playerGone then return player end end

-- The world: squares in a loaded box, each with its moving objects.
local squares = {}
local cell
local function squareAt(x, y, z)
    if x < 0 or y < 0 or x > 2000 or y > 2000 or z < -1 or z > 3 then return nil end
    local key = x .. ":" .. y .. ":" .. z
    local square = squares[key]
    if not square then
        local list = { items = {} }
        function list:size() return #self.items end
        function list:get(index) return self.items[index + 1] end
        square = { x = x, y = y, z = z, list = list }
        function square:getMovingObjects() return self.list end
        function square:getCell() return cell end
        function square:isCanSee() return self.seen == true end
        squares[key] = square
    end
    return square
end
cell = { getGridSquare = function(_, x, y, z) return squareAt(x, y, z) end }
U.gridSquare = function(x, y, z) return squareAt(x, y, z) end
U.position = function(value) if type(value) == "table" and value.x then return value.x, value.y, value.z end end
U.squareOf = function(value) return squareAt(math.floor(value.x), math.floor(value.y), math.floor(value.z)) end
U.isZombie = function(value) return type(value) == "table" and value.zombie == true end
U.isDead = function(value) return type(value) == "table" and value.dead == true end
U.isCorpseProxy = function() return false end
U.canSee = function(_, value) return value.seen == true end

local function remove(list, value)
    for index = #list, 1, -1 do
        if list[index] == value then table.remove(list, index) end
    end
end
local everyone = {}
local function zombie(x, y, z, fields)
    local zed = { x = x, y = y, z = z or 0, zombie = true }
    for key, value in pairs(fields or {}) do zed[key] = value end
    function zed:getTarget() return self.target end
    function zed:removeFromWorld()
        if self.stuck then error("fixture removal failure") end
        self.gone = true
        return true
    end
    function zed:removeFromSquare()
        remove(U.squareOf(self).list.items, self)
        return true
    end
    local square = U.squareOf(zed)
    square.list.items[#square.list.items + 1] = zed
    everyone[#everyone + 1] = zed
    return zed
end
local function goneCount(list)
    local count = 0
    for _, zed in ipairs(list) do if zed.gone then count = count + 1 end end
    return count
end

-- Add-ons: five with the same API.
local addons = {}
for index = 1, 5 do
    addons[index] = assert(API.addon({ id = "cl.a" .. index, name = "Clear " .. index, version = "1", api = "1.0" }))
end
local one, two = addons[1], addons[2]
check(type(one.places.clear) == "function" and type(one.places.clearStatus) == "function"
    and type(one.places.watch) == "function", "a 1.0 add-on has lf.places.clear and clearStatus beside watch")
local heardOne, heardTwo = {}, {}
check(one.events.on("clear.finished", function(data) heardOne[#heardOne + 1] = data end)
    and two.events.on("clear.finished", function(data) heardTwo[#heardTwo + 1] = data end),
    "a 1.0 add-on can listen to clear.finished")

SC.State = SC.State or {}
SC.State.active = false
check(Host.seal(), "the add-ons seal")
SC.State.active = true
local delivered
Host.startRuntime({
    lowestStockPriority = function() return 2 end,
    register = function(_, _, _, callback) delivered = callback; return true end,
    unregister = function() delivered = nil; return true end,
}, { preciseNowMs = function() return 0 end })
local function drain()
    for _ = 1, 20 do
        if not delivered then return end
        local _, _, more = delivered(nil, 1000)
        if not more then return end
    end
end
local function recordOf(id)
    for _, record in ipairs(Host.ordered()) do
        if record.id == id then return record end
    end
end
local function field(result, reason, path)
    return result[1] == nil and result[2] == reason and result[3] == path
end
-- Pulses until nothing is running, then delivers the queued events.
local function run(limit)
    local pulses = 0
    while Clearing.activeCount() > 0 and pulses < (limit or 500) do
        Clearing.pulse()
        pulses = pulses + 1
    end
    drain()
    return pulses
end

-- Shapes.
local cases = {
    { 5, "area" }, { setmetatable({ x = 1, y = 1, z = 0, radius = 3 }, {}), "area" },
    { { x = 1, y = 1, z = 0, radius = 3, x1 = 1 }, "area" }, { { x = 1.5, y = 1, z = 0, radius = 3 }, "area.x" },
    { { x = 1, z = 0, radius = 3 }, "area.y" }, { { x = 1, y = 1, radius = 3 }, "area.z" },
    { { x = 1, y = 1, z = 32, radius = 3 }, "area.z" }, { { x = 1, y = 1, z = 0.5, radius = 3 }, "area.z" },
    { { x = 1, y = 1, z = 0 }, "area.radius" }, { { x = 1, y = 1, z = 0, radius = 0.5 }, "area.radius" },
    { { x = 1, y = 1, z = 0, radius = 31 }, "area.radius" }, { { x = 1, y = 1, z = 0, radius = 0 / 0 }, "area.radius" },
    { { x = 1, y = 1, z = 0, radius = "3" }, "area.radius" },
}
for _, case in ipairs(cases) do
    check(field({ one.places.clear(case[1]) }, "clear_invalid", case[2]), "a bad area names " .. case[2])
end
check(field({ one.places.clear({ x = 1, y = 1, z = 0, radius = 3 }, 7) }, "clear_invalid", "onFinished"),
    "a callback that is not a function is refused")
check(Clearing.activeCount() == 0, "a refused clear starts nothing")
playerGone = true
check(select(2, one.places.clear({ x = 100, y = 100, z = 0, radius = 5 })) == "api_unavailable", "no player, no clear")
playerGone = false
player.dead = true
check(select(2, one.places.clear({ x = 100, y = 100, z = 0, radius = 5 })) == "api_unavailable",
    "a dead player cannot clear")
player.dead = nil
check(select(2, one.places.clear({ x = 5000, y = 100, z = 0, radius = 5 })) == "area_unavailable",
    "an unloaded spot is unavailable")

-- One clear: the unseen go; the seen, the chasing and the dead stay.
local inside = { zombie(100.5, 100.5), zombie(102.5, 103.5), zombie(96.5, 101.5) }
local seen = zombie(101.5, 99.5, 0, { seen = true })
local watched = zombie(99.5, 102.5)
squareAt(99, 102, 0).seen = true
local chasing = zombie(103.5, 100.5, 0, { target = player })
local outside = zombie(110.5, 100.5)
local upstairs = zombie(100.5, 100.5, 1)
local dead = zombie(101.5, 101.5, 0, { dead = true })
local finished = {}
local handle = one.places.clear({ x = 100, y = 100, z = 0, radius = 6 },
    function(data) finished[#finished + 1] = data end)
check(type(handle) == "string" and string.match(handle, "^lf%-clear:%d+:%d+$") ~= nil, "a clear returns a session handle")
check(one.places.clearStatus(handle) == "pending" and taskOn == true, "the clear is under way and its task is awake")
check(select(2, two.places.clearStatus(handle)) == "clear_not_found", "another add-on cannot see it")
run()
check(goneCount(inside) == 3 and not seen.gone and not watched.gone and not chasing.gone
    and not outside.gone and not upstairs.gone and not dead.gone,
    "the unseen zombies inside are removed; seen, chasing, outside, upstairs and dead ones stay")
check(#heardOne == 1 and heardOne[1].handle == handle and heardOne[1].outcome == "cleared"
    and heardOne[1].reason == nil and heardOne[1].removed == 3 and heardOne[1].left == 3,
    "clear.finished says three removed and three left")
local keys = 0
for _ in pairs(heardOne[1]) do keys = keys + 1 end
check(keys == 4, "the event carries handle, outcome, removed and left, and a reason when there is one")
check(#heardTwo == 0, "another add-on never hears it")
check(#finished == 1 and finished[1].outcome == "cleared" and finished[1].removed == 3 and finished[1].left == 3,
    "the callback hears the same ending")
check(one.places.clearStatus(handle) == "cleared" and taskOn == false, "its status is kept and the task sleeps")

-- The circle is measured from the middle of its square, on its own floor.
local edgeIn, edgeOut = zombie(203.4, 200.5), zombie(203.6, 200.5)
local high = zombie(200.5, 200.5, 1)
local low = zombie(200.5, 201.5, 0)
one.places.clear({ x = 200, y = 200, z = 1, radius = 3 })
run()
check(high.gone and not low.gone and not edgeIn.gone, "a first-floor clear stays on the first floor")
one.places.clear({ x = 200, y = 200, z = 0, radius = 3 })
run()
check(edgeIn.gone and low.gone and not edgeOut.gone, "2.9 m from the middle is inside a 3 m circle, 3.1 m is not")
-- A corner of a square past the ring of whole offsets still counts.
local corner = zombie(253.2, 251.1)
one.places.clear({ x = 250, y = 250, z = 0, radius = 3 })
run()
check(corner.gone, "a zombie 2.8 m away on a square whose offset is past 3 m is still found")
local halfIn, halfOut = zombie(352.9, 350.5), zombie(353.1, 350.5)
one.places.clear({ x = 350, y = 350, z = 0, radius = 2.5 })
run()
check(halfIn.gone and not halfOut.gone, "a 2.5 m circle is 2.5 m, not rounded")

-- One at a time per add-on; others run alongside.
local busy = one.places.clear({ x = 300, y = 300, z = 0, radius = 2 })
check(select(2, one.places.clear({ x = 300, y = 300, z = 0, radius = 2 })) == "clear_busy", "one clear at a time")
check(type(two.places.clear({ x = 300, y = 300, z = 0, radius = 2 })) == "string", "another add-on can clear at once")
run()
check(one.places.clearStatus(busy) == "cleared", "the first clear ends")

-- At most ten a game day.
Clearing.reset()
local used = 0
for _ = 1, 10 do
    if one.places.clear({ x = 300, y = 300, z = 0, radius = 2 }) then used = used + 1 end
    run()
end
check(used == 10 and select(2, one.places.clear({ x = 300, y = 300, z = 0, radius = 2 })) == "clear_limit_reached",
    "the eleventh clear in a game day is refused")
check(type(two.places.clear({ x = 300, y = 300, z = 0, radius = 2 })) == "string", "the limit is per add-on")
run()
hour = 504
check(type(one.places.clear({ x = 300, y = 300, z = 0, radius = 2 })) == "string", "a new game day starts again")
run()

-- A zombie seen between the look and the removal is left alone.
local crowd = {}
for index = 1, 20 do crowd[index] = zombie(400.5, 400.5) end
local crowdHandle = one.places.clear({ x = 400, y = 400, z = 0, radius = 2 })
Clearing.pulse()
check(goneCount(crowd) == 16 and one.places.clearStatus(crowdHandle) == "pending",
    "sixteen removals a step")
for index = 1, 20 do if not crowd[index].gone then crowd[index].seen = true end end
run()
check(goneCount(crowd) == 16 and heardOne[#heardOne].outcome == "cleared" and heardOne[#heardOne].removed == 16
    and heardOne[#heardOne].left == 4, "the four seen before their turn are left and counted")

-- Failures.
local slow = one.places.clear({ x = 500, y = 500, z = 0, radius = 30 })
clock = clock + 30001
run()
check(heardOne[#heardOne].handle == slow and heardOne[#heardOne].outcome == "failed"
    and heardOne[#heardOne].reason == "timed_out", "a pass longer than 30 s fails as timed_out")
for _ = 1, 513 do zombie(600.5, 600.5) end
one.places.clear({ x = 600, y = 600, z = 0, radius = 1 })
run()
check(heardOne[#heardOne].outcome == "failed" and heardOne[#heardOne].reason == "too_many_zombies"
    and heardOne[#heardOne].removed == 0, "more than 512 to remove fails before removing any")
local first, stuck = zombie(700.5, 700.5), zombie(700.5, 700.5, 0, { stuck = true })
one.places.clear({ x = 700, y = 700, z = 0, radius = 1 })
run()
check(first.gone and heardOne[#heardOne].outcome == "failed" and heardOne[#heardOne].reason == "removal_failed"
    and heardOne[#heardOne].removed == 1, "a zombie that cannot be removed stops the pass and says how many went")
local lone = zombie(800.5, 800.5)
local dying = one.places.clear({ x = 800, y = 800, z = 0, radius = 1 })
player.dead = true
run()
player.dead = nil
check(not lone.gone and heardOne[#heardOne].handle == dying and heardOne[#heardOne].reason == "player_unavailable",
    "without a living player nothing is removed")
check(select(2, one.places.clearStatus("lf-clear:1:999")) == "clear_not_found" and
    select(2, one.places.clearStatus(7)) == "clear_not_found", "unknown handles are not found")

-- Four clears a pulse, taking turns.
Clearing.reset()
local handles = {}
for index = 1, 5 do handles[index] = addons[index].places.clear({ x = 900, y = 900, z = 0, radius = 1 }) end
Clearing.pulse()
local done = 0
for index = 1, 5 do if addons[index].places.clearStatus(handles[index]) == "cleared" then done = done + 1 end end
check(done == 4 and Clearing.activeCount() == 1 and taskOn == true, "one pulse steps four clears; the task stays awake")
Clearing.pulse()
check(Clearing.activeCount() == 0 and addons[5].places.clearStatus(handles[5]) == "cleared", "the fifth goes next")
drain()

-- Long clears take turns: the fifth is stepped on the second pulse.
Clearing.reset()
local realStep, stepped = SC.SpawnSafety.step, {}
SC.SpawnSafety.step = function(job)
    stepped[job] = true
    return realStep(job)
end
for index = 1, 5 do addons[index].places.clear({ x = 1000 + index * 70, y = 1000, z = 0, radius = 30 }) end
Clearing.pulse()
Clearing.pulse()
local distinct = 0
for _ in pairs(stepped) do distinct = distinct + 1 end
check(Clearing.activeCount() == 5 and distinct == 5, "with five long clears, every one is stepped within two pulses")
SC.SpawnSafety.step = realStep
run()
check(Clearing.activeCount() == 0, "the long clears all end")

-- Disabling one add-on's places ends only its own clear.
Clearing.reset()
local mine = addons[3].places.clear({ x = 300, y = 300, z = 0, radius = 2 })
local theirs = addons[4].places.clear({ x = 300, y = 300, z = 0, radius = 2 })
Host.disable(recordOf("cl.a3"), "places", "fixture_disabled")
check(Clearing.status("cl.a3", mine) == "interrupted" and select(2, Clearing.status("cl.a3", mine)) == "addon_disabled"
    and addons[4].places.clearStatus(theirs) == "pending", "the disable hook ends that add-on's clear and no other")
run()
check(addons[4].places.clearStatus(theirs) == "cleared", "the other add-on's clear goes on")

-- Five callback errors disable places; a running clear ends quietly.
Clearing.reset()
for _ = 1, 5 do
    two.places.clear({ x = 300, y = 300, z = 0, radius = 2 }, function() error("fixture clear failure") end)
    run()
end
local recordTwo = recordOf("cl.a2")
check(recordTwo.errors.places == 5 and Host.disabledReason(recordTwo, "places") == "callback_errors",
    "five callback errors disable the add-on's places")
check(select(2, two.places.clear({ x = 300, y = 300, z = 0, radius = 2 })) == "api_unavailable",
    "a disabled add-on cannot clear")
local five = addons[5]
local quiet = 0
local quietHandle = five.places.clear({ x = 300, y = 300, z = 0, radius = 2 }, function() quiet = quiet + 1 end)
Clearing.dropOwner("cl.a5")
run()
check(quiet == 0 and Clearing.status("cl.a5", quietHandle) == "interrupted"
    and select(2, Clearing.status("cl.a5", quietHandle)) == "addon_disabled",
    "a disabled add-on's clear ends with no event or callback")

-- The journal keeps the last 32 clears per add-on; teardown starts a new session.
Clearing.reset()
hour = 600
local oldest
for index = 1, 33 do
    if index % 10 == 1 then hour = hour + 24 end
    local h = addons[4].places.clear({ x = 300, y = 300, z = 0, radius = 2 })
    if index == 1 then oldest = h end
    run()
end
check(select(2, addons[4].places.clearStatus(oldest)) == "clear_not_found", "the 33rd ending forgets the first")
clock = clock + 5000
Clearing.reset()
local fresh = one.places.clear({ x = 300, y = 300, z = 0, radius = 2 })
check(string.match(fresh, "^lf%-clear:(%d+):") ~= string.match(handle, "^lf%-clear:(%d+):"),
    "a new session never reuses an old session's handles")
run()

-- A spawn's clear: watched by the caller, never told to an add-on.
Clearing.reset()
local spawnJob = Clearing.begin({ x = 300, y = 300, z = 0, radius = 2 }, player)
check(type(spawnJob) == "table" and not Clearing.finished(spawnJob), "a spawn's clear runs until it is done")
local heardSpawn = #heardOne
run()
check(Clearing.finished(spawnJob) and #heardOne == heardSpawn, "it ends with no event")
local forgotten = Clearing.begin({ x = 300, y = 300, z = 0, radius = 2 }, player)
Clearing.reset()
check(Clearing.finished(forgotten), "a clear that teardown forgot counts as finished, so no arrival waits on it")
check(select(2, Clearing.begin({ x = 300, y = 300, z = 0, radius = 2 }, { dead = true })) == "player_unavailable",
    "a spawn's clear needs a living player")

-- LF's own arrivals still prepare only ground-floor spots.
local upstairsSquare = squareAt(300, 300, 1)
check(select(2, SC.SpawnSafety.begin(upstairsSquare, player, 8)) == "spawn_safety_square_unavailable"
    and type(SC.SpawnSafety.begin(upstairsSquare, player, 8, { anyFloor = true })) == "table",
    "without anyFloor a spot off the ground floor is refused")

-- Only well-formed endings are delivered.
local heard = #heardOne
SC.Lifecycle.publishClearFinished("cl.a1", "lf-clear:1:1", "vanished", nil, 0, 0)
SC.Lifecycle.publishClearFinished("cl.a1", "lf-clear:1:1", "cleared", nil, -1, 0)
SC.Lifecycle.publishClearFinished("cl.a1", "lf-clear:1:1", "cleared", nil, 0, 1.5)
drain()
check(#heardOne == heard, "an ending with an unknown outcome or a bad count is never delivered")

-- A covered clear, behind a story start's black screen, also takes the ones in
-- view, the ones after the player and the one halfway up a stair.
do
    local plain, covered = { skip = true, anyFloor = true, middle = true }, { skip = true, anyFloor = true, middle = true, covered = true }
    local function clear(options)
        local job = assert(SC.SpawnSafety.begin(cell:getGridSquare(140, 140, 0), player, 3, options))
        for _ = 1, 20 do if SC.SpawnSafety.step(job) == "ready" then return job.removed, job.left end end
        error("the clear never ends")
    end
    local zeds = { zombie(140.5, 140.5, 0, { seen = true }), zombie(141.5, 140.5, 0, { target = player }), zombie(140.5, 141.5, 0.5) }
    local removed = clear(plain)
    check(removed == 0, "an ordinary clear leaves all three: " .. removed)
    removed = clear(covered)
    check(removed == 3, "a covered one takes them: " .. removed)
    check(#zeds == 3, "three were placed")
end

-- Nothing is saved.
check(SC.SaveSections == nil or SC.SaveSections.get == nil or SC.SaveSections.get("placeClearing") == nil,
    "clears have no save section")
check(#everyone > 0, "the fixture world was used")

SC_TEST_REPORT = "API_PLACE_CLEARING_PASS checks=" .. tostring(checks)
