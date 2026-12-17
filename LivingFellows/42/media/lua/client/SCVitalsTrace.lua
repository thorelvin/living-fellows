-- SPDX-License-Identifier: MIT
-- Opt-in, bounded probe for live CharacterStat discovery on Project Zomboid 42.x.

if not LivingFellows and type(require) == "function" then pcall(require, "SCNamespace") end

local SC = LivingFellows
SC.VitalsTrace = SC.VitalsTrace or {}
local Trace = SC.VitalsTrace

local reportedAt = {}
local reportedCount = 0

local function enabled()
    return SC.Config.get("vitalsStatTrace") == true
end

local function actorKey(record)
    if type(record) == "table" and record.id ~= nil then return tostring(record.id) end
    return tostring(type(record) == "table" and record.actor or record)
end

local function diagnostic(message)
    if SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
        pcall(SC.Diagnostics.report, "vitals-trace", nil, message)
    elseif type(print) == "function" then
        print("[LivingFellows/vitals-trace] " .. message)
    end
end

function Trace.report(record, current)
    if not enabled() then return false, "disabled" end
    if type(record) ~= "table" or record.actor == nil or SC.Vitals == nil
        or type(SC.Vitals.statVector) ~= "function" then
        return false, "unavailable"
    end
    current = tonumber(current) or 0
    local key = actorKey(record)
    local interval = math.max(1000, SC.Config.get("vitalsStatTraceIntervalMs"))
    if current - (tonumber(reportedAt[key]) or -interval) < interval then
        return false, "cooldown"
    end
    if reportedAt[key] == nil then
        local limit = math.max(1, SC.Config.get("vitalsStatTraceActorLimit"))
        if reportedCount >= limit then return false, "actor_limit" end
        reportedCount = reportedCount + 1
    end
    reportedAt[key] = current

    local vector = SC.Vitals.statVector(record.actor)
    local names = type(SC.Vitals.statNames) == "function" and SC.Vitals.statNames() or {}
    local fields = {
        "actor=" .. key,
        "doCharacterStats=" .. tostring(SC.Vitals.characterStatsEnabled()),
    }
    for _, name in ipairs(names) do
        fields[#fields + 1] = name .. "=" .. tostring(vector[name])
    end
    fields[#fields + 1] = "NICOTINE_EFFECTIVE=" .. tostring(vector.NICOTINE_EFFECTIVE)
    diagnostic(table.concat(fields, " "))
    return true
end

function Trace.snapshot()
    return {
        enabled = enabled(),
        actorCount = reportedCount,
    }
end

function Trace.reset()
    reportedAt = {}
    reportedCount = 0
    return true
end

return Trace
