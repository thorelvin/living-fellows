-- SPDX-License-Identifier: MIT
-- Stock Search and marked storage policy, with isolated pre-seal extension rows.
LivingFellows = LivingFellows or {}
local SC = LivingFellows
if not SC.StableValue and type(require) == "function" then require "SCStableValue" end
local Categories = {}
SC.SupplyCategories = Categories

-- Targets, keeps and weights in each stock row use this role order.
local roles = { "generalist", "guard", "builder", "quartermaster", "medic", "farmer" }
local stock = {
    { id = "useful", plannerKey = "UI_SC_Expedition_EverythingUseful" },
    { id = "food", plannerKey = "UI_SC_Expedition_Food", storage = "food", useful = true, restock = true, classifierPosition = 3,
        roomTokens = { "kitchen", "diner", "restaurant", "cafe", "grocery", "bar", "pantry" },
        target = { 2, 2, 2, 6, 2, 3 },
        keep = { 1, 1, 1, 2, 1, 1 },
        weight = { 5, 4, 4, 8, 4, 8 } },
    { id = "water", plannerKey = "UI_SC_Expedition_Water", storage = "water", useful = true, restock = true, classifierPosition = 2,
        roomTokens = { "kitchen", "bathroom", "camping", "outdoor" },
        target = { 2, 2, 2, 4, 2, 3 },
        keep = { 1, 1, 1, 2, 1, 1 },
        weight = { 6, 6, 6, 8, 6, 8 } },
    { id = "medicine", plannerKey = "UI_SC_Expedition_Medicine", storage = "medical", useful = true, restock = true, classifierPosition = 1,
        roomTokens = { "medical", "clinic", "hospital", "pharmacy", "bathroom", "firstaid" },
        target = { 3, 3, 2, 6, 10, 2 },
        keep = { 2, 2, 1, 2, 5, 1 },
        weight = { 6, 6, 4, 7, 12, 3 } },
    { id = "ammunition", plannerKey = "UI_SC_Expedition_Ammunition", storage = "ammunition", useful = true, restock = true, classifierPosition = 4,
        roomTokens = { "gun", "army", "military", "police", "hunting", "pawn" },
        target = { 4, 10, 2, 12, 3, 2 },
        keep = { 0, 3, 0, 2, 0, 0 },
        weight = { 2, 10, 1, 6, 1, 1 } },
    { id = "tools", plannerKey = "UI_SC_Expedition_Tools", storage = "tools", useful = true,
        roomTokens = { "garage", "shed", "workshop", "mechanic", "maintenance", "tool",
            "hardware", "construction", "factory", "warehouse" },
        target = { 1, 1, 5, 4, 1, 2 },
        keep = { 0, 0, 2, 1, 0, 1 },
        weight = { 3, 2, 10, 7, 3, 7 } },
    { id = "clothing", plannerKey = "UI_SC_Expedition_Clothing", storage = "clothing", useful = true, classifierPosition = 6,
        roomTokens = { "clothing", "wardrobe", "closet", "bedroom", "laundry" },
        target = { 1, 1, 1, 4, 1, 1 },
        keep = { 0, 0, 0, 1, 0, 0 },
        weight = { 2, 2, 2, 5, 3, 2 } },
    { id = "construction", storage = "construction", useful = true,
        roomTokens = { "construction", "hardware", "warehouse", "shed", "garage",
            "factory", "workshop" },
        target = { 1, 0, 12, 16, 0, 0 },
        keep = { 0, 0, 2, 1, 0, 0 },
        weight = { 2, 0, 10, 9, 0, 1 } },
    { id = "container", storage = "general", useful = true,
        target = { 1, 1, 1, 2, 1, 1 },
        keep = { 1, 1, 1, 1, 1, 1 } },
    { id = "crafting", storage = "crafting", useful = true,
        roomTokens = { "workshop", "shed", "garage", "hardware", "craft", "sewing",
            "storage", "factory" },
        target = { 1, 0, 6, 12, 2, 1 },
        keep = { 0, 0, 1, 1, 0, 0 },
        weight = { 2, 0, 8, 9, 4, 2 } },
    { id = "farming", storage = "farming", useful = true,
        target = { 1, 1, 1, 1, 1, 2 },
        keep = { 0, 0, 0, 0, 0, 0 },
        weight = { 3, nil, nil, nil, nil, 12 } },
    { id = "fish" },
    { id = "forage" },
    { id = "literature", storage = "literature", useful = true,
        roomTokens = { "library", "school", "office", "bookstore", "classroom" } },
    { id = "trap_line" },
    { id = "weapon", storage = "weapons", useful = true, classifierPosition = 5,
        target = { 2, 3, 1, 3, 1, 1 },
        keep = { 1, 1, 1, 1, 1, 1 },
        weight = { 5, 10, 3, 5, 3, 3 } },
}

