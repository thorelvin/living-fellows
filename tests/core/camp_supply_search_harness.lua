-- SPDX-License-Identifier: MIT
-- "Missing" stops a camp job, so it has to mean the item is really not in marked
-- storage. A held container, a far shelf or a very full crate must not read as it.
local SC = LivingFellows
local U, E, checks = SC.GameplayUtil, SC.Encounter, 0
local function check(value, message)
    checks = checks + 1
    assert(value, "camp supply search " .. checks .. ": " .. message)
end

local squares = {}
local function square(x, y)
    local key = x .. ":" .. y
    if not squares[key] then
        local value = { x = x, y = y, z = 0, objects = {}, moving = {} }
        function value:getX() return self.x end
        function value:getY() return self.y end
        function value:getZ() return self.z end
        function value:getObjects() return self.objects end
        function value:getMovingObjects() return self.moving end
        squares[key] = value
    end
    return squares[key]
end
getCell = function()
    return { getGridSquare = function(_, x, y) return square(x, y) end }
end

local function makeItem(kind)
    return { kind = kind, getFullType = function() return kind end }
end

local function shelf(x, y, contents)
    local tile = square(x, y)
    local object = { square = tile }
    function object:getSquare() return self.square end
    function object:getX() return self.square.x end
    function object:getY() return self.square.y end
    function object:getZ() return self.square.z end
    local container = { items = contents, parent = object }
    function container:getItems() return self.items end
    function container:getParent() return self.parent end
    function object:getContainer() return container end
    tile.objects[#tile.objects + 1] = object
    return container, { x = x, y = y, z = 0, id = "storage:" .. x .. ":" .. y,
        category = "tools", container = container }
end

local rows, outside, storageReads = {}, false, 0
SC.BaseLife = {
    isInside = function() return not outside end,
    storageRows = function()
        storageReads = storageReads + 1
        return rows
    end,
    resolveContainer = function(storage) return storage.container end,
    availableCount = function(storage, kind)
        if storage.category == "memorial" or storage.withdrawals == false then return 0 end
        local count = 0
        for _, item in ipairs(storage.container:getItems()) do
            if item.kind == kind then count = count + 1 end
        end
        return count - (storage.reserve or 0)
    end,
}
SC.Navigation = { requestAny = function() return true, "moving" end }
U.directInteractionAccess = function(_, owner)
    return false, { U.squareOf(owner) }, nil
end

local function worker(x, y)
    local value = { square = square(x, y), x = x, y = y, z = 0 }
    function value:getX() return self.x end
    function value:getY() return self.y end
    function value:getZ() return self.z end
    function value:getSquare() return self.square end
    return value
end
local function isHammer(item) return item.kind == "Base.Hammer" end
local quiet = { snapshot = { immediateCount = 0, pressure = 0 } }
local function take(actor) return E.takePlayerSupply(actor, "build_hammer", isHammer, quiet) end

local window = worker(0, 0)
check(take(window) == "missing", "an empty camp really has no hammer")

-- Far past the six tiles the ring always reads. One look must find it, every time.
local _, far = shelf(21, 13, { makeItem("Base.Hammer") })
rows = { far }
for phase = 1, 8 do
    local seeker = worker(0, 0)
    check(take(seeker) == "in_progress",
        "a hammer on a marked shelf far from the window is found on the first look, attempt " .. phase)
    E.cancelPlayerSupply(seeker)
end

-- Another worker holding the only hammer's shelf is a wait, not a shortage.
local first, second = worker(0, 0), worker(1, 0)
check(take(first) == "in_progress", "the first worker claims the shelf")
local status, reason = take(second)
check(status == "in_progress" and reason == "camp_supply_reserved",
    "a second worker waits for a shelf in use instead of reporting the hammer missing: " .. tostring(status))
E.cancelPlayerSupply(first)
check(take(second) == "in_progress", "the shelf is free once the first worker lets go")
E.cancelPlayerSupply(second)

-- A lost marker leaves job stock uncertain. Needs can finish a pass over
-- currently readable stock, but still wait for a known matching reservation.
do
    local ghost = { x = 5, y = 5, z = 0, id = "storage:gone", category = "fresh_food" }
    local _, pantry = shelf(4, 0, { makeItem("Base.Beans") })
    pantry.category = "food"
    local eater, job = worker(0, 0), worker(0, 0)
    local fresh = function(item) return item.kind == "Base.Apple" end
    local needs = { snapshot = quiet.snapshot, skipUnresolvedMarkedStorage = true }
    rows = { ghost, pantry }
    local failures = {}
    if E.takePlayerSupply(eater, "needs_food_1", fresh, needs) ~= "missing" then
        failures[#failures+1] = "fresh search with a lost marker must finish"
    end
    if take(job) ~= "in_progress" then
        failures[#failures+1] = "an unloaded shelf must keep a camp job waiting"
    end
    rows = { ghost, far }
    take(first)
    if E.takePlayerSupply(eater, "needs_food_1", isHammer, needs) ~= "in_progress" then
        failures[#failures+1] = "needs must still wait for a held matching shelf"
    end
    E.cancelPlayerSupply(first)
    E.cancelPlayerSupply(eater)
    check(#failures == 0, table.concat(failures, "; "))
end

-- A free shelf beats waiting for a held one.
local _, spare = shelf(3, 0, { makeItem("Base.Hammer") })
rows = { far, spare }
check(take(first) == "in_progress", "the first worker takes the nearest shelf")
local spareStatus = take(second)
check(spareStatus == "in_progress", "the second worker goes to the other shelf: " .. tostring(spareStatus))
E.cancelPlayerSupply(first)
E.cancelPlayerSupply(second)

-- A crate too big to read at once is not proof until all of it has been read.
local filler = {}
for index = 1, 300 do filler[index] = makeItem("Base.Nails") end
local _, crate = shelf(2, 2, filler)
rows = { crate }
local reader = worker(0, 0)
local firstLook = take(reader)
check(firstLook == "in_progress", "the first slice of a full crate proves nothing yet: " .. tostring(firstLook))
for slice=2,4 do
    check(take(reader)=="in_progress","an unfinished bounded crate slice is still pending: "..slice)
end
check(take(reader) == "missing", "once the whole crate has been read the hammer really is missing")
filler[#filler + 1] = makeItem("Base.Hammer")
for slice=1,4 do take(reader) end
local foundStatus,_,foundPhase=take(reader)
check(foundStatus == "in_progress" and foundPhase~="searching",
    "a hammer at the bottom of a full crate is found on the next slice")
E.cancelPlayerSupply(reader)

do
    local contents = {}
    for index = 1, 300 do contents[index] = makeItem("Base.Nails") end
    local hammer = makeItem("Base.Hammer")
    local reads = 0
    function contents:size() return 300 end
    function contents:get(index)
        reads = reads + 1
        if index == 299 then error("unreadable item slot") end
        return self[index + 1]
    end
    local _, marked = shelf(2, 3, contents)
    local _, nextShelf = shelf(3, 3, { hammer })
    local seeker = worker(0, 0)
    rows = { marked, nextShelf }
    local result, _, phase
    for _ = 1, 5 do
        local before = reads
        result, _, phase = E.takePlayerSupply(seeker, "build_hammer", isHammer, {
            snapshot = quiet.snapshot, locateOnly = true, completeSearch = true,
        })
        check(reads - before <= 64, "an unreadable slot counts against the per-pulse item budget")
        if result == "located" then break end
    end
    check(result == "located" and phase == hammer,
        "an unreadable final slot in a 300-slot marked crate does not hide the next shelf")
end

-- The transfer cases keep the real verified transfer and removal checks. Only
-- travel, animation and the storage records stand in for the game world.
U.directInteractionAccess = function(actor, owner)
    return actor.atSupply == true, { U.squareOf(owner) }, nil
end
SC.Actor = {
    setMovement = function(actor, _, intent)
        assert(intent.action == "loot_container" and intent.item and intent.container)
        actor.visual = not actor.synchronous and "active" or nil
        return true
    end,
}
SC.NativeActions = {
    visualStatus = function(actor) return actor.visual end,
    clearVisual = function(actor)
        actor.visual, actor.clears = nil, (actor.clears or 0) + 1
        return true
    end,
    cancelVisual = function(actor)
        actor.visual, actor.cancels = nil, (actor.cancels or 0) + 1
        return true
    end,
}

local fixtureX = 50
local function transaction(synchronous, completeSearch)
    fixtureX = fixtureX + 1
    local hammer, nails = makeItem("Base.Hammer"), makeItem("Base.Nails")
    local source, storage = shelf(fixtureX, 50, { hammer, nails })
    local actor, successor = worker(fixtureX - 1, 50), worker(fixtureX - 2, 50)
    local kept = makeItem("Base.Screwdriver")
    local fixture = {
        source = source, storage = storage, hammer = hammer, nails = nails,
        actor = actor, successor = successor, kept = kept, debits = 0, receipts = 0, nativeChecks = 0,
    }
    actor.synchronous = synchronous
    actor.inventory = { items = { kept } }
    function actor:getInventory() return self.inventory end
    function source:isRemoveItemAllowed(item)
        check(item == hammer, "native removal checked the original item")
        fixture.nativeChecks = fixture.nativeChecks + 1
        return not fixture.nativeRefusal
    end
    function source:Remove(item)
        fixture.debits = fixture.debits + 1
        for index, present in ipairs(self.items) do
            if present == item then table.remove(self.items, index) return end
        end
    end
    rows, outside = { storage }, false
    return fixture, {
        snapshot = quiet.snapshot,
        completeSearch = completeSearch,
        beforeTransfer = function(item, from, to)
            fixture.receipts = fixture.receipts + 1
            check(fixture.nativeChecks == 1 and fixture.debits == 0,
                "the receipt runs after native removal permission and before debit")
            check(item == hammer and from == source and to == actor.inventory
                and U.inventoryContains(source, hammer) and not U.inventoryContains(to, hammer),
                "the receipt sees the exact item still in the source")
            return not fixture.receiptRefusal
        end,
    }
end

local function transferSupply(fixture, options)
    return E.takePlayerSupply(fixture.actor, "build_hammer", isHammer, options)
end

local function beginWalk(fixture, options)
    local state, why = transferSupply(fixture, options)
    check(state == "in_progress" and why == "moving", "a worker has a held supply while walking")
    local otherState, otherReason = take(fixture.successor)
    check(otherState == "in_progress" and otherReason == "camp_supply_reserved",
        "another worker cannot claim the source before the first worker settles")
end

local function beginVisual(fixture, options)
    fixture.actor.atSupply = true
    local state, why = transferSupply(fixture, options)
    check(state == "in_progress" and why == "camp_supply_looting" and fixture.actor.visual == "active",
        "the exact supply still belongs to the source during the search animation")
end

local function sourceUnchanged(fixture, expectedNativeChecks, expectedReceipts)
    local items, destination = fixture.source.items, fixture.actor.inventory.items
    check(#items == 2 and items[1] == fixture.hammer and items[2] == fixture.nails
        and #destination == 1 and destination[1] == fixture.kept,
        "the exact source and destination inventories remain intact")
    check(fixture.debits == 0 and fixture.nativeChecks == expectedNativeChecks
        and fixture.receipts == expectedReceipts, "a refusal never reaches later transfer work or debits")
    check(fixture.actor.visual == nil, "the exact search visual is released")
end

local function claimAgain(fixture)
    fixture.storage.category = "tools"
    fixture.storage.withdrawals, fixture.storage.reserve = nil, nil
    rows = { fixture.storage }
    local state, why = take(fixture.successor)
    check(state == "in_progress" and why == "moving", "a different worker can reclaim the released source")
    E.cancelPlayerSupply(fixture.successor)
end

local function successfulTransfer(fixture, options)
    local status, why, item = transferSupply(fixture, options)
    check(status == "taken" and why == "camp_supply_taken" and item == fixture.hammer,
        "an allowed transfer gives the worker the exact hammer")
    check(#fixture.source.items == 1 and fixture.source.items[1] == fixture.nails
        and #fixture.actor.inventory.items == 2 and fixture.actor.inventory.items[1] == fixture.kept
        and fixture.actor.inventory.items[2] == fixture.hammer, "only the original hammer moves")
    check(transferSupply(fixture, options) == "missing" and fixture.debits == 1 and fixture.receipts == 1,
        "a second call cannot debit or record the same transfer twice")
end

local allowed, allowedOptions = transaction()
beginWalk(allowed, allowedOptions)
beginVisual(allowed, allowedOptions)
allowed.actor.visual = "completed"
successfulTransfer(allowed, allowedOptions)
check(allowed.actor.clears == 1, "the completed animation is cleared once")

local revocations = {
    { "withdrawals off", function(storage) storage.withdrawals = false end },
    { "memorial", function(storage) storage.category = "memorial" end },
    { "unmarked", function() rows = {} end },
    { "reserve raised", function(storage) storage.reserve = 1 end },
}
local failedRevocations = {}
for _, revocation in ipairs(revocations) do
    local name, revoke = revocation[1], revocation[2]
    for _, moment in ipairs({ "walking", "visual" }) do
        local fixture, options = transaction()
        beginWalk(fixture, options)
        if moment == "visual" then beginVisual(fixture, options) end
        revoke(fixture.storage)
        local before = storageReads
        local state = transferSupply(fixture, options)
        check(state == "in_progress" and storageReads == before,
            name .. " during " .. moment .. " does not rescan on an unfinished step")
        if moment == "walking" then beginVisual(fixture, options) end
        fixture.actor.visual = "completed"
        local result, reason = transferSupply(fixture, options)
        if result ~= "error" or reason ~= "camp_supply_access_changed" then
            failedRevocations[#failedRevocations + 1] = name .. " during " .. moment .. " returned " .. tostring(result)
        else
            sourceUnchanged(fixture, 0, 0)
            check(fixture.actor.clears == 1 and not fixture.actor.cancels, "the completed visual was cleared once")
            claimAgain(fixture)
        end
    end
end
check(#failedRevocations == 0, table.concat(failedRevocations, ", "))

local sync, syncOptions = transaction(true)
beginWalk(sync, syncOptions)
sync.storage.withdrawals, sync.actor.atSupply = false, true
local syncResult, syncReason = transferSupply(sync, syncOptions)
check(syncResult == "error" and syncReason == "camp_supply_access_changed", "synchronous transfer rechecks the held source")
sourceUnchanged(sync, 0, 0)
claimAgain(sync)

local outsideSource, outsideOptions = transaction(true)
outside, rows = true, {}
check(E.markPlayerOpened(outsideSource.source), "the player has opened the outside source")
outsideSource.actor.atSupply = true
successfulTransfer(outsideSource, outsideOptions)

local reserved, reservedOptions = transaction(false, true)
beginWalk(reserved, reservedOptions)
beginVisual(reserved, reservedOptions)
reserved.storage.withdrawals = false
local reservedState, reservedReason = transferSupply(reserved, reservedOptions)
check(reservedState == "error" and reservedReason == "camp_supply_access_changed",
    "complete search keeps its early permission check")
sourceUnchanged(reserved, 0, 0)
check(reserved.actor.cancels == 1 and not reserved.actor.clears,
    "early complete-search denial cancels its still-active visual")
claimAgain(reserved)

for _, refusal in ipairs({ "native", "receipt" }) do
    local fixture, options = transaction(true)
    beginWalk(fixture, options)
    fixture.actor.atSupply = true
    fixture.nativeRefusal, fixture.receiptRefusal = refusal == "native", refusal == "receipt"
    local state, reason = transferSupply(fixture, options)
    local expected = refusal == "native" and "source_item_rejected" or "camp_supply_receipt_rejected"
    check(state == "error" and reason == expected, refusal .. " refusal keeps its original reason")
    sourceUnchanged(fixture, 1, refusal == "native" and 0 or 1)
    claimAgain(fixture)
end

SC_TEST_REPORT = "CAMP_SUPPLY_SEARCH_PASS checks=" .. checks
