-- SPDX-License-Identifier: MIT
local SC, f = LivingFellows, LivingFellows.TestFixture
local Combat = SC.Combat
local actor = f.actor("stage-context", 8, 8, { forwardX = 1, forwardY = 0 })
f.registry[actor.id] = actor
local function noThreat()
    return { snapshot = { threats = {}, allies = {}, escapeSquares = {} } }
end
local function emptyContext(state)
    local ctx = state.updateContext
    assert(type(ctx) == "table", "missing reusable update context")
    for key in pairs(ctx) do error("retained context field " .. key) end
    return ctx
end
local accepted, reason = Combat.update(actor, nil, noThreat())
assert(accepted == false and reason == "no_threat", "false no-threat result must exit the update")
local state = Combat.peek(actor)
local first = emptyContext(state)
accepted, reason = Combat.update(actor, nil, noThreat())
assert(accepted == false and reason == "no_threat" and emptyContext(state) == first,
    "routine active updates must reuse the exact same context")

local priorHold, inside = Combat.holdNativeAttack, false
Combat.holdNativeAttack = function(who, runtime)
    if inside then return priorHold(who, runtime) end
    assert(state.updateContext == nil, "running update left its leased context on state")
    inside = true
    local nested, nestedReason = Combat.update(who, nil, noThreat())
    inside = false
    assert(nested == false and nestedReason == "no_threat", "nested update lost its independent evidence")
    assert(emptyContext(state) ~= first, "reentrant pass reused the active outer context")
    return false, "fixture_outer_done"
end
accepted, reason = Combat.update(actor, nil, noThreat())
assert(accepted == false and reason == "fixture_outer_done" and emptyContext(state) == first,
    "reentrant pass did not restore the original outer context")

Combat.holdNativeAttack = function() error("fixture_throws") end
local called, why = pcall(Combat.update, actor, nil, noThreat())
assert(not called and tostring(why):find("fixture_throws") and state.updateContext == nil,
    "failure retained a reference to interrupted update evidence")
Combat.holdNativeAttack = priorHold
accepted, reason = Combat.update(actor, nil, noThreat())
assert(accepted == false and reason == "no_threat" and emptyContext(state) ~= first,
    "the first update after an exception must initialize new evidence")

local enemy = f.zombie(9, 8, {})
local target = { actor = enemy, visible = true, x = enemy:getX(), y = enemy:getY(), z = 0,
    distanceSq = 1, bearing = "front", posture = "upright", score = 100 }
local weapon = f.item("Base.Crowbar", "Weapon", { range = 1.5 })
actor.inventory:AddItem(weapon)
actor:setPrimaryHandItem(weapon)
local orders = SC.Commands.peek(actor)
orders.order, orders.combatDoctrine, orders.holdFire = "stay", "weapons_free", false
local runtime = { snapshot = { threats = {target}, allies = {},
    escapeSquares = {{ square = f.cell:getGridSquare(6, 8, 0), score = 10, danger = 0 }},
} }
local priorGoal = SC.StairCombat.resetGoal
SC.StairCombat.resetGoal = function() return f.cell:getGridSquare(7, 8, 0) end
actor.returnTwoNils = true
accepted, reason = Combat.update(actor, nil, runtime)
SC.StairCombat.resetGoal = priorGoal
assert(actor.nilNativeReceipts == 1 and accepted == nil and reason == nil
    and runtime.combatAction == "stair_landing_reset", "two nil native receipts must stop the stage runner")
emptyContext(state)
SC_TEST_REPORT = "COMBAT_STAGE_CONTEXT_PASS reuse=true nested=true thrown=true twoNilReceipt=true"
