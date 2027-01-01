-- SPDX-License-Identifier: MIT
-- The Last Broadcast: Marla at her desk, the first talk, the evenings, and
-- setting her right. Runs on LF's own conversation code.

local SC, M, B = LivingFellows, LivingFellows.BroadcastMarla, LivingFellows.Broadcast
local checks = 0
local function same(a, b, message) checks = checks + 1 assert(a == b, "marla check " .. checks .. ": " .. message .. ": " .. tostring(a) .. " / " .. tostring(b)) end
local function method(value) return function() return value end end

local world, clock, age, tod = {}, 1000, 20, 15
ModData = { exists = function(key) return world[key] ~= nil end, getOrCreate = function(key) world[key] = world[key] or {} return world[key] end }
function getGameTime() return { getWorldAgeHours = function() return age end, getTimeOfDay = function() return tod end } end

local bag = {}
local function device() local d = { channel = 90000 }
    function d:getChannel() return self.channel end function d:setChannel(v) self.channel = v end
    function d:getIsTurnedOn() return self.on == true end function d:setIsTurnedOn(v) self.on = v end
    function d:getPower() return self.power or 0 end function d:setPower(v) self.power = v end
    function d:setHasBattery(v) self.battery = v end function d:setHeadphoneType(v) self.headphones = v end return d end
local function item(kind) local i = { kind = kind, data = kind:find("WalkieTalkie") and device() or nil }
    function i:getDeviceData() return self.data end function i:setKeyId(v) self.keyId = v end function i:setName(v) self.name = v end return i end
