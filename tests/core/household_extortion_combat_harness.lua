-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local U, Factions, Behavior = SC.GameplayUtil, SC.Factions, SC.FactionBehavior
local checks, clock = 0, 1000
local stage, urgent, hidden, blockLine = "approach", false, nil, false
local attacks, moves, cancelled, lines = {}, {}, {}, {}
local melee = { isRanged = function() return false end }
local firearm = { isRanged = function() return true end }

local function check(value, message)
    checks = checks + 1
    assert(value, "extortion combat check " .. checks .. ": " .. message)
end

local function group(id, archetype, x1, x2)
    return { id = id, archetype = archetype, standing = "Tolerated", lifecycle = "settled",
        members = {}, jobs = {}, house = { bounds = { x1 = x1, x2 = x2, y1 = 100, y2 = 110 },
            anchor = { x = (x1 + x2) / 2, y = 105, z = 0 } } }
end

local house = group("household-exact", "barricaded_household", 99, 102)
local camp = group("collectors-exact", "bandit_camp", 198, 203)
camp.standing, camp.lifecycle = "Hostile", "hostile"
camp.bandit = { engagement = "unaware", patrolMemberKey = nil }
local third = group("third-household", "barricaded_household", 97, 99)
local records, actors, affiliations = {}, {}, {}

