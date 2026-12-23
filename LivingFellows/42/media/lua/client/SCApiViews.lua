-- SPDX-License-Identifier: MIT
LivingFellows = LivingFellows or {}
local SC = LivingFellows

local Views = {}
local nowMs, recordMetric, campReader

function Views.setPerformance(performance)
    nowMs = performance and performance.preciseNowMs or nil
    recordMetric = performance and performance.record or nil
end

function Views.list()
    return SC.CompanionView.listIds()
end

local function read(metric, id, includePeople, details, relationship)
    local started = nowMs and nowMs()
    local ok, snapshot = pcall(SC.CompanionView.snapshot, id, nil, true, includePeople, details, relationship)
    if started ~= nil and recordMetric then
        recordMetric(metric, nil, math.max(0, nowMs() - started))
    end
    if ok then return snapshot end
    return nil
end

function Views.get(id)
    return read("api.companions.get", id)
end

-- relationship adds the API 1.4 trust and bond block for recruited companions.
function Views.readCompanion(id, relationship)
    return read("api.companions.get", id, false, true, relationship == true)
end

function Views.readPerson(id, relationship)
    return read("api.people.get", id, true, true, relationship == true)
end

function Views.bindCamp(reader)
    campReader = type(reader) == "function" and reader or nil
end

function Views.camp()
    if not campReader then return nil end
    local ok, snapshot = pcall(campReader)
    if ok then return snapshot end
    return nil
end

SC.ApiHost.views = Views
