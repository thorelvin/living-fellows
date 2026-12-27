-- SPDX-License-Identifier: MIT

local checks = 0
local function check(value, message)
    checks = checks + 1
    assert(value, "check " .. tostring(checks) .. " failed: " .. tostring(message))
end

local SC = LivingFellows
local originalSelect = ISInventoryPage.selectContainer
local originalSetNew = ISInventoryPage.setNewContainer

SC.Runtime.start()
-- The same mod id can be installed twice at once -- a local build and a
-- Workshop staging copy -- and a playtest log that does not name the build it
-- came from cannot be read against the right source.
do
    local banner
    for _, entry in ipairs(SC.Diagnostics.reports) do
        if entry.subsystem == "runtime" and entry.message == "started" then banner = entry end
    end
    check(banner ~= nil and type(banner.detail) == "string"
            and string.find(banner.detail,
                "release=" .. tostring(SC.Identity.release), 1, true) ~= nil
            and string.find(banner.detail,
                "protocol=" .. tostring(SC.Identity.bridgeProtocol), 1, true) ~= nil
            and string.find(banner.detail, "schema-" .. tostring(SC.Identity.saveSchema),
                1, true) ~= nil,
        "a started runtime does not say which build it is: "
            .. tostring(banner and banner.detail))
end
local disposalsAfterFirstStart = SC.Actor.disposeCalls
local generationAfterFirstStart = SC.State.generation
SC.Runtime.start()
check(SC.Actor.disposeCalls == disposalsAfterFirstStart
        and SC.Persistence.restoreCalls == 1
        and SC.State.generation == generationAfterFirstStart
        and SC.FactionContracts.removeCalls == 0
        and SC.FactionContracts.resetCalls == 0,
    "repeated same-world start preserves actors and performs no second initialization")
check(SC.Runtime.reset(true) == true,
    "explicit world boundary resets an idempotently started runtime")
SC_TEST_CLOCK = 32001
isClient = function() return true end
SC.Runtime.start()
isClient = function() return false end
local ownSelect = ISInventoryPage.selectContainer
local ownSetNew = ISInventoryPage.setNewContainer
local state = SC.Runtime.containerHookState()
check(state.selectInstalled and state.setNewInstalled,
    "runtime owns both inventory-page wrappers after start")
local fixturePlayer = getPlayer()
check(fixturePlayer.haloNotes == 2
    and string.find(fixturePlayer.haloMessages[1], "TRANSLATED PROVIDER NOTICE", 1, true) ~= nil
    and fixturePlayer.haloMessages[2] == "TRANSLATED MULTIPLAYER NOTICE",
    "provider and multiplayer failures emit translated rate-limited in-game notices")

local page = { onCharacter = false, inventoryPane = {} }
local container = {}
check(ownSelect(page, { inventory = container }) == "selected" and SC.Encounter.opened == 1,
    "select wrapper preserves the original result and emits the narrow signal")
check(ownSetNew(page, container) == "changed" and SC.Encounter.opened == 2,
    "set-new wrapper preserves the original result and emits the narrow signal")

local newerSelect = function(self, button)
    self.newerWrapperCalled = true
    return ownSelect(self, button)
end
ISInventoryPage.selectContainer = newerSelect
local disposalsBeforeReset = SC.Actor.disposeCalls
local blockedReset, blockedReason = SC.Runtime.reset(true)
state = SC.Runtime.containerHookState()
check(blockedReset == false
        and string.find(tostring(blockedReason), "wrapper chain changed", 1, true) ~= nil
        and SC.Actor.disposeCalls == disposalsBeforeReset,
    "foreign wrapper ownership blocks teardown before native or Lua state changes")
check(ISInventoryPage.selectContainer == newerSelect and state.selectDeferred,
    "reset never clobbers a wrapper installed later by another mod")
check(ISInventoryPage.setNewContainer == ownSetNew and state.setNewInstalled,
    "teardown preflight leaves every owned wrapper installed on chain conflict")

ISInventoryPage.selectContainer = ownSelect
disposalsBeforeReset = SC.Actor.disposeCalls
SC.Runtime.reset(true)
state = SC.Runtime.containerHookState()
check(SC.Actor.disposeCalls == disposalsBeforeReset + 1,
    "cleanup retry disposes native actors after wrapper ownership is restored")
