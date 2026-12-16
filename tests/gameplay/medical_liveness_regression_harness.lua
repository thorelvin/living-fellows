-- SPDX-License-Identifier: MIT
-- Isolated regression for native body-part defaults and dead rescue candidates.
local SC, checks = LivingFellows, 0
local M, U = SC.Medical, SC.GameplayUtil
local function check(value, message)
    checks = checks + 1
    assert(value, "medical liveness regression " .. checks .. ": " .. message)
end
local function part(bandaged, bleeding, life)
    local value = { hasBandage = bandaged == true, isBleeding = bleeding == true, life = life or 0 }
    function value:bandaged() return self.hasBandage end
    -- Exact native semantics: true on healthy, unbandaged parts too.
    function value:isBandageDirty() return self.life <= 0 end
    function value:bleeding() return self.isBleeding end
    function value:getBleedingTime() return self.isBleeding and 10 or 0 end
    return value
end
local square = { getX = function() return 0 end, getY = function() return 0 end,
    getZ = function() return 0 end }
local function patient(health, parts)
    local body = { health = health, parts = parts or {} }
    function body:getHealth() return self.health end
    function body:getBodyParts() return self.parts end
    function body:IsInfected() return self.infected == true end
    function body:getApparentInfectionLevel() return self.infection or 0 end
    local value = { body = body, __class = "IsoPlayer", data = {}, inventory = { items = {} } }
    function value:getBodyDamage() return self.body end
    function value:getHealth() return self.body.health end
    function value:getSquare() return square end
    function value:getX() return self.x or 0.5 end
    function value:getY() return 0.5 end
    function value:getZ() return 0 end
    function value:isDead() return self.dead == true end
    function value:getModData() return self.data end
    function value:getInventory() return self.inventory end
    function value.inventory:getItems() return self.items end
    return value
end
local helper = patient(100, { part(false), part(false), part(false) })
local assessed = M.assess(helper)
check(assessed.dirtyBandages == 0 and not assessed.needsBandageChange and assessed.woundCount == 0,
    "native zero bandage life does not invent dirty bandages on healthy parts")
local dirtyPart = part(true, false, 0)
function dirtyPart:getScratchTime() return 9 end
local dirty = patient(80, { dirtyPart })
check(M.assess(dirty).dirtyBandages == 1 and M.assess(dirty).needsBandageChange,
    "a genuinely worn dirty bandage still requests replacement")
local clean = patient(80, { part(true, false, 10) })
check(not M.assess(clean).needsBandageChange, "clean worn bandage remains clean")
local living = patient(60, { part(false, true) })
check(M.assess(living).needsBandage and M.assess(living).dirtyBandages == 0,
    "uncovered bleeding still needs treatment, not dirty-bandage replacement")
local dead = patient(0, { part(false, true), part(false, true), part(false, true) })
check(not M.isLivingPatient(dead), "zero body health excludes rescue even before native death flag updates")
local corpse = patient(100, { part(false, true) })
corpse.dead = true
check(not M.isLivingPatient(corpse), "native dead flag excludes a stale positive-health corpse")
local terminal = patient(15, { part(false, true) })
terminal.body.infected, terminal.body.infection = true, 100
check(not M.isLivingPatient(terminal), "terminal Knox actor cannot remain a rescue patient")
local accepted, reason = M.treat(helper, dead, {})
check(not accepted and reason == "invalid_patient" and M.peek(helper) == nil,
    "direct treatment rejects zero-health patient without claiming an action")
local snapshot = { threats = {}, immediateAttackers = {}, immediateCount = 0, threatCount = 0,
    allies = {}, escapeSquares = {}, sounds = {} }
local originalTreat, calls = M.treat, 0
M.treat = function() calls = calls + 1 return true, "selected_patient" end
M.update(helper, dead, { snapshot = snapshot })
check(calls == 0, "medical rescue selection ignores corpse bleeding")
M.update(helper, living, { snapshot = snapshot })
check(calls == 1, "medical rescue selection still treats a living bleeding player")
M.treat = originalTreat
local function rescueCount(player, allies)
    snapshot.allies = allies or {}
    local candidates = SC.Decision._evaluateForTests(helper, player, snapshot,
        { recruited = true, order = "stay" }, M.assess(helper), {}, {}, 1000)
    local count = 0
    for _, candidate in ipairs(candidates) do
        if candidate.kind == "medical" and candidate.detail and candidate.detail.rescue then count = count + 1 end
    end
    return count
end
check(rescueCount(dead, { { actor = corpse }, { actor = terminal } }) == 0,
    "decision emergency scoring cannot select dead player, dead ally, or terminal patient")
