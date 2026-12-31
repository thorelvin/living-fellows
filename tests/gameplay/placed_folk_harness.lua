-- SPDX-License-Identifier: MIT
-- Add-on API placed Folk (0.27.467): a Folk at a fixed home (SCPlacedSites)
-- with the real Folk registry (SCOddballs), factions (SCFactions) and the
-- faction leash (SCFactionBehavior). The world is a stand-in: loaded
-- squares, two small houses, squares in view or blocked, a native spawn
-- ticket. Home protection and zombie clearing are recorders here; their own
-- groups test them. Covers the brief's H01-H04, H10-H13, H16, H20-H23 at
-- the logic level (H05 dropped: single-player only).
local SC = LivingFellows
local O, U, F, P = SC.Oddballs, SC.GameplayUtil, SC.Factions, SC.PlacedSites
local captured = SC_TEST_CAPTURED_LOCALS
local pollSpawn = captured.SCFactions.pollSpawn
local unresolvedCount = captured.SCOddballs.unresolvedCount
local ambientEligible = captured.SCOddballs.ambientEligible
local pursuitLeash = captured.SCFactionBehavior.pursuitLeash
local checks = 0
local function check(value, message)
    checks = checks + 1
    assert(value, "placed folk check " .. tostring(checks) .. ": " .. message)
end

-- World ----------------------------------------------------------------------

