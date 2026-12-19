-- SPDX-License-Identifier: MIT
-- Replay the real native combat family against recording engine boundaries.
local SC = LivingFellows
local native = SC.NativeActions
local vehicleService = SC.Vehicle
local trace
local opt
local moving, attackStarted, attackReads, climbReads, deadReads, forwardX, forwardY

local actor = {}
local target = {}
local ally = {}
local weapon = {}
local wrongWeapon = {}
local path = {}
local car = {}
local door = {}
local window = {}
local square = {}
local attackTypes = {
    MELEE_SWING = "MELEE_SWING", SHOVE = "SHOVE", STOMP = "STOMP", SHOT = "SHOT",
}
local provider = { directNative = true }
local intent
local identities = {
    [actor] = "actor", [target] = "target", [ally] = "ally", [weapon] = "weapon",
    [wrongWeapon] = "wrongWeapon", [path] = "path", [car] = "car",
    [door] = "door", [window] = "window", [square] = "square", [provider] = "provider",
}

local function argument(value)
    if value == intent then return "intent" end
    if type(value) == "table" then return identities[value] or "unknown-table" end
    return tostring(value)
end

local function note(name, ...)
    if not trace then return end
    local args = {}
    for i = 1, select("#", ...) do args[i] = argument(select(i, ...)) end
    trace[#trace + 1] = name .. "(" .. table.concat(args, ",") .. ")"
end

local function record(owner, prefix, methods)
    for name, body in pairs(methods) do
        local label = prefix .. "." .. name
        owner[name] = function(self, ...)
            assert(self == owner, label)
            note(label, ...)
            return body(...)
        end
    end
end

local function accept() return true end
local function decline() return false end
local function zero() return 0 end

record(actor, "actor", {
    isCompanionVerticalClimbProtected = function()
        climbReads = climbReads + 1
        return climbReads == 2 and opt.climbAfterHold == true
    end,
    getPathFindBehavior2 = function() return path end,
    isMoving = function() return moving end,
    setMoving = function(value) if not opt.stopFailed then moving = value end end,
    setRunning = accept,
    setSprinting = accept,
    isAttackStarted = function()
        attackReads = attackReads + 1
        return attackStarted or (attackReads == 2 and opt.attackAfterReadiness == true)
    end,
    isPerformingAttackAnimation = function() return opt.activeAnimation == true end,
    isPerformingShoveAnimation = decline,
    isPerformingStompAnimation = decline,
    getCompanionActionStateName = function() return opt.stateName or "idle" end,
    getMeleeDelay = function() return opt.meleeDelay or 0 end,
    getRecoilDelay = function() return opt.recoilDelay or 0 end,
    getPrimaryHandItem = function()
        if opt.wrongWeapon then return wrongWeapon end
        return weapon
    end,
    getCompanionAttackCollisionSerial = function()
        if not opt.collisionSerialMissing then return 21 end
    end,
    getCompanionAttackCollisionHitCount = zero,
    getCompanionAttackCollisionTarget = function() return target end,
    didCompanionAttackCollisionHitTarget = decline,
    getCompanionAttackAttemptSerial = function() return 34 end,
    getCompanionAttackReceiptSerial = function() return 33 end,
    getVehicle = function() if opt.seat ~= nil then return car end end,
    getSquare = function() return square end,
    getX = zero,
    getY = zero,
    getZ = zero,
    faceLocationF = function() return opt.faceFailed ~= true end,
    setCompanionAimTarget = accept,
    getLookAngleRadians = function() return opt.lookAngle or 0 end,
    setCompanionFloorAttackInput = function(enabled)
        return not enabled or not opt.floorInputRefused
    end,
    setAimAtFloor = accept,
    setCompanionFloorTarget = accept,
    isDoShove = accept,
    isDoGrapple = accept,
    setDoShove = accept,
    setDoGrapple = accept,
    setIsAiming = accept,
    CanAttack = function() return not opt.notReady end,
    isAuthorizedHandToHandAction = decline,
    isAuthorizedHandToHand = accept,
    setAuthorizedHandToHandAction = accept,
    setAuthorizedHandToHand = accept,
    setAttackType = accept,
    setForwardDirection = function(x, y)
        if not opt.forwardLost then forwardX, forwardY = x, y end
    end,
    getForwardDirectionX = function() return forwardX end,
    getForwardDirectionY = function() return forwardY end,
    getUseHandWeapon = function()
        if opt.purdyIdentityChanged then return wrongWeapon end
        return weapon
    end,
    DoAttack = function()
        attackStarted = not opt.attackDidNotStart
        -- Build 42 returns false even after CombatManager accepts the request.
        return false
    end,
})
record(path, "path", { cancel = accept })
record(target, "target", {
    isDead = function()
        deadReads = deadReads + 1
        return opt.dead or (opt.diesOnFloor and deadReads == 2) or false
    end,
    getHealth = function() return opt.health or 1 end,
    getSquare = function() if not opt.positionUnavailable then return square end end,
    getX = function() return opt.distance or 0.65 end,
    getY = zero,
    getZ = function() return opt.floor or 0 end,
    isProne = function() return opt.grounded == "prone" end,
    isOnFloor = function() return opt.grounded == "onFloor" end,
    isCrawling = function() return opt.grounded == "crawler" end,
})
record(ally, "ally", {
    getSquare = function() return square end,
    getX = function() return -0.6 end,
    getY = function() return 0.6 end,
    getZ = zero,
})
record(weapon, "weapon", {
    getMaxRange = function() return 1.6 end,
    getRangeMod = function() return 1 end,
    getMinRange = function() return 0.25 end,
    getCategory = function() return "Weapon" end,
})
record(car, "car", {
    getSeat = function(who) assert(who == actor); return opt.seat end,
    getCharacter = function(seat)
        assert(seat == opt.seat)
        if not opt.seatOccupantLost then return actor end
    end,
    getPassengerDoor = function(seat)
        assert(seat == opt.seat)
        if not opt.noDoor then return door end
    end,
    getCurrentSpeedKmHour = function() return opt.carSpeed or 0 end,
})
record(door, "door", {
    findWindow = function() if not opt.noWindow then return window end end,
})
record(window, "window", {
    isHittable = function() return opt.windowClosed == true end,
})

local routedProvider
routedProvider = {
    directNative = true,
    attack = function(self, who, action, requested)
        assert(self == routedProvider and who == actor and requested == intent)
        note("provider.attack", self, who, action, requested)
        if opt.providerResult == "error" then assert(false, "recorded attack exception") end
        if opt.providerResult == "refuses" then return false, "fixture_attack_refused" end
        return true, "fixture_attack_accepted"
    end,
}
identities[routedProvider] = "provider"
local providerWithoutNative = { directNative = false }

local command = {}
SC.Commands = {
    peek = function(who)
        assert(who == actor)
        note("orders.peek", who)
        return command
    end,
}
SC.provideRole("orders", "Commands")

local function relationshipSource(name, owns, relationship)
    return {
        owns = function(who)
            assert(who == target)
            note(name .. ".owns", who)
            return opt[owns] == true
        end,
        relationship = function(who, asker)
            assert(who == target and asker == actor)
            note(name .. ".relationship", who, asker)
            return opt[relationship]
        end,
    }
end

SC.StayWithMeAdapter = {
    owns = function(who)
        assert(who == target)
        note("stayWithMe.owns", who)
        return opt.protected == true
    end,
}
SC.BanditsAdapter = relationshipSource("bandits", "bandit", "banditRelation")
SC.ALifeAdapter = relationshipSource("alife", "alife", "alifeRelation")
SC.provideRole("externalFollowerOwnership", "StayWithMeAdapter")
SC.provideRole("hostileNpcOwnership", "BanditsAdapter")
SC.provideRole("externalNpcRecognition", "ALifeAdapter")

local allies, emptyRoster = { { actor = ally } }, {}
SC.Registry = {
    snapshot = function()
        note("registry.snapshot")
        return opt.friendInArc and allies or emptyRoster
    end,
}
local meleeRules = {
    meleeRange = function(who, held)
        assert(who == actor and held == weapon)
        note("combat.meleeRange", who, held)
        return opt.inner or 0.2, opt.outer or 1.4
    end,
    friendlyFireBlocked = function(who, attacked, options)
        assert(who == actor and attacked == target and options.kind == "melee")
        local nearby = options.allies[1]
        assert(nearby == (opt.friendInArc and ally or nil))
        note("combat.friendlyFireBlocked", who, attacked, options.shove,
            options.floorAttack, options.sweepFromAngle, nearby)
        return nearby == ally
    end,
}
SC.Topology = {
    strikeBarrier = function(who, attacked, action, held, options)
        assert(who == actor and attacked == target and held == weapon)
        note("topology.strikeBarrier", who, attacked, action, held, options.allowClosedWindow)
        return opt.barrier ~= nil, opt.barrier
    end,
}
SC.TaxiService = {
    canDefend = function(who, vehicle)
        assert(who == actor and vehicle == car)
        note("taxi.canDefend", who, vehicle)
        return opt.taxiDriver == true
    end,
}
SC.provideRole("meleeRules", "Combat")
SC.provideRole("rideDefense", "TaxiService")

local melee, shot, shove, stomp = "attack_melee", "attack_firearm", "shove", "stomp"
local cases = {
    { "01-no-target", melee, false, "attack intent has no target", { noTarget = true } },
    { "02-protected-target-before-dead", melee, false, "stay_with_me_target_protected",
        { protected = true, dead = true } },
    { "03-dead", melee, false, "attack target is dead", { dead = true } },
    { "03-zero-health", melee, false, "attack target is dead", { health = 0 } },
    { "04-hold-fire", shot, false, "hold_fire", { holdFire = true } },
    { "05-bandits-not-hostile", melee, false, "bandits_target_not_hostile",
        { bandit = true, banditRelation = "neutral" } },
    { "06-alife-not-hostile", melee, false, "alife_target_not_hostile",
        { alife = true, alifeRelation = "friendly" } },
    { "07-stop-failed", melee, false, "native_combat_stop_failed", { stopFailed = true } },
    { "08-readiness-climb", melee, false, "native_climb_in_progress", { climbAfterHold = true } },
    { "08-readiness-animation", melee, false, "native_attack_active", { activeAnimation = true } },
    { "08-readiness-action-state", melee, false, "native_attack_active", { stateName = "MeleeSwipe" } },
    { "08-readiness-melee-delay", melee, false, "native_melee_recovery", { meleeDelay = 2, recoilDelay = 3 } },
    { "08-readiness-recoil-delay", melee, false, "native_recoil_recovery", { recoilDelay = 4 } },
    { "09-range-no-position", melee, false, "attack target position is unavailable", { positionUnavailable = true } },
    { "09-range-other-floor", melee, false, "attack target is on another floor", { floor = 1 } },
    { "09-range-too-close", melee, false, "attack target is inside minimum melee range", { distance = 0.1 } },
    { "09-range-combat-provider", melee, false, "attack target is outside melee range", { outer = 0.5 } },
    { "09-range-shove", shove, false, "attack target is outside shove range", { distance = 1.6 } },
    { "09-range-stomp", stomp, false, "attack target is outside stomp range", { distance = 1 } },
    { "09-range-before-barrier", melee, false, "attack target is outside melee range",
        { distance = 2.5, barrier = "wall" } },
    { "10-strike-barrier", melee, false, "attack_path_blocked:wall", { barrier = "wall" } },
    { "10-closed-window-doctrine", melee, false, "attack_path_blocked:window",
        { orderDoctrine = "weapons_free", barrier = "window" } },
    { "11-provider-handled", melee, true, "fixture_attack_accepted", { providerResult = "accepts" } },
    { "11-provider-refused", melee, false, "fixture_attack_refused", { providerResult = "refuses" } },
    -- The stock runner decorates the nested protected Lua exception.
    { "11-provider-error", melee, false, "Method name is null java.lang.NullPointerException",
        { providerResult = "error" } },
    { "12-no-direct-native", melee, false, "provider operation is unavailable: attack", { noNative = true } },
    { "13-weapon-not-equipped", melee, false, "attack_weapon_not_equipped", { wrongWeapon = true } },
    { "14-no-collision-capability", melee, false, "native combat collision capability is unavailable",
        { missingActor = "getCompanionAttackCollisionHitCount" } },
    { "15-no-floor-capability", stomp, false, "native floor-attack capability is unavailable",
        { missingActor = "setCompanionFloorAttackInput" } },
    { "16-floor-target-standing", stomp, false, "floor attack target is not a live grounded character", {} },
    { "16-floor-target-dies", stomp, false, "floor attack target is not a live grounded character",
        { grounded = "prone", diesOnFloor = true } },
    { "17-collision-serial-unavailable", stomp, false, "native attack collision serial is unavailable",
        { grounded = "onFloor", collisionSerialMissing = true } },
    { "18-attack-started-after-readiness", melee, false, "native attack is already active",
        { attackAfterReadiness = true } },
    { "19-melee-in-car", melee, false, "native melee attacks are disabled inside vehicles", { seat = 1 } },
    { "20-no-vehicle-fire-adapter", shot, false, "vehicle fire adapter is unavailable",
        { seat = 1, vehicleAdapterAbsent = true } },
    { "20-vehicle-doctrine", shot, false, "vehicle_fire_blocked_by_doctrine", { seat = 1 } },
    { "20-vehicle-driver-not-taxi", shot, false, "vehicle_fire_requires_passenger_seat",
        { seat = 0, doctrine = "weapons_free" } },
    { "20-vehicle-seat-not-owned", shot, false, "vehicle_fire_requires_passenger_seat",
        { seat = 1, seatOccupantLost = true, doctrine = "weapons_free" } },
    { "20-vehicle-door-missing", shot, false, "passenger_door_unavailable",
        { seat = 1, noDoor = true, doctrine = "weapons_free" } },
    { "20-vehicle-window-missing", shot, false, "passenger_window_unavailable",
        { seat = 1, noWindow = true, doctrine = "weapons_free" } },
    { "20-vehicle-window-closed", shot, false, "passenger_window_closed",
        { seat = 1, windowClosed = true, doctrine = "weapons_free" } },
    { "20-vehicle-speed-unavailable", shot, false, "vehicle_speed_unavailable",
        { seat = 1, missingCar = "getCurrentSpeedKmHour", doctrine = "weapons_free" } },
    { "20-vehicle-too-fast", shot, false, "vehicle_too_fast_to_fire",
        { seat = 1, carSpeed = 150, doctrine = "weapons_free" } },
    { "20-taxi-too-fast", shot, false, "vehicle_too_fast_to_fire",
        { seat = 0, taxiDriver = true, carSpeed = 0.6, doctrine = "weapons_free" } },
    { "21-aim-no-position", shot, false, "attack target position is unavailable", { positionUnavailable = true } },
    { "22-coarse-face-refused", melee, false, "actor could not face the attack target", { faceFailed = true } },
    { "23-body-turning-friend", melee, false, "native_body_turning",
        { lookAngle = math.pi, friendInArc = true } },
    { "23-body-turning-combat-absent", melee, false, "native_body_turning",
        { lookAngle = math.pi, friendInArc = true, combatAbsent = true } },
    { "24-floor-input-refused", stomp, false, "native floor-attack input could not be selected",
        { grounded = "crawler", floorInputRefused = true } },
    { "25-shove-state-unavailable", melee, false, "native shove action state is unavailable",
        { missingActor = "isDoShove" } },
    { "26-grapple-state-unavailable", melee, false, "native grapple action state is unavailable",
        { missingActor = "isDoGrapple" } },
    { "27-hand-state-unavailable", shove, false, "native hand-to-hand action state could not be selected",
        { missingActor = "setDoGrapple" } },
    { "28-weapon-ready-unavailable", melee, false, "native weapon-ready state could not be requested",
        { missingActor = "setIsAiming" } },
    { "29-can-attack-unavailable", melee, false, "native CanAttack preflight is unavailable",
        { missingActor = "CanAttack" } },
    { "30-weapon-not-attack-ready", melee, false, "native weapon is not attack-ready", { notReady = true } },
    { "31-melee-authorization-unavailable", melee, false, "native melee-action authorization state is unavailable",
        { missingActor = "isAuthorizedHandToHandAction" } },
    { "32-shove-authorization-unavailable", shove, false, "native shove authorization state is unavailable",
        { missingActor = "isAuthorizedHandToHand" } },
    { "33-melee-authorization-not-enabled", melee, false, "native melee-action authorization could not be enabled",
        { missingActor = "setAuthorizedHandToHandAction" } },
    { "34-shove-authorization-not-set", shove, false, "native shove authorization could not be updated",
        { missingActor = "setAuthorizedHandToHand" } },
    { "35-attack-type-missing", melee, false, "native AttackType is unavailable for attack_melee",
        { noAttackType = true } },
    { "36-attack-type-not-set", melee, false, "native attack type could not be selected",
        { missingActor = "setAttackType" } },
    { "37-forward-facing-not-set", melee, false, "native attack facing could not be set",
        { missingActor = "setForwardDirection" } },
    { "38-forward-facing-not-retained", melee, false, "native attack facing was not retained",
        { forwardLost = true } },
    { "39-purdy-shot-identity-lost", shot, false, "purdy_window_shot_identity_unavailable",
        { purdyWindowShot = "fixture-window", purdyIdentityChanged = true } },
    { "40-swing-did-not-start", melee, false, "native attack did not start", { attackDidNotStart = true } },
    { "success-melee-bandit-hostile", melee, true, "attack_started", { bandit = true, banditRelation = "hostile" } },
    { "success-melee-alife-hostile", melee, true, "attack_started", { alife = true, alifeRelation = "hostile" } },
    { "success-melee-floor-inside-minimum", melee, true, "attack_started",
        { grounded = "prone", floorAttack = true, distance = 0.1 } },
    { "success-melee-turn-with-clear-arc", melee, true, "attack_started", { lookAngle = math.pi } },
    { "success-melee-anticipatory", melee, true, "attack_started",
        { anticipatorySwing = true, distance = 1.5, closingSpeed = 0.9, anticipatoryLead = 0.2 } },
    { "success-shove-overlapping", shove, true, "attack_started", { recoilDelay = 4, distance = 0 } },
    { "success-stomp", stomp, true, "attack_started", { recoilDelay = 4, grounded = "onFloor" } },
    { "success-firearm", shot, true, "attack_started", {} },
    { "success-purdy-firearm", shot, true, "attack_started", { purdyWindowShot = "fixture-window" } },
    { "success-passenger-firearm", shot, true, "attack_started", { seat = 1, doctrine = "ranged_support" } },
    { "success-taxi-driver-firearm", shot, true, "attack_started",
        { seat = 0, taxiDriver = true, carSpeed = 0.4, doctrine = "weapons_free" } },
    { "success-vehicle-fire-already-checked", shot, true, "attack_started",
        { seat = 1, vehicleAdapterAbsent = true, vehicleFireChecked = true } },
    -- The wrapper deliberately discards the real readiness helper's third
    -- return value. Pin both the dispatch tuple and the original delay table.
    { "readiness-melee-extra", melee, false, "native_melee_recovery", { meleeDelay = 2, recoilDelay = 3 },
        "delays(melee=2,recoil=3)" },
    { "readiness-recoil-extra", shot, false, "native_recoil_recovery", { meleeDelay = -1, recoilDelay = 5 },
        "delays(melee=0,recoil=5)" },
    { "readiness-shove-extra", shove, true, "combat_ready", { recoilDelay = 3 },
        "delays(melee=0,recoil=3)" },
}

-- Reuse actors and scenario inputs for timing. Reset the simulated observable
-- engine state between calls so every iteration reaches the same native path.
local prepared = {}
for i, row in ipairs(cases) do
    local flags = row[5]
    local requested = {
        target = target, weapon = weapon, combatDoctrine = flags.doctrine,
        floorAttack = flags.floorAttack, vehicleFireChecked = flags.vehicleFireChecked,
        purdyWindowShot = flags.purdyWindowShot, anticipatorySwing = flags.anticipatorySwing,
        closingSpeed = flags.closingSpeed, anticipatoryLead = flags.anticipatoryLead,
    }
    if flags.noTarget then requested.target = nil end
    prepared[i] = requested
end

local function extraTable(value)
    if type(value) ~= "table" then return tostring(value) end
    local labels = {}
    for key, member in pairs(value) do labels[#labels + 1] = key .. "=" .. argument(member) end
    table.sort(labels)
    return "delays(" .. table.concat(labels, ",") .. ")"
end

local function run(row, requested, recording)
    local id, action, expectedOK, expectedReason, flags, expectedExtra = unpack(row)
    opt, intent = flags, requested
    moving, attackStarted = flags.stopFailed == true, false
    attackReads, climbReads, deadReads, forwardX, forwardY = 0, 0, 0, 0, 1
    command.holdFire, command.combatDoctrine = flags.holdFire, flags.orderDoctrine
    native.resetCombatEvents(actor)
    native._turningSince[actor] = nil
    SC.Combat, SC.Vehicle, AttackType = meleeRules, vehicleService, attackTypes
    if flags.combatAbsent then SC.Combat = nil end
    if flags.vehicleAdapterAbsent then SC.Vehicle = nil end
    if flags.noAttackType then AttackType = nil end
    local removedActorMethod, removedCarMethod
    if flags.missingActor then
        removedActorMethod = actor[flags.missingActor]
        actor[flags.missingActor] = nil
    end
    if flags.missingCar then
        removedCarMethod = car[flags.missingCar]
        car[flags.missingCar] = nil
    end
    local handler, selected = SC.NativeCombatActions.dispatch, provider
    if flags.providerResult then selected = routedProvider end
    if flags.noNative then selected = providerWithoutNative end
    if recording then trace = {} end
    local actual
    if expectedExtra then
        actual = SC.Call.pack(native.combatReadiness(actor, action))
    else
        actual = SC.Call.pack(handler(actor, action, intent, selected))
    end
    if flags.missingActor then actor[flags.missingActor] = removedActorMethod end
    if flags.missingCar then car[flags.missingCar] = removedCarMethod end
    if actual[1] ~= expectedOK or actual[2] ~= expectedReason then
        error(id .. ": " .. tostring(actual[1]) .. "/" .. tostring(actual[2]))
    end
    if actual.n ~= (expectedExtra and 3 or 2) then
        error(id .. ": wrong return count " .. actual.n)
    end
    if not recording then return end
    local extra = extraTable(actual[3])
    assert(expectedExtra == nil or extra == expectedExtra, id .. ": " .. extra)
    local rowText = id .. "/" .. action .. " -> " .. tostring(actual[1]) .. "|" .. actual[2]
        .. "|returns=" .. actual.n .. "|extra=" .. extra .. "|" .. table.concat(trace, ";")
    trace = nil
    return rowText
end

local iterations = SC_NATIVE_BENCHMARK_ITERATIONS
if iterations ~= nil then
    for _ = 1, iterations do
        for i, row in ipairs(cases) do run(row, prepared[i], false) end
    end
    SC_TEST_REPORT = "BENCH native-attack n=" .. iterations .. " cases=" .. #cases
end
local rows = {}
for i, row in ipairs(cases) do rows[i] = run(row, prepared[i], true) end
SC_TEST_GOLDEN = table.concat(rows, "\n")
