-- SPDX-License-Identifier: MIT
-- 0.27.472: fighters crowding one person must still land blows. Live in
-- 0.27.471 five companions round one robber held every swing for a friend in
-- the blow and nobody struck for 60 s. A blocked blow at a person now shoves
-- one fighting this fighter when the shove is clear, else walks round to a
-- clear spot, else steps back out of a ring, else holds. Runs in the gameplay
-- integration world: real SCCombat cone geometry, SCCombatSquad.safePosition
-- and SCNavigation.openSegment; only adapters, commands and the native move
-- are stubbed.
function SC_HUMAN_CROWD_MELEE(f)
    local SC, checks = LivingFellows, 0
    local Combat = SC.Combat
    local function check(condition, message)
        checks = checks + 1
        f.check(condition, message)
    end
    local ex, ey = 2.5, -2.5
    local fighter = f.actor("sc-crowd-fighter", 1, -3, {})
    -- Helpers live on squares well away from the fight; they are put in
    -- place by world position only, so no square of theirs blocks a walk.
    local bandit = f.actor("sc-crowd-bandit", 12, 9, {})
    local mate = f.actor("sc-crowd-mate", 13, 9, {})
    local other1 = f.actor("sc-crowd-other-1", 14, 9, {})
    local other2 = f.actor("sc-crowd-other-2", 15, 9, {})
    local person = f.actor("sc-crowd-person", 16, 9, {})
    -- Two more companions for the pair tie-break (C09): one id sorts
    -- below the fighter's, one above.
    local low = f.actor("sc-crowd-aa", 17, 9, {})
    local high = f.actor("sc-crowd-zz", 18, 9, {})
    local partners = { [low] = true, [high] = true }
    local enemy = f.zombie(2, -3, {})
    function enemy:getX() return self.worldX or (self.square.x + 0.5) end
    function enemy:getY() return self.worldY or (self.square.y + 0.5) end
    function enemy:getVariableBoolean(key) return key == "Bandit" end
    enemy.worldX, enemy.worldY = ex, ey
    local player = f.player
    local bat = f.item("Base.BaseballBat", "Weapon", { damage = 1.4 })
    bat.getMinAngle = function() return 0.75 end
    local bat2 = f.item("Base.BaseballBat", "Weapon", { damage = 1.4 })
    bat2.getMinAngle = function() return 0.75 end
    local gun = f.item("Base.Pistol", "Weapon", { ranged = true, ammo = 12, maxAmmo = 15,
        magazineType = "Base.9mmClip", ammoType = "Base.Bullets9mm", range = 12 })
    fighter.inventory = f.inventory({ bat, gun })
    fighter.primary = bat
    bandit.inventory = f.inventory({ bat2 })
    bandit.primary = bat2
    for value in pairs(partners) do
        local club = f.item("Base.BaseballBat", "Weapon", { damage = 1.4 })
        club.getMinAngle = function() return 0.75 end
        value.inventory = f.inventory({ club })
        value.primary = club
    end
    local spacing = Combat.meleeSpacing(fighter, bat)
    local swingMin = Combat.meleeRange(fighter, bat)
    local reach = spacing.desired

    local commands = { recruited = true, order = "stay", combatDoctrine = "weapons_free" }
    local banditCommands = { combatDoctrine = "weapons_free" }
    local group = { id = "crowd-test", archetype = "household",
        house = { bounds = { x1 = -20, y1 = -20, x2 = 20, y2 = 20 } },
        members = { { actorId = bandit.id, alive = true }, { actorId = mate.id, alive = true } } }
    local attacking, intents = nil, {}
    local old = {
        peek = SC.Commands.peek, relation = SC.BanditsAdapter.relationship,
        attack = SC.BanditsAdapter.isAttacking, move = SC.GameplayUtil.move,
        stop = SC.GameplayUtil.stop, affiliation = SC.Factions.affiliation,
        hostile = SC.Factions.isHostileBetween, byId = SC.Registry.byId,
        clearSwingSpot = Combat.clearSwingSpot, hostileTarget = SC.Factions.hostileTargetFor,
    }
    SC.Commands.peek = function(value)
        if value == fighter or partners[value] then return commands end
        if value == bandit then return banditCommands end
        return old.peek(value)
    end
    SC.BanditsAdapter.relationship = function(npc, value)
        if npc == enemy then return "hostile" end
        return old.relation(npc, value)
    end
    SC.BanditsAdapter.isAttacking = function(npc, value)
        if npc == enemy then return value == attacking end
        return old.attack(npc, value)
    end
    SC.Factions.affiliation = function(value)
        if value == bandit then return { group = group, member = group.members[1] } end
        return old.affiliation(value)
    end
    SC.Factions.isHostileBetween = function(a, b, p)
        if (a == bandit or a == fighter) and (b == enemy or b == person) then return true end
        return old.hostile(a, b, p)
    end
    SC.Registry.byId = function(id)
        if id == mate.id then return { id = id, actor = mate } end
        if id == bandit.id then return { id = id, actor = bandit } end
        return old.byId(id)
    end
    local stops = 0
    SC.GameplayUtil.move = function(value, mode, options)
        if value ~= fighter and value ~= bandit and not partners[value] then return old.move(value, mode, options) end
        intents[value] = options
        return true, options.action
    end
    SC.GameplayUtil.stop = function(value, ...)
        if value ~= fighter and value ~= bandit and not partners[value] then return old.stop(value, ...) end
        stops = stops + 1
        return true
    end

    local function put(value, x, y)
        value.worldX, value.worldY = x, y
        if Combat._friendMotion then Combat._friendMotion[value] = nil end
    end
    local enemyLabel = "bandits2"
    local function human(target)
        target = target or enemy
        return { actor = target, external = target == enemy and enemyLabel or nil, visible = true,
            x = target:getX(), y = target:getY(), z = target:getZ() }
    end
    local snapshot = { threats = {}, allies = {} }
    -- Every pose is its own beat: a shove struck in one is over by the next,
    -- unless the check says otherwise (keep).
    local oldRandom, roll = ZombRandFloat, 0.5
    ZombRandFloat = function() return roll end
    local function fight(who, target, keep)
        who = who or fighter
        intents[who] = nil
        local memory = Combat.peek(who)
        if memory and not keep then
            memory.shoveFollowUp, memory.bodyShove, memory.finisherRolls = nil, nil, nil
            memory.lastSpacingAction = nil
        end
        SC.CombatSquad.reset()
        local handled, reason = SC.FactionBehavior.updateHumanCombat(who, player,
            {}, human(target), snapshot)
        return handled, reason, intents[who]
    end
    local function blockedFor(who, allies)
        return Combat.friendlyFireBlocked(who, enemy, { kind = "melee", player = player,
            allies = allies or { player } }) == true
    end
    -- Which way round the person a step turns: +1 or -1.
    local function turn(who, move)
        local ax, ay = who:getX() - ex, who:getY() - ey
        local bx, by = ax + move.dx, ay + move.dy
        local cross = ax * by - ay * bx
        return cross > 0 and 1 or cross < 0 and -1 or 0
    end
    -- Follow side steps until the swing commits, at most four.
    local function walkToSwing(who)
        for _ = 1, 4 do
            local _, reason, move = fight(who)
            if move and move.action == "attack_melee" then return true, reason end
            if not (move and move.action == "combat_approach") then return false, reason end
            put(who, who:getX() + move.dx, who:getY() + move.dy)
        end
        return false, "still_stepping"
    end

    -- C01: the player is against the person's side (0.65 m, a body's width),
    -- in the blow. The fighter walks round to a clear spot and then swings.
    put(fighter, ex - reach, ey)
    put(player, ex, ey + 0.65)
    check(blockedFor(fighter), "C00 the player against the person's side is in the blow")
    local handled, reason, move = fight()
    check(handled and reason == "friendly_lane_side_step" and move and move.action == "combat_approach"
            and move.target == enemy and move.facingTarget == enemy,
        "C01 a blocked swing at a person becomes a step round it: " .. tostring(reason))
    SC.CombatSquad.reset()
    local sx, sy = Combat.clearSwingSpot(fighter, enemy, snapshot, SC.GameplayUtil.nowMs(),
        { player = player, allies = { player } })
    check(move and sx and math.abs(move.dx - sx) < 1e-6 and math.abs(move.dy - sy) < 1e-6,
        "C01b the step goes to the spot the zombie-fight rule picks, judged against the player and companions")
    local swung, why = walkToSwing(fighter)
    check(swung and not blockedFor(fighter),
        "C02 after the steps the fighter swings from a spot with nobody in the blow: " .. tostring(why))

    -- C03: the side already being walked wins a tie, until its memory runs
    -- out. The player stands between the fighter and the person, a little to
    -- one side, then square on the line, where both ways round are as good.
    put(fighter, ex - reach, ey)
    put(player, ex - 0.65, ey - 0.2)
    local _, _, first = fight()
    local firstTurn = first and turn(fighter, first) or 0
    check(firstTurn == -1, "C03 the friend off one side sends the fighter round the other")
    put(player, ex - 0.65, ey)
    check(blockedFor(fighter), "C03a the friend square on the line is in the blow")
    local _, _, mirrored = fight()
    check(mirrored and turn(fighter, mirrored) == firstTurn,
        "C03b within the hold the fighter keeps going round the way it started")
    f.clock = f.clock + 1600
    local _, _, fresh = fight()
    check(fresh and turn(fighter, fresh) == -firstTurn,
        "C03c once the memory runs out the nearest clear side wins again")
    f.clock = f.clock + 1600

    -- C04: a shove at a person fighting this fighter, when the shove's short
    -- reach misses the friend the swing would hit.
    put(fighter, ex - 1.2, ey)
    put(player, ex + 0.5, ey)
    local shoveClear = not Combat.friendlyFireBlocked(fighter, enemy, { kind = "melee", shove = true,
        player = player, allies = { player } })
    check(blockedFor(fighter) and shoveClear, "C04 the friend is in the swing but out of the shove")
    attacking = nil
    local _, notMine, steps = fight()
    check(notMine ~= nil and not (steps and steps.action == "shove"),
        "C04b a person busy with someone else is not shoved: " .. tostring(notMine))
    attacking = fighter
    local _, _, shove = fight()
    check(shove and shove.action == "shove" and shove.target == enemy,
        "C04c a person fighting this fighter is shoved when the shove is clear")
    put(player, ex - 0.3, ey + 0.55)
    check(Combat.friendlyFireBlocked(fighter, enemy, { kind = "melee", shove = true,
        player = player, allies = { player } }) == true, "C04d0 this friend is in the shove too")
    local _, _, noShove = fight()
    check(not (noShove and noShove.action == "shove"),
        "C04d no shove when the friend is in the shove too")
    attacking = nil
    -- C04h (0.27.473): another mod's NPC that an add-on defined is shoved
    -- when it goes for this fighter, and not when it goes for someone else.
    local Npcs = SC.ExternalNpcs
    Npcs._clearForTests()
    check(Npcs.define({ owner = "crowd.test", name = "robbers", modDataKey = "CrowdNpc",
        hostileKey = "CrowdHostile" }) == true, "C04h0 an add-on defines its NPCs")
    local banditFlag, priorById = enemy.getVariableBoolean, SC.Registry.byId
    local priorHas, priorTarget, priorData = enemy.hasModData, enemy.getTarget, enemy.modData
    function enemy:getVariableBoolean() return false end
    function enemy:hasModData() return true end
    function enemy:getTarget() return self.target end
    enemy.modData = { CrowdNpc = true, CrowdHostile = true }
    SC.Registry.byId = function(id)
        if id == fighter.id then return { id = id, actor = fighter, recruited = true } end
        return priorById(id)
    end
    enemyLabel = "addon_npc"
    put(fighter, ex - 1.2, ey)
    put(player, ex + 0.5, ey)
    check(SC.GameplayUtil.isAddonNpc(enemy) and blockedFor(fighter), "C04h1 the NPC is a person and the friend is in the swing")
    enemy.target = player
    local _, npcBusy, npcBusyMove = fight()
    check(not (npcBusyMove and npcBusyMove.action == "shove"),
        "C04h2 an NPC going for someone else is not shoved: " .. tostring(npcBusy))
    enemy.target = fighter
    local _, npcWhy, npcShove = fight()
    check(npcShove and npcShove.action == "shove" and npcShove.target == enemy,
        "C04h an NPC going for this fighter is shoved when the shove is clear: " .. tostring(npcWhy))
    enemy.target, enemy.modData, enemyLabel = nil, priorData, "bandits2"
    enemy.getVariableBoolean, enemy.hasModData, enemy.getTarget = banditFlag, priorHas, priorTarget
    SC.Registry.byId = priorById
    Npcs._clearForTests()
    f.clock = f.clock + 3000
    -- C04f: a person pressed against the fighter (0.6 m) is on it whoever
    -- they are fighting, and is shoved when the shove misses the friend.
    attacking = nil
    put(fighter, ex - 0.6, ey)
    put(player, ex + 0.9, ey)
    check(blockedFor(fighter) and not Combat.friendlyFireBlocked(fighter, enemy, { kind = "melee",
        shove = true, player = player, allies = { player } }), "C04f0 the friend is in the swing but out of the shove")
    local _, _, pressed = fight()
    check(pressed and pressed.action == "shove" and pressed.target == enemy,
        "C04f a person pressed against the fighter is shoved though busy with someone else")
    put(fighter, ex - 0.9, ey)
    put(player, ex + 0.6, ey)
    check(blockedFor(fighter) and not Combat.friendlyFireBlocked(fighter, enemy, { kind = "melee",
        shove = true, player = player, allies = { player } }), "C04g0 at 0.9 m the friend is in the swing but out of the shove")
    local _, _, apart = fight()
    check(not (apart and apart.action == "shove"),
        "C04g a person 0.9 m off and busy with someone else is not shoved")
    -- C04e: a Living Fellows person (a robber, a camp's fighter) whose human
    -- contact is this fighter is fighting it too, and is shoved the same way.
    SC.Factions.hostileTargetFor = function(a, p, filter)
        if a == person then return { actor = fighter, id = fighter.id } end
        return old.hostileTarget(a, p, filter)
    end
    local contact = SC.FactionBehavior.humanThreatFor(person, player)
    check(contact and contact.actor == fighter, "C04e0 the person has the fighter as its human contact")
    enemy.worldX, enemy.worldY = ex + 9, ey
    put(person, ex, ey)
    put(fighter, ex - 1.2, ey)
    put(player, ex + 0.5, ey)
    local _, _, personShove = fight(fighter, person)
    check(personShove and personShove.action == "shove" and personShove.target == person,
        "C04e a person fighting this fighter through LF's own contact is shoved past the friend")
    SC.Factions.hostileTargetFor = old.hostileTarget
    SC.FactionBehavior.releaseActor(person)
    put(person, nil, nil)
    enemy.worldX, enemy.worldY = ex, ey

    -- C05: no clear spot anywhere (stubbed) and two others round the person:
    -- step back out of the ring, wait there, then come back.
    put(fighter, ex - reach, ey)
    put(player, ex, ey + 0.65)
    put(other1, ex + 0.2, ey + 0.9)
    put(other2, ex + 0.2, ey - 0.9)
    Combat.clearSwingSpot = function() return nil end
    snapshot.allies = { { actor = other1 }, { actor = other2 } }
    local _, room, back = fight()
    local bx = back and fighter:getX() + back.dx
    local by = back and fighter:getY() + back.dy
    check(room == "friendly_lane_make_room" and back and back.action == "combat_approach"
            and math.abs(math.sqrt((bx - ex) ^ 2 + (by - ey) ^ 2)
                - SC.GameplayUtil.config("combatMakeRoomDistance")) < 0.01,
        "C05 with no clear spot and two others round the person, the fighter steps back out: " .. tostring(room))
    -- C05b2 (0.27.473): part way back, the room hold walks the step to its
    -- end instead of stopping in the friend's blow.
    local part = 1.5 / SC.GameplayUtil.config("combatMakeRoomDistance")
    put(fighter, ex + (bx - ex) * part, ey + (by - ey) * part)
    local _, stepping, onward = fight()
    check(stepping == "friendly_lane_room_step" and onward and onward.action == "combat_approach"
            and math.abs(fighter:getX() + onward.dx - bx) < 0.01
            and math.abs(fighter:getY() + onward.dy - by) < 0.01,
        "C05b2 part way back it walks the step back to its end: " .. tostring(stepping))
    put(fighter, bx, by)
    local _, held, idle = fight()
    check(held == "friendly_lane_room_hold" and idle == nil,
        "C05b out of the ring it waits instead of walking straight back in: " .. tostring(held))
    f.clock = f.clock + SC.GameplayUtil.config("combatMakeRoomHoldMs") + 100
    local _, returned, approach = fight()
    check(returned ~= "friendly_lane_room_hold" and approach and approach.action == "combat_approach",
        "C05c after the wait it comes back to the fight: " .. tostring(returned))
    -- C05d: one other only, so no ring: a blocked fighter still steps
    -- straight back, a friend being at the person already.
    f.clock = f.clock + 3000
    snapshot.allies = { { actor = other1 } }
    put(fighter, ex - reach, ey)
    local _, alone, lone = fight()
    local lx = lone and fighter:getX() + lone.dx
    local ly = lone and fighter:getY() + lone.dy
    local back = SC.GameplayUtil.config("combatMakeRoomDistance")
    check(alone == "friendly_lane_back_off" and lone and math.abs(ly - ey) < 0.01
            and math.abs(math.sqrt((lx - ex) ^ 2 + (ly - ey) ^ 2) - back) < 0.01,
        "C05d with no ring a blocked fighter steps straight back: " .. tostring(alone))
    -- C05e: a friend stands where straight back would end: step back at 45
    -- degrees instead, to a free side.
    f.clock = f.clock + 3000
    put(other2, ex - back, ey)
    snapshot.allies = { { actor = other1 }, { actor = other2 } }
    local _, boxed, side = fight()
    local bx2 = side and fighter:getX() + side.dx
    local by2 = side and fighter:getY() + side.dy
    local turned = side and math.deg(math.abs(math.atan2(by2 - ey, bx2 - ex) - math.atan2(fighter:getY() - ey, fighter:getX() - ex)))
    if turned and turned > 180 then turned = 360 - turned end
    check(boxed == "friendly_lane_back_off" and side
            and math.abs(math.sqrt((bx2 - ex) ^ 2 + (by2 - ey) ^ 2) - back) < 0.01
            and turned and math.abs(turned - 45) < 0.5,
        "C05e with a friend behind it a boxed-in fighter steps back 45 degrees to the side: "
            .. tostring(boxed) .. " " .. tostring(turned))
    -- C05f: nowhere safe to step back to: it holds.
    f.clock = f.clock + 3000
    local oldSafe = SC.CombatSquad.safePosition
    SC.CombatSquad.safePosition = function() return false end
    local _, stuck, none = fight()
    SC.CombatSquad.safePosition = oldSafe
    check(stuck == "friendly_in_attack_lane" and none == nil,
        "C05f with no clear spot and nowhere safe to step back it holds: " .. tostring(stuck))
    Combat.clearSwingSpot = old.clearSwingSpot
    snapshot.allies = {}
    put(other1, nil, nil)
    put(other2, nil, nil)
    f.clock = f.clock + 3000

    -- C06: the same rule for a group's fighter (bandits, households, robbers):
    -- its own group member pressed against the person is walked round.
    put(player, -6.5, 4.5)
    put(bandit, ex - reach, ey)
    put(mate, ex, ey + 0.65)
    check(blockedFor(bandit, { mate }), "C06 the group member is in the bandit's blow")
    local _, groupReason, groupMove = fight(bandit)
    check(groupReason == "friendly_lane_side_step" and groupMove and groupMove.action == "combat_approach",
        "C06b a group's fighter steps round its own member: " .. tostring(groupReason))
    -- C06b2: the spot is judged against the group, not the player's side:
    -- the first spot tried, a short way round, still has the member in it.
    local bx0, by0 = bandit:getX(), bandit:getY()
    put(bandit, bx0 + (groupMove and groupMove.dx or 0), by0 + (groupMove and groupMove.dy or 0))
    check(groupMove and not blockedFor(bandit, { mate }),
        "C06b2 the spot it steps to keeps its own member out of the blow")
    put(bandit, bx0, by0)
    local groupSwung, groupWhy = walkToSwing(bandit)
    check(groupSwung and not blockedFor(bandit, { mate }),
        "C06c and then swings with its member out of the blow: " .. tostring(groupWhy))
    put(mate, nil, nil)
    f.clock = f.clock + 3000

    -- C07: guns are unchanged; only a shove struck with one in hand counts as
    -- a blow, and it gets the same shove.
    fighter.primary = gun
    put(fighter, ex - 1.0, ey)
    put(player, ex + 0.55, ey)
    attacking = fighter
    local _, gunClose, gunMove = fight()
    check(gunMove and gunMove.action == "shove",
        "C07 a gun holder at shove range shoves a person fighting it past a friend out of reach: " .. tostring(gunClose))
    attacking = nil
    f.clock = f.clock + 3000
    put(fighter, ex - 6, ey)
    put(player, ex - 3, ey + 0.05)
    local stopsBefore = stops
    local _, gunFar, gunNone = fight()
    check(gunFar == "friendly_in_attack_lane" and gunNone == nil and stops > stopsBefore,
        "C07b a gun holder with a friend in the line of fire still holds and does not move")
    fighter.primary = bat

    do
        -- C08 (0.27.473): a person on a zombie body inside the weapon's own minimum
        -- reach. The game turns that swing into a shove, which never moves a
        -- zombie body back; live, a companion shoved 27 times in 30 s and never
        -- struck. It steps back to its stance instead, and swings from there.
        -- The live weapons: a ball-peen hammer, reach 1.0 m, minimum 0.61 m.
        f.clock = f.clock + 3000
        put(player, ex + 6, ey + 6)
        snapshot.allies = {}
        local hammer = f.item("Base.BallPeenHammer", "Weapon", { damage = 1.0, range = 1.0, minRange = 0.61 })
        hammer.getMinAngle = function() return 0.75 end
        fighter.inventory = f.inventory({ bat, gun, hammer })
        fighter.primary = hammer
        local hammerSpacing = Combat.meleeSpacing(fighter, hammer)
        local hammerMin = Combat.meleeRange(fighter, hammer)
        local native = hammerSpacing.nativeMinimum
        local goal = math.max(hammerSpacing.desired, native + 0.15)
        check(type(native) == "number" and native - 0.03 > hammerMin,
            "C08a0 the hammer's own minimum lies inside the accepted swing band: " .. tostring(native) .. " " .. tostring(hammerMin))
        put(fighter, ex - (native - 0.03), ey)
        local _, inside, back = fight()
        local sx = back and back.dx and fighter:getX() + back.dx or fighter:getX()
        local sy = back and back.dy and fighter:getY() + back.dy or fighter:getY()
        check(inside == "zombie_body_step_back" and back and back.action == "combat_approach"
                and math.abs(math.sqrt((sx - ex) ^ 2 + (sy - ey) ^ 2) - goal) < 0.01,
            "C08 inside the weapon's own minimum it steps back from a zombie-bodied person: " .. tostring(inside))
        put(fighter, ex - (hammerMin - 0.05), ey)
        local _, under, underMove = fight()
        check(under == "zombie_body_step_back" and underMove and underMove.action == "combat_approach",
            "C08b closer than the swing band it steps back instead of shoving: " .. tostring(under))
        put(fighter, ex - goal, ey)
        local _, from, swing = fight()
        check(swing and swing.action == "attack_melee" and swing.target == enemy,
            "C08c from its stance it swings: " .. tostring(from))
        put(fighter, ex - (native + 0.08), ey)
        local _, edge, edgeSwing = fight()
        check(edgeSwing and edgeSwing.action == "attack_melee",
            "C08c2 just outside the weapon's own minimum it swings: " .. tostring(edge))
        -- C08d: with no room behind it shoves. The game made a shove of that
        -- swing anyway; asked for as one, a floored body is followed up.
        put(fighter, ex - (native - 0.03), ey)
        local oldSafe = SC.CombatSquad.safePosition
        SC.CombatSquad.safePosition = function() return false end
        local _, boxed, boxedMove = fight()
        SC.CombatSquad.safePosition = oldSafe
        check(boxedMove and boxedMove.action == "shove",
            "C08d with no room behind it shoves: " .. tostring(boxed))
        -- C08e: a person on a player body is pushed back by the shove: unchanged.
        enemy.worldX, enemy.worldY = ex + 9, ey
        put(person, ex, ey)
        put(fighter, ex - (native - 0.03), ey)
        local _, human, humanMove = fight(fighter, person)
        check(humanMove and humanMove.action == "attack_melee" and humanMove.target == person,
            "C08e a person on a player body still gets the swing: " .. tostring(human))
        put(person, nil, nil)
        enemy.worldX, enemy.worldY = ex, ey
        f.clock = f.clock + 3000
        fighter.inventory = f.inventory({ bat, gun })
        fighter.primary = bat
    end

    do
        -- C09 (0.27.473): two fighters at one person, each in the other's blow,
        -- both stepped back and came back for 23-26 s live. Of two at the same
        -- person the higher id holds its place up to 1.5 s while the other goes
        -- the usual way; "sc-crowd-fighter" sorts above "sc-crowd-aa" and below
        -- "sc-crowd-zz".
        f.clock = f.clock + 5000
        put(player, ex + 6, ey + 6)
        put(fighter, ex - reach, ey)
        local beside = { ex - reach + 0.1, ey + 0.4 }
        put(low, beside[1], beside[2])
        snapshot.allies = { { actor = low }, { actor = fighter } }
        local function mutual(friend)
            return Combat.friendlyFireBlocked(fighter, enemy, { kind = "melee", allies = { friend } }) == true
                and Combat.friendlyFireBlocked(friend, enemy, { kind = "melee", allies = { fighter } }) == true
        end
        check(mutual(low), "C09a0 the fighter and its partner stand in each other's blow")
        fight(low)
        local stopsAtWait = stops
        local _, waiting, none = fight()
        check(waiting == "friendly_lane_pair_wait" and none == nil and stops > stopsAtWait,
            "C09 of two in each other's blow at the same person the higher id holds its place: " .. tostring(waiting))
        f.clock = f.clock + 700
        fight(low)
        local _, still = fight()
        check(still == "friendly_lane_pair_wait", "C09b within 1.5 s it still holds: " .. tostring(still))
        f.clock = f.clock + 900
        fight(low)
        local _, over, overMove = fight()
        check(over ~= "friendly_lane_pair_wait" and overMove and overMove.action == "combat_approach",
            "C09c after 1.5 s it goes the usual way: " .. tostring(over))
        -- C09d: the partner with the higher id holds; this fighter goes the usual way.
        f.clock = f.clock + 5000
        put(low, nil, nil)
        put(high, beside[1], beside[2])
        snapshot.allies = { { actor = high }, { actor = fighter } }
        check(mutual(high), "C09d0 the other partner stands in the same place")
        fight(high)
        local _, lower, lowerMove = fight()
        check(lower ~= "friendly_lane_pair_wait" and lowerMove and lowerMove.action == "combat_approach",
            "C09d the lower id goes the usual way: " .. tostring(lower))
        local _, upper = fight(high)
        check(upper == "friendly_lane_pair_wait", "C09d2 and the partner with the higher id holds: " .. tostring(upper))
        -- C09e: a partner not at this person lately (no fight for over 1 s) is
        -- not waited for.
        f.clock = f.clock + 5000
        put(high, nil, nil)
        put(low, beside[1], beside[2])
        snapshot.allies = { { actor = low }, { actor = fighter } }
        local _, idleFriend, idleMove = fight()
        check(idleFriend ~= "friendly_lane_pair_wait" and idleMove and idleMove.action == "combat_approach",
            "C09e a partner not fighting this person is not waited for: " .. tostring(idleFriend))
        -- C09f: once the partner has left its blow, the one holding swings.
        f.clock = f.clock + 5000
        fight(low)
        local _, again = fight()
        check(again == "friendly_lane_pair_wait", "C09f0 a new pairing holds again: " .. tostring(again))
        put(low, ex - reach, ey + 2.5)
        local _, clear, clearSwing = fight()
        check(clearSwing and clearSwing.action == "attack_melee" and clearSwing.target == enemy,
            "C09f once the partner has stepped out of its blow it swings: " .. tostring(clear))
        -- C09g: a partner in this fighter's blow but not the other way round
        -- (it stands in front, on the line) is not waited for.
        f.clock = f.clock + 5000
        put(low, ex - 0.4, ey)
        fight(low)
        check(Combat.friendlyFireBlocked(fighter, enemy, { kind = "melee", allies = { low } }) == true
                and not mutual(low), "C09g0 the partner in front is in the fighter's blow only")
        local _, oneWay = fight()
        check(oneWay ~= "friendly_lane_pair_wait", "C09g a partner it alone blocks is not waited for: " .. tostring(oneWay))
        put(low, nil, nil)
        snapshot.allies = {}
    end

    do
        -- C11 (0.27.473): a person moving off is out of reach before the blow
        -- lands; live, eight swings at an NPC lunging after the player landed at
        -- 1.0-1.35 m and struck nothing. The swing is judged from where the
        -- person will be (0.4 s ahead, at most 0.8 m) and the fighter keeps
        -- closing while that is out of reach.
        local _, rawReach = Combat.meleeRange(fighter, bat)
        check(reach + 0.7 > rawReach and reach - 0.1 > swingMin,
            "C11a0 a person 2 m/s off is out of the bat's reach at the blow: " .. tostring(reach) .. " " .. tostring(rawReach))
        local function moving(step)
            f.clock = f.clock + 5000
            enemy.worldX, enemy.worldY = ex, ey
            put(fighter, ex - (reach + 0.4), ey)
            fight()
            f.clock = f.clock + 200
            enemy.worldX = ex + step
            put(fighter, ex + step - (reach - 0.1), ey)
            return fight()
        end
        local _, leaving, follow = moving(0.4)
        check(leaving == "hostile_leaving_reach" and follow and follow.action == "combat_approach"
                and follow.target == enemy,
            "C11 a person moving off at 2 m/s is followed, not swung at: " .. tostring(leaving))
        local _, coming, comingSwing = moving(-0.4)
        check(comingSwing and comingSwing.action == "attack_melee",
            "C11b a person coming on is swung at: " .. tostring(coming))
        local _, slow, slowSwing = moving(0.04)
        check(slowSwing and slowSwing.action == "attack_melee",
            "C11c a person drifting off at 0.2 m/s is swung at: " .. tostring(slow))
        enemy.worldX, enemy.worldY = ex, ey
        f.clock = f.clock + 5000
    end

    do
        -- C12 (0.27.473): a person on the ground. A standing swing leaves
        -- every prone body out of its hit list; live, a shove floored an NPC
        -- and two companions swung 44 times over it for 30 s. The fighter
        -- swings at the floor anywhere within reach, as zombie fights do.
        f.clock = f.clock + 5000
        put(player, ex + 6, ey + 6)
        snapshot.allies = {}
        local hammer = f.item("Base.BallPeenHammer", "Weapon", { damage = 1.0, range = 1.0, minRange = 0.61 })
        hammer.getMinAngle = function() return 0.75 end
        fighter.inventory = f.inventory({ bat, gun, hammer })
        fighter.primary = hammer
        local hammerMin, hammerReach = Combat.meleeRange(fighter, hammer)
        local hammerSpacing = Combat.meleeSpacing(fighter, hammer)
        local stance = math.max(hammerSpacing.desired, hammerSpacing.nativeMinimum + 0.15)
        local nativeBefore = SC.NativeActions
        SC.NativeActions = nativeBefore or {}
        local native = SC.NativeActions
        local oldFloor = native.floorAttackAvailable
        native.floorAttackAvailable = function() return true end
        enemy.onFloor = true
        put(fighter, ex - (hammerMin - 0.1), ey)
        local _, close, closeMove = fight()
        check(closeMove and closeMove.action == "attack_melee" and closeMove.floorAttack == true
                and closeMove.groundedAttack == true and closeMove.target == enemy,
            "C12 a person on the ground under the swing band gets a floor swing: " .. tostring(close))
        put(fighter, ex - (hammerReach - 0.05), ey)
        local _, far, farMove = fight()
        check(farMove and farMove.action == "attack_melee" and farMove.floorAttack == true,
            "C12b at the edge of reach it gets a floor swing: " .. tostring(far))
        put(fighter, ex - (hammerReach + 0.3), ey)
        local _, beyond, beyondMove = fight()
        check(not (beyondMove and beyondMove.action == "attack_melee"),
            "C12c beyond reach it does not swing: " .. tostring(beyond))
        -- C12d (0.27.474): without the floor attack it holds over the body, as
        -- zombie fights do; a standing swing passes over anyone lying down.
        native.floorAttackAvailable = function() return false end
        put(fighter, ex - stance, ey)
        local _, standing, standingMove = fight()
        check(standingMove and standingMove.action == "ready_weapon",
            "C12d with no floor attack available it holds, facing the body: " .. tostring(standing))
        -- C12e: a person on its feet gets no floor swing.
        native.floorAttackAvailable = function() return true end
        enemy.onFloor = false
        put(fighter, ex - stance, ey)
        local _, upright, uprightMove = fight()
        check(uprightMove and uprightMove.action == "attack_melee" and uprightMove.floorAttack ~= true,
            "C12e a person on its feet gets a standing swing: " .. tostring(upright))
        native.floorAttackAvailable = oldFloor
        SC.NativeActions = nativeBefore
        fighter.inventory = f.inventory({ bat, gun })
        fighter.primary = bat
        f.clock = f.clock + 5000
    end

    SC.Commands.peek, SC.BanditsAdapter.relationship = old.peek, old.relation
    SC.BanditsAdapter.isAttacking, SC.GameplayUtil.move = old.attack, old.move
    SC.GameplayUtil.stop, SC.Factions.affiliation = old.stop, old.affiliation
    SC.Factions.isHostileBetween, SC.Registry.byId = old.hostile, old.byId
    SC.Factions.hostileTargetFor = old.hostileTarget
    Combat.clearSwingSpot = old.clearSwingSpot
    ZombRandFloat = oldRandom
    put(player, nil, nil)
    for _, value in ipairs({ fighter, bandit, mate, other1, other2, low, high }) do
        SC.Senses.reset(value)
        Combat.reset(value)
        SC.FactionBehavior.releaseActor(value)
        put(value, nil, nil)
    end
    for _, value in ipairs({ fighter, bandit, mate, other1, other2, person, enemy, low, high }) do
        local moving = value.square and value.square.moving or {}
        for index = #moving, 1, -1 do if moving[index] == value then table.remove(moving, index) end end
    end
    print("HUMAN_CROWD_MELEE_PASS checks=" .. tostring(checks))
end
