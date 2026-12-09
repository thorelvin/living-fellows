-- SPDX-License-Identifier: MIT
-- Fixed offers for traveling traders. Each lot is made of specific native
-- items held by the vendor. The visit saves identity receipts, not item recipes.
LivingFellows = LivingFellows or {}
local SC = LivingFellows
local Catalog = { tradeDistance = 4 }
SC.TraderCatalog = Catalog

local traders = {
    hester = {
        name = "Hester Womack", forename = "Hester", surname = "Womack", female = true,
        vehicleScript = "Base.Van", vehicleHue = 0.59,
        clothing = { "Hat_VisorRed", "Tshirt_DefaultTEXTURE_TINT", "Dungarees",
            "Apron_White", "Shoes_Wellies", "Bag_DuffelBag" },
        personal = { "Notepad", "Pen", "TireIron" },
    },
    errol = {
        name = "Errol 'Tally' Blevins", forename = "Errol", surname = "Blevins", female = false,
        vehicleScript = "Base.CarStationWagon2", vehicleHue = 0.23,
        clothing = { "Tshirt_DefaultTEXTURE_TINT", "Trousers_JeanBaggy", "Jacket_HuntingCamo",
            "Vest_Hunting_Orange", "Gloves_LeatherGloves", "Shoes_ArmyBoots" },
        personal = { "HuntingKnife" },
        weapon = { type = "HuntingRifle", attachment = "Rifle On Back", rounds = 3 },
    },
    dovie = {
        name = "Dovie Platt", forename = "Dovie", surname = "Platt", female = true,
        clothing = { "Tshirt_DefaultTEXTURE_TINT", "Trousers_JeanBaggy", "PonchoGreenDOWN",
            "Hat_BucketHat", "Shoes_RidingBoots", "Bag_Satchel" },
        personal = { "Bag_DoctorBag", "HandTorch", "Twine" },
    },
    clovis = {
        name = "Clovis 'Click' Peake", forename = "Clovis", surname = "Peake", female = false,
        clothing = { "Tshirt_DefaultTEXTURE_TINT", "Trousers_Shellsuit_Teal", "Jacket_Shellsuit_Teal",
            "Glasses_SafetyGoggles", "Hat_EarMuff_Protectors", "HolsterDouble",
            "Shoes_TrainerTINT", "Bag_Schoolbag" },
        weapon = { type = "Revolver_Short", attachment = "Holster Left", rounds = 4 },
    },
}

-- Both opened and sealed items carry the canned-food flag in the game.
local tins = {
    "Base.CannedBolognese", "Base.CannedCarrots2", "Base.CannedChili", "Base.CannedCornedBeef",
    "Base.CannedCorn", "Base.CannedFruitCocktail", "Base.CannedMilk", "Base.CannedMushroomSoup",
    "Base.CannedPeaches", "Base.CannedPeas", "Base.CannedPineapple", "Base.CannedPotato2",
    "Base.CannedSardines", "Base.CannedTomato2", "Base.TinnedBeans", "Base.TinnedSoup", "Base.TunaTin",
}

local function U() return SC.GameplayUtil end
local function call(object, name, ...)
    local value = U().call(object, name, ...)
    return value
end

local function wanted(itemType, count, quality)
    return { type = itemType, count = count or 1, quality = quality }
end

local function lot(id, goods, alternatives)
    return { id = id, goods = goods, alternatives = alternatives }
end

