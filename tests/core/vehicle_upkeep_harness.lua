-- SPDX-License-Identifier: MIT
SC_TEST_NATIVE_STARTERS.apply("VehicleUpkeep")
local SC, T = LivingFellows, SC_UPKEEP_TEST
local Upkeep = SC.VehicleUpkeep
local checks = 0
local function check(value, message)
    checks = checks + 1
    assert(value, "vehicle upkeep check " .. checks .. ": " .. message)
end
local pump = T.item(1, "Base.TirePump")
local clean = T.item(2, "Base.WaterBottle", 8, false)
local tainted = T.item(3, "Base.Bucket", 8, true)
T.storage.container.items = { pump, clean }
T.waterStorage.container.items = { tainted }

T.tires[1].current = 29
T.tires[2].current = 35
check(select(2, Upkeep.eligible("inflate_tires", T.car, false))
    == "tires_at_rated_pressure", "automatic inflation waits until below 80 percent")
check(Upkeep.eligible("inflate_tires", T.car, true) == true,
    "manual inflation accepts any underfilled tire")
T.tires[1].current, T.tires[2].current = 20, 20
local queued, tireJob = Upkeep.queue("inflate_tires", T.car.id, false)
check(queued and tireJob.priority == 2 and #T.base.jobs == 1,
    "automatic tire job is queued once")
check(Upkeep.queue("inflate_tires", T.car.id, true) == true
    and #T.base.jobs == 1 and tireJob.priority == 5,
    "manual request upgrades the existing job")
check(select(2, Upkeep.queue("inflate_tires", T.car.id, false))
    == "upkeep_already_queued", "duplicate job is rejected")
do
    T.car.unloaded = true
    local active, why, blocked, complete = Upkeep.update(T.actor, {}, tireJob)
    check(not active and blocked and not complete and why == "car_unloaded"
        and tireJob.target.stageStartedAt == nil and not SC.BaseFuel.reserved(pump)
        and T.storage.container.items[1] == pump,
        "a missing car waits before reserving or withdrawing the tire pump")
    T.car.unloaded, T.storage.approaching = false, true
    Upkeep.update(T.actor, {}, tireJob)
    T.car.unloaded, T.storage.approaching = true, false
    Upkeep.update(T.actor, {}, tireJob)
    check(tireJob.target.stage == "returning" and T.storage.container.items[1] == pump
        and SC.BaseFuel.reserved(pump), "a vanished car prevents a pending pump withdrawal")
    tireJob.target.finishReason = "car_identity_unavailable" -- pre-update return reason
    active, why, blocked, complete = Upkeep.update(T.actor, {}, tireJob)
    check(not active and blocked and not complete and why == "car_unloaded"
        and pump.data.LF_UpkeepJobId == nil and tireJob.target.itemId == nil,
        "the verified shelf releases its pump reservation before waiting")

    T.car.unloaded = false
    Upkeep.update(T.actor, {}, tireJob)
    T.car.unloaded = true
    Upkeep.update(T.actor, {}, tireJob)
    check(tireJob.target.stage == "returning" and tireJob.target.finishReason == "car_unloaded"
        and T.actor.inventory.items[1] == pump and SC.BaseFuel.reserved(pump)
        and not T.native(), "a vanished car sends the exact borrowed pump home before inflation")
    T.resetNative()
    tireJob = SC_REFUEL_TEST.restoreBorrower(tireJob, pump)
    SC_REFUEL_TEST.deferReturn(true)
    Upkeep.update(T.actor, {}, tireJob)
    check(SC.BaseFuel.reserved(pump) and not Upkeep.releaseAffinity(T.actor, tireJob),
        "a pending return retains the restored pump receipt and worker")
    SC_REFUEL_TEST.deferReturn(false)
    active, why, blocked, complete = Upkeep.update(T.actor, {}, tireJob)
    check(not active and blocked and not complete and why == "car_unloaded"
        and tireJob.target.stage == nil and tireJob.target.finishReason == nil
        and SC.GameplayUtil.inventoryContains(T.storage.container, pump)
        and #T.actor.inventory.items == 0 and pump.data.LF_UpkeepJobId == nil
        and Upkeep.releaseAffinity(T.actor, tireJob) and T.tires[1].current == 20,
        "a restored pump return frees the worker and keeps the tire job waiting")
    T.car.unloaded = false
