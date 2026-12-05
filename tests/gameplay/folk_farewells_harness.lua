-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local F, D, C, V = SC.FolkFarewells, SC.Dialogue, SC.Community, SC.VoiceMemory
local B, S, R, U, T = SC.Banter, SC.Scenes, SC.Recall, SC.GameplayUtil, SC.TestFixture
local checks, wall, game = 0, 100000, 864000000
local day = 86400000
local function check(value, message)
    checks = checks + 1
    assert(value, "folk farewells " .. checks .. ": " .. message)
end
function getTimestampMs() return wall end
function getGameTime()
    return { getWorldAgeHours = function() return game / 3600000 end,
        getMinutesPerDay = function() return 60 end,
        getTimeOfDay = function() return game / 3600000 % 24 end }
end
function isGamePaused() return false end

local definitions, profiles = {}, SC.FolkVoiceLines
for id in pairs(profiles) do definitions[id:match("^[^/]+")] = { recruitment = true } end
SC.Oddballs = { definition = function(id) return definitions[id] end }
local used, profileCount = {}, 0
local function textCheck(text, maximum)
    local _, words = text:gsub("%S+", "")
    check(text ~= "" and not text:find("[^ -~]") and words <= maximum and not used[text],
        "distinct bounded ASCII line: " .. text)
    used[text] = true
end
local function eventFor(folk)
    return { kind = "companion_died", sourceId = "fallen", targetId = "fallen",
        subjectFolk = folk, outcome = "died", at = game }
end
local function context()
    return { evidence = { known = true, direct = true, death = true, has_name = true },
        tokens = { name = "Clem" } }
end
local function agedPool(row, age, facts, actor)
    game = row.at + age
    return F.memorialPool(row, facts or context(), actor)
end
local function makeActor(key, x, name)
    local actor = T.actor(key, x, 1, { recruited = true })
    actor.name = name
    function actor:getDescriptor()
        return { getForename = function() return self.name end, getSurname = function() return "" end }
    end
    function actor:isAsleep() return self.asleep == true end
    local commands = SC.Commands.peek(actor)
    commands.recruited, commands.order, commands.behavior = true, "hold", "idle"
    commands.personality = "practical"
    return actor, commands
end

C.reset()
local speaker, commands = makeActor("sf-farewell-speaker", 2, "Clem")
for id in pairs(profiles) do
    profileCount = profileCount + 1
    D.reset(speaker)
    commands.folk = id
    local last = assert(F.lastWords(commands), id)
    check(#last == 2, "two terminal lines for " .. id)
    for _, line in ipairs(last) do textCheck(line, 18) end
    local ok, first = D.sayLastWords(speaker, "health")
    check(ok and (first == last[1] or first == last[2]), "real mortality hook chooses " .. id)
    local repeated, reason = D.sayLastWords(speaker, "zombies")
    check(not repeated and reason == "critical_words_already_spoken", "critical episode remains one-shot")
    wall = wall + 15000
    local said, second = D.sayLastWords(speaker, "health", nil, { force = true })
    check(said and second ~= first and (second == last[1] or second == last[2]),
        "next permitted episode can emit the second authored line")
    local event = eventFor(id)
    for _, age in ipairs({ 0, 7 * day }) do
        local pool = assert(agedPool(event, age), id)
        check(SC.DiaryText.validateCatalog(pool.packets), "standard memorial packet " .. id)
        local lines, proofs = SC.DiaryText.spokenCandidates(context(), pool.packets)
        check(#lines == 1 and proofs[lines[1][1]].usedTokens.name, "one named receipt for " .. id)
        textCheck(pool.packets[1].variants[1].text, 24)
    end
end
check(profileCount == 41 and not F.lastWords({ recruited = true, folk = "sleeping_it_off" }),
    "unqualified Sleeper and out-of-roster keys retain generic wording")
commands.folk = "duelist_clem_sutter"
D.reset(speaker)
speaker.asleep = true
local asleep, asleepReason = D.sayLastWords(speaker, "turning")
check(not asleep and asleepReason == "speaker_asleep", "sleeping actor cannot spend the turning line")
speaker.asleep = false
local said, turning = D.sayLastWords(speaker, "turning")
local clemWords = F.lastWords(commands)
check(said and (turning == clemWords[1] or turning == clemWords[2]), "awake turning line speaks")
local repeated, why = D.sayLastWords(speaker, "turning")
check(not repeated and why == "turning_words_already_spoken", "turning remains one-time")
local pinned, plea = D.sayLastWords(speaker, "pinned")
check(pinned and plea ~= clemWords[1] and plea ~= clemWords[2], "nonterminal pinned plea remains generic")
local couldRepeat, cooldown = D.sayLastWords(speaker, "pinned")
check(not couldRepeat and cooldown == "pinned_words_on_cooldown", "pinned cooldown survives")
commands.folk = nil
D.reset(speaker)
local ordinary, line = D.sayLastWords(speaker, "health")
check(ordinary and line ~= clemWords[1] and line ~= clemWords[2], "ordinary companion speaks original health fallback")

local event = eventFor("duelist_clem_sutter")
check(agedPool(event, -1) == nil, "future death cannot supply a memorial")
check(agedPool(event, 3 * day - 1).topic:find(".grief", 1, true), "grief lasts through first 72 hours")
check(not agedPool(event, 3 * day) and not agedPool(event, 7 * day - 1), "between day three and seven use ordinary remembrance")
check(agedPool(event, 7 * day).topic:find(".fond", 1, true), "warm wording unlocks at seven completed days")
local facts = context()
facts.evidence.direct = false
check(not agedPool(event, 7 * day, facts), "second-hand knowledge uses generic account")
facts = context()
facts.evidence.has_name = false
check(not agedPool(event, 0, facts), "missing name blocks memorial")
event.factsQuarantined = true
check(not agedPool(event, 0), "quarantined event cannot speak")
event.factsQuarantined, event.targetId = nil, "somebody-else"
check(not agedPool(event, 0), "mismatched deceased actor IDs cannot select a voice")
event.targetId, event.subjectFolk = event.sourceId, nil
check(not agedPool(event, 0), "older event with no exact voice proof keeps generic wording")

local captured, rows, withinCamp = {}, {}, true
local emit = D.emitResolved
D.emitResolved = function(actor, topic, utterance, options)
    local ok, result, receipt = emit(actor, topic, utterance, options)
    if ok then captured[#captured + 1] = { actor = actor, topic = topic, options = options } end
    return ok, result, receipt
end
SC.BaseLife.isInside = function() return withinCamp end
SC.Registry.records = function() return rows end
SC.ActionSupervisor.current = function() return { owner = "downtime", action = "read" } end
local _, _, advance = B._socialForTests()
local function tick()
    wall, game = wall + 5000, game + 120000
    SC_TEST_CLOCK = wall
    S.tick(wall)
end
local cases = 0
local function deathFixture()
    cases = cases + 1
    C.reset()
    SC.LifeEvents.reset()
    B.reset()
    D.reset()
    V.reset()
    R.reset()
    wall, game, captured, rows = 100000, 10 * day, {}, {}
    SC_TEST_CLOCK = wall
    local fallen, state = makeActor("sf-fallen-" .. cases, 2, "Clem")
    state.folk = "duelist_clem_sutter"
    local fallenRow = { id = U.idOf(fallen), actor = fallen, recruited = true }
    T.registry[fallenRow.id] = fallenRow
    for n = 1, 2 do
        local actor = makeActor("sf-witness-" .. cases .. "-" .. n, n + 2, "Witness")
        local record = { id = U.idOf(actor), actor = actor, recruited = true,
            runtime = { senses = { current = { immediateCount = 0, threatCount = 0, pressure = 0 } } } }
        rows[n], T.registry[record.id] = record, record
    end
    fallen.dead = true
    check(C.noteCompanionDeath(fallenRow), "normal death records the exact saved voice")
    local row = C.historyRows()[1]
    check(row and row.subjectFolk == state.folk and row.targetId == fallenRow.id,
        "death-specific identity survives ordinary ledger cleaning")
    local saved = C.export()
    check(C.restore(saved) and C.historyRow(row.id).subjectFolk == state.folk,
        "identity is preserved after export and restore")
    check(R.context(rows[1].actor, row).evidence.direct, "real witness has direct loss proof")
    S.tick(wall)
    return row
end

local function completeScene()
    for _ = 1, 16 do
        if not B._partyForTests().exchange then break end
        tick()
        advance(rows, wall)
    end
end
local row = deathFixture()
check(not B._sceneStartForTests(T.player, rows, wall, true), "authored opener retains stock calm wait")
for _ = 1, 6 do tick() B._sceneStartForTests(T.player, rows, wall, true) end
check(captured[1] and captured[1].topic:find(".grief", 1, true)
    and captured[1].options.eventId == row.id and captured[1].options.aboutDead,
    "real camp aftermath uses authored grief with a spoken receipt")
completeScene()
check(#captured == 4 and C.historyRow(row.id).aftermathDone, "normal aftermath cadence and completion preserved")
check(not F.memorialPool(row, R.context(captured[1].actor, row), captured[1].actor),
    "accepted line consumes this speaker's grief wording")
row = deathFixture()
withinCamp = false
B._sceneStartForTests(T.player, rows, wall, true)
for _ = 1, 6 do tick() B._sceneStartForTests(T.player, rows, wall, true) end
check(captured[1] and not captured[1].topic:find("folk_memorial", 1, true),
    "outside camp original aftermath remains available without authored swap")
completeScene()
row = deathFixture()
withinCamp = true
check(C.completeAftermath(row), "ordinary aftermath was already completed")
game = row.at + 7 * day
tick()
check(B._sceneStartForTests(T.player, rows, wall, false), "existing Recall camp scene can start after seven days")
check(captured[1] and captured[1].topic:find(".fond", 1, true)
    and captured[1].options.eventId == row.id, "real camp Recall uses warm wording for the proved subject: "..tostring(captured[1] and captured[1].topic))
completeScene()
check(#captured == 4, "generic reply, follow and close remain available after the unique warm opener")
D.emitResolved = emit
SC_TEST_REPORT = "FOLK_FAREWELLS_PASS checks=" .. checks
