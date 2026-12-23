-- SPDX-License-Identifier: MIT
-- Add-on conversations (API 1.4 lf.dialogue). One conversation at a time for
-- the local player. The person walks over through LF's own Talk approach
-- (SCPositioning), then holds and faces the player while the conversation
-- is open. Nodes show text and choices; a choice may run the add-on's code
-- and moves on, stays, or closes. Nothing is saved: progress lives in the
-- add-on's own save data, and a reload starts with no conversation.
require "SCAddonText"
local SC = LivingFellows
local Dialogue = {}
SC.AddonDialogue = Dialogue

local RANGE_M, APPROACH_MS = 16, 30000
local TEXT_BYTES = 189
local ACTION = "addon_dialogue"
-- LF's Talk approach and hold end with these; add-ons see the approved
-- close reasons. Anything else (no way through, timed out) is distance.
local CANCEL_REASONS = {
    conversation_interrupted_by_danger = "danger",
    conversation_replaced = "player",
}

local definitions = {}
local session, checking = nil, false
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
    if record.recruited == true then return true end
    local strangers = SC.PeopleStrangers
    return strangers ~= nil and strangers.source(record) == owner
        and (strangers.is(record) or strangers.isFolk(record)) or false
end

local function current(id, actor)
    local record = SC.Registry and SC.Registry.byId(id)
    if not record or not record.actor or actor and record.actor ~= actor
        or record.runtime and record.runtime.removalPending
        or not SC.Registry.isActive(record.actor, id) then return nil end
    return record
end

local function away(record)
    local actor = record.actor
    if select(1, U().call(actor, "getVehicle")) ~= nil then return true end
    if SC.Expedition and type(SC.Expedition.isMember) == "function" and SC.Expedition.isMember(actor) then return true end
    return SC.HomeTrip and type(SC.HomeTrip.isMemberId) == "function" and SC.HomeTrip.isMemberId(record.id) or false
end

local function inRange(actor, player)
    return U().sameFloor(actor, player) and (U().distance(actor, player) or math.huge) <= RANGE_M
end

-- The person's own latest look around, as LF's Talk approach reads it.
local function danger(actor, record)
    local senses = SC.Senses
    local snapshot = senses and type(senses.cached) == "function" and senses.cached(actor, record.runtime) or nil
    if type(snapshot) ~= "table" then return false end
    return (tonumber(snapshot.threatCount) or 0) > 0 or (tonumber(snapshot.immediateCount) or 0) > 0
        or snapshot.humanThreat ~= nil
end

local function ours(actor)
    local positioning = SC.Positioning
    local conversation = positioning and positioning.activeConversation(actor)
    return conversation ~= nil and conversation.action == ACTION and conversation or nil
end

local closeReason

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
    local byName = definitions[owner] or {}
    definitions[owner] = byName
    byName[definition.name] = { definition = definition, hooks = hooks }
    return true
end

local function finish(state, reason)
    if session ~= state then return end
    session = nil
    wake(false)
    if ours(state.actor) then SC.Positioning.cancelConversation(state.actor, "addon_dialogue_closed") end
    changed()
    local closed = state.hooks.closed
    if closed then pcall(closed, state.id, state.name, reason) end
end

-- Shows a node: every choice's available check runs once, read-only. A
-- check that ends the conversation (an add-on disabled by its errors; its
-- guard then calls no further check) or a person who is no longer the same
-- leaves nothing drawn.
local function enter(state, nodeId)
    local node = state.definition.nodes[nodeId]
    local visible = {}
    checking = true
    for index, choice in ipairs(node.choices) do
        local shown = true
        if choice.available then
            local okay, value = state.hooks.available(choice.available, state.id)
            shown = okay == true and value == true
        end
        if shown then visible[#visible + 1] = index end
    end
    checking = false
    if session ~= state then return false end
    if not current(state.id, state.actor) then
        finish(state, "departed")
        return false
    end
    state.node, state.visible = nodeId, visible
    state.view = state.view + 1
    changed()
    return true
end

local function admitted(state)
    local record = current(state.id, state.actor)
    return record and admits(record, state.owner) and record or nil
end

closeReason = function(state, player)
    if not player or U().isDead(player) or U().isDead(state.actor) then return "died" end
    local record = admitted(state)
    if not record then return "departed" end
    if not inRange(state.actor, player) then return "distance" end
    if danger(state.actor, record) then return "danger" end
end

function Dialogue.open(owner, id, name)
    -- During the add-on's own checks or run a conversation is open already.
    if session then return nil, "dialogue_busy" end
    local entry = definitions[owner] and definitions[owner][name]
    if not entry then return nil, "dialogue_not_found" end
    local player, positioning = localPlayer(), SC.Positioning
    if not player or U().isDead(player) or not positioning then return nil, "api_unavailable" end
    local record = type(id) == "string" and current(id) or nil
    if not record or not admits(record, owner) then return nil, "person_not_found" end
    local actor = record.actor
    if U().isDead(actor) or away(record) or select(1, U().call(player, "getVehicle")) ~= nil
        or positioning.activeConversation(actor) then
        return nil, "person_unavailable"
    end
    if not inRange(actor, player) then return nil, "person_too_far" end
    if danger(actor, record) then return nil, "danger_nearby" end
    local state = { owner = owner, name = name, id = id, actor = actor,
        definition = entry.definition, hooks = entry.hooks, phase = "approaching", view = 0 }
    session = state
    -- How LF's approach or hold ends, as a close reason.
    state.onCancel = function(why)
        if session == state then
            finish(state, closeReason(state, localPlayer()) or CANCEL_REASONS[why] or "distance")
        end
    end
    -- No in-place reply: a seated person stands up, walks over and stays
    -- facing the player while the conversation is open.
    local accepted = positioning.beginConversation(actor, player, {
        action = ACTION, timeoutMs = APPROACH_MS, keepOnCancel = true,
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
    local node = state.definition.nodes[state.node]
    view.node, view.text, view.choices = state.node, {}, {}
    for index, line in ipairs(node.text) do view.text[index] = SC.AddonText.resolve(line, TEXT_BYTES, true) end
    for _, index in ipairs(state.visible) do
        view.choices[#view.choices + 1] = { index = index,
            label = SC.AddonText.resolve(node.choices[index].label, TEXT_BYTES, true) }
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
    if not shown then return false, "stale" end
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
        local okay, value = state.hooks.run(choice.run, state.id)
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
    end
    if choice.close then
        finish(state, "finished")
        return true, "finished"
    end
    enter(state, choice.next)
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
    if state.phase == "open" and not SC.Positioning.holdConversation(state.actor, ACTION) then
        -- Another of LF's conversations took the person over.
        finish(state, "player")
    end
    return true
end

function Dialogue.dropOwner(owner)
    if session and session.owner == owner then finish(session, "disabled") end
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
    definitions, listeners = {}, {}
end

function Dialogue.isOpen()
    return session ~= nil
end

return Dialogue
