-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows
local version = "1.0"
local API = { version = version, deprecated = {} }
local Host = {}
SC.API, SC.ApiHost = API, Host

local records, ordered = {}, {}
local sealBinders, disableHooks = {}, {}
local versionNotices = {}
local sealed, hasAddons, collectionClosed = false, false, false

-- The dependency loads this shared module before add-on shared handlers.
-- Close registration when world initialization begins. SCBootstrap seals
-- and binds the collected registrations before binding its world store.
if Events and Events.OnInitGlobalModData then
    Events.OnInitGlobalModData.Add(function() collectionClosed = true end)
end

local function log(message)
    if type(print) == "function" then pcall(print, "[LivingFellows/api] " .. message) end
end

local function clockMs()
    if type(getTimestampMs) == "function" then
        local okay, now = pcall(getTimestampMs)
        if okay and type(now) == "number" then return now end
    end
    return os and type(os.clock) == "function" and math.floor(os.clock() * 1000) or 0
end

local function engineFlag(callback)
    if type(callback) ~= "function" then return false end
    local okay, enabled = pcall(callback)
    return okay and enabled == true
end

local function apiVersion(value)
    if type(value) ~= "string" or #value > 17 then return nil end
    local major, minor = string.match(value, "^([1-9]%d*)%.(%d+)$")
    if not minor or #minor > 1 and string.sub(minor, 1, 1) == "0" then return nil end
    return tonumber(major), tonumber(minor)
end

local major, minor = apiVersion(version)

local function supports(requested)
    local needsMajor, needsMinor = apiVersion(requested)
    return needsMajor == major and needsMinor <= minor
end

API.supports = supports

local function validText(value, cap)
    return type(value) == "string" and #value <= cap
        and string.find(value, "%S") ~= nil and string.find(value, "%c") == nil
end

local function validId(id)
    return type(id) == "string" and #id >= 3 and #id <= 48
        and string.match(id, "^[a-z0-9.%-]+$") ~= nil
end

