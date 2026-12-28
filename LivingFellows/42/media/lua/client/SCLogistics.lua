-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows
if not SC.Custody then require "SCCustody" end
local Custody = SC.Custody
if not SC.CustodyWorkChecks then require "SCCustodyWorkChecks" end
local WorkChecks = SC.CustodyWorkChecks

local function manualWearCustody(_, data)
    return type(data) == "table" and data.SC_ManualWearFor ~= nil
end

if not Custody.registered("manual-wear", "SCLogistics") then
    Custody.claim {
        name = "manual-wear", owner = "SCLogistics", marks = { "SC_ManualWearFor" },
        check = manualWearCustody,
    }
end
if not SC.GameplayUtil and type(require) == "function" then pcall(require, "SCGameplayUtil") end

SC.Logistics = SC.Logistics or {}
local Logistics = SC.Logistics
require "SCMedicKit"
if type(require) == "function" then require "SCSupplyCategories" end
local Supply = SC.SupplyCategories
local addedSupplyCategories = Supply.added
local states = setmetatable({}, { __mode = "k" })
local pendingGifts = setmetatable({}, { __mode = "k" })
local storageFor
local Preparation = { actors = setmetatable({}, { __mode = "k" }) }

local function U()
    return SC.GameplayUtil
end

local function inventoryRevision(actor)
    local index = SC.InventoryIndex
    return index and index.version and index.version(actor)
end

local function nestedInventory(item)
    local nested, ok = U().call(item, "getItemContainer")
    if ok and nested then return nested, true end
    return U().call(item, "getInventory")
end

local function supervisor()
    if type(SC.ActionSupervisor) == "table" then return SC.ActionSupervisor end
    return nil
end

local function walkContainer(container, limit, callback, visited)
    if not container or limit.remaining <= 0 then return end
    visited = visited or setmetatable({}, { __mode = "k" })
    if visited[container] then return end
    visited[container] = true
    local items, itemsOk = U().call(container, "getItems")
    if not itemsOk and type(container) == "table" then items = container.items or container end
    U().each(items, limit.remaining, function(item)
        limit.remaining = limit.remaining - 1
        if callback(item, container) == false or limit.remaining <= 0 then return false end
        local nested, nestedOk = nestedInventory(item)
        if nestedOk and nested then walkContainer(nested, limit, callback, visited) end
        return limit.remaining > 0
    end)
end

local HabitStock = { looseLimit = 4, sourceBudget = 5, itemBudget = 16 }
HabitStock.tobaccoTypes = {
    ["Base.CigaretteSingle"] = "loose",
    ["Base.CigarettePack"] = "pack",
}
-- Carried igniters named by the stock cigarette scripts. A lit candle and
-- a vehicle lighter are handled as flames, not as pocket stock.
HabitStock.igniterTypes = {
    ["Base.Lighter"] = true, ["Base.LighterDisposable"] = true,
    ["Base.LighterBBQ"] = true, ["Base.Lighter_Battery"] = true,
    ["Base.Matchbox"] = true, ["Base.Matches"] = true,
}
HabitStock.carriedTypes = {
    "CigaretteSingle", "CigarettePack", "Lighter", "LighterDisposable",
    "LighterBBQ", "Lighter_Battery", "Matchbox", "Matches",
}

function HabitStock.profile(actor)
    local habits = SC.Habits
    return habits and type(habits.smokingProfile) == "function"
        and habits.smokingProfile(actor) or nil
end

function HabitStock.kind(item)
    local fullType = U().itemType(item)
    if HabitStock.tobaccoTypes[fullType] then return "tobacco", HabitStock.tobaccoTypes[fullType] end
    if HabitStock.igniterTypes[fullType] then return "igniter" end
end

function HabitStock.hasUse(item)
    local count = tonumber((U().call(item, "getCurrentUses")))
    if count ~= nil then return count >= 1 end
    local amount = tonumber((U().call(item, "getCurrentUsesFloat")))
    local use = tonumber((U().call(item, "getUseDelta")))
    return amount ~= nil and use ~= nil and use > 0 and amount + 0.00001 >= use
end

local profiles = Supply.profiles
local storageCategory = Supply.storageCategory
local roleWeights = Supply.roleWeights

local function lower(value)
    return string.lower(tostring(value or ""))
end

local function typeContains(itemType, fragments)
    for _, fragment in ipairs(fragments) do
        if string.find(itemType, fragment, 1, true) then return true end
    end
    return false
end

-- Things worth carrying home for nobody: ruined gear that cannot be repaired,
-- and the small rubbish a scavenging run accumulates. Deliberately narrow -- a
-- companion quietly binning something useful is far worse than one carrying a
-- broken fork -- so it is an explicit list plus provably ruined condition, and
-- never a favourite or a keepsake.
local TRASH_TYPES = {
    "dirtyrag", "burntfood", "emptybottle", "brokenglass", "brokenbottle",
    "garbagebag", "tinlid", "cigarettebutt", "unusablemetal", "unusablewood",
}

function Logistics.isTrash(item)
    if item == nil then return false end
    local utility = U()
    if utility.call(item, "isFavorite") == true then return false end
    if SC.PersonalItems and type(SC.PersonalItems.personalRecord) == "function"
        and SC.PersonalItems.personalRecord(item) ~= nil then
        return false
    end
    local itemType = lower(utility.itemType(item) or "")
    if itemType == "" then return false end
    -- A native garbage bag is usable carry gear, not loose rubbish. Never
    -- choose the trash pile for a real inventory container by its filename.
    local nested, nestedOk = nestedInventory(item)
    if nestedOk and nested then return false end
    if typeContains(itemType, TRASH_TYPES) then return true end
    -- Ruined and beyond repair: a weapon or tool at zero condition is weight.
    local condition, conditionOk = utility.call(item, "getCondition")
    local maximum, maximumOk = utility.call(item, "getConditionMax")
    if conditionOk and maximumOk and tonumber(maximum) ~= nil
        and tonumber(maximum) > 0 and tonumber(condition) == 0 then
        return true
    end
    return false
end

local function isClothingItem(item)
    if not item then return false end
    local clothing, clothingOk = U().call(item, "IsClothing")
    if clothingOk and clothing == true then return true end
    if U().instanceOf(item, "Clothing") then return true end
    local category, categoryOk = U().call(item, "getCategory")
    local display, displayOk = U().call(item, "getDisplayCategory")
    return (categoryOk and lower(category) == "clothing")
        or (displayOk and lower(display) == "clothing")
end

-- Filtered masks consume their fitted filter while worn. Their use is a
-- player's loadout choice, including the improvised native variant.
function Logistics.manualOnlyFilterMask(item)
    if not item or type(U().itemHasTag) ~= "function" then return false end
    for _, tag in ipairs({ "gasmask", "gasmasknofilter", "respirator",
        "respiratornofilter", "improvisedgasmask" }) do
        if U().itemHasTag(item, tag) then return true end
    end
    return false
end
Logistics.isManualOnlyFilterMask = Logistics.manualOnlyFilterMask

function Logistics.itemCategory(item)
    local utility = U()
    if SC.MedicKit.isKit(item) then return "container" end
    if U().itemType(item)=="Base.Splint" then return "medicine" end
    if SC.FarmStorage and SC.FarmStorage.isManure(item) then return "manure" end
    if SC.ExpeditionFuel and SC.ExpeditionFuel.canInfo(item) then return "tools" end
    if SC.CleaningSupplies and SC.CleaningSupplies.containsCleaner(item) then return "tools" end
    local fluid=select(1,utility.call(item,"getFluidContainer"))
    for _,name in ipairs({"CowMilk","SheepMilk"}) do
        if Fluid and Fluid[name] and fluid
            and (tonumber((select(1,utility.call(fluid,"getAmount")))) or 0)>0
            and select(1,utility.call(fluid,"isPureFluid",Fluid[name]))==true then return "food" end
    end
    local fullType = utility.itemType(item)
    if HabitStock.tobaccoTypes[fullType] or HabitStock.igniterTypes[fullType] then return "general" end
    local itemType = lower(fullType)
    if itemType=="base.woolraw" then return "crafting" end
    local category, categoryOk = utility.call(item, "getCategory")
    category = categoryOk and lower(category) or ""
    local display, displayOk = utility.call(item, "getDisplayCategory")
    display = displayOk and lower(display) or ""
    -- Before any category can claim it: a ruined axe is still an axe by type,
    -- and would otherwise be shelved with the weapons.
    if Logistics.isTrash(item) then return "trash" end
    -- Build 42 mops and brooms are HandWeapon/HouseholdWeapon items. Their
    -- native cleaning role wins before the weapon loadout and cargo rules.
    if SC.CleaningSupplies and SC.CleaningSupplies.isTool(item) then return "tools" end
    if SC.BaseLife and SC.BaseLife.isValuableItem
        and SC.BaseLife.isValuableItem(item) then return "valuables" end
    if SC.FarmWork and type(SC.FarmWork.isFarmingSupply) == "function"
        and SC.FarmWork.isFarmingSupply(item) == true then return "farming" end
    -- Check the engine category before filename heuristics. Ordinary magazines
    -- otherwise match the ammunition fragment below and get shelved with ammo.
    if category == "literature" or display == "literature" then return "literature" end
    if SC.Medical and SC.Medical.dressingRank and SC.Medical.dressingRank(item, false) then
        return "medicine"
    end
    if typeContains(itemType, { "bandage", "rippedsheet", "disinfect", "painkiller",
        "antibiotic", "suture", "firstaid", "alcoholwipes", "pills" })
        or category == "medical" or display == "medical" then return "medicine" end
    if SC.Needs and type(SC.Needs.isDrinkingContainer)=="function"
        and SC.Needs.isDrinkingContainer(item) then return "water" end
    if typeContains(itemType, { "waterbottle", "canteen", "flask" })
        or utility.itemHasTag(item, "WaterContainer") then return "water" end
    if category == "food" or utility.hasMethod(item, "getCalories") then return "food" end
    -- Runtime class identity must win over filename heuristics: vanilla armor
    -- types such as Vest_BulletCivilian contain "bullet" but are Clothing,
    -- not ammunition.
    if isClothingItem(item) or category == "clothing" or display == "clothing" then
        return "clothing"
    end
    if typeContains(itemType, { "ammo", "bullet", "shell", "cartridge", "magazine" })
        or category == "ammunition" then return "ammunition" end
    --[[
    A pen is defined in the game's own weapon.txt with ItemType = base:weapon,
    so it used to count toward the weapon loadout. Combat refuses to swing a
    diarist's pen (weaponRecord skips writing implements), so a companion
    carrying two pens reported a satisfied weapon loadout, stopped scavenging
    weapons entirely, and then fled every fight bare-handed. The two systems
    have to agree on what a weapon is.

    A weapon at zero condition is likewise not one for loadout purposes:
    weaponUsableNow rejects it in combat, so counting it as satisfying the
    need would keep a companion "armed" with something it will never swing.
    ]]
    if utility.instanceOf(item, "HandWeapon") or category == "weapon" then
        local hasData, hasDataOk = utility.call(item, "hasModData")
        if (not hasDataOk or hasData == true) and SC.PersonalItems
            and type(SC.PersonalItems.personalRecord) == "function" then
            local personal = SC.PersonalItems.personalRecord(item)
            if personal and personal.kind == "writing_implement" then return "general" end
        end
        local conditionValue = select(1, utility.call(item, "getCondition"))
        local condition = tonumber(conditionValue)
        if condition ~= nil and condition <= 0 then return "general" end
        return "weapon"
    end
    if typeContains(itemType, { "plank", "nails", "log", "cement", "concrete",
        "sandbag", "gravelbag", "wire", "metalbar", "metalpipe", "sheetmetal" })
        or display == "material" or category == "material" then return "construction" end
    if utility.itemHasTag(item, "Hammer") or utility.itemHasTag(item, "Axe")
        or utility.itemHasTag(item, "Saw") or utility.itemHasTag(item, "Screwdriver")
        or typeContains(itemType, { "hammer", "hatchet", "woodaxe", "handsaw",
            "screwdriver", "wrench", "crowbar", "torch", "weldermask" })
        or category == "tool" or display == "tool" then return "tools" end
    -- A battery is crafting stock, which means it is always worth carrying
    -- home -- and it is also what keeps a flashlight working, so a companion
    -- that never picks one up can never swap a flat torch. A car battery is
    -- thirty kilos of vehicle part and is emphatically not this.
    if string.find(itemType, "battery", 1, true) ~= nil
        and string.find(itemType, "carbattery", 1, true) == nil then
        return "crafting"
    end
    if typeContains(itemType, { "scrap", "electronic", "screws", "glue", "ducttape",
        "adhesivetape", "twine", "thread", "leather", "rope", "tarp", "fabric" })
        or display == "crafting" then return "crafting" end
    local nested, nestedOk = nestedInventory(item)
    if nestedOk and nested then return "container" end
    return "general"
end

function Logistics.roleOf(actor)
    local id = actor and U().idOf(actor) or nil
    if id and SC.BaseLife and type(SC.BaseLife.resident) == "function" then
        local resident = SC.BaseLife.resident(id)
        if resident and profiles[resident.role] then return resident.role end
    end
    if id and SC.Registry and type(SC.Registry.byId) == "function"
        and SC.Background and type(SC.Background.preferredRole) == "function" then
        local record = SC.Registry.byId(id)
        local personality = record and type(record.state) == "table"
            and type(record.state.personality) == "table" and record.state.personality or nil
        local background = personality and personality.background
            or (record and record.background)
        local role = background and SC.Background.preferredRole(background) or nil
        if profiles[role] then return role end
    end
    return "generalist"
end

function Logistics.roleMinimums(actor)
    local profile = profiles[Logistics.roleOf(actor)] or profiles.generalist
    return profile.keep
end

local function overloadAllowed(actor)
    -- Logistics.status is used as a read-only decision probe. Reading the
    -- already-persisted actor flag avoids Commands.peek() initializing a new
    -- command state (and its personal keepsake) merely because load was read.
    local data, dataOk = U().call(actor, "getModData")
    if dataOk and type(data) == "table" then return data.SC_AllowOverload == true end
    return false
end

local function loadRatios(role, actor)
    if overloadAllowed(actor) then
        return U().config("logisticsOverloadSoftLoadRatio"),
            U().config("logisticsOverloadHardLoadRatio")
    end
    if role == "quartermaster" then
        return U().config("logisticsQuartermasterSoftLoadRatio"),
            U().config("logisticsQuartermasterHardLoadRatio")
    end
    return U().config("logisticsSoftLoadRatio"),
        U().config("logisticsHardLoadRatio")
end

function Logistics.physicalLoadLimit(actor)
    local weight, capacity, _, inventory = U().inventoryLoad(actor)
    if type(weight) ~= "number" or type(capacity) ~= "number" or capacity <= 0 then
        return nil
    end
    local _, hard = loadRatios(Logistics.roleOf(actor), actor)
    return weight, capacity * hard, inventory
end

function Logistics.expeditionLoadFull(actor)
    local weight, limit = Logistics.physicalLoadLimit(actor)
    return weight ~= nil and weight >= limit
end

-- Use the same walking allowance as lootChoice, without scanning bags.
function Logistics.expeditionPackFull(actor)
    local weight, physical = U().inventoryLoad(actor)
    local capacity = math.min(physical, U().carryCapacity(actor, physical))
    local soft = loadRatios(Logistics.roleOf(actor), actor)
    return capacity > 0 and weight + 0.000001 >= capacity * math.min(0.72, soft)
end

-- Exact items a job owns until it delivers them: field-order harvest, wood
-- and borrowed axes, a harvest kept for pickup, refuel/upkeep supplies and
-- expedition receipts. keptHarvestDeposit admits one case: a harvest kept for
-- pickup because no car was chosen may go into camp storage.
local buildRequirements

-- A hammer, plank or nail fetched for a barricade is not surplus while that
-- barricade is still the worker's order, however loaded the worker is. Read the
-- saved order, because Commands.peek creates state and hands out a keepsake.
local function barricadeKit(actor, item)
    local data = select(1, U().call(actor, "getModData"))
    if type(data) ~= "table" or data.SC_Order ~= "work"
        or data.SC_WorkKind ~= "barricade" then return false end
    for _, requirement in ipairs(buildRequirements) do
        local ok, matched = pcall(requirement.predicate, item)
        if ok and matched == true then return true end
    end
    return false
end

local function readCustodyData(item)
    local data = select(1, U().call(item, "getModData"))
    if type(data) == "table" then return data end
end

Custody.define("logistics-work-cargo", {
    { steps = {
        { check = function(item, _, ctx)
            local actor = ctx.actor
            if barricadeKit(actor, item) then return true end
            if SC.BaseWork and type(SC.BaseWork.cargoReserved) == "function"
                and SC.BaseWork.cargoReserved(actor, item) then return true end
            if SC.Fishing and type(SC.Fishing.gearReserved) == "function"
                and SC.Fishing.gearReserved(actor, item) then return true end
            if SC.Expedition and SC.Expedition.receiptPending
                and SC.Expedition.receiptPending(item) then return true end
        end },
    } },
    { read = readCustodyData, missing = false, steps = {
        { check = function(_, data, ctx)
            return data.LF_BaseReturnOwner == tostring(U().idOf(ctx.actor) or "")
                and not ctx.baseReturnDeposit
        end },
        { check = function(item, data, ctx)
            local fieldMarked = data.LF_FieldOrder ~= nil
                or data.LF_FieldBorrowedAxe ~= nil or data.LF_FieldCarryWorker ~= nil
            ctx.logisticsFieldMarked = fieldMarked
            if fieldMarked and SC.FieldWork and type(SC.FieldWork.reserved) == "function"
                and SC.FieldWork.reserved(item) == true
                and not (ctx.keptHarvestDeposit and data.LF_FieldOrder == nil
                    and data.LF_FieldBorrowedAxe == nil
                    and data.LF_FieldCarryWorker == tostring(U().idOf(ctx.actor) or "")) then
                return true
            end
        end },
        { name = "refuel-or-upkeep", fallback = WorkChecks.refuelOrUpkeep },
        { name = "quest-item", fallback = function(_, data) return data.LF_QuestItem == true end },
        { name = "quest-reward", fallback = function(_, data) return data.LF_QuestReward == true end },
        { name = "trade-recovery", fallback = function(_, data)
            return data.LF_TradeRecoveryId ~= nil or data.LF_TradeRecoveryBuildId ~= nil
        end },
        { name = "chef-supply", fallback = WorkChecks.chefSupply },
        { name = "preservation", fallback = WorkChecks.preservation },
        { check = function(item, data, ctx)
            if (data.LF_CleanToolJobId ~= nil or data.LF_CleanLiquidJobId ~= nil)
                and SC.BaseWork and type(SC.BaseWork.choreReserved) == "function"
                and SC.BaseWork.choreReserved(item) == true then return true end
            -- A field mark was handled above, even when its owner released it.
            if not ctx.logisticsFieldMarked and SC.WorkTransport
                and type(SC.WorkTransport.isCargoProtected) == "function"
                and SC.WorkTransport.isCargoProtected(item, ctx.actor,
                    ctx.baseReturnDeposit and "base_return_deposit" or "loadout") == true then
                return true
            end
        end },
    } },
})

local function workCargo(actor, item, keptHarvestDeposit, baseReturnDeposit)
    return Custody.check("logistics-work-cargo", item, actor,
        nil, nil, nil, keptHarvestDeposit, baseReturnDeposit)
end

Logistics._workCargo = workCargo

-- A favorite, a loan, or another owner's reserved unit does not count as
-- available stock for personal consumption.
function HabitStock.available(actor, item)
    if select(1, U().call(item, "isFavorite")) == true
        or workCargo(actor, item)
        or SC.PersonalItems and type(SC.PersonalItems.isProtected) == "function"
            and SC.PersonalItems.isProtected(item, actor, "habit_consume") then return false end
    local service = supervisor()
    if service and type(service.isReserved) == "function" and service.isReserved(item) then
        local token = type(service.current) == "function" and service.current(actor) or nil
        for _, held in ipairs(token and token.reservations or {}) do
            if held == item then return true end
        end
        return false
    end
    return true
end

Logistics._habitStockAvailable = HabitStock.available

function HabitStock.usable(actor, item, kind, predicate, storage)
    if not item then return false end
    if predicate then
        if predicate(item, storage) ~= true then return false end
    else
        local itemKind, form = HabitStock.kind(item)
        if itemKind ~= kind or (form ~= "loose" and not HabitStock.hasUse(item)) then return false end
    end
    return HabitStock.available(actor, item)
end

function Logistics.habitCarriedSupply(actor, itemTypes, predicate)
    local indexed = SC.InventoryIndex and SC.InventoryIndex.get and SC.InventoryIndex.get(actor)
    if not indexed then return nil end
    for _, itemType in ipairs(itemTypes) do
        for _, item in ipairs(indexed.itemsByType[itemType] or {}) do
            local source = U().call(item, "getContainer")
            if source and U().inventoryContains(source, item)
                and HabitStock.usable(actor, item, nil, predicate) then return item end
        end
    end
end

function Logistics.smokingSupplies(actor)
    if not HabitStock.profile(actor) then return nil, nil end
    local indexed = SC.InventoryIndex and SC.InventoryIndex.get and SC.InventoryIndex.get(actor)
    if not indexed or type(indexed.itemsByType) ~= "table" then return nil, nil end
    local tobacco, igniter
    for _, shortType in ipairs(HabitStock.carriedTypes) do
        for _, item in ipairs(indexed.itemsByType[shortType] or {}) do
            local kind = HabitStock.kind(item)
            local source = U().call(item, "getContainer")
            if source and U().inventoryContains(source, item)
                and (kind == "tobacco" and not tobacco or kind == "igniter" and not igniter)
                and HabitStock.usable(actor, item, kind) then
                if kind == "tobacco" then tobacco = item else igniter = item end
            end
            if tobacco and igniter then return tobacco, igniter end
        end
    end
    return tobacco, igniter
end

function HabitStock.storageAccess(actor, base, storage)
    if not storage or type(storage.x) ~= "number" or type(storage.y) ~= "number"
        or not base.withdrawable(storage) then return nil end
    local x, y, z = U().position(actor)
    if x == nil or y == nil or math.floor(z or 0) ~= (tonumber(storage.z) or 0)
        or math.abs(math.floor(x) - storage.x) > 1 or math.abs(math.floor(y) - storage.y) > 1 then return nil end
    local object = base.resolveObject(storage)
    if not object or U().directInteractionAccess(actor, object) ~= true then return nil end
    return base.resolveContainer(storage)
end

function HabitStock.canWithdraw(actor, storage, container, item, kind, predicate)
    return HabitStock.usable(actor, item, kind, predicate, storage)
        and U().call(item, "getContainer") == container
        and U().canRemoveFromContainer(container, actor, item) == true
end

function HabitStock.unreserved(base, storage, container, item, units)
    local itemType = U().itemType(item)
    local reserve = base.storageReserve(storage, itemType)
    if reserve <= 0 then return true end
    -- This optional chore must not fall back to a whole-container Lua scan.
    local count, called = U().call(container, "getCountType", itemType)
    return called and type(count) == "number" and count >= reserve + (units or 1)
end

function Logistics.validateHabitSupply(actor, candidate, predicate)
    local base = SC.BaseLife
    if not actor or not base or type(candidate) ~= "table" or not candidate.storage
        or not candidate.item or not candidate.container
        or base.storage(candidate.storage.id) ~= candidate.storage then return false end
    if not predicate and not HabitStock.profile(actor) then return false end
    local storage, item, kind = candidate.storage, candidate.item, candidate.kind
    if kind == "igniter" then predicate = nil end
    local container = HabitStock.storageAccess(actor, base, storage)
    if not container or container ~= candidate.container
        or not U().inventoryContains(container, item)
        or not HabitStock.canWithdraw(actor, storage, container, item, kind, predicate) then return false end
    if kind == "igniter" then
        local spare = candidate.spare
        if not spare or spare == item or not U().inventoryContains(container, spare)
            or not HabitStock.canWithdraw(actor, storage, container, spare, kind) then return false end
        if U().itemType(item) == U().itemType(spare) then
            return HabitStock.unreserved(base, storage, container, item, 2)
        end
        if not HabitStock.unreserved(base, storage, container, spare) then return false end
    end
    return HabitStock.unreserved(base, storage, container, item)
end

-- Resume a bounded walk of registered marks and their flat native containers.
-- No search of world tiles, path requests or camp jobs.
function Logistics.findHabitSupply(actor, kind, cursor, predicate)
    local base = SC.BaseLife
    local active = actor and base and base.active and base.active()
    if not active or (not predicate and (kind ~= "tobacco" and kind ~= "igniter"
        or not HabitStock.profile(actor))) then return nil, nil, "missing" end
    if kind == "igniter" then predicate = nil end
    local square = U().squareKey(actor)
    if square == nil or type(active.storages) ~= "table" then return nil, nil, "missing" end
    local revision = base.storageRevision and base.storageRevision() or 0
    if type(cursor) ~= "table" or cursor.base ~= active or cursor.kind ~= kind
        or cursor.square ~= square or cursor.revision ~= revision then
        cursor = { base = active, kind = kind, square = square, revision = revision, row = 1, offset = 0 }
    end
    local sources, items = HabitStock.sourceBudget, HabitStock.itemBudget
    while sources > 0 and items > 0 do
        local storage = active.storages[cursor.row]
        if not storage then return nil, nil, "missing" end
        sources = sources - 1
        local container = HabitStock.storageAccess(actor, base, storage)
        local list = container and U().call(container, "getItems") or nil
        local size = list and U().listSize(list) or 0
        while cursor.offset < size and items > 0 do
            local item = U().listGet(list, cursor.offset)
            cursor.offset, items = cursor.offset + 1, items - 1
            if HabitStock.canWithdraw(actor, storage, container, item, kind, predicate)
                and HabitStock.unreserved(base, storage, container, item) then
                if kind ~= "igniter" then
                    return { storage = storage, container = container, item = item, kind = kind }, nil, "ready"
                end
                -- Keep the first exact igniter across pages of this source.
                -- The second stays in the same shelf and is rechecked when taking the first.
                local first = cursor.igniter
                if not first or not HabitStock.canWithdraw(actor, storage, container, first, kind)
                    or not HabitStock.unreserved(base, storage, container, first) then
                    cursor.igniter = item
                elseif first ~= item and (U().itemType(first) ~= U().itemType(item)
                    or HabitStock.unreserved(base, storage, container, first, 2)) then
                    return { storage = storage, container = container, item = first, kind = kind, spare = item },
                        nil, "ready"
                end
            end
        end
        if cursor.offset >= size then cursor.row, cursor.offset, cursor.igniter = cursor.row + 1, 0, nil end
    end
    if not active.storages[cursor.row] then return nil, nil, "missing" end
    return nil, cursor, "searching"