local savedCanTreatPatient = M.canTreatPatient
M.canTreatPatient = function() return true, "ready" end
check(rescueCount(living) == 1, "decision rescue priority still selects living bleeding player")
check(rescueCount(dead, { { actor = living } }) == 1, "dead player cannot mask a living ally's rescue")
snapshot.threatCount = 2
check(rescueCount(living) == 0,
    "a helper pinned by a crowd does not select a rescue it cannot perform")
snapshot.threatCount = 0
M.canTreatPatient = savedCanTreatPatient

-- Decisions read treatment readiness every beat, for themselves and each
-- casualty, and each fresh read is a body assessment plus bandage, splint and
-- clothing searches. An answer is reused for a second unless invalidated.
do
    local savedAssess, savedNow, assessments, clock = M.assess, U.nowMs, 0, 50000
    M.assess = function(...)
        assessments = assessments + 1
        return savedAssess(...)
    end
    U.nowMs = function() return clock end
    local bleeder = patient(60, { part(false, true) })
    local firstReady, firstReason = M.canTreatPatient(helper, bleeder)
    local firstCount = assessments
    local againReady, againReason = M.canTreatPatient(helper, bleeder)
    check(firstCount >= 1 and assessments == firstCount
            and againReady == firstReady and againReason == firstReason,
        "a second decision read within a second reuses the readiness answer: "
            .. tostring(firstCount) .. "/" .. tostring(assessments))
    clock = clock + 1000
    M.canTreatPatient(helper, bleeder)
    local expiredCount = assessments
    check(expiredCount > firstCount, "the readiness answer expires after a second")
    M.invalidate(bleeder)
    M.canTreatPatient(helper, bleeder)
    check(assessments > expiredCount, "an invalidated patient is read fresh")
    U.nowMs, M.assess = savedNow, savedAssess
end

-- Death during a real staged treatment releases its owner and supplies.
local savedNative, savedSupervisor, savedMove, savedStop = SC.NativeActions, SC.ActionSupervisor, U.move, U.stop
SC.ActionSupervisor = nil
SC.NativeActions = { visualStatus = function() return "active" end,
    clearVisual = function() end, cancelVisual = function() return true end }
U.move, U.stop = function() return true end, function() return true end
local bandage = { getFullType = function() return "Base.Bandage" end }
helper.inventory.items = { bandage }
function helper.inventory:contains(item) return self.items[1] == item end
accepted = M.treat(helper, living, { snapshot = snapshot })
check(accepted and M.peek(helper) and M.peek(helper).phase == "bandaging",
    "living patient starts a staged bandage transaction")
living.body.health = 0
M.treat(helper, helper, { snapshot = snapshot })
check(M.peek(helper) == nil and helper.inventory.items[1] == bandage,
    "patient death cancels animation ownership without consuming reserved bandage")
SC.NativeActions, SC.ActionSupervisor, U.move, U.stop = savedNative, savedSupervisor, savedMove, savedStop

