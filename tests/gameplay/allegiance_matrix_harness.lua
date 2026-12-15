-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local Factions = SC.Factions
local f = SC_TEST_ALLEGIANCE_FIXTURE()
local player = f.player
local subjects = { { "nil" }, { "player", player } }

local function add(id, ...)
    local actor, record = f.actor(id, ...)
    subjects[#subjects + 1] = { id, actor }
    return actor, record
end

local home = f.group("home")
local hostile = f.group("hostile-home", nil, "Hostile")
local lifecycle = f.group("hostile-lifecycle", nil, nil, "hostile")
local attacking = f.group("attacking-camp", "bandit_camp", nil, nil, "attacking")
local grudge = f.group("grudge-camp", "bandit_camp", nil, nil, "grudge")
local idle = f.group("quiet-camp", "bandit_camp", nil, nil, "unaware")
local raid = f.group("night-raid-camp", "bandit_camp", nil, nil, "unaware")
local collection = f.group("collection-camp", "bandit_camp", nil, nil, "unaware")

local plain = add("plain", true, 1)
local other = add("plain-other", true, 2)
add("recruit-with-faction-id", true, 3, home, nil, true)
add("member-with-faction-id", false, 4, home, nil, true)
add("member-by-index", false, 5, home)
add("hibernated-member", false, 6, home, { hibernated = true })
add("plain-with-hibernated-index", true, 7, home, { hibernated = true })
add("stranger", false, 8)
add("hostile-standing", false, 9, hostile)
add("hostile-lifecycle", false, 10, lifecycle)
add("attacking-bandit", false, 3, attacking)
add("grudge-bandit", false, -3, grudge)
add("surrendered-bandit", false, 5, attacking, { surrendered = true })
add("leaving-bandit", false, 4, attacking, { banditLeaving = true })
add("quiet-member", false, 4, idle)
idle.nightParty = { kind = "scout", phase = "active", members = { { key = "quiet-member" } } }
add("active-raider", false, 2, raid)
raid.nightParty = { kind = "raid", phase = "active", members = { { key = "active-raider" } } }
local collector = add("active-collector", false, 2, collection)
home.extortion = { campId = collection.id, stage = "fighting" }
collection.extortionCollection = { homeId = home.id, members = { { key = "active-collector" } } }
local swm = add("swm-overlapping-faction", true, 1, attacking)
swm.shell, swm.hostile = "swm", true
local banditsHostile = add("bandits-hostile", true, 3)
banditsHostile.shell, banditsHostile.hostile = "bandits", true
local banditsNeutral = add("bandits-neutral", true, 3)
banditsNeutral.shell = "bandits"
local alifeHostile = add("a-life-hostile", true, 3)
alifeHostile.shell, alifeHostile.hostile = "alife", true
local alifeNeutral = add("a-life-neutral", true, 3)
alifeNeutral.shell = "alife"
local hidden = add("hidden-hostile", false, 1, attacking)
hidden.hidden = true
local dead = add("dead-hostile", false, 1, attacking)
dead.dead = true
local _, inactiveRecord = add("inactive-hostile", false, 1, attacking)
inactiveRecord.runtime.inactive = true
local upstairs = add("upstairs-hostile", false, 1, attacking)
upstairs.z = 1
add("distant-hostile", false, 80, attacking)

table.sort(f.roster, function(left, right) return left.id < right.id end)
assert(Factions.relationshipBetween(plain, other, player) == "party_ally")
assert(Factions.relationshipBetween(plain, swm, player) == "neutral")
assert(Factions.isHostileBetween(plain, banditsHostile, player))
assert(Factions.isHostileBetween(plain, alifeHostile, player))
assert(Factions.isHostileBetween(collector, f.records["member-by-index"].actor, player))
assert(not Factions.firearmTargetProtected(collector, f.records["member-by-index"].actor, player))
assert(Factions.firearmTargetProtected(collector, banditsHostile, player))

local rows = {}
local function row(...)
    local fields = {}
    for index = 1, select("#", ...) do
        local value = select(index, ...)
        fields[index] = value == nil and "-" or tostring(value)
    end
    rows[#rows + 1] = table.concat(fields, " | ")
end

local relationships = {
    Factions.isHostileBetween, Factions.relationshipBetween, Factions.areAlliesBetween,
    Factions.isProtectedBetween, Factions.firearmTargetProtected,
}
for _, left in ipairs(subjects) do
    for _, right in ipairs(subjects) do
        local source, target = left[2], right[2]
        local results = {}
        f.reset(100)
        for index, relationship in ipairs(relationships) do
            results[index] = relationship(source, target, player)
        end
        row("pair", left[1], right[1], unpack(results))
    end
    f.reset(100)
    local target = Factions.hostileTargetFor(left[2], player)
    row("target", left[1], target and target.id, target and target.distance, target and target.visible)
end

-- Re-run with fresh care state so an earlier mutating query cannot mask what
-- each public query does at the player's ceasefire threshold.
local queries = { "hostile", "relationship", "allied", "protected", "firearm-protected" }
for _, subject in ipairs(subjects) do
    local actor = subject[2]
    if actor and actor ~= player then
        for _, reversed in ipairs({ false, true }) do
            local source, target = actor, player
            if reversed then source, target = player, actor end
            for _, scenario in ipairs({ { 26, false }, { 25, false }, { 25, true } }) do
                local health, fightToDeath = scenario[1], scenario[2]
                for index, query in ipairs(relationships) do
                    f.reset(health, actor, fightToDeath)
                    local result = query(source, target, player)
                    row("player-api", subject[1], reversed, health, fightToDeath,
                        queries[index], result, f.effects(actor))
                end
                for _, observeOnly in ipairs({ false, true }) do
                    f.reset(health, actor, fightToDeath)
                    local facts = f.facts(source, target, player, observeOnly)
                    row("player-facts", subject[1], reversed, health, fightToDeath,
                        observeOnly, facts.playerConflictHostile, f.effects(actor))
                    f.reset(health, actor, fightToDeath)
                    local conflict = Factions.playerConflictHostile(actor, player, observeOnly)
                    row("player-conflict", subject[1], reversed, health, fightToDeath,
                        observeOnly, conflict, f.effects(actor))
                end
            end
        end
    end
end

-- The target scan reads player conflict before the roster. An ordinary
-- ceasefire can stop the companion, while a fight to the death stays armed.
for _, scenario in ipairs({ { 26, false }, { 25, false }, { 25, true } }) do
    local health, fightToDeath = scenario[1], scenario[2]
    f.reset(health, plain, fightToDeath)
    local target = Factions.hostileTargetFor(plain)
    row("player-target", health, fightToDeath, target and target.id, f.effects(plain))
end

-- An active affiliation must take effect immediately even without a frame
-- advance or a change to the roster snapshot.
f.reset(100)
local frame = SC.Performance.frameId()
local function membership(label, expected)
    assert(SC.Performance.frameId() == frame)
    local relation = Factions.relationshipBetween(plain, other)
    assert(relation == expected, label .. " relationship " .. tostring(relation))
    row("membership", label, relation, Factions.isHostileBetween(plain, other),
        Factions.areAlliesBetween(plain, other), Factions.isProtectedBetween(plain, other))
end
membership("plain", "party_ally")
local liveMember = { hibernated = false }
f.members[other.id] = { groupId = hostile.id, member = liveMember }
membership("affiliated", "hostile")
liveMember.hibernated = true
membership("hibernated", "party_ally")
f.records[other.id].factionId = hostile.id
membership("explicit-faction", "hostile")
f.records[other.id].factionId, f.members[other.id] = nil, nil
other.shell, other.hostile = "bandits", true
membership("external-owner", "hostile")
other.shell, other.hostile = nil, nil
membership("released", "party_ally")

-- Preserve the filter's visitation and read mutations before classifying the
-- candidate. A stock filter may simply select, but public callers supply it.
local filtered = {}
local filteredTarget = Factions.hostileTargetFor(plain, player, function(candidate)
    filtered[#filtered + 1] = candidate.id
    if candidate == other then
        f.records[other.id].factionId = hostile.id
        return true
    end
    return false
end)
assert(filteredTarget and filteredTarget.actor == other)
row("filter", table.concat(filtered, ","), filteredTarget.id)
f.records[other.id].factionId = nil

SC_TEST_GOLDEN = table.concat(rows, "\n")
SC_TEST_REPORT = "ALLEGIANCE_MATRIX_PASS rows=" .. #rows
