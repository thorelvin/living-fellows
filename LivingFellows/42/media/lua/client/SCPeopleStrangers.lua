-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local Strangers = {}
SC.PeopleStrangers = Strangers

-- Four add-on strangers at once, all add-ons together (two before 0.27.471).
local MAX_STRANGERS, DEFAULT_STAY = 4, 24
local settings, bindings, terminal = {}, {}, {}
local ownerPresent, startupRecruitment
local currentBindings = {}
local terminalCount = 0
local notices, noticeOrder, delivered, deliveryOrder = {}, {}, {}, {}

local function U() return SC.GameplayUtil end
local function customOwner(owner) return type(owner) == "string" and owner ~= "builtin" end
local function localPlayer()
    if type(getSpecificPlayer) ~= "function" then return nil end
    local okay, player = pcall(getSpecificPlayer, 0)
    if okay then return player end
end

local function worldHour()
    local time = type(getGameTime) == "function" and getGameTime()
    local valid, hour = SC.Call.method(time, "getWorldAgeHours")
    if valid and SC.StableValue.isFinite(hour) and hour >= 0 then return hour end
end

function Strangers.is(record)
    return type(record) == "table" and record.recruited == false and record.factionId == nil
        and customOwner(record.source) and SC.StableValue.isFinite(record.personStayUntil)
        and record.personStayUntil >= 0
end

function Strangers.canAdmit(pending)
    local count = tonumber(pending) or 0
    for _, record in ipairs(SC.Registry.records()) do
        if Strangers.is(record) then count = count + 1 end
    end
    if SC.Persistence and SC.Persistence.pendingStrangerCount then
        count = count + SC.Persistence.pendingStrangerCount()
    end
    return count < MAX_STRANGERS
end