-- Run real Decision.update and real Medical.update, isolating only world services
-- and movement endpoints. Low health with no treatable injury is not a medicine
-- action and must never strand Follow behind the safety-tier fallback guard.
do
    local saved = {}
    for _, name in ipairs({ "Commands", "Positioning", "Navigation", "Senses", "Combat",
        "Needs", "InfectionCrisis", "Autonomy", "Encounter", "Logistics", "FactionBehavior",
        "Personality", "Objectives", "Downtime", "Dialogue", "ActionSupervisor", "NativeActions",
        "Locomotion", "Performance", "FieldWork" }) do
        saved[name] = SC[name]
        SC[name] = nil
    end
    local oldStop, oldMove = U.stop, U.move
    SC.Commands = { effective = function()
        return { recruited = true, order = "follow", moveMode = "walk" }
    end }
    SC.Positioning = {
        formationTarget = function(_, leader) return leader end,
        shouldHold = function() return false end,
        followMode = function() return "walk" end,
    }
    SC.Navigation = { request = function(value)
        value.followCalls = (value.followCalls or 0) + 1
        return true, "followed"
    end }
    U.stop = function(value) value.stopCalls = (value.stopCalls or 0) + 1 return true end
    local leader = patient(100)
    leader.x = 10.5
    local function quietRuntime()
        return { snapshot = { threats = {}, immediateAttackers = {}, escapeSquares = {},
            allies = {}, threatCount = 0, immediateCount = 0, pressure = 0, sounds = {} } }
    end
    local fieldWorker, fieldPolls, fieldInterrupts = patient(100), 0, 0
    SC.FieldWork = {
        wants = function(value) return value == fieldWorker end,
        update = function()
            fieldPolls = fieldPolls + 1
            return true, "field_watchdog_polled"
        end,
    }
    SC.NativeActions = {
        activityStatus = function(value)
            if value == fieldWorker then return "active", "work", "chop_tree" end
            return "none"
        end,
        interruptOwnedActivity = function()
            fieldInterrupts = fieldInterrupts + 1
            return false, "native_work_busy"
        end,
    }
    SC_TEST_CLOCK = SC_TEST_CLOCK + 1000
    local fieldHandled, fieldReason = SC.Decision.update(
        fieldWorker, leader, quietRuntime())
    check(fieldHandled and fieldReason == "field_watchdog_polled"
        and fieldPolls == 1 and not fieldWorker.followCalls,
        "Decision polls a following field worker through its active native work lease")
    local urgentField = quietRuntime()
    urgentField.snapshot.immediateCount = 1
    urgentField.snapshot.immediateAttackers = { { actor = patient(100) } }
    SC_TEST_CLOCK = SC_TEST_CLOCK + 1000
    SC.Decision.update(fieldWorker, leader, urgentField)
    check(fieldPolls == 1 and fieldInterrupts == 1,
        "urgent danger preempts field polling while native work owns the actor")
    SC.FieldWork, SC.NativeActions = nil, nil
    local function medicalCount(value, target, runtime)
        local count = 0
        local proposals = SC.Decision._evaluateForTests(value, target, runtime.snapshot,
            SC.Commands.effective(), M.assess(value, runtime), {}, {}, SC_TEST_CLOCK)
        for _, proposal in ipairs(proposals) do
            if proposal.kind == "medical" then count = count + 1 end
        end
        return count, proposals
    end
    for _, health in ipairs({ 100, 35, 19, 18, 10, 1 }) do
        local value, runtime = patient(health), quietRuntime()
        check(not M.hasActionableNeed(value, M.assess(value), true)
                and medicalCount(value, leader, runtime) == 0,
            "health " .. health .. " alone cannot propose self medicine")
        local treated, treatmentReason = M.update(value, leader, runtime)
        check(not treated and treatmentReason == "no_medical_action",
            "health " .. health .. " alone has no treatment executor action")
        local handled, result
        for _ = 1, 10 do
            SC_TEST_CLOCK = SC_TEST_CLOCK + 1000
            handled, result = SC.Decision.update(value, leader, runtime)
        end
        check(handled and result == "followed" and (value.followCalls or 0) > 0
                and (value.stopCalls or 0) == 0 and SC.Decision.peek(value).current == "follow",
            "health " .. health .. " follows normally without a medical or safety hold: "
                .. tostring(handled) .. "/" .. tostring(result))
        local rescuer, rescueRuntime = patient(100), quietRuntime()
        rescueRuntime.snapshot.allies = { { actor = value } }
        check(medicalCount(rescuer, value, rescueRuntime) == 0,
            "health " .. health .. " alone cannot propose player or ally rescue")
        local oldTreat, rescueCalls = M.treat, 0
        M.treat = function() rescueCalls = rescueCalls + 1 return true, "unexpected_rescue" end
        M.update(rescuer, value, rescueRuntime)
        M.treat = oldTreat
        check(rescueCalls == 0, "health " .. health .. " alone cannot execute a rescue")
    end

    local fragile, danger = patient(10), quietRuntime()
    danger.snapshot.threats = { { actor = patient(100), distanceSq = 9, visible = true } }
    danger.snapshot.threatCount = 1
    local _, proposals = medicalCount(fragile, leader, danger)
    check(proposals[1].kind == "combat" and proposals[1].emergency
            and proposals[1].safetyTier == SC.Decision.SafetyTier.SURVIVAL,
        "critical health still promotes real danger to survival combat and its retreat policy")
    SC.Combat = { update = function() return false, "blocked_defense" end }
    local handled, reason
    for _ = 1, 4 do
        SC_TEST_CLOCK = SC_TEST_CLOCK + 1000
        handled, reason = SC.Decision.update(fragile, leader, danger)
    end
    check(handled and reason == "safety_guarded_hold:combat" and not fragile.followCalls,
        "a rejected critical combat response still cannot fall through to routine Follow")
    SC.Combat = nil

    -- A zombie seen behind a tall fence keeps combat selected although combat
    -- has no viable action. The companion may guard briefly, then must rejoin a
    -- leader who walks away instead of holding that pose indefinitely.
    local function fencedRuntime(immediate)
        local runtime = quietRuntime()
        local threat = { actor = patient(100), distanceSq = 9, visible = true }
        runtime.snapshot.threats = { threat }
        runtime.snapshot.threatCount = 1
        runtime.snapshot.closeThreatCount = 1
        if immediate then
            runtime.snapshot.immediateAttackers = { threat }
            runtime.snapshot.immediateCount = 1
        end
        return runtime
    end
    local function holdTicks(value, target, runtime, ticks)
        local tickHandled, tickResult
        for _ = 1, ticks do
            SC_TEST_CLOCK = SC_TEST_CLOCK + 1000
            tickHandled, tickResult = SC.Decision.update(value, target, runtime)
        end
        return tickHandled, tickResult
    end
    SC.Combat = { update = function() return false, "no_viable_target_action" end }
    local stranded, strandedRuntime = patient(100), fencedRuntime(false)
    local briefHandled, briefResult = holdTicks(stranded, leader, strandedRuntime, 3)
    check(briefHandled and briefResult == "safety_guarded_hold:combat" and not stranded.followCalls,
        "an unreachable non-immediate threat first produces a brief guarded hold: "
            .. tostring(briefResult))
    local leashHandled, leashResult = holdTicks(stranded, leader, strandedRuntime, 3)
    check(leashHandled and leashResult == "followed" and (stranded.followCalls or 0) > 0,
        "the bounded hold releases a stranded follower to its departing leader: "
            .. tostring(leashResult))
    local nearLeader = patient(100)
    nearLeader.x = 3.5
    local guarding, guardingRuntime = patient(100), fencedRuntime(false)
    local nearHandled, nearResult = holdTicks(guarding, nearLeader, guardingRuntime, 8)
    check(nearHandled and nearResult == "safety_guarded_hold:combat" and not guarding.followCalls,
        "a companion still guards an unreachable threat while its leader stays close: "
            .. tostring(nearResult))
    local attacked, attackedRuntime = patient(100), fencedRuntime(true)
    local attackedHandled, attackedResult = holdTicks(attacked, leader, attackedRuntime, 8)
    check(attackedHandled and attackedResult == "safety_guarded_hold:combat"
            and not attacked.followCalls,
        "an immediate attacker keeps the defensive hold regardless of leash time or distance: "
            .. tostring(attackedResult))
    SC.Combat = { update = function() return false, "safe_barrier_target" end }
    local protected, protectedRuntime = patient(100), fencedRuntime(false)
    protectedRuntime.snapshot.threats[1].safeBarrier = true
    local protectedHandled, protectedResult = holdTicks(
        protected, nearLeader, protectedRuntime, 2)
    check(protectedHandled and protectedResult == "followed"
            and (protected.followCalls or 0) > 0,
        "a safely blocked zombie cannot interrupt Follow")
    -- Combat that finds nothing it may engage (every zombie out of reach or not
    -- credible for the doctrine) is not a failed defense: a follower keeps
    -- moving with its leader instead of freezing into a guarded hold.
    SC.Combat = { update = function() return false, "no_credible_target" end }
    local roaming, roamingRuntime = patient(100), fencedRuntime(false)
    local roamHandled, roamResult = holdTicks(roaming, nearLeader, roamingRuntime, 2)
    check(roamHandled and roamResult == "followed" and (roaming.followCalls or 0) > 0
            and (roaming.stopCalls or 0) == 0,
        "a targetless combat pass keeps a follower moving with its leader: "
            .. tostring(roamResult))
    local pinned, pinnedRuntime = patient(100), fencedRuntime(true)
    local pinnedHandled, pinnedResult = holdTicks(pinned, nearLeader, pinnedRuntime, 2)
    check(pinnedHandled and pinnedResult == "safety_guarded_hold:combat"
            and not pinned.followCalls,
        "an immediate attacker still holds when combat reports no credible target: "
            .. tostring(pinnedResult))
    -- Once combat has found nothing to engage, a follower facing only distant
    -- threats ranks Follow above combat until the short re-check window ends.
    local noCredibleAt = SC_TEST_CLOCK
    SC.Combat = {
        update = function() return false, "no_credible_target" end,
        peek = function() return { noCredibleAt = noCredibleAt } end,
    }
    local savedAutonomy = SC.Autonomy
    SC.Autonomy = nil
    local distant = quietRuntime()
    distant.snapshot.threats = { { actor = patient(100), distanceSq = 400, visible = true } }
    distant.snapshot.threatCount = 1
    local weaponsFree = { recruited = true, order = "follow", combatDoctrine = "weapons_free" }
    local cooled = SC.Decision._evaluateForTests(roaming, nearLeader, distant.snapshot,
        weaponsFree, M.assess(roaming), {}, {}, noCredibleAt + 500)
    local expired = SC.Decision._evaluateForTests(roaming, nearLeader, distant.snapshot,
        weaponsFree, M.assess(roaming), {}, {}, noCredibleAt + 5000)
    SC.Autonomy = savedAutonomy
    check(cooled[1] and cooled[1].kind == "follow" and expired[1] and expired[1].kind == "combat",
        "a recent no-target verdict lets Follow outrank distant-threat combat until it expires")
    SC.Combat = nil

    local criticalPart = part(true, false, 0)
    function criticalPart:getScratchTime() return 9 end
    local criticalDirty, cleanRuntime = patient(19, { criticalPart }), quietRuntime()
    criticalDirty.inventory.items = { { getFullType = function() return "Base.Bandage" end } }
    local oldTreat, treatedPatient = M.treat, nil
    M.treat = function(_, target) treatedPatient = target return true, "replace_actual_bandage" end
    local replaced = M.update(criticalDirty, leader, cleanRuntime)
    M.treat = oldTreat
    check(replaced and treatedPatient == criticalDirty
            and medicalCount(criticalDirty, leader, cleanRuntime) == 1,
        "critical dirty-bandage proposal and execution agree on actual self treatment")

    local legacy, legacyRuntime = patient(10), quietRuntime()
    legacyRuntime.downed, legacyRuntime.needsRescue = true, true
    check(M.assess(legacy, legacyRuntime).downed and not M.assess(legacy).downed
            and medicalCount(legacy, leader, legacyRuntime) == 1,
        "only an explicit supplied legacy downed state requests emergency self recovery")
    U.move = function(_, _, intent)
        check(intent.action == "recover_from_downed", "legacy recovery uses the existing native recovery action")
        return false
    end
    local recovered, recoveryReason = M.update(legacy, leader, legacyRuntime)
    check(not recovered and recoveryReason == "recovery_action_rejected"
            and legacyRuntime.downed and legacyRuntime.needsRescue,
        "a rejected native recovery preserves the explicit legacy state")
    U.move = function(value, _, intent)
        value.recoveryAction = intent.action
        return true
    end
    for _ = 1, 5 do
        SC_TEST_CLOCK = SC_TEST_CLOCK + 1000
        SC.Decision.update(legacy, leader, legacyRuntime)
    end
    check(legacy.recoveryAction == "recover_from_downed" and not legacyRuntime.downed
            and not legacyRuntime.needsRescue and (legacy.followCalls or 0) > 0,
        "accepted legacy recovery clears its flags and resumes Follow through real decisions")
    U.stop, U.move = oldStop, oldMove
    for name, value in pairs(saved) do SC[name] = value end
