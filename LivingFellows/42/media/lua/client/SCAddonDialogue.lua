-- SPDX-License-Identifier: MIT
-- Add-on conversations (lf.dialogue). One conversation at a time for
-- the local player. A mobile person walks over through LF's Talk approach
-- and faces the player. A resting patient can answer from beside the player
-- without standing up. A choice may run the add-on's code
-- and moves on, stays, or closes. Nothing is saved: progress lives in the
-- add-on's own save data, and a reload starts with no conversation.
-- Since 0.27.461 a conversation may be a topic, listed in a companion's Talk
-- tab or a stranger's or Folk's right-click menu (SCAddonDialogueTopics).
require "SCAddonText"
local SC = LivingFellows
local Dialogue = {}
SC.AddonDialogue = Dialogue

local RANGE_M, APPROACH_MS = 16, 30000
local TEXT_BYTES, LABEL_BYTES, OWNER_BYTES, TOPIC_LIMIT = 189, 48, 96, 16
local ACTION = "addon_dialogue"
-- LF's Talk approach and hold end with these; add-ons see the approved
-- close reasons. Anything else (no way through, timed out) is distance.
local CANCEL_REASONS = {
    conversation_interrupted_by_danger = "danger",
    conversation_replaced = "player",
}

local definitions = {}
-- Topics in add-on ID order, then name; the add-ons' display names.
local topics, ownerLabels = {}, {}
local session, checking, drawing = nil, false, 0
local listeners = {}

local function U() return SC.GameplayUtil end

local function localPlayer()
    if type(getSpecificPlayer) ~= "function" then return nil end
    local okay, player = pcall(getSpecificPlayer, 0)
    if okay then return player end
end

-- The runtime's addon-dialogue task sleeps while no conversation is open.
local function wake(on)
    local scheduler = SC.Scheduler
    if scheduler and type(scheduler.setEnabled) == "function" then scheduler.setEnabled("addon-dialogue", on) end
end

-- The window (or a test) hears every change; errors there never reach LF.
local function changed()
    for _, listener in ipairs(listeners) do pcall(listener) end
end

