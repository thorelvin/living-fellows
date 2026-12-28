-- SPDX-License-Identifier: MIT
local SC, T = LivingFellows, SC_VEHICLE_UNLOAD_TEST
local Unload = SC.VehicleUnload
local checks = 0
local function check(ok, message)
    checks = checks + 1
    assert(ok, "vehicle unload check " .. tostring(checks) .. ": " .. message)
end

local first = T.item("first")
T.trunk.items[1] = first
check(Unload.eligible(T.car) == true, "stationary parked car is eligible")
local rows = Unload.rows()
check(#rows == 1 and rows[1].count == 1,
    "parked car row shows the exact trunk count")
local queued, job = Unload.queue(T.car.id)
check(queued and job.type == "unload_vehicle" and job.target.vehicleId == T.car.id,
    "manual order creates a specific car job")
check(Unload.queue(T.car.id) == false, "duplicate car job is refused")

local loadedBySqlId = SC.Vehicle.loadedBySqlId
SC.Vehicle.loadedBySqlId = function() return nil end
local started, missing, blocked, done = Unload.update(T.actor, T.base, job)
check(not started and missing == "car_unloaded" and blocked and not done
        and T.trunk.items[1] == first and #T.inventory.items == 0 and T.visual() ~= "active",
    "a missing car keeps an ordinary unload order waiting before any trunk work")
SC.Vehicle.loadedBySqlId = loadedBySqlId
local working, reason = Unload.update(T.actor, T.base, job)
check(working and reason == "car_trunk_looting" and T.visual() == "active"
        and T.trunk.items[1] == first,
    "worker visibly opens trunk before item identity moves")
T.visual("completed")
working, reason = Unload.update(T.actor, T.base, job)
check(working and reason == "car_item_carried"
        and T.inventory.items[1] == first and #T.trunk.items == 0
        and first.data.LF_CarUnloadJob == job.id,
    "exact item moves to worker with a recovery marker")
check(Unload.releaseAffinity(T.actor, job) == false
        and job.assignedId == T.actor.id,
    "carried cargo keeps its original recovery owner")
T.deferDeposit(true)
local pending, pendingReason, terminal = Unload.update(T.actor, T.base, job)
check(pending and pendingReason == "approaching_base_storage"
        and terminal ~= true and T.inventory.items[1] == first,
    "accepted storage approach keeps the lease and marked cargo")
T.car.stationary = false
T.deferDeposit(false)
T.falseDelivery(true)
local unverified, unverifiedReason, unverifiedTerminal =
    Unload.update(T.actor, T.base, job)
check(not unverified and unverifiedTerminal
        and unverifiedReason == "car_delivery_unverified"
        and first.data.LF_CarUnloadJob == job.id
        and T.inventory.items[1] == first,
    "a claimed delivery without exact item ownership keeps recovery cargo")
T.falseDelivery(false)
T.visualDeposit(true)
working, reason = Unload.update(T.actor, T.base, job)
check(working and reason == "base_storage_looting"
        and T.inventory.items[1] == first and T.storage.items[1] == nil
        and first.data.LF_CarUnloadJob == job.id,
    "starting shelf animation is progress, not delivery")
working, reason = Unload.update(T.actor, T.base, job)
check(working and reason == "base_storage_looting"
        and first.data.LF_CarUnloadJob == job.id,
    "active shelf animation retains recovery ownership")
T.visual("completed")
SC.Vehicle.loadedBySqlId = function() return nil end
working, reason = Unload.update(T.actor, T.base, job)
check(working and reason == "car_item_stored" and T.storage.items[1] == first
        and #T.inventory.items == 0 and first.data.LF_CarUnloadJob == nil,
    "a car leaving the area after pickup does not strand already-carried cargo")
started, missing, blocked, done = Unload.update(T.actor, T.base, job)
check(not started and missing == "car_unloaded" and blocked and not done
        and T.storage.items[1] == first and #T.inventory.items == 0,
    "the worker waits for the same car after settling cargo")
SC.Vehicle.loadedBySqlId = loadedBySqlId
T.visualDeposit(false)
T.car.stationary = true
local finished, finishReason, _, complete = Unload.update(T.actor, T.base, job)
check(finished and complete and finishReason == "car_trunk_unloaded",
    "job completes after an empty trunk is verified")

