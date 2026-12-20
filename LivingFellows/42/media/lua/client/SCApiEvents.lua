-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local Host = SC.ApiHost
local Lifecycle = SC.Lifecycle
local Events = {}
Host.events = Events

local capacity, frameLimit = 256, 16
local listeners = {}
local ring, head, count = {}, 1, 0
local sequence, dropped, attached, privateCount = 0, 0, 0, 0
local scheduler, preciseNow, deliveringPrivate

local hooks = {
    ["companion.recruited"] = function(fn)
        if fn then Lifecycle.on("companion.recruited", "api", fn)
        else Lifecycle.off("companion.recruited", "api") end
    end,
    ["companion.died"] = function(fn)
        if fn then Lifecycle.on("companion.died", "api", fn)
        else Lifecycle.off("companion.died", "api") end
    end,
    ["companion.left"] = function(fn)
        if fn then Lifecycle.on("companion.left", "api", fn)
        else Lifecycle.off("companion.left", "api") end
    end,
    ["order.changed"] = function(fn)
        if fn then Lifecycle.on("order.changed", "api", fn)
        else Lifecycle.off("order.changed", "api") end
    end,
    ["trip.departed"] = function(fn)
        if fn then Lifecycle.on("trip.departed", "api", fn)
        else Lifecycle.off("trip.departed", "api") end
    end,
    ["trip.returned"] = function(fn)
        if fn then Lifecycle.on("trip.returned", "api", fn)
        else Lifecycle.off("trip.returned", "api") end
    end,
    ["game.ready"] = function(fn)
        if fn then Lifecycle.on("game.ready", "api", fn)
        else Lifecycle.off("game.ready", "api") end
    end,
}

local function id(value)
    return type(value) == "string" and #value <= 96 and string.sub(value, 1, 3) == "sc-"
end

local function membersCopy(source)
    if type(source) ~= "table" or getmetatable(source) ~= nil or #source > 4 then return end
    local copy, seen = {}, 0
    for index, value in pairs(source) do
        if type(index) ~= "number" or index < 1 or index > #source or index % 1 ~= 0
            or not id(value) then return end
        copy[index] = value
        seen = seen + 1
    end
    if seen == #source then return copy end
end

local function copyPayload(name, source)
    if type(source) ~= "table" or getmetatable(source) ~= nil then return end
    local copy = {}
    for _, field in ipairs(Lifecycle.contracts[name].payload) do
        local value = source[field]
        if field == "members" then
            value = membersCopy(value)
            if not value then return end
        elseif field == "companion" then
            if not id(value) then return end
        elseif field == "at" or field == "serial" then
            if type(value) ~= "number" or value ~= value or value < 0 or value == math.huge then return end
        elseif field ~= "previous" or value ~= nil then
            if type(value) ~= "string" or #value == 0 or #value > 96 then return end
        end
        copy[field] = value
    end
    return copy
end

local function pop()
    local entry = ring[head]
    ring[head], head, count = nil, head % capacity + 1, count - 1
    if entry.record then privateCount = privateCount - 1 end
    return entry
end

local function push(entry)
    if count == capacity then
        pop()
        dropped = dropped + 1
    end
    sequence = sequence + 1
    local index = (head + count - 1) % capacity + 1
    entry.sequence = sequence
    ring[index], count = entry, count + 1
    if entry.record then privateCount = privateCount + 1 end
end

local function enqueue(name, source)
    -- Runtime also notifies its internal listeners on a bridge-disabled commit.
    if name == "game.ready" and (not SC.State or SC.State.active ~= true) then return end
    local channel = listeners[name]
    if not channel then return end
    local payload = copyPayload(name, source)
    if not payload then return end
    push({ channel = channel, targets = channel.ordered, cursor = 1, name = name, data = payload })
end

local adjustSchedule
local function deliver(_, remaining)
    local hadPrivate = privateCount > 0
    local through = sequence
    local started = preciseNow and preciseNow()
    for _ = 1, frameLimit do
        local entry = ring[head]
        if not entry or entry.sequence > through
            or started and preciseNow() - started >= remaining then break end
        if entry.record then
            local enabled = not Host.disabledReason(entry.record, entry.surface)
            if enabled and not Host.isActive(entry.record) then break end
            pop()
            if enabled then
                deliveringPrivate = true
                Host.guard(entry.record, entry.surface, entry.name, entry.callback, entry.data, entry.outcome)
                deliveringPrivate = false
            end
        else
            local target = entry.targets[entry.cursor]
            entry.cursor = entry.cursor + 1
            if entry.cursor > #entry.targets then pop() end
            if entry.channel.byId[target.record.id] == target and Host.isActive(target.record) then
                local data = copyPayload(entry.name, entry.data)
                Host.guard(target.record, "events", entry.name, target.callback, data)
            end
        end
    end
    if hadPrivate and attached == 0 and privateCount == 0 then
        ring, head, count = {}, 1, 0
        adjustSchedule()
    end
    return true, nil, count > 0
