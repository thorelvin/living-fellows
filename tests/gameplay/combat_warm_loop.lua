-- SPDX-License-Identifier: MIT
-- Benchmark: repeated full Combat.update passes from fresh combat state.
local SC = LivingFellows
local f = SC.TestFixture
local N = assert(SC_COMBAT_BENCHMARK_ITERATIONS)
getCell = function() return f.cell end
for x = 20, 60 do
    for y = -60, -20 do f.makeSquare(x, y, 0) end
end
local navigation = SC.Navigation
navigation.openSegment = function() return true end
navigation.combatVector = function(_, _, kind)
    if kind == "kite" then return 0, -1, true end
    return -1, 0, false
end
local reasons = {}
local function note(tag, ok, reason)
    local key = tag .. ":" .. tostring(ok) .. ":" .. tostring(reason)
    reasons[key] = (reasons[key] or 0) + 1
end

-- A: crowbar fighter facing three zombies.
local fighter = f.actor("bench-melee", 32, -32, { forwardX = 1, forwardY = 0 })
local crowbar = f.item("Base.Crowbar", "Weapon", { range = 1.5 })
fighter.inventory:AddItem(crowbar)
fighter:setPrimaryHandItem(crowbar)
f.registry[fighter.id] = fighter
local fo = SC.Commands.peek(fighter)
fo.order, fo.combatDoctrine, fo.holdFire = "stay", "weapons_free", false
local z1, z2, z3 = f.zombie(33.4, -32, {}), f.zombie(34.5, -31.2, {}), f.zombie(35.5, -33, {})
z1.id, z2.id, z3.id = "bz1", "bz2", "bz3"
local function meleeRuntime()
    return { snapshot = {
        threats = {
            { actor = z1, visible = true, distanceSq = 1.96, bearing = "front", posture = "upright", closingSpeed = 1 },
            { actor = z2, visible = true, distanceSq = 6.9, bearing = "front", posture = "upright", closingSpeed = 1 },
            { actor = z3, visible = true, distanceSq = 13.25, bearing = "front", posture = "upright", closingSpeed = 1 },
        },
        allies = {}, immediateCount = 1, closeThreatCount = 3, pressure = 3,
        escapeSquares = {{ square = f.cell:getGridSquare(29, -32, 0), danger = 0 }},
    } }
end

-- B: gunner and a distant zombie.
local gunner = f.actor("bench-ranged", 34, -42, { forwardX = 1, forwardY = 0 })
local pistol = f.item("Base.Pistol", "Weapon", { ranged = true, ammo = 5, maxAmmo = 15, range = 8 })
gunner.inventory:AddItem(pistol)
gunner:setPrimaryHandItem(pistol)
f.registry[gunner.id] = gunner
local go = SC.Commands.peek(gunner)
go.order, go.combatDoctrine, go.holdFire = "stay", "weapons_free", false
local distant = f.zombie(39, -42, {})
distant.id = "bz-distant"
local function rangedRuntime()
    return { snapshot = {
        threats = {{ actor = distant, visible = true, distanceSq = 25, bearing = "front" }},
        allies = {}, escapeSquares = {}, pressure = 0,
    } }
end

-- C: the offer list on its own.
local knife = f.item("Base.HuntingKnife", "Weapon", { range = 0.9, minRange = 0.61 })
local _, _, kweapon = SC.Combat.meleeRange(fighter, knife)
kweapon.equipped = true
local target = { actor = z1, visible = true, bearing = "front", posture = "upright",
    distanceSq = 4, score = 90, closingSpeed = 1.0 }
local osnap = { threats = {target}, allies = {}, immediateCount = 1, closeThreatCount = 1,
    escapeSquares = {{ square = f.cell:getGridSquare(29, -32, 0), danger = 0 }} }
local commands = { order = "stay", recruited = true, combatDoctrine = "weapons_free" }
local readiness = SC.Combat.readiness(fighter, osnap, kweapon, commands)
readiness.endurance, readiness.enduranceReserve, readiness.staminaCritical = 1, 0.25, false


-- Assess an overrun and use the original retreat path from a fresh state.
local runner = f.actor("bench-retreat", 42, -52, { forwardX = 1, forwardY = 0, body = f.bodyDamage(40) })
f.registry[runner.id] = runner
local threat = f.zombie(43, -52, {})
local second = f.zombie(43, -53, {})
local retreatTarget = { actor = threat, visible = true, distanceSq = 1, bearing = "front" }
local retreatSnapshot = {
    threats = { retreatTarget, { actor = second, visible = true, distanceSq = 2, bearing = "left" } },
    allies = {}, immediateCount = 2, reachableImmediateCount = 2,
    reachableCloseCount = 2, reachableThreatSectors = 2,
    escapeSquares = {{ square = f.cell:getGridSquare(39, -52, 0), danger = 0 }},
}
local retreatCommands = { order = "stay", recruited = true, combatDoctrine = "close_defense" }
local overrunOptions = { target = retreatTarget }

for i = 1, N do
    f.clock = (f.clock or 0) + 250
    SC.Combat.releaseActor(fighter)
    note("melee", SC.Combat.update(fighter, nil, meleeRuntime()))
    SC.Combat.releaseActor(gunner)
    note("ranged", SC.Combat.update(gunner, nil, rangedRuntime()))
    local offers = SC.Combat._actionUtilitiesForTests(fighter, nil, osnap, target, kweapon, nil, commands, readiness, {})
    note("offers", #offers, offers[1] and offers[1].kind)
    SC.Combat.releaseActor(runner)
    local assessment = SC.Combat.assessOverrun(runner, retreatSnapshot, nil, retreatCommands, overrunOptions)
    note("overrun", assessment.overrun, assessment.cause)
    note("retreat", SC.Combat._executeRetreatForTests(runner, nil, retreatSnapshot, retreatTarget,
        true, nil, retreatCommands))
end
local expected = {
    "melee:true:melee", "offers:1:melee", "overrun:true:health",
    "ranged:true:aiming", "retreat:true:direct_retreat",
}
for _, key in ipairs(expected) do
    assert((reasons[key] or 0) == N, "unexpected benchmark path " .. key)
end
local keys = {}
for k, v in pairs(reasons) do keys[#keys + 1] = k .. "=" .. v end
table.sort(keys)
SC_TEST_GOLDEN = "combat-warm-loop"
SC_TEST_REPORT = "BENCH n=" .. N .. " " .. table.concat(keys, " ")
