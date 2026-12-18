-- SPDX-License-Identifier: MIT
local matrix, f = SC_COMBAT_ACTION_MATRIX, LivingFellows.TestFixture
local checks = 0
matrix.shoveFollowUpGaps(f, function(_, name, row)
    local followUp = row.followUp
    assert(not row.followUpRetained, name .. " kept the follow-up")
    if string.find(name, "prone_ally", 1, true) then
        assert(row.ordinary.reason == "friendly_in_attack_lane", name .. " ordinary floor clearance changed")
        assert(followUp.accepted == nil and followUp.reason == "shove_followup_friendly_in_attack_lane"
            and #followUp.moves == 0, name .. " submitted " .. tostring(followUp.reason) .. " through a prone ally")
    elseif string.find(name, "two_prone_threats", 1, true) then
        assert(row.ordinary.accepted and followUp.accepted == nil
            and followUp.reason == "stomp_followup_unsafe" and #followUp.moves == 0,
            name .. " crowd pressure check changed")
    else
        local melee = string.find(name, "melee", 1, true) ~= nil
        assert(followUp.accepted and followUp.reason == (melee and "melee_after_shove" or "stomp_after_shove")
            and #followUp.moves == 1 and followUp.moves[1].floor == true,
            name .. " clear follow-up failed")
    end
    checks = checks + 1
end, true)
assert(checks == 6, "the melee and stomp follow-up cases must all run")
local update, retained, steps = matrix.shoveFollowUpPlayerCase(f)
local declined
for _, step in ipairs(steps) do
    if step.stage == "shove_follow_up" then declined = step.data.reason end
end
assert(declined == "shove_followup_friendly_in_attack_lane" and retained == nil
    and update.accepted and update.reason == "hold_range" and #update.moves == 1
    and update.moves[1].action == "ready_weapon",
    "a prone player outside the ally list must clear the follow-up and resume selection, got "
        .. tostring(declined) .. " / " .. tostring(update.reason))
SC_TEST_REPORT = "COMBAT_SHOVE_FOLLOW_UP_LANE_PASS cases=" .. (checks + 1)
