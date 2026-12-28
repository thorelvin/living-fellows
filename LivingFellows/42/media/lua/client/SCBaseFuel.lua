-- SPDX-License-Identifier: MIT
-- Shared rules for camp chores that borrow one exact item: gasoline cans for
-- refueling, and the tire pump or water vessel for car upkeep.
if type(require) == "function" then
    require "SCCustody"
    require "SCCustodyWorkChecks"
end
LivingFellows = LivingFellows or {}
local SC = LivingFellows
SC.BaseFuel = SC.BaseFuel or {}
local Fuel = SC.BaseFuel
local Custody = SC.Custody
local Checks = SC.CustodyWorkChecks

Fuel.MARKER = "LF_RefuelJobId"
Fuel.UPKEEP_MARKER = "LF_UpkeepJobId"
Fuel.EPSILON = 0.02

local function U() return SC.GameplayUtil end
local function call(object, method, ...)
    if object == nil then return nil end
    local value, okay = U().call(object, method, ...)
    if okay then return value end
    return nil
end

-- A marker reserves its item only while an open job still names that exact
-- item. A cancelled job, a worker who died carrying it or a can the player
-- took leaves the marker behind, and that must not hide the item from every
-- camp system for good.
local function liveJobForItem(item, jobId)
    local job = jobId ~= nil and SC.BaseLife and type(SC.BaseLife.job) == "function"
        and SC.BaseLife.job(jobId) or nil
    local target = type(job) == "table" and job.target or nil
    if type(target) ~= "table" or target.itemId == nil
        or job.state == "completed" or job.state == "cancelled"
        or tostring(target.itemId) ~= tostring(call(item, "getID")) then
        return nil
    end
    return jobId
end

function Fuel.liveMarker(item, key)
    local data = item and U().modData(item) or nil
    return liveJobForItem(item, type(data) == "table" and data[key or Fuel.MARKER] or nil)
end

local function liveMark(item, data, key)
    return liveJobForItem(item, data[key]) ~= nil
end

function Fuel.reserved(item)
    if SC.ExpeditionFuel and SC.ExpeditionFuel.reserved(item) then return true end
    return Fuel.liveMarker(item, Fuel.MARKER) ~= nil
        or Fuel.liveMarker(item, Fuel.UPKEEP_MARKER) ~= nil
end

if not Custody.registered("refuel-or-upkeep", "SCBaseFuel") then
    Custody.claim {
        name = "refuel-or-upkeep", owner = "SCBaseFuel",
        marks = { "LF_RefuelJobId", "LF_UpkeepJobId" },
        check = Checks.refuelOrUpkeep, live = liveMark, jobId = true, clearOnHolderGone = true,
        deathOrder = { LF_RefuelJobId = 2, LF_UpkeepJobId = 3 },
    }
end

function Fuel.workerIdGone(id)
    return SC.Lifecycle.isGone(id)
end

function Fuel.workerGone(job)
    if type(job) ~= "table" or type(SC.Registry) ~= "table" then return false end
    for _, id in ipairs({ job.assignedId or false, job.reservedBy or false }) do
        if id and not Fuel.workerIdGone(id) then return false end
    end
    return true
end

-- A companion is dying with borrowed chore items on it. They stay with the
-- body, unmarked, so the player loots an ordinary can, pump or cargo item;
-- the job releases its receipt once the worker has left the registry.
function Fuel.prepareActorRetirement(actor)
    local inventory = actor and U().inventory(actor) or nil
    if not inventory then return true end
    local items = type(U().inventoryItemsDeep) == "function"
        and U().inventoryItemsDeep(inventory, 1024, 24)
        or U().inventoryItems(inventory, 1024)
    local marks = Custody.holderGoneMarks()
    for _, item in ipairs(items) do
        local data = U().modData(item)
        if type(data) == "table" then
            for _, key in ipairs(marks) do data[key] = nil end
        end
    end
    return true
end

