-- SPDX-License-Identifier: MIT
-- Production native dispatch with a retained-input actor and native Hit semantics.
local SC = LivingFellows
local checks = 0
local function check(value, message)
    checks = checks + 1
    assert(value, "combat recovery check " .. checks .. ": " .. message)
end
local weapon = { __class = "HandWeapon" }
function weapon:getCategory() return "Weapon" end
function weapon:getFullType() return "Base.MeatCleaver" end
function weapon:getType() return "MeatCleaver" end
function weapon:getMaxDamage() return 1.6 end
function weapon:getMaxRange() return 1 end
function weapon:getMinRange() return 0.61 end
function weapon:getCondition() return 10 end
function weapon:getConditionMax() return 10 end
function weapon:isRanged() return false end
local actor = { x = 0, y = 0, z = 0, primary = weapon, vars = {}, attacks = 0,
    forwardX = 1, forwardY = 0 }
function actor:getX() return self.x end
function actor:getY() return self.y end
function actor:getZ() return self.z end
function actor:getVehicle() return nil end
function actor:getPrimaryHandItem() return self.primary end
function actor:setPrimaryHandItem(value) self.primary = value end
function actor:getSecondaryHandItem() return nil end
function actor:setSecondaryHandItem() end
function actor:getUseHandWeapon() return weapon end
function actor:getCharacterActions() return {} end
function actor:getCurrentState() return nil end
function actor:getCompanionActionStateName() return self.actionState or "idle" end
function actor:getVariableBoolean(name) return self.vars[name] == true end
function actor:getVariableString(name) return tostring(self.vars[name] or "") end
function actor:setVariable(name, value) self.vars[name] = value end
function actor:clearVariable(name) self.vars[name] = nil end
function actor:faceLocationF() return true end
function actor:setForwardDirection(x, y) self.forwardX, self.forwardY = x, y end
function actor:getForwardDirectionX() return self.forwardX end
function actor:getForwardDirectionY() return self.forwardY end
function actor:setRunning(value) self.running = value end
function actor:setSprinting(value) self.sprinting = value end
function actor:setSneaking(value) self.sneaking = value end
function actor:isSneaking() return self.sneaking == true end
function actor:setMoving(value)
    if value == false and self.rejectStop then return end
    self.moving = value
    if not value then self.moveRequested = false end
end
function actor:isMoving() return self.moving == true end
function actor:MoveForward(distance, dx, dy)
    self.distance, self.dx, self.dy, self.moveRequested = distance, dx, dy, true
    self.moving = true
end
function actor:setCompanionMovementTarget(x, y, z, tolerance, ttlMs)
    self.movementTarget = { x = x, y = y, z = z, tolerance = tolerance, ttlMs = ttlMs }
    return self.rejectBounds ~= true
end
function actor:updateFrame()
    if self.moveRequested and self.moving and not self.attackStarted then
        self.x, self.y = self.x + self.distance * self.dx, self.y + self.distance * self.dy
    end
end
function actor:isCompanionMovementClear() return self.obstructed ~= true end
function actor:CanSee() return self.hidden ~= true end
function actor:setIsAiming(value) self.aiming = value end
function actor:isAiming() return self.aiming == true end
function actor:setCompanionTacticalMovement(value) self.aiming = value return true end
function actor:setAimAtFloor(value) self.floorAim = value end
function actor:isAimAtFloor() return self.floorAim == true end
function actor:setCompanionFloorAttackInput(enabled, stomp)
    self.floorInput, self.stompInput = enabled == true, stomp == true
    return self.rejectFloorInput ~= true
end
function actor:setCompanionAimTarget(value) self.aimTarget = value end
function actor:setCompanionFloorTarget(value) self.floorTarget = value end
function actor:isDoShove() return self.shove == true end
function actor:setDoShove(value) self.shove = value end
function actor:isDoGrapple() return false end
function actor:setDoGrapple() end
function actor:isAttackStarted() return self.attackStarted == true end
function actor:setAttackStarted(value) self.attackStarted = value == true end
function actor:setInitiateAttack(value) self.initiateAttack = value == true end
function actor:isPerformingAttackAnimation() return self.attackAnimation == true end
function actor:setPerformingAttackAnimation(value) self.attackAnimation = value == true end
function actor:isPerformingShoveAnimation() return self.shoveAnimation == true end
function actor:setPerformingShoveAnimation(value) self.shoveAnimation = value == true end
function actor:isPerformingStompAnimation() return self.stompAnimation == true end
function actor:setPerformingStompAnimation(value) self.stompAnimation = value == true end
function actor:setShoveStompAnim(value) self.shoveStompAnimation = value == true end
function actor:clearHandToHandAttack() self.attackStarted = false end
function actor:releaseCompanionStaleAttack()
    self.attackStarted, self.initiateAttack, self.attackAnimation = false, false, false
    self.shoveAnimation, self.stompAnimation, self.shoveStompAnimation = false, false, false
    return true
