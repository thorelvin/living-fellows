-- SPDX-License-Identifier: MIT
local SC, trace = LivingFellows, SC_TEST_COMBAT_TRACE
local f = SC.TestFixture
local navigation = SC.Navigation
local saveCell, open, vector = getCell, navigation.openSegment, navigation.combatVector
getCell = function() return f.cell end

-- Use the same open-ground lane and free armed partner arrangements as the
-- focused fixtures. These extra pulses are recorded independently of the
-- detailed assertions in those fixtures, so a bad proof reaches the golden.
for x = 26, 46 do
    for y = -46, -26 do f.makeSquare(x, y, 0) end
end
local actor = f.actor("cpu-melee-kite", 32, -32, {})
local knife = f.item("Base.HuntingKnife", "Weapon", { range = 0.9, minRange = 0.61 })
local _, _, weapon = SC.Combat.meleeRange(actor, knife)
weapon.equipped = true
local zombie = f.zombie(34, -32, {})
zombie.id = "cpu-kite-target"
local target = { actor = zombie, visible = true, bearing = "front", posture = "upright",
    distanceSq = 4, score = 90, closingSpeed = 1.0 }
local snapshot = { threats = {target}, allies = {},
    immediateCount = 1, closeThreatCount = 1,
    escapeSquares = {{ square = f.cell:getGridSquare(29, -32, 0), danger = 0 }} }
local commands = { order = "stay", recruited = true, combatDoctrine = "weapons_free" }
local readiness = SC.Combat.readiness(actor, snapshot, weapon, commands)
readiness.endurance, readiness.enduranceReserve, readiness.staminaCritical = 1, 0.25, false
navigation.openSegment = function() return true end
navigation.combatVector = function(_, _, kind)
    if kind == "kite" then return 0, -1, true end
    return -1, 0, false
end
local context = SC.MeleeKiting.context(actor, snapshot, target, weapon, readiness)
if context then SC.MeleeKiting.action(actor, target, weapon, readiness, context, {}, 100000) end

SC.CombatSquad.reset()
local assisted = f.actor("cpu-support-fighter", 42, -42, {})
local ally = f.actor("cpu-support-ally", 42, -41, {})
f.registry[assisted.id], f.registry[ally.id] = assisted, ally
for _, member in ipairs({assisted, ally}) do
    local crowbar = f.item("Base.Crowbar", "Weapon", { range = 1.5 })
    member.inventory:AddItem(crowbar)
    member:setPrimaryHandItem(crowbar)
end
local enemy = f.zombie(43, -42, {})
enemy.id = "cpu-support-target"
local partnerSnapshot = {
    threats = {{ actor = enemy, visible = true, x = enemy:getX(), y = enemy:getY(), z = 0 }},
    allies = {{ actor = ally, health = 100 }},
}
SC.CombatSquad.forActor(assisted, nil, partnerSnapshot, "party:combat-golden", 220000)
SC.CombatSquad.reset()
navigation.openSegment, navigation.combatVector = open, vector

-- Pin a completed selection with a real firearm in addition to the ranged
-- offers and repositioning exercised by the coordination fixture.
local gunner = f.actor("cpu-ranged-fighter", 34, -42, { forwardX = 1, forwardY = 0 })
local pistol = f.item("Base.Pistol", "Weapon", { ranged = true, ammo = 5, maxAmmo = 15, range = 8 })
gunner.inventory:AddItem(pistol)
gunner:setPrimaryHandItem(pistol)
f.registry[gunner.id] = gunner
local orders = SC.Commands.peek(gunner)
orders.order, orders.combatDoctrine, orders.holdFire = "stay", "weapons_free", false
local distant = f.zombie(39, -42, {})
distant.id = "cpu-ranged-target"
SC.Combat.update(gunner, nil, { snapshot = {
    threats = {{ actor = distant, visible = true, distanceSq = 25, bearing = "front" }},
    allies = {}, escapeSquares = {}, pressure = 0,
} })
getCell = saveCell

for _, phase in ipairs({"decision", "doctrine", "pair", "execute", "retreat", "overrun", "context",
        "kite-action", "support", "offer", "ranged-spacing"}) do
    assert((trace.counts[phase] or 0) > 0, "combat matrix did not exercise " .. phase)
end
SC_TEST_GOLDEN = "decision | phase | actor | observed values" .. "\n" .. table.concat(trace.rows, "\n")
SC_TEST_REPORT = "COMBAT_SCORING_MATRIX_PASS rows=" .. #trace.rows .. " decisions=" .. trace.decision
