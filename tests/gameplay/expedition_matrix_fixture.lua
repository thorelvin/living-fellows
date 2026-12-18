-- SPDX-License-Identifier: MIT
-- Shared instrumentation for the stock expedition matrix.
local M = {}
SC_TEST_EXPEDITION_MATRIX = M
SC_TEST_LOCAL_CAPTURES = {}
SC_TEST_LOCAL_WRAPPERS = {}
local overrides = {}
local rows, keys, counts = {}, {}, {}
M.counts = counts

local function register(target, file, names)
    local list, seen = {}, {}
    for name in ((target[file] or "") .. " " .. names):gmatch("%S+") do
        if not seen[name] then
            list[#list + 1] = name
            seen[name] = true
        end
    end
    target[file] = table.concat(list, " ")
end

function M.captures(file, names)
    register(SC_TEST_LOCAL_CAPTURES, file, names)
end

function M.wrappers(file, names)
    register(SC_TEST_LOCAL_WRAPPERS, file, names)
end

local function pack(...)
    return { n = select("#", ...), ... }
end

local function finish(result)
    if not result[1] then error(result[2], 0) end
    return unpack(result, 2, result.n)
end

function M.withLocalOverrides(replacements, callback)
    local previous = overrides
    overrides = replacements
    local result = pack(pcall(callback))
    overrides = previous
    return finish(result)
end

function M.withOverrides(callback)
    local previous = {}
    local function set(target, key, value)
        previous[#previous + 1] = { target, key, target[key] }
        target[key] = value
    end
    local result = pack(pcall(callback, set))
    for index = #previous, 1, -1 do
        local entry = previous[index]
        entry[1][entry[2]] = entry[3]
    end
    return finish(result)
end

function SC_TEST_WRAP_LOCAL(owner, name, original)
    assert(type(original) == "function", "invalid expedition instrumentation " .. owner .. "." .. name)
    return function(...)
        local replacement = overrides[owner .. "." .. name] or overrides[name]
        if replacement then return replacement(...) end
        return original(...)
    end
end

local escapedByte = {}
for byte = 0, 255 do
    if byte < 32 or byte >= 127 or string.find("%|{},=", string.char(byte), 1, true) then
        escapedByte[byte] = string.format("%%%02X", byte)
    end
end

local function escape(text)
    local parts, start = {}, 1
    for index = 1, #text do
        local byte = string.byte(text, index)
        local escaped = escapedByte[byte]
        if escaped or byte > 255 then
            parts[#parts + 1] = string.sub(text, start, index - 1)
            parts[#parts + 1] = escaped or string.format("%%u%04X", byte)
            start = index + 1
        end
    end
    if start == 1 then return text end
    parts[#parts + 1] = string.sub(text, start)
    return table.concat(parts)
end

function M.assertGapKeys()
    local seen = {}
    for line in SC_TEST_EXPEDITION_GAPS:gmatch("[^\r\n]+") do
        local key = line:match("^(%S+) | ")
        assert(key and keys[key], "expedition gap has no recorded row: " .. line)
        assert(not seen[key], "duplicate expedition gap " .. key)
        seen[key] = true
    end
end

local function encode(value, active)
    local kind = type(value)
    if kind == "nil" then return "~" end
    if kind == "boolean" then return tostring(value) end
    if kind == "number" then return "n:" .. tostring(value) end
    if kind == "string" then return "s:" .. escape(value) end
    assert(kind == "table", "non-observable expedition value: " .. kind)
    assert(not active[value], "cycle in expedition observation")
    active[value] = true
    local members = {}
    for key, member in pairs(value) do
        assert(type(key) == "string" or type(key) == "number", "invalid expedition observation key")
        members[#members + 1] = encode(key, active) .. "=" .. encode(member, active)
    end
    table.sort(members)
    active[value] = nil
    return "{" .. table.concat(members, ",") .. "}"
end

function M.emit(section, key, ...)
    local name = section .. "/" .. key
    assert(not keys[name], "duplicate expedition observation " .. name)
    local fields = {}
    for index = 1, select("#", ...) do
        fields[index] = encode(select(index, ...), {})
    end
    keys[name] = true
    counts[section] = (counts[section] or 0) + 1
    rows[#rows + 1] = name .. " -> " .. table.concat(fields, "|")
end

function M.golden()
    table.sort(rows)
    return table.concat(rows, "\n")
end

M.captures("SCExpedition.lua",
    "pulseScout unstartedSearchReturn validProgressReport copyProgressReport validDebrief pendingDeliveries")
