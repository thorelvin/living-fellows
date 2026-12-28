-- SPDX-License-Identifier: MIT
-- Save IDs and routing rules for camp chores. Client owners are looked up
-- when needed so loading the shared registry never captures a client module.
LivingFellows = LivingFellows or {}
local SC = LivingFellows
local Jobs = {}
SC.CampJobs = Jobs

Jobs.roles = {
    generalist = true, guard = true, builder = true, quartermaster = true, medic = true,
    farmer = true, angler = true, trapper = true, forager = true, chef = true,
    woodcutter = true, corpsekeeper = true, maintainer = true,
}

-- Reasons that let a player settle a blocked action, and reasons for leaving
-- the camp in place until its current state is safe to settle.
Jobs.PLAYER_ACTION_REASONS = {
    player_build_in_progress = "UI_SC_Base_Reason_player_build_in_progress",
    preserve_oven_hot = "UI_SC_Base_PreserveOvenHot",
}

Jobs.ABANDON_SAFETY_REASONS = {
    base_watch_active = true,
    player_build_in_progress = true,
    chef_fire_shutdown_pending = true,
    chef_oven_shutdown_pending = true,
    chef_hot_cook_recovery_pending = true,
    base_abandon_worker_busy = true,
    base_abandon_worker_unavailable = true,
    preserve_oven_hot = true,
    preserve_oven_unloaded = true,
    chef_cooker_unloaded = true,
    base_storage_unloaded = true,
    floor_source_unloaded = true,
    floor_storage_unavailable = true,
    barricade_target_unloaded = true,
}

local farmRetry = {
    farm_target_unloaded = 30000,
    farm_supply_missing = 120000,
    farm_water_plot_unreachable = 120000,
    unsafe_area = 30000,
    farm_outside_night = 120000,
    animal_audit_pending = 15000,
    animal_device_unavailable = 30000,
    animal_zone_unavailable = 30000,
    animal_care_unavailable = 30000,
    animal_action_incomplete = 60000,
    animal_carry_capacity_low = 180000,
}
local sortRetry = {
    no_sortable_supply = 60000,
    haul_cargo_returned = 30000,
    floor_storage_full = 30000,
    floor_storage_missing = 30000,
    floor_trash_pile_missing = 30000,
    floor_storage_unavailable = 30000,
    floor_source_unloaded = 30000,
    floor_worker_full = 30000,
    floor_trash_pile_unavailable = 30000,
}
local washDressingsRetry = {
    no_water_for_bandages = 180000,
    dressing_stock_missing = 180000,
    dressing_storage_missing = 180000,
    base_storage_unloaded = 180000,
    base_storage_changed = 180000,
    base_storage_withdrawals_disabled = 180000,
    base_supply_reserved = 180000,
    base_supply_moved = 180000,
    unsafe_area = 180000,
}
local radioRetry = {
    radio_work_no_power = 180000,
    radio_work_computer_missing = 180000,
    radio_work_radio_missing = 180000,
    radio_work_locked = 180000,
    radio_work_interrupted = 180000,
    computer_unavailable = 180000,
    computer_no_access = 180000,
}
local cleanRetry = {
    cleaning_tool_missing = 180000,
    cleaning_cleaner_missing = 180000,
    cleaning_water_or_bucket_missing = 180000,
    cleaning_water_source_changed = 180000,
    cleaning_water_unreachable = 180000,
    cleaning_supply_changed = 180000,
    cleaning_carry_capacity_low = 180000,
    cleaning_transfer_no_progress = 180000,
    base_storage_unloaded = 180000,
}
local stackLogsRetry = {
    log_yard_rope_missing = 180000,
    log_yard_rope_moved = 180000,
    log_yard_unloaded = 180000,
    base_storage_unloaded = 180000,
}
local trapRetry = {
    trapper_knife_missing = 60000,
    trapper_trap_missing = 60000,
    trapper_storage_full_or_unavailable = 60000,
    trapper_site_unloaded = 30000,
    trapper_site_obstructed = 30000,
    trapper_approach_unavailable = 30000,
}

local LONG_RETRY_MS = 3600000
local fuelLongRetryReasons = {
    -- A missing native state must also keep a parked job from retrying.
    { contains = "missing", blocksAutoRetry = true },
    { contains = "uncertain" },
    { contains = "unreadable" },
}

function Jobs.heatCleanup(job)
    local target = job and job.type == "cook" and job.target
    return target and (target.outdoorCleanup == true or target.ovenCleanup ~= nil)
end

-- Camp heat is recorded for every oven meal. Usually its Chef is still
-- tending it and no cleanup chore exists to claim.
function Jobs.hasHeatCleanup(base)
    for _, job in ipairs(type(base) == "table" and base.jobs or {}) do
        if Jobs.heatCleanup(job) and job.state ~= "completed" and job.state ~= "cancelled" then
            return true
        end
    end
    return false
end

-- Routine jobs dispatch through BaseWork when no specialized update is declared.
Jobs.choreUpdate = { owner = "BaseWork", method = "updateChoreJob", arg = "player_runtime" }

-- Shared argument shapes keep calls through existing owner methods exact.
local settlements = {
    barricade = {
        owner = "Commands", method = "cancelBaseJob", arg = "idReason",
        reason = "base_job_cancelled", unavailable = "barricade_cancel_unavailable",
        fallback = "barricade_cancel_pending",
    },
    build = {
        owner = "BaseWork", method = "cancelJob", arg = "idWorkerReason",
        reason = "base_job_cancelled", unavailable = "base_work_cancel_unavailable",
        fallback = "base_job_cancel_failed", applies = function(job) return job.reservedBy ~= nil end,
    },
    farm = { method = "cancelJob", arg = "idReason",
        reason = "farm_job_cancelled", fallback = "farm_recovery_pending" },
    chef = { method = "cancelJob", arg = "jobWorker", fallback = "chef_recovery_pending" },
    preserve = { method = "cancelJob", arg = "jobWorker", raw = true,
        unavailable = "base_work_cancel_unavailable" },
    worker = {
        owner = "BaseWork", method = "cancelJob", arg = "idWorkerReason",
        reason = "base_job_cancelled", unavailable = "base_work_cancel_unavailable",
        fallback = "base_job_cancel_failed",
    },
    retireBarricade = { owner = "Commands", method = "cancelBaseJob", arg = "idReason",
        reason = "base_job_cancelled", raw = true, allowAwayFromCamp = true },
    retireWorker = { owner = "BaseWork", method = "reconcileExpiredJob", arg = "jobWorker", raw = true },
    gather = { owner = "BaseLife", method = "cancelGatherOrder", arg = "order", raw = true, ownsRemoval = true },
    production = { owner = "BaseLife", method = "cancelProductionOrder", arg = "order", raw = true, ownsRemoval = true },
}
settlements.medical = {
    owner = settlements.worker.owner, method = settlements.worker.method, arg = settlements.worker.arg,
    reason = settlements.worker.reason, unavailable = settlements.worker.unavailable,
    fallback = settlements.worker.fallback, applies = function(job) return Jobs.isMedicalVisit(job) end,
}

function settlements.orderApplies(job)
    return type(job.target) == "table" and job.target.orderId
end
settlements.gather.applies = settlements.orderApplies
settlements.production.applies = settlements.orderApplies

settlements.arguments = {
    idReason = function(method, job, _, reason) return method(job.id, reason) end,
    idWorkerReason = function(method, job, worker, reason) return method(job.id, worker, reason) end,
    jobWorker = function(method, job, worker) return method(job, worker) end,
    order = function(method, job) return method(job.target.orderId) end,
}

