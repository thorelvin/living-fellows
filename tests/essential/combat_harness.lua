-- SPDX-License-Identifier: MIT
-- Real target selection, strike geometry and one owner per native damage episode.
local SC, f = LivingFellows, LivingFellows.TestFixture
local check = f.check
local part = f.bodyPart({})
local parts = { part }
function parts:size() return #self end
function parts:get(index) return self[index + 1] end
local fighter = f.actor("essential-fighter", 0, 0, { body = f.bodyDamage(100, parts) })
f.registry[fighter.id] = fighter
local player, playerHealth = f.player, f.player.body.health
local attacker = f.zombie(1, 0, {})
local accepted = SC.ZombieTargeting.consider(attacker, fighter)
check(accepted and attacker.target == fighter and attacker.spottedCalls == 1,
    "visible companions enter native zombie targeting")
local nativeWalker = f.zombie(6, 0, {})
nativeWalker.target = fighter
for step=1,4 do SC.ZombieTargeting.scan(fighter, f.clock+2000+step*1000, {nativeWalker}) end
check(not nativeWalker.pathToCharacterCalls,
    "periodic companion detection leaves a stalled zombie's route to native AI")
SC.ZombieTargeting.reset(fighter)
attacker.target = player
SC.ZombieTargeting.scan(fighter, f.clock + 2000, { attacker })
check(attacker.target == player, "targeting preserves a live alternate player target")

local from, to = fighter.square, attacker.square
local door = { open = false }
function door:IsOpen() return self.open end
function door:isLocked() return false end
function from:isDoorTo(other) return other == to end
function to:isDoorTo(other) return other == from end
function to:getDoor(north) if north == false then return door end end
local blocked = SC.Topology.strikeBarrier(fighter, attacker, "melee", nil, {})
check(blocked, "a closed door owns the physical strike barrier")
door.open = true
check(not SC.Topology.strikeBarrier(fighter, attacker, "melee", nil, {}),
    "opening that exact door admits an unobstructed strike")

SC.ZombieAttack.reset()
local closing = f.zombie(1, 0, {})
closing.target = fighter
SC.ZombieAttack.resolve(fighter, f.clock+10000, {closing})
SC.ZombieAttack.resolve(fighter, f.clock+11000, {closing})
check(not closing.pathToCharacterCalls,
    "close attack visibility support does not issue zombie movement requests")

SC.ZombieAttack.reset()
attacker.target = fighter
attacker:beginAttackEpisode()
SC.ZombieAttack.resolve(fighter, f.clock, { attacker })
attacker:swingOutcome("success")
attacker:reportVictimProcessed(true)
local _, _, native = SC.ZombieAttack.resolve(fighter, f.clock, { attacker })
check(native.applied == 0 and native.receipts.native_injury == 1 and part.health == 100,
    "a native injury receipt prevents a second Lua wound")

local priorRandom = ZombRand
ZombRand = function(maximum) return maximum == 1000 and 300 or 0 end
attacker:beginAttackEpisode()
SC.ZombieAttack.resolve(fighter, f.clock + 500, { attacker })
attacker:swingOutcome("success")
attacker:finishBiteClip()
local _, _, fallback = SC.ZombieAttack.resolve(fighter, f.clock + 500, { attacker })
local healthAfter = part.health
local _, _, repeated = SC.ZombieAttack.resolve(fighter, f.clock + 550, { attacker })
ZombRand = priorRandom
check(fallback.applied == 1 and part.isScratched and not part.infectionRollReachable
        and healthAfter < 100 and repeated.applied == 0 and part.health == healthAfter,
    "an unprocessed completed episode wounds once and preserves the scratch infection policy"
        .. " applied=" .. tostring(fallback.applied)
        .. " landed=" .. tostring(fallback.landed)
        .. " omittedReceipt=" .. tostring(fallback.receipts.processing_omitted)
        .. " nativeReceipt=" .. tostring(fallback.receipts.native_injury)
        .. " health=" .. tostring(healthAfter) .. "/" .. tostring(part.health)
        .. " scratch=" .. tostring(part.isScratched)
        .. " infectionRoll=" .. tostring(part.infectionRollReachable)
        .. " repeated=" .. tostring(repeated.applied)
        .. " repeatedReceipt=" .. tostring(repeated.receipts.processing_omitted))
check(player.body.health == playerHealth and not player.lastIntent,
    "companion damage resolution leaves the local player untouched")

-- Optimizer detection is diagnostic and does not patch native attacks.
local originalBridge, originalDiagnostics = SCBridge, SC.Diagnostics
local statusReads, diagnosticCalls = 0, 0
local nativeState = "absent"
SCBridge = {
    configurePZOptimizerAdapter = function() error("obsolete optimizer must not be configured") end,
    getPZOptimizerAdapterState = function()
        statusReads = statusReads + 1
        return nativeState
    end,
    getPZOptimizerAdapterReason = function() return "test " .. nativeState end,
}
SC.Diagnostics = { report = function() diagnosticCalls = diagnosticCalls + 1 end }
SC.PZOptimizerAdapter.initialize()
check(SC.PZOptimizerAdapter.status().state == "absent", "an absent optimizer is reported")
nativeState = "unsupported"
SC.PZOptimizerAdapter.initialize()
local observed = SC.PZOptimizerAdapter.status()
check(observed.state == "unsupported" and observed.reason == "test unsupported",
    "Support reports the detected optimizer without enabling obsolete advice")
check(statusReads == 2, "reading Support does not rescan optimizer resources")
SC.PZOptimizerAdapter.initialize()
check(diagnosticCalls == 1, "unsupported optimizer produces one readable diagnostic")
local originalPcall, invalidNativeCalls = pcall, 0
pcall = function(fn, ...)
    local okay, a, b = originalPcall(fn, ...)
    if not okay then invalidNativeCalls = invalidNativeCalls + 1 end
    return okay, a, b
end
for _,bridge in ipairs({false,{}}) do
    SCBridge = bridge or nil
    check(SC.PZOptimizerAdapter.reset() and SC.PZOptimizerAdapter.status().state == "absent",
        "main-menu reset tolerates an unexposed native bridge")
    SC.PZOptimizerAdapter.initialize()
    check(SC.PZOptimizerAdapter.status().state == "unavailable",
        "an unexposed bridge cannot determine optimizer presence")
end
pcall = originalPcall
check(invalidNativeCalls == 0, "no caught nil or missing-API invocation can produce a game Lua exception")
SCBridge, SC.Diagnostics = originalBridge, originalDiagnostics