end
function actor:getMeleeDelay() return self.meleeDelay or 0 end
function actor:getRecoilDelay() return self.recoilDelay or 0 end
function actor:CanAttack() return not self.attackStarted and self.warming ~= true end
function actor:isAuthorizedHandToHandAction() return true end
function actor:setAuthorizedHandToHandAction() end
function actor:isAuthorizedHandToHand() return true end
function actor:setAuthorizedHandToHand() end
function actor:setAttackType() end
function actor:DoAttack()
    -- Model the native preflight overwriting output flags. At this prone body
    -- orientation/range, automatic shove targeting would remain standing.
    self.floorAim = self.floorInput == true
    if self.floorAim then self.shove = self.stompInput == true end
    self.attacks = self.attacks + 1
    self.attackStarted = true
    return false
end
function actor:getCompanionAttackCollisionSerial() return self.serial or 0 end
function actor:getCompanionAttackCollisionHitCount() return self.hitCount or 0 end
function actor:getCompanionAttackCollisionTarget() return self.collisionTarget end
function actor:didCompanionAttackCollisionHitTarget() return self.targetHit == true end
local target = { x = 2, y = 0, z = 0, health = 5, hits = 0 }
function target:getX() return self.x end
function target:getY() return self.y end
function target:getZ() return self.z end
function target:getCurrentSquare() return self.square or {} end
function target:getHealth() return self.health end
function target:isDead() return self.health <= 0 end
function target:isOnFloor() return true end
function target:isProne() return true end
function target:Hit(attackWeapon, wielder, damage, ignoreDamage)
    self.hits = self.hits + 1
    ignoreDamage = ignoreDamage or (wielder:isDoShove() and not wielder:isAimAtFloor())
    self.ignored = ignoreDamage
    if not ignoreDamage then self.health = self.health - damage end
end
local provider = { directNative = true }
local savedAttackType = AttackType
AttackType = { SHOVE = {}, STOMP = {}, SHOT = {}, MELEE_SWING = {} }
local function dispatch(action, extra)
    local intent = extra or {}
    intent.action, intent.target = action, target
    return SC.NativeActions.dispatch(actor, "walk", intent, provider)
end
local function approach()
    target.x = actor.x + 2
    local ok, reason = dispatch("combat_approach", {
        dx = 1, dy = 0, keepFacing = true, weaponReady = true,
    })
    check(ok, "approach starts: " .. tostring(reason))
    actor:updateFrame()
    target.x = actor.x + 0.9
end
do
    local attacks = actor.attacks
    function actor:isCompanionVerticalClimbProtected() return self.climbProtected end
    actor.climbProtected, actor.moving = true, true
    local held, holdReason = SC.NativeActions.holdCombatPosition(actor)
    local ready, readyReason = SC.NativeActions.combatReadiness(actor, "attack_melee")
    local started, reason = dispatch("attack_melee")
    local equipped, equipReason = dispatch("equip_weapon", { weapon = {} })
    check(not held and holdReason == "native_climb_in_progress"
        and not ready and readyReason == "native_climb_in_progress"
        and not started and reason == "native_climb_in_progress"
        and not equipped and equipReason == "native_climb_in_progress"
        and actor.primary == weapon and actor.attacks == attacks and actor.moving,
        "a protected vertical climb rejects voluntary combat before mutating native input or gear")
    actor.climbProtected, actor.moving = false, false
end

local priorCommands, beforeHoldFire = SC.Commands, actor.attacks
SC.Commands = { peek = function() return { holdFire = true } end }
local heldFire, heldReason = dispatch("attack_firearm")
check(not heldFire and heldReason == "hold_fire" and actor.attacks == beforeHoldFire,
    "native dispatch rechecks Hold Fire before a provider or native firearm attack can start")
SC.Commands = priorCommands
approach()
local before = actor.x
local held = dispatch("ready_weapon", { combatSpacingHold = true })
for _ = 1, 30 do actor:updateFrame() end
check(held and actor.x == before and not actor.moveRequested and actor.aimTarget == target,
    "a stationary combat hold clears retained movement and keeps facing its live target")
actor.moving, actor.rejectStop = true, true
local stopFailureCount = actor.attacks
local failedHold, failedHoldReason = dispatch("ready_weapon")
local failedAttack, failedAttackReason = dispatch("attack_melee")
check(not failedHold and failedHoldReason == "native_combat_stop_failed"
    and not failedAttack and failedAttackReason == "native_combat_stop_failed"
    and actor.attacks == stopFailureCount,
    "a rejected native stop cannot be reported as a successful hold or start an attack")
