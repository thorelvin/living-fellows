-- SPDX-License-Identifier: MIT
-- Add-on API standoffs (0.27.471): the hooks in LF's real faction code. The
-- allegiance facts and target finder in SCFactions, the rule in
-- SCAllegiance, the hit handler, and SCFactionBehavior's standoff step and
-- chase distance. The standoff itself is a stand-in that reports a phase.
local SC = LivingFellows
local F, B, U = SC.Factions, SC.FactionBehavior, SC.GameplayUtil
local pursuitLeash = SC_TEST_CAPTURED_LOCALS.SCFactionBehavior.pursuitLeash
local checks = 0
local function check(value, message)
    checks = checks + 1
    assert(value, "standoff hook check " .. tostring(checks) .. ": " .. message)
end

local player = { id = "player", x = 0, y = 0, z = 0 }
function player:isDead() return false end
function getSpecificPlayer(index) if index == 0 then return player end end
function getPlayer() return player end
function getGameTime() return { getWorldAgeHours = function() return 10 end } end
local robber = { id = "sc-rob", x = 10, y = 0, z = 0 }
local friend = { id = "sc-friend", x = -30, y = 0, z = 0 }
local records = {
    ["sc-rob"] = { id = "sc-rob", actor = robber, recruited = false, source = "mod_a" },
    ["sc-friend"] = { id = "sc-friend", actor = friend, recruited = true },
}
SC.Registry = {
    byId = function(id) return records[id] end,
    snapshot = function() return { records["sc-rob"], records["sc-friend"] } end,
    living = function() return { robber, friend } end,
    idOf = function(actor) return actor and actor.id end,
}
U.idOf = function(actor) return type(actor) == "table" and actor.id or nil end
U.position = function(value) if value then return value.x, value.y, value.z end end
U.distance = function(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end
U.sameFloor = function(a, b) return (a.z or 0) == (b.z or 0) end
U.canSee = function(_, target) return not target.hidden end
U.isDead = function(actor) return actor == nil or actor.dead == true end
U.isValidActor = function(actor) return actor ~= nil and not actor.dead end
U.gridSquare = function(x, y, z) return { x = x, y = y, z = z or 0 } end
U.loadedSquare = function(position) return position and { x = position.x, y = position.y, z = position.z } end
local moves, navs, stops = {}, {}, 0
U.move = function(actor, mode, intent) moves[#moves + 1] = { actor = actor, mode = mode, intent = intent } return true, "moved" end
U.stop = function() stops = stops + 1 end
SC.Navigation = {
    interactionTargets = function(_, target) return { { x = target.x - 1, y = target.y, z = target.z } } end,
    requestAny = function(actor, targets, mode, intent)
        navs[#navs + 1] = { actor = actor, targets = targets, mode = mode, intent = intent }
        return true, "nav_any"
    end,
    request = function(actor, square, mode, intent)
        navs[#navs + 1] = { actor = actor, square = square, mode = mode, intent = intent }
        return true, "nav"
    end,
    cancel = function() end,
}

local phases, hits = {}, {}
local standoff = {
    phaseOf = function(subject) return phases[U.idOf(subject)] end,
    noteHit = function(attacker, target, current)
        hits[#hits + 1] = { attacker = attacker, target = target, player = current }
        return true
    end,
}
SC.AddonStandoff = standoff

-- Hostility ------------------------------------------------------------------

check(F.isHostileBetween(robber, player) == false, "an ordinary stranger is not hostile")
phases["sc-rob"] = "demanding"
check(F.isHostileBetween(robber, player) == false and F.isHostileBetween(player, robber) == false,
    "while the demand stands robber and player hold fire")
check(F.relationshipBetween(friend, robber) == "neutral" and F.isHostileBetween(friend, robber) == false,
    "a companion holds fire too")
check(F.hostileTargetFor(robber, player) == nil, "a robber picks no target before the fight")
phases["sc-rob"] = "attacking"
check(F.isHostileBetween(robber, player) == true and F.isHostileBetween(player, robber) == true,
    "once it is a fight robber and player are hostile")
check(F.isHostileBetween(friend, robber) == true and F.isHostileBetween(robber, friend) == true
    and F.relationshipBetween(friend, robber) == "hostile", "and companions join in")
local target = F.hostileTargetFor(robber, player)
check(target and target.actor == player, "the robber goes for the player")
friend.x = 8
target = F.hostileTargetFor(robber, player)
check(target and target.actor == friend, "or a nearer companion")
phases["sc-rob"] = "grudge"
check(F.isHostileBetween(robber, player) == true, "a grudge is hostile too")
phases["sc-rob"] = "paid"
check(F.isHostileBetween(robber, player) == false and F.hostileTargetFor(robber, player) == nil,
    "a robber who was paid holds fire")
phases["sc-rob"] = nil
check(F.isHostileBetween(friend, robber) == false, "a robber walking off is no target")
local threat
phases["sc-rob"] = "attacking"
friend.x = -30
threat = B.standoffThreat(robber, player)
check(threat and threat.actor == player and threat.visible == true, "the faction threat memory sees the player")
phases["sc-rob"] = "demanding"
check(B.standoffThreat(robber, player) == nil, "and nothing before the fight")

-- The hit handler ---------------------------------------------------------------

F.onWeaponHitCharacter(player, robber, nil, 1)
check(#hits == 1 and hits[1].attacker == player and hits[1].target == robber and hits[1].player == player,
    "a blow on a robber reaches the standoff")
SC.AddonStandoff = nil
F.onWeaponHitCharacter(player, robber, nil, 1)
check(#hits == 1, "without the standoff module the handler carries on")
SC.AddonStandoff = standoff

-- Faction behaviour ----------------------------------------------------------------

check(pursuitLeash({ standoff = true }) == SC.Config.get("banditFactionPursuitLeash")
    and pursuitLeash({}) == SC.Config.get("factionPursuitLeash"), "robbers chase as far as a camp's bandits")
local scene = { id = "lf-standoff:1:1", standoff = true,
    members = { { key = "sc-rob", actorId = "sc-rob", role = "leader" } },
    bandit = { engagement = "demanding" },
    house = { anchor = { x = 10, y = 0, z = 0 }, bounds = { x1 = 10, y1 = 0, x2 = 10, y2 = 0 } } }
SC.BanditEncounter = { lastPoint = function() return nil end, speaker = function() return robber end }
local okay, reason = B.standoffStep(robber, player, scene, "approach")
check(okay and #navs == 1 and navs[1].intent.action == "bandit_toll_approach" and navs[1].targets[1].x == player.x - 1,
    "approach walks to a spot beside the player")
robber.x = 20
okay = B.standoffStep(robber, player, scene, "home")
check(okay and navs[2].intent.action == "faction_return_home" and navs[2].square.x == 10, "home walks back to where it began")
okay = B.standoffStep(robber, player, scene, "search", { x = 5, y = 0, z = 0 })
check(okay and navs[3].intent.action == "faction_search_last_seen" and navs[3].mode == "jog",
    "search jogs to the last seen point")
okay, reason = B.standoffStep(robber, player, scene, "parley")
check(okay and moves[#moves].intent.action == "face_alert" and moves[#moves].intent.facingTarget == player,
    "parley faces the player with the weapon ready")
okay = B.standoffStep(robber, player, scene, "fight", { actor = player, x = 3, y = 0, z = 0, visible = false })
check(okay and navs[#navs].intent.action == "faction_search_last_seen", "an unseen threat is searched for")
local tolled
SC.BanditToll = { update = function(actor, group, current, intent) tolled = { actor, group, current, intent } return true, "t" end }
okay = B.standoffStep(robber, player, scene, "toll", { mode = "bandit_collect_toll" })
check(okay and tolled[2] == scene and tolled[4].mode == "bandit_collect_toll", "the pickup runs LF's toll step")
okay, reason = B.standoffStep(robber, player, scene, "dance")
check(okay == false and reason == "standoff_mode_unknown", "an unknown step is refused")

assert(checks == 23, "standoff hook checks ran: " .. checks)
