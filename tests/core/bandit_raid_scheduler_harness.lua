-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local Raids, Encounter = SC.BanditRaids, SC.BanditEncounter
local checks = 0
local function check(ok, detail)
    checks = checks + 1
    assert(ok, "bandit raid schedule check " .. checks .. ": " .. detail)
end

local now, t, wall, speed = 239.5, 13, 0, 1
local partyState, alarm, spotted, said, startCount = "pending", nil, false, 0, 0
local alarmSpeech, requiredSize, defenders, done = 0, 3, 0, false
local area = {kind = "area", x1 = 93, x2 = 107, y1 = -7, y2 = 7}
local base = {id = "base-1", core = {x = 100, y = 0, z = 0}, zones = {area}}
local player = {x = 138, y = 0, z = 0}
local camp = {id = "bandit-raid-fixture", archetype = "bandit_camp", bandit = {engagement = "unaware"},
    house = {anchor = {x = 0, y = 0, z = 0}}, members = {
        {key = "one", alive = true}, {key = "two", alive = true}, {key = "three", alive = true}, }}
local actors = {{x = 51,y = 0,z = 0}, {x = 54,y = 0,z = 0}, {x = 57,y = 0,z = 0}}
local starts, withdrawals = {}, 0
local atLookout = true
local startHeard, startSpeakers = false, {}
local lastDiagnostic

function getGameTime()
    return {getWorldAgeHours = function() return now end, getTimeOfDay = function() return t end}
end
function getGameSpeed() return speed end
local function distSq(a,b)
    if not a or not b then return math.huge end
    return (a.x-b.x)^2 + (a.y-b.y)^2