local builtins = {
    barricade = {
        restore = { maintenanceIdentity = true },
        actorCancel = "none",
        actorCancelReason = "The active barricade command settles through the command lifecycle.",
        owner = "BaseWork",
        cancel = settlements.barricade,
        retire = settlements.retireBarricade,
        affinity = { generalist = 2, guard = 4, builder = 9, maintainer = 25 },
        update = { kind = "barricade", owner = "BaseWork", method = "updateBarricadeJob",
            arg = "player_runtime" },
        constructionKind = "barricade",
        visual = true,
        workVoiceGroup = "barricade",
    },
    build = {
        restore = { fallenNames = true },
        actorCancel = "build",
        settleAbandon = { base_job_owner_state_missing = "abandonBuild" },
        owner = "BaseWork",
        cancel = settlements.build,
        affinity = { generalist = 2, builder = 10 },
        update = { kind = "build", owner = "BaseWork", method = "updateBuildJob", arg = "player_runtime" },
        constructionKind = "build",
        visual = true,
        workVoiceGroup = "build",
    },
    camp_craft = {
        restore = { assigned = true, recipe = true, point = true },
        validate = { owner = "BaseLife", method = "validateCampCraftJob" },
        roleLoss = { ["*"] = "cancel_assigned" },
        owner = "TrapCraftWork",
        receiptKind = "craft",
        cancel = settlements.worker,
        cancelWork = "field",
        cancelOnLeaseExit = true,
        retireManaged = true,
        expiredWork = "field",
        checkRecipeRole = true,
        defaultRetryMs = 60000,
        affinity = { guard = 4, medic = 3, trapper = 20, forager = 6 },
        update = { kind = "field", method = "update", arg = "player", completes = true },
        unstartedCraft = true,
    },
    clean = {
        actorCancel = "jobReceipts",
        owner = "BaseWork",
        cancel = settlements.worker,
        cancelWork = "clean",
        expiredWork = "cleanLoans",
        checkCleaningSupplies = true,
        watchDuty = true,
        earlyRetryByReason = cleanRetry,
        affinity = { generalist = 3, corpsekeeper = 2, maintainer = 10 },
        update = { kind = "clean", owner = "BaseWork", method = "updateCleaningJob",
            arg = "player_runtime", completes = true, selfSettles = true },
        workVoiceGroup = "clean",
    },
    cook = {
        targetLimit = 192,
        settleAbandon = { chef_return_receipt_recovery_required = "abandonWithdrawnSupplies" },
        roleLoss = { chef = "cancel_assigned" },
        owner = "ChefWork",
        receiptKind = "cook",
        cancelMethod = "cancelJob",
        cancel = settlements.chef,
        retireManaged = true,
        forgetGone = true,
        expiredWork = "chef",
        chefOnlyUnlessCleanup = true,
        watchDuty = true,
        affinity = { chef = 30 },
        update = { kind = "cook", method = "update", arg = "player",
            unavailable = "chef_work_unavailable", completes = true },
        longRetryReasons = {
            { exact = "chef_restart_needs_recovery" },
            { exact = "chef_fire_recovery_required" },
            { contains = "receipt" },
            { contains = "outcome_unknown" },
            { contains = "chef_native" },
        },
        workVoiceGroup = "cook",
    },
    preserve = {
        restore = { owner = "BaseLife", target = "normalizeJobPreservationTarget" },
        validate = { owner = "BaseLife", method = "validatePreservationJob", afterLimit = true },
        enqueueLimit = 192,
        roleLoss = { chef = "cancel_assigned_release_leased" },
        leaveDutyCheck = { role = "chef", method = "canLeaveDuty" },
        owner = "Preserve",
        receiptKind = "preserve",
        cancelMethod = "cancelJob",
        cancel = settlements.preserve,
        claimMethod = "claimable",
        retireWorkerMethod = "retireWorker",
        pauseOnRelease = true,
        pauseOnBlock = true,
        requirePauseOwner = true,
        chefOnlyUnlessCleanup = true,
        affinity = { chef = 30 },
        update = { kind = "preserve", method = "update", arg = "player",
            unavailable = "chef_work_unavailable", completes = true },
    },
    craft_supply = {
        update = { owner = "BaseWork", method = "updateChoreJob", arg = "player_runtime" },
        actorCancel = "none",
        actorCancelReason = "Downtime owns the routine action and its cancellation.",
        owner = "Downtime",
        retireRemove = true,
        watchDuty = true,
        affinity = { generalist = 3, quartermaster = 4 },
        workVoiceGroup = "repair",
    },
    farm = {
        owner = "FarmWork",
        zoneRule = { rank = 20, zones = { farm = true }, beforeRemove = "cancelZone",
            removeReason = "farm_recovery_pending", removeTargetsFrom = "farm", afterRemove = "zoneRemoved" },
        abandonMethod = "releaseForAbandon",
        abandonFailureReason = "farm_release_failed",
        receiptKind = "farm",
        cancelMethod = "cancelJob",
        cancel = settlements.farm,
        roleLoss = { farmer = "cancel_assigned_release_leased" },
        roleLossTargetFlag = "animal",
        roleLossCheck = "canCancelJob",
        retireManaged = true,
        forgetGone = true,
        expiredWork = "goneWorker",
        reach = "farm",
        modifyFarmScore = true,
        prioritizeAssigned = true,
        outdoorRule = "ifUnknown",
        retryByReason = farmRetry,
        retryHook = "retryDelay",
        retryHookOwner = "AnimalWork",
        affinity = { farmer = 30 },
        update = { kind = "farm", method = "update", arg = "runtime", unavailable = "farm_work_unavailable" },
    },
    fetch = {
        actorCancel = "cargo",
        owner = "BaseWork",
        cancel = settlements.worker,
        giveWayToBodies = true,
        watchDuty = true,
        affinity = {
            generalist = 4, guard = 1, builder = 3, quartermaster = 9, medic = 5,
            farmer = 3, trapper = 2, forager = 2, chef = 2, angler = 3,
            maintainer = 4,
        },
        update = { kind = "transfer", owner = "BaseWork", method = "updateTransferJob",
            arg = "player_runtime" },
        workVoiceGroup = "store",
    },
    forage = {
        restore = { assigned = true, point = true, omitFromCamp = true },
        validate = { owner = "BaseLife", method = "validateForageJob" },
        roleLoss = { forager = "cancel_assigned" },
        owner = "ForagerWork",
        zoneRule = { rank = 30, zones = { area = true }, invalidate = "invalidateSurvey", cancelUnreachable = true },
        receiptKind = "forage",
        cancel = settlements.worker,
        cancelWork = "field",
        cancelOnLeaseExit = true,
        retireManaged = true,
        expiredWork = "field",
        reach = "point",
        assignedRole = "forager",
        requiresReach = true,
        prioritizeAssigned = true,
        outdoorRule = "foraging",
        defaultRetryMs = 60000,
        affinity = { forager = 30 },
        update = { kind = "forage", method = "update", arg = "player",
            unavailable = "forager_work_unavailable", completes = true, terminalWhenUnhandled = "always" },
    },
    gather_materials = {
        owner = "GatherWork",
        removeOnAbandon = true,
        cancel = settlements.gather,
        retireManaged = true,
        orderFamily = "gather",
        expiredWork = "goneWorker",
        affinity = { generalist = 5, guard = 1, builder = 6, quartermaster = 8, woodcutter = 8 },
        update = { kind = "gather_materials", method = "update", unavailable = "gather_work_unavailable" },
        workVoiceGroup = "gather",
    },
    generator_service = {
        owner = "GeneratorServices",
        exactCargo = true,
        cancel = settlements.worker,
        expiredWork = "fuelReceipt",
        reach = "generator",
        update = { kind = "generator_service", method = "update", completes = true },
    },
    haul = {
        aliasOf = "sort",
    },
    inflate_tires = {
        owner = "VehicleUpkeep",
        exactCargo = true,
        cancel = settlements.worker,
        expiredWork = "fuelReceipt",
        reach = "roadVehicle",
        longRetryReasons = fuelLongRetryReasons,
        upkeepPreparation = true,
        update = { kind = "vehicle_upkeep", method = "update", unavailable = "vehicle_upkeep_unavailable",
            completes = true },
        upkeepOrder = 1,
        upkeepMenuKey = "UI_SC_Base_InflateTires",
        workVoiceGroup = "tires",
    },
    maintain = {
        aliasOf = "repair",
    },
    production = {
        owner = "Production",
        removeOnAbandon = true,
        cancel = settlements.production,
        retireManaged = true,
        orderFamily = "production",
        expiredWork = "production",
        allowsToolReturn = true,
        prioritize = true,
        affinity = {
            generalist = 5, guard = 1, builder = 7, quartermaster = 4, medic = 2,
            farmer = 2, angler = 1, woodcutter = 30, corpsekeeper = 30,
        },
        update = { kind = "production", method = "update", arg = "runtime",
            unavailable = "production_unavailable" },
    },
    radio_work = {
        owner = "RadioWork",
        pauseOnRelease = true,
        pauseOnBlock = true,
        requirePauseOwner = true,
        cancel = settlements.worker,
        cancelWork = "radio",
        watchDuty = true,
        earlyRetryByReason = radioRetry,
        update = { kind = "radio_work", method = "update", unavailable = "radio_work_unavailable",
            completes = true, requireLiveJob = true },
    },
    refuel_generator = {
        owner = "GeneratorRefuel",
        exactCargo = true,
        cancel = settlements.worker,
        expiredWork = "fuelReceipt",
        reach = "generator",
        longRetryReasons = fuelLongRetryReasons,
        update = { kind = "refuel_generator", method = "update", unavailable = "generator_refuel_unavailable",
            completes = true },
        workVoiceGroup = "generator",
    },
    refuel_vehicle = {
        owner = "VehicleRefuel",
        exactCargo = true,
        cancel = settlements.worker,
        expiredWork = "fuelReceipt",
        reach = "roadVehicle",
        longRetryReasons = fuelLongRetryReasons,
        update = { kind = "refuel_vehicle", method = "update", unavailable = "vehicle_refuel_unavailable",
            completes = true },
        workVoiceGroup = "fuel",
    },
    repair = {
        update = { owner = "BaseWork", method = "updateChoreJob", arg = "player_runtime" },
        actorCancel = "none",
        actorCancelReason = "Downtime owns the routine action and its cancellation.",
        owner = "Downtime",
        retireRemove = true,
        watchDuty = true,
        affinity = { generalist = 3, builder = 5, maintainer = 15 },
        workVoiceGroup = "repair",
    },
    replace_bandage = {
        actorCancel = "medicalVisits",
        owner = "Medical",
        cancel = settlements.medical,
        retireRemove = true,
        watchDuty = true,
        affinity = { generalist = 2, medic = 10 },
        update = { kind = "medical", owner = "BaseWork", method = "updateChoreJob", arg = "player_runtime" },
    },
    sort = {
        restore = { legacyHaul = true, batchDocument = true },
        batchTargetLimit = 96,
        actorCancel = "cargo",
        owner = "BaseWork",
        cancel = settlements.worker,
        giveWayToBodies = true,
        stockBatch = true,
        watchDuty = true,
        retryByReason = sortRetry,
        affinity = {
            generalist = 4, quartermaster = 10, farmer = 2, trapper = 2, forager = 2,
            chef = 2, angler = 2,
        },
        update = { kind = "transfer", owner = "BaseWork", method = "updateTransferJob",
            arg = "player_runtime" },
        workVoiceGroup = "store",
    },
    sort_floor = {
        batchTargetLimit = 96,
        owner = "FloorSort",
        zoneRule = { rank = 10, zones = { sorting_floor = true, trash_pile = true },
            inUse = "zoneInUse", inUseReason = "floor_sort_cargo_uses_zone", removeTargetsFrom = "sorting_floor" },
        requirePauseOwner = true,
        receiptKind = "floor",
        pauseOnRelease = true,
        cancel = settlements.worker,
        cancelWork = "floor",
        expiredWork = "floorCargo",
        giveWayToBodies = true,
        floorStorage = true,
        watchDuty = true,
        retryByReason = sortRetry,
        affinity = {
            generalist = 4, quartermaster = 10, farmer = 2, trapper = 2, forager = 2,
            chef = 2, angler = 2,
        },
        update = { kind = "sort_floor", method = "update", unavailable = "floor_sort_unavailable",
            completes = true, onComplete = "floorCandidate" },
        workVoiceGroup = "store",
    },
    stack_logs = {
        owner = "LogYard",
        exactCargo = true,
        cancel = settlements.worker,
        forwardReleaseReason = true,
        expiredWork = "fuelReceipt",
        reach = "logYard",
        checkClaimAffinity = true,
        retryByReason = stackLogsRetry,
        affinity = { generalist = 5, quartermaster = 10, woodcutter = 30 },
        update = { kind = "stack_logs", method = "update", completes = true },
    },
    trap = {
        restore = { trapSite = true },
        validate = { owner = "BaseLife", method = "validateTrapSiteJob" },
        roleLoss = { trapper = "cancel_assigned" },
        owner = "TrapperWork",
        receiptKind = "actor",
        cancel = settlements.worker,
        cancelWork = "field",
        cancelOnLeaseExit = true,
        retireManaged = true,
        expiredWork = "field",
        reach = "trapSite",
        assignedRole = "trapper",
        requiresReach = true,
        prioritizeAssigned = true,
        outdoorRule = "always",
        retryByReason = trapRetry,
        affinity = { trapper = 30 },
        update = { kind = "field", method = "update", arg = "player", completes = true },
        terminalWhenUnhandled = "trapRetry",
    },
    trap_supply = {
        restore = { assigned = true, recipe = true, point = true },
        validate = { owner = "BaseLife", method = "validateTrapSupplyJob" },
        roleLoss = { trapper = "cancel_assigned" },
        owner = "TrapCraftWork",
        receiptKind = "craft",
        cancel = settlements.worker,
        cancelWork = "field",
        cancelOnLeaseExit = true,
        retireManaged = true,
        expiredWork = "field",
        assignedRole = "trapper",
        prioritizeAssigned = true,
        defaultRetryMs = 60000,
        affinity = { trapper = 28 },
        update = { kind = "field", method = "update", arg = "player", completes = true },
        unstartedCraft = true,
    },
    unload_vehicle = {
        settleAbandon = { car_trunk_locked = "abandonLockedTrunk" },
        owner = "VehicleUnload",
        exactCargo = true,
        cancel = settlements.worker,
        reach = "parking",
        affinity = { generalist = 5, quartermaster = 12 },
        update = { kind = "unload_vehicle", method = "update", unavailable = "vehicle_unload_unavailable",
            completes = true },
        workVoiceGroup = "unload",
    },
    wash_dressings = {
        settleAbandon = { dressing_storage_missing = "abandonCarriedBatch",
            destination_full = "abandonCarriedBatch" },
        owner = "BandageWashing",
        receiptKind = "dressings",
        cancel = settlements.worker,
        cancelWork = "washBatch",
        cancelBatchOnRelease = true,
        expiredWork = "dressings",
        earlyRetryByReason = washDressingsRetry,
        affinity = { generalist = 2, medic = 12 },
        update = { kind = "wash_dressings", method = "update", arg = "runtime",
            unavailable = "dressing_wash_unavailable", completes = true },
        workVoiceGroup = "dressings",
    },
    wash_vehicle = {
        owner = "VehicleUpkeep",
        exactCargo = true,
        cancel = settlements.worker,
        expiredWork = "fuelReceipt",
        reach = "roadVehicle",
        longRetryReasons = fuelLongRetryReasons,
        upkeepPreparation = true,
        update = { kind = "vehicle_upkeep", method = "update", unavailable = "vehicle_upkeep_unavailable",
            completes = true },
        upkeepOrder = 2,
        upkeepMenuKey = "UI_SC_Base_WashCar",
        workVoiceGroup = "wash",
    },
}
local definitions, unknown, leaveDutyChecks, campAbandonKinds = {}, {}, {}, {}
Jobs.types = {}
Jobs.upkeepKinds = {}

