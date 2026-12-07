-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local Workout = assert(SC.NativeWorkout)
local clock, hour, ticks = 0, 12, 0
local moodles, wound, alarm, capability = {}, false, false, true
local changes, firstReps, started, ended = 0, 0, 0, 0
local token, activeToken = {}, nil
local report, stock, owner, storage, crate, carry
local actor, previous, weight

local function box(items)
    return {items = items or {}}
end

local function contains(container, item)
    for _, value in ipairs(container.items) do
        if value == item then return true end
    end
    return false
end

local function move(source, destination, item)
    for i, found in ipairs(source.items) do
        if found == item then
            table.remove(source.items, i)
            destination.items[#destination.items + 1] = item
            item.container = destination
            return true
        end
    end
    return false
end

local function item(fullType, container)
    local value = {fullType = fullType, container = container, modData = {}}
    function value:getContainer() return self.container end
    function value:isBroken() return false end
    function value:isFavorite() return false end
    container.items[#container.items + 1] = value
    return value
end

IdleState = { instance = function() return "idle" end }
FitnessState = { instance = function() return "fitness" end }
ISFitnessUI = {enduranceLevelThreshold = 2}
FitnessExercises = {exercisesType = {
    pushups = {type = "pushups"},
    dumbbellpress = {type = "dumbbellpress", item = "Base.DumbBell", prop = "switch"},
}}
getGameTime = function()
    return {
        getTimeOfDay = function() return hour end,
        getCalender = function() return { getTimeInMillis = function() return clock end } end,
    }
end
setGameSpeed = function() error("a companion workout may not change the human clock") end

SC.GameplayUtil = {
    call = function(value, name, ...)
        if value and type(value[name]) == "function" then return value[name](value, ...), true end
        return nil, false
    end,
    isValidActor = function(value) return value == actor end,
    isDead = function() return false end,
    idOf = function() return "actor:f166" end,
    distance = function() return 1 end,
    inventory = function() return carry end,
    itemType = function(value) return value.fullType end,
    inventoryContains = contains,
    inventoryItems = function(container) return container and container.items or {} end,
    inventoryItemsDeep = function(container) return container.items end,
    directInteractionAccess = function() return true end,
    nowMs = function() return ticks end,
    modData = function(value) return value.modData end,
}
SCBridge = {
    isCompanionFitnessReady = function() return capability end,
    trackCompanionFitness = function(value) return value == actor and capability end,
    fillBodyFacts = function(_, facts) facts.health = 100; return wound and 1 or 0 end,
}
function SC.GameplayUtil.moodleLevel(_, kind) return moodles[kind] or 0 end
SC.ActionSupervisor = {
    isCurrent = function(value) return value == activeToken end,
    isReserved = function() return false end,
    reserve = function(value) return value == activeToken end,
}
SC.Commands = {effective = function() return owner end}
SC.BaseLife = {
    active = function() return {id = "camp:1"} end,
    storage = function(id) if storage and storage.id == id then return storage end end,
    resident = function() return report end,
    isInside = function() return true end,
    storageRows = function() return storage and {storage} or {} end,
    availableCountExact = function(_, typeId) return typeId == "Base.DumbBell" and 1 or 0 end,
    resolveObject = function() return {} end,
    resolveContainer = function() return crate end,
}
SC.BaseWork = {
    withdrawStackItem = function(_, row, container, value)
        assert(row == storage and container == crate)
        return move(container, carry, value)
    end,
    depositStackItem = function(_, row, container, value)
        assert(row == storage and container == crate)
        return move(carry, crate, value)
    end,
}
SC.WorkTransport = {transferVerified = move}
SC.PersonalItems = {isProtected = function() return false end}
SC.BaseAlert = {preempts = function() return alarm end}
SC.Gestures = {
    workoutStarted = function() started = started + 1 end,
    workoutRep = function() firstReps = firstReps + 1 end,
    workoutEnded = function() ended = ended + 1 end,
}

local queue = {current = nil, queue = {}}
function queue:onCompleted(action)
    assert(self.current == action)
    table.remove(self.queue, 1)
    self.current = self.queue[1]
end
ISTimedActionQueue = {
    getTimedActionQueue = function() return queue end,
    add = function(action)
        queue.current, queue.queue[1] = action, action
        action.action = true
        action:start()
    end,
}
local fitness = {}
function fitness:init() end
function fitness:getCurrentExe() return self.exercise end
function fitness:setCurrentExercise(exercise) self.exercise = exercise end
ISFitnessAction = {}
function ISFitnessAction:new(current, exercise)
    fitness:setCurrentExercise(exercise)
    stock = {character=current, repnb=0, endMS=0}
    function stock:isValid() return self.character.vehicle == nil end
    function stock:isStarted() return true end
    function stock:start() current.state = "fitness" end
    function stock:update() if clock > self.endMS then self:forceStop() end end
    function stock:animEvent(event)
        if event == "ActiveAnimLooped" then self.repnb, changes = self.repnb + 1, changes + 1 end
    end
    function stock:forceStop()
        fitness:setCurrentExercise(nil)
        self:stop()
        current.state = "idle"
    end
    function stock:setOverrideHandModels() end
    return stock
end

local function reset(weighted)
    actor, carry, crate = {state = "idle"}, box(), box()
    function actor:getCurrentState() return self.state end
    function actor:getFitness() return fitness end
    function actor:isLocalPlayer() return false end
    function actor:getPrimaryHandItem() return self.Primary end
    function actor:getSecondaryHandItem() return self.Secondary end
    function actor:setPrimaryHandItem(value) self.Primary = value end
    function actor:setSecondaryHandItem(value) self.Secondary = value end
    function actor:SetVariable(name, value) self[name] = value end
    function actor:setVariable(name, value) self[name] = value end
    function actor:clearVariable(name) self[name] = nil end
    owner = {recruited = true, order = "base_duty", commandSerial = 1}
    previous = item("Base.BaseballBat", carry)
    actor.Primary = previous
    storage = weighted and {id = "tools:1"} or nil
    weight = weighted and item("Base.DumbBell", crate) or nil
    clock, hour, ticks = 0, 12, 0
    moodles, wound, alarm, capability, report = {}, false, false, true, nil
    activeToken, queue.current, queue.queue = token, nil, {}
    changes, firstReps, started, ended = 0, 0, 0, 0
    return {supervisorToken = token, kind = "workout", exercise = "pushups", commandSerial = 1, fact = {}}
end

local activity = reset(false)
capability = false
assert(not Workout.start(actor, activity) and changes == 0, "missing paired fitness bridge must fail closed")
capability = true
hour = 22
assert(not Workout.start(actor, activity), "night must block workouts")
hour, wound = 12, true
assert(not Workout.start(actor, activity), "wounds must block workouts")
wound, moodles.PAIN = false, 1
assert(not Workout.start(actor, activity), "pain must block workouts")
moodles.PAIN, report = 0, {role = "guard"}
assert(not Workout.start(actor, activity), "base guards must stay on duty")
report, alarm = nil, true
assert(not Workout.start(actor, activity), "alarm must block workouts")
alarm = false
assert(Workout.start(actor, activity) and actor.Primary == previous and started == 1)
stock:animEvent("ActiveAnimLooped")
stock:animEvent("ActiveAnimLooped")
assert(changes == 2 and firstReps == 1, "one daily receipt must cover genuine stock repetitions")
clock = 601000
stock:update()
assert(Workout.status(actor, activity) == "done" and not Workout.isActive(actor)
    and ended == 1 and actor.Primary == previous, "native-time completion must preserve the human clock and gear")

activity = reset(true)
assert(Workout.start(actor, activity) and activity.exercise == "dumbbellpress"
    and actor.Primary == weight and contains(carry, weight) and not contains(crate, weight) and Workout.pendingLoan(actor))
local saved = assert(Workout.handsForSave(actor))
assert(saved.primary == previous and saved.secondary == nil, "cold capture should write the pre-workout weapon")
stock:animEvent("ActiveAnimLooped")
owner.commandSerial = 2
stock:animEvent("ActiveAnimLooped")
assert(changes == 1 and Workout.interrupt(actor, "follow"), "new order must block subsequent stock XP")
assert(not Workout.isActive(actor) and actor.Primary == previous and contains(crate, weight)
    and not Workout.pendingLoan(actor) and weight.modData.LF_WorkoutLoan == nil,
    "manual order must release the exact borrowed weight and restore previous equipment")

activity = reset(true)
assert(move(crate, carry, weight))
weight.modData.LF_WorkoutLoan = {actorId = "actor:f166", baseId = "camp:1", storageId = storage.id}
Workout.restoreLoan(actor)
assert(Workout.pendingLoan(actor))
Workout.returnLoan(actor)
assert(not Workout.pendingLoan(actor) and actor.Primary == previous and contains(crate, weight),
    "cold loan recovery must return the exact item once without equipping it")

activity = reset(true)
assert(Workout.start(actor, activity))
local newWeapon = item("Base.Screwdriver", carry)
actor.Primary = newWeapon
assert(Workout.interrupt(actor, "manual_equip") and actor.Primary == newWeapon and contains(crate, weight),
    "workout cleanup must preserve a newer exact hand selection")
assert(changes == 0 and firstReps == 0, "cancellation before the first native event must leave the daily session available")

activity = reset(false)
assert(Workout.start(actor, activity))
alarm = true
stock:animEvent("ActiveAnimLooped")
assert(changes == 0 and Workout.cancel(actor, activity, "alarm"), "an alarm must cancel without a late repetition")
-- A borrowed camp weight is locked only while its registered borrower carries it.
do
    local priorRegistry = SC.Registry
    SC.Registry = { byId = function(id) if id == "actor:f166" then return { actor = actor } end end }
    local function loanOf(container, borrower)
        local value = item("Base.DumbBell", container)
        function value:getOutermostContainer() return self.container end
        value.modData.LF_WorkoutLoan = { actorId = borrower, baseId = "base:1", storageId = "crate" }
        return value
    end
    local held = loanOf(carry, "actor:f166")
    assert(Workout.borrowedWeight(held), "a weight in the borrower's pack is locked")
    local shelved = loanOf(crate, "actor:f166")
    assert(not Workout.borrowedWeight(shelved) and shelved.modData.LF_WorkoutLoan == nil,
        "a receipt on a shelved weight is stale and dropped")
    local orphan = loanOf(crate, "actor:gone")
    assert(not Workout.borrowedWeight(orphan) and orphan.modData.LF_WorkoutLoan ~= nil,
        "an unregistered borrower locks nothing and keeps the receipt for a cold restore")
    SC.Registry = priorRegistry
end
print("NATIVE_WORKOUT_PASS")
