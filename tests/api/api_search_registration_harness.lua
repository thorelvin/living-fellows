-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local API, Host, Categories = SC.API, SC.ApiHost, SC.SupplyCategories

local logs = {}
print = function(line) logs[#logs + 1] = line end

local function addOn(id, version)
    return assert(API.addon { id = id, name = id, version = "0.1", api = version })
end

local function spec(name)
    return { name = name, label = "Gather herbs", items = { "Base.Plantain" } }
end

local function expectRefusal(handle, definition, expected, expectedPath)
    local okay, reason, path = handle.supplies.define(definition)
    assert(okay == false and reason == expected and (expectedPath == nil or path == expectedPath),
        "expected " .. expected .. " at " .. tostring(expectedPath) .. ", received " .. tostring(reason) .. " at " .. tostring(path))
end

assert(API.supports("1.2") and API.supports("1.0") and API.supports("1.1") and API.supports("1.2"),
    "Search requires API 1.2 while retaining earlier handles")
local zeta = addOn("zeta.example", "1.2")
local alpha = addOn("alpha.example", "1.2")
local legacy = addOn("legacy.example", "1.1")
assert(type(legacy.supplies.define) == "function" and legacy.trips == nil, "approved Search handle")

expectRefusal(alpha, false, "supply_definition_invalid")
expectRefusal(alpha, setmetatable(spec("meta"), {}), "supply_definition_invalid")
local invalid = spec("Uppercase")
expectRefusal(alpha, invalid, "supply_definition_invalid")
invalid = spec("bad-extra")
invalid.unknown = true
expectRefusal(alpha, invalid, "supply_definition_invalid")
invalid = spec("whitespace")
invalid.label = "   "
expectRefusal(alpha, invalid, "supply_definition_invalid")
invalid.label = string.rep("X", 49)
expectRefusal(alpha, invalid, "supply_definition_invalid")
invalid.label = "x\tz"
expectRefusal(alpha, invalid, "supply_definition_invalid")
invalid = spec("misplaced-storage")
invalid.storage = "custom"
expectRefusal(alpha, invalid, "supply_definition_invalid")
invalid.storage = "food"
for _, value in ipairs({ 0, 17, 1.5, math.huge, "8" }) do
    invalid.maxQuantity = value
    expectRefusal(alpha, invalid, "supply_definition_invalid")
end
invalid = spec("bad-rooms")
invalid.roomContains = { [2] = "garage" }
expectRefusal(alpha, invalid, "supply_definition_invalid", "roomContains")
invalid = spec("bad-items")
for _, items in ipairs({ {}, { [2] = "Base.Plantain" }, { "Plantain" },
    { "tag:" }, { "tag:bad::tag" }, { 42 }, setmetatable({ "Base.Plantain" }, {}) }) do
    invalid.items = items
    expectRefusal(alpha, invalid, "supply_items_invalid")
end
invalid.items = {}
for index = 1, 65 do invalid.items[index] = "Base.Plantain" end
expectRefusal(alpha, invalid, "supply_items_invalid")

invalid.items = { "Base.Plantain", "tag:bad::tag" }
expectRefusal(alpha, invalid, "supply_items_invalid", "items[2]")

local herbs = {
    name = "herbs", label = "Gather herbs", items = { "Base.Plantain", "tag:HerbalTea", "tag:Trails:Fresh" },
    roomContains = { "GREENHOUSE" }, storage = "medical", maxQuantity = 3,
}
assert(alpha.supplies.define(herbs))
expectRefusal(alpha, herbs, "supply_name_taken")
local localized = spec("defaults")
localized.label = string.rep(string.char(0x4E2D), 16)
assert(alpha.supplies.define(localized))
herbs.items[1] = "Base.Hammer"
herbs.roomContains[1] = "library"
herbs.label, herbs.storage, herbs.maxQuantity = "Changed", "food", 8

for index = 1, 16 do assert(zeta.supplies.define(spec("supply-" .. index))) end
expectRefusal(zeta, spec("supply-17"), "supply_limit_reached")
assert(Categories.byId("alpha.example:herbs") == nil, "collection does not register directly")
assert(Categories.add { id = "fixture.preloaded:control", label = "Control", items = { "Base.Carrots" } })
local previousCount = #Categories.searchOptions

Host.bindSearch(Categories.add)
assert(Host.seal())
assert(Categories.seal())

local id = "alpha.example:herbs"
local row = assert(Categories.byId(id), "named Search binds into the stock supply registry at seal")
assert(row == Categories.added[id] and Categories.requestIds[id] == true)
assert(row.label == "Gather herbs" and row.storage == "medical" and row.maxQuantity == 3,
    "mutating the public definition cannot change the registered Search")
assert(row.roomContains[1] == "greenhouse" and row.items[1] == "Base.Plantain"
    and row.items[2] == "tag:HerbalTea" and row.items[3] == "tag:Trails:Fresh",
    "mutating the public lists cannot change the registered Search")
assert(Categories.byId("alpha.example:defaults").storage == "general"
    and Categories.byId("alpha.example:defaults").maxQuantity == 8
    and Categories.byId("alpha.example:defaults").label == localized.label, "normal Search defaults preserve the UTF-8 label")
assert(row.itemTypes["Base.Plantain"] and not row.itemTypes["Base.Hammer"]
    and row.itemTags["base:herbaltea"] and row.itemTags["trails:fresh"])
assert(#Categories.searchOptions == previousCount + 15, "named Searches respect the shared global cap")

SC.GameplayUtil = {
    itemType = function(item) return item.itemType end,
    call = function(object, name)
        local method = object and object[name]
        if method then return method(object) end
    end,
}
local function tagged(tag)
    return {
        itemType = "Base.TaggedFixture",
        getTags = function()
            local available = true
            return { iterator = function()
                return {
                    hasNext = function() return available end,
                    next = function() available = false return tag end,
                }
            end }
        end,
    }
end
assert(Categories.matchesAdded(id, { itemType = "Base.Plantain" }))
assert(not Categories.matchesAdded(id, { itemType = "Base.plantain", getTags = function() end }),
    "named Search exact item types stay case-sensitive")
assert(Categories.matchesAdded(id, tagged("base:herbaltea"))
    and Categories.matchesAdded(id, tagged("trails:fresh"))
    and not Categories.matchesAdded(id, tagged("base:unlisted")),
    "only approved canonical tags match the Search")
assert(Categories.searchOptions[previousCount + 1].value == id
    and Categories.searchOptions[previousCount + 1].label == "Gather herbs"
    and Categories.searchOptions[previousCount + 2].value == "alpha.example:defaults",
    "named options appear in Supplies in deterministic API order")
assert(Categories.searchOptions[previousCount + 3].value == "zeta.example:supply-1"
    and Categories.byId("zeta.example:supply-13") ~= nil
    and Categories.byId("zeta.example:supply-14") == nil,
    "ready categories respect global capacity in add-on ID order")
assert(Categories.storageCategory[id] == nil and not Categories.useful[id],
    "added supply categories do not alter stock storage marking or usefulness")
expectRefusal(alpha, spec("late"), "api_sealed")

local support = {}
Host.appendSupportSummary(support)
local report, console = table.concat(support, "\n"), table.concat(logs, "\n")
assert(report:find("API definitions alpha.example: 2 of 27 definitions ready", 1, true)
    and report:find("API definitions zeta.example: 13 of 17 definitions ready", 1, true)
    and report:find("supplies supply-14 (supply_limit_reached)", 1, true), report)
assert(console:find("zeta.example", 1, true)
    and console:find("supplies supply-16 (supply_limit_reached)", 1, true)
    and console:find("alpha.example: items[2] must be an exact item type or tag reference", 1, true))

SC_TEST_REPORT = "API_SEARCH_REGISTRATION_PASS"
