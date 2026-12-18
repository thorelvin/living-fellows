-- SPDX-License-Identifier: MIT
local matrix, f = SC_COMBAT_ACTION_MATRIX, LivingFellows.TestFixture
local checks = 0
matrix.lastStandGaps(f, function(_, name, row)
    if name == "last-stand-crawler_prone_ally" or name == "last-stand-downed_prone_ally" then
        assert(row.ordinary.reason == "friendly_in_attack_lane",
            name .. " ordinary floor clearance changed")
        assert(row.lastStand.accepted == false and #row.lastStand.moves == 0,
            name .. " submitted " .. tostring(row.lastStand.reason) .. " through a prone ally")
    else
        local floor = name == "last-stand-crawler_clear"
        assert(row.ordinary.accepted and row.lastStand.accepted
            and row.lastStand.reason == "last_stand_melee" and #row.lastStand.moves == 1
            and row.lastStand.moves[1].action == "attack_melee"
            and row.lastStand.moves[1].floor == floor,
            name .. " clear last-stand attack changed")
    end
    checks = checks + 1
end, true)
assert(checks == 4, "both blocked and both clear last-stand cases must run")
SC_TEST_REPORT = "COMBAT_LAST_STAND_FLOOR_LANE_PASS cases=" .. checks
