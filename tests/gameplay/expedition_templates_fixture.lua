-- SPDX-License-Identifier: MIT
-- Establish a single closure for each exact inline or factory expression in
-- both row declarations. Named callbacks already share their lexical owner.
local stock = assert(SC_TEST_TRIP_0418)
local liveCallbacks, stockCallbacks = {}, {}

local function callbackAt(key, value)
    assert(type(value) == "function", key .. " no longer produces a callback")
    if SC_TEST_TRIP_REPLAYING_0418 then
        assert(not stockCallbacks[key], key .. " replayed twice")
        stockCallbacks[key] = true
        return assert(liveCallbacks[key], key .. " missing from candidate rows")
    end
    assert(not liveCallbacks[key], key .. " constructed twice")
    liveCallbacks[key] = value
    return value
end

function SC_TEST_TRIP_CALLBACK(key, value, fields)
    if not fields then return callbackAt(key, value) end
    -- Only canonicalize closures allocated by the factory itself. Callbacks
    -- supplied as its arguments keep their independently checked references.
    for _, field in ipairs(fields) do
        value[field] = callbackAt(key .. "." .. field, value[field])
    end
    return value
end

function SC_TEST_TRIP_CALLBACK_COUNT()
    local count = 0
    for key in pairs(liveCallbacks) do
        assert(stockCallbacks[key], key .. " missing from stock rows")
        count = count + 1
    end
    return count
end

local function replaceOnce(text, original, replacement)
    local first, last = text:find(original, 1, true)
    assert(first and not text:find(original, last + 1, true), "invalid stock callback provenance")
    return text:sub(1, first - 1) .. replacement .. text:sub(last + 1)
end

-- Kahlua checks each exact source needle once before inserting either copy.
-- Run the old constructor in the same scope, with the same named functions.
local probes, replay = {}, stock.rows
for _, spec in ipairs(stock.callbacks) do
    local key, first, last, fields = spec[1], spec[2], spec[3], spec[4]
    local expression = stock.rows:sub(first, last)
    local replacement = 'SC_TEST_TRIP_CALLBACK("' .. key .. '", ' .. expression
    if fields then
        replacement = replacement .. ', { "' .. table.concat(fields, '", "') .. '" }'
    end
    replacement = replacement .. ")"
    probes[#probes + 1] = { expression, replacement }
    replay = replaceOnce(replay, expression, replacement)
end
-- Keep the stock Search and Fishing policy shared within the replay, with its
-- original fields. The live table now has its own delivery policy additions.
local stockSearchIntegration = [[
local searchIntegration = {
    create = false, cargo = false, validate = false,
    updateBeforeReady = false, updateReady = false, updateNoItem = false, updateItem = false,
}
local liveIntegrationPolicy = Plan.integrationPolicy
Plan.integrationPolicy = function(options)
    local policy = liveIntegrationPolicy(options)
    policy.floorCargo = nil
    return policy
end
]]
probes[#probes + 1] = {
    "\nreturn Kinds\n",
    "\nSC_TEST_TRIP_REPLAYING_0418 = true\n" .. stockSearchIntegration .. "SC_TEST_TRIP_EXPECTED = " .. replay
        .. "\nPlan.integrationPolicy = liveIntegrationPolicy\nSC_TEST_TRIP_REPLAYING_0418 = nil\nreturn Kinds\n",
}
SC_TEST_LOCAL_PROBES = { ["SCExpeditionKinds.lua"] = probes }