local function sortedIds()
    local ids = {}
    for id in pairs(records) do ids[#ids + 1] = id end
    table.sort(ids)
    return ids
end

function API.addons()
    local result = {}
    for _, id in ipairs(sortedIds()) do
        local record = records[id]
        result[#result + 1] = { id = id, name = record.name, version = record.version }
    end
    return result
end

function Host.isActive(record)
    return record.bound == true and not record.disabled.all and SC.State ~= nil and SC.State.active == true
end

function API.addon(definition)
    if sealed or collectionClosed then return nil, "api_sealed" end
    if type(definition) ~= "table" or getmetatable(definition) ~= nil then
        return nil, "addon_definition_invalid"
    end
    local id, name, addOnVersion, required = definition.id, definition.name, definition.version, definition.api
    if not validId(id) then return nil, "addon_id_invalid" end
    if records[id] then return nil, "addon_id_taken" end
    if not validText(name, 96) then return nil, "addon_name_invalid" end
    if not validText(addOnVersion, 32) then return nil, "addon_version_invalid" end
    if not apiVersion(required) then return nil, "addon_api_invalid" end
    if not supports(required) then
        local reason = "needs API " .. required .. "; this Living Fellows provides " .. version
        local key = id .. ":" .. required
        if not versionNotices[key] then
            versionNotices[key] = true
            log(id .. " " .. addOnVersion .. ": " .. reason)
        end
        return nil, reason
    end

    local record = {
        id = id, name = name, version = addOnVersion, api = required,
        errors = {}, lastErrorLog = {}, disabled = {},
    }
    records[id] = record
    hasAddons = true
    return { isActive = function() return Host.isActive(record) end }
end

function Host.registrationAllowed()
    if sealed or collectionClosed then return false, "api_sealed" end
    return true
end

function Host.hasAddons()
    return hasAddons
end

-- Only the API's binders use these private records.
function Host.ordered()
    return ordered
end

function Host.bindAtSeal(surface, callback)
    sealBinders[#sealBinders + 1] = { surface = surface, callback = callback }
end

function Host.onDisable(surface, callback)
    disableHooks[#disableHooks + 1] = { surface = surface, callback = callback }
end

function Host.disabledReason(record, surface)
    return record.disabled.all or record.disabled[surface]
end

function Host.disable(record, surface, reason)
    if Host.disabledReason(record, surface) then return end
    record.disabled[surface] = reason
    log(record.id .. " " .. record.version .. ": " .. surface .. " disabled (" .. reason .. ")")
    for _, hook in ipairs(disableHooks) do
        if surface == "all" or surface == hook.surface then pcall(hook.callback, record, reason) end
    end
end

local function callbackResult(record, surface, name, okay, ...)
    if okay then return true, ... end
    local failure = select(1, ...)
    local current = clockMs()
    local key = surface .. ":" .. name
    local last = record.lastErrorLog[key]
    if last == nil or current - last >= 60000 then
        local detail = type(failure) == "string" and string.sub(failure, 1, 512) or type(failure)
        detail = string.gsub(detail, "%c", " ")
        record.lastErrorLog[key] = current
        log(record.id .. " " .. record.version .. ": " .. name .. " failed (" .. detail .. ")")
    end
    local count = (record.errors[surface] or 0) + 1
    record.errors[surface] = count
    if count >= 5 then Host.disable(record, surface, "callback_errors") end
    return false, "addon_callback_failed"
end

function Host.guard(record, surface, name, callback, ...)
    local disabled = Host.disabledReason(record, surface)
    if disabled then return false, disabled end
    return callbackResult(record, surface, name, pcall(callback, ...))
end

local function bindRecord(record)
    record.bound = true
    local summary = { lines = 0, listeners = 0 }
    for _, binder in ipairs(sealBinders) do
        local okay, accepted = pcall(binder.callback, record, summary)
        if not okay or accepted == false then Host.disable(record, binder.surface, "bind_failed") end
    end
    return summary.lines, summary.listeners
end

function Host.seal()
    if sealed then return false, "api_sealed" end
    sealed = true
    if not Host.hasAddons() then return true end

    local multiplayer = engineFlag(isClient) or engineFlag(isServer)
    for _, id in ipairs(sortedIds()) do
        local record = records[id]
        ordered[#ordered + 1] = record
        local lines, listeners = 0, 0
        if not multiplayer then lines, listeners = bindRecord(record) end
        log(id .. " " .. record.version .. ": " .. lines .. (lines == 1 and " line, " or " lines, ")
            .. listeners .. (listeners == 1 and " listener" or " listeners"))
    end
    return true
end

local function finite(value)
    return value == value and value ~= math.huge and value ~= -math.huge
end

local function plainCopy(value, budget, depth)
    if value == nil then return nil end
    budget.count = budget.count + 1
    if budget.count > budget.entries then return nil, "api_data_entries" end
    local kind = type(value)
    if kind == "boolean" then return value end
    if kind == "number" and finite(value) then return value end
    if kind == "string" then
        if #value <= budget.stringBytes then return value end
        return nil, "api_data_string"
    end
    if kind ~= "table" or getmetatable(value) ~= nil or budget.parents[value] then
        return nil, "api_data_invalid"
    end
    if depth > budget.depth then return nil, "api_data_depth" end
    local result = {}
    budget.parents[value] = true
    for key, child in pairs(value) do
        local keyType = type(key)
        if keyType == "string" then
            if #key > budget.stringBytes then return nil, "api_data_string" end
        elseif keyType ~= "number" or not finite(key) then
            return nil, "api_data_invalid"
        end
        local copied, reason = plainCopy(child, budget, depth + 1)
        if reason then return nil, reason end
        result[key] = copied
    end
    budget.parents[value] = nil
    return result
end

function Host.copyData(value, limits)
    local budget = {
        depth = limits and limits.depth or 8,
        entries = limits and limits.entries or 8192,
        stringBytes = limits and limits.stringBytes or 4096,
        count = 0, parents = {},
    }
    local copied, reason = plainCopy(value, budget, 0)
    return copied, reason, budget.count
end

return API
