-- SPDX-License-Identifier: MIT
local SC, matrix = LivingFellows, assert(SC_COMBAT_ACTION_MATRIX)
local Combat, U = SC.Combat, SC.GameplayUtil

local function scene(f, name, spec)
    local actor = f.actor("fighter-" .. name, 8, 8, { forwardX = 1, forwardY = 0 })
    local enemy = f.zombie(9, 8, { onFloor = spec.floor })
    enemy.id = "target"
    enemy.onFloor = spec.floor == true
    f.registry[actor.id] = actor
    local item
    if spec.weapon ~= false then
        item = spec.firearm
            and f.item("Base.Pistol", "Weapon", { ranged = true, ammo = 5, maxAmmo = 15, range = 8 })
            or f.item("Base.Crowbar", "Weapon", { range = 1.5 })
        actor.inventory:AddItem(item)
        if not spec.undrawn then actor:setPrimaryHandItem(item) end
    end
    local orders = SC.Commands.peek(actor)
    orders.order, orders.combatDoctrine = spec.order or "stay", spec.doctrine or "weapons_free"
    orders.holdFire = spec.holdFire == true
    local gap = spec.gap or 1
    if gap ~= 1 then
        function enemy:getX() return actor:getX() + gap end
        enemy.square = f.cell:getGridSquare(math.floor(enemy:getX()), 8, 0)
    end
    local target = { actor = enemy, visible = true, attacking = spec.attacking,
        x = enemy:getX(), y = enemy:getY(), z = 0, distanceSq = gap * gap,
        bearing = "front", posture = spec.floor and "prone" or "upright", score = 100 }
    local snapshot = { threats = spec.empty and {} or { target }, allies = {},
        escapeSquares = {{ square = f.cell:getGridSquare(6, 8, 0), score = 10, danger = 0 }},
        pressure = 0 }
    for index = 1, spec.extra or 0 do
        local body = f.zombie(8, 8 + index, {})
        body.id = "extra-" .. index
        snapshot.threats[#snapshot.threats + 1] = { actor = body, visible = true,
            x = body:getX(), y = body:getY(), z = 0, distanceSq = index * index, bearing = "front" }
    end
    if spec.overrun then
        snapshot.immediateCount, snapshot.closeImmediateCount, snapshot.closeThreatCount = 4, 4, 4
        snapshot.reachableImmediateCount, snapshot.reachableCloseCount, snapshot.reachableThreatSectors = 4, 4, 2
    end
    if spec.friend then
        local ally = f.actor("friend", 9, 8, {})
        ally.worldX = actor:getX() + gap / 2
        snapshot.allies = {{ actor = ally, health = 100 }}
        f.registry[ally.id] = ally
    end
    return actor, target, snapshot, item
end

