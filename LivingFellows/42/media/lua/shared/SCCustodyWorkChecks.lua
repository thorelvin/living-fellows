-- SPDX-License-Identifier: MIT
-- Shared claim predicates also serve views that run before an owner loads.
LivingFellows = LivingFellows or {}
local SC = LivingFellows
if SC.CustodyWorkChecks then return SC.CustodyWorkChecks end

local Checks = {}
SC.CustodyWorkChecks = Checks

function Checks.farmReserved(item, _, ctx)
    if SC.FarmWork and SC.FarmWork.isItemProtected
        and SC.FarmWork.isItemProtected(item, ctx.actor, ctx.operation) then return true end
end

function Checks.farmReceiptCargo(_, data, ctx)
    if data.LF_FarmReceiptId ~= nil then
        return not (ctx.operation == "farm_return" or ctx.operation == "farm_deposit")
    end
end

function Checks.farmReceiptForeign(_, data)
    return data.LF_FarmReceiptId ~= nil
end

function Checks.logYardSplit(item, data)
    if data.LF_LogYardSplit ~= nil and (not SC.LogYard or not SC.LogYard.splitReserved
        or SC.LogYard.splitReserved(item)) then return true end
end

function Checks.logYardBundle(item, data)
    if data.LF_LogYardBundle ~= nil and SC.LogYard and SC.LogYard.reserved
        and SC.LogYard.reserved(item) then return true end
end

function Checks.expeditionFuel(item, data, ctx)
    local actor = ctx.actor
    if data and data.LF_ExpeditionFuel and SC.ExpeditionFuel and SC.ExpeditionFuel.reserved(item)
        and tostring(data.LF_ExpeditionFuel.ownerId or "")
            ~= tostring(actor and SC.GameplayUtil.idOf(actor) or "") then return true end
end

function Checks.itemNativeId(item)
    local value, okay = SC.GameplayUtil.call(item, "getID")
    if okay and value ~= nil then return value end
    if type(item) == "table" then return item.id or item.nativeId end
    return nil
end

function Checks.itemOwner(item)
    local owner, okay = SC.GameplayUtil.call(item, "getContainer")
    if okay then return owner, true end
    if type(item) == "table" then return item.container, true end
    return nil, false
end

local function ownsChefFireSupply(item, data, actor, jobId)
    if type(jobId) ~= "string" or not actor or type(actor) == "string"
        or not SC.BaseLife or not SC.BaseLife.job then return false end
    local job = SC.BaseLife.job(jobId)
    local owner = SC.GameplayUtil.idOf(actor)
    if not job or job.type ~= "cook" or not owner or (job.reservedBy or job.assignedId) ~= owner
        or job.state == "completed" or job.state == "cancelled"
        or Checks.itemOwner(item) ~= SC.GameplayUtil.inventory(actor) then return false end
    local id = Checks.itemNativeId(item)
    if id == nil then return false end
    for _, receipt in ipairs(job.target and job.target.chefSupplies or {}) do
        if receipt.heatSupply == true and receipt.token == data.SC_ChefSupplyReceipt
            and receipt.oldId ~= nil and tostring(receipt.oldId) == tostring(id) then return true end
    end
    return false
end

function Checks.chefSupply(item, data, ctx)
    if data.SC_ChefSupplyReceipt ~= nil
        and not ownsChefFireSupply(item, data, ctx.actor, ctx.chefFireJobId)
        and (not SC.BaseLife or not SC.BaseLife.chefSupplyReserved
            or SC.BaseLife.chefSupplyReserved(data)) then return true end
end

local function floorSortHeld(item, data, includeStack)
    if data.LF_FloorSortJob == nil then return nil end
    if not SC.BaseLife or type(SC.BaseLife.job) ~= "function" then
        return true, "floor_sort_owner_unavailable"
    end
    local job = SC.BaseLife.job(data.LF_FloorSortJob)
    local claim = job and job.type == "sort_floor" and type(job.target) == "table"
        and job.target.floorCargo or nil
    local nativeId = tonumber(Checks.itemNativeId(item))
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

function Checks.floorSortCargo(item, data)
    return (floorSortHeld(item, data, true))
end

function Checks.floorSortForeign(item, data)
    return floorSortHeld(item, data, false)
end

local function fieldMarked(data)
    return data.LF_FieldOrder ~= nil or data.LF_FieldBorrowedAxe ~= nil
        or data.LF_FieldCarryWorker ~= nil
end

