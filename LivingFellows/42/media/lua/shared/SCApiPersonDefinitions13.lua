-- SPDX-License-Identifier: MIT
LivingFellows = LivingFellows or {}
local SC = LivingFellows
local Definitions = {}
SC.ApiPersonDefinitions13 = Definitions

local interaction = {
    name = "interaction",
    storage = "interactionDefinitions",
    fields = { name = true, label = true, available = true, run = true },
    limit = 4,
}
local target = {
    name = "target_rule",
    storage = "targetDefinitions",
    fields = { name = true, modDataKey = true, rule = true },
    limit = 2,
}

local function validate(host, owner, surface, value)
    local function refuse(path, rule, reason)
        return host.fieldFailure(owner, false, reason or surface.name .. "_invalid", path, rule)
    end
    if type(value) ~= "table" or getmetatable(value) ~= nil then
        return refuse("definition", "must be a plain table")
    end
    local field = host.unexpectedField(value, surface.fields)
    if field then return refuse(field, "is not a " .. surface.name .. " field") end
    if not SC.StableValue.isAddonName(value.name) then return refuse("name", "must use the add-on Name format") end
    return true
end

local function copyInteraction(host, owner, value)
    if type(value.available) ~= "function" then
        return host.fieldFailure(owner, false, "interaction_invalid", "available", "must be a function")
    end
    if type(value.run) ~= "function" then
        return host.fieldFailure(owner, false, "interaction_invalid", "run", "must be a function")
    end
    -- The owning menu validates the English catalog again at seal.
    local label, reason, rule = host.registrationText(value.label, 48, "label", {})
    if not label then
        return host.fieldFailure(owner, false, reason or "interaction_invalid", "label", rule)
    end
    return { name = value.name, label = label, available = value.available, run = value.run }
end

local function copyTarget(host, owner, value)
    if not SC.StableValue.isAddonText(value.modDataKey, math.huge) then
        return host.fieldFailure(owner, false, "target_rule_invalid", "modDataKey", "must be a nonblank printable string")
    end
    if value.rule ~= "ignore" and value.rule ~= "priority" then
        return host.fieldFailure(owner, false, "target_rule_invalid", "rule", "must be ignore or priority")
    end
    return { owner = owner, name = value.name, modDataKey = value.modDataKey, rule = value.rule }
end

local function queue(record, surface, value, copy)
    local host = SC.ApiHost
    local open, reason = host.registrationAllowed()
    if not open then return false, reason end
    local valid, failure, path = validate(host, record.id, surface, value)
    if not valid then return false, failure, path end
    local entries = record[surface.storage]
    for _, entry in ipairs(entries or {}) do
        if entry.name == value.name then
            return host.fieldFailure(record.id, false, surface.name .. "_taken", "name", "is already registered")
        end
    end
    local entry
    entry, failure, path = copy(host, record.id, value)
    if not entry then return false, failure, path end
    if entries and #entries >= surface.limit then
        return host.fieldFailure(record.id, false, surface.name .. "_limit_reached", "name",
            "allows up to " .. surface.limit .. " per add-on")
    end
    if not entries then
        entries = {}
        record[surface.storage] = entries
    end
    entries[#entries + 1] = entry
    return true
end

function Definitions.defineInteraction(record, specification)
    return queue(record, interaction, specification, copyInteraction)
end

function Definitions.defineTarget(record, specification)
    return queue(record, target, specification, copyTarget)
end

local function runtime(record, name, refused, ...)
    local people = SC.ApiPeople13
    if people then return people[name](record, ...) end
    return refused, "api_unavailable"
end

local function offer(record, id, action, target)
    if SC.ApiRescue then return SC.ApiRescue.offer(record, id, action, target) end
    return false, "api_unavailable"
end

local function setCanRecruit(record, key, callback)
    local host = SC.ApiHost
    if not SC.StableValue.isAddonName(key) then
        return host.fieldFailure(record.id, false, "can_recruit_invalid", "key", "must use the add-on Name format")
    end
    if type(callback) ~= "function" then
        return host.fieldFailure(record.id, false, "can_recruit_invalid", "callback", "must be a function")
    end
    if host.registrationAllowed() then
        local pending = record.startupRecruitment
        if not pending then
            pending = { callbacks = {}, count = 0 }
            record.startupRecruitment = pending
        end
        if not pending.callbacks[key] then
            if pending.count >= 64 then
                return host.fieldFailure(record.id, false, "can_recruit_limit_reached", "key",
                    "allows up to 64 named recruitment checks per add-on")
            end
            pending.count = pending.count + 1
        end
        pending.callbacks[key] = callback
        return true
    end
    return runtime(record, "setCanRecruit", false, key, callback)
end

function Definitions.install(handle, record)
    handle.companions.adjust = function(id, changes) return runtime(record, "adjust", nil, id, changes) end
    handle.companions.sendAway = function(id, reason) return runtime(record, "sendAway", false, id, reason) end
    handle.companions.zombify = function(id) return runtime(record, "zombify", false, id) end
    handle.people = {
        carry = function(id) return offer(record, id, "carry") end,
        assist = function(id) return offer(record, id, "help_walk") end,
        walkWith = function(id, target) return offer(record, id, "walk_with", target) end,
        setDown = function(id) return offer(record, id, "set_down") end,
        rescueStatus = function(id)
            if SC.ApiRescue then return SC.ApiRescue.rescueStatus(record, id) end
            return nil, "api_unavailable"
        end,
        spawn = function(request) return runtime(record, "spawn", nil, request) end,
        spawnStatus = function(request) return runtime(record, "spawnStatus", "failed", request) end,
        setCanRecruit = function(key, callback) return setCanRecruit(record, key, callback) end,
        setLimp = function(id, side) return runtime(record, "setLimp", nil, id, side) end,
        find = function(key)
            if SC.ApiPeople13 then return SC.ApiPeople13.find(record, key) end
        end,
        get = function(id)
            if SC.ApiPeople13 then return SC.ApiPeople13.get(record, id) end
        end,
    }
    handle.interactions = {
        define = function(definition) return Definitions.defineInteraction(record, definition) end,
    }
    handle.targets = {
        define = function(definition) return Definitions.defineTarget(record, definition) end,
    }
end

return Definitions
