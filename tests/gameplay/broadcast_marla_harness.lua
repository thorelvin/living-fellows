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
    function d:setHasBattery(v) self.battery = v end return d end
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
local record = { id = "m1", actor = her, recruited = true }

local said, mouth, orders, sent, reports = {}, 0, {}, {}, {}
SC.GameplayUtil = {
    call = function(target, name, ...) local f = target and target[name] if f then return f(target, ...), true end return nil, false end,
    isDead = function(a) return a.dead == true end, position = function(a) return a.x, a.y, a.z end, nowMs = function() return clock end,
    sameFloor = function(a, b) return a.z == b.z end, distance = function(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end,
    isSleeping = function(a) return a.asleep == true end, nameOf = function(a) return a.name end, config = method(5),
    text = function(_, fallback) return fallback end,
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
same(#bag, 2, "a radio and the keys") same(bag[1].data.channel, M.CHANNEL, "on her channel") same(bag[1].data.on and bag[1].data.battery and bag[1].data.power, 1, "on, with a full battery") same(bag[2].keyId, 4711, "the station's own lock")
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
local count = #sent run(30000) same(#sent, count + 1, "an empty evening is one breath of static") same(sent[#sent].text, "...", "static") same(#said, before, "she is too far to be heard") same(#B.story().log, 1, "nothing to write")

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
print("BROADCAST_MARLA_PASS checks=" .. checks)
