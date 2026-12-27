-- SPDX-License-Identifier: MIT
-- Native smoke and drink actions own exact supplies and their completion receipts.
local SC = LivingFellows
local Habit = {}
SC.NativeHabitActions = Habit

local context
local function invoke(object, name, ...)
    return SC.Call.method(object, name, ...)
end
local Carried = SC.NativeCarriedActions
local Support = SC.NativeActionSupport

local smoke = { records = setmetatable({}, { __mode = "k" }) }
local drink = { records = setmetatable({}, { __mode = "k" }) }

function Habit.configure(value)
    context = value
end

function smoke.charge(item)
    local _, value = invoke(item, "getCurrentUsesFloat")
    return tonumber(value)
end

function smoke.igniterMatches(tobacco, igniter)
    local _, required = invoke(tobacco, "getRequireInHandOrInventory")
    local _, module = invoke(tobacco, "getModule")
    local _, fullType = invoke(igniter, "getFullType")
    for index = 0, Support.nativeListSize(required) - 1 do
        local name = Support.nativeListGet(required, index)
        if type(name) == "string" then
            if not string.find(name, ".", 1, true) then name = (module or "Base") .. "." .. name end
            if name == fullType then return true end
        end
    end
    return false
end

function smoke.igniterReady(record, tobacco)
    return Carried.ownsItem(record, record.igniter) and (smoke.charge(record.igniter) or 0) > 0
        and smoke.igniterMatches(tobacco, record.igniter)
end

function smoke.cigaretteAction(record, cigarette)
    local pane, stock = ISInventoryPaneContextMenu, ISEatFoodAction
    if type(pane) ~= "table" or type(stock) ~= "table" or type(stock.new) ~= "function"
        or type(stock.start) ~= "function" or type(stock.complete) ~= "function" then
        return false, "smoke_native_unavailable"
    end
    if not smoke.igniterReady(record, cigarette) or not Carried.stage(record, cigarette) then
        return false, "smoke_inputs_changed"
    end
    local prior = pane.hasOpenFlame
    local forCompanion = function(actor, ...)
        if actor == record.actor then return false end
        if type(prior) == "function" then return prior(actor, ...) end
    end
    pane.hasOpenFlame = forCompanion
    local created, action = pcall(stock.new, stock, record.actor, cigarette, 1)
    if pane.hasOpenFlame == forCompanion then pane.hasOpenFlame = prior end
    if not created or not action then return false, "smoke_native_creation_failed" end

    local nativeValid = action.isValid
    action.carLighter = false
    action.getRequiredItem = function(self)
        if not record.lit and smoke.igniterReady(record, self.item) then return record.igniter end
    end
    action.isValid = function(self)
        if record.consumed then return true end
        return record.reason == nil and (record.lit or self:getRequiredItem() ~= nil)
            and self.item == cigarette and Carried.ownsItem(record, cigarette)
            and (type(nativeValid) ~= "function" or nativeValid(self) == true)
    end
    action.start = function(self)
        if record.lit then return end
        if not self:isValid() then record.reason = "smoke_inputs_changed" return end
        local before = smoke.charge(record.igniter)
        local begun = pcall(stock.start, self)
        local after = smoke.charge(record.igniter)
        record.lit = before ~= nil and after ~= nil and before - after > 0.00001
        if not begun or not record.lit then record.reason = "smoke_ignition_unverified" end
    end
    action.complete = function(self)
        if record.consumed then return true end
        if not record.lit or not self:isValid() then return false end
        local called, completed = pcall(stock.complete, self)
        local _, remaining = invoke(cigarette, "getContainer")
        record.consumed = remaining == nil
            and SC.GameplayUtil.containerContainsIdentity(record.inventory, cigarette) == false
        if not record.consumed then record.reason = "smoke_consumption_unverified" end
        return called and completed ~= false and record.consumed
    end
    action.stop = function(self)
        -- Stock stop resets the whole queue. Settle this action alone.
        for _, sound in ipairs({ self.eatAudio or 0, self.scrapeSound or 0 }) do
            if sound ~= 0 then invoke(record.actor, "stopOrTriggerSound", sound) end
        end
        invoke(cigarette, "setJobDelta", 0)
        if not record.consumed then record.reason = record.reason or "smoke_interrupted" end
        Carried.stopQueueAction(record, self)
    end
    record.phase = "smoking"
    return Carried.enqueue(record, action)