local storageNames = {
    "food", "fresh_food", "preservation_supplies", "preserved_reserve", "water", "medical",
    "tools", "construction", "crafting", "literature", "weapons", "ammunition", "clothing",
    "valuables", "general", "output", "memorial", "farming", "milk", "manure",
}

-- Build 42 weapon-bearing rooms and their most likely containers.
Categories.weaponRoomTokens = {
    "gun", "knife", "tool", "hunting", "army", "military", "pawn", "camping", "outdoor",
    "sport", "baseball", "golf", "bat", "garage", "shed", "kitchen", "storage", "warehouse",
    "factory", "shipping", "workshop", "mechanic", "maintenance", "construction", "closet",
    "attic", "gym",
}
Categories.weaponContainerTokens = {
    "displaycase", "metal_shelves", "militarylocker", "militarycrate", "locker", "crate",
    "counter", "toolcabinet", "toolbox", "workbench", "cupboard", "cabinet", "shelf",
    "smallbox", "cardboardbox", "metal",
}

Categories.storageCategory = { general = "general", trash = "general", valuables = "valuables" }
Categories.requestIds = {}
Categories.searchOptions, Categories.storageOptions = {}, {}
Categories.storageIds, Categories.roomTokens = {}, {}
Categories.profiles, Categories.roleWeights = {}, {}
Categories.restockCategories, Categories.restockIds = {}, {}
Categories.useful, Categories.added = {}, {}
local byId = {}
local addedCount, sealed = 0, false

local storageLabel = {}
for index, id in ipairs(storageNames) do
    local key = "UI_SC_Base_Storage_" .. id
    Categories.storageIds[id], storageLabel[id] = true, key
    Categories.storageOptions[index] = { id = id, key = key }
end
for _, role in ipairs(roles) do
    Categories.profiles[role], Categories.roleWeights[role] = { target = {}, keep = {} }, {}