local function definitions(visit)
    if visit.traderId == "hester" then
        local pay = { { wanted("Base.Battery", 1, "full") },
            { wanted("Base.DuctTape", 1, "full") } }
        local seeds = { { wanted("Base.CarrotBagSeed2") } }
        return {
            lot("ration-corn", { "Base.CannedCorn", "Base.WaterRationCan" }, pay),
            lot("ration-beans", { "Base.TinnedBeans", "Base.WaterRationCan" }, pay),
            lot("tins-1", { "Base.CannedCorn", "Base.TinnedBeans" }, seeds),
            lot("tins-2", { "Base.CannedCorn", "Base.TinnedBeans" }, seeds),
        }
    end
    local unopened = { types = tins, count = 2, label = "UI_SC_Trader_UnopenedTins", quality = "sealed" }
    local axe = wanted("Base.HandAxe", 1, "tool")
    local disinfectant = wanted("Base.Disinfectant", 1, "disinfectant")
    if visit.traderId == "errol" then
        local number = tonumber(visit.wagonNumber) or 1
        local shells = number % 2 == 1
        local ammunition = {}
        for index = 1, shells and 6 or 8 do
            ammunition[index] = shells and "Base.ShotgunShells" or "Base.308Bullets"
        end
        local offers = { lot("hunting-ammo", ammunition,
            { { unopened, wanted("Base.DuctTape", 1, "full") } }) }
        if (tonumber(visit.startDay) or 0) >= 28 and number % 3 == 0 then
            offers[#offers + 1] = lot("hunting-rifle", { "Base.HuntingRifle" },
                { { axe, disinfectant, unopened } })
        end
        return offers
    end
    if visit.traderId == "dovie" then
        local bandagePay = { { { types = tins, count = 1,
            label = "UI_SC_Trader_UnopenedTins", quality = "sealed" } } }
        return {
            lot("bandages-1", { "Base.Bandage", "Base.Bandage" }, bandagePay),
            lot("bandages-2", { "Base.Bandage", "Base.Bandage" }, bandagePay),
            lot("medicine", { "Base.AlcoholWipes", "Base.WaterPurificationTablets" },
                { { wanted("Base.HandTorch", 1, "torch") } }),
        }
    end
    if visit.traderId == "clovis" then
        local nine = U().stableHash(visit.id) % 2 == 0
        local ammunition = {}
        for index = 1, 6 do ammunition[index] = nine and "Base.Bullets9mm" or "Base.Bullets45" end
        return {
            lot("pistol", { nine and "Base.Pistol" or "Base.Pistol2" }, { { axe, disinfectant } }),
            lot("magazine", { nine and "Base.9mmClip" or "Base.45Clip" },
                { { wanted("Base.DuctTape", 1, "full") } }),
            lot("pistol-ammo", ammunition, { { unopened } }),
        }
    end
    return nil
end

function Catalog.get(traderId)
    return traders[traderId]
end

local function validIdentity(identity)
    return type(identity) == "table"
        and type(identity.id) == "string" and #identity.id > 0 and #identity.id <= 160
        and type(identity.nativeId) == "number" and identity.nativeId == math.floor(identity.nativeId)
        and identity.nativeId >= 0 and identity.nativeId <= 2147483647
end

