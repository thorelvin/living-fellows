-- SPDX-License-Identifier: MIT
-- The Kahlua runner wraps lexical helpers in this test group only.
local matrix = { rows = {}, seen = {}, counts = {} }
SC_COMBAT_ACTION_MATRIX = matrix

local function encode(value)
    local kind = type(value)
    if kind == "nil" then return "-" end
    if kind == "number" then
        return string.format("%.3f", math.abs(value) < 0.0005 and 0 or value)
    end
    if kind ~= "table" then return tostring(value) end
    if value.id and type(value.getX) == "function" then return value.id end
    local entries = {}
    for _, element in ipairs(value) do entries[#entries + 1] = encode(element) end
    local fields = {}
    for key in pairs(value) do
        if type(key) == "string" then fields[#fields + 1] = key end
    end
    table.sort(fields)
    for _, key in ipairs(fields) do entries[#entries + 1] = key .. "=" .. encode(value[key]) end
    return "{" .. table.concat(entries, ",") .. "}"
end

function matrix.emit(section, name, observation)
    local key = section .. "/" .. name
    assert(not matrix.seen[key], "duplicate combat matrix case " .. key)
    matrix.seen[key] = true
    matrix.counts[section] = (matrix.counts[section] or 0) + 1
    matrix.rows[#matrix.rows + 1] = key .. " -> " .. encode(observation)
end

function matrix.observe(label, data)
    local trace = matrix.trace
    if not trace then return end
    trace.steps[#trace.steps + 1] = { stage = label, data = data }
end

function matrix.action(action)
    if not action then return false end
    local facts = {}
    for key, value in pairs(action) do
        if type(value) == "boolean" or type(value) == "string" or type(value) == "number" then
            facts[key] = value
        end
    end
    return facts
end

local wrappers = {}
function wrappers.actionUtilities(original)
    return function(...)
        if matrix.trace and matrix.trace.offer then return { matrix.trace.offer() } end
        return original(...)
    end
end
function wrappers.selectDoctrineTarget(original)
    return function(...)
        local result, untilAt = original(...)
        matrix.observe("doctrine", result and result.actor or false)
        return result, untilAt
    end
end
function wrappers.selectViablePair(original)
    return function(context, ...)
        -- The capture is also used by the direct doctrine probes with the old hook signature.
        if select("#", ...) > 0 then
            return LivingFellows.Combat._selectViablePairForTests(context, ...)
        end
        local pair = original(context)
        if matrix.trace then matrix.trace.picked = pair and pair.action end
        matrix.observe("pair", pair and matrix.action(pair.action) or false)
        return pair
    end
end
function wrappers.rangedReposition(original)
    return function(...)
        local action, row = original(...)
        matrix.observe("ranged_spacing", matrix.action(action))
        return action, row
    end
end
function wrappers.tacticalAssessment(original)
    return function(...)
        local result = original(...)
        matrix.observe("assessment", { overrun = result.overrun, cause = result.cause,
            localKite = result.localKite ~= nil })
        return result
    end
end
function wrappers.executeRetreat(original)
    return function(...)
        local accepted, reason = original(...)
        matrix.observe("retreat", { accepted = accepted, reason = reason })
        return accepted, reason
    end
end
function wrappers.tryShoveFollowUp(original)
    return function(...)
        local accepted, reason = original(...)
        if accepted or reason then
            matrix.observe("shove_follow_up", { accepted = accepted, reason = reason })
        end
        return accepted, reason
    end
end
function wrappers.claimTarget(original)
    return function(target, actor, now, cohort, role, phase, distance)
        local granted, claim = original(target, actor, now, cohort, role, phase, distance)
        matrix.observe("lane_claim", { target = target, role = granted, phase = phase })
        return granted, claim
    end
end
function wrappers.execute(original)
    return function(actor, player, snapshot, target, weapon, action, ...)
        matrix.observe("execute", { target = target and target.actor, action = matrix.action(action) })
        local accepted, reason = original(actor, player, snapshot, target, weapon, action, ...)
        matrix.observe("execute_result", { accepted = accepted, reason = reason })
        return accepted, reason
    end
end

SC_TEST_LOCAL_WRAPPERS = { ["SCCombat.lua"] = table.concat({
    "actionUtilities", "selectDoctrineTarget", "selectViablePair", "rangedReposition",
    "tacticalAssessment", "executeRetreat", "tryShoveFollowUp", "claimTarget", "execute",
}, " ") }
SC_TEST_LOCAL_CAPTURES = { ["SCCombat.lua"] = "selectViablePair" }

function SC_TEST_WRAP_LOCAL(module, name, original)
    assert(module == "SCCombat" and type(original) == "function", "missing combat test seam " .. name)
    return assert(wrappers[name], name)(original)
end