function Checks.fieldCargo(item, data, ctx)
    if not fieldMarked(data) then return nil end
    -- The carrier can shelve its kept harvest without admitting a borrowed axe.
    local actorOrId = ctx.actor
    if ctx.operation == "kept_harvest_deposit" and data.LF_FieldOrder == nil
        and data.LF_FieldBorrowedAxe == nil and actorOrId ~= nil
        and data.LF_FieldCarryWorker == tostring(type(actorOrId) == "string"
            and actorOrId or SC.GameplayUtil.idOf(actorOrId) or "") then
        return false
    end
    return SC.FieldWork ~= nil and SC.FieldWork.reserved ~= nil
        and SC.FieldWork.reserved(item) == true
end

function Checks.fieldForeign(item, data)
    if fieldMarked(data) and SC.FieldWork and SC.FieldWork.reserved
        and SC.FieldWork.reserved(item) == true then return true end
end

local function productionToolHeld(item)
    return not SC.Production or type(SC.Production.toolReserved) ~= "function"
        or SC.Production.toolReserved(item) ~= false
end

function Checks.productionToolCargo(item, data, ctx)
    if data.LF_ProductionToolKey == nil then return nil end
    return productionToolHeld(item) and ctx.operation ~= "production_deposit"
        and ctx.operation ~= "production_release"
end

function Checks.productionToolForeign(item, data)
    if data.LF_ProductionToolKey ~= nil then return productionToolHeld(item) end
end

function Checks.productionOrderCargo(_, data, ctx)
    if data.LF_ProductionOrderId == nil then return nil end
    local live = SC.BaseLife and SC.BaseLife.productionOrderLive
        and SC.BaseLife.productionOrderLive(data.LF_ProductionOrderId)
    if live == false then
        data.LF_ProductionOrderId = nil
        return false
    end
    return ctx.operation ~= "production_deposit" and ctx.operation ~= "production_release"
end

function Checks.refuelOrUpkeep(item, data)
    if (data.LF_RefuelJobId ~= nil or data.LF_UpkeepJobId ~= nil)
        and (not SC.BaseFuel or type(SC.BaseFuel.reserved) ~= "function"
            or SC.BaseFuel.reserved(item) == true) then return true end
end

function Checks.tradeRecovery(_, data)
    return data and (data.LF_TradeRecoveryId ~= nil or data.LF_TradeRecoveryBuildId ~= nil)
end

function Checks.tradeRecoveryTruthy(_, data)
    return data and (data.LF_TradeRecoveryId or data.LF_TradeRecoveryBuildId)
end

function Checks.tradeRecoveryTaxi(_, data)
    return data and (data.LF_TradeRecoveryId ~= nil or data.LF_TradeRecoveryState ~= nil
        or data.LF_TradeRecoveryBuildId ~= nil)
end

function Checks.questItem(_, data)
    return data and data.LF_QuestItem == true
end

function Checks.questItemTruthy(_, data)
    return data and data.LF_QuestItem
end

function Checks.questReward(_, data)
    return data and data.LF_QuestReward == true
end

function Checks.questRewardTruthy(_, data)
    return data and data.LF_QuestReward
end

function Checks.traderKeyMarked(_, data)
    return type(data) == "table" and type(data.LF_TraderKey) == "string"
end

function Checks.legacyPersonalMarked(_, data)
    return data and data.LF_PersonalItem
end

function Checks.personalOwnerMarker(_, data)
    return data.SC_PersonalOwnerId ~= nil
end

function Checks.carUnloadMarker(_, data)
    return data.LF_CarUnloadJob ~= nil
end

-- Routine item protection follows the existing Personal custody claims.
function Checks.routineHold(item, data, ctx, allowFavorite)
    if not data then return end
    if Checks.tradeRecovery(item, data) then return true, "trade_recovery_owned" end
    if Checks.questItem(item, data) or Checks.questReward(item, data) then
        return true, "quest_item_owned"
    end
    local actor = ctx.actor
    local fuel = data.LF_ExpeditionFuel
    if type(fuel) == "table" and SC.ExpeditionFuel then
        local requester = type(actor) == "string" and actor or SC.GameplayUtil.idOf(actor)
        if tostring(fuel.ownerId or "") ~= tostring(requester or "") and SC.ExpeditionFuel.reserved(item) then
            return true, "expedition_fuel_owned"
        end
    end
    local operation = ctx.operation
    if allowFavorite or operation == "equip" or operation == "wash_favorite_bandage"
        or operation == "dry_self" then return end
    local favorite, available = SC.GameplayUtil.call(item, "isFavorite")
    if available and favorite == true then return true, "favorite_item" end
end

return Checks