local me = { x = 10, y = 10, z = 3, chasing = 0 }
function me:getInventory() return { AddItem = function(_, kind) local i = item(kind) bag[#bag + 1] = i return i end } end
function me:getStats() return { getNumChasingZombies = function() return me.chasing end } end
function me:isAsleep() return me.asleep == true end
function me:getVehicle() return nil end
function me:getEquipedRadio() return me.radio end
function getSpecificPlayer() return me end
local her = { x = 13, y = 10, z = 3, name = "Marla Vance" }
function her:getVehicle() return nil end
SC.Idle = { isFree = method(true) }
local record = { id = "m1", actor = her, recruited = true }

local said, mouth, orders, sent, reports, notes = {}, 0, {}, {}, {}, nil
SC.GameplayUtil = {
    call = function(target, name, ...) local f = target and target[name] if f then return f(target, ...), true end return nil, false end,
    isDead = function(a) return a.dead == true end, position = function(a) return a.x, a.y, a.z end, nowMs = function() return clock end,
    sameFloor = function(a, b) return a.z == b.z end, distance = function(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end,
    isSleeping = function(a) return a.asleep == true end, nameOf = function(a) return a.name end, config = method(5),
    text = function(_, fallback) return fallback end, move = method(true),
    squareOf = function() return { getBuilding = function() return { getDef = function() return { getKeyId = method(4711) } end } end } end,
}
SC.Registry = { byId = function(id) return id == "m1" and record or nil end, isActive = method(true) }
SC.People = { find = function(owner, key) return owner == "living-fellows" and key == "marla" and "m1" or nil end }
SC.AddonScenes = { hasPerson = method(false) }
SC.Banter = { spendBudget = function() end }
SC.Dialogue = { lastDisplayUntil = function() return mouth end,
    emitResolved = function(_, _, text) said[#said + 1] = text mouth = clock + 3000 return true end }
SC.CompanionControl = { order = function(id, name) orders[#orders + 1] = name return #orders > 1, "order_refused" end }
SC.Diagnostics = { report = function(...) reports[#reports + 1] = table.concat({ tostring((select(3, ...))), tostring((select(4, ...))) }, " ") end }
SC.ExpeditionPlaces = { describeBuilding = method(nil) }
SC.PeopleStrangers = { isCampMember = method(false) }
local talk
SC.Positioning = { activeConversation = function() return talk end, holdConversation = method(true), cancelConversation = function() talk = nil end,
    beginConversation = function(_, partner, options) talk = { action = options.action, partner = partner } options.onReady() return true end }
function getZomboidRadio() return { SendTransmission = function(_, x, y, channel, text, guid, code, _, _, _, range)
    sent[#sent + 1] = { x = x, channel = channel, text = text, range = range }
    if me.radio then M.onDeviceText(guid, code, -1, -1, -1, text, me.radio) end
end } end

local function run(ms) for _ = 1, ms / 500 do clock = clock + 500 M.pulse(me, clock) end end
local function click(label) local view = SC.AddonDialogue.current() for _, c in ipairs(view.choices) do if c.label == label then return SC.AddonDialogue.choose(view.view, c.index) end end error("no reply '" .. label .. "' at " .. tostring(view.node)) end
local function topics() local n = {} for _, t in ipairs(SC.AddonDialogue.topics("m1", "talk", "check_in")) do n[#n + 1] = t.name end return table.concat(n, ",") end

-- Without the story nothing happens and nothing is written.
M.bind() M.bind() same(#reports, 0, "conversations bind " .. tostring(reports[1]))
run(20000) same(#orders + #said, 0, "no story, no Marla") same(topics(), "", "no topics") same(world[B.KEY], nil, "no trace")

B.begin() run(1000) same(#orders, 1, "she keeps her desk") run(4000) same(#orders, 2, "tried again until it took") run(1000) same(#orders, 2, "once")
same(topics(), "marla_first", "the first talk waits in the Talk tab too")
run(8000) same(SC.AddonDialogue.isOpenWith("living-fellows", "m1", "marla_first"), true, "she speaks first")
-- Cut short: she tries again later, not at once.
SC.AddonDialogue.close() run(30000) same(SC.AddonDialogue.isOpen(), false, "not at once") run(70000) same(SC.AddonDialogue.isOpen(), true, "again later")
tod = 21 run(20000) same(#sent, 0, "no message before they have met") tod = 15
click("What are you listening to?") click("What do they want?") click("Can I listen too?") same(SC.AddonDialogue.current().node, "give", "she hands it over")
same(#bag, 2, "a radio and the keys") same(bag[1].data.channel, M.CHANNEL, "on her channel") same(bag[1].data.on and bag[1].data.battery and bag[1].data.power, 1, "on, with a full battery") same(bag[1].data.headphones, 1, "with earphones, so the dead don't hear it") same(bag[2].keyId, 4711, "the station's own lock")
click("I will.") same(topics(), "", "nothing to ask yet") same(M.give(me, record), false, "given once")

-- By day nothing. In the evening she hushes, the voice speaks, she writes.
me.radio = bag[1] run(60000) same(#sent, 0, "not by day")
local doc = B.memory() doc.moments = { { age = age, tod = 12.3, kind = "ran", count = 3, place = "1:1", noun = "the pharmacy", street = "Oak Street" } }
tod, me.chasing = 20.6, 4 run(3000) same(#sent, 0, "not while running") me.chasing = 0 run(40000)
same(B.story().night, -1, "the first evening") same(said[1], "Wait. Hold still a minute.", "she hushes") same(#sent, 3, "then the voice") same(sent[1].x == M.PLACE.x and sent[1].channel, M.CHANNEL, "from the mall") same(said[2]:sub(1, 10), "I've got: ", "she reads it out") same(#said, 2, "no more than that")
local state = B.story() same(#state.log, 1, "on the page") same(state.heard, 1, "the player heard it") same(state.log[1].written ~= state.log[1].voice, true, "she misheard")
local before = #sent run(60000) tod = 0.5 age = age + 3.9 run(60000) same(#sent, before, "one evening, one message, past midnight too")

-- Setting her right needs someone who heard it, and counts once.
same(topics(), "marla_notes", "now she can be asked") same(SC.AddonDialogue.openTopic("living-fellows", "m1", "marla_notes"), true, "asked")
same(SC.AddonDialogue.current().text[2], state.log[1].written, "what she wrote") click("That's not what they said.") click(state.log[1].voice) same(SC.AddonDialogue.current().node, "right", "set right") click("Goodnight, Marla.")
same(state.exact, 1, "counted") same(state.log[1].written, state.log[1].voice, "corrected") same(M.clarity(state), 2, "she hears better")
SC.AddonDialogue.openTopic("living-fellows", "m1", "marla_notes") same(#SC.AddonDialogue.current().choices, 1, "nothing left to correct") SC.AddonDialogue.close()

-- A day later, after a load, out in the town: only the radio, and no Marla.
M.reset() B.reset() age, tod = age + 20, 20.6 me.x = 900 before = #said
me.radio = nil run(30000) same(B.story().night == M.nightOf(age, tod), false, "no radio, no evening yet")
me.radio = bag[1] bag[1].data.on = false run(30000) same(B.story().night == M.nightOf(age, tod), false, "a radio that is off") bag[1].data.on = true
local count = #sent run(30000) same(#sent, count + 1, "an empty evening is one breath of static") same(sent[#sent].text:find("^<%a+>$") ~= nil, true, "static, as the game writes it") same(#said, before, "she is too far to be heard") same(#B.story().log, 1, "nothing to write")

-- Beside her without a radio: she writes, and the player can't correct it.
age, tod, me.x, me.radio = age + 24, 20.6, 10, nil
doc = B.memory() doc.moments = { { age = age, tod = 12.3, kind = "ran", count = 3, place = "2:2", noun = "the school", street = "Cedar Street" } } run(40000)
local log = B.story().log same(#log, 2, "written") same(log[2].heard, nil, "not heard by the player") SC.AddonDialogue.openTopic("living-fellows", "m1", "marla_notes") same(#SC.AddonDialogue.current().choices, 1, "no correcting what you didn't hear") SC.AddonDialogue.close()

-- Long pages are cut at a sentence, not in a word.
log[2].written = string.rep("Somebody stood there for a while. ", 9) .. "End." SC.AddonDialogue.openTopic("living-fellows", "m1", "marla_notes") local page = SC.AddonDialogue.current().text[2] same(#page <= 189 and page:sub(-1), ".", "a whole sentence") SC.AddonDialogue.close()
-- Moved only out of sight, and only when she is really packed away.
local mall, log2, live, keeps, goes = { x = 5000, y = 10, z = 0 }, {}, true, true, true
local byId, waiting = SC.Registry.byId, false
SC.Registry.byId = function(id) return live and byId(id) or nil end
SC.Persistence = { retainForHandover = function() log2[#log2 + 1] = "keep" return keeps, "no_snapshot" end,
    movePending = function(id, at) log2[#log2 + 1] = "move " .. id .. " " .. at.x return not live, "not_waiting" end }
SC.Actor = { remove = function() log2[#log2 + 1] = "remove" if goes then live = false end return goes, "stuck" end }
local function steps() local all = table.concat(log2, ",") log2 = {} return all end
same(M.move(mall), false, "not beside her") same(steps(), "", "and nothing is touched")
me.x = 4950 same(M.move(mall), false, "not where the player would see her come") same(steps(), "", "nothing touched")
me.x = 900 keeps = false same(M.move(mall), false, "not without a saved copy") same(steps(), "keep", "she stays in the world")
keeps, goes = true, false same(M.move(mall), false, "not while she is still there") same(steps(), "keep,remove", "no second Marla")
goes = true same(M.move(mall), true, "moved") same(steps(), "keep,remove,move m1 5000", "packed away, removed, moved") same(M.move(mall), true, "already away: only moved") same(steps(), "move m1 5000", "only moved")
SC.Registry.byId, live, me.x = byId, true, 10
-- She dies, or the player does: quiet, no error.
her.dead = true age = age + 24 run(30000) same(#said, before + 2, "the dead say nothing") me.dead = true same(M.pulse(me, clock), false, "nobody listens")
same(#reports, 0, "nothing went wrong " .. tostring(reports[1]))

-- The endings. A new story each time, and evenings one by one.
local E, last = SC.BroadcastEnding, nil
local function new(soft) world[B.KEY] = nil M.reset() B.reset() E.reset() B.begin(soft) live, her.dead, me.dead, me.x, me.radio = true, false, false, 10, bag[1]
    SC.Registry.byId = function(id) return live and byId(id) or nil end
    local s = B.story() s.met, s.given, s.seated, s.heard = true, true, true, 3 said, sent, orders, log2 = {}, {}, {}, {} return s end
local function night(hour) age = age + 24 tod = hour or 20.6 run(60000) last = said[#said] return last end
local function saying(text) for _, line in ipairs(said) do if line == text then return true end end return false end
local function heard(text) for _, row in ipairs(sent) do if row.text == text then return row.x end end return false end
local function talk2(name) return SC.AddonDialogue.openTopic("living-fellows", "m1", name) end
SC.Persistence.movePending = function(id, at) log2[#log2 + 1] = "move " .. at.x return not live end
SC.BroadcastMall.isStuck = function(thing) return thing == "radio" end
local options = {} local context = { addOption = function(_, label, actor, run2) options[#options + 1] = { label, actor, run2 } end }
local measured = SC.GameplayUtil.distance
SC.GameplayUtil.distance = function(a, b) if a == "radio" or b == "radio" then return 1 end return measured(a, b) end
me.setHaloNote = function(_, text) notes = text end

-- The microphone: not before they know each other, nor before the voice has been heard.
local s = new(false) s.heard = 1 E.menu(0, context, { "radio" }) same(#options, 0, "nothing to say yet") s.heard = 3 E.menu(0, context, { "chair" }) same(#options, 0, "not to a chair") E.menu(0, context, { "radio" }) same(#options, 1, "say something")
same(E.speak(me), true, "said") same(E.speak(me), false, "once") same(s.signs, 0, "no sign yet")
-- Beside her every evening: three signs, and she never goes. She presses a
-- headphone closer once an evening, unless small movements are off.
local moved, small = {}, "full"
SC.GameplayUtil.move = function(who, _, intent) moved[#moved + 1] = { who, intent.ext } return true end
SC.UserOptions = { get = function() return small end }
local busy = true SC.Idle = { isFree = function(who) return who == her and not busy end }
night() same(#moved, 0, "not while she is busy") busy = false s = new(false) E.speak(me) night() same(#moved, 1, "once") same(moved[1][1], her, "she does") same(moved[1][2], "PainHead1", "a hand to her ear") small = "off" night() night() same(#moved, 1, "not when it is off") small = "full" same(s.signs, 3, "three signs on three evenings") same(E.care(s), 3, "three evenings of company") same(E.safe(s), true, "she is safe") night() same(last, "I was going to walk out to the mall one of these nights. I'm not now. I wanted you to know that.", "and says so") night() same(saying("I've got: "), false, "no voice any more")
for _ = 1, 5 do me.x = 900 night(22) end same(s.gone, nil, "safe stays safe")

-- Away with the radio: the signs arrive that way, and then she goes.
s = new(false) E.speak(me) me.x = 900 night() same(heard("It's Marla. I've put my headphones out for you."), 883, "she calls from the station") same(s.signs, 1, "one")
me.radio = nil night() night() same(s.signs, 1, "what nobody heard doesn't count") me.radio = bag[1] night() night() same(s.signs, 3, "three") same(s.gone, nil, "never on the evening of a sign")
night(20.6) same(s.gone, nil, "not early in the evening") local atDesk = steps() age, tod = age + 0.1, 21.7 s.night = nil run(3000) same(s.gone, true, "gone") same(steps(), "keep,remove,move 13894", "to the mall") same(live, false, "not at her desk")
sent = {} night() same(#sent, 1, "only static") same(sent[1].text:find("^<%a+>$") ~= nil, true, "nobody calls")
-- Asking straight out and staying is enough in one talk. Either alone isn't.
s = new(false) E.speak(me) me.x = 900 night() me.x = 10 same(talk2("marla_really"), true, "how are you") click("Are you thinking about killing yourself?") same(E.safe(s), false, "asking alone isn't enough") click("I'm staying tonight.") click("I will.") same(E.safe(s), true, "asked and stayed") me.x = 900 night() night() night(22) same(s.gone, nil, "she stays")

s = new(false) E.speak(me) me.x = 900 night() me.x = 10 talk2("marla_really") click("That's not what I asked.") click("I'm staying tonight.") click("I will.") same(E.safe(s), false, "one promise alone isn't either") same(talk2("marla_really"), true, "and she can be asked again") SC.AddonDialogue.close()
-- Taking her along: she answers first, and only then sets off.
s = new(false) E.speak(me) me.x = 900 night() me.x = 10 talk2("marla_really") click("Are you thinking about killing yourself?") orders = {} click("Come with me. Don't sit here alone.") run(1000) same(#orders, 0, "not in the middle of the talk") same(SC.AddonDialogue.isOpen(), true, "she still has something to say") click("Take your time.") run(1000) same(orders[1], "follow", "then she comes") run(3000) same(#orders, 2, "asked again until it took, then no more") same(E.safe(s), true, "and is safe")
-- The switch, with her beside the player.
s = new(false) same(E.sawIt(nil), false, "nobody saw") same(E.sawIt(record), true, "she saw it") same(E.safe(s), true, "she isn't alone with it") same(E.canSpeak(s), false, "the voice is gone")

-- Without suicide: the question isn't there, she calls, and can be fetched.
s = new(true) E.speak(me) me.x = 900 night() me.x = 10 talk2("marla_really") for _, c in ipairs(SC.AddonDialogue.current().choices) do same(c.label:find("killing", 1, true), nil, "never mentioned") end SC.AddonDialogue.close()
me.x = 900 night() night() night(22) same(s.gone, true, "she walks to the mall") same(heard("I'm at the mall. There's nobody here."), false, "not the same evening") night() same(heard("I'm at the mall. There's nobody here."), 13932, "she calls from there") same(s.called, true, "heard") sent = {} night() same(heard("<fzzt> It's Marla. Still at the mall."), 13932, "still there")
local cleared = 0 SC.PlaceClearing = { begin = function(area) cleared = cleared + 1 return area end }
live, her.x, her.z = true, 13894, 3 me.x = 13860 run(3000) same(cleared, 1, "the room is cleared once") me.x = 13890 run(6000) same(SC.AddonDialogue.isOpenWith("living-fellows", "m1", "marla_mall"), true, "she speaks first") click("Who was it?") click("Let's go home.") same(s.found, true, "found") run(1000) same(orders[#orders], "follow", "she comes along") run(200000) same(SC.AddonDialogue.isOpen(), false, "said once") same(s.home, nil, "and doesn't walk home alone") her.x = 13
-- Nobody comes: after some days she is home.
s = new(true) E.speak(me) me.x = 900 night() night() night() night(22) steps() for _ = 1, 4 do night() end same(s.home, nil, "not yet") sent = {} night() same(s.home, true, "home by herself") same(steps(), "move 883", "to her desk") live = true same(heard("I went to see who it was. It was a chair."), 883, "and says so once") sent = {} night() same(heard("I went to see who it was. It was a chair."), false, "once")

-- Dead Air: her things are kept, her tape is there, and it is said plainly.
s = new(false) s.log = { { voice = "They got away.", written = "They got away.", right = true } } s.last, s.evenings = { tod = 20.5, rain = true }, 4 E.speak(me) me.x = 900 night() night() night() night(22) same(s.gone, true, "gone") s.last, s.evenings = { tod = 20.5, rain = true }, 4
local world2, box, mine, fate = {}, {}, { "gun", "jumper" }, nil
function getCell() return { getGridSquare = function(_, x, y) return { AddWorldInventoryItem = function(_, thing) world2[#world2 + 1] = { x = x, y = y, thing = thing } return thing end,
    getObjects = function() return { size = method(1), get = function() return { getContainer = method(box) } end } end } end } end
her.getInventory = function() return { getItems = function() return { size = function() return #mine end, get = function(_, i) return mine[i + 1] end } end, Remove = function() end } end
her.isEquippedClothing = function(_, thing) return thing == "jumper" end
SC.GameplayUtil.instanceOf = function(thing, class) return class == "Clothing" and thing == "jumper" end
SC.GameplayUtil.transferItemVerified = function(_, to, thing) to[#to + 1] = thing return true end
SC.People.markFate = function(_, value) fate = value return true end
SC.Registry.records = function() return {} end
SC.Notes = { compose = function(paper) return paper end }
live, her.x, me.x, me.y = true, 13894, 13800, 5884 notes = nil run(3000) same(s.laid, true, "before anyone is there") same(live, false, "she isn't shown") same(fate, "died", "she has died") same(#box, 1, "what she carried") same(box[1], "gun", "is in the cabinet") same(notes, nil, "nothing is said from afar")
local tape for _, row in ipairs(world2) do if row.thing.title:find("^Tape") then tape = row.thing.text end end
same(tape ~= nil and tape:find("You were up here at half past eight. It was raining.", 1, true) ~= nil, true, "an evening with the player") same(tape:find("That makes 4 evenings", 1, true) ~= nil and tape:find("word for word: They got away.", 1, true) ~= nil, true, "every detail right")
for _, word in ipairs({ "sorry", "fault", "peace", "free", "goodbye", "kill", "pill", "gun", "rope" }) do same(tape:lower():find(word, 1, true), nil, "the tape doesn't say " .. word) end
me.x, me.z = 13892, 0 run(2000) same(notes, "Marla died here. She isn't coming back.", "said plainly") same(s.found, true, "once") notes = nil run(5000) same(notes, nil, "once only") same(#world2, 2, "one tape and one note") M.reset() B.reset() run(5000) same(#world2, 2, "after a load too")
print("BROADCAST_MARLA_PASS checks=" .. checks)