end
local okay, reason = Upkeep.update(T.actor, {}, tireJob)
check(okay and reason == "upkeep_supply_carried"
    and pump.data.LF_UpkeepJobId == tireJob.id,
    "an exact pump is reserved and carried")
check(Upkeep.releaseAffinity(T.actor, tireJob) == false,
    "another worker cannot claim a carried pump")
okay, reason = Upkeep.update(T.actor, {}, tireJob)
check(okay and reason == "upkeep_action_started"
    and T.native().part == T.tires[1], "first tire uses native action")
T.finish(15)
T.resetNative() -- native action state does not survive reload
okay, reason = Upkeep.update(T.actor, {}, tireJob)
check(okay and reason == "upkeep_progress_verified"
    and T.tires[1].current == 35,
    "saved pressure reading reconciles completed inflation")
Upkeep.update(T.actor, {}, tireJob)
check(T.native() and T.native().part == T.tires[2],
    "same job services the next tire")
T.finish(15)
Upkeep.update(T.actor, {}, tireJob)
Upkeep.update(T.actor, {}, tireJob)
okay, reason, _, done = Upkeep.update(T.actor, {}, tireJob)
check(okay and done and reason == "upkeep_complete"
    and SC.GameplayUtil.inventoryContains(T.storage.container, pump)
    and pump.data.LF_UpkeepJobId == nil,
    "pump is returned after all tires reach rated pressure")

T.base.jobs = {}
T.storage.reserve = 1 -- protected pump does not affect water selection
T.blood.Front = 0.005
check(select(2, Upkeep.eligible("wash_vehicle", T.car, false))
    == "car_clean", "automatic wash ignores a tiny blood fleck")
check(Upkeep.eligible("wash_vehicle", T.car, true) == true,
    "manual wash accepts any blood visible to vanilla Wash Vehicle")
local tinyQueued, tinyJob = Upkeep.queue("wash_vehicle", T.car.id, true)
check(tinyQueued and tinyJob.priority == 5,
    "manual wash queues a car with a tiny blood fleck")
do
    Upkeep.update(T.actor, {}, tinyJob)
    T.approach()
    T.car.unloaded = true
    local active, why, blocked, complete = Upkeep.update(T.actor, {}, tinyJob)
    check(not active and blocked and not complete and why == "work_action_still_active"
        and tinyJob.target.stage == "carrying" and SC.BaseFuel.reserved(tainted)
        and not Upkeep.releaseAffinity(T.actor, tinyJob),
        "a refused wash approach cancellation keeps the vessel and its worker")
    T.native().refuseStop = false
    Upkeep.update(T.actor, {}, tinyJob)
    check(not T.native() and tinyJob.target.stage == "returning"
        and SC.BaseFuel.reserved(tainted), "the stopped approach permits the exact vessel return")
    active, why, blocked, complete = Upkeep.update(T.actor, {}, tinyJob)
    check(not active and blocked and not complete and why == "car_unloaded"
        and T.waterStorage.container.items[1] == tainted and tainted.fluid.amount == 8,
        "a stopped approach waits for the car without consuming wash water")
    T.car.unloaded = false
end
Upkeep.update(T.actor, {}, tinyJob)
Upkeep.update(T.actor, {}, tinyJob)
T.finish(1)
T.resetNative()
local tinyOkay, tinyReason = Upkeep.update(T.actor, {}, tinyJob)
check(tinyOkay and tinyReason == "upkeep_progress_verified"
    and T.blood.Front == 0,
    "washing the tiny fleck verifies real progress")
check(Upkeep.cancel(T.actor, tinyJob) == true
    and T.waterStorage.container.items[1] == tainted,
    "the manual wash returns its water supply")
T.base.jobs = {}
tainted.fluid.amount = 8
T.blood.Front = 0.25
local washed, washJob = Upkeep.queue("wash_vehicle", T.car.id, false)
check(washed and washJob.priority == 2,
    "visible blood queues a washing job")