-- Every optional field is copied and checked against its declaration.
-- Nested tables declare their key and element types or their named fields.
Jobs.updateContract = {
    kind = { type = "string", meaning = "Work classification used by policies that share behavior." },
    owner = { type = "identifier", meaning = "Optional owner override for an update shared by different job types." },
    method = { type = "method", meaning = "The late-bound worker update callback." },
    arg = { type = "string", allowed = { player = true, runtime = true, player_runtime = true },
        meaning = "Extra arguments passed to the update after actor, state and job." },
    unavailable = { type = "string", meaning = "Existing reason when the required owner update is unavailable." },
    completes = { type = "boolean", meaning = "Clear the worker job after successful completion." },
    selfSettles = { type = "boolean", meaning = "The callback settles the job itself." },
    onComplete = { type = "string", allowed = { floorCandidate = true },
        meaning = "Worker state field cleared on completion." },
    requireLiveJob = { type = "boolean", meaning = "Check the job still exists before completing it." },
    terminalWhenUnhandled = { type = "string", allowed = { always = true, trapRetry = true },
        meaning = "When an unhandled update should block the job." },
}

Jobs.settlementContract = {
    owner = { type = "identifier", meaning = "Owner override for a settlement hook shared by different types." },
    method = { type = "method", meaning = "Late-bound settlement callback or a direct function." },
    arg = { type = "string", allowed = settlements.arguments, meaning = "Existing callback argument shape." },
    reason = { type = "string", meaning = "Reason passed to a cancellation callback." },
    fallback = { type = "string", meaning = "Failure reason used when the callback returns none." },
    unavailable = { type = "string", meaning = "Failure reason used when the owner is unavailable." },
    raw = { type = "boolean", meaning = "Preserve a route that originally required the owner method directly." },
    applies = { type = "function", meaning = "Optional guard for invoking this settlement hook." },
    ownsRemoval = { type = "boolean", meaning = "Parent order hook owns the final job removal and return values." },
    allowAwayFromCamp = { type = "boolean", meaning = "Preserve the pending job without a native action in an inactive camp." },
}

