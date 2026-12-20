-- SPDX-License-Identifier: MIT
local SC, matrix = LivingFellows, SC_TEST_EXPEDITION_MATRIX
local fixture = SC_TEST_SUPPLY_CATEGORIES
local captures = SC_TEST_CAPTURED_LOCALS
local expedition, encounter, logistics = captures.SCExpedition, captures.SCEncounter, captures.SCLogistics
local requestIds, roles = {}, {}
for id in pairs(expedition.SUPPLY_CATEGORIES) do
    if not id:find(":", 1, true) then requestIds[#requestIds + 1] = id end
end
for role in pairs(logistics.profiles) do roles[#roles + 1] = role end
table.sort(requestIds)
table.sort(roles)
assert(#requestIds == 16, "expected exactly 16 stock request categories")
assert(#roles == 6, "expected all six stock logistics roles")
assert(#fixture.items == 40, "expected the fixed 40-stock-item probe")

local function optionsById(options, key)
    local indices = {}
    for index, option in ipairs(options) do
        local id = assert(option[key])
        assert(indices[id] == nil, "duplicate option " .. id)
        indices[id] = { index = index, label = option.key or option.label }
    end
    return indices
end

local function worldStorageOptions(inside)
    local options, menu = {}, {}
    function menu:addOption(label, _, callback, mode, args)
        assert(type(callback) == "function" and mode == "storage")
        options[#options + 1] = { id = args.category, label = label }
        return {}
    end
    captures.SCUIContext.addStorageCategories(menu, {}, {}, inside, {})
    return options
end

local plannerOptions = captures.SCUIExpeditions.CATEGORIES
local panelOptions = captures.SCUI.BASE_STORAGE_CATEGORIES
local insideOptions = worldStorageOptions(true)
local outsideOptions = worldStorageOptions(false)
local planner = optionsById(plannerOptions, "value")
local panel = optionsById(panelOptions, "id")
local context = optionsById(insideOptions, "id")
local outdoors = optionsById(outsideOptions, "id")
local tasks = SC.ExpeditionKinds.plannerOptions()
local search = SC.ExpeditionKinds.plannerPolicy("search")
local stockPlannerOptions = {}
for _, option in ipairs(plannerOptions) do
    if not option.value:find(":", 1, true) then
        stockPlannerOptions[#stockPlannerOptions + 1] = option
    end
end
matrix.emit("ui", "search", stockPlannerOptions)
matrix.emit("ui", "panel", panelOptions)
matrix.emit("ui", "context_inside", insideOptions)
matrix.emit("ui", "context_outside", outsideOptions)
matrix.emit("ui", "search_task", optionsById(tasks, "value").search, search.categoryField,
    search.requestCategoryField, search.quantityField)
matrix.emit("location", "weapon", encounter.logicalWeaponRoomTokens, encounter.logicalWeaponContainerTokens)

local function accepted(id, quantity, focus)
    return expedition.validRequest({ category = id, quantity = quantity, focus = focus }) == true
end

for _, id in ipairs(requestIds) do
    local storage = logistics.storageCategory[id]
    local weights = {}
    for _, role in ipairs(roles) do
        local profile = logistics.profiles[role]
        weights[role] = { target = profile.target[id], keep = profile.keep[id],
            weight = logistics.roleWeights[role][id] }
    end
    local quantity = id == "forage" and SC.ForageExpedition.MAX_CARGO or 8
    matrix.emit("category", id, {
        rooms = encounter.categoryRoomTokens[id],
        storage = storage, fallbackStorage = storage or "general",
        rolePolicy = weights,
        panel = panel[storage], context = context[storage], outdoors = outdoors[storage],
        planner = planner[id], plannerLabel = SC.UIExpeditions.searchCategoryLabel(id),
        quantity1 = accepted(id, 1), quantity8 = accepted(id, 8),
        cap = quantity, quantityAtCap = accepted(id, quantity), quantityAboveCap = accepted(id, quantity + 1),
        invalidFocus = accepted(id, quantity, "not-a-stock-focus"),
    })
end
matrix.emit("request", "unknown", accepted("unknown_stock_request", 1))

local function matchedRequests(category, matcher, item)
    local matches = {}
    for _, id in ipairs(requestIds) do
        if matcher(id, category, item) then matches[#matches + 1] = id end
    end
    return matches
end

-- Retrieve the actual Search destination probes without issuing a route
-- or transferring anything.
local function deliveryStorage(item)
    local categories = {}
    matrix.withOverrides(function(set)
        set(SC.BaseLife, "depositStorageRows", function(category)
            categories[#categories + 1] = category
            return {}
        end)
        local storage, _, reason = captures.SCExpeditionIntegration.selectStorage({}, item, {})
        assert(storage == nil and reason == "matching_storage_missing")
    end)
    return categories
end

for _, row in ipairs(fixture.items) do
    local item = fixture.item(row)
    local encounterCategory = encounter.itemCategory(item)
    local loadoutCategory = SC.Logistics.itemCategory(item)
    local campCategory, certain = SC.BaseWork.classifyItem(item)
    matrix.emit("item", row[1], encounterCategory,
        matchedRequests(encounterCategory, encounter.matchesSupplyRequest, item),
        loadoutCategory, matchedRequests(loadoutCategory, logistics.requestedSupplyMatches, item),
        matchedRequests(loadoutCategory, encounter.matchesSupplyRequest, item),
        campCategory, certain, SC.Logistics.depositCategory(item, loadoutCategory), deliveryStorage(item))
end

for _, row in ipairs(fixture.overlaps) do
    local item = fixture.item({ row[2], row[3], row[4], row[5], { watercontainer = true } })
    local category = encounter.itemCategory(item)
    matrix.emit("precedence", row[1], category, matchedRequests(category, encounter.matchesSupplyRequest, item))
end

SC_TEST_GOLDEN = matrix.golden()
SC_TEST_REPORT = "SUPPLY_CATEGORIES_PASS categories=16 logistics_roles=6 stock_items=40 precedence=2"