actor.rejectStop = false
actor:setMoving(false)
target.x = actor.x + 1.4
local bounded = dispatch("combat_approach", {
    dx = 1, dy = 1, keepFacing = true, weaponReady = true, combatMinimumDistance = 0.9,
})
local endpoint = actor.movementTarget
check(bounded and endpoint and endpoint.x > actor.x and endpoint.y > actor.y
    and math.abs((endpoint.x - actor.x) - (endpoint.y - actor.y)) < 0.00001
    and math.sqrt((target.x - endpoint.x) ^ 2 + (target.y - endpoint.y) ^ 2) >= 0.9
    and math.sqrt((endpoint.x - actor.x) ^ 2 + (endpoint.y - actor.y) ^ 2) <= 0.5
    and endpoint.ttlMs <= 250 and endpoint.tolerance <= 0.02,
    "approach endpoint preserves checked diagonal steering and cannot consume the safe range gap")
target.x = actor.x + 0.8
local bandHeld, bandReason = dispatch("combat_approach", {
    dx = 1, dy = 0, keepFacing = true, weaponReady = true, combatMinimumDistance = 0.9,
})
check(bandHeld and bandReason == "combat_spacing_reached" and not actor.moveRequested,
    "approach already inside desired band returns a stationary success")
actor.moving, actor.rejectStop = true, true
local bandRejected, bandRejectedReason = dispatch("combat_approach", {
    dx = 1, dy = 0, weaponReady = true, combatMinimumDistance = 0.9,
})
check(not bandRejected and bandRejectedReason == "combat_position_hold_failed",
    "reaching the spacing band cannot hide a failed stop")
actor.rejectStop = false
actor:setMoving(false)

actor.pathStatus = "pending"
function actor:getCompanionPathStatus() return self.pathStatus end
function actor:getPathFindBehavior2()
    return { isMovingUsingPathFind = function() return true end,
        hasStartedMoving = function() return false end, cancel = function() end }
end
for _, status in ipairs({ "pending", "ready", "moving", "stopping", "none" }) do
    actor.pathStatus = status
    local telemetry = SC.NativeActions.pathTelemetry(actor)
    check(telemetry.status == status and telemetry.pending == (status == "pending")
        and telemetry.active == (status ~= "none") and telemetry.moving == (status == "moving"),
        "native path telemetry separates owner from motion: " .. status)
end

target.x, target.z = actor.x + 2, actor.z + 1
local wrongFloor, wrongFloorReason = dispatch("combat_approach", {
    dx = 1, dy = 0, combatMinimumDistance = 0.9,
})
check(not wrongFloor and wrongFloorReason == "combat_movement_target_invalid" and not actor.moveRequested,
    "a bounded approach with invalid floor fails closed")
target.z, actor.rejectBounds = actor.z, true
local boundsAccepted = dispatch("combat_approach", {
    dx = 1, dy = 0, combatMinimumDistance = 0.9,
})
check(not boundsAccepted and not actor.moveRequested,
    "native endpoint rejection clears translation before returning")
actor.rejectBounds = false
approach()
before = actor.x
target.health = 0
actor.moving, actor.moveRequested = true, true
local attacksBeforeDeadTarget = actor.attacks
for _, action in ipairs({ "attack_melee", "attack_firearm", "shove", "stomp" }) do
    local accepted, rejectedReason = dispatch(action)
    check(not accepted and rejectedReason == "attack target is dead"
            and actor.attacks == attacksBeforeDeadTarget
            and actor.moving == true and actor.moveRequested == true,
        action .. " rejects a dead target before taking stationary combat ownership")
end
target.health = 5
actor:setMoving(false)
actor.warming = true
local started, reason = dispatch("attack_melee", { weapon = weapon })
actor:updateFrame()
check(not started and reason == "native weapon is not attack-ready" and actor.x == before,
    "model warm-up failure stops approach before returning")
