-- SPDX-License-Identifier: MIT
-- Configure local observations before the pinned runner loads the controller.
local M = {}
SC_DOWNTIME_MATRIX = M
SC_TEST_LOCAL_CAPTURES = {
    ["SCDowntime.lua"] = "candidates beginActivity finishActivity failActivity releaseDowntimeResources reserveActivity beginSupervisedActivity ActivityUpdate reservationHeldByOther",
}

M.kinds = {
    "sit", "rest_bed", "rest_floor", "wash_self", "wash_equipment", "wash_bandage", "shower",
    "tv_watch", "radio_listen", "radio_setup", "computer_use", "read", "write_diary", "study_corpse",
    "pay_respects", "repair", "craft_supply", "patch", "clean_base", "tidy_camp", "gear_check", "radio_check",
    "smoke_break", "drink_break", "leader_check_in", "window_watch", "weather_recovery", "workout", "replace_bandage",
}

local rows, counts, keys = {}, {}, {}

local function quote(value)
    return (value:gsub("[%%|{},=\r\n\t]", function(character)
        return string.format("%%%02X", string.byte(character))
    end))
end

local function encode(value, parents)
    local kind = type(value)
    if kind == "nil" then return "~" end
    if kind == "boolean" then return tostring(value) end
    if kind == "number" then return "n:" .. tostring(value) end
    if kind == "string" then return "s:" .. quote(value) end
    assert(kind == "table" and not parents[value], "invalid observable downtime value " .. kind)
    parents[value] = true
    local fields = {}
    for key, member in pairs(value) do
        assert(type(key) == "string" or type(key) == "number", "invalid downtime observation key")
        fields[#fields + 1] = encode(key, parents) .. "=" .. encode(member, parents)
    end
    table.sort(fields)
    parents[value] = nil
    return "{" .. table.concat(fields, ",") .. "}"
end

function M.row(section, key, value)
    local name = section .. "/" .. key
    assert(not keys[name], "duplicate downtime observation " .. name)
    keys[name] = true
    counts[section] = (counts[section] or 0) + 1
    rows[#rows + 1] = name .. " -> " .. encode(value, {})
end

function M.finalize()
    local coverage = {}
    for section, count in pairs(counts) do coverage[#coverage + 1] = section .. "=" .. count end
    local declared = {}
    for line in SC_TEST_DOWNTIME_GAPS:gmatch("[^\r\n]+") do
        local key, current, adjacent, source = line:match("^(%S+) | ([^|]+) | ([^|]+) | ([^|]+)$")
        assert(key and current and adjacent and source and keys[key], "downtime gap without an observation: " .. line)
        assert(not declared[key], "duplicate downtime gap " .. key)
        declared[key] = true
    end
    table.sort(coverage)
    table.sort(rows)
    SC_TEST_GOLDEN = table.concat(rows, "\n")
    SC_TEST_REPORT = "DOWNTIME_MATRIX_PASS kinds=" .. #M.kinds .. " rows=" .. #rows .. " " .. table.concat(coverage, " ")
end
