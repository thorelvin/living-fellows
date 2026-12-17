-- SPDX-License-Identifier: MIT
-- Keep the real decision loop and policies. Stub its external modules so a
-- scenario names precisely which observer, candidate or owner can act.
local SC = LivingFellows
local Decision, Call = SC.Decision, SC.Call
local sortByScoreDescending = assert(SC.GameplayUtil.sortByScoreDescending)
local ownerPriority = assert(SC.ActionSupervisor.Priority)
local expeditionOffers = assert(SC.Expedition.decisionCandidates)

local baseline = {}
for name, value in pairs(SC) do baseline[name] = value end

local function person(id, x)
    local actor = { id = id, x = x or 0, y = 0, z = 0 }
    function actor:getVehicle() return self.vehicle end
    function actor:isMoving() return self.moving == true end
    function actor:isCompanionVerticalClimbProtected() return self.climb == true end
    function actor:getX() return self.x end
    function actor:getY() return self.y end
    function actor:getZ() return self.z end
    function actor:getSquare() return self.square or self end
    return actor
end

local function quiet(player)
    return {
        valid = true, threats = {}, allies = {}, immediateAttackers = {},
        escapeSquares = {}, sounds = {}, threatCount = 0, immediateCount = 0,
        closeThreatCount = 0, pressure = 0,
        player = { actor = player, danger = 0 },
    }
end

local function distanceSq(a, b)
    if a == nil or b == nil then return math.huge end
    return (a.x - b.x)^2 + (a.y - b.y)^2 + (a.z - b.z)^2
end

local function ordered(values)
    local rows = {}
    for i, candidate in ipairs(values) do
        rows[i] = { kind = candidate.kind, key = candidate.key, score = candidate.score,
            emergency = candidate.emergency, tier = candidate.safetyTier }
    end
    return rows
end

local function restore()
    for name in pairs(SC) do
        if baseline[name] == nil then SC[name] = nil end
    end
    for name, value in pairs(baseline) do SC[name] = value end
end

