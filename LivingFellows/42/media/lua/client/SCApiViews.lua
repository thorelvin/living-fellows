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

function Views.get(id)
    local started = nowMs and nowMs()
    local ok, snapshot = pcall(SC.CompanionView.snapshot, id, nil, true)
    if started ~= nil and recordMetric then
        recordMetric("api.companions.get", nil, math.max(0, nowMs() - started))
    end
    if ok then return snapshot end
    return nil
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
