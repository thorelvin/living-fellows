-- SPDX-License-Identifier: MIT
-- Add-on API author tools (0.27.477): the debug menu's actions (SCAddonDebug)
-- on the real Folk registry (SCOddballs), factions (SCFactions), add-on
-- groups (SCAddonGroups), placed homes (SCPlacedSites) and people events
-- (SCPeopleStrangers). The world is a stand-in: loaded squares, five houses
-- and a native spawn ticket. The menu itself is interface-addon-debug-menu.
local SC = LivingFellows
local O, U, F, G, P, D = SC.Oddballs, SC.GameplayUtil, SC.Factions, SC.AddonGroups, SC.PlacedSites, SC.AddonDebug
local pollSpawn = SC_TEST_CAPTURED_LOCALS.SCFactions.pollSpawn
local checks = 0
local function check(value, message)
    checks = checks + 1
    assert(value, "add-on debug check " .. tostring(checks) .. ": " .. message)
end

-- World ----------------------------------------------------------------------

local function key(x, y, z) return x .. ":" .. y .. ":" .. (z or 0) end
local houses, loaded = {}, {}
local function house(x1, y1, roomName)
    local entry = { x1 = x1, y1 = y1, x2 = x1 + 7, y2 = y1 + 7 }
    entry.room = { getName = function() return roomName end }
    entry.building = { getDef = function() return {
        getX = function() return entry.x1 end, getY = function() return entry.y1 end,
        getX2 = function() return entry.x2 end, getY2 = function() return entry.y2 end } end }
    houses[#houses + 1] = entry
end
house(520, 500, "kitchen")
house(480, 500, "bedroom")
house(500, 520, "bedroom")
house(500, 470, "kitchen")
house(560, 560, "kitchen")
function instanceof(object, name) return name == "IsoDoor" and type(object) == "table" and object.getNorth ~= nil end
local function makeSquare(x, y)
    local owner
    for _, entry in ipairs(houses) do
        if x >= entry.x1 and x <= entry.x2 and y >= entry.y1 and y <= entry.y2 then owner = entry end
    end
    local square = { x = x, y = y, z = 0 }
    function square:getBuilding() return owner and owner.building or nil end
    function square:getRoom() return owner and owner.room or nil end
    -- LF needs a way in: each house has a north door.
    local door = owner and x == owner.x1 + 3 and y == owner.y1 and { getNorth = function() return true end } or nil
    function square:getObjects() return { door } end
    function square:isSeen() return true end
    return square
end
for x = 440, 580 do
    for y = 440, 580 do loaded[key(x, y)] = makeSquare(x, y) end
end
U.gridSquare = function(x, y, z) return loaded[key(x, y, z or 0)] end
U.position = function(value) if value == nil then return nil end return value.x, value.y, value.z end
-- Everything is in plain sight: an author stands next to it.
local inSight = true
U.canSee = function(_, target) return target ~= nil and inSight end
U.isClearActorSpawnSquare = function(square) return square ~= nil end
U.isSafeSpawnSquare = U.isClearActorSpawnSquare
U.idOf = function(value) return value and value.id end

local halo
local player = { x = 505.5, y = 505.5, z = 0 }
function player:isDead() return false end
function player:getPlayerNum() return 0 end
function player:setHaloNote(note) halo = note end
function getSpecificPlayer(index) if index == 0 then return player end end
function getGameTime() return { getWorldAgeHours = function() return 0 end } end
function ZombRand() return 0 end
local clock = 1000
SC_TEST_CLOCK = clock
SC.State = { active = true }
SC.Diagnostics = { report = function() end }
SC.Spawn = { generateIdentity = function(options)
    return { forename = "Gen", surname = "Stock", gender = options.gender or "male", outfit = "Generic" }
end }

local records, living, serial = {}, {}, 0
local actorsReady = true
SC.Registry = {
    byId = function(id) return records[id] end,
    living = function() return living end,
    isValidId = function(id) return type(id) == "string" and id:sub(1, 3) == "sc-" end,
}
SC.Actor = {
    checkBridge = function() return actorsReady, "bridge_gone" end,
    beginSpawn = function(square, profile)
        serial = serial + 1
        local id, data = "sc-debug-" .. serial, {}
        local actor = { id = id, x = square.x + 0.5, y = square.y + 0.5, z = square.z }
        function actor:getInventory() return { AddItem = function(_, kind) return { kind = kind } end } end
        function actor:getModData() return data end
        records[id] = { actor = actor, id = id, recruited = false }
        assert(profile.initialize(actor, records[id]) == true, "the body initializes")
        return { actor = actor }
    end,
    pollSpawn = function(ticket) return ticket.actor end,
    remove = function(actor) records[actor.id] = nil return true end,
}
SC.Persistence = {
    retirePendingFactionActor = function() return true end,
    noteStablePosition = function(record) return { x = record.actor.x } end,
}
SC.PeopleSetup.apply = function() return true end
local unfinishedTrade
SC.Trade = { hasPendingFaction = function(id) return id == unfinishedTrade end, recoverPending = function() end }
local closed = {}
SC.FactionContracts = { initialize = function() end,
    onHouseholdDeparture = function(group) closed[#closed + 1] = group.id return true end }
local left = {}
SC.Lifecycle.on("person.left", "debug-test", function(payload) left[#left + 1] = payload end)

local debugMode = false
function isDebugEnabled() return debugMode end
SC.UI = { text = function(name, ...)
    local words = { ... }
    for index = 1, #words do words[index] = tostring(words[index]) end
    return name .. (#words > 0 and "<" .. table.concat(words, "|") .. ">" or "")
end }
local printed, realPrint = {}, print
print = function(line) printed[#printed + 1] = tostring(line) end
local function console() local all = table.concat(printed, "\n") .. "\n" printed = {} return all end

-- The add-on ------------------------------------------------------------------

local function folk(name, forename, extra)
    local row = { id = "test.addon:" .. name, name = forename .. " Bench",
        identity = { forename = forename, surname = "Bench", gender = "female" },
        archetype = "oddball_resident", kind = "resident", rooms = { kitchen = true } }
    for field, value in pairs(extra or {}) do row[field] = value end
    -- A placed Folk has a home square instead of rooms.
    if row.placed then row.rooms = nil end
    local added, reason, field = O.add(row, {})
    assert(added, "folk " .. name .. ": " .. tostring(reason) .. " " .. tostring(field))
end
folk("anna", "Anna")
folk("late", "Late", { firstEligibleWorldDay = 50 })
folk("nowhere", "Nowhere", { rooms = { morgue = true } })
folk("home", "Home", { placed = { x = 563, y = 563, z = 0, radius = 5 } })
O.seal()
local bind = G.binder()
local function group(definition)
    local entry, reason, path, rule = SC.GroupDefinition.copy(definition, "test.addon", function(value) return value end)
    assert(entry, tostring(reason) .. " " .. tostring(path) .. " " .. tostring(rule))
    assert(bind({ id = "test.addon" }, entry) == true)
end
local one = { { identity = { gender = "male" } } }
group({ name = "family", kind = "household", label = "The Bench Family", firstDay = 40,
    members = { { identity = { gender = "male" } }, { identity = { gender = "female" } } } })
group({ name = "camp", kind = "bandits", members = one })
group({ name = "farm", kind = "household", members = one, where = { at = { x = 483, y = 503, z = 0 } } })
local ANNA, LATE, HOME, FAMILY, CAMP, FARM = "test.addon:anna", "test.addon:late", "test.addon:home",
    "test.addon:family", "test.addon:camp", "test.addon:farm"
local addon = { id = "test.addon", name = "Bench Add-on",
    folk = { ANNA, LATE, "test.addon:refused", HOME }, groups = { FAMILY, CAMP, FARM } }
D.bindRows(function() return { addon } end)
local entries = {}
for _, entry in ipairs(D.entries(addon)) do entries[#entries + 1], entries[entry.id] = entry, entry end
check(#entries == 6 and entries[1].name == "Anna Bench" and entries[4].name == "The Bench Family"
    and entries[5].name == "camp" and entries[3].home.x == 563 and entries[6].home.x == 483 and not entries[1].home,
    "the add-on's Folk and then its groups, without the refused one; a group without a label shows its own name")

local function appear()
    for _ = 1, 8 do pollSpawn(player) end
end
local function groupOf(id)
    for _, entry in ipairs(F.list(false)) do
        if entry.oddball and entry.oddball.id == id or type(entry.addon) == "table" and entry.addon.id == id then
            return entry
        end
    end
end

-- Only in debug mode -----------------------------------------------------------

local function refusedOutsideDebug(message)
    local results = { { O.debugSpawnAddon(player, ANNA) }, { O.debugStartOver(ANNA, player) },
        { F.debugSpawnAddonGroup(player, FAMILY) }, { G.debugStartOver(FAMILY, player) },
        { F.debugRemoveAddonGroup({ id = "none" }, player) } }
    for index, result in ipairs(results) do
        check(result[1] == false and result[2] == "debug_mode_required", message .. " " .. index)
    end
end
refusedOutsideDebug("outside debug mode nothing happens")
check(D.enabled() == false, "no menu outside debug mode")
-- LF's own private playtest switch is not the game's debug mode.
SC.Config._setForTests("debugSpawnEnabled", true)
refusedOutsideDebug("LF's private switch doesn't open these tools")
check(D.enabled() == false, "nor the menu")
SC.Config._setForTests("debugSpawnEnabled", false)
debugMode = true
check(D.enabled() == true, "the menu shows in debug mode")
SC.State.active = false
check(D.enabled() == false, "not before Living Fellows runs")
SC.State.active = true
check(O.debugSpawnRandom(player) == false, "LF's own debug spawns stay behind LF's private switch")

-- Strange Folk ------------------------------------------------------------------

local made, why = O.debugSpawnAddon(player, "nobody")
check(not made and why == "folk_unknown", "only an add-on's Folk")
made, why = O.debugSpawnAddon(player, "window_spiffo_kevin")
check(not made and why == "folk_unknown", "never one of LF's own")
D.spawn(entries[HOME], player)
check(halo == "UI_SC_AddonDebug_Reason_placed_home" and not groupOf(HOME), "a placed Folk isn't spawned near the player")
SC.Config._setForTests("oddballsEnabled", false)
D.spawn(entries[ANNA], player)
check(halo == "UI_SC_AddonDebug_Reason_switched_off" and not groupOf(ANNA), "Strange Folk off in the sandbox settings")
SC.Config._setForTests("oddballsEnabled", true)
actorsReady = false
made, why = O.debugSpawnAddon(player, ANNA)
check(not made and why == "bridge_gone", "no native actors")
actorsReady = true
console()
D.spawn({ id = "test.addon:nowhere", name = "Nowhere",
    spawn = function() return O.debugSpawnAddon(player, "test.addon:nowhere") end }, player)
check(halo == "UI_SC_AddonDebug_Reason_no_place" and console():find("no_eligible_loaded_site", 1, true),
    "no fitting place near: the player's words above, the reason in the console")

D.status(entries[ANNA], player)
check(halo == "UI_SC_AddonDebug_Status<Anna Bench|waiting>", "status before: waiting")
local lines = console()
check(lines:find("[LivingFellows/debug] test.addon:anna\n", 1, true)
    and lines:find("    state = waiting\n", 1, true) and lines:find("    met = false\n", 1, true)
    and lines:find("    stage = unmet", 1, true), "the console has every field: " .. lines)

-- LF has just brought someone (its three-day pause) and Late waits for day 50.
D.spawn(entries[LATE], player)
local lateGroup = groupOf(LATE)
check(halo == "UI_SC_AddonDebug_Coming<Late Bench>" and lateGroup and lateGroup.debugCreated == true
    and lateGroup.discovered == false, "Late comes on day 0: debug-created, but not met yet: " .. tostring(halo) .. " " .. console())
check(not groupOf(ANNA), "only the one asked for")
D.spawn(entries[ANNA], player)
check(halo == "UI_SC_AddonDebug_Reason_busy" and not groupOf(ANNA), "one arrival at a time")
appear()
local late = lateGroup.members[1].actorId
check(late and records[late] and SC.AddonFolk.status(LATE).state == "active"
    and SC.AddonFolk.status(LATE).person == late and SC.AddonFolk.status(LATE).met == false, "Late is here, unmet")
D.spawn(entries[LATE], player)
check(halo == "UI_SC_AddonDebug_Reason_appeared", "once per world")
D.spawn(entries[ANNA], player)
check(groupOf(ANNA) ~= nil, "Anna comes right after Late: no pause between debug spawns")

-- Remove and start over. Anna is still on the way.
D.restart(entries[ANNA], player)
check(halo == "UI_SC_AddonDebug_Removed<Anna Bench>" and not groupOf(ANNA)
    and SC.AddonFolk.status(ANNA).state == "waiting" and not O.spawnPending(), "someone still on the way is called off")
local bodies = serial
appear()
check(serial == bodies, "and no body appears later")
D.restart(entries[ANNA], player)
check(halo == "UI_SC_AddonDebug_Reason_not_appeared", "nothing to start over")

local recruitment = lateGroup.recruitment or {}
lateGroup.recruitment = recruitment
recruitment.status = "trial"
D.restart(entries[LATE], player)
check(halo == "UI_SC_AddonDebug_Reason_joined_player" and records[late] and groupOf(LATE), "on trial: they stay")
recruitment.status = "joined"
D.restart(entries[LATE], player)
check(halo == "UI_SC_AddonDebug_Reason_joined_player" and records[late], "joined: they stay")
recruitment.status = nil
unfinishedTrade = lateGroup.id
D.restart(entries[LATE], player)
check(halo == "UI_SC_AddonDebug_Reason_trade_unfinished" and records[late], "an unfinished trade keeps them")
unfinishedTrade = nil
check(inSight, "Late is in plain sight")
D.restart(entries[LATE], player)
SC.PeopleStrangers.pulse()
check(halo == "UI_SC_AddonDebug_Removed<Late Bench>" and records[late] == nil and F.group(lateGroup.id) == nil
    and #left == 1 and left[1].id == late and left[1].source == "test.addon" and left[1].reason == "departed",
    "Late leaves at once, the add-on hears person.left")
local saved = O.export()
check(saved.seeded[LATE] == nil and saved.retired[LATE] == nil and saved.pending == nil,
    "nothing in the save remembers the appearance")
D.spawn(entries[LATE], player)
appear()
lateGroup = groupOf(LATE)
late = lateGroup.members[1].actorId
check(late and records[late] and SC.AddonFolk.status(LATE).person == late, "Late comes again")
-- A companion who died: the ledger says dead, and that can start over.
records[late] = nil
lateGroup.members[1].alive = false
O.retire(lateGroup, "dead")
lateGroup.recruitment = { status = "joined", joinedActorId = late }
check(SC.AddonFolk.status(LATE).state == "dead", "Late joined and died")
D.restart(entries[LATE], player)
check(SC.AddonFolk.status(LATE).state == "waiting" and F.group(lateGroup.id) == nil, "the dead can start over")

-- A placed Folk: seen, started over, and back through LF's own placed pass.
D.home(entries[HOME], player)
check(halo == "UI_SC_AddonDebug_Home<Home Bench|563, 563, 0|81>", "a fixed home and how far it is: " .. tostring(halo))
D.status(entries[HOME], player)
check(not console():find("waiting for", 1, true), "no reason to wait before LF tried the home")
inSight = false
local function visit()
    player.x, player.y = 545.5, 545.5
    for _ = 1, 4 do
        P.pulse(player, clock)
        clock = clock + 60000
        SC_TEST_CLOCK = clock
    end
end
visit()
appear()
local homeGroup = groupOf(HOME)
check(homeGroup and homeGroup.debugCreated == false and homeGroup.members[1].actorId, "LF makes the placed Folk")
inSight = true
D.restart(entries[HOME], player)
check(halo == "UI_SC_AddonDebug_Removed<Home Bench>" and not groupOf(HOME) and O.placedWaiting(HOME) == true,
    "a placed Folk starts over and its home waits again")
visit()
check(not groupOf(HOME) and P.waitingReason(HOME) == "home_no_clear_square", "in full view nobody appears at a home")
D.status(entries[HOME], player)
check(console():find("test.addon:home: waiting for home_no_clear_square\n", 1, true), "status tells why a home waits")
inSight = false
visit()
check(groupOf(HOME) and groupOf(HOME).id ~= homeGroup.id, "and the placed Folk appears there again")
inSight = true
player.x, player.y = 505.5, 505.5

-- Groups --------------------------------------------------------------------------

made, why = F.debugSpawnAddonGroup(player, "test.addon:nobody")
check(not made and why == "group_unknown", "an unknown group")
D.spawn(entries[FARM], player)
check(halo == "UI_SC_AddonDebug_Reason_placed_home" and not groupOf(FARM), "a placed group has its home")
SC.Config._setForTests("factionEnabled", false)
D.spawn(entries[FAMILY], player)
check(halo == "UI_SC_AddonDebug_Reason_switched_off", "households off in the sandbox settings")
SC.Config._setForTests("factionEnabled", true)
for index = 1, 40 do living[index] = {} end
D.spawn(entries[FAMILY], player)
check(halo == "UI_SC_AddonDebug_Reason_full" and not groupOf(FAMILY), "no room for more people")
living = {}
check(select(2, G.ready(G.template(FAMILY))) == "first_day_not_reached", "LF's own roll waits for day 40")
D.spawn(entries[FAMILY], player)
appear()
local family = groupOf(FAMILY)
check(family and family.debugCreated == true and family.discovered == false and #family.members == 2
    and family.archetype == "barricaded_household" and family.house.id ~= "480:500:487:507",
    "the household comes on day 0, not in the farm's reserved house")
check(records[family.members[1].actorId] and records[family.members[2].actorId]
    and G.status(FAMILY).state == "active" and G.export().created[FAMILY].group == family.id, "both are here")
D.spawn(entries[FAMILY], player)
check(halo == "UI_SC_AddonDebug_Reason_appeared", "a group once per world too")
unfinishedTrade = family.id
D.restart(entries[FAMILY], player)
check(halo == "UI_SC_AddonDebug_Reason_trade_unfinished" and groupOf(FAMILY), "an unfinished trade keeps a household")
unfinishedTrade = nil
family.members[2].away = "recruitment_trial"
D.restart(entries[FAMILY], player)
check(halo == "UI_SC_AddonDebug_Reason_joined_player" and groupOf(FAMILY), "someone on trial keeps the household")
family.members[2].away = nil
records[family.members[1].actorId].recruited = true
D.restart(entries[FAMILY], player)
check(groupOf(FAMILY) and records[family.members[1].actorId] and records[family.members[2].actorId]
    and halo == "UI_SC_AddonDebug_Reason_other<group_actor_not_safe_to_retire>",
    "a member who is a companion is never taken away: " .. tostring(halo))
records[family.members[1].actorId].recruited = false
local gone = { family.members[1].actorId, family.members[2].actorId }
D.restart(entries[FAMILY], player)
SC.PeopleStrangers.pulse()
check(halo == "UI_SC_AddonDebug_Removed<The Bench Family>" and not records[gone[1]] and not records[gone[2]]
    and F.group(family.id) == nil and G.status(FAMILY).state == "waiting" and closed[1] == family.id,
    "the household leaves, its contract closes")
check(G.export() == nil or G.export().created[FAMILY] == nil, "the ledger forgets it")
D.restart(entries[FAMILY], player)
check(halo == "UI_SC_AddonDebug_Reason_not_appeared", "nothing left to start over")

-- A camp, with its history: a prisoner stays with the player.
D.spawn(entries[CAMP], player)
appear()
local camp = groupOf(CAMP)
check(camp and camp.archetype == "bandit_camp" and camp.members[1].actorId, "a bandit camp comes")
F.noteMemberEvent(camp, camp.members[1], "member_joined_player", camp.members[1].actorId)
camp.members[1].departed = true
D.restart(entries[CAMP], player)
check(halo == "UI_SC_AddonDebug_Reason_joined_player" and F.group(camp.id), "a camp member who joined keeps the camp's record")
print = realPrint
SC_TEST_REPORT = "ADDON_DEBUG_PASS checks=" .. checks