local function ownedTopic(topic, owner)
    return type(topic) == "string" and SC.StableValue.isAddonKind(topic)
        and topic:sub(1, #owner + 1) == owner .. ":"
end

function Strangers.validate(request)
    local custom = request.recruited == false and customOwner(request.owner)
    local allowed = { stayGameHours = true, canRecruit = true, greeting = true, refusal = true }
    if not custom then
        for key in pairs(allowed) do
            if request[key] ~= nil then return nil, key end
        end
        return true
    end
    local hours = request.stayGameHours
    if hours == nil then hours = DEFAULT_STAY end
    if not SC.StableValue.isFinite(hours) or hours < 1 or hours > 72 then return nil, "stayGameHours" end
    if request.canRecruit ~= nil and type(request.canRecruit) ~= "function" then return nil, "canRecruit" end
    for _, key in ipairs({ "greeting", "refusal" }) do
        if request[key] ~= nil and not ownedTopic(request[key], request.owner) then return nil, key end
    end
    return { hours = hours, canRecruit = request.canRecruit, greeting = request.greeting,
        refusal = request.refusal }
end

function Strangers.initialize(input, options)
    if type(options) ~= "table" then return true end
    local hour = worldHour()
    if hour == nil then return false, "spawn_invalid" end
    input.personStayUntil = hour + options.hours
    input.personRecruitGuarded = options.canRecruit ~= nil or nil
    input.personGreeting, input.personRefusal = options.greeting, options.refusal
    return true
end

function Strangers.activated(record, options)
    if Strangers.is(record) and type(options) == "table" then
        settings[record.id] = { callback = options.canRecruit }
    end
end

local function remember(set, order, key)
    if set[key] then return false end
    if #order == 96 then set[table.remove(order, 1)] = nil end
    set[key] = true
    order[#order + 1] = key
    return true
end

local function noteOnce(id, scope, detail)
    if not remember(notices, noticeOrder, id .. ":" .. scope) then return end
    if SC.Diagnostics and SC.Diagnostics.report then
        SC.Diagnostics.report("people", id, scope, detail)
    end
end

-- The API owner installs this during registration, when it needs a guarded
-- named person to keep the same rule on a cold load. The saved row carries
-- the requirement, and these functions remain in the current session.
function Strangers.setCanRecruit(owner, key, callback)
    if not customOwner(owner) or not SC.StableValue.isAddonName(key)
        or type(callback) ~= "function" then return false end
    local full = owner .. ":" .. key
    if not SC.StableValue.isAddonKind(full) or bindings[full] ~= nil then return false end
    bindings[full] = callback
    return true
end

function Strangers.bindStartupRecruitment(resolve)
    startupRecruitment = resolve
end

function Strangers.bindCurrentRecruitment(id, owner, key, callback)
    local state = settings[id]
    if terminal[id] or (state and (state.checking or state.removalActor)) then return false end
    currentBindings[id] = { owner = owner, key = key, callback = callback }
    return true
end

function Strangers.clearCurrentRecruitment(id)
    currentBindings[id] = nil
end

local function say(record, topic, channel)
    if not ownedTopic(topic, record.source) or not record.actor
        or not SC.Dialogue or not SC.Dialogue.has(topic) then return end
    local now = U().nowMs()
    local state = settings[record.id] or {}
    if state[channel] and now - state[channel] < 30000 then return end
    if SC.Banter and SC.Banter.budgetAllows and not SC.Banter.budgetAllows(now) then return end
    if SC.Dialogue.say(record.actor, topic) then
        state[channel] = now
        settings[record.id] = state
        if SC.Banter and SC.Banter.spendBudget then SC.Banter.spendBudget(now) end
    end
end

function Strangers.greet(id)
    local record = id and SC.Registry.byId(id)
    if Strangers.is(record) and record.personGreeting and record.actor and not U().isDead(record.actor) then
        say(record, record.personGreeting, "greetedAt")
    end
end

local function moving(id)
    local control = SC.CompanionControl
    return control and control.movingPerson and control.movingPerson(id)
end

-- A later departure needs a fresh continuous interval out of sight.
-- The visitor may have been seen again during the assignment.
function Strangers.beginAssignment(id)
    local state = settings[id]
    if state then state.unseenAt = nil end
    if SC.People and SC.People.cancelNeutralArrival then SC.People.cancelNeutralArrival(id) end
end

function Strangers.canMove(record)
    local state = settings[record.id]
    return Strangers.is(record) and not terminal[record.id] and not record.personLeaving
        and not (state and (state.removalActor or state.checking))
        and not (ownerPresent and ownerPresent(record.source) == false)
end

function Strangers.canRecruit(record)
    if not Strangers.is(record) then return true end
    if ownerPresent and ownerPresent(record.source) == false then return false end
    local state = settings[record.id]
    if terminal[record.id] or state and state.removalActor or record.personLeaving == true or moving(record.id)
        or record.runtime and record.runtime.removalPending then return false end
    -- A robber in an add-on's standoff is not recruited.
    if SC.AddonStandoff and SC.AddonStandoff.holds(record) then return false end
    if not record.personRecruitGuarded then return true end
    if state and state.checking then return false end
    local bound = currentBindings[record.id]
    local current = bound and bound.owner == record.source and bound.key == record.key and bound.callback
    local callback = current or (state and state.callback)
        or (record.key and startupRecruitment and startupRecruitment(record))
        or (record.key and bindings[record.source .. ":" .. record.key])
    local actor = record.actor
    local allowed, passed
    if callback then
        state = state or {}
        settings[record.id] = state
        state.checking = true
        passed, allowed = pcall(callback, record.id)
        state.checking = nil
    end
    if passed and allowed == true and SC.Registry.byId(record.id) == record and record.actor == actor
        and Strangers.is(record) and not terminal[record.id]
        and not (record.runtime and record.runtime.removalPending) then return true end
    noteOnce(record.id, "stranger recruitment deferred", callback and (passed and "declined" or "callback_error")
        or "callback_unavailable")
    if record.personRefusal and record.actor == actor and SC.Registry.byId(record.id) == record then
        say(record, record.personRefusal, "refusedAt")
    end
    return false
end

local function folkSource(record, group)
    if type(record) ~= "table" then return nil end
    if not group and record.recruited == true then
        local folk = record.state and record.state.folk
        local owner = Strangers.folkOwner(folk)
        if owner then return owner, folk end
        return nil
    end
    if not group and SC.Factions and SC.Factions.affiliation then
        local affiliation = SC.Factions.affiliation(record, true)
        local member = affiliation and affiliation.member
        if not member or member.actorId ~= record.id or member.hibernated
            or member.departed or member.alive == false then return nil end
        group = affiliation.group
    end
    local folk = group and group.oddball and group.oddball.id
    local owner = Strangers.folkOwner(folk)
    if owner then return owner, folk, group.oddball.addonLeaving ~= nil end
    -- An unrecruited member of an add-on household (lf.groups.define).
    local household = group and type(group.addon) == "table" and group.addon.id
    owner = Strangers.folkOwner(household)
    if owner then return owner end
end

function Strangers.folkOwner(folk)
    if not SC.StableValue.isAddonKind(folk) then return nil end
    return folk:match("^([^:]+):")
end

function Strangers.isFolk(record)
    return folkSource(record) ~= nil
end

function Strangers.get(id)
    local view = SC.CompanionView
    if not view then return nil end
    local snapshot = view.snapshot(id, nil, true, true)
    if not snapshot then return nil end
    local record = SC.Registry.byId(id)
    snapshot.recruited = record.recruited == true
        and not (SC.PeopleEscort and SC.PeopleEscort.isEscorted(record))
    snapshot.source, snapshot.key = Strangers.source(record) or "builtin", record.key
    if not snapshot.recruited then
        snapshot.order, snapshot.activity, snapshot.role = nil, nil, nil
    end
    return snapshot
end

-- Report departure from the same membership that proved ownership.
-- The actor index can resolve a member before record.factionId is set.
function Strangers.source(record)
    if type(record) ~= "table" then return nil end
    local owner, folk, leaving = folkSource(record)
    local source = customOwner(record.source) and record.source or owner
    return source, folk, leaving
end

local function stageTerminal(record, source, reason)
    if terminal[record.id] or delivered[record.id] then return end
    local payload = { id = record.id, source = source, key = record.key,
        at = U().nowMs(), reason = reason }
    terminal[record.id] = payload
    terminalCount = terminalCount + 1
    settings[record.id], currentBindings[record.id] = nil, nil
end

function Strangers.noteDeath(record)
    local escorted = SC.PeopleEscort and SC.PeopleEscort.isEscorted(record)
    local source = (Strangers.is(record) or escorted) and record.source or folkSource(record)
    if source then stageTerminal(record, source) end
end

-- reason: addon_missing (the default), or for an add-on group's member
-- captured or departed (0.27.470).
function Strangers.noteFolkLeft(group, actorIds, reason)
    for _, id in ipairs(actorIds) do
        local record = { id = id }
        local source = folkSource(record, group)
        if source then stageTerminal(record, source, reason or "addon_missing") end
    end
end

-- An unrecruited member of an add-on's bandit camp: readable, never talked
-- to by the add-on (user, 2026-12-25).
function Strangers.isCampMember(record)
    if type(record) ~= "table" or record.recruited == true or not SC.Factions or not SC.Factions.affiliation then
        return false
    end
    local affiliation = SC.Factions.affiliation(record)
    local group = affiliation and affiliation.group
    return type(group) == "table" and group.archetype == "bandit_camp" and type(group.addon) == "table"
end

-- Optional owner readiness is bound by the API host once spawn registrations
-- are enabled. Existing Folk uses its usual missing-definition transaction.
function Strangers.bindOwnerCheck(check)
    ownerPresent = check
end

local function departureReason(record)
    if ownerPresent and ownerPresent(record.source) == false then return "addon_missing" end
    if record.personLeaving == true then return "addon_leave" end
    if record.personPost or moving(record.id) then return nil end
    local hour = worldHour()
    if hour and hour >= record.personStayUntil then return "stay_ended" end
end

local function visible(player, target)
    if target and U().canSee(player, target) then return true end
    if target and type(getSpecificPlayer) == "function" then
        for slot = 0, 3 do
            local observer = getSpecificPlayer(slot)
            if observer and observer ~= player and not U().isDead(observer) and U().canSee(observer, target) then
                return true
            end
        end
    end
    return false
end

local function due(record, player, target, current)
    if not player or U().isDead(player) then return nil end
    local reason = departureReason(record)
    if not reason then return nil end
    local state = settings[record.id] or {}
    local since, ready = U().unseenDepartureDelay(visible(player, target), state.unseenAt, current)
    state.unseenAt = since
    settings[record.id] = state
    if ready then return reason end
end

function Strangers.retryDeparture(record)
    local state = settings[record.id]
    if not state or state.removalActor ~= record.actor then return false end
    if SC.Actor.remove(record.actor) then
        stageTerminal(record, record.source, state.removalReason)
        noteOnce(record.id, "add-on stranger departed", state.removalReason)
    elseif not (record.runtime and record.runtime.removalPending) then
        -- A preflight refusal leaves the native actor in place. Qualify
        -- visibility again before asking for another attempt.
        state.removalActor, state.removalReason = nil, nil
    end
    return true
end

function Strangers.expire(record, player, current)
    if not Strangers.is(record) or not record.actor or U().isDead(record.actor) then return false end
    local target = record.actor
    if U().squareOf(target) == nil then
        local position = record.runtime and record.runtime.lastStablePosition
        target = position and U().gridSquare(position.x, position.y, position.z)
    end
    local reason = due(record, player, target, current)
    if not reason then return false end
    local state = settings[record.id]
    state.removalActor, state.removalReason = record.actor, reason
    return Strangers.retryDeparture(record)
end

-- lf.people.leave: the add-on's own stranger walks away from the
-- player (SCEncounter) and is removed once unseen, as a stay that ended.
local function talking(record)
    local positioning = SC.Positioning
    local conversation = positioning and positioning.activeConversation(record.actor)
    return conversation ~= nil and conversation.partner ~= nil and conversation.partner == localPlayer()
end

function Strangers.leave(owner, id)
    local record = type(id) == "string" and SC.Registry and SC.Registry.byId(id) or nil
    if not record or record.source ~= owner then return nil, "person_not_found" end
    if SC.PeopleEscort and SC.PeopleEscort.isEscorted(record) then return nil, "person_busy" end
    if not Strangers.is(record) or not record.actor or U().isDead(record.actor) then
        return nil, "person_not_found"
    end
    if terminal[record.id] or record.runtime and record.runtime.removalPending then
        return nil, "person_unavailable"
    end
    if moving(id) or talking(record) or SC.AddonScenes and SC.AddonScenes.hasPerson(id) then
        return nil, "person_busy"
    end
    -- A standoff's robbers may be sent off only once it has ended.
    if SC.AddonStandoff and SC.AddonStandoff.blocksLeave(record) then return nil, "person_busy" end
    if not record.personLeaving then Strangers.beginAssignment(id) end
    record.personLeaving, record.personPost = true, nil
    return true
end

function Strangers.isLeaving(actor)
    local id = actor and SC.Registry and SC.Registry.idOf(actor)
    local record = id and SC.Registry.byId(id)
    return record ~= nil and record.actor == actor and record.personLeaving == true and Strangers.is(record)
end

function Strangers.pendingDeparture(record, player)
    if not Strangers.is(record) then return nil end
    local position = record.position
    local square = position and U().gridSquare(position.x, position.y, position.z)
    return due(record, player, square, U().nowMs())
end

function Strangers.notePendingLeft(record, reason)
    stageTerminal(record, record.source, reason)
    noteOnce(record.id, "add-on stranger departed", reason)
end

function Strangers.recruited(record)
    -- A captured bandit from an add-on's camp joins (0.27.470).
    if record and record.formerBandit ~= nil and SC.AddonGroups then SC.AddonGroups.notePrisonerJoined(record.id) end
    if record and customOwner(record.source) and record.personStayUntil ~= nil then
        settings[record.id] = nil
        currentBindings[record.id] = nil
        record.personStayUntil, record.personRecruitGuarded, record.personLeaving = nil, nil, nil
        record.personPost = nil
        record.personGreeting, record.personRefusal = nil, nil
        if SC.People and SC.People.cancelNeutralArrival then SC.People.cancelNeutralArrival(record.id) end
    end
end

local function settleQueued()
    for id, payload in pairs(terminal) do
        local fate = payload.reason and "left" or "died"
        local known = not payload.key or not SC.People or SC.People.personFate(payload) == fate
            or SC.People.markFate(payload, fate)
        if known then
            terminal[id] = nil
            terminalCount = terminalCount - 1
            remember(delivered, deliveryOrder, id)
            local lifecycle = SC.Lifecycle
            if lifecycle and payload.reason and lifecycle.has("person.left") then
                lifecycle.notify("person.left", {
                    id = payload.id, key = payload.key, source = payload.source, reason = payload.reason, at = payload.at,
                })
            elseif lifecycle and not payload.reason and lifecycle.has("person.died") then
                lifecycle.notify("person.died", {
                    id = payload.id, key = payload.key, source = payload.source, at = payload.at,
                })
            end
        end
    end
end

local pulsing = false
function Strangers.pulse()
    if pulsing or terminalCount == 0 then return end
    pulsing = true
    local okay, failure = pcall(settleQueued)
    pulsing = false
    if not okay then error(failure, 0) end
end

function Strangers.reset()
    settings, currentBindings, terminal, terminalCount = {}, {}, {}, 0
    notices, noticeOrder, delivered, deliveryOrder = {}, {}, {}, {}
end

return Strangers
