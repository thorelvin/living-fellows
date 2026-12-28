-- C8 demand-only read verification against the real Lua payload.
local SC = LivingFellows
local views, registry = SC.ApiHost.views, SC.Registry
local mode = SC_C8_MODE or "realistic"
local actorFor, records, ids = {}, {}, {}
local costlyReads = 0
local function costlyRead()
    costlyReads = costlyReads + 1
    error("the snapshot entered a private summary")
end
local statsKinds = { HUNGER = "h", THIRST = "t", FATIGUE = "f", STRESS = "s" }
CharacterStat = statsKinds
SC.Actor._isRegistryActor = function(actor) return type(actor) == "table" and actor.benchmark == true end
local player = { getModData = function() return {} end, DistTo = function() return 5 end }
getSpecificPlayer = function(index) if index == 0 then return player end end
local perkIds = { "Doctor", "Trapping", "Cooking", "Carpentry", "Fitness", "Strength", "Aiming", "Woodwork" }

local function setLevel(actor, position, level)
    local info = actor.perks[position]
    if info then info.level = level; return end
    local name = perkIds[position]
    actor.perks[position] = { level = level, getLevel = function(self) return self.level end,
        perk = { getId = function() return name end } }
end

local function addActor(index, recruited, source, key, realistic)
    local id = string.format("sc-c8-view-%02d", index)
    local data = {}
    local body = { getHealth = function() return 95 end }
    local needs = { h = 0.25, t = 0.50, f = 0.75, s = 0.20 }
    local stats = { get = function(_, stat) return needs[stat] end }
    local actor = { benchmark = true, needs = needs, perks = {} }
    function actor:getModData() return data end
    function actor:getForename() return "Nora" end
    function actor:getSurname() return "Finch" end
    function actor:getFullName() return "Nora Finch" end
    function actor:getX() return 1000 + index end
    function actor:getY() return 2000 end
    function actor:getZ() return 0 end
    function actor:getBodyDamage() return body end
    function actor:isDead() return false end
    function actor:getPerkList() return self.perks end
    function actor:getStats() return stats end
    actor.getPerkLevel = costlyRead
    actor.getInventory = costlyRead
    if realistic then
        for level = 1, 6 do setLevel(actor, level, level == 6 and 0 or level) end
    end
    local record = assert(registry.register(actor, { id = id, recruited = recruited,
        source = source, key = key, personStayUntil = source and not recruited and 999 or nil,
        identity = { forename = "Nora", surname = "Finch" },
        state = { personality = { profile = { version = 2, archetype = "caring" }, archetype = "caring",
            stress = 73, morale = 76, bond = 79 } } }))
    actorFor[id], records[id], ids[#ids + 1] = actor, record, id
    return actor, id
end

local function forbidExpensive()
    SC.BaseLife.campSnapshot = costlyRead
    SC.Autonomy.summary = costlyRead
    SC.Relationship.summary = costlyRead
    SC.Medical.assessCached = costlyRead
    if SC.PeopleStrangers then SC.PeopleStrangers.canRecruit = costlyRead end
    costlyReads = 0
end

local function establishCamp(id)
    local okay, base = SC.BaseLife.create({ x = 1000, y = 2000, z = 0 }, "Read fixture")
    assert(okay and base, "camp could not be created")
    assert(SC.BaseLife.assign(id, "medic", false))
    local saved = SC.BaseLife.export()
    local inactive = SC.BaseLife.export().bases[base.id]
    inactive.id = "base:2"
    saved.bases[inactive.id] = inactive
    return saved, base.id, inactive.id
end

local reader, expectNeutral
if mode == "companions" or mode == "realistic" then
    for index = 1, 16 do
        local actor, id = addActor(index, true, index == 1 and "test.people" or nil,
            index == 1 and "nora" or nil, mode == "realistic")
        if mode == "realistic" then assert(SC.Commands.restore(actor, records[id])) end
    end
    reader = assert(views.readCompanion)
    forbidExpensive()
    if mode == "realistic" then
        local id = ids[1]
        local actor = actorFor[id]
        local firstRead = assert(reader(id))
        assert(costlyReads == 0, "the getter performed private UI or skill-catalog work")
        assert(firstRead.skills and firstRead.needs and firstRead.source == "test.people",
            "a public read includes skills, needs and source")
        local savedBridge, savedList = SCBridge, actor.getPerkList
        local nativeCalls = 0
        actor.getPerkList = costlyRead
        SCBridge = { readCompanionSkillLevels = function(target, output)
            assert(target == actor)
            nativeCalls = nativeCalls + 1
            output.Trapping = nativeCalls
            return true
        end }
        local native = assert(reader(id))
        assert(nativeCalls == 1 and native.skills.Trapping == 1 and costlyReads == 0,
            "the live skill bridge was skipped or the Lua list was read too")
        native.skills.Trapping = 99
        assert(reader(id).skills.Trapping == 2 and nativeCalls == 2 and costlyReads == 0,
            "a fresh read failed to report the newly earned native skill")
        actor.getPerkList = savedList
        SCBridge.readCompanionSkillLevels = function(target, output)
            assert(target == actor)
            output.Trapping = 99
            return false
        end
        local fallback = assert(reader(id))
        assert(fallback.skills.Doctor == 1 and fallback.skills.Trapping ~= 99,
            "failed bridge output leaked into the Lua list fallback")
        SCBridge = savedBridge

        local camp, active, inactive = establishCamp(id)
        local row = assert(reader(id))
        assert(row.role == "medic", "assigned off-duty role was hidden")
        assert(SC.BaseLife.assign(id, "chef", false))
        assert(reader(id).role == "chef", "role lookup returned a stale assignment")
        camp.activeBaseId = inactive
        assert(SC.BaseLife.restore(camp))
        assert(reader(id).role == nil, "inactive camp role leaked into the current camp")
        camp.activeBaseId = active
        assert(SC.BaseLife.restore(camp))
        assert(row.source == "test.people" and row.key == "nora" and row.personality == "caring"
            and row.mood == "shaken" and row.skills.Doctor == 1 and row.skills.Strength == nil,
            "wrong live identity: " .. table.concat({ tostring(row.source), tostring(row.key),
                tostring(row.personality), tostring(row.mood), tostring(row.skills.Doctor) }, "|"))
        assert(row.needs.hunger == "some" and row.needs.thirst == "high"
            and row.needs.fatigue == "severe" and row.needs.stress == "fine")
        row.needs.hunger, row.skills.Doctor = "wrong", -99
        setLevel(actor, 1, 3)
        setLevel(actor, 7, 2)
        actor.needs.h, actor.needs.s = 0.75, nil
        local nextRow = assert(reader(id))
        assert(nextRow.skills.Doctor == 3 and nextRow.skills.Aiming == 2 and nextRow.needs.hunger == "severe"
            and nextRow.needs.stress == nil, "a live skill or stat did not change on the next read")
        actor.needs.h, actor.needs.t, actor.needs.f, actor.needs.s = 0.2499, 0.4999, 0.7499, 1
        local edges = assert(reader(id)).needs
        assert(edges.hunger == "fine" and edges.thirst == "some"
            and edges.fatigue == "high" and edges.stress == "severe", "wrong boundaries")
        local wasMember, wasObserved = SC.Expedition.isMemberId, SC.Expedition.playerCanObserve
        SC.Expedition.isMemberId = function(member) return member == id end
        SC.Expedition.playerCanObserve = function() return false end
        local away = assert(reader(id))
        assert(away.onTrip and away.activity == "away" and away.health == nil and away.skills == nil
            and away.needs == nil and away.mood == nil and away.x == nil and away.source == "test.people",
            "unobserved expedition leaked live C8 details")
        SC.Expedition.isMemberId, SC.Expedition.playerCanObserve = wasMember, wasObserved
    end
elseif mode == "people" then
    local actor, ownerId = addActor(1, false, "test.people", "nora", true)
    local folkActor, folkId = addActor(2, false, nil, nil, true)
    -- Mirror faction ownership after indexed materialization. The actual C2
    -- reader decides whether this exact record is a member of that template.
    local folkRecord = records[folkId]
    folkRecord.factionId = "f-c8-view"
    local group = { id = folkRecord.factionId, oddball = { id = "test.folk:clothier" } }
    local member = { actorId = folkId, alive = true }
    SC.Factions.affiliation = function(record)
        if record == folkRecord then return { group = group, member = member } end
    end
    SC.Oddballs.definition = function(id)
        if id == "test.folk:clothier" then return { recruitedVoice = "cautious" } end
    end
    assert(actor and folkActor)
    forbidExpensive()
    reader = assert(views.readPerson)
    expectNeutral = true
    local a = assert(reader(ownerId), "valid timed add-on stranger absent")
    local b = assert(reader(folkId), "verified Folk member absent")
    assert(a.source == "test.people" and a.key == "nora" and a.recruited == false
        and a.order == nil and a.activity == nil and a.role == nil and a.skills.Doctor == 1)
    assert(b.source == "test.folk" and b.key == nil and b.personality == "cautious"
        and b.recruited == false and b.order == nil and b.activity == nil)
    assert(views.readCompanion(ownerId) == nil and views.readCompanion(folkId) == nil)
    member.actorId = ownerId
    assert(reader(folkId) == nil, "a stale Folk member exposed another actor")
    member.actorId = folkId
else
    error("unknown C8 benchmark mode")
end

local times, calls, totalCall = {}, 0, 0
local expectedMetric = expectNeutral and "api.people.get" or "api.companions.get"
views.setPerformance({
    preciseNowMs = function() return SC_TEST_MONOTONIC_MS() end,
    record = function(metric, id, duration)
        assert(metric == expectedMetric and id == nil)
        calls, totalCall = calls + 1, totalCall + duration
    end,
})
local function poll()
    for index = 1, 16 do
        local id = ids[1 + (index - 1) % #ids]
        local result = assert(reader(id))
        assert(result.id == id and result.name == "Nora Finch" and result.alive
            and result.health == "fine" and not result.onTrip)
        if expectNeutral then
            assert(result.recruited == false and result.order == nil and result.activity == nil
                and result.skills.Doctor == 1)
        else
            assert(result.order == "follow" and result.activity == "following" and result.x == 1000 + index)
        end
    end
end
for _ = 1, 120 do poll() end
calls, totalCall = 0, 0
local sum, rounds = 0, 300
for _ = 1, rounds do
    local start = SC_TEST_MONOTONIC_MS()
    poll()
    local elapsed = SC_TEST_MONOTONIC_MS() - start
    times[#times + 1], sum = elapsed, sum + elapsed
end
table.sort(times)
assert(calls == rounds * 16 and sum > 0 and totalCall > 0)
assert(costlyReads == 0, "the getter performed private UI or skill-catalog work: " .. costlyReads)
if mode ~= "realistic" then
    assert(SC.Commands.peekExisting(actorFor[ids[1]]) == nil, "the getter created command state")
end
SC_ADDON_HARNESS_REPORT = string.format(
    "C8_VIEW_BENCH mode=%s actors=%d rounds=%d queries=%d mean_ms=%.3f p50_ms=%.3f p95_ms=%.3f max_ms=%.3f mean_call_ms=%.4f",
    mode, #ids, rounds, calls, sum / rounds, times[150], times[285], times[300], totalCall / calls)
