-- SPDX-License-Identifier: MIT
local SC, T = LivingFellows, INTEGRATION_TEST
local I = SC.ExpeditionIntegration
local checks = 0
local function check(value, label)
    checks = checks + 1
    assert(value, "expedition integration " .. checks .. ": " .. label)
end
local rootItem = T.item("root", "tools")
local bagItem = T.item("bagged", "food")
bagItem.safeFood = true
local unrelated = T.item("personal", "tools")
local bag = T.item("pack", "container")
bag.nested = T.container({ bagItem })
bag.nested.getContainingItem = function() return bag end
local a = T.actor("a", "Alice", { bag, unrelated })
local b = T.actor("b", "Bob", { rootItem })
T.storage("tools-1", "tools", {}, 4)
T.storage("food-1", "food", {}, 4)
local mission = { radioSession = "trip:1", homeBaseId = "camp:1",
    restockBaseDuty = false, commandSerials = { a = 0, b = 0 },
    roster = { { id = "a", name = "Alice", actor = a },
        { id = "b", name = "Bob", actor = b } },
    scout = { search = { request = { category = "useful", quantity = 2 },
        acquisitions = { { id = "bagged", itemType = bagItem.fullType,
            memberId = "a" }, { id = "root", itemType = rootItem.fullType,
            memberId = "b" } } } },
}
local record = I.create(mission)
check(I.valid(record), "created exact receipt ledger is valid")
I.refresh(record)
local status = I.summary(record)
check(status.requested == 2 and status.collected == 2
    and status.broughtBack == 2 and status.stored == 0
    and status.items[1].reason == nil,
    "returned counts precede verified storage")
do
    local invalid = I.copy(record)
    invalid.items[1].id = ""
    local validate, validations = I.valid, 0
    I.valid = function(value)
        validations = validations + 1
        return validate(value)
    end
    check(not I.wants(record, { id = "nonmember" }) and validations == 0,
        "an unassigned camp actor skips receipt validation, got " .. validations .. " validations")
    check(I.wants(record, b) and validations == 1,
        "an assigned carrier still validates the ledger and claims work")
    check(not I.wants(invalid, b) and validations == 2,
        "an assigned carrier still rejects a damaged receipt")
    check(not I.wants({ members = { false } }, b) and validations == 2,
        "an unreadable roster cannot offer cargo work")
    I.valid = validate
end
check(select(2, I.update(record, a)) == "receipt_taken_from_bag"
    and bagItem.container == a.inventory,
    "nested bag item is staged by identity")
local resumed = I.copy(record)
I.reset()
local oldNavigation, oldResolveObject = SC.Navigation, SC.BaseLife.resolveObject
local routeChecks = 0
SC.BaseLife.resolveObject = function(storage) return storage end
SC.Navigation = { selectInteraction = function(_, _, _, choices)
    routeChecks = routeChecks + 1
    if routeChecks == 1 then return nil, "pending" end
    return choices[1], "selected"
end }
check(select(2, I.update(resumed, a)) == "storage_route_pending"
    and T.moves == 1 and bagItem.container == a.inventory,
    "a pending storage route keeps the exact receipt in the carrier inventory")
check(I.valid(resumed) and select(2, I.update(resumed, a))
        == "expedition_supply_stored"
    and select(2, I.update(resumed, b)) == "expedition_supply_stored",
    "both real carriers deposit their own receipts")
SC.Navigation, SC.BaseLife.resolveObject = oldNavigation, oldResolveObject
status = I.summary(resumed)
check(status.stored == 2 and status.pending == 0 and T.moves == 3,
    "one bag stage and two deposits, no copied item")
check(type(T.lastDepositOptions) == "table"
    and T.lastDepositOptions.movementPriority == 60,
    "expedition carrier has right of way over routine base traffic to storage")
check(unrelated.container == a.inventory,
    "unrelated personal gear is untouched")
check(I.copy(resumed) and I.valid(I.copy(resumed)),
    "delivery ledger survives save copy")

local movedBagItem = T.item("moved-bag-item", "food")
bag.nested.items = { movedBagItem }
movedBagItem.container = bag.nested
mission.radioSession = "trip:moved-bag"
mission.scout.search.acquisitions = { { id = movedBagItem.id,
    itemType = movedBagItem.fullType, memberId = "a" } }
