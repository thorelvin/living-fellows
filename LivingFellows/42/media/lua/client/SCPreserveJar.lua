-- SPDX-License-Identifier: MIT
-- Stock MakeJar and powered, non-microwave ovens for preservation jobs.
if type(require) == "function" then
    pcall(require, "Entity/TimedActions/ISHandcraftAction")
    pcall(require, "TimedActions/ISToggleStoveAction")
end

LivingFellows = LivingFellows or {}
local SC = LivingFellows
if SC.PreserveJar then return SC.PreserveJar end
local Jar = {}
SC.PreserveJar = Jar

local function U() return SC.GameplayUtil end
local function read(object, method, ...)
    if not object then return nil end
    return (U().call(object, method, ...))
end

-- The quantities and outputs are the stock Build 42.23 veggieType mapping.
-- The real recipe still owns acceptance, consumption, XP, and the output.
local produce = {
    ["Base.BellPepper"] = { 6, "Base.CannedBellPepper" },
    ["Base.Broccoli"] = { 5, "Base.CannedBroccoli" },
    ["Base.Cabbage"] = { 2, "Base.CannedCabbage" },
    ["Base.Carrots"] = { 5, "Base.CannedCarrots" },
    ["Base.Eggplant"] = { 3, "Base.CannedEggplant" },
    ["Base.Leek"] = { 4, "Base.CannedLeek" },
    ["Base.Potato"] = { 3, "Base.CannedPotato" },
    ["Base.RedRadish"] = { 15, "Base.CannedRedRadish" },
    ["Base.Tomato"] = { 4, "Base.CannedTomato" },
    ["Base.FishRoe"] = { 1, "Base.CannedRoe" },
}
local jarTypes = {}
for _, spec in pairs(produce) do jarTypes[spec[2]] = true end

local blockers = {
    "preserve_jar_missing_knife", "preserve_jar_missing_jar",
    "preserve_jar_missing_lid", "preserve_jar_missing_produce",
    "preserve_jar_missing_vinegar", "preserve_jar_missing_salt",
    "preserve_jar_missing_water",
}

function Jar.recipe(actor)
    if not actor or type(getScriptManager) ~= "function" then
        return nil, "preserve_jar_recipe_unavailable"
    end
    local recipe = read(getScriptManager(), "getCraftRecipe", "MakeJar")
    if not recipe then return nil, "preserve_jar_recipe_unavailable" end
    if read(actor, "isRecipeActuallyKnown", recipe) ~= true then
        return nil, "preserve_jar_recipe_unknown"
    end
    return recipe
end

local function safeFood(item)
    return read(item, "isRotten") ~= true and read(item, "isBurnt") ~= true
        and read(item, "isFrozen") ~= true and read(item, "isPoisonous") ~= true
        and (tonumber(read(item, "getPoisonPower")) or 0) <= 0
end

local function cleanWater(item)
    local fluid = read(item, "getFluidContainer")
    return fluid and Fluid and Fluid.Water and read(fluid, "isPureFluid", Fluid.Water) == true
        and read(fluid, "isTainted") ~= true and read(item, "isTaintedWater") ~= true
        and (tonumber(read(fluid, "getAmount")) or 0) >= 0.5
end

local function inputSlot(item)
    local kind = U().itemType(item)
    if not kind then return nil end
    if produce[kind] then
        if safeFood(item) and read(item, "isCooked") ~= true then return 4, 1, kind end
    elseif kind == "Base.JarLid" then
        if (tonumber(read(item, "getCondition")) or 0) > 0 then return 3, 1 end
    elseif kind == "Base.Salt" or kind == "Base.SeasoningSalt" then
        if safeFood(item) and (tonumber(read(item, "getHungerChange")) or 0) <= -0.009999 then
            return 6, 1
        end
    elseif cleanWater(item) then
        return 7, 1
    elseif U().itemHasTag(item, "jar") then
        local fluid = read(item, "getFluidContainer")
        if (tonumber(read(fluid, "getAmount")) or 0) <= 0 then return 2, 1 end
    elseif U().itemHasTag(item, "vinegar") then
        local uses = tonumber(read(item, "getCurrentUses")) or 0
        if uses > 0 then return 5, uses end
    elseif (tonumber(read(item, "getCondition")) or 0) > 0
        and (U().itemHasTag(item, "dullknife") or U().itemHasTag(item, "sharpknife")
            or U().itemHasTag(item, "meatcleaver")) then
        return 1, 1
    end
end

