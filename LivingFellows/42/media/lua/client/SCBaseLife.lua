-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows
local Lifecycle = SC.Lifecycle or {}
if not SC.CampJobs and type(require) == "function" then require "SCCampJobs" end
if not SC.SaveSections and type(require) == "function" then require "SCSaveSections" end
if not SC.GameplayUtil and type(require) == "function" then pcall(require, "SCGameplayUtil") end
if not SC.StableValue and type(require) == "function" then pcall(require, "SCStableValue") end
if not SC.BaseObjectRef and type(require) == "function" then pcall(require, "SCBaseObjectRef") end
if not SC.Topology and type(require) == "function" then pcall(require, "SCTopology") end
if not SC.FarmStorage and type(require) == "function" then require "SCFarmStorage" end
if type(require) == "function" then require "SCSupplyCategories" end

SC.BaseLife = SC.BaseLife or {}
local BaseLife = SC.BaseLife

BaseLife.VERSION = 1
BaseLife.WORK_VERSION = 1
BaseLife.ROLES = SC.CampJobs.roles
-- Watch permits indoor duty. Quarantine and exile suspend work, never care.
BaseLife.RESTRICTIONS = { watch = true, quarantine = true, exiled = true }
BaseLife.ZONE_TYPES = {
    area = true, work = true, rest = true, social = true, guard = true,
    rally = true, quarantine = true, lumber = true, farm = true, fishing = true,
    burial = true, pyre = true, parking = true, log_yard = true,
    sorting_floor = true, trash_pile = true,
}
BaseLife.STORAGE_CATEGORIES = SC.SupplyCategories.storageIds
BaseLife.JOB_TYPES = SC.CampJobs.types
BaseLife.GATHER_MATERIALS = {
    logs = "Base.Log",
    planks = "Base.Plank",
}
BaseLife.GATHER_ZONE_KINDS = { work = true, lumber = true }
local LEGACY_DEFAULT_AREA_RADIUS = 6
local PREVIOUS_DEFAULT_AREA_RADIUS = 7

-- Persisted production operations. This table is the save schema only:
-- SCProduction registers the runtime behaviour for each id. Keeping the
-- schema here lets restore validate and quarantine rows even when the
-- behaviour module is unavailable. New operations add a row through
-- BaseLife.registerProductionOperation before any save is restored.
BaseLife.PRODUCTION_VERSION = 1
BaseLife.FARM_VERSION = 1
BaseLife.PRODUCTION_COUNTERS = {
    "treesFelled", "logsDropped", "planksMade", "gravesDug", "bodiesBuried", "gravesClosed",
    "bodiesCollected", "bodiesBurned", "pyresLit", "fallenBuried",
}
BaseLife.PRODUCTION_OPERATIONS = {
    fell_trees = {
        zoneKinds = { lumber = true }, unit = "trees", maxRequested = 40,
        defaultRequested = 5, destination = "optional",
        settings = { haulLogs = { kind = "boolean", default = true } },
    },
    saw_planks = {
        unit = "planks", maxRequested = 60, defaultRequested = 12,
        source = true, destination = true, settings = {},
    },
    dig_graves = {
        zoneKinds = { burial = true }, unit = "graves", maxRequested = 6,
        defaultRequested = 1, settings = {},
    },
    bury_bodies = {
        zoneKinds = { burial = true }, unit = "bodies", maxRequested = 25,
        defaultRequested = 5,
        settings = {
            withBelongings = { kind = "boolean", default = false },
            closeWhenDone = { kind = "boolean", default = false },
            digIfNeeded = { kind = "boolean", default = true },
            marker = { kind = "enum", values = { none = true, wood = true }, default = "none" },
        },
    },
    -- Collect bodies from the camp and lumber areas and dispose of them in the
    -- chosen burial ground (bury) or pyre (burn): the zone kind decides.
    collect_bodies = {
        zoneKinds = { burial = true, pyre = true }, unit = "bodies", maxRequested = 25,
        defaultRequested = 5,
        settings = {
            fromCamp = { kind = "boolean", default = true },
            fromLumber = { kind = "boolean", default = true },
            withBelongings = { kind = "boolean", default = false },
            autoCorpsekeeper = { kind = "boolean", default = false },
            inferredCorpsekeeper = { kind = "boolean", default = false },
            marker = { kind = "enum", values = { none = true, wood = true }, default = "none" },
            requireDry = { kind = "boolean", default = true },
        },
    },
    burn_bodies = {
        zoneKinds = { pyre = true }, unit = "bodies", maxRequested = 25,
        defaultRequested = 5,
        settings = {
            withBelongings = { kind = "boolean", default = false },
            requireDry = { kind = "boolean", default = true },
        },
    },
}

local JOB_STATES = {
    pending = true, reserved = true, active = true, blocked = true,
    manual = true, completed = true, cancelled = true,
}
function BaseLife.upkeepSupplyRetryMs(job, reason)
    if type(job) ~= "table" then return nil end
    local rule = SC.CampJobs.matchRetryRule("upkeep", job, reason)
    return rule and rule.delayMs
end

BaseLife.REQUESTED_RETRY = "requested"

function BaseLife.requestedRetryMs(job, reason, policy)
    return SC.CampJobs.requestedRetryMs(job, reason, policy)
end

function BaseLife.trapJobRetryMs(reason)
    return SC.CampJobs.definition("trap").retryByReason[reason]
end

local function transientJobDelay(job, reason)
    if type(job) ~= "table" then return nil end
    return SC.CampJobs.retryDelay(job, reason)
end

local WORK_ORDER_STATES = {
    running = true, paused = true, blocked = true, completed = true, cancelled = true,
}
local WORK_RECEIPT_PHASES = {
    selected = true, carried = true, depositing = true, recovery = true,
    delivered = true, released = true, cancelled = true, quarantined = true,
}

local document
-- Maintain the audit's index when roster membership changes. A maintenance
-- pulse can then inspect one resident without traversing or sorting a camp.
local residentAudit = { ids = {}, positions = {}, cursor = 1 }
function residentAudit.add(id)
    if residentAudit.positions[id] then return end
    local index = #residentAudit.ids + 1
    residentAudit.ids[index], residentAudit.positions[id] = id, index
end
function residentAudit.remove(id)
    local index = residentAudit.positions[id]
    if not index then return end
    local ids = residentAudit.ids
    local last = ids[#ids]
    ids[index], residentAudit.positions[last] = last, index
    ids[#ids], residentAudit.positions[id] = nil, nil
    if residentAudit.cursor > #ids then residentAudit.cursor = 1 end
end
function residentAudit.reset(residents)
    residentAudit.ids, residentAudit.positions, residentAudit.cursor = {}, {}, 1
    for id in pairs(residents) do residentAudit.add(id) end
end

local draftZone
local operations = { stockRevision = 0, storageRevision = 0 }
local autonomousTreeScan
local autonomousBodyScan
local autonomousBodyUrgencyBaseId, autonomousBodyUrgencyUntil
local autonomousWorkerCursor = 0
local receiptIsTerminal
local autonomousRetryAt = {}
local workConsistencyRevision = 0
local autoFloorScan
local autoFloorLinks = {}

local DEFENSE_POLICIES = { rotation = true, role_based = true, all_hands = true }
local WORKLOAD_POLICIES = { essential = true, balanced = true, continuous = true }
local defaultStockTargets = {
    food = 3, water = 2, medical = 1, construction = 2, ammunition = 6,
}

function operations.stockCategory(storage)
    local category = storage.category == "fresh_food" and "food" or storage.category
    if defaultStockTargets[category] ~= nil then return category end
end

operations.craftStockTypes = {
    "Base.Twine", "Base.PlantainCataplasm", "Base.ComfreyCataplasm", "Base.WildGarlicCataplasm",
}

function operations.trackContainer(storage, container)
    local prior = operations.containers[storage]
    if prior == container then return end
    if prior and operations.storages[prior] == storage then operations.storages[prior] = nil end
    operations.containers[storage] = container
    if container then operations.storages[container] = storage end
end

function operations.structureChanged()
    operations.stockRevision = operations.stockRevision + 1
    operations.scan = nil
end

function operations.storageChanged()
    operations.storageRevision = operations.storageRevision + 1
    operations.structureChanged()
end

function operations.reset(base)
    operations.storageChanged()
    operations.cache = nil
    operations.rows = setmetatable({}, { __mode = "k" })
    operations.containers = setmetatable({}, { __mode = "kv" })
    operations.storages = setmetatable({}, { __mode = "kv" })
    for _, storage in ipairs(base and base.storages or {}) do
        operations.rows[storage] = true
    end
    if operations.resetAddonJobAttempts then operations.resetAddonJobAttempts() end
end

function BaseLife.bindAddonJobReset(reset)
    if type(reset) ~= "function" or operations.resetAddonJobAttempts then return false end
    operations.resetAddonJobAttempts = reset
    return true
end

-- Record only matched native endpoints. The timeout still covers changes
-- made outside Living Fellows and containers that have yet to be resolved.
function BaseLife.noteStockContainerChanged(container)
    if not operations.storages[container] then return false end
    operations.stockRevision = operations.stockRevision + 1
    return true
end

function BaseLife.stockRevision()
    return operations.stockRevision
end

function BaseLife.storageRevision()
    return operations.storageRevision
end

local function U()
    return SC.GameplayUtil
end

local function bumpWorkConsistencyRevision()
    workConsistencyRevision = workConsistencyRevision + 1
    if workConsistencyRevision >= 9007199254740000 then workConsistencyRevision = 1 end
    return workConsistencyRevision
end

-- Scheduled persistence snapshots the work ledger before actor inventories.
-- This monotonic main-thread revision binds both halves of that consistency
-- unit without synchronously copying the potentially large receipt snapshots
-- again at commit time.
function BaseLife.noteWorkOwnershipMutation()
    return bumpWorkConsistencyRevision()
end

function BaseLife.workConsistencyRevision()
    return workConsistencyRevision
end

local function R()
    return SC.BaseObjectRef
end

local function now()
    local utility = U()
    return utility and utility.nowMs and utility.nowMs() or math.floor(os.clock() * 1000)
end

local function finite(value, fallback)
    value = tonumber(value)
    if value == nil or value ~= value or value == math.huge or value == -math.huge then
        return fallback
    end
    return value
end

local function integer(value, fallback, low, high)
    value = math.floor(finite(value, fallback or 0))
    if low ~= nil and value < low then value = low end
    if high ~= nil and value > high then value = high end
    return value
end

local function cleanText(value, fallback, maximum)
    local result = type(value) == "string" and value or tostring(value or "")
    result = string.gsub(result, "[%c]", "")
    if result == "" then result = fallback or "" end
    maximum = maximum or 64
    if #result > maximum then result = string.sub(result, 1, maximum) end
    return result
end

local function stableCopy(value, depth, remaining)
    return SC.StableValue.copyStrict(value, {
        maxDepth = tonumber(depth) or 8,
        maxEntries = type(remaining) == "table" and remaining.count or 4096,
        path = "$.baseLife",
    })
end

local function position(value)
    if type(value) == "table" and finite(value.x, nil) ~= nil and finite(value.y, nil) ~= nil then
        return {
            x = integer(value.x, 0), y = integer(value.y, 0), z = integer(value.z, 0),
        }
    end
    local utility = U()
    if not utility or not value then return nil end
    local x, y, z = utility.position(value)
    if x == nil or y == nil then
        local square = utility.squareOf(value)
        x, y, z = utility.position(square)
    end
    if x == nil or y == nil then return nil end
    return { x = integer(x, 0), y = integer(y, 0), z = integer(z, 0) }
end

local function emptyDocument()
    return {
        version = BaseLife.VERSION,
        activeBaseId = nil,
        nextBaseSerial = 1,
        nextZoneSerial = 1,
        nextStorageSerial = 1,
        nextTargetSerial = 1,
        nextObjectSerial = 1,
        nextJobSerial = 1,
        bases = {},
        residents = {},
        restrictions = {},
        restrictionOwners = {},
        history = {},
    }
end

local function emptyWork()
    return {
        version = BaseLife.WORK_VERSION,
        nextOrderSerial = 1,
        nextReceiptSerial = 1,
        recoveryCursor = 1,
        orders = {},
        receipts = {},
        quarantine = nil,
    }
end

local function emptyProductionCounters()
    local counters = {}
    for _, key in ipairs(BaseLife.PRODUCTION_COUNTERS) do counters[key] = 0 end
    return counters
end

local function emptyProduction()
    return {
        version = BaseLife.PRODUCTION_VERSION,
        nextOrderSerial = 1,
        orders = {},
        counters = emptyProductionCounters(),
        quarantine = nil,
    }
end

local function emptyFarm()
    return {
        version = BaseLife.FARM_VERSION,
        nextReceiptSerial = 1,
        recoveryCursor = 1,
        receipts = {},
        animals = { version = 1, zones = {} },
    }
end

local function validId(value, prefix)
    return type(value) == "string" and #value >= 3 and #value <= 96
        and (prefix == nil or string.sub(value, 1, #prefix) == prefix)
end

local function normalizePoint(source)
    local point = position(source)
    if not point then return nil end
    return point
end

function operations.trapSite(source)
    if type(source) ~= "table" or not SC.StableValue.isFinite(source.x)
        or not SC.StableValue.isFinite(source.y)
        or source.x ~= math.floor(source.x) or source.y ~= math.floor(source.y)
        or source.z ~= 0 then return nil end
    return { x = source.x, y = source.y, z = 0 }
end

function operations.trapSiteIn(sites, point)
    if type(point) ~= "table" then return false end
    for _, site in ipairs(sites or {}) do
        if site.x == point.x and site.y == point.y and site.z == point.z then return true end
    end
    return false
end

function operations.trapLine(source)
    if type(source) ~= "table" or not validId(source.id) then return nil end
    local anchor = operations.trapSite(source.anchor)
    if not anchor then return nil end
    local valid, count = SC.StableValue.denseArray(source.sites, "sites", function() return false end, 4)
    if not valid then return nil end
    local sites = {}
    for index = 1, count do
        local row = source.sites[index]
        local site = operations.trapSite(row)
        if not site or math.abs(site.x - anchor.x) > 12 or math.abs(site.y - anchor.y) > 12
            or operations.trapSiteIn(sites, site) then return nil end
        for _, key in ipairs({ "kind", "trapType", "id" }) do
            if row[key] ~= nil then
                if type(row[key]) ~= "string" or #row[key] == 0 or #row[key] > 96 then return nil end
                site[key] = row[key]
            end
        end
        sites[index] = site
    end
    return { id = source.id, anchor = anchor, sites = sites }
end

local function normalizeZone(source)
    if type(source) ~= "table" or not validId(source.id, "zone:")
        or not BaseLife.ZONE_TYPES[source.kind] then return nil end
    local a = normalizePoint({ x = source.x1, y = source.y1, z = source.z })
    local b = normalizePoint({ x = source.x2, y = source.y2, z = source.z })
    if not a or not b then return nil end
    return {
        id = source.id,
        kind = source.kind,
        name = cleanText(source.name, source.kind, 48),
        x1 = math.min(a.x, b.x), y1 = math.min(a.y, b.y),
        x2 = math.max(a.x, b.x), y2 = math.max(a.y, b.y), z = a.z,
        lootOverflow = source.kind == "sorting_floor" and source.lootOverflow == true or nil,
        autoStair = source.kind == "area" and source.autoStair == true,
        autoStairFromZ = source.kind == "area" and source.autoStair == true
            and integer(source.autoStairFromZ, a.z) or nil,
        roomGroupId = validId(source.roomGroupId, "room:") and source.roomGroupId or nil,
        roomKey = type(source.roomKey) == "string" and #source.roomKey <= 512
            and source.roomKey or nil,
        createdAt = math.max(0, finite(source.createdAt, 0)),
    }
end

local function storageIndex(value)
    local index = finite(value, nil)
    if index and index >= 0 and index <= 2147483647 and index == math.floor(index) then return index end
end

local function storageType(value)
    return type(value) == "string" and #value > 0 and #value <= 96
        and not string.find(value, "[%c]") and value or nil
end

local function normalizeStorage(source)
    if type(source) ~= "table" or not validId(source.id, "storage:")
        or not BaseLife.STORAGE_CATEGORIES[source.category] then return nil end
    local reference = R() and R().normalize(source) or nil
    if not reference then return nil end
    local compartment, containerType = storageIndex(source.containerIndex), storageType(source.containerType)
    if source.containerIndex ~= nil or source.containerType ~= nil then
        if compartment == nil or containerType == nil or source.category == "milk" then return nil end
    end
    local reserves = {}
    local count = 0
    for itemType, amount in pairs(type(source.reserves) == "table" and source.reserves or {}) do
        if type(itemType) == "string" and itemType ~= "" and count < 64 then
            reserves[cleanText(itemType, "", 96)] = integer(amount, 0, 0, 9999)
            count = count + 1
        end
    end
    return {
        id = source.id, x = reference.x, y = reference.y, z = reference.z,
        objectIndex = reference.objectIndex, category = source.category,
        objectId = reference.objectId, objectSignature = reference.objectSignature,
        containerIndex = compartment, containerType = containerType,
        reserve = integer(source.reserve, 0, 0, 9999), reserves = reserves,
        withdrawals = source.withdrawals ~= false, deposits = source.deposits ~= false,
        createdAt = math.max(0, finite(source.createdAt, 0)),
    }
end

local function normalizeTarget(source)
    if type(source) ~= "table" or not validId(source.id, "target:") then return nil end
    local reference = R() and R().normalize(source) or nil
    if not reference then return nil end
    local kind = source.kind == "barricade" and "barricade" or "maintain"
    return {
        id = source.id, kind = kind, x = reference.x, y = reference.y, z = reference.z,
        objectIndex = reference.objectIndex, threshold = integer(source.threshold, 65, 1, 100),
        objectId = reference.objectId, objectSignature = reference.objectSignature,
        enabled = source.enabled ~= false, createdAt = math.max(0, finite(source.createdAt, 0)),
    }
end

function operations.jobTargetLimit(policy, target)
    local batch = policy.batchTargetLimit and type(target) == "table" and (target.stockBatch or target.floorStack)
    if type(batch) == "table" and type(batch.ids) == "table" and #batch.ids <= 20 then
        return policy.batchTargetLimit
    end
    return policy.targetLimit or 64
end

function BaseLife.normalizeJobPreservationTarget(source)
    if type(source) ~= "table" or (source.method ~= "rack" and source.method ~= "jar") then return nil end
    local station = R() and R().normalize(source.station)
    if not station or not station.objectId then return nil end
    local phases = {
        gather = true, load = true, starting = true, drying = true, ready = true,
        jarring = true, heat_load = true, heating = true, deliver = true, review = true,
    }
    if not phases[source.phase] or not storageType(source.outputType)
        or not storageType(source.recipe) or not storageType(source.produceType)
        or type(source.entries) ~= "table" then return nil end
    local entries, seen = {}, {}
    local limit = source.method == "rack" and 20 or 32
    for index, entry in pairs(source.entries) do
        if type(index) ~= "number" or index % 1 ~= 0 or index < 1 or index > limit
            or type(entry) ~= "table" or not validId(entry.storageId, "storage:")
            or not validId(entry.id, "lf-item:") or seen[entry.id]
            or entry.group ~= integer(entry.group, 0, 1, source.method == "rack" and 1 or 7) then return nil end
        entries[index] = { id = entry.id, storageId = entry.storageId, group = entry.group }
        seen[entry.id] = true
    end
    local count = 0
    for _ in pairs(entries) do count = count + 1 end
    if count == 0 then return nil end
    for index = 1, count do if entries[index] == nil then return nil end end
    local outputs
    if source.outputs ~= nil then
        if type(source.outputs) ~= "table" then return nil end
        outputs, seen = {}, {}
        local outputCount = 0
        local outputLimit = source.method == "rack" and count or 1
        for index, id in pairs(source.outputs) do
            if type(index) ~= "number" or index % 1 ~= 0 or index < 1 or index > outputLimit
                or not validId(id, "lf-item:") or seen[id] then return nil end
            outputs[index], seen[id], outputCount = id, true, outputCount + 1
        end
        for index = 1, outputCount do if outputs[index] == nil then return nil end end
    end
    return {
        method = source.method, phase = source.phase, station = station, entries = entries, outputs = outputs,
        x = station.x, y = station.y, z = station.z, recipe = source.recipe,
        outputType = source.outputType, produceType = source.produceType,
        nextCheck = finite(source.nextCheck, nil), verifiedOven = source.verifiedOven == true or nil,
        ovenOwned = source.ovenOwned == true or nil, craftQueued = source.craftQueued == true or nil,
        disturbed = source.disturbed == true or nil, collectPending = source.collectPending == true or nil,
    }
end

-- After three short pauses, use the ordinary long retry interval until the
-- route clears. This budget travels with the job across claims and reloads.
local DYNAMIC_BLOCK_LIMIT = 4

local function normalizeJob(source)
    if type(source) ~= "table" or not validId(source.id, "job:") then return nil end
    local kind = SC.CampJobs.canonicalType(source.type)
    if not BaseLife.JOB_TYPES[kind] then return nil end
    local policy = SC.CampJobs.definition(kind)
    local restore = policy.restore
    if restore and ((restore.assigned and type(source.assignedId) ~= "string")
        or (restore.recipe and type(source.recipeId) ~= "string")
        or (restore.point and not normalizePoint(source.target))) then return nil end
    local state = JOB_STATES[source.state] and source.state or "pending"
    if state == "reserved" or state == "active" or state == "manual" then
        state = "pending"
    end
    local stages = {}
    for _, recipeId in ipairs(type(source.stages) == "table" and source.stages or {}) do
        if type(recipeId) == "string" and recipeId ~= "" and #recipeId <= 128
            and #stages < 2 then stages[#stages + 1] = recipeId end
    end
    local stageIndex = integer(source.stageIndex, 1, 1, math.max(1, #stages))
    local target = source.target
    local savedTarget
    if restore and restore.target then
        local normalize = SC.CampJobs.resolveMethod(restore.owner or policy.owner, restore.target)
        if not normalize then return nil end
        savedTarget = normalize(target)
        if not savedTarget then return nil end
    else
        savedTarget = stableCopy(target, 3, { count = operations.jobTargetLimit(policy, target) })
    end
    local explicitHaul = source.type ~= kind and type(target) == "table"
        and (type(target.sourceCategory) == "string" or type(target.destinationCategory) == "string")
    local dynamicBlocks = integer(source.dynamicBlocks, 0, 0, DYNAMIC_BLOCK_LIMIT)
    return {
        id = source.id, type = kind, priority = integer(source.priority, 3, 1, 5),
        state = state, target = savedTarget,
        singleItemTransfer = restore and restore.legacyHaul and (source.singleItemTransfer == true or explicitHaul) or nil,
        recipeId = type(source.recipeId) == "string" and cleanText(source.recipeId, "", 128) or nil,
        stages = stages, stageIndex = stageIndex,
        planId = type(source.planId) == "string" and cleanText(source.planId, "", 64) or nil,
        buildKind = type(source.buildKind) == "string"
            and cleanText(source.buildKind, "", 32) or nil,
        fallenName = restore and restore.fallenNames and type(source.fallenName) == "string"
            and source.fallenName ~= "" and cleanText(source.fallenName, "", 128) or nil,
        fallenDisplayName = restore and restore.fallenNames
            and type(source.fallenDisplayName) == "string"
            and source.fallenDisplayName ~= ""
            and cleanText(source.fallenDisplayName, "", 128) or nil,
        face = integer(source.face, 1, 1, 4),
        assignedId = type(source.assignedId) == "string" and source.assignedId or nil,
        reservedBy = nil, leaseUntil = 0, blocker = source.blocker ~= nil
            and cleanText(source.blocker, "blocked", 160) or nil,
        attempts = integer(source.attempts, 0, 0, 1000),
        dynamicBlocks = dynamicBlocks > 0 and dynamicBlocks or nil,
        haulScanChanges = integer(source.haulScanChanges, 0, 0, 3),
        navigationRecovery = stableCopy(source.navigationRecovery, 3, { count = 32 }),
        fullAlertSpoken = source.fullAlertSpoken == true,
        retryAt = math.max(0, finite(source.retryAt, 0)),
        createdAt = math.max(0, finite(source.createdAt, 0)),
        updatedAt = math.max(0, finite(source.updatedAt, 0)),
    }
end

-- The maintenance audit once queued barricades with coordinates and no object
-- identity. Those can never resolve, and six failed tries park them for good, so
-- a saved one takes the identity of the target it was queued for and starts over.
-- With no such target left it can never run, and the caller drops it.
function operations.adoptMaintenanceIdentity(job, targets)
    local target = job.target
    if type(target) ~= "table" or target.maintenanceId == nil then return true end
    for _, row in ipairs(targets) do
        if row.id == target.maintenanceId and row.objectId ~= nil then
            if row.enabled ~= true or row.kind ~= "barricade" then return false end
            if target.objectId ~= nil then return target.objectId == row.objectId end
            target.objectId, target.objectSignature = row.objectId, row.objectSignature
            target.x, target.y, target.z = row.x, row.y, row.z
            target.objectIndex = row.objectIndex
            job.state, job.blocker, job.attempts, job.retryAt = "pending", nil, 0, 0
            return true
        end
    end
    return false
end

function operations.keepRestoredJob(job, base)
    local rule = SC.CampJobs.definition(job.type).restore
    if not rule then return true end
    if rule.maintenanceIdentity and not operations.adoptMaintenanceIdentity(job, base.maintenanceTargets) then return false end
    if rule.omitFromCamp then return false end
    return not rule.trapSite or job.assignedId and operations.trapSiteIn(base.trapSites, job.target)
end

local function normalizeWorkerIds(source)
    local result, seen = {}, {}
    for _, id in ipairs(type(source) == "table" and source or {}) do
        if type(id) == "string" and id ~= "" and #id <= 96 and not seen[id]
            and #result < 2 then
            result[#result + 1], seen[id] = id, true
        end
    end
    return result
end

local function normalizeWorkOrder(source)
    if type(source) ~= "table" or not validId(source.id, "work-order:")
        or source.operation ~= "gather" then return nil end
    local material = BaseLife.GATHER_MATERIALS[source.material] and source.material or nil
    local requested = integer(source.requested, 12, 1, 100)
    local delivered = integer(source.delivered, 0, 0, requested)
    local state = WORK_ORDER_STATES[source.state] and source.state or "paused"
    local workers = normalizeWorkerIds(source.workers)
    local destinationStorageId = validId(source.destinationStorageId, "storage:")
        and source.destinationStorageId or nil
    local destinationZoneId = material == "logs"
        and validId(source.destinationZoneId, "zone:")
        and source.destinationZoneId or nil
    if not material or not validId(source.zoneId, "zone:")
        or (not destinationStorageId and not destinationZoneId)
        or (state == "running" and #workers < 1) then return nil end
    if state == "completed" and delivered ~= requested then return nil end
    return {
        version = BaseLife.WORK_VERSION,
        id = source.id,
        operation = "gather",
        material = material,
        itemType = BaseLife.GATHER_MATERIALS[material],
        zoneId = source.zoneId,
        destinationStorageId = destinationStorageId,
        destinationZoneId = destinationZoneId,
        requested = requested,
        delivered = delivered,
        workers = workers,
        state = state,
        blocker = source.blocker ~= nil and cleanText(source.blocker, "blocked", 160) or nil,
        createdAt = math.max(0, finite(source.createdAt, 0)),
        updatedAt = math.max(0, finite(source.updatedAt, 0)),
        completedAt = source.completedAt ~= nil
            and math.max(0, finite(source.completedAt, 0)) or nil,
    }
end

local function normalizeWorkReceipt(source)
    if type(source) ~= "table" or not validId(source.id, "work-receipt:")
        or not validId(source.orderId, "work-order:")
        or not WORK_RECEIPT_PHASES[source.phase] then return nil end
    local ownerKinds = { world = true, actor = true, destination = true,
        detached = true, retired = true, released = true, unknown = true }
    local snapshot = stableCopy(source.snapshot, 18, { count = 8192 })
    if snapshot == nil then return nil end
    local sourcePoint = source.source and normalizePoint(source.source) or nil
    local actorId = type(source.actorId) == "string"
        and cleanText(source.actorId, "", 96) or nil
    local itemType = type(source.itemType) == "string"
        and cleanText(source.itemType, "", 128) or nil
    local destinationStorageId = validId(source.destinationStorageId, "storage:")
        and source.destinationStorageId or nil
    local destinationZoneId = validId(source.destinationZoneId, "zone:")
        and source.destinationZoneId or nil
    local destinationPoint = destinationZoneId and normalizePoint(source.destinationPoint) or nil
    if not sourcePoint or not actorId or actorId == "" or not itemType or itemType == ""
        or (not destinationStorageId and not (destinationZoneId and destinationPoint)) then
        return nil
    end
    local owner = ownerKinds[source.owner] and source.owner or "unknown"
    local detachedProof = source.detachedProof == true
    if detachedProof and not ((source.phase == "recovery" or source.phase == "quarantined")
        and owner == "detached") then return nil end
    if source.phase == "selected" and owner ~= "world" then return nil end
    if (source.phase == "carried" or source.phase == "depositing")
        and owner ~= "actor" then return nil end
    if source.phase == "delivered"
        and (owner ~= "destination" or source.accounted ~= true) then return nil end
    if source.phase == "released"
        and (owner ~= "released" or source.accounted ~= true) then return nil end
    if source.phase == "cancelled" and source.accounted ~= true then return nil end
    local markerCleanupPending = source.markerCleanupPending == true
    if markerCleanupPending and (source.phase ~= "delivered"
        or owner ~= "destination" or source.accounted ~= true) then return nil end
    return {
        version = BaseLife.WORK_VERSION,
        id = source.id,
        orderId = source.orderId,
        jobId = validId(source.jobId, "job:") and source.jobId or nil,
        token = cleanText(source.token, source.id, 128),
        itemType = itemType,
        nativeId = (type(source.nativeId) == "number" or type(source.nativeId) == "string")
            and source.nativeId or nil,
        actorId = actorId,
        source = sourcePoint,
        destinationStorageId = destinationStorageId,
        destinationZoneId = destinationZoneId,
        destinationPoint = destinationPoint,
        phase = source.phase,
        owner = owner,
        detachedProof = detachedProof,
        accounted = source.accounted == true,
        markerCleanupPending = markerCleanupPending,
        markerCleanupAttempts = integer(source.markerCleanupAttempts, 0, 0, 1000),
        markerCleanupNextRetryAt = 0,
        attempts = integer(source.attempts, 0, 0, 1000),
        -- Wall/monotonic retry deadlines are runtime scheduling state. A
        -- restored receipt is eligible for one bounded reconciliation pulse.
        nextRetryAt = 0,
        blocker = source.blocker ~= nil and cleanText(source.blocker, "recovery", 160) or nil,
        snapshot = snapshot,
        createdAt = math.max(0, finite(source.createdAt, 0)),
        updatedAt = math.max(0, finite(source.updatedAt, 0)),
    }
end

local function normalizeWork(source)
    if source == nil then return emptyWork() end
    if type(source) ~= "table" or tonumber(source.version) ~= BaseLife.WORK_VERSION then
        local result = emptyWork()
        local preserved = type(source) == "table"
            and stableCopy(source, 12, { count = 8192 }) or nil
        if preserved then
            result.quarantine = { reason = "unsupported_work_version", raw = preserved }
        end
        return result
    end
    local result = emptyWork()
    result.nextOrderSerial = integer(source.nextOrderSerial, 1, 1)
    result.nextReceiptSerial = integer(source.nextReceiptSerial, 1, 1)
    result.recoveryCursor = integer(source.recoveryCursor, 1, 1, 999999)
    local maximumOrders = U() and U().config("workOrderRecordLimit")
    for _, row in ipairs(type(source.orders) == "table" and source.orders or {}) do
        local order = normalizeWorkOrder(row)
        if order and #result.orders < maximumOrders then
            result.orders[#result.orders + 1] = order
        end
    end
    local maximumReceipts = U() and U().config("workRecoveryMaxEntries")
    for _, row in ipairs(type(source.receipts) == "table" and source.receipts or {}) do
        local receipt = normalizeWorkReceipt(row)
        if receipt and #result.receipts < maximumReceipts then
            result.receipts[#result.receipts + 1] = receipt
        end
    end
    if type(source.quarantine) == "table" then
        result.quarantine = stableCopy(source.quarantine, 12, { count = 8192 })
    end
    return result
end

function BaseLife.registerProductionOperation(id, schema)
    if type(id) ~= "string" or not string.match(id, "^[%w_]+$") or #id > 48 then
        return false, "invalid_production_operation_id"
    end
    if type(schema) ~= "table" or type(schema.unit) ~= "string"
        or tonumber(schema.maxRequested) == nil or tonumber(schema.defaultRequested) == nil then
        return false, "invalid_production_schema"
    end
    if schema.zoneKinds ~= nil then
        if type(schema.zoneKinds) ~= "table" then return false, "invalid_production_zone_kinds" end
        for kind in pairs(schema.zoneKinds) do
            if not BaseLife.ZONE_TYPES[kind] then return false, "invalid_production_zone_kinds" end
        end
    end
    for _, spec in pairs(type(schema.settings) == "table" and schema.settings or {}) do
        if type(spec) ~= "table" or (spec.kind ~= "boolean" and spec.kind ~= "enum")
            or (spec.kind == "enum" and (type(spec.values) ~= "table"
                or spec.values[spec.default] ~= true)) then
            return false, "invalid_production_setting"
        end
    end
    BaseLife.PRODUCTION_OPERATIONS[id] = schema
    return true
end

local function normalizeProductionSettings(schema, source)
    local settings = {}
    source = type(source) == "table" and source or {}
    for key, spec in pairs(type(schema.settings) == "table" and schema.settings or {}) do
        local value = source[key]
        if spec.kind == "boolean" then
            if type(value) == "boolean" then settings[key] = value
            else settings[key] = spec.default == true end
        elseif spec.kind == "enum" then
            settings[key] = (type(value) == "string" and spec.values[value] == true)
                and value or spec.default
        end
    end
    return settings
end

-- Returns nil plus "unknown_operation" for rows whose operation has no schema.
-- Callers preserve those rows verbatim instead of discarding player work.
local function normalizeProductionOrder(source)
    if type(source) ~= "table" or not validId(source.id, "production-order:") then
        return nil, "invalid"
    end
    local schema = type(source.operation) == "string"
        and BaseLife.PRODUCTION_OPERATIONS[source.operation] or nil
    if not schema then return nil, "unknown_operation" end
    local maximum = integer(schema.maxRequested, 1, 1, 999)
    local requested = integer(source.requested, integer(schema.defaultRequested, 1, 1, maximum),
        1, maximum)
    local completed = integer(source.completed, 0, 0, requested)
    local state = WORK_ORDER_STATES[source.state] and source.state or "paused"
    local workers = normalizeWorkerIds(source.workers)
    if state == "running" and #workers < 1 then return nil, "invalid" end
    if state == "completed" and completed ~= requested then return nil, "invalid" end
    local zoneId = validId(source.zoneId, "zone:") and source.zoneId or nil
    if schema.zoneKinds ~= nil and zoneId == nil then return nil, "invalid" end
    local sourceStorageId = validId(source.sourceStorageId, "storage:")
        and source.sourceStorageId or nil
    local sourceZoneId = source.operation == "saw_planks"
        and validId(source.sourceZoneId, "zone:")
        and source.sourceZoneId or nil
    local destinationStorageId = validId(source.destinationStorageId, "storage:")
        and source.destinationStorageId or nil
    local destinationZoneId = source.operation == "fell_trees"
        and validId(source.destinationZoneId, "zone:")
        and source.destinationZoneId or nil
    if schema.source == true and sourceStorageId == nil and sourceZoneId == nil then
        return nil, "invalid"
    end
    if schema.destination == true and destinationStorageId == nil then return nil, "invalid" end
    local graves = {}
    for _, point in ipairs(type(source.graves) == "table" and source.graves or {}) do
        local normalized = type(point) == "table" and normalizePoint(point) or nil
        if normalized and #graves < 8 then graves[#graves + 1] = normalized end
    end
    return {
        version = BaseLife.PRODUCTION_VERSION,
        id = source.id,
        operation = source.operation,
        zoneId = zoneId,
        sourceStorageId = sourceStorageId,
        sourceZoneId = sourceZoneId,
        destinationStorageId = destinationStorageId,
        destinationZoneId = destinationZoneId,
        requested = requested,
        completed = completed,
        workers = workers,
        state = state,
        blocker = source.blocker ~= nil and cleanText(source.blocker, "blocked", 160) or nil,
        settings = normalizeProductionSettings(schema, source.settings),
        graves = graves,
        linkedGatherOrderId = validId(source.linkedGatherOrderId, "work-order:")
            and source.linkedGatherOrderId or nil,
        pendingHaul = integer(source.pendingHaul, 0, 0, 999999),
        createdAt = math.max(0, finite(source.createdAt, 0)),
        updatedAt = math.max(0, finite(source.updatedAt, 0)),
        completedAt = source.completedAt ~= nil
            and math.max(0, finite(source.completedAt, 0)) or nil,
    }
end

local function normalizeProduction(source)
    if source == nil then return emptyProduction() end
    if type(source) ~= "table" or tonumber(source.version) ~= BaseLife.PRODUCTION_VERSION then
        local result = emptyProduction()
        local preserved = type(source) == "table"
            and stableCopy(source, 12, { count = 8192 }) or nil
        if preserved then
            result.quarantine = { reason = "unsupported_production_version", raw = preserved }
        end
        return result
    end
    local result = emptyProduction()
    result.nextOrderSerial = integer(source.nextOrderSerial, 1, 1)
    local limit = U() and U().config("productionOrderRecordLimit")
    local unknown = {}
    local rows = {}
    for _, row in ipairs(type(source.orders) == "table" and source.orders or {}) do
        rows[#rows + 1] = row
    end
    -- A row quarantined by an older build returns to service once its
    -- operation is known again; otherwise it stays preserved verbatim.
    local quarantined = type(source.quarantine) == "table"
        and type(source.quarantine.orders) == "table" and source.quarantine.orders or {}
    for _, row in ipairs(quarantined) do rows[#rows + 1] = row end
    local seen = {}
    for _, row in ipairs(rows) do
        local order, reason = normalizeProductionOrder(row)
        if order and not seen[order.id] and #result.orders < limit then
            result.orders[#result.orders + 1] = order
            seen[order.id] = true
        elseif order == nil and reason == "unknown_operation" and #unknown < limit then
            local raw = stableCopy(row, 8, { count = 1024 })
            if raw then unknown[#unknown + 1] = raw end
        end
    end
    local counters = type(source.counters) == "table" and source.counters or {}
    for _, key in ipairs(BaseLife.PRODUCTION_COUNTERS) do
        result.counters[key] = integer(counters[key], 0, 0, 999999)
    end
    if type(source.quarantine) == "table" then
        local preserved = stableCopy(source.quarantine, 12, { count = 8192 })
        if type(preserved) == "table" then
            preserved.orders = nil
            -- Kahlua does not reliably publish next(); probe with pairs.
            for _ in pairs(preserved) do result.quarantine = preserved break end
        end
    end
    if #unknown > 0 then
        result.quarantine = result.quarantine or {}
        result.quarantine.orders = unknown
    end
    return result
end

local FARM_RECEIPT_PHASES = {
    selected = true,
    borrowed = true, carried = true, depositing = true, recovery = true,
    returned = true, delivered = true, consumed = true, quarantined = true,
}

local function normalizeMilkReceipt(source)
    local cowId=type(source)=="table" and finite(source.cowId,-1) or -1
    local day=type(source)=="table" and finite(source.day,-1) or -1
    if type(source)~="table" or source.version~=1
        or (source.fluid~="CowMilk" and source.fluid~="SheepMilk")
        or source.species~=nil and source.species~=(source.fluid=="SheepMilk" and "sheep" or "cattle")
        or cowId<0 or cowId>2147483647 or cowId%1~=0 or day<0 or day%1~=0
        or type(source.zoneId)~="string" or #source.zoneId>96 then return nil end
    if source.pour~=nil and (type(source.pour)~="table"
        or not validId(source.pour.storageId,"storage:") or finite(source.pour.source,-1)<0
        or finite(source.pour.target,-1)<0) then return nil end
    -- cowId remains the legacy stable animal-ID field for both species.
    return {version=1,fluid=source.fluid,species=source.fluid=="SheepMilk" and "sheep" or "cattle",
        cowId=integer(source.cowId,0,0,2147483647),
        zoneId=source.zoneId,day=integer(source.day,0,0,999999),
        before=math.max(0,finite(source.before,0)),after=math.max(0,finite(source.after,0)),
        litres=math.max(0,finite(source.litres,0)),lost=math.max(0,finite(source.lost,0)),
        uncertain=source.uncertain==true,urgent=source.urgent==true,staged=source.staged==true,
        destinationStorageId=validId(source.destinationStorageId,"storage:") and source.destinationStorageId or nil,
        dropX=source.dropX~=nil and integer(source.dropX,0,0,1000000) or nil,
        dropY=source.dropY~=nil and integer(source.dropY,0,0,1000000) or nil,
        dropZ=source.dropZ~=nil and integer(source.dropZ,0,-32,32) or nil,
        poured=math.max(0,finite(source.poured,0)),
        pour=type(source.pour)=="table" and validId(source.pour.storageId,"storage:")
            and finite(source.pour.source,-1)>=0 and finite(source.pour.target,-1)>=0
            and {storageId=source.pour.storageId,source=source.pour.source,target=source.pour.target} or nil}
end

local function normalizeWoolReceipt(source)
    if type(source)~="table" or source.version~=1 then return nil end
    local id=finite(source.animalId,-1)
    local x,y,z=finite(source.x,-1),finite(source.y,-1),finite(source.z,-99)
    local before,after=finite(source.before,-1),finite(source.after,-1)
    if id<0 or id%1~=0 or id>2147483647 or x<0 or y<0 or z< -32 or z>32
        or x>1000000 or y>1000000 or x%1~=0 or y%1~=0 or z%1~=0
        or before<1 or after<0 or math.abs(before-after-1)>.005 then return nil end
    return {version=1,animalId=id,x=x,y=y,z=z,
        destinationStorageId=validId(source.destinationStorageId,"storage:") and source.destinationStorageId or nil,
        before=before,after=after}
end

local function normalizeFarmReceipt(source)
    if type(source) ~= "table" or not validId(source.id, "farm-receipt:")
        or not validId(source.jobId, "job:") or type(source.actorId) ~= "string"
        or source.actorId == "" or type(source.itemType) ~= "string"
        or source.itemType == "" or not FARM_RECEIPT_PHASES[source.phase] then
        return nil
    end
    local kind = source.kind == "output" and "output" or "borrowed"
    local milk=normalizeMilkReceipt(source.milk)
    local milkInvalid=source.milkInvalid==true or source.milk~=nil and milk==nil
    local wool=normalizeWoolReceipt(source.wool)
    local woolInvalid=source.woolInvalid==true or source.wool~=nil
        and (wool==nil or source.itemType~="Base.WoolRaw" or kind~="output"
            or source.nativeId==nil or source.milk~=nil)
    return {
        id = source.id,
        jobId = source.jobId,
        actorId = source.actorId,
        kind = kind,
        itemType = cleanText(source.itemType, "", 128),
        nativeId = source.nativeId ~= nil and cleanText(source.nativeId, "", 96) or nil,
        sourceStorageId = validId(source.sourceStorageId, "storage:")
            and source.sourceStorageId or nil,
        destinationCategory = BaseLife.STORAGE_CATEGORIES[source.destinationCategory]
            and source.destinationCategory or nil,
        phase = (milkInvalid or woolInvalid) and "quarantined" or source.phase,
        blocker = source.blocker ~= nil and cleanText(source.blocker, "blocked", 160) or nil,
        createdAt = math.max(0, finite(source.createdAt, 0)),
        updatedAt = math.max(0, finite(source.updatedAt, 0)),
        milk = milk,
        milkInvalid = milkInvalid or nil,
        wool = wool,
        woolInvalid = woolInvalid or nil,
    }
end

local function normalizeFarm(source)
    if source == nil then return emptyFarm() end
    if type(source) ~= "table" or tonumber(source.version) ~= BaseLife.FARM_VERSION then
        return emptyFarm()
    end
    local result = emptyFarm()
    if type(source.animals) == "table" then
        -- Preserve future animal documents exactly and refuse their activation.
        local copied, reason = stableCopy(source.animals, 8, { count = 32768 })
        if not copied then error("animal document cannot be preserved: " .. tostring(reason)) end
        result.animals = copied
    end
    result.nextReceiptSerial = integer(source.nextReceiptSerial, 1, 1)
    result.recoveryCursor = integer(source.recoveryCursor, 1, 1, 999999)
    local limit = U() and U().config("farmReceiptLimit")
    local seen = {}
    for _, row in ipairs(type(source.receipts) == "table" and source.receipts or {}) do
        local receipt = normalizeFarmReceipt(row)
        if receipt and not seen[receipt.id] and #result.receipts < limit then
            result.receipts[#result.receipts + 1] = receipt
            seen[receipt.id] = true
        end
    end
    return result
end

-- Optional, bounded flavour memory. It is part of the existing camp save,
-- never a work revision or a reason to rebuild menus.
function BaseLife.normalizeVoiceDay(source)
    if type(source) ~= "table" or type(source.day) ~= "number"
        or source.day ~= source.day or source.day < 0 or source.day > 10000000
        or source.day ~= math.floor(source.day) then return nil end
    local result = { day = source.day, hauls = integer(source.hauls, 0, 0, 999999), groups = {} }
    local allowed = "|law|medic|patient|military|fire|hazmat|food|farm|office|student|sports|jockey|"
        .. "wedding|inmate|clergy|home|worker|party|santa|reporter|traveler|raider|survivor|"
    local count, inspected = 0, 0
    for group, day in pairs(type(source.groups) == "table" and source.groups or {}) do
        if count >= 24 or inspected >= 48 then break end
        inspected = inspected + 1
        if type(group) == "string" and #group <= 24 and string.find(allowed, "|"..group.."|", 1, true)
            and day == source.day then result.groups[group] = day count = count + 1 end
    end
    return result
end

local function normalizeChefHeater(source)
    if type(source) ~= "table" or (source.kind ~= "campfire" and source.kind ~= "bbq") then return nil end
    local reference = R() and R().normalize(source)
    if not reference or not reference.objectId then return nil end
    reference.kind = source.kind
    return reference
end

local function normalizeChefHeat(source)
    if type(source) ~= "table" then return nil end
    local reference = normalizeChefHeater(source)
    if not reference then return nil end
    reference.jobId = validId(source.jobId, "job:") and source.jobId or nil
    reference.deadline = finite(source.deadline, nil)
    reference.retired = source.retired == true
    return reference
end

BaseLife.OWNED_OVEN_LIMIT = 16

function operations.normalizeOwnedOvens(source)
    local result, seen = {}, {}
    for _, row in ipairs(type(source) == "table" and source or {}) do
        if type(row) == "table" and validId(row.jobId, "job:")
            and (row.kind == "cook" or row.kind == "preserve") then
            local station = R() and R().normalize(row.station)
            if station and station.objectId and not seen[station.objectId] then
                seen[station.objectId] = true
                result[#result + 1] = {
                    jobId = row.jobId, kind = row.kind, station = station,
                    switchedOnAt = math.max(0, finite(row.switchedOnAt, 0)),
                    orphanSince = finite(row.orphanSince, nil),
                }
                if #result >= BaseLife.OWNED_OVEN_LIMIT then break end
            end
        end
    end
    return result
end

local function normalizeFishingNet(source)
    if type(source) ~= "table" or type(source.id) ~= "string" or #source.id < 1 or #source.id > 96
        or not validId(source.zoneId, "zone:") then return nil end
    local net, bank = normalizePoint(source), normalizePoint({ x = source.bx, y = source.by, z = 0 })
    if not net or not bank or net.z ~= 0 then return nil end
    local dx, dy = net.x - bank.x, net.y - bank.y
    if dx * dx + dy * dy == 0 or dx * dx + dy * dy > 4 then return nil end
    if source.returner ~= nil and (type(source.returner) ~= "string"
        or #source.returner < 1 or #source.returner > 96) then return nil end
    return { id = source.id, zoneId = source.zoneId, x = net.x, y = net.y, z = 0,
        bx = bank.x, by = bank.y, returner = source.returner, retiring = source.retiring == true }
end

local function normalizeBase(source)
    if type(source) ~= "table" or not validId(source.id, "base:") then return nil end
    local core = normalizePoint(source.core)
    if not core then return nil end
    local settings = type(source.settings) == "table" and source.settings or {}
    local stockTargets = {}
    for category, fallback in pairs(defaultStockTargets) do
        stockTargets[category] = integer(type(settings.stockTargets) == "table"
            and settings.stockTargets[category] or fallback, fallback, 0, 99)
    end
    local result = {
        id = source.id, name = cleanText(source.name, "Main Camp", 48), core = core,
        zones = {}, storages = {}, maintenanceTargets = {}, jobs = {}, completed = {},
        autoFloorDisabled = {},
        cookSpot = normalizePoint(source.cookSpot), chefBuiltHeat = normalizeChefHeater(source.chefBuiltHeat),
        chefOwnedHeat = normalizeChefHeat(source.chefOwnedHeat),
        chefOwnedOvens = operations.normalizeOwnedOvens(source.chefOwnedOvens),
        preserveRacks = {},
        work = emptyWork(), production = emptyProduction(), farm = emptyFarm(), trapSites = {}, fishingNets = {},
        settings = {
            defense = DEFENSE_POLICIES[settings.defense] and settings.defense or "rotation",
            workload = WORKLOAD_POLICIES[settings.workload] and settings.workload or "balanced",
            workOutsideAtNight = settings.workOutsideAtNight == true,
            routines = settings.routines ~= false,
            autoMaintenance = settings.autoMaintenance ~= false,
            unloadCarInventory = settings.unloadCarInventory == true,
            blueprints = settings.blueprints ~= false,
            stockTargets = stockTargets,
        },
        createdAt = math.max(0, finite(source.createdAt, 0)),
    }
    local disabledCount = 0
    for floor, disabled in pairs(type(source.autoFloorDisabled) == "table"
        and source.autoFloorDisabled or {}) do
        if type(floor) == "string" and string.match(floor, "^%-?%d+$")
            and tonumber(floor) >= -2 and tonumber(floor) <= 15
            and disabled == true and disabledCount < 24 then
            result.autoFloorDisabled[floor] = true
            disabledCount = disabledCount + 1
        end
    end
    local maximumZones = U() and U().config("baseMaxZones")
    for _, row in ipairs(type(source.zones) == "table" and source.zones or {}) do
        local zone = normalizeZone(row)
        if zone and #result.zones < maximumZones then result.zones[#result.zones + 1] = zone end
    end
    -- Preserve hand-drawn areas, but grow untouched 13x13 and 15x15 defaults
    -- to the current camp footprint when an existing camp is restored.
    local desiredRadius = integer(U().config("baseDefaultAreaRadius"), nil, 2, 32)
    if desiredRadius > LEGACY_DEFAULT_AREA_RADIUS then
        for _, zone in ipairs(result.zones) do
            local oldRadius = core.x - zone.x1
            if zone.kind == "area" and zone.name == "Camp area" and zone.z == core.z
                and (oldRadius == LEGACY_DEFAULT_AREA_RADIUS
                    or oldRadius == PREVIOUS_DEFAULT_AREA_RADIUS)
                and desiredRadius > oldRadius
                and zone.y1 == core.y - oldRadius
                and zone.x2 == core.x + oldRadius
                and zone.y2 == core.y + oldRadius then
                zone.x1, zone.y1 = core.x - desiredRadius, core.y - desiredRadius
                zone.x2, zone.y2 = core.x + desiredRadius, core.y + desiredRadius
                break
            end
        end
    end
    local maximumStorages = U() and U().config("baseMaxStorages")
    for _, row in ipairs(type(source.storages) == "table" and source.storages or {}) do
        local storage = normalizeStorage(row)
        if storage and #result.storages < maximumStorages then
            result.storages[#result.storages + 1] = storage
        end
    end
    local maximumTargets = U() and U().config("baseMaxMaintenanceTargets")
    for _, row in ipairs(type(source.maintenanceTargets) == "table"
        and source.maintenanceTargets or {}) do
        local target = normalizeTarget(row)
        if target and #result.maintenanceTargets < maximumTargets then
            result.maintenanceTargets[#result.maintenanceTargets + 1] = target
        end
    end
    for _, candidate in ipairs(type(source.fishingNets) == "table" and source.fishingNets or {}) do
        local net = normalizeFishingNet(candidate)
        if net then result.fishingNets[#result.fishingNets + 1] = net end
        if #result.fishingNets >= 2 then break end
    end
    for _, candidate in ipairs(type(source.trapSites) == "table" and source.trapSites or {}) do
        local site = operations.trapSite(candidate)
        if site and not operations.trapSiteIn(result.trapSites, site) then
            result.trapSites[#result.trapSites + 1] = site
            if #result.trapSites == 4 then break end
        end
    end
    result.trapLine = operations.trapLine(source.trapLine)
    local rackIds = {}
    for _, candidate in ipairs(type(source.preserveRacks) == "table" and source.preserveRacks or {}) do
        local rack = R() and R().normalize(candidate)
        if rack and rack.objectId and not rackIds[rack.objectId] then
            rackIds[rack.objectId] = true
            result.preserveRacks[#result.preserveRacks + 1] = rack
            if #result.preserveRacks >= maximumTargets then break end
        end
    end
    local maximumJobs = U() and U().config("baseMaxJobs")
    for _, row in ipairs(type(source.jobs) == "table" and source.jobs or {}) do
        local job = normalizeJob(row)
        if job and job.state ~= "completed" and job.state ~= "cancelled"
            and #result.jobs < maximumJobs
            and operations.keepRestoredJob(job, result) then
            result.jobs[#result.jobs + 1] = job
        end
    end
    for _, row in ipairs(type(source.completed) == "table" and source.completed or {}) do
        if type(row) == "table" and #result.completed < 24 then
            result.completed[#result.completed + 1] = stableCopy(row, 2, { count = 32 })
        end
    end
    result.work = normalizeWork(source.work)
    result.production = normalizeProduction(source.production)
    result.farm = normalizeFarm(source.farm)
    result.voiceDay = BaseLife.normalizeVoiceDay(source.voiceDay)
    return result
end

local function normalize(source)
    local result = emptyDocument()
    if type(source) ~= "table" or tonumber(source.version) ~= BaseLife.VERSION then return result end
    result.nextBaseSerial = integer(source.nextBaseSerial, 1, 1)
    result.nextZoneSerial = integer(source.nextZoneSerial, 1, 1, 999999)
    result.nextStorageSerial = integer(source.nextStorageSerial, 1, 1, 999999)
    result.nextTargetSerial = integer(source.nextTargetSerial, 1, 1, 999999)
    result.nextObjectSerial = integer(source.nextObjectSerial, 1, 1, 999999)
    result.nextJobSerial = integer(source.nextJobSerial, 1, 1)
    for id, candidate in pairs(type(source.bases) == "table" and source.bases or {}) do
        local base = normalizeBase(candidate)
        if base and id == base.id then result.bases[id] = base end
    end
    -- Older version-1 documents predate object identities. Preserve them as
    -- explicitly unavailable legacy bindings, while ensuring any newer identity
    -- already present cannot collide with the next generated serial.
    local references = R()
    for _, base in pairs(result.bases) do
        for _, rows in ipairs({ base.storages, base.maintenanceTargets }) do
            for _, row in ipairs(rows) do
                local serial = references and references.serial(row.objectId)
                if serial then result.nextObjectSerial = math.max(
                    result.nextObjectSerial, serial + 1) end
            end
        end
    end
    result.activeBaseId = validId(source.activeBaseId, "base:")
        and result.bases[source.activeBaseId] and source.activeBaseId or nil
    for id, candidate in pairs(type(source.residents) == "table" and source.residents or {}) do
        if type(id) == "string" and type(candidate) == "table"
            and result.bases[candidate.baseId] then
            result.residents[id] = {
                baseId = candidate.baseId,
                role = BaseLife.ROLES[candidate.role] and candidate.role or "generalist",
                duty = candidate.duty == true,
            }
        end
    end
    for id, value in pairs(type(source.restrictions) == "table" and source.restrictions or {}) do
        if type(id) == "string" and BaseLife.RESTRICTIONS[value] then
            result.restrictions[id] = value
            local owner = type(source.restrictionOwners) == "table" and source.restrictionOwners[id]
            if type(owner) == "string" and #owner <= 96 then result.restrictionOwners[id] = owner end
        end
    end
    for _, row in ipairs(type(source.history) == "table" and source.history or {}) do
        if type(row) == "table" and #result.history < (U().config("baseHistoryLimit")) then
            result.history[#result.history + 1] = stableCopy(row, 3, { count = 64 })
        end
    end
    return result
end

local function ensure()
    if type(document) ~= "table" then document = emptyDocument() end
    return document
end

local function nextId(field, prefix)
    local state = ensure()
    local serial = integer(state[field], 1, 1)
    state[field] = serial + 1
    return prefix .. tostring(serial)
end

local function objectReferenceContext(createIdentity)
    return {
        utility = U(),
        createIdentity = createIdentity == true,
        allocateId = createIdentity == true and function(point, occupied)
            -- The resolver scopes identity to a square. Include that square in
            -- new IDs so a restarted serial cannot alias another tile's mark.
            local prefix = string.format("object:%d:%d:%d:", point.x, point.y, point.z)
            local id
            repeat id = nextId("nextObjectSerial", prefix) until not occupied[id]
            return id
        end or nil,
    }
end

local function activeBase()
    local state = ensure()
    return state.activeBaseId and state.bases[state.activeBaseId] or nil
end

local function zoneContains(zone, point)
    return type(zone) == "table" and type(point) == "table" and zone.z == point.z
        and point.x >= zone.x1 and point.x <= zone.x2
        and point.y >= zone.y1 and point.y <= zone.y2
end

local function mapBuildingAt(point)
    if type(getWorld) ~= "function" or point == nil then return nil end
    local utility = U()
    if utility == nil then return nil end
    local world = getWorld()
    local grid, ready = utility.call(world, "getMetaGrid")
    if not ready or grid == nil then return nil end
    local building, found = utility.call(grid, "getBuildingAt",
        point.x, point.y, point.z)
    return found and building or nil
end

local function sameMapBuilding(first, second)
    local a, b = mapBuildingAt(first), mapBuildingAt(second)
    if a == nil or b == nil then return false end
    if a == b then return true end
    local utility = U()
    for _, method in ipairs({ "getX", "getY", "getX2", "getY2" }) do
        local left, leftOk = utility.call(a, method)
        local right, rightOk = utility.call(b, method)
        if not leftOk or not rightOk or left ~= right then return false end
    end
    return true
end

local function hasFloor(square, z)
    if square == nil then return false end
    if SC.Topology and SC.Topology.squareHasStairs(square) then return true end
    local solid, checked = U().call(square, "TreatAsSolidFloor")
    if checked then return solid == true end
    local floorObject, found = U().call(square, "getFloor")
    if found then return floorObject ~= nil or z <= 0 end
    return z <= 0
end

local stairDirections = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }

-- Match the native wooden-stair layout: a lower exit, three stair squares,
-- then a free upper landing one tile beyond the top stair. Floors -2..15 are
-- the ones a camp records (see autoFloorDisabled), so basement stairs count.
local function stairConnection(exitX, exitY, lowerZ, dx, dy)
    if lowerZ < -2 or lowerZ >= 15 or SC.Topology == nil then return nil end
    local exit = U().gridSquare(exitX, exitY, lowerZ)
    local landingX, landingY = exitX + dx * 4, exitY + dy * 4
    local landing = U().gridSquare(landingX, landingY, lowerZ + 1)
    if not exit or not landing or not U().isSquareFree(exit)
        or not U().isSquareFree(landing) or not hasFloor(landing, lowerZ + 1) then
        return nil
    end
    for step = 1, 3 do
        local stair = U().gridSquare(exitX + dx * step,
            exitY + dy * step, lowerZ)
        if not stair or not SC.Topology.squareHasStairs(stair) then return nil end
    end
    return {
        lowerZ = lowerZ,
        exit = { x = exitX, y = exitY, z = lowerZ },
        landing = { x = landingX, y = landingY, z = lowerZ + 1 },
    }
end

-- Context-menu access for a manually drawn area when a floor has no verified
-- staircase. The automatic stair survey handles connected floors separately.
function BaseLife.mayExtendAreaToFloor(value)
    local point, base = position(value), activeBase()
    if point == nil or base == nil then return false end
    for _, area in ipairs(base.zones) do
        if area.kind == "area" and area.z ~= point.z
            and point.x >= area.x1 and point.x <= area.x2
            and point.y >= area.y1 and point.y <= area.y2
            and sameMapBuilding(point,
                { x = point.x, y = point.y, z = area.z }) then
            return true
        end
    end
    return false
end

-- Native stairs own the geometry. Explicit reach work may cross floors while
-- both endpoints stay within the bounded work band around designated areas.
-- Native lease maintenance checks every newly occupied square along the route.
function BaseLife.allowsFloorTransit(source, destination, intent, ladder)
    local first, last = position(source), position(destination)
    if first == nil or last == nil or first.z == last.z then return false end
    local firstInside, lastInside = BaseLife.isInside(first) == true,
        BaseLife.isInside(last) == true
    if not (firstInside and lastInside) then
        if type(intent) ~= "table" or intent.workReach ~= true
            or not BaseLife.admitsWork(first, intent)
            or not BaseLife.admitsWork(last, intent) then return false end
    end
    if ladder and firstInside and lastInside
        and ((U().sameSquare(source, ladder.bottom) and U().sameSquare(destination, ladder.top))
            or (U().sameSquare(source, ladder.top) and U().sameSquare(destination, ladder.bottom))) then
        return true
    end
    if sameMapBuilding(first, last) then return true end
    -- Player-built stairs can lack a metagrid building identity. A verified
    -- stair connection still admits native movement, whose occupied squares
    -- are checked against the camp boundary throughout the route.
    local base = activeBase()
    for floor = math.min(first.z, last.z), math.max(first.z, last.z) - 1 do
        local linked = autoFloorLinks[tostring(floor)] == true
        if not linked then
            for _, zone in ipairs(base.zones) do
                if zone.kind == "area" and zone.autoStair == true
                    and math.min(zone.z, zone.autoStairFromZ or zone.z) == floor
                    and math.max(zone.z, zone.autoStairFromZ or zone.z) == floor + 1 then
                    linked = true
                    break
                end
            end
        end
        if not linked then return false end
    end
    return true
end

-- Prove rectangle containment against the union of all camp-area rectangles.
-- The sweep checks only Y bands where area membership can change, then merges
-- clipped integer X intervals. Runtime is bounded by baseMaxZones rather than by
-- the physical size of a player-drawn camp.
function BaseLife.zoneInsideAreaUnion(zone, areaZones)
    if type(zone) ~= "table" then return false end
    local x1, x2 = tonumber(zone.x1), tonumber(zone.x2)
    local y1, y2, z = tonumber(zone.y1), tonumber(zone.y2), tonumber(zone.z)
    if not x1 or not x2 or not y1 or not y2 or not z then return false end
    x1, x2 = math.min(x1, x2), math.max(x1, x2)
    y1, y2 = math.min(y1, y2), math.max(y1, y2)
    local source = areaZones
    if type(source) ~= "table" then
        local base = activeBase()
        source = base and base.zones or {}
    end
    local areas, cuts, cutSeen = {}, { y1, y2 + 1 }, {
        [tostring(y1)] = true, [tostring(y2 + 1)] = true,
    }
    for _, area in ipairs(source) do
        if type(area) == "table" and area.kind == "area" and tonumber(area.z) == z
            and tonumber(area.x1) and tonumber(area.x2)
            and tonumber(area.y1) and tonumber(area.y2) then
            local ax1, ax2 = math.min(area.x1, area.x2), math.max(area.x1, area.x2)
            local ay1, ay2 = math.min(area.y1, area.y2), math.max(area.y1, area.y2)
            if ax2 >= x1 and ax1 <= x2 and ay2 >= y1 and ay1 <= y2 then
                local clipped = {
                    x1 = math.max(x1, ax1), x2 = math.min(x2, ax2),
                    y1 = math.max(y1, ay1), y2 = math.min(y2, ay2),
                }
                areas[#areas + 1] = clipped
                for _, cut in ipairs({ clipped.y1, clipped.y2 + 1 }) do
                    local key = tostring(cut)
                    if not cutSeen[key] then
                        cuts[#cuts + 1], cutSeen[key] = cut, true
                    end
                end
            end
        end
    end
    if #areas == 0 then return false end
    table.sort(cuts)
    for index = 1, #cuts - 1 do
        local sampleY = cuts[index]
        if sampleY <= y2 then
            local intervals = {}
            for _, area in ipairs(areas) do
                if sampleY >= area.y1 and sampleY <= area.y2 then
                    intervals[#intervals + 1] = { area.x1, area.x2 }
                end
            end
            table.sort(intervals, function(a, b)
                if a[1] ~= b[1] then return a[1] < b[1] end
                return a[2] < b[2]
            end)
            local covered = x1 - 1
            for _, interval in ipairs(intervals) do
                if interval[1] > covered + 1 then break end
                covered = math.max(covered, interval[2])
                if covered >= x2 then break end
            end
            if covered < x2 then return false end
        end
    end
    return true
end

-- Parking may extend onto a driveway, but every marked tile must remain in
-- the bounded ground-floor band around an actual camp area. The same check is
-- used by drawing, restore and expedition dispatch.
function BaseLife.parkingZoneValid(zone, areaZones)
    if type(zone) ~= "table" or tonumber(zone.z) ~= 0 then
        return false, "parking_ground_floor_only"
    end
    local x1, x2, y1, y2 = tonumber(zone.x1), tonumber(zone.x2),
        tonumber(zone.y1), tonumber(zone.y2)
    if not (x1 and x2 and y1 and y2) then return false, "invalid_parking_area" end
    if x1 ~= math.floor(x1) or x2 ~= math.floor(x2)
        or y1 ~= math.floor(y1) or y2 ~= math.floor(y2) then
        return false, "invalid_parking_area"
    end
    local tiles = (math.abs(x2 - x1) + 1) * (math.abs(y2 - y1) + 1)
    if tiles > 256 then return false, "parking_zone_too_large" end
    if type(areaZones) ~= "table" then
        local base = activeBase()
        areaZones = base and base.zones or {}
    end
    local grown = {}
    for _, area in ipairs(areaZones) do
        if area.kind == "area" and tonumber(area.z) == 0 then
            grown[#grown + 1] = {
                kind = "area", z = 0,
                x1 = area.x1 - 20, x2 = area.x2 + 20,
                y1 = area.y1 - 20, y2 = area.y2 + 20,
            }
        end
    end
    if not BaseLife.zoneInsideAreaUnion(zone, grown) then
        return false, "parking_zone_out_of_reach"
    end
    return true
end

function BaseLife.parkingCornerRelevant(value)
    local point = position(value)
    if point == nil or point.z ~= 0 then return false end
    return BaseLife.parkingZoneValid({
        x1 = point.x, x2 = point.x, y1 = point.y, y2 = point.y, z = 0,
    }) == true
end

-- Reach zones may extend a bounded distance beyond the camp boundary. The
-- reach band is every camp-area rectangle grown by productionLumberReach
-- tiles on the same floor. Only a job tied to such a zone may path across it.
local function workReach()
    local value = U().config("productionLumberReach")
    return math.max(0, math.min(64, math.floor(value)))
end

local function reachAreas(areaZones)
    local reach, result = workReach(), {}
    for _, area in ipairs(areaZones or {}) do
        if type(area) == "table" and area.kind == "area" and tonumber(area.x1)
            and tonumber(area.x2) and tonumber(area.y1) and tonumber(area.y2)
            and tonumber(area.z) then
            result[#result + 1] = {
                kind = "area", z = area.z,
                x1 = math.min(area.x1, area.x2) - reach, x2 = math.max(area.x1, area.x2) + reach,
                y1 = math.min(area.y1, area.y2) - reach, y2 = math.max(area.y1, area.y2) + reach,
            }
        end
    end
    return result
end

function BaseLife.lumberZoneReachable(zone, areaZones)
    if type(areaZones) ~= "table" then
        local base = activeBase()
        areaZones = base and base.zones or {}
    end
    return BaseLife.zoneInsideAreaUnion(zone, reachAreas(areaZones))
end

function BaseLife.workZoneReachable(zone, areaZones)
    return BaseLife.lumberZoneReachable(zone, areaZones)
end

-- Allocation-free: navigation asks this for every admitted search node.
function BaseLife.withinWorkReach(value)
    local point, base = position(value), activeBase()
    if not point or not base then return false end
    local reach = workReach()
    for _, area in ipairs(base.zones) do
        if area.kind == "area" and area.z == point.z
            and point.x >= area.x1 - reach and point.x <= area.x2 + reach
            and point.y >= area.y1 - reach and point.y <= area.y2 + reach then
            return true
        end
    end
    return false
end

function BaseLife.trapSites()
    local base, sites = activeBase(), {}
    for _, site in ipairs(base and base.trapSites or {}) do
        sites[#sites + 1] = operations.trapSite(site)
    end
    return sites
end

function BaseLife.isTrapSite(value)
    local base = activeBase()
    return base ~= nil and operations.trapSiteIn(base.trapSites, position(value))
end

function BaseLife.setTrapSites(rows)
    local base = activeBase()
    if not base then return false, "base_missing" end
    if type(rows) ~= "table" or #rows > 4 then return false, "invalid_trap_sites" end
    local existing = base.trapSites or {}
    local sites, changed = {}, #rows ~= #existing
    for index, row in ipairs(rows) do
        local site = operations.trapSite(row)
        if not site or not BaseLife.withinWorkReach(site)
            or operations.trapSiteIn(sites, site) then return false, "invalid_trap_site" end
        sites[index] = site
        local previous = existing[index]
        if not previous or previous.x ~= site.x or previous.y ~= site.y then changed = true end
    end
    if changed then
        base.trapSites = sites
        operations.structureChanged()
    end
    return true, "trap_sites_saved"
end

function BaseLife.trapLine()
    local base = activeBase()
    return base and operations.trapLine(base.trapLine) or nil
end

function BaseLife.setTrapLine(descriptor)
    local base = activeBase()
    if not base then return false, "base_missing" end
    local line = operations.trapLine(descriptor)
    if descriptor ~= nil and not line then return false, "invalid_trap_line" end
    base.trapLine = line
    operations.structureChanged()
    return true, "trap_line_saved"
end

-- A marked container can sit on the camp edge with its usable standing tile
-- just outside the area. Keep the current job alive for that final interaction.
function BaseLife.atStorageAccess(value)
    local point, base = position(value), activeBase()
    if not point or not base then return false end
    for _, storage in ipairs(base.storages) do
        if storage.z == point.z
            and math.abs(storage.x - point.x) <= 1
            and math.abs(storage.y - point.y) <= 1 then return true end
    end
    return false
end

-- Navigation admission for camp work: ordinary work stays inside the camp
-- area, while jobs tied to a reach zone may also use the bounded band.
function BaseLife.admitsWork(value, intent)
    if type(intent) == "table" and intent.workIndoorOnly == true
        and BaseLife.isOutdoorSquare(value) ~= false then return false end
    if BaseLife.isInside(value) then return true end
    return type(intent) == "table" and intent.workReach == true
        and BaseLife.withinWorkReach(value) == true
end

-- A native cross-floor path can report an upper square directly above a lower
-- stair tread before the actor reaches the solid landing. Auto-generated camp
-- areas intentionally exclude that upper void from ordinary work. Admit it
-- only as a transient route square when the tread below is inside the work
-- boundary; callers have already validated both endpoints of the floor trip.
function BaseLife.admitsStairTransit(value, intent)
    local point = position(value)
    if point == nil or SC.Topology == nil or type(intent) ~= "table"
        or intent.affordance ~= "multi_level" or intent.workCampOnly ~= true
        or not BaseLife.allowsFloorTransit(intent.fromSquare,
            intent.ultimateGoal, intent) then return false end
    local tread = U().gridSquare(point.x, point.y, point.z - 1)
    return tread ~= nil and SC.Topology.squareHasStairs(tread) == true
        and BaseLife.admitsWork(tread, intent) == true
end

local function findById(rows, id)
    for index, row in ipairs(rows or {}) do
        if row.id == id then return row, index end
    end
    return nil
end

function BaseLife.create(square, name)
    local point = position(square)
    if not point then return false, "invalid_base_core" end
    local state = ensure()
    local base = activeBase()
    if base then
        local prior = base.core
        base.core = point
        base.name = cleanText(name, base.name, 48)
        if not prior or prior.x ~= point.x or prior.y ~= point.y or prior.z ~= point.z then
            operations.storageChanged()
        end
        return true, base
    end
    local id = nextId("nextBaseSerial", "base:")
    base = normalizeBase({ id = id, name = name or "Main Camp", core = point, createdAt = now() })
    local radius = integer(U().config("baseDefaultAreaRadius"), nil, 2, 32)
    base.zones[1] = normalizeZone({
        id = nextId("nextZoneSerial", "zone:"), kind = "area", name = "Camp area",
        x1 = point.x - radius, y1 = point.y - radius,
        x2 = point.x + radius, y2 = point.y + radius, z = point.z, createdAt = now(),
    })
    state.bases[id], state.activeBaseId = base, id
    operations.reset(base)
    autoFloorScan, autoFloorLinks = nil, {}
    operations.jobCustodyCommitted = true
    return true, base
end

function BaseLife.active()
    return activeBase()
end

function BaseLife.setCookSpot(square)
    local base = activeBase()
    if not base then return false, "base_missing" end
    if square == nil then
        base.cookSpot = nil
        return true
    end
    local heat = SC.ChefHeat
    if not heat then return false, "chef_outdoor_heat_unavailable" end
    local safe, reason = heat.safeFixture(square)
    if not safe then return false, reason end
    if not heat.onSquare(square) then
        safe, reason = heat.safeBuild(square)
        if not safe then return false, reason end
    end
    local point = heat.point(square)
    if not point then return false, "chef_cooker_unloaded" end
    base.cookSpot = point
    return true, point
end

function BaseLife.voiceDay(day)
    if type(day) ~= "number" or day ~= day or day < 0 or day > 10000000
        or day ~= math.floor(day) then return nil end
    local base = activeBase()
    if not base then return nil end
    if type(base.voiceDay) ~= "table" or base.voiceDay.day ~= day then
        base.voiceDay = { day = day, hauls = 0, groups = {} }
    end
    return base.voiceDay, base.id
end

function BaseLife.beginZone(kind, square)
    if not BaseLife.ZONE_TYPES[kind] then return false, "invalid_zone_type" end
    if not activeBase() then return false, "base_missing" end
    local point = position(square)
    if not point then return false, "invalid_zone_corner" end
    if kind == "parking" and not BaseLife.parkingCornerRelevant(point) then
        return false, "parking_zone_out_of_reach"
    end
    draftZone = { kind = kind, first = point }
    return true, "zone_started"
end

function BaseLife.lockZoneEndpoint(square)
    if not draftZone then return false, "zone_not_started" end
    local point = position(square)
    if not point or point.z ~= draftZone.first.z then
        return false, "invalid_zone_corner"
    end
    draftZone.lockedEndpoint = point
    return true, point
end

function BaseLife.cancelZone()
    draftZone = nil
    return true
end

function BaseLife.finishZone(square, name)
    if not draftZone then return false, "zone_not_started" end
    local base = activeBase()
    local second = position(square)
    if not base or not second or second.z ~= draftZone.first.z then
        return false, "invalid_zone_corner"
    end
    local maximum = U() and U().config("baseMaxZones")
    if #base.zones >= maximum then return false, "zone_limit" end
    local zone = normalizeZone({
        id = nextId("nextZoneSerial", "zone:"), kind = draftZone.kind,
        name = name or draftZone.kind, x1 = draftZone.first.x, y1 = draftZone.first.y,
        x2 = second.x, y2 = second.y, z = second.z, createdAt = now(),
    })
    if zone.kind == "sorting_floor" or zone.kind == "trash_pile" then
        local tiles = (zone.x2 - zone.x1 + 1) * (zone.y2 - zone.y1 + 1)
        if tiles > 256 then return false, "floor_zone_too_large" end
        for _, other in ipairs(base.zones) do
            if (other.kind == "sorting_floor" or other.kind == "trash_pile")
                and other.z == zone.z and zone.x1 <= other.x2 and other.x1 <= zone.x2
                and zone.y1 <= other.y2 and other.y1 <= zone.y2 then
                return false, "floor_zone_overlap"
            end
        end
    end
    if zone.kind == "parking" then
        local valid, reason = BaseLife.parkingZoneValid(zone, base.zones)
        if not valid then return false, reason end
    elseif BaseLife.REACH_ZONE_KINDS[zone.kind] then
        local tiles = (zone.x2 - zone.x1 + 1) * (zone.y2 - zone.y1 + 1)
        local limitKey = zone.kind == "burial" and "productionBurialMaximumTiles"
            or zone.kind == "pyre" and "productionPyreMaximumTiles"
            or zone.kind == "farm" and "farmMaximumTiles"
            or "productionLumberMaximumTiles"
        if tiles > U().config(limitKey) then
            return false, zone.kind .. "_zone_too_large"
        end
        if not BaseLife.lumberZoneReachable(zone, base.zones) then
            return false, zone.kind .. "_zone_out_of_reach"
        end
        if zone.kind == "log_yard" then
            for y = zone.y1, zone.y2 do
                for x = zone.x1, zone.x2 do
                    local square = U().gridSquare(x, y, zone.z)
                    if not square or BaseLife.isOutdoorSquare(square) ~= true then
                        return false, "log_yard_needs_outdoors"
                    end
                end
            end
        end
        -- A pyre starts real fire: refuse an unsafe site while it is drawn.
        if zone.kind == "pyre" and SC.Production
            and type(SC.Production.validatePyreZone) == "function" then
            local safe, unsafeReason = SC.Production.validatePyreZone(zone)
            if safe ~= true then return false, "pyre_unsafe:" .. tostring(unsafeReason) end
        end
    elseif zone.kind ~= "area" and not BaseLife.zoneInsideAreaUnion(zone, base.zones) then
        return false, "zone_outside_base_area"
    end
    base.zones[#base.zones + 1] = zone
    operations.storageChanged()
    if BaseLife.noteWorkAccessChanged then BaseLife.noteWorkAccessChanged(zone) end
    if zone.kind == "area" then
        base.autoFloorDisabled[tostring(zone.z)] = nil
        autoFloorScan = nil
    end
    draftZone = nil
    return true, zone
end

-- A fallback pile is a real one-tile Sorting Floor, so workers can empty it
-- with the usual floor job when space opens and its location survives reload.
function BaseLife.lootOverflowFloor()
    local base = activeBase()
    for _, zone in ipairs(base and base.zones or {}) do
        if zone.lootOverflow then return zone end
    end
end

function BaseLife.canPlaceLootOverflowFloor(square)
    local base, point = activeBase(), position(square)
    if not base or not point or BaseLife.isInside(square) ~= true
        or #base.zones >= (U().config("baseMaxZones")) then return false end
    for _, zone in ipairs(base.zones) do
        if zone.lootOverflow or zone.kind ~= "area" and zone.kind ~= "work"
            and zoneContains(zone, point) then return false end
    end
    return true
end

function BaseLife.ensureLootOverflowFloor(square)
    local base, point = activeBase(), position(square)
    if not base or not point or BaseLife.isInside(square) ~= true then return nil end
    local existing = BaseLife.lootOverflowFloor()
    if existing then return existing end
    if not BaseLife.canPlaceLootOverflowFloor(square) then return nil end
    local zone = normalizeZone({
        id = nextId("nextZoneSerial", "zone:"), kind = "sorting_floor",
        name = "Camp overflow", lootOverflow = true, createdAt = now(),
        x1 = point.x, x2 = point.x, y1 = point.y, y2 = point.y, z = point.z,
    })
    base.zones[#base.zones + 1] = zone
    BaseLife.noteWorkAccessChanged(zone)
    return zone
end

local ROOM_ZONE_KINDS = {
    area = true, work = true, rest = true, social = true,
    guard = true, rally = true, quarantine = true,
}

local function roomRectangles(square)
    local point = position(square)
    if not point or not U() then return nil, "room_unavailable" end
    local room = U().call(square, "getRoomDef")
    if not room then return nil, "room_unavailable" end
    local z = tonumber((U().call(room, "getZ")))
    if z ~= point.z then return nil, "room_unavailable" end
    local nativeRects = U().call(room, "getRects")
    local count = nativeRects and U().listSize(nativeRects) or 0
    if count < 1 or count > 128 then return nil, "room_unavailable" end
    local rects = {}
    for index = 0, count - 1 do
        local native = U().listGet(nativeRects, index)
        local x, y = tonumber((U().call(native, "getX"))), tonumber((U().call(native, "getY")))
        local w, h = tonumber((U().call(native, "getW"))), tonumber((U().call(native, "getH")))
        if not x or not y or not w or not h or w < 1 or h < 1
            or x ~= math.floor(x) or y ~= math.floor(y)
            or w ~= math.floor(w) or h ~= math.floor(h) then
            return nil, "room_unavailable"
        end
        rects[#rects + 1] = { x1 = x, y1 = y, x2 = x + w - 1, y2 = y + h - 1, z = z }
    end
    table.sort(rects, function(a, b)
        if a.y1 ~= b.y1 then return a.y1 < b.y1 end
        if a.x1 ~= b.x1 then return a.x1 < b.x1 end
        if a.y2 ~= b.y2 then return a.y2 < b.y2 end
        return a.x2 < b.x2
    end)
    local containsClick = false
    for _, rect in ipairs(rects) do
        if zoneContains(rect, point) then containsClick = true end
    end
    if not containsClick then return nil, "room_unavailable" end
    -- Include geometry so a map replacement cannot inherit another room's mark.
    local identity = tostring(U().call(room, "getIDString") or "")
    local parts = { tostring(z), identity }
    for _, rect in ipairs(rects) do
        parts[#parts + 1] = table.concat({ rect.x1, rect.y1, rect.x2, rect.y2 }, ",")
    end
    local key = table.concat(parts, ":")
    if #key > 512 then return nil, "room_unavailable" end
    return { rects = rects, key = key, point = point }
end

local function rectanglesIntersect(a, b)
    return a.z == b.z and a.x1 <= b.x2 and a.x2 >= b.x1
        and a.y1 <= b.y2 and a.y2 >= b.y1
end

local function roomTouchesCamp(rects, zones, point, core)
    if sameMapBuilding(point, core) then return true end
    for _, rect in ipairs(rects) do
        for _, area in ipairs(zones) do
            local xOverlap = rect.x1 <= area.x2 and rect.x2 >= area.x1
            local yOverlap = rect.y1 <= area.y2 and rect.y2 >= area.y1
            if area.kind == "area" and rect.z == area.z
                and ((xOverlap and rect.y1 <= area.y2 + 1
                    and rect.y2 + 1 >= area.y1)
                    or (yOverlap and rect.x1 <= area.x2 + 1
                        and rect.x2 + 1 >= area.x1)) then
                return true
            end
        end
    end
    return false
end

-- Read-only validation is shared by the menu and the commit. No serial or
-- existing zone changes until every rectangle and the complete final set pass.
local function roomMarkPlan(square, kind)
    if not ROOM_ZONE_KINDS[kind] then return nil, "invalid_zone_type" end
    local base = activeBase()
    if not base then return nil, "base_missing" end
    local room, reason = roomRectangles(square)
    if not room then return nil, reason end
    local replacing = {}
    local replacedCount = 0
    if kind ~= "area" then
        for _, zone in ipairs(base.zones) do
            if zone.roomKey == room.key and zone.kind ~= "area" and zone.roomGroupId then
                replacing[zone.id] = true
                replacedCount = replacedCount + 1
            end
        end
    end
    local existing, sameKind = {}, nil
    for _, zone in ipairs(base.zones) do
        if not replacing[zone.id] then existing[#existing + 1] = zone end
        if zone.roomKey == room.key and zone.kind == kind and zone.roomGroupId then
            sameKind = sameKind or zone
        end
    end
    local needsArea = false
    for _, rect in ipairs(room.rects) do
        if not BaseLife.zoneInsideAreaUnion(rect, base.zones) then
            needsArea = true
            break
        end
    end
    if needsArea and not roomTouchesCamp(room.rects, base.zones, room.point, base.core) then
        return nil, "room_out_of_reach"
    end
    if kind ~= "area" then
        for _, zone in ipairs(base.zones) do
            if zone.kind ~= "area" and ROOM_ZONE_KINDS[zone.kind]
                and not replacing[zone.id] then
                for _, rect in ipairs(room.rects) do
                    if rectanglesIntersect(rect, zone) and zone.roomKey ~= room.key then
                        return nil, "room_manual_overlap"
                    end
                end
            end
        end
        for index, orders in ipairs({ base.work and base.work.orders or {},
                base.production and base.production.orders or {} }) do
            for _, order in ipairs(orders) do
                if replacing[order.zoneId] and order.state ~= "completed"
                    and order.state ~= "cancelled" then
                    return nil, index == 1 and "work_order_uses_zone"
                        or "production_order_uses_zone"
                end
            end
        end
    end
    local addArea = needsArea and kind ~= "area"
    if kind == "area" and sameKind then
        return { room = room, unchanged = true, existing = sameKind }
    end
    if kind ~= "area" and sameKind and replacedCount == #room.rects and not needsArea then
        return { room = room, unchanged = true, existing = sameKind }
    end
    local added = #room.rects * ((kind == "area" or not addArea) and 1 or 2)
    local maximum = U() and U().config("baseMaxZones")
    if #base.zones - replacedCount + added > maximum then return nil, "zone_limit" end
    local proposed = {}
    for _, zone in ipairs(existing) do proposed[#proposed + 1] = zone end
    if addArea or kind == "area" then
        for _, rect in ipairs(room.rects) do
            proposed[#proposed + 1] = { kind = "area", x1 = rect.x1, y1 = rect.y1,
                x2 = rect.x2, y2 = rect.y2, z = rect.z }
        end
    end
    if kind ~= "area" then
        for _, rect in ipairs(room.rects) do
            if not BaseLife.zoneInsideAreaUnion(rect, proposed) then
                return nil, "zone_outside_base_area"
            end
        end
    end
    return { room = room, replacing = replacing, addArea = addArea }
end

function BaseLife.roomMarkPreview(square, kind)
    local plan, reason = roomMarkPlan(square, kind)
    return plan ~= nil, reason
end

function BaseLife.markRoom(square, kind)
    local plan, reason = roomMarkPlan(square, kind)
    if not plan then return false, reason end
    if plan.unchanged then return true, plan.existing end
    local base = activeBase()
    local room = plan.room
    local stamp = now()
    local group = nextId("nextZoneSerial", "room:")
    local areaGroup = plan.addArea and nextId("nextZoneSerial", "room:") or group
    local zones, first = {}, nil
    for _, zone in ipairs(base.zones) do
        if not (plan.replacing and plan.replacing[zone.id]) then zones[#zones + 1] = zone end
    end
    local function append(kindToAdd, groupId)
        for _, rect in ipairs(room.rects) do
            local zone = normalizeZone({ id = nextId("nextZoneSerial", "zone:"),
                kind = kindToAdd, name = kindToAdd == "area" and "Camp area" or kindToAdd,
                x1 = rect.x1, y1 = rect.y1, x2 = rect.x2, y2 = rect.y2, z = rect.z,
                roomGroupId = groupId, roomKey = room.key, createdAt = stamp })
            zones[#zones + 1] = zone
            if kindToAdd == kind and not first then first = zone end
        end
    end
    if plan.addArea then append("area", areaGroup) end
    append(kind, group)
    base.zones = zones
    operations.storageChanged()
    if BaseLife.noteWorkAccessChanged then BaseLife.noteWorkAccessChanged(room.point) end
    if plan.addArea or kind == "area" then
        base.autoFloorDisabled[tostring(room.point.z)] = nil
        autoFloorScan = nil
    end
    return true, first
end

-- Every rule that refuses a removal, checked without changing anything. The
-- context menu offers removal only when this passes, so a confirmed removal
-- does not then fail on a rule the menu did not know about.
function BaseLife.canRemoveZone(id)
    local base = activeBase()
    local zone, index
    if base then zone, index = findById(base.zones, id) end
    if not index then return false, "unknown_zone" end
    local jobs = SC.CampJobs
    for _, rule in ipairs(jobs.zoneRules(zone.kind)) do
        local policy = rule.policy
        local inUse = policy.inUse and jobs.resolveMethod(rule.owner, policy.inUse)
        if inUse and inUse(id) then return false, policy.inUseReason end
    end
    local removing = {}
    for _, candidate in ipairs(base.zones) do
        if candidate.id == id or (zone.roomGroupId
            and candidate.roomGroupId == zone.roomGroupId) then
            removing[candidate.id] = true
        end
    end
    if zone.kind == "area" and SC.BaseWatch and SC.BaseWatch.current
        and SC.BaseWatch.current() then return false, "base_watch_active" end
    for _, order in ipairs(base.work and base.work.orders or {}) do
        if (removing[order.zoneId] or removing[order.destinationZoneId])
            and order.state ~= "completed" and order.state ~= "cancelled" then
            return false, "work_order_uses_zone"
        end
    end
    for _, receipt in ipairs(base.work and base.work.receipts or {}) do
        if removing[receipt.destinationZoneId]
            and (not receiptIsTerminal(receipt) or receipt.markerCleanupPending == true) then
            return false, "work_receipt_uses_zone"
        end
    end
    for _, order in ipairs(base.production and base.production.orders or {}) do
        if (removing[order.zoneId] or removing[order.sourceZoneId]
            or removing[order.destinationZoneId])
            and order.state ~= "completed" and order.state ~= "cancelled" then
            return false, "production_order_uses_zone"
        end
    end
    if zone.kind == "area" then
        local remaining, areaCount = {}, 0
        for candidateIndex, candidate in ipairs(base.zones) do
            if not removing[candidate.id] then
                remaining[#remaining + 1] = candidate
                if candidate.kind == "area" then areaCount = areaCount + 1 end
            end
        end
        if areaCount < 1 then return false, "last_base_area" end
        for _, candidate in ipairs(remaining) do
            local contained
            if candidate.kind == "parking" then
                contained = BaseLife.parkingZoneValid(candidate, remaining)
            elseif BaseLife.REACH_ZONE_KINDS[candidate.kind] then
                contained = BaseLife.workZoneReachable(candidate, remaining)
            else
                contained = candidate.kind == "area"
                    or BaseLife.zoneInsideAreaUnion(candidate, remaining)
            end
            if not contained then return false, "base_area_in_use" end
        end
        local dependants = { base.core }
        for _, storage in ipairs(base.storages or {}) do dependants[#dependants + 1] = storage end
        for _, target in ipairs(base.maintenanceTargets or {}) do dependants[#dependants + 1] = target end
        for _, point in ipairs(dependants) do
            local pointZone = point and {
                x1 = point.x, x2 = point.x, y1 = point.y, y2 = point.y, z = point.z,
            } or nil
            if pointZone and not BaseLife.zoneInsideAreaUnion(pointZone, remaining) then
                return false, "base_area_in_use"
            end
        end
    end
    return true
end

function BaseLife.removeZone(id)
    -- Refuse before the farm hand-off below: a removal that is going to be
    -- refused must not cancel the zone's farm jobs first.
    local removable, refusal = BaseLife.canRemoveZone(id)
    if removable ~= true then return false, refusal end
    local base = activeBase()
    local zone, index = findById(base.zones, id)
    local jobs = SC.CampJobs
    local rules = jobs.zoneRules(zone.kind)
    for _, rule in ipairs(rules) do
        local policy = rule.policy
        local beforeRemove = policy.beforeRemove and jobs.resolveMethod(rule.owner, policy.beforeRemove)
        if beforeRemove then
            local okay, reason = beforeRemove(id)
            if okay ~= true then return false, reason or policy.removeReason end
        end
        -- A missing owner cannot approve dropping its outstanding work.
        if policy.removeTargetsFrom == zone.kind and (not policy.beforeRemove or beforeRemove) then
            for jobIndex = #base.jobs, 1, -1 do
                local job = base.jobs[jobIndex]
                if job.type == rule.kind and type(job.target) == "table" and job.target.zoneId == id then
                    table.remove(base.jobs, jobIndex)
                    if Lifecycle.jobEvents then Lifecycle.jobEvents.endJob(job, "cancelled") end
                end
            end
        end
    end
    if zone.roomGroupId then
        for candidateIndex = #base.zones, 1, -1 do
            if base.zones[candidateIndex].roomGroupId == zone.roomGroupId then
                table.remove(base.zones, candidateIndex)
            end
        end
    else
        table.remove(base.zones, index)
    end
    operations.storageChanged()
    if zone.kind == "area" then
        if zone.autoStair == true then
            base.autoFloorDisabled[tostring(zone.z)] = true
        end
        autoFloorScan, autoFloorLinks = nil, {}
    end
    for _, rule in ipairs(rules) do
        local policy = rule.policy
        local invalidate = policy.invalidate and jobs.resolveMethod(rule.owner, policy.invalidate, true)
        if invalidate then invalidate(base) end
        if policy.cancelUnreachable then
            -- Use the ordinary cancellation path for a job outside new reach.
            for jobIndex = #base.jobs, 1, -1 do
                local job = base.jobs[jobIndex]
                if job.type == rule.kind and not BaseLife.jobAllowsWorkReach(job) then BaseLife.cancelJob(job.id) end
            end
        end
        local afterRemove = policy.afterRemove and jobs.resolveMethod(rule.owner, policy.afterRemove)
        if afterRemove then afterRemove(id) end
    end
    return true
end

function BaseLife.zoneDraft()
    return draftZone and stableCopy(draftZone, 2, { count = 16 }) or nil
end

function BaseLife.isInside(value, kind)
    local point, base = position(value), activeBase()
    if not point or not base then return false end
    local wanted = kind or "area"
    for _, zone in ipairs(base.zones) do
        if zone.kind == wanted and zoneContains(zone, point)
            and (zone.autoStair ~= true or wanted ~= "area"
                or hasFloor(U().gridSquare(point.x, point.y, point.z), point.z)) then
            return true, zone
        end
    end
    return false
end

local function stairPathInside(connection)
    local lowerZ = connection.lowerZ
    if not BaseLife.isInside(connection.exit) then return false end
    local dx = (connection.landing.x - connection.exit.x) / 4
    local dy = (connection.landing.y - connection.exit.y) / 4
    for step = 1, 3 do
        if not BaseLife.isInside({ x = connection.exit.x + dx * step,
            y = connection.exit.y + dy * step, z = lowerZ }) then return false end
    end
    return BaseLife.isInside(connection.landing) == true
end

local function extendCampToStairFloor(base, sourceZone, connection)
    local target = sourceZone.z == connection.lowerZ
        and connection.landing or connection.exit
    local targetZ = target.z
    if math.abs(sourceZone.z - targetZ) ~= 1 then return false end
    if not BaseLife.isInside(target) then
        if base.autoFloorDisabled[tostring(targetZ)] == true then return false end
        local maximum = U().config("baseMaxZones")
        if #base.zones >= maximum then return false end
        local area = normalizeZone({
            id = nextId("nextZoneSerial", "zone:"), kind = "area",
            name = "Camp stair floor",
            x1 = math.min(sourceZone.x1, target.x),
            y1 = math.min(sourceZone.y1, target.y),
            x2 = math.max(sourceZone.x2, target.x),
            y2 = math.max(sourceZone.y2, target.y), z = targetZ,
            autoStair = true, autoStairFromZ = sourceZone.z,
            createdAt = now(),
        })
        base.zones[#base.zones + 1] = area
    end
    if stairPathInside(connection) then
        autoFloorLinks[tostring(connection.lowerZ)] = true
        return true
    end
    return false
end

local function scanCampStair(base, zone, x, y)
    local utility = U()
    local square = utility.gridSquare(x, y, zone.z)
    if not square or SC.Topology == nil then return end
    if SC.Topology.squareHasStairs(square) then
        -- A marked area can cover any of the three lower stair tiles.
        for _, direction in ipairs(stairDirections) do
            local dx, dy = direction[1], direction[2]
            for step = 1, 3 do
                local connection = stairConnection(x - dx * step,
                    y - dy * step, zone.z, dx, dy)
                if connection and BaseLife.isInside(connection.exit) then
                    extendCampToStairFloor(base, zone, connection)
                    return
                end
            end
        end
    end
    if zone.z > -2 and hasFloor(square, zone.z) then
        -- The landing is the upper floor's first solid tile. This also finds
        -- a staircase below a camp whose core is on an upper floor, and the
        -- cellar stairs below a ground-floor camp.
        for _, direction in ipairs(stairDirections) do
            local dx, dy = direction[1], direction[2]
            local last = utility.gridSquare(x - dx, y - dy, zone.z - 1)
            if last and SC.Topology.squareHasStairs(last) then
                local connection = stairConnection(x - dx * 4,
                    y - dy * 4, zone.z - 1, dx, dy)
                if connection then
                    extendCampToStairFloor(base, zone, connection)
                    return
                end
            end
        end
    end
end

-- A bounded rolling survey also sees staircases built after camp creation.
-- It reads only loaded squares and adds no area until all stair pieces and the
-- landing are present. The runtime calls this with a small per-pulse budget.
function BaseLife.autoExtendFloors(budget)
    local base = activeBase()
    if not base then return 0 end
    local steps = integer(budget, 12, 1, 24)
    local scan = autoFloorScan
    if not scan or scan.baseId ~= base.id then
        scan = { baseId = base.id, zoneIndex = 1 }
        autoFloorScan = scan
    end
    local checked = 0
    while checked < steps do
        local zone = base.zones[scan.zoneIndex]
        if not zone then
            scan.zoneIndex, scan.x, scan.y = 1, nil, nil
            zone = base.zones[1]
        end
        if not zone then break end
        if zone.kind ~= "area" then
            scan.zoneIndex, scan.x, scan.y = scan.zoneIndex + 1, nil, nil
        else
            scan.x, scan.y = scan.x or zone.x1, scan.y or zone.y1
            scanCampStair(base, zone, scan.x, scan.y)
            checked = checked + 1
            scan.x = scan.x + 1
            if scan.x > zone.x2 then
                scan.x, scan.y = zone.x1, scan.y + 1
            end
            if scan.y > zone.y2 then
                scan.zoneIndex, scan.x, scan.y = scan.zoneIndex + 1, nil, nil
            end
        end
    end
    return checked
end

function BaseLife.zoneCenter(kind)
    local base = activeBase()
    if not base then return nil end
    for _, zone in ipairs(base.zones) do
        if zone.kind == kind then
            return {
                x = math.floor((zone.x1 + zone.x2) / 2),
                y = math.floor((zone.y1 + zone.y2) / 2), z = zone.z,
            }, zone
        end
    end
    return kind == "rally" and stableCopy(base.core, 1, { count = 4 }) or nil
end

function BaseLife.resolveObject(record)
    local references = R()
    if not references then return nil, "base_object_ref_unavailable" end
    return references.resolve(record, objectReferenceContext(false))
end

-- Direct player-issued work uses the same persistent object identity as base
-- storage and maintenance records.  Keeping allocation here gives every caller
-- one persisted serial source instead of inventing another index-based handle.
function BaseLife.describeObject(object, createIdentity)
    local references = R()
    if not references then return nil, "base_object_ref_unavailable" end
    return references.describe(object, objectReferenceContext(createIdentity == true))
end

-- Vanilla exposes each fixed furniture compartment through its zero-based
-- container index. Single-container adapters can still use their exact primary.
function BaseLife.storageCompartments(object)
    local compartments, seen = {}, {}
    local count, indexed = U().call(object, "getContainerCount")
    count = storageIndex(count)
    if indexed then
        for index = 0, (count or 0) - 1 do
            local container = select(1, U().call(object, "getContainerByIndex", index))
            if container and not seen[container] then
                seen[container] = true
                compartments[#compartments + 1] = { container = container, index = index }
            end
        end
    else
        local primary = select(1, U().call(object, "getContainer"))
        if primary then compartments[1] = { container = primary, index = 0 } end
    end
    return compartments
end

local function storageEndpoint(object, category, requestedContainer)
    if category == "milk" then
        if requestedContainer ~= nil or not SC.FarmStorage or not SC.FarmStorage.canMarkMilk(object) then
            return nil, "milk_storage_incompatible"
        end
        return { fluid = true }
    end
    local primary = select(1, U().call(object, "getContainer"))
    local container = requestedContainer or primary
    if not container then return nil, "object_has_no_container" end
    for _, compartment in ipairs(BaseLife.storageCompartments(object)) do
        if compartment.container == container then
            local kind = storageType(select(1, U().call(container, "getType")))
            local current = select(1, U().call(object, "getContainerByIndex", compartment.index))
            if kind and current == container then
                return { index = compartment.index, kind = kind, primary = container == primary, container = container }
            end
            if container == primary then return { primary = true, container = container } end
        end
    end
    return nil, "storage_compartment_unavailable"
end

local function storageForEndpoint(base, descriptor, endpoint)
    for _, storage in ipairs(base.storages) do
        local sameObject = storage.x == descriptor.x and storage.y == descriptor.y
            and storage.z == descriptor.z and (storage.objectId == descriptor.objectId
                or storage.objectId == nil and storage.objectIndex == descriptor.objectIndex)
        if sameObject then
            if endpoint.fluid and storage.category == "milk" then return storage end
            if not endpoint.fluid and storage.category ~= "milk"
                and (storage.containerIndex == nil and endpoint.primary
                    or storage.containerIndex ~= nil and storage.containerIndex == endpoint.index
                        and storage.containerType == endpoint.kind) then return storage end
        end
    end
end

function BaseLife.registerStorage(object, category, container)
    if not BaseLife.STORAGE_CATEGORIES[category] then return false, "invalid_storage_category" end
    local base = activeBase()
    local references = R()
    local descriptor, descriptorReason, allocated
    if references then
        descriptor, descriptorReason, allocated = references.describe(
            object, objectReferenceContext(true))
    else
        descriptorReason = "base_object_ref_unavailable"
    end
    local extended=category=="milk" or category=="manure"
    if not base or not descriptor or not (extended and BaseLife.withinWorkReach(descriptor)
        or BaseLife.isInside(descriptor)) then
        return false, not base and "base_missing"
            or descriptorReason or "storage_outside_base"
    end
    if not allocated then
        local verified, reason = references.verifyMark(object, descriptor, objectReferenceContext(false))
        if not verified then return false, reason end
    end
    local endpoint, reason = storageEndpoint(object, category, container)
    if not endpoint then return false, reason end
    local storage = storageForEndpoint(base, descriptor, endpoint)
    if storage then
        references.copy(descriptor, storage)
        storage.category = category
        storage.containerIndex, storage.containerType = endpoint.index, endpoint.kind
        operations.trackContainer(storage, operations.stockCategory(storage) and endpoint.container or nil)
        operations.storageChanged()
        if BaseLife.noteWorkAccessChanged then BaseLife.noteWorkAccessChanged(storage) end
        return true, storage
    end
    local maximum = U().config("baseMaxStorages")
    if #base.storages >= maximum then return false, "storage_limit" end
    descriptor.id = nextId("nextStorageSerial", "storage:")
    descriptor.category, descriptor.reserve, descriptor.reserves = category, 0, {}
    descriptor.containerIndex, descriptor.containerType = endpoint.index, endpoint.kind
    descriptor.withdrawals, descriptor.deposits, descriptor.createdAt = true, true, now()
    storage = normalizeStorage(descriptor)
    base.storages[#base.storages + 1] = storage
    operations.rows[storage] = true
    operations.trackContainer(storage, operations.stockCategory(storage) and endpoint.container or nil)
    operations.storageChanged()
    if BaseLife.noteWorkAccessChanged then BaseLife.noteWorkAccessChanged(storage) end
    return true, storage
end

function BaseLife.removeStorage(id)
    local base = activeBase()
    local _, index
    if base then _, index = findById(base.storages, id) end
    if not index then return false, "unknown_storage" end
    if SC.BaseWork and type(SC.BaseWork.storageInUse) == "function" then
        local inUse, reason = SC.BaseWork.storageInUse(id)
        if inUse then return false, reason or "sort_cargo_uses_storage" end
    end
    for _, order in ipairs(base.work and base.work.orders or {}) do
        if order.destinationStorageId == id
            and order.state ~= "completed" and order.state ~= "cancelled" then
            return false, "work_order_uses_storage"
        end
    end
    for _, receipt in ipairs(base.work and base.work.receipts or {}) do
        if receipt.destinationStorageId == id
            and (receipt.markerCleanupPending == true
                or (receipt.phase ~= "delivered" and receipt.phase ~= "released"
                    and receipt.phase ~= "cancelled")) then
            return false, "work_receipt_uses_storage"
        end
    end
    for _, receipt in ipairs(base.farm and base.farm.receipts or {}) do
        local terminal = receipt.phase == "returned" or receipt.phase == "delivered"
            or receipt.phase == "consumed"
        if (receipt.sourceStorageId == id or receipt.milk and receipt.milk.pour
            and receipt.milk.pour.storageId==id) and not terminal then
            return false, "farm_receipt_uses_storage"
        end
    end
    for _, order in ipairs(base.production and base.production.orders or {}) do
        if (order.sourceStorageId == id or order.destinationStorageId == id)
            and order.state ~= "completed" and order.state ~= "cancelled" then
            return false, "production_order_uses_storage"
        end
    end
    local removed = table.remove(base.storages, index)
    operations.rows[removed] = nil
    operations.trackContainer(removed, nil)
    operations.storageChanged()
    if BaseLife.noteWorkAccessChanged then BaseLife.noteWorkAccessChanged(removed) end
    return true
end

function BaseLife.setReserve(id, itemType, amount)
    local base = activeBase()
    local storage = base and findById(base.storages, id) or nil
    if not storage then return false, "unknown_storage" end
    amount = integer(amount, 0, 0, 9999)
    local changed
    if itemType == nil or itemType == "" or itemType == "*" then
        changed = storage.reserve ~= amount
        storage.reserve = amount
    else
        local key = cleanText(itemType, "", 96)
        changed = storage.reserves[key] ~= amount
        storage.reserves[key] = amount
    end
    if changed then operations.storageRevision = operations.storageRevision + 1 end
    return true, storage
end

function BaseLife.setStorageCategory(id, category)
    if not BaseLife.STORAGE_CATEGORIES[category] then
        return false, "invalid_storage_category"
    end
    local base = activeBase()
    local storage = base and findById(base.storages, id) or nil
    if not storage then return false, "unknown_storage" end
    if category~="milk" and category~="manure" and not BaseLife.isInside(storage) then
        return false,"storage_outside_base"
    end
    local wasFluid, fluid = storage.category == "milk", category == "milk"
    local container
    if wasFluid or fluid then
        local object, reason = BaseLife.resolveObject(storage)
        if not object then return false, reason end
        local endpoint, endpointReason = storageEndpoint(object, category)
        if not endpoint then return false, endpointReason end
        if wasFluid ~= fluid and storageForEndpoint(base, storage, endpoint) then
            return false, "storage_compartment_marked"
        end
        storage.containerIndex, storage.containerType = endpoint.index, endpoint.kind
        container = endpoint.container
    else
        local _, reason
        container, _, reason = BaseLife.resolveContainer(storage)
        if not container then return false, reason or "object_has_no_container" end
    end
    storage.category = category
    operations.trackContainer(storage, operations.stockCategory(storage) and container or nil)
    operations.storageChanged()
    if BaseLife.noteWorkAccessChanged then BaseLife.noteWorkAccessChanged(storage) end
    return true, storage
end

-- Memorial storage keeps the keepsakes of the dead, so nothing that takes
-- items out may use it: sorting, the Chef, supply fetches and every other
-- withdrawal ask this, as SCEncounter.baseStorageAccess does for scavenging.
local function preservationStorage(storage)
    return storage.category == "preservation_supplies" or storage.category == "preserved_reserve"
end

function BaseLife.withdrawable(storage)
    return type(storage) == "table" and storage.withdrawals ~= false
        and storage.category ~= "memorial" and storage.category ~= "milk"
        and not preservationStorage(storage)
end

function BaseLife.storageRows(category, withdrawals)
    local base, result = activeBase(), {}
    if not base then return result end
    for _, storage in ipairs(base.storages) do
        if (category == nil or storage.category == category)
            and (withdrawals ~= true or BaseLife.withdrawable(storage)) then
            result[#result + 1] = storage
        end
    end
    return result
end

function BaseLife.depositStorageRows(category)
    local base, result = activeBase(), {}
    if not base then return result end
    for _, storage in ipairs(base.storages) do
        if (category == nil and not preservationStorage(storage) or storage.category == category)
            and storage.deposits ~= false then result[#result + 1] = storage end
    end
    return result
end

-- Keep valuable recognition narrow: broad name fragments such as "gold" also
-- match tools and clothing that are not jewelry. Callers still apply the
-- existing ownership and equipped-item protection before moving an item.
local VALUABLE_TYPES = {
    ["Base.Money"] = true, ["Base.MoneyBundle"] = true,
    ["Base.GoldBar"] = true, ["Base.SilverBar"] = true,
    ["Base.Diamond"] = true, ["Base.Ruby"] = true,
    ["Base.Emerald"] = true, ["Base.Sapphire"] = true,
}
local VALUABLE_PREFIXES = {
    "Necklace_", "NecklaceLong_", "Ring_", "Earring_", "Bracelet_",
    "WristWatch_", "PocketWatch_",
    "Wallet", "BellyButton_", "NoseRing_", "NoseStud_",
}

function BaseLife.isValuableItem(item)
    local fullType = U().itemType(item)
    if type(fullType) ~= "string" then return false end
    if VALUABLE_TYPES[fullType] then return true end
    local module, shortType = string.match(fullType, "^([^%.]+)%.(.+)$")
    if module ~= "Base" or not shortType then return false end
    for _, prefix in ipairs(VALUABLE_PREFIXES) do
        if string.sub(shortType, 1, #prefix) == prefix then return true end
    end
    return false
end

-- A food item's spoilage lifetime is the game's item data, not its name.
-- Cans and other shelf-stable food have no finite short expiry. A long-lived
-- food (for example cured produce) can also stay out of the fridge.
function BaseLife.foodStorageCategory(item)
    local fc=select(1,U().call(item,"getFluidContainer"))
    for _,name in ipairs({"CowMilk","SheepMilk"}) do
        if Fluid and Fluid[name] and fc
            and select(1,U().call(fc,"isPureFluid",Fluid[name]))==true then return "fresh_food" end
    end
    local offAgeMax, called = U().call(item, "getOffAgeMax")
    local days = called and tonumber(offAgeMax) or nil
    return days and days > 0 and days <= 30 and "fresh_food" or "food"
end

function BaseLife.foodDepositCategory(item)
    local preferred = BaseLife.foodStorageCategory(item)
    local other = preferred == "fresh_food" and "food" or "fresh_food"
    local hasOther = false
    local base = activeBase()
    for _, storage in ipairs(base and base.storages or {}) do
        if storage.deposits ~= false then
            if storage.category == preferred then return preferred end
            if storage.category == other then hasOther = true end
        end
    end
    return hasOther and other or preferred
end

function BaseLife.foodDepositRows(item)
    return BaseLife.depositStorageRows(BaseLife.foodDepositCategory(item))
end

function BaseLife.storage(id)
    local base = activeBase()
    return base and findById(base.storages, id) or nil
end

function BaseLife.storageReserve(storage, itemType)
    if type(storage) ~= "table" then return 0 end
    local reserve = itemType and type(storage.reserves) == "table"
        and storage.reserves[itemType] or nil
    reserve = reserve == nil and storage.reserve or reserve
    return integer(reserve, 0, 0, 9999)
end

function BaseLife.storageAcceptsDeposit(storage, expectedContainer, work)
    if type(storage) ~= "table" or type(storage.id) ~= "string" then
        return false, "base_storage_invalid"
    end
    local current = BaseLife.storage(storage.id)
    if current ~= storage then return false, "base_storage_changed" end
    if current.deposits == false or (preservationStorage(current) and work ~= "preserve") then
        return false, "base_storage_deposits_disabled"
    end
    local container = BaseLife.resolveContainer(current)
    if container == nil then return false, "base_storage_unloaded" end
    if expectedContainer ~= nil and container ~= expectedContainer then
        return false, "base_storage_changed"
    end
    return true, container
end

-- A deliberately narrow read model for overlays.  The full summary also audits
-- stock, residents, guards and jobs; calling that from a render-adjacent cache
-- refresh would do unrelated work merely because the player enabled outlines.
function BaseLife.visualRows()
    local base = activeBase()
    local result = { configured = base ~= nil, zoneRows = {}, storageRows = {}, trapSiteRows = {},
        constructionRows = {}, blueprints = base == nil or base.settings.blueprints ~= false }
    if not base then return result end
    for _, zone in ipairs(base.zones or {}) do
        result.zoneRows[#result.zoneRows + 1] = {
            id = zone.id, kind = zone.kind, name = zone.name,
            x1 = zone.x1, y1 = zone.y1, x2 = zone.x2, y2 = zone.y2, z = zone.z,
            roomGroupId = zone.roomGroupId, roomKey = zone.roomKey,
        }
    end
    for index, site in ipairs(base.trapSites or {}) do
        result.trapSiteRows[#result.trapSiteRows + 1] = {
            id = "trap-site:" .. tostring(index), kind = "trap_site",
            x1 = site.x, y1 = site.y, x2 = site.x, y2 = site.y, z = site.z,
        }
    end
    for _, storage in ipairs(base.storages or {}) do
        local row = {
            id = storage.id, category = storage.category,
            containerIndex = storage.containerIndex, containerType = storage.containerType,
        }
        local references = R()
        if references then references.copy(storage, row) end
        result.storageRows[#result.storageRows + 1] = row
    end
    for _, job in ipairs(base.jobs or {}) do
        if SC.CampJobs.definition(job.type).visual and type(job.target) == "table" then
            result.constructionRows[#result.constructionRows + 1] = {
                id = job.id, planId = job.planId, type = job.type,
                kind = job.buildKind, x = job.target.x, y = job.target.y,
                z = job.target.z, face = job.face, side = job.target.barricadeSide,
                north = job.target.north,
                recipeId = job.recipeId, stages = job.stages,
                stageIndex = job.stageIndex, state = job.state,
                blocker = job.blocker,
            }
        end
    end
    return result
end

function BaseLife.setBlueprintsVisible(value)
    local base = activeBase()
    if not base then return false, "base_missing" end
    if base.settings.blueprints ~= (value == true) then
        base.settings.blueprints = value == true
        operations.structureChanged()
    end
    return true, base.settings.blueprints
end

function BaseLife.blueprintsVisible()
    local base = activeBase()
    return base == nil or base.settings.blueprints ~= false
end

function BaseLife.resolveContainer(storage, readOnly)
    if storage and storage.category=="milk" then return nil,nil,"fluid_storage" end
    -- Only readiness stock shelves bump the audit revision. Craft stock on
    -- Tools/General/Crafting/Weapons shelves refreshes on the audit timer,
    -- so ordinary hauls there do not restart every stock-keyed cache.
    local tracked = not readOnly and storage and operations.rows[storage] and operations.stockCategory(storage)
    local object, reason, complete = BaseLife.resolveObject(storage)
    if not object then
        if tracked then operations.trackContainer(storage, nil) end
        return nil, nil, reason, complete
    end
    if storage.containerIndex ~= nil then
        local container, read = U().call(object, "getContainerByIndex", storage.containerIndex)
        if not container or select(1, U().call(container, "getType")) ~= storage.containerType then
            if tracked then operations.trackContainer(storage, nil) end
            return nil, object, "storage_compartment_unavailable", complete and read
        end
        if tracked then operations.trackContainer(storage, container) end
        return container, object
    end
    local container, read = U().call(object, "getContainer")
    if tracked then operations.trackContainer(storage, container) end
    return container, object, not container and "object_has_no_container" or nil, complete and read
end

function BaseLife.resolveFluidContainer(storage)
    if not storage or storage.category~="milk" or BaseLife.storage(storage.id)~=storage then
        return nil,nil,"base_storage_changed"
    end
    local object,reason,complete=BaseLife.resolveObject(storage)
    if not object then return nil,nil,reason,complete end
    local container,read=U().call(object,"getFluidContainer")
    return container,object,not container and read and "object_has_no_container" or nil,complete and read
end

function BaseLife.availableCount(storage, itemType)
    local container = BaseLife.resolveContainer(storage)
    if not container then return 0 end
    local count = 0
    for _, item in ipairs(U().inventoryItems(container, U().config("campStorageItemBudget"))) do
        if itemType == nil or U().itemType(item) == itemType then count = count + 1 end
    end
    return math.max(0, count - BaseLife.storageReserve(storage, itemType))
end

-- Authoritative withdrawal checks cannot use the AI scan budget: an eligible
-- item at position 81 must not become permanently unwithdrawable merely
-- because selection was spread over multiple frames.
function BaseLife.availableCountExact(storage, itemType, includeReserve, resolved)
    local container = resolved or BaseLife.resolveContainer(storage)
    if not container then return 0 end
    local reserve = includeReserve == true and 0 or BaseLife.storageReserve(storage, itemType)
    -- Flat native counts have the same full-type semantics as this fallback,
    -- without one Lua/Java boundary call per stored item for each stack member.
    if type(itemType)=="string" and itemType:find(".",1,true)
        and not itemType:find("/",1,true) then
        local native,called=U().call(container,"getCountType",itemType)
        if called and type(native)=="number" and native>=0 and native<math.huge then
            return math.max(0, native - reserve)
        end
    end
    local count = 0
    for _, item in ipairs(U().inventoryItems(container, math.huge)) do
        if itemType == nil or U().itemType(item) == itemType then count = count + 1 end
    end
    return math.max(0, count - reserve)
end

function BaseLife.registerMaintenanceTarget(object, kind)
    local base = activeBase()
    local references = R()
    local descriptor, descriptorReason
    if references then
        descriptor, descriptorReason = references.describe(
            object, objectReferenceContext(true))
    else
        descriptorReason = "base_object_ref_unavailable"
    end
    if not base or not descriptor or not BaseLife.isInside(descriptor) then
        return false, not base and "base_missing"
            or descriptorReason or "target_outside_base"
    end
    kind = kind == "barricade" and "barricade" or "maintain"
    for _, row in ipairs(base.maintenanceTargets) do
        if row.objectId == descriptor.objectId
            or (row.objectId == nil and row.x == descriptor.x and row.y == descriptor.y
                and row.z == descriptor.z and row.objectIndex == descriptor.objectIndex) then
            row.x, row.y, row.z = descriptor.x, descriptor.y, descriptor.z
            row.objectIndex, row.objectId = descriptor.objectIndex, descriptor.objectId
            row.objectSignature = descriptor.objectSignature
            row.kind, row.enabled = kind, true
            return true, row
        end
    end
    if #base.maintenanceTargets >= (U().config("baseMaxMaintenanceTargets")) then
        return false, "maintenance_target_limit"
    end
    descriptor.id = nextId("nextTargetSerial", "target:")
    descriptor.kind, descriptor.threshold, descriptor.enabled = kind, 65, true
    descriptor.createdAt = now()
    local row = normalizeTarget(descriptor)
    base.maintenanceTargets[#base.maintenanceTargets + 1] = row
    return true, row
end

local function cancelMaintenanceJobs(base, targetId)
    local ids = {}
    for _, job in ipairs(base.jobs or {}) do
        if type(job.target) == "table" and job.target.maintenanceId == targetId then
            ids[#ids + 1] = job.id
        end
    end
    for _, id in ipairs(ids) do
        local stopped, reason = BaseLife.cancelJob(id)
        if stopped ~= true then return false, reason end
    end
    return true
end

function BaseLife.setMaintenanceTargetEnabled(id, enabled)
    local base = activeBase()
    local target = base and findById(base.maintenanceTargets, id) or nil
    if not target then return false, "unknown_maintenance_target" end
    if enabled ~= true then
        local stopped, reason = cancelMaintenanceJobs(base, id)
        if stopped ~= true then return false, reason end
    end
    target.enabled = enabled == true
    return true, target
end

function BaseLife.removeMaintenanceTarget(id)
    local base = activeBase()
    local _, index
    if base then _, index = findById(base.maintenanceTargets, id) end
    if not index then return false, "unknown_maintenance_target" end
    local stopped, reason = cancelMaintenanceJobs(base, id)
    if stopped ~= true then return false, reason end
    table.remove(base.maintenanceTargets, index)
    return true
end

local function workFor(base)
    if not base then return nil end
    if type(base.work) ~= "table" then base.work = emptyWork() end
    return base.work
end

local function workOrderIn(base, id)
    local work = workFor(base)
    return work and findById(work.orders, id) or nil
end

local function workReceiptIn(base, id)
    local work = workFor(base)
    return work and findById(work.receipts, id) or nil
end

local function orderIsTerminal(order)
    return order and (order.state == "completed" or order.state == "cancelled")
end

function receiptIsTerminal(receipt)
    return receipt and (receipt.phase == "delivered" or receipt.phase == "released"
        or receipt.phase == "cancelled")
end

local function pruneWorkRows(work)
    local orderLimit = U().config("workOrderRecordLimit")
    while #work.orders >= orderLimit do
        local removed = false
        for index, order in ipairs(work.orders) do
            local hasOpenReceipt = false
            for _, receipt in ipairs(work.receipts) do
                if receipt.orderId == order.id and (not receiptIsTerminal(receipt)
                    or receipt.markerCleanupPending == true) then
                    hasOpenReceipt = true
                    break
                end
            end
            if orderIsTerminal(order) and not hasOpenReceipt then
                for receiptIndex = #work.receipts, 1, -1 do
                    if work.receipts[receiptIndex].orderId == order.id then
                        table.remove(work.receipts, receiptIndex)
                    end
                end
                table.remove(work.orders, index)
                removed = true
                break
            end
        end
        if not removed then break end
    end
    local receiptLimit = U().config("workRecoveryMaxEntries")
    while #work.receipts >= receiptLimit do
        local removed = false
        for index, receipt in ipairs(work.receipts) do
            if receiptIsTerminal(receipt) and receipt.accounted == true
                and receipt.markerCleanupPending ~= true then
                table.remove(work.receipts, index)
                removed = true
                break
            end
        end
        if not removed then break end
    end
end

local function nextWorkId(work, field, prefix)
    local serial = integer(work[field], 1, 1)
    work[field] = serial + 1
    return prefix .. tostring(serial)
end

local function gatheringZone(base, id)
    local zone = findById(base and base.zones or {}, id)
    if not zone or not BaseLife.GATHER_ZONE_KINDS[zone.kind] then return nil end
    local tiles = (zone.x2 - zone.x1 + 1) * (zone.y2 - zone.y1 + 1)
    if tiles > (U().config("workGatherMaximumTiles")) then return nil end
    local contained = zone.kind == "lumber" and BaseLife.lumberZoneReachable(zone, base.zones)
        or BaseLife.zoneInsideAreaUnion(zone, base.zones)
    if not contained then return nil end
    return zone
end

local function gatheringStorage(base, id)
    local storage = findById(base and base.storages or {}, id)
    if not storage or storage.deposits == false then return nil end
    return storage
end

local function eligibleWorkers(base, source, prefix)
    local workers = normalizeWorkerIds(source)
    if #workers < 1 then return nil, prefix .. "_worker_missing" end
    for _, id in ipairs(workers) do
        local resident = ensure().residents[id]
        if not resident or resident.baseId ~= base.id then
            return nil, prefix .. "_worker_not_resident"
        end
        if BaseLife.RESTRICTIONS[ensure().restrictions[id]] then
            return nil, prefix .. "_worker_restricted"
        end
        local record = SC.Registry and SC.Registry.byId and SC.Registry.byId(id) or nil
        if not record or not record.actor or record.recruited ~= true then
            return nil, prefix .. "_worker_unavailable"
        end
    end
    return workers
end

local function eligibleGatherWorkers(base, source)
    return eligibleWorkers(base, source, "gather")
end

function BaseLife.workOrder(id)
    return workOrderIn(activeBase(), id)
end

function BaseLife.workOrders(includeTerminal)
    local result, work = {}, workFor(activeBase())
    for _, order in ipairs(work and work.orders or {}) do
        if includeTerminal == true or not orderIsTerminal(order) then result[#result + 1] = order end
    end
    return result
end

function BaseLife.workReceipt(id)
    return workReceiptIn(activeBase(), id)
end

function BaseLife.workMarkerOrphan(id)
    if type(document) ~= "table" or SC.Persistence and SC.Persistence.restoreStatus
        and SC.Persistence.restoreStatus() ~= true then return false end
    for _, base in pairs(document.bases or {}) do
        local receipt = findById(base.work and base.work.receipts, id)
        if receipt then return receipt.phase == "cancelled" and receipt.owner == "retired" end
    end
    return true
end

function BaseLife.workReceipts(orderId, includeTerminal, base)
    local result, work = {}, workFor(base or activeBase())
    for _, receipt in ipairs(work and work.receipts or {}) do
        if (orderId == nil or receipt.orderId == orderId)
            and (includeTerminal == true or not receiptIsTerminal(receipt)) then
            result[#result + 1] = receipt
        end
    end
    return result
end

function BaseLife.allocateWorkReceipt(spec)
    local base, current = activeBase(), now()
    if not base then return false, "base_missing" end
    spec = type(spec) == "table" and spec or {}
    local order = workOrderIn(base, spec.orderId)
    if not order or orderIsTerminal(order) then return false, "work_order_unavailable" end
    local work = workFor(base)
    pruneWorkRows(work)
    if #work.receipts >= (U().config("workRecoveryMaxEntries")) then
        return false, "work_recovery_limit"
    end
    local activeForOrder = 0
    for _, receipt in ipairs(work.receipts) do
        if receipt.orderId == order.id and not receiptIsTerminal(receipt) then
            activeForOrder = activeForOrder + 1
        end
    end
    if order.delivered + activeForOrder >= order.requested then
        return false, "gather_quota_reserved"
    end
    local copied = stableCopy(spec, 20, { count = 12288 }) or {}
    -- The per-camp serial restarts when a new camp is founded. Include its
    -- persistent identity so cargo in an unloaded chunk cannot claim a later receipt.
    copied.id = nextWorkId(work, "nextReceiptSerial", "work-receipt:" .. base.id .. ":")
    copied.token = copied.id
    copied.itemType = order.itemType
    if spec.destinationZoneId then
        copied.destinationStorageId = nil
        copied.destinationZoneId = spec.destinationZoneId
        copied.destinationPoint = spec.destinationPoint
    else
        copied.destinationStorageId = spec.destinationStorageId or order.destinationStorageId
        copied.destinationZoneId = nil
        copied.destinationPoint = nil
    end
    copied.phase = "selected"
    copied.owner = "world"
    copied.accounted = false
    copied.detachedProof = false
    copied.markerCleanupPending = false
    copied.markerCleanupAttempts = 0
    copied.markerCleanupNextRetryAt = 0
    copied.attempts = 0
    copied.createdAt, copied.updatedAt = current, current
    local receipt = normalizeWorkReceipt(copied)
    if not receipt then return false, "invalid_work_receipt" end
    work.receipts[#work.receipts + 1] = receipt
    order.updatedAt, order.blocker = current, nil
    bumpWorkConsistencyRevision()
    return true, receipt
end

function BaseLife.retargetWorkReceipt(id, destination)
    local base = activeBase()
    local receipt = workReceiptIn(base, id)
    if not receipt or receiptIsTerminal(receipt) then return false, "unknown_work_receipt" end
    local order = workOrderIn(base, receipt.orderId)
    if type(destination) == "table" and destination.kind == "log_yard" then
        local zone = findById(base.zones, destination.zoneId)
        if not order or order.material ~= "logs" or not zone or zone.kind ~= "log_yard"
            or zone.z ~= destination.z or destination.x < zone.x1
            or destination.x > zone.x2 or destination.y < zone.y1
            or destination.y > zone.y2 then return false, "invalid_gather_destination" end
        receipt.destinationStorageId = nil
        receipt.destinationZoneId = zone.id
        receipt.destinationPoint = { x = destination.x, y = destination.y, z = destination.z }
    else
        local storageId = type(destination) == "table" and destination.id or destination
        local preferred = order and gatheringStorage(base, order.destinationStorageId)
        local alternate = gatheringStorage(base, storageId)
        local category = preferred and preferred.category
            or order and order.material == "logs" and "construction" or nil
        if not alternate or not category or alternate.category ~= category then
            return false, "invalid_gather_destination"
        end
        receipt.destinationStorageId = storageId
        receipt.destinationZoneId, receipt.destinationPoint = nil, nil
    end
    receipt.updatedAt = now()
    bumpWorkConsistencyRevision()
    return true, receipt
end

function BaseLife.removeWorkReceipt(id)
    local base = activeBase()
    local receipt, index
    if base then receipt, index = findById(workFor(base).receipts, id) end
    if not receipt then return false, "unknown_work_receipt" end
    if not receiptIsTerminal(receipt) then return false, "work_receipt_not_terminal" end
    if receipt.markerCleanupPending == true then
        return false, "work_receipt_marker_cleanup_pending"
    end
    table.remove(base.work.receipts, index)
    bumpWorkConsistencyRevision()
    return true
end

function BaseLife.blockGatherOrder(id, reason)
    local order = workOrderIn(activeBase(), id)
    if not order or orderIsTerminal(order) then return false, "unknown_work_order" end
    order.state, order.blocker, order.updatedAt = "blocked",
        cleanText(reason, "gather_blocked", 160), now()
    return true, order
end

local function removeGatherJobs(base, orderId, result, actorId)
    local removed = 0
    for index = #base.jobs, 1, -1 do
        local job = base.jobs[index]
        if job.type == "gather_materials" and type(job.target) == "table"
            and job.target.orderId == orderId
            and (actorId == nil or job.assignedId == actorId) then
            if result ~= nil then
                base.completed[#base.completed + 1] = {
                    id = job.id, type = job.type, actorId = job.assignedId,
                    completedAt = now(), result = cleanText(result, "completed", 96),
                }
                while #base.completed > 24 do table.remove(base.completed, 1) end
            end
            table.remove(base.jobs, index)
            if Lifecycle.jobEvents then
                Lifecycle.jobEvents.endJob(job, result ~= nil and actorId == nil and "completed" or "cancelled")
            end
            removed = removed + 1
        end
    end
    return removed
end

function BaseLife.removeGatherWorkerJobs(orderId, actorId, result)
    local base = activeBase()
    if not base or type(orderId) ~= "string" or type(actorId) ~= "string" then
        return false, "gather_worker_job_context_missing"
    end
    local removed = removeGatherJobs(base, orderId,
        result or "gather_worker_removed", actorId)
    if removed > 0 then bumpWorkConsistencyRevision() end
    return true, removed
end

local function ensureGatherJobs(base, order)
    for _, workerId in ipairs(order.workers) do
        local exists = false
        for _, job in ipairs(base.jobs) do
            if job.type == "gather_materials" and job.assignedId == workerId
                and type(job.target) == "table" and job.target.orderId == order.id then
                exists = true
                break
            end
        end
        if not exists then
            local accepted, reason = BaseLife.enqueueJob({
                type = "gather_materials", priority = 3, assignedId = workerId,
                target = { orderId = order.id },
            })
            if accepted ~= true then return false, reason end
        end
    end
    return true
end

local function interruptGatherWorkers(order, reason)
    for _, workerId in ipairs(order and order.workers or {}) do
        local actor = U().resolveActor(workerId)
        if actor and SC.BaseWork and type(SC.BaseWork.cancel) == "function" then
            SC.Call.checked("base-life", "interrupt-gather-base-work", SC.BaseWork.cancel, actor, reason)
        elseif actor and SC.GatherWork and type(SC.GatherWork.cancelActor) == "function" then
            SC.Call.checked("base-life", "interrupt-gather-task", SC.GatherWork.cancelActor, actor, reason)
        end
    end
end

function BaseLife.createGatherOrder(spec)
    local base, current = activeBase(), now()
    spec = type(spec) == "table" and spec or {}
    if not base then return false, "base_missing" end
    local material = BaseLife.GATHER_MATERIALS[spec.material] and spec.material or nil
    if not material then return false, "unsupported_gather_material" end
    local zone = gatheringZone(base, spec.zoneId)
    if not zone then return false, "invalid_gather_work_zone" end
    local storage = spec.destinationStorageId
        and gatheringStorage(base, spec.destinationStorageId) or nil
    local yard = spec.destinationZoneId
        and findById(base.zones, spec.destinationZoneId) or nil
    if yard and (material ~= "logs" or yard.kind ~= "log_yard") then
        return false, "invalid_gather_destination"
    end
    if not storage and not yard then return false, "invalid_gather_destination" end
    if storage and not BaseLife.resolveContainer(storage) and not yard then
        return false, "destination_storage_unloaded"
    end
    local workers, workerReason = eligibleGatherWorkers(base, spec.workers)
    if not workers then return false, workerReason end
    local work, activeCount = workFor(base), 0
    for _, order in ipairs(work.orders) do
        if not orderIsTerminal(order) then activeCount = activeCount + 1 end
    end
    if activeCount >= (U().config("workMaximumOrders")) then
        return false, "work_order_limit"
    end
    pruneWorkRows(work)
    if #work.orders >= (U().config("workOrderRecordLimit")) then
        return false, "work_order_history_full"
    end
    local enabledDuty = {}
    for _, workerId in ipairs(workers) do
        local resident = ensure().residents[workerId]
        if resident.duty ~= true then
            if spec.enableDuty ~= true then return false, "gather_worker_off_duty" end
            resident.duty = true
            enabledDuty[#enabledDuty + 1] = workerId
        end
    end
    local order = normalizeWorkOrder({
        id = nextWorkId(work, "nextOrderSerial", "work-order:"),
        operation = "gather", material = material,
        zoneId = zone.id, destinationStorageId = storage and storage.id or nil,
        destinationZoneId = yard and yard.id or nil,
        requested = integer(spec.requested, 12, 1, 100), delivered = 0,
        workers = workers, state = "running", createdAt = current, updatedAt = current,
    })
    work.orders[#work.orders + 1] = order
    local jobsReady, jobsReason = ensureGatherJobs(base, order)
    if not jobsReady then
        removeGatherJobs(base, order.id)
        table.remove(work.orders, #work.orders)
        for _, workerId in ipairs(enabledDuty) do ensure().residents[workerId].duty = false end
        return false, jobsReason
    end
    BaseLife.noteHistory("gather_order_started", {
        orderId = order.id, material = material, requested = order.requested,
        zoneId = zone.id, destinationStorageId = storage.id,
    })
    bumpWorkConsistencyRevision()
    return true, order, enabledDuty
end

function BaseLife.pauseGatherOrder(id, reason)
    local base, order = activeBase(), workOrderIn(activeBase(), id)
    if not order or orderIsTerminal(order) then return false, "unknown_work_order" end
    if SC.WorkTransport and type(SC.WorkTransport.pauseOrder) == "function" then
        SC.WorkTransport.pauseOrder(id, reason or "gather_paused")
    end
    interruptGatherWorkers(order, reason or "gather_paused")
    order.state, order.blocker, order.updatedAt = "paused",
        cleanText(reason, "gather_paused", 160), now()
    for _, job in ipairs(base.jobs) do
        if job.type == "gather_materials" and type(job.target) == "table"
            and job.target.orderId == id then
            job.state, job.reservedBy, job.leaseUntil = "pending", nil, 0
            if Lifecycle.jobEvents then Lifecycle.jobEvents.endJob(job, "cancelled") end
        end
    end
    return true, order
end

function BaseLife.resumeGatherOrder(id)
    local base, order = activeBase(), workOrderIn(activeBase(), id)
    if not order or orderIsTerminal(order) then return false, "unknown_work_order" end
    if type(order.workers) ~= "table" or #order.workers < 1 then
        order.state, order.blocker, order.updatedAt = "paused", "gather_worker_missing", now()
        return false, "gather_worker_missing"
    end
    order.state, order.blocker, order.updatedAt = "running", nil, now()
    local ready, reason = ensureGatherJobs(base, order)
    if not ready then
        order.state, order.blocker = "blocked", cleanText(reason, "job_restore_failed", 160)
        return false, reason
    end
    if SC.GatherWork and type(SC.GatherWork.retryOrder) == "function" then
        SC.GatherWork.retryOrder(id)
    end
    return true, order
end

function BaseLife.retryGatherOrder(id)
    local order = workOrderIn(activeBase(), id)
    if not order then return false, "unknown_work_order" end
    if orderIsTerminal(order) then
        if not SC.WorkTransport or type(SC.WorkTransport.retryCleanup) ~= "function" then
            return false, "work_cleanup_retry_unavailable"
        end
        -- A terminal order is immutable accounting history. Only re-arm its
        -- marker cleanup; never recreate jobs, change delivery totals, or turn
        -- completed/cancelled work back into a running order.
        return SC.WorkTransport.retryCleanup(id)
    end
    if SC.WorkTransport and type(SC.WorkTransport.retryOrder) == "function" then
        local ready, reason = SC.WorkTransport.retryOrder(id)
        if ready ~= true then return false, reason end
    end
    return BaseLife.resumeGatherOrder(id)
end

function BaseLife.changeGatherDestination(id, storageId)
    local base, order = activeBase(), workOrderIn(activeBase(), id)
    if not order or orderIsTerminal(order) then return false, "unknown_work_order" end
    local storage = gatheringStorage(base, storageId)
    if not storage then return false, "invalid_gather_destination" end
    if not BaseLife.resolveContainer(storage) then return false, "destination_storage_unloaded" end
    interruptGatherWorkers(order, "gather_destination_changed")
    order.destinationStorageId, order.destinationZoneId = storage.id, nil
    order.updatedAt, order.blocker = now(), nil
    for _, receipt in ipairs(workFor(base).receipts) do
        if receipt.orderId == id and not receiptIsTerminal(receipt) then
            receipt.destinationStorageId = storage.id
            receipt.destinationZoneId, receipt.destinationPoint = nil, nil
            receipt.updatedAt = now()
        end
    end
    bumpWorkConsistencyRevision()
    return true, order
end

function BaseLife.addGatherWorker(id, actorId)
    local base, order = activeBase(), workOrderIn(activeBase(), id)
    if not order or orderIsTerminal(order) then return false, "unknown_work_order" end
    if #order.workers >= (U().config("workMaximumWorkersPerOrder")) then
        return false, "gather_worker_limit"
    end
    for _, workerId in ipairs(order.workers) do
        if workerId == actorId then return true, order end
    end
    local workers, reason = eligibleGatherWorkers(base, { actorId })
    if not workers then return false, reason end
    order.workers[#order.workers + 1] = actorId
    local wasOnDuty = ensure().residents[actorId].duty == true
    ensure().residents[actorId].duty = true
    local ready, jobReason = ensureGatherJobs(base, order)
    if not ready then
        table.remove(order.workers, #order.workers)
        ensure().residents[actorId].duty = wasOnDuty
        return false, jobReason
    end
    order.updatedAt = now()
    bumpWorkConsistencyRevision()
    return true, order
end

function BaseLife.cancelGatherOrder(id)
    local base, order = activeBase(), workOrderIn(activeBase(), id)
    if not order or orderIsTerminal(order) then return false, "unknown_work_order" end
    if SC.WorkTransport and type(SC.WorkTransport.cancelOrder) == "function" then
        SC.WorkTransport.cancelOrder(id, "gather_cancelled")
    end
    interruptGatherWorkers(order, "gather_cancelled")
    order.state, order.blocker, order.updatedAt = "cancelled", nil, now()
    removeGatherJobs(base, id)
    BaseLife.noteHistory("gather_order_cancelled", {
        orderId = id, material = order.material, delivered = order.delivered,
    })
    bumpWorkConsistencyRevision()
    return true, order
end

function BaseLife.releaseGatherCargo(orderId, actorId)
    if not SC.WorkTransport or type(SC.WorkTransport.releaseCarriedCargo) ~= "function" then
        return false, "work_transport_unavailable"
    end
    return SC.WorkTransport.releaseCarriedCargo(orderId, actorId)
end

function BaseLife.accountGatherDelivery(orderId, receiptId)
    local base, order = activeBase(), workOrderIn(activeBase(), orderId)
    local receipt = workReceiptIn(base, receiptId)
    if not order or not receipt or receipt.orderId ~= orderId then
        return false, "work_receipt_mismatch"
    end
    if receipt.accounted == true then return true, order, "already_accounted" end
    if receipt.phase ~= "delivered" or receipt.owner ~= "destination" then
        return false, "work_delivery_unverified"
    end
    receipt.accounted, receipt.updatedAt = true, now()
    order.delivered = math.min(order.requested, order.delivered + 1)
    order.updatedAt, order.blocker = now(), nil
    if order.delivered >= order.requested then
        order.state, order.completedAt = "completed", now()
        removeGatherJobs(base, orderId, "gathered")
        BaseLife.noteHistory("gather_order_completed", {
            orderId = order.id, material = order.material, delivered = order.delivered,
        })
    elseif order.state == "blocked" then
        order.state = "running"
    end
    bumpWorkConsistencyRevision()
    return true, order, "delivery_accounted"
end

-- Persistent ownership for farm supplies and native harvest output. Farm work
-- is continuous rather than an order, so it has its own small receipt ledger.
local function farmFor(base)
    if not base then return nil end
    if type(base.farm) ~= "table" then base.farm = emptyFarm() end
    return base.farm
end

local function farmReceiptTerminal(receipt)
    return receipt and (receipt.phase == "returned" or receipt.phase == "delivered"
        or receipt.phase == "consumed")
end

function BaseLife.animalDocument()
    local farm = farmFor(activeBase())
    if not farm then return nil end
    if farm.animals == nil then farm.animals = { version = 1, zones = {} } end
    local document = farm.animals
    if type(document) ~= "table" or document.version ~= 1
        or type(document.zones) ~= "table" then return nil, "animal_document_unsupported" end
    return document
end

local function retireAnimalReceipt(base, receipt)
    if receipt.phase~="returned" and receipt.phase~="delivered" and receipt.phase~="consumed" then return end
    for _,job in ipairs(base.jobs or {}) do
        local target = job.target
        if target and target.milkReceiptId==receipt.id and receipt.phase~="consumed" then
            target.milkReceiptId=nil
        elseif target and target.eggReceiptId==receipt.id and receipt.phase~="returned" then
            -- Another farmer can allocate a receipt before this job's next tick.
            -- Keep proof that the selected egg has already been settled.
            target.eggReceiptId, target.eggFinished = nil, true
        end
    end
end

function BaseLife.allocateFarmReceipt(spec)
    local base, current = activeBase(), now()
    spec = type(spec) == "table" and spec or {}
    if not base then return false, "base_missing" end
    local farm = farmFor(base)
    local limit = U().config("farmReceiptLimit")
    for index = #farm.receipts, 1, -1 do
        if farmReceiptTerminal(farm.receipts[index]) then
            -- A safely returned empty milking bucket can leave a retrying job.
            -- Retire its pointer while the terminal receipt still proves the
            -- return; missing or ambiguous cargo remains unreconciled.
            retireAnimalReceipt(base,farm.receipts[index])
            table.remove(farm.receipts, index)
        end
    end
    if #farm.receipts >= limit then return false, "farm_receipt_limit" end
    local copied = stableCopy(spec, 5, { count = 96 }) or {}
    copied.id = nextWorkId(farm, "nextReceiptSerial", "farm-receipt:" .. base.id .. ":")
    copied.phase = copied.phase or (copied.kind == "output" and "carried" or "borrowed")
    copied.createdAt, copied.updatedAt = current, current
    local receipt = normalizeFarmReceipt(copied)
    if not receipt then return false, "invalid_farm_receipt" end
    farm.receipts[#farm.receipts + 1] = receipt
    bumpWorkConsistencyRevision()
    return true, receipt
end

function BaseLife.farmReceipt(id)
    local farm = farmFor(activeBase())
    return farm and findById(farm.receipts, id) or nil
end

function BaseLife.farmReceiptLive(id)
    if type(document) ~= "table" or SC.Persistence and SC.Persistence.restoreStatus
        and SC.Persistence.restoreStatus() ~= true then return nil end
    for _, base in pairs(document.bases or {}) do
        local receipt = findById(base.farm and base.farm.receipts, id)
        if receipt then return not farmReceiptTerminal(receipt) end
    end
    return false
end

function BaseLife.farmReceipts(jobId, includeTerminal)
    local result, farm = {}, farmFor(activeBase())
    for _, receipt in ipairs(farm and farm.receipts or {}) do
        if (jobId == nil or receipt.jobId == jobId)
            and (includeTerminal == true or not farmReceiptTerminal(receipt)) then
            result[#result + 1] = receipt
        end
    end
    return result
end

function BaseLife.hasFarmJobReceipt(jobId, base, actorId)
    if type(jobId) ~= "string" then return false end
    local farm = farmFor(base or activeBase())
    for _, receipt in ipairs(farm and farm.receipts or {}) do
        if receipt.jobId == jobId and (actorId == nil or receipt.actorId == actorId)
            and not farmReceiptTerminal(receipt) then return true end
    end
    return false
end

function BaseLife.farmRecoveryCursor(value)
    local farm = farmFor(activeBase())
    if not farm then return 1 end
    if value ~= nil then farm.recoveryCursor = integer(value, 1, 1, 999999) end
    return farm.recoveryCursor
end

function BaseLife.updateFarmReceipt(id, fields)
    local receipt = BaseLife.farmReceipt(id)
    if not receipt or type(fields) ~= "table" then return false, "unknown_farm_receipt" end
    local milk=fields.milk~=nil and normalizeMilkReceipt(fields.milk) or nil
    if fields.milk~=nil and not milk then return false,"invalid_milk_receipt" end
    local wool=fields.wool~=nil and normalizeWoolReceipt(fields.wool) or nil
    if fields.wool~=nil and (not wool or receipt.itemType~="Base.WoolRaw"
        or receipt.kind~="output" or receipt.nativeId==nil or receipt.milk~=nil) then
        return false,"invalid_wool_receipt"
    end
    if fields.kind~=nil and (fields.kind~="output" or not (milk or receipt.milk)) then
        return false,"invalid_farm_kind_change"
    end
    if fields.phase ~= nil then
        if not FARM_RECEIPT_PHASES[fields.phase] then return false, "invalid_farm_phase" end
        receipt.phase = fields.phase
    end
    if fields.blocker ~= nil then
        receipt.blocker = fields.blocker ~= false and cleanText(fields.blocker, "blocked", 160) or nil
    end
    if fields.destinationCategory ~= nil then
        if not BaseLife.STORAGE_CATEGORIES[fields.destinationCategory] then
            return false, "invalid_storage_category"
        end
        receipt.destinationCategory = fields.destinationCategory
    end
    if milk then receipt.milk=milk end
    if wool then receipt.wool=wool end
    if fields.kind~=nil then
        receipt.kind="output" -- The same borrowed container now carries verified milk.
    end
    receipt.updatedAt = now()
    bumpWorkConsistencyRevision()
    return true, receipt
end

function BaseLife.removeFarmReceipt(id)
    local farm = farmFor(activeBase())
    local receipt, index
    if farm then receipt, index = findById(farm.receipts, id) end
    if not receipt then return false, "unknown_farm_receipt" end
    if not farmReceiptTerminal(receipt) then return false, "farm_receipt_not_terminal" end
    retireAnimalReceipt(activeBase(),receipt)
    table.remove(farm.receipts, index)
    bumpWorkConsistencyRevision()
    return true
end

-- ---------------------------------------------------------------------------
-- Production orders (fell trees, saw planks, dig graves, bury the dead).
-- They share base jobs, worker rules and caps with gathering, but live in a
-- separate versioned document: gathering receipts stay single-material and
-- untouched, and production evidence is re-proved from the world each time.
-- ---------------------------------------------------------------------------

local function productionFor(base)
    if not base then return nil end
    if type(base.production) ~= "table" then base.production = emptyProduction() end
    return base.production
end

local function productionOrderIn(base, id)
    local production = productionFor(base)
    return production and findById(production.orders, id) or nil
end

-- Zone kinds that may lie in the bounded reach band around the camp.
BaseLife.REACH_ZONE_KINDS = { lumber = true, log_yard = true, farm = true, fishing = true,
    burial = true, pyre = true }

local function productionZone(base, schema, id)
    local zone = findById(base and base.zones or {}, id)
    if not zone or type(schema.zoneKinds) ~= "table" or not schema.zoneKinds[zone.kind] then
        return nil, "invalid_production_zone"
    end
    local tiles = (zone.x2 - zone.x1 + 1) * (zone.y2 - zone.y1 + 1)
    local limitKey = zone.kind == "burial" and "productionBurialMaximumTiles"
        or zone.kind == "pyre" and "productionPyreMaximumTiles"
        or zone.kind == "farm" and "farmMaximumTiles"
        or "productionLumberMaximumTiles"
    if tiles > U().config(limitKey) then return nil, "production_zone_too_large" end
    if BaseLife.REACH_ZONE_KINDS[zone.kind] then
        if not BaseLife.lumberZoneReachable(zone, base.zones) then
            return nil, zone.kind == "lumber" and "lumber_zone_out_of_reach"
                or "production_zone_out_of_reach"
        end
    elseif not BaseLife.zoneInsideAreaUnion(zone, base.zones) then
        return nil, "production_zone_outside_camp"
    end
    return zone
end

-- Tree-felling is the one production family whose marked areas are a pool,
-- rather than a semantic destination such as one particular graveyard or
-- pyre.  Keep explicit ids valid for old saves and callers, but let a newly
-- created order choose from every valid Lumber area when no id is supplied.
local function automaticProductionZone(base, schema, operation)
    local candidates = {}
    for _, row in ipairs(base and base.zones or {}) do
        local zone = productionZone(base, schema, row.id)
        if zone then candidates[#candidates + 1] = zone end
    end
    table.sort(candidates, function(a, b) return tostring(a.id) < tostring(b.id) end)
    if #candidates == 0 then return nil, "invalid_production_zone" end

    local production = productionFor(base)
    if SC.Production and type(SC.Production.selectProductionZone) == "function" then
        local ok, selected = pcall(SC.Production.selectProductionZone, operation,
            candidates, production and production.orders or {})
        if ok and type(selected) == "table" then
            for _, candidate in ipairs(candidates) do
                if candidate.id == selected.id then return candidate end
            end
        end
    end

    -- The world-aware selector is optional during early module startup.  Its
    -- fallback still distributes orders deterministically by outstanding work
    -- instead of pinning every order to the first saved zone.
    local commitments = {}
    for _, order in ipairs(production and production.orders or {}) do
        if order.operation == operation and not orderIsTerminal(order) then
            commitments[order.zoneId] = (commitments[order.zoneId] or 0)
                + math.max(0, (tonumber(order.requested) or 0)
                    - (tonumber(order.completed) or 0))
        end
    end
    local selected, selectedLoad
    for _, candidate in ipairs(candidates) do
        local load = commitments[candidate.id] or 0
        if selected == nil or load < selectedLoad then
            selected, selectedLoad = candidate, load
        end
    end
    return selected
end

-- Work may continue in the reach band outside camp when tied to a validated
-- parking area, lumber area, burial ground or pyre. Body collection can also
-- use lumber areas when its order explicitly allows that source.
function BaseLife.jobAllowsWorkReach(job)
    if type(job) ~= "table" or type(job.target) ~= "table" then return false end
    local base = activeBase()
    local order
    local policy = SC.CampJobs.definition(job.type)
    local reach = policy.reach
    if reach == "trapSite" then
        return BaseLife.isTrapSite(job.target) and BaseLife.withinWorkReach(job.target)
    elseif reach == "point" then
        return BaseLife.withinWorkReach(job.target)
    elseif reach == "logYard" then
        local target = job.target
        return SC.LogYard and SC.LogYard.tile(target.x, target.y, target.z) ~= nil
    elseif reach == "generator" then
        local target = job.target
        return type(target.objectId) == "string"
            and BaseLife.withinWorkReach(target)
    elseif reach == "roadVehicle" then
        local target = job.target
        local vehicleId = tonumber(target.vehicleId)
        return vehicleId ~= nil and vehicleId >= 0 and vehicleId % 1 == 0
            and tonumber(target.z) == 0 and BaseLife.withinWorkReach(target)
    elseif reach == "parking" then
        local target = job.target
        local zone = findById(base and base.zones or {}, target.zoneId)
        local x, y, z = tonumber(target.x), tonumber(target.y), tonumber(target.z)
        local vehicleId = tonumber(target.vehicleId)
        return zone ~= nil and zone.kind == "parking"
            and BaseLife.parkingZoneValid(zone, base.zones) == true
            and vehicleId ~= nil and vehicleId >= 0
            and vehicleId % 1 == 0 and x ~= nil and y ~= nil
            and z == zone.z and x >= zone.x1 and x <= zone.x2
            and y >= zone.y1 and y <= zone.y2
    elseif reach == "farm" then
        if job.target.animal == true then
            return SC.AnimalWork and SC.AnimalWork.allowsWorkReach(job) == true
        end
        local zone = findById(base and base.zones or {}, job.target.zoneId)
        return zone ~= nil and zone.kind == "farm"
            and not BaseLife.zoneInsideAreaUnion(zone, base.zones)
            and BaseLife.workZoneReachable(zone, base.zones)
    elseif policy.orderFamily == "production" then order = productionOrderIn(base, job.target.orderId)
    elseif policy.orderFamily == "gather" then order = workOrderIn(base, job.target.orderId) end
    if not order then return false end
    if policy.orderFamily == "production" and order.operation == "collect_bodies"
        and type(order.settings) == "table" and order.settings.fromLumber == true then
        return true
    end
    if (order.sourceZoneId or order.destinationZoneId) and base then
        local yard = findById(base.zones, order.sourceZoneId or order.destinationZoneId)
        if yard and yard.kind == "log_yard"
            and BaseLife.workZoneReachable(yard, base.zones) then return true end
    end
    local zone = findById(base and base.zones or {}, order.zoneId)
    if zone == nil or BaseLife.REACH_ZONE_KINDS[zone.kind] ~= true then return false end
    return zone.kind == "lumber" or not BaseLife.zoneInsideAreaUnion(zone, base.zones)
end

local function pruneProductionRows(production, base)
    local limit = U().config("productionOrderRecordLimit")
    while #production.orders >= limit do
        local removed = false
        for index, order in ipairs(production.orders) do
            local returningTools = false
            for _, job in ipairs(base.jobs) do
                if job.type == "production" and type(job.target) == "table"
                    and job.target.orderId == order.id
                    and type(job.target.productionTools) == "table" then
                    returningTools = true
                    break
                end
            end
            if orderIsTerminal(order) and not returningTools then
                table.remove(production.orders, index)
                removed = true
                break
            end
        end
        if not removed then break end
    end
end

local function removeProductionJobs(base, orderId, result, actorId)
    local removed = 0
    for index = #base.jobs, 1, -1 do
        local job = base.jobs[index]
        if job.type == "production" and type(job.target) == "table"
            and job.target.orderId == orderId
            and (actorId == nil or job.assignedId == actorId) then
            if type(job.target.productionTools) == "table" then
                -- A cancelled order can relinquish work while its exact tools
                -- still need a physical return after the worker resumes duty.
                job.target.toolReturnOnly = true
                job.state, job.reservedBy, job.leaseUntil = "pending", nil, 0
                job.blocker = "production_tool_return_pending"
            else
              if result ~= nil then
                base.completed[#base.completed + 1] = {
                    id = job.id, type = job.type, actorId = job.assignedId,
                    completedAt = now(), result = cleanText(result, "completed", 96),
                }
                while #base.completed > 24 do table.remove(base.completed, 1) end
              end
              table.remove(base.jobs, index)
              removed = removed + 1
            end
            if Lifecycle.jobEvents then Lifecycle.jobEvents.endJob(job, result ~= nil and "completed" or "cancelled") end
        end
    end
    return removed
end

local function ensureProductionJobs(base, order)
    for _, workerId in ipairs(order.workers) do
        local exists = false
        for _, job in ipairs(base.jobs) do
            if job.type == "production" and job.assignedId == workerId
                and type(job.target) == "table" and job.target.orderId == order.id then
                exists = true
                break
            end
        end
        if not exists then
            local accepted, reason = BaseLife.enqueueJob({
                type = "production", priority = 3, assignedId = workerId,
                target = { orderId = order.id },
            })
            if accepted ~= true then return false, reason end
        end
    end
    return true
end

local function releaseBlockedProductionJobs(base, orderId)
    for _, job in ipairs(base.jobs) do
        if job.type == "production" and type(job.target) == "table"
            and job.target.orderId == orderId and job.state == "blocked" then
            job.state, job.retryAt, job.blocker = "pending", 0, nil
        end
    end
end

local function interruptProductionWorkers(order, reason)
    for _, workerId in ipairs(order and order.workers or {}) do
        local actor = U().resolveActor(workerId)
        if actor and SC.BaseWork and type(SC.BaseWork.cancel) == "function" then
            local called, cancelled, cancelReason = pcall(SC.BaseWork.cancel, actor, reason)
            if not called or cancelled ~= true then
                return false, cancelReason or cancelled or "production_interrupt_failed"
            end
        elseif actor and SC.Production and type(SC.Production.cancelActor) == "function" then
            local called, cancelled, cancelReason = pcall(SC.Production.cancelActor, actor, reason)
            if not called or cancelled ~= true then
                return false, cancelReason or cancelled or "production_interrupt_failed"
            end
        end
    end
    return true
end

local function forgetProductionRuntime(order)
    if SC.Production and type(SC.Production.forgetOrder) == "function" then
        pcall(SC.Production.forgetOrder, order.id, order.workers)
    end
end

function BaseLife.productionOrder(id)
    return productionOrderIn(activeBase(), id)
end

-- `nil` means the base document has not been restored yet; callers must keep
-- existing cargo claims until an authoritative roster is available.
function BaseLife.productionOrderLive(id)
    if type(document) ~= "table" then return nil end
    if SC.Persistence and type(SC.Persistence.restoreStatus) == "function"
        and SC.Persistence.restoreStatus() ~= true then return nil end
    for _, base in pairs(document.bases or {}) do
        local order = productionOrderIn(base, id)
        if order then return not orderIsTerminal(order) end
    end
    return false
end

-- A marked supply may turn up on a corpse or in a previously unloaded stove.
-- Its saved token survives native item-ID changes during actor reconstruction.
function BaseLife.chefSupplyReserved(data)
    local token = data.SC_ChefSupplyReceipt
    if token == nil then return false end
    if type(document) ~= "table" or SC.Persistence and SC.Persistence.restoreStatus
        and SC.Persistence.restoreStatus() ~= true then return true end
    local jobId = type(token) == "string" and token:match("^(.*):%d+$")
    for _, base in pairs(document.bases or {}) do
        local job = jobId and findById(base.jobs, jobId)
        if job and job.type == "cook" and job.state ~= "cancelled" and job.state ~= "completed" then
            local supplies = job.target and job.target.chefSupplies
            for _, receipt in ipairs(type(supplies) == "table" and supplies or {}) do
                if type(receipt) == "table" and receipt.token == token then return true end
            end
        end
    end
    data.SC_ChefSupplyReceipt = nil
    return false
end

function BaseLife.productionOrders(includeTerminal)
    local result, production = {}, productionFor(activeBase())
    for _, order in ipairs(production and production.orders or {}) do
        if includeTerminal == true or not orderIsTerminal(order) then
            result[#result + 1] = order
        end
    end
    return result
end

function BaseLife.productionCounters()
    local production = productionFor(activeBase())
    local result = emptyProductionCounters()
    for _, key in ipairs(BaseLife.PRODUCTION_COUNTERS) do
        result[key] = production and integer(production.counters[key], 0, 0, 999999) or 0
    end
    return result
end

local function residentPresent(id, needRecord)
    local isGone = SC.BaseWork and SC.Lifecycle and SC.Lifecycle.isGone
    if type(isGone) == "function" then
        local gone, record = isGone(id)
        return not gone, record
    end
    -- Before the camp-work modules load, keep saved rows and use any known name.
    if needRecord and SC.Registry and type(SC.Registry.byId) == "function" then
        local ok, record = pcall(SC.Registry.byId, id)
        if ok then return true, record end
    end
    return true
end

function BaseLife.campSnapshot()
    local base = activeBase()
    if not base then return nil end
    local core = base.core
    local areas, residents = {}, {}
    for _, zone in ipairs(base.zones) do
        if zone.kind == "area" then
            areas[#areas + 1] = { x1 = zone.x1, y1 = zone.y1, x2 = zone.x2, y2 = zone.y2, z = zone.z }
        end
    end
    for id, resident in pairs(ensure().residents) do
        if resident.baseId == base.id and residentPresent(id) then
            residents[#residents + 1] = { companion = id, role = resident.role, onDuty = resident.duty == true }
        end
    end
    table.sort(residents, function(left, right) return left.companion < right.companion end)
    return {
        id = base.id,
        active = true,
        center = { x = core.x, y = core.y, z = core.z },
        areas = areas,
        residents = residents,
        outdoorWorkAllowed = not BaseLife.outdoorNightRestricted(),
    }
end

function BaseLife.hasDutyAngler()
    local base = activeBase()
    if not base then return false end
    for id, resident in pairs(ensure().residents) do
        if resident.baseId == base.id and resident.role == "angler" and resident.duty == true
            and residentPresent(id) then return true end
    end
    return false
end

function BaseLife.dutyResidentIds()
    local base, result = activeBase(), {}
    if not base then return result end
    for id, resident in pairs(ensure().residents) do
        if resident.baseId == base.id and resident.duty == true and residentPresent(id) then
            result[#result + 1] = id
        end
    end
    table.sort(result)
    while #result > 16 do table.remove(result) end
    return result
end

function BaseLife.createProductionOrder(spec)
    local base, current = activeBase(), now()
    spec = type(spec) == "table" and spec or {}
    if not base then return false, "base_missing" end
    local schema = type(spec.operation) == "string"
        and BaseLife.PRODUCTION_OPERATIONS[spec.operation] or nil
    if not schema then return false, "unsupported_production_operation" end
    local zone
    if schema.zoneKinds ~= nil then
        local zoneReason
        if spec.operation == "fell_trees" and spec.zoneId == nil then
            zone, zoneReason = automaticProductionZone(base, schema, spec.operation)
        else
            zone, zoneReason = productionZone(base, schema, spec.zoneId)
        end
        if not zone then return false, zoneReason end
    end
    local settings = normalizeProductionSettings(schema, spec.settings)
    if spec.operation == "collect_bodies" and settings.fromCamp ~= true
        and settings.fromLumber ~= true then
        return false, "collect_sources_missing"
    end
    -- Burning happens only on a pyre that passes the fire-safety check now.
    if zone and zone.kind == "pyre" and SC.Production
        and type(SC.Production.validatePyreZone) == "function" then
        local safe, unsafeReason = SC.Production.validatePyreZone(zone)
        if safe ~= true then return false, "pyre_unsafe:" .. tostring(unsafeReason) end
    end
    local sourceStorage, sourceYard, destinationStorage, destinationYard
    if schema.source == true then
        sourceStorage = spec.sourceStorageId
            and findById(base.storages, spec.sourceStorageId) or nil
        sourceYard = spec.sourceZoneId and findById(base.zones, spec.sourceZoneId) or nil
        if sourceYard and (spec.operation ~= "saw_planks"
            or sourceYard.kind ~= "log_yard") then
            return false, "invalid_production_source"
        end
        if not sourceYard and not BaseLife.withdrawable(sourceStorage) then
            return false, "invalid_production_source"
        end
        if sourceStorage and not BaseLife.resolveContainer(sourceStorage) and not sourceYard then
            return false, "production_source_unloaded"
        end
    end
    local needsDestination = schema.destination == true
        or (schema.destination == "optional" and settings.haulLogs == true)
    if spec.operation == "fell_trees" and spec.destinationZoneId then
        destinationYard = findById(base.zones, spec.destinationZoneId)
        if not destinationYard or destinationYard.kind ~= "log_yard" then
            return false, "invalid_production_destination"
        end
    end
    if needsDestination then
        destinationStorage = spec.destinationStorageId
            and gatheringStorage(base, spec.destinationStorageId) or nil
        if not destinationStorage and not destinationYard then
            return false, "invalid_production_destination"
        end
        if destinationStorage and not BaseLife.resolveContainer(destinationStorage)
            and not destinationYard then
            return false, "destination_storage_unloaded"
        end
    end
    if sourceStorage and destinationStorage and sourceStorage.id == destinationStorage.id then
        return false, "production_storage_conflict"
    end
    local workers, workerReason = eligibleWorkers(base, spec.workers, "production")
    if not workers then return false, workerReason end
    local production, activeCount = productionFor(base), 0
    for _, order in ipairs(production.orders) do
        if not orderIsTerminal(order) then activeCount = activeCount + 1 end
    end
    if activeCount >= (U().config("productionMaximumOrders")) then
        return false, "production_order_limit"
    end
    pruneProductionRows(production, base)
    if #production.orders >= (U().config("productionOrderRecordLimit")) then
        return false, "production_order_history_full"
    end
    for _, workerId in ipairs(workers) do
        if ensure().residents[workerId].duty ~= true and spec.enableDuty ~= true then
            return false, "production_worker_off_duty"
        end
    end
    local serial = integer(production.nextOrderSerial, 1, 1)
    local order = normalizeProductionOrder({
        id = "production-order:" .. base.id .. ":" .. tostring(serial), operation = spec.operation,
        zoneId = zone and zone.id or nil,
        sourceStorageId = sourceStorage and sourceStorage.id or nil,
        sourceZoneId = sourceYard and sourceYard.id or nil,
        destinationStorageId = destinationStorage and destinationStorage.id or nil,
        destinationZoneId = destinationYard and destinationYard.id or nil,
        requested = spec.requested, completed = 0, workers = workers, state = "running",
        settings = settings, createdAt = current, updatedAt = current,
    })
    if not order then return false, "invalid_production_order" end
    local enabledDuty = {}
    for _, workerId in ipairs(workers) do
        local resident = ensure().residents[workerId]
        if resident.duty ~= true then
            resident.duty = true
            enabledDuty[#enabledDuty + 1] = workerId
        end
    end
    production.nextOrderSerial = serial + 1
    production.orders[#production.orders + 1] = order
    local jobsReady, jobsReason = ensureProductionJobs(base, order)
    if not jobsReady then
        removeProductionJobs(base, order.id)
        table.remove(production.orders, #production.orders)
        for _, workerId in ipairs(enabledDuty) do ensure().residents[workerId].duty = false end
        return false, jobsReason
    end
    BaseLife.noteHistory("production_order_started", {
        orderId = order.id, operation = order.operation, requested = order.requested,
        zoneId = order.zoneId,
    })
    bumpWorkConsistencyRevision()
    return true, order, enabledDuty
end

local function autonomousStorage(base, category, withdrawal, exclude)
    for _, storage in ipairs(base.storages or {}) do
        if storage.id ~= exclude and (category == nil or storage.category == category)
            and (withdrawal ~= true or BaseLife.withdrawable(storage))
            and (withdrawal == true or storage.deposits ~= false and not preservationStorage(storage))
            and BaseLife.resolveContainer(storage) then
            return storage
        end
    end
    return nil
end

-- Logs are heavy. Treat a marked container as full for automatic logging when
-- another log will not fit, and try the next marked destination instead.
local function autonomousLogStorage(base, actorId)
    local actorRecord = SC.Registry and SC.Registry.byId
        and SC.Registry.byId(actorId) or nil
    local actor = actorRecord and actorRecord.actor or nil
    for _, category in ipairs({ "construction", "general", "output" }) do
        for _, storage in ipairs(base.storages or {}) do
            if storage.category == category and storage.deposits ~= false then
                local container = BaseLife.resolveContainer(storage)
                if container then
                    local log
                    for _, item in ipairs(U().inventoryItems(container, 128)) do
                        if U().itemType(item) == "Base.Log" then log = item break end
                    end
                    -- Use a real stored log when available. Base.Log weighs 9
                    -- in the base game; the haul action checks the actual item.
                    if log then
                        if U().containerHasRoom(container, actor, log) == true then
                            return storage
                        end
                    else
                        local free, freeOk = U().call(container, "getFreeCapacity", actor)
                        if not freeOk or type(free) ~= "number" then
                            local used, usedOk = U().call(container, "getCapacityWeight")
                            local capacity, capacityOk = U().call(
                                container, "getEffectiveCapacity", actor)
                            free = usedOk and capacityOk and type(used) == "number"
                                and type(capacity) == "number" and capacity - used or nil
                        end
                        if type(free) == "number" and free >= 9 then
                            return storage
                        end
                    end
                end
            end
        end
    end
    return nil
end

local function autonomousBodyWaiting(base)
    local zones = {}
    for _, zone in ipairs(base.zones or {}) do
        if zone.kind == "area" or zone.kind == "lumber"
            or zone.kind == "burial" then
            zones[#zones + 1] = zone
        end
    end
    if #zones == 0 then return false end
    local scan = autonomousBodyScan
    if not scan or scan.baseId ~= base.id or scan.zoneCount ~= #zones
        or not zones[scan.index] or scan.zoneId ~= zones[scan.index].id then
        scan = { baseId = base.id, zoneCount = #zones, index = 1,
            zoneId = zones[1].id, x = zones[1].x1, y = zones[1].y1 }
        autonomousBodyScan = scan
    end
    -- This audit runs once per ten maintenance pulses. A 32-square slice can
    -- take many minutes to reach a body at the far edge of a normal camp.
    -- Keep the work bounded, but cover most of a default camp each pass.
    for _ = 1, 512 do
        local zone = zones[scan.index]
        if not zone then return false end
        local square = U().gridSquare(scan.x, scan.y, zone.z)
        local found = false
        U().squareStaticMovingObjects(square, function(object)
            if U().instanceOf(object, "IsoDeadBody") then
                local fake = select(1, U().call(object, "isFakeDead"))
                local animal = select(1, U().call(object, "isAnimal"))
                if fake ~= true and animal ~= true then found = true end
            end
        end, 16)
        scan.x = scan.x + 1
        if scan.x > zone.x2 then scan.x, scan.y = zone.x1, scan.y + 1 end
        if scan.y > zone.y2 then
            scan.index = scan.index % #zones + 1
            scan.zoneId = zones[scan.index].id
            scan.x, scan.y = zones[scan.index].x1, zones[scan.index].y1
        end
        if found then
            autonomousBodyUrgencyBaseId = base.id
            autonomousBodyUrgencyUntil = now() + 30000
            return true
        end
    end
    return false
end

local function autonomousTreeWaiting(base)
    local zones = {}
    for _, zone in ipairs(base.zones or {}) do
        if zone.kind == "lumber" and productionZone(base,
            BaseLife.PRODUCTION_OPERATIONS.fell_trees, zone.id) then
            local busy = false
            for _, order in ipairs(productionFor(base).orders or {}) do
                if order.operation == "fell_trees" and order.zoneId == zone.id
                    and not orderIsTerminal(order) then busy = true break end
            end
            if not busy then zones[#zones + 1] = zone end
        end
    end
    if #zones == 0 then return nil end
    local scan = autonomousTreeScan
    if not scan or scan.baseId ~= base.id or scan.zoneCount ~= #zones
        or not zones[scan.index] or scan.zoneId ~= zones[scan.index].id then
        scan = { baseId = base.id, zoneCount = #zones, index = 1,
            zoneId = zones[1].id, x = zones[1].x1, y = zones[1].y1 }
        autonomousTreeScan = scan
    end
    for _ = 1, 32 do
        local zone = zones[scan.index]
        local square = U().gridSquare(scan.x, scan.y, zone.z)
        local tree = square and select(1, U().call(square, "getTree")) or nil
        local index = tree and select(1, U().call(tree, "getObjectIndex")) or nil
        local size = tree and select(1, U().call(tree, "getSize")) or nil
        local found = tree ~= nil and tonumber(index) ~= nil
            and tonumber(index) >= 0
            and (tonumber(size) == nil
                or tonumber(size) >= (U().config("productionMinimumTreeSize")))
        scan.x = scan.x + 1
        if scan.x > zone.x2 then scan.x, scan.y = zone.x1, scan.y + 1 end
        if scan.y > zone.y2 then
            scan.index = scan.index % #zones + 1
            scan.zoneId = zones[scan.index].id
            scan.x, scan.y = zones[scan.index].x1, zones[scan.index].y1
        end
        if found then return zone end
    end
    return nil
end

local function autonomousProductionSpec(base, actorId, role, bodyWaiting)
    if role == "woodcutter" then
        local yard = SC.LogYard and SC.LogYard.select
            and SC.LogYard.select(U().resolveActor(actorId)) or nil
        local destination = autonomousLogStorage(base, actorId)
        if not destination and not yard then return nil end
        local zone = autonomousTreeWaiting(base)
        if not zone then return nil end
        return { operation = "fell_trees", zoneId = zone.id,
            requested = 1,
            destinationStorageId = destination and destination.id or nil,
            destinationZoneId = yard and yard.zoneId or nil,
            settings = { haulLogs = true }, workers = { actorId } }
    elseif role == "builder" then
        local source
        for _, storage in ipairs(base.storages or {}) do
            if BaseLife.withdrawable(storage) and BaseLife.resolveContainer(storage)
                and BaseLife.availableCountExact(storage, "Base.Log") > 0 then
                source = storage break
            end
        end
        local yard = SC.LogYard and SC.LogYard.source
            and SC.LogYard.source(U().resolveActor(actorId)) or nil
        local exclude = source and source.id or nil
        local destination = (source or yard)
            and (autonomousStorage(base, "construction", false, exclude)
                or autonomousStorage(base, "output", false, exclude)
                or autonomousStorage(base, nil, false, exclude)) or nil
        if not destination then return nil end
        return { operation = "saw_planks", requested = 3,
            sourceStorageId = source and source.id or nil,
            sourceZoneId = yard and yard.zoneId or nil,
            destinationStorageId = destination.id,
            workers = { actorId } }
    elseif role == "corpsekeeper"
        and (bodyWaiting or autonomousBodyWaiting(base)) then
        for _, kind in ipairs({ "burial", "pyre" }) do
            for _, zone in ipairs(base.zones or {}) do
                if zone.kind == kind and productionZone(base,
                    BaseLife.PRODUCTION_OPERATIONS.collect_bodies, zone.id) then
                    return { operation = "collect_bodies", zoneId = zone.id,
                        requested = 1, workers = { actorId },
                        settings = { fromCamp = true, fromLumber = true,
                            withBelongings = kind == "burial", requireDry = true,
                            autoCorpsekeeper = true } }
                end
            end
        end
    end
    return nil
end

-- Check each eligible production role during an audit, but create at most one
-- order. The existing work and survival owners decide when it can start.
function BaseLife.auditRoleProduction()
    local base = activeBase()
    if not base then return false, "base_missing" end
    -- Reconcile automatic orders with the current role before choosing new
    -- work. Earlier corpsekeeper orders were not marked as automatic and used
    -- the manual default, which excludes nearly every clothed corpse.
    for _, order in ipairs(productionFor(base).orders or {}) do
        local settings = order.settings
        local workerId = type(order.workers) == "table" and order.workers[1] or nil
        local resident = workerId and ensure().residents[workerId] or nil
        local zone = findById(base.zones or {}, order.zoneId)
        local legacyAuto = order.operation == "collect_bodies"
            and not orderIsTerminal(order)
            and tonumber(order.requested) == 1
            and type(order.workers) == "table" and #order.workers == 1
            and zone and zone.kind == "burial"
            and resident and resident.baseId == base.id
            and type(settings) == "table" and settings.autoCorpsekeeper ~= true
            and settings.fromCamp == true and settings.fromLumber == true
            and settings.withBelongings == false and settings.requireDry == true
            and settings.marker == "none"
        local taggedAuto = order.operation == "collect_bodies"
            and not orderIsTerminal(order) and type(settings) == "table"
            and settings.autoCorpsekeeper == true
        if legacyAuto or taggedAuto then
            if not resident or resident.baseId ~= base.id
                or resident.role ~= "corpsekeeper" or resident.duty ~= true then
                local cancelled, reason = BaseLife.cancelProductionOrder(order.id)
                if not cancelled then return false, reason end
            elseif legacyAuto then
                settings.withBelongings, settings.autoCorpsekeeper = true, true
                settings.inferredCorpsekeeper = true
                order.updatedAt = now()
            end
        end
    end
    local workers = {}
    for id, resident in pairs(ensure().residents) do
        local record = SC.Registry and SC.Registry.byId
            and SC.Registry.byId(id) or nil
        if resident.baseId == base.id and resident.duty == true
            and record and record.recruited == true and record.actor
            and not U().isDead(record.actor)
            and not BaseLife.RESTRICTIONS[ensure().restrictions[id]]
            and (resident.role == "woodcutter" or resident.role == "builder"
                or resident.role == "corpsekeeper") then
            workers[#workers + 1] = { id = id, role = resident.role }
        end
    end
    table.sort(workers, function(a, b) return a.id < b.id end)
    if #workers == 0 then return false, "no_production_resident" end
    local first = autonomousWorkerCursor % #workers + 1
    local lastReason = "no_production_need"
    local attemptedRoles = {}
    for offset = 0, #workers - 1 do
        local index = (first + offset - 1) % #workers + 1
        local worker = workers[index]
        local busyJob = BaseLife.jobFor(worker.id)
        local bodyWaiting
        if worker.role == "corpsekeeper" and busyJob
            and (busyJob.type == "sort" or busyJob.type == "haul"
                or busyJob.type == "fetch") then
            bodyWaiting = autonomousBodyWaiting(base)
            if bodyWaiting then
                -- A sort transfer is cancelled only after BaseWork has
                -- returned any exact cargo. Unsafe transfers keep their job.
                local cancelled = BaseLife.cancelJob(busyJob.id)
                if cancelled then busyJob = nil end
            end
        end
        if now() < (autonomousRetryAt[worker.id] or 0)
            or busyJob ~= nil then
            lastReason = "production_worker_busy"
        else
            local activeOrder = false
            for _, order in ipairs(productionFor(base).orders or {}) do
                if not orderIsTerminal(order) then
                    for _, id in ipairs(order.workers or {}) do
                        if id == worker.id then activeOrder = true break end
                    end
                end
                if activeOrder then break end
            end
            if activeOrder then
                lastReason = "production_order_active"
            elseif not attemptedRoles[worker.role] then
                attemptedRoles[worker.role] = true
                local spec = autonomousProductionSpec(base, worker.id,
                    worker.role, bodyWaiting)
                if spec then
                    local created, order = BaseLife.createProductionOrder(spec)
                    local successDelay = worker.role == "corpsekeeper" and 5000
                        or worker.role == "woodcutter" and 10000 or 90000
                    autonomousRetryAt[worker.id] = now()
                        + (created and successDelay or 60000)
                    if created then
                        autonomousWorkerCursor = index
                        return true, order
                    end
                    lastReason = order or "production_order_rejected"
                end
            end
        end
    end
    autonomousWorkerCursor = first
    return false, lastReason
end

function BaseLife.blockProductionOrder(id, reason)
    local order = productionOrderIn(activeBase(), id)
    if not order or orderIsTerminal(order) then return false, "unknown_production_order" end
    order.state, order.blocker, order.updatedAt = "blocked",
        cleanText(reason, "production_blocked", 160), now()
    -- Runtime-only cadence: a restored blocked order re-checks at once.
    order.retryAt = now() + math.max(1000, U().config("productionBlockedRetryMs"))
    bumpWorkConsistencyRevision()
    return true, order
end

function BaseLife.reopenProductionOrder(id)
    local order = productionOrderIn(activeBase(), id)
    if not order or order.state ~= "blocked" then return false, "production_order_not_blocked" end
    order.state, order.blocker, order.updatedAt = "running", nil, now()
    bumpWorkConsistencyRevision()
    return true, order
end

-- Retarget the existing automatic collection and its job together. The
-- production worker calls this after a confirmed digging-tool shortage.
function BaseLife.redirectCorpsekeeperToPyre(id)
    local base = activeBase()
    local order = productionOrderIn(base, id)
    if not order or order.operation ~= "collect_bodies"
        or order.state ~= "blocked" or order.blocker ~= "missing_tool:diggrave"
        or not order.settings.autoCorpsekeeper or order.settings.inferredCorpsekeeper
        or order.settings.marker ~= "none" or #order.workers ~= 1 then return nil end
    local resident = ensure().residents[order.workers[1]]
    if not resident or resident.baseId ~= base.id or resident.role ~= "corpsekeeper"
        or resident.duty ~= true then return nil end
    local burial = findById(base.zones, order.zoneId)
    if not burial or burial.kind ~= "burial" then return nil end

    local schema = BaseLife.PRODUCTION_OPERATIONS.collect_bodies
    for _, zone in ipairs(base.zones) do
        if zone.kind == "pyre" and productionZone(base, schema, zone.id)
            and SC.Production.validatePyreZone(zone) == true then
            order.zoneId = zone.id
            order.settings.withBelongings = false
            order.settings.requireDry = true
            BaseLife.reopenProductionOrder(id)
            return zone
        end
    end
end

function BaseLife.pauseProductionOrder(id, reason)
    local base = activeBase()
    local order = productionOrderIn(base, id)
    if not order or orderIsTerminal(order) then return false, "unknown_production_order" end
    local interrupted, interruptReason = interruptProductionWorkers(order,
        reason or "production_paused")
    if interrupted ~= true then return false, interruptReason or "production_interrupt_failed" end
    order.state, order.blocker, order.updatedAt = "paused",
        cleanText(reason, "production_paused", 160), now()
    for _, job in ipairs(base.jobs) do
        if job.type == "production" and type(job.target) == "table"
            and job.target.orderId == id then
            job.state, job.reservedBy, job.leaseUntil = "pending", nil, 0
            if Lifecycle.jobEvents then Lifecycle.jobEvents.endJob(job, "cancelled") end
        end
    end
    bumpWorkConsistencyRevision()
    return true, order
end

function BaseLife.resumeProductionOrder(id)
    local base = activeBase()
    local order = productionOrderIn(base, id)
    if not order or orderIsTerminal(order) then return false, "unknown_production_order" end
    if type(order.workers) ~= "table" or #order.workers < 1 then
        order.state, order.blocker, order.updatedAt = "paused", "production_worker_missing", now()
        return false, "production_worker_missing"
    end
    order.state, order.blocker, order.updatedAt = "running", nil, now()
    local ready, reason = ensureProductionJobs(base, order)
    if not ready then
        order.state, order.blocker = "blocked", cleanText(reason, "job_restore_failed", 160)
        return false, reason
    end
    releaseBlockedProductionJobs(base, id)
    if SC.Production and type(SC.Production.retryOrder) == "function" then
        SC.Production.retryOrder(id)
    end
    bumpWorkConsistencyRevision()
    return true, order
end

function BaseLife.retryProductionOrder(id)
    return BaseLife.resumeProductionOrder(id)
end

function BaseLife.cancelProductionOrder(id)
    local base = activeBase()
    local order = productionOrderIn(base, id)
    if not order or orderIsTerminal(order) then return false, "unknown_production_order" end
    local interrupted, interruptReason = interruptProductionWorkers(order, "production_cancelled")
    if interrupted ~= true then return false, interruptReason or "production_interrupt_failed" end
    order.state, order.blocker, order.updatedAt = "cancelled", nil, now()
    removeProductionJobs(base, id)
    forgetProductionRuntime(order)
    BaseLife.noteHistory("production_order_cancelled", {
        orderId = id, operation = order.operation, completed = order.completed,
    })
    bumpWorkConsistencyRevision()
    return true, order
end

function BaseLife.addProductionWorker(id, actorId)
    local base = activeBase()
    local order = productionOrderIn(base, id)
    if not order or orderIsTerminal(order) then return false, "unknown_production_order" end
    if #order.workers >= (U().config("workMaximumWorkersPerOrder")) then
        return false, "production_worker_limit"
    end
    for _, workerId in ipairs(order.workers) do
        if workerId == actorId then return true, order end
    end
    local workers, reason = eligibleWorkers(base, { actorId }, "production")
    if not workers then return false, reason end
    order.workers[#order.workers + 1] = actorId
    local wasOnDuty = ensure().residents[actorId].duty == true
    ensure().residents[actorId].duty = true
    local ready, jobReason = ensureProductionJobs(base, order)
    if not ready then
        table.remove(order.workers, #order.workers)
        ensure().residents[actorId].duty = wasOnDuty
        return false, jobReason
    end
    order.updatedAt = now()
    bumpWorkConsistencyRevision()
    return true, order
end

-- Progress is recorded only after the production layer re-proved the vanilla
-- post-condition in the world; completion is a separate, explicit step so an
-- operation can finish its closing work (for example filling a grave).
function BaseLife.recordProductionProgress(id, amount)
    local order = productionOrderIn(activeBase(), id)
    if not order or orderIsTerminal(order) then return false, "unknown_production_order" end
    amount = integer(amount, 0, 0, 999)
    local previous = order.completed
    order.completed = math.min(order.requested, order.completed + amount)
    order.updatedAt, order.blocker = now(), nil
    if order.completed ~= previous then bumpWorkConsistencyRevision() end
    return true, order
end

function BaseLife.completeProductionOrder(id, result)
    local base = activeBase()
    local order = productionOrderIn(base, id)
    if not order or orderIsTerminal(order) then return false, "unknown_production_order" end
    if order.completed < order.requested then return false, "production_quota_open" end
    if SC.Production and type(SC.Production.canCompleteOrder) == "function"
        and SC.Production.canCompleteOrder(id) ~= true then
        return false, "production_order_settling"
    end
    order.state, order.completedAt, order.updatedAt, order.blocker = "completed", now(), now(), nil
    removeProductionJobs(base, id, result or order.operation)
    forgetProductionRuntime(order)
    BaseLife.noteHistory("production_order_completed", {
        orderId = order.id, operation = order.operation, completed = order.completed,
    })
    bumpWorkConsistencyRevision()
    return true, order
end

function BaseLife.noteProductionCounter(key, amount)
    local production = productionFor(activeBase())
    if not production then return false, "base_missing" end
    local known = false
    for _, counter in ipairs(BaseLife.PRODUCTION_COUNTERS) do
        if counter == key then known = true break end
    end
    if not known then return false, "unknown_production_counter" end
    local previous = integer(production.counters[key], 0, 0, 999999)
    production.counters[key] = math.min(999999, previous + integer(amount, 0, 0, 999))
    if production.counters[key] ~= previous then bumpWorkConsistencyRevision() end
    return true, production.counters[key]
end

function BaseLife.noteProductionGrave(id, point)
    local order = productionOrderIn(activeBase(), id)
    local normalized = type(point) == "table" and normalizePoint(point) or nil
    if not order or not normalized then return false, "invalid_production_grave" end
    for _, grave in ipairs(order.graves) do
        if grave.x == normalized.x and grave.y == normalized.y and grave.z == normalized.z then
            return true, order
        end
    end
    order.graves[#order.graves + 1] = normalized
    while #order.graves > 8 do table.remove(order.graves, 1) end
    bumpWorkConsistencyRevision()
    return true, order
end

function BaseLife.forgetProductionGrave(id, point)
    local order = productionOrderIn(activeBase(), id)
    local normalized = type(point) == "table" and normalizePoint(point) or nil
    if not order or not normalized then return false, "invalid_production_grave" end
    local removed = false
    for index = #order.graves, 1, -1 do
        local grave = order.graves[index]
        if grave.x == normalized.x and grave.y == normalized.y and grave.z == normalized.z then
            table.remove(order.graves, index)
            removed = true
        end
    end
    if removed then bumpWorkConsistencyRevision() end
    return true, order
end

function BaseLife.extendGatherOrder(id, amount)
    local base = activeBase()
    local order = workOrderIn(base, id)
    if not order or orderIsTerminal(order) then return false, "unknown_work_order" end
    amount = integer(amount, 0, 0, 999999)
    if amount < 1 then return false, "gather_extension_empty" end
    local accepted = math.min(amount, math.max(0, 100 - order.requested))
    local remainder = amount - accepted
    if accepted == 0 then return true, order, 0, remainder end
    order.requested = order.requested + accepted
    order.updatedAt = now()
    if order.state == "blocked" then
        order.state, order.blocker = "running", nil
        ensureGatherJobs(base, order)
        for _, job in ipairs(base.jobs) do
            if job.type == "gather_materials" and type(job.target) == "table"
                and job.target.orderId == id and job.state == "blocked" then
                job.state, job.retryAt, job.blocker = "pending", 0, nil
            end
        end
        if SC.GatherWork and type(SC.GatherWork.retryOrder) == "function" then
            SC.GatherWork.retryOrder(id)
        end
    end
    bumpWorkConsistencyRevision()
    return true, order, accepted, remainder
end

-- Felled logs stay vanilla world items. One linked gathering order moves
-- them under exact-item receipts instead of a second ledger. A gather child is
-- deliberately capped at 100 items; overflow is persisted on the production
-- order and split into further children instead of being silently discarded.
local function flushProductionHaul(base, order)
    local pending = integer(order.pendingHaul, 0, 0, 999999)
    local latest
    while pending > 0 do
        local linked = order.linkedGatherOrderId
            and workOrderIn(base, order.linkedGatherOrderId) or nil
        if linked and not orderIsTerminal(linked) then
            local extended, value, accepted, remainder = BaseLife.extendGatherOrder(
                linked.id, pending)
            if extended ~= true then return false, value end
            latest, pending = value, remainder
        end
        if pending > 0 then
            local chunk = math.min(100, pending)
            local ok, gather = BaseLife.createGatherOrder({
                material = "logs", requested = chunk, zoneId = order.zoneId,
                destinationStorageId = order.destinationStorageId,
                destinationZoneId = order.destinationZoneId, workers = order.workers,
                enableDuty = true,
            })
            if ok ~= true then
                order.pendingHaul, order.updatedAt = pending, now()
                bumpWorkConsistencyRevision()
                return false, gather
            end
            order.linkedGatherOrderId = gather.id
            latest, pending = gather, pending - chunk
        end
    end
    if order.pendingHaul ~= 0 then
        order.pendingHaul, order.updatedAt = 0, now()
        bumpWorkConsistencyRevision()
    end
    return true, latest
end

function BaseLife.flushProductionHaul(id)
    local base = activeBase()
    local order = productionOrderIn(base, id)
    if not order or order.operation ~= "fell_trees" or orderIsTerminal(order) then
        return false, "unknown_production_order"
    end
    if type(order.settings) ~= "table" or order.settings.haulLogs ~= true
        or (not order.destinationStorageId and not order.destinationZoneId) then
        return false, "production_haul_disabled"
    end
    if integer(order.pendingHaul, 0, 0, 999999) == 0 then return true, nil end
    return flushProductionHaul(base, order)
end

function BaseLife.linkProductionHaul(id, amount)
    local base = activeBase()
    local order = productionOrderIn(base, id)
    if not order or order.operation ~= "fell_trees" or orderIsTerminal(order) then
        return false, "unknown_production_order"
    end
    if type(order.settings) ~= "table" or order.settings.haulLogs ~= true
        or (not order.destinationStorageId and not order.destinationZoneId) then
        return false, "production_haul_disabled"
    end
    amount = integer(amount, 0, 0, 999999)
    if amount < 1 then return false, "production_haul_empty" end
    order.pendingHaul = math.min(999999,
        integer(order.pendingHaul, 0, 0, 999999) + amount)
    order.updatedAt = now()
    bumpWorkConsistencyRevision()
    return flushProductionHaul(base, order)
end

function BaseLife.workRecoveryCursor(value)
    local work = workFor(activeBase())
    if not work then return 1 end
    if value ~= nil then work.recoveryCursor = integer(value, 1, 1, 999999) end
    return work.recoveryCursor
end

function BaseLife.trapJobFor(actorId)
    local base = activeBase()
    if type(actorId) ~= "string" then return nil end
    for _, job in ipairs(base and base.jobs or {}) do
        if (job.type == "trap" or job.type == "trap_supply") and job.assignedId == actorId
            and not (job.type == "trap_supply" and job.state == "blocked" and not job.reservedBy)
            and job.state ~= "completed" and job.state ~= "cancelled" then return job end
    end
    return nil
end

function BaseLife.foragerJobFor(actorId)
    local base = activeBase()
    if type(actorId) ~= "string" then return nil end
    for _, job in ipairs(base and base.jobs or {}) do
        if job.type == "forage" and job.assignedId == actorId
            and job.state ~= "completed" and job.state ~= "cancelled" then return job end
    end
    return nil
end

function BaseLife.campCraftJob(actorId, recipeId)
    local base = activeBase()
    for _, job in ipairs(base and base.jobs or {}) do
        if job.type == "camp_craft" and job.state ~= "completed" and job.state ~= "cancelled"
            and (actorId and job.assignedId == actorId or recipeId and job.recipeId == recipeId) then
            return job
        end
    end
end

function BaseLife.trapSupplyJob()
    local base = activeBase()
    for _, job in ipairs(base and base.jobs or {}) do
        if job.type == "trap_supply" and job.state ~= "completed" and job.state ~= "cancelled" then return job end
    end
end

function BaseLife.suggestedTrapper()
    local registry = SC.Registry
    if not registry or not registry.records then return nil end
    local utility = U()
    local best, bestScore = nil, 0
    for _, record in ipairs(registry.records()) do
        local actor = record.actor
        if record.recruited == true and actor and not utility.isDead(actor) then
            local personality = record.state and record.state.personality
            local background = personality and personality.background or record.background or {}
            local descriptor = select(1, utility.call(actor, "getDescriptor"))
            local profession = select(1, utility.call(descriptor, "getCharacterProfession"))
            local professionId = tostring(select(1, utility.call(profession, "getName"))
                or profession or background.profession or "")
            local aptitude = background.aptitude
            local trained = aptitude == "hiker" or aptitude == "hunter"
            if not trained and SC.NativeList then
                local traits = select(1, utility.call(actor, "getCharacterTraits"))
                SC.NativeList.each(select(1, utility.call(traits, "getKnownTraits")), function(trait)
                    local name = select(1, utility.call(trait, "getName"))
                        or select(1, utility.call(trait, "getId"))
                    local id = tostring(name or ""):lower():gsub("^base:", "")
                    if id == "hiker" or id == "hunter" then
                        trained = true
                        return false
                    end
                end, 64)
            end
            local level = Perks and select(1, utility.call(actor, "getPerkLevel", Perks.Trapping)) or 0
            local ranger = professionId == "base:parkranger" or professionId == "parkranger"
                or background.profession == "parkranger"
            local score = (ranger and 100 or trained and 50 or 0) + integer(level, 0, 0, 10)
            if score > bestScore then best, bestScore = record, score end
        end
    end
    return best
end

function BaseLife.foragerAvailable(id)
    return type(id) == "string" and BaseLife.restriction(id) == nil
        and not (SC.BaseWatch and SC.BaseWatch.isLeaderId and SC.BaseWatch.isLeaderId(id))
end

-- Park Rangers forage by trade; otherwise the best Foraging skill, from 3.
function BaseLife.suggestedForager()
    local registry = SC.Registry
    if not registry or not registry.records then return nil end
    local utility = U()
    local best, bestScore = nil, 0
    for _, record in ipairs(registry.records()) do
        local actor = record.actor
        if record.recruited == true and actor and not utility.isDead(actor)
            and BaseLife.foragerAvailable(record.id or utility.idOf(actor)) then
            local personality = record.state and record.state.personality
            local background = personality and personality.background or record.background or {}
            local descriptor = select(1, utility.call(actor, "getDescriptor"))
            local profession = select(1, utility.call(descriptor, "getCharacterProfession"))
            local professionId = tostring(select(1, utility.call(profession, "getName"))
                or profession or background.profession or "")
            local ranger = professionId == "base:parkranger" or professionId == "parkranger"
                or background.profession == "parkranger"
            local level = Perks and select(1, utility.call(actor, "getPerkLevel", Perks.PlantScavenging)) or 0
            level = integer(level, 0, 0, 10)
            local score = (ranger and 100 or 0) + (level >= 3 and level or 0)
            if score > bestScore then best, bestScore = record, score end
        end
    end
    return best
end

function BaseLife.trapJobAt(x, y, z)
    local base = activeBase()
    for _, job in ipairs(base and base.jobs or {}) do
        local site = job.target
        if job.type == "trap" and type(site) == "table" and site.x == x and site.y == y and site.z == z
            and job.state ~= "completed" and job.state ~= "cancelled" then return job end
    end
    return nil
end

function operations.validateTrapperAssignment(spec)
    local resident = BaseLife.resident(spec.assignedId)
    if not resident or resident.role ~= "trapper" or resident.duty ~= true then
        return false, "trapper_not_on_duty"
    end
    if BaseLife.trapJobFor(spec.assignedId) then return false, "trap_job_already_queued" end
    return true
end

function BaseLife.validateTrapSiteJob(spec)
    local allowed, reason = operations.validateTrapperAssignment(spec)
    if not allowed then return false, reason end
    local site = operations.trapSite(spec.target)
    if not site or not BaseLife.isTrapSite(site) or not BaseLife.withinWorkReach(site) then
        return false, "invalid_trap_site"
    end
    if BaseLife.trapJobAt(site.x, site.y, site.z) then return false, "trap_job_already_queued" end
    return true
end

function BaseLife.validateTrapSupplyJob(spec)
    local allowed, reason = operations.validateTrapperAssignment(spec)
    if not allowed then return false, reason end
    if not BaseLife.isInside(spec.target) or not SC.TrapCraftWork
        or not SC.TrapCraftWork.isRecipe(spec.recipeId) then return false, "invalid_trap_supply" end
    if BaseLife.trapSupplyJob() or BaseLife.campCraftJob(spec.assignedId) then
        return false, "trap_job_already_queued"
    end
    return true
end

function BaseLife.validateCampCraftJob(spec)
    local resident = BaseLife.resident(spec.assignedId)
    if not resident or resident.duty ~= true or not SC.CampCraft
        or not SC.CampCraft.allows(resident.role, spec.recipeId) or not BaseLife.isInside(spec.target) then
        return false, "invalid_camp_craft"
    end
    local trapJob = BaseLife.trapSupplyJob()
    if BaseLife.campCraftJob(spec.assignedId, spec.recipeId)
        or trapJob and trapJob.assignedId == spec.assignedId then
        return false, "camp_craft_already_queued"
    end
    return true
end

function BaseLife.validateForageJob(spec)
    local resident = BaseLife.resident(spec.assignedId)
    if not resident or resident.role ~= "forager" or resident.duty ~= true then
        return false, "forager_not_on_duty"
    end
    if BaseLife.foragerJobFor(spec.assignedId) then return false, "forage_job_already_queued" end
    local target = normalizePoint(spec.target)
    if not target or (spec.target.store ~= true and target.z ~= 0)
        or not BaseLife.withinWorkReach(target) then return false, "invalid_forage_target" end
    return true
end

function BaseLife.validatePreservationJob(spec)
    if not BaseLife.normalizeJobPreservationTarget(spec.target) then return false, "invalid_preservation_receipt" end
    return true
end

function operations.checkJobAdmission(policy, spec)
    local rule = policy.validate
    local validate = SC.CampJobs.resolveMethod(rule.owner or policy.owner, rule.method)
    if not validate then return false, "invalid_job" end
    return validate(spec)
end

function BaseLife.enqueueJob(spec)
    local base = activeBase()
    spec = type(spec) == "table" and spec or {}
    if not base then return false, "base_missing" end
    if not BaseLife.JOB_TYPES[spec.type] then return false, "invalid_job_type" end
    local policy = SC.CampJobs.definition(spec.type)
    if policy.validate and not policy.validate.afterLimit then
        local allowed, reason = operations.checkJobAdmission(policy, spec)
        if allowed ~= true then return false, reason end
    end
    local activeCount = 0
    for _, job in ipairs(base.jobs) do
        if job.state ~= "completed" and job.state ~= "cancelled" then activeCount = activeCount + 1 end
    end
    if activeCount >= (U().config("baseMaxJobs")) then return false, "job_limit" end
    if policy.validate and policy.validate.afterLimit then
        local allowed, reason = operations.checkJobAdmission(policy, spec)
        if allowed ~= true then return false, reason end
    end
    spec = stableCopy(spec, 4, { count = policy.enqueueLimit or 128 }) or {}
    spec.id = nextId("nextJobSerial", "job:")
    spec.state, spec.createdAt, spec.updatedAt = "pending", now(), now()
    local job = normalizeJob(spec)
    if not job then return false, "invalid_job" end
    base.jobs[#base.jobs + 1] = job
    return true, job
end

function BaseLife.canRequestCleaning(square, remainingBudget, contextOnly)
    local base = activeBase()
    if not base then return false, "base_missing" end
    local target = position(square)
    if not target or BaseLife.isInside(target) ~= true then
        return false, "cleaning_outside_camp" end
    local loaded = U().gridSquare(target.x, target.y, target.z)
    if not loaded then return false, "cleaning_target_unavailable" end
    if select(1, U().call(loaded, "haveStains")) ~= true then
        return false, "cleaning_stain_gone" end
    for _, job in ipairs(base.jobs or {}) do
        if job.type == "clean" and job.state ~= "cancelled"
            and job.state ~= "completed" and type(job.target) == "table"
            and job.target.x == target.x and job.target.y == target.y
            and job.target.z == target.z then
            return false, "cleaning_already_queued"
        end
    end
    local reason = "cleaning_worker_missing"
    for _, id in ipairs(BaseLife.dutyResidentIds()) do
        local record = SC.Registry and SC.Registry.byId
            and SC.Registry.byId(id) or nil
        local actor = record and record.actor
        if actor and record.recruited == true and not U().isDead(actor)
            and not BaseLife.RESTRICTIONS[ensure().restrictions[id]] then
            if contextOnly then
                -- Opening a popup must not start supply discovery or routes.
                -- The actual cleaning request checks both before enqueueing.
                if BaseLife.isInside(actor) == true then return true, target end
                reason = "cleaning_worker_away"
            else
                local eligible, why
                if SC.Downtime and type(SC.Downtime.canCleanAt) == "function" then
                    eligible, why = SC.Downtime.canCleanAt(actor, loaded, nil, remainingBudget)
                end
                if not eligible and why == "cleaning_supplies_missing"
                    and SC.BaseWork and SC.BaseWork.cleaningSuppliesAvailable then
                    local supplies, supplyReason = SC.BaseWork.cleaningSuppliesAvailable(actor, nil, remainingBudget)
                    if supplies then eligible, why = SC.Downtime.canCleanAt(actor, loaded, true)
                    elseif supplyReason then why = supplyReason end
                end
                if eligible then return true, target end
                if why and reason == "cleaning_worker_missing" then reason = why end
            end
        end
    end
    return false, reason
end

function BaseLife.requestCleaning(square, remainingBudget)
    local eligible, target = BaseLife.canRequestCleaning(square, remainingBudget)
    if not eligible then return false, target end
    return BaseLife.enqueueJob({ type = "clean", priority = 4,
        target = target })
end

local function buildEdgeKey(target, face, kind)
    if type(target) ~= "table" then return nil end
    local x, y, z = tonumber(target.x), tonumber(target.y), tonumber(target.z)
    if not x or not y or not z then return nil end
    if kind == "floor" then return "floor:" .. x .. ":" .. y .. ":" .. z end
    face = tonumber(face) or 1
    if face == 3 then x = x + 1 face = 1 end
    if face == 4 then y = y + 1 face = 2 end
    return "edge:" .. x .. ":" .. y .. ":" .. z .. ":" .. face
end

function BaseLife.validateBuildPlan(specs)
    local base = activeBase()
    if not base then return false, "base_missing" end
    if type(specs) ~= "table" or #specs < 1 then return false, "empty_build_plan" end
    local maximum = U().config("baseMaxJobs")
    if #base.jobs + #specs > maximum then return false, "job_limit" end
    local occupied, pending = {}, {}
    for _, job in ipairs(base.jobs) do
        if job.type == "build" then
            local key = buildEdgeKey(job.target, job.face, job.buildKind)
            if key then occupied[key] = true end
        end
    end
    for _, spec in ipairs(specs) do
        local target = position(spec.target)
        local stages = type(spec.stages) == "table" and spec.stages or {}
        local kind = spec.kind
        local face = integer(spec.face, 1, 1, 4)
        if not target or not BaseLife.isInside(target) then
            return false, "build_outside_camp"
        end
        if kind ~= "wall" and kind ~= "wall_frame" and kind ~= "door"
            and kind ~= "door_frame" and kind ~= "floor" then
            return false, "invalid_build_kind"
        end
        if #stages < 1 or #stages > 2 then return false, "invalid_build_stages" end
        for _, recipeId in ipairs(stages) do
            if type(recipeId) ~= "string" or recipeId == "" or #recipeId > 128 then
                return false, "invalid_build_recipe"
            end
        end
        local key = buildEdgeKey(target, face, kind)
        if occupied[key] then return false, "build_plan_overlaps" end
        occupied[key] = true
        pending[#pending + 1] = {
            type = "build", priority = 3, target = target, face = face,
            recipeId = stages[1], stages = stages, stageIndex = 1,
            buildKind = kind,
        }
    end
    return true, pending
end

function BaseLife.enqueueBuildPlan(specs)
    local accepted, pending = BaseLife.validateBuildPlan(specs)
    if accepted ~= true then return false, pending end
    local base = activeBase()
    local planId = "plan:" .. tostring(ensure().nextJobSerial)
    local result = {}
    for _, spec in ipairs(pending) do
        spec.id = nextId("nextJobSerial", "job:")
        spec.planId = planId
        spec.state, spec.createdAt, spec.updatedAt = "pending", now(), now()
        result[#result + 1] = normalizeJob(spec)
    end
    for _, job in ipairs(result) do base.jobs[#base.jobs + 1] = job end
    return true, result
end

function BaseLife.enqueueBarricadePlan(object, side)
    local base = activeBase()
    if not base then return false, "base_missing" end
    if side ~= "same" and side ~= "opposite" then return false, "invalid_barricade_side" end
    local allowed = select(1, U().call(object, "isBarricadeAllowed"))
    local canBarricade = select(1, U().call(object, "getCanBarricade"))
    if allowed ~= true and canBarricade ~= true then
        return false, "barricade_not_allowed"
    end
    if select(1, U().call(object, "IsOpen")) == true then
        return false, "close_target_first"
    end
    local method = side == "same" and "getBarricadeOnSameSquare"
        or "getBarricadeOnOppositeSquare"
    if not U().hasMethod(object, method) then
        return false, "barricade_side_unavailable"
    end
    local barricade = select(1, U().call(object, method))
    if barricade and select(1, U().call(barricade, "canAddPlank")) == false then
        return false, "barricade_full"
    end
    local descriptor, reason = BaseLife.describeObject(object, true)
    if not descriptor or not BaseLife.isInside(descriptor) then
        return false, reason or "barricade_outside_camp"
    end
    for _, job in ipairs(base.jobs) do
        if job.type == "barricade" and type(job.target) == "table"
            and job.target.objectId == descriptor.objectId
            and job.target.barricadeSide == side then
            return false, "barricade_plan_overlaps"
        end
    end
    descriptor.barricadeSide = side
    descriptor.north = select(1, U().call(object, "getNorth")) == true
    return BaseLife.enqueueJob({ type = "barricade", priority = 4,
        target = descriptor, buildKind = "barricade" })
end

function BaseLife.constructionAt(value)
    local point, base = position(value), activeBase()
    local result = {}
    if not point or not base then return result end
    for _, job in ipairs(base.jobs) do
        local target = job.target
        if SC.CampJobs.definition(job.type).constructionKind
            and type(target) == "table" and target.z == point.z then
            local same = target.x == point.x and target.y == point.y
            local adjacent = false
            if SC.CampJobs.definition(job.type).constructionKind == "build" and job.buildKind ~= "floor" then
                local face = tonumber(job.face) or 1
                adjacent = face == 1 and point.x == target.x - 1
                        and point.y == target.y
                    or face == 2 and point.x == target.x
                        and point.y == target.y - 1
                    or face == 3 and point.x == target.x + 1
                        and point.y == target.y
                    or face == 4 and point.x == target.x
                        and point.y == target.y + 1
            end
            if same or adjacent then result[#result + 1] = job end
        end
    end
    return result
end

function BaseLife.advanceBuildStage(id, actorId)
    local job = BaseLife.job(id)
    if not job or job.type ~= "build" then return false, "unknown_build_job" end
    if actorId ~= nil and job.reservedBy ~= actorId then return false, "job_not_owned" end
    local stages = job.stages or {}
    if (job.stageIndex or 1) >= #stages then
        return BaseLife.completeJob(id, actorId, "built")
    end
    job.stageIndex = job.stageIndex + 1
    job.recipeId = stages[job.stageIndex]
    job.state, job.reservedBy, job.leaseUntil = "pending", nil, 0
    job.blocker, job.retryAt, job.updatedAt = nil, 0, now()
    if Lifecycle.jobEvents then Lifecycle.jobEvents.endJob(job, "completed") end
    return true, job
end

function BaseLife.takeOverBuild(id)
    local job = BaseLife.job(id)
    if not job or job.type ~= "build" then return false, "unknown_build_job" end
    if job.state == "manual" then return false, "player_already_building" end
    if job.reservedBy ~= nil then
        if not SC.BaseWork or type(SC.BaseWork.cancelJob) ~= "function" then
            return false, "build_action_cancel_unavailable"
        end
        local okay, reason = SC.BaseWork.cancelJob(id, job.reservedBy, "player_takeover")
        if okay ~= true then return false, reason or "build_action_cancel_failed" end
        local actor = U().resolveActor and U().resolveActor(job.reservedBy) or nil
        if actor and SC.Navigation and type(SC.Navigation.cancel) == "function" then
            SC.Call.checkedUnless("base-life", "player-takeover-path", false,
                SC.Navigation.cancel, actor, "player_takeover")
        end
    end
    job.state, job.reservedBy, job.leaseUntil = "manual", nil, 0
    job.blocker, job.updatedAt = nil, now()
    if Lifecycle.jobEvents then Lifecycle.jobEvents.endJob(job, "cancelled") end
    return true, job
end

function BaseLife.releaseManualBuild(id, reason)
    local job = BaseLife.job(id)
    if not job or job.state ~= "manual" then return false, "manual_job_missing" end
    job.state, job.updatedAt = "pending", now()
    job.blocker = reason and cleanText(reason, "", 160) or nil
    return true, job
end

function BaseLife.job(id)
    local base = activeBase()
    return base and findById(base.jobs, id) or nil
end

-- Item ownership can be resolved only against a committed camp document.
-- Jobs can belong to another saved camp, and ambiguous IDs stay protected.
function BaseLife.jobCustodyState(id)
    local persistence = SC.Persistence
    if not validId(id, "job:") or not operations.jobCustodyCommitted
        or not persistence or type(persistence.restoreStatus) ~= "function"
        or persistence.restoreStatus() ~= true
        or (persistence.isSubsystemQuarantined and persistence.isSubsystemQuarantined("baseLife")) then
        return nil
    end
    local active = activeBase()
    local found, owner
    for _, base in pairs(document.bases) do
        local job = findById(base.jobs, id)
        if job then
            if found then return nil end
            found, owner = job, base
        end
    end
    if not found then return false end
    return found.state ~= "completed" and found.state ~= "cancelled", owner == active
end

-- Rechecked both before fetching and by the queued native plank action. A
-- stale command must not keep building after cancellation or a lease handoff.
function BaseLife.barricadeJobCurrent(id, actorId, objectId)
    local job, base = BaseLife.job(id), activeBase()
    if not job or SC.CampJobs.definition(job.type).constructionKind ~= "barricade"
        or job.reservedBy ~= actorId
        or (job.state ~= "reserved" and job.state ~= "active") then
        return false, "barricade_job_not_owned"
    end
    local target = job.target
    if type(target) ~= "table" or type(objectId) ~= "string" or target.objectId ~= objectId then
        return false, "barricade_target_changed"
    end
    if target.maintenanceId ~= nil then
        local mark = base and findById(base.maintenanceTargets, target.maintenanceId)
        if not mark or mark.enabled ~= true or mark.kind ~= "barricade"
            or mark.objectId ~= objectId then return false, "barricade_maintenance_ended" end
    end
    return true
end

-- Orders can survive an older save without their per-worker job row.
-- Remove the worker through the same receipt owner in both recovery paths.
local function retireOrderWorker(base, kind, order, owner)
    if not order or orderIsTerminal(order) then return end
    local active = base == activeBase()
    for i = #order.workers, 1, -1 do
        if order.workers[i] == owner then
            if kind == "production" then
                if active and SC.Production and SC.Production.forgetGoneWorker then
                    SC.Production.forgetGoneWorker(order.id, owner)
                end
            elseif SC.WorkTransport and SC.WorkTransport.forgetGoneWorker then
                local state, blocker = order.state, order.blocker
                SC.WorkTransport.forgetGoneWorker(order.id, owner, not active and base or nil)
                if not orderIsTerminal(order) and (state == "paused" or state == "blocked") then
                    order.state, order.blocker = state, blocker
                end
            end
            table.remove(order.workers, i)
            if not orderIsTerminal(order) and #order.workers == 0 then
                if not active then
                    -- No controller runs for a detached saved camp. Do not
                    -- call an active camp by its possibly identical legacy ID.
                    order.state, order.blocker, order.updatedAt = "cancelled", nil, now()
                elseif kind == "production" then BaseLife.cancelProductionOrder(order.id)
                else BaseLife.cancelGatherOrder(order.id) end
            elseif kind == "gather_materials" and order.state == "blocked"
                and tostring(order.blocker):match("^worker_retired_") then
                order.state, order.blocker, order.updatedAt = "running", nil, now()
            end
            return
        end
    end
end

-- A queued assignment has no lease. The same retirement handles it and an
-- occupied lease without ever restarting the dead worker's native action.
function operations.orderByFamily(base, family, orderId)
    if family == "gather" then return workOrderIn(base, orderId) end
    if family == "production" then return productionOrderIn(base, orderId) end
    return nil
end

local function orderForJob(base, job)
    local orderId = type(job.target) == "table" and job.target.orderId or nil
    return operations.orderByFamily(base, SC.CampJobs.definition(job.type).orderFamily, orderId)
end

function BaseLife.releaseGoneWorkerJob(job, index, base)
    local policy = SC.CampJobs.definition(job.type)
    if not policy.retireManaged then return false end
    local owner = job.assignedId or job.reservedBy
    local isGone = SC.BaseWork and SC.Lifecycle and SC.Lifecycle.isGone
    if not owner or not isGone or not isGone(owner)
        or job.reservedBy and job.reservedBy ~= owner and not isGone(job.reservedBy) then return false end
    base = base or BaseLife.active()
    if not base then return false end
    local method = policy.forgetGone and "forgetGoneJob" or nil
    if SC.CampJobs.waitsForOwner(job, method, false, base) then
        return false, "base_work_cancel_unavailable"
    end
    if not index then
        local found
        found, index = findById(base.jobs, job.id)
        if found ~= job then return false end
    end
    if base.jobs[index] ~= job then return false end
    if base == activeBase() and policy.forgetGone then
        local forget = SC.CampJobs.resolveMethod(policy.owner, "forgetGoneJob", true)
        if forget then forget(job) end
    end
    job.state, job.reservedBy, job.leaseUntil, job.updatedAt = "cancelled", nil, 0, now()
    table.remove(base.jobs, index)
    local orderId = job.target and job.target.orderId
    if policy.orderFamily then
        retireOrderWorker(base, job.type, operations.orderByFamily(base, policy.orderFamily, orderId), owner)
    end
    bumpWorkConsistencyRevision()
    if Lifecycle.jobEvents then Lifecycle.jobEvents.endJob(job, "cancelled") end
    return true, "expired_job_worker_gone"
end

local function retireResidentJob(base, job, index, id)
    local policy = SC.CampJobs.definition(job.type)
    local visit = SC.CampJobs.isMedicalVisit(job)
    if visit and job.target.patientId == id then
        if base == activeBase() then return BaseLife.cancelJob(job.id) end
        if SC.CampJobs.hasOutstandingWork(job, base) then return false, "base_work_cancel_unavailable" end
    else
        if not SC.CampJobs.involvesActor(job, id) then return true end
        local method = visit and "releaseGoneMedic" or (policy.forgetGone and "forgetGoneJob" or "releaseAffinity")
        if SC.CampJobs.waitsForOwner(job, method, false, base) then
            return false, "base_work_cancel_unavailable"
        end
        if job.state == "manual" or job.reservedBy and job.reservedBy ~= id then
            -- The current lease (or player build) belongs to someone else.
            if job.assignedId == id then
                job.assignedId = nil
                local holder = job.reservedBy
                if (job.state == "reserved" or job.state == "active") and policy.retireManaged
                    and holder and not SC.Lifecycle.isGone(holder) then
                    job.assignedId = holder
                    local orderId = job.target and job.target.orderId
                    local order = policy.orderFamily and operations.orderByFamily(base, policy.orderFamily, orderId)
                    if order and not orderIsTerminal(order) then
                        local hasHolder, hasRetired
                        for _, worker in ipairs(order.workers) do
                            if worker == holder then hasHolder = true end
                            if worker == id then hasRetired = true end
                        end
                        -- Preserve the actual lease when the saved assignment
                        -- was stale, before removing its retired order member.
                        if hasRetired and not hasHolder then order.workers[#order.workers+1] = holder end
                    end
                end
            end
            return true
        end
        if policy.retireWorkerMethod then
            local retire, owner = SC.CampJobs.resolveMethod(policy.owner, policy.retireWorkerMethod, true)
            if not owner and not retire then return false, "base_work_cancel_unavailable" end
            return retire(job, id)
        end
        if policy.retireManaged and job.assignedId and job.assignedId ~= id then
            -- Preserve a different worker's explicit assignment and receipt.
            job.reservedBy, job.leaseUntil, job.state = nil, 0, "pending"
            if Lifecycle.jobEvents then Lifecycle.jobEvents.endJob(job, "cancelled") end
            return true
        end
        if BaseLife.releaseGoneWorkerJob(job, index, base) then return true end
        if visit then
            return SC.MedicalVisits.releaseGoneMedic(job, id)
        elseif not policy.retireRemove then
            local hook = SC.CampJobs.retireHook(policy)
            if base == activeBase() then
                local settled, why = SC.CampJobs.runSettlement(hook, job, id)
                if settled ~= true then return false, why end
            elseif not hook.allowAwayFromCamp then
                -- Transferable chores need their exact cargo reconciled first.
                return false
            end
            if job.assignedId == id then job.assignedId = nil end
            job.state, job.reservedBy, job.leaseUntil = "pending", nil, 0
            job.attempts, job.retryAt, job.blocker, job.updatedAt = 0, 0, nil, now()
            if Lifecycle.jobEvents then Lifecycle.jobEvents.endJob(job, "cancelled") end
            return true
        end
    end
    job.state, job.reservedBy, job.leaseUntil, job.updatedAt = "cancelled", nil, 0, now()
    table.remove(base.jobs, index)
    if Lifecycle.jobEvents then Lifecycle.jobEvents.endJob(job, "cancelled") end
    return true
end

function BaseLife.forgetGoneResident(id)
    local state = ensure()
    local resident = state.residents[id]
    local isGone = SC.BaseWork and SC.Lifecycle and SC.Lifecycle.isGone
    if not resident or not isGone or not isGone(id) then return false end
    local base = state.bases[resident.baseId]
    if base then
        for index = #base.jobs, 1, -1 do
            local job = base.jobs[index]
            -- A temporarily inaccessible receipt still belongs to its chore.
            -- Its ordinary maintenance retry is independent of camp staffing.
            if job then
                if SC.ChefHeat and SC.ChefHeat.recoverLegacyOven
                    and (job.assignedId == id or job.reservedBy == id) then
                    SC.ChefHeat.recoverLegacyOven(base, job)
                end
                retireResidentJob(base, job, index, id)
            end
        end
        for _, order in ipairs(productionFor(base).orders) do retireOrderWorker(base, "production", order, id) end
        for _, order in ipairs(workFor(base).orders) do retireOrderWorker(base, "gather_materials", order, id) end
    end
    state.residents[id] = nil
    residentAudit.remove(id)
    operations.structureChanged()
    bumpWorkConsistencyRevision()
    return true
end

local function reconcileExpiredJob(job)
    local reconcile = SC.BaseWork and SC.BaseWork.reconcileExpiredJob
    local settled, reason = false, "base_work_recovery_unavailable"
    if type(reconcile) == "function" then
        local called
        called, settled, reason = pcall(reconcile, job, job.reservedBy)
        if not called then settled, reason = false, settled end
    end
    if settled == true then return true end
    job.blocker = cleanText(reason, "expired_job_recovery_pending", 160)
    return false, job.blocker
end

local function releaseExpiredJob(job)
    -- A brief hotwire detour can outlast the camp lease. Keep the exact job
    -- with its worker while the unavailable-storage return is deferred.
    local hotwire = SC.VehicleHotwire
    if job.reservedBy and hotwire and hotwire.defersCampWork
        and hotwire.defersCampWork(U().resolveActor(job.reservedBy)) then
        return false, "camp_return_deferred"
    end
    if SC.CampJobs.waitsForOwner(job) then
        return false, "base_work_cancel_unavailable"
    end
    if job.state == "reserved" then
        if BaseLife.releaseGoneWorkerJob(job) then return true end
        if SC.CampJobs.isMedicalVisit(job) then
            local settled, reason = reconcileExpiredJob(job)
            if not settled then return false, reason end
        end
        job.state, job.reservedBy, job.leaseUntil = "pending", nil, 0
        job.updatedAt = now()
        bumpWorkConsistencyRevision()
        if Lifecycle.jobEvents then Lifecycle.jobEvents.endJob(job, "cancelled") end
        return true
    end
    if job.state ~= "active" then return false, "job_not_active" end
    local settled, reason = reconcileExpiredJob(job)
    if not settled then return false, reason end
    if job.state == "cancelled" then return true end
    job.state, job.reservedBy, job.leaseUntil = "pending", nil, 0
    job.updatedAt, job.blocker = now(), nil
    bumpWorkConsistencyRevision()
    if Lifecycle.jobEvents then Lifecycle.jobEvents.endJob(job, "cancelled") end
    return true
end

function BaseLife.jobFor(actorId)
    local base = activeBase()
    if not base then return nil end
    local current = now()
    for _, job in ipairs(base.jobs) do
        if (job.state == "reserved" or job.state == "active") and job.reservedBy == actorId then
            if job.leaseUntil > current then return job end
            local released = releaseExpiredJob(job)
            if released ~= true and (job.state == "active" or job.state == "reserved") then return job end
        end
    end
    return nil
end

local function orderOwnedJob(job)
    return SC.CampJobs.definition(job.type).orderFamily ~= nil
end

function BaseLife.outdoorNightRestricted()
    local base = activeBase()
    if not base or base.settings.workOutsideAtNight == true
        or type(getGameTime) ~= "function" then return false end
    local ok, gameTime = pcall(getGameTime)
    if not ok or not gameTime then return false end
    local hour, called = U().call(gameTime, "getTimeOfDay")
    hour = called and tonumber(hour) or nil
    if not hour then return false end
    hour = hour % 24
    return hour >= 21 or hour < 6
end

function BaseLife.isOutdoorSquare(subject)
    local square = U().loadedSquare(subject)
    if not square then return nil end
    local outside, called = U().call(square, "isOutside")
    if called then return outside == true end
    local room, roomCalled = U().call(square, "getRoom")
    if roomCalled then return room == nil end
    return nil
end

function BaseLife.outdoorJob(job)
    local base = activeBase()
    if not base or type(job) ~= "table" then return false end
    local policy = SC.CampJobs.definition(job.type)
    local rule = policy.outdoorRule
    if rule == "always" then return true end
    -- Putting finds away is storage work; only the pick is out in the field.
    if rule == "foraging" then return type(job.target) ~= "table" or job.target.store ~= true end
    local target = type(job.target) == "table" and job.target or nil
    if policy.owner == "ApiJobs" then
        -- The anchor is only the first waypoint. Indoor duty must also cover later
        -- steps and release a worker who is outside when the policy changes.
        for _, step in ipairs(target and target.steps or {}) do
            if step[1] == "moveTo" and BaseLife.isOutdoorSquare(step) ~= false then return true end
        end
        local worker = job.reservedBy and U().resolveActor and U().resolveActor(job.reservedBy)
        if worker and BaseLife.isOutdoorSquare(worker) == true then return true end
    end
    if target and target.x ~= nil and target.y ~= nil then
        local outside = BaseLife.isOutdoorSquare(target)
        if outside ~= nil then return outside end
    end
    local order = orderOwnedJob(job) and orderForJob(base, job) or nil
    local zoneId = target and target.zoneId or (order and order.zoneId)
    local zone = zoneId and findById(base.zones, zoneId) or nil
    if zone then
        if zone.kind == "lumber" or zone.kind == "farm" or zone.kind == "fishing"
            or zone.kind == "burial" or zone.kind == "pyre" then return true end
        local center = { x = math.floor((zone.x1 + zone.x2) / 2),
            y = math.floor((zone.y1 + zone.y2) / 2), z = zone.z }
        return BaseLife.isOutdoorSquare(center) == true
    end
    return rule == "ifUnknown"
end

local function cleaningJobReady(actor, job)
    if not actor then return false end
    local target = job.target
    if type(target) ~= "table" then return false end
    local loans = target.cleanLoans
    if type(loans) == "table" and (loans.tool or loans.liquid or loans.concentrate or loans.water) then
        return true
    end
    local square = U().gridSquare(target.x, target.y, target.z)
    if not square then return false end
    if select(1, U().call(square, "haveStains")) == false then return true end
    local downtime, work = SC.Downtime, SC.BaseWork
    if not downtime or type(downtime.canCleanAt) ~= "function" then return false end
    if SC.CleaningSupplies and work and type(work.cleaningSuppliesAvailable) == "function" then
        -- The unified supply survey checks both carried and stored materials.
        -- Checking carried tools separately advances the same survey twice.
        return downtime.canCleanAt(actor, square, true) == true
            and work.cleaningSuppliesAvailable(actor, job) == true
    end
    return downtime.canCleanAt(actor, square) == true
        or work and type(work.cleaningSuppliesAvailable) == "function"
            and work.cleaningSuppliesAvailable(actor, job) == true
            and downtime.canCleanAt(actor, square, true) == true
end

local function jobScore(actorId, job, settlementId)
    if not BaseLife.workPermitted(actorId, job) then return -math.huge end
    if SC.BaseWatch and SC.BaseWatch.isLeaderId
        and SC.BaseWatch.isLeaderId(actorId)
        and BaseLife.outdoorJob(job) then return -math.huge end
    local policy = SC.CampJobs.definition(job.type)
    if policy.claimMethod then
        local claim, owner = SC.CampJobs.resolveMethod(policy.owner, policy.claimMethod, true)
        if (not owner and not claim) or not claim(job) then return -math.huge end
    end
    if policy.chefOnlyUnlessCleanup and not SC.CampJobs.heatCleanup(job)
        and (ensure().residents[actorId] or {}).role ~= "chef" then
        return -math.huge
    end
    if policy.assignedRole and ((ensure().residents[actorId] or {}).role ~= policy.assignedRole
        or job.assignedId ~= actorId or (policy.requiresReach and not BaseLife.jobAllowsWorkReach(job))) then
        return -math.huge
    end
    if policy.checkRecipeRole and (job.assignedId ~= actorId or not SC.CampCraft
        or not SC.CampCraft.allows((ensure().residents[actorId] or {}).role, job.recipeId)) then
        return -math.huge
    end
    if BaseLife.outdoorNightRestricted() and BaseLife.outdoorJob(job)
        and not (SC.AnimalWork and SC.AnimalWork.nightClosingJob(job)) then
        return -math.huge
    end
    if orderOwnedJob(job) then
        local order = orderForJob(activeBase(), job)
        local toolReturnOnly = policy.allowsToolReturn and type(job.target) == "table"
            and job.target.toolReturnOnly == true and type(job.target.productionTools) == "table"
        -- A blocked production order reopens itself once its job retry is
        -- due, so its job stays claimable exactly like a blocked gather job.
        if not order or (not toolReturnOnly and order.state ~= "running"
            and not (policy.orderFamily == "production" and order.state == "blocked"
                and (tonumber(order.retryAt) or 0) <= now())) then
            return -math.huge
        end
        local assigned = false
        for _, workerId in ipairs(type(order.workers) == "table" and order.workers or {}) do
            if workerId == actorId then assigned = true break end
        end
        if not assigned and not toolReturnOnly then return -math.huge end
    end
    local resident = ensure().residents[actorId] or { role = "generalist" }
    local role = BaseLife.ROLES[resident.role] and resident.role or "generalist"
    if role == "corpsekeeper"
        and policy.giveWayToBodies
        and autonomousBodyUrgencyBaseId == (activeBase() or {}).id
        and now() < (autonomousBodyUrgencyUntil or 0) then
        return -math.huge
    end
    local score = job.priority * 20 + ((policy.affinity and policy.affinity[role]) or 0)
    if job.id == settlementId then score = score + 500 end
    if job.assignedId == actorId then score = score + 100 end
    if job.assignedId ~= nil and job.assignedId ~= actorId then return -math.huge end
    if policy.stockBatch and not SC.CampJobs.isSingleItemTransfer(job)
        and not SC.CampJobs.stockBatchReceipt(job)
        and SC.CampJobs.stockBatchInventoryPending(actorId) then return -math.huge end
    if policy.checkClaimAffinity and SC.LogYard and not SC.LogYard.canClaim(job, actorId) then
        return -math.huge
    end
    local record = SC.Registry and SC.Registry.byId and SC.Registry.byId(actorId) or nil
    if policy.checkCleaningSupplies and not cleaningJobReady(record and record.actor, job) then
        return -math.huge
    end
    local personality = record and type(record.state) == "table"
        and type(record.state.personality) == "table" and record.state.personality or nil
    local background = personality and personality.background or (record and record.background)
    if background and SC.Background and type(SC.Background.baseJobModifier) == "function" then
        score = score + SC.Background.baseJobModifier(background, job.type)
    end
    if policy.modifyFarmScore and SC.FarmWork
        and type(SC.FarmWork.jobModifier) == "function" then
        local modifier, eligible = SC.FarmWork.jobModifier(actorId, job, resident, record)
        if eligible == false then return -math.huge end
        score = score + (tonumber(modifier) or 0)
    end
    if record and record.actor and type(job.target) == "table" then
        score = score - math.min(20, U().distance(record.actor, job.target) * 0.2)
    end
    return score
end

-- Read-only arbitration hint. Assigned urgent work and hutch door safety must not wait behind
-- repeated optional shelving/packing trips. The ordinary claim still performs
-- all ownership, expiry, order and policy checks before anything is changed.
function BaseLife.priorityWorkFor(actorId)
    local base, current = activeBase(), now()
    local resident = ensure().residents[actorId]
    if not base or not resident or resident.duty ~= true
        or (ensure().restrictions[actorId] and ensure().restrictions[actorId] ~= "watch") then return nil end
    local best, bestScore
    for _, job in ipairs(base.jobs) do
        local assigned = job.assignedId == actorId or job.reservedBy == actorId
        local door=SC.AnimalWork and SC.AnimalWork.doorJob(job)
        local milk=SC.AnimalWork and SC.AnimalWork.urgentMilkJob and SC.AnimalWork.urgentMilkJob(job)
        local policy = SC.CampJobs.definition(job.type)
        local wanted = job.priority >= 4 or policy.prioritize or assigned and policy.prioritizeAssigned
        local due = job.state == "pending" or ((job.state == "reserved" or job.state == "active")
                and job.reservedBy == actorId and job.leaseUntil > current)
            or BaseLife.jobRetryDue(job, current)
        if (assigned or door or milk) and wanted and due then
            local score = jobScore(actorId, job)
            if score > -math.huge and (not bestScore or score > bestScore) then
                best, bestScore = job, score
            end
        end
    end
    return best
end

function BaseLife.claimJob(actorId, accept)
    local base, current = activeBase(), now()
    local resident = ensure().residents[actorId]
    if not base or not resident or resident.duty ~= true then return nil, "not_on_base_duty" end
    if ensure().restrictions[actorId] and ensure().restrictions[actorId] ~= "watch" then
        return nil, "infection_restriction"
    end
    -- Restored or legacy rows may contain a gather job whose assigned worker
    -- has already left the order. Retire it once instead of letting duty-on
    -- repeatedly claim, fail and block the stale row.
    local staleRemoved = false
    for index = #base.jobs, 1, -1 do
        local job = base.jobs[index]
        if orderOwnedJob(job) then
            local order = orderForJob(base, job)
            local assigned = false
            for _, workerId in ipairs(order and type(order.workers) == "table"
                and order.workers or {}) do
                if workerId == job.assignedId then assigned = true break end
            end
            local returningTools = SC.CampJobs.definition(job.type).allowsToolReturn and type(job.target) == "table"
                and job.target.toolReturnOnly and job.target.productionTools
            if not returningTools and (not order or orderIsTerminal(order) or not assigned) then
                table.remove(base.jobs, index)
                if Lifecycle.jobEvents then Lifecycle.jobEvents.endJob(job, "cancelled") end
                staleRemoved = true
            end
        end
    end
    if staleRemoved then bumpWorkConsistencyRevision() end
    local existing = BaseLife.jobFor(actorId)
    if existing then
        if not BaseLife.workPermitted(actorId, existing) then return nil, "infection_restriction" end
        if SC.CampJobs.waitsForOwner(existing, "releaseAffinity") then
            return nil, "base_work_cancel_unavailable"
        end
        return existing, "existing_job"
    end
    local actor = U().resolveActor and U().resolveActor(actorId)
    local settlement = actor and SC.Production and SC.Production.settlementFor
        and SC.Production.settlementFor(actor)
    -- Retirement can remove jobs. Finish those lease transitions before the
    -- forward scoring pass so it sees the immediately following live job.
    for index = #base.jobs, 1, -1 do
        local job = base.jobs[index]
        if job and (job.state == "reserved" or job.state == "active") and job.leaseUntil <= current then
            releaseExpiredJob(job)
        end
    end
    local best, bestScore
    for _, job in ipairs(base.jobs) do
        local policy = SC.CampJobs.definition(job.type)
        local waiting = SC.CampJobs.waitsForOwner(job, "releaseAffinity", true)
            or (policy.floorStorage and SC.CampJobs.waitsForOwner(job, "update", true))
        -- Older saves may already have parked a farm job after repeated
        -- streaming/supply failures. Migrate it on the next work scan.
        if not waiting and job.state == "blocked" and (job.attempts or 0) > 0
            and operations.retryVerdict(job, job.blocker, "delay") then
            job.attempts, job.retryAt, job.updatedAt = 0, current, current
        end
        if (job.state == "pending" or BaseLife.jobRetryDue(job, current))
            and not waiting
            and (accept==nil or accept(job)==true) then
            -- A restored or expired unload may still name its first worker.
            -- Let another resident claim it once that worker is loaded and
            -- the exact cargo/action recovery check says there is no owner.
            local fuelWork = SC.CampJobs.exactCargoOwner(job.type)
            if fuelWork and job.assignedId ~= nil
                and type(fuelWork.releaseAffinity) == "function" then
                fuelWork.releaseAffinity(U().resolveActor(job.assignedId), job)
            end
            if type(job.target) == "table" and job.target.yardUnstack
                and SC.LogYard and SC.LogYard.releaseUnstackAffinity then
                SC.LogYard.releaseUnstackAffinity(U().resolveActor(job.assignedId), job)
            end
            local score = jobScore(actorId, job, settlement and settlement.id)
            if score > -math.huge and (bestScore == nil or score > bestScore
                or (score == bestScore and tostring(job.id) < tostring(best.id)))
                and (not policy.floorStorage or job.state ~= "blocked" or not SC.FloorSort
                    or not SC.FloorSort.retryReady or SC.FloorSort.retryReady(actor, job)) then
                best, bestScore = job, score
            end
        end
    end
    if not best or bestScore == -math.huge then return nil, "no_base_job" end
    best.state, best.reservedBy = "reserved", actorId
    best.leaseUntil = current + (U().config("baseJobLeaseMs"))
    best.updatedAt, best.blocker = current, nil
    if SC.WorkVoice and type(SC.WorkVoice.jobEvent) == "function" then
        pcall(SC.WorkVoice.jobEvent, "start", best, actorId)
    end
    if Lifecycle.jobEvents then Lifecycle.jobEvents.beginJob(best, actorId) end
    return best, "job_claimed"
end

function BaseLife.touchJob(id, actorId, state)
    local job = BaseLife.job(id)
    if not job or job.reservedBy ~= actorId then return false, "job_not_owned" end
    if state ~= nil and state ~= "reserved" and state ~= "active" then return false, "invalid_job_state" end
    job.state = state or job.state
    job.leaseUntil = now() + (U().config("baseJobLeaseMs"))
    -- Recovery may leave a diagnostic blocker on an active lease. Once its
    -- owner is updating the job again, that blocker is no longer current.
    job.updatedAt, job.blocker = now(), nil
    return true, job
end

local function radioUpdateAvailable()
    return SC.CampJobs.radioUpdateAvailable()
end

local function unavailableRadioJob(job, reason)
    return SC.CampJobs.matchRetryRule("radio", job, reason) ~= nil
end

function operations.pauseUnavailableRadio(job, workerId, reason)
    -- An active supervisor still has the radio's own cleanup callback even
    -- when the module is missing. Release only this shift's keyboard.
    local actor = U().resolveActor(workerId)
    local supervisor = SC.ActionSupervisor
    if not actor or not supervisor then return true end
    if type(supervisor.peekOwner) ~= "function" then return false, "camp_job_pause_unavailable" end
    if supervisor.peekOwner(actor) ~= "radio_work" then return true end
    if type(supervisor.current) ~= "function" or type(supervisor.cancel) ~= "function" then
        return false, "camp_job_pause_unavailable"
    end
    local token = supervisor.current(actor)
    if not token or token.owner ~= "radio_work" then return true end
    local objectId = type(job.target) == "table" and job.target.objectId
    if not objectId or not token.targetKey then return false, "camp_job_pause_unavailable" end
    if token.targetKey ~= objectId then return true end
    return supervisor.cancel(actor, reason)
end

function operations.pauseJobLease(job, policy, reason)
    local id, state, leaseUntil = job.id, job.state, job.leaseUntil
    local holder, assignee = job.reservedBy, job.assignedId
    local worker = holder or assignee
    if worker == nil then return true end
    local pause = SC.CampJobs.resolveMethod(policy.owner, "pauseJob")
    local paused, why
    if pause then
        paused, why = pause(job, worker, reason)
    elseif unavailableRadioJob(job, reason) and not radioUpdateAvailable() then
        paused, why = operations.pauseUnavailableRadio(job, worker, reason)
    elseif policy.requirePauseOwner and holder ~= nil then
        return false, "camp_job_pause_unavailable"
    else
        return true
    end
    if paused ~= true then return false, why or "camp_job_pause_pending" end
    -- A native cleanup can synchronously give an urgent action the actor.
    if BaseLife.job(id) ~= job or job.reservedBy ~= holder or job.assignedId ~= assignee
        or job.state ~= state or job.leaseUntil ~= leaseUntil then
        return false, "camp_job_changed_during_pause"
    end
    return true
end

function BaseLife.releaseJob(id, actorId, reason)
    local job = BaseLife.job(id)
    if not job or (actorId ~= nil and job.reservedBy ~= actorId) then return false, "job_not_owned" end
    if SC.CampJobs.waitsForOwner(job, "release") then
        return false, "base_work_cancel_unavailable"
    end
    local policy = SC.CampJobs.definition(job.type)
    if policy.pauseOnRelease then
        local paused, why = operations.pauseJobLease(job, policy, reason or "job_released")
        if paused ~= true then return false, why end
    end
    if (SC.CampJobs.isMedicalVisit(job))
        or (policy.cancelBatchOnRelease and job.target and job.target.dressingBatch)
        or (policy.cancelOnLeaseExit and job.reservedBy) then
        local stopped, why = SC.BaseWork.cancelJob(id, actorId or job.reservedBy, reason or "job_released")
        if stopped ~= true then return false, why end
        if why == "dressing_wash_quarantined" then return true, job end
    end
    local fuelWork = SC.CampJobs.exactCargoOwner(job.type)
    local retainedCargo
    if fuelWork and job.assignedId ~= nil and type(job.target) == "table" then
        local owner = U().resolveActor(job.assignedId)
        if type(fuelWork.cancel) ~= "function" then
            return false, "fuel_work_cancel_unavailable"
        end
        local settled, settleReason = fuelWork.cancel(owner, job,
            policy.forwardReleaseReason and reason or nil)
        if settled ~= true then return false, settleReason end
        if settleReason == "base_cargo_retained" then retainedCargo = settleReason end
    end
    job.state, job.reservedBy, job.leaseUntil = "pending", nil, 0
    job.blocker = reason and cleanText(reason, "released", 160) or nil
    job.updatedAt = now()
    if Lifecycle.jobEvents then Lifecycle.jobEvents.endJob(job, "cancelled") end
    return true, job, retainedCargo
end

function BaseLife.releaseUnleasedStackJobs(actorId, reason)
    if actorId == nil then return true end
    local base = activeBase()
    local retainedCargo
    -- Save normalization drops the lease, but exact inputs still belong to
    -- the saved stack worker until its receipt is settled.
    for _, job in ipairs(base and base.jobs or {}) do
        if job.type == "stack_logs" and job.assignedId == actorId
            and job.reservedBy == nil and (job.state == "pending" or job.state == "blocked") then
            local released, why, cargoReason = BaseLife.releaseJob(job.id, nil, reason)
            if released ~= true then return false, why end
            retainedCargo = retainedCargo or cargoReason
        end
    end
    return true, nil, retainedCargo
end

function BaseLife.blockJob(id, actorId, reason, retryMs)
    local job = BaseLife.job(id)
    if not job or (actorId ~= nil and job.reservedBy ~= actorId) then return false, "job_not_owned" end
    if SC.CampJobs.waitsForOwner(job, "releaseAffinity") then
        return false, "base_work_cancel_unavailable"
    end
    local policy = SC.CampJobs.definition(job.type)
    if policy.pauseOnBlock then
        local paused, why = operations.pauseJobLease(job, policy, reason or "job_blocked")
        if paused ~= true then return false, why end
    end
    -- A blocked dressing wash keeps its exact batch for the same medic.
    -- The washing controller pins an ambiguous batch for review separately.
    if (SC.CampJobs.isMedicalVisit(job))
        or (policy.cancelOnLeaseExit and job.reservedBy) then
        local stopped, why = SC.BaseWork.cancelJob(id, actorId or job.reservedBy, reason or "job_blocked")
        if stopped ~= true then return false, why end
    end
    -- Keep the worker for the report: a playtest log said a barricade timed
    -- out twice but not whose approach failed.
    local worker = actorId or job.reservedBy
    local fuelWork = SC.CampJobs.exactCargoOwner(job.type)
    if worker ~= nil and fuelWork and type(job.target) == "table"
        and type(fuelWork.releaseAffinity) == "function" then
        fuelWork.releaseAffinity(U().resolveActor(worker), job)
    end
    job.state, job.reservedBy, job.leaseUntil = "blocked", nil, 0
    job.blocker = cleanText(reason, "blocked", 160)
    local blocker = job.blocker
    -- The worker requests policy timing after the reason has been saved.
    -- Numeric overrides and direct calls without a delay retain their meaning.
    if retryMs == BaseLife.REQUESTED_RETRY then
        retryMs = BaseLife.requestedRetryMs(job, blocker, policy)
    end
    job.haulScanChanges = job.blocker == "haul_scan_changed"
        and math.min(3, (tonumber(job.haulScanChanges) or 0) + 1) or 0
    local storageFull = SC.CampJobs.storageFullReason(job.blocker)
    if storageFull and not job.fullAlertSpoken and worker ~= nil then
        local speaker = U().resolveActor(worker)
        local player = type(getPlayer) == "function" and getPlayer() or nil
        if speaker and player and U().distance(speaker, player) <= 9 then
            local line = type(getText) == "function"
                and getText("UI_SC_Base_StorageFullSpeech")
                or "The storage is full. I will wait for space."
            -- IsoPlayer:Say can attach an NPC's bubble to the local player.
            -- Use the companion's own chat element, as other dialogue does.
            if U().say(speaker, line) then job.fullAlertSpoken = true end
        end
    end
    if policy.floorStorage and not job.fullAlertSpoken and worker ~= nil
        and (job.blocker == "floor_storage_missing"
            or job.blocker == "floor_trash_pile_missing") then
        local speaker = U().resolveActor(worker)
        local player = type(getPlayer) == "function" and getPlayer() or nil
        if speaker and player and U().distance(speaker, player) <= 9 then
            local key = job.blocker == "floor_trash_pile_missing"
                and "UI_SC_Base_FloorTrashMissingSpeech"
                or "UI_SC_Base_FloorStorageMissingSpeech"
            local line = type(getText) == "function" and getText(key)
                or "I need a marked place to put these items."
            if U().say(speaker, line) then job.fullAlertSpoken = true end
        end
    end
    local transientDelay, _, _, _, _, _, _, retryFloor = operations.retryVerdict(job, blocker, "delay")
    local _, animalDelay = SC.CampJobs.matchRetryRule("blockOverride", job, blocker, policy)
    if animalDelay then
        retryMs = animalDelay
        if not retryFloor then transientDelay = animalDelay end
    end
    -- Storage-full and missing-floor warnings above already said their piece.
    local crowd = SC.CampJobs.matchRetryRule("crowd", job, blocker, policy)
    if worker ~= nil and not storageFull and not transientDelay and not crowd
        and not (policy.floorStorage and (job.blocker == "floor_storage_missing"
            or job.blocker == "floor_trash_pile_missing"))
        and SC.WorkVoice and type(SC.WorkVoice.jobEvent) == "function" then
        pcall(SC.WorkVoice.jobEvent, "blocked", job, worker)
    end
    job.updatedAt = now()
    if crowd then
        job.dynamicBlocks = math.min(DYNAMIC_BLOCK_LIMIT, (job.dynamicBlocks or 0) + 1)
        local delay = job.dynamicBlocks < DYNAMIC_BLOCK_LIMIT and crowd.delayMs
            or U().config("baseJobBlockedRetryMs")
        job.retryAt = job.updatedAt + delay
    else
        job.dynamicBlocks = nil
        job.attempts = transientDelay and 0 or (job.attempts or 0) + 1
        -- Nothing a worker does can bring the object back, so stop pulling them off
        -- other work to look. The player can still retry or cancel it.
        local _, _, parkNow, _, _, rearmed = operations.retryVerdict(job, job.blocker, "forcePark")
        if parkNow then
            job.attempts = U().config("baseJobParkAfterFailures")
        end
        if rearmed then job.navigationRecovery.rearmed = nil end
        if BaseLife.noteJobNavigationFailure then BaseLife.noteJobNavigationFailure(job, worker) end
        -- Safe ordinary work gets one attempt per longer pause after exhausting
        -- its initial failure budget. Keep the attempt count across reloads.
        local delay = math.max(1000, integer(retryMs, U().config("baseJobRetryMs")))
        if transientDelay then
            job.retryAt = now() + math.max(delay, transientDelay)
        elseif operations.parkedJobAutoRetries(job) then
            job.retryAt = now() + math.max(delay, U().config("baseJobBlockedRetryMs"))
        else
            local cap = math.max(delay, U().config("baseJobRetryMaxMs"))
            local backoff = math.min(cap, delay * 2 ^ math.min(job.attempts - 1, 16))
            job.retryAt = now() + math.max(retryFloor or 0, backoff)
        end
    end
    if SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
        SC.Diagnostics.report("base-job", job.id,
            "blocked " .. tostring(job.type), worker ~= nil
                and job.blocker .. " worker=" .. tostring(worker) or job.blocker)
    end
    if Lifecycle.jobEvents then Lifecycle.jobEvents.endJob(job, "failed") end
    return true, job
end

-- A successful item deposit proves the storage-full interval ended. Keep the
-- warning latched through retries and navigation, which do not prove room.
function BaseLife.noteJobStorageProgress(id, actorId)
    local job = BaseLife.job(id)
    if not job or job.reservedBy ~= actorId then return false, "job_not_owned" end
    job.fullAlertSpoken = false
    job.haulScanChanges = 0
    job.dynamicBlocks = nil
    return true
end

function BaseLife.completeJob(id, actorId, result)
    local base = activeBase()
    local job, index
    if base then job, index = findById(base.jobs, id) end
    if not base or not job or (actorId ~= nil and job.reservedBy ~= actorId) then
        return false, "job_not_owned"
    end
    if SC.CampJobs.waitsForOwner(job, "update") then
        return false, "base_work_cancel_unavailable"
    end
    if SC.CampJobs.isMedicalVisit(job) then
        local stopped, why = SC.BaseWork.cancelJob(id, actorId or job.reservedBy, "medical_visit_completed")
        if stopped ~= true then return false, why end
    end
    job.state, job.reservedBy, job.leaseUntil = "completed", nil, 0
    job.updatedAt, job.blocker = now(), nil
    base.completed[#base.completed + 1] = {
        id = job.id, type = job.type, actorId = actorId, completedAt = job.updatedAt,
        result = cleanText(result, "completed", 96),
    }
    while #base.completed > 24 do table.remove(base.completed, 1) end
    table.remove(base.jobs, index)
    if SC.WorkVoice and type(SC.WorkVoice.jobEvent) == "function" then
        pcall(SC.WorkVoice.jobEvent, "done", job, actorId)
    end
    if Lifecycle.jobEvents then Lifecycle.jobEvents.endJob(job, "completed") end
    return true, job
end

function BaseLife.cancelJob(id, outcome, cancelReason)
    local base = activeBase()
    local job, index
    if base then job, index = findById(base.jobs, id) end
    if not job then return false, "unknown_job" end
    if job.state == "manual" then return false, "player_build_in_progress" end
    if SC.CampJobs.waitsForOwner(job, "cancel") then
        return false, "base_work_cancel_unavailable"
    end
    if BaseLife.releaseGoneWorkerJob(job, index) then return true, job end
    if type(job.target) == "table" and job.target.yardUnstack and SC.LogYard then
        local actor = U().resolveActor(job.target.yardUnstack.ownerId)
        local stopped, reason = SC.LogYard.cancelUnstack(actor, job)
        if stopped ~= true then return false, reason end
    end
    local hook = SC.CampJobs.cancelHook(job)
    if hook then
        if hook.ownsRemoval then return SC.CampJobs.runSettlement(hook, job) end
        local settled, reason = SC.CampJobs.runSettlement(hook, job, job.reservedBy, cancelReason)
        if settled ~= true then return false, reason or hook.fallback end
    end
    job.state, job.reservedBy, job.leaseUntil = "cancelled", nil, 0
    job.updatedAt = now()
    table.remove(base.jobs, index)
    if Lifecycle.jobEvents then Lifecycle.jobEvents.endJob(job, outcome == "failed" and "failed" or "cancelled") end
    return true, job
end

function operations.roleLossJobsFor(base, actorId, role)
    local ids, leased = {}, {}
    for _, job in ipairs(base.jobs or {}) do
        local rule = SC.CampJobs.roleLossRule(job, role)
        local assigned = rule and job.assignedId == actorId
        local lease = rule == "cancel_assigned_release_leased" and job.reservedBy == actorId
        if assigned or lease then
            local allowed, reason = SC.CampJobs.canSettleRoleLoss(job)
            if allowed ~= true then return nil, nil, reason end
            local group = assigned and ids or leased
            group[#group + 1] = job.id
        end
    end
    return ids, leased
end

-- Group orders check every affected resident before applying any job changes.
function BaseLife.canChangeResidentJobs(actorId, role, duty)
    local base = activeBase()
    if not base then return true end
    local resident = ensure().residents[actorId]
    if not resident or (duty == true and (role == nil or role == resident.role)) then
        return true
    end
    -- The same role guard as a single resident's change, such as a hot oven.
    local allowed, guard = SC.CampJobs.canLeaveDuty(actorId, resident.role)
    if allowed ~= true then return false, guard end
    local ids, _, reason = operations.roleLossJobsFor(base, actorId, resident.role)
    return ids ~= nil, reason
end

local function cancelRoleJobsFor(actorId, role)
    local base = activeBase()
    if not base then return true end
    local allowed, reason = SC.CampJobs.canLeaveDuty(actorId, role)
    if allowed ~= true then return false, reason end

    local ids, leased, jobReason = operations.roleLossJobsFor(base, actorId, role)
    if not ids then return false, jobReason end
    -- Release leases first, keeping each group in queue order.
    for _, jobId in ipairs(leased) do
        local okay, reason = BaseLife.releaseJob(jobId, actorId)
        if okay ~= true then return false, reason end
    end
    for _, jobId in ipairs(ids) do
        local okay, reason = BaseLife.cancelJob(jobId)
        if okay ~= true then return false, reason end
    end
    return true
end

-- A job whose own cancel refuses can still settle for abandon through the
-- method its type declares. A safety reason always keeps the camp in place.
function operations.settleAbandonedJob(base, job, reason)
    if SC.CampJobs.ABANDON_SAFETY_REASONS[reason] then return false, reason end
    local policy = SC.CampJobs.definition(job.type)
    local method = policy.settleAbandon and policy.settleAbandon[reason]
    local settle = method and SC.CampJobs.resolveMethod(policy.owner, method)
    if not settle or findById(base.jobs, job.id) ~= job then
        return false, reason
    end
    local settled, why = settle(job, job.reservedBy or job.assignedId)
    if settled ~= true then return false, why or reason end
    local current, index = findById(base.jobs, job.id)
    if current ~= job then return false, "camp_job_changed_during_pause" end
    job.state, job.reservedBy, job.leaseUntil, job.updatedAt = "cancelled", nil, 0, now()
    table.remove(base.jobs, index)
    if Lifecycle.jobEvents then Lifecycle.jobEvents.endJob(job, "cancelled") end
    return true
end

-- Steps commit in order. If a later action refuses, keep the completed
-- settlements and leave the camp in place, so another attempt can continue.
operations.abandonSteps = {
    function()
        if SC.BaseWatch and SC.BaseWatch.current and SC.BaseWatch.current() then
            return false, "base_watch_active"
        end
        return true
    end,
    function(base)
        if base.chefOwnedHeat and SC.ChefHeat then
            local cooker, reason = SC.ChefHeat.resolve(base.chefOwnedHeat)
            if cooker and SC.ChefHeat.lit(cooker) or not cooker and reason ~= "chef_cooker_replaced" then
                return false, "chef_fire_shutdown_pending"
            end
            base.chefOwnedHeat = nil
        end
        if SC.ChefHeat and SC.ChefHeat.ownedOvensPending then
            for _, job in ipairs(base.jobs) do SC.ChefHeat.recoverLegacyOven(base, job) end
            if SC.ChefHeat.ownedOvensPending(base) then return false, "chef_oven_shutdown_pending" end
        end
        return true
    end,
    function(base)
        for _, job in ipairs(base.jobs) do
            if job.state == "manual" then return false, "player_build_in_progress" end
        end
        return true
    end,
    function()
        return SC.CampJobs.prepareAbandon()
    end,
    function(base)
        local function orderIds(owner)
            local ids = {}
            for _, order in ipairs(owner and owner.orders or {}) do
                if not orderIsTerminal(order) then ids[#ids + 1] = order.id end
            end
            return ids
        end
        for _, id in ipairs(orderIds(productionFor(base))) do
            if productionOrderIn(base, id) then
                local okay, reason = BaseLife.cancelProductionOrder(id)
                if okay ~= true then return false, reason or "base_abandon_cancel_failed" end
            end
        end
        for _, id in ipairs(orderIds(workFor(base))) do
            if workOrderIn(base, id) then
                local okay, reason = BaseLife.cancelGatherOrder(id)
                if okay ~= true then return false, reason or "base_abandon_cancel_failed" end
            end
        end
        return true
    end,
    function(base)
        local jobIds = {}
        for _, job in ipairs(base.jobs) do jobIds[#jobIds + 1] = job.id end
        for _, id in ipairs(jobIds) do
            local job, index = findById(base.jobs, id)
            local policy = job and SC.CampJobs.definition(job.type)
            if policy and (policy.abandonMethod or policy.removeOnAbandon) then
                -- Orders and camp-wide receipts were settled in the earlier steps.
                table.remove(base.jobs, index)
                if Lifecycle.jobEvents then Lifecycle.jobEvents.endJob(job, "cancelled") end
            elseif job and job.state ~= "completed" and job.state ~= "cancelled" then
                local okay, reason = BaseLife.cancelJob(id)
                if okay ~= true then
                    local settled, why = operations.settleAbandonedJob(base, job, reason)
                    if settled ~= true then return false, why or "base_abandon_cancel_failed" end
                end
            end
        end
        return true
    end,
    function(base)
        if SC.FishingNets then
            local settled, reason = SC.FishingNets.abandon(base)
            if not settled then return false, reason end
        end
        return true
    end,
    function(base, state)
        local steps = SC.WorkSteps
        if steps and steps.hasActive() then
            local settled, reason = steps.cancelAll("camp_abandoned")
            if settled ~= true then return false, reason end
        end
        local leaving = {}
        for id, resident in pairs(state.residents) do
            if resident.baseId == base.id then leaving[#leaving + 1] = id end
        end
        for _, id in ipairs(leaving) do
            if state.residents[id].duty == true then BaseLife.setDuty(id, false) end
        end
        -- A resident belongs to its camp, and a save refuses one that names a camp
        -- that no longer exists. Joining the next camp assigns a role afresh.
        for _, id in ipairs(leaving) do
            state.residents[id] = nil
            residentAudit.remove(id)
        end
        return true
    end,
}

-- Leave the active camp while keeping its buildings and stored items.
function BaseLife.abandon()
    local state, base = ensure(), activeBase()
    if not base then return false, "base_missing" end
    for _, step in ipairs(operations.abandonSteps) do
        local okay, reason = step(base, state)
        if okay ~= true then return false, reason end
    end
    local farmZones = {}
    for _, zone in ipairs(base.zones) do
        if zone.kind == "farm" then farmZones[#farmZones + 1] = zone.id end
    end
    state.bases[base.id], state.activeBaseId = nil, nil
    draftZone = nil
    operations.reset()
    if SC.FarmWork and type(SC.FarmWork.zoneRemoved) == "function" then
        for _, id in ipairs(farmZones) do pcall(SC.FarmWork.zoneRemoved, id) end
    end
    bumpWorkConsistencyRevision()
    BaseLife.noteHistory("base_abandoned", { baseId = base.id, name = base.name })
    return true, base
end

function BaseLife.retryJob(id)
    local job = BaseLife.job(id)
    if not job then return false, "unknown_job" end
    if job.type == "gather_materials" and type(job.target) == "table"
        and job.target.orderId then
        return BaseLife.retryGatherOrder(job.target.orderId)
    end
    if job.type == "production" and type(job.target) == "table"
        and job.target.orderId and not (job.target.toolReturnOnly and job.target.productionTools) then
        return BaseLife.retryProductionOrder(job.target.orderId)
    end
    if job.state ~= "blocked" then return false, "job_not_blocked" end
    local _, _, _, _, _, _, radioRefusal = operations.retryVerdict(job, job.blocker, "manualRadio")
    if radioRefusal then return false, job.blocker end
    if SC.CampJobs.waitsForOwner(job, "releaseAffinity") then
        return false, "base_work_cancel_unavailable"
    end
    local _, _, _, _, _, _, review = operations.retryVerdict(job, job.blocker, "manualReview")
    if review then
        -- Let cancellation settle the exact receipt without replaying native work.
        return BaseLife.cancelJob(id)
    end
    if job.type == "stack_logs" and SC.LogYard and SC.LogYard.retrySupplies then
        SC.LogYard.retrySupplies()
    end
    job.state, job.retryAt, job.blocker = "pending", 0, nil
    job.attempts, job.haulScanChanges, job.updatedAt = 0, 0, now()
    job.dynamicBlocks = nil
    if type(job.navigationRecovery) == "table" then
        job.navigationRecovery.generation, job.navigationRecovery.changed = 1, false
        job.navigationRecovery.rearmed = nil
    end
    if job.type == "production" and SC.Production and SC.Production.retryOrder then
        SC.Production.retryOrder(job.target.orderId)
    end
    return true, job
end

-- Repeated failures exhaust the initial quick attempts. Safe ordinary work
-- remains paused until its saved retryAt; other blockers need player review.
-- Gather and production jobs follow their order's own retry, pause and
-- cancel controls instead.
-- Retry decisions use the saved blocker. Choose the caller's phase so a
-- simple delay or automatic-retry read does not inspect unrelated owners.
function operations.retryVerdict(job, reason, phase)
    if phase == "delay" then
        local delay, retryFloor = transientJobDelay(job, reason)
        return delay, delay ~= nil, false, false, false, nil, nil, retryFloor
    end
    if phase == "forcePark" then
        local rule = SC.CampJobs.matchRetryRule("forcePark", job, reason)
        return nil, false, rule ~= nil, false, false, rule and rule.consumeRearm
    end
    if phase == "manualRadio" then
        local unavailable = SC.CampJobs.matchRetryRule("radio", job, reason) ~= nil
            and not SC.CampJobs.radioUpdateAvailable()
        return nil, false, false, false, false, nil, unavailable
    end
    if phase == "manualReview" then
        local review = SC.CampJobs.matchRetryRule("manualReview", job, reason) ~= nil
        return nil, false, false, false, false, nil, review
    end
    if type(job) ~= "table" or job.state ~= "blocked"
        or SC.CampJobs.matchRetryRule("order", job, reason) then
        return nil, false, false, false, false
    end
    if phase == "automatic" then
        return nil, false, false, SC.CampJobs.retryAutomatic(job, reason), false
    end

    local delay, retryFloor = transientJobDelay(job, reason)
    local rule = SC.CampJobs.matchRetryRule("parked", job, reason, nil, delay)
    local parked = rule ~= nil and rule.park == "now"
    if phase == "navigationRecovery" then
        -- Renewed access does not verify an uncertain outcome.
        return delay, delay ~= nil, false, false, parked, nil,
            parked and retryFloor == nil and SC.CampJobs.navigationRetryReason(reason)
    end
    local automatic = parked and phase ~= "parked" and SC.CampJobs.retryAutomatic(job, reason)
    return delay, delay ~= nil, false, automatic, parked
end

function operations.parkedJobAutoRetries(job)
    local _, _, _, automatic = operations.retryVerdict(job, job.blocker)
    return automatic
end

function BaseLife.jobParked(job)
    local _, _, _, _, parked = operations.retryVerdict(job, type(job) == "table" and job.blocker, "parked")
    return parked
end

function BaseLife.jobAutoRetry(job)
    local _, _, _, automatic = operations.retryVerdict(job, type(job) == "table" and job.blocker, "automatic")
    return automatic
end

function BaseLife.jobRetryDue(job, current)
    if type(job) ~= "table" or job.state ~= "blocked" then return false end
    -- Summary readers need retry eligibility even while the saved pause is
    -- still counting down. Claim readers also supply the current clock.
    if current ~= nil and not (job.retryAt <= current) then return false end
    local _, _, _, automatic, parked = operations.retryVerdict(job, job.blocker)
    return not parked or automatic
end

-- A recovery generation is saved on the job, not inferred from the release or
-- a session clock. Reloading or moving unrelated stock never rearms a failure.
BaseLife._navigationRecoveryCursor = 0
BaseLife._navigationRecoveryChecks = setmetatable({}, { __mode = "k" })

function BaseLife.navigationRecoveryGoal(target, zone)
    local point = type(target) == "table" and target.x ~= nil and target.y ~= nil
        and position(target) or nil
    return point or zone and { x = math.floor((zone.x1 + zone.x2) / 2),
        y = math.floor((zone.y1 + zone.y2) / 2), z = zone.z }
end

function BaseLife.navigationRecoverySignature(recovery, goal, actor)
    if not goal or not SC.Topology or type(SC.Topology.localSignature) ~= "function" then return nil end
    local parts = {}
    for _, point in ipairs({ goal, recovery.source }) do
        local square = point and U().gridSquare(point.x, point.y, point.z)
        if not square then return nil end
        local okay, value = pcall(SC.Topology.localSignature, actor, square)
        if not okay then return nil end
        parts[#parts + 1] = tostring(value)
    end
    return table.concat(parts, "|")
end

function BaseLife.navigationFailure(reason)
    return SC.CampJobs.navigationRetryReason(reason)
end

function BaseLife.noteJobNavigationFailure(job, workerId)
    if not BaseLife.navigationFailure(job and job.blocker) then return end
    local recovery = type(job.navigationRecovery) == "table" and job.navigationRecovery or {}
    job.navigationRecovery = recovery
    recovery.generation, recovery.changed = 1, false
    local actor = workerId and U().resolveActor and U().resolveActor(workerId)
    local nav = actor and SC.Navigation and SC.Navigation.peek and SC.Navigation.peek(actor)
    recovery.source = actor and position(actor) or recovery.source
    recovery.goal = nav and nav.goalSquare and position(nav.goalSquare)
        or BaseLife.navigationRecoveryGoal(job.target) or recovery.goal
    recovery.signature = BaseLife.navigationRecoverySignature(recovery, recovery.goal, actor)
end

function BaseLife.noteWorkAccessChanged(subject)
    local base = activeBase()
    if not base then return false end
    local point = type(subject) == "table" and subject.x1 and {
        x = math.floor((subject.x1 + subject.x2) / 2),
        y = math.floor((subject.y1 + subject.y2) / 2), z = subject.z,
    } or position(subject)
    local changed = false
    for _, job in ipairs(base.jobs or {}) do
        local _, _, _, _, _, _, recoverable = operations.retryVerdict(job, job.blocker, "navigationRecovery")
        if recoverable then
            local recovery = type(job.navigationRecovery) == "table" and job.navigationRecovery or {}
            local target = type(job.target) == "table" and job.target or {}
            local zone = target.zoneId and findById(base.zones, target.zoneId)
            local goal = recovery.goal or BaseLife.navigationRecoveryGoal(target, zone)
            local source = recovery.source or goal
            local nearby = point and source and goal and point.z == goal.z
                and point.x >= math.min(source.x, goal.x) - 2
                and point.x <= math.max(source.x, goal.x) + 2
                and point.y >= math.min(source.y, goal.y) - 2
                and point.y <= math.max(source.y, goal.y) + 2
            local matchingStorage = type(subject) == "table" and subject.category
                and (subject.category == target.floorCategory
                    or subject.category == target.destinationCategory)
            if nearby or matchingStorage then
                job.navigationRecovery = recovery
                recovery.changed, changed = true, true
            end
        end
    end
    return changed
end

function BaseLife.auditResidentRoster()
    local index = residentAudit.cursor
    local id = residentAudit.ids[index]
    if not id then return false end
    -- A removal swaps the last resident into this slot. Inspect it next.
    if BaseLife.forgetGoneResident(id) then return true end
    residentAudit.cursor = index % #residentAudit.ids + 1
    return false
end

function BaseLife.auditJobRecovery()
    local base = activeBase()
    if not base or #base.jobs == 0 then return false, "no_parked_navigation_job" end
    BaseLife._goneWorkerCursor = (BaseLife._goneWorkerCursor or 0) % #base.jobs + 1
    local index = BaseLife._goneWorkerCursor
    local candidate = base.jobs[index]
    if BaseLife.releaseGoneWorkerJob(candidate, index) then
        return true, "expired_job_worker_gone"
    end
    local owner = candidate.reservedBy or candidate.assignedId
    local isGone = SC.BaseWork and SC.Lifecycle and SC.Lifecycle.isGone
    if not SC.CampJobs.definition(candidate.type).retireManaged and candidate.state ~= "manual"
        and owner and not ensure().residents[owner]
        and isGone and isGone(owner) and retireResidentJob(base, candidate, index, owner) then
        bumpWorkConsistencyRevision()
        return true, "expired_job_worker_gone"
    end
    -- Check one candidate per maintenance pulse. No routes or inventories are
    -- searched here; the job's ordinary controller owns its one retry.
    for _ = 1, #base.jobs do
        BaseLife._navigationRecoveryCursor = BaseLife._navigationRecoveryCursor % #base.jobs + 1
        local job = base.jobs[BaseLife._navigationRecoveryCursor]
        local _, _, _, _, _, _, recoverable = operations.retryVerdict(job, job.blocker, "navigationRecovery")
        if recoverable and not SC.CampJobs.waitsForOwner(job, "releaseAffinity") then
            local recovery = type(job.navigationRecovery) == "table" and job.navigationRecovery or {}
            job.navigationRecovery = recovery
            local target = type(job.target) == "table" and job.target or {}
            local zone = target.zoneId and findById(base.zones, target.zoneId)
            local goal = recovery.goal or BaseLife.navigationRecoveryGoal(target, zone)
            local claim = type(target.floorCargo) == "table" and target.floorCargo
            local owner = job.assignedId and U().resolveActor and U().resolveActor(job.assignedId)
            if (tonumber(recovery.generation) or 0) >= 1 and recovery.changed ~= true then
                local checks = BaseLife._navigationRecoveryChecks
                if now() >= (checks[job] or 0) then
                    checks[job] = now() + 5000
                    local signature = BaseLife.navigationRecoverySignature(recovery, goal, owner)
                    if recovery.signature and signature and recovery.signature ~= signature then
                        recovery.changed = true
                    end
                    if signature then recovery.signature = signature end
                end
                if recovery.changed ~= true then return false, "navigation_job_waiting_for_access_change" end
            end
            local _, _, _, automatic = operations.retryVerdict(job, job.blocker, "automatic")
            if automatic and recovery.changed ~= true and (tonumber(job.retryAt) or 0) > 0 then
                -- A legacy recovery generation must not bypass a saved timed
                -- pause or reset its exhausted attempt count. claimJob owns
                -- this due retry; an observed access change may still rearm it.
                return false, BaseLife.jobRetryDue(job, now()) and "navigation_job_retry_due"
                    or "navigation_job_waiting_for_retry"
            end
            if not goal or not U().gridSquare(goal.x, goal.y, goal.z)
                or SC.CampJobs.definition(job.type).floorStorage and not zone
                or claim and (not owner or not U().gridSquare(claim.x, claim.y, claim.z))
                or job.assignedId and not owner then
                return false, "navigation_job_recovery_unloaded"
            end
            -- Consume this generation/change before dispatch; another failure
            -- may park it again, but never starts a new six-attempt loop on load.
            recovery.generation, recovery.changed = 1, false
            recovery.goal = goal
            recovery.signature = BaseLife.navigationRecoverySignature(recovery, goal, owner)
            local retried, reason = BaseLife.retryJob(job.id)
            if retried then recovery.rearmed = true end
            return retried == true, retried and "navigation_job_rearmed" or reason
        end
    end
    return false, "no_parked_navigation_job"
end

function BaseLife.assign(actorId, role, duty)
    if SC.PeopleEscort and SC.PeopleEscort.isEscortedId(actorId) then return false, "person_escorted" end
    local base = activeBase()
    if not base or type(actorId) ~= "string" then return false, "base_or_actor_missing" end
    if duty == false and SC.BaseWatch and SC.BaseWatch.isLeaderId
        and SC.BaseWatch.isLeaderId(actorId) then
        return false, "base_watch_leader_on_duty"
    end
    role = BaseLife.ROLES[role] and role or "generalist"
    local resident = ensure().residents[actorId] or {}
    if role ~= resident.role or duty == false then
        local okay, reason = cancelRoleJobsFor(actorId, resident.role)
        if okay ~= true then return false, reason end
    end
    local changed = resident.baseId ~= base.id or resident.role ~= role
        or duty ~= nil and resident.duty ~= (duty == true)
    resident.baseId, resident.role = base.id, role
    if duty ~= nil then resident.duty = duty == true end
    ensure().residents[actorId] = resident
    residentAudit.add(actorId)
    if changed then operations.structureChanged() end
    return true, resident
end

-- Group commands stage resident changes beside detached command state.  These
-- helpers deliberately avoid work cancellation/navigation side effects so the
-- caller can commit every resident only after every command-state write has
-- succeeded, and can restore the exact resident row if a later apply fails.
function BaseLife.planResidentAssignment(actorId, role, duty)
    local base = activeBase()
    if not base or type(actorId) ~= "string" or actorId == "" then
        return nil, "base_or_actor_missing"
    end
    if duty ~= true and SC.BaseWatch and SC.BaseWatch.isLeaderId
        and SC.BaseWatch.isLeaderId(actorId) then
        return nil, "base_watch_leader_on_duty"
    end
    local resident = ensure().residents[actorId]
    if role == nil then
        role = resident and resident.role or "generalist"
        if resident == nil then
            local record = SC.Registry and SC.Registry.byId and SC.Registry.byId(actorId) or nil
            local personality = record and type(record.state) == "table"
                and type(record.state.personality) == "table" and record.state.personality or nil
            local background = personality and personality.background or (record and record.background)
            if background and SC.Background and type(SC.Background.preferredRole) == "function" then
                local preferred = SC.Background.preferredRole(background)
                if BaseLife.ROLES[preferred] then role = preferred end
            end
        end
    end
    role = BaseLife.ROLES[role] and role or "generalist"
    return { actorId = actorId, baseId = base.id, role = role, duty = duty == true }
end

function BaseLife.snapshotResident(actorId)
    local resident = ensure().residents[actorId]
    if resident == nil then return { present = false } end
    local copied, reason = stableCopy(resident, 4, { count = 64 })
    if copied == nil then return nil, reason or "resident_snapshot_failed" end
    return { present = true, value = copied }
end

function BaseLife.applyResidentAssignment(plan)
    if type(plan) ~= "table" or type(plan.actorId) ~= "string"
        or not BaseLife.ROLES[plan.role] then return false, "invalid_resident_assignment" end
    local base = activeBase()
    if not base or base.id ~= plan.baseId then return false, "base_changed" end
    if plan.duty ~= true and SC.BaseWatch and SC.BaseWatch.isLeaderId
        and SC.BaseWatch.isLeaderId(plan.actorId) then
        return false, "base_watch_leader_on_duty"
    end
    local resident = ensure().residents[plan.actorId] or {}
    if plan.role ~= resident.role or plan.duty ~= true then
        local okay, reason = cancelRoleJobsFor(plan.actorId, resident.role)
        if okay ~= true then return false, reason end
    end
    local changed = resident.baseId ~= plan.baseId or resident.role ~= plan.role
        or resident.duty ~= (plan.duty == true)
    resident.baseId, resident.role, resident.duty = plan.baseId, plan.role, plan.duty == true
    ensure().residents[plan.actorId] = resident
    residentAudit.add(plan.actorId)
    if changed then operations.structureChanged() end
    return true, resident
end

function BaseLife.restoreResident(actorId, snapshot)
    if type(actorId) ~= "string" or type(snapshot) ~= "table" then
        return false, "invalid_resident_snapshot"
    end
    local residents = ensure().residents
    local prior = residents[actorId]
    if snapshot.present ~= true then
        residents[actorId] = nil
        residentAudit.remove(actorId)
        if prior then operations.structureChanged() end
        return true
    end
    local copied, reason = stableCopy(snapshot.value, 4, { count = 64 })
    if copied == nil then return false, reason or "resident_restore_failed" end
    residents[actorId] = copied
    residentAudit.add(actorId)
    if not prior or prior.baseId ~= copied.baseId or prior.role ~= copied.role or prior.duty ~= copied.duty then
        operations.structureChanged()
    end
    return true
end

function BaseLife.setDuty(actorId, enabled)
    if enabled ~= true and SC.BaseWatch and SC.BaseWatch.isLeaderId
        and SC.BaseWatch.isLeaderId(actorId) then
        return false, "base_watch_leader_on_duty"
    end
    local resident = ensure().residents[actorId]
    if not resident then
        local role = "generalist"
        local record = SC.Registry and SC.Registry.byId and SC.Registry.byId(actorId) or nil
        local personality = record and type(record.state) == "table"
            and type(record.state.personality) == "table" and record.state.personality or nil
        local background = personality and personality.background or (record and record.background)
        if background and SC.Background and type(SC.Background.preferredRole) == "function" then
            local preferred = SC.Background.preferredRole(background)
            if BaseLife.ROLES[preferred] then role = preferred end
        end
        local ok, value = BaseLife.assign(actorId, role, enabled)
        return ok, value
    end
    if enabled ~= true then
        local okay, reason = cancelRoleJobsFor(actorId, resident.role)
        if okay ~= true then return false, reason end
    end
    local retainedCargo
    if enabled ~= true then
        local settled, why, restoredCargo = BaseLife.releaseUnleasedStackJobs(actorId, "left_base_duty")
        if settled ~= true then return false, why end
        retainedCargo = restoredCargo
        local job = BaseLife.jobFor(actorId)
        if job then
            local released, releaseReason, cargoReason = BaseLife.releaseJob(job.id, actorId,
                "left_base_duty")
            if released ~= true then return false, releaseReason end
            retainedCargo = retainedCargo or cargoReason
        end
        if SC.WorkTransport and type(SC.WorkTransport.yieldActor) == "function" then
            pcall(SC.WorkTransport.yieldActor, actorId, "left_base_duty")
        end
    end
    if resident.duty ~= (enabled == true) then
        resident.duty = enabled == true
        operations.structureChanged()
    end
    return true, resident, retainedCargo
end

function BaseLife.hasAvailableChef(baseId)
    for id, resident in pairs(ensure().residents) do
        if resident.baseId == baseId and resident.duty == true and resident.role == "chef"
            and not SC.Lifecycle.isGone(id) and U().resolveActor(id) then return true end
    end
    return false
end

function BaseLife.resident(actorId)
    return ensure().residents[actorId]
end

function BaseLife.readRole(actorId)
    local baseId = document and document.activeBaseId
    local resident = baseId and document.bases[baseId] and document.residents[actorId]
    if resident and resident.baseId == baseId and residentPresent(actorId) then return resident.role end
end

function BaseLife.setRestriction(actorId, value, owner, observedRecord)
    if value ~= nil and not BaseLife.RESTRICTIONS[value] then
        return false, "invalid_restriction"
    end
    local state = ensure()
    state.restrictionOwners = state.restrictionOwners or {}
    if owner and state.restrictionOwners[actorId] ~= nil
        and state.restrictionOwners[actorId] ~= owner then return false, "restriction_owned_elsewhere" end
    if state.restrictions[actorId] ~= value then
        local resident = state.residents[actorId]
        if resident and resident.baseId == state.activeBaseId then operations.storageChanged() end
    end
    state.restrictions[actorId] = value
    state.restrictionOwners[actorId] = value ~= nil and owner or nil
    if SC.Registry and type(SC.Registry.byId) == "function"
        and SC.Commands and type(SC.Commands.refreshPlayerAttackProtection) == "function" then
        -- Crisis cleanup may already have observed this exact record, or its absence.
        local record = observedRecord
        if record == nil then record = SC.Registry.byId(actorId) end
        if record and record.actor then
            SC.Commands.refreshPlayerAttackProtection(record.actor)
        end
    end
    return true
end

function BaseLife.policies()
    local base = activeBase()
    return base and stableCopy(base.settings, 3, { count = 64 }) or nil
end

function BaseLife.setPolicy(key, value)
    local base = activeBase()
    if not base then return false, "base_missing" end
    local prior = base.settings[key]
    if key == "defense" then
        if not DEFENSE_POLICIES[value] then return false, "invalid_defense_policy" end
        base.settings.defense = value
    elseif key == "workload" then
        if not WORKLOAD_POLICIES[value] then return false, "invalid_workload_policy" end
        base.settings.workload = value
    elseif key == "routines" or key == "autoMaintenance"
        or key == "unloadCarInventory"
        or key == "workOutsideAtNight" then
        if type(value) ~= "boolean" then return false, "invalid_boolean_policy" end
        base.settings[key] = value
    else
        return false, "invalid_base_policy"
    end
    if prior ~= value then operations.structureChanged() end
    BaseLife.noteHistory("policy_changed", { policy = key, value = tostring(value) })
    return true, value
end

local function guardAssignments(base, current, present)
    local all, guards = {}, {}
    for id, resident in pairs(present or ensure().residents) do
        if resident.baseId == base.id and resident.duty == true
            and ensure().restrictions[id] == nil and (present or residentPresent(id)) then
            all[#all + 1] = id
            if resident.role == "guard" then guards[#guards + 1] = id end
        end
    end
    local policy = base.settings.defense
    local serving = {}
    if policy == "all_hands" or policy == "role_based" then
        local candidates = policy == "all_hands" and all or guards
        for _, id in ipairs(candidates) do serving[id] = true end
        return serving, nil, #candidates
    end
    local candidates = #guards > 0 and guards or all
    if #candidates == 0 then return serving, nil, 0 end
    table.sort(candidates)
    local shift = U() and U().config("baseGuardShiftMs")
    local index = (math.floor(finite(current, now()) / math.max(30000, shift)) % #candidates) + 1
    local selected = candidates[index]
    serving[selected] = true
    return serving, selected, #candidates
end

function BaseLife.guardStatus(actorId, current)
    local base = activeBase()
    if not base then return false, nil, 0 end
    local serving, selected, count = guardAssignments(base, current)
    return serving[actorId] == true, selected or (serving[actorId] and actorId), count
end

local function hasZone(base, kind)
    for _, zone in ipairs(base.zones or {}) do if zone.kind == kind then return true end end
    return false
end

-- The maintenance owner only needs the continuation status. UI readers get
-- an independent copy of the last complete report.
function BaseLife.auditOperations(force, remainingBudget, includeReport)
    local base, current = activeBase(), now()
    if not base then return nil, "base_missing" end
    local interval = U() and U().config("baseOperationsAuditIntervalMs")
    local cache = operations.cache
    if force ~= true and not operations.scan and cache and cache.baseId == base.id
        and operations.cacheRevision == operations.stockRevision
        and current - cache.auditedAt < interval then
        if includeReport == false then return nil, nil, false end
        local published, reason = stableCopy(cache, 5, { count = 512 })
        return published, reason, false
    end
    local function pending()
        if SC.Performance and SC.Performance.count then SC.Performance.count("base_operations_yield") end
        local published = operations.cache
        local cached = includeReport ~= false and published and published.baseId == base.id
            and stableCopy(published, 5, { count = 512 }) or nil
        return cached, "base_operations_pending", true
    end
    -- A summary read may ask before the maintenance scheduler gets its turn.
    -- Only the budget owner (or a forced audit) creates and advances a scan.
    if force ~= true and type(remainingBudget) ~= "function" then return pending() end
    local scan = operations.scan
    if force == true and type(remainingBudget) ~= "function"
        or not scan or scan.base ~= base or scan.document ~= document then
        scan = { base = base, document = document, residentIndex = 1, storageIndex = 1,
            residents = 0, roles = {}, counts = {}, stores = {}, unloaded = 0, ids = {},
            craftStock = {}, craftStockIndex = 1,
            revision = operations.stockRevision }
        for id in pairs(ensure().residents) do scan.ids[#scan.ids + 1] = id end
        operations.scan = scan
        if SC.Performance and SC.Performance.count then SC.Performance.count("base_operations_started") end
    end
    local function available()
        -- Summary/UI reads consume only a completely published audit. The
        -- background maintenance owner advances the pending scan.
        if type(remainingBudget) == "function" then return (tonumber(remainingBudget()) or 0) > 0 end
        return force == true
    end
    while scan.residentIndex <= #scan.ids do
        if not available() then return pending() end
        local id = scan.ids[scan.residentIndex]
        local resident = ensure().residents[id]
        scan.residentIndex = scan.residentIndex + 1
        if resident and resident.baseId == base.id and residentPresent(id) then
            scan.residents = scan.residents + 1
            scan.roles[resident.role] = (scan.roles[resident.role] or 0) + 1
        end
    end
    while scan.storageIndex <= #(base.storages or {}) do
        if not available() then return pending() end
        local storage = base.storages[scan.storageIndex]
        local stockCategory = operations.stockCategory(storage)
        local craftStorage = SC.CampCraft and SC.CampCraft.stockCategory(storage.category)
        if craftStorage and scan.craftStockIndex <= #operations.craftStockTypes then
            local container = BaseLife.resolveContainer(storage)
            if scan.craftContainer ~= container then
                scan.craftContainer, scan.craftStockIndex, scan.craftRow = container, 1, {}
            end
            if container then
                while scan.craftStockIndex <= #operations.craftStockTypes do
                    if not available() then return pending() end
                    local itemType = operations.craftStockTypes[scan.craftStockIndex]
                    local count = select(1, U().call(container, "getCountType", itemType))
                    scan.craftRow[itemType] = math.max(0, tonumber(count) or 0)
                    scan.craftStockIndex = scan.craftStockIndex + 1
                end
                for itemType, count in pairs(scan.craftRow) do
                    scan.craftStock[itemType] = (scan.craftStock[itemType] or 0) + count
                end
            end
        end
        if stockCategory then
            -- Native container lists can be emptied or replaced when their
            -- chunks unload between budget slices. Re-resolve once per slice,
            -- before reading a retained cursor; never retain an unloaded
            -- prefix as current stock or bounds-check every native list get.
            local container = BaseLife.resolveContainer(storage)
            operations.trackContainer(storage, container)
            if scan.storage ~= storage or scan.container ~= container then
                scan.storage, scan.container = storage, container
                scan.itemIndex, scan.itemCount, scan.itemSize = 0, 0, nil
                scan.items, scan.itemLimit = nil, nil
            end
            if container then
                local items, read = U().call(container, "getItems")
                if not read then items = type(container) == "table" and (container.items or container) end
                local length = type(items) == "table" and #items
                    or SC.NativeList and select(1, SC.NativeList.size(items)) or 0
                length = tonumber(length) or 0
                if scan.items ~= items or scan.itemSize ~= length then
                    scan.itemIndex, scan.itemCount = 0, 0
                end
                scan.items, scan.itemSize = items, length
                scan.itemLimit = math.min(length, U().config("baseOperationsStorageItemBudget"))
                local limit = scan.itemLimit
                while scan.itemIndex < limit do
                    if not available() then return pending() end
                    local item = type(items) == "table" and items[scan.itemIndex + 1]
                        or SC.NativeList and select(1, SC.NativeList.get(items, scan.itemIndex))
                    scan.itemIndex = scan.itemIndex + 1
                    if item ~= nil then scan.itemCount = scan.itemCount + 1 end
                    if SC.Performance and SC.Performance.count then SC.Performance.count("base_operations_item") end
                end
                scan.counts[stockCategory] = (scan.counts[stockCategory] or 0) + scan.itemCount
            else
                scan.unloaded = scan.unloaded + 1
            end
            scan.stores[stockCategory] = (scan.stores[stockCategory] or 0) + 1
        end
        scan.storageIndex, scan.storage, scan.container, scan.items = scan.storageIndex + 1, nil, nil, nil
        scan.craftContainer, scan.craftStockIndex, scan.craftRow = nil, 1, nil
    end
    if operations.scan ~= scan or not available() then return pending() end
    local residents, roles, counts, stores, unloaded = scan.residents, scan.roles,
        scan.counts, scan.stores, scan.unloaded
    local stockRows, alerts, readiness, metrics = {}, {}, 0, 0
    local scale = math.max(1, residents)
    for _, category in ipairs({ "food", "water", "medical", "construction", "ammunition" }) do
        local perResident = integer(base.settings.stockTargets[category],
            defaultStockTargets[category] or 0, 0, 99)
        local targetScale = category == "ammunition" and math.max(1, roles.guard or 0) or scale
        local target = perResident * targetScale
        local count = counts[category] or 0
        local configured = (stores[category] or 0) > 0
        local status = not configured and "Unconfigured"
            or count >= target and "Ready" or "Low"
        stockRows[#stockRows + 1] = { category = category, count = count,
            target = target, stores = stores[category] or 0, status = status }
        if target > 0 then
            metrics = metrics + 1
            readiness = readiness + (configured and math.min(1, count / math.max(1, target)) or 0)
            if not configured then alerts[#alerts + 1] = "No " .. category .. " storage is marked."
            elseif count < target then alerts[#alerts + 1] = "Stored " .. category .. " is below target."
            end
        end
    end
    local coverage = {
        { role = "guard", required = residents >= 2 and 1 or 0, assigned = roles.guard or 0 },
        { role = "builder", required = residents >= 2 and 1 or 0, assigned = roles.builder or 0 },
        { role = "medic", required = residents >= 3 and 1 or 0, assigned = roles.medic or 0 },
        { role = "quartermaster", required = residents >= 4 and 1 or 0,
            assigned = roles.quartermaster or 0 },
        { role = "farmer", required = hasZone(base, "farm") and 1 or 0,
            assigned = roles.farmer or 0 },
    }
    for _, row in ipairs(coverage) do
        if row.required > 0 then
            metrics = metrics + 1
            readiness = readiness + math.min(1, row.assigned / row.required)
            if row.assigned < row.required then
                alerts[#alerts + 1] = "No companion currently covers the " .. row.role .. " role."
            end
        end
    end
    local zones = { rest = hasZone(base, "rest"), social = hasZone(base, "social"),
        guard = hasZone(base, "guard"), rally = hasZone(base, "rally"),
        farm = hasZone(base, "farm") }
    if residents > 0 and not zones.rest then alerts[#alerts + 1] = "No rest zone is marked." end
    if residents >= 2 and not zones.guard then alerts[#alerts + 1] = "No guard zone is marked." end
    if zones.farm then
        if #BaseLife.storageRows("farming", true) == 0 then
            alerts[#alerts + 1] = "No farming supplies storage is marked."
        end
        if #BaseLife.depositStorageRows("food") == 0
            and #BaseLife.depositStorageRows("fresh_food") == 0 then
            alerts[#alerts + 1] = "No food storage is marked for farm harvests."
        end
    end
    local _, selectedGuard, guardCandidates = BaseLife.guardStatus(nil, current)
    operations.cache = {
        baseId = base.id, auditedAt = current,
        readiness = metrics > 0 and math.floor((readiness / metrics) * 100 + 0.5) or 0,
        stock = stockRows, craftStock = SC.CampCraft and scan.craftStock or nil,
        coverage = coverage, alerts = alerts, zones = zones,
        unloadedStores = unloaded, activeGuard = selectedGuard,
        guardCandidates = guardCandidates, policies = stableCopy(base.settings, 3, { count = 64 }),
    }
    -- A transfer during this pass schedules a follow-up without replaying the
    -- counted prefix or losing the notification at publication.
    operations.cacheRevision = scan.revision
    operations.scan = nil
    if SC.Performance and SC.Performance.count then SC.Performance.count("base_operations_complete") end
    if includeReport == false then return nil, nil, false end
    local published, reason = stableCopy(operations.cache, 5, { count = 512 })
    return published, reason, false
end

function BaseLife.restriction(actorId)
    return ensure().restrictions[actorId]
end

function BaseLife.restrictionOwner(actorId)
    return (ensure().restrictionOwners or {})[actorId]
end

function BaseLife.workPermitted(actorId, job)
    local restriction = BaseLife.restriction(actorId)
    if restriction == nil then return true end
    if restriction ~= "watch" or not job or not SC.CampJobs.definition(job.type).watchDuty then return false end
    return not BaseLife.outdoorJob(job)
end

function BaseLife.watchMovementPermitted(actor, square, intent)
    if BaseLife.restriction(U().idOf(actor)) ~= "watch" then return true end
    if type(intent) == "table" and intent.urgent == true then return true end
    if type(intent) == "table" and intent.watchReturnInside == true
        and BaseLife.isInside(intent.targetSquare) == true
        and BaseLife.isOutdoorSquare(intent.targetSquare) == false then
        return BaseLife.withinWorkReach(square) == true
    end
    return BaseLife.isInside(square) == true and BaseLife.isOutdoorSquare(square) == false
end

function BaseLife.noteHistory(kind, fields)
    local row = stableCopy(fields, 3, { count = 48 }) or {}
    row.kind, row.at = cleanText(kind, "event", 48), now()
    local history = ensure().history
    history[#history + 1] = row
    while #history > (U().config("baseHistoryLimit")) do table.remove(history, 1) end
    return row
end

function BaseLife.summary()
    local operations = BaseLife.auditOperations(false)
    local base = activeBase()
    local jobByActor = {}
    if base then
        for _, job in ipairs(base.jobs or {}) do
            if job.reservedBy then jobByActor[job.reservedBy] = job.type end
        end
    end
    local result = {
        configured = base ~= nil, name = base and base.name or nil,
        core = base and stableCopy(base.core, 1, { count = 4 }) or nil,
        zones = base and #base.zones or 0,
        storages = base and #base.storages or 0,
        residents = 0, duty = 0, jobs = { pending = 0, active = 0, blocked = 0 },
        rows = {}, zoneRows = {}, storageRows = {}, maintenanceRows = {},
        residentRows = {}, history = {}, operations = operations,
        workOrders = {}, workReceipts = 0,
        productionOrders = {}, productionCounters = BaseLife.productionCounters(),
        farm = SC.FarmWork and type(SC.FarmWork.summary) == "function"
            and SC.FarmWork.summary() or nil,
        trapping = SC.TrapperWork and SC.TrapperWork.summary and SC.TrapperWork.summary() or nil,
        farmReceipts = 0,
    }
    local present = {}
    for id, resident in pairs(ensure().residents) do
        local included, record
        if base and resident.baseId == base.id then
            included, record = residentPresent(id, true)
        end
        if included then
            present[id] = resident
            result.residents = result.residents + 1
            if resident.duty then result.duty = result.duty + 1 end
            local name = record and record.identity and SC.Names and SC.Names.displayName
                and SC.Names.displayName(record, false) or record and record.actor and U().nameOf(record.actor)
            result.residentRows[#result.residentRows + 1] = {
                id = id, name = name and name ~= id and name or "Survivor",
                role = resident.role, duty = resident.duty == true,
                job = jobByActor[id],
                restriction = ensure().restrictions[id],
            }
        end
    end
    if base then
        local serving = guardAssignments(base, now(), present)
        for _, row in ipairs(result.residentRows) do row.guarding = serving[row.id] == true end
    end
    table.sort(result.residentRows, function(a, b) return a.id < b.id end)
    if base then
        for _, zone in ipairs(base.zones) do
            result.zoneRows[#result.zoneRows + 1] = {
                id = zone.id, kind = zone.kind, name = zone.name,
                x1 = zone.x1, y1 = zone.y1, x2 = zone.x2, y2 = zone.y2, z = zone.z,
            }
        end
        for _, job in ipairs(base.jobs) do
            if job.state == "pending" then result.jobs.pending = result.jobs.pending + 1
            elseif job.state == "reserved" or job.state == "active" then
                result.jobs.active = result.jobs.active + 1
            elseif job.state == "blocked" then result.jobs.blocked = result.jobs.blocked + 1 end
            if job.state ~= "completed" and job.state ~= "cancelled" then
                local autoRetry
                if not orderOwnedJob(job) then
                    autoRetry = BaseLife.jobRetryDue(job)
                end
                local parked = BaseLife.jobParked(job)
                local effectUncertain
                if parked then
                    local rule = SC.CampJobs.matchRetryRule("transient", job, job.blocker or "blocked")
                    effectUncertain = rule ~= nil and rule.transient == false
                end
                result.rows[#result.rows + 1] = {
                    id = job.id, type = job.type, priority = job.priority, state = job.state,
                    reservedBy = job.reservedBy, blocker = job.blocker,
                    assignedId = job.assignedId, parked = parked, effectUncertain = effectUncertain,
                    autoRetry = autoRetry,
                    retryRemainingMs = autoRetry
                        and math.max(0, (tonumber(job.retryAt) or 0) - now()) or nil,
                    kind = job.buildKind, planId = job.planId, target = job.target,
                    stageIndex = job.stageIndex,
                    stageCount = type(job.stages) == "table" and #job.stages or 0,
                }
            end
        end
        for _, receipt in ipairs(farmFor(base).receipts) do
            if not farmReceiptTerminal(receipt) then result.farmReceipts = result.farmReceipts + 1 end
        end
        for _, storage in ipairs(base.storages) do
            result.storageRows[#result.storageRows + 1] = {
                id = storage.id, category = storage.category, reserve = storage.reserve,
                reserves = stableCopy(storage.reserves, 2, { count = 64 }),
                x = storage.x, y = storage.y, z = storage.z,
                objectIndex = storage.objectIndex, objectId = storage.objectId,
                containerIndex = storage.containerIndex, containerType = storage.containerType,
                deposits = storage.deposits ~= false,
                withdrawals = storage.withdrawals ~= false,
            }
        end
        for _, target in ipairs(base.maintenanceTargets) do
            result.maintenanceRows[#result.maintenanceRows + 1] = {
                id = target.id, kind = target.kind, enabled = target.enabled == true,
                threshold = target.threshold, x = target.x, y = target.y, z = target.z,
                objectIndex = target.objectIndex,
            }
        end
        local receiptCounts = {}
        for _, receipt in ipairs(workFor(base).receipts) do
            local counts = receiptCounts[receipt.orderId]
                or { carried = 0, pending = 0, phases = {}, cleanupPending = 0,
                    cleanupExhausted = 0 }
            if receipt.markerCleanupPending == true then
                counts.cleanupPending = counts.cleanupPending + 1
                if receipt.blocker == "work_marker_cleanup_exhausted" then
                    counts.cleanupExhausted = counts.cleanupExhausted + 1
                end
            end
            if not receiptIsTerminal(receipt) then
                result.workReceipts = result.workReceipts + 1
                if receipt.phase == "carried" or receipt.phase == "depositing" then
                    counts.carried = counts.carried + 1
                elseif receipt.phase == "quarantined" and receipt.owner == "actor" then
                    -- The exact native item is still in a live worker inventory.
                    -- Keep it visible as releasable cargo instead of hiding the
                    -- only player action that can safely clear its work claim.
                    counts.carried = counts.carried + 1
                else counts.pending = counts.pending + 1 end
                counts.phases[receipt.actorId] = {
                    phase = receipt.phase, blocker = receipt.blocker,
                }
            end
            receiptCounts[receipt.orderId] = counts
        end
        for _, order in ipairs(workFor(base).orders) do
            local counts = receiptCounts[order.id]
                or { carried = 0, pending = 0, phases = {}, cleanupPending = 0,
                    cleanupExhausted = 0 }
            if not orderIsTerminal(order) or order.state == "completed"
                or counts.carried > 0 or counts.pending > 0
                or counts.cleanupPending > 0 then
                local workerPhases = {}
                for _, workerId in ipairs(order.workers) do
                    local phase = counts.phases[workerId]
                    local workerRecord = SC.Registry and type(SC.Registry.byId) == "function"
                        and SC.Registry.byId(workerId) or nil
                    workerPhases[#workerPhases + 1] = {
                        id = workerId,
                        name = workerRecord and workerRecord.actor
                            and U().nameOf(workerRecord.actor) or workerId,
                        phase = phase and phase.phase
                            or (order.state == "running" and "seeking" or order.state),
                        blocker = phase and phase.blocker or nil,
                    }
                end
                result.workOrders[#result.workOrders + 1] = {
                    id = order.id, operation = order.operation, material = order.material,
                    itemType = order.itemType, zoneId = order.zoneId,
                    destinationStorageId = order.destinationStorageId,
                    destinationZoneId = order.destinationZoneId,
                    requested = order.requested, delivered = order.delivered,
                    workers = stableCopy(order.workers, 2, { count = 8 }),
                    state = order.state, blocker = order.blocker,
                    carried = counts.carried, pendingReceipts = counts.pending,
                    cleanupPending = counts.cleanupPending,
                    cleanupExhausted = counts.cleanupExhausted,
                    workerPhases = workerPhases,
                }
            end
        end
        for _, order in ipairs(productionFor(base).orders) do
            if not orderIsTerminal(order) or order.state == "completed" then
                local workerPhases = {}
                for _, workerId in ipairs(order.workers) do
                    local workerRecord = SC.Registry and type(SC.Registry.byId) == "function"
                        and SC.Registry.byId(workerId) or nil
                    local phase = SC.Production and type(SC.Production.workerPhase) == "function"
                        and SC.Production.workerPhase(order.id, workerId) or nil
                    workerPhases[#workerPhases + 1] = {
                        id = workerId,
                        name = workerRecord and workerRecord.actor
                            and U().nameOf(workerRecord.actor) or workerId,
                        phase = order.state == "running" and (phase or "seeking") or order.state,
                    }
                end
                local schema = BaseLife.PRODUCTION_OPERATIONS[order.operation] or {}
                result.productionOrders[#result.productionOrders + 1] = {
                    id = order.id, operation = order.operation, unit = schema.unit,
                    zoneId = order.zoneId, sourceStorageId = order.sourceStorageId,
                    sourceZoneId = order.sourceZoneId,
                    destinationStorageId = order.destinationStorageId,
                    destinationZoneId = order.destinationZoneId,
                    requested = order.requested, completed = order.completed,
                    workers = stableCopy(order.workers, 2, { count = 8 }),
                    state = order.state, blocker = order.blocker,
                    settings = stableCopy(order.settings, 2, { count = 16 }),
                    linkedGatherOrderId = order.linkedGatherOrderId,
                    pendingHaul = order.pendingHaul,
                    workerPhases = workerPhases,
                }
            end
        end
    end
    for _, row in ipairs(ensure().history) do
        result.history[#result.history + 1] = stableCopy(row, 3, { count = 64 })
    end
    return result
end

function BaseLife.export()
    return stableCopy(ensure(), 20, { count = 65536 })
end

local function restoreFailure(path, detail)
    return false, "invalid base life state at " .. tostring(path) .. ": " .. tostring(detail)
end

local finiteNumber = SC.StableValue.isFinite

local function denseArray(value, path, maximum)
    return SC.StableValue.denseArray(value, path, restoreFailure, maximum)
end

local function validPoint(value, path)
    if type(value) ~= "table" then return restoreFailure(path, "expected position") end
    for _, key in ipairs({ "x", "y", "z" }) do
        if not finiteNumber(value[key]) then
            return restoreFailure(path .. "." .. key, "expected finite number")
        end
    end
    return true
end

local function validRecordArray(value, path, maximum)
    local okay, countOrReason = denseArray(value, path, maximum)
    if not okay then return false, countOrReason end
    for index = 1, countOrReason do
        if type(value[index]) ~= "table" then
            return restoreFailure(path .. "[" .. tostring(index) .. "]", "expected record")
        end
    end
    return true, countOrReason
end

local function validWorkSource(base, path)
    local source = base.work
    if source == nil then return true end
    if type(source) ~= "table" then return restoreFailure(path, "expected work document") end
    if tonumber(source.version) ~= BaseLife.WORK_VERSION then
        local preserved, reason = stableCopy(source, 12, { count = 8192 })
        if preserved == nil then
            return restoreFailure(path, reason or "future work document unreadable")
        end
        return true
    end
    for _, field in ipairs({ "nextOrderSerial", "nextReceiptSerial", "recoveryCursor" }) do
        if not finiteNumber(source[field]) or source[field] < 1
            or source[field] ~= math.floor(source[field]) then
            return restoreFailure(path .. "." .. field, "expected positive integer")
        end
    end
    local okay, countOrReason = denseArray(source.orders, path .. ".orders",
        SC.StableValue.limit(U().config("workOrderRecordLimit")))
    if not okay then return false, countOrReason end
    local orderIds = {}
    for index = 1, countOrReason do
        local order = source.orders[index]
        if normalizeWorkOrder(order) == nil then
            return restoreFailure(path .. ".orders[" .. tostring(index) .. "]", "invalid work order")
        end
        if orderIds[order.id] then
            return restoreFailure(path .. ".orders[" .. tostring(index) .. "].id",
                "duplicate work order")
        end
        orderIds[order.id] = normalizeWorkOrder(order)
        local zone, storage, yard = false, false, false
        for _, row in ipairs(base.zones or {}) do
            if row.id == order.zoneId and BaseLife.GATHER_ZONE_KINDS[row.kind] then
                zone = true
                break
            end
        end
        for _, row in ipairs(base.storages or {}) do
            if row.id == order.destinationStorageId and row.deposits ~= false then
                storage = true break
            end
        end
        for _, row in ipairs(base.zones or {}) do
            if row.id == order.destinationZoneId and row.kind == "log_yard" then
                yard = true break
            end
        end
        local normalizedOrder = normalizeWorkOrder(order)
        local activeOrder = normalizedOrder and not orderIsTerminal(normalizedOrder)
        if activeOrder and not zone then
            return restoreFailure(path .. ".orders[" .. tostring(index) .. "].zoneId",
                "unknown work zone")
        end
        if activeOrder and not storage and not yard then
            return restoreFailure(path .. ".orders[" .. tostring(index)
                .. "].destinationStorageId", "unknown deposit destination")
        end
    end
    okay, countOrReason = denseArray(source.receipts, path .. ".receipts",
        SC.StableValue.limit(U().config("workRecoveryMaxEntries")))
    if not okay then return false, countOrReason end
    local receiptIds = {}
    for index = 1, countOrReason do
        local receipt = source.receipts[index]
        local normalizedReceipt = normalizeWorkReceipt(receipt)
        if normalizedReceipt == nil then
            return restoreFailure(path .. ".receipts[" .. tostring(index) .. "]",
                "invalid work receipt")
        end
        if receiptIds[receipt.id] then
            return restoreFailure(path .. ".receipts[" .. tostring(index) .. "].id",
                "duplicate work receipt")
        end
        receiptIds[receipt.id] = true
        local parent = orderIds[receipt.orderId]
        if not parent then
            return restoreFailure(path .. ".receipts[" .. tostring(index) .. "].orderId",
                "unknown work order")
        end
        if normalizedReceipt.itemType ~= parent.itemType then
            return restoreFailure(path .. ".receipts[" .. tostring(index) .. "].itemType",
                "work receipt material mismatch")
        end
        -- Receipt ownership is immutable history. A worker may leave the live
        -- assignment after releasing, cancelling or delivering its cargo, so
        -- only the receipt's own actor identity and ownership invariants belong
        -- in restore validation.
        if not validId(normalizedReceipt.actorId, "sc-") then
            return restoreFailure(path .. ".receipts[" .. tostring(index) .. "].actorId",
                "invalid work receipt actor")
        end
        if normalizedReceipt.markerCleanupPending == true then
            local cleanupStorageExists = false
            for _, row in ipairs(base.storages or {}) do
                if row.id == normalizedReceipt.destinationStorageId then
                    cleanupStorageExists = true
                    break
                end
            end
            for _, row in ipairs(base.zones or {}) do
                if row.id == normalizedReceipt.destinationZoneId
                    and row.kind == "log_yard" then cleanupStorageExists = true break end
            end
            if not cleanupStorageExists then
                return restoreFailure(path .. ".receipts[" .. tostring(index)
                    .. "].destinationStorageId", "unknown marker cleanup destination")
            end
        end
        if not receiptIsTerminal(normalizedReceipt) then
            if normalizedReceipt.destinationZoneId then
                local yard = findById(base.zones, normalizedReceipt.destinationZoneId)
                local point = normalizedReceipt.destinationPoint
                if parent.material ~= "logs" or not yard or yard.kind ~= "log_yard"
                    or not point or point.z ~= yard.z or point.x < yard.x1
                    or point.x > yard.x2 or point.y < yard.y1
                    or point.y > yard.y2 then
                    return restoreFailure(path .. ".receipts[" .. tostring(index)
                        .. "].destinationZoneId", "invalid active log yard destination")
                end
            else
                local preferred = findById(base.storages, parent.destinationStorageId)
                local alternate = findById(base.storages, normalizedReceipt.destinationStorageId)
                local expectedCategory = preferred and preferred.category
                    or parent.material == "logs" and "construction" or nil
                if not alternate or alternate.deposits == false
                    or alternate.category ~= expectedCategory then
                    return restoreFailure(path .. ".receipts[" .. tostring(index)
                        .. "].destinationStorageId", "active work receipt destination mismatch")
                end
            end
        end
    end
    if source.quarantine ~= nil then
        local preserved, reason = stableCopy(source.quarantine, 12, { count = 8192 })
        if preserved == nil then return restoreFailure(path .. ".quarantine", reason) end
    end
    return true
end

local function validProductionSource(base, path)
    local source = base.production
    if source == nil then return true end
    if type(source) ~= "table" then return restoreFailure(path, "expected production document") end
    if tonumber(source.version) ~= BaseLife.PRODUCTION_VERSION then
        local preserved, reason = stableCopy(source, 12, { count = 8192 })
        if preserved == nil then
            return restoreFailure(path, reason or "future production document unreadable")
        end
        return true
    end
    if not finiteNumber(source.nextOrderSerial) or source.nextOrderSerial < 1
        or source.nextOrderSerial ~= math.floor(source.nextOrderSerial) then
        return restoreFailure(path .. ".nextOrderSerial", "expected positive integer")
    end
    local okay, countOrReason = denseArray(source.orders, path .. ".orders",
        SC.StableValue.limit(U().config("productionOrderRecordLimit")))
    if not okay then return false, countOrReason end
    local ids = {}
    for index = 1, countOrReason do
        local row = source.orders[index]
        local rowPath = path .. ".orders[" .. tostring(index) .. "]"
        if type(row) ~= "table" then return restoreFailure(rowPath, "expected record") end
        local order, reason = normalizeProductionOrder(row)
        if order == nil and reason ~= "unknown_operation" then
            return restoreFailure(rowPath, "invalid production order")
        end
        if order == nil then
            local raw, rawReason = stableCopy(row, 8, { count = 1024 })
            if raw == nil then return restoreFailure(rowPath, rawReason or "unreadable order") end
        end
        if ids[row.id] then return restoreFailure(rowPath .. ".id", "duplicate production order") end
        ids[row.id] = true
        if order and not orderIsTerminal(order) then
            local schema = BaseLife.PRODUCTION_OPERATIONS[order.operation]
            if schema.zoneKinds ~= nil then
                local zoneFound = false
                for _, zone in ipairs(base.zones or {}) do
                    if zone.id == order.zoneId and schema.zoneKinds[zone.kind] then
                        zoneFound = true
                        break
                    end
                end
                if not zoneFound then
                    return restoreFailure(rowPath .. ".zoneId", "unknown production zone")
                end
            end
            for _, field in ipairs({ "sourceStorageId", "destinationStorageId" }) do
                if order[field] ~= nil then
                    local storageFound = false
                    for _, storage in ipairs(base.storages or {}) do
                        if storage.id == order[field] then storageFound = true break end
                    end
                    if not storageFound then
                        return restoreFailure(rowPath .. "." .. field, "unknown production storage")
                    end
                end
            end
            if order.destinationZoneId ~= nil then
                local yard = findById(base.zones, order.destinationZoneId)
                if order.operation ~= "fell_trees" or not yard or yard.kind ~= "log_yard" then
                    return restoreFailure(rowPath .. ".destinationZoneId",
                        "unknown production log yard")
                end
            end
            if order.sourceZoneId ~= nil then
                local yard = findById(base.zones, order.sourceZoneId)
                if order.operation ~= "saw_planks" or not yard or yard.kind ~= "log_yard" then
                    return restoreFailure(rowPath .. ".sourceZoneId",
                        "unknown production log yard")
                end
            end
        end
    end
    if source.counters ~= nil then
        if type(source.counters) ~= "table" then
            return restoreFailure(path .. ".counters", "expected counter map")
        end
        for key, value in pairs(source.counters) do
            if type(key) ~= "string" or not finiteNumber(value) or value < 0
                or value ~= math.floor(value) then
                return restoreFailure(path .. ".counters[" .. tostring(key) .. "]",
                    "invalid production counter")
            end
        end
    end
    if source.quarantine ~= nil then
        local preserved, reason = stableCopy(source.quarantine, 12, { count = 8192 })
        if preserved == nil then return restoreFailure(path .. ".quarantine", reason) end
    end
    return true
end

local function validFarmSource(base, path)
    local source = base.farm
    if source == nil then return true end
    if type(source) ~= "table" or tonumber(source.version) ~= BaseLife.FARM_VERSION then
        return restoreFailure(path, "unsupported farm document")
    end
    if not finiteNumber(source.nextReceiptSerial) or source.nextReceiptSerial < 1
        or source.nextReceiptSerial ~= math.floor(source.nextReceiptSerial) then
        return restoreFailure(path .. ".nextReceiptSerial", "expected positive integer")
    end
    if source.recoveryCursor ~= nil and (not finiteNumber(source.recoveryCursor)
        or source.recoveryCursor < 1 or source.recoveryCursor ~= math.floor(source.recoveryCursor)) then
        return restoreFailure(path .. ".recoveryCursor", "expected positive integer")
    end
    local okay, countOrReason = denseArray(source.receipts, path .. ".receipts",
        SC.StableValue.limit(U().config("farmReceiptLimit")))
    if not okay then return false, countOrReason end
    local ids = {}
    for index = 1, countOrReason do
        local row = source.receipts[index]
        local normalized = normalizeFarmReceipt(row)
        local rowPath = path .. ".receipts[" .. tostring(index) .. "]"
        if not normalized then return restoreFailure(rowPath, "invalid farm receipt") end
        if ids[normalized.id] then return restoreFailure(rowPath .. ".id", "duplicate farm receipt") end
        ids[normalized.id] = true
        if normalized.sourceStorageId ~= nil then
            local found = false
            for _, storage in ipairs(base.storages or {}) do
                if storage.id == normalized.sourceStorageId then found = true break end
            end
            if not found and normalized.phase ~= "consumed" and normalized.phase ~= "returned"
                and normalized.phase ~= "delivered" then
                return restoreFailure(rowPath .. ".sourceStorageId", "unknown source storage")
            end
        end
    end
    return true
end

function operations.isUnknownSavedJob(row)
    -- A future or removed owner's row still has the ordinary saved job envelope.
    return type(row) == "table" and validId(row.id, "job:") and type(row.type) == "string"
        and not BaseLife.JOB_TYPES[row.type] and SC.CampJobs.validKind(row.type)
end

local function validBaseSource(source, id, path)
    if type(source) ~= "table" or source.id ~= id or not validId(id, "base:") then
        return restoreFailure(path, "invalid base id")
    end
    local okay, reason = validPoint(source.core, path .. ".core")
    if not okay then return false, reason end
    if type(source.settings) ~= "table" then
        return restoreFailure(path .. ".settings", "expected settings")
    end
    if not DEFENSE_POLICIES[source.settings.defense] then
        return restoreFailure(path .. ".settings.defense", "invalid defense policy")
    end
    if not WORKLOAD_POLICIES[source.settings.workload] then
        return restoreFailure(path .. ".settings.workload", "invalid workload policy")
    end
    if type(source.settings.routines) ~= "boolean"
        or type(source.settings.autoMaintenance) ~= "boolean" then
        return restoreFailure(path .. ".settings", "policy flags must be boolean")
    end
    if source.settings.unloadCarInventory ~= nil
        and type(source.settings.unloadCarInventory) ~= "boolean" then
        return restoreFailure(path .. ".settings.unloadCarInventory", "expected boolean")
    end
    if source.settings.workOutsideAtNight ~= nil
        and type(source.settings.workOutsideAtNight) ~= "boolean" then
        return restoreFailure(path .. ".settings.workOutsideAtNight", "expected boolean")
    end
    if type(source.settings.stockTargets) ~= "table" then
        return restoreFailure(path .. ".settings.stockTargets", "expected target map")
    end
    for category, amount in pairs(source.settings.stockTargets) do
        if defaultStockTargets[category] == nil or not finiteNumber(amount)
            or amount < 0 or amount > 99 or amount ~= math.floor(amount) then
            return restoreFailure(path .. ".settings.stockTargets[" .. tostring(category) .. "]",
                "invalid stock target")
        end
    end
    for category in pairs(defaultStockTargets) do
        if source.settings.stockTargets[category] == nil then
            return restoreFailure(path .. ".settings.stockTargets[" .. category .. "]",
                "missing stock target")
        end
    end

    if source.preserveRacks ~= nil then
        local rackPath = path .. ".preserveRacks"
        local valid, count = denseArray(source.preserveRacks, rackPath,
            SC.StableValue.limit(U().config("baseMaxMaintenanceTargets")))
        if not valid then return false, count end
        local ids = {}
        for index = 1, count do
            local rack = R() and R().normalize(source.preserveRacks[index])
            if not rack or not rack.objectId or ids[rack.objectId] then
                return restoreFailure(rackPath .. "[" .. tostring(index) .. "]", "invalid preservation rack")
            end
            ids[rack.objectId] = true
        end
    end
    if source.fishingNets ~= nil then
        local netsPath = path .. ".fishingNets"
        local valid, count = denseArray(source.fishingNets, netsPath, 2)
        if not valid then return false, count end
        local coordinates, ids = {}, {}
        for index = 1, count do
            local net = normalizeFishingNet(source.fishingNets[index])
            local key = net and tostring(net.x) .. ":" .. tostring(net.y) or ""
            if not net or coordinates[key] or ids[net.id] then
                return restoreFailure(netsPath .. "[" .. tostring(index) .. "]", "invalid camp fishing net")
            end
            coordinates[key], ids[net.id] = true, true
        end
    end
    if source.trapSites ~= nil then
        local sitesPath = path .. ".trapSites"
        local valid, count = denseArray(source.trapSites, sitesPath, 4)
        if not valid then return false, count end
        local sites = {}
        for index = 1, count do
            local site = operations.trapSite(source.trapSites[index])
            if not site or operations.trapSiteIn(sites, site) then
                return restoreFailure(sitesPath .. "[" .. tostring(index) .. "]", "invalid trap site")
            end
            sites[index] = site
        end
    end
    if source.trapLine ~= nil and not operations.trapLine(source.trapLine) then
        return restoreFailure(path .. ".trapLine", "invalid trap line")
    end

    local arrays = {
        { key = "zones", limit = SC.StableValue.limit(U().config("baseMaxZones")), normalizer = normalizeZone },
        { key = "storages", limit = SC.StableValue.limit(U().config("baseMaxStorages")), normalizer = normalizeStorage },
        { key = "maintenanceTargets", limit = SC.StableValue.limit(U().config("baseMaxMaintenanceTargets")),
            normalizer = normalizeTarget },
        { key = "jobs", limit = SC.StableValue.limit(U().config("baseMaxJobs")), normalizer = normalizeJob },
    }
    local ids = {}
    for _, specification in ipairs(arrays) do
        local arrayPath = path .. "." .. specification.key
        local arrayOkay, countOrReason = denseArray(source[specification.key], arrayPath,
            specification.limit)
        if not arrayOkay then return false, countOrReason end
        for index = 1, countOrReason do
            local row, rowPath = source[specification.key][index],
                arrayPath .. "[" .. tostring(index) .. "]"
            local orphan = specification.key == "jobs" and operations.isUnknownSavedJob(row)
            local normalizerCalled, normalized = true, row
            if not orphan then normalizerCalled, normalized = pcall(specification.normalizer, row) end
            if type(row) ~= "table" or not normalizerCalled or normalized == nil then
                return restoreFailure(rowPath, "invalid persisted entity")
            end
            if (specification.key == "storages" or specification.key == "maintenanceTargets")
                and ((row.objectId ~= nil and not validId(row.objectId, "object:"))
                    or (row.objectSignature ~= nil and type(row.objectSignature) ~= "string")) then
                return restoreFailure(rowPath .. ".objectId", "invalid object identity")
            end
            if ids[row.id] then return restoreFailure(rowPath .. ".id", "duplicate entity id") end
            ids[row.id] = true
            if specification.key == "storages" then
                if type(row.reserves) ~= "table" then
                    return restoreFailure(rowPath .. ".reserves", "expected reserve map")
                end
                local reserveCount = 0
                for itemType, amount in pairs(row.reserves) do
                    reserveCount = reserveCount + 1
                    if type(itemType) ~= "string" or itemType == "" or not finiteNumber(amount)
                        or amount < 0 or amount > 9999 or amount ~= math.floor(amount) then
                        return restoreFailure(rowPath .. ".reserves[" .. tostring(itemType) .. "]",
                            "invalid reserve")
                    end
                end
                if reserveCount > 64 then
                    return restoreFailure(rowPath .. ".reserves", "too many reserves")
                end
            elseif specification.key == "maintenanceTargets" then
                if row.kind ~= "barricade" and row.kind ~= "maintain" then
                    return restoreFailure(rowPath .. ".kind", "invalid maintenance kind")
                end
            elseif specification.key == "jobs" then
                if not JOB_STATES[row.state] then
                    return restoreFailure(rowPath .. ".state", "invalid job state")
                end
                if row.state == "completed" or row.state == "cancelled" then
                    return restoreFailure(rowPath .. ".state", "terminal job belongs in completed history")
                end
                local policy = not orphan and SC.CampJobs.definition(normalized.type)
                local restore = policy and policy.restore
                if restore and restore.target then
                    local normalize = SC.CampJobs.resolveMethod(restore.owner or policy.owner, restore.target)
                    if not normalize or not normalize(row.target) then
                        return restoreFailure(rowPath .. ".target", "invalid preservation receipt")
                    end
                elseif not orphan and row.target ~= nil then
                    local limit = restore and restore.batchDocument and operations.jobTargetLimit(policy, row.target) or 64
                    local targetCopy, targetReason = stableCopy(row.target, 3, { count = limit })
                    if targetCopy == nil then
                        return restoreFailure(rowPath .. ".target", targetReason or "invalid target")
                    end
                end
            end
        end
    end
    for index, zone in ipairs(source.zones) do
        if zone.kind == "parking" then
            local valid, parkingReason = BaseLife.parkingZoneValid(zone, source.zones)
            if not valid then
                return restoreFailure(path .. ".zones[" .. tostring(index) .. "]",
                    parkingReason)
            end
        end
    end
    okay, reason = validRecordArray(source.completed, path .. ".completed", 24)
    if not okay then return false, reason end
    for index = 1, reason do
        local rowCopy, rowReason = stableCopy(source.completed[index], 2, { count = 32 })
        if rowCopy == nil then
            return restoreFailure(path .. ".completed[" .. tostring(index) .. "]",
                rowReason or "invalid completed record")
        end
    end
    local workOkay, workReason = validWorkSource(source, path .. ".work")
    if not workOkay then return false, workReason end
    local productionOkay, productionReason = validProductionSource(source, path .. ".production")
    if not productionOkay then return false, productionReason end
    local farmOkay, farmReason = validFarmSource(source, path .. ".farm")
    if not farmOkay then return false, farmReason end
    return true
end

local function validateRestoreSource(source)
    if type(source) ~= "table" or source.version ~= BaseLife.VERSION
        or type(source.bases) ~= "table" or type(source.residents) ~= "table"
        or type(source.restrictions) ~= "table" then
        return false, "invalid_base_life_state"
    end
    for _, field in ipairs({ "nextBaseSerial", "nextZoneSerial", "nextStorageSerial",
        "nextTargetSerial", "nextJobSerial" }) do
        local value = source[field]
        if not finiteNumber(value) or value < 1 or value ~= math.floor(value) then
            return restoreFailure("$.baseLife." .. field, "expected positive integer")
        end
    end
    if source.nextObjectSerial ~= nil then
        local value = source.nextObjectSerial
        if not finiteNumber(value) or value < 1 or value ~= math.floor(value) then
            return restoreFailure("$.baseLife.nextObjectSerial", "expected positive integer")
        end
    end
    for id, base in pairs(source.bases) do
        if type(id) ~= "string" then
            return restoreFailure("$.baseLife.bases[" .. tostring(id) .. "]", "non-string key")
        end
        local okay, reason = validBaseSource(base, id,
            "$.baseLife.bases[" .. id .. "]")
        if not okay then return false, reason end
    end
    if source.activeBaseId ~= nil and (type(source.activeBaseId) ~= "string"
        or source.bases[source.activeBaseId] == nil) then
        return restoreFailure("$.baseLife.activeBaseId", "unknown base reference")
    end
    for id, resident in pairs(source.residents) do
        local path = "$.baseLife.residents[" .. tostring(id) .. "]"
        if type(id) ~= "string" or id == "" or type(resident) ~= "table" then
            return restoreFailure(path, "invalid resident")
        end
        if type(resident.baseId) ~= "string" or source.bases[resident.baseId] == nil then
            return restoreFailure(path .. ".baseId", "unknown base reference")
        end
        if not BaseLife.ROLES[resident.role] then
            return restoreFailure(path .. ".role", "invalid resident role")
        end
        if type(resident.duty) ~= "boolean" then
            return restoreFailure(path .. ".duty", "expected boolean")
        end
    end
    for id, restriction in pairs(source.restrictions) do
        local path = "$.baseLife.restrictions[" .. tostring(id) .. "]"
        if type(id) ~= "string" or id == "" or not BaseLife.RESTRICTIONS[restriction] then
            return restoreFailure(path, "invalid restriction")
        end
    end
    if source.restrictionOwners ~= nil then
        if type(source.restrictionOwners) ~= "table" then
            return restoreFailure("$.baseLife.restrictionOwners", "expected owner map")
        end
        for id, owner in pairs(source.restrictionOwners) do
            if type(id) ~= "string" or source.restrictions[id] == nil
                or type(owner) ~= "string" or #owner == 0 or #owner > 96 then
                return restoreFailure("$.baseLife.restrictionOwners", "invalid restriction owner")
            end
        end
    end
    local okay, countOrReason = validRecordArray(source.history, "$.baseLife.history",
        SC.StableValue.limit(U().config("baseHistoryLimit")))
    if not okay then return false, countOrReason end
    for index = 1, countOrReason do
        local rowCopy, rowReason = stableCopy(source.history[index], 3, { count = 64 })
        if rowCopy == nil then
            return restoreFailure("$.baseLife.history[" .. tostring(index) .. "]",
                rowReason or "invalid history record")
        end
    end
    return true
end

local function refreshRestoredProtection(priorRestrictions, restoredRestrictions)
    if not SC.Registry or type(SC.Registry.byId) ~= "function"
        or not SC.Commands
        or type(SC.Commands.refreshPlayerAttackProtection) ~= "function" then return end
    local changed = {}
    for id in pairs(priorRestrictions or {}) do changed[id] = true end
    for id in pairs(restoredRestrictions or {}) do changed[id] = true end
    for id in pairs(changed) do
        local record = SC.Registry.byId(id)
        if record and record.actor then
            SC.Commands.refreshPlayerAttackProtection(record.actor)
        end
    end
end

function operations.reportOrphanJobs(source)
    local counts, kinds = {}, {}
    for _, base in pairs(source.bases) do
        for _, row in ipairs(base.jobs or {}) do
            if operations.isUnknownSavedJob(row) then
                local kind = row.type
                if not counts[kind] then kinds[#kinds + 1] = kind end
                counts[kind] = (counts[kind] or 0) + 1
            end
        end
    end
    table.sort(kinds)
    for _, kind in ipairs(kinds) do
        -- Restore emits every kind once, even when several settle together.
        print("[LivingFellows][base-job] orphan job kind settled: " .. kind
            .. " (" .. tostring(counts[kind]) .. ")")
    end
end

function BaseLife.restore(source)
    local priorRestrictions = document and document.restrictions
    if source == nil then
        operations.jobCustodyCommitted = false
        document, draftZone = emptyDocument(), nil
        operations.reset()
        residentAudit.reset(document.residents)
        autonomousTreeScan, autonomousBodyScan = nil, nil
        autonomousBodyUrgencyBaseId, autonomousBodyUrgencyUntil = nil, nil
        autonomousWorkerCursor, autonomousRetryAt = 0, {}
        autoFloorScan, autoFloorLinks = nil, {}
        refreshRestoredProtection(priorRestrictions, document.restrictions)
        operations.jobCustodyCommitted = true
        if Lifecycle.jobEvents then Lifecycle.jobEvents.endAllJobs() end
        return true, document
    end
    local stable, reason = stableCopy(source, 24, { count = 65536 })
    if stable == nil then return restoreFailure("$.baseLife", reason or "copy failed") end
    local valid, validationReason = validateRestoreSource(stable)
    if not valid then return false, validationReason end
    local normalized, candidate = pcall(normalize, stable)
    if not normalized or type(candidate) ~= "table" then
        return restoreFailure("$.baseLife", normalized and "normalization failed" or candidate)
    end
    operations.jobCustodyCommitted = false
    document = candidate
    residentAudit.reset(document.residents)
    draftZone = nil
    operations.reset(activeBase())
    autonomousTreeScan, autonomousBodyScan = nil, nil
    autonomousBodyUrgencyBaseId, autonomousBodyUrgencyUntil = nil, nil
    autonomousWorkerCursor, autonomousRetryAt = 0, {}
    autoFloorScan, autoFloorLinks = nil, {}
    bumpWorkConsistencyRevision()
    refreshRestoredProtection(priorRestrictions, document.restrictions)
    operations.jobCustodyCommitted = true
    operations.reportOrphanJobs(stable)
    if Lifecycle.jobEvents then Lifecycle.jobEvents.endAllJobs() end
    return true, document
end

function BaseLife.reset()
    operations.jobCustodyCommitted = false
    document, draftZone = emptyDocument(), nil
    operations.reset()
    residentAudit.reset(document.residents)
    autonomousTreeScan, autonomousBodyScan = nil, nil
    autonomousBodyUrgencyBaseId, autonomousBodyUrgencyUntil = nil, nil
    autonomousWorkerCursor, autonomousRetryAt = 0, {}
    autoFloorScan, autoFloorLinks = nil, {}
    bumpWorkConsistencyRevision()
    if Lifecycle.jobEvents then Lifecycle.jobEvents.endAllJobs() end
end

BaseLife.reset()

if SC.SaveSections then SC.SaveSections.publish("BaseLife", BaseLife) end

if SC.GameplayUtil and SC.GameplayUtil.onWorkOwnershipMutation then
    SC.GameplayUtil.onWorkOwnershipMutation("base-life", function()
        local base = SC.BaseLife
        if base and type(base.noteWorkOwnershipMutation) == "function" then
            base.noteWorkOwnershipMutation()
        end
    end, 10)
end

if SC.GameplayUtil and SC.GameplayUtil.onContainerChanged then
    SC.GameplayUtil.onContainerChanged("base-life", function(container)
        local base = SC.BaseLife
        if base and type(base.noteStockContainerChanged) == "function" then
            base.noteStockContainerChanged(container)
        end
    end, 10)
end

SC.provideRole("camp", "BaseLife")

return BaseLife
