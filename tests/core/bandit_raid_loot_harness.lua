-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local Loot, Toll, U = SC.BanditRaidLoot, SC.BanditToll, SC.GameplayUtil
local checks, now, serial = 0, 0, 100
local permission, defenders, route, cancelled = true, 0, nil, 0
local activeBase, marks, endpoints, actors, camp
local workTransfers, verifiedTransfer = 0, SC.WorkTransport.transferVerified
SC.WorkTransport.transferVerified = function(...)
    workTransfers = workTransfers + 1
    return verifiedTransfer(...)
end

local function check(condition, message)
    checks = checks + 1
    assert(condition, "check " .. tostring(checks) .. " failed: " .. message)
end

local function inventory(maximum)
    local value = { items = {}, maximum = maximum or 40 }
    function value:getItems() return self.items end
    function value:contains(item)
        for _, other in ipairs(self.items) do if item == other then return true end end
        return false
    end
    function value:hasRoomFor() return #self.items < self.maximum end
    function value:isLockedToCharacter() return self.locked == true end
    function value:isRemoveItemAllowed() return self.blocked ~= true end
    function value:AddItem(item)
        if self.rejectAdd == true then return nil end
        self.items[#self.items + 1] = item
        item.owner = self
        return item
    end
    function value:Remove(item)
        for index, other in ipairs(self.items) do
            if item == other then
                table.remove(self.items, index)
                item.owner = nil
                return
            end
        end
    end
    return value
end

local function supply(itemType, category, data)
    serial = serial + 1
    local item = { id = serial, typeName = itemType, category = category, data = data or {} }
    function item:getFullType() return self.typeName end
    function item:getID() return self.id end
    function item:getContainer() return self.owner end
    function item:getWorldItem() return nil end
    function item:isFood() return self.category == "food" end
    function item:isFavorite() return self.favorite == true end
    function item:getCondition() return 10 end
    function item:getModData() return self.data end
    function item:hasModData() return true end
    return item
end

local function place(markId, category, x)
    local mark = { id = markId, category = category, objectId = "object:" .. markId,
        x = x, y = 0, z = 0 }
    local object = { x = x, y = 0, z = 0 }
    local chest = inventory()
    function chest:getParent() return object end
    marks[#marks + 1] = mark
    endpoints[markId] = { mark = mark, object = object, chest = chest }
    return mark, chest, object
end

local function actor(id, x)
    local value = { id = id, x = x, y = 0, z = 0, inventory = inventory(), contact = {} }
    function value:getInventory() return self.inventory end
    function value:isOnFloor() return self.down == true end
    actors[id] = { id = id, actor = value, runtime = {} }
    return value
end

U.nowMs = function() return now end
U.position = function(value) return value.x, value.y, value.z end
U.isDead = function(value) return value.dead == true end
U.isValidActor = function(value) return not U.isDead(value) end
U.squareOf = function(value) return value end
U.loadedSquare = function(value) return value end
U.refreshContainerVisuals = function() end
U.directInteractionAccess = function(subject, target)
    return subject.contact[target] == true, { target }, "approach_required"
end
local function reset()
    permission, defenders, route, cancelled = true, 0, nil, 0
    activeBase, marks, endpoints, actors = { id = "test-base" }, {}, {}, {}
    camp = { id = "raiders", bandit = { stash = { locator = { x = 80, y = 0, z = 0 } } },
        house = { anchor = { x = 80, y = 0, z = 0 } },
        members = { { key = "lead", actorId = "one" }, { key = "support", actorId = "two" } },
        nightParty = { kind = "raid", phase = "active", baseId = activeBase.id,
            members = { { key = "lead" }, { key = "support" } } },
    }
    return actor("one", 0), actor("two", 4)
end

SC.BaseLife = {
    active = function() return activeBase end,
    storageRows = function() return marks end,
    storage = function(id) return endpoints[id] and endpoints[id].mark end,
    resolveContainer = function(mark)
        local row = endpoints[mark.id]
        return row and row.chest, row and row.object
    end,
    isInside = function(mark) return mark.outside ~= true end,
}
SC.Factions = {
    member = function(group, key)
        for _, member in ipairs(group.members) do if member.key == key then return member end end
    end,
}
SC.Registry = { byId = function(id) return actors[id] end }
SC.BanditRaidParty = {
    row = function(group, member)
        for _, row in ipairs(group.nightParty.members) do
            if row.key == member.key then return row, group.nightParty end
        end
    end,
    activeRaider = function(_, member) return not member.surrendered and not member.departed end,
}
SC.BanditRaids = { mayRaid = function(_, _, player) return permission and not player.away end }
SC.BaseAlert = { raidDefendersVisible = function() return defenders end }
SC.Navigation = {
    status = function(subject) return { action = subject.pathAction } end,
    cancel = function(subject) cancelled = cancelled + 1 subject.pathAction = nil return true end,
    requestAny = function(subject, squares, mode, intent)
        route = { actor = subject, square = squares[1], intent = intent, mode = mode }
        subject.pathAction = intent.action
        return true, "path_started"
    end,
}
SC.FactionBehavior = { navigationIntent = function(group, intent)
    intent.cohortKey = group.id
    return intent
end }

local player = {}
local function update(subject, memberKey)
    now = now + 400
    return Loot.updateActor(subject, player, camp, { memberKey = memberKey })
end

local first, second = reset()
local mark, food, foodObject = place("food", "food", 1)
local medicalMark, medical, medicalObject = place("med", "medical", 4)
local _, general = place("general", "general", 0)
local unmarkedFood = general:AddItem(supply("Base.TinnedBeans", "food"))
local wrongKind = food:AddItem(supply("Base.Bandage", "medicine"))
local favorite = food:AddItem(supply("Base.CannedSardines", "food"))
favorite.favorite = true
local reserved = medical:AddItem(supply("Base.Bandage", "medicine", { LF_TradeRecoveryId = "owned" }))
local exactFood, exactMedicine = {}, {}
for _ = 1, 6 do
    exactFood[#exactFood + 1] = food:AddItem(supply("Base.TinnedBeans", "food"))
    exactMedicine[#exactMedicine + 1] = medical:AddItem(supply("Base.Bandage", "medicine"))
end

check(update(first, "lead") and route and route.actor == first and route.square == foodObject
    and route.intent.action == "bandit_raid_loot" and route.intent.cohortKey == camp.id
    and route.intent.doorBashAsLastResort == true and camp.nightParty.loot.count == 0,
    "loaded marked storage supplies the capability-gated last-resort door route without a remote take")
update(second, "support")
check(route.actor == second and route.square == medicalObject,
    "a second raider approaches a different eligible mark instead of crowding the first")
first.contact[foodObject] = true
player.away = true
check(not update(first, "lead") and camp.nightParty.loot.count == 0 and cancelled == 1,
    "leaving the base immediately cancels an active loot route and permits no take")
player.away = nil
defenders = 2
check(not update(first, "lead") and camp.nightParty.loot.count == 0,
    "two visible defenders prevent a take on the final contact")
defenders = 0
check(not update(first, "support") and camp.nightParty.loot.count == 0,
    "a selected party member cannot act through somebody else's actor")
first.down = true
check(not update(first, "lead") and camp.nightParty.loot.count == 0,
    "a downed member cannot loot while the scheduler switches to withdrawal")
first.down = nil
second.contact[medicalObject] = true
for _ = 1, 6 do
    update(first, "lead")
    update(second, "support")
end
local raid, stash = camp.nightParty, camp.bandit.stash
check(Loot.finished(camp) and raid.loot.count == 8 and #raid.loot.items == 8 and #stash.cargo == 8,
    "a shared persisted limit stops simultaneous raiders at eight confirmed exact receipts")
check(#first.inventory.items == 4 and #second.inventory.items == 4
    and general:contains(unmarkedFood) and food:contains(wrongKind)
    and food:contains(favorite) and medical:contains(reserved),
    "only the matching supplies from the two marked stores move")
check(workTransfers == 8, "each committed take passes the companions' exact native transfer boundary")
for index = 1, 4 do
    check(exactFood[index].owner == first.inventory and exactMedicine[index].owner == second.inventory,
        "the original native item instances moved to their own raiders")
end
check(Loot.validate(raid.loot, raid) and Toll.validateStash(stash), "both stable receipt ledgers validate")
local saved = assert(SC.StableValue.copyStrict(raid.loot, { maxDepth = 12, maxEntries = 256 }))
saved.items[2].id = saved.items[1].id
check(not Loot.validate(saved, raid), "a duplicate ID cannot restore a raid ledger")
saved.items[2].id = raid.loot.items[2].id
saved.items[2].memberKey = "none"
check(not Loot.validate(saved, raid), "a restored receipt must belong to the exact raid roster")

local banditStorage, banditObject = inventory(40), { x = 80, y = 0, z = 0 }
function banditStorage:getParent() return banditObject end
SC.Factions.resolveQuestContainer = function(locator)
    return banditStorage, "loaded", locator
end
first.contact[banditObject], second.contact[banditObject] = true, true
check(not Loot.intake(first, camp, player, "lead") and #banditStorage.items == 0,
    "the bandit-side shelf does not take raid cargo before retreat")
-- Older toll cargo carried by the same raider is not this raid's haul.
local tollCargo = { id = "toll-older", memberKey = "lead" }
local raidCargo = {}
for index, cargo in ipairs(stash.cargo) do raidCargo[index] = cargo end
stash.cargo = { tollCargo }
check(not Loot.carrying(camp, "lead") and not Loot.carrying(camp, nil),
    "older toll cargo alone does not count as raid cargo")
stash.cargo = raidCargo
check(Loot.carrying(camp, "lead") and Loot.carrying(camp, "support") and not Loot.carrying(camp, "nobody"),
    "each raider is known to carry its own raid haul")
raid.phase, banditStorage.maximum = "returning", 0
check(not Loot.intake(first, camp, player, "lead") and #stash.cargo == 8,
    "the real stash capacity can delay intake without dropping cargo")
banditStorage.maximum = 40
for _ = 1, 4 do
    now = now + 3200
    Loot.intake(first, camp, player, "lead")
    Loot.intake(second, camp, player, "support")
end
check(Loot.intake(first, camp, player, "lead") and #stash.cargo == 0
    and #banditStorage.items == 8 and raid.loot.count == 8,
    "retreat settles all eight exact items through the ordinary bandit stash operation")
check(not Loot.carrying(camp, "lead") and not Loot.carrying(camp, "support"),
    "nobody carries raid cargo once it is stored")
for index = 1, 4 do
    check(exactFood[index].owner == banditStorage and exactMedicine[index].owner == banditStorage,
        "the stash takes the same original objects instead of re-creating them")
end

first, second = reset()
local _, source, sourceObject = place("same-carrier", "food", 0)
local older = source:AddItem(supply("Base.Watermelon", "food"))
assert(Toll.acceptCollectionCargo(camp, "lead", source, older))
local heavy = source:AddItem(supply("Base.Ham", "food"))
local light = source:AddItem(supply("Base.TinnedBeans", "food"))
local decoy = first.inventory:AddItem(supply("Base.TinnedBeans", "food"))
first.contact[sourceObject], first.contact[banditObject] = true, true
assert(update(first, "lead") and update(first, "lead"))
raid, stash = camp.nightParty, camp.bandit.stash
raid.phase = "returning"
banditStorage = inventory(40)
function banditStorage:getParent() return banditObject end
function banditStorage:getFreeCapacity() return 1 end
function older:getUnequippedWeight() return 4 end
function heavy:getUnequippedWeight() return 2 end
local allowHeavy, olderChecks = false, 0
function banditStorage:hasRoomFor(_, item)
    if item == older then olderChecks = olderChecks + 1 return false end
    return item ~= heavy or allowHeavy
end

local ordinary = assert(Toll.intent(first, camp, player))
local stored, reason = Toll.update(first, camp, player, ordinary)
check(not stored and reason == "destination_full" and olderChecks == 1 and not Toll.intent(first, camp, player),
    "ordinary toll still tries the older cargo first and backs off on a capacity refusal")
local replacementParty = { kind = "raid", phase = "returning", members = raid.members, loot = raid.loot }
second.contact[banditObject] = true
local stale, staleReason = Toll.storeRaidCargo(first, camp, replacementParty, "lead")
local wrong, wrongReason = Toll.storeRaidCargo(second, camp, raid, "lead")
check(not stale and staleReason == "bandit_raid_intake_stale"
    and not wrong and wrongReason == "bandit_raid_intake_stale" and #banditStorage.items == 0,
    "a replaced party or wrong native carrier cannot authorize raid intake")
raid.members[1].returned = true
check(not Toll.storeRaidCargo(first, camp, raid, "lead") and #banditStorage.items == 0,
    "an already returned row cannot reopen raid intake")
raid.members[1].returned = nil

stored, reason = Loot.intake(first, camp, player, "lead")
check(not stored and reason == "bandit_toll_stored" and banditStorage:contains(light)
    and first.inventory:contains(older) and first.inventory:contains(heavy) and first.inventory:contains(decoy)
    and #stash.cargo == 2 and olderChecks == 1 and Loot.carrying(camp, "lead"),
    "same carrier unloads an exact fitting raid item past blocked older cargo, native refusal and ordinary cooldown")

local heavyType = stash.cargo[2].type
stash.cargo[2].type = "Base.Bandage"
check(not Loot.carrying(camp, "lead") and Loot.intake(first, camp, player, "lead")
    and #stash.cargo == 2 and banditStorage:contains(light),
    "matching item ID alone cannot claim an unrelated cargo type")
stash.cargo[2].type = heavyType
stored, reason = Loot.intake(first, camp, player, "lead")
check(not stored and reason == "destination_full" and #stash.cargo == 2,
    "full raid cargo retains exact custody and reports its own obstruction")
allowHeavy = true
stored, reason = Loot.intake(first, camp, player, "lead")
check(not stored and reason == "bandit_raid_intake_waiting" and not banditStorage:contains(heavy),
    "raid storage uses its own bounded retry after capacity refusal")
now = now + 3001
check(Loot.intake(first, camp, player, "lead") and banditStorage:contains(heavy)
    and #stash.cargo == 1 and stash.cargo[1].id == U.itemStableId(older, false)
    and first.inventory:contains(older) and first.inventory:contains(decoy)
    and not Loot.carrying(camp, "lead"),
    "successful retry removes only the last raid receipt and releases the member with their older cargo")

first, second = reset()
mark, food, foodObject = place("exact", "food", 1)
local original = food:AddItem(supply("Base.TinnedBeans", "food"))
update(first, "lead")
local replacement, replacementObject = inventory(), { x = 1, y = 0, z = 0 }
local unrelated = replacement:AddItem(supply("Base.TinnedBeans", "food"))
endpoints[mark.id].chest, endpoints[mark.id].object = replacement, replacementObject
first.contact[replacementObject] = true
local accepted, why = update(first, "lead")
check(not accepted and why == "bandit_raid_storage_changed" and camp.nightParty.loot.count == 0
    and original.owner == food and unrelated.owner == replacement and #first.inventory.items == 0,
    "a substituted native object at the same mark cannot finish the old approach")

first, second = reset()
mark, food, foodObject = place("locked", "food", 1)
original = food:AddItem(supply("Base.TinnedBeans", "food"))
first.contact[foodObject], food.locked = true, true
check(not update(first, "lead") and original.owner == food and camp.nightParty.loot.count == 0,
    "a native container lock defeats take even at its exact touch square")

first, second = reset()
mark, food, foodObject = place("rollback", "food", 1)
original = food:AddItem(supply("Base.TinnedBeans", "food"))
first.contact[foodObject], first.inventory.rejectAdd = true, true
check(not update(first, "lead") and original.owner == food and food:contains(original)
    and camp.nightParty.loot.count == 0 and not camp.bandit.stash.cargo,
    "a failed native destination add rolls back the original item without progress")

first, second = reset()
mark, food, foodObject = place("capacity", "food", 1)
original = food:AddItem(supply("Base.TinnedBeans", "food"))
first.contact[foodObject], first.inventory.maximum = true, 0
check(not update(first, "lead") and original.owner == food and camp.nightParty.loot.count == 0,
    "native carrier capacity never authorizes oversized raid intake")
second.contact[foodObject] = true
check(update(second, "support") and original.owner == second.inventory,
    "a second able raider can reach a shelf the first carrier could not take from")
first, second = reset()
for index = 1, 32 do place("unrelated-" .. tostring(index), "general", index) end
mark, food, foodObject = place("marked-after-unrelated", "food", 1)
original = food:AddItem(supply("Base.TinnedBeans", "food"))
first.contact[foodObject] = true
check(update(first, "lead") and original.owner == first.inventory,
    "unrelated marks do not consume the bounded search for Food and Medical")
first, second = reset()
local _, farShelf, farObject = place("far-door", "food", 45)
local generousItem = farShelf:AddItem(supply("Base.TinnedBeans", "food"))
local _, alternateShelf, alternateObject = place("other-door", "food", 60)
local alternateItem = alternateShelf:AddItem(supply("Base.TinnedBeans", "food"))
check(update(first, "lead") and route.square == farObject
    and route.intent.preferVerifiedPath == true and route.intent.doorBashAsLastResort == false,
    "distant marked storage uses an ordinary verified route without bashing unrelated doors")
now = now + 21000
SC.NativeActions = { workKind = function() return "bash_door" end }
check(update(first, "lead") and generousItem.owner == farShelf,
    "the stationary approach bound does not cut an active native bash")
SC.NativeActions = nil
now = now + 21000
check(not update(first, "lead") and generousItem.owner == farShelf,
    "an idle locked route is abandoned after bounded evidence of no progress")
first.contact[alternateObject] = true
check(update(first, "lead") and alternateItem.owner == first.inventory,
    "a blocked route permits a different exact marked shelf to be chosen")
first, second = reset()
local _, supplyCrate, supplyObject = place("distant-crate", "food", 45)
local exactItem = supplyCrate:AddItem(supply("Base.TinnedBeans", "food"))
local interior = { x = 11, y = 0, z = 0, isOutside = function() return false end }
local rejected = { x = 11, y = 1, z = 0, isOutside = function() return true end }
local alternate = { x = 10, y = -2, z = 0, isOutside = function() return true end }
local nearer = { x = 21, y = -2, z = 0, isOutside = function() return true end }
local candidates = { interior, rejected, alternate }
SC.BanditRaidParty.routePoint = function(_, _, admitted)
    for _, square in ipairs(candidates) do
        if admitted(square) then return square end
    end
end
local stepResult = true
SC.Navigation.request = function(subject, square, mode, intent)
    route = { actor = subject, square = square, intent = intent, mode = mode }
    subject.pathAction = intent.action
    return stepResult, stepResult and "path_started" or "path_blocked:door_locked"
end
check(update(first, "lead") and route.square == rejected
    and route.intent.stationaryFastRoute and route.intent.continuousApproach
    and not route.intent.doorBashAsLastResort and exactItem.owner == supplyCrate,
    "a distant crate uses a shorter outdoor approach with regular movement and no remote take")
stepResult = false
local continued, stepWhy = update(first, "lead")
check(continued and stepWhy == "bandit_raid_approach_retry",
    "a blocked short approach does not mark the distant crate inaccessible")
stepResult = true
check(update(first, "lead") and route.square == alternate,
    "a failed waypoint is excluded in favor of the next outdoor approach")
first.x, first.y = alternate.x, alternate.y
candidates = {nearer}
check(update(first, "lead") and route.square == nearer,
    "entering the previous approach tile allows a new bounded leg toward the same mark")
first.x, first.y = 35, -2
nearer.x, nearer.y = first.x, first.y
check(update(first, "lead") and route.square == supplyObject and route.intent.doorBashAsLastResort
    and exactItem.owner == supplyCrate,
    "the close approach returns to exact interaction squares and preserves the near-door policy")
first.contact[supplyObject] = true
check(update(first, "lead") and exactItem.owner == first.inventory,
    "only the original native contact can commit the exact item after a multi-leg approach")
print("BANDIT_RAID_LOOT_PASS checks=" .. tostring(checks))
