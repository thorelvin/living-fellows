-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local Factions, Recruitment, Commands, Oddballs = SC.Factions, SC.FactionRecruitment, SC.Commands, SC.Oddballs
local phase, fixture = SC_ADDON_KIT_PHASE, FolkRecruitFixture
local addonId = "fixture.folk-recruit:post"
local stockId = "sleeping_it_off"
local checkpoint = "SC_TEST_U3_FOLK_RECRUIT_GROUPS"

local function schedulerForFixture()
    local scheduler = SC.Scheduler
    for _, task in ipairs(scheduler.getStats().tasks) do
        if task.name ~= "api.events" then scheduler.setEnabled(task.name, false) end
    end
    local now = 1000
    scheduler._setClock(function() return now end)
    SC.Performance._setClock(function() return now end)
    return function()
        now = now + 20
        scheduler.tick()
    end
end

local function savedGroups()
    local ids = assert(ModData.get(checkpoint))
    local addon, stock = Factions.group(ids.addon), Factions.group(ids.stock)
    assert(addon and addon.oddball.id == addonId and addon.recruitment.status == "joined"
        and addon.recruitment.joinedActorId == "sc-u3-addon")
    assert(stock and stock.oddball.id == stockId and stock.recruitment.status == "joined"
        and stock.recruitment.joinedActorId == "sc-u3-stock")
    return addon, stock
end

local function save()
    local accepted, why = SC.Persistence.save()
    assert(accepted, tostring(why))
end

if phase == "removed" then
    local addon, stock = savedGroups()
    local replayed = 0
    local function count() replayed = replayed + 1 end
    SC.Lifecycle.on("companion.recruited", "fixture.recruit-cold", count)
    SC.Lifecycle.on("folk.recruited", "fixture.recruit-cold", count)
    assert(Oddballs.isMissingAddon(addon))
    assert(Oddballs.pulseMissingAddon(addon, nil, 1000))
    assert(Recruitment.pulseGroup(stock, nil, 1000))
    assert(replayed == 0, "restoring an already joined Folk emitted a recruitment")
    save()
    SC_ADDON_HARNESS_REPORT = "API_FOLK_RECRUIT_REMOVAL_PASS replayed=0"
    return
end