Upkeep.update(T.actor, {}, washJob)
check(T.actor.inventory.items[1] == tainted
    and tainted.data.LF_UpkeepJobId == washJob.id,
    "tainted water is preferred to stored clean drinking water")
check(Upkeep.canContinue(T.actor, T.car, tainted,
    washJob.id, "Engine") == true,
    "exact reserved water is accepted at the wash side")
Upkeep.update(T.actor, {}, washJob)
T.finish(2)
T.resetNative()
okay, reason = Upkeep.update(T.actor, {}, washJob)
check(okay and reason == "upkeep_progress_verified"
    and T.blood.Front < 0.25 and tainted.fluid.amount == 6,
    "partial native wash reconciles blood and water after reload")
check(Upkeep.cancel(T.actor, washJob) == true
    and T.waterStorage.container.items[1] == tainted
    and tainted.data.LF_UpkeepJobId == nil,
    "cancellation returns the partly used water without duplication")

T.base.jobs = {}
tainted.fluid.amount = 0
local cleanBefore = clean.fluid.amount
local emptyBucket = T.item(4, "Base.BucketEmpty", 0, false)
T.waterStorage.container.items = { emptyBucket }
local sinkQueued, sinkJob = Upkeep.queue("wash_vehicle", T.car.id, false)
check(sinkQueued and sinkJob.target.sourceStorageId == nil,
    "an empty vessel and sink allow a wash without stored tainted water")
Upkeep.update(T.actor, {}, sinkJob)
check(T.actor.inventory.items[1] == emptyBucket
    and sinkJob.target.sourceKind == "sink"
    and clean.fluid.amount == cleanBefore,
    "clean drinking water stays in storage while an empty bucket is borrowed")
do
    T.car.unloaded = true
    Upkeep.update(T.actor, {}, sinkJob)
    check(sinkJob.target.stage == "returning" and not T.native()
        and SC.BaseFuel.reserved(emptyBucket) and T.sink.amount == 10,
        "a missing car sends the vessel home without drawing sink water")
    local active, why, blocked, complete = Upkeep.update(T.actor, {}, sinkJob)
    check(not active and blocked and not complete and why == "car_unloaded"
        and T.waterStorage.container.items[1] == emptyBucket and emptyBucket.fluid.amount == 0
        and emptyBucket.data.LF_UpkeepJobId == nil,
        "the wash waits for the car after the vessel returns")
    T.car.unloaded = false
    Upkeep.update(T.actor, {}, sinkJob)
end
local fillStarted, fillReason = Upkeep.update(T.actor, {}, sinkJob)
check(fillStarted and fillReason == "wash_sink_fill_started"
    and T.native().kind == "wash_vehicle_fill"
    and Upkeep.canFill(T.actor, emptyBucket, T.sink, sinkJob.id),
    "the borrowed bucket is filled at the clean sink through a native action")
T.finishFill(8)
T.resetNative()
local filled, filledReason = Upkeep.update(T.actor, {}, sinkJob)
check(filled and filledReason == "wash_sink_filled"
    and sinkJob.target.sinkFilled and emptyBucket.fluid.amount == 8
    and T.sink.amount == 2,
    "a completed sink fill is verified before washing")
local washStarted = Upkeep.update(T.actor, {}, sinkJob)
check(washStarted and T.native().kind == "wash_vehicle"
    and Upkeep.canContinue(T.actor, T.car, emptyBucket,
        sinkJob.id, "Engine"),
    "sink-filled bucket can wash a parked car")
T.finish(2)
T.resetNative()
Upkeep.update(T.actor, {}, sinkJob)
check(clean.fluid.amount == cleanBefore and T.sink.amount == 2
    and emptyBucket.fluid.amount == 6,
    "vehicle wash spends sink water but no clean drinking container")
check(Upkeep.cancel(T.actor, sinkJob) == true
    and T.waterStorage.container.items[1] == emptyBucket,
    "the partly used bucket returns to its marked storage")
