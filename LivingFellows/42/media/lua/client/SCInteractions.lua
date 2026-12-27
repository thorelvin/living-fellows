-- SPDX-License-Identifier: MIT
require "SCAddonText"
require "SCContextMenu"
require "SCOrderRegistry"

local SC = LivingFellows
local Interactions = {}
SC.Interactions = Interactions

local MAX_ENTRIES, MAX_PER_OWNER = 16, 4
local owners, ordered, count = {}, {}, 0
local fields = { name = true, label = true, available = true, run = true }

local function invalid(path, rule, reason)
    return nil, reason or "interaction_invalid", path, rule
end

function Interactions.register(owner, ownerLabel, value)
    if type(owner) ~= "string" or #owner < 3 or #owner > 48
        or not string.match(owner, "^[a-z0-9.%-]+$") then
        return invalid("owner", "must be the registered add-on ID")
    end
    if type(value) ~= "table" or getmetatable(value) ~= nil then
        return invalid("definition", "must be a plain table")
    end
    for field in pairs(value) do
        if not fields[field] then return invalid(tostring(field), "is not an interaction field") end
    end
    if not SC.StableValue.isAddonName(value.name) then
        return invalid("name", "must use the add-on Name format")
    end
    local group = owners[owner]
    if group and group.byName[value.name] then
        return invalid("name", "is already registered", "interaction_taken")
    end
    if type(value.available) ~= "function" then return invalid("available", "must be a function") end
    if type(value.run) ~= "function" then return invalid("run", "must be a function") end
    local label, reason, rule = SC.AddonText.copy(value.label, 48)
    if not label then return invalid("label", rule, reason) end
    if group and #group.entries >= MAX_PER_OWNER then
        return invalid("name", "allows four interactions per add-on", "interaction_limit_reached")
    end
    if count >= MAX_ENTRIES then
        return invalid("name", "allows sixteen interactions across enabled add-ons", "interaction_limit_reached")
    end
    if not group then
        local name
        name, reason, rule = SC.AddonText.copy(ownerLabel, 96)
        if not name then return invalid("ownerLabel", rule, reason) end
        group = { id = owner, label = name, entries = {}, byName = {} }
        owners[owner], ordered[#ordered + 1] = group, group
        table.sort(ordered, function(a, b) return a.id < b.id end)
    end
    local entry = { id = owner .. ":" .. value.name, name = value.name,
        label = label, available = value.available, run = value.run }
    group.byName[value.name], group.entries[#group.entries + 1] = entry, entry
    count = count + 1
    table.sort(group.entries, function(a, b) return a.name < b.name end)
    return entry.id
end

local function current(id, actor)
    local record = SC.Registry and SC.Registry.byId(id)
    if not record or not actor or record.actor ~= actor
        or record.runtime and record.runtime.removalPending
        or not SC.Registry.isActive(actor, id) or SC.GameplayUtil.isDead(actor) then return nil end
    return record
end

-- An add-on's own bandits take none of its actions (user, 2026-12-25), nor
-- do robbers held by its standoff (API 1.4).
local function admits(record, owner)
    -- Someone being escorted is marked recruited, but stays the stranger of the add-on that brought them.
    if SC.PeopleEscort and SC.PeopleEscort.isEscorted(record) then return record.source == owner end
    if record.recruited == true then return true end
    local strangers = SC.PeopleStrangers
    return strangers and strangers.source(record) == owner and not strangers.isCampMember(record)
        and not (SC.AddonStandoff and SC.AddonStandoff.holds(record))
        and (strangers.is(record) or strangers.isFolk(record)) or false
end

local function reportOnce(entry, operation, failure)
    if entry[operation .. "Reported"] then return end
    entry[operation .. "Reported"] = true
    local detail = type(failure) == "string" and failure:sub(1, 512):gsub("%c", " ") or type(failure)
    print("[LivingFellows][interactions] " .. entry.id .. " " .. operation .. " failed (" .. detail .. ")")
end

local function available(entry, id)
    if entry.disabled or entry.busy then return false end
    entry.busy = true
    local okay, result = pcall(entry.available, id)
    entry.busy = nil
    if not okay then reportOnce(entry, "available", result) end
    return okay and result == true
end

local function run(binding, group, entry)
    if entry.disabled or entry.busy then return false, "interaction_disabled" end
    local record = current(binding.id, binding.actor)
    if not record or not admits(record, group.id) then return false, "companion_unavailable" end
    entry.busy = true
    local okay, result = pcall(entry.run, binding.id)
    entry.busy = nil
    if okay then return true, result end
    entry.disabled = true
    binding.option.notAvailable = true
    reportOnce(entry, "run", result)
    return false, "addon_callback_failed"
end

local function renderInteractions(menu, row)
    local record = row and current(row.id, row.actor)
    if not record then return end
    for _, group in ipairs(ordered) do
        if admits(record, group.id) then
            local groupLabel = SC.AddonText.resolve(group.label, 96)
            local child
            if groupLabel then
                for _, entry in ipairs(group.entries) do
                    if available(entry, row.id) then
                        if current(row.id, row.actor) ~= record or not admits(record, group.id) then return end
                        local label = SC.AddonText.resolve(entry.label, 48)
                        if label then
                            child = child or SC.ContextMenu.group(menu, "addon.interactions:" .. group.id, groupLabel)
                            local binding = { id = row.id, actor = row.actor }
                            binding.option = SC.ContextMenu.action(child, "addon.interaction:" .. entry.id,
                                label, binding, run, group, entry)
                        end
                    end
                end
            end
        end
    end
end

-- Since 0.27.461 the add-on's conversation topics follow in the same submenu.
local function render(menu, facts)
    local row = facts and facts.row
    if #ordered > 0 then renderInteractions(menu, row) end
    if SC.AddonDialogueTopics then SC.AddonDialogueTopics.renderMenu(menu, row) end
end

SC.OrderRegistry.defineMenu("person.tail", { { render = render } })
return Interactions
