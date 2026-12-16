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
    navigation.request = function(who, goal) goalByActor[who] = goal; return true, "path_pending" end
    local scene = { escapeSquares = { {square=first,score=10}, {square=second,score=8} } }
    local commands = { recruited=true, order="guard" }
    check(SC.Combat._executeRetreatForTests(a, nil, scene, nil, true,
        {cohortKey="retreat-native-goals"}, commands), "the first native retreat is admitted")
    check(SC.Combat._executeRetreatForTests(b, nil, scene, nil, true,
        {cohortKey="retreat-native-goals"}, commands) and goalByActor[a] ~= goalByActor[b],
        "remembered routes preserve distinct native retreat destinations")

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
print("BEHAVIOUR_COMBAT_PASS checks=" .. tostring(f.checks()))
