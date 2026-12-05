-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local S, C, D, T, U = SC.Scenes, SC.Community, SC.Dialogue, SC.TestFixture, SC.GameplayUtil
local authored = SC.FolkSceneLines
local checks, case, wall, game = 0, 0, 100000, 240 * 3600000
local rows, actors, states, facts, captured = {}, {}, {}, {}, {}
local clem, hollis = "duelist_clem_sutter", "duchess_hollis_burkett"
local pest, bolt, morton = "doctor_pest", "bluegrass_bolt", "morton_buster"

local function check(value, description)
    checks = checks + 1
    assert(value, "folk scene check " .. checks .. ": " .. description)
end

function getTimestampMs() return wall end
function getGameTime()
    return {
        getWorldAgeHours = function() return game / 3600000 end,
        getMinutesPerDay = function() return 60 end,
        getHour = function() return math.floor(game / 3600000) % 24 end,
    }
end

local emit = D.emitResolved
D.emitResolved = function(actor, topic, line, options)
    local accepted, result, receipt = emit(actor, topic, line, options)
    if accepted then
        captured[#captured + 1] = { actor = actor, topic = topic, line = line,
            proof = options and options.packetProof, at = wall, nativeMillis = actor.nativeMillis }
    end
    return accepted, result, receipt
end
SC.BaseLife.isInside = function(actor) return actor.sceneCamp == true end
SC.FolkIdentity.evidence = function(actor) return facts[actor] or {} end
SC.Registry.records = function() return rows end
SC.ActionSupervisor.current = function(actor) return actor.sceneToken end
SC.UserOptions = { get = function() return "normal" end }
local movement = 0
SC.Navigation.request = function() movement = movement + 1 return false end

local function fresh(ids, content)
    case = case + 1
    wall, game = 100000, 240 * 3600000
    rows, actors, states, facts, captured = {}, {}, {}, {}, {}
    C.reset()
    SC.LifeEvents.reset()
    SC.Banter.reset()
    SC.VoiceMemory.reset()
    D.reset()
    SC.FolkSceneLines = content
    for n, folk in ipairs(ids) do
        local actor = T.actor("folk-scene-" .. case .. "-" .. n, n + 1, 1, { recruited = true })
        function actor:isAsleep() return false end
        function actor:emitCompanionSpeech(_, _, _, _, millis) self.nativeMillis = millis return true end
        actor.sceneCamp = true
        actor.sceneToken = { owner = "downtime", action = "read" }
        local commands = SC.Commands.peek(actor)
        commands.recruited, commands.order, commands.behavior = true, "hold", "idle"
        commands.folk, commands.personality = folk ~= "" and folk or nil, "cautious"
        local row = { id = U.idOf(actor), actor = actor, recruited = true,
            runtime = { senses = { current = { threatCount = 0, immediateCount = 0, pressure = 0 } } } }
        rows[n], actors[n], states[n], facts[actor] = row, actor, commands, {}
        T.registry[row.id] = row
    end
    S.tick(wall)
end

local function tick(ms, gameAdvance)
    wall = wall + ms
    game = game + (gameAdvance or ms * 24)
    S.tick(wall)
end

local function start(priority)
    local _, why = SC.Banter._sceneStartForTests(T.player, rows, wall, priority == true)
    return SC.Banter._partyForTests().exchange, why
end
local _, _, advance = SC.Banter._socialForTests()
local function finish()
    for _ = 1, 16 do
        if not SC.Banter._partyForTests().exchange then break end
        tick(5000)
        advance(rows, wall)
    end
end
local function nextSlot()
    for _ = 1, 51 do tick(6000) end
end

local personal = { cards = { [clem] = authored.cards[clem], [hollis] = authored.cards[hollis] } }
local rivalry
for _, card in ipairs(authored.pairs) do
    if card.id == "folk_pair_old_business" then rivalry = card break end
end
local pairOnly = { pairs = { rivalry } }
local duetOnly = { duet = authored.duet }
local function knowRival(actor)
    facts[actor].rival_joined = true
end

local function enableDeep(index)
    local commands = states[index]
    commands.reveals = { background = 7 }
    commands.trust, commands.bond = 100, 100
    local memory = C.voiceMemoryFor(U.idOf(actors[index]))
    memory.t = 100 * 86400000
