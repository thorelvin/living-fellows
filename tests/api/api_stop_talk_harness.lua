-- SPDX-License-Identifier: MIT
-- API 1.4 step Q5c2 through the public facade, before 1.4 is published: a
-- route stop's or an escort end's line (say) or conversation (dialogue),
-- and what it did in move.reached and escort.finished (talk, talkReason).
-- LF's real route control, escort, conversation model and SCPositioning run
-- here; commands, arrival, people and the overhead line are fakes with the
-- shapes SCCommands, SCDecision, SCPeopleStrangers and SCDialogue give. The
-- line on screen and the walk over are native and are proven by the live
-- -DialogueProbe.

local SC = LivingFellows
local API, Host = SC.API, SC.ApiHost
local Control, Escort, Dialogue, Positioning = SC.CompanionControl, SC.PeopleEscort, SC.AddonDialogue, SC.Positioning
local U = SC.GameplayUtil
local checks = 0
-- The group loads every module up front; registration's requires are no-ops.
function require() return true end

local function check(value, message)
    checks = checks + 1
    assert(value, "api stop talk check " .. tostring(checks) .. ": " .. message)
end

SC.Scheduler = { setEnabled = function() return true end }
local clock, hour = 100000, 500
U.nowMs = function() return clock end
function getGameTime() return { getWorldAgeHours = function() return hour end } end
U.position = function(value) if type(value) == "table" and value.x then return value.x, value.y, value.z or 0 end end
U.isDead = function(value) return type(value) == "table" and value.dead == true end
U.isValidActor = function(value) return type(value) == "table" and value.x ~= nil and not value.dead end
U.squareOf = function(value) if type(value) == "table" and value.x then return {} end end
U.gridSquare = function(x, y, z) return { x = x, y = y, z = z } end
U.isSquareFree = function() return true end
U.stop = function() return true end
U.move = function() return true end

local function body(x, y)
    local actor = { x = x, y = y, z = 0 }
    function actor:getVehicle() return self.vehicle end
    function actor:isMoving() return false end
    return actor
end
local player = body(10.5, 10.5)
function getSpecificPlayer() return player end

-- People: a companion on routes and an add-on's own strangers to escort.
local records, byActor = {}, {}
local function person(id, fields)
    local record = { id = id, actor = body(14.5, 10.5), key = id .. "-key", runtime = {} }
    for key, value in pairs(fields or {}) do record[key] = value end
    record.actor.id = id
    records[id], byActor[record.actor] = record, record
    return record
end
SC.Registry.byId = function(id) return records[id] end
SC.Registry.idOf = function(actor) local record = byActor[actor] return record and record.id end
SC.Registry.isActive = function(actor, id) return records[id] ~= nil and records[id].actor == actor end
SC.PeopleStrangers = {
    source = function(record) return record.source end,
    is = function(record) return record.recruited == false and record.source ~= nil end,
    isFolk = function() return false end,
    isCampMember = function() return false end,
}
SC.CompanionLife = { ownsDeparture = function() return false end, ownsTurning = function() return false end }
local mate = person("sc-st-mate", { recruited = true })
local walker = person("sc-st-walker", { source = "st.one", recruited = false })

-- Danger as each person's own latest look around.
local threats = {}
SC.Senses = { cached = function(actor) return { threatCount = threats[actor] or 0 } end }
SC.Navigation = {
    conversationAccess = function() return true end,
    status = function() return { active = true, phase = "moving" } end,
}
SC.Vehicle = { contains = function() return false end }
SC.Expedition = { isMemberId = function() return false end, isMember = function() return false end }
SC.HomeTrip = { isMemberId = function() return false end }
SC.Persistence = { pendingRestoreStatus = function() return nil end }
SC.TraderVisits = { isActor = function() return false end }
SC.TaxiService = { isDriver = function() return false end }
SC.ActionSupervisor = { peekOwner = function() return nil end }
SC.NativeActions = { activityStatus = function() return "none" end }
SC.Places = { describe = function() return nil end }
local arrived, held = {}, {}
SC.Decision = { arrivedMoveSerial = function(actor) return arrived[actor], held[actor] end }

