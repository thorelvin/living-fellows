-- SPDX-License-Identifier: MIT

if type(require) == "function" then require "SCLifecycle" end
LivingFellows = LivingFellows or {}
local SC = LivingFellows
if not SC.SaveSections and type(require) == "function" then require "SCSaveSections" end
if not SC.GameplayUtil and type(require) == "function" then pcall(require, "SCGameplayUtil") end
if not SC.Medical and type(require) == "function" then pcall(require, "SCMedical") end
if not SC.BaseLife and type(require) == "function" then pcall(require, "SCBaseLife") end
if not SC.StableValue and type(require) == "function" then pcall(require, "SCStableValue") end

SC.InfectionCrisis = SC.InfectionCrisis or {}
local Crisis = SC.InfectionCrisis

Crisis.VERSION = 1
Crisis.OUTCOMES = {
    watch = true, quarantine = true, exile = true, mercy = true,
    bleach = true, self_exile = true, self_sacrifice = true,
}

local document
local walks, turns, fearNext, symptomNext = {}, {}, {}, {}
local finalActors = {}
local restoredPending = false

local function mainPlayer()
    if type(getSpecificPlayer) == "function" then
        local player = getSpecificPlayer(0)
        if player then return player end
    end
    return type(getPlayer) == "function" and getPlayer() or nil
end

local function U() return SC.GameplayUtil end
local function now() return U() and U().nowMs() or 0 end

local function finite(value, fallback)
    value = tonumber(value)
    if value == nil or value ~= value or value == math.huge or value == -math.huge then
        return fallback
    end
    return value
end

local finiteNumber = SC.StableValue.isFinite

local function cleanText(value, fallback, limit)
    if type(value) ~= "string" or value == "" then value = fallback or "" end
    value = tostring(value)
    return string.sub(value, 1, limit or 96)
end

local function stableCopy(value, depth, remaining)
    return SC.StableValue.copyStrict(value, {
        maxDepth = tonumber(depth) or 8,
        maxEntries = type(remaining) == "table" and remaining.count or 1024,
        path = "$.infectionCrisis",
    })
end

local function configuredLimit(key, fallback)
    return SC.StableValue.limit(U() and U().config and U().config(key), fallback)
end

-- The widest row each part of the schema can produce, counted the way the
-- stable copier counts: the row table itself plus one per stored field.
local DOCUMENT_FIELD_VALUES = 12
local CRISIS_FIELD_VALUES = 64
local ARTIFACT_VALUES = 12
local PARTICIPANT_VALUES = 6
local EVIDENCE_VALUES = 6
local OBSERVATION_VALUES = 7
local HISTORY_FIELD_VALUES = 16
local HISTORY_ROW_VALUES = HISTORY_FIELD_VALUES + 2

-- An observation is kept for every crisis subject and for every actor the
-- current scan window touched, so the floor is what those two hold at once. A
-- configured limit below that would prune a row the very next pulse needs.
local function observationLimit()
    return math.max(configuredLimit("infectionCrisisObservationLimit", 64),
        configuredLimit("infectionCrisisMaxRecords", 32)
            + math.max(1, configuredLimit("maxCompanions", 16)) + 1)
end

-- Copy budgets are derived from the limits this module itself enforces rather
-- than fixed at a number the schema can outgrow. An export that cannot copy
-- its own document does not merely lose a crisis: the scheduled save aborts
-- and every other subsystem's changes go unsaved with it.
function Crisis.documentBudget()
    local perCrisis = 1 + CRISIS_FIELD_VALUES
        + 1 + ARTIFACT_VALUES
        + 1 + configuredLimit("infectionCrisisParticipantLimit", 24)
            * (1 + PARTICIPANT_VALUES)
        + 1 + configuredLimit("infectionCrisisEvidenceLimit", 32) * (1 + EVIDENCE_VALUES)
    return DOCUMENT_FIELD_VALUES
        + 1 + configuredLimit("infectionCrisisMaxRecords", 32) * perCrisis
        + 1 + observationLimit() * (1 + OBSERVATION_VALUES)
        + 1 + configuredLimit("infectionCrisisHistoryLimit", 96) * HISTORY_ROW_VALUES
end

local function documentCopy(value, depth)
    return stableCopy(value, depth, { count = Crisis.documentBudget() })
end

local function emptyDocument()
    return {
        version = Crisis.VERSION, nextSerial = 1, crises = {}, observations = {},
        history = {}, playerGeneration = 0,
    }
end

local function ensure()
    if type(document) ~= "table" then document = emptyDocument() end
    return document
end

local PLAYER_LOCAL = "player:local"

