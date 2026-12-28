-- SPDX-License-Identifier: MIT
SC_TEST_NATIVE_STARTERS.apply("VehicleRefuel")
local SC, T = LivingFellows, SC_REFUEL_TEST
local Refuel = SC.VehicleRefuel
local checks = 0
local function check(value, message)
    checks = checks + 1
    assert(value, "vehicle refuel check " .. checks .. ": " .. message)
end
local function update(job)
    return Refuel.update(T.actor, {}, job)
end

local mixed = T.item(1, 10, true)
T.storage.container.items = { mixed }
local mixedReason = select(2, Refuel.queue(T.car.id, true))
check(Refuel.gasAmount(mixed) == 0 and mixedReason == "base_gasoline_missing",
    "mixed fuel is never placed into a car: " .. tostring(mixedReason))
local memorialFuel = T.item(2, 10)
T.memorial.container.items = { memorialFuel }
check(select(2, Refuel.queue(T.car.id, true)) == "base_gasoline_missing",
    "memorial stock is excluded")
local can = T.item(3, 12)
T.storage.container.items = { can }
T.storage.reserve = 1
check(select(2, Refuel.queue(T.car.id, true)) == "base_gasoline_missing",
    "marked reserve cannot be borrowed")
T.storage.reserve = 0

T.part.current = 30
check(select(2, Refuel.queue(T.car.id, false)) ==
    "car_above_auto_refuel_threshold", "automatic threshold is below half")
local queued, manual = Refuel.queue(T.car.id, true)
check(queued and manual.priority == 5 and manual.target.manual == true,
    "manual order works above the automatic threshold")
T.base.jobs = {}
T.part.current = 20
check(Refuel.audit() == true and #T.base.jobs == 1,
    "automatic audit queues one parked car below half")
local job = T.base.jobs[1]
check(job.priority == 2 and job.target.manual == false,
    "automatic work remains an ordinary base chore")
check(Refuel.queue(T.car.id, true) == true and job.priority == 5
    and job.target.manual == true and #T.base.jobs == 1,
    "manual command upgrades the existing chore")

do
    T.car.unloaded = true
    local active, why, blocked, complete = update(job)
    check(not active and blocked and not complete and why == "car_unloaded"
        and job.target.stageStartedAt == nil and not SC.BaseFuel.reserved(can)
        and T.storage.container.items[1] == can,
        "a missing car waits before reserving or withdrawing fuel")
    T.car.unloaded, T.storage.approaching = false, true
    update(job)
    check(SC.BaseFuel.reserved(can) and T.storage.container.items[1] == can,
        "the approaching worker has reserved the exact can on its shelf")
    T.car.unloaded, T.storage.approaching = true, false
    update(job)
    check(job.target.stage == "returning" and T.storage.container.items[1] == can
        and SC.BaseFuel.reserved(can), "a vanished car prevents a pending fuel withdrawal")
    job.target.finishReason = "car_identity_unavailable" -- pre-update return reason
    active, why, blocked, complete = update(job)
    check(not active and blocked and not complete and why == "car_unloaded"
        and can.data.LF_RefuelJobId == nil and job.target.itemId == nil,
        "the verified shelf releases its fuel reservation before waiting")

    T.car.unloaded = false
    update(job)
    T.car.unloaded = true
    update(job)
    check(job.target.stage == "returning" and job.target.finishReason == "car_unloaded"
        and T.actor.inventory.items[1] == can and SC.BaseFuel.reserved(can)
        and not T.nativeActive(), "a vanished car sends the exact borrowed can home before pouring")
    T.resetNative()
    job = T.restoreBorrower(job, can)
    local shelf = T.storage.container
    T.storage.container = nil
    active, why, blocked, complete = update(job)
    check(not active and blocked and not complete and why == "base_storage_unloaded"
        and SC.BaseFuel.reserved(can) and not Refuel.releaseAffinity(T.actor, job),
        "an unloaded shelf retains the restored fuel receipt and worker")
    T.storage.container = shelf
    active, why, blocked, complete = update(job)
    check(not active and blocked and not complete and why == "car_unloaded"
        and job.target.stage == nil and job.target.finishReason == nil
        and T.storage.container.items[1] == can and #T.actor.inventory.items == 0
        and can.data.LF_RefuelJobId == nil and Refuel.releaseAffinity(T.actor, job)
        and T.part.current == 20 and can.fluid.amount == 12,
        "a restored pre-pour return frees the worker and keeps the refuel job waiting")
    T.car.unloaded = false