end

function HabitStock.index(kit, actor, item)
    local kind, form = HabitStock.kind(item)
    if not kind or not HabitStock.usable(actor, item, kind) then return end
    if kind == "igniter" then
        kit.igniter = kit.igniter or item
    elseif form == "pack" then
        kit.pack = kit.pack or item
    elseif #kit.loose < HabitStock.looseLimit then
        kit.loose[#kit.loose + 1] = item
    end
end

function HabitStock.forAudit(actor, audit)
    if audit.habitKit ~= nil then return audit.habitKit or nil end
    local profile = HabitStock.profile(actor)
    if not profile or profile == "former" then
        audit.habitKit = false
        return nil
    end
    local kit = { actor = actor, loose = {} }
    for _, row in ipairs(audit.items) do HabitStock.index(kit, actor, row.item) end
    audit.habitKit = kit
    return kit
end

function HabitStock.retained(kit, item)
    if not kit then return false end
    if item == kit.igniter or item == kit.pack then return true end
    if kit.pack then return false end
    for _, cigarette in ipairs(kit.loose) do
        if item == cigarette then return true end
    end
    return false
end

function HabitStock.want(actor, audit, item, kind, form)
    local kit = HabitStock.forAudit(actor, audit)
    if not kit or not HabitStock.usable(actor, item, kind) then return false end
    if kind == "igniter" then return kit.igniter == nil end
    if kit.pack then return false end
    if form == "pack" then return #kit.loose == 0 end
    return #kit.loose < HabitStock.looseLimit
end

-- Weight an item adds to the actor's own load. A worn bag's weight
-- reduction applies to everything inside it, as in vanilla encumbrance.
local function carriedWeight(item, source, root)
    local weight = U().itemWeight(item)
    if source == nil or source == root then return weight end
    local holder = select(1, U().call(source, "getContainingItem"))
    local reduction = tonumber(holder and select(1, U().call(holder, "getWeightReduction")))
    if reduction and reduction > 0 and reduction <= 100 then
        weight = weight * (1 - reduction / 100)
    end
    return weight
end

function Logistics.audit(actor, preparedInventory)
    local role = Logistics.roleOf(actor)
    local profile = profiles[role] or profiles.generalist
    local counts, gearCounts, items = {}, {}, {}
    local cargoWeight = 0
    local root = U().inventory(actor)
    local scanBudget = { remaining = U().config("logisticsInventoryItemBudget") }
    if preparedInventory then
        counts, gearCounts, items, cargoWeight = preparedInventory.counts,
            preparedInventory.gearCounts, preparedInventory.items, preparedInventory.cargoWeight
    else walkContainer(root, scanBudget, function(item, source)
        local category = Logistics.itemCategory(item)
        counts[category] = (counts[category] or 0) + 1
        if workCargo(actor, item) then
            cargoWeight = cargoWeight + carriedWeight(item, source, root)
        else
            gearCounts[category] = (gearCounts[category] or 0) + 1
        end
        items[#items + 1] = { item = item, category = category, source = source }
        return true
    end)
    end
    local weight, capacity, ratio, inventory = U().inventoryLoad(actor)
    local soft, hard = loadRatios(role, actor)
    -- Playtest: a no-car harvest kept for pickup filled a companion to 76%,
    -- and overload handling then dropped his own food, spare axe, rags and
    -- ID cards to make room for cargo it may never drop. The harvest also
    -- inflated the food count, so his rations scored as the worst surplus.
    -- Shedding decisions therefore see only the actor's own gear; the real
    -- load still reports overload and limits what the actor will pick up.
    local gearRatio = capacity > 0
        and math.max(0, weight - cargoWeight) / capacity or 0
    -- capacity/ratio are the physical inventory scale: overload, dropping and
    -- loadout checks stay on it. The Strength limit only decides what a
    -- companion shelves at camp, where surplus goes into storage, never onto
    -- the ground.
    local _, carryCapacity = U().carryLoad(actor)
    local carryGearRatio = carryCapacity > 0
        and math.max(0, weight - cargoWeight) / carryCapacity or 0
    local farmWaterCan = role == "farmer" and ratio <= hard and SC.FarmWork
        and SC.FarmWork.carriedWaterContainer and SC.FarmWork.carriedWaterContainer(actor) or nil
    return {
        role = role, profile = profile, counts = counts, items = items,
        farmWaterCan = farmWaterCan,
        gearCounts = gearCounts, cargoWeight = cargoWeight, gearRatio = gearRatio,
        weight = weight, capacity = capacity, ratio = ratio,
        carryCapacity = carryCapacity, carryGearRatio = carryGearRatio,
        softRatio = soft, hardRatio = hard, inventory = inventory,
        allowOverload = overloadAllowed(actor),
        inventoryComplete = preparedInventory ~= nil or scanBudget.remaining > 0,
    }
end

local function dynamicTarget(audit, category, actor)
    local target = tonumber(audit.profile.target[category]) or 0
    if category == "valuables" then return 3 end
    if category == "food" then
        local hunger = U().characterStatValue(actor, "HUNGER", 0)
        if hunger >= 0.7 then target = target + 1 end
    elseif category == "water" then
        local thirst = U().characterStatValue(actor, "THIRST", 0)
        if thirst >= 0.6 then target = target + 1 end
    end
    return target
end

local function wearableLocation(item)
    local utility = U()
    local location, locationOk = utility.call(item, "getBodyLocation")
    local text = locationOk and lower(location) or ""
    if locationOk and location ~= nil and location ~= false and text ~= ""
        and text ~= "none" and text ~= "null" and text ~= "false" then return location end
    location, locationOk = utility.call(item, "canBeEquipped")
    text = locationOk and lower(location) or ""
    if locationOk and location ~= nil and location ~= false and text ~= ""
        and text ~= "none" and text ~= "null" and text ~= "false" then return location end
    return nil
end

local function wornAt(actor, location)
    if not actor or location == nil then return nil end
    local worn, wornOk = U().call(actor, "getWornItem", location)
    return wornOk and worn or nil
end

local function isWorn(actor, item, location)
    if wornAt(actor, location or wearableLocation(item)) == item then return true end
    local equipped, equippedOk = U().call(actor, "isEquippedClothing", item)
    return equippedOk and equipped == true
end

local function replacementItems(actor, location)
    local utility = U()
    local result, seen = {}, setmetatable({}, { __mode = "k" })
    local wornItems, wornOk = utility.call(actor, "getWornItems")
    local size, sizeOk, group, groupOk = nil, false, nil, false
    if wornOk then
        size, sizeOk = utility.call(wornItems, "size")
        group, groupOk = utility.call(wornItems, "getBodyLocationGroup")
    end
    if sizeOk and tonumber(size) then
        for index = 0, math.min(tonumber(size) - 1, 63) do
            local worn, entryOk = utility.call(wornItems, "get", index)
            if entryOk and worn then
                local item, itemOk = utility.call(worn, "getItem")
                local wornLocation, locationOk = utility.call(worn, "getLocation")
                local replaces = locationOk and wornLocation == location
                if not replaces and groupOk and group and locationOk then
                    local exclusive, exclusiveOk = utility.call(
                        group, "isExclusive", location, wornLocation)
                    replaces = exclusiveOk and exclusive == true
                end
                if replaces and itemOk and item and not seen[item] then
                    seen[item] = true
                    result[#result + 1] = item
                end
            end
        end
    end
    local exact = wornAt(actor, location)
    if exact and not seen[exact] then result[#result + 1] = exact end
    return result
end

function Preparation.manualWearProtected(actor, replacements)
    local id = U().idOf(actor)
    for _, item in ipairs(replacements) do
        local data = U().modData(item)
        if data and data.SC_ManualWearFor == id
            and select(1, U().call(item, "isBroken")) ~= true then return true end
    end
    return false
end

local oppositePadSlots = {
    ["base:elbow_left"] = "base:elbow_right", ["base:elbow_right"] = "base:elbow_left",
    ["base:knee_left"] = "base:knee_right", ["base:knee_right"] = "base:knee_left",
}

local function sparePadFit(actor, item, location)
    local opposite = oppositePadSlots[lower(location)]
    if not opposite or not wornAt(actor, location)
        or type(copyClothingItem) ~= "function" or type(instanceItem) ~= "function"
        or type(moduleDotType) ~= "function" or type(getScriptManager) ~= "function" then
        return nil
    end
    local utility = U()
    if select(1, utility.call(actor, "isHandItem", item)) == true then return nil end
    local extras = select(1, utility.call(item, "getClothingItemExtra"))
    local size = select(1, utility.call(extras, "size"))
    if size ~= 1 then return nil end
    local extra = select(1, utility.call(extras, "get", 0))
    if type(extra) ~= "string" then return nil end
    local module = select(1, utility.call(item, "getModule"))
    local extraType = moduleDotType(module, extra)
    local script = select(1, utility.call(getScriptManager(), "FindItem", extraType))
    local extraLocation = select(1, utility.call(script, "getBodyLocation"))
    if lower(extraLocation) == opposite and #replacementItems(actor, extraLocation) == 0 then
        return extraType, extraLocation
    end
    return nil
end

local function conditionRatio(item)
    local condition, conditionOk = U().call(item, "getCondition")
    local maximum, maxOk = U().call(item, "getConditionMax")
    if conditionOk and maxOk and tonumber(maximum) and tonumber(maximum) > 0 then
        return U().clamp((tonumber(condition) or 0) / tonumber(maximum), 0, 1)
    end
    return 1
end

local function numericMethod(item, methodName, fallback)
    local value, ok = U().call(item, methodName)
    return ok and tonumber(value) or fallback or 0
end

local function cosmeticWearable(item)
    local location = lower(wearableLocation(item))
    local itemType = lower(U().itemType(item))
    -- `wound` is the slot a zombie's visible injuries are worn in. They are
    -- hidden script items, so notRealGear() already refuses them before
    -- canTake reaches here; this keeps clothingScore consistent for any other
    -- path that consults the cosmetic test directly.
    local cosmeticLocation = location == "wound"
        or location == "leftwrist" or location == "rightwrist"
        or string.find(location, "wristwatch", 1, true) ~= nil
        or string.find(location, "necklace", 1, true) ~= nil
        or string.find(location, "earring", 1, true) ~= nil
        or string.find(location, "ring", 1, true) ~= nil
        or string.find(location, "bellybutton", 1, true) ~= nil
        or location == "nose" or location == "makeup"
    local cosmeticType = typeContains(itemType, {
        "wristwatch", "digitalred", "digitalblack", "bracelet", "necklace",
        "earring", "nosering", "nosepiercing", "bellybutton", "ring_",
        "brief", "underpants", "underwear", "bikini",
    })
    return cosmeticLocation or cosmeticType
end

function Logistics.clothingScore(item)
    if Logistics.manualOnlyFilterMask(item) then return -math.huge end
    if not item or not isClothingItem(item) or not wearableLocation(item)
        or cosmeticWearable(item) then
        return -math.huge
    end
    local broken, brokenOk = U().call(item, "isBroken")
    if brokenOk and broken then return -math.huge end
    local bite = numericMethod(item, "getBiteDefense", 0)
    local scratch = numericMethod(item, "getScratchDefense", 0)
    local bullet = numericMethod(item, "getBulletDefense", 0)
    local insulation = numericMethod(item, "getInsulation", 0)
    local wind = numericMethod(item, "getWindresistance", 0)
    local blood = numericMethod(item, "getBloodLevel", 0)
    local dirt = numericMethod(item, "getDirtiness", 0)
    local combat = numericMethod(item, "getCombatSpeedModifier", 1)
    local run = numericMethod(item, "getRunSpeedModifier", 1)
    return conditionRatio(item) * 24 + bite * 0.52 + scratch * 0.34 + bullet * 0.14
        + insulation * 3 + wind * 2 + (combat - 1) * 18 + (run - 1) * 14
        - blood * 0.07 - dirt * 0.04 - U().itemWeight(item) * 0.6
end

function Logistics.clothingUpgrade(actor, item)
    if Logistics.manualOnlyFilterMask(item) then return false, 0, nil, wearableLocation(item) end
    local location = wearableLocation(item)
    if not location or not isClothingItem(item) then
        return false, 0, nil, nil
    end
    local replacements = replacementItems(actor, location)
    local current = replacements[1]
    if isWorn(actor, item, location) then return false, 0, current, location end
    local minimum = U().config("logisticsClothingUpgradeMinimum")
    local candidateScore
    -- Fit a loose spare to the uncovered limb before considering replacement.
    if current then
        local extraType, extraLocation = sparePadFit(actor, item, location)
        if extraType then
            candidateScore = Logistics.clothingScore(item)
            if candidateScore >= minimum then
                return true, candidateScore, nil, extraLocation, extraType
            end
        end
    end
    -- A player explicitly dressed this companion. Routine loadout decisions
    -- must not immediately undo that choice while the garment is still worn.
    if Preparation.manualWearProtected(actor, replacements) then
        return false, 0, current, location
    end
    candidateScore = candidateScore or Logistics.clothingScore(item)
    if candidateScore == -math.huge then return false, 0, current, location end
    local currentScore = 0
    for _, replaced in ipairs(replacements) do
        local score = Logistics.clothingScore(replaced)
        -- Never replace a non-clothing wearable through a clothing decision;
        -- its utility is not comparable to garment protection.
        if score == -math.huge then return false, 0, current, location end
        currentScore = currentScore + score
    end
    local difference = candidateScore - currentScore
    return difference >= minimum, difference, current, location
end

local function bagScore(item)
    if SC.MedicKit.isKit(item) then return nil end
    local nested, nestedOk = nestedInventory(item)
    local location = nestedOk and nested and wearableLocation(item) or nil
    if not location then return nil, nil, nil end
    local capacity = numericMethod(item, "getCapacity", 0)
    if capacity <= 0 then capacity = numericMethod(nested, "getCapacity", 0) end
    local reduction = U().clamp(numericMethod(item, "getWeightReduction", 0), 0, 100)
    return capacity * reduction / 100 - U().itemWeight(item) * 0.35,
        location, nested
end

function Logistics.bagUpgrade(actor, item)
    local score, location = bagScore(item)
    if not score or not location or isWorn(actor, item, location) then
        return false, 0, nil, location
    end
    local replacements = replacementItems(actor, location)
    local current = replacements[1]
    if Preparation.manualWearProtected(actor, replacements) then
        return false, 0, current, location
    end
    local currentScore = 0
    for _, replaced in ipairs(replacements) do
        local replacedScore = select(1, bagScore(replaced))
        -- Likewise, never let a bag decision silently remove armor or another
        -- wearable whose value cannot be represented as bag capacity.
        if replacedScore == nil then return false, 0, current, location end
        currentScore = currentScore + (tonumber(replacedScore) or 0)
    end
    local difference = score - currentScore
    return difference >= (U().config("logisticsBagUpgradeMinimum")),
        difference, current, location
end

local function selectBagUpgrade(actor, audit)
    local best
    for _, record in ipairs(audit.items) do
        local score, location, nested = bagScore(record.item)
        if score and not isWorn(actor, record.item, location) then
            local accepted, difference = Logistics.bagUpgrade(actor, record.item)
            if accepted and (not best or difference > best.difference) then
                best = { item = record.item, source = record.source, location = location,
                    inventory = nested, score = score, difference = difference }
            end
        end
    end
    return best
end

--[[
Some script items are not gear at all. A zombie's visible injuries are
implemented as clothing worn in the `wound` body location -- weightless,
WorldRender = false, and marked `hidden = true` -- so a corpse "contains" items
like Wound_Abdomen_Bite_Male. A companion looted one and announced that they
had found a wound.

The cosmetic filter below is a hand-maintained list of slot names and type
substrings, and `wound` was not on it. Rather than add one more name, ask the
engine: Item.isHidden() marks anything not meant for a player's inventory, and
Item.isCosmetic() is the game's own notion of jewellery and similar. Both are
checked for every category, because a hidden item is never worth carrying
whatever bucket it is sorted into.
]]
local function notRealGear(item)
    local script = select(1, U().call(item, "getScriptItem"))
    if script == nil then return false end
    local hidden, hiddenOk = U().call(script, "isHidden")
    if hiddenOk and hidden == true then return true end
    local cosmetic, cosmeticOk = U().call(script, "isCosmetic")
    if cosmeticOk and cosmetic == true then return true end
    return false
end

-- A camp supply request includes stock beyond this carrier's own loadout.
-- Keep the broad request limited to the expedition's real supply categories;
-- miscellaneous objects, valuables and rubbish gain no new loot permission.
local usefulSupplyCategories = Supply.useful
local function requestedSupplyMatches(requestedCategory, category)
    return requestedCategory ~= nil and (requestedCategory == category
        or (requestedCategory == "useful" or requestedCategory == "pack_useful")
            and usefulSupplyCategories[category] == true)
end

-- Admission also supplies its upgrade difference or stock target to callers
-- scoring the same item against this audit.
-- How many of the carried things are closed tins. The count is kept until something is added.
local function closedTins(audit)
    local items = audit.items or {}
    if audit.closedTinsOf ~= #items then
        local count = 0
        for _, record in ipairs(items) do
            if record.category == "food" and SC.Needs.isClosedTin(record.item) then count = count + 1 end
        end
        audit.closedTins, audit.closedTinsOf = count, #items
    end
    return audit.closedTins
end

function Logistics.canTake(actor, item, category, audit, requestedCategory, sourceStorage)
    if not actor or not item then return false, "invalid_loot" end
    if Custody.noteProtected(item) then return false, "item_owner_unavailable" end
    if Logistics.manualOnlyFilterMask(item) then return false, "manual_only_filter_mask" end
    if notRealGear(item) then return false, "not_real_gear" end
    local added = addedSupplyCategories[requestedCategory]
    if added and not Supply.matchesAdded(requestedCategory, item) then
        return false, "supply_not_requested"
    end
    audit = audit or Logistics.audit(actor)
    category = category or Logistics.itemCategory(item)
    -- A loose watch may be sorted into Valuables at base, but a cosmetic
    -- wearable is still not a reason to stop scavenging and loot a corpse.
    if category == "valuables" and cosmeticWearable(item) then
        return false, "cosmetic_wearable"
    end
    if category == "clothing" then
        if cosmeticWearable(item) then return false, "cosmetic_wearable" end
        local upgrade, difference = Logistics.clothingUpgrade(actor, item)
        if upgrade then
            if audit.capacity > 0 and audit.weight + U().itemWeight(item)
                > audit.capacity * audit.hardRatio then return false, "loadout_too_heavy" end
            return true, "clothing_upgrade", difference
        end
    end
    if category == "container" then
        local upgrade, difference = Logistics.bagUpgrade(actor, item)
        if upgrade then
            if audit.capacity > 0 and audit.weight + U().itemWeight(item)
                > audit.capacity * audit.hardRatio then return false, "loadout_too_heavy" end
            return true, "bag_upgrade", difference
        end
    end
    local target = dynamicTarget(audit, category, actor)
    -- Without a tin opener nobody gets full from tins, so they don't take the place of a meal.
    local tins = category == "food" and SC.Needs and SC.Needs.isClosedTin
        and not SC.Needs.isClosedTin(item) and closedTins(audit) or 0
    if target > 0 then target = target + tins end
    local needsWeapon = false
    if category == "weapon" and SC.Combat and SC.Combat.weaponOperational and SC.Combat.weaponAvailability
        and not added and (requestedCategory == "pack_useful"
            or not requestedSupplyMatches(requestedCategory, category)) then
        if not SC.Combat.weaponOperational(actor, item) then return false, "weapon_unusable" end
        local _, usable = SC.Combat.weaponAvailability(actor)
        needsWeapon = target > 0 and usable == 0
    end
    -- Marked camp stock is already home. Replenish the personal loadout,
    -- without taking extras that surplus handling would immediately shelve.
    -- Keep real equipment upgrades, unusable-weapon replacement and explicit
    -- supply requests on their existing checked paths.
    if sourceStorage and requestedCategory==nil and not needsWeapon then
        local carriedTarget=tonumber(audit.profile.target[category]) or 0
        if (audit.counts[category] or 0)>=carriedTarget+tins then
            return false,"camp_stock_already_stored"
        end
    end
    if not needsWeapon and (target <= 0 or (audit.counts[category] or 0) >= target) then
        -- A finite expedition request can exceed this survivor's personal
        -- loadout target. The request never overrides the real carry limit.
        if added or requestedSupplyMatches(requestedCategory, category) then
            if audit.capacity > 0 and audit.weight + U().itemWeight(item)
                > audit.capacity * audit.hardRatio then
                return false, "loadout_too_heavy"
            end
            return true, "expedition_supply", nil, target
        end
        -- The base always has a use for more nails, planks, thread and tape,
        -- so crafting stock is not capped by a per-role target the way a third
        -- axe is. Weight caps it instead, and at the soft ratio rather than the
        -- hard one, so there is still room for the food, water and dressings a
        -- survivor picks up on the way home.
        if category ~= "crafting" and category ~= "construction" then
            return false, "loadout_satisfied"
        end
        local ceiling = tonumber(audit.softRatio) or audit.hardRatio
        if audit.capacity > 0 and ceiling ~= nil
            and audit.weight + U().itemWeight(item) > audit.capacity * ceiling then
            return false, "loadout_satisfied"
        end
        return true, "base_supply", nil, target
    end
    if audit.capacity > 0 then
        local projected = audit.weight + U().itemWeight(item)
        if projected > audit.capacity * audit.hardRatio then
            return false, "loadout_too_heavy"
        end
    end
    return true, "loadout_needed", nil, target
end

-- Need-driven scavenging priority.
--
-- Scoring used to be one flat formula -- a base, a stock deficit and a small
-- role weight -- so a survivor with no weapon at all could rate a TV dinner
-- above a machete sitting in the same room. The ladder below makes urgency
-- dominate: a higher tier always outranks a lower one, and the old formula
-- only decides order *within* a tier.
--
-- The order is the player's: a weapon first (and emphatically so while
-- unarmed), then a spare, then something to stop bleeding, then food and
-- water, then clothing and armour, then everything else. Each tier is
-- conditional on the survivor's actual state, so a bleeding companion does not
-- step over bandages to collect a second axe, and a well-fed one does not
-- hoard food.
local TIER = {
    desperate = 900,   -- no usable weapon, or bleeding with nothing to dress it
    urgent = 700,      -- starving, dying of thirst, wounded and untreated
    important = 500,   -- a spare weapon, ammunition for a carried firearm
    useful = 300,      -- ordinary restocking below target
    marginal = 120,    -- an upgrade worth taking if it is on the way
    ignore = 0,        -- nothing this survivor needs
}
-- Published so a harness can name a tier rather than pin its number.
Logistics.TIER = TIER

local function statValue(actor, name)
    local value = U().characterStatValue(actor, name, 0)
    return tonumber(value) or 0
end

-- Does the survivor have something they could actually swing right now? Reuses
-- the combat layer's own answer so "armed" means the same thing to the
-- scavenger as it does to the fighter -- a broken axe and a diarist's pen
-- count for neither.
local function armedState(actor)
    if SC.Combat == nil or type(SC.Combat.weaponAvailability) ~= "function" then
        return nil, nil
    end
    local carried, usable = SC.Combat.weaponAvailability(actor)
    carried, usable = tonumber(carried), tonumber(usable)
    if carried == nil or carried < 0 then return nil, nil end
    return carried, usable
end

local function untreatedInjury(actor)
    if SC.Medical == nil or type(SC.Medical.assess) ~= "function" then return false, false end
    local ok, assessment = pcall(SC.Medical.assessCached or SC.Medical.assess, actor)
    if not ok or type(assessment) ~= "table" then return false, false end
    -- Field names are Medical.assess's own: bleedingCount counts parts that
    -- are bleeding and NOT already bandaged, so it is exactly "needs a bandage
    -- right now"; openWounds counts dressing that is missing but not urgent.
    local bleeding = assessment.needsBandage == true
        or (tonumber(assessment.bleedingCount) or 0) > 0
    local wounded = bleeding
        or (tonumber(assessment.openWounds) or 0) > 0
        or (tonumber(assessment.dirtyBandages) or 0) > 0
    return bleeding, wounded
end

-- The urgency tier for one category, given what this survivor is short of.
function Logistics.needTier(actor, category, audit, hasStock)
    audit = audit or Logistics.audit(actor)
    if category == "weapon" then
        local carried, usable = armedState(actor)
        if usable ~= nil and usable <= 0 then return TIER.desperate end
        if usable ~= nil and usable == 1 then return TIER.important end
        if carried == nil then return TIER.important end
        return hasStock and TIER.marginal or TIER.useful
    end
    if category == "medicine" then
        local bleeding, wounded = untreatedInjury(actor)
        local stocked = (audit.counts.medicine or 0) > 0
        if bleeding and not stocked then return TIER.desperate end
        if wounded then return TIER.urgent end
        return hasStock and TIER.marginal or TIER.useful
    end
    if category == "food" then
        local hunger = statValue(actor, "HUNGER")
        if hunger >= 0.7 then return TIER.urgent end
        if hunger >= 0.35 then return TIER.useful end
        return hasStock and TIER.ignore or TIER.marginal
    end
    if category == "water" then
        local thirst = statValue(actor, "THIRST")
        if thirst >= 0.7 then return TIER.urgent end
        if thirst >= 0.35 then return TIER.useful end
        return hasStock and TIER.ignore or TIER.marginal
    end
    if category == "ammunition" then
        -- Ammunition is only urgent to somebody holding a firearm.
        local carried = select(1, armedState(actor))
        return carried ~= nil and carried > 0 and TIER.important or TIER.marginal
    end
    if category == "clothing" then return TIER.marginal end
    return hasStock and TIER.ignore or TIER.marginal
end

local function scoreAdmittedLoot(actor, item, category, audit, requestedCategory, reason, difference, target)
    target = math.max(1, target or dynamicTarget(audit, category, actor))
    local held = audit.counts[category] or 0
    local deficit = math.max(0, target - held) / target
    -- The tier decides the order; the old formula only ranks within it, so a
    -- deficit, a role preference and item condition still choose between two
    -- equally urgent finds.
    local tier = Logistics.needTier(actor, category, audit, held >= target)
    local score = tier + 22 + deficit * 64
        + ((roleWeights[audit.role] or {})[category] or 0)
    if addedSupplyCategories[requestedCategory] or requestedSupplyMatches(requestedCategory, category) then
        score = math.max(score, TIER.useful + 20)
    end
    -- Crafting material is always worth the space it takes. The base can
    -- always use nails, planks, thread and tape, and a companion that walks
    -- past them because nobody is short of anything today is how a workshop
    -- ends up empty.
    --
    -- Surplus, though -- stock past this survivor's own target -- is the last
    -- thing worth carrying, not one of the first. The floor was set at
    -- TIER.useful + 14, which is 314, against 211 for food and 212 for water
    -- when a companion is carrying no provisions at all: an interrupted trip
    -- came home with spare planks and nothing to eat. It belongs just above
    -- "nothing needed" and below every real restocking.
    if category == "crafting" or category == "construction" then
        score = math.max(score, TIER.marginal + 10)
    end
    if reason == "clothing_upgrade" then
        score = TIER.marginal + 72 + math.min(48, math.max(0, difference or 0))
    elseif reason == "bag_upgrade" then
        -- A better bag raises everything else this survivor can carry, so it
        -- outranks ordinary restocking without displacing a real emergency.
        score = TIER.useful + 78 + math.min(42, math.max(0, difference or 0) * 3)
    end
    local condition, conditionOk = U().call(item, "getCondition")
    local maximum, maxOk = U().call(item, "getConditionMax")
    if conditionOk and maxOk and tonumber(maximum) and maximum > 0 then
        score = score * math.max(0.15, tonumber(condition) / maximum)
    end
    if category == "food" then
        local rotten, rottenOk = U().call(item, "isRotten")
        if rottenOk and rotten then return 0, category end
    elseif category == "water" then
        local fluid=U().call(item,"getFluidContainer")
        local amount=tonumber((U().call(fluid,"getAmount")))
        local capacity=tonumber((U().call(fluid,"getCapacity")))
        if amount and capacity and capacity>0 then
            score=score*math.max(.2,math.min(1,amount/capacity))
        else
            local used,okay=U().call(item,"getUsedDelta")
            if okay and type(used)=="number" then score=score*math.max(.2,used) end
        end
        local weight=SC.Needs and SC.Needs.drinkingContainerWeight
            and SC.Needs.drinkingContainerWeight(item) or U().itemWeight(item)
        score=score+12/(1+weight)
    end
    return score, category
end

local function scoreLootCategory(actor, item, category, audit, requestedCategory, storage)
    local accepted, reason, difference, target = Logistics.canTake(
        actor, item, category, audit, requestedCategory, storage)
    if not accepted then return 0, category end
    return scoreAdmittedLoot(actor, item, category, audit, requestedCategory, reason, difference, target)
end

function Logistics.itemNeedScore(actor, item, commands, audit, sourceStorage)
    audit = audit or Logistics.audit(actor)
    local category = Logistics.itemCategory(item)
    local requestedCategory = type(commands) == "table"
        and commands.scavengeRequestedCategory or nil
    return scoreLootCategory(actor, item, category, audit, requestedCategory, sourceStorage)
end

local function manualEquipHeld(actor, data)
    if type(data) ~= "table" or data.SC_ManualEquipFor == nil then return false end
    local owner = tostring(data.SC_ManualEquipFor) == tostring(U().idOf(actor)) and actor
        or U().resolveActor and U().resolveActor(tostring(data.SC_ManualEquipFor))
    if not owner then return true end
    local ownerData = select(1, U().call(owner, "getModData"))
    return type(ownerData) ~= "table" or (tonumber(data.SC_ManualEquipSerial) or 0)
        == (tonumber(ownerData.SC_ManualWeaponSerial) or 0)
end

local function bookLoanHeld(item, _, ctx)
    local category = select(1, U().call(item, "getCategory"))
    local fullType = U().itemType(item)
    if tostring(category) == "Literature" or string.find(string.lower(fullType), "book", 1, true) then
        local data = readCustodyData(item)
        local loan = data and data.SC_BookLoan or nil
        if type(loan) == "table" and loan.finished ~= true
            and loan.actorId == U().idOf(ctx.actor) then return true end
    end
end

function Logistics.tripGearProtected(actor, item)
    local data = readCustodyData(item)
    return manualWearCustody(item, data) or manualEquipHeld(actor, data)
        or bookLoanHeld(item, nil, { actor = actor })
end

Custody.define("logistics-protected", {
    { steps = {
        { check = function(item, _, ctx)
            return workCargo(ctx.actor, item, ctx.keptHarvestDeposit, ctx.baseReturnDeposit)
        end },
    } },
    { read = readCustodyData, steps = {
        "manual-wear",
        { name = "manual-equip", fallback = function(_, data, ctx)
            return manualEquipHeld(ctx.actor, data)
        end },
        { check = function(item)
            -- Keep the invocation flag out of tonumber, where it would be a base.
            local keyId = U().call(item, "getKeyId")
            keyId = tonumber(keyId)
            if keyId ~= nil and keyId ~= -1 then return true end
            return select(1, U().call(item, "isKeyRing")) == true
        end },
        { name = "book-loan", fallback = bookLoanHeld },
        { check = function(item, _, ctx)
            if SC.PersonalItems and SC.PersonalItems.isProtected
                and SC.PersonalItems.isProtected(item, ctx.actor,
                    ctx.baseReturnDeposit and "base_return_deposit"
                        or ctx.keptHarvestDeposit and "kept_harvest_deposit" or "loadout") then
                return true
            end
            local favorite, favoriteOk = U().call(item, "isFavorite")
            if favoriteOk and favorite == true then return true end
            local primary, primaryOk = U().call(ctx.actor, "getPrimaryHandItem")
            if primaryOk and primary == item then return true end
            local secondary, secondaryOk = U().call(ctx.actor, "getSecondaryHandItem")
            if secondaryOk and secondary == item then return true end
            local worn, wornOk = U().call(ctx.actor, "isEquippedClothing", item)
            if wornOk and worn == true then return true end
            local nested, nestedOk = nestedInventory(item)
            if nestedOk and nested and #U().inventoryItems(nested, 1) > 0 then return true end
        end },
    } },
})

-- A carrier may deposit its kept harvest, but never drops it as surplus.
local function isProtected(actor, item, keptHarvestDeposit, baseReturnDeposit)
    local kit = SC.MedicKit
    if kit and type(kit.retained) == "function" then
        if kit.retained(actor, item) then return true end
    else
        local data = U().modData(item)
        if data and type(data.LF_MedicKitLoan) == "table" then return true end
    end
    if not actor or not item then return true end
    return Custody.check("logistics-protected", item, actor,
        nil, nil, nil, keptHarvestDeposit, baseReturnDeposit)
end

Logistics._isProtected = isProtected

function Preparation.manualItem(actor, data)
    return manualWearCustody(nil, data) or manualEquipHeld(actor, data)
end

function Preparation.removableMask(actor, item)
    local actorData = select(1, U().call(actor, "getModData"))
    if type(actorData) ~= "table" or actorData.SC_Recruited ~= true
        or not Logistics.manualOnlyFilterMask(item) or not isWorn(actor, item) then return false end
    local itemData = select(1, U().call(item, "getModData"))
    if type(itemData) == "table" and itemData.SC_ManualWearFor ~= nil then return false end
    -- Removing an automatic wearable never transfers, disposes of, or changes
    -- the item. Favourite, personal and receipt ownership remains intact.
    return true
end

function Preparation.maskRemoval(actor, audit)
    for _, record in ipairs(audit.items) do
        if Preparation.removableMask(actor, record.item) then return record end
    end
end

-- Playtest: a companion looted kneepads and never put them on, and nothing in
-- the log said why. A clothing upgrade can be refused for several unrelated
-- reasons -- not classified as clothing at all, no wearable body location, a
-- cosmetic or broken garment, a non-comparable wearable already in the slot, or
-- simply too small an improvement -- and they were indistinguishable from
-- outside. Report the decision so the next one is answerable.
local function reportClothingDecision(report, actor, item, outcome, detail)
    pcall(report, "logistics-clothing", U().idOf(actor),
        "item=" .. tostring(U().itemType(item))
        .. " outcome=" .. tostring(outcome) .. " " .. tostring(detail or ""))
end

local function selectOwnedClothingUpgrade(actor, audit)
    local best
    local report = type(SC.Diagnostics) == "table" and SC.Diagnostics.report
    local trace = type(report) == "function" and U().config("logisticsClothingTrace") == true
    for _, record in ipairs(audit.items) do
        -- Favourite is a disposal guard, not a veto against wearing a gift.
        -- Personal keepsakes remain outside autonomous loadout choices.
        local personal = SC.PersonalItems and SC.PersonalItems.isProtected
            and SC.PersonalItems.isProtected(record.item, actor, "equip")
        if record.category == "clothing" and not personal
            and not isWorn(actor, record.item) then
            local accepted, difference, current, location, extraType =
                Logistics.clothingUpgrade(actor, record.item)
            if accepted and (not best or difference > best.difference
                or (difference == best.difference and best.extraType and not extraType)) then
                best = { item = record.item, source = record.source, current = current,
                    location = location, difference = difference, extraType = extraType }
            elseif trace and not accepted then
                reportClothingDecision(report, actor, record.item, "refused",
                    "location=" .. tostring(location)
                    .. " score=" .. tostring(Logistics.clothingScore(record.item))
                    .. " difference=" .. tostring(difference)
                    .. " current=" .. tostring(current and U().itemType(current) or "none"))
            end
        elseif trace and record.category ~= "clothing" and isClothingItem(record.item) then
            -- A wearable that the category pass did not call clothing: this is
            -- the shape the kneepad report would take if classification is the
            -- problem rather than the score.
            reportClothingDecision(report, actor, record.item, "not_categorised_clothing",
                "category=" .. tostring(record.category))
        end
    end
    return best
end

function Preparation.bagEquipped(actor, item, allowHeld)
    return isWorn(actor, item) or allowHeld == true
        and (select(1, U().call(actor, "isHandItem", item)) == true
            or select(1, U().call(actor, "getPrimaryHandItem")) == item
            or select(1, U().call(actor, "getSecondaryHandItem")) == item)
end

local function selectPackMove(actor, audit, options)
    local best
    -- Only loose items in the main inventory are packed. An item already in
    -- one worn bag is never moved into another: with two worn bags (a duffel
    -- and a fanny pack) that ping-ponged the same items back and forth
    -- forever, each move succeeding and replaying the Loot pose.
    local root = U().inventory(actor)
    for _, bagRecord in ipairs(audit.items) do
        local bagValue, location, bagInventory = bagScore(bagRecord.item)
        local reduction = tonumber((select(1, U().call(bagRecord.item, "getWeightReduction")))) or 0
        if bagValue and bagRecord.source == root and reduction > 0
            and Preparation.bagEquipped(actor, bagRecord.item,
                options == nil or options.allowHeldBag == true) then
            for _, record in ipairs(audit.items) do
                local nested, nestedOk = nestedInventory(record.item)
                local clothingUpgrade = record.category == "clothing"
                    and select(1, Logistics.clothingUpgrade(actor, record.item)) == true
                local bagUpgrade = record.category == "container"
                    and select(1, Logistics.bagUpgrade(actor, record.item)) == true
                if record.item ~= bagRecord.item and record.source ~= bagInventory
                    and record.source == root
                    and record.item ~= audit.farmWaterCan
                    and not (options and options.tools and options.tools[record.item])
                    and not (nestedOk and nested) and not isProtected(actor, record.item)
                    -- Keep weapons in the root inventory. Combat/equip actions
                    -- need immediate ownership of newly gifted fallback weapons;
                    -- packing a BreadKnife into the worn bag both hid it from the
                    -- native handoff and caused a pointless unpack/equip cycle.
                    and record.category ~= "weapon"
                    and not clothingUpgrade and not bagUpgrade
                    and U().inventoryContains(record.source, record.item)
                    and U().containerHasRoom(bagInventory, actor, record.item) == true
                    and (not options or Preparation.free(bagInventory, actor)
                        >= U().itemWeight(record.item) + (options.rawReserve or 0)) then
                    local weight = U().itemWeight(record.item)
                    local priority = weight * 8
                        + ((roleWeights[audit.role] or {})[record.category] or 0)
                        + math.max(0, bagValue)
                    if weight >= 0.1 and (not best or priority > best.priority) then
                        best = { item = record.item, source = record.source,
                            destination = bagInventory, bag = bagRecord.item,
                            category = record.category, priority = priority }
                    end
                end
            end
        end
    end
    return best
end

local function refreshWearables(actor, root)
    local utility = U()
    utility.call(actor, "resetModelNextFrame")
    if type(triggerEvent) == "function" then
        pcall(triggerEvent, "OnClothingUpdated", actor)
    end
    utility.call(root, "setDirty", true)
    utility.call(root, "setDrawDirty", true)
    if type(ISInventoryPage) == "table" then ISInventoryPage.renderDirty = true end
    if SC.InventoryIndex and type(SC.InventoryIndex.touch) == "function" then
        SC.InventoryIndex.touch(actor)
    end
end

local function commitSparePad(actor, record, transaction, root)
    local utility = U()
    local item, source = record.item, record.source
    local accepted, _, _, location, extraType = Logistics.clothingUpgrade(actor, item)
    if not accepted or extraType ~= record.extraType or location ~= record.location
        or utility.containerContainsIdentity(source, item) ~= true
        or (SC.PersonalItems and SC.PersonalItems.isProtected
            and SC.PersonalItems.isProtected(item, actor, "equip")) then
        return false, "spare_pad_fit_changed"
    end
    local made, fitted = pcall(instanceItem, extraType)
    if not made or not fitted or wearableLocation(fitted) ~= location then
        return false, "spare_pad_variant_unavailable"
    end
    local copied = pcall(function()
        copyClothingItem(item, fitted)
        if item:isCustomName() then
            fitted:setName(item:getName())
            fitted:setCustomName(true)
        end
    end)
    if not copied then return false, "spare_pad_copy_failed" end

    -- Keep the original in its own container until the stock wear effect has
    -- retained the fitted version in the exact opposite slot.
    utility.call(root, "AddItem", fitted)
    local visual = SC.NativeVisualActions
    local committed, equipped
    if utility.containerContainsIdentity(root, fitted) == true and visual and visual.commitClothingVisual then
        committed, equipped = pcall(visual.commitClothingVisual, actor,
            transaction.visualToken, item, false, fitted)
    end
    if committed and equipped and wornAt(actor, location) == fitted then
        utility.call(source, "Remove", item)
        if utility.containerContainsIdentity(source, item) == false then
            utility.call(source, "setDirty", true)
            utility.call(source, "setDrawDirty", true)
            refreshWearables(actor, root)
            return true, "wearable_equipped"
        end
    end
    if wornAt(actor, location) == fitted then utility.call(actor, "removeWornItem", fitted, false) end
    utility.call(root, "Remove", fitted)
    refreshWearables(actor, root)
    return false, "spare_pad_equip_failed"
end

local function commitWearable(actor, record, transaction)
    local utility = U()
    local root = utility.inventory(actor)
    if record.extraType then return commitSparePad(actor, record, transaction, root) end
    local source = record.source
    local replacements = replacementItems(actor, record.location)
    -- The player may have used Wear on while the autonomous pose was running.
    if transaction and Preparation.manualWearProtected(actor, replacements) then
        return false, "manual_wear_protected"
    end
    local previous = {}
    for _, item in ipairs(replacements) do
        previous[#previous + 1] = { item = item, location = wearableLocation(item) }
    end
    local function restorePrevious()
        local restored = true
        for _, worn in ipairs(previous) do
            if worn.location == nil then
                restored = false
            elseif not isWorn(actor, worn.item, worn.location) then
                local resolved, resolvedOk = utility.call(worn.item, "getBodyLocation")
                if not resolvedOk or resolved == nil then
                    resolved, resolvedOk = utility.call(worn.item, "canBeEquipped")
                end
                local wornLocation = (resolvedOk and resolved ~= nil) and resolved
                    or worn.location
                local restoreResult, restoreOk = utility.call(
                    actor, "setWornItem", wornLocation, worn.item)
                if not restoreOk or restoreResult == false
                    or not isWorn(actor, worn.item, worn.location) then
                    restored = false
                end
            end
        end
        return restored
    end
    if source ~= root then
        if select(1, utility.transferItemVerified(source, root, record.item)) ~= true then
            return false, "wearable_root_transfer_failed"
        end
    end
    for _, worn in ipairs(previous) do
        local _, removed = utility.call(actor, "removeWornItem", worn.item, false)
        if not removed or isWorn(actor, worn.item, worn.location) then
            restorePrevious()
            if source and source ~= root then utility.transferItem(root, source, record.item) end
            utility.call(actor, "resetModelNextFrame")
            return false, "wearable_replacement_remove_failed"
        end
    end
    -- setWornItem needs the ItemBodyLocation object; resolve it from the item.
    -- Clothing exposes getBodyLocation(); bags and equippable containers use
    -- canBeEquipped() instead. Fall back to the persisted string only if neither.
    local recordLocation, recordLocationOk = utility.call(record.item, "getBodyLocation")
    if not recordLocationOk or recordLocation == nil then
        recordLocation, recordLocationOk = utility.call(record.item, "canBeEquipped")
    end
    recordLocation = (recordLocationOk and recordLocation ~= nil) and recordLocation
        or record.location
    local result, setOk
    if transaction and SC.NativeVisualActions and type(SC.NativeVisualActions.commitClothingVisual) == "function" then
        setOk, result = true, SC.NativeVisualActions.commitClothingVisual(actor,
            transaction and transaction.visualToken, record.item)
    else
        -- The player's explicit Wear command applies immediately. Autonomous
        -- logistics requires its exact completed stock action before commit.
        result, setOk = utility.call(actor, "setWornItem", recordLocation, record.item)
    end
    local verified = setOk and result ~= false and isWorn(actor, record.item, record.location)
    if not verified then
        if isWorn(actor, record.item, record.location) then
            utility.call(actor, "removeWornItem", record.item, false)
        end
        local restored = restorePrevious()
        local returned = true
        if source and source ~= root then
            returned = select(1,
                utility.transferItemVerified(root, source, record.item)) == true
        end
        utility.call(actor, "resetModelNextFrame")
        if not restored or not returned then
            return false, "wearable_equip_failed_and_rollback_incomplete"
        end
        return false, "wearable_equip_failed"
    end
    refreshWearables(actor, root)
    return true, "wearable_equipped"
end

-- The exact item chosen in the borrowed loot pane may be inside a worn bag.
-- The player's explicit Wear command retains immediate equipment handling;
-- autonomous wardrobe changes use the native timed action and this rollback.
function Logistics.equipExactWearable(actor, item)
    if not U().isValidActor(actor) or not item then return false, "invalid_wear_request" end
    local location = wearableLocation(item)
    if not location or (not isClothingItem(item)
        and select(1, bagScore(item)) == nil) then
        return false, "item_not_wearable"
    end
    local source
    for _, record in ipairs(Logistics.audit(actor).items) do
        if record.item == item then source = record.source break end
    end
    if not source then return false, "item_not_owned" end
    local equipped, reason = true, "already_worn"
    if not isWorn(actor, item, location) then
        equipped, reason = commitWearable(actor, {
            item = item, source = source, location = location,
        })
    end
    if equipped then
        local data = select(1, U().call(item, "getModData"))
        if type(data) == "table" then data.SC_ManualWearFor = U().idOf(actor) end
        local state = states[actor]
        if state then state.auditAt = -math.huge end
        local gifts = pendingGifts[actor]
        if gifts then gifts.items[item] = nil end
    end
    return equipped, reason
end

function Logistics.selectSurplus(actor, audit, skip)
    audit = audit or Logistics.audit(actor)
    local best, bestScore
    local habitKit = HabitStock.forAudit(actor, audit)
    local usableWeapons = SC.Combat and SC.Combat.weaponOperational and SC.Combat.weaponAvailability
        and select(2, SC.Combat.weaponAvailability(actor)) or nil
    for _, record in ipairs(audit.items) do
        local item = record.item
        if item ~= audit.farmWaterCan and item~=(audit.medicKit and audit.medicKit.splintItem)
            and not HabitStock.retained(habitKit, item)
            and not isProtected(actor, item) and not (skip and skip(item)) then
            local category = record.category or Logistics.itemCategory(item)
            local count = (audit.gearCounts or audit.counts)[category] or 0
            local target = tonumber(audit.profile.target[category]) or 0
            local keep = tonumber(audit.profile.keep[category]) or 0
            local eligible = category == "general" or count > target
                or ((audit.gearRatio or audit.ratio) > audit.hardRatio
                    and count > keep)
            if category == "weapon" and usableWeapons ~= nil and usableWeapons >= 0 and usableWeapons <= keep
                and SC.Combat.weaponOperational(actor, item) then eligible = false end
            if eligible then
                local weight=category=="water" and SC.Needs and SC.Needs.drinkingContainerWeight
                    and SC.Needs.drinkingContainerWeight(item) or U().itemWeight(item)
                local score = (category == "general" and 100 or 35)
                    + math.max(0, count - target) * 12 + weight * 4
                -- Retain the best rations, including when extras return home.
                if category == "food" and SC.Needs and SC.Needs.foodTier then
                    score = score + (SC.Needs.foodTier(item) or 99) * 1000
                end
                if category=="water" and SC.Needs and SC.Needs.isSafeWaterItem
                    and not SC.Needs.isSafeWaterItem(item) then score=score+16 end
                if bestScore == nil or score > bestScore then
                    best = { item = item, category = category, source = record.source }
                    bestScore = score
                end
            end
        end
    end
    return best
end

-- Literature has no loadout purpose once it is no longer being read. Offer a
-- real book or magazine for shelving even below the ordinary unload threshold;
-- private diaries, favourites, equipped objects and work cargo remain protected
-- by the same ownership boundary as every other logistics move.
local function selectLiteratureSurplus(actor, audit)
    for _, record in ipairs(audit.items or {}) do
        if (record.category or Logistics.itemCategory(record.item)) == "literature"
            and not isProtected(actor, record.item) then
            return {
                item = record.item, category = "literature", source = record.source,
                proactive = true, shelveOnly = true,
            }
        end
    end
    return nil
end

-- A harvest kept for pickup goes into camp storage once its carrier is
-- inside the camp; otherwise it would ride in the pack until it rots.
local function selectKeptHarvest(actor, audit, skip)
    if not SC.BaseLife or type(SC.BaseLife.isInside) ~= "function"
        or SC.BaseLife.isInside(actor) ~= true then return nil end
    local id = tostring(U().idOf(actor) or "")
    for _, record in ipairs(audit.items or {}) do
        local data = select(1, U().call(record.item, "getModData"))
        if type(data) == "table" and data.LF_FieldCarryWorker == id
            and not (skip and skip(record.item))
            and not isProtected(actor, record.item, true) then
            return {
                item = record.item, source = record.source, proactive = true,
                category = record.category or Logistics.itemCategory(record.item),
                keptHarvest = true,
            }
        end
    end
    return nil
end

local function selectBaseReturnStock(actor, audit, skip)
    local id = tostring(U().idOf(actor) or "")
    for _, record in ipairs(audit.items or {}) do
        local data = select(1, U().call(record.item, "getModData"))
        if type(data) == "table" and data.LF_BaseReturnOwner == id
            and not (skip and skip(record.item))
            and not isProtected(actor, record.item, false, true) then
            return { item = record.item, source = record.source,
                category = record.category or Logistics.itemCategory(record.item),
                proactive = true, shelveOnly = true, baseReturnStock = true }
        end
    end
end

local function selectFarmingSurplus(actor, audit, skip)
    for _, record in ipairs(audit.items or {}) do
        if (record.category or Logistics.itemCategory(record.item)) == "farming"
            and record.item ~= audit.farmWaterCan
            and not (skip and skip(record.item))
            and not isProtected(actor, record.item) then
            return {
                item = record.item, category = "farming", source = record.source,
                proactive = true, shelveOnly = true,
            }
        end
    end
    return nil
end

-- Moves that failed or were cancelled (a Loot pose knocked loose, a bag that
-- will not take the item, an upgrade that will not equip) cool down with an
-- exponential backoff. Without this memory the next audit proposed the same
-- move at once, and a companion could loop the Loot pose indefinitely instead
-- of following its leader.
local moveMemory = { byActor = setmetatable({}, { __mode = "k" }) }

function moveMemory.key(kind, item)
    return tostring(kind) .. "|" .. tostring(item)
end

function moveMemory.cooling(actor, kind, item, current)
    local ledger = actor and moveMemory.byActor[actor] or nil
    local record = ledger and item ~= nil and ledger[moveMemory.key(kind, item)] or nil
    return record ~= nil and current < (tonumber(record.retryAt) or 0)
end

function moveMemory.note(actor, kind, item, current)
    if actor == nil or item == nil then return end
    local ledger = moveMemory.byActor[actor]
    if not ledger then
        ledger = { order = {} }
        moveMemory.byActor[actor] = ledger
    end
    local key = moveMemory.key(kind, item)
    local record = ledger[key]
    if not record then
        record = { failures = 0 }
        ledger[key] = record
        ledger.order[#ledger.order + 1] = key
        while #ledger.order > 32 do ledger[table.remove(ledger.order, 1)] = nil end
    end
    record.failures = record.failures + 1
    local returningLoot = states[actor] and states[actor].lootReturnCleanup == true
    local base = returningLoot and 180000 or U().config("logisticsFailureCooldownMs")
    local cap = U().config("logisticsFailureMaxCooldownMs")
    record.retryAt = current + (returningLoot and base
        or math.min(cap, base * (2 ^ math.min(8, record.failures - 1))))
    if returningLoot then
        local data = U().modData(actor)
        if data then data.LF_LootReturnRetryAt = current + 180000 end
    end
end

function moveMemory.clear(actor, kind, item)
    local ledger = actor and moveMemory.byActor[actor] or nil
    if ledger and item ~= nil then ledger[moveMemory.key(kind, item)] = nil end
end

-- A successful player-to-companion transfer is a loadout event, not a new
-- scavenging order. Retain exact item identities until a safe decision beat
-- can consider them; several pieces of an outfit may arrive in one UI session.
function Logistics.noteGift(actor, item)
    if not actor or not item then return false, "invalid_gift" end
    local data = U().modData(item)
    if data then data.LF_ScavengedBy, data.LF_ScavengedOuting = nil, nil end
    local gifts = pendingGifts[actor]
    if not gifts then
        gifts = { items = {} }
        pendingGifts[actor] = gifts
    end
    gifts.items[item] = true
    local state = states[actor]
    if state then
        state.auditAt = -math.huge
        state.nextWeaponAt = 0
    end
    if SC.InventoryIndex and type(SC.InventoryIndex.touch) == "function" then
        SC.InventoryIndex.touch(actor)
    end
    return true
end

local function reviewPendingGifts(actor, audit)
    local gifts = pendingGifts[actor]
    if not gifts then return end
    local owned = {}
    for _, record in ipairs(audit.items) do owned[record.item] = record end
    local primary = select(1, U().call(actor, "getPrimaryHandItem"))
    local armed = SC.Combat and type(SC.Combat.primaryWeaponUsable) == "function"
        and SC.Combat.primaryWeaponUsable(actor) == true
        or (not (SC.Combat and type(SC.Combat.primaryWeaponUsable) == "function")
            and primary ~= nil)
    local pending = false
    for item in pairs(gifts.items) do
        local record = owned[item]
        if record and record.category == "weapon" and not armed then
            audit.giftWeapon = true
            pending = true
        elseif record and record.category == "clothing"
            and select(1, Logistics.clothingUpgrade(actor, item)) == true then
            pending = true
        elseif record and record.category == "container"
            and select(1, Logistics.bagUpgrade(actor, item)) == true then
            pending = true
        else
            gifts.items[item] = nil
        end
    end
    if not pending then pendingGifts[actor] = nil end
    audit.giftPending = pending
end

function Logistics.status(actor)
    local state = states[actor]
    local current = U().nowMs()
    local revision = inventoryRevision(actor)
    -- Transfers clear the audit and known inventory changes bump the revision.
    -- The age limit only bounds changes no hook reports.
    if state and state.audit and state.auditRevision == revision
        and current - (state.auditAt or 0) < (revision and 5000 or 500)
        and (not state.fieldStorageHold or Preparation.ordinaryFieldFollower(actor)
            and not Preparation.fieldHardLoad(actor, state.audit.cargoWeight)) then
        return state.audit
    end
    local audit = Logistics.audit(actor)
    local pendingData = select(1, U().call(actor, "getModData"))
    if type(pendingData) == "table" and pendingData.LF_LootReturnPending == true
        and not audit.inventoryComplete then
        state = state or {}; states[actor] = state
        audit = Logistics.lootAudit(actor, state, audit) or audit
    end
    audit.bagUpgrade = selectBagUpgrade(actor, audit)
    audit.clothingUpgrade = selectOwnedClothingUpgrade(actor, audit)
    audit.manualMaskRemoval = Preparation.maskRemoval(actor, audit)
    reviewPendingGifts(actor, audit)
    -- The vanilla transfer hook cannot see every way an item reaches a
    -- companion (including restored and mod-inserted inventory). A recruited
    -- follower should ready any usable carried weapon before meeting a threat,
    -- even if the leader is still walking. Leave base workers' tools alone.
    local data, dataOk = U().call(actor, "getModData")
    local following = dataOk and type(data) == "table"
        and data.SC_Recruited == true and data.SC_Order == "follow"
    local weaponDue = current >= (state and tonumber(state.nextWeaponAt) or 0)
    if weaponDue and SC.Combat and type(SC.Combat.weaponAvailability) == "function"
        and type(SC.Combat.primaryWeaponUsable) == "function" then
        local usable = SC.Combat.primaryWeaponUsable(actor) == true
        if following and type(SC.Combat.preferredWeapon) == "function" then
            local service = supervisor()
            if not usable or not service or not service.current or service.current(actor) == nil then
                local best = SC.Combat.preferredWeapon(actor, data.SC_WeaponPriority or "best")
                audit.weaponReady = best ~= nil and best ~= select(1, U().call(actor, "getPrimaryHandItem"))
            end
        elseif following and not usable then
            local _, usable = SC.Combat.weaponAvailability(actor)
            audit.weaponReady = usable > 0
        end
        if not usable and audit.giftWeapon == true then audit.weaponReady = true end
        if state then state.nextWeaponAt = current + 1500 end
    end
    audit.medicKit = SC.MedicKit.view(actor, audit)
    audit.medicKitDue = SC.MedicKit.needsWork(actor, audit, audit.medicKit)
    audit.packMove = selectPackMove(actor, audit)
    -- A move that just failed cools down instead of being proposed again.
    if audit.bagUpgrade and moveMemory.cooling(actor, "wear", audit.bagUpgrade.item, current) then
        audit.bagUpgrade = nil
    end
    if audit.clothingUpgrade
        and moveMemory.cooling(actor, "wear", audit.clothingUpgrade.item, current) then
        audit.clothingUpgrade = nil
    end
    if audit.packMove and moveMemory.cooling(actor, "pack", audit.packMove.item, current) then
        audit.packMove = nil
    end
    local actorData = select(1, U().call(actor, "getModData"))
    local atCamp = SC.BaseLife and type(SC.BaseLife.isInside) == "function"
        and SC.BaseLife.isInside(actor) == true
    if atCamp then Logistics.closeScavengeOuting(actor) end
    audit.fieldReturnCleanup = atCamp and type(actorData) == "table"
        and actorData.LF_FieldReturnCleanup ~= nil
    audit.lootReturnCleanup = atCamp and type(actorData) == "table"
        and actorData.LF_LootReturnPending == true
    if audit.lootReturnCleanup and SC.BaseLife.workConsistencyRevision then
        local revision = SC.BaseLife.workConsistencyRevision()
        local ledger = moveMemory.byActor[actor]
        if not ledger then ledger = { order = {} }; moveMemory.byActor[actor] = ledger end
        if ledger.storageRevision ~= nil and ledger.storageRevision ~= revision then
            for key in pairs(ledger) do
                if type(key) == "string" and key:match("^deposit%|") then ledger[key] = nil end
            end
            actorData.LF_LootReturnRetryAt = nil
        end
        ledger.storageRevision = revision
    end
    audit.lootReturnWaiting = audit.lootReturnCleanup and not audit.fieldReturnCleanup
        and current < (tonumber(actorData.LF_LootReturnRetryAt) or 0)
    -- The return cleanup is one pass over what the worker carries. An item
    -- whose storage just failed cools down; offer the next one instead, so the
    -- pass can finish while that item waits with its carrier for a retry.
    local skip = (audit.fieldReturnCleanup or audit.lootReturnCleanup) and function(item)
        return audit.lootReturnWaiting or moveMemory.cooling(actor, "deposit", item, current)
            or moveMemory.cooling(actor, "drop", item, current)
    end or nil
    local checkedUnfiltered, unfilteredSurplus = false, nil
    local function selectUnfilteredSurplus()
        if not checkedUnfiltered then
            unfilteredSurplus = Logistics.selectSurplus(actor, audit)
            checkedUnfiltered = true
        end
        return unfilteredSurplus
    end
    local surplus = selectKeptHarvest(actor, audit, skip)
    -- A failed haul hand-back must not keep a Follow order at camp. Resume
    -- shelving only when the carrier is deliberately put back on base duty.
    if not surplus and atCamp and type(actorData) == "table"
        and actorData.SC_Order == "base_duty" then
        surplus = selectBaseReturnStock(actor, audit, skip)
    end
    -- A returning field worker can carry ordinary excess below the overload
    -- threshold. Shelve it while at camp, using the normal role minimums.
    if not surplus and audit.fieldReturnCleanup then
        surplus = Logistics.selectSurplus(actor, audit, skip)
        if surplus then surplus.proactive = true end
    end
    if not surplus and audit.lootReturnCleanup and audit.inventoryComplete then
        surplus = Logistics.selectSurplus(actor, audit, function(item)
            return not usefulSupplyCategories[Logistics.itemCategory(item)] or skip(item)
        end)
        if surplus then surplus.proactive, surplus.shelveOnly = true, true end
    end
    if not surplus and audit.capacity > 0
        and (audit.gearRatio or audit.ratio) > audit.softRatio then
        surplus = selectUnfilteredSurplus()
    end
    -- Above the Strength limit's unload share, a companion at camp puts its
    -- surplus into marked storage so it does not walk around under Heavy
    -- Load. This is shelving only: without storage the item stays carried.
    if not surplus and not audit.lootReturnWaiting and atCamp and (audit.carryCapacity or 0) > 0
        and (audit.carryGearRatio or 0) > audit.softRatio then
        surplus = selectUnfilteredSurplus()
        if surplus then surplus.proactive, surplus.shelveOnly = true, true end
    end
    if not surplus and not audit.lootReturnWaiting then
        local literature = selectLiteratureSurplus(actor, audit)
        if literature and storageFor(actor, literature.item, "literature", true) then
            surplus = literature
        end
    end
    if not surplus and not audit.lootReturnWaiting then
        local farming = selectFarmingSurplus(actor, audit, skip)
        if farming and (audit.fieldReturnCleanup
            or storageFor(actor, farming.item, "farming", true)) then surplus = farming end
    end
    -- Loot delivery: a cooling/full destination is pending cargo, never
    -- completed cleanup. It keeps its saved obligation and three-minute retry.
    local remainingLoot
    if audit.lootReturnCleanup and audit.inventoryComplete then
        if audit.fieldReturnCleanup then
            remainingLoot = selectUnfilteredSurplus()
        else
            remainingLoot = Logistics.selectSurplus(actor, audit, function(item)
                return not usefulSupplyCategories[Logistics.itemCategory(item)]
            end)
        end
    end
    -- Field return stays one pass: an item whose storage is full or missing
    -- cools down and stays with its carrier, and the pass still finishes.
    -- Holding it open forever left send-home trips unable to settle.
    audit.cleanupDone = audit.fieldReturnCleanup and audit.inventoryComplete and surplus == nil
    audit.lootCleanupDone = audit.lootReturnCleanup and audit.inventoryComplete and remainingLoot == nil
    local fieldStorageHold = surplus and (audit.gearRatio or audit.ratio) <= audit.hardRatio
        and moveMemory.cooling(actor, "field_storage", surplus.item, current)
        and Preparation.ordinaryFieldFollower(actor, actorData)
    if surplus and (moveMemory.cooling(actor, "deposit", surplus.item, current)
        or moveMemory.cooling(actor, "drop", surplus.item, current)
        or fieldStorageHold) then
        surplus = nil
    end
    audit.surplus = surplus
    audit.fieldReturnCargo = surplus ~= nil and surplus.keptHarvest == true
    audit.shouldUnload = surplus ~= nil
    audit.shouldManage = audit.weaponReady == true or audit.medicKitDue==true
        or audit.manualMaskRemoval ~= nil
        or audit.bagUpgrade ~= nil or audit.clothingUpgrade ~= nil
        or audit.packMove ~= nil or audit.shouldUnload or audit.cleanupDone or audit.lootCleanupDone
    audit.overloaded = audit.capacity > 0 and audit.ratio > audit.hardRatio
    state = state or {}
    states[actor] = state
    state.audit, state.auditAt, state.auditRevision = audit, current, revision
    state.fieldStorageHold = fieldStorageHold == true
    return audit
end

-- Supplies go straight into the best worn bag when that bag can accept the
-- exact item. Equipment upgrades remain at inventory root so the native equip
-- action can take ownership without first creating another hidden transfer.
function Logistics.preferredLootDestination(actor, item, category, audit)
    local root = U().inventory(actor)
    if not root or not item then return nil, "inventory_unavailable" end
    category = category or Logistics.itemCategory(item)
    local bagEligible = category ~= "container" and category ~= "clothing"
        and category ~= "weapon" and category ~= "personal"
    if not bagEligible then return root, "inventory" end
    audit = audit or Logistics.audit(actor)
    local best, bestScore, bestItem
    for _, record in ipairs(audit.items or {}) do
        if record.item ~= item then
            local score, location, nested = bagScore(record.item)
            if score and nested and record.source == root
                and Preparation.bagEquipped(actor, record.item, true)
                and U().containerHasRoom(nested, actor, item) == true then
                local free, freeOk = U().call(nested, "getFreeCapacity", actor)
                if not freeOk or type(free) ~= "number" then
                    local current, currentOk = U().call(nested, "getCapacityWeight")
                    local capacity, capacityOk = U().call(nested, "getEffectiveCapacity", actor)
                    free = currentOk and capacityOk and type(current) == "number"
                        and type(capacity) == "number" and math.max(0, capacity - current) or 0
                end
                local candidateScore = score + free * 0.15
                if bestScore == nil or candidateScore > bestScore then
                    best, bestScore, bestItem = nested, candidateScore, record.item
                end
            end
        end
    end
    if best then return best, isWorn(actor, bestItem) and "worn_bag" or "held_bag", bestItem end
    return root, "inventory"
end

-- Scavenging has its own admission context. Fetching supplies for jobs still
-- uses canTake's existing targets and overload rules.
function Logistics.lootAudit(actor, work, prepared)
    local state = states[actor]
    local revision = inventoryRevision(actor)
    -- A prepared status can span decisions. Reuse it only while the native
    -- inventory, revision and effective load policy still match.
    if prepared and state and state.audit == prepared then
        local weight, capacity, _, inventory = U().inventoryLoad(actor)
        local role = Logistics.roleOf(actor)
        local soft, hard = loadRatios(role, actor)
        if revision ~= state.auditRevision or weight ~= prepared.weight
            or capacity ~= prepared.capacity or inventory ~= prepared.inventory
            or role ~= prepared.role or soft ~= prepared.softRatio or hard ~= prepared.hardRatio then
            state.auditAt = -math.huge
            prepared = nil
        end
    end
    local audit = prepared or Logistics.audit(actor)
    if audit.inventoryComplete then return audit end
    work.lootInventory = work.lootInventory or {}
    local preparation = work.lootInventory
    local data = preparation.auditData
    local changed = preparation.inventoryProof ~= audit.inventory
        or preparation.weightProof ~= audit.weight or preparation.versionProof ~= revision
    if data and not changed then
        for _, node in ipairs(data.queue) do
            local list = select(1, U().call(node.container, "getItems"))
            if list == nil or U().listSize(list) ~= node.size
                or node.bag and not U().inventoryContains(node.parent, node.bag) then changed = true break end
        end
    end
    if changed then preparation.auditData, preparation.inventoryScan = nil, nil end
    local result = Preparation.inventory(actor, preparation)
    preparation.inventoryProof = audit.inventory
    preparation.weightProof = result and result.weight or audit.weight
    preparation.versionProof = revision
    return result
end

-- Expedition decisions need the carried items and physical load policy.
-- Camp storage, equipment changes and surplus management have their own owner.
function Logistics.expeditionLootAudit(actor, work, missionId)
    local utility = U()
    local current, revision = utility.nowMs(), inventoryRevision(actor)
    local weight, capacity, _, inventory = utility.inventoryLoad(actor)
    local role = Logistics.roleOf(actor)
    local soft, hard = loadRatios(role, actor)
    local proof = work.expeditionLootInventory
    if not proof or proof.actor ~= actor or proof.missionId ~= missionId
        or proof.revision ~= revision or proof.inventory ~= inventory
        or proof.weight ~= weight or proof.capacity ~= capacity or proof.role ~= role
        or proof.soft ~= soft or proof.hard ~= hard or current < proof.startedAt
        or proof.auditAt and current - proof.auditAt >= 500 then
        proof = { actor = actor, missionId = missionId, revision = revision, inventory = inventory,
            weight = weight, capacity = capacity, role = role, soft = soft, hard = hard,
            startedAt = current }
        work.expeditionLootInventory = proof
    end
    if proof.audit then return proof.audit end

    local performance = SC.Performance
    local clock = performance and type(performance.record) == "function" and performance.preciseNowMs
    local started = clock and clock()
    local audit = proof.partialAudit or Logistics.audit(actor)
    if not audit.inventoryComplete then
        proof.partialAudit = audit
        audit = Logistics.lootAudit(actor, proof, audit)
    end
    if audit then
        proof.audit, proof.auditAt, proof.partialAudit, proof.lootInventory = audit, current, nil, nil
    end
    if clock then
        performance.record("scavenge.site.inventory.audit", utility.idOf(actor), clock() - started, 1, not audit)
    end
    return audit
end

function Logistics.lootProjection(actor, audit)
    if not audit or audit.inventoryComplete == false then return nil end
    local projected = {}
    for key, value in pairs(audit) do projected[key] = value end
    local nativeLimit, limitOk = U().call(actor, "getMaxWeight")
    if limitOk then projected.carryCapacity = math.max(0, tonumber(nativeLimit) or 0) end
    projected.counts, projected.items, projected.habitKit = {}, {}, nil
    for key, count in pairs(audit.counts) do projected.counts[key] = count end
    for _, row in ipairs(audit.items) do projected.items[#projected.items + 1] = row end
    local bags = Preparation.bags(actor, audit, { allowHeldBag = true })
    for _, bag in ipairs(bags) do bag.free, bag.added = Preparation.free(bag.container, actor), 0 end
    local targets = {}
    for category in pairs(usefulSupplyCategories) do targets[category] = dynamicTarget(audit, category, actor) end
    return { audit = projected, bags = bags, rawAdded = 0, baseWeight = audit.weight, targets = targets }
end

function Logistics.lootBand(projection, category)
    return (projection.audit.counts[category] or 0) < (projection.targets[category] or 0) and 2 or 1
end

-- These keys belong to field scavenging only. Combat, ordered cargo and
-- storage retain the item's normal category. A mallet and a claw hammer
-- have different native recipe capabilities.
Preparation.fieldToolTags = { "Hammer", "Mallet", "Screwdriver", "Saw", "Axe", "CarpentryChisel" }
Preparation.fieldVanillaTools = {
    ["Base.Hammer"] = "Hammer", ["Base.HammerForged"] = "Hammer",
    ["Base.WoodenMallet"] = "Mallet", ["Base.Screwdriver"] = "Screwdriver",
    ["Base.CarpentryChisel"] = "CarpentryChisel", ["Base.Saw"] = "Saw",
    ["Base.HandSaw"] = "Saw", ["Base.Axe"] = "Axe", ["Base.HandAxe"] = "Axe",
}

function Preparation.fieldDurable(kit, item, category)
    if category ~= "weapon" and category ~= "tools" then return nil end
    local known = kit.byItem[item]
    if known then return known end
    local fullType = U().itemType(item)
    local capability = Preparation.fieldVanillaTools[fullType]
    if not capability and (category == "tools"
        or lower((U().call(item, "getDisplayCategory"))) == "toolweapon") then
        for _, tag in ipairs(Preparation.fieldToolTags) do
            if U().itemHasTag(item, tag) then capability = tag break end
        end
    end
    -- The tools storage class also contains cleaners and fuel supplies.
    -- Require a verified tool capability for duplicate filtering.
    if not capability then return nil end
    known = { key = capability, fullType = fullType }
    kit.byItem[item] = known
    return known
end

function Preparation.indexFieldDurable(kit, item, category)
    local durable = Preparation.fieldDurable(kit, item, category)
    if durable then
        local items = kit.byKey[durable.key]
        if not items then items = {}; kit.byKey[durable.key] = items end
        items[#items + 1] = item
    end
end

function Preparation.fieldKit(projection)
    local kit = projection.fieldKit
    if not kit then
        kit = { byItem = {}, byKey = {} }
        for _, row in ipairs(projection.audit.items) do
            Preparation.indexFieldDurable(kit, row.item, row.category)
        end
        projection.fieldKit = kit
    end
    return kit
end

function Preparation.fieldCondition(kit, item)
    local record = kit.byItem[item]
    if record.condition == nil then
        local current = tonumber((U().call(item, "getCondition")))
        local maximum = tonumber((U().call(item, "getConditionMax")))
        record.condition = current and maximum and maximum > 0 and current / maximum or false
    end
    return record.condition
end

-- A marked improvement on the exact same tool is comparable. Unlike tool
-- capabilities, conditions of different item types need different rules.
function Preparation.fieldToolUpgrade(kit, incoming, carried, durable)
    if kit.byItem[carried].fullType ~= durable.fullType then return false end
    local before, after = Preparation.fieldCondition(kit, carried), Preparation.fieldCondition(kit, incoming)
    return before and after and after - before >= 0.25
end

function Preparation.fieldAdmission(projection, item, category, vacancy)
    local kit = Preparation.fieldKit(projection)
    local durable = Preparation.fieldDurable(kit, item, category)
    if not durable then return true end
    local existing = kit.byKey[durable.key]
    if not existing then return true end
    for _, carried in ipairs(existing) do
        if (not vacancy or carried ~= vacancy.item)
            and not Preparation.fieldToolUpgrade(kit, item, carried, durable) then return false end
    end
    return true
end

function Preparation.fieldFirstWeapon(actor, projection, item)
    if not SC.Combat or not SC.Combat.weaponOperational then return false end
    local kit = Preparation.fieldKit(projection)
    if kit.projectedWeapon then return false end
    if kit.usableWeapons == nil then
        local _, usable = armedState(actor)
        kit.usableWeapons = usable or -1
    end
    return kit.usableWeapons == 0 and SC.Combat.weaponOperational(actor, item) == true
end

function Logistics.lootChoice(actor, item, category, projection, commands, storage, extras, planned, vacancy, fieldScavenge)
    if not projection then return nil, "inventory_scan_pending" end
    local audit = projection.audit
    local classifiedCategory
    if not category then
        classifiedCategory = Logistics.itemCategory(item)
        category = classifiedCategory
    end
    local requestedCategory = commands and commands.scavengeRequestedCategory
    if requestedCategory == "pack_useful" and not usefulSupplyCategories[category] then
        return nil, "supply_not_requested", category
    end
    local habitKind, habitForm
    if fieldScavenge and category == "general" and requestedCategory == nil and not storage then
        habitKind, habitForm = HabitStock.kind(item)
    end
    local habitLoot = habitKind and HabitStock.want(actor, audit, item, habitKind, habitForm)
    if habitKind and not habitLoot then return nil, "habit_supply_not_needed", category end
    local accepted, reason, difference, target
    if habitLoot then
        accepted, reason, category = true, "habit_supply", "general"
    else
        if fieldScavenge and (category == "tools" or category == "weapon")
            and not Preparation.fieldAdmission(projection, item, category, vacancy)
            and not (category == "weapon" and Preparation.fieldFirstWeapon(actor, projection, item)) then
            return nil, "field_tool_duplicate", category
        end
        if category == "food" and SC.Needs and SC.Needs.isSafeFoodItem
            and not SC.Needs.isSafeFoodItem(item, addedSupplyCategories[requestedCategory] ~= nil)
            and not (SC.Needs.isClosedTin and SC.Needs.isClosedTin(item)) then
            return nil, "unsafe_food"
        end
        if category == "water" and SC.Needs and SC.Needs.isSafeWaterItem
            and not SC.Needs.isSafeWaterItem(item) then return nil, "unsafe_water" end
        accepted, reason, difference, target = Logistics.canTake(
            actor, item, category, audit, requestedCategory, storage)
    end
    local needed = Logistics.lootBand(projection, category) == 2
        or reason == "clothing_upgrade" or reason == "bag_upgrade"
    local ritual = SC.Quirks and SC.Quirks.acceptsLoot and SC.Quirks.acceptsLoot(actor, item, commands)
    if not accepted and not (reason == "loadout_satisfied" and extras and not storage
        and (usefulSupplyCategories[category] or ritual)) then return nil, reason, category end
    -- A selected row already has a utility score. Committing still checks
    -- admission and real capacity, without repeating presentation scoring.
    local score = habitLoot and TIER.marginal or planned and planned.score
    if not score then
        local scoreCategory = classifiedCategory or Logistics.itemCategory(item)
        -- A quirk can assign a category for carrying the item. Its utility
        -- score still comes from the item's native category and that admission.
        if scoreCategory ~= category then
            score = scoreLootCategory(actor, item, scoreCategory, audit, requestedCategory, storage)
        elseif accepted then
            score = scoreAdmittedLoot(actor, item, category, audit, requestedCategory, reason, difference, target)
        end
    end
    if (tonumber(score) or 0) <= 0 then score = 130 + ((roleWeights[audit.role] or {})[category] or 0) end
    local raw = U().itemWeight(item)
    local ceiling = math.min(0.72, tonumber(audit.softRatio) or 0.72)
    local limit = math.min(tonumber(audit.capacity) or 0, tonumber(audit.carryCapacity) or 0)
    if limit <= 0 then return nil, "capacity_unavailable" end
    for _, bag in ipairs(projection.bags) do
        local root = bag.container == audit.inventory
        if (root or category ~= "container" and category ~= "clothing" and category ~= "weapon"
                and category ~= "personal") and bag.free - bag.added + 0.000001 >= raw
            and audit.weight + raw * bag.factor <= limit * ceiling + 0.000001
            and projection.baseWeight + projection.rawAdded + raw <= audit.capacity * ceiling + 0.000001 then
            local room, why = U().containerHasRoom(bag.container, actor, item)
            if room or vacancy and vacancy.source == bag.container and why == "destination_full" then
                return { item = item, category = category, destination = bag.container,
                    destinationKind = root and "inventory" or isWorn(actor, bag.item) and "worn_bag" or "held_bag",
                    destinationName = bag.item and U().itemName(bag.item) or nil,
                    bag = bag, raw = raw, delta = raw * bag.factor,
                    score = score, band = needed and 2 or 1 }
            end
        end
    end
    return nil, habitLoot and "habit_supply_too_heavy" or "loadout_too_heavy", category
end

-- Compare against the same loadout with just the offered item removed. Native
-- capacity is checked again after the item is physically out of the pack.
function Preparation.lootVacancy(projection, record, factor)
    local audit, bagRows = {}, {}
    for key, value in pairs(projection.audit) do audit[key] = value end
    audit.counts = {}
    for key, value in pairs(projection.audit.counts) do audit.counts[key] = value end
    audit.counts[record.category] = math.max(0, (audit.counts[record.category] or 0) - 1)
    if record.category == "food" and SC.Needs and SC.Needs.isClosedTin and SC.Needs.isClosedTin(record.item) then
        audit.closedTins, audit.closedTinsOf = closedTins(projection.audit) - 1, #(audit.items or {})
    end
    local weight = U().itemWeight(record.item)
    local delta = weight * factor
    audit.weight = math.max(0, audit.weight - delta)
    for index, bag in ipairs(projection.bags) do
        bagRows[index] = { container = bag.container, item = bag.item, factor = bag.factor,
            added = bag.added, free = bag.free + (bag.container == record.source and weight or 0) }
    end
    return { audit = audit, bags = bagRows, targets = projection.targets, fieldKit = projection.fieldKit,
        baseWeight = math.max(0, projection.baseWeight - delta), rawAdded = projection.rawAdded }
end

function Preparation.fieldRetention(actor, item, category, audit, commands)
    local requested = commands and commands.scavengeRequestedCategory
    local admitted, reason, difference, target = Logistics.canTake(actor, item, category, audit, requested, nil)
    if admitted then
        local score = scoreAdmittedLoot(actor, item, category, audit, requested, reason, difference, target)
        return math.max(1, score), reason
    end
    if reason == "loadout_satisfied" then
        return 130 + ((roleWeights[audit.role] or {})[category] or 0), reason
    end
    return 1, reason
end

function Preparation.scavengedSurplus(actor, projection, commands, plannedDrop)
    if projection.replacements and not plannedDrop then return projection.replacements end
    local audit, choices, factors = projection.audit, {}, {}
    for _, bag in ipairs(projection.bags) do factors[bag.container] = bag.factor end
    local ownerId, outing = U().idOf(actor), Logistics.scavengeOuting(actor)
    if not ownerId or not outing then return choices end
    local _, usable = armedState(actor)
    local habitKit = HabitStock.forAudit(actor, audit)
    for _, record in ipairs(audit.items) do
        local factor, category = factors[record.source], record.category
        if factor ~= nil and (not plannedDrop or plannedDrop.item == record.item
            and plannedDrop.source == record.source) then
            local data = select(1, U().call(record.item, "getModData"))
            local count = (audit.gearCounts or audit.counts)[category] or 0
            local keep = tonumber(audit.profile.keep[category]) or 0
            local lastUsableWeapon = category == "weapon" and SC.Combat and SC.Combat.weaponOperational
                and (usable == nil or usable <= math.max(1, keep))
                and SC.Combat.weaponOperational(actor, record.item)
            if type(data) == "table" and data.LF_ScavengedBy == ownerId
                and tonumber(data.LF_ScavengedOuting) == outing and count > keep and not lastUsableWeapon
                and not HabitStock.retained(habitKit, record.item)
                and not isProtected(actor, record.item)
                and U().inventoryContains(record.source, record.item) then
                local lower = Preparation.lootVacancy(projection, record, factor)
                local score = Preparation.fieldRetention(actor, record.item, category, lower.audit, commands)
                choices[#choices + 1] = { record = record, factor = factor, score = score,
                    freed = U().itemWeight(record.item) * factor }
            end
        end
    end
    table.sort(choices, function(a, b)
        if a.score ~= b.score then return a.score < b.score end
        return a.freed > b.freed
    end)
    if not plannedDrop then projection.replacements = choices end
    return choices
end

function Logistics.lootReplacement(actor, item, category, projection, commands, plannedDrop, fieldScavenge)
    if not projection then return nil end
    category = category or Logistics.itemCategory(item)
    -- This function only plans ordinary in-field exchanges. The argument is
    -- also passed explicitly by the encounter selection and commit paths.
    if fieldScavenge == false then return nil end
    local kit = Preparation.fieldKit(projection)
    local durable = Preparation.fieldDurable(kit, item, category)
    local stocked = projection.audit.counts[category] or 0
    local reserve = tonumber(projection.audit.profile.keep[category]) or 0
    local essential = (category == "food" or category == "water" or category == "medicine")
        and stocked < reserve
    local firstWeapon = category == "weapon" and Preparation.fieldFirstWeapon(actor, projection, item)
    local role = projection.audit.role
    local firstTool = durable and (role == "builder" or role == "quartermaster")
        and not kit.byKey[durable.key]
    local toolUpgrade = durable and kit.byKey[durable.key]
        and Preparation.fieldAdmission(projection, item, category)
    local foodTier = category == "food" and SC.Needs and SC.Needs.foodTier
    if not (essential or firstWeapon or firstTool or toolUpgrade or foodTier
        or category == "container" or category == "clothing") then return nil end
    local choices = Preparation.scavengedSurplus(actor, projection, commands, plannedDrop)
    for index = 1, math.min(6, #choices) do
        local candidate = choices[index]
        local record = candidate.record
        local lower = Preparation.lootVacancy(projection, record, candidate.factor)
        local choice = Logistics.lootChoice(actor, item, category, lower, commands, nil, true, nil, record, true)
        local betterFood = choice and foodTier and category == "food" and record.category == "food"
            and (foodTier(item) or 99) < (foodTier(record.item) or 99)
        local oldDurable = kit.byItem[record.item]
        local betterTool = choice and toolUpgrade and oldDurable and oldDurable.key == durable.key
            and Preparation.fieldToolUpgrade(kit, item, record.item, durable)
        if choice then
            local incoming, admission = Preparation.fieldRetention(actor, item, category, lower.audit, commands)
            local gearUpgrade = admission == "bag_upgrade" or admission == "clothing_upgrade"
            local reason = betterFood and "better_food" or betterTool and "better_tool"
                or essential and "essential_reserve" or firstWeapon and "first_usable_weapon"
                or firstTool and "missing_role_tool" or gearUpgrade and "equipment_upgrade"
            -- The same hypothetical vacancy is used to value both objects.
            -- Role tools carry real value even when their combat category is full.
            if firstTool then incoming = math.max(incoming, TIER.useful) end
            local outgoing = candidate.score
            if oldDurable and (role == "builder" or role == "quartermaster")
                and #kit.byKey[oldDurable.key] == 1 then outgoing = math.max(outgoing, TIER.useful) end
            if reason and (betterFood or betterTool
                or incoming >= outgoing + 35 and incoming > outgoing * 1.2) then
                choice.drop, choice.exchangeReason = record, reason
                return choice
            end
        end
    end
end

function Logistics.projectLoot(projection, row)
    local audit = projection.audit
    row.bag.added = row.bag.added + row.raw
    projection.rawAdded = projection.rawAdded + row.raw
    audit.weight = audit.weight + row.delta
    audit.counts[row.category] = (audit.counts[row.category] or 0) + 1
    audit.items[#audit.items + 1] = { item = row.item, category = row.category, source = row.destination }
    if audit.habitKit then HabitStock.index(audit.habitKit, audit.habitKit.actor, row.item) end
    local kit = projection.fieldKit
    if kit then
        Preparation.indexFieldDurable(kit, row.item, row.category)
        if row.category == "weapon" then kit.projectedWeapon = true end
    end
    projection.replacements = nil
end

-- A field find is swappable only during the outing that picked it up. Once the
-- companion is back in camp it may be shelved and later issued again from
-- storage, so it becomes camp kit instead of a find to trade away.
function Logistics.scavengeOuting(actor)
    local data = U().modData(actor)
    return data and (tonumber(data.LF_ScavengeOuting) or 0) or nil
end

function Logistics.closeScavengeOuting(actor)
    local data = U().modData(actor)
    if not data or data.LF_ScavengeOutingOpen ~= true then return false end
    data.LF_ScavengeOuting = (tonumber(data.LF_ScavengeOuting) or 0) + 1
    data.LF_ScavengeOutingOpen = nil
    return true
end

function Logistics.noteScavengedItem(actor, item)
    local data, id = U().modData(item), U().idOf(actor)
    local outing = Logistics.scavengeOuting(actor)
    if data and id and outing then
        data.LF_ScavengedBy, data.LF_ScavengedOuting = id, outing
        U().modData(actor).LF_ScavengeOutingOpen = true
    end
end

function Logistics.noteLootPickup(actor)
    if SC.BaseLife and SC.BaseLife.isInside and SC.BaseLife.isInside(actor) then return end
    local data = U().modData(actor)
    if data then data.LF_LootReturnPending = true end
end

function Logistics.noteFieldLootDrop(actor, outgoing, incoming, reason, beforeWeight, afterWeight)
    local kind = incoming and "exchange" or "load_balance"
    print(string.format("[LivingFellows][field_loot_drop] actor=%s kind=%s reason=%s outgoing=%s incoming=%s before=%.2f after=%.2f",
        tostring(U().idOf(actor)), kind, tostring(reason), tostring(U().itemType(outgoing)),
        incoming and tostring(U().itemType(incoming)) or "none",
        tonumber(beforeWeight) or -1, tonumber(afterWeight) or -1))
end

function Logistics.retryLootDelivery(actor)
    local data = actor and select(1, U().call(actor, "getModData"))
    if type(data) ~= "table" or data.LF_LootReturnPending ~= true then return false end
    data.LF_LootReturnRetryAt = nil
    local ledger = moveMemory.byActor[actor]
    for key in pairs(ledger or {}) do
        if type(key) == "string" and key:match("^deposit%|") then ledger[key] = nil end
    end
    if states[actor] then states[actor].auditAt = -math.huge end
    return true
end

local function depositCategory(item, category)
    local wanted = storageCategory[category] or "general"
    -- Combat/loadout roles deliberately differ from storage: a hammer can
    -- satisfy a weapon need while its ordinary destination is Tools. Share
    -- the camp sorter's certain item policy across every deposit path.
    if SC.BaseWork and type(SC.BaseWork.classifyItem) == "function" then
        local classified, certain = SC.BaseWork.classifyItem(item)
        if certain == true then wanted = classified end
    end
    if wanted == "valuables" and #SC.BaseLife.depositStorageRows("valuables") == 0 then
        wanted = isClothingItem(item) and "clothing" or "general"
    end
    if (wanted == "food" or wanted == "fresh_food") and type(SC.BaseLife.foodDepositCategory) == "function" then
        wanted = SC.BaseLife.foodDepositCategory(item)
    end
    return wanted
end
Logistics.depositCategory = depositCategory

storageFor = function(actor, item, category, dedicatedOnly, ownerState, nearestAfterMs)
    if not SC.BaseLife or type(SC.BaseLife.storageRows) ~= "function"
        or type(SC.BaseLife.resolveContainer) ~= "function" then return nil end
    local wanted = depositCategory(item, category)
    local fieldReturn = ownerState and (ownerState.fieldReturnCleanup == true
        or ownerState.keptHarvest == true)
    if fieldReturn and U().itemType(item) == "Base.Log"
        and SC.LogYard and type(SC.LogYard.select) == "function" then
        local yard = SC.LogYard.select(actor)
        if yard then
            return { storage = yard, container = yard.square,
                owner = yard.square, distance = U().distance(actor, yard.square) }
        end
    end
    local categories = fieldReturn and #SC.BaseLife.depositStorageRows(wanted) > 0
        and { wanted }
        or dedicatedOnly and { wanted }
        or wanted == "valuables" and { wanted }
        or wanted == "general" and { "general", "output" }
        or { wanted, "general", "output" }
    local best, bestDistance, choices
    local full, unknown = false, false
    for _, storageType in ipairs(categories) do
        choices = {}
        for _, storage in ipairs(SC.BaseLife.storageRows(storageType) or {}) do
            if storage.deposits ~= false and not (ownerState and ownerState.excludedStorages
                and ownerState.excludedStorages[storage.id]) then
                local container, owner = SC.BaseLife.resolveContainer(storage)
                local distance = U().distance(actor, owner or container or storage)
                if distance <= (U().config("logisticsStorageRange"))
                    and container ~= U().inventory(actor) then
                    local room, reason = U().containerHasRoom(container, actor, item)
                    if room then
                        local destination = { storage = storage, container = container,
                            owner = owner or container, distance = distance,
                            storageCategory = storage.category }
                        if not bestDistance or distance < bestDistance then
                            best, bestDistance = destination, distance
                        end
                        choices[#choices + 1] = {
                            id = storage.id, object = owner or container,
                            destination = destination,
                        }
                    elseif reason == "destination_full" then
                        full = true
                    elseif reason ~= "destination_item_rejected" then
                        unknown = true
                    end
                end
            end
        end
        if #choices > 0 then break end
    end
    -- Direct contact needs no route survey. Native access still verifies the
    -- correct side of the object, filters and capacity before the transfer.
    if ownerState and ownerState.lootReturnCleanup and best and best.distance <= 2 and U().directInteractionAccess
        and U().directInteractionAccess(actor, best.owner) == true then return best end
    if ownerState and #choices > 0 and SC.Navigation
        and type(SC.Navigation.selectInteraction) == "function" then
        ownerState.depositSurveyAt = ownerState.depositSurveyAt or U().nowMs()
        local selected, reason, receipt = SC.Navigation.selectInteraction(actor, ownerState,
            "logistics_deposit:" .. tostring(select(1, U().call(item, "getID")) or item),
            choices, { nodeBudget = 1600, retainRoute = true })
        if selected then
            ownerState.depositSurveyAt, ownerState.depositNativeRoute = nil, nil
            return selected.destination, nil, receipt
        end
        local waited = U().nowMs() - ownerState.depositSurveyAt
        -- Under load the survey can run for a minute while the companion
        -- stands still. A caller that allows it walks to the nearest shelf on
        -- the game's own pathfinder instead; an unreachable shelf still fails.
        if reason == "pending" and nearestAfterMs and waited >= nearestAfterMs then
            ownerState.depositSurveyAt, ownerState.navigationChoice = nil, nil
            ownerState.depositNativeRoute = true
            return best
        end
        if reason == "pending" and waited >= (ownerState.lootReturnCleanup and 15000 or 90000) then
            return nil, "storage_route_unknown"
        end
        return nil, reason == "pending" and "storage_route_pending"
            or reason == "unknown" and "storage_route_unknown"
            or "storage_route_unreachable"
    end
    return best, nil, nil, best == nil and full and not unknown
end

local function safeToManage(actor, runtime)
    local root = U().actorState(actor, runtime)
    local snapshot = root.senses and root.senses.current or root.snapshot
    if type(snapshot) == "table" and ((snapshot.threatCount or 0) > 0
        or (snapshot.immediateCount or 0) > 0 or (snapshot.pressure or 0) >= 1) then
        return false, snapshot
    end
    if SC.Combat and type(SC.Combat.peek) == "function" then
        local combat = SC.Combat.peek(actor)
        if combat and combat.active then return false, snapshot end
    end
    return true, snapshot
end

function Preparation.ordinaryFieldFollower(actor, data)
    data = data or select(1, U().call(actor, "getModData"))
    if type(data) ~= "table" or data.SC_Recruited ~= true or data.SC_Order ~= "follow"
        or data.LF_FieldReturnCleanup ~= nil then return false end
    if SC.BaseLife and SC.BaseLife.isInside and SC.BaseLife.isInside(actor) then return false end
    if SC.Expedition and SC.Expedition.isMember
        and SC.Expedition.isMember(actor) then return false end
    local commands = SC.Commands and SC.Commands.peekExisting and SC.Commands.peekExisting(actor)
    return not (commands and (commands.scavengeRequestedCategory or commands.scavengeMissionId
        or commands.scavengeTargetContainer or commands.expeditionMember))
end

function Preparation.fieldHardLoad(actor, cargoWeight)
    local weight, capacity = U().inventoryLoad(actor)
    local _, hardRatio = loadRatios(Logistics.roleOf(actor), actor)
    return capacity > 0 and math.max(0, weight - (cargoWeight or 0)) > capacity * hardRatio, weight
end

local function visualStatus(actor, expectedAction)
    if not SC.NativeActions then return nil end
    if type(SC.NativeActions.visualStatus) ~= "function" then
        return type(SC.NativeActions.dispatch) == "function"
            and "unavailable" or nil
    end
    local ok, status = pcall(SC.NativeActions.visualStatus, actor,
        expectedAction or "loot_container")
    return ok and status or "unavailable"
end

local function clearVisual(actor)
    if SC.NativeActions and type(SC.NativeActions.clearVisual) == "function" then
        SC.Call.checked("logistics", "clear-visual", SC.NativeActions.clearVisual, actor)
    end
end

local function cleanupTransaction(actor, state, reason)
    local transaction = state and state.transaction or nil
    local native = SC.NativeActions
    if transaction and transaction.visualToken ~= nil and native
        and type(native.cancelVisualOwned) == "function" then
        -- End exactly the pose this move started, whatever phase it reached.
        -- A Loot pose left completed but unclaimed keeps the actor owned and
        -- refuses every later action, a car seat included.
        SC.Call.checked("logistics", "cancel-owned-transfer-visual",
            native.cancelVisualOwned, actor, transaction.visualToken,
            reason or "logistics_cancelled")
    elseif transaction and transaction.phase == "visual" and native
        and type(native.cancelVisual) == "function" then
        SC.Call.checked("logistics", "cancel-transfer-visual",
            native.cancelVisual, actor, reason or "logistics_cancelled")
    end
    if state then state.transaction = nil end
end

local function cancelTransaction(actor, state, reason)
    local transaction = state and state.transaction or nil
    local service = supervisor()
    local token = transaction and transaction.supervisorToken or nil
    if token and service and type(service.isCurrent) == "function"
        and service.isCurrent(token) and type(service.cancel) == "function" then
        service.cancel(actor, reason or "logistics_cancelled", nil, true)
        if state.transaction == transaction then cleanupTransaction(actor, state, reason) end
        return
    end
    cleanupTransaction(actor, state, reason)
end

local function terminalTransaction(actor, state, succeeded, reason, receipt)
    local transaction = state and state.transaction or nil
    local token = transaction and transaction.supervisorToken or nil
    if transaction and transaction.preparationKey then
        local preparation = Preparation.actors[actor]
        if preparation and preparation.key == transaction.preparationKey then
            preparation.inventoryScan, preparation.auditData = nil, nil
            if succeeded and transaction.kind == "deposit" then
                preparation.lastDeposit = { storage = transaction.storage,
                    container = transaction.destination, owner = transaction.owner }
            end
        end
    end
    if transaction then
        if succeeded == true then
            moveMemory.clear(actor, transaction.kind, transaction.item)
        elseif reason == "field_surplus_retained" then
            moveMemory.note(actor, "field_storage", transaction.item, U().nowMs())
        elseif reason ~= "logistics_unsafe" and reason ~= "overflow_storage_changed"
            and reason ~= "field_drop_context_changed" then
            moveMemory.note(actor, transaction.kind, transaction.item, U().nowMs())
        end
    end
    cleanupTransaction(actor, state, reason)
    if SC.Navigation and type(SC.Navigation.cancel) == "function" then
        SC.Call.checkedUnless("logistics", "terminal-transfer-path", false,
            SC.Navigation.cancel, actor, "logistics_interaction")
    end
    if not transaction or not transaction.tripDrop or states[actor] == state then states[actor] = nil end
    local service = supervisor()
    if token and service then
        if succeeded and type(service.complete) == "function" then
            service.complete(token, reason or "completed", receipt)
        elseif not succeeded and type(service.fail) == "function" then
            service.fail(token, reason or "logistics_failed", receipt)
        end
    end
    return succeeded == true, reason
end

local function markTransactionVerifying(transaction, detail)
    local service = supervisor()
    if service and transaction and transaction.supervisorToken
        and type(service.transition) == "function" then
        service.transition(transaction.supervisorToken, "verifying", detail)
    end
end

local function markTransactionCommitting(transaction)
    local service = supervisor()
    if service and transaction.supervisorToken and type(service.transition) == "function" then
        service.transition(transaction.supervisorToken, "committing", { kind = transaction.kind })
    end
end

local function transactionTargetKey(transaction)
    return tostring(transaction.kind) .. "|" .. tostring(transaction.item)
        .. "|" .. tostring(transaction.destination or transaction.square or "none")
end

local function beginTransaction(actor, state, transaction)
    transaction.phase = transaction.phase or "selected"
    if transaction.kind == "deposit" and transaction.storageCategory == nil then
        transaction.storageCategory = transaction.storage and transaction.storage.category
    end
    state.transaction = transaction
    local service = supervisor()
    if not service or type(service.begin) ~= "function" then return true, "started" end
    local token, reason = service.begin(actor, {
        owner = "logistics", action = "logistics_" .. tostring(transaction.kind),
        -- Preparing an ordered trip outranks routine scavenging and sorting.
        -- Care, survival and external owners retain their higher priorities.
        priority = service.Priority and (transaction.preparationKey
            and service.Priority.TRAVEL or service.Priority.WORK) or 150,
        targetKey = transactionTargetKey(transaction),
        targetLabel = U().itemName(transaction.item), retryCategory = "*",
        requiresVisual = true,
        allowedActions = {
            wear_clothing = true, loot_container = true,
            move_to_base_storage = true,
        },
        metadata = {
            kind = transaction.kind, item = U().itemType(transaction.item),
            preparationKey = transaction.preparationKey,
        },
        onCancel = function(cancelActor, cancelReason)
            cleanupTransaction(cancelActor, state,
                cancelReason or "logistics_cancelled")
            if SC.Navigation and type(SC.Navigation.cancel) == "function" then
                SC.Call.checkedUnless("logistics", "cancel-transfer-path", false,
                    SC.Navigation.cancel, cancelActor, "logistics_interaction")
            end
            return true, cancelReason
        end,
    })
    if not token then
        state.transaction = nil
        if service.containsDeferredStatus and service.containsDeferredStatus(reason) then
            -- Urgent work took the actor this cycle. The transaction was never
            -- started, so clearing it is right; reporting it as a refusal is not.
            return false, "deferred:" .. tostring(reason)
        end
        return false, reason or "action_owner_unavailable"
    end
    transaction.supervisorToken = token
    local reserved, reserveReason = service.reserve(token, transaction.item, "transaction_item")
    if not reserved then
        cleanupTransaction(actor, state, reserveReason)
        service.fail(token, reserveReason or "resource_reserved", {
            kind = transaction.kind, item = U().itemType(transaction.item),
        })
        return false, reserveReason or "resource_reserved"
    end
    if transaction.phase == "approach" and type(service.transition) == "function" then
        service.transition(token, "approaching", { kind = transaction.kind })
    end
    return true, "started"
end

-- A route or native pose can outlive the player's storage mark. Keep the
-- selected row/container/category together, including General/Output fallbacks,
-- rather than committing into whatever purpose that physical shelf has now.
local function depositStorageValid(transaction)
    if transaction.kind ~= "deposit" then return true end
    local base, storage = SC.BaseLife, transaction.storage
    if not base or type(base.storageAcceptsDeposit) ~= "function" then
        return false, "base_storage_changed"
    end
    local accepted, reason = base.storageAcceptsDeposit(storage, transaction.destination)
    if accepted ~= true then return false, reason or "base_storage_changed" end
    if transaction.storageCategory == nil or storage.category ~= transaction.storageCategory then
        return false, "base_storage_changed"
    end
    return true
end

local function stopForInventoryAction(actor)
    if SC.Navigation and type(SC.Navigation.cancel) == "function" then
        SC.Call.checkedUnless("logistics", "inventory-action-path", false,
            SC.Navigation.cancel, actor, "logistics_interaction")
    end
    if SC.NativeActions and type(SC.NativeActions.stopDirect) == "function" then
        SC.Call.checked("logistics", "inventory-action-motion", SC.NativeActions.stopDirect, actor)
    else
        U().stop(actor)
    end
end

local function advanceTransactionVisual(actor, transaction)
    local service = supervisor()
    local token = transaction.supervisorToken
    local visualAction = (transaction.kind == "wear" or transaction.kind == "unwear")
        and "wear_clothing" or "loot_container"
    -- Commit validation can span bounded inventory scan slices. The pose
    -- already completed; waiting for that scan must not replay it.
    if transaction.phase == "commit" then return true, "logistics_action_completed" end
    if transaction.phase == "visual" then
        local status = visualStatus(actor, visualAction)
        if status == "active" then
            if service and token and type(service.progress) == "function" then
                service.progress(token, "visual:active", { action = visualAction })
            end
            return false, "logistics_action_active"
        end
        if status == "completed" then
            if transaction.kind ~= "wear" and transaction.kind ~= "unwear" then clearVisual(actor) end
            if service and token and type(service.markVisualVerified) == "function" then
                service.markVisualVerified(token, { action = visualAction })
            end
            transaction.phase = "commit"
            return true, "logistics_action_completed"
        end
        if status == nil then
            if service and token and type(service.markVisualVerified) == "function" then
                service.markVisualVerified(token, { action = visualAction, tracked = false })
            end
            transaction.phase = "commit"
            return true, "logistics_action_untracked"
        end
        return nil, "logistics_animation_" .. tostring(status)
    end

    stopForInventoryAction(actor)
    local intent = (transaction.kind == "wear" or transaction.kind == "unwear") and {
        action = "wear_clothing", item = transaction.item,
        unwear = transaction.kind == "unwear",
        wearLocation = transaction.record and transaction.record.location,
        durationTicks = 90, supervisorToken = token,
        validate = function()
            local state = states[actor]
            return state and state.transaction == transaction
                and (U().inventoryContains(transaction.source, transaction.item)
                    or U().inventoryContains(U().inventory(actor), transaction.item))
        end,
    } or {
        action = "loot_container", item = transaction.item,
        container = transaction.destination,
        packing = transaction.kind == "pack",
        depositing = transaction.kind == "deposit" or transaction.kind == "drop",
        groundDrop = transaction.kind == "drop",
        durationTicks = 90, supervisorToken = token,
    }
    if service and token and type(service.expectVisual) == "function" then
        service.expectVisual(token, { action = visualAction })
    end
    local animated, reason = U().move(actor, "walk", intent)
    if not animated then
        -- The previous deposit's brief result pause is not a failed transfer.
        -- Keep this untouched transaction and wait for its own native pose.
        if type(reason) == "string" and reason:sub(1, 14) == "action_pacing:" then
            return false, reason
        end
        return nil, reason or "logistics_action_rejected"
    end
    if SC.NativeActions and type(SC.NativeActions.visualToken) == "function" then
        transaction.visualToken = SC.NativeActions.visualToken(actor, visualAction)
    end
    local status = visualStatus(actor, visualAction)
    if status == "active" then
        transaction.phase = "visual"
        if service and token and type(service.transition) == "function" then
            service.transition(token, "animating", { action = visualAction })
        end
        return false, "logistics_action_active"
    end
    if status == "completed" then
        if transaction.kind ~= "wear" and transaction.kind ~= "unwear" then clearVisual(actor) end
    elseif status ~= nil then return nil, "logistics_animation_" .. tostring(status) end
    if service and token and type(service.markVisualVerified) == "function" then
        service.markVisualVerified(token, { action = visualAction, tracked = status ~= nil })
    end
    transaction.phase = "commit"
    return true, "logistics_action_completed"
end

local function executeTransaction(actor, state)
    local transaction = state and state.transaction or nil
    if not transaction then return false, "logistics_transaction_missing" end
    if not U().inventoryContains(transaction.source, transaction.item) then
        return terminalTransaction(actor, state, false, "logistics_source_changed", {
            kind = transaction.kind,
        })
    end
    if transaction.kind == "unwear" and not Preparation.removableMask(actor, transaction.item) then
        return terminalTransaction(actor, state, false, "manual_mask_cleanup_protected")
    end
    if transaction.kind == "pack" and transaction.bag
        and (not U().inventoryContains(U().inventory(actor), transaction.bag)
            or not Preparation.bagEquipped(actor, transaction.bag, transaction.allowHeldBag ~= false)) then
        return terminalTransaction(actor, state, false, "packing_bag_changed")
    end
    -- Work may claim an item after inventory selection but before this move
    -- commits. Recheck ownership before packing, dropping or shelving it.
    if (transaction.kind == "drop" or transaction.kind == "deposit"
            or transaction.kind == "pack")
        and not transaction.tripDrop and isProtected(actor, transaction.item,
            transaction.kind == "deposit" and transaction.keptHarvest == true,
            transaction.kind == "deposit" and transaction.baseReturnStock == true) then
        return terminalTransaction(actor, state, false, "logistics_item_reserved", {
            kind = transaction.kind,
        })
    end
    if transaction.kind == "deposit" then
        local atStorage = U().directInteractionAccess(actor, transaction.owner)
        if atStorage ~= true then
            return terminalTransaction(actor, state, false,
                "logistics_storage_contact_lost", { kind = transaction.kind })
        end
    end
    local ready, reason = advanceTransactionVisual(actor, transaction)
    if ready == false then return true, reason end
    if ready == nil then
        return terminalTransaction(actor, state, false, reason, {
            kind = transaction.kind,
        })
    end

    if transaction.kind == "unwear" then
        if not Preparation.removableMask(actor, transaction.item) then
            return terminalTransaction(actor, state, false, "manual_mask_cleanup_protected")
        end
        markTransactionCommitting(transaction)
        local removed
        if SC.NativeVisualActions and type(SC.NativeVisualActions.commitClothingVisual) == "function" then
            removed = SC.NativeVisualActions.commitClothingVisual(actor, transaction.visualToken, transaction.item, true)
        else
            local ignored
            ignored, removed = U().call(actor, "removeWornItem", transaction.item, false)
        end
        local verified = removed and not isWorn(actor, transaction.item)
            and U().inventoryContains(transaction.source, transaction.item)
        markTransactionVerifying(transaction, { kind = transaction.kind })
        U().call(actor, "resetModelNextFrame")
        if type(triggerEvent) == "function" then pcall(triggerEvent, "OnClothingUpdated", actor) end
        return terminalTransaction(actor, state, verified == true,
            verified and "manual_mask_removed" or "manual_mask_remove_failed")
    end

    if transaction.kind == "wear" then
        markTransactionCommitting(transaction)
        local equipped, equipReason = commitWearable(actor, transaction.record, transaction)
        markTransactionVerifying(transaction, { kind = transaction.kind })
        if equipped and SC.NativeActions and type(SC.NativeActions.noteResult) == "function" then
            SC.NativeActions.noteResult(actor, "wear_equipment", "equipped", {
                kind = "long",
            })
        end
        local resultReason = equipped == true and "wearable_equipped"
            or equipReason or "wearable_equip_failed"
        return terminalTransaction(actor, state, equipped == true, resultReason, {
            worn = equipped == true, item = U().itemType(transaction.item),
        })
    end

    if transaction.kind == "drop" then
        if transaction.tripDrop then
            local allowed, why = transaction.tripDrop()
            if not allowed then return terminalTransaction(actor, state, false, why) end
        end
        if transaction.overflowZoneId then
            if not SC.FloorSort.canDropOverflow(actor, transaction.overflowZoneId, transaction.square) then
                return terminalTransaction(actor, state, false, "camp_overflow_unavailable")
            end
            local _, _, _, full = storageFor(actor, transaction.item,
                transaction.category, transaction.dedicatedOnly)
            if not full then
                return terminalTransaction(actor, state, false, "overflow_storage_changed")
            end
        end
        local fieldShedding = transaction.loadBalance and Preparation.ordinaryFieldFollower(actor)
        local beforeWeight
        if transaction.fieldShedding and not fieldShedding then
            return terminalTransaction(actor, state, false, "field_drop_context_changed")
        end
        if fieldShedding then
            local excessive
            excessive, beforeWeight = Preparation.fieldHardLoad(actor, transaction.fieldCargoWeight)
            if not excessive then
                return terminalTransaction(actor, state, false, "field_surplus_retained")
            end
            -- The audit's cargo adjustment is only authoritative for the
            -- selected inventory. Replan if it may have changed under us.
            if transaction.fieldCargoWeight > 0 and transaction.fieldInventoryRevision ~= nil
                and transaction.fieldInventoryRevision ~= inventoryRevision(actor) then
                return terminalTransaction(actor, state, false, "logistics_inventory_changed")
            end
        end
        markTransactionCommitting(transaction)
        local dropped, worldOrReason = U().dropItem(transaction.source,
            transaction.square, transaction.item, 0.5, 0.5, 0, transaction.tripDrop ~= nil)
        if transaction.tripDrop then
            local wrapper = U().call(transaction.item, "getWorldItem")
            local container, readable = U().call(transaction.item, "getContainer")
            dropped = wrapper ~= nil and U().call(wrapper, "getItem") == transaction.item
                and readable and container == nil
                and U().worldItemPresent(transaction.square, wrapper) == true
                and U().containerContainsIdentity(transaction.source, transaction.item) == false
            if not dropped then worldOrReason = "camp_overflow_unverified" end
        elseif dropped and transaction.overflowZoneId then
            dropped = U().worldItemPresent(transaction.square, worldOrReason) == true
                and U().inventoryContains(transaction.source, transaction.item) == false
            if not dropped then worldOrReason = "camp_overflow_unverified" end
        end
        markTransactionVerifying(transaction, { kind = transaction.kind })
        if dropped and fieldShedding and U().worldItemPresent(transaction.square, worldOrReason) == true
            and U().inventoryContains(transaction.source, transaction.item) == false then
            Logistics.noteFieldLootDrop(actor, transaction.item, nil, "load_balance_drop",
                beforeWeight, (U().inventoryLoad(actor)))
        end
        if dropped and SC.NativeActions and type(SC.NativeActions.noteResult) == "function" then
            SC.NativeActions.noteResult(actor, "logistics_drop", "completed")
        end
        local resultReason = dropped == true and "surplus_dropped"
            or type(worldOrReason) == "string" and worldOrReason or "surplus_drop_failed"
        return terminalTransaction(actor, state, dropped == true, resultReason, {
            dropped = dropped == true, item = U().itemType(transaction.item),
        })
    end
    -- Capacity or item restrictions can change while the transfer pose runs.
    if (transaction.kind == "pack" or transaction.kind == "repack") and transaction.bag
        and (not U().inventoryContains(U().inventory(actor), transaction.bag)
            or not Preparation.bagEquipped(actor, transaction.bag, transaction.allowHeldBag ~= false)) then
        return terminalTransaction(actor, state, false, "packing_bag_changed")
    end
    if transaction.preparationKey then
        local valid, validationReason = Preparation.validTransfer(actor, transaction)
        if valid == nil then return true, validationReason or "loadout_inventory_pending" end
        if valid ~= true then
            return terminalTransaction(actor, state, false, validationReason or "loadout_transfer_changed")
        end
    end
    local validStorage, storageReason = depositStorageValid(transaction)
    if not validStorage then
        return terminalTransaction(actor, state, false, storageReason)
    end
    if U().canRemoveFromContainer then
        local removable, removalReason = U().canRemoveFromContainer(
            transaction.source, actor, transaction.item)
        if not removable then return terminalTransaction(actor, state, false, removalReason) end
    end
    local room, capacityReason = U().containerHasRoom(
        transaction.destination, actor, transaction.item)
    if room ~= true then
        return terminalTransaction(actor, state, false, capacityReason, {
            kind = transaction.kind,
        })
    end
    markTransactionCommitting(transaction)
    local transferred, transferReason = U().transferItemVerified(
        transaction.source, transaction.destination, transaction.item)
    markTransactionVerifying(transaction, { kind = transaction.kind })
    if transferred then
        if transaction.kind == "deposit" then
            local data = select(1, U().call(transaction.item, "getModData"))
            if type(data) == "table" then data.LF_BaseReturnOwner = nil end
            if type(data) == "table" and type(data.SC_BookLoan) == "table"
                and data.SC_BookLoan.finished == true then
                data.SC_BookLoan = nil
            end
            if transaction.keptHarvest == true and type(data) == "table" then
                data.LF_FieldCarryWorker = nil
            end
        end
        if SC.NativeActions and type(SC.NativeActions.noteResult) == "function" then
            SC.NativeActions.noteResult(actor, "logistics_" .. tostring(transaction.kind),
                "completed")
        end
        return terminalTransaction(actor, state, true,
            transaction.kind == "pack" and "item_packed" or "surplus_stored", {
                sourceEmpty = not U().inventoryContains(transaction.source, transaction.item),
                destinationContains = U().inventoryContains(
                    transaction.destination, transaction.item),
            })
    end
    return terminalTransaction(actor, state, false,
        transferReason or (transaction.kind == "pack"
            and "bag_pack_failed" or "logistics_deposit_failed"), {
                kind = transaction.kind,
            })
end

local function approachTransaction(actor, state, snapshot)
    local transaction = state and state.transaction or nil
    if not transaction or transaction.phase ~= "approach" then return nil end
    if transaction.preparationKey then
        local preparation = Preparation.actors[actor]
        local expired = preparation and (transaction.kind == "deposit" and Preparation.stagingExpired(preparation)
            or transaction.kind == "withdraw" and Preparation.supplyExpired(preparation, transaction.supplyPurpose))
        if expired then
            -- Nothing has entered its native pose or transfer yet. Keep the
            -- item, release this approach, then reassess the real cargo room.
            local reason = transaction.kind == "deposit" and "loadout_stashing_deferred" or "loadout_supplies_deferred"
            cancelTransaction(actor, state, reason)
            preparation.destinationState = nil
            return Preparation.pending(preparation, "assessing", reason)
        end
    end
    local validStorage, storageReason = depositStorageValid(transaction)
    if not validStorage then
        return terminalTransaction(actor, state, false, storageReason)
    end
    local atStorage, targets, accessReason = U().directInteractionAccess(
        actor, transaction.owner, { snapshot = snapshot })
    if atStorage == true then
        stopForInventoryAction(actor)
        transaction.phase = "selected"
        local service = supervisor()
        if service and transaction.supervisorToken and type(service.transition) == "function" then
            service.transition(transaction.supervisorToken, "settling", {
                kind = transaction.kind,
            })
        end
        return executeTransaction(actor, state)
    end
    local preparation = transaction.preparationKey and Preparation.actors[actor]
    if preparation and preparation.requirements.expedition and Preparation.tripSupplies[transaction.supplyPurpose] then
        return terminalTransaction(actor, state, false, "loadout_supplies_deferred")
    end
    if transaction.preparationKey and transaction.kind == "deposit" then
        local preparation = Preparation.actors[actor]
        local x, y, z = U().position(actor)
        local now, progress = U().nowMs(), transaction.approachProgress
        if x ~= nil and (not progress or now < progress.at or math.abs((z or 0)-(progress.z or 0)) >= 0.25
            or (x-progress.x)^2+(y-progress.y)^2 >= 0.0625) then
            progress = { x = x, y = y, z = z, at = now }
            transaction.approachProgress = progress
        end
        -- Surplus stashing is optional. Search expansions are not physical
        -- progress: a stationary crowd must not pin departure indefinitely.
        if preparation and progress and now-progress.at >= 15000 then
            preparation.skipped[transaction.item] = true
            preparation.unreachableStorages = preparation.unreachableStorages or {}
            if transaction.storage and transaction.storage.id then preparation.unreachableStorages[transaction.storage.id] = true end
            Preparation.warn(preparation, "loadout_storage_unreachable")
            cancelTransaction(actor, state, "loadout_storage_unreachable")
            preparation.destinationState = nil
            return Preparation.pending(preparation, "assessing", "loadout_storage_unreachable")
        end
    end
    if accessReason == "no_interaction_targets" then
        return terminalTransaction(actor, state, false,
            accessReason, { kind = transaction.kind })
    end
    if not SC.Navigation or type(SC.Navigation.requestAny) ~= "function" then
        return terminalTransaction(actor, state, false,
            "logistics_navigation_unavailable", { kind = transaction.kind })
    end
    local accepted, reason = SC.Navigation.requestAny(actor, targets, "walk", {
        action = "move_to_base_storage", container = transaction.destination,
        item = transaction.item, object = transaction.owner, snapshot = snapshot,
        logistics = true, arrivalDistance = 0.35, requireSameSquare = true,
        continuousApproach = true,
        supervisorToken = transaction.supervisorToken,
        interactionRouteReceipt = state.interactionRouteReceipt,
        interactionRouteOwner = state,
        nativeNearest = state.depositNativeRoute == true,
        workCampOnly = transaction.tripDrop ~= nil or nil,
        workReach = transaction.tripDrop ~= nil or nil,
    })
    local service = supervisor()
    if service and transaction.supervisorToken and type(service.progress) == "function" then
        service.progress(transaction.supervisorToken, "approach:" .. tostring(reason), {
            navigation = reason,
        })
    end
    local terminalNavigation = not accepted and (string.find(
        tostring(reason or ""), "recovery_exhausted:", 1, true) == 1
        or string.find(tostring(reason or ""), "actor_state_timeout:", 1, true) == 1)
    if terminalNavigation then
        return terminalTransaction(actor, state, false, reason, {
            kind = transaction.kind, navigation = reason,
        })
    end
    return accepted, reason or "approaching_storage"
end

-- An expedition has its own exact receipt and supplies the commit check.
-- Use the same owned timed transfer and native drop as routine logistics.
function Logistics.dropTripCargo(actor, state, item, source, destination, validate)
    if state.transaction and (state.transaction.item ~= item or state.transaction.source ~= source) then
        cancelTransaction(actor, state, "logistics_source_changed")
        return false, "logistics_source_changed"
    end
    if not state.transaction then
        local started, why = beginTransaction(actor, state, {
            kind = "drop", item = item, source = source, destination = source,
            owner = destination.square, square = destination.square, phase = "approach",
            tripDrop = validate,
        })
        if not started then return false, why end
    end
    if state.transaction.phase == "approach" then
        local handled, why = approachTransaction(actor, state)
        if not handled and state.transaction then cancelTransaction(actor, state, why) end
        return handled, why
    end
    return executeTransaction(actor, state)
end

function Logistics.cancelTripDrop(actor, state, reason)
    if state.transaction then cancelTransaction(actor, state, reason) end
end

function Preparation.free(container, actor)
    local free = tonumber((select(1, U().call(container, "getFreeCapacity", actor))))
    if free then return math.max(0, free) end
    local capacity = tonumber((select(1, U().call(container, "getEffectiveCapacity", actor))))
        or tonumber((select(1, U().call(container, "getCapacity"))))
    local weight = tonumber((select(1, U().call(container, "getCapacityWeight"))))
    return capacity and weight and math.max(0, capacity - weight) or 0
end

function Preparation.inventory(actor, preparation)
    if preparation.auditData then return Logistics.audit(actor, preparation.auditData) end
    local root = U().inventory(actor)
    if not root then return nil, "loadout_inventory_unavailable" end
    local scan = preparation.inventoryScan
    if not scan or scan.root ~= root then
        scan = { root = root, queue = { { container = root, index = 0 } }, cursor = 1,
            seen = { [root] = true }, items = {}, counts = {}, gearCounts = {}, cargoWeight = 0 }
        preparation.inventoryScan = scan
    end
    local inspected = 0
    while scan.cursor <= #scan.queue and inspected < 80 do
        local node = scan.queue[scan.cursor]
        local items, readable = U().call(node.container, "getItems")
        if not readable and type(node.container) == "table" then items = node.container.items end
        if items == nil then return nil, "loadout_inventory_unreadable" end
        local size = U().listSize(items)
        if node.size ~= nil and node.size ~= size then preparation.inventoryScan = nil return nil end
        node.size = size
        if node.bag and (not U().inventoryContains(node.parent, node.bag)
            or select(1, nestedInventory(node.bag)) ~= node.container) then
            preparation.inventoryScan = nil
            return nil
        end
        if node.index >= size then scan.cursor = scan.cursor + 1
        else
            if #scan.items >= 4096 then return nil, "loadout_inventory_scan_limit" end
            local item = U().listGet(items, node.index)
            node.index, inspected = node.index + 1, inspected + 1
            if item then
                local category = Logistics.itemCategory(item)
                scan.items[#scan.items + 1] = { item = item, source = node.container, category = category }
                scan.counts[category] = (scan.counts[category] or 0) + 1
                if workCargo(actor, item) then scan.cargoWeight = scan.cargoWeight + carriedWeight(item, node.container, root)
                else scan.gearCounts[category] = (scan.gearCounts[category] or 0) + 1 end
                local nested = select(1, nestedInventory(item))
                if nested and not scan.seen[nested] then
                    if #scan.queue >= 128 then return nil, "loadout_container_scan_limit" end
                    scan.seen[nested] = true
                    scan.queue[#scan.queue + 1] = { container = nested, bag = item, parent = node.container, index = 0 }
                end
            end
        end
    end
    if scan.cursor <= #scan.queue then return nil end
    -- Containers changed during assessment are rescanned before any decision.
    for _, node in ipairs(scan.queue) do
        local items = select(1, U().call(node.container, "getItems"))
        if items == nil and type(node.container) == "table" then items = node.container.items end
        if items == nil or U().listSize(items) ~= node.size
            or node.bag and not U().inventoryContains(node.parent, node.bag) then
            preparation.inventoryScan = nil
            return nil
        end
    end
    preparation.auditData, preparation.inventoryScan = scan, nil
    return Logistics.audit(actor, scan)
end

function Preparation.matches(item, requirement)
    if select(1, U().call(item, "isBroken")) == true then return false end
    local condition = select(1, U().call(item, "getCondition"))
    if type(condition) == "number" and condition <= 0 then return false end
    if type(requirement) == "string" then
        return U().itemType(item) == requirement or U().itemHasTag(item, requirement)
    end
    return type(requirement) == "table" and (requirement.itemType
        and U().itemType(item) == requirement.itemType
        or requirement.tag and U().itemHasTag(item, requirement.tag)) or false
end

function Preparation.camp(actor, requirements)
    if requirements.allowCampStaging ~= true and requirements.atCamp ~= true
        or requirements.allowCampStaging == false or requirements.atCamp == false
        or not SC.BaseLife or not SC.BaseLife.isInside or SC.BaseLife.isInside(actor) ~= true then return false end
    local base = SC.BaseLife.active and SC.BaseLife.active()
    local wanted = requirements.originCampId or requirements.camp
    if type(wanted) == "table" then wanted = wanted.id end
    return base ~= nil and (wanted == nil or base.id == wanted)
end

function Preparation.warn(preparation, warning)
    preparation.warningSet = preparation.warningSet or {}
    if not preparation.warningSet[warning] and #preparation.warnings < 12 then
        preparation.warningSet[warning] = true
        preparation.warnings[#preparation.warnings + 1] = warning
    end
end

function Preparation.foodTier(item)
    local tier = SC.Needs and (SC.Needs.lootTier or SC.Needs.foodTier)
    return type(tier) == "function" and tier(item) or 2
end

-- Departure keeps one portable basic of each kind. Camp-duty stock targets
-- remain with the ordinary logistics and return-restock routines.
Preparation.tripSupplies = { food = 1, water = 1, medicine = 1 }

function Preparation.minimums(actor, requirements)
    return requirements.expedition and Preparation.tripSupplies or Logistics.roleMinimums(actor)
end

function Preparation.itemLoad(item)
    local weight = select(1, U().call(item, "getUnequippedWeight"))
    if type(weight) == "number" and weight >= 0 and weight < math.huge then return weight end
    return U().itemWeight(item)
end

function Preparation.kit(actor, audit, requirements)
    local keep, tools, missing, exact = {}, {}, {}, {}
    if not requirements.expedition and Logistics.roleOf(actor)=="medic" then
        local facts=SC.MedicKit.view(actor,audit)
        local dressings=0
        for _,record in ipairs(audit.items) do
            if SC.MedicKit.retained(actor,record.item,record.source) or record.item==facts.splintItem then keep[record.item]=true end
            if SC.Medical and SC.Medical.dressingRank and SC.Medical.dressingRank(record.item,false)
                and dressings<9 then keep[record.item]=true dressings=dressings+1 end
        end
    end
    local supplied = requirements.keepItems or {}
    local hasSupplied = false
    for _ in pairs(supplied) do hasSupplied = true break end
    if hasSupplied then for _, record in ipairs(audit.items) do
        local itemId = U().itemStableId(record.item, false)
        if itemId and (supplied[itemId] == true) then keep[record.item] = true end
        for _, wanted in ipairs(supplied) do
            if itemId ~= nil and tostring(itemId) == tostring(wanted) then keep[record.item] = true end
        end
        if keep[record.item] then exact[#exact + 1] = { item = record.item, source = record.source } end
    end
    end
    local minima = Preparation.minimums(actor, requirements)
    local counts, foods = {}, { {}, {}, {} }
    local tripKit = requirements.expedition and {}
    for _, record in ipairs(audit.items) do
        local category = record.category
        local safe = category ~= "food" or not SC.Needs or not SC.Needs.isSafeFoodItem
            or SC.Needs.isSafeFoodItem(record.item)
        safe = safe and (category ~= "water" or not SC.Needs or not SC.Needs.isSafeWaterItem
            or SC.Needs.isSafeWaterItem(record.item))
        if safe and (category == "food" or category == "water" or category == "medicine") then
            counts[category] = (counts[category] or 0) + 1
            if tripKit then
                local weight = Preparation.itemLoad(record.item)
                if not tripKit[category] or weight < tripKit[category].weight then
                    tripKit[category] = { item = record.item, weight = weight }
                end
            elseif category == "food" then
                local tier = Preparation.foodTier(record.item)
                foods[tier][#foods[tier] + 1] = record.item
            elseif counts[category] <= (tonumber(minima[category]) or 0) then keep[record.item] = true end
        end
    end
    if tripKit then for _, entry in pairs(tripKit) do keep[entry.item] = true end end
    local neededFood = tonumber(minima.food) or 0
    for _, tier in ipairs(foods) do
        for _, item in ipairs(tier) do
            if neededFood > 0 then keep[item], neededFood = true, neededFood - 1 end
        end
    end
    for _, wanted in ipairs(requirements.requiredTools or {}) do
        local needed = type(wanted) == "table" and math.max(1, tonumber(wanted.count) or 1) or 1
        for _, record in ipairs(audit.items) do
            if needed > 0 and Preparation.matches(record.item, wanted) then
                keep[record.item], tools[record.item] = true, true
                needed = needed - 1
            end
        end
        if needed > 0 then missing[#missing + 1] = wanted end
    end
    local preferred
    if SC.Combat and type(SC.Combat.preferredWeapon) == "function" then
        local actorData = select(1, U().call(actor, "getModData"))
        local preference = type(actorData) == "table" and actorData.SC_WeaponPriority or "best"
        local ok, item = pcall(SC.Combat.preferredWeapon, actor, preference)
        if ok then preferred = item end
    end
    local weapons = {}
    if preferred then keep[preferred], weapons[#weapons + 1] = true, preferred end
    for _, record in ipairs(audit.items) do
        if #weapons < 2 and record.item ~= preferred and record.category == "weapon" then
            local usable = SC.Combat and type(SC.Combat.weaponOperational) == "function"
                and SC.Combat.weaponOperational(actor, record.item)
            if usable then keep[record.item], weapons[#weapons + 1] = true, record.item end
        end
    end
    for _, weapon in ipairs(weapons) do
        local ammo = select(1, U().call(weapon, "getAmmoType"))
        ammo = select(1, U().call(ammo, "getItemKey")) or ammo
        local magazine = select(1, U().call(weapon, "getMagazineType"))
        for _, record in ipairs(audit.items) do
            local kind = lower(U().itemType(record.item))
            local tail = string.match(kind, "[^%.:]+$")
            for _, wanted in ipairs({ tostring(ammo or ""), tostring(magazine or "") }) do
                if wanted ~= "" and tail == string.match(lower(wanted), "[^%.:]+$") then keep[record.item] = true end
            end
        end
    end
    return keep, tools, missing, counts, exact
end

function Preparation.bags(actor, audit, requirements, tools)
    local result = { { container = audit.inventory, factor = 1 } }
    local held = requirements.allowHeldBag == true
    for item in pairs(tools or {}) do
        if select(1, U().call(item, "isTwoHandWeapon")) == true then held = false end
    end
    for _, record in ipairs(audit.items) do
        local nested = select(1, nestedInventory(record.item))
        if nested and record.source == audit.inventory
            and Preparation.bagEquipped(actor, record.item, held) then
            local reduction = tonumber((select(1, U().call(record.item, "getWeightReduction")))) or 0
            result[#result + 1] = { container = nested, item = record.item,
                factor = 1 - U().clamp(reduction, 0, 100) / 100 }
        end
    end
    table.sort(result, function(a, b)
        if a.factor ~= b.factor then return a.factor < b.factor end
        return tostring(a.item or a.container) < tostring(b.item or b.container)
    end)
    return result, held
end

function Preparation.cargoFits(assessment, free, factor, addedWeight)
    local raw = assessment.cargoWeight
    local effective = assessment.cargoEffective or raw * factor
    local load = (assessment.plannedCarryWeight or 0) + addedWeight
    return assessment.capacityKnown and free + 0.000001 >= raw
        and load + effective <= assessment.carryCapacity + 0.000001
        and load + raw <= assessment.physicalCapacity + 0.000001
end

function Preparation.provisionsFit(actor, preparation, row, item)
    local assessment = preparation.assessment
    if not assessment.cargoReady then return false end
    local owner = SC.BaseLife.resolveObject(row)
    if not owner or U().distance(actor, owner) > 2
        or U().directInteractionAccess(actor, owner) ~= true then return false end
    local added = Preparation.itemLoad(item)
    for _, bag in ipairs(assessment.bags) do
        -- Withdrawal lands in the main inventory. Budget its whole weight
        -- before trusting the cargo space in a worn or held bag.
        local free = bag.free - (bag.id == "inventory" and added or 0)
        if Preparation.cargoFits(assessment, free, bag.factor, added) then return true end
    end
    return false
end

function Preparation.assess(actor, preparation, audit, tools)
    local requirements = preparation.requirements
    local cargo = type(requirements.cargo) == "table" and requirements.cargo or {}
    local raw = math.max(0, tonumber(requirements.cargoRaw or requirements.cargoWeight or cargo.weight) or 0)
    local effective = tonumber(requirements.cargoEffective)
    local bags, held = Preparation.bags(actor, audit, requirements, tools)
    local actual = U().carryLoad(actor)
    local weight, maximum, _, _, delta = U().projectedCarryLoad(actor, held)
    local known = type(weight) == "number" and type(maximum) == "number" and maximum > 0
    local planned = weight
    weight, maximum = tonumber(weight) or 0, tonumber(maximum) or 0
    local assessment = { key = preparation.key, stage = preparation.stage, reason = preparation.reason,
        ready = false, cargoReady = false, carryWeight = actual, actualCarryWeight = actual,
        plannedCarryWeight = planned, carryCapacity = maximum,
        physicalCapacity = audit.capacity, rawFree = 0,
        rootFree = math.max(0, Preparation.free(audit.inventory, actor) - (delta or 0)),
        bags = {}, warnings = preparation.warnings, cargoWeight = raw, cargoEffective = effective,
        cargoDeficit = { raw = raw, effective = 0 }, capacityKnown = known }
    local deficitScore
    for _, bag in ipairs(bags) do
        local free = Preparation.free(bag.container, actor)
        if bag.container == audit.inventory then free = assessment.rootFree end
        local contents = tonumber((select(1, U().call(bag.container, "getContentsWeight"))))
            or tonumber((select(1, U().call(bag.container, "getCapacityWeight")))) or 0
        local capacity = tonumber((select(1, U().call(bag.container, "getEffectiveCapacity", actor))))
            or contents + free
        assessment.rawFree = math.max(assessment.rawFree, free)
        if #assessment.bags < 8 then assessment.bags[#assessment.bags + 1] = {
            -- Reporting is read-only; ordinary bags need no persistent token.
            id = bag.item and (U().itemStableId(bag.item, false) or "bag:" .. tostring(bag.item)) or "inventory",
            name = bag.item and U().itemName(bag.item) or "Inventory",
            weight = contents, capacity = capacity, free = free, factor = bag.factor,
        } end
        local rawDeficit = math.max(0, raw - free, raw - assessment.rootFree)
        local effectiveDeficit = math.max(0, weight + (effective or raw * bag.factor) - maximum)
        if deficitScore == nil or rawDeficit + effectiveDeficit < deficitScore then
            assessment.cargoDeficit = { raw = rawDeficit, effective = effectiveDeficit }
            deficitScore = rawDeficit + effectiveDeficit
        end
        if Preparation.cargoFits(assessment, free, bag.factor, 0) then
            assessment.cargoReady = true
            if raw > 0 and not assessment.cargoBagId then
                assessment.cargoBagId = bag.item and (U().itemStableId(bag.item, false)
                    or "bag:" .. tostring(bag.item)) or "inventory"
                assessment.cargoBagName = bag.item and U().itemName(bag.item) or nil
            end
        end
    end
    preparation.assessment, preparation.rawReserve, preparation.allowHeld = assessment, raw, held
    preparation.lastAudit = audit
    preparation.tools = tools
    preparation.auditProof = Preparation.fingerprint(actor, preparation)
    return assessment
end

-- Compare bounded native identities and capacity values, without rerunning
-- role, equipment or storage selection on every ready-member probe.
function Preparation.fingerprint(actor, preparation)
    local audit = preparation.lastAudit
    if not audit then return nil end
    local weight, maximum = U().carryLoad(actor)
    local parts = { tostring(U().inventory(actor)), tostring(weight), tostring(maximum),
        tostring(select(1, U().call(actor, "getPrimaryHandItem"))),
        tostring(select(1, U().call(actor, "getSecondaryHandItem"))),
        tostring(Preparation.camp(actor, preparation.requirements)),
        tostring(preparation.requirements.cargoRaw or preparation.requirements.cargoWeight),
        tostring(preparation.requirements.cargoEffective) }
    local seen = {}
    for _, record in ipairs(audit.items) do
        local container = record.source
        if container and not seen[container] then
            seen[container] = true
            local items = select(1, U().call(container, "getItems"))
            if items == nil and type(container) == "table" then items = container.items end
            local count = items and U().listSize(items) or 0
            parts[#parts + 1] = tostring(container) .. ":" .. tostring(count)
                .. ":" .. tostring(Preparation.free(container, actor))
        end
    end
    for _, node in ipairs(preparation.auditData and preparation.auditData.queue or {}) do
        if node.bag then parts[#parts + 1] = tostring(U().inventoryContains(node.parent, node.bag)) end
    end
    for item in pairs(preparation.tools or {}) do
        local source = select(1, U().call(item, "getContainer"))
        parts[#parts + 1] = tostring(item) .. ":" .. tostring(source)
            .. ":" .. tostring(select(1, U().call(item, "isBroken")))
    end
    for _, record in ipairs(preparation.exactKeep or {}) do
        parts[#parts + 1] = tostring(record.item) .. ":" .. tostring(select(1, U().call(record.item, "getContainer")))
            .. ":" .. tostring(U().inventoryContains(record.source, record.item))
    end
    if SC.InventoryIndex and type(SC.InventoryIndex.version) == "function" then
        parts[#parts + 1] = tostring(SC.InventoryIndex.version(actor))
    end
    -- Empty root inventories still need an identity/count/weight proof.
    local rootItems = select(1, U().call(U().inventory(actor), "getItems"))
    parts[#parts + 1] = tostring(rootItems and U().listSize(rootItems) or 0)
    return table.concat(parts, "|")
end

function Preparation.finish(preparation, ready, reason)
    preparation.ready, preparation.blocked, preparation.reason = ready, ready ~= true, reason
    preparation.stage = ready and "ready" or "blocked"
    local assessment = preparation.assessment or {}
    assessment.stage, assessment.reason, assessment.ready = preparation.stage, reason, ready
    preparation.assessment = assessment
    if ready then preparation.fingerprint = Preparation.fingerprint(preparation.actor, preparation) end
    return false, reason, ready, assessment
end

function Preparation.pending(preparation, stage, reason)
    preparation.stage, preparation.reason = stage, reason
    preparation.assessment.stage, preparation.assessment.reason = stage, reason
    return true, reason, false, preparation.assessment
end

function Preparation.stagingExpired(preparation)
    local started, current = preparation.stagingStartedAt, U().nowMs()
    if started == nil then return false end
    if current < started then preparation.stagingStartedAt = current; return false end
    if current - started < 30000 then return false end
    Preparation.warn(preparation, "loadout_stashing_deferred")
    return true
end

function Preparation.supplyExpired(preparation, purpose)
    -- Required tools keep their own preparation/failure rules. Role stock
    -- top-ups and an optional bag upgrade must not hold the entire crew.
    if purpose == nil or purpose == "tool" then return false end
    local started = preparation.supplyStartedAt and preparation.supplyStartedAt[purpose]
    if started == nil then return false end
    local current = U().nowMs()
    if current < started then preparation.supplyStartedAt[purpose] = current; return false end
    if current - started < 30000 then return false end
    preparation.completedSupplies[purpose] = true
    if preparation.scan and preparation.scan.purpose == purpose then preparation.scan = nil end
    Preparation.warn(preparation, "loadout_supplies_deferred")
    return true
end

function Preparation.surplus(actor, preparation, audit, keep)
    local previous, base = preparation.lastDeposit, SC.BaseLife
    local storage = previous and previous.storage
    local nearby = storage and storage.deposits ~= false
        and base.storage(storage.id) == storage
        and base.resolveContainer(storage) == previous.container
        and U().distance(actor, previous.owner or previous.container) <= 2
        and U().directInteractionAccess(actor, previous.owner) == true
    local preferred, others = {}, {}
    local weights = preparation.requirements.expedition and {}
    for _, record in ipairs(audit.items) do
        if not keep[record.item] and not isProtected(actor, record.item)
            and not preparation.skipped[record.item] then
            if weights then weights[record] = Preparation.itemLoad(record.item) end
            -- Finish a shelf visit before choosing another route. Only use
            -- the item's preferred category; convenience cannot demote food,
            -- medicine or valuables into general storage.
            if nearby and depositCategory(record.item, record.category) == storage.category
                and U().containerHasRoom(previous.container, actor, record.item) == true then
                preferred[#preferred + 1] = record
            else
                others[#others + 1] = record
            end
        end
    end
    if weights then
        local function heaviest(a, b) return weights[a] > weights[b] end
        table.sort(preferred, heaviest)
        table.sort(others, heaviest)
    end
    local preferredCount = #preferred
    for _, record in ipairs(others) do preferred[#preferred + 1] = record end
    return preferred, previous, preferredCount
end

function Logistics.preparationStatus(actor, key)
    local preparation = actor and Preparation.actors[actor]
    if preparation and (key == nil or preparation.key == key) then return preparation.assessment end
end

function Logistics.resetPreparation(actor, key, reason)
    local preparation = actor and Preparation.actors[actor]
    if not preparation or key ~= nil and preparation.key ~= key then return true end
    local state = states[actor]
    if state and state.transaction and state.transaction.preparationKey == preparation.key then
        local released, why = Logistics.yieldToWork(actor)
        if released ~= true then return false, why end
    end
    Preparation.actors[actor] = nil
    return true, reason or "loadout_preparation_reset"
end

-- Cancellation and gear handoffs may finish one already-owned inventory
-- action. This entry point never selects another item or starts another scan.
function Logistics.settlePreparation(actor, key, runtime)
    local preparation = actor and Preparation.actors[actor]
    if not preparation or key ~= nil and preparation.key ~= key then return false, "loadout_settled", true end
    local state = states[actor]
    local transaction = state and state.transaction
    if not transaction then return false, "loadout_settled", true end
    if transaction.preparationKey ~= preparation.key then return false, "loadout_inventory_pending", false end
    local safe, snapshot = safeToManage(actor, runtime)
    if not safe then return false, "loadout_unsafe", false end
    local service = supervisor()
    if service and service.update then service.update(actor) end
    if state.transaction ~= transaction then return false, "loadout_action_cancelled", true end
    local handled, reason
    if transaction.phase == "approach" then handled, reason = approachTransaction(actor, state, snapshot)
    else handled, reason = executeTransaction(actor, state) end
    return handled, reason, not (states[actor] and states[actor].transaction)
end

function Preparation.validTransfer(actor, transaction)
    local preparation = Preparation.actors[actor]
    if not preparation or preparation.key ~= transaction.preparationKey then return false end
    -- Weight, carrying limits and cache versions may change while walking to
    -- storage or playing the transfer pose. They invalidate the cached audit,
    -- not the exact transfer. Reconcile in bounded slices before committing.
    if preparation.auditData and preparation.auditProof ~= Preparation.fingerprint(actor, preparation) then
        preparation.auditData, preparation.inventoryScan = nil, nil
    end
    local audit, inventoryReason = Preparation.inventory(actor, preparation)
    if not audit then
        if inventoryReason then return false, inventoryReason end
        local service, scan = supervisor(), preparation.inventoryScan
        local token = transaction.supervisorToken
        if service and token and scan then
            -- Reconciliation is interruptible pre-commit work. Only genuine
            -- scan advancement extends its deadline, never a stalled cursor.
            if type(service.transition) == "function" then
                service.transition(token, "waiting", { reason = "loadout_inventory_pending" })
            end
            if type(service.progress) == "function" then
                service.progress(token, "inventory:" .. tostring(#scan.items) .. ":" .. tostring(scan.cursor))
            end
        end
        return nil, "loadout_inventory_pending"
    end
    local keep, tools, _, counts, exact = Preparation.kit(actor, audit, preparation.requirements)
    preparation.exactKeep = exact
    Preparation.assess(actor, preparation, audit, tools)
    if transaction.kind == "deposit" then
        return Preparation.camp(actor, preparation.requirements) and not keep[transaction.item]
            and not isProtected(actor, transaction.item) and transaction.storage ~= nil
            and SC.BaseLife.storageAcceptsDeposit(transaction.storage, transaction.destination) == true
    end
    if transaction.kind == "withdraw" then
        local allowed = Preparation.camp(actor, preparation.requirements)
            and SC.BaseLife.storage(transaction.storage.id) == transaction.storage
            and SC.BaseLife.resolveContainer(transaction.storage) == transaction.source
            and Preparation.supplyAllowed(actor, transaction.storage, transaction.source,
                transaction.item, audit)
        local purpose = transaction.supplyPurpose
        if preparation.requirements.expedition and Preparation.tripSupplies[purpose] then
            if not allowed or (counts[purpose] or 0) >= Preparation.tripSupplies[purpose]
                or not Preparation.provisionsFit(actor, preparation, transaction.storage, transaction.item) then
                return false, "loadout_supplies_deferred"
            end
        end
        return allowed
    end
    if transaction.kind == "pack" then
        return not tools[transaction.item]
            and transaction.bag and U().inventoryContains(audit.inventory, transaction.bag)
            and Preparation.bagEquipped(actor, transaction.bag, preparation.allowHeld)
            and Preparation.free(transaction.destination, actor) + 0.000001
                >= U().itemWeight(transaction.item) + preparation.rawReserve
    end
    if transaction.kind == "repack" then
        if isProtected(actor, transaction.item) or not transaction.sourceBag
            or not U().inventoryContains(audit.inventory, transaction.sourceBag) then return false end
        if tools[transaction.item] then return transaction.destination == audit.inventory end
        return transaction.destination == audit.inventory
            or transaction.bag and Preparation.bagEquipped(actor, transaction.bag, preparation.allowHeld)
                and Preparation.free(transaction.destination, actor) + 0.000001
                    >= U().itemWeight(transaction.item) + preparation.rawReserve
    end
    return true
end

function Preparation.moveFailed(preparation, transaction, reason)
    if reason == "manual_wear_protected" then
        return Preparation.pending(preparation, "assessing", reason)
    end
    local purpose = transaction.supplyPurpose
    if preparation.requirements.expedition and Preparation.tripSupplies[purpose]
        and reason == "loadout_supplies_deferred" then
        preparation.completedSupplies[purpose] = true
        Preparation.warn(preparation, reason)
        return Preparation.pending(preparation, "assessing", reason)
    end
    return Preparation.finish(preparation, false, reason)
end

function Preparation.begin(actor, preparation, transaction, snapshot)
    local state = states[actor] or {}
    states[actor] = state
    transaction.preparationKey = preparation.key
    if transaction.kind == "wear" and transaction.record then
        preparation.replacedBags = replacementItems(actor, transaction.record.location)
    end
    local started, reason = beginTransaction(actor, state, transaction)
    if not started then return Preparation.finish(preparation, false, reason) end
    preparation.moves = preparation.moves + 1
    preparation.stage = transaction.kind == "deposit" and "staging"
        or transaction.kind == "withdraw" and "supplies" or transaction.kind
    preparation.reason = "loadout_" .. preparation.stage
    preparation.assessment.itemName = U().itemName(transaction.item)
    preparation.assessment.stage, preparation.assessment.reason = preparation.stage, preparation.reason
    local handled, why
    if transaction.phase == "approach" then handled, why = approachTransaction(actor, state, snapshot)
    else handled, why = executeTransaction(actor, state) end
    if handled ~= true then return Preparation.moveFailed(preparation, transaction, why) end
    return true, why, false, preparation.assessment
end

function Preparation.pack(actor, preparation, audit, tools, snapshot)
    local handled, reason, ready, assessment = Preparation.repack(actor, preparation, audit, tools, snapshot)
    if handled ~= nil then return handled, reason, ready, assessment end
    local move = selectPackMove(actor, audit, { allowHeldBag = preparation.allowHeld,
        rawReserve = preparation.rawReserve, tools = tools })
    if move then return Preparation.begin(actor, preparation, { kind = "pack", item = move.item,
        source = move.source, destination = move.destination, bag = move.bag,
        allowHeldBag = preparation.allowHeld }, snapshot) end
end

-- A replaced bag is drained in one direction only. It cannot become another
-- automatic packing destination, and protected receipt items remain untouched.
function Preparation.repack(actor, preparation, audit, tools, snapshot)
    for _, old in ipairs(preparation.replacedBags or {}) do
        local source = select(1, nestedInventory(old))
        if source and U().inventoryContains(audit.inventory, old)
            and not Preparation.bagEquipped(actor, old, true) then
            for _, record in ipairs(audit.items) do
                if record.source == source and not isProtected(actor, record.item) then
                    local destination, bag
                    if tools[record.item] or record.category == "weapon" then
                        if U().containerHasRoom(audit.inventory, actor, record.item) == true then destination = audit.inventory end
                    else
                        local choices = Preparation.bags(actor, audit, preparation.requirements, tools)
                        for _, choice in ipairs(choices) do
                            if choice.item and choice.factor < 1
                                and Preparation.free(choice.container, actor) >= U().itemWeight(record.item) + preparation.rawReserve
                                and U().containerHasRoom(choice.container, actor, record.item) == true then
                                destination, bag = choice.container, choice.item
                                break
                            end
                        end
                    end
                    if destination then return Preparation.begin(actor, preparation, { kind = "repack", item = record.item,
                        source = source, sourceBag = old, destination = destination, bag = bag,
                        allowHeldBag = preparation.allowHeld }, snapshot) end
                end
            end
        end
    end
end

function Preparation.supplyAllowed(actor, row, container, item, audit)
    if not item or not SC.BaseLife.withdrawable(row)
        or not U().inventoryContains(container, item) or Logistics.manualOnlyFilterMask(item)
        or SC.WorkTransport and SC.WorkTransport.foreignProtected
            and SC.WorkTransport.foreignProtected(item, actor) then return false end
    local itemData = select(1, U().call(item, "getModData"))
    if select(1, U().call(item, "isFavorite")) == true
        or Preparation.manualItem(actor, itemData) then return false end
    if SC.PersonalItems and SC.PersonalItems.isProtected
        and SC.PersonalItems.isProtected(item, actor, "camp_supply") then return false end
    if SC.BaseLife.availableCountExact(row, U().itemType(item)) <= 0 then return false end
    local category = Logistics.itemCategory(item)
    if category == "food" and SC.Needs and SC.Needs.isSafeFoodItem
        and not SC.Needs.isSafeFoodItem(item) then return false end
    if category == "water" and SC.Needs and SC.Needs.isSafeWaterItem
        and not SC.Needs.isSafeWaterItem(item) then return false end
    return U().containerHasRoom(audit.inventory, actor, item) == true
end

function Preparation.findSupply(actor, preparation, audit, purpose, wanted)
    if purpose ~= "tool" then
        preparation.supplyStartedAt = preparation.supplyStartedAt or {}
        preparation.supplyStartedAt[purpose] = preparation.supplyStartedAt[purpose] or U().nowMs()
        if Preparation.supplyExpired(preparation, purpose) then return false end
    end
    local scan = preparation.scan
    if not scan or scan.purpose ~= purpose then
        scan = { purpose = purpose, rows = SC.BaseLife.storageRows(nil, true) or {}, row = 1, index = 0 }
        preparation.scan = scan
    end
    -- Resolve a shelf once per slice. A changed shelf is resolved again next
    -- time and the transfer path still checks the exact row, item and reserves.
    local precise = SC.Performance and SC.Performance.preciseNowMs
    local deadline = precise and precise() + 2
    local inspected, opened = 0, 0
    local currentRow, container, items, size
    while scan.row <= #scan.rows and inspected < 80
        and (opened == 0 or not deadline or precise() < deadline) do
        local row = scan.rows[scan.row]
        if currentRow ~= scan.row then
            if opened >= 8 then break end
            currentRow, opened = scan.row, opened + 1
            container = SC.BaseLife.resolveContainer(row)
            items = select(1, U().call(container, "getItems"))
            size = items and U().listSize(items) or 0
        end
        if scan.index >= size then scan.row, scan.index = scan.row + 1, 0
        else
            local item = U().listGet(items, scan.index)
            scan.index, inspected = scan.index + 1, inspected + 1
            local matches, difference
            if item then
                if purpose == "bag" then matches, difference = Logistics.bagUpgrade(actor, item)
                elseif purpose == "tool" then matches = Preparation.matches(item, wanted)
                else matches = Logistics.itemCategory(item) == purpose end
            end
            if matches and Preparation.supplyAllowed(actor, row, container, item, audit)
                and (not preparation.requirements.expedition or not Preparation.tripSupplies[purpose]
                    or Preparation.provisionsFit(actor, preparation, row, item)) then
                local candidate = { storage = row, container = container, item = item, purpose = purpose }
                if purpose == "bag" then
                    if not scan.best or difference > scan.difference then
                        scan.best, scan.difference = candidate, difference
                    end
                elseif purpose == "water" then
                    local weight = SC.Needs and SC.Needs.drinkingContainerWeight
                        and SC.Needs.drinkingContainerWeight(item) or U().itemWeight(item)
                    if not scan.best or weight < scan.waterWeight then
                        scan.best, scan.waterWeight = candidate, weight
                    end
                elseif purpose == "food" then
                    local tier = Preparation.foodTier(item)
                    if not scan.best or tier < scan.foodTier then
                        scan.best, scan.foodTier = candidate, tier
                    end
                    if tier == 1 then
                        preparation.scan, preparation.supply = nil, candidate
                        return true
                    end
                else
                    preparation.scan, preparation.supply = nil, candidate
                    return true
                end
            end
        end
    end
    if scan.row <= #scan.rows then return nil end
    preparation.scan = nil
    if scan.best then preparation.supply = scan.best return true end
    return false
end

function Preparation.seekBag(actor, preparation, audit)
    if preparation.completedSupplies.bag then return false end
    if Preparation.findSupply(actor, preparation, audit, "bag") ~= false then return true end
    preparation.completedSupplies.bag = true
    return false
end

-- A task calls this for its own actor. Status probes read only the retained
-- assessment; blocked attempts remain quiet until the task explicitly retries.
function Logistics.expeditionCargoStatus(actor, cargoWeight, allowHeldBag)
    local audit = Logistics.audit(actor)
    if not audit.inventory then return nil end
    local preparation = { requirements = { cargoWeight = cargoWeight,
        allowHeldBag = allowHeldBag, expedition = true }, warnings = {} }
    local assessment = Preparation.assess(actor, preparation, audit)
    if assessment.capacityKnown then return assessment.cargoReady end
end

function Logistics.prepareLoadout(actor, requirements, runtime)
    if not actor or type(requirements) ~= "table" or type(requirements.key) ~= "string"
        or requirements.key == "" or #requirements.key > 256
        or requirements.requiredTools ~= nil and type(requirements.requiredTools) ~= "table"
        or requirements.keepItems ~= nil and type(requirements.keepItems) ~= "table"
        or type(requirements.requiredTools) == "table" and #requirements.requiredTools > 16
        or type(requirements.keepItems) == "table" and #requirements.keepItems > 128 then
        return false, "invalid_loadout_request", false
    end
    for _, value in ipairs({ requirements.cargoRaw or 0, requirements.cargoWeight or 0,
        requirements.cargoEffective or 0, type(requirements.cargo) == "table" and requirements.cargo.weight or 0 }) do
        if type(value) ~= "number" or value ~= value or value < 0 or value > 10000 then
            return false, "invalid_loadout_request", false
        end
    end
    local preparation = Preparation.actors[actor]
    if preparation and preparation.key ~= requirements.key then
        local reset, why = Logistics.resetPreparation(actor, preparation.key)
        if not reset then return false, why, false, preparation.assessment end
        preparation = nil
    end
    if not preparation then
        preparation = { key = requirements.key, actor = actor, requirements = requirements, moves = 0,
            warnings = {}, completedSupplies = {}, skipped = {}, stage = "assessing" }
        Preparation.actors[actor] = preparation
    end
    if preparation.ready and preparation.fingerprint ~= Preparation.fingerprint(actor, preparation) then
        preparation.ready, preparation.blocked, preparation.moves = nil, nil, 0
        preparation.requirements, preparation.completedSupplies, preparation.skipped = requirements, {}, {}
        preparation.unreachableStorages = nil
        preparation.stagingStartedAt, preparation.lastDeposit = nil, nil
        preparation.supplyStartedAt = nil
        preparation.warnings, preparation.warningSet, preparation.stage = {}, {}, "assessing"
        preparation.auditData, preparation.inventoryScan = nil, nil
    end
    if preparation.ready or preparation.blocked then
        return false, preparation.reason, preparation.ready == true, preparation.assessment
    end
    local safe, snapshot = safeToManage(actor, runtime)
    if not safe then return false, "loadout_unsafe", false, preparation.assessment end
    local state = states[actor]
    if state and state.transaction then
        local transaction = state.transaction
        if transaction.preparationKey ~= preparation.key then
            return false, "loadout_inventory_pending", false, preparation.assessment
        end
        local service = supervisor()
        if service and service.update then service.update(actor) end
        if state.transaction ~= transaction then return Preparation.finish(preparation, false, "loadout_action_cancelled") end
        local handled, why
        if transaction.phase == "approach" then handled, why = approachTransaction(actor, state, snapshot)
        else handled, why = executeTransaction(actor, state) end
        if not handled then return Preparation.moveFailed(preparation, transaction, why) end
        return true, why, false, preparation.assessment
    end
    if preparation.supply then
        local supply = preparation.supply
        preparation.supply = nil
        if Preparation.supplyExpired(preparation, supply.purpose) then
            return Preparation.pending(preparation, "assessing", "loadout_supplies_deferred")
        end
        if supply.purpose == "bag" then preparation.completedSupplies.bag = true end
        if not Preparation.camp(actor, requirements) then return Preparation.finish(preparation, false, "loadout_camp_changed") end
        return Preparation.begin(actor, preparation, { kind = "withdraw", item = supply.item,
            source = supply.container, destination = U().inventory(actor), storage = supply.storage,
            supplyPurpose = supply.purpose,
            owner = SC.BaseLife.resolveObject(supply.storage), phase = "approach" }, snapshot)
    end
    if preparation.moves >= 64 then return Preparation.finish(preparation, false, "loadout_move_limit") end
    if preparation.auditData and preparation.auditProof
        and preparation.auditProof ~= Preparation.fingerprint(actor, preparation) then
        preparation.auditData, preparation.inventoryScan = nil, nil
    end
    local audit, inventoryReason = Preparation.inventory(actor, preparation)
    if not audit then
        if inventoryReason then return Preparation.finish(preparation, false, inventoryReason) end
        preparation.stage, preparation.reason = "assessing", "loadout_inventory_pending"
        preparation.assessment = preparation.assessment or { warnings = preparation.warnings }
        preparation.assessment.stage, preparation.assessment.reason = preparation.stage, preparation.reason
        preparation.assessment.ready, preparation.assessment.cargoReady = false, false
        return true, preparation.reason, false, preparation.assessment
    end
    local keep, tools, missing, counts, exact = Preparation.kit(actor, audit, requirements)
    preparation.exactKeep = exact
    local assessment = Preparation.assess(actor, preparation, audit, tools)
    local minima = Preparation.minimums(actor, requirements)
    assessment.supplies = {}
    for _, category in ipairs({ "food", "water", "medicine" }) do
        assessment.supplies[category] = { carried = counts[category] or 0,
            required = tonumber(minima[category]) or 0 }
    end
    if not assessment.capacityKnown then return Preparation.finish(preparation, false, "loadout_capacity_unavailable") end
    local camp = Preparation.camp(actor, requirements)
    local makeRoom = not requirements.expedition or not assessment.cargoReady
    local upgradeBag = camp and makeRoom and requirements.allowBagUpgrade ~= false
    if camp then
        if #missing > 0 then
            if preparation.completedSupplies.tool then return Preparation.finish(preparation, false, "loadout_tool_missing") end
            local found = Preparation.findSupply(actor, preparation, audit, "tool", missing[1])
            if found ~= false then return Preparation.pending(preparation, "supplies", "loadout_seeking_tool") end
            preparation.completedSupplies.tool = true
            return Preparation.finish(preparation, false, "loadout_tool_missing")
        end
        local removal = Preparation.maskRemoval(actor, audit)
        if removal then return Preparation.begin(actor, preparation, { kind = "unwear", item = removal.item,
            source = removal.source, record = { location = wearableLocation(removal.item) } }, snapshot) end
        if upgradeBag then
            local upgrade = selectBagUpgrade(actor, audit)
            if upgrade then return Preparation.begin(actor, preparation, { kind = "wear", item = upgrade.item,
                source = upgrade.source, record = upgrade }, snapshot) end
            if not requirements.expedition and Preparation.seekBag(actor, preparation, audit) then
                return Preparation.pending(preparation, "supplies", "loadout_seeking_bag")
            end
        end
    end
    if requirements.expedition and makeRoom then
        local handled, reason, ready, report = Preparation.pack(actor, preparation, audit, tools, snapshot)
        if handled ~= nil then return handled, reason, ready, report end
    end
    if camp and makeRoom then
        if not Preparation.stagingExpired(preparation) then
            local surplus, nearby, nearbyCount = Preparation.surplus(actor, preparation, audit, keep)
            for index, record in ipairs(surplus) do
                local now = U().nowMs()
                preparation.stagingStartedAt = preparation.stagingStartedAt or now
                if not preparation.destinationState or preparation.destinationState.item ~= record.item
                    or now < preparation.destinationState.startedAt then
                    preparation.destinationState = { item = record.item, startedAt = now,
                        excludedStorages = preparation.unreachableStorages }
                end
                local destination, why = index <= nearbyCount and nearby or nil
                if not destination then
                    destination, why = storageFor(actor, record.item, record.category, false, preparation.destinationState)
                end
                if why == "storage_route_pending" then
                    if now - preparation.destinationState.startedAt < 15000 then
                        return Preparation.pending(preparation, "staging", why)
                    end
                    -- Optional stashing includes its planning wait. Keep the
                    -- exact item when a retained route survey cannot settle.
                    destination, why = nil, "storage_route_unreachable"
                end
                if destination and destination.storage and destination.storage.kind ~= "log_yard" then
                    preparation.destinationState = nil
                    return Preparation.begin(actor, preparation, { kind = "deposit", item = record.item,
                        source = record.source, destination = destination.container, owner = destination.owner,
                        storage = destination.storage, storageCategory = destination.storageCategory,
                        phase = "approach" }, snapshot)
                end
                preparation.skipped[record.item], preparation.destinationState = true, nil
                Preparation.warn(preparation, why == "storage_route_unreachable"
                    and "loadout_storage_unreachable" or "loadout_storage_unavailable")
            end
        end
    end
    if requirements.expedition then
        if upgradeBag and Preparation.seekBag(actor, preparation, audit) then
            return Preparation.pending(preparation, "supplies", "loadout_seeking_bag")
        end
    else
        local handled, reason, ready, report = Preparation.pack(actor, preparation, audit, tools, snapshot)
        if handled ~= nil then return handled, reason, ready, report end
    end
    if camp and (not requirements.expedition or assessment.cargoReady) then
        for _, category in ipairs({ "food", "water", "medicine" }) do
            if (counts[category] or 0) < (tonumber(minima[category]) or 0)
                and not preparation.completedSupplies[category] then
                local found = Preparation.findSupply(actor, preparation, audit, category)
                if found ~= false then return Preparation.pending(preparation, "supplies", "loadout_seeking_" .. category) end
                preparation.completedSupplies[category] = true
                Preparation.warn(preparation, "loadout_" .. category .. "_shortage")
            end
        end
    end
    for _, category in ipairs({ "food", "water", "medicine" }) do
        if (counts[category] or 0) < (tonumber(minima[category]) or 0) then
            Preparation.warn(preparation, "loadout_" .. category .. "_shortage")
        end
    end
    if #missing > 0 then return Preparation.finish(preparation, false, "loadout_tool_missing") end
    if not assessment.cargoReady and requirements.haulRequired ~= false then
        return Preparation.finish(preparation, false, "loadout_carry_capacity")
    end
    if not assessment.cargoReady then Preparation.warn(preparation, "loadout_reduced_cargo_room") end
    return Preparation.finish(preparation, true, #preparation.warnings > 0 and "loadout_ready_with_warnings" or "loadout_ready")
end

function Logistics.update(actor, player, runtime)
    if not actor then return false, "invalid_logistics_actor" end
    local safe, snapshot = safeToManage(actor, runtime)
    local existing = states[actor]
    if existing and existing.lootReturnCleanup and not existing.fieldReturnCleanup then
        local data = select(1, U().call(actor, "getModData")) or {}
        local moving = player and select(1, U().call(player, "isMoving")) == true
        local changed = existing.lootReturnSerial ~= nil
            and existing.lootReturnSerial ~= (tonumber(data.SC_CommandSerial) or 0)
        if changed or not (SC.BaseLife and SC.BaseLife.isInside(actor))
            or data.SC_Order == "follow" and moving then
            local transaction, native = existing.transaction, SC.NativeActions
            if transaction and transaction.visualToken and native and native.cancelVisualOwned then
                local ok, released, why = pcall(native.cancelVisualOwned, actor,
                    transaction.visualToken, "loot_delivery_yield")
                if not ok or released == false then return true, why or "loot_delivery_cleanup_pending" end
            end
            local service = supervisor()
            if transaction and transaction.supervisorToken and service and service.isCurrent(transaction.supervisorToken) then
                local released, why = service.cancel(actor, "loot_delivery_yield", nil, true)
                if released ~= true then return true, why or "loot_delivery_cleanup_pending" end
            else cancelTransaction(actor, existing, "loot_delivery_yield") end
            states[actor] = nil
            return false, "loot_delivery_yield"
        end
    end
    if existing and existing.transaction then
        -- Logistics owns its token for the entire asynchronous visual. Unlike a
        -- movement request it does not naturally call movementPermission(), so
        -- explicitly service the deadline and protected-pose invariants here.
        -- Without this watchdog a native Loot action that never advanced could
        -- pin the companion in "Logistics: packing" until its chunk unloaded.
        local transaction = existing.transaction
        local service = supervisor()
        if service and type(service.update) == "function" then service.update(actor) end
        if existing.transaction ~= transaction then
            -- The supervisor ended the move (a moved protected pose, a
            -- deadline): cool it down so the same Loot pose is not restarted.
            moveMemory.note(actor, transaction.kind, transaction.item, U().nowMs())
            states[actor] = nil
            return false, "logistics_action_cancelled"
        end
    end
    if not safe then
        SC.MedicKit.cancel(actor,"logistics_unsafe")
        cancelTransaction(actor, existing, "logistics_unsafe")
        if existing then states[actor] = nil end
        return false, "logistics_unsafe"
    end
    if existing and existing.transaction then
        if existing.transaction.phase == "approach" then
            return approachTransaction(actor, existing, snapshot)
        end
        return executeTransaction(actor, existing)
    end
    -- A native kit transfer may already have stocked the last dressing. Its
    -- owner still needs a cleanup update even when a new audit prefers gear
    -- or downtime instead of more kit work.
    if SC.MedicKit.busy(actor) then return SC.MedicKit.step(actor, {}) end
    local audit = Logistics.status(actor)
    if audit.manualMaskRemoval then
        local record = audit.manualMaskRemoval
        local state = states[actor] or {}
        states[actor] = state
        local started, reason = beginTransaction(actor, state, {
            kind = "unwear", item = record.item, source = record.source,
            record = { location = wearableLocation(record.item) },
        })
        if not started then states[actor] = nil return false, reason end
        return executeTransaction(actor, state)
    end
    if audit.weaponReady then
        local gifts = pendingGifts[actor]
        local data, dataOk = U().call(actor, "getModData")
        local preference = dataOk and type(data) == "table"
            and data.SC_WeaponPriority or "best"
        local function settleWeaponGifts()
            local current = pendingGifts[actor]
            if not current or current ~= gifts then return end
            for item in pairs(current.items) do
                if Logistics.itemCategory(item) == "weapon" then current.items[item] = nil end
            end
        end
        local equipped, reason = false, "combat_unavailable"
        if SC.Combat and type(SC.Combat.equipPreferred) == "function" then
            equipped, reason = SC.Combat.equipPreferred(actor, preference, {
                immediateCommand = false, onEquipped = settleWeaponGifts,
            })
        end
        local state = states[actor]
        if state then
            state.nextWeaponAt = U().nowMs() + (equipped and 0 or 1500)
            state.auditAt = -math.huge
        end
        if equipped and reason ~= "weapon_equip_started" or reason == "no_usable_weapon" then
            settleWeaponGifts()
        end
        return equipped, reason
    end
    if audit.medicKitDue then
        local accepted,reason=SC.MedicKit.step(actor,audit)
        if existing then existing.auditAt=-math.huge end
        return accepted,reason
    end
    local fieldDelivery = audit.fieldReturnCleanup and audit.shouldUnload
    if audit.bagUpgrade and not fieldDelivery then
        local state = states[actor] or {}
        states[actor] = state
        local started, reason = beginTransaction(actor, state, {
            kind = "wear", item = audit.bagUpgrade.item,
            source = audit.bagUpgrade.source, record = audit.bagUpgrade,
        })
        if not started then states[actor] = nil return false, reason end
        return executeTransaction(actor, state)
    end
    if audit.clothingUpgrade and not fieldDelivery then
        local state = states[actor] or {}
        states[actor] = state
        local started, reason = beginTransaction(actor, state, {
            kind = "wear", item = audit.clothingUpgrade.item,
            source = audit.clothingUpgrade.source, record = audit.clothingUpgrade,
        })
        if not started then states[actor] = nil return false, reason end
        return executeTransaction(actor, state)
    end
    if audit.packMove and not fieldDelivery then
        local move = audit.packMove
        local state = states[actor] or {}
        states[actor] = state
        local started, reason = beginTransaction(actor, state, {
            kind = "pack", item = move.item, source = move.source,
            destination = move.destination, bag = move.bag,
        })
        if not started then states[actor] = nil return false, reason end
        return executeTransaction(actor, state)
    end
    if not audit.shouldUnload then
        if audit.cleanupDone then
            local data = select(1, U().call(actor, "getModData"))
            if type(data) == "table" then data.LF_FieldReturnCleanup = nil end
        end
        if audit.lootCleanupDone then
            local data = U().modData(actor)
            if data then data.LF_LootReturnPending, data.LF_LootReturnRetryAt = nil, nil end
        end
        states[actor] = nil
        return false, "load_balanced"
    end
    local state = states[actor] or {}
    states[actor] = state
    if not state.item or not state.source or not U().inventoryContains(state.source, state.item) then
        state.item, state.category = audit.surplus.item, audit.surplus.category
        state.proactive = audit.surplus.proactive == true
        state.keptHarvest = audit.surplus.keptHarvest == true
        state.shelveOnly = audit.surplus.shelveOnly == true
        state.baseReturnStock = audit.surplus.baseReturnStock == true
        state.fieldReturnCleanup = audit.fieldReturnCleanup == true
        state.lootReturnCleanup = audit.lootReturnCleanup == true
        state.lootReturnSerial = tonumber((select(1, U().call(actor, "getModData")) or {}).SC_CommandSerial) or 0
        state.source = audit.surplus.source or audit.inventory
        state.destination, state.navigationChoice, state.interactionRouteReceipt, state.depositSurveyAt = nil, nil, nil, nil
    end
    local dedicatedOnly = state.proactive and not state.fieldReturnCleanup
        and (state.category == "literature" or state.category == "farming")
    local storageFull
    if not state.destination then
        local destination, routeReason, receipt, full = storageFor(actor, state.item,
            state.category, dedicatedOnly, state, U().config("logisticsDepositSurveyWaitMs"))
        storageFull = full
        if not storageFull then state.overflowSurvey = nil end
        state.destination = destination
        state.interactionRouteReceipt = receipt
        if routeReason then
            -- A pending survey resumes next beat. A finished survey that
            -- found no walkable route (or ran out of budget) is a failed
            -- deposit: cool this item down like any other failed move, or
            -- the same unreachable shelf is chosen again on every beat.
            if routeReason ~= "storage_route_pending" then
                moveMemory.note(actor, "deposit", state.item, U().nowMs())
                states[actor] = nil
            end
            return routeReason == "storage_route_pending", routeReason
        end
    end
    if state.destination then
        local destination = state.destination
        if destination.storage and destination.storage.kind == "log_yard" then
            local root = U().inventory(actor)
            if state.source ~= root then
                local unpacked, unpackReason = U().transferItemVerified(
                    state.source, root, state.item)
                if not unpacked then return false, unpackReason end
                state.source = root
            end
            if not SC.BaseWork or type(SC.BaseWork.depositToStorage) ~= "function" then
                return false, "log_yard_delivery_unavailable"
            end
            local accepted, yardReason = SC.BaseWork.depositToStorage(actor,
                state, destination.storage, destination.container, state.item,
                { movementPriority = 74 })
            if accepted == true and not U().inventoryContains(root, state.item) then
                local data = U().modData(state.item)
                if data then data.LF_FieldCarryWorker, data.LF_BaseReturnOwner = nil, nil end
                state.auditAt = -math.huge
                states[actor] = nil
                return true, "surplus_stored"
            end
            return accepted, yardReason or "log_yard_delivery_pending"
        end
        -- Even an adjacent actor must prove it is on a usable side of the
        -- container.  Raw range admits the tile across an exterior wall.
        local phase = "approach"
        local started, reason = beginTransaction(actor, state, {
            kind = "deposit", item = state.item, source = state.source,
            destination = destination.container, owner = destination.owner,
            storage = destination.storage, storageCategory = destination.storageCategory,
            phase = phase, keptHarvest = state.keptHarvest,
            baseReturnStock = state.baseReturnStock,
        })
        if not started then states[actor] = nil return false, reason end
        if phase == "approach" then return approachTransaction(actor, state, snapshot) end
        return executeTransaction(actor, state)
    end

    if storageFull and not state.fieldReturnCleanup and not state.baseReturnStock and not state.keptHarvest
        and not Logistics.isTrash(state.item) and SC.FloorSort and SC.FloorSort.overflowDestination
        and SC.BaseLife.isInside(actor) == true then
        local destination, why, receipt = SC.FloorSort.overflowDestination(actor, state)
        if destination then
            state.interactionRouteReceipt = receipt
            local started, reason = beginTransaction(actor, state, {
                kind = "drop", item = state.item, source = state.source, destination = state.source,
                owner = destination.square, square = destination.square, phase = "approach",
                overflowZoneId = destination.zoneId, category = state.category, dedicatedOnly = dedicatedOnly,
            })
            if not started then states[actor] = nil return false, reason end
            return approachTransaction(actor, state, snapshot)
        end
        if why then return true, why end
        moveMemory.note(actor, "deposit", state.item, U().nowMs())
        states[actor] = nil
        return false, "camp_overflow_unavailable"
    end
    -- Field receipts and routine shelving hold their items while storage is
    -- unavailable. The emergency overload path below still handles its own surplus.
    if state.fieldReturnCleanup or state.shelveOnly
        or state.proactive and (state.keptHarvest
        or state.category == "literature" or state.category == "farming") then
        moveMemory.note(actor, "deposit", state.item, U().nowMs())
        states[actor] = nil
        return false, (state.keptHarvest and "harvest" or state.category)
            .. "_storage_unavailable"
    end

    local fieldShedding = Preparation.ordinaryFieldFollower(actor)
    if fieldShedding and (audit.gearRatio or audit.ratio) <= audit.hardRatio then
        moveMemory.note(actor, "field_storage", state.item, U().nowMs())
        states[actor] = nil
        return false, "field_surplus_retained"
    end
    local square = U().squareOf(actor)
    if not square then states[actor] = nil return false, "drop_square_unavailable" end
    local started, reason = beginTransaction(actor, state, {
        kind = "drop", item = state.item, source = state.source, square = square,
        destination = state.source, loadBalance = true, fieldShedding = fieldShedding,
        fieldCargoWeight = audit.cargoWeight or 0, fieldInventoryRevision = inventoryRevision(actor),
    })
    if not started then states[actor] = nil return false, reason end
    return executeTransaction(actor, state)
end

local function matchesHammer(item)
    local broken, brokenOk = U().call(item, "isBroken")
    if brokenOk and broken then return false end
    local itemTag = type(_G) == "table" and rawget(_G, "ItemTag") or nil
    local tagOk, hammerTag = pcall(function() return itemTag and itemTag.HAMMER or nil end)
    if tagOk and hammerTag ~= nil then
        local tagged, taggedOk = U().call(item, "hasTag", hammerTag)
        if taggedOk then return tagged == true end
    end
    return U().itemHasTag(item, "Hammer")
end

local function matchesType(item, shortType)
    local full = string.lower(U().itemType(item))
    local wanted = string.lower(shortType)
    return full == wanted or full == "base." .. wanted
end

buildRequirements = {
    {
        key = "build_hammer",
        count = 1,
        predicate = matchesHammer,
        missing = "companion needs a hammer",
    },
    {
        key = "build_plank",
        count = 1,
        predicate = function(item) return matchesType(item, "Plank") end,
        missing = "companion needs one plank",
    },
    {
        key = "build_nails",
        count = 2,
        predicate = function(item) return matchesType(item, "Nails") end,
        missing = "companion needs two nails",
    },
}

local function inventoryCount(actor, predicate)
    local count = 0
    walkContainer(U().inventory(actor), { remaining = 256 }, function(item)
        local protected = SC.PersonalItems
            and SC.PersonalItems.isProtected(item, actor, "build_material")
        local ok, matched = false, false
        if not protected then ok, matched = pcall(predicate, item) end
        if ok and matched == true then count = count + 1 end
        return true
    end)
    return count
end

function Logistics.prepareBuild(actor, targetSquare, snapshot, moveMode)
    if not actor then return false, false, "invalid_build_actor" end
    for _, requirement in ipairs(buildRequirements) do
        if inventoryCount(actor, requirement.predicate) < requirement.count then
            if not SC.Encounter or type(SC.Encounter.takePlayerSupply) ~= "function" then
                return false, false, requirement.missing
            end
            local status, reason = SC.Encounter.takePlayerSupply(
                actor,
                requirement.key,
                requirement.predicate,
                {
                    origin = targetSquare or actor,
                    snapshot = snapshot,
                    moveMode = moveMode or "walk",
                }
            )
            if status == "taken" or status == "in_progress" then
                return false, true, reason or "gathering_build_supplies"
            end
            if status == "unsafe" then return false, true, reason end
            if status == "missing" then return false, false, requirement.missing end
            return false, false, reason or requirement.missing
        end
    end
    if SC.Encounter and type(SC.Encounter.cancelPlayerSupply) == "function" then
        SC.Encounter.cancelPlayerSupply(actor)
    end
    return true, false, "build_supplies_ready"
end

-- Routine shelving may yield before its transfer starts. Never discard an
-- animating/committing transaction to make a higher-scoring chore look ready.
function Logistics.yieldToWork(actor)
    local released,why=SC.MedicKit.cancel(actor,"priority_base_work")
    if released~=true then return false,why end
    local state = actor and states[actor]
    local transaction = state and state.transaction
    if not transaction then return true end
    if transaction.phase ~= "approach" then return false, "logistics_transfer_in_progress" end
    local service, token = supervisor(), transaction.supervisorToken
    if token and service and service.isCurrent and service.isCurrent(token) then
        local cancelled, reason = service.cancel(actor, "priority_base_work")
        if cancelled ~= true then return false, reason end
    elseif token then
        return false, "logistics_owner_changed"
    else
        cleanupTransaction(actor, state, "priority_base_work")
        if SC.Navigation and SC.Navigation.cancel then SC.Navigation.cancel(actor, "priority_base_work") end
    end
    if state.transaction ~= nil then return false, "logistics_release_pending" end
    states[actor] = nil
    return true
end

-- Read-only evidence for Support: a route survey is separate from the actor's
-- movement route and has no transfer token yet. Do not trigger an audit here.
function Logistics.progress(actor)
    local state = states[actor]
    if not state then return { phase = "idle" } end
    local survey, now = state.navigationChoice, U().nowMs()
    local job = survey and survey.job
    local transaction = state.transaction
    local count = 0
    for _ in pairs(survey and survey.order or {}) do count = count + 1 end
    return {
        phase = transaction and transaction.phase
            or survey and (survey.failedReason or survey.winnerId and "route_selected" or "route_search")
            or "review",
        itemType = state.item and U().itemType(state.item) or nil,
        category = state.category,
        ageMs = state.depositSurveyAt and math.max(0, now - state.depositSurveyAt) or 0,
        progressAgeMs = survey and survey.progressAt and math.max(0, now - survey.progressAt) or 0,
        candidates = count, expandedNodes = survey and survey.lastExpanded or 0,
        yieldReason = job and job.lastYieldReason or nil,
        failure = survey and survey.failureDetail or nil,
    }
end

-- An in-flight deposit keeps its exact item and shelf while the resident
-- walks there. A fresh inventory audit can change without ending that trip.
function Logistics.ownsCampDeposit(actor)
    local state = actor and states[actor]
    local transaction = state and state.transaction
    if not transaction or transaction.kind ~= "deposit" or transaction.phase ~= "approach"
        or transaction.preparationKey ~= nil then return false end
    local service = supervisor()
    return transaction.supervisorToken ~= nil and service ~= nil
        and service.isCurrent(transaction.supervisorToken)
end

-- True while a pack, wear, deposit or drop holds this actor's action owner.
function Logistics.busy(actor)
    if SC.MedicKit.busy(actor) then return true end
    local state = actor and states[actor] or nil
    return state ~= nil and state.transaction ~= nil
end

function Logistics.reset(actor)
    if actor then
        local okay,why=SC.MedicKit.cancel(actor,"logistics_reset")
        if okay~=true then return false,why end
    end
    if SC.Encounter and type(SC.Encounter.cancelPlayerSupply) == "function" and actor then
        SC.Encounter.cancelPlayerSupply(actor)
    end
    if actor then
        cancelTransaction(actor, states[actor], "logistics_reset")
        states[actor] = nil
        Preparation.actors[actor] = nil
        -- A stay, order change, or interrupted transaction resets logistics,
        -- but must not erase the player's confirmed gift before its loadout
        -- review. The next audit discards items no longer owned by this actor.
        moveMemory.byActor[actor] = nil
    else
        for value, state in pairs(states) do
            cancelTransaction(value, state, "logistics_reset")
        end
        states = setmetatable({}, { __mode = "k" })
        Preparation.actors = setmetatable({}, { __mode = "k" })
        pendingGifts = setmetatable({}, { __mode = "k" })
        moveMemory.byActor = setmetatable({}, { __mode = "k" })
    end
    return true
end

return Logistics
