-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local Factions = SC.Factions
local f = SC_TEST_ALLEGIANCE_FIXTURE()
local actors = {}
for index = 1, 16 do
    actors[index] = f.actor("recruit-" .. index, true, index)
end

SC_TEST_ALLEGIANCE_FACT_CALLS = 0
assert(Factions.hostileTargetFor(actors[1], f.player) == nil, "idle recruits have no hostile target")
assert(SC_TEST_ALLEGIANCE_FACT_CALLS == 0,
    "party target scan built " .. SC_TEST_ALLEGIANCE_FACT_CALLS .. " allegiance facts, expected zero")

SC_TEST_ALLEGIANCE_FACT_CALLS = 0
assert(Factions.relationshipBetween(actors[1], actors[2], f.player) == "party_ally")
assert(Factions.areAlliesBetween(actors[1], actors[2], f.player) == true)
assert(Factions.isProtectedBetween(actors[1], actors[2], f.player) == true)
assert(SC_TEST_ALLEGIANCE_FACT_CALLS == 0,
    "party relationship checks built " .. SC_TEST_ALLEGIANCE_FACT_CALLS .. " allegiance facts, expected zero")

SC_TEST_ALLEGIANCE_FACT_CALLS = 0
assert(SC.FactionBehavior.humanThreatFor(actors[1], f.player) == nil,
    "the ordinary decision entry reports no human threat in an idle party")
assert(SC_TEST_ALLEGIANCE_FACT_CALLS == 0,
    "the decision entry built " .. SC_TEST_ALLEGIANCE_FACT_CALLS .. " allegiance facts, expected zero")

local group = f.group("hostile-household", nil, "Hostile")
f.members[actors[2].id] = { groupId = group.id, member = { hibernated = false } }
SC_TEST_ALLEGIANCE_FACT_CALLS = 0
local target = Factions.hostileTargetFor(actors[1], f.player)
assert(target and target.actor == actors[2], "the same roster admits a faction member immediately")
assert(SC_TEST_ALLEGIANCE_FACT_CALLS == 1, "only the faction member needs allegiance facts")
SC_TEST_ALLEGIANCE_FACT_CALLS = 0
local threatened = SC.FactionBehavior.humanThreatFor(actors[1], f.player)
assert(threatened and threatened.actor == actors[2] and threatened.visible,
    "the decision entry observes a visible faction member in the same frame")
assert(SC_TEST_ALLEGIANCE_FACT_CALLS == 1, "the decision entry only builds facts for the faction member")

f.members[actors[2].id] = nil
local normalAffiliation = Factions.affiliation
Factions.affiliation = function(subject)
    if subject == actors[2] then return { factionId = group.id, group = group } end
    return normalAffiliation(subject)
end
assert(Factions.relationshipBetween(actors[1], actors[2], f.player) == "hostile",
    "the public relationship check honors a replaced affiliation provider")
local replacement = Factions.hostileTargetFor(actors[1], f.player)
assert(replacement and replacement.actor == actors[2],
    "the roster scan honors a replaced affiliation provider")
Factions.affiliation = normalAffiliation

SC_TEST_REPORT = "ALLEGIANCE_CALL_COUNTS_PASS"