end

local working, reason = update(job)
check(working and reason == "car_refuel_can_carried"
    and T.actor.inventory.items[1] == can
    and can.data.LF_RefuelJobId == job.id
    and job.target.sourceStorageId == T.storage.id,
    "the exact saved can moves to the worker")
check(Refuel.releaseAffinity(T.actor, job) == false,
    "a carrying worker cannot lose the receipt to another worker")
check(Refuel.canContinue(T.actor, T.car, T.part, can, job.id) == true,
    "native work is valid at the fuel-side square")
T.clock(T.clock() + 90001)
working, reason = update(job)
check(not working and reason == "car_refuel_carrying_timeout"
    and job.target.stageStartedAt == nil
    and T.actor.inventory.items[1] == can
    and can.data.LF_RefuelJobId == job.id,
    "a timed-out carrying attempt retains its exact can and renews on retry")
T.clock(T.clock() + 200000)
local savedPosition, savedGrid, savedNavigation = SC.GameplayUtil.position,
    SC.GameplayUtil.gridSquare, SC.Navigation.requestAny
local actorX, actorY = 13.5, 10.5
SC.GameplayUtil.position = function(value)
    if value == T.actor then return actorX, actorY, 0 end
    return savedPosition(value)
end
SC.GameplayUtil.gridSquare = function(x, y, z)
    return { x = x, y = y, z = z }
end
SC.Navigation.requestAny = function(_, goals, _, intent)
    check(#goals > 0 and intent.arrivalDistance == 0.15,
        "fuel navigation uses precise terminal arrival")
    for _, goal in ipairs(goals) do
        local centreX, centreY = goal.x + 0.5, goal.y + 0.5
        check(math.sqrt((centreX - 10) ^ 2 + (centreY - 10) ^ 2)
            + intent.arrivalDistance <= 1.600001,
            "every accepted terminal goal lies within fuel range")
    end
    actorX, actorY = goals[1].x + 0.5, goals[1].y + 0.5
    return true, "arrived"
end
working, reason = update(job)
check(working and reason == "arrived"
    and Refuel.atFuelSide(T.actor, T.car, T.part) == true,
    "a worker outside fuel range reaches a usable fuel-side goal")
local savedReach=SC.BaseLife.withinWorkReach
SC.BaseLife.withinWorkReach=function() return false end
local remoteTargets=Refuel.physicalTargets(T.actor,T.car,T.part)
check(#remoteTargets>0 and Refuel.physicalAccess(T.actor,T.car,T.part)==true
        and Refuel.atFuelSide(T.actor,T.car,T.part)==false,
    "station refuelling reuses safe inlet goals without granting camp chore access")
for _,goal in ipairs(remoteTargets) do
    check(math.sqrt((goal.x+0.5-10)^2+(goal.y+0.5-10)^2)+0.15<=1.600001,
        "remote inlet goals retain the movement stopping margin")
end
SC.BaseLife.withinWorkReach=savedReach
SC.GameplayUtil.position, SC.GameplayUtil.gridSquare, SC.Navigation.requestAny =
    savedPosition, savedGrid, savedNavigation
working, reason = update(job)
check(working and reason == "car_refuel_action_started" and T.nativeActive(),
    "the worker starts one native fueling action")
T.finishAction(12)
working, reason = update(job)
check(working and reason == "car_refuel_verified" and T.part.current == 32
    and can.fluid.amount == 0 and job.target.stage == "returning",
    "tank gain and can loss must agree before return")