end
-- Playtest: a companion spent its days re-dressing the same wounds. Vanilla
-- ISApplyBandage gives a dressing the item's own power PLUS a term for the
-- First Aid of whoever applied it; only the item's power was used here, so a
-- companion's bandage went dirty far sooner than the player's doing the same
-- thing with the same item, and a trained medic got nothing for the training.
do
    local savedPerks = Perks
    Perks = { Doctor = "Doctor" }
    local plain = { itemType = "Base.Bandage" }
    function plain:getBandagePower() return 2.0 end
    local unskilled = {}
    function unskilled:getPerkLevel(perk) return perk == Perks.Doctor and 0 or 0 end
    local trained = {}
    function trained:getPerkLevel(perk) return perk == Perks.Doctor and 6 or 0 end

    local novice = M._bandageLifeForTests(unskilled, plain)
    local medic = M._bandageLifeForTests(trained, plain)
    check(novice > 2.0,
        "a dressing lasts longer than its own power alone: " .. tostring(novice))
    check(medic > novice,
        "First Aid makes a dressing last longer: " .. tostring(medic)
            .. " vs " .. tostring(novice))
    check(math.abs(medic - ((6 + 1) * 0.75 + 2.0)) < 0.001,
        "the skill term matches the midpoint of vanilla's range: " .. tostring(medic))

    local powerless = { itemType = "Base.RippedSheets" }
    function powerless:getBandagePower() return 0 end
    check(M._bandageLifeForTests(unskilled, powerless) >= 1,
        "a dressing with no power of its own still lasts a little")
    check(M._bandageLifeForTests(nil, plain) >= 2.0,
        "an unknown applier still gets the dressing's own power")
    Perks = savedPerks
