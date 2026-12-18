-- SPDX-License-Identifier: MIT
local matrix = assert(SC_COMBAT_ACTION_MATRIX)
local snapshots = {}
matrix.updateStages(LivingFellows.TestFixture, function(section, name, observed)
    if section == "update" then snapshots[name] = observed end
end)
local regular, early = assert(snapshots.melee), assert(snapshots.anticipatory_melee)
assert(regular.reason == "melee" and regular.engagementActions == 1, "ordinary melee did not record offense")
assert(early.accepted and early.reason == "anticipatory_melee", "the fixture did not reach an accepted early swing")
assert(early.engagementActions == 1 and early.lastOffense == early.actionAt
    and early.lastOffensiveTarget == early.target, "accepted early melee lost offense credit")
for _, name in ipairs({ "draw_first", "native_turn_wait", "native_recovery_wait", "native_refuses" }) do
    local pause = assert(snapshots[name])
    assert(not pause.lastOffense, name .. " received offense credit without an accepted attack")
end
print("COMBAT_EARLY_MELEE_CREDIT_PASS")
