-- SPDX-License-Identifier: MIT
-- Add-on bandit camps (0.27.470): SCAddonGroups with the real
-- factions (SCFactions), placed homes (SCPlacedSites), faction behaviour's
-- chase distance and patrol ring (SCFactionBehavior), captivity
-- (SCBanditCaptivity) and the people events (SCPeopleStrangers). The world
-- is a stand-in, as in the household harness. Covers placed and random
-- camps, LF's camp limit and what counts toward it, arms from gear and LF's
-- day rule, gear, chase distance and patrol, the add-on's people, capture,
-- joining, walking off, letting go, a household's departure, camps off, save
-- and load, and a missing add-on's camp dispersing.
local SC = LivingFellows
local G, U, F, P = SC.AddonGroups, SC.GameplayUtil, SC.Factions, SC.PlacedSites
local pollSpawn = SC_TEST_CAPTURED_LOCALS.SCFactions.pollSpawn
local pursuitLeash = SC_TEST_CAPTURED_LOCALS.SCFactionBehavior.pursuitLeash
local patrolPoints = SC_TEST_CAPTURED_LOCALS.SCFactionBehavior.patrolPoints
local checks = 0
local function check(value, message)
    checks = checks + 1
    assert(value, "camp check " .. tostring(checks) .. ": " .. message)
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
house(200, 200, 206, 205, "kitchen")
local loaded, seen, blocked = {}, {}, {}
local function makeSquare(x, y, z)
    local owner
    for _, entry in ipairs(houses) do
        if z == 0 and x >= entry.x1 and x <= entry.x2 and y >= entry.y1 and y <= entry.y2 then owner = entry end
    end
    local square = { x = x, y = y, z = z }
    function square:getBuilding() return owner and owner.building or nil end
    function square:getRoom() return owner and owner.room or nil end
    function square:getObjects() return {} end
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
U.canSee = function(_, target)
    return target ~= nil and seen[key(math.floor(target.x), math.floor(target.y), math.floor(target.z or 0))] == true
end
U.isClearActorSpawnSquare = function(square)
    return square ~= nil and not blocked[key(square.x, square.y, square.z)]
end
U.isSafeSpawnSquare = U.isClearActorSpawnSquare
U.isSquareFree = U.isClearActorSpawnSquare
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
local rollValue = 0
function ZombRand() return rollValue end