end

do
    local savedExpedition = SC.Expedition
    local savedSpecificPlayer = getSpecificPlayer
    local homeMedic = patient(100)
    local awayPatient = patient(70, { part(false, true) })
    local awayMedic = patient(100)
    SC.Expedition = {
        isMember = function(value)
            return value == awayPatient or value == awayMedic
        end,
    }
    check(not M.sameCareGroup(homeMedic, awayPatient)
            and M.sameCareGroup(awayMedic, awayPatient)
            and M.sameCareGroup(homeMedic, homeMedic),
        "medical care stays within the home group or the same expedition")
    local allowed, reason = M.canTreatPatient(homeMedic, awayPatient)
    check(not allowed and reason == "different_expedition_group",
        "a base medic cannot reserve remote expedition first aid")
    getSpecificPlayer = function(index)
        return index == 0 and homeMedic or nil
    end
    check(M.sameCareGroup(homeMedic, awayPatient),
        "the player can treat an expedition member reached in person")
    getSpecificPlayer = savedSpecificPlayer
    SC.Expedition = savedExpedition
end

do
    local savedPeek = SC.Commands.peek
    local savedMode = SC.Positioning.playerMoveMode
    local savedRoute = SC.Navigation._fastOpenRouteForRequest
    local savedNow = U.nowMs
    local savedPlayer = getSpecificPlayer
    local time, routeOpen = 60000, true
    local runner = patient(100)
    -- Native path actions may advance the player while isMoving stays false.
    function runner:isMoving() return false end
    local medic = patient(100)
    local squadMate = patient(70, { part(false, true) })
    local baseResident = patient(70, { part(false, true) })
    squadMate.x, baseResident.x = 2, 2
    local follow = { recruited = true, order = "follow", group = "Alpha" }
    SC.Commands.peek = function(value)
        if value == medic or value == squadMate then return follow end
        return { recruited = true, order = "base", group = "Alpha" }
    end
    SC.Positioning.playerMoveMode = function() return "jog" end
    SC.Navigation._fastOpenRouteForRequest = function()
        return routeOpen and { square } or nil
    end
    U.nowMs = function() return time end
    getSpecificPlayer = function(index) return index == 0 and runner or nil end
    check(not M.travelRescueEligible(medic, baseResident, runner),
        "a running follower does not leave the road for a base resident")
    check(M.travelRescueEligible(medic, squadMate, runner),
        "nearby squadmates remain eligible for care while the leader runs")
    medic.x, squadMate.x = 4, 6
    check(M.travelRescueEligible(medic, squadMate, runner),
        "a medic beside a wounded running squadmate can still help")
    medic.x, squadMate.x = 4, 8
    check(not M.travelRescueEligible(medic, squadMate, runner),
        "a running medic does not chase a casualty outside the tight squad")
    medic.x, squadMate.x = 8, 6
    check(not M.travelRescueEligible(medic, squadMate, runner),
        "a medic already behind the runner must catch up before helping")
    medic.x, squadMate.x = nil, 2
    runner.x = 20
    check(not M.travelRescueEligible(medic, squadMate, runner),
        "a squadmate left behind the running leader cannot pull a medic back")
    local accepted, reason = M.treat(medic, squadMate)
    check(not accepted and reason == "travel_rescue_deferred",
        "direct medical delegation also refuses a casualty left behind")
    runner.x = nil
    squadMate.x = 12
    check(not M.travelRescueEligible(medic, squadMate, runner),
        "a distant squadmate cannot pull a medic off the running leader")
    squadMate.x, routeOpen, time = 2, false, time + 400
    check(not M.travelRescueEligible(medic, squadMate, runner),
        "a blocked direct route is deferred during a running follow")
    local savedExpedition = SC.Expedition
    local expeditionLeader = patient(100)
    SC.Expedition = {
        isMember = function(value)
            return value == medic or value == squadMate
                or value == expeditionLeader
        end,
        current = function() return { leader = { actor = expeditionLeader } } end,
    }
    SC.Positioning.playerMoveMode = function(value)
        return value == runner and "jog" or "walk"
    end
    medic.x, squadMate.x, routeOpen = 4, 8, true
    local _, expeditionReason = M.treat(medic, squadMate)
    check(expeditionReason ~= "travel_rescue_deferred",
        "a distant running player cannot defer a stationary expedition medic")
    SC.Expedition = savedExpedition
    SC.Commands.peek, SC.Positioning.playerMoveMode = savedPeek, savedMode
    SC.Navigation._fastOpenRouteForRequest, U.nowMs = savedRoute, savedNow
    getSpecificPlayer = savedPlayer
