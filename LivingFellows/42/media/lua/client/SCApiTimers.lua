-- SPDX-License-Identifier: MIT
-- One saved world-hour deadline per local name. A queued finish is only
-- a delivery attempt: the deadline stays saved until the callback can run.
local SC = LivingFellows
local Host = SC.ApiHost
local Timers = {}
SC.ApiTimers = Timers

local maximum, minimumHours, maximumHours = 32, 1 / 60, 365 * 24
local cursor = 0

-- Recompute the first deadline only on restore or a change. Its identity
-- keeps an old queued event from consuming a restarted or reloaded timer.
local function stateFor(source, previous)
    if source == nil then source = {} end
    if type(source) ~= "table" or getmetatable(source) ~= nil then return end
    local deadlines, count, first = {}, 0
    for name, due in pairs(source) do
        if count >= maximum or not SC.StableValue.isAddonName(name)
            or not SC.StableValue.isFinite(due) or due < 0 then return end
        count = count + 1
        deadlines[name] = due
        if not first or due < first.due or due == first.due and name < first.name then
            first = { name = name, due = due }
        end
    end
    if previous and first and previous.name == first.name and previous.due == first.due then first = previous end
    return { deadlines = deadlines, count = count, first = first }
end

function Timers.restore(bound, store)
    cursor = 0
    local rows = store and store.timers
    if store and rows == nil then rows = {} end
    local valid = type(rows) == "table" and getmetatable(rows) == nil
    for _, record in ipairs(bound) do
        record.timerState = valid and stateFor(rows[record.id]) or nil
    end
end

local function change(record, name, due)
    local state, updated = record.timerState, {}
    for key, value in pairs(state.deadlines) do updated[key] = value end
    updated[name] = due
    local replacement = stateFor(updated, state.first)
    if not replacement or not Host.save.writeTimers(record.id, state.deadlines,
        replacement.count > 0 and updated or nil) then return false, "api_unavailable" end
    record.timerState = replacement
    return true
end

local function lookup(record, name)
    if not Host.isActive(record) or not record.timerState or not Host.events
        or Host.disabledReason(record, "timers") then return nil, "api_unavailable" end
    if not SC.StableValue.isAddonName(name) then return nil, "timer_name_invalid" end
    local now = Host.events.worldAgeHours()
    if not now then return nil, "api_unavailable" end
    return now, record.timerState.deadlines[name]
end

function Timers.start(record, name, hours)
    local now, prior = lookup(record, name)
    if not now then return false, prior end
    if not SC.StableValue.isFinite(hours) or hours < minimumHours or hours > maximumHours then
        return false, "timer_hours_invalid"
    end
    if prior then return false, "timer_name_taken" end
    if record.timerState.count >= maximum then return false, "timer_limit" end
    if now + hours <= now then return false, "api_unavailable" end
    return change(record, name, now + hours)
end

function Timers.stop(record, name)
    local now, due = lookup(record, name)
    if not now then return false, due end
    if not due then return false, "timer_not_found" end
    return change(record, name, nil)
end

function Timers.get(record, name)
    local now, due = lookup(record, name)
    if not now then return nil, due end
    if not due then return nil, "timer_not_found" end
    return math.max(0, due - now)
end

-- One subscribed owner per event update. Do not tick missing add-ons,
-- read the save on idle frames or make elapsed time depend on frame rate.
function Timers.poll(listeners)
    cursor = cursor % #listeners + 1
    local record = listeners[cursor].record
    local first = record.timerState and record.timerState.first
    if not first or not Host.isActive(record) or Host.disabledReason(record, "timers") then return end
    local now = Host.events.worldAgeHours()
    if now and now >= (first.retryAt or first.due) then
        SC.Lifecycle.publishTimerFinished(record.id, first.name, now - first.due)
    end
end

function Timers.pending(record, name)
    local first = record.timerState and record.timerState.first
    if first and first.name == name then return first end
end

function Timers.consume(record, first)
    if Timers.pending(record, first.name) ~= first or Host.disabledReason(record, "timers") then return end
    local now = Host.events.worldAgeHours()
    if not now or now < first.due then return end
    if change(record, first.name, nil) then return now - first.due end
    -- A failed storage write keeps the deadline without hammering ModData.
    first.retryAt = now + minimumHours
end

return Timers