end

function smoke.packUses(pack)
    local _, uses = invoke(pack, "getCurrentUses")
    return tonumber(uses)
end

function smoke.extractAction(record, pack)
    local recipe = Support.craftRecipe("TakeACigarette")
    local _, inputs = invoke(recipe, "getInputs")
    local _, outputs = invoke(recipe, "getOutputs")
    local input, output = Support.nativeListGet(inputs, 0), Support.nativeListGet(outputs, 0)
    local _, accepted = invoke(input, "getPossibleInputItems")
    local _, products = invoke(output, "getPossibleResultItems")
    local _, inputType = invoke(Support.nativeListGet(accepted, 0), "getFullName")
    local product = Support.nativeListGet(products, 0)
    local _, outputType = invoke(product, "getFullName")
    local _, inputCount = invoke(input, "getIntAmount")
    local _, outputCount = invoke(output, "getIntAmount")
    local keepRead, keep = invoke(input, "isKeep")
    local destroyRead, destroy = invoke(input, "isDestroy")
    local _, io = invoke(recipe, "getIndexForIO", input)
    if Support.nativeListSize(inputs) ~= 1 or Support.nativeListSize(outputs) ~= 1
        or Support.nativeListSize(accepted) ~= 1 or Support.nativeListSize(products) ~= 1
        or inputType ~= "Base.CigarettePack" or outputType ~= "Base.CigaretteSingle"
        or tonumber(inputCount) ~= 1 or tonumber(outputCount) ~= 1
        or not keepRead or keep or not destroyRead or destroy or tonumber(io) == nil then
        return false, "smoke_pack_recipe_unavailable"
    end
    local weightRead, weight = invoke(product, "getActualWeight")
    if not weightRead then weightRead, weight = invoke(product, "getWeight") end
    local function outputFits()
        local capacityRead, free = invoke(record.inventory, "getFreeCapacity", record.actor)
        return not (weightRead and capacityRead and type(weight) == "number" and type(free) == "number" and free < weight)
    end
    if not outputFits() then return false, "smoke_inventory_full" end
    local before = smoke.packUses(pack)
    local pinned, containers = Support.newJavaList({ pack }), Support.newJavaList({ record.inventory })
    if not before or before < 1 or not pinned or not containers then return false, "smoke_pack_empty" end
    local manual = { [io] = pinned }
    local created, action = pcall(function()
        local logic = HandcraftLogic.new(record.actor, nil, nil)
        logic:setContainers(containers)
        logic:setRecipe(recipe)
        logic:setTargetVariableInputRatio(1)
        logic:setManualSelectInputs(true)
        logic:clearManualInputs()
        if not logic:setManualInputsFor(input, pinned) or not logic:canPerformCurrentRecipe() then return nil end
        return ISHandcraftAction:new(record.actor, recipe, containers, nil, nil, manual, nil, nil, 1, 0)
    end)
    if not created or not action or type(action.performRecipe) ~= "function" then
        return false, "smoke_pack_recipe_rejected"
    end
    local nativeValid, nativeEffect = action.isValid, action.performRecipe
    action.isValid = function(self)
        if record.extracted then return true end
        local actual = self.manualInputs and self.manualInputs[io]
        return record.reason == nil and outputFits() and Carried.ownsItem(record, pack)
            and smoke.packUses(pack) == before
            and smoke.igniterReady(record, pack) and Support.nativeListSize(actual) == 1
            and Support.nativeListGet(actual, 0) == pack and nativeValid(self) == true
    end
    action.performRecipe = function(self)
        if record.extracted then return true end
        if not self:isValid() then record.reason = "smoke_pack_inputs_changed" return false end
        local called, performed = pcall(nativeEffect, self)
        local items = Support.newJavaList({})
        local read = items and invoke(self.logic, "getCreatedOutputItems", items)
        local result = read and Support.nativeListSize(items) == 1 and Support.nativeListGet(items, 0) or nil
        local _, resultType = invoke(result, "getFullType")
        local remained = SC.GameplayUtil.containerContainsIdentity(record.inventory, pack)
        local after = remained == false and 0 or remained == true and smoke.packUses(pack) or nil
        if not called or performed == false or after ~= before - 1
            or resultType ~= "Base.CigaretteSingle" or not Carried.ownsItem(record, result) then
            record.reason = "smoke_pack_extraction_unverified"
            return false
        end
        record.extracted = result
        return true
    end
    action.stop = function(self)
        invoke(self, "clearItemsProgressBar", false)
        invoke(self, "stopSound")
        if not record.extracted then record.reason = record.reason or "smoke_pack_interrupted" end
        Carried.stopQueueAction(record, self)
    end
    record.phase = "extracting"
    return Carried.enqueue(record, action)