end

-- Slot zero is reserved when a pair can really start a deep story.
local function pastDeepSlot(label)
    enableDeep(1)
    local scene = start()
    check(scene and scene.sceneKind == "background",
        label .. " leaves the slot to a real deep-background story")
    finish()
    nextSlot()
    captured = {}
end

local deepScene, deepCalls = SC.DeepBackground.scene, 0
SC.DeepBackground.scene = function(...)
    deepCalls = deepCalls + 1
    return deepScene(...)
end
fresh({ clem, hollis, "" }, personal)
enableDeep(1)
SC.VoiceMemory.noteKey(actors[1], "card:" .. personal.cards[clem].id)
tick(6000, 25 * 3600000)
local scene = start()
check(scene and scene.sceneKind == "background" and deepCalls > 0,
    "a waiting folk card leaves the first slot of six to the deep-background stories")
finish()
captured = {}
nextSlot()
scene = start()
check(scene and scene.sceneKind == "folk_personal" and scene.first == actors[2] and scene.branch == "pushback",
    "the least-heard folk opens the scene and the listener's ordinary reply logic stays in control")
finish()
check(#captured == 4 and captured[1].actor == actors[2] and captured[3].actor == actors[2]
    and captured[2].actor == scene.second and captured[4].actor == scene.second
    and captured[1].proof and scene.status == "finished", "the four credited actor turns use the normal speech receipts")
check(not start(), "personal scenes share the normal two-hour and three-minute cadence")
local kinds, openers = { [1] = scene.sceneKind }, { [1] = scene.first }
local followed = { [scene.first] = captured[3].line }
for slot = 2, 7 do
    nextSlot()
    local reason
    local before, base = deepCalls, #captured
    scene, reason = start()
    check(scene ~= nil, "ordinary camp slot remains available: " .. tostring(reason) .. " at " .. tostring(S.clock()))
    kinds[slot], openers[slot] = scene.sceneKind, scene.first
    if slot == 6 then
        check(deepCalls > before and scene.sceneKind == "background",
            "the seventh scene's slot again goes to a real deep-background story")
    end
    finish()
    if scene.sceneKind == "folk_personal" then followed[scene.first] = captured[base + 3].line end
end
check(kinds[4] == "folk_personal" and openers[4] == actors[1],
    "the other folk's own card takes the next personal slot")
check(kinds[2] ~= "folk_personal" and kinds[3] ~= "folk_personal"
    and kinds[5] ~= "folk_personal" and kinds[6] ~= "folk_personal",
    "personal scenes replace at most two of six eligible ordinary slots")
check(kinds[7] ~= "folk_personal", "each person's card waits a day before it is told again")
tick(6000, 25 * 3600000)
local nextDay
for _ = 1, 3 do
    nextSlot()
    local base = #captured
    scene = start()
    check(scene ~= nil, "camp slot after a day")
    finish()
    if not nextDay and scene.sceneKind == "folk_personal" then
        nextDay = true
        check(followed[scene.first] and captured[base + 3] and captured[base + 3].actor == scene.first
            and captured[base + 3].line ~= followed[scene.first],
            "the same reply the next day draws the other follow wording")
    end
end
check(nextDay, "the personal cards return the next day")
SC.DeepBackground.scene = deepScene

fresh({ bolt, pest }, pairOnly)
knowRival(actors[1])
knowRival(actors[2])
local sceneWithoutStory = start()
check(sceneWithoutStory and sceneWithoutStory.sceneKind == "folk_pair",
    "an ordinary slot is available when the healthy camp pair has no deep story to tell")