T.base.jobs = {}
T.blood.Front = 0.25
emptyBucket.fluid.amount = 0
local _, movedZone = Upkeep.queue("wash_vehicle", T.car.id, true)
T.waterStorage.container.items = {}
T.actor.inventory.items = { emptyBucket }
emptyBucket.fluid.amount = 8
emptyBucket.data.LF_UpkeepJobId = movedZone.id
movedZone.target.stage = "carrying"
movedZone.target.sourceStorageId = T.waterStorage.id
movedZone.target.sourceKind = "sink"
movedZone.target.sinkFilled = true
movedZone.target.itemId = emptyBucket:getID()
movedZone.target.zoneId = "old-parking-zone"
okay, reason = Upkeep.update(T.actor, {}, movedZone)
check(okay and reason == "upkeep_returning_supply"
    and movedZone.target.stage == "returning"
    and emptyBucket.fluid.amount == 8,
    "a moved parking zone returns a full bucket without seeking another fill")
check(Upkeep.cancel(T.actor, movedZone) == true,
    "moved-zone wash releases its bucket receipt")
T.base.jobs = {}
T.blood.Front = 0.25
check(select(2, Upkeep.queue("wash_vehicle", T.car.id, false))
    == "base_wash_water_missing",
    "filled clean containers alone never supply a car wash")

-- A pump still marked by a job that no longer exists is free to borrow.
T.base.jobs = {}
T.tires[1].current = 20
T.storage.reserve = 0
T.storage.container.items = { pump }
T.actor.inventory.items = {}
pump.data.LF_UpkeepJobId = "job:gone"
local staleQueued, staleJob = Upkeep.queue("inflate_tires", T.car.id, true)
check(staleQueued == true, "an upkeep job queues: " .. tostring(staleJob))
okay, reason = Upkeep.update(T.actor, {}, staleJob)
check(okay and reason == "upkeep_supply_carried"
    and pump.data.LF_UpkeepJobId == staleJob.id,
    "a stale upkeep marker no longer hides the camp's tire pump")
T.actor.inventory.items = {}
okay, reason = Upkeep.update(T.actor, {}, staleJob)
check(okay and reason == "upkeep_supply_lost" and staleJob.target.stage == nil,
    "a pump taken from the worker drops the receipt instead of blocking it")

-- A worker who dies carrying the supply leaves the registry; a dormant one does not.
local registered = { worker = true }
SC.Registry = { byId = function(id) return registered[id] and {} or nil end }
staleJob.target.stage, staleJob.target.sourceStorageId = "carrying", T.storage.id
staleJob.target.itemId, staleJob.assignedId, staleJob.reservedBy = 99, "worker", "worker"
check(Upkeep.cancel(nil, staleJob) == false
    and Upkeep.releaseAffinity(nil, staleJob) == false,
    "an unloaded worker keeps its upkeep receipt")
staleJob.assignedId, staleJob.reservedBy = "ghost", "ghost"
check(Upkeep.releaseAffinity(nil, staleJob) == true
    and staleJob.assignedId == nil and staleJob.target.stage == nil,
    "a dead worker's upkeep receipt is released for another resident")
SC.Registry = nil

local savedContainer = T.storage.container
T.storage.container = nil
staleJob.target.stage, staleJob.target.sourceStorageId = "carrying", T.storage.id
staleJob.target.itemId, staleJob.assignedId = pump:getID(), "worker"
pump.data.LF_UpkeepJobId = staleJob.id
T.actor.inventory.items = { pump }
T.actor.dead = true
local retired, retiredReason = Upkeep.cancel(T.actor, staleJob)
check(retired and retiredReason == "upkeep_worker_retired"
    and staleJob.target.stage == nil and staleJob.assignedId == nil
    and T.actor.inventory.items[1] == pump
    and pump.data.LF_UpkeepJobId == nil,
    "dead upkeep worker releases its pump receipt with storage unloaded")
T.actor.dead, T.storage.container = false, savedContainer

-- Cancelling an older chore must not stop the worker's action for a newer one.
T.base.jobs = {}
T.resetNative()
T.actor.inventory.items = {}
T.storage.container.items = { pump }
pump.data.LF_UpkeepJobId = nil
T.tires[1].current = 20
local _, older = Upkeep.queue("inflate_tires", T.car.id, true)
okay, reason = Upkeep.update(T.actor, {}, older)
check(okay and reason == "upkeep_supply_carried", "the older tire job holds the pump")
T.blood.Front = 0.25
local bucket = T.item(5, "Base.Bucket", 8, true)
T.waterStorage.container.items = { bucket }
local _, newer = Upkeep.queue("wash_vehicle", T.car.id, true)
Upkeep.update(T.actor, {}, newer)
Upkeep.update(T.actor, {}, newer)
check(T.native() and T.native().kind == "wash_vehicle" and T.native().active,
    "the newer wash owns the worker's native action")
