-- SPDX-License-Identifier: MIT
-- Inspect production locals in the stock Kahlua runner without shipping hooks.
local matrix = SC_TEST_EXPEDITION_MATRIX
matrix.captures("SCExpedition.lua", "SUPPLY_CATEGORIES validRequest")
matrix.captures("SCEncounter.lua",
    "categoryRoomTokens logicalWeaponRoomTokens logicalWeaponContainerTokens itemCategory matchesSupplyRequest")
matrix.captures("SCLogistics.lua", "profiles storageCategory roleWeights requestedSupplyMatches")
matrix.captures("SCUI.lua", "BASE_STORAGE_CATEGORIES")
matrix.captures("SCUIContext.lua", "addStorageCategories")
matrix.captures("SCUIExpeditions.lua", "CATEGORIES")
matrix.captures("SCExpeditionIntegration.lua", "selectStorage")

Keyboard = {}
ISPanel = { derive = function() return {} end }
ISScrollingListBox = ISPanel
Fluid = { Water = "Water", Bleach = "Bleach" }
function getText(key) return key end

-- Fields below exercise the methods LF actually reads. Names, display
-- categories, tags and spoilage come from the installed 42.23.0 item scripts.
local stock = {
    { "Apple", "Food", "Food", 8 },
    { "CannedCorn", "Food", "Food" },
    { "Garlic", "Food", "Food", 28 },
    { "Plantain", "Food", "FirstAid", 10 },
    { "BlackSage", "Food", "FirstAid", 10, { herbaltea = true } },
    { "WaterBottle", "Item", "Water" },
    { "Canteen", "Item", "WaterContainer" },
    { "Bleach", "Item", "Household" },
    { "Bandage", "Item", "FirstAid" },
    { "AlcoholBandage", "Item", "FirstAid" },
    { "BandageDirty", "Item", "FirstAid" },
    { "RippedSheets", "Item", "Household" },
    { "RippedSheetsDirty", "Item", "Household" },
    { "Pills", "Item", "FirstAid" },
    { "AlcoholWipes", "Item", "FirstAid" },
    { "Splint", "Item", "FirstAid" },
    { "Bullets9mm", "Item", "Ammo" },
    { "ShotgunShells", "Item", "Ammo" },
    { "Vest_BulletCivilian", "Clothing", "ProtectiveGear" },
    { "BaseballBat", "Weapon", "SportsWeapon" },
    { "Machete", "Weapon", "GardeningWeapon" },
    { "Screwdriver", "Weapon", "ToolWeapon", nil, { screwdriver = true } },
    { "Saw", "Item", "Tool", nil, { saw = true } },
    { "Hammer", "Weapon", "ToolWeapon", nil, { hammer = true } },
    { "Nails", "Item", "Material" },
    { "NailsBox", "Item", "Material" },
    { "ConcretePowder", "Item", "Material" },
    { "SheetMetal", "Item", "Material" },
    { "Thread", "Item", "Material" },
    { "WoolRaw", "Item", "Material" },
    { "BellPepperBagSeed", "Literature", "Gardening" },
    { "Shirt_Denim", "Clothing", "Clothing" },
    { "Bag_Schoolbag", "Container", "Bag" },
    { "Garbagebag", "Container", "Container" },
    { "Book", "Literature", "Literature" },
    { "Pencil", "Weapon", "HouseholdWeapon", nil, { write = true, nomaintenancexp = true } },
    { "Paperclip", "Item", "Material" },
    { "CarKey", "Key", "Security" },
    { "CigaretteSingle", "Food", "Junk" },
    { "Dogfood", "Food", "Food" },
}

local classes = { Weapon = "HandWeapon", Clothing = "Clothing", Container = "InventoryContainer" }
local dressings = { Bandage = true, AlcoholBandage = true, BandageDirty = true,
    RippedSheets = true, RippedSheetsDirty = true }
local fluidItems = {
    WaterBottle = { capacity = 1, water = true },
    Canteen = { capacity = 0.9, water = true },
    Bleach = { capacity = 1, water = false },
}
local function item(row)
    local value = { __class = classes[row[2]] }
    function value:getFullType() return "Base." .. row[1] end
    function value:getCategory() return row[2] end
    function value:getDisplayCategory() return row[3] end
    function value:isCanBandage() return dressings[row[1]] == true end
    function value:isAlcoholic() return row[1] == "AlcoholBandage" end
    function value:hasTag(name) return row[5] ~= nil and row[5][name:lower()] == true end
    if row[2] == "Food" then
        function value:getCalories() return 1 end
        function value:getOffAgeMax() return row[4] end
    elseif row[2] == "Container" then
        local bag = {}
        function value:getInventory() return bag end
        function value:getItemContainer() return bag end
    elseif row[2] == "Weapon" then
        function value:getMaxDamage() return 1 end
    end
    local contents = fluidItems[row[1]]
    if contents then
        local fluid = {}
        function fluid:getCapacity() return contents.capacity end
        function fluid:getAmount() return contents.capacity end
        function fluid:isWaterOnlySource() return contents.water end
        function fluid:contains(kind)
            if contents.water then return kind == Fluid.Water end
            return kind == Fluid.Bleach
        end
        function value:getFluidContainer() return fluid end
    end
    return value
end

SC_TEST_SUPPLY_CATEGORIES = {
    items = stock,
    item = item,
    -- Deliberately overlapping evidence exercises actual precedence.
    overlaps = {
        { "medicine_before_water", "Bandage", "Item", "FirstAid" },
        { "water_before_food", "Apple", "Food", "Food", 8 },
    },
}