function Jar.inputGroup(item)
    local slot, _, kind = inputSlot(item)
    return kind or slot
end

function Jar.matchesOutput(item, outputType)
    local kind = U().itemType(item)
    return jarTypes[kind] == true and (outputType == nil or kind == outputType)
end

function Jar.isCooked(item, outputType)
    return Jar.matchesOutput(item, outputType) and safeFood(item) and read(item, "isCooked") == true
end

-- The caller provides only unreserved, eligible marked stock in priority order.
function Jar.select(actor, candidates, requestedProduce)
    local _, reason = Jar.recipe(actor)
    if reason then return nil, reason end
    if requestedProduce and not produce[requestedProduce] then return nil, blockers[4] end
    local groups, amounts, harvest, order, seen = {}, {}, {}, {}, {}
    local required = { 1, 1, 1, 0, 2, 1, 1 }
    for slot = 1, #required do groups[slot], amounts[slot] = {}, 0 end

    for _, row in ipairs(candidates or {}) do
        local item = row.item
        if item and not seen[item] then
            seen[item] = true
            local slot, amount, kind = inputSlot(item)
            if slot == 4 and (not requestedProduce or kind == requestedProduce) then
                if not harvest[kind] then
                    harvest[kind] = {}
                    order[#order + 1] = kind
                end
                local rows = harvest[kind]
                if #rows < produce[kind][1] then rows[#rows + 1] = row end
            elseif slot and slot ~= 4 and amounts[slot] < required[slot] then
                local rows = groups[slot]
                rows[#rows + 1] = row
                amounts[slot] = amounts[slot] + amount
            end
        end
    end
    local selected
    for _, kind in ipairs(order) do
        local rows = harvest[kind]
        if #rows >= produce[kind][1] then
            selected, groups[4] = kind, rows
            break
        end
    end
    for slot = 1, #required do
        if (slot == 4 and not selected) or amounts[slot] < required[slot] then
            return nil, blockers[slot]
        end
    end
    return { produceType = selected, outputType = produce[selected][2], groups = groups }
end

local function javaList(items)
    local list = ArrayList.new()
    for _, item in ipairs(items or {}) do list:add(item) end
    return list
end

local function admitted(validate)
    if not validate then return true end
    local ok, allowed = pcall(validate)
    return ok and allowed == true
end

function Jar.makeAction(actor, groups, outputType, observe, validate)
    local recipe, reason = Jar.recipe(actor)
    if not recipe then return nil, reason end
    if not HandcraftLogic or not ISHandcraftAction or not ArrayList or type(observe) ~= "function"
        or (type(isClient) == "function" and isClient()) or (type(isServer) == "function" and isServer()) then
        return nil, "preserve_jar_action_unavailable"
    end
    local inventory = U().inventory(actor)
    local inputs = read(recipe, "getInputs")
    if not inventory or not jarTypes[outputType] or type(groups) ~= "table"
        or #groups ~= #blockers or U().listSize(inputs) ~= #blockers then
        return nil, "preserve_jar_inputs_changed"
    end

    local pinned, slots, seen = {}, {}, {}
    local required = { 1, 1, 1, nil, 2, 1, 1 }
    for slot = 1, #blockers do
        local group = groups[slot]
        if type(group) ~= "table" or #group == 0 then return nil, blockers[slot] end
        local verified, amount, beforeLast = {}, 0, 0
        for _, row in ipairs(group) do
            local item = row.item
            local actualSlot, available, kind = inputSlot(item)
            if actualSlot ~= slot or seen[item] or not U().inventoryContains(inventory, item) then
                return nil, "preserve_jar_inputs_changed"
            end
            if slot == 4 then
                local spec = produce[kind]
                if spec[2] ~= outputType then return nil, "preserve_jar_inputs_changed" end
                required[4] = spec[1]
            end
            seen[item], verified[#verified + 1] = true, item
            beforeLast, amount = amount, amount + available
        end
        if amount < required[slot] or beforeLast >= required[slot] then return nil, blockers[slot] end
        local index = tonumber(read(recipe, "getIndexForIO", U().listGet(inputs, slot - 1)))
        if not index or pinned[index] then return nil, "preserve_jar_inputs_changed" end
        pinned[index], slots[index] = verified, slot
    end
    local created, action = pcall(function()
        local containers = javaList({ inventory })
        local logic = HandcraftLogic.new(actor, nil, nil)
        local surface = read(logic, "findCraftSurface", actor, 2)
        if surface then logic:setIsoObject(surface) end
        logic:setContainers(containers)
        logic:setRecipe(recipe)
        logic:setManualSelectInputs(true)
        logic:clearManualInputs()
        local manual = {}
        for index, group in pairs(pinned) do
            local values = javaList(group)
            if logic:setManualInputsFor(recipe:getIOForIndex(index), values) ~= true then return nil end
            manual[index] = values
        end
        if logic:canPerformCurrentRecipe() ~= true then return nil end
        return ISHandcraftAction:new(actor, recipe, containers, surface, nil, manual, nil, nil, 1, 0)
    end)
    if not created or not action or type(action.performRecipe) ~= "function" then
        return nil, "preserve_jar_native_requirements"
    end

    local performed, stopped = action.performRecipe, action.stop
    local reported, attempted = false, false
    local function report(item, why)
        if reported then return end
        reported = true
        observe(item, why, attempted)
    end
    action.performRecipe = function(self)
        if reported then return end
        if not admitted(validate) or Jar.recipe(actor) ~= recipe then
            return report(nil, "preserve_jar_inputs_changed")
        end
        for index, group in pairs(pinned) do
            local actual = self.manualInputs and self.manualInputs[index]
            if U().listSize(actual) ~= #group then return report(nil, "preserve_jar_inputs_changed") end
            local consumed, slot = 0, slots[index]
            for offset, item in ipairs(group) do
                local actualSlot, amount = inputSlot(item)
                if U().listGet(actual, offset - 1) ~= item or actualSlot ~= slot
                    or not U().inventoryContains(inventory, item) then
                    return report(nil, "preserve_jar_inputs_changed")
                end
                consumed = consumed + amount
            end
            if consumed < required[slot] then return report(nil, blockers[slot]) end
        end
        -- The stock action validates when it starts. Its completion owns the
        -- final native recipe check and consumption after the inputs above match.
        attempted = true
        local done = pcall(performed, self)
        local output = javaList()
        local _, readable = U().call(self.logic, "getCreatedOutputItems", output)
        local item = U().listGet(output, 0)
        if not done or not readable or U().listSize(output) ~= 1 or seen[item]
            or not Jar.matchesOutput(item, outputType) or not U().inventoryContains(inventory, item) then
            return report(nil, "preserve_jar_outcome_unknown")
        end
        report(item)
    end
    action.stop = function(self)
        stopped(self)
        report(nil, "preserve_jar_interrupted")
    end
    return action
end

function Jar.ovenStatus(stove)
    if not U().instanceOf(stove, "IsoStove") or read(stove, "isMicrowave") ~= false
        or not read(stove, "getSquare") or (tonumber(read(stove, "getObjectIndex")) or -1) < 0 then
        return nil, "preserve_oven_unavailable"
    end
    local container = read(stove, "getContainer")
    if not container then return nil, "preserve_oven_unavailable" end
    return {
        object = stove, container = container, powered = read(container, "isPowered") == true,
        active = read(stove, "Activated") == true,
    }
end

function Jar.toggleAction(actor, stove, enabled, observe, validate)
    local oven, reason = Jar.ovenStatus(stove)
    if not oven then return nil, reason end
    if not actor or type(enabled) ~= "boolean" or not ISToggleStoveAction
        or type(ISToggleStoveAction.new) ~= "function" then return nil, "preserve_oven_unavailable" end
    if oven.active == enabled then return nil, "preserve_oven_already_set" end
    if enabled and not oven.powered then return nil, "preserve_oven_no_power" end
    local action = ISToggleStoveAction:new(actor, stove)
    local complete, stop, reported = action.complete, action.stop, false
    local function report(changed, why)
        if reported then return end
        reported = true
        if observe then observe(changed, why) end
    end
    action.complete = function(self)
        if reported then return false end
        local current, why = Jar.ovenStatus(stove)
        if not current or current.container ~= oven.container or not admitted(validate) then
            report(false, why or "preserve_oven_changed")
            return false
        end
        if current.active == enabled then
            report(false, "preserve_oven_already_set")
            return false
        end
        if enabled and not current.powered then
            report(false, "preserve_oven_no_power")
            return false
        end
        local called, completed = pcall(complete, self)
        current = Jar.ovenStatus(stove)
        if not called or completed ~= true or not current or current.active ~= enabled then
            report(false, "preserve_oven_outcome_unknown")
            return false
        end
        report(true)
        return true
    end
    action.stop = function(self)
        stop(self)
        report(false, "preserve_oven_interrupted")
    end
    return action
end