end

-- A bleeding companion able to dress its own wound takes it over from a friend
-- still walking to it. A friend already in reach keeps the patient.
do
    local savedNative, savedSupervisor, savedMove, savedStop = SC.NativeActions, SC.ActionSupervisor, U.move, U.stop
    SC.ActionSupervisor = nil
    SC.NativeActions = { visualStatus = function() return "active" end,
        clearVisual = function() end, cancelVisual = function() return true end }
    U.move, U.stop = function() return true end, function() return true end
    local savedTargets, savedRequestAny, savedArrived =
        SC.Navigation.interactionTargets, SC.Navigation.requestAny, U.arrived
    SC.Navigation.interactionTargets = function() return { square } end
    SC.Navigation.requestAny = function() return true, "moving" end
    U.arrived = function() return true end
    local medic = patient(100, { part(false) })
    local kit = { getFullType = function() return "Base.Bandage" end }
    medic.inventory.items = { kit }
    function medic.inventory:contains(item) return self.items[1] == item end
    local bleeder = patient(70, { part(false, true) })
    bleeder.x = 6
    local quietSnapshot = { threats = {}, immediateAttackers = {}, immediateCount = 0, threatCount = 0,
        allies = {}, escapeSquares = {}, sounds = {} }
    local started, startWhy = M.treat(medic, bleeder, { snapshot = quietSnapshot })
    check(started and M.peek(medic) and M.peek(medic).phase == "approaching"
        and M.treatmentHolder(bleeder) == medic,
        "TO00 a friend 5.5 m off claims the bleeding patient and walks over: "
            .. tostring(M.peek(medic) and M.peek(medic).phase) .. " " .. tostring(startWhy))
    local _, why = M.canTreatPatient(bleeder, bleeder)
    check(why ~= "patient_already_treated" and M.selfCareTakesOver(bleeder, medic),
        "TO01 the bleeding fellow may dress its own wound meanwhile: " .. tostring(why))
    check(M.claimPatient(bleeder, bleeder) and M.treatmentHolder(bleeder) == bleeder,
        "TO02 and takes the claim over")
    M.treat(medic, bleeder, { snapshot = quietSnapshot })
    check(M.peek(medic) == nil, "TO03 the friend's trip then ends")
    M.releasePatient(bleeder, bleeder)
    check(M.treat(medic, bleeder, { snapshot = quietSnapshot }) and M.peek(medic)
        and M.peek(medic).phase == "approaching", "TO04 a fresh walk-over")
    bleeder.x = 1.5
    check(not M.selfCareTakesOver(bleeder, medic) and not M.claimPatient(bleeder, bleeder),
        "TO05 a friend already in reach keeps the patient")
    bleeder.x = 6
    local savedConfig = U.config
    U.config = function(key)
        if key == "medicalSelfCareTakesOver" then return false end
        return savedConfig(key)
    end
    check(not M.selfCareTakesOver(bleeder, medic), "TO06 the takeover can be switched off")
    U.config = savedConfig
    bleeder.body.parts = { part(false, false) }
    M.invalidate(bleeder)
    check(not M.selfCareTakesOver(bleeder, medic), "TO07 a wound no longer bleeding is left to the friend")
    M.cancel(medic, "test_done")
    SC.Navigation.interactionTargets, SC.Navigation.requestAny, U.arrived =
        savedTargets, savedRequestAny, savedArrived
    SC.NativeActions, SC.ActionSupervisor, U.move, U.stop = savedNative, savedSupervisor, savedMove, savedStop
