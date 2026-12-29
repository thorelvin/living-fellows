-- SPDX-License-Identifier: MIT
-- API 1.0 step Q5c: conversations as topics in a companion's Talk tab and
-- in the right-click menu of an add-on's own strangers and Folk, and Folk
-- menu choices that open a conversation. Over the real model, LF's real
-- SCPositioning, SCInteractions, SCPeopleStrangers, SCFolkDefinition, SCAddonFolk and
-- the public facade.

local SC = LivingFellows
local API, Host, Dialogue, Topics = SC.API, SC.ApiHost, SC.AddonDialogue, SC.AddonDialogueTopics
local U = SC.GameplayUtil
local T = ADDON_DIALOGUE_TOPICS
local checks = 0
function require() return true end

local function check(value, message)
    checks = checks + 1
    assert(value, "dialogue topics check " .. tostring(checks) .. ": " .. message)
end

SC.Scheduler = { setEnabled = function() return true end }
local clock = 100000
U.nowMs = function() return clock end
U.position = function(value) if type(value) == "table" and value.x then return value.x, value.y, value.z end end
U.isDead = function(value) return type(value) == "table" and value.dead == true end
U.isValidActor = function(value) return type(value) == "table" and value.x ~= nil end
U.stop = function() return true end
U.move = function() return true end
SC.Navigation = { conversationAccess = function() return true end }

local function body(x, y, id)
    local actor = { x = x, y = y, z = 0, registryId = id }
    function actor:getVehicle() return self.vehicle end
    return actor
end
local player = body(10.5, 10.5)
function getSpecificPlayer() return player end

local records, snapshots = {}, {}
local function person(id, fields)
    local record = { id = id, actor = body(12.5, 10.5, id), runtime = {} }
    for key, value in pairs(fields) do record[key] = value end
    records[id] = record
    return record
end
SC.Registry = {
    byId = function(id) return records[id] end,
    idOf = function(actor) return actor and actor.registryId end,
    isActive = function(actor, id) return records[id] ~= nil and records[id].actor == actor end,
}
local Strangers = SC.PeopleStrangers
SC.Senses = { cached = function(actor) return snapshots[actor] end }
SC.Expedition = { isMember = function(actor) return actor.expedition == true end }
SC.HomeTrip = { isMemberId = function() return false end }
local lowell = person("sc-lowell", { recruited = true })
local walker = person("sc-walker", { source = "tp.a1", recruited = false, personStayUntil = 24 })
local folk = person("sc-folk", { factionId = "pike", recruited = false })
local theirs = person("sc-theirs", { source = "tp.a2", recruited = false, personStayUntil = 24 })
local asked, text = {}, U.text
U.text = function(key, ...)
    asked[key] = true
    return text(key, ...)
end

-- Folk: the binder's world.
local folkBehaviors, met = {}, 0
local group = { oddball = { id = "tp.a1:pike" }, story = { stage = "unmet" }, standing = "Wary", lifecycle = "active" }
SC.Factions = {
    affiliation = function(record)
        if record == folk then return { group = group, member = { actorId = folk.id } } end
    end,
}
SC.Oddballs = {
    add = function(template, behavior) folkBehaviors[template.id] = behavior; return true end,
    markMet = function() met = met + 1 end,
}
SC.FolkMoves = { style = function() return {} end }
SC.FolkExchange = { blocked = function() return false end, settled = function() return true end }
SC.OddballKit = {
    story = function(subject, id) if subject.oddball.id == id then return subject.story end end,
    livingActor = function() return folk.actor end,
    seenWithin = function() return true end,
    ageHours = function() return 0 end,
}
Host.bindFolk(SC.AddonFolk.binder(Host.guard, SC.ApiDialogue))