check(Upkeep.cancel(T.actor, older) == true and T.native() and T.native().active
        and SC.GameplayUtil.inventoryContains(T.storage.container, pump),
    "cancelling the older tire job returns its pump without stopping the newer wash")
T.resetNative()

-- A tire reading that does not add up ends the job with the pump home.
T.base.jobs = {}
T.blood.Front = 0
T.actor.inventory.items = {}
T.storage.container.items = { pump }
pump.data.LF_UpkeepJobId = nil
T.tires[1].current, T.tires[2].current = 20, 35
local _, odd = Upkeep.queue("inflate_tires", T.car.id, true)
Upkeep.update(T.actor, {}, odd)
okay, reason = Upkeep.update(T.actor, {}, odd)
check(okay and reason == "upkeep_action_started", "the tire action starts")
T.resetNative()
T.tires[1].current = 10 -- pressure fell during the action: cannot be ours
local terminal
okay, reason, terminal = Upkeep.update(T.actor, {}, odd)
check(okay and not terminal and reason == "upkeep_returning_supply"
        and odd.target.stage == "returning"
        and odd.target.finishReason == "tire_pressure_uncertain",
    "an uncertain tire reading takes the pump home instead of retrying hourly")
local finished
okay, reason, _, finished = Upkeep.update(T.actor, {}, odd)
check(okay and finished and reason == "tire_pressure_uncertain"
        and SC.GameplayUtil.inventoryContains(T.storage.container, pump)
        and pump.data.LF_UpkeepJobId == nil,
    "the job ends, reporting the uncertain reading, once the pump is home")

do
    T.base.jobs = {}
    local _, lost = Upkeep.queue("inflate_tires", T.car.id, true)
    Upkeep.update(T.actor, {}, lost)
    Upkeep.update(T.actor, {}, lost)
    T.finish(1)
    T.resetNative()
    T.car.unloaded = true
    Upkeep.update(T.actor, {}, lost)
    local active, why, blocked, complete = Upkeep.update(T.actor, {}, lost)
    check(active and not blocked and complete and why == "upkeep_receipt_unreadable"
        and SC.GameplayUtil.inventoryContains(T.storage.container, pump)
        and pump.data.LF_UpkeepJobId == nil and T.tires[1].current == 11,
        "a car lost during tire service does not replay an uncertain native action")
    T.car.unloaded = false
end

for _, phase in ipairs({ "working", "uncertain" }) do
    local lost, spare = T.item(71, "Base.TirePump"), T.item(72, "Base.TirePump")
    T.base.jobs, T.storage.container.items = {}, { lost, spare }
    local _, row = Upkeep.queue("inflate_tires", T.car.id, true)
    Upkeep.update(T.actor, {}, row)
    Upkeep.update(T.actor, {}, row)
    T.finish(1)
    T.car.unloaded = true
    if phase == "uncertain" then Upkeep.update(T.actor, {}, row) end
    T.actor.inventory.items = {}
    -- A deferred native ID rebind must leave the original receipt intact.
    spare.data.LF_UpkeepJobId = row.id
    local active, why, blocked, complete = Upkeep.update(T.actor, {}, row)
    check(not active and blocked and not complete and why == "upkeep_supply_owner_uncertain"
        and not Upkeep.releaseAffinity(T.actor, row) and row.target.itemId == lost.id,
        "a conflicting pump marker prevents settlement of the lost service receipt")
    spare.data.LF_UpkeepJobId = nil
    active, why, blocked, complete = Upkeep.update(T.actor, {}, row)
    check(active and complete and not blocked and why == "upkeep_receipt_unreadable"
        and not row.target.stage and not row.target.itemId and not T.native()
        and T.storage.container.items[1] == spare and not SC.BaseFuel.reserved(spare),
        "a conclusively lost pump must not replay service during " .. phase)
    T.car.unloaded = false
