-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local Life, Work, U, Call = SC.BaseLife, SC.BaseWork, SC.GameplayUtil, SC.Call
local probes = assert(SC_TEST_CAPTURED_LOCALS.SCBaseLife)
local workProbes = assert(SC_TEST_CAPTURED_LOCALS.SCBaseWork)
local worker, other, patient = "worker", "other", "patient"
local actors = {}
for _, id in ipairs({worker, other, patient}) do
    actors[id] = {id = id, x = 100, y = 100, z = 0}
end
SC.Registry = {
    idOf = function(actor) return actor.id end,
    byId = function(id)
        if actors[id] then return {id = id, actor = actors[id], recruited = true} end
    end,
}
function U.gridSquare()
    return {haveStains = function() return false end}
end

local calls, gone, ownerFailure, retainFuelCargo, releaseFuelAffinity, job
local rows = {}

local function keys(values)
    local result = {}
    for key in pairs(values) do result[#result + 1] = key end
    table.sort(result)
    return result
end

-- The job is identified in tuples and owner arguments by identity. Its
-- persisted fields are recorded separately after every call.
local function encode(value)
    if value == nil then return "-" end
    if value == job then return "@job" end
    if value == -math.huge then return "-inf" end
    local kind = type(value)
    if kind == "string" then return string.format("%q", value) end
    if kind ~= "table" then
        assert(kind == "boolean" or kind == "number", "unexpected observation " .. kind)
        return tostring(value)
    end
    if value.id and value == actors[value.id] then return "@" .. value.id end
    local fields = {}
    for _, key in ipairs(keys(value)) do
        fields[#fields + 1] = tostring(key) .. "=" .. encode(value[key])
    end
    return "{" .. table.concat(fields, ",") .. "}"
end

local function tuple(...)
    local values = Call.pack(...)
    local parts = {}
    for index = 1, values.n do parts[index] = encode(values[index]) end
    return values.n .. "(" .. table.concat(parts, ",") .. ")"
end

local function trace(name, ...)
    calls[#calls + 1] = name .. tuple(...)
end

local function action(name, reply)
    return function(...)
        trace(name, ...)
        if ownerFailure then return false, "matrix_owner_refused" end
        return true, reply or name
    end
end

local function query(name, result)
    return function(...)
        trace(name, ...)
        return result
    end
end

for _, name in ipairs({
    "LogYard", "VehicleUnload", "VehicleRefuel", "GeneratorServices", "GeneratorRefuel", "VehicleUpkeep",
}) do
    SC[name] = {
        cancel = function(...)
            trace(name .. ".cancel", ...)
            if ownerFailure then return false, "matrix_owner_refused" end
            return true, retainFuelCargo and "base_cargo_retained" or name .. ".cancel"
        end,
        releaseAffinity = function(actor, row)
            trace(name .. ".releaseAffinity", actor, row)
            if ownerFailure then return false, "matrix_owner_refused" end
            if releaseFuelAffinity then row.assignedId = nil end
            return true, name .. ".releaseAffinity"
        end,
    }
end
SC.LogYard.canClaim = query("LogYard.canClaim", true)
function SC.LogYard.tile(x, y, z)
    trace("LogYard.tile", x, y, z)
    if x == 100 and y == 100 and z == 0 then return {} end
end
function SC.LogYard.cancelUnstack(actor, row)
    trace("LogYard.cancelUnstack", actor, row)
    if ownerFailure then return false, "matrix_owner_refused" end
    row.target.yardUnstack = nil
    return true, "log_yard_unstack_cancelled"
end
SC.LogYard.releaseUnstackAffinity = action("LogYard.releaseUnstackAffinity")
for _, name in ipairs({"TrapperWork", "TrapCraftWork", "ForagerWork", "FloorSort", "BandageWashing"}) do
    SC[name] = {cancel = action(name .. ".cancel")}
end
SC.FloorSort.retryReady = query("FloorSort.retryReady", true)
SC.FloorSort.pauseJob = action("FloorSort.pauseJob")
SC.FloorSort.update = query("FloorSort.update", true)
function SC.BandageWashing.needsReview(row)
    trace("BandageWashing.needsReview", row)
    return row.type == "wash_dressings" and row.target.dressingBatch ~= nil
        and row.target.dressingReview == true
end
function SC.BandageWashing.cancel(actor, row, reason)
    trace("BandageWashing.cancel", actor, row, reason)
    if ownerFailure then return false, "matrix_owner_refused" end
    if row.target.dressingReview then return true, "dressing_wash_quarantined" end
    row.target.dressingBatch = nil
    return true, "dressings_returned"
end
function SC.BandageWashing.reconcileExpiredJob(row, ownerId)
    trace("BandageWashing.reconcileExpiredJob", row, ownerId)
    if ownerFailure then return false, "matrix_owner_refused" end
    row.target.dressingBatch = nil
    return true, "expired_dressing_job_settled"
end
SC.ChefWork = {
    cancelJob = action("ChefWork.cancelJob"),
    reconcileExpiredJob = action("ChefWork.reconcileExpiredJob"),
    forgetGoneJob = action("ChefWork.forgetGoneJob"),
}
local cancelPreserve = action("Preserve.cancelActor")
SC.Preserve = {
    claimable = function(row) return row.target.phase ~= "review" end,
    cancelJob = action("Preserve.cancelJob"),
    pauseJob = action("Preserve.pauseJob"),
    retireWorker = action("Preserve.retireWorker"),
    cancelActor = function(...)
        -- The real owner does nothing when this actor has no preservation work.
        if job and job.type == "preserve" then return cancelPreserve(...) end
        return true
    end,
}
SC.FarmWork = {
    cancelJob = action("FarmWork.cancelJob"),
    forgetGoneJob = action("FarmWork.forgetGoneJob"),
}
-- Ordinary cases use loaded owners. Individual fault cases remove actor
-- cancellation explicitly when they test a partially loaded module.
for _, name in ipairs({"FarmWork", "ChefWork", "FloorSort", "BandageWashing"}) do
    SC[name].cancelActor = SC[name].cancelActor or function() return true end
end
SC.Commands = {cancelBaseJob = action("Commands.cancelBaseJob")}
SC.RadioWork = {
    pause = action("RadioWork.pause"),
    pauseJob = action("RadioWork.pauseJob"),
}
SC.Production = {
    reconcileExpiredJob = action("Production.reconcileExpiredJob"),
    forgetGoneWorker = action("Production.forgetGoneWorker"),
}
SC.WorkTransport = {forgetGoneWorker = action("WorkTransport.forgetGoneWorker")}
SC.MedicalVisits = {
    isJob = function(row)
        return type(row) == "table" and row.type == "replace_bandage"
            and type(row.target) == "table" and type(row.target.patientId) == "string"
    end,
    cancel = action("MedicalVisits.cancel"),
    releaseGoneMedic = action("MedicalVisits.releaseGoneMedic"),
    reconcileExpiredJob = action("MedicalVisits.reconcileExpiredJob"),
    cancelActor = action("MedicalVisits.cancelActor"),
}
SC.Lifecycle = {isGone = function(id) return gone[id] == true end}
SC.NativeActions = {isWorkActive = function() return false end}
SC.CampCraft = {allows = query("CampCraft.allows", true)}
SC.SortBatch = {
    update = function() end,
    releaseGone = query("SortBatch.releaseGone", false),
    savedForActor = function() return nil end,
}
SC.AnimalWork = {
    allowsWorkReach = query("AnimalWork.allowsWorkReach", true),
    retryDelay = function() return nil end,
}

-- Keep the real work routes and record where BaseLife crosses into them.
for _, name in ipairs({"cancelJob", "reconcileExpiredJob"}) do
    local run = Work[name]
    Work[name] = function(...)
        trace("BaseWork." .. name, ...)
        return run(...)
    end
end

local kindTargets = {
    preserve = function(target) target.phase = "load" end,
    clean = function(target) target.cleanLoans = {tool = {id = 7}} end,
    wash_dressings = function(target) target.dressingBatch = {owner = worker, id = "batch"} end,
    sort_floor = function(target) target.floorCargo = {owner = worker, id = "floor"} end,
    farm = function(target) target.zoneId = "farm" end,
    unload_vehicle = function(target) target.zoneId = "parking" end,
    gather_materials = function(target) target.orderId = "gather" end,
    production = function(target) target.orderId = "production" end,
}

local function setup(kind, options)
    options = options or {}
    SC_TEST_CLOCK = 1000
    Life.reset()
    local created, base = Life.create({x = 100, y = 100, z = 0}, "Matrix camp")
    assert(created)
    base.zones[#base.zones + 1] = {id = "parking", kind = "parking", x1 = 100, x2 = 100, y1 = 100, y2 = 100, z = 0}
    base.zones[#base.zones + 1] = {id = "farm", kind = "farm", x1 = 113, x2 = 113, y1 = 100, y2 = 100, z = 0}
    assert(Life.setTrapSites({{x = 100, y = 100, z = 0}}))
    assert(Life.restoreResident(worker, {present = true, value = {
        baseId = base.id, role = options.role or "generalist", duty = true,
    }}))

    local target = {x = 100, y = 100, z = 0, objectId = "generator", vehicleId = 1}
    if kindTargets[kind] then kindTargets[kind](target) end
    if options.receipt == "medical" then
        target.patientId = patient
        target.medicalVisit = {owner = worker}
    elseif options.receipt == "unstack" then
        target.yardUnstack = {ownerId = worker}
    elseif options.receipt == "fuel" then
        target.stage = "selected"
    elseif options.receipt == "no_dressings" then
        target.dressingBatch = nil
    elseif options.receipt == "dressing_review" then
        target.dressingReview = true
    elseif options.receipt == "animal" then
        target.animal = true
    elseif options.receipt == "broken_target" then
        target.x, target.z, target.objectId, target.vehicleId, target.zoneId = 900, 1, nil, -1, "missing"
    end

    job = {
        id = "job", type = kind, target = target, priority = 2, recipeId = "recipe",
        state = options.state or "active", assignedId = worker, reservedBy = worker,
        attempts = 2, retryAt = 0, leaseUntil = SC_TEST_CLOCK + 5000, blocker = "prior",
    }
    if options.state == "pending" or options.state == "blocked" then job.reservedBy = nil end
    if options.unassigned then job.assignedId = nil end
    if options.otherAssignment then job.assignedId = other end
    if options.otherHolder then job.reservedBy = other end
    base.jobs[1] = job
    local orderWorker = options.otherAssignment and other or worker
    -- Keep a second worker for the death path so order retirement removes one
    -- assignment without going through unrelated whole-order shutdown.
    base.production.orders[1] = {id = "production", state = "running", operation = "collect_bodies",
        workers = {orderWorker, patient}, settings = {fromLumber = true}}
    base.work.orders[1] = {id = "gather", state = "running", zoneId = "lumber",
        workers = {orderWorker, patient}}
    base.zones[#base.zones + 1] = {id = "lumber", kind = "lumber", x1 = 113, x2 = 113, y1 = 100, y2 = 100, z = 0}
    if options.missingOrder then job.target.orderId = "absent" end

    calls, gone, ownerFailure = {}, {}, options.ownerFailure
    retainFuelCargo, releaseFuelAffinity = options.retainFuelCargo, options.releaseFuelAffinity
    if options.gone then gone[options.gone] = true end
    workProbes.states[actors[worker]] = options.workState and {jobId = job.id} or nil
    return base
end

local function observe(kind, operation, scenario, options, invoke)
    local base = setup(kind, options)
    local missing = options.missingOwner
    local original = missing and SC[missing]
    if missing then SC[missing] = nil end
    local result = tuple(invoke(base, job))
    if missing then SC[missing] = original end
    local fields = {}
    local order = kind == "production" and base.production.orders[1]
        or kind == "gather_materials" and base.work.orders[1] or nil
    local state = {
        attached = base.jobs[1] == job, state = job.state, reservedBy = job.reservedBy,
        assignedId = job.assignedId, blocker = job.blocker, attempts = job.attempts,
        retryAt = job.retryAt, leaseUntil = job.leaseUntil,
    }
    if order then state.order = {state = order.state, workers = order.workers} end
    if job.target.dressingBatch then state.dressingBatch = job.target.dressingBatch end
    if job.target.dressingReview then state.dressingReview = job.target.dressingReview end
    if job.target.cleanLoans then state.cleanLoans = job.target.cleanLoans end
    if job.target.yardUnstack then state.yardUnstack = job.target.yardUnstack end
    for _, key in ipairs({
        "attached", "state", "reservedBy", "assignedId", "blocker", "attempts", "retryAt",
        "leaseUntil", "order", "dressingBatch", "dressingReview", "cleanLoans", "yardUnstack",
    }) do
        fields[#fields + 1] = key .. "=" .. encode(state[key])
    end
    rows[#rows + 1] = table.concat({
        kind, operation, scenario, "return=" .. result,
        "calls=" .. table.concat(calls, ","), table.concat(fields, " "),
    }, " | ")
end

local blockReasons = {
    "animal_action_incomplete", "animal_audit_pending", "animal_care_unavailable",
    "animal_carry_capacity_low", "animal_device_unavailable", "animal_zone_unavailable",
    "base_storage_changed", "base_storage_unloaded", "base_storage_withdrawals_disabled",
    "base_supply_moved", "base_supply_reserved", "base_tire_pump_missing",
    "base_wash_sink_missing", "base_wash_sink_unreachable", "base_wash_water_missing",
    "car_unload_storage_full_or_missing", "cleaning_carry_capacity_low", "cleaning_cleaner_missing",
    "cleaning_supply_changed", "cleaning_tool_missing", "cleaning_transfer_no_progress",
    "cleaning_water_or_bucket_missing", "cleaning_water_source_changed",
    "cleaning_water_unreachable", "computer_no_access", "computer_unavailable",
    "destination_full", "dressing_stock_missing", "dressing_storage_missing",
    "dressing_wash_uncertain", "farm_outside_night", "farm_supply_missing",
    "farm_target_unloaded", "farm_water_plot_unreachable", "floor_source_unloaded",
    "floor_storage_full", "floor_storage_missing", "floor_storage_unavailable",
    "floor_trash_pile_missing", "floor_trash_pile_unavailable", "floor_worker_full",
    "haul_cargo_returned", "haul_destinations_full", "log_yard_rope_missing",
    "log_yard_rope_moved", "log_yard_unloaded", "matrix_unrecognized", "no_sortable_supply",
    "no_water_for_bandages", "radio_work_computer_missing", "radio_work_interrupted",
    "radio_work_locked", "radio_work_no_power", "radio_work_radio_missing",
    "trapper_approach_unavailable", "trapper_knife_missing", "trapper_site_obstructed",
    "trapper_site_unloaded", "trapper_storage_full_or_unavailable", "trapper_trap_missing",
    "unsafe_area", "upkeep_supply_route_no_candidates", "upkeep_supply_route_unreachable",
    "work_side_blocked", "work_side_busy",
}

local function cancelJob() return Life.cancelJob(job.id) end
local function releaseJob() return Life.releaseJob(job.id, job.reservedBy, "matrix_release") end
local function claimJob() return Life.claimJob(worker) end
local function workReach() return Life.jobAllowsWorkReach(job) end
local function retireResidentJob(base) return probes.retireResidentJob(base, job, 1, worker) end
local function releaseGoneWorkerJob() return Life.releaseGoneWorkerJob(job) end
local function workCancelJob() return Work.cancelJob(job.id, job.reservedBy, "base_job_cancelled") end
local function workCancelActor() return Work.cancel(actors[worker], "matrix_cancel") end
local function reconcileExpiredJob() return Work.reconcileExpiredJob(job, worker) end

local operations = {
    {name = "cancelJob", run = cancelJob},
    {name = "releaseJob", run = releaseJob},
    {name = "claimJob", run = claimJob, pending = true},
    {name = "jobAllowsWorkReach", run = workReach},
    {name = "retireResidentJob", run = retireResidentJob, gone = worker},
    {name = "releaseGoneWorkerJob", run = releaseGoneWorkerJob, gone = worker},
    {name = "BaseWork.cancelJob", run = workCancelJob},
    {name = "BaseWork.reconcileExpiredJob", run = reconcileExpiredJob},
}

local types, roles = keys(Life.JOB_TYPES), keys(Life.ROLES)
assert(#types > 0 and #roles > 0)
for _, kind in ipairs(types) do
    for _, operation in ipairs(operations) do
        observe(kind, operation.name, "ordinary", {
            state = operation.pending and "pending" or "active",
            gone = operation.gone, workState = operation.run == cancelJob or operation.run == workCancelJob,
        }, operation.run)
    end
    observe(kind, "cancelJob", "owner-refused", {ownerFailure = true, workState = true}, cancelJob)
    observe(kind, "cancelJob", "pending-no-owner", {state = "pending", unassigned = true}, cancelJob)
    observe(kind, "cancelJob", "gone-worker", {gone = worker, workState = true}, cancelJob)
    observe(kind, "releaseJob", "owner-refused", {ownerFailure = true}, releaseJob)
    observe(kind, "releaseJob", "pending-no-owner", {state = "pending", unassigned = true}, releaseJob)
    observe(kind, "claimJob", "different-assignment", {state = "pending", otherAssignment = true}, claimJob)
    observe(kind, "claimJob", "retry-due", {state = "blocked"}, claimJob)
    observe(kind, "jobAllowsWorkReach", "bad-target", {receipt = "broken_target"}, workReach)
    observe(kind, "retireResidentJob", "different-live-holder", {gone = worker, otherHolder = true}, retireResidentJob)
    observe(kind, "retireResidentJob", "different-assignment", {gone = worker, otherAssignment = true}, retireResidentJob)
    observe(kind, "releaseGoneWorkerJob", "still-live", {}, releaseGoneWorkerJob)
    observe(kind, "BaseWork.cancelJob", "without-driver-state", {}, workCancelJob)
    observe(kind, "BaseWork.cancel", "ordinary", {workState = true}, workCancelActor)
    observe(kind, "BaseWork.reconcileExpiredJob", "gone-worker", {gone = worker}, reconcileExpiredJob)
    for _, role in ipairs(roles) do
        observe(kind, "jobScore", role, {role = role, state = "pending"}, function()
            return probes.jobScore(worker, job)
        end)
        observe(kind, "jobScore", role .. "-unassigned",
            {role = role, state = "pending", unassigned = true}, function()
                return probes.jobScore(worker, job)
            end)
    end
    for _, reason in ipairs(blockReasons) do
        observe(kind, "blockJob", reason, {}, function() return Life.blockJob(job.id, worker, reason) end)
    end
    observe(kind, "blockJob", "no-reason", {}, function() return Life.blockJob(job.id, worker) end)
end

for _, operation in ipairs(operations) do
    observe("replace_bandage", operation.name, "medical-visit", {
        receipt = "medical", state = operation.pending and "pending" or "active", gone = operation.gone,
    }, operation.run)
end
observe("replace_bandage", "retireResidentJob", "medical-patient", {receipt = "medical", gone = patient},
    function(base) return probes.retireResidentJob(base, job, 1, patient) end)
observe("replace_bandage", "blockJob", "medical-visit", {receipt = "medical"},
    function() return Life.blockJob(job.id, worker, "unsafe_area") end)
observe("wash_dressings", "releaseJob", "no-batch", {receipt = "no_dressings"}, releaseJob)
observe("wash_dressings", "releaseJob", "quarantined-batch", {receipt = "dressing_review", state = "blocked"}, releaseJob)
observe("wash_dressings", "BaseWork.reconcileExpiredJob", "owner-refused", {ownerFailure = true}, reconcileExpiredJob)
for _, recovery in ipairs({
    {name = "transient-with-batch", reason = "base_storage_unloaded", receipt = nil},
    {name = "uncertain-with-batch", reason = "dressing_wash_uncertain", receipt = nil},
    {name = "uncertain-review", reason = "dressing_wash_uncertain", receipt = "dressing_review"},
}) do
    observe("wash_dressings", "blockJob+claimJob", recovery.name, {receipt = recovery.receipt}, function()
        local batch = job.target.dressingBatch
        local blocked, row = Life.blockJob(job.id, worker, recovery.reason)
        assert(blocked and row == job and row.target.dressingBatch == batch
            and row.assignedId == worker and row.reservedBy == nil, "blocked wash keeps its exact batch")
        SC_TEST_CLOCK = job.retryAt + 1
        local resumed, why = Life.claimJob(worker)
        if recovery.receipt then
            assert(not resumed and job.state == "blocked", "wash under review stays parked")
        else
            assert(resumed == row and resumed.target.dressingBatch == batch, "the medic resumes the same batch")
        end
        return resumed, why
    end)
end
for _, pair in ipairs({{"trap", "trapper"}, {"trap_supply", "trapper"}, {"forage", "forager"}, {"cook", "chef"}, {"preserve", "chef"}}) do
    observe(pair[1], "claimJob", pair[2], {state = "pending", role = pair[2]}, claimJob)
end
for _, kind in ipairs({"production", "gather_materials"}) do
    observe(kind, "jobAllowsWorkReach", "missing-order", {missingOrder = true}, workReach)
end
observe("wash_dressings", "BaseWork.reconcileExpiredJob", "no-batch", {receipt = "no_dressings"}, reconcileExpiredJob)
observe("farm", "jobAllowsWorkReach", "animal", {receipt = "animal"}, workReach)
local fuelOwners = {
    stack_logs = "LogYard", unload_vehicle = "VehicleUnload", refuel_vehicle = "VehicleRefuel",
    refuel_generator = "GeneratorRefuel", generator_service = "GeneratorServices",
    inflate_tires = "VehicleUpkeep", wash_vehicle = "VehicleUpkeep",
}
for _, kind in ipairs(keys(fuelOwners)) do
    local owner = fuelOwners[kind]
    observe(kind, "BaseWork.reconcileExpiredJob", "fuel-receipt-live", {receipt = "fuel"}, reconcileExpiredJob)
    observe(kind, "BaseWork.reconcileExpiredJob", "fuel-receipt-gone", {receipt = "fuel", gone = worker}, reconcileExpiredJob)
    observe(kind, "BaseWork.cancelJob", "owner-module-missing", {missingOwner = owner}, workCancelJob)
    observe(kind, "releaseJob", "owner-module-missing", {missingOwner = owner}, releaseJob)
    observe(kind, "BaseWork.cancel", "owner-module-missing", {missingOwner = owner, workState = true}, workCancelActor)
    observe(kind, "releaseJob", "cargo-retained", {retainFuelCargo = true}, releaseJob)
    observe(kind, "BaseWork.cancel", "cargo-retained", {retainFuelCargo = true, workState = true}, workCancelActor)
    observe(kind, "claimJob", "cleared-affinity",
        {state = "pending", otherAssignment = true, releaseFuelAffinity = true}, claimJob)
    observe(kind, "blockJob", "cleared-affinity", {releaseFuelAffinity = true},
        function() return Life.blockJob(job.id, worker, "matrix_unrecognized") end)
end
for _, kind in ipairs({"inflate_tires", "wash_vehicle"}) do
    observe(kind, "blockJob", "upkeep-receipt-keeps-long-retry", {receipt = "fuel"}, function()
        return Life.blockJob(job.id, worker, "upkeep_supply_route_unreachable", 3600000)
    end)
end
for _, kind in ipairs({"stack_logs", "fetch"}) do
    observe(kind, "cancelJob", "yard-unstack", {receipt = "unstack", workState = true}, cancelJob)
    observe(kind, "claimJob", "yard-unstack", {receipt = "unstack", state = "pending"}, claimJob)
    observe(kind, "BaseWork.reconcileExpiredJob", "yard-unstack", {receipt = "unstack"}, reconcileExpiredJob)
end

do
    Life.reset()
    assert(Life.create({x = 100, y = 100, z = 0}, "Fetch compatibility"))
    local accepted, queued = Life.enqueueJob({type = "fetch", assignedId = worker,
        target = {sourceStorageId = "source", destinationStorageId = "destination"}})
    assert(accepted and queued.type == "fetch" and queued.assignedId == worker,
        "the public enqueue API still accepts Fetch")
    local saved = Life.export()
    Life.reset()
    local restored, why = Life.restore(saved)
    assert(restored, why)
    local recovered = Life.job(queued.id)
    assert(recovered and recovered.type == "fetch" and recovered.assignedId == worker
        and recovered.target.sourceStorageId == "source"
        and recovered.target.destinationStorageId == "destination", "saved Fetch identity and route survive reload")
end

do
    Life.reset()
    local made, base = Life.create({x = 100, y = 100, z = 0}, "Haul compatibility")
    assert(made)
    local spec = {type = "haul", priority = 4, assignedId = worker,
        target = {sourceCategory = "general", destinationCategory = "tools"}}
    local accepted = Call.pack(Life.enqueueJob(spec))
    local targeted = accepted[2]
    assert(accepted.n == 2 and accepted[1] == true and targeted.type == "sort"
        and targeted.singleItemTransfer == true and spec.type == "haul",
        "the public Haul request keeps its return shape and explicit transfer route")
    local okay, ordinary = Life.enqueueJob({type = "haul", target = {}})
    assert(okay and ordinary.type == "sort" and ordinary.singleItemTransfer == nil,
        "an untargeted Haul uses ordinary Sort")
    local valid, malformed = Life.enqueueJob({type = "haul", target = 7})
    assert(valid and malformed.type == "sort" and malformed.target == 7
        and malformed.singleItemTransfer == nil, "scalar legacy targets remain readable")

    local saved = Life.export()
    local oldRows = saved.bases[base.id].jobs
    oldRows[1].type, oldRows[1].singleItemTransfer, oldRows[1].state = "haul", nil, "blocked"
    oldRows[1].blocker, oldRows[1].retryAt = "haul_cargo_owner_unknown", 8000
    local ids, metadata = {}, {}
    for index = 1, 20 do ids[index] = 70 + index end
    for index = 1, 40 do metadata["value" .. index] = index end
    oldRows[1].target.stockBatch = {owner = worker, sourceId = "storage:source",
        destinationId = "storage:destination", ids = ids, phase = "deposit", assigned = true}
    oldRows[1].target.metadata = metadata
    oldRows[2].type = "haul"
    oldRows[3].type = "haul"
    Life.reset()
    local restored, why = Life.restore(saved)
    assert(restored, why)
    local recovered = assert(Life.job(targeted.id))
    assert(recovered.type == "sort" and recovered.singleItemTransfer == true
        and recovered.state == "blocked" and recovered.assignedId == worker
        and recovered.reservedBy == nil and recovered.retryAt == 8000
        and recovered.target.sourceCategory == "general" and recovered.target.destinationCategory == "tools",
        "cold Haul restore preserves job identity, targeted transfer and lease recovery")
    local batch = recovered.target.stockBatch
    assert(batch.owner == worker and batch.sourceId == "storage:source"
        and batch.destinationId == "storage:destination" and batch.ids[1] == 71
        and #batch.ids == 20 and batch.ids[20] == 90 and batch.phase == "deposit"
        and recovered.target.metadata.value40 == 40 and oldRows[1].type == "haul",
        "the saved receipt retains exact native IDs without mutating the input save")
    SC.SortBatch.waitingForOwner = function() return false end
    local queued, blocked = workProbes.auditSorting(Life.active(), nil, {})
    assert(queued == false and blocked == "sorting_already_queued"
        and #Life.active().jobs == 3 and Life.job(ordinary.id).type == "sort",
        "overlapping saved rows keep both IDs and the audit adds no duplicate Sort")
    local secondSave = Life.export()
    Life.reset()
    assert(Life.restore(secondSave))
    recovered = assert(Life.job(targeted.id))
    assert(recovered.type == "sort" and recovered.singleItemTransfer == true
        and recovered.target.stockBatch.ids[2] == 72
        and Life.job(ordinary.id).singleItemTransfer == nil and Life.job(malformed.id).target == 7,
        "repeated save normalization preserves routing and the original receipt")
end

do
    Life.reset()
    local made, base = Life.create({x = 100, y = 100, z = 0}, "Maintain compatibility")
    assert(made)
    assert(Life.restoreResident(worker, {present = true, value = {
        baseId = base.id, role = "maintainer", duty = true,
    }}))
    SC.BaseObjectRef = {
        describe = function(object) return object end,
        normalize = function(object) return object end,
        serial = function() return 1 end,
    }
    local marked, target = Life.registerMaintenanceTarget({
        x = 100, y = 100, z = 0, objectIndex = 0, objectId = "object:100:100:0:1",
    }, "maintain")
    assert(marked and target.kind == "maintain", "maintenance target retains its separate native kind")
    local request = {type = "maintain", priority = 4, assignedId = worker,
        target = {x = 100, y = 100, z = 0, maintenanceId = target.id}}
    local accepted = Call.pack(Life.enqueueJob(request))
    local row = accepted[2]
    assert(accepted.n == 2 and accepted[1] == true and row.type == "repair"
        and row.assignedId == worker and row.target.maintenanceId == target.id and request.type == "maintain",
        "the public Maintain request keeps its return shape and queues Repair")
    local okay, otherRow = Life.enqueueJob({type = "maintain", target = 7, assignedId = other})
    assert(okay and otherRow.type == "repair" and otherRow.target == 7, "legacy scalar target remains readable")
    local saved = Life.export()
    local oldRows = saved.bases[base.id].jobs
    oldRows[1].type, oldRows[2].type = "maintain", "maintain"
    oldRows[1].state, oldRows[1].reservedBy = "active", worker
    Life.reset()
    local restored, why = Life.restore(saved)
    assert(restored, why)
    local recovered = assert(Life.job(row.id))
    assert(recovered.type == "repair" and recovered.assignedId == worker
        and recovered.state == "pending" and recovered.reservedBy == nil
        and recovered.target.maintenanceId == target.id and oldRows[1].type == "maintain"
        and Life.active().maintenanceTargets[1].kind == "maintain",
        "cold restore migrates the existing job ID without converting the maintenance target")
    local secondSave = Life.export()
    Life.reset()
    assert(Life.restore(secondSave) and Life.job(row.id).type == "repair"
        and Life.job(otherRow.id).target == 7, "repeated restore keeps the migrated Repair jobs")
    gone[worker] = nil
    local claimed = Life.claimJob(worker)
    assert(claimed and claimed.id == row.id, "the assigned maintainer claims the migrated Repair")
    local desired
    SC.Commands.export = function() return {} end
    SC.Downtime = {update = function(_, _, _, kind)
        desired = kind
        return true, "repair_active"
    end}
    assert(Work.update(actors[worker], nil, {}) and desired == "repair",
        "the migrated job executes through the Repair work route")
    claimed.type, desired = "maintain", nil
    assert(Work.update(actors[worker], nil, {}) and desired == "repair",
        "a pre-existing runtime Maintain row still executes Repair")
    claimed.type = "repair"
    gone[worker] = true
    assert(Life.forgetGoneResident(worker) and Life.job(row.id) == nil
        and Life.job(otherRow.id).assignedId == other
        and Life.active().maintenanceTargets[1].kind == "maintain",
        "Repair retirement removes the gone worker's job and leaves other jobs and maintenance targets intact")
    local removed, cancelled = Life.cancelJob(otherRow.id)
    assert(removed and cancelled.type == "repair" and Life.job(otherRow.id) == nil,
        "a restored scalar target does not interrupt unrelated claims or block cancellation")
end

for _, kind in ipairs({"fetch", "sort"}) do
    for _, exit in ipairs({"block", "release"}) do
        setup(kind)
        local cargo = {owner = worker, ids = {7}, sourceStorageId = "source"}
        if kind == "sort" then job.target.stockBatch = cargo end
        local runtime = {jobId = job.id, cargo = cargo}
        workProbes.states[actors[worker]] = runtime
        local released, row
        if exit == "block" then released, row = Life.blockJob(job.id, worker, "destination_full")
        else released, row = Life.releaseJob(job.id, worker, "matrix_release") end
        assert(released and row == job and job.assignedId == worker and job.reservedBy == nil)
        assert(workProbes.states[actors[worker]] == runtime and runtime.cargo == cargo
            and (kind ~= "sort" or job.target.stockBatch == cargo), "lease exit keeps exact stock cargo")
        workProbes.states[actors[worker]] = nil
    end
end

for _, exit in ipairs({"block", "release"}) do
    setup("clean")
    local loans = job.target.cleanLoans
    local released, row
    if exit == "block" then released, row = Life.blockJob(job.id, worker, "cleaning_tool_missing")
    else released, row = Life.releaseJob(job.id, worker, "matrix_release") end
    assert(released and row == job and job.assignedId == worker and job.reservedBy == nil
        and job.target.cleanLoans == loans and loans.tool.id == 7, "cleaning lease exit retains exact loans")
end

-- An unavailable exact owner must not be replaced by another controller or
-- lose its recorded work. Retry the same receipt once its owner returns.
do
    local unavailable = "base_work_cancel_unavailable"
    local function retained(kind, operation, options, invoke, result)
        observe(kind, operation, "exact-owner-unavailable-with-claim", options, function(base, row)
            local state, holder, assigned, lease, retry, blocker = row.state, row.reservedBy,
                row.assignedId, row.leaseUntil, row.retryAt, row.blocker
            local target = row.target
            local stage = target.stage
            local reply = Call.pack(invoke(base, row))
            assert(reply[1] == result and (operation == "claimJob" or reply[2] == unavailable),
                kind .. " " .. operation .. " must refuse a missing exact owner")
            assert(base.jobs[1] == row and row.state == state and row.reservedBy == holder
                and row.assignedId == assigned and row.target == target and target.stage == stage
                and row.leaseUntil == lease and row.retryAt == retry and row.blocker == blocker,
                kind .. " " .. operation .. " changed outstanding work")
            return Call.unpack(reply)
        end)
    end
    for _, kind in ipairs(keys(fuelOwners)) do
        local name = fuelOwners[kind]
        retained(kind, "cancelJob", {missingOwner = name, receipt = "fuel"}, cancelJob, false)
        retained(kind, "blockJob", {missingOwner = name, receipt = "fuel"},
            function() return Life.blockJob(job.id, worker, "matrix_unrecognized", 1000) end, false)
        retained(kind, "claimJob", {missingOwner = name, receipt = "fuel", state = "blocked"}, claimJob, nil)
        retained(kind, "retireResidentJob", {missingOwner = name, receipt = "fuel", gone = worker},
            retireResidentJob, false)
        retained(kind, "BaseWork.reconcileExpiredJob", {missingOwner = name, receipt = "fuel", gone = worker},
            reconcileExpiredJob, false)
        -- The item/native token can be in the owner's own saved fields even
        -- when BaseWork has no local actor state left after loading a save.
        retained(kind, "BaseWork.cancel", {missingOwner = name, receipt = "fuel", state = "pending"},
            workCancelActor, false)

        observe(kind, "cancelJob", "exact-owner-unavailable-idle", {
            missingOwner = name, state = "pending", unassigned = true,
        }, function()
            local okay, row = cancelJob()
            assert(okay == true and row == job, kind .. " idle job could not be cancelled")
            return okay, row
        end)

        observe(kind, "cancelJob", "exact-owner-returns", {receipt = "fuel"}, function(_, row)
            local owner = SC[name]
            SC[name] = nil
            local stopped, why = Life.cancelJob(row.id)
            assert(stopped == false and why == unavailable and row.target.stage == "selected")
            SC[name] = owner
            local okay, result = Life.cancelJob(row.id)
            assert(okay == true and result == row and calls[#calls] == name .. ".cancel" .. tuple(actors[worker], row),
                kind .. " recovered through a different owner")
            return okay, result
        end)
    end

    local savedFields = {
        generator_service = "serviceStarted", stack_logs = "outputNativeId",
        refuel_generator = "canBefore", wash_vehicle = "fillBefore",
    }
    for _, kind in ipairs(keys(savedFields)) do
        local field = savedFields[kind]
        -- The native receipt can survive save normalization without its lease.
        observe(kind, "releaseJob", "exact-owner-missing-saved-field", {
            missingOwner = fuelOwners[kind], state = "blocked", unassigned = true,
        }, function(_, row)
            local value = field == "serviceStarted" and true or 71
            row.target[field] = value
            row.retryAt = 80000
            local okay, why = Life.releaseJob(row.id, nil, "matrix_release")
            assert(okay == false and why == unavailable and row.state == "blocked"
                and row.retryAt == 80000 and row.target[field] == value)
            okay, why = Life.retryJob(row.id)
            assert(okay == false and why == unavailable and row.retryAt == 80000)
            return okay, why
        end)
    end

    for _, kind in ipairs({"build", "fetch"}) do
        for _, probe in ipairs({
            {name = "cancelJob", run = cancelJob, expect = false},
            {name = "BaseWork.reconcileExpiredJob", run = reconcileExpiredJob, expect = false},
            {name = "claimJob", run = claimJob},
            {name = "BaseWork.cancel", run = workCancelActor, expect = false},
        }) do
            observe(kind, probe.name, "independent-yard-owner-missing", {
                receipt = "unstack", missingOwner = "LogYard", state = "pending", unassigned = true,
            }, function(base, row)
                local reply = Call.pack(probe.run(base, row))
                assert(reply[1] == probe.expect and (probe.name == "claimJob" or reply[2] == unavailable))
                assert(base.jobs[1] == row and row.target.yardUnstack.ownerId == worker
                    and row.state == "pending" and row.assignedId == nil and row.reservedBy == nil,
                    "independent yard claim changed while its owner was missing")
                return Call.unpack(reply)
            end)
        end
    end

    observe("refuel_vehicle", "completeJob", "exact-updater-available-without-cancel", {
        receipt = "fuel",
    }, function(base, row)
        local owner = SC.VehicleRefuel
        SC.VehicleRefuel = {update = function() end}
        local okay, result = Life.completeJob(row.id, worker, "verified_refuel_complete")
        SC.VehicleRefuel = owner
        assert(okay == true and result == row and base.jobs[1] == nil)
        return okay, result
    end)
    observe("refuel_vehicle", "BaseWork.cancelJob", "actorless-malformed-idle", {
        state = "pending", unassigned = true,
    }, function(_, row)
        local target = row.target
        row.target = 7
        local okay, why = workCancelJob()
        row.target = target
        assert(okay == true and why == "base_job_not_started")
        return okay, why
    end)
end

do
    setup("stack_logs", {state = "pending", unassigned = true})
    local yard = SC.LogYard
    SC.LogYard = nil
    job.target.logs = {{id = 71}}
    local cancelled, why = Life.cancelJob(job.id)
    assert(cancelled == false and why == "base_work_cancel_unavailable"
        and Life.job(job.id) == job, "saved log receipts wait for the exact yard owner")
    job.target.logs = {}
    assert(Life.cancelJob(job.id) == true, "an empty saved log list needs no settlement")
    SC.LogYard = yard
end

-- Non-fuel receipts may be stored on the job, in the camp, or in the
-- medic's patient visit. A missing handler cannot silently finish the work.
do
    local unavailable = "base_work_cancel_unavailable"
    local cases = {
        trap = {name = "TrapperWork"}, trap_supply = {name = "TrapCraftWork"},
        camp_craft = {name = "TrapCraftWork"}, forage = {name = "ForagerWork"},
        farm = {name = "FarmWork"}, cook = {name = "ChefWork"},
        wash_dressings = {name = "BandageWashing"}, sort_floor = {name = "FloorSort"},
        replace_bandage = {name = "MedicalVisits", receipt = "medical"},
    }
    local probesOut = {
        {name = "cancelJob", run = cancelJob},
        {name = "BaseWork.cancelJob", run = workCancelJob},
        {name = "releaseJob", run = releaseJob},
        {name = "blockJob", run = function() return Life.blockJob(job.id, worker, "destination_full", 1000) end},
        {name = "retireResidentJob", run = retireResidentJob, gone = worker},
        {name = "BaseWork.reconcileExpiredJob", run = reconcileExpiredJob},
        {name = "BaseWork.cancel", run = workCancelActor},
    }
    for _, kind in ipairs(keys(cases)) do
        local config = cases[kind]
        for _, probe in ipairs(probesOut) do
            observe(kind, probe.name, "typed-owner-missing-with-lease", {
                missingOwner = config.name, receipt = config.receipt, gone = probe.gone,
            }, function(base, row)
                local target, holder, assigned, lease = row.target, row.reservedBy, row.assignedId, row.leaseUntil
                local reply = Call.pack(probe.run(base, row))
                assert(reply[1] == false and reply[2] == unavailable, kind .. " " .. probe.name)
                assert(base.jobs[1] == row and row.target == target and row.reservedBy == holder
                    and row.assignedId == assigned and row.leaseUntil == lease and row.state == "active"
                    and row.retryAt == 0 and row.blocker == "prior",
                    kind .. " " .. probe.name .. " changed protected work")
                return Call.unpack(reply)
            end)
        end
        observe(kind, "claimJob", "typed-owner-missing-with-assignment", {
            missingOwner = config.name, receipt = config.receipt, state = "blocked",
        }, function(_, row)
            local okay, reason = Life.claimJob(worker)
            assert(okay == nil and row.assignedId == worker and row.state == "blocked"
                and row.reservedBy == nil and row.attempts == 2 and row.retryAt == 0 and row.blocker == "prior",
                kind .. " moved an outstanding claim")
            return okay, reason
        end)
        observe(kind, "cancelJob", "typed-owner-missing-idle", {
            missingOwner = config.name, state = "pending", unassigned = true,
            receipt = kind == "wash_dressings" and "no_dressings" or nil,
        }, function(_, row)
            if kind == "sort_floor" then row.target.floorCargo = nil end
            if kind == "cook" then row.target.cookPhase = "selected" end
            if kind == "replace_bandage" then
                row.target.patientId = patient
                row.target.medicalVisit = {phase = "finished"}
            end
            local okay, result = cancelJob()
            assert(okay == true and result == row, kind .. " idle job could not be cancelled")
            return okay, result
        end)
        observe(kind, "cancelJob", "typed-owner-returns", {receipt = config.receipt}, function(_, row)
            local owner = SC[config.name]
            SC[config.name] = nil
            local stopped, why = cancelJob()
            assert(stopped == false and why == unavailable)
            SC[config.name] = owner
            local okay, result = cancelJob()
            assert(okay == true and result == row, kind .. " could not cancel after its own owner returned")
            local called = false
            for _, entry in ipairs(calls) do
                if entry:find(config.name .. ".cancel", 1, true) == 1 then called = true end
            end
            assert(called, kind .. " lost its own cleanup controller")
            return okay, result
        end)
    end

    -- No lease or assignment survives this fixture. The independent farm
    -- receipt, rather than the work queue's metadata, supplies the hold.
    observe("farm", "cancelJob", "farm-receipt-without-lease", {
        missingOwner = "FarmWork", state = "pending", unassigned = true,
    }, function(base, row)
        base.farm.receipts[1] = {id = "harvest", jobId = row.id, actorId = worker, state = "carrying"}
        local okay, reason = Life.cancelJob(row.id)
        assert(okay == false and reason == unavailable and base.farm.receipts[1].id == "harvest")
        return okay, reason
    end)

    observe("sort_floor", "releaseJob", "floor-stack-without-single-item-claim", {
        missingOwner = "FloorSort", state = "blocked", unassigned = true,
    }, function(_, row)
        row.target.floorCargo = nil
        row.target.floorStack = {ids = {71, 72}, owner = worker}
        local okay, reason = Life.releaseJob(row.id, nil, "matrix_release")
        assert(okay == false and reason == unavailable and row.state == "blocked"
            and row.target.floorStack.ids[2] == 72)
        okay, reason = workCancelActor()
        assert(okay == false and reason == unavailable and row.target.floorStack.owner == worker)
        return okay, reason
    end)

    observe("farm", "cancelJob", "farm-native-harvest-checkpoint-without-ledger", {
        missingOwner = "FarmWork", state = "pending", unassigned = true,
    }, function(base, row)
        row.target.harvestStarted = true
        row.target.harvestActorId = worker
        row.target.harvestBeforeStableIds = "|crop:31|"
        local okay, reason = Life.cancelJob(row.id)
        assert(okay == false and reason == unavailable and #base.farm.receipts == 0)
        okay, reason = workCancelActor()
        assert(okay == false and reason == unavailable and base.jobs[1] == row
            and row.target.harvestActorId == worker and row.target.harvestBeforeStableIds == "|crop:31|")
        return okay, reason
    end)

    observe("trap", "BaseWork.reconcileExpiredJob", "confirmed-gone-field-worker", {gone = worker},
        function(base, row)
            local resolveActor = U.resolveActor
            U.resolveActor = function() return nil end
            local okay, why = reconcileExpiredJob()
            U.resolveActor = resolveActor
            assert(okay == true and why == "expired_job_worker_gone"
                and base.jobs[1] == nil and row.state == "cancelled")
            return okay, why
        end)
    for _, kind in ipairs({"farm", "cook", "replace_bandage"}) do
        observe(kind, "BaseWork.cancel", "typed-owner-actor-method-missing", {
            receipt = cases[kind].receipt,
        }, function(base, row)
            local name = cases[kind].name
            local owner = SC[name]
            local partial = {}
            for key, method in pairs(owner) do
                if key ~= "cancelActor" then partial[key] = method end
            end
            SC[name] = partial
            local okay, why = workCancelActor()
            assert(okay == false and why == unavailable and base.jobs[1] == row and row.reservedBy == worker)
            assert(Work.cancel(actors[other], "matrix_cancel") == true)
            SC[name] = owner
            return okay, why
        end)
    end
    if SC.CampJobs.definition("sort_floor").pauseOnRelease then
        observe("sort_floor", "releaseJob", "pause-owner-available-without-direct-cancel", {},
            function(_, row)
                local floor = SC.FloorSort
                SC.FloorSort = {pauseJob = function(paused) assert(paused == row); return true end}
                local okay, result = Life.releaseJob(row.id, worker, "matrix_release")
                SC.FloorSort = floor
                assert(okay == true and result == row and row.state == "pending" and row.target.floorCargo)
                return okay, result
            end)
    end
    observe("replace_bandage", "updateChore", "saved-medical-visit-owner-missing", {
        missingOwner = "MedicalVisits", receipt = "medical",
    }, function(_, row)
        local medical = SC.Medical
        SC.Medical = {replaceDirtyBandage = function() error("saved visit entered ordinary self-care") end}
        local handled, why, terminal = workProbes.updateChore(actors[worker], {}, row)
        SC.Medical = medical
        assert(handled == true and why == unavailable and terminal == false)
        return handled, why, terminal
    end)
    observe("trap", "BaseWork.cancelJob", "dormant-field-worker", {}, function(_, row)
        local resolveActor = U.resolveActor
        U.resolveActor = function() return nil end
        local result = Call.pack(workCancelJob())
        U.resolveActor = resolveActor
        assert(result[1] == false and row.reservedBy == worker)
        return Call.unpack(result)
    end)
end

do
    for _, case in ipairs({
        {kind = "wash_dressings", owner = "BandageWashing", options = {}},
        {kind = "replace_bandage", owner = "MedicalVisits", options = {state = "reserved", receipt = "medical"}},
    }) do
        observe(case.kind, "jobFor", "expiry-only-owner", case.options, function(_, row)
            local owner = SC[case.owner]
            SC[case.owner] = {reconcileExpiredJob = owner.reconcileExpiredJob}
            row.leaseUntil = 0
            local result = Life.jobFor(worker)
            SC[case.owner] = owner
            assert(result == nil and row.state == "pending" and row.reservedBy == nil
                and calls[2]:find(case.owner .. ".reconcileExpiredJob", 1, true) == 1)
            return result
        end)
    end

    observe("generator_service", "BaseWork.reconcileExpiredJob", "service-receipt-without-stage",
        {gone = worker}, function(base, row)
            local service = SC.GeneratorServices
            SC.GeneratorServices = {cancel = service.cancel}
            row.target.serviceStarted = true
            local okay, why = reconcileExpiredJob()
            assert(okay == false and why == "expired_refuel_receipt_pending"
                and base.jobs[1] == row and row.target.serviceStarted)
            SC.GeneratorServices = {releaseAffinity = function(actor, receipt)
                assert(actor == nil and receipt == row)
                row.target.serviceStarted = nil
                return service.releaseAffinity(actor, receipt)
            end}
            okay, why = reconcileExpiredJob()
            SC.GeneratorServices = service
            assert(okay == true and why == "expired_job_settled" and row.target.serviceStarted == nil)
            return okay, why
        end)

    observe("farm", "BaseWork.reconcileExpiredJob", "expiry-only-gone-worker-owner",
        {gone = worker}, function(base, row)
            local farm = SC.FarmWork
            SC.FarmWork = {forgetGoneJob = farm.forgetGoneJob}
            local okay, why = reconcileExpiredJob()
            SC.FarmWork = farm
            assert(okay == true and why == "expired_job_worker_gone"
                and base.jobs[1] == nil and row.state == "cancelled")
            return okay, why
        end)

    observe("sort_floor", "BaseWork.reconcileExpiredJob", "stack-without-single-item-claim",
        {gone = worker}, function(base, row)
            local floor = SC.FloorSort
            row.target.floorCargo = nil
            row.target.floorStack = {ids = {71, 72}, owner = worker}
            SC.FloorSort = {}
            local okay, why = reconcileExpiredJob()
            assert(okay == false and why == "floor_sort_cancel_unavailable"
                and base.jobs[1] == row and row.target.floorStack.ids[2] == 72)
            SC.FloorSort = {cancel = function(actor, receipt)
                assert(actor == nil and receipt == row)
                row.target.floorStack = nil
                return floor.cancel(actor, receipt)
            end}
            okay, why = reconcileExpiredJob()
            SC.FloorSort = floor
            assert(okay == true and why == "FloorSort.cancel" and row.target.floorStack == nil)
            return okay, why
        end)
end

for _, kind in ipairs({"sort", "sort_floor"}) do
    for _, reason in ipairs({"destination_full", "haul_destinations_full"}) do
        setup(kind)
        local blocked, row = Life.blockJob(job.id, worker, reason)
        assert(blocked and row.retryAt == SC_TEST_CLOCK + 30000,
            kind .. " retries a full destination after thirty seconds")
    end
end

-- A per-type retry entry must decide the delay for its reason. An entry that
-- a shared rule answers first is dead, even when the two delays agree.
local sentinel = 123457
for _, kind in ipairs(types) do
    local policy = SC.CampJobs.definition(kind)
    for _, field in ipairs({"earlyRetryByReason", "retryByReason"}) do
        local delays = policy[field]
        for _, reason in ipairs(delays and keys(delays) or {}) do
            local delay = delays[reason]
            delays[reason] = sentinel
            local decided = probes.transientJobDelay({id = "probe", type = kind, target = {}}, reason)
            delays[reason] = delay
            assert(decided == sentinel, kind .. " " .. field .. "." .. reason
                .. " is answered first by a shared retry rule")
        end
    end
end

SC_TEST_GOLDEN = table.concat(rows, "\n")
SC_TEST_REPORT = "CAMP_JOB_TYPE_MATRIX types=" .. #types .. " roles=" .. #roles
    .. " blocker_reasons=" .. #blockReasons .. " rows=" .. #rows