-- The live character and every character retired before it. A retired record
-- keeps its own "player:local#<generation>" identity, and nothing the live
-- character does may be attributed to it.
local function isPlayerSubject(id)
    return type(id) == "string" and string.sub(id, 1, #PLAYER_LOCAL) == PLAYER_LOCAL
end

local function actorId(actor, player)
    if actor == nil then return nil end
    if actor == player then return PLAYER_LOCAL end
    return U().idOf(actor)
end

local function actorFromRecord(record)
    if type(record) ~= "table" then return nil end
    if record.actor then return record.actor end
    local _, loaded = U().call(record, "getX")
    return loaded and record or nil
end

local function resolveActor(id, player)
    if id == PLAYER_LOCAL then return player end
    if SC.Registry and type(SC.Registry.byId) == "function" then
        return actorFromRecord(SC.Registry.byId(id))
    end
    return nil
end

local function pulseSubject(id, player)
    if isPlayerSubject(id) then return id == PLAYER_LOCAL and player or nil, false, false end
    if not (SC.BaseWork and SC.BaseWork.workerUnregistered and SC.BaseFuel and SC.BaseFuel.workerIdGone) then
        return resolveActor(id, player), false
    end
    local gone, record = SC.BaseWork.workerUnregistered(id)
    -- The crisis also observes people outside the camp. A household or taxi
    -- can own the same identity all the way through a later wake or pickup.
    if gone and (SC.Factions and SC.Factions.retainsActor and SC.Factions.retainsActor(id)
        or SC.TaxiService and SC.TaxiService.retainsActor and SC.TaxiService.retainsActor(id)) then
        gone = false
    end
    return actorFromRecord(record), gone, record or false
end

-- Where the rotating scan window starts. Runtime only: coverage is a property
-- of this session's scanning, not of the saved document.
local scanCursor = 0

-- Every registered survivor takes its turn. The fixed prefix of maxCompanions
-- entries used to be the whole scan, so a bitten companion sitting behind
-- households and camps in registry order was never assessed at all and could
-- never open a crisis. The window keeps its size; it now walks.
local function livingActors(player)
    local utility = U()
    local result = {}
    if player and not utility.isDead(player) then result[#result + 1] = player end
    local rows = {}
    for _, actor in ipairs(utility.registryLiving(false)) do
        local id = utility.idOf(actor)
        if id ~= nil then rows[#rows + 1] = { id = tostring(id), actor = actor } end
    end
    local total = #rows
    if total == 0 then
        scanCursor = 0
        return result
    end
    -- A stable order for the cursor to walk: registry iteration order may
    -- differ between pulses, and a cursor over a shifting order starves.
    table.sort(rows, function(a, b) return a.id < b.id end)
    local window = math.max(1, math.floor(tonumber(utility.config("maxCompanions")) or 16))
    if window >= total then
        scanCursor = 0
        for index = 1, total do result[#result + 1] = rows[index].actor end
        return result
    end
    if scanCursor >= total or scanCursor < 0 then scanCursor = 0 end
    for step = 0, window - 1 do
        result[#result + 1] = rows[(scanCursor + step) % total + 1].actor
    end
    scanCursor = (scanCursor + window) % total
    return result
end

-- Everyone within earshot of the bitten one: the player and any registered
-- survivor, uncapped (the companion cap would hide companions behind
-- households and camps), filtered by distance first so it stays cheap.
local function nearbyActors(subject, player, radius)
    local utility = U()
    local result = {}
    if player ~= nil and not utility.isDead(player) and utility.distance(player, subject) <= radius then
        result[#result + 1] = player
    end
    for _, actor in ipairs(utility.registryLiving(false)) do
        if actor ~= player and utility.distance(actor, subject) <= radius then
            result[#result + 1] = actor
        end
    end
    return result
end

local function assess(actor)
    if not actor or not SC.Medical or type(SC.Medical.assess) ~= "function" then return nil end
    local ok, value = pcall(SC.Medical.assessCached or SC.Medical.assess, actor)
    return ok and type(value) == "table" and value or nil
end

local function commandState(actor)
    if SC.Commands and type(SC.Commands.export) == "function" then
        local ok, state = pcall(SC.Commands.export, actor)
        if ok and type(state) == "table" then return state end
    end
    return {}
end

-- This module had no logging at all, so a crisis -- the single most disruptive
-- thing that can happen to a camp -- left no trace in the debug log and could
-- only be inspected through the Base panel. Same gate and shape as the other
-- subsystem traces.
local function debugTrace(event, crisis, detail)
    local utility = U()
    if not utility or utility.config("debugSpawnEnabled") ~= true then return end
    print("[LivingFellows][crisis] crisis=" .. tostring(crisis and crisis.id or "none")
        .. " subject=" .. tostring(crisis and crisis.subjectId or "none")
        .. " event=" .. tostring(event)
        .. " phase=" .. tostring(crisis and crisis.phase or "none")
        .. " outcome=" .. tostring(crisis and crisis.outcome or "none")
        .. " infection=" .. tostring(math.floor(finite(crisis and crisis.infectionLevel, 0)))
        .. " detail=" .. tostring(detail or "none"))
end

local function history(kind, fields)
    local row = stableCopy(fields, 3, { count = HISTORY_FIELD_VALUES }) or {}
    row.kind, row.at = cleanText(kind, "event", 48), now()
    local rows = ensure().history
    rows[#rows + 1] = row
    local limit = U().config("infectionCrisisHistoryLimit") or 96
    while #rows > limit do table.remove(rows, 1) end
    if SC.BaseLife and type(SC.BaseLife.noteHistory) == "function" then
        local crisis = row.crisisId and ensure().crises[row.crisisId]
        local member = crisis and crisis.participants[PLAYER_LOCAL]
        if crisis and (crisis.subjectId == PLAYER_LOCAL or member and member.knowledge ~= "unaware") then
            local public = stableCopy(row, 3, { count = HISTORY_FIELD_VALUES }) or {}
            public.strategy, public.infectionLevel = nil, nil
            SC.BaseLife.noteHistory("infection_" .. row.kind, public)
        end
    end
    return row
end

local function addEvidence(crisis, kind, observerId, certainty, details)
    for _, existing in ipairs(crisis.evidence) do
        if existing.kind == kind and existing.observerId == observerId then
            existing.certainty = math.max(existing.certainty or 0, certainty or 0)
            return existing
        end
    end
    local row = {
        kind = cleanText(kind, "observation", 48), observerId = observerId,
        certainty = math.max(0, math.min(100, finite(certainty, 0))), at = now(),
        details = cleanText(details, "", 96),
    }
    crisis.evidence[#crisis.evidence + 1] = row
    local limit = U().config("infectionCrisisEvidenceLimit") or 32
    while #crisis.evidence > limit do table.remove(crisis.evidence, 1) end
    return row
end

-- A finished crisis asks nothing of anyone, so its bulky detail is compacted
-- down to a count once it ends. Only the record of what happened is retained;
-- the crisis log in history keeps the events themselves.
local function archiveCrisis(crisis)
    if crisis.archivedAt ~= nil then return crisis end
    local participants, confirmed = 0, 0
    for _, member in pairs(crisis.participants or {}) do
        participants = participants + 1
        if type(member) == "table" and member.knowledge == "confirmed" then
            confirmed = confirmed + 1
        end
    end
    crisis.archive = {
        participants = participants, confirmed = confirmed,
        evidence = #(crisis.evidence or {}),
    }
    crisis.archivedAt = now()
    local playerKnowledge = crisis.participants[PLAYER_LOCAL]
    crisis.playerKnew = crisis.subjectId == PLAYER_LOCAL
        or playerKnowledge and playerKnowledge.knowledge ~= "unaware" or false
    crisis.participants, crisis.evidence = {}, {}
    return crisis
end

-- Authorization is operational permission for one irreversible act. Once that
-- act is over it must not survive on the record: restore refuses an authorized
-- crisis that is no longer resolved, so keeping the flag turned an ordinary
-- death into a document the mod could export but never load back.
local function clearAuthorization(crisis)
    if crisis.finalAuthorized == true and not finiteNumber(crisis.finalAuthorizedAt) then
        crisis.finalAuthorizedAt = now()
    end
    crisis.finalAuthorized = false
end

local function restrictionFor(crisis, value, observedRecord)
    local base = SC.BaseLife
    if not base or type(base.setRestriction) ~= "function" then return false end
    local accepted = base.setRestriction(crisis.subjectId, value, crisis.id, observedRecord)
    if accepted then crisis.effectiveRestriction = value end
    return accepted == true
end

local function clearCrisisRuntime(crisis, observedSubject)
    local actor = finalActors[crisis.id]
    if actor and SC.NativeActions and SC.NativeActions.resetFinal then
        local accepted, reason = SC.NativeActions.resetFinal(actor)
        if accepted ~= true then return false, reason end
    end
    finalActors[crisis.id] = nil
    if SC.Navigation and SC.Navigation.peek and SC.Navigation.cancel then
        local ids = { [crisis.subjectId] = true }
        for id in pairs(crisis.participants or {}) do ids[id] = true end
        for id in pairs(ids) do
            local person = observedSubject
            if id ~= crisis.subjectId or person == nil then person = resolveActor(id, mainPlayer()) end
            local navigation = person and SC.Navigation.peek(person)
            local request = navigation and navigation.lastApproachRequest
            if request and request.intent and request.intent.crisisId == crisis.id then
                SC.Navigation.cancel(person, "crisis_released")
            end
        end
    end
    turns[crisis.id], fearNext[crisis.id], symptomNext[crisis.id] = nil, nil, nil
    for key in pairs(walks) do
        if string.sub(key, 1, #crisis.id + 1) == crisis.id .. "|" then walks[key] = nil end
    end
    return true
end

local function clearCrisisRestriction(crisis, observedRecord)
    local base = SC.BaseLife
    if base and base.restrictionOwner and base.restrictionOwner(crisis.subjectId) == crisis.id then
        restrictionFor(crisis, nil, observedRecord)
    end
end

local function changeStage(crisis, stage, reason)
    if crisis.stage ~= stage or crisis.pendingReason ~= reason then
        crisis.stage, crisis.pendingReason = stage, reason
        if stage ~= "moving" and stage ~= "awaiting_safe_execution" and stage ~= "settled" then
            crisis.noticeRevision = (crisis.noticeRevision or 0) + 1
        end
    end
end

-- The single way a crisis ends. Every path that used to assign phase/terminalAt
-- by hand left its own combination of leftover state behind.
local function enterTerminal(crisis, reason, at, observedSubject, observedRecord)
    if crisis.phase == "terminal" then return crisis end
    crisis.phase, crisis.terminalAt = "terminal", finite(at, now())
    clearAuthorization(crisis)
    clearCrisisRuntime(crisis, observedSubject)
    clearCrisisRestriction(crisis, observedRecord)
    changeStage(crisis, "ended", nil)
    archiveCrisis(crisis)
    debugTrace("terminal", crisis, reason)
    return crisis
end

-- Make room for one more record without ever exceeding the limit restore
-- validates against. A finished crisis is retired first; when every record is
-- still live the oldest goes, and it is written to history rather than
-- vanishing quietly.
local function reserveRecordSlot()
    local crises = ensure().crises
    local limit = math.max(1, configuredLimit("infectionCrisisMaxRecords", 32))
    while true do
        local count, retiredId, retiredAt, oldestId, oldestAt = 0, nil, math.huge, nil, math.huge
        for candidateId, candidate in pairs(crises) do
            count = count + 1
            local createdAt = finite(type(candidate) == "table" and candidate.createdAt, 0)
            if type(candidate) == "table"
                and (candidate.phase == "terminal" or candidate.phase == "closed")
                and createdAt < retiredAt then
                retiredId, retiredAt = candidateId, createdAt
            end
            if createdAt < oldestAt then oldestId, oldestAt = candidateId, createdAt end
        end
        if count < limit then return true end
        local victimId = retiredId or oldestId
        if victimId == nil then return false end
        local victim = crises[victimId]
        if victim then
            local cleared = clearCrisisRuntime(victim)
            if not cleared then return false end
            clearCrisisRestriction(victim)
        end
        crises[victimId] = nil
        history("record_evicted", {
            crisisId = victimId,
            subjectId = type(victim) == "table" and victim.subjectId or nil,
            phase = type(victim) == "table" and victim.phase or nil,
        })
    end
end

local function profileChoice(actor, id, choices, salt)
    local state = commandState(actor)
    local profile = type(state.personalityProfile) == "table" and state.personalityProfile or {}
    local score = U().stableHash(tostring(id) .. ":" .. tostring(salt))
        + math.floor(finite(state.bond, 0) * 7) + math.floor(finite(state.trust, 0) * 3)
    if profile.value == "loyalty" or profile.value == "community" then score = score + 5 end
    return choices[(score % #choices) + 1]
end

local function strategyFor(actor, id)
    local state = commandState(actor)
    if finite(state.trust, 0) >= 70 or finite(state.bond, 0) >= 65 then return "confess" end
    return profileChoice(actor, id, { "conceal", "confess", "self_exile" }, "bite-strategy")
end

local function stanceFor(actor, subjectId)
    local state = commandState(actor)
    local bond, stress = finite(state.bond, 0), finite(state.stress, 0)
    if bond >= 72 then return "protective" end
    if stress >= 70 then return "fearful" end
    return profileChoice(actor, subjectId, {
        "protective", "pragmatic", "fearful", "compassionate", "authoritarian",
    }, "crisis-stance")
end

-- Bystanders are admitted up to a bound, because the export budget is derived
-- from this same limit. A camp larger than the cap stops recording new
-- onlookers instead of growing a document the module could no longer copy,
-- save or restore.
local function participant(crisis, id)
    local existing = crisis.participants[id]
    if existing ~= nil then return existing end
    local row = {
        knowledge = "unaware", certainty = 0, stance = nil, choice = nil, spoken = false,
    }
    local count = 0
    for _ in pairs(crisis.participants) do count = count + 1 end
    if count >= configuredLimit("infectionCrisisParticipantLimit", 24) then return row end
    crisis.participants[id] = row
    return row
end

local function discover(crisis, observer, observerId, certainty, kind)
    local row = participant(crisis, observerId)
    local previousKnowledge = row.knowledge
    local newlyConfirmed = certainty >= 95 and row.knowledge ~= "confirmed"
    if certainty >= 95 then row.knowledge = "confirmed"
    elseif row.knowledge ~= "confirmed" then row.knowledge = "suspected" end
    row.certainty = math.max(row.certainty or 0, certainty)
    row.stance = row.stance or stanceFor(observer, crisis.subjectId)
    addEvidence(crisis, kind, observerId, certainty)
    if observerId == PLAYER_LOCAL and previousKnowledge ~= row.knowledge then
        crisis.noticeRevision = (crisis.noticeRevision or 0) + 1
    end
    -- A private diary may record how a companion came to know. Fault-isolated:
    -- the crisis never depends on it.
    if newlyConfirmed and SC.Diary and type(SC.Diary.noteCrisisKnowledge) == "function" then
        pcall(SC.Diary.noteCrisisKnowledge, crisis, observerId, kind, row.stance)
    end
end

-- Conversation timing that does not need saving: when each bystander set
-- off to walk over, and when the next voice in a crisis may speak.
local lateBedVoices = setmetatable({}, { __mode = "k" })

local function stopLateBedVoice(actor, state)
    local handle = state and tonumber(state.soundHandle) or nil
    if handle and handle > 0 then
        U().call(actor, "stopOrTriggerSound", handle)
    end
    if state then state.soundHandle, state.stopAt = nil, nil end
end

local function settledBedRest(actor, utility)
    local onBed, bedKnown = utility.call(actor, "isOnBed")
    if bedKnown and onBed == true then return true end
    -- Companions normally rest on beds through the player's furniture-sitting
    -- action. Only a verified rest_bed activity and its native bed record count;
    -- a chair or a ground fallback must not produce a bed-only voice.
    local downtime = SC.Downtime and type(SC.Downtime.peek) == "function"
        and SC.Downtime.peek(actor) or nil
    local activity = downtime and downtime.active or nil
    if not activity or activity.kind ~= "rest_bed"
        or activity.furnitureEntered ~= true then return false end
    local sitting, sittingKnown = utility.call(actor, "isSittingOnFurniture")
    if not sittingKnown or sitting ~= true then return false end
    if not SC.NativeActions or type(SC.NativeActions.bedStatus) ~= "function" then
        return false
    end
    return SC.NativeActions.bedStatus(actor) == "entered"
end

-- The player animation graph already blends walking into a heavy limp via
-- WalkInjury. The native companion combines this cue with real foot injuries;
-- the sound runs only while a living, Knox-infected companion is on a bed.
function Crisis.updateLateSymptoms(actor, medical, current)
    if actor == nil or type(medical) ~= "table" then return false, "no_assessment" end
    local utility = U()
    current = finite(current, now())
    local progress = medical.knoxInfected == true and medical.alive ~= false
        and finite(medical.infectionLevel, 0) or 0
    local gait = progress >= 90 and math.min(0.75, 0.55 + (progress - 90) * 0.02) or 0
    utility.call(actor, "setCompanionInfectionGait", gait)

    local state = lateBedVoices[actor]
    if gait <= 0 then
        if state then
            stopLateBedVoice(actor, state)
            lateBedVoices[actor] = nil
        end
        return false, "not_late_knox"
    end
    if not state then
        state = {}
        lateBedVoices[actor] = state
    end
    if state.soundHandle and current >= (state.stopAt or 0) then
        stopLateBedVoice(actor, state)
    end
    local moving = select(1, utility.call(actor, "isMoving"))
    if moving == true or not settledBedRest(actor, utility) then
        stopLateBedVoice(actor, state)
        state.nextAt = math.max(state.nextAt or 0, current + 5000)
        return true, "late_gait"
    end
    if not state.nextAt then state.nextAt = current + 5000 end
    if current < state.nextAt then return true, "bed_voice_wait" end

    local hash = math.abs(tonumber(utility.stableHash(
        tostring(utility.idOf(actor) or "companion") .. ":bed:"
            .. tostring(math.floor(current / 1000)))) or 0)
    local female = select(1, utility.call(actor, "isFemale")) == true
    local sound = (female and "FemaleZombieVoice" or "MaleZombieVoice")
        .. ({ "A", "B", "C" })[hash % 3 + 1]
    local handle, played = utility.call(actor, "playSound", sound)
    state.nextAt = current + 30000 + hash % 15000
    handle = played and tonumber(handle) or nil
    if handle and handle > 0 then
        state.soundHandle, state.stopAt = handle, current + 1700
        return true, "bed_voice_played"
    end
    return true, "bed_voice_unavailable"
end

local function say(actor, topic, fallback, arguments)
    if SC.Dialogue and type(SC.Dialogue.say) == "function" then
        local ok, spoken = pcall(SC.Dialogue.say, actor, topic, nil, arguments,
            { fallback = fallback })
        return ok and spoken == true
    end
    return U().say(actor, fallback) == true
end

local function liveCommands(actor)
    if SC.Commands and type(SC.Commands.peek) == "function" then
        local ok, state = pcall(SC.Commands.peek, actor)
        if ok and type(state) == "table" then return state end
    end
    return nil
end

-- Talking about a bite waits for a quiet moment, and a follower waits until
-- the player has stopped walking.
local function readyToTalk(actor, player, snapshot)
    if actor == nil or U().isDead(actor) then return false end
    if snapshot == nil then
        local id = U().idOf(actor)
        local record = SC.Registry and SC.Registry.byId and SC.Registry.byId(id)
        local runtime = record and record.runtime
        snapshot = runtime and ((runtime.senses and runtime.senses.current) or runtime.snapshot)
    end
    if type(snapshot) == "table" then
        local indoors = SC.BaseLife and SC.BaseLife.isInside(actor)
            and SC.BaseLife.isOutdoorSquare(actor) == false
        if (tonumber(snapshot.immediateCount) or 0) > 0
            or (tonumber(snapshot.closeThreatCount) or 0) > 0 or snapshot.humanThreat ~= nil
            or (not indoors and (tonumber(snapshot.threatCount) or 0) > 0) then return false end
    end
    local commands = liveCommands(actor)
    if commands and (commands.order == "expedition" or commands.order == "dismissed" or commands.expeditionMember
        or commands.expeditionMoving) then return false end
    if U().call(actor, "isAsleep") == true or U().call(actor, "isOnBed") == true
        or U().call(actor, "getVehicle") ~= nil then return false end
    if player and U().call(player, "getVehicle") ~= nil and commands
        and (commands.order == "follow" or commands.order == "regroup") then return false end
    local care = SC.Needs and SC.Needs.peek and SC.Needs.peek(actor)
    if care and care.active then return false end
    local treatment = SC.Medical and SC.Medical.peek and SC.Medical.peek(actor)
    if treatment and treatment.patient then return false end
    local rest = SC.Downtime and SC.Downtime.peek and SC.Downtime.peek(actor)
    if rest and rest.active and rest.active.kind == "rest_bed" then return false end
    return not (type(commands) == "table" and commands.order == "follow" and player ~= nil
        and U().call(player, "isMoving") == true)
end

local stanceEmotes = {
    protective = "comehere", compassionate = "yes", pragmatic = "signalok",
    fearful = "stop", authoritarian = "no",
}

-- Face the other person and make one gesture, the way two people talk.
local function faceWithGesture(actor, target, emote)
    local x, y, z = U().position(target)
    if x == nil then return false end
    return U().move(actor, "walk", {
        action = "conversation_pose", targetPosition = { x = x, y = y, z = z or 0 },
        emote = emote, humanAnimationOnly = true,
    }) == true
end

-- Who a bitten companion would tell first: the companion it trusts most
-- (their mutual trust plus half their opinion), or the player when it
-- trusts the player more. Nobody when no one is trusted enough.
local function confidantFor(subject, player)
    local utility = U()
    local best, bestScore
    local state = liveCommands(subject)
    if player ~= nil and not utility.isDead(player) then
        best, bestScore = player, finite(state and state.trust, 0)
    end
    if SC.Community and type(SC.Community.relation) == "function" then
        -- The whole registry: the companion cap would cut friends off behind
        -- households and camps. Only recruited companions are told.
        for _, other in ipairs(utility.registryLiving(false)) do
            local otherCommands = other ~= subject and liveCommands(other) or nil
            if otherCommands ~= nil and otherCommands.recruited == true
                and not utility.isDead(other) then
                local ok, pair = pcall(SC.Community.relation, subject, other, false)
                if ok and type(pair) == "table" then
                    local score = finite(pair.trust, 0) + finite(pair.opinion, 0) * 0.5
                    if bestScore == nil or score > bestScore then best, bestScore = other, score end
                end
            end
        end
    end
    if best == nil or bestScore < (utility.config("crisisConfideTrust") or 40) then return nil end
    return best
end
Crisis._confidantForTests = confidantFor

-- `cause` is how this crisis came to be known: "bite" for an attack that was
-- just observed, "symptoms" for an infection already underway that nobody saw
-- begin. It decides what the record may claim, because a symptom-only crisis
-- that manufactured a bite and its eyewitnesses handed later decisions
-- confirmed knowledge that no one in the world actually has.
local function newCrisis(subject, subjectId, medical, player, cause)
    local witnessedBite = cause ~= "symptoms"
    if not reserveRecordSlot() then return nil end
    local id = "crisis:" .. tostring(ensure().nextSerial)
    ensure().nextSerial = ensure().nextSerial + 1
    local current = now()
    local crisis = {
        id = id, subjectId = subjectId, subjectName = U().nameOf(subject), phase = "discovered",
        strategy = strategyFor(subject, subjectId), outcome = nil,
        createdAt = current, updatedAt = current,
        irreversibleAfter = current + (U().config("infectionCrisisSafeDelayMs") or 10000),
        deliberateAfter = current + (U().config("infectionCrisisDeliberationMs") or 12000),
        biteCount = medical.bites or (witnessedBite and 1 or 0),
        infectionLevel = medical.infectionLevel or 0,
        baseId = SC.BaseLife and SC.BaseLife.active() and SC.BaseLife.active().id or nil,
        participants = {}, evidence = {}, artifacts = {}, finalAuthorized = false,
        decisionRevision = 0, noticeRevision = 1, progressVersion = 2,
        stage = "discovered", cause = witnessedBite and "bite" or "symptoms",
    }
    participant(crisis, subjectId).knowledge = "confirmed"
    participant(crisis, subjectId).certainty = 100
    if witnessedBite then
        addEvidence(crisis, "bite", subjectId, 100, "new bite")
    else
        addEvidence(crisis, "symptoms", subjectId, 70, "infection already underway")
    end
    -- A companion who trusts the player walks over and tells them first; one
    -- who would hide it may still confide in the one it trusts most.
    if witnessedBite and not isPlayerSubject(subjectId) then
        if crisis.strategy == "confess" and player ~= nil and not U().isDead(player) then
            crisis.confidantId, crisis.confideState = PLAYER_LOCAL, "pending"
        elseif crisis.strategy == "conceal" then
            local confidant = confidantFor(subject, player)
            if confidant ~= nil then
                crisis.confidantId, crisis.confideState = actorId(confidant, player), "pending"
            end
        end
    end
    ensure().crises[id] = crisis
    history("created", { crisisId = id, subjectId = subjectId, strategy = crisis.strategy })

    -- Anyone close enough to see the attack knows immediately; otherwise the
    -- bitten survivor controls disclosure until symptoms or an examination.
    -- There is nothing to witness when no attack was seen: that record starts
    -- with symptoms and waits for ordinary discovery.
    if witnessedBite then
        for _, witness in ipairs(nearbyActors(subject, player, 6)) do
            local witnessId = actorId(witness, player)
            if witness ~= subject and U().canSee(witness, subject) then
                discover(crisis, witness, witnessId, 100, "witnessed_bite")
            end
        end
    end
    if witnessedBite and not isPlayerSubject(subjectId) and SC.LifeEvents and SC.LifeEvents.observed then
        local witnesses={}
        for witnessId,member in pairs(crisis.participants) do
            if witnessId~=subjectId and member.knowledge=="confirmed" and #witnesses<16 then witnesses[#witnesses+1]=witnessId end
        end
        table.sort(witnesses)
        SC.LifeEvents.observed("companion_bitten",subject,{participants={subjectId},witnesses=witnesses,
            targetId=subjectId,targetName=crisis.subjectName,count=crisis.biteCount,outcome="observed_bite"})
    end
    return crisis
end

-- A terminal record is finished business, not an active crisis. Treating it as
-- one meant a retained record kept its subject identity occupied: the next
-- infection for that identity -- a replacement character reusing
-- "player:local" above all -- could never open a crisis of its own.
local function activeForSubject(subjectId)
    for _, crisis in pairs(ensure().crises) do
        if crisis.subjectId == subjectId and crisis.phase ~= "closed"
            and crisis.phase ~= "terminal" then
            return crisis
        end
    end
    return nil
end

-- A small detached view of the bitten person's own choices, for their diary.
-- othersConfirmed means someone else already knows for certain, so the bite
-- can no longer honestly be described as a secret.
function Crisis.peekForSubject(subjectId)
    local crisis = type(subjectId) == "string" and activeForSubject(subjectId) or nil
    if not crisis then return nil end
    local othersConfirmed = false
    for id, member in pairs(crisis.participants or {}) do
        if id ~= subjectId and type(member) == "table" and member.knowledge == "confirmed" then
            othersConfirmed = true
            break
        end
    end
    return {
        id = crisis.id, phase = crisis.phase, strategy = crisis.strategy,
        outcome = crisis.outcome, confessed = crisis.confessedAt ~= nil,
        othersConfirmed = othersConfirmed,
    }
end

local function atBase(actor)
    return SC.BaseLife and SC.BaseLife.active() and SC.BaseLife.isInside(actor)
end

local function confess(crisis, subject, player)
    local radius = atBase(subject) and 10 or 7
    for _, actor in ipairs(nearbyActors(subject, player, radius)) do
        local id = actorId(actor, player)
        if actor ~= subject then
            discover(crisis, actor, id, 100, "confession")
        end
    end
    if not crisis.confessedAt then
        crisis.confessedAt = now()
        if SC.Dialogue and type(SC.Dialogue.say) == "function" then
            SC.Dialogue.say(subject, "crisis.confess", nil, nil,
                { fallback = "I was bitten. We need to decide what happens next." })
        else
            U().say(subject, "I was bitten. We need to decide what happens next.")
        end
        history("confessed", { crisisId = crisis.id, subjectId = crisis.subjectId })
    end
end

local function symptomDiscovery(crisis, subject, player, level)
    if level < 25 then return end
    local radius = atBase(subject) and 10 or 7
    for _, actor in ipairs(nearbyActors(subject, player, radius)) do
        local id = actorId(actor, player)
        if actor ~= subject then
            if U().canSee(actor, subject) then
                discover(crisis, actor, id, math.min(90, 45 + level), "visible_symptoms")
            end
        end
    end
end

local function medicInspection(crisis, subject, player)
    if crisis.examinedAt then return end
    -- The medical service already owns the exact helper/patient claim. Do not
    -- scan nearby residents for every watched subject on every crisis pulse.
    local medicalService = SC.Medical
    local actor = medicalService and medicalService.treatmentHolder
        and medicalService.treatmentHolder(subject, now()) or nil
    if not actor then return end
    local id = actorId(actor, player)
    local resident = SC.BaseLife and SC.BaseLife.resident(id) or nil
    local treatment = medicalService.peek and medicalService.peek(actor)
    if resident and resident.role == "medic" and actor ~= subject
        and not U().isDead(actor) and U().canSee(actor, subject)
        and U().distance(actor, subject) <= 2.2
        and treatment and treatment.patient == subject and treatment.phase == "bandaging" then
        crisis.examinedAt = now()
        local medical = assess(subject)
        local biteSeen = medical and (medical.bites or 0) > 0
        discover(crisis, actor, id, biteSeen and 100 or 85, "medical_exam")
        if biteSeen and crisis.strategy ~= "conceal" and readyToTalk(subject, player) then
            confess(crisis, subject, player)
        end
    end
end

local stanceScores = {
    protective = { watch = 5, quarantine = 3, exile = -3, mercy = -4 },
    compassionate = { watch = 3, quarantine = 5, exile = -2, mercy = 1 },
    pragmatic = { watch = 1, quarantine = 4, exile = 2, mercy = 2 },
    fearful = { watch = -2, quarantine = 3, exile = 5, mercy = 3 },
    authoritarian = { watch = -3, quarantine = 3, exile = 4, mercy = 5 },
}

local function chooseOutcome(crisis, subject, player)
    if crisis.strategy == "self_exile" then return "self_exile" end
    local scores = { watch = 0, quarantine = 0, exile = 0, mercy = 0 }
    local confirmed = 0
    local executorId
    for id, member in pairs(crisis.participants) do
        local actor = resolveActor(id, player)
        if id ~= crisis.subjectId and member.knowledge == "confirmed"
            and actor and readyToTalk(actor, player) then
            confirmed = confirmed + 1
            member.stance = member.stance or stanceFor(actor, crisis.subjectId)
            local weights = stanceScores[member.stance] or stanceScores.pragmatic
            local memberChoice, memberScore = "watch", -math.huge
            for choice, value in pairs(weights) do scores[choice] = scores[choice] + value end
            for choice, value in pairs(weights) do
                if value > memberScore then memberChoice, memberScore = choice, value end
            end
            member.choice = memberChoice
            if actor ~= player and not executorId
                and (member.stance == "authoritarian" or member.stance == "pragmatic") then
                executorId = id
            end
        end
    end
    if confirmed == 0 then return nil end
    local level = crisis.infectionLevel or 0
    if level < 55 then scores.watch = scores.watch + 6; scores.quarantine = scores.quarantine + 4 end
    if level >= 80 then scores.mercy = scores.mercy + 6; scores.exile = scores.exile + 3 end
    if not (SC.BaseLife and SC.BaseLife.zoneCenter("quarantine")) then
        scores.quarantine = scores.quarantine - 7
    end
    local best, bestScore = "watch", -math.huge
    for _, choice in ipairs({ "watch", "quarantine", "exile", "mercy" }) do
        if scores[choice] > bestScore then best, bestScore = choice, scores[choice] end
    end
    crisis.executorId = best == "mercy" and executorId or nil
    return best
end

local function preserveKeepsake(crisis, subject, player)
    if crisis.artifacts.keepsake then return end
    local state = commandState(subject)
    local keepsake = type(state.possessions) == "table" and state.possessions.keepsake or nil
    if not keepsake or not SC.PersonalItems or type(SC.PersonalItems.find) ~= "function" then return end
    local item = SC.PersonalItems.find(subject, keepsake.key)
    if not item then return end
    local recipient
    for id, member in pairs(crisis.participants) do
        if id ~= crisis.subjectId and member.stance == "protective" then
            recipient = resolveActor(id, player)
            if recipient then break end
        end
    end
    if recipient and U().transferItem(U().inventory(subject), U().inventory(recipient), item) then
        crisis.artifacts.keepsake = { recipientId = actorId(recipient, player), at = now() }
        history("keepsake_given", {
            crisisId = crisis.id, subjectId = crisis.subjectId,
            recipientId = crisis.artifacts.keepsake.recipientId,
        })
        return
    end
    if SC.BaseLife and type(SC.BaseLife.storageRows) == "function" then
        for _, storage in ipairs(SC.BaseLife.storageRows("memorial", false)) do
            local container = SC.BaseLife.resolveContainer(storage)
            if container and U().transferItem(U().inventory(subject), container, item) then
                local owner = crisis.subjectName or U().nameOf(subject)
                if SC.Names and type(SC.Names.displayName) == "function" then
                    local okay, decorated = pcall(SC.Names.displayName, subject, true)
                    if okay and type(decorated) == "string" and decorated ~= "" then
                        owner = decorated
                    end
                end
                local itemName = U().itemName(item)
                if type(itemName) == "string" and itemName ~= ""
                    and type(owner) == "string" and owner ~= "" then
                    U().call(item, "setName", itemName .. " (" .. owner .. ")")
                end
                crisis.artifacts.keepsake = { storageId = storage.id, at = now() }
                history("keepsake_memorial", {
                    crisisId = crisis.id, subjectId = crisis.subjectId, storageId = storage.id,
                })
                return
            end
        end
    end
end
Crisis._preserveKeepsakeForTests = preserveKeepsake

local function createNote(subject, crisis, outcome)
    if crisis.artifacts.note then return end
    local item = U().addItem(U().inventory(subject), "Base.Note")
    if not item then return end
    local data = U().modData(item)
    if data then
        data.SC_CrisisId, data.SC_CrisisOutcome = crisis.id, outcome
        data.SC_NoteText = "If you find this: I was bitten. I chose " .. outcome
            .. ". Remember me as I was."
    end
    U().call(item, "setName", "Farewell note")
    crisis.artifacts.note = true
end

local function applyOutcome(crisis, subject, outcome, player)
    clearAuthorization(crisis)
    clearCrisisRuntime(crisis)
    crisis.decisionRevision = (crisis.decisionRevision or 0) + 1
    crisis.routeStartedAt, crisis.routeRetryHour, crisis.finalStarted = nil, nil, nil
    crisis.outcome, crisis.phase, crisis.resolvedAt = outcome, "resolved", now()
    -- A re-chosen outcome has to be carried out again, so the previous
    -- completion never carries over.
    crisis.outcomeCompletedAt = nil
    local restriction = nil
    if outcome == "watch" then restriction = "watch"
    elseif outcome == "quarantine" then restriction = "quarantine"
    elseif outcome == "bleach" then restriction = "watch"
    -- Exile is a standing verdict, not a walk. Without a durable mark the
    -- companion simply resumed the follow order it still held and walked back
    -- to the player the moment the departure route finished. The order itself
    -- is deliberately left untouched, so releasing the crisis restores it.
    elseif outcome == "exile" or outcome == "self_exile" then restriction = "exiled" end
    restrictionFor(crisis, restriction)
    changeStage(crisis, outcome == "watch" and "watching"
        or (outcome == "mercy" or outcome == "bleach" or outcome == "self_sacrifice")
            and "awaiting_authorization" or "moving", nil)
    if outcome == "self_exile" or outcome == "exile" or outcome == "self_sacrifice"
        or outcome == "bleach" then
        createNote(subject, crisis, outcome)
    end
    if outcome ~= "watch" then preserveKeepsake(crisis, subject, player) end
    history("resolved", {
        crisisId = crisis.id, subjectId = crisis.subjectId, outcome = outcome,
    })
    if SC.Diary and type(SC.Diary.noteCrisisOutcome) == "function" then
        pcall(SC.Diary.noteCrisisOutcome, crisis, player)
    end
    debugTrace("resolved", crisis, "restriction=" .. tostring(restriction or "none"))
end

-- The slow parts of a crisis conversation: a walk to confide that takes too
-- long is given up, a confidant answers a few seconds after being told, and
-- the bitten companion answers the first person who comes over.
local function conversationBeats(crisis, subject, player, current)
    local utility = U()
    if crisis.confideState == "pending" and current - finite(crisis.createdAt, current)
        > (utility.config("crisisConfideTimeoutMs") or 45000) then
        crisis.confideState = "abandoned"
        history("confide_abandoned", { crisisId = crisis.id, subjectId = crisis.subjectId })
    end
    if crisis.confideReplyDue ~= nil and current >= finite(crisis.confideReplyDue, current) then
        crisis.confideReplyDue = nil
        local friend = resolveActor(crisis.confidantId, player)
        local member = crisis.participants[crisis.confidantId]
        if friend ~= nil and member ~= nil and not utility.isDead(friend) then
            member.stance = member.stance or stanceFor(friend, crisis.subjectId)
            if member.stance == "protective" or member.stance == "compassionate" then
                crisis.secretKept = true
                say(friend, "crisis.keep", "Okay. It stays between us. For now.")
            else
                crisis.strategy = "confess"
                crisis.confessAfter = current + (utility.config("crisisConfessPauseMs") or 4000)
                say(friend, "crisis.urge", "You have to tell them. Now. Or I will.")
            end
            history("confidant_answered", {
                crisisId = crisis.id, subjectId = crisis.subjectId,
                confidantId = crisis.confidantId, kept = crisis.secretKept == true,
            })
        end
    end
    if crisis.replyDue ~= nil and current >= finite(crisis.replyDue, current)
        and crisis.subjectReplied ~= true then
        crisis.replyDue, crisis.subjectReplied = nil, true
        say(subject, "crisis.reply", "I know.")
    end
end

local fearFallbacks = {
    early = "I'm scared. I'm really, really scared.",
    mid = "I feel cold. Why am I so cold?",
    late = "I don't wanna lose myself.",
}

local function fearTier(level)
    local utility = U()
    if level >= (utility.config("crisisFearLateLevel") or 75) then return "late" end
    if level >= (utility.config("crisisFearMidLevel") or 40) then return "mid" end
    return "early"
end

-- Is the bitten one somewhere quiet enough to talk? Reads its last senses
-- snapshot; with none, assume it is.
local function subjectCalm(subjectId)
    local record = SC.Registry and type(SC.Registry.byId) == "function"
        and SC.Registry.byId(subjectId) or nil
    local runtime = type(record) == "table" and record.runtime or nil
    local snapshot = type(runtime) == "table"
        and (type(runtime.senses) == "table" and runtime.senses.current or runtime.snapshot) or nil
    if type(snapshot) ~= "table" then return true end
    return (tonumber(snapshot.threatCount) or 0) == 0
        and (tonumber(snapshot.immediateCount) or 0) == 0 and snapshot.humanThreat == nil
end

-- The bitten one's fear, in their own words, as the infection takes hold:
-- dread and denial first, then fever and cold, then the fear of losing
-- themselves. It starts once someone else knows or the symptoms show, keeps
-- a slow cadence (quicker near the end), waits for a quiet moment and for
-- others to finish speaking, and gives way to last words at the very end.
local function fearBeat(crisis, subject, player, current)
    local utility = U()
    if isPlayerSubject(crisis.subjectId) or subject == nil or subject == player then return false end
    local level = finite(crisis.infectionLevel, 0)
    if level >= (utility.config("lastWordsTurningThreshold") or 97) then return false end
    local known = crisis.confessedAt ~= nil
        or level >= (utility.config("crisisFearVisibleLevel") or 55)
    if not known then
        for id, member in pairs(crisis.participants) do
            if id ~= crisis.subjectId and type(member) == "table"
                and member.knowledge == "confirmed" then
                known = true
                break
            end
        end
    end
    if not known then return false end
    local due = fearNext[crisis.id]
    if due == nil then
        fearNext[crisis.id] = current + (utility.config("crisisFearFirstDelayMs") or 20000)
        return false
    end
    if current < due or current < (turns[crisis.id] or 0) then return false end
    if not subjectCalm(crisis.subjectId) or utility.call(subject, "isAsleep") == true then
        return false
    end
    local tier = fearTier(level)
    local interval = tier == "late" and (utility.config("crisisFearLateIntervalMs") or 90000)
        or (utility.config("crisisFearIntervalMs") or 150000)
    local jitter = math.abs(tonumber(utility.stableHash(crisis.id .. ":fear:"
        .. tostring(math.floor(current / 1000)))) or 0) % 30000
    fearNext[crisis.id] = current + interval + jitter
    turns[crisis.id] = current + (utility.config("crisisTurnGapMs") or 3500)
    local name = player ~= nil and tostring(utility.nameOf(player) or "") or ""
    return say(subject, "crisis.fear." .. tier, fearFallbacks[tier], {
        string.match(name, "^(%S+)") or "friend",
    })
end

local function advance(crisis, subject, player, medical, current)
    crisis.updatedAt = current
    crisis.infectionLevel = medical.knoxInfected == true and (medical.infectionLevel or 0) or 0
    crisis.biteCount = math.max(crisis.biteCount or 0, medical.bites or 0)
    if crisis.infectionLevel >= (U().config("lastWordsTurningThreshold") or 97)
        and SC.Dialogue and type(SC.Dialogue.sayLastWords) == "function" then
        SC.Dialogue.sayLastWords(subject, "turning", player)
    end
    if crisis.phase ~= "terminal" then fearBeat(crisis, subject, player, current) end
    if crisis.phase ~= "terminal" then
        if current >= (symptomNext[crisis.id] or 0) then
            symptomNext[crisis.id] = current + 5000
            symptomDiscovery(crisis, subject, player, crisis.infectionLevel)
        end
        medicInspection(crisis, subject, player)
    end
    if crisis.phase == "resolved" or crisis.phase == "terminal" then return end
    conversationBeats(crisis, subject, player, current)
    -- A confession waits while the bitten one is still walking over to tell
    -- someone first, and a moment after a friend has pushed for it.
    if (crisis.biteCount or 0) > 0 and crisis.strategy == "confess" and crisis.confideState ~= "pending"
        and current >= crisis.createdAt + 2000
        and current >= finite(crisis.confessAfter, 0) then
        confess(crisis, subject, player)
    end
    local inCamp = atBase(subject)
    if readyToTalk(subject, player) and current >= crisis.deliberateAfter
        and (inCamp or crisis.infectionLevel >= 85) then
        crisis.phase = "deliberating"
        local outcome = chooseOutcome(crisis, subject, player)
        if outcome then applyOutcome(crisis, subject, outcome, player)
        elseif current - crisis.deliberateAfter > (U().config("crisisGatherTimeoutMs") or 20000) then
            applyOutcome(crisis, subject, "watch", player)
        end
    end
end

local lines = {
    protective = "We do not abandon our own. We watch them and keep them safe.",
    compassionate = "Give them a quiet room and a little dignity.",
    pragmatic = "Separate them, keep watch, and make an exit plan.",
    fearful = "They cannot stay among us. It is too dangerous.",
    authoritarian = "We decide this now, before they turn.",
}

local function speakReaction(actor, crisis, member, subject)
    if member.spoken or member.knowledge ~= "confirmed" then return false end
    member.spoken = true
    member.stance = member.stance or stanceFor(actor, crisis.subjectId)
    if subject ~= nil then
        faceWithGesture(actor, subject, stanceEmotes[member.stance] or "signalok")
    end
    say(actor, "crisis." .. tostring(member.stance or "pragmatic"),
        lines[member.stance] or lines.pragmatic)
    if crisis.subjectReplied ~= true and crisis.replyDue == nil then
        crisis.replyDue = now() + (U().config("crisisReplyDelayMs") or 2500)
    end
    return true
end

-- A bystander walks over before saying anything, faces the bitten one and
-- takes a turn: one voice every few seconds. Someone who cannot get there in
-- time says it from where they stand.
local function approachAndReact(actor, id, crisis, member, subject)
    local utility = U()
    local current = now()
    local key = crisis.id .. "|" .. tostring(id)
    walks[key] = walks[key] or current
    local distance = utility.distance(actor, subject)
    local near = distance <= (utility.config("crisisTalkDistance") or 2.2)
    local late = current - walks[key] > (utility.config("crisisGatherTimeoutMs") or 20000)
    local canWalk = SC.Navigation and type(SC.Navigation.request) == "function"
    if crisis.phase == "deliberating" then
        if distance > 3 and not late and canWalk then
            return SC.Navigation.request(actor, utility.squareOf(subject), "walk", {
                action = "crisis_approach", targetSquare = utility.squareOf(subject),
                crisisId = crisis.id,
            })
        end
        if member.spoken == true then return false, "crisis_reacted" end
    elseif member.spoken == true then
        walks[key] = nil
        return false, "crisis_reacted"
    elseif not near and not late and canWalk then
        return SC.Navigation.request(actor, utility.squareOf(subject), "walk", {
            action = "crisis_approach", targetSquare = utility.squareOf(subject),
            crisisId = crisis.id,
        })
    end
    if current < (turns[crisis.id] or 0) then
        if near then utility.stop(actor) end
        return true, "crisis_waiting_turn"
    end
    utility.stop(actor)
    turns[crisis.id] = current + (utility.config("crisisTurnGapMs") or 3500)
    walks[key] = nil
    speakReaction(actor, crisis, member, subject)
    return true, "crisis_reacting"
end

-- The bitten companion walks over to the one it trusts and tells them first:
-- the player hears a confession (or a private word when it would rather
-- hide it); a friend hears it privately and answers a moment later.
local function confideStep(subject, crisis, player)
    local utility = U()
    local confidant = resolveActor(crisis.confidantId, player)
    if confidant == nil or utility.isDead(confidant) then
        crisis.confideState = "abandoned"
        return false, "confidant_unavailable"
    end
    if utility.distance(subject, confidant) > (utility.config("crisisTalkDistance") or 2.2) then
        if not SC.Navigation or type(SC.Navigation.request) ~= "function" then
            return false, "navigation_unavailable"
        end
        return SC.Navigation.request(subject, utility.squareOf(confidant), "walk", {
            action = "crisis_approach", targetSquare = utility.squareOf(confidant),
            crisisId = crisis.id,
        })
    end
    utility.stop(subject)
    local toPlayer = crisis.confidantId == PLAYER_LOCAL
    faceWithGesture(subject, confidant, toPlayer and "comehere" or "undecided")
    crisis.confideState, crisis.confideAt = "done", now()
    if toPlayer and crisis.strategy == "confess" then
        confess(crisis, subject, player)
    elseif toPlayer then
        say(subject, "crisis.confide.player", "Boss. Just you and me. I got bit.")
        discover(crisis, confidant, crisis.confidantId, 100, "confided")
    else
        say(subject, "crisis.confide", "Keep your voice down. I got bit.")
        discover(crisis, confidant, crisis.confidantId, 100, "confided")
        participant(crisis, crisis.confidantId).spoken = true
        crisis.confideReplyDue = now() + (utility.config("crisisConfideReplyMs") or 3000)
    end
    history("confided", {
        crisisId = crisis.id, subjectId = crisis.subjectId, confidantId = crisis.confidantId,
    })
    return true, "crisis_confided"
end

-- Carrying the outcome out is what ends the subject's crisis behaviour.  Without
-- this marker `resolved` plus an acting outcome never became anything else, so a
-- quarantined or exiled companion held decision priority 84 for the rest of the
-- session and never went back to ordinary life.
local function completeOutcome(crisis, reason)
    if crisis.outcomeCompletedAt ~= nil then return true, reason end
    crisis.outcomeCompletedAt = now()
    crisis.routeStartedAt, crisis.routeRetryHour = nil, nil
    changeStage(crisis, "settled", nil)
    history("outcome_completed", {
        crisisId = crisis.id, subjectId = crisis.subjectId,
        outcome = crisis.outcome, reason = reason,
    })
    debugTrace("outcome_completed", crisis, reason)
    return true, reason
end

-- Walking to a quarantine tile or off the base is ordinary navigation and can
-- fail forever (an unreachable zone, a deleted room).  Bound it: the outcome is
-- recorded as carried out either way, because a pathing failure must never cost
-- the player a companion.
local function outcomeRouteExhausted(crisis)
    local limit = U().config("crisisOutcomeTimeoutMs") or 120000
    return now() - finite(crisis.routeStartedAt, now()) > limit
end

local function worldHour()
    local time = type(getGameTime) == "function" and getGameTime() or nil
    local hour = time and select(1, U().call(time, "getWorldAgeHours")) or nil
    return tonumber(hour) or now() / 3600000
end

local function pauseRoute(crisis, reason)
    clearCrisisRuntime(crisis)
    crisis.outcomeCompletedAt, crisis.routeStartedAt = nil, nil
    crisis.routeRetryHour = worldHour() + 3 / 60
    if crisis.outcome == "quarantine" then restrictionFor(crisis, "watch") end
    changeStage(crisis, "route_pending", reason)
    return false, reason
end

-- A fixed offset from the camp core stops being outside the camp the moment the
-- player enlarges it: eighteen tiles from the core of a camp that reaches
-- twenty-five is still indoors, so the exile walked across their own base,
-- arrived, and the outcome completed on its timeout with nobody having left.
-- Step outward along the chosen bearing until the square is genuinely outside
-- the area union, which is the condition exile actually means. The bearing
-- still comes from the survivor's own identity, so two exiles do not queue
-- along the same line.
-- Outside the camp is necessary but not sufficient: the first outside sample
-- can be a tree, a wall, water or a fire. Exile does not go through the
-- follow-goal repair that would nudge an unusable destination aside, so the
-- same bad square was chosen again on every update until the outcome timed out,
-- while a clear square six tiles further on was never looked at.
local function exileSquareUsable(square)
    if square == nil then return false end
    if not U().isSquareFree(square) then return false end
    if SC.Topology ~= nil then
        if type(SC.Topology.squareIsWater) == "function"
            and SC.Topology.squareIsWater(square) then return false end
        if type(SC.Topology.squareHazards) == "function" then
            local hazards = SC.Topology.squareHazards(square)
            if type(hazards) == "table" and (hazards.fire or hazards.explosiveTrap) then
                return false
            end
        end
    end
    return true
end

local function exileDestination(base, id)
    if type(base) ~= "table" or type(base.core) ~= "table" then return nil end
    local preferred = (U().stableHash(id) % 2 == 0) and 1 or -1
    local fallback
    -- The survivor's own identity still picks which way they go first, so two
    -- exiles do not file along the same line; the other bearing is only tried
    -- when the first offers nowhere to stand.
    for _, sign in ipairs({ preferred, -preferred }) do
        for distance = 18, 72, 6 do
            local square = U().gridSquare(base.core.x + sign * distance,
                base.core.y + 12, base.core.z)
            if square ~= nil then
                local outside = SC.BaseLife == nil
                    or type(SC.BaseLife.isInside) ~= "function"
                    or not SC.BaseLife.isInside(square)
                if outside then
                    if exileSquareUsable(square) then return square end
                    fallback = fallback or square
                end
            end
        end
    end
    return fallback
end
Crisis._exileDestinationForTests = exileDestination
Crisis._exileSquareUsableForTests = exileSquareUsable
local function updateResolvedActor(actor, id, crisis, subject)
    if id ~= crisis.subjectId then return false, "crisis_observer" end
    local outcome = crisis.outcome
    if outcome == "quarantine" then
        local target = SC.BaseLife and SC.BaseLife.zoneCenter("quarantine")
        local square = target and U().loadedSquare(target) or nil
        if not target then return pauseRoute(crisis, "quarantine_area_missing") end
        if not square then return pauseRoute(crisis, "quarantine_area_unloaded") end
        local _, _, actorZ = U().position(actor)
        local _, _, targetZ = U().position(square)
        if actorZ ~= targetZ or U().distance(actor, square) > 1.5 then
            crisis.routeStartedAt = crisis.routeStartedAt or now()
            if outcomeRouteExhausted(crisis) then return pauseRoute(crisis, "quarantine_unreachable") end
            if not SC.Navigation then return pauseRoute(crisis, "navigation_unavailable") end
            local accepted, reason = SC.Navigation.request(actor, square, "walk", {
                action = "move_to_quarantine", targetSquare = square,
                crisisId = crisis.id,
            })
            if accepted ~= true then return pauseRoute(crisis, "quarantine_unreachable") end
            changeStage(crisis, "moving", nil)
            return accepted, reason
        end
        restrictionFor(crisis, "quarantine")
        return completeOutcome(crisis, "quarantined")
    end
    if outcome == "exile" or outcome == "self_exile" then
        local base = SC.BaseLife and SC.BaseLife.active()
        if not base then return pauseRoute(crisis, "exile_route_unavailable") end
        if SC.BaseLife.isInside(actor) then
            local target = exileDestination(base, id)
            if target and SC.Navigation then
                crisis.routeStartedAt = crisis.routeStartedAt or now()
                if outcomeRouteExhausted(crisis) then return pauseRoute(crisis, "exile_route_unavailable") end
                local accepted, reason = SC.Navigation.request(actor, target, "walk", {
                    action = "leave_base", targetSquare = target,
                    crisisId = crisis.id,
                })
                if accepted ~= true then return pauseRoute(crisis, "exile_route_unavailable") end
                changeStage(crisis, "moving", nil)
                return accepted, reason
            end
            -- Still inside, with nowhere to send them. That is a bounded
            -- failure, not a completed exile: recording someone as exiled while
            -- they are standing in the camp is the defect, not the timeout.
            return pauseRoute(crisis, "exile_route_unavailable")
        end
        return completeOutcome(crisis, "exiled")
    end
    if outcome == "mercy" or outcome == "self_sacrifice" then
        if now() < crisis.irreversibleAfter or crisis.finalAuthorized ~= true then
            return true, "final_outcome_awaiting_authorization"
        end
        if outcome == "mercy" or isPlayerSubject(crisis.subjectId) then
            return false, "final_outcome_awaiting_executor"
        end
        if SC.NativeActions and type(SC.NativeActions.performEndOfLife) == "function" then
            local ok, reason = SC.NativeActions.performEndOfLife(actor, outcome, subject)
            if ok then finalActors[crisis.id], crisis.finalStarted = actor, true end
            -- performEndOfLife takes several calls: an accepted first dispatch
            -- only reports that the attack started, and a later poll runs the
            -- end-of-life step. Treating the start as the finish archived the
            -- crisis and cleared its authorization while the native record was
            -- still pending -- and a terminal crisis asks for no further
            -- attention, so nothing was left to drive it to completion.
            -- Terminalize on an observed death, as the executor-side branch
            -- beside this one already does.
            if ok and U().isDead(subject or actor) then
                enterTerminal(crisis, "final_action")
            end
            return ok == true, reason
        end
        return false, "native_final_action_unavailable"
    end
    if outcome == "bleach" then
        if now() < crisis.irreversibleAfter or crisis.finalAuthorized ~= true then
            return true, "final_outcome_awaiting_authorization"
        end
        local native = SC.NativeActions
        if not native or type(native.performCrisisBleach) ~= "function" then
            return false, "native_bleach_drink_unavailable"
        end
        local item = type(native.findCrisisBleach) == "function"
            and native.findCrisisBleach(actor) or nil
        local ok, reason = native.performCrisisBleach(actor, item)
        if ok then finalActors[crisis.id], crisis.finalStarted = actor, true end
        if ok and reason == "bleach_consumed" then
            completeOutcome(crisis, reason)
        end
        if ok and U().isDead(subject or actor) then
            enterTerminal(crisis, "bleach_poisoning")
        end
        return ok == true, reason
    end
    return true, "watched"
end
Crisis._updateResolvedActorForTests = updateResolvedActor

-- Observations were the one collection nobody ever removed from: a row was
-- written for every actor ever assessed and kept forever. A long game grew a
-- document larger than the module's own export budget, and a failed export
-- does not lose a crisis -- it aborts the whole mod save transaction. Keep
-- what a live decision still needs (this pulse's actors and every crisis
-- subject, which carries the post-release baseline) and bound the rest by age
-- and by count.
local function pruneObservations(seen, current)
    local observations, keep = ensure().observations, {}
    if type(seen) == "table" then
        for id in pairs(seen) do keep[id] = true end
    end
    for _, crisis in pairs(ensure().crises) do
        if type(crisis) == "table" and type(crisis.subjectId) == "string" then
            keep[crisis.subjectId] = true
        end
    end
    local ttl = configuredLimit("infectionCrisisObservationTtlMs", 1800000)
    local expendable, total = {}, 0
    for id, observation in pairs(observations) do
        total = total + 1
        if not keep[id] then
            local seenAt = finite(type(observation) == "table" and observation.seenAt, 0)
            if ttl > 0 and current - seenAt > ttl then
                observations[id] = nil
                total = total - 1
            else
                expendable[#expendable + 1] = { id = id, seenAt = seenAt }
            end
        end
    end
    local limit = observationLimit()
    if total <= limit then return total end
    table.sort(expendable, function(a, b)
        if a.seenAt == b.seenAt then return a.id < b.id end
        return a.seenAt < b.seenAt
    end)
    for _, row in ipairs(expendable) do
        if total <= limit then break end
        observations[row.id] = nil
        total = total - 1
    end
    return total
end

local characterSerial = 0
local characterTokens = setmetatable({}, { __mode = "k" })

-- A local character's own identity, kept in that character's mod data so it
-- survives saves and can never be inherited by the replacement character
-- created after a death.
local function characterToken(player)
    if player == nil then return nil end
    local cached = characterTokens[player]
    if cached ~= nil then return cached end
    local data = U().modData(player)
    if type(data) ~= "table" then return nil end
    local token = data.SC_CrisisCharacter
    if type(token) ~= "string" or token == "" then
        characterSerial = characterSerial + 1
        token = "c" .. tostring(math.floor(finite(now(), 0))) .. "-"
            .. tostring(characterSerial) .. "-"
            .. tostring(U().stableHash(tostring(U().nameOf(player) or "survivor")))
        data.SC_CrisisCharacter = token
    end
    characterTokens[player] = token
    return token
end

-- Every local character answers to "player:local", so a dead character's
-- retained crisis was handed to its replacement as that replacement's own
-- active crisis, and the new infection could never open one. When the
-- character behind that identity changes, the predecessor's records are
-- retired under a generational identity of their own and the observation
-- baseline is dropped, so the newcomer starts from nothing.
local function rotatePlayerIdentity(player)
    local token = characterToken(player)
    if token == nil then return false end
    local document = ensure()
    if type(document.playerToken) ~= "string" or document.playerToken == "" then
        document.playerToken = token
        return false
    end
    if document.playerToken == token then return false end
    local generation = math.max(0, math.floor(finite(document.playerGeneration, 0))) + 1
    local retiredId = PLAYER_LOCAL .. "#" .. tostring(generation)
    document.playerGeneration, document.playerToken = generation, token
    for _, crisis in pairs(document.crises) do
        if type(crisis) == "table" and crisis.subjectId == PLAYER_LOCAL then
            crisis.subjectId = retiredId
            if type(crisis.participants) == "table"
                and crisis.participants[PLAYER_LOCAL] ~= nil then
                crisis.participants[retiredId] = crisis.participants[PLAYER_LOCAL]
                crisis.participants[PLAYER_LOCAL] = nil
            end
            enterTerminal(crisis, "character_replaced")
        end
    end
    document.observations[PLAYER_LOCAL] = nil
    history("character_replaced", { subjectId = retiredId, generation = generation })
    return true
end

function Crisis.pulse(player, current)
    player = mainPlayer() or player
    current = finite(current, now())
    rotatePlayerIdentity(player)
    local seen = {}
    for _, actor in ipairs(livingActors(player)) do
        local id = actorId(actor, player)
        local medical = assess(actor)
        if id and medical then
            if actor ~= player then Crisis.updateLateSymptoms(actor, medical, current) end
            seen[id] = true
            local prior = ensure().observations[id] or { bites = 0, infected = false }
            local crisis = activeForSubject(id)
            -- A crisis the player explicitly released must not reopen for the
            -- same infection on the very next pulse. The flag clears by itself
            -- once the subject is no longer infected, so a later infection is
            -- free to raise a new crisis.
            local released = prior.released == true and medical.knoxInfected == true
            if (medical.bites or 0) > (prior.bites or 0) and not crisis then
                crisis = newCrisis(actor, id, medical, player)
                debugTrace("opened", crisis, "new bite")
            elseif not crisis and not released and medical.knoxInfected
                and (medical.infectionLevel or 0) >= 20 then
                crisis = newCrisis(actor, id, medical, player, "symptoms")
                debugTrace("opened", crisis, "infection underway")
            end
            if crisis then advance(crisis, actor, player, medical, current) end
            ensure().observations[id] = {
                bites = medical.bites or 0, infected = medical.knoxInfected == true,
                infectionLevel = medical.infectionLevel or 0, seenAt = current,
                released = released or nil,
            }
        end
    end
    for _, crisis in pairs(ensure().crises) do
        local open = crisis.phase ~= "terminal" and crisis.phase ~= "closed"
        local subject, gone, record
        if open then subject, gone, record = pulseSubject(crisis.subjectId, player) end
        if restoredPending then
            local base = SC.BaseLife
            local restriction = base and base.restriction and base.restriction(crisis.subjectId)
            local expected = crisis.effectiveRestriction
                or (crisis.outcome == "quarantine" and "quarantine")
                or ((crisis.outcome == "exile" or crisis.outcome == "self_exile") and "exiled")
                or ((crisis.outcome == "watch" or crisis.outcome == "bleach") and "watch")
            -- Only adopt a legacy restriction supported by this subject's saved verdict.
            if restriction and restriction == expected and base.restrictionOwner
                and base.restrictionOwner(crisis.subjectId) == nil then
                restrictionFor(crisis, restriction, record)
            end
        end
        if open then
            if subject and liveCommands(subject) and liveCommands(subject).order == "dismissed" then
                Crisis.release(crisis.id, "dismissed")
            elseif gone or subject and U().isDead(subject) then
                local outcome = crisis.outcome
                local reason = gone and "subject_gone" or "subject_died"
                enterTerminal(crisis, reason, current, subject or false, record)
                history(reason, {
                    crisisId = crisis.id, subjectId = crisis.subjectId,
                    outcome = outcome,
                })
            elseif subject and crisis.phase == "resolved" then
                if crisis.outcome == "quarantine" then
                    local target = SC.BaseLife and SC.BaseLife.zoneCenter("quarantine")
                    local key = target and tostring(target.x) .. ":" .. tostring(target.y)
                        .. ":" .. tostring(target.z or 0) or "missing"
                    if crisis.routeTargetKey ~= key then
                        crisis.routeTargetKey, crisis.routeRetryHour = key, nil
                    end
                    local square = target and U().loadedSquare(target)
                    local _, _, subjectZ = U().position(subject)
                    local _, _, targetZ = U().position(square)
                    if crisis.outcomeCompletedAt and (not square or subjectZ ~= targetZ
                        or U().distance(subject, square) > 1.5) then
                        pauseRoute(crisis, square and "quarantine_unreachable" or "quarantine_area_missing")
                    elseif not square and crisis.stage ~= "route_pending" then
                        pauseRoute(crisis, target and "quarantine_area_unloaded" or "quarantine_area_missing")
                    end
                end
                if crisis.stage == "route_pending" and (not crisis.routeRetryHour
                    or worldHour() >= crisis.routeRetryHour) then
                    crisis.routeRetryHour, crisis.routeStartedAt = nil, nil
                    changeStage(crisis, "moving", nil)
                end
                if not crisis.outcomeCompletedAt and crisis.stage ~= "route_pending"
                    and (crisis.outcome == "quarantine" or crisis.outcome == "exile" or crisis.outcome == "self_exile") then
                    if not readyToTalk(subject, player) then
                        changeStage(crisis, "waiting_safe", "waiting_for_safety")
                    elseif crisis.stage == "waiting_safe" then
                        changeStage(crisis, "moving", nil)
                    end
                end
                if crisis.finalAuthorized and crisis.outcome == "mercy"
                    and (not resolveActor(crisis.executorId, player)
                        or U().isDead(resolveActor(crisis.executorId, player))) then
                    clearAuthorization(crisis)
                    clearCrisisRuntime(crisis)
                    changeStage(crisis, "awaiting_authorization", "mercy_executor_unavailable")
                end
                if crisis.finalAuthorized and (crisis.authorizedRevision ~= crisis.decisionRevision
                    or current - finite(crisis.finalAuthorizedAt, 0) > (U().config("crisisOutcomeTimeoutMs") or 120000)) then
                    clearAuthorization(crisis)
                    clearCrisisRuntime(crisis)
                    changeStage(crisis, "awaiting_authorization", "authorization_expired")
                end
            end
        else
            clearCrisisRestriction(crisis)
        end
    end
    restoredPending = false
    pruneObservations(seen, current)
    return true, seen
end

-- What a crisis still asks of one person, and how urgently. The bitten
-- companion lives normally until the group decides; then it follows the
-- outcome (quarantine, exile, or waiting on a final act), except "watch",
-- which is ordinary life under watch. Everyone else reacts once when they
-- learn of it and gathers while the group deliberates; the authorized
-- executor acts. A crisis whose subject died or turned asks nothing.
local actingOutcomes = {
    quarantine = true, exile = true, self_exile = true, mercy = true, self_sacrifice = true,
    bleach = true,
}

local function intentPriority(crisis, id, actor, player, snapshot)
    if crisis.phase == "terminal" or crisis.phase == "closed" then return 0 end
    local utility = U()
    if not readyToTalk(actor, player, snapshot) then return 0 end
    if crisis.subjectId == id then
        if crisis.phase == "discovered" and crisis.confideState == "pending" then
            local confidant = resolveActor(crisis.confidantId, player)
            if confidant == nil or not readyToTalk(actor, player, snapshot)
                or utility.distance(actor, confidant) > (utility.config("crisisConfideRadius") or 25) then
                return 0
            end
            return 60
        end
        -- Once the outcome has actually been carried out the subject lives
        -- ordinary life again, under whatever restriction the outcome left.
        if crisis.phase ~= "resolved" or not actingOutcomes[crisis.outcome]
            or crisis.outcomeCompletedAt ~= nil or crisis.stage == "route_pending"
            or crisis.finalEffectUncertain then return 0 end
        if crisis.outcome == "mercy" then return 0 end
        if crisis.outcome == "bleach" or crisis.outcome == "self_sacrifice" then
            if not crisis.finalAuthorized or isPlayerSubject(crisis.subjectId) then return 0 end
        end
        -- Safe withdrawal must beat the generic distant-combat candidate (72),
        -- which can have no credible target. Immediate threats are gated above;
        -- active care, urgent needs, sleep and boarding still take precedence.
        return 78
    end
    local member = crisis.participants[id]
    if not member then return 0 end
    if crisis.finalAuthorized and crisis.outcome == "mercy" and crisis.executorId == id then
        local subject = resolveActor(crisis.subjectId, player)
        if subject and readyToTalk(subject, player) and crisis.authorizedRevision == crisis.decisionRevision then
            return 78
        end
        return 0
    end
    if member.knowledge ~= "confirmed" then return 0 end
    local talking = crisis.phase == "deliberating"
        or (crisis.phase ~= "resolved" and member.spoken ~= true)
    if not talking or member.spoken == true then return 0 end
    local subject = resolveActor(crisis.subjectId, player)
    if subject == nil
        or utility.distance(actor, subject) > (utility.config("crisisGatherRadius") or 20) then
        return 0
    end
    return 60
end

SC.DecisionCandidateOffers = SC.DecisionCandidateOffers or {}
function SC.DecisionCandidateOffers.InfectionCrisis(context, _, scoreField)
    local actor, player, snapshot = context.actor, context.player, context.snapshot
    if SC.InfectionCrisis and type(SC.InfectionCrisis.intentFor) == "function" then
        local crisis = SC.InfectionCrisis.intentFor(actor, player, snapshot)
        local priorityField = scoreField.infection_crisis
        if crisis and crisis[priorityField] and crisis[priorityField] > 0 then
            return "infection_crisis", crisis[priorityField], crisis
        end
    end
end

function Crisis.intentFor(actor, player, snapshot)
    local id = actorId(actor, player)
    if not id then return nil end
    local best
    for _, crisis in pairs(ensure().crises) do
        local priority = intentPriority(crisis, id, actor, player, snapshot)
        if priority > 0 and (best == nil or priority > best.priority) then
            best = {
                crisisId = crisis.id, phase = crisis.phase, outcome = crisis.outcome,
                subjectId = crisis.subjectId, priority = priority,
            }
        end
    end
    return best
end

function Crisis.updateActor(actor, player, snapshot)
    player = mainPlayer() or player
    local intent = Crisis.intentFor(actor, player, snapshot)
    if not intent or intent.priority <= 0 then return false, "no_crisis_intent" end
    local crisis = ensure().crises[intent.crisisId]
    if not crisis then return false, "crisis_missing" end
    local id = actorId(actor, player)
    local subject = resolveActor(crisis.subjectId, player)
    if not subject then return false, "crisis_subject_unavailable" end
    if U().isDead(subject) then enterTerminal(crisis, "subject_died"); return false, "subject_died" end
    local member = participant(crisis, id)
    if id ~= crisis.subjectId then
        if crisis.phase == "resolved" and crisis.outcome == "mercy"
            and crisis.finalAuthorized and crisis.executorId == id then
            local ok, reason
            if SC.NativeActions and SC.NativeActions.performEndOfLife then
                ok, reason = SC.NativeActions.performEndOfLife(actor, "mercy", subject)
                if ok then finalActors[crisis.id], crisis.finalStarted = actor, true end
            end
            if ok and U().isDead(subject) then
                enterTerminal(crisis, "mercy_executed")
                if SC.Diary and type(SC.Diary.noteMercyKilling) == "function" then
                    pcall(SC.Diary.noteMercyKilling, actor, crisis)
                end
            end
            if ok ~= true then
                clearAuthorization(crisis)
                clearCrisisRuntime(crisis)
                changeStage(crisis, "awaiting_authorization", reason or "native_final_action_unavailable")
            end
            return ok == true, reason or "native_final_action_unavailable"
        end
        return approachAndReact(actor, id, crisis, member, subject)
    end
    if crisis.phase == "discovered" and crisis.confideState == "pending" then
        return confideStep(actor, crisis, player)
    end
    local accepted, reason = updateResolvedActor(actor, id, crisis, subject)
    if accepted ~= true and crisis.finalAuthorized then
        clearAuthorization(crisis)
        clearCrisisRuntime(crisis)
        changeStage(crisis, "awaiting_authorization", reason)
    end
    return accepted, reason
end

local function playerMayDecide(crisis, expectedRevision, confirmed)
    if expectedRevision ~= nil and expectedRevision ~= (crisis.decisionRevision or 0) then
        return false, "crisis_decision_changed"
    end
    local player = mainPlayer()
    if not player then return false, "crisis_not_known_to_player" end
    local member = crisis.participants[actorId(player, player)]
    if not member or member.knowledge == "unaware" then return false, "crisis_not_known_to_player" end
    if confirmed and member.knowledge ~= "confirmed" then return false, "bite_not_confirmed" end
    return true
end

function Crisis.authorize(crisisId, outcome, expectedRevision)
    local crisis = ensure().crises[crisisId]
    if not crisis or crisis.phase ~= "resolved" then return false, "crisis_not_resolved" end
    local allowed, why = playerMayDecide(crisis, expectedRevision, true)
    if not allowed then return false, why end
    if isPlayerSubject(crisis.subjectId) then return false, "player_final_outcome_is_never_automated" end
    if crisis.finalEffectUncertain or crisis.outcomeCompletedAt then return false, "final_action_needs_review" end
    if outcome ~= nil and crisis.outcome ~= outcome then return false, "outcome_mismatch" end
    if crisis.outcome ~= "mercy" and crisis.outcome ~= "self_sacrifice"
        and crisis.outcome ~= "bleach" then
        return false, "outcome_not_irreversible"
    end
    if now() < crisis.irreversibleAfter then return false, "safety_delay_active" end
    local subject = resolveActor(crisis.subjectId, mainPlayer())
    if not subject or U().isDead(subject) then return false, "crisis_subject_unavailable" end
    if crisis.outcome == "mercy" then
        local executor = resolveActor(crisis.executorId, mainPlayer())
        if not executor or executor == mainPlayer() or U().isDead(executor) then
            return false, "mercy_executor_unavailable"
        end
    end
    for _, other in pairs(ensure().crises) do
        if other ~= crisis and other.finalAuthorized and (other.subjectId == crisis.subjectId
            or crisis.executorId ~= nil and (other.subjectId == crisis.executorId
                or other.executorId == crisis.executorId)
            or other.executorId ~= nil and other.executorId == crisis.subjectId) then
            return false, "crisis_actor_busy"
        end
    end
    if crisis.outcome == "bleach" then
        local subject = resolveActor(crisis.subjectId,
            type(getPlayer) == "function" and getPlayer() or nil)
        if not subject or not SC.NativeActions
            or type(SC.NativeActions.findCrisisBleach) ~= "function"
            or not SC.NativeActions.findCrisisBleach(subject) then
            return false, "bleach_missing"
        end
    end
    crisis.finalAuthorized, crisis.finalAuthorizedAt = true, now()
    crisis.authorizedRevision = crisis.decisionRevision or 0
    changeStage(crisis, "awaiting_safe_execution", nil)
    history("final_authorized", { crisisId = crisis.id, outcome = crisis.outcome })
    return true, crisis
end

function Crisis.choose(crisisId, outcome, expectedRevision)
    local crisis = ensure().crises[crisisId]
    if not crisis then return false, "unknown_crisis" end
    local allowed, why = playerMayDecide(crisis, expectedRevision,
        outcome == "mercy" or outcome == "bleach" or outcome == "self_sacrifice")
    if not allowed then return false, why end
    -- A resolved crisis may be re-decided.  The companions vote among themselves
    -- when the deliberation timer expires, and before this the player could only
    -- watch the result: the outcome buttons disappeared the moment the group had
    -- chosen.  Only an authorized irreversible act, or a crisis that has already
    -- ended, is final.
    if crisis.phase == "terminal" or crisis.phase == "closed" then
        return false, "crisis_already_closed"
    end
    if crisis.finalAuthorized == true then
        return false, "final_action_already_authorized"
    end
    if not Crisis.OUTCOMES[outcome] then return false, "invalid_outcome" end
    if (outcome == "mercy" or outcome == "bleach" or outcome == "self_sacrifice")
        and isPlayerSubject(crisis.subjectId) then
        return false, "player_final_outcome_is_never_automated"
    end
    local player = mainPlayer()
    if player then
        local knowledge = crisis.participants[actorId(player, player)]
        if crisis.subjectId ~= actorId(player, player)
            and (not knowledge or knowledge.knowledge == "unaware") then
            return false, "crisis_not_known_to_player"
        end
        if (outcome == "mercy" or outcome == "bleach")
            and crisis.subjectId ~= actorId(player, player)
            and knowledge.knowledge ~= "confirmed" then
            return false, "bite_not_confirmed"
        end
    end
    local subject = resolveActor(crisis.subjectId, player)
    if not subject or U().isDead(subject) then return false, "crisis_subject_unavailable" end
    if outcome == "bleach" then
        if (crisis.infectionLevel or 0) < 90 then
            return false, "bleach_only_when_turning"
        end
        local native = SC.NativeActions
        if not native or type(native.findCrisisBleach) ~= "function" then
            return false, "native_bleach_drink_unavailable"
        end
        local item = native.findCrisisBleach(subject)
        local fromPlayer = false
        if not item and player and U().distance(player, subject) <= 3 then
            item = native.findCrisisBleach(player)
            fromPlayer = item ~= nil
        end
        if not item then return false, "bleach_missing" end
        if profileChoice(subject, crisis.subjectId,
            { "accept", "accept", "accept", "decline" }, "bleach-consent") == "decline" then
            say(subject, "crisis.bleach.decline", "No. I want another way.")
            history("bleach_declined", {
                crisisId = crisis.id, subjectId = crisis.subjectId,
            })
            return false, "bleach_declined"
        end
        if fromPlayer then
            local source = select(1, U().call(item, "getContainer"))
            if not source or not U().transferItem(source, U().inventory(subject), item) then
                return false, "bleach_transfer_failed"
            end
        end
        say(subject, "crisis.bleach.accept", "All right. Let me do it myself.")
    end
    if outcome == "mercy" then
        crisis.executorId = nil
        for id, member in pairs(crisis.participants) do
            local candidate = resolveActor(id, player)
            if id ~= crisis.subjectId and candidate and candidate ~= player
                and not U().isDead(candidate) and member.knowledge == "confirmed" then
                crisis.executorId = id
                if member.stance == "authoritarian" or member.stance == "pragmatic" then break end
            end
        end
        if not crisis.executorId then return false, "mercy_executor_unavailable" end
    end
    applyOutcome(crisis, subject, outcome, player)
    return true, crisis
end

-- The player's way out of a crisis that has served its purpose: lift the
-- restriction, close the record, and give the companion its ordinary duties
-- back. Watch still confines ordinary duties to indoors; release removes this
-- crisis's restriction altogether and restores the survivor's normal orders.
-- An irreversible act that already happened cannot be undone.
function Crisis.release(crisisId, reason, expectedRevision)
    local crisis = ensure().crises[crisisId]
    if not crisis then return false, "unknown_crisis" end
    if crisis.phase == "terminal" then return false, "crisis_already_terminal" end
    if crisis.phase == "closed" then return true, crisis end
    if expectedRevision ~= nil and expectedRevision ~= (crisis.decisionRevision or 0) then
        return false, "crisis_decision_changed"
    end
    local cleared, clearReason = clearCrisisRuntime(crisis)
    if not cleared then return false, clearReason end
    crisis.phase, crisis.outcome = "closed", nil
    clearAuthorization(crisis)
    crisis.executorId = nil
    crisis.outcomeCompletedAt, crisis.closedAt = now(), now()
    archiveCrisis(crisis)
    clearCrisisRestriction(crisis)
    crisis.decisionRevision = (crisis.decisionRevision or 0) + 1
    changeStage(crisis, "ended", nil)
    -- Re-baseline the subject so the very same infection does not re-open a new
    -- crisis on the next pulse. A fresh bite still does, and so does a later
    -- infection once this one has cleared.
    local observation = ensure().observations[crisis.subjectId]
    if type(observation) == "table" then observation.released = true end
    history("released", {
        crisisId = crisis.id, subjectId = crisis.subjectId,
        reason = cleanText(reason, "player_released", 48),
    })
    debugTrace("released", crisis, reason or "player_released")
    return true, crisis
end

function Crisis.actorDied(id)
    if type(id) ~= "string" then return false end
    for _, crisis in pairs(ensure().crises) do
        if crisis.subjectId == id and crisis.phase ~= "closed" and crisis.phase ~= "terminal" then
            enterTerminal(crisis, "subject_died")
        elseif crisis.executorId == id and crisis.finalAuthorized then
            clearAuthorization(crisis)
            clearCrisisRuntime(crisis)
            changeStage(crisis, "awaiting_authorization", "mercy_executor_unavailable")
        end
    end
end

function Crisis.retry(crisisId, expectedRevision)
    local crisis = ensure().crises[crisisId]
    if not crisis or crisis.stage ~= "route_pending" then return false, "crisis_not_pending" end
    if expectedRevision ~= nil and expectedRevision ~= (crisis.decisionRevision or 0) then
        return false, "crisis_decision_changed"
    end
    crisis.routeRetryHour, crisis.routeStartedAt = nil, nil
    changeStage(crisis, "moving", nil)
    return true
end

function Crisis.acknowledge(crisisId, revision)
    local crisis = ensure().crises[crisisId]
    if not crisis or revision ~= crisis.noticeRevision then return false, "crisis_decision_changed" end
    crisis.acknowledgedRevision = revision
    return true
end

function Crisis.summary(viewer)
    viewer = viewer or mainPlayer()
    local viewerId = actorId(viewer, mainPlayer() or viewer)
    local result = { active = 0, rows = {}, history = {} }
    local visibleHistory = {}
    for _, crisis in pairs(ensure().crises) do
        local knowledge = viewerId and crisis.participants[viewerId] or nil
        local knownToViewer = crisis.subjectId == viewerId
            or viewerId == PLAYER_LOCAL and crisis.playerKnew == true
            or (knowledge and knowledge.knowledge ~= "unaware")
        -- A private self-exile is still visible in camp staffing. Without a
        -- matching crisis row there is no way to recall that resident, even
        -- though the restriction keeps refusing their work orders.
        local restriction = SC.BaseLife and type(SC.BaseLife.restriction) == "function"
            and SC.BaseLife.restriction(crisis.subjectId) or nil
        local visibleForRestriction = restriction ~= nil and SC.BaseLife
            and type(SC.BaseLife.resident) == "function"
            and SC.BaseLife.resident(crisis.subjectId) ~= nil
        local visible = knownToViewer or visibleForRestriction
        if knownToViewer then visibleHistory[crisis.id] = true end
        -- A resolved crisis -- the subject died/turned ("terminal") or its fate was
        -- decided ("closed") -- is no longer an ongoing crisis and must not linger in
        -- the active list (playtest: dead companions still shown under infection
        -- crises). Its record stays in history for the record.
        if visible and crisis.phase ~= "terminal" and crisis.phase ~= "closed" then
            result.active = result.active + 1
            result.rows[#result.rows + 1] = {
                id = crisis.id, subjectId = crisis.subjectId, subjectName = crisis.subjectName,
                subjectIsPlayer = crisis.subjectId == PLAYER_LOCAL,
                phase = crisis.phase,
                outcome = knownToViewer and crisis.outcome or nil,
                finalAuthorized = knownToViewer and crisis.finalAuthorized == true or false,
                knownToViewer = knownToViewer == true, restriction = restriction,
                knowledge = knownToViewer and (knowledge and knowledge.knowledge or "confirmed") or "unaware",
                stage = knownToViewer and (crisis.stage or crisis.phase) or "restricted",
                pendingReason = not knownToViewer and "private_camp_decision" or crisis.pendingReason,
                decisionRevision = crisis.decisionRevision or 0,
                noticeRevision = crisis.noticeRevision or 1,
                unread = knownToViewer and crisis.acknowledgedRevision ~= (crisis.noticeRevision or 1) or false,
                canRetry = crisis.stage == "route_pending",
                canAuthorize = knownToViewer and not crisis.finalEffectUncertain
                    and not crisis.outcomeCompletedAt and not crisis.finalAuthorized
                    and crisis.phase == "resolved" and (crisis.outcome == "mercy"
                        or crisis.outcome == "self_sacrifice" or crisis.outcome == "bleach")
                    and not isPlayerSubject(crisis.subjectId),
                canOfferBleach = knownToViewer and (crisis.infectionLevel or 0) >= 90
                    and knowledge and knowledge.knowledge == "confirmed" or false,
                urgent = knownToViewer and (crisis.outcome == "mercy" or crisis.outcome == "self_sacrifice"
                    or crisis.outcome == "bleach") or false,
                evidence = knownToViewer and (knowledge and knowledge.knowledge == "confirmed"
                    and "reported_bite" or "observed_symptoms") or nil,
                retryRemainingMs = crisis.routeRetryHour
                    and math.max(0, (crisis.routeRetryHour - worldHour()) * 3600000) or 0,
            }
        end
    end
    table.sort(result.rows, function(a, b) return a.id < b.id end)
    for _, entry in ipairs(ensure().history) do
        if visibleHistory[entry.crisisId] then
            local copy = documentCopy(entry, 3)
            -- Private intentions and the internal disease reading are never player reports.
            copy.strategy, copy.infectionLevel = nil, nil
            result.history[#result.history + 1] = copy
        end
    end
    return result
end

local function normalize(source)
    if type(source) ~= "table" then return emptyDocument() end
    local copy = documentCopy(source, 8)
    if type(copy) ~= "table" then return emptyDocument() end
    copy.version = Crisis.VERSION
    copy.nextSerial = math.max(1, math.floor(finite(copy.nextSerial, 1)))
    copy.playerToken = type(copy.playerToken) == "string" and copy.playerToken ~= ""
        and string.sub(copy.playerToken, 1, 96) or nil
    copy.playerGeneration = math.max(0, math.floor(finite(copy.playerGeneration, 0)))
    copy.crises = type(copy.crises) == "table" and copy.crises or {}
    copy.observations = type(copy.observations) == "table" and copy.observations or {}
    for _, observation in pairs(copy.observations) do
        if type(observation) == "table" then
            observation.released = observation.released == true or nil
        end
    end
    copy.history = type(copy.history) == "table" and copy.history or {}
    for id, crisis in pairs(copy.crises) do
        if type(id) ~= "string" or type(crisis) ~= "table" or crisis.id ~= id
            or type(crisis.subjectId) ~= "string" then copy.crises[id] = nil
        else
            local phases = { discovered = true, deliberating = true, resolved = true,
                terminal = true, closed = true }
            local strategies = { conceal = true, confess = true, self_exile = true }
            crisis.phase = phases[crisis.phase] and crisis.phase or "discovered"
            crisis.strategy = strategies[crisis.strategy] and crisis.strategy or "conceal"
            crisis.outcome = Crisis.OUTCOMES[crisis.outcome] and crisis.outcome or nil
            crisis.participants = type(crisis.participants) == "table" and crisis.participants or {}
            crisis.evidence = type(crisis.evidence) == "table" and crisis.evidence or {}
            crisis.artifacts = type(crisis.artifacts) == "table" and crisis.artifacts or {}
            crisis.decisionRevision = math.max(0, math.floor(finite(crisis.decisionRevision, 0)))
            crisis.noticeRevision = math.max(1, math.floor(finite(crisis.noticeRevision, 1)))
            if crisis.progressVersion ~= 2 and crisis.phase == "resolved"
                and (crisis.outcome == "quarantine" or crisis.outcome == "exile" or crisis.outcome == "self_exile") then
                crisis.outcomeCompletedAt, crisis.routeStartedAt = nil, nil
                crisis.stage = "moving"
            end
            crisis.progressVersion = 2
            -- Native action handles do not survive loading. An uncertain physical
            -- effect needs inspection, never an automatically replayed dose/shot.
            if crisis.finalAuthorized == true then
                crisis.finalEffectUncertain = crisis.finalStarted == true or nil
                crisis.finalAuthorized = false
                crisis.stage = "awaiting_authorization"
                crisis.pendingReason = crisis.finalEffectUncertain and "final_action_needs_review" or "authorization_expired"
            end
            crisis.finalAuthorized = crisis.finalAuthorized == true
                and crisis.phase == "resolved"
                and (crisis.outcome == "mercy" or crisis.outcome == "self_sacrifice"
                    or crisis.outcome == "bleach")
            -- Additive, normalized: a completion stamp only means anything on a
            -- resolved crisis, and a non-finite one is dropped rather than
            -- restored as a value the phase checks cannot compare.
            if crisis.phase ~= "resolved" or not finiteNumber(crisis.outcomeCompletedAt) then
                crisis.outcomeCompletedAt = nil
            end
            if not finiteNumber(crisis.closedAt) then crisis.closedAt = nil end
        end
    end
    return copy
end

local function restoreFailure(path, detail)
    return false, "invalid infection crisis state at " .. tostring(path) .. ": " .. tostring(detail)
end

local function denseArray(value, path, maximum)
    return SC.StableValue.denseArray(value, path, restoreFailure, maximum)
end

local phases = { discovered = true, deliberating = true, resolved = true,
    terminal = true, closed = true }
local strategies = { conceal = true, confess = true, self_exile = true }
local knowledgeValues = { unaware = true, suspected = true, confirmed = true }
local stanceValues = { protective = true, pragmatic = true, fearful = true,
    compassionate = true, authoritarian = true }

local function validateCrisis(crisis, id, path)
    if type(crisis) ~= "table" or type(id) ~= "string" or id == ""
        or crisis.id ~= id or type(crisis.subjectId) ~= "string" or crisis.subjectId == "" then
        return restoreFailure(path, "invalid crisis identity")
    end
    if not phases[crisis.phase] then return restoreFailure(path .. ".phase", "invalid phase") end
    for _, key in ipairs({ "playerKnew", "finalStarted", "finalEffectUncertain" }) do
        if crisis[key] ~= nil and type(crisis[key]) ~= "boolean" then
            return restoreFailure(path .. "." .. key, "expected boolean")
        end
    end
    for _, key in ipairs({ "decisionRevision", "noticeRevision", "acknowledgedRevision", "authorizedRevision",
        "routeStartedAt", "routeRetryHour", "progressVersion" }) do
        if crisis[key] ~= nil and (not finiteNumber(crisis[key]) or crisis[key] < 0) then
            return restoreFailure(path .. "." .. key, "expected non-negative finite value")
        end
    end
    for _, key in ipairs({ "stage", "pendingReason", "effectiveRestriction", "routeTargetKey", "cause" }) do
        if crisis[key] ~= nil and (type(crisis[key]) ~= "string" or #crisis[key] > 128) then
            return restoreFailure(path .. "." .. key, "invalid status")
        end
    end
    if not strategies[crisis.strategy] then
        return restoreFailure(path .. ".strategy", "invalid strategy")
    end
    if crisis.outcome ~= nil and not Crisis.OUTCOMES[crisis.outcome] then
        return restoreFailure(path .. ".outcome", "invalid outcome")
    end
    if type(crisis.finalAuthorized) ~= "boolean" then
        return restoreFailure(path .. ".finalAuthorized", "expected boolean")
    end
    if crisis.finalAuthorized and (crisis.phase ~= "resolved"
        or (crisis.outcome ~= "mercy" and crisis.outcome ~= "self_sacrifice"
            and crisis.outcome ~= "bleach")) then
        return restoreFailure(path .. ".finalAuthorized", "authorization is inconsistent with outcome")
    end
    if crisis.outcomeCompletedAt ~= nil and not finiteNumber(crisis.outcomeCompletedAt) then
        return restoreFailure(path .. ".outcomeCompletedAt", "expected finite timestamp")
    end
    if crisis.closedAt ~= nil and not finiteNumber(crisis.closedAt) then
        return restoreFailure(path .. ".closedAt", "expected finite timestamp")
    end
    if type(crisis.participants) ~= "table" then
        return restoreFailure(path .. ".participants", "expected participant map")
    end
    for participantId, participant in pairs(crisis.participants) do
        local participantPath = path .. ".participants[" .. tostring(participantId) .. "]"
        if type(participantId) ~= "string" or participantId == ""
            or type(participant) ~= "table" then
            return restoreFailure(participantPath, "invalid participant")
        end
        if not knowledgeValues[participant.knowledge] then
            return restoreFailure(participantPath .. ".knowledge", "invalid knowledge")
        end
        if not finiteNumber(participant.certainty) or participant.certainty < 0
            or participant.certainty > 100 then
            return restoreFailure(participantPath .. ".certainty", "invalid certainty")
        end
        if participant.stance ~= nil and not stanceValues[participant.stance] then
            return restoreFailure(participantPath .. ".stance", "invalid stance")
        end
        if participant.choice ~= nil and not Crisis.OUTCOMES[participant.choice] then
            return restoreFailure(participantPath .. ".choice", "invalid choice")
        end
        if type(participant.spoken) ~= "boolean" then
            return restoreFailure(participantPath .. ".spoken", "expected boolean")
        end
    end
    local evidenceOkay, evidenceCount = denseArray(crisis.evidence, path .. ".evidence",
        configuredLimit("infectionCrisisEvidenceLimit", 32))
    if not evidenceOkay then return false, evidenceCount end
    for index = 1, evidenceCount do
        local evidence = crisis.evidence[index]
        local evidencePath = path .. ".evidence[" .. tostring(index) .. "]"
        if type(evidence) ~= "table" or type(evidence.kind) ~= "string"
            or type(evidence.observerId) ~= "string" or not finiteNumber(evidence.certainty)
            or evidence.certainty < 0 or evidence.certainty > 100
            or not finiteNumber(evidence.at) or type(evidence.details) ~= "string" then
            return restoreFailure(evidencePath, "invalid evidence")
        end
    end
    if type(crisis.artifacts) ~= "table" then
        return restoreFailure(path .. ".artifacts", "expected artifact map")
    end
    return true
end

local function validateRestoreSource(source)
    if type(source) ~= "table" or source.version ~= Crisis.VERSION
        or type(source.crises) ~= "table" or type(source.observations) ~= "table" then
        return false, "invalid_infection_crisis_state"
    end
    if not finiteNumber(source.nextSerial) or source.nextSerial < 1
        or source.nextSerial ~= math.floor(source.nextSerial) then
        return restoreFailure("$.infectionCrisis.nextSerial", "expected positive integer")
    end
    if source.playerToken ~= nil and (type(source.playerToken) ~= "string"
        or source.playerToken == "") then
        return restoreFailure("$.infectionCrisis.playerToken", "expected identity token")
    end
    if source.playerGeneration ~= nil and (not finiteNumber(source.playerGeneration)
        or source.playerGeneration < 0
        or source.playerGeneration ~= math.floor(source.playerGeneration)) then
        return restoreFailure("$.infectionCrisis.playerGeneration",
            "expected non-negative integer")
    end
    local crisisCount = 0
    for id, crisis in pairs(source.crises) do
        crisisCount = crisisCount + 1
        if crisisCount > configuredLimit("infectionCrisisMaxRecords", 32) then
            return restoreFailure("$.infectionCrisis.crises", "too many crises")
        end
        local okay, reason = validateCrisis(crisis, id,
            "$.infectionCrisis.crises[" .. tostring(id) .. "]")
        if not okay then return false, reason end
    end
    for id, observation in pairs(source.observations) do
        local path = "$.infectionCrisis.observations[" .. tostring(id) .. "]"
        if type(id) ~= "string" or id == "" or type(observation) ~= "table"
            or not finiteNumber(observation.bites) or observation.bites < 0
            or observation.bites ~= math.floor(observation.bites)
            or type(observation.infected) ~= "boolean"
            or not finiteNumber(observation.infectionLevel) or observation.infectionLevel < 0
            or not finiteNumber(observation.seenAt)
            or (observation.released ~= nil and type(observation.released) ~= "boolean") then
            return restoreFailure(path, "invalid observation")
        end
    end
    local historyOkay, historyCount = denseArray(source.history,
        "$.infectionCrisis.history", configuredLimit("infectionCrisisHistoryLimit", 96))
    if not historyOkay then return false, historyCount end
    for index = 1, historyCount do
        if type(source.history[index]) ~= "table" then
            return restoreFailure("$.infectionCrisis.history[" .. tostring(index) .. "]",
                "expected record")
        end
    end
    return true
end

-- Releases up to 0.25.5 left the operational authorization flag set on a
-- crisis that had already ended: the authorized act completed, or the subject
-- simply died. Restore refuses an authorized record that is no longer
-- resolved, so those otherwise ordinary documents could be written but never
-- loaded again. Fold the finished flag into its history stamp before strict
-- validation instead of failing the player's whole save; a still-resolved
-- record with an inconsistent authorization is left to the validator.
local function migrateFinishedAuthorization(source)
    if type(source) ~= "table" or type(source.crises) ~= "table" then return source end
    for _, crisis in pairs(source.crises) do
        if type(crisis) == "table" and crisis.finalAuthorized == true
            and (crisis.phase == "terminal" or crisis.phase == "closed") then
            crisis.finalAuthorized = false
            if not finiteNumber(crisis.finalAuthorizedAt) then
                if finiteNumber(crisis.terminalAt) then
                    crisis.finalAuthorizedAt = crisis.terminalAt
                elseif finiteNumber(crisis.resolvedAt) then
                    crisis.finalAuthorizedAt = crisis.resolvedAt
                end
            end
        end
    end
    return source
end

function Crisis.export() return documentCopy(ensure(), 8) end
function Crisis.restore(source)
    if source == nil then
        document = emptyDocument()
        return true, document
    end
    local stable, reason = documentCopy(source, 12)
    if stable == nil then
        return restoreFailure("$.infectionCrisis", reason or "copy failed")
    end
    migrateFinishedAuthorization(stable)
    local valid, validationReason = validateRestoreSource(stable)
    if not valid then return false, validationReason end
    local normalized, candidate = pcall(normalize, stable)
    if not normalized or type(candidate) ~= "table" then
        return restoreFailure("$.infectionCrisis", normalized and "normalization failed" or candidate)
    end
    document = candidate
    restoredPending = true
    return true, document
end
function Crisis.reset()
    for actor, state in pairs(lateBedVoices) do stopLateBedVoice(actor, state) end
    lateBedVoices = setmetatable({}, { __mode = "k" })
    document = emptyDocument()
    walks, turns, fearNext, symptomNext = {}, {}, {}, {}
    finalActors, restoredPending = {}, false
    scanCursor, characterTokens = 0, setmetatable({}, { __mode = "k" })
end

Crisis.reset()
SC.Lifecycle.on("actor-death-detected", "infection-crisis", function(id)
    local owner = SC.InfectionCrisis
    if owner and owner.actorDied then return owner.actorDied(id) end
end, { order = 10 })

if SC.SaveSections then SC.SaveSections.publish("InfectionCrisis", Crisis) end

return Crisis