end

T.car.occupied = true
check(select(2, Upkeep.eligible("wash_vehicle", T.car, true))
    == "car_occupied", "occupied car is excluded")
T.car.occupied = false
T.car.engine = true
check(select(2, Upkeep.eligible("wash_vehicle", T.car, true))
    == "car_engine_on", "running car is excluded")
T.car.engine = false

-- A large camp may have many taps. All valid sinks must reach the route
-- chooser; eight inaccessible sinks must not hide a later usable one.
local oldGrid, oldChoice, oldZones = SC.GameplayUtil.gridSquare,
    SC.Navigation.selectInteraction, T.base.zones
local sinkTiles = {}
for x = 10, 18 do
    local tile = { x = x, y = 10, z = 0, objects = {} }
    local source = { square = tile, amount = 10 }
    function source:getSquare() return self.square end
    function source:isWaterSource() return true end
    function source:getFluidAmount() return self.amount end
    function source:isTaintedWater() return false end
    tile.objects[1], sinkTiles[x] = source, tile
end
T.base.zones = { { kind = "area", x1 = 10, x2 = 18, y1 = 10, y2 = 10, z = 0 } }
SC.GameplayUtil.gridSquare = function(x, y, z)
    if y == 10 and z == 0 and sinkTiles[x] then return sinkTiles[x] end
    return oldGrid(x, y, z)
