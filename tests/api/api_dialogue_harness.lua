-- SPDX-License-Identifier: MIT
-- API 1.0 step Q5a through the public facade, with all calls available:
-- lf.dialogue.define / open, the conversation model (SCAddonDialogue) and
-- the owner-only dialogue.closed event. LF's real SCPositioning stages the
-- walk-over and holds the person while the conversation is open; the walk
-- itself is native and is proven by the live -DialogueProbe.

local SC = LivingFellows
local API, Host, Dialogue, Positioning = SC.API, SC.ApiHost, SC.AddonDialogue, SC.Positioning
local U = SC.GameplayUtil
local checks = 0
-- The group loads every module up front; registration's requires are no-ops.
function require() return true end

local function check(value, message)
    checks = checks + 1
    assert(value, "api dialogue check " .. tostring(checks) .. ": " .. message)
end

-- The runtime task: woken by an open conversation, asleep when it closes.
local taskOn
SC.Scheduler = { setEnabled = function(name, on)
    assert(name == "addon-dialogue", "a conversation woke another task")
    taskOn = on
    return true
end }
local clock = 100000
U.nowMs = function() return clock end
U.position = function(value) if type(value) == "table" and value.x then return value.x, value.y, value.z end end
U.isDead = function(value) return type(value) == "table" and value.dead == true end
U.isValidActor = function(value) return type(value) == "table" and value.x ~= nil and not value.removed end
local stops, poses = 0, {}
U.stop = function() stops = stops + 1; return true end
U.move = function(_, _, options) poses[#poses + 1] = options.action; return true end
SC.Navigation = { conversationAccess = function() return true end }

local function body(x, y, z)
    local actor = { x = x, y = y, z = z or 0 }
    function actor:getVehicle() return self.vehicle end
    return actor
end
local player = body(10.5, 10.5)
local playerGone = false
function getSpecificPlayer() if not playerGone then return player end end

-- People: companions, an add-on's strangers and Folk, passers-by.
local records, snapshots = {}, {}
local function person(id, fields)
    local record = { id = id, actor = body(12.5, 10.5), runtime = {} }
    for key, value in pairs(fields or {}) do record[key] = value end
    records[id] = record
    return record
end
SC.Registry = {
    byId = function(id) return records[id] end,
    isActive = function(actor, id) return records[id] ~= nil and records[id].actor == actor and not actor.retired end,
}
SC.PeopleStrangers = {
    source = function(record) return record.source, record.folk end,
    folkOwner = function(folk) return folk:match("^([^:]+):") end,
    is = function(record) return record.stranger == true end,
    isFolk = function(record) return record.folk ~= nil or record.camp == true end,
    isCampMember = function(record) return record.camp == true end,
}
-- A robber held by the add-on's standoff (API 1.0, 0.27.471).
SC.AddonStandoff = { holds = function(record) return record.robbing == true end }
SC.Senses = { cached = function(actor, runtime)
    assert(runtime ~= nil, "danger was read without the person's runtime")
    return snapshots[actor]
end }
local homeIds = {}
SC.Expedition = { isMember = function(actor) return actor.expedition == true end }
SC.HomeTrip = { isMemberId = function(id) return homeIds[id] == true end }

local ally = person("sc-ally", { recruited = true })
local walker = person("sc-walker", { source = "dg.a1", stranger = true })
local folk = person("sc-folk", { source = "dg.a1", folk = "dg.a1:visitor" })
local theirs = person("sc-theirs", { source = "dg.a2", stranger = true })
local passerby = person("sc-passerby")
local former = person("sc-former", { source = "dg.a1" })
local bandit = person("sc-bandit", { source = "dg.a1", camp = true })
local robber = person("sc-robber", { source = "dg.a1", stranger = true, robbing = true })

-- English and the player's language for translation keys. No bridge yet:
-- keys queue and are checked when the add-ons seal.
local english = { UI_Dg_Ask = "Got a bandage to spare?", UI_Dg_Give = "Give a bandage" }
local locale = { UI_Dg_Ask = "Got any bandage at all?" }
local bridge = {
    addonEnglishText = function(key) return english[key] end,
    addonLocaleText = function(key) return locale[key] or english[key] end,
}
SCBridge = nil
local logged, oldPrint = {}, print
print = function(line)
    if type(line) == "string" and line:find("[LivingFellows/api]", 1, true) then logged[#logged + 1] = line
    else oldPrint(line) end
end
local function loggedText(text)
    for _, line in ipairs(logged) do
        if line:find(text, 1, true) then return true end
    end
    return false
end

-- Add-ons: two with the same API.
local one = assert(API.addon({ id = "dg.a1", name = "Dialogue one", version = "1", api = "1.0" }))
local two = assert(API.addon({ id = "dg.a2", name = "Dialogue two", version = "1", api = "1.0" }))
check(type(one.dialogue) == "table" and type(one.dialogue.define) == "function"
    and type(one.dialogue.open) == "function", "a 1.0 add-on has lf.dialogue.define and open")
local heardOne, heardTwo = {}, {}
check(one.events.on("dialogue.closed", function(data) heardOne[#heardOne + 1] = data end)
    and two.events.on("dialogue.closed", function(data) heardTwo[#heardTwo + 1] = data end),
    "a 1.0 add-on can listen to dialogue.closed")

-- Definitions. The world the checks read: a bandage, and how often they ran.
local world = { bandages = 1, offered = 0, gave = 0, failNext = false }
local counts = {}
local function counted(name, result)
    return function(id)
        counts[name] = (counts[name] or 0) + 1
        if type(result) == "function" then return result(id) end
        return result
    end
end
local function node(text, choices) return { text = text, choices = choices } end
local function leave(label) return { label = label or "Leave", close = true } end
local function valid()
    return { name = "probe", start = "a", nodes = { a = node("Hello.", { leave() }) } }
end
local function refusedAt(result, path, reason)
    return result[1] == false and result[2] == (reason or "dialogue_invalid") and result[3] == path
end
local function bad(edit, path, reason, message)
    local definition = valid()
    edit(definition)
    check(refusedAt({ one.dialogue.define(definition) }, path, reason), message .. " names " .. path)
end
check(refusedAt({ one.dialogue.define(5) }, "definition"), "a definition must be a table")
check(refusedAt({ one.dialogue.define(setmetatable(valid(), {})) }, "definition"), "a definition must be plain")
bad(function(d) d.speaker = "x" end, "speaker", nil, "an unknown field")
bad(function(d) d[1] = "x" end, "definition", nil, "a list entry")
bad(function(d) d.name = "Bad Name" end, "name", nil, "a name outside the Name format")
bad(function(d) d.name = nil end, "name", nil, "a missing name")
bad(function(d) d.nodes = "a" end, "nodes", nil, "nodes that are not a table")
bad(function(d) d.nodes = {} end, "nodes", nil, "no nodes")
bad(function(d)
    for index = 1, 32 do d.nodes["n" .. index] = node("Hi.", { leave() }) end
end, "nodes", nil, "33 nodes")
bad(function(d) d.nodes["Bad Node"] = node("Hi.", { leave() }) end, "nodes", nil, "a node ID outside the Name format")
bad(function(d) d.start = nil end, "start", nil, "a missing start")
bad(function(d) d.start = "nowhere" end, "start", nil, "an unknown start node")
bad(function(d) d.nodes.a = "Hello." end, "nodes.a", nil, "a node that is not a table")
bad(function(d) d.nodes.a.speaker = "x" end, "nodes.a.speaker", nil, "an unknown node field")
bad(function(d) d.nodes.a.text = nil end, "nodes.a.text", nil, "a node without text")
bad(function(d) d.nodes.a.text = "Bad\nline" end, "nodes.a.text", nil, "a control character")
bad(function(d) d.nodes.a.text = {} end, "nodes.a.text", nil, "an empty line list")
bad(function(d) d.nodes.a.text = { "1", "2", "3", "4", "5" } end, "nodes.a.text", nil, "five lines")
bad(function(d) d.nodes.a.text = { "One.", 7 } end, "nodes.a.text[2]", nil, "a bad second line")
bad(function(d) d.nodes.a.text = { [2] = "Two." } end, "nodes.a.text", nil, "a line list with a gap")
bad(function(d) d.nodes.a.choices = { leave(), [3] = leave("Three") } end, "nodes.a.choices", nil, "a choice list with a gap")
bad(function(d) d.nodes.a.text = string.rep("x", 190) end, "nodes.a.text", nil, "a 190-byte line")
bad(function(d) d.nodes.a.choices = nil end, "nodes.a.choices", nil, "a node without choices")
bad(function(d) d.nodes.a.choices = {} end, "nodes.a.choices", nil, "no choices")
bad(function(d)
    for index = 2, 9 do d.nodes.a.choices[index] = leave("Leave " .. index) end
end, "nodes.a.choices", nil, "nine choices")
bad(function(d) d.nodes.a.choices[1] = "Leave" end, "nodes.a.choices[1]", nil, "a choice that is not a table")
bad(function(d) d.nodes.a.choices[1].mood = "x" end, "nodes.a.choices[1].mood", nil, "an unknown choice field")
bad(function(d) d.nodes.a.choices[1].label = nil end, "nodes.a.choices[1].label", nil, "a missing label")
bad(function(d) d.nodes.a.choices[1].label = { translate = "UI_Dg_Ask", extra = 1 } end,
    "nodes.a.choices[1].label", nil, "a key table with another field")
bad(function(d) d.nodes.a.choices[1].next = "a" end, "nodes.a.choices[1]", nil, "both next and close")
bad(function(d) d.nodes.a.choices[1].close = nil end, "nodes.a.choices[1]", nil, "neither next nor close")
bad(function(d) d.nodes.a.choices[1].close = false end, "nodes.a.choices[1].close", nil, "close = false")
bad(function(d) d.nodes.a.choices[1] = { label = "Go", next = "nowhere" } end,
    "nodes.a.choices[1].next", nil, "an unknown destination")
bad(function(d) d.nodes.a.choices[1].available = true end, "nodes.a.choices[1].available", nil,
    "a check that is not a function")
bad(function(d) d.nodes.a.choices[1].run = "go" end, "nodes.a.choices[1].run", nil, "a run that is not a function")
local longest = valid()
longest.name = "longest"
longest.nodes.a.text = { string.rep("x", 189), "Two.", "Three.", "Four." }
for index = 2, 8 do longest.nodes.a.choices[index] = leave("Leave " .. index) end
for index = 1, 31 do longest.nodes["n" .. index] = node("Hi.", { { label = "Back", next = "a" } }) end
check(one.dialogue.define(longest) == true, "189 bytes, four lines, eight choices and 32 nodes fit")

-- The conversations the rest of the run uses, in dg.a1.
local delivery = {
    name = "delivery", start = "ask",
    nodes = {
        ask = node({ { translate = "UI_Dg_Ask" }, "I'll owe you." }, {
            { label = { translate = "UI_Dg_Give" }, next = "thanks",
                available = counted("hasBandage", function() return world.bandages > 0 end),
                run = counted("give", function()
                    if world.failNext then error("fixture run failure") end
                    if world.bandages < 1 then return false end
                    world.bandages, world.gave = world.bandages - 1, world.gave + 1
                    return true
                end) },
            { label = "Ask about the road", next = "road", available = counted("hidden", false) },
            -- Anything but true is a refusal.
            { label = "Offer to help", run = counted("offer", function() world.offered = world.offered + 1; return 1 end),
                next = "thanks" },
            leave("Not now"),
        }),
        thanks = node("Thanks. I won't forget it.", { { label = "Back", next = "ask" }, leave("Goodbye") }),
        road = node("Stay off Route 9.", { leave() }),
    },
}
check(one.dialogue.define(delivery) == true, "a two-branch conversation is accepted")
delivery.nodes.ask.text = "Leaked"
delivery.nodes.ask.choices[1].run = function() error("the original definition leaked") end
check(refusedAt({ one.dialogue.define({ name = "delivery", start = "a", nodes = { a = node("Hi.", { leave() }) } }) },
    "name", "dialogue_taken"), "a second conversation with the same name is dialogue_taken")
check(two.dialogue.define({ name = "delivery", start = "a", nodes = { a = node("Two's own.", { leave() }) } }) == true,
    "another add-on may use the same name")
-- The add-on's errors: a failing check, and a check that tries to open
-- another conversation, click or close.
local tried = {}
check(one.dialogue.define({ name = "errors", start = "a", nodes = { a = node("Careful.", {
    { label = "Broken", next = "a", available = function() error("fixture check failure") end },
    { label = "Truthy", next = "a", available = function() return 1 end },
    { label = "Pushy", next = "a", available = function()
        tried[#tried + 1] = { open = { one.dialogue.open("sc-walker", "delivery") },
            choose = { Dialogue.choose(Dialogue.current().view, 3) }, close = Dialogue.close() }
        return true
    end },
    leave(),
}) } }) == true, "a conversation whose checks misbehave is accepted")
-- A run that tries the same while it runs.
local insideRun = { runs = 0 }
check(one.dialogue.define({ name = "locks", start = "a", nodes = { a = node("Wait.", {
    { label = "Try everything", next = "a", run = function()
        insideRun.runs = insideRun.runs + 1
        insideRun.open = { one.dialogue.open("sc-walker", "delivery") }
        insideRun.choose = { Dialogue.choose(Dialogue.current().view, 1) }
        insideRun.close = Dialogue.close()
        return true
    end },
    leave(),
}) } }) == true, "a conversation whose run misbehaves is accepted")
-- A key with no English text yet is accepted now and checked at seal.
check(one.dialogue.define({ name = "untranslated", start = "a",
    nodes = { a = node({ translate = "UI_Dg_Missing" }, { leave() }) } }) == true,
    "before the bridge, a translation key is queued")
check(one.dialogue.define({ name = "unlabelled", start = "a",
    nodes = { a = node("Hi.", { { label = { translate = "UI_Dg_Gone" }, close = true } }) } }) == true,
    "before the bridge, a label key is queued")
-- A person who leaves during the checks, and one sent away by a run.
local vanish = {}
check(one.dialogue.define({ name = "vanish", start = "a", nodes = { a = node("Hold on.", {
    { label = "Watch", next = "a", available = function()
        if vanish.id then records[vanish.id].runtime.removalPending = true end
        return true
    end },
    leave(),
}) } }) == true, "a conversation whose check removes the person is accepted")
check(one.dialogue.define({ name = "departs", start = "a", nodes = { a = node("Should I go?", {
    { label = "Go", next = "a", run = function() ally.recruited = false; return true end },
    leave(),
}) } }) == true, "a conversation whose run sends the companion away is accepted")
-- Values belong to one opening, even when the same text is a menu topic.
local supplies = assert(API.addon({ id = "dg.supply", name = "Supplies", version = "1", api = "1.0" }))
local supply = { offered = 0, runs = 0, allowed = false }
check(supplies.events.on("dialogue.closed", function(data) supply.last = data.reason end),
    "a value provider's owner can see a failed step close")
local supplier = person("sc-supplier", { source = "dg.supply", stranger = true })
english.UI_Dg_Load, locale.UI_Dg_Load = "Carried {count} of {total}.", "{total} needed, {count} here."
english.UI_Dg_Blocked = "Need {total}."
local deliveryDraft = {
    name = "supplies", start = "ask",
    values = function(id)
        supply.offered = supply.offered + 1
        supply.id = id
        supply.nested = select(2, supplies.dialogue.open(id, "supplies"))
        if supply.error then error("provider error") end
        if supply.gone then records[id].runtime.removalPending = true end
        return supply.defaults
    end,
    nodes = {
        ask = node({ { translate = "UI_Dg_Load" }, "{{name}} {name} {name}." }, {
            { label = "Offer {count}", next = "next", available = function()
                if supply.allowed then return true end
                return false, supply.block or { translate = "UI_Dg_Blocked" }
            end, run = function()
                supply.runs = supply.runs + 1
                return true, supply.updates
            end },
            { label = "Secret", close = true, available = function() return false end },
            leave(),
        }),
        next = node("Now {count} of {total}.", { leave("See {later}") }),
    },
}
bad(function(d) d.values = {} end, "values", nil, "a provider must be callable")
check(supplies.definitions.limits("dialogue").maxValues == 32, "dialogue limits expose the combined value count")
check(supplies.definitions.validate("dialogue", deliveryDraft) and supply.offered == 0,
    "draft validation accepts a provider without calling it")
check(supplies.dialogue.define(deliveryDraft) and supply.offered == 0, "defining also leaves the provider alone")
deliveryDraft.values = function() error("provider reference leaked") end
check(supplies.dialogue.define({ name = "explicit", start = "only",
    nodes = { only = node("{name}", { leave() }) } }), "a conversation may use explicit values alone")
SCBridge = bridge
check(refusedAt({ one.dialogue.define({ name = "missing", start = "a",
    nodes = { a = node("Hi.", { { label = { translate = "UI_Dg_Nope" }, close = true } }) } }) },
    "nodes.a.choices[1].label", "text_key_not_found"), "with the bridge, a missing key is refused at once")
for index = 9, 16 do
    check(one.dialogue.define({ name = "filler" .. index, start = "a", nodes = { a = node("Hi.", { leave() }) } }) == true,
        "conversation " .. index .. " fits")
end
check(refusedAt({ one.dialogue.define({ name = "extra", start = "a", nodes = { a = node("Hi.", { leave() }) } }) },
    "name", "dialogue_limit_reached"), "a 17th conversation is dialogue_limit_reached")

SC.State = SC.State or {}
SC.State.active = false
check(Host.seal(), "the add-ons seal")
SC.State.active = true
check(select(2, one.dialogue.define(valid())) == "api_sealed", "defining after seal is api_sealed")
check(loggedText("nodes.a.text[1]") and loggedText("UI_Dg_Missing"),
    "the queued key without English text is logged with its path at seal")
check(loggedText("nodes.a.choices[1].label") and loggedText("UI_Dg_Gone"), "so is a queued label key")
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
local addonOne = recordOf("dg.a1")

-- Arrival: LF's conversation update, as the decision loop runs it.
local function arrive(record, snapshot)
    record.actor.x, record.actor.y = player.x + 1.5, player.y
    return Positioning.updateConversation(record.actor, snapshot or {})
end
local function closedWith(reason, id, name)
    drain()
    local last = heardOne[#heardOne]
    return last ~= nil and last.reason == reason and last.id == (id or "sc-ally") and last.name == (name or "delivery")
end
local function labels(view)
    local list = {}
    for _, choice in ipairs(view.choices) do list[#list + 1] = choice.label end
    return table.concat(list, "|")
end

-- Opening.
check(select(2, one.dialogue.open("sc-ally", "untranslated")) == "dialogue_not_found"
    and select(2, one.dialogue.open("sc-ally", "unlabelled")) == "dialogue_not_found",
    "a conversation that failed its seal check is not there")
check(select(2, one.dialogue.open("sc-ally", 5)) == "dialogue_not_found", "a name must be a string")
check(select(2, one.dialogue.open("sc-ally", "nowhere")) == "dialogue_not_found", "an unknown name is refused")
check(select(2, two.dialogue.open("sc-ally", "errors")) == "dialogue_not_found", "another add-on's name is not found")
for _, id in ipairs({ "sc-nobody", "sc-theirs", "sc-passerby", "sc-former", 7 }) do
    check(select(2, one.dialogue.open(id, "delivery")) == "person_not_found",
        tostring(id) .. " is not someone this add-on may talk through")
end
-- An add-on's own bandits are read, never talked to (0.27.470).
check(select(2, one.dialogue.open("sc-bandit", "delivery")) == "person_unavailable"
    and select(1, SC.AddonDialogue.readiness("dg.a1", "sc-bandit", "delivery")) == "person_unavailable",
    "the add-on's own camp member is unavailable")
check(select(2, two.dialogue.open(bandit.id, "delivery")) == "person_not_found",
    "a foreign camp member stays hidden")
folk.folk = "dg.a2:visitor"
check(select(2, one.dialogue.open(folk.id, "delivery")) == "person_not_found",
    "a stale source cannot claim another owner's Folk")
folk.folk = "dg.a1:visitor"
-- A robber in the add-on's own standoff is not talked to (0.27.471).
check(select(2, one.dialogue.open("sc-robber", "delivery")) == "person_unavailable",
    "the add-on's own robber is unavailable during its standoff")
robber.robbing = nil
check(select(1, SC.AddonDialogue.readiness("dg.a1", "sc-robber", "delivery")) ~= "person_unavailable",
    "released from the standoff the stranger may be talked to again")
walker.runtime.removalPending = true
check(select(2, one.dialogue.open("sc-walker", "delivery")) == "person_not_found", "someone leaving is not found")
walker.runtime.removalPending = nil
local function unavailable(apply, undo, message)
    apply()
    check(select(2, one.dialogue.open("sc-ally", "delivery")) == "person_unavailable", message)
    undo()
end
unavailable(function() ally.actor.vehicle = {} end, function() ally.actor.vehicle = nil end, "someone in a car is unavailable")
unavailable(function() ally.actor.expedition = true end, function() ally.actor.expedition = nil end,
    "someone on a trip is unavailable")
unavailable(function() homeIds["sc-ally"] = true end, function() homeIds["sc-ally"] = nil end,
    "someone sent home is unavailable")
unavailable(function() player.vehicle = {} end, function() player.vehicle = nil end, "a player in a car cannot start one")
unavailable(function() ally.actor.dead = true end, function() ally.actor.dead = nil end, "the dead cannot talk")
unavailable(function() Positioning.beginConversation(ally.actor, player, { action = "status" }) end,
    function() Positioning.cancelConversation(ally.actor, "test") end, "someone already talking is unavailable")
ally.actor.x = player.x + 16.5
check(select(2, one.dialogue.open("sc-ally", "delivery")) == "person_too_far", "beyond 16 m is too far")
ally.actor.x, ally.actor.z = player.x + 2, 1
check(select(2, one.dialogue.open("sc-ally", "delivery")) == "person_too_far", "another floor is too far")
ally.actor.z = 0
snapshots[ally.actor] = { threatCount = 1 }
check(select(2, one.dialogue.open("sc-ally", "delivery")) == "danger_nearby", "danger near the person refuses it")
snapshots[ally.actor] = { humanThreat = {} }
check(select(2, one.dialogue.open("sc-ally", "delivery")) == "danger_nearby", "an armed stranger counts as danger")
snapshots[ally.actor] = nil
playerGone = true
check(select(2, one.dialogue.open("sc-ally", "delivery")) == "api_unavailable", "no player, no conversation")
playerGone = false
player.dead = true
check(select(2, one.dialogue.open("sc-ally", "delivery")) == "api_unavailable", "a dead player cannot start one")
player.dead = nil
check(taskOn == nil and not Dialogue.isOpen(), "a refused open starts nothing")

-- The walk over, then the first node. The window hears every change.
local changes = 0
Dialogue.listen(function() changes = changes + 1 end)
Dialogue.listen(function() error("a broken window") end)
ally.actor.x = player.x + 12
do -- Two of LF's people chatting give way to the player. Any other talk doesn't.
    local let, chatting = 0, false
    SC.Banter = { inSmallTalk = function(actor) return chatting and actor == ally.actor end,
        releaseExchangeFor = function(actors) let = let + (actors[1] == ally.actor and 1 or 0)
            if chatting then Positioning.cancelConversation(ally.actor, "conversation_interrupted") end end }
    Positioning.beginConversation(ally.actor, player, { action = "camp_talk" })
    check(select(2, one.dialogue.open("sc-ally", "delivery")) == "person_unavailable" and let == 0,
        "someone in a real talk is left alone")
    chatting = true
    check(Dialogue.readiness("dg.a1", "sc-ally", "delivery") == nil, "small talk is no hindrance")
    check(one.dialogue.open("sc-ally", "delivery") == true and let == 1, "and ends when the player asks")
    Dialogue.close()
    SC.Banter, changes = nil, 0
end
check(one.dialogue.open("sc-ally", "delivery") == true, "a companion 12 m away is asked over")
check(taskOn == true and Dialogue.isOpen() and changes == 1, "the conversation task wakes and the window hears it")
check(select(2, two.dialogue.open("sc-walker", "delivery")) == "dialogue_busy",
    "one conversation at a time, whoever asks")
local view = Dialogue.current()
check(view.phase == "approaching" and view.choices == nil and counts.hasBandage == nil,
    "while the person walks over nothing is drawn and no check has run")
check(select(2, Dialogue.choose(view.view, 1)) == "stale", "nothing can be chosen before arrival")
local active = Positioning.activeConversation(ally.actor)
check(active and active.action == "addon_dialogue" and active.allowInPlaceReply == false,
    "LF's approach is staged without an in-place reply")
check(active and active.engineRoute == true, "the walk over goes to the game's own pathfinder")
check(arrive(ally) == true and stops == 1, "on arrival the person stops")
view = Dialogue.current()
check(view.phase == "open" and view.node == "ask" and view.text[1] == "Got any bandage at all?"
    and view.text[2] == "I'll owe you.", "the start node shows both lines in the player's language")
check(labels(view) == "Give a bandage|Offer to help|Not now" and view.choices[1].index == 1
    and view.choices[2].index == 3 and view.choices[3].index == 4,
    "the hidden choice is left out and the rest keep their order")
check(counts.hasBandage == 1 and counts.hidden == 1 and counts.give == nil, "each check ran once and nothing ran")
check(poses[#poses] == "conversation_pose", "the person turns to face the player")
check(changes == 2, "the window hears the first node, and a broken listener is ignored")

-- Held while open: LF's five-second hold is renewed by the task.
for _ = 1, 12 do
    clock = clock + 1000
    Dialogue.pulse()
end
check(Positioning.activeConversation(ally.actor) ~= nil and Dialogue.isOpen(), "the person is held past the hold time")
local snapshotView = view.view
check(select(2, Dialogue.choose(snapshotView, 2)) == "stale", "a hidden choice cannot be clicked")
check(select(2, Dialogue.choose(snapshotView + 1, 1)) == "stale", "a click from another drawing is stale")

-- The inventory changes after the window is drawn.
world.bandages = 0
check(select(2, Dialogue.choose(snapshotView, 1)) == "refreshed" and counts.give == nil,
    "a choice no longer available refreshes without running")
view = Dialogue.current()
check(labels(view) == "Offer to help|Not now" and view.view == snapshotView + 1, "the refreshed node drops it")
check(select(2, Dialogue.choose(snapshotView, 1)) == "stale", "the old drawing's click is stale")

-- run returns false: stay, show the refusal, check again.
local before = counts.hasBandage
check(select(2, Dialogue.choose(view.view, 3)) == "refused" and world.offered == 1, "a refused run stays")
view = Dialogue.current()
check(view.node == "ask" and view.refused == true and counts.hasBandage == before + 1,
    "the node is shown again with the refusal and fresh checks")
world.bandages = 1
Dialogue.close()
drain()
check(closedWith("player") and not Dialogue.isOpen() and taskOn == false, "the player closing it is reason player")
check(Positioning.activeConversation(ally.actor) == nil, "the person is let go")
local keys = 0
for _ in pairs(heardOne[#heardOne]) do keys = keys + 1 end
check(keys == 3 and #heardTwo == 0, "the event carries id, name and reason, to the owner only")

-- Two branches and a repeated click.
local function opened(id, name, actor)
    local record = records[id or "sc-ally"]
    record.actor.x = player.x + 3
    check(one.dialogue.open(id or "sc-ally", name or "delivery") == true, "it opens again")
    arrive(record)
    return Dialogue.current()
end
view = opened()
check(view.refused == false and labels(view) == "Give a bandage|Offer to help|Not now", "it reopens at the start")
check(select(2, Dialogue.choose(view.view, 3)) == "refused" and Dialogue.current().refused == true, "a refusal")
view = Dialogue.current()
check(select(2, Dialogue.choose(view.view, 1)) == "moved" and world.gave == 1, "giving the bandage runs once")
check(Dialogue.current().refused == false, "the refusal clears with the next choice")
check(select(2, Dialogue.choose(view.view, 1)) == "stale" and world.gave == 1, "a repeated click does nothing")
view = Dialogue.current()
check(view.node == "thanks" and view.text[1] == "Thanks. I won't forget it.", "it moves to the declared node")
check(select(2, Dialogue.choose(view.view, 1)) == "moved" and Dialogue.current().node == "ask", "a loop back by a click")
view = Dialogue.current()
check(labels(view) == "Offer to help|Not now", "with no bandage left the give choice is hidden")
check(select(2, Dialogue.choose(view.view, 4)) == "finished", "the other branch closes")
check(closedWith("finished"), "a close choice is reason finished")

-- Locks: while the add-on's run is going, clicks, opens and closing wait.
view = opened("sc-ally", "locks")
check(select(2, Dialogue.choose(view.view, 1)) == "moved" and insideRun.runs == 1, "the run completes once")
check(insideRun.open[1] == false and insideRun.open[2] == "dialogue_busy", "an open during run is dialogue_busy")
check(insideRun.choose[1] == false and insideRun.choose[2] == "stale", "a click during run is stale")
check(insideRun.close == false and Dialogue.isOpen(), "closing during run is refused")
Dialogue.close()
check(closedWith("player", "sc-ally", "locks"), "then it closes normally")

-- A check that tries to change state, and a failing check.
local errorsBefore = addonOne.errors.dialogue or 0
view = opened("sc-ally", "errors")
check(#tried == 1 and tried[1].open[1] == false and tried[1].open[2] == "dialogue_busy",
    "a check that opens a conversation is refused")
check(tried[1].choose[1] == false and tried[1].choose[2] == "stale" and tried[1].close == false,
    "a check cannot click or close")
check(labels(view) == "Pushy|Leave", "a failing check hides only its own choice")
check((addonOne.errors.dialogue or 0) == errorsBefore + 1, "the check's error counts against the add-on")
Dialogue.close()
drain()
check(closedWith("player", "sc-ally", "errors"), "it closes normally")

-- A run error closes it.
world.bandages, world.failNext = 1, true
local runErrors = addonOne.errors.dialogue or 0
view = opened()
check(select(2, Dialogue.choose(view.view, 1)) == "error", "a run error closes")
check(addonOne.errors.dialogue == runErrors + 1, "the run's error counts against the add-on")
check(closedWith("error") and world.gave == 1 and world.bandages == 1 and not Dialogue.isOpen(),
    "the reason is error and nothing applied")
world.failNext = false

-- A click after the player walked off, before the task noticed: it closes
-- with the reason and nothing runs.
view = opened()
player.x = player.x + 20
local giveBefore = counts.give or 0
check(select(2, Dialogue.choose(view.view, 1)) == "distance" and (counts.give or 0) == giveBefore
    and closedWith("distance"), "a click out of range closes as distance without running")
player.x = 10.5

-- Malformed endings are never delivered.
local heardBefore = #heardOne
SC.Lifecycle.publishDialogueClosed("dg.a1", "sc-ally", "delivery", "bogus")
SC.Lifecycle.publishDialogueClosed("dg.a1", "sc-ally", "Bad Name", "player")
SC.Lifecycle.publishDialogueClosed("dg.a1", "not-an-id", "delivery", "player")
drain()
check(#heardOne == heardBefore, "an unknown reason, a bad name or a bad id is not delivered")

-- Closing: distance, floor, danger, departure, death.
local function closesWhen(apply, reason, undo, message, id)
    opened(id)
    apply()
    Dialogue.pulse()
    check(closedWith(reason, id), message)
    if undo then undo() end
end
closesWhen(function() player.x = player.x + 20 end, "distance", function() player.x = 10.5 end,
    "a player walking 16 m away closes it")
closesWhen(function() ally.actor.z = 1 end, "distance", function() ally.actor.z = 0 end, "a floor change closes it")
closesWhen(function() snapshots[ally.actor] = { immediateCount = 1 } end, "danger",
    function() snapshots[ally.actor] = nil end, "combat closes it")
closesWhen(function() ally.robbing = true end, "danger", function() ally.robbing = nil end,
    "a standoff starting with the person closes it with danger")
closesWhen(function() ally.recruited = false end, "departed", function() ally.recruited = true end,
    "a companion who leaves the party closes it")
closesWhen(function() ally.actor.retired = true end, "departed", function() ally.actor.retired = nil end,
    "a person whose actor is gone closes it")
closesWhen(function() ally.actor.dead = true end, "died", function() ally.actor.dead = nil end,
    "a person who dies closes it")
closesWhen(function() player.dead = true end, "died", function() player.dead = nil end, "the player dying closes it")
-- LF's own danger check while held closes with danger too.
opened()
Positioning.updateConversation(ally.actor, { threatCount = 2 })
check(closedWith("danger"), "LF's conversation update seeing danger closes it")
-- LF Talk taking the person over.
opened()
Positioning.beginConversation(ally.actor, player, { action = "status" })
Dialogue.pulse()
check(closedWith("player"), "another conversation with the person closes it")
Positioning.cancelConversation(ally.actor, "test")
-- During the walk: a timeout, and danger.
ally.actor.x = player.x + 10
check(one.dialogue.open("sc-ally", "delivery") == true, "it opens for a walk that will not arrive")
clock = clock + 30000
Dialogue.pulse()
check(Positioning.activeConversation(ally.actor) == nil and closedWith("distance"),
    "a walk that never arrives closes as distance")
check(one.dialogue.open("sc-ally", "delivery") == true, "it opens for a walk danger interrupts")
snapshots[ally.actor] = { threatCount = 1 }
Dialogue.pulse()
check(closedWith("danger"), "danger during the walk closes it")
snapshots[ally.actor] = nil

-- Recruitment changing while open: the add-on's stranger joins the party.
view = opened("sc-walker")
walker.recruited = true
Dialogue.pulse()
check(Dialogue.isOpen(), "a stranger who is recruited mid-conversation stays in it")
-- An escort sets the same mark: another add-on's stranger is still not this one's to talk to.
local escort = SC.PeopleEscort
SC.PeopleEscort = { isEscorted = function(record) return record == walker end }
Dialogue.pulse()
check(Dialogue.isOpen(), "the add-on that escorts a stranger keeps talking to them")
walker.source = "dg.a2"
Dialogue.pulse()
check(closedWith("departed", "sc-walker"), "an escorted stranger of another add-on is not available")
SC.PeopleEscort, walker.source = escort, "dg.a1"
view = opened("sc-walker")
walker.recruited, walker.source = false, "dg.a2"
Dialogue.pulse()
check(closedWith("departed", "sc-walker"), "a stranger who stops being this add-on's closes it")
walker.source = "dg.a1"
-- Folk of the add-on.
opened("sc-folk")
Dialogue.close()
check(closedWith("player", "sc-folk"), "the add-on's Folk can be spoken to")

-- The person leaves during the checks, or the add-on's run sends them away.
vanish.id = "sc-walker"
walker.actor.x = player.x + 3
check(one.dialogue.open("sc-walker", "vanish") == true, "it opens for a person about to leave")
arrive(walker)
check(closedWith("departed", "sc-walker", "vanish") and not Dialogue.isOpen(),
    "a person who leaves during the checks closes it with nothing drawn")
vanish.id, walker.runtime.removalPending = nil, nil
view = opened("sc-ally", "departs")
check(select(2, Dialogue.choose(view.view, 1)) == "departed" and closedWith("departed", "sc-ally", "departs"),
    "a run that sends the companion away closes it as departed")
ally.recruited = true
-- Dismissed during the walk: arrival does not open it.
ally.actor.x = player.x + 8
check(one.dialogue.open("sc-ally", "delivery") == true, "it opens for a companion about to be dismissed")
ally.recruited = false
arrive(ally)
check(closedWith("departed") and not Dialogue.isOpen(), "arrival after a dismissal closes it")
ally.recruited = true
-- LF's positioning state wiped (its own reset), then someone else talks:
-- the next pulse closes it rather than holding another's conversation.
opened()
Positioning.reset()
Positioning.beginConversation(ally.actor, player, { action = "status" })
Dialogue.pulse()
check(closedWith("player") and not Dialogue.isOpen(), "a conversation lost to LF's reset closes it")
Positioning.cancelConversation(ally.actor, "test")
-- A resting patient can answer a story in place. The decision loop never
-- sends an arrival for a patient, so exercise the real hold without arrive().
do
    local actor, oldX = ally.actor, ally.actor.x
    local oldRescue, oldCommands, oldDowntime = SC.Rescue, SC.Commands, SC.Downtime
    local begin, config, access = Positioning.beginConversation, U.config, SC.Navigation.conversationAccess
    local beforeStops, beforePoses, cancelled = stops, #poses, 0
    local resting, anchored, clear, blocked = true, true, true, true
    local options
    actor.x, ally.rescueLeg = player.x + 1, "right"
    U.config = function(name)
        if name == "conversationMaximumDistance" then return 2.25 end
        return config(name)
    end
    SC.Rescue = {
        blocksMovement = function(who) return who == actor and blocked end,
        atRest = function(who) return who == actor and resting end,
    }
    SC.Commands = { patientAtRest = function(who, record)
        return record == ally and anchored and SC.Rescue.atRest(who)
    end }
    SC.Navigation.conversationAccess = function(who, partner)
        return who == actor and partner == player and clear
    end
    SC.Downtime = {
        peek = function() return { active = true } end,
        cancel = function() cancelled = cancelled + 1 end,
    }
    Positioning.beginConversation = function(who, partner, opts)
        options = opts
        return begin(who, partner, opts)
    end
    local function ask()
        options = nil
        return one.dialogue.open(ally.id, "delivery")
    end
    local function refused(reason, message)
        local accepted, why = ask()
        check(not accepted and why == reason and not options and not Dialogue.isOpen()
            and not Positioning.activeConversation(actor) and not taskOn, message)
    end
    local function ends(reason, message)
        local before = #heardOne
        check(closedWith(reason) and #heardOne == before + 1 and not taskOn and not Dialogue.isOpen()
            and not Positioning.activeConversation(actor), message)
    end

    clear = false
    refused("person_unavailable", "a wall prevents a bedside conversation")
    clear, actor.x = true, player.x + 2.5
    refused("person_too_far", "a patient cannot approach from beyond the configured distance")
    actor.x, actor.z = player.x + 1, 1
    refused("person_too_far", "bedside talk cannot cross floors")
    actor.z, resting = 0, false
    refused("person_unavailable", "a patient being carried cannot answer")
    resting, anchored = true, false
    refused("person_unavailable", "rest alone cannot bypass a conflicting command or lease")
    anchored, snapshots[actor] = true, { threatCount = 1 }
    refused("danger_nearby", "an adjacent patient still needs safety")
    snapshots[actor] = nil

    local count, given = world.bandages, world.gave
    world.bandages = 1
    check(ask() and taskOn and Dialogue.current().phase == "open" and Dialogue.current().node == "ask",
        "a patient answers the explicit opening immediately")
    local held = Positioning.activeConversation(actor)
    check(options and options.bedside and options.stay and not options.engineRoute and not options.onReady
        and options.keepOnCancel and held and held.partner == player and held.action == "addon_dialogue"
        and held.stay and held.onCancel and not held.onReady, "a real bedside hold needs no route or arrival")
    check(Positioning.updateConversation(actor, {}) and stops == beforeStops and #poses == beforePoses,
        "even a positioning tick cannot stand or turn a patient")
    local first = Dialogue.current().view
    for _ = 1, 12 do clock = clock + 1000; Dialogue.pulse() end
    check(Positioning.activeConversation(actor) == held and Dialogue.current().view == first,
        "the dialogue task renews the same patient hold")
    check(select(2, Dialogue.choose(first, 1)) == "moved" and Dialogue.current().node == "thanks"
        and world.gave == given + 1, "a bedside answer runs and advances once")
    check(select(2, Dialogue.choose(Dialogue.current().view, 2)) == "finished", "the patient can finish the exchange")
    ends("finished", "finishing releases the bedside hold and reports once")

    actor.x, world.bandages = player.x + 2.25, 1
    check(ask(), "the configured boundary is inclusive")
    actor.x = player.x + 2.5
    Dialogue.pulse()
    ends("distance", "walking out of bedside range releases the patient")
    actor.x = player.x + 1
    check(ask(), "the patient can answer again")
    clear = false
    check(select(2, Dialogue.choose(Dialogue.current().view, 1)) == "distance" and world.gave == given + 1,
        "a wall between drawing and clicking prevents the handover")
    ends("distance", "losing access ends the hold")
    clear = true
    check(ask(), "the patient answers before rescue")
    resting = false
    Dialogue.pulse()
    ends("distance", "losing the resting pose releases the hold")
    resting = true
    check(ask(), "the patient answers before the injury clears")
    blocked = false
    Dialogue.pulse()
    ends("distance", "ending rest never becomes a walking conversation")
    blocked = true
    check(ask(), "the patient answers before a threat")
    snapshots[actor] = { immediateCount = 1 }
    Dialogue.pulse()
    ends("danger", "threats still close a bedside conversation")
    check(stops == beforeStops and #poses == beforePoses and cancelled == 0,
        "bedside talk never moves, stops, turns or cancels downtime")

    snapshots[actor], ally.rescueLeg, actor.x = nil, nil, oldX
    world.bandages, world.gave = count, given
    Positioning.beginConversation, U.config, SC.Navigation.conversationAccess = begin, config, access
    SC.Rescue, SC.Commands, SC.Downtime = oldRescue, oldCommands, oldDowntime
end
-- Another add-on's conversation survives this one being dropped.
check(two.dialogue.open("sc-theirs", "delivery") == true, "another add-on opens one")
theirs.actor.x = player.x + 2
Positioning.updateConversation(theirs.actor, {})
Dialogue.dropOwner("dg.a1")
check(Dialogue.isOpen() and Dialogue.current().text[1] == "Two's own.",
    "dropping one add-on leaves another's conversation open, with its own text")
Dialogue.close()
drain()
check(#heardTwo == 1 and heardTwo[1].reason == "player" and heardTwo[1].id == "sc-theirs", "it hears its own close")

-- Reload: no event, nothing kept; it opens again afterwards.
opened()
local heard = #heardOne
Dialogue.reset()
drain()
check(#heardOne == heard and not Dialogue.isOpen() and taskOn == false, "a reload ends it with no event")
check(Positioning.activeConversation(ally.actor) == nil, "and lets the person go")
view = opened()
check(view.node == "ask", "after a reload the conversation opens from its start")

-- The fifth error disables the add-on's conversations mid-node: the open
-- one closes, the checks after it never run and nothing is drawn.
Dialogue.close()
drain()
addonOne.errors.dialogue = 4
local pushes = #tried
ally.actor.x = player.x + 3
check(one.dialogue.open("sc-ally", "errors") == true, "it opens one check short of being disabled")
local drawn = changes
arrive(ally)
check(closedWith("disabled", "sc-ally", "errors") and #tried == pushes and changes == drawn + 1,
    "the fifth error closes it as disabled before the next check, with nothing drawn")
check(select(2, one.dialogue.open("sc-ally", "delivery")) == "api_unavailable", "a disabled add-on cannot open another")
check(two.dialogue.open("sc-theirs", "delivery") == true, "another add-on still can")
Dialogue.close()
drain()
check(#heardTwo == 2 and heardTwo[2].reason == "player", "and hears its close")

-- A refusal must happen before any approach, even for a later answer.
do
    local id = supplier.id
    local function refused(name, options, reason, field)
        local result, why, path = supplies.dialogue.open(id, name, options)
        check(result == false and reason == why and field == path and not Dialogue.isOpen()
            and not Positioning.activeConversation(supplier.actor),
            "refuse " .. name .. " before approach: " .. reason .. " " .. tostring(field))
    end
    check(supply.offered == 0, "binding never asks for the player's numbers")
    refused("explicit", nil, "dialogue_value_missing", "name")
    refused("explicit", { values = false }, "dialogue_invalid", "values")
    refused("explicit", { extra = true }, "dialogue_invalid", "options")
    refused("explicit", { values = setmetatable({}, {}) }, "dialogue_invalid", "values")
    refused("explicit", { values = { [1] = 3 } }, "dialogue_invalid", "values")
    for _, badValue in ipairs({ false, {}, 0 / 0, math.huge, " ", "broken\nline", string.rep("x", 190) }) do
        refused("explicit", { values = { name = badValue } }, "dialogue_invalid", "values.name")
    end
    supply.defaults = { count = 1, name = "Lee", total = 5 }
    refused("supplies", nil, "dialogue_value_missing", "later")
    supply.defaults.later = "June"
    refused("supplies", { values = { name = string.rep("x", 95) } },
        "dialogue_invalid", "nodes.ask.text[2]")
    local opts = { values = { count = 3, name = "A%1{B}" } }
    for index = 1, 29 do opts.values["v" .. index] = index end
    refused("supplies", opts, "dialogue_invalid", "values")
    opts.values.v29 = nil
    local offered = supply.offered
    check(supplies.dialogue.open(id, "supplies", opts) and supply.id == id and supply.nested == "dialogue_busy",
        "a provider receives the actor without allowing nested opens")
    opts.values.count, supply.defaults.total = 9, 9
    arrive(supplier)
    local page = Dialogue.current()
    check(page.text[1] == "5 needed, 3 here." and page.text[2] == "{name} A%1{B} A%1{B}.",
        "copied overrides, locale field order, escaped braces and literal inserted text")
    check(#page.choices == 2 and page.choices[1].label == "Offer 3" and page.choices[1].disabledReason == "Need 5."
        and page.choices[2].index == 3, "grey reason expands and the hidden reply stays absent")
    page.choices[1].disabledReason = nil
    supply.allowed = true
    check(not Dialogue.choose(page.view, 1) and supply.runs == 0, "a disabled answer cannot be forced after the condition changes")
    Dialogue.close()
    local previous = page.view
    locale.UI_Dg_Load = "Wrong {name}."
    supply.defaults.total = 5
    check(supplies.dialogue.open(id, "supplies"), "the same member opens a fresh conversation")
    arrive(supplier)
    page = Dialogue.current()
    check(page.text[1] == "Carried 1 of 5." and page.choices[1].disabledReason == nil,
        "a translation with a different set of names uses English")
    check(not Dialogue.choose(previous, 1) and supply.runs == 0, "a prior conversation's drawing cannot be reused")
    supply.allowed = false
    check(select(2, Dialogue.choose(page.view, 1)) == "refreshed" and supply.runs == 0
        and Dialogue.current().choices[1].disabledReason == "Need 5.", "a newly blocked reply refreshes grey on click")
    Dialogue.close()
    supply.allowed, supply.updates = true, { count = 4 }
    check(supplies.dialogue.open(id, "supplies"), "the author can update the next step")
    arrive(supplier)
    check(Dialogue.choose(Dialogue.current().view, 1), "an enabled reply advances")
    supply.updates.count = 9
    page = Dialogue.current()
    check(page.text[1] == "Now 4 of 5." and page.choices[1].label == "See June"
        and supply.runs == 1 and supply.offered == offered + 3, "one provider call per open and a detached partial update")
    Dialogue.close()
    supply.updates = { count = math.huge }
    check(supplies.dialogue.open(id, "supplies"), "open before an invalid update")
    arrive(supplier)
    check(select(2, Dialogue.choose(Dialogue.current().view, 1)) == "error" and not Dialogue.isOpen(),
        "invalid changed values cannot reach another line")
    drain()
    supply.last, supply.allowed, supply.block = nil, false, "Need {absent}."
    check(supplies.dialogue.open(id, "supplies") and not loggedText("dialogue_value_missing (absent)"),
        "dynamic reasons are checked at the step, never before approaching")
    arrive(supplier)
    drain()
    check(not Dialogue.current() and supply.last == "error" and loggedText("dialogue_value_missing (absent)"),
        "a missing value in a grey reason refuses the step and names the missing key")
    supply.gone = true
    refused("supplies", nil, "person_not_found", nil)
    supplier.runtime.removalPending, supply.gone, supply.error = nil, false, true
    refused("supplies", nil, "addon_callback_failed", nil)
    check(recordOf("dg.supply").errors.dialogue == 1, "provider errors use the dialogue guard")
end

print = oldPrint
print("api dialogue harness: " .. checks .. " checks passed")
