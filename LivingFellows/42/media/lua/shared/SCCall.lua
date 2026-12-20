-- SPDX-License-Identifier: MIT

if type(require) == "function" then pcall(require, "SCNamespace") end

LivingFellows = LivingFellows or {}
local SC = LivingFellows
SC.Call = SC.Call or {}

local Call = SC.Call
local unpackFn = table.unpack or unpack
local methodCache = {}
local missingMethodCache = {}
local staticCache = {}
local nativeCallTracer = nil
local nextCleanupLog = {}
local cleanupLogCooldownMs = 60000

local engineFailures = {}
local engineFailureCount = 0

local function printEngineFailure(name, message)
    local firstLine = tostring(message):match("^[^\r\n]*")
    print("[LivingFellows][engine] " .. name .. " threw: " .. firstLine)
end

local function logEngineFailure(name, message)
    if type(name) ~= "string" or engineFailures[name] or engineFailureCount >= 256 then return end
    engineFailures[name] = true
    engineFailureCount = engineFailureCount + 1
    pcall(printEngineFailure, name, message)
end

Call.logEngineFailure = logEngineFailure

-- Observe the protected status without packing or truncating the result.
local function engineResult(name, ok, ...)
    if not ok then logEngineFailure(name, ...) end
    return ok, ...
end

local function lookupMember(object, name)
    return object[name]
end

-- Kahlua gives every exposed Java class a metatable. A Java object whose class
-- Build 42 does not expose has none, and indexing it throws; Kahlua then prints
-- a Java stack trace to the log even though the lookup runs inside pcall. Such
-- a value is refused up front. Strings keep their library methods.
local function unindexable(object)
    return type(object) ~= "table" and type(object) ~= "string"
        and getmetatable(object) == nil
end

-- Kahlua exposes one stable metatable per Java class. Lua fixtures may install
-- instance-specific functions, so only Java lookups are cached. A bridge
-- exposure generation resets both successful and missing-method entries.
local function resolveMethod(object, name)
    if type(name) ~= "string" then return false, "method name must be a string" end
    if object == nil then return false, "object unavailable" end
    if type(object) ~= "table" then
        local metatable = getmetatable(object)
        if metatable ~= nil then
            local byName = methodCache[metatable]
            local cached = byName and byName[name] or nil
            if cached ~= nil then return true, cached, true end
            local missing = missingMethodCache[metatable]
            if missing and missing[name] then
                return false, "method unavailable: " .. tostring(name)
            end
            local lookupOk, callback = pcall(lookupMember, object, name)
            if not lookupOk then return false, tostring(callback) end
            if type(callback) ~= "function" then
                if type(object) ~= "string" then
                    if missing == nil then
                        missing = {}
                        missingMethodCache[metatable] = missing
                    end
                    missing[name] = true
                end
                return false, "method unavailable: " .. tostring(name)
            end
            if byName == nil then
                byName = {}
                methodCache[metatable] = byName
            end
            byName[name] = callback
            return true, callback, true
        end
    end
    if unindexable(object) then return false, "object type is not exposed to Lua" end
    local lookupOk, callback = pcall(lookupMember, object, name)
    if not lookupOk then return false, tostring(callback) end
    if type(callback) ~= "function" then
        return false, "method unavailable: " .. tostring(name)
    end
    return true, callback, false
end

function Call.resolve(object, name)
    return resolveMethod(object, name)
end

local function resolveStatic(object, name)
    if type(name) ~= "string" then return false, "static method name must be a string" end
    if object == nil then return false, "object unavailable" end
    if type(object) ~= "table" then
        local metatable = getmetatable(object)
        if metatable ~= nil then
            local byName = staticCache[metatable]
            local cached = byName and byName[name] or nil
            if cached ~= nil then return true, cached, true end
            local lookupOk, callback = pcall(lookupMember, object, name)
            if not lookupOk then return false, tostring(callback) end
            if type(callback) ~= "function" then
                return false, "static method unavailable: " .. tostring(name)
            end
            if byName == nil then
                byName = {}
                staticCache[metatable] = byName
            end
            byName[name] = callback
            return true, callback, true
        end
    end
    if unindexable(object) then return false, "object type is not exposed to Lua" end
    local lookupOk, callback = pcall(lookupMember, object, name)
    if not lookupOk then return false, tostring(callback) end
    if type(callback) ~= "function" then
        return false, "static method unavailable: " .. tostring(name)
    end
    return true, callback, false
