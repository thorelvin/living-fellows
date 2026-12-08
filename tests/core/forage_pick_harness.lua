-- SPDX-License-Identifier: MIT
-- SCForage against a fake stock forage system: spot choice, claims, the
-- poison rule, exact spot removal, receipts and the stock XP walk cap.
local SC = LivingFellows
local Forage = SC.Forage
local checks = 0
local function check(ok, message)
    checks = checks + 1
    assert(ok, message)
end

local function list()
    local value = { values = {} }
    function value:add(item) self.values[#self.values + 1] = item end
    function value:size() return #self.values end
    function value:get(index) return self.values[index + 1] end
    return value
end
ArrayList = { new = list }
local rolls = {}
ZombRand = function(low, high)
    rolls[#rolls + 1] = { low, high }
    return high - 1
end
local made = 0
instanceItem = function(fullType)
    made = made + 1
    return { type = fullType, data = {}, serial = made, poison = 0 }
end
Perks = { PlantScavenging = "PlantScavenging" }

local calls = { take = 0, icons = {}, updates = {}, xp = {}, fatigue = 0, endurance = 0, added = {} }
local spawnSeen
local zoneDefs = { BirchMixForest = { name = "BirchMixForest" } }
local itemDefs = {
    ["Base.Plantain"] = { type = "Base.Plantain", minCount = 1, maxCount = 3, skill = 0,
        herbal = true },
    ["Base.BerryGeneric3"] = { type = "Base.BerryGeneric3", minCount = 2, maxCount = 2, skill = 0,
        spawnFuncs = { function(character, inventory, def, items)
            spawnSeen = { character = character, inventory = inventory, def = def }
            items:get(0).poison = 7
            return items
        end } },
    ["Base.Dogbane"] = { type = "Base.Dogbane", minCount = 1, maxCount = 1, skill = 0 },
}
forageSystem = {
    itemDefs = itemDefs, zoneDefs = zoneDefs,
    getForageZoneAt = function(x, y)
        if x >= 100 then return nil end
        return forageData.zoneA
    end,
    createForageIcons = function(zoneData, recreate, count)
        calls.icons[#calls.icons + 1] = { zone = zoneData, recreate = recreate, count = count }
        return {}
    end,
    takeItem = function(zoneData)
        calls.take = calls.take + 1
        zoneData.itemsLeft = zoneData.itemsLeft - 1
        return zoneData.itemsLeft
    end,
    isForageable = function(character, def, zoneDef)
        return zoneDef == zoneDefs.BirchMixForest and (not def.herbal or character.herbalist == true)
    end,
    addOrDropItems = function(character, inventory, items)
        for index = 0, items:size() - 1 do
            local item = items:get(index)
            inventory[#inventory + 1] = item
            calls.added[#calls.added + 1] = item
        end
        return items
    end,
    doFatiguePenalty = function() calls.fatigue = calls.fatigue + 1 end,
    doEndurancePenalty = function() calls.endurance = calls.endurance + 1 end,
    giveXP = function(character, def, distance)
        calls.xp[#calls.xp + 1] = { character = character, def = def, distance = distance }
    end,
}
forageClient = { updateIcon = function(zoneData, id, icon)
    calls.updates[#calls.updates + 1] = { zone = zoneData, id = id, icon = icon }
    forageData[zoneData.id].forageIcons[id] = icon
end }
local function spot(id, x, y, itemType, catName)
    return { id = id, x = x, y = y, z = 0, itemType = itemType, catName = catName or "WildPlants" }
end
forageData = { zoneA = { id = "zoneA", name = "BirchMixForest", itemsLeft = 9, forageIcons = {} } }
local zone = forageData.zoneA
zone.forageIcons.near = spot("near", 12, 10, "Base.Dogbane")
zone.forageIcons.herb = spot("herb", 11, 10, "Base.Plantain", "MedicinalPlants")
zone.forageIcons.far = spot("far", 40, 10, "Base.Dogbane")
zone.forageIcons.berry = spot("berry", 14, 10, "Base.BerryGeneric3", "Berries")
zone.forageIcons.upstairs = { id = "upstairs", x = 10, y = 10, z = 1, itemType = "Base.Dogbane" }
zone.forageIcons.unknown = spot("unknown", 10, 11, "Base.NotForage")

local clock = 1000
local level = 0
local finder = { id = "sc-finder", items = {} }
local other = { id = "sc-other", items = {} }
SC.GameplayUtil = {
    idOf = function(actor) return actor.id end,
    nowMs = function() return clock end,
    modData = function(item) return item and item.data end,
    inventory = function(actor) return actor.items end,
    itemType = function(item) return item and item.type end,
    call = function(object, method, value)
        if object == nil then return nil, false end
        if method == "getPerkLevel" then return value == Perks.PlantScavenging and level or 0, true end
        if method == "getPoisonPower" then return object.poison, true end
        return nil, false
    end,
}

check(Forage.available(), "the stock forage system is recognised")
check(Forage.zoneAt(5, 5) == zone and Forage.zoneAt(150, 5) == nil, "zone lookup uses the stock zone at a square")
check(Forage.zoneById("zoneA") == zone and Forage.zoneById("missing") == nil, "saved zones resolve by id")
zone.name = "Unknown"
check(Forage.zoneById("zoneA") == nil, "a zone the stock cannot define is never used")
zone.name = "BirchMixForest"

-- Top-up adds stock spots once per zone in ten minutes, never past the stock.
check(Forage.topUp(zone, clock) and #calls.icons == 1 and calls.icons[1].count == 16
    and calls.icons[1].recreate == false, "a zone with fewer spots than stock gets up to 16 stock spots")
check(not Forage.topUp(zone, clock + 1000) and #calls.icons == 1, "a second top-up waits ten minutes")
zone.itemsLeft = 3
check(not Forage.topUp(zone, clock + 700000) and #calls.icons == 1, "a zone with as many spots as stock is left alone")
zone.itemsLeft = 9

-- Nearest spot: allowed, same floor, known item, not claimed or failed.
local from = { x = 10, y = 10 }
local function allowAll() return true end
local best = Forage.nearest(finder, zone, from, allowAll, clock)
check(best == zone.forageIcons.near, "the nearest spot this companion may take wins: " .. tostring(best and best.id))
finder.herbalist = true
check(Forage.nearest(finder, zone, from, allowAll, clock) == zone.forageIcons.herb,
    "the stock recipe check admits medicinal plants once the companion is a Herbalist")
finder.herbalist = false
check(Forage.nearest(finder, zone, from, function(candidate) return candidate.id ~= "near" end, clock)
    == zone.forageIcons.berry, "the caller's area filter excludes spots")

check(Forage.claim("near", other.id, clock), "another forager claims the near spot")
check(not Forage.claim("near", finder.id, clock), "a claimed spot cannot be claimed twice")
check(Forage.nearest(finder, zone, from, allowAll, clock) == zone.forageIcons.berry,
    "a spot claimed by another forager is skipped")
check(Forage.nearest(other, zone, from, allowAll, clock) == zone.forageIcons.near,
    "the claimant still sees its own spot")
Forage.release("near", finder.id)
check(Forage.claimedByOther("near", finder.id, clock), "only the claimant can release a claim")
check(not Forage.claimedByOther("near", finder.id, clock + 120000), "a claim lapses after two minutes")
check(Forage.claim("near", finder.id, clock + 120000), "a lapsed claim can be taken")
Forage.release("near", finder.id)
check(not Forage.claimedByOther("near", other.id, clock + 120000), "a released claim is free")

Forage.markFailed("near", clock)
check(Forage.nearest(finder, zone, from, allowAll, clock + 1000) == zone.forageIcons.berry,
    "an unreachable spot rests")
check(Forage.nearest(finder, zone, from, allowAll, clock + 600000) == zone.forageIcons.near,
    "an unreachable spot is tried again after ten minutes")

-- A queued player action can still pay out from its cached icon after removal.
-- Yield only its exact zone and spot, including while the action is still queued.
local player = {}
getSpecificPlayer = function(index) return index == 0 and player or nil end
local playerPick = { Type = "ISForageAction", zoneData = zone, iconID = "near" }
local otherZonePick = { Type = "ISForageAction", zoneData = { id = "other" }, iconID = "near" }
local walk = { Type = "ISWalkToTimedAction", zoneData = zone, iconID = "near" }
local playerActions = { queue = { walk, otherZonePick }, current = walk }
ISTimedActionQueue = { queues = { [player] = playerActions } }
check(Forage.nearest(finder, zone, from, allowAll, clock + 600000) == zone.forageIcons.near,
    "unrelated types and another zone do not reserve the exact spot")
playerActions.queue[3] = playerPick
check(Forage.nearest(finder, zone, from, allowAll, clock + 600000) == zone.forageIcons.berry,
    "a queued player pickup makes the exact spot yield to another candidate")
local exact = zone.forageIcons.near
local denied, pendingReason = Forage.take(finder, zone, exact, { owner = finder.id, base = "camp" }, 1)
check(denied == nil and pendingReason == "forage_player_pickup_pending" and zone.forageIcons.near == exact
    and zone.itemsLeft == 9 and calls.take == 0 and made == 0 and #calls.xp == 0,
    "the commit guard preserves stock, inventory and XP while the pickup is queued")
playerActions.queue, playerActions.current = { playerPick }, playerPick
check(Forage.take(finder, zone, exact, nil, 1) == nil and zone.forageIcons.near == exact,
    "the active player action also keeps its spot")

-- Take: below Foraging 5 a poisoned find comes home unmarked, as for the player.
local berry = zone.forageIcons.berry
local report = Forage.take(finder, zone, berry, { owner = finder.id, base = "camp" }, 7.5)
check(report and report.kept == 2 and report.discarded == 0, "a low-skill forager keeps both berries")
check(spawnSeen and spawnSeen.character == finder and spawnSeen.inventory == finder.items
    and spawnSeen.def == itemDefs["Base.BerryGeneric3"], "stock spawn functions run with the companion")
check(#finder.items == 2 and finder.items[1].poison == 7, "the poisoned berry reaches the companion")
check(Forage.receipt(finder.items[1]).owner == finder.id and Forage.receipt(finder.items[2]).base == "camp",
    "every kept find carries the camp receipt")
check(zone.forageIcons.berry == nil and calls.take == 1 and zone.itemsLeft == 8,
    "the spot leaves the zone and the stock falls by one")
check(#calls.updates == 1 and calls.updates[1].id == "berry" and calls.updates[1].icon == nil,
    "every player's search view drops the spot")
check(calls.fatigue == 1 and calls.endurance == 1, "the stock effort costs apply to the finder")
check(#calls.xp == 1 and calls.xp[1].character == finder and calls.xp[1].distance == 7.5,
    "the finder earns the stock Foraging XP for the walk")
check(#rolls == 0, "a fixed stock count rolls nothing")
playerActions.queue, playerActions.current = {}, nil
check(Forage.nearest(finder, zone, from, allowAll, clock + 600000) == exact,
    "a cancelled player pickup leaves its spot available")

-- Foraging 5 and up: poisoned finds are thrown away; the spot is still used.
level = 5
zone.forageIcons.berry2 = spot("berry2", 15, 10, "Base.BerryGeneric3", "Berries")
local added = #calls.added
report = Forage.take(finder, zone, zone.forageIcons.berry2, { owner = finder.id, base = "camp" }, 99)
check(report and report.kept == 1 and report.discarded == 1 and #calls.added == added + 1
    and calls.added[#calls.added].poison == 0, "a skilled forager throws the poisoned berry away")
check(zone.forageIcons.berry2 == nil and calls.take == 2, "a discarded find still uses up the spot")
check(calls.xp[#calls.xp].distance == 20, "XP for the walk is capped at the stock 20")

-- Ranged counts roll as the stock icon does; a stored count wins.
report = Forage.take(finder, zone, zone.forageIcons.herb, nil, 0)
check(report == nil, "a spot this companion may not take stays put")
check(zone.forageIcons.herb ~= nil and calls.take == 2, "a refused take changes nothing")
finder.herbalist = true
report = Forage.take(finder, zone, zone.forageIcons.herb, nil, 0)
check(report and report.kept == 3 and rolls[1][1] == 1 and rolls[1][2] == 3,
    "a ranged count rolls the stock way: " .. tostring(report and report.kept))
check(calls.xp[#calls.xp].distance == 1, "the shortest walk still pays the stock minimum")
check(Forage.receipt(finder.items[#finder.items]) == nil, "no receipt is written when none is asked for")
zone.forageIcons.counted = spot("counted", 16, 10, "Base.Dogbane")
zone.forageIcons.counted.count = 4
report = Forage.take(finder, zone, zone.forageIcons.counted, nil, 2)
check(report and report.kept == 4 and #rolls == 1, "a count stored on the spot is used as is")

-- A spot already gone is never taken twice.
local stale = spot("stale", 17, 10, "Base.Dogbane")
local before = calls.take
local missing, why = Forage.take(finder, zone, stale, nil, 1)
check(missing == nil and why == "forage_spot_gone" and calls.take == before, "a stale spot is refused")
local replaced = spot("near", 12, 10, "Base.Dogbane")
missing = Forage.take(finder, zone, replaced, nil, 1)
check(missing == nil and zone.forageIcons.near ~= replaced and calls.take == before,
    "a different spot table under the same id is refused")
check(Forage.spotPresent(zone, zone.forageIcons.near) and not Forage.spotPresent(zone, replaced),
    "spot presence is by exact table")

-- Without the stock client helper the spot still leaves the zone, and every
-- player's search view hears of it through the stock event.
local client = forageClient
forageClient = nil
local events = {}
triggerEvent = function(name, zoneData, id, icon) events[#events + 1] = { name = name, zone = zoneData, id = id, icon = icon } end
zone.forageIcons.plain = spot("plain", 18, 10, "Base.Dogbane")
report = Forage.take(finder, zone, zone.forageIcons.plain, nil, 1)
check(report and zone.forageIcons.plain == nil and #events == 1 and events[1].name == "onUpdateIcon"
    and events[1].id == "plain" and events[1].icon == nil, "without the client helper the stock event removes the spot")
forageClient = client

-- Expedition capacity rejection happens before the shared spot/XPs change.
local capacitySpot = spot("capacity", 19, 10, "Base.Dogbane")
zone.forageIcons.capacity = capacitySpot
local stock, takeCount, xpCount, inventoryCount = zone.itemsLeft, calls.take, #calls.xp, #finder.items
local blocked, reason = Forage.take(finder, zone, capacitySpot, nil, 1, function(items)
    check(#items == 1 and items[1].type == "Base.Dogbane", "the capacity gate sees exact built items")
    return false, "forage_bag_full"
end)
check(not blocked and reason == "forage_bag_full" and Forage.spotPresent(zone, capacitySpot)
    and zone.itemsLeft == stock and calls.take == takeCount and #calls.xp == xpCount
    and #finder.items == inventoryCount, "full bags leave the exact shared spot and award no XP")

local item = finder.items[1]
Forage.clearReceipt(item)
check(Forage.receipt(item) == nil, "a stored find loses its receipt")
local focus = SC.ForageExpedition.matchesFocus
check(focus("materials", "WildPlants", "Base.Dogbane")
    and not focus("materials", "WildPlants", "Base.Marigold"),
    "Materials includes native Dogbane without pulling in unrelated wild plants")
check(focus("materials", "CraftingMaterials", "Base.Rope")
    and focus("medicinal", "MedicinalPlants", "Base.Plantain")
    and focus("food", "Berries", "Base.BerryGeneric3"),
    "normal native categories still narrow the other focus choices")
SC_TEST_REPORT = "FORAGE_PICK_PASS checks=" .. tostring(checks)