function Catalog.validateManifest(visit)
    if type(visit) ~= "table" or type(visit.id) ~= "string" then return false end
    local specs, manifest = definitions(visit), visit.manifest
    if not specs or type(manifest) ~= "table" or #manifest ~= #specs then return false end
    local seen, nativeIds = {}, {}
    for index, offer in ipairs(specs) do
        local row = manifest[index]
        if type(row) ~= "table" or row.id ~= offer.id or type(row.sold) ~= "boolean"
            or type(row.stock) ~= "table" or #row.stock ~= #offer.goods
            or type(row.received) ~= "table" or (not row.sold and #row.received > 0)
            or #row.received > 4 then return false end
        if row.sold then
            local matchingPrice = false
            for _, alternative in ipairs(offer.alternatives) do
                local count = 0
                for _, requirement in ipairs(alternative) do count = count + requirement.count end
                if count == #row.received then matchingPrice = true break end
            end
            if not matchingPrice then return false end
        end
        for _, identities in ipairs({ row.stock, row.received }) do
            for _, identity in ipairs(identities) do
                if not validIdentity(identity) or seen[identity.id] or nativeIds[identity.nativeId] then return false end
                seen[identity.id], nativeIds[identity.nativeId] = true, true
            end
        end
    end
    return true
end

local function identityOf(item, create)
    local id = U().itemStableId(item, create)
    local nativeId = tonumber(call(item, "getID"))
    local value = { id = id, nativeId = nativeId }
    return validIdentity(value) and value or nil
end

local function deleteExact(inventory, item)
    local result, called = U().call(inventory, "Remove", item)
    if called and result ~= false and call(item, "getContainer") ~= inventory then
        if U().touchInventoryIndex then U().touchInventoryIndex(inventory) end
        return true
    end
    return false
end

local function equip(actor, item)
    local location = call(item, "getBodyLocation") or call(item, "canBeEquipped")
    if not location then return false end
    local value, called = U().call(actor, "setWornItem", location, item)
    return called and value ~= false
        and (call(actor, "getWornItem", location) == item or call(actor, "isEquippedClothing", item) == true)
end

local saleGuns = { ["Base.HuntingRifle"] = true, ["Base.Pistol"] = true, ["Base.Pistol2"] = true }
local saleMagazines = { ["Base.9mmClip"] = true, ["Base.45Clip"] = true }
local function safeSaleItem(item, itemType)
    if saleGuns[itemType] then
        local maximum = tonumber(call(item, "getConditionMax"))
        return maximum and tonumber(call(item, "getCondition")) == math.floor(maximum / 2)
            and tonumber(call(item, "getCurrentAmmoCount")) == 0
            and call(item, "isRoundChambered") == false
            and call(item, "isContainsClip") == false
    end
    if saleMagazines[itemType] then return tonumber(call(item, "getCurrentAmmoCount")) == 0 end
    return true
end

local function setSaleCondition(item, itemType)
    if saleGuns[itemType] then
        local max = tonumber(call(item, "getConditionMax"))
        if not max or max < 2 then return false end
        U().call(item, "setCondition", math.floor(max / 2))
        U().call(item, "setRoundChambered", false)
        U().call(item, "setContainsClip", false)
    end
    if saleGuns[itemType] or saleMagazines[itemType] then
        U().call(item, "setCurrentAmmoCount", 0)
    end
    return safeSaleItem(item, itemType)
end

function Catalog.install(actor, visit)
    if type(visit) ~= "table" or type(visit.id) ~= "string" then return false, "invalid_trader_visit" end
    if visit.manifest ~= nil then
        if Catalog.validateManifest(visit) then return true end
        return false, "invalid_trader_manifest"
    end
    local trader, specs = Catalog.get(visit.traderId), definitions(visit)
    local inventory = actor and call(actor, "getInventory")
    if not trader or not inventory then return false, "trade_actor_unavailable" end

    local added, worn, attached, displaced = {}, {}, nil, {}
    local function add(itemType)
        local item = U().addItem(inventory, itemType)
        if item then added[#added + 1] = item end
        return item
    end
    local function abort(reason)
        if attached then U().call(actor, "removeAttachedItem", attached) end
        for _, item in ipairs(worn) do U().call(actor, "removeWornItem", item, false) end
        for _, item in ipairs(displaced) do equip(actor, item) end
        for _, item in ipairs(added) do deleteExact(inventory, item) end
        U().call(actor, "resetModelNextFrame")
        return false, reason
    end

    if not visit.renewing then
        for _, itemType in ipairs(trader.clothing) do
            local item = add("Base." .. itemType)
            if not item then return abort("trader_kit_unavailable") end
            local location = call(item, "getBodyLocation") or call(item, "canBeEquipped")
            local previous = location and call(actor, "getWornItem", location)
            if previous then displaced[#displaced + 1] = previous end
            worn[#worn + 1] = item
            if not equip(actor, item) then return abort("trader_kit_unavailable") end
        end
        for _, itemType in ipairs(trader.personal or {}) do
            if not add("Base." .. itemType) then return abort("trader_kit_unavailable") end
        end
        if trader.weapon then
            local weapon = add("Base." .. trader.weapon.type)
            if not weapon or not SC.OddballKit or not SC.OddballKit.loadFirearm then
                return abort("trader_kit_unavailable")
            end
            SC.OddballKit.loadFirearm(weapon, trader.weapon.rounds)
            U().call(actor, "setAttachedItem", trader.weapon.attachment, weapon)
            attached = weapon
            if call(actor, "getAttachedItem", trader.weapon.attachment) ~= weapon then
                return abort("trader_kit_unavailable")
            end
        end
        U().call(actor, "resetModelNextFrame")
    end

    local manifest = {}
    for _, spec in ipairs(specs) do
        local receipt = { id = spec.id, sold = false, stock = {}, received = {} }
        for _, itemType in ipairs(spec.goods) do
            local item = add(itemType)
            local identity = item and identityOf(item, true)
            if not identity or not setSaleCondition(item, itemType) then
                return abort("trader_stock_unavailable")
            end
            receipt.stock[#receipt.stock + 1] = identity
        end
        manifest[#manifest + 1] = receipt
    end
    visit.manifest = manifest
    if not Catalog.validateManifest(visit) then
        visit.manifest = nil
        return abort("invalid_trader_manifest")
    end
    return true
end

local function inventoryByIdentity(actor)
    local inventory = actor and call(actor, "getInventory")
    if not inventory then return nil end
    local rows = {}
    for _, item in ipairs(U().inventoryItemsDeep(inventory, 160, 12)) do
        local identity = identityOf(item, false)
        if identity then
            if rows[identity.id] == nil then
                rows[identity.id] = { item = item, nativeId = identity.nativeId,
                    container = call(item, "getContainer") }
            else rows[identity.id] = false end
        end
    end
    return rows
end

local function nativeRow(inventory, identity)
    local row = inventory and inventory[identity.id]
    return row and row.nativeId == identity.nativeId and row.container and row or nil
end

-- Offscreen restocking removes only the paid items and leftover lots listed
-- in the outgoing visit. The merchant keeps personal inventory and key.
function Catalog.clearStock(actor, visit)
    if not Catalog.validateManifest(visit) then return false, "invalid_trader_manifest" end
    local inventory = inventoryByIdentity(actor)
    if not inventory then return false, "inventory_unavailable" end
    for _, lotReceipt in ipairs(visit.manifest) do
        for _, identities in ipairs({ lotReceipt.stock, lotReceipt.received }) do
            for _, identity in ipairs(identities) do
                local row = nativeRow(inventory, identity)
                if inventory[identity.id] ~= nil and (not row or not deleteExact(row.container, row.item)) then
                    return false, "trader_stock_recovery_pending"
                end
            end
        end
    end
    return true
end

local function exactStock(inventory, spec, receipt)
    if receipt.sold then return nil, "trader_offer_sold" end
    local rows = {}
    for index, identity in ipairs(receipt.stock) do
        local row = nativeRow(inventory, identity)
        local itemType = spec.goods[index]
        if not row or U().itemType(row.item) ~= itemType
            or not safeSaleItem(row.item, itemType) then return nil, "trader_stock_unavailable" end
        rows[index] = row
    end
    return rows
end

local function locate(actor, player)
    local service = SC.TraderVisits
    local visit, reason
    if service and service.tradeActor then visit, reason = service.tradeActor(player, actor) end
    if not visit then return nil, reason or "trade_actor_unavailable" end
    if not Catalog.validateManifest(visit) then return nil, "invalid_trader_manifest" end
    return visit
end

function Catalog.offers(actor, player)
    local visit, reason = locate(actor, player)
    if not visit then return nil, reason end
    local specs, inventory, available = definitions(visit), inventoryByIdentity(actor), {}
    for index, spec in ipairs(specs) do
        local stock, unavailable = exactStock(inventory, spec, visit.manifest[index])
        available[index] = { id = spec.id, goods = spec.goods, alternatives = spec.alternatives,
            available = stock ~= nil, unavailable = unavailable }
    end
    return available, nil, visit
end

local function usedFraction(item)
    return tonumber(call(item, "getCurrentUsesFloat") or call(item, "getUsedDelta"))
end

local function paymentQuality(item, requirement, player)
    local attached = call(player, "getAttachedItems")
    if call(item, "isFavorite") == true or call(attached, "contains", item) == true then return false end
    local quality = requirement.quality
    if quality == "tool" or quality == "torch" then
        local condition = tonumber(call(item, "getCondition"))
        local max = tonumber(call(item, "getConditionMax"))
        if not condition or not max or condition < max / 2 then return false end
        if quality == "torch" then return (usedFraction(item) or 0) > 0 end
    elseif quality == "full" then
        return (usedFraction(item) or 0) >= 0.999
    elseif quality == "disinfectant" then
        local fluid = call(item, "getFluidContainer")
        local amount, capacity = tonumber(call(fluid, "getAmount")), tonumber(call(fluid, "getCapacity"))
        local alcohol = Fluid and Fluid.RubbingAlcohol
        if not alcohol and Fluid and type(Fluid.Get) == "function" and FluidType and FluidType.RubbingAlcohol then
            local ok, resolved = pcall(Fluid.Get, FluidType.RubbingAlcohol)
            if ok then alcohol = resolved end
        end
        return amount and capacity and capacity > 0 and amount >= capacity - 0.001
            and alcohol ~= nil and call(fluid, "isPureFluid", alcohol) == true
    elseif quality == "sealed" then
        return call(item, "isRotten") ~= true and call(item, "isBurnt") ~= true
    end
    return true
end

local function lookupOffer(visit, offerId, option)
    for index, spec in ipairs(definitions(visit)) do
        if spec.id == offerId and spec.alternatives[option] then
            return spec, visit.manifest[index], spec.alternatives[option]
        end
    end
    return nil
end

function Catalog.quote(actor, player, offerId, option)
    local visit, reason = locate(actor, player)
    if not visit then return nil, reason end
    local spec, receipt, requirements = lookupOffer(visit, offerId, option)
    if not spec then return nil, "invalid_trade_selection" end
    local stock, stockReason = exactStock(inventoryByIdentity(actor), spec, receipt)
    if not stock then return nil, stockReason end
    local payment = SC.Trade.visitorRequirements(player, requirements, paymentQuality)
    if not payment then return nil, "trader_payment_missing" end
    return { visitId = visit.id, offerId = offerId, option = option,
        actor = actor, player = player, stock = stock, payment = payment,
        goods = spec.goods, requirements = requirements }
end

local function acceptsPayment(requirements, rows, player)
    local index = 0
    for _, requirement in ipairs(requirements) do
        for _ = 1, requirement.count do
            index = index + 1
            local item = rows[index] and rows[index].item
            if not item then return false end
            local itemType = U().itemType(item)
            local matches = itemType == requirement.type
            for _, allowed in ipairs(requirement.types or {}) do
                if itemType == allowed then matches = true break end
            end
            if not matches or not paymentQuality(item, requirement, player) then return false end
        end
    end
    return index == #rows
end

function Catalog.confirm(quote)
    if type(quote) ~= "table" then return false, "invalid_trade_selection" end
    local visit, reason = locate(quote.actor, quote.player)
    if not visit or visit.id ~= quote.visitId then return false, reason or "trade_selection_changed" end
    local spec, receipt, requirements = lookupOffer(visit, quote.offerId, quote.option)
    if not spec then return false, "invalid_trade_selection" end
    if receipt.sold then return false, "trader_offer_sold" end
    local received = {}
    local function validate(payment, goods, live)
        if live ~= visit or receipt.sold or not acceptsPayment(requirements, payment, quote.player) then
            return false, "trade_selection_changed"
        end
        local exact = exactStock(inventoryByIdentity(quote.actor), spec, receipt)
        if not exact or #goods ~= #exact then return false, "trade_selection_changed" end
        for index, row in ipairs(exact) do
            if goods[index].item ~= row.item or goods[index].container ~= row.container then
                return false, "trade_selection_changed"
            end
        end
        for index, row in ipairs(payment) do
            received[index] = identityOf(row.item, true)
            if not received[index] then return false, "trade_selection_changed" end
        end
        local expected = {}
        for index, row in ipairs(visit.manifest) do
            expected[index] = row == receipt and {
                id = row.id, stock = row.stock, sold = true, received = received,
            } or row
        end
        return Catalog.validateManifest({
            id = visit.id, traderId = visit.traderId, startDay = visit.startDay,
            wagonNumber = visit.wagonNumber, manifest = expected,
        }), "trade_selection_changed"
    end
    return SC.Trade.barterWithActor(quote.actor, quote.player, quote.payment, quote.stock, {
        visitId = visit.id, validate = validate,
        finalize = function()
            receipt.sold, receipt.received = true, received
            return true
        end,
        compensate = function()
            receipt.sold, receipt.received = false, {}
            return true
        end,
    })
end