end

-- An emergency rip yields the vanilla number of rags: one per covered body
-- part, less holes and patches, at least two when it can. The first dresses
-- the wound; the rest stay in the bag for the next one.
do
    local savedRand = ZombRand
    local function highest(low, high) if high == nil then return 0 end return high - 1 end
    local function lowest(low, high) if high == nil then return 0 end return low end
    ZombRand = highest
    local tearer = patient(80, { part(false, true) })
    local shirt = { type = "Base.Tshirt_DefaultTEXTURE", covered = 5, holes = 1, patches = 0, dirt = 0, blood = 0 }
    function shirt:getNbrOfCoveredParts() return self.covered end
    function shirt:getHolesNumber() return self.holes end
    function shirt:getPatchesNumber() return self.patches end
    function shirt:getDirtiness() return self.dirt end
    function shirt:getBloodLevel() return self.blood end
    check(M.emergencyRagCount(tearer, shirt) == 4, "RG01 five covered parts less a hole give up to four rags")
    ZombRand = lowest
    check(M.emergencyRagCount(tearer, shirt) == 2, "RG02 and at least two")
    shirt.covered = 1
    check(M.emergencyRagCount(tearer, shirt) == 1, "RG03 a one-part garment gives one")
    shirt.covered = 5
    local function bagWith(...)
        local bag = { items = { ... } }
        function bag:contains(item)
            for _, value in ipairs(self.items) do if value == item then return true end end
            return false
        end
        return bag
    end
    local function count(bag, wanted)
        local found = 0
        for _, value in ipairs(bag.items) do
            if value ~= shirt and value.type == wanted then found = found + 1 end
        end
        return found
    end
    ZombRand = highest
    local bag = bagWith(shirt)
    local rag, transaction = M._commitEmergencyBandageForTests(bag,
        { clothing = shirt, character = tearer, material = "Base.RippedSheets" })
    check(rag and not bag:contains(shirt) and count(bag, "Base.RippedSheets") == 4
            and #transaction.extras == 3,
        "RG04 one rip of the shirt leaves four clean rags: " .. tostring(count(bag, "Base.RippedSheets")))
    check(M._rollbackEmergencyBandageForTests(bag, transaction) and bag:contains(shirt)
            and count(bag, "Base.RippedSheets") == 0,
        "RG05 a rolled-back rip returns the shirt and takes every rag back")
    shirt.dirt, shirt.blood = 40, 60
    bag = bagWith(shirt)
    M._commitEmergencyBandageForTests(bag, { clothing = shirt, character = tearer, material = "Base.RippedSheets" })
    check(count(bag, "Base.RippedSheets") == 1 and count(bag, "Base.RippedSheetsDirty") == 3,
        "RG06 a filthy shirt's spare rags come out dirty")
    shirt.dirt, shirt.blood = 0, 0
    local savedConfig = U.config
    U.config = function(key)
        if key == "medicalEmergencyRipVanillaYield" then return false end
        return savedConfig(key)
    end
    bag = bagWith(shirt)
    M._commitEmergencyBandageForTests(bag, { clothing = shirt, character = tearer, material = "Base.RippedSheets" })
    check(count(bag, "Base.RippedSheets") == 1, "RG07 the vanilla yield can be switched off")
    U.config = savedConfig
    ZombRand = savedRand
