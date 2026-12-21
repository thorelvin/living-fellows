-- SPDX-License-Identifier: MIT
-- Private stock composition. Rank belongs to SCOrderContract, so module load
-- order cannot reorder an order manifest or change its ownership.
local SC = LivingFellows
if not SC.OrderContract and type(require) == "function" then require "SCOrderContract" end
local Registry = {}
SC.OrderRegistry = Registry

function Registry.new()
    local contract = SC.OrderContract
    local applyById = {}
    local sealed = false

    local function register(id, apply)
        assert(not sealed, "stock orders are sealed")
        assert(contract.rank(id), "unknown stock order " .. tostring(id))
        assert(type(apply) == "function", "missing stock apply for " .. tostring(id))
        assert(not applyById[id], "duplicate stock order " .. id)
        applyById[id] = apply
    end

    local function resolve(id)
        return applyById[id]
    end

    local function resolveAt(rank)
        local id = contract.idAt(rank)
        local apply = id and applyById[id]
        if apply then return id, apply end
    end

    local function seal()
        for rank = 1, contract.count() do
            assert(resolveAt(rank), "unregistered stock order " .. contract.idAt(rank))
        end
        sealed = true
    end

    return { register = register, seal = seal, resolve = resolve, resolveAt = resolveAt }
end

-- Menu placement order belongs to each surface, independently of apply rank.
local menus = {}

-- Installed by Package V before the host seals. The Registry remains the
-- shared boundary for commands and the persisted order codec.
function Registry.bindAddonOrders(adapter)
    Registry.isAddonOrderRegistered = adapter.isRegistered
    Registry.resolveAddonOrder = adapter.resolve
    Registry.prepareAddonOrder = adapter.prepare
    Registry.copyAddonIntent = adapter.copyIntent
    Registry.addonOrderCallbackBusy = adapter.callbackBusy
    Registry.addonOrderLabel = adapter.label
    Registry.resetAddonOrders = adapter.reset
end

local function checkPlacement(order, placement)
    if not order then return end
    local spec = SC.OrderContract.describe(order)
    assert(spec, "unknown menu order " .. tostring(order))
    for _, slot in ipairs(spec.placements) do
        if slot == placement then return end
    end
    error("unregistered placement " .. tostring(placement) .. " for " .. order)
end

function Registry.defineMenu(slot, entries, firstMatch)
    assert(type(slot) == "string" and slot ~= "" and menus[slot] == nil, "invalid or duplicate order menu")
    local ordered = {}
    for index, entry in ipairs(entries) do
        assert(type(entry.render) == "function", "order menu entry requires a renderer")
        checkPlacement(entry.order, entry.placement or slot)
        if entry.alternative then
            checkPlacement(entry.alternative.order, entry.placement or slot)
        end
        ordered[index] = entry
    end
    menus[slot] = { entries = ordered, firstMatch = firstMatch == true }
end

function Registry.renderMenu(slot, menu, facts)
    local surface = menus[slot]
    if not surface then return end
    for _, entry in ipairs(surface.entries) do
        local option = entry.render(menu, facts, entry)
        if surface.firstMatch and option then return option end
    end
end

return Registry
