-- SPDX-License-Identifier: MIT
local matrix, spy = assert(SC_COMBAT_RETREAT_MATRIX), assert(SC_TEST_RETREAT_TARGET_SPY)
local SC, Combat = LivingFellows, LivingFellows.Combat
local U = SC.GameplayUtil

local function arm(f, actor, mode)
    if mode == "unarmed" then return nil end
    local pistol = mode == "dry"
    local item = f.item(pistol and "Base.Pistol" or "Base.Crowbar", "Weapon",
        { range = pistol and 10 or 1.6, minRange = 0.45, ranged = pistol, ammo = 0, maxAmmo = 15 })
    actor.inventory:AddItem(item)
    actor:setPrimaryHandItem(item)
    local _, _, weapon = Combat.meleeRange(actor, item)
    weapon.equipped, weapon.ranged = true, pistol
    if pistol then
        weapon.ammo = 0
    elseif mode == "damaged" then
        weapon.conditionRatio = 0.1
    end
    return weapon
end

local function captureAssessment(emit, name, actor, scene, weapon, commands, options)
    local active = { kind = "overrun", risk = {}, threshold = {}, thresholdTotal = 0 }
    spy.active = active
    local result = Combat.assessOverrun(actor, scene, weapon, commands, options)
    spy.active = nil
    local risk = 0
    for _, item in ipairs(active.risk) do risk = risk + item.value end
    assert(#active.risk == 15 and math.abs(risk - result.risk) < 0.000001,
        "missed overrun risk for " .. name)
    assert(#active.threshold >= 2 and math.abs(active.thresholdTotal - result.threshold) < 0.000001,
        "missed overrun threshold for " .. name)
    -- The result is the actual public assessment, including readiness and
    -- the local-kite explanation where either one is present.
    emit("overrun", name, { result = result, riskTerms = active.risk,
        thresholdTerms = active.threshold })
    return result
end

local function riskTerms(f, emit)
    local x, y = 25, -25
    LosUtil.openGround(x, y, 6)
    local actor = f.actor("overrun-risk", x, y, { forwardX = 1, forwardY = 0 })
    local room = actor.square.room
    local victim = f.zombie(x + 1, y, {})
    local target = { actor = victim, distanceSq = 1, visible = true, bearing = "front" }
    local exit = f.cell:getGridSquare(x - 2, y, 0)
    local scene = { threats = {target}, allies = {}, escapeSquares = {},
        immediateCount = 2, closeThreatCount = 4, occupiedThreatSectors = 3,
        directionalPressure = 6.1, encircled = true }
    local options = { target = target, playerRequested = true, pushed = true }
    actor.square.room, actor.square.hasTree = { name = "risk-room" }, true
    local wetFloorA, wetFloorB = f.zombie(x, y, {}), f.zombie(x, y, {})
    actor.body.health, actor.endurance = 35, 0.12
    captureAssessment(emit, "unarmed_wounded_encircled_indoors", actor, scene, nil,
        { combatMode = "passive", trust = 0, bond = 0, morale = 15, stress = 70,
            personalityProfile = { courage = 10, caution = 90 } }, options)
    wetFloorA.dead, wetFloorB.dead = true, true
    actor.body.health, actor.endurance = 100, 0.97
    actor.square.room, actor.square.hasTree = nil, false
    scene.encircled = false
    scene.escapeSquares = {{ square = exit, danger = 1.5, nearestThreatSq = 16 }}
    scene.reachableCloseCount, scene.reachableImmediateCount, scene.reachableThreatSectors = 4, 0, 2
    scene.squadPlan = { mode = "hold", supportCount = 2 }
    local trusted = { combatMode = "aggressive", trust = 95, bond = 95, morale = 75,
        personalityProfile = { courage = 90, caution = 15 } }
    captureAssessment(emit, "dry_gun_supported_front", actor, scene, arm(f, actor, "dry"), trusted, options)
    scene.squadPlan.mode, scene.reachableImmediateCount = "disengage", 1
    captureAssessment(emit, "worn_weapon_disengage", actor, scene, arm(f, actor, "damaged"), trusted, options)
    options.playerRequested = false -- Observe the push-alone social context.
    captureAssessment(emit, "push_without_request_flag", actor, scene, arm(f, actor), trusted, options)
    scene.squadPlan = nil
    scene.reachableImmediateCount, actor.endurance = 3, 0.96
    captureAssessment(emit, "three_immediate", actor, scene, arm(f, actor), trusted, options)
    scene.reachableImmediateCount, actor.endurance = 1, 0.01
    captureAssessment(emit, "exhausted_contact", actor, scene, arm(f, actor), trusted, options)
    scene.reachableImmediateCount, actor.endurance = -2, 1
    captureAssessment(emit, "malformed_negative_count", actor, scene, arm(f, actor), trusted, options)
    local config = U.config
    U.config = function(key)
        if key == "combatOverrunRisk" then return 20 end
        return config(key)
    end
    scene.escapeSquares = {}
    scene.reachableImmediateCount, scene.reachableCloseCount, scene.reachableThreatSectors = 1, 1, 1
    captureAssessment(emit, "split_no_escape_cause", actor, scene, arm(f, actor), {}, {})
    U.config = config
    actor.square.room = room
