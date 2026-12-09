-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local Factions, Party, Allegiance = SC.Factions, SC.BanditRaidParty, SC.Allegiance
local checks, clock, activeCount, sight = 0, 400, 13, false
local live, tiles, woken = {}, {}, {}
local latestAction, latestMode, lastCancel, intake
local carrying = {}
local player = { x = 100, y = 100, z = 0, getPlayerNum = function() return 0 end }
local base = { id = "base-1", core = { x = 100, y = 100, z = 0 }, zones = {
    { kind = "area", x1 = 96, x2 = 104, y1 = 96, y2 = 104, z = 0 },
    { kind = "area", x1 = 107, x2 = 115, y1 = 98, y2 = 102, z = 0 },
} }
local camp = { id = "pine", archetype = "bandit_camp", lifecycle = "settled",
    bandit = { engagement = "unaware" }, house = { anchor = { x = 169, y = 100, z = 0 } },
    members = {} }
for index = 1, 4 do
    local id = "sc-" .. index
    camp.members[index] = { key = "member-" .. index, actorId = id, hibernated = true, snapshot = { id = id } }
end

local function check(okay, reason)
    checks = checks + 1
    assert(okay, "check " .. checks .. " failed: " .. reason)
end

function getGameTime()
    return { getWorldAgeHours = function() return clock end }
end

local function square(x, y, z)
    local key = tostring(x) .. ":" .. tostring(y) .. ":" .. tostring(z or 0)
    if not tiles[key] then
        tiles[key] = { x = x, y = y, z = z or 0, key = key,
            isOutside = function() return true end,
            isCanSee = function(self) return sight or self.exposed == true end }
    end
    return tiles[key]
end