Jobs.contract = {
    restore = { type = "table", fields = {
        assigned = { type = "boolean" }, recipe = { type = "boolean" }, point = { type = "boolean" },
        target = { type = "method" }, owner = { type = "identifier" },
        legacyHaul = { type = "boolean" }, batchDocument = { type = "boolean" },
        fallenNames = { type = "boolean" },
        maintenanceIdentity = { type = "boolean" }, omitFromCamp = { type = "boolean" },
        trapSite = { type = "boolean" },
    }, meaning = "Requirements and compatibility hooks for restoring a job." },
    validate = { type = "table", fields = {
        method = { type = "method" }, owner = { type = "identifier" }, afterLimit = { type = "boolean" },
    }, required = { "method" }, meaning = "Camp admission hook and its position relative to the job limit." },
    targetLimit = { type = "number", minimum = 1, integer = true,
        meaning = "Maximum number of copied values in the saved target." },
    batchTargetLimit = { type = "number", minimum = 1, integer = true,
        meaning = "Target copy limit when a valid sort batch is present." },
    enqueueLimit = { type = "number", minimum = 1, integer = true,
        meaning = "Maximum copied values in a new job specification." },
    abandonFailureReason = { type = "string", meaning = "Fallback reason when releasing cargo for abandonment fails." },
    abandonMethod = { type = "method", meaning = "Owner hook for settling camp-wide work before abandonment." },
    actorCancel = { type = "string", allowed = {
        build = true, cargo = true, jobReceipts = true, medicalVisits = true, none = true,
    }, meaning = "Actor cancellation route used while settling a worker." },
    actorCancelReason = { type = "string", meaning = "Explanation when the owner's action handles cancellation." },
    affinity = { type = "table", key = { type = "string" }, element = { type = "number" },
        meaning = "Score weights by camp role." },
    aliasOf = { type = "string", meaning = "Existing canonical kind for a legacy saved type." },
    allowsToolReturn = { type = "boolean", meaning = "Prioritize a worker who is returning tools." },
    assignedRole = { type = "string", meaning = "Role required for the explicitly assigned worker." },
    cancelBatchOnRelease = { type = "boolean", meaning = "Settle the work batch before releasing its lease." },
    cancelMethod = { type = "method", meaning = "Owner hook that cancels this kind." },
    cancelOnLeaseExit = { type = "boolean", meaning = "Settle the action when its worker leaves the lease." },
    cancel = { type = "table", fields = Jobs.settlementContract, required = { "method", "arg" },
        meaning = "Late-bound hook to settle a camp job before removing it." },
    cancelWork = { type = "string", allowed = { clean = true, field = true, floor = true, radio = true, washBatch = true },
        meaning = "Work released from a live worker during cancellation." },
    checkClaimAffinity = { type = "boolean", meaning = "Require the configured role affinity when claiming the job." },
    checkCleaningSupplies = { type = "boolean", meaning = "Check the worker can use the required cleaning supplies." },
    checkRecipeRole = { type = "boolean", meaning = "Apply the recipe's role rules before claiming work." },
    chefOnlyUnlessCleanup = { type = "boolean", meaning = "Require a Chef except for shared heat cleanup." },
    claimMethod = { type = "method", meaning = "Owner hook that decides whether this job may be claimed." },
    constructionKind = { type = "string", allowed = { barricade = true, build = true },
        meaning = "Construction family used by camp plans and visuals." },
    defaultRetryMs = { type = "number", minimum = 0, meaning = "Default delay when retrying temporary failures." },
    earlyRetryByReason = { type = "table", key = { type = "string" }, element = { type = "number", minimum = 0 },
        meaning = "Per-reason retry delays checked before the shared fallback rules." },
    exactCargo = { type = "boolean", meaning = "Protect exact carried items until the owner settles them." },
    expiredWork = { type = "string", allowed = {
        chef = true, cleanLoans = true, dressings = true, field = true, floorCargo = true,
        fuelReceipt = true, goneWorker = true, production = true,
    }, meaning = "Recovery path for outstanding work after the lease expires." },
    floorStorage = { type = "boolean", meaning = "Treat unzoned work as floor storage during job queries." },
    forgetGone = { type = "boolean", meaning = "Ask the owner to forget state for a worker who has left." },
    forwardReleaseReason = { type = "boolean", meaning = "Pass the release reason to the owner when settling work." },
    giveWayToBodies = { type = "boolean", meaning = "Defer storage work when nearby body work takes priority." },
    leaveDutyCheck = { type = "table", fields = { role = { type = "string" }, method = { type = "method" } },
        required = { "role", "method" }, meaning = "Owner hook checked before a worker leaves the stated role." },
    longRetryReasons = { type = "table", array = true, element = { type = "table", fields = {
        exact = { type = "string" }, contains = { type = "string" }, blocksAutoRetry = { type = "boolean" },
    }, requiredOne = { "exact", "contains" } }, meaning = "Ordered failure patterns that request a long recovery delay." },
    modifyFarmScore = { type = "boolean", meaning = "Apply the farm owner's score adjustments." },
    orderFamily = { type = "string", allowed = { gather = true, production = true },
        meaning = "Parent order family that owns claims and retries." },
    outdoorRule = { type = "string", allowed = { always = true, foraging = true, ifUnknown = true },
        meaning = "Policy for identifying outside work." },
    owner = { type = "identifier", meaning = "Living Fellows module looked up when invoking named work hooks." },
    pauseOnBlock = { type = "boolean", meaning = "Pause outstanding work before recording a blocked job." },
    pauseOnRelease = { type = "boolean", meaning = "Pause outstanding work before releasing a worker." },
    prioritize = { type = "boolean", meaning = "Prefer this kind during normal job ranking." },
    prioritizeAssigned = { type = "boolean", meaning = "Prefer this job for its explicitly assigned worker." },
    reach = { type = "string", allowed = {
        farm = true, generator = true, logYard = true, parking = true,
        point = true, roadVehicle = true, trapSite = true,
    }, meaning = "Reachability policy used for the job target." },
    receiptKind = { type = "string", allowed = {
        actor = true, cook = true, craft = true, dressings = true,
        farm = true, floor = true, forage = true, preserve = true,
    }, meaning = "Outstanding receipt shape used to protect or reconcile work." },
    removeOnAbandon = { type = "boolean", meaning = "Remove the job once its parent order has settled." },
    requirePauseOwner = { type = "boolean", meaning = "Wait to settle active work while its pause owner is missing." },
    requiresReach = { type = "boolean", meaning = "Check target reach before allowing a claim." },
    retireManaged = { type = "boolean", meaning = "Keep owner-managed work visible for worker retirement." },
    retire = { type = "table", fields = Jobs.settlementContract, required = { "method", "arg" },
        meaning = "Owner hook to settle outstanding work before reopening the job after retirement." },
    retireRemove = { type = "boolean", meaning = "Remove the job when the resident leaves permanently." },
    retireWorkerMethod = { type = "method", meaning = "Owner hook that retires a worker from outstanding work." },
    retryByReason = { type = "table", key = { type = "string" }, element = { type = "number", minimum = 0 },
        meaning = "Per-reason retry delays used when earlier rules do not decide." },
    retryHook = { type = "method", meaning = "Owner hook that can override an ordinary retry." },
    retryHookOwner = { type = "identifier", meaning = "Module that supplies the named retry hook." },
    roleLoss = { type = "table", key = { type = "string" }, element = { type = "string", allowed = {
        cancel_assigned = true, cancel_assigned_release_leased = true,
    } }, meaning = "Per-role cancellation or release policy when a resident changes roles." },
    roleLossCheck = { type = "method", meaning = "Owner hook that decides whether role loss may settle." },
    roleLossTargetFlag = { type = "identifier", meaning = "Target flag required for the configured role-loss policy." },
    settleAbandon = { type = "table", key = { type = "string" }, element = { type = "method" },
        meaning = "Owner settlement hooks keyed by the blocking abandonment reason." },
    stockBatch = { type = "boolean", meaning = "Participates in batched stock sorting." },
    terminalWhenUnhandled = Jobs.updateContract.terminalWhenUnhandled,
    unstartedCraft = { type = "boolean", meaning = "Allows the worker-craft recovery rules before crafting starts." },
    update = { type = "table", fields = Jobs.updateContract, required = { "method" },
        meaning = "Worker update hook and its invocation and completion policy." },
    upkeepMenuKey = { type = "string", meaning = "Existing context-menu text key for vehicle upkeep." },
    upkeepOrder = { type = "number", minimum = 1, integer = true, meaning = "Display rank in the vehicle upkeep menu." },
    upkeepPreparation = { type = "boolean", meaning = "Uses the retry rules for a vehicle upkeep preparation receipt." },
    visual = { type = "boolean", meaning = "Show the job as a construction row in the camp overlay." },
    zoneRule = { type = "table", fields = {
        rank = { type = "number", minimum = 1, integer = true },
        zones = { type = "table", key = { type = "string" }, element = { type = "boolean" } },
        inUse = { type = "method" },
        inUseReason = { type = "string" },
        beforeRemove = { type = "method" },
        removeReason = { type = "string" },
        removeTargetsFrom = { type = "string" },
        afterRemove = { type = "method" },
        invalidate = { type = "method" },
        cancelUnreachable = { type = "boolean" },
    }, required = { "rank", "zones" }, meaning = "Ranked job checks and cleanup around zone removal." },
    watchDuty = { type = "boolean", meaning = "Allows this work under the Base Watch restriction." },
    workVoiceGroup = { type = "string", meaning = "Work voice topic group for this job." },
}

local registration = { sealed = false, zoneRules = {} }

function registration.copyValue(value, rule, path)
    local expected, actual = rule.type, type(value)
    if expected == "method" and actual == "function" then return value end
    if expected == "method" or expected == "identifier" then
        if actual ~= "string" then return nil, "invalid_type:" .. path end
        if not string.match(value, "^[%a_][%w_]*$") then return nil, "invalid_value:" .. path end
        return value
    end
    if actual ~= expected then return nil, "invalid_type:" .. path end
    if rule.allowed and rule.allowed[value] == nil then return nil, "invalid_value:" .. path end
    if actual == "string" and value == "" then return nil, "invalid_value:" .. path end
    if actual == "number" and (value ~= value or value == math.huge or value == -math.huge
        or rule.minimum and value < rule.minimum or rule.integer and value % 1 ~= 0) then
        return nil, "invalid_value:" .. path
    end
    if actual ~= "table" then return value end
    return registration.copyTable(value, rule, path)
end

function registration.copyTable(value, rule, path)
    if type(value) ~= "table" or getmetatable(value) ~= nil then return nil, "invalid_type:" .. path end
    local result, count = {}, 0
    for key, child in pairs(value) do
        local safeKey, childRule = true, rule.element
        if rule.fields then
            if type(key) ~= "string" then return nil, "invalid_key:" .. path end
            childRule = rule.fields[key]
            if not childRule then return nil, "unknown_field:" .. path .. "." .. tostring(key) end
        elseif rule.array then
            safeKey = type(key) == "number" and key % 1 == 0 and key >= 1 and key <= #value
        else
            safeKey = registration.copyValue(key, rule.key, path)
        end
        if not safeKey then return nil, "invalid_key:" .. path end
        local copied, reason = registration.copyValue(child, childRule, path .. "." .. tostring(key))
        if reason then return nil, reason end
        result[key], count = copied, count + 1
    end
    if rule.array and count ~= #value then return nil, "invalid_key:" .. path end
    for _, field in ipairs(rule.required or registration.noFields) do
        if result[field] == nil then return nil, "missing_field:" .. path .. "." .. field end
    end
    if rule.requiredOne and result[rule.requiredOne[1]] == nil and result[rule.requiredOne[2]] == nil then
        return nil, "missing_field:" .. path .. "." .. rule.requiredOne[1]
    end
    return result
