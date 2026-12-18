-- SPDX-License-Identifier: MIT
-- Load before Combat so the Kahlua runner observes lexical choices as well as
-- the public controller. The production Lua files need no recording hooks.
SC_TEST_LOCAL_WRAPPERS = { ["SCCombat.lua"] = "selectDoctrineTarget selectViablePair execute executeRetreat" }

local trace = { rows = {}, counts = {}, decision = 0 }
SC_TEST_COMBAT_TRACE = trace

local function field(value)
    if value == nil then return "-" end
    return tostring(value)
end

function trace.fixed(value, digits)
    if type(value) ~= "number" then return "-" end
    -- Avoid emitting different signs for an otherwise equivalent zero vector.
    if math.abs(value) < 0.5 * 10^(-digits) then value = 0 end
    return string.format("%." .. digits .. "f", value)
end

function trace.identity(actor)
    if not actor then return "-" end
    local data = actor.modData or actor.data or {}
    local key = actor.id or data.SC_Id
    local x = actor.getX and actor:getX()
    local y = actor.getY and actor:getY()
    local z = actor.getZ and actor:getZ()
    return key or table.concat({trace.fixed(x, 3), trace.fixed(y, 3), trace.fixed(z, 0)}, ",")
end

function trace.emit(phase, actor, ...)
    local fields = { phase, trace.identity(actor) }
    for index = 1, select("#", ...) do
        fields[#fields + 1] = field(select(index, ...))
    end
    local record = table.concat(fields, " | ")
    if trace.active then
        -- Context is a value observation. A faster path may reuse the same
        -- result inside the decision without changing the behavior golden.
        if phase == "context" and trace.active.contexts[record] then return end
        if phase == "context" then trace.active.contexts[record] = true end
        record = trace.active.id .. " | " .. record
    else
        record = "- | " .. record
    end
    trace.rows[#trace.rows + 1] = record
    trace.counts[phase] = (trace.counts[phase] or 0) + 1
end

function trace.action(phase, actor, target, action, score, accepted, reason)
    action = action or {}
    trace.emit(phase, actor, trace.identity(target), action.kind,
        trace.fixed(score or action.score, 2), trace.fixed(action.moveX, 3),
        trace.fixed(action.moveY, 3), action.microSteered == true, action.localKite == true,
        action.requiresRoute == true, accepted, reason)
end

function trace.selectDoctrine(original)
    return function(actor, ...)
        local target, commitment = original(actor, ...)
        trace.emit("doctrine", actor, trace.identity(target and target.actor),
            trace.fixed(target and target.score, 2))
        return target, commitment
    end
end

function trace.selectPair(original)
    return function(context)
        local actor = context.actor
        local pair = original(context)
        trace.action("pair", actor, pair and pair.target.actor, pair and pair.action,
            pair and pair.score)
        return pair
    end
end

function trace.execute(original)
    return function(actor, player, snapshot, target, weapon, action, ...)
        local accepted, reason = original(actor, player, snapshot, target, weapon, action, ...)
        trace.action("execute", actor, target and target.actor, action, nil, accepted, reason)
        return accepted, reason
    end
end

function trace.retreat(original)
    return function(actor, player, snapshot, target, emergency, state, ...)
        local accepted, reason = original(actor, player, snapshot, target, emergency, state, ...)
        local lane = state and state.breakoutLane
        trace.emit("retreat", actor, trace.identity(target and target.actor), emergency == true,
            accepted, reason, state and state.retreatGoalKey,
            trace.identity(lane and lane.beyond))
        return accepted, reason
    end
end

local wrappers = {
    selectDoctrineTarget = trace.selectDoctrine,
    selectViablePair = trace.selectPair,
    execute = trace.execute,
    executeRetreat = trace.retreat,
}

function SC_TEST_WRAP_LOCAL(module, name, original)
    assert(module == "SCCombat" and type(original) == "function", "expected combat function " .. name)
    return assert(wrappers[name], name)(original)
end