end

function smoke.snapshot(record)
    return { active = record and record.active == true or false,
        lit = record and record.lit == true or false, consumed = record and record.consumed == true or false,
        reason = record and record.reason or nil }
end

function Habit.startSmoke(actor, tobacco, igniter)
    if not actor or not SC.Actor or not SC.Actor.isCompanion or SC.Actor.isCompanion(actor) ~= true
        or type(ISTimedActionQueue) ~= "table" or type(ISTimedActionQueue.add) ~= "function" then
        return false, "smoke_native_unavailable"
    end
    local prior = smoke.records[actor]
    if prior and prior.active then return false, "smoke_already_active" end
    local beverage = drink.records[actor]
    if beverage and beverage.active then return false, "smoke_queue_busy" end
    local _, inventory = invoke(actor, "getInventory")
    local _, kind = invoke(tobacco, "getFullType")
    local _, tobaccoFavorite = invoke(tobacco, "isFavorite")
    local _, igniterFavorite = invoke(igniter, "isFavorite")
    if not inventory or tobaccoFavorite == true or igniterFavorite == true
        or (kind ~= "Base.CigaretteSingle" and kind ~= "Base.CigaretteRolled" and kind ~= "Base.CigarettePack") then
        return false, "smoke_supply_unavailable"
    end
    local record = { actor = actor, inventory = inventory, igniter = igniter, staged = {}, kind = "smoke",
        startedAt = context.now(), active = true }
    local queue = Carried.queue(record)
    if not queue or queue.current ~= nil or type(queue.queue) ~= "table" or #queue.queue ~= 0 then
        return false, "smoke_queue_busy"
    end
    smoke.records[actor] = record
    local started, reason
    if not smoke.igniterReady(record, tobacco) or not Carried.stage(record, igniter)
        or not Carried.stage(record, tobacco) then
        reason = "smoke_supply_unavailable"
    elseif kind == "Base.CigarettePack" then
        started, reason = smoke.extractAction(record, tobacco)
    else
        started, reason = smoke.cigaretteAction(record, tobacco)
    end
    if started then return true, "smoke_started" end
    record.reason = reason
    record.active = not Carried.restore(record)
    return false, reason
end

function Habit.smokeStatus(actor)
    local record = actor and smoke.records[actor]
    if not record or not record.active or context.tracked(actor, record) then return smoke.snapshot(record) end
    if record.phase == "extracting" and record.extracted and record.reason == nil then
        local started, reason = smoke.cigaretteAction(record, record.extracted)
        if started then return smoke.snapshot(record) end
        record.reason = reason
    end
    record.reason = record.reason or (record.consumed and "smoke_completed" or "smoke_interrupted")
    record.active = not Carried.restore(record)
    return smoke.snapshot(record)
end

function Habit.cancelSmoke(actor, reason)
    local record = actor and smoke.records[actor]
    if not record then return true, reason or "no_smoke_action", smoke.snapshot() end
    record.reason = record.reason or reason or "smoke_cancelled"
    if context.tracked(actor, record) and record.timedAction then
        local queue = Carried.queue(record)
        if not queue then return false, "smoke_cancel_pending", smoke.snapshot(record) end
        Carried.stopQueueAction(record, record.timedAction)
        if context.tracked(actor, record) then return false, "smoke_cancel_pending", smoke.snapshot(record) end
    end
    if not Carried.restore(record) then return false, "smoke_restore_pending", smoke.snapshot(record) end
    record.active = false
    smoke.records[actor] = nil
    return true, record.reason, smoke.snapshot(record)
