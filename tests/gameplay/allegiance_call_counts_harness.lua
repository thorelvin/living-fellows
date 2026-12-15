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

local group = f.group("hostile-household", nil, "Hostile")
f.members[actors[2].id] = { groupId = group.id, member = { hibernated = false } }
SC_TEST_ALLEGIANCE_FACT_CALLS = 0
local target = Factions.hostileTargetFor(actors[1], f.player)
assert(target and target.actor == actors[2], "the same roster admits a faction member immediately")
assert(SC_TEST_ALLEGIANCE_FACT_CALLS == 1, "only the faction member needs allegiance facts")
SC_TEST_REPORT = "ALLEGIANCE_CALL_COUNTS_PASS"
