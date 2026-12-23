-- SPDX-License-Identifier: MIT
-- lf.inventory (API 1.4): list a companion's exchangeable items, exchange
-- exact items with receipts, and read a receipt's state.
local SC = LivingFellows
local Host = SC.ApiHost
local Inventory = {}
SC.ApiInventory = Inventory

local function active(record)
    return Host.isPublic14(record) and Host.isActive(record) and not Host.disabledReason(record, "inventory")
end

function Inventory.list(record, id)
    if not active(record) or not SC.CompanionExchange then return nil, "api_unavailable" end
    return SC.CompanionExchange.list(id)
end

function Inventory.exchange(record, id, request)
    if not active(record) or not SC.CompanionExchange then return nil, "api_unavailable" end
    local receipt, reason, path, rule = SC.CompanionExchange.exchange(record.id, id, request)
    if receipt then return receipt end
    if path then return Host.fieldFailure(record.id, nil, reason, path, rule) end
    return nil, reason
end

function Inventory.status(record, receipt)
    if not active(record) or not SC.CompanionExchange then return "unknown", "api_unavailable" end
    return SC.CompanionExchange.status(record.id, receipt)
end

return Inventory
