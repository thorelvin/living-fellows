-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local Contracts, Trade, U = SC.FactionContracts, SC.Trade, SC.GameplayUtil
local checks, hour, made = 0, 240, 0
local groups, actors, stashes, notes, rescue, standing = {}, {}, {}, {}, {}, {}
local deposited, observed = {}, {}

local function check(value, message)
    checks = checks + 1
    assert(value, "check " .. tostring(checks) .. " failed: " .. message)
end

local function empty(value)
    for _ in pairs(value) do return false end
    return true
end

local function inventory()
    local value = { items = {}, capacity = 64 }
    function value:getItems() return self.items end
    function value:getCapacityWeight() return #self.items end
    function value:getEffectiveCapacity() return self.capacity end
    function value:hasRoomFor() return #self.items < self.capacity end
    function value:AddItem(item)
        self.items[#self.items + 1] = item
        item.owner = self
        if self.failAfter == true then
            self.failAfter = nil
            error("injected native add failure after insertion")
        end
        return item
    end
    function value:Remove(item)
        for index, candidate in ipairs(self.items) do
            if candidate == item then
                table.remove(self.items, index)
                item.owner = nil
                return
            end
        end
    end
    return value
end

function instanceItem(fullType)
    made = made + 1
    local item = { fullType = fullType, nativeId = 1000 + made, modData = {} }
    function item:getID() return self.nativeId end
    function item:getFullType() return self.fullType end
    function item:getContainer() return self.owner end
    function item:getWorldItem() return nil end
    function item:getModData() return self.modData end
    function item:getActualWeight() return 1 end
    function item:getCondition() return 10 end
    return item
end

local function actor(id)
    local value = { id = id, inventory = inventory(), x = 0, y = 0, z = 0 }
    function value:getInventory() return self.inventory end
    actors[id] = { id = id, actor = value, runtime = {} }
    return value
end

local player = actor("camp-contract-player")
function getSpecificPlayer() return player end
function getGameTime() return { getWorldAgeHours = function() return hour end } end
U.nowMs = function() return hour * 3600000 end
U.distance = function(a, b)
    local dx, dy = a.x - b.x, a.y - b.y
    return math.sqrt(dx * dx + dy * dy)
end
U.idOf = function(value) return value and value.id end
U.canSee = function() return true end
U.refreshContainerVisuals = function() end
local oldConfig = SC.Config.get
SC.Config.get = function(key)
    if key == "debugSpawnEnabled" then return true end
    return oldConfig(key)
end
SC.Registry = { byId = function(id) return actors[id] end }
SC.FactionWorld = { notePlayerAction = function(id, kind)
    rescue[#rescue + 1] = { id = id, kind = kind }
end }
SC.Factions = {
    group = function(id) return groups[id] end,
    adjustStanding = function(id, delta) standing[id] = (standing[id] or 0) + delta return true end,
    noteTradedContainerItem = function(id, owner, source, item)
        observed[#observed + 1] = { id, owner, source, item }
    end,
    noteTradedContainerDeposit = function(id, owner, source, item)
        deposited[#deposited + 1] = { id, owner, source, item }
    end,
}
SC.FactionLife = {
    initialize = function(group)
        group.life = type(group.life) == "table" and group.life or {}
        return group.life
    end,
    canTalk = function(_, visitingPlayer) return visitingPlayer == player end,
    addMapAnnotation = function(text, x, y) notes[text] = { x = x, y = y } return true end,
    removeMapAnnotation = function(text, x, y)
        local value = notes[text]
        if value and value.x == x and value.y == y then notes[text] = nil return true end
        return false
    end,
}
SC.HouseholdStash = {
    identity = function(group) return group and group.stashKey end,
    container = function(group)
        if not group or group.unloaded then return nil, "household_stash_unloaded" end
        return stashes[group.id]
    end,
}
SC.Persistence = {
    captureDetachedItem = function(item)
        return { roots = { { nativeId = item.nativeId, modData = item.modData } } }
    end,
}

local function house(id, x)
    local resident = actor(id .. ":leader")
    resident.inventory.capacity = 0
    local group = { id = id, archetype = "barricaded_household", lifecycle = "settled",
        standing = "Trusted", house = { anchor = { x = x, y = 500, z = 0 } },
        life = { personality = { primary = "Resourceful" } }, discovered = true,
        members = { { key = "lead", actorId = resident.id, role = "leader" } },
        stashKey = id .. ":shelf", barterUnlocked = true,
    }
    groups[id], stashes[id] = group, inventory()
    return group, stashes[id]
end

local function camp(id, x)
    local group = { id = id, archetype = "bandit_camp", lifecycle = "settled",
        house = { anchor = { x = x, y = 505, z = 0 } }, discovered = false }
    groups[id] = group
    return group
end

local borrower, stash = house("contract-home", 500)
local bandits = camp("contract-bandits", 610)
Contracts.initialize(borrower)
check(borrower.social.contract.offer.kind ~= "bandit_camp", "normal household cannot offer a fictitious bandit contract")
borrower.extortion = { active = true, campId = bandits.id }
check(Contracts.initialize(borrower).contract.offer.kind ~= "bandit_camp",
    "a camp that has not yet come for supplies gives no reason to ask for help")
borrower.extortion.lastOutcome = "abstract"
check(not Contracts.accept(borrower, player, false), "ordinary acceptance requires talking about the household's needs")
local revealed, text = Contracts.talk(borrower, player, "needs", false)
local deal = borrower.social.contract.offer
check(revealed and string.find(text, "taking our supplies", 1, true)
    and deal.kind == "bandit_camp" and deal.campId == bandits.id and empty(notes),
    "the revealed offer names real extortion and waits for acceptance to mark the map")
groups[bandits.id] = nil
check(Contracts.validate(borrower) and borrower.social.contract.offer == deal,
    "save validation preserves an offered contract before the restored camp is registered")
groups[bandits.id] = bandits
check(Contracts.accept(borrower, player, false), "normal conversation accepts the verified camp")
deal = borrower.social.contract.active
local note = notes[deal.marker.text]
local distance = U.distance(note, bandits.house.anchor)
check(note and distance >= 3 and distance < 8 and not bandits.discovered and not deal.deadlineHour,
    "the map gets a closer approximate real marker without finding the camp or starting an unrelated timer")
check(bandits.life and bandits.life.banditTipHour == 240 and not bandits.discovered,
    "the marked camp stays a full week from the acceptance, as after a tip-off")
check(not Contracts.chooseReward(borrower, player, 1, false) and #stash.items == 0,
    "talking alone cannot seed or claim the reward")
hour = hour + 96
check(Contracts.pulseGroup(borrower, player, U.nowMs()) and borrower.social.contract.active == deal,
    "an active camp does not expire as a normal timed delivery")

bandits.lifecycle = "destroyed"
borrower.extortion.active = false
check(Contracts.progress(borrower, player).ready, "clearing the recorded camp marks the contract ready")
stash.capacity = 0
local paid, reason = Contracts.chooseReward(borrower, player, 1, false)
check(not paid and reason == "camp_reward_shelf_full" and #stash.items == 0
    and not deal.rewardStash and #rescue == 0, "a full shelf never mints a partial payout or rescue credit")
stash.capacity, stash.failAfter = 64, true
hour = hour + 1
check(Contracts.pulseGroup(borrower, player, U.nowMs()) and #stash.items == 8
    and deal.rewardStash.ready == true and #deposited == 8,
    "two native bundles are stocked once, even when AddItem changes the stash before throwing")
local repair, medical = {}, {}
for _, item in ipairs(stash.items) do
    local choice = item.modData.LF_QuestRewardChoice
    local bundle = choice == 1 and repair or medical
    bundle[#bundle + 1] = item
end
check(Trade.selectionValue(repair) >= 60 and Trade.selectionValue(medical) >= 60
    and empty(Trade.catalog(borrower.id)), "both exact choices meet the value floor and ordinary barter protects them")
local sameSave = assert(SC.StableValue.copyStrict(borrower, { maxDepth = 16, maxEntries = 4096 }))
check(Contracts.validate(sameSave), "the exact stash receipt validates in a copied save")
groups[borrower.id], borrower = sameSave, sameSave
deal = borrower.social.contract.active

local original = repair[1]
stash:Remove(original)
local lookalike = instanceItem(original.fullType)
lookalike.modData = original.modData
stash:AddItem(lookalike)
local before = made
paid, reason = Contracts.chooseReward(borrower, player, 1, false)
check(not paid and reason == "camp_reward_stock_missing" and made == before
    and not original.owner and lookalike.owner == stash and #rescue == 0,
    "a same-type replacement with copied tags cannot impersonate the persisted native item")
stash:Remove(lookalike)
stash:AddItem(original)

borrower.unloaded = true
check(not Contracts.chooseReward(borrower, player, 1, false) and #stash.items == 8
    and #player.inventory.items == 0, "the exact original shelf has to stream before payout")
borrower.unloaded = nil
local oldHolderKey = borrower.stashKey
borrower.stashKey = "invalid-shelf-replacement"
check(not Contracts.chooseReward(borrower, player, 1, false) and #stash.items == 8,
    "shelf replacement cannot reroute a reserved payout")
borrower.stashKey = oldHolderKey

player.inventory.capacity = 0
paid, reason = Contracts.chooseReward(borrower, player, 1, false)
check(not paid and reason == "player_inventory_full" and #stash.items == 8
    and borrower.social.contract.active == deal and deal.selectedReward == nil and #rescue == 0,
    "a full player keeps exact goods in the stash and leaves the contract retryable")
player.inventory.capacity = 64
check(Contracts.chooseReward(borrower, player, 1, false), "public turn-in claims the chosen bundle")
check(#player.inventory.items == #repair and #observed == #repair and #stash.items == #medical,
    "only the selected bundle moved and only its exact removals were exempt from theft")
for _, item in ipairs(repair) do
    check(item.owner == player.inventory and item.modData.LF_QuestId == nil,
        "selected stock arrives by original native object")
end
for _, item in ipairs(medical) do
    check(item.owner == stash and item.modData.LF_QuestId == nil,
        "unchosen stock stays in the shelf for the household")
end
check(not borrower.social.contract.active and borrower.social.trade.completedContracts == 1
    and standing[borrower.id] == 28 and #rescue == 1 and rescue[1].id == borrower.id
    and rescue[1].kind == "rescue" and not notes[deal.marker.text],
    "claiming updates standing, credits the helped household exactly once and removes the marked note")
check(not Contracts.chooseReward(borrower, player, 1, false) and #rescue == 1
    and #player.inventory.items == #repair, "repeat reward clicks do not pay or credit twice")

local other = house("dispersal-home", 600)
local vanished = camp("dispersal-bandits", 650)
check(Contracts.debugOffer(other.id, "medical")
    and Contracts.accept(other, player, false), "ordinary medical contract is active")
local oldDeal = other.social.contract.active
other.extortion = { active = true, campId = vanished.id, lastOutcome = "paid" }
check(Contracts.initialize(other).contract.active == oldDeal,
    "extortion leaves an already-accepted ordinary agreement intact")
check(Contracts.withdraw(other, player, false), "fixture retires its unrelated ordinary agreement")
hour = hour + 96
vanished.life = { banditTipHour = hour - 50 }
check(Contracts.talk(other, player, "needs", false)
    and Contracts.accept(other, player, false), "second household gives genuine camp agreement")
check(vanished.life.banditTipHour == hour, "an older tip-off week restarts when the household marks the camp")
local dismissed = other.social.contract.active
local originalStanding, broken = standing[other.id], other.social.trade.brokenPromises
vanished.lifecycle = "dispersed"
check(Contracts.pulseGroup(other, player, U.nowMs()), "camp dispersal closes without turning in")
check(not other.social.contract.active and not notes[dismissed.marker.text]
    and other.social.contract.history[#other.social.contract.history].outcome == "camp_dispersed"
    and standing[other.id] == originalStanding and other.social.trade.brokenPromises == broken
    and #rescue == 1 and #stashes[other.id].items == 0,
    "natural dispersal removes the precise note with no penalty, reward stock or rescue credit")
local function clearedAgreement(id, x)
    local home, shelf = house(id, x)
    local target = camp(id .. "-bandits", x + 40)
    home.extortion = { active = true, campId = target.id, lastOutcome = "resisted" }
    assert(Contracts.talk(home, player, "needs", false))
    assert(Contracts.accept(home, player, false))
    target.lifecycle = "destroyed"
    assert(Contracts.pulseGroup(home, player, U.nowMs()))
    return home, shelf
end

local alternate, alternateShelf = clearedAgreement("alternate-home", 700)
local medicines = {}
for _, item in ipairs(alternateShelf.items) do
    if item.modData.LF_QuestRewardChoice == 2 then medicines[#medicines + 1] = item end
end
local repairPiece = alternateShelf.items[1]
alternateShelf:Remove(repairPiece)
local preAlternate = made
check(Contracts.chooseReward(alternate, player, 2, false) and made == preAlternate,
    "the intact other bundle can pay after a stolen item without creating a replacement")
for _, item in ipairs(medicines) do
    check(item.owner == player.inventory, "the intact alternate still uses exact native objects")
end
check(#rescue == 2 and rescue[2].id == alternate.id and not repairPiece.owner,
    "alternate completion credits once and leaves stolen stock untouched")

local waive = clearedAgreement("waiver-home", 850)
local agreement = waive.social.contract.active
waive.unloaded = true
local previousGuard = Trade.hasCampRewardRecovery
Trade.hasCampRewardRecovery = function(id, contractId)
    return id == waive.id and contractId == agreement.id
end
local closed, closeReason = Contracts.withdraw(waive, player, false)
check(not closed and closeReason == "trade_recovery_pending" and waive.social.contract.active == agreement,
    "a reward may not be waived while an exact payout receipt still needs resolution")
Trade.hasCampRewardRecovery = previousGuard
local countBeforeWaiver = #player.inventory.items
closed, closeReason = Contracts.withdraw(waive, player, false)
check(closed and closeReason == "camp_reward_waived"
    and waive.social.trade.brokenPromises == 0 and waive.social.trade.completedContracts == 1
    and standing[waive.id] == 28 and #rescue == 3 and rescue[3].id == waive.id
    and #player.inventory.items == countBeforeWaiver and not notes[agreement.marker.text],
    "a closed agreement with no payout grants earned completion without loot or a broken promise")
check(not Contracts.withdraw(waive, player, false) and #rescue == 3,
    "forgoing a reward cannot credit the objective twice")
print("BANDIT_CONTRACT_PASS checks=" .. tostring(checks))
