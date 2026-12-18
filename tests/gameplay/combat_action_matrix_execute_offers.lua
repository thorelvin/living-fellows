-- SPDX-License-Identifier: MIT
-- Exercise the production action seams with the standard gameplay world.
SC_COMBAT_ACTION_MATRIX = SC_COMBAT_ACTION_MATRIX or {}
local Matrix = SC_COMBAT_ACTION_MATRIX

local kinds = {
    "approach", "backstep", "escape", "hold_range", "kite", "melee",
    "reload", "retreat", "shoot", "shove", "stomp", "unjam",
}

local x, y = 60, -60

local function copy(value, scene)
    if type(value) ~= "table" then return value end
    if scene and value == scene then return "snapshot" end
    if value.id then return value.id end
    if value.getFullType then return value:getFullType() end
    if value.getX and value.getY and value.getZ then
        return table.concat({ value:getX(), value:getY(), value:getZ() }, ",")
    end
    local result = {}
    for key, field in pairs(value) do
        local observableKey = type(key) == "table" and copy(key, scene) or key
        assert(type(observableKey) == "string" or type(observableKey) == "number")
        result[observableKey] = copy(field, scene)
    end
    return result
end

local function delta(before, after)
    local change = {}
    for key, current in pairs(after) do
        local previous = before[key]
        if type(current) == "table" and type(previous) == "table" then
            local nested = delta(previous, current)
            for _ in pairs(nested) do
                change[key] = nested
                break
            end
        elseif current ~= previous then
            change[key] = current
        end
    end
    for key in pairs(before) do
        if after[key] == nil then change[key] = "<cleared>" end
    end
    return change
end

local function makeWeapon(f, actor, choice, holstered)
    if choice == "unarmed" then return nil end
    local Combat = LivingFellows.Combat
    local ranged = choice == "ranged" or choice == "jammed" or choice == "empty"
    local item
    if ranged then
        item = f.item("Base.Pistol", "Weapon", {
            ranged = true, ammo = choice == "empty" and 0 or 5,
            maxAmmo = 15, ammoType = "Base.Bullets9mm", range = 8,
        })
        if choice == "empty" then actor.inventory:AddItem(f.item("Base.Bullets9mm", "Ammo")) end
    elseif choice == "knife" then
        item = f.item("Base.HuntingKnife", "Weapon", { range = 0.9, minRange = 0.61 })
    else
        item = f.item("Base.Crowbar", "Weapon", { range = 1.5 })
        function item:getMinAngle() return 0.75 end
    end
    actor.inventory:AddItem(item)
    if not holstered then actor:setPrimaryHandItem(item) end
    local _, _, weapon = Combat.meleeRange(actor, item)
    if ranged then
        weapon = {
            item = item, type = item:getFullType(), ammo = item:getCurrentAmmoCount(),
            maxAmmo = 15, range = 8, ranged = true, jammed = choice == "jammed",
            condition = 10, conditionRatio = 1, staminaCost = 0.6, weight = 1,
        }
    end
    weapon.equipped = not holstered
    return weapon
end