T.base.jobs = {}
local second = T.item("second")
T.trunk.items[1] = second
local queuedAgain, nextJob = Unload.queue(T.car.id)
check(queuedAgain, "new cargo can queue a new job")
Unload.update(T.actor, T.base, nextJob)
T.visual("completed")
Unload.update(T.actor, T.base, nextJob)
local cancelled = Unload.cancel(T.actor, nextJob)
check(cancelled and T.trunk.items[1] == second and #T.inventory.items == 0
        and second.data.LF_CarUnloadJob == nil and nextJob.assignedId == nil,
    "cancelling returns the exact carried item to the native trunk")
nextJob.assignedId = "missing_worker"
check(Unload.cancel(nil, nextJob) == false,
    "missing assigned worker cannot silently discard a recovery receipt")
-- A dormant worker keeps its registry record; one who died has none, and its
-- unload must not stay unclaimable and uncancellable for good.
local registered = { missing_worker = true }
SC.Registry = { byId = function(id) return registered[id] and {} or nil end }
check(Unload.cancel(nil, nextJob) == false
        and Unload.releaseAffinity(nil, nextJob) == false
        and nextJob.assignedId == "missing_worker",
    "an unloaded worker keeps its unload assignment")
nextJob.assignedId = "dead_worker"
check(Unload.releaseAffinity(nil, nextJob) == true and nextJob.assignedId == nil,
    "a dead worker's unload can be claimed by another resident")
nextJob.assignedId = "dead_worker"
check(Unload.cancel(nil, nextJob) == true and nextJob.assignedId == nil,
    "a dead worker's unload can be cancelled")
SC.Registry = nil
nextJob.assignedId = nil

-- A blocked old order may be cancelled after the actor has started a newer
-- native visual for another order. Its historical assignment is not ownership.
T.base.jobs = {}
T.trunk.items = { T.item("third") }
SC.NativeActions.clearVisual()
local queuedOld, oldJob = Unload.queue(T.car.id)
check(queuedOld, "old order queues for cancellation isolation")
Unload.update(T.actor, T.base, oldJob)
local oldToken = T.token()
T.visual("interrupted")
local newerJob = { id = "newer_job", target = oldJob.target }
Unload.update(T.actor, T.base, newerJob)
local newerToken = T.token()
check(newerToken ~= oldToken and newerToken ~= nil,
    "new order owns a distinct native visual token")
check(Unload.cancel(T.actor, oldJob) == true and T.token() == newerToken
        and T.visual() == "active" and oldJob.assignedId == nil,
    "cancelling old order preserves the new order's visual and runtime")
check(Unload.cancel(T.actor, newerJob) == true and T.visual() == "none",
    "current order cancels only its own visual")

-- Capacity is checked before the loot pose, so a heavy first item cannot
-- starve lighter cargo that the same worker can carry.
T.base.jobs = {}
local heavy, light = T.item("heavy"), T.item("light")
heavy.weight, light.weight = 5, 1
T.trunk.items = { heavy, light }
T.capacity(2)
local queuedMixed, mixedJob = Unload.queue(T.car.id)
check(queuedMixed, "mixed-weight trunk queues")
working, reason = Unload.update(T.actor, T.base, mixedJob)
check(working and reason == "car_trunk_looting", "light item starts loading")
T.visual("completed")
working, reason = Unload.update(T.actor, T.base, mixedJob)
check(working and reason == "car_item_carried" and T.inventory.items[1] == light
        and T.trunk.items[1] == heavy,
    "worker skips uncarryable first item")
working, reason = Unload.update(T.actor, T.base, mixedJob)
check(working and reason == "car_item_stored" and T.storage.items[2] == light,
    "lighter item reaches marked storage")
local blocked, blocker, capacityTerminal = Unload.update(T.actor, T.base, mixedJob)
check(not blocked and capacityTerminal and blocker == "car_unload_worker_capacity"
        and T.visual() == "none" and T.trunk.items[1] == heavy,
    "all-heavy remainder reports worker capacity before another animation")
T.capacity(nil)

T.base.jobs = {}
check(Unload.audit() == true and #T.base.jobs == 1,
    "automatic audit queues loaded parked car once")
T.car.stationary = false
check(Unload.eligible(T.car) == false,
    "moving vehicle is excluded from base unloading")
T.car.stationary = true