local logged, oldPrint = {}, print
print = function(line)
    if type(line) == "string" and line:find("[LivingFellows/api]", 1, true) then logged[#logged + 1] = line
    else oldPrint(line) end
end
local function loggedText(...)
    for _, line in ipairs(logged) do
        local all = true
        for _, part in ipairs({ ... }) do
            if not line:find(part, 1, true) then all = false end
        end
        if all then return true end
    end
    return false
end

local addons = {}
for index = 1, 5 do
    addons[index] = assert(API.addon({ id = "tp.a" .. index, name = "Topic add-on " .. index, version = "1", api = "1.0" }))
end
local one, two = addons[1], addons[2]

local function node(text) return { text = text, choices = { { label = "Leave", close = true } } } end
local function conversation(name, topic)
    return { name = name, start = "a", nodes = { a = node("Hello from " .. name .. ".") }, topic = topic }
end
local function refusedAt(result, path, reason)
    return result[1] == false and result[2] == (reason or "dialogue_invalid") and result[3] == path
end

-- A household's menu refers to the member's own dialogue, which can be
-- defined later in file order. Keep validation possible before binding.
Host.bindGroups(SC.AddonGroups.binder())
local family = { name = "family", kind = "household", members = {
    { identity = { gender = "female" }, dialogue = "delivery" },
    { identity = { gender = "male" }, dialogue = "supplies" },
    { identity = { gender = "female" } },
    { identity = { gender = "male" }, dialogue = "road" },
} }
family.kind = "bandits"
check(refusedAt({ one.groups.define(family) }, "members[1].dialogue", "group_definition_invalid"),
    "bandits cannot be assigned a conversation")
family.kind, family.members[1].dialogue = "household", "tp.a1:delivery"
check(refusedAt({ one.definitions.validate("groups", family) }, "members[1].dialogue", "group_definition_invalid"),
    "the member must use a local dialogue name")
family.members[1].dialogue = "delivery"
check(one.definitions.validate("groups", family) and one.groups.define(family), "a household may refer to later bindings")
family.members[1].dialogue, family.name = "other", "absent"
check(one.groups.define(family), "the other add-on alone defines this name")
local offers, foreignOffers = 0, 0
local otherSupplies = conversation("supplies")
otherSupplies.values = function() foreignOffers = foreignOffers + 1; return {} end
check(two.dialogue.define(otherSupplies), "two owners can use the same conversation name")
check(one.dialogue.define({ name = "supplies", start = "a", values = function(id)
    offers = offers + 1
    return { who = id }
end, nodes = { a = node("Hello {who}.") } }), "the member gets a value provider")

-- Topic shapes.
local function badTopic(topic, path, message)
    check(refusedAt({ one.dialogue.define(conversation("bad", topic)) }, path), message .. " names " .. path)
end
badTopic("About it", "topic", "a topic that is not a table")
badTopic({ label = "x", under = "check_in", mood = 1 }, "topic.mood", "an unknown topic field")
badTopic({ under = "check_in" }, "topic.label", "a topic without a label")
badTopic({ label = string.rep("x", 49), under = "check_in" }, "topic.label", "a 49-byte label")
badTopic({ label = "x", under = "trade" }, "topic.under", "an unknown LF topic")
badTopic({ label = "x" }, "topic.under", "a topic without a place")
badTopic({ label = "x", under = "support", available = true }, "topic.available", "a check that is not a function")
check(one.dialogue.define(conversation("longest", { label = string.rep("x", 48), under = "support" })) == true,
    "a 48-byte label fits")

-- tp.a1's topics: one checked, one plain, one whose check fails, and one
-- whose check tries to open, click and close.
local world = { delivery = true, checks = 0, tried = nil }
check(one.dialogue.define(conversation("delivery", { label = "About the delivery", under = "check_in",
    available = function(id)
        if world.fail then error("fixture delivery check failure") end
        world.checks = world.checks + 1
        world.lastId = id
        return world.delivery
    end })) == true, "a topic with a check is accepted")
check(one.dialogue.define(conversation("road", { label = "Talk to Cal Price", under = "get_to_know" })) == true,
    "a topic without a check is accepted")
check(one.dialogue.define(conversation("pushy", { label = "Pushy", under = "check_in",
    available = function(id)
        world.tried = { open = { one.dialogue.open(id, "road") }, close = Dialogue.close() }
        if not world.inside then
            world.inside = true
            world.inner = #Dialogue.topics(id, "talk", "check_in")
            world.inside = nil
        end
        if world.vanish then records[id] = nil end
        return true
    end })) == true, "a topic whose check misbehaves is accepted")
check(refusedAt({ one.dialogue.define(conversation("fifth", { label = "Fifth", under = "support" })) },
    "topic", "dialogue_limit_reached"), "a fifth topic for one add-on is dialogue_limit_reached")
check(one.dialogue.define(conversation("plain")) == true, "a conversation without a topic still fits")
check(one.dialogue.define({ name = "nested", start = "a", nodes = { a = { text = "Look.", choices = {
    { label = "Look around", close = true, run = function(id)
        world.nested = #Dialogue.topics(id, "talk", "check_in")
        return true
    end } } } } }) == true, "a conversation whose choice runs code is accepted")
check(two.dialogue.define(conversation("other", { label = "Two's topic", under = "check_in" })) == true,
    "another add-on's topic is accepted")
check(two.dialogue.define(conversation("untranslated", { label = { translate = "UI_Tp_Missing" }, under = "check_in" })) == true,
    "before the bridge, a label key is queued")
check(two.dialogue.define(conversation("broken", { label = "Broken check", under = "support",
    available = function() error("fixture topic check failure") end })) == true, "a topic whose check errors is accepted")
-- Twelve more for 16 in all, then one too many in tp.a5.
check(addons[3].dialogue.define(conversation("first")) == true, "a plain conversation first does not count")
local refusedChecks = 0
local function hidden() refusedChecks = refusedChecks + 1; return false end
for index = 3, 5 do
    for topic = 1, 4 do
        check(addons[index].dialogue.define(conversation("t" .. topic, { label = "A" .. index .. " topic " .. topic,
            under = "support", available = index == 5 and topic == 3 and hidden or nil })) == true,
            "tp.a" .. index .. " topic " .. topic .. " is accepted")
    end
end
check(addons[5].groups.define({ name = "overflow", kind = "household", members = {
    { identity = { gender = "male" }, dialogue = "t3" },
} }), "a household refers to the seventeenth topic")

-- Folk menu choices that open a conversation.
local function folkDefinition(menu)
    return { name = "pike", identity = { forename = "Nora", surname = "Pike", gender = "female" },
        appearance = { outfit = "Tourist" }, where = { rooms = { "GARAGE" } }, moves = "post", menu = menu }
end
local copyText = function(value) return value end
local function folkRefusal(menu)
    local copy, reason, path = SC.FolkDefinition.copy(folkDefinition(menu), "tp.a1", copyText)
    return copy == nil and reason or nil, path
end
local reason, path
reason, path = folkRefusal({ { name = "chat", label = "Talk", dialogue = "Bad Name" } })
check(path == "menu[1].dialogue", "a conversation choice must name a conversation")
reason, path = folkRefusal({ { name = "chat", label = "Talk", dialogue = "delivery", run = function() end } })
check(path == "menu[1]", "a choice cannot have both run and a conversation")
reason, path = folkRefusal({ { name = "chat", label = "Talk" } })
check(path == "menu[1].run", "a choice still needs run or a conversation")
check(SC.FolkDefinition.copy(folkDefinition({ { name = "chat", label = "Talk", dialogue = "delivery" } }),
    "tp.a1", copyText).menu[1].dialogue == "delivery", "a conversation choice is copied")
check(one.folk.define(folkDefinition({
    { name = "chat", label = "Talk business", dialogue = "delivery", available = function() return not world.folkClosed end },
    { name = "ghost", label = "Nothing here", dialogue = "nowhere" },
    { name = "wave", label = "Wave", run = function() return nil end },
})) == true, "an add-on's Folk with conversation choices is accepted")

SCBridge = { addonEnglishText = function() return nil end, addonLocaleText = function() return nil end }
SC.State = SC.State or {}
SC.State.active = false
check(Host.seal(), "the add-ons seal")
SC.State.active = true
check(loggedText("tp.a2:untranslated", "topic.label"), "an untranslated topic label is logged with its path at seal")
check(loggedText("tp.a5:t3", "topic", "dialogue_limit_reached") and loggedText("tp.a5:t4", "topic", "dialogue_limit_reached"),
    "the 17th and 18th topics are refused at seal")
check(one.dialogue.open("sc-lowell", "plain") == true and Dialogue.close(), "a conversation without a topic still opens")
check(two.dialogue.open("sc-lowell", "untranslated") == true and Dialogue.close(),
    "a conversation whose topic failed still opens")
local delivered
Host.startRuntime({
    lowestStockPriority = function() return 2 end,
    register = function(_, _, _, callback) delivered = callback; return true end,
    unregister = function() delivered = nil; return true end,
}, { preciseNowMs = function() return 0 end })

local function labels(list)
    local out = {}
    for _, entry in ipairs(list) do out[#out + 1] = entry.label end
    return table.concat(out, "|")
end

-- The model's lists.
check(labels(Dialogue.topics("sc-lowell", "talk", "check_in")) == "About the delivery|Pushy|Two's topic",
    "a companion's check_in topics in add-on order, the failed one left out")
check(world.lastId == "sc-lowell", "the check is given the person's ID")
check(world.tried and world.tried.open[1] == false and world.tried.open[2] == "dialogue_busy"
    and world.tried.close == false and not Dialogue.isOpen(), "a topic check cannot open or close a conversation")
check(world.inner == 0, "a topic check is offered no topics")
check(labels(Dialogue.topics("sc-lowell", "talk", "get_to_know")) == "Talk to Cal Price", "get_to_know holds its own")
local support = Dialogue.topics("sc-lowell", "talk", "support")
check(#support == 11 and support[1].label == string.rep("x", 48) and support[11].label == "A5 topic 2",
    "support: the 48-byte label, tp.a3 to tp.a5 up to 16 topics, the erroring check left out")
check(labels(Dialogue.topics("sc-walker", "talk", "check_in")) == "", "a stranger has no Talk tab topics")
check(labels(Dialogue.topics("sc-lowell", "menu")) == "", "a companion gets no menu topics")
local walkerMenu = Dialogue.topics("sc-walker", "menu")
check(labels(walkerMenu) == string.rep("x", 48) .. "|About the delivery|Talk to Cal Price|Pushy"
    and walkerMenu[1].ownerLabel == "Topic add-on 1", "a stranger's menu topics are only its own add-on's, in define order")
world.delivery = false
check(labels(Dialogue.topics("sc-lowell", "talk", "check_in")) == "Pushy|Two's topic", "a check saying no hides the topic")
world.delivery = true
check(labels(Dialogue.topics("sc-nobody", "talk", "check_in")) == "", "an unknown person has no topics")
world.vanish = true
check(labels(Dialogue.topics("sc-lowell", "talk", "check_in")) == "About the delivery",
    "a person gone during a check is listed no further")
world.vanish, records["sc-lowell"] = nil, lowell

-- The Talk tab.
local detail = { metrics = { buttonHeight = 25 } }
local function tab(under)
    local panel = ISButton:new(0, 0, 300, 800, "")
    local y = Topics.build(detail, panel, 40, { id = "sc-lowell" }, under)
    return panel, y
end
local panel, endY = tab("check_in")
local buttons = panel.children
check(#buttons == 3 and buttons[1].title == "About the delivery" and buttons[3].title == "Two's topic",
    "one button per topic, in order")
check(buttons[1].y == 40 and buttons[2].y == 69 and endY == 127 and buttons[1].width == 272,
    "laid out like LF's own Talk buttons")
check(buttons[1].translucent and buttons[1].enable == true and buttons[1].tooltip == "About the delivery",
    "a ready topic is enabled, styled like LF's buttons")
local delivery = buttons[1]
local checksBefore = world.checks
local function frame()
    T.clock = T.clock + 600
    for _, button in ipairs(buttons) do button:prerender() end
end
lowell.actor.x = 40
delivery:prerender()
check(delivery.enable == true, "the greyed state waits for the next check, half a second on")
frame()
check(delivery.enable == false and delivery.tooltip == "Get within 16 meters to talk.", "too far: greyed, with the reason")
check(asked.UI_SC_Dialogue_TooFar, "the reason is LF's translated line")
lowell.actor.x, lowell.actor.z = 12.5, 1
frame()
check(delivery.tooltip == "Move to the same floor to talk.", "another floor uses LF's own line")
lowell.actor.z = 0
snapshots[lowell.actor] = { threatCount = 1 }
frame()
check(delivery.tooltip == "Deal with the danger first.", "danger near")
snapshots[lowell.actor] = nil
lowell.actor.expedition = true
frame()
check(delivery.tooltip == "This companion is on an expedition. Use the radio for orders.", "on an expedition")
lowell.actor.expedition, lowell.actor.vehicle = nil, {}
frame()
check(delivery.tooltip == "They can't talk right now.", "in a car: the general line")
lowell.actor.vehicle = nil
check(one.dialogue.open("sc-walker", "road") == true, "another conversation opens")
frame()
check(delivery.tooltip == "Finish this conversation first.", "while another is open")
Dialogue.close()
frame()
check(delivery.enable == true and delivery.tooltip == "About the delivery", "ready again")
lowell.actor.x = 40
delivery:forceClick()
delivery:prerender()
check(not Dialogue.isOpen() and delivery.enable == false, "a refused click checks again at once")
lowell.actor.x = 12.5
frame()
check(world.checks == checksBefore, "the greyed state never calls the add-on's check")
delivery:forceClick()
local view = Dialogue.current()
check(view and view.owner == "tp.a1" and view.name == "delivery" and view.id == "sc-lowell"
    and world.checks == checksBefore + 1, "a click checks again and opens the conversation")
Dialogue.close()
world.delivery = false
delivery:forceClick()
check(not Dialogue.isOpen() and T.refreshed[#T.refreshed] == "sc-lowell", "a click the check now refuses rebuilds the tab")
world.delivery = true
lowell.actor.x = 40
check(select(2, Dialogue.openTopic("tp.a1", "sc-lowell", "delivery")) == "person_too_far", "a topic out of range does not open")
lowell.actor.x = 12.5
check(select(2, Dialogue.openTopic("tp.a1", "sc-walker", "other")) == "dialogue_not_found", "another add-on's name is not ours")
check(select(2, Dialogue.openTopic("tp.a2", "sc-walker", "other")) == "person_not_found",
    "another add-on's stranger cannot be opened through a topic")
local before = world.checks
check(select(2, Dialogue.openTopic("tp.a1", "sc-theirs", "delivery")) == "person_not_found" and world.checks == before,
    "another add-on's stranger is refused before the check runs")
check(one.dialogue.open("sc-walker", "road") == true, "a conversation opens")
check(select(2, Dialogue.openTopic("tp.a1", "sc-lowell", "delivery")) == "dialogue_busy" and world.checks == before,
    "a click while another is open is refused before the check runs")
Dialogue.close()
check(one.dialogue.open("sc-lowell", "nested") == true, "the conversation with code opens")
lowell.actor.x = player.x + 1.5
SC.Positioning.updateConversation(lowell.actor, {})
lowell.actor.x = 12.5
view = Dialogue.current()
check(view and view.node == "a", "it reaches its first step")
Dialogue.choose(view.view, 1)
check(world.nested == 0 and not Dialogue.isOpen(), "the add-on's choice code is offered no topics")
local _, nothing = tab("support")
check(nothing == 40 + 11 * 29, "the support tab lists its eleven")

-- A companion busy with a camp activity stops it and comes over; a refused
-- stop is tried again once a second on the way, never after arrival.
local quiet, cancels, cancelOk = {}, {}, true
SC.Downtime = {
    peek = function(actor) return quiet[actor] end,
    cancel = function(actor, reason)
        cancels[#cancels + 1] = reason
        if cancelOk then quiet[actor] = nil end
        return cancelOk
    end,
}
quiet[lowell.actor] = { active = { kind = "sit" } }
check(one.dialogue.open("sc-lowell", "road") == true and #cancels == 1 and cancels[1] == "addon_dialogue"
    and quiet[lowell.actor] == nil, "opening stops the companion's camp activity")
Dialogue.close()
cancelOk = false
quiet[lowell.actor] = { active = { kind = "read" } }
check(one.dialogue.open("sc-lowell", "road") == true and #cancels == 2, "a refused stop still opens")
Dialogue.pulse()
check(#cancels == 2, "the stop is not tried again within a second")
clock = clock + 1000
Dialogue.pulse()
check(#cancels == 3, "it is tried again a second later, on the way")
lowell.actor.x = player.x + 1.5
SC.Positioning.updateConversation(lowell.actor, {})
lowell.actor.x = 12.5
clock = clock + 1000
Dialogue.pulse()
check(Dialogue.current().node == "a" and #cancels == 3, "after arrival it is not tried again")
Dialogue.close()
cancelOk, quiet[lowell.actor] = true, nil
check(one.dialogue.open("sc-lowell", "road") == true and #cancels == 3, "no activity, nothing to stop")
Dialogue.close()
function lowell.actor:isAsleep() return true end
check(select(2, Dialogue.readiness("tp.a1", "sc-lowell", "road")) == nil
    and Dialogue.readiness("tp.a1", "sc-lowell", "road") == "person_unavailable"
    and select(2, one.dialogue.open("sc-lowell", "road")) == "person_unavailable" and #cancels == 3
    and Topics.message(Dialogue.readiness("tp.a1", "sc-lowell", "road")) == "They can't talk right now.",
    "an asleep companion is not woken")
lowell.actor.isAsleep = nil
SC.Downtime = nil

-- The right-click menu.
local menu = T.render({ id = "sc-walker", actor = walker.actor })
check(#menu.options == 1 and menu.options[1].key == "addon.interactions:tp.a1" and menu.options[1].name == "Topic add-on 1",
    "a stranger's topics sit in their add-on's submenu, even with no interactions")
local entries = menu.options[1].child.options
check(#entries == 4 and entries[2].key == "addon.topic:tp.a1:delivery" and entries[2].name == "About the delivery"
    and not entries[2].isDisabled, "one entry per topic, ready")
walker.actor.x = 40
menu = T.render({ id = "sc-walker", actor = walker.actor })
entries = menu.options[1].child.options
check(entries[2].isDisabled and entries[2].notAvailable and entries[2].toolTip == "Get within 16 meters to talk.",
    "out of range: greyed with the reason")
walker.actor.x = 12.5
menu = T.render({ id = "sc-walker", actor = walker.actor })
T.select(menu.options[1].child.options[3])
view = Dialogue.current()
check(view and view.name == "road" and view.id == "sc-walker", "choosing an entry opens its conversation")
Dialogue.close()
check(#T.render({ id = "sc-lowell", actor = lowell.actor }).options == 0, "a companion's right-click gets no topics")
check(SC.Interactions.register("tp.a1", "Topic add-on 1", { name = "wave", label = "Wave",
    available = function() return true end, run = function() return true end }) ~= nil, "an interaction registers")
menu = T.render({ id = "sc-walker", actor = walker.actor })
entries = menu.options[1].child.options
check(#menu.options == 1 and #entries == 5 and entries[1].name == "Wave" and entries[3].name == "About the delivery",
    "interactions and topics share one submenu, interactions first")

-- A Folk menu choice that opens a conversation.
local behavior = folkBehaviors["tp.a1:pike"]
check(behavior ~= nil, "the Folk bound")
do
    local owner, kind = Strangers.source(folk)
    check(owner == "tp.a1" and kind == "tp.a1:pike" and Strangers.isFolk(folk) and not Strangers.is(folk),
        "a Folk's affiliation yields both its owner and definition")
    check(labels(Dialogue.topics(folk.id, "menu")) == labels(walkerMenu) and Strangers.is(walker),
        "a real Folk and an owned stranger keep the same author's topics")
    group.oddball.addonLeaving = folk.id
    check(#Dialogue.topics(folk.id, "menu") == 0, "a departing Folk has no story topics")
    local factionId = folk.factionId
    folk.factionId = nil
    check(#Dialogue.topics(folk.id, "menu") == 0, "indexed membership also blocks a departing Folk's topics")
    group.oddball.addonLeaving = nil
    check(labels(Dialogue.topics(folk.id, "menu")) == labels(walkerMenu), "an indexed active Folk keeps its topics")
    folk.factionId = factionId
end
local function folkLabels()
    local out = {}
    for _, option in ipairs(behavior.menuOptions(group, player)) do
        out[#out + 1] = option.label .. "=" .. tostring(option.enabled)
    end
    return table.concat(out, "|")
end
check(folkLabels() == "Talk business=true|Wave=true", "a bound conversation is offered; an unknown one is left out")
snapshots[folk.actor] = { threatCount = 1 }
check(folkLabels() == "Talk business=false|Wave=true", "danger near the Folk greys it")
snapshots[folk.actor] = nil
local opened, why = behavior.action(group, "chat", player)
view = Dialogue.current()
check(opened == true and why == nil and view and view.id == "sc-folk" and view.name == "delivery" and met == 1,
    "choosing it opens the conversation with the Folk and marks them met")
check(folkLabels() == "Talk business=false|Wave=true", "greyed while it is open")
opened, why = behavior.action(group, "chat", player)
check(opened == false and why == "dialogue_busy", "a second choice while it is open is refused")
Dialogue.close()
world.folkClosed = true
check(folkLabels() == "Talk business=false|Wave=true", "the choice's own check greys it")
opened, why = behavior.action(group, "chat", player)
check(opened == false and why == "folk_choice_unavailable" and not Dialogue.isOpen(), "and refuses it")
world.folkClosed = nil

-- Keep the ordinary menu and add one offer for the exact living member.
do
    local G = SC.AddonGroups
    local template = G.template("tp.a1:family")
    local missing = one.definitions.get("groups", "absent")
    check(template and not G.template("tp.a1:absent") and missing.state == "refused"
        and missing.reason == "dialogue_not_found" and missing.fieldPath == "members[1].dialogue",
        "only a bound conversation of this household's owner satisfies a member reference")
    local familyGroup = { id = "home", addon = { id = template.id }, archetype = "barricaded_household",
        members = {}, lifecycle = "settled", standing = "Wary" }
    local prior = SC.Factions
    local residents = {}
    for index = 1, 4 do
        local resident = person("sc-family-" .. index, { factionId = "home", recruited = false })
        familyGroup.members[index] = { actorId = resident.id, addonIndex = index }
        residents[index] = { id = resident.id, actor = resident.actor, name = index == 1 and "June" or "Cal" }
    end
    SC.Factions = {
        group = function(id) if id == familyGroup.id then return familyGroup end end,
        affiliation = function(record)
            for _, member in ipairs(familyGroup.members) do
                if member.actorId == record.id then return { group = familyGroup, member = member } end
            end
        end,
        memberIsPresent = function(member) return member and not member.departed end,
    }
    check(G.noteCreated(template, familyGroup), "the household has one creation record")
    local june, cal, unassigned = residents[1], residents[2], residents[3]
    local function storyOptions(row)
        local list = T.newMenu()
        Topics.renderMenu(list, row)
        return list.options
    end
    -- The people API also recognizes household members by owner. Only a
    -- Strange Folk affiliation carries a second result naming the Folk.
    local owner, kind = Strangers.source(records[cal.id])
    check(owner == "tp.a1" and kind == nil and Strangers.isFolk(records[cal.id])
        and not Strangers.is(records[cal.id]), "a resident has an owner but no Folk identity")
    local allowed, denied = one.dialogue.open(june.id, "supplies")
    check(allowed == false and denied == "person_not_found" and offers == 0 and not Dialogue.isOpen(),
        "another member's dialogue is refused before its provider runs")
    allowed, denied = one.dialogue.open(unassigned.id, "supplies")
    check(allowed == false and denied == "person_not_found" and offers == 0 and not Dialogue.isOpen(),
        "an unassigned resident cannot trigger another member's provider")
    local checked = world.checks
    check(select(2, Dialogue.openTopic("tp.a1", cal.id, "delivery")) == "person_not_found"
        and world.checks == checked and not Dialogue.isOpen(), "a stale general topic cannot check a resident")
    check(#Dialogue.topics(cal.id, "menu") == 0 and #Dialogue.topics(unassigned.id, "menu") == 0
        and world.checks == checked, "unrelated topic predicates never run for residents")
    local ordinary = { name = "Talk to June", scFullLabel = "Talk to June", scMenuKey = "talk:" .. june.id,
        scLFContext = true, onSelect = function() return june.id end }
    local memberMenu = { options = { ordinary } }
    Topics.renderMenu(memberMenu, june)
    check(#memberMenu.options == 2 and memberMenu.options[1] == ordinary
        and ordinary.name == "Talk to June" and ordinary.onSelect() == june.id
        and memberMenu.options[2].name == "About the delivery", "the author's topic follows the ordinary Talk entry")
    check(world.checks == checked + 1 and world.lastId == june.id,
        "only the assigned resident runs the delivery topic check")
    checked = world.checks
    check(#storyOptions(unassigned) == 0 and select(2, one.dialogue.open(june.id, "road")) == "person_not_found"
        and not Dialogue.admits(records[june.id], "tp.a1"), "no extra topics, scenes or unrelated dialogue access")
    local option = storyOptions(cal)[1]
    local dash = string.char(8211)
    check(option and option.name == "Story " .. dash .. " Talk to Cal" and offers == 0,
        "the fallback uses the resident's name and distinguishes the story without asking for values")
    local integrated = T.render(cal).options
    check(#integrated == 2 and integrated[1].child and #integrated[1].child.options == 1
        and integrated[1].child.options[1].name == "Wave" and integrated[2].key == "addon.household:" .. cal.id
        and integrated[2].name == option.name and world.checks == checked,
        "ordinary interactions survive but only the assigned conversation appears")
    local named = residents[4]
    named.name = "Cal Price"
    local original = { scLFContext = true, scMenuKey = "talk:" .. named.id, name = "Talk to C...",
        scFullLabel = "Talk to Cal Price", onSelect = function() return named.id end }
    local nested = { options = {}, parent = { options = { original } } }
    Topics.renderMenu(nested, named)
    check(#nested.options == 1 and nested.options[1].name == "Story " .. dash .. " Talk to Cal Price"
        and original.name == "Talk to C..." and original.scFullLabel == "Talk to Cal Price"
        and original.onSelect() == named.id, "a matching authored label uses the full ordinary label without changing it")
    T.select(nested.options[1])
    check(Dialogue.isOpenWith("tp.a1", named.id, "road"), "the marked story choice still opens the assigned talk")
    Dialogue.close()
    original.scFullLabel = "Talk to companion"
    local indirect = { options = { original } }
    Topics.renderMenu(indirect, named)
    check(indirect.options[2].name == "Talk to Cal Price", "a distinct submenu caption needs no prefix")
    nested.options = {}
    Topics.renderMenu(nested, named)
    check(nested.options[1].name == "Talk to Cal Price", "honour a distinct Talk label in the parent menu")
    local previousText = getText
    function getText(key, name)
        if key == "UI_SC_Talk_To" then return "Parler à " .. name end
        if key == "UI_SC_Dialogue_Story" then return "Histoire " .. dash .. " " .. name end
        return key
    end
    check(storyOptions(cal)[1].name == "Histoire " .. dash .. " Parler à Cal",
        "the localized marker wraps the localized regular offer")
    check(storyOptions(named)[1].name == "Talk to Cal Price",
        "an authored label that matches only in English stays distinct in another language")
    getText = previousText
    check(select(2, two.dialogue.open(cal.id, "supplies")) == "person_not_found" and offers == 0 and foreignOffers == 0,
        "the owner of another conversation with this name cannot open it")
    world.delivery = false
    T.select(memberMenu.options[2])
    check(not Dialogue.isOpen() and #storyOptions(june) == 0, "topic availability is rechecked for a member")
    world.delivery = true
    T.select(memberMenu.options[2])
    check(Dialogue.isOpenWith("tp.a1", june.id, "delivery"), "the original member assignment survived a caller edit")
    Dialogue.close()
    cal.actor.x = 40
    T.select(option)
    check(storyOptions(cal)[1].isDisabled and offers == 0 and not Dialogue.isOpen(), "a resident out of range cannot open")
    cal.actor.x = player.x + 1.5
    T.select(option)
    SC.Positioning.updateConversation(cal.actor, {})
    check(offers == 1 and Dialogue.current().text[1] == "Hello " .. cal.id .. ".",
        "choosing the extra entry supplies the resident's ID once")
    familyGroup.members[2].departed = true
    Dialogue.pulse()
    check(not Dialogue.isOpen() and #T.render(cal).options == 0, "departure ends the talk and removes its offer")
    familyGroup.members[2].departed = false
    records[cal.id].actor = body(12.5, 10.5, cal.id)
    T.select(option)
    check(not Dialogue.isOpen() and offers == 1, "a stale menu cannot talk to a replacement body")
    records[cal.id].actor = cal.actor
    familyGroup.standing = "Hostile"
    check(#storyOptions(cal) == 0 and select(2, one.dialogue.open(cal.id, "supplies")) == "person_not_found"
        and offers == 1, "hostility blocks the resident's story and provider")
    familyGroup.standing, familyGroup.archetype = "Wary", "bandit_camp"
    owner, kind = Strangers.source(records[cal.id])
    check(owner == "tp.a1" and kind == nil and Strangers.isCampMember(records[cal.id]),
        "an owned bandit also has no Folk identity")
    check(#T.render(cal).options == 0 and select(2, one.dialogue.open(cal.id, "supplies")) == "person_unavailable"
        and offers == 1, "a saved bandit camp cannot be passed off as a household")
    check(select(2, two.dialogue.open(cal.id, "supplies")) == "person_not_found"
        and foreignOffers == 0 and not Dialogue.isOpen(), "the foreign camp stays private and runs no provider")

    local overflow = G.template("tp.a5:overflow")
    local member = person("sc-overflow", { factionId = "overflow", recruited = false })
    familyGroup = { id = "overflow", addon = { id = overflow.id }, archetype = "barricaded_household",
        members = { { actorId = member.id, addonIndex = 1 } }, lifecycle = "settled", standing = "Wary" }
    check(G.noteCreated(overflow, familyGroup), "the overflow household has a creation record")
    check(#T.render({ id = member.id, actor = member.actor, name = "Lee" }).options == 0 and refusedChecks == 0,
        "a refused topic cannot reappear as a generic household offer")
    check(addons[5].dialogue.open(member.id, "t3") and Dialogue.close(),
        "the conversation behind a refused household topic still opens directly")
    SC.Factions = prior
    check(one.dialogue.open(walker.id, "supplies"), "the same provider also works for an owned stranger")
    walker.actor.x = player.x + 1.5
    SC.Positioning.updateConversation(walker.actor, {})
    check(offers == 2 and Dialogue.current().text[1] == "Hello " .. walker.id .. ".", "the stranger gets its own values")
    Dialogue.close()
end

-- The fifth error of tp.a2's failing check disables its conversations: its
-- other topic, which has no check, goes too.
local last
for _ = 1, 3 do last = Dialogue.topics("sc-lowell", "talk", "support") end
check(#last == 11 and last[2].label == "A3 topic 1", "the list that disables an add-on keeps every other topic")
check(labels(Dialogue.topics("sc-lowell", "talk", "check_in")) == "About the delivery|Pushy"
    and select(2, Dialogue.openTopic("tp.a2", "sc-lowell", "other")) == "dialogue_not_found"
    and select(2, two.dialogue.open("sc-lowell", "other")) == "api_unavailable",
    "a disabled add-on's topics are gone, and cannot be opened")
check(#Dialogue.topics("sc-lowell", "talk", "support") == 11, "the other add-ons' topics stay")
-- tp.a1's conversations disabled the same way: its Folk choice is greyed and
-- refused, while the Folk's own choices go on.
world.fail = true
for _ = 1, 5 do last = Dialogue.topics("sc-walker", "menu") end
check(labels(last) == string.rep("x", 48), "the list that disables an add-on leaves out its later topics")
check(folkLabels() == "Talk business=false|Wave=true", "a disabled add-on's conversation choice is greyed")
opened, why = behavior.action(group, "chat", player)
check(opened == false and why == "api_unavailable" and not Dialogue.isOpen(), "and refused")

print("addon_dialogue_topics_harness: " .. tostring(checks) .. " checks passed")