end
for _, row in ipairs(stock) do
    local id = row.id
    if id ~= "forage" then row.maxQuantity = 8 end
    byId[id], Categories.requestIds[id] = row, true
    Categories.roomTokens[id] = row.roomTokens
    Categories.storageCategory[id] = row.storage
    row.storageLabelKey = storageLabel[row.storage]
    if row.plannerKey then
        Categories.searchOptions[#Categories.searchOptions + 1] = { value = id, key = row.plannerKey }
    end
    if row.restock then
        Categories.restockCategories[#Categories.restockCategories + 1] = id
        Categories.restockIds[id] = true
    end
    Categories.useful[id] = row.useful
    for index, role in ipairs(roles) do
        local profile = Categories.profiles[role]
        profile.target[id] = row.target and row.target[index]
        profile.keep[id] = row.keep and row.keep[index]
        Categories.roleWeights[role][id] = row.weight and row.weight[index]
    end
end

function Categories.byId(id)
    return byId[id]
end

function Categories.isMissingAddon(id)
    local stable = SC.StableValue
    return byId[id] == nil and stable and stable.isAddonKind(id) == true
end

function Categories.seal()
    sealed = true
    return true
end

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

function Categories.add(spec)
    if sealed then return false, "api_sealed" end
    if type(spec) ~= "table" or getmetatable(spec) ~= nil then return false, "trip_definition_invalid" end
    local id, label = spec.id, spec.label
    if not SC.StableValue.isAddonKind(id) or not text(label) then
        return false, "trip_definition_invalid"
    end
    if byId[id] then return false, "trip_name_taken" end
    if addedCount >= 16 then return false, "trip_limit_reached" end
    local destination = spec.storage == nil and "general" or spec.storage
    local quantity = spec.maxQuantity == nil and 8 or spec.maxQuantity
    if type(destination) ~= "string" or not Categories.storageIds[destination] or type(quantity) ~= "number"
        or quantity < 1 or quantity > 16 or quantity ~= math.floor(quantity) then
        return false, "trip_definition_invalid"
    end
    local rooms
    if spec.roomContains ~= nil then
        rooms = copyStrings(spec.roomContains, 16)
        if not rooms then return false, "trip_definition_invalid" end
        for index, room in ipairs(rooms) do rooms[index] = room:lower() end
    end
    local items = copyStrings(spec.items, 64)
    if not items or #items == 0 then return false, "trip_items_invalid" end
    local types, tags = matchKeys(items)
    if not types then return false, "trip_items_invalid" end

    local row = {
        id = id, label = label, added = true, items = items, roomContains = rooms,
        storage = destination, maxQuantity = quantity, itemTypes = types, itemTags = tags,
    }
    byId[id], Categories.added[id], Categories.requestIds[id] = row, row, true
    Categories.searchOptions[#Categories.searchOptions + 1] = { value = id, label = label }
    addedCount = addedCount + 1
    return true
end

-- Exact script types retain case. Tags use the game's canonical registry
-- namespace and are read once per item even if a definition lists many tags.
function Categories.matchesAdded(id, item)
    local row = Categories.added[id]
    if not row then return nil end
    local utility = SC.GameplayUtil
    if not item or not utility then return false end
    if row.itemTypes[utility.itemType(item)] then return true end
    if not row.itemTags then return false end
    local tags = utility.call(item, "getTags")
    local iterator = utility.call(tags, "iterator")
    if not iterator then return false end
    for _ = 1, 256 do
        if utility.call(iterator, "hasNext") ~= true then return false end
        local tag = utility.call(iterator, "next")
        if tag == nil then return false end
        if row.itemTags[tostring(tag)] then return true end
    end
    return false
end

-- Build the stock predicate order once. Each predicate retains its existing
-- short-circuit native calls, and extension rows never enter this vector.
local classifiers = {
    medicine = function(_, _, itemType)
        return string.find(itemType, "bandage", 1, true)
            or string.find(itemType, "rippedsheet", 1, true)
            or string.find(itemType, "disinfect", 1, true)
            or string.find(itemType, "painkiller", 1, true)
            or string.find(itemType, "antibiotic", 1, true)
    end,
    water = function(utility, item, itemType)
        return string.find(itemType, "water", 1, true) or utility.itemHasTag(item, "WaterContainer")
    end,
    food = function(utility, item, _, category)
        return category == "food" or utility.hasMethod(item, "getCalories")
    end,
    ammunition = function(_, _, itemType)
        return string.find(itemType, "ammo", 1, true)
            or string.find(itemType, "bullet", 1, true)
            or string.find(itemType, "shell", 1, true)
    end,
    weapon = function(utility, item)
        return utility.instanceOf(item, "HandWeapon") or utility.hasMethod(item, "getMaxDamage")
    end,
    clothing = function(_, _, _, category)
        return category == "clothing"
    end,
}
local classifierRows = {}
for _, row in ipairs(stock) do
    local position = row.classifierPosition
    if position then
        assert(classifierRows[position] == nil, "Duplicate stock supply classifier position")
        classifierRows[position] = { id = row.id, test = assert(classifiers[row.id]) }
    end
end
for position = 1, 6 do
    assert(classifierRows[position], "Missing stock supply classifier position")
end

function Categories.itemCategory(item)
    local utility = SC.GameplayUtil
    local itemType = string.lower(utility.itemType(item))
    local category, categoryOk = utility.call(item, "getCategory")
    category = categoryOk and string.lower(tostring(category)) or ""
    for position = 1, #classifierRows do
        local classifier = classifierRows[position]
        if classifier.test(utility, item, itemType, category) then return classifier.id end
    end
    return nil
end

return Categories