T.clock(T.clock() + 90001)
working, reason = update(job)
check(not working and reason == "car_refuel_returning_timeout"
    and job.target.stageStartedAt == nil and T.actor.inventory.items[1] == can,
    "a timed-out return retains the same can")
T.clock(T.clock() + 200000)
T.deferReturn(true)
working, reason = update(job)
check(working and reason == "approaching_base_storage"
    and can.data.LF_RefuelJobId == job.id,
    "accepted return approach keeps ownership")
T.deferReturn(false)
T.rejectReturn(true)
working, reason, _, done = update(job)
check(working and done and reason == "car_refuel_fuel_exhausted"
    and T.storage.container.items[1] == can
    and #T.actor.inventory.items == 0
    and can.data.LF_RefuelJobId == nil,
    "a rejected storage pose still returns the exact can from a verified use square")
T.rejectReturn(false)

T.base.jobs = {}
can.fluid.amount = 10
T.part.current = 15
local again, interrupted = Refuel.queue(T.car.id, true)
check(again, "second order can start")
update(interrupted)
update(interrupted)
T.finishAction(4)
T.resetNative() -- a load loses transient native action state
working, reason = update(interrupted)
check(working and reason == "car_refuel_verified"
    and interrupted.target.stage == "returning",
    "saved readings reconcile partial fuel after reload")
check(Refuel.cancel(T.actor, interrupted) == true
    and T.storage.container.items[1] == can
    and can.fluid.amount == 6 and T.part.current == 19
    and can.data.LF_RefuelJobId == nil,
    "cancellation returns the same partially used can without duplication")

T.base.jobs = {}
can.fluid.amount = 10
T.part.current = 10
local third, uncertain = Refuel.queue(T.car.id, true)
check(third, "uncertain case queues")
update(uncertain)
update(uncertain)
T.finishAction(4)
T.part.current = 18 -- an unexplained tank change cannot be claimed as ours
working, reason, done = update(uncertain)
check(working and not done and reason == "car_refuel_returning_can"
    and uncertain.target.stage == "returning"
    and uncertain.target.finishReason == "car_refuel_conservation_uncertain"
    and T.actor.inventory.items[1] == can and not T.nativeActive(),
    "an uncertain reading takes the can home instead of pouring again or retrying hourly")
local function stored(item)
    for _, value in ipairs(T.storage.container.items) do
        if value == item then return true end
    end
    return false
end
local finished
working, reason, _, finished = update(uncertain)
check(working and finished and reason == "car_refuel_conservation_uncertain"
    and stored(can) and can.data.LF_RefuelJobId == nil and T.part.current == 18,
    "the job ends, reporting the uncertain reading, once the can is home")

do
    T.base.jobs = {}
    local _, started = Refuel.queue(T.car.id, true)
    update(started)
    update(started)
    T.finishAction(1)
    T.resetNative()
    T.car.unloaded = true
    update(started)
    local active, why, blocked, complete = update(started)
    check(active and not blocked and complete and why == "car_refuel_receipt_unreadable"
        and stored(can) and not SC.BaseFuel.reserved(can)
        and can.fluid.amount == 5 and T.part.current == 19,
        "a car lost after a pour never authorizes a second pour")
    T.car.unloaded = false
    T.base.jobs = {}
    local _, verified = Refuel.queue(T.car.id, true)
    update(verified)
    update(verified)
    T.finishAction(1)
    update(verified)
    T.car.unloaded = true
    active, why, blocked, complete = update(verified)
    check(active and not blocked and complete and why == "car_identity_unavailable"
        and stored(can) and not SC.BaseFuel.reserved(can)
        and can.fluid.amount == 4 and T.part.current == 20,
        "a car lost after a verified pour does not restart the completed work")
    T.car.unloaded = false
end

