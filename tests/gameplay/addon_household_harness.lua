-- SPDX-License-Identifier: MIT
-- API 1.0 add-on households: SCAddonGroups with the real factions
-- (SCFactions), placed homes (SCPlacedSites), people setup and the people
-- events (SCPeopleStrangers). The world is a stand-in: loaded squares, two
-- houses, squares in view or blocked, a native spawn ticket. Covers random
-- and placed creation, once per world, capacity, the days, households off,
-- roles, names, gear, status, invited visits, people events, save and load, and a missing
-- add-on's household leaving.
local SC = LivingFellows
local G, U, F, P = SC.AddonGroups, SC.GameplayUtil, SC.Factions, SC.PlacedSites
local pollSpawn = SC_TEST_CAPTURED_LOCALS.SCFactions.pollSpawn
local pursuitLeash = SC_TEST_CAPTURED_LOCALS.SCFactionBehavior.pursuitLeash
local checks = 0
local function check(value, message)
    checks = checks + 1
    assert(value, "household check " .. tostring(checks) .. ": " .. message)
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
house(400, 400, 404, 404, "bedroom")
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
local rolls, rollValue = 0, 0
function ZombRand() rolls = rolls + 1 return rollValue end

local reports = {}
SC.Diagnostics = { report = function(category, id, message, detail)
    reports[#reports + 1] = { category = category, id = id, message = message, detail = detail }
end }
local function lastReport(id)
    for index = #reports, 1, -1 do
        if reports[index].id == id then return reports[index] end
    end
end

-- Game data for the member checks (as lf.people.spawn reads it).
ItemType = { WEAPON = "weapon" }
Perks = { MAX = {}, None = {} }
function Perks.FromString(name)
    if name ~= "Carpentry" then return Perks.MAX end
    return { getId = function() return name end }
end
local itemKinds = { ["Base.Hammer"] = { weapon = true }, ["Base.Plank"] = {}, ["Base.Nails"] = {},
    ["Base.Pistol"] = { weapon = true, ranged = true } }
function getScriptManager()
    return { FindItem = function(_, name)
        local kind = itemKinds[name]
        if not kind then return nil end
        return { getFullName = function() return name end, getBodyLocation = function() return nil end,
            isItemType = function(_, category) return kind.weapon == true and category == ItemType.WEAPON end,
            isRanged = function() return kind.ranged == true end }
    end }
end
SC.Background = { normalizeProfession = function(value) return value == "carpenter" and value or nil end }

-- Stock names: one call a generated person. Like the game's generator, it
-- knows only its own surnames: asked for another, it gives nothing.
local generated = {}
SC.Spawn = { generateIdentity = function(options)
    generated[#generated + 1] = { gender = options.gender, surname = options.surname, roomGroup = options.roomGroup }
    local n = #generated
    if options.surname ~= nil and options.surname:sub(1, 5) ~= "Stock" then return nil end
    return { forename = "Gen" .. n, surname = options.surname or ("Stock" .. n), gender = options.gender or "male",
        outfit = "Generic" .. n, visualSeed = n }
end }

-- Native spawn: one ticket a body; living actors count toward maxCompanions.
local records, living, inventories = {}, {}, {}
SC.Registry = {
    byId = function(actorId) return records[actorId] end,
    living = function() return living end,
    isActive = function(actor, id) return records[id] and records[id].actor == actor and not actor.inactive end,
    isValidId = function(id) return type(id) == "string" and id:sub(1, 3) == "sc-" end,
}
local serial, profiles = 0, {}
SC.Actor = {
    checkBridge = function() return true end,
    beginSpawn = function(square, profile)
        serial = serial + 1
        local id = "sc-house-" .. serial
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
local pendingRetired, stableNoted = {}, {}
SC.Persistence = {
    retirePendingFactionActor = function(id, groupId)
        pendingRetired[#pendingRetired + 1] = id .. "@" .. groupId
        return true
    end,
    noteStablePosition = function(record) stableNoted[record.id] = true; return { x = record.actor.x } end,
}

-- The member setup itself is the people-setup group's; here: who gets it.
local applied = {}
SC.PeopleSetup.apply = function(actor, setup, withItems)
    applied[actor.id] = { setup = setup, withItems = withItems }
    return true
end

-- Recorders for the home protection and the clear.
local protections, released = {}, {}
local clears, clearDone = {}, false
SC.PlaceClearing = {
    begin = function(area) clears[#clears + 1] = area; return { area = area } end,
    finished = function() return clearDone end,
}
SC.PlaceProtection = {
    startHome = function(id, owner, scope, value)
        protections[#protections + 1] = { id = id, owner = owner, scope = scope, house = value }
        return "home-handle-" .. #protections
    end,
    releaseHome = function(handle) released[#released + 1] = handle; return true end,
    protects = function() return false end,
}

-- People events.
local left, died = {}, {}
SC.Lifecycle.on("person.left", "household-test", function(payload) left[#left + 1] = payload end)
SC.Lifecycle.on("person.died", "household-test", function(payload) died[#died + 1] = payload end)

-- Registration ---------------------------------------------------------------

check(SC.Oddballs.seal() == true, "the Folk registry seals with no Folk")
local spawnRule = function(path) return "rule for " .. path end
local bind = G.binder(spawnRule)
local function define(owner, definition)
    local entry, reason, path, rule = SC.GroupDefinition.copy(definition, owner, function(value) return value end)
    assert(entry, "definition " .. tostring(definition.name) .. ": " .. tostring(path) .. " " .. tostring(rule))
    return bind({ id = owner }, entry)
end

local roy = { identity = { gender = "male", forename = "Roy", surname = "Mattingly", personality = "brave",
    background = "carpenter" }, appearance = { outfit = "Farmer" },
    kit = { "Base.Hammer", "Base.Plank", "Base.Nails" }, skills = { Carpentry = 3 }, relationship = { trust = 20 } }
local beverly = { identity = { gender = "female", forename = "Beverly", surname = "Kirby" },
    weapon = { type = "Base.Pistol", loaded = false, ammo = 6 } }
local P1, R1, LATE, SHORT, FIELD = "kin.a:kirbys", "kin.a:drifters", "kin.a:late", "kin.b:short", "kin.b:field"
local lf = assert(SC.API.addon { id = "kin.a", name = "Kin", version = "1", api = "1.0" })
local other = assert(SC.API.addon { id = "kin.b", name = "Others", version = "1", api = "1.0" })
local function refused(handle, name, duration, expected, label)
    local accepted, why = handle.groups.invite(name, duration)
    check(accepted == false and why == expected, label .. " returned " .. tostring(accepted) .. " " .. tostring(why))
end
local unavailable = "household_invite_unavailable"
check(lf.groups.define({ name = "kirbys", kind = "household", label = "The Kirby Place",
    members = { roy, beverly, { identity = { gender = "female" } } },
    where = { at = { x = 203, y = 202, z = 0 }, radius = 10 }, protect = "building", clear = 6 }) == true,
    "a placed household registers")
for _, bad in ipairs({ { "household", "friendly" }, { "household", true }, { "bandits", "welcome" } }) do
    local accepted, _, path = lf.groups.define({ name = "wrong", kind = bad[1], visitors = bad[2], members = { beverly } })
    check(not accepted and path == "visitors", "visitors refuses " .. tostring(bad[2]) .. " for " .. bad[1])
end
do
    local accepted, _, path = lf.groups.define({ name = "wrong", kind = "household", alarm = "loud", members = { beverly } })
    check(not accepted and path == "alarm", "alarm is true or false")
end
check(lf.groups.define({ name = "raiders", kind = "bandits", spawn = "manual", members = { beverly } }),
    "a bandit camp registers")
SC.ApiHost.bindGroups(bind)
SC.State = { active = true }
refused(lf, "kirbys", 1, "api_unavailable", "an unsealed handle")
check(SC.ApiHost.seal() and lf.isActive() and other.isActive() and G.template(P1), "a placed household binds")
refused(lf, "kirbys", 1, unavailable, "an unformed household")
refused(lf, "raiders", 1, unavailable, "a bandit camp")
check(define("kin.a", { name = "drifters", kind = "household",
    members = { { identity = { gender = "male" } }, { identity = { gender = "female" }, kit = {} },
        { identity = { gender = "male" } }, { identity = { gender = "female" } } }, lastDay = 30 }) == true,
    "a random household of four binds")
check(define("kin.a", { name = "late", kind = "household", members = { { identity = { gender = "male" } } },
    firstDay = 50 }) == true, "a later random household binds")
check(define("kin.b", { name = "short", kind = "household", members = { { identity = { gender = "male" } } },
    firstDay = 1, lastDay = 3 }) == true, "a household with a short window binds")
local okay, reason, path, rule = define("kin.c", { name = "badkit", kind = "household",
    members = { { identity = { gender = "male" } }, { identity = { gender = "male" }, kit = { "Base.Gone" } } } })
check(okay == false and reason == "group_definition_invalid" and path == "members[2].kit[1]"
    and rule == "rule for kit[1]", "a member the game data refuses: the path and the API's rule")
check(G.template("kin.c:badkit") == nil, "and nothing binds")
check(define("kin.b", { name = "field", kind = "household", members = { { identity = { gender = "male" } } },
    where = { at = { x = 120, y = 120, z = 0 } } }) == true, "a placed household on open ground binds")
check(#G.placedTemplates() == 2 and G.placedTemplates()[1].id == P1 and G.placedTemplates()[2].id == FIELD,
    "two placed households, in order")

-- Before anything appears -----------------------------------------------------

local status = G.status(P1)
check(status.group == P1 and status.kind == "household" and status.state == "waiting" and status.discovered == false
    and status.standing == "wary" and #status.members == 3 and status.members[2].state == "waiting"
    and status.home.x == 203 and status.home.y == 202 and status.home.z == 0,
    "a waiting placed household: three waiting members and its home")
check(G.status(R1).state == "waiting" and G.status(R1).home == nil and #G.status(R1).members == 4,
    "a waiting random household has no home yet")
check(G.status("kin.a:nobody") == nil and G.status("kin.c:badkit") == nil, "unknown groups read nil")
check(G.export() == nil, "nothing is saved before a household appears")
hours = 4 * 24
check(G.status(SHORT).state == "retired" and select(2, G.ready(G.template(SHORT))) == "last_day_passed",
    "past its last day a household that never appeared is retired")
hours = 0
check(select(2, G.ready(G.template(SHORT))) == "first_day_not_reached", "before its first day it waits")

-- Reserved: LF's own groups skip the building of a waiting placed household.
check(P.reserves({ x1 = 200, y1 = 200, x2 = 206, y2 = 205 }) == true
    and P.reserves({ x1 = 400, y1 = 400, x2 = 404, y2 = 404 }) == false, "the placed household's building is reserved")

-- The story has suspended every LF population. The player's own veto
-- still blocks new arrivals, including an add-on's. Restoring the player's
-- setting allows authored arrivals while the story remains in force.
local scenarios = SC.Scenarios
SC.Scenarios = { blocks = function() return true end }
-- Households off: nobody comes.
SC.Config._setForTests("factionEnabled", false)
check(select(2, G.ready(G.template(P1))) == "households_disabled" and G.nextRandom(10) == nil,
    "with households off add-on households stay away")
load(150, 150, 260, 260)
moveTo(190.5, 190.5)
P.pulse(player, clock)
check(#reports == 0 and G.status(P1).state == "waiting", "the placed pulse leaves a household alone while off")
SC.Config._setForTests("factionEnabled", true)

-- A disabled add-on's households wait too.
G.bindOwnerCheck(function(owner) return owner ~= "kin.a" end)
check(select(2, G.ready(G.template(P1))) == "addon_disabled" and select(2, G.ready(G.template(R1))) == "addon_disabled",
    "a disabled add-on's households are not ready")
check(G.nextRandom(10) == nil, "and never the random pick (kin.b's window shut by day 10)")
G.bindOwnerCheck(function() return true end)

do
    local ledger = { version = 1, created = {} }
    for index = 1, 256 do
        ledger.created["retired.addon:home-" .. index] = { group = "retired-" .. index, day = 0 }
    end
    check(G.restore(ledger), "a full ledger from previously installed add-ons loads")
    local template = G.template(P1)
    local home = assert(F.placedHouseholdAt(U.gridSquare(203, 202, 0), template.placed))
    local spawns = { { x = 202, y = 202 }, { x = 203, y = 202 }, { x = 204, y = 202 } }
    local factionCount, generatedCount = #F.list(false), #generated
    local created, reason = F.createAddonGroup(home, template, spawns)
    check(not created and reason == "faction_save_limit_reached"
        and #F.list(false) == factionCount and #generated == generatedCount
        and G.status(P1).state == "waiting",
        "a full ledger refuses creation before a household can appear without a receipt")
    G.restore(nil)
end

-- Placed ---------------------------------------------------------------------

-- Not a building: a home on open ground waits, with one report.
moveTo(100.5, 100.5)
load(90, 90, 130, 130)
P.pulse(player, clock)
check(P.waitingReason(FIELD) == "home_not_a_house" and lastReport(FIELD).message == "placed household waiting"
    and lastReport(FIELD).detail == "home_not_a_house" and G.status(FIELD).state == "waiting",
    "a placed household needs a building")
moveTo(190.5, 190.5)
-- The player can see one ground-floor square.
seen[key(203, 202, 0)] = true
-- First the clear at the home; nobody appears until it is done. (The draw
-- that shares the family surname succeeds from here to the creation.)
rollValue = 50
P.pulse(player, clock)
check(#clears == 1 and clears[1].x == 203 and clears[1].y == 202 and clears[1].radius == 6
    and P.waitingReason(P1) == "clearing" and G.status(P1).state == "waiting" and #protections == 0,
    "the clear runs first, once")
tick(1000)
P.pulse(player, clock)
check(#clears == 1 and P.waitingReason(P1) == "clearing", "the household waits while the clear runs")
-- The house was read on the first pulse (once a session). The square nearest
-- the home after the one in view is blocked since: it must be skipped.
blocked[key(203, 203, 0)] = true
clearDone = true
-- No room for three more native actors: the protection just started is put
-- back at once and the household waits.
for index = 1, 16 do living[index] = {} end
tick(1000)
P.pulse(player, clock)
check(#protections == 1 and released[1] == "home-handle-1" and P.waitingReason(P1) == "native_actor_capacity_reached"
    and G.status(P1).state == "waiting", "a failed creation releases its home protection")
living = {}
tick(10000)
local generatedBefore = #generated
local givenSquares
local createHousehold = F.createAddonGroup
F.createAddonGroup = function(house, template, spawns)
    givenSquares = spawns
    return createHousehold(house, template, spawns)
end
P.pulse(player, clock)
F.createAddonGroup = createHousehold
rollValue = 0
local squareText, squaresClear = {}, givenSquares ~= nil and #givenSquares == 3
for _, point in ipairs(givenSquares or {}) do
    squareText[#squareText + 1] = point.x .. "," .. point.y
    if seen[key(point.x, point.y, 0)] or blocked[key(point.x, point.y, 0)] then squaresClear = false end
end
check(squaresClear, "the household is given three of the house's clear squares nobody can see, "
    .. "before the spawn checks them again: " .. table.concat(squareText, " "))
local group
for _, entry in ipairs(F.list(false)) do
    if type(entry.addon) == "table" and entry.addon.id == P1 then group = entry end
end
check(group ~= nil and lastReport(P1).message == "placed household appeared", "the placed household appears near its home")
check(group.archetype == "barricaded_household" and group.oddball == nil and group.name == "The Kirby Place"
    and group.house.id == "200:200:206:205" and group.house.anchor.x == 203 and group.house.anchor.y == 202,
    "an LF household in the building at its home, under its label")
check(#group.members == 3 and group.members[1].role == "leader" and group.members[2].role == "watch"
    and group.members[3].role == "builder", "roles by order: leader, watch, builder")
check(group.members[1].identity.forename == "Roy" and group.members[1].identity.surname == "Mattingly"
    and group.members[1].identity.outfit == "Farmer" and group.members[1].identity.gender == "male"
    and group.members[2].identity.forename == "Beverly" and group.members[2].identity.surname == "Kirby"
    and group.members[2].identity.gender == "female" and generated[1].gender == "male",
    "authored names, gender and outfit")
local roy3, bev3, third = group.members[1].identity, group.members[2].identity, group.members[3].identity
local asked = {}
for index = generatedBefore + 1, #generated do asked[#asked + 1] = tostring(generated[index].surname) end
check(bev3.surname == "Kirby" and third.gender == "female" and third.surname == "Mattingly"
    and third.forename:sub(1, 3) == "Gen" and bev3.outfit:sub(1, 7) == "Generic"
    and table.concat(asked, ",") == "nil,nil,Mattingly,nil",
    "an authored surname is never the family's; a nameless member gets a game name of her gender and the "
        .. "household's own family surname after a free draw: asked " .. table.concat(asked, ","))
check(group.members[1].addonIndex == 1 and group.members[3].addonIndex == 3, "each member remembers their entry")
for _, entry in ipairs(group.members) do
    check(entry.spawnQueued == true, "each member is queued to appear")
end
check(#protections == 2 and protections[2].id == P1 and protections[2].owner == "kin.a"
    and protections[2].scope == "building" and protections[2].house.id == "200:200:206:205" and #released == 1,
    "the home is protected before the household claims it")
check(G.status(P1).state == "active" and G.status(P1).members[1].state == "waiting", "active, people on their way")
check(select(2, G.ready(G.template(P1))) == "group_already_created" and G.export().created[P1].group == group.id,
    "once per world: the ledger holds the household")
check(P.reserves({ x1 = 200, y1 = 200, x2 = 206, y2 = 205 }) == false, "its building is no longer waiting")
check(F.authoredHouseBlocked(group.house, "kin.b") == "home_claimed", "another add-on's group holds the house")
check(F.authoredHouseBlocked(group.house, "kin.a") == nil, "the same add-on can also prepare its group's house")
do
    -- The household is formed, before any actor has loaded. A letter can invite the player.
    local getPlayerByIndex = getSpecificPlayer
    getSpecificPlayer = function() return nil end
    check(lf.groups.invite("kirbys", 1 / 60) == true and group.social.access.invitedUntilHour == hours + 1 / 60
        and SC.FactionContracts.hasAccess(group) and not group.social.access.safeRest,
        "a one-minute invitation works without a loaded player or residents")
    getSpecificPlayer = getPlayerByIndex
    hours = hours + 0.02
    check(not SC.FactionContracts.hasAccess(group, player), "the visit expires by world time")
end
do
    local previousBase, previousSafehouse = SC.BaseLife, SafeHouse
    SC.BaseLife = { active = function() return { core = { x = 207, y = 207 }, radius = 2 } end }
    check(F.authoredHouseBlocked(group.house, "kin.a") == "home_in_camp", "a camp overlapping the corner holds the house")
    SC.BaseLife = previousBase
    local safe = { getX = function() return 205 end, getY = function() return 204 end,
        getX2 = function() return 207 end, getY2 = function() return 207 end,
        containsLocation = function() return false end }
    SafeHouse = { getSafehouseList = function() return { safe } end }
    check(F.authoredHouseBlocked(group.house, "kin.a") == "home_safehouse", "a safehouse need only overlap the corner")
    SafeHouse = previousSafehouse
end

-- The bodies: kit or weapon replaces LF's role gear; nothing gets it.
for _ = 1, 6 do pollSpawn(player) end
local ids = {}
for index, entry in ipairs(group.members) do ids[index] = entry.actorId end
check(ids[1] and ids[2] and ids[3], "three bodies")
do
    local id, member, actor = ids[1], group.members[1], records[ids[1]].actor
    local who, record, index = G.resident("kin.a", id)
    check(who == group and record == records[id] and index == 1, "the original owner can reach this exact live member")
    check(not G.resident("kin.b", id) and not G.residentDialogue(id), "a foreign owner and a member without a talk")
    local function missing(row, field, value)
        local prior = row[field]
        row[field] = value
        check(not G.resident("kin.a", id), "a resident is refused with changed " .. field)
        row[field] = prior
    end
    missing(record, "recruited", true)
    missing(actor, "inactive", true)
    missing(record, "runtime", { removalPending = true })
    missing(group.addon, "id", R1)
    missing(group, "archetype", "bandit_camp")
    missing(group, "lifecycle", "hostile")
    missing(member, "addonIndex", 2)
    missing(member, "actorId", ids[2])
    missing(member, "alive", false)
    missing(member, "departed", true)
    missing(member, "away", "recruitment_trial")
    missing(member, "hibernated", true)
    check(G.resident("kin.a", id) == group, "restoring the membership restores access")
end
for index = 1, 3 do
    local record = records[ids[index]]
    check(not seen[key(math.floor(record.actor.x), math.floor(record.actor.y), 0)]
        and not blocked[key(math.floor(record.actor.x), math.floor(record.actor.y), 0)],
        "member " .. index .. " appears on a clear square the player cannot see")
end
check(#inventories[ids[1]] == 0 and applied[ids[1]].withItems == true and applied[ids[1]].setup.kit[1] == "Base.Hammer",
    "Roy's kit replaces LF's gear")
check(#inventories[ids[2]] == 0 and applied[ids[2]].withItems == true and applied[ids[2]].setup.weapon.type == "Base.Pistol",
    "Beverly's weapon replaces LF's gear")
local gear = table.concat(inventories[ids[3]], ",")
check(gear:find("Base.Hammer", 1, true) and gear:find("Base.Plank", 1, true) and applied[ids[3]].withItems == false,
    "a member with neither gets LF's builder gear: " .. gear)
check(profiles[ids[1]].background.profession == "carpenter" and profiles[ids[1]].state.personality.trust == 20
    and profiles[ids[1]].state.personality.profile.archetype == "brave", "Roy's background, personality and trust")
check(profiles[ids[3]].background == nil and profiles[ids[3]].state.personality == nil, "the third has LF's defaults")
check(records[ids[1]].factionId == group.id and records[ids[1]].factionRole == "leader", "they are the household's")
check(stableNoted[ids[1]] and stableNoted[ids[2]] and stableNoted[ids[3]],
    "each body's square is recorded as it is admitted (it may unload before the first health pulse)")
status = G.status(P1)
check(status.state == "active" and status.members[1].state == "active" and status.members[1].person == ids[1]
    and status.home.x == 203, "status: active members with their person IDs")

-- They are the add-on's people.
local strangers = SC.PeopleStrangers
check(strangers.source(records[ids[2]]) == "kin.a" and strangers.isFolk(records[ids[2]]) == true,
    "an unrecruited member is kin.a's person")
check(G.holding(P1) == true and G.holding("kin.a:nobody") == nil, "the household holds its home")
-- where.radius is how far they chase from home (0.27.470; 0.27.469 ignored it).
check(pursuitLeash(group) == 10 and G.leash(group) == 10, "a placed household chases as far as its radius")

-- The invitation uses ordinary faction access, including warnings and revocation.
do
    local contracts, access = SC.FactionContracts, group.social.access
    local originalLimit = SC.Config._setForTests("factionGuestAccessHours", 2.5)
    local before, deadline, memories = access.state, access.invitedUntilHour, #group.social.memories
    refused(other, "kirbys", 1, "group_not_found", "another add-on")
    refused(other, P1, 1, "group_not_found", "a qualified foreign name")
    refused(lf, "nobody", 1, "group_not_found", "a missing household")
    refused(lf, {}, 1, "group_not_found", "a malformed name")
    refused(lf, "kirbys", nil, "invite_hours_invalid", "a missing duration")
    for _, value in ipairs({ -1, 0, 1 / 61, 2.501, 0 / 0, math.huge, -math.huge, "1", true, {} }) do
        refused(lf, "kirbys", value, "invite_hours_invalid", "invalid hours " .. tostring(value))
    end
    SC.State.active = false
    refused(lf, "kirbys", 1, "api_unavailable", "an inactive service")
    SC.State.active = true
    G.bindOwnerCheck(function(owner) return owner ~= "kin.a" end)
    refused(lf, "kirbys", 1, "api_unavailable", "a disabled owner")
    G.bindOwnerCheck(function() return true end)
    SC.FactionContracts = nil
    refused(lf, "kirbys", 1, "api_unavailable", "missing faction contracts")
    SC.FactionContracts = contracts
    local time, age = getGameTime, hours
    getGameTime = nil
    refused(lf, "kirbys", 1, "api_unavailable", "no world clock")
    getGameTime = time
    for _, value in ipairs({ -1, 0 / 0, math.huge, 1e20 }) do
        hours = value
        refused(lf, "kirbys", 1, "api_unavailable", "invalid world clock " .. tostring(value))
    end
    hours = age
    local function blockedVisit(row, field, value)
        local prior = row[field]
        row[field] = value
        refused(lf, "kirbys", 1, unavailable, "a household with " .. field .. "=" .. tostring(value))
        row[field] = prior
    end
    blockedVisit(group.addon, "id", R1)
    blockedVisit(group, "archetype", "bandit_camp")
    blockedVisit(group, "lifecycle", "departed")
    blockedVisit(group, "lifecycle", "hostile")
    blockedVisit(group, "standing", "Hostile")
    blockedVisit(group, "permanentHostility", true)
    access.state, access.objectorMemberKey = "contested", group.members[2].key
    refused(lf, "kirbys", 1, unavailable, "an unresolved objection")
    check(access.state == "contested" and access.objectorMemberKey == group.members[2].key,
        "the objection remains unresolved")
    access.state, access.objectorMemberKey = before, nil
    local aiming = true
    function player:isAiming() return aiming end
    refused(lf, "kirbys", 1, unavailable, "aiming at the household")
    aiming = false
    check(access.state == before and access.invitedUntilHour == deadline and #group.social.memories == memories,
        "refused invitations leave access and memories alone")
    local actor = records[ids[1]].actor
    moveTo(202.5, 202.5)
    check(SC.FactionBehavior.intentFor(actor, player, {}) and group.trespassStartedAt,
        "ordinary entry without an invitation starts the trespass clock")
    moveTo(100.5, 100.5)
    local standing, reputation = lf.groups.get("kirbys").standing, group.reputation
    check(lf.groups.invite("kirbys", 2.5) == true and access.invitedUntilHour == hours + 2.5,
        "a remote invitation reaches the configured maximum")
    memories = #group.social.memories
    check(lf.groups.invite("kirbys", 1) == true and access.invitedUntilHour == hours + 2.5
        and #group.social.memories == memories, "a shorter repeat neither shortens access nor duplicates the invitation")
    moveTo(202.5, 202.5)
    tick(13000)
    SC.FactionBehavior.intentFor(actor, player, {})
    check(not group.trespassStartedAt and not group.trespassRecordedAt and standing == "wary"
        and lf.groups.get("kirbys").standing == standing and group.reputation == reputation,
        "an invited visit clears trespass without changing standing")
    check(select(2, contracts.safeRestStatus(group, player)) == "safe_rest_not_granted",
        "a visitor cannot rest on an invitation alone")
    -- The household's own manner, without an invitation.
    local template = SC.AddonGroups.template(group.addon.id)
    local until0, state0 = access.invitedUntilHour, access.state
    access.invitedUntilHour, access.state = 0, "threshold"
    for _, manner in ipairs({ "welcome", "ignore" }) do
        template.visitors, group.warningLevel = manner, nil
        for _ = 1, 3 do
            tick(13000)
            SC.FactionBehavior.intentFor(actor, player, {})
        end
        check(not group.trespassStartedAt and not group.warningLevel and group.standing == "Wary"
            and not contracts.hasAccess(group, player), manner .. " lets the player in without guest rights")
        check((group.life.representative.requested == true) == false, manner .. " sends nobody to the door indoors")
    end
    template.visitors = nil
    SC.FactionBehavior.intentFor(actor, player, {})
    check(group.trespassStartedAt and group.warningLevel == 2, "without the field the household warns")
    group.trespassStartedAt, group.warningLevel = nil, nil
    access.invitedUntilHour, access.state = until0, state0
    -- A day at home: people keep apart, move on, and stay in a chair they took.
    do
        local saved = { nav = SC.Navigation, native = SC.NativeActions, downtime = SC.Downtime, move = U.move,
            stop = U.stop, roll = ZombRand,
            topology = SC.Topology, edge = U.edgeBlocked }
        local dice, moves, sitting, wants = 0, {}, {}, 0
        function ZombRand(limit) dice = dice + 7 return dice % limit end
        SC.Navigation = { request = function(who, square)
            wants = wants + 1
            who.x, who.y, who.z = square.x + 0.5, square.y + 0.5, square.z
            return true, "moving"
        end }
        -- A locked back room behind x = 205, and a plain wall to the outside.
        local function wall(from, to)
            return (from.x >= 205) ~= (to.x >= 205) or (from:getRoom() == nil) ~= (to:getRoom() == nil)
        end
        SC.Topology = { squareHasStairs = function() return false end, objectBarricaded = function() return false end,
            objectLocked = function() return true end, doorOpensFromInside = function() return false end,
            barrierBetween = function() return {} end }
        U.edgeBlocked = wall
        for _, square in pairs(loaded) do square.isDoorTo = function(self, to) return wall(self, to) end end
        SC.NativeActions = { furnitureStatus = function(who) return sitting[who] and "entered" or "none" end }
        SC.Downtime = { hasChair = function(square) return square.y == 204 and square.x < 205 end,
            freeChair = function(_, square, taken)
                local chair = "chair-" .. square.x
                if not taken[chair] then return chair, square end
            end }
        U.stop = function() return true end
        U.move = function(who, _, intent)
            moves[#moves + 1] = intent
            if intent.action == "sit" then sitting[who] = intent.object end
            return true
        end
        local home = {}
        for _, id in ipairs(ids) do
            local record = records[id]
            if record and record.actor then home[#home + 1] = record.actor end
        end
        check(#home >= 2, "two residents are home")
        for index, who in ipairs(home) do who.x, who.y, who.z = 200.5 + index, 201.5, 0 end
        local function live(phase, rounds)
            for _, member in ipairs(group.members) do
                group.life.routines[member.key] = { phase = phase, target = group.house.interior[1] }
            end
            for _ = 1, rounds do
                for _, who in ipairs(home) do
                    SC.FactionLife.updateActor(who, player, nil, { mode = "life_routine" }, group)
                    check(who.x < 205 and who.x > 200, "nobody sets out for the locked room or the street")
                end
            end
        end
        live("organize", 3)
        for left = 1, #home do
            for right = left + 1, #home do
                check(U.distance(home[left], home[right]) >= 1.4, "residents keep apart")
            end
        end
        check(SC.FactionLife.patrolSquare(home[1], group).x < 205, "a guard stays on this side too")
        local before, first = wants, home[1].x .. ":" .. home[1].y
        live("organize", 3)
        check(wants == before, "they stay at their spot for a while")
        local moved = false
        for _ = 1, 4 do
            tick(80000)
            live("organize", 2)
            moved = moved or first ~= home[1].x .. ":" .. home[1].y
        end
        check(wants > before and moved, "then they move on")
        live("meal", 3)
        tick(20000)
        live("meal", 1)
        check(sitting[home[1]] and sitting[home[2]] and sitting[home[1]] ~= sitting[home[2]],
            "each eats in a chair of their own")
        local ate = false
        for _, intent in ipairs(moves) do ate = ate or intent.action == "ambient_eat" and intent.seated == true end
        check(ate, "and eats without getting up")
        local chair = sitting[home[1]]
        sitting[home[1]] = nil
        live("meal", 3)
        check(sitting[home[1]] == chair, "after a break they take the same chair again")
        -- Boarding up: a window behind the locked door is given up, the other
        -- one gets done, and the day goes on in between and at meals.
        do
            local jobs, lifecycle = group.jobs, group.lifecycle
            local function window(x)
                local pane = { x = x, y = 203, z = 0 }
                function pane:getSquare() return loaded[key(x, 203, 0)] end
                loaded[key(x, 203, 0)].getObjects = function() return { pane } end
                return { id = "job:" .. x, kind = "barricade", targetPlanks = 1, status = "open", attempts = 0,
                    target = { kind = "window", x = x, y = 203, z = 0, objectIndex = 0 } }
            end
            local locked, near = window(206), window(202)
            group.jobs, group.lifecycle = { locked, near }, "fortifying"
            moveTo(190.5, 190.5)
            local boarded = false
            U.move = function(_, _, intent) boarded = boarded or intent.action == "barricade" return true end
            -- What the day calls for comes from the clock, so fix the phase here.
            local lifeIntent, phase = SC.FactionLife.intentFor, "meal"
            SC.FactionLife.intentFor = function() return { priority = 24, mode = "life_routine", routine = { phase = phase } } end
            local function mode() return SC.FactionBehavior.intentFor(home[1], player, {}).mode end
            check(mode() == "life_routine", "a meal comes before boarding up")
            phase = "organize"
            check(mode() == "fortify", "then the windows")
            local tries = 0
            for _ = 1, 30 do
                if locked.status == "cancelled" then break end
                SC.FactionBehavior.update(home[1], player, nil, { mode = "fortify" })
                check(home[1].x < 205, "nobody walks to the locked window")
                near.status = "completed"
                tries = tries + 1
            end
            check(locked.status == "cancelled" and tries == 1, "the locked window is dropped at the first check")
            check(mode() == "life_routine" and group.lifecycle == "settled", "and the house is settled")
            near.status, near.targetPlanks, group.lifecycle = "open", 4, "fortifying"
            -- The planks come out of the house as a window needs them.
            local stashWas, asked = SC.HouseholdStash, {}
            SC.HouseholdStash = { balanceBoards = function(where, member, actor, wanted)
                asked[#asked + 1] = { where, member, actor, wanted }
            end }
            for _ = 1, 6 do SC.FactionBehavior.update(home[1], player, nil, { mode = "fortify" }) end
            check(boarded, "a window within reach is boarded up")
            check(asked[1] and asked[1][1] == group and asked[1][2] == group.members[1] and asked[1][3] == home[1]
                and asked[1][4] == 4, "with the planks it needs from the house")
            -- And go back into it when they appear, or load from an older save.
            local member, persistence = { key = "member-9", role = "watch", identity = {} }, SC.Persistence.initializeRestoredActor
            local own = { id = "faction-boards", archetype = "barricaded_household", members = { member } }
            local body, loads = { getInventory = home[1].getInventory, getModData = function() return {} end }, true
            SC.Persistence.initializeRestoredActor = function() return loads, "why" end
            asked = {}
            F._profileForTests(own, member).initialize(body, {})
            check(#asked == 1 and asked[1][2] == member and asked[1][3] == body, "somebody new puts theirs away")
            local old = { identity = {} }
            check(F._profileForTests(own, member, old).initialize(body, {}) == true and #asked == 2, "so does somebody from an older save")
            loads = false
            local okay, why = F._profileForTests(own, member, old).initialize(body, {})
            check(okay == false and why == "why" and #asked == 2, "a failed load is still a failed load")
            SC.Persistence.initializeRestoredActor, SC.HouseholdStash = persistence, stashWas
            -- Boards on the sill push the window one place along.
            local pane = loaded[key(202, 203, 0)].getObjects()[1]
            local boards, target = { barricade = true }, nil
            local isKind = instanceof
            instanceof = function(value, class) return class == "IsoBarricade" and value == boards
                or class == "IsoWindow" and value == pane end
            loaded[key(202, 203, 0)].getObjects = function() return { boards, pane } end
            U.move = function(_, _, intent) target = intent.object or target return false, "companion needs a hammer" end
            near.status, locked.status = "open", "open"
            SC.FactionBehavior.reset(home[1])
            home[1].x, home[1].y = 202.5, 203.5
            for _ = 1, 4 do SC.FactionBehavior.update(home[1], player, nil, { mode = "fortify" }) end
            check(target == pane, "the window is found behind its boards")
            check(near.status == "blocked" and locked.status ~= "open" and mode() == "life_routine",
                "without a hammer they get on with the day")
            instanceof = isKind
            SC.FactionLife.intentFor = lifeIntent
            group.jobs, group.lifecycle = jobs, lifecycle
            moveTo(202.5, 202.5)
        end
        SC.Navigation, SC.NativeActions, SC.Downtime = saved.nav, saved.native, saved.downtime
        U.move, U.stop, ZombRand = saved.move, saved.stop, saved.roll
        SC.Topology, U.edgeBlocked = saved.topology, saved.edge
        SC.FactionLife.reset(home[1])
        SC.FactionLife.reset(home[2])
    end
    aiming = true
    SC.FactionBehavior.intentFor(actor, player, {})
    check(access.reason == "aim" and not contracts.hasAccess(group, player) and group.reputation < reputation,
        "aiming indoors revokes the invitation and counts as an offense")
    -- One aim, seen by everyone in the room, on every decision they make.
    local function aims()
        local count = 0
        for _, offense in ipairs(group.offenses) do if offense.kind == "aim" then count = count + 1 end end
        return count
    end
    local function everyoneLooks(ms)
        if ms > 0 then tick(ms) end
        for _ = 1, 3 do
            for _, id in ipairs(ids) do SC.FactionBehavior.intentFor(records[id].actor, player, {}) end
        end
    end
    template.visitors = "welcome"
    everyoneLooks(0)
    check(#ids > 1 and aims() == 1 and group.standing == "Wary", "one aim is one offense, however many people see it")
    everyoneLooks(4900)
    check(aims() == 1, "there is time to lower the weapon")
    for _ = 1, 4 do
        aiming = false
        everyoneLooks(200)
        aiming = true
        everyoneLooks(200)
    end
    check(aims() == 1 and group.standing == "Wary", "short presses of the aim button do not add up")
    everyoneLooks(5000)
    check(aims() == 2 and group.standing == "Hostile", "a weapon kept on them for five seconds more does")
    -- Bare hands, a tool that is no weapon, and a weapon.
    F.forceStanding(group.id, "Wary")
    for index = #group.offenses, 1, -1 do table.remove(group.offenses, index) end
    aiming = false
    everyoneLooks(200)
    aiming = true
    local held
    local isA = instanceof
    instanceof = function(value, class)
        if value ~= nil and value == held then return class == held.class end
        return isA and isA(value, class) or false
    end
    function player:getPrimaryHandItem() return held end
    everyoneLooks(6000)
    everyoneLooks(6000)
    held = { class = "DrainableComboItem" }
    everyoneLooks(6000)
    check(aims() == 0 and group.standing == "Wary", "aiming without a weapon threatens nobody")
    held = { class = "HandWeapon" }
    everyoneLooks(200)
    check(aims() == 1, "raising a weapon does")
    instanceof, player.getPrimaryHandItem, template.visitors = isA, nil, nil
    -- Their own burglar alarm is off, also for a player who gets there first.
    local worldWas, armed, asked = getWorld, true, {}
    local house = { isAlarmed = function() return armed end, setAlarmed = function(_, on) armed = on end }
    getWorld = function() return { getMetaGrid = function() return { getBuildingAt = function(_, x, y, z)
        asked[#asked + 1] = x .. "," .. y .. "," .. z
        return house
    end } end } end
    check(F.quietHome({ x = 202, y = 203, z = 0 }) == true and armed == false and asked[1] == "202,203,0",
        "a family's home has its alarm switched off")
    check(F.quietHome({ x = 202, y = 203, z = 0 }) == false, "a quiet home is left alone")
    house = nil
    check(F.quietHome({ x = 1, y = 1, z = 0 }) == false, "no building there is no error")
    getWorld = worldWas
    -- Empty hands, no invitation, and staying after the last warning.
    aiming = false
    F.forceStanding(group.id, "Wary")
    group.trespassStartedAt, group.trespassRecorded = nil, nil
    everyoneLooks(0)
    everyoneLooks(5100)
    check(group.standing == "Wary" and group.trespassRecorded == true, "the last warning comes first")
    everyoneLooks(7100)
    check(group.standing == "Hostile" and G.status(P1).hostileCause == "trespass",
        "staying turns them, and the cause is trespass: " .. tostring(G.status(P1).hostileCause))
    player.isAiming = nil
    F.forceStanding(group.id, "Wary")
    SC.Config._setForTests("factionGuestAccessHours", originalLimit)
    moveTo(190.5, 190.5)
end

-- A death: person.died, the member reads dead.
-- The registry has let go of the body and the record by now.
do
    local record = records[ids[3]]
    record.actor, records[ids[3]] = nil, nil
    strangers.noteDeath(record)
    F.memberDied(record)
end
strangers.pulse()
check(#died == 1 and died[1].id == ids[3] and died[1].source == "kin.a", "person.died for the add-on")
check(G.status(P1).members[3].state == "dead", "a dead member reads dead")

-- Recruited: the member becomes a companion, no longer the add-on's person.
group.members[2].away = "recruitment_trial"
check(F.completeMemberRecruitment(group.id, "member-2", ids[2]) == true, "Beverly joins the player")
records[ids[2]].recruited = true
local beverlyStatus = G.status(P1).members[2]
check(beverlyStatus.state == "recruited" and beverlyStatus.companion == ids[2], "a recruit reads recruited, with the companion")
check(strangers.source(records[ids[2]]) == nil, "a recruit is not the add-on's person")
check(G.status(P1).state == "active" and G.holding(P1) == true, "Roy still keeps the household")
-- With the household still open, a member who has left (departed, as LF's
-- own departures mark them) no longer holds the home.
group.members[1].departed = true
check(group.lifecycle ~= "destroyed" and G.holding(P1) == false,
    "with Roy gone from the house too, nobody holds it: " .. tostring(group.lifecycle))
refused(lf, "kirbys", 1, unavailable, "an open house without a host")
group.members[1].departed = nil

-- Random ---------------------------------------------------------------------

local randomHouse = { id = "2000:2000:2006:2005", bounds = { x1 = 2000, y1 = 2000, x2 = 2006, y2 = 2005, z = 0 },
    anchor = { x = 2003, y = 2002, z = 0 }, openings = {}, squareCount = 42,
    interior = { { x = 2001, y = 2001, z = 0 }, { x = 2002, y = 2001, z = 0 }, { x = 2003, y = 2001, z = 0 },
        { x = 2004, y = 2001, z = 0 }, { x = 2005, y = 2001, z = 0 } } }
load(2000, 2000, 2006, 2005)
local ownHouse = { id = "3000:3000:3004:3004", bounds = { x1 = 3000, y1 = 3000, x2 = 3004, y2 = 3004, z = 0 },
    anchor = { x = 3002, y = 3002, z = 0 }, openings = {}, squareCount = 25,
    interior = { { x = 3001, y = 3001, z = 0 }, { x = 3002, y = 3001, z = 0 } } }
load(3000, 3000, 3004, 3004)
local searchStatus, nextHouse = "complete", randomHouse
F.pollHouseSearch = function()
    if searchStatus == "pending" then return "pending", nil, "house_searching", { job = true } end
    return "complete", nextHouse
end
moveTo(1900.5, 1900.5)
hours = 7 * 24
-- At capacity the roll's household waits for room; the add-on's stays waiting.
for index = 1, 14 do living[index] = {} end
local made, why = F.productionPulse(player)
check(not made and why == "native_actor_capacity_reached" and G.status(R1).state == "waiting",
    "at capacity the add-on household waits")
living = {}
-- An unavailable template used to fall back to LF's household after a
-- search yielded. A story veto must cover that fallback as well.
searchStatus = "pending"
-- The capacity refusal used the roll, so try the next day.
hours = 8 * 24
check(select(2, F.productionPulse(player)) == "house_searching", "the waiting household starts a search")
G.bindOwnerCheck(function(owner) return owner ~= "kin.a" end)
searchStatus = "complete"
made, why = F.productionPulse(player)
check(not made and why == "factions_disabled" and F.count("barricaded_household") == 0,
    "a suspended roll cannot fall back to LF when the household owner disappears")
G.bindOwnerCheck(function() return true end)
-- The search yields: the waiting add-on household is remembered across it.
hours = 9 * 24
searchStatus = "pending"
made, why = F.productionPulse(player)
check(not made and why == "house_searching", "the house search yields")
searchStatus = "complete"
made, why = F.productionPulse(player)
local randomGroup = made and F.group(why)
check(randomGroup and randomGroup.addon.id == R1 and #randomGroup.members == 4,
    "LF's roll makes the add-on household first, all four members (over LF's own three)")
check(randomGroup.name ~= nil and randomGroup.name ~= "" and randomGroup.members[4].role == "resident",
    "without a label LF names it; the fourth is a resident")
check(G.status(R1).state == "active" and G.status(R1).home.x == 2003, "it reads active, its home the house")
check(G.status(LATE).state == "waiting", "the later household still waits")
check(SC.Scenarios.blocks("households") and G.status(P1).state == "active"
    and G.status(R1).state == "active", "placed and random authored households arrive under the story veto")
-- No eligible add-on household. No daily roll or search while suspended.
hours, nextHouse = 16 * 24, ownHouse
SC.Scenarios.blocks = function(name) return name == "households" end
check(select(2, F.productionPulse(player)) == "factions_disabled" and F.count("barricaded_household") == 1,
    "the household switch prevents a fresh LF arrival")
SC.Scenarios.blocks = function(name) return name == "bandits" end
searchStatus = "pending"
check(select(2, F.productionPulse(player)) == "house_searching", "the same day is still available")
SC.Scenarios.blocks = function(name) return name == "households" end
check(select(2, F.productionPulse(player)) == "factions_disabled" and F.count("barricaded_household") == 1,
    "the household switch cancels a pending LF search")
SC.Scenarios = scenarios
searchStatus = "complete"
check(select(2, F.productionPulse(player)) == "daily_roll_already_made",
    "resuming does not revive an abandoned search or repeat the roll")
-- The next roll: nothing ready, LF's own.
hours = 17 * 24
made, why = F.productionPulse(player)
local own = made and F.group(why)
check(own and own.addon == nil and G.status(LATE).state == "waiting",
    "with nothing ready the roll makes LF's own household (" .. tostring(why) .. ")")
check(pursuitLeash(randomGroup) == U.config("factionPursuitLeash") and pursuitLeash(own) == pursuitLeash(randomGroup)
    and G.leash(randomGroup) == nil, "random and LF's own households chase LF's own distance")
-- The placed household (still open) never counts toward LF's household limits.
check(F.count("barricaded_household") == 2 and group.lifecycle ~= "destroyed",
    "only the random add-on household and LF's own count toward the limits")

-- The random household's bodies: kit = {} keeps LF's gear away.
for _ = 1, 12 do pollSpawn(player) end
local emptyKit = randomGroup.members[2].actorId
check(emptyKit and #inventories[emptyKit] == 0 and applied[emptyKit].withItems == true,
    "an empty kit means no gear at all")
local stockGear = randomGroup.members[1].actorId
check(stockGear and #inventories[stockGear] > 0 and applied[stockGear].withItems == false,
    "a member without kit or weapon gets LF's gear")

-- Save and load ----------------------------------------------------------------

-- An ordinary earned rest can overlap two longer author invitations.
local restEnds = hours + U.config("factionGuestAccessHours")
group.social.trade.completedContracts = 1
moveTo(202.5, 202.5)
check(SC.FactionContracts.requestAccess(group, player, true) and SC.FactionContracts.safeRestStatus(group, player),
    "an ordinary grant after a completed contract permits rest")
hours = restEnds - 0.5
check(lf.groups.invite("kirbys", 1) and lf.groups.invite("kirbys", 2)
    and group.social.access.invitedUntilHour == restEnds + 1.5 and SC.FactionContracts.safeRestStatus(group, player),
    "two extensions keep the original earned rest without shortening the visit")
local savedLedger = SC.StableValue.copyStrict(G.export(), { maxDepth = 4, maxEntries = 64 })
check(savedLedger.version == 1 and savedLedger.created[P1] and savedLedger.created[R1]
    and savedLedger.created[P1].day == 0 and savedLedger.created[R1].day == 9, "the ledger saves both households")
local savedFactions = SC.StableValue.copyStrict(F.export(), { maxDepth = 16, maxEntries = 131072 })
check(G.restore(nil) == true and G.status(P1).state == "waiting", "an old save without the section: nothing appeared")
local function factionsWith(change)
    local copy = SC.StableValue.copyStrict(savedFactions, { maxDepth = 16, maxEntries = 131072 })
    change(copy.groups[group.id])
    return (F.restore(copy))
end
check(factionsWith(function(saved) saved.addon = { id = "not an id" } end) == false
    and factionsWith(function(saved) saved.addon.extra = true end) == false
    and factionsWith(function(saved) saved.members[2].addonIndex = 3 end) == false
    and factionsWith(function(saved) saved.addon = nil end) == false,
    "a malformed add-on mark, a member's wrong entry, or entries without the mark are refused")
check(G.restore({ version = 2, created = {} }) == false and G.restore({ version = 1, created = { bad = {} } }) == false
    and G.restore({ version = 1, created = { ["kin.a:x"] = { group = "g", day = -1 } } }) == false,
    "malformed ledgers are refused")
-- A full ledger (256) fits the save section's own limits.
local section
for _, definition in ipairs(SC.SaveSections.definitions()) do
    if definition.ownerKey == "AddonGroups" then section = definition end
end
local full = { version = 1, created = {} }
for index = 1, 256 do
    full.created["kin.f:g" .. index] = { group = "faction-household-" .. index, day = index, cause = "trespass",
        told = "hostile", met = true, gone = true, rang = true }
end
check(G.restore(full) == true, "a ledger of 256 loads")
local fullCopy = SC.StableValue.copyStrict(G.export(), { maxDepth = section.depth, maxEntries = section.entries })
check(section.field == "addonGroups" and fullCopy ~= nil and fullCopy.created["kin.f:g256"].day == 256,
    "and its export fits the section's depth and entries")
full.created["kin.f:g257"] = { group = "faction-household-257", day = 1 }
check(G.restore(full) == false, "257 entries are refused")
local ledgerLoaded = G.restore(savedLedger)
local factionsLoaded, factionsWhy = F.restore(savedFactions)
check(ledgerLoaded == true and factionsLoaded == true, "the ledger and the households load: " .. tostring(factionsWhy))
local reloaded = F.group(group.id)
check(reloaded and reloaded.addon.id == P1 and G.status(P1).state == "active"
    and G.status(P1).members[1].person == ids[1], "after a load the household reads as before")
check(SC.FactionContracts.safeRestStatus(reloaded, player)
    and reloaded.social.access.invitedUntilHour == restEnds + 1.5,
    "both earned rest and the extended visit survive a load")
hours = restEnds + 0.25
check(SC.FactionContracts.hasAccess(reloaded, player) and not reloaded.social.access.safeRest
    and select(2, SC.FactionContracts.safeRestStatus(reloaded, player)) == "safe_rest_not_granted",
    "the extended visit never extends the original rest deadline")
check(F.noteOffense(reloaded.id, "theft", 1) and reloaded.social.access.reason == "theft"
    and not SC.FactionContracts.hasAccess(reloaded, player), "looting revokes an extended invitation")
refused(lf, "kirbys", 1, unavailable, "the hostile household after theft")
F.forceStanding(reloaded.id, "Wary")
moveTo(190.5, 190.5)
tick(60000)
P.pulse(player, clock)
local copies = 0
for _, entry in ipairs(F.list(false)) do
    if type(entry.addon) == "table" and entry.addon.id == P1 then copies = copies + 1 end
end
check(copies == 1, "a loaded household is never made again")

-- What the add-on hears (API 1.2) ------------------------------------------------

local heard = {}
for _, event in ipairs({ "group.appeared", "group.met", "group.changed", "group.gone" }) do
    SC.Lifecycle.on(event, "household-test", function(facts, route)
        if facts.name == "kirbys" then
            heard[#heard + 1] = table.concat({ event, route.owner, facts.kind, tostring(facts.standing),
                tostring(facts.previous), tostring(facts.cause), tostring(facts.outcome) }, " ")
        end
    end)
end
local function hears(expected, message)
    heard = {}
    G.tell()
    G.tell()
    check(table.concat(heard, "|") == expected, message .. ": " .. table.concat(heard, "|"))
end
local function ledger() return G.export().created[P1] end
-- A save from before these events has no record of what was told.
local older = G.export()
older.created[P1].told = nil
check(G.restore(older) == true, "a ledger from before the events loads")
hears("", "a household from before the events starts in silence")
check(ledger().told == "wary" and ledger().met == true and ledger().gone == nil,
    "and is remembered as it stands")
-- As newly made, and then met.
local fresh = G.export()
fresh.created[P1].told, fresh.created[P1].met = "new", nil
check(G.restore(fresh) == true, "a new record loads")
reloaded.discovered = false
hears("group.appeared kin.a household wary nil nil nil", "it appears once")
F.markDiscovered(reloaded.id)
hears("group.met kin.a household wary nil nil nil", "the player meets them once")
-- Every way to turn them hostile, with its word.
local function calm()
    reloaded.permanentHostility = false
    F.forceStanding(reloaded.id, "Wary")
    hears("group.changed kin.a household wary hostile nil nil", "calm again, without a cause")
    check(G.status(P1).hostileCause == nil, "a calm household has no cause")
end
for kind, word in pairs({ aim = "weapon", theft = "theft", damage = "violence", barricade = "violence", trespass = "trespass",
    murder = "murder" }) do
    for _ = 1, 4 do F.noteOffense(reloaded.id, kind, 1) end
    check(G.status(P1).hostileCause == word, kind .. " reads " .. tostring(G.status(P1).hostileCause))
    hears("group.changed kin.a household hostile wary " .. word .. " nil", kind .. " turns them")
    calm()
end
F.forceStanding(reloaded.id, "Hostile", "trespass")
hears("group.changed kin.a household hostile wary trespass nil", "staying after the last warning")
F.noteOffense(reloaded.id, "theft", 1)
check(G.status(P1).hostileCause == "trespass", "a later theft is not what turned them")
F.noteOffense(reloaded.id, "murder", 1)
check(G.status(P1).hostileCause == "murder", "a murder is what counts")
hears("", "no second event while they stay hostile")
-- The cause and what was told survive a load.
local between = SC.StableValue.copyStrict(G.export(), { maxDepth = 4, maxEntries = 64 })
check(between ~= nil and G.restore(between) == true and G.status(P1).hostileCause == "murder", "the cause is saved")
hears("", "a load repeats nothing")
calm()
F.forceStanding(reloaded.id, "Hostile")
check(G.status(P1).hostileCause == "other", "without a known reason it reads other")
-- Away: nothing is told until the add-on is back.
G.bindOwnerCheck(function() return false end)
hears("", "an absent add-on hears nothing")
G.bindOwnerCheck(nil)
hears("group.changed kin.a household hostile wary other nil", "and hears the result when it is back")
calm()
for _, bad in ipairs({ { told = "yes" }, { told = {} }, { met = 1 }, { gone = false },
    { cause = "weather" } }) do
    local copy = G.export()
    for field, value in pairs(bad) do copy.created[P1][field] = value end
    check(G.restore(copy) == false, "a malformed told or cause is refused")
end

-- A story decides how they feel -----------------------------------------------------

local function setting(name, standing, options, expected, label)
    local accepted, why = lf.groups.setStanding(name, standing, options)
    check(accepted == (expected == nil) and why == expected, label .. " returned " .. tostring(accepted) .. " " .. tostring(why))
end
setting("nobody", "wary", nil, "group_not_found", "an unknown household")
check(select(2, other.groups.setStanding("kirbys", "wary")) == "group_not_found", "another add-on's household is out of reach")
setting("raiders", "trusted", nil, "household_standing_unavailable", "a bandit camp")
for _, bad in ipairs({ { "Wary" }, { 3 }, { "wary", "yes" }, { "wary", { forgiveMurder = 1 } }, { "wary", { forgive = true } } }) do
    setting("kirbys", bad[1], bad[2], "standing_invalid", "a malformed standing or option")
end
setting("kirbys", "trusted", nil, nil, "trust")
hears("group.changed kin.a household trusted wary nil nil", "trust is heard")
setting("kirbys", "hostile", nil, nil, "turning on the player")
check(G.status(P1).hostileCause == "story", "the story is the cause")
hears("group.changed kin.a household hostile trusted story nil", "and is heard")
-- To forgive leaves nothing behind that turns them again.
for _ = 1, 3 do F.noteOffense(reloaded.id, "theft", 1) end
reloaded.warningLevel, reloaded.trespassRecorded, reloaded.trespassStartedAt = 2, true, 1
setting("kirbys", "wary", nil, nil, "forgiving")
check(reloaded.standing == "Wary" and reloaded.lifecycle == "settled" and reloaded.warningLevel == nil
    and reloaded.trespassRecorded == nil and reloaded.trespassStartedAt == nil
    and F.summary(reloaded.id).unresolvedOffenses == 0, "the fight is over and nothing is owed")
hears("group.changed kin.a household wary hostile nil nil", "forgiveness is heard")
F.noteOffense(reloaded.id, "aim", 1)
check(reloaded.standing == "Wary" and F.summary(reloaded.id).unresolvedOffenses == 1, "a new offense counts from a clean slate")
F.noteOffense(reloaded.id, "murder", 1)
setting("kirbys", "trusted", nil, "murder_not_forgiven", "a murder")
setting("kirbys", "trusted", {}, "murder_not_forgiven", "a murder with empty options")
check(reloaded.standing == "Hostile" and reloaded.permanentHostility == true, "a refusal changes nothing")
setting("kirbys", "wary", { forgiveMurder = true }, nil, "a murder forgiven by name")
check(reloaded.standing == "Wary" and reloaded.permanentHostility == false, "and they really are calm")
local afterMurder = SC.StableValue.copyStrict(F.export(), { maxDepth = 16, maxEntries = 131072 })
check(F.restore(afterMurder) == true and F.group(group.id).standing == "Wary", "a forgiven murder loads")
reloaded = F.group(group.id)
G.tell()

-- A live burglar alarm (API 1.2): once, for an uninvited player, with power.
do
    local template, bounds = G.template(P1), reloaded.house.bounds
    local rings, grid, generator, outside = 0, true, false, { player.x, player.y }
    local inX, inY = bounds.x1 + 1, bounds.y1 + 1
    local square = U.gridSquare(inX, inY, 0)
    local roomWas, gridWas, generatorWas = square.getRoom, square.hasGridPower, square.haveElectricity
    square.getRoom = function() return { forceAlarm = function() rings = rings + 1 end } end
    square.hasGridPower = function() return grid end
    square.haveElectricity = function() return generator end
    local accessWas, invited = SC.FactionContracts.hasAccess, false
    SC.FactionContracts.hasAccess = function() return invited end
    local function rang(expected, message)
        G.tell()
        check(rings == expected, message .. ": " .. rings)
    end
    F.forceStanding(reloaded.id, "Wary")
    moveTo(inX + 0.5, inY + 0.5)
    rang(0, "a definition without an alarm never rings")
    template.alarm = false
    rang(0, "nor does a quiet one")
    template.alarm = true
    moveTo(bounds.x1 - 1.5, inY + 0.5)
    rang(0, "the yard is not the house")
    moveTo(inX + 0.5, inY + 0.5)
    grid = false
    rang(0, "no power, no alarm")
    grid, invited = true, true
    rang(0, "a guest does not set it off")
    invited = false
    for _, kind in ipairs({ "welcome", "ignore" }) do
        template.visitors = kind
        rang(0, kind .. " means nobody minds the player")
    end
    template.visitors = nil
    for _, standing in ipairs({ "Tolerated", "Trusted" }) do
        F.forceStanding(reloaded.id, standing)
        rang(0, standing .. ": a friend walks in")
    end
    F.forceStanding(reloaded.id, "Wary")
    grid, generator = false, true
    rang(1, "an uninvited player sets it off, on a generator too")
    rang(1, "once")
    check(ledger().rang == true, "the save knows it has rung")
    local stored = G.export()
    check(G.restore(stored) == true, "and loads")
    rang(1, "no second time after a load")
    stored.created[P1].rang = "yes"
    check(G.restore(stored) == false, "a malformed one is refused")
    stored.created[P1].rang = nil
    check(G.restore(stored) == true, "an alarm that has not rung loads")
    template.visitors = "welcome"
    F.forceStanding(reloaded.id, "Hostile")
    rang(2, "an enemy sets it off in any house")
    template.alarm, template.visitors = nil, nil
    square.getRoom, square.hasGridPower, square.haveElectricity = roomWas, gridWas, generatorWas
    SC.FactionContracts.hasAccess = accessWas
    F.settleStanding(reloaded, "Wary")
    moveTo(outside[1], outside[2])
    G.tell()
end

local randomIds = {}
for index, entry in ipairs(F.group(randomGroup.id).members) do randomIds[index] = entry.actorId end

-- Missing add-on ---------------------------------------------------------------

-- The add-on is gone this session: its household leaves once unseen.
local gone = F.group(randomGroup.id)
gone.addon.id = "kin.z:gone"
check(G.isMissing(gone) == true and G.isMissing(reloaded) == false, "a household of an add-on not bound is missing")
seen[key(math.floor(records[randomIds[1]].actor.x), math.floor(records[randomIds[1]].actor.y), 0)] = true
moveTo(1990.5, 1990.5)
local done, waitWhy = G.pulseGroup(gone, player, clock)
check(not done and waitWhy == "group_waiting_unseen", "seen: it waits")
tick(5000)
done, waitWhy = G.pulseGroup(gone, player, clock)
check(not done and waitWhy == "group_waiting_unseen", "still seen: it keeps waiting")
seen = {}
G.pulseGroup(gone, player, clock)
tick(2000)
gone.members[3].away = "recruitment_trial"
done, waitWhy = G.pulseGroup(gone, player, clock)
check(not done and waitWhy == "household_trial_active", "someone on a trial holds it back")
gone.members[3].away = nil
done = G.pulseGroup(gone, player, clock)
check(done == true and gone.lifecycle == "destroyed", "unseen, it leaves (destroyed, as a retired Folk)")
for index = 1, 4 do
    check(records[randomIds[index]] == nil and gone.members[index].departed == true
        and gone.members[index].actorId == nil, "member " .. index .. " is removed")
end
strangers.pulse()
check(#left == 4 and left[1].source == "kin.z" and left[1].reason == "addon_missing", "person.left for each, addon_missing")
check(lastReport(gone.id).message == "missing add-on group left", "the support report notes it")
local afterLeaving = SC.StableValue.copyStrict(F.export(), { maxDepth = 16, maxEntries = 131072 })
local leftLoaded, leftWhy = F.restore(afterLeaving)
check(leftLoaded == true and F.group(gone.id).lifecycle == "destroyed",
    "a save after it left loads: " .. tostring(leftWhy))
check(#F.group(gone.id).members == 4, "four members load (add-on households may have four)")
reloaded = F.group(group.id)

-- The faction pulse: a missing add-on's household skips the household work,
-- a bound one gets it (its label once a session).
G.restore(savedLedger)
reloaded.name = "Stale"
G.template(P1).label = { translate = "UI_Kirby" }
SCBridge = { addonEnglishText = function() return "Kirby Farm" end, addonLocaleText = function() return "Ferme Kirby" end,
    addonTextLanguage = function() return "FR" end }
check(G.pulseGroup(reloaded, player, clock) == true and reloaded.name == "Ferme Kirby",
    "a translated label follows the player's language")
reloaded.name = "Renamed"
G.pulseGroup(reloaded, player, clock)
check(reloaded.name == "Renamed", "once a session")

-- Holding ends when nobody unrecruited is home.
G.tell()
F.memberDied(records[ids[1]])
check(G.holding(P1) == false, "with Roy dead and Beverly recruited the home is no longer held")
check(G.status(P1).state == "dispersed", "a household whose people died or joined reads dispersed")
hears("group.gone kin.a household nil nil nil dispersed", "the add-on hears once that nobody is left")
check(ledger().gone == true, "and that is saved")
refused(lf, "kirbys", 1, unavailable, "a dispersed household")
F.memberDied(records[ids[2]])
check(G.status(P1).members[2].state == "dead" and G.status(P1).state == "destroyed",
    "a recruit who dies later reads dead; everyone dead reads destroyed")

-- Through the faction pulse itself: a missing add-on's household skips the
-- household work and leaves once unseen (LF's own household, re-pointed at
-- an add-on that is not there).
local ownNow = F.group(own.id)
local ownActor = ownNow.members[1].actorId
check(ownActor and records[ownActor], "LF's own household has its body")
ownNow.addon = { id = "kin.z:own" }
SC.Config._setForTests("factionEnabled", false)
SC.Config._setForTests("banditFactionEnabled", false)
moveTo(2950.5, 2950.5)
local function cycle()
    for _ = 1, 50 do
        local finished = F.pulse(player, clock)
        if finished == true then return true end
    end
end
check(cycle() and ownNow.lifecycle ~= "destroyed", "the first pass starts the unseen wait")
tick(2500)
local leftBefore = #left
check(cycle() and ownNow.lifecycle == "destroyed" and records[ownActor] == nil, "the next pass after 2 s retires it")
strangers.pulse()
check(#left == leftBefore + 1 and left[#left].id == ownActor and left[#left].source == "kin.z",
    "person.left for its member")

-- A multi-pulse placement search cannot report a stale hidden-position count.
-- Start with the central squares hidden. In the last two cases, the last
-- square in the survey would finish a group if the old points were reused.
do
    SC.Config._setForTests("factionEnabled", true)
    house(4100, 4100, 4112, 4109, "hall")
    load(4099, 4099, 4113, 4110)
    assert(define("kin.c", { name = "survey", kind = "household", members = { roy, beverly, roy, beverly },
        where = { at = { x = 4100, y = 4100, z = 0 } } }))
    local id = "kin.c:survey"
    local center, nextTile = key(4106, 4105), key(4106, 4104)
    for _, change in ipairs({ "player", "vacated", "occupied", "revealed", "last", "taken" }) do
        P.reset()
        for x = 4100, 4112 do
            for y = 4100, 4109 do seen[key(x, y)] = true end
        end
        seen[key(4107, 4105)], seen[key(4106, 4106)] = false, false
        seen[center] = change == "player"
        local enters = change == "occupied"
        blocked[center], blocked[nextTile] = not enters, enters
        if change == "last" or change == "taken" then
            local home = G.template(id).placed
            local site = assert(F.placedHouseholdAt(U.gridSquare(home.x, home.y, 0), home, "kin.c", false, {}))
            local last = site.interior[#site.interior]
            seen[key(4105, 4105)], seen[key(last.x, last.y)] = false, false
        end
        if change == "player" then moveTo(4106.5, 4105.5) else moveTo(4099.5, 4100.5) end
        tick(500)
        P.pulse(player, clock)
        local waiting = G.status(id)
        check(waiting.waitingReason == "home_searching" and waiting.availableSquares == nil,
            change .. " starts with one of the 129 candidates still unchecked")
        if change == "player" then moveTo(4106.5, 4104.5) end
        if change == "taken" then
            blocked[key(4107, 4105)] = true
        elseif change == "revealed" or change == "last" then
            seen[key(4107, 4105)] = true
        else
            seen[center] = false
            blocked[center], blocked[nextTile] = enters, not enters
        end
        for _ = 1, 3 do
            tick(500)
            P.pulse(player, clock)
            waiting = G.status(id)
            if waiting.waitingReason ~= "home_searching" then break end
        end
        local actual = change == "revealed" and 1 or enters and 2 or 3
        check(waiting.state == "waiting" and waiting.waitingReason == (change == "taken" and "home_no_clear_square" or "home_waiting_unseen")
            and (waiting.availableSquares == nil or waiting.availableSquares == actual),
            change .. " used a stale result " .. waiting.state .. "/" .. tostring(waiting.availableSquares))
    end
end

SC_TEST_REPORT = "ADDON_HOUSEHOLD_PASS checks=" .. checks
