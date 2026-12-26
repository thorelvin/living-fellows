-- SPDX-License-Identifier: MIT
-- 0.27.474: one melee exchange for every zombie body. A person on one (an
-- add-on's NPC, Bandits, A-Life) is fought with the zombie fight's own offers
-- and executors (B), and zombie fights judge a swing from where the zombie
-- will be when it lands (Z). Real SCCombat, SCFactionBehavior, SCCombatSquad
-- and SCNavigation; only adapters, commands and the native move are stubbed.
function SC_BODY_EXCHANGE(f)
    local SC, checks = LivingFellows, 0
    local Combat, U = SC.Combat, SC.GameplayUtil
    local function check(condition, message)
        checks = checks + 1
        f.check(condition, message)
    end
    local ex, ey = 2.5, -2.5
    local fighter = f.actor("sc-body-fighter", 1, -3, {})
    fighter.forwardX, fighter.forwardY = 1, 0
    local other1 = f.actor("sc-body-other-1", 14, 9, {})
    local other2 = f.actor("sc-body-other-2", 15, 9, {})
    local person = f.actor("sc-body-person", 16, 9, {})
    local enemy = f.zombie(2, -3, {})
    function enemy:getX() return self.worldX or (self.square.x + 0.5) end
    function enemy:getY() return self.worldY or (self.square.y + 0.5) end
    local foreign = true
    function enemy:getVariableBoolean(key) return key == "Bandit" and foreign end
    local walker = f.zombie(9, 9, {})
    function walker:getX() return self.worldX or (self.square.x + 0.5) end
    function walker:getY() return self.worldY or (self.square.y + 0.5) end
    local player = f.player
    local hammer = f.item("Base.BallPeenHammer", "Weapon", { damage = 1.0, range = 1.0, minRange = 0.61 })
    hammer.getMinAngle = function() return 0.75 end
    local gun = f.item("Base.Pistol", "Weapon", { ranged = true, ammo = 12, maxAmmo = 15,
        magazineType = "Base.9mmClip", ammoType = "Base.Bullets9mm", range = 12 })
    fighter.inventory, fighter.primary = f.inventory({ hammer, gun }), hammer
    local spacing = Combat.meleeSpacing(fighter, hammer)
    local _, reach = Combat.meleeRange(fighter, hammer)
    local native, stance = spacing.nativeMinimum, spacing.desired
    local commands = { recruited = true, order = "stay", combatDoctrine = "weapons_free" }
    local attacking, intent = nil, nil
    local old = {
        peek = SC.Commands.peek, relation = SC.BanditsAdapter.relationship,
        attack = SC.BanditsAdapter.isAttacking, move = U.move, stop = U.stop,
        hostile = SC.Factions.isHostileBetween, random = ZombRandFloat,
        clearSwingSpot = Combat.clearSwingSpot,
    }
    SC.Commands.peek = function(value) return value == fighter and commands or old.peek(value) end
    SC.BanditsAdapter.relationship = function(npc, value)
        if npc == enemy then return "hostile" end
        return old.relation(npc, value)
    end
    SC.BanditsAdapter.isAttacking = function(npc, value)
        if npc == enemy then return value == attacking end
        return old.attack(npc, value)
    end
    SC.Factions.isHostileBetween = function(a, b, p)
        if a == fighter and (b == enemy or b == person) then return true end
        return old.hostile(a, b, p)
    end
    U.move = function(value, mode, options)
        if value ~= fighter then return old.move(value, mode, options) end
        intent = options
        return true, options.action
    end
    U.stop = function(value, ...)
        if value ~= fighter then return old.stop(value, ...) end
        return true
    end
    local roll = 0.5
    ZombRandFloat = function() return roll end

    local function put(value, x, y) value.worldX, value.worldY = x, y end
    -- A new encounter: nothing remembered, nobody seen moving.
    local function fresh()
        f.clock = f.clock + 5000
        Combat.reset(fighter)
        SC.FactionBehavior.releaseActor(fighter)
        Combat._friendMotion[enemy] = nil
        enemy.onFloor, attacking = false, nil
        put(enemy, ex, ey)
        put(player, ex + 6, ey + 6)
    end
    local external = "bandits2"
    local snapshot = { threats = {}, allies = {} }
    local function fight(target)
        target = target or enemy
        intent = nil
        SC.CombatSquad.reset()
        local handled, reason = SC.FactionBehavior.updateHumanCombat(fighter, player, {},
            { actor = target, external = target == enemy and external or nil, visible = true,
                x = target:getX(), y = target:getY(), z = 0 }, snapshot)
        return reason, intent, handled
    end
    -- The person walks from one distance to another in 0.2 s.
    local function walked(from, to)
        put(fighter, ex, ey)
        put(enemy, ex + from, ey)
        fight()
        f.clock = f.clock + 200
        put(enemy, ex + to, ey)
        return fight()
    end
    check(math.abs(native - 0.61) < 0.001 and stance > 0.88 and stance < 0.95 and reach > 1.07,
        "B00 the live hammer's distances: " .. native .. " " .. stance .. " " .. reach)

    -- B01: a person striking the fighter from inside the hammer's minimum is
    -- shoved once; a shove that left it standing is followed by a step out,
    -- not by another shove (live in 0.27.473: 27 shoves in 30 s).
    fresh()
    put(fighter, ex - 0.5, ey)
    attacking = fighter
    local why, move = fight()
    check(move and move.action == "shove" and move.target == enemy,
        "B01 one striking the fighter at 0.5 m is shoved: " .. tostring(why))
    f.clock = f.clock + 400
    why, move = fight()
    check(why == "zombie_body_step_back" and move and move.action == "combat_approach",
        "B01b still standing after the shove, the fighter steps out: " .. tostring(why))
    f.clock = f.clock + 2600
    why, move = fight()
    check(move and move.action == "shove", "B01c 2.5 s later it may shove again: " .. tostring(why))
    fresh()
    put(fighter, ex - 0.5, ey)
    why = fight()
    check(why == "zombie_body_step_back", "B01d one not striking is stepped out from at once: " .. tostring(why))

    -- B02: a shove that floors the person is followed by the floor blow.
    fresh()
    put(fighter, ex - 0.5, ey)
    attacking = fighter
    fight()
    f.clock = f.clock + 100
    why, move = fight()
    check(why == "waiting_for_shove_result" and move == nil,
        "B02 the fighter waits for what its shove did: " .. tostring(why))
    enemy.onFloor, attacking = true, nil
    f.clock = f.clock + 300
    why, move = fight()
    check(why == "melee_after_shove" and move and move.action == "attack_melee" and move.floorAttack == true
            and move.target == enemy, "B02b the floored person is struck at once: " .. tostring(why))

    -- B02c: a member of the fighter's own group on the ground in that blow
    -- stops it, though perception never listed them.
    local oldRegistryId, oldAffiliation = SC.Registry.byId, SC.Factions.affiliation
    local group = { id = "body-group", archetype = "household",
        house = { bounds = { x1 = -20, y1 = -20, x2 = 20, y2 = 20 } }, members = {
        { actorId = fighter.id, alive = true }, { actorId = other1.id, alive = true } } }
    commands.recruited = nil
    SC.Registry.byId = function(id)
        if id == other1.id then return { id = id, actor = other1 } end
        return oldRegistryId(id)
    end
    SC.Factions.affiliation = function(value, ...)
        if value == fighter then return { group = group, member = group.members[1] } end
        return oldAffiliation(value, ...)
    end
    for _, case in ipairs({ { ey + 6, true }, { ey + 0.15, false } }) do
        fresh()
        put(fighter, ex - 0.5, ey)
        attacking = fighter
        why, move = fight()
        check(move and move.action == "shove", "B02c a group's fighter shoves: " .. tostring(why))
        enemy.onFloor, attacking = true, nil
        function other1:isOnFloor() return true end
        put(other1, ex - 0.1, case[1])
        f.clock = f.clock + 400
        why, move = fight()
        check((move ~= nil and move.floorAttack == true) == case[2],
            "B02d its floor blow lands only with its group out of it: " .. tostring(why))
        other1.isOnFloor = nil
        put(other1, nil, nil)
    end
    SC.Registry.byId, SC.Factions.affiliation = oldRegistryId, oldAffiliation
    commands.recruited = true

    -- B03: with empty hands a standing person is shoved, a downed one stomped.
    fresh()
    fighter.primary = nil
    put(fighter, ex - 1.0, ey)
    why, move = fight()
    check(move and move.action == "shove", "B03 empty-handed it shoves a standing person: " .. tostring(why))
    fresh()
    enemy.onFloor = true
    put(fighter, ex - 0.6, ey)
    why, move = fight()
    check(move and move.action == "stomp" and move.floorAttack == true and move.target == enemy,
        "B03b empty-handed it stomps a downed one: " .. tostring(why))
    fresh()
    enemy.onFloor = true
    put(fighter, ex - 1.2, ey)
    why, move = fight()
    check(move and move.action == "combat_approach", "B03c too far to stomp it walks up: " .. tostring(why))

    -- B04: armed, the zombie fight's own weapon-or-stomp choice.
    fighter.primary = hammer
    fresh()
    enemy.onFloor, roll = true, 0.5
    put(fighter, ex - 0.6, ey)
    why, move = fight()
    check(move and move.action == "attack_melee" and move.floorAttack == true,
        "B04 the usual choice is the weapon: " .. tostring(why))
    fresh()
    enemy.onFloor, roll = true, 0.99
    put(fighter, ex - 0.6, ey)
    why, move = fight()
    check(move and move.action == "stomp", "B04b now and then a stomp: " .. tostring(why))
    roll = 0.5
    -- B04c: a walker beside a downed person does not leave it unstruck.
    fresh()
    enemy.onFloor = true
    put(fighter, ex - 0.6, ey)
    put(walker, ex + 0.8, ey)
    snapshot.threats = { { actor = walker, x = ex + 0.8, y = ey, z = 0, posture = "standing",
        visible = true, distanceSq = 1.96 } }
    check(SC.CombatSquad.safeFinisher(fighter, enemy, snapshot) == false,
        "B04c0 a zombie fight would leave this finisher")
    why, move = fight()
    check(move and move.action == "attack_melee" and move.floorAttack == true,
        "B04c the downed person is still struck: " .. tostring(why))
    f.clock, roll = f.clock + 5000, 0.99
    Combat.peek(fighter).finisherRolls = nil
    why, move = fight()
    check(move and move.action == "stomp" and why == "stomp",
        "B04d and stomped, when it comes to that: " .. tostring(why))
    roll = 0.5
    snapshot.threats = {}
    put(walker, nil, nil)

    -- B05: a person coming on at 2 m/s is swung at just before it is in reach,
    -- waited for farther out, and stepped back from once it is on the stance.
    fresh()
    why, move = walked(1.7, 1.3)
    check(why == "anticipatory_melee" and move and move.action == "attack_melee"
            and move.anticipatorySwing == true and (move.anticipatoryLead or 0) > 0.2,
        "B05 one coming on is swung at early: " .. tostring(why))
    fresh()
    why, move = walked(2.0, 1.6)
    check((why == "anticipatory_wait" or why == "anticipatory_backpedal") and move
            and move.action ~= "combat_approach",
        "B05b farther out it is waited for: " .. tostring(why))
    fresh()
    why, move = walked(1.25, 0.85)
    check(why == "backstep" and move and move.action == "backstep" and move.target == enemy,
        "B05c on the stance and still coming it is stepped back from: " .. tostring(why))
    -- B05c2: a guard post kept from an earlier zombie fight does not hold it.
    fresh()
    put(fighter, ex, ey)
    put(enemy, ex + 1.25, ey)
    fight()
    Combat.peek(fighter).guardPost = { post = { kind = "door", x = ex + 5, y = ey, z = 0 } }
    f.clock = f.clock + 200
    put(enemy, ex + 0.85, ey)
    why, move = fight()
    check(why == "backstep" and move and move.action == "backstep",
        "B05c2 a leftover guard post does not steer a fight with a person: " .. tostring(why))
    Combat.peek(fighter).guardPost = nil
    -- B05d: no walking straight back in on the next beat.
    f.clock = f.clock + 100
    put(enemy, ex + 1.5, ey)
    Combat._friendMotion[enemy] = nil -- it has stopped
    why, move = fight()
    check(why == "hold_range" and move and move.action == "ready_weapon",
        "B05d just after a back step it holds instead of walking back in: " .. tostring(why))
    f.clock = f.clock + 400
    fight()
    f.clock = f.clock + 400
    why, move = fight()
    check(move and move.action == "combat_approach", "B05e then it closes again: " .. tostring(why))
    -- B05f: one standing at the outer edge is closed on, not swung at short.
    fresh()
    put(fighter, ex - (reach - 0.02), ey)
    why, move = fight()
    check(move and move.action == "combat_approach",
        "B05f one standing at the edge of reach is closed on first: " .. tostring(why))

    -- B05g: one walking off is followed without a stopping distance: a step
    -- cut short by one goes no faster than the person (live, 25 s behind one).
    fresh()
    put(fighter, ex, ey)
    put(enemy, ex + 0.6, ey)
    fight()
    f.clock = f.clock + 200
    put(enemy, ex + 1.0, ey)
    why, move = fight()
    check(why == "hostile_leaving_reach" and move and move.action == "combat_approach"
            and move.combatMinimumDistance == nil and move.weaponReady == true and move.facingTarget == enemy,
        "B05g one walking off is followed close: " .. tostring(why) .. " " .. tostring(move and move.combatMinimumDistance))
    -- B05h-j: at 1.25 m/s a blow lands too far off, a shove does not. It stops
    -- the body for the blow after it, and is not repeated at once.
    fresh()
    put(fighter, ex, ey)
    put(enemy, ex + 0.5, ey)
    fight()
    f.clock = f.clock + 200
    put(enemy, ex + 0.75, ey)
    why, move = fight()
    check(why == "shove" and move and move.action == "shove" and move.target == enemy,
        "B05h one walking off within a shove's reach is shoved: " .. tostring(why))
    f.clock = f.clock + 900
    enemy.attackedAt = nil
    Combat._friendMotion[enemy] = nil -- staggered: it stands
    why, move = fight()
    check(why == "attack_melee" or why == "melee",
        "B05i and struck while the shove holds it: " .. tostring(why))
    Combat._friendMotion[enemy] = nil
    f.clock = f.clock + 200
    put(enemy, ex + 0.5, ey)
    fight()
    f.clock = f.clock + 200
    put(enemy, ex + 0.75, ey)
    why, move = fight()
    check(why == "hostile_leaving_reach" and move and move.action == "combat_approach",
        "B05j walking off again so soon it is followed, not shoved again: " .. tostring(why))

    -- B06: an add-on's NPC that is after the fighter is not yet striking it:
    -- it still gets the early swing. Its body's own attack is a blow.
    local Npcs, oldById = SC.ExternalNpcs, SC.Registry.byId
    Npcs._clearForTests()
    check(Npcs.define({ owner = "body.test", name = "robbers", modDataKey = "BodyNpc",
        hostileKey = "BodyHostile" }) == true, "B06a an add-on defines its NPCs")
    local hadData, hadTarget, hadHas = enemy.modData, enemy.getTarget, enemy.hasModData
    foreign, external = false, "addon_npc"
    enemy.modData = { BodyNpc = true, BodyHostile = true }
    function enemy:hasModData() return true end
    function enemy:getTarget() return self.target end
    SC.Registry.byId = function(id)
        if id == fighter.id then return { id = id, actor = fighter, recruited = true } end
        return oldById(id)
    end
    enemy.target = fighter
    check(U.isAddonNpc(enemy) and Npcs.isAttacking(enemy, fighter), "B06b its adapter reports it after the fighter")
    fresh()
    why, move = walked(1.7, 1.3)
    check(why == "anticipatory_melee" and move and move.anticipatorySwing == true,
        "B06 an add-on's NPC coming on gets the early swing too: " .. tostring(why))
    fresh()
    put(fighter, ex - 0.5, ey)
    why = fight()
    check(why == "zombie_body_step_back", "B06c after the fighter but not striking, it is stepped out from: " .. tostring(why))
    fresh()
    function enemy:isAttacking() return true end
    put(fighter, ex - 0.5, ey)
    why, move = fight()
    check(move and move.action == "shove", "B06d its body mid-attack, it is shoved: " .. tostring(why))
    enemy.isAttacking = nil
    enemy.target, enemy.modData, enemy.getTarget, enemy.hasModData = nil, hadData, hadTarget, hadHas
    foreign, external, SC.Registry.byId = true, "bandits2", oldById
    Npcs._clearForTests()

    -- B07: with a gun in hand at arm's length: a downed person is stomped, a
    -- standing one shoved.
    fighter.primary = gun
    fresh()
    enemy.onFloor = true
    put(fighter, ex - 0.6, ey)
    why, move = fight()
    check(move and move.action == "stomp", "B07 a gun holder stomps a downed person: " .. tostring(why))
    fresh()
    put(fighter, ex - 0.9, ey)
    why, move = fight()
    check(move and move.action == "shove", "B07b and shoves a standing one: " .. tostring(why))
    fighter.primary = hammer

    -- B08: a body sitting against a wall reports the floor but is struck
    -- standing, as a zombie is.
    fresh()
    enemy.onFloor = true
    function enemy:isSitAgainstWall() return true end
    put(fighter, ex - stance, ey)
    why, move = fight()
    enemy.isSitAgainstWall = nil
    check(move and move.action == "attack_melee" and move.floorAttack ~= true,
        "B08 one sitting against a wall gets a standing swing: " .. tostring(why))

    -- B09: the swing in progress knows whom it is for. Live in 0.27.473 the
    -- lease took a living opponent for dead and cut the swing 0.6 s in.
    for _, case in ipairs({ { "a zombie-bodied person", enemy }, { "a player-bodied person", person } }) do
        fresh()
        if case[2] == person then
            put(enemy, ex + 9, ey)
            put(person, ex, ey)
        end
        put(fighter, ex - stance, ey)
        why, move = fight(case[2])
        check(move and move.action == "attack_melee" and move.target == case[2],
            "B09a a swing at " .. case[1] .. " begins: " .. tostring(why))
        function fighter:isAttackStarted() return true end
        local first = Combat.holdNativeAttack(fighter, {})
        f.clock = f.clock + 700
        local held, lease = Combat.holdNativeAttack(fighter, {})
        fighter.isAttackStarted = nil
        check(first == true and held == true, "B09 0.7 s into a swing at " .. case[1]
            .. " it is still its own: " .. tostring(lease))
        put(person, nil, nil)
    end

    -- B10: a step back to make room is walked to its end though the person
    -- comes on; the exchange's waiting pose must not stop it half way.
    fresh()
    put(fighter, ex - stance, ey)
    put(player, ex, ey + 0.65)
    put(other1, ex + 0.2, ey + 0.9)
    put(other2, ex + 0.2, ey - 0.9)
    snapshot.allies = { { actor = other1 }, { actor = other2 } }
    Combat.clearSwingSpot = function() return nil end
    why, move = fight()
    check(why == "friendly_lane_make_room" and move, "B10a the fighter makes room: " .. tostring(why))
    local gx, gy = fighter:getX() + move.dx, fighter:getY() + move.dy
    local full = math.sqrt((gx - ex) ^ 2 + (gy - ey) ^ 2)
    f.clock = f.clock + 200
    put(fighter, ex + (gx - ex) * 1.54 / full, ey + (gy - ey) * 1.54 / full)
    put(enemy, ex + (gx - ex) * 0.14 / full, ey + (gy - ey) * 0.14 / full)
    why = fight()
    check(why == "friendly_lane_room_step", "B10 the step is walked to its end: " .. tostring(why))
    Combat.clearSwingSpot = old.clearSwingSpot
    snapshot.allies = {}
    put(other1, nil, nil)
    put(other2, nil, nil)

    -- B11: with no room to step back the fighter answers with a blow instead
    -- of asking for a step the body cannot take.
    fresh()
    put(fighter, ex, ey)
    put(enemy, ex + 1.25, ey)
    fight()
    f.clock = f.clock + 200
    put(enemy, ex + 0.85, ey)
    local oldVector = SC.Navigation.combatVector
    SC.Navigation.combatVector = function() return nil, nil, false, "blocked" end
    local answered
    why, move, answered = fight()
    SC.Navigation.combatVector = oldVector
    check(answered == true and move and (move.action == "attack_melee" or move.action == "shove"),
        "B11 cornered by one coming on, it strikes: " .. tostring(why))

    -- B12: a person behind a fence is walked round to, not swung at.
    fresh()
    put(fighter, ex - stance, ey)
    local oldBarrier = SC.Topology.strikeBarrier
    SC.Topology.strikeBarrier = function(_, target, kind)
        if target == enemy then return true, "fence" end
        return oldBarrier(_, target, kind)
    end
    why, move = fight()
    SC.Topology.strikeBarrier = oldBarrier
    check(why ~= "fence" and move == nil or move and move.action ~= "attack_melee" and move.action ~= "shove",
        "B12 no blow is asked for through a fence: " .. tostring(why) .. "/" .. tostring(move and move.action))

    -- B13: which friends are in the way depends on the blow.
    local function blockedFor(options)
        options.kind, options.allies, options.player = "melee", { other1 }, player
        return Combat.friendlyFireBlocked(fighter, enemy, options) == true
    end
    -- B13a: a step out is for the swing after it, so it waits for that lane.
    fresh()
    put(fighter, ex, ey)
    put(enemy, ex + 0.63, ey)
    put(other1, ex + 0.9, ey + 0.2)
    snapshot.allies = { { actor = other1 } }
    check(blockedFor({}), "B13a0 a friend stands in the swing")
    why = fight()
    check(why ~= "zombie_body_step_back", "B13a no step out while a friend is in the swing: " .. tostring(why))
    -- B13b: a friend beside the fighter is outside its hammer's cone but
    -- inside the wider arc of a shove.
    fresh()
    put(fighter, ex - 0.5, ey)
    attacking = fighter
    local bx, by
    for degrees = 50, 100, 2 do
        local x = ex - 0.5 + math.cos(math.rad(degrees)) * 0.85
        local y = ey + math.sin(math.rad(degrees)) * 0.85
        put(other1, x, y)
        if not blockedFor({}) and blockedFor({ shove = true }) then bx, by = x, y break end
    end
    check(bx ~= nil, "B13b0 there is such a place")
    -- Known from the roster only, as when perception has not listed them yet.
    snapshot.allies = {}
    local oldRoster = SC.Registry.snapshot
    SC.Registry.snapshot = function() return { { actor = other1, recruited = true } } end
    why, move = fight()
    SC.Registry.snapshot = oldRoster
    check(not (move and move.action == "shove"), "B13b the shove is not struck across it: " .. tostring(why))
    -- B13c: a friend standing over someone crawling is above the floor blow.
    fresh()
    snapshot.allies = { { actor = other1 } }
    function enemy:isCrawling() return true end
    put(fighter, ex - 0.7, ey)
    put(other1, ex + 0.2, ey + 0.2)
    check(blockedFor({}) and not blockedFor({ floorAttack = true }), "B13c0 the friend is in a standing swing only")
    why, move = fight()
    enemy.isCrawling = nil
    check(move and move.floorAttack == true, "B13c the crawler is struck under it: " .. tostring(why))
    snapshot.allies = {}
    put(other1, nil, nil)

    -- Z: a zombie walking off is followed, not swung at.
    fresh()
    check(SC.ZombieFacts.personBody(enemy) ~= nil and SC.ZombieFacts.get(enemy).gone == true,
        "Z00a a living person's body is read, and is no zombie")
    enemy.dead = true
    check(SC.ZombieFacts.personBody(enemy) == nil, "Z00b a dead one is not")
    enemy.dead = false
    foreign = false
    check(U.isZombie(enemy) and SC.ZombieFacts.personBody(enemy) == nil,
        "Z00 with its flag off the body is a zombie, and no person's body")
    local _, _, weapon = Combat.meleeRange(fighter, hammer)
    weapon.equipped = true
    local escape = { { square = f.cell:getGridSquare(-3, -3, 0), danger = 0, nearestThreatSq = 25 } }
    local function zombie(from, to, change, crowded)
        fresh()
        put(fighter, ex, ey)
        local target = { actor = enemy, visible = true, bearing = "front", score = 60 }
        for key, value in pairs(change or {}) do target[key] = value end
        local scene = { threats = { target }, allies = {}, escapeSquares = crowded and {} or escape, pressure = 1,
            immediateCount = 1, closeImmediateCount = 1, closeThreatCount = 1, occupiedThreatSectors = 1 }
        local ready = Combat.readiness(fighter, scene, weapon, commands)
        ready.endurance, ready.enduranceReserve, ready.staminaCritical = 1, 0.25, false
        local offers
        for _, spot in ipairs({ from, to }) do
            local dx, dy = type(spot) == "table" and spot[1] or spot, type(spot) == "table" and spot[2] or 0
            put(enemy, ex + dx, ey + dy)
            target.distanceSq = dx * dx + dy * dy
            offers = Combat._actionUtilitiesForTests(fighter, nil, scene, target, weapon, nil, commands, ready)
            f.clock = f.clock + 200
        end
        f.clock = f.clock - 200
        local swings = false
        for _, offer in ipairs(offers) do if offer.kind == "melee" then swings = true end end
        return offers[1], swings, target, scene, ready
    end
    local best, swings, target, scene, ready = zombie(0.5, 0.9)
    check(best.kind == "approach" and not swings,
        "Z01 a zombie walking off at 2 m/s is followed: " .. tostring(best.kind))
    check(best.minimumDistance and best.minimumDistance > 0.2 and best.minimumDistance < native - 0.2,
        "Z01b and to well inside the hammer's minimum, so each step is a full one: " .. tostring(best.minimumDistance))
    check(Combat.fastStrikeOpening(fighter, nil, scene, target, weapon, ready) == false,
        "Z02 the quick strike lets it go too")
    local ok, countered = Combat._executeRetreatCounterForTests(fighter, nil, scene, target, weapon, commands,
        { overrun = true, readiness = ready, risk = 1, immediate = 1 }, {}, f.clock)
    check(not (ok and countered == "retreat_melee"),
        "Z03 so does the counter while falling back: " .. tostring(countered))
    local far = zombie(1.5, 1.5, nil, true)
    check(far.kind == "approach" and math.abs(far.minimumDistance - stance) < 0.001,
        "Z01c one standing off is still approached to the stance: " .. tostring(far.kind) .. " " .. tostring(far.minimumDistance))
    best, swings, target, scene, ready = zombie(0.9, 0.9)
    check(swings and best.kind == "melee", "Z04 one standing in reach is swung at: " .. tostring(best.kind))
    check(Combat.fastStrikeOpening(fighter, nil, scene, target, weapon, ready) == true,
        "Z04b and gets the quick strike")
    best, swings = zombie(0.86, 0.9)
    check(swings, "Z05 one drifting off at 0.2 m/s is swung at: " .. tostring(best.kind))
    best, swings = zombie(1.3, 0.9)
    check(swings, "Z06 one coming on is swung at: " .. tostring(best.kind))
    local still = zombie(0.9, 0.9, { attacking = true })
    best = zombie(0.5, 0.9, { attacking = true })
    check(best.kind == still.kind and best.kind ~= "approach",
        "Z07 one mid-attack stands where it is, however its body moved: " .. tostring(best.kind))

    local defend = Combat.meleeSpacing(fighter, hammer).defend
    local close = (native + 0.05 + defend) / 2
    best, swings = zombie(close - 0.6, close)
    check(defend > native + 0.06 and best.kind == "approach" and not swings,
        "Z08 one walking off from close by is followed: " .. tostring(best.kind))
    -- Z10: one running past, seen from just outside reach, is known to be
    -- leaving on its first beat inside it.
    best, swings = zombie({ 1.1, -0.35 }, { 1.05, 0.05 })
    check(math.sqrt(1.1 ^ 2 + 0.35 ^ 2) > reach and not swings,
        "Z10 one running past is not swung at: " .. tostring(best.kind))
    -- Z11: at 1.25 m/s a shove still reaches a zombie walking off, a blow does not.
    best, swings, target, scene, ready = zombie(0.5, 0.75)
    check(best.kind == "shove" and not swings,
        "Z11 one walking off within a shove's reach is shoved: " .. tostring(best.kind))
    Combat.noteStrike(fighter, enemy)
    Combat.peek(fighter).bodyShove = { target = enemy, at = f.clock - 900 }
    best = Combat._actionUtilitiesForTests(fighter, nil, scene, target, weapon, nil, commands, ready)[1]
    check(best.kind == "approach", "Z11c but not again within 2.5 s: " .. tostring(best.kind))
    best, swings = zombie(0.75, 1.0)
    check(best.kind == "approach" and not swings,
        "Z11b one a shove would miss is followed: " .. tostring(best.kind))
    best = zombie(0.15, 0.63)
    check(best.kind ~= "approach", "Z09 one still inside the weapon's minimum is dealt with first: " .. tostring(best.kind))

    SC.Commands.peek, U.move, U.stop = old.peek, old.move, old.stop
    SC.BanditsAdapter.relationship, SC.BanditsAdapter.isAttacking = old.relation, old.attack
    SC.Factions.isHostileBetween, ZombRandFloat = old.hostile, old.random
    put(player, nil, nil)
    for _, value in ipairs({ fighter, other1, other2, person }) do
        SC.Senses.reset(value)
        Combat.reset(value)
        SC.FactionBehavior.releaseActor(value)
    end
    for _, value in ipairs({ fighter, other1, other2, person, enemy, walker }) do
        local moving = value.square and value.square.moving or {}
        for index = #moving, 1, -1 do if moving[index] == value then table.remove(moving, index) end end
    end
    print("BODY_EXCHANGE_PASS checks=" .. tostring(checks))
end
