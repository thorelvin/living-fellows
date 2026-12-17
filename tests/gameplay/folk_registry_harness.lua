-- SPDX-License-Identifier: MIT
local registry = assert(SC_TEST_FOLK_REGISTRY)
registry.locals = assert(SC_TEST_CAPTURED_LOCALS.SCOddballs)
registry.definitions = {}
for _, definition in ipairs(registry.locals.definitions) do
    registry.definitions[#registry.definitions + 1] = definition
end
table.sort(registry.definitions, function(left, right) return left.id < right.id end)
assert(#registry.definitions == 82, "the frozen registry covers 82 definitions")

local function escape(value)
    return (string.gsub(value, "[%%|{},=\r\n]", function(char)
        return string.format("%%%02X", string.byte(char))
    end))
end

local function encode(value, active)
    local kind = type(value)
    if kind == "nil" then return "~" end
    if kind == "boolean" then return value and "true" or "false" end
    if kind == "number" then return "n:" .. tostring(value) end
    if kind == "string" then return "s:" .. escape(value) end
    assert(kind == "table", "non-observable registry value: " .. kind)
    assert(not active[value], "registry observation contains a cyclic table")
    active[value] = true
    local members = {}
    for key, member in pairs(value) do
        assert(type(key) ~= "table", "registry observation uses an object key")
        members[#members + 1] = encode(key, active) .. "=" .. encode(member, active)
    end
    table.sort(members)
    active[value] = nil
    return "{" .. table.concat(members, ",") .. "}"
end

local rows, counts = {}, {}
function registry.emit(family, ...)
    local fields = { family }
    for index = 1, select("#", ...) do
        fields[index + 1] = encode(select(index, ...), {})
    end
    rows[#rows + 1] = table.concat(fields, "|")
    counts[family] = (counts[family] or 0) + 1
end

registry.basics(registry)
registry.sites(registry)
registry.setup(registry)
registry.debugSpawn(registry)
assert(counts.debug == 164, "every definition must take both debug site probes")
table.sort(rows)
SC_TEST_GOLDEN = table.concat(rows, "\n")
SC_TEST_REPORT = "FOLK_REGISTRY_PASS definitions=" .. #registry.definitions .. " rows=" .. #rows