-- A remembered route must not bypass another retreating companion's booking.
-- A positive route reply also needs physical progress before it counts as escape.
do
    local U, navigation = SC.GameplayUtil, SC.Navigation
    local request, remembered = navigation.request, navigation.retreatTarget
    local a, b = f.actor("retreat-route-a", 30, 30, {}), f.actor("retreat-route-b", 30, 31, {})
    local first, second = f.cell:getGridSquare(28, 30, 0), f.cell:getGridSquare(28, 31, 0)
    local goalByActor = {}
    navigation.retreatTarget = function() return first, { danger = 0 } end
    local routeRequests = 0
    navigation.request = function(who, goal)
        goalByActor[who] = goal; routeRequests = routeRequests + 1; return true, "path_pending"
    end
    local scene = { escapeSquares = { {square=first,score=10}, {square=second,score=8} } }
    local commands = { recruited=true, order="guard" }
    -- These exits are two metres off on open ground; keep this booking check
    -- on the native route path.
    local routeConfig = U.config
    U.config = function(key)
        if key == "combatDirectRetreatDistance" then return 0 end
        return routeConfig(key)
    end
    check(SC.Combat._executeRetreatForTests(a, nil, scene, nil, true,
        {cohortKey="retreat-native-goals"}, commands), "the first native retreat is admitted")
    check(SC.Combat._executeRetreatForTests(b, nil, scene, nil, true,
        {cohortKey="retreat-native-goals"}, commands) and goalByActor[a] ~= goalByActor[b],
        "remembered routes preserve distinct native retreat destinations")
    U.config = routeConfig
    -- With the direct step on, the same two walk straight to the same two
    -- distinct exits without a route search.
    goalByActor, routeRequests = {}, 0
    LosUtil.openGround(29, 33, 4)
    local directA, directB = f.actor("retreat-direct-a", 30, 33, {}), f.actor("retreat-direct-b", 30, 34, {})
    local exitA, exitB = f.cell:getGridSquare(28, 33, 0), f.cell:getGridSquare(28, 34, 0)
    local directScene = { escapeSquares = { {square=exitA,score=10}, {square=exitB,score=8} }, threats = {} }
    navigation.retreatTarget = function() return nil end
    local stateA, stateB = {cohortKey="retreat-direct-goals"}, {cohortKey="retreat-direct-goals"}
    local okA, whyA = SC.Combat._executeRetreatForTests(directA, nil, directScene, nil, true,
        stateA, commands)
    local okB, whyB = SC.Combat._executeRetreatForTests(directB, nil, directScene, nil, true,
        stateB, commands)
    check(okA and whyA == "direct_retreat" and directA.lastIntent and directA.lastIntent.action == "combat_retreat"
        and (directA.lastIntent.dx or 0) < -1 and routeRequests == 0,
        "DR01 a near open exit is walked to directly, without a route search: " .. tostring(whyA))
    check(okB and whyB == "direct_retreat" and stateA.retreatGoalKey ~= nil
        and stateA.retreatGoalKey ~= stateB.retreatGoalKey,
        "DR02 two direct retreats still take distinct exits: " .. tostring(whyB))
    SC.Combat.reset(directA); SC.Combat.reset(directB)
    local inTheWay = f.zombie(29, 33, {})
    directScene.threats = { {actor=inTheWay} }
    local okC, whyC = SC.Combat._executeRetreatForTests(directA, nil, directScene, nil, true,
        {cohortKey="retreat-direct-blocked"}, commands)
    check(okC and whyC ~= "direct_retreat" and goalByActor[directA] ~= nil,
        "DR03 a zombie along the line sends the retreat to the route search: " .. tostring(whyC))
    SC.Combat.reset(directA)
    -- One beside the line, off every tile the walk crosses, is only caught
    -- by the clearance: 0.6 m from the line, inside 0.8 m.
    inTheWay.dead, inTheWay.square = true, f.cell:getGridSquare(12, -7, 0)
    local beside = f.zombie(29, 34, {})
    function beside:getY() return 34.1 end
    directScene.threats = { {actor=beside} }
    local okC2, whyC2 = SC.Combat._executeRetreatForTests(directA, nil, directScene, nil, true,
        {cohortKey="retreat-direct-beside"}, commands)
    check(okC2 and whyC2 ~= "direct_retreat",
        "DR03b a zombie beside the line, off the crossed tiles, also sends it to the route search: "
            .. tostring(whyC2))
    SC.Combat.reset(directA)
    beside.dead, beside.square = true, f.cell:getGridSquare(12, -8, 0)
    goalByActor = {}
    local behind = f.zombie(31, 33, {})
    directScene.threats = { {actor=behind} }
    local okD, whyD = SC.Combat._executeRetreatForTests(directA, nil, directScene, nil, true,
        {cohortKey="retreat-direct-behind"}, commands)
    check(okD and whyD == "direct_retreat", "DR04 the zombie being left behind does not stop it: " .. tostring(whyD))
    SC.Combat.reset(directA)
    local farExit = f.cell:getGridSquare(25, 33, 0)
    directScene.escapeSquares, directScene.threats = { {square=farExit,score=10} }, {}
    local okE, whyE = SC.Combat._executeRetreatForTests(directA, nil, directScene, nil, true,
        {cohortKey="retreat-direct-far"}, commands)
    check(okE and whyE ~= "direct_retreat", "DR05 an exit beyond 3.5 m keeps the route search: " .. tostring(whyE))
    SC.Combat.reset(directA)
    navigation.retreatTarget = function() return first, { danger = 0 } end

    LosUtil.openGround(40,40,5)
    local pinned = f.actor("retreat-pinned", 40, 40, {forwardX=1,forwardY=0})
    f.registry[pinned.id] = pinned
    local crowbar = f.item("Base.Crowbar", "Weapon", {maxRange=1.5,minRange=0.3})
    pinned.inventory:AddItem(crowbar); pinned.primary = crowbar
    local close, side, far = f.zombie(41,40,{}), f.zombie(41,41,{}), f.zombie(42,40,{})
    local threats = {}
    for _, zed in ipairs({close,side,far}) do threats[#threats+1] = {
        actor=zed,x=zed:getX(),y=zed:getY(),z=0,visible=true,obstructed=false,
        distanceSq=U.distanceSq(pinned,zed),bearing="front",posture="upright"} end
    local snap = {threats=threats,allies={},escapeSquares={{square=first,danger=0}},
        immediateCount=3,closeImmediateCount=3,closeThreatCount=3,
        reachableImmediateCount=3,reachableCloseCount=3,reachableThreatSectors=1}
    local runtime = {senses={current=snap}}
    f.clock = f.clock + 1000
    check(SC.Combat.update(pinned,nil,runtime), "an escape can start with a pending native path")
    check(runtime.combatAction == "retreat", "the first pulse genuinely requests movement")
    f.clock = f.clock + 900
    check(SC.Combat.update(pinned,nil,runtime)
        and (runtime.combatAction=="last_stand_melee" or runtime.combatAction=="last_stand_shove"),
        "a stationary pending retreat defends even while a snapshot still lists an escape")
    SC.Combat.reset(pinned)
    f.clock = f.clock + 1000
    SC.Combat.update(pinned,nil,runtime)
    pinned.worldX = pinned:getX() - 0.5
    f.clock = f.clock + 900
    check(SC.Combat.update(pinned,nil,runtime) and runtime.combatAction=="retreat",
        "measured retreat movement continues instead of triggering a stationary fallback")

    local weapon = {item=crowbar,equipped=true,ranged=false,condition=10}
    local defended, _, actual = SC.Combat._executeLastStandForTests(pinned,nil,snap,threats[3],weapon)
    check(defended and actual and actual.actor == close and pinned.lastIntent.target == close,
        "blocked withdrawal defends against the nearest contact instead of a distant selected target")
    SC.Combat.reset(pinned)
    snap.escapeSquares = {}
    f.clock = f.clock + 1000
    check(SC.Combat.update(pinned,nil,runtime)
        and (runtime.combatAction=="last_stand_melee" or runtime.combatAction=="last_stand_shove"),
        "a surrounded actor with no observed exit defends immediately instead of making a blind escape step")
    SC.Combat.reset(pinned)
    local distant = f.zombie(45,40,{})
    SC.Commands.peek(pinned).combatDoctrine = "weapons_free"
    snap.threats = {{actor=distant,x=45,y=40,z=0,visible=true,obstructed=false,
        distanceSq=U.distanceSq(pinned,distant),bearing="front",posture="upright"}}
    snap.escapeSquares = {{square=first,danger=0}, {square=second,danger=0}}
    f.clock = f.clock + 1000
    local began, beganWhy = SC.Combat.update(pinned,nil,runtime)
    f.clock = f.clock + 900
    local continued, why = SC.Combat.update(pinned,nil,runtime)
    local retryProbe = SC.Combat.peek(pinned).cornerEscapeProbe
    check(continued and retryProbe and retryProbe.at == f.clock,
        "a replacement retreat receives its own progress interval when no contact is in reach"
        .. " first=" .. tostring(began) .. "/" .. tostring(beganWhy)
        .. " next=" .. tostring(continued) .. "/" .. tostring(why)
        .. " probe=" .. tostring(retryProbe and retryProbe.at) .. " now=" .. f.clock)
    SC.Combat.reset(pinned)
    navigation.request, navigation.retreatTarget = request, remembered