check(ISInventoryPage.selectContainer == originalSelect and not state.selectInstalled
    and not state.selectDeferred,
    "deferred removal completes after the newer owner releases the method chain")

SC.Runtime.start()
local generationBeforeFailure = SC.State.generation
local registryResetsBeforeFailure = SC.Registry.resetCalls
local actorResetsBeforeFailure = SC.Actor.resetCalls
local persistenceResetsBeforeFailure = SC.Persistence.resetCalls
SC.Actor.disposeResult = false
local failedReset, failedReason = SC.Runtime.reset(true)
check(failedReset == false
    and string.find(tostring(failedReason), "injected native cleanup failure", 1, true) ~= nil,
    "unverified native teardown fails the reset transaction")
check(SC.State.generation == generationBeforeFailure
    and SC.Registry.resetCalls == registryResetsBeforeFailure
    and SC.Actor.resetCalls == actorResetsBeforeFailure
    and SC.Persistence.resetCalls == persistenceResetsBeforeFailure,
    "failed native teardown preserves registry, actor, persistence, and generation state")
check(SC.State.active == false
    and string.find(tostring(SC.State.disabledReason), "native companion teardown", 1, true) ~= nil,
    "failed native teardown disables runtime with an actionable reason")
SC.Actor.disposeResult = true
local storyWindowClosed = 0
SC.ScenarioUI = { reset = function() storyWindowClosed = storyWindowClosed + 1 end }
local priorQuests, questResets = SC.Quests, 0
SC.Quests = { reset = function() questResets = questResets + 1 end }
check(SC.Runtime.reset(true) == true
    and SC.Registry.resetCalls == registryResetsBeforeFailure + 1
    and SC.Actor.resetCalls == actorResetsBeforeFailure + 1,
    "verified cleanup retry allows the reset transaction to commit")
check(storyWindowClosed == 1, "leaving a world takes the story window along")
SC.ScenarioUI = nil
check(questResets == 1, "the runtime clears the notebook at the world boundary")
SC.Quests = priorQuests

-- Vararg/return safety (review 1.3): the wrappers must forward every argument and
-- preserve every return value, so a Build update or another mod that adds
-- parameters or returns multiple values is never silently corrupted.
ISInventoryPage.selectContainer = function(self, a, b, c)
    self.echoArgs = { a, b, c }
    return "r1", "r2", nil, 4
end
SC.Runtime.start()
local varargWrapper = ISInventoryPage.selectContainer
local echoPage = { onCharacter = true, inventoryPane = {} }
local r1, r2, r3, r4 = varargWrapper(echoPage, "A", "B", "C")
check(echoPage.echoArgs ~= nil and echoPage.echoArgs[1] == "A"
        and echoPage.echoArgs[2] == "B" and echoPage.echoArgs[3] == "C",
    "wrapper forwards every extra argument to the original method")
check(r1 == "r1" and r2 == "r2" and r3 == nil and r4 == 4,
    "wrapper preserves every return value, including a nil among trailing values")
SC.Runtime.reset(true)
ISInventoryPage.selectContainer = originalSelect