for _, phase in ipairs({ "refueling", "uncertain", "verified" }) do
    local lost, spare = T.item(71, 8), T.item(72, 9)
    T.base.jobs, T.storage.container.items = {}, { lost, spare }
    local _, row = Refuel.queue(T.car.id, true)
    update(row)
    update(row)
    T.finishAction(1)
    if phase == "verified" then update(row) end
    T.car.unloaded = true
    if phase == "uncertain" then update(row) end
    T.actor.inventory.items = {} -- the player took the partially used can
    local shelf = T.storage.container
    T.storage.container = nil
    local active, why, blocked, complete = update(row)
    check(not active and blocked and not complete and why == "base_storage_unloaded"
        and row.target.itemId == lost.id, "a missing shelf cannot settle a lost pour")
    T.storage.container = shelf
    T.actor.inventory.unreadable = true
    active, why, blocked, complete = update(row)
    check(not active and blocked and not complete and why == "car_refuel_can_owner_uncertain"
        and not Refuel.releaseAffinity(T.actor, row) and row.target.itemId == lost.id,
        "an unreadable borrower cannot settle a lost pour")
    T.actor.inventory.unreadable = nil
    local bag = T.item(73, 0)
    bag.nested = { items = { lost }, getItems = T.getItems }
    T.actor.inventory.items = { bag }
    active, why, blocked, complete = update(row)
    check(not active and blocked and not complete and why == "car_refuel_can_owner_uncertain"
        and row.target.itemId == lost.id, "a nested can prevents proof of a lost pour")
    bag.nested, bag.className = nil, "InventoryContainer"
    active, why, blocked, complete = update(row)
    check(not active and blocked and not complete and why == "car_refuel_can_owner_uncertain"
        and row.target.itemId == lost.id, "an unreadable bag cannot settle a lost pour")
    local unmarked = T.item(74, 0)
    function unmarked:hasModData() return false end
    local modData, reads = SC.GameplayUtil.modData, 0
    SC.GameplayUtil.modData = function(item)
        if item == unmarked then reads = reads + 1 end
        return modData(item)
    end
    T.actor.inventory.items = { unmarked }
    local absent = SC.BaseFuel.vehicleSupplyLost(T.actor, row, SC.BaseFuel.MARKER)
    SC.GameplayUtil.modData = modData
    check(absent and reads == 0, "a loss check skips metadata on an unmarked item")
    T.actor.inventory.items = {}
    active, why, blocked, complete = update(row)
    check(active and complete and not blocked and why == "car_refuel_receipt_unreadable"
        and not row.target.stage and not row.target.itemId and not T.nativeActive()
        and T.storage.container.items[1] == spare and not SC.BaseFuel.reserved(spare)
        and spare.fluid.amount == 9 and lost.fluid.amount == 7,
        "a conclusively lost can must not replay a pour during " .. phase)
    T.car.unloaded = false
end

-- Cancelling mid-pour never waits on readings that do not add up.
T.base.jobs = {}
T.storage.container.items = { can }
local _, pouring = Refuel.queue(T.car.id, true)
pouring.target.stage, pouring.target.sourceStorageId = "refueling", T.storage.id
pouring.target.itemId, pouring.target.tankBefore, pouring.target.canBefore =
    can:getID(), 0, 99
can.data.LF_RefuelJobId = pouring.id
T.actor.inventory.items, T.storage.container.items = { can }, {}
check(Refuel.cancel(T.actor, pouring) == true and stored(can)
    and #T.actor.inventory.items == 0 and can.data.LF_RefuelJobId == nil,
    "the player can cancel a pour whose readings do not add up, and the can goes home")

-- The player takes the reserved can before the worker reaches it.
T.base.jobs = {}
T.part.current = 10
local spare = T.item(7, 10)
can.fluid.amount = 10
T.storage.container.items = { can, spare }
local _, taken = Refuel.queue(T.car.id, true)
taken.target.sourceStorageId, taken.target.itemId = T.storage.id, can:getID()
can.data.LF_RefuelJobId = taken.id
table.remove(T.storage.container.items, 1)
working, reason = update(taken)
check(working and reason == "car_refuel_can_reselecting"
    and taken.target.sourceStorageId == nil,
    "a reserved can the player took is replaced, not waited on for an hour")
