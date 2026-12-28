-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local rows, records, squares = {}, {}, {}
local warning = "UI_SC_Base_StorageMissing"
local scans = 0
function getCell()
    return { getGridSquare = function(_, x) return squares[x] end }
end

local function mark(id, category, objects, indexed, identity)
    local x = #rows + 1
    local row = { id = id, x = x, y = 5, z = 0, category = category,
        objectId = identity and "object:" .. identity }
    if indexed then row.containerIndex, row.containerType = 0, "crate" end
    rows[x], records[id] = row, row
    if objects then
        squares[x] = { getObjects = function()
            scans = scans + 1
            return objects
        end }
    end
end

local function object(identity, kind)
    local data = { [SC.BaseObjectRef.OBJECT_ID_KEY] = "object:" .. identity }
    local container = kind and { getType = function() return kind end, getItems = function() return {} end }
    return {
        getModData = function() return data end,
        getContainer = function() return container end,
        getContainerByIndex = function() return container end,
        getFluidContainer = function() return nil end,
    }
end

mark("gone", "general", {}, false, "gone-id")
mark("valid", "general", { object("valid-id", "crate") }, true, "valid-id")
mark("compartment", "general", { object("comp-id", "counter") }, true, "comp-id")
mark("unloaded", "general", nil, false, "unloaded-id")
mark("legacy", "general", {}, false, nil)
mark("ambiguous", "general", { object("dup-id"), object("dup-id") }, false, "dup-id")
local full, crowded, beyondLimit = {}, {}, 0
for index = 1, 64 do
    full[index] = object("other-" .. index)
    crowded[index] = full[index]
end
mark("atLimit", "general", full, false, "absent-id")
crowded[65] = object("capped-id", "crate")
local getData = crowded[65].getModData
crowded[65].getModData = function()
    beyondLimit = beyondLimit + 1
    return getData()
end
mark("capped", "general", crowded, false, "capped-id")
mark("unreadable", "general", { { getModData = function() return nil end } }, false, "unknown-id")
mark("milk", "milk", { object("milk-id") }, false, "milk-id")
mark("manure", "manure", { object("manure-id") }, false, "manure-id")
mark("milkGone", "milk", {}, false, "milk-gone-id")
mark("manureUnloaded", "manure", nil, false, "manure-unloaded-id")

SC.BaseLife.storage = function(id) return records[id] end
SC.BaseLife.summary = function() return { configured = true, storageRows = rows } end
local detail = setmetatable({}, { __index = BasePolicyFixture.classes.SCUIDetail })
local output, missing = {}, {}
function detail:addInformationLine(_, y, _, value)
    output[#output + 1] = value
    return y + 1
end
function detail:addBaseManagementAction(_, y, _, action, payload)
    if action == "remove_storage" then missing[payload.id] = output[#output] == warning end
    output[#output + 1] = action
    return y + 1
end
function detail:addBaseRecordSelector(_, y)
    output[#output + 1] = "selector"
    return y + 1
end
function detail:addMoreNavigation(_, y) return y end
function detail:addSection(_, y) return y + 1 end
function detail:buildBaseWatch(_, y) return y end
function detail:addBasePolicySelector(_, y) return y end
function detail:addBaseToggle(_, y) return y end
assert(scans == 0)
detail:buildBase({}, nil)
local expected = { gone = true, compartment = true, atLimit = true, milk = true, manure = true, milkGone = true }
for _, row in ipairs(rows) do
    assert(missing[row.id] == (expected[row.id] == true), "unexpected warning state for " .. row.id)
end
assert(scans == 10, "each loaded identified square is inspected once when the Base page is built")
assert(beyondLimit == 0, "the Base page never inspects the 65th object")