-- A companion's inventory has to survive the loot pane rebuilding its own
-- container list. That rebuild happens every time the player turns or steps
-- onto a new square, and it only lists containers it can find in the world --
-- so the companion was absent every time, `found` came out false, and the
-- pane fell back to backpacks[1], the floor. Opening a companion's inventory
-- and moving the mouse closed it; dragging an item over it, which turns the
-- player, dropped the item on the ground.
;(function()
    SC.Runtime.start()
    check(SC_RUNTIME_FIXTURE.refreshCount() == 1,
        "a started runtime owns exactly one inventory-refresh handler")

    local companionInventory = { items = {} }
    local otherInventory = { items = {} }
    local companion = {}
    function companion:getDescriptor()
        return { getForename = function() return "Sam" end,
                 getSurname = function() return "Vance" end }
    end
    local borrowedFor = nil
    local savedBridge = SC.UIBridge
    local savedGetTexture = getTexture
    local backpackIcon = {}
    getTexture = function(key)
        check(key == "Item_Backpack_Black", "companion uses the stock backpack icon")
        return backpackIcon
    end
    SC.UIBridge = {
        borrowedInventory = function(page)
            if borrowedFor ~= nil and page ~= borrowedFor then return nil end
            return companionInventory, companion
        end,
        -- SCUIBridge is not loaded in this harness; what matters here is that
        -- whatever it names the container is what the button is called.
        borrowedInventoryLabel = function(actor)
            return actor == companion and "Sam Vance" or "wrong actor"
        end,
    }

    local function lootPage()
        local page = { onCharacter = false, backpacks = { { inventory = otherInventory } } }
        function page:addContainerButton(inventory, texture, name, tooltip)
            local button = { inventory = inventory, texture = texture,
                name = name, tooltip = tooltip }
            self.backpacks[#self.backpacks + 1] = button
            return button
        end
        return page
    end

    local page = lootPage()
    SC_RUNTIME_FIXTURE.fireRefresh(page, "buttonsAdded")
    check(#page.backpacks == 2 and page.backpacks[2].inventory == companionInventory
            and page.backpacks[2].name == "Sam Vance"
            and page.backpacks[2].texture == backpackIcon,
        "the companion whose inventory is open is put back into the rebuilt container list")

    local rebuilding = lootPage()
    rebuilding.inventoryPane = { inventory = companionInventory }
    function rebuilding:setNewContainer(inventory)
        self.inventoryPane.inventory = inventory
        self.inventory = inventory
    end
    SC_RUNTIME_FIXTURE.fireRefresh(rebuilding, "begin")
    SC_RUNTIME_FIXTURE.fireRefresh(rebuilding, "buttonsAdded")
    rebuilding.inventoryPane.inventory = otherInventory -- vanilla's one-to-two fallback
    SC_RUNTIME_FIXTURE.fireRefresh(rebuilding, "end")
    check(rebuilding.inventoryPane.inventory == companionInventory,
        "a refresh keeps the open companion selected when vanilla falls back to Ground")

    rebuilding.inventoryPane.inventory = otherInventory -- deliberate player selection
    SC_RUNTIME_FIXTURE.fireRefresh(rebuilding, "begin")
    SC_RUNTIME_FIXTURE.fireRefresh(rebuilding, "end")
    check(rebuilding.inventoryPane.inventory == otherInventory,
        "a deliberate selection of another container is not overridden")

    -- Only in the phase that runs before the selection is resolved, and never
    -- twice for one rebuild.
    SC_RUNTIME_FIXTURE.fireRefresh(page, "buttonsAdded")
    check(#page.backpacks == 2, "a container already in the list is not added again")
    local earlyPage = lootPage()
    SC_RUNTIME_FIXTURE.fireRefresh(earlyPage, "begin")
    SC_RUNTIME_FIXTURE.fireRefresh(earlyPage, "end")
    check(#earlyPage.backpacks == 1,
        "the companion is added in the phase the selection is resolved from, and no other")

    -- The player's own inventory page is not a loot pane and is left alone.
    local characterPage = lootPage()
    characterPage.onCharacter = true
    SC_RUNTIME_FIXTURE.fireRefresh(characterPage, "buttonsAdded")
    check(#characterPage.backpacks == 1, "the player's own inventory page is untouched")

    -- Nothing borrowed, nothing added.
    SC.UIBridge = { borrowedInventory = function() return nil end }
    local idlePage = lootPage()
    SC_RUNTIME_FIXTURE.fireRefresh(idlePage, "buttonsAdded")
    check(#idlePage.backpacks == 1,
        "a loot pane nobody borrowed keeps exactly the containers vanilla found")

    local withinOneTile = true
    SC.UIBridge = {
        borrowedInventory = function() return nil end,
        nearbyInventories = function(primary)
            check(primary == getPlayer(), "nearby inventory uses the main player")
            return withinOneTile and {
                { container = companionInventory, actor = companion },
            } or {}
        end,
        borrowedInventoryLabel = function() return "Sam Vance" end,
    }
    local automatic = lootPage()
    automatic.inventoryPane = { inventory = otherInventory }
    function automatic:setNewContainer(inventory)
        self.inventoryPane.inventory = inventory
    end
    SC_RUNTIME_FIXTURE.fireRefresh(automatic, "begin")
    SC_RUNTIME_FIXTURE.fireRefresh(automatic, "buttonsAdded")
    check(#automatic.backpacks == 2
            and automatic.backpacks[2].inventory == companionInventory
            and automatic.backpacks[2].name == "Sam Vance",
        "an adjacent companion appears as a named backpack in the loot pane")
    automatic.inventoryPane.inventory = companionInventory
    SC_RUNTIME_FIXTURE.fireRefresh(automatic, "end")
    SC_RUNTIME_FIXTURE.fireRefresh(automatic, "begin")
    automatic.backpacks = { { inventory = otherInventory } }
    SC_RUNTIME_FIXTURE.fireRefresh(automatic, "buttonsAdded")
    automatic.inventoryPane.inventory = otherInventory
    SC_RUNTIME_FIXTURE.fireRefresh(automatic, "end")
    check(automatic.inventoryPane.inventory == companionInventory,
        "an automatic companion selection survives vanilla's list rebuild")
    withinOneTile = false
    SC_RUNTIME_FIXTURE.fireRefresh(automatic, "begin")
    automatic.backpacks = { { inventory = otherInventory } }
    SC_RUNTIME_FIXTURE.fireRefresh(automatic, "buttonsAdded")
    automatic.inventoryPane.inventory = otherInventory
    SC_RUNTIME_FIXTURE.fireRefresh(automatic, "end")
    check(#automatic.backpacks == 1
            and automatic.inventoryPane.inventory == otherInventory,
        "the icon and selected container go away when the companion leaves")

    -- A handler that throws would break the player's whole inventory window.
    SC.UIBridge = { borrowedInventory = function() error("injected bridge failure") end }
    local brokenPage = lootPage()
    SC_RUNTIME_FIXTURE.fireRefresh(brokenPage, "buttonsAdded")
    check(#brokenPage.backpacks == 1,
        "a failing companion-container hook does not escape into the inventory window")

    -- Exercise the real bridge through the event order used by refreshBackpacks.
    SC.UIBridge = savedBridge
    local bridge = SC.UIBridge
    local nearbyInventories = bridge.nearbyInventories
    local registrySnapshot = SC.Registry.snapshot
    local getLoot = getPlayerLoot
    local savedTransferAction = ISTransferAction
    local savedDrawers = SC.TerminalDrawers
    local savedHome = SC.HomeTrip
    local primary = getPlayer()
    local function squareAt(x)
        return { getX = function() return x end, getY = function() return 10 end,
            getZ = function() return 0 end }
    end
    local playerSquare, nextToPlayer, farFromPlayer = squareAt(10), squareAt(11), squareAt(14)
    primary.getPlayerNum = function() return 0 end
    primary.getSquare = function() return playerSquare end
    companion.getSquare = function() return withinOneTile and nextToPlayer or farFromPlayer end
    companion.getInventory = function() return companionInventory end
    SC.Registry.snapshot = function()
        return { { actor = companion, id = "nearby-companion", recruited = true } }
    end
    ISTransferAction = { transferItem = function() return "vanilla transfer" end }
    withinOneTile = true
    local scans, rebuilds, drawerPhases = 0, 0, {}
    bridge.nearbyInventories = function(player)
        scans = scans + 1
        return nearbyInventories(player)
    end
    SC.TerminalDrawers = {
        refresh = function(_, phase) drawerPhases[#drawerPhases + 1] = phase end,
        locked = function(inventory) return inventory == otherInventory end,
    }
    local nativePage = lootPage()
    nativePage.player = 0
    nativePage.inventoryPane = { inventory = companionInventory }
    nativePage.setNewContainer = ISInventoryPage.setNewContainer
    nativePage.getIsVisible = function(self) return not self.hidden end
    getPlayerLoot = function() return nativePage end
    function nativePage:refreshBackpacks()
        rebuilds = rebuilds + 1
        self.backpacks = {}
        SC_RUNTIME_FIXTURE.fireRefresh(self, "begin")
        SC_RUNTIME_FIXTURE.fireRefresh(self, "beforeFloor")
        self:addContainerButton(otherInventory)
        SC_RUNTIME_FIXTURE.fireRefresh(self, "buttonsAdded")
        self.inventoryPane.inventory = otherInventory
        if self.failBeforeEnd then error("native rebuild failure") end
        SC_RUNTIME_FIXTURE.fireRefresh(self, "end")
    end

    nativePage:refreshBackpacks()
    check(scans == 1 and nativePage.inventoryPane.inventory == companionInventory,
        "an ordered native rebuild scans once and retains the selected companion")
    check(table.concat(drawerPhases, ",") == "begin,beforeFloor,buttonsAdded,end",
        "every native refresh phase still goes to the terminal drawers")
    nativePage:setNewContainer(otherInventory)
    check(nativePage.inventoryPane.inventory == companionInventory,
        "native container selection still refuses locked terminal drawers")
    check(select(1, bridge.transferHookState()) == true,
        "showing a nearby inventory still installs the native transfer hook")
    SC.HomeTrip = { inventoryContainerFrozen = function(inventory)
        return inventory == companionInventory
    end }
    local blocked = ISTransferAction.transferItem({}, primary, {}, otherInventory, companionInventory)
    local allowed = ISTransferAction.transferItem({}, primary, {}, otherInventory, {})
    check(blocked == nil and allowed == "vanilla transfer",
        "native transfer still checks handover ownership when the item moves")
    SC.HomeTrip = savedHome

    bridge.refreshNearbyInventory(primary)
    check(scans == 2 and rebuilds == 2 and #nativePage.backpacks == 2,
        "a poll-triggered rebuild reuses the scan that detected the change")
    bridge.refreshNearbyInventory(primary)
    check(scans == 3 and rebuilds == 2,
        "a steady poll still checks distance without rebuilding the pane")
    nativePage.hidden = true
    bridge.refreshNearbyInventory(primary)
    check(scans == 3 and rebuilds == 2, "a hidden pane does no nearby scan")
    nativePage.hidden = false

    nativePage.failBeforeEnd = true
    bridge.invalidateNearbyInventoryLabels()
    local rebuilt = pcall(bridge.refreshNearbyInventory, primary)
    check(not rebuilt and scans == 4 and rebuilds == 3,
        "a throwing native poll rebuild keeps its error and scans once")
    SC_RUNTIME_FIXTURE.fireRefresh(nativePage, "end")
    check(nativePage.inventoryPane.inventory == otherInventory,
        "an end callback after a failed rebuild cannot restore a stale selection")
    nativePage.failBeforeEnd = false
    bridge.refreshNearbyInventory(primary)
    check(scans == 5 and rebuilds == 4, "an unchanged poll retries a failed rebuild")

    withinOneTile = false
    nativePage.backpacks = { { inventory = otherInventory } }
    SC_RUNTIME_FIXTURE.fireRefresh(nativePage, "buttonsAdded")
    check(scans == 6 and #nativePage.backpacks == 1,
        "out-of-order buttonsAdded scans current proximity outside the poll")
    nativePage:refreshBackpacks()
    check(scans == 7 and #nativePage.backpacks == 1,
        "a later direct rebuild still uses current proximity")
    bridge.refreshNearbyInventory(primary)
    check(scans == 8 and rebuilds == 6 and #nativePage.backpacks == 1,
        "the stationary player loses the inventory button when the companion leaves")

    local secondary = lootPage()
    secondary.player = 1
    SC_RUNTIME_FIXTURE.fireRefresh(secondary, "begin")
    SC_RUNTIME_FIXTURE.fireRefresh(secondary, "buttonsAdded")
    SC_RUNTIME_FIXTURE.fireRefresh(secondary, "end")
    check(scans == 8 and #secondary.backpacks == 1,
        "a second player's loot page never scans for the primary player")

    -- Browse an exact nested bag through the same native refresh and select hooks.
    local savedIsCompanion, savedCommands = SC.Actor.isCompanion, SC.Commands
    SC.Actor.isCompanion = function(actor) return actor == companion end
    SC.TerminalDrawers = savedDrawers
    primary.DistTo = function() return 4 end -- In reach, outside automatic loot-button range.
    nativePage.setVisible = function(self, visible) self.hidden = not visible end
    local stayBegins, stayEnds = 0, 0
    SC.Commands = {
        beginTemporaryStay = function() stayBegins = stayBegins + 1 return {} end,
        endTemporaryStay = function() stayEnds = stayEnds + 1 end,
    }
    local function contains(container, item)
        for _, value in ipairs(container.items) do
            if value == item then return true end
        end
        return false
    end
    companionInventory.contains = contains
    local function bag(name, source)
        local icon = {}
        local inventory = { items = {}, contains = contains }
        local item = {
            getContainer = function() return source end,
            getInventory = function() return inventory end,
            getName = function() return name end,
            getTex = function() return icon end,
        }
        inventory.getContainingItem = function() return item end
        source.items[#source.items + 1] = item
        return item, inventory, icon
    end
    local _, outerInventory, outerIcon = bag("Hiking Bag", companionInventory)
    local innerBag, innerInventory, innerIcon = bag("Lunch Bag", outerInventory)
    local addNativeButton = nativePage.addContainerButton
    local stockClick = ISInventoryPage.selectContainer
    function nativePage:addContainerButton(...)
        local button = addNativeButton(self, ...)
        button.onclick = stockClick
        return button
    end
    check(bridge.openBag(companion, innerBag, primary) == true
            and nativePage.inventoryPane.inventory == innerInventory and #nativePage.backpacks == 4,
        "an exact nested bag survives the vanilla Ground fallback and keeps its root outside the auto radius")
    local rootButton, parentButton, bagButton = nativePage.backpacks[2], nativePage.backpacks[3], nativePage.backpacks[4]
    check(rootButton.inventory == companionInventory and rootButton.texture == backpackIcon
            and parentButton.inventory == outerInventory and parentButton.name == "Hiking Bag"
            and parentButton.texture == outerIcon and bagButton.inventory == innerInventory
            and bagButton.name == "Lunch Bag" and bagButton.texture == innerIcon,
        "bag navigation shows the companion and the exact named bag textures")
    check(rootButton.onclick == nil and parentButton.onclick == nil and bagButton.onclick == nil
            and nativePage.backpacks[1].onclick == stockClick,
        "only bag navigation suppresses the preliminary mouse callback before the stock final selection")
    ISInventoryPage.selectContainer(nativePage, parentButton)
    check(nativePage.inventoryPane.inventory == outerInventory and stayBegins == 1 and stayEnds == 0,
        "the native parent button switches containers without renewing the stay")
    local pooledRoot = nativePage.backpacks[2]
    ISInventoryPage.selectContainer(nativePage, pooledRoot)
    check(nativePage.inventoryPane.inventory == companionInventory and stayBegins == 1 and stayEnds == 0,
        "the native root button returns to the same companion inventory and stay")
    pooledRoot.onclick = stockClick -- Vanilla resets the callback on recycled buttons.
    check(ISInventoryPage.selectContainer(nativePage, pooledRoot) == "selected",
        "the marker is cleared when the same root button is recycled for ordinary selection")
    check(bridge.restoreInventory() == true and nativePage.inventoryPane.inventory == otherInventory
            and stayEnds == 1,
        "closing bag navigation restores the original world pane and ends its one stay")
    primary.DistTo, SC.Actor.isCompanion, SC.Commands = nil, savedIsCompanion, savedCommands

    bridge.removeTransferHook()
    bridge.nearbyInventories = nearbyInventories
    SC.Registry.snapshot = registrySnapshot
    getPlayerLoot = getLoot
    ISTransferAction = savedTransferAction
    SC.TerminalDrawers = savedDrawers
    primary.getPlayerNum, primary.getSquare = nil, nil
    getTexture = savedGetTexture
    SC.Runtime.reset(true)
    check(SC_RUNTIME_FIXTURE.refreshCount() == 0,
        "resetting the runtime gives the inventory-refresh event back")
end)()

SC_TEST_REPORT = "RUNTIME_HOOK_KAHLUA_PASS checks=" .. tostring(checks)
print(SC_TEST_REPORT)
