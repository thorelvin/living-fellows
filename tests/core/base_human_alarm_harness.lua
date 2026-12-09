-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local Alert, dialogue = SC.BaseAlert, SC.Dialogue
local clock, checks, reads = 1000, 0, 0
local rows, actors, duty, spoken = {}, {}, {}, {}
local refuseSpeech = false

local function check(value, message)
    checks = checks + 1
    assert(value, "base human alarm check " .. checks .. ": " .. message)
end

local function actor(id, x, y, z)
    local value = { id = id, x = x, y = y, z = z or 0, blind = {} }
    function value:isAsleep() return self.asleep == true end
    actors[id] = value
    return value
end

local function register(value, recruited, factionId)
    rows[#rows + 1] = { id = value.id, actor = value, recruited = recruited, factionId = factionId }
    return rows[#rows]
end

local base = { id = "home", core = { x = 10, y = 10, z = 0 },
    zones = { { kind = "area", x1 = 0, x2 = 20, y1 = 0, y2 = 20, z = 0 } },
    settings = { defense = "rotation" } }
local player = actor("player", 10, 10)
local watch = actor("watch", 18, 10)
local helper = actor("helper", 16, 10)
local outsider = actor("outsider", 17, 10)
local first = actor("first", 29, 10)
local second = actor("second", 23, 11)
local third = actor("third", 24, 10)
first.hostile, second.hostile, third.hostile = true, true, true
duty = { watch.id, helper.id }
register(watch, true)
register(helper, true)
register(outsider, false, "household")
register(first, false, "hostile")
register(first, false, "hostile")
register(second, false, "hostile")
local lastEnemy = register(third, false, "hostile")
SC.Registry = { snapshot = function() reads = reads + 1; return rows end }
SC.GameplayUtil = {
    config = function() return nil end, nowMs = function() return clock end,
    position = function(value) if value then return value.x, value.y, value.z end end,
    idOf = function(value) return value and value.id end,
    resolveActor = function(id) return actors[id] end,
    squareOf = function(value) return value end,
    isValidActor = function(value) return value and not value.dead end,
    isDead = function(value) return not value or value.dead == true end,
    isZombie = function(value) return value.walker == true end,
    canSee = function(source, target)
        return not source.blind[target.id] and (source.z or 0) == (target.z or 0)
    end,
    call = function(object, method, ...)
        if object and type(object[method]) == "function" then return object[method](object, ...), true end
        return nil, false
    end,
}
SC.BaseLife = {
    active = function() return base end, dutyResidentIds = function() return duty end,
    guardStatus = function(id) return id == watch.id end,
}
SC.Factions = { isHostileBetween = function(source, target)
    return source == watch and target.hostile == true
end }
SC.Medical = { isDowned = function(value) return value.downed == true end }
SC.Dialogue = {
    say = function(actor, topic, _, arguments)
        if refuseSpeech then return false end
        spoken[#spoken + 1] = { actor = actor, topic = topic, args = arguments }
        return true
    end,
}

local commands = { recruited = true, order = "base_duty" }
local function see(person, walkers)
    return { valid = true, threats = walkers or {},
        humanThreat = person and { actor = person, visible = true } or nil }
end
local function observe(snapshot)
    return Alert.observe(watch, player, snapshot, commands, clock)
end
local function advance() clock = clock + 450 end
local function heard(topic)
    for _, row in ipairs(spoken) do if row.topic == topic then return row end end
end

check(not observe(see(nil)) and reads == 0 and Alert.peek() == nil,
    "quiet camp adds no human roster read")
check(not observe({ threats = {}, humanThreat = { actor = first, visible = false } }) and reads == 0,
    "remembered contact cannot start a new alarm scan")

second.dead = true
lastEnemy.runtime = { inactive = true }
first.x = 29.1
check(not observe(see(first)) and Alert.peek() == nil,
    "a hostile outside the exact camp alert margin is ignored")
first.x, first.z = 29, 1
advance()
check(not observe(see(first)), "a hostile on another floor is ignored")
first.z, first.hostile = 0, false
advance()
check(not observe(see(first)), "a visible neutral remains unalarmed")
first.hostile, first.walker = true, true
advance()
check(not observe(see(first)), "a zombie-shaped nonhuman does not promote the human alarm")
first.walker, watch.blind[first.id] = nil, true
advance()
check(not observe(see(first)), "a cached visible tag cannot bypass the resident's own LOS")
watch.blind[first.id] = nil
advance()
watch.asleep = true
check(not observe(see(first)), "a sleeper cannot report people by sight")
watch.asleep = nil
check(observe(see(first)) and Alert.peek().level == "stand_to"
    and Alert.peek().threat.humanCount == 1, "one real hostile inside the boundary raises stand-to")
local one = Alert.summary(clock)
check(one.kind == "human" and one.count == "one" and one.side == "on the east side"
    and heard("camp_alert.human.stand_to"), "stand-to reports people and the real side of camp")
check(Alert.statusLine(function(key) return key end, nil, clock)
    == "UI_SC_Base_CampAlarm_human_stand_to", "Base tab uses the human alarm text")
local before = reads
check(not observe(see(first)) and reads == before, "repeated visible contacts reuse one bounded roster read")
second.dead, lastEnemy.runtime.inactive = nil, false
watch.blind[third.id] = true
advance()
check(not observe(see(first)) and Alert.peek().level == "stand_to"
    and Alert.peek().threat.humanCount == 2, "one dead record, duplicates and unseen people cannot inflate fallback")
watch.blind[third.id] = nil
advance()
check(observe(see(first)) and Alert.peek().level == "fall_back"
    and Alert.peek().threat.humanCount == 3 and heard("camp_alert.human.fall_back"),
    "three distinct visible hostile people raise fall-back")
check(Alert.summary(clock).count == "at least three" and Alert.directiveFor(helper, clock).mode == "fall_back",
    "the ordinary rally response applies and the count is honest about its cap")

Alert.reset()
spoken = {}
second.dead, lastEnemy.runtime.inactive = true, true
check(observe(see(nil, { { x = 10, y = 10, z = 0 } }))
    and Alert.peek().level == "stand_to" and heard("camp_alert.stand_to"),
    "a zombie inside camp keeps the old level and speech")
advance()
check(observe(see(first, { { x = 10, y = 10, z = 0 } }))
    and Alert.peek().level == "stand_to" and heard("camp_alert.mixed.stand_to"),
    "new people on an existing stand-to call out both kinds")
check(Alert.statusLine(function(key) return key end, nil, clock)
    == "UI_SC_Base_CampAlarm_mixed_stand_to", "Base tab distinguishes mixed contacts")

local scout = actor("scout", 48, 10)
register(scout, false, "bandit")
player.blind[scout.id], watch.blind[scout.id], helper.blind[scout.id] = true, true, true
local spokenBefore = #spoken
check(not Alert.warnScout(base, scout, player) and #spoken == spokenBefore,
    "an unknown actual scout cannot produce a warning")
watch.blind[scout.id] = nil
check(Alert.warnScout(base, scout, player)
    and spoken[#spoken].actor == watch and spoken[#spoken].topic == "camp_alert.scout"
    and spoken[#spoken].args[1] == "on the east side", "visible scout is reported by the real witness")
player.x = -15
check(Alert.warnScout(base, scout, player) and spoken[#spoken].actor == watch,
    "an actual companion witness can report even when the player is out of earshot")
player.x = 10
watch.blind[scout.id], player.blind[scout.id] = true, nil
check(Alert.warnScout(base, scout, player) and spoken[#spoken].actor == helper,
    "a player's direct sighting can prompt the nearest awake companion")
player.asleep = true
check(not Alert.warnScout(base, scout, player), "a sleeping player cannot supply the missing sighting")
player.asleep = nil
watch.asleep, helper.asleep = true, true
check(not Alert.warnScout(base, scout, player), "player sight alone cannot invent a speaker")
watch.asleep, helper.asleep, scout.z = nil, nil, 1
check(not Alert.warnScout(base, scout, player), "different-floor scouts stay unconfirmed")
scout.z, refuseSpeech = 0, true
check(not Alert.warnScout(base, scout, player), "failed real speech is retryable")
refuseSpeech, scout.x = false, 80
check(not Alert.warnScout(base, scout, player), "an unobstructed scout beyond visual range stays quiet")

local raider = actor("raider", 21, 10)
check(Alert.raidDefendersVisible(base, raider, player, 2) == 2,
    "player and real recruited companion count as defenders")
raider.blind[player.id], watch.downed, helper.asleep = true, true, true
check(Alert.raidDefendersVisible(base, raider, player, 2) == 0,
    "hidden, downed and sleeping characters and friendly outsiders do not count")
raider.blind[player.id], watch.downed, helper.asleep = nil, nil, nil
check(Alert.sayRaid(raider, player, "start") and heard("faction.bandit.raid_start")
    and Alert.sayRaid(raider, player, "retreat") and heard("faction.bandit.raid_retreat"),
    "nearby actual raider delivers both raid barks")
raider.x = 50
check(not Alert.sayRaid(raider, player, "start"), "distant raider speech stays out of earshot")

for _, topic in ipairs({ "camp_alert.human.stand_to", "camp_alert.human.fall_back",
    "camp_alert.scout", "faction.bandit.raid_start", "faction.bandit.raid_retreat" }) do
    local pool = dialogue._poolForTests(topic)
    check(pool and #pool.common == 12, topic .. " has twelve choices")
    for _, line in ipairs(pool.common) do
        if type(line) == "table" then check(line.clean and line.clean ~= line[1], "rough line has clean twin") end
    end
end

print("BASE_HUMAN_ALARM_PASS checks=" .. checks)
