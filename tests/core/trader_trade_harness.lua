-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local Catalog, Trade = SC.TraderCatalog, SC.Trade
local checks = 0
local function check(value, message)
    checks = checks + 1
    assert(value, tostring(checks) .. ": " .. message)
end

local records, visits, archivedOwners = {}, {}, {}
SC.Registry = {
    byId = function(id) return records[id] end,
    idOf = function(actor) return actor.id end,
}
SC.TraderVisits = {
    retainsTradeOwner = function(id) return archivedOwners[id] == true end,
    tradeActor = function(player, actor)
        if player and actor and not actor.unsafe then return visits[actor.id] end
    end,
}
SC.PersonalItems = { isProtected = function(item) return item.personal == true end }
SC.GameplayUtil.canSee = function() return true end
Fluid = { RubbingAlcohol = {} }
if SC.OddballKit == nil then
    SC.OddballKit = { loadFirearm = function(weapon, count) weapon.ammo = count end }
end

local nextId = 100
local function item(fullType)
    nextId = nextId + 1
    local value = { fullType = fullType, id = nextId, data = {}, condition = 10, charge = 1,
        ammo = 3, clip = true, chambered = true, weight = 1 }
    value.modData = value.data
    function value:getFullType() return self.fullType end
    function value:getID() return self.id end
    function value:setID(id) self.id = id end
    function value:getModData() return self.data end
    function value:getContainer() return self.container end
    function value:getWorldItem() return nil end
    function value:getInventory() return nil end
    function value:getCondition() return self.condition end
    function value:getConditionMax() return 10 end
    function value:setCondition(condition) self.condition = condition end
    function value:isFavorite() return self.favorite == true end
    function value:setFavorite(favorite) self.favorite = favorite end
    function value:isRotten() return self.rotten == true end
    function value:getCurrentUsesFloat() return self.charge end
    function value:getFluidContainer() return self.fluid end
    function value:getActualWeight() return self.weight end
    function value:getBodyLocation() return self.fullType end
    function value:getCurrentAmmoCount() return self.ammo end
    function value:setCurrentAmmoCount(count) self.ammo = count end
    function value:isContainsClip() return self.clip end
    function value:setContainsClip(contains) self.clip = contains end
    function value:isRoundChambered() return self.chambered end
    function value:setRoundChambered(chambered) self.chambered = chambered end
    return value
end

