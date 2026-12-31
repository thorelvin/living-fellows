-- SPDX-License-Identifier: MIT

local kinds = assert(LivingFellows.ExpeditionKinds)
local oldRows = assert(SC_TEST_TRIP_EXPECTED)
local callbackOrigins = SC_TEST_TRIP_CALLBACK_COUNT()
assert(callbackOrigins == 87, "the frozen callback origin coverage changed")

local additions = {
    ["expedition.1.integration"] = { floorCargo = false },
    ["expedition.2.integration"] = { rotateReceipts = true, floorCargo = true },
    ["expedition.2.plannerUI"] = { fillPacks = true },
    ["expedition.6.plannerUI"] = { noForestKey = "UI_SC_Expedition_WoodNoForest" },
    ["expedition.3.integration"] = { rotateReceipts = true, floorCargo = true }, -- Fishing shares Search's policy.
    ["expedition.4.integration"] = { floorCargo = true },
    ["expedition.5.integration"] = { floorCargo = false },
    ["expedition.6.integration"] = { floorCargo = false },
    ["expedition.7.integration"] = { floorCargo = false },
    ["expedition.8.integration"] = { floorCargo = true },
}

-- The compared tables may differ as objects. Their alias relationships must
-- still agree, and each actual callback must be the same Kahlua function.
local actualByStock, stockByActual = {}, {}
local functions = 0
local function compare(stock, actual, path)
    local kind = type(stock)
    assert(type(actual) == kind, path .. " changed value type")
    if kind == "function" then
        assert(rawequal(stock, actual), path .. " changed callback reference")
        functions = functions + 1
        return
    end
    if kind ~= "table" then
        assert(stock == actual, path .. " expected " .. tostring(stock) .. " but got " .. tostring(actual))
        return
    end
    local resolved = actualByStock[stock]
    assert(resolved == nil or rawequal(resolved, actual), path .. " lost a shared table")
    local origin = stockByActual[actual]
    assert(origin == nil or rawequal(origin, stock), path .. " gained a shared table")
    actualByStock[stock], stockByActual[actual] = actual, stock
    for field, value in pairs(stock) do compare(value, actual[field], path .. "." .. tostring(field)) end
    local expected = additions[path] or {}
    for field, value in pairs(expected) do
        assert(stock[field] == nil, path .. " already contained field " .. field)
        compare(value, actual[field], path .. "." .. field)
    end
    for field in pairs(actual) do
        assert(stock[field] ~= nil or expected[field] ~= nil, path .. " gained field " .. tostring(field))
    end
end

assert(#oldRows == 8 and #kinds.rows == #oldRows, "stock expedition row count changed")
local stockFields = 0
for field in pairs(kinds.contract) do
    assert(oldRows[1][field] ~= nil, "unexpected expedition contract field " .. field)
    stockFields = stockFields + 1
end
assert(stockFields == 42)
compare(oldRows, kinds.rows, "expedition")

local options, traps = kinds.plannerOptions()
local optionIndex = 1
for index, stock in ipairs(oldRows) do
    local actual = kinds.rows[index]
    assert(kinds.byId(stock.id) == actual, stock.id .. " failed the identity index")
    for _, key in ipairs(stock.plannerKinds or {}) do
        assert(kinds.byPlanner(key) == actual, key .. " failed the planner index")
    end
    if stock.mapTarget then
        assert(kinds.byMap(stock.mapTarget) == actual, stock.id .. " failed the map index")
    end
    if stock.reportKind then
        assert(kinds.byReport(stock.reportKind) == actual, stock.id .. " failed the report index")
    end
    if stock.deliveryKind then
        assert(kinds.byDelivery(stock.deliveryKind) == actual, stock.id .. " failed the delivery index")
    end
    if stock.category then
        assert(kinds.forRequest({ category = stock.category }) == actual, stock.id .. " failed the category index")
    end
    if stock.id == stock.missionKind then
        assert(kinds.fromPlan({ kind = stock.id }) == actual, stock.id .. " failed the legacy mission index")
    end
    if stock.plannerUI then
        if stock.plannerUI.option then
            assert(options[optionIndex] == actual.plannerUI.option, stock.id .. " changed planner option order")
            optionIndex = optionIndex + 1
        end
        for mode, option in pairs(stock.plannerUI.alternatives or {}) do
            assert(traps[option.value] == actual.plannerUI.alternatives[mode])
            assert(kinds.plannerTrapMode(option.value) == mode)
        end
    end
end
assert(#options == optionIndex - 1, "planner gained an unexpected stock task")
assert(kinds.byReport(nil) == kinds.byId("search") and kinds.byDelivery(nil) == nil)

assert(type(kinds.template) == "function", "missing expedition template constructor")
local search = kinds.byId("search")
local overrides = { id = "fixture:test", plannerUI = search.plannerUI, plannerKinds = search.plannerKinds }
local added = kinds.template("search", overrides)
assert(added.id == overrides.id and added.missionKind == "search")
assert(added.site == search.site and added.report == search.report and added.repeatPlan == search.repeatPlan)
assert(kinds.byId(added.id) == nil, "constructing a template must not register it")
overrides.id = "fixture:changed"
assert(added.id == "fixture:test", "merged row retained its overrides table")
assert(not pcall(kinds.template, "ordinary", {}), "incomplete ordinary row was accepted")
assert(not pcall(kinds.template, "unknown", overrides), "unknown template was accepted")
assert(not pcall(kinds.template, "search", {
    id = "fixture:unknown", plannerUI = search.plannerUI, plannerKinds = search.plannerKinds,
    unknown = false,
}), "undeclared override was accepted")
SC_TEST_REPORT = "EXPEDITION_TEMPLATE_PASS rows=" .. #oldRows .. " fields=" .. stockFields
    .. " callbacks=" .. functions .. " origins=" .. callbackOrigins
