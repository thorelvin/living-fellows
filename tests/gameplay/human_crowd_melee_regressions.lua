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
        if value == fighter then return commands end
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
        if value ~= fighter and value ~= bandit then return old.move(value, mode, options) end
        intents[value] = options
        return true, options.action
    end
    SC.GameplayUtil.stop = function(value, ...)
        if value ~= fighter and value ~= bandit then return old.stop(value, ...) end
        stops = stops + 1
        return true
    end

    local function put(value, x, y)
        value.worldX, value.worldY = x, y
        if Combat._friendMotion then Combat._friendMotion[value] = nil end
    end
    local function human(target)
        target = target or enemy
        return { actor = target, external = target == enemy and "bandits2" or nil, visible = true,
            x = target:getX(), y = target:getY(), z = target:getZ() }
    end
    local snapshot = { threats = {}, allies = {} }
    local function fight(who, target)
        who = who or fighter
        intents[who] = nil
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

    SC.Commands.peek, SC.BanditsAdapter.relationship = old.peek, old.relation
    SC.BanditsAdapter.isAttacking, SC.GameplayUtil.move = old.attack, old.move
    SC.GameplayUtil.stop, SC.Factions.affiliation = old.stop, old.affiliation
    SC.Factions.isHostileBetween, SC.Registry.byId = old.hostile, old.byId
    SC.Factions.hostileTargetFor = old.hostileTarget
    Combat.clearSwingSpot = old.clearSwingSpot
    put(player, nil, nil)
    for _, value in ipairs({ fighter, bandit, mate, other1, other2 }) do
        SC.Senses.reset(value)
        Combat.reset(value)
        SC.FactionBehavior.releaseActor(value)
        put(value, nil, nil)
    end
    for _, value in ipairs({ fighter, bandit, mate, other1, other2, person, enemy }) do
        local moving = value.square and value.square.moving or {}
        for index = #moving, 1, -1 do if moving[index] == value then table.remove(moving, index) end end
    end
    print("HUMAN_CROWD_MELEE_PASS checks=" .. tostring(checks))
end
