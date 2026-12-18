-- SPDX-License-Identifier: MIT
local matrix, fixture = SC_COMBAT_ACTION_MATRIX, LivingFellows.TestFixture
local expected = {
    ["breakout-friend_in_shove_arc"] = {
        ordinary = "friendly_in_attack_lane", escape = "corner_escape", shove = false,
    },
    ["breakout-friend_in_weapon_reach"] = {
        ordinary = "shove", escape = "breakout_shove", shove = true,
    },
}
local checks = 0
matrix.breakoutGaps(fixture, function(_, name, result)
    local want = assert(expected[name], name)
    assert(result.ordinary.reason == want.ordinary, name .. " ordinary shove changed")
    local escape = result.escape
    local moves = escape.moves
    assert(escape.accepted and escape.reason == want.escape
        and result.breakoutLane == want.shove and #moves == 1
        and moves[1].action == (want.shove and "shove" or "corner_escape")
        and moves[1].breakout == want.shove,
        name .. " expected " .. want.escape .. ", observed " .. tostring(escape.reason))
    checks = checks + 1
end)
assert(checks == 2, "both breakout geometry cases must run")
SC_TEST_REPORT = "COMBAT_BREAKOUT_SHOVE_LANE_PASS cases=" .. checks