fresh({ bolt, pest }, pairOnly)
knowRival(actors[1])
knowRival(actors[2])
check(not start(true), "the paired scene does not enter the aftermath or requested-argument queue")
pastDeepSlot("a waiting rival pair")
scene = start()
check(scene and scene.sceneKind == "folk_pair" and captured[1].actor == actors[1]
    and #captured[1].proof.requires == 2, "exact joined rivals take an ordinary slot without presuming mediation history")
finish()
check(scene.status == "finished" and captured[2].actor == actors[2], "second rival speaks their own turn")

SC.VoiceMemory.reset()
nextSlot()
scene = start()
check(scene and scene.sceneKind ~= "folk_pair", "paired exchange stays on cooldown across memory cache rebuild")
finish()
tick(6000, 25 * 3600000)
nextSlot()
scene = start()
check(scene and scene.sceneKind == "folk_pair", "paired scene is available again the next day")
facts[actors[2]].rival_joined = nil
tick(3000)
advance(rows, wall)
check(scene.status == "interrupted" and scene.abortReason == "scene_evidence_missing",
    "a stale or missing participant fact interrupts the outstanding turns")

fresh({ bolt, pest }, pairOnly)
knowRival(actors[1])
pastDeepSlot("a half-known rival pair")
scene = start()
check(scene and scene.sceneKind ~= "folk_pair", "one speaker cannot satisfy both role-specific facts")

fresh({ bolt, pest }, pairOnly)
knowRival(actors[1])
knowRival(actors[2])
pastDeepSlot("a rival pair before one leaves camp")
actors[2].sceneCamp = false
scene = start()
check(not scene or scene.sceneKind ~= "folk_pair", "both exact speakers must be in camp")

local nativeCanSee = U.canSee
local blockedSlots = {}
for _, obstruction in ipairs({ "distance", "visibility" }) do
    for slot = 0, 5 do
        fresh({ morton, "" }, duetOnly)
        -- Real completed scenes seed the same selection counter the live
        -- scheduler uses. Morton cannot spend his daily duet during setup.
        for _ = 1, slot do
            check(start(), "ordinary scene advances to the requested selection position")
            finish()
            nextSlot()
        end
        if obstruction == "distance" then
            actors[1].getX = function() return -6 end
            actors[2].getX = function() return 6 end
        else
            U.canSee = function(observer, target)
                if (observer == actors[1] and target == actors[2])
                    or (observer == actors[2] and target == actors[1]) then return false end
                return nativeCanSee(observer, target)
            end
        end
        local quiet = SC.Banter._sceneHostForTests().quiet
        check(quiet(rows[1], T.player, wall, 14) and quiet(rows[2], T.player, wall, 14),
            "both fellows independently qualify as quiet camp speakers")
        facts[actors[1]].buster_held = true
        local available
        for _ = 1, 4 do
            available = start()
            if available then break end
            tick(5000)
        end
        if not available or available.sceneKind ~= "folk_duet" then
            blockedSlots[#blockedSlots + 1] = obstruction .. "/" .. slot
        end
        U.canSee = nativeCanSee
    end
end
check(#blockedSlots == 0, "unpairable neighbors cannot block the duet at any selection position: "
    .. table.concat(blockedSlots, ", "))

fresh({ morton, clem }, duetOnly)
enableDeep(2)
facts[actors[1]].buster_held = true
local reserved = start()
check(reserved and reserved.sceneKind == "background" and reserved.first == actors[2],
    "a usable deep story keeps the reserved slot even with a ready duet and Morton first in the roster")
finish()
nextSlot()
check(start().sceneKind == "folk_duet", "a deferred duet stays available in the next personal slot")
fresh({ morton, clem, hollis, "" }, duetOnly)
enableDeep(2)
enableDeep(3)
facts[actors[1]].buster_held = true
for _, actor in ipairs(actors) do actor.sceneToken = nil end
local unavailablePose = SC.Banter._sceneHostForTests()
local poseAttempts = 0
unavailablePose.face = function()
    poseAttempts = poseAttempts + 1
    return false
end
local eligibleDeep, ordinaryPair = SC.DeepBackground.scene(actors[2], states[2]), SC.SceneLines.cards[1]
local failed, failureReason = S._startForTests({ actor = actors[1], freeToFace = true },
    { actor = actors[2], freeToFace = true }, nil, ordinaryPair, T.player, wall, unavailablePose)
check(eligibleDeep and not failed and failureReason == "scene_pose_unavailable", "the ready deep speaker has a pairing that can fail to take its pose")
poseAttempts = 0
local fallback = S.tryStart(T.player, rows, wall, unavailablePose, false)
check(fallback and fallback.sceneKind == "folk_duet" and poseAttempts == 3,
    "at most two deep and one ordinary pose attempts precede the eligible duet")

fresh({ morton }, duetOnly)
facts[actors[1]].buster_held = true
local recentDeaths = C.recentDeaths
C.recentDeaths = function() return { { startedAt = game } } end
check(not start(), "mourning still suppresses the independently eligible duet")
C.recentDeaths = recentDeaths
fresh({ morton }, duetOnly)
check(not start(), "unverified puppet does not speak")
facts[actors[1]].buster_held = true
scene = start()
check(scene and scene.sceneKind == "folk_duet" and #scene.roles == 1 and #captured == 1
    and captured[1].line:find("^Morton: ") and captured[1].nativeMillis == 3000,
    "a lone Morton can open a physical two-beat puppet exchange with short labelled speech")
tick(2999)
advance(rows, wall)
check(#captured == 1 and scene.status == "running", "Buster stays queued until the three-second boundary")
tick(1)
advance(rows, wall)
check(scene.status == "finished" and #captured == 2 and captured[2].actor == captured[1].actor
    and captured[2].line:find("^Buster: ") and captured[2].at - captured[1].at == 3000
    and captured[2].nativeMillis == U.speechDisplayMillis(captured[2].line),
    "the same real actor answers as Buster after three seconds with the normal reading duration")
SC.VoiceMemory.reset()
nextSlot()
check(not start(), "a lone Morton cannot occupy every ordinary slot with the same duet")
tick(6000, 25 * 3600000)
check(start() ~= nil, "the duet is available again the next day")

for _, interruption in ipairs({ "item", "order", "camp", "other_speech", "duty" }) do
    fresh({ morton }, duetOnly)
    facts[actors[1]].buster_held = true
    scene = start()
    check(scene ~= nil, "prepare a puppet interruption")
    if interruption == "item" then facts[actors[1]].buster_held = false
    elseif interruption == "order" then states[1].commandSerial = 100
    elseif interruption == "camp" then actors[1].sceneCamp = false
    elseif interruption == "other_speech" then D.emitResolved(actors[1], "test.other_speech", "A different line.")
    else actors[1].sceneToken = {owner = "base", action = "haul"} end
    local already = #captured
    tick(3000)
    advance(rows, wall)
    check(scene.status == "interrupted" and #captured == already and not SC.Banter._partyForTests().exchange,
        interruption .. " clears the queued puppet answer")
end
check(movement == 0, "authored scenes never request movement")

local ids, total = {}, 0
for folk, card in pairs(authored.cards) do
    total = total + 1
    check(SC.FolkVoiceLines[folk] and type(card.id) == "string" and not ids[card.id],
        "every individual card has an exact roster entry and a unique memory key")
    ids[card.id] = true
    check(#card.open >= 3 and #card.close >= 2, "the authored opener and close have variants")
    for _, tag in ipairs({ "agree", "tease", "pushback", "comfort", "deflect" }) do
        check(#card.replies[tag] >= 2 and #card.follows[tag] >= 2 and card.follows[tag][1] ~= card.follows[tag][2],
            "every ordinary reply shape has two different follows, so a daily card does not repeat word for word")
    end
end
check(total == 41, "all 41 recruitable folk have an authored card")
for _, pair in ipairs(authored.pairs) do
    check(not ids[pair.id] and #pair.roles == 2 and #pair.beats >= 3 and #pair.beats <= 6,
        "paired scene has unique identity and uses the standard packet bounds")
    ids[pair.id] = true
    for _, role in ipairs(pair.roles) do
        for _, folk in ipairs(type(role) == "table" and role or { role }) do
            check(SC.FolkVoiceLines[folk] ~= nil, "paired speakers are exact real roster entries")
        end
    end
end
check(#authored.pairs >= 6 and authored.duet and #authored.duet.beats == 2
    and authored.duet.beats[1].speaker == "Morton" and authored.duet.beats[2].speaker == "Buster",
    "the paired set and the attributed puppet exchange are present")
SC.FolkSceneLines = authored
SC_TEST_REPORT = "FOLK_SCENES_PASS checks=" .. checks .. " cards=" .. total .. " pairs=" .. #authored.pairs