actor.warming = false
approach()
before = actor.x
check(dispatch("attack_melee", { weapon = weapon }), "ready melee starts")
actor:updateFrame()
actor.attackStarted = false
actor:updateFrame()
check(actor.x == before and not actor.moveRequested, "swing exit cannot revive pre-swing input")
-- Build 42 aims the swing along the body's animated look. A body still
-- turning to the target waits, aimed at it, instead of swinging where it
-- points; the wait is bounded.
do
    local priorClock, priorRegistry = getTimestampMs, SC.Registry
    local priorAngle, priorRangeMod = weapon.getMinAngle, weapon.getRangeMod
    -- An upright zombie: a swing at one on the floor cannot reach a standing friend.
    local priorFloor, priorProne = target.isOnFloor, target.isProne
    function target:isOnFloor() return false end
    function target:isProne() return false end
    function weapon:getMinAngle() return 0.75 end
    function weapon:getRangeMod() return 1 end
    local clock = 300000
    getTimestampMs = function() return clock end
    actor.attackStarted, actor.attackAnimation = false, false
    target.x, target.y = actor.x + 0.9, actor.y
    -- A friend 35 degrees round, inside the arc a body turning from 70
    -- degrees sweeps on its way to the zombie.
    local mate = { z = 0 }
    function mate:getX() return self.x end
    function mate:getY() return self.y end
    function mate:getZ() return self.z end
    function mate:isDead() return false end
    local function placeMate(degrees, gap)
        mate.x = actor.x + (gap or 0.8) * math.cos(math.rad(degrees))
        mate.y = actor.y + (gap or 0.8) * math.sin(math.rad(degrees))
    end
    SC.Registry = { snapshot = function() return { { actor = mate } } end }
    placeMate(35)
    actor.look = math.rad(70)
    function actor:getLookAngleRadians() return self.look end
    local attacks = actor.attacks
    local turned, turnReason = dispatch("attack_melee", { weapon = weapon })
    check(not turned and turnReason == "native_body_turning" and actor.attacks == attacks
        and actor.aimTarget == target,
        "TW01 a body turned 70 degrees from its zombie, a friend in the turn, waits, still aimed: "
            .. tostring(turnReason))
    local shoved, shoveReason = dispatch("shove")
    check(not shoved and shoveReason == "native_body_turning" and actor.attacks == attacks,
        "TW02 so does a shove: " .. tostring(shoveReason))
    -- 100 degrees round is clear of the blow the zombie's way, but not of
    -- a body turning to it from 150 degrees.
    placeMate(100)
    actor.look = math.rad(150)
    local swept, sweptReason = dispatch("attack_melee", { weapon = weapon })
    check(not swept and sweptReason == "native_body_turning" and actor.attacks == attacks,
        "TW01b a friend in the arc the body turns through, outside the plain swing, also holds it: "
            .. tostring(sweptReason))
    placeMate(35)
    actor.look = math.rad(-20)
    check(dispatch("attack_melee", { weapon = weapon }) and actor.attacks == attacks + 1,
        "TW03 within 30 degrees it swings")
    actor.attackStarted, actor.attackAnimation = false, false
    actor.look = math.rad(70)
    clock = 400000
    check(not dispatch("attack_melee", { weapon = weapon }), "TW04 the wait starts again for a new turn")
    clock = 401300
    check(dispatch("attack_melee", { weapon = weapon }) and actor.attacks == attacks + 2,
        "TW04 past the 1.2 s bound it swings anyway, as before")
    actor.attackStarted, actor.attackAnimation = false, false
    local priorGet = SC.Config.get
    SC.Config.get = function(key)
        if key == "combatSwingFacingToleranceDegrees" then return 0 end
        return priorGet(key)
    end
    clock = 500000
    local offStarted = dispatch("attack_melee", { weapon = weapon })
    SC.Config.get = priorGet
    check(offStarted and actor.attacks == attacks + 3, "TW05 the wait can be switched off")
    actor.attackStarted, actor.attackAnimation = false, false
    clock = 600000
    placeMate(-100)
    check(dispatch("attack_melee", { weapon = weapon }) and actor.attacks == attacks + 4,
        "TW08 with the friend round the other side, clear of the turn, it swings on the turn")
    actor.attackStarted, actor.attackAnimation = false, false
    SC.Registry = { snapshot = function() return {} end }
    check(dispatch("attack_melee", { weapon = weapon }) and actor.attacks == attacks + 5,
        "TW09 with nobody near it swings on the turn, as before")
    actor.attackStarted, actor.attackAnimation = false, false
    actor.getLookAngleRadians, actor.look = nil, nil
    weapon.getMinAngle, weapon.getRangeMod = priorAngle, priorRangeMod
    target.isOnFloor, target.isProne = priorFloor, priorProne
    getTimestampMs, SC.Registry = priorClock, priorRegistry
    actor:updateFrame()
end

for _, action in ipairs({ "attack_melee", "attack_firearm", "shove", "stomp" }) do
    actor.attackStarted, actor.meleeDelay, actor.recoilDelay = false, 8, 10
    target.x = actor.x + (action == "stomp" and 0.5 or 0.9)
    local count = actor.attacks
    local ok, why = dispatch(action)
    check(not ok and why == "native_melee_recovery" and actor.attacks == count and actor.meleeDelay == 8,
        action .. " waits for native post-animation melee recovery")
    actor.meleeDelay, actor.recoilDelay = 0, 0
    check(dispatch(action), action .. " resumes after native recovery reaches zero")
