-- SPDX-License-Identifier: MIT

local companionInventory = { items = {} }
local playerInventory = { items = {} }
local otherInventory = { items = {} }
local function contains(container, item)
    for _, candidate in ipairs(container.items) do
        if candidate == item then return true end
    end
    return false
end
local function remove(container, item)
    for index, candidate in ipairs(container.items) do
        if candidate == item then table.remove(container.items, index) return end
    end
end

local companion = { inventory = companionInventory }
local square = { getZ = function() return 0 end }
function companion:getSquare() return square end
function companion:isDead() return false end
function companion:getInventory() return self.inventory end
function companion:getPrimaryHandItem() return self.primary end
function companion:getSecondaryHandItem() return self.secondary end
function companion:setPrimaryHandItem(item) self.primary = item end
function companion:setSecondaryHandItem(item) self.secondary = item end
function companion:removeAttachedItem(item) self.detached = item end
function companion:isEquippedClothing(item) return self.wornBag ~= nil and self.wornBag == item end
function companion:resetModelNextFrame() self.modelReset = true end

local player = { inventory = playerInventory }
function player:DistTo() return self.distance or 1 end
function player:getPlayerNum() return 0 end
function player:getSquare() return square end
function player:removeFromHands(item)
    if self.primary == item then self.primary = nil end
end

local lootPage = { inventoryPane = { inventory = otherInventory }, visible = false }
function lootPage:setNewContainer(container) self.inventoryPane.inventory = container end
function lootPage:setVisible(visible) self.visible = visible end
function lootPage:getIsVisible() return self.visible end
function lootPage:bringToTop() end
getPlayerLoot = function() return lootPage end

LivingFellows = LivingFellows or {}
LivingFellows.Actor = {
    isCompanion = function(actor) return actor == companion end,
}
LivingFellows.Registry = {
    snapshot = function()
        return { { id = "transfer-companion", actor = companion, recruited = true } }
    end,
}
LivingFellows.GameplayUtil = { inventoryContains = contains }
LivingFellows.InventoryIndex = {
    touch = function(actor) actor.indexTouched = true end,
}