local reports = {}
SC.Diagnostics = { report = function(category, id, message, detail)
    reports[#reports + 1] = { category = category, id = id, message = message, detail = detail }
end }
local function lastReport(id)
    for index = #reports, 1, -1 do
        if reports[index].id == id then return reports[index] end
    end
end

-- Game data for the member checks and the camp's arms.
ItemType = { WEAPON = "weapon" }
Perks = { MAX = {}, None = {} }
function Perks.FromString() return Perks.MAX end
local itemKinds = { ["Base.Hammer"] = { weapon = true }, ["Base.Plank"] = {},
    ["Base.Pistol"] = { weapon = true, ranged = true, ammo = "Base.Bullets9mm" },
    ["Base.Shotgun"] = { weapon = true, ranged = true, ammo = "Base.ShotgunShells" } }
function getScriptManager()
    return { FindItem = function(_, name)
        local kind = itemKinds[name]
        if not kind then return nil end
        return { getFullName = function() return name end, getBodyLocation = function() return nil end,
            isItemType = function(_, category) return kind.weapon == true and category == ItemType.WEAPON end,
            isRanged = function() return kind.ranged == true end,
            getAmmoType = function() return kind.ammo and { getItemKey = function() return kind.ammo end } end }
    end }
end
SC.Background = { normalizeProfession = function() return nil end }

local generated = {}
SC.Spawn = { generateIdentity = function(options)
    generated[#generated + 1] = { gender = options.gender, surname = options.surname }
    local n = #generated
    if options.surname ~= nil and options.surname:sub(1, 5) ~= "Stock" then return nil end
    return { forename = "Gen" .. n, surname = options.surname or ("Stock" .. n), gender = options.gender or "male",
        outfit = "Generic" .. n, visualSeed = n }
end }

-- Native spawn: one ticket a body.
local records, living, inventories = {}, {}, {}
SC.Registry = {
    byId = function(actorId) return records[actorId] end,
    living = function() return living end,
    isValidId = function(id) return type(id) == "string" and id:sub(1, 3) == "sc-" end,
}
local serial, profiles = 0, {}
SC.Actor = {
    checkBridge = function() return true end,
    beginSpawn = function(square, profile)
        serial = serial + 1
        local id = "sc-camp-" .. serial
        local items, data = {}, {}
        inventories[id] = items
        local actor = { id = id, x = square.x + 0.5, y = square.y + 0.5, z = square.z }
        function actor:getInventory()
            return { AddItem = function(_, kind) items[#items + 1] = kind; return { kind = kind } end }
        end
        function actor:getModData() return data end
        local record = { actor = actor, id = id, recruited = false }
        records[id] = record
        profiles[id] = profile
        check(profile.initialize(actor, record) == true, "the body initializes")
        return { actor = actor }
    end,
    pollSpawn = function(ticket) return ticket.actor end,
    remove = function(actor) records[actor.id] = nil return true end,
}
SC.Persistence = {
    retirePendingFactionActor = function() return true end,
    noteStablePosition = function(record) return { x = record.actor.x } end,
}
-- Taking a prisoner: the command layer's membership change, as a stand-in.
local releasedPrisoners = {}
SC.Commands = { releaseBanditPrisoner = function(actor, factionId, role, facts)
    local record = records[actor.id]
    if not record or record.factionId ~= factionId or record.factionRole ~= role then return false, "stale" end
    record.factionId, record.factionRole, record.formerBandit = nil, nil, facts
    releasedPrisoners[#releasedPrisoners + 1] = actor.id
    return true, "bandit_prisoner_taken"
end }

local applied = {}
SC.PeopleSetup.apply = function(actor, setup, withItems)
    applied[actor.id] = { setup = setup, withItems = withItems }
    return true
end

local protections, clears, clearDone = {}, {}, false
SC.PlaceClearing = {
    begin = function(area) clears[#clears + 1] = area; return { area = area } end,
    finished = function() return clearDone end,
}
SC.PlaceProtection = {
    startHome = function(id, owner, scope, value)
        protections[#protections + 1] = { id = id, owner = owner, scope = scope, house = value }
        return "home-handle-" .. #protections
    end,
    releaseHome = function() return true end,
    protects = function() return false end,
}

local left, died = {}, {}
SC.Lifecycle.on("person.left", "camp-test", function(payload) left[#left + 1] = payload end)
SC.Lifecycle.on("person.died", "camp-test", function(payload) died[#died + 1] = payload end)
local strangers = SC.PeopleStrangers

local function inventoryText(id) return table.concat(inventories[id] or {}, ",") end
local function has(id, itemType)
    for _, kind in ipairs(inventories[id] or {}) do if kind == itemType then return true end end
    return false
end
local function spawnAll() for _ = 1, 16 do pollSpawn(player) end end

-- Registration ---------------------------------------------------------------

check(SC.Oddballs.seal() == true, "the Folk registry seals with no Folk")
local bind = G.binder(function(path) return "rule for " .. path end)
local function define(owner, definition)
    local entry, reason, path, rule = SC.GroupDefinition.copy(definition, owner, function(value) return value end)
    assert(entry, "definition " .. tostring(definition.name) .. ": " .. tostring(reason) .. " " .. tostring(path)
        .. " " .. tostring(rule))
    return bind({ id = owner }, entry)
end
local boss = { identity = { gender = "male", forename = "Dale", surname = "Pruitt" },
    weapon = { type = "Base.Pistol", loaded = false, ammo = 6 }, relationship = { trust = 5 } }
local knuckles = { identity = { gender = "female", forename = "June", surname = "Cobb" }, kit = { "Base.Hammer" } }
local P1, R1, R2, H1 = "kin.a:raiders", "kin.a:drifters", "kin.a:brawlers", "kin.b:homes"
check(define("kin.a", { name = "raiders", kind = "bandits", label = "The Rail Gang",
    members = { boss, knuckles, { identity = { gender = "male" } } },
    where = { at = { x = 203, y = 202, z = 0 }, radius = 10 }, protect = "room", clear = 6 }) == true,
    "a placed camp binds")
check(define("kin.a", { name = "drifters", kind = "bandits",
    members = { { identity = { gender = "male" } }, { identity = { gender = "female" } } }, lastDay = 40 }) == true,
    "a random camp with no gear binds")
-- Four people: more than LF's own camps ever have (a fourth is a resident).
check(define("kin.a", { name = "brawlers", kind = "bandits",
    members = { { identity = { gender = "male" }, kit = { "Base.Hammer" } }, { identity = { gender = "male" } },
        { identity = { gender = "female" } }, { identity = { gender = "male" } } },
    firstDay = 30 }) == true, "a later random camp of four with a hammer binds")
check(define("kin.b", { name = "homes", kind = "household",
    members = { { identity = { gender = "female" } }, { identity = { gender = "male" } } } }) == true,
    "a random household binds alongside")
check(G.template(P1).arms.tier == "armed" and G.template(P1).arms.firearmKind == "pistol"
    and G.template(R1).arms == nil and G.template(R2).arms.tier == "melee" and G.template(H1).arms == nil,
    "arms at bind: a pistol arms the placed camp, no gear leaves LF's rule, a hammer makes a melee camp")
check(U.config("banditFactionMaxCamps") == 3, "LF's camp limit defaults to three (user, 2026-12-25)")

-- Before anything appears ---------------------------------------------------

local status = G.status(P1)
check(status.kind == "bandits" and status.state == "waiting" and status.standing == "hostile"
    and status.discovered == false and #status.members == 3 and status.home.x == 203,
    "a waiting placed camp: bandits, hostile, three waiting, its home")
check(G.nextRandom(10, "bandits") == G.template(R1) and G.nextRandom(10, "household") == G.template(H1)
    and G.nextRandom(10) == G.template(H1), "the random pick goes by kind (household when none is named)")
check(P.reserves({ x1 = 200, y1 = 200, x2 = 206, y2 = 205 }) == true, "the placed camp's building is reserved")

-- Camps off: add-on camps stay away; households don't.
SC.Config.setBanditCampRate("none")
check(select(2, G.ready(G.template(P1))) == "bandits_disabled",
    "None also blocks an unspawned placed add-on camp")
SC.Config.setBanditCampRate("world")
SC.Config._setForTests("banditFactionEnabled", false)
check(select(2, G.ready(G.template(P1))) == "bandits_disabled" and G.nextRandom(10, "bandits") == nil
    and G.nextRandom(10, "household") == G.template(H1), "with camps off add-on camps stay away")
load(150, 150, 260, 260)
moveTo(190.5, 190.5)
P.pulse(player, clock)
check(#clears == 0 and G.status(P1).state == "waiting", "the placed pulse leaves a camp alone while off")
SC.Config._setForTests("banditFactionEnabled", true)

-- LF's own camp at the limit (set to one here) -------------------------------

SC.Config._setForTests("banditFactionMaxCamps", 1)
local ownHouse = { id = "3000:3000:3004:3004", bounds = { x1 = 3000, y1 = 3000, x2 = 3004, y2 = 3004, z = 0 },
    anchor = { x = 3002, y = 3002, z = 0 }, openings = {}, squareCount = 25,
    interior = { { x = 3001, y = 3001, z = 0 }, { x = 3002, y = 3001, z = 0 }, { x = 3003, y = 3001, z = 0 } } }
load(2990, 2990, 3014, 3014)
local searchStatus, nextHouse = "complete", ownHouse
F.pollHouseSearch = function()
    if searchStatus == "pending" then return "pending", nil, "house_searching", { job = true } end
    return "complete", nextHouse
end
-- A story may change while the search yields. Losing an add-on owner
-- must not silently switch to the LF camp while bandits are suspended.
local scenarios = SC.Scenarios
SC.Scenarios = { blocks = function(name) return name == "bandits" end }
hours, searchStatus = 8 * 24, "pending"
check(select(2, F.banditProductionPulse(player)) == "house_searching", "an authored camp can search")
G.bindOwnerCheck(function(owner) return owner ~= "kin.a" end)
searchStatus = "complete"
check(select(2, F.banditProductionPulse(player)) == "bandit_factions_disabled" and F.count("bandit_camp") == 0,
    "a suspended camp cannot fall back to LF when the owner disappears")
hours = 9 * 24
check(select(2, F.banditProductionPulse(player)) == "bandit_factions_disabled", "no new LF camp while suppressed")
SC.Scenarios.blocks = function(name) return name == "households" end
searchStatus = "pending"
check(select(2, F.banditProductionPulse(player)) == "house_searching", "the camp roll is still available today")
SC.Scenarios.blocks = function(name) return name == "bandits" end
check(select(2, F.banditProductionPulse(player)) == "bandit_factions_disabled" and F.count("bandit_camp") == 0,
    "the story veto stops a pending LF camp search")
SC.Scenarios = scenarios
searchStatus = "complete"
check(select(2, F.banditProductionPulse(player)) == "bandit_daily_roll_already_made",
    "resuming neither revives the abandoned camp search nor repeats the roll")
-- kin.a's camps are not ready (its add-on is off): the roll makes LF's own.
hours = 10 * 24
local made, why = F.banditProductionPulse(player)
local own = made and F.group(why)
check(own and own.archetype == "bandit_camp" and own.addon == nil, "the roll makes LF's own camp: " .. tostring(why))
G.bindOwnerCheck(function() return true end)
hours = 11 * 24
made, why = F.banditProductionPulse(player)
check(not made and why == "bandit_camp_cap_reached", "LF's camp is at the limit")

-- Keep the story's veto on through both placed and random authored camps.
SC.Scenarios = { blocks = function() return true end }
-- Placed ---------------------------------------------------------------------

-- The game's own alarm goes off for residents too, so a camp that says anything
-- about an alarm gets a quiet house before they arrive and again as they do.
local quieted, quietWas = 0, F.quietHome
F.quietHome = function() quieted = quieted + 1 end
G.template(P1).alarm = true
moveTo(190.5, 190.5)
seen[key(203, 202, 0)] = true
P.pulse(player, clock)
check(quieted == 1, "a camp with an alarm gets a quiet house first: " .. quieted)
check(#clears == 1 and clears[1].radius == 6 and P.waitingReason(P1) == "clearing", "the clear runs first")
clearDone = true
tick(1000)
P.pulse(player, clock)
local group
for _, entry in ipairs(F.list(false)) do
    if type(entry.addon) == "table" and entry.addon.id == P1 then group = entry end
end
check(quieted == 2, "and again when it appears: " .. quieted)
G.template(P1).alarm, F.quietHome = nil, quietWas
check(group ~= nil and lastReport(P1).message == "placed camp appeared",
    "the placed camp appears though LF's camp is at the limit (outside it)")
check(group.archetype == "bandit_camp" and group.name == "The Rail Gang" and group.standing == "Hostile"
    and group.permanentHostility == true and group.house.anchor.x == 203, "LF's bandit camp at its home, under its label")
check(group.members[1].role == "leader" and group.members[2].role == "watch" and group.members[3].role == "builder",
    "roles by order")
check(group.members[1].identity.forename == "Dale" and group.members[2].identity.surname == "Cobb"
    and group.members[3].identity.forename:sub(1, 3) == "Gen", "authored names; a nameless member gets a game name")
check(group.members[3].identity.surname ~= "Pruitt", "a camp shares no family surname")
check(group.bandit.threatTier == "armed" and group.bandit.armed == true and group.bandit.firearmKind == "pistol"
    and group.bandit.firearmMemberKey == nil, "armed by its own pistol; LF hands nobody a gun")
check(#protections == 1 and protections[1].scope == "room" and protections[1].owner == "kin.a", "the home is protected")
check(F.count("bandit_camp") == 1, "the placed camp does not count toward LF's limit")
own.lifecycle = "destroyed"
check(F.count("bandit_camp") == 0, "with LF's camp gone nothing counts, though the placed camp lives")
made, why = F.banditProductionPulse(player)
check(not made and why == "bandit_spawn_cooldown", "the roll is held by its cooldown, not the limit: " .. tostring(why))
SC.Config._setForTests("banditFactionMaxCamps", 3)

-- The bodies: own gear, or LF's camp gear without a gun.
spawnAll()
local ids = {}
for index, entry in ipairs(group.members) do ids[index] = entry.actorId end
check(ids[1] and ids[2] and ids[3], "three bodies")
check(#inventories[ids[1]] == 0 and applied[ids[1]].withItems == true and applied[ids[1]].setup.weapon.type == "Base.Pistol",
    "Dale's pistol replaces LF's gear")
check(#inventories[ids[2]] == 0 and applied[ids[2]].withItems == true, "June's hammer replaces LF's gear")
check(has(ids[3], "Base.WaterBottle") and not has(ids[3], "Base.Pistol") and not has(ids[3], "Base.DoubleBarrelShotgun"),
    "the third gets LF's camp gear and no gun: " .. inventoryText(ids[3]))
local order = profiles[ids[1]].state.order
check(order.movementMode == "jog" and order.combatDoctrine == "weapons_free" and order.combatStance == "aggressive",
    "they fight as LF's bandits")
check(profiles[ids[1]].state.personality.trust == 5, "the leader's starting trust waits for a join")
check(records[ids[1]].factionId == group.id, "they are the camp's")

-- Chase distance and patrol ring.
check(pursuitLeash(group) == 10, "a placed camp chases as far as its radius")
check(pursuitLeash(own) == U.config("banditFactionPursuitLeash") and pursuitLeash(own) == 24,
    "LF's own camp chases its 24 m")
local points = patrolPoints(group, {})
local inside = #points > 0
for _, point in ipairs(points) do
    local dx, dy = point.x - 203, point.y - 202
    if dx * dx + dy * dy > 10.75 * 10.75 then inside = false end
end
check(inside, "the patrol ring stays inside the radius (" .. #points .. " points)")

-- The add-on's people, never talked to.
check(strangers.source(records[ids[2]]) == "kin.a" and strangers.isFolk(records[ids[2]]) == true
    and strangers.isCampMember(records[ids[2]]) == true, "an unrecruited camp member is kin.a's, a camp member")
status = G.status(P1)
check(status.state == "active" and status.members[1].state == "active" and status.members[1].person == ids[1]
    and status.standing == "hostile", "status: active, hostile")
check(G.holding(P1) == true, "the camp holds its home")

-- Capture: June surrenders and is taken prisoner.
group.members[2].surrendered = true
check(F.takeBanditPrisoner(group.id, "member-2", { takenHour = hours }) == true and releasedPrisoners[1] == ids[2],
    "June is taken prisoner")
strangers.pulse()
check(#left == 1 and left[1].id == ids[2] and left[1].source == "kin.a" and left[1].reason == "captured",
    "person.left, reason captured")
check(strangers.source(records[ids[2]]) == nil and strangers.isCampMember(records[ids[2]]) == false,
    "a prisoner is no longer the add-on's person")
local june = G.status(P1).members[2]
check(june.state == "prisoner" and june.person == ids[2], "a prisoner reads prisoner, with the person")
-- She joins the player; later she is gone (died as a companion).
records[ids[2]].recruited = true
records[ids[2]].formerBandit = { takenHour = hours, joined = true }
strangers.recruited(records[ids[2]])
june = G.status(P1).members[2]
check(june.state == "recruited" and june.companion == ids[2], "once she joins she reads recruited")
check(G.notePrisonerJoined(ids[2]) == false and G.notePrisonerJoined(ids[1]) == false,
    "the join is written once, and only for a captured member")
records[ids[2]] = nil
check(G.status(P1).members[2].state == "recruited", "and stays recruited when she is gone later")

-- The third is captured and walks off after two days.
group.members[3].surrendered = true
check(F.takeBanditPrisoner(group.id, "member-3", { takenHour = hours }) == true, "the third is taken prisoner")
check(G.status(P1).members[3].state == "prisoner", "a prisoner")
records[ids[3]] = nil
check(G.status(P1).members[3].state == "left", "a prisoner who walked off reads left")

-- Dale dies: the camp is destroyed.
do
    local record = records[ids[1]]
    record.actor, records[ids[1]] = nil, nil
    strangers.noteDeath(record)
    F.memberDied(record)
end
strangers.pulse()
check(#died == 1 and died[1].id == ids[1] and died[1].source == "kin.a", "person.died for the add-on")
check(#left == 2 and left[2].reason == "captured", "the second capture also sent person.left")
status = G.status(P1)
check(status.members[1].state == "dead" and status.state == "dispersed" and group.lifecycle == "destroyed",
    "with nobody left the camp ends: " .. tostring(status.state) .. " " .. tostring(group.lifecycle))
check(G.holding(P1) == false, "and holds its home no longer")

-- Random ---------------------------------------------------------------------

local function campHouse(x)
    load(x - 10, x - 10, x + 20, x + 20)
    return { id = x .. ":" .. x .. ":" .. (x + 6) .. ":" .. (x + 5),
        bounds = { x1 = x, y1 = x, x2 = x + 6, y2 = x + 5, z = 0 },
        anchor = { x = x + 3, y = x + 2, z = 0 }, openings = {}, squareCount = 42,
        interior = { { x = x + 1, y = x + 1, z = 0 }, { x = x + 2, y = x + 1, z = 0 }, { x = x + 3, y = x + 1, z = 0 },
            { x = x + 4, y = x + 1, z = 0 } } }
end
moveTo(4950.5, 4950.5)
nextHouse = campHouse(5000)
do
    hours, searchStatus = 20 * 24, "pending"
    check(select(2, F.banditProductionPulse(player)) == "house_searching", "a bandit search is in progress")
    SC.Config._setForTests("banditFactionEnabled", nil)
    SC.Config.setBanditCampRate("none")
    searchStatus = "complete"
    check(select(2, F.banditProductionPulse(player)) == "bandit_factions_disabled",
        "turning off new camps stops the active search")
    check(G.nextRandom(21, "bandits") == nil, "None also blocks random add-on camps")
    SC.Config.setBanditCampRate("world")
    check(select(2, F.banditProductionPulse(player)) == "bandit_daily_roll_already_made",
        "setting World again does not revive the abandoned search or repeat the roll")
    SC.Config._setForTests("banditFactionEnabled", true)
end
-- Day 21: LF's day rule would make a mixed camp, armed by the roll.
hours = 21 * 24
searchStatus = "pending"
made, why = F.banditProductionPulse(player)
check(not made and why == "house_searching", "the house search yields")
searchStatus = "complete"
made, why = F.banditProductionPulse(player)
local drifters = made and F.group(why)
check(drifters and type(drifters.addon) == "table" and drifters.addon.id == R1 and #drifters.members == 2,
    "LF's roll makes the waiting add-on camp first, across the yield: " .. tostring(why))
check(drifters.bandit.threatTier == "mixed" and drifters.bandit.armed == true
    and drifters.bandit.firearmMemberKey == "member-1", "nobody brought gear: LF's day rule, LF's gun for the leader")
spawnAll()
local driftLead, driftTwo = drifters.members[1].actorId, drifters.members[2].actorId
check(driftLead and (has(driftLead, "Base.DoubleBarrelShotgun") or has(driftLead, "Base.Pistol"))
    and applied[driftLead].withItems == false, "the leader carries LF's gun: " .. inventoryText(driftLead))
check(pursuitLeash(drifters) == 24, "a random add-on camp chases LF's 24 m")
check(F.count("bandit_camp") == 1, "a random add-on camp counts toward the limit")

check(SC.Scenarios.blocks("bandits") and G.status(R1).state == "active",
    "the story veto still permits a random authored camp")
SC.Scenarios = scenarios
-- Let go: LF's story sends the second away.
local driftMember = drifters.members[2]
driftMember.banditLeaving, driftMember.hibernated, driftMember.snapshot = true, true, {}
local retireLeaving = SC_TEST_CAPTURED_LOCALS.SCFactions.retireLeavingBandit
check(retireLeaving(drifters, driftMember, player) == true, "the let-go bandit leaves")
strangers.pulse()
check(#left == 3 and left[3].id == driftTwo and left[3].reason == "departed", "person.left, reason departed")
check(G.status(R1).members[2].state == "left", "they read left")

-- Day 31: the melee camp (a hammer) is next, though the day rule says armed.
nextHouse = campHouse(6000)
moveTo(5950.5, 5950.5)
hours = 31 * 24
made, why = F.banditProductionPulse(player)
local brawlers = made and F.group(why)
check(brawlers and brawlers.addon.id == R2 and #brawlers.members == 4 and brawlers.members[4].role == "resident",
    "the later add-on camp of four comes on its day: " .. tostring(why))
check(brawlers.bandit.threatTier == "melee" and brawlers.bandit.armed == false and brawlers.bandit.firearmKind == nil,
    "a hammer in a kit makes a melee camp")
spawnAll()
local brawlOne, brawlTwo = brawlers.members[1].actorId, brawlers.members[2].actorId
check(brawlers.members[3].actorId and brawlers.members[4].actorId, "all four have bodies")
check(applied[brawlOne].withItems == true and #inventories[brawlOne] == 0, "the hammer's owner carries only the kit")
check(has(brawlTwo, "Base.WaterBottle") and not has(brawlTwo, "Base.Pistol")
    and not has(brawlTwo, "Base.DoubleBarrelShotgun"), "the other carries LF's camp gear, no gun")

-- A household's departure is the add-on's too ------------------------------------

nextHouse = campHouse(8000)
moveTo(7950.5, 7950.5)
hours = 32 * 24
made, why = F.productionPulse(player)
local homes = made and F.group(why)
check(homes and homes.addon.id == H1 and homes.archetype == "barricaded_household",
    "the household roll makes the add-on household: " .. tostring(why))
spawnAll()
local homeOne = homes.members[1].actorId
check(strangers.isCampMember(records[homeOne]) == false, "a household member is no camp member")
check(pursuitLeash(homes) == U.config("factionPursuitLeash"), "a random household chases LF's own distance")
F.finishHouseholdMemberDeparture(homes, homes.members[1], "household_resident_left")
strangers.pulse()
check(#left == 4 and left[4].id == homeOne and left[4].source == "kin.b" and left[4].reason == "departed",
    "a household member who moves on: person.left, reason departed")

-- Save and load ----------------------------------------------------------------

local savedFactions = SC.StableValue.copyStrict(F.export(), { maxDepth = 16, maxEntries = 131072 })
local savedLedger = SC.StableValue.copyStrict(G.export(), { maxDepth = 4, maxEntries = 64 })
local function factionsWith(change)
    local copy = SC.StableValue.copyStrict(savedFactions, { maxDepth = 16, maxEntries = 131072 })
    change(copy.groups[brawlers.id])
    return (F.restore(copy))
end
check(factionsWith(function(saved) saved.addon.extra = true end) == false
    and factionsWith(function(saved) saved.members[2].addonIndex = 1 end) == false,
    "a malformed camp mark or a member's wrong entry is refused")
local factionsLoaded, factionsWhy = F.restore(savedFactions)
check(G.restore(savedLedger) == true and factionsLoaded == true, "the camps load: " .. tostring(factionsWhy))
do
    local accepted, why = G.setStanding("kin.a", R2:sub(7), "trusted")
    check(accepted == false and why == "household_standing_unavailable" and F.group(brawlers.id).standing == "Hostile",
        "a story cannot change a bandit camp: " .. tostring(why))
end
check(F.group(brawlers.id).addon.id == R2 and G.status(R2).state == "active"
    and G.status(P1).members[2].state == "recruited", "after a load they read as before")

-- Missing add-on ---------------------------------------------------------------

local gone = F.group(brawlers.id)
gone.addon.id = "kin.z:gone"
check(G.isMissing(gone) == true, "a camp of an add-on not bound is missing")
check(G.leash(gone) == nil and pursuitLeash(gone) == 24, "a missing add-on's camp chases LF's own distance")
moveTo(5900.5, 5900.5)
G.pulseGroup(gone, player, clock)
tick(2000)
local done = G.pulseGroup(gone, player, clock)
check(done == true and gone.lifecycle == "dispersed", "unseen, it disperses")
strangers.pulse()
local missing = 0
for index = 5, #left do
    if left[index].reason == "addon_missing" and left[index].source == "kin.z" then missing = missing + 1 end
end
check(#left == 8 and missing == 4, "person.left for each of the four, addon_missing: " .. missing)
local afterLeaving = SC.StableValue.copyStrict(F.export(), { maxDepth = 16, maxEntries = 131072 })
local leftLoaded, leftWhy = F.restore(afterLeaving)
check(leftLoaded == true and F.group(gone.id).lifecycle == "dispersed", "a save after it left loads: " .. tostring(leftWhy))

SC_TEST_REPORT = "ADDON_CAMP_PASS checks=" .. checks