end
actor.attackStarted, actor.meleeDelay, actor.recoilDelay = false, 0, 10
check(not SC.NativeActions.combatReadiness(actor, "attack_melee"), "melee honors residual recoil")
check(not SC.NativeActions.combatReadiness(actor, "attack_firearm"), "firearm honors residual recoil")
check(SC.NativeActions.combatReadiness(actor, "shove"), "defensive shove follows player rule and ignores firearm recoil")
check(SC.NativeActions.combatReadiness(actor, "stomp"), "stomp follows player hand-to-hand recovery rule")
actor.recoilDelay = 0
actor.shoveAnimation = true
check(not SC.NativeActions.combatReadiness(actor, "attack_melee"), "shove animation retains attack ownership")
actor.shoveAnimation, actor.stompAnimation = false, true
check(not SC.NativeActions.combatReadiness(actor, "attack_melee"), "stomp animation retains attack ownership")
actor.stompAnimation = false
actor.actionState = "melee"
check(not SC.NativeActions.combatReadiness(actor, "attack_melee"),
    "melee action state retains ownership even while individual animation flags transition")
actor.actionState = nil

actor.attackStarted, actor.initiateAttack, actor.attackAnimation = true, true, true
actor.shoveAnimation, actor.stompAnimation, actor.shoveStompAnimation = true, true, true
local staleReleased, staleReason = SC.NativeActions.releaseStaleAttack(actor)
check(staleReleased and staleReason == "stale_native_attack_released"
        and not actor.attackStarted and not actor.initiateAttack
        and not actor.attackAnimation and not actor.shoveAnimation
        and not actor.stompAnimation and not actor.shoveStompAnimation,
    "dead-target cleanup releases and verifies every independent native attack owner")

local function impact(nativeTarget, hit, healthAfter)
    actor.attackStarted, actor.hidden, actor.obstructed = false, false, false
    target.x, target.z = actor.x + 0.5, actor.z
    local before = target.health
    check(dispatch("stomp"), "stomp request starts before impact")
    check(actor.floorAim and actor.shove and actor.floorInput and actor.stompInput,
        "explicit stomp survives native floor preflight and retains actor-local input")
    if healthAfter ~= nil then target.health = healthAfter end
    actor.collisionTarget = nativeTarget
    actor.targetHit = hit == true
    actor.hitCount = hit and 1 or 0
    actor.serial = (actor.serial or 0) + 1
    local ok, why, evidence = SC.NativeActions.pollCombatEvents(actor)
    local second = SC.NativeActions.pollCombatEvents(actor)
    return ok, why, evidence, target.health - before, second
end
target.health, target.hits = 5, 0
local ok, why, evidence, delta, second = impact(target, true, 4.4)
check(ok and why == "stomp_collision_landed" and evidence.result == "landed"
    and evidence.hitCount == 1 and delta < 0 and target.hits == 0 and second == false,
    "one target-specific native stomp is consumed once without a Lua Hit")
target.health = 5
ok, why, evidence, delta = impact(target, false)
check(ok and why == "stomp_collision_no_effect" and evidence.result == "no_effect"
    and delta == 0 and target.hits == 0,
    "a native miss remains harmless instead of being converted to a fallback hit")
target.health = 5
local other = { getX = function() return actor.x + 0.5 end,
    getY = function() return actor.y end, getZ = function() return actor.z end }
ok, why, evidence, delta = impact(other, true)
check(ok and why == "stomp_collision_no_effect"
    and evidence.collisionTargetMatched == false and delta == 0 and target.hits == 0,
    "collision evidence for another target cannot authorize damage or success")
actor.hidden, actor.obstructed, actor.attackStarted = false, false, false
target.x, target.z = actor.x + 0.5, actor.z
actor.rejectFloorInput = true
local floorRejected = dispatch("stomp")
check(not floorRejected and not actor.floorInput and not actor.floorAim,
    "failed floor input selection releases input and cannot start a phantom stomp")
actor.rejectFloorInput, actor.warming = false, true
check(not dispatch("stomp") and not actor.floorInput,
    "native CanAttack rejection releases the temporary floor input")
actor.warming = false
check(dispatch("attack_melee", { floorAttack = true }) and actor.floorAim and not actor.shove,
    "a floor weapon swing uses explicit floor aim without becoming a stomp")
actor.attackStarted = false
check(dispatch("shove") and not actor.floorInput and not actor.floorAim,
    "standing shove clears the previous floor input lease")
actor.hidden, actor.obstructed, actor.attackStarted = false, false, false
target.z = 0
local readiness = {
    health = 100, close = 1, occupiedSectors = 1, endurance = 1, woundPressure = 0,
    panic = 0, stress = 0, pain = 0, heavyLoad = 0, escapeDanger = 0, support = 0,
    immediate = 1, strength = 5, nimble = 2, fitness = 5, combatSkill = 3,
    weaponQuality = 1, weaponCost = 1, confidence = 70, escapeClearance = 3,
    footing = { crowd = 0, tree = false }, staminaCritical = false,
}
local _, _, record = SC.Combat.meleeRange(actor, weapon)
record.equipped = true
local function choices(distance, closing, attacking)
    return SC.Combat._actionUtilitiesForTests(actor, nil,
        { pressure = 1, escapeSquares = {}, encircled = false },
        { actor = target, distanceSq = distance * distance, bearing = "front", visible = true,
            attacking = attacking, closingSpeed = closing, score = 90 },
        record, nil, {}, readiness)