local movedBag = I.create(mission)
I.refresh(movedBag)
local playerBag = T.container({ bag })
for index, item in ipairs(a.inventory.items) do
    if item == bag then table.remove(a.inventory.items, index) break end
end
check(select(2, I.update(movedBag, a)) == "delivery_not_ready"
    and movedBagItem.container == bag.nested
    and bag.container == playerBag,
    "a bag moved to someone else invalidates its cached carrier")
playerBag.items = {}
a.inventory.items[#a.inventory.items + 1] = bag
bag.container = a.inventory

local walking = T.item("walking", "food")
a.inventory.items[#a.inventory.items + 1] = walking
walking.container = a.inventory
mission.radioSession = "trip:remote"
mission.scout.search.acquisitions = { { id = "walking",
    itemType = walking.fullType, memberId = "a" } }
local remote = I.create(mission)
local inside = SC.BaseLife.isInside
SC.BaseLife.isInside = function(holder)
    return holder ~= a
end
I.refresh(remote)
check(I.summary(remote).broughtBack == 0 and not I.wants(remote, a),
    "an off-camp encounter neither credits nor diverts the carrier")
SC.BaseLife.isInside = inside
I.refresh(remote)
check(I.summary(remote).broughtBack == 1,
    "the exact item counts as brought back only at camp")
SC.BaseLife.isInside = function(holder) return holder ~= a end
T.reach = a
I.reset()
check(I.wants(I.copy(remote), a),
    "a returned carrier keeps delivery while crossing the camp reach band")
SC.BaseLife.isInside, T.reach = inside, nil

local fullItem = T.item("full", "tools")
a.inventory.items[#a.inventory.items + 1] = fullItem
fullItem.container = a.inventory
local general = T.storage("general-1", "general", {}, 0)
T.storages[1].container.capacity = 1
mission.radioSession = "trip:2"
local readyFood = T.item("ready-food", "food")
readyFood.safeFood = true
a.inventory.items[#a.inventory.items + 1] = readyFood
readyFood.container = a.inventory
mission.scout.search.acquisitions = {
    { id = "full", itemType = fullItem.fullType, memberId = "a" },
    { id = readyFood.id, itemType = readyFood.fullType, memberId = "a" },
}
local blocked = I.create(mission)
check(select(2, I.update(blocked, a)) == "matching_storage_full"
    and fullItem.container == a.inventory
    and #general.container.items == 0,
    "an item waits when both the dedicated shelf and General are full")
check(select(2, I.update(blocked, a)) == "expedition_supply_stored"
    and readyFood.container == T.storages[2].container
    and fullItem.container == a.inventory
    and I.summary(blocked).pending == 1,
    "food passes a full tools shelf without settling the blocked tool")
local laterFood = T.item("later-food", "food")
laterFood.safeFood = true
a.inventory.items[#a.inventory.items + 1] = laterFood
laterFood.container = a.inventory
mission.radioSession = "trip:later-food"
mission.scout.search.acquisitions = { { id = laterFood.id,
    itemType = laterFood.fullType, memberId = "a" } }
local laterTrip = I.create(mission)
check(I.wants(blocked, a) == false and I.wants(laterTrip, a) == true
    and select(2, I.update(laterTrip, a)) == "expedition_supply_stored"
    and laterFood.container == T.storages[2].container
    and I.wants(blocked, a) == false,
    "an older blocked trip does not starve another trip or lose its retry")
T.now = T.now + 5001
local other = T.storage("tools-2", "tools", {}, 4)
check(select(2, I.update(blocked, a)) == "expedition_supply_stored"
    and fullItem.container == other.container,
    "another matching shelf unblocks the exact pending item")

local odd = T.item("odd", "crafting")
a.inventory.items[#a.inventory.items + 1] = odd
odd.container = a.inventory
mission.radioSession = "trip:3"
mission.scout.search.acquisitions = { { id = "odd",
    itemType = odd.fullType, memberId = "a" } }
local fallback = I.create(mission)
general.container.capacity = 4
check(select(2, I.update(fallback, a)) == "expedition_supply_stored"
    and odd.container == general.container,
    "General accepts items whose dedicated category is unmarked")

local fresh = T.item("fresh-produce", "food")
fresh.fresh = true
a.inventory.items[#a.inventory.items + 1] = fresh
fresh.container = a.inventory
local fridge = T.storage("fresh-1", "fresh_food", {}, 4)
mission.radioSession = "trip:fresh"
mission.scout.search.acquisitions = { { id = fresh.id,
    itemType = fresh.fullType, memberId = "a" } }
check(select(2, I.update(I.create(mission), a))
        == "expedition_supply_stored"
    and fresh.container == fridge.container,
    "perishable expedition food goes to marked fresh storage")

local coat = T.item("coat", "clothing")
a.inventory.items[#a.inventory.items + 1] = coat
coat.container = a.inventory
local blockedCloset = T.storage("clothes-blocked", "clothing", {}, 4)
local openCloset = T.storage("clothes-open", "clothing", {}, 4)
local originalDeposit = SC.BaseWork.depositToStorage
SC.BaseWork.depositToStorage = function(actor, state, storage, container, item)
    if storage == blockedCloset then return false, "path_blocked:door_locked" end
    return originalDeposit(actor, state, storage, container, item)
end
mission.radioSession = "trip:alternate-access"
mission.scout.search.acquisitions = { { id = coat.id,
    itemType = coat.fullType, memberId = "a" } }
local alternateAccess = I.create(mission)
check(select(2, I.update(alternateAccess, a)) == "path_blocked:door_locked"
    and coat.container == a.inventory,
    "an inaccessible marked shelf retains the exact item")
T.now = T.now + 2501
check(select(2, I.update(alternateAccess, a))
        == "expedition_supply_stored"
    and coat.container == openCloset.container,
    "delivery retries the next matching shelf after an access failure")
SC.BaseWork.depositToStorage = originalDeposit

local stalledItem = T.item("stalled-medical", "medical")
a.inventory.items[#a.inventory.items + 1] = stalledItem
stalledItem.container = a.inventory
local stalledShelf = T.storage("medical-stalled", "medical", {}, 4)
local alternateShelf = T.storage("medical-alternate", "medical", {}, 4)
SC.BaseWork.depositToStorage = function(actor, state, storage, container, item)
    if storage == stalledShelf then return true, "path_searching" end
    return originalDeposit(actor, state, storage, container, item)
end
mission.radioSession = "trip:stalled-storage"
mission.scout.search.acquisitions = { { id = stalledItem.id,
    itemType = stalledItem.fullType, memberId = "a" } }
local stalledDelivery = I.create(mission)
check(select(2, I.update(stalledDelivery, a)) == "path_searching"
    and stalledItem.container == a.inventory,
    "a pending approach never counts the cargo as stored")
T.now = T.now + 180001
check(select(2, I.update(stalledDelivery, a))
        == "expedition_storage_approach_timeout"
    and stalledItem.container == a.inventory,
    "a motionless storage approach times out with the exact item intact")
T.now = T.now + 2501
check(select(2, I.update(stalledDelivery, a))
        == "expedition_supply_stored"
    and stalledItem.container == alternateShelf.container
    and I.summary(stalledDelivery).stored == 1,
    "a second matching shelf receives cargo after the first route stalls")
SC.BaseWork.depositToStorage = originalDeposit

do
    local trunkItems, acquisitions = {}, {}
    for index = 1, 8 do
        local item = T.item("report-cargo:" .. index, "food")
        trunkItems[index] = item
        acquisitions[index] = { id = item.id, itemType = item.fullType, memberId = "b" }
    end
    local originalCar = T.car
    T.car = { id = 76, trunk = T.container(trunkItems) }
    local report = I.create({ radioSession = "trip:trunk-report", homeBaseId = "camp:1",
        roster = mission.roster, restockBaseDuty = false,
        scout = { vehicle = { sqlId = 76 }, search = {
            request = { category = "useful", quantity = #acquisitions },
            acquisitions = acquisitions } } })
    local loadedBySqlId, cargoPart = SC.Vehicle.loadedBySqlId, SC.Vehicle.cargoPart
    local lookups, trunkReads = 0, 0
    SC.Vehicle.loadedBySqlId = function(sqlId)
        lookups = lookups + 1
        return loadedBySqlId(sqlId)
    end
    SC.Vehicle.cargoPart = function(car)
        trunkReads = trunkReads + 1
        return cargoPart(car)
    end
    local reportStatus = I.summary(report)
    check(reportStatus.trunkPending == 8 and lookups == 1 and trunkReads == 1,
        "one live vehicle and trunk lookup covers eight cargo receipts, got "
            .. lookups .. " vehicle and " .. trunkReads .. " trunk lookups")
    T.car = nil
    reportStatus = I.summary(report)
    check(reportStatus.trunkPending == 0 and reportStatus.unknown == 8
        and lookups == 2 and trunkReads == 1,
        "the next report resolves the trunk again and recognizes that the car streamed out")
    SC.Vehicle.loadedBySqlId, SC.Vehicle.cargoPart = loadedBySqlId, cargoPart
    T.car = originalCar
end

local cargo = T.item("cargo", "food")
T.car = { id = 77, locked = true, trunk = T.container({ cargo }) }
function T.car:getPartById() return { getItemContainer = function()
    return T.container({}) end } end
mission.radioSession = "trip:4"
mission.scout.vehicle = { sqlId = 77 }
mission.scout.search.acquisitions = { { id = "cargo",
    itemType = cargo.fullType, memberId = "b" } }
local driven = I.create(mission)
local campCheck = SC.BaseLife.isInside
SC.BaseLife.isInside = function(holder)
    return holder ~= T.car
end
I.refresh(driven)
check(I.summary(driven).broughtBack == 0
    and select(2, I.update(driven, a)) == "delivery_not_ready"
    and cargo.container == T.car.trunk,
    "a worker at camp cannot credit or unload a car still away")
SC.BaseLife.isInside = campCheck
check(select(2, I.update(driven, a)) == "car_trunk_locked"
    and cargo.container == T.car.trunk
    and I.summary(driven).items[1].carrierId == nil
    and I.summary(driven).trunkPending == 1,
    "locked trunk retains exact cargo")
T.car.locked = false
check(select(2, I.update(driven, b)) == "car_item_carried"
    and cargo.container == b.inventory,
    "any squad member can carry exact trunk cargo")
local carriedAfterLoad = I.copy(driven)
I.reset()
I.refresh(carriedAfterLoad)
check(I.summary(carriedAfterLoad).items[1].carrierKind == "trunk"
    and I.summary(carriedAfterLoad).items[1].carrierName == "Bob"
    and I.summary(carriedAfterLoad).trunkPending == 0,
    "reload retains both the trunk origin and actual named carrier")
check(select(2, I.update(carriedAfterLoad, b))
        == "expedition_supply_stored"
    and I.summary(carriedAfterLoad).items[1].carrierKind == "trunk",
    "trunk origin remains credited after verified deposit")

T.minimums = { food = 1, water = 1, medicine = 0, ammunition = 0 }
local safe = T.item("safe-food", "food")
safe.safeFood = true
local rotten = T.item("rotten", "food")
T.storages[2].container.items = { safe, rotten }
safe.container, rotten.container = T.storages[2].container,
    T.storages[2].container
local water = T.item("water", "water")
water.safeWater = false
T.storage("water-1", "water", { water }, 4)
mission.radioSession = "trip:5"
mission.restockBaseDuty = true
mission.scout.vehicle = nil
mission.scout.search.acquisitions = {}
local restock = I.create(mission)
check(select(2, I.update(restock, a)) == "base_supply_taken"
    and safe.container == a.inventory,
    "safe food is physically withdrawn")
for _ = 1, 5 do I.update(restock, a) end
local member = I.summary(restock).members[1]
check(member.shortages.water == 1 and a.order == "base_duty"
    and rotten.container ~= a.inventory,
    "unsafe stock is skipped, shortage reported, duty resumed")

b.serial, b.order = 1, "follow"
check(I.wants(restock, b) == false
    and I.summary(restock).members[2].dutyReason == "new_player_order",
    "newer player order supersedes the planned duty change")
check(I.valid(I.copy(restock)), "restock and shortage state persist")

local dirty = T.item("dirty-med", "medicine", "Base.DirtyBandage")
local medical = T.storage("medical-1", "medical", { dirty }, 4)
T.minimums = { food = 0, water = 0, medicine = 1, ammunition = 0 }
mission.radioSession = "trip:dirty-med"
mission.commandSerials.a = a.serial
local medicalReturn = I.create(mission)
for _ = 1, 5 do I.update(medicalReturn, a) end
check(I.summary(medicalReturn).members[1].shortages.medicine == 1
    and dirty.container == medical.container,
    "dirty bandages are not counted as clean medical restock")

local wrongAmmo = T.item("wrong-ammo", "ammunition",
    "Base.ShotgunShells")
local rightAmmo = T.item("right-ammo", "ammunition",
    "Base.Bullets9mm")
local blockedAmmo = T.item("blocked-ammo", "ammunition",
    "Base.Bullets9mm")
local blockedAmmoShelf = T.storage("ammo-blocked", "ammunition",
    { blockedAmmo }, 4)
local ammoShelf = T.storage("ammo-1", "ammunition",
    { wrongAmmo, rightAmmo }, 4)
local originalWithdraw = SC.BaseWork.withdrawFromStorage
SC.BaseWork.withdrawFromStorage = function(actor, state, storage,
        container, item)
    if storage == blockedAmmoShelf then
        return false, "path_blocked:door_locked"
    end
    return originalWithdraw(actor, state, storage, container, item)
end
a.getPrimaryHandItem = function() return {
    isRanged = function() return true end,
    getAmmoType = function() return { getItemKey = function() return "Base.Bullets9mm" end } end,
} end
T.minimums = { food = 0, water = 0, medicine = 0, ammunition = 1 }
mission.radioSession = "trip:ammo"
local ammoReturn = I.create(mission)
for _ = 1, 3 do I.update(ammoReturn, a) end
check(select(2, I.update(ammoReturn, a)) == "path_blocked:door_locked"
    and blockedAmmo.container == blockedAmmoShelf.container,
    "restock keeps exact stock at an unreachable shelf")
check(select(2, I.update(ammoReturn, a)) == "base_supply_taken"
    and rightAmmo.container == a.inventory
    and wrongAmmo.container == ammoShelf.container
    and blockedAmmo.container == blockedAmmoShelf.container,
    "restock tries another shelf and takes only compatible ammunition")
SC.BaseWork.withdrawFromStorage = originalWithdraw

-- A record that can no longer finish must settle; one that still can must not.
local function drop(actor, item)
    for index, value in ipairs(actor.inventory.items) do
        if value == item then table.remove(actor.inventory.items, index) break end
    end
    item.container = nil
    T.now = T.now + 1000
end
local registryById = SC.Registry.byId
mission.restockBaseDuty = false
mission.scout.vehicle = nil
mission.commandSerials = { a = a.serial, b = b.serial }
local eaten = T.item("eaten", "food")
a.inventory.items[#a.inventory.items + 1] = eaten
eaten.container = a.inventory
mission.radioSession = "trip:eaten"
mission.scout.search.acquisitions = { { id = eaten.id,
    itemType = eaten.fullType, memberId = "a" } }
local eatenTrip = I.create(mission)
I.refresh(eatenTrip)
check(I.settle(eatenTrip) == false,
    "an exact item still carried keeps its delivery open")
drop(a, eaten)
SC.Registry.byId = function(id)
    if id == "b" then return { runtime = {} } end
    return registryById(id)
end
check(I.settle(eatenTrip) == false,
    "a dormant squad member might still carry the missing item")
SC.Registry.byId = function(id)
    if id == "b" then return nil end
    return registryById(id)
end
SC.Persistence = { restoreStatus = function() return false end }
check(I.settle(eatenTrip) == false,
    "a member absent while the save is still restoring is not lost")
SC.Persistence = { restoreStatus = function() return true end,
    isPending = function(id) return id == "b" end }
check(I.settle(eatenTrip) == false,
    "a member waiting for respawn is not lost")
SC.Persistence = { restoreStatus = function() return true end,
    isPending = function() return false end }
check(I.settle(eatenTrip) == true
        and I.summary(eatenTrip).items[1].reason == "item_no_longer_with_squad",
    "an item gone from every inspectable carrier ends the delivery")
SC.Persistence, SC.Registry.byId = nil, registryById

local trunkLost = T.item("trunk-lost", "food")
local savedCar = T.car
mission.radioSession = "trip:unloaded-car"
mission.scout.vehicle = { sqlId = 88 }
mission.scout.search.acquisitions = { { id = trunkLost.id,
    itemType = trunkLost.fullType, memberId = "b" } }
local carTrip = I.create(mission)
check(I.settle(carTrip) == false,
    "an unloaded car might still hold the missing item")
T.car = { id = 88, trunk = T.container({}) }
function T.car:getPartById() return { getItemContainer = function()
    return T.car.trunk end } end
T.now = T.now + 1000
check(I.settle(carTrip) == true
        and I.summary(carTrip).items[1].reason == "item_not_found",
    "a loaded empty trunk proves the item is gone")
T.car = savedCar
mission.scout.vehicle = nil

local kept = T.item("kept", "tools")
a.inventory.items[#a.inventory.items + 1] = kept
kept.container = a.inventory
mission.radioSession = "trip:moved-camp"
mission.restockBaseDuty = true
mission.scout.search.acquisitions = { { id = kept.id,
    itemType = kept.fullType, memberId = "a" } }
local movedCamp = I.create(mission)
check(I.settle(movedCamp) == false, "an open restock keeps the record")
local activeBase = SC.BaseLife.active
SC.BaseLife.active = function() return { id = "camp:2" } end
check(I.settle(movedCamp) == true
        and I.summary(movedCamp).items[1].reason == "camp_changed"
        and I.summary(movedCamp).members[1].dutyReason == "camp_changed"
        and kept.container == a.inventory,
    "a moved camp ends the delivery and leaves the item with its carrier")
SC.BaseLife.active = function() return nil end
mission.radioSession = "trip:no-camp"
local noCamp = I.create(mission)
check(I.settle(noCamp) == true
        and I.summary(noCamp).members[2].dutyReason == "camp_missing",
    "an abandoned camp ends the delivery")
SC.BaseLife.active = activeBase

mission.radioSession = "trip:restock-casualty"
mission.scout.search.acquisitions = {}
local casualty = I.create(mission)
a.dead = true
check(I.settle(casualty) == false
        and I.summary(casualty).members[1].dutyReason == "member_unavailable",
    "a dead restocking member is released while the living one stays")
b.serial = b.serial + 1
check(I.settle(casualty) == true
        and I.summary(casualty).members[2].dutyReason == "new_player_order",
    "a newer order releases a member who never reached camp")
a.dead = nil
local scout = I.create({ radioSession = "trip:scout-restock", homeBaseId = "camp:1",
    restockBaseDuty = true, returnCamp = {}, roster = mission.roster,
    scout = { kind = "scout", vehicle = { sqlId = 77 } } })
local scoutStatus = I.summary(I.copy(scout))
check(scoutStatus and scoutStatus.kind == "scout" and scoutStatus.requested == 0
    and scoutStatus.collected == 0 and scoutStatus.deliveryPending and #scoutStatus.items == 0,
    "a scout restock survives a save copy without inventing cargo")
check(I.wants(scout, a) and not I.settle(scout),
    "the empty scout receipt still runs the existing restock and base duty work")
do
    -- Forage uses the normal physical delivery worker with its larger ledger
    -- and never drains the unrelated item sharing the expedition's trunk.
    SC.ForageExpedition = { MAX_CARGO = 64 }
    local items, acquisitions = {}, {}
    T.storage("forage-medical", "medical", {}, 20)
    local unrelatedTrunk = T.item("forage-unrelated", "tools")
    for index = 1, 18 do
        local find = T.item("forage-plant-" .. index, "medical", "Base.Plantain")
        items[#items + 1] = find
        acquisitions[index] = { id = find.id, itemType = find.fullType,
            memberId = index <= 9 and "a" or "b" }
    end
    items[#items + 1] = unrelatedTrunk
    T.car = { id = 89, trunk = T.container(items) }
    local outing = I.create({ radioSession = "trip:forage", homeBaseId = "camp:1", returnCamp = {},
        restockBaseDuty = false, roster = mission.roster,
        scout = { kind = "search", forage = { focus = "medicinal" }, vehicle = { sqlId = 89 },
            search = { request = { category = "forage", quantity = 64 }, acquisitions = acquisitions } } })
    check(I.valid(outing) and I.copy(outing).kind == "forage",
        "a two-person forage ledger with more than 16 exact finds survives a save copy")
    I.refresh(outing)
    check(I.summary(outing).trunkPending == 18 and I.summary(outing).broughtBack == 18,
        "forage report credits only actual camp receipts in the exact parked trunk")
    for index = 1, 18 do
        local actor = index <= 9 and a or b
        check(select(2, I.update(outing, actor)) == "car_item_carried"
            and select(2, I.update(outing, actor)) == "expedition_supply_stored",
            "the ordinary trunk worker deposits the next exact find")
    end
    local exactStored = 0
    for _, shelf in ipairs(SC.BaseLife.depositStorageRows("medical")) do
        for _, item in ipairs(shelf.container.items) do
            if item.id:find("forage-plant-", 1, true) == 1 then exactStored = exactStored + 1 end
        end
    end
    check(I.summary(outing).stored == 18 and exactStored == 18
        and unrelatedTrunk.container == T.car.trunk,
        "all medicinal finds reach medical storage and the unrelated item stays in the trunk")
end
do
    local food = T.storage("packs-food", "food", {}, 24)
    local construction = T.storage("packs-construction", "construction", {}, 24)
    local fullShelf = T.storage("packs-crafting", "crafting", {}, 0)
    local cargo, receipts, packs = {}, {}, { {}, {} }
    local stock = {
        { "Base.TinnedBeans", "food" }, { "Base.Thread", "crafting" },
        { "Base.TinnedSoup", "food" }, { "Base.NailsBox", "construction" },
        { "Base.CannedCorn", "food" },
    }
    local crew = { T.actor("packs-a", "Al", {}), T.actor("packs-b", "Bea", {}) }
    for index = 1, 20 do
        local spec = stock[(index - 1) % #stock + 1]
        local carrier = crew[index <= 10 and 1 or 2]
        -- One unsuitable extra immediately after the first deposit.
        if index ~= 2 and spec == stock[2] then spec = stock[4] end
        local item = T.item("packs-" .. index, spec[2], spec[1])
        local pack = packs[index <= 10 and 1 or 2]
        pack[#pack + 1], cargo[index] = item, item
        receipts[index] = { id = item.id, itemType = item.fullType, memberId = carrier.id }
    end
    for index, actor in ipairs(crew) do
        local bag = T.item("packs-bag-" .. index, "container")
        bag.nested = T.container(packs[index])
        bag.nested.getContainingItem = function() return bag end
        actor.inventory = T.container({ bag })
    end
    local storages = T.storages
    T.storages = { food, construction, fullShelf }
    local delivery = assert(I.copy(I.create({ radioSession = "trip:full-packs", homeBaseId = "camp:1",
        returnCamp = {}, roster = crew,
        scout = { kind = "search", search = { endReason = "search_deadline",
            request = { category = "food", quantity = 1, fillPacks = true }, acquisitions = receipts } },
    })))
    I.refresh(delivery)
    local first = crew[1]
    check(select(2, I.update(delivery, first)) == "receipt_taken_from_bag"
        and select(2, I.update(delivery, first)) == "expedition_supply_stored"
        and I.summary(delivery).stored == 1, "one of 20 exact mixed receipts is already on its shelf")

    local originalHasRoom, fullAttempts = SC.WorkTransport.hasRoom, 0
    SC.WorkTransport.hasRoom = function(container, actor, item)
        if container == fullShelf.container then fullAttempts = fullAttempts + 1 end
        return originalHasRoom(container, actor, item)
    end
    local originalDeposit, thirdStarted = SC.BaseWork.depositToStorage, nil
    SC.BaseWork.depositToStorage = function(actor, state, shelf, container, item, options)
        if item == cargo[3] then
            thirdStarted = thirdStarted or T.now
            if T.now - thirdStarted < 6000 then return true, "base_storage_looting" end
        end
        return originalDeposit(actor, state, shelf, container, item, options)
    end
    local handled, reason = I.update(delivery, first)
    check(handled and reason == "matching_storage_full" and I.wants(delivery, first),
        "a full shelf must not yield to leisure while another exact receipt is ready: " .. tostring(reason))
    for _ = 1, 48 do
        T.now = T.now + 250
        for _, actor in ipairs(crew) do
            if I.wants(delivery, actor) then I.update(delivery, actor) end
        end
        if I.summary(delivery).stored == 19 then break end
    end
    check(I.summary(delivery).stored == 19 and fullAttempts == 1
        and not delivery.items[2].stored and #fullShelf.container.items == 0,
        "both carriers finish the other receipts while one shelf stays full")
    fullShelf.container.capacity = 1
    for _ = 1, 24 do
        T.now = T.now + 250
        if I.wants(delivery, first) then I.update(delivery, first) end
        if I.summary(delivery).stored == 20 then break end
    end
    check(I.summary(delivery).stored == 20 and cargo[2].container == fullShelf.container
        and not I.wants(delivery, first) and not I.wants(delivery, crew[2]),
        "the last exact receipt goes on its shelf when there is space")
    SC.BaseWork.depositToStorage, T.storages = originalDeposit, storages
    SC.WorkTransport.hasRoom = originalHasRoom
end
print("EXPEDITION_INTEGRATION_PASS checks=" .. checks)