end

local function habitRecipeAction(actor, recipe, containers, manual, surface)
    local created, action = pcall(function()
        local logic = HandcraftLogic.new(actor, nil, surface)
        logic:setContainers(containers)
        logic:setRecipe(recipe)
        logic:setTargetVariableInputRatio(1)
        logic:setManualSelectInputs(true)
        logic:clearManualInputs()
        for index, items in pairs(manual) do
            if not logic:setManualInputsFor(recipe:getIOForIndex(index), items) then return nil end
        end
        if logic:canPerformCurrentRecipe() ~= true then return nil end
        return ISHandcraftAction:new(actor, recipe, containers, surface, nil, manual, nil, nil, 1, 0)
    end)
    if created and action and type(action.performRecipe) == "function" then return action end
end

function Habit.tinAccepts(name, actor, item, tool)
    local _, inputs = invoke(Support.craftRecipe(name), "getInputs")
    for index = 0, math.min(2, Support.nativeListSize(inputs)) - 1 do
        local input = Support.nativeListGet(inputs, index)
        local _, keep = invoke(input, "isKeep")
        if keep == tool then
            local _, usable = invoke(input, "canUseItem", item, actor)
            return usable == true
        end
    end
    return false
end

-- Resolve the stock mapper for a preview. Only performRecipe creates the food used in a meal.
function Habit.tinOutputType(name, item)
    local _, outputs = invoke(Support.craftRecipe(name), "getOutputs")
    if Support.nativeListSize(outputs) ~= 1 then return nil end
    local _, mapper = invoke(Support.nativeListGet(outputs, 0), "getOutputMapper")
    local _, results = invoke(mapper, "getResultItems")
    local _, script = invoke(item, "getScriptItem")
    if script == nil then return nil end
    for index = 0, Support.nativeListSize(results) - 1 do
        local result = Support.nativeListGet(results, index)
        local _, pattern = invoke(mapper, "getPatternForResult", result)
        if Support.nativeListSize(pattern) == 1 and Support.nativeListGet(pattern, 0) == script then
            local _, fullType = invoke(result, "getFullName")
            return fullType
        end
    end
end

function Habit.tinRecipe(name, actor, item, tool)
    local recipe = Support.craftRecipe(name)
    local _, inputs = invoke(recipe, "getInputs")
    local count = tool and 2 or 1
    if Support.nativeListSize(inputs) ~= count then return nil end
    local manual = {}
    for index = 0, count - 1 do
        local input = Support.nativeListGet(inputs, index)
        local _, keep = invoke(input, "isKeep")
        local _, io = invoke(recipe, "getIndexForIO", input)
        local chosen = keep == true and tool or (keep == false and item)
        local _, usable = invoke(input, "canUseItem", chosen, actor)
        if not chosen or usable ~= true or type(io) ~= "number" or manual[io] then return nil end
        manual[io] = chosen
    end
    return recipe, manual
end

function Habit.tinSurface(actor)
    local ok, surface = pcall(function()
        return HandcraftLogic.new(actor, nil, nil):findCraftSurface(actor, 2)
    end)
    return ok and surface or nil
end

