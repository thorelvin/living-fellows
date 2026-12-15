-- SPDX-License-Identifier: MIT

if type(require) == "function" then require "SCLifecycle" end
if type(require) == "function" then require "SCCustody" end
if type(require) == "function" then
    pcall(require, "SCBaseLife")
    pcall(require, "SCLogYard")
    pcall(require, "SCPersistence")
    pcall(require, "SCNativeList")
end

LivingFellows = LivingFellows or {}
local SC = LivingFellows
SC.WorkTransport = SC.WorkTransport or {}
local Transport = SC.WorkTransport

Transport.VERSION = 1
Transport.MARKERS = {
    id = "LF_WorkReceiptId",
    state = "LF_WorkReceiptState",
    build = "LF_WorkReceiptBuildId",
}

local liveItems = {}
local liveWorldItems = {}
local metrics = {
    reservations = 0, collections = 0, deliveries = 0,
    recoveryAttempts = 0, reconstructions = 0, quarantines = 0,
    markerCleanups = 0, markerCleanupFailures = 0,
    firstReservationAt = nil, lastDeliveryAt = nil,
}
local terminalPhases = { delivered = true, released = true, cancelled = true }
local allowedProtectedOperations = {
    read = true, work_transport = true, release_work_cargo = true, player_move = true,
}

local function U()
    return SC.GameplayUtil
end

local function now()
    return U().nowMs()
end

local function touchWorkOwnership()
    if SC.BaseLife and type(SC.BaseLife.noteWorkOwnershipMutation) == "function" then
        SC.BaseLife.noteWorkOwnershipMutation()
    end
end

local function invoke(object, name, ...)
    return U().call(object, name, ...)
end

local function clean(value, maximum)
    local text = tostring(value or "")
    text = string.gsub(text, "[%c]", "")
    if #text > (maximum or 160) then text = string.sub(text, 1, maximum or 160) end
    return text
end

local function itemData(item)
    if item == nil then return nil end
    local data, ok = invoke(item, "getModData")
    if ok and type(data) == "table" then return data end
    if type(item) == "table" then
        item.modData = item.modData or item.__modData or {}
        return item.modData
    end
    return nil
end

local function markerState(item)
    local data = itemData(item)
    return data and data[Transport.MARKERS.state] or nil
end

local function mark(item, receipt, state)
    local data = itemData(item)
    if not data then return false, "work_item_mod_data_unavailable" end
    local existing = data[Transport.MARKERS.id]
    if existing ~= nil and existing ~= receipt.id then return false, "work_item_already_reserved" end
    local beforeId, beforeState, beforeBuild = data[Transport.MARKERS.id],
        data[Transport.MARKERS.state], data[Transport.MARKERS.build]
    data[Transport.MARKERS.id] = receipt.id
    data[Transport.MARKERS.state] = state
    data[Transport.MARKERS.build] = nil
    if data[Transport.MARKERS.id] ~= receipt.id
        or data[Transport.MARKERS.state] ~= state then
        data[Transport.MARKERS.id], data[Transport.MARKERS.state],
            data[Transport.MARKERS.build] = beforeId, beforeState, beforeBuild
        return false, "work_item_marker_not_retained"
    end
    if beforeId ~= receipt.id or beforeState ~= state or beforeBuild ~= nil then
        touchWorkOwnership()
    end
    return true
end

local function clearMarker(item, receiptId)
    local data = itemData(item)
    if not data then return false, "work_item_mod_data_unavailable" end
    if data[Transport.MARKERS.id] ~= receiptId then
        return false, "work_item_marker_identity_changed"
    end
    data[Transport.MARKERS.id] = nil
    data[Transport.MARKERS.state] = nil
    if data[Transport.MARKERS.build] == receiptId then
        data[Transport.MARKERS.build] = nil
    end
    if data[Transport.MARKERS.id] ~= nil or data[Transport.MARKERS.state] ~= nil then
        return false, "work_item_marker_clear_failed"
    end
    touchWorkOwnership()
    return true
end

local function markerOf(item, data)
    data = data or itemData(item)
    local id = data and data[Transport.MARKERS.id]
    if id and SC.BaseLife and SC.BaseLife.workMarkerOrphan and SC.BaseLife.workMarkerOrphan(id)
        and clearMarker(item, id) then return nil end
    return id
end

local function itemNativeId(item)
    local value, ok = invoke(item, "getID")
    if ok and value ~= nil then return value end
    if type(item) == "table" then return item.id or item.nativeId end
    return nil
end

local function itemOwner(item)
    local owner, ok = invoke(item, "getContainer")
    if ok then return owner, true end
    if type(item) == "table" then return item.container, true end
    return nil, false
end

local function itemWorldLink(item)
    local worldItem, ok = invoke(item, "getWorldItem")
    if ok then return worldItem, true end
    if type(item) == "table" then return item.worldItem, true end
    return nil, false
end

local function listForContainer(container)
    local items, ok = invoke(container, "getItems")
    if ok and items ~= nil then return items, true end
    if type(container) == "table" and type(container.items) == "table" then
        return container.items, true
    end
    return nil, false
end

local function listCount(list)
    if type(list) == "table" then return #list, true end
    local count, ok = invoke(list, "size")
    count = ok and tonumber(count) or nil
    if count == nil then return nil, false end
    return math.max(0, math.floor(count)), true
end

local function listEntry(list, index)
    if SC.NativeList then return SC.NativeList.get(list, index) end
    if type(list) == "table" then return list[index + 1], true end
    return nil, false
end

local function containerMembership(container, item, maximum)
    if not container or not item then return nil end
    if U().containerContainsIdentity then
        local present = U().containerContainsIdentity(container, item,
            maximum or U().config("workRecoveryInventoryScanLimit") or 4096)
        if present ~= nil then return present end
    end
    local list, readable = listForContainer(container)
    if not readable then return nil end
    local count, countReadable = listCount(list)
    maximum = math.max(1, tonumber(maximum) or 4096)
    if not countReadable or count > maximum then return nil end
    for index = 0, count - 1 do
        local candidate, available = listEntry(list, index)
        if not available then return nil end
        if candidate == item then return true end
    end
    return false
end

local function verifiedContainerOwner(container, item)
    local present = containerMembership(container, item,
        U().config("workRecoveryInventoryScanLimit") or 4096)
    local owner, readable = itemOwner(item)
    if present == nil or not readable then return nil end
    return present == true and owner == container
end

local function capacity(container, actor, item)
    if not container or not actor or not item then return false, "capacity_context_missing" end
    if type(U().containerHasRoom) == "function" then
        return U().containerHasRoom(container, actor, item)
    end
    local allowed, called = invoke(container, "hasRoomFor", actor, item)
    if not called then return false, "capacity_unavailable" end
    if allowed ~= true then return false, "destination_full" end
    return true
end

local function storageById(id)
    for _, storage in ipairs(SC.BaseLife and SC.BaseLife.storageRows
        and SC.BaseLife.storageRows(nil, false) or {}) do
        if storage.id == id then return storage end
    end
    return nil
end