-- Companion inventories are reconstructed on load, which assigns new native
-- item IDs. Rebind only a uniquely marked item owned by this restored worker;
-- the persistent job ID and worker reservation are the stable evidence.
function Fuel.rebindRestoredItems(actor)
    local id = actor and U().idOf(actor) or nil
    local inventory = actor and U().inventory(actor) or nil
    if id == nil or inventory == nil or not SC.BaseLife then return false end
    local items = type(U().inventoryItemsDeep) == "function"
        and U().inventoryItemsDeep(inventory, 1024, 24)
        or U().inventoryItems(inventory, 1024)
    local matches, conflicts = {}, {}
    local markerKeys = { Fuel.MARKER, Fuel.UPKEEP_MARKER }
    for _, item in ipairs(items) do
        local data = U().modData(item)
        if type(data) == "table" then
            for _, key in ipairs(markerKeys) do
                local jobId = data[key]
                local job = jobId and SC.BaseLife.job(jobId) or nil
                local target = job and job.target or nil
                if target and target.itemId ~= nil
                    and job.state ~= "completed" and job.state ~= "cancelled"
                    and (job.assignedId == id or job.reservedBy == id) then
                    if matches[jobId] and matches[jobId] ~= item then
                        conflicts[jobId] = true
                    else
                        matches[jobId] = item
                    end
                end
            end
        end
    end
    local recovered = true
    for jobId, item in pairs(matches) do
        local job = SC.BaseLife.job(jobId)
        local home, _, container = Fuel.sourceState(job)
        local sourceConflict = false
        if home == "loaded" then
            for _, stored in ipairs(U().inventoryItems(container, 4096)) do
                if stored ~= item and (Fuel.marker(stored, Fuel.MARKER) == jobId
                    or Fuel.marker(stored, Fuel.UPKEEP_MARKER) == jobId) then
                    sourceConflict = true
                    break
                end
            end
        end
        if conflicts[jobId] or sourceConflict then
            recovered = false
        else
            -- A borrowed item placed in a bag still belongs to this worker,
            -- but all three chore runners transfer from the root inventory.
            -- Move that exact object into the root before renewing its ID.
            local root = U().inventoryContains(inventory, item) == true
            local source = not root and call(item, "getContainer") or nil
            if not root then
                if not source or type(U().transferItemVerified) ~= "function"
                    or U().transferItemVerified(source, inventory, item) ~= true then
                    recovered = false
                else
                    root = true
                end
            end
            local nativeId = call(item, "getID")
            if root and nativeId ~= nil and job and job.target then
                local oldId = job.target.itemId
                local receipt = job.type == "refuel_generator" and job.target.receipt
                    or nil
                if type(receipt) == "table" and receipt.itemId ~= nil
                    and tostring(receipt.itemId) == tostring(oldId) then
                    -- This receipt already belonged to the exact marked can.
                    -- A pre-existing mismatch must still fail settlement.
                    receipt.itemId = nativeId
                end
                job.target.itemId = nativeId
            else
                recovered = false
            end
        end
    end
    return recovered
end

-- Where the exact borrowed item belongs: "loaded" with its storage and
-- container, "unloaded" (it may still be there), "removed" (the player
-- unmarked that storage) or "none" (nothing borrowed yet).
function Fuel.sourceState(job)
    local id = type(job) == "table" and type(job.target) == "table"
        and job.target.sourceStorageId or nil
    if id == nil then return "none" end
    local storage = SC.BaseLife.storage(id)
    if not storage then return "removed" end
    local container = SC.BaseLife.resolveContainer(storage)
    if not container then return "unloaded" end
    return "loaded", storage, container
end

-- Clear a borrowed item's marker where it can still be reached: its loaded
-- source storage. A marker anywhere else goes stale with its job.
function Fuel.clearStoredMark(job, key)
    local state, _, container = Fuel.sourceState(job)
    if state ~= "loaded" then return false end
    for _, item in ipairs(U().inventoryItems(container, 4096)) do
        if Fuel.marker(item, key) == job.id then
            return Fuel.clearMark(item, job.id, key)
        end
    end
    return false
end

-- Stop this chore's own native action before its receipt is dropped.
function Fuel.stopNative(actor, kinds, reason)
    local native = SC.NativeActions
    local kind = native and type(native.workKind) == "function"
        and native.workKind(actor) or nil
    if kind == nil or not kinds[kind] then return true end
    if native.isWorkActive(actor) == true then
        return native.cancelWork(actor, reason)
    end
    return native.finishWork(actor)
end

function Fuel.marker(item, key)
    local data = item and U().modData(item) or nil
    return type(data) == "table" and data[key or Fuel.MARKER] or nil
end

function Fuel.mark(item, jobId, key)
    return Custody.mark(item, key or Fuel.MARKER, jobId, liveMark)
end

function Fuel.clearMark(item, jobId, key)
    return Custody.unmark(item, key or Fuel.MARKER, jobId)
end

function Fuel.gasAmount(item)
    local fluid = call(item, "getFluidContainer")
    local gasOkay, gas = pcall(function() return Fluid.Petrol end)
    if not fluid or not gasOkay or not gas or call(fluid, "contains", gas) ~= true
        or call(fluid, "isMixture") ~= false then return 0 end
    local total = tonumber(call(fluid, "getAmount"))
    local pure = tonumber(call(fluid, "getSpecificFluidAmount", gas))
    if not total or not pure or total <= Fuel.EPSILON
        or math.abs(total - pure) > Fuel.EPSILON then return 0 end
    return total
end