function Habit.startTin(record, name, tool, surface, valid)
    local recipe, selected = Habit.tinRecipe(name, record.actor, record.item, tool)
    if not recipe or not Carried.stage(record, record.item)
        or (tool and not Carried.stage(record, tool)) then return false, "tin_inputs_unavailable" end
    local containers, manual = Support.newJavaList({ record.inventory }), {}
    if not containers then return false, "tin_native_unavailable" end
    for io, item in pairs(selected) do
        manual[io] = Support.newJavaList({ item })
        if not manual[io] then return false, "tin_native_unavailable" end
    end
    local action = habitRecipeAction(record.actor, recipe, containers, manual, surface)
    if not action then return false, "tin_recipe_rejected" end
    local stockValid, stockEffect = action.isValid, action.performRecipe
    action.isValid = function(self)
        if not valid() or self.craftRecipe ~= recipe
            or (surface and Habit.tinSurface(record.actor) ~= surface) then return false end
        for io, item in pairs(selected) do
            local list = self.manualInputs and self.manualInputs[io]
            if Support.nativeListSize(list) ~= 1 or Support.nativeListGet(list, 0) ~= item
                or not Carried.rootOwns(record, item) then return false end
        end
        return stockValid(self) == true
    end
    action.performRecipe = function(self)
        if record.opened or not self:isValid() then return false end
        stockEffect(self)
        record.opened = not Carried.ownsItem(record, record.item)
        if record.opened then
            local output = Support.newJavaList()
            local read = output and invoke(self.logic, "getCreatedOutputItems", output)
            local item = read and Support.nativeListGet(output, 0)
            if item and Carried.ownsItem(record, item) then
                record.openedFood = item
                if record.onOpened then record.onOpened(item) end
            end
        end
        return record.opened
    end
    -- Stock stop clears the queue. Stop just this action as for the bottle opener.
    action.stop = function(self)
        invoke(self, "clearItemsProgressBar", false)
        invoke(self, "stopSound")
        Carried.stopQueueAction(record, self)
    end
    return Carried.enqueue(record, action)
end

drink.portableFluids = { Beer = true, Cider = true, Wine = true, Whiskey = true }
drink.openers = {
    OpenCanOfBeverage = { },
    OpenBottleOfBeer = { tool = "BOTTLE_OPENER" },
    OpenBottleOfWine = { tool = "CORKSCREW", output = "Base.Cork" },
}
drink.epsilon = 0.00001
drink.emptyRemainder = 0.00011

function drink.read(item)
    local fluidRead, fluid = invoke(item, "getFluidContainer")
    if not fluidRead or not fluid then return nil end
    local primaryRead, primary = invoke(fluid, "getPrimaryFluid")
    if not primaryRead or not primary then return nil end
    local _, name = invoke(primary, "getFluidTypeString")
    if not drink.portableFluids[name] then return nil end
    local _, capacity = invoke(fluid, "getCapacity")
    local _, amount = invoke(fluid, "getPrimaryFluidAmount")
    local _, pure = invoke(fluid, "isPureFluid", primary)
    local _, poisonous = invoke(fluid, "isPoisonous")
    local _, tainted = invoke(fluid, "isTainted")
    local _, open = invoke(fluid, "canPlayerEmpty")
    if type(capacity) ~= "number" or capacity > 3
        or type(amount) ~= "number" or amount <= drink.epsilon or pure ~= true
        or poisonous ~= false or tainted ~= false or type(open) ~= "boolean" then return nil end
    return fluid, amount, open, name
end

function drink.canReachMouth(actor)
    local inVehicle, vehicle = invoke(actor, "getVehicle")
    if not inVehicle or vehicle ~= nil then return false end
    local pane = ISInventoryPaneContextMenu
    if type(pane) ~= "table" or type(pane.getEatingMask) ~= "function" then return false end
    local read, mask = pcall(pane.getEatingMask, actor, false)
    return read and not mask
end

function Habit.canOpenMealTin(actor)
    return drink.canReachMouth(actor)
end