local function observeUpdate(f, emit, name, spec)
    local actor, target, snapshot, item = scene(f, name, spec)
    local runtime = { snapshot = snapshot }
    f.clock = 240000
    -- Initialize the real controller state before assigning earlier-pulse evidence.
    if spec.firearmWarmed then
        local aimed, why = Combat.update(actor, nil, runtime)
        assert(aimed and why == "aiming", "firearm warm-up did not hold aim")
        f.clock = f.clock + Combat.peek(actor).aimRequiredMs + 1
    end
    if spec.seed then
        Combat.update(actor, nil, { snapshot = {} })
        spec.seed(Combat.peek(actor), target.actor, f.clock)
    end
    local previousMove, previousStop, previousNative = U.move, U.stop, SC.NativeActions
    local previousDowned, previousStairs = SC.Medical.isDowned, SC.StairCombat.resetGoal
    local previousEquip = Combat.startWeaponEquip
    local previousRescue = Combat.friendRescue
    local previousHelp = Combat.executeFriendRescue
    local previousPost, previousObserve, previousGuardRelease =
        SC.GuardPost.forActor, SC.GuardPost.observe, SC.GuardPost.release
    local previousExpedition, previousScout = SC.Expedition, Combat.canContinueScoutReturn
    local trace = { steps = {} }
    if spec.inject then
        trace.offer = function()
            local offer = { kind = spec.inject, score = 100, minimumDistance = 1.1 }
            for key, value in pairs(spec.flags or {}) do offer[key] = value end
            return offer
        end
    end
    matrix.trace = trace
    local types = SC.CombatActionTypes
    local lookup, reads = types.of, 0
    if spec.reuseRow then
        types.of = function(action)
            if trace.picked and action == trace.picked then reads = reads + 1 end
            return lookup(action)
        end
    end
    U.move = function(who, mode, intent)
        matrix.observe("move", { mode = mode, action = intent.action,
            target = intent.target, floorAttack = intent.floorAttack, dx = intent.dx, dy = intent.dy })
        if spec.refuse and intent.action == "attack_melee" then return false, spec.refuse end
        return previousMove(who, mode, intent)
    end
    U.stop = function(who)
        matrix.observe("stop")
        return previousStop(who)
    end
    function actor:setCompanionAimTarget(who) matrix.observe("aim", who or false) end
    if spec.draw then
        Combat.startWeaponEquip = function(_, selected, options)
            assert(selected == item, "drawing a different weapon from the case loadout")
            matrix.observe("equip", options.nextAction)
            return true, "weapon_equip_started"
        end
    end
    if spec.down then SC.Medical.isDowned = function() return true end end
    if spec.vehicle then actor.vehicle = {} end
    if spec.withdrawn then
        SC.GuardPost.forActor = function() return { withdrawn = true } end
        SC.GuardPost.observe = function() end
        SC.GuardPost.release = function()
            matrix.observe("guard_release")
            return true
        end
    end
    if spec.stair then
        SC.StairCombat.resetGoal = function() return f.cell:getGridSquare(7, 8, 0) end
    end
    if spec.nativeLease then
        function actor:isAttackStarted() return true end
    end
    if spec.scout then
        SC.Expedition = { scoutReturnWaypointFor = function() return f.cell:getGridSquare(6, 8, 0) end }
        Combat.canContinueScoutReturn = function() return true end
    end
    if spec.rescue then
        Combat.friendRescue = function() return { zombie = target.actor } end
        Combat.executeFriendRescue = function()
            matrix.observe("friend_rescue")
            return true, "friend_rescue_strike"
        end
    end
    if spec.postSwing then
        SC.NativeActions = {}
        SC.NativeActions.pollCombatEvents = function()
            return true, "resolved", { anticipatorySwing = true,
                action = "attack_melee", target = target.actor, result = "landed" }
        end
        SC.NativeActions.combatReadiness = function() return true end
    end
    local subject = actor
    if spec.invalid then subject = false end
    local accepted, reason = Combat.update(subject, nil, runtime)
    matrix.trace = nil
    types.of = lookup
    assert(not spec.reuseRow or reads == 1, "resolved unchanged ranged offer more than once")
    U.move, U.stop = previousMove, previousStop
    SC.NativeActions = previousNative
    SC.Medical.isDowned, SC.StairCombat.resetGoal = previousDowned, previousStairs
    Combat.startWeaponEquip = previousEquip
    Combat.friendRescue, Combat.executeFriendRescue = previousRescue, previousHelp
    SC.Expedition, Combat.canContinueScoutReturn = previousExpedition, previousScout
    SC.GuardPost.forActor, SC.GuardPost.observe, SC.GuardPost.release =
        previousPost, previousObserve, previousGuardRelease

    local state = Combat.peek(actor) or {}
    if spec.reason then assert(reason == spec.reason, name .. " reached " .. tostring(reason)) end
    if spec.runtimeAction then
        assert(runtime.combatAction == spec.runtimeAction,
            name .. " emitted " .. tostring(runtime.combatAction))
    end
    local observation = {
        stage = spec.stage, accepted = accepted, reason = reason, steps = trace.steps,
        action = runtime.combatAction, runtimeRole = runtime.combatRole, target = runtime.combatTarget,
        rejected = runtime.combatRejectedReason, stateAction = state.lastAction, active = state.active,
        actionAt = state.lastActionAt, targetCommitUntil = state.targetCommitUntil,
        spacing = state.lastSpacingAction, spacingAt = state.lastSpacingAt,
        attackAnchor = state.attackAnchor, stompAnchor = state.stompAnchor,
        retreating = state.retreating, retreatUntil = state.retreatUntil,
        retreatGoal = state.retreatGoalKey, forwardRetreat = state.forwardRetreatUntil,
        shoveFollowUp = state.shoveFollowUp, postSwingBackstep = state.postSwingBackstepUntil,
        lastOffense = state.lastAcceptedOffenseAt, lastOffensiveTarget = state.lastOffensiveTarget,
        engagementActions = state.engagementActionCount, kiteWait = state.kiteWait,
        kiteBurst = state.kiteBurst, kiteRunCooldown = state.kiteRunCooldown,
        kiteControl = state.kiteControlUntil,
    }
    emit("update", name, observation)
    Combat.reset(actor)
    f.registry[actor.id], f.registry.friend = nil, nil
