-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local trace, Combat, Kiting, Squad = SC_TEST_COMBAT_TRACE, SC.Combat, SC.MeleeKiting, SC.CombatSquad

local update, overrun = Combat.update, Combat.assessOverrun
local context, kiteAction, squadView = Kiting.context, Kiting.action, Squad.forActor
local actions, range = Combat._actionUtilitiesForTests, Combat._rangedRepositionForTests

Combat.update = function(actor, player, runtime)
    local previous = trace.active
    trace.decision = trace.decision + 1
    trace.active = { id = trace.decision, contexts = {} }
    local accepted, reason = update(actor, player, runtime)
    local state = Combat.peek(actor) or {}
    trace.emit("decision", actor, trace.identity(runtime and runtime.combatTarget or state.target),
        accepted, reason, runtime and runtime.combatAction, state.lastAction,
        state.retreating == true, state.retreatGoalKey)
    trace.active = previous
    return accepted, reason
end

Combat.assessOverrun = function(actor, snapshot, weapon, commands, options)
    local result = overrun(actor, snapshot, weapon, commands, options)
    trace.emit("overrun", actor, trace.identity(options and options.target and options.target.actor),
        result.overrun == true, result.cause, trace.fixed(result.risk, 2),
        trace.fixed(result.threshold, 2), result.readiness and result.readiness.support,
        result.localKite ~= nil)
    return result
end

local function recordContext(actor, target, result, reason)
    trace.emit("context", actor, trace.identity(target and target.actor), result ~= nil, reason,
        trace.fixed(result and result.moveX, 3), trace.fixed(result and result.moveY, 3),
        result and result.microSteered == true, result and result.curveEscape == true)
end

local insideDecisionContext = false
Kiting.context = function(actor, snapshot, target, weapon, readiness)
    local result, reason = context(actor, snapshot, target, weapon, readiness)
    if not insideDecisionContext then recordContext(actor, target, result, reason) end
    return result, reason
end

local decisionContext = Kiting.contextForDecision
if decisionContext then
    Kiting.contextForDecision = function(memo, actor, snapshot, target, weapon, readiness)
        insideDecisionContext = true
        local result, reason = decisionContext(memo, actor, snapshot, target, weapon, readiness)
        insideDecisionContext = false
        recordContext(actor, target, result, reason)
        return result, reason
    end
end

Kiting.action = function(actor, target, ...)
    local action = kiteAction(actor, target, ...)
    trace.action("kite-action", actor, target.actor, action)
    return action
end

Squad.forActor = function(actor, ...)
    local view = squadView(actor, ...)
    trace.emit("support", actor, trace.identity(view and view.target), view and view.mode,
        view and view.supportCount, view and view.reason, view and view.rearGuard == true,
        view and view.covering == true)
    return view
end

Combat._selectDoctrineTargetForTests = trace.selectDoctrine(Combat._selectDoctrineTargetForTests)
Combat._selectViablePairForTests = trace.selectPair(Combat._selectViablePairForTests)
Combat._executeForTests = trace.execute(Combat._executeForTests)
Combat._executeRetreatForTests = trace.retreat(Combat._executeRetreatForTests)

Combat._actionUtilitiesForTests = function(actor, player, snapshot, target, ...)
    local result = actions(actor, player, snapshot, target, ...)
    for _, action in ipairs(result) do trace.action("offer", actor, target.actor, action) end
    return result
end

Combat._rangedRepositionForTests = function(actor, snapshot, target, ...)
    local action = range(actor, snapshot, target, ...)
    trace.action("ranged-spacing", actor, target.actor, action)
    return action
end
