-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local decision = SC.Decision
local fixture = SC_TEST_DECISION_LOOP_FIXTURE
local missing = "test.orphan:removed"
local present = "test.orphan:present"
local messages, releases, ran = {}, {}, 0
local previousPrint = print

print = function(message)
    if string.find(message, "[decision-orphan]", 1, true) then
        messages[#messages + 1] = message
    else
        previousPrint(message)
    end
end

assert(decision.define(present, { tier = "ROUTINE", keepsDrag = true, run = function()
    ran = ran + 1
    return true, "registered_decision"
end }) == true)
assert(decision.seal() == true)

local function offer(c, kind, recruited)
    c.commands.recruited = recruited
    SC.DecisionCandidateOffers = { BaseWork = function()
        return kind, 200, { mode = "fixed" }
    end }
    SC.Production = { releaseDrag = function(_, reason)
        releases[#releases + 1] = reason
        return true
    end }
end

local c = fixture()
offer(c, missing, true)
decision.update(c.actor, c.player, c.runtime, c.current)
for _, row in ipairs(c.offers) do
    assert(row.kind ~= missing, "the missing kind reached the scoring list")
end
assert(c.state.current == "follow", "the missing high-score kind claimed the decision beat")
assert(#messages == 1 and string.find(messages[1], missing, 1, true), "missing offer not logged once")
assert(releases[1] == "decision_follow" and #releases == 1, "unexpected drag cleanup by a missing offer")

local accepted, reason = decision._delegateForTests({ kind = missing }, c.actor, c.player,
    c.runtime, c.commands, c.snapshot, c.state, c.assessment)
assert(accepted == false and reason == "unknown_decision" and #releases == 1)
assert(#messages == 1, "direct delegate repeated the same missing-kind log")

c = fixture()
offer(c, present, true)
local registered, registeredReason = decision.update(c.actor, c.player, c.runtime, c.current)
assert(registered == true and registeredReason == "registered_decision" and ran == 1)
assert(c.state.current == present and #releases == 1 and #messages == 1,
    "registered namespaced control changed drag or notices")

c = fixture()
offer(c, missing, true)
c.commands.order, c.commands.expeditionMoving = "wander", true
c.state.current, c.state.currentKey = missing, missing .. ":fixed"
c.state.intent, c.state.minimumUntil = "missing_intent", c.current + 1000
local idle, idleReason = decision.update(c.actor, c.player, c.runtime, c.current)
assert(idle == false and idleReason == "no_candidate" and c.state.current == "idle", "no-candidate result: " .. tostring(idleReason) .. " / " .. tostring(c.state.current))
assert(c.state.currentKey == nil and c.state.minimumUntil == nil and c.state.intent == "stable_idle")
assert(#messages == 1, "repeated proposal on another actor reopened the notice")

c = fixture()
local climbMissing = "test.orphan:climb_removed"
offer(c, climbMissing, false)
c.actor.climb = true
c.state.current, c.state.currentKey = climbMissing, climbMissing .. ":fixed"
local positiveHold, holdReason = decision.update(c.actor, c.player, c.runtime, c.current)
assert(positiveHold == true and holdReason == "native_climb_in_progress"
        and c.state.current == climbMissing and #messages == 1,
    "orphan recovery preempted native climb")

SC_TEST_DECISION_LOOP_RESTORE()
assert(decision.resetAll() == true)
c = fixture()
offer(c, missing, false)
decision.update(c.actor, c.player, c.runtime, c.current)
assert(#messages == 2, "next world's missing decision notice did not reopen")

SC_TEST_DECISION_LOOP_RESTORE()
print = previousPrint
SC_TEST_REPORT = "DECISION_ORPHAN_PASS drop_before_delegate=true same_beat_fallback=true notices_per_world=1"
