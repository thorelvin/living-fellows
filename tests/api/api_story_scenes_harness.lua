-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local F, U, Host, Scenes = SC.TestFixture, SC.GameplayUtil, SC.ApiHost, SC.AddonScenes
local checks = 0
function require() return true end
local function check(value, message)
    assert(value, message)
    checks = checks + 1
end

local owner = assert(SC.API.addon({ id = "story.one", name = "Story one", version = "1", api = "1.4" }))
local other = assert(SC.API.addon({ id = "story.two", name = "Story two", version = "1", api = "1.4" }))
local legacy = assert(SC.API.addon({ id = "story.old", name = "Story old", version = "1", api = "1.3" }))
local seen, leaked = {}, 0
check(owner.events.on("scene.finished", function(result) seen[#seen + 1] = result end), "owner subscribes")
check(other.events.on("scene.finished", function() leaked = leaked + 1 end), "second owner subscribes")
check(not legacy.events.on("scene.finished", function() end)
    and not legacy.people.say and not legacy.people.playScene and not legacy.people.stopScene
    and not legacy.people.sceneStatus and not legacy.companions.remember, "1.3 handle unchanged")
local ok, why = owner.people.say("sc-jack", "Before the world")
check(ok == false and why == "api_unavailable", "say unavailable before world start")
SC.State = { active = false }
assert(Host.seal())
SC.State.active = true
local deliver
Host.startRuntime({
    lowestStockPriority = function() return 2 end,
    register = function(_, _, _, callback) deliver = callback; return true end,
    unregister = function() deliver = nil; return true end,
}, { preciseNowMs = function() return 0 end })
local function drain()
    for _ = 1, 20 do
        if not deliver then return end
        local _, _, more = deliver(nil, 1000)
        if not more then return end
    end
end

local wake
SC.Scheduler = { setEnabled = function(name, enabled)
    if name == "addon-scenes" then wake = enabled end
end }
local function pulse(ms)
    SC_TEST_CLOCK = SC_TEST_CLOCK + (ms or 0)
    Scenes.pulse()
end

-- Time as it passes in the game: a pulse every 250 ms, none while paused.
local function wait(ms)
    while ms > 250 do pulse(250); ms = ms - 250 end
    pulse(ms)
end

-- The PC's clock runs on through a pause; LF's play clock stands still.
local pausedMs = 0
U.playMs = function() return SC_TEST_CLOCK - pausedMs end
local function pause(ms)
    pausedMs = pausedMs + ms
    pulse(ms)
end

F.makeSquare(10, 10, 0)
local player = F.actor("player", 10, 10)
function getSpecificPlayer() return player end
local function person(id, source, folk)
    local actor = F.actor(id, 10, 10)
    local record = { id = id, actor = actor, recruited = not source, source = source,
        folk = folk, state = {}, runtime = {} }
    F.registry[id] = record
    function actor:faceThisObject(target) self.facing = target end
    function actor:isMoving() return self.moving == true end
    function actor:isAsleep() return self.asleep == true end
    function actor:isSitOnGround() return self.sitting == true end
    return record, actor
end
local jack, j = person("sc-jack")
local maria, m = person("sc-maria", "story.one", true)
local stranger = person("sc-stranger", "story.two")
local household = person("sc-house", "story.one")
local bandit = person("sc-bandit", "story.one")
SC.PeopleStrangers = {
    source = function(record) return record.source end,
    is = function(record) return record == stranger end,
    isFolk = function(record) return record.folk == true end,
}
local said, thoughts, emotes, facts = {}, {}, {}, {}
U.say = function(actor, line)
    if actor.refuseSpeech then return false end
    said[#said + 1] = { actor = actor, line = line, at = SC_TEST_CLOCK }
    return true
end
SC.Senses.cached = function(actor) return facts[actor] end
SC.Relationship.playEmote = function(actor, name) emotes[#emotes + 1] = { actor, name }; return true end
HaloTextHelper = { addText = function(actor, line) thoughts[#thoughts + 1] = { actor, line } end }
SCBridge = {
    addonEnglishText = function(key) if key == "UI_Gate" then return "Close it." end end,
    addonLocaleText = function(key) if key == "UI_Gate" then return "Lock it." end end,
}
local function refusal(value, expected, field, actual, path)
    check(not value and actual == expected and path == field, "expected " .. expected .. " at "
        .. tostring(field) .. ", got " .. tostring(actual) .. " at " .. tostring(path))
end
local function sayRefused(id, line, expected, field)
    local value, reason, path = owner.people.say(id, line)
    refusal(value, expected, field, reason, path)
end
sayRefused(jack.id, string.rep("x", 190), "say_invalid", "text")
sayRefused(stranger.id, "Wait.", "person_not_found")
sayRefused(household.id, "Wait.", "person_not_found")
sayRefused(bandit.id, "Wait.", "person_not_found")
j.asleep = true
sayRefused(jack.id, "Wait.", "person_unavailable")
j.asleep = false
SC.HomeTrip = { isMemberId = function(id) return id == jack.id end }
local tripSay, tripReason = owner.people.say(jack.id, "Wait.")
check(tripSay == false and tripReason == "person_unavailable", "say refuses someone on a trip")
SC.HomeTrip = nil
local square = j.square
j.square = nil
sayRefused(jack.id, "Wait.", "person_unavailable")
j.square, j.refuseSpeech = square, true
sayRefused(jack.id, "Wait.", "person_unavailable")
j.refuseSpeech = false
facts[j] = { immediateCount = 1 }
check(owner.people.say(jack.id, "Behind you!") == true and said[#said].line == "Behind you!", "say permits danger")
check(SC.Banter._partyForTests().lastFlavorAt == SC_TEST_CLOCK, "say spends chatter budget")
sayRefused(jack.id, "Wait.", "speech_cooldown")
facts[j] = nil
check(owner.people.say(maria.id, { translate = "UI_Gate" }) and said[#said].line == "Lock it.",
    "say permits an owned Folk and resolves its line")
check(other.people.say(stranger.id, "My line."), "say permits an owned stranger")

local function scene(beat, id)
    return { people = { jack = id or jack.id }, beats = { beat or { wait = 0.5 } } }
end
local function rejects(raw, expected, path, addon, callback)
    local handle, reason, field = (addon or owner).people.playScene(raw, callback)
    refusal(handle, expected, path, reason, field)
end
rejects(false, "scene_invalid", "scene")
rejects({ extra = true }, "scene_invalid", "scene.extra")
rejects({ people = {} }, "scene_invalid", "people")
rejects({ people = { ["Bad Name"] = jack.id } }, "scene_invalid", "people.Bad Name")
rejects(scene(nil, ""), "scene_invalid", "people.jack")
rejects({ people = { jack = jack.id, maria = jack.id } }, "scene_invalid", "people.maria")
rejects({ people = { jack = jack.id }, beats = {} }, "scene_invalid", "beats")
rejects(scene(false), "scene_invalid", "onFinished", owner, false)
for _, from in ipairs({ 0, 3, 1.5, "1", false }) do
    local late = scene()
    late.from = from
    rejects(late, "scene_invalid", "from")
end
rejects(scene(7), "scene_invalid", "beats[1]")
rejects(scene({ extra = true }), "scene_invalid", "beats[1].extra")
rejects(scene({}), "scene_invalid", "beats[1]")
rejects(scene({ wait = 0 / 0 }), "scene_invalid", "beats[1].wait")
rejects(scene({ say = "Say." }), "scene_invalid", "beats[1].who")
rejects(scene({ who = "jack" }), "scene_invalid", "beats[1].who")
rejects(scene({ who = "jack", say = { translate = "UI_Missing" } }), "scene_invalid", "beats[1].say")
rejects(scene({ who = "jack", emote = "unknown" }), "scene_invalid", "beats[1].emote")
rejects(scene({ think = "Think.", who = "jack" }), "scene_invalid", "beats[1].think")
rejects(scene({ think = false }), "scene_invalid", "beats[1].think")
local invalidLate = scene({ who = "jack", say = "Never spoken." })
invalidLate.beats[2] = { wait = 61 }
rejects(invalidLate, "scene_invalid", "beats[2].wait")
check(not Scenes.isRunning() and #said == 3, "invalid late beat starts no part of the scene")

rejects(scene(nil, stranger.id), "person_not_found")
-- An escort marks its stranger recruited; they still belong to the add-on that brought them.
local peopleEscort = SC.PeopleEscort
SC.PeopleEscort = { isEscorted = function(record) return record == stranger end }
stranger.recruited = true
rejects(scene(nil, stranger.id), "person_not_found")
sayRefused(stranger.id, "Wait.", "person_not_found")
local escorted = assert(other.people.playScene(scene(nil, stranger.id)))
check(other.people.sceneStatus(escorted) == "pending", "the escorting add-on may still use its own stranger")
assert(other.people.stopScene(escorted))
drain()
check(leaked == 1 and #seen == 0, "only the escorting add-on hears of it")
leaked = 0
SC.PeopleEscort, stranger.recruited = peopleEscort, false
j.vehicle = {}
rejects(scene(), "person_unavailable")
j.vehicle = nil
facts[j] = { humanThreat = {} }
rejects(scene(), "danger_nearby")
facts[j] = nil
local pair = { people = { maria = maria.id, jack = jack.id }, beats = { { wait = 0.5 } } }
local distance, sameFloor = U.distance, U.sameFloor
local mx, mz, px, pz = 10, 0, 10, 0
local function position(actor)
    if actor == m then return mx, mz end
    if actor == player then return px, pz end
    return 10, 0
end
U.distance = function(a, b) return math.abs(position(a) - position(b)) end
U.sameFloor = function(a, b)
    local _, az = position(a)
    local _, bz = position(b)
    return az == bz
end
mx = 23
rejects(pair, "person_too_far")
mx, px = 10, 31
rejects(pair, "player_too_far")
px = 10
function player:isAsleep() return self.asleep == true end
player.asleep = true
rejects(pair, "player_unavailable")
player.asleep = false

local cancel = 0
local party = SC.Banter._partyForTests()
local positioning = SC.Positioning
local function talk(actor) return positioning.activeConversation(actor) end
-- The decision loop is not running here, so everyone has stopped at once.
local windingDown = false
local beginConversation = positioning.beginConversation
positioning.beginConversation = function(actor, partner, options)
    local accepted, reason = beginConversation(actor, partner, options)
    if accepted and options.stay then talk(actor).settled = not windingDown end
    return accepted, reason
end
local function held(actor, partner)
    local current = talk(actor)
    return current ~= nil and current.stay == true and current.partner == partner
end
for _, pose in ipairs({ { j, m }, { m, j } }) do
    assert(positioning.beginConversation(pose[1], pose[2], { exchangeId = "fixture", timeoutMs = 600000,
        onCancel = function() cancel = cancel + 1 end }))
end
party.exchange = { id = "fixture", first = j, second = m, faceToFace = true }
facts[j] = { threatCount = 1 }
rejects(pair, "danger_nearby")
facts[j] = nil
check(party.exchange and cancel == 0, "a refused scene leaves a stock exchange alone")

pulse(10000)
local beatSource = { who = "maria", say = { translate = "UI_Gate" }, emote = "shrug" }
local authored = { people = pair.people, beats = {
    { who = "jack", say = "Open." }, beatSource, { wait = 2 },
    { think = "That's settled." }, { who = "jack", emote = "no" },
} }
local startLines, result, nextHandle = #said
local published, publish = {}, SC.Lifecycle.publishSceneFinished
SC.Lifecycle.publishSceneFinished = function(addon, sceneHandle, outcome, reason, beat)
    publish(addon, sceneHandle, outcome, reason, beat)
    published[sceneHandle] = true
end
local preEvents = #seen
local function ending(payload)
    local state, reason, beat = owner.people.sceneStatus(payload.handle)
    check(state == "finished" and reason == nil and beat == 5, "natural status written before callback")
    check(published[payload.handle] and #seen == preEvents and deliver ~= nil,
        "event queued before natural callback")
    result = payload
    payload.beat = 100
    nextHandle = assert(owner.people.playScene(scene()))
end
drain()
preEvents = #seen
local handle = assert(owner.people.playScene(authored, ending))
check(cancel == 2 and not party.exchange, "stock exchange releases its positions before the scene")
check(wake and #said == startLines and result == nil, "first beat runs on the next pulse")
check(string.find(handle, "^lf%-scene:%d+:%d+$") ~= nil, "the handle names its session: " .. handle)
check(other.people.sceneStatus(handle) == nil and not other.people.stopScene(handle), "scene handles are owner-only")
check(select(2, owner.people.stopScene("missing")) == "scene_not_found", "unknown stop is refused")
rejects(scene(), "person_busy", nil, other)
sayRefused(jack.id, "Wait.", "person_busy")
beatSource.say.translate = "UI_Missing"
authored.beats[1].say = "Changed."
local _, banterReason = SC.Banter.update(player, {}, SC_TEST_CLOCK)
check(banterReason == "banter_paused", "banter starts nothing while a scene runs")
pulse()
check(said[#said].line == "Open." and held(j, m) and held(m, j)
    and SC.Banter._partyForTests().lastFlavorAt == SC_TEST_CLOCK, "copy, facing and shared chatter budget")
pulse(2499)
check(#said == startLines + 1, "minimum line pace")
local actualWork = SC.ActionSupervisor.peekOwner
SC.ActionSupervisor.peekOwner = function(actor) if actor == m then return {} end return actualWork(actor) end
pulse(1)
check(#said == startLines + 2 and said[#said].line == "Lock it." and #emotes == 0,
    "someone still at work speaks and skips the emote")
SC.ActionSupervisor.peekOwner = actualWork
pulse(60000)
check(select(3, owner.people.sceneStatus(handle)) == 3 and #thoughts == 0, "slow frame never catches up")
pulse(4499)
check(#thoughts == 0, "explicit wait is added to the beat pace")
pulse(1)
check(thoughts[1][1] == player and thoughts[1][2] == "That's settled.", "thought appears over player")
pulse(2500)
check(#emotes == 1 and emotes[1][2] == "no", "emote-only beat plays")
pulse(2499)
check(result == nil, "scene finishes after final pace")
pulse(1)
check(result and nextHandle and select(3, owner.people.sceneStatus(nextHandle)) == 0,
    "callback can start the next scene without advancing it")
check(select(3, owner.people.sceneStatus(handle)) == 5, "callback cannot change the ending record")
drain()
check(seen[#seen] and seen[#seen].beat == 5 and seen[#seen].outcome == "finished" and leaked == 0,
    "natural event is copied and owner-only")
assert(owner.people.stopScene(nextHandle))
drain()

local function interruption(reason, change, restore)
    local payload
    local current = assert(owner.people.playScene(pair, function(row) payload = row end))
    pulse()
    change()
    pulse(250)
    restore()
    local outcome, why, beat = owner.people.sceneStatus(current)
    check(outcome == "interrupted" and why == reason and beat == 1 and payload.reason == reason,
        "interrupt at beat 1 with " .. reason)
    drain()
    local event = seen[#seen]
    check(event.handle == current and event.reason == reason and event.beat == 1, "scene.finished tells " .. reason)
end
interruption("danger_nearby", function() facts[m] = { threatCount = 1 } end, function() facts[m] = nil end)
local body = F.actor("sc-maria-again", 10, 10)
interruption("person_unavailable", function() maria.actor = body end, function() maria.actor = m end)
-- An alarm somebody answers, before they see anything themselves.
local decision = SC.Decision
for _, kind in ipairs({ "alert", "base_alert" }) do
    interruption("danger_nearby", function()
        SC.Decision = { peek = function(actor) return { current = actor == m and kind or "conversation" } end }
    end, function() SC.Decision = decision end)
end
interruption("person_unavailable", function() m.asleep = true end, function() m.asleep = false end)
-- What SCCommands does with every order: LF's conversations give way to it.
interruption("order_changed", function()
    positioning.cancelConversation(m, "conversation_interrupted_by_order")
end, function() check(not talk(m) and not talk(j), "an order lets everyone go") end)
-- LF's own Talk: still walking over, and answered on the spot between two pulses.
interruption("person_busy", function()
    assert(positioning.beginConversation(j, player, { action = "opinion", timeoutMs = 30000 }))
end, function()
    check(talk(j) and talk(j).action == "opinion", "ending a scene leaves the player's Talk alone")
    positioning.cancelConversation(j)
end)
interruption("person_busy", function()
    assert(positioning.beginConversation(j, player, { action = "opinion", timeoutMs = 30000 }))
    positioning.cancelConversation(j)
end, function() end)
interruption("person_too_far", function() mx = 27 end, function() mx = 10 end)
interruption("player_too_far", function() px = 41 end, function() px = 10 end)
interruption("player_unavailable", function() player.asleep = true end, function() player.asleep = false end)
interruption("player_too_far", function() pz = 1 end, function() pz = 0 end)
interruption("person_too_far", function() mz = 1 end, function() mz = 0 end)

local wider = assert(owner.people.playScene(pair))
mx, px = 25, 51
pulse()
check(owner.people.sceneStatus(wider) == "pending", "wider running distances")
mx, px = 10, 10
assert(owner.people.stopScene(wider))
drain()

-- Everyone stops and stays: LF's conversation hold without the walk together.
local stopCalls, moves, walks, cancelled = 0, {}, 0, {}
local originalStop, originalMove, originalRequest = U.stop, U.move, SC.Navigation.request
U.stop = function() stopCalls = stopCalls + 1; return true end
U.move = function(actor, _, options) moves[#moves + 1] = { actor, options.action, options.targetPosition, options.emote }; return true end
SC.Navigation.request = function() walks = walks + 1; return true end
local downtime = SC.Downtime
local activity = { kind = "wash" }
SC.Downtime = { peek = function(actor) return { active = actor == j and activity or nil } end,
    cancel = function(actor, reason) cancelled[#cancelled + 1] = { actor, reason } end }
mx = 20
local staying = assert(owner.people.playScene({ people = pair.people, beats = { { wait = 30 },
    { who = "maria", say = "Still here." }, { wait = 5 } } }))
check(held(j, m) and held(m, j), "everyone is held from the start")
check(positioning.updateConversation(j, { threatCount = 0 }) == true and stopCalls == 1 and walks == 0
    and #moves == 1 and moves[1][1] == j and moves[1][2] == "face_conversation" and moves[1][3] == m and moves[1][4] == nil,
    "the hold stops and turns someone ten metres away without walking or gesturing")
check(#cancelled == 1 and cancelled[1][1] == j, "an activity on foot is put aside")
pulse(250)
check(#cancelled == 1, "a refused stop is not repeated every pulse")
activity.seated = true
for _ = 1, 80 do pulse(250) end
check(#cancelled == 1, "someone in a chair stays there")
local loose = 0
for _ = 1, 25 do
    pulse(240)
    SC_TEST_CLOCK = SC_TEST_CLOCK + 239
    if not held(j, m) or not held(m, j) then loose = loose + 1 end
    SC_TEST_CLOCK = SC_TEST_CLOCK - 239
end
check(loose == 0, "the hold lasts through a long pause, also between two pulses: " .. loose .. " gaps")
pulse(9000)
check(held(j, m) and held(m, j), "a hold that ran out in a slow frame is taken again")
for _ = 1, 12 do pulse(250) end
check(said[#said].line == "Still here." and owner.people.sceneStatus(staying) == "pending", "the scene goes on")
assert(owner.people.stopScene(staying))
check(not talk(j) and not talk(m), "a stopped scene lets everyone go")
mx = 10
local alone = assert(owner.people.playScene(scene({ who = "jack", say = "Just you and me." })))
pulse(15000)
check(held(j, player) and said[#said].line == "Just you and me.", "one person alone looks at the player")
pulse(8000)
check(owner.people.sceneStatus(alone) == "finished" and not talk(j), "a finished scene lets everyone go")
-- Eighteen metres from the player: inside the scene's own limits, wider than a talk's.
px = 28
local begun, beginHeld = 0, positioning.beginConversation
positioning.beginConversation = function(...) begun = begun + 1; return beginHeld(...) end
local far = assert(owner.people.playScene(scene({ wait = 30 })))
local first = talk(j)
for _ = 1, 40 do
    positioning.updateConversation(j, { threatCount = 0 })
    pulse(250)
end
check(first ~= nil and talk(j) == first and begun == 1 and owner.people.sceneStatus(far) == "pending",
    "someone alone eighteen metres from the player stays put: held " .. begun .. " times")
assert(owner.people.stopScene(far))
assert(positioning.beginConversation(j, player, { action = "opinion", timeoutMs = 30000 }))
px = 40
positioning.updateConversation(j, { threatCount = 0 })
check(not talk(j), "a talk still ends beyond sixteen metres")
px, positioning.beginConversation = 10, beginHeld
-- A pause halfway through a wait takes nothing from it, and no hold or talk runs out.
local halfway = assert(owner.people.playScene(scene({ wait = 30 })))
pulse()
wait(15000)
first = talk(j)
pause(60000)
check(select(3, owner.people.sceneStatus(halfway)) == 1 and owner.people.sceneStatus(halfway) == "pending"
    and talk(j) == first, "a minute's pause plays nothing and lets nobody go")
wait(17499)
check(owner.people.sceneStatus(halfway) == "pending", "the rest of the wait is still to come")
pulse(1)
check(owner.people.sceneStatus(halfway) == "finished", "the wait ends after its thirty seconds of play")
assert(positioning.beginConversation(j, player, { action = "opinion", timeoutMs = 30000 }))
pause(60000)
check(talk(j), "someone on the way over for a talk still comes after a pause")
pulse(30000)
check(not talk(j), "and gives up after thirty seconds of play")
-- Someone on the way somewhere keeps walking: the scene is refused, also while they wait at a stop.
F.makeSquare(14, 10, 0)
local playRoute = { points = { { x = 14, y = 10, z = 0, wait = 30 } } }
local moveEnding
local move = assert(owner.companions.moveTo(jack.id, playRoute, function(data) moveEnding = data end))
local function play(ms)
    for _ = 1, ms / 1000 do wait(1000); SC.CompanionControl.pulse() end
end
local function errand(what)
    local serialBefore, lines = SC.Commands.peek(j).commandSerial, #said
    rejects(scene({ who = "jack", say = "Now?" }), "person_busy")
    play(2000)
    check(SC.Commands.peek(j).commandSerial == serialBefore and #said == lines and not talk(j),
        "nothing holds someone " .. what)
end
play(5000)
errand("on an add-on's walk")
check(owner.companions.moveStatus(move) == "pending" and SC.Commands.peek(j).order == "move_to", "the walk goes on")
-- Arrived: Stay takes over, and the route holds them at its stop.
local arrivedSerial, walkSerial = SC.Decision.arrivedMoveSerial, SC.Commands.peek(j).commandSerial
assert(SC.Commands.issue(jack.id, "stay", nil, player))
SC.Decision.arrivedMoveSerial = function() return walkSerial, SC.Commands.peek(j).commandSerial end
play(1000)
check(SC.Commands.peek(j).order == "stay" and owner.companions.moveStatus(move) == "pending", "waiting at the stop")
errand("waiting at a stop")
play(30000)
SC.Decision.arrivedMoveSerial = arrivedSerial
check(moveEnding and moveEnding.outcome == "arrived", "the walk still arrives")
-- The player's own Move here is an errand too. Once it is over, the scene can start.
assert(SC.Commands.issue(jack.id, "move_to", { x = 14, y = 10, z = 0 }, player))
errand("sent somewhere by the player")
assert(SC.Commands.issue(jack.id, "follow", nil, player))

-- During a scene an add-on's orders wait. The scene goes on, whoever asks.
local calls = 0
local taken = assert(owner.people.playScene(scene({ wait = 30 }), function() calls = calls + 1 end))
pulse()
local serialInScene = SC.Commands.peek(j).commandSerial
local function waits(value, reason, what)
    check(not value and reason == "companion_busy", what .. " waits for the scene, got " .. tostring(reason))
end
for _, addon in ipairs({ owner, other }) do
    local value, reason = addon.companions.moveTo(jack.id, playRoute)
    waits(value, reason, "a walk")
    value, reason = addon.companions.order(jack.id, "stay")
    waits(value, reason, "an order")
    value, reason = addon.companions.emote(jack.id, "salute")
    waits(value, reason, "a gesture")
end
check(SC.Commands.peek(j).commandSerial == serialInScene and calls == 0
    and owner.people.sceneStatus(taken) == "pending", "the scene goes on")
-- The player's order wins at once, and is told exactly once.
drain()
local eventsBefore = #seen
assert(SC.Commands.issue(jack.id, "guard", nil, player))
for _ = 1, 8 do pulse(250) end
drain()
check(calls == 1 and #seen == eventsBefore + 1 and seen[#seen].handle == taken
    and seen[#seen].reason == "order_changed" and not talk(j) and SC.Commands.peek(j).order == "guard",
    "the player's order ends the scene once: " .. calls .. " calls, " .. #seen - eventsBefore .. " events")
-- One order to the group reaches two people in the same scene, and still ends it once.
local mate = person("sc-mate")
for _, id in ipairs({ jack.id, mate.id }) do assert(SC.Commands.issue(id, "set_group", "story", player)) end
calls, eventsBefore = 0, #seen
local together = assert(owner.people.playScene({ people = { jack = jack.id, mate = mate.id },
    beats = { { wait = 30 } } }, function() calls = calls + 1 end))
pulse()
assert(SC.Commands.issueGroup("story", "follow", nil, player))
check(not talk(j) and not talk(mate.actor), "a group order lets everyone go at once")
for _ = 1, 8 do pulse(250) end
drain()
check(calls == 1 and #seen == eventsBefore + 1 and seen[#seen].handle == together
    and seen[#seen].reason == "order_changed" and SC.Commands.peek(j).order == "follow"
    and SC.Commands.peek(mate.actor).order == "follow", "a group order ends a shared scene once")
F.registry[mate.id] = nil
-- With three people, everyone turns to whoever speaks.
local third, t = person("sc-third", "story.one", true)
local trio = assert(owner.people.playScene({ people = { jack = jack.id, maria = maria.id, third = third.id }, beats = {
    { who = "jack", say = "Quiet." }, { who = "third", say = "I heard it too." },
} }))
pulse(15000)
check(held(j, t) and held(m, j) and held(t, j), "listeners look at the first speaker, who looks at the next one")
pulse(8000)
check(said[#said].line == "I heard it too." and held(j, t) and held(m, t) and held(t, j),
    "listeners turn to the next speaker")
assert(owner.people.stopScene(trio))
windingDown = true
local linesBefore = #said
local slowScene = { people = pair.people, beats = { { who = "maria", say = "Wait for me." } } }
local slow = assert(owner.people.playScene(slowScene))
pulse(3000)
check(#said == linesBefore and owner.people.sceneStatus(slow) == "pending", "the first line waits for work in hand")
positioning.updateConversation(j, { threatCount = 0 })
positioning.updateConversation(m, { threatCount = 0 })
pulse(1)
check(#said == linesBefore + 1, "the first line plays once everyone has stopped")
assert(owner.people.stopScene(slow))
slow = assert(owner.people.playScene({ people = pair.people, beats = { { who = "jack", say = "Ready now?" } } }))
pulse(3999)
check(#said == linesBefore + 1, "still waiting")
pulse(1)
check(#said == linesBefore + 2, "nobody holds a scene up for longer than four seconds")
assert(owner.people.stopScene(slow))
-- Let the earlier lines fade, or they would hold the next one back by themselves.
pulse(15000)
slow = assert(owner.people.playScene({ people = pair.people, from = 2, beats = {
    { who = "jack", say = "Skipped." }, { who = "maria", say = "Where were we?" },
} }))
pulse(3000)
check(#said == linesBefore + 2 and select(3, owner.people.sceneStatus(slow)) == 1,
    "a scene that carries on also waits until everyone has stopped")
assert(owner.people.stopScene(slow))
windingDown = false
U.stop, U.move, SC.Navigation.request, SC.Downtime = originalStop, originalMove, originalRequest, downtime
drain()

local stopped, before = nil, #seen
local stopHandle = assert(owner.people.playScene(scene(), function(row)
    local outcome, reason, beat = owner.people.sceneStatus(row.handle)
    check(outcome == "interrupted" and reason == "scene_stopped" and beat == 0,
        "stop status written before callback")
    check(published[row.handle] and #seen == before and deliver ~= nil, "stop event queued before callback")
    stopped = row
end))
check(owner.people.stopScene(stopHandle) and stopped and stopped.beat == 0 and not wake,
    "stop callback runs before return and task sleeps")
drain()
check(seen[#seen].handle == stopHandle and seen[#seen].reason == "scene_stopped", "stop event delivered")

assert(SC.Dialogue.emitResolved(j, "work.line", "I'm busy."))
local waitSpeech = assert(owner.people.playScene(scene({ who = "jack", say = "My turn." })))
pulse()
check(select(3, owner.people.sceneStatus(waitSpeech)) == 0, "foreign speech holds a beat")
pulse(8000)
check(select(3, owner.people.sceneStatus(waitSpeech)) == 1, "speech releases the waiting beat")
assert(owner.people.stopScene(waitSpeech))
pulse(15000)
assert(SC.Dialogue.emitResolved(j, "work.line", string.rep("b", 180)))
local longest = SC.Dialogue.lastDisplayUntil(j) - SC_TEST_CLOCK
check(longest == SC.Config.get("dialogueDisplayMaxMs"), "the longest line fills the display limit")
local waitLongest = assert(owner.people.playScene(scene({ who = "jack", say = "My turn." })))
pulse()
wait(longest - 1)
check(select(3, owner.people.sceneStatus(waitLongest)) == 0, "the longest line still holds the beat")
pulse(1)
local waited, _, waitedBeat = owner.people.sceneStatus(waitLongest)
check(waited == "pending" and waitedBeat == 1, "the longest line never ends a scene")
assert(owner.people.stopScene(waitLongest))
j.refuseSpeech = true
local blocked = assert(owner.people.playScene(scene({ who = "jack", say = "Please listen." })))
pulse()
wait(15000)
pause(600000)
check(owner.people.sceneStatus(blocked) == "pending", "a paused game is not waiting")
wait(4999)
check(owner.people.sceneStatus(blocked) == "pending", "a refused beat keeps trying")
pulse(1)
check(select(2, owner.people.sceneStatus(blocked)) == "person_unavailable"
    and select(3, owner.people.sceneStatus(blocked)) == 0, "a refused beat times out after twenty seconds")
j.refuseSpeech = false

local thoughtScene = assert(owner.people.playScene({ people = pair.people, beats = {
    { think = "First thought." }, { think = "Second thought." },
} }))
pulse()
local thoughtCount = #thoughts
pulse(2500)
check(#thoughts == thoughtCount, "scene thoughts wait for the preceding display")
pulse(2500)
check(#thoughts == thoughtCount + 1 and thoughts[#thoughts][2] == "Second thought.",
    "scene thought skips only the per-owner cooldown")
assert(owner.people.stopScene(thoughtScene))
pulse(5000)
check(select(2, SC.AddonPlayer.think("story.one", "Too soon.")) == "think_cooldown",
    "ordinary thoughts keep the ten-second cooldown")
j.moving = true
local emoteScene = assert(owner.people.playScene(scene({ who = "jack", emote = "no" })))
local emoteCount = #emotes
pulse()
wait(2999)
check(select(3, owner.people.sceneStatus(emoteScene)) == 0, "busy emote-only beat waits")
pulse(1)
check(select(3, owner.people.sceneStatus(emoteScene)) == 1 and #emotes == emoteCount,
    "busy emote-only beat skips after three seconds")
assert(owner.people.stopScene(emoteScene))
j.moving = false
-- The game may refuse a gesture although someone looks free: the same three seconds.
local playEmote, refusals = SC.Relationship.playEmote, 0
SC.Relationship.playEmote = function(...)
    if refusals < 4 then refusals = refusals + 1; return false, "emote_rejected" end
    return playEmote(...)
end
local refused = assert(owner.people.playScene(scene({ who = "jack", emote = "no" })))
pulse()
check(select(3, owner.people.sceneStatus(refused)) == 0 and #emotes == emoteCount, "a refused gesture is not a played beat")
wait(1000)
check(refusals == 4 and select(3, owner.people.sceneStatus(refused)) == 1 and #emotes == emoteCount + 1,
    "it is tried again and then plays")
assert(owner.people.stopScene(refused))
refusals = -1000
refused = assert(owner.people.playScene(scene({ who = "jack", emote = "no" })))
pulse()
wait(2999)
check(select(3, owner.people.sceneStatus(refused)) == 0, "a gesture the game keeps refusing waits")
pulse(1)
check(select(3, owner.people.sceneStatus(refused)) == 1 and #emotes == emoteCount + 1, "and is skipped after three seconds")
assert(owner.people.stopScene(refused))
SC.Relationship.playEmote = playEmote

-- Both the long-line clamp and one speaker's consecutive scene lines are intentional.
local longPace = assert(owner.people.playScene({ people = pair.people, beats = {
    { who = "maria", say = string.rep("a", 189) }, { who = "maria", say = "Same speaker." },
} }))
isGamePaused = function() return true end
pulse(20000)
check(select(3, owner.people.sceneStatus(longPace)) == 0, "paused game never plays a beat")
isGamePaused = function() return false end
pulse()
pulse(6999)
check(select(3, owner.people.sceneStatus(longPace)) == 1, "maximum line pace")
pulse(1)
check(select(3, owner.people.sceneStatus(longPace)) == 2 and said[#said].line == "Same speaker.",
    "own scene line can advance before the old display clears")
assert(owner.people.stopScene(longPace))
drain()

local c = person("sc-third")
local d = person("sc-fourth")
local e = person("sc-fifth")
local calls = 0
local a1 = assert(owner.people.playScene(scene(), function() calls = calls + 1 end))
local a2 = assert(other.people.playScene(scene(nil, stranger.id), function() calls = calls + 1 end))
assert(owner.people.playScene(scene(nil, c.id)))
assert(owner.people.playScene(scene(nil, d.id)))
rejects(scene(nil, e.id), "scene_limit_reached")
pulse()
check(select(3, owner.people.sceneStatus(a1)) == 1 and select(3, other.people.sceneStatus(a2)) == 1,
    "two owners play independently on one pulse")
drain()
local eventCount = #seen
for _, record in ipairs(Host.ordered()) do
    if record.id == "story.one" then Host.disable(record, "people", "fixture") end
end
pulse(3000)
drain()
check(calls == 1 and #seen == eventCount and leaked == 1 and not wake, "disabled scenes end quietly")
check(not talk(c.actor) and not talk(d.actor), "a disabled add-on's people are let go")
check(other.people.sceneStatus(a2) == "finished", "disabling an owner leaves the other scene")
for index = 1, 32 do
    local endingHandle = assert(other.people.playScene(scene(nil, stranger.id)))
    assert(other.people.stopScene(endingHandle))
end
check(other.people.sceneStatus(a2) == nil, "each owner retains only its last 32 endings")
local resetHandle = assert(other.people.playScene(scene(nil, stranger.id)))
Scenes.reset()
check(not talk(stranger.actor), "reset lets everyone go")
check(not Scenes.isRunning() and other.people.sceneStatus(resetHandle) == nil,
    "reset leaves no scene running")

-- Run the guide example and resume at the next original beat after interruption.
local guideResults = {}
local function report(outcome, resume, reason) guideResults[#guideResults + 1] = { outcome, resume, reason } end
-- Both people here must be available to the second owner.
local guide = assert(LFTestPlayGateScene(other, jack.id, stranger.id, 1, report))
pulse(10000)
assert(other.people.stopScene(guide))
check(guideResults[1][1] == "interrupted" and guideResults[1][2] == 2, "guide records next beat")
assert(LFTestPlayGateScene(other, jack.id, stranger.id, guideResults[1][2], report))
pulse()
check(said[#said].line == "Then we'd better close it.", "guide starts at the next beat")
pulse(5000)
check(guideResults[2][1] == "finished" and guideResults[2][2] == 3, "guide scene completes with the list's own numbers")
local linesSaid = #said
assert(LFTestPlayGateScene(other, jack.id, stranger.id, guideResults[2][2], report))
pulse()
check(guideResults[3][1] == "finished" and guideResults[3][2] == 3 and #said == linesSaid,
    "a scene that starts past its last beat finishes without a line")
U.distance, U.sameFloor = distance, sameFloor
SC.Lifecycle.publishSceneFinished = publish
LFTestRememberStory(owner, other, jack, maria, player, said, check)
SC_TEST_REPORT = "API_STORY_SCENES_PASS checks=" .. checks