local function inventory()
    local value = { items = {}, capacity = 1000 }
    function value:getItems() return self.items end
    function value:getCapacityWeight()
        local weight = 0
        for _, held in ipairs(self.items) do weight = weight + held.weight end
        return weight
    end
    function value:getEffectiveCapacity() return self.capacity end
    function value:hasRoomFor(_, incoming) return self:getCapacityWeight() + incoming.weight <= self.capacity end
    function value:AddItem(incoming)
        local added = type(incoming) == "string" and item(incoming) or incoming
        if self.rejectAlways == added then return false end
        if self.rejectOnce == added then
            self.rejectOnce = nil
            return false
        end
        self.items[#self.items + 1] = added
        added.container = self
        return added
    end
    function value:Remove(held)
        for index, current in ipairs(self.items) do
            if current == held then
                table.remove(self.items, index)
                held.container = nil
                return
            end
        end
        return false
    end
    return value
end

local function actor(id)
    local value = { id = id, inventory = inventory(), worn = {}, attached = {} }
    function value:getInventory() return self.inventory end
    function value:getX() return self.x or 1 end
    function value:getY() return 1 end
    function value:getZ() return 0 end
    function value:setWornItem(location, held) self.worn[location] = held end
    function value:getWornItem(location) return self.worn[location] end
    function value:setAttachedItem(location, held) self.attached[location] = held end
    function value:getAttachedItem(location) return self.attached[location] end
    function value:getAttachedItems()
        return { contains = function(_, item)
            for _, held in pairs(self.attached) do if item == held then return true end end
            return false
        end }
    end
    function value:getPrimaryHandItem() return self.primary end
    records[id] = { actor = value }
    return value
end

local function merchant(role, tag, day, number)
    local visit = { traderId = role, id = tag, startDay = day, wagonNumber = number }
    local caller = actor(tag)
    visits[caller.id] = visit
    local ok, reason = Catalog.install(caller, visit)
    check(ok, "install " .. role .. " " .. tostring(reason))
    return caller, visit
end

do
    local customer = actor("weapon-flag-test")
    local weapon = customer.inventory:AddItem("Base.LFProbeA")
    local other = customer.inventory:AddItem("Base.LFProbeB")
    function weapon:IsWeapon() return true end
    local rows = assert(Trade.playerCatalog(customer))
    check(#rows == 2 and rows[1].item == weapon and rows[1].category == "weapon"
        and rows[2].item == other and rows[2].category ~= "weapon",
        "trade classifies the exact stock weapon flag without a weapon name heuristic")
end
local player = actor("player")
local hester, visit = merchant("hester", "hester-v1", 10, 1)
local hesterCount = #hester.inventory.items
check(Catalog.validateManifest(visit) and #visit.manifest == 4, "valid four-lot grocery manifest")
check(Catalog.install(hester, visit) and #hester.inventory.items == hesterCount, "install is idempotent")
check(hester:getWornItem("Base.Hat_VisorRed") ~= nil and hester:getWornItem("Base.Apron_White") ~= nil,
    "grocer's wardrobe is equipped")
local key = hester.inventory:AddItem("Base.CarKey")
key.data.LF_TraderKey = "private-hester-key"
local wornMarker = hester:getWornItem("Base.Hat_VisorRed")
local partial, equipped = player.inventory:AddItem("Base.Battery"), player.inventory:AddItem("Base.Battery")
partial.charge, player.primary = 0.5, equipped
local fav = player.inventory:AddItem("Base.Battery")
fav.favorite = true
local battery = player.inventory:AddItem("Base.Battery")
local tape = player.inventory:AddItem("Base.DuctTape")
local quote, reason = Catalog.quote(hester, player, "ration-corn", 1)
check(quote and quote.payment[1].item == battery, "skip partly spent, carried-in-hand and favourite batteries")
local alternative = Catalog.quote(hester, player, "ration-corn", 2)
check(alternative and alternative.payment[1].item == tape, "same lot may instead cost a roll of tape")
local keySwap, keyReason = Trade.barterWithActor(hester, player, alternative.payment, {
    { item = key, container = hester.inventory },
}, {
    visitId = visit.id, validate = function() return true end,
})
check(not keySwap and keyReason == "protected_trade_item"
    and key.container == hester.inventory and tape.container == player.inventory,
    "even direct barter cannot expose the exact private key")

quote.payment[1].item = key
check(not Catalog.confirm(quote) and key.container == hester.inventory,
    "merchant's personal key cannot stand in for an exact player-owned payment")
quote = Catalog.quote(hester, player, "ration-corn", 1)
local nativeTin, nativeWater = quote.stock[1].item, quote.stock[2].item
battery.charge = 0.75
check(not Catalog.confirm(quote) and battery.container == player.inventory,
    "a payment drained after review remains with the player")
battery.charge = 1
player.inventory.capacity = player.inventory:getCapacityWeight()
local ok
ok, reason = Catalog.confirm(quote)
check(not ok and reason == "player_inventory_full" and battery.container == player.inventory
    and nativeTin.container == hester.inventory and not visit.manifest[1].sold, "combined player capacity rolls back both sides")
player.inventory.capacity = 1000
player.inventory.rejectOnce = nativeWater
ok, reason = Catalog.confirm(quote)
check(not ok and reason == "destination_add_failed" and battery.container == player.inventory
    and nativeTin.container == hester.inventory and nativeWater.container == hester.inventory
    and not visit.manifest[1].sold, "partial attachment failure returns every original object")
hester.unsafe = true
check(not Catalog.confirm(quote) and nativeWater.container == hester.inventory, "danger invalidates the quote")
hester.unsafe = false
check(Catalog.confirm(quote) and battery.container == hester.inventory and nativeTin.container == player.inventory
    and nativeWater.container == player.inventory and visit.manifest[1].sold
    and #visit.manifest[1].received == 1, "success moves concrete native instances and records the paid lot")
check(not Catalog.confirm(alternative) and tape.container == player.inventory,
    "other quote of a sold lot does not sell the items again")
check(Catalog.validateManifest(visit), "completed exchange remains a valid plain snapshot")

local persisted = assert(SC.StableValue.copyStrict(visit, { maxDepth = 16, maxEntries = 2048 }))
local restored = actor(hester.id)
for _, original in ipairs(hester.inventory.items) do
    local physical = restored.inventory:AddItem(original.fullType)
    physical.id, physical.data, physical.modData = original.id, original.data, original.data
    physical.personal = original.personal
end
visits[restored.id] = persisted
check(not Catalog.quote(restored, player, "ration-corn", 2)
    and Catalog.quote(restored, player, "ration-beans", 2), "cold native actor preserves past sales and unused lots")
local duplicate = restored.inventory:AddItem("Base.TinnedBeans")
local liveQuote = Catalog.quote(restored, player, "ration-beans", 2)
duplicate.data = liveQuote.stock[1].item.data
check(not Catalog.quote(restored, player, "ration-beans", 2), "ambiguous physical proof disables just that stock")
restored.inventory:Remove(duplicate)
local secondTin = liveQuote.stock[1].item
local nativeId = secondTin.id
secondTin.id = nativeId + 32000
check(not Catalog.quote(restored, player, "ration-beans", 2), "different native id cannot impersonate saved stock")
secondTin.id = nativeId
check(Catalog.clearStock(restored, persisted), "offscreen accounting removes leftover stock and paid goods")
local remaining = {}
for _, held in ipairs(restored.inventory.items) do remaining[held.fullType] = true end
check(remaining["Base.CarKey"] and remaining["Base.Hat_VisorRed"] and not remaining["Base.Battery"]
    and not remaining["Base.WaterRationCan"], "restock cleanup retains personal kit and key")
local nextVisit = { id = "hester-v2", traderId = "hester", startDay = 20, renewing = true }
local kitCount = #restored.inventory.items
check(Catalog.install(restored, nextVisit) and #restored.inventory.items == kitCount + 8,
    "returning grocer receives only new stock")
check(wornMarker.container == hester.inventory, "original actor's kit was never moved in a sale")

local errol, first = merchant("errol", "wagon-one", 27, 1)
local firstOffers = Catalog.offers(errol, player)
check(#first.manifest == 1 and #firstOffers[1].goods == 6 and firstOffers[1].goods[1] == "Base.ShotgunShells",
    "first wagon offers six shells and no rifle")
local wagonTwo = merchant("errol", "wagon-two", 29, 2)
local secondOffers = Catalog.offers(wagonTwo, player)
check(#secondOffers[1].goods == 8 and secondOffers[1].goods[1] == "Base.308Bullets",
    "even wagons carry eight compatible rifle rounds")
local wagonThree = merchant("errol", "wagon-three", 29, 3)
local axe = player.inventory:AddItem("Base.HandAxe")
local disinfectant = player.inventory:AddItem("Base.Disinfectant")
local fluid = { amount = 0.5, pure = true }
function fluid:getCapacity() return 1 end
function fluid:getAmount() return self.amount end
function fluid:isPureFluid(what) return self.pure and what == Fluid.RubbingAlcohol end
disinfectant.fluid = fluid
player.inventory:AddItem("Base.CannedCornOpen")
player.inventory:AddItem("Base.CannedSardines").rotten = true
player.inventory:AddItem("Base.CannedSardines")
check(not Catalog.quote(wagonThree, player, "hunting-rifle", 1), "open and rotten cans or half-empty disinfectant fail")
player.inventory:AddItem("Base.CannedPineapple")
fluid.amount, axe.condition = 1, 4
check(not Catalog.quote(wagonThree, player, "hunting-rifle", 1), "axe must meet minimum condition")
axe.condition = 5
local rifle = Catalog.quote(wagonThree, player, "hunting-rifle", 1)
check(rifle and #rifle.payment == 4 and #rifle.stock == 1 and rifle.stock[1].item.condition == 5
    and rifle.stock[1].item.ammo == 0 and not rifle.stock[1].item.chambered and not rifle.stock[1].item.clip,
    "rare rifle price is physical and the rifle is worn and unloaded")
check(wagonThree:getAttachedItem("Rifle On Back") ~= rifle.stock[1].item, "personal rifle is outside the price list")
fluid.pure = false
check(not Catalog.confirm(rifle), "full wrong fluid cannot close a sale")

local dovie, dovieVisit = merchant("dovie", "dovie-monthone", 12, 1)
local dovieLots = Catalog.offers(dovie, player)
check(#dovieVisit.manifest == 3 and #dovieLots[1].goods == 2 and #dovieLots[2].goods == 2
    and #dovieLots[3].goods == 2, "walking medic has four bandages and a separate wipe-and-tablet lot")
local torch = player.inventory:AddItem("Base.HandTorch")
torch.charge = 0
check(not Catalog.quote(dovie, player, "medicine", 1), "a flat flashlight cannot buy medicine")
torch.charge = 0.1
check(Catalog.quote(dovie, player, "medicine", 1), "a working flashlight can buy medicine")

local clovis = merchant("clovis", "clovis-monthone", 19, 1)
local clovisLots = Catalog.offers(clovis, player)
local handgun = clovisLots[1].goods[1]
local nine = handgun == "Base.Pistol"
check((nine or handgun == "Base.Pistol2")
    and clovisLots[2].goods[1] == (nine and "Base.9mmClip" or "Base.45Clip")
    and clovisLots[3].goods[1] == (nine and "Base.Bullets9mm" or "Base.Bullets45")
    and #clovisLots[3].goods == 6, "handgun, empty magazine and six rounds share one caliber")
check(clovis:getAttachedItem("Holster Left"):getFullType() == "Base.Revolver_Short"
    and clovis:getAttachedItem("Holster Right") == nil, "the left holster holds his personal revolver")
fluid.pure = true
player:setAttachedItem("Belt Left", axe)
local spare = player.inventory:AddItem("Base.HandAxe")
local pistol = Catalog.quote(clovis, player, "pistol", 1)
check(pistol and pistol.payment[1].item == spare, "a belt axe is protected when an eligible spare exists")
player:setAttachedItem("Belt Right", spare)
check(not Catalog.confirm(pistol) and spare.container == player.inventory,
    "attaching reviewed payment prevents confirmation")
check(not Catalog.quote(clovis, player, "pistol", 1), "attached axes alone are unavailable as tender")

local vendor, coldVisit = merchant("hester", "recovery-hester", 15, 1)
local buyer = actor("recovery-buyer")
local payment = buyer.inventory:AddItem("Base.DuctTape")
local failureQuote = Catalog.quote(vendor, buyer, "ration-corn", 2)
check(failureQuote ~= nil, "merchant recovery scenario can quote the ration lot")
local detached = failureQuote.stock[1].item
local stockIdentity = coldVisit.manifest[1].stock[1]
buyer.inventory.rejectOnce = detached
vendor.inventory.rejectAlways = detached
local successful, failure = Catalog.confirm(failureQuote)
check(not successful and failure == "transaction_rollback_failed" and detached.container == nil,
    "failed player insertion and failed vendor rollback leave exactly one proved-detached row")
check(payment.container == buyer.inventory and not coldVisit.manifest[1].sold,
    "the interrupted barter leaves the payment with its buyer and the lot unsold")
local worldCopy = assert(SC.StableValue.copyStrict(coldVisit, { maxDepth = 16, maxEntries = 2048 }))
local pending = assert(Trade.export())
check(#pending.entries == 1 and pending.entries[1].detachedProof
    and pending.entries[1].itemState.roots[1].nativeId == stockIdentity.nativeId,
    "interrupted vendor stock saves its original native ID alongside the detached proof")
records[vendor.id], visits[vendor.id], archivedOwners[vendor.id] = nil, nil, true
for _ = 1, 10 do
    SC_TEST_CLOCK = SC_TEST_CLOCK + 65000
    Trade.recoverPending(buyer)
end
local archived = assert(Trade.export()).entries[1]
check(archived and archived.phase == "recovery_pending" and archived.attempts == 0
    and detached.container == nil and payment.container == buyer.inventory,
    "archived merchant recovery survives more than the generic age and quarantine retention without a stale actor")

local legacy = assert(SC.StableValue.copyStrict(pending, { maxDepth = 20, maxEntries = 4096 }))
legacy.entries[1].phase = "recovery_quarantined"
legacy.entries[1].quarantineReason = "owner_unavailable"
local pressure = assert(SC.StableValue.copyStrict(legacy, { maxDepth = 20, maxEntries = 4096 }))
local ordinary = assert(SC.StableValue.copyStrict(pressure.entries[1], { maxDepth = 20, maxEntries = 4096 }))
ordinary.recoveryId, ordinary.serial, ordinary.factionId = "zz:ordinary-quarantine", 2, "faction-ordinary"
ordinary.itemState.roots[1].modData.LF_TradeRecoveryId = ordinary.recoveryId
pressure.serial, pressure.entries[2] = 2, ordinary
archivedOwners[vendor.id] = nil
local savedLimit = SC.Config._setForTests("tradeRecoveryMaxQuarantinedEntries", 1)
Trade.reset()
check(Trade.restore(pressure) and assert(Trade.export()).entries[1].recoveryId == legacy.entries[1].recoveryId,
    "journal restore leaves time for the later trader profile restore to prove ownership under quota pressure")
SC.Config._setForTests("tradeRecoveryMaxQuarantinedEntries", savedLimit)
Trade.reset()
check(Trade.restore(legacy), "isolated legacy trader row restores cleanly")
archivedOwners[vendor.id] = true
Trade.recoverPending(buyer)
archived = assert(Trade.export()).entries[1]
check(archived and archived.phase == "recovery_pending" and archived.attempts == 0,
    "a legacy owner-unavailable quarantine resumes waiting once the exact archived profile is restored")

local reload = actor(vendor.id)
for _, original in ipairs(vendor.inventory.items) do
    local liveItem = reload.inventory:AddItem(original.fullType)
    liveItem.id, liveItem.data, liveItem.modData = original.id, original.data, original.data
end
visits[reload.id] = worldCopy
local coldJournal = assert(Trade.export())
Trade.reset()
check(Trade.restore(coldJournal), "cold state validates without any retained live rollback objects")
InventoryItemFactory = { CreateItem = item }
local markedImpostor = buyer.inventory:AddItem(detached.fullType)
for marker, value in pairs(pending.entries[1].itemState.roots[1].modData) do
    markedImpostor.data[marker] = value
end
check(not Trade.prepareActorLifecycle(reload, buyer)
    and Trade.pendingRecoveryCount() == 1 and markedImpostor.container == buyer.inventory,
    "a matching recovery marker cannot substitute for the original native identity")
for _ = 1, 10 do Trade.recoverPending(buyer, 1, true) end
check(assert(Trade.export()).entries[1].phase == "recovery_quarantined",
    "an actual ownership conflict still reaches terminal quarantine")
SC_TEST_CLOCK = SC_TEST_CLOCK + 601000
Trade.recoverPending(buyer)
check(Trade.hasPendingActor(reload) and Trade.hasPendingFaction("trader:" .. reload.id)
    and not Trade.prepareActorLifecycle(reload, buyer),
    "an exact live trader's terminal journal still prevents restocking until ownership is safe")
buyer.inventory:Remove(markedImpostor)
local unmarkedOriginal = reload.inventory:AddItem(detached.fullType)
unmarkedOriginal.id = stockIdentity.nativeId
Trade.recoverPending(buyer, 1, true)
check(Trade.pendingRecoveryCount() == 1 and unmarkedOriginal.container == reload.inventory,
    "the original native identity without its marker cannot be mistaken for proven absence")
reload.inventory:Remove(unmarkedOriginal)
check(Trade.prepareActorLifecycle(reload, buyer),
    "the revived trader can clear old stock only after exact rollback succeeds")
local unresolved = assert(Trade.export()).entries[1]
check(Trade.pendingRecoveryCount() == 0, "cold recovery reconstructs the exact vendor stock: "
    .. tostring(unresolved and unresolved.rollbackReason))
local retried = Catalog.quote(reload, buyer, "ration-corn", 2)
check(retried and retried.stock[1].item ~= detached
    and retried.stock[1].item.id == stockIdentity.nativeId
    and retried.stock[1].item.data.LF_ItemStableId == stockIdentity.id,
    "the cold recovered item is re-offered with both of its original identities")
check(Catalog.confirm(retried) and payment.container == reload.inventory,
    "the restored lot can exchange exactly once")
check(Catalog.clearStock(reload, worldCopy), "exact rollback recovery keeps the vendor eligible to restock")

local function boundedUnownedRecovery(source, label)
    Trade.reset()
    check(Trade.restore(source), label .. " can restore the checked journal envelope")
    SC_TEST_CLOCK = SC_TEST_CLOCK + 31000
    Trade.recoverPending(buyer)
    local terminal = assert(Trade.export()).entries[1]
    check(terminal and terminal.phase == "recovery_quarantined", label .. " is bounded by ordinary age")
    SC_TEST_CLOCK = SC_TEST_CLOCK + 601000
    Trade.recoverPending(buyer)
    check(Trade.pendingRecoveryCount() == 0, label .. " expires from terminal quarantine")
end

records[reload.id], visits[reload.id], archivedOwners[reload.id] = nil, nil, nil
boundedUnownedRecovery(pending, "trader recovery without a retained profile")
local mismatched = assert(SC.StableValue.copyStrict(pending, { maxDepth = 20, maxEntries = 4096 }))
mismatched.entries[1].factionId = "trader:other-id"
archivedOwners[reload.id] = true
boundedUnownedRecovery(mismatched, "recovery with a mismatched exact trader context")

print("TRADER_TRADE_PASS checks=" .. tostring(checks))