end

local function doctrineScores(f, emit)
    local pair = assert(SC_TEST_CAPTURED_LOCALS.SCCombat.selectViablePair)
    for _, entry in ipairs({
        { "weapons_free", "shoot" }, { "weapons_free", "melee" },
        { "weapons_free", "shove" }, { "weapons_free", "stomp" },
        { "stealth", "retreat" }, { "stealth", "escape" },
    }) do
        local doctrine, kind = entry[1], entry[2]
        local name = doctrine .. "-" .. kind
        local actor, target, snapshot = scene(f, name, { firearm = kind == "shoot", floor = kind == "stomp" })
        local commands = SC.Commands.peek(actor)
        commands.combatDoctrine = doctrine
        matrix.trace = { steps = {}, offer = function() return { kind = kind, score = 100 } end }
        local selected = pair(actor, nil, snapshot, { target }, commands,
            {}, f.clock, "best", target, {})
        matrix.trace = nil
        assert(selected and selected.action.kind == kind, "unreached doctrine probe " .. name)
        emit("doctrine", name, { kind = kind, input = 100, output = selected.action.score,
            score = selected.score, delta = selected.action.score - 100 })
        Combat.reset(actor)
        f.registry[actor.id] = nil
    end
end

function matrix.updateStages(f, emit)
    local oldCell, clock = getCell, f.clock
    getCell = function() return f.cell end
    for _, case in ipairs({
        { "invalid_actor", { invalid = true, stage = "validation", reason = "invalid_actor" } },
        { "native_lease", { nativeLease = true, stage = "swing_lease", reason = "attack_in_progress" } },
        { "no_threat", { empty = true, stage = "no_threat", reason = "no_threat" } },
        { "scout_return", { scout = true, stage = "scout_return", reason = "scout_return_clear" } },
        { "downed", { down = true, stage = "downed", reason = "downed" } },
        { "seated", { vehicle = true, weapon = false, stage = "seated", reason = "vehicle_no_firearm" } },
        { "no_credible", { doctrine = "stealth", gap = 6, stage = "doctrine", reason = "no_credible_target" } },
        { "friend_rescue", { rescue = true, stage = "friend_rescue", reason = "friend_rescue_strike" } },
        { "guard_withdrawal", { withdrawn = true, stage = "guard_withdrawal",
            runtimeAction = "guard_choke_withdrawal" } },
        { "overrun", { overrun = true, extra = 3, stage = "overrun", reason = "overrun_retreat" } },
        { "stair_reset", { stair = true, stage = "stair_reset", runtimeAction = "stair_landing_reset" } },
        { "post_swing", { postSwing = true, stage = "post_swing_backstep", reason = "post_swing_backstep" } },
        { "native_melee", { stage = "selection" } },
        { "native_firearm", { firearm = true, gap = 5, stage = "aiming", reason = "aiming", reuseRow = true } },
        { "prepared_shot", { firearm = true, firearmWarmed = true, gap = 5,
            stage = "execute", reason = "shoot" } },
        { "shove_follow_up", { floor = true, weapon = false, stage = "shove_follow_up",
            reason = "waiting_for_shove_result", seed = function(state, target, now)
                state.shoveFollowUp = { target = target, startedAt = now, expires = now + 3500 }
            end } },
        { "melee", { inject = "melee", stage = "execute" } },
        { "anticipatory_melee", { inject = "melee", flags = { anticipatorySwing = true }, stage = "execute", reason = "anticipatory_melee" } },
        { "native_refuses", { inject = "melee", refuse = "test_native_refusal", stage = "execute" } },
        { "native_turn_wait", { inject = "melee", refuse = "native_body_turning", stage = "execute" } },
        { "native_recovery_wait", { inject = "melee", refuse = "native_melee_recovery", stage = "execute" } },
        { "draw_first", { inject = "melee", undrawn = true, draw = true, gap = 2, stage = "execute", reason = "equip" } },
        { "shove", { inject = "shove", weapon = false, stage = "execute" } },
        { "stomp", { inject = "stomp", floor = true, weapon = false, stage = "execute" } },
        { "local_kite_wait", { inject = "hold_range", flags = { localKite = true }, stage = "execute" } },
        { "kite_burst", { inject = "backstep", flags = { kiteRun = true, kiteControl = true,
            moveX = -1, moveY = 0 }, stage = "execute" } },
        { "retreat", { inject = "retreat", stage = "execute" } },
        { "escape", { inject = "escape", stage = "execute" } },
        { "attack_anchor", { inject = "approach", stage = "selection", seed = function(state, target, now)
            state.attackAnchor = { target = target, x = target:getX(), y = target:getY(), expires = now + 200 }
        end } },
        { "make_room", { inject = "approach", stage = "selection", seed = function(state, target, now)
            state.makeRoom = { target = target, untilAt = now + 200 }
        end } },
        { "friend_lane", { inject = "melee", friend = true, stage = "selection" } },
    }) do
        observeUpdate(f, emit, case[1], case[2])
    end
    doctrineScores(f, emit)
    getCell, f.clock = oldCell, clock
