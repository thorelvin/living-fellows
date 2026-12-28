-- SPDX-License-Identifier: MIT
-- lf.npcs.define and lf.npcs.status: another mod's NPCs on zombie
-- bodies, named by a mod data key (SCExternalNpcs). Definitions queue during
-- registration and bind at the seal; status reads what LF recognises now.
LivingFellows = LivingFellows or {}
local SC = LivingFellows
local Definitions = {}
SC.ApiNpcDefinitions = Definitions

local PER_ADDON = 2
local FIELDS = { name = true, modDataKey = true, hostileKey = true }

function Definitions.copy(record, value)
    local host = SC.ApiHost
    if type(value) ~= "table" or getmetatable(value) ~= nil then
        return nil, "npc_invalid", "definition", "must be a plain table"
    end
    local field = host.unexpectedField(value, FIELDS)
    if field then return nil, "npc_invalid", field, "is not an NPC field" end
    if not SC.StableValue.isAddonName(value.name) then
        return nil, "npc_invalid", "name", "must use the add-on Name format"
    end
    if not SC.StableValue.isAddonText(value.modDataKey, math.huge) then
        return nil, "npc_invalid", "modDataKey", "must be a nonblank printable string"
    end
    if value.hostileKey ~= nil and not SC.StableValue.isAddonText(value.hostileKey, math.huge) then
        return nil, "npc_invalid", "hostileKey", "must be a nonblank printable string"
    end
    return { owner = record.id, name = value.name,
        modDataKey = value.modDataKey, hostileKey = value.hostileKey }
end

local function define(record, value)
    local host = SC.ApiHost
    local open, reason = host.registrationAllowed()
    if not open then return false, reason end
    local function refuse(code, path, rule)
        return host.fieldFailure(record.id, false, code, path, rule)
    end
    local copy, failure, path, rule = Definitions.copy(record, value)
    if not copy then return refuse(failure, path, rule) end
    local entries = record.npcDefinitions or {}
    for _, entry in ipairs(entries) do
        if entry.name == copy.name then return refuse("npc_name_taken", "name", "is already registered") end
    end
    if #entries >= PER_ADDON then
        return refuse("npc_limit_reached", "name", "allows up to " .. PER_ADDON .. " per add-on")
    end
    entries[#entries + 1] = copy
    record.npcDefinitions = entries
    return true
end

local function status(record, name)
    local host = SC.ApiHost
    local npcs = SC.ExternalNpcs
    if not host.isActive(record) or host.disabledReason(record, "npcs")
        or not npcs then
        return nil, "api_unavailable"
    end
    if not SC.StableValue.isAddonName(name) then return nil, "npc_not_found" end
    local counts = npcs.status(record.id, name)
    if counts then return counts end
    return nil, "npc_not_found"
end

local refusals = {
    npc_name_taken = "is already registered",
    npc_limit_reached = "allows up to eight NPC definitions across add-ons",
}

-- The eight-in-all limit is checked here, in add-on load order.
local function bind(record)
    local definitions = record.npcDefinitions
    if not definitions then return true end
    local npcs = SC.ExternalNpcs
    if not npcs then return false end
    for _, entry in ipairs(definitions) do
        local accepted, reason, path = npcs.define({ owner = entry.owner, name = entry.name,
            modDataKey = entry.modDataKey, hostileKey = entry.hostileKey })
        SC.ApiHost.reportDefinition(record, entry, accepted, reason, not accepted and (path or "definition") or nil)
        if not accepted then
            SC.ApiHost.fieldFailure(record.id .. ":" .. entry.name, false, reason, path or "definition",
                (refusals[reason] or "could not bind as an NPC definition") .. " (" .. reason .. ")")
        end
    end
    return true
end

if SC.ApiHost and type(SC.ApiHost.bindAtSeal) == "function" then
    SC.ApiHost.bindAtSeal("npcs", bind)
end

function Definitions.install(handle, record)
    handle.npcs = {
        define = function(definition) return define(record, definition) end,
        status = function(name) return status(record, name) end,
    }
end

return Definitions
