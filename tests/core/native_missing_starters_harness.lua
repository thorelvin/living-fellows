-- SPDX-License-Identifier: MIT
-- K0 call order. Only the engine-facing boundaries are doubles. Every row
-- calls the real LF starter and asserts its queue or effect postcondition.
local SC = LivingFellows
local Native = SC.NativeActions
local stockInventoryTransfer = ISInventoryTransferAction
assert(type(stockInventoryTransfer.perform) == "function" and stockInventoryTransfer.complete == nil,
    "Build 42.23 stock inventory transfer commits in perform without a complete callback")
local rows, calls
rows = { "starter\tcase\tordered_calls" }
local names = setmetatable({}, { __mode = "k" })

local function named(value, name)
    names[value] = name
    return value
end

local function call(name, ...)
    local parts = { name }
    for index = 1, select("#", ...) do
        local value = select(index, ...)
        if type(value) == "table" then
            value = assert(names[value], "unlabelled value passed to " .. name)
        end
        parts[#parts + 1] = tostring(value)
    end
    calls[#calls + 1] = table.concat(parts, " ")
end

local function case(starter, scenario, exercise)
    calls = {}
    exercise()
    assert(#calls > 1, starter .. " did not trace a native boundary")
    rows[#rows + 1] = table.concat({ starter, scenario, table.concat(calls, " > ") }, "\t")
end

local function container(name)
    local result = named({ items = {} }, name)
    function result:AddItem(item)
        call(name .. ".add", item)
        assert(not item.container)
        self.items[item], item.container = true, self
        return item
    end
    function result:Remove(item)
        call(name .. ".remove", item)
        assert(self.items[item] and item.container == self)
        self.items[item], item.container = nil, nil
        return true
    end
    function result:contains(item) return self.items[item] == true end
    function result:isLockedToCharacter() return false end
    function result:hasRoomFor(actor, item)
        call(name .. ".hasRoom", actor, item)
        return true
    end
    return result
end

local function item(name, source)
    local result = named({ container = source }, name)
    source.items[result] = true
    function result:getContainer() return self.container end
    function result:getFluidContainer() return self.fluid end
    return result
end

local function fluid(name, owner, amount)
    local result = named({ owner = owner, amount = amount }, name)
    function result:getAmount() return self.amount end
    function result:adjustAmount(nextAmount)
        call(name .. ".adjust", nextAmount)
        self.amount = nextAmount
    end
    owner.fluid = result
    return result
end

local function actor()
    local result = named({ root = container("pack"), characterActions = {} }, "companion")
    result.previousPrimary = item("old-primary", result.root)
    result.previousSecondary = item("old-secondary", result.root)
    result.primary, result.secondary = result.previousPrimary, result.previousSecondary
    function result:getInventory() return self.root end
    function result:getPrimaryHandItem() return self.primary end
    function result:getSecondaryHandItem() return self.secondary end
    function result:setPrimaryHandItem(value)
        call("hands.primary", value)
        self.primary = value
    end
    function result:setSecondaryHandItem(value)
        call("hands.secondary", value)
        self.secondary = value
    end
    function result:isDead() return false end
    function result:isTimedActionInstant() return false end
    function result:getPlayerNum() return 3 end
    function result:getCharacterActions() return self.characterActions end
    function result.characterActions:add(action) self[action] = true end
    function result.characterActions:remove(action) if action then self[action] = nil end end
    function result.characterActions:contains(action) return self[action] == true end
    return result
end

local originalAdd = ISTimedActionQueue.add
ISTimedActionQueue.add = function(action)
    call("queue.add", action.Type)
    return originalAdd(action)
end

local originalPerform = ISBaseTimedAction.perform
function ISBaseTimedAction:perform()
    call("queue.perform", self.Type)
    return originalPerform(self)
end

local originalStop = ISBaseTimedAction.forceStop
function ISBaseTimedAction:forceStop()
    call("native.forceStop", self.Type)
    return originalStop(self)
end

local originalModels = ISBaseTimedAction.setOverrideHandModels
function ISBaseTimedAction:setOverrideHandModels(primary, secondary)
    call("animation.hands", primary, secondary)
    return originalModels(self, primary, secondary)
end

local function timed(className, initialize)
    local class = ISBaseTimedAction:derive(className)
    function class:new(subject, ...)
        call(className .. ".new", subject, ...)
        local instance = ISBaseTimedAction.new(self, subject)
        if initialize then initialize(instance, ...) end
        return instance
    end
    function class:isValid()
        call(className .. ".isValid")
        return true
    end
    function class:start() call(className .. ".start") end
    function class:complete()
        call(className .. ".complete")
        return true
    end
    return class
end

local function work(subject, kind, accepted, reason)
    call("starter.return", accepted, reason)
    assert(accepted, tostring(reason))
    assert(Native.isWorkActive(subject) and Native.workKind(subject) == kind)
    local queue = ISTimedActionQueue.getTimedActionQueue(subject)
    assert(queue.current == queue.queue[1] and queue.current.character == subject)
    return queue.current
end

local function finish(subject, action)
    action:perform()
    assert(Native.finishWork(subject))
    assert(not Native.isWorkActive(subject) and not Native.workKind(subject))
    assert(subject.primary == subject.previousPrimary and subject.secondary == subject.previousSecondary,
        "original hands were not restored")
end

local function vehicleUpkeepBoundary(implementation)
    for key, callback in pairs(implementation) do SC.VehicleUpkeep[key] = callback end
    assert(SC.provideRole("vehicleUpkeep", "VehicleUpkeep"))
end

case("startGlassRemovalVisual", "pose", function()
    local subject, window = actor(), named({}, "window")
    function subject:getPathFindBehavior2()
        return { cancel = function() call("path.cancel") end }
    end
    function subject:setMoving(value) call("moving", value) end
    function subject:setRunning(value) call("running", value) end
    function subject:setSprinting(value) call("sprinting", value) end
    function subject:setSneaking(value) call("sneaking", value) end
    function subject:setCompanionTacticalMovement(enabled, x, y)
        call("strafe", enabled, x, y)
        return true
    end
    function subject:setIsAiming(value) call("aim", value) end
    function subject:isMoving() return false end
    function subject:faceThisObject(target) call("face", target) end
    function subject:reportEvent(event) call("animation.event", event) end
    function subject:playSound(sound) call("playSound", sound) return 91 end
    local animate, variable = ISBaseTimedAction.setActionAnim, ISBaseTimedAction.setAnimVariable
    function ISBaseTimedAction:setActionAnim(value)
        call("animation.start", value)
        return animate(self, value)
    end
    function ISBaseTimedAction:setAnimVariable(key, value)
        call("animation.variable", key, value)
        return variable(self, key, value)
    end
    local accepted, reason = SC_TEST_NATIVE_STARTERS.startGlassRemovalVisual(subject, window, { directNative = true })
    call("starter.return", accepted, reason)
    assert(accepted, tostring(reason))
    local action = assert(Native.visualToken(subject, "remove_broken_glass"))
    assert(Native.visualStatus(subject, "remove_broken_glass") == "active")
    assert(action.animationStarted == "Loot" and subject.lastAnimVariable.value == "Mid")
    action:update()
    action:perform()
    assert(Native.visualCompleted(subject, action, "remove_broken_glass"))
    call("receipt", Native.visualStatus(subject, "remove_broken_glass"))
    assert(not window.glassRemoved, "visual committed an effect owned by traversal")
    ISBaseTimedAction.setActionAnim, ISBaseTimedAction.setAnimVariable = animate, variable
end)

case("startTireInflation", "borrowed-pump", function()
    local subject = actor()
    local vehicle, part, shelf = named({}, "car"), named({ psi = 18 }, "wheel"), container("shelf")
    local pump, tire = item("pump", shelf), named({}, "tire")
    function pump:setJobDelta(value) call("pump.jobDelta", value) end
    function part:getArea() call("wheel.getArea") return "wheel-front" end
    function part:getVehicle() return vehicle end
    function part:getContainerContentAmount() return self.psi end
    function part:getContainerCapacity() return 40 end
    function part:getInventoryItem() call("wheel.getInventoryItem") return tire end
    function part:getWheelIndex() return 0 end
    function part:setContainerContentAmount(psi, sync, retain)
        call("wheel.pressure", psi, sync, retain)
        self.psi = psi
    end
    function vehicle:transmitPartModData(wheel)
        call("car.syncWheel", wheel)
        assert(wheel == part)
    end
    function vehicle:setTireInflation(index, fraction) call("car.tireFraction", index, fraction) end
    vehicleUpkeepBoundary { canContinue = function(who, car, tool, job, area, wheel)
        call("upkeep.canContinue", who, car, tool, job, area, wheel)
        return who == subject and car == vehicle and tool == pump
            and job == "upkeep" and area == "wheel-front" and wheel == part
    end }
    local nativeNew = ISInflateTire.new
    function ISInflateTire:new(who, wheel, tool, pressure)
        call("ISInflateTire.new", who, wheel, tool, pressure)
        assert(wheel == part and tool == pump and pressure == 32)
        assert(pump.container == subject.root and subject.primary == pump)
        return nativeNew(self, who, wheel, tool, pressure)
    end
    local action = work(subject, "inflate_tires", SC_TEST_NATIVE_STARTERS.startTireInflation(subject, vehicle, part, pump, "upkeep", 32))
    assert(action:complete() and part.psi == 32)
    finish(subject, action)
    assert(pump.container == shelf)
end)

case("startVehicleWash", "exact-water-and-no-chaining", function()
    local subject, vehicle = actor(), named({ blood = 0.7 }, "car")
    local shelf = container("shelf")
    function vehicle:isInArea(area, who)
        call("car.isInArea", area, who)
        return area == "Engine" and who == subject
    end
    function vehicle:getBloodIntensity(side)
        call("car.getBlood", side)
        return self.blood
    end
    function vehicle:setBloodIntensity(side, intensity)
        call("car.setBlood", side, intensity)
        self.blood = intensity
    end
    function subject:playSound(sound) call("playSound", sound) return 72 end
    function subject:stopOrTriggerSound(handle) call("stopSound", handle) end
    local water, personal = item("borrowed-water", shelf), item("personal-water", subject.root)
    local supply, own = fluid("borrowed-fluid", water, 2), fluid("personal-fluid", personal, 10)
    vehicleUpkeepBoundary { canContinue = function(who, car, bucket, job, area)
        call("upkeep.canContinue", who, car, bucket, job, area)
        return who == subject and car == vehicle and bucket == water and job == "wash" and area == "Engine"
    end }
    local nativeNew, nativeRemove = ISWashVehicle.new, ISWashVehicle.removeBlood
    function ISWashVehicle:new(who, car, side, area)
        call("ISWashVehicle.new", who, car, side, area)
        assert(car == vehicle and side == "Front" and area == "Engine" and water.container == subject.root)
        return nativeNew(self, who, car, side, area)
    end
    function ISWashVehicle:removeBlood(blood, units)
        call("native.removeBlood", blood, units)
        return nativeRemove(self, blood, units)
    end
    function ISWashVehicle.chooseArea() error("stock wash chained another car side") end
    function sendItemStats(updated) call("stats.sync", updated) end
    local action = work(subject, "wash_vehicle",
        SC_TEST_NATIVE_STARTERS.startVehicleWash(subject, vehicle, "Front", "Engine", water, "wash"))
    assert(action.maxTime == 1800)
    action:removeBlood(40, 4)
    assert(supply.amount == 0 and own.amount == 10 and math.abs(vehicle.blood - 0.6) < 0.0001)
    finish(subject, action)
    assert(water.container == shelf)
    sendItemStats = nil
end)

case("startVehicleWashFill", "whole-litre-admission", function()
    local subject, shelf = actor(), container("shelf")
    local sink, water = named({}, "sink"), item("borrowed-water", shelf)
    local amount = 0.25
    vehicleUpkeepBoundary { canFill = function(who, bucket, source, job)
        call("upkeep.canFill", who, bucket, source, job)
        return who == subject and bucket == water and source == sink and job == "fill"
    end }
    ISTakeWaterAction = timed("ISTakeWaterAction", function(action, bucket, source, tainted)
        assert(bucket == water and source == sink and tainted == false)
        action.waterUnit = amount
    end)
    local accepted, reason = SC_TEST_NATIVE_STARTERS.startVehicleWashFill(subject, water, sink, "fill")
    call("starter.return", accepted, reason)
    assert(not accepted and reason == "wash_sink_carry_capacity_low"
        and water.container == shelf and not Native.isWorkActive(subject))
    amount = 2
    local action = work(subject, "wash_vehicle_fill", SC_TEST_NATIVE_STARTERS.startVehicleWashFill(subject, water, sink, "fill"))
    assert(action:complete())
    finish(subject, action)
    assert(water.container == shelf)
end)

case("startFarmFluidDeposit", "native-effect-receipt", function()
    local subject, shelf = actor(), container("shelf")
    local jug, barrel = item("milk-jug", shelf), named({}, "barrel")
    function barrel:getFluidContainer() return self.fluid end
    local donor, receiver = fluid("donor", jug, 5), fluid("receiver", barrel, 1)
    ISFluidContainer = { new = function(_, source)
        call("fluid.wrap", source)
        return named({ getOwner = function() return source.owner end }, "wrapped-" .. names[source])
    end }
    FluidContainer = { CanTransfer = function(from, into)
        call("fluid.canTransfer", from, into)
        return from == donor and into == receiver
    end }
    ISFluidTransferAction = timed("ISFluidTransferAction", function(action, source, from, target, into, amount)
        assert(source:getOwner() == jug and target:getOwner() == barrel and from == donor
            and into == receiver and amount == 2 and subject.primary == jug)
        action.source, action.target = source, target
    end)
    local function pour(method)
        call(method)
        donor.amount, receiver.amount = donor.amount - 1, receiver.amount + 1
        return true
    end
    function ISFluidTransferAction:update() return pour("native.update") end
    function ISFluidTransferAction:complete() return pour("native.complete") end
    local accepted, reason = SC_TEST_NATIVE_STARTERS.startFarmFluidDeposit(subject, jug, barrel, 2, "milk",
        function() call("farm.validate") return true end,
        function(beforeDonor, beforeReceiver)
            call("farm.observe", beforeDonor, beforeReceiver, donor.amount, receiver.amount)
            return beforeDonor - donor.amount == receiver.amount - beforeReceiver
        end)
    local action = work(subject, "farm_milk_store", accepted, reason)
    assert(Native.workJobId(subject) == "milk")
    assert(action:update() and action:complete() and donor.amount == 3 and receiver.amount == 3)
    finish(subject, action)
    assert(jug.container == shelf)
end)

local function transfer(family, kind)
    local subject = actor()
    local source, destination = container("from"), container("to")
    local exact = item(family == "medic" and "bandage" or "crowbar", source)
    local kit = named({ getStaticModel = function()
        call("kit.getStaticModel")
        return "MedicalCase"
    end }, "medical-kit")
    ISInventoryTransferAction = timed("ISInventoryTransferAction", function(action, selected, from, into, ticks)
        assert(selected == exact and from == source and into == destination and ticks == 100)
        action.selectedContainer = destination
    end)
    ISInventoryTransferAction.complete = nil
    function ISInventoryTransferAction:perform()
        if self:isValid() then
            call("native.transfer")
            source:Remove(exact)
            destination:AddItem(exact)
        end
        ISBaseTimedAction.perform(self)
    end
    local permitted, commits = true, 0
    local function validate()
        call(family .. ".validate", permitted)
        return permitted
    end
    local function commit()
        call("force.commit")
        assert(exact.container == destination)
        commits = commits + 1
    end
    local accepted, reason
    if family == "medic" then
        accepted, reason = SC_TEST_NATIVE_STARTERS.startMedicKitTransfer(subject, exact, source, destination, kit, validate)
    else
        accepted, reason = SC_TEST_NATIVE_STARTERS.startForceToolTransfer(subject, exact, source, destination, validate, commit)
    end
    local action = work(subject, kind, accepted, reason)
    assert(action.selectedContainer == nil and not action:canMergeAction())
    if family == "medic" then
        assert(action.secondaryModel == "MedicalCase")
    else
        permitted = false
        assert(action:complete() == false and exact.container == source and commits == 0)
        permitted = true
        -- Document the pre-refactor wrapper: Build 42.23's stock transfer
        -- has no complete method. The native SP effect still belongs to perform.
        local okay, errorText = pcall(action.complete, action)
        assert(not okay and tostring(errorText):find("nil", 1, true))
        call("force.complete", "stock_callback_absent")
        assert(exact.container == source and commits == 0)
    end
    finish(subject, action)
    assert(exact.container == destination and commits == 0)
end

case("startMedicKitTransfer", "exact-item-and-model", function() transfer("medic", "medic_kit") end)
case("startForceToolTransfer", "stock-perform-without-complete", function() transfer("force", "force_tool_transfer") end)

case("startFarmManure", "native-before-receipt", function()
    local subject, shelf, square = actor(), container("shelf"), named({}, "animal-pen")
    local tool = item("manure-tool", shelf)
    local collected, permitted = false, true
    ISPickupDung = timed("ISPickupDung", function(action, selected, target, radius)
        assert(selected == tool and target == square and radius == 1 and subject.primary == tool)
        action.item = selected
    end)
    function ISPickupDung:complete() call("native.pickupDung") collected = true return true end
    local function validate(admit)
        call("manure.validate", admit, permitted)
        return permitted
    end
    local function commit()
        call("manure.commit")
        return collected
    end
    local action = work(subject, "farm_animal_manure",
        SC_TEST_NATIVE_STARTERS.startFarmManure(subject, tool, square, "animal-loo", validate, commit))
    assert(Native.workJobId(subject) == "animal-loo")
    permitted = false
    assert(not action:complete() and not collected)
    permitted = true
    assert(action:complete() and collected)
    finish(subject, action)
    assert(tool.container == shelf)
end)

local function cropAction(operation, className, expect)
    case("startFarm", operation, function()
        local subject, shelf = actor(), container("shelf")
        local square = named({}, "plant-square")
        local plant = named({ x = 2, y = 3, z = 0 }, "plant")
        local supply = operation ~= "harvest" and item("farm-supply", shelf) or nil
        local server = { owner = 0, hasVegetable = true, health = 90, badCare = false }
        local xp = 0
        function server:saveData() call("farm.saveOwner", self.owner) end
        SFarmingSystem = { instance = {
            getLuaObjectAt = function(_, x, y, z)
                call("farm.serverPlant", x, y, z)
                return server
            end,
            gainXp = function(_, who, crop)
                call("farm.gainXp", who, crop.health, crop.badCare)
                xp = xp + 1
            end,
        } }
        local class = timed(className, function(action, ...)
            expect(square, plant, supply, ...)
            action.plant, action.maxTime, action.maxTimeInit = plant, 100, 100
        end)
        function class:complete()
            call(className .. ".complete")
            if operation == "sow" then server.owner = subject:getPlayerNum() end
            if operation == "harvest" then server.hasVegetable = false end
            return true
        end
        _G[className] = class
        local action = work(subject, "farm_" .. operation, SC_TEST_NATIVE_STARTERS.startFarm(subject, {
            operation = operation, item = supply, square = square, plant = plant,
            farmerRole = true, cropType = "Turnip", uses = 3, cure = "Aphids",
        }))
        local expected = math.floor(100 * SC.Config.get("farmFarmerDurationMultiplier"))
        assert(action.maxTime == expected and action.maxTimeInit == expected)
        call("farmer.duration", action.maxTime)
        assert(action:complete() and server.owner == 0)
        if operation == "harvest" then assert(xp == 1) end
        finish(subject, action)
        if supply then assert(supply.container == shelf) end
    end)
end

cropAction("plow", "ISPlowAction", function(square, _, item, target, selected)
    assert(target == square and selected == item)
end)
cropAction("sow", "ISSeedActionNew", function(_, plant, item, selected, seed, target)
    assert(selected == item and seed == "Turnip" and target == plant)
end)
cropAction("water", "ISWaterPlantAction", function(square, _, item, selected, uses, target, ticks)
    assert(selected == item and uses == 3 and target == square and ticks == 38)
end)
cropAction("harvest", "ISHarvestPlantAction", function(_, plant, _, target, ticks)
    assert(target == plant and ticks == 100)
end)
cropAction("compost", "ISFertilizeAction", function(_, plant, item, selected, target, ticks)
    assert(selected == item and target == plant and ticks == 100)
end)
cropAction("cure", "ISCurePlantAction", function(_, plant, item, selected, uses, target, ticks, disease)
    assert(selected == item and uses == 3 and target == plant and ticks == 300 and disease == "Aphids")
end)

case("startFarm", "fill_water", function()
    local subject, shelf = actor(), container("shelf")
    local source, bucket = named({}, "water-source"), item("bucket", shelf)
    local contents = fluid("bucket-fluid", bucket, 0.25)
    local originalLoad = SC.GameplayUtil.projectedCarryLoad
    SC.GameplayUtil.projectedCarryLoad = function(who, adjusted)
        call("carry.weight", who, adjusted)
        return 10, 12
    end
    function source:isTaintedWater() call("water.isTainted") return true end
    ISTakeWaterAction = timed("ISTakeWaterAction", function(action, selected, target, tainted)
        assert(selected == bucket and target == source and tainted == true)
        action.item, action.waterObject, action.waterUnit, action.startUsedAmount = bucket, source, 9, 0.25
    end)
    function ISTakeWaterAction:getDuration() call("native.duration", self.waterUnit) return 99 end
    function ISTakeWaterAction:transferFluid(amount)
        call("native.transferFluid", amount)
        contents.amount = contents.amount + amount
    end
    local action = work(subject, "farm_fill_water", SC_TEST_NATIVE_STARTERS.startFarm(subject, {
        operation = "fill_water", item = bucket, object = source, amount = 1,
        validate = function() call("farm.fill.validate") return true end,
    }))
    assert(action.waterUnit == 1 and action.maxTime == 99 and subject.primary == nil)
    action:transferFluid(3)
    action:transferFluid(3)
    assert(contents.amount == 1.25 and action:complete())
    finish(subject, action)
    assert(bucket.container == shelf)
    SC.GameplayUtil.projectedCarryLoad = originalLoad
end)

local function clean(twoHanded)
    case("startCleanBlood", twoHanded and "two-handed-tool" or "tool-and-cleaner", function()
        local subject, shelf, square = actor(), container("shelf"), named({ blood = true }, "floor")
        local tool, cleaner = item("cleaning-tool", shelf), item("cleaner", shelf)
        function tool:isTwoHandWeapon()
            call("tool.isTwoHanded", twoHanded)
            return twoHanded
        end
        ISCleanBlood = timed("ISCleanBlood", function(_, where, product)
            assert(where == square and product == cleaner and subject.primary == tool)
            assert(subject.secondary == (twoHanded and tool or cleaner))
        end)
        function ISCleanBlood:complete() call("native.cleanBlood", square) square.blood = false return true end
        local action = work(subject, "clean_base", SC_TEST_NATIVE_STARTERS.startCleanBlood(subject, square, tool, cleaner))
        assert(action:complete() and not square.blood)
        finish(subject, action)
        assert(tool.container == shelf and cleaner.container == shelf)
    end)
end
clean(false)
clean(true)

SC_TEST_GOLDEN = table.concat(rows, "\n")
SC_TEST_REPORT = "NATIVE_MISSING_STARTERS_PASS rows=" .. (#rows - 1)