function Fuel.sourceCan(actor, ownerState, choiceKey)
    local rows = SC.BaseLife.storageRows(nil, true)
    if actor and not ownerState then
        table.sort(rows, function(a, b)
            local aObject = SC.BaseLife.resolveObject(a)
            local bObject = SC.BaseLife.resolveObject(b)
            local aDistance = U().distanceSq(actor, aObject)
            local bDistance = U().distanceSq(actor, bObject)
            if aDistance ~= bDistance then return aDistance < bDistance end
            return tostring(a.id) < tostring(b.id)
        end)
    end
    local choices = {}
    for _, storage in ipairs(rows) do
        local container = SC.BaseLife.resolveContainer(storage)
        if container then
            local items = U().inventoryItems(container, math.huge)
            local blocked, blockedByType, availableByType = {}, {}, {}
            for _, item in ipairs(items) do
                local kind = U().itemType(item)
                local protected = Fuel.reserved(item)
                    or (SC.WorkTransport and SC.WorkTransport.foreignProtected
                        and SC.WorkTransport.foreignProtected(item, actor) == true)
                blocked[item] = protected == true
                if kind ~= nil and protected then
                    blockedByType[kind] = (blockedByType[kind] or 0) + 1
                end
            end
            for _, item in ipairs(items) do
                local kind = U().itemType(item)
                if kind ~= nil and blocked[item] ~= true
                    and Fuel.gasAmount(item) > 0 then
                    if availableByType[kind] == nil then
                        availableByType[kind] = math.max(0,
                            SC.BaseLife.availableCountExact(storage, kind)
                                - (blockedByType[kind] or 0))
                    end
                    if availableByType[kind] > 0 then
                        if not actor or not ownerState then
                            return storage, container, item
                        end
                        local object = SC.BaseLife.resolveObject(storage)
                        if object then
                            choices[#choices + 1] = {
                                id = storage.id, object = object,
                                storage = storage, container = container,
                                item = item,
                            }
                        end
                        break
                    end
                end
            end
        end
    end
    if #choices > 0 and SC.Navigation
        and type(SC.Navigation.selectInteraction) == "function" then
        local selected, reason = SC.Navigation.selectInteraction(actor, ownerState,
            "fuel_source:" .. tostring(choiceKey or "base"), choices,
            { nodeBudget = 1600, workCampOnly = true, workReach = true })
        if selected then
            return selected.storage, selected.container, selected.item
        end
        return nil, nil, nil, reason == "pending" and "fuel_route_pending"
            or reason == "unknown" and "fuel_route_unknown"
            or "fuel_route_unreachable"
    end
    if #choices > 0 then
        local first = choices[1]
        return first.storage, first.container, first.item
    end
    return nil
end

function Fuel.sourceFor(job)
    local storage = job.target.sourceStorageId
        and SC.BaseLife.storage(job.target.sourceStorageId) or nil
    return storage, storage and SC.BaseLife.resolveContainer(storage) or nil
end

function Fuel.itemFor(job, actor)
    local function matching(item)
        return item and Fuel.marker(item) == job.id
            and (job.target.itemId == nil
                or tostring(call(item, "getID")) == tostring(job.target.itemId))
    end
    for _, item in ipairs(U().inventoryItems(U().inventory(actor), 1024)) do
        if matching(item) then return item, true end
    end
    local _, container = Fuel.sourceFor(job)
    for _, item in ipairs(U().inventoryItems(container, 4096)) do
        if matching(item) then return item, false end
    end
    return nil
end

-- A failed exact lookup after a vehicle action is not proof of loss. The
-- worker or shelf may hold a nested item, or a restored ID may still be
-- awaiting rebind. Only a complete bounded read of both ends can close it.
function Fuel.vehicleSupplyLost(actor, job, key)
    local home, _, source = Fuel.sourceState(job)
    local inventory = U().inventory(actor)
    if home ~= "loaded" or not inventory or job.target.itemId == nil then return false end
    local function absent(root, remaining)
        local containers, seen = { root }, { [root] = true }
        for _, container in ipairs(containers) do
            local count = tonumber(call(call(container, "getItems"), "size"))
            if not count or count < 0 or count > remaining then return false end
            local items = U().inventoryItems(container, remaining)
            if #items ~= count then return false end
            remaining = remaining - count
            for _, item in ipairs(items) do
                local id = call(item, "getID")
                if id == nil or tostring(id) == tostring(job.target.itemId) then return false end
                -- Reading getModData on an unmarked item can allocate a table.
                if call(item, "hasModData") ~= false then
                    local data = U().modData(item)
                    if type(data) ~= "table" or data[key] == job.id then return false end
                end
                local nested = U().containedInventory(item)
                if not nested and (U().instanceOf(item, "InventoryContainer")
                    or call(item, "getCategory") == "Container") then return false end
                if nested and not seen[nested] then
                    if #containers >= 25 then return false end
                    seen[nested], containers[#containers + 1] = true, nested
                end
            end
        end
        return true
    end
    return absent(inventory, 1024) and absent(source, 4096)
end

SC.Lifecycle.on("actor-retired-items", "base-fuel", function(actor)
    return Fuel.prepareActorRetirement(actor)
end, { order = 10 })

return Fuel
