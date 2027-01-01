-- SPDX-License-Identifier: MIT

require "SCNamespace"
require "SCConfig"
require "SCStableValue"
require "SCTransaction"
require "SCForceEntryState"

local SC = LivingFellows
SC.Registry = SC.Registry or {}

local registry = SC.Registry
local recordsById = {}
local idsByActor = {}
local quarantinesByActor = {}
local sequence = 0
local rosterVersion, snapshotVersion, snapshotList, recordCount = 0, -1, {}, 0
local livingToken, livingVersion, livingList = nil, -1, nil
local assignmentFaultForTests = nil

local function rosterChanged()
    rosterVersion = rosterVersion + 1
    local count = 0
    for _ in pairs(recordsById) do count = count + 1 end
    recordCount = count
    livingToken, livingVersion, livingList = nil, -1, nil
end
local workModes = { auto = true, idle = true, craft = true, build = true }
local moveModes = { copy = true, walk = true, sneak = true, jog = true }
local targetedWorkKinds = { barricade = true, remove_barricade = true, dismantle = true, force_open = true }
local combatDoctrines = {
    stealth = true,
    close_defense = true,
    ranged_support = true,
    weapons_free = true,
}

local function migratedDoctrine(order)
    if combatDoctrines[order.combatDoctrine] then return order.combatDoctrine end
    if order.holdFire == true or order.combatStance == "passive"
        or order.weaponPriority == "quiet" then return "stealth" end
    if order.combatStance == "aggressive" then return "weapons_free" end
    if order.weaponPriority == "firearm" then return "ranged_support" end
    return "close_defense"
end

-- Every durable order the command layer can assign. base_duty, work and
-- faction_duty are real orders (SCCommands sets them), so the normalizer must
-- preserve them across restore instead of silently collapsing them to the default
-- (R2-01). A work order keeps its validated workTarget; if that target is no
-- longer valid the work system transitions it to its returnOrder at runtime.
local orders = { follow = true, stay = true, guard = true, regroup = true,
    retreat = true, wander = true, base_duty = true, work = true, faction_duty = true }
local combatStances = { passive = true, defensive = true, aggressive = true }
local weaponPriorities = { best = true, melee = true, firearm = true, quiet = true }
local followDistances = { [1] = true, [2] = true, [3] = true, [5] = true, [8] = true }
local maximumSafeInteger = 9007199254740991

local function finite(value)
    return type(value) == "number" and value == value
        and value ~= math.huge and value ~= -math.huge
end

local function boundedNumber(value, fallback, minimum, maximum, integer)
    local numeric = tonumber(value)
    if not finite(numeric) then numeric = fallback end
    if not finite(numeric) then numeric = 0 end
    numeric = math.max(minimum, math.min(maximum, numeric))
    return integer == true and math.floor(numeric) or numeric
end

local function boundedText(value, maximumLength)
    if type(value) ~= "string" or value == "" then return nil end
    return string.sub(value, 1, maximumLength)
end

-- Canonical bounded schema for the latest-downtime record (R2-06). A structured
-- fact {kind, label, labelKey, detail, at} is preserved field by field; a legacy plain
-- string is kept as-is. Anything else (including a stray table address) yields nil.
local function normalizeLastDowntime(value)
    if type(value) == "string" then return boundedText(value, 64) end
    if type(value) ~= "table" then return nil end
    local at = tonumber(value.at)
    local addon = SC.StableValue.isAddonKind(value.kind)
    local record = {
        kind = boundedText(value.kind, addon and 96 or 32),
        label = boundedText(value.label, addon and 48 or 64),
        labelKey = addon and type(value.labelKey) == "string"
            and SC.StableValue.addonTextKey({ translate = value.labelKey }) or nil,
        detail = boundedText(value.detail, 64),
        at = finite(at) and at or nil,
    }
    if record.kind == nil and record.label == nil and record.labelKey == nil
        and record.detail == nil and record.at == nil then
        return nil
    end
    return record
end