-- Commands: each accepted command bumps the serial; escorts flip recruited.
local states = { [mate.actor] = { order = "follow", commandSerial = 1, recruited = true } }
local issued, refuseEnd = {}, false
SC.Commands = {
    peek = function(actor) return states[actor] end,
    issue = function(id, command, payload)
        issued[#issued + 1] = { id = id, command = command, payload = payload }
        local state = states[records[id].actor]
        state.order, state.commandSerial, state.target = command, state.commandSerial + 1, payload
        return true, command
    end,
    dropPendingOrder = function() end,
    beginEscort = function(actor)
        byActor[actor].recruited = true
        return true, "escort_started"
    end,
    endEscort = function(actor)
        if refuseEnd then return false, "recruitment_state_changed" end
        byActor[actor].recruited = false
        return true, "escort_ended"
    end,
}

-- LF's overhead line: who said what, and whether they were a stranger again.
local said, refuseSpeech = {}, false
SC.Dialogue = { emitResolved = function(actor, topic, line)
    if refuseSpeech then return false, "speech_rejected" end
    said[#said + 1] = { actor = actor, topic = topic, line = line, recruited = byActor[actor].recruited }
    return true, line
end }

-- English and the player's language for translation keys.
local english = { UI_St_Here = "This is the place.", UI_St_Long = string.rep("b", 190) }
local locale = { UI_St_Here = "Here we are." }
SCBridge = {
    addonEnglishText = function(key) return english[key] end,
    addonLocaleText = function(key) return locale[key] or english[key] end,
}

-- Add-ons: two on the 1.4 preview, each with its own conversation.
check(Host.preview("1.4"), "the preview hook opens 1.4 before any add-on")
local one = assert(API.addon({ id = "st.one", name = "Stops one", version = "1", api = "1.4" }))
local two = assert(API.addon({ id = "st.two", name = "Stops two", version = "1", api = "1.4" }))
local function conversation(name, text)
    return { name = name, start = "a", nodes = { a = { text = text, choices = { { label = "Bye", close = true } } } } }
end
check(one.dialogue.define(conversation("greet", "Glad you came.")) == true
    and two.dialogue.define(conversation("theirs", "Not yours.")) == true, "each add-on defines a conversation")
local reached, finished, escorted, closed, reachedTwo = {}, {}, {}, {}, {}
check(one.events.on("move.reached", function(data) reached[#reached + 1] = data end)
    and one.events.on("move.finished", function(data) finished[#finished + 1] = data end)
    and one.events.on("escort.finished", function(data) escorted[#escorted + 1] = data end)
    and one.events.on("dialogue.closed", function(data) closed[#closed + 1] = data end)
    and two.events.on("move.reached", function(data) reachedTwo[#reachedTwo + 1] = data end),
    "the add-ons listen to stops, ends and closes")

SC.State = SC.State or {}
SC.State.active = false
check(Host.seal(), "the add-ons seal")
SC.State.active = true
-- As the bootstrap binds them after the seal.
Control.bindStopTalk(SC.ApiDialogue.atStop)
Escort.bindStopTalk(SC.ApiDialogue.atStop)
local delivered
Host.startRuntime({
    lowestStockPriority = function() return 2 end,
    register = function(_, _, _, callback) delivered = callback; return true end,
    unregister = function() delivered = nil; return true end,
}, { preciseNowMs = function() return 0 end })
local function drain()
    for _ = 1, 20 do
        if not delivered then return end
        local _, _, more = delivered(nil, 1000)
        if not more then return end
    end
end
local function recordOf(id)
    for _, record in ipairs(Host.ordered()) do
        if record.id == id then return record end
    end
end
local function keys(data)
    local count = 0
    for _ in pairs(data) do count = count + 1 end
    return count
end

-- Route helpers: arrival as the decision loop records it, then the hold.
local function at(x, y, extra)
    local point = { x = x, y = y, z = 0 }
    for key, value in pairs(extra or {}) do point[key] = value end
    return point
end
local function arrive(actor)
    local target = states[actor].target
    if target then actor.x, actor.y = target.x + 0.5, target.y + 0.5 end
    arrived[actor] = states[actor].commandSerial
    SC.Commands.issue(byActor[actor].id, "stay", nil, player)
    held[actor] = states[actor].commandSerial
end
local function step()
    Control.pulse(clock)
    drain()
end
local function lastIssued(x, y)
    local entry = issued[#issued]
    return entry.command == "move_to" and entry.payload.x == x and entry.payload.y == y
end
local function refused(target, path)
    local result = { one.companions.moveTo(mate.id, target) }
    return result[1] == nil and result[2] == "move_invalid" and result[3] == path
end
local function fresh()
    states[mate.actor].order = "follow"
    reached, finished, said = {}, {}, {}
end

-- Shapes: a route stop takes say or dialogue, never both; a plain target neither.
check(refused({ points = { at(12, 10, { say = "Here.", dialogue = "greet" }) } }, "target.points[1]"),
    "a stop with both a line and a conversation is refused")
check(refused({ points = { at(12, 10, { say = "" }) } }, "target.points[1].say")
    and refused({ points = { at(12, 10, { say = "   " }) } }, "target.points[1].say")
    and refused({ points = { at(12, 10, { say = 5 }) } }, "target.points[1].say")
    and refused({ points = { at(12, 10, { say = string.rep("a", 190) }) } }, "target.points[1].say")
    and refused({ points = { at(12, 10, { say = { translate = "UI_St_Missing" } }) } }, "target.points[1].say")
    and refused({ points = { at(12, 10, { say = { translate = "UI_St_Long" } }) } }, "target.points[1].say"),
    "a stop's line is nonblank text of at most 189 bytes or a known key")
check(refused({ points = { at(12, 10), at(13, 10, { dialogue = "nowhere" }) } }, "target.points[2].dialogue")
    and refused({ points = { at(12, 10, { dialogue = "theirs" }) } }, "target.points[1].dialogue")
    and refused({ points = { at(12, 10, { dialogue = 5 }) } }, "target.points[1].dialogue"),
    "a stop's conversation is one of the add-on's own")
check(refused({ x = 12, y = 10, z = 0, say = "Here." }, "target")
    and refused({ x = 12, y = 10, z = 0, dialogue = "greet" }, "target"), "a plain move carries neither")
check(#issued == 0 and Control.activeCount() == 0, "a refused stop gives no order")
local longest = one.companions.moveTo(mate.id, { points = { at(12, 10, { say = string.rep("a", 189) }) } })
check(longest ~= nil and one.companions.stopMove(longest) == true, "a 189-byte line is accepted")
fresh()

-- A line at a stop: said on arrival, wherever the player is; the route goes on.
local caller = { say = "Over here." }
local route = one.companions.moveTo(mate.id, { points = { at(40, 10), at(42, 10, caller), at(44, 10) } })
caller.say = "Changed."
check(route ~= nil and lastIssued(40, 10), "a route with a line starts")
arrive(mate.actor)
step()
check(#reached == 1 and reached[1].talk == nil and reached[1].talkReason == nil and keys(reached[1]) == 4
    and #said == 0, "a stop with neither reports no talk")
arrive(mate.actor)
step()
check(#said == 1 and said[1].actor == mate.actor and said[1].line == "Over here."
    and said[1].topic == "addon.st.one.stop", "the stop's line is said on arrival, as it was given")
check(#reached == 2 and reached[2].talk == "said" and reached[2].talkReason == nil and keys(reached[2]) == 5,
    "move.reached reports the line as said")
check(lastIssued(44, 10), "a line holds nothing: the next leg starts")
check(#reachedTwo == 0, "another add-on never hears these stops")
arrive(mate.actor)
step()
check(one.companions.moveStatus(route) == "arrived" and #said == 1, "the route arrives with its one line")

-- A translated line in the player's language; a line LF cannot say is skipped.
fresh()
route = one.companions.moveTo(mate.id, { points = { at(46, 10, { say = { translate = "UI_St_Here" } }),
    at(48, 10, { say = "Again." }) } })
arrive(mate.actor)
step()
check(#said == 1 and said[1].line == "Here we are." and reached[1].talk == "said", "a key is said in the player's language")
refuseSpeech = true
arrive(mate.actor)
step()
refuseSpeech = false
check(#said == 1 and reached[2].talk == "skipped" and reached[2].talkReason == "person_unavailable"
    and one.companions.moveStatus(route) == "arrived", "a line LF cannot say is skipped, and the route still ends")

-- A conversation at a stop, in range: it opens on arrival and holds the
-- route until it closes; the stop's wait starts then.
fresh()
mate.actor.x = 14.5
route = one.companions.moveTo(mate.id, { points = { at(16, 10, { dialogue = "greet", wait = 3 }), at(18, 10) } })
arrive(mate.actor)
local issuedAtStop = #issued
step()
check(#reached == 1 and reached[1].talk == "opened" and reached[1].talkReason == nil,
    "move.reached reports the conversation as opened")
local view = Dialogue.current()
check(Dialogue.isOpen() and view.owner == "st.one" and view.name == "greet" and view.id == mate.id,
    "the add-on's conversation opens with the companion")
check(Positioning.activeConversation(mate.actor) ~= nil, "the companion walks over to talk")
clock = clock + 10000
step()
check(#issued == issuedAtStop and one.companions.moveStatus(route) == "pending"
    and select(3, one.companions.moveStatus(route)) == 1, "the route holds while the companion walks over")
mate.actor.x = player.x + 1.5
Positioning.updateConversation(mate.actor, {})
clock = clock + 120000
step()
check(Dialogue.current().node == "a" and #issued == issuedAtStop, "an open window holds it too")
check(Dialogue.close() == true, "the player closes it")
drain()
check(#closed == 1 and closed[1].reason == "player" and closed[1].id == mate.id, "the add-on hears it close")
step()
check(two.dialogue.open(mate.id, "theirs") == true, "the player then talks with the companion about something else")
clock = clock + 2999
step()
check(#issued == issuedAtStop, "the stop's wait starts when the conversation closes")
clock = clock + 1
step()
check(lastIssued(18, 10) and #reached == 1,
    "after the wait the next leg starts, held only by the stop's own conversation; the stop was reached once")
Dialogue.close()
drain()
arrive(mate.actor)
step()
check(one.companions.moveStatus(route) == "arrived", "the route arrives")

-- A conversation that cannot open is skipped with LF's reason; the wait
-- runs from arrival.
local function skippedAt(setup, undo, reason, message)
    fresh()
    mate.actor.x, mate.actor.y = 14.5, 10.5
    route = one.companions.moveTo(mate.id, { points = { at(16, 10, { dialogue = "greet", wait = 2 }) } })
    arrive(mate.actor)
    setup()
    step()
    undo()
    local open = Dialogue.isOpenWith("st.one", mate.id, "greet")
    clock = clock + 2000
    step()
    check(reached[1].talk == "skipped" and reached[1].talkReason == reason and not open
        and one.companions.moveStatus(route) == "arrived", message)
end
skippedAt(function() mate.actor.x = 27 end, function() end, "person_too_far",
    "past 16 m the conversation is skipped")
skippedAt(function() mate.actor.z = 1 end, function() mate.actor.z = 0 end, "person_too_far",
    "on another floor it is skipped")
skippedAt(function() threats[mate.actor] = 1 end, function() threats[mate.actor] = nil end, "danger_nearby",
    "with danger near it is skipped")
check(two.dialogue.open(mate.id, "theirs") == true, "another add-on's conversation opens")
skippedAt(function() end, function() end, "dialogue_busy", "while another conversation is open it is skipped")
Dialogue.close()
drain()
local oneRecord = recordOf("st.one")
Host.disable(oneRecord, "dialogue", "test")
skippedAt(function() end, function() end, "api_unavailable", "an add-on whose conversations are disabled is skipped")
oneRecord.disabled.dialogue = nil

-- A newer order ends the held route; the conversation stays the player's.
fresh()
mate.actor.x, mate.actor.y = 14.5, 10.5
route = one.companions.moveTo(mate.id, { points = { at(16, 10, { dialogue = "greet" }), at(18, 10) } })
arrive(mate.actor)
step()
check(Dialogue.isOpen(), "a stop's conversation is open")
SC.Commands.issue(mate.id, "follow", nil, player)
step()
check(one.companions.moveStatus(route) == "interrupted" and select(2, one.companions.moveStatus(route)) == "order_changed"
    and Dialogue.isOpen(), "a newer order ends the route and leaves the conversation open")
Dialogue.close()
drain()

-- Escorts: shapes.
local function escortRefused(target, path)
    local result = { one.people.escort(walker.id, target) }
    return result[1] == nil and result[2] == "escort_invalid" and result[3] == path
end
local here = { x = 12, y = 10 }
check(escortRefused({ at = here, radius = 3, say = "Here.", dialogue = "greet" }, "target"),
    "an escort with both a line and a conversation is refused")
check(escortRefused({ at = here, radius = 3, say = "" }, "target.say")
    and escortRefused({ at = here, radius = 3, say = string.rep("a", 190) }, "target.say")
    and escortRefused({ at = here, radius = 3, say = { translate = "UI_St_Missing" } }, "target.say"),
    "an escort's line is checked like a stop's")
check(escortRefused({ at = here, radius = 3, dialogue = "nowhere" }, "target.dialogue")
    and escortRefused({ at = here, radius = 3, dialogue = "theirs" }, "target.dialogue"),
    "an escort's conversation is one of the add-on's own")

-- Arrival with a line: said once the person is a stranger again.
local function escortTo(target, callback)
    walker.actor.x, walker.actor.y, walker.actor.dead = 30.5, 10.5, nil
    player.x, player.y = 10.5, 10.5
    said, escorted = {}, {}
    return one.people.escort(walker.id, target, callback)
end
local function bothThere(x, y)
    walker.actor.x, walker.actor.y = x + 0.5, y + 0.5
    player.x, player.y = x + 1.5, y + 0.5
    Escort.pulse()
    drain()
end
local calls = {}
local handle = escortTo({ at = here, radius = 3, say = "Thanks for the walk." },
    function(data) calls[#calls + 1] = data end)
check(handle ~= nil and walker.recruited == true, "an escort with a line starts")
bothThere(12, 10)
check(#said == 1 and said[1].actor == walker.actor and said[1].line == "Thanks for the walk."
    and said[1].recruited == false, "the end's line is said by the person, a stranger again")
check(#escorted == 1 and escorted[1].outcome == "arrived" and escorted[1].talk == "said"
    and escorted[1].talkReason == nil and keys(escorted[1]) == 4, "escort.finished reports the line")
check(#calls == 1 and calls[1].talk == "said" and calls[1].talkReason == nil, "the callback gets it too")

-- Arrival with a conversation in range: it opens with the stranger.
handle = escortTo({ at = here, radius = 3, dialogue = "greet" })
bothThere(12, 10)
view = Dialogue.current()
check(escorted[1].talk == "opened" and Dialogue.isOpen() and view.id == walker.id and view.name == "greet"
    and walker.recruited == false, "the end's conversation opens with the stranger")
Dialogue.close()
drain()

-- Only an arrival runs it; any other end reports why it was skipped.
handle = escortTo({ at = here, radius = 3, dialogue = "greet", hours = 1 })
hour = hour + 1
Escort.pulse()
drain()
hour = hour - 1
check(escorted[1].outcome == "timed_out" and escorted[1].talk == "skipped" and escorted[1].talkReason == "timed_out"
    and not Dialogue.isOpen() and #said == 0, "a timed-out escort skips its conversation")
handle = escortTo({ at = here, radius = 3, say = "Never said." })
check(one.people.stopEscort(handle) == true, "an escort with a line is stopped")
drain()
check(escorted[1].outcome == "interrupted" and escorted[1].talk == "skipped"
    and escorted[1].talkReason == "interrupted" and #said == 0, "a stopped escort skips its line")
handle = escortTo({ at = here, radius = 3, say = "Never said." })
walker.actor.dead = true
Escort.pulse()
drain()
walker.actor.dead = nil
check(escorted[1].outcome == "died" and escorted[1].talk == "skipped" and escorted[1].talkReason == "died"
    and #said == 0, "a death skips it")
-- The body keeps its hold until LF retires it; drop it here by hand.
Escort.reset()
walker.recruited = false
handle = escortTo({ at = here, radius = 3 })
bothThere(12, 10)
check(escorted[1].talk == nil and escorted[1].talkReason == nil and keys(escorted[1]) == 3,
    "an escort with neither reports no talk")

-- Arrival, but the conversation cannot open or the person is not yet free.
handle = escortTo({ at = here, radius = 3, dialogue = "greet" })
threats[walker.actor] = 1
bothThere(12, 10)
threats[walker.actor] = nil
check(escorted[1].talk == "skipped" and escorted[1].talkReason == "danger_nearby" and not Dialogue.isOpen(),
    "with danger near the end's conversation is skipped")
refuseEnd = true
handle = escortTo({ at = here, radius = 3, say = "Not yet." })
bothThere(12, 10)
check(escorted[1].talk == "skipped" and escorted[1].talkReason == "person_unavailable" and #said == 0,
    "a person LF cannot release yet says nothing")
refuseEnd = false
clock = clock + 5000
Escort.pulse()
check(walker.recruited == false and #said == 0, "the release is retried, and the line is not said late")

-- Saved with the person: the line or conversation comes back with the escort.
handle = escortTo({ at = here, radius = 3, say = { translate = "UI_St_Here" } })
local saved = Escort.savedData(walker)
check(type(saved.say) == "table" and saved.say.translate == "UI_St_Here" and saved.dialogue == nil,
    "the escort's line is saved")
local copied = Escort.copySaved(saved, "st.one", walker.key)
check(copied ~= nil and copied.say.translate == "UI_St_Here" and copied.say ~= saved.say, "it is restored as a copy")
local function rejects(edit, message)
    local value = Escort.savedData(walker)
    edit(value)
    check(Escort.copySaved(value, "st.one", walker.key) == nil, message)
end
rejects(function(value) value.say = "" end, "a blank saved line is dropped")
rejects(function(value) value.say = { translate = 5 } end, "a malformed saved key is dropped")
rejects(function(value) value.dialogue = "greet" end, "a saved line and conversation together are dropped")
rejects(function(value) value.say, value.dialogue = nil, "Bad Name" end, "a malformed saved conversation name is dropped")
local savedTalk = Escort.savedData(walker)
savedTalk.say, savedTalk.dialogue = nil, "greet"
local restoredTalk = Escort.copySaved(savedTalk, "st.one", walker.key)
check(restoredTalk ~= nil and restoredTalk.dialogue == "greet" and restoredTalk.say == nil, "a saved conversation comes back")
Escort.reset()
check(Escort.bindRestored(walker, copied) == true, "the restored escort binds")
bothThere(12, 10)
check(#said == 1 and said[1].line == "Here we are." and escorted[1].talk == "said", "the restored escort says its line")

-- A disabled add-on's escort ends quietly: no line, no event.
handle = escortTo({ at = here, radius = 3, say = "Quiet." })
Escort.dropOwner("st.one")
drain()
check(#said == 0 and #escorted == 0, "a quiet end says nothing")
Escort.pulse()

-- What reaches an add-on: talk with a reason only when skipped, one of three words.
reached = {}
local function heardAfter(talk, reason)
    SC.Lifecycle.publishMoveReached("st.one", mate.id, "lf-move:1:1", 1, 1, talk, reason)
    drain()
    return #reached
end
check(heardAfter("said", nil) == 1 and heardAfter("skipped", "danger_nearby") == 2
    and reached[2].talkReason == "danger_nearby", "well-formed talk fields reach the add-on")
check(heardAfter("skipped", nil) == 2 and heardAfter("said", "why") == 2 and heardAfter("shouted", nil) == 2
    and heardAfter(nil, "why") == 2 and heardAfter("skipped", string.rep("r", 65)) == 2,
    "malformed talk fields never reach an add-on")

print("API_STOP_TALK_PASS checks=" .. checks)