working, reason = update(taken)
check(working and reason == "car_refuel_can_carried"
    and T.actor.inventory.items[1] == spare and spare.data.LF_RefuelJobId == taken.id,
    "the job carries on with another stored can")

-- The player takes the can out of the worker's own inventory.
T.actor.inventory.items = {}
working, reason = update(taken)
check(working and reason == "car_refuel_can_lost" and taken.target.stage == nil,
    "a can taken from the worker drops the receipt instead of blocking it")
check(Refuel.cancel(T.actor, taken) == true,
    "a job whose can is gone can always be cancelled")

-- A worker who dies carrying the can leaves the registry; a dormant one does not.
local registered = { worker = true }
SC.Registry = { byId = function(id) return registered[id] and {} or nil end }
T.base.jobs = {}
T.actor.inventory.items, T.storage.container.items = {}, { can }
can.data.LF_RefuelJobId = nil
local _, orphan = Refuel.queue(T.car.id, true)
orphan.target.stage, orphan.target.sourceStorageId = "carrying", T.storage.id
orphan.target.itemId, orphan.assignedId, orphan.reservedBy = 99, "worker", "worker"
check(Refuel.cancel(nil, orphan) == false and orphan.target.stage == "carrying"
    and Refuel.releaseAffinity(nil, orphan) == false,
    "an unloaded worker keeps its refuel receipt")
orphan.assignedId, orphan.reservedBy = "ghost", "ghost"
check(Refuel.releaseAffinity(nil, orphan) == true and orphan.assignedId == nil
    and orphan.target.stage == nil and orphan.target.sourceStorageId == nil,
    "a dead worker's receipt is released so another resident can claim the job")
orphan.target.stage, orphan.assignedId = "returning", "ghost"
check(Refuel.cancel(nil, orphan) == true,
    "a dead worker's refuel job can be cancelled")
SC.Registry = nil

-- The player unmarks the can's storage while the worker carries it home.
T.base.jobs = {}
T.storage.container.items = { can }
can.data.LF_RefuelJobId = nil
local _, homeless = Refuel.queue(T.car.id, true)
T.actor.inventory.items, T.storage.container.items = { can }, {}
homeless.target.stage, homeless.target.sourceStorageId = "returning", "general:gone"
homeless.target.itemId = can:getID()
can.data.LF_RefuelJobId = homeless.id
working, reason, _, done = update(homeless)
check(working and done and reason == "car_refuel_source_removed"
    and T.actor.inventory.items[1] == can and can.data.LF_RefuelJobId == nil,
    "a can whose storage was removed stays with the worker, unreserved")
T.actor.inventory.items = {}

-- A dying worker's borrowed items stay with the body, unmarked.
local pumpOnBody = T.item(8, 0)
pumpOnBody.data.LF_UpkeepJobId = "job:upkeep"
can.data.LF_RefuelJobId = "job:refuel"
T.actor.inventory.items = { can, pumpOnBody }
check(SC.BaseFuel.prepareActorRetirement(T.actor) == true
    and can.data.LF_RefuelJobId == nil and pumpOnBody.data.LF_UpkeepJobId == nil
    and T.actor.inventory.items[1] == can,
    "a dead worker's can and pump stay on the body without their job markers")
T.actor.inventory.items = {}

-- Death is finalized while a marked source container is unloaded. The can
-- stays on the body, but the receipt no longer holds actor retirement.
local savedContainer = T.storage.container
T.storage.container = nil
local deadJob = { id = "job:dead", type = "refuel_vehicle",
    assignedId = "worker", reservedBy = "worker",
    target = { stage = "carrying", sourceStorageId = T.storage.id,
        itemId = can:getID() } }
