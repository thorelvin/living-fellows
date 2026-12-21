-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local Host = SC.ApiHost
local Work = {}
SC.ApiWorkDefinitions = Work

local fieldsByKind = {
    orders = { name = true, label = true, menu = true, available = true,
        payload = true, apply = true, groupable = true },
    behaviors = { name = true, tier = true, intervalMs = true, propose = true },
    timedActions = { name = true, start = true },
}
local refusalNoun = { orders = "order", behaviors = "behavior", timedActions = "timed_action" }
local maxDefinitions = 4
local limits = { depth = 4, entries = 64, stringBytes = 128 }

function Work.copyPayload(value)
    return Host.copyData(value, limits)
end

function Work.ownedId(owner, id)
    return SC.StableValue.isAddonKind(id)
        and id:sub(1, #owner + 1) == owner .. ":"
end

local function orderFields(value, clean, invalid, checks)
    local label, reason, rule = Host.registrationText(value.label, 48, "label", checks)
    if not label then return invalid("label", rule, reason) end
    if value.menu ~= "person" and value.menu ~= "ground" then
        return invalid("menu", "must be person or ground")
    end
    if type(value.available) ~= "function" then return invalid("available", "must be a function") end
    if value.payload ~= nil and type(value.payload) ~= "function" then
        return invalid("payload", "must be a function")
    end
    if type(value.apply) ~= "function" then return invalid("apply", "must be a function") end
    if value.groupable ~= nil and type(value.groupable) ~= "boolean" then
        return invalid("groupable", "must be a boolean")
    end
    clean.label, clean.menu, clean.groupable = label, value.menu, value.groupable == true
    clean.available, clean.payload, clean.apply = value.available, value.payload, value.apply
    return true
end

local function behaviorFields(value, clean, invalid)
    if value.tier ~= "idle" and value.tier ~= "routine" then
        return invalid("tier", "must be idle or routine")
    end
    local interval = value.intervalMs
    if type(interval) ~= "number" or not (interval >= 250 and interval <= 60000)
        or interval % 1 ~= 0 then return invalid("intervalMs", "must be a whole number from 250 to 60000") end
    if type(value.propose) ~= "function" then return invalid("propose", "must be a function") end
    clean.tier, clean.intervalMs, clean.propose = value.tier, interval, value.propose
    return true
end

local function actionFields(value, clean, invalid)
    if type(value.start) ~= "function" then return invalid("start", "must be a function") end
    clean.start = value.start
    return true
end

local validate = { orders = orderFields, behaviors = behaviorFields, timedActions = actionFields }

local function define(record, kind, value)
    local allowed, reason = Host.registrationAllowed()
    if not allowed then return false, reason end
    local noun = refusalNoun[kind]
    local function invalid(path, rule, code)
        return Host.fieldFailure(record.id, false, code or noun .. "_invalid", path, rule)
    end
    if type(value) ~= "table" or getmetatable(value) ~= nil then
        return invalid("definition", "must be a plain table")
    end
    local unexpected = Host.unexpectedField(value, fieldsByKind[kind])
    if unexpected then return invalid(unexpected, "is not a definition field") end
    if not SC.StableValue.isAddonName(value.name) then
        return invalid("name", "must use the add-on Name format")
    end
    local lists = record.workDefinitions or {}
    local list = lists[kind] or {}
    for _, item in ipairs(list) do
        if item.name == value.name then return invalid("name", "is already registered", noun .. "_taken") end
    end
    if #list >= maxDefinitions then
        return invalid("name", "allows four definitions per add-on", noun .. "_limit_reached")
    end
    local checks = {}
    local entry = { id = record.id .. ":" .. value.name, name = value.name, owner = record }
    local accepted, failure, path = validate[kind](value, entry, invalid, checks)
    if not accepted then return false, failure, path end
    if #checks > 0 then entry.textChecks = checks end
    list[#list + 1], lists[kind], record.workDefinitions = entry, list, lists
    return true
end

function Work.install(handle, record)
    handle.orders = { define = function(value) return define(record, "orders", value) end }
    handle.behaviors = { define = function(value) return define(record, "behaviors", value) end }
    handle.timedActions = { define = function(value) return define(record, "timedActions", value) end }
end

function Work.entries(record, kind)
    return record.workDefinitions and record.workDefinitions[kind]
end

return Work
