-- SPDX-License-Identifier: MIT
-- Exercise the private custody policies through their normal owner callbacks.
local SC = LivingFellows
local policy = {
    logistics = SC.Logistics._isProtected,
    workCargo = SC.Logistics._workCargo,
    habitStock = SC.Logistics._habitStockAvailable,
    production = SC.Production._protectedItem,
    fare = SC.TaxiFares._protected,
    raid = SC.BanditRaidLoot._protected,
    extortion = SC.FactionExtortion._eligibleStock,
    trade = SC.Trade._protected,
    retirement = SC.BaseFuel.prepareActorRetirement,
}
local tradeItem, currentItem

function SC_TEST_ITEM_CUSTODY_ADAPTER_INIT(record, getState)
    local cargoReserved = SC.BaseWork.cargoReserved
    SC.BaseWork.cargoReserved = function(actor, item)
        record("BaseWork.cargoReserved", actor, item)
        return getState().baseWorkCargo == true or cargoReserved(actor, item)
    end
    SC.Fishing = {
        gearReserved = function(actor, item)
            record("Fishing.gearReserved", actor, item)
            return getState().fishingGear == true
        end,
    }
    SC.Expedition = {
        receiptPending = function(item)
            record("Expedition.receiptPending", item)
            return getState().expeditionReceipt == true
        end,
    }
    SC.ActionSupervisor = {
        isReserved = function(item)
            record("ActionSupervisor.isReserved", item)
            return getState().supervisor == true or getState().supervisorOwned == true
        end,
        current = function(actor)
            record("ActionSupervisor.current", actor)
            if getState().supervisorOwned then return { reservations = { currentItem } } end
        end,
    }
    SC.Factions = {
        group = function(id)
            record("Factions.group", id)
            local state = getState()
            if state.questStatus == "unknown" then return nil end
            local status = state.questStatus or (state.live == false and "withdrawn" or "active")
            local data = SC.GameplayUtil.modData(tradeItem)
            local questId = data and data.LF_QuestId
            if status == "different_quest" then questId, status = "other-quest", "active" end
            return { social = { contract = { active = { id = questId, status = status } } } }
        end,
    }
end

local function cargoPolicy(check, item, ctx)
    return check(ctx.actor, item,
        ctx.keptHarvestDeposit or ctx.operation == "kept_harvest_deposit",
        ctx.baseReturnDeposit or ctx.operation == "base_return_deposit")
end

SC_TEST_ITEM_CUSTODY_EXTRA_ENTRIES = {
    { name = "logistics.isProtected", run = function(item, ctx)
        return cargoPolicy(policy.logistics, item, ctx)
    end },
    { name = "logistics.workCargo", run = function(item, ctx)
        return cargoPolicy(policy.workCargo, item, ctx)
    end },
    { name = "habit_stock.available", run = function(item, ctx)
        currentItem = item
        local available = policy.habitStock(ctx.actor or ctx.requester, item)
        currentItem = nil
        return available
    end },
    { name = "production.protectedItem", run = function(item, ctx)
        return policy.production(item, ctx.actor)
    end },
    { name = "taxi_fares.protected_call_site", run = function(item)
        local data = SC.GameplayUtil.call(item, "getModData")
        return type(data) ~= "table" or policy.fare(item, data)
    end },
    { name = "raid_loot.protected", run = function(item, ctx)
        return policy.raid(item, ctx.actor)
    end },
    { name = "extortion.eligibleStock", run = function(item, ctx)
        if SC.Trade then return policy.extortion(item, ctx.tollPreference or "food") end
    end },
    { name = "trade.protected", run = function(item, ctx)
        tradeItem = item
        local protected = policy.trade(ctx.actor, item, ctx.allowHeld)
        tradeItem = nil
        return protected
    end },
    { name = "base_fuel.prepareActorRetirement", run = function(_, ctx)
        return policy.retirement(ctx.holder or ctx.requester)
    end },
}