assert(fixture and fixture.handle.isActive(), "the real add-on did not start")
local tick, rows = schedulerForFixture(), fixture.rows
if phase == "restored" then
    local addon, stock = savedGroups()
    assert(not Oddballs.isMissingAddon(addon))
    assert(Recruitment.pulseGroup(addon, nil, 1000))
    assert(Recruitment.pulseGroup(stock, nil, 1000))
    tick()
    assert(#rows == 0, "reinstalling the add-on replayed a committed recruitment")
    SC_ADDON_HARNESS_REPORT = "API_FOLK_RECRUIT_REINSTALL_PASS replayed=0"
    return
end

local U = SC.GameplayUtil
local point = { x = 100, y = 100, z = 0 }
local tile = { x = point.x, y = point.y, z = point.z }
function tile:getRoom() return nil end
local player = { x = 101, y = 100, z = 0, square = tile }
function getGameTime()
    return { getWorldAgeHours = function() return 80 end, getTimeOfDay = function() return 8 end }
end
U.canSee = function() return true end
U.gridSquare = function() return tile end
U.isClearActorSpawnSquare = function(square) return square == tile end
U.say = function() return true end
SC.Config._setForTests("factionRecruitmentEnabled", true)

local records, groups, committed = {}, {}, {}
local byId, idOf, isActive = SC.Registry.byId, SC.Registry.idOf, SC.Registry.isActive
SC.Registry.byId = function(id) return records[id] or byId(id) end
SC.Registry.idOf = function(actor) return type(actor) == "table" and actor.id or idOf(actor) end
SC.Registry.isActive = function(actor, id)
    if records[id] then return records[id].actor == actor end
    return isActive(actor, id)
end

local function actorFor(id)
    local data = { SC_Id = id }
    local actor = { x = point.x, y = point.y, z = point.z, square = tile, id = id }
    function actor:getModData() return data end
    records[id] = { id = id, actor = actor, recruited = false }
    return records[id]
end

local function createGroup(definitionId, actorId, room)
    local record = actorFor(actorId)
    local group, why = Factions.createOddballGroup({
        kind = "resident", room = room, spawn = point,
        house = { id = "fixture-u3-recruit-" .. actorId, anchor = point, interior = { point },
            openings = {}, bounds = { x1 = 100, y1 = 100, x2 = 104, y2 = 104, z = 0 } },
    }, assert(Oddballs.definition(definitionId)))
    assert(group, tostring(why))
    group.members[1].actorId = actorId
    group.standing = "Wary"
    record.factionId = group.id
    -- These fixture actors did not arrive through the native spawn queue.
    -- Use the normal return path to index the exact member before the trial.
    local member = group.members[1]
    assert(Factions.restoreMemberFromRecruitment(group.id, member.key, actorId, "fixture"))
    local affiliation = Factions.affiliation(record)
    assert(affiliation.group == group and affiliation.member == member, "fixture member is not indexed")
    groups[actorId] = group
    return group
end

SC.Lifecycle.on("folk.recruited", "fixture.commit", function(payload)
    local id = payload.companion
    local group = groups[id]
    local record = records[id]
    committed[id] = group and record and record.recruited == true and record.factionId == nil
        and group.recruitment.status == "joined" and group.recruitment.joinedActorId == id
        and group.members[1].departedActorId == id and group.members[1].actorId == nil
end)

local function begin(group, seen)
    assert(Recruitment.ask(group, player, false))
    assert(Recruitment.startTrial(group, player, false))
    tick()
    assert(group.recruitment.status == "trial" and #rows == seen,
        "starting a trial queued a recruitment")
end

local function expectPair(before, id, expected)
    assert(#rows == before, "recruitment callback ran inside the game transaction")
    tick()
    assert(#rows == before + 2, "a committed Folk must queue both recruitment events")
    local companion, encounter = rows[before + 1], rows[before + 2]
    assert(companion.name == "companion.recruited" and companion.payload.companion == id
        and type(companion.payload.at) == "number" and companion.payload.folk == nil)
    assert(encounter.name == "folk.recruited" and encounter.payload.companion == id
        and encounter.payload.folk == expected and encounter.payload.at == nil,
        "Folk identity or order changed between the two recruitment events")
    for key in pairs(encounter.payload) do assert(key == "companion" or key == "folk") end
    assert(committed[id] == true, "recruitment escaped before the permanent faction commit")
end

local addon = createGroup(addonId, "sc-u3-addon", "garage")
begin(addon, 0)
local complete = Factions.completeMemberRecruitment
Factions.completeMemberRecruitment = function() return false, "fixture_commit_refused" end
local accepted, why = Recruitment.decide(addon, player, "join")
Factions.completeMemberRecruitment = complete
tick()
assert(accepted == false and why == "join_rollback:fixture_commit_refused" and #rows == 0,
    "a refused faction commit produced a recruitment event")
assert(Recruitment.pulseGroup(addon, player, 1000))
tick()
assert(#rows == 0, "reconciling the returned trial produced a recruitment event")
assert(Recruitment.decide(addon, player, "join"))
expectPair(0, "sc-u3-addon", addonId)
assert(not Recruitment.decide(addon, player, "join"))
tick()
assert(#rows == 2, "repeating a completed recruitment produced another event")

local stock = createGroup(stockId, "sc-u3-stock", "bedroom")
stock.oddball.stage = "bag_found"
begin(stock, 2)
assert(Commands.peek(records["sc-u3-stock"].actor).folk == stockId .. "/darla_jo",
    "the stock fixture must distinguish its voice identity from the canonical Folk")
assert(Recruitment.decide(stock, player, "join"))
expectPair(2, "sc-u3-stock", "builtin")

local returned = createGroup("fixture.folk-recruit:pace", "sc-u3-returned", "garage")
begin(returned, 4)
assert(Recruitment.returnNow(returned, player, true))
tick()
assert(returned.recruitment.status == "returned" and #rows == 4,
    "returning a Folk candidate produced a recruitment event")

local orphan = createGroup("fixture.folk-recruit:orphan", "sc-u3-orphan", "garage")
begin(orphan, 4)
local missing = Oddballs.isMissingAddon
Oddballs.isMissingAddon = function(group) return group == orphan or missing(group) end
assert(Oddballs.pulseMissingAddon(orphan, player, 1000) and orphan.recruitment.status == "joined")
Oddballs.isMissingAddon = missing
tick()
assert(#rows == 4, "reconciling a missing add-on trial replayed recruitment")

local neutral = actorFor("sc-u3-neutral")
assert(Commands.issue(neutral.id, "recruit", nil, player))
tick()
assert(#rows == 5 and rows[5].name == "companion.recruited"
    and rows[5].payload.companion == neutral.id, "ordinary survivor generated a Folk recruitment")

ModData.add(checkpoint, { addon = addon.id, stock = stock.id })
save()
SC_ADDON_HARNESS_REPORT = "API_FOLK_RECRUIT_PASS qualified=1 builtin=1 ordinary=1 refused=0 trial=0 replayed=0"