-- Vanilla's transfer receives the player as `character`. It removes a source
-- item but only unequips that player; the companion hand is left dangling.
ISTransferAction = {}
function ISTransferAction:transferItem(character, item, source, destination)
    remove(source, item)
    destination.items[#destination.items + 1] = item
    item.container = destination
    character:removeFromHands(item)
    -- A lit candle or hurricane lantern arrives as a new unlit item, and the
    -- lit original is removed from the destination as well.
    if item.unlit then
        local unlit = item.unlit
        unlit.container = destination
        destination.items[#destination.items + 1] = unlit
        remove(destination, item)
        item.container = nil
        return unlit
    end
    return item
end

local original = ISTransferAction.transferItem
local bridge = LivingFellows.UIBridge
local opened, reason = bridge.openInventory(companion, player)
assert(opened == true, tostring(reason))

local hammer = { container = companionInventory }
function hammer:getContainer() return self.container end
companionInventory.items[1] = hammer
companion.primary, companion.secondary = hammer, hammer
local result = ISTransferAction:transferItem(player, hammer,
    companionInventory, playerInventory)
assert(result == hammer and contains(playerInventory, hammer))
assert(not contains(companionInventory, hammer))
assert(companion.primary == nil and companion.secondary == nil)
assert(companion.modelReset == true and companion.indexTouched == true)

local second = { container = otherInventory }
function second:getContainer() return self.container end
otherInventory.items[1] = second
companion.primary = second
ISTransferAction:transferItem(player, second, otherInventory, playerInventory)
assert(companion.primary == second, "unrelated transfer changed companion")

local function newItem(container)
    local item = { container = container }
    function item:getContainer() return self.container end
    if container then container.items[#container.items + 1] = item end
    return item
end

local function newBag(container, name)
    local item = newItem(container)
    local contents = { items = {}, containingItem = item }
    function contents:getContainingItem() return self.containingItem end
    function item:getItemContainer() return contents end
    function item:getDisplayName() return name end
    return item, contents
end

-- A lit lantern carried as the companion's light leaves no copy behind.
local lantern = newItem(companionInventory)
lantern.unlit = newItem(nil)
companion.secondary = lantern
local unlit = ISTransferAction:transferItem(player, lantern,
    companionInventory, playerInventory)
assert(unlit == lantern.unlit and contains(playerInventory, unlit))
assert(not contains(companionInventory, lantern) and not contains(playerInventory, lantern))
assert(companion.secondary == nil, "companion still holds the lit lantern that was replaced")

-- Another mod wraps the transfer after us. Teardown must not cut it out of the
-- chain, and must not refuse: our wrapper stays in it as a pass-through.
local ours = ISTransferAction.transferItem
local foreignCalls = 0
local foreign = function(self, ...)
    foreignCalls = foreignCalls + 1
    return ours(self, ...)
end
ISTransferAction.transferItem = foreign
local removed, removedReason = bridge.removeTransferHook()
assert(removed == true, tostring(removedReason))
assert(ISTransferAction.transferItem == foreign, "teardown cut the other mod out of the chain")
assert(bridge.transferHookState() == false, "the left-behind wrapper is still active")
local axe = newItem(companionInventory)
companion.primary = axe
ISTransferAction:transferItem(player, axe, companionInventory, playerInventory)
assert(foreignCalls == 1 and contains(playerInventory, axe), "the chain stopped moving items")
assert(companion.primary == axe, "an inert wrapper still changed the companion")

-- Opening the inventory again switches the same wrapper back on, without a
-- second layer.
opened, reason = bridge.openInventory(companion, player)
assert(opened == true, tostring(reason))
assert(ISTransferAction.transferItem == foreign and bridge.transferHookState() == true)
local knife = newItem(companionInventory)
companion.primary = knife
ISTransferAction:transferItem(player, knife, companionInventory, playerInventory)
assert(foreignCalls == 2 and companion.primary == nil,
    "the reactivated wrapper did not release the knife")

local gifts = {}
local spokenTopics = {}
LivingFellows.Dialogue = {
    say = function(actor, topic)
        assert(actor == companion)
        spokenTopics[#spokenTopics + 1] = topic
        return true
    end,
}
LivingFellows.Logistics = {
    noteGift = function(actor, item)
        assert(actor == companion)
        gifts[#gifts + 1] = item
    end,
    itemCategory = function(item)
        return item.getCategory and item:getCategory() == "Weapon"
            and "weapon" or "clothing"
    end,
    equipExactWearable = function(actor, item)
        assert(actor == companion)
        return true, item
    end,
}
LivingFellows.Combat = {
    equipExactWeapon = function(actor, item)
        assert(actor == companion)
        return true, item
    end,
}
local crowbar = newItem(playerInventory)
function crowbar:getCategory() return "Weapon" end
function crowbar:getModData() self.data = self.data or {} return self.data end
ISTransferAction:transferItem(player, crowbar, playerInventory, companionInventory)
assert(gifts[#gifts] == crowbar and crowbar.container == companionInventory,
    "confirmed gift to companion root did not request a loadout review")
assert(spokenTopics[#spokenTopics] == "gift.weapon.thanks"
    and crowbar:getModData().SC_GivenByPlayer == true,
    "verified player weapon gift earns one thank-you and is marked as player-given")
local bag, bagInventory = newBag(companionInventory, "School Bag")
function bag:canBeEquipped() return "Back" end
companion.wornBag = bag
local shoulderPads = newItem(playerInventory)
function shoulderPads:IsClothing() return true end
function shoulderPads:getBodyLocation() return "TorsoExtra" end
ISTransferAction:transferItem(player, shoulderPads, playerInventory, bagInventory)
assert(gifts[#gifts] == shoulderPads and shoulderPads.container == bagInventory,
    "confirmed gift to a nested companion bag did not request a loadout review")
assert(bridge.ownerOfContainer(bagInventory) == companion)
local wearOk, wearItem = bridge.equipOnCompanion(companion, shoulderPads,
    player, "wear")
assert(wearOk == true and wearItem == shoulderPads,
    "explicit Wear did not target the exact nested item")
local weaponOk, weaponItem = bridge.equipOnCompanion(companion, crowbar,
    player, "weapon")
assert(weaponOk == true and weaponItem == crowbar,
    "explicit Equip did not target the exact weapon")
local stranger = newItem(otherInventory)
assert(bridge.equipOnCompanion(companion, stranger, player, "weapon") == false,
    "explicit Equip accepted an item the companion does not own")

getSpecificPlayer = function(index) assert(index == 0) return player end
local vanillaEquip = function() end
local vanillaWear = function() end
local vanillaClothingExtra = function() end
ISInventoryPaneContextMenu = {
    OnPrimaryWeapon = vanillaEquip, onWearItems = vanillaWear,
    onClothingItemExtra = vanillaClothingExtra,
}
local function menuWithVanilla(optionName, callback)
    local menu = { options = {} }
    if optionName then menu.options[1] = { name = optionName, onSelect = callback } end
    function menu:addOption(name, target, onSelect, ...)
        local option = { name = name, target = target, onSelect = onSelect, args = { ... } }
        self.options[#self.options + 1] = option
        return option
    end
    function menu:removeOptionByName(name)
        for index, option in ipairs(self.options) do
            if option.name == name then table.remove(self.options, index) return end
        end
    end
    return menu
end
local weaponMenu = menuWithVanilla("Equip primary", vanillaEquip)
bridge.fillInventoryContextMenu(0, weaponMenu, { crowbar })
assert(#weaponMenu.options == 1 and weaponMenu.options[1].target == crowbar
        and weaponMenu.options[1].name == "Equip on Companion",
    "companion inventory menu kept a player-targeted weapon action")
local armorMenu = menuWithVanilla("Wear", vanillaWear)
bridge.fillInventoryContextMenu(0, armorMenu, { shoulderPads })
assert(#armorMenu.options == 1 and armorMenu.options[1].target == shoulderPads
        and armorMenu.options[1].name == "Wear on Companion",
    "companion inventory menu kept player-targeted Wear or lost nested armor")
local variantMenu = menuWithVanilla("Wear", nil)
variantMenu.options[1].subOption = 1
function variantMenu:getSubMenu(index)
    assert(index == 1)
    return { options = { { name = "Wear up", onSelect = vanillaClothingExtra } } }
end
bridge.fillInventoryContextMenu(0, variantMenu, { shoulderPads })
assert(#variantMenu.options == 1
        and variantMenu.options[1].name == "Wear on Companion",
    "companion inventory menu kept vanilla player-targeted variant Wear submenu")

-- An arrival handover freezes only its exact crew, including nested bags and
-- stale queued drags. Travelling without an arrival lease stays unchanged.
local frozen = true
LivingFellows.HomeTrip = {
    inventoryFrozen = function(actor) return frozen and actor == companion end,
    inventoryContainerFrozen = function(container)
        for _ = 1, 12 do
            if not container then return false end
            if container == companionInventory then return frozen end
            local item = container.getContainingItem and container:getContainingItem()
            container = item and item:getContainer() or nil
        end
        return false
    end,
}
local queuedCalls = 0
local originalQueued = function(self, item)
    queuedCalls = queuedCalls + 1
    return ISTransferAction:transferItem(self.character, item, self.srcContainer, self.destContainer)
end
local function originalQueuedNew(_, character, item, source, destination)
    return { character = character, item = item, srcContainer = source, destContainer = destination }
end
ISInventoryTransferAction = { transferItem = originalQueued, new = originalQueuedNew }
assert(bridge.installTransferHook())
local held = newItem(bagInventory)
local refused = ISTransferAction:transferItem(player, held, bagInventory, playerInventory)
assert(refused == nil and held.container == bagInventory and contains(bagInventory, held)
    and not contains(playerInventory, held), "arrival blocks taking an exact nested crew item before native transfer")
local gift = newItem(playerInventory)
assert(ISTransferAction:transferItem(player, gift, playerInventory, bagInventory) == nil
    and gift.container == playerInventory and contains(playerInventory, gift),
    "arrival blocks giving an item into a frozen nested crew inventory")
ISInventoryTransferAction.transferItem({ character = player, srcContainer = bagInventory,
    destContainer = playerInventory }, held)
assert(queuedCalls == 0 and held.container == bagInventory,
    "stale queued drag is refused before stock post-transfer callbacks")
local unrelated = newItem(otherInventory)
assert(ISTransferAction:transferItem(player, unrelated, otherInventory, playerInventory) == unrelated
    and unrelated.container == playerInventory, "arrival leaves unrelated inventory transfers working")
assert(not bridge.openInventory(companion, player)
    and not bridge.equipOnCompanion(companion, crowbar, player, "weapon"),
    "frozen crew cannot expose mutable inventory or change exact equipment")
local frozenMenu = menuWithVanilla("Wear", vanillaWear)
bridge.fillInventoryContextMenu(0, frozenMenu, { shoulderPads })
assert(frozenMenu.options[1].notAvailable, "arrival disables existing inventory context actions")
frozen = false
assert(ISTransferAction:transferItem(player, held, bagInventory, playerInventory) == held
    and held.container == playerInventory, "aborted handover immediately restores ordinary travel transfers")

-- Someone on an add-on's escort neither takes nor gives items until it ends.
do
    local util = LivingFellows.GameplayUtil
    LivingFellows.GameplayUtil = setmetatable({ idOf = function(value)
        return value == companion and "sc-escorted" or nil
    end }, { __index = util })
    LivingFellows.PeopleEscort = { lockFor = function(id)
        if id == "sc-escorted" then return "UI_SC_Escort_Locked", "the house on Ash Street" end
    end }
    local okay, why, place = bridge.openInventory(companion, player)
    assert(okay == false and why == "UI_SC_Escort_Locked" and place == "the house on Ash Street",
        "an escorted person's inventory stays closed with the lock line")
    okay, why = bridge.equipOnCompanion(companion, crowbar, player, "weapon")
    assert(okay == false and why == "UI_SC_Escort_Locked", "nothing is equipped on an escorted person")
    local escortMenu = menuWithVanilla("Wear", vanillaWear)
    bridge.fillInventoryContextMenu(0, escortMenu, { shoulderPads })
    assert(#escortMenu.options == 1 and escortMenu.options[1].name == "Wear"
        and escortMenu.options[1].onSelect == vanillaWear,
        "an escorted person's item menu keeps only the player's own actions")
    LivingFellows.PeopleEscort, LivingFellows.GameplayUtil = nil, util
end

do
    assert(bridge.restoreInventory() and lootPage.inventoryPane.inventory == otherInventory,
        "ordinary companion inventory restores the original pane before opening bags")
    local begins, ends, token = 0, 0, {}
    LivingFellows.Commands = {
        beginTemporaryStay = function(actor, reason)
            assert(actor == companion and reason == "companion_inventory")
            begins = begins + 1
            return token
        end,
        endTemporaryStay = function(actor, received)
            assert(actor == companion and received == token)
            ends = ends + 1
        end,
    }

    local function openOption(entries)
        local menu = menuWithVanilla()
        bridge.fillInventoryContextMenu(0, menu, entries)
        for _, option in ipairs(menu.options) do
            if string.find(string.lower(option.name), "open bag", 1, true) then return option end
        end
    end
    local function clickBag(option, item)
        assert(option and option.target == item and not option.notAvailable,
            "the inventory context menu adds an enabled Open bag command for the exact item")
        option.onSelect(option.target, unpack(option.args))
    end
    local function borrowedIs(inventory, item)
        local selected, owner, selectedItem = bridge.borrowedInventory(lootPage)
        return selected == inventory and owner == companion and selectedItem == item
            and lootPage.inventoryPane.inventory == inventory and lootPage.visible
    end

    local pouch, pouchInventory = newBag(bagInventory, "Empty Pouch")
    local playerBag = newBag(playerInventory, "Player Bag")
    assert(not openOption({ bag, crowbar }) and not openOption({ { items = { bag, bag, crowbar } } }),
        "Open bag refuses both multiple selections and a stock group with multiple real items")
    assert(not openOption({ playerBag }) and not bridge.openBag(companion, playerBag, player),
        "Open bag rejects a bag owned by someone other than the named companion")

    clickBag(openOption({ { items = { bag, bag } } }), bag)
    assert(borrowedIs(bagInventory, bag) and companion:isEquippedClothing(bag)
            and begins == 1 and ends == 0,
        "the stock single-row group opens the exact worn bag without unequipping it")
    clickBag(openOption({ pouch }), pouch)
    assert(borrowedIs(pouchInventory, pouch) and #pouchInventory.items == 0,
        "an empty bag nested in the worn bag opens normally")
    local parentInventory, parentItem = bridge.borrowedParentInventory(lootPage)
    assert(parentInventory == bagInventory and parentItem == bag,
        "the nested bag presents the exact containing bag as its parent")

    local exact = newItem(playerInventory)
    assert(ISTransferAction:transferItem(player, exact, playerInventory, pouchInventory) == exact
            and contains(pouchInventory, exact) and gifts[#gifts] == exact,
        "a stock drag into the open nested bag uses the exact container and companion owner")
    assert(ISTransferAction:transferItem(player, exact, pouchInventory, playerInventory) == exact
            and contains(playerInventory, exact) and not contains(pouchInventory, exact),
        "a stock drag out of the nested bag removes only that exact item")
    assert(bridge.selectBorrowedInventory(lootPage, bagInventory) and borrowedIs(bagInventory, bag)
            and bridge.selectBorrowedInventory(lootPage, companionInventory)
            and borrowedIs(companionInventory, nil) and begins == 1 and ends == 0,
        "returning through the parent bag to companion inventory preserves the original Stay")

    assert(bridge.openBag(companion, pouch, player) and borrowedIs(pouchInventory, pouch))
    local stale = newItem(pouchInventory)
    local queuedStale = ISInventoryTransferAction:new(player, stale, pouchInventory, playerInventory)
    remove(bagInventory, pouch)
    otherInventory.items[#otherInventory.items + 1] = pouch
    pouch.container = otherInventory
    assert(ISTransferAction:transferItem(player, stale, pouchInventory, playerInventory) == nil
            and contains(pouchInventory, stale) and not contains(playerInventory, stale),
        "a stale view cannot take items after its bag moves to another owner")
    bridge.maintainInventory()
    assert(borrowedIs(companionInventory, nil) and begins == 1 and ends == 0,
        "a moved bag falls back to the nearby companion root without renewing Stay")
    local queuedBefore = queuedCalls
    ISInventoryTransferAction.transferItem(queuedStale, stale)
    assert(queuedCalls == queuedBefore and contains(pouchInventory, stale),
        "a transfer queued before the bag changed owners cannot run after fallback")

    assert(bridge.openBag(companion, bag, player) and borrowedIs(bagInventory, bag))
    local queuedGift = ISInventoryTransferAction:new(player, exact, playerInventory, bagInventory)
    player.distance = 30
    ISInventoryTransferAction.transferItem({ character = player, srcContainer = playerInventory,
        destContainer = bagInventory }, exact)
    assert(queuedCalls == queuedBefore and contains(playerInventory, exact)
            and not contains(bagInventory, exact),
        "an out-of-range bag refuses queued gifts before stock post-transfer callbacks")
    bridge.maintainInventory()
    assert(not bridge.openBag(companion, bag, player) and bridge.borrowedInventory(lootPage) == nil
            and begins == 1 and ends == 1 and lootPage.inventoryPane.inventory == otherInventory,
        "walking out of reach closes the borrowed bag and releases its companion once")
    ISInventoryTransferAction.transferItem(queuedGift, exact)
    assert(queuedCalls == queuedBefore and contains(playerInventory, exact),
        "a queued gift remains refused after the out-of-range pane is restored")
    player.distance = nil

    lootPage.visible = true
    assert(bridge.openBag(companion, bag, player))
    lootPage.visible = false
    bridge.maintainInventory()
    assert(not lootPage.visible and lootPage.inventoryPane.inventory == otherInventory
            and bridge.borrowedInventory(lootPage) == nil and begins == 2 and ends == 2,
        "closing a bag keeps the pane closed and releases the companion")

    lootPage.visible = true
    assert(bridge.openBag(companion, bag, player))
    lootPage.isCollapsed, lootPage.collapseCounter = true, -20
    bridge.maintainInventory()
    assert(lootPage.isCollapsed and lootPage.collapseCounter == -20
            and bridge.borrowedInventory(lootPage) == nil and begins == 3 and ends == 3,
        "collapsing the loot pane retains its collapsed state and releases the companion")
end

-- With the other mod gone, teardown restores the vanilla function.
ISTransferAction.transferItem = ours
removed = bridge.removeTransferHook()
assert(removed == true and ISTransferAction.transferItem == original)
assert(ISInventoryTransferAction.transferItem == originalQueued
        and ISInventoryTransferAction.new == originalQueuedNew,
    "teardown restores the exact queued-transfer callback and constructor")
SC_TEST_REPORT = "Companion inventory transfer: exact Equip/Wear, nested bag opening, transfer custody, and foreign wrapper chain"