end

local function kiteAndGuardExceptions(f, emit)
    local x, y = 33, -35
    LosUtil.openGround(x, y, 8)
    local actor = f.actor("overrun-kite", x, y, { forwardX = 1, forwardY = 0 })
    local room = actor.square.room
    actor.square.room = nil
    for dx = -4, 0 do
        for dy = -1, 1 do f.cell:getGridSquare(x + dx, y + dy, 0).room = nil end
    end
    local victim = f.zombie(x + 1, y, {})
    local target = { actor = victim, distanceSq = 1, visible = true, bearing = "front",
        closingSpeed = 1.2 }
    local scene = { threats = {target}, allies = {}, escapeSquares = {{
        square = f.cell:getGridSquare(x - 2, y, 0), danger = 2, nearestThreatSq = 16 }},
        immediateCount = 1, closeThreatCount = 2, occupiedThreatSectors = 1 }
    local options = { target = target }
    local commands = { combatMode = "defensive" }
    local weapon = arm(f, actor)
    local open, vector, config = SC.Navigation.openSegment, SC.Navigation.combatVector, U.config
    SC.Navigation.openSegment = function() return true end
    SC.Navigation.combatVector = function() return -1, 0, false end
    U.config = function(key)
        if key == "combatOverrunRisk" then return 1 end
        return config(key)
    end
    local openLane = captureAssessment(emit, "local_kite_and_guarded_opening", actor, scene, weapon, commands, options)
    assert(openLane.localKite and not openLane.overrun, "local kite exception fixture missed")
    SC.Navigation.combatVector = function() return nil end
    local blocked = captureAssessment(emit, "local_kite_blocked_with_opening", actor, scene, weapon, commands, options)
    assert(not blocked.localKite and blocked.overrun, "blocked kite exception fixture missed")
    local second, third = f.zombie(x + 1, y - 1, {}), f.zombie(x + 1, y + 1, {})
    scene.threats[2], scene.threats[3] = { actor = second, visible = true }, { actor = third, visible = true }
    scene.immediateCount, scene.closeThreatCount = 3, 3
    U.config = config
    captureAssessment(emit, "three_at_contact_kite_blocked", actor, scene, weapon, commands, options)
    SC.Navigation.combatVector = function() return -1, 0, false end
    captureAssessment(emit, "three_at_contact_kite_open", actor, scene, weapon, commands, options)
    SC.Navigation.openSegment, SC.Navigation.combatVector = open, vector
    scene.threats[2], scene.threats[3] = nil, nil
    scene.immediateCount, scene.closeThreatCount = 1, 2

    Combat.scoreTargets(actor, nil, scene)
    Combat.peek(actor).guardPost = { kind = "stair" }
    actor.square.room = { name = "covered" }
    scene.squadPlan, scene.reachableImmediateCount = { mode = "hold", holds = 2 }, 1
    local coveredStair, coveredDoor = SC.GuardPost.coveredStair, SC.GuardPost.coveredDoor
    for _, kind in ipairs({ "stairs", "door", "open_room" }) do
        SC.GuardPost.coveredStair = function() return kind == "stairs" end
        SC.GuardPost.coveredDoor = function() return kind == "door" end
        captureAssessment(emit, "guard_" .. kind, actor, scene, weapon, commands, options)
    end
    SC.GuardPost.coveredStair, SC.GuardPost.coveredDoor = coveredStair, coveredDoor
    actor.square.room = room
end

