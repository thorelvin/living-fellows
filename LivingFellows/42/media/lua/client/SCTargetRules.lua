-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows
local Rules = { enabled = false }
SC.TargetRules = Rules

local byId, byOwner, entries = {}, {}, {}

function Rules.define(spec)
    if type(spec) ~= "table" or getmetatable(spec) ~= nil then
        return false, "target_rule_invalid", "spec"
    end
    local owner, name = spec.owner, spec.name
    if type(owner) ~= "string" or not SC.StableValue.isAddonKind(owner .. ":rule") then
        return false, "target_rule_invalid", "owner"
    end
    if not SC.StableValue.isAddonName(name) then return false, "target_rule_invalid", "name" end
    local key, disposition = spec.modDataKey, spec.rule
    if type(key) ~= "string" or key == "" or key:match("^%s*$") then
        return false, "target_rule_invalid", "modDataKey"
    end
    if disposition ~= "ignore" and disposition ~= "priority" then
        return false, "target_rule_invalid", "rule"
    end
    for field in pairs(spec) do
        if field ~= "owner" and field ~= "name" and field ~= "modDataKey" and field ~= "rule" then
            return false, "target_rule_invalid", type(field) == "string" and field or "spec"
        end
    end
    local id = owner .. ":" .. name
    if byId[id] then return false, "target_rule_duplicate", "name" end
    local ownerCount = byOwner[owner] or 0
    if #entries >= 8 or ownerCount >= 2 then return false, "target_rule_limit", "name" end
    entries[#entries + 1] = { key = key, disposition = disposition }
    byId[id], byOwner[owner] = true, ownerCount + 1
    Rules.enabled = true
    if SC.ZombieFacts then SC.ZombieFacts.reset() end
    return true
end

function Rules.match(zombie, utility)
    if utility.call(zombie, "hasModData") ~= true then return nil end
    local data = utility.call(zombie, "getModData")
    if type(data) ~= "table" then return nil end
    local priority
    for index = 1, #entries do
        local row = entries[index]
        if data[row.key] == true then
            if row.disposition == "ignore" then return "ignore" end
            priority = "priority"
        end
    end
    return priority
end

function Rules.grappleVictim(zombie, facts, utility)
    if facts.grappleVictim == nil then
        facts.grappleVictim = utility.call(zombie, "getGrapplingTarget") or false
    end
    return facts.grappleVictim or nil
end

local function protecting(victim, facts, utility)
    if not victim or facts.x == nil or facts.y == nil or facts.z == nil then return false end
    local x, y, z = utility.position(victim)
    if x == nil or y == nil or z == nil or math.floor(z) ~= math.floor(facts.z)
        or (x - facts.x)^2 + (y - facts.y)^2 > 2.25 or utility.isDead(victim) then return false end
    local player = type(getSpecificPlayer) == "function" and getSpecificPlayer(0) or nil
    if player == nil and type(getPlayer) == "function" then player = getPlayer() end
    if victim == player then return true end
    local registry = SC.Registry
    local id = registry and registry.idOf(victim)
    local record = id and registry.byId(id)
    return record ~= nil and record.recruited == true and registry.isActive(victim, id)
end

function Rules.defending(zombie, facts, utility)
    return protecting(facts.target, facts, utility)
        or protecting(Rules.grappleVictim(zombie, facts, utility), facts, utility)
end

return Rules