end

-- The fastest bleed is dressed first. A bite counts more than a cut in the
-- severity order, so a bitten hand used to come before a cut neck.
do
    local function bodyPart(name, bleeding, time, bitten)
        local value = part(false, bleeding)
        value.kind, value.time, value.isBitten = name, time, bitten == true
        function value:getType() return self.kind end
        function value:getBleedingTime() return self.isBleeding and self.time or 0 end
        function value:bitten() return self.isBitten end
        return value
    end
    local hand = bodyPart("Hand_R", true, 3, true)
    local neck = bodyPart("Neck", true, 22)
    local arm = bodyPart("UpperArm_R", true, 6, true)
    local hurt = patient(25, { hand, bodyPart("Hand_L", false, 0), arm, neck })
    local assessment = M.assess(hurt)
    check(assessment.wounds[1].name ~= "Neck", "WB00 the severity order puts a bite before the neck")
    local chosen = M._chooseWoundForTests(assessment, true, hurt)
    check(chosen and chosen.name == "Neck", "WB01 the cut neck is dressed before the bitten hand and arm: "
        .. tostring(chosen and chosen.name))
    local need = SC.MedicalProcedures.need(hurt, assessment)
    check(need and need.kind == "bandage" and need.wound and need.wound.name == "Neck",
        "WB02 the care planner dresses the neck first: " .. tostring(need and need.wound and need.wound.name))
    neck.time = 1
    chosen = M._chooseWoundForTests(M.assess(hurt), true, hurt)
    check(chosen and chosen.name == "UpperArm_R", "WB03 a nearly stopped neck waits for the arm: "
        .. tostring(chosen and chosen.name))
    local blind = {
        { name = "Hand_R", bleeding = true, bandaged = false },
        { name = "Neck", bleeding = true, bandaged = false },
        { name = "Torso_Lower", bleeding = true, bandaged = true },
    }
    check(M.worstBleed(blind).name == "Neck", "WB04 with no timer the body part decides")
    check(M.worstBleed(blind, function(w) return w.name ~= "Neck" end).name == "Hand_R",
        "WB05 a held wound is skipped")
    local savedConfig = U.config
    U.config = function(key)
        if key == "medicalWorstBleedFirst" then return false end
        return savedConfig(key)
    end
    check(M.worstBleed(blind).name == "Hand_R", "WB06 the order can be switched back")
    U.config = savedConfig
end

SC_TEST_REPORT = "MEDICAL_LIVENESS_REGRESSION_PASS checks=" .. checks