end

registration.noFields = {}
registration.definition = { fields = Jobs.contract }

function registration.refuse(kind, reason)
    local label = type(kind) == "string" and string.sub(kind, 1, 96) or "?"
    if type(print) == "function" then
        print("[LivingFellows][camp-jobs] " .. string.gsub(label, "%c", " ")
            .. " refused: " .. string.gsub(reason, "%c", " "))
    end
    return false, reason
end

registration.rolePlannerRows = {}
registration.rolePlanner = {
    required = { "name", "role", "rank", "owner", "method" },
    fields = {
        name = { type = "identifier" },
        role = { type = "string" },
        rank = { type = "number", minimum = 1, integer = true },
        owner = { type = "identifier" },
        method = { type = "method" },
        methodCheck = { type = "string", allowed = { ["function"] = true, present = true } },
        noRestriction = { type = "boolean" },
        notWatchLeader = { type = "boolean" },
        notOutdoorNight = { type = "boolean" },
        earlierAdmission = { type = "boolean" },
        actorOnly = { type = "boolean" },
        after = { type = "identifier" },
    },
}

function Jobs.registerRolePlanner(definition)
    local name = type(definition) == "table" and rawget(definition, "name")
    if registration.sealed then return registration.refuse(name, "sealed") end
    local row, reason = registration.copyTable(definition, registration.rolePlanner, "rolePlanner")
    if not row then return registration.refuse(name, reason) end
    if row.after == row.name then return registration.refuse(name, "planner_cannot_follow_itself") end
    local rows = registration.rolePlannerRows
    for _, prior in ipairs(rows) do
        if prior.name == row.name then return registration.refuse(name, "duplicate_role_planner") end
        if prior.rank == row.rank then return registration.refuse(name, "duplicate_role_planner_rank") end
        -- A follower runs after its named planner in the same pass, whichever loads first.
        if row.after == prior.name and prior.rank > row.rank
            or prior.after == row.name and row.rank > prior.rank then
            return registration.refuse(name, "planner_must_rank_after_its_target")
        end
    end
    rows[#rows + 1] = row
    table.sort(rows, function(left, right) return left.rank < right.rank end)
    return true
end

-- Runtime iterates this preordered list without copying it.
function Jobs.rolePlanners()
    return registration.rolePlannerRows
end

function Jobs.seal()
    registration.sealed = true
end

function Jobs.isSealed()
    return registration.sealed
end

function registration.indexZoneRule(kind, owner, policy)
    local row = { kind = kind, owner = owner, policy = policy }
    for zone, enabled in pairs(policy.zones) do
        if enabled then
            local rules = registration.zoneRules[zone] or {}
            registration.zoneRules[zone] = rules
            rules[#rules + 1] = row
            table.sort(rules, function(left, right)
                if left.policy.rank ~= right.policy.rank then return left.policy.rank < right.policy.rank end
                return left.kind < right.kind
            end)
        end
    end
end

function Jobs.zoneRules(zoneKind)
    return registration.zoneRules[zoneKind] or registration.noFields
end

function Jobs.validKind(kind)
    if type(kind) ~= "string" then return false end
    return string.match(kind, "^[%w_][%w_:%.%-]*$") ~= nil
        or string.match(kind, "^[%.%-][a-z0-9.%-]*:[a-z0-9_%-]+$") ~= nil
end

function Jobs.define(kind, definition)
    if registration.sealed then return registration.refuse(kind, "sealed") end
    if not Jobs.validKind(kind) then
        return registration.refuse(kind, "invalid_kind")
    end
    if definitions[kind] then return registration.refuse(kind, "duplicate_kind") end

    local entry, reason = registration.copyTable(definition, registration.definition, "definition")
    if not entry then return registration.refuse(kind, reason) end
    local dutyRole = entry.leaveDutyCheck and entry.leaveDutyCheck.role
    local rank = entry.upkeepOrder
    if rank and Jobs.upkeepKinds[rank] then return registration.refuse(kind, "duplicate_upkeep_order") end
    if dutyRole and leaveDutyChecks[dutyRole] then return registration.refuse(kind, "duplicate_leave_duty_role") end
    if entry.aliasOf then
        local target = definitions[entry.aliasOf]
        if not target or target.aliasOf then return registration.refuse(kind, "invalid_alias") end
        for field in pairs(entry) do
            if field ~= "aliasOf" then return registration.refuse(kind, "alias_has_policy") end
        end
    end

    local zone = entry.zoneRule
    if zone and (zone.inUse and not zone.inUseReason or zone.beforeRemove and not zone.removeReason
            or zone.removeTargetsFrom and zone.zones[zone.removeTargetsFrom] ~= true) then
        return registration.refuse(kind, "invalid_value:definition.zoneRule")
    end

    definitions[kind], Jobs.types[kind] = entry, true
    if zone then registration.indexZoneRule(kind, entry.owner, zone) end
    if rank then Jobs.upkeepKinds[rank] = kind end
    if dutyRole then leaveDutyChecks[dutyRole] = entry end
    if entry.abandonMethod then
        campAbandonKinds[#campAbandonKinds + 1] = kind
        table.sort(campAbandonKinds)
    end
    return true
end

-- Named methods stay late-bound so replacing an owner also replaces its hooks.
-- Add-on labels are display data associated with a successfully bound kind.
-- They never become another save field or replace a built-in translation.
function Jobs.defineAddon(kind, definition, label)
    local labelKey = SC.StableValue.addonTextKey(label)
    if not labelKey and not SC.StableValue.isAddonText(label, 48) then
        return false, "job_definition_invalid"
    end
    local accepted, reason = Jobs.define(kind, definition)
    if accepted ~= true then return false, reason end
    registration.addonLabels = registration.addonLabels or {}
    registration.addonLabels[kind] = labelKey and { translate = labelKey } or label
    return true
end

function Jobs.bindAddonLabels(resolve)
    registration.resolveAddonLabel = resolve
end

function Jobs.label(kind)
    local label = registration.addonLabels and registration.addonLabels[kind]
    if type(label) == "string" then return label end
    if label and registration.resolveAddonLabel then
        return registration.resolveAddonLabel(label, 48)
    end
end

function Jobs.isAddonKind(kind)
    return registration.addonLabels ~= nil and registration.addonLabels[kind] ~= nil
end

function Jobs.resolveMethod(ownerName, method, raw)
    if type(method) == "function" then return method end
    local owner = SC[ownerName]
    if method == nil then return nil, owner end
    if raw then return owner and owner[method], owner end
    local callback = type(owner) == "table" and owner[method]
    if type(callback) == "function" then return callback, owner end
    return nil, owner
end

function Jobs.cancelHook(job)
    local hook = Jobs.definition(job.type).cancel
    if hook and (not hook.applies or hook.applies(job)) then return hook end
end

function Jobs.retireHook(policy)
    return policy.retire or settlements.retireWorker
end

function Jobs.runSettlement(hook, job, worker, reason)
    local ownerName = hook.owner or Jobs.definition(job.type).owner
    local method, owner = Jobs.resolveMethod(ownerName, hook.method, hook.raw)
    if not method and (not hook.raw or not owner and hook.unavailable) then
        return hook.unavailable == nil, hook.unavailable
    end
    return settlements.arguments[hook.arg](method, job, worker, reason or hook.reason)
end

function registration.load(rows)
    for kind, entry in pairs(rows) do
        if not entry.aliasOf then Jobs.define(kind, entry) end
    end
    for kind, entry in pairs(rows) do
        if entry.aliasOf then Jobs.define(kind, entry) end
    end
end

registration.load(builtins)

-- A role guard also applies when the worker has no saved job of that type.
function Jobs.canLeaveDuty(actorId, role)
    local entry = leaveDutyChecks[role]
    if not entry then return true end
    local check, owner = Jobs.resolveMethod(entry.owner, entry.leaveDutyCheck.method, true)
    if not owner and not check then return true end
    return check(actorId)
end

function Jobs.canonicalType(kind)
    local entry = definitions[kind]
    return entry and entry.aliasOf or kind
end

function Jobs.definition(kind)
    return definitions[Jobs.canonicalType(kind)] or unknown
end

-- One order for each retry decision. A rule is the first match for the
-- phases it names. Separate phases preserve overlapping decisions, such as
-- a long requested delay and an independent restriction on automatic retry.
local STORAGE_FULL_REASONS = {
    floor_storage_full = false,
    destination_full = true,
    haul_destinations_full = true,
    car_unload_storage_full_or_missing = true,
}

local UNCERTAIN_RETRY_MARKERS = {
    "uncertain", "unverified", "unreadable", "outcome_unknown", "receipt",
    "owner_unknown", "marker", "ambiguous", "chef_native",
    "restart_needs_recovery", "fire_spread",
}

-- A prerequisite can change while the job is idle. It gets a fresh check
-- every minute and leaves the consecutive failure count alone.
local WAITING_REASONS = {
    actor_has_native_action = true, actor_state_busy = true,
    animal_audit_pending = true, animal_carry_capacity_low = true,
    animal_cattle_unsafe = true, animal_clean_supplies_missing = true,
    animal_device_unavailable = true, animal_egg_recovery_pending = true, animal_egg_reserved = true,
    animal_manure_capacity = true, animal_manure_reserved = true, animal_manure_storage_missing = true,
    animal_milk_carrier_unavailable = true, animal_milk_container_missing = true,
    animal_milk_container_unavailable = true, animal_milk_cow_unavailable = true,
    animal_milk_daily_limit = true, animal_milk_daylight = true, animal_milk_food_storage_missing = true,
    animal_milk_load_full = true, animal_milk_not_ready = true,
    animal_milk_resting = true, animal_milk_storage_reserved = true, animal_milk_stressed = true,
    animal_roost_delayed = true, animal_shear_load_full = true, animal_shear_not_ready = true,
    animal_shear_stressed = true, animal_shear_tool_unavailable = true, animal_sheep_unsafe = true,
    animal_soothe_unavailable = true, animal_wool_carrier_unavailable = true, animal_wool_storage_missing = true,
    animal_work_reserved = true, animal_zone_unavailable = true,
    area_unloaded = true, bandage_missing = true,
    barricade_target_gone = true, barricade_target_unloaded = true,
    base_gasoline_missing = true, base_storage_changed = true,
    base_storage_deposits_disabled = true, base_storage_unavailable = true,
    base_storage_unloaded = true, base_storage_withdrawals_disabled = true,
    base_supply_moved = true, base_supply_reserved = true,
    base_tire_pump_missing = true, base_wash_sink_missing = true,
    base_wash_water_missing = true, borrowed_book_reserved = true,
    borrowed_supply_missing = true, build_inputs_unavailable = true,
    build_target_unloaded = true, camp_craft_surface_unavailable = true,
    camp_job_target_gone = true, capacity_unavailable = true,
    car_above_auto_refuel_threshold = true, car_engine_on = true,
    car_engine_running = true, car_item_reserved_for_expedition = true,
    car_moving = true, car_refuel_can_reserved = true,
    car_refuel_worker_unavailable = true, car_tank_full = true,
    car_trunk_empty_or_reserved = true, car_trunk_full = true,
    car_trunk_locked = true, car_trunk_unloaded = true,
    car_unload_item_owned = true, car_unload_storage_full_or_missing = true,
    car_unload_worker_capacity = true, car_unloaded = true,
    chef_carry_capacity_low = true, chef_clean_water_missing = true,
    chef_cook_clearance_unloaded = true, chef_cook_ground_occupied = true,
    chef_cook_site_unavailable = true, chef_cook_spot_has_other_fire = true, chef_cook_spot_unloaded = true,
    chef_cooker_synchronizing = true, chef_cooker_unloaded = true, chef_dry_pasta_missing = true,
    chef_craft_surface_missing = true, chef_empty_pot_missing = true, chef_fire_fuel_missing = true,
    chef_fire_ignition_missing = true, chef_fire_recovery_unloaded = true,
    chef_fire_stones_missing = true, chef_fire_supply_home_unloaded = true,
    chef_food_storage_unavailable = true, chef_hot_cook_in_progress = true,
    chef_ingredient_missing = true, chef_native_action_pending = true,
    chef_other_fire_owned = true, chef_outdoor_heat_unavailable = true,
    chef_outdoor_night = true, chef_outdoor_rain = true, chef_pasta_requirements_missing = true,
    chef_player_not_at_camp = true, chef_portion_inputs_missing = true,
    chef_portion_requirements_missing = true, chef_pot_water_tainted = true,
    chef_propane_needed = true, chef_recipe_supplies_missing = true, chef_return_source_missing = true,
    chef_return_storage_missing = true, chef_soup_bowls_missing = true,
    chef_supply_changed = true, chef_supply_missing = true,
    chef_thaw_item_missing = true, clean_water_reserved = true,
    cleaning_busy = true, cleaning_carry_capacity_low = true,
    cleaning_cleaner_missing = true, cleaning_storage_busy = true,
    cleaning_supplies_missing = true, cleaning_supply_changed = true,
    cleaning_supply_reserved = true, cleaning_target_unavailable = true,
    cleaning_tool_missing = true, cleaning_water_or_bucket_missing = true,
    corpse_belongings_floor_missing = true, corpse_belongings_floor_unavailable = true,
    corpse_belongings_unavailable = true, destination_full = true,
    destination_storage_invalid = true, destination_storage_unloaded = true,
    dressing_native_owner_busy = true, dressing_stock_missing = true,
    dressing_storage_missing = true, farm_food_storage_missing = true,
    farm_output_storage_missing = true, farm_outside_night = true,
    farm_seed_reserve_changed = true, farm_supply_missing = true,
    farm_target_unloaded = true, farm_water_carry_capacity_low = true, fire_spread = true,
    floor_cargo_other_worker = true, floor_source_unloaded = true,
    floor_stack_return_pending = true, floor_storage_full = true,
    floor_storage_missing = true, floor_storage_unavailable = true,
    floor_trash_pile_missing = true, floor_trash_pile_unavailable = true,
    floor_worker_full = true, forager_needs_daylight = true,
    forager_rain = true, forager_spot_unloaded = true,
    forager_storage_full = true, forager_storage_full_or_unavailable = true,
    forager_tired = true, forager_worker_busy = true,
    gather_area_empty = true, gather_area_scan_incomplete = true,
    gather_candidates_temporarily_unavailable = true, gather_item_reserved = true,
    gather_quota_reserved = true, gather_source_unloaded = true,
    gather_worker_missing = true, generator_above_auto_refuel_threshold = true,
    generator_fuel_unavailable = true, generator_full = true,
    generator_not_running = true, generator_refuel_can_reserved = true,
    generator_service_unloaded = true, grave_area_empty = true,
    ["grave-site_area_empty"] = true, no_grave_site_near_body = true,
    haul_cargo_returned = true, haul_destinations_full = true,
    log_yard_empty = true, log_yard_full = true,
    log_yard_rope_missing = true, log_yard_rope_moved = true,
    log_yard_unloaded = true, log_yard_work_busy = true,
    lumber_night = true, maintenance_target_unloaded = true,
    medical_helper_busy = true, medical_supply_protected = true,
    medical_visit_owner_busy = true, medical_visit_patient_missing = true,
    missing_fuel = true, missing_lighter = true,
    no_bandage = true, no_bodies_in_burial_area = true,
    no_bodies_in_collection_areas = true, no_bodies_near_grave = true,
    no_bodies_near_open_grave = true, no_bodies_on_pyre = true,
    no_floor_items = true, no_logs_in_storage = true,
    no_open_grave = true, no_sortable_supply = true,
    no_water_for_bandages = true, outdoor_night = true,
    parking_not_stationary = true, patient_out_of_contact = true,
    player_build_in_progress = true, preserve_destination_missing = true,
    preserve_oven_hot = true, preserve_oven_unavailable = true, preserve_oven_unloaded = true,
    preserve_pantry_full = true, preserve_rack_actor_busy = true,
    preserve_rack_limit = true, preserve_rack_unloaded = true,
    preserve_reserve_full = true, preserve_supplies_missing = true,
    production_area_scan_incomplete = true, production_candidates_waiting = true,
    production_quota_reserved = true, production_recovery_worker_unloaded = true,
    production_resting = true, production_source_unloaded = true,
    production_target_unloaded = true, production_tool_source_unloaded = true,
    production_tool_storage_unloaded = true, production_worker_busy = true,
    production_worker_missing = true, radio_work_computer_missing = true,
    radio_work_locked = true, radio_work_no_power = true,
    radio_work_radio_missing = true, radio_work_worker_busy = true,
    raining = true, seat_spot_busy = true,
    service_cab_reserved = true, skill_reading_too_dark = true,
    sorted_storage_missing = true, splint_unavailable = true,
    tool_source_unavailable = true, trader_vehicle_reserved = true,
    trap_craft_inventory_full = true, trap_craft_materials_changed = true,
    trap_craft_materials_missing = true, trap_craft_place_unavailable = true, trap_craft_storage_unavailable = true,
    trap_craft_worker_busy = true, trap_line_knife_missing = true,
    trapper_bait_missing = true, trapper_knife_missing = true,
    trapper_site_obstructed = true, trapper_site_unloaded = true, trapper_storage_full_or_unavailable = true,
    trapper_trap_missing = true, trapper_worker_busy = true,
    tree_area_empty = true, unsafe_area = true,
    unsafe_or_busy = true, upkeep_storage_busy = true,
    upkeep_supply_reserved = true, upkeep_worker_unavailable = true,
    vehicle_upkeep_empty_water = true, wash_sink_carry_capacity_low = true, wash_source_missing = true,
    water_source_missing = true, window_spot_busy = true,
    window_unloaded = true, work_item_already_reserved = true,
    work_item_building = true, work_item_owned = true,
    work_item_reserved = true, work_side_busy = true,
    worker_exhausted = true, worker_overloaded = true,
    worker_owns_job = true,
}

Jobs.RETRY_RULES = {
    { id = "waiting_prerequisite", phases = { "waiting" },
        exact = WAITING_REASONS, delayMs = 60000 },
    { id = "waiting_supply", phases = { "waiting" },
        prefix = { "missing_tool:", "missing_build_supply:", "missing_supply:",
            "bodies_carry_items:", "action_pacing:", "chef_tool_missing:" }, delayMs = 60000 },
    { id = "waiting_pyre_streaming", phases = { "waiting" },
        exact = { ["pyre_unsafe:area_unloaded"] = true }, delayMs = 60000 },
    { id = "confirmed_target_missing", phases = { "targetGone" },
        exact = { camp_job_target_gone = true } },
    { id = "type_early_delay", phases = { "transient" }, lookup = "earlyRetryByReason" },
    { id = "blocked_work_side", phases = { "transient" },
        exact = { work_side_blocked = true }, delayMs = 180000, transient = true },
    { id = "busy_work_side", phases = { "transient" },
        exact = { work_side_busy = true }, delayMs = 15000, transient = true },
    { id = "production_wait", phases = { "transient" }, jobType = "production",
        exact = { lumber_night = true, worker_exhausted = true }, delayMs = 30000, transient = true },
    { id = "empty_upkeep_preparation", phases = { "transient", "requested", "upkeep" },
        policy = "upkeepPreparation", when = "upkeepPreparationReceipt", exact = {
            base_tire_pump_missing = true, base_wash_water_missing = true,
            base_wash_sink_missing = true, base_wash_sink_unreachable = true,
            upkeep_supply_route_unreachable = true, upkeep_supply_route_no_candidates = true,
        }, delayMs = 180000, transient = true },
    { id = "storage_full_delay", phases = { "transient" },
        when = "storageFullDelay", delayMs = 30000, transient = true },
    { id = "type_reason_delay", phases = { "transient" }, lookup = "retryByReason" },
    { id = "addon_default_delay", phases = { "transient" },
        when = "addonKind", lookup = "defaultRetryMs" },
    -- An unresolved effect counts as a failure. Keep its classification for
    -- the work report and for deciding whether an access edit proves anything.
    { id = "uncertain_default_retry", phases = { "transient" }, policy = "defaultRetryMs",
        contains = UNCERTAIN_RETRY_MARKERS, lookup = "defaultRetryMs", transient = false },
    { id = "animal_retry_override", phases = { "blockOverride" }, lookup = "retryHook" },
    { id = "dressing_batch_review", phases = { "manualReview" }, when = "dressingReview" },
    { id = "preservation_batch_review", phases = { "manualReview" },
        jobType = "preserve", when = "preservationReview" },
    { id = "removed_barricade", phases = { "targetGone" },
        jobType = "barricade", exact = { barricade_target_gone = true } },
    { id = "radio_owner_wait", phases = { "radio" },
        policy = "cancelWork", policyValue = "radio", exact = { radio_work_unavailable = true } },
    { id = "crowd_pause", phases = { "crowd" },
        exact = { ["path_blocked:blocked_dynamic"] = true }, delayMs = 2000 },
    { id = "chef_action_not_created", phases = { "long", "requested" },
        jobType = "cook", exact = { chef_native_action_missing = true }, autoRetry = true },
    { id = "type_long_delay", phases = { "long", "requested" }, lookup = "longRetryReasons",
        delayMs = LONG_RETRY_MS, long = true },
    { id = "navigation_exact", phases = { "navigation" }, exact = {
        movement_rejected = true, no_interaction_targets = true,
        no_path = true, approach_timeout = true,
    } },
    { id = "navigation_prefix", phases = { "navigation" },
        prefix = { "path_blocked:", "recovery_exhausted:" } },
    { id = "navigation_route", phases = { "navigation" }, contains = { "route_unreachable" } },
}

local retryRulesByPhase = {}
for _, rule in ipairs(Jobs.RETRY_RULES) do
    for _, phase in ipairs(rule.phases) do
        local rules = retryRulesByPhase[phase]
        if not rules then
            rules = {}
            retryRulesByPhase[phase] = rules
        end
        rules[#rules + 1] = rule
    end
end

local function reasonMatches(text, patterns, prefix)
    for index = 1, #patterns do
        local first = string.find(text, patterns[index], 1, true)
        if first and (not prefix or first == 1) then return true end
    end
    return false
end

local retryChecks = {}
function retryChecks.upkeepPreparationReceipt(job)
    local target = job.target
    return type(target) == "table" and (target.stage == nil or target.stage == "selecting")
        and target.itemId == nil and target.sourceStorageId == nil
        and target.before == nil and target.waterBefore == nil and target.actionStartedAt == nil
end

function retryChecks.storageFullDelay(_, reason)
    return STORAGE_FULL_REASONS[reason] == true
end

function retryChecks.addonKind(job)
    return Jobs.isAddonKind(job.type)
end

function retryChecks.dressingReview(job)
    return SC.BandageWashing and SC.BandageWashing.needsReview(job)
end

function retryChecks.preservationReview(job)
    return type(job.target) == "table" and job.target.phase == "review"
end

function retryChecks.radioUpdateAvailable()
    return type(SC.RadioWork) == "table" and type(SC.RadioWork.update) == "function"
end

local retryLookups = {}
function retryLookups.earlyRetryByReason(_, reason, policy)
    return policy.earlyRetryByReason and policy.earlyRetryByReason[reason]
end

function retryLookups.retryByReason(_, reason, policy)
    return policy.retryByReason and policy.retryByReason[reason]
end

function retryLookups.defaultRetryMs(_, _, policy)
    return policy.defaultRetryMs
end

function retryLookups.retryHook(job, reason, policy)
    -- Old targets may carry an animal operation on another job type. The
    -- farm hook still decides whether that operation needs the override.
    local hookPolicy = policy.retryHook and policy or definitions.farm
    local hook = Jobs.resolveMethod(hookPolicy.retryHookOwner, hookPolicy.retryHook)
    if hook then return hook(job, reason) end
end

function retryLookups.longRetryReasons(_, reason, policy, text)
    local rules = policy.longRetryReasons
    if not rules then return nil end
    for index = 1, #rules do
        local item = rules[index]
        if item.exact and reason == item.exact
            or item.contains and string.find(text, item.contains, 1, true) then
            return LONG_RETRY_MS, item.blocksAutoRetry
        end
    end
end

function Jobs.matchRetryRule(phase, job, reason, policy, context)
    local rules = retryRulesByPhase[phase]
    if not rules then return nil end
    policy = policy or Jobs.definition(job and job.type)
    local text = tostring(reason or "")
    for index = 1, #rules do
        local rule = rules[index]
        local field = rule.policy and policy[rule.policy]
        if (not rule.jobType or job and job.type == rule.jobType)
            and (not rule.policy or field and (rule.policyValue == nil or field == rule.policyValue))
            and (not rule.exact or rule.exact[reason])
            and (not rule.prefix or reasonMatches(text, rule.prefix, true))
            and (not rule.contains or reasonMatches(text, rule.contains, false))
            and (not rule.when or retryChecks[rule.when](job, reason, context)) then
            if not rule.lookup then return rule end
            local value, extra = retryLookups[rule.lookup](job, reason, policy, text)
            if value then return rule, value, extra end
        end
    end
end

-- A failed lookup only proves absence when it read the entire loaded square
-- and the saved identity was valid. A found object or an inconclusive lookup
-- breaks the streak even if the owner continues working this pulse.
function Jobs.resolveJobObject(job, record, unavailable, gone)
    local object, reason, complete = SC.BaseLife.resolveObject(record)
    if not object and reason == "object_identity_mismatch" and complete == true then
        return nil, gone or "camp_job_target_gone"
    end
    job.missingTargetChecks = nil
    return object, not object and unavailable or nil
end

function Jobs.storageFullReason(reason)
    return STORAGE_FULL_REASONS[reason] ~= nil
end

function Jobs.navigationRetryReason(reason)
    return Jobs.matchRetryRule("navigation", nil, tostring(reason or "")) ~= nil
end

function Jobs.retryDelay(job, reason)
    local rule, value = Jobs.matchRetryRule("transient", job, reason)
    local delay = value or rule and rule.delayMs
    if rule and rule.transient == false then return nil, delay end
    return delay
end

function Jobs.radioUpdateAvailable()
    return retryChecks.radioUpdateAvailable()
end

function Jobs.requestedRetryMs(job, reason, policy)
    local rule, value = Jobs.matchRetryRule("requested", job, reason, policy)
    return value or rule and rule.delayMs
end

function Jobs.longRetryFor(job, reason, policy)
    local rule, delay, denied = Jobs.matchRetryRule("long", job, reason, policy)
    if rule and rule.autoRetry == true then return nil, nil, true end
    return delay, denied
end

function Jobs.roleLossRule(job, role)
    local entry = Jobs.definition(job.type)
    local rule = entry.roleLoss and (entry.roleLoss[role] or entry.roleLoss["*"])
    local flag = rule and entry.roleLossTargetFlag
    if flag and (type(job.target) ~= "table" or job.target[flag] ~= true) then return nil end
    return rule
end

function Jobs.canSettleRoleLoss(job)
    local entry = Jobs.definition(job.type)
    local method = entry.roleLossCheck
    if not method then return true end
    local check = Jobs.resolveMethod(entry.owner, method)
    if not check then return false, "base_work_cancel_unavailable" end
    return check(job.id)
end

-- A running legacy Haul keeps its single-item driver. Restore and enqueue
-- use the Sort driver unless the old request specified a source or destination.
function Jobs.isSingleItemTransfer(job)
    return job.type == "haul" or job.singleItemTransfer == true
end

function Jobs.sortBatchOwner(method)
    local update, batch = Jobs.resolveMethod("SortBatch", "update")
    if update and (method == nil or Jobs.resolveMethod("SortBatch", method)) then return batch end
end

function Jobs.stockBatchReceipt(job)
    local target = type(job) == "table" and job.target
    local receipt = type(target) == "table" and target.stockBatch
    if type(receipt) == "table" then return receipt end
end

function Jobs.savedStockBatchJob(owner)
    if type(owner) ~= "string" then return nil end
    local life = SC.BaseLife
    local base = life and life.active and life.active()
    for index, job in ipairs(base and base.jobs or {}) do
        if index > 256 then break end
        local saved = Jobs.stockBatchReceipt(job)
        if saved and saved.owner == owner then return job end
    end
end

function Jobs.stockBatchInventoryPending(owner)
    local batch = SC.SortBatch
    if batch and type(batch.pendingInventory) == "function" then return batch.pendingInventory(owner) end
    local saved = Jobs.stockBatchReceipt(Jobs.savedStockBatchJob(owner))
    return saved ~= nil and type(saved.ids) == "table" and #saved.ids > 0
end

function Jobs.exactCargoOwner(kind)
    local entry = Jobs.definition(kind)
    if not entry.exactCargo then return end
    local _, owner = Jobs.resolveMethod(entry.owner)
    return type(owner) == "table" and owner or nil
end

-- Prepare camp-owned receipts even if their last queued job has gone.
function Jobs.prepareAbandon()
    for _, kind in ipairs(campAbandonKinds) do
        local entry = Jobs.definition(kind)
        local prepare = Jobs.resolveMethod(entry.owner, entry.abandonMethod)
        if prepare then
            local released, reason = prepare("camp_abandoned")
            if released ~= true then return false, reason or entry.abandonFailureReason end
        end
    end
    return true
end

local function hasWorker(id)
    return type(id) == "string" and id ~= ""
end

local function hasEntries(value)
    if type(value) ~= "table" then return false end
    for _ in pairs(value) do return true end
    return false
end

function Jobs.hasExactCargoReceipt(job)
    local target = job.target
    return type(target) == "table" and (hasWorker(target.stage)
        and target.stage ~= "selecting" and target.stage ~= "preparing"
        or type(target.itemId) == "number" or hasWorker(target.itemId)
        or type(target.receipt) == "table" or target.serviceStarted == true
        or hasWorker(target.sourceStorageId) or type(target.canBefore) == "number"
        or type(target.tankBefore) == "number" or type(target.waterBefore) == "number"
        or type(target.fillBefore) == "number" or type(target.actionStartedAt) == "number"
        or hasWorker(target.outputId) or type(target.outputNativeId) == "number"
        or type(target.yardUnstack) == "table"
        or hasEntries(target.logs)
        or hasEntries(target.ropes)
        or target.attempted == true)
end

local cancelOwners = {}
for _, entry in pairs(definitions) do
    if entry.exactCargo or entry.receiptKind then
        local actorCancel = entry.receiptKind == "farm" or entry.receiptKind == "cook"
            or entry.receiptKind == "dressings" or entry.receiptKind == "floor" or entry.receiptKind == "preserve"
        cancelOwners[entry.owner] = actorCancel and "cancelActor" or "cancel"
    end
end
cancelOwners.MedicalVisits = "cancelActor"

local function methodUnavailable(name, method)
    return Jobs.resolveMethod(name, method) == nil
end

function Jobs.needsCancelCheck()
    if not Jobs.sortBatchOwner() or methodUnavailable("LogYard", "cancelUnstack") then return true end
    for name, method in pairs(cancelOwners) do
        if methodUnavailable(name, method) then return true end
    end
    return false
end

local function yardReceipt(job)
    local target = type(job) == "table" and job.target
    return type(target) == "table" and type(target.yardUnstack) == "table" and target.yardUnstack or nil
end

local function waitsForYard(job, method)
    return yardReceipt(job) ~= nil and (
        methodUnavailable("LogYard", "cancelUnstack")
        or method == "releaseAffinity" and methodUnavailable("LogYard", "releaseUnstackAffinity"))
end

function Jobs.involvesActor(job, id)
    if job.assignedId == id or job.reservedBy == id then return true end
    local receipt = yardReceipt(job)
    return receipt ~= nil and receipt.ownerId == id
end

-- An idle row needs no settlement. A lease, assigned worker or saved
-- receipt must wait until that chore can settle its own work.
function Jobs.isMedicalVisit(job)
    return type(job) == "table" and job.type == "replace_bandage"
        and type(job.target) == "table" and type(job.target.patientId) == "string"
end

local receiptChecks = {
    craft = function(_, target) return target.started == true or target.settle == true end,
    forage = function(_, target) return hasWorker(target.spot) or target.store == true end,
    farm = function(job, target, base)
        if target.harvestStarted == true then return true end
        local life = SC.BaseLife
        return life and type(life.hasFarmJobReceipt) == "function" and life.hasFarmJobReceipt(job.id, base)
    end,
    cook = function(job, target, base)
        local life = SC.BaseLife
        base = base or (life and type(life.active) == "function" and life.active())
        return hasWorker(target.cookPhase) and target.cookPhase ~= "selected"
            or type(target.fireOp) == "table"
            or target.fireRecoveryRequired == true or target.ownsOutdoorHeat == true
            or hasEntries(target.chefSupplies)
            or type(base) == "table" and type(base.chefOwnedHeat) == "table"
                and base.chefOwnedHeat.jobId == job.id
    end,
    preserve = function(_, target) return target.phase ~= "gather" end,
    floor = function(_, target)
        return type(target.floorCargo) == "table" or type(target.floorStack) == "table"
    end,
    dressings = function(_, target) return type(target.dressingBatch) == "table" end,
    medical = function(_, target)
        local visit = target.medicalVisit
        return type(visit) == "table" and (hasWorker(visit.owner) or hasWorker(visit.careKey)
            or visit.phase == "treating" or visit.phase == "recovery")
    end,
}

local function receiptOwner(job)
    local entry = type(job) == "table" and Jobs.definition(job.type)
    if not entry then return nil end
    if Jobs.isMedicalVisit(job) then return "MedicalVisits", receiptChecks.medical end
    if entry.exactCargo then return entry.owner, Jobs.hasExactCargoReceipt end
    if entry.receiptKind then return entry.owner, receiptChecks[entry.receiptKind], entry.cancelMethod end
    return nil
end

local function hasOutstandingWork(job, checkReceipt, base)
    if hasWorker(job.assignedId) or hasWorker(job.reservedBy)
        or job.state == "active" or job.state == "reserved" then return true end
    return checkReceipt and checkReceipt(job, type(job.target) == "table" and job.target or {}, base) == true or false
end

function Jobs.hasOutstandingWork(job, base)
    if Jobs.stockBatchReceipt(job) then return true end
    local name, checkReceipt = receiptOwner(job)
    return name ~= nil and hasOutstandingWork(job, checkReceipt, base)
end

local involvesExactActor = Jobs.involvesActor
function Jobs.involvesActor(job, id)
    if involvesExactActor(job, id) then return true end
    local target = job.target
    if type(target) ~= "table" then return false end
    if Jobs.isMedicalVisit(job) and (target.patientId == id
            or type(target.medicalVisit) == "table" and target.medicalVisit.owner == id) then return true end
    local function receiptNamesActor(receipt)
        return type(receipt) == "table" and (receipt.owner == id or receipt.ownerId == id)
    end
    if receiptNamesActor(target.dressingBatch) or receiptNamesActor(target.floorCargo)
        or receiptNamesActor(target.floorStack) or receiptNamesActor(target.stockBatch) then return true end
    if Jobs.definition(job.type).receiptKind == "farm" then
        if target.harvestStarted == true and target.harvestActorId == id then return true end
        local life = SC.BaseLife
        return life and type(life.hasFarmJobReceipt) == "function" and life.hasFarmJobReceipt(job.id, nil, id)
    end
    return false
end

function Jobs.waitsForOwner(job, method, includeUnstarted, base)
    if waitsForYard(job, method) then return true end
    if Jobs.stockBatchReceipt(job) and not Jobs.sortBatchOwner() then return true end
    local name, checkReceipt, cancelMethod = receiptOwner(job)
    if not name then return false end
    if method == "cancelActor" then
        method = cancelOwners[name]
    elseif method == "release" and checkReceipt == receiptChecks.floor
            and Jobs.definition(job.type).pauseOnRelease then
        method = "pauseJob"
    elseif method == "cancel" or method == "release"
            or method == "releaseAffinity" and checkReceipt ~= Jobs.hasExactCargoReceipt then
        method = cancelMethod or "cancel"
    end
    local callback, owner = Jobs.resolveMethod(name, method)
    -- Expiry checks for the owner before choosing its exact settlement callback.
    local ownerMissing = type(owner) ~= "table" and not callback
    return (ownerMissing or method and not callback or type(job.target) ~= "table")
        and (includeUnstarted == true or hasOutstandingWork(job, checkReceipt, base)) or false
end
