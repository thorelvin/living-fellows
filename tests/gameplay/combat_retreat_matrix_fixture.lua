-- SPDX-License-Identifier: MIT
-- Observations and probes are defined before the real combat module is loaded.
local matrix = { rows = {}, seen = {}, counts = {}, wrap = {} }
SC_COMBAT_RETREAT_MATRIX = matrix
SC_TEST_LOCAL_CAPTURES = { ["SCCombat.lua"] = "retreatPlans targetClaims actorClaims" }
SC_TEST_LOCAL_WRAPPERS = { ["SCCombat.lua"] = "" }
SC_TEST_LOCAL_PROBES = {}

function SC_TEST_WRAP_LOCAL(module, name, original)
    assert(module == "SCCombat", "unexpected retreat matrix wrapping " .. module)
    return assert(matrix.wrap[name], name)(original)
end

local function encode(value)
    local kind = type(value)
    if kind == "nil" then return "-" end
    if kind == "number" then
        return string.format("%.6f", math.abs(value) < 0.0000005 and 0 or value)
    end
    if kind ~= "table" then return tostring(value) end
    if value.id and type(value.getX) == "function" then return value.id end
    local entries, fields = {}, {}
    for _, element in ipairs(value) do entries[#entries + 1] = encode(element) end
    for key in pairs(value) do
        if type(key) == "string" then fields[#fields + 1] = key end
    end
    table.sort(fields)
    for _, key in ipairs(fields) do entries[#entries + 1] = key .. "=" .. encode(value[key]) end
    return "{" .. table.concat(entries, ",") .. "}"
end

function matrix.emit(section, name, observation)
    local key = section .. "/" .. name
    assert(not matrix.seen[key], "duplicate combat retreat matrix case " .. key)
    matrix.seen[key] = true
    matrix.counts[section] = (matrix.counts[section] or 0) + 1
    matrix.rows[#matrix.rows + 1] = key .. " -> " .. encode(observation)
end