SC.Config = { get = function(key) if key == "maxCompanions" then return 16 end end }
SC.GameplayUtil = {
    nowMs = function() return clock * 3600000 end,
    position = function(point) if point then return point.x, point.y, point.z end end,
    gridSquare = square,
    loadedSquare = function(point) return point and square(point.x, point.y, point.z) end,
    squareKey = function(point) return square(point.x, point.y, point.z).key end,
    distance = function(a, b) return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2+9*(a.z-b.z)^2) end,
    sameFloor = function(a, b) return a.z == b.z end,
    isDead = function(actor) return actor.dead == true end,
    nativeHealth = function(actor) return actor.health or 100 end,
    isSquareFree = function(tile) return tile ~= nil and not tile.blocked end,
    isClearActorSpawnSquare = function(tile) return tile and not tile.blocked end,
    canSee = function() return false end,
    call = function(value, name, ...)
        if value and type(value[name]) == "function" then return value[name](value, ...), true end
        return nil, false
    end,
    stop = function() return true end,
}
SC.BaseLife = { active = function() return base end }
SC.Registry = {
    byId = function(id) return live[id] end,
    living = function()
        local occupants = {}
        for index = 1, activeCount do occupants[index] = index end
        return occupants
    end,
}
SC.Navigation = { request = function(_, _, mode, route)
    latestAction, latestMode = route.action, mode
    return mode == "walk" or mode == "jog", "path_requested"
end }
Factions.wakeNightBandit = function(group, member, tile)
    check(Party.mayWake(group, member, tile, player), "wake gate accepts only the exact hidden stage")
    woken[#woken + 1] = { member = member, stage = tile, id = member.snapshot.id }
    member.waking = true
    return true
end
Factions.hibernateNightBandit = function(group, member)
    check(Party.includes(group, member), "native cleanup owns the exact returning member")
    live[member.actorId], member.hibernated = nil, true
    return true
end

local function completeWakes()
    for _, pending in ipairs(woken) do
        local point = pending.stage
        live[pending.id] = { actor = { x = point.x, y = point.y, z = point.z } }
        pending.member.waking, pending.member.hibernated = nil, false
    end
end

sight = true
local okay, reason = Party.start(camp, base, player, "scout", 1)
check(not okay and reason == "night_party_unseen_stage_unavailable", "native-visible stage is forbidden")
sight = false
camp.extortionCollection = {}
check(not Party.start(camp, base, player, "scout", 1), "a collector reservation prevents scout staging")
camp.extortionCollection = nil
check(Party.start(camp, base, player, "scout", 1) and Party.validate(camp), "one exact scout is claimed")
local household = { id = "home", archetype = "barricaded_household", lifecycle = "settled",
    house = { anchor = base.core } }
local collectionStarted, collectionReason = SC.FactionCollection.start(household, camp, player)
check(not collectionStarted and collectionReason == "collection_camp_busy",
    "a scout reservation prevents reciprocal extortion staging")
local scout = camp.nightParty
check(#scout.members == 1 and scout.target.x - 115 >= 25 and scout.target.x - 115 <= 35,
    "scout distance uses the nearest actual camp edge")
local prior = SC.GameplayUtil.loadedSquare(scout.target)
prior.exposed = true
check(Party.update(camp, base, player) == "pending" and #woken == 1 and woken[1].stage ~= prior,
    "newly visible stage is replaced before queueing")
check(Party.update(camp, base, player) == "pending" and #woken == 1, "duplicate scout wake is refused")
completeWakes()
check(Party.update(camp, base, player) == "arrived" and Party.activate(camp), "scout wakes on its record")
local scoutActor, scoutMember = Party.actorAt(camp, 1)
check(Party.quietMember(camp, scoutMember) and not Party.activeRaider(camp, scoutMember),
    "daylight scout never enters player-camp hostility policy")
check(Party.isAtLookout(camp)
    and Party.updateActor(scoutActor, player, camp, Party.intentFor(camp, scoutMember)) and latestAction == nil,
    "scout holds its authentic observation square")
scoutActor.x = scoutActor.x + 4
check(not Party.isAtLookout(camp)
    and Party.updateActor(scoutActor, player, camp, Party.intentFor(camp, scoutMember))
    and latestAction == "bandit_night_stage", "a displaced scout walks back to its exact lookout")
scoutActor.x = scout.target.x
check(Party.withdraw(camp) and Party.updateActor(scoutActor, player, camp, Party.intentFor(camp, scoutMember))
    and latestAction == "bandit_night_withdraw", "scout withdraws on normal actor navigation")
scoutActor.x = scoutActor.x + 17
check(Party.update(camp, base, player) == "returned" and not camp.nightParty,
    "hidden, temporarily woken scout returns by exact hibernation")

woken, activeCount = {}, 15
check(not Party.start(camp, base, player, "raid", 2), "raid requires two free actor slots")
woken, activeCount = {}, 13
camp.members[1].surrendered = true
check(Party.start(camp, base, player, "raid", 3) and Party.validate(camp), "three fit raid-capable actors are reserved")
local raid = camp.nightParty
check(not Party.includes(camp, camp.members[1]) and #raid.members == 3, "surrendered bandit stays behind")
for _, row in ipairs(raid.members) do
    check(row.stage.x - 115 >= 35 and row.stage.x - 115 <= 45 and row.stage.z == 0,
        "raider has a ground-level unseen stage 35–45 from the actual facing edge")
end
local second = raid.members[2]
local originalStage = second.stage
second.stage = raid.members[1].stage
check(not Party.validate(camp), "a cold save cannot claim two actors at the same stage")
second.stage = originalStage
check(Party.update(camp, base, player) == "pending" and #woken == 3, "queue exact roster once")
completeWakes()
local firstActor, firstMember = Party.actorAt(camp, 1)
local _, middleMember = Party.actorAt(camp, 2)
local oldMiddleId, oldFirstStage = middleMember.actorId, raid.members[1].stage
live[oldMiddleId], middleMember.hibernated = nil, true
SC.GameplayUtil.loadedSquare(originalStage).exposed = true
check(Party.update(camp, base, player) == "pending" and #woken == 4
    and woken[4].id == oldMiddleId and raid.members[2].stage ~= originalStage
    and live[firstMember.actorId].actor == firstActor and raid.members[1].stage == oldFirstStage,
    "a revealed second slot restages while the first actor remains exact")
completeWakes()
camp.nightParty = assert(SC.StableValue.copyStrict(raid))
check(Party.validate(camp) and Party.update(camp, base, player) == "arrived" and #woken == 4
    and Party.activate(camp), "cold roster preserves each original actor without another wake")
local raider, member = Party.actorAt(camp, 1)
check(Party.activeRaider(camp, member) and not Party.activeRaider(camp, camp.members[1]),
    "only enrolled active raiders belong to the camp attack")
local facts = { sourceExists = true, targetExists = true, sourceParty = true,
    targetAffiliation = { group = camp, member = member } }
check(not Allegiance.isHostile(facts), "ordinary camp defensive rules stay gated")
facts.playerCampRaid = true
check(Allegiance.isHostile(facts), "exact raider is attackable by party during active raid")
check(not Allegiance.isHostile({ sourceExists = true, targetExists = true, quietBandit = true,
    targetParty = true, sourceAffiliation = { group = camp, member = member } }),
    "passing scout does not target the player")

SC.BanditRaidLoot = { updateActor = function(actor) return actor == raider, "loot owner" end,
    cancel = function(actor) lastCancel = actor end,
    carrying = function(group, key) return group == camp and carrying[key] == true end,
    intake = function(actor) intake = actor return false, "moving to stash" end }
check(Party.updateActor(raider, player, camp, Party.intentFor(camp, member)), "active raider uses loot controller")
check(Party.withdraw(camp) and lastCancel ~= nil and not Party.activeRaider(camp, member),
    "withdraw ends exact raid hostility and cancels ongoing loot work")

-- A blow from the player's side: the struck raider remembers its attacker
-- for ten seconds and heads home at a run.
check(Party.updateActor(raider, player, camp, Party.intentFor(camp, member)) and latestMode == "walk",
    "an unhurried withdrawal walks")
check(not Party.noteAttack(camp, camp.members[1], player),
    "a bandit outside the party keeps no night-party attack memory")
check(Party.noteAttack(camp, member, player) and Party.attackers(camp, member)[player] == true,
    "the struck raider remembers who hit it")
check(Party.updateActor(raider, player, camp, Party.intentFor(camp, member)) and latestMode == "jog",
    "a raider who has just been hit heads home at a run")
local deadAttacker = { x = raider.x + 2, y = raider.y, z = 0, dead = true }
Party.noteAttack(camp, member, deadAttacker)
check(Party.attackers(camp, member)[deadAttacker] == nil, "a dead attacker is no longer answered")
clock = clock + 11 / 3600
check(Party.attackers(camp, member) == nil
        and Party.updateActor(raider, player, camp, Party.intentFor(camp, member)) and latestMode == "walk",
    "ten seconds after the last blow the raider walks again")
check(Party.badlyHurt({ health = 34 }) and not Party.badlyHurt({ health = 35 }) and not Party.badlyHurt(nil),
    "below 35 health a bandit counts as badly hurt")
raider.x, raider.y = camp.house.anchor.x, camp.house.anchor.y
camp.bandit.stash = { locator = camp.house.anchor, cargo = { { memberKey = member.key } } }
-- Older toll cargo is the camp's ordinary haul. It must not hold the party.
local raiderRow = Party.row(camp, member)
check(Party.updateActor(raider, player, camp, Party.intentFor(camp, member)) and intake == nil,
    "a raider with only older toll cargo does not wait at the stash for the raid")
carrying[member.key] = true
check(Party.update(camp, base, player) == "pending"
    and Party.updateActor(raider, player, camp, Party.intentFor(camp, member)) and intake == raider,
    "return keeps exact cargo attached while the bandit walks to its stash")
raider.x, intake = raider.x + 7, nil
check(Party.updateActor(raider, player, camp, Party.intentFor(camp, member)) and intake == raider,
    "stash delivery continues after leaving the camp anchor circle")
raider.x = camp.house.anchor.x
Party.update(camp, base, player)
check(raiderRow.returned ~= true, "a raider carrying this raid's haul stays until it is stored")
carrying[member.key] = nil
Party.update(camp, base, player)
check(raiderRow.returned == true, "once the haul is stored, older toll cargo does not keep the raider")
clock = clock + 2
check(Party.update(camp, nil, player) == "returned" and not camp.nightParty,
    "bounded return releases actor ownership even after the player camp is removed")
SC_TEST_REPORT = "BANDIT_RAID_PARTY_PASS checks=" .. checks
