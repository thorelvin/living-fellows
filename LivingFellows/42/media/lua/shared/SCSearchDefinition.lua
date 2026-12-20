-- SPDX-License-Identifier: MIT
-- The shared Search schema is available to add-ons during their file-load phase.
LivingFellows = LivingFellows or {}
local SC = LivingFellows
if not SC.StableValue and type(require) == "function" then require "SCStableValue" end

local Definition = { maxAdded = 16 }
SC.SearchDefinition = Definition

Definition.storageNames = {
    "food", "fresh_food", "preservation_supplies", "preserved_reserve", "water", "medical",
    "tools", "construction", "crafting", "literature", "weapons", "ammunition", "clothing",
    "valuables", "general", "output", "memorial", "farming", "milk", "manure",
}

local storageIds = {}
for _, id in ipairs(Definition.storageNames) do storageIds[id] = true end

local function text(value)
    return type(value) == "string" and #value <= 160 and value:find("%S") ~= nil
        and value:find("%c") == nil
end

local function copyStrings(source, limit)
    if type(source) ~= "table" or getmetatable(source) ~= nil then return nil end
    local count, copy = 0, {}
    for index, value in pairs(source) do
        if type(index) ~= "number" or index < 1 or index > limit or index ~= math.floor(index)
            or not text(value) then return nil end
        copy[index] = value
        count = count + 1
    end
    for index = 1, count do
        if copy[index] == nil then return nil end
    end
    return copy
end

local function matchKeys(items)
    local types, tags = {}, nil
    for _, entry in ipairs(items) do
        local tag = entry:match("^tag:(.+)$")
        if tag then
            tag = tag:lower()
            if not tag:find(":", 1, true) then tag = "base:" .. tag end
            if not tag:match("^[%w_.%-]+:[%w_./%-]+$") then return nil end
            tags = tags or {}
            tags[tag] = true
        elseif entry:match("^[%w_%-]+%.[%w_%-]+$") then
            types[entry] = true
        else
            return nil
        end
    end
    return types, tags
end

function Definition.validHeader(spec)
    return type(spec) == "table" and getmetatable(spec) == nil
        and SC.StableValue.isAddonKind(spec.id) and text(spec.label)
end

-- Callers validate the common header first. This snapshots the accepted options.
function Definition.copyOptions(spec)
    local destination = spec.storage == nil and "general" or spec.storage
    local quantity = spec.maxQuantity == nil and 8 or spec.maxQuantity
    if type(destination) ~= "string" or not storageIds[destination] or type(quantity) ~= "number"
        or quantity < 1 or quantity > 16 or quantity ~= math.floor(quantity) then
        return nil, "trip_definition_invalid"
    end
    local rooms
    if spec.roomContains ~= nil then
        rooms = copyStrings(spec.roomContains, 16)
        if not rooms then return nil, "trip_definition_invalid" end
        for index, room in ipairs(rooms) do rooms[index] = room:lower() end
    end
    local items = copyStrings(spec.items, 64)
    if not items or #items == 0 then return nil, "trip_items_invalid" end
    local types, tags = matchKeys(items)
    if not types then return nil, "trip_items_invalid" end

    return {
        id = spec.id, label = spec.label, added = true, items = items, roomContains = rooms,
        storage = destination, maxQuantity = quantity, itemTypes = types, itemTags = tags,
    }
end

return Definition