end
SC.GameplayUtil = {
    position = function(v) if v then return v.x,v.y,v.z end end,
    distanceSq = distSq, distance = function(a,b) return math.sqrt(distSq(a,b)) end,
    call = function(object,key) if object and type(object[key]) == "function" then return object[key](object),true end end,
    nowMs = function() return wall end,
    stableHash = function() return 12 end,
    isDead = function(actor) return actor.dead == true end,
    diagnostic = function(_, _, message) lastDiagnostic = message end,
}
SC.BaseLife = {active = function() return base end}
SC.BaseAlert = {
    peek = function() return alarm end,
    warnScout = function(_,actor) if spotted then said = said + 1 return actor == actors[1] end return false end,
    raidDefendersVisible = function() return defenders end,
    sayRaid = function(actor,_,kind)
        if kind == "retreat" then alarmSpeech = alarmSpeech + 1 return true end
        if kind == "start" and startHeard then startSpeakers[#startSpeakers + 1] = actor return true end
        return false
    end,
}
SC.Factions = {
    isActiveGroup = function(group) return group and group.lifecycle ~= "destroyed" end,
    memberIsPresent = function(member) return member and member.alive ~= false and not member.away end,
}
SC.BanditRaidParty = {
    start = function(group,playerBase,_,kind,count)
        starts[#starts+1] = count
        startCount = startCount + 1
        if kind == "raid" and count > requiredSize then return false, "night_party_actor_cap" end
        local members = {}
        for index = 1,count do members[index] = {key = group.members[index].key} end
        group.nightParty = {kind = kind, phase = "outbound", baseId = playerBase.id,
            members = members, loot = {count = 0}}
        return true, kind .. "_started"
    end,
    update = function(group)
        if group.nightParty and group.nightParty.phase == "returning" then
            group.nightParty = nil
            return "returned"
        end
        return partyState
    end,
    activate = function(group) group.nightParty.phase = "active" return true end,
    actorAt = function(group,index) return actors[index],group.members[index] end,
    isAtLookout = function() return atLookout end,
    badlyHurt = function(actor) return actor.hurt == true end,
    withdraw = function(group)
        if group.nightParty then
            withdrawals = withdrawals + 1
            group.nightParty.phase = "returning"
        end
    end,
}
SC.BanditRaidLoot = {finished = function() return done end}

check(Raids.validate(camp), "earlier saves with no raid state are still valid")
check(not Raids.pulse(camp,player,wall) and startCount == 0, "world age must be at least ten days")
now = 240
alarm = {level = "fall_back"}
check(not Raids.pulse(camp,player,wall) and startCount == 0, "an existing fall back blocks new scouting")
alarm = nil
camp.members[2].away, camp.members[3].away = true,true
check(not Raids.pulse(camp,player,wall) and startCount == 0, "the bandit camp needs two eligible members")
camp.members[2].away, camp.members[3].away = nil,nil
camp.house.anchor.x = -1
check(not Raids.pulse(camp,player,wall) and startCount == 0, "a camp beyond 100 meters may not scout")
camp.house.anchor.x = 0
check(Raids.pulse(camp,player,wall) and startCount == 1 and camp.nightParty.kind == "scout"
    and #camp.nightParty.members == 1, "only one scout starts in daylight even with the player outside raid range")
check(Raids.validate(camp) and not Raids.pulse(camp,player,1200), "approach is durable and cannot skip physical arrival")
partyState = "arrived"
check(not Raids.pulse(camp,player,5000) and camp.bandit.scout.phase == "observe"
    and camp.bandit.scout.remainingMs >= 60000 and said == 0, "unseen scout starts a bounded lookout")
speed, spotted = 0,true
Raids.pulse(camp,player,10000)
check(camp.bandit.scout.remainingMs >= 60000, "pause does not age the lookout")
local remaining = camp.bandit.scout.remainingMs
speed, atLookout = 1,false
Raids.pulse(camp,player,15000)
check(camp.bandit.scout.remainingMs == remaining, "a scout displaced from its lookout does not run down the clock")
atLookout = true
Raids.pulse(camp,player,20000)
check(said == 1 and camp.bandit.scout.warned, "a scout warning fires once when it can actually be said")
for tick = 5,22 do
    wall = tick*5000
    Raids.pulse(camp,player,wall)
    if not camp.bandit.scout then break end
end
local raid = camp.bandit.raid
check(not camp.bandit.scout and said == 1 and raid.phase == "waiting"
    and raid.nightHour == 250 and raid.postponed == 0 and withdrawals == 1,
    "the observed or unseen scout leaves and schedules the first eligible night")

now,t = 249.999,22.999
check(not Raids.pulse(camp,player,wall+1) and startCount == 1, "party cannot start before 23:00")
now,t = 250,23
check(not Raids.pulse(camp,player,wall+2) and raid.phase == "waiting" and startCount == 1,
    "an away player never starts a party and can still come home in that window")
now,t = 255,4
check(Raids.pulse(camp,player,wall+3) and raid.postponed == 1 and raid.nightHour == 274,
    "one missed night postpones once at 04:00")
now,t = 274,23
alarm = {level="fall_back"}
player.x = 137
check(not Raids.pulse(camp,player,wall+4) and startCount == 1, "an active fall back blocks the raid")
requiredSize, alarm = 2,nil
check(Raids.pulse(camp,player,wall+5001) and raid.phase == "staging"
    and starts[2] == 3 and starts[3] == 2, "three-stage cap safely retries with the two-member minimum")
check(not Raids.mayRaid(camp,base,player) and Raids.validate(camp), "staged actors cannot take supplies")
check(Raids.pulse(camp,player,wall+5002) and raid.phase == "active" and Raids.mayRaid(camp,base,player)
    and raid.lastRaidHour == now and Raids.validate(camp), "exact arrival activates raid in the night window")
player.x = 138
check(not Raids.mayRaid(camp,base,player), "out of range disables acquisition immediately")
player.x = 137
t = 4
check(not Raids.mayRaid(camp,base,player), "daylight prohibits taking marked items")
t = 23
defenders = 2
check(Raids.pulse(camp,player,wall+5003) and not raid.phase and camp.bandit.engagement == "unaware"
    and alarmSpeech == 1 and not Raids.mayRaid(camp,base,player)
    and lastDiagnostic:find("withdraw=unsafe loot=0", 1, true),
    "two visible defenders make the party leave without implying a successful raid")

local function activeRaid()
    camp.nightParty = {kind = "raid", baseId = base.id, phase = "active", members = {{key="one"},{key="two"}},
        loot = {count=0}}
    raid.phase, raid.baseId, raid.nightHour, raid.lastRaidHour, raid.postponed = "active",base.id,now,now,0
end
defenders = 1
activeRaid()
camp.members[2].alive = false
check(Raids.pulse(camp,player,wall+5004) and not raid.phase, "loss of one raider aborts acquisition")
camp.members[2].alive = true
activeRaid()
camp.nightParty.loot.count, done = 1,true
check(Raids.pulse(camp,player,wall+5005) and camp.bandit.engagement == "grudge"
    and camp.bandit.grudgeUntilHour == now + 72 and Encounter.validate(camp),
    "actual stolen stock establishes a durable grudge using the existing encounter schema")

done = false
activeRaid()
actors[1].hurt = true
check(Raids.pulse(camp,player,wall+5006) and not raid.phase, "a badly hurt raider turns the raid for home")
actors[1].hurt = nil
-- The start line is spoken on the way in, so only a raider still outside
-- the camp may say it; once they are all at the fence it is dropped.
startHeard = true
activeRaid()
raid.announcedStart = nil
actors[1].x, actors[2].x = 100, 102
check(not Raids.pulse(camp,player,wall+5007) and raid.phase == "active" and #startSpeakers == 0
    and raid.announcedStart == nil, "raiders already inside the camp never say the setting-out line")
actors[2].x = 80
check(not Raids.pulse(camp,player,wall+5008) and startSpeakers[1] == actors[2] and raid.announcedStart == true
    and Raids.validate(camp), "a raider still outside says it, even with a nearer one already inside")
Raids.pulse(camp,player,wall+5009)
check(#startSpeakers == 1, "the start line is said once")
startHeard, actors[1].x, actors[2].x = false, 51, 54
defenders = 2
check(Raids.pulse(camp,player,wall+5010) and not raid.phase, "the start-line raid ends normally")
defenders = 1
done, t = false,12
now = now+119.99
check(not Raids.pulse(camp,player,wall+15006) and not camp.bandit.scout,
    "the five-day raid cooldown is effective across subsequent daylight")
now,t = 500,23
raid.phase, raid.baseId, raid.nightHour, raid.postponed = "waiting",base.id,now,0
player.x = 200
now,t = 577,4
check(Raids.pulse(camp,player,wall+15007) and not raid.phase and not camp.nightParty, "three postponed nights end with cancellation")
raid.phase, raid.baseId, raid.nightHour, raid.postponed = "waiting",base.id,500,-1
check(not Raids.validate(camp), "impossible night attempts are rejected on load")
raid.phase, raid.baseId, raid.nightHour, raid.postponed = "active",base.id,500,0
check(not Raids.validate(camp) and not Raids.mayRaid(camp,base,player),
    "an active saved schedule cannot acquire supplies without the same exact active party")
now,t = 648,23
raid.phase, raid.baseId, raid.nightHour, raid.postponed = "waiting",base.id,now,0
player.x = 137
check(Raids.pulse(camp,player,wall+25008) and raid.phase == "staging",
    "the staged-away case first schedules an exact outbound raid party")
player.x = 138
check(Raids.pulse(camp,player,wall+25009) and raid.phase == "waiting"
    and raid.nightHour == 672 and raid.postponed == 1 and camp.nightParty.phase == "returning"
    and raid.lastRaidHour < now and Raids.validate(camp),
    "leaving during staging withdraws the party and postpones the next attempt without counting a raid")
player.x = 137
check(not Raids.pulse(camp,player,wall+25010) and camp.nightParty == nil and raid.phase == "waiting",
    "returning immediately does not repeat staging on the same night")
now = 672
check(Raids.pulse(camp,player,wall+30011) and raid.phase == "staging",
    "the postponed raid can stage again on the next night")

raid.phase, raid.baseId, raid.nightHour, raid.postponed = nil,nil,nil,nil
check(not Raids.validate(camp), "an orphaned outbound raid is not a valid saved party")
camp.nightParty = {kind = "scout", phase = "active", baseId = base.id}
check(not Raids.validate(camp), "an orphaned scout cannot hold its camp slot after load")
camp.nightParty.phase = "returning"
check(Raids.validate(camp), "withdrawal needs no ongoing scout or raid schedule")
print("BANDIT_RAID_SCHEDULE_PASS checks=" .. checks)