-- A receipt inside a nested bag must still be rooted in this exact trunk.
local receipt = T.item("expedition-receipt")
local bag = T.item("expedition-bag")
local nested = { items = { receipt },
    getContainingItem = function() return bag end }
receipt.container, bag.container = nested, T.trunk
T.trunk.items = { bag }
local exactState = {}
local taking, takeReason = Unload.takeExact(T.actor, T.car.id,
    receipt, exactState, nested)
check(taking and takeReason == "car_trunk_looting"
        and receipt.container == nested,
    "nested exact trunk receipt begins a native loot pose")
T.visual("completed")
taking, takeReason = Unload.takeExact(T.actor, T.car.id,
    receipt, exactState, nested)
check(taking and takeReason == "car_item_carried"
        and receipt.container == T.inventory,
    "nested exact receipt transfers only after the pose completes")
local other = { items = { bag } }
bag.container = other
T.trunk.items = {}
local escaped = T.item("escaped-receipt")
escaped.container, nested.items = nested, { escaped }
taking, takeReason = Unload.takeExact(T.actor, T.car.id,
    escaped, {}, nested)
check(not taking and takeReason == "car_trunk_item_changed",
    "moving its whole bag outside the trunk cannot transfer the receipt")

do
    local home = { homeVehicleId = T.car.id }
    local parkingAreas, fitsParking = SC.ExpeditionCar.parkingAreas, SC.ExpeditionCar.fitsParking
    local cargoPart = SC.Vehicle.cargoPart
    check(select(2, Unload.eligible(nil, home)) == "car_unloaded",
        "Home distinguishes an unavailable loaded car")
    check(select(2, Unload.eligible(T.car, { homeVehicleId = T.car.id + 1 })) == "car_identity_changed",
        "Home must check the original native vehicle identity")
    check(select(2, Unload.eligible(T.car, home)) == "car_engine_unavailable",
        "Home must verify a stopped engine")
    function T.car:isEngineRunning() return self.engine == true end
    T.car.engine = true
    check(select(2, Unload.eligible(T.car, home)) == "car_engine_running"
        and Unload.eligible(T.car) == true,
        "an idling engine blocks Home without changing manual eligibility")
    T.car.engine = false
    T.car.stationary = false
    check(select(2, Unload.eligible(T.car, home)) == "parking_not_stationary"
        and select(2, Unload.eligible(T.car)) == "car_not_parked_at_base",
        "Home distinguishes moving from the old generic manual parking result")
    T.car.stationary = true
    SC.ExpeditionCar.parkingAreas = function() return {} end
    check(select(2, Unload.eligible(T.car, home)) == "car_not_parked_at_base",
        "Home still requires a marked bay")
    SC.ExpeditionCar.parkingAreas = parkingAreas
    SC.ExpeditionCar.fitsParking = function() return false, "parking_footprint_unreadable" end
    check(select(2, Unload.eligible(T.car, home)) == "parking_footprint_unreadable",
        "Home preserves a native footprint read failure")
    SC.ExpeditionCar.fitsParking = function() return false, "parking_footprint_outside_area" end
    check(select(2, Unload.eligible(T.car, home)) == "parking_footprint_outside_area",
        "Home distinguishes clipping the marked bay")
    SC.ExpeditionCar.fitsParking = fitsParking
    SC.Vehicle.cargoPart = function() return nil, nil, "car_cargo_unavailable" end
    check(select(2, Unload.eligible(T.car, home)) == "car_cargo_unavailable",
        "Home preserves a trunk capability failure")
    SC.Vehicle.cargoPart = cargoPart

    local item, state = T.item("home-repark-receipt"), {}
    T.trunk.items, item.container = { item }, T.trunk
    check(select(2, Unload.takeExact(T.actor, T.car.id, item, state, T.trunk, true)) == "car_trunk_looting",
        "a parked Home car allows the ordinary exact cargo pickup")
    T.visual("completed")
    SC.ExpeditionCar.fitsParking = function() return false, "parking_footprint_outside_area" end
    check(select(2, Unload.takeExact(T.actor, T.car.id, item, state, T.trunk, true)) == "parking_footprint_outside_area"
        and item.container == T.trunk,
        "a completed pickup animation cannot move cargo after the car leaves its marked bay")
    SC.ExpeditionCar.fitsParking = fitsParking
    check(select(2, Unload.takeExact(T.actor, T.car.id, item, state, T.trunk, true)) == "car_item_carried"
        and item.container == T.inventory and #T.trunk.items == 0,
        "the exact stopped car can resume after returning to valid marked parking")
    T.car.isEngineRunning, T.car.engine = nil, nil
