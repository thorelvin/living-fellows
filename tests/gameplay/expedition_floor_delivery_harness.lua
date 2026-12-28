-- SPDX-License-Identifier: MIT
local SC, T = LivingFellows, INTEGRATION_TEST
local I, U, Floor = SC.ExpeditionIntegration, SC.GameplayUtil, SC.FloorSort
local Navigation = assert(SC.Navigation)
local beginPathSearch, resumePathSearch, interactionTargets = Navigation.beginPathSearch,
    Navigation.resumePathSearch, Navigation.interactionTargets
local cancelNavigation = Navigation.cancel
local base, squares, fronts, serial, drops, refuseDrop, checkDropOrder
serial = 0
local function square(x, y)
    local value = { x = x, y = y, z = 0, worldItems = {} }
    function value:getWorldObjects() return self.worldItems end
    squares[x .. ":" .. y] = value
    return value
end

local function openPatch(x, y)
    for dy = -1, 1 do
        for dx = -1, 1 do
            if not squares[(x + dx) .. ":" .. (y + dy)] then square(x + dx, y + dy) end
        end
    end
    return squares[x .. ":" .. y]
end

local function zone(id, kind, where)
    local value = { id = id, kind = kind, x1 = where.x, y1 = where.y,
        x2 = where.x, y2 = where.y, z = where.z }
    base.zones[#base.zones + 1] = value
    return value
end

local function findZone(id)
    for _, row in ipairs(base.zones) do if row.id == id then return row end end
end

local function remove(list, value)
    for index, member in ipairs(list) do
        if member == value then table.remove(list, index) return true end
    end
    return false
end

local function addWorld(where, item)
    local wrapper = { item = item, square = where }
    function wrapper:getItem() return self.item end
    function wrapper:getSquare() return self.square end
    where.worldItems[#where.worldItems + 1] = wrapper
    item.world, item.container = wrapper, nil
    return wrapper
end

local function item(id, category, fullType)
    local value = T.item(id, category, fullType)
    serial = serial + 1
    value.nativeId, value.data = serial, {}
    function value:getID() return self.nativeId end
    function value:getModData() return self.data end
    function value:getWorldItem() return self.world end
    function value:isFavorite() return self.favorite == true end
    return value
end

U.config = SC.Config.get
U.containerContainsIdentity = U.inventoryContains
U.gridSquare = function(x, y) return squares[x .. ":" .. y] end
U.squareOf = function(value) return U.gridSquare(U.position(value)) end
U.squareKey = function(value) return value.x .. ":" .. value.y .. ":" .. value.z end
U.squareObjects = function() end
U.isSquareFree = function(value) return not value.blocked end
U.squareOccupyingObject = function(value) return value.furniture end
U.edgeBlocked = function(first, second) return first.walls and first.walls[second] == true end
U.directInteractionAccess = function(_, value) return not value.unreachable, {} end
U.sameSquare = function() return true end
U.distanceSq = function(a, b) return b and ((a.x - b.x)^2 + (a.y - b.y)^2) or math.huge end
U.worldItemPresent = function(where, world)
    for _, wrapper in ipairs(where.worldItems) do if wrapper == world then return true end end
    return false
end
U.dropItem = function(source, where, value)
    if refuseDrop == "false-positive" then return true, {} end
    if refuseDrop then return false, "drop_world_add_failed" end
    if checkDropOrder then checkDropOrder(source) end
    assert(remove(source.items, value), "native drop requires the exact source")
    drops[#drops + 1] = value
    return true, addWorld(where, value)
end
U.takeWorldItemVerified = function(wrapper, destination, value)
    assert(wrapper.item == value and remove(wrapper.square.worldItems, wrapper), "pickup must have an exact world owner")
    destination.items[#destination.items + 1] = value
    value.container, value.world = destination, nil
    return true
end
U.stop = function() return true end
U.move = function(actor, _, intent)
    assert(intent.action == "loot_container", "floor transfer uses the timed loot action")
    actor.visual = "active"
    return true
end
SC.NativeActions = {
    visualStatus = function(actor) return actor.visual end,
    clearVisual = function(actor) actor.visual = nil end,
}
SC.Navigation = {
    interactionTargets = function(_, object) return fronts[object] or {} end,
    selectInteraction = function(_, _, _, choices)
        for _, choice in ipairs(choices) do
            if not choice.object.unreachable then return choice, "selected" end
        end
        return nil, "unreachable"
    end,
    doorThresholdSquare = function(tile) return tile.threshold == true end,
}
SC.Topology = { localSignature = function(_, tile) return tile.geometry or "open" end }
SC.PersonalItems = {
    personalRecord = function(value) return value.personal end,
    isProtected = function(value) return value.personal or value.loaned end,
}
local Camp = SC.BaseLife
Camp.isInside = function() return true end
Camp.withinWorkReach = function() return false end
SC.BaseLife.resolveObject = function(row) return row.object end
SC.BaseLife.resolveContainer = function(row) return row.container end
SC.BaseLife.job = function() end
local depositRows = SC.BaseLife.depositStorageRows
SC.BaseWork.floorDestinations = function(actor, value, tripCategory)
    for _, category in ipairs(tripCategory and { tripCategory, "general" } or { value.category }) do
        for _, shelf in ipairs(depositRows(category)) do
            if SC.WorkTransport.hasRoom(shelf.container, actor, value) then
                return { { destination = shelf, container = shelf.container } }, category
            end
        end
    end
    return {}, value.category, "floor_storage_full"
end

local function shelf(id, category, capacity, where)
    local row = T.storage(id, category, {}, capacity)
    row.object = where
    where.furniture = row
    fronts[where] = { U.gridSquare(11, 10) }
    return row
end

local function overflowFront(x, y)
    local tile = openPatch(x, y)
    local row = shelf("overflow-front:" .. x .. ":" .. y, "food", 0, U.gridSquare(x + 1, y))
    fronts[row.object] = { tile }
    return tile, row
end

local function overflowZones()
    local result = {}
    for _, row in ipairs(base.zones) do
        if row.lootOverflow then result[#result + 1] = row end
    end
    return result
end

local function floorSlots(limit)
    local priorTransfer, priorContainer = ISTransferAction, ItemContainer
    ISTransferAction = { floorHasRoomFor = function(_, where) return #where.worldItems < limit end }
    ItemContainer = { new = function() return {} end }
    return function() ISTransferAction, ItemContainer = priorTransfer, priorContainer end
end

local function setup(aItems, bItems)
    I.reset()
    T.now, T.storages, T.actors = T.now + 60000, {}, {}
    squares, fronts, drops = {}, {}, {}
    refuseDrop, checkDropOrder = false, nil
    local nearShelf = openPatch(11, 10)
    local food = shelf("food", "food", 20, U.gridSquare(12, 10))
    local construction = shelf("construction", "construction", 20, U.gridSquare(11, 11))
    Camp.reset()
    local created
    created, base = Camp.create(U.gridSquare(10, 10), "Fixture Camp")
    assert(created)
    base.storages = T.storages
    local a = T.actor("a", "Alice", aItems)
    local b = T.actor("b", "Bob", bItems or {})
    a.x, a.y, b.x, b.y = 10, 10, 10, 10
    return a, b, food, construction, nearShelf
end

local function trip(a, b)
    local roster, receipts = {}, {}
    for _, actor in ipairs({ a, b }) do
        roster[#roster + 1] = { id = actor.id, name = actor.name, actor = actor }
        for _, value in ipairs(U.inventoryItemsDeep(actor.inventory)) do
            if not value.nested then
                receipts[#receipts + 1] = { id = value.id, itemType = value.fullType, memberId = actor.id }
            end
        end
    end
    return I.create({ radioSession = "trip:floor", homeBaseId = base.id, roster = roster,
        scout = { kind = "search", search = { request = { quantity = 1,
            fillPacks = true, category = "food" }, acquisitions = receipts } } })
end

local function tick(record, actor)
    if actor.visual == "active" then actor.visual = "completed" end
    if I.wants(record, actor) then return I.update(record, actor) end
end

local function unload(record, a, b)
    for _ = 1, 120 do
        T.now = T.now + 250
        tick(record, a)
        if b then tick(record, b) end
        if I.summary(record).complete then break end
    end
    return I.summary(record)
end

local function sort(actor, floor, steps)
    local job = { id = "sort:" .. floor.id, type = "sort_floor", target = { zoneId = floor.id } }
    local state = {}
    for _ = 1, steps do
        T.now = T.now + 500
        if actor.visual == "active" then actor.visual = "completed" end
        Floor.update(actor, state, job)
    end
end

local cases = {}
local function twenty(marked)
    local packs = { {}, {} }
    local types = { { "tools", "Base.Hammer" }, { "clothing", "Base.Goggles" },
        { "crafting", "Base.Rope" }, { "crafting", "Base.SteelWool" } }
    for n = 1, 20 do
        local stock = types[(n - 1) % #types + 1]
        if n > 13 then stock = n % 2 == 0 and { "food", "Base.TinnedBeans" }
            or { "construction", "Base.NailsBox" } end
        local pack = packs[n % 2 + 1]
        pack[#pack + 1] = item("haul-" .. n, stock[1], stock[2])
    end
    local a, b, food, construction, overflow = setup(packs[1], packs[2])
    checkDropOrder = function(source)
        for _, remaining in ipairs(U.inventoryItemsDeep(source)) do
            assert(remaining.category ~= "food" and remaining.category ~= "construction",
                "a carrier must shelve matching cargo before dropping the remainder")
        end
    end
    local bag = item("Alice-pack", "container", "Base.Bag_Schoolbag")
    bag.nested = a.inventory
    bag.nested.getContainingItem = function() return bag end
    a.inventory = T.container({ bag })
    local where = marked and square(10, 11) or overflow
    if marked then zone("zone:marked", "sorting_floor", where) end
    local record = trip(a, b)
    local counts = unload(record, a, b)
    assert(counts.complete and counts.stored == 7 and counts.dropped == 13 and counts.carried == 0,
        "the 20 receipts must end with 7 shelved and 13 on the chosen floor")
    assert(#U.inventoryItemsDeep(a.inventory) == 1 and #b.inventory.items == 0,
        "only the original pack remains")
    assert(#where.worldItems == 13 and #food.container.items + #construction.container.items == 7,
        "all 20 exact objects have one physical destination")
    assert((SC.BaseLife.lootOverflowFloor() ~= nil) == not marked, "marked floor must outrank camp overflow")
    for _, row in ipairs(counts.items) do
        if row.released then
            assert(row.destination and row.destination.x == where.x and row.destination.y == where.y,
                "terminal receipt records the actual floor")
        end
    end
    assert(I.settle(record) and #drops == 13, "each drop ends once")
end
cases["overflow"] = function() twenty(false) end
cases["marked"] = function() twenty(true) end
cases["rubbish"] = function()
    local good, bad = item("tool", "tools"), item("tin-lid", "general", "Base.TinLid")
    local a, b = setup({ good, bad })
    local sorting, trash = square(10, 11), square(10, 12)
    zone("zone:sort", "sorting_floor", sorting)
    zone("zone:trash", "trash_pile", trash)
    assert(unload(trip(a, b), a).dropped == 2 and good.world.square == sorting and bad.world.square == trash,
        "only real rubbish goes to the trash pile")
end
cases["full"] = function()
    local stock = item("tool", "tools")
    local a, b = setup({ stock })
    local full = shelf("tools", "tools", 0, U.gridSquare(12, 10))
    local other = shelf("tools-2", "tools", 1, U.gridSquare(12, 10))
    local second = item("second", "tools")
    a.inventory.items[2], second.container = second, a.inventory
    local record = trip(a, b)
    assert(unload(record, a).dropped == 1 and second.world and stock.container == other.container,
        "try the second shelf before dropping either tool")
    local floor = SC.BaseLife.lootOverflowFloor()
    sort(a, floor, 4)
    assert(second.world and #a.inventory.items == 0, "sorter leaves the tool down while no shelf fits")
    full.container.capacity = 1
    T.now = T.now + 31000
    sort(a, floor, 6)
    assert(second.container == full.container and not second.world and #drops == 1,
        "a shelf with new room takes the exact item without an unloading loop")
end
cases["reload"] = function()
    local stock = item("rope", "crafting", "Base.Rope")
    local a, b = setup({ stock })
    local record = trip(a, b)
    assert(unload(record, a).dropped == 1, "drop before saving")
    local saved = I.copy(record)
    local where, zoneId = stock.world.square, saved.items[1].destination.zoneId
    local restored = item(stock.id, stock.category, stock.fullType)
    for key, value in pairs(stock.data) do restored.data[key] = value end
    local restoredSquare = square(where.x, where.y)
    addWorld(restoredSquare, restored)
    I.reset()
    assert(I.valid(saved) and I.summary(saved).dropped == 1 and I.settle(saved) and not I.wants(saved, a),
        "restored receipt stays terminal at its saved floor coordinates")
    local general = shelf("general", "general", 1, U.gridSquare(12, 10))
    sort(a, findZone(zoneId), 6)
    assert(restored.container == general.container and #restoredSquare.worldItems == 0
        and #a.inventory.items == 0, "restored floor stock follows its trip storage policy")
end
-- Save at the native boundary, before the caller can close the receipt.
local function interruptedDrop(issue, home)
    local stock = item("rope", "crafting", "Base.Rope")
    local a, b = setup({ stock })
    local oldDrop, oldSize, oldGet, oldHome = U.dropItem, U.listSize, U.listGet, SC.HomeTrip
    U.listSize, U.listGet = SC.NativeList.size, SC.NativeList.get
    local record
    if home then
        SC.HomeTrip = { validCamp = function(camp) return camp and camp.id == base.id end,
            campUnchanged = function(camp) return camp.id == base.id end,
            copyCamp = function(camp) return camp end }
        record = assert(I.create({ radioSession = "trip:home", homeBaseId = base.id, restockBaseDuty = true,
            roster = { { id = a.id, name = a.name, actor = a } },
            scout = { kind = "home", home = { camp = { id = base.id },
                cargo = { { id = stock.id, itemType = stock.fullType,
                    memberId = a.id, nativeId = stock.nativeId } } } } }))
        record.members[1].cleanupDone, record.members[1].dutyDone = true, true
    else
        record = trip(a, b)
    end
    local saved, fields
    U.dropItem = function(...)
        local ok, wrapper = oldDrop(...)
        saved, fields = assert(I.copy(record)), {}
        for k, v in pairs(stock.data) do fields[k] = v end
        return ok, wrapper
    end
    assert(unload(record, a).dropped == 1 and #drops == 1)
    U.dropItem = oldDrop
    local row = saved.items[1]
    local point = assert(row.destination)
    assert(not row.released and not row.stored and #a.inventory.items == 0,
        "the saved transfer is between native placement and receipt settlement")
    I.reset()
    local tile = square(point.x, point.y)
    local restored = item(stock.id, stock.category, stock.fullType)
    restored.nativeId, restored.data = stock.nativeId, fields
    local wrapper = addWorld(tile, restored)
    local read, getId, list = wrapper.getItem, restored.getID, tile.getWorldObjects
    local registry, owner = SC.Registry.byId, restored.getContainer
    local key = point.x .. ":" .. point.y
    if issue == "unloaded" then squares[key] = nil
    elseif issue == "unreadable-owner" then restored.getContainer = nil
    elseif issue == "dormant" then
        SC.Registry.byId = function(id)
            if id == a.id then return { runtime = {} } end
            return registry(id)
        end
    elseif issue == "unreadable-wrapper" then wrapper.getItem = function() return nil end
    elseif issue == "unreadable-list" then
        tile.getWorldObjects = function() return { size = function() return nil end } end
    elseif issue == "unreadable-id" then restored.getID = function() return nil end
    elseif issue == "different-id" then
        restored.nativeId = stock.nativeId + 1
        I.settle(saved)
        assert(I.summary(saved).dropped == 0, "a different native ID cannot satisfy a Send Home receipt")
    end
    if issue ~= "different-id" then
        I.refresh(saved)
        assert(not I.settle(saved) and not row.released and row.destination == point,
            issue .. " cannot prove a journalled floor item is missing")
        squares[key] = tile
        SC.Registry.byId, restored.getContainer = registry, owner
        wrapper.getItem, restored.getID, tile.getWorldObjects = read, getId, list
        saved = assert(I.copy(saved))
        I.reset()
        assert(I.settle(saved) and I.settle(saved) and I.summary(saved).dropped == 1
            and saved.items[1].destination.zoneId == point.zoneId
            and #drops == 1 and #tile.worldItems == 1 and restored.world == wrapper
            and #a.inventory.items == 0, issue .. " recovers the exact drop once after another reload")
    end
    U.listSize, U.listGet, SC.HomeTrip = oldSize, oldGet, oldHome
end

cases["interrupted-unloaded"] = function() interruptedDrop("unloaded") end
cases["interrupted-owner"] = function() interruptedDrop("unreadable-owner") end
cases["interrupted-dormant"] = function() interruptedDrop("dormant") end
cases["interrupted-wrapper"] = function() interruptedDrop("unreadable-wrapper") end
cases["interrupted-list"] = function() interruptedDrop("unreadable-list") end
cases["interrupted-home-id"] = function() interruptedDrop("unreadable-id", true) end
cases["different-home-id"] = function() interruptedDrop("different-id", true) end

cases["interrupted-source-membership"] = function()
    local cargo = item("rope", "crafting")
    local a, b = setup({ cargo })
    local record = trip(a, b)
    local oldDrop, oldSize, oldGet = U.dropItem, U.listSize, U.listGet
    U.listSize, U.listGet = SC.NativeList.size, SC.NativeList.get
    U.dropItem = function(source, where, value)
        assert(U.inventoryContains(source, value))
        -- The wrapper is linked and the backlink cleared before source removal finishes.
        return true, addWorld(where, value)
    end
    local reason
    for _ = 1, 12 do
        T.now = T.now + 250
        local _, issue = tick(record, a)
        if cargo.world then reason = issue break end
    end
    U.dropItem = oldDrop
    assert(reason == "camp_overflow_unverified" and U.inventoryContains(a.inventory, cargo)
        and cargo.world and #cargo.world.square.worldItems == 1,
        "the timed transfer cannot acknowledge two physical owners")
    I.refresh(record)
    assert(not I.settle(record) and not record.items[1].released and record.items[1].destination,
        "reconciliation cannot discard conflicting source membership")
    assert(remove(a.inventory.items, cargo))
    T.now = T.now + 1000
    assert(I.settle(record) and I.summary(record).dropped == 1
        and #cargo.world.square.worldItems == 1 and #a.inventory.items == 0,
        "the same drop settles once the source genuinely no longer contains the cargo")
    U.listSize, U.listGet = oldSize, oldGet
end

cases["no-place"] = function()
    local wanted, unmatched, another = item("food", "food"), item("rope", "crafting"), item("hammer", "tools")
    local a, b, food, _, overflow = setup({ unmatched, wanted, another })
    overflow.blocked = true
    local record = trip(a, b)
    for _ = 1, 8 do T.now = T.now + 250 tick(record, a) end
    assert(record.items[1].reason == "camp_overflow_unavailable" and not I.wants(record, a)
        and unmatched.container == a.inventory and another.container == a.inventory
        and wanted.container == food.container
        and not SC.BaseLife.lootOverflowFloor() and #drops == 0,
        "an unusable overflow spot yields with the same item still safely packed")
    overflow.blocked = false
    T.now = T.now + 30001
    assert(unload(record, a).dropped == 2, "the carrier can retry once the floor is usable")
end
cases["native-and-protected"] = function()
    local cargo, personal, favourite, lent = item("cargo", "tools"), item("personal", "tools"),
        item("favourite", "tools"), item("lent", "tools")
    personal.personal, favourite.favorite, lent.loaned = true, true, true
    local a, b = setup({ cargo, personal, favourite, lent })
    local record = trip(a, b)
    for _ = 1, 4 do T.now = T.now + 250 tick(record, a) end
    tick(record, a)
    assert(a.visual == "active" and #drops == 0, "no drop before the timed action completes")
    refuseDrop = true
    tick(record, a)
    assert(cargo.container == a.inventory and not record.items[1].released,
        "a refused native drop keeps the item and its open receipt")
    refuseDrop = "false-positive"
    T.now = T.now + 31000
    tick(record, a)
    tick(record, a)
    tick(record, a)
    assert(cargo.container == a.inventory and not record.items[1].released,
        "a successful engine return alone does not close the receipt")
    refuseDrop = false
    T.now = T.now + 31000
    assert(unload(record, a).dropped == 1 and #drops == 1 and #a.inventory.items == 3,
        "only the admitted trip cargo is dropped after retry")
end

local function routeFixture(resume, extra)
    local goggles = item("safety-goggles", "clothing", "Base.Glasses_SafetyGoggles")
    local load = { goggles }
    for index = 1, extra or 0 do load[#load + 1] = item("jacket-" .. index, "clothing", "Base.Jacket") end
    local a, b = setup(load)
    local shelfSquare = square(14, 10)
    local clothing = shelf("clothing", "clothing", 2, shelfSquare)
    local front = square(13, 10)
    fronts[shelfSquare] = { front }
    local starts = 0
    local savedNavigation, savedDeposit = SC.Navigation, SC.BaseWork.depositToStorage
    local doorThresholdSquare = Navigation.doorThresholdSquare
    U.isValidActor = function(actor) return actor ~= nil end
    U.distance = function(first, second) return math.sqrt(U.distanceSq(first, second)) end
    SC.Navigation = Navigation
    Navigation.interactionTargets = savedNavigation.interactionTargets
    Navigation.doorThresholdSquare = savedNavigation.doorThresholdSquare
    Navigation.cancel = savedNavigation.cancel
    Navigation.beginPathSearch = function(origin, _, _, options)
        starts = starts + 1
        assert(options.nodeBudget == 1800, "expedition deliveries retain their node budget")
        return { origin = origin, goals = options.goalSquares, progressSerial = 0 }
    end
    Navigation.resumePathSearch = resume
    I.traceStorageRoutes = true
    local function restore()
        SC.Navigation = savedNavigation
        Navigation.beginPathSearch, Navigation.resumePathSearch = beginPathSearch, resumePathSearch
        Navigation.interactionTargets, Navigation.cancel = interactionTargets, cancelNavigation
        Navigation.doorThresholdSquare = doorThresholdSquare
        SC.BaseWork.depositToStorage = savedDeposit
        I.traceStorageRoutes = nil
    end
    return { goggles = goggles, actor = a, record = trip(a, b), clothing = clothing,
        front = front, starts = function() return starts end, restore = restore, deposit = savedDeposit }
end

cases["only-shelf-unreachable"] = function()
    local f = routeFixture(function() return "failed", nil, "budget", 1800 end)
    local sorting = zone("zone:sort", "sorting_floor", square(10, 11))
    assert(select(2, tick(f.record, f.actor)) == "storage_route_pending", "the budget failure comes from the real survey")
    assert(select(2, tick(f.record, f.actor)) == "storage_route_unknown", "a spent search yields a terminal route result")
    local evidence = I.storageRouteProgress(f.record, f.actor)
    assert(evidence.searchReason == "budget" and evidence.expanded == 1800 and evidence.starts == 1,
        "the probe records why the shelf failed")
    local counts = unload(f.record, f.actor)
    assert(counts.dropped == 1 and f.goggles.world and f.goggles.world.square == U.gridSquare(10, 11)
        and f.starts() == 1 and not I.wants(f.record, f.actor),
        "the only unreachable shelf yields to the marked floor without another shelf search")
    f.restore()
    SC.BaseWork.depositToStorage = function() return false, "no_reachable_interaction_target" end
    sort(f.actor, sorting, 4)
    assert(f.goggles.world and not f.goggles.container, "the sorter returns the goggles while access is blocked")
    SC.BaseWork.depositToStorage = f.deposit
    T.now = T.now + 31000
    sort(f.actor, sorting, 6)
    assert(f.goggles.container == f.clothing.container and counts.items[1].destination.zoneId == sorting.id,
        "once access opens, sorting shelves the exact goggles and preserves their trip receipt")
end

cases["second-shelf-reachable"] = function()
    local f = routeFixture(function(job) return "complete", { job.origin, job.goals[1] }, nil, 1 end)
    local otherSquare, otherFront = square(16, 10), square(15, 10)
    local other = shelf("other-clothing", "clothing", 2, otherSquare)
    fronts[otherSquare] = { otherFront }
    local failures = 0
    SC.BaseWork.depositToStorage = function(actor, state, storage, container, stock, options)
        if storage == f.clothing then
            failures = failures + 1
            return false, "no_reachable_interaction_target"
        end
        return f.deposit(actor, state, storage, container, stock, options)
    end
    local counts = unload(f.record, f.actor)
    assert(counts.stored == 1 and counts.dropped == 0 and f.goggles.container == other.container
        and failures == 1 and f.starts() == 2,
        "the second matching shelf takes the goggles after the first shelf's only side becomes blocked")
    f.restore()
end

cases["slow-shelf-route"] = function()
    local f = routeFixture(function(job)
        job.progressSerial = job.progressSerial + 1
        if job.progressSerial < 6 then return "pending", nil, "searching", job.progressSerial end
        return "complete", { job.origin, job.goals[1] }, nil, job.progressSerial
    end)
    for _ = 1, 5 do
        T.now = T.now + 5000
        assert(select(2, tick(f.record, f.actor)) == "storage_route_pending" and not f.goggles.world,
            "a slow survey with progress stays pending across polls")
    end
    T.now = T.now + 5000
    assert(select(2, tick(f.record, f.actor)) == "expedition_supply_stored"
        and f.starts() == 1 and f.goggles.container == f.clothing.container and #drops == 0,
        "a slow survey retains its frontier and shelves the goggles once the route is proved")
    f.restore()
end

cases["stalled-first-tier"] = function()
    local generalFront
    local f = routeFixture(function(job)
        if job.goals[1] == generalFront then return "complete", { job.origin, job.goals[1] }, nil, 1 end
        return "pending", nil, "searching", 0
    end)
    generalFront = square(15, 10)
    local generalSquare = square(16, 10)
    local general = shelf("general", "general", 2, generalSquare)
    fronts[generalSquare] = { generalFront }
    for _ = 1, 3 do
        assert(select(2, tick(f.record, f.actor)) == "storage_route_pending", "the first shelf stalls in planning")
        T.now = T.now + 5000
    end
    tick(f.record, f.actor)
    T.now = T.now + 5000
    assert(select(2, tick(f.record, f.actor)) == "expedition_supply_stored"
        and f.goggles.container == general.container and f.starts() == 2 and #drops == 0,
        "a stalled preferred shelf cannot prevent a later fitting shelf from being tried")
    f.restore()
end

cases["changing-shelf-options"] = function()
    local f = routeFixture(function() return "pending", nil, "searching", 0 end)
    local alternate = shelf("flickering-clothing", "clothing", 0, square(16, 10))
    for turn = 0, 18 do
        alternate.container.capacity = turn % 2
        tick(f.record, f.actor)
        if turn < 18 then T.now = T.now + 5000 end
    end
    local evidence = I.storageRouteProgress(f.record, f.actor)
    assert(evidence.result == "receipt_deadline" and evidence.starts == 18,
        "shelf changes cannot renew the 90-second receipt deadline")
    assert(unload(f.record, f.actor).dropped == 1 and f.starts() == 18
        and f.goggles.world.square == U.gridSquare(11, 10),
        "after the deadline the exact item goes to Camp overflow without restarting the survey")
    f.restore()
end

local function afterFailedRoute(change, expected)
    local reopened = false
    local f = routeFixture(function(job)
        if reopened then return "complete", { job.origin, job.goals[1] }, nil, 1 end
        return "failed", nil, "budget", 1800
    end, 1)
    for _ = 1, 12 do
        T.now = T.now + 250
        tick(f.record, f.actor)
        if #drops == 1 then break end
    end
    assert(#drops == 1 and f.starts() == 1, "one failed route and one drop precede recovery")
    reopened = true
    change(f)
    local counts = unload(f.record, f.actor)
    f.restore()
    assert(counts.dropped == 1 and counts.stored == 1 and f.starts() == 2, expected)
end

cases["route-failure-expires"] = function()
    afterFailedRoute(function() T.now = T.now + 61000 end, "learned shelf route failure expires")
end
cases["route-expiry-during-drop"] = function()
    local f = routeFixture(function() return "failed", nil, "budget", 1800 end)
    local marked = square(10, 11)
    zone("zone:sort", "sorting_floor", marked)
    local access, selectRoute, request = U.directInteractionAccess,
        SC.Navigation.selectInteraction, SC.Navigation.requestAny
    local polls, restarts = 0, 0
    U.directInteractionAccess = function(actor, target)
        if target == marked and polls < 64 then return false, { marked } end
        return access(actor, target)
    end
    SC.Navigation.selectInteraction = function(actor, state, key, choices, options)
        if key == "loot_overflow_sorting_floor" then return choices[1], "selected" end
        return selectRoute(actor, state, key, choices, options)
    end
    SC.Navigation.requestAny = function()
        polls = polls + 1
        return true, "approaching_storage"
    end
    for _ = 1, 90 do
        T.now = T.now + 1000
        local _, why = tick(f.record, f.actor)
        if why == "overflow_storage_changed" then restarts = restarts + 1 end
        if #drops > 0 then break end
    end
    U.directInteractionAccess, SC.Navigation.selectInteraction, SC.Navigation.requestAny =
        access, selectRoute, request
    f.restore()
    assert(polls == 64 and restarts == 0 and f.starts() == 1 and #drops == 1
        and f.goggles.world.square == marked,
        "expiry alone must not interrupt a carrier already walking to the floor")
end
cases["route-failure-geometry"] = function()
    afterFailedRoute(function(f) f.front.geometry = "door-open" end, "opening a shelf side clears its route failure")
end
cases["route-failure-retry"] = function()
    afterFailedRoute(function(f)
        for _, row in ipairs(f.record.items) do
            if not row.released then assert(I.retry(f.record, row.id)) return end
        end
    end,
        "Retry clears the carrier's learned shelf route failure")
end
cases["approach-failure-shared"] = function()
    local f = routeFixture(function(job) return "complete", { job.origin, job.goals[1] }, nil, 1 end, 1)
    local attempts = 0
    SC.BaseWork.depositToStorage = function()
        attempts = attempts + 1
        return false, "no_reachable_interaction_target"
    end
    local counts = unload(f.record, f.actor)
    f.restore()
    assert(counts.dropped == 2 and attempts == 1, "a failed physical shelf approach is shared")
end
cases["slow-failure-shared"] = function()
    local f = routeFixture(function(job)
        job.progressSerial = job.progressSerial + 1
        return "pending", nil, "searching", job.progressSerial
    end, 1)
    for _ = 1, 10 do
        tick(f.record, f.actor)
        T.now = T.now + 10000
    end
    local counts = unload(f.record, f.actor)
    f.restore()
    assert(counts.dropped == 2 and f.starts() == 1, "a spent productive shelf search is shared after its deadline")
end
cases["capacity-is-item-specific"] = function()
    local large, small = item("large", "tools"), item("small", "tools")
    local a, b = setup({ large, small })
    local toolShelf = shelf("tools", "tools", 2, U.gridSquare(12, 10))
    local hasRoom = SC.WorkTransport.hasRoom
    SC.WorkTransport.hasRoom = function(container, actor, stock)
        if container == toolShelf.container and stock == large then return false end
        return hasRoom(container, actor, stock)
    end
    local counts = unload(trip(a, b), a)
    SC.WorkTransport.hasRoom = hasRoom
    assert(counts.dropped == 1 and large.world and small.container == toolShelf.container,
        "a large item's capacity failure cannot block a smaller item")
end

cases["general-after-full"] = function()
    local stock = item("tool", "tools")
    local a, b = setup({ stock })
    local full = shelf("tools", "tools", 0, U.gridSquare(12, 10))
    local general = shelf("general", "general", 1, U.gridSquare(11, 11))
    local counts = unload(trip(a, b), a)
    assert(counts.stored == 1 and counts.dropped == 0 and stock.container == general.container
        and #full.container.items == 0, "General receives exact cargo when the dedicated shelf is full")
end

local function blockedMarkedFloor(full)
    local stock = item("tools", "tools")
    local a, b, _, _, front = setup({ stock })
    local marked = square(10, 11)
    zone("zone:marked", "sorting_floor", marked)
    marked.unreachable = not full
    if full then addWorld(marked, item("occupying", "tools")) end
    local restore = floorSlots(1)
    local counts = unload(trip(a, b), a)
    restore()
    assert(counts.dropped == 1 and stock.world.square == front,
        "a full or unreachable marked floor falls back to Camp overflow")
end
cases["marked-full-fallback"] = function() blockedMarkedFloor(true) end
cases["marked-unreachable-fallback"] = function() blockedMarkedFloor(false) end
cases["marked-approach-fallback"] = function()
    local cargo = item("tools", "tools")
    local a, b, _, _, front = setup({ cargo })
    local marked = square(10, 11)
    zone("zone:marked", "sorting_floor", marked)
    local access, request = U.directInteractionAccess, SC.Navigation.requestAny
    local selected = false
    U.directInteractionAccess = function(actor, target)
        if target == marked then
            if selected then return false, { marked } end
            selected = true
        end
        return access(actor, target)
    end
    SC.Navigation.requestAny = function() return false, "no_reachable_interaction_target" end
    local counts = unload(trip(a, b), a)
    U.directInteractionAccess, SC.Navigation.requestAny = access, request
    assert(counts.dropped == 1 and cargo.world.square == front,
        "a marked floor that becomes unreachable on approach falls back to overflow")
end

cases["marked-late-approach"] = function()
    local cargo = item("tools", "tools")
    local a, b, _, _, front = setup({ cargo })
    local marked = square(10, 11)
    zone("zone:marked", "sorting_floor", marked)
    local access, request = U.directInteractionAccess, SC.Navigation.requestAny
    local requests = 0
    U.directInteractionAccess = function(actor, target)
        if target == marked then return false, { marked } end
        return access(actor, target)
    end
    SC.Navigation.requestAny = function()
        requests = requests + 1
        return true, "approaching_storage"
    end
    local record = trip(a, b)
    for _ = 1, 205 do
        T.now = T.now + 1000
        tick(record, a)
        if cargo.world then break end
    end
    U.directInteractionAccess, SC.Navigation.requestAny = access, request
    assert(requests >= 90 and cargo.world and cargo.world.square == front and #drops == 1,
        "a timed-out marked approach leaves time to survey and drop at reachable overflow")
end

cases["overflow-limit"] = function()
    local load = {}
    for index = 1, 10 do load[index] = item("box-" .. index, "tools") end
    local a, b = setup(load)
    for index = 1, 10 do overflowFront(12 + index * 4, 10) end
    local restore = floorSlots(1)
    local record = trip(a, b)
    local counts = unload(record, a)
    restore()
    assert(#overflowZones() == 9 and counts.dropped == 9 and counts.carried == 1,
        "overflow caps at nine occupied marks even if more shelf fronts are clear")
    local waiting, slot
    for index, row in ipairs(counts.items) do
        if not row.released and not row.stored then waiting, slot = row, index end
    end
    assert(waiting and waiting.reason == "camp_overflow_full" and not I.wants(record, a),
        "the row keeps the full-overflow reason and the carrier yields: " .. tostring(waiting and waiting.reason))
    I.refresh(record)
    assert(I.summary(record).items[slot].reason == "camp_overflow_full",
        "a full overflow warning must survive report refresh during the wait")
    T.now = T.now + 31000
    local final = unload(record, a)
    assert(final.complete and final.dropped == 10 and final.items[slot].id == waiting.id
        and final.items[slot].released and not final.items[slot].reason,
        "the overflow warning clears when space returns and the exact last item unloads")
end
cases["overflow-doorway"] = function()
    local stock = item("tool", "tools")
    local a, b, _, _, front = setup({ stock })
    front.threshold = true
    local alternate = overflowFront(16, 10)
    unload(trip(a, b), a)
    assert(stock.world and stock.world.square == alternate, "overflow stays off both sides of a doorway")
end
cases["overflow-passage"] = function()
    local stock = item("tool", "tools")
    local a, b = setup({ stock })
    for x = 10, 12 do
        U.gridSquare(x, 9).blocked = true
        U.gridSquare(x, 11).blocked = true
    end
    U.gridSquare(12, 10).furniture = nil
    local alternate = overflowFront(16, 10)
    unload(trip(a, b), a)
    assert(stock.world and stock.world.square == alternate, "overflow leaves the only walk through a passage open")
end
cases["overflow-player-zone"] = function()
    local stock = item("tool", "tools")
    local a, b, _, _, front = setup({ stock })
    assert(Camp.beginZone("social", front))
    local created, playerZone = Camp.finishZone(front, "Player's meeting spot")
    assert(created)
    local alternate = overflowFront(16, 10)
    unload(trip(a, b), a)
    assert(stock.world and stock.world.square == alternate and findZone(playerZone.id) == playerZone
        and playerZone.name == "Player's meeting spot", "overflow preserves the nearby player's own zone")
end

cases["overflow-reload-and-shrink"] = function()
    local first, second, third = item("first", "tools"), item("second", "tools"), item("third", "tools")
    local a, b, _, _, front = setup({ first, second, third })
    local initial = assert(Camp.ensureLootOverflowFloor(front))
    base.storages = {}
    assert(Camp.restore(Camp.export()))
    base = Camp.active()
    assert(#overflowZones() == 1 and overflowZones()[1].id == initial.id
        and overflowZones()[1].x1 == front.x and overflowZones()[1].y1 == front.y,
        "the legacy one-square spot loads unchanged")
    base.storages = T.storages
    overflowFront(16, 10)
    overflowFront(20, 10)
    local restore = floorSlots(1)
    local record = trip(a, b)
    assert(unload(record, a).dropped == 3 and #overflowZones() == 3)
    base.storages = {}
    local savedCamp, savedTrip = Camp.export(), assert(I.copy(record))
    local objects = { first, second, third }
    for index, original in ipairs(objects) do
        local where = original.world.square
        local restored = item(original.id, original.category, original.fullType)
        restored.nativeId, restored.data = original.nativeId, original.data
        addWorld(square(where.x, where.y), restored)
        objects[index] = restored
    end
    Camp.reset()
    I.reset()
    assert(Camp.restore(savedCamp))
    base = Camp.active()
    base.storages = T.storages
    assert(#overflowZones() == 3 and I.settle(savedTrip), "all overflow marks survive camp and trip reload")
    for index, row in ipairs(savedTrip.items) do
        local tile = objects[index].world.square
        local mark = findZone(row.destination.zoneId)
        assert(mark and mark.x1 == tile.x and mark.y1 == tile.y
            and mark.x1 == mark.x2 and mark.y1 == mark.y2, "reloaded receipts retain each exact one-square mark")
    end
    local storage = shelf("tools", "tools", 5, U.gridSquare(12, 10))
    local mark = findZone(savedTrip.items[2].destination.zoneId)
    sort(a, mark, 6)
    assert(objects[2].container == storage.container, "a reloaded expansion tile is sorted normally")
    base.jobs[1] = { id = "job:waiting", type = "sort_floor", state = "blocked", target = { zoneId = mark.id } }
    Floor.audit(base)
    assert(#overflowZones() == 2 and #base.jobs == 0 and not findZone(mark.id)
        and findZone(savedTrip.items[3].destination.zoneId),
        "audit removes emptied expansion marks and keeps occupied marks")
    restore()
end
cases["overflow-two-carriers"] = function()
    local first, second = item("first", "tools"), item("second", "tools")
    local a, b, _, _, front = setup({ first }, { second })
    addWorld(front, item("occupying", "tools"))
    assert(Camp.ensureLootOverflowFloor(front))
    local shared = overflowFront(16, 10)
    local other = overflowFront(20, 10)
    local restore = floorSlots(1)
    local record = trip(a, b)
    tick(record, a)
    tick(record, b)
    tick(record, a)
    tick(record, b)
    assert(a.visual == "active" and b.visual == nil, "the second carrier waits for the reserved overflow tile")
    Floor.audit(base)
    assert(#overflowZones() == 2, "audit keeps the empty mark a carrier is using")
    local counts = unload(record, a, b)
    restore()
    assert(counts.dropped == 2 and first.world.square == shared and second.world.square == other
        and #overflowZones() == 3, "two carriers keep separate exact floor destinations")
end
cases["shelf-front-slicing"] = function()
    local stock = item("tool", "tools")
    local a, _, _, _, front = setup({ stock })
    front.blocked = true
    local target
    for index = 1, 18 do
        local tile, row = overflowFront(14 + index * 4, 10)
        if index < 18 then fronts[row.object] = {} else target = tile end
    end
    local nav = SC.Navigation
    local interaction, checks = nav.interactionTargets, 0
    nav.interactionTargets = function(...)
        checks = checks + 1
        return interaction(...)
    end
    local state = { item = stock }
    for _ = 1, 4 do
        checks = 0
        local destination, why = Floor.overflowDestination(a, state, "sorting_floor")
        assert(not destination and why == "storage_route_pending" and checks == 4,
            "shelf front probes yield after inspecting 32 neighboring squares")
    end
    local destination = Floor.overflowDestination(a, state, "sorting_floor")
    nav.interactionTargets = interaction
    assert(destination and destination.square == target, "the sliced survey resumes at the next storage")
    Floor.releaseTripOverflow(state)
end

cases["home-deposits-disabled"] = function()
    local stock = item("tool", "tools")
    local a, _, _, _, front = setup({ stock })
    local disabled = shelf("tools", "tools", 20, U.gridSquare(12, 10))
    disabled.deposits = false
    local priorHome = SC.HomeTrip
    SC.HomeTrip = { validCamp = function(camp) return camp and camp.id == base.id end,
        campUnchanged = function(camp) return camp.id == base.id end,
        copyCamp = function(camp) return camp end }
    Camp.depositStorageRows = function(category)
        -- The mark was read before the player disabled deposits.
        return category == "tools" and { disabled } or depositRows(category)
    end
    local record = assert(I.create({ radioSession = "trip:home", homeBaseId = base.id, restockBaseDuty = true,
        roster = { { id = a.id, name = a.name, actor = a } },
        scout = { kind = "home", home = { camp = { id = base.id },
            cargo = { { id = stock.id, itemType = stock.fullType,
                memberId = a.id, nativeId = stock.nativeId } } } } }))
    record.members[1].cleanupDone, record.members[1].dutyDone = true, true
    local counts = unload(record, a)
    Camp.depositStorageRows, SC.HomeTrip = depositRows, priorHome
    assert(counts.dropped == 1 and stock.world.square == front and #disabled.container.items == 0,
        "Send Home puts cargo on the floor when deposits are disabled")
end

-- Claude's review: what one thing learned about a shelf must help the next one.
cases["many-things-one-blocked-shelf"] = function()
    local f = routeFixture(function() return "pending", nil, "searching", 0 end, 7)
    local began, counts = T.now, nil
    for _ = 1, 1200 do
        T.now = T.now + 1000
        tick(f.record, f.actor)
        counts = I.summary(f.record)
        if counts.complete then break end
    end
    local seconds = math.floor((T.now - began) / 1000)
    f.restore()
    assert(counts.dropped == 8 and seconds <= 60, "eight clothes for one blocked shelf took " .. seconds
        .. " s and " .. f.starts() .. " searches, dropped " .. counts.dropped)
end

-- Claude's review: a floor tile holds only so much. The rest must not stay in the pack.
cases["heavy-load"] = function()
    local load = {}
    for index = 1, 12 do load[index] = item("wrench-" .. index, "tools") end
    local a, b = setup(load)
    local nextFront = openPatch(15, 10)
    local nextShelf = shelf("second-overflow-shelf", "food", 0, U.gridSquare(16, 10))
    fronts[nextShelf.object] = { nextFront }
    ISTransferAction = { floorHasRoomFor = function(_, where) return #where.worldItems < 8 end }
    ItemContainer = { new = function() return {} end }
    local record, counts = trip(a, b), nil
    for _ = 1, 600 do
        T.now = T.now + 1000
        tick(record, a)
        counts = I.summary(record)
        if counts.complete then break end
    end
    ISTransferAction, ItemContainer = nil, nil
    assert(counts.dropped == 12 and counts.carried == 0, "ten minutes later " .. counts.carried
        .. " of 12 things are still in the pack: " .. tostring(record.items[12].reason))
end

local passed = {}
for _, name in ipairs({ "overflow", "marked", "rubbish", "full", "reload", "no-place", "native-and-protected",
    "interrupted-source-membership", "interrupted-unloaded", "interrupted-wrapper", "interrupted-list",
    "interrupted-owner", "interrupted-dormant", "interrupted-home-id", "different-home-id",
    "only-shelf-unreachable", "second-shelf-reachable", "slow-shelf-route", "stalled-first-tier",
    "changing-shelf-options", "route-failure-expires", "route-failure-geometry", "route-failure-retry",
    "route-expiry-during-drop", "approach-failure-shared", "slow-failure-shared", "capacity-is-item-specific",
    "general-after-full",
    "marked-full-fallback", "marked-unreachable-fallback", "marked-approach-fallback",
    "marked-late-approach", "overflow-limit", "overflow-doorway", "overflow-passage", "overflow-player-zone", "overflow-reload-and-shrink",
    "overflow-two-carriers", "shelf-front-slicing", "home-deposits-disabled",
    "many-things-one-blocked-shelf", "heavy-load" }) do
    if not TRIP_FLOOR_CASE or TRIP_FLOOR_CASE == name then
        cases[name]()
        passed[#passed + 1] = name
    end
end
assert(#passed > 0, "a requested floor delivery case must run")
SC_TEST_REPORT = "TRIP_FLOOR_CASES_PASS " .. table.concat(passed, ", ")
