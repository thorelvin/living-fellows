-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows
if SC.Lifecycle then return SC.Lifecycle end
local Lifecycle = {}
SC.Lifecycle = Lifecycle

-- Positional arguments are internal. Public fields follow the versioned API.
Lifecycle.contracts = {
    ["actor-death-detected"] = { kind = "call", public = false, args = { "id" },
        senders = { "SCActor.actorService.retireDead" } },
    ["actor-removing"] = { kind = "prepare", public = false, args = { "actor" },
        senders = { "SCActor.actorService.remove" } },
    ["actor-retired-items"] = { kind = "notify", public = false, args = { "actor" },
        senders = { "SCActor.actorService.retireDead" } },
    ["actor-retiring"] = { kind = "prepare", public = false, args = { "actor" },
        senders = { "SCActor.actorService.retireDead" } },
    ["actor-transfer"] = { kind = "call", public = false, args = { "actor", "player?" },
        senders = { "SCFactions.removeAddonActors", "SCFactions.hibernateMember",
            "SCHandover.H.chooseCompanion", "SCPersistence.captureCrew", "SCTraderVisits.spawn",
            "SCTraderVisits.retire" } },
    ["bandit-prisoner-departure"] = { kind = "call", public = false, args = { "record" },
        senders = { "SCRuntime.vitalsTask" } },
    ["companion-death"] = { kind = "notify", public = false, args = { "record" },
        senders = { "SCRuntime.vitalsTask" } },
    ["companion-departure"] = { kind = "notify", public = false, args = { "id", "reason", "definitionId" },
        senders = { "SCLifecycle.Lifecycle.publishDeparture" } },
    ["death-report"] = { kind = "call", public = false, args = { "actor" },
        senders = { "SCRuntime.vitalsTask" } },
    ["faction-actor-death"] = { kind = "notify", public = false, args = { "actorId", "factionId" },
        senders = { "SCFactions.Factions.memberDied" } },
    ["household-refugee-departure"] = { kind = "call", public = false, args = { "record" },
        senders = { "SCRuntime.vitalsTask" } },
    ["persistence-after-save"] = { kind = "notify", public = false, args = {},
        senders = { "SCPersistence.notifySaved" } },
    ["persistence-after-restore"] = { kind = "notify", public = false, args = {},
        senders = { "SCPersistence.notifyRestored" } },
    ["companion.recruited"] = { kind = "notify", public = true, payload = { "companion", "at" },
        additions = { "source", "key" },
        senders = { "SCLifecycle.Lifecycle.publishRecruitment" } },
    ["folk.met"] = { kind = "notify", public = true, payload = { "folk" }, additions = { "person" },
        senders = { "SCOddballKit.SC.Oddballs.markMet" } },
    ["folk.recruited"] = { kind = "notify", public = true, payload = { "folk", "companion" },
        senders = { "SCLifecycle.Lifecycle.publishRecruitment" } },
    ["person.left"] = { kind = "notify", public = true, payload = { "id", "key", "source", "reason", "at" },
        senders = { "SCPeopleStrangers.settleQueued" } },
    ["person.died"] = { kind = "notify", public = true, payload = { "id", "key", "source", "at" },
        senders = { "SCPeopleStrangers.settleQueued" } },
    ["spawn.finished"] = { kind = "notify", public = true,
        payload = { "request", "key", "source", "how", "recruited", "outcome", "id", "reason" },
        senders = { "SCPeople.publishSpawnFinished" } },
    ["companion-recruitment"] = { kind = "notify", public = false, args = { "payload" },
        senders = { "SCLifecycle.Lifecycle.publishRecruitment" } },
    ["companion.died"] = { kind = "notify", public = true, payload = { "companion", "at" },
        additions = { "cause" },
        senders = { "SCRuntime.vitalsTask" } },
    ["companion.left"] = { kind = "notify", public = true, payload = { "companion", "reason", "at" },
        additions = { "source" },
        senders = { "SCLifecycle.Lifecycle.publishDeparture" } },
    ["order.changed"] = { kind = "notify", public = true,
        payload = { "companion", "order", "previous", "serial" },
        senders = { "SCCommands.publishOrderChange" } },
    ["trip.departed"] = { kind = "notify", public = true, payload = { "trip", "kind", "members", "category" },
        senders = { "SCExpedition.Expedition.start" } },
    ["trip.returned"] = { kind = "notify", public = true,
        payload = { "trip", "kind", "members", "outcome", "category" },
        senders = { "SCExpedition.Expedition._publishTripReturned" } },
    ["job.started"] = { kind = "notify", public = true, payload = { "companion", "kind", "job" },
        senders = { "SCLifecycle.Lifecycle.publishJobStarted" } },
    ["job.finished"] = { kind = "notify", public = true,
        payload = { "companion", "kind", "job", "outcome" },
        senders = { "SCLifecycle.Lifecycle.publishJobFinished" } },
    ["activity.started"] = { kind = "notify", public = true, payload = { "companion", "kind" },
        senders = { "SCLifecycle.Lifecycle.publishActivityStarted" } },
    ["activity.finished"] = { kind = "notify", public = true, payload = { "companion", "kind", "outcome" },
        senders = { "SCLifecycle.Lifecycle.publishActivityFinished" } },
    ["game.ready"] = { kind = "notify", public = true, payload = {},
        senders = { "SCRuntime.runtime.start" } },
    ["relationship.changed"] = { kind = "notify", public = true, payload = { "id", "trust", "bond", "tier" },
        senders = { "SCLifecycle.Lifecycle.publishRelationship" } },
    ["health.changed"] = { kind = "notify", public = true, payload = { "id", "health", "previous" },
        senders = { "SCLifecycle.Lifecycle.publishHealth" } },
    -- audience "owner": only the add-on named by the sender's { owner } receives it.
    ["note.read"] = { kind = "notify", public = true, audience = "owner",
        payload = { "name", "gameHour" }, senders = { "SCLifecycle.Lifecycle.publishNoteRead" } },
    ["rescue.changed"] = { kind = "notify", public = true, audience = "owner",
        payload = { "id", "action", "state" }, senders = { "SCLifecycle.Lifecycle.publishRescueChanged" } },
    ["timer.finished"] = { kind = "notify", public = true, audience = "owner",
        payload = { "name", "hoursLate" }, senders = { "SCLifecycle.Lifecycle.publishTimerFinished" } },
    ["inventory.transferred"] = { kind = "notify", public = true, audience = "owner",
        payload = { "id", "receipt", "toPerson", "toPlayer" },
        senders = { "SCLifecycle.Lifecycle.publishInventoryTransfer" } },
    ["move.finished"] = { kind = "notify", public = true, audience = "owner",
        payload = { "id", "handle", "outcome", "reason" },
        senders = { "SCLifecycle.Lifecycle.publishMoveFinished" } },
    ["move.reached"] = { kind = "notify", public = true, audience = "owner",
        payload = { "id", "handle", "point", "round", "talk", "talkReason" },
        senders = { "SCLifecycle.Lifecycle.publishMoveReached" } },
    ["place.entered"] = { kind = "notify", public = true, audience = "owner",
        payload = { "handle", "x", "y", "z", "who", "id" },
        senders = { "SCLifecycle.Lifecycle.publishPlaceEntered" } },
    ["place.left"] = { kind = "notify", public = true, audience = "owner",
        payload = { "handle", "x", "y", "z", "who", "id" },
        senders = { "SCLifecycle.Lifecycle.publishPlaceLeft" } },
    ["place.found"] = { kind = "notify", public = true, audience = "owner",
        payload = { "name", "x", "y", "z", "gameHour" },
        senders = { "SCLifecycle.Lifecycle.publishPlaceFound" } },
    ["escort.finished"] = { kind = "notify", public = true, audience = "owner",
        payload = { "id", "handle", "outcome", "reason", "talk", "talkReason" },
        senders = { "SCLifecycle.Lifecycle.publishEscortFinished" } },
    ["scene.finished"] = { kind = "notify", public = true, audience = "owner",
        payload = { "handle", "outcome", "reason", "beat" },
        senders = { "SCLifecycle.Lifecycle.publishSceneFinished" } },
    ["standoff.finished"] = { kind = "notify", public = true, audience = "owner",
        payload = { "handle", "outcome", "reason", "people", "items" },
        senders = { "SCLifecycle.Lifecycle.publishStandoffFinished" } },
    ["scenario.started"] = { kind = "notify", public = true, audience = "owner",
        payload = { "name", "people" },
        senders = { "SCLifecycle.Lifecycle.publishScenarioStarted" } },
    ["quest.dropped"] = { kind = "notify", public = true, audience = "owner",
        payload = { "name" },
        senders = { "SCLifecycle.Lifecycle.publishQuestDropped" } },
    ["group.appeared"] = { kind = "notify", public = true, audience = "owner",
        payload = { "name", "kind", "standing" },
        senders = { "SCLifecycle.Lifecycle.publishGroupAppeared" } },
    ["group.met"] = { kind = "notify", public = true, audience = "owner",
        payload = { "name", "kind", "standing" },
        senders = { "SCLifecycle.Lifecycle.publishGroupMet" } },
    ["group.changed"] = { kind = "notify", public = true, audience = "owner",
        payload = { "name", "kind", "standing", "previous", "cause" },
        senders = { "SCLifecycle.Lifecycle.publishGroupChanged" } },
    ["group.gone"] = { kind = "notify", public = true, audience = "owner",
        payload = { "name", "kind", "outcome" },
        senders = { "SCLifecycle.Lifecycle.publishGroupGone" } },
    ["clear.finished"] = { kind = "notify", public = true, audience = "owner",
        payload = { "handle", "outcome", "reason", "removed", "left" },
        senders = { "SCLifecycle.Lifecycle.publishClearFinished" } },
    ["dialogue.closed"] = { kind = "notify", public = true, audience = "owner",
        payload = { "id", "name", "reason" },
        senders = { "SCLifecycle.Lifecycle.publishDialogueClosed" } },
}

