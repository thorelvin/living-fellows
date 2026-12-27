-- SPDX-License-Identifier: MIT
-- Register a private category after the real planner has taken its options table.
local SC = LivingFellows
local categories = assert(SC.SupplyCategories)
local options = assert(SC_TEST_CAPTURED_LOCALS.SCUIExpeditions.CATEGORIES)
local count = #options
local id = "fixture.baseline:herbs"
local definition = {
    id = id,
    label = "Gather herbs",
    items = { "Base.Garlic", "Base.Book", "Base.Plantain", "Base.WaterBottle", "Base.CarKey", "tag:HerbalTea" },
    roomContains = { "garden" },
    storage = "food",
    maxQuantity = 16,
}
assert(not categories.add({
    id = "fixture_unnamespaced", label = definition.label, items = definition.items,
}), "add-on supply ids must have a namespace")
assert(#options == count and not categories.requestIds.fixture_unnamespaced,
    "a rejected id changed the planner or request index")
assert(categories.add(definition), "supply category should register before the seal")
assert(#options == count + 1 and options[#options].value == id and options[#options].label == definition.label,
    "the existing Search planner did not see the added category")
local saved = assert(categories.byId(id))
assert(saved.added and saved.storage == "food" and saved.maxQuantity == 16 and categories.requestIds[id])
assert(SC.UIExpeditions.searchCategoryLabel(id) == definition.label,
    "the real Search planner omitted the add-on label")

definition.items[1] = "Base.Hammer"
definition.roomContains[1] = "unrelated"
assert(saved.roomContains[1] == "garden",
    "registered room fragments follow the calling table")
local item = SC_TEST_SUPPLY_CATEGORIES.item
local garlic = item({ "Garlic", "Food", "Food", 28 })
local book = item({ "Book", "Literature", "Literature" })
local hammer = item({ "Hammer", "Weapon", "ToolWeapon" })
assert(categories.matchesAdded(id, garlic) and categories.matchesAdded(id, book)
    and categories.matchesAdded(id, hammer) == false and categories.matchesAdded("useful", book) == nil,
    "named Search matching changed stock classification or followed mutable registration inputs")
local function withTag(name)
    local tagged = item({ "Paperclip", "Item", "Material" })
    function tagged:getTags()
        return { iterator = function()
            local available = true
            return {
                hasNext = function() return available end,
                next = function() available = false return name end,
            }
        end }
    end
    return tagged
end
assert(categories.matchesAdded(id, withTag("base:herbaltea"))
    and categories.matchesAdded(id, withTag("other:herbaltea")) == false
    and categories.matchesAdded(id, withTag("base:herbalteatool")) == false,
    "tag matching must use the exact native tag")
assert(not categories.add(definition)
    and #options == count + 1 and categories.byId(id) == saved,
    "a duplicate replaced an existing supply record")
local function supplyItem(name, category, display)
    local value = item({ name, category, display })
    function value:getActualWeight() return 0.2 end
    if category == "Food" then
        function value:getHungerChange() return -0.1 end
    end
    return value
end

local actor, bag = {}, { hasRoomFor = function() return true end }
local logistics = SC.Logistics
local audit = {
    role = "generalist", profile = categories.profiles.generalist, counts = { food = 10 },
    inventory = bag, capacity = 10, carryCapacity = 10, weight = 1, softRatio = 0.72, hardRatio = 0.9,
}
local projection = {
    audit = audit, bags = { { container = bag, factor = 1, free = 10, added = 0 } },
    rawAdded = 0, baseWeight = 1, targets = {},
}
local commands = { scavengeRequestedCategory = id }
local plantain = supplyItem("Plantain", "Food", "FirstAid")
local cantEat = { isCantEat = function() return true end }
function plantain:getScriptItem() return cantEat end
function plantain:getHungerChange() return 0 end
local function choice(value, category, request)
    return logistics.lootChoice(actor, value, category, projection, request or commands, nil, true)
end
local found = assert(choice(plantain, "food"), "named Search did not admit fresh Plantain")
assert(found.category == "food" and found.score >= logistics.TIER.useful,
    "explicit collection changed Plantain's stock category or failed to score it as requested stock")
assert(not choice(plantain, "food", { scavengeRequestedCategory = "food" })
    and not SC.Needs.isSafeFoodItem(plantain), "ordinary Search or consumption treated Plantain as rations")
function plantain:getHungerChange() return -0.1 end
assert(not SC.Needs.isSafeFoodItem(plantain), "ordinary consumption ignored CantEat")

-- A closed tin as the game has it: it can't be eaten, and it says nothing about hunger.
local function tin(name, opening)
    local value = supplyItem(name, "Food", "Food")
    function value:getScriptItem() return cantEat end
    function value:getHungerChange() return 0 end
    function value:getOpeningRecipe() return opening end
    return value