end

function matrix.outsideReaders(f, emit)
    local oldCell, oldOpen = getCell, SC.Navigation.openSegment
    local beforeMove = U.move
    getCell = function() return f.cell end
    SC.Navigation.openSegment = function() return true end
    local actor, target, snapshot = scene(f, "outside-readers", {})
    local post = { position = { x = 8, y = 8, z = 0 } }
    local received
    U.move = function(_, _, intent) received = intent.action; return true end
    for _, kind in ipairs({ "approach", "backstep", "kite", "hold_range" }) do
        received = nil
        local ok, reason = SC.GuardPost.combatStep(actor, post, snapshot, target,
            { kind = kind, moveX = 0, moveY = -1 })
        emit("outside", "guard-" .. kind, { accepted = ok, reason = reason, action = received })
        for _, flag in ipairs({ "plain", "local", "recovery" }) do
            local state = { kiteWait = { target = target.actor, at = 100, distance = 5 } }
            SC.MeleeKiting.accept(actor, target.actor, { kind = kind, localKite = flag ~= "plain",
                recoveryReason = flag == "recovery" and "combat_recovery_wait" or nil }, state, 200)
            emit("outside", "kiting-" .. kind .. "-" .. flag,
                { kiteWait = state.kiteWait or false })
        end
    end
    f.registry[actor.id] = nil
    U.move, SC.Navigation.openSegment, getCell = beforeMove, oldOpen, oldCell
end
