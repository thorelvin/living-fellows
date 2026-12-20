-- SPDX-License-Identifier: MIT

local checks = 0
local function check(value, message)
    checks = checks + 1
    assert(value, "check " .. tostring(checks) .. " failed: " .. tostring(message))
end

local function deepEqual(left, right, seen)
    if type(left) ~= type(right) then return false end
    if type(left) ~= "table" then return left == right end
    seen = seen or {}
    if seen[left] == right then return true end
    seen[left] = right
    for key, value in pairs(left) do
        if not deepEqual(value, right[key], seen) then return false end
    end
    for key in pairs(right) do
        if left[key] == nil then return false end
    end
    return true
end

local SC = LivingFellows
local function verifyWorkStepBoundaries()
    local persistence, baseLife = SC.Persistence, SC.BaseLife
    local originalStore = SC_TEST_GLOBAL_MOD_DATA[SC.Identity.worldSaveKey]
    local previousSteps, originalExport, originalRestore = SC.WorkSteps, baseLife.export, baseLife.restore
    local store = SC_TEST_SET_WORLD_STORE({})
    check(persistence.restore({}) == true, "step save fixture starts with a committed empty world")
    check(baseLife.create({ x = 100, y = 100, z = 0 }) == true, "step save fixture establishes a real camp")

    local active, refuses, startDuringCapture = false, false, false
    local calls = {}
    SC.WorkSteps = {
        hasActive = function() return active end,
        cancelAll = function(reason)
            calls[#calls + 1] = reason
            if refuses then return false, "fixture_step_cancel_pending" end
            active = false
            return true
        end,
    }
    baseLife.export = function()
        check(not active, "step ownership is settled before the camp snapshot")
        if startDuringCapture then
            startDuringCapture, active = false, true
        end
        return originalExport()
    end
    baseLife.restore = function(source)
        check(not active, "step ownership is settled before applying camp state")
        return originalRestore(source)
    end

    active = true
    check(persistence.save({}) == true and not active and calls[1] == "save_boundary",
        "ordinary world save interrupts active steps")
    local oldDocument = store.document
    active = true
    check(persistence.requestRemoteCampSave({}) == true and active and #calls == 1
        and store.document == oldDocument, "an unpublished remote draft leaves live steps alone")
    persistence.cancelPendingSave("fixture remote draft")
    startDuringCapture = true
    check(persistence.requestScheduledSave({}) == true and not active and calls[2] == "save_boundary"
        and store.document == oldDocument, "scheduled capture interrupts steps before staging")
    local function finishCapture()
        for _ = 1, 100 do
            local status, reason = persistence.pulse()
            if status ~= "yielded" then return status, reason end
        end
    end
    local status = finishCapture()
    check(status == "complete" and not active and #calls == 3 and calls[3] == "save_boundary"
        and store.document ~= oldDocument, "scheduled publication interrupts steps that started during capture")

    oldDocument, active, refuses = store.document, true, true
    local saved, reason = persistence.save({})
    check(saved == false and reason == "fixture_step_cancel_pending" and active and store.document == oldDocument,
        "a refused cleanup keeps the assigned save document")
    local requested
    requested, reason = persistence.requestScheduledSave({})
    check(requested == false and reason == "fixture_step_cancel_pending" and active and store.document == oldDocument,
        "a refused cleanup prevents scheduled capture from starting")
    active, startDuringCapture = false, true
    check(persistence.requestScheduledSave({}) == true, "an idle camp can start another scheduled save")
    status, reason = finishCapture()
    check(status == "failed" and reason == "fixture_step_cancel_pending" and active and store.document == oldDocument,
        "a refused cleanup at scheduled publication preserves the last complete save")

    local originalCamp = baseLife.active()
    local restored
    restored, reason = persistence.restore({})
    check(restored == false and reason == "fixture_step_cancel_pending" and active and baseLife.active() == originalCamp,
        "a refused cleanup keeps the previous camp before world restore")
    refuses = false
    check(persistence.restore({}) == true and not active and calls[#calls] == "restore_boundary"
        and baseLife.active() ~= originalCamp, "restoring a world interrupts active steps")

    active, refuses = true, true
    originalCamp = baseLife.active()
    local abandoned
    abandoned, reason = baseLife.abandon()
    check(abandoned == false and reason == "fixture_step_cancel_pending" and active and baseLife.active() == originalCamp,
        "a refused cleanup keeps the camp active")
    refuses = false
    check(baseLife.abandon() == true and not active and calls[#calls] == "camp_abandoned" and baseLife.active() == nil,
        "abandoning the camp interrupts remaining steps")

    baseLife.export, baseLife.restore, SC.WorkSteps = originalExport, originalRestore, previousSteps
    check(persistence.reset() == true, "step save fixture resets persistence")
    baseLife.reset()
    SC_TEST_SET_WORLD_STORE(originalStore)
end
verifyWorkStepBoundaries()

local function playerFor(document)
    local data = SC_TEST_SET_WORLD_STORE({ document = document })
    return { getModData = function() return data end }, data
end

local function emptyInventory()
    return {
        schema = 2, complete = true, count = 0, roots = {}, legacy = false,
        equipment = { worn = {}, attached = {} },
    }
end

local function record(id)
    return {
        id = id, recruited = true, factionId = "household-alpha",
        factionRole = "guard", factionLeader = true,
        identity = { forename = "Morgan", surname = "Reed", gender = "female", outfit = "" },
        speechColorKey = "lavender",
        position = { x = 10, y = 20, z = 0 },
        inventory = emptyInventory(),
        skills = { { id = "Axe", level = 4, xp = 812.5 } },
        vitals = {}, order = { mode = "follow" },
    }
end

do
    local markerData = { LF_ProductionOrderId = "production-order:before" }
    local item = { getModData = function() return markerData end }
    local items = {
        size = function() return 1 end,
        get = function(_, index) return index == 0 and item or nil end,
    }
    local inventory = { getItems = function() return items end }
    local actor = { getInventory = function() return inventory end }
    local before = SC.Persistence._inventoryIdentitySequenceForTests(actor)
    markerData.LF_ProductionOrderId = "production-order:after"
    local after = SC.Persistence._inventoryIdentitySequenceForTests(actor)
    local changed = type(before) == "table" and type(after) == "table" and #before == #after
    if changed then
        changed = false
        for index = 1, #before do
            if before[index] ~= after[index] then changed = true break end
        end
    end
    check(changed, "production cargo marker mutation changes the final inventory identity proof")
end

do
    -- A save written before companions were seeded with the vanilla passive
    -- baseline carries Strength/Fitness 0. Spawn now applies 5 before restore
    -- runs, so replaying the record verbatim would push the actor back below
    -- character creation and leave it unable to climb anything. Earned progress
    -- above the seeded level must still restore exactly.
    local priorPerkFactory = PerkFactory
    local priorFromString, priorMaximum = Perks.FromString, Perks.MAX
    local nativePerks = {}
    for _, name in ipairs({"Strength", "Fitness", "Axe", "MAX"}) do
        local id = name
        nativePerks[name] = {getId=function() return id end}
    end
    Perks.MAX = nativePerks.MAX
    Perks.FromString = function(id) return nativePerks[id] or nativePerks.MAX end
    PerkFactory = { getPerkFromName = function() return nil end }
    local applied = {}
    local xp = {
        setXPToLevel = function(_, perk, level) applied[perk:getId()] = level return true end,
        getXP = function() return 0 end,
    }
    local seeded = { Strength = 5, Fitness = 5, Axe = 0 }
    local actor = {
        getXp = function() return xp end,
        getPerkLevel = function(_, perk) return seeded[perk:getId()] or 0 end,
        setPerkLevelDebug = function(_, perk, level) seeded[perk:getId()] = level end,
    }
    local ok = SC.Persistence._applySkillsForTests(actor, {
        { id = "Strength", level = 0 },
        { id = "Fitness", level = 3 },
        { id = "Axe", level = 4 },
    })
    check(ok == true and applied.Strength == 5 and applied.Fitness == 5
            and applied.Axe == 4,
        "restore never lowers a passive perk below the level spawn seeded")

    applied, seeded = {}, { Strength = 5, Fitness = 5 }
    check(SC.Persistence._applySkillsForTests(actor, {
            { id = "Strength", level = 8 },
        }) == true and applied.Strength == 8,
        "earned progress above the passive baseline restores unchanged")
    PerkFactory = priorPerkFactory
    Perks.FromString, Perks.MAX = priorFromString, priorMaximum
end

-- A scheduled capture yields between items, so a companion can drop an item
-- mid-walk. The shrunken list reads as churn, never as an out-of-range get()
-- (a Java IndexOutOfBoundsException with a stack trace in the game log).
do
    local shrunk, requested = false, {}
    local first = { getModData = function() shrunk = true return {} end }
    local second = { getModData = function() return {} end }
    local items = {
        size = function() return shrunk and 1 or 2 end,
        get = function(_, index)
            requested[#requested + 1] = index
            if index >= (shrunk and 1 or 2) then error("IndexOutOfBoundsException") end
            return index == 0 and first or second
        end,
    }
    local inventory = { getItems = function() return items end }
    local actor = { getInventory = function() return inventory end }
    local identity, reason = SC.Persistence._inventoryIdentitySequenceForTests(actor)
    local outOfRange = false
    for _, index in ipairs(requested) do
        if index >= 1 then outOfRange = true end
    end
    check(identity == nil and reason == "inventory_changed" and not outOfRange,
        "an inventory that shrinks during the identity walk reads as churn without an out-of-range get: "
            .. tostring(reason))
end

-- Mixed numeric/string bucket keys must never enter table.sort's incomparable
-- key path. Invalid numeric keys remain raw quarantine passthrough values.
check(SC.Persistence.reset() == true, "persistence starts from a clean transaction")
local mixedValid = record("sc-mixed-valid")
mixedValid.vitals = { fatigue = 0.91, endurance = 0.23 }
local mixedRaw = { marker = "numeric-key-must-survive" }
local mixedDocument = {
    schema = SC.Identity.saveSchema,
    companions = { [7] = mixedRaw, ["sc-mixed-valid"] = mixedValid },
    factionActors = {},
}
local mixedPlayer, mixedData = playerFor(mixedDocument)
local mixedRestored, mixedReason = SC.Persistence.restore(mixedPlayer)
check(mixedRestored == true and mixedReason ~= nil
        and SC.Persistence.isPending("sc-mixed-valid"),
    "mixed numeric/string keys restore without a sort exception: restored="
        .. tostring(mixedRestored) .. " reason=" .. tostring(mixedReason)
        .. " pending=" .. tostring(SC.Persistence.isPending("sc-mixed-valid")))
local bootstrap = SC.Persistence.pendingBootstrap(mixedValid.id)
check(bootstrap ~= nil and bootstrap.id == mixedValid.id
        and bootstrap.x == 10 and bootstrap.y == 20 and bootstrap.z == 0
        and bootstrap.forename == "Morgan" and bootstrap.surname == "Reed"
        and bootstrap.female == true,
    "a pending distant actor exposes only its validated bootstrap tile and identity")
bootstrap.x = 9000
check(SC.Persistence.pendingBootstrap(mixedValid.id).x == 10
        and SC.Persistence.pendingBootstrap("missing") == nil,
    "bootstrap reads are detached from the pending snapshot")
local mixedSaved, mixedOutgoing = SC.Persistence.save(mixedPlayer)
check(mixedSaved == true and mixedOutgoing.companions[7].marker == mixedRaw.marker
        and mixedData.document.companions[7].marker == mixedRaw.marker,
    "invalid numeric-key data is re-emitted without truncation")
check(mixedOutgoing.companions[mixedValid.id].vitals.fatigue == 0.91
        and mixedOutgoing.companions[mixedValid.id].vitals.endurance == 0.23,
    "pending companion tiredness and stamina survive document import and re-save before their square loads")

check(SC.Persistence.reset() == true, "saw receipt persistence starts cleanly")
local sawRecord = record("sc-saw-recovery")
sawRecord.productionAction = {
    kind = "saw_logs", orderId = "production-order:7", logKey = "native:41",
    beforeCount = 2,
    beforeIds = "|stable:lf-item:old-a|stable:lf-item:old-b|",
    startedAt = 12345,
}
local sawDocument = {
    schema = SC.Identity.saveSchema,
    companions = { [sawRecord.id] = sawRecord }, factionActors = {},
}
local sawPlayer = playerFor(sawDocument)
check(SC.Persistence.restore(sawPlayer) == true
        and SC.Persistence.isPending(sawRecord.id),
    "a completed-before-poll saw receipt survives document validation")
local sawSaved, sawOutgoing = SC.Persistence.save(sawPlayer)
check(sawSaved == true
        and sawOutgoing.companions[sawRecord.id].productionAction.orderId
            == "production-order:7"
        and sawOutgoing.companions[sawRecord.id].productionAction.beforeIds
            == "|stable:lf-item:old-a|stable:lf-item:old-b|",
    "an unresolved saw receipt keeps its stable output baseline for later reconciliation")

-- A malformed top-level actor bucket cannot be treated as empty, because the
-- next save would erase it. It also must fail before a subsystem is invoked.
check(SC.Persistence.reset() == true, "mixed-key state resets cleanly")
local subsystemCalls = 0
local priorCommunity = SC.Community
SC.Community = {
    restore = function() subsystemCalls = subsystemCalls + 1 return true end,
    export = function() return {} end,
}
local malformedDocument = {
    schema = SC.Identity.saveSchema, companions = {},
    factionActors = "not-a-table", community = { sentinel = "untouched" },
}
local malformedPlayer, malformedData = playerFor(malformedDocument)
local malformedRestored, malformedReason = SC.Persistence.restore(malformedPlayer)
local malformedSaved = SC.Persistence.save(malformedPlayer)
check(malformedRestored == false
        and string.find(tostring(malformedReason), "factionActors", 1, true) ~= nil
        and subsystemCalls == 0,
    "malformed factionActors blocks before subsystem restore")
check(malformedSaved == false and malformedData.document == malformedDocument
        and malformedData.document.community.sentinel == "untouched",
    "malformed factionActors leaves the exact prior document assigned")

check(SC.Persistence.reset() == true, "malformed bucket block resets explicitly")
local mutatingRaw = { sentinel = "original", nested = { value = 17 } }
SC.Community = {
    restore = function(input)
        input.sentinel = "mutated"
        input.nested.value = -1
        return false, "injected mutating subsystem rejection"
    end,
    export = function() return { sentinel = "replacement" } end,
}
local mutatingDocument = {
    schema = SC.Identity.saveSchema, companions = {}, factionActors = {},
    community = mutatingRaw,
}
local mutatingPlayer = playerFor(mutatingDocument)
check(SC.Persistence.restore(mutatingPlayer) == true,
    "subsystem rejection commits raw quarantine rather than gameplay state")
local mutatingSaved, mutatingOutgoing = SC.Persistence.save(mutatingPlayer)
check(mutatingSaved == true
        and mutatingOutgoing.community.sentinel == "original"
        and mutatingOutgoing.community.nested.value == 17
        and mutatingRaw.sentinel == "original" and mutatingRaw.nested.value == 17,
    "mutating restore adapter receives a disposable copy and cannot corrupt passthrough raw data")

-- Manual subsystem retry is the same trust boundary as initial restore. Both a
-- thrown adapter and an explicit rejection may mutate only their disposable
-- input; the quarantined raw value must remain byte-for-value saveable.
local subsystemRetryMode = "throw"
SC.Community.restore = function(input)
    input.sentinel = "retry-mutated"
    input.nested.value = -99
    if subsystemRetryMode == "throw" then
        error("injected mutating subsystem retry exception")
    end
    if subsystemRetryMode == "false" then
        return false, "injected mutating subsystem retry rejection"
    end
    return true
end
local threwRetry = SC.Persistence.retrySubsystem("community")
check(threwRetry == false
        and SC.Persistence.quarantineSnapshot().subsystems.community ~= nil,
    "throwing subsystem retry remains quarantined")
local threwSaved, threwOutgoing = SC.Persistence.save(mutatingPlayer)
check(threwSaved == true and deepEqual(threwOutgoing.community, mutatingRaw),
    "throwing mutating subsystem retry preserves untouched raw state")

subsystemRetryMode = "false"
local rejectedRetry = SC.Persistence.retrySubsystem("community")
check(rejectedRetry == false
        and SC.Persistence.quarantineSnapshot().subsystems.community ~= nil,
    "false subsystem retry remains quarantined")
local rejectedSaved, rejectedOutgoing = SC.Persistence.save(mutatingPlayer)
check(rejectedSaved == true and deepEqual(rejectedOutgoing.community, mutatingRaw),
    "false mutating subsystem retry preserves untouched raw state")

subsystemRetryMode = "success"
check(SC.Persistence.retrySubsystem("community") == true
        and SC.Persistence.quarantineSnapshot().subsystems.community == nil,
    "successful disposable subsystem retry releases quarantine")
SC.Community = priorCommunity

-- tradeRecovery is a first-class quarantined subsystem and must use the same
-- disposable retry boundary as the other subsystem documents.
check(SC.Persistence.reset() == true, "community retry state resets before trade recovery")
local priorTrade = SC.Trade
local tradeRetryMode = "reject"
local tradeRaw = { queue = { { id = "recovery-1", phase = "rollback" } } }
SC.Trade = {
    restore = function(input)
        input.queue[1].phase = "mutated-disposable-copy"
        if tradeRetryMode == "reject" then
            return false, "injected trade recovery rejection"
        end
        return true
    end,
    export = function() return {} end,
}
local tradeDocument = {
    schema = SC.Identity.saveSchema, companions = {}, factionActors = {},
    tradeRecovery = tradeRaw,
}
local tradePlayer = playerFor(tradeDocument)
check(SC.Persistence.restore(tradePlayer) == true
        and SC.Persistence.quarantineSnapshot().subsystems.tradeRecovery ~= nil
        and tradeRaw.queue[1].phase == "rollback",
    "rejected trade recovery restore keeps untouched raw quarantine")
tradeRetryMode = "success"
check(SC.Persistence.retrySubsystem("tradeRecovery") == true
        and SC.Persistence.quarantineSnapshot().subsystems.tradeRecovery == nil,
    "manual trade recovery retry resolves through its canonical owner")
SC.Trade = priorTrade

-- Field Work rejection gets its own diagnostic and retains the exact raw
-- envelope while unrelated sections keep their existing restore policy.
do
    local persistence = SC.Persistence
    local fieldWork = assert(SC.FieldWork, "field-work fixture must load the actual adapter")
    local previousFieldWork = fieldWork.export()
    local previousFirstMeeting = SC.FirstMeeting
    local restoreFieldWork = fieldWork.restore
    local sibling, siblingRestores = nil, 0
    SC.FirstMeeting = {
        restore = function(input)
            sibling, siblingRestores = input, siblingRestores + 1
            return true
        end,
        export = function() return sibling end,
    }
    check(persistence.reset() and restoreFieldWork({ schema = 1, serial = 5, recentVehicleId = 91 }),
        "field-work fixture seeds live progress before restoring an invalid section")

    local raw = { schema = 987, serial = 41, recentVehicleId = 7, marker = { count = 17 } }
    local siblingRaw = { sentinel = "sibling accepted" }
    local fieldPlayer = playerFor({
        schema = SC.Identity.saveSchema, companions = {}, factionActors = {},
        fieldWork = raw, firstMeeting = siblingRaw,
    })
    local priorDiagnostics = SC.Diagnostics.snapshot()
    check(persistence.restore(fieldPlayer), "invalid field work does not block the surrounding save")
    local quarantined = persistence.quarantineSnapshot().subsystems
    check(quarantined.fieldWork and quarantined.fieldWork.path == "$.fieldWork"
        and quarantined.fieldWork.reason == "invalid_field_work_save" and not quarantined.firstMeeting,
        "only the malformed field-work section enters quarantine")
    local diagnostics = SC.Diagnostics.snapshot()
    local fieldDiagnostic = diagnostics["field-work:global"]
    check(fieldDiagnostic and fieldDiagnostic.lastMessage == "subsystem save quarantined"
        and fieldDiagnostic.lastDetail == "invalid_field_work_save"
        and fieldDiagnostic.count == (priorDiagnostics["field-work:global"]
            and priorDiagnostics["field-work:global"].count or 0) + 1
        and deepEqual(diagnostics["core:global"], priorDiagnostics["core:global"]),
        "field-work rejection has its own diagnostic and leaves core cooldown state alone")
    check(fieldWork.recentVehicleId() == 91 and siblingRestores == 1 and deepEqual(sibling, siblingRaw),
        "rejection preserves current field work and restores the independent sibling once")
    local saved, outgoing = persistence.save(fieldPlayer)
    check(saved and deepEqual(outgoing.fieldWork, raw) and deepEqual(outgoing.firstMeeting, siblingRaw),
        "save preserves the quarantined raw section and the accepted sibling")
    check(persistence.retrySubsystem("fieldWork") == false
        and persistence.quarantineSnapshot().subsystems.fieldWork ~= nil,
        "unchanged field-work validation cannot release the quarantine")

    fieldWork.restore = function(input)
        input.schema, input.marker.count = 1, -1
        return restoreFieldWork(input)
    end
    check(persistence.retrySubsystem("fieldWork")
        and persistence.quarantineSnapshot().subsystems.fieldWork == nil
        and fieldWork.recentVehicleId() == 7 and raw.schema == 987 and raw.marker.count == 17,
        "a successful retry publishes repaired state through the real adapter without mutating raw")
    fieldWork.restore = restoreFieldWork
    saved, outgoing = persistence.save(fieldPlayer)
    check(saved and outgoing.fieldWork.schema == 1 and outgoing.fieldWork.serial == 41
        and outgoing.fieldWork.recentVehicleId == 7 and outgoing.fieldWork.marker == nil,
        "save uses current field-work state once quarantine clears")

    check(persistence.reset(), "missing-section fixture starts a fresh persistence transaction")
    local absentPlayer = playerFor({ schema = SC.Identity.saveSchema, companions = {}, factionActors = {} })
    check(persistence.restore(absentPlayer) and fieldWork.recentVehicleId() == 7
        and sibling == nil and siblingRestores == 2,
        "an absent field-work section stays untouched while an absent First Meeting resets")

    check(persistence.reset(), "missing-owner fixture starts cleanly")
    SC.FieldWork = nil
    local unavailablePlayer = playerFor({
        schema = SC.Identity.saveSchema, companions = {}, factionActors = {}, fieldWork = raw,
    })
    check(persistence.restore(unavailablePlayer)
        and persistence.quarantineSnapshot().subsystems.fieldWork.reason == "subsystem restore adapter is unavailable",
        "opaque field work still enters quarantine when its adapter is absent")
    saved, outgoing = persistence.save(unavailablePlayer)
    check(saved and deepEqual(outgoing.fieldWork, raw),
        "an unavailable field-work adapter does not remove the section from the envelope")

    SC.FieldWork, SC.FirstMeeting = fieldWork, previousFirstMeeting
    check(restoreFieldWork(previousFieldWork), "restore the real field-work fixture state")
end

-- Accepted actor records use a normalized working record for activation, but
-- must retain and re-emit their untouched accepted raw value until activation
-- succeeds. A legacy inventory makes any accidental normalized write visible.
check(SC.Persistence.reset() == true, "subsystem retry state resets cleanly")
local function legacyRecord(id, recruited, factionId)
    local value = record(id)
    value.recruited = recruited == true
    value.factionId = factionId
    value.inventory = {
        {
            type = "Base.Katana", condition = 7,
            forwardOnly = { marker = "must-survive-normalization" },
        },
    }
    value.forwardOnly = { schema = 77, marker = id }
    return value
end

local priorCellForRaw = getCell
local priorBeginForRaw = SC.Actor.beginSpawn
local priorPollForRaw = SC.Actor.pollSpawn
local priorFactionsForRaw = SC.Factions
getCell = function()
    return { getGridSquare = function() return { x = 10, y = 20, z = 0 } end }
end
SC.Actor.beginSpawn = function()
    return nil, "invalid injected terminal activation"
end
SC.Actor.pollSpawn = function()
    error("terminal beginSpawn rejection must not produce a poll ticket")
end
SC.provideRole("survivorGroups", "Factions")
SC.Factions = {
    group = function(id)
        if id == "raw-household" then return { id = id } end
        return nil
    end,
}

local terminalCompanion = legacyRecord("sc-raw-terminal", true, "raw-household")
local terminalFaction = legacyRecord("sc-raw-faction-terminal", false, "raw-household")
local terminalDocument = {
    schema = SC.Identity.saveSchema,
    companions = { [terminalCompanion.id] = terminalCompanion },
    factionActors = { [terminalFaction.id] = terminalFaction },
}
local terminalPlayer = playerFor(terminalDocument)
check(SC.Persistence.restore(terminalPlayer) == true,
    "terminal actor activation failures do not reject the accepted document")
local terminalPending = SC.Persistence.pendingSnapshot()
check(terminalPending[terminalCompanion.id].status == "quarantined"
        and terminalPending[terminalFaction.id].status == "quarantined",
    "companion and faction actor enter terminal activation quarantine")
local terminalSaved, terminalOutgoing = SC.Persistence.save(terminalPlayer)
check(terminalSaved == true
        and deepEqual(terminalOutgoing.companions[terminalCompanion.id], terminalCompanion)
        and deepEqual(terminalOutgoing.factionActors[terminalFaction.id], terminalFaction),
    "terminal activation quarantine re-emits untouched companion and faction raw records")

check(SC.Persistence.retry(terminalCompanion.id) == true
        and SC.Persistence.retry(terminalFaction.id) == true,
    "manual retry schedules both terminal actor classes")
local retrySaved, retryOutgoing = SC.Persistence.save(terminalPlayer)
check(retrySaved == true
        and deepEqual(retryOutgoing.companions[terminalCompanion.id], terminalCompanion)
        and deepEqual(retryOutgoing.factionActors[terminalFaction.id], terminalFaction),
    "pending manual retries retain bucket identity and untouched raw records")

-- A faction actor may first be quarantined because its group is unavailable.
-- Once the group appears, the quarantine-to-pending manual path must attach
-- the same raw record instead of retaining only validateRecord's normalized
-- working value.
check(SC.Persistence.reset() == true, "terminal raw records reset cleanly")
SC.Factions = { group = function() return nil end }
local delayedFaction = legacyRecord("sc-raw-faction-delayed", false, "delayed-household")
local delayedDocument = {
    schema = SC.Identity.saveSchema, companions = {},
    factionActors = { [delayedFaction.id] = delayedFaction },
}
local delayedPlayer = playerFor(delayedDocument)
check(SC.Persistence.restore(delayedPlayer) == true
        and not SC.Persistence.isPending(delayedFaction.id)
        and SC.Persistence.quarantineSnapshot().factionActors[delayedFaction.id] ~= nil,
    "unavailable faction keeps its actor in raw quarantine")
SC.Factions = {
    group = function(id)
        if id == "delayed-household" then return { id = id } end
        return nil
    end,
}
check(SC.Persistence.retry(delayedFaction.id) == true
        and SC.Persistence.isPending(delayedFaction.id),
    "manual faction retry moves accepted raw state back to pending")
local delayedSaved, delayedOutgoing = SC.Persistence.save(delayedPlayer)
check(delayedSaved == true
        and deepEqual(delayedOutgoing.factionActors[delayedFaction.id], delayedFaction),
    "quarantine-to-pending faction retry re-emits untouched raw state")

check(SC.Persistence.reset() == true, "manual faction retry state resets cleanly")
getCell = priorCellForRaw
SC.Actor.beginSpawn = priorBeginForRaw
SC.Actor.pollSpawn = priorPollForRaw
SC.Factions = priorFactionsForRaw

-- Build a real pending spawn ticket, then inject every checked cancellation
-- boundary. False and thrown cancellation outcomes retain the same ticket and
-- pending record rather than silently replacing/resetting it.
check(SC.Persistence.reset() == true, "subsystem quarantine resets explicitly")
local priorCell = getCell
getCell = function()
    return { getGridSquare = function() return { x = 10, y = 20, z = 0 } end }
end
local priorBeginSpawn = SC.Actor.beginSpawn
local priorPollSpawn = SC.Actor.pollSpawn
local priorCancelSpawn = SC.Actor.cancelSpawn
local ticket = { identity = "retained-ticket" }
SC.Actor.beginSpawn = function(_, profile)
    check(profile.speechColorKey == "lavender", "restore propagates the saved speech colour to spawn")
    return ticket, "spawn_pending"
end
SC.Actor.pollSpawn = function(value)
    check(value == ticket, "restore pulse polls the owned ticket")
    return nil, "spawn_pending"
end
local cancelMode = "false"
SC.Actor.cancelSpawn = function(value)
    check(value == ticket, "cancellation receives the exact pending ticket")
    if cancelMode == "throw" then error("injected cancellation exception") end
    if cancelMode == "false" then return false, "injected cancellation refusal" end
    return true
end

local firstDocument = {
    schema = SC.Identity.saveSchema,
    companions = { ["sc-ticket-one"] = record("sc-ticket-one") }, factionActors = {},
}
local firstPlayer = playerFor(firstDocument)
check(SC.Persistence.restore(firstPlayer) == true
        and SC.Persistence.pendingSnapshot()["sc-ticket-one"].hasSpawnTicket == true,
    "initial import retains a deferred spawn ticket")

local replacementDocument = {
    schema = SC.Identity.saveSchema,
    companions = { ["sc-ticket-two"] = record("sc-ticket-two") }, factionActors = {},
}
local replacementPlayer = playerFor(replacementDocument)
local replaced, replaceReason = SC.Persistence.restore(replacementPlayer)
check(replaced == false
        and string.find(tostring(replaceReason), "cancellation refusal", 1, true) ~= nil
        and SC.Persistence.isPending("sc-ticket-one")
        and not SC.Persistence.isPending("sc-ticket-two")
        and SC.Persistence.pendingSnapshot()["sc-ticket-one"].hasSpawnTicket == true,
    "document replacement retains old pending state when cancellation returns false")

cancelMode = "throw"
local retried, retryReason = SC.Persistence.retry("sc-ticket-one")
check(retried == false
        and string.find(tostring(retryReason), "cancellation exception", 1, true) ~= nil
        and SC.Persistence.pendingSnapshot()["sc-ticket-one"].hasSpawnTicket == true,
    "manual retry retains its ticket when cancellation throws")
local emptyPlayer = playerFor(nil)
local emptied, emptyReason = SC.Persistence.restore(emptyPlayer)
check(emptied == false
        and string.find(tostring(emptyReason), "cancellation exception", 1, true) ~= nil
        and SC.Persistence.pendingSnapshot()["sc-ticket-one"].hasSpawnTicket == true,
    "empty-document restore cannot discard a ticket after cancellation throws")

cancelMode = "false"
local reset, resetReason = SC.Persistence.reset()
check(reset == false
        and string.find(tostring(resetReason), "cancellation refusal", 1, true) ~= nil
        and SC.Persistence.pendingSnapshot()["sc-ticket-one"].hasSpawnTicket == true,
    "reset retains pending ticket/state after cancellation refusal")

cancelMode = "true"
check(SC.Persistence.reset() == true and SC.Persistence.pendingCount() == 0,
    "successful cancellation permits the deferred-state reset to commit")

-- Initial activation exceptions are isolated from document import. The raw
-- record remains pending and saveable after the pulse throws.
SC.Actor.beginSpawn = function() error("injected initial restore-pulse exception") end
SC.Actor.pollSpawn = priorPollSpawn
local pulseDocument = {
    schema = SC.Identity.saveSchema,
    companions = { ["sc-pulse-retained"] = record("sc-pulse-retained") }, factionActors = {},
}
local pulsePlayer = playerFor(pulseDocument)
local pulseRestored = SC.Persistence.restore(pulsePlayer)
local committed, commitReason = SC.Persistence.restoreStatus()
check(pulseRestored == true and committed == true and commitReason == nil
        and SC.Persistence.isPending("sc-pulse-retained"),
    "initial restore-pulse exception preserves a committed pending import")
local pulseSaved, pulseOutgoing = SC.Persistence.save(pulsePlayer)
check(pulseSaved == true and pulseOutgoing.companions["sc-pulse-retained"] ~= nil,
    "pulse exception cannot turn imported raw data into a destructive save failure")

SC.Actor.beginSpawn = priorBeginSpawn
SC.Actor.pollSpawn = priorPollSpawn
SC.Actor.cancelSpawn = priorCancelSpawn
getCell = priorCell

-- LF-002 boundary: a provider-unavailable record at the configured inventory
-- depth and count must round-trip every equipment/personal/skill/faction field.
check(SC.Persistence.reset() == true, "pulse-exception state resets cleanly")
local maximumItems = SC.Config.get("persistence", "maxSavedInventoryItems")
local maximumDepth = SC.Config.get("persistence", "maxSavedInventoryDepth")
local roots, first, cursor = {}, nil, nil
for index = 1, maximumItems do
    local node = {
        id = "item-" .. tostring(index), type = "Base.Item" .. tostring(index),
        children = {}, weaponParts = {},
    }
    if index == 1 then
        node.favorite = true
        node.personal = {
            version = 1, ownerId = "sc-max-pending", key = "keepsake-key", kind = "memento",
        }
        first, cursor = node, node
        roots[#roots + 1] = node
    elseif index <= maximumDepth then
        cursor.children[1] = node
        cursor = node
    else
        roots[#roots + 1] = node
    end
end
local maximumRecord = record("sc-max-pending")
maximumRecord.inventory = {
    schema = 2, complete = true, count = maximumItems, roots = roots, legacy = false,
    equipment = {
        primary = "item-1", secondary = "item-2",
        worn = { { id = "item-3", location = "Torso1" } },
        attached = { { id = "item-4", location = "Belt Left" } },
    },
}
local maximumDocument = {
    schema = SC.Identity.saveSchema,
    companions = { ["sc-max-pending"] = maximumRecord }, factionActors = {},
}
local maximumPlayer = playerFor(maximumDocument)
check(SC.Persistence.restore(maximumPlayer) == true
        and SC.Persistence.isPending("sc-max-pending"),
    "configured maximum inventory depth/count imports while provider/world is unavailable")
local maximumSaved, maximumOutgoing = SC.Persistence.save(maximumPlayer)
check(maximumSaved == true
        and deepEqual(maximumOutgoing.companions["sc-max-pending"], maximumRecord),
    "maximum pending inventory re-emits field-for-field including equipment, skills, personal and faction data")

-- One item over the configured limit is quarantined as untouched raw data. It
-- may be saved as passthrough, but it is never truncated to the valid maximum.
check(SC.Persistence.reset() == true, "maximum-boundary state resets cleanly")
local overflowRecord = record("sc-overflow-pending")
local overflowRoots = {}
for index = 1, maximumItems + 1 do
    overflowRoots[index] = {
        id = "overflow-" .. tostring(index), type = "Base.Overflow",
        children = {}, weaponParts = {},
    }
end
overflowRecord.inventory = {
    schema = 2, complete = true, count = maximumItems + 1,
    roots = overflowRoots, legacy = false,
    equipment = { worn = {}, attached = {} },
}
local overflowDocument = {
    schema = SC.Identity.saveSchema,
    companions = { ["sc-overflow-pending"] = overflowRecord }, factionActors = {},
}
local overflowPlayer = playerFor(overflowDocument)
check(SC.Persistence.restore(overflowPlayer) == true
        and not SC.Persistence.isPending("sc-overflow-pending")
        and SC.Persistence.quarantineSnapshot().companions["sc-overflow-pending"] ~= nil,
    "one-over inventory is rejected from gameplay state")
local overflowSaved, overflowOutgoing = SC.Persistence.save(overflowPlayer)
check(overflowSaved == true
        and overflowOutgoing.companions["sc-overflow-pending"].inventory.count
            == maximumItems + 1
        and #overflowOutgoing.companions["sc-overflow-pending"].inventory.roots
            == maximumItems + 1
        and deepEqual(overflowOutgoing.companions["sc-overflow-pending"], overflowRecord),
    "one-over failure preserves the complete prior record instead of truncating it")

-- Periodic saves stage a complete document without exposing intermediate
-- subsystem/actor copies. A deliberately advancing sub-millisecond clock makes
-- the 0.75 ms slices observable in the headless VM.
check(SC.Persistence.reset() == true, "scheduled-save test starts cleanly")
local stagedStore = SC_TEST_SET_WORLD_STORE({ document = { sentinel = "prior-complete" } })
local stagedPlayer = { getModData = function() return {} end }
local priorTimestamp = getTimestampMs
local stagedClock = 2000
getTimestampMs = function()
    stagedClock = stagedClock + 0.2
    return stagedClock
end
local onCompleteCount, completedDocument = 0, nil
local expeditionOwner = SC.Expedition
local activeReceipt = { radioSession = "camp-checkpoint", slotSqlId = 2,
    integration = { tripId = "camp-checkpoint", member = "early" } }
SC.Expedition = { export = function() return activeReceipt end }
local ordinaryRequested, _, ordinaryJob = SC.Persistence.requestScheduledSave(stagedPlayer)
local requested, requestReason, saveJob = SC.Persistence.requestCampReturnSave(stagedPlayer, function(document)
    onCompleteCount = onCompleteCount + 1
    if SC.Persistence.refreshCampReturnCheckpoint(document, "camp-checkpoint", 2) then
        completedDocument = document
    end
end)
check(ordinaryRequested and requested == true and requestReason == "requested"
        and stagedStore.document.sentinel == "prior-complete"
        and SC.Persistence.hasScheduledCampReturn()
        and SC.Persistence.isScheduledSavePending(saveJob)
        and not SC.Persistence.isScheduledSavePending(ordinaryJob),
    "the return checkpoint replaces an ordinary draft and leaves the prior document assigned")
check(SC.Persistence.requestCampReturnSave(stagedPlayer, function() end) == false
        and SC.Persistence.requestScheduledSave(stagedPlayer, function() end) == false
        and SC.Persistence.requestScheduledSave(stagedPlayer) == true,
    "a second callback cannot claim the in-progress job")
local stagedStatus, stagedOutgoing
local stagedYielded = false
local scheduledNotices, noticedDocument, completionCountAtNotice = 0, nil, nil
SC.Lifecycle.on("persistence-after-save", "test-scheduled-publication", function()
    scheduledNotices = scheduledNotices + 1
    noticedDocument = stagedStore.document
    completionCountAtNotice = onCompleteCount
end)
for _ = 1, 10000 do
    stagedStatus, stagedOutgoing = SC.Persistence.pulse()
    if stagedStatus == "yielded" then
        stagedYielded = true
        check(stagedStore.document.sentinel == "prior-complete" and scheduledNotices == 0,
            "yielded save pulse never publishes partial staging")
        if saveJob.phase == "final" or saveJob.phase == "commit" then
            activeReceipt.integration.member = "current"
        end
    else break end
end
check(stagedYielded and stagedStatus == "complete"
        and type(stagedOutgoing) == "table"
        and stagedStore.document == stagedOutgoing
        and stagedStore.document.sentinel == nil,
    "scheduled save completes through bounded pulses and commits once")
check(scheduledNotices == 1 and noticedDocument == stagedOutgoing and completionCountAtNotice == 0,
    "the scheduled save notice follows publication exactly once and precedes completion")
check(completedDocument == stagedOutgoing and onCompleteCount == 1
        and not SC.Persistence.isScheduledSavePending(saveJob)
        and completedDocument.expedition.integration.member == "current"
        and completedDocument.viewSlot.slotSqlId == 2,
    "the single completion runs after publication and records current camp ownership")
check(not SC.Persistence.refreshCampReturnCheckpoint({}, "camp-checkpoint", 2)
        and not SC.Persistence.refreshCampReturnCheckpoint(stagedOutgoing, "old-checkpoint", 2),
    "unpublished documents and stale trips cannot become a camp checkpoint")
SC.Expedition = expeditionOwner

do
    local P = SC.Persistence
    local registry, capture, baseLife = SC.Registry, P.captureRecord, SC.BaseLife
    local function runCampSorters(mode)
        check(P.reset() == true, "camp sorter checkpoint fixture starts cleanly")
        local prior = { sentinel = "last-complete-camp" }
        local store = SC_TEST_SET_WORLD_STORE({ document = prior })
        local entries, contents, epochs = {}, {}, {}
        local base = { id = "test-camp", jobs = {} }
        for index = 1, 3 do
            local id, items = "sc-camp-sorter-" .. tostring(index), {}
            local inventory = { getItems = function() return items end }
            local actor = {
                isDead = function() return false end,
                getInventory = function() return inventory end,
                getX = function() return 10 end, getY = function() return 20 end,
                getZ = function() return 0 end,
            }
            entries[index] = { id = id, actor = actor, recruited = true, runtime = {} }
            contents[id] = items
            base.jobs[index] = { id = "job:" .. tostring(index), type = "sort_floor",
                assignedId = id, target = { zoneId = "intake-" .. tostring(index) } }
        end
        SC.Registry = { records = function() return entries end }
        SC.BaseLife = {
            active = function() return base end,
            export = function() return { activeBaseId = base.id, bases = { [base.id] = base } } end,
            workConsistencyRevision = function() return 1 end,
        }
        P.captureRecord = function(entry)
            local id = entry.id
            epochs[id] = (epochs[id] or 0) + 1
            local snapshot = record(id)
            snapshot.captureEpoch = epochs[id]
            local item = contents[id][1]
            snapshot.fixtureItemId = item and item:getID()
            return snapshot
        end
        local completed = 0
        local entered = P.requestCampReturnSave(stagedPlayer, function() completed = completed + 1 end)
        check(entered and not P.hasUrgentCampReturnRecapture() and not P.campReturnHoldsSorting(),
            "initial return capture leaves sorting transfers running")
        local status, snapshot, changed, held
        local interrupted = mode == "cancel" or mode == "timeout"
        local function transfer(index)
            local id = entries[index].id
            local itemId = 100 + index
            contents[id][1] = { getID = function() return itemId end,
                getModData = function() return {} end }
            local target = base.jobs[index].target
            target.floorCargo = { zoneId = target.zoneId, itemId = itemId, x = 10, y = 20, z = 0 }
            target.floorStack = { ids = { itemId } }
        end
        for _ = 1, 10000 do
            status, snapshot = P.pulse()
            if not changed and epochs[entries[2].id] == 1 then
                -- Both owners pick up an exact floor item after capture.
                for index = 1, 2 do transfer(index) end
                changed = true
            end
            if not held and P.campReturnHoldsSorting() then
                held = true
                check(P.hasUrgentCampReturnRecapture() and store.document == prior,
                    "the late barrier becomes urgent without publishing its partial return draft")
                if mode == "external" then
                    -- Player or emergency inventory effects can still happen.
                    -- Prove the previously clean owner at the final barrier.
                    transfer(3)
                elseif mode == "timeout" then
                    stagedClock = stagedClock + 4100
                    check(not P.campReturnHoldsSorting() and P.hasUrgentCampReturnRecapture(),
                        "a slow recapture releases the sorting hold at its wall-clock limit")
                end
                if interrupted then
                    check(P.cancelPendingSave("fixture cancellation")
                            and not P.campReturnHoldsSorting()
                            and not P.hasUrgentCampReturnRecapture(),
                        "cancelling the return draft releases an inventory hold immediately")
                    break
                end
            end
            if status ~= "yielded" then break end
        end
        check(changed and held and not P.campReturnHoldsSorting()
                and not P.hasUrgentCampReturnRecapture(),
            "the return draft leaves no retained sorting hold")
        if interrupted then
            check(completed == 0 and store.document == prior, "cancel retains the previous complete camp save")
        else
            local published = store.document
            check(status == "complete" and completed == 1 and published == snapshot
                    and epochs[entries[1].id] == 2 and epochs[entries[2].id] == 2
                    and epochs[entries[3].id] == (mode == "external" and 2 or 1),
                "the return checkpoint recaptures every changed owner once, then publishes once")
            local jobs = published.baseLife.bases[base.id].jobs
            for index = 1, (mode == "external" and 3 or 2) do
                local id, itemId = entries[index].id, 100 + index
                check(jobs[index].assignedId == id and jobs[index].target.floorCargo.itemId == itemId
                        and jobs[index].target.floorStack.ids[1] == itemId
                        and published.companions[id].captureEpoch == 2
                        and published.companions[id].fixtureItemId == itemId,
                    "the published worker and floor job both use the updated custody receipt")
            end
        end
    end
    runCampSorters()
    runCampSorters("cancel")
    runCampSorters("timeout")
    runCampSorters("external")
    SC.Registry, P.captureRecord, SC.BaseLife = registry, capture, baseLife
end

do
    check(SC.Persistence.reset() == true, "inventory churn fixture starts cleanly")
    local prior = { sentinel = "last-complete-inventory" }
    local store = SC_TEST_SET_WORLD_STORE({ document = prior })
    local id, items = "sc-churning-inventory", {}
    local inventory = { getItems = function() return items end }
    local actor = {
        isDead = function() return false end,
        getInventory = function() return inventory end,
        getX = function() return 10 end, getY = function() return 20 end,
        getZ = function() return 0 end,
    }
    local entry = { id = id, actor = actor, recruited = true, runtime = {} }
    local registry, capture = SC.Registry, SC.Persistence.captureRecord
    SC.Registry = {
        records = function() return { entry } end,
        byId = function(key) if key == id then return entry end end,
    }
    local captures, busyUntil = 0, nil
    SC.Persistence.captureRecord = function(worker)
        check(worker == entry, "only the changing actor is recaptured")
        captures = captures + 1
        if captures == 2 then busyUntil = stagedClock + 100 end
        if busyUntil and stagedClock < busyUntil then return nil, "inventory changed during capture" end
        local snapshot = record(id)
        snapshot.captureEpoch = captures
        return snapshot
    end
    check(SC.Persistence.requestScheduledSave(stagedPlayer), "capture changing actor in the background")
    local status, result, changed, waited
    for _ = 1, 10000 do
        status, result = SC.Persistence.pulse()
        if captures == 1 and not changed then
            items[1] = { getModData = function() return {} end }
            changed = true
        end
        if status ~= "yielded" then break end
        if result == "inventory_settling" then
            waited = true
            check(store.document == prior, "the previous complete snapshot stays published during the wait")
        end
    end
    SC.Registry, SC.Persistence.captureRecord = registry, capture
    check(changed and waited and captures == 3 and status == "complete"
        and store.document.companions[id].captureEpoch == 3,
        "a short inventory mutation burst recaptures the actor and publishes the fresh snapshot")
end

-- Work receipts and marked actor cargo are one persistence consistency unit.
-- A ledger mutation after baseLife export must reject that mixed staging pass
-- even when registry and inventory object identities remain stable, then
-- restart once and publish only the coherent revision.
check(SC.Persistence.reset() == true,
    "work-ledger barrier test resets scheduled persistence")
local realBaseLife = SC.BaseLife
local workRevision, workExports = 41, 0
local largeWorkExport = { work = { receipts = {}, orders = {} }, payload = {} }
for index = 1, 1024 do largeWorkExport.payload[index] = index end
SC.BaseLife = {
    export = function()
        workExports = workExports + 1
        return largeWorkExport
    end,
    workConsistencyRevision = function() return workRevision end,
}
local workPrior = { sentinel = "prior-work-consistent" }
local workStore = SC_TEST_SET_WORLD_STORE({ document = workPrior })
local workRequested = SC.Persistence.requestScheduledSave(stagedPlayer)
local workStatus, workReason, revisionChanged = nil, nil, false
for _ = 1, 10000 do
    workStatus, workReason = SC.Persistence.pulse()
    if workExports > 0 and not revisionChanged then
        workRevision, revisionChanged = workRevision + 1, true
    end
    if workStatus ~= "yielded" then break end
end
check(workRequested == true and revisionChanged and workStatus == "complete"
        and workStore.document ~= workPrior and workStore.document == workReason
        and workExports >= 2,
    "one cross-slice receipt/marker mutation restarts and publishes a coherent document")

check(SC.Persistence.reset() == true,
    "unchanged work-ledger control resets scheduled persistence")
workExports = 0
local stableWorkStore = SC_TEST_SET_WORLD_STORE({ document = { sentinel = "stable-work" } })
local stableWorkRequested = SC.Persistence.requestScheduledSave(stagedPlayer)
local stableWorkStatus, stableWorkOutgoing
for _ = 1, 10000 do
    stableWorkStatus, stableWorkOutgoing = SC.Persistence.pulse()
    if stableWorkStatus ~= "yielded" then break end
end
check(stableWorkRequested == true and workExports > 0
        and stableWorkStatus == "complete"
        and stableWorkStore.document == stableWorkOutgoing,
    "unchanged work-ledger revision still permits one atomic scheduled commit")
SC.BaseLife = realBaseLife

do
    local raw = record("sc-merchant-visit-test")
    raw.recruited, raw.factionId, raw.factionRole, raw.factionLeader = false, nil, nil, false
    raw.merchantId, raw.inventory.preserveNativeIds = "hester", true
    local valid = SC.Persistence.validateMerchantRecord(raw, "hester")
    check(type(valid) == "table" and valid.merchantId == "hester"
        and valid.inventory.preserveNativeIds == true,
        "merchant snapshot retains its identity and exact native inventory policy")
    check(SC.Persistence.validateMerchantRecord(raw, "errol") == nil,
        "a merchant snapshot cannot be restored as another merchant")
    raw.inventory.preserveNativeIds = nil
    check(SC.Persistence.validateMerchantRecord(raw, "hester") == nil,
        "merchant snapshot without exact identities fails closed")

    check(SC.Persistence.reset() == true, "trader barrier test resets scheduled persistence")
    local previous = SC.TraderVisits
    local revision, exports = 1, 0
    local payload = {}
    for index = 1, 1024 do payload[index] = index end
    SC.TraderVisits = {
        saveProof = function() return tostring(revision) end,
        export = function()
            exports = exports + 1
            return { version = 1, revision = revision, payload = payload }
        end,
    }
    local store = SC_TEST_SET_WORLD_STORE({ document = { sentinel = "prior-trader-consistent" } })
    local started = SC.Persistence.requestScheduledSave(stagedPlayer)
    local status, document, changed
    for _ = 1, 10000 do
        status, document = SC.Persistence.pulse()
        if status == "yielded" and exports == 1 and not changed then
            revision, changed = 2, true
        end
        if status ~= "yielded" then break end
    end
    SC.TraderVisits = previous
    check(started == true and changed and status == "complete" and exports >= 2
        and store.document == document and document.traderVisits.revision == 2,
        "an exact trader receipt mutation restarts the scheduled capture before publication")
end

check(SC.Persistence.requestScheduledSave(stagedPlayer, function()
    onCompleteCount = onCompleteCount + 1
end) == true,
    "a second scheduled save can enter staging")
local synchronous, synchronousDocument = SC.Persistence.save(stagedPlayer)
check(synchronous == true and type(synchronousDocument) == "table"
        and SC.Persistence.pulse() == "idle" and onCompleteCount == 1,
    "synchronous OnSave-style capture cancels staging and commits a fresh document")
getTimestampMs = priorTimestamp

do
    local P = SC.Persistence
    check(P.reset() == true, "remote arrival transaction starts cleanly")
    local oldRegistry, oldActor, oldVehicle = SC.Registry, SC.Actor, SC.Vehicle
    local oldExpedition, oldView, oldCopy = SC.Expedition, SC.ViewSession, SC.StableValue.copyStrict
    local oldCapture, oldSplit, oldSpecific = P.captureRecord, SCSplitScreenProbe, getSpecificPlayer
    local oldFactions, oldOddballs, oldClock = SC.Factions, SC.Oddballs, getTimestampMs
    local area = {x1 = 8, y1 = 18, x2 = 15, y2 = 25, z = 0}
    local camp = {id = "staged-return-camp", arrival = area}
    local active, names, crew, reads = {}, {}, {}, {}
    local square = {
        getX = function() return 10 end,
        getY = function() return 20 end,
        getZ = function() return 0 end,
    }
    for index, id in ipairs({"sc-arrival-one", "sc-arrival-two", "sc-unrelated"}) do
        local actor = {
            isDead = function() return false end,
            getVehicle = function() return nil end,
            getCurrentSquare = function() return square end,
            isExistInTheWorld = function(self) return self:getCurrentSquare() ~= nil end,
            isAddedToModelManager = function(self) return self:getCurrentSquare() ~= nil end,
            isScheduled = function(self) return self:getCurrentSquare() ~= nil end,
        }
        active[id] = {id = id, recruited = true, actor = actor, runtime = {}, nativeId = 200 + index}
        names[actor] = id
        if index < 3 then crew[index] = actor end
    end
    SC.Registry = {
        records = function()
            local records = {}
            for _, id in ipairs({"sc-arrival-one", "sc-arrival-two", "sc-unrelated"}) do
                if active[id] then records[#records + 1] = active[id] end
            end
            return records
        end,
        isValidId = oldRegistry.isValidId,
        idOf = function(actor) return names[actor] end,
        byId = function(id) return active[id] end,
        isActive = function(actor, id) return active[id] and active[id].actor == actor end,
    }
    local allowFlush, flushes, removals, worldCopies = false, 0, 0, 0
    local failRemoval, oldExports, finalizedExports = false, 0, 0
    local strictCopies, unrelatedCondition = {}, 3
    local changedAfterCapture = false
    SC.Actor = {
        remove = function(actor)
            check(P.remoteArrivalDurable(9), "removal follows the checked native flush")
            removals = removals + 1
            if failRemoval then failRemoval = false return false, "fixture_remove_pending" end
            active[names[actor]] = nil
            actor.getCurrentSquare = function() return nil end
            return true
        end,
    }
    SC.Vehicle = {}
    SC.ViewSession = { owner = function() return nil end }
    SC.Expedition = {
        _remoteCampUnchanged = function(value) return value == camp end,
        export = function()
            oldExports = oldExports + 1
            return {schema = 2, state = "active", slotSqlId = 2}
        end,
        exportRemoteArrival = function()
            finalizedExports = finalizedExports + 1
            if changedAfterCapture then
                active["sc-arrival-one"] = { id = "sc-arrival-one", actor = crew[1], recruited = true, runtime = {} }
            end
            return {schema = 2, state = "idle", slotSqlId = 2, deliveries = {{tripId = "arrival-trip"}}}
        end,
    }
    P.captureRecord = function(worker, _, options)
        reads[worker.id] = (reads[worker.id] or 0) + 1
        local value = record(worker.id)
        if options and options.preserveNativeIds then
            value.inventory.count = 2
            value.inventory.roots = {{id = "i1", type = "Base.Bag_Schoolbag", nativeId = worker.nativeId,
                children = {{id = "i2", type = "Base.Hammer", nativeId = worker.nativeId + 20}}}}
        elseif worker.id == "sc-unrelated" then
            value.inventory.count = 1
            value.inventory.roots = {{id = "i1", type = "Base.Hammer", condition = unrelatedCondition}}
        end
        return value
    end
    SC.StableValue.copyStrict = function(value, options)
        local path = options and options.path
        if path then strictCopies[path] = (strictCopies[path] or 0) + 1 end
        if type(value) == "table" and value.schema == SC.Identity.saveSchema
            and value.companions and value.factionActors then worldCopies = worldCopies + 1 end
        return oldCopy(value, options)
    end
    local prior, published = {sentinel = "old-world"}, 0
    local currentDocument = prior
    local store = SC_TEST_SET_WORLD_STORE(setmetatable({}, {
        __index = function(_, key) if key == "document" then return currentDocument end end,
        __newindex = function(_, key, value)
            if key == "document" then
                currentDocument, published = value, published + 1
            end
        end,
    }))
    SCSplitScreenProbe = {
        remoteArrivalSlotSqlId = function() return 2 end,
        acknowledgeRemoteArrival = function(token, key, document)
            flushes = flushes + 1
            check(token == 9 and key == SC.Identity.worldSaveKey and store.document == document
                    and document.expedition.state == "idle" and document.viewSlot.slotSqlId == 2,
                "the first publication is the finalized full world bound to the correct native slot")
            return allowFlush
        end,
        cancelRemoteArrival = function(token) return token == 9 end,
    }
    getSpecificPlayer = function() return nil end

    local okay, why = P.commitRemoteArrival(crew, camp, 9, {}, "camp")
    check(not okay and why == "remote_arrival_flush_failed:false" and removals == 0
            and not P.remoteArrivalDurable(9),
        "a failed write keeps the original actors attached")
    local arrivalRecord = store.document.companions["sc-arrival-one"]
    check(reads["sc-arrival-one"] == 1 and reads["sc-arrival-two"] == 1 and reads["sc-unrelated"] == 1
            and oldExports == 0 and finalizedExports == 1 and worldCopies == 1 and published == 1
            and arrivalRecord.inventory.preserveNativeIds
            and arrivalRecord.inventory.roots[1].children[1].nativeId == 221
            and arrivalRecord.restoreCamp.x1 == area.x1,
        "remote completion captures each actor once, copies/publishes once, and keeps exact nested cargo")
    check(P.abortRemoteArrival(9) and store.document.expedition.state == "active"
            and not store.document.companions["sc-arrival-one"].restorePrimaryOnly and removals == 0,
        "abort recaptures the active world instead of keeping unacknowledged arrival receipts")

    changedAfterCapture = true
    okay, why = P.commitRemoteArrival(crew, camp, 9, {}, "camp")
    check(not okay and why == "remote_arrival_member_changed_before_save" and flushes == 1
            and store.document.expedition.state == "active",
        "a changed registry record cannot reuse its freshly captured predecessor")
    changedAfterCapture = false
    active["sc-arrival-one"].nativeId = 201

    local factions, oddballs = {}, { encounter = "old" }
    for index = 1, 420 do factions[index] = index end
    SC.Factions = { export = function() return factions end }
    SC.Oddballs = { export = function() return oddballs end }
    getTimestampMs = function() return 300000 end
    local function stageCamp(callback)
        local before = store.document
        local crewBefore, otherBefore = reads["sc-arrival-one"], reads["sc-unrelated"]
        local requested, _, job = P.requestRemoteCampSave(nil, callback)
        check(requested and P.isScheduledSavePending(job), "remote camp schedules the private draft")
        check(P.pulse() == "yielded" and store.document == before and flushes == 1
                and reads["sc-arrival-one"] == crewBefore and reads["sc-unrelated"] == otherBefore,
            "remote draft yields without capturing live actors, publishing, or flushing")
        local status
        for _ = 1, 32 do
            status = P.pulse()
            if status ~= "yielded" then break end
        end
        check(status == "complete" and not P.isScheduledSavePending(job), "remote draft finishes within bounded slices")
    end

    local previousLimit = SC.Config._setForTests("persistenceMaxDocumentEntries", 425)
    local beforeLimit = store.document
    local automatic, _, automaticJob = P.requestScheduledSave(nil)
    check(automatic and P.isScheduledSavePending(automaticJob), "ordinary autosave is waiting in the same lane")
    stageCamp(function() okay, why = P.commitRemoteArrival(crew, camp, 9, {}, "camp") end)
    check(not okay and string.find(tostring(why), "stable value limit exceeded", 1, true)
            and automaticJob.cancelled == "remote camp checkpoint"
            and flushes == 1 and store.document == beforeLimit and removals == 0,
        "the remote draft replaces pending autosave work and retains the original document limit")
    SC.Config._setForTests("persistenceMaxDocumentEntries", previousLimit)

    allowFlush, failRemoval = true, true
    strictCopies = {}
    stageCamp(function()
        oddballs.encounter = "changed after staging"
        unrelatedCondition = 2
        okay, why = P.commitRemoteArrival(crew, camp, 9, {}, "camp")
    end)
    check(not okay and why == "fixture_remove_pending" and P.remoteArrivalDurable(9) and flushes == 2,
        "a post-write detach retry owns the same acknowledged transaction")
    local acknowledged = store.document
    check(strictCopies["$.factions"] == nil and strictCopies["$.oddballs"] == 1
            and acknowledged.factions[420] == 420
            and acknowledged.oddballs.encounter == "changed after staging"
            and acknowledged.companions["sc-unrelated"].inventory.roots[1].condition == 2,
        "the final checkpoint reuses unchanged deep copies but captures changed state and unrelated wear live")
    local crewReads, copied = reads["sc-arrival-one"], worldCopies
    check(P.commitRemoteArrival(crew, camp, 9, {}, "camp") and P.completeRemoteArrival(9)
            and flushes == 2 and reads["sc-arrival-one"] == crewReads and worldCopies == copied
            and store.document == acknowledged and removals == 3,
        "retry detaches the exact crew without a new capture, copy, or flush")

    SC.Registry, SC.Actor, SC.Vehicle = oldRegistry, oldActor, oldVehicle
    SC.Expedition, SC.ViewSession, SC.StableValue.copyStrict = oldExpedition, oldView, oldCopy
    P.captureRecord, SCSplitScreenProbe, getSpecificPlayer = oldCapture, oldSplit, oldSpecific
    SC.Factions, SC.Oddballs, getTimestampMs = oldFactions, oldOddballs, oldClock
end


do
    -- A scheduled save whose world publication is refused must not tell add-ons
    -- that it saved: their capture would describe a save that never committed.
    local refusedNotices, refusedDocument = 0, { sentinel = "prior-refused" }
    SC.Lifecycle.on("persistence-after-save", "test-scheduled-refusal", function()
        refusedNotices = refusedNotices + 1
    end)
    SC_TEST_SET_WORLD_STORE(setmetatable({}, {
        __index = function(_, key) if key == "document" then return refusedDocument end end,
        __newindex = function() error("injected scheduled publication refusal") end,
    }))
    local started, startReason = SC.Persistence.requestScheduledSave(stagedPlayer)
    local status, detail
    for _ = 1, 10000 do
        status, detail = SC.Persistence.pulse()
        if status ~= "yielded" then break end
    end
    SC.Lifecycle.off("persistence-after-save", "test-scheduled-refusal")
    check(started == true, "the refused publication fixture starts a scheduled save: " .. tostring(startReason))
    check(status == "failed" and string.find(tostring(detail), "save assignment failed", 1, true) ~= nil
            and refusedNotices == 0,
        "a refused scheduled publication raises no after-save notice (" .. tostring(status) .. " "
            .. tostring(detail) .. ")")
end

SC_TEST_REPORT = "PERSISTENCE_TRANSACTION_KAHLUA_PASS checks=" .. tostring(checks)
print("PERSISTENCE_TRANSACTION_KAHLUA_PASS checks=" .. tostring(checks))