function drink.opener(record, item)
    local _, recipeName = invoke(item, "getOpeningRecipe")
    local _, fullType = invoke(item, "getFullType")
    if not recipeName and fullType == "Base.BeerCan" then recipeName = "OpenCanOfBeverage" end
    local spec = drink.openers[recipeName]
    if not spec then return nil end
    local recipe = Support.craftRecipe(recipeName)
    local _, inputs = invoke(recipe, "getInputs")
    local _, outputs = invoke(recipe, "getOutputs")
    local count = spec.tool and 2 or 1
    if Support.nativeListSize(inputs) ~= count or Support.nativeListSize(outputs) ~= (spec.output and 1 or 0)
        or not InputFlag or not InputFlag.Unseal then return nil end
    local productItem
    if spec.output then
        local product = Support.nativeListGet(outputs, 0)
        local _, candidates = invoke(product, "getPossibleResultItems")
        local _, name = invoke(Support.nativeListGet(candidates, 0), "getFullName")
        local _, quantity = invoke(product, "getIntAmount")
        if Support.nativeListSize(candidates) ~= 1 or quantity ~= 1 or name ~= spec.output then return nil end
        productItem = Support.nativeListGet(candidates, 0)
    end
    local bottleIndex, toolIndex
    for index = 0, count - 1 do
        local input = Support.nativeListGet(inputs, index)
        local _, keep = invoke(input, "isKeep")
        local _, destroy = invoke(input, "isDestroy")
        local _, quantity = invoke(input, "getIntAmount")
        local _, unseals = invoke(input, "hasFlag", InputFlag.Unseal)
        local _, io = invoke(recipe, "getIndexForIO", input)
        if keep ~= true or destroy ~= false or quantity ~= 1 or type(io) ~= "number" then return nil end
        if unseals == true then bottleIndex = io
        elseif unseals == false then toolIndex = io
        else return nil end
    end
    if bottleIndex == nil or (spec.tool and toolIndex == nil) then return nil end
    local tool
    if spec.tool then
        local tag = context.workTag(spec.tool)
        if not tag then return nil end
        local foundRead, found = invoke(record.inventory, "getFirstTagEvalRecurse", tag, function(candidate)
            local _, favorite = invoke(candidate, "isFavorite")
            return favorite ~= true and context.unbrokenItem(candidate) and Carried.ownsItem(record, candidate)
        end)
        if not foundRead or not found then return nil end
        tool = found
    end
    return recipe, bottleIndex, toolIndex, tool, productItem
end

function Habit.canOpenHabitDrink(actor, item, allowUnstaged)
    local _, inventory = invoke(actor, "getInventory")
    local _, favorite = invoke(item, "isFavorite")
    local record = { actor = actor, inventory = inventory }
    if not inventory or favorite == true or (allowUnstaged ~= true and not Carried.ownsItem(record, item)) then
        return false
    end
    local fluid, _, open, name = drink.read(item)
    if not fluid or (not open and not drink.opener(record, item)) then return false end
    return true, name
end

function drink.openAction(record)
    local recipe, bottleIndex, toolIndex, tool, output = drink.opener(record, record.item)
    if not recipe or (tool and not Carried.stage(record, tool)) then return false, "drink_opener_unavailable" end
    local weightRead, outputWeight = invoke(output, "getActualWeight")
    if not weightRead then weightRead, outputWeight = invoke(output, "getWeight") end
    local function outputFits()
        if not output then return true end
        local capacityRead, free = invoke(record.inventory, "getFreeCapacity", record.actor)
        return not (weightRead and capacityRead and type(outputWeight) == "number"
            and type(free) == "number" and free < outputWeight)
    end
    if not outputFits() then return false, "drink_inventory_full" end
    local containers = Support.newJavaList({ record.inventory })
    local bottleList, toolList = Support.newJavaList({ record.item }), tool and Support.newJavaList({ tool })
    if not containers or not bottleList or (tool and not toolList) then return false, "drink_open_native_unavailable" end
    local manual = { [bottleIndex] = bottleList }
    if toolIndex then manual[toolIndex] = toolList end
    local action = habitRecipeAction(record.actor, recipe, containers, manual)
    if not action then return false, "drink_open_native_rejected" end

    local stockValid, stockEffect = action.isValid, action.performRecipe
    action.isValid = function(self)
        if record.opened then return true end
        local fluid, amount, open = drink.read(record.item)
        if record.reason or fluid ~= record.fluid or open ~= false or not outputFits()
            or math.abs(record.remaining - amount) > drink.epsilon
            or not drink.canReachMouth(record.actor) or self.craftRecipe ~= recipe then return false end
        for index, list in pairs(manual) do
            local actual = self.manualInputs and self.manualInputs[index]
            local entry = Support.nativeListGet(list, 0)
            if Support.nativeListSize(actual) ~= 1 or Support.nativeListGet(actual, 0) ~= entry
                or not Carried.ownsItem(record, entry) then return false end
        end
        return stockValid(self) == true
    end
    action.performRecipe = function(self)
        if record.opened then return true end
        if not self:isValid() then record.reason = record.reason or "drink_open_inputs_changed" return false end
        local called, performed = pcall(stockEffect, self)
        local fluid, amount, open = drink.read(record.item)
        record.opened = called and performed ~= false and fluid == record.fluid and open
            and math.abs(record.remaining - amount) <= drink.epsilon
            and Carried.ownsItem(record, record.item)
        if not record.opened then record.reason = "drink_open_unverified" end
        return record.opened == true
    end
    action.stop = function(self)
        invoke(self, "clearItemsProgressBar", false)
        invoke(self, "stopSound")
        record.reason = record.reason or "drink_open_interrupted"
        Carried.stopQueueAction(record, self)
    end
    record.phase = "opening"
    return Carried.enqueue(record, action)
