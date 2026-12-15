-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local T, U, S, B = SC.TestFixture, SC.GameplayUtil, SC.Scenes, SC.Banter
local banter = SC_TEST_CAPTURED_LOCALS.SCBanter
local ordinary = SC_TEST_CAPTURED_LOCALS.SCScenes.tryOrdinary
local event = SC_TEST_BANTER_EVENT
local rows, records, actors = {}, {}, {}
local wall, hour = 100000, 240
local player = T.player
local hostile, blocked, coinSpeaker
local realObserve = SC.Recall.observePlace

function getTimestampMs() return wall end
function getGameTime()
    return {
        getWorldAgeHours = function() return hour end,
        getMinutesPerDay = function() return 60 end,
        getTimeOfDay = function() return hour % 24 end,
        getHour = function() return hour % 24 end,
    }
end

SC.Recall.observePlace = function(actor)
    event("observePlace", actor.id)
    return realObserve(actor)
end
SC.Registry.records = function() return records end
SC.BaseLife.isInside = function(actor) return actor.atCamp == true end
SC.ActionSupervisor.current = function(actor) return actor.banterToken end
SC.GameplayUtil.canSee = function(first, second)
    return not blocked[first.id .. ">" .. second.id]
end
SC.Factions.isHostileBetween = function(first, second)
    return hostile[first.id .. ">" .. second.id] or false
end
SC.Positioning.activeConversation = function(actor) return actor.banterPose end
SC.Positioning.beginConversation = function(actor, other, settings)
    if actor.rejectPose then return false end
    actor.banterPose = { exchangeId = settings.exchangeId, partner = other }
    return true
end
SC.Positioning.cancelConversation = function(actor)
    actor.banterPose = nil
    return true
end
SC.NicknameLife = { maybeCoin = function(speaker, listener)
    event("maybeCoin", speaker.id, listener.id)
    return speaker.id == coinSpeaker
end }

local function fresh(openHour)
    records, actors, hostile, blocked = {}, {}, {}, {}
    coinSpeaker = nil
    wall, hour = 100000, 240
    while (U.stableHash(tostring(hour)) % 3 == 0) ~= openHour do hour = hour + 1 end
    B.reset()
    SC.Community.reset()
    SC.LifeEvents.reset()
    SC.Dialogue.reset()
    S.tick(wall)
    local probe = { events = {}, freeCalls = 0, freeByRecord = {}, togetherCalls = 0 }
    SC_TEST_BANTER_PROBE = probe
    return probe
end