local function doctrineGates(f, emit)
    local x, y = 27, -43
    LosUtil.openGround(x, y, 8)
    local actor = f.actor("doctrine-fighter", x, y, {})
    local player = f.actor("doctrine-player", x + 7, y, { className = "IsoPlayer", recruited = false })
    local policy = { radius = 8, width = 2,
        first = { x = x - 2, y = y + 0.5 }, last = { x = x + 6, y = y + 0.5 } }
    local leash = { radius = 1.5 }
    local target = { actor = f.zombie(x + 6, y + 3, {}), distanceSq = 45, visible = true }
    local snapshot = { allies = {}, player = { immediateThreats = 1 } }
    local gate = Combat._doctrineMayFightForTests
    local doctrines = {
        { combatDoctrine = "stealth" }, { combatDoctrine = "close_defense" },
        { combatDoctrine = "ranged_support" }, { combatDoctrine = "weapons_free" },
        { combatMode = "passive" }, { combatMode = "aggressive" },
        { weaponPriority = "firearm" }, {},
    }
    local names = { "stealth", "close_defense", "ranged_support", "weapons_free",
        "default_passive", "default_aggressive", "default_firearm", "fallback" }
    for index, commands in ipairs(doctrines) do
        local result = {}
        target.distanceSq, target.visible, target.obstructed = 45, true, false
        result.far = gate(actor, target, nil, snapshot, commands)
        result.player = gate(actor, target, player, snapshot, commands)
        target.visible, target.obstructed = false, true
        result.hidden = gate(actor, target, nil, snapshot, commands)
        target.attacking = true
        result.hiddenAttack = gate(actor, target, nil, snapshot, commands)
        target.attacking, target.breaching = nil, true
        result.breach = gate(actor, target, nil, snapshot, commands)
        target.breaching, target.fallen, target.distanceSq = nil, true, 2
        result.fallenNear = gate(actor, target, nil, snapshot, commands)
        target.fallen, target.rescue, target.distanceSq = nil, true, 6.25
        commands.expeditionTravelCombat = leash
        result.rescueOutsideLeash = gate(actor, target, nil, snapshot, commands)
        target.distanceSq = 16
        result.rescueTooFarAway = gate(actor, target, nil, snapshot, commands)
        commands.expeditionTravelCombat = policy
        result.rescueOffRoad = gate(actor, target, nil, snapshot, commands)
        target.rescue = nil
        emit("gate", "doctrine_" .. names[index], result)
    end
end

local function claimAndRoleGates(f, emit)
    local x, y = 39, -35
    local primary, support = f.actor("holder", x, y), f.actor("helper", x, y + 1)
    local challenger = f.actor("challenger", x, y - 1)
    local zombie = f.zombie(x + 4, y, {})
    zombie.id = "held-zombie"
    local another = f.zombie(x + 4, y + 1, {})
    another.id = "other-zombie"
    local cohort = "matrix-roles"
    local claim, now = Combat._claimTargetForTests, f.clock
    local captured = SC_TEST_CAPTURED_LOCALS.SCCombat
    local function lease(row)
        if not row then return false end
        return { actor = row.actor.id, phase = row.phase,
            distance = row.distance, untilAt = row.untilAt - now }
    end
    local function take(name, target, actor, at, request, phase, distance, squad)
        local granted, slots = claim(target, actor, at, squad or cohort, request, phase, distance)
        local reverse = captured.actorClaims[actor]
        emit("gate", "claim_" .. name, { granted = granted,
            primary = slots and lease(slots.primary), support = slots and lease(slots.support),
            requestedRole = request, reverse = reverse and reverse.role, target = reverse and reverse.target.id })
        return slots
    end
    take("primary", zombie, primary, now, nil, "attack", 4)
    take("support", zombie, support, now, nil, nil, 3)
    local slots = take("committed_primary_refuses_challenge", zombie, challenger, now, "primary", "tracking", 1)
    take("other_cohort", zombie, challenger, now, "primary", "tracking", 1, "foreign-roles")
    take("renew_primary_tracking", zombie, primary, now, "primary", "tracking", 4)
    take("closer_support_takes_primary", zombie, support, now, "primary", "tracking", 1)
    take("old_primary_can_take_free_support", zombie, primary, now + 1, nil, nil, 3)
    take("switch_releases_old_reverse", another, support, now + 2, "primary", "attack", 1)
    take("promote_remaining_support", zombie, challenger, now + 3, nil, "tracking", 4)
    local expired = now + U.config("combatEngagementLeaseMs") + 4
    take("expired_leases_free_both_slots", zombie, challenger, expired, nil, "tracking", 1)

    local gate = Combat._roleMayAttackForTests
    local row = { actor = zombie, distanceSq = 16 }
    local snapshot = { immediateCount = 0 }
    local actions = {"approach", "melee", "shove", "shoot", "stomp", "retreat"}
    slots = { primary = { actor = primary } }
    local roles = { "primary", "support", "reserve", "unassigned" }
    for _, role in ipairs(roles) do
        local granted = {}
        for _, action in ipairs(actions) do
            granted[action] = gate(challenger, role, slots, { kind = action }, row, snapshot)
        end
        emit("gate", "role_" .. role, granted)
    end
    local approach = { kind = "approach" }
    row.attacking = true
    local urgent = gate(challenger, "support", slots, approach, row, snapshot)
    row.attacking = nil
    function primary:getCompanionActionStateName() return "Grapple" end
    local grapple = gate(challenger, "support", slots, approach, row, snapshot)
    function primary:getCompanionActionStateName() return "Idle" end
    Combat.scoreTargets(primary, nil, { threats = {} })
    local state = Combat.peek(primary)
    state.noEffectTarget, state.noEffectCollisions = zombie, U.config("combatNoEffectReapproachCount")
    emit("gate", "role_emergency_and_blocked_primary", { emergency = urgent, grapple = grapple,
        noEffect = gate(challenger, "support", slots, approach, row, snapshot) })
