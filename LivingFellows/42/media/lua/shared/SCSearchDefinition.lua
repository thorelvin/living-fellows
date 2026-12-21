-- SPDX-License-Identifier: MIT
-- The shared Search schema is available to add-ons during file load.
LivingFellows = LivingFellows or {}
local SC = LivingFellows
if not SC.StableValue and type(require) == "function" then require "SCStableValue" end

local Definition = { maxAdded = 16 }
local Stable = SC.StableValue
SC.SearchDefinition = Definition

Definition.storageNames = {
    "food", "fresh_food", "preservation_supplies", "preserved_reserve", "water", "medical",
    "tools", "construction", "crafting", "literature", "weapons", "ammunition", "clothing",
    "valuables", "general", "output", "memorial", "farming", "milk", "manure",
}

local storageIds = {}
for _, id in ipairs(Definition.storageNames) do storageIds[id] = true end

local function nativeToken(value)
    return type(value) == "string" and #value <= 160 and value:find("%S") ~= nil
        and value:find("%c") == nil
end

local function copyStrings(source, path, limit, minimum, refuse)
    if type(source) ~= "table" or getmetatable(source) ~= nil then
        return refuse(path, "must be a dense array")
    end
    local okay, count, field, rule = Stable.denseArray(source, path, refuse, limit, minimum)
    if not okay then return nil, count, field, rule end
    local copy = {}
    for index = 1, count do
        local value = source[index]
        if not nativeToken(value) then
            return refuse(path .. "[" .. index .. "]", "must be nonblank text up to 160 bytes")
        end
        copy[index] = value
    end
    return copy
end

local function refuseDefinition(path, rule)
    return nil, "supply_definition_invalid", path, rule
end

local function refuseItems(path, rule)
    return nil, "supply_items_invalid", path, rule
end

local function matchKeys(items)
    local types, tags = {}, nil
    for index, entry in ipairs(items) do
        local tag = entry:match("^tag:(.+)$")
        if tag then
            tag = tag:lower()
            if not tag:find(":", 1, true) then tag = "base:" .. tag end
            if not tag:match("^[%w_.%-]+:[%w_./%-]+$") then
                return refuseItems("items[" .. index .. "]", "must be an exact item type or tag reference")
            end
            tags = tags or {}
            tags[tag] = true
        elseif entry:match("^[%w_%-]+%.[%w_%-]+$") then
            types[entry] = true
        else
            return refuseItems("items[" .. index .. "]", "must be an exact item type or tag reference")
        end
    end
    return types, tags
end

function Definition.validHeader(spec)
    return type(spec) == "table" and getmetatable(spec) == nil
        and Stable.isAddonKind(spec.id)
        and (Stable.isAddonText(spec.label, 48) or Stable.addonTextKey(spec.label) ~= nil)
end

-- Callers validate the common header first. This snapshots the accepted options.
function Definition.copyOptions(spec)
    local destination = spec.storage == nil and "general" or spec.storage
    local quantity = spec.maxQuantity == nil and 8 or spec.maxQuantity
    if type(destination) ~= "string" or not storageIds[destination] then
        return refuseDefinition("storage", "must be a stock camp storage category")
    end
    if type(quantity) ~= "number" or quantity < 1 or quantity > 16 or quantity ~= math.floor(quantity) then
        return refuseDefinition("maxQuantity", "must be a whole number from 1 to 16")
    end
    local rooms
    if spec.roomContains ~= nil then
        local copied, reason, path, rule = copyStrings(spec.roomContains, "roomContains", 16, 0, refuseDefinition)
        if not copied then return nil, reason, path, rule end
        rooms = copied
        for index, room in ipairs(rooms) do rooms[index] = room:lower() end
    end
    local items, reason, path, rule = copyStrings(spec.items, "items", 64, 1, refuseItems)
    if not items then return nil, reason, path, rule end
    local types, tags, keyPath, keyRule = matchKeys(items)
    if not types then return nil, tags, keyPath, keyRule end

    local labelKey = Stable.addonTextKey(spec.label)
    return {
        id = spec.id, label = labelKey and { translate = labelKey } or spec.label,
        added = true, items = items, roomContains = rooms,
        storage = destination, maxQuantity = quantity, itemTypes = types, itemTags = tags,
    }
end

return Definition