local function key(x, y, z) return x .. ":" .. y .. ":" .. (z or 0) end
local houses = {}
local function house(x1, y1, x2, y2, roomName)
    local entry = { x1 = x1, y1 = y1, x2 = x2, y2 = y2 }
    entry.room = { getName = function() return roomName end }
    entry.building = { getDef = function() return {
        getX = function() return x1 end, getY = function() return y1 end,
        getX2 = function() return x2 end, getY2 = function() return y2 end } end }
    houses[#houses + 1] = entry
    return entry
end
local houseA = house(200, 200, 206, 205, "kitchen")
local houseC = house(600, 600, 604, 604, "bedroom")
local loaded, seen, blocked = {}, {}, {}
local houseScans = 0
local function makeSquare(x, y, z)
    local owner
    for _, entry in ipairs(houses) do
        if z == 0 and x >= entry.x1 and x <= entry.x2 and y >= entry.y1 and y <= entry.y2 then owner = entry end
    end
    local square = { x = x, y = y, z = z }
    function square:getBuilding() return owner and owner.building or nil end
    function square:getRoom() return owner and owner.room or nil end
    function square:getObjects() houseScans = houseScans + 1; return {} end
    function square:isSeen() return false end
    return square
end
local function load(x1, y1, x2, y2)
    for x = x1, x2 do
        for y = y1, y2 do loaded[key(x, y, 0)] = loaded[key(x, y, 0)] or makeSquare(x, y, 0) end
    end
end
U.gridSquare = function(x, y, z) return loaded[key(x, y, z or 0)] end
U.position = function(value) if value == nil then return nil end return value.x, value.y, value.z end
U.canSee = function(_, square) return square ~= nil and seen[key(square.x, square.y, square.z)] == true end
U.isClearActorSpawnSquare = function(square)
    return square ~= nil and not blocked[key(square.x, square.y, square.z)]
end
U.isSafeSpawnSquare = U.isClearActorSpawnSquare
U.idOf = function(value) return value and value.id end

local player = { x = 100.5, y = 100.5, z = 0 }
function player:isDead() return false end
function player:getPlayerNum() return 0 end
function getSpecificPlayer(index) if index == 0 then return player end end
local function moveTo(x, y) player.x, player.y = x, y end

local hours = 0
function getGameTime() return { getWorldAgeHours = function() return hours end } end
local clock = 1000
SC_TEST_CLOCK = clock
local function tick(ms)
    clock = clock + (ms or 0)
    SC_TEST_CLOCK = clock
end

SC.Config._setForTests("oddballsEnabled", true)
SC.Config._setForTests("oddballFirstEligibleDay", 0)

local reports = {}
SC.Diagnostics = { report = function(category, id, message, detail)
    reports[#reports + 1] = { category = category, id = id, message = message, detail = detail }
end }
local function lastReport(id)
    for index = #reports, 1, -1 do
        if reports[index].id == id then return reports[index] end
    end
end

-- Native spawn: one ticket a body; living actors count toward maxCompanions.
local actors, records, living, spawnFails = {}, {}, {}, 0
SC.Registry = {
    byId = function(actorId) return records[actorId] end,
    living = function() return living end,
}
local serial = 0
SC.Actor = {
    checkBridge = function() return true end,
    beginSpawn = function(square, profile)
        if spawnFails > 0 then
            spawnFails = spawnFails - 1
            return nil, "fixture_spawn_failed"
        end
        serial = serial + 1
        local actor = { id = "sc-placed-" .. serial, x = square.x + 0.5, y = square.y + 0.5, z = square.z }
        local record = { actor = actor, id = actor.id }
        records[actor.id] = record
        check(profile.initialize(actor, record) == true, "the body initializes")
        return { actor = actor }
    end,
    pollSpawn = function(ticket) return ticket.actor end,
}

-- Recorders for the home protection and the clear.
local protections, released = {}, {}
SC.PlaceProtection = {
    startHome = function(folk, owner, scope, value)
        protections[#protections + 1] = { folk = folk, owner = owner, scope = scope, house = value }
        return "home-handle-" .. #protections
    end,
    releaseHome = function(handle) released[#released + 1] = handle; return true end,
    protects = function() return false end,
}
local clears = {}
SC.PlaceClearing = {
    begin = function(area, viewer)
        local job = { area = area, viewer = viewer, done = false }
        clears[#clears + 1] = job
        return job
    end,
    finished = function(job) return job.done end,
}

-- Registration -----------------------------------------------------------------

local function placedRow(id, home, fields)
    local row = { id = id, name = "Placed " .. id, recruitment = true,
        identity = { forename = "Lowell", surname = "Embry", gender = "male" },
        archetype = "oddball_resident", kind = "resident", placed = home }
    for field, value in pairs(fields or {}) do row[field] = value end
    return row
end
local function refused(row, field)
    local okay, reason, detail = O.add(row, {})
    check(okay == false and reason == "folk_definition_invalid" and detail == field,
        "refused " .. row.id .. ": " .. tostring(reason) .. " / " .. tostring(detail))
    check(O.definition(row.id) == nil, "a refused placed Folk is not registered")
end
local homeA = { x = 203, y = 202, z = 0, radius = 12, protect = "room", clear = 10 }
refused(placedRow("home.x:rooms", homeA, { rooms = { kitchen = true } }), "placed")
refused(placedRow("home.x:outdoor", homeA, { outdoorSite = true }), "placed")
refused(placedRow("home.x:wide", { x = 1, y = 2, z = 0, radius = 31 }), "placed")
refused(placedRow("home.x:extra", { x = 1, y = 2, z = 0, radius = 3, height = 2 }), "placed")
refused(placedRow("home.x:scope", { x = 1, y = 2, z = 0, radius = 3, protect = "garden" }), "placed")
refused(placedRow("home.x:roamer", homeA, { kind = "roamer", archetype = "oddball_roamer" }), "kind")

local A, B, C, D = "home.a:lowell", "home.a:roy", "home.b:lowell", "home.a:later"
local R = "home.a:random"
local NEAR, FAR = "home.c:near", "home.c:far"
check(O.add(placedRow(A, homeA), {}) == true, "a placed Folk registers")
check(O.add(placedRow(B, { x = 400, y = 400, z = 0, radius = 5, protect = "building" }), {}) == true,
    "an outdoor placed Folk registers")
check(O.add(placedRow(C, { x = 602, y = 602, z = 0, radius = 30, protect = "building" }), {}) == true,
    "another add-on's Folk with the same local name registers apart")
check(O.add(placedRow(D, { x = 205, y = 204, z = 0, radius = 3 }, { firstEligibleWorldDay = 5 }), {}) == true,
    "a second placed Folk in the same house, from day 5")
check(O.add(placedRow(NEAR, { x = 720, y = 700, z = 0, radius = 4 }), {}) == true
    and O.add(placedRow(FAR, { x = 700, y = 700, z = 0, radius = 4 }), {}) == true, "two more placed Folk register")
local randomRow = { id = R, name = "Random", recruitment = true,
    identity = { forename = "June", surname = "Sample", gender = "female" },
    archetype = "oddball_resident", kind = "resident", rooms = { kitchen = true } }
check(O.add(randomRow, {}) == true, "a random Folk registers beside them")
check(O.seal() == true, "the registry seals")
local previewHomes = O.placedDefinitions(true)
local placedList = O.placedDefinitions()
check(#previewHomes == 6 and previewHomes ~= placedList, "a draft reservation check must not fill the Folk cache")
check(#placedList == 6 and O.placedDefinitions() == placedList, "six placed Folk, listed once")

-- The faction background pulse runs the placed phase once a cycle, just
-- before the random pool.
local factionOn, banditsOn = U.config("factionEnabled"), U.config("banditFactionEnabled")
SC.Config._setForTests("factionEnabled", false)
SC.Config._setForTests("banditFactionEnabled", false)
local realPlacedPulse, realOddballPulse, phaseCalls = P.pulse, O.pulse, {}
P.pulse = function(viewer, current) phaseCalls[#phaseCalls + 1] = { viewer = viewer, current = current } end
O.pulse = function() phaseCalls[#phaseCalls + 1] = "oddballs"; return true end
local cycled, cycleReason = F.pulse(player, clock)
P.pulse, O.pulse = realPlacedPulse, realOddballPulse
SC.Config._setForTests("factionEnabled", factionOn)
SC.Config._setForTests("banditFactionEnabled", banditsOn)
check(cycled == true and cycleReason == "faction_background_complete" and #phaseCalls == 2
    and type(phaseCalls[1]) == "table" and phaseCalls[1].viewer == player and phaseCalls[1].current == clock
    and phaseCalls[2] == "oddballs", "the background pulse runs placed Folk, then the random pool")

-- How often each home's house is read (the scan costs several ms live).
local houseLookups, realHouseAt = {}, F.placedHouseAt
F.placedHouseAt = function(square, home)
    local name = home.x .. ":" .. home.y
    houseLookups[name] = (houseLookups[name] or 0) + 1
    return realHouseAt(square, home)
end

-- Outside the random pool (H20).
check(ambientEligible(O.definition(A), 10, 0, 2) == false and ambientEligible(O.definition(R), 10, 0, 2) == true,
    "the random pool never offers a placed Folk; random Folk are unchanged")

-- Reserved homes: LF's own groups skip the building while A waits.
load(150, 150, 260, 260)
local inside = U.gridSquare(203, 202, 0)
local reservedHouse, reservedWhy = F.oddballHouseAt(inside, player, true)
check(reservedHouse == nil and reservedWhy == "house_reserved", "LF's own groups skip a waiting placed home")
check(P.reserves({ x1 = 200, y1 = 200, x2 = 206, y2 = 205 }) == true
    and P.reserves({ x1 = 300, y1 = 300, x2 = 306, y2 = 305 }) == false, "only the building holding the home")
loaded = {}

-- Activation -------------------------------------------------------------------

-- Out of range: nothing is tried or saved (H10: nothing before the first visit).
P.pulse(player, clock)
check(O.export().pending == nil and P.waitingReason(A) == nil and #reports == 0, "beyond 100 m nothing happens")
local before = O.export()
check(before.seeded[A] == nil and before.retired[A] == nil, "nothing is saved for a waiting placed Folk")

-- In range, unloaded (H04): bounded retries, one report per reason.
moveTo(150.5, 150.5)
P.pulse(player, clock)
check(P.waitingReason(A) == "home_unloaded" and #reports == 1 and lastReport(A).detail == "home_unloaded",
    "an unloaded home waits and says so once")
P.pulse(player, clock)
check(#reports == 1, "inside the cooldown the home is not tried again")
-- The home square loaded but not the whole house.
load(150, 150, 205, 205)
tick(2000)
P.pulse(player, clock)
check(P.waitingReason(A) == "home_unloaded" and #reports == 1, "a partly loaded house waits")
load(150, 150, 260, 260)

-- The player's camp, then a safehouse-free check.
SC.BaseLife = { active = function() return { core = { x = 203, y = 202, z = 0 }, radius = 10 } end }
tick(2000)
P.pulse(player, clock)
check(P.waitingReason(A) == "home_in_camp" and lastReport(A).detail == "home_in_camp", "a home in the camp waits")
SC.BaseLife = nil

-- A story blocks all LF arrivals. The player's own setting still vetoes
-- the add-on. With that setting back on the authored Folk may appear.
local scenarios = SC.Scenarios
SC.Scenarios = { blocks = function() return true end }
-- Strange Folk off: nothing activates.
SC.Config._setForTests("oddballsEnabled", false)
tick(20000)
local count = #reports
P.pulse(player, clock)
check(#reports == count and O.export().pending == nil and select(2, O.placedReady(A)) == "oddballs_disabled",
    "with Strange Folk off placed Folk stay away")
SC.Config._setForTests("oddballsEnabled", true)

-- The add-on disabled: its Folk is skipped.
P.bindOwnerCheck(function(owner) return owner ~= "home.a" end)
P.pulse(player, clock)
check(#reports == count, "a disabled add-on's Folk is not tried")
P.bindOwnerCheck(function() return true end)

-- The clear runs first and the Folk waits for it.
P.pulse(player, clock)
local lookupsAtClear = houseLookups["203:202"]
check(#clears == 1 and clears[1].area.x == 203 and clears[1].area.y == 202 and clears[1].area.radius == 10
    and P.waitingReason(A) == "clearing" and O.export().pending == nil, "one clear at the home, and the Folk waits")
tick(1000)
P.pulse(player, clock)
check(#clears == 1 and P.waitingReason(A) == "clearing", "an unfinished clear keeps the Folk waiting")
check(houseLookups["203:202"] == lookupsAtClear, "the house is not read again while the clear runs")
SC.BaseLife = { active = function() return { core = { x = 203, y = 202, z = 0 }, radius = 10 } end }
tick(1000)
P.pulse(player, clock)
check(P.waitingReason(A) == "home_in_camp", "a camp over the remembered house still stops the Folk")
SC.BaseLife = nil
tick(15000)
clears[1].done = true

-- Out of sight: the home square is in view and the next one is blocked; the
-- player stands inside the house (user, 2026-12-24).
moveTo(205.5, 204.5)
seen[key(203, 202, 0)] = true
blocked[key(203, 201, 0)] = true
tick(1000)
P.pulse(player, clock)
local pending = O.export().pending
local group = pending and F.group(pending.groupId)
check(group and group.oddball.id == A and #clears == 1, "the Folk appears with the player inside the house")
check(group.oddball.site.spawn.x == 202 and group.oddball.site.spawn.y == 202 and group.oddball.site.spawn.z == 0,
    "on the first clear square of the spiral the player cannot see")
check(group.house.id == "200:200:206:205" and group.house.anchor.x == 203 and group.house.anchor.y == 202
    and group.house.bounds.x2 == 206, "the house is the building at the home, anchored on the home square")
check(#protections == 1 and protections[1].folk == A and protections[1].owner == "home.a"
    and protections[1].scope == "room" and protections[1].house.id == "200:200:206:205"
    and protections[1].house.anchor.x == 203, "the home is protected before the group claims it")
check(unresolvedCount() == 0, "a placed Folk takes no share of oddballMaxActive")
check(O.placedHolding(A) == true, "a pending placed Folk holds its house")
check(lastReport(A).message == "placed Folk appeared", "the support report notes the appearance")
check(houseLookups["203:202"] == lookupsAtClear, "nor when the Folk appears")
seen, blocked = {}, {}

-- H11: a save during the first spawn keeps one pending Folk.
local midSave = SC.StableValue.copyStrict(O.export(), { maxDepth = 8, maxEntries = 4096 })
check(O.restore(midSave) == true and O.export().pending.groupId == group.id and O.placedHolding(A),
    "a save during the first spawn loads with the same pending Folk")

-- The one pending first spawn is shared: B waits while A spawns.
load(390, 390, 410, 410)
moveTo(395.5, 395.5)
tick(1000)
P.pulse(player, clock)
check(P.waitingReason(B) == "spawn_pending", "a second placed Folk waits for the first spawn")

-- A's body appears (H03): exactly one, and the timer is untouched.
check(pollSpawn(player) == true and pollSpawn(player) == true, "the queued Folk reaches its body")
local after = O.export()
check(after.pending == nil and type(after.seeded[A]) == "table" and after.seeded[A].groupId == group.id
    and group.oddball.spawned == true and group.members[1].actorId == "sc-placed-1",
    "the placed Folk is seeded with one body")
check(SC.Scenarios.blocks("strangeFolk") and ambientEligible(O.definition(R), 10, 0, 2),
    "the story veto permits both placed and random authored Folk")
SC.Scenarios = scenarios
check(after.lastSeedDay == nil, "a placed Folk never starts the encounter-days timer")
check(O.placedReady(A) == false and O.placedWaiting(A) == false,
    "once seeded it is never ready again and no longer reserves its house")
check(P.reserves({ x1 = 200, y1 = 200, x2 = 206, y2 = 205 }) == true and O.placedWaiting(D) == true,
    "the house stays reserved while D, who lives there too, still waits")
local claimedHouse, claimedWhy = F.oddballHouseAt(U.gridSquare(203, 202, 0), { x = 1, y = 1, z = 0 }, true)
check(claimedHouse == nil and claimedWhy == "house_reserved", "D's waiting home still turns LF's groups away")

-- The leash is the home radius (12), other Folk keep 20.
check(pursuitLeash(group) == 12, "a placed Folk chases as far as its radius")
check(pursuitLeash({ oddball = { id = R } }) == 20, "a random Folk keeps 20")

-- B: an outdoor home in the camp waits too.
SC.BaseLife = { active = function() return { core = { x = 401, y = 401, z = 0 }, radius = 4 } end }
tick(2000)
P.pulse(player, clock)
check(P.waitingReason(B) == "home_in_camp" and O.export().pending == nil, "an outdoor home in the camp waits")
SC.BaseLife = nil

-- B: the spawn search stays inside the radius (5): with every square within
-- it blocked there is no clear square, though squares just outside are clear.
for dy = -5, 5 do
    for dx = -5, 5 do
        if dx * dx + dy * dy <= 25 then blocked[key(400 + dx, 400 + dy, 0)] = true end
    end
end
tick(15000)
P.pulse(player, clock)
check(P.waitingReason(B) == "home_no_clear_square" and O.export().pending == nil,
    "the spawn search never looks past the radius")
blocked = {}
tick(30000)

-- B: an outdoor home is the square itself, and is never protected.
P.pulse(player, clock)
local groupB = F.group(O.export().pending.groupId)
check(groupB and groupB.oddball.id == B and groupB.house.id == "placed:400:400:0"
    and groupB.house.bounds.x1 == 400 and groupB.house.bounds.x2 == 400 and groupB.house.bounds.y2 == 400,
    "an outdoor home's territory is its square")
check(#protections == 1, "an outdoor home has nothing to protect")
check(groupB.oddball.site.spawn.x == 400 and groupB.oddball.site.spawn.y == 400, "it appears on the home square")
check(pollSpawn(player) == true and pollSpawn(player) == true and O.export().seeded[B] ~= nil, "B appears")
check(pursuitLeash(groupB) == 5, "B's leash is its radius 5")
check(unresolvedCount() == 0, "two placed Folk still take no share of the cap")

-- D (day 5, same house as A): first the day, then A's claim.
check(select(2, O.placedReady(D)) == "first_day_not_reached", "D waits for day 5")
hours = 5 * 24
moveTo(150.5, 150.5)
tick(20000)
local scansBeforeD = houseScans
P.pulse(player, clock)
check(P.waitingReason(D) == "home_claimed", "D's building is held by A's group")
check(houseScans == scansBeforeD, "and D's try never read the house")

-- H10/H12/H16: save and load; seeded Folk never return.
local saved = SC.StableValue.copyStrict(O.export(), { maxDepth = 8, maxEntries = 4096 })
check(O.restore(saved) == true, "the Folk ledger saves and loads")
check(O.export().lastSeedDay == nil, "a load does not start the encounter-days timer from placed Folk")
tick(60000)
P.pulse(player, clock)
local copies = 0
for _, entry in ipairs(F.list(false)) do
    if type(entry.oddball) == "table" and entry.oddball.id == A then copies = copies + 1 end
end
check(copies == 1 and O.placedReady(A) == false, "after a load the placed Folk is not created again")
check(O.placedWaiting(C) == true and O.export().seeded[C] == nil, "C is still waiting, with nothing saved")

-- H13: a placed Folk who joins no longer holds the house; a trial still does.
group.recruitment = { status = "trial" }
check(O.placedHolding(A) == true, "on trial the Folk still holds the house")
group.recruitment = { status = "joined" }
check(O.placedHolding(A) == false, "a Folk who joined no longer holds the house")
group.recruitment = nil
group.members[1].alive = false
check(O.placedHolding(A) == false, "a dead Folk no longer holds the house")
group.members[1].alive = true

-- C: capacity, then a failed native spawn (H23), then the spiral's limits.
load(560, 560, 650, 650)
moveTo(560.5, 560.5)
for index = 1, 16 do living[index] = {} end
tick(20000)
P.pulse(player, clock)
check(P.waitingReason(C) == "native_actor_capacity_reached" and #protections == 2 and released[1] == "home-handle-2",
    "at capacity C waits and its fresh protection is put back")
living = {}
spawnFails = 1
tick(10000)
P.pulse(player, clock)
local groupC = F.group(O.export().pending.groupId)
check(groupC and groupC.oddball.id == C and O.placedHolding(C) == true, "C's group forms")
pollSpawn(player)
pollSpawn(player)
check(O.export().pending == nil and O.export().seeded[C] == nil and O.placedReady(C) == true
    and O.placedHolding(C) == false, "a failed native spawn leaves C waiting, not seeded")
-- The next try waits 30 s, then 60 s after a second failure.
local failedAt = clock
tick(29999)
P.pulse(player, clock)
check(O.export().pending == nil and #clears == 1, "a failed spawn is not tried again within 30 s")
spawnFails = 1
tick(1)
P.pulse(player, clock)
check(O.export().pending ~= nil and clock - failedAt == 30000, "after 30 s C is tried again")
pollSpawn(player)
pollSpawn(player)
check(O.export().pending == nil and O.export().seeded[C] == nil, "and fails a second time")
failedAt = clock
tick(59999)
P.pulse(player, clock)
check(O.export().pending == nil, "a second failure waits 60 s")
tick(1)
-- Every square inside C's radius 30 blocked: the spiral looks 128 squares a
-- pass, then gives up for 30 s.
local total = 0
for dy = -30, 30 do
    for dx = -30, 30 do
        if dx * dx + dy * dy <= 900 then
            total = total + 1
            blocked[key(602 + dx, 602 + dy, 0)] = true
        end
    end
end
P.pulse(player, clock)
local passes = 1
while P.waitingReason(C) == "home_searching" and passes <= 40 do
    tick(15000)
    P.pulse(player, clock)
    passes = passes + 1
end
check(P.waitingReason(C) == "home_no_clear_square" and passes == math.ceil(total / 128),
    "the spiral checks " .. total .. " squares, 128 a pass, in " .. passes .. " passes")
blocked = {}
tick(10000)
P.pulse(player, clock)
check(P.waitingReason(C) == "home_no_clear_square" and O.export().pending == nil, "and waits 30 s before looking again")
tick(20000)
P.pulse(player, clock)
check(O.export().pending ~= nil and F.group(O.export().pending.groupId).oddball.id == C, "then C appears")
check(pollSpawn(player) == true and pollSpawn(player) == true and O.export().seeded[C] ~= nil, "C has its body")

local heldHouse, heldWhy = F.placedHouseAt(U.gridSquare(602, 602, 0), { x = 602, y = 602, z = 0 })
check(heldHouse == nil and heldWhy == "home_claimed", "after C appears its group holds the house")

-- Every refusal comes before the house scan: a protected house is refused
-- without reading it, a free one is read.
house(800, 800, 803, 803, "office")
load(795, 795, 808, 808)
local scansBeforeE = houseScans
local freeHouse = F.placedHouseAt(U.gridSquare(801, 801, 0), { x = 801, y = 801, z = 0 })
check(freeHouse ~= nil and houseScans > scansBeforeE, "a free house is read")
SC.PlaceProtection.protects = function(id) return freeHouse ~= nil and id == freeHouse.id end
scansBeforeE = houseScans
local _, protectedWhy = F.placedHouseAt(U.gridSquare(801, 801, 0), { x = 801, y = 801, z = 0 })
check(protectedWhy == "home_protected" and houseScans == scansBeforeE,
    "a protected house is refused without reading it (" .. tostring(protectedWhy) .. ")")
SC.PlaceProtection.protects = function() return false end
check(P.reserves({ x1 = 600, y1 = 600, x2 = 604, y2 = 604 }) == false, "and its house is no longer reserved")

-- H21: same local name, two add-ons, two Folk.
check(F.group(O.export().seeded[C].groupId) ~= F.group(O.export().seeded[A].groupId)
    and O.export().seeded[C].groupId ~= O.export().seeded[A].groupId, "home.a:lowell and home.b:lowell stay apart")

-- Nearest home first: one try a pass, the nearer of two homes in range.
moveTo(740.5, 700.5)
tick(60000)
P.pulse(player, clock)
check(P.waitingReason(NEAR) == "home_unloaded" and P.waitingReason(FAR) == nil, "the nearer home is tried first")
P.pulse(player, clock)
check(P.waitingReason(FAR) == "home_unloaded", "the farther one on the next pass")

-- A faction reset (a save section reset) forgets the session's tries too.
F.reset()
check(P.waitingReason(NEAR) == nil and P.waitingReason(FAR) == nil, "a faction reset forgets the placed tries")

-- The draft check and fixed placement must start from the very same
-- building, including an upstairs home, and count ground squares only.
local function groupSurvey()
    local x, y = 801, 801
    local ground = U.gridSquare(x, y, 0)
    local upstairs = makeSquare(x, y, 1)
    upstairs.getBuilding = ground.getBuilding
    loaded[key(x, y, 1)] = upstairs
    local point = { x = x, y = y, z = 1, radius = 1, clear = 2, protect = "building" }
    local groups, random, flag = SC.AddonGroups, ZombRand, IsoFlagType
    local counts = { #reports, #clears, #protections, serial }
    SC.AddonGroups = { manualReserves = function() return false end }
    ZombRand = function() error("the real site survey drew a random number") end
    IsoFlagType = { burntOut = "burnt" }
    local function preview(status, issue, available)
        local scans = houseScans
        local result = assert(P.checkGroupSite(point, "home.a", 4, player))
        check(result.status == status and result.requiredSquares == 4 and result.availableSquares == available
            and (result.issues[1] and result.issues[1].code or nil) == issue,
            "group site " .. tostring(issue) .. " with " .. tostring(available) .. " confirmed squares")
        check(scans == houseScans, "previews skip the real opening and stash scan")
    end
    -- Even a radius-one home can use the full four-square row.
    for xx = 800, 803 do
        for yy = 801, 803 do blocked[key(xx, yy)] = true end
    end
    local ready = assert(F.placedHouseholdAt(upstairs, point, "home.a", false, {}))
    check(#ready.interior == 4 and ready.anchor.z == 1 and ready.id == freeHouse.id,
        "placement sees four safe ground squares under this upper floor")
    preview("valid", nil, 4)
    local clear = U.isClearActorSpawnSquare
    U.isClearActorSpawnSquare = function(square)
        if square.x >= 802 then return false, "furniture_occupied" end
        return clear(square)
    end
    preview("invalid", "home_no_clear_square", 2)
    local sample = loaded[key(802, 800)]
    loaded[key(802, 800)] = nil
    local actual, why = F.placedHouseholdAt(upstairs, point, "home.a", false, {})
    check(actual == nil and why == "home_unloaded", "missing interior evidence prevents a complete survey")
    preview("unknown", "home_unloaded")
    loaded[key(802, 800)] = sample
    local readBuilding = sample.getBuilding
    sample.getBuilding = nil
    preview("unknown", "home_unloaded")
    sample.getBuilding = readBuilding
    U.isClearActorSpawnSquare = clear
    seen[key(802, 800)] = true
    preview("unknown", "home_waiting_unseen", 3)
    seen[key(802, 800)] = nil
    for xx = 800, 803 do blocked[key(xx, 800)] = true end
    preview("invalid", "home_no_clear_square", 0)
    blocked = {}
    upstairs.has = function(_, field) return field == "burnt" end
    preview("invalid", "home_burned")
    upstairs.has = nil
    SC.PlaceProtection.protects = function(id) return id == freeHouse.id end
    preview("invalid", "home_protected")
    SC.PlaceProtection.protects = function() return false end
    point.x, point.y, point.z = 795, 795, 0
    preview("invalid", "home_not_a_house")
    point.x, point.y, point.z = 792, 792, 0
    preview("unknown", "home_unloaded")
    -- A building that occupies only the upper floor is not a ground-floor
    -- building temporarily occupied by people.
    point.x, point.y, point.z = 796, 796, 1
    local attic = makeSquare(796, 796, 1)
    local upper = house(795, 795, 797, 797, "attic")
    attic.getBuilding = function() return upper.building end
    loaded[key(796, 796, 1)] = attic
    preview("invalid", "home_has_no_ground_floor", 0)
    check(#reports == counts[1] and #clears == counts[2] and #protections == counts[3] and serial == counts[4],
        "no attempts, reports, clears, protections or actors from a preview")
    SC.AddonGroups, ZombRand, IsoFlagType = groups, random, flag
end

groupSurvey()
SC_TEST_REPORT = "PLACED_FOLK_PASS checks=" .. checks
