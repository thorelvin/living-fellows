-- SPDX-License-Identifier: MIT
-- Exercise the decision owner's real branching against observable controller seams.
local SC = LivingFellows
local pack = SC.Call.pack
local probes = assert(SC_TEST_CAPTURED_LOCALS.SCDecision)
local hold, preempt = probes.holdOwnedActivityOrPacing, probes.ownerNeedsImmediatePreemption

-- Keep the real module method when the downtime hold moves out of Decision.
-- Its controller callbacks are still mocked, exactly as they are before the move.
local downtimeHold = SC.Downtime and SC.Downtime.holdOwned
local moduleNames = {
    "ActionSupervisor", "ALifeAdapter", "AnimalWork", "Autonomy", "BanditRaidParty",
    "BanditsAdapter", "BaseAlert", "BaseLife", "BaseWork", "ChefWork", "Combat",
    "Downtime", "Expedition", "FactionBehavior", "Factions", "FieldWork", "FloorSort",
    "GameplayUtil", "Habits", "Medical", "NativeActions", "Navigation", "Positioning",
    "Vehicle",
}
local supervisorPriority = SC.ActionSupervisor and SC.ActionSupervisor.Priority
    or {SURVIVAL = 600, PLAYER = 400}
local current = 10000

local function note(fixture, name, ...)
    local trace = fixture.calls
    trace[#trace + 1] = {name, pack(...)}
end

local function stub(fixture, name, callback)
    return function(...)
        note(fixture, name, ...)
        return callback(...)
    end
end

local function poll(fixture, name)
    return stub(fixture, name, function()
        if fixture.pollResult == "throw" then error("controller failed") end
        if fixture.pollResult == "medical-finished" then
            fixture.medical = false
            return false, "controller released"
        end
        if fixture.pollResult == "refused" then return false, "controller deferred" end
        if fixture.pollResult == "no-reason" then return true end
        return true, "controller polled"
    end)
end

local function fresh(owner)
    for _, name in ipairs(moduleNames) do SC[name] = nil end

    local fixture = {
        actor = {id = "worker", x = 0, y = 0, z = 0},
        player = {id = "player", x = 2, y = 0, z = 0},
        vehicle = {id = "car", x = 2, y = 0, z = 0},
        snapshot = {immediateCount = 0, threatCount = 0, pressure = 0, player = {danger = 0}},
        assessment = {bleedingCount = 0, downed = false, critical = false},
        commands = {order = "base_duty", recruited = true, commandSerial = 4},
        needs = {},
        state = {current = "before", currentKey = "before:key", intent = "before:intent", lastHandledAt = 7},
        runtime = {id = "runtime"},
        token = {owner = owner, action = "owned_action", phase = "active"},
        calls = {},
        medical = true,
        preparation = true,
    }

    SC.GameplayUtil = {
        nowMs = function() return current end,
        config = function() return nil end,
        idOf = function(value) return value.id end,
        distance = function(a, b) return math.abs(a.x - b.x) end,
        sameFloor = function(a, b) return a.z == b.z end,
        position = function(value) return value.x, value.y, value.z end,
        isDue = stub(fixture, "isDue", function() return fixture.due == true end),
        stop = stub(fixture, "stop", function() return true end),
        move = stub(fixture, "move", function() return true end),
        call = function(value, method)
            if method == "getVehicle" then
                if value == fixture.player and fixture.boarding then return fixture.vehicle, true end
                return nil, true
            end
            if method == "isMoving" then return false, true end
            return nil, false
        end,
        safeSubsystem = function(label, actor, callback, ...)
            note(fixture, "safeSubsystem", label, actor, ...)
            local okay, value, why = pcall(callback, ...)
            if not okay then return false, nil, "controller failed" end
            return true, value, why
        end,
    }
    SC.ActionSupervisor = {
        current = stub(fixture, "ActionSupervisor.current", function() return fixture.token end),
        Priority = supervisorPriority,
        cancel = stub(fixture, "ActionSupervisor.cancel", function()
            if fixture.cancelBlocked then return false, "owned cancellation pending" end
            fixture.token = nil
            return true
        end),
        queueUrgent = function(actor, request)
            note(fixture, "ActionSupervisor.queueUrgent", actor, request.owner, request.action,
                request.priority, request.targetKey, request.reason, request.detail)
            return true, "urgent deferred"
        end,
    }
    SC.NativeActions = {
        activityStatus = stub(fixture, "NativeActions.activityStatus", function()
            return fixture.nativePhase or "none", fixture.nativeOwner, fixture.nativeAction
        end),
        pacingStatus = stub(fixture, "NativeActions.pacingStatus", function()
            return fixture.pacing ~= nil, fixture.pacing
        end),
        interruptOwnedActivity = stub(fixture, "NativeActions.interruptOwnedActivity", function()
            return fixture.interrupt ~= false, "native action interrupted"
        end),
    }
    SC.ChefWork = {pollOutdoorHeat = poll(fixture, "ChefWork.pollOutdoorHeat")}
    SC.Combat = {
        updateWeaponEquip = poll(fixture, "Combat.updateWeaponEquip"),
        weaponInReach = function() return fixture.weaponClose == true end,
    }
    SC.Medical = {
        peek = stub(fixture, "Medical.peek", function()
            return fixture.medical and {id = "treatment"} or nil
        end),
        update = poll(fixture, "Medical.update"),
    }
    SC.Expedition = {
        departurePreparationFor = stub(fixture, "Expedition.departurePreparationFor", function()
            return fixture.preparation and {id = "pack"} or nil
        end),
        updateDeparturePreparation = poll(fixture, "Expedition.updateDeparturePreparation"),
    }
    SC.Downtime = {
        holdOwned = downtimeHold,
        update = poll(fixture, "Downtime.update"),
        peek = stub(fixture, "Downtime.peek", function()
            return fixture.activity and {active = fixture.activity} or nil
        end),
        cancel = stub(fixture, "Downtime.cancel", function()
            if fixture.downtimeCancel == "throw" then error("borrowed item is still owned") end
            if fixture.downtimeCancel == "refused" then return false, "borrowed item is still owned" end
            return true, "quiet activity released"
        end),
    }
    SC.BaseLife = {
        isInside = function() return true end,
        jobFor = stub(fixture, "BaseLife.jobFor", function() return fixture.job end),
    }
    SC.BaseWork = {update = poll(fixture, "BaseWork.update")}
    return fixture
end

local holdOwners = {
    "chef-heat", "combat-loadout", "medical", "logistics", "downtime", "radio_work",
    "player_control", "unknown",
}
local holdPhases = {
    {name = "plain", phase = "active"},
    {name = "rollback", phase = "active", rollback = "pending"},
    {name = "committing", phase = "committing"},
    {name = "verifying", phase = "verifying"},
}

local function removeOwnerCondition(owner, fixture)
    if owner == "chef-heat" then SC.ChefWork.pollOutdoorHeat = nil
    elseif owner == "combat-loadout" then SC.Combat.updateWeaponEquip = nil
    elseif owner == "medical" then fixture.medical = false
    elseif owner == "logistics" then fixture.preparation = false
    elseif owner == "downtime" then SC.Downtime.update = nil
    elseif owner == "radio_work" then fixture.commands.order = "follow" end
end

local function holdRow(emit, owner, name, fixture)
    local tuple = pack(hold(fixture.actor, fixture.player, fixture.snapshot, fixture.assessment,
        fixture.needs, fixture.commands, fixture.state, current, fixture.runtime))
    emit("hold", owner, name, tuple, fixture.state, fixture.calls)
end

local function basicHolds(emit)
    for _, owner in ipairs(holdOwners) do
        for _, phase in ipairs(holdPhases) do
            for _, applies in ipairs({true, false}) do
                local fixture = fresh(owner)
                fixture.token.phase, fixture.token.rollbackObligation = phase.phase, phase.rollback
                if not applies then removeOwnerCondition(owner, fixture) end
                holdRow(emit, owner, phase.name .. (applies and ":eligible" or ":ineligible"), fixture)
            end
        end
    end

    for _, owner in ipairs({"chef-heat", "combat-loadout", "medical", "logistics", "downtime", "radio_work"}) do
        for _, result in ipairs({"refused", "no-reason", "throw"}) do
            local fixture = fresh(owner)
            fixture.pollResult = result
            -- An applicable branch that explicitly releases must not fall
            -- through and claim the token's later rollback obligation.
            fixture.token.rollbackObligation = "pending"
            if owner == "downtime" or owner == "radio_work" then
                fixture.token.rollbackObligation = nil
            end
            holdRow(emit, owner, result, fixture)
        end
    end

    local fixture = fresh("medical")
    fixture.pollResult, fixture.runtime = "medical-finished", nil
    holdRow(emit, "medical", "finished-without-runtime", fixture)
    fixture = fresh("logistics")
    fixture.runtime = nil
    holdRow(emit, "logistics", "without-runtime", fixture)

    fixture = fresh("radio_work")
    fixture.snapshot.immediateCount, fixture.cancelBlocked = 1, true
    holdRow(emit, "radio_work", "urgent-cancel-refused", fixture)
    fixture = fresh("downtime")
    fixture.token.metadata = {commandSerial = 3}
    fixture.cancelBlocked = true
    holdRow(emit, "downtime", "stale-serial-cancel-refused", fixture)
end

local function downtimeHolds(emit)
    for _, mode in ipairs({"delivery-ready", "delivery-refused", "delivery-throws",
        "delivery-threat", "delivery-bleeding", "delivery-temporary-stay"}) do
        local fixture = fresh("downtime")
        fixture.commands.order = "follow"
        fixture.activity = {kind = "read"}
        SC.Expedition.integrationFor = stub(fixture, "Expedition.integrationFor", function()
            return {id = "delivery"}
        end)
        if mode == "delivery-refused" then fixture.downtimeCancel = "refused"
        elseif mode == "delivery-throws" then fixture.downtimeCancel = "throw"
        elseif mode == "delivery-threat" then fixture.snapshot.threatCount = 1
        elseif mode == "delivery-bleeding" then fixture.assessment.bleedingCount = 1
        elseif mode == "delivery-temporary-stay" then fixture.commands.temporaryStay = true end
        holdRow(emit, "downtime", mode, fixture)
    end

    for _, mode in ipairs({"job-assigned", "job-refused", "job-throws", "rest-bed",
        "rest-endurance", "same-cleaning-job", "ambient-claim", "ambient-not-due",
        "animal-door", "animal-milk"}) do
        local fixture = fresh("downtime")
        fixture.activity = {kind = "sit"}
        local work = {id = "farm-job", type = "farm"}
        fixture.job = work
        if mode == "job-refused" then fixture.downtimeCancel = "refused"
        elseif mode == "job-throws" then fixture.downtimeCancel = "throw"
        elseif mode == "rest-bed" then fixture.activity.kind = "rest_bed"
        elseif mode == "rest-endurance" then fixture.activity.recoveryEndurance = .9
        elseif mode == "same-cleaning-job" then
            fixture.activity.kind, work.type = "clean_base", "clean"
        elseif mode == "ambient-claim" or mode == "ambient-not-due" then
            fixture.job, fixture.due = nil, mode == "ambient-claim"
            SC.BaseWork.claimDuringAmbientPause = stub(fixture,
                "BaseWork.claimDuringAmbientPause", function() return work end)
        elseif mode == "animal-door" or mode == "animal-milk" then
            fixture.job, fixture.due = nil, true
            SC.BaseLife.priorityWorkFor = stub(fixture, "BaseLife.priorityWorkFor", function() return work end)
            SC.AnimalWork = {
                doorJob = stub(fixture, "AnimalWork.doorJob", function(job)
                    return job == work and mode == "animal-door"
                end),
                urgentMilkJob = stub(fixture, "AnimalWork.urgentMilkJob", function(job)
                    return job == work and mode == "animal-milk"
                end),
            }
            SC.BaseLife.claimJob = function(id, accepts)
                note(fixture, "BaseLife.claimJob", id, accepts(work), accepts({type = "other"}))
                return work
            end
        end
        holdRow(emit, "downtime", mode, fixture)
    end

    for _, kind in ipairs({"sit", "read", "tv_watch", "tv_approach"}) do
        local fixture = fresh("downtime")
        fixture.commands.order = "follow"
        fixture.activity = {kind = kind == "tv_approach" and "tv_watch" or kind,
            startedAt = current - 100, furnitureEntered = true, seated = true,
            actionAccepted = true, approaching = kind == "tv_approach"}
        SC.Positioning = {
            activeConversation = stub(fixture, "Positioning.activeConversation", function() return true end),
            replyWhileWatchingTV = poll(fixture, "Positioning.replyWhileWatchingTV"),
            replyWhileSeated = poll(fixture, "Positioning.replyWhileSeated"),
        }
        holdRow(emit, "downtime", "conversation:" .. kind, fixture)
    end
end

local function nativeHolds(emit)
    for _, mode in ipairs({"supervised-medical", "field-work", "wood", "forage", "base-work",
        "interrupt", "cannot-interrupt", "pacing", "pacing-new-order"}) do
        local fixture = fresh("unknown")
        fixture.token, fixture.nativePhase, fixture.nativeOwner = nil, "active", "work"
        if mode == "supervised-medical" then
            fixture.token = {owner = "medical", action = "treat", phase = "active"}
            fixture.medical = false
            fixture.nativeOwner = "visual"
            fixture.assessment.bleedingCount = 1
        elseif mode == "field-work" then
            fixture.commands.order = "follow"
            SC.FieldWork = {
                wants = stub(fixture, "FieldWork.wants", function() return true end),
                update = poll(fixture, "FieldWork.update"),
            }
        elseif mode == "wood" then
            SC.Expedition.woodRequestFor = stub(fixture, "Expedition.woodRequestFor", function() return true end)
            SC.Expedition.updateWood = poll(fixture, "Expedition.updateWood")
        elseif mode == "forage" then
            fixture.nativeName = "foraging"
            SC.Expedition.forageRequestFor = stub(fixture, "Expedition.forageRequestFor", function() return true end)
            SC.Expedition.updateForage = poll(fixture, "Expedition.updateForage")
        elseif mode == "interrupt" or mode == "cannot-interrupt" then
            fixture.interrupt, fixture.snapshot.immediateCount = mode == "interrupt", 1
            SC.Navigation = {cancel = stub(fixture, "Navigation.cancel", function() return true end)}
        elseif mode == "pacing" or mode == "pacing-new-order" then
            fixture.nativePhase = "none"
            fixture.pacing = {commandSerial = mode == "pacing" and 4 or 2}
            SC.NativeActions.cancelPacing = stub(fixture, "NativeActions.cancelPacing", function() return true end)
        end
        holdRow(emit, "native", mode, fixture)
    end
end

local preemptOwners = {
    "combat", "vehicle", "combat-loadout", "weapon_equip", "drive", "native", "needs",
    "medical", "chef-heat", "logistics", "downtime", "radio_work", "player_control",
    "work", "unknown",
}
local preemptModes = {
    "quiet", "immediate", "downed", "critical-with-threat", "bleeding",
    "needs-emergency", "policy-emergency", "distant-pressure", "human-threat",
    "player-danger", "retreat", "weapon-close", "boarding-available", "boarding-refused",
    "boarding-policy-emergency",
}

local function preemptRow(emit, owner, mode, action)
    local fixture = fresh(owner)
    local policyEmergency = mode == "policy-emergency" or mode == "boarding-policy-emergency"
    if mode == "immediate" then fixture.snapshot.immediateCount = 1
    elseif mode == "downed" then fixture.assessment.downed = true
    elseif mode == "critical-with-threat" then
        fixture.assessment.critical, fixture.snapshot.threatCount = true, 1
    elseif mode == "bleeding" then fixture.assessment.bleedingCount = 1
    elseif mode == "needs-emergency" then fixture.needs.emergency = true
    elseif mode == "distant-pressure" then fixture.snapshot.pressure = 2
    elseif mode == "human-threat" then fixture.snapshot.humanThreat = {visible = true, distance = 3}
    elseif mode == "player-danger" then fixture.snapshot.player.danger = 1
    elseif mode == "retreat" then fixture.commands.order = "retreat"
    elseif mode == "weapon-close" then fixture.weaponClose = true
    elseif mode == "boarding-available" or mode == "boarding-refused"
        or mode == "boarding-policy-emergency" then
        fixture.commands.order, fixture.boarding, fixture.snapshot.pressure = "follow", true, 2
        SC.Vehicle = {
            isStationary = stub(fixture, "Vehicle.isStationary", function() return true end),
            assignmentFor = stub(fixture, "Vehicle.assignmentFor", function()
                return mode ~= "boarding-refused" and {seat = 1} or nil
            end),
        }
    end
    local decision = preempt(owner, fixture.snapshot, fixture.assessment, fixture.needs,
        fixture.commands, policyEmergency, fixture.actor, fixture.player, action)
    assert(type(decision) == "boolean", "owner preemption must return a boolean for " .. owner .. ":" .. mode)
    emit("preempt", owner, action and (mode .. ":" .. action) or mode, decision, fixture.calls)
end

function SC_TEST_DECISION_OWNERSHIP(emit)
    local saved, holds, preempts = {}, 0, 0
    for _, name in ipairs(moduleNames) do saved[name] = SC[name] end
    local function observed(prefix, ...)
        if prefix == "hold" then holds = holds + 1 else preempts = preempts + 1 end
        emit(prefix, ...)
    end

    basicHolds(observed)
    downtimeHolds(observed)
    nativeHolds(observed)
    for _, owner in ipairs(preemptOwners) do
        for _, mode in ipairs(preemptModes) do preemptRow(observed, owner, mode) end
    end
    for _, owner in ipairs({"combat", "native"}) do
        for _, action in ipairs({"reload", "unjam"}) do
            for _, mode in ipairs(preemptModes) do preemptRow(observed, owner, mode, action) end
        end
    end
    for _, name in ipairs(moduleNames) do SC[name] = saved[name] end
    return holds, preempts
end