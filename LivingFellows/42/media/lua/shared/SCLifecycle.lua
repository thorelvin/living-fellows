-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows
if SC.Lifecycle then return SC.Lifecycle end
local Lifecycle = {}
SC.Lifecycle = Lifecycle

local channels = {}
local nextFailureLog = {}
local failureCooldownMs = 60000
local noHandlers = {}

function Lifecycle.on(event, name, fn, options)
    local handlers = {}
    for _, handler in ipairs(channels[event] or noHandlers) do
        if handler.name ~= name then handlers[#handlers + 1] = handler end
    end
    options = options or {}
    handlers[#handlers + 1] = {
        name = name, fn = fn, order = options.order or 0,
        veto = options.veto == true, prefix = options.prefix,
    }
    table.sort(handlers, function(first, second)
        if first.order ~= second.order then return first.order < second.order end
        return first.name < second.name
    end)
    channels[event] = handlers
end

function Lifecycle.has(event)
    return channels[event] ~= nil
end

function Lifecycle.prepare(event, ...)
    for _, handler in ipairs(channels[event] or noHandlers) do
        if handler.veto then
            local called, accepted, reason = pcall(handler.fn, ...)
            if not called or accepted ~= true then
                local failure = (called and reason) or accepted
                if handler.prefix then failure = handler.prefix .. tostring(failure) end
                return false, failure
            end
        end
    end
    return true
end

local function logFailure(event, name, reason)
    local key = event .. ":" .. name
    local now = type(getTimestampMs) == "function" and tonumber(getTimestampMs()) or 0
    if now < (nextFailureLog[key] or 0) then return end
    nextFailureLog[key] = now + failureCooldownMs
    print("[LivingFellows][lifecycle] " .. event .. " " .. name .. " failed: " .. tostring(reason))
end

function Lifecycle.notify(event, ...)
    for _, handler in ipairs(channels[event] or noHandlers) do
        if not handler.veto then
            local called, failure = pcall(handler.fn, ...)
            if not called then pcall(logFailure, event, handler.name, failure) end
        end
    end
end

-- These events have one owner. The caller keeps the original return values
-- and decides whether an exception should abort this phase or be caught.
function Lifecycle.call(event, ...)
    local handlers = channels[event]
    if handlers == nil then return end
    if #handlers ~= 1 then error("expected one lifecycle handler for " .. event, 2) end
    return handlers[1].fn(...)
end

-- Dormancy, vehicle storage and saved recovery can retain a companion's
-- identity after its native actor leaves the registry.
function Lifecycle.isGone(id)
    local registry = SC.Registry
    if type(id) ~= "string" or type(registry) ~= "table"
        or type(registry.byId) ~= "function" then return false end
    local okay, record = pcall(registry.byId, id)
    if not okay then return false end
    if record ~= nil then return false, record end
    if SC.Vehicle and type(SC.Vehicle.contains) == "function" and SC.Vehicle.contains(id) then return false end
    local persistence = SC.Persistence
    if type(persistence) == "table" then
        if type(persistence.restoreStatus) == "function"
            and persistence.restoreStatus() ~= true then return false end
        if type(persistence.isPending) == "function"
            and persistence.isPending(id) == true then return false end
        -- Validation failures live outside the spawn queue until a player retries.
        if type(persistence.pendingRestoreStatus) == "function"
            and persistence.pendingRestoreStatus(id) == "quarantined" then return false end
    end
    return true
end

return Lifecycle