local channels = {}
local nextFailureLog = {}
local failureCooldownMs = 60000
local noHandlers = {}

function Lifecycle.on(event, name, fn, options)
    local handlers = {}
    for _, handler in ipairs(channels[event] or noHandlers) do
        if handler.name ~= name then handlers[#handlers + 1] = handler end
    end
    options = options or {}
    handlers[#handlers + 1] = {
        name = name, fn = fn, order = options.order or 0,
        veto = options.veto == true, prefix = options.prefix,
    }
    table.sort(handlers, function(first, second)
        if first.order ~= second.order then return first.order < second.order end
        return first.name < second.name
    end)
    channels[event] = handlers
end

function Lifecycle.off(event, name)
    local current = channels[event]
    if not current then return false end
    local retained = {}
    local removed = false
    for _, handler in ipairs(current) do
        if handler.name == name then removed = true
        else retained[#retained + 1] = handler end
    end
    if removed then channels[event] = #retained > 0 and retained or nil end
    return removed
end

function Lifecycle.has(event)
    return channels[event] ~= nil
end

function Lifecycle.prepare(event, ...)
    for _, handler in ipairs(channels[event] or noHandlers) do
        if handler.veto then
            local called, accepted, reason = pcall(handler.fn, ...)
            if not called or accepted ~= true then
                local failure = (called and reason) or accepted
                if handler.prefix then failure = handler.prefix .. tostring(failure) end
                return false, failure
            end
        end
    end
    return true
end

local function logFailure(event, name, reason)
    local key = event .. ":" .. name
    local now = type(getTimestampMs) == "function" and tonumber(getTimestampMs()) or 0
    if now < (nextFailureLog[key] or 0) then return end
    nextFailureLog[key] = now + failureCooldownMs
    print("[LivingFellows][lifecycle] " .. event .. " " .. name .. " failed: " .. tostring(reason))
end

function Lifecycle.notify(event, ...)
    for _, handler in ipairs(channels[event] or noHandlers) do
        if not handler.veto then
            local called, failure = pcall(handler.fn, ...)
            if not called then pcall(logFailure, event, handler.name, failure) end
        end
    end
end

-- These events have one owner. The caller keeps the original return values
-- and decides whether an exception should abort this phase or be caught.
function Lifecycle.call(event, ...)
    local handlers = channels[event]
    if handlers == nil then return end
    if #handlers ~= 1 then error("expected one lifecycle handler for " .. event, 2) end
    return handlers[1].fn(...)
end

function Lifecycle.folkEventId(definitionId)
    if type(definitionId) ~= "string" or #definitionId > 96 then return end
    if definitionId:find(":", 1, true) then
        local stable = SC.StableValue
        if stable and stable.isAddonKind(definitionId) then return definitionId end
    elseif definitionId:match("^[a-z0-9][a-z0-9_%-]*$") then
        return "builtin"
    end
end

function Lifecycle.publishRecruitment(id, definitionId, source, key)
    if Lifecycle.has("companion.recruited") then
        local at = type(getTimestampMs) == "function" and tonumber(getTimestampMs()) or 0
        Lifecycle.notify("companion.recruited", { companion = id, at = at }, { source = source or "builtin", key = key })
    end
    if type(source) == "string" and source ~= "builtin" and Lifecycle.has("companion-recruitment") then
        local at = type(getTimestampMs) == "function" and tonumber(getTimestampMs()) or 0
        Lifecycle.notify("companion-recruitment", { companion = id, at = at, source = source, key = key })
    end
    if definitionId and Lifecycle.has("folk.recruited") then
        local folk = Lifecycle.folkEventId(definitionId)
        if folk then Lifecycle.notify("folk.recruited", { folk = folk, companion = id }) end
    end
end

function Lifecycle.publishDeparture(id, reason, source, definitionId)
    -- A Folk companion's departure reaches its saved Folk record (SCAddonFolk)
    -- whether or not an add-on listens.
    if definitionId ~= nil and Lifecycle.has("companion-departure") then
        Lifecycle.notify("companion-departure", id, reason, definitionId)
    end
    if Lifecycle.has("companion.left") then
        local folk = not source and Lifecycle.folkEventId(definitionId)
        if folk and folk ~= "builtin" then source = folk:match("^([^:]+):") end
        local at = type(getTimestampMs) == "function" and tonumber(getTimestampMs()) or 0
        Lifecycle.notify("companion.left", { companion = id, reason = reason, at = at }, { source = source or "builtin" })
    end
end

-- SCCommands calls this once a recruited companion's trust or bond change
-- has committed; the values are the new absolute ones.
function Lifecycle.publishRelationship(id, trust, bond, tier)
    if Lifecycle.has("relationship.changed") then
        Lifecycle.notify("relationship.changed", { id = id, trust = trust, bond = bond, tier = tier })
    end
end

-- SCCompanionView.pulseHealth: both values are public health bands.
function Lifecycle.publishHealth(id, health, previous)
    if Lifecycle.has("health.changed") then
        Lifecycle.notify("health.changed", { id = id, health = health, previous = previous })
    end
end

-- The first observed reading goes to the note author only.
function Lifecycle.publishNoteRead(owner, name, gameHour)
    if Lifecycle.has("note.read") then
        Lifecycle.notify("note.read", { name = name, gameHour = gameHour }, { owner = owner })
    end
end

-- A committed companion exchange, for the add-on that asked for it only.
function Lifecycle.publishInventoryTransfer(owner, id, receipt, toPerson, toPlayer)
    if Lifecycle.has("inventory.transferred") then
        Lifecycle.notify("inventory.transferred",
            { id = id, receipt = receipt, toPerson = toPerson, toPlayer = toPlayer }, { owner = owner })
    end
end

-- An add-on move's one terminal state, for the add-on that started it only.
function Lifecycle.publishMoveFinished(owner, id, handle, outcome, reason)
    if Lifecycle.has("move.finished") then
        Lifecycle.notify("move.finished",
            { id = id, handle = handle, outcome = outcome, reason = reason }, { owner = owner })
    end
end

-- talk and talkReason: what a stop's line or conversation did,
-- absent when the stop had neither.
function Lifecycle.publishMoveReached(owner, id, handle, point, round, talk, talkReason)
    if Lifecycle.has("move.reached") then
        Lifecycle.notify("move.reached", { id = id, handle = handle, point = point, round = round,
            talk = talk, talkReason = talkReason }, { owner = owner })
    end
end

function Lifecycle.publishEscortFinished(owner, id, handle, outcome, reason, talk, talkReason)
    if Lifecycle.has("escort.finished") then
        Lifecycle.notify("escort.finished", { id = id, handle = handle, outcome = outcome, reason = reason,
            talk = talk, talkReason = talkReason }, { owner = owner })
    end
end

function Lifecycle.publishSceneFinished(owner, handle, outcome, reason, beat)
    if Lifecycle.has("scene.finished") then
        Lifecycle.notify("scene.finished", { handle = handle, outcome = outcome, reason = reason, beat = beat },
            { owner = owner })
    end
end

function Lifecycle.publishStandoffFinished(owner, handle, outcome, reason, people, items)
    if Lifecycle.has("standoff.finished") then
        Lifecycle.notify("standoff.finished", { handle = handle, outcome = outcome, reason = reason,
            people = people, items = items }, { owner = owner })
    end
end

-- people: one { key, outcome, id, reason } for each person of the story.
function Lifecycle.publishScenarioStarted(owner, name, people)
    if Lifecycle.has("scenario.started") then
        Lifecycle.notify("scenario.started", { name = name, people = people }, { owner = owner })
    end
end

function Lifecycle.publishQuestDropped(owner, name)
    if Lifecycle.has("quest.dropped") then
        Lifecycle.notify("quest.dropped", { name = name }, { owner = owner })
    end
end

-- What happened to an add-on's own group (SCAddonGroups.tell).
function Lifecycle.publishGroupAppeared(owner, name, kind, standing)
    if Lifecycle.has("group.appeared") then
        Lifecycle.notify("group.appeared", { name = name, kind = kind, standing = standing }, { owner = owner })
    end
end

function Lifecycle.publishGroupMet(owner, name, kind, standing)
    if Lifecycle.has("group.met") then
        Lifecycle.notify("group.met", { name = name, kind = kind, standing = standing }, { owner = owner })
    end
end

function Lifecycle.publishGroupChanged(owner, name, kind, standing, previous, cause)
    if Lifecycle.has("group.changed") then
        Lifecycle.notify("group.changed",
            { name = name, kind = kind, standing = standing, previous = previous, cause = cause }, { owner = owner })
    end
end

function Lifecycle.publishGroupGone(owner, name, kind, outcome)
    if Lifecycle.has("group.gone") then
        Lifecycle.notify("group.gone", { name = name, kind = kind, outcome = outcome }, { owner = owner })
    end
end

function Lifecycle.publishClearFinished(owner, handle, outcome, reason, removed, left)
    if Lifecycle.has("clear.finished") then
        Lifecycle.notify("clear.finished",
            { handle = handle, outcome = outcome, reason = reason, removed = removed, left = left }, { owner = owner })
    end
end

function Lifecycle.publishDialogueClosed(owner, id, name, reason)
    if Lifecycle.has("dialogue.closed") then
        Lifecycle.notify("dialogue.closed", { id = id, name = name, reason = reason }, { owner = owner })
    end
end

function Lifecycle.publishRescueChanged(owner, id, action, state)
    if Lifecycle.has("rescue.changed") then
        Lifecycle.notify("rescue.changed", { id = id, action = action, state = state }, { owner = owner })
    end
end

function Lifecycle.publishTimerFinished(owner, name, hoursLate)
    if Lifecycle.has("timer.finished") then
        Lifecycle.notify("timer.finished", { name = name, hoursLate = hoursLate }, { owner = owner })
    end
end

function Lifecycle.publishPlaceEntered(owner, handle, x, y, z, who, id)
    if Lifecycle.has("place.entered") then
        Lifecycle.notify("place.entered", { handle = handle, x = x, y = y, z = z, who = who, id = id },
            { owner = owner })
    end
end

function Lifecycle.publishPlaceLeft(owner, handle, x, y, z, who, id)
    if Lifecycle.has("place.left") then
        Lifecycle.notify("place.left", { handle = handle, x = x, y = y, z = z, who = who, id = id },
            { owner = owner })
    end
end

function Lifecycle.publishPlaceFound(owner, name, x, y, z, gameHour)
    if Lifecycle.has("place.found") then
        Lifecycle.notify("place.found", { name = name, x = x, y = y, z = z, gameHour = gameHour }, { owner = owner })
    end
end

function Lifecycle.publishJobStarted(companion, kind, job)
    if Lifecycle.has("job.started") then
        Lifecycle.notify("job.started", { companion = companion, kind = kind, job = job })
    end
end

function Lifecycle.publishJobFinished(companion, kind, job, outcome)
    if Lifecycle.has("job.finished") then
        Lifecycle.notify("job.finished", { companion = companion, kind = kind, job = job, outcome = outcome })
    end
end

function Lifecycle.publishActivityStarted(companion, kind)
    if Lifecycle.has("activity.started") then
        Lifecycle.notify("activity.started", { companion = companion, kind = kind })
    end
end

function Lifecycle.publishActivityFinished(companion, kind, outcome)
    if Lifecycle.has("activity.finished") then
        Lifecycle.notify("activity.finished", { companion = companion, kind = kind, outcome = outcome })
    end
end

-- Dormancy, vehicle storage and saved recovery can retain a companion's
-- identity after its native actor leaves the registry.
function Lifecycle.isGone(id)
    local registry = SC.Registry
    if type(id) ~= "string" or type(registry) ~= "table"
        or type(registry.byId) ~= "function" then return false end
    local okay, record = pcall(registry.byId, id)
    if not okay then return false end
    if record ~= nil then return false, record end
    if SC.Vehicle and type(SC.Vehicle.contains) == "function" and SC.Vehicle.contains(id) then return false end
    local persistence = SC.Persistence
    if type(persistence) == "table" then
        if type(persistence.restoreStatus) == "function"
            and persistence.restoreStatus() ~= true then return false end
        if type(persistence.isPending) == "function"
            and persistence.isPending(id) == true then return false end
        -- Validation failures live outside the spawn queue until a player retries.
        if type(persistence.pendingRestoreStatus) == "function"
            and persistence.pendingRestoreStatus(id) == "quarantined" then return false end
    end
    return true
end

return Lifecycle