local function arrange(f, name, options)
    local actor = f.actor(name, x, y, { forwardX = 1, forwardY = 0 })
    actor.endurance = options.endurance
    local distance = options.distance or 1.15
    local victim = f.zombie(x + math.floor(distance), y, { onFloor = options.grounded, z = options.z })
    victim.id = name .. "-target"
    function victim:getX() return actor:getX() + distance end
    victim.dead = options.target == "dead"
    function victim:isExistInTheWorld() return options.target ~= "gone" end
    local target = {
        actor = victim, distanceSq = distance ^ 2, score = 90,
        visible = options.visible ~= false, bearing = options.bearing or "front",
        posture = options.grounded and "downed" or "upright", attacking = options.attacking == true,
        closingSpeed = options.closing or 0, safeBarrier = options.safeBarrier,
    }
    if options.target == "missing" then target = nil end
    local contacts = options.contacts or (target and 1 or 0)
    local snapshot = {
        threats = target and { target } or {}, allies = {},
        immediateCount = contacts, closeImmediateCount = contacts, closeThreatCount = contacts,
        occupiedThreatSectors = 1, incomingCount = contacts, pressure = options.pressure or 0,
        escapeSquares = options.noExit and {} or {
            { square = f.cell:getGridSquare(x - 3, y, 0), danger = 0, nearestThreatSq = 16 },
        },
        squadPlan = options.mode and { mode = options.mode },
    }
    if options.rear then
        local other = f.zombie(x + math.floor(options.rear), y, {})
        other.id = name .. "-second-target"
        function other:getX() return actor:getX() + options.rear end
        snapshot.threats[#snapshot.threats + 1] = { actor = other, visible = true, posture = "upright" }
    end
    if options.friend then
        local friend = f.actor(name .. "-friend", x, y, {})
        friend.worldX, friend.worldY = actor:getX() + 0.4, actor:getY()
        function friend:isOnFloor() return options.friend == "floor" end
        snapshot.allies[1] = { actor = friend, health = 100 }
    end
    local commands = {
        order = options.order or "stay", recruited = true,
        combatDoctrine = options.doctrine or "weapons_free", holdFire = options.holdFire == true,
    }
    return actor, target, victim, snapshot, commands
end

local function guardState(scenario, actor)
    if not scenario then return nil end
    local postKind = scenario == "door_hold" or scenario == "door_realign"
    local state = {
        position = { x = x, y = y, z = 0 }, rank = 1, serial = 12,
        post = { x = x, y = y, z = 0, dx = 1, dy = 0,
            kind = postKind and "door" or scenario == "stairs" and "stairs" or "ground" },
        auto = scenario == "auto_pending",
        withdrawn = scenario == "withdrawn",
    }
    if scenario == "auto_pending" then actor.worldY = actor:getY() + 1 end
    if scenario == "door_realign" then actor.worldY = actor:getY() + 0.4 end
    if scenario == "stairs" then state.inset = true end
    return state
end

local function executeCase(f, emit, kind, name, options)
    local SC = LivingFellows
    local Combat, U, nav = SC.Combat, SC.GameplayUtil, SC.Navigation
    local key = kind .. "/" .. name
    local actor, target, victim, snapshot, commands = arrange(f, "execute-" .. key, options)
    local ranged = kind == "shoot" or kind == "reload" or kind == "unjam"
    local weapon = makeWeapon(f, actor, ranged and "ranged" or "melee", options.holstered)
    local state = {
        forwardRetreatTarget = victim, forwardRetreatUntil = 0,
        attackAnchor = { target = victim, expires = 1010 },
        shoveFollowUp = { target = victim, expires = 1020 },
        finisherRolls = { [victim] = { choice = "stomp" } },
    }
    if not options.freshAnchor then state.stompAnchor = { target = victim, expires = 1030 } end
    state.guardPost = guardState(options.guard, actor)
    local action = {
        kind = kind, score = 79,
        moveX = options.vectorless ~= true and (kind == "kite" and 0 or kind == "approach" and 1 or -1) or nil,
        moveY = options.vectorless ~= true and (kind == "kite" and 1 or 0) or nil,
        drawSpacing = options.drawSpacing, floorAttack = options.floorAttack,
        anticipatorySwing = options.anticipatorySwing, closingWait = options.closingWait,
        kiteRun = options.kiteRun, recoveryReason = options.recoveryReason,
        stairStepBack = options.stairStepBack, requiresRoute = options.forceRoute,
        vectorReason = options.forceRoute and "barrier:fence",
        routeSquare = options.forceRoute and f.cell:getGridSquare(x + 1, y, 0),
    }
    local calls = {}
    local function record(call, mode, detail, extra)
        calls[#calls + 1] = { call = call, mode = mode, detail = copy(detail, snapshot), extra = extra }
    end
    local originalMove, stop, request = U.move, U.stop, nav.request
    local equip, native = Combat.startWeaponEquip, SC.NativeActions
    U.move = function(_, mode, intent)
        record("move", mode, intent)
        return not options.reject, options.reject or "fixture_accepted"
    end
    U.stop = function()
        record("stop")
        return not options.rejectStop
    end
    nav.request = function(_, destination, mode, intent)
        record("route", mode, intent, copy(destination))
        return not options.reject, options.reject or "fixture_routed"
    end
    Combat.startWeaponEquip = function(_, item, intent)
        record("equip", nil, intent, item:getFullType())
        return not options.reject, options.reject or "fixture_equipped"
    end
    SC.NativeActions = setmetatable({
        holdCombatPosition = function()
            record("hold")
            return not options.rejectStop
        end,
    }, { __index = native })
    function actor:setCompanionAimTarget(aim)
        record("aim", nil, aim)
        return true
    end
    local startingState = copy(state)
    local accepted, reason = Combat._executeForTests(actor, nil, snapshot, target, weapon, action, commands, state)
    U.move, U.stop, nav.request = originalMove, stop, request
    Combat.startWeaponEquip, SC.NativeActions = equip, native
    local context = state.retreatExecutionContext
    if context then
        for field in pairs(context) do error("retreat execution retained " .. field) end
    end
    local finalState = copy(state)
    finalState.retreatExecutionContext = nil
    emit("execute", key, {
        accepted = accepted, reason = reason, native = calls,
        state = delta(startingState, finalState),
    })
    return accepted, reason, calls
end

local function exerciseExecute(f, emit)
    local common = {
        { "accepted", {} },
        { "native_rejected", { reject = "fixture_refused" } },
        { "target_gone", { target = "gone" } },
        { "target_dead", { target = "dead" } },
        { "target_missing", { target = "missing" } },
        { "other_floor", { z = 1 } },
        { "holstered", { distance = 3, holstered = true } },
        { "draw_spacing", { distance = 3, holstered = true, drawSpacing = true } },
    }
    local active = {}
    for _, kind in ipairs(kinds) do
        for _, scenario in ipairs(common) do
            local options = LivingFellows.GameplayUtil.copyShallow(scenario[2])
            options.grounded = kind == "stomp"
            local accepted, _, calls = executeCase(f, emit, kind, scenario[1], options)
            if scenario[1] == "accepted" then active[kind] = accepted and #calls > 0 end
        end
    end
    for _, kind in ipairs(kinds) do
        assert(active[kind], "execute baseline never reached a native boundary for " .. kind)
    end
    local lanes = {
        { "shoot", false, "standing" }, { "melee", false, "standing" },
        { "shove", false, "standing" }, { "stomp", true, "floor" },
        { "melee", true, "floor" },
    }
    for _, lane in ipairs(lanes) do
        local kind, grounded, posture = lane[1], lane[2], lane[3]
        local options = { grounded = grounded, floorAttack = grounded and kind == "melee", friend = posture }
        local accepted, reason = executeCase(f, emit, kind, "friendly_" .. posture, options)
        assert(not accepted and reason == "friendly_in_attack_lane", "lane fixture failed to block " .. kind .. "/" .. posture)
        if grounded then
            options.friend = "standing"
            local standingAccepted = executeCase(f, emit, kind, "friendly_standing_by_floor", options)
            assert(standingAccepted, "standing friend incorrectly blocked floor lane for " .. kind)
        end
    end
    for _, kind in ipairs({ "approach", "backstep", "kite" }) do
        for _, guard in ipairs({ "auto_pending", "door_hold", "door_realign", "stairs", "withdrawn" }) do
            executeCase(f, emit, kind, guard, { guard = guard })
        end
        executeCase(f, emit, kind, "auto_pending_far", { guard = "auto_pending", distance = 4 })
        executeCase(f, emit, kind, "stairs_override", { guard = "stairs", stairStepBack = true })
    end
    local variants = {
        { "approach", "routed", { forceRoute = true } },
        { "approach", "route_refused", { forceRoute = true, reject = "fixture_refused" } },
        { "approach", "dynamic_vector", { vectorless = true } },
        { "melee", "draw_refused", { holstered = true, reject = "fixture_refused" } },
        { "melee", "native_recovery", { reject = "native_melee_recovery" } },
        { "melee", "native_turn", { reject = "native_body_turning" } },
        { "melee", "native_turn_stop_refused", { reject = "native_body_turning", rejectStop = true } },
        { "melee", "anticipatory", { anticipatorySwing = true } },
        { "melee", "floor_accepted", { grounded = true, floorAttack = true } },
        { "melee", "floor_invalid", { floorAttack = true } },
        { "hold_range", "recovery", { recoveryReason = "native_attack_active" } },
        { "hold_range", "closing_wait", { closingWait = true, distance = 3 } },
        { "hold_range", "closing_backpedal", { closingWait = true, distance = 1.3, closing = 1 } },
        { "stomp", "new_anchor", { grounded = true, freshAnchor = true } },
        { "stomp", "standing_target", {} },
        { "stomp", "unsafe_floor", { grounded = true, rear = 0.95, contacts = 2 } },
        { "backstep", "kite_run", { kiteRun = true } },
        { "retreat", "corner", { noExit = true } },
        { "escape", "corner", { noExit = true } },
    }
    for _, scenario in ipairs(variants) do
        executeCase(f, emit, scenario[1], scenario[2], scenario[3])
    end
end

local function offerCase(f, emit, name, options, seen)
    local SC = LivingFellows
    local Combat, U = SC.Combat, SC.GameplayUtil
    local actor, target, _, snapshot, commands = arrange(f, "offer-" .. name, options)
    local weapon = makeWeapon(f, actor, options.weapon or "melee", options.holstered)
    local readiness = Combat.readiness(actor, snapshot, weapon, commands)
    local sort, barrier, kiting, native = U.sortByScoreDescending, SC.Topology.strikeBarrier,
        SC.MeleeKiting.context, SC.NativeActions
    local input, proofs
    U.sortByScoreDescending = function(actions)
        input = copy(actions)
        return sort(actions)
    end
    if options.barrier then
        SC.Topology.strikeBarrier = function()
            return true, options.barrier
        end
    end
    if options.recovery then
        SC.NativeActions = setmetatable({
            combatReadiness = function() return false, options.recovery end,
        }, { __index = native })
    end
    local memo = options.memo and {} or nil
    SC.MeleeKiting.context = function(...)
        proofs = (proofs or 0) + 1
        return kiting(...)
    end
    local function score()
        input, proofs = nil, 0
        return Combat._actionUtilitiesForTests(actor, nil, snapshot, target, weapon,
            actor:getInventory(), commands, readiness, memo)
    end
    local function record(caseName)
        local actions, distance = score()
        for _, action in ipairs(actions) do seen[action.kind] = true end
        emit("offers", caseName, {
            distance = distance, order = copy(actions), appendOrder = input, kitingProofs = proofs,
        })
    end
    record(name)
    if memo then
        assert(proofs == 1, "kiting memo fixture missed the first proof")
        record(name .. "_hit")
        assert(proofs == 0, "kiting memo fixture missed the cached proof")
    end
    U.sortByScoreDescending, SC.Topology.strikeBarrier = sort, barrier
    SC.MeleeKiting.context, SC.NativeActions = kiting, native
end

local function exerciseOffers(f, emit)
    local seen = {}
    for _, order in ipairs({ "follow", "regroup", "stay" }) do
        for _, doctrine in ipairs({ "close_defense", "ranged_support", "stealth", "weapons_free" }) do
            for _, choice in ipairs({ "unarmed", "melee", "ranged", "jammed", "empty" }) do
                offerCase(f, emit, order .. "/" .. doctrine .. "/" .. choice,
                    { order = order, doctrine = doctrine, weapon = choice, distance = 1.1 }, seen)
            end
        end
    end
    local cases = {
        { "ranged_hold_fire", { weapon = "ranged", holdFire = true, distance = 2.8 } },
        { "ranged_far", { weapon = "ranged", distance = 5 } },
        { "ranged_hidden", { weapon = "ranged", visible = false, distance = 5 } },
        { "high_pressure", { contacts = 4, rear = 1.85, pressure = 7, distance = 2.8 } },
        { "tired_low_endurance", { endurance = 0.1, distance = 2.8, contacts = 2 } },
        { "rested_high_endurance", { endurance = 1, distance = 2.8, contacts = 2 } },
        { "unarmed_crowded_contact", { weapon = "unarmed", contacts = 3, distance = 0.6, attacking = true } },
        { "unarmed_crowded_escape", { weapon = "unarmed", contacts = 3, distance = 2.1 } },
        { "unarmed_isolated_approach", { weapon = "unarmed", distance = 2.1 } },
        { "unarmed_grounded", { weapon = "unarmed", grounded = true, distance = 0.7 } },
        { "armed_grounded", { grounded = true, distance = 0.7 } },
        { "armed_grounded_blocked", { grounded = true, distance = 0.7, barrier = "fence" } },
        { "armed_grounded_unsafe", { grounded = true, distance = 0.7, rear = 0.8, contacts = 2 } },
        { "holstered_contact", { holstered = true, distance = 1.0 } },
        { "holstered_distance", { holstered = true, distance = 2.4 } },
        { "unarmed_follow_safe_barrier", { weapon = "unarmed", order = "follow", safeBarrier = true, barrier = "fence" } },
        { "ranged_regroup_safe_barrier", { weapon = "ranged", order = "regroup", safeBarrier = true, barrier = "fence" } },
        { "armed_follow_safe_barrier", { order = "follow", safeBarrier = true, barrier = "fence" } },
        { "armed_stay_safe_barrier", { safeBarrier = true, barrier = "fence" } },
        { "ranged_stay_safe_barrier", { weapon = "ranged", safeBarrier = true, barrier = "fence" } },
        { "native_melee_recovery", { recovery = "native_melee_recovery", distance = 0.9 } },
        { "native_ranged_recoil", { recovery = "native_recoil_recovery", weapon = "ranged", distance = 0.9 } },
        { "native_floor_recoil", { recovery = "native_recoil_recovery", weapon = "unarmed", grounded = true, distance = 0.7 } },
        { "kiting_no_memo", { weapon = "knife", closing = 1, distance = 1.45, rear = 3, contacts = 3, pressure = 5 } },
        { "kiting_memo", { weapon = "knife", closing = 1, distance = 1.45, rear = 3, contacts = 3, pressure = 5, memo = true } },
        { "kiting_anticipatory", { weapon = "knife", closing = 1, distance = 1.07, rear = 3, contacts = 3, pressure = 5 } },
    }
    for _, mode in ipairs({ "engage", "give_ground", "disengage" }) do
        offerCase(f, emit, "squad_" .. mode, { mode = mode, distance = 2.8, contacts = 2 }, seen)
    end
    for _, scenario in ipairs(cases) do offerCase(f, emit, scenario[1], scenario[2], seen) end
    for _, kind in ipairs(kinds) do
        assert(seen[kind], "offers matrix never produced " .. kind)
    end
end

function Matrix.executeOffers(f, emit)
    local nav = LivingFellows.Navigation
    local saveCell, open, vector = getCell, nav.openSegment, nav.combatVector
    getCell = function() return f.cell end
    for column = x - 5, x + 6 do
        for row = y - 4, y + 4 do
            f.makeSquare(column, row, 0)
            f.makeSquare(column, row, 1)
        end
    end
    nav.openSegment = function() return true end
    nav.combatVector = function(_, _, kind)
        if kind == "approach" then return 1, 0, false, "fixture_clear" end
        if kind == "kite" then return 0, 1, true, "fixture_clear" end
        return -1, 0, false, "fixture_clear"
    end
    exerciseExecute(f, emit)
    exerciseOffers(f, emit)
    getCell, nav.openSegment, nav.combatVector = saveCell, open, vector
end
