-- SPDX-License-Identifier: MIT
local U, checks = LivingFellows.GameplayUtil, 0
local function check(value, message)
    checks = checks + 1
    assert(value, "container visuals " .. checks .. ": " .. message)
end
local function container(parent)
    local value = { items = {}, parent = parent }
    function value:getItems() return self.items end
    function value:getParent() return self.parent end
    function value:getContainingItem() return self.bag end
    function value:setDrawDirty(dirty) self.drawDirty = dirty end
    function value:contains(item)
        for _, candidate in ipairs(self.items) do if candidate == item then return true end end
        return false
    end
    function value:AddItem(item)
        if self.reject then return nil end
        self.items[#self.items + 1] = item
        item.container = self
        return item
    end
    function value:Remove(item)
        for index, candidate in ipairs(self.items) do
            if candidate == item then table.remove(self.items, index) item.container = nil return end
        end
    end
    if parent then parent.container = value end
    return value
end
local shelf, sourceShelf = { __class = "IsoObject" }, { __class = "IsoObject" }
local actor = { __class = "IsoGameCharacter" }
local carried, destination, source = container(actor), container(shelf), container(sourceShelf)
local exact = { getFullType = function() return "Base.Nails" end }
local updates, observed = {}, {}
ItemPicker = { updateOverlaySprite = function(parent)
    updates[#updates + 1] = parent
    observed[parent] = #parent.container.items
    parent.overlay = #parent.container.items > 0 and "stocked" or nil
end }
ISInventoryPage = {}
carried:AddItem(exact)
check(U.transferItemVerified(carried, destination, exact), "deposit succeeds")
check(shelf.overlay == "stocked" and observed[shelf] == 1,
    "deposit into an initially empty shelf refreshes the vanilla overlay after ownership is verified")
check(#updates == 1 and updates[1] == shelf and carried.drawDirty and destination.drawDirty,
    "both inventory panes are dirty while only the map shelf gets an overlay")
check(ISInventoryPage.renderDirty == true, "native inventory page is refreshed")

updates, ISInventoryPage.renderDirty = {}, false
check(U.transferItemVerified(destination, carried, exact), "withdrawal succeeds")
check(shelf.overlay == nil and observed[shelf] == 0 and #updates == 1,
    "taking the last item clears the shelf overlay")
check(U.transferItemVerified(carried, source, exact), "source shelf is stocked")
updates = {}
check(U.transferItemVerified(source, destination, exact), "shelf-to-shelf transfer succeeds")
check(sourceShelf.overlay == nil and shelf.overlay == "stocked" and #updates == 2,
    "both world containers reflect the final transfer")

-- A rejected destination must show the rolled-back owner, without duplicating cargo.
source.reject = true
updates = {}
local moved, reason = U.transferItemVerified(destination, source, exact)
check(not moved and reason == "destination_add_failed_rolled_back", "failed add rolls back")
check(shelf.overlay == "stocked" and sourceShelf.overlay == nil
    and destination:contains(exact) and not source:contains(exact),
    "rollback refresh observes exact restored ownership")
check(#updates == 2, "a rollback repaints both shelves it touched")
source.reject = nil

updates = {}
check(U.transferItemVerified(carried, destination, exact), "already-completed receipt remains idempotent")
check(#destination.items == 1 and shelf.overlay == "stocked", "receipt replay never duplicates the item")
ItemPicker.updateOverlaySprite = function() error("injected visual callback failure") end
check(U.transferItemVerified(destination, carried, exact) and carried:contains(exact),
    "visual callback failure cannot undo or repeat a completed transfer")

local bag = container(shelf)
bag.bag = {}
updates = {}
ItemPicker.updateOverlaySprite = function(parent) updates[#updates + 1] = parent end
check(U.transferItemVerified(carried, bag, exact), "bag transfer succeeds")
check(#updates == 0 and bag.drawDirty, "nested bags do not repaint the containing world shelf")
ISInventoryPage = setmetatable({}, { __newindex = function() error("injected inventory UI failure") end })
check(U.transferItemVerified(bag, carried, exact) and carried:contains(exact),
    "inventory UI failure cannot turn a verified transfer into a failed receipt")
ISInventoryPage = {}
local eaten = { getFullType = function() return "Base.Apple" end }
local pantry = { __class = "IsoObject" }
local pantryContainer = container(pantry)
pantryContainer:AddItem(eaten)
updates = {}
ItemPicker.updateOverlaySprite = function(parent) updates[#updates + 1] = parent end
check(U.consumeItem(pantryContainer, eaten) == true and updates[1] == pantry
    and ISInventoryPage.renderDirty == true,
    "removing the last thing from a shelf repaints that shelf")
local lastPill = { getFullType = function() return "Base.Pills" end }
function lastPill:Use()
    pantryContainer:Remove(self)
    return true
end
pantryContainer:AddItem(lastPill)
updates = {}
check(U.consumeItem(pantryContainer, lastPill) == true and updates[1] == pantry,
    "using up the last item on a shelf repaints that shelf")

-- Needs and build paths move items with raw Remove/AddItem, not the verified
-- transfer, and they empty shelves all the same.
local Actions = LivingFellows.NativeActions
local larder = { __class = "IsoObject" }
local larderShelf, pack = container(larder), container({ __class = "IsoGameCharacter" })
local snack = { getFullType = function() return "Base.Crisps" end }
function snack:getContainer() return self.container end
larderShelf:AddItem(snack)
local packActor = { getInventory = function() return pack end }
updates = {}
local moved, origin = Actions._moveItemToRootForTests(packActor, snack)
check(moved == true and origin == larderShelf and #updates == 1 and updates[1] == larder,
    "taking a needs item off a shelf repaints the shelf")
updates = {}
check(Actions._restoreNeedsItemForTests(packActor, { item = snack, originalContainer = larderShelf }) == true
    and snack.container == larderShelf and #updates == 1 and updates[1] == larder,
    "putting an unused needs item back repaints the shelf")
do
    local previousBase, previousQueue = ISBaseTimedAction, ISTimedActionQueue
    local queue = { queue = {} }
    function queue:removeFromQueue(action)
        for index, queued in ipairs(self.queue) do
            if queued == action then table.remove(self.queue, index) return end
        end
    end
    local calls = {}
    ISBaseTimedAction = {}
    function ISBaseTimedAction:derive()
        return setmetatable({}, { __index = self })
    end
    function ISBaseTimedAction:new(character)
        return setmetatable({ character = character, action = {} }, { __index = self })
    end
    function ISBaseTimedAction:isStarted() return self.started == true end
    function ISBaseTimedAction:setActionAnim(name) calls[#calls + 1] = name end
    function ISBaseTimedAction:setAnimVariable() end
    function ISBaseTimedAction:setOverrideHandModels() end
    function ISBaseTimedAction:forceStop() self.forcedStop = true end
    function ISBaseTimedAction:perform() queue.current, queue.queue = nil, {} end
    function ISBaseTimedAction:stop() queue.current, queue.queue = nil, {} end
    ISTimedActionQueue = {
        getTimedActionQueue = function() return queue end,
        add = function(action) queue.current, queue.queue[1] = action, action end,
    }

    local shelfSquare = { x = 11, y = 20, z = 0 }
    sourceShelf.square = shelfSquare
    local heading = math.atan2(0.25, 0.75)
    local searcher = { x = 10.75, y = 20.25, z = 0, renderedAngle = heading + math.pi }
    function searcher:isCompanionActionStartPending(action)
        return queue.current and queue.current.action == action and not queue.current.started
    end
    function searcher:isMoving() return false end
    function searcher:setIsAiming() end
    function searcher:getAnimAngleRadians() return self.renderedAngle end
    function searcher:faceLocationF(x, y)
        self.lookX, self.lookY = x, y
        calls[#calls + 1] = "face"
        return true
    end

    local function queueLoot(from, floorItem)
        local accepted, why = Actions.dispatch(searcher, "walk",
            { action = "loot_container", container = from, worldItem = floorItem,
                floorSort = floorItem ~= nil }, { directNative = true })
        check(accepted, "the real shared loot visual queues: " .. tostring(why))
        return queue.current
    end

    local visual = queueLoot(source)
    check(visual:waitToStart() == true and Actions.visualStatus(searcher, "loot_container") == "active",
        "a backward rendered model waits under the same timed-action ownership")
    check(searcher.lookX == 11.5 and searcher.lookY == 20.5 and #calls == 1,
        "turn targets the exact shelf tile center before starting Loot")
    check(visual:waitToStart() == true and calls[#calls] == "face",
        "the logical turn request alone does not start the animation")
    searcher.renderedAngle = heading
    check(visual:waitToStart() == false, "the rendered body now faces the shelf")
    visual.started = true
    visual:start()
    check(calls[#calls - 1] == "face" and calls[#calls] == "Loot",
        "the verified bearing is reapplied before the animation begins")
    searcher.lookX, searcher.lookY = 0, 0
    visual:update()
    check(searcher.lookX == 11.5 and searcher.lookY == 20.5,
        "the queued loot pose continues to own the exact container bearing")
    visual:perform()
    local completed = Actions.visualCompleted(searcher, visual, "loot_container")
    check(completed, "turning leaves normal verified completion ownership intact")
    Actions.clearVisual(searcher)

    calls = {}
    searcher.renderedAngle = heading + math.pi
    visual = queueLoot(source)
    for _ = 1, 100 do
        assert(visual:waitToStart() == true)
        if visual.forcedStop then break end
    end
    check(visual.forcedStop and calls[#calls] == "face",
        "an obstructed turn is bounded and cannot begin Loot facing away")
    visual:stop()
    Actions.clearVisual(searcher)

    calls = {}
    visual = queueLoot(container(searcher))
    check(visual:waitToStart() == false, "a carried container has no world-facing wait")
    visual:start()
    check(#calls == 1 and calls[1] == "Loot", "ordinary carried animation keeps its prior lifecycle")
    visual:perform()
    Actions.clearVisual(searcher)
    local floorItem = { square = shelfSquare }
    searcher.renderedAngle = heading + math.pi
    visual = queueLoot(nil, floorItem)
    check(visual:waitToStart() == true and searcher.lookX == 11.5 and searcher.lookY == 20.5,
        "adjacent floor work turns toward the world item tile before Loot starts")
    searcher.renderedAngle = heading
    check(visual:waitToStart() == false, "a facing floor worker can start Loot")
    searcher.x, searcher.y = 11.5, 20.5
    check(visual:waitToStart() == false, "centered floor pickup has no impossible bearing to wait for")
    searcher.x, searcher.y = 10.75, 20.25
    visual:perform()
    Actions.clearVisual(searcher)

    local stack = {}
    function stack:size() return #self end
    function stack:contains(action)
        for _, entry in ipairs(self) do if entry == action then return true end end
        return false
    end
    function stack:removeElement(action)
        for index, entry in ipairs(self) do
            if entry == action then table.remove(self, index) return true end
        end
        return false
    end
    function searcher:getCharacterActions() return stack end
    function searcher:resetModelNextFrame() self.modelReset = true end
    local function nativeLoot()
        local current = queueLoot(nil, floorItem)
        current.started = true
        function current.action:stopTimedActionAnim() self.poseStopped = true end
        stack[#stack + 1] = current.action
        searcher.modelReset = false
        return current
    end

    visual = nativeLoot()
    queue.current, queue.queue = nil, {}
    check(Actions.clearVisual(searcher) == true and visual.forcedStop and visual.action.poseStopped,
        "clearing a native-only loot visual tears down its exact action and pose")
    check(#stack == 0 and searcher.modelReset and Actions.visualStatus(searcher) == "none"
        and not Actions.visualCompleted(searcher, visual, "loot_container"),
        "a cancelled loot pose releases movement without fabricating completion")

    visual = nativeLoot()
    local foreign = { action = {} }
    stack[2], queue.queue[2] = foreign.action, foreign
    check(Actions.cancelVisualOwned(searcher, visual) == true
        and #stack == 1 and stack[1] == foreign.action and queue.queue[1] == foreign,
        "cancelling an exact loot token preserves unrelated Lua and native actions")
    check(not visual.action.poseStopped and not searcher.modelReset,
        "mixed native action state keeps the other action's pose")
    stack[1], queue.queue[1] = nil, nil

    -- A recovery stop clears the native queue before a Base Work transfer
    -- polls. The old exact visual cannot authorize a transfer or own a retry.
    do
        local sc = LivingFellows
        local oldBase, oldSenses, oldAccess, oldMove = sc.BaseLife, sc.Senses, U.directInteractionAccess, U.move
        local row = { category = "tools", id = "marked-shelf" }
        local workerPack = container(searcher)
        local withdrawable = true
        function searcher:getInventory() return workerPack end
        sc.BaseLife = {
            storage = function(id) return id == row.id and row or nil end,
            withdrawable = function(storage) return storage == row and withdrawable end,
            storageReserve = function() return 0 end,
            storageAcceptsDeposit = function(storage, bin) return storage == row and bin == source end,
            resolveObject = function(storage) return storage == row and sourceShelf or nil end,
            resolveContainer = function(storage) return storage == row and source or nil end,
        }
        U.directInteractionAccess = function() return true end
        U.move = function(subject, mode, intent)
            return Actions.dispatch(subject, mode, intent, { directNative = true })
        end

        local function begin(operation)
            local item = { getFullType = function() return "Base.Nails" end }
            function item:getContainer() return self.container end
            local take = operation == "withdrawFromStorage"
            local origin, destination = take and source or workerPack, take and workerPack or source
            origin:AddItem(item)
            local state = { jobId = "camp-job" }
            local function poll()
                return sc.BaseWork[operation](searcher, state, row, source, item)
            end
            local started, reason = poll()
            check(started and reason == "base_storage_looting" and state.visualAt,
                operation .. " starts with an exact native visual: " .. tostring(reason))
            return poll, item, origin, destination
        end

        local function interrupt()
            local child = assert(queue.current)
            child.started, stack[1] = true, child.action
            child:stop()
            stack[1] = nil
            check(Actions.visualStatus(searcher, "loot_container") == "stopped"
                and Actions.activityStatus(searcher) == "none"
                and not Actions.visualCompleted(searcher, child, "loot_container"),
                "recovery retires the stopped visual without a completion receipt")
            return child
        end

        local function retry(poll)
            local waiting, reason = poll()
            check(waiting and reason == "base_storage_animation_retry" and queue.current == nil,
                "interrupted transfer holds its exact receipt through a neutral pulse: " .. tostring(reason))
            waiting, reason = poll()
            check(waiting and reason == "base_storage_looting" and queue.current,
                "the next safe pulse queues one replacement visual: " .. tostring(reason))
            return queue.current
        end

        for _, operation in ipairs({ "depositToStorage", "withdrawFromStorage" }) do
            local poll, item, origin, destination = begin(operation)
            local interrupted = interrupt()
            local replacement = retry(poll)
            check(replacement ~= interrupted and origin:contains(item) and not destination:contains(item),
                operation .. " still has its item at the exact origin during the retry")
            replacement:perform()
            -- Retiring a completed visual record does not invalidate its exact token.
            Actions.clearVisual(searcher)
            local moved, reason = poll()
            local expected = operation == "depositToStorage" and "base_supply_returned" or "base_supply_taken"
            check(moved and reason == expected and destination:contains(item) and not origin:contains(item),
                operation .. " commits using only the completed replacement token: " .. tostring(reason))
            check(#destination:getItems() == 1, "the replacement moves one physical item")
            destination:Remove(item)
        end

        local poll, item, origin = begin("depositToStorage")
        interrupt()
        retry(poll)
        interrupt()
        local moved, reason = poll()
        check(not moved and reason == "base_storage_animation_none" and queue.current == nil
            and origin:contains(item), "a second interruption cannot loop or fabricate a completion")
        origin:Remove(item)

        poll, item, origin = begin("depositToStorage")
        interrupt()
        local foreign = queueLoot(source)
        moved, reason = poll()
        check(not moved and reason == "base_storage_animation_replaced"
            and Actions.visualToken(searcher, "loot_container") == foreign and origin:contains(item),
            "a foreign loot pose is preserved and cannot prove this transfer")
        Actions.cancelVisualOwned(searcher, foreign)
        origin:Remove(item)

        poll, item, origin = begin("withdrawFromStorage")
        interrupt()
        moved, reason = poll()
        check(moved and reason == "base_storage_animation_retry", "withdrawal records the interrupted retry")
        withdrawable = false
        moved, reason = poll()
        check(not moved and reason == "base_storage_withdrawals_disabled"
            and queue.current == nil and origin:contains(item), "a disabled withdrawal never queues a retry")
        withdrawable = true
        origin:Remove(item)

        poll, item, origin = begin("depositToStorage")
        interrupt()
        sc.Senses = { cached = function() return { immediateCount = 1 } end }
        moved, reason = poll()
        check(not moved and queue.current == nil and origin:contains(item),
            "an immediate threat still prevents retrying an interrupted storage pose")
        origin:Remove(item)

        sc.BaseLife, sc.Senses, U.directInteractionAccess, U.move = oldBase, oldSenses, oldAccess, oldMove
    end
    local savedTimestamp = getTimestampMs
    local timestamp = 10000
    getTimestampMs = function() return timestamp end
    visual = nativeLoot()
    timestamp = timestamp + (LivingFellows.Config.get("actionAnimationTimeoutMs") or 12000) + 1
    check(Actions.visualStatus(searcher, "loot_container") == "stopped"
        and #stack == 0 and visual.action.poseStopped,
        "an overdue loot action releases its exact native pose")
    getTimestampMs = savedTimestamp

    local add = ISTimedActionQueue.add
    ISTimedActionQueue.add = function(action)
        stack[1] = action.action
        error("injected enqueue failure after native action was received")
    end
    local accepted = Actions.dispatch(searcher, "walk",
        { action = "loot_container", worldItem = floorItem, floorSort = true },
        { directNative = true })
    check(accepted == false and #stack == 0 and Actions.visualStatus(searcher) == "none",
        "a partially failed enqueue cannot leave an untracked native loot action")
    ISTimedActionQueue.add = add
    ISBaseTimedAction, ISTimedActionQueue = previousBase, previousQueue
end
SC_TEST_REPORT = "CONTAINER_VISUALS_PASS checks=" .. checks
