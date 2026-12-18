-- SPDX-License-Identifier: MIT
local SC, f = LivingFellows, LivingFellows.TestFixture
local Combat, U = SC.Combat, SC.GameplayUtil
local addNearbyGrounded = assert(SC_TEST_CAPTURED_LOCALS.SCCombat.addNearbyGrounded)
local actor = f.actor("nearby-grounded-test", 8, 8, { forwardX = 1, forwardY = 0 })

local standing = f.zombie(8, 9, {})
local visible = f.zombie(9, 8, { onFloor = true })
local blocked = f.zombie(9, 9, { onFloor = true })
blocked:getSquare().losBlocked = true
local alreadyScored = f.zombie(7, 8, { onFloor = true })
local farther = f.zombie(13, 8, {})
local scene = { threats = {{ actor = visible, distanceSq = 1, visible = true }},
    allies = {}, escapeSquares = {} }
local basic = Combat.scoreTargets(actor, nil, scene)[1]
assert(basic and basic.actor == visible, "expected visible floor contact before the fallback test")
SC.Commands.peek(actor).targetDesignation = { actor = visible, mode = "focus", untilAt = f.clock + 2000 }

local before, calls = {
    { actor = farther, distanceSq = 25, score = 10 },
    { actor = alreadyScored, distanceSq = 1, score = 70 },
}, {}
local canSee = U.canSee
U.canSee = function(observer, candidate)
    calls[candidate] = (calls[candidate] or 0) + 1
    return canSee(observer, candidate)
end
addNearbyGrounded(actor, nil, scene, before)
U.canSee = canSee
assert(calls[standing] == nil, "standing contact must be skipped before live sight work")
assert(calls[alreadyScored] == nil, "scored contact must not spend another sight check")
assert(calls[visible] == 1 and calls[blocked] == 1 and calls[blocked:getSquare()] == 1,
    "nearby floor targets must still pass character or square sight validation")
assert(#before == 3 and before[1].actor == alreadyScored and before[2].actor == visible
    and before[3].actor == farther, "include only the new visible floor target at its basic rank")
assert(before[2].score == basic.score and before[2].playerDesignation == nil,
    "the nearby downed fallback must retain its basic score without Focus terms")
SC_TEST_REPORT = "COMBAT_NEARBY_GROUNDED_SIGHT_PASS"
