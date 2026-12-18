-- SPDX-License-Identifier: MIT
local SC, f = LivingFellows, LivingFellows.TestFixture
local Combat, U = SC.Combat, SC.GameplayUtil
local actor = f.actor("avoid-test", 8, 8, { forwardX = 1, forwardY = 0 })
local zombie = f.zombie(13, 8, {})
local contact = { actor = zombie, distanceSq = 25, visible = true }
local scene = { threats = {contact}, allies = {}, escapeSquares = {} }
local designation = { actor = zombie, mode = "avoid", untilAt = f.clock + 2000 }
SC.Commands.peek(actor).targetDesignation = designation

local function score(scanAttacking, liveAttacking)
    contact.attacking, zombie.attacking = scanAttacking, liveAttacking
    SC.ZombieFacts.forget(zombie)
    local rows = Combat.scoreTargets(actor, nil, scene)
    assert(#rows == 1, "expected one scored target")
    return rows[1]
end

local liveAttack = score(false, true)
assert(liveAttack.designationOverridden == true and liveAttack.designationScore == 0,
    "current attack with an idle scan must override Avoid")
assert(liveAttack.attacking == false, "Avoid must not change the snapshot attack weighting")

local staleAttack = score(true, false)
local penalty = U.config("combatDesignationAvoidPenalty")
assert(staleAttack.designationOverridden == false and staleAttack.designationScore == -penalty,
    "idle live target with an old attack scan must honor Avoid")
assert(staleAttack.attacking == true
    and math.abs(staleAttack.score + penalty - liveAttack.score - 32) < 0.000001,
    "the attack score must still use the snapshot term")

local facts = SC.ZombieFacts.get
SC.ZombieFacts.get = function(candidate)
    if candidate ~= zombie then return facts(candidate) end
end
local scanOnly = score(true, false)
local noAttackEvidence = score(false, true)
SC.ZombieFacts.get = facts
assert(scanOnly.designationOverridden == true and scanOnly.designationScore == 0,
    "use a scan-marked attack when current facts are absent")
assert(noAttackEvidence.designationOverridden == false and noAttackEvidence.designationScore == -penalty,
    "absent current facts must leave an idle scan under Avoid")

contact.visible, contact.obstructed = false, true
local excluded = Combat.scoreTargets(actor, nil, scene)
assert(#excluded == 0, "live attack evidence must not expand the bounded candidate filter")

local near = f.zombie(9, 8, {})
designation.actor = near
scene.threats[1] = { actor = near, distanceSq = 1, visible = true }
local nearRecord = Combat.scoreTargets(actor, nil, scene)[1]
assert(nearRecord and nearRecord.designationOverridden == true and nearRecord.designationScore == 0,
    "adjacent contact keeps the proximity exception")

local ally, oldAttack = f.actor("avoid-pinned", 13, 9, {}), SC.ZombieAttack
SC.ZombieAttack = { isGrabbed = function(member) return member == ally end }
designation.actor, scene.threats[1], scene.allies[1] = zombie, contact, { actor = ally }
contact.visible, contact.obstructed = true, false
local rescue = score(false, false)
SC.ZombieAttack = oldAttack
assert(rescue.rescue == true and rescue.designationOverridden == true and rescue.designationScore == 0,
    "pinned ally keeps the rescue exception")
SC_TEST_REPORT = "COMBAT_AVOID_LIVE_ATTACK_PASS"
