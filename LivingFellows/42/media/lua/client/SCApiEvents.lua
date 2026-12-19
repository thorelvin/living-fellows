-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local Host = SC.ApiHost
local Lifecycle = SC.Lifecycle
local Events = {}
Host.events = Events

local capacity, frameLimit = 256, 16
local listeners = {}
local ring, head, count = {}, 1, 0
local sequence, dropped, attached = 0, 0, 0
local scheduler, preciseNow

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
    return entry
end

local function enqueue(name, source)
    -- Runtime also notifies its internal listeners on a bridge-disabled commit.
    if name == "game.ready" and (not SC.State or SC.State.active ~= true) then return end
    local channel = listeners[name]
    if not channel then return end
    local payload = copyPayload(name, source)
    if not payload then return end
    if count == capacity then
        pop()
        dropped = dropped + 1
    end
    sequence = sequence + 1
    local index = (head + count - 1) % capacity + 1
    ring[index] = { channel = channel, targets = channel.ordered, cursor = 1,
        name = name, data = payload, sequence = sequence }
    count = count + 1
end

local function deliver(_, remaining)
    local through = sequence
    local started = preciseNow and preciseNow()
    for _ = 1, frameLimit do
        local entry = ring[head]
        if not entry or entry.sequence > through
            or started and preciseNow() - started >= remaining then break end
        local target = entry.targets[entry.cursor]
        entry.cursor = entry.cursor + 1
        if entry.cursor > #entry.targets then pop() end
        if entry.channel.byId[target.record.id] == target and Host.isActive(target.record) then
            local data = copyPayload(entry.name, entry.data)
            Host.guard(target.record, "events", entry.name, target.callback, data)
        end
    end
    return true, nil, count > 0
end

local function adjustSchedule()
    if not scheduler then return end
    if attached > 0 then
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
    if attached > 0 then adjustSchedule() end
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
        if attached == 0 then
            ring, head, count = {}, 1, 0
            adjustSchedule()
        end
    elseif opening then
        hooks[name](function(payload) enqueue(name, payload) end)
        attached = attached + 1
        if attached == 1 then adjustSchedule() end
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
