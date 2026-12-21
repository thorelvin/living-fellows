-- SPDX-License-Identifier: MIT
-- Subject scenarios use the same native-shaped fixture as the essential checks.
local f = assert(LivingFellows.TestFixture)
local check, item, inventory, actor, zombie = f.check, f.item, f.inventory, f.actor, f.zombie
local bodyPart, bodyDamage, buildKit = f.bodyPart, f.bodyDamage, f.buildKit
local cell, registry, player, containerObject = f.cell, f.registry, f.player, f.containerObject
local makeSquare, squares, movementLog = f.makeSquare, f.squares, f.movementLog
function LivingFellows.__testDecisionNativeSwingLease()
    local SC = LivingFellows
    local oldSenses, oldNative = SC.Senses, SC.NativeActions
    local oldStop, oldMove = SC.Actor.stop, SC.Actor.setMovement
    local quietSnapshot = {
        threats = {}, threatCount = 0, immediateCount = 0, pressure = 0,
        escapeSquares = {}, allies = {}, player = { danger = 0 },
    }
    SC.Senses = {
        snapshot = function() return quietSnapshot end,
        refreshImmediate = function() return quietSnapshot end,
    }
    SC.NativeActions = {
        holdCombatPosition = function(value)
            value.leaseHolds = (value.leaseHolds or 0) + 1
            if value.rejectStop then return false end
            value.moving = false
            return true
        end,
        pollCombatEvents = function(value)
            local evidence = value.pendingEvidence
            value.pendingEvidence = nil
            if evidence then
                value.consumedImpacts = (value.consumedImpacts or 0) + 1
                return true, "stomp_collision_landed", evidence
            end
            return false, "no_pending_combat"
        end,
    }
    SC.Actor.stop = function(value)
        if value.leaseProbe then value.attackPose = false end
        return oldStop(value)
    end
    SC.Actor.setMovement = function(value, mode, intent)
        if value.leaseProbe then value.attackPose = false end
        return oldMove(value, mode, intent)
    end
    for _, order in ipairs({ "follow", "stay" }) do
        local fighter = actor("sc-decision-swing-" .. order, 24, 28, {})
        registry[fighter.id] = fighter
        fighter.modData.SC_Order = order
        fighter.leaseProbe, fighter.attackPose, fighter.attackStarted = true, true, true
        function fighter:isAttackStarted() return self.attackStarted end
        function fighter:isPerformingAttackAnimation() return self.attackStarted end
        local runtime = { snapshot = quietSnapshot }
        SC.Combat.update(fighter, player, runtime)
        local victim = zombie(25, 28, { onFloor = true })
        victim.dead = true
        local combatState = SC.Combat.peek(fighter)
        combatState.target, combatState.lastOffensiveTarget = victim, victim
        combatState.lastOffensiveAt = f.clock
        fighter.pendingEvidence = { result = "landed", action = "stomp", target = victim }
        local holdsBefore = fighter.leaseHolds or 0
        local movementBefore = fighter.movementCalls or 0
        local handled, reason
        for _ = 1, 2 do
            f.clock = f.clock + 201
            handled, reason = SC.Decision.update(fighter, player, runtime)
        end
        check(handled and reason == "attack_in_progress" and fighter.attackPose == true
                and fighter.leaseHolds > holdsBefore
                and (fighter.movementCalls or 0) == movementBefore,
            "real Decision preserves the native swing tail after its last target dies under " .. order
                .. ": " .. tostring(reason))
        check(fighter.consumedImpacts == 1
                and SC.Combat.peek(fighter).lastCombatEvidenceReason == "stomp_collision_landed",
            "Decision consumes each pending native collision once while holding the no-threat swing tail")
        fighter.attackStarted = false
        for _ = 1, 4 do
            f.clock = f.clock + 201
            handled, reason = SC.Decision.update(fighter, player, runtime)
        end
        check(reason ~= "attack_in_progress" and fighter.attackPose == false,
            "real Decision resumes " .. order .. " only after the native swing exits")
        SC.Combat.reset(fighter)
        SC.Decision.reset(fighter)
        registry[fighter.id] = nil
    end
    local priorityFighter = actor("sc-decision-swing-priority", 24, 29, {})
    registry[priorityFighter.id] = priorityFighter
    priorityFighter.modData.SC_Order = "stay"
    priorityFighter.leaseProbe, priorityFighter.attackPose = true, true
    function priorityFighter:isAttackStarted() return true end
    function priorityFighter:isPerformingAttackAnimation() return true end
    function priorityFighter:getCompanionActionStateName() return self.actionState or "melee" end
    local priorityRuntime = { snapshot = quietSnapshot }
    priorityFighter.rejectStop = true
    local held, holdReason = SC.Decision.update(priorityFighter, player, priorityRuntime)
    check(not held and holdReason == "native_combat_stop_failed"
            and priorityFighter.attackPose == true and not priorityFighter.lastIntent,
        "a rejected native swing hold cannot fall through to stay or follow")
    priorityFighter.rejectStop = nil
    local holdsBefore = priorityFighter.leaseHolds or 0
    for _, nativeState in ipairs({ "hitreaction", "grapple", "getup" }) do
        priorityFighter.actionState = nativeState
        local leased = SC.Combat.holdNativeAttack(priorityFighter, priorityRuntime)
        check(leased == nil and priorityFighter.leaseHolds == holdsBefore,
            "native " .. nativeState .. " keeps precedence over a stale attack flag")
    end
    priorityFighter.actionState = "melee"
    priorityFighter.knockedDown = true
    check(SC.Combat.holdNativeAttack(priorityFighter, priorityRuntime) == nil
            and priorityFighter.leaseHolds == holdsBefore,
        "native knockdown keeps precedence over a stale attack flag")
    priorityFighter.knockedDown = false
    priorityFighter.body.infected, priorityFighter.body.infectionLevel = true, 100
    local terminalHandled, terminalReason = SC.Decision.update(priorityFighter, player, priorityRuntime)
    check(not terminalHandled and terminalReason == "dead"
            and priorityFighter.leaseHolds == holdsBefore,
        "terminal medical state precedes the native combat lease")
    priorityFighter.body.infected, priorityFighter.body.infectionLevel = false, 0
    local oldMedicalUpdate = SC.Medical.update
    local oldSelfCareBlocker = SC.Medical.selfCareBlocker
    SC.Medical.update = function(value, ...)
        if value == priorityFighter then return true, "medical_priority_probe" end
        return oldMedicalUpdate(value, ...)
    end
    SC.Medical.selfCareBlocker = function(value)
        if value == priorityFighter then return nil end
        return oldSelfCareBlocker(value)
    end
    priorityFighter.body.parts = { bodyPart({ name = "ForeArm_R", isBleeding = true }) }
    for _, health in ipairs({ 25, 10 }) do
        priorityFighter.body.health = health
        SC.Decision.reset(priorityFighter)
        for _ = 1, 4 do
            f.clock = f.clock + 201
            held, holdReason = SC.Decision.update(priorityFighter, player, priorityRuntime)
        end
        check(held and holdReason == "medical_priority_probe"
                and priorityFighter.leaseHolds == holdsBefore,
            "actionable critical medicine precedes the native swing lease at health " .. tostring(health))
    end
    SC.Medical.update = oldMedicalUpdate
    SC.Medical.selfCareBlocker = oldSelfCareBlocker
    SC.Combat.reset(priorityFighter)
    SC.Decision.reset(priorityFighter)
    registry[priorityFighter.id] = nil
    SC.Actor.stop, SC.Actor.setMovement = oldStop, oldMove
    SC.Senses, SC.NativeActions = oldSenses, oldNative