local function ownedCopy(value, label, maximumDepth, maximumValues, fallback)
    if value == nil then return fallback end
    local copied, reason = SC.StableValue.copyStrict(value, {
        path = label, maxDepth = maximumDepth, maxEntries = maximumValues,
    })
    if reason ~= nil then return nil, reason end
    return copied
end

local function validId(id)
    return type(id) == "string" and #id >= 4 and #id <= 80 and string.sub(id, 1, 3) == "sc-"
end

local function getModData(actor)
    if actor == nil or type(actor.getModData) ~= "function" then
        return nil, "actor has no mod-data adapter"
    end
    local ok, data = pcall(actor.getModData, actor)
    if not ok or type(data) ~= "table" then
        return nil, "actor mod data is unavailable"
    end
    return data
end

local function snapshotIdentityFields(data)
    local snapshot = {}
    for _, key in ipairs({ "SC_Id", "SC_FactionId", "SC_FactionRole" }) do
        local ok, value = pcall(function() return data[key] end)
        if not ok then return nil, "cannot read " .. key .. ": " .. tostring(value) end
        snapshot[key] = value
    end
    return snapshot
end

local function assignmentAllowed(phase, target, key, value)
    if type(assignmentFaultForTests) ~= "function" then return true, nil, false end
    local ok, accepted, reason = pcall(assignmentFaultForTests,
        phase, target, key, value)
    if not ok then return false, tostring(accepted) end
    -- Executable test seam for containers that accept __newindex without
    -- retaining the value (proxy tables and engine-backed maps can do this).
    -- Production callers never install this callback.
    if accepted == "silent_reject" then return true, nil, true end
    if accepted == false then
        return false, tostring(reason or "injected registry assignment failure")
    end
    return true, nil, false
end

local function checkedAssignment(container, key, value, phase, target)
    local allowed, faultReason, suppressWrite = assignmentAllowed(
        phase, target, key, value)
    if not allowed then return false, faultReason end
    local ok, reason = pcall(function()
        if not suppressWrite then container[key] = value end
    end)
    if not ok then return false, tostring(reason) end
    local readOk, actual = pcall(function() return container[key] end)
    if not readOk then
        return false, "assignment read-back failed: " .. tostring(actual)
    end
    if actual ~= value then
        return false, "assignment did not persist"
    end
    return true
end

local function requireAssignment(container, key, value, target)
    local assigned, reason = checkedAssignment(container, key, value,
        "commit", target)
    if not assigned then error(target .. "." .. tostring(key) .. ": " .. tostring(reason)) end
end