end

local function traceNative(name, isNative)
    if isNative and nativeCallTracer ~= nil then nativeCallTracer(name) end
end

function Call.traceResolved(name, isNative)
    traceNative(name, isNative)
end

function Call.pack(...)
    return { n = select("#", ...), ... }
end

function Call.unpack(values, first, last)
    if type(values) ~= "table" then return end
    return unpackFn(values, first or 1, last or values.n or #values)
end

function Call.protected(callback, ...)
    if type(callback) ~= "function" then
        return false, "callback unavailable"
    end
    local values = Call.pack(pcall(callback, ...))
    if values[1] ~= true then
        return false, values[2]
    end
    return true, Call.unpack(values, 2, values.n)
end

local function logCleanupFailure(subsystem, label, reason)
    local key = subsystem .. ":" .. label
    local now = type(getTimestampMs) == "function" and tonumber(getTimestampMs()) or 0
    if now < (nextCleanupLog[key] or 0) then return end
    nextCleanupLog[key] = now + cleanupLogCooldownMs
    if reason == nil then reason = "returned false" end
    print("[LivingFellows][cleanup] " .. subsystem .. " " .. label .. " failed: " .. tostring(reason))
end

local function checkedResult(subsystem, label, expectedReason, called, ...)
    local success, reason = ...
    if not called then
        pcall(logCleanupFailure, subsystem, label, success)
    elseif success == false then
        local expected = expectedReason ~= nil and (
            (expectedReason == false and reason == nil)
            or (type(expectedReason) == "string" and expectedReason == reason)
            or (type(expectedReason) == "table" and reason ~= nil and expectedReason[reason] == true)
        )
        if not expected then pcall(logCleanupFailure, subsystem, label, reason) end
    end
    return called, ...
end

-- Preserve the complete protected-call tuple, including nils. A refused
-- release remains the caller's responsibility after it has been logged.
function Call.checked(subsystem, label, callback, ...)
    return checkedResult(subsystem, label, nil, pcall(callback, ...))
end

-- Some cleanup APIs return false when the resource is already absent. Exempt
-- only the known refusal reason, with false standing for no supplied reason.
-- Exceptions always log, even if the error happens to match an exempt reason.
function Call.checkedUnless(subsystem, label, expectedReason, callback, ...)
    return checkedResult(subsystem, label, expectedReason, pcall(callback, ...))
end

function Call.method(object, name, ...)
    local resolved, callback, isNative = resolveMethod(object, name)
    if not resolved then return false, callback end
    if isNative and nativeCallTracer ~= nil then nativeCallTracer(name) end
    return engineResult(name, pcall(callback, object, ...))
end

function Call.static(object, name, ...)
    local resolved, callback, isNative = resolveStatic(object, name)
    if not resolved then return false, callback end
    if isNative and nativeCallTracer ~= nil then nativeCallTracer(name) end
    return engineResult(name, pcall(callback, ...))
end

-- Value-first adapter used by gameplay code. Its ordering and fixed four-value
-- tail intentionally match the historical U.call contract.
function Call.value(object, name, ...)
    local resolved, callback, isNative = resolveMethod(object, name)
    if not resolved then return nil, false end
    traceNative(name, isNative)
    local count = select("#", ...)
    local ok, a, b, c, d
    if count == 0 then ok, a, b, c, d = pcall(callback, object)
    elseif count == 1 then
        local x = ...
        ok, a, b, c, d = pcall(callback, object, x)
    elseif count == 2 then
        local x, y = ...
        ok, a, b, c, d = pcall(callback, object, x, y)
    elseif count == 3 then
        local x, y, z = ...
        ok, a, b, c, d = pcall(callback, object, x, y, z)
    else ok, a, b, c, d = pcall(callback, object, ...) end
    if not ok then
        logEngineFailure(name, a)
        return nil, false, tostring(a)
    end
    return a, true, b, c, d
end

function Call.resetMethodCache()
    methodCache = {}
    missingMethodCache = {}
    staticCache = {}
    return true
end

function Call.setNativeCallTracer(callback)
    nativeCallTracer = type(callback) == "function" and callback or nil
    return nativeCallTracer ~= nil
end

return Call
