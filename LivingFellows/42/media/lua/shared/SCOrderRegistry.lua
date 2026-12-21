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

return Registry