end
do
    local trip, own = { scavengeRequestedCategory = "food" }, {}
    local beans, unlabelled = tin("TinnedBeans", "OpenCannedFood"), tin("MysteryCan")
    local dented = tin("DentedCan", "OpenCannedFood")
    local meal = supplyItem("Crisps", "Food", "Food")
    assert(not SC.Needs.isSafeFoodItem(beans), "a closed tin became a meal")
    assert(choice(beans, "food", trip), "a food trip left a closed tin behind")
    assert(choice(unlabelled, "food", trip), "a food trip left a tin without a label behind")
    local _, dentedReason = choice(dented, "food", trip)
    assert(dentedReason == "unsafe_food", "a dented tin was taken: " .. tostring(dentedReason))
    assert(SC.Needs.lootTier(beans) == 2 and SC.Needs.lootTier(unlabelled) == 4 and SC.Needs.lootTier(dented) == nil,
        "tins are taken in the wrong order")
    local counts, items, target = audit.counts, audit.items, audit.profile.target.food
    audit.counts, audit.items = { food = 0 }, {}
    assert(choice(beans, "food", own), "a hungry companion left a closed tin behind")
    for index = 1, target do audit.items[index] = { item = beans, category = "food" } end
    audit.counts.food = target
    -- Someone looking after themselves, not bringing extras home for the camp.
    local function wants(value) return (logistics.canTake(actor, value, "food", audit)) end
    assert(not wants(beans), "a companion filled the pack with tins")
    assert(wants(meal), "tins in the pack took the place of a meal")
    assert(logistics.canTake(actor, meal, "food", audit, nil, {}), "tins in the pack kept a meal on the camp shelf")
    for index = 1, target do audit.items[index] = { item = meal, category = "food" } end
    audit.closedTinsOf = nil
    assert(not wants(meal), "a companion with enough meals took one more")
    audit.counts, audit.items, audit.closedTinsOf = counts, items, nil
end

local hazards = { isRotten = true, isBurnt = true, getPoisonPower = 1, isbDangerousUncooked = true }
for method, result in pairs(hazards) do
    plantain[method] = function() return result end
    local selected, reason = choice(plantain, "food")
    assert(not selected and reason == "unsafe_food", "named collection bypassed " .. method)
    plantain[method] = nil
end

local water = supplyItem("WaterBottle", "Item", "Water")
function water:getFluidContainer()
    return { isEmpty = function() return false end, isTainted = function() return true end }
end
local selected, reason = choice(water, "water")
assert(not selected and reason == "unsafe_water", "named collection bypassed contaminated water")
local apple = supplyItem("Apple", "Food", "Food")
selected, reason = choice(apple, "food")
assert(not selected and reason == "supply_not_requested", "unlisted matching stock category passed Logistics")

local key = supplyItem("CarKey", "Key", "Security")
assert(choice(key).category == "general" and not logistics.canTake(actor, key, nil, audit, "useful"),
    "named-only item shifted stock classification or Useful admission")
audit.weight = 8.9
local accepted, refusal = logistics.canTake(actor, plantain, nil, audit, id)
assert(not accepted and refusal == "loadout_too_heavy", "named membership bypassed hard weight")

local room, container = { name = "community_garden" }, { getType = function() return "crate" end }
local owner = { square = { getRoom = function() return room end } }
assert(SC.Encounter._roomAffinityBonus(container, owner, { [id] = true }) == 30,
    "a named Search's room preference did not affect container choice")
assert(not SC.Encounter._wantedCategories(actor, { scavengeRequestedCategory = "useful" }, {})[id],
    "a named room preference leaked into stock Useful")
room.name = "garage"
assert(SC.Encounter._roomAffinityBonus(container, owner, { [id] = true }) == 0,
    "named room preference applied to an unrelated room")

for index = 2, 16 do
    assert(categories.add({
        id = "fixture.cap:category_" .. index, label = "Stock supplies", items = { "Base.Nails" },
    }), "the capacity was below 16 categories")
end
assert(not categories.add({
    id = "fixture.cap:overflow", label = "Stock supplies", items = { "Base.Nails" },
}) and #options == count + 16 and not categories.requestIds["fixture.cap:overflow"],
    "supplying a seventeenth category changed a live index")
categories.seal()
assert(not categories.add({
    id = "fixture.cap:late", label = "Stock supplies", items = { "Base.Nails" },
}) and not categories.requestIds["fixture.cap:late"],
    "the sealed supply registry admitted a late category")
print("SUPPLY_CATEGORIES_ADDED_PASS options=16 exact_tags=true sealed=true")
