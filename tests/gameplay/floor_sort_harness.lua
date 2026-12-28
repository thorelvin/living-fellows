-- SPDX-License-Identifier: MIT
-- Exact floor intake, physical trash, blocked storage and reload recovery.
local SC = LivingFellows
local Floor = SC.FloorSort
local realBaseWork, realUtil, realTransport = SC.BaseWork, SC.GameplayUtil, SC.WorkTransport
local now = 1000
local serial = 0
local function check(value, message)
    if not value then error("floor sort: " .. message) end
end
local function call(object, method, ...)
    if object and type(object[method]) == "function" then
        return object[method](object, ...), true
    end
    return nil, false
end
local function square(x, y)
    return { x = x, y = y, z = 0, worldItems = {} }
end
local source = square(10, 10)
local trash = square(12, 10)
local squares = { ["10:10:0"] = source, ["12:10:0"] = trash }
local inventory = { items = {} }
local storage = { items = {} }
local alternateStorage = { items = {} }
local actor = { id = "resident:1", x = 10, y = 10, z = 0, inventory = inventory }
local base = { id = "base:1", jobs = {}, zones = {
    { id = "zone:sorting", kind = "sorting_floor",
        x1 = 10, x2 = 10, y1 = 10, y2 = 10, z = 0 },
    { id = "zone:trash", kind = "trash_pile",
        x1 = 12, x2 = 12, y1 = 10, y2 = 10, z = 0 },
} }
local function contains(container, item)
    for _, candidate in ipairs(container.items) do
        if candidate == item then return true end
    end
    return false
end
local function remove(container, item)
    for index, candidate in ipairs(container.items) do
        if candidate == item then table.remove(container.items, index) return true end
    end
    return false
end
local function item(id, trashItem)
    local result = { id = id, trash = trashItem, modData = {} }
    function result:getID() return self.id end
    function result:getModData() return self.modData end
    function result:getContainer() return self.container end
    function result:getWorldItem() return self.worldItem end
    return result