end

local reserved, ordinary = T.item("reserved"), T.item("ordinary")
T.trunk.items = { reserved, ordinary }
reserved.container, ordinary.container = T.trunk, T.trunk
SC.Expedition = { receiptPending = function(item)
    return item == reserved end }
T.base.jobs = {}
check(Unload.rows()[1].count == 1,
    "the normal car job counts only cargo outside expedition receipts")
local regularQueued, regularJob = Unload.queue(T.car.id)
check(regularQueued == true, "ordinary cargo remains available to the car job")
working, reason = Unload.update(T.actor, T.base, regularJob)
check(working and reason == "car_trunk_looting",
    "the normal job chooses unrelated cargo instead of the receipt")
T.visual("completed")
working, reason = Unload.update(T.actor, T.base, regularJob)
check(working and reason == "car_item_carried"
        and ordinary.container == T.inventory and reserved.container == T.trunk,
    "the pending expedition receipt remains in the trunk")
Unload.update(T.actor, T.base, regularJob)
local done, _, _, complete = Unload.update(T.actor, T.base, regularJob)
check(done and complete and reserved.container == T.trunk,
    "the general car job completes without taking the reserved receipt")
T.base.jobs = {}
check(select(2, Unload.queue(T.car.id)) == "car_trunk_empty_or_reserved",
    "manual general unload cannot claim a trunk of only expedition receipts")

-- A forage crew stows its exact finds during boarding, never into a locked
-- trunk, a running car or a trunk without room.
SC.TaxiCab, SC.Expedition = nil, nil
SC.PersonalItems = { ownedBy = function(item, owner) return owner == T.actor and item.container == T.inventory end }
local lockedTrunk, engineRunning = true, false
function T.car:isTrunkLocked() return lockedTrunk end
function T.car:isEngineRunning() return engineRunning end
T.trunk.items, T.inventory.items = {}, {}
local find = T.item("forage-find")
find.container, T.inventory.items[1] = T.inventory, find
local stowed, stowReason = Unload.stashExact(T.actor, T.car, find)
check(not stowed and stowReason == "car_trunk_locked" and find.container == T.inventory,
    "a locked trunk leaves the find with its carrier")
T.car.isTrunkLocked = nil
stowed, stowReason = Unload.stashExact(T.actor, T.car, find)
check(not stowed and stowReason == "car_trunk_locked" and find.container == T.inventory,
    "a trunk whose lock cannot be read is treated as locked")
function T.car:isTrunkLocked() return lockedTrunk end
lockedTrunk, engineRunning = false, true
stowed, stowReason = Unload.stashExact(T.actor, T.car, find)
check(not stowed and find.container == T.inventory, "nothing is stowed while the engine runs")
engineRunning = false
T.trunk.capacity = 0
stowed, stowReason = Unload.stashExact(T.actor, T.car, find)
check(not stowed and stowReason == "car_trunk_full" and find.container == T.inventory,
    "a full trunk leaves the find with its carrier")
T.trunk.capacity = nil
stowed, stowReason = Unload.stashExact(T.actor, T.car, find)
check(stowed and stowReason == "car_item_stowed" and find.container == T.trunk,
    "an open trunk takes the exact find")
function T.car:isTrunkLocked() return false end
function T.car:isEngineRunning() return false end