function Dialogue.listen(listener)
    if type(listener) == "function" then listeners[#listeners + 1] = listener end
end

-- Companions, and the add-on's own strangers and Folk, as for interactions.
local function admits(record, owner)
    -- Someone being escorted is marked recruited, but stays the stranger of the add-on that brought them.
    if SC.PeopleEscort and SC.PeopleEscort.isEscorted(record) then return record.source == owner end
    if record.recruited == true then return true end
    local strangers = SC.PeopleStrangers
    if not strangers then return false end
    -- isFolk also covers ordinary household and camp members. Only a
    -- real Folk definition supplies the second value from source.
    local source, folk, leaving = strangers.source(record)
    if source ~= owner then return false end
    if folk then return not leaving and strangers.folkOwner(folk) == owner end
    return strangers.is(record)
end

-- Only the assigned conversation extends to a resident. Scenes, speech
-- and unrelated topics keep their own eligibility rules.
local function canTalk(record, owner, name)
    if admits(record, owner) then return true end
    local groups = SC.AddonGroups
    if not groups or not groups.residentDialogue then return false end
    local source, assigned, currentRecord = groups.residentDialogue(record.id)
    return currentRecord == record and source == owner and assigned == name
end

local function current(id, actor)
    local record = SC.Registry and SC.Registry.byId(id)
    if not record or not record.actor or actor and record.actor ~= actor
        or record.runtime and record.runtime.removalPending
        or not SC.Registry.isActive(record.actor, id) then return nil end
    return record
end

local function away(record, allowVehicle)
    local actor = record.actor
    -- Asleep: not woken for an add-on's conversation.
    if U().isSleeping(actor) or not allowVehicle and U().call(actor, "getVehicle") ~= nil then return true end
    if SC.Expedition and type(SC.Expedition.isMember) == "function" and SC.Expedition.isMember(actor) then return true end
    return SC.HomeTrip and type(SC.HomeTrip.isMemberId) == "function" and SC.HomeTrip.isMemberId(record.id) or false
end

local function inRange(actor, player)
    return U().sameFloor(actor, player) and (U().distance(actor, player) or math.huge) <= RANGE_M
end

-- The person's own latest look around, as LF's Talk approach reads it.
local function danger(actor, record)
    -- A standoff is danger: an open conversation closes with it.
    if SC.AddonStandoff and SC.AddonStandoff.holds(record) then return true end
    -- So is an alarm they are answering, before they see anything themselves.
    local decision = SC.Decision and SC.Decision.peek(actor)
    if decision and (decision.current == "alert" or decision.current == "base_alert") then return true end
    local senses = SC.Senses
    local snapshot = senses and type(senses.cached) == "function" and senses.cached(actor, record.runtime) or nil
    if type(snapshot) ~= "table" then return false end
    return (tonumber(snapshot.threatCount) or 0) > 0 or (tonumber(snapshot.immediateCount) or 0) > 0
        or snapshot.humanThreat ~= nil
end

Dialogue.admits = admits
Dialogue.away = away
Dialogue.danger = danger

function Dialogue.present(record, expectedActor)
    local actor = record.actor
    return actor ~= nil and (not expectedActor or actor == expectedActor)
        and not (record.runtime and record.runtime.removalPending)
        and SC.Registry.isActive(actor, record.id) and not U().isDead(actor) and U().squareOf(actor) ~= nil
end

function Dialogue.inPlayerConversation(id, actor)
    if session and session.id == id then return true end
    local position = SC.Positioning
    local conversation = position and position.activeConversation(actor)
    -- A one-person scene looks at the player without being a conversation.
    return conversation ~= nil and not conversation.stay and conversation.partner == localPlayer()
end

function Dialogue.copyLine(line)
    return SC.AddonText.copy(line, TEXT_BYTES)
end

function Dialogue.resolveLine(line)
    return SC.AddonText.resolve(line, TEXT_BYTES)
end

-- The resolved line is returned for callers that pace their next beat by length.
function Dialogue.emitLine(actor, topic, line)
    local text, speech = Dialogue.resolveLine(line), SC.Dialogue
    if text and speech and type(speech.emitResolved) == "function"
        and speech.emitResolved(actor, topic, text) == true then return text end
end

function Dialogue.say(owner, id, line)
    local copied, _, rule = Dialogue.copyLine(line)
    if not copied then return false, "say_invalid", "text", rule end
    local record = type(id) == "string" and SC.Registry.byId(id)
    if not record or not admits(record, owner) then return false, "person_not_found" end
    if not Dialogue.present(record) or away(record, true) then return false, "person_unavailable" end
    if SC.AddonScenes.hasPerson(id) then return false, "person_busy" end
    local now = U().nowMs()
    if SC.Dialogue.lastDisplayUntil(record.actor) > now then return false, "speech_cooldown" end
    if not Dialogue.emitLine(record.actor, "addon." .. owner .. ".say", copied) then
        return false, "person_unavailable"
    end
    SC.Banter.spendBudget(now)
    return true
end

local function ours(actor)
    local positioning = SC.Positioning
    local conversation = positioning and positioning.activeConversation(actor)
    return conversation ~= nil and conversation.action == ACTION and conversation or nil
end

local closeReason

-- A companion busy with a camp activity (a chair, a book, a wash) stops it
-- and comes over, as a camp job would make them; a refused stop is tried
-- again once a second while they are on the way.
local STOP_MS = 1000
local function stopActivity(state)
    local downtime = SC.Downtime
    if not downtime or type(downtime.peek) ~= "function" or type(downtime.cancel) ~= "function" then return end
    local quiet = downtime.peek(state.actor)
    if not (quiet and quiet.active) then return end
    local now = U().nowMs()
    if now < (state.stopAt or 0) then return end
    state.stopAt = now + STOP_MS
    downtime.cancel(state.actor, "addon_dialogue")
end

-- Binds a definition copied at file load. Every text is checked now against
-- the English catalog; hooks wrap the add-on's callbacks in its guard.
function Dialogue.bind(owner, definition, hooks)
    for id, node in pairs(definition.nodes) do
        for index, line in ipairs(node.text) do
            local text, reason, rule = SC.AddonText.copy(line, TEXT_BYTES)
            if not text then
                return nil, reason or "dialogue_invalid", "nodes." .. id .. ".text[" .. index .. "]", rule
            end
        end
        for index, choice in ipairs(node.choices) do
            local text, reason, rule = SC.AddonText.copy(choice.label, TEXT_BYTES)
            if not text then
                return nil, reason or "dialogue_invalid", "nodes." .. id .. ".choices[" .. index .. "].label", rule
            end
        end
    end
    local order = {}
    for id in pairs(definition.nodes) do order[#order + 1] = id end
    table.sort(order)
    local byName = definitions[owner] or {}
    definitions[owner] = byName
    byName[definition.name] = { definition = definition, hooks = hooks, order = order }
    return true
end

-- A bound conversation's topic, after the conversation itself bound. The
-- label is checked against English now; 16 topics bind in add-on ID order.
function Dialogue.bindTopic(owner, name, ownerLabel)
    local entry = definitions[owner] and definitions[owner][name]
    local topic = entry and entry.definition.topic
    if not topic then return nil, "dialogue_not_found", "topic", "needs a bound conversation" end
    local label, reason, rule = SC.AddonText.copy(topic.label, LABEL_BYTES)
    if not label then return nil, reason or "dialogue_invalid", "topic.label", rule end
    if #topics >= TOPIC_LIMIT then
        return nil, "dialogue_limit_reached", "topic", "allows 16 topics across add-ons"
    end
    if not ownerLabels[owner] then
        local text
        text, reason, rule = SC.AddonText.copy(ownerLabel, OWNER_BYTES)
        if not text then return nil, reason or "dialogue_invalid", "topic", rule end
        ownerLabels[owner] = text
    end
    topics[#topics + 1] = { owner = owner, name = name, label = label, under = topic.under,
        available = topic.available, hooks = entry.hooks }
    return true
end

local function topicOf(owner, name)
    for _, topic in ipairs(topics) do
        if topic.owner == owner and topic.name == name then return topic end
    end
end

-- The add-on's own check, read-only: nothing may open, click or close.
local function topicShown(topic, id)
    if not topic.available then return true end
    checking = true
    local okay, value = topic.hooks.available(topic.available, id)
    checking = false
    return okay == true and value == true
end

-- The topics a person offers: "talk" lists a companion's under one of LF's
-- three topics, "menu" a stranger's or Folk's own add-on's. Each topic's
-- check runs; whether it can open now is readiness.
function Dialogue.topics(id, place, under)
    local list = {}
    if #topics == 0 or checking or session and session.locked then return list end
    local record = type(id) == "string" and current(id) or nil
    if not record or (place == "talk") ~= (record.recruited == true) then return list end
    -- A check's fifth error disables its add-on mid-list: walk a copy.
    local all = {}
    for index, topic in ipairs(topics) do all[index] = topic end
    for _, topic in ipairs(all) do
        if not topic.dropped and (place == "menu" or topic.under == under) and admits(record, topic.owner)
            and topicShown(topic, id) and current(id, record.actor) == record then
            local label = SC.AddonText.resolve(topic.label, LABEL_BYTES, true)
            if label then
                list[#list + 1] = { owner = topic.owner, name = topic.name, label = label,
                    ownerLabel = SC.AddonText.resolve(ownerLabels[topic.owner], OWNER_BYTES) }
            end
        end
    end
    return list
end

-- A household has one assigned conversation per member. Keep its menu
-- independent of the general topic list, including when it has no topic.
function Dialogue.residentTopic(id, actor)
    if checking or session and session.locked then return nil end
    local groups = SC.AddonGroups
    if not groups or not groups.residentDialogue then return nil end
    local owner, name, record = groups.residentDialogue(id)
    if not owner or not record or record.actor ~= actor or not Dialogue.has(owner, name) then return nil end
    local entry = definitions[owner][name]
    if not entry.hooks.enabled() then return nil end
    local topic = topicOf(owner, name)
    -- Only a conversation defined without a topic gets a generic offer.
    -- A refused topic stays out of menus even while direct open works.
    if entry.definition.topic and not topic then return nil end
    if topic and (not topicShown(topic, id) or topic.dropped) then return nil end
    if current(id, actor) ~= record or not canTalk(record, owner, name) then return nil end
    return { owner = owner, name = name, id = id, actor = actor,
        label = topic and SC.AddonText.resolve(topic.label, LABEL_BYTES, true) }
end

local function finish(state, reason)
    if session ~= state then return end
    session = nil
    wake(false)
    if ours(state.actor) then SC.Positioning.cancelConversation(state.actor, "addon_dialogue_closed") end
    if reason == "player" and state.phase == "open" and SC.BodyLanguage then SC.BodyLanguage.talkEnded(state.actor) end
    changed()
    local closed = state.hooks.closed
    if closed then pcall(closed, state.id, state.name, reason) end
end

-- Values are session data, detached from the add-on even while the person
-- approaches. Limit the combined set, not just the latest change.
local function mergeValues(previous, changes, maximum)
    if type(changes) ~= "table" or getmetatable(changes) ~= nil then return nil, "dialogue_invalid", "values" end
    local values, count = {}, 0
    for key, value in pairs(previous) do
        values[key], count = value, count + 1
    end
    for key, value in pairs(changes) do
        if not SC.StableValue.isAddonName(key) then return nil, "dialogue_invalid", "values" end
        if values[key] == nil then count = count + 1 end
        if count > maximum then return nil, "dialogue_invalid", "values" end
        if SC.StableValue.isFinite(value) then value = tostring(value) end
        if not SC.StableValue.isAddonText(value, TEXT_BYTES) then
            return nil, "dialogue_invalid", "values." .. key
        end
        values[key] = value
    end
    return values
end

-- Read the template once. Braces and percent signs in inserted text are
-- literal. A doubled brace in the template stands for a single brace.
local function substitute(text, values, path, slots)
    if not text then return nil, "dialogue_invalid", path end
    local parts, pos = {}, 1
    while pos <= #text do
        local at = text:find("[{}]", pos)
        if not at then
            parts[#parts + 1] = text:sub(pos)
            break
        end
        parts[#parts + 1] = text:sub(pos, at - 1)
        local brace = text:sub(at, at)
        if text:sub(at + 1, at + 1) == brace then
            parts[#parts + 1] = brace
            pos = at + 2
        else
            local last = brace == "{" and text:find("}", at + 1, true)
            local key = last and text:sub(at + 1, last - 1)
            if not SC.StableValue.isAddonName(key) then return nil, "dialogue_invalid", path end
            if not values[key] then return nil, "dialogue_value_missing", key end
            if slots then slots[key] = true end
            parts[#parts + 1] = values[key]
            pos = last + 1
        end
    end
    local result = table.concat(parts)
    if not SC.StableValue.isAddonText(result, TEXT_BYTES) then return nil, "dialogue_invalid", path end
    return result
end

local function renderText(source, values, path)
    if type(source) == "string" then
        if not source:find("[{}]") then return source end
        return substitute(source, values, path)
    end
    -- As with numbered translation markers, a locale may reorder fields
    -- but may not lose or introduce one. Fall back to the English wording.
    local expected, actual = {}, {}
    local english, reason, field = substitute(SC.AddonText.english(source, TEXT_BYTES), values, path, expected)
    if not english then return nil, reason, field end
    local translated = substitute(SC.AddonText.resolve(source, TEXT_BYTES, true), values, path, actual)
    if not translated then return english end
    for key in pairs(expected) do if not actual[key] then return english end end
    for key in pairs(actual) do if not expected[key] then return english end end
    return translated
end

-- Check even later nodes before asking someone to walk over. The window
-- sees one consistent set of rendered lines, never a half-applied change.
local function renderDialogue(entry, values)
    local rendered = {}
    for _, id in ipairs(entry.order) do
        local node, path = entry.definition.nodes[id], "nodes." .. id
        local lines, labels = {}, {}
        for index, line in ipairs(node.text) do
            local text, reason, field = renderText(line, values, path .. ".text[" .. index .. "]")
            if not text then return nil, reason, field end
            lines[index] = text
        end
        for index, choice in ipairs(node.choices) do
            local label, reason, field = renderText(choice.label, values, path .. ".choices[" .. index .. "].label")
            if not label then return nil, reason, field end
            labels[index] = label
        end
        rendered[id] = { text = lines, labels = labels }
    end
    return rendered
end

local function openingValues(entry, id, options)
    local explicit, maximum = {}, entry.hooks.maxValues
    if options ~= nil then
        if type(options) ~= "table" or getmetatable(options) ~= nil then return nil, "dialogue_invalid", "options" end
        for key in pairs(options) do
            if key ~= "values" then return nil, "dialogue_invalid", "options" end
        end
        if options.values ~= nil then
            local reason, path
            explicit, reason, path = mergeValues({}, options.values, maximum)
            if not explicit then return nil, reason, path end
        end
    end
    if not entry.definition.values then return explicit end
    checking = true
    local okay, provided = entry.hooks.values(entry.definition.values, id)
    checking = false
    if not okay then return nil, "addon_callback_failed" end
    local defaults, reason, field = mergeValues({}, provided, maximum)
    if not defaults then return nil, reason, field end
    return mergeValues(defaults, explicit, maximum)
end

-- Shows a node: every choice's available check runs once, read-only. A
-- check that ends the conversation (an add-on disabled by its errors; its
-- guard then calls no further check) or a person who is no longer the same
-- leaves nothing drawn.
local function enter(state, nodeId)
    local node = state.definition.nodes[nodeId]
    local visible, disabled = {}, {}
    checking = true
    for index, choice in ipairs(node.choices) do
        local shown = true
        if choice.available then
            local okay, value, why = state.hooks.available(choice.available, state.id)
            shown = okay == true and value == true
            if okay and value == false and why ~= nil then
                local path = "nodes." .. nodeId .. ".choices[" .. index .. "].available"
                local text = SC.AddonText.copy(why, TEXT_BYTES)
                local reason, field
                disabled[index], reason, field = renderText(text, state.values, path)
                if not disabled[index] then
                    checking = false
                    state.hooks.invalid(state.name, path, reason, field)
                    finish(state, "error")
                    return false, "error"
                end
            end
        end
        if shown or disabled[index] then visible[#visible + 1] = index end
    end
    checking = false
    if session ~= state then return false end
    if not current(state.id, state.actor) then
        finish(state, "departed")
        return false
    end
    state.node, state.visible, state.disabled = nodeId, visible, disabled
    drawing = drawing + 1
    state.view = drawing
    changed()
    return true
end

local function admitted(state)
    local record = current(state.id, state.actor)
    return record and canTalk(record, state.owner, state.name) and record or nil
end

local function patient(actor)
    return SC.Rescue and SC.Rescue.blocksMovement and SC.Rescue.blocksMovement(actor) == true or false
end

-- A person unable to walk can't close the last few metres. Require a
-- settled patient and real access from here, also when choosing a reply.
local function bedsideRefusal(record, player)
    local actor = record.actor
    if (U().distance(actor, player) or math.huge) > U().config("conversationMaximumDistance") then
        return "person_too_far"
    end
    local medical = SC.Medical
    if not SC.Commands or not SC.Commands.patientAtRest or not SC.Commands.patientAtRest(actor, record)
        or away(record) or U().call(player, "getVehicle") ~= nil
        or medical and medical.treatmentHolder and medical.treatmentHolder(actor) ~= nil
        or medical and medical.playerSelfCareActive and medical.playerSelfCareActive(actor)
        or not SC.Navigation or not SC.Navigation.conversationAccess
        or not SC.Navigation.conversationAccess(actor, player) then return "person_unavailable" end
end

closeReason = function(state, player)
    if not player or U().isDead(player) or U().isDead(state.actor) then return "died" end
    local record = admitted(state)
    if not record then return "departed" end
    if not inRange(state.actor, player) then return "distance" end
    if danger(state.actor, record) then return "danger" end
    if state.bedside ~= patient(state.actor)
        or state.bedside and bedsideRefusal(record, player) then return "distance" end
end

-- Why a conversation cannot open now, and for the Talk tab a finer cause
-- (another floor, an expedition); or nil, the record and the player.
local function refusal(owner, id, name)
    -- During the add-on's own checks or run a conversation is open already.
    if session or checking then return "dialogue_busy" end
    if not (definitions[owner] and definitions[owner][name]) then return "dialogue_not_found" end
    local player, positioning = localPlayer(), SC.Positioning
    if not player or U().isDead(player) or not positioning then return "api_unavailable" end
    local record = type(id) == "string" and current(id) or nil
    if not record then return "person_not_found" end
    -- Keep the owner-specific refusal without offering camp members a topic.
    local strangers = SC.PeopleStrangers
    if strangers and strangers.isCampMember and strangers.isCampMember(record) then
        return strangers.source(record) == owner and "person_unavailable" or "person_not_found"
    end
    if not canTalk(record, owner, name) then return "person_not_found" end
    local actor = record.actor
    if U().isDead(actor) or away(record) or select(1, U().call(player, "getVehicle")) ~= nil
        or SC.AddonStandoff and SC.AddonStandoff.holds(record)
        or positioning.activeConversation(actor)
            and not (SC.Banter and SC.Banter.inSmallTalk and SC.Banter.inSmallTalk(actor)) then
        local expedition = SC.Expedition and type(SC.Expedition.isMember) == "function" and SC.Expedition.isMember(actor)
        return "person_unavailable", expedition and "expedition" or nil
    end
    if not inRange(actor, player) then
        return "person_too_far", not U().sameFloor(actor, player) and "floor" or nil
    end
    if danger(actor, record) then return "danger_nearby" end
    if patient(actor) then
        local reason = bedsideRefusal(record, player)
        if reason then return reason end
    end
    return nil, record, player
end

-- Whether a conversation could open now, without calling the add-on.
function Dialogue.readiness(owner, id, name)
    local reason, detail = refusal(owner, id, name)
    if reason then return reason, detail end
end

function Dialogue.has(owner, name)
    return type(name) == "string" and definitions[owner] ~= nil and definitions[owner][name] ~= nil
end

-- A click on a topic: LF's own readiness first, then the add-on's check
-- again, then open. topic_unavailable means the check now says no, so the
-- list is stale.
function Dialogue.openTopic(owner, id, name)
    local topic = topicOf(owner, name)
    if not topic then return nil, "dialogue_not_found" end
    local reason = refusal(owner, id, name)
    if reason then return nil, reason end
    if not topicShown(topic, id) then return nil, "topic_unavailable" end
    return Dialogue.open(owner, id, name)
end

function Dialogue.open(owner, id, name, options)
    local reason, record, player = refusal(owner, id, name)
    if reason then return nil, reason end
    local positioning, actor = SC.Positioning, record.actor
    local entry = definitions[owner][name]
    local values, failure, field = openingValues(entry, id, options)
    if not values then return nil, failure, field end
    if entry.definition.values then
        local why, after, localUser = refusal(owner, id, name)
        if why then return nil, why end
        if after ~= record or after.actor ~= actor or localUser ~= player then return nil, "person_not_found" end
    end
    local rendered
    rendered, failure, field = renderDialogue(entry, values)
    if not rendered then return nil, failure, field end
    local state = { owner = owner, name = name, id = id, actor = actor,
        entry = entry, values = values, rendered = rendered, bedside = patient(actor),
        definition = entry.definition, hooks = entry.hooks, phase = "approaching", view = 0 }
    session = state
    -- Small talk between two of LF's people gives way.
    if SC.Banter and SC.Banter.releaseExchangeFor then SC.Banter.releaseExchangeFor({ actor }) end
    -- How LF's approach or hold ends, as a close reason.
    state.onCancel = function(why)
        if session == state then
            finish(state, closeReason(state, localPlayer()) or CANCEL_REASONS[why] or "distance")
        end
    end
    -- The medical decision owns the patient's pose. Reserve the usual
    -- conversation hold, then open here without waiting for an approach.
    if state.bedside then
        local accepted = positioning.beginConversation(actor, player, {
            action = ACTION, bedside = true, stay = true, keepOnCancel = true, onCancel = state.onCancel,
        })
        if accepted ~= true then session = nil return nil, "person_unavailable" end
        state.phase = "open"
        wake(true)
        local opened = enter(state, state.definition.start)
        if not opened then finish(state, "error") return nil, "person_unavailable" end
        return true
    end
    -- A mobile speaker stands up, walks over and stays facing the player.
    -- Use the game pathfinder for the approach through a moving crowd.
    local accepted = positioning.beginConversation(actor, player, {
        action = ACTION, timeoutMs = APPROACH_MS, keepOnCancel = true, engineRoute = true,
        onReady = function()
            if session ~= state or state.phase ~= "approaching" then return false end
            local reason = closeReason(state, localPlayer())
            if reason then
                finish(state, reason)
                return false
            end
            state.phase = "open"
            return enter(state, state.definition.start)
        end,
        onCancel = state.onCancel,
    })
    if accepted ~= true then
        session = nil
        return nil, "person_unavailable"
    end
    stopActivity(state)
    wake(true)
    changed()
    return true
end

-- What the window draws: a copy, never the live session.
function Dialogue.current()
    local state = session
    if not state then return nil end
    local view = { owner = state.owner, name = state.name, id = state.id, phase = state.phase,
        view = state.view, refused = state.refused == true, personName = U().nameOf(state.actor) }
    -- Nothing is drawn until the first node's checks have run.
    if not state.node then return view end
    local node = state.rendered[state.node]
    view.node, view.text, view.choices = state.node, {}, {}
    for index, line in ipairs(node.text) do view.text[index] = line end
    for _, index in ipairs(state.visible) do
        view.choices[#view.choices + 1] = { index = index, label = node.labels[index],
            disabledReason = state.disabled[index] }
    end
    return view
end

-- A click from the window. view is the drawing it came from; a stale or
-- repeated click, or one during the add-on's own code, does nothing.
function Dialogue.choose(view, index)
    local state = session
    if not state or state.phase ~= "open" or state.locked or checking or view ~= state.view then
        return false, "stale"
    end
    local shown = false
    for _, visible in ipairs(state.visible) do
        if visible == index then shown = true end
    end
    if not shown or state.disabled[index] then return false, "stale" end
    local reason = closeReason(state, localPlayer())
    if reason then
        finish(state, reason)
        return false, reason
    end
    local choice = state.definition.nodes[state.node].choices[index]
    state.refused = nil
    if choice.available then
        state.locked = true
        local okay, value = state.hooks.available(choice.available, state.id)
        state.locked = nil
        if session ~= state then return false, "closed" end
        if okay ~= true or value ~= true then
            enter(state, state.node)
            return false, "refreshed"
        end
    end
    if choice.run then
        state.locked = true
        local okay, value, updates = state.hooks.run(choice.run, state.id)
        state.locked = nil
        if session ~= state then return false, "closed" end
        if okay ~= true then
            finish(state, "error")
            return false, "error"
        end
        reason = closeReason(state, localPlayer())
        if reason then
            finish(state, reason)
            return false, reason
        end
        if value ~= true then
            state.refused = true
            enter(state, state.node)
            return false, "refused"
        end
        if not choice.close and type(updates) == "table" then
            local values, failure, field = mergeValues(state.values, updates, state.hooks.maxValues)
            local rendered
            if values then rendered, failure, field = renderDialogue(state.entry, values) end
            if not rendered then
                state.hooks.invalid(state.name, "values", failure, field)
                finish(state, "error")
                return false, "error"
            end
            state.values, state.rendered = values, rendered
        end
    end
    if choice.close then
        finish(state, "finished")
        return true, "finished"
    end
    local moved, failure = enter(state, choice.next)
    if not moved then return false, failure or "closed" end
    return true, "moved"
end

-- The player closed the window.
function Dialogue.close()
    if not session or session.locked or checking then return false end
    finish(session, "player")
    return true
end

-- Every 250 ms while a conversation runs: the approved close reasons, and
-- the person kept facing the player while it is open.
function Dialogue.pulse()
    local state = session
    if not state then return true end
    local reason = closeReason(state, localPlayer())
    if reason then
        finish(state, reason)
        return true
    end
    if state.phase == "approaching" then stopActivity(state) end
    if state.phase == "open" and not SC.Positioning.holdConversation(state.actor, ACTION) then
        -- Another of LF's conversations took the person over.
        finish(state, "player")
    end
    return true
end

-- A disabled add-on: its open conversation closes and its topics leave the
-- lists (opening is refused as api_unavailable from then on).
function Dialogue.dropOwner(owner)
    if session and session.owner == owner then finish(session, "disabled") end
    for index = #topics, 1, -1 do
        if topics[index].owner == owner then
            topics[index].dropped = true
            table.remove(topics, index)
        end
    end
end

-- Teardown: the conversation ends with no event. Definitions bind once at
-- seal and stay bound for the game session.
function Dialogue.reset()
    local state = session
    session, checking = nil, false
    if state and ours(state.actor) then SC.Positioning.cancelConversation(state.actor, "addon_dialogue_closed") end
    wake(false)
    -- The window goes too.
    if state then changed() end
end

function Dialogue._unbindForTests()
    definitions, listeners, topics, ownerLabels = {}, {}, {}, {}
end

function Dialogue.isOpen()
    return session ~= nil
end

function Dialogue.isOpenWith(owner, id, name)
    return session ~= nil and session.owner == owner and session.id == id and session.name == name
end

-- A route stop's or an escort end's line or conversation: "said",
-- "opened" or "skipped" with LF's reason. A line is spoken wherever the
-- player is; a conversation opens only as open() allows (16 m, same floor,
-- no danger, nothing else open). SCApiDialogue.atStop checks the add-on first.
function Dialogue.atStop(owner, id, line, name)
    if line ~= nil then
        local record = type(id) == "string" and current(id) or nil
        if not record or U().isDead(record.actor)
            or not Dialogue.emitLine(record.actor, "addon." .. owner .. ".stop", line) then
            return "skipped", "person_unavailable"
        end
        return "said"
    end
    if name ~= nil then
        local opened, why = Dialogue.open(owner, id, name)
        if opened == true then return "opened" end
        return "skipped", why or "person_unavailable"
    end
end

return Dialogue