end
do
    local combat, utility, supervisor = SC.Combat, SC.GameplayUtil, SC.ActionSupervisor
    local oldNative = SC.NativeActions
    local active, starts, cancellations = nil, 0, 0
    SC.NativeActions = {
        startWeaponEquip = function(actor, item, options)
            if not options.valid() then return false, "equip_inputs_changed" end
            starts = starts + 1
            active = {actor=actor,item=item,options=options,status="active"}
            function active:getJobDelta() return 0.25 end
            return true, "weapon_equip_started", active
        end,
        weaponEquipStatus = function(actor, action)
            assert(action == active and action.actor == actor)
            return action.status, action.reason, action.proof
        end,
        cancelWeaponEquip = function(actor, action, reason)
            assert(action == active and action.actor == actor)
            cancellations = cancellations + 1
            action.status, action.reason = "failed", reason
            return true, reason
        end,
    }
    local function scene(id, x, distance, broken)
        LosUtil.openGround(x, 50, 5)
        local actor = f.actor(id, x, 50, {forwardX=1,forwardY=0})
        f.registry[actor.id] = actor
        local weak = f.item("Base.Broom", "Weapon", {damage=0.25, range=1.55})
        local strong = f.item("Base.Crowbar", "Weapon", {damage=3, range=1.65})
        if broken then function weak:getCondition() return 0 end end
        actor.inventory:AddItem(weak)
        actor.inventory:AddItem(strong)
        actor.primary = weak
        local enemy = f.zombie(x+distance,50,{})
        enemy.target = actor
        local contact = {actor=enemy, x=x+distance, y=50, z=0, visible=true, obstructed=false,
            distanceSq=distance^2, bearing="front", posture="upright", targeting=true}
        local snap = {threats={contact},nearestThreat=contact,allies={},escapeSquares={},
            closeThreatCount=1,reachabilityKnown=true,reachableThreatSectors=1,
            immediateCount=0,reachableImmediateCount=0,reachableCloseCount=1}
        return actor, weak, strong, enemy, contact, {senses={current=snap}}
    end
    f.clock = f.clock + 1000
    local actor, weak, strong, enemy, contact, runtime = scene("draw-on-approach", 7, 4, false)
    check(combat.alertWeaponContact(actor, runtime.senses.current), "the approaching zombie enters the draw alert band")
    local handled, why = combat.update(actor,nil,runtime)
    check(handled and starts==1 and active.item==strong and actor.primary==weak
        and supervisor.current(actor) and supervisor.current(actor).phase=="animating",
        "approach queues an exact draw while the hands still hold the previous weapon: "..tostring(why))
    function enemy:getX() return actor:getX() + 1.1 end
    contact.distanceSq = 1.21
    check(not combat.updateWeaponEquip(actor,runtime) and cancellations==1 and actor.primary==weak
        and not combat.hasWeaponEquip(actor), "closing contact interrupts an in-flight draw and preserves the old weapon")
    combat.reset(actor)

    f.clock = f.clock + 1000
    local guarded, guardedWeak, guardedStrong, _, _, atContact = scene("held-at-contact", 24, 1.1, false)
    check(combat.update(guarded,nil,atContact) and starts==1 and guarded.primary==guardedWeak
        and not combat.hasWeaponEquip(guarded), "contact keeps the usable held weapon over a stronger bag weapon")
    combat.reset(guarded)

    f.clock = f.clock + 1000
    local backing, broken, backup, _, _, afterBreak = scene("broken-at-contact", 43, 1.1, true)
    local fought, response = combat.update(backing,nil,afterBreak)
    check(fought and backing.lastIntent and backing.lastIntent.action=="shove" and starts==1
        and backing.primary==broken, "a broken weapon prompts a shove before the backup draw: "..tostring(response))
    combat.reset(backing)
    -- A shove is bare-handed: a friend 72 degrees off, clear of a weapon's
    -- lane, is still inside the shove's arc, so the shove is held.
    f.clock = f.clock + 1000
    local pusher, _, _, _, _, crowded = scene("broken-friend-in-arc", -30, 1.1, true)
    local mate = f.actor("shove-arc-mate", -30, 51, {})
    mate.worldX, mate.worldY = -29.5 + 1.2 * math.cos(math.rad(72)), 50.5 + 1.2 * math.sin(math.rad(72))
    crowded.senses.current.allies = {{actor=mate}}
    combat.update(pusher,nil,crowded)
    check(not (pusher.lastIntent and pusher.lastIntent.action=="shove"),
        "SH01 a friend inside the bare-handed arc holds a shove a weapon swing would not")
    combat.reset(pusher)
    -- A swing refused while the body turns is a wait, not a failure.
    f.clock = f.clock + 1000
    local turner, _, _, _, _, turning = scene("turn-wait", -40, 1.1, false)
    local turnMove = SC.GameplayUtil.move
    SC.GameplayUtil.move = function(a, mode, intent)
        if intent and intent.action == "attack_melee" then a.lastIntent = intent return false, "native_body_turning" end
        return turnMove(a, mode, intent)
    end
    local waited, waitWhy = combat.update(turner,nil,turning)
    SC.GameplayUtil.move = turnMove
    check(waited and turner.lastIntent and turner.lastIntent.action == "attack_melee"
        and combat.peek(turner).lastAction == "combat_turn_wait",
        "TW06 a swing refused while the body turns holds, aimed, for the next pulse: "
            .. tostring(waitWhy) .. " " .. tostring(combat.peek(turner).lastAction))
    combat.reset(turner)
    -- A held swing with no clear spot steps out of the ring, and the next
    -- pulse holds there instead of walking straight back in.
    do
        f.clock = f.clock + 1000
        local ringer, _, ringBar, ringEnemy, ringContact, ringed = scene("room-wiring", -10, 1.1, false)
        ringer.primary = ringBar
        local across = f.actor("room-across", -9, 50, {})
        across.worldX, across.worldY = -8.1, 50.5
        ringed.senses.current.allies = {{actor=across}}
        local priorAlternative, priorSpot, priorRoom = combat.clearAlternativeTarget,
            combat.clearSwingSpot, combat.makeRoom
        local priorShove = combat.blockedSwingShove
        combat.blockedSwingShove = function() return false end
        combat.clearAlternativeTarget = function() return nil end
        combat.clearSwingSpot = function() return nil end
        combat.makeRoom = function(_, z, _, _, now, st)
            st.makeRoom = {target=z, untilAt=now + 2000}
            return -0.8, 0
        end
        combat.update(ringer,nil,ringed)
        check(ringer.lastIntent and ringer.lastIntent.action == "lateral_kite"
            and (ringer.lastIntent.dx or 0) < 0,
            "MR08 a held swing with no clear spot steps back out of the ring: "
                .. tostring(ringer.lastIntent and ringer.lastIntent.action))
        combat.clearAlternativeTarget, combat.clearSwingSpot, combat.makeRoom =
            priorAlternative, priorSpot, priorRoom
        combat.blockedSwingShove = priorShove
        function ringEnemy:getX() return ringer:getX() + 2.5 end
        ringContact.distanceSq = 6.25
        across.dead = true
        f.clock = f.clock + 1000
        local _, roomWhy = combat.update(ringer,nil,ringed)
        check(ringer.lastIntent and ringer.lastIntent.action == "ready_weapon",
            "MR09 and holds there for a moment rather than walking back in: "
                .. tostring(ringer.lastIntent and ringer.lastIntent.action) .. " " .. tostring(roomWhy)
                .. " " .. tostring(combat.peek(ringer).lastAction))
        combat.reset(ringer)
    end
    -- A swing at the zombie on a fellow, blocked by a friend, becomes a shove
    -- when the shorter bare-handed shove is clear.
    do
        local priorFacts = SC.ZombieFacts
        local facts = {}
        SC.ZombieFacts = { get = function(z) return facts[z] or {} end, forget = function() end,
            reset = function() end }
        LosUtil.openGround(-50, 30, 3)
        local me = f.actor("shove-me", -50, 30, {})
        local z = f.zombie(-49, 30, {})
        local row = { actor = z, attacking = false }
        local clear = function() return false end
        local blockedToo = function() return true end
        facts[z] = { target = me, posture = "standing" }
        check(combat.blockedSwingShove(me, row, 1.0, nil, {}, clear) == true,
            "BS01 a blocked swing at the zombie on the fellow becomes a clear shove")
        check(combat.blockedSwingShove(me, row, 1.0, nil, {}, blockedToo) == false,
            "BS02 a shove that would hit the friend too is held")
        facts[z] = { target = f.actor("shove-other", -51, 30, {}), posture = "standing" }
        check(combat.blockedSwingShove(me, row, 1.0, nil, {}, clear) == false,
            "BS03 a zombie after somebody else is not shoved off")
        row.attacking = true
        check(combat.blockedSwingShove(me, row, 1.0, nil, {}, clear) == true,
            "BS04 one landing a bite on the fellow is")
        row.attacking = false
        facts[z] = { target = me, posture = "standing" }
        check(combat.blockedSwingShove(me, row, 1.6, nil, {}, clear) == false,
            "BS05 nor one beyond shove reach")
        facts[z] = { target = me, posture = "downed" }
        check(combat.blockedSwingShove(me, row, 1.0, nil, {}, clear) == false,
            "BS06 nor one on the ground")
        facts[z] = { target = me, posture = "standing" }
        local priorConfig = SC.GameplayUtil.config
        SC.GameplayUtil.config = function(key)
            if key == "combatBlockedSwingShove" then return false end
            return priorConfig(key)
        end
        check(combat.blockedSwingShove(me, row, 1.0, nil, {}, clear) == false,
            "BS07 and it can be switched off")
        SC.GameplayUtil.config = priorConfig
        -- Wired in: a friend 1.7 m off, behind the zombie, is inside the
        -- crowbar's reach but beyond the shove's.
        f.clock = f.clock + 1000
        local shover, _, shoveBar, shoveEnemy, _, shoved = scene("shove-wiring", -50, 1.1, false)
        shover.primary = shoveBar
        facts[shoveEnemy] = { target = shover, posture = "standing" }
        local beyond = f.actor("shove-beyond", -49, 50, {})
        beyond.worldX, beyond.worldY = -47.8, 50.5
        shoved.senses.current.allies = {{actor=beyond}}
        local priorAlternative = combat.clearAlternativeTarget
        combat.clearAlternativeTarget = function() return nil end
        local _, shoveWhy = combat.update(shover,nil,shoved)
        check(shover.lastIntent and shover.lastIntent.action == "shove",
            "BS08 the fellow shoves the zombie on it instead of holding its swing: "
                .. tostring(shover.lastIntent and shover.lastIntent.action) .. " " .. tostring(shoveWhy)
                .. " " .. tostring(combat.peek(shover).lastAction))
        combat.reset(shover)
        f.clock = f.clock + 1000
        facts[shoveEnemy] = { target = beyond, posture = "standing" }
        combat.update(shover,nil,shoved)
        check(not (shover.lastIntent and shover.lastIntent.action == "shove"),
            "BS09 but holds when the zombie is after the friend: "
                .. tostring(shover.lastIntent and shover.lastIntent.action))
        combat.reset(shover)
        -- Execution asks the friendly-fire question the choice asked: a stomp
        -- by the bodies on the floor, a shove by its own bare-handed reach.
        local seen = {}
        local priorBlocked = combat.friendlyFireBlocked
        combat.friendlyFireBlocked = function(_, _, context)
            seen[#seen + 1] = context
            return true
        end
        local _, stompWhy = combat._executeForTests(shover, nil, shoved.senses.current,
            { actor = shoveEnemy }, nil, { kind = "stomp", score = 1 }, { recruited = true, order = "guard" }, {})
        check(stompWhy == "friendly_in_attack_lane" and seen[1] and seen[1].floorAttack == true
            and seen[1].shove ~= true,
            "BS10 a stomp is judged by the bodies on the floor when it runs: " .. tostring(stompWhy))
        seen = {}
        local _, pushWhy = combat._executeForTests(shover, nil, shoved.senses.current,
            { actor = shoveEnemy }, nil, { kind = "shove", score = 1 }, { recruited = true, order = "guard" }, {})
        check(pushWhy == "friendly_in_attack_lane" and seen[1] and seen[1].shove == true
            and seen[1].floorAttack ~= true,
            "BS11 and a shove by its own reach: " .. tostring(pushWhy))
        combat.friendlyFireBlocked = priorBlocked
        combat.reset(shover)
        combat.clearAlternativeTarget = priorAlternative
        SC.ZombieFacts = priorFacts
    end
    -- A blocked swing takes the clear alternative the switch offers.
    f.clock = f.clock + 1000
    local swinger2, _, _, _, _, held = scene("retarget-wiring", -20, 1.1, false)
    local behind = f.actor("retarget-behind", -19, 50, {})
    behind.worldX, behind.worldY = -18.1, 50.5
    held.senses.current.allies = {{actor=behind}}
    local other = f.zombie(-20, 51, {})
    local offered
    local priorAlternative = combat.clearAlternativeTarget
    combat.clearAlternativeTarget = function(_, _, _, _, current)
        offered = current
        return {actor=other, liveLosValidated=true, distanceSq=1.0, score=1}, 1.0
    end
    combat.update(swinger2,nil,held)
    combat.clearAlternativeTarget = priorAlternative
    check(offered and swinger2.lastIntent and swinger2.lastIntent.action=="attack_melee"
        and swinger2.lastIntent.target==other,
        "RT07 a swing held off its zombie strikes the clear alternative instead: "
            ..tostring(swinger2.lastIntent and swinger2.lastIntent.action))
    combat.reset(swinger2)
    f.clock = f.clock + 1000
    check(combat.equipExactWeapon(backing, backup) and starts==2
        and not backup:getModData().SC_ManualEquipFor,
        "manual weapon choice is reserved during the animation and pinned only after equipment proof")
    local action = active
    check(action.options.commit(function()
        backing.primary = backup
        return true, "weapon_equipped", { native=true }
    end), "the verified stock completion commits under the draw's own token")
    action.status, action.proof = "completed", { native=true }
    local holding, result = combat.updateWeaponEquip(backing)
    check(not holding and result=="weapon_equipped" and backing.primary==backup
        and backup:getModData().SC_ManualEquipFor==backing.id and not supervisor.current(backing),
        "terminal proof settles the exact manual equipment and clears the draw")
    combat.reset(backing)
    SC.NativeActions = oldNative
end
-- 0.27.249 help a friend in contact: a zombie biting a friend stays on that
-- friend, so a fit fellow with no zombie of its own walks to the zombie's far
-- side and strikes it there, out of the friend's way, instead of backing off.
do
    local U, Combat = SC.GameplayUtil, SC.Combat
    LosUtil.openGround(-38, -40, 6)
    local helper = f.actor("rescue-helper", -40, -40, {forwardX=1,forwardY=0})
    local victim = f.actor("rescue-victim", -37, -40, {})
    local bystander = f.actor("rescue-bandit", -30, -30, {})
    f.registry[helper.id], f.registry[victim.id] = helper, victim
    local crowbar = f.item("Base.Crowbar", "Weapon", {maxRange=1.5,minRange=0.3})
    helper.inventory:AddItem(crowbar); helper.primary = crowbar
    local z1, z2, z3 = f.zombie(-38,-40,{}), f.zombie(-37,-39,{}), f.zombie(-36,-40,{})
    z1.target, z2.target, z3.target = victim, victim, victim
    local function rows()
        local value = {}
        for _, zed in ipairs({z1,z2,z3}) do value[#value+1] = {
            actor=zed,x=zed:getX(),y=zed:getY(),z=0,visible=true,obstructed=false,
            distanceSq=U.distanceSq(helper,zed),bearing="front",posture="upright"} end
        return value
    end
    local function scene()
        return {threats=rows(),allies={{actor=victim}},escapeSquares={{square=f.cell:getGridSquare(-44,-40,0),danger=0}},
            immediateCount=3,closeImmediateCount=3,closeThreatCount=3,
            reachableImmediateCount=3,reachableCloseCount=3,reachableThreatSectors=1}
    end
    local weapon = {item=crowbar,equipped=true,ranged=false,condition=10,conditionRatio=1}
    local fit = {health=100,staminaCritical=false}

    check(Combat.busyWithFriend(helper, z1, nil) == victim, "FR01 a zombie biting a friend is busy with that friend")
    z1.target = nil
    check(Combat.busyWithFriend(helper, z1, nil) == nil, "FR02 a zombie with no target is not busy")
    z1.target = helper
    check(Combat.busyWithFriend(helper, z1, nil) == nil, "FR03 a zombie after the helper is not busy")
    z1.target, bystander.worldX, bystander.worldY = bystander, victim:getX(), victim:getY()
    check(Combat.busyWithFriend(helper, z1, nil) == nil, "FR04 a zombie after a stranger is not busy with a friend")
    bystander.worldX, bystander.worldY = nil, nil
    z1.target, victim.worldX = victim, -35.4
    check(Combat.busyWithFriend(helper, z1, nil) == nil, "FR05 a zombie 2 m from its victim is not yet holding it")
    victim.worldX = nil

    local rescue = Combat.friendRescue(helper, nil, scene(), weapon, fit, f.clock)
    check(rescue and rescue.zombie == z1 and not rescue.inReach and rescue.x
        and (rescue.x - victim:getX())^2 + (rescue.y - victim:getY())^2 >= 1.65^2
        and math.abs(math.sqrt((rescue.x - z1:getX())^2 + (rescue.y - z1:getY())^2) - 1.38) < 0.01,
        "FR06 the helper heads for the edge of reach on the zombie's far side")
    local _, why = Combat.friendRescue(helper, nil, scene(), weapon, {health=60}, f.clock)
    check(why == "unfit", "FR07 a hurt fellow does not go to help")
    _, why = Combat.friendRescue(helper, nil, scene(), weapon, {health=100,staminaCritical=true}, f.clock)
    check(why == "unfit", "FR07b a winded fellow does not go to help")
    z1.target = helper
    _, why = Combat.friendRescue(helper, nil, scene(), weapon, fit, f.clock)
    check(why == "targeted", "FR08 a zombie after the helper ends the help")
    z1.target = victim
    local loose = f.zombie(-41,-41,{})
    local withLoose = scene(); withLoose.threats[#withLoose.threats+1] = {actor=loose,visible=true,obstructed=false,
        distanceSq=U.distanceSq(helper,loose)}
    _, why = Combat.friendRescue(helper, nil, withLoose, weapon, fit, f.clock)
    check(why == "free_zombie_close", "FR09 a free zombie beside the helper ends the help")
    local stray = f.zombie(-43,-40,{})
    local other = f.actor("rescue-stray-target", -45, -40, {})
    local withStray = scene(); withStray.threats[#withStray.threats+1] = {actor=stray,visible=true,obstructed=false,
        distanceSq=U.distanceSq(helper,stray)}
    _, why = Combat.friendRescue(helper, nil, withStray, weapon, fit, f.clock)
    check(why == "loose_zombie_near", "FR09b a loose zombie 3 m off with no one to chase keeps the helper home")
    stray.target = other
    local strayRescue, strayWhy = Combat.friendRescue(helper, nil, withStray, weapon, fit, f.clock)
    check(strayRescue ~= nil, "FR09c one 3 m off chasing someone nearer to it does not: " .. tostring(strayWhy))
    z3.target = victim

    helper.worldX = -38.9
    rescue = Combat.friendRescue(helper, nil, scene(), weapon, fit, f.clock)
    check(rescue and rescue.zombie == z1 and rescue.inReach, "FR10 from the far side, in reach, the helper strikes")
    victim.worldX = -37.0
    helper.worldX = -38.5
    rescue = Combat.friendRescue(helper, nil, scene(), weapon, fit, f.clock)
    check(rescue and not rescue.inReach and rescue.x and rescue.x < helper:getX(),
        "FR11 with the friend inside the swing, the helper steps out to the edge of reach first")

    -- Coming from the friend's side, the helper circles to a point that
    -- keeps the friend beyond the swing.
    helper.worldX, helper.worldY, victim.worldX = -36.5, -41.5, nil
    local single = scene(); single.threats = { single.threats[1] }
    rescue = Combat.friendRescue(helper, nil, single, weapon, fit, f.clock)
    check(rescue and rescue.x and (rescue.x - victim:getX())^2 + (rescue.y - victim:getY())^2 >= 1.65^2,
        "FR11c a helper on the friend's side circles out of the friend's way")
    helper.worldY = nil

    -- Two helpers already on the near zombie: the third takes the next one.
    local other1, other2 = f.actor("rescue-other-1", -41, -42, {}), f.actor("rescue-other-2", -41, -43, {})
    Combat._rescueClaims[z1] = { [other1] = f.clock, [other2] = f.clock }
    helper.worldX = nil; victim.worldX = nil
    rescue = Combat.friendRescue(helper, nil, scene(), weapon, fit, f.clock)
    check(rescue and rescue.zombie ~= z1, "FR12 at most two helpers go to one zombie")
    Combat._rescueClaims[z1] = { [other1] = f.clock - 2000, [other2] = f.clock - 2000 }
    rescue = Combat.friendRescue(helper, nil, scene(), weapon, fit, f.clock)
    check(rescue and rescue.zombie == z1, "FR12b a claim lapses after 1.5 s")
    Combat._rescueClaims[z1] = nil

    -- The friend beyond the swing does not block it; a friend within it does.
    victim.worldX, helper.worldX = -37.0, -38.9
    check(Combat.friendlyFireBlocked(helper, z1, {kind="melee", snapshot=scene()}),
        "FR13 the ordinary melee lane still holds a friend behind the zombie")
    check(not Combat.friendlyFireBlocked(helper, z1, {kind="melee", snapshot=scene(), beyondReach=1.65}),
        "FR14 a friend beyond the swing's reach does not block it")
    local close = f.actor("rescue-close-friend", -39, -40, {})
    close.worldX = -38.2
    local crowded = scene(); crowded.allies[#crowded.allies+1] = {actor=close}
    check(Combat.friendlyFireBlocked(helper, z1, {kind="melee", snapshot=crowded, beyondReach=1.65}),
        "FR15 a friend inside the swing still blocks it")

    -- Whole pulse: overrun by the zombies on its friend, the helper strikes
    -- instead of backing off; once one turns on it, it backs off as before.
    local navigation = SC.Navigation
    local request = navigation.request
    navigation.request = function() return true, "path_pending" end
    local runtime = {senses={current=scene()}}
    SC.Combat.reset(helper)
    f.clock = f.clock + 1000
    check(SC.Combat.update(helper,nil,runtime) and runtime.combatAction == "friend_rescue_strike"
        and helper.lastIntent and helper.lastIntent.action == "attack_melee" and helper.lastIntent.target == z1,
        "FR16 an overrun helper with no zombie of its own strikes the zombie on its friend: "
            .. tostring(runtime.combatAction))
    SC.Combat.reset(helper)
    -- With its body still turning to that zombie, it waits, aimed, instead of
    -- dropping the rescue.
    local rescueMove = SC.GameplayUtil.move
    SC.GameplayUtil.move = function(a, mode, intent)
        if intent and intent.action == "attack_melee" then a.lastIntent = intent return false, "native_body_turning" end
        return rescueMove(a, mode, intent)
    end
    runtime.senses.current = scene()
    f.clock = f.clock + 1000
    local rescueHeld = SC.Combat.update(helper,nil,runtime)
    SC.GameplayUtil.move = rescueMove
    check(rescueHeld and runtime.combatAction == "friend_rescue_turning",
        "TW07 a helper whose body is still turning holds the rescue: " .. tostring(runtime.combatAction))
    SC.Combat.reset(helper)
    helper.worldX = nil
    runtime.senses.current = scene()
    f.clock = f.clock + 1000
    check(SC.Combat.update(helper,nil,runtime) and runtime.combatAction == "friend_rescue_approach"
        and helper.lastIntent.action == "combat_approach" and (helper.lastIntent.dx or 0) > 0,
        "FR17 out of reach, it walks to the far side: " .. tostring(runtime.combatAction))
    SC.Combat.reset(helper)
    z2.target = helper
    runtime.senses.current = scene()
    f.clock = f.clock + 1000
    SC.Combat.update(helper,nil,runtime)
    check(runtime.combatAction ~= "friend_rescue_approach" and runtime.combatAction ~= "friend_rescue_strike",
        "FR18 a zombie turning on the helper sends it back to its own defence: " .. tostring(runtime.combatAction))
    SC.Combat.reset(helper)
    navigation.request = request
    victim.worldX = nil
end
-- A zombie closing on somebody else, who is nearer to it than this fellow by
-- more than the targeting switch margin, cannot turn on this fellow yet. The
-- sensing record marks it, so the overrun check does not send the fellow away
-- from a friend's crowd.
do
    local U, Senses = SC.GameplayUtil, SC.Senses
    LosUtil.openGround(-48, -20, 6)
    local watcher = f.actor("ee-watcher", -50, -20, {forwardX=1,forwardY=0})
    local friend = f.actor("ee-friend", -47, -20, {})
    f.registry[watcher.id], f.registry[friend.id] = watcher, friend
    local zed = f.zombie(-48, -20, {})
    local function record()
        return Senses._threatRecordForTests(watcher, nil, zed, watcher:getSquare())
    end
    zed.target = friend
    local seen = record()
    check(seen and seen.engagedElsewhere == true,
        "EE01 a zombie 1 m from a friend and 2 m from this fellow is engaged elsewhere")
    zed.target = watcher
    check(record().engagedElsewhere == false, "EE02 a zombie after this fellow is not engaged elsewhere")
    zed.target = nil
    check(record().engagedElsewhere == false, "EE03 a zombie with no target is not engaged elsewhere")
    zed.target, friend.worldX = friend, -44.5
    check(record().engagedElsewhere == false,
        "EE04 a zombie 3 m from its target and 2 m from this fellow would turn on it")
    friend.worldX = -45.6
    check(record().engagedElsewhere == true,
        "EE04b at 1.9 m from its target it stays on it")
    friend.worldX = -44.9
    check(record().engagedElsewhere == false,
        "EE04c at 2.6 m the quarter-metre margin still counts it as a threat")
    friend.worldX = nil
    zed.animVariables.bCrawling = true
    check(record().engagedElsewhere == false, "EE05 a crawler is not judged by its target")
    zed.animVariables.bCrawling = nil
    friend.dead = true
    check(record().engagedElsewhere == false, "EE06 a zombie over a dead friend is loose again")
    friend.dead = nil
end
-- With the weapon's cone known, the melee veto is the engine's own hit test:
-- a standing friend inside the cone and within reach. A line ending at the
-- zombie vetoed every swing at a zombie in contact with a friend.
do
    local Combat = SC.Combat
    LosUtil.openGround(-48, -30, 5)
    local swinger = f.actor("cone-swinger", -50, -30, {forwardX=1,forwardY=0})
    local zed = f.zombie(-49, -30, {})
    local crowbar = f.item("Base.Crowbar", "Weapon", {})
    crowbar.range, crowbar.minRange = 1.25, 0.61
    function crowbar:getMinAngle() return 0.75 end
    function crowbar:getRangeMod() return 1 end
    swinger.inventory:AddItem(crowbar); swinger.primary = crowbar
    local friend = f.actor("cone-friend", -48, -30, {})
    function friend:isOnFloor() return self.floored == true end
    local function blocked(x, y, extra)
        friend.worldX, friend.worldY = x, y
        local context = {kind="melee", allies={friend}}
        for key, value in pairs(extra or {}) do context[key] = value end
        return Combat.friendlyFireBlocked(swinger, zed, context) == true
    end
    -- swinger at (-49.5,-29.5) facing the zombie 1 m east at (-48.5,-29.5)
    check(blocked(-48.1, -29.5), "CN01 a friend just behind the zombie, inside reach, blocks the swing")
    check(not blocked(-47.85, -29.5), "CN02 a friend behind the zombie beyond reach does not")
    check(not blocked(-49.175, -28.607),
        "CN03 a friend 70 degrees off the swing, near the old lane, does not block it")
    check(blocked(-48.793, -28.793), "CN04 a friend 45 degrees off, inside reach, blocks it")
    check(blocked(-49.675, -29.197), "CN04b a friend pressed against the swinger blocks it, even behind")
    -- A body still turning swings anywhere along its turn to the zombie.
    local side100x, side100y = -49.5 + math.cos(math.rad(100)), -29.5 + math.sin(math.rad(100))
    check(not blocked(side100x, side100y) and blocked(side100x, side100y, {sweepFromAngle=math.rad(150)}),
        "SW01 a friend 100 degrees off is clear of a swing, but not of one turning from 150 degrees")
    check(not blocked(side100x, side100y, {sweepFromAngle=math.rad(-150)}),
        "SW02 nor does it block a body turning round the other way")
    check(not blocked(-49.5 + 1.7 * math.cos(math.rad(100)), -29.5 + 1.7 * math.sin(math.rad(100)),
        {sweepFromAngle=math.rad(150)}), "SW03 beyond reach, the turn cannot reach it either")
    friend.floored = true
    check(not blocked(-48.1, -29.5), "CN05 a friend lying on the floor is under a standing swing")
    check(blocked(-48.1, -29.5, {floorAttack=true}), "CN06 a swing at the floor can hit it")
    zed.onFloor = true
    check(blocked(-48.1, -29.5), "CN07 a zombie on the floor draws a floor swing, which can hit it")
    zed.onFloor = false
    friend.currentState = { __class = "PlayerGetUpState" }
    check(blocked(-48.1, -29.5), "CN08 a friend already getting up may stand before the swing lands")
    friend.currentState, friend.floored = nil, nil
    check(not blocked(-48.1, -29.5, {floorAttack=true}),
        "CN10 a floor attack cannot hit a standing friend, so it does not block it")
    zed.onFloor = true
    check(not blocked(-48.1, -29.5), "CN10b nor does a standing friend block a swing at a downed zombie")
    friend.knockedDown = true
    check(blocked(-48.1, -29.5), "CN11 a friend falling may land under a floor attack")
    zed.onFloor = false
    check(blocked(-48.1, -29.5), "CN11b and may still be standing for an upright swing")
    friend.knockedDown = nil
    -- A swing held for a friend switches to another zombie in reach that can
    -- be struck cleanly from where the fighter stands.
    do
        friend.worldX, friend.worldY = -48.1, -29.5
        local side = f.zombie(-50, -29, {})
        local weaponRecord = {item=crowbar, ranged=false}
        local function rows(validated)
            return {{actor=zed, liveLosValidated=true, distanceSq=1.0},
                {actor=side, liveLosValidated=validated ~= false, distanceSq=1.0}}
        end
        local snap = {threats={}, allies={{actor=friend}}}
        local current = rows()[1]
        local pick = Combat.clearAlternativeTarget(swinger, nil, snap, rows(), current, weaponRecord)
        check(blocked(-48.1, -29.5) and pick and pick.actor == side,
            "RT01 a fighter held off one zombie by a friend switches to a clear one in reach")
        check(Combat.clearAlternativeTarget(swinger, nil, snap, rows(false), current, weaponRecord) == nil,
            "RT02 not to one it has not seen this pulse")
        side.onFloor = true
        check(Combat.clearAlternativeTarget(swinger, nil, snap, rows(), current, weaponRecord) == nil,
            "RT03 nor to a downed one, which needs a floor attack")
        side.onFloor = nil
        friend.worldX, friend.worldY = -49.5, -28.1
        check(Combat.clearAlternativeTarget(swinger, nil, snap, rows(), current, weaponRecord) == nil,
            "RT04 nor to one with a friend in that blow too")
        friend.worldX, friend.worldY = -48.1, -29.5
        local oldCfg = SC.GameplayUtil.config
        SC.GameplayUtil.config = function(key)
            if key == "combatClearRetarget" then return false end
            return oldCfg(key)
        end
        check(Combat.clearAlternativeTarget(swinger, nil, snap, rows(), current, weaponRecord) == nil,
            "RT05 the switch can be turned off")
        SC.GameplayUtil.config = oldCfg
        check(Combat.clearAlternativeTarget(swinger, nil, snap, {current}, current, weaponRecord) == nil,
            "RT06 the zombie already held off is never the alternative")
        side.dead = true
        friend.worldX, friend.worldY = nil, nil
    end
    -- A friend running across the front is judged where it will be when the
    -- blow lands; a shove is judged by the bare-handed arc and reach.
    local clock = 50000
    local oldNow = SC.GameplayUtil.nowMs
    SC.GameplayUtil.nowMs = function() return clock end
    Combat._friendMotion[friend] = nil
    check(not blocked(-48.9, -27.9), "PF00 a friend 1.7 m off is out of the blow")
    clock = 50200
    check(blocked(-48.9, -28.2), "PF01 a friend running into the swing at 1.5 m/s blocks it before it arrives")
    Combat._friendMotion[friend] = nil
    clock = 50000
    blocked(-48.9, -28.2)
    clock = 50200
    check(not blocked(-48.9, -28.2), "PF02 the same friend standing there does not")
    Combat._friendMotion[friend] = nil
    clock = 50000
    blocked(-48.9, -26.9)
    clock = 51300
    check(not blocked(-48.9, -28.2), "PF02b a sample over a second old is not taken as motion")
    Combat._friendMotion[friend] = nil
    check(not blocked(-49.129, -28.359) and blocked(-49.129, -28.359, {shove=true}),
        "PF03 a friend 72 degrees off is clear of a swing but inside a shove's arc")
    Combat._friendMotion[friend] = nil
    check(blocked(-48.05, -29.5) and not blocked(-48.05, -29.5, {shove=true}),
        "PF04 a friend 1.45 m ahead is inside the crowbar's reach but beyond a shove's")
    SC.GameplayUtil.nowMs = oldNow
    Combat._friendMotion[friend] = nil
    -- A last stand that falls back to a shove checks the shove's own arc.
    do
        local holder = f.actor("ls-shove", -50, -26, {forwardX=1,forwardY=0})
        f.registry[holder.id] = holder
        local bar = f.item("Base.Crowbar", "Weapon", {})
        bar.range, bar.minRange = 1.25, 0.61
        function bar:getMinAngle() return 0.75 end
        function bar:getRangeMod() return 1 end
        holder.inventory:AddItem(bar); holder.primary = bar
        local close = f.zombie(-49, -26, {})
        close.worldX, close.worldY = -49.0, -25.5
        local mate = f.actor("ls-mate", -50, -25, {})
        local threat = {actor=close, x=-49.0, y=-25.5, z=0, visible=true, obstructed=false,
            distanceSq=0.25, bearing="front", posture="upright"}
        local snap = {threats={threat}, allies={{actor=mate}}}
        -- A broken weapon leaves the last stand only its shove.
        local weapon = {item=bar, equipped=true, ranged=false, condition=0}
        mate.worldX, mate.worldY = -49.5 + 1.2 * math.cos(math.rad(72)), -25.5 + 1.2 * math.sin(math.rad(72))
        Combat._friendMotion[mate] = nil
        local held = Combat._executeLastStandForTests(holder, nil, snap, threat, weapon)
        check(not held, "LS01 a last stand does not shove a zombie with a friend inside the shove's arc")
        mate.worldX, mate.worldY = -51.5, -23.5
        Combat._friendMotion[mate] = nil
        local defended, why = Combat._executeLastStandForTests(holder, nil, snap, threat, weapon)
        check(defended and why == "last_stand_shove", "LS02 with the friend clear it shoves: " .. tostring(why))
        Combat.reset(holder)
        -- So does the shove a retreating fellow gives the zombie in front.
        local hurt = {health=50, endurance=0.9}
        local overrun = {immediate=1, risk=50, readiness=hurt}
        snap.closeImmediateCount = 1
        mate.worldX, mate.worldY = -49.5 + 1.2 * math.cos(math.rad(72)), -25.5 + 1.2 * math.sin(math.rad(72))
        Combat._friendMotion[mate] = nil
        local countered, counterWhy = Combat._executeRetreatCounterForTests(holder, nil, snap, threat,
            weapon, {}, overrun, {}, 900000)
        check(not countered, "RC01 a retreat does not shove a zombie with a friend inside the shove's arc: "
            .. tostring(counterWhy))
        mate.worldX, mate.worldY = -51.5, -23.5
        Combat._friendMotion[mate] = nil
        countered, counterWhy = Combat._executeRetreatCounterForTests(holder, nil, snap, threat,
            weapon, {}, overrun, {}, 900000)
        check(countered and counterWhy == "retreat_shove", "RC02 with the friend clear it shoves: "
            .. tostring(counterWhy))
        Combat.reset(holder)
    end
    local oldConfig = SC.GameplayUtil.config
    SC.GameplayUtil.config = function(key)
        if key == "friendlyFireMeleeEngineCone" then return false end
        return oldConfig(key)
    end
    check(blocked(-47.85, -29.5), "CN09 with the engine cone off, the old lane rule holds a friend behind the zombie")
    SC.GameplayUtil.config = oldConfig
    friend.worldX, friend.worldY = nil, nil

    -- A held swing becomes a walk round the zombie to a spot the friend is
    -- out of the blow from, never a stand beside the friend.
    local zx, zy = -48.5, -29.5
    local function bearingOf(x, y) return math.atan2(y - zy, x - zx) end
    local function gapOf(a, b)
        local d = math.abs(a - b) % (2 * math.pi)
        return d > math.pi and 2 * math.pi - d or d
    end
    local function clearFrom(x, y)
        return not Combat.friendlyFireBlocked(swinger, zed,
            {kind="melee", allies={friend}, originX=x, originY=y})
    end
    -- The friend the zombie is on, 0.8 m from it, 45 degrees off this swing.
    friend.worldX, friend.worldY = zx + 0.8 * math.cos(math.rad(135)), zy + 0.8 * math.sin(math.rad(135))
    zed.target = friend
    local snapshot = {threats={}, allies={{actor=friend}}}
    check(blocked(friend.worldX, friend.worldY), "SS00 the friend the zombie is on blocks this swing")
    SC.CombatSquad.reset()
    local mx, my, sx, sy, side = Combat.clearSwingSpot(swinger, zed, snapshot, 40000, {})
    check(mx ~= nil and sx ~= nil and clearFrom(sx, sy),
        "SS01 a blocked fighter finds a spot the friend is out of the blow from")
    check(sx ~= nil and gapOf(bearingOf(sx, sy), math.rad(135)) >= math.rad(90),
        "SS02 the spot lies round the far side of the zombie from the friend")
    check(sx ~= nil and math.abs(math.sqrt((sx - zx) ^ 2 + (sy - zy) ^ 2) - 1.0) < 0.01,
        "SS03 the spot is inside the crowbar's reach")
    check(side == 1, "SS04 the nearest clear arc is the one away from the friend")
    friend.worldX, friend.worldY = zx + 0.8 * math.cos(math.rad(225)), zy + 0.8 * math.sin(math.rad(225))
    SC.CombatSquad.reset()
    local _, _, _, _, mirrored = Combat.clearSwingSpot(swinger, zed, snapshot, 40000, {})
    check(mirrored == -1, "SS04b with the friend on the other side it goes the other way")
    friend.worldX, friend.worldY = zx + 0.8 * math.cos(math.rad(135)), zy + 0.8 * math.sin(math.rad(135))
    local state = {}
    SC.CombatSquad.reset()
    local lx, ly = Combat._uprightLaneYieldForTests(swinger, zed, friend, snapshot, 40000, nil, state)
    check(lx ~= nil and math.abs(lx - mx) < 1e-6 and math.abs(ly - my) < 1e-6
        and state.swingSpot and state.swingSpot.target == zed and state.swingSpot.side == side,
        "SS05 the held swing steps to that spot and keeps to that side for a while")
    -- A friend pressed behind the swinger leaves both sides equally clear:
    -- the side already being walked wins, until the memory runs out.
    friend.worldX, friend.worldY = zx - 1.4, zy
    local function sideOf(memory)
        local remembered = {swingSpot=memory}
        SC.CombatSquad.reset()
        local x, y = Combat._uprightLaneYieldForTests(swinger, zed, friend, snapshot, 40000, nil, remembered)
        return x ~= nil and remembered.swingSpot.side or nil
    end
    check(sideOf(nil) == 1 and sideOf({target=zed, side=-1, untilAt=41000}) == -1,
        "SS05b with both sides clear, the side already being walked wins")
    check(sideOf({target=zed, side=-1, untilAt=39000}) == 1
        and sideOf({target=swinger, side=-1, untilAt=41000}) == 1,
        "SS05c an expired side or one for another zombie is forgotten")
    friend.worldX, friend.worldY = zx + 0.8 * math.cos(math.rad(135)), zy + 0.8 * math.sin(math.rad(135))
    -- From straight across the friend, the clear spot is more than a quarter
    -- turn round: walk to the quarter-turn waypoint, not through the zombie.
    swinger.worldX, swinger.worldY = zx + math.cos(math.rad(135)) * 1.0, zy + math.sin(math.rad(135)) * 1.0
    friend.worldX, friend.worldY = zx + 0.75 * math.cos(math.rad(160)), zy + 0.75 * math.sin(math.rad(160))
    SC.CombatSquad.reset()
    local wx, wy, fx2, fy2 = Combat.clearSwingSpot(swinger, zed, snapshot, 40000, {})
    local mine = math.rad(135)
    check(wx ~= nil and gapOf(bearingOf(fx2, fy2), mine) > math.rad(90) + 0.01
        and math.abs(gapOf(bearingOf(swinger.worldX + wx, swinger.worldY + wy), mine) - math.rad(90)) < 0.01,
        "SS06 a spot more than a quarter turn round is reached through a quarter-turn waypoint")
    swinger.worldX, swinger.worldY = nil, nil
    -- In a crowd the walk round clips other people's tiles; only a body
    -- near the line itself stops it.
    friend.worldX, friend.worldY = zx + 0.8 * math.cos(math.rad(135)), zy + 0.8 * math.sin(math.rad(135))
    local bystander = f.actor("swing-spot-bystander", -49, -31, {})
    bystander.worldX, bystander.worldY = -48.1, -30.1
    SC.CombatSquad.reset()
    local _, _, bx1, by1 = Combat.clearSwingSpot(swinger, zed, snapshot, 40000, {})
    check(bx1 ~= nil and math.abs(bx1 - sx) < 1e-6 and math.abs(by1 - sy) < 1e-6,
        "SS11 a bystander on a tile the walk clips, clear of the line, does not stop it")
    bystander.worldX, bystander.worldY = -48.7, -30.25
    SC.CombatSquad.reset()
    local _, _, bx2, by2 = Combat.clearSwingSpot(swinger, zed, snapshot, 40000, {})
    check(not (bx2 ~= nil and math.abs(bx2 - sx) < 1e-6 and math.abs(by2 - sy) < 1e-6),
        "SS11b one standing on the line does")
    bystander.dead = true
    -- A second zombie, 1.2 m from a spot and busy with the friend it is
    -- nearer to, needs only its own reach; one after this fellow does not.
    local other = f.zombie(-50, -29, {})
    other.target = friend
    friend.worldX, friend.worldY = -49.3, -28.3
    local busy = {threats={{actor=other, x=-49.5, y=-28.5, z=0, posture="standing", attacking=true}}, allies={}}
    SC.CombatSquad.reset()
    check(SC.CombatSquad.safePosition(swinger, zed, -48.5, -29.0, 0, busy, 40000) == false,
        "SS07 a plain flank still keeps well clear of an attacking zombie")
    SC.CombatSquad.reset()
    check(SC.CombatSquad.safePosition(swinger, zed, -48.5, -29.0, 0, busy, 40000,
        {engagedElsewhere=true}) == true,
        "SS08 a spot beside a zombie busy with a nearer friend is safe")
    other.target = swinger
    SC.CombatSquad.reset()
    check(SC.CombatSquad.safePosition(swinger, zed, -48.5, -29.0, 0, busy, 40000,
        {engagedElsewhere=true}) == false,
        "SS08b not when that zombie is after this fellow")
    other.target = friend
    SC.CombatSquad.reset()
    check(SC.CombatSquad.safePosition(swinger, zed, -49.5, -29.3, 0, busy, 40000,
        {engagedElsewhere=true}) == false,
        "SS08c nor 0.8 m from it, inside its reach")
    other.dead = true
    -- Walking in at a zombie on a friend aims at the clear spot when the
    -- straight approach would end with the friend in the blow.
    swinger.worldX, swinger.worldY = zx - 2.4, zy + 0.4
    friend.worldX, friend.worldY = zx - 0.7, zy + 0.3
    SC.CombatSquad.reset()
    local px, py, ring = Combat.approachSwingSpot(swinger, nil, snapshot, zed, 1.0, 40000, {})
    check(px ~= nil and ring == 1.0
        and gapOf(bearingOf(px, py), bearingOf(swinger.worldX, swinger.worldY)) > math.rad(20),
        "SS09 an approach towards a zombie on a friend aims round it " .. tostring(px) .. "," .. tostring(py))
    friend.worldX, friend.worldY = zx + 0.7, zy
    SC.CombatSquad.reset()
    check(Combat.approachSwingSpot(swinger, nil, snapshot, zed, 1.0, 40000, {}) == nil,
        "SS09b a straight approach that already ends clear is left alone")
    friend.worldX, friend.worldY = zx - 0.7, zy + 0.3
    zed.target = nil
    check(Combat.approachSwingSpot(swinger, nil, snapshot, zed, 1.0, 40000, {}) == nil,
        "SS09c a zombie on nobody is approached straight")
    zed.target = friend
    SC.GameplayUtil.config = function(key)
        if key == "combatSwingSpotApproach" then return false end
        return oldConfig(key)
    end
    check(Combat.approachSwingSpot(swinger, nil, snapshot, zed, 1.0, 40000, {}) == nil,
        "SS10 the approach can be switched off")
    SC.GameplayUtil.config = oldConfig
    -- A ring: the zombie bites a friend in contact, a second friend stands
    -- 1 m off it, and this fellow 1 m the other side is held. It steps back.
    do
        local ringMate = f.actor("ring-mate", -49, -29, {})
        ringMate.worldX, ringMate.worldY = zx, zy + 1.0
        swinger.worldX, swinger.worldY = zx - 1.0, zy
        friend.worldX, friend.worldY = zx + 0.4, zy
        zed.target = friend
        local ring = {threats={}, allies={{actor=friend}, {actor=ringMate}}}
        local st = {}
        SC.CombatSquad.reset()
        local rx, ry = Combat.makeRoom(swinger, zed, nil, ring, 50000, st)
        check(rx ~= nil and math.abs(rx + 0.8) < 0.01 and math.abs(ry) < 0.01
            and st.makeRoom and st.makeRoom.target == zed and st.makeRoom.untilAt == 52000,
            "MR01 a held fellow in a ring of three steps back to 1.8 m: " .. tostring(rx) .. "," .. tostring(ry))
        zed.target = swinger
        check(Combat.makeRoom(swinger, zed, nil, ring, 50000, {}) == nil,
            "MR02 not the one the zombie is after")
        zed.target = friend
        check(Combat.makeRoom(swinger, zed, nil, {threats={}, allies={{actor=friend}}}, 50000, {}) == nil,
            "MR03 nor with only one other close round it")
        check(Combat.makeRoom(swinger, zed, friend, ring, 50000, {}) == nil,
            "MR04 nor from a zombie on the player")
        local priorConfig = SC.GameplayUtil.config
        SC.GameplayUtil.config = function(key)
            if key == "combatMakeRoom" then return false end
            return priorConfig(key)
        end
        check(Combat.makeRoom(swinger, zed, nil, ring, 50000, {}) == nil, "MR05 it can be switched off")
        SC.GameplayUtil.config = priorConfig
        swinger.worldX = zx - 1.75
        check(Combat.makeRoom(swinger, zed, nil, ring, 50000, {}) == nil,
            "MR06 nor when already standing back")
        swinger.worldX = zx - 1.0
        local loose = f.zombie(-51, -30, {})
        local guarded = {threats={{actor=loose, x=-50.5, y=-29.5, z=0, posture="standing"}},
            allies=ring.allies}
        SC.CombatSquad.reset()
        check(Combat.makeRoom(swinger, zed, nil, guarded, 50000, {}) == nil,
            "MR07 nor into a loose zombie's reach")
        loose.dead = true
        ringMate.dead = true
    end
    swinger.worldX, swinger.worldY, friend.worldX, friend.worldY, zed.target = nil, nil, nil, nil, nil
end
print("BEHAVIOUR_COMBAT_PASS checks=" .. tostring(f.checks()))