-- The API notes harness tests the real claim. Here change its answer across
-- native pickup and storage steps to exercise the unload job's own checks.
do
    local previous, destination = SC.Custody.noteProtected, SC.BaseWork.destinationForCarItem
    local function noShelf() return nil, nil, "car_unload_storage_full_or_missing" end
    SC.Custody.noteProtected = function(item, operation)
        return item and item.letter and (operation ~= "authored_note_sort" or not item.read)
    end
    local function loadLetter(read)
        local item = T.item("letter")
        item.letter, item.read, item.container = true, read, T.trunk
        T.base.jobs, T.trunk.items = {}, { item }
        return item
    end
    local letter = loadLetter(false)
    check(Unload.rows()[1].count == 0, "unread notes do not count as trunk cargo")
    check(select(2, Unload.queue(T.car.id)) == "car_trunk_empty_or_reserved"
        and not Unload.audit() and #T.base.jobs == 0, "unread notes cannot start an unload")
    local box = T.item("box")
    T.trunk.items[2], box.container = box, T.trunk
    local started, work = Unload.audit()
    check(started and Unload.update(T.actor, T.base, work), "ordinary cargo still starts an unload")
    T.visual("completed")
    check(Unload.update(T.actor, T.base, work) and box.container == T.inventory
        and letter.container == T.trunk, "the worker skips unread notes before ordinary cargo")
    check(Unload.update(T.actor, T.base, work) and box.container == T.storage, "ordinary cargo reaches the shelf")
    check(select(4, Unload.update(T.actor, T.base, work)) == true and letter.container == T.trunk,
        "an unread note alone cannot keep the job open")

    letter.read = true
    check(select(2, Unload.takeExact(T.actor, T.car.id, letter, {})) == "car_trunk_item_changed",
        "an expedition cannot claim a note as a find")
    T.base.jobs = {}
    started, work = Unload.audit()
    check(started and Unload.update(T.actor, T.base, work), "a read note may be sorted")
    letter.read = false
    T.visual("completed")
    check(select(2, Unload.update(T.actor, T.base, work)) == "car_trunk_item_changed"
        and letter.container == T.trunk and not letter.data.LF_CarUnloadJob,
        "the pickup pose cannot override changed note custody")
    letter.read = true
    check(Unload.update(T.actor, T.base, work), "the read note can be selected again")
    T.visual("completed")
    SC.BaseWork.destinationForCarItem = noShelf
    check(select(2, Unload.update(T.actor, T.base, work)) == "car_unload_storage_full_or_missing"
        and letter.container == T.trunk and not letter.data.LF_CarUnloadJob,
        "a shelf lost during pickup leaves the note in the trunk")
    SC.BaseWork.destinationForCarItem = destination
    local function take()
        check(Unload.update(T.actor, T.base, work), "the read note starts its pickup")
        T.visual("completed")
        check(Unload.update(T.actor, T.base, work) and letter.container == T.inventory
            and letter.data.LF_CarUnloadJob == work.id, "the exact note is carried for sorting")
    end
    take()
    check(Unload.update(T.actor, T.base, work) and letter.container == T.storage
        and not letter.data.LF_CarUnloadJob, "a read note reaches marked storage")

    local function carryAnother()
        letter = loadLetter(true)
        started, work = Unload.queue(T.car.id)
        check(started, "a read note accepts a manual unload")
        take()
    end
    carryAnother()
    check(select(2, Unload.stashExact(T.actor, T.car, letter)) == "car_trunk_item_changed",
        "a carried note cannot be stowed as forage")
    letter.container = T.storage
    check(not Unload.cancel(T.actor, work) and letter.data.LF_CarUnloadJob == work.id,
        "a changed carrier cannot release the note")
    letter.container = T.inventory
    check(Unload.cancel(T.actor, work) and letter.container == T.inventory
        and not letter.data.LF_CarUnloadJob and not work.assignedId,
        "cancelling keeps a carried note with the worker")
    carryAnother()
    SC.BaseWork.destinationForCarItem, T.trunk.capacity = noShelf, 0
    check(select(2, Unload.update(T.actor, T.base, work)) == "car_unload_storage_full_or_missing"
        and letter.container == T.inventory and not letter.data.LF_CarUnloadJob and not work.assignedId,
        "a lost shelf and full trunk cannot strand the note or its worker")
    SC.BaseWork.destinationForCarItem, T.trunk.capacity = destination, nil
    carryAnother()
    letter.read = false
    check(not Unload.update(T.actor, T.base, work) and letter.container == T.inventory
        and not letter.data.LF_CarUnloadJob, "a changed reading prevents deposit on a shelf")
    SC.Custody.noteProtected = previous
end

SC.TaxiCab = { isOwned = function(value) return value == T.car end }
check(select(2, Unload.eligible(T.car)) == "service_cab_reserved"
        and #Unload.rows() == 0,
    "Markus's cab stays out of parked-car unloading")
check(select(2, Unload.queue(T.car.id)) == "service_cab_reserved",
    "manual unload cannot strip the service cab")
print("VEHICLE_UNLOAD_PASS checks=" .. tostring(checks))
