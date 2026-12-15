-- SPDX-License-Identifier: MIT
local actor = SC_TEST_RESCUE_ACTOR
local helper = actor("helper", 0)
local player = actor("player", 2)
local allies = {}
for index = 1, 15 do allies[index] = actor("healthy-" .. index, 2) end

local score, target, candidates, attempts, counts = SC_TEST_OBSERVE_RESCUE(helper, player, allies)
assert(score == 0 and target == "-" and #candidates == 0 and #attempts == 0)
assert(counts.assessed == #allies, "rescue must check every ally assessment")
assert(counts.allies == 0 and counts.careGroup == 0 and counts.travel == 0,
    "healthy allies must skip pair work, got "
    .. counts.allies .. " allegiance, " .. counts.careGroup .. " care-group, "
    .. counts.travel .. " travel checks")

-- The optimization must still run the real gates on the first treatable ally.
allies[8].assessment.bleedingCount = 1
score, target, candidates, attempts, counts = SC_TEST_OBSERVE_RESCUE(helper, player, allies)
assert(score == 18 and target == "healthy-8" and #candidates == 1 and #attempts == 1)
assert(counts.assessed == #allies and counts.allies == 1 and counts.careGroup == 1 and counts.travel == 1,
    "a wounded ally must pass each pair gate exactly once")
SC_TEST_REPORT = "RESCUE_PAIR_COUNTS_PASS healthy=0/0/0 wounded=1/1/1 assessments=15"