end

function drink.action(record)
    local stock = ISDrinkFluidAction
    if type(stock) ~= "table" or type(stock.new) ~= "function"
        or type(stock.complete) ~= "function" then return false, "drink_native_unavailable" end
    local fluid, amount, open = drink.read(record.item)
    if fluid ~= record.fluid or not open or math.abs(record.remaining - amount) > drink.epsilon
        or not Carried.ownsItem(record, record.item) or not drink.canReachMouth(record.actor) then
        return false, "drink_inputs_changed"
    end
    local created, action = pcall(stock.new, stock, record.actor, record.item, record.targetLiters / amount)
    if not created or not action then return false, "drink_native_creation_failed" end
    local stockValid = action.isValid
    action.isValid = function(self)
        if record.reason then return false end
        if record.consumedLiters + drink.epsilon >= record.targetLiters then return true end
        local current, remaining, canDrink = drink.read(record.item)
        return self.item == record.item and self.fluidContainer == record.fluid
            and current == record.fluid and canDrink and math.abs(record.remaining - remaining) <= drink.epsilon
            and Carried.ownsItem(record, record.item) and drink.canReachMouth(record.actor)
            and stockValid(self) == true
    end
    action.updateEat = function(self, progress)
        progress = tonumber(progress) or 0
        if progress ~= progress then return end
        progress = math.max(0, math.min(1, progress))
        if progress <= record.progress or record.consumedLiters + drink.epsilon >= record.targetLiters then return end
        local sip = record.targetLiters * progress - record.consumedLiters
        if sip <= drink.epsilon then return end
        if not self:isValid() then record.reason = record.reason or "drink_inputs_changed" return end
        -- B42 snaps getAmount/getFilledRatio to full within 1 mL of capacity.
        -- The stock animation uses our verified cumulative volume; the native
        -- effect still takes a fraction of the game's rounded denominator.
        local amountRead, stockAmount = invoke(record.fluid, "getAmount")
        if not amountRead or type(stockAmount) ~= "number" or stockAmount <= 0 then
            record.reason = "drink_consumption_unverified"
            return
        end
        local called, applied = invoke(record.actor, "DrinkFluid", self.item,
            math.min(1, sip / stockAmount), self.useUtensil == true)
        local read, remaining = invoke(record.fluid, "getPrimaryFluidAmount")
        local debit = read and type(remaining) == "number" and record.remaining - remaining or nil
        if debit and debit > 0 then
            record.consumedLiters = record.consumedLiters + debit
            record.remaining = remaining
            invoke(self.item, "syncItemFields")
        end
        record.progress = progress
        if not called or applied ~= true or not debit or debit <= 0
            or record.consumedLiters > record.targetLiters + drink.epsilon then
            record.reason = "drink_consumption_unverified"
        end
    end
    action.complete = function(self)
        if record.completed then return true end
        if not self:isValid() then return false end
        local called, completed = pcall(stock.complete, self)
        record.completed = called and completed ~= false and not record.reason
            and record.consumedLiters + drink.epsilon >= record.targetLiters
        if not record.completed then record.reason = record.reason or "drink_consumption_unverified" end
        return record.completed == true
    end
    action.stop = function(self)
        if self.eatAudio and self.eatAudio ~= 0 then invoke(record.actor, "stopOrTriggerSound", self.eatAudio) end
        invoke(record.item, "setJobDelta", 0)
        if not record.completed then record.reason = record.reason or "drink_interrupted" end
        Carried.stopQueueAction(record, self)
    end
    record.phase = "drinking"
    return Carried.enqueue(record, action)
end

function drink.snapshot(record)
    local liters = record and record.consumedLiters or 0
    return { active = record and record.active == true or false, consumed = liters > drink.epsilon,
        consumedLiters = liters, reason = record and record.reason or nil }