local function restoreIdentityFields(data, snapshot)
    local failures = {}
    for _, key in ipairs({ "SC_Id", "SC_FactionId", "SC_FactionRole" }) do
        local ok, reason = checkedAssignment(data, key, snapshot[key],
            "rollback", "modData")
        if not ok then failures[#failures + 1] = key .. ": " .. tostring(reason) end
    end
    return #failures == 0, table.concat(failures, "; ")
end

local function quarantineActor(actor, data, id, committed, commitReason, rollbackReason)
    local quarantine = {
        actor = actor,
        id = id,
        reason = tostring(commitReason or "registry commit failed"),
        rollbackReason = tostring(rollbackReason or "registry rollback failed"),
        inactive = true,
    }
    committed.runtime = type(committed.runtime) == "table" and committed.runtime or {}
    committed.runtime.inactive = true
    committed.runtime.registryQuarantined = true
    committed.runtime.registryQuarantineReason = quarantine.rollbackReason
    quarantinesByActor[actor] = quarantine
    pcall(function()
        data.SC_RegistryQuarantined = true
        data.SC_RegistryQuarantineReason = quarantine.rollbackReason
    end)
    return quarantine
end

local function isSurvivor(actor)
    if SC.Actor ~= nil and type(SC.Actor._isRegistryActor) == "function" then
        return SC.Actor._isRegistryActor(actor)
    end
    if SC.Actor ~= nil and type(SC.Actor._isSurvivor) == "function" then
        return SC.Actor._isSurvivor(actor)
    end
    if instanceof ~= nil then
        local ok, result = pcall(instanceof, actor, "IsoSurvivor")
        return ok and result == true
    end
    return false
end

local function randomPart()
    if ZombRand ~= nil then
        local ok, value = pcall(ZombRand, 100000, 999999)
        if ok and type(value) == "number" then
            return math.floor(value)
        end
    end
    return math.floor((os.clock() * 1000000) % 900000) + 100000
end

local function newId()
    local stamp = os.time and os.time() or math.floor(os.clock() * 1000)
    repeat
        sequence = sequence + 1
        local candidate = "sc-" .. tostring(stamp) .. "-" .. tostring(sequence) .. "-" .. tostring(randomPart())
        if recordsById[candidate] == nil then
            return candidate
        end
    until false
end

local function isKnownOrder(kind)
    if orders[kind] then return true end
    local definitions = SC.OrderRegistry
    return SC.StableValue.isAddonKind(kind) and definitions
        and type(definitions.isAddonOrderRegistered) == "function"
        and definitions.isAddonOrderRegistered(kind) == true
end

function registry.savedOrder(kind, recruited, addonIntent, serial)
    if isKnownOrder(kind) then
        if orders[kind] or serial == nil or not SC.OrderRegistry.copyAddonIntent then return kind end
        local normalized = boundedNumber(serial, 0, 0, 10000000, true)
        if SC.OrderRegistry.copyAddonIntent(kind, addonIntent, normalized) then
            return kind
        end
    end
    local default = "wander"
    if recruited == true then default = SC.Config.get("defaultOrder") end
    if not orders[default] then default = recruited and "follow" or "wander" end
    return default, SC.StableValue.isAddonKind(kind) and kind or nil
end

local function defaultState(source, recruited)
    source = type(source) == "table" and source or {}
    local order = type(source.order) == "table" and source.order or {}
    local personality = type(source.personality) == "table" and source.personality or {}
    local downtime = type(source.downtime) == "table" and source.downtime or {}
    local commandSerial = boundedNumber(order.commandSerial, 0, 0, 10000000, true)
    local currentOrder, missingOrder = registry.savedOrder(order.current, recruited, order.addonIntent, commandSerial)
    local workMode = not missingOrder and workModes[order.workMode] and order.workMode or "auto"
    local workTarget
    if not missingOrder and type(order.workTarget) == "table" and finite(tonumber(order.workTarget.x))
        and finite(tonumber(order.workTarget.y))
        and finite(tonumber(order.workTarget.objectIndex)) then
        workTarget = {
            x = boundedNumber(order.workTarget.x, 0, -1000000, 1000000, false),
            y = boundedNumber(order.workTarget.y, 0, -1000000, 1000000, false),
            z = boundedNumber(order.workTarget.z, 0, -128, 128, false),
            objectIndex = boundedNumber(order.workTarget.objectIndex,
                0, 0, 1000000, true),
            objectId = type(order.workTarget.objectId) == "string"
                and string.sub(order.workTarget.objectId, 1, 7) == "object:"
                and boundedText(order.workTarget.objectId, 96) or nil,
            objectSignature = type(order.workTarget.objectSignature) == "string"
                and boundedText(order.workTarget.objectSignature, 192) or nil,
            initialPlanks = boundedNumber(order.workTarget.initialPlanks,
                0, 0, 10000, true),
            baseJobId = boundedText(order.workTarget.baseJobId, 64),
            barricadeSide = order.workTarget.barricadeSide == "same" and "same"
                or order.workTarget.barricadeSide == "opposite" and "opposite" or nil,
            kind = targetedWorkKinds[order.workTarget.kind]
                and order.workTarget.kind or "barricade",
            forceEntry = SC.ForceEntryState.copy(order.workTarget.forceEntry),
        }
    end
    if workMode == "build" and workTarget == nil then workMode = "auto" end
    -- The guard/stay post is a distinct fact from the actor's current position, so
    -- carry the saved order anchor through normalization (R2-03).
    local anchor
    if not missingOrder and type(order.anchor) == "table" and finite(tonumber(order.anchor.x))
        and finite(tonumber(order.anchor.y)) then
        anchor = {
            x = boundedNumber(order.anchor.x, 0, -1000000, 1000000, false),
            y = boundedNumber(order.anchor.y, 0, -1000000, 1000000, false),
            z = boundedNumber(order.anchor.z, 0, -128, 128, false),
        }
    end
    local guardSide
    if not missingOrder and currentOrder == "guard" and type(order.guardSide) == "table" then
        local x, y = order.guardSide.x, order.guardSide.y
        if ((x == -1 or x == 1) and y == 0) or ((y == -1 or y == 1) and x == 0) then
            guardSide = { x = x, y = y }
        end
    end
    local defaultScavenge = recruited == true
        and SC.Config.get("defaultScavenge") == true
    local followDistance = finite(tonumber(order.followDistance))
        and tonumber(order.followDistance)
        or boundedNumber(SC.Config.get("defaultFollowDistance"), nil, 2, 8, false)
    if not followDistances[followDistance] then followDistance = 3 end
    local combatStance = combatStances[order.combatStance] and order.combatStance
        or SC.Config.get("defaultCombatStance")
    if not combatStances[combatStance] then combatStance = "defensive" end
    local weaponPriority = weaponPriorities[order.weaponPriority] and order.weaponPriority
        or SC.Config.get("defaultWeaponPriority")
    if not weaponPriorities[weaponPriority] then weaponPriority = "best" end

    local profile, copyReason = ownedCopy(personality.profile,
        "personality.profile", 3, 32, {})
    if copyReason then return nil, copyReason end
    local memories
    local memoryEntries = 512
    if type(personality.memories) == "table" then
        for _, memory in pairs(personality.memories) do
            if type(memory) == "table" and memory.kind == "addon_story" then
                memoryEntries = SC.Config.get("storyMemoryEntryLimit")
                break
            end
        end
    end
    memories, copyReason = ownedCopy(personality.memories,
        "personality.memories", 8, memoryEntries, {})
    if copyReason then return nil, copyReason end
    local background
    background, copyReason = ownedCopy(personality.background,
        "personality.background", 6, 256, {})
    if copyReason then return nil, copyReason end
    local care
    care, copyReason = ownedCopy(personality.care, "personality.care", 5, 192, {})
    if copyReason then return nil, copyReason end
    local reveals
    reveals, copyReason = ownedCopy(personality.reveals,
        "personality.reveals", 5, 192, {})
    if copyReason then return nil, copyReason end
    local ritual
    ritual, copyReason = ownedCopy(personality.ritual,
        "personality.ritual", 5, 96, {})
    if copyReason then return nil, copyReason end
    local tales
    tales, copyReason = ownedCopy(personality.tales,
        "personality.tales", 5, 256, {})
    if copyReason then return nil, copyReason end
    local flavor
    flavor, copyReason = ownedCopy(personality.flavor,
        "personality.flavor", 3, 128, {})
    if copyReason then return nil, copyReason end
    local objectives
    objectives, copyReason = ownedCopy(source.objectives, "objectives", 6, 320, {})
    if copyReason then return nil, copyReason end
    local possessions
    possessions, copyReason = ownedCopy(source.possessions, "possessions", 6, 192, {})
    if copyReason then return nil, copyReason end
    local facts
    facts, copyReason = ownedCopy(downtime.facts, "downtime.facts", 6, 256, {})
    if copyReason then return nil, copyReason end
    local folkIdentity = SC.role("survivorIdentity")
    local folk = folkIdentity and folkIdentity.savedId(source.folk)
    return {
        folk = folk,
        folkFacts = folk and folkIdentity.savedFacts(folk, source.folkFacts) or nil,
        formerBandit = SC.role("detentionState") and SC.role("detentionState").savedFacts(source.formerBandit) or nil,
        householdRefugee = source.householdRefugee == true and true or nil,
        refugeeLeaveHour = source.householdRefugee == true and type(source.refugeeLeaveHour) == "number"
            and source.refugeeLeaveHour == source.refugeeLeaveHour and source.refugeeLeaveHour >= 0
            and source.refugeeLeaveHour < math.huge and source.refugeeLeaveHour or nil,
        order = {
            current = currentOrder,
            commandSerial = commandSerial,
            addonIntent = order.addonIntent and not missingOrder and SC.OrderRegistry
                and SC.OrderRegistry.copyAddonIntent
                and SC.OrderRegistry.copyAddonIntent(currentOrder, order.addonIntent, commandSerial) or nil,
            followDistance = followDistance,
            allowOverload = order.allowOverload == true,
            anchor = anchor,
            guardSide = guardSide,
            scavenge = order.scavenge == nil and defaultScavenge or order.scavenge == true,
            rideWithPlayer = order.rideWithPlayer == nil
                and SC.Config.get("defaultRideWithPlayer") ~= false
                or order.rideWithPlayer == true,
            followCarSqlId = order.followCarSqlId ~= nil
                and boundedNumber(order.followCarSqlId, nil, 0, 2147483647, true) or nil,
            movementMode = moveModes[order.movementMode] and order.movementMode
                or (recruited == true and "copy" or "walk"),
            movementModeVersion = boundedNumber(order.movementModeVersion,
                recruited == true and 0 or 2, 0, 2, true),
            combatStance = combatStance,
            combatDoctrine = migratedDoctrine(order),
            holdFire = order.holdFire == true,
            weaponPriority = weaponPriority,
            workMode = workMode,
            workTarget = workTarget,
            returnOrder = not missingOrder and isKnownOrder(order.returnOrder) and order.returnOrder or nil,
            returnWorkMode = not missingOrder and workModes[order.returnWorkMode] and order.returnWorkMode or nil,
        },
        group = boundedText(source.group, 64),
        personality = {
            archetype = boundedText(personality.archetype, 48),
            profile = profile,
            trust = boundedNumber(personality.trust, 0, 0, 100, false),
            bond = boundedNumber(personality.bond, 0, 0, 100, false),
            morale = boundedNumber(personality.morale, 55, 0, 100, false),
            stress = boundedNumber(personality.stress, 12, 0, 100, false),
            memories = memories,
            background = background,
            care = care,
            reveals = reveals,
            ritual = ritual,
            tales = tales,
            flavor = flavor,
            timeTogetherMs = boundedNumber(personality.timeTogetherMs,
                0, 0, maximumSafeInteger, true),
            lastEncouragedAt = boundedNumber(personality.lastEncouragedAt,
                0, 0, maximumSafeInteger, true),
        },
        objectives = objectives,
        possessions = possessions,
        downtime = {
            lastCompleted = normalizeLastDowntime(downtime.lastCompleted),
            tinLoan = registry.copyTinLoan(downtime.tinLoan),
            facts = facts,
            mediaLines = registry.copyMediaLines(downtime.mediaLines),
            nextPeeHour = finite(tonumber(downtime.nextPeeHour))
                and boundedNumber(downtime.nextPeeHour, 0,
                    0, maximumSafeInteger, false) or nil,
            lastShowerHour = finite(tonumber(downtime.lastShowerHour))
                and boundedNumber(downtime.lastShowerHour, 0,
                    0, maximumSafeInteger, false) or nil,
            smokingHabit = registry.savedSmokingHabit(downtime.smokingHabit),
            nextSmokeHour = finite(tonumber(downtime.nextSmokeHour))
                and boundedNumber(downtime.nextSmokeHour, 0,
                    0, maximumSafeInteger, false) or nil,
            drinkingHabit = registry.savedDrinkingHabit(downtime.drinkingHabit),
            nextDrinkHour = finite(tonumber(downtime.nextDrinkHour))
                and boundedNumber(downtime.nextDrinkHour, 0,
                    0, maximumSafeInteger, false) or nil,
        },
    }
end

function registry.savedSmokingHabit(value)
    if value == "social" or value == "former" or value == "none" then return value end
end

function registry.savedDrinkingHabit(value)
    if value == "occasional" or value == "dependent" or value == "recovery" or value == "none" then return value end
end

function registry.copyMediaLines(source)
    local lines = {}
    if type(source) ~= "table" then return lines end
    for index = 1, 2048 do
        local guid = rawget(source, index)
        if guid == nil then break end
        if type(guid) == "string" and guid ~= "" and #guid <= 128 then
            lines[#lines + 1] = guid
        end
    end
    return lines
end

function registry.copyTinLoan(loan)
    if type(loan)=="table" and type(loan.itemId)=="string" and #loan.itemId>0 and #loan.itemId<=128
        and type(loan.sourceId)=="string" and #loan.sourceId>0 and #loan.sourceId<=256 then
        return {itemId=loan.itemId,sourceId=loan.sourceId}
    end
end

function registry.savedProvenance(source, key)
    if source == nil or source == "builtin" then
        if key == nil then return nil, nil end
        return nil, nil, "named person requires an add-on owner"
    end
    if type(source) ~= "string" or #source < 3 or #source > 48
        or not string.match(source, "^[a-z0-9.%-]+$") then
        return nil, nil, "invalid person source"
    end
    if key ~= nil and not SC.StableValue.isAddonName(key) then
        return nil, nil, "invalid person key"
    end
    return source, key
end

function registry.register(actor, record)
    if not isSurvivor(actor) then
        return nil, "only an owned native companion actor may be registered"
    end

    local data, dataError = getModData(actor)
    if data == nil then
        return nil, dataError
    end
    if quarantinesByActor[actor] ~= nil then
        return nil, "actor is quarantined after an incomplete registry rollback"
    end

    local identitySnapshot, snapshotReason = snapshotIdentityFields(data)
    if identitySnapshot == nil then return nil, snapshotReason end

    record = type(record) == "table" and record or {}
    local requestedId = record.id
    local actorId = identitySnapshot.SC_Id
    if requestedId ~= nil and not validId(requestedId) then
        return nil, "invalid companion id"
    end
    if actorId ~= nil and not validId(actorId) then
        return nil, "actor contains an invalid companion id"
    end
    if requestedId ~= nil and actorId ~= nil and requestedId ~= actorId then
        return nil, "actor and record companion ids differ"
    end

    local id = requestedId or actorId or newId()
    local duplicate = recordsById[id]
    if duplicate ~= nil then
        if duplicate.actor == actor and idsByActor[actor] == id then
            return duplicate
        end
        return nil, "companion id is already active"
    end
    if idsByActor[actor] ~= nil then
        return nil, "actor is already registered"
    end

    local recruited = record.recruited == true
    local source, key, provenanceReason = registry.savedProvenance(record.source, record.key)
    if provenanceReason then return nil, provenanceReason end
    local factionId = boundedText(record.factionId, 96)
        or boundedText(identitySnapshot.SC_FactionId, 96)
    if record.personStayUntil ~= nil and (source == nil or source == "builtin" or factionId ~= nil
        or not SC.StableValue.isFinite(record.personStayUntil) or record.personStayUntil < 0) then
        return nil, "invalid stranger stay"
    end
    local post = record.personPost and SC.StableValue.copyMovePost(record.personPost)
    if record.personPost ~= nil and (not post or recruited or record.personStayUntil == nil or record.personLeaving) then
        return nil, "invalid stranger post"
    end
    local factionRole = boundedText(record.factionRole, 32)
        or boundedText(identitySnapshot.SC_FactionRole, 32)
    local state, stateReason = defaultState(record.state or record, recruited)
    if state == nil then return nil, "invalid registry state: " .. tostring(stateReason) end
    if state.householdRefugee and (recruited or factionId ~= nil or state.formerBandit ~= nil) then
        return nil, "invalid household refugee registration"
    end
    local identity, identityReason = ownedCopy(record.identity,
        "identity", 5, 128, {})
    if identity == nil then return nil, "invalid companion identity: " .. tostring(identityReason) end
    local nickname = SC.Names and type(SC.Names.normalizeRecord) == "function"
        and SC.Names.normalizeRecord(record.nickname) or nil
    local nicknameMeta = SC.Names and type(SC.Names.normalizeMeta) == "function"
        and SC.Names.normalizeMeta(record.nicknameMeta) or nil
    local committed = {
        id = id,
        actor = actor,
        recruited = recruited,
        source = source,
        key = key,
        personStayUntil = record.personStayUntil,
        personPost = post,
        personRecruitGuarded = record.personRecruitGuarded,
        personLeaving = record.personLeaving,
        personGreeting = record.personGreeting,
        personRefusal = record.personRefusal,
        addonBody = source and record.addonBody or nil,
        identity = identity,
        nickname = nickname,
        nicknameMeta = nicknameMeta,
        speechColorKey = SC.role("speechIdentity").normalize(record.speechColorKey),
        state = state,
        -- Flat mirrors are the gameplay command adapter's stable compatibility
        -- surface. Commands replace `state` whenever these values change, and
        -- persistence reads the canonical nested state transactionally.
        order = state.order.current,
        followDistance = state.order.followDistance,
        allowOverload = state.order.allowOverload,
        scavenge = state.order.scavenge,
        rideWithPlayer = state.order.rideWithPlayer,
        followCarSqlId = state.order.followCarSqlId,
        moveMode = state.order.movementMode,
        combatMode = state.order.combatStance,
        combatDoctrine = state.order.combatDoctrine,
        holdFire = state.order.holdFire,
        weaponPriority = state.order.weaponPriority,
        workMode = state.order.workMode,
        workTarget = state.order.workTarget,
        returnOrder = state.order.returnOrder,
        returnWorkMode = state.order.returnWorkMode,
        group = state.group,
        personality = state.personality.archetype,
        personalityProfile = state.personality.profile,
        trust = state.personality.trust,
        bond = state.personality.bond,
        morale = state.personality.morale,
        stress = state.personality.stress,
        memories = state.personality.memories,
        background = state.personality.background,
        care = state.personality.care,
        reveals = state.personality.reveals,
        timeTogetherMs = state.personality.timeTogetherMs,
        objectives = state.objectives,
        possessions = state.possessions,
        lastDowntime = state.downtime.lastCompleted,
        formerBandit = state.formerBandit,
        householdRefugee = state.householdRefugee,
        refugeeLeaveHour = state.refugeeLeaveHour,
        runtime = {},
        restored = record.restored == true,
        factionId = factionId,
        factionRole = factionRole,
        factionLeader = record.factionLeader == true or factionRole == "leader",
    }
    if record.debugSpawn == true then
        -- Runtime-only test provenance. Neutral encounters are not persisted,
        -- so this cannot leak a debug lifecycle rule into a normal save.
        committed.runtime.debugSpawn = true
        committed.runtime.debugDiscovered = record.debugDiscovered == true
    end

    local ok, assignmentError, rollbackError = SC.Transaction.run(function()
        requireAssignment(data, "SC_Id", id, "modData")
        requireAssignment(data, "SC_FactionId", factionId, "modData")
        requireAssignment(data, "SC_FactionRole", factionRole, "modData")
        requireAssignment(recordsById, id, committed, "recordsById")
        requireAssignment(idsByActor, actor, id, "idsByActor")
        return true
    end, function()
        local failures = {}
        local recordsOk, recordsReason = checkedAssignment(recordsById, id, nil,
            "rollback", "recordsById")
        if not recordsOk then failures[#failures + 1] = "recordsById: " .. tostring(recordsReason) end
        local idsOk, idsReason = checkedAssignment(idsByActor, actor, nil,
            "rollback", "idsByActor")
        if not idsOk then failures[#failures + 1] = "idsByActor: " .. tostring(idsReason) end
        local restored, rollbackReason = restoreIdentityFields(data, identitySnapshot)
        if not restored then failures[#failures + 1] = rollbackReason end
        if #failures > 0 then return false, table.concat(failures, "; ") end
        return true
    end)
    -- A failed transaction can briefly publish a record before rollback (and
    -- can leave a quarantined partial record if rollback fails). Invalidate
    -- cached rosters after either outcome, using the actual map as authority.
    rosterChanged()
    if not ok then
        local reason = "registry commit failed: " .. tostring(assignmentError)
        if rollbackError ~= nil then
            reason = reason .. "; registry rollback failed: " .. tostring(rollbackError)
            quarantineActor(actor, data, id, committed, assignmentError, rollbackError)
        end
        return nil, reason
    end
    SC.role("speechIdentity").assign(committed)
    return committed
end

function registry.unregister(actor)
    local id = idsByActor[actor]
    if id == nil then
        return nil, "actor is not registered"
    end
    local record = recordsById[id]
    idsByActor[actor] = nil
    recordsById[id] = nil
    rosterChanged()
    if record ~= nil then
        record.actor = nil
        record.runtime = {}
    end
    return record
end

function registry.byId(id)
    if not validId(id) then
        return nil
    end
    return recordsById[id]
end

function registry.idOf(actor)
    return idsByActor[actor]
end

-- Read only the registered identity. A duplicate id in mod data grants no rights.
function registry.blocksMovement(actor)
    local id = actor and idsByActor[actor]
    if not id then return false end
    local entry = recordsById[id]
    return entry ~= nil and entry.actor == actor and entry.rescueLeg ~= nil
end

function registry.quarantineOf(actor)
    return quarantinesByActor[actor]
end

function registry.quarantines()
    local result = {}
    for _, quarantine in pairs(quarantinesByActor) do
        result[#result + 1] = quarantine
    end
    table.sort(result, function(a, b) return tostring(a.id) < tostring(b.id) end)
    return result
end

function registry._setAssignmentFaultForTests(callback)
    if callback ~= nil and type(callback) ~= "function" then
        return false, "registry assignment fault must be a function or nil"
    end
    assignmentFaultForTests = callback
    return true
end

function registry.living()
    local actors = {}
    for _, record in pairs(recordsById) do
        local actor = record.actor
        local alive = actor ~= nil and not (type(record.runtime) == "table"
            and record.runtime.inactive == true)
        if alive and type(actor.isDead) == "function" then
            local ok, result = pcall(actor.isDead, actor)
            alive = ok and result ~= true
        end
        if alive then
            actors[#actors + 1] = actor
        end
    end
    table.sort(actors, function(a, b)
        return (idsByActor[a] or "") < (idsByActor[b] or "")
    end)
    return actors
end

function registry.version() return rosterVersion end
function registry.count() return recordCount end

-- Shared, sorted roster. Callers must treat the returned table as read-only.
-- Rebuild into a new table so a previous holder keeps its original snapshot.
function registry.snapshot()
    if snapshotVersion ~= rosterVersion then
        local list = {}
        for _, record in pairs(recordsById) do list[#list + 1] = record end
        table.sort(list, function(a, b) return a.id < b.id end)
        snapshotList, snapshotVersion = list, rosterVersion
    end
    return snapshotList
end

-- A nil token means an out-of-tick caller and deliberately stays uncached.
-- Roster mutations invalidate even a same-frame read.
function registry.livingFor(token)
    if token ~= nil and livingToken == token
        and livingVersion == rosterVersion and livingList ~= nil then
        return livingList
    end
    local list = registry.living()
    if token ~= nil then
        livingList, livingToken, livingVersion = list, token, rosterVersion
    end
    return list
end

function registry.records()
    local result = {}
    for _, record in pairs(recordsById) do
        result[#result + 1] = record
    end
    table.sort(result, function(a, b)
        return a.id < b.id
    end)
    return result
end

function registry.isActive(actor, id)
    return validId(id) and idsByActor[actor] == id and recordsById[id] ~= nil
        and recordsById[id].actor == actor and quarantinesByActor[actor] == nil
        and not (type(recordsById[id].runtime) == "table"
            and recordsById[id].runtime.inactive == true)
end

function registry.isValidId(id)
    return validId(id)
end

function registry.reset()
    SC.role("speechIdentity").reset()
    for _, record in pairs(recordsById) do
        record.actor = nil
        record.runtime = {}
    end
    recordsById = {}
    idsByActor = {}
    for actor in pairs(quarantinesByActor) do
        local data = getModData(actor)
        if data ~= nil then
            pcall(function()
                data.SC_RegistryQuarantined = nil
                data.SC_RegistryQuarantineReason = nil
            end)
        end
    end
    quarantinesByActor = {}
    assignmentFaultForTests = nil
    rosterChanged()
end

return registry