-- Choose a real, currently open destination for this exact item. The selected
-- container is only a preference; a different marker of the same category is
-- valid when the first one fills while the worker is walking.
function Transport.destinationFor(order, receipt, actor, item)
    local preferred = storageById(order and order.destinationStorageId)
    local yard = SC.LogYard
    local yardReason
    if order and order.material == "logs" and yard and yard.hasZone
        and yard.hasZone() and U().itemType(item) == "Base.Log" then
        local selected = receipt and receipt.destinationZoneId
            and yard.restoreDestination(receipt) or nil
        local occupancy = selected and yard.contents(selected.square) or nil
        if not occupancy or occupancy.units >= 4 or occupancy.splitPending then
            selected, yardReason = yard.select(actor, order.destinationZoneId)
        end
        if selected then
            if receipt and (receipt.destinationZoneId ~= selected.zoneId
                or not receipt.destinationPoint
                or receipt.destinationPoint.x ~= selected.x
                or receipt.destinationPoint.y ~= selected.y) then
                local changed, reason = SC.BaseLife.retargetWorkReceipt(receipt.id, selected)
                if not changed then return nil, nil, reason end
            end
            return selected, selected.square
        end
    end
    local category = preferred and preferred.category
        or order and order.material == "logs" and "construction" or nil
    if not category then return nil, nil, yardReason or "destination_storage_invalid" end
    local first = storageById(receipt and receipt.destinationStorageId) or preferred
    local candidates, seen = {}, {}
    if first then candidates[#candidates + 1] = first end
    if preferred then candidates[#candidates + 1] = preferred end
    for _, storage in ipairs(SC.BaseLife.depositStorageRows(category)) do
        candidates[#candidates + 1] = storage
    end
    local unloaded, loaded = false, false
    for _, storage in ipairs(candidates) do
        if storage and not seen[storage.id] then
            seen[storage.id] = true
            if storage.deposits ~= false and storage.category == category then
                local container = SC.BaseLife.resolveContainer(storage)
                if container then
                    loaded = true
                    if capacity(container, actor, item) == true then
                        if receipt and (receipt.destinationStorageId ~= storage.id
                            or receipt.destinationZoneId ~= nil) then
                            local changed, reason = SC.BaseLife.retargetWorkReceipt(receipt.id, storage.id)
                            if not changed then return nil, nil, reason end
                        end
                        return storage, container
                    end
                else unloaded = true end
            end
        end
    end
    return nil, nil, yardReason or (not loaded and unloaded
        and "destination_storage_unloaded" or "destination_full")
end

local function actorById(id)
    local actor = U().resolveActor(id)
    return actor
end

local function receiptActor(receipt)
    return receipt and actorById(receipt.actorId) or nil
end

local function terminal(receipt)
    return receipt and terminalPhases[receipt.phase] == true
end

local function setFailure(receipt, reason, phase)
    if not receipt then return false, reason end
    local beforePhase = receipt.phase
    receipt.phase = phase or receipt.phase or "recovery"
    receipt.blocker = clean(reason, 160)
    receipt.updatedAt = now()
    if receipt.phase ~= beforePhase then touchWorkOwnership() end
    return false, receipt.blocker
end

local function retryDelay(attempts)
    local base = tonumber(U().config("workRecoveryRetryBaseMs")) or 500
    local maximum = tonumber(U().config("workRecoveryRetryMaximumMs")) or 5000
    return math.min(maximum, base * (2 ^ math.max(0, (attempts or 1) - 1)))
end

local function quarantine(receipt, reason, owner, preserveDetachedProof)
    metrics.quarantines = metrics.quarantines + 1
    receipt.phase = "quarantined"
    receipt.owner = owner or receipt.owner or "unknown"
    receipt.detachedProof = preserveDetachedProof == true and receipt.detachedProof == true
    receipt.blocker = clean(reason, 160)
    receipt.nextRetryAt = 0
    receipt.updatedAt = now()
    liveItems[receipt.id], liveWorldItems[receipt.id] = nil, nil
    touchWorkOwnership()
    if owner ~= "retired" and SC.BaseLife and SC.BaseLife.blockGatherOrder then
        SC.BaseLife.blockGatherOrder(receipt.orderId, receipt.blocker)
    end
    return false, receipt.blocker
end

local function ownsChefFireSupply(item, data, actor, jobId)
    if type(jobId) ~= "string" or not actor or type(actor) == "string"
        or not SC.BaseLife or not SC.BaseLife.job then return false end
    local job = SC.BaseLife.job(jobId)
    local owner = U().idOf(actor)
    if not job or job.type ~= "cook" or not owner or (job.reservedBy or job.assignedId) ~= owner
        or job.state == "completed" or job.state == "cancelled"
        or itemOwner(item) ~= U().inventory(actor) then return false end
    local id = itemNativeId(item)
    if id == nil then return false end
    for _, receipt in ipairs(job.target and job.target.chefSupplies or {}) do
        if receipt.heatSupply == true and receipt.token == data.SC_ChefSupplyReceipt
            and receipt.oldId ~= nil and tostring(receipt.oldId) == tostring(id) then return true end
    end
    return false
end


local Custody = SC.Custody
do
    local function register(claim)
        if not Custody.registered(claim.name, claim.owner) then
            Custody.claim(claim)
        end
    end

    local function choreReserved(item, _, ctx)
        if SC.BaseWork and SC.BaseWork.choreReserved
            and SC.BaseWork.choreReserved(item, ctx.exceptWashJobId) then return true end
    end

    local function floorSortHeld(item, data, includeStack)
        if data.LF_FloorSortJob == nil then return nil end
        if not SC.BaseLife or type(SC.BaseLife.job) ~= "function" then
            return true, "floor_sort_owner_unavailable"
        end
        local job = SC.BaseLife.job(data.LF_FloorSortJob)
        local claim = job and job.type == "sort_floor" and type(job.target) == "table"
            and job.target.floorCargo or nil
        local nativeId = tonumber(itemNativeId(item))
        -- Only the exact claim holds a foreign item. Cargo also keeps its stack.
        if type(claim) == "table" and nativeId ~= nil then
            if tonumber(claim.itemId) == nativeId then return true, "floor_sort_item_owned" end
            if includeStack then
                local stack = job.target.floorStack
                for _, id in ipairs(stack and stack.ids or {}) do
                    if id == nativeId then return true end
                end
            end
        end
    end

    local function fieldMarked(data)
        return data.LF_FieldOrder ~= nil or data.LF_FieldBorrowedAxe ~= nil
            or data.LF_FieldCarryWorker ~= nil
    end

    local function productionToolHeld(item)
        return not SC.Production or type(SC.Production.toolReserved) ~= "function"
            or SC.Production.toolReserved(item) ~= false
    end

    local function receiptHeld(id)
        local receipt = SC.BaseLife and SC.BaseLife.workReceipt
            and SC.BaseLife.workReceipt(id) or nil
        return receipt == nil or not terminal(receipt)
    end

    register({
        name = "bandage-wash", owner = "SCBandageWashing", marks = { "LF_DressingWashJob" },
        check = function(item, _, ctx)
            if SC.BandageWashing and SC.BandageWashing.reserved(item, ctx.exceptWashJobId) then
                return true
            end
        end,
    })
    register({
        name = "force-entry-tool", owner = "SCForceEntry", marks = { "LF_ForceEntryTool" },
        check = function(item)
            if SC.ForceEntry and SC.ForceEntry.protected(item) then return true end
        end,
    })
    register({
        name = "sort-batch", owner = "SCWorkTransport", marks = { "LF_SortBatchJob" },
        check = function(item)
            if SC.SortBatch and SC.SortBatch.protected(item) then return true end
        end,
    })
    register({
        name = "farm-reserved", owner = "SCFarmWork", marks = {},
        check = function(item, _, ctx)
            if SC.FarmWork and SC.FarmWork.isItemProtected
                and SC.FarmWork.isItemProtected(item, ctx.actor, ctx.operation) then return true end
        end,
    })
    register({
        name = "chef-supply", owner = "SCChefWork", marks = { "SC_ChefSupplyReceipt" },
        check = function(item, data, ctx)
            if data.SC_ChefSupplyReceipt ~= nil
                and not ownsChefFireSupply(item, data, ctx.actor, ctx.chefFireJobId)
                and (not SC.BaseLife or not SC.BaseLife.chefSupplyReserved
                    or SC.BaseLife.chefSupplyReserved(data)) then return true end
        end,
    })
    register({
        name = "base-return", owner = "SCWorkTransport", marks = { "LF_BaseReturnOwner" },
        check = function(_, data, ctx)
            local actorOrId, operation = ctx.actor, ctx.operation
            if data.LF_BaseReturnOwner ~= nil
                and (actorOrId == nil or data.LF_BaseReturnOwner == tostring(type(actorOrId) == "string"
                    and actorOrId or U().idOf(actorOrId) or ""))
                and operation ~= "base_return_deposit" and not allowedProtectedOperations[operation] then
                return true
            end
        end,
    })
    register({
        name = "log-yard-split", owner = "SCLogYard", marks = { "LF_LogYardSplit" },
        check = function(item, data)
            if data.LF_LogYardSplit ~= nil and (not SC.LogYard or not SC.LogYard.splitReserved
                or SC.LogYard.splitReserved(item)) then return true end
        end,
    })
    register({
        name = "log-yard-bundle", owner = "SCLogYard", marks = { "LF_LogYardBundle" },
        check = function(item, data)
            if data.LF_LogYardBundle ~= nil and SC.LogYard and SC.LogYard.reserved
                and SC.LogYard.reserved(item) then return true end
        end,
    })
    register({
        name = "floor-sort", owner = "SCFloorSort", marks = { "LF_FloorSortJob" },
        check = function(item, data)
            return (floorSortHeld(item, data, true))
        end,
        variants = {
            foreign = function(item, data)
                return floorSortHeld(item, data, false)
            end,
        },
    })
    register({
        name = "field-work", owner = "SCFieldWork",
        marks = { "LF_FieldOrder", "LF_FieldBorrowedAxe", "LF_FieldCarryWorker" },
        check = function(item, data, ctx)
            if not fieldMarked(data) then return nil end
            -- The carrier can shelve its kept harvest without admitting a borrowed axe.
            local actorOrId = ctx.actor
            if ctx.operation == "kept_harvest_deposit" and data.LF_FieldOrder == nil
                and data.LF_FieldBorrowedAxe == nil and actorOrId ~= nil
                and data.LF_FieldCarryWorker == tostring(type(actorOrId) == "string"
                    and actorOrId or U().idOf(actorOrId) or "") then
                return false
            end
            return SC.FieldWork ~= nil and SC.FieldWork.reserved ~= nil
                and SC.FieldWork.reserved(item) == true
        end,
        variants = {
            foreign = function(item, data)
                if fieldMarked(data) and SC.FieldWork and SC.FieldWork.reserved
                    and SC.FieldWork.reserved(item) == true then return true end
            end,
        },
    })
    register({
        name = "production-tool", owner = "SCProduction", marks = { "LF_ProductionToolKey" },
        check = function(item, data, ctx)
            if data.LF_ProductionToolKey == nil then return nil end
            return productionToolHeld(item) and ctx.operation ~= "production_deposit"
                and ctx.operation ~= "production_release"
        end,
        variants = {
            foreign = function(item, data)
                if data.LF_ProductionToolKey ~= nil then return productionToolHeld(item) end
            end,
        },
    })
    register({
        name = "production-order", owner = "SCProduction", marks = { "LF_ProductionOrderId" },
        check = function(_, data, ctx)
            if data.LF_ProductionOrderId == nil then return nil end
            local live = SC.BaseLife and SC.BaseLife.productionOrderLive
                and SC.BaseLife.productionOrderLive(data.LF_ProductionOrderId)
            if live == false then data.LF_ProductionOrderId = nil return false end
            return ctx.operation ~= "production_deposit" and ctx.operation ~= "production_release"
        end,
        variants = {
            foreign = function(item, data, ctx)
                if data.LF_ProductionOrderId ~= nil and data.LF_ProductionToolKey == nil
                    and Transport.isCargoProtected(item, ctx.actor, "surplus_sort") then return true end
            end,
        },
    })
    register({
        name = "farm-receipt", owner = "SCFarmWork", marks = { "LF_FarmReceiptId" },
        check = function(_, data, ctx)
            if data.LF_FarmReceiptId ~= nil then
                return not (ctx.operation == "farm_return" or ctx.operation == "farm_deposit")
            end
        end,
        variants = {
            foreign = function(_, data)
                return data.LF_FarmReceiptId ~= nil
            end,
        },
    })
    register({
        name = "work-receipt", owner = "SCWorkTransport",
        marks = { "LF_WorkReceiptId", "LF_WorkReceiptBuildId" },
        check = function(item, data, ctx)
            local id = markerOf(item, data) or data[Transport.MARKERS.build]
            if id == nil or allowedProtectedOperations[ctx.operation] then return false end
            return receiptHeld(id)
        end,
        variants = {
            foreign = function(item, data)
                local id = markerOf(item, data)
                if id ~= nil and receiptHeld(id) then return true, "work_item_owned" end
                if data[Transport.MARKERS.build] ~= nil then return true, "work_item_building" end
            end,
        },
    })
    register({
        name = "expedition-fuel", owner = "SCExpeditionFuel", marks = { "LF_ExpeditionFuel" },
        check = function(item, data, ctx)
            local actor = ctx.actor
            if data and data.LF_ExpeditionFuel and SC.ExpeditionFuel and SC.ExpeditionFuel.reserved(item)
                and tostring(data.LF_ExpeditionFuel.ownerId or "")
                    ~= tostring(actor and SC.GameplayUtil.idOf(actor) or "") then return true end
        end,
    })
    register({
        name = "trade-recovery", owner = "SCTrade",
        marks = { "LF_TradeRecoveryId", "LF_TradeRecoveryState", "LF_TradeRecoveryBuildId" },
        check = function(_, data)
            return data.LF_TradeRecoveryId ~= nil or data.LF_TradeRecoveryBuildId ~= nil
        end,
    })
    register({
        name = "quest-item", owner = "SCFactionContracts", marks = { "LF_QuestItem" },
        check = function(_, data) return data.LF_QuestItem == true end,
    })
    register({
        name = "quest-reward", owner = "SCTrade", marks = { "LF_QuestReward" },
        check = function(_, data) return data.LF_QuestReward == true end,
    })
    register({
        name = "refuel-or-upkeep", owner = "SCBaseFuel",
        marks = { "LF_RefuelJobId", "LF_UpkeepJobId" },
        check = function(item, data)
            if (data.LF_RefuelJobId ~= nil or data.LF_UpkeepJobId ~= nil)
                and (not SC.BaseFuel or type(SC.BaseFuel.reserved) ~= "function"
                    or SC.BaseFuel.reserved(item) == true) then return true end
        end,
    })

    -- Resolve each policy on the checking module the same way as its standalone fallback.
    local function personalClaimCheck(method)
        return function(item, data, ctx)
            local checks = Custody._stageOnePersonalChecks
            if checks then return checks[method](item, data, ctx) end
        end
    end

    register { name = "tailoring-loan", owner = "SCTailoring",
        marks = { "SC_TailoringLoan" }, check = personalClaimCheck("tailoringLoan") }
    register { name = "workout-loan", owner = "SCNativeWorkout",
        marks = { "LF_WorkoutLoan" }, check = personalClaimCheck("workoutLoan") }
    register { name = "trapper-carry", owner = "SCTrapperWork",
        marks = { "LF_TrapperCarry" }, check = personalClaimCheck("trapperCarry") }
    register { name = "forage-find", owner = "SCForage",
        marks = { "LF_ForageFind" }, check = personalClaimCheck("forageFind") }
    register { name = "trap-supplies", owner = "SCTrapCraftWork",
        marks = { "LF_TrapSupply" }, check = personalClaimCheck("trapSupplies") }
    register { name = "expedition-wood", owner = "SCExpeditionWood",
        marks = { "LF_ExpeditionWood", "LF_ExpeditionWoodTool" }, check = personalClaimCheck("expeditionWood") }
    register { name = "personal-record", owner = "SCPersonalItems",
        marks = { "SC_PersonalOwnerId" }, check = personalClaimCheck("personalRecord") }

    register { name = "cleaning-loans", owner = "SCBaseWork",
        marks = { "LF_CleanToolJobId", "LF_CleanLiquidJobId", "LF_CleanConcentrateJobId", "LF_CleanWaterJobId" },
        check = function(item, data)
            local checks = Custody._stageOneChoreChecks
            if checks then return checks.cleaningLoans(item, data) end
        end,
    }

    Custody.define("work-cargo", {
        { steps = {
            { name = "bandage-wash", reason = "dressing_wash_owned" },
            { name = "force-entry-tool", reason = "force_entry_tool" },
            { name = "sort-batch", reason = "sort_batch_owned" },
            { check = choreReserved },
            "farm-reserved",
        } },
        { read = itemData, missing = false, steps = {
            { name = "chef-supply", reason = "chef_supply_owned" },
            { name = "base-return", reason = "base_return_stock" },
            "log-yard-split", "log-yard-bundle", "floor-sort",
            { name = "field-work", stopOnFalse = true },
            { name = "production-tool", stopOnFalse = true },
            { name = "production-order", stopOnFalse = true },
            { name = "farm-receipt", stopOnFalse = true },
            "work-receipt",
        } },
    })
    Custody.define("work-foreign", {
        { steps = {
            { name = "bandage-wash", reason = "dressing_wash_owned" },
        } },
        -- These owner probes can change the item. Read its general data after them.
        { read = itemData, steps = {
            { name = "expedition-fuel", reason = "expedition_fuel_owned" },
            { check = choreReserved, reason = "chore_item_owned" },
            { name = "farm-reserved", reason = "farm_item_owned" },
        } },
        { read = itemData, missing = true, missingReason = "item_mod_data_unavailable", steps = {
            { name = "chef-supply", reason = "chef_supply_owned" },
            { name = "log-yard-split", reason = "log_yard_split_pending" },
            { name = "log-yard-bundle", reason = "log_yard_work_pending" },
            { name = "trade-recovery", reason = "trade_recovery_owned" },
            { name = "quest-item", reason = "quest_item_owned" },
            { name = "quest-reward", reason = "quest_item_owned" },
            { name = "farm-receipt", variant = "foreign", reason = "farm_item_owned" },
            { name = "floor-sort", variant = "foreign" },
            { name = "field-work", variant = "foreign", reason = "field_item_owned" },
            { name = "refuel-or-upkeep", reason = "refuel_item_owned" },
            { name = "production-tool", variant = "foreign", reason = "production_tool_owned" },
            { name = "production-order", variant = "foreign", reason = "production_item_owned" },
            { name = "work-receipt", variant = "foreign" },
            { reason = "favorite_item", check = function(item)
                local favorite, okay = invoke(item, "isFavorite")
                return okay and favorite == true
            end },
            { reason = "personal_item_owned", check = function(item, _, ctx)
                if SC.PersonalItems and type(SC.PersonalItems.isProtected) == "function"
                    and SC.PersonalItems.isProtected(item, ctx.actor, "work_gather",
                        ctx.exceptWashJobId, ctx.chefFireJobId) then return true end
            end },
        } },
    })
end

function Transport.isCargoProtected(item, actorOrId, operation, exceptWashJobId, chefFireJobId)
    return Custody.check("work-cargo", item, actorOrId, operation, exceptWashJobId, chefFireJobId)
end

function Transport.marker(item)
    return markerOf(item), markerState(item)
end

function Transport.foreignProtected(item, actor, exceptWashJobId, chefFireJobId)
    return Custody.check("work-foreign", item, actor, "work_gather", exceptWashJobId, chefFireJobId)
end

-- Only the exact current dirty input may ignore its own washing reservation.
-- Every other cargo, personal, quest, loan and tool protection still applies.
function Transport.bandageWashInputAllowed(item, actor, claim)
    if type(claim) ~= "table" or type(claim.jobId) ~= "string"
        or type(claim.ownsInput) ~= "function" or type(claim.validate) ~= "function"
        or not SC.BandageWashing or not SC.PersonalItems then return false end
    local okay, valid = pcall(claim.validate)
    if not okay or valid ~= true then return false end
    okay, valid = pcall(claim.ownsInput, item)
    if not okay or valid ~= true or not SC.BandageWashing.ownsInput(actor, item, claim.jobId) then return false end
    if SC.PersonalItems.isProtected(item, actor, "wash_bandage", claim.jobId)
        or Transport.foreignProtected(item, actor, claim.jobId) then return false end
    local fields = itemData(item)
    if not fields then return false end
    for key, value in pairs(fields) do
        if value ~= nil and value ~= false and type(key) == "string"
            and (string.sub(key, 1, 3) == "LF_" or string.sub(key, 1, 3) == "SC_") then
            local lower = string.lower(key)
            if string.find(lower, "loan", 1, true) or string.find(lower, "borrow", 1, true) then return false end
        end
    end
    return true
end

function Transport.hasRoom(container, actor, item)
    return capacity(container, actor, item)
end

-- Strong synchronous boundary shared by new gathering and existing base hauling.
-- Native calls are invocation receipts; exact membership and getContainer agree
-- before a transfer is accepted.
function Transport.transferVerified(source, destination, item, actor)
    if not source or not destination or not item or not actor then
        return false, "invalid_work_transfer"
    end
    if source == destination then return false, "same_container" end
    local sourceOwned = verifiedContainerOwner(source, item)
    if sourceOwned ~= true then
        local destinationOwned = verifiedContainerOwner(destination, item)
        if sourceOwned == false and destinationOwned == true then
            return true, "already_transferred", { idempotent = true, item = item }
        end
        return false, sourceOwned == nil and "source_ownership_unknown"
            or "source_owner_pointer_conflict"
    end
    if U().canRemoveFromContainer then
        local allowed, reason = U().canRemoveFromContainer(source, actor, item)
        if not allowed then return false, reason end
    end
    local room, roomReason = capacity(destination, actor, item)
    if not room then return false, roomReason end
    local moved, reason, details = U().transferItemVerified(source, destination, item)
    local sourceAfter = verifiedContainerOwner(source, item)
    local destinationAfter = verifiedContainerOwner(destination, item)
    if moved == true and sourceAfter == false and destinationAfter == true then
        return true, reason or "transferred", details
    end
    if sourceAfter == false and destinationAfter == true then
        return true, "transferred_postcondition", { item = item, idempotent = true }
    end
    if sourceAfter == true and destinationAfter == false then
        return false, reason or "transfer_rolled_back", details
    end
    return false, (sourceAfter == nil or destinationAfter == nil)
        and "transfer_ownership_unknown" or "transfer_rollback_failed", details
end

local function findMarkedInContainer(container, receiptId, requiredNativeId)
    if not container then return "unavailable" end
    local list, readable = listForContainer(container)
    if not readable then return "unavailable" end
    local count, countReadable = listCount(list)
    local maximum = U().config("workRecoveryInventoryScanLimit") or 4096
    if not countReadable or count > maximum then return "pending" end
    for index = 0, count - 1 do
        local item, available = listEntry(list, index)
        if not available then return "pending" end
        if markerOf(item) == receiptId and (requiredNativeId == nil
            or tostring(itemNativeId(item)) == tostring(requiredNativeId)) then return "found", item end
    end
    return "absent"
end

local function findMarkedInWorld(receipt)
    if type(receipt.source) ~= "table" then return "unavailable" end
    local square = U().gridSquare(receipt.source.x, receipt.source.y, receipt.source.z)
    if not square then return "unavailable" end
    local list, readable = invoke(square, "getWorldObjects")
    if not readable and type(square) == "table" then list, readable = square.worldItems, true end
    if not readable or list == nil then return "unavailable" end
    local count, countReadable = listCount(list)
    if not countReadable or count > 4096 then return "pending" end
    for index = 0, count - 1 do
        local worldItem, available = listEntry(list, index)
        if not available then return "pending" end
        local item, itemReadable = invoke(worldItem, "getItem")
        if not itemReadable and type(worldItem) == "table" then item = worldItem.item end
        if item and markerOf(item) == receipt.id then
            local present = U().worldItemPresent(square, worldItem)
            local link, linkReadable = itemWorldLink(item)
            if present == true and linkReadable and link == worldItem then
                return "found", item, worldItem
            end
            return "conflict", item, worldItem
        end
    end
    return "absent"
end

local function finishDelivery(receipt, item, destination)
    if verifiedContainerOwner(destination, item) ~= true then
        return setFailure(receipt, "destination_owner_pointer_conflict", "recovery")
    end
    receipt.phase, receipt.owner, receipt.detachedProof = "delivered", "destination", false
    receipt.blocker, receipt.updatedAt = nil, now()
    liveItems[receipt.id], liveWorldItems[receipt.id] = item, nil
    local accounted, _, accountingReason = SC.BaseLife.accountGatherDelivery(
        receipt.orderId, receipt.id)
    if accounted ~= true then
        return setFailure(receipt, accountingReason or "delivery_accounting_failed", "recovery")
    end
    local cleared, clearReason = clearMarker(item, receipt.id)
    if cleared then
        receipt.markerCleanupPending = false
        receipt.markerCleanupAttempts, receipt.markerCleanupNextRetryAt = 0, 0
        liveItems[receipt.id], liveWorldItems[receipt.id] = nil, nil
        metrics.markerCleanups = metrics.markerCleanups + 1
    else
        -- Delivery and accounting are already durable. Keep the exact native
        -- item alive until a separate bounded pass can remove its stale marker.
        receipt.markerCleanupPending = true
        receipt.markerCleanupAttempts = 0
        receipt.markerCleanupNextRetryAt = now() + retryDelay(1)
        receipt.blocker = clean(clearReason, 160)
        metrics.markerCleanupFailures = metrics.markerCleanupFailures + 1
    end
    metrics.deliveries = metrics.deliveries + 1
    metrics.lastDeliveryAt = now()
    return true, accountingReason or "delivery_accounted"
end

local function finishYardDelivery(receipt, item, world)
    local yard = SC.LogYard and SC.LogYard.restoreDestination(receipt)
    if not yard or U().worldItemPresent(yard.square, world) ~= true
        or select(1, itemWorldLink(item)) ~= world then
        return setFailure(receipt, "log_yard_drop_unverified", "recovery")
    end
    receipt.phase, receipt.owner, receipt.detachedProof = "delivered", "destination", false
    receipt.blocker, receipt.updatedAt = nil, now()
    liveItems[receipt.id], liveWorldItems[receipt.id] = item, world
    local accounted, _, accountingReason = SC.BaseLife.accountGatherDelivery(
        receipt.orderId, receipt.id)
    if accounted ~= true then
        return setFailure(receipt, accountingReason or "delivery_accounting_failed", "recovery")
    end
    local cleared, clearReason = clearMarker(item, receipt.id)
    if cleared then
        receipt.markerCleanupPending = false
        receipt.markerCleanupAttempts, receipt.markerCleanupNextRetryAt = 0, 0
        liveItems[receipt.id], liveWorldItems[receipt.id] = nil, nil
        metrics.markerCleanups = metrics.markerCleanups + 1
    else
        receipt.markerCleanupPending = true
        receipt.markerCleanupAttempts = 0
        receipt.markerCleanupNextRetryAt = now() + retryDelay(1)
        receipt.blocker = clean(clearReason, 160)
        metrics.markerCleanupFailures = metrics.markerCleanupFailures + 1
    end
    metrics.deliveries = metrics.deliveries + 1
    metrics.lastDeliveryAt = now()
    if cleared and SC.LogYard and SC.LogYard.bundleAt then
        local worker = receiptActor(receipt)
        if worker then SC.LogYard.bundleAt(worker, yard.square) end
    end
    return true, accountingReason or "delivery_accounted"
end

function Transport.reserve(order, job, actor, item, worldItem, square)
    if not order or order.state ~= "running" or not actor or not item or not worldItem then
        return nil, "invalid_gather_reservation"
    end
    if U().itemType(item) ~= order.itemType then return nil, "gather_item_type_changed" end
    local protected, protectionReason = Transport.foreignProtected(item, actor)
    if protected then return nil, protectionReason end
    local destination, destinationContainer, destinationReason =
        Transport.destinationFor(order, nil, actor, item)
    if not destinationContainer then return nil, destinationReason end
    local actorInventory = U().inventory(actor)
    local room, roomReason = capacity(actorInventory, actor, item)
    if not room then return nil, roomReason == "destination_full" and "worker_overloaded" or roomReason end
    local present = U().worldItemPresent(square, worldItem)
    local link, linkReadable = itemWorldLink(item)
    if present ~= true or not linkReadable or link ~= worldItem then
        return nil, present == nil and "world_item_presence_unknown"
            or "world_item_identity_changed"
    end
    local snapshot, snapshotReason = SC.Persistence.captureDetachedItem(item)
    if not snapshot then return nil, snapshotReason or "work_item_capture_failed" end
    local accepted, receipt = SC.BaseLife.allocateWorkReceipt({
        orderId = order.id,
        jobId = job and job.id or nil,
        actorId = U().idOf(actor),
        source = { x = select(1, U().position(square)), y = select(2, U().position(square)),
            z = select(3, U().position(square)) },
        nativeId = itemNativeId(item),
        snapshot = snapshot,
        destinationStorageId = destination.kind ~= "log_yard" and destination.id or nil,
        destinationZoneId = destination.kind == "log_yard" and destination.zoneId or nil,
        destinationPoint = destination.kind == "log_yard"
            and { x = destination.x, y = destination.y, z = destination.z } or nil,
    })
    if accepted ~= true then return nil, receipt end
    local marked, markerReason = mark(item, receipt, "selected")
    if not marked then
        receipt.phase, receipt.owner, receipt.accounted = "cancelled", "world", true
        receipt.blocker, receipt.updatedAt = clean(markerReason, 160), now()
        return nil, markerReason
    end
    liveItems[receipt.id], liveWorldItems[receipt.id] = item, worldItem
    metrics.reservations = metrics.reservations + 1
    metrics.firstReservationAt = metrics.firstReservationAt or now()
    return receipt, "work_item_reserved"
end

local function detachedEvidence(receipt, item, worldItem, sourceSquare, actorInventory,
        destinationContainer)
    local present
    if sourceSquare ~= nil and worldItem ~= nil then
        present = U().worldItemPresent(sourceSquare, worldItem)
    end
    local link, linkReadable = itemWorldLink(item)
    local owner, ownerReadable = itemOwner(item)
    local scanLimit = U().config("workRecoveryInventoryScanLimit") or 4096
    local actorHas = containerMembership(actorInventory, item, scanLimit)
    local destinationHas
    if destinationContainer ~= nil then
        destinationHas = containerMembership(destinationContainer, item, scanLimit)
    end
    return present == false and linkReadable and link == nil and ownerReadable and owner == nil
        and actorHas == false and destinationHas == false
end

local function finishMarkerCleanup(receipt)
    if receipt and receipt.destinationZoneId then
        local state, item = SC.LogYard.findMarked(receipt)
        if state == "unavailable" then return false, "work_ownership_evidence_incomplete", true end
        if state == "absent" then
            receipt.markerCleanupPending = false
            receipt.markerCleanupAttempts, receipt.markerCleanupNextRetryAt = 0, 0
            receipt.blocker, receipt.updatedAt = nil, now()
            touchWorkOwnership()
            return true, "work_marker_already_cleared"
        end
        if state ~= "found" then return false, "work_ownership_evidence_incomplete", true end
        local cleared, reason = clearMarker(item, receipt.id)
        if not cleared then return false, reason or "work_item_marker_clear_failed" end
        receipt.markerCleanupPending = false
        receipt.markerCleanupAttempts, receipt.markerCleanupNextRetryAt = 0, 0
        receipt.blocker, receipt.updatedAt = nil, now()
        liveItems[receipt.id], liveWorldItems[receipt.id] = nil, nil
        metrics.markerCleanups = metrics.markerCleanups + 1
        touchWorkOwnership()
        return true, "work_marker_cleared"
    end
    local storage = storageById(receipt and receipt.destinationStorageId)
    local destination = storage and SC.BaseLife.resolveContainer(storage) or nil
    if not destination then return false, "work_ownership_evidence_incomplete", true end

    local item = liveItems[receipt.id]
    if item ~= nil then
        local owned = verifiedContainerOwner(destination, item)
        if owned == nil then return false, "work_ownership_evidence_incomplete", true end
        if owned ~= true then return false, "delivered_item_ownership_changed" end
        local markerId = markerOf(item)
        if markerId == nil then
            receipt.markerCleanupPending = false
            receipt.markerCleanupAttempts, receipt.markerCleanupNextRetryAt = 0, 0
            receipt.blocker, receipt.updatedAt = nil, now()
            liveItems[receipt.id], liveWorldItems[receipt.id] = nil, nil
            touchWorkOwnership()
            return true, "work_marker_already_cleared"
        end
        if markerId ~= receipt.id then return false, "work_item_marker_identity_changed" end
    else
        local state, found = findMarkedInContainer(destination, receipt.id)
        if state == "pending" or state == "unavailable" then
            return false, "work_ownership_evidence_incomplete", true
        end
        if state == "absent" then
            -- A crash can occur after the marker write but before the receipt
            -- flag write. Absence in the verified destination is idempotent.
            receipt.markerCleanupPending = false
            receipt.markerCleanupAttempts, receipt.markerCleanupNextRetryAt = 0, 0
            receipt.blocker, receipt.updatedAt = nil, now()
            touchWorkOwnership()
            return true, "work_marker_already_cleared"
        end
        item = found
        liveItems[receipt.id] = item
    end

    local cleared, reason = clearMarker(item, receipt.id)
    if not cleared then return false, reason or "work_item_marker_clear_failed" end
    receipt.markerCleanupPending = false
    receipt.markerCleanupAttempts, receipt.markerCleanupNextRetryAt = 0, 0
    receipt.blocker, receipt.updatedAt = nil, now()
    liveItems[receipt.id], liveWorldItems[receipt.id] = nil, nil
    metrics.markerCleanups = metrics.markerCleanups + 1
    touchWorkOwnership()
    return true, "work_marker_cleared"
end

function Transport.collect(receipt, actor, item, worldItem)
    if not receipt or receipt.phase ~= "selected" or markerOf(item) ~= receipt.id then
        return false, "work_receipt_not_collectable"
    end
    local actorInventory = U().inventory(actor)
    local sourceSquare = U().gridSquare(receipt.source.x, receipt.source.y, receipt.source.z)
    local present = U().worldItemPresent(sourceSquare, worldItem)
    local linkedWorld, linkReadable = itemWorldLink(item)
    local wrappedItem, wrapperReadable = invoke(worldItem, "getItem")
    if not wrapperReadable and type(worldItem) == "table" then
        wrappedItem, wrapperReadable = worldItem.item, true
    end
    if present == nil or not linkReadable or not wrapperReadable then
        return setFailure(receipt, "work_ownership_evidence_incomplete", "selected")
    end
    if present ~= true or linkedWorld ~= worldItem or wrappedItem ~= item then
        -- Type, square and markers are deliberately insufficient: a replacement
        -- object must never satisfy the reservation for a vanished native item.
        return quarantine(receipt, "reserved_world_item_identity_changed", "unknown")
    end
    local order = SC.BaseLife.workOrder(receipt.orderId)
    local destination, target, destinationReason =
        Transport.destinationFor(order, receipt, actor, item)
    local destinationContainer = destination and destination.kind ~= "log_yard"
        and target or nil
    local room, roomReason = capacity(actorInventory, actor, item)
    if not room then return setFailure(receipt,
        roomReason == "destination_full" and "worker_overloaded" or roomReason, "selected") end
    if not destination then return setFailure(receipt, destinationReason, "selected") end
    local taken, reason, details = U().takeWorldItemVerified(worldItem, actorInventory, item)
    if verifiedContainerOwner(actorInventory, item) == true
        and select(1, itemWorldLink(item)) == nil
        and U().worldItemPresent(sourceSquare, worldItem) == false then
        receipt.phase, receipt.owner, receipt.detachedProof = "carried", "actor", false
        receipt.blocker, receipt.updatedAt = nil, now()
        local marked, markerReason = mark(item, receipt, "carried")
        if not marked then return quarantine(receipt, markerReason, "actor") end
        liveItems[receipt.id], liveWorldItems[receipt.id] = item, nil
        metrics.collections = metrics.collections + 1
        return true, taken and "work_item_collected" or "work_item_collected_postcondition"
    end
    if U().worldItemPresent(sourceSquare, worldItem) == true then
        receipt.phase, receipt.owner, receipt.detachedProof = "selected", "world", false
        receipt.blocker, receipt.updatedAt = clean(reason, 160), now()
        return false, reason or "world_pickup_rejected"
    end
    if detachedEvidence(receipt, item, worldItem, sourceSquare, actorInventory,
        destinationContainer) then
        receipt.phase, receipt.owner, receipt.detachedProof = "recovery", "detached", true
        receipt.blocker, receipt.updatedAt = clean(reason or "pickup_detached", 160), now()
        liveItems[receipt.id], liveWorldItems[receipt.id] = item, worldItem
        touchWorkOwnership()
        return false, receipt.blocker
    end
    return quarantine(receipt, reason or (details and details.owner)
        or "pickup_ownership_ambiguous", "unknown")
end

function Transport.deposit(receipt, actor, item)
    if not receipt or (receipt.phase ~= "carried" and receipt.phase ~= "depositing") then
        return false, "work_receipt_not_carried"
    end
    local source = U().inventory(actor)
    if verifiedContainerOwner(source, item) ~= true or markerOf(item) ~= receipt.id then
        return setFailure(receipt, "carried_item_ownership_changed", "recovery")
    end
    local order = SC.BaseLife.workOrder(receipt.orderId)
    local storage, destination, destinationReason =
        Transport.destinationFor(order, receipt, actor, item)
    if not destination then return setFailure(receipt, destinationReason, "carried") end
    if storage.kind == "log_yard" then
        local dropped, worldOrReason = SC.LogYard.deposit(actor, item, storage)
        if dropped == true then return finishYardDelivery(receipt, item, worldOrReason) end
        return setFailure(receipt, worldOrReason or "log_yard_drop_failed", "carried")
    end
    local wasDepositing = receipt.phase == "depositing"
    receipt.phase, receipt.updatedAt = "depositing", now()
    if not wasDepositing then touchWorkOwnership() end
    local marked, markerReason = mark(item, receipt, "depositing")
    if not marked then
        receipt.phase, receipt.owner = "carried", "actor"
        return quarantine(receipt, markerReason, "actor")
    end
    local moved, reason = Transport.transferVerified(source, destination, item, actor)
    if moved == true and verifiedContainerOwner(destination, item) == true then
        return finishDelivery(receipt, item, destination)
    end
    if verifiedContainerOwner(source, item) == true then
        receipt.phase, receipt.owner, receipt.detachedProof = "carried", "actor", false
        receipt.blocker, receipt.updatedAt = clean(reason, 160), now()
        local remarked, remarkReason = mark(item, receipt, "carried")
        if not remarked then return quarantine(receipt, remarkReason, "actor") end
        return false, reason
    end
    local owner, ownerReadable = itemOwner(item)
    if ownerReadable and owner == nil
        and containerMembership(source, item,
            U().config("workRecoveryInventoryScanLimit") or 4096) == false
        and containerMembership(destination, item,
            U().config("workRecoveryInventoryScanLimit") or 4096) == false then
        receipt.phase, receipt.owner, receipt.detachedProof = "recovery", "detached", true
        receipt.blocker, receipt.updatedAt = clean(reason or "deposit_detached", 160), now()
        touchWorkOwnership()
        return false, receipt.blocker
    end
    return quarantine(receipt, reason or "deposit_ownership_ambiguous", "unknown")
end

function Transport.receiptForActor(orderId, actorId)
    local fallback
    for _, receipt in ipairs(SC.BaseLife and SC.BaseLife.workReceipts
        and SC.BaseLife.workReceipts(orderId, false) or {}) do
        if receipt.actorId == actorId then
            if receipt.phase == "carried" or receipt.phase == "depositing"
                or receipt.phase == "recovery" then return receipt end
            fallback = fallback or receipt
        end
    end
    return fallback
end

function Transport.abandonSelected(receipt, reason)
    if not receipt or receipt.phase ~= "selected" then return false, "work_receipt_not_selected" end
    local item, worldItem = liveItems[receipt.id], liveWorldItems[receipt.id]
    local square = receipt.source and U().gridSquare(
        receipt.source.x, receipt.source.y, receipt.source.z) or nil
    if not item or not worldItem or U().worldItemPresent(square, worldItem) ~= true then
        return false, "selected_work_item_ownership_unknown"
    end
    local cleared, clearReason = clearMarker(item, receipt.id)
    if not cleared then return false, clearReason end
    receipt.phase, receipt.owner, receipt.accounted = "cancelled", "world", true
    receipt.blocker, receipt.updatedAt = clean(reason, 160), now()
    liveItems[receipt.id], liveWorldItems[receipt.id] = nil, nil
    touchWorkOwnership()
    return true, "work_selection_released"
end

local function reconstruct(receipt, actor)
    if receipt.detachedProof ~= true or receipt.owner ~= "detached"
        or type(receipt.snapshot) ~= "table" then
        return quarantine(receipt, "detached_reconstruction_unproven", "unknown")
    end
    if not actor then return setFailure(receipt, "work_actor_unavailable", "recovery") end
    local pending
    if U().findPendingWorldRecovery then
        pending = U().findPendingWorldRecovery(function(candidate)
            return candidate ~= nil and markerOf(candidate) == receipt.id
                and (receipt.nativeId == nil or itemNativeId(candidate) == receipt.nativeId)
        end)
    end
    if pending and pending.item and pending.worldItem then
        local recovered, recoveryReason = U().takeWorldItemVerified(
            pending.worldItem, U().inventory(actor), pending.item)
        if recovered == true
            and verifiedContainerOwner(U().inventory(actor), pending.item) == true then
            receipt.phase, receipt.owner, receipt.detachedProof = "carried", "actor", false
            receipt.nativeId = itemNativeId(pending.item)
            receipt.blocker, receipt.updatedAt = nil, now()
            local marked, markerReason = mark(pending.item, receipt, "carried")
            if not marked then return quarantine(receipt, markerReason, "actor") end
            liveItems[receipt.id], liveWorldItems[receipt.id] = pending.item, nil
            return true, "work_exact_item_recovered"
        end
        liveItems[receipt.id], liveWorldItems[receipt.id] = pending.item, pending.worldItem
        return setFailure(receipt, recoveryReason or "work_exact_item_recovery_pending", "recovery")
    end
    local item, reason, partial, partialNativeId, cleaned = SC.Persistence.restoreDetachedItem(
        actor, receipt.snapshot, receipt.id, Transport.MARKERS)
    if item then
        if verifiedContainerOwner(U().inventory(actor), item) ~= true
            or markerOf(item) ~= receipt.id or markerState(item) ~= "verified" then
            return quarantine(receipt, "reconstructed_work_item_unverified", "unknown")
        end
        receipt.phase, receipt.owner, receipt.detachedProof = "carried", "actor", false
        receipt.nativeId = itemNativeId(item)
        receipt.blocker, receipt.updatedAt = nil, now()
        local marked, markerReason = mark(item, receipt, "carried")
        if not marked then return quarantine(receipt, markerReason, "actor") end
        liveItems[receipt.id], liveWorldItems[receipt.id] = item, nil
        metrics.reconstructions = metrics.reconstructions + 1
        return true, "work_item_reconstructed"
    end
    if cleaned == false or partial ~= nil then
        receipt.nativeId = partialNativeId or receipt.nativeId
        return quarantine(receipt, reason or "work_reconstruction_cleanup_unverified", "unknown")
    end
    return setFailure(receipt, reason or "work_reconstruction_failed", "recovery")
end

function Transport.reconcile(receipt, actor)
    if not receipt or terminal(receipt) then return true, "work_receipt_terminal" end
    if receipt.phase == "quarantined" then return false, receipt.blocker or "work_quarantined" end
    actor = actor or receiptActor(receipt)
    local actorInventory = actor and U().inventory(actor) or nil
    local storage = storageById(receipt.destinationStorageId)
    local destination = storage and SC.BaseLife.resolveContainer(storage) or nil
    local destinationState, destinationItem, destinationWorld
    if receipt.destinationZoneId and SC.LogYard then
        destinationState, destinationItem, destinationWorld = SC.LogYard.findMarked(receipt)
    else
        destinationState, destinationItem = findMarkedInContainer(destination, receipt.id)
    end
    local actorState, actorItem = findMarkedInContainer(actorInventory, receipt.id)
    local worldState, worldItem, worldWrapper = findMarkedInWorld(receipt)
    local found = (destinationState == "found" and 1 or 0)
        + (actorState == "found" and 1 or 0) + (worldState == "found" and 1 or 0)
    if found > 1 then return quarantine(receipt, "work_item_has_multiple_owners", "unknown") end
    if destinationState == "pending" or actorState == "pending" or worldState == "pending"
        or destinationState == "unavailable" or actorState == "unavailable"
        or worldState == "unavailable" then
        return setFailure(receipt, "work_ownership_evidence_incomplete", receipt.phase)
    end
    if destinationState == "found" then
        if receipt.destinationZoneId then
            return finishYardDelivery(receipt, destinationItem, destinationWorld)
        end
        if verifiedContainerOwner(destination, destinationItem) ~= true then
            return quarantine(receipt, "destination_owner_pointer_conflict", "unknown")
        end
        return finishDelivery(receipt, destinationItem, destination)
    end
    if actorState == "found" then
        if verifiedContainerOwner(actorInventory, actorItem) ~= true then
            return quarantine(receipt, "actor_owner_pointer_conflict", "unknown")
        end
        receipt.phase, receipt.owner, receipt.detachedProof = "carried", "actor", false
        receipt.blocker, receipt.updatedAt = nil, now()
        local marked, markerReason = mark(actorItem, receipt, "carried")
        if not marked then return quarantine(receipt, markerReason, "actor") end
        liveItems[receipt.id], liveWorldItems[receipt.id] = actorItem, nil
        return true, "work_item_carried"
    end
    if worldState == "found" then
        local ownershipChanged = receipt.phase ~= "selected" or receipt.owner ~= "world"
            or receipt.detachedProof == true
        receipt.phase, receipt.owner, receipt.detachedProof = "selected", "world", false
        receipt.blocker, receipt.updatedAt = nil, now()
        liveItems[receipt.id], liveWorldItems[receipt.id] = worldItem, worldWrapper
        if ownershipChanged then touchWorkOwnership() end
        local order = SC.BaseLife and SC.BaseLife.workOrder
            and SC.BaseLife.workOrder(receipt.orderId) or nil
        if order and order.state ~= "running" then
            return Transport.abandonSelected(receipt, "gather_" .. tostring(order.state))
        end
        return true, "work_item_at_source"
    end
    if worldState == "conflict" then
        return quarantine(receipt, "world_item_pointer_conflict", "unknown")
    end
    if receipt.phase == "recovery" and receipt.detachedProof == true then
        return reconstruct(receipt, actor)
    end
    return quarantine(receipt, "work_item_absence_unproven", "unknown")
end

local function settleQuarantinedDelivery(receipt, retiring)
    -- Old camp-local tokens could already have been reused before this update.
    -- Require the original native identity to credit a legacy worker on loss.
    local legacy = (retiring or receipt.owner == "retired") and receipt.id:match("^work%-receipt:%d+$")
    if legacy and receipt.nativeId == nil then return false, "work_receipt_item_unknown" end
    local requiredNativeId = legacy and receipt.nativeId or nil
    if receipt and receipt.destinationZoneId and SC.LogYard then
        local state, item, world = SC.LogYard.findMarked(receipt, requiredNativeId)
        if state ~= "found" then return false, state == "unavailable" and
            "work_ownership_evidence_incomplete" or "quarantined_destination_not_verified" end
        return finishYardDelivery(receipt, item, world)
    end
    local storage = storageById(receipt and receipt.destinationStorageId)
    local destination = storage and SC.BaseLife.resolveContainer(storage) or nil
    local state, item = findMarkedInContainer(destination, receipt and receipt.id, requiredNativeId)
    if state ~= "found" then return false, state == "pending" and
        "work_ownership_evidence_incomplete" or "quarantined_destination_not_verified" end
    if verifiedContainerOwner(destination, item) ~= true then
        return false, "destination_owner_pointer_conflict"
    end
    return finishDelivery(receipt, item, destination)
end

function Transport.recoverPending(maximum)
    maximum = math.max(1, math.floor(tonumber(maximum)
        or U().config("workRecoveryPerPulse") or 2))
    local allReceipts = SC.BaseLife and SC.BaseLife.workReceipts
        and SC.BaseLife.workReceipts(nil, true) or {}
    local cleanupAttempted = 0
    for _, receipt in ipairs(allReceipts) do
        if cleanupAttempted >= maximum then break end
        local maximumAttempts = U().config("workRecoveryMaxAttempts") or 8
        if receipt.markerCleanupPending == true
            and (receipt.markerCleanupAttempts or 0) < maximumAttempts
            and now() >= (receipt.markerCleanupNextRetryAt or 0) then
            cleanupAttempted = cleanupAttempted + 1
            local okay, reason, incomplete = finishMarkerCleanup(receipt)
            if not okay then
                if incomplete == true then
                    receipt.markerCleanupNextRetryAt = now()
                        + (U().config("workRecoveryRetryMaximumMs") or 5000)
                else
                    receipt.markerCleanupAttempts = (receipt.markerCleanupAttempts or 0) + 1
                    receipt.markerCleanupNextRetryAt = now()
                        + retryDelay(receipt.markerCleanupAttempts)
                    receipt.blocker, receipt.updatedAt = clean(reason, 160), now()
                    metrics.markerCleanupFailures = metrics.markerCleanupFailures + 1
                    if receipt.markerCleanupAttempts >= maximumAttempts then
                        receipt.markerCleanupNextRetryAt = 0
                        receipt.blocker = "work_marker_cleanup_exhausted"
                    end
                end
            end
        end
    end

    local receipts = SC.BaseLife and SC.BaseLife.workReceipts
        and SC.BaseLife.workReceipts(nil, false) or {}
    if #receipts == 0 then
        return true, cleanupAttempted > 0 and cleanupAttempted or "no_work_recovery"
    end
    local start = math.min(#receipts, math.max(1, SC.BaseLife.workRecoveryCursor()))
    local visited, attempted = 0, 0
    while visited < #receipts and attempted < maximum do
        local index = ((start + visited - 1) % #receipts) + 1
        local receipt = receipts[index]
        visited = visited + 1
        if receipt and receipt.phase ~= "quarantined" and not terminal(receipt)
            and now() >= (receipt.nextRetryAt or 0) then
            attempted = attempted + 1
            metrics.recoveryAttempts = metrics.recoveryAttempts + 1
            local ok, reason = Transport.reconcile(receipt)
            if not ok then
                if reason == "work_ownership_evidence_incomplete" then
                    -- Unloaded actor/source/destination state is not a failed
                    -- recovery attempt. Poll sparsely until the relevant chunk
                    -- returns instead of converting unknown into quarantine.
                    receipt.nextRetryAt = now()
                        + (U().config("workRecoveryRetryMaximumMs") or 5000)
                else
                    receipt.attempts = (receipt.attempts or 0) + 1
                    receipt.nextRetryAt = now() + retryDelay(receipt.attempts)
                    if receipt.attempts >= (U().config("workRecoveryMaxAttempts") or 8) then
                        quarantine(receipt, reason or "work_recovery_exhausted", receipt.owner,
                            receipt.detachedProof == true)
                    end
                end
            else
                receipt.attempts, receipt.nextRetryAt = 0, 0
            end
        end
    end
    SC.BaseLife.workRecoveryCursor(((start + visited - 1) % #receipts) + 1)
    return true, attempted + cleanupAttempted
end

function Transport.retryOrder(orderId)
    local restored, blocked = 0, false
    for _, receipt in ipairs(SC.BaseLife.workReceipts(orderId, true)) do
        if receipt.markerCleanupPending == true then
            receipt.markerCleanupAttempts, receipt.markerCleanupNextRetryAt = 0, 0
            receipt.blocker, receipt.updatedAt = nil, now()
            restored = restored + 1
        elseif receipt.phase == "quarantined" then
            local settled = settleQuarantinedDelivery(receipt)
            if settled == true then
                restored = restored + 1
            elseif receipt.owner == "detached" and receipt.detachedProof == true
                and type(receipt.snapshot) == "table" then
                receipt.phase, receipt.attempts, receipt.nextRetryAt = "recovery", 0, 0
                receipt.blocker, receipt.updatedAt = nil, now()
                restored = restored + 1
            else
                blocked = true
            end
        end
    end
    if blocked then return false, "work_cargo_manual_release_required" end
    return true, restored > 0 and "work_recovery_retried" or "no_work_recovery_blocker"
end

function Transport.retryCleanup(orderId)
    local restored = 0
    for _, receipt in ipairs(SC.BaseLife.workReceipts(orderId, true)) do
        if receipt.markerCleanupPending == true then
            receipt.markerCleanupAttempts, receipt.markerCleanupNextRetryAt = 0, 0
            receipt.blocker, receipt.updatedAt = nil, now()
            restored = restored + 1
        end
    end
    if restored == 0 then return false, "no_work_marker_cleanup_pending" end
    return true, "work_marker_cleanup_retried"
end

function Transport.pauseOrder(orderId, reason)
    for _, receipt in ipairs(SC.BaseLife.workReceipts(orderId, false)) do
        if receipt.phase == "selected" then
            if not liveItems[receipt.id] or not liveWorldItems[receipt.id] then
                Transport.reconcile(receipt)
            end
            if receipt.phase == "selected" then
                local released, releaseReason = Transport.abandonSelected(receipt, reason)
                if not released then
                    receipt.blocker, receipt.updatedAt = clean(
                        releaseReason or "selected_release_pending", 160), now()
                end
            end
        end
    end
    return true
end

function Transport.cancelOrder(orderId, reason)
    Transport.pauseOrder(orderId, reason)
    for _, receipt in ipairs(SC.BaseLife.workReceipts(orderId, false)) do
        if receipt.phase == "selected" then
            receipt.blocker = receipt.blocker or "cancelled_release_pending"
        elseif receipt.phase == "carried" or receipt.phase == "depositing"
            or receipt.phase == "recovery" then
            receipt.blocker = "cancelled_with_carried_cargo"
        end
        receipt.updatedAt = now()
    end
    return true
end

function Transport.releaseCarriedCargo(orderId, actorId)
    local released = 0
    for _, receipt in ipairs(SC.BaseLife.workReceipts(orderId, true)) do
        if actorId == nil or receipt.actorId == actorId then
            local actor = receiptActor(receipt)
            local state, item = findMarkedInContainer(actor and U().inventory(actor), receipt.id)
            if state == "found" and verifiedContainerOwner(U().inventory(actor), item) == true then
                local cleared = clearMarker(item, receipt.id)
                if cleared then
                    receipt.phase, receipt.owner, receipt.accounted = "released", "released", true
                    receipt.detachedProof, receipt.blocker, receipt.updatedAt = false, nil, now()
                    liveItems[receipt.id], liveWorldItems[receipt.id] = nil, nil
                    touchWorkOwnership()
                    released = released + 1
                end
            end
        end
    end
    return released > 0, released > 0 and "work_cargo_released" or "no_verified_carried_cargo",
        released
end

function Transport.yieldActor(actorId, reason)
    local affectedOrders = {}
    local actor = U().resolveActor(actorId)
    if actor and SC.BaseWork and type(SC.BaseWork.cancel) == "function" then
        SC.Call.checked("work-transport", "yield-base-work",
            SC.BaseWork.cancel, actor, reason or "left_base_duty")
    elseif actor and SC.GatherWork and type(SC.GatherWork.cancelActor) == "function" then
        SC.Call.checked("work-transport", "yield-gather-work",
            SC.GatherWork.cancelActor, actor, reason or "left_base_duty")
    end
    for _, order in ipairs(SC.BaseLife.workOrders(false)) do
        for _, workerId in ipairs(type(order.workers) == "table" and order.workers or {}) do
            if workerId == actorId then affectedOrders[order.id] = true break end
        end
    end
    for _, receipt in ipairs(SC.BaseLife.workReceipts(nil, false)) do
        if receipt.actorId == actorId and not terminal(receipt) then
            affectedOrders[receipt.orderId] = true
            if receipt.phase == "selected" then
                if not liveItems[receipt.id] or not liveWorldItems[receipt.id] then
                    Transport.reconcile(receipt, receiptActor(receipt))
                end
                if receipt.phase == "selected" then
                    local released, releaseReason = Transport.abandonSelected(receipt, reason)
                    if not released then
                        receipt.blocker, receipt.updatedAt = clean(
                            releaseReason or "selected_release_pending", 160), now()
                    end
                end
            end
        end
    end
    for orderId in pairs(affectedOrders) do
        -- Carried cargo is already in the worker's personal inventory. Release
        -- its marker in place instead of stopping unrelated workers.
        Transport.releaseCarriedCargo(orderId, actorId)
        if SC.BaseLife and type(SC.BaseLife.removeGatherWorkerJobs) == "function" then
            SC.BaseLife.removeGatherWorkerJobs(orderId, actorId, "gather_worker_removed")
        end
        local order = SC.BaseLife.workOrder(orderId)
        if order and type(order.workers) == "table" then
            local ownershipChanged = false
            for index = #order.workers, 1, -1 do
                if order.workers[index] == actorId then
                    table.remove(order.workers, index)
                    ownershipChanged = true
                end
            end
            if order.state == "running" and #order.workers == 0 then
                order.state, order.blocker = "paused", clean(reason, 160)
                ownershipChanged = true
            elseif order.state == "running" then
                order.blocker = nil
            end
            order.updatedAt = now()
            if ownershipChanged then touchWorkOwnership() end
        end
    end
    return true
end

-- Restored orders may predate retirement of their worker. An unobserved
-- physical item is never reconstructed or credited as a delivery.
function Transport.forgetGoneWorker(orderId, actorId, inactiveBase)
    for _, receipt in ipairs(SC.BaseLife.workReceipts(orderId, false, inactiveBase)) do
        if receipt.actorId == actorId then
            if not inactiveBase and receipt.phase == "selected" and Transport.abandonSelected(receipt, "worker_retired") then
                -- The exact original world item was released in place.
            elseif inactiveBase or not settleQuarantinedDelivery(receipt, true) then
                receipt.phase, receipt.owner, receipt.accounted = "cancelled", "retired", true
                receipt.detachedProof, receipt.blocker, receipt.updatedAt = false, "worker_retired", now()
                if not inactiveBase then liveItems[receipt.id], liveWorldItems[receipt.id] = nil, nil end
                touchWorkOwnership()
            end
        end
    end
end

function Transport.prepareActorRetirement(actor)
    local actorId = U().idOf(actor)
    for _, receipt in ipairs(SC.BaseLife.workReceipts(nil, false)) do
        if receipt.actorId == actorId then
            if receipt.phase == "selected" then
                if not liveItems[receipt.id] or not liveWorldItems[receipt.id] then
                    Transport.reconcile(receipt, actor)
                end
                local released = Transport.abandonSelected(receipt, "worker_retired")
                if not released then
                    quarantine(receipt, "worker_retired_selection_unresolved", "retired")
                end
            else
                local state, item = findMarkedInContainer(U().inventory(actor), receipt.id)
                if state == "found" and verifiedContainerOwner(U().inventory(actor), item) == true then
                    quarantine(receipt, "worker_retired_with_native_cargo", "retired")
                else
                    quarantine(receipt, "worker_retired_ownership_unresolved", "retired")
                end
            end
            liveItems[receipt.id], liveWorldItems[receipt.id] = nil, nil
        end
    end
    return true
end

function Transport.runtimeItem(receiptId)
    return liveItems[receiptId], liveWorldItems[receiptId]
end

function Transport.diagnostics()
    local result = {}
    for key, value in pairs(metrics) do result[key] = value end
    local current = now()
    local oldestCreatedAt = nil
    local pending, pendingMarkerCleanup = 0, 0
    local receipts = SC.BaseLife and SC.BaseLife.workReceipts
        and SC.BaseLife.workReceipts(nil, true) or {}
    for _, receipt in ipairs(receipts) do
        if receipt and not terminal(receipt) then
            pending = pending + 1
            local createdAt = tonumber(receipt.createdAt)
            if createdAt and (not oldestCreatedAt or createdAt < oldestCreatedAt) then
                oldestCreatedAt = createdAt
            end
        end
        if receipt and receipt.markerCleanupPending == true then
            pendingMarkerCleanup = pendingMarkerCleanup + 1
        end
    end
    result.pendingReceipts = pending
    result.pendingMarkerCleanups = pendingMarkerCleanup
    result.oldestWaitingMs = oldestCreatedAt and math.max(0, current - oldestCreatedAt) or 0
    local startAt = tonumber(metrics.firstReservationAt)
    local elapsedMs = startAt and math.max(1, current - startAt) or 0
    result.deliveriesPerMinute = elapsedMs > 0
        and ((metrics.deliveries or 0) * 60000 / elapsedMs) or 0
    return result
end

function Transport.reset(actor)
    if actor then
        local id = U().idOf(actor)
        for _, receipt in ipairs(SC.BaseLife and SC.BaseLife.workReceipts
            and SC.BaseLife.workReceipts(nil, true) or {}) do
            if receipt.actorId == id and receipt.markerCleanupPending ~= true then
                liveItems[receipt.id], liveWorldItems[receipt.id] = nil, nil
            end
        end
    else
        liveItems, liveWorldItems = {}, {}
        metrics = {
            reservations = 0, collections = 0, deliveries = 0,
            recoveryAttempts = 0, reconstructions = 0, quarantines = 0,
            markerCleanups = 0, markerCleanupFailures = 0,
            firstReservationAt = nil, lastDeliveryAt = nil,
        }
    end
end

-- Shelf sorting groups the same compatible items as vanilla's transfer queue
-- (at most twenty), but retains an exact native identity for every member.
-- The saved job target is the receipt; there is no new service or save schema.
local Batch={} SC.SortBatch=Batch
local BATCH_MARKER="LF_SortBatchJob"
local blockedBatchScans = setmetatable({}, { __mode = "k" })

function Batch.waitingForOwner(job)
    return type(job) == "table" and job.type == "sort" and job.state == "blocked"
        and job.blocker == "haul_cargo_owner_unknown" and type(job.target) == "table"
        and type(job.target.stockBatch) == "table"
end

function Batch.releaseGone(job)
    local saved=job and job.target and job.target.stockBatch
    if not saved or not SC.BaseWork or type(SC.BaseWork.workerUnregistered)~="function"
        or not SC.BaseWork.workerUnregistered(saved.owner) then return false end
    -- The native inventory/corpse keeps its contents. Release only the work
    -- affinity; a dormant or unloaded worker must keep its recovery receipt.
    job.target.stockBatch=nil
    if job.assignedId==saved.owner then job.assignedId=nil end
    touchWorkOwnership()
    return true
end
function Batch.protected(item,actor)
    local fields=item and itemData(item)
    local job=fields and fields[BATCH_MARKER] and SC.BaseLife and SC.BaseLife.job(fields[BATCH_MARKER])
    if job and Batch.releaseGone(job) then return false end
    local saved=job and type(job.target)=="table" and job.target.stockBatch
    if actor and saved and saved.owner~=U().idOf(actor) then return false end
    for _,id in ipairs(saved and type(saved.ids)=="table" and saved.ids or {}) do
        if id==tonumber(itemNativeId(item)) then return true end
    end
    return false
end
local function batchRemove(cargo,item)
    local id=tonumber(itemNativeId(item))
    for i=#cargo.batch.ids,1,-1 do if cargo.batch.ids[i]==id then table.remove(cargo.batch.ids,i) end end
    for i=#cargo.items,1,-1 do if cargo.items[i]==item then table.remove(cargo.items,i) end end
    local fields=itemData(item)
    if fields and fields[BATCH_MARKER]==cargo.jobId then fields[BATCH_MARKER]=nil end
    cargo.item=cargo.items[1]
    touchWorkOwnership()
end
local function batchClear(job,cargo)
    if job and job.target and job.target.stockBatch==cargo.batch then
        job.target.stockBatch=nil
        if cargo.batch.assigned and job.assignedId==cargo.batch.owner then job.assignedId=nil end
        touchWorkOwnership()
    end
end
local function batchLoad(actor)
    local utility = U()
    if not utility.inventoryLoad or not utility.carryCapacity then return 0, 0 end
    local weight, physical = utility.inventoryLoad(actor)
    return weight, math.min(physical, utility.carryCapacity(actor, physical))
end
local function batchFits(item, weight, capacity)
    return capacity > 0 and weight + U().itemWeight(item) <= math.max(0, capacity - 1)
end
local function batchLimit(actor, item)
    local weight, capacity = batchLoad(actor)
    return batchFits(item, weight, capacity)
end
local function batchCompatible(first,item)
    -- InventoryItem.CanStack() is a constant-false stub in 42.21.0. Compare
    -- live identities/properties instead; grouping never combines their data.
    local condition,known=U().call(first,"getCondition")
    local other,otherKnown=U().call(item,"getCondition")
    local name,named=U().call(first,"getDisplayName")
    local otherName,otherNamed=U().call(item,"getDisplayName")
    return known and otherKnown and condition==other and named and otherNamed and name==otherName
        and not select(1,U().call(item,"getInventory"))
        and not select(1,U().call(item,"getItemContainer"))
end
local function batchCandidates(actor,job,source,container,destination,first)
    local result={first}
    local seen={[tonumber(itemNativeId(first))]=true}
    if type(destination.id)~="string" then return result end
    local weight, capacity = batchLoad(actor)
    if capacity <= 0 then return result end
    weight = weight + U().itemWeight(first)
    local available=SC.BaseLife.availableCountExact or SC.BaseLife.availableCount
    local maximum=available and math.min(20,math.max(1,math.floor(tonumber(available(source,U().itemType(first))) or 0))) or 1
    local items=SC.BaseWork.sortSourceItems(container)
    U().each(items,80,function(item)
        if #result>=maximum then return false end
        if item~=first and U().itemType(item)==U().itemType(first)
            and batchCompatible(first,item)
            and not Batch.protected(item) and not SC.BaseWork.choreReserved(item)
            and not (SC.PersonalItems and SC.PersonalItems.isProtected(item,actor,"base_haul"))
            and not Transport.foreignProtected(item,actor)
            and tonumber(itemNativeId(item))~=nil and not seen[tonumber(itemNativeId(item))]
            and itemData(item) and batchFits(item, weight, capacity) then
            for _,row in ipairs(SC.BaseWork.sortDestinations(job,actor,item,source)) do
                if row.destination==destination then
                    result[#result+1]=item;weight=weight+U().itemWeight(item)
                    seen[tonumber(itemNativeId(item))]=true;break
                end
            end
        end
    end)
    return result
end
function Batch.compatible(first,item)
    return U().itemType and U().itemType(first)==U().itemType(item) and batchCompatible(first,item)
end
function Batch.roomForExtra(actor,item) return batchLimit(actor,item) end

-- Only used after reload: retain a bounded cursor rather than repeatedly
-- searching the first few objects in a large inventory. Never fabricate cargo.
local function batchRestore(actor,state,job,saved,forRelease)
    if type(saved.ids)~="table" or #saved.ids>20 or type(saved.sourceId)~="string"
        or (saved.phase~="take" and saved.phase~="deposit") then return nil,"haul_cargo_receipt_invalid" end
    local identities={}
    for _,id in ipairs(saved.ids) do
        if type(id)~="number" or id~=id or math.abs(id)==math.huge
            or id~=math.floor(id) or identities[id] then return nil,"haul_cargo_receipt_invalid" end
        identities[id]=true
    end
    if saved.owner~=U().idOf(actor) then return nil,"haul_cargo_other_worker" end
    local source=SC.BaseLife.storage(saved.sourceId)
    if not source and not forRelease then return nil,"haul_source_marker_missing" end
    local scanKey=forRelease and "releaseBatchScan" or "batchScan"
    local scan=state[scanKey]
    if not scan then
        if not U().inventory(actor) then return nil,"haul_cargo_owner_unknown" end
        local destination=SC.BaseLife.storage(saved.destinationId)
        scan={containers={U().inventory(actor)},at=1,index=0,found={},seen={}}
        local function include(container)
            if container and not scan.seen[container] then
                scan.seen[container]=true;scan.containers[#scan.containers+1]=container
            end
        end
        scan.seen[scan.containers[1]]=true
        if not forRelease then
            include(SC.BaseLife.resolveContainer(source))
            if destination then include(SC.BaseLife.resolveContainer(destination)) end
        end
        state[scanKey]=scan
    end
    local wanted={} for _,id in ipairs(saved.ids) do wanted[id]=true end
    local budget=256
    while budget>0 and scan.at<=#scan.containers do
        local container=scan.containers[scan.at]
        local items=select(1,U().call(container,"getItems"))
        local size=U().listSize(items)
        while budget>0 and scan.index<size do
            local item=U().listGet(items,scan.index);scan.index=scan.index+1;budget=budget-1
            local id=item and tonumber(itemNativeId(item))
            if wanted[id] then
                local fields = itemData(item)
                if fields and fields[BATCH_MARKER] == job.id then scan.found[id] = item end
            end
            if #scan.containers<7 then
                local bag=select(1,U().call(item,"getInventory")) or select(1,U().call(item,"getItemContainer"))
                if bag and not scan.seen[bag] then scan.seen[bag]=true;scan.containers[#scan.containers+1]=bag end
            end
        end
        if scan.index>=size then scan.at=scan.at+1;scan.index=0 end
    end
    local all=true for _,id in ipairs(saved.ids) do if not scan.found[id] then all=false end end
    if not all and scan.at<=#scan.containers then return nil,"haul_cargo_search_pending" end
    if not all and not forRelease then state[scanKey]=nil;return nil,"haul_cargo_owner_unknown" end
    local cargo={batch=saved,items={},source=source,sourceId=saved.sourceId,jobId=job.id}
    for _,id in ipairs(saved.ids) do
        if scan.found[id] then cargo.items[#cargo.items+1]=scan.found[id] end
    end
    cargo.item=cargo.items[1];state[scanKey]=nil
    return cargo
end
local function savedBatchJob(owner)
    if type(owner) ~= "string" then return nil end
    local base=SC.BaseLife.active()
    for index,job in ipairs(base and base.jobs or {}) do
        if index>256 then break end
        local saved=job.target and job.target.stockBatch
        if type(saved) == "table" and saved.owner == owner then return job end
    end
end
function Batch.savedForActor(actor)
    return savedBatchJob(U().idOf(actor))
end

-- A cold restore has only the job's exact native IDs for carried cargo.
function Batch.pendingInventory(owner)
    local job = savedBatchJob(owner)
    local saved = job and job.target.stockBatch
    return saved ~= nil and type(saved.ids) == "table" and #saved.ids > 0
end
function Batch.storageInUse(storageId)
    local base=SC.BaseLife.active()
    for index,job in ipairs(base and base.jobs or {}) do
        if index>256 then break end
        Batch.releaseGone(job)
        local saved=job.target and job.target.stockBatch
        if saved and saved.sourceId==storageId and type(saved.ids)=="table" and #saved.ids>0 then
            return true,"sort_cargo_uses_storage"
        end
    end
    return false
end
function Batch.restoreState(actor,state,job,forRelease)
    if not state.cargo and job and job.target and job.target.stockBatch then
        local cargo,why=batchRestore(actor,state,job,job.target.stockBatch,forRelease)
        if not cargo then return false,why end
        state.cargo=cargo
    end
    return true
end
function Batch.returnCargo(actor,cargo)
    local source=cargo.source
    if not source or SC.BaseLife.storage(source.id)~=source then return false,"haul_source_marker_missing" end
    local destination=SC.BaseLife.resolveContainer(source)
    if not destination then return false,"haul_source_storage_changed" end
    for i=#cargo.items,1,-1 do
        local item=cargo.items[i]
        local owner=select(1,U().call(item,"getContainer"))
        if owner==destination and U().inventoryContains(destination,item) then
            batchRemove(cargo,item)
        elseif owner and U().inventoryContains(owner,item) then
            local owned=owner==U().inventory(actor) or SC.PersonalItems and SC.PersonalItems.ownedBy(item,actor)==true
            if not owned then return false,"haul_cargo_owner_unknown" end
            local okay,why=Transport.transferVerified(owner,destination,item,actor)
            if not okay then return false,why end
            batchRemove(cargo,item)
        else return false,"haul_cargo_owner_unknown" end
    end
    batchClear(SC.BaseLife.job(cargo.jobId),cargo)
    return true,"haul_cargo_returned"
end

-- Leaving duty may outlive a deleted/unloaded source marker. Keep physical
-- items where they are, retiring only this haul's claims. A readable inventory
-- membership is required before marking an item as this carrier's camp stock.
function Transport.retainBaseCargo(actor, cargo, job, reason)
    if type(cargo) ~= "table" then return true end
    local id = U().idOf(actor)
    if type(id) ~= "string" then return false, "haul_cargo_owner_unknown" end
    local items = cargo.items or (cargo.item and { cargo.item } or {})
    if #items > 20 then return false, "haul_cargo_limit" end
    local retainedIds = {}
    local observed
    for _, item in ipairs(items) do
        local nativeId = tonumber(itemNativeId(item))
        if nativeId then retainedIds[#retainedIds + 1] = nativeId end
        local owned = U().inventoryContains(U().inventory(actor), item)
            or SC.PersonalItems and SC.PersonalItems.ownedBy(item, actor) == true
        if not owned and SC.PersonalItems and SC.PersonalItems.walkActorInventory then
            if not observed then
                observed = {}
                SC.PersonalItems.walkActorInventory(actor, function(candidate)
                    observed[candidate] = true
                end, { budget = 256 })
            end
            owned = observed[item] == true
        end
        if owned then
            local fields = itemData(item)
            if not fields then return false, "haul_cargo_marker_unavailable" end
            fields.LF_BaseReturnOwner = id
        end
    end
    if job then
        job.target = job.target or {}
        job.target.releasedHaul = { owner = id,
            ids = cargo.batch and cargo.batch.ids or retainedIds, reason = reason }
    end
    if cargo.batch then
        for _, item in ipairs(items) do
            local fields = itemData(item)
            if fields and fields[BATCH_MARKER] == cargo.jobId then fields[BATCH_MARKER] = nil end
        end
        batchClear(job, cargo)
    end
    touchWorkOwnership()
    return true, "base_cargo_retained"
end

-- An explicit cancellation can retire the blocked claim without touching
-- cargo whose current owner cannot be proven. Keep the search separate from
-- the worker's live state, which may already belong to another kind of job.
function Batch.cancelUnknown(actor, job)
    if not Batch.waitingForOwner(job) then return false, "haul_cargo_owner_unknown" end
    local saved = job.target.stockBatch
    local scan = blockedBatchScans[saved] or {}
    blockedBatchScans[saved] = scan
    local cargo, reason = batchRestore(actor, scan, job, saved, true)
    if reason ~= "haul_cargo_search_pending" then blockedBatchScans[saved] = nil end
    if not cargo then return false, reason end
    return Transport.retainBaseCargo(actor, cargo, job, "haul_cargo_owner_unknown")
end

function Batch.update(actor,state,job)
    local cargo=state.cargo
    if cargo and cargo.batch and cargo.jobId~=job.id then
        local okay,why=Batch.returnCargo(actor,cargo)
        if okay then state.cargo,state.transfer=nil,nil end
        return okay,why,not okay
    end
    if not cargo and job.target and job.target.stockBatch then
        local why;cargo,why=batchRestore(actor,state,job,job.target.stockBatch)
        if not cargo then return why=="haul_cargo_search_pending",why,why~="haul_cargo_search_pending" end
        state.cargo=cargo
    end
    if not cargo then
        local source,container,destination,_,first,why=SC.BaseWork.sortTransfer(job,actor)
        if why=="haul_scan_pending" then return true,why,false end
        if not source then return false,why,true end
        if tonumber(itemNativeId(first))==nil then return false,"haul_item_identity_missing",true end
        if not itemData(first) then return false, "haul_cargo_marker_unavailable", true end
        local items=batchCandidates(actor,job,source,container,destination,first)
        local saved={owner=U().idOf(actor),sourceId=source.id,destinationId=destination.id,
            ids={},phase="take",assigned=job.assignedId==nil}
        job.target=job.target or {};job.target.stockBatch=saved
        job.assignedId=saved.owner
        cargo={batch=saved,items=items,item=first,source=source,sourceId=source.id,jobId=job.id}
        state.cargo=cargo
        for _,item in ipairs(items) do
            saved.ids[#saved.ids+1]=tonumber(itemNativeId(item))
            local fields=itemData(item);if fields then fields[BATCH_MARKER]=job.id end
        end
        touchWorkOwnership()
    end
    local saved=cargo.batch
    if saved.phase=="take" then
        local source=SC.BaseLife.resolveContainer(cargo.source)
        if not source then return false,"base_storage_unloaded",true end
        local primary=true
        for i=#cargo.items,1,-1 do
            local item=cargo.items[i]
            if not U().inventoryContains(U().inventory(actor),item) then
                local owner=select(1,U().call(item,"getContainer"))
                if owner and owner~=source and SC.PersonalItems and SC.PersonalItems.ownedBy(item,actor)==true then
                    local okay,why=Transport.transferVerified(owner,U().inventory(actor),item,actor)
                    if not okay then return false,why,true end
                    primary=false
                elseif not U().inventoryContains(source,item) then
                    batchRemove(cargo,item)
                elseif not primary and not batchLimit(actor,item) then
                    batchRemove(cargo,item)
                else
                    local okay,why
                    if primary then okay,why=SC.BaseWork.withdrawFromStorage(actor,state,cargo.source,source,item)
                    else okay,why=SC.BaseWork.withdrawStackItem(actor,cargo.source,source,item) end
                    if okay and why~="base_supply_taken" and primary then return true,why end
                    if not okay then
                        if primary then return false,why,true end
                        batchRemove(cargo,item)
                    else primary=false end
                end
            else primary=false end
        end
        saved.phase="deposit";state.visualAt=nil
        touchWorkOwnership()
    end
    -- A save/event callback can occur after the native move but before its
    -- Lua receipt is cleared. Recognize that destination without moving twice.
    local priorDestination=SC.BaseLife.storage(saved.destinationId)
    local priorContainer=priorDestination and SC.BaseLife.resolveContainer(priorDestination)
    for i=#cargo.items,1,-1 do
        if priorContainer and U().inventoryContains(priorContainer,cargo.items[i]) then
            batchRemove(cargo,cargo.items[i])
        end
    end
    if #cargo.items==0 then
        batchClear(job,cargo);state.cargo,state.transfer=nil,nil
        SC.BaseLife.completeJob(job.id,U().idOf(actor),"hauled")
        return true,"base_transfer_complete"
    end
    for _,item in ipairs(cargo.items) do
        if not U().inventoryContains(U().inventory(actor),item) then
            local owner=select(1,U().call(item,"getContainer"))
            local owned=SC.PersonalItems and SC.PersonalItems.ownedBy(item,actor)==true
            if not owned or not owner or not U().inventoryContains(owner,item) then
                return false,"haul_cargo_owner_unknown",true
            end
            local okay,why=Transport.transferVerified(owner,U().inventory(actor),item,actor)
            if not okay then return false,why,true end
        end
    end
    local rows=SC.BaseWork.sortDestinations(job,actor,cargo.item,cargo.source)
    if #rows==0 then
        local okay,why=Batch.returnCargo(actor,cargo)
        if okay then state.cargo,state.transfer=nil,nil end
        return false,okay and "haul_destinations_full" or why,true
    end
    local destination,container=rows[1].destination,rows[1].container
    if saved.destinationId~=destination.id then
        state.visualAt=nil;saved.destinationId=destination.id
        touchWorkOwnership()
    end
    local first=true
    for i=#cargo.items,1,-1 do
        local item=cargo.items[i]
        local okay,why
        if U().inventoryContains(container,item) then okay=true
        elseif first then okay,why=SC.BaseWork.depositToStorage(actor,state,destination,container,item)
        else okay,why=SC.BaseWork.depositStackItem(actor,destination,container,item) end
        if okay and why~="base_supply_returned" and first and not U().inventoryContains(container,item) then return true,why end
        if not okay then
            state.visualAt=nil
            return true,"haul_destination_changed"
        end
        first=false;batchRemove(cargo,item)
    end
    batchClear(job,cargo);state.cargo,state.transfer=nil,nil
    SC.BaseLife.completeJob(job.id,U().idOf(actor),"hauled")
    if SC.NativeActions and SC.NativeActions.noteResult then SC.NativeActions.noteResult(actor,"base_transfer","hauled_stack") end
    return true,"base_transfer_complete"
end

SC.Lifecycle.on("actor-retiring", "work-transport", function(actor)
    local owner = SC.WorkTransport
    if owner == nil or type(owner.prepareActorRetirement) ~= "function" then return true end
    return owner.prepareActorRetirement(actor)
end, {
    order = 10, veto = true, prefix = "dead actor work cargo could not be finalized: ",
})

return Transport