function SC_TEST_DECISION_LOOP_FIXTURE()
    restore()
    SC.Config._resetForTests()
    SC.Config._setForTests("followSettleMs", 0)
    SC.Config._setForTests("followSettleStaggerMs", 0)
    -- Reset real scheduler state (including the group warning cooldown) with
    -- external cancellation adapters detached from the previous scenario.
    SC.ForceEntry, SC.NativeActions, SC.Encounter = nil, nil, nil
    Decision.reset()

    local actor, player = person("companion", 0), person("leader", 2)
    local c = {
        actor = actor, player = player, current = 100000,
        assessment = { health = 100, alive = true, bleedingCount = 0 },
        commands = { recruited = true, order = "follow", followDistance = 3,
            moveMode = "walk", commandSerial = 1, personalityProfile = {} },
        needs = {}, state = { current = "follow", currentKey = "follow",
            intent = "previous", lastHandledAt = 90000 },
        calls = {}, faults = {}, spies = {},
    }
    c.snapshot = quiet(player)
    c.runtime = { decision = c.state, snapshot = c.snapshot }

    local function target(name)
        local module, method = string.match(name, "^([^%.]+)%.([^%.]+)$")
        assert(module and method, "spy must name a module and method")
        if not c.spies[module] then
            c.spies[module] = {}
            SC[module] = c.spies[module]
        end
        return c.spies[module], method
    end

    function c:spy(name, callback)
        local module, method = target(name)
        module[method] = function(...)
            self.calls[#self.calls + 1] = name .. "/" .. tostring(select("#", ...))
            if self.traceArgs then self.traceArgs(name, ...) end
            return callback(...)
        end
    end
    function c:set(name, ...)
        local values = Call.pack(...)
        self:spy(name, function() return Call.unpack(values, 1, values.n) end)
    end
    function c:fail(name)
        self:spy(name, function()
            local failure = "fixture fault at " .. name
            self.faults[failure] = true
            error(failure, 0)
        end)
    end
    function c:omit(name)
        local module, method = target(name)
        module[method] = nil
    end
    function c:contact(immediate, distance)
        local threat = person("walker", distance or 6)
        local record = { actor = threat, visible = true,
            distanceSq = (distance or 6)^2, distance = distance or 6 }
        self.snapshot.threats[1], self.snapshot.threatCount = record, 1
        if immediate then
            self.snapshot.immediateAttackers[1], self.snapshot.immediateCount = record, 1
        end
        return threat
    end
    function c:human()
        local threat = person("stranger", 6)
        local record = { actor = threat, id = threat.id, visible = true, distance = 6 }
        self:set("FactionBehavior.humanThreatFor", record)
        return record
    end

    c:spy("GameplayUtil.nowMs", function() return c.current end)
    c:spy("GameplayUtil.config", SC.Config.get)
    c:spy("GameplayUtil.actorState", function(_, runtime) return runtime or c.runtime end)
    c:spy("GameplayUtil.peekActorState", function() return c.runtime end)
    c:spy("GameplayUtil.idOf", function(value) return value and value.id end)
    c:spy("GameplayUtil.isValidActor", function(value) return value ~= nil and not value.invalid end)
    c:spy("GameplayUtil.isDead", function(value) return value and value.dead == true end)
    c:spy("GameplayUtil.nativeHealth", function(value) return value and value.health or 100 end)
    c:spy("GameplayUtil.position", function(value)
        if value then return value.x, value.y, value.z end
    end)
    c:spy("GameplayUtil.distanceSq", distanceSq)
    c:spy("GameplayUtil.distance", function(a, b) return math.sqrt(distanceSq(a, b)) end)
    c:spy("GameplayUtil.sameFloor", function(a, b) return a and b and a.z == b.z end)
    c:spy("GameplayUtil.squareOf", function(value) return value and (value.square or value) end)
    c:spy("GameplayUtil.loadedSquare", function(value) return value end)
    c:spy("GameplayUtil.squareKey", function(value)
        return value and (value.x .. ":" .. value.y .. ":" .. value.z)
    end)
    c:spy("GameplayUtil.isDue", function(_, name)
        return not c.notDue or not c.notDue[name]
    end)
    c:set("GameplayUtil.canSee", true)
    c:set("GameplayUtil.say", true)
    c:spy("GameplayUtil.text", function(key, fallback) return fallback or key end)
    c:set("GameplayUtil.stableHash", 1)
    c:set("GameplayUtil.stop", true)
    c:set("GameplayUtil.isALifeHostileToParty", false)
    c:set("GameplayUtil.diagnostic")
    c:spy("GameplayUtil.move", function(_, _, intent) return true, intent and intent.action end)
    -- A wrapper can gain protection without changing normal call order. Trace
    -- the feature callback as usual and record the guard's label on errors.
    SC.GameplayUtil.safeSubsystem = function(label, actor, callback, ...)
        if c.traceArgs then c.traceArgs("GameplayUtil.safeSubsystem", label, actor, callback, ...) end
        local values = Call.pack(pcall(callback, ...))
        if values[1] ~= true then
            c.calls[#c.calls + 1] = "guard(" .. label .. ")"
            if not c.faults[values[2]] then error(values[2], 0) end
            return false, nil, values[2]
        end
        return Call.unpack(values, 1, values.n)
    end
    c:spy("GameplayUtil.call", Call.value)
    c:spy("GameplayUtil.sortByScoreDescending", function(values)
        c.offers = ordered(values)
        sortByScoreDescending(values)
        c.candidates = ordered(values)
        return values
    end)

    c:spy("Commands.effective", function() return c.commands end)
    c:spy("Commands.peekExisting", function() return c.commands end)
    c:spy("HandoverRescue.commands", function(_, _, commands) return commands end)
    c:spy("Senses.snapshot", function() return c.snapshot end)
    c:spy("Senses.refreshImmediate", function(_, _, snapshot) return snapshot end)
    c:spy("Medical.assessPersonal", function(subject)
        if subject == c.actor then return c.assessment end
        return c.playerAssessment
    end)
    c:spy("Medical.assess", function(subject)
        if subject == c.actor then return c.assessment end
        return c.playerAssessment
    end)
    c:spy("Needs.assess", function() return c.needs end)
    c:set("Needs.routineAllowed", true)
    c:set("Medical.travelRescueEligible", true)
    c:spy("CampFireResponse.update", function(_, _, _, _, _, release)
        if not c.fire then return nil end
        return release(), "fixture_fire"
    end)
    c:spy("Dialogue.threatTopic", function(topic) return topic .. ".zombie", "one", 1 end)
    c:spy("Expedition.decisionCandidates", expeditionOffers)
    c:set("Expedition.isMember", false)
    c:set("ExpeditionCar.ownsSeat", false)
    c:set("PickupService.ownsSeat", false)
    c:set("Convoy.ownsSeat", false)
    c:set("ActionSupervisor.cancel", true)
    SC.ActionSupervisor.Priority = ownerPriority
    c:set("NativeActions.activityStatus", "none")
    c:set("NativeActions.pacingStatus", false)
    c:set("NativeActions.needsStatus", false)
    c:set("Vehicle.isStationary", true)
    c:set("Positioning.shouldHold", true)
    c:spy("Positioning.formationTarget", function(_, leader) return leader end)
    c:set("BaseLife.isInside", true)
    c:set("Downtime.holdOwned", false)
    c:set("Combat.onlyUnreachableThreats", false)
    c:set("ForceEntry.pendingReturn", false)
    c:set("FieldWork.wants", false)
    c:set("VehicleHotwire.active", false)
    c:set("Driving.isDriving", false)
    c:set("GeneratorServices.fieldPending", false)
    c:set("Convoy.isSurvivalSuspended", false)
    c:set("Needs.refillDue", false)
    c:set("Habits.canPauseInField", false)
    c:set("Habits.candidate")
    c:set("Logistics.busy", false)

    for _, name in ipairs({
        "Commands.updatePendingOrder", "Commands.observeRelationship", "Needs.updateRates",
        "Needs.pauseRoutine", "NativeTraversalActions.poll", "Positioning.cancelConversation",
        "FieldWork.interrupt", "Encounter.formationRejoinRequired", "Encounter.observeLoot",
        "Combat.observe", "Habits.observe", "Lighting.observe", "Autonomy.observe",
        "BaseAlert.observe", "Combat.forecastStairs", "Banter.combatPulse",
        "Dialogue.ambientPulse", "MedicalUI.current", "MedicalUI.close",
        "Convoy.suspendForSurvival", "PickupService.suspendForSurvival", "PickupService.step",
        "Expedition.departurePreparationFor", "ExpeditionCar.boardingOrderFor", "Convoy.step",
        "Combat.holdNativeAttack", "Expedition.fishingPreparationFor",
        "Expedition.woodPreparationFor", "Expedition.woodRequestFor",
        "Expedition.forceEntryRequestFor", "Expedition.fuelRequestFor", "Expedition.trapLineRequestFor",
        "Expedition.forageRequestFor", "Expedition.fishingRequestFor",
        "ActionSupervisor.current", "Quirks.observeRecognitionResolution", "Navigation.peek",
        "Navigation.serviceCrowdYield", "Encounter.peek", "Downtime.peek",
        "Medical.peek", "FactionBehavior.humanThreatFor", "FactionBehavior.intentFor",
    }) do
        c:set(name)
    end
    for _, name in ipairs({
        "ActionSupervisor.queueUrgent", "Autonomy.interrupt", "Autonomy.update", "BaseAlert.act",
        "BaseWork.cancel", "BaseWork.update", "Combat.update", "Dialogue.say",
        "Downtime.cancel", "Downtime.update", "Driving.stop", "Encounter.cancelScavenge",
        "Encounter.update", "ExpeditionCar.boardMember", "Expedition.updateIntegration",
        "Expedition.updateFishingPreparation", "FieldWork.update", "Fishing.cancelPreparation",
        "Fishing.update", "GeneratorServices.updateField", "InfectionCrisis.updateActor",
        "Logistics.reset", "Logistics.update", "Logistics.yieldToWork", "Medical.cancel",
        "Medical.update", "NativeActions.cancelVisual", "NativeActions.cancelWork",
        "Navigation.cancel", "Navigation.request", "Needs.cancel", "Needs.cancelRefill",
        "Needs.refill", "Needs.update", "Positioning.updateConversation",
        "VehicleHotwire.cancel", "VehicleHotwire.step",
    }) do
        c:set(name, true, "fixture_ok")
    end

    function c:evaluate()
        assert(Decision._evaluateForTests(self.actor, self.player, self.snapshot, self.commands,
            self.assessment, self.needs, self.state, self.current))
        assert(self.candidates and self.offers, "evaluate did not record candidates")
    end
    function c:beat(name)
        -- Record only this beat's effects. This lets follow-up scenarios reuse
        -- the prior decision and its minimum-time window without inflating rows.
        self.calls, self.faults, self.candidates, self.offers = {}, {}, nil, nil
        self.previousKind, self.previousKey = self.state.current, self.state.currentKey
        local tuple = Call.pack(pcall(Decision.update, self.actor, self.player, self.runtime, self.current))
        if tuple[1] ~= true then
            if not self.faults[tuple[2]] then
                error(name .. ": " .. tostring(tuple[2]) .. " after " .. table.concat(self.calls, ","), 0)
            end
            -- The Java Lua VM appends a stack trace and exception object to
            -- pcall's failed tuple. They are not results of Decision.update.
            return Call.pack(false, tuple[2])
        end
        return tuple
    end
    return c
end

function SC_TEST_DECISION_LOOP_RESTORE()
    restore()
    SC.Config._resetForTests()
end