local function add(id, x, options)
    options = options or {}
    local recruited = options.recruited ~= false
    local actor = T.actor(id, x, 1, {
        recruited = recruited, moving = options.moving, z = options.floor,
    })
    actor.atCamp, actor.asleep, actor.rejectPose = options.camp, options.asleep, options.rejectPose
    if options.busy then actor.banterToken = { owner = "work", action = "carry" } end
    local record = {
        id = id, actor = actor, recruited = recruited,
        runtime = { senses = { current = { threatCount = options.danger and 1 or 0 } } },
    }
    T.registry[id], actors[id] = record, actor
    records[#records + 1] = record
    if not options.noExistingState then
        local commands = SC.Commands.peek(actor)
        commands.recruited, commands.order, commands.behavior = recruited, "hold", "idle"
        commands.personality = options.personality or "practical"
        commands.personalityProfile = { compassion = 50 }
        commands.stress = options.stress
    end
    return record
end

local function tuple(...)
    local fields = {}
    for index = 1, select("#", ...) do
        fields[index] = tostring((select(index, ...)))
    end
    return tostring(#fields) .. ":" .. table.concat(fields, ",")
end

local function observe(name, phase, callback, ...)
    local probe = SC_TEST_BANTER_PROBE
    probe.events = {}
    local result = tuple(callback(...))
    rows[#rows + 1] = table.concat({
        name, phase, result, #probe.events > 0 and table.concat(probe.events, " > ") or "-",
    }, " | ")
    return result
end

local function packParty(count)
    for index = 1, count do add("party-" .. index, (index - 1) % 4 + 1) end
end

local sceneCases = {
    { "camp-open", true, function()
        add("a", 1, { camp = true }) add("b", 2, { camp = true }) add("c", 3, { camp = true })
    end },
    { "camp-closed-field-third", false, function()
        add("a", 1) add("b", 2, { camp = true }) add("c", 3, { camp = true })
    end },
    { "mixed-open-field-first", true, function()
        add("a", 1) add("b", 2, { camp = true }) add("c", 3, { camp = true })
    end },
    { "mixed-closed-one-camp", false, function()
        add("a", 1) add("b", 2, { camp = true }) add("c", 3)
    end },
    { "field-open", true, function()
        add("a", 1) add("b", 2) add("c", 3)
    end },
    { "field-closed", false, function() packParty(16) end },
    { "range", true, function()
        add("a", -9) add("b", 8) add("c", 9)
    end },
    { "visibility", true, function()
        add("a", 1) add("b", 2) add("c", 3)
        blocked["a>b"], blocked["b>a"] = true, true
    end },
    { "visibility-one-way", true, function()
        add("a", 1) add("b", 2) add("c", 3)
        blocked["a>b"] = true
    end },
    { "hostile-camp-order", false, function()
        add("a", 1) add("b", 2, { camp = true }) add("c", 3, { camp = true })
        add("d", 4, { camp = true }) hostile["b>c"] = true
    end },
    { "separate-floors", true, function()
        add("a", 1) add("b", 2, { floor = 1 }) add("c", 3)
    end },
    { "camp-comfort", false, function()
        add("a", 1, { camp = true, stress = 70 })
        add("b", 2, { camp = true, personality = "caring" })
        add("c", 3)
    end },
    { "sleep-move-strangers", true, function()
        add("a", 1, { asleep = true }) add("b", 2, { moving = true })
        add("c", 3, { recruited = false }) add("d", 4) add("e", 5)
    end },
    { "selected-pose-rejected", true, function()
        add("a", 1, { rejectPose = true }) add("b", 2) add("c", 3)
    end },
    { "danger", true, function()
        add("a", 1) add("b", 2, { danger = true }) add("c", 3)
    end },
}

for _, case in ipairs(sceneCases) do
    fresh(case[2])
    case[3]()
    observe(case[1], "priority-scene", banter.sceneStartPulse, player, records, wall, true)
    observe(case[1], "ordinary-scene", banter.campConversationPulse, player, records, wall)
end

local meetingCases = {
    { "recruited-only", function() packParty(16) end },
    { "one-stranger", function()
        add("a", 1) add("b", 3, { recruited = false }) add("c", 5)
    end },
    { "registry-flag-disagrees", function()
        add("a", 1)
        local stranger = add("b", 3, { recruited = false })
        stranger.recruited = true
    end },
    { "fresh-stranger", function()
        add("a", 1) add("b", 3, { recruited = false, noExistingState = true }) add("c", 4)
        assert(SC.Commands.peekExisting(actors.b) == nil, "the newcomer starts without cached commands")
    end },
    { "range-order", function()
        add("a", 1) add("b", 8, { recruited = false }) add("c", 6)
        add("d", 5, { recruited = false })
    end },
    { "visible-order", function()
        add("a", 1) add("b", 2, { recruited = false }) add("c", 4, { recruited = false })
        blocked["a>b"] = true
    end },
    { "hostility-order", function()
        add("a", 1) add("b", 2, { recruited = false }) add("c", 4, { recruited = false })
        hostile["a>b"] = true
    end },
    { "busy-sleep-order", function()
        add("a", 1) add("b", 2, { recruited = false, asleep = true })
        add("c", 3, { recruited = false, busy = true }) add("d", 4, { recruited = false })
    end },
    { "coin-first", function()
        add("a", 1) add("b", 3, { recruited = false }) add("c", 4)
        coinSpeaker = "a"
    end },
    { "coin-without-stranger", function()
        add("a", 1) add("b", 2) add("c", 3)
        coinSpeaker = "b"
    end },
    { "selected-pose-rejected", function()
        add("a", 1, { rejectPose = true }) add("b", 3, { recruited = false }) add("c", 4)
    end },
    { "only-strangers", function()
        add("a", 1, { recruited = false }) add("b", 3, { recruited = false })
    end },
}

for _, case in ipairs(meetingCases) do
    fresh(true)
    case[2]()
    observe(case[1], "greeting", banter.greetingPulse, player, records, wall)
    if case[1] == "fresh-stranger" then
        assert(SC.Commands.peekExisting(actors.b), "the first meeting initializes the newcomer's commands")
    end
end

-- Keep the cost checks independent from the behavior transcript. Each threshold
-- is enabled when its optimization lands.
local sceneProbe = fresh(false)
packParty(16)
local fieldRows = {}
for index, record in ipairs(records) do
    fieldRows[index] = { actor = record.actor, atCamp = false }
end
local scene, why = ordinary(player, fieldRows, wall, {})
assert(scene == nil and why == "scene_no_pair", "a closed field hour must not start a scene")
local fieldCalls = sceneProbe.togetherCalls
if SC_TEST_BANTER_COST.scenes then
    assert(fieldCalls == 0, "closed field hour together calls: " .. fieldCalls)
end

local partyProbe = fresh(true)
packParty(16)
local greeted = banter.greetingPulse(player, records, wall)
assert(greeted == false, "the greeting pulse has no strangers")
local partyCalls = partyProbe.freeCalls
if SC_TEST_BANTER_COST.greeting then
    assert(partyCalls == 0, "recruited-only freeSurvivor calls: " .. partyCalls)
end

local function probeStranger(x, asleep)
    local probe = fresh(true)
    packParty(15)
    local stranger = add("stranger", x, { recruited = false, asleep = asleep })
    assert(banter.greetingPulse(player, records, wall) == false, "no greeting should start")
    if SC_TEST_BANTER_COST.greeting then
        assert(probe.freeCalls == 1 and probe.freeByRecord[stranger] == 1,
            "one stranger freeSurvivor calls: " .. probe.freeCalls)
    end
    return probe.freeCalls
end

local farCalls = probeStranger(14, false)
local asleepCalls = probeStranger(3, true)
SC_TEST_GOLDEN = table.concat(rows, "\n")
SC_TEST_REPORT = "BANTER_CPU_MATRIX_PASS rows=" .. #rows .. " fieldPairs=" .. fieldCalls
    .. " recruitChecks=" .. partyCalls .. " farStrangerChecks=" .. farCalls
    .. " asleepStrangerChecks=" .. asleepCalls