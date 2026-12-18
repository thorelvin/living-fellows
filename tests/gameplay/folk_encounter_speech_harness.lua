-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local T, D, V, U = SC.TestFixture, SC.Dialogue, SC.VoiceMemory, SC.GameplayUtil
local Oddballs, Corey = SC.Oddballs, SC.OddballCorey
local id = "fan_corey_biggs"
local intro = "I saw what you did back there. Incredible. I'm writing it down."
local cleanOpening = "That was one heck of a chapter. Call it "
local strongOpening = "That was one hell of a chapter. Call it "
local checks = 0

local function check(condition, description)
    checks = checks + 1
    assert(condition, "Folk encounter speech check " .. checks .. ": " .. description)
end

local function setProfanity(enabled)
    check(SC.Config.refreshSandbox({ LivingFellows = { ProfanityEnabled = enabled } })
        and U.config("profanityEnabled") == enabled, "sandbox updates profanity immediately")
end

local function speakerFor(key)
    local actor = T.actor(key, 3, 1, { recruited = true })
    local record = { id = key, actor = actor, recruited = true }
    SC.Commands.peek(actor).recruited = true
    T.registry[key] = record
    function actor:emitCompanionSpeech(line, _, _, _, millis)
        self.nativeAttempts = (self.nativeAttempts or 0) + 1
        if self.rejectSpeech then return false end
        self.nativeLine, self.nativeMillis = line, millis
        return true
    end
    return actor, record
end

local function checkSpeech(actor, topic, line)
    local duration = U.speechDisplayMillis(line)
    check(actor.nativeLine == line and actor.nativeMillis == duration,
        "the original line uses its ordinary native overhead duration")
    check(D.lastSpokenAt(actor) == T.clock and D.lastSpokenTopic(actor) == topic,
        "the scheduler records the spoken beat")
    check(D.lastDisplayUntil(actor) == T.clock + duration,
        "the scheduler records the overhead deadline")
    check(V.count(actor, line) == 1, "the accepted line enters real voice memory once")
end

SC.Community.reset()
V.reset()
D.reset()
T.clock = 100000
check(type(Oddballs.say) == "function", "the public Folk speech entry point is loaded")
local actor, record = speakerFor("folk-encounter-speech")
local options = { id = id, beat = "speech_fixture" }
local topic = "folk." .. id .. "." .. options.beat
local quiet = U.config("banterSpeakerQuietMs")

check(SC.Banter.availableSpeaker(record, T.player, T.clock, 8) ~= nil,
    "the idle companion can speak initially")
check(Oddballs.say(actor, intro, options) == true, "the encounter accepts an ordinary line")
checkSpeech(actor, topic, intro)
check(SC.Banter.availableSpeaker(record, T.player, T.clock, 8) == nil
    and SC.Banter.availableSpeaker(record, T.player, T.clock + quiet - 1, 8) == nil,
    "Banter observes the quiet period after an encounter line")
check(SC.Banter.availableSpeaker(record, T.player, T.clock + quiet, 8) ~= nil,
    "Banter can use the speaker when the quiet period ends")

local alternate = "I thought you were better than that."
check(SC.Community.restore(SC.Community.export()), "the voice memory document reloads")
V.reset()
local remaining = V.filter(actor, topic, { intro, alternate }, function(line) return line end, 2, true)
check(#remaining == 1 and remaining[1] == alternate,
    "the real repeat selector excludes the heard encounter line after reload")

local priorTime, priorDeadline, priorAttempts = D.lastSpokenAt(actor),
    D.lastDisplayUntil(actor), actor.nativeAttempts
T.clock = T.clock + quiet + 1
actor.rejectSpeech = true
check(Oddballs.say(actor, alternate, { id = id, beat = "rejected_fixture" }) == false
    and actor.nativeAttempts == priorAttempts + 1, "native refusal is returned without replay")
actor.rejectSpeech, actor.asleep = false, true
check(Oddballs.say(actor, alternate, { id = id, beat = "sleeping_fixture" }) == false
    and actor.nativeAttempts == priorAttempts + 1, "sleeping companions never attempt native speech")
check(D.lastSpokenAt(actor) == priorTime and D.lastDisplayUntil(actor) == priorDeadline
    and D.lastSpokenTopic(actor) == topic and V.count(actor, alternate) == 0,
    "refusal and sleep leave the prior speech receipt and memory intact")