local function actor(id, x, group, weapon, recruited)
    local value = { id = id, x = x, y = 105, z = 0, weapon = weapon,
        isDead = function(self) return self.dead == true end,
        getPrimaryHandItem = function(self) return self.weapon end }
    records[id] = { id = id, actor = value, runtime = {}, recruited = recruited,
        factionId = group and group.id or nil }
    actors[#actors + 1] = records[id]
    if group then
        local member = { key = id, actorId = id, alive = true, role = "leader" }
        group.members[#group.members + 1] = member
        affiliations[value] = { factionId = group.id, group = group, member = member, role = member.role }
    end
    return value
end

local collector = actor("collector", 101.7, camp, melee)
local otherCollector = actor("other_collector", 106, camp, melee)
local bystandingBandit = actor("camp_bystander", 100.6, camp, melee)
local resident = actor("resident", 100, house, melee)
local neighbour = actor("neighbour", 100.5, third, melee)
local companion = actor("party_companion", 101.6, nil, melee, true)
local player = actor("local_player", 101.5, nil, nil)
local snapshot = { threatCount = 0 }
local roster = { collector = true, other_collector = true }

function getTimestampMs() return clock end
function getSpecificPlayer() return player end
Factions.affiliation = function(subject) return affiliations[subject] end
Factions.markDiscovered = function() end
SC.Registry = { byId = function(id) return records[id] end, snapshot = function() return actors end }
U.idOf = function(subject) return subject and subject.id or nil end
U.isStayWithMeNpc = function() return false end
U.isBanditsNpc = function() return false end
U.isALifeNpc = function() return false end
U.isValidActor = function(subject) return subject and not subject.dead end
U.isDead = function(subject) return subject == nil or subject.dead == true end
U.canSee = function(_, target) return target ~= hidden end
U.gridSquare = function(x, y, z) return { x = x, y = y, z = z } end
U.loadedSquare = function(at) return at end
U.move = function(subject, _, intent)
    attacks[#attacks + 1] = { actor = subject, intent = intent }
    return true, intent.action
end
U.stop = function() return true end
U.say = function(subject, line)
    lines[#lines + 1] = { actor = subject, line = line }
    return true
end
SC.Navigation = {
    cancel = function(subject, reason) cancelled[subject] = reason end,
    request = function(subject, target, _, intent)
        moves[#moves + 1] = { actor = subject, target = target, action = intent.action }
        return true, intent.action
    end,
}
local lane
SC.Combat = {
    meleeRange = function() return 0.25, 2.1 end,
    friendlyFireBlocked = function(_, target, context)
        lane = { target = target, liveFirearm = context.liveFirearm, player = context.player }
        return blockLine
    end,
}
SC.FactionLife = {
    urgentIntent = function(subject)
        if subject == resident and urgent then return { mode = "life_laid_up", priority = 79 } end
    end,
}
local function opponent(group, member)
    if stage ~= "fighting" or not member then return nil end
    if group == camp and roster[member.key] then return house end
    if group == house then return camp end
end
SC.FactionExtortion = {
    raidOpponent = opponent,
    activeRaid = function(leftGroup, rightGroup, left, right)
        return opponent(leftGroup, left) == rightGroup and opponent(rightGroup, right) == leftGroup
    end,
    householdIntent = function(subject)
        if subject == resident and (stage == "paying" or stage == "fighting") then
            return { mode = "extortion_handover", priority = 64 }
        end
    end,
    updateHouseholdActor = function(subject, subjectPlayer, group, intent)
        check(subject == resident and subjectPlayer == player and group == house
            and intent.mode == "extortion_handover", "handover reaches the exact household actor")
        return true, "handover_checked"
    end,
}
SC.FactionCollection = {
    intentFor = function(group, member)
        if group == camp and roster[member.key] and stage ~= "closed" then
            return { mode = stage == "returning" and "collection_return" or "collection_approach",
                priority = 68 }
        end
    end,
    updateActor = function(subject, subjectPlayer, group, intent)
        check(subject == collector and subjectPlayer == player and group == camp,
            "collection movement uses its own actor and exact camp")
        return true, intent.mode
    end,
}
SC.BanditEncounter = {
    advance = function(group)
        return group.bandit.engagement, true
    end,
    pause = function(group) group.pausedForZombies = true end,
}

local function want(subject, mode, sensing)
    local intent = Behavior.intentFor(subject, player, sensing or snapshot)
    check(intent and intent.mode == mode,
        subject.id .. " expected " .. mode .. " got " .. tostring(intent and intent.mode))
    return intent
end

check(not Factions.isHostileBetween(collector, resident, player)
    and not Factions.isHostileBetween(resident, collector, player),
    "ordinary collection has no combat allegiance")
check(Factions.isHostileBetween(collector, player, player)
    and not Factions.isHostileBetween(player, collector, player),
    "preexisting bandit versus player facts are directional")
local walking = want(collector, "collection_approach")
check(not Behavior.humanThreatFor(collector, player),
    "collection movement does not adopt a nearby ordinary player target")
check(Behavior.update(collector, player, {}, walking), "native collection dispatcher receives the approach")
want(bystandingBandit, "bandit_parley")
stage = "paying"
local handover = want(resident, "extortion_handover")
check(Behavior.update(resident, player, {}, handover), "physical handover dispatches")
urgent = true
want(resident, "life_laid_up")
urgent = false

stage = "fighting"
check(Factions.isHostileBetween(collector, resident, player)
    and Factions.isHostileBetween(resident, collector, player),
    "temporary hostility is two-way")
check(not Factions.isHostileBetween(bystandingBandit, resident, player)
    and not Factions.isHostileBetween(resident, bystandingBandit, player)
    and not Factions.isHostileBetween(neighbour, collector, player),
    "uninvolved camp members and other households stay outside the fight")
check(Factions.areAlliesBetween(collector, bystandingBandit, player)
    and Factions.isProtectedBetween(companion, resident, player)
    and not Factions.isHostileBetween(companion, collector, player),
    "collection leaves same camp and player diplomacy intact")
check(Factions.firearmTargetProtected(collector, player, player)
    and Factions.firearmTargetProtected(collector, companion, player)
    and Factions.firearmTargetProtected(collector, neighbour, player)
    and not Factions.firearmTargetProtected(collector, resident, player),
    "native projectile protection covers party and third-party bystanders")
local surrendering = affiliations[otherCollector].member
surrendering.surrendered = true
check(not Factions.isHostileBetween(resident, otherCollector, player)
    and not Factions.isHostileBetween(otherCollector, resident, player),
    "a surrendered collector is excluded in both directions")
surrendering.surrendered = nil
local incoming = want(collector, "extortion_raid_combat")
local defence = want(resident, "extortion_raid_combat")
check(incoming.humanThreat.actor == resident and defence.humanThreat.actor == collector,
    "raid contacts ignore the closer player and uninvolved bandit")
Behavior.reset(resident)
hidden, otherCollector.x = collector, 126
want(resident, "extortion_handover")
hidden, otherCollector.x = nil, 106
check(Behavior.humanThreatFor(collector, player).actor == resident
    and Behavior.humanThreatFor(resident, player).actor == collector,
    "perception also scopes contacts to the active pair")
check(Behavior.update(collector, player, {}, incoming)
    and attacks[#attacks].intent.target == resident
    and attacks[#attacks].intent.action == "attack_melee",
    "the distant camp leash does not prevent native attacks at the household")
check(Behavior.update(resident, player, {}, defence)
    and attacks[#attacks].intent.target == collector,
    "household defence uses the same native attack")
check(Behavior.updateHumanCombat(collector, player, {}, { actor = player, visible = true }, snapshot)
    and attacks[#attacks].intent.target == resident,
    "a generic queued player contact cannot replace the collection fight")

resident.x, collector.weapon = 97.8, firearm
local firearmIntent = want(collector, "extortion_raid_combat")
blockLine = true
local before = #attacks
local blocked, reason = Behavior.update(collector, player, {}, firearmIntent)
check(blocked and reason == "friendly_in_attack_lane" and #attacks == before
    and lane.player == player and lane.liveFirearm == true,
    "the normal firearm lane veto includes live bystanders")
blockLine = false
check(Behavior.update(collector, player, {}, firearmIntent)
    and attacks[#attacks].intent.action == "attack_firearm",
    "a clear lane uses native firearm action")
want(collector, "zombie_defense", { threatCount = 2 })
want(resident, "zombie_defense", { threatCount = 2 })
check(camp.pausedForZombies, "zombie defence retains ordinary priority")

hidden, clock = resident, clock + 500
local search = want(collector, "extortion_raid_combat")
check(not search.humanThreat.visible and search.humanThreat.actor == resident,
    "brief LOS loss keeps only the raid's own last-seen contact")
check(Behavior.update(collector, player, {}, search)
    and moves[#moves].action == "faction_search_last_seen",
    "lost sight uses the normal companion world route")
resident.x = 80
want(collector, "collection_approach")
resident.x, hidden, stage = 100, nil, "returning"
check(not Factions.isHostileBetween(collector, resident, player)
    and not Factions.isHostileBetween(resident, collector, player)
    and Factions.firearmTargetProtected(collector, resident, player),
    "ending the collection clears pair hostility and native damage authorization")
before = #attacks
local handled, stale = Behavior.update(collector, player, {}, incoming)
check(handled and stale == "extortion_fight_ended" and #attacks == before
    and cancelled[collector] == "extortion_fight_ended",
    "already selected raid combat cannot dispatch a stale attack")
local returning = want(collector, "collection_return")
check(Behavior.update(collector, player, {}, returning), "collection yields to its real homeward route")
stage = "closed"
want(collector, "bandit_parley")

local speechTopics = { "faction.extortion.afraid", "faction.extortion.due", "faction.extortion.paid",
    "faction.extortion.refused", "faction.extortion.released", "faction.bandit.collection",
    "faction.bandit.collection_paid" }
for _, topic in ipairs(speechTopics) do
    local pool = SC.Dialogue._poolForTests(topic)
    check(pool and #pool.common == 12, topic .. " has twelve authored choices")
    for _, line in ipairs(pool.common) do
        if type(line) == "table" then
            check(line.clean and line.clean ~= line[1], topic .. " rough line has a clean variant")
        end
    end
end
-- Thanks are spoken after the reward is taken or waived, so none may still
-- invite the player to collect it. Households have no children.
local function linesOf(topic)
    local result = {}
    for _, line in ipairs(SC.Dialogue._poolForTests(topic).common) do
        result[#result + 1] = string.lower(type(line) == "table" and line[1] or line)
        if type(line) == "table" and line.clean then result[#result + 1] = string.lower(line.clean) end
    end
    return result
end
local thanks = linesOf("faction.extortion.thanks")
check(#thanks == 8, "the camp thanks keep eight authored choices")
for _, line in ipairs(thanks) do
    check(not line:find("cupboard", 1, true) and not line:find("come see", 1, true)
        and not line:find("come pick", 1, true) and not line:find("aside for you", 1, true),
        "a thank-you after the payout never invites the player to collect it: " .. line)
end
for _, topic in ipairs(speechTopics) do
    for _, line in ipairs(linesOf(topic)) do
        check(not line:find("little ones", 1, true) and not line:find("kids", 1, true)
            and not line:find("children", 1, true), topic .. " names no children: " .. line)
    end
end
check(Behavior.sayExtortion(collector, camp, "bandit_collection",
    { player = player, itemLabel = "canned food" })
    and lines[#lines].actor == collector and lines[#lines].line:find("canned food", 1, true),
    "collection speech names the actual resource through its collector")
check(Behavior.sayExtortion(nil, house, "extortion_afraid", { player = player })
    and lines[#lines].actor == resident, "household testimony uses its real resident")
player.x = 118
check(not Behavior.sayExtortion(collector, camp, "bandit_collection", { player = player }),
    "overheard collection speech respects its audible range")
player.x, player.z = 101.5, 1
check(not Behavior.sayExtortion(collector, camp, "bandit_collection", { player = player }),
    "overheard dialogue stays on its audible floor")

print("HOUSEHOLD_EXTORTION_COMBAT_PASS checks=" .. checks)