T.actor.inventory.items = { can }
can.data.LF_RefuelJobId = deadJob.id
T.actor.dead = true
local retired, retiredReason = Refuel.cancel(T.actor, deadJob)
check(retired and retiredReason == "car_refuel_worker_retired"
    and deadJob.target.stage == nil and deadJob.assignedId == nil
    and can.data.LF_RefuelJobId == nil
    and T.actor.inventory.items[1] == can,
    "dead worker relinquishes the can receipt with storage unloaded")
check(Refuel.cancel(T.actor, deadJob) == true
    and T.actor.inventory.items[1] == can,
    "repeating death cleanup leaves the same physical can on the body")
T.actor.dead, T.storage.container = false, savedContainer

-- Saved inventories create new native item IDs. Only the unique marked item
-- belonging to the restored worker may acquire the old job's reservation.
local restoredJob = { id = "job:restored", type = "refuel_vehicle",
    assignedId = "worker", reservedBy = "worker",
    state = "active", target = { itemId = 101, stage = "carrying" } }
T.base.jobs = { restoredJob }
can.id, can.data.LF_RefuelJobId = 202, restoredJob.id
check(SC.BaseFuel.liveMarker(can) == nil,
    "old native ID does not accidentally reserve the restored item")
check(SC.BaseFuel.rebindRestoredItems(T.actor) == true
    and restoredJob.target.itemId == 202
    and SC.BaseFuel.liveMarker(can) == restoredJob.id,
    "restored item's native ID is rebound through its job and worker marker")
local duplicate = T.item(203, 1)
duplicate.data.LF_RefuelJobId = restoredJob.id
T.actor.inventory.items = { can, duplicate }
restoredJob.target.itemId = 101
SC.BaseFuel.rebindRestoredItems(T.actor)
check(restoredJob.target.itemId == 101,
    "duplicate chore markers do not select an ambiguous replacement")

-- Inventory restoration may put the marked item back inside a carried bag.
-- Normalize that exact object into the worker's root inventory before the
-- chore's existing transfer receipt tries to return it to camp storage.
local U = SC.GameplayUtil
local oldDeep, oldTransfer = U.inventoryItemsDeep, U.transferItemVerified
local bag = { items = {} }
function bag:getItemContainer() return self.nested end
bag.nested = { items = { can } }
function can:getContainer() return bag.nested end
T.actor.inventory.items = { bag }
restoredJob.target.itemId = 101
U.inventoryItemsDeep = function()
    return { bag, can }
end
U.transferItemVerified = function(source, destination, item)
    if source ~= bag.nested or destination ~= T.actor.inventory
        or item ~= can then return false end
    source.items, destination.items = {}, { bag, can }
    return true
end
check(SC.BaseFuel.rebindRestoredItems(T.actor) == true
    and SC.BaseFuel.liveMarker(can) == restoredJob.id
    and U.inventoryContains(T.actor.inventory, can) == true
    and #bag.nested.items == 0,
    "nested restored chore supply moves to the root without copying it")
U.inventoryItemsDeep, U.transferItemVerified = oldDeep, oldTransfer
local sourceCopy = T.item(101, 1)
sourceCopy.data.LF_RefuelJobId = restoredJob.id
T.storage.container.items = { sourceCopy }
restoredJob.target.sourceStorageId, restoredJob.target.itemId = T.storage.id, 101
check(SC.BaseFuel.rebindRestoredItems(T.actor) == false
    and restoredJob.target.itemId == 101,
    "a marked source copy prevents rebinding the worker's other copy")
T.storage.container.items = {}
T.actor.inventory.items = {}

T.car.engine = true
check(select(2, Refuel.eligible(T.car, true)) == "car_engine_on",
    "running engines are excluded")
T.car.engine = false
SC.TaxiCab = { isOwned = function(value) return value == T.car end }
check(select(2, Refuel.eligible(T.car, true)) == "service_cab_reserved",
    "service taxi is excluded")
print("VEHICLE_REFUEL_PASS checks=" .. tostring(checks))
