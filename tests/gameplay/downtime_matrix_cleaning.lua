-- SPDX-License-Identifier: MIT
-- Simulate the tracked stock clean action and its exact fluid receipt.
local SC, M = LivingFellows, SC_DOWNTIME_MATRIX
local U, N = SC.GameplayUtil, SC.NativeActions
local isWorkActive, finishWork, cancelWork = N.isWorkActive, N.finishWork, N.cancelWork
local interactionAccess = U.directInteractionAccess
local amount = 0.25
local function inspectCleaner(item)
    local fluid = item and item.fluid
    if not fluid then return nil end
    return { amount = fluid.amount, usable = fluid.amount >= ZomboidGlobals.CleanBloodBleachAmount }
end

SC.CleaningSupplies = {
    inspect = inspectCleaner,
    carried = function(actor)
        local tool, bottle = actor.matrixCleanTool, actor.matrixCleanBottle
        local info = inspectCleaner(bottle)
        if tool and info and info.usable and actor.inventory:contains(tool)
            and actor.inventory:contains(bottle) then return tool, bottle end
    end,
}
Fluid = Fluid or {}
Fluid.Bleach = Fluid.Bleach or "matrix_bleach"
ItemTag.CLEAN_STAINS = ItemTag.CLEAN_STAINS or "matrix_clean_stains"
ZomboidGlobals = ZomboidGlobals or {}
ZomboidGlobals.CleanBloodBleachAmount = ZomboidGlobals.CleanBloodBleachAmount or amount

local function note(actor, name, detail)
    local calls = actor.matrixCalls
    calls[#calls + 1] = { name = name, detail = detail }
end

function U.directInteractionAccess(actor, object)
    if actor.matrixCleanSquare == object and object then
        return actor.square == object, { object }, "approaching"
    end
    return interactionAccess(actor, object)
end

function SC_TEST_NATIVE_STARTERS.startCleanBlood(actor, square, tool, cleaner)
    if actor.matrixCleanWork or actor.matrixCleanSquare ~= square
        or actor.matrixCleanTool ~= tool or actor.matrixCleanBottle ~= cleaner then
        return false, "fixture_clean_target_changed"
    end
    actor.matrixCleanWork = { square = square, tool = tool, cleaner = cleaner, active = true }
    note(actor, "clean_queued")
    return true
end

function N.isWorkActive(actor)
    local clean = actor.matrixCleanWork
    if clean then return clean.active end
    return isWorkActive(actor)
end

function N.finishWork(actor)
    local clean = actor.matrixCleanWork
    if not clean then return finishWork(actor) end
    if clean.active then return false, "fixture_clean_active" end
    clean.cleaner.fluid.amount = clean.cleaner.fluid.amount - ZomboidGlobals.CleanBloodBleachAmount
    clean.square.matrixStain = false
    actor.matrixCleanWork = nil
    note(actor, "clean_completed", clean.cleaner.fluid.amount)
    return true
end

function N.cancelWork(actor, reason)
    if not actor.matrixCleanWork then return cancelWork(actor, reason) end
    note(actor, "clean_cancel", reason)
    if actor.deferCleanCancel then return false, "native work action remained queued after cancellation" end
    actor.matrixCleanWork = nil
    return true
end

local function supply(actor, fullType)
    local item = { fullType = fullType, container = actor.inventory }
    function item:getFullType() return self.fullType end
    function item:getDisplayName() return self.fullType end
    function item:getCategory() return "Tool" end
    function item:getContainer() return self.container end
    function item:isBroken() return false end
    actor.inventory.items[#actor.inventory.items + 1] = item
    return item
end

function M.prepareCleaning(actor, activity)
    local square = actor.square
    square.matrixStain = true
    function square:haveStains() return self.matrixStain end
    local mop = supply(actor, "Base.Mop")
    function mop:hasTag(tag) return tag == ItemTag.CLEAN_STAINS end
    local bottle = supply(actor, "Base.Bleach")
    local fluid = { amount = 1 }
    function fluid:getAmount() return self.amount end
    function fluid:contains(kind) return kind == Fluid.Bleach end
    bottle.fluid = fluid
    function bottle:getFluidContainer() return self.fluid end
    actor.matrixCleanSquare, actor.matrixCleanTool, actor.matrixCleanBottle = square, mop, bottle
    activity.object, activity.square, activity.originSquare = square, square, square
    activity.item, activity.material = mop, bottle
    activity.cleanerBefore, activity.surface = fluid.amount, "floor"
    activity.fact.surface = activity.surface
end

function M.queueCleaning(actor, activity, stockComplete)
    assert(SC_TEST_NATIVE_STARTERS.startCleanBlood(actor, activity.square, activity.item, activity.material))
    if stockComplete then actor.matrixCleanWork.active = false end
end