end

adjustSchedule = function()
    if not scheduler then return end
    if attached > 0 or privateCount > 0 then
        local priority = scheduler.lowestStockPriority("background") - 1
        scheduler.register("api.events", 1, priority, deliver, {
            lane = "background", addon = true, continuations = true, fixedInterval = true,
        })
    else
        scheduler.unregister("api.events")
    end
end

function Events.startRuntime(tasks, clock)
    scheduler, preciseNow = tasks, clock
    if attached > 0 or privateCount > 0 then adjustSchedule() end
end

-- Only the job and downtime adapters enqueue their own finish callbacks.
-- A bound add-on can stage delivery while the runtime is being restored.
function Events.defer(record, surface, kind, callback, first, outcome)
    if surface ~= "jobs" and surface ~= "downtime" then return false, "finish_surface_invalid" end
    local registered = false
    for _, candidate in ipairs(Host.ordered()) do
        if candidate == record then
            registered = candidate.bound == true
            break
        end
    end
    if not registered or Host.disabledReason(record, surface) then return false, "addon_disabled" end
    local prefix = record.id .. ":"
    if type(kind) ~= "string" or #kind > 96 or string.sub(kind, 1, #prefix) ~= prefix
        or not string.match(string.sub(kind, #prefix + 1), "^[a-z0-9][a-z0-9_%-]*$")
        or type(callback) ~= "function" then
        return false, "finish_callback_invalid"
    end
    if outcome ~= "completed" and outcome ~= "cancelled" and outcome ~= "failed" then
        return false, "finish_outcome_invalid"
    end
    local payload = first
    if surface == "jobs" then
        if type(first) ~= "table" or getmetatable(first) ~= nil
            or type(first.id) ~= "string" or #first.id < 5 or #first.id > 96
            or string.sub(first.id, 1, 4) ~= "job:" or first.kind ~= kind
            or first.companion ~= nil and not id(first.companion)
            or first.target ~= nil and type(first.target) ~= "table" then
            return false, "finish_payload_invalid"
        end
        local target, reason = Host.copyData(first.target, { entries = 256 })
        if reason then return false, reason end
        payload = { id = first.id, kind = kind, companion = first.companion, target = target }
    elseif not id(first) then
        return false, "finish_payload_invalid"
    end
    local wake = attached == 0 and privateCount == 0 and not deliveringPrivate
    push({ record = record, surface = surface, name = kind,
        callback = callback, data = payload, outcome = outcome })
    if wake then adjustSchedule() end
    return true
end

local function attach(record, name, callback)
    local channel = listeners[name]
    local opening = channel == nil
    if opening then
        if not callback then return end
        channel = { byId = {} }
        listeners[name] = channel
    end
    if callback then channel.byId[record.id] = { record = record, callback = callback }
    else channel.byId[record.id] = nil end
    local ordered = {}
    for _, subscription in pairs(channel.byId) do ordered[#ordered + 1] = subscription end
    table.sort(ordered, function(a, b) return a.record.id < b.record.id end)
    channel.ordered = ordered
    if #ordered == 0 then
        hooks[name](nil)
        listeners[name] = nil
        attached = attached - 1
        if attached == 0 and privateCount == 0 and not deliveringPrivate then
            ring, head, count = {}, 1, 0
            adjustSchedule()
        end
    elseif opening then
        hooks[name](function(payload) enqueue(name, payload) end)
        attached = attached + 1
        if attached == 1 and privateCount == 0 and not deliveringPrivate then adjustSchedule() end
    end
end

function Events.set(record, name, callback)
    record.eventListeners = record.eventListeners or {}
    record.eventListeners[name] = callback
    if record.bound and not Host.disabledReason(record, "events") then attach(record, name, callback) end
    return true
end

function Events.dropped()
    return dropped
end

Host.bindAtSeal("events", function(record, summary)
    for name, callback in pairs(record.eventListeners or {}) do
        attach(record, name, callback)
        summary.listeners = summary.listeners + 1
    end
end)

Host.onDisable("events", function(record)
    for name in pairs(record.eventListeners or {}) do attach(record, name, nil) end
end)

return Events