end
LivingFellows.__testDecisionNativeSwingLease()
LivingFellows.__testDecisionNativeSwingLease = nil

function LivingFellows.__testDelegateReleasesCorpseDrag()
    local sc = LivingFellows
    local saved = {
        production = sc.Production, downtime = sc.Downtime and sc.Downtime.update,
        needs = sc.Needs and sc.Needs.update, encounter = sc.Encounter and sc.Encounter.update,
        baseWork = sc.BaseWork and sc.BaseWork.update, combat = sc.Combat and sc.Combat.update,
    }
    local released, ran = {}, {}
    sc.Production = { releaseDrag = function(subject, reason)
        released[#released + 1] = reason
        return true, reason
    end }
    local function stub(kind) return function() ran[#ran + 1] = kind return false, "stub" end end
    sc.Downtime.update, sc.Needs.update = stub("downtime"), stub("needs")
    sc.Encounter.update, sc.BaseWork.update = stub("scavenge"), stub("base_work")
    sc.Combat.update = stub("combat")
    local hauler = actor("drag-delegate", 3, 3, { recruited = true })
    for _, kind in ipairs({ "base_work", "combat", "downtime", "needs", "scavenge" }) do
        sc.Decision._delegateForTests({ kind = kind }, hauler, player, {}, {},
            { threats = {}, threatCount = 0, immediateCount = 0 }, {})
    end
    sc.Production = saved.production
    sc.Downtime.update, sc.Needs.update = saved.downtime, saved.needs
    sc.Encounter.update, sc.BaseWork.update = saved.encounter, saved.baseWork
    sc.Combat.update = saved.combat
    check(#ran == 5 and #released == 3 and released[1] == "decision_downtime"
            and released[2] == "decision_needs" and released[3] == "decision_scavenge",
        "every delegate but base work and combat puts a towed body down first: "
            .. table.concat(released, ","))
end
LivingFellows.__testDelegateReleasesCorpseDrag()
LivingFellows.__testDelegateReleasesCorpseDrag = nil

function LivingFellows.__testDecisionQuietHold()
    local SC = LivingFellows
    local oldSenses, oldNative, oldPeek = SC.Senses, SC.NativeActions, SC.Navigation.peek
    local snapshot = {
        valid = true, threats = {}, threatCount = 0, immediateCount = 0, pressure = 0,
        escapeSquares = {}, allies = {}, player = { danger = 0 },
    }
    SC.Senses = {
        snapshot = function() return snapshot end,
        refreshImmediate = function() return snapshot end,
    }
    local passes = 0
    SC.NativeActions = { activityStatus = function()
        passes = passes + 1
        return "active", "native", "read"
    end }
    local reader = actor("sc-decision-quiet-hold", 30, 30, { recruited = true })
    registry[reader.id] = reader
    reader.modData.SC_Order = "base_duty"
    local runtime = { snapshot = snapshot }
    local function beats(count)
        local handled, reason
        for _ = 1, count do
            f.clock = f.clock + 100
            handled, reason = SC.Decision.update(reader, player, runtime)
        end
        return handled, reason
    end
    local handled, reason = beats(4)
    check(handled and reason == "native:read" and passes == 1,
        "a reading resident keeps its hold between full passes: " .. tostring(reason) .. " " .. passes)
    beats(1)
    check(passes == 2, "the quiet window ends after 400 ms")
    snapshot.threatCount = 1
    beats(1)
    snapshot.threatCount = 0
    check(passes == 3, "a threat ends the quiet window at once")
    beats(2)
    local commands = SC.Commands.peekExisting(reader)
    commands.commandSerial = (tonumber(commands.commandSerial) or 0) + 1
    beats(1)
    check(passes == 5, "a new order ends the quiet window at once")
    SC.Navigation.peek = function() return { goalSquare = {} } end
    beats(2)
    SC.Navigation.peek = oldPeek
    check(passes == 7, "a companion with a route keeps the full beat")
    beats(4)
    commands.order, commands.commandSerial = "follow", commands.commandSerial + 1
    local before = passes
    beats(3)
    check(passes - before == 3, "a follower keeps the full beat")
    registry[reader.id] = nil
    SC.Senses, SC.NativeActions = oldSenses, oldNative
end
LivingFellows.__testDecisionQuietHold()
LivingFellows.__testDecisionQuietHold = nil

function LivingFellows.__testDecisionAuthoredOrder()
    local SC = LivingFellows
    local oldSenses, oldNative = SC.Senses, SC.NativeActions
    local snapshot = {
        valid = true, threats = {}, threatCount = 0, immediateCount = 0, pressure = 0,
        escapeSquares = {}, allies = {}, player = { danger = 0 },
    }
    local holder = actor("sc-decision-authored-order", 24, 28, { recruited = true })
    registry[holder.id] = holder
    local commands = SC.Commands.peek(holder)
    commands.order, commands.commandSerial, commands.scavenge = "example.test:doorway", 10, true
    commands.addonIntent = { order = commands.order, serial = 10 }

    local function offers(view)
        local kinds = {}
        local candidates = SC.Decision._evaluateForTests(holder, player, snapshot, view,
            { bleedingCount = 0 }, { active = true }, nil, f.clock)
        for _, candidate in ipairs(candidates) do kinds[candidate.kind] = true end
        return kinds
    end
    local authored = offers(commands)
    check(not authored.scavenge, "AUTHORED_ORDER_NO_STOCK_SCAVENGE")
    check(not authored.downtime, "AUTHORED_ORDER_NO_STOCK_DOWNTIME")
    check(authored.needs, "AUTHORED_ORDER_KEEPS_STOCK_NEEDS")
    commands.addonIntent.serial = 9
    local stale = offers(commands)
    check(stale.scavenge and stale.downtime, "STALE_AUTHORED_SERIAL_KEEPS_BOTH_STOCK_OFFERS")
    commands.addonIntent.serial = 10
    local temporary = assert(SC.Commands.beginTemporaryStay(holder, "fixture_inventory"))
    local temporaryView = SC.Commands.effective(holder)
    local temporaryOffers = offers(temporaryView)
    check(temporaryView.order == "stay" and temporaryView.temporaryStay == true
            and temporaryOffers.downtime and not temporaryOffers.scavenge,
        "TEMPORARY_STAY_KEEPS_ITS_STOCK_OFFERS")
    SC.Commands.endTemporaryStay(holder, temporary)
    commands.order = "check_room"
    local effectiveStock = offers(commands)
    check(effectiveStock.tactical and effectiveStock.scavenge and effectiveStock.downtime,
        "DIFFERENT_EFFECTIVE_ORDER_KEEPS_ITS_STOCK_OFFERS")
    commands.order = commands.addonIntent.order

    SC.Senses = {
        snapshot = function() return snapshot end,
        refreshImmediate = function() return snapshot end,
    }
    local active, allowStop, stops = false, false, {}
    SC.NativeActions = { activityStatus = function(subject)
        if subject == holder and active then return "active", "work", "example.test:take_post" end
        return "none"
    end }
    local Supervisor = SC.ActionSupervisor
    local token
    token = assert(Supervisor.begin(holder, {
        owner = "addon_timed_action", action = "addon_timed_action", targetKey = "example.test:take_post",
        phase = "animating", priority = Supervisor.Priority.DOWNTIME,
        metadata = { addonOrder = commands.order, addonCommandSerial = 10 },
        verifiedCancel = true,
        cancelVerified = function() return not active end,
        onCancel = function(subject, reason, current)
            check(subject == holder and current == token, "AUTHORED_REISSUE_STOPS_EXACT_OWNER")
            stops[#stops + 1] = reason
            if not allowStop then return false, "fixture_old_timer_still_owned" end
            active = false
            return true
        end,
    }))
    active = true
    local runtime = { snapshot = snapshot }
    local handled, reason = SC.Decision.update(holder, player, runtime)
    check(handled and reason == "work:example.test:take_post" and #stops == 0 and Supervisor.isCurrent(token),
        "AUTHORED_CURRENT_ORDER_RETAINS_ITS_NATIVE_TIMER: " .. tostring(reason))
    commands.commandSerial, commands.addonIntent.serial = 11, 11
    f.clock = f.clock + 500
    handled, reason = SC.Decision.update(holder, player, runtime)
    check(handled and reason == "fixture_old_timer_still_owned" and #stops == 1
            and stops[1] == "command_changed" and Supervisor.isCurrent(token),
        "AUTHORED_REISSUE_WAITS_FOR_EXACT_OLD_TIMER: " .. tostring(reason))
    allowStop = true
    f.clock = f.clock + 500
    SC.Decision.update(holder, player, runtime)
    check(#stops == 2 and stops[2] == "command_changed" and not Supervisor.isCurrent(token),
        "AUTHORED_REISSUE_RELEASES_ONLY_AFTER_NATIVE_STOP")
    SC.Decision.reset(holder)
    registry[holder.id] = nil
    SC.Senses, SC.NativeActions = oldSenses, oldNative
end
LivingFellows.__testDecisionAuthoredOrder()
LivingFellows.__testDecisionAuthoredOrder = nil

function LivingFellows.__testLogisticsAuditReuse()
    local SC = LivingFellows
    local carrier = actor("sc-logistics-audit-reuse", 32, 30, { recruited = true })
    local first = SC.Logistics.status(carrier)
    f.clock = f.clock + 4000
    check(SC.Logistics.status(carrier) == first, "an unchanged inventory reuses its logistics audit")
    SC.InventoryIndex.touch(carrier)
    local touched = SC.Logistics.status(carrier)
    check(touched ~= first, "a reported inventory change rebuilds the audit at once")
    f.clock = f.clock + 5000
    check(SC.Logistics.status(carrier) ~= touched, "an unreported change is seen within five seconds")
end
LivingFellows.__testLogisticsAuditReuse()
LivingFellows.__testLogisticsAuditReuse = nil

print("SUBJECT_PASS checks=" .. tostring(f.checks()))
