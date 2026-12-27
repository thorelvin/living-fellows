-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local native = SC.NativeHabitActions
local actor, player = {}, {}
local function newContainer()
    local value = {}
    function value:contains(item)
        for _, entry in ipairs(self) do if entry == item then return true end end
        return false
    end
    function value:Remove(item)
        for index, entry in ipairs(self) do
            if entry == item then
                table.remove(self, index)
                item.container = nil
                return true
            end
        end
        return false
    end
    function value:AddItem(item)
        self[#self + 1], item.container = item, self
        return item
    end
    function value:getContainingItem() return self.bag end
    function value:getFreeCapacity() return 1 end
    return value
end
local inventory, bag, shelf = newContainer(), newContainer(), newContainer()
function actor:getInventory() return inventory end
function actor:getVehicle() return self.vehicle end
local function item(kind, source)
    local value = { kind = "Base." .. kind }
    function value:getFullType() return self.kind end
    function value:getContainer() return self.container end
    function value:getOpeningRecipe() return self.recipe end
    function value:getFluidContainer() return self.fluid end
    function value:setJobDelta(progress) self.progress = progress end
    return (source or inventory):AddItem(value)
end
bag.bag = item("Schoolbag")
local function beverage(kind, name, opened, source)
    local value = item(kind, source)
    local fluid = { amount = 0.3, open = opened, name = name }
    function fluid:getPrimaryFluid()
        return { getFluidTypeString = function() return self.name end }
    end
    function fluid:getAmount()
        return self.amount > 0.299 and 0.3 or self.amount
    end
    function fluid:getPrimaryFluidAmount() return self.amount - (self.mixed or 0) end
    function fluid:isPureFluid(primary)
        return primary:getFluidTypeString() == self.name and not self.mixed
    end
    function fluid:getCapacity() return 0.3 end
    function fluid:isPoisonous() return self.poisoned == true end
    function fluid:isTainted() return self.tainted == true end
    function fluid:canPlayerEmpty() return self.open end
    value.fluid = fluid
    return value
end
SC.Actor = { isCompanion = function(value) return value == actor end }
SC.GameplayUtil = { containerContainsIdentity = function(source, entry) return source:contains(entry) end }
SC.provideRole("verifiedTransfer", "WorkTransport")
SC.WorkTransport = { transferVerified = function(source, target, entry)
    return source:Remove(entry) and target:AddItem(entry) ~= nil
end }
local queue = { queue = {} }
function queue:removeFromQueue(entry)
    if self.queue[1] == entry then table.remove(self.queue, 1) end
end
function queue:onCompleted(entry)
    self:removeFromQueue(entry)
    self.current = self.queue[1]
end
ISTimedActionQueue = {
    getTimedActionQueue = function(value) assert(value == actor) return queue end,
    add = function(action)
        queue.current, queue.queue[1] = action, action
        action.action = {}
    end,
}
ISInventoryPaneContextMenu = { getEatingMask = function(value, remove)
    assert(value == actor and remove == false)
    return value.mask
end }
local function near(a, b) return math.abs(a - b) < 0.00001 end
local effects = 0
function actor:DrinkFluid(value, fraction)
    assert(inventory:contains(value))
    local fluid = value:getFluidContainer()
    fluid.amount = fluid.amount - fluid:getAmount() * fraction
    if fluid.amount < 0.0001 then fluid.amount = 0 end
    effects = effects + 1
    return true
end
ISDrinkFluidAction = {
    new = function(_, character, value, percentage)
        return { character = character, item = value, fluidContainer = value.fluid,
            target = value.fluid.amount * percentage, initial = value.fluid.amount,
            isValidStart = function() return true end,
            isValid = function(self) return inventory:contains(self.item) and self.fluidContainer.amount > 0 end,
            forceStop = function() end,
        }
    end,
    complete = function(self) self:updateEat(1) return true end,
}

local whiskey = beverage("Whiskey", "Whiskey", true, bag)
assert(not SC_TEST_NATIVE_STARTERS.startHabitDrink(player, whiskey, 0.04))
assert(not SC_TEST_NATIVE_STARTERS.startHabitDrink(actor, whiskey, 0/0))
actor.mask = true
assert(not SC_TEST_NATIVE_STARTERS.startHabitDrink(actor, whiskey, 0.04) and bag:contains(whiskey),
    "a restrictive mask is preserved")
actor.mask, actor.vehicle = nil, {}
assert(not SC_TEST_NATIVE_STARTERS.startHabitDrink(actor, whiskey, 0.04), "no drinking in a vehicle")
actor.vehicle = nil
whiskey.fluid.mixed = 0.02
assert(not SC_TEST_NATIVE_STARTERS.startHabitDrink(actor, whiskey, 0.04), "no mixed beverage")
whiskey.fluid.mixed, whiskey.fluid.poisoned = nil, true
assert(not SC_TEST_NATIVE_STARTERS.startHabitDrink(actor, whiskey, 0.04), "no poisonous beverage")
whiskey.fluid.poisoned, whiskey.fluid.tainted = nil, true
assert(not SC_TEST_NATIVE_STARTERS.startHabitDrink(actor, whiskey, 0.04), "no tainted beverage")
whiskey.fluid.tainted = nil
local disinf = beverage("Disinfectant", "Alcohol", true)
assert(not SC_TEST_NATIVE_STARTERS.startHabitDrink(actor, disinf, 0.04), "industrial alcohol is not a beverage")
local shared = beverage("BeerBottle", "Beer", true, shelf)
local sharedAllowed, sharedName = native.canOpenHabitDrink(actor, shared, true)
assert(not native.canOpenHabitDrink(actor, shared) and sharedAllowed and sharedName == "Beer"
    and not SC_TEST_NATIVE_STARTERS.startHabitDrink(actor, shared, 0.04) and shelf:contains(shared),
    "shelf preview is read-only, actual execution accepts only carried drinks")

assert(SC_TEST_NATIVE_STARTERS.startHabitDrink(actor, whiskey, 0.04), "known pure beverage enters the real timed action")
local action = queue.current
action:updateEat(0.01)
assert(near(whiskey.fluid:getAmount(), 0.3) and near(native.habitDrinkStatus(actor).consumedLiters, 0.0004)
    and action:isValid(), "full-bottle rounding neither hides the native sip nor misclassifies it as a mixture")
action:updateEat(0.02)
assert(near(whiskey.fluid:getAmount(), 0.3) and near(native.habitDrinkStatus(actor).consumedLiters, 0.0008),
    "a second sip under the one-milliliter rounding floor applies only the incremental dose")
action:updateEat(0.5)
action:updateEat(0.25)
assert(effects == 3 and near(whiskey.fluid.amount, 0.28), "native sips are monotonic and capped by progress")
local unrelated = {}
queue.queue[2] = unrelated
local cancelled, why, receipt = native.cancelHabitDrink(actor, "fixture_interrupted")
assert(cancelled and why == "fixture_interrupted" and receipt.consumed and near(receipt.consumedLiters, 0.02)
    and not receipt.active and bag:contains(whiskey) and queue.current == unrelated,
    "partial consumption is receipted while the original bag and unrelated queued action are retained")
assert(not action:complete() and near(whiskey.fluid.amount, 0.28), "late completion cannot consume after cancellation")
queue:onCompleted(unrelated)
assert(SC_TEST_NATIVE_STARTERS.startHabitDrink(actor, whiskey, 0.04))
action = queue.current
action:updateEat(9)
assert(action:complete() and action:complete(), "stock completion is idempotent after cap is reached")
queue:onCompleted(action)
receipt = native.habitDrinkStatus(actor)
assert(not receipt.active and receipt.reason == "drink_completed" and near(receipt.consumedLiters, 0.04)
    and near(whiskey.fluid.amount, 0.24), "actual fluid removed is the requested capped volume")

assert(SC_TEST_NATIVE_STARTERS.startHabitDrink(actor, whiskey, 0.04))
action = queue.current
whiskey.fluid.amount = 0.23
action:updateEat(0.5)
queue:onCompleted(action)
receipt = native.habitDrinkStatus(actor)
assert(not receipt.active and not receipt.consumed and near(whiskey.fluid.amount, 0.23),
    "external transfer aborts the action without crediting someone else's debit")

local almostEmpty = beverage("Whiskey", "Whiskey", true)
almostEmpty.fluid.amount = 0.04005
assert(SC_TEST_NATIVE_STARTERS.startHabitDrink(actor, almostEmpty, 0.04))
action = queue.current
assert(action:complete())
queue:onCompleted(action)
receipt = native.habitDrinkStatus(actor)
assert(receipt.consumedLiters < 0.04 and near(almostEmpty.fluid.amount, 0.00011),
    "the native empty-container threshold cannot overspend a smaller serving cap")
assert(SC_TEST_NATIVE_STARTERS.startHabitDrink(actor, almostEmpty, 0.04))
action = queue.current
assert(action:complete())
queue:onCompleted(action)
receipt = native.habitDrinkStatus(actor)
assert(near(receipt.consumedLiters, 0.00011) and almostEmpty.fluid.amount == 0,
    "an intentionally complete serving can drink the entire native residual")
InputFlag = { Unseal = {} }
local sealedInput = {
    isKeep = function() return true end, isDestroy = function() return false end,
    getIntAmount = function() return 1 end, hasFlag = function(_, flag) return flag == InputFlag.Unseal end,
}
local recipe = { getInputs = function() return { sealedInput } end, getOutputs = function() return {} end,
    getIndexForIO = function(_, entry) assert(entry == sealedInput) return 0 end,
    getIOForIndex = function(_, index) assert(index == 0) return sealedInput end,
}
function getScriptManager()
    return { getCraftRecipe = function(_, name) if name == "OpenCanOfBeverage" then return recipe end end }
end
ArrayList = { new = function()
    return { add = function(self, entry) self[#self + 1] = entry end }
end }
local can, untouched = beverage("BeerCan", "Beer", false, bag), beverage("BeerCan", "Beer", false)
local bottle = beverage("BeerBottle", "Beer", false)
bottle.recipe = "OpenBottleOfBeer"
assert(not native.canOpenHabitDrink(actor, bottle), "sealed bottles require the stock opening recipe and tool")
HandcraftLogic = { new = function()
    local function noop() end
    return { setContainers = noop, setRecipe = noop, setTargetVariableInputRatio = noop,
        setManualSelectInputs = noop, clearManualInputs = noop,
        setManualInputsFor = function(_, input, values) return input == sealedInput and values[1] == can end,
        canPerformCurrentRecipe = function() return true end }
end }
local opened = 0
ISHandcraftAction = { new = function(_, character, stockRecipe, _, _, _, manual)
    assert(character == actor and stockRecipe == recipe and manual[0][1] == can)
    return { character = actor, craftRecipe = recipe, manualInputs = manual,
        isValid = function() return true end, forceStop = function() end,
        performRecipe = function() can.fluid.open = true opened = opened + 1 end,
    }
end }
assert(native.canOpenHabitDrink(actor, can) and SC_TEST_NATIVE_STARTERS.startHabitDrink(actor, can, 0.08))
action = queue.current
assert(action:performRecipe() and action:performRecipe() and can.fluid.open and not untouched.fluid.open
    and near(can.fluid.amount, 0.3) and opened == 1, "only the selected native can is opened once")
queue:onCompleted(action)
receipt = native.habitDrinkStatus(actor)
assert(receipt.active and not receipt.consumed and queue.current.item == can,
    "stock drinking is a separate owned phase on the opened item")
action = queue.current
assert(action:complete())
queue:onCompleted(action)
receipt = native.habitDrinkStatus(actor)
assert(receipt.consumed and near(receipt.consumedLiters, 0.08) and bag:contains(can),
    "the exact opened can is returned to the bag with the stock debit")
local keeper = {
    isKeep = sealedInput.isKeep, isDestroy = sealedInput.isDestroy,
    getIntAmount = sealedInput.getIntAmount, hasFlag = function() return false end,
}
local corkOutput = {
    getIntAmount = sealedInput.getIntAmount,
    getPossibleResultItems = function()
        return { { getFullName = function() return "Base.Cork" end, getWeight = function() return 0.01 end } }
    end,
}
local wineRecipe = { getInputs = function() return { keeper, sealedInput } end,
    getOutputs = function() return { corkOutput } end,
    getIndexForIO = function(_, input) return input == keeper and 0 or 1 end,
    getIOForIndex = function(_, index) return index == 0 and keeper or sealedInput end }
local oldScriptManager = getScriptManager
function getScriptManager()
    local manager = oldScriptManager()
    local oldRecipe = manager.getCraftRecipe
    function manager:getCraftRecipe(name)
        if name == "OpenBottleOfWine" then return wineRecipe end
        return oldRecipe(self, name)
    end
    return manager
end
local wine = beverage("Wine", "Wine", false, bag)
wine.recipe = "OpenBottleOfWine"
ItemTag = { CORKSCREW = {} }
local tool
function inventory:getFirstTagEvalRecurse(tag, accept)
    assert(tag == ItemTag.CORKSCREW)
    if tool and accept(tool) then return tool end
end
assert(not native.canOpenHabitDrink(actor, wine), "wine preview fails without a carried opener")
tool = item("Corkscrew", bag)
assert(native.canOpenHabitDrink(actor, wine), "wine preview recognizes a real nested corkscrew")
HandcraftLogic = { new = function()
    local function noop() end
    return { setContainers = noop, setRecipe = noop, setTargetVariableInputRatio = noop,
        setManualSelectInputs = noop, clearManualInputs = noop,
        setManualInputsFor = function(_, input, values)
            return (input == keeper and values[1] == tool) or (input == sealedInput and values[1] == wine)
        end,
        canPerformCurrentRecipe = function() return true end }
end }
ISHandcraftAction = { new = function(_, character, stockRecipe, _, _, _, manual)
    assert(character == actor and stockRecipe == wineRecipe and manual[0][1] == tool and manual[1][1] == wine)
    return { character = actor, craftRecipe = wineRecipe, manualInputs = manual,
        isValid = function() return true end, forceStop = function() end,
        performRecipe = function() wine.fluid.open = true end,
    }
end }
assert(SC_TEST_NATIVE_STARTERS.startHabitDrink(actor, wine, 0.04) and inventory:contains(tool))
action = queue.current
assert(action:performRecipe() and wine.fluid.open)
queue:onCompleted(action)
assert(native.habitDrinkStatus(actor).active)
cancelled, _, receipt = native.cancelHabitDrink(actor, "fixture_opening_complete")
assert(cancelled and wine.fluid.open and bag:contains(wine) and bag:contains(tool) and not receipt.consumed,
    "interruption after opening leaves the native seal removed and restores the exact reusable tool")

-- Meal tins: the stock recipe opens exactly the chosen tin, and only while
-- the companion's own check still agrees.
local function tinInput(keep, accepts)
    return { isKeep = function() return keep end, canUseItem = function(_, value) return accepts(value) end }
end
local canOpener = item("P38", bag)
local toolInput = tinInput(true, function(value) return value == canOpener end)
local foodInput = tinInput(false, function(value) return value.kind == "Base.TinnedBeans" end)
local beanScript, cornScript = {}, {}
local beanResult = { getFullName = function() return "Base.OpenBeans" end }
local cornResult = { getFullName = function() return "Base.CannedCornOpen" end }
local mapper = {
    getResultItems = function() return { cornResult, beanResult } end,
    getPatternForResult = function(_, result)
        return { result == beanResult and beanScript or cornScript }
    end,
}
local tinRecipe = { getInputs = function() return { toolInput, foodInput } end,
    getOutputs = function() return { { getOutputMapper = function() return mapper end } } end,
    getIndexForIO = function(_, input) return input == toolInput and 0 or 1 end,
    getIOForIndex = function(_, index) return index == 0 and toolInput or foodInput end }
function getScriptManager()
    return { getCraftRecipe = function(_, name) if name == "OpenCannedFood" then return tinRecipe end end }
end
HandcraftLogic = { new = function()
    local function noop() end
    return { setContainers = noop, setRecipe = noop, setTargetVariableInputRatio = noop,
        setManualSelectInputs = noop, clearManualInputs = noop,
        setManualInputsFor = function(_, input, values)
            return input == toolInput and values[1] == canOpener or input == foodInput and values[1] ~= canOpener
        end,
        canPerformCurrentRecipe = function() return true end }
end }
local tinEffects = 0
ISHandcraftAction = { new = function(_, character, stockRecipe, _, _, _, manual)
    assert(character == actor and stockRecipe == tinRecipe and manual[0][1] == canOpener)
    local created = {}
    return { character = actor, craftRecipe = stockRecipe, manualInputs = manual,
        logic = { getCreatedOutputItems = function(_, output) output:add(created[1]) end },
        isValid = function() return true end, forceStop = function() end,
        performRecipe = function()
            tinEffects = tinEffects + 1
            inventory:Remove(manual[1][1])
            created[1] = item("OpenBeans")
        end,
    }
end }
local actions = SC.NativeActions
local allowed = true
local function openTin(value)
    local meal = { item = value }
    local started, reason = actions.openMealTin(actor, meal, "OpenCannedFood", canOpener, nil,
        function() return allowed and not meal.cancelled end)
    return started, reason, meal
end
local beans, spare = item("TinnedBeans", bag), item("TinnedBeans")
function beans:getScriptItem() return beanScript end
assert(SC.NativeHabitActions.tinOutputType("OpenCannedFood", beans) == "Base.OpenBeans"
    and SC.NativeHabitActions.tinOutputType("OpenCannedFood", spare) == nil,
    "the Chef preview resolves the exact native mapper pattern without taking the first result")
local started, reason, meal = openTin(beans)
assert(started, reason)
assert(inventory:contains(beans) and inventory:contains(canOpener) and select(2, actions.needsStatus(actor)) == "open_tin",
    "the tin and the opener are in hand while the tin is opened")
action = queue.current
allowed = false
assert(action:performRecipe() == false and tinEffects == 0 and inventory:contains(beans),
    "a tin stays sealed when the companion's check says no at the last moment")
allowed = true
action.manualInputs[1][1] = spare
assert(action:performRecipe() == false and tinEffects == 0 and inventory:contains(spare),
    "another tin put into the action is never opened")
action.manualInputs[1][1] = beans
assert(actions.cancelNeeds(actor, "fixture_order") and meal.cancelled and meal.finished == false,
    "a cancelled opening is marked cancelled and unfinished")
assert(bag:contains(beans) and bag:contains(canOpener) and #queue.queue == 0,
    "a cancelled opening puts the tin and the opener back in the bag")
inventory:AddItem(bag:Remove(beans) and beans)
inventory:AddItem(bag:Remove(canOpener) and canOpener)
assert(action:performRecipe() == false and tinEffects == 0,
    "a late stock callback can't open the tin after the opening was cancelled")
started, reason, meal = openTin(beans)
assert(started, reason)
action = queue.current
assert(action:performRecipe() == true and action:performRecipe() == false and tinEffects == 1,
    "the stock recipe opens the tin once")
queue:onCompleted(action)
assert(actions.finishNeeds(actor) and meal.finished == true and meal.openedFood
    and meal.openedFood.kind == "Base.OpenBeans" and inventory:contains(canOpener),
    "the finished opening names the opened food and keeps the opener")
print("native drink habit action checks passed")