end
local function addWorld(where, candidate)
    local wrapper = { item = candidate, square = where }
    function wrapper:getItem() return self.item end
    function wrapper:getSquare() return self.square end
    where.worldItems[#where.worldItems + 1] = wrapper
    candidate.worldItem, candidate.container = wrapper, nil
    return wrapper
end
SC.GameplayUtil = {
    call = call, nowMs = function() return now end,
    modData = realUtil.modData,
    config = SC.Config.get,
    idOf = function(value) return value.id end,
    gridSquare = function(x, y, z) return squares[x .. ":" .. y .. ":" .. z] end,
    squareOf = function(value) return squares[value.x .. ":" .. value.y .. ":" .. value.z] end,
    position = function(value) return value.x, value.y, value.z end,
    sameSquare = function(value, where)
        return value.x == where.x and value.y == where.y and value.z == where.z
    end,
    isSquareFree = function() return true end,
    squareOccupyingObject = function(where) return where.occupied end,
    directInteractionAccess = function() return false, {} end,
    distanceSq = function(value, where)
        return (value.x - where.x) ^ 2 + (value.y - where.y) ^ 2
    end,
    inventory = function(value) return value.inventory end,
    inventoryItemsDeep = function(container) return container.items end,
    inventoryContains = contains,
    worldItemPresent = function(where, wrapper)
        for _, candidate in ipairs(where.worldItems) do
            if candidate == wrapper then return true end
        end
        return false
    end,
    takeWorldItemVerified = function(wrapper, destination, expected)
        if wrapper.item ~= expected or not remove({ items = wrapper.square.worldItems }, wrapper) then
            return false, "world_changed"
        end
        destination.items[#destination.items + 1] = expected
        expected.container, expected.worldItem = destination, nil
        return true, "taken"
    end,
    dropItem = function(container, where, candidate)
        if not remove(container, candidate) then return false, "source_missing" end
        local wrapper = addWorld(where, candidate)
        return true, wrapper
    end,
    transferItemVerified = function(from, to, candidate)
        if not remove(from, candidate) then return false, "source_missing" end
        to.items[#to.items + 1] = candidate
        candidate.container = to
        return true, "transferred"
    end,
    move = function() return true end,
    stop = function() return true end,
}
SC.BaseLife = {
    REQUESTED_RETRY = "requested",
    active = function() return base end,
    dutyResidentIds = function() return { actor.id } end,
    job = function(id)
        for _, job in ipairs(base.jobs) do if job.id == id then return job end end
        return nil
    end,
    enqueueJob = function(spec)
        serial = serial + 1
        local job = { id = "job:" .. serial, type = spec.type,
            target = spec.target, state = "pending" }
        base.jobs[#base.jobs + 1] = job
        return true, job
    end,
}
SC.Registry = { byId = function() return { actor = actor } end }
SC.WorkTransport = {
    foreignProtected = function() return false end,
    hasRoom = function(_, _, candidate) return not (candidate and candidate.heavy) end,
}
SC.Logistics = { isTrash = function(candidate) return candidate.trash == true end }
SC.Navigation = {
    cancel = function() return true end,
    requestAny = function(value, targets)
        local target = targets[1]
        value.x, value.y, value.z = target.x, target.y, target.z
        return true, "arrived", target
    end,
}
SC.NativeActions = {
    stopDirect = function() return true end,
    visualStatus = function() return "completed" end,
    clearVisual = function() return true end,
    cancelVisual = function() return true end,
}
local destinationEnabled = true
local alternateEnabled, firstRouteBlocked = false, false
local yardEnabled = false
local goneWorkers = {}
SC.BaseWork = {
    choreReserved = function() return false end,
    workerUnregistered = function(id) return goneWorkers[id] == true end,
    floorDestinations = function(_, candidate)
        if yardEnabled then
            return { { destination = { kind = "log_yard", zoneId = "zone:yard",
                x = trash.x, y = trash.y, z = trash.z }, container = trash } },
                "construction"
        end
        if destinationEnabled then
            local rows = { { destination = { id = "storage:1" },
                container = storage } }
            if alternateEnabled then rows[#rows + 1] = {
                destination = { id = "storage:2" }, container = alternateStorage }
            end
            return rows, "tools"
        end
        return {}, "tools", "floor_storage_missing"
    end,
    depositToStorage = function(worker, state, destination, container, candidate, options)
        if yardEnabled then
            return realBaseWork.depositToStorage(worker, state,
                destination, container, candidate, options)
        end
        if firstRouteBlocked and container == storage then
            return false, "no_route"
        end
        if not remove(inventory, candidate) then return false, "carrier_missing" end
        container.items[#container.items + 1] = candidate
        candidate.container = container
        return true, "base_supply_returned"
    end,
}

do
    local markedTile, overflowTile, nearbyTile = square(14, 10), square(16, 10), square(11, 10)
    local markedZone = { id = "test:marked", kind = "sorting_floor",
        x1 = 14, x2 = 14, y1 = 10, y2 = 10, z = 0 }
    local overflowZone = { id = "test:overflow", kind = "sorting_floor", lootOverflow = true,
        x1 = 16, x2 = 16, y1 = 10, y2 = 10, z = 0 }
    local oldZones, oldNow = base.zones, now
    local utility, camp, navigation = SC.GameplayUtil, SC.BaseLife, SC.Navigation
    local occupier, access = utility.squareOccupyingObject, utility.directInteractionAccess
    base.zones = { markedZone, overflowZone }
    squares["14:10:0"], squares["16:10:0"], squares["11:10:0"] = markedTile, overflowTile, nearbyTile
    camp.isInside = function() return true end
    utility.squareOccupyingObject = function() return nil end
    utility.squareObjects = function() end
    utility.directInteractionAccess = function(_, where) return where == nearbyTile end
    camp.ensureLootOverflowFloor = function(where)
        return { id = "test:nearby", x1 = where.x, x2 = where.x, y1 = where.y, y2 = where.y, z = where.z }
    end

    local markedKey, overflowKey = "loot_overflow_sorting_floor", "loot_overflow_camp_floor"
    local calls, outcome, receipt, lastOwner = {}, {}, {}, nil
    navigation.selectInteraction = function(_, owner, key, choices)
        calls[#calls + 1], lastOwner = key, owner
        owner.navigationChoice = owner.navigationChoice or { key = key }
        if outcome[key] == "selected" then
            receipt.ownerState = owner
            return choices[1], "selected", receipt
        end
        return nil, outcome[key] or "pending"
    end

    local surveyState = {}
    check(select(2, Floor.overflowDestination(actor, surveyState)) == "storage_route_pending",
        "a pending marked floor keeps the item with its owner")
    local markedSearch = surveyState.navigationChoice
    now = now + 16000
    check(select(2, Floor.overflowDestination(actor, surveyState)) == "storage_route_pending"
        and #calls == 2 and calls[2] == markedKey and lastOwner == surveyState
        and surveyState.navigationChoice == markedSearch,
        "a progressing marked survey keeps its owner beyond the old wall deadline")
    outcome[markedKey] = "selected"
    local destination, _, route = Floor.overflowDestination(actor, surveyState)
    check(destination.square == markedTile and destination.zoneId == markedZone.id and route == receipt
        and receipt.ownerState == surveyState,
        "the completed marked-floor survey supplies its exact standing-route receipt")

    surveyState, calls, outcome = {}, {}, {}
    Floor.overflowDestination(actor, surveyState)
    outcome[markedKey] = "unknown"
    check(select(2, Floor.overflowDestination(actor, surveyState)) == "storage_route_pending"
        and calls[#calls] == overflowKey,
        "a terminal marked survey advances to the camp overflow floor")
    local overflowSearch = surveyState.navigationChoice
    check(overflowSearch ~= nil and overflowSearch.key == overflowKey,
        "the fallback search replaces the finished marked frontier")
    outcome[overflowKey] = "selected"
    destination, _, route = Floor.overflowDestination(actor, surveyState)
    check(destination.square == overflowTile and route == receipt and #calls == 4
        and calls[4] == overflowKey and receipt.ownerState == surveyState and lastOwner == surveyState,
        "the overflow frontier survives the next decision without restarting the marked survey")

    surveyState, calls, outcome = {}, {}, {}
    Floor.overflowDestination(actor, surveyState)
    markedSearch = surveyState.navigationChoice
    local streamedTile = square(14, 10)
    squares["14:10:0"] = streamedTile
    Floor.overflowDestination(actor, surveyState)
    check(surveyState.navigationChoice ~= markedSearch,
        "a newly streamed destination invalidates the old frontier")
    local reloadedSearch = surveyState.navigationChoice
    actor.x = 11
    Floor.overflowDestination(actor, surveyState)
    check(surveyState.navigationChoice ~= reloadedSearch, "moving the worker invalidates the old frontier")
    actor.x = 10

    surveyState, calls, outcome = {}, {}, {}
    Floor.overflowDestination(actor, surveyState)
    now = now + 90000
    destination, _, route = Floor.overflowDestination(actor, surveyState)
    check(destination and destination.square == nearbyTile and route == nil and #calls == 1,
        "the total deadline falls back to a directly reachable tile without restarting a search")

    base.zones, now = oldZones, oldNow
    squares["14:10:0"], squares["16:10:0"], squares["11:10:0"] = nil, nil, nil
    camp.isInside, camp.ensureLootOverflowFloor = nil, nil
    utility.squareOccupyingObject, utility.squareObjects, utility.directInteractionAccess = occupier, nil, access
    navigation.selectInteraction = nil
end

local tool = item(101, false)
addWorld(source, tool)
local queued, job = Floor.audit(base)
check(queued and job.type == "sort_floor", "ground item queues a job")
local state = {}
local firstHandled, firstReason = Floor.update(actor, state, job)
check(firstReason == "floor_pickup_animation",
    "floor item gets a visible pickup: " .. tostring(firstReason))
check(select(2, Floor.update(actor, state, job)) == "floor_item_carried",
    "exact world item moves to carrier")
check(contains(inventory, tool) and tool.modData.LF_FloorSortJob == job.id,
    "carrier owns the claimed item")
state = {} -- runtime reset: the saved job target and native item still recover
check(select(2, Floor.update(actor, state, job)) == "floor_item_stored",
    "reload resumes exact delivery")
check(contains(storage, tool) and not contains(inventory, tool)
    and tool.modData.LF_FloorSortJob == nil, "verified delivery clears claim")
check(select(4, Floor.update(actor, state, job)) == true,
    "empty sorting floor completes the job")
table.remove(base.jobs, 1)

local rubbish = item(102, true)
addWorld(source, rubbish)
queued, job = Floor.audit(base)
check(queued, "trash queues a job")
state = {}
Floor.update(actor, state, job)
Floor.update(actor, state, job)
check(select(2, Floor.update(actor, state, job)) == "floor_item_discarded",
    "trash is physically dropped at the marked pile")
check(rubbish.worldItem and contains({ items = trash.worldItems }, rubbish.worldItem)
    and not contains(inventory, rubbish), "trash is not deleted")
table.remove(base.jobs, 1)

local waiting = item(103, false)
addWorld(source, waiting)
destinationEnabled = false
queued, job = Floor.audit(base)
check(queued, "unroutable item remains visible to audit")
state = {}
check(select(2, Floor.update(actor, state, job)) == "floor_item_waiting_storage",
    "missing category leaves item in place")
local _, reason, terminal = Floor.update(actor, state, job)
check(reason == "floor_storage_missing" and terminal == true
    and waiting.worldItem ~= nil and waiting.modData.LF_FloorSortJob == nil,
    "blocked job reports missing storage without taking item")
job.state, job.blocker = "blocked", reason
now = now + 31000
check(not Floor.retryReady(actor, job) and job.retryAt > now and job.assignedId == nil
    and waiting.worldItem ~= nil and waiting.modData.LF_FloorSortJob == nil,
    "an unchanged storage wait stays queued without reacquiring a worker or cargo")
now = job.retryAt
squares["10:10:0"] = nil
check(not Floor.retryReady(actor, job) and job.blocker == "floor_source_unloaded"
    and job.retryAt == now + 60000 and waiting.worldItem ~= nil,
    "an unloaded source remains queued and records its current prerequisite")
squares["10:10:0"] = source
destinationEnabled = true
now = job.retryAt
check(Floor.retryReady(actor, job) and waiting.worldItem ~= nil and job.assignedId == nil,
    "a loaded source with space is eligible without claiming the exact item")
state = {}
check(select(2, Floor.update(actor, state, job)) == "floor_pickup_animation"
    and select(2, Floor.update(actor, state, job)) == "floor_item_carried"
    and select(2, Floor.update(actor, state, job)) == "floor_item_stored"
    and contains(storage, waiting) and waiting.modData.LF_FloorSortJob == nil,
    "the resumed job starts at the verified item and completes its physical transfer")
table.remove(base.jobs, 1)

local borrowed = item(104, false)
addWorld(source, borrowed)
queued, job = Floor.audit(base)
state = {}
Floor.update(actor, state, job)
Floor.update(actor, state, job)
check(contains(inventory, borrowed), "cancellation test has carried cargo")
check(Floor.zoneInUse("zone:sorting") == true,
    "source zone is protected during transfer")
check(Floor.cancel(actor, job) == true, "cancel returns exact item")
check(borrowed.worldItem and not contains(inventory, borrowed)
    and not Floor.zoneInUse("zone:sorting"),
    "returned cargo is visible on original floor")
remove({ items = source.worldItems }, borrowed.worldItem)
borrowed.worldItem = nil
table.remove(base.jobs, 1)

local rerouted = item(105, false)
addWorld(source, rerouted)
alternateEnabled, firstRouteBlocked = true, true
queued, job = Floor.audit(base)
check(queued, "alternate destination test queues")
state = {}
Floor.update(actor, state, job)
Floor.update(actor, state, job)
check(select(2, Floor.update(actor, state, job)) == "floor_destination_changed",
    "inaccessible first shelf moves to second marked shelf")
check(select(2, Floor.update(actor, state, job)) == "floor_item_stored"
    and contains(alternateStorage, rerouted)
    and not contains(storage, rerouted),
    "alternate shelf receives the exact item")
table.remove(base.jobs, 1)
alternateEnabled, firstRouteBlocked = false, false

-- A shelf can have room but no usable approach. Keep the production floor
-- selector, then refuse the approach at the existing deposit boundary.
do
    local life, work = SC.BaseLife, SC.BaseWork
    local oldRows, oldDeposit = work.floorDestinations, work.depositToStorage
    work.floorDestinations = realBaseWork.floorDestinations
    life.isValuableItem = function() return false end
    life.foodStorageCategory = function(food) return food.preferred end
    life.foodDepositCategory = life.foodStorageCategory
    life.resolveContainer = function(row) return row.box end
    SC.GameplayUtil.itemType = function(food) return food:getFullType() end
    local function test(id, primary, failures, ordinary)
        local other = primary == "fresh_food" and "food" or "fresh_food"
        local order = { primary, other, "general" }
        local shelves, attempts = {}, {}
        for _, category in ipairs(order) do
            shelves[category] = { id = "shelf:" .. category, category = category, box = { items = {} } }
        end
        life.depositStorageRows = function(category) return { shelves[category] } end
        local food = item(id, false)
        food.preferred = primary
        function food:getCategory() return "Food" end
        function food:getFullType() return primary == "fresh_food" and "Base.Apple" or "Base.CannedCorn" end
        if not ordinary then Floor.noteTripDrop(food, primary) end
        addWorld(source, food)
        local accepted, task = Floor.audit(base)
        check(accepted, "food intake queues")
        local runtime = {}
        work.depositToStorage = function(worker, progress, row, box, carried, options)
            attempts[#attempts + 1] = row.category
            check(row == shelves[order[#attempts]] and box == row.box and carried == food,
                "food shelf order and exact item survive the failed approach")
            if #attempts <= failures then return false, "no_route" end
            return oldDeposit(worker, progress, row, box, carried, options)
        end
        Floor.update(actor, runtime, task)
        check(select(2, Floor.update(actor, runtime, task)) == "floor_item_carried"
            and contains(inventory, food), "exact food enters the carrier")
        if ordinary then
            local _, why, done = Floor.update(actor, runtime, task)
            check(done and why == "no_route" and #attempts == 1 and food.worldItem
                and contains({ items = source.worldItems }, food.worldItem)
                and not contains(inventory, food) and not food.modData.LF_FloorSortJob,
                "ordinary floor food returns to the floor after a failed dedicated approach")
            remove({ items = source.worldItems }, food.worldItem)
        else
            for index = 1, failures do
                check(select(2, Floor.update(actor, runtime, task)) == "floor_destination_changed"
                    and #attempts == index and contains(inventory, food)
                    and food.modData.LF_FloorSortJob == task.id,
                    "trip food must try the next shelf after blocked " .. order[index])
            end
            local target = shelves[order[failures + 1]].box
            check(select(2, Floor.update(actor, runtime, task)) == "floor_item_stored"
                and #attempts == failures + 1 and contains(target, food) and food.container == target
                and not contains(inventory, food) and not food.worldItem
                and not food.modData.LF_FloorSortJob and not food.modData.LF_TripFloorCategory,
                "trip food reaches the exact reachable shelf and clears both markers")
        end
        table.remove(base.jobs, 1)
    end
    test(81001, "fresh_food", 1)
    test(81002, "food", 1)
    test(81003, "fresh_food", 2)
    test(81004, "food", 2)
    test(81005, "fresh_food", 1, true)
    work.floorDestinations, work.depositToStorage = oldRows, oldDeposit
    life.isValuableItem, life.foodStorageCategory, life.foodDepositCategory = nil, nil, nil
    life.resolveContainer, life.depositStorageRows, SC.GameplayUtil.itemType = nil, nil, nil
end

-- Storage that disappears while the item is carried: the worker walks the
-- item back to its own floor tile before putting it down. dropItem places an
-- item on any tile at any distance, so without the walk it would jump there.
local shelf = square(15, 10)
squares["15:10:0"] = shelf
local stranded = item(106, false)
addWorld(source, stranded)
queued, job = Floor.audit(base)
check(queued, "carry-back test queues")
state = {}
Floor.update(actor, state, job)
Floor.update(actor, state, job)
check(contains(inventory, stranded), "carry-back test has carried cargo")
actor.x, actor.y = 15, 10
destinationEnabled = false
local walkedHandled, walkedReason, walkedTerminal = Floor.update(actor, state, job)
check(walkedHandled == true and walkedReason == "floor_storage_missing"
        and walkedTerminal == true and actor.x == 10 and actor.y == 10
        and stranded.worldItem ~= nil
        and contains({ items = source.worldItems }, stranded.worldItem)
        and not contains(inventory, stranded)
        and stranded.modData.LF_FloorSortJob == nil and job.target.floorCargo == nil,
    "an item with nowhere to go is walked back to its own tile: "
        .. tostring(walkedReason) .. " at " .. tostring(actor.x) .. "," .. tostring(actor.y))
remove({ items = source.worldItems }, stranded.worldItem)
stranded.worldItem = nil
table.remove(base.jobs, 1)
destinationEnabled = true

-- An interrupted worker puts the item down where it stands.
local interrupted = item(107, false)
addWorld(source, interrupted)
queued, job = Floor.audit(base)
check(queued, "interrupted-carry test queues")
state = {}
Floor.update(actor, state, job)
Floor.update(actor, state, job)
check(contains(inventory, interrupted), "interrupted carry has cargo")
actor.x, actor.y = 15, 10
check(Floor.cancel(actor, job) == true and interrupted.worldItem ~= nil
        and contains({ items = shelf.worldItems }, interrupted.worldItem)
        and not contains({ items = source.worldItems }, interrupted.worldItem)
        and job.target.floorCargo == nil,
    "a worker interrupted across the camp puts the item down at its own feet")
remove({ items = shelf.worldItems }, interrupted.worldItem)
interrupted.worldItem = nil
table.remove(base.jobs, 1)
actor.x, actor.y = 10, 10

-- A worker that is not yet restored keeps its claim; one gone for good
-- (dead or dismissed) releases it, so neither the job, the zone nor the camp
-- is held by cargo that can never be delivered or returned.
local lost = item(108, false)
addWorld(source, lost)
queued, job = Floor.audit(base)
check(queued, "lost test queues")
state = {}
Floor.update(actor, state, job)
Floor.update(actor, state, job)
check(contains(inventory, lost) and Floor.zoneInUse("zone:sorting") == true,
    "gone-worker test has carried cargo")
check(select(2, Floor.cancel(nil, job)) == "floor_worker_unavailable"
        and job.target.floorCargo ~= nil,
    "a worker not yet restored keeps its claim")
goneWorkers[actor.id] = true
check(Floor.zoneInUse("zone:sorting") == false,
    "cargo of a worker gone for good does not hold the zone")
check(Floor.cancel(nil, job) == true and job.target.floorCargo == nil
        and job.assignedId == nil,
    "cancelling the job of a worker gone for good succeeds")
goneWorkers[actor.id] = nil
table.remove(base.jobs, 1)

local orphaned = item(109, false)
addWorld(source, orphaned)
queued, job = Floor.audit(base)
check(queued, "orphaned test queues")
state = {}
Floor.update(actor, state, job)
Floor.update(actor, state, job)
check(contains(inventory, orphaned) and job.assignedId == actor.id,
    "orphaned-claim test has carried cargo")
goneWorkers[actor.id] = true
Floor.audit(base)
check(job.target.floorCargo == nil and job.assignedId == nil,
    "audit releases the claim of a worker gone for good")
goneWorkers[actor.id] = nil
table.remove(base.jobs, 1)

-- The player takes the item out of the carrier's inventory.
local taken = item(110, false)
addWorld(source, taken)
queued, job = Floor.audit(base)
check(queued, "taken test queues")
state = {}
Floor.update(actor, state, job)
Floor.update(actor, state, job)
check(contains(inventory, taken), "absent-cargo test has carried cargo")
remove(inventory, taken)
local absentHandled, absentReason, absentTerminal = Floor.update(actor, state, job)
check(absentHandled == true and absentReason == "floor_cargo_absent"
        and not absentTerminal and job.target.floorCargo == nil
        and Floor.zoneInUse("zone:sorting") == false,
    "cargo taken from the carrier releases the claim: " .. tostring(absentReason))

table.remove(base.jobs, 1)

-- A crowded carrier (loose rounds count one entry each) takes several updates
-- to read. Cargo it no longer has is still proven absent, and cancel reads the
-- whole inventory in one call. Before 0.26.62 such a miss never settled: the
-- job kept its claim, the zone stayed in use and the worker could not leave
-- base duty.
do
    local function crowd(amount)
        for index = 1, amount do
            local filler = item(5000 + index, false)
            filler.container = inventory
            table.insert(inventory.items, 1, filler)
        end
    end
    local function uncrowd()
        for index = #inventory.items, 1, -1 do
            local id = inventory.items[index].id
            if id >= 5000 and id <= 6100 then table.remove(inventory.items, index) end
        end
    end
    local function carry(id)
        local cargo = item(id, false)
        addWorld(source, cargo)
        local queuedNow, carriedJob = Floor.audit(base)
        check(queuedNow, "crowded carrier test " .. id .. " queues")
        local carrierState = {}
        Floor.update(actor, carrierState, carriedJob)
        Floor.update(actor, carrierState, carriedJob)
        check(contains(inventory, cargo) and carriedJob.target.floorCargo ~= nil,
            "crowded carrier test " .. id .. " has carried cargo")
        return cargo, carriedJob, carrierState
    end

    local lost, lostJob, lostState = carry(130)
    crowd(200)
    remove(inventory, lost)
    local reason, pending, blocked = nil, 0, false
    for _ = 1, 8 do
        local handled, why, terminal = Floor.update(actor, lostState, lostJob)
        reason = why
        if why ~= "floor_cargo_search_pending" then
            blocked = handled ~= true or terminal == true
            break
        end
        pending = pending + 1
    end
    check(pending > 0 and not blocked and reason == "floor_cargo_absent"
            and lostJob.target.floorCargo == nil
            and Floor.zoneInUse("zone:sorting") == false,
        "cargo gone from a crowded carrier is proven absent and releases the claim: "
            .. tostring(reason))
    table.remove(base.jobs, 1)
    uncrowd()

    local kept, keptJob = carry(131)
    crowd(200)
    local cancelledNow, cancelReason = Floor.cancel(actor, keptJob)
    check(cancelledNow == true and kept.worldItem ~= nil and not contains(inventory, kept)
            and keptJob.target.floorCargo == nil
            and Floor.zoneInUse("zone:sorting") == false,
        "one cancel finds cargo behind a crowd and puts it back on its tile: "
            .. tostring(cancelReason))
    remove({ items = source.worldItems }, kept.worldItem)
    kept.worldItem = nil
    table.remove(base.jobs, 1)
    uncrowd()

    local sealedCargo, sealedJob = carry(132)
    local sealedInside = {}
    local sealed = item(5999, false)
    sealed.getItemContainer = function() return sealedInside end
    sealed.container = inventory
    table.insert(inventory.items, 1, sealed)
    remove(inventory, sealedCargo)
    local leftDuty, leaveReason = Floor.cancelActor(actor)
    check(leftDuty == true and sealedJob.target.floorCargo == nil
            and Floor.zoneInUse("zone:sorting") == false,
        "cargo not found past an unreadable bag cannot hold the worker on duty: "
            .. tostring(leaveReason))
    table.remove(base.jobs, 1)
    uncrowd()

    -- An unaccounted cancellation can leave the exact item beyond the proof
    -- bound. The pending intake job is reused, so its next item's claim must
    -- not revive the old item's marker or hide that old item from intake.
    local abandoned, reusedJob = carry(133)
    crowd(1100)
    local released, releasedReason = Floor.cancel(actor, reusedJob)
    check(released == true and releasedReason == "floor_cargo_unaccounted"
            and contains(inventory, abandoned) and abandoned.worldItem == nil
            and reusedJob.target.floorCargo == nil and reusedJob.assignedId == nil,
        "unaccounted cancellation releases duty while preserving the hidden physical item")
    uncrowd()
    reusedJob.state, reusedJob.reservedBy = "pending", nil
    local nextCargo, nextState = item(134, false), {}
    addWorld(source, nextCargo)
    Floor.update(actor, nextState, reusedJob)
    Floor.update(actor, nextState, reusedJob)
    check(reusedJob.target.floorCargo ~= nil
            and reusedJob.target.floorCargo.itemId == nextCargo.id
            and contains(inventory, nextCargo) and contains(inventory, abandoned),
        "the same pending intake job collects a different exact item")
    check(realTransport.foreignProtected(nextCargo, actor) == true
            and realTransport.foreignProtected(abandoned, actor) == false,
        "reused job protects its current cargo without reviving an abandoned marker")
    check(select(2, Floor.update(actor, nextState, reusedJob)) == "floor_item_stored"
            and contains(storage, nextCargo) and contains(inventory, abandoned),
        "storing the new cargo leaves the abandoned physical item untouched")
    local dropped, abandonedWrapper = SC.GameplayUtil.dropItem(inventory, source, abandoned)
    check(dropped == true and abandoned.worldItem == abandonedWrapper,
        "the abandoned exact item can be put back onto the sorting floor")
    local retryState = {}
    check(select(2, Floor.update(actor, retryState, reusedJob)) == "floor_pickup_animation",
        "the same live job reclaims a stale-marked item instead of calling the floor empty")
    check(select(2, Floor.update(actor, retryState, reusedJob)) == "floor_item_carried"
            and reusedJob.target.floorCargo.itemId == abandoned.id
            and contains(inventory, abandoned)
            and SC.GameplayUtil.worldItemPresent(source, abandonedWrapper) == false,
        "re-intake keeps the original identity with one physical owner")
    check(select(2, Floor.update(actor, retryState, reusedJob)) == "floor_item_stored"
            and contains(storage, abandoned) and not contains(inventory, abandoned)
            and abandoned.modData.LF_FloorSortJob == nil,
        "recovered cargo reaches storage and releases its marker")
    table.remove(base.jobs, 1)
end

-- An item the worker has no room for is set aside like one with no storage.
-- Lighter items are still stored, and the job stays open with the reason
-- instead of completing and being queued again for the same item.
local anvil = item(111, false)
anvil.heavy = true
local hammer = item(112, false)
addWorld(source, anvil)
addWorld(source, hammer)
queued, job = Floor.audit(base)
check(queued, "heavy-item test queues")
state = {}
local heavyReasons, heavyCompleted, heavyTerminal = {}, false, nil
for _ = 1, 12 do
    local _, reason, terminal, completed = Floor.update(actor, state, job)
    heavyReasons[#heavyReasons + 1] = tostring(reason)
    if completed then heavyCompleted = true break end
    if terminal then heavyTerminal = reason break end
end
check(not heavyCompleted and heavyTerminal == "floor_worker_full"
        and contains(storage, hammer) and anvil.worldItem ~= nil
        and contains({ items = source.worldItems }, anvil.worldItem),
    "an item without room is set aside while lighter items are stored: "
        .. table.concat(heavyReasons, ","))

table.remove(base.jobs, 1)
remove({ items = source.worldItems }, anvil.worldItem)
anvil.worldItem = nil

-- The real storage helper used to bundle the fourth log before floor intake
-- could verify its identity. A consumptive bundle must run after settlement.
yardEnabled = true
local log = item(113, false)
addWorld(source, log)
local bundles = 0
SC.LogYard = {
    tile = function() return trash end,
    deposit = function(worker, candidate)
        return SC.GameplayUtil.dropItem(worker.inventory, trash, candidate)
    end,
    bundleAt = function(_, where)
        check(log.modData.LF_FloorSortJob == nil and job.target.floorCargo == nil,
            "log claim settles before a consumptive bundle")
        check(remove({ items = where.worldItems }, log.worldItem),
            "bundler consumes delivered exact log")
        log.worldItem = nil
        bundles = bundles + 1
        return true, "log_yard_bundled"
    end,
}
queued, job = Floor.audit(base)
check(queued, "log yard regression queues")
state = {}
Floor.update(actor, state, job)
check(select(2, Floor.update(actor, state, job)) == "floor_item_carried",
    "log yard regression picks up exact log")
actor.x, actor.y, actor.z = trash.x, trash.y, trash.z
check(select(2, Floor.update(actor, state, job)) == "floor_item_stored"
    and bundles == 1 and job.target.floorCargo == nil
    and not contains(inventory, log),
    "log bundle consumption cannot strand the floor delivery receipt")
table.remove(base.jobs, 1)
yardEnabled = false

-- Exercise the real scan policy: an empty bag reserves 256 of the 1024
-- entries, so the root tail can be unread even below the total scan limit.
local originalCall, originalItems = realUtil.call, realUtil.inventoryItems
realUtil.call = call
realUtil.inventoryItems = function(container, limit)
    local result = {}
    for index = 1, math.min(#container.items, limit) do
        result[#result + 1] = container.items[index]
    end
    return result
end
SC.GameplayUtil.inventoryItemsDeep = realUtil.inventoryItemsDeep
inventory.items = {}
for index = 1, 768 do inventory.items[index] = item(2000 + index, false) end
local emptyBag = { items = {} }
inventory.items[1].getItemContainer = function() return emptyBag end
inventory.items[1].container = inventory
local hidden = item(114, false)
inventory.items[769] = hidden
hidden.container = inventory
SC.BaseLife.enqueueJob({ type = "sort_floor", target = {
    zoneId = "zone:sorting", x = 10, y = 10, z = 0,
    floorCargo = { zoneId = "zone:sorting", itemId = hidden.id,
        x = 10, y = 10, z = 0 },
} })
job = base.jobs[#base.jobs]
job.assignedId, hidden.modData.LF_FloorSortJob = actor.id, job.id
local scanned = realUtil.inventoryItemsDeep(inventory, 1024, 16)
check(#scanned == 768, "real scan leaves the root tail unread with an empty bag")
local function deliverByUpdates(label)
    local pending = 0
    for _ = 1, 20 do
        local handled, reason, terminal = Floor.update(actor, {}, job)
        if reason == "floor_item_stored" then
            check(contains(storage, hidden) and job.target.floorCargo == nil,
                label .. " deposits the exact cargo")
            return pending
        end
        check(handled == true and reason == "floor_cargo_search_pending"
            and terminal ~= true and job.target.floorCargo ~= nil
            and hidden.modData.LF_FloorSortJob == job.id,
            label .. " keeps its lease and ownership while searching: " .. tostring(reason))
        pending = pending + 1
    end
    error("floor sort: " .. label .. " did not finish its bounded search")
end
check(deliverByUpdates("crowded root") > 0 and not contains(inventory, hidden),
    "root-tail cargo is found across updates without rearranging inventory")
table.remove(base.jobs, 1)
remove(storage, hidden)

-- The exact lookup follows nested bags, including a cycle, which the general
-- one-level inventory scanner cannot read.
local inner = { items = {} }
local nestedBag = item(115, false)
nestedBag.getItemContainer = function() return inner end
emptyBag.items = { nestedBag }
nestedBag.container = emptyBag
inventory.items = { item(116, false) }
inventory.items[1].getItemContainer = function() return emptyBag end
inventory.items[1].container = inventory
inner.items = { hidden }
hidden.container = inner
SC.BaseLife.enqueueJob({ type = "sort_floor", target = {
    zoneId = "zone:sorting", x = 10, y = 10, z = 0,
    floorCargo = { zoneId = "zone:sorting", itemId = hidden.id,
        x = 10, y = 10, z = 0 },
} })
job = base.jobs[#base.jobs]
job.assignedId, hidden.modData.LF_FloorSortJob = actor.id, job.id
local cyclicBag = item(119, false)
cyclicBag.container = inner
cyclicBag.getItemContainer = function() return emptyBag end
inner.items = { cyclicBag, hidden }
deliverByUpdates("nested bag with cycle")
check(not contains(inner, hidden),
    "nested exact cargo transfers to the root and is delivered without rearranging bags")
table.remove(base.jobs, 1)
remove(storage, hidden)

-- A crowded root leaves only the reserved 256 slots for its first bag in the
-- general scan. The exact cursor eventually reads beyond that bag slice too.
inventory.items, emptyBag.items = {}, {}
for index = 1, 768 do inventory.items[index] = item(3000 + index, false) end
inventory.items[1].getItemContainer = function() return emptyBag end
inventory.items[1].container = inventory
for index = 1, 256 do emptyBag.items[index] = item(4000 + index, false) end
emptyBag.items[257], hidden.container = hidden, emptyBag
SC.BaseLife.enqueueJob({ type = "sort_floor", target = {
    zoneId = "zone:sorting", x = 10, y = 10, z = 0,
    floorCargo = { zoneId = "zone:sorting", itemId = hidden.id,
        x = 10, y = 10, z = 0 },
} })
job = base.jobs[#base.jobs]
job.assignedId, hidden.modData.LF_FloorSortJob = actor.id, job.id
check(deliverByUpdates("crowded bag") > 0 and not contains(emptyBag, hidden),
    "bag-tail cargo is delivered across updates without rearranging its contents")
table.remove(base.jobs, 1)
realUtil.call, realUtil.inventoryItems = originalCall, originalItems
SC.GameplayUtil.inventoryItemsDeep = function(container) return container.items end

-- Cancel a selected floor item before pickup, then assign another zone to
-- the same worker. Its cached candidate and native movement belong to A.
local otherSource = square(20, 10)
squares["20:10:0"] = otherSource
base.zones[#base.zones + 1] = { id = "zone:other", kind = "sorting_floor",
    x1 = 20, x2 = 20, y1 = 10, y2 = 10, z = 0 }
local firstSelection, secondSelection = item(117, false), item(118, false)
addWorld(source, firstSelection)
addWorld(otherSource, secondSelection)
local selectedForVisual, navigationCancels = nil, 0
SC.GameplayUtil.resolveActor = function() return actor end
SC.GameplayUtil.characterStatValue = function() return 0 end
SC.GameplayUtil.move = function(_, _, intent)
    selectedForVisual = intent.item
    return true
end
SC.Navigation.cancel = function()
    navigationCancels = navigationCancels + 1
    return true
end
SC.NativeActions.visualStatus = function() return "active" end
SC.BaseLife.resident = function() return { duty = true, role = "quartermaster" } end
SC.BaseLife.restriction = function() return nil end
SC.BaseLife.jobFor = function() return job end
SC.BaseLife.outdoorNightRestricted = function() return false end
SC.BaseLife.isInside = function() return true end
SC.BaseLife.guardStatus = function() return false end
SC.BaseLife.touchJob = function() return true end
SC.Downtime, SC.Fishing, SC.Production, SC.BaseWatch = nil, nil, nil, nil
queued, job = Floor.audit(base)
check(queued, "cancellation regression queues first zone")
job.reservedBy, job.state = actor.id, "reserved"
check(select(2, realBaseWork.update(actor)) == "floor_pickup_animation"
    and selectedForVisual == firstSelection,
    "first floor job owns its selected candidate")
local priorCancels = navigationCancels
check(realBaseWork.cancelJob(job.id, actor.id) == true
    and navigationCancels > priorCancels,
    "cancelling selected floor work stops its navigation")
table.remove(base.jobs, 1)
SC.BaseLife.enqueueJob({ type = "sort_floor", target = {
    zoneId = "zone:other", x = 20, y = 10, z = 0 } })
job = base.jobs[#base.jobs]
job.reservedBy, job.state = actor.id, "reserved"
check(select(2, realBaseWork.update(actor)) == "floor_pickup_animation"
    and selectedForVisual == secondSelection,
    "replacement floor job selects from its own zone")

check(realBaseWork.cancelJob(job.id, actor.id) == true,
    "ownership regressions start with no retained pickup")
base.jobs, source.worldItems, otherSource.worldItems, inventory.items = {}, {}, {}, {}
local currentVisual, visualSerial, visualCancels = nil, 0, 0
local canCancelVisual, scavengeOwner, handoffAllowed = true, false, true
SC.NativeActions.visualToken = function() return currentVisual end
SC.NativeActions.visualStatus = function()
    return currentVisual and currentVisual.status or "none"
end
SC.NativeActions.cancelVisualOwned = function(_, token)
    if currentVisual ~= token then return true, "visual_no_longer_owned" end
    if not canCancelVisual then return false, "cancel_pending" end
    visualCancels = visualCancels + 1
    currentVisual = nil
    return true
end
SC.GameplayUtil.move = function(_, _, intent)
    check(not scavengeOwner, "scavenge owner is released before floor animation")
    visualSerial = visualSerial + 1
    currentVisual = { serial = visualSerial, status = "active" }
    return true
end
local function queueVisualItem(id)
    base.jobs, source.worldItems = {}, {}
    actor.x, actor.y, actor.z = source.x, source.y, source.z
    local candidate = item(id, false)
    addWorld(source, candidate)
    local accepted, nextJob
    for _ = 1, 3 do
        accepted, nextJob = Floor.audit(base)
        if accepted then break end
    end
    check(accepted, "visual ownership fixture queues its item")
    job = nextJob
    job.reservedBy, job.state = actor.id, "reserved"
    return candidate, {}
end
local timedOut, timedState = queueVisualItem(120)
check(select(2, Floor.update(actor, timedState, job)) == "floor_pickup_animation",
    "timeout fixture starts a tracked floor visual")
local timedToken = currentVisual
now = now + 13000
canCancelVisual = false
local pendingHandled, pendingReason, pendingTerminal = Floor.update(actor, timedState, job)
check(pendingHandled == true and pendingReason == "cancel_pending"
    and pendingTerminal ~= true and currentVisual == timedToken
    and timedOut.worldItem ~= nil,
    "a pending native cancellation keeps the pickup owned and retryable")
canCancelVisual = true
local _, timedReason, timedTerminal = Floor.update(actor, timedState, job)
check(timedReason == "floor_pickup_animation_failed" and timedTerminal == true
    and currentVisual == nil and timedOut.worldItem ~= nil,
    "a timed-out floor pickup cancels its exact native visual before blocking")
check(select(2, Floor.update(actor, timedState, job)) == "floor_pickup_animation"
    and currentVisual ~= timedToken,
    "retry starts a fresh pickup after the old native visual was settled")
currentVisual.status = "completed"
check(select(2, Floor.update(actor, timedState, job)) == "floor_item_carried"
    and select(2, Floor.update(actor, timedState, job)) == "floor_item_stored",
    "fresh retry verifies and deposits the exact item")

do
    SC.NativeActions.activityStatus = function()
        return currentVisual and "active" or "none"
    end
    SC.NativeActions.visualCompleted = function(worker, token, action)
        return token.character == worker and token.actionName == action and token.scCompleted == true
    end
    local expired, expiredState = queueVisualItem(123)
    check(select(2, Floor.update(actor, expiredState, job)) == "floor_pickup_animation",
        "the expired completion fixture owns its original floor visual")
    currentVisual.character, currentVisual.actionName = actor, "loot_container"
    currentVisual.scCompleted = true
    currentVisual = nil
    local completedStarts = visualSerial
    check(select(2, Floor.update(actor, expiredState, job)) == "floor_item_carried"
        and visualSerial == completedStarts and contains(inventory, expired),
        "a completed pickup can commit after its exact native record expires")
    check(select(2, Floor.update(actor, expiredState, job)) == "floor_item_stored",
        "the expired completion moves its exact item once")

    local lost, lostState = queueVisualItem(124)
    Floor.update(actor, lostState, job)
    currentVisual = nil
    local waiting, why, terminal = Floor.update(actor, lostState, job)
    check(waiting and why == "floor_pickup_animation" and not terminal and lost.worldItem ~= nil,
        "an idle worker with a lost unfinished pickup gets one fresh attempt")
    check(select(2, Floor.update(actor, lostState, job)) == "floor_pickup_animation" and currentVisual,
        "the retry starts a new owned visual before taking the item")
    currentVisual = nil
    local _, lateReason, lateTerminal = Floor.update(actor, lostState, job)
    check(lateReason == "floor_pickup_animation_replaced" and lateTerminal and lost.worldItem ~= nil,
        "repeated loss terminates the attempt and leaves the exact item on the floor")
end

local replaced, replacedState = queueVisualItem(121)
Floor.update(actor, replacedState, job)
local oldToken = currentVisual
local foreignToken = { serial = "newer-job", status = "active" }
currentVisual = foreignToken
check(Floor.pause(actor, job, "old_job_blocked") == true
    and currentVisual == foreignToken and oldToken ~= currentVisual
    and replaced.worldItem ~= nil,
    "an old floor job never cancels another job's replacement visual")
currentVisual = nil

do
    local pausedItem, pausedState = queueVisualItem(127)
    check(select(2, Floor.update(actor, pausedState, job)) == "floor_pickup_animation",
        "floor lease pause fixture owns a pickup visual")
    local pausedToken = currentVisual
    local roleId = actor.id
    local renamed = roleId .. ":old"
    check(Floor.pauseJob(job, renamed, "different_worker") == true
        and currentVisual == pausedToken, "floor lease pause ignores a different worker")
    check(Floor.pauseJob({ id = "job:older" }, roleId, "different_job") == true
        and currentVisual == pausedToken, "floor lease pause ignores a different job")
    canCancelVisual = false
    local paused, pauseReason = Floor.pauseJob(job, roleId, "test_release")
    check(paused == false and pauseReason == "cancel_pending"
        and Floor.pendingPickup(actor) == job.id and currentVisual == pausedToken,
        "floor lease pause keeps its exact visual when vanilla refuses cancellation")
    canCancelVisual = true
    check(Floor.pauseJob(job, roleId, "test_release") == true
        and Floor.pendingPickup(actor) == nil and currentVisual == nil and pausedItem.worldItem ~= nil,
        "floor lease pause stops the original token without taking the ground item")
    check(select(2, Floor.update(actor, pausedState, job)) == "floor_pickup_animation"
        and currentVisual ~= pausedToken, "reclaimed floor work starts a fresh pickup")
    currentVisual.status = "completed"
    check(select(2, Floor.update(actor, pausedState, job)) == "floor_item_carried",
        "reclaimed floor pickup carries its original item")
    local exactCargo = job.target.floorCargo
    check(Floor.pauseJob(job, roleId, "test_release_carrying") == true
        and job.target.floorCargo == exactCargo and contains(inventory, pausedItem)
        and pausedItem.modData.LF_FloorSortJob == job.id,
        "floor lease pause never drops or unmarks exact carried cargo")
    check(select(2, Floor.update(actor, pausedState, job)) == "floor_item_stored"
        and contains(storage, pausedItem), "resumed floor work deposits the same exact item")
end

-- A base job first releases an opportunistic scavenger's owner. If release
-- must wait, it keeps the job lease instead of consuming a failed attempt.
local handoffCalls, leaseTouches, blocks = 0, 0, {}
SC.Encounter = { cancelScavenge = function()
    handoffCalls = handoffCalls + 1
    if not handoffAllowed then return false, "scavenge_handoff_pending" end
    scavengeOwner = false
    return true
end }
SC.BaseLife.touchJob = function() leaseTouches = leaseTouches + 1 return true end
SC.BaseLife.blockJob = function(_, _, why)
    blocks[#blocks + 1] = why
    return true
end
local blockedItem = queueVisualItem(122)
scavengeOwner, handoffAllowed = true, false
local waiting, waitingReason = realBaseWork.update(actor)
check(waiting == true and waitingReason == "scavenge_handoff_pending"
    and leaseTouches > 0 and #blocks == 0 and currentVisual == nil,
    "a pending scavenge handoff does not block the floor job")
handoffAllowed = true
check(select(2, realBaseWork.update(actor)) == "floor_pickup_animation"
    and handoffCalls >= 2 and not scavengeOwner,
    "base work starts after the scavenge owner releases")
local blockedToken = currentVisual
local normalRequest = SC.Navigation.requestAny
actor.x, actor.y = 15, 10
local routeRequests = 0
SC.Navigation.requestAny = function()
    routeRequests = routeRequests + 1
    return false, "movement_rejected"
end
canCancelVisual = false
check(select(2, realBaseWork.update(actor)) == "cancel_pending"
    and routeRequests == 0 and currentVisual == blockedToken,
    "displacement waits for the exact loot action to settle before any movement request")
canCancelVisual = true
check(select(2, realBaseWork.update(actor)) == "floor_pickup_reapproach"
    and routeRequests == 0 and currentVisual == nil and blockedItem.worldItem ~= nil,
    "an out-of-reach pickup cancels its own pose without touching the item")
realBaseWork.update(actor)
check(#blocks == 1 and blocks[1] == "movement_rejected" and routeRequests == 1
    and currentVisual == nil and blockedItem.worldItem ~= nil,
    "a route can fail normally after its old pose has been released")
actor.x, actor.y = source.x, source.y
SC.Navigation.requestAny = normalRequest
check(select(2, realBaseWork.update(actor)) == "floor_pickup_animation"
    and currentVisual ~= blockedToken and #blocks == 1,
    "blocked floor work retries with a fresh visual and no phantom owner")
check(realBaseWork.cancelJob(job.id, actor.id) == true and currentVisual == nil
    and visualCancels >= 4,
    "the final floor job releases its exact visual")

do
    local beside = square(source.x, source.y + 1)
    local alternate = square(source.x + 1, source.y)
    local reachable = true
    source.occupied = true
    SC.GameplayUtil.directInteractionAccess = function(worker, target)
        check(target == source, "pickup access is measured from the floor item square")
        return reachable and SC.GameplayUtil.sameSquare(worker, beside), { alternate }
    end
    SC.Navigation.requestAny = function(_, targets, _, intent)
        check(#targets == 1 and targets[1] == alternate and intent.requireSameSquare,
            "an occupied source tile is approached from a clear side")
        return true, "path_searching"
    end
    local adjacent, adjacentState = queueVisualItem(125)
    actor.x, actor.y = beside.x, beside.y
    reachable = false
    check(select(2, Floor.update(actor, adjacentState, job)) == "path_searching"
        and currentVisual == nil and adjacent.worldItem ~= nil,
        "a nearby tile across a blocked edge does not grant pickup access")
    reachable = true
    check(select(2, Floor.update(actor, adjacentState, job)) == "floor_pickup_animation",
        "a reachable neighboring tile starts pickup without standing on the furniture")
    currentVisual.status = "completed"
    check(select(2, Floor.update(actor, adjacentState, job)) == "floor_item_carried"
        and contains(inventory, adjacent),
        "an accessible neighboring tile can complete the exact pickup")
    check(select(2, Floor.update(actor, adjacentState, job)) == "floor_item_stored",
        "the adjacent pickup delivers the item to storage")

    local returned, returnState = queueVisualItem(126)
    squares["10:11:0"] = beside
    actor.x, actor.y = beside.x, beside.y
    Floor.update(actor, returnState, job)
    currentVisual.status = "completed"
    check(select(2, Floor.update(actor, returnState, job)) == "floor_item_carried",
        "the return test starts with cargo picked up from the neighboring tile")
    reachable = false
    check(Floor.cancel(actor, job) == true and returned.worldItem
        and returned.worldItem.square == beside and not contains(inventory, returned),
        "a newly blocked edge returns the exact cargo at the worker's feet")
    squares["10:11:0"] = nil
    source.occupied = nil
    SC.GameplayUtil.directInteractionAccess = function() return false, {} end
    SC.Navigation.requestAny = normalRequest
end

SC_TEST_REPORT = "FLOOR_SORT_PASS pickup=verified reload=verified trash=physical blocked=reported cancel=returned alternate=verified carryback=walked interrupted=feet gone=released absent=released heavy=deferred log_bundle=settled cancel_selection=cleared crowded=root_and_bag_delivered nested=delivered visual_timeout=settled visual_replacement=preserved handoff=leased pickup_range=reachable_side moved_visual=settled_before_route"

-- Real floor controller: a stack takes one trip and keeps every native ID.
base.jobs,source.worldItems,inventory.items,storage.items={},{},{},{}
actor.x,actor.y=source.x,source.y
SC.GameplayUtil.itemType=function(i) return i.kind or "Base.Test" end
SC.GameplayUtil.itemWeight=function(i) return i.weight or .01 end
SC.GameplayUtil.inventoryLoad=function() return #inventory.items*.01,50 end
SC.GameplayUtil.carryLoad=function() return #inventory.items*.01,12 end
SC.GameplayUtil.carryCapacity=function() return 12 end
SC.GameplayUtil.move=function() return true end
SC.NativeActions.visualStatus=function() return "completed" end
SC.NativeActions.visualToken=nil
SC.NativeActions.clearVisual=function() return true end
SC.NativeActions.cancelVisual=function() return true end
SC.WorkTransport={foreignProtected=function() return false end,hasRoom=function() return true end}
local stackPoses,stackFast=0,0
SC.BaseWork={choreReserved=function() return false end,
    floorDestinations=function() return {{destination={id="storage:stack"},container=storage}},"valuables" end,
    depositToStorage=function(_,_,_,container,candidate)
        stackPoses=stackPoses+1;return SC.GameplayUtil.transferItemVerified(inventory,container,candidate) and true,"base_supply_returned"
    end,
    depositStackItem=function(_,_,container,candidate)
        stackFast=stackFast+1;return SC.GameplayUtil.transferItemVerified(inventory,container,candidate)
    end}
local function floorMoney(id)
    local value=item(id,false);value.kind="Base.Money";value.weight=.01
    function value:getCondition() return 10 end
    function value:getDisplayName() return "Money" end
    function value:CanStack() return false end
    return value
end
local function prepareStack(n)
    base.jobs={};source.worldItems={};inventory.items={};storage.items={}
    for index=1,n do addWorld(source,floorMoney(10000+index)) end
    SC.BaseLife.enqueueJob({type="sort_floor",target={zoneId="zone:sorting",x=10,y=10,z=0}})
    local current=base.jobs[1];current.reservedBy=actor.id
    local runtime={}
    for _=1,5 do
        local _,why=Floor.update(actor,runtime,current);current.lastTestReason=why
        if #inventory.items>0 then break end
    end
    return current
end
local stackJob=prepareStack(20)
check(#inventory.items==20 and #source.worldItems==0 and #stackJob.target.floorStack.ids==20,
    "one floor pickup collects twenty same-tile identities without creating items: "..#inventory.items.."/"..#source.worldItems.." "..tostring(stackJob.lastTestReason))
for _,value in ipairs(inventory.items) do
    check(realTransport.isCargoProtected(value,actor),"every floor stack member is protected before it becomes the primary claim")
end
Floor.update(actor,{},stackJob)
check(#storage.items==20 and #inventory.items==0 and stackPoses==1 and stackFast==19,
    "floor stack delivers in one trip and shares one deposit pose")
for _,value in ipairs(storage.items) do check(value.modData.LF_FloorSortJob==nil,"floor delivery releases every marker") end
stackJob=prepareStack(7)
check(Floor.cancel(actor,stackJob) and #inventory.items==0 and #source.worldItems==7
    and stackJob.target.floorCargo==nil and stackJob.target.floorStack==nil,
    "floor cancellation physically returns the entire stack and clears all claims")
stackJob=prepareStack(7)
stackJob.target=SC.StableValue.copyStrict(stackJob.target,{maxDepth=3,maxEntries=96})
FLOOR_STACK_TEST={resume=function()
    Floor.update(actor,{},stackJob)
    check(#storage.items==7 and #inventory.items==0 and stackJob.target.floorStack==nil,
        "floor stack survives saved-target normalization and a fresh floor controller")
    SC_TEST_REPORT=SC_TEST_REPORT.." floor_stack=20_native_ids floor_stack_reload=verified floor_stack_cancel=verified"
end}
