-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local U, Toll, Trade = SC.GameplayUtil, SC.BanditToll, SC.Trade
local checks, clock = 0, 100000
local marks, records, squares = {}, {}, {}
getTimestampMs = function() return clock end
instanceof = function(value, kind) return type(value) == "table" and value.__class == kind end

local function check(value, message)
    checks = checks + 1
    assert(value, "bandit toll check " .. tostring(checks) .. ": " .. message)
end

local function inventory()
    local box = { items = {} }
    function box:getItems() return self.items end
    function box:hasRoomFor(_, _) return self.full ~= true end
    function box:getParent() return self.parent end
    function box:contains(item)
        for _, candidate in ipairs(self.items) do if candidate == item then return true end end
        return false
    end
    function box:AddItem(item)
        if self.reject then return nil end
        self.items[#self.items + 1] = item
        item.container = self
        return item
    end
    function box:Remove(item)
        for index, candidate in ipairs(self.items) do
            if candidate == item then
                table.remove(self.items, index)
                if item.container == self then item.container = nil end
                return
            end
        end
    end
    return box
end

local function item(fullType, category, options)
    local result = options or {}
    result.type, result.category, result.modData = fullType, category, result.modData or {}
    function result:getFullType() return self.type end
    function result:getDisplayName() return self.name or self.type end
    function result:getCategory() return self.category end
    function result:hasModData() return next(self.modData) ~= nil end
    function result:getModData() return self.modData end
    function result:getInventory() return self.nested end
    function result:getContainer() return self.container end
    function result:getWorldItem() return self.worldItem end
    function result:setWorldItem(wrapper) self.worldItem = wrapper end
    function result:isFavorite() return self.favorite == true end
    function result:isWeapon() return self.__class == "HandWeapon" end
    function result:getActualWeight() return self.weight or 0 end
    return result
end

instanceItem = function(fullType) return item(fullType, "") end

local function square(x, y)
    local result = { x = x, y = y, z = 0, worldItems = {} }
    function result:getWorldObjects() return self.worldItems end
    function result:getObjects() return self.worldItems end
    function result:removeWorldObject(wrapper)
        for index, candidate in ipairs(self.worldItems) do
            if candidate == wrapper then table.remove(self.worldItems, index) return end
        end
    end
    function result:AddWorldInventoryItem(found)
        if self.rejectItem == found then return nil end
        local wrapper = { item = found, square = self }
        function wrapper:getItem() return self.item end
        function wrapper:getSquare() return self.square end
        function wrapper:setSquare(where) self.square = where end
        function wrapper:removeFromWorld() end
        function wrapper:removeFromSquare()
            if self.square then self.square:removeWorldObject(self) end
            self.square = nil
        end
        found.worldItem = wrapper
        self.worldItems[#self.worldItems + 1] = wrapper
        return found
    end
    squares[U.squareKey(result)] = result
    return result
end

getCell = function()
    return { getGridSquare = function(_, x, y, z) return squares[x .. ":" .. y .. ":" .. z] end }
end

local function actor(id, start)
    local person = { id = id, inventory = inventory() }
    function person:stand(at) self.square, self.x, self.y, self.z = at, at.x + 0.5, at.y + 0.5, at.z end
    function person:getInventory() return self.inventory end
    function person:getPrimaryHandItem() return self.primary end
    function person:getSecondaryHandItem() return self.secondary end
    function person:setPrimaryHandItem(value) self.primary = value end
    function person:setSecondaryHandItem(value) self.secondary = value end
    function person:getWornItems()
        return { contains = function(_, value) return value == self.worn end }
    end
    function person:isDead() return self.dead == true end
    person:stand(start)
    records[id] = { id = id, actor = person }
    return person
end

SC.Registry = { byId = function(id) return records[id] end }
SC.PersonalItems = { isProtected = function(value) return value.protected == true end }
SC.Dialogue = { say = function(_, topic) marks[#marks + 1] = topic end }
SC.Navigation = {
    interactionTargets = function(actor, target) return { U.interactionCentre(target) } end,
    requestAny = function(actor, targets, mode, intent)
        actor.target, actor.action = targets[1], intent.action
        actor.requireSameSquare = intent.requireSameSquare
        return true, "fixture_navigation"
    end,
}
local stashBox, loaded
SC.Factions = {
    resolveQuestContainer = function(locator)
        if loaded ~= true then return nil, "container_square_unloaded" end
        return stashBox, nil, locator
    end,
}

local function group(tier, members, locator)
    return {
        id = "bandit-toll-fixture", members = members or {}, house = { bounds = {}, anchor = locator },
        bandit = { threatTier = tier, engagement = "demanding",
            stash = { locator = locator, cargo = {} } },
    }
end

local function member(key, person)
    return { key = key, actorId = person.id, alive = true }
end

local function receiptFor(demand, candidate)
    local identity = U.itemStableId(candidate, false)
    for _, row in ipairs(demand.items) do
        if row.id == identity then return row end
    end
end

local dropSquare, farSquare = square(100, 100), square(114, 100)
local firstSquare, secondSquare = square(102, 100), square(106, 100)
local storeSquare = square(108, 100)
local player = actor("player", dropSquare)
local first = actor("first", firstSquare)
local second = actor("second", secondSquare)
local locator = { x = 108, y = 100, z = 0, objectIndex = 2, containerType = "crate" }

local beans = item("Base.TinnedBeans", "Food", { name = "Tinned Beans" })
local bagBeans = item("Base.TinnedBeans", "Food", { name = "Tinned Beans" })
local backupBeans = item("Base.TinnedBeans", "Food", { name = "Tinned Beans", favorite = true })
local brokenBeans = item("Base.TinnedBeans", "Food", { name = "Tinned Beans" })
function brokenBeans:isRotten() return true end
local protectedBeans = item("Base.TinnedBeans", "Food", { protected = true })
local wornWater = item("Base.WaterBottle", "Water")
local realWater = item("Base.WaterBottle", "Water")
local unsafeWater = item("Base.WaterBottle", "Water")
function realWater:isWaterSource() return self.empty ~= true end
realWater.name = "Water Bottle"
function unsafeWater:isWaterSource() return true end
function unsafeWater:isTaintedWater() return true end
local ammo = item("Base.Bullets9mmBox", "Ammo")
local best = item("Base.Axe", "Weapon", { __class = "HandWeapon" })
local quest = item("Base.FirstAidKit", "Medical", { modData = { LF_QuestItem = true } })
local bag = item("Base.Bag", "Container", { nested = inventory() })
bag.nested:AddItem(bagBeans)
for _, available in ipairs({ beans, backupBeans, brokenBeans, protectedBeans, wornWater, realWater, unsafeWater,
    ammo, best, bag, quest }) do
    player.inventory:AddItem(available)
end
player.worn = wornWater

local raid = group("melee", { member("member-1", first), member("member-2", second) }, locator)
local demand = assert(Toll.quote(raid, player))
check(#demand.items == 3 and receiptFor(demand, beans) and receiptFor(demand, bagBeans)
    and receiptFor(demand, realWater) and demand.label:find("2 × Tinned Beans", 1, true),
    "melee quote names the two exact cans and water within the supply budget")
check(demand.speech == "the tinned beans and the water bottle" and Toll.validateDemand(demand),
    "the spoken demand names the items in words, without counts or symbols")
check(not receiptFor(demand, backupBeans) and not receiptFor(demand, brokenBeans)
    and not receiptFor(demand, protectedBeans) and not receiptFor(demand, wornWater)
    and not receiptFor(demand, quest) and not receiptFor(demand, unsafeWater) and not receiptFor(demand, ammo),
    "melee excludes equipment, junk, favorites, protected items and ammo")
check(receiptFor(assert(Toll.quote(group("mixed"), player)), ammo),
    "mixed toll includes ammunition")
local armed = assert(Toll.quote(group("armed"), player))
check(receiptFor(armed, best) and receiptFor(armed, ammo) and not receiptFor(armed, quest),
    "armed toll adds the highest-value allowed item")
local large = actor("large", dropSquare)
for index = 1, 20 do large.inventory:AddItem(item("Base.CannedCornedBeef", "Food")) end
local limited = assert(Toll.quote(raid, large))
check(#limited.items == 3, "supply toll stays at or below thirty")

raid.bandit.demand = demand
local forgery = item("Base.TinnedBeans", "Food")
player.inventory:Remove(beans)
player.inventory:AddItem(forgery)
check(select(2, Toll.pay(raid, player, demand)) == "bandit_toll_items_changed"
    and #dropSquare.worldItems == 0 and player.inventory:contains(forgery),
    "same-type replacement cannot pay a named toll")
player.inventory:AddItem(beans)
player.primary = beans
check(select(2, Toll.pay(raid, player, demand)) == "bandit_toll_items_changed"
    and #dropSquare.worldItems == 0 and player.primary == beans,
    "equipping a named supply before payment protects it")
player.primary = nil

realWater.empty = true
check(select(2, Toll.pay(raid, player, demand)) == "bandit_toll_items_changed"
    and #dropSquare.worldItems == 0, "consuming the demanded water invalidates its payment receipt")
realWater.empty = false

dropSquare.rejectItem = bagBeans
check(select(2, Toll.pay(raid, player, demand)) == "bandit_toll_drop_failed"
    and player.inventory:contains(beans) and bag.nested:contains(bagBeans)
    and #dropSquare.worldItems == 0 and demand.refund == nil,
    "later native drop refusal rolls back exact earlier payment")
local take = U.takeWorldItemVerified
U.takeWorldItemVerified = function() return false, "fixture_refund_blocked" end
check(select(2, Toll.pay(raid, player, demand)) == "bandit_toll_refund_pending"
    and demand.refund and #dropSquare.worldItems == 1 and not player.inventory:contains(beans),
    "interrupted refund retains the exact world copy and durable receipt")
U.takeWorldItemVerified = take
dropSquare.rejectItem = nil
raid.bandit.refund, demand.refund = demand.refund, nil
player:stand(farSquare)
check(select(2, Toll.resumeRefund(player, raid.bandit)) == "bandit_toll_refund_pending"
    and raid.bandit.refund and #dropSquare.worldItems == 1,
    "rolled-back items wait for nearby player access after the offer ends")
player:stand(dropSquare)
check(select(2, Toll.pay(raid, player, demand)) == "bandit_toll_refund_pending",
    "a retired offer refund cannot also take a new toll")
check(select(2, Toll.resumeRefund(player, raid.bandit)) == "bandit_toll_refunded"
    and not raid.bandit.refund and #dropSquare.worldItems == 0 and player.inventory:contains(beans),
    "refund retry gives the original item back before a new payment")
local paid, drop = Toll.pay(raid, player, demand)
check(paid and Toll.validateDrop(drop) and #drop.items == 3
    and #dropSquare.worldItems == 3 and not bag.nested:contains(bagBeans),
    "successful payment drops all three exact items on the original square")
check(not Toll.pay(raid, player, demand) and #dropSquare.worldItems == 3,
    "replayed payment cannot duplicate collected property")
raid.bandit.drop = assert(SC.StableValue.copyStrict(drop, { path = "$.bandit.drop" }))
check(Toll.dropTakenBack(raid.bandit.drop) == false, "an intact toll on the floor was not taken back")
local lifted = table.remove(dropSquare.worldItems, 1)
check(Toll.dropTakenBack(raid.bandit.drop) == true, "an exact toll item gone from the floor was taken back")
table.insert(dropSquare.worldItems, 1, lifted)
local elsewhere = assert(SC.StableValue.copyStrict(raid.bandit.drop, { path = "$.probe" }))
elsewhere.square = { x = 9000, y = 9000, z = 0 }
check(Toll.dropTakenBack(elsewhere) == nil and Toll.dropTakenBack(raid.bandit.drop) == false,
    "an unloaded floor proves nothing either way")
raid.bandit.engagement = "paid"
check(Toll.intent(first, raid, player) == nil and Toll.intent(second, raid, player) == nil,
    "bandits hold until the player withdraws")
player:stand(farSquare)
raid.bandit.collectionReleased = true
check(Toll.intent(second, raid, player) == nil, "the farther member cannot claim the payment")
local job = assert(Toll.intent(first, raid, player))
check(job.mode == "bandit_collect_toll" and Toll.update(first, raid, player, job)
    and first.target == dropSquare and first.action == "bandit_collect_toll",
    "nearest member takes the normal interaction route")
player:stand(dropSquare)
first:stand(dropSquare)
check(not Toll.update(first, raid, player, job) and #dropSquare.worldItems == 3,
    "an approach during collection stops the pending take")
player:stand(farSquare)
local unrelated = item("Base.TinnedBeans", "Food")
dropSquare:AddWorldInventoryItem(unrelated)
first.inventory.full = true
check(not Toll.update(first, raid, player, job) and #dropSquare.worldItems == 4,
    "no capacity leaves every item safely on the floor")
first.inventory.full = false
clock = clock + 3100
check(Toll.intent(first, raid, player).memberKey == "member-1", "collector can retry after capacity recovers")
do
    -- A collector's take caught mid-transfer has left the floor, but it was not taken back.
    local realTake, realPending = U.takeWorldItemVerified, U.pendingWorldRecovery
    local inFlight, inFlightWrapper
    U.takeWorldItemVerified = function(wrapper, _, expected)
        inFlight, inFlightWrapper = expected, wrapper
        wrapper:removeFromSquare()
        return false, "fixture_transfer_pending", { recovery = true }
    end
    U.pendingWorldRecovery = function(value)
        if inFlight ~= nil and value == inFlight then return { item = value } end
        return realPending(value)
    end
    check(not Toll.update(first, raid, player, job) and inFlight ~= nil and #dropSquare.worldItems == 3,
        "the fixture leaves one toll item in a native transfer")
    check(Toll.dropTakenBack(raid.bandit.drop) == false,
        "an item still in the collector's transfer is not counted as taken back")
    inFlight = nil
    check(Toll.dropTakenBack(raid.bandit.drop) == true,
        "once that transfer is over, an item missing from the floor was taken")
    U.takeWorldItemVerified, U.pendingWorldRecovery = realTake, realPending
    inFlightWrapper:setSquare(dropSquare)
    table.insert(dropSquare.worldItems, 1, inFlightWrapper)
    clock = clock + 3100
    check(Toll.intent(first, raid, player).memberKey == "member-1", "collector retries after the transfer fixture")
end
for index = 1, 3 do
    check(select(2, Toll.update(first, raid, player, job)) == "bandit_toll_collected",
        "verified collection claims one exact item")
end
check(raid.bandit.drop.settled == true and #raid.bandit.stash.cargo == 3
    and first.inventory:contains(beans) and first.inventory:contains(bagBeans)
    and first.inventory:contains(realWater) and #dropSquare.worldItems == 1
    and dropSquare.worldItems[1].item == unrelated and #marks == 1
    and marks[1] == "faction.bandit.collect",
    "reload-safe receipts preserve unrelated floor loot and announce once")
check(not Toll.update(first, raid, player, job), "settled collection is idempotent")
check(Toll.dropTakenBack(raid.bandit.drop) == nil, "a collected toll is never counted as taken back")
check(Toll.validateStash(raid.bandit.stash), "collected inventory journal fits the save contract")

stashBox = inventory()
stashBox.parent = { square = storeSquare }
loaded = true
local carry = assert(Toll.intent(first, raid, player))
check(carry.mode == "bandit_store_toll" and Toll.update(first, raid, player, carry)
    and first.target == storeSquare and #stashBox.items == 0,
    "carrier requests a route to the real stash before any transfer")
local beforeStash = square(107, 100)
first:stand(beforeStash)
first.x = 107.98
check(U.arrived(first, storeSquare, { targetKind = "square", distance = 0.65 })
    and not U.sameSquare(first, storeSquare) and Toll.update(first, raid, player, carry)
    and first.requireSameSquare == true and #stashBox.items == 0,
    "stash approach requires tile entry even inside the arrival radius")
first:stand(storeSquare)
stashBox.full = true
check(not Toll.update(first, raid, player, carry) and #raid.bandit.stash.cargo == 3
    and first.inventory:contains(beans),
    "full stash leaves exact item with the carrier")
stashBox.full = false
clock = clock + 3100
for index = 1, 3 do
    check(select(2, Toll.update(first, raid, player, carry)) == "bandit_toll_stored",
        "stash delivery completes a single exact carrier receipt")
end
check(#raid.bandit.stash.cargo == 0 and #stashBox.items == 3
    and stashBox:contains(beans) and stashBox:contains(bagBeans) and stashBox:contains(realWater),
    "stash confirms all paid items in the original container")
for index = 1, 5 do
    check(select(2, Toll.seedStash(raid, first)) == "bandit_stash_seed_added",
        "melee camp stocks a verified initial supply")
end
local before = #stashBox.items
raid.bandit.stash = assert(SC.StableValue.copyStrict(raid.bandit.stash, { path = "$.bandit.stash" }))
check(Toll.seedStash(raid, first) and #stashBox.items == before,
    "a cold-seeded stash does not fill itself again")
raid.bandit.stash.seedIndex = 1
check(select(2, Toll.seedStash(raid, first)) == "bandit_stash_seed_exists" and #stashBox.items == before,
    "seed receipt reconciles an already materialized item without replacement")
local empty = actor("empty", dropSquare)
local sparse = group("melee")
check(select(2, Toll.quote(sparse, empty)) == "bandit_toll_nothing_to_take", "empty-handed player has no toll")
local axe = empty.inventory:AddItem(item("Base.Axe", "Weapon", { __class = "HandWeapon" }))
empty.primary = axe
axe.favorite = true
check(not Toll.quote(sparse, empty), "favorite held item is protected during fallback")
axe.favorite = false
check(Trade.canOfferHeldWeapon(empty, axe) and Toll.quote(sparse, empty).heldWeapon,
    "a held weapon is an explicit fallback for the empty inventory")
sparse.bandit.demand = assert(Toll.quote(sparse, empty))
dropSquare.rejectItem = axe
check(not Toll.pay(sparse, empty, sparse.bandit.demand) and empty.primary == axe
    and empty.inventory:contains(axe), "failed fallback restores hands")
dropSquare.rejectItem = nil
local accepted, weaponDrop = Toll.pay(sparse, empty, sparse.bandit.demand)
check(accepted and empty.primary == nil and not empty.inventory:contains(axe)
    and weaponDrop.items[1].id == U.itemStableId(axe, false), "fallback drops the exact held weapon")
check(not Toll.validateDrop({ square = dropSquare, items = { { id = "one", type = "Base.Axe" },
    { id = "one", type = "Base.Hammer" } } }), "invalid receipt rejects repeat identities")
local function stockTypes(tier, name, firearm)
    local current = group(tier, {}, locator)
    current.id, current.bandit.firearmKind = name, firearm
    stashBox = inventory()
    for _ = 1, 8 do assert(Toll.seedStash(current, first)) end
    local counts = {}
    for _, value in ipairs(stashBox.items) do
        counts[value.type] = (counts[value.type] or 0) + 1
    end
    return counts, #stashBox.items
end
local mixedStock, mixedCount = stockTypes("mixed", "test-mixed-stash", "pistol")
check(mixedStock["Base.Bullets9mmBox"] == 1 and mixedCount == 6,
    "mixed initial stash adds ammunition")
local chosen, unchosen
for index = 1, 20 do
    local sample = "test-stash-" .. tostring(index)
    if U.stableHash(sample) % 4 == 0 then chosen = sample else unchosen = sample end
end
check(chosen and unchosen, "seed fixtures exercise both deterministic firearm outcomes")
local armedStock, armedCount = stockTypes("armed", chosen, "shotgun")
check(armedStock["Base.Shotgun"] == 1 and armedStock["Base.ShotgunShellsBox"] == 1 and armedCount == 7,
    "selected armed stash receives one matching spare firearm and ammunition")
local armedOther, armedOtherCount = stockTypes("armed", unchosen, "shotgun")
check(not armedOther["Base.Shotgun"] and armedOther["Base.ShotgunShellsBox"] == 1 and armedOtherCount == 6,
    "other armed stashes carry ammunition without a spare firearm")
SC_TEST_REPORT = "BANDIT_TOLL_PASS checks=" .. tostring(checks)