end
local sinkChoices = 0
SC.Navigation.selectInteraction = function(_, _, key, choices)
    if key == "vehicle_wash_sink" then
        sinkChoices = #choices
        return choices[#choices]
    end
    return choices[1]
end
SC_REFUEL_TEST.clock(SC_REFUEL_TEST.clock() + 30001) -- expire the earlier scan
T.base.jobs, T.actor.inventory.items = {}, {}
T.blood.Front, emptyBucket.fluid.amount = 0.25, 0
T.waterStorage.container.items = { emptyBucket }
local manyQueued, manyWash = Upkeep.queue("wash_vehicle", T.car.id, true)
check(manyQueued == true, "wash can queue with nine camp sinks")
Upkeep.update(T.actor, {}, manyWash)
check(sinkChoices == 9 and manyWash.target.sourceKind == "sink",
    "wash scans beyond eight sinks before choosing an accessible water source")
Upkeep.cancel(T.actor, manyWash)

-- Navigation.selectInteraction keeps one resumable route survey per owner
-- table, restarts it when the choice key changes, and a route longer than one
-- search slice needs a second call. A wash with an empty vessel surveys a sink
-- and the vessel in the same beat, on one worker's base state.
local sliceChoice = SC.Navigation.selectInteraction
SC.Navigation.selectInteraction = function(_, owner, key, choices)
    local survey = owner.navigationChoice
    if not survey or survey.key ~= key then
        survey = { key = key, slices = 0 }
        owner.navigationChoice = survey
    end
    survey.slices = survey.slices + 1
    if survey.slices < 2 then return nil, "pending" end
    return choices[1], "selected"
end
T.base.jobs, T.actor.inventory.items = {}, {}
T.blood.Front, emptyBucket.fluid.amount = 0.25, 0
T.waterStorage.container.items = { emptyBucket }
local slicedQueued, slicedWash = Upkeep.queue("wash_vehicle", T.car.id, true)
local workerState, slicedReason = {}, nil
for _ = 1, 8 do
    local _, reason = Upkeep.update(T.actor, workerState, slicedWash)
    slicedReason = reason
    if slicedWash.target.sourceKind == "sink" then break end
end
check(slicedQueued == true and slicedWash.target.sourceKind == "sink",
    "a wash whose sink and vessel routes each need two slices still selects both: "
        .. tostring(slicedReason))
Upkeep.cancel(T.actor, slicedWash)
SC.Navigation.selectInteraction = sliceChoice
SC.GameplayUtil.gridSquare, SC.Navigation.selectInteraction, T.base.zones =
    oldGrid, oldChoice, oldZones

-- Tess's accepted wash orders disappeared as "upkeep_supply_exhausted".
-- Queue-time discovery does not prove this worker can reach the supplies.
T.base.jobs, T.actor.inventory.items = {}, {}
T.resetNative()
SC_REFUEL_TEST.clock(SC_REFUEL_TEST.clock() + 30001)
T.sink.amount, T.blood.Front, emptyBucket.fluid.amount = 10, 0.25, 0
T.waterStorage.container.items = { emptyBucket }
local accepted, waitingWash = Upkeep.queue("wash_vehicle", T.car.id, true)
check(accepted, "wash is accepted before surveying the worker's routes")
SC.Navigation.selectInteraction = function(_, _, key, choices)
    if key == "vehicle_wash_sink" then return nil, "unreachable" end
    return choices[1]
end
local workerState = {}
local handled, blockedReason, blocked, completed = Upkeep.update(T.actor, workerState, waitingWash)
check(not handled and blocked and not completed
    and blockedReason == "base_wash_sink_unreachable"
    and T.waterStorage.container.items[1] == emptyBucket
    and not T.native() and not emptyBucket.data.LF_UpkeepJobId,
    "an inaccessible sink pauses the accepted job without claiming success or moving its vessel")
SC.Navigation.selectInteraction = function(_, _, _, choices) return choices[1] end
SC_REFUEL_TEST.clock(SC_REFUEL_TEST.clock() + 180000)
handled, blockedReason = Upkeep.update(T.actor, workerState, waitingWash)
check(handled and blockedReason == "upkeep_supply_carried"
    and waitingWash.target.sourceKind == "sink",
    "the same wash resumes after the sink becomes reachable without expiring its preparation clock")
check(Upkeep.cancel(T.actor, waitingWash), "recovered wash returns its exact borrowed bucket")

T.base.jobs = {}
local _, depletedWash = Upkeep.queue("wash_vehicle", T.car.id, true)
T.waterStorage.container.items = {} -- taken after the order was accepted
handled, blockedReason, blocked, completed = Upkeep.update(T.actor, {}, depletedWash)
check(not handled and blocked and not completed and blockedReason == "base_wash_water_missing",
    "supplies disappearing after acceptance pauses rather than completes the wash")
T.waterStorage.container.items = { emptyBucket }
handled, blockedReason = Upkeep.update(T.actor, {}, depletedWash)
check(handled and blockedReason == "upkeep_supply_carried",
    "restocking resumes the original wash without another order")
check(Upkeep.cancel(T.actor, depletedWash), "restocked wash returns the vessel")

T.base.jobs = {}
local _, blockedStorage = Upkeep.queue("wash_vehicle", T.car.id, true)
SC.Navigation.selectInteraction = function(_, _, key, choices)
    if key == "vehicle_upkeep_empty_water" then return nil, "unreachable" end
    return choices[1]
end
handled, blockedReason, blocked, completed = Upkeep.update(T.actor, {}, blockedStorage)
check(not handled and blocked and not completed
    and blockedReason == "upkeep_supply_route_unreachable"
    and not emptyBucket.data.LF_UpkeepJobId,
    "an inaccessible storage route retains its own reason and no item receipt")
SC.Navigation.selectInteraction = function(_, _, _, choices) return choices[1] end
Upkeep.cancel(T.actor, blockedStorage)

T.base.jobs = {}
local _, drySink = Upkeep.queue("wash_vehicle", T.car.id, true)
Upkeep.update(T.actor, {}, drySink) -- borrow the empty bucket
T.sink.amount = 0
handled, blockedReason = Upkeep.update(T.actor, {}, drySink)
check(handled and blockedReason == "upkeep_returning_supply", "a dry sink first returns its borrowed vessel")
handled, blockedReason, blocked, completed = Upkeep.update(T.actor, {}, drySink)
check(not handled and blocked and not completed and blockedReason == "base_wash_sink_missing"
    and T.waterStorage.container.items[1] == emptyBucket
    and emptyBucket.data.LF_UpkeepJobId == nil and drySink.target.itemId == nil,
    "only after the exact vessel is home can a dry sink pause safely for a retry")
Upkeep.cancel(T.actor, drySink)
T.sink.amount = 10
SC.Navigation.selectInteraction = oldChoice
print("VEHICLE_UPKEEP_PASS checks=" .. tostring(checks))