end
function target:isOnFloor() return false end
function target:isProne() return false end
local spacing = SC.Combat.meleeSpacing(actor, weapon, { closingSpeed = 1.5 })
check(spacing.desired > spacing.nativeMinimum and spacing.desired < 1
    and spacing.defend > spacing.minimum, "desired stance and early defense are distinct from permissive hit reach")
check(choices(0.5, 1.5, true)[1].kind == "shove", "short-blade fighter defends before body contact")
check(choices(0.90, 0, false)[1].kind == "melee", "short weapon retains a usable swing band")
check(choices(0.78, 0, false)[1].kind == "melee", "stationary target inside useful reach can be struck")
check(choices(0.78, 1.5, false)[1].kind == "backstep", "closing speed adds bounded early defensive movement")
actor.meleeDelay = 8
local recovering = choices(1.8, 0, false)
for _, choice in ipairs(recovering) do
    check(choice.kind ~= "melee" and choice.kind ~= "shove" and choice.kind ~= "approach",
        "native recovery does not attack or advance toward the zombie")
end
actor.meleeDelay = 0
AttackType = savedAttackType
SC.NativeActions.resetCombatEvents(actor)
do
    local priorReload, priorRack, priorQueue = ISReloadWeaponAction, ISRackFirearm, ISTimedActionQueue
    local queue, starts = { queue = {} }, 0
    local function append(action)
        starts = starts + 1
        queue.queue[#queue.queue + 1] = action
        queue.current = action
    end
    ISTimedActionQueue = { getTimedActionQueue = function() return queue end, add = append }
    ISReloadWeaponAction = { BeginAutomaticReload = function(owner, gun)
        check(owner == actor and gun == weapon, "reload remains bound to the exact actor and gun")
        check(not actor.vars.isRacking and not actor.vars.RackAiming,
            "a new native load cannot inherit a completed rack's animation selectors")
        append({ gun = gun })
    end }
    ISRackFirearm = { new = function(_, owner, gun)
        check(owner == actor and gun == weapon, "rack remains bound to the exact actor and gun")
        return { gun = gun }
    end }
    for _, kind in ipairs({ "reload", "unjam" }) do
        actor.attackStarted, actor.attackAnimation, actor.moving, actor.running = false, false, true, true
        actor.actionState = "idle"
        actor.vars.isRacking, actor.vars.RackAiming = true, true
        local accepted, why = dispatch(kind, { weapon = weapon })
        check(accepted and not actor.moving and not actor.running,
            kind .. " stops the preceding run before starting its native queue: " .. tostring(why))
        queue = { queue = {} }
        actor.moving, actor.rejectStop = true, true
        local before = starts
        local rejected, reason = dispatch(kind, { weapon = weapon })
        check(not rejected and reason == "native_combat_stop_failed" and starts == before,
            kind .. " never queues behind a rejected locomotion stop")
        actor.rejectStop = false
    end
    ISReloadWeaponAction, ISRackFirearm, ISTimedActionQueue = priorReload, priorRack, priorQueue
end
do
    local priorQueue, priorBlocker = ISTimedActionQueue, SC.GameplayUtil.movementStateBlocker
    local action = { Type = "ISReloadWeaponAction", character = actor, gun = weapon,
        stopOnWalk = false, stopOnRun = true }
    local queue = { current = action, queue = { action } }
    ISTimedActionQueue = { queues = { [actor] = queue } }
    SC.GameplayUtil.movementStateBlocker = function() return "unfinished_action" end
    actor.attackStarted, actor.attackAnimation, actor.actionState = false, false, "idle"
    local phase, owner, name = SC.NativeActions.activityStatus(actor)
    check(phase == "active" and owner == "native" and name == "reload",
        "the native activity reports reload rather than an unidentified animation")
    local intent = { action = "backstep", dx = -1, dy = 0,
        firearmService = action, weapon = weapon, allowMovingTurn = true }
    check(SC.Locomotion.authorize(actor, "walk", intent),
        "locomotion authorizes a walking step beside the retained native gun action")
    local accepted, why = SC.NativeActions.dispatch(actor, "walk", intent, provider)
    check(accepted and actor.moving and not actor.running and queue.current == action and #queue.queue == 1,
        "walking preserves the exact native reload queue: " .. tostring(why))
    check(not SC.NativeCombatActions.permitsServiceWalk(actor, "run", intent),
        "gun servicing never authorizes running")
    SC.GameplayUtil.movementStateBlocker = function() return "knocked_down" end
    check(not SC.Locomotion.authorize(actor, "walk", intent),
        "gun servicing never bypasses a real movement blocker")
    SC.GameplayUtil.movementStateBlocker = function() return "unfinished_action" end
    action.Type = "ISRackFirearm"
    check(SC.NativeCombatActions.permitsServiceWalk(actor, "walk", intent),
        "the exact native rack action also permits walking")
    action.stopOnWalk = true
    check(not SC.NativeCombatActions.permitsServiceWalk(actor, "walk", intent),
        "a modded action's walking prohibition remains authoritative")
    action.stopOnWalk = false
    queue.current = { Type = "ISInventoryTransferAction", character = actor }
    check(not SC.NativeCombatActions.permitsServiceWalk(actor, "walk", intent),
        "a stale gun-action receipt cannot authorize walking during another action")
    queue.current = action
    action.character = target
    check(not SC.NativeCombatActions.permitsServiceWalk(actor, "walk", intent),
        "another actor's rack cannot authorize this companion's movement")
    SC.NativeActions.holdCombatPosition(actor)
    ISTimedActionQueue, SC.GameplayUtil.movementStateBlocker = priorQueue, priorBlocker
end
do
    local priorTypes, priorAttacking, priorTypeSetter = AttackType, actor.isAttacking, actor.setAttackType
    AttackType = { NONE = {} }
    function actor:isAttacking() return self.attackType ~= AttackType.NONE end
    function actor:setAttackType(value) self.attackType = value end
    actor.attackType, actor.attackStarted, actor.attackAnimation, actor.actionState = {}, true, true, "attack"
    check(not SC.NativeCombatActions.releaseCompletedInput(actor) and actor.attackType ~= AttackType.NONE,
        "gun service cannot clear the input of a committed native attack")
    actor.attackStarted, actor.attackAnimation, actor.actionState = false, false, "idle"
    check(SC.NativeCombatActions.releaseCompletedInput(actor) and not actor:isAttacking(),
        "a finished shot releases its transient input without changing native gun ammunition")
    AttackType, actor.isAttacking, actor.setAttackType = priorTypes, priorAttacking, priorTypeSetter
end
do
    local loadedSquare = SC.GameplayUtil.loadedSquare
    local loaded = true
    SC.GameplayUtil.loadedSquare = function(point) return loaded and point or nil end
    local scout = { x = 20.5, y = 20.5, z = 0, obstructed = false,
        isCompanionMovementClear = actor.isCompanionMovementClear }
    local fallen = { __class = "IsoZombie", x = 19.9, y = 20.5, z = 0 }
    function fallen:isOnFloor() return self.standing ~= true end
    function fallen:isSitAgainstWall() return self.sitting == true end
    function fallen:isGettingUp() return self.rising == true end
    function fallen:isCrawling() return self.crawling == true end
    function fallen:isAttacking() return self.attacking == true end
    local scored = { { actor = fallen, distanceSq = 0.36 } }
    local snapshot = { threats = scored, immediateCount = 1, immediateAttackers = scored }
    local waypoint = { x = 24, y = 20, z = 0 }
    local function canLeave()
        SC.ZombieFacts.forget(fallen)
        return SC.Combat.canContinueScoutReturn(scout, waypoint, snapshot, scored)
    end
    fallen.sitting = true
    check(canLeave(), "the scout can walk away from a seated contact even when it reports floor contact")
    fallen.sitting = false
    check(canLeave(), "a scout can take a clear first step away from one downed zombie")
    waypoint.x = 16
    check(not canLeave(), "a path toward the downed zombie keeps combat in control")
    waypoint.x, scout.obstructed = 24, true
    check(not canLeave(), "a blocked first walking step keeps combat in control")
    scout.obstructed, loaded = false, false
    check(not canLeave(), "a scout cannot use an unloaded return waypoint to leave combat")
    loaded, fallen.rising = true, true
    check(not canLeave(), "a rising zombie still gets a combat response")
    fallen.rising, fallen.crawling = false, true
    check(not canLeave(), "a crawler still gets a combat response")
    fallen.crawling, fallen.attacking = false, true
    check(not canLeave(), "an active attacker still gets a combat response")
    fallen.attacking, fallen.standing = false, true
    check(not canLeave(), "an upright zombie still gets a combat response")
    fallen.standing, scored[1].rescue = false, true
    check(not canLeave(), "a scout will still defend a pinned ally")
    scored[1].rescue = nil
    snapshot.threats = { scored[1], { actor = { x = 21, y = 20, z = 0 } } }
    check(not canLeave(), "a second nearby contact still gets a combat response")
    SC.GameplayUtil.loadedSquare = loadedSquare
end
do
    local priorClock, priorLocal = getTimestampMs, getSpecificPlayer
    local priorTypes, priorCommands = AttackType, SC.Commands
    local priorFactions, priorPurdy = SC.Factions, SC.OddballPurdy
    local priorUseWeapon, priorDoAttack = actor.getUseHandWeapon, actor.DoAttack
    local clock, attempt, receipt, holdFire, protected, liveChecks = 6000, 11, 7, false, false, 0
    local rifle = { __class = "HandWeapon", isRanged = function() return true end }
    local otherRifle = { __class = "HandWeapon", isRanged = function() return true end }
    function actor:getCompanionAttackAttemptSerial() return attempt end
    function actor:getCompanionAttackReceiptSerial() return receipt end
    function actor:getUseHandWeapon() return self.primary end
    getTimestampMs = function() return clock end
    getSpecificPlayer = function() return target end
    AttackType = { SHOT = {} }
    local commands = function() return { holdFire = holdFire } end
    SC.Commands = { peek = commands, peekExisting = commands }
    SC.Factions = { firearmTargetProtected = function() return protected end }
    SC.OddballPurdy = { validateWindowCommit = function(owner, victim, shot)
        liveChecks = liveChecks + 1
        return owner == actor and victim == target and shot.groupId == "purdy_fixture" and shot.weapon == rifle
    end }
    local function arm()
        actor:releaseCompanionStaleAttack()
        actor.actionState, actor.primary, actor.recoilDelay = "idle", rifle, 0
        actor.x, actor.y, actor.z = 0, 0, 1
        target.x, target.y, target.z, target.health = 4, 0, 0, 5
        local accepted, why = dispatch("attack_firearm", { purdyWindowShot = "purdy_fixture", weapon = rifle })
        check(accepted, "authored firearm dispatch: " .. tostring(why))
        attempt = attempt + 1
    end
    arm()
    check(SC.Combat.firearmCommitPolicy(actor, target) == "protect" and liveChecks == 1,
        "exact next native aim and weapon reach the Purdy live check and retain native hit protection")
    check(SC.Combat.firearmCommitPolicy(actor, target) == "friendly_in_attack_lane" and liveChecks == 1,
        "a second collision cannot reuse the authored cross-floor authorization")
    arm()
    holdFire = true
    check(SC.Combat.firearmCommitPolicy(actor, target) == "hold_fire", "live Hold Fire blocks the pending shot")
    holdFire = false
    check(SC.Combat.firearmCommitPolicy(actor, target) == "friendly_in_attack_lane" and liveChecks == 1,
        "Hold Fire denies and consumes a pending authored attack")
    arm()
    protected = true
    check(SC.Combat.firearmCommitPolicy(actor, target) == "friendly_attack_target" and liveChecks == 1,
        "the current target protection vetoes an authored authorization")
    protected = false
    arm()
    local replacement = { x = 4, y = 0, z = 0 }
    local shot, authored = SC.NativeActions.consumePurdyWindowShot(actor, replacement)
    local _, stillPending = SC.NativeActions.consumePurdyWindowShot(actor, target)
    check(shot == nil and authored and not stillPending,
        "a different native collision target consumes the ticket without granting it")
    arm()
    actor.primary = otherRifle
    check(SC.Combat.firearmCommitPolicy(actor, target) == "purdy_window_shot_invalid",
        "an equipped item replacement invalidates the ticket")
    arm()
    actor.getUseHandWeapon = function() return otherRifle end
    check(SC.Combat.firearmCommitPolicy(actor, target) == "purdy_window_shot_invalid",
        "a changed active native weapon also invalidates the ticket")
    actor.getUseHandWeapon = function(owner) return owner.primary end
    arm()
    attempt = attempt + 1
    check(SC.Combat.firearmCommitPolicy(actor, target) == "purdy_window_shot_invalid",
        "a different native attempt serial invalidates the ticket")
    arm()
    receipt = receipt + 1
    check(SC.Combat.firearmCommitPolicy(actor, target) == "purdy_window_shot_invalid",
        "an intervening native receipt invalidates the ticket")
    arm()
    clock = clock + 4000
    check(SC.Combat.firearmCommitPolicy(actor, target) == "purdy_window_shot_invalid",
        "an expired authorization cannot cross the floor")
    arm()
    SC.NativeActions.resetCombatEvents(actor)
    check(SC.Combat.firearmCommitPolicy(actor, target) == "friendly_in_attack_lane",
        "combat reset removes the actor's pending authored attack")
    actor:releaseCompanionStaleAttack()
    actor.DoAttack = function() return false end
    local started = dispatch("attack_firearm", { purdyWindowShot = "purdy_fixture", weapon = rifle })
    local _, lingering = SC.NativeActions.consumePurdyWindowShot(actor, target)
    check(not started and not lingering, "a failed native launch leaves no shot authorization")
    getTimestampMs, getSpecificPlayer = priorClock, priorLocal
    AttackType, SC.Commands, SC.Factions, SC.OddballPurdy = priorTypes, priorCommands, priorFactions, priorPurdy
    actor.getUseHandWeapon, actor.DoAttack = priorUseWeapon, priorDoAttack
end
SC_TEST_REPORT = "COMBAT_RECOVERY_KAHLUA_PASS checks=" .. checks
