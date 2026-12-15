-- SPDX-License-Identifier: MIT
-- Save IDs and routing rules for camp chores. Client owners are looked up
-- when needed so loading the shared registry never captures a client module.
LivingFellows = LivingFellows or {}
local SC = LivingFellows
local Jobs = {}
SC.CampJobs = Jobs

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
    haul_destinations_full = 60000,
    haul_cargo_returned = 30000,
    destination_full = 60000,
    floor_storage_full = 30000,
    floor_storage_missing = 30000,
    floor_trash_pile_missing = 30000,
    floor_storage_unavailable = 30000,
    floor_source_unloaded = 30000,
    floor_worker_full = 30000,
    floor_trash_pile_unavailable = 30000,
}
local gatherRetry = {
    destination_full = 30000,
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

local definitions = {
    barricade = {
        owner = "BaseWork",
        cancelRoute = "workOrder",
        retireRoute = "command",
        affinity = { generalist = 2, guard = 4, builder = 9, maintainer = 25 },
        update = "barricade",
        constructionKind = "barricade",
        workVoiceGroup = "barricade",
    },
    build = {
        owner = "BaseWork",
        cancelRoute = "leasedBuild",
        affinity = { generalist = 2, builder = 10 },
        update = "build",
        constructionKind = "build",
        workVoiceGroup = "build",
    },
    camp_craft = {
        owner = "TrapCraftWork",
        cancelRoute = "baseWork",
        cancelWork = "field",
        cancelOnLeaseExit = true,
        retireManaged = true,
        expiredWork = "field",
        checkRecipeRole = true,
        defaultRetryMs = 60000,
        affinity = { guard = 4, medic = 3, trapper = 20, forager = 6 },
        update = "field",
        unstartedCraft = true,
    },
    clean = {
        owner = "BaseWork",
        cancelRoute = "baseWork",
        cancelWork = "clean",
        expiredWork = "cleanLoans",
        checkCleaningSupplies = true,
        watchDuty = true,
        earlyRetryByReason = cleanRetry,
        affinity = { generalist = 3, corpsekeeper = 2, maintainer = 10 },
        update = "clean",
        workVoiceGroup = "clean",
    },
    cook = {
        owner = "ChefWork",
        cancelRoute = "chef",
        retireManaged = true,
        forgetGone = true,
        expiredWork = "chef",
        chefOnlyUnlessCleanup = true,
        watchDuty = true,
        affinity = { chef = 30 },
        update = "cook",
        workVoiceGroup = "cook",
    },
    craft_supply = {
        owner = "Downtime",
        retireRoute = "cancel",
        watchDuty = true,
        affinity = { generalist = 3, quartermaster = 4 },
        workVoiceGroup = "repair",
    },
    farm = {
        owner = "FarmWork",
        cancelRoute = "farm",
        retireManaged = true,
        forgetGone = true,
        expiredWork = "goneWorker",
        reach = "farm",
        modifyFarmScore = true,
        prioritizeAssigned = true,
        outdoorRule = "ifUnknown",
        retryByReason = farmRetry,
        affinity = { farmer = 30 },
        update = "farm",
    },
    fetch = {
        owner = "BaseWork",
        cancelRoute = "baseWork",
        giveWayToBodies = true,
        watchDuty = true,
        affinity = {
            generalist = 4, guard = 1, builder = 3, quartermaster = 9, medic = 5,
            farmer = 3, trapper = 2, forager = 2, chef = 2, angler = 3,
            maintainer = 4,
        },
        update = "transfer",
        workVoiceGroup = "store",
    },
    forage = {
        owner = "ForagerWork",
        cancelRoute = "baseWork",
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
        update = "forage",
    },
    gather_materials = {
        owner = "GatherWork",
        cancelRoute = "gatherOrder",
        retireManaged = true,
        orderFamily = "gather",
        expiredWork = "goneWorker",
        retryByReason = gatherRetry,
        affinity = { generalist = 5, guard = 1, builder = 6, quartermaster = 8, woodcutter = 8 },
        update = "gather_materials",
        workVoiceGroup = "gather",
    },
    generator_service = {
        owner = "GeneratorServices",
        exactCargo = true,
        cancelRoute = "baseWork",
        expiredWork = "fuelReceipt",
        reach = "generator",
        update = "generator_service",
    },
    haul = {
        aliasOf = "sort",
    },
    inflate_tires = {
        owner = "VehicleUpkeep",
        exactCargo = true,
        cancelRoute = "baseWork",
        expiredWork = "fuelReceipt",
        reach = "roadVehicle",
        longUncertainRetry = true,
        upkeepPreparation = true,
        update = "vehicle_upkeep",
        upkeepOrder = 1,
        upkeepMenuKey = "UI_SC_Base_InflateTires",
        workVoiceGroup = "tires",
    },
    maintain = {
        aliasOf = "repair",
    },
    production = {
        owner = "Production",
        cancelRoute = "productionOrder",
        retireManaged = true,
        orderFamily = "production",
        expiredWork = "production",
        allowsToolReturn = true,
        prioritize = true,
        affinity = {
            generalist = 5, guard = 1, builder = 7, quartermaster = 4, medic = 2,
            farmer = 2, angler = 1, woodcutter = 30, corpsekeeper = 30,
        },
        update = "production",
    },
    radio_work = {
        owner = "RadioWork",
        pauseOnRelease = true,
        pauseOnBlock = true,
        requirePauseOwner = true,
        cancelRoute = "baseWork",
        cancelWork = "radio",
        watchDuty = true,
        earlyRetryByReason = radioRetry,
        update = "radio_work",
    },
    refuel_generator = {
        owner = "GeneratorRefuel",
        exactCargo = true,
        cancelRoute = "baseWork",
        expiredWork = "fuelReceipt",
        reach = "generator",
        longUncertainRetry = true,
        update = "refuel_generator",
        workVoiceGroup = "generator",
    },
    refuel_vehicle = {
        owner = "VehicleRefuel",
        exactCargo = true,
        cancelRoute = "baseWork",
        expiredWork = "fuelReceipt",
        reach = "roadVehicle",
        longUncertainRetry = true,
        update = "refuel_vehicle",
        workVoiceGroup = "fuel",
    },
    repair = {
        owner = "Downtime",
        retireRoute = "cancel",
        watchDuty = true,
        affinity = { generalist = 3, builder = 5, maintainer = 15 },
        workVoiceGroup = "repair",
    },
    replace_bandage = {
        owner = "Medical",
        retireRoute = "cancel",
        watchDuty = true,
        affinity = { generalist = 2, medic = 10 },
        update = "medical",
    },
    sort = {
        owner = "BaseWork",
        cancelRoute = "stockTransfer",
        giveWayToBodies = true,
        stockBatch = true,
        watchDuty = true,
        retryByReason = sortRetry,
        affinity = {
            generalist = 4, quartermaster = 10, farmer = 2, trapper = 2, forager = 2,
            chef = 2, angler = 2,
        },
        update = "transfer",
        workVoiceGroup = "store",
    },
    sort_floor = {
        owner = "FloorSort",
        pauseOnRelease = true,
        cancelRoute = "stockTransfer",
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
        update = "sort_floor",
        workVoiceGroup = "store",
    },
    stack_logs = {
        owner = "LogYard",
        exactCargo = true,
        cancelRoute = "stockTransfer",
        forwardReleaseReason = true,
        expiredWork = "fuelReceipt",
        reach = "logYard",
        checkClaimAffinity = true,
        retryByReason = stackLogsRetry,
        affinity = { generalist = 5, quartermaster = 10, woodcutter = 30 },
        update = "stack_logs",
    },
    trap = {
        owner = "TrapperWork",
        cancelRoute = "baseWork",
        cancelWork = "field",
        cancelOnLeaseExit = true,
        retireManaged = true,
        expiredWork = "field",
        reach = "trapSite",
        assignedRole = "trapper",
        requiresReach = true,
        prioritizeAssigned = true,
        outdoorRule = "always",
        retryCallback = "trapJobRetryMs",
        retryByReason = trapRetry,
        affinity = { trapper = 30 },
        update = "field",
    },
    trap_supply = {
        owner = "TrapCraftWork",
        cancelRoute = "baseWork",
        cancelWork = "field",
        cancelOnLeaseExit = true,
        retireManaged = true,
        expiredWork = "field",
        assignedRole = "trapper",
        prioritizeAssigned = true,
        defaultRetryMs = 60000,
        affinity = { trapper = 28 },
        update = "field",
        unstartedCraft = true,
    },
    unload_vehicle = {
        owner = "VehicleUnload",
        exactCargo = true,
        cancelRoute = "baseWork",
        reach = "parking",
        affinity = { generalist = 5, quartermaster = 12 },
        update = "unload_vehicle",
        workVoiceGroup = "unload",
    },
    wash_dressings = {
        owner = "BandageWashing",
        cancelRoute = "stockTransfer",
        cancelWork = "washBatch",
        cancelBatchOnRelease = true,
        expiredWork = "dressings",
        earlyRetryByReason = washDressingsRetry,
        affinity = { generalist = 2, medic = 12 },
        update = "wash_dressings",
        workVoiceGroup = "dressings",
    },
    wash_vehicle = {
        owner = "VehicleUpkeep",
        exactCargo = true,
        cancelRoute = "baseWork",
        expiredWork = "fuelReceipt",
        reach = "roadVehicle",
        longUncertainRetry = true,
        upkeepPreparation = true,
        update = "vehicle_upkeep",
        upkeepOrder = 2,
        upkeepMenuKey = "UI_SC_Base_WashCar",
        workVoiceGroup = "wash",
    },
}
local unknown = {}
Jobs.types = {}
Jobs.upkeepKinds = {}
for kind, entry in pairs(definitions) do
    Jobs.types[kind] = true
    if entry.upkeepOrder then Jobs.upkeepKinds[entry.upkeepOrder] = kind end
end

function Jobs.canonicalType(kind)
    local entry = definitions[kind]
    return entry and entry.aliasOf or kind
end

function Jobs.definition(kind)
    return definitions[Jobs.canonicalType(kind)] or unknown
end

-- A running legacy Haul keeps its single-item driver. Restore and enqueue
-- use the Sort driver unless the old request specified a source or destination.
function Jobs.isSingleItemTransfer(job)
    return job.type == "haul" or job.singleItemTransfer == true
end

function Jobs.exactCargoOwner(kind)
    local entry = Jobs.definition(kind)
    local owner = entry.exactCargo and SC[entry.owner]
    return type(owner) == "table" and owner or nil
end

local function hasWorker(id)
    return type(id) == "string" and id ~= ""
end

local function hasEntries(value)
    if type(value) ~= "table" then return false end
    for _ in pairs(value) do return true end
    return false
end

local function carriesExactWork(job)
    if hasWorker(job.assignedId) or hasWorker(job.reservedBy)
        or job.state == "active" or job.state == "reserved" then return true end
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
    if entry.exactCargo then cancelOwners[entry.owner] = "cancel" end
end

local function methodUnavailable(name, method)
    local owner = SC[name]
    return type(owner) ~= "table" or type(owner[method]) ~= "function"
end

function Jobs.needsCancelCheck()
    if methodUnavailable("LogYard", "cancelUnstack") then return true end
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
function Jobs.waitsForOwner(job, method, includeUnstarted)
    if waitsForYard(job, method) then return true end
    local entry = type(job) == "table" and Jobs.definition(job.type)
    if not entry or not entry.exactCargo then return false end
    local owner = Jobs.exactCargoOwner(job.type)
    return (not owner or type(owner[method]) ~= "function" or type(job.target) ~= "table")
        and (includeUnstarted == true or carriesExactWork(job)) or false
end