end

local function friendRescueGates(f, emit)
    local x, y = 49, -23
    LosUtil.openGround(x, y, 5)
    local actor = f.actor("rescue-fighter", x, y, { forwardX = 1, forwardY = 0 })
    local friend = f.actor("rescue-friend", x + 2, y, {})
    f.registry[friend.id] = friend
    local zombie = f.zombie(x + 1, y, { target = friend })
    zombie.id = "busy-zombie"
    local free = f.zombie(x - 2, y, {})
    free.id = "free-zombie"
    local weapon = arm(f, actor)
    local ready = { health = 100, staminaCritical = false }
    local snapshot = { threats = {{ actor = zombie }}, allies = {{ actor = friend }} }
    local function rescue(name, held, readiness)
        local result, why = Combat.friendRescue(actor, nil, snapshot, held, readiness, f.clock)
        emit("gate", "rescue_" .. name, { result = result, reason = why })
        return result, why
    end
    rescue("unarmed", nil, ready)
    rescue("unfit", weapon, { health = 55 })
    assert(rescue("in_reach", weapon, ready), "rescue fixture did not reach the busy zombie")
    snapshot.threats[2] = { actor = free }
    rescue("free_near", weapon, ready)
    free.target = actor
    SC.ZombieFacts.forget(free)
    rescue("targeted", weapon, ready)
    free.target = nil
    free.square = f.cell:getGridSquare(x - 3, y, 0)
    SC.ZombieFacts.forget(free)
    rescue("loose_switch_risk", weapon, ready)
    snapshot.threats[2] = nil
    Combat._rescueClaims[zombie] = { [f.actor("rescue-a", x, y + 1)] = f.clock,
        [f.actor("rescue-b", x, y - 1)] = f.clock }
    rescue("at_helper_cap", weapon, ready)
    f.clock = f.clock + U.config("combatRescueClaimMs") + 1
    rescue("expired_helper_claim", weapon, ready)
    Combat._rescueClaims[zombie] = nil

    friend.square = f.cell:getGridSquare(x + 4, y, 0)
    zombie.square = f.cell:getGridSquare(x + 3, y, 0)
    SC.ZombieFacts.forget(zombie)
    local navigate = SC.Navigation.openSegment
    SC.Navigation.openSegment = function() return true end
    rescue("approach_strike_point", weapon, ready)
    SC.Navigation.openSegment = function() return false end
    rescue("approach_strike_point_blocked", weapon, ready)
    local navigation = SC.Navigation
    SC.Navigation = nil
    local point = rescue("without_navigation", weapon, ready)
    SC.Navigation = navigation
    SC.Navigation.openSegment = navigate
    assert(point and not point.inReach and point.x ~= nil, "missing navigation fallback fixture missed")
    snapshot.threats[1].obstructed = true
    rescue("obstructed", weapon, ready)
end

function matrix.overrunAndGates(f, emit)
    riskTerms(f, emit)
    kiteAndGuardExceptions(f, emit)
    doctrineGates(f, emit)
    claimAndRoleGates(f, emit)
    friendRescueGates(f, emit)
end