end

function Habit.startHabitDrink(actor, item, capLiters)
    if not actor or not SC.Actor or not SC.Actor.isCompanion or SC.Actor.isCompanion(actor) ~= true
        or type(ISTimedActionQueue) ~= "table" or type(ISTimedActionQueue.add) ~= "function" then
        return false, "drink_native_unavailable"
    end
    local prior = drink.records[actor]
    if prior and prior.active then return false, "drink_already_active" end
    local tobacco = smoke.records[actor]
    if tobacco and tobacco.active then return false, "drink_queue_busy" end
    local _, inventory = invoke(actor, "getInventory")
    local _, favorite = invoke(item, "isFavorite")
    local fluid, amount, open = drink.read(item)
    local cap = tonumber(capLiters)
    if not inventory or favorite == true or not fluid or not cap or cap ~= cap or cap == math.huge or cap <= drink.epsilon
        or not drink.canReachMouth(actor) then return false, "drink_supply_unavailable" end
    local target = math.min(cap, amount)
    -- Native discards a residual below 0.1 mL. Leave that residual intact
    -- when the requested serving does not include the whole bottle.
    if target < amount and amount - target < drink.emptyRemainder then
        target = amount - drink.emptyRemainder
    end
    if target <= drink.epsilon then return false, "drink_supply_unavailable" end
    local record = { actor = actor, inventory = inventory, item = item, fluid = fluid,
        staged = {}, kind = "drink", active = true, startedAt = context.now(), consumedLiters = 0,
        targetLiters = target, remaining = amount, progress = 0 }
    local queue = Carried.queue(record)
    if not queue or queue.current ~= nil or type(queue.queue) ~= "table" or #queue.queue ~= 0 then
        return false, "drink_queue_busy"
    end
    drink.records[actor] = record
    local started, reason
    if not Carried.stage(record, item) then reason = "drink_supply_unavailable"
    elseif open then started, reason = drink.action(record)
    else started, reason = drink.openAction(record) end
    if started then return true, "drink_started" end
    record.reason = reason
    record.active = not Carried.restore(record)
    return false, reason
end

function Habit.habitDrinkStatus(actor)
    local record = actor and drink.records[actor]
    if not record or not record.active or context.tracked(actor, record) then return drink.snapshot(record) end
    if record.phase == "opening" and record.opened and not record.reason then
        local started, reason = drink.action(record)
        if started then return drink.snapshot(record) end
        record.reason = reason
    end
    record.reason = record.reason or (record.completed and "drink_completed" or "drink_interrupted")
    record.active = not Carried.restore(record)
    return drink.snapshot(record)
end

function Habit.cancelHabitDrink(actor, reason)
    local record = actor and drink.records[actor]
    if not record then return true, reason or "no_drink_action", drink.snapshot() end
    record.reason = record.reason or reason or "drink_cancelled"
    if context.tracked(actor, record) and record.timedAction then
        if not Carried.queue(record) then return false, "drink_cancel_pending", drink.snapshot(record) end
        Carried.stopQueueAction(record, record.timedAction)
        if context.tracked(actor, record) then return false, "drink_cancel_pending", drink.snapshot(record) end
    end
    if not Carried.restore(record) then return false, "drink_restore_pending", drink.snapshot(record) end
    record.active = false
    drink.records[actor] = nil
    return true, record.reason, drink.snapshot(record)
end

function Habit.activity(actor)
    local tobacco = smoke.records[actor]
    if tobacco and tobacco.active and context.tracked(actor, tobacco) then
        return "active", "smoke", "smoke", tobacco.startedAt
    end
    local booze = drink.records[actor]
    if booze and booze.active and context.tracked(actor, booze) then
        return "active", "drink_habit", "drink_habit", booze.startedAt
    end
    return "none"
end

function Habit.retireActor(actor)
    SC.Call.checked("native-actions", "retire-smoke", Habit.cancelSmoke, actor, "actor_released")
    smoke.records[actor] = nil
    SC.Call.checked("native-actions", "retire-drink", Habit.cancelHabitDrink, actor, "actor_released")
    drink.records[actor] = nil
end

return Habit