actor.asleep = false

setProfanity(false)
local named = { strongOpening, clean = cleanOpening }
local namedOptions = { id = id, beat = "named_variant_fixture" }
check(Oddballs.say(actor, named, namedOptions) == true, "the named clean twin is accepted")
checkSpeech(actor, "folk." .. id .. "." .. namedOptions.beat, cleanOpening)
check(V.count(actor, strongOpening) == 0, "the unspoken strong twin stays out of memory")

setProfanity(true)
T.clock = T.clock + quiet
local positional = { strongOpening, cleanOpening }
local positionalOptions = { id = id, beat = "positional_variant_fixture" }
check(Oddballs.say(actor, positional, positionalOptions) == true, "the requested strong twin is accepted")
checkSpeech(actor, "folk." .. id .. "." .. positionalOptions.beat, strongOpening)
local second = speakerFor("folk-encounter-positional")
setProfanity(false)
check(Oddballs.say(second, positional, positionalOptions) == true, "the positional clean twin is accepted")
checkSpeech(second, "folk." .. id .. "." .. positionalOptions.beat, cleanOpening)

-- Exercise genuine authored call sites in addition to the shared entry point.
local corey = speakerFor("folk-encounter-corey")
local story = { id = id, stage = "following" }
local group = { id = "folk-encounter-corey-group", oddball = story,
    members = { { actorId = corey.id } } }
T.clock = T.clock + quiet
check(Corey.pulse(group, T.player) and story.greeted == true and group.discovered == true,
    "Corey still introduces himself when close to the player")
checkSpeech(corey, "folk." .. id .. ".witnessed_kill", intro)

local zombie = T.zombie(3, 1)
local title = Corey.describeKill(T.player, zombie)
for _, enabled in ipairs({ false, true }) do
    setProfanity(enabled)
    T.clock = T.clock + quiet
    story.tales = {}
    for i = 1, 12 do story.tales[i] = title end
    story.witnessedKillCount, story.diaryOpeningIndex = 17, 5
    check(Corey.noteKill(group, T.player, zombie)
        and story.witnessedKillCount == 18 and #story.tales == 12
        and story.diaryOpeningIndex == 6, "the witnessed kill still advances the same capped diary milestone")
    checkSpeech(corey, "folk." .. id .. ".kill_story",
        (enabled and strongOpening or cleanOpening) .. title .. ".")
end

-- Voice memory keeps 64 rows for the whole save and never frees one. Unrecruited
-- folk speakers must leave those rows to companions, so a companion recruited
-- after many encounters still keeps the lines it says and its days together.
SC.Community.reset()
V.reset()
D.reset()
T.clock = T.clock + quiet
local strangerTopic = "folk." .. id .. ".stranger_fixture"
local accepted, recorded = 0, 0
for n = 1, 64 do
    local stranger = T.actor("folk-encounter-stranger-" .. n, 3, 1)
    function stranger:emitCompanionSpeech() return true end
    if n % 2 == 1 then
        -- Half carry their encounter's command state; half have none yet.
        local state = SC.Commands.peek(stranger)
        state.recruited, state.factionId = false, "folk-encounter-group-" .. n
    end
    if Oddballs.say(stranger, "Stranger line " .. n, { id = id, beat = "stranger_fixture" }) == true then
        accepted = accepted + 1
    end
    if D.lastSpokenAt(stranger) == T.clock and D.lastSpokenTopic(stranger) == strangerTopic then
        recorded = recorded + 1
    end
end
check(accepted == 64 and recorded == 64,
    "unrecruited folk lines are spoken and recorded for the scheduler")
local recruit = speakerFor("folk-encounter-late-recruit")
check(Oddballs.say(recruit, intro, options) == true,
    "a companion recruited after 64 folk speakers can speak")
checkSpeech(recruit, topic, intro)
SC.VoiceMemory.observeTogether(recruit, true)
T.clock = T.clock + 1800000
SC.VoiceMemory.observeTogether(recruit, true)
check(math.abs(V.daysTogether(recruit) - 1800000 / 86400000) < 1e-9,
    "the late recruit's time together is kept")

SC_TEST_REPORT = "FOLK_ENCOUNTER_SPEECH_PASS checks=" .. checks
