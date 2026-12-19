-- SPDX-License-Identifier: MIT

if type(require) == "function" then
    require "Definitions/FitnessExercises"
    require "TimedActions/ISFitnessAction"
end

local SC = LivingFellows
local Workout = {}
SC.NativeWorkout = Workout
local sessions = setmetatable({}, { __mode = "k" })
local loans = setmetatable({}, { __mode = "k" })
local bodyFacts = {}
local equipmentExercise = { ["Base.BarBell"] = "barbellcurl", ["Base.DumbBell"] = "dumbbellpress" }
local handNames = { { "Primary", "primary" }, { "Secondary", "secondary" } }
local needs = { "TIRED", "HUNGRY", "THIRST", "PAIN" }
local sessionMinutes = 10

local function U() return SC.GameplayUtil end
local function call(object, name, ...) return U().call(object, name, ...) end

local function commandsFor(actor)
    local commands = SC.Commands
    local read = commands and (commands.effective or commands.peek)
    return read and read(actor) or nil
end

function Workout.ready()
    if not SCBridge or not ISFitnessAction or not FitnessExercises or not ISFitnessUI then return false end
    local ok, ready = pcall(function() return SCBridge.isCompanionFitnessReady() end)
    return ok and ready == true
end

function Workout.eligible(actor, commands, active, verifyWounds)
    if not actor or not commands or not commands.recruited or (not active and not Workout.ready()) then
        return false, "workout_unavailable"
    end
    if not U().isValidActor(actor) or U().isDead(actor) or call(actor, "isLocalPlayer") ~= false
        or call(actor, "isAsleep") == true or call(actor, "getVehicle") ~= nil
        or call(actor, "isClimbing") == true or call(actor, "isSittingOnFurniture") == true
        or call(actor, "isSitOnGround") == true or call(actor, "isAttackStarted") == true
        or call(actor, "isAiming") == true then return false, "workout_actor_busy" end
    local resident = SC.BaseLife and SC.BaseLife.resident and SC.BaseLife.resident(U().idOf(actor))
    if commands.order == "guard" or commands.order == "watch" or commands.order == "base_watch"
        or commands.expeditionMember or commands.expeditionMoving
        or commands.order == "base_duty" and resident and resident.role == "guard"
        or SC.BaseWatch and SC.BaseWatch.isLeader and SC.BaseWatch.isLeader(actor)
        or SC.BaseAlert and SC.BaseAlert.preempts and SC.BaseAlert.preempts(actor)
        or SC.ZombieAttack and SC.ZombieAttack.isGrabbed and SC.ZombieAttack.isGrabbed(actor) then
        return false, "workout_duty_or_alarm"
    end
    local snapshot = SC.Senses and SC.Senses.cached and SC.Senses.cached(actor)
    if snapshot and ((tonumber(snapshot.pressure) or 0) > 0
        or SC.Combat and SC.Combat.weaponInReach and SC.Combat.weaponInReach(actor, snapshot)) then
        return false, "workout_danger"
    end
    local time = getGameTime()
    local hour = call(time, "getTimeOfDay")
    if type(hour) ~= "number" or hour < 6 or hour >= 21 then return false, "workout_night" end
    if not active and U().moodleLevel(actor, "ENDURANCE", 1) > 0
        or U().moodleLevel(actor, "HEAVY_LOAD", 0) > 2 then return false, "workout_needs" end
    for _, name in ipairs(needs) do
        if U().moodleLevel(actor, name, 1) > 0 then return false, "workout_needs" end
    end
    if not active or verifyWounds then
        local okay, count = pcall(function() return SCBridge.fillBodyFacts(actor, bodyFacts) end)
        if not okay or count ~= 0 or bodyFacts.infected == true or (bodyFacts.health or 0) < 99 then
            return false, "workout_wound"
        end
    end
    return true
end

local function equipmentAllowed(item, actor)
    return equipmentExercise[U().itemType(item)] ~= nil and call(item, "isBroken") ~= true
        and call(item, "isFavorite") ~= true
        and (not SC.PersonalItems or not SC.PersonalItems.isProtected(item, actor, "workout"))
        and (not SC.ActionSupervisor or not SC.ActionSupervisor.isReserved(item))
end

local function accessibleStorage(actor, row)
    local base = SC.BaseLife
    local object = base.resolveObject(row)
    if object and U().directInteractionAccess(actor, object) == true then
        return base.resolveContainer(row)
    end
end

local function chooseWeight(actor, root)
    for _, item in ipairs(U().inventoryItemsDeep(root, 48, 4)) do
        if equipmentAllowed(item, actor) then return item, call(item, "getContainer") end
    end
    local base = SC.BaseLife
    if not base or not base.isInside(actor) then return end
    -- Weights are optional. Use only nearby marked stock to avoid a search job.
    for index, row in ipairs(base.storageRows(nil, true)) do
        if index > 24 then break end
        if U().distance(actor, row) <= 2 and
            (base.availableCountExact(row, "Base.BarBell") > 0 or base.availableCountExact(row, "Base.DumbBell") > 0) then
            local container = accessibleStorage(actor, row)
            for _, item in ipairs(U().inventoryItems(container, 48)) do
                if equipmentAllowed(item, actor) then return item, container, row end
            end
        end
    end
end

local function ownedHand(record, current, side)
    if current == record.weight then return true end
    -- The stock switching animation may move the exact dumbbell to either side.
    return current == nil and record.stagedHands[side]
end

local function itemLoan(item)
    local data = U().modData(item)
    local receipt = data and data.LF_WorkoutLoan
    return type(receipt) == "table" and receipt or nil, data
end

local function clearLoan(actor, item)
    local _, data = itemLoan(item)
    if data then data.LF_WorkoutLoan = nil end
    loans[actor] = nil
end

function Workout.pendingLoan(actor)
    return loans[actor] ~= nil
end

-- A camp weight stays locked only while its registered borrower carries it.
-- Anywhere else (a shelf, a body, another pack) the receipt is stale and is
-- dropped. An unregistered borrower (dead, or not restored yet) locks nothing
-- and keeps the receipt for its cold restore.
function Workout.borrowedWeight(item)
    local receipt, data = itemLoan(item)
    if not receipt then return false end
    local registry = SC.Registry
    local record = registry and registry.byId and registry.byId(receipt.actorId)
    local root = record and record.actor and U().inventory(record.actor)
    local outer = call(item, "getOutermostContainer")
    if not root or not outer then return false end
    if outer == root then return true end
    data.LF_WorkoutLoan = nil
    return false
end

function Workout.returnLoan(actor)
    local item = loans[actor]
    if not item or Workout.isActive(actor) then return end
    local receipt = itemLoan(item)
    local root = U().inventory(actor)
    if not receipt or receipt.actorId ~= U().idOf(actor) or not U().inventoryContains(root, item) then
        clearLoan(actor, item)
        return
    end
    if call(actor, "getPrimaryHandItem") == item or call(actor, "getSecondaryHandItem") == item then
        clearLoan(actor, item)
        return
    end
    local camp = SC.BaseLife.active()
    local storage = camp and camp.id == receipt.baseId and SC.BaseLife.storage(receipt.storageId)
    if not storage then clearLoan(actor, item); return end
    local container = accessibleStorage(actor, storage)
    if container and SC.BaseWork.depositStackItem(actor, storage, container, item) then clearLoan(actor, item) end
end

function Workout.restoreLoan(actor)
    local root = U().inventory(actor)
    for _, item in ipairs(U().inventoryItems(root, 240)) do
        local receipt = itemLoan(item)
        if receipt and receipt.actorId == U().idOf(actor) and equipmentExercise[U().itemType(item)] then
            loans[actor] = item
            return
        end
    end
end

local function restoreGear(record)
    if record.gearRestored or not record.weight then return end
    record.gearRestored = true
    local actor, item = record.actor, record.weight
    for _, hand in ipairs(handNames) do
        local cap, side = hand[1], hand[2]
        local current = call(actor, "get" .. cap .. "HandItem")
        local old = record.oldHands[side]
        if ownedHand(record, current, side)
            and (old == nil or U().inventoryContains(record.root, old)) then
            call(actor, "set" .. cap .. "HandItem", old)
        end
    end
    if record.source ~= record.root and U().inventoryContains(record.root, item)
        and call(actor, "getPrimaryHandItem") ~= item and call(actor, "getSecondaryHandItem") ~= item then
        if record.storage then
            if SC.BaseWork.depositStackItem(actor, record.storage, record.source, item) then clearLoan(actor, item) end
        elseif U().call(record.source, "getContainingItem") and
            SC.PersonalItems.ownedBy(U().call(record.source, "getContainingItem"), actor) then
            SC.WorkTransport.transferVerified(record.root, record.source, item, actor)
        end
    end
end

-- A cold save resumes idle with the items the companion held before the workout.
function Workout.handsForSave(actor)
    local record = sessions[actor]
    if not record or not record.weight or record.gearRestored then return nil end
    local result = {}
    for _, hand in ipairs(handNames) do
        local cap, side = hand[1], hand[2]
        local current = call(actor, "get" .. cap .. "HandItem")
        if ownedHand(record, current, side) then result[side] = record.oldHands[side]
        else result[side] = current end
    end
    return result
end

local function prepareWeight(record)
    if loans[record.actor] then return false end
    local item, source, storage = chooseWeight(record.actor, record.root)
    if not item or not source or not SC.WorkTransport then return false end
    local supervisor = SC.ActionSupervisor
    if supervisor and not supervisor.reserve(record.activity.supervisorToken, item, "workout_weight") then return false end
    if source ~= record.root then
        local moved
        if storage then
            local camp, data = SC.BaseLife.active(), U().modData(item)
            if not camp or not data then return false end
            moved = SC.BaseWork.withdrawStackItem(record.actor, storage, source, item)
            if moved == true then
                data.LF_WorkoutLoan = { actorId = U().idOf(record.actor), baseId = camp.id, storageId = storage.id }
                loans[record.actor] = item
            end
        else
            moved = SC.WorkTransport.transferVerified(source, record.root, item, record.actor)
        end
        if moved ~= true then return false end
    end
    local actor = record.actor
    record.weight, record.source, record.storage = item, source, storage
    record.oldHands = { primary = call(actor, "getPrimaryHandItem"), secondary = call(actor, "getSecondaryHandItem") }
    record.stagedHands = { primary = true, secondary = true }
    local kind = equipmentExercise[U().itemType(item)]
    local twoHands = kind == "barbellcurl"
    call(actor, "setPrimaryHandItem", item)
    call(actor, "setSecondaryHandItem", twoHands and item or nil)
    if call(actor, "getPrimaryHandItem") ~= item
        or call(actor, "getSecondaryHandItem") ~= (twoHands and item or nil) then
        restoreGear(record)
        record.weight, record.gearRestored = nil, nil
        return false
    end
    record.exercise = kind
    return true
end

local function stateIs(actor, class)
    return class ~= nil and call(actor, "getCurrentState") == class.instance()
end

local function valid(record, verifyWounds)
    local actor, activity = record.actor, record.activity
    local owner = SC.ActionSupervisor
    if record.result or record.cancelReason
        or owner and not owner.isCurrent(activity.supervisorToken) then return false end
    if record.weight and (not U().inventoryContains(record.root, record.weight)
        or call(actor, "getPrimaryHandItem") ~= record.weight
            and call(actor, "getSecondaryHandItem") ~= record.weight) then return false end
    local commands = commandsFor(actor)
    return commands and (commands.commandSerial or 0) == activity.commandSerial
        and Workout.eligible(actor, commands, record.started == true, verifyWounds)
end

local function settle(record, action, passed)
    if record.result then return end
    local actor = record.actor
    local fitness = call(actor, "getFitness")
    if fitness then call(fitness, "setCurrentExercise", nil) end
    call(actor, "setVariable", "ExerciseStarted", false)
    call(actor, "setVariable", "ExerciseEnded", true)
    call(actor, "SetVariable", "FitnessFinished", "true")
    call(actor, "clearVariable", "ExerciseHand")
    if record.started and SC.Gestures and SC.Gestures.workoutEnded then
        SC.Gestures.workoutEnded(actor)
    end
    restoreGear(record)
    record.result = passed and "done" or "failed"
    local queue = record.queue
    if queue.current == action and queue.queue[1] == action then queue:onCompleted(action) end
end

local function wrap(record, action)
    local stockValid, stockStart, stockUpdate, stockEvent = action.isValid, action.start, action.update, action.animEvent
    action.isValid = function(self)
        return valid(record) and stockValid(self)
    end
    action.start = function(self)
        if not valid(record) then self:forceStop(); return end
        self.startMS = getGameTime():getCalender():getTimeInMillis()
        self.endMS = self.startMS + sessionMinutes * 60000
        stockStart(self)
        if not record.weight then self:setOverrideHandModels(nil, nil) end
        record.started = true
        record.startedAt = U().nowMs()
        if SC.Gestures then SC.Gestures.workoutStarted(record.actor, record.activity, record.startedAt) end
    end
    action.update = function(self)
        if not valid(record) then
            record.cancelReason = "workout_interrupted"
            self:forceStop()
            return
        end
        if stateIs(record.actor, FitnessState) then record.entered = true end
        if not record.entered and U().nowMs() - record.startedAt > 5000 then
            record.cancelReason = "workout_pose_unavailable"
            self:forceStop()
            return
        end
        local time = getGameTime():getCalender():getTimeInMillis()
        if time > self.endMS or U().moodleLevel(record.actor, "ENDURANCE", 0) > ISFitnessUI.enduranceLevelThreshold then
            record.endedNaturally = true
        end
        stockUpdate(self)
    end
    action.animEvent = function(self, event, parameter)
        if event == "ActiveAnimLooped" then
            if not record.started or not self:isStarted() or not stateIs(record.actor, FitnessState) or not valid(record, true) then return end
            local before = self.repnb
            stockEvent(self, event, parameter)
            if self.repnb > before and not record.hasRep then
                record.hasRep = true
                if SC.Gestures and SC.Gestures.workoutRep then SC.Gestures.workoutRep(record.actor, record.activity) end
            end
        else
            stockEvent(self, event, parameter)
        end
    end
    -- Native Stop/Perform reset the human's global game speed. Retire only this owned entry.
    action.stop = function(self)
        settle(record, self, record.endedNaturally and record.hasRep and not record.cancelReason)
    end
    action.perform = function(self)
        settle(record, self, record.endedNaturally and record.hasRep and not record.cancelReason)
    end
    action.forceCancel = function(self) settle(record, self, false) end
end

function Workout.start(actor, activity)
    local commands = commandsFor(actor)
    local eligible, reason = Workout.eligible(actor, commands)
    if not eligible then return false, reason end
    if not stateIs(actor, IdleState) or call(actor, "isMoving") == true then return false, "workout_not_standing_idle" end
    local queue = ISTimedActionQueue.getTimedActionQueue(actor)
    if sessions[actor] or queue.current or #queue.queue > 0 then return false, "workout_queue_busy" end
    local tracked, accepted = pcall(function() return SCBridge.trackCompanionFitness(actor) end)
    if not tracked or not accepted then return false, "workout_bridge_unavailable" end
    local root, fitness = U().inventory(actor), call(actor, "getFitness")
    if not root or not fitness then return false, "workout_native_unavailable" end
    local record = { actor = actor, activity = activity, root = root, queue = queue, exercise = activity.exercise }
    prepareWeight(record)
    local data = FitnessExercises.exercisesType[record.exercise]
    if not data then restoreGear(record); return false, "workout_exercise_unavailable" end
    local okay, action = pcall(function()
        fitness:init()
        local stock = ISFitnessAction:new(actor, record.exercise, sessionMinutes, data, data.type)
        if fitness:getCurrentExe() ~= nil then return stock end
    end)
    if not okay or not action then restoreGear(record); return false, "workout_native_unavailable" end
    activity.exercise = record.exercise
    activity.fact.exercise = record.exercise
    record.action = action
    wrap(record, action)
    sessions[actor] = record
    local added = pcall(ISTimedActionQueue.add, action)
    if not added or queue.current ~= action or record.result then
        settle(record, action, false)
        sessions[actor] = nil
        return false, "workout_queue_rejected"
    end
    return true, "workout"
end

function Workout.status(actor, activity)
    local record = sessions[actor]
    if not record or record.activity ~= activity then return "failed", "workout_ownership_lost" end
    if not record.result and record.queue.current ~= record.action then settle(record, record.action, false) end
    if not record.result and not valid(record, true) then
        record.cancelReason = "workout_interrupted"
        SC.Call.checked("native-workout", "stop-interrupted-workout",
            record.action.forceStop, record.action)
    end
    if record.result then
        sessions[actor] = nil
        return record.result, record.cancelReason or "workout_interrupted"
    end
    return "active"
end

function Workout.isActive(actor)
    local record = sessions[actor]
    return record ~= nil and record.result == nil
end

function Workout.interrupt(actor, reason)
    local record = sessions[actor]
    if not record then return true end
    return Workout.cancel(actor, record.activity, reason)
end

function Workout.cancel(actor, activity, reason)
    local record = sessions[actor]
    if not record or record.activity ~= activity then return true end
    record.cancelReason = reason or "workout_cancelled"
    if not record.result and record.queue.current == record.action and record.action.action then
        SC.Call.checked("native-workout", "stop-cancelled-workout", record.action.forceStop, record.action)
    end
    if record.queue.current == record.action and not record.result then return false, "workout_cancel_pending" end
    settle(record, record.action, false)
    sessions[actor] = nil
    return true
end

local function checkWorkoutLoan(item, data)
    if not (data and data.LF_WorkoutLoan) then return end
    local workout = SC.NativeWorkout
    if not workout or type(workout.borrowedWeight) ~= "function" then return true, "item_owner_unavailable" end
    if workout.borrowedWeight(item) then return true end
end

if not SC.Custody and type(require) == "function" then require "SCCustody" end
local Custody = SC.Custody
if not Custody.registered("workout-loan", "SCNativeWorkout") then
    Custody.claim {
        name = "workout-loan", owner = "SCNativeWorkout",
        marks = { "LF_WorkoutLoan" },
        check = checkWorkoutLoan,
    }
end

SC.provideRole("exerciseActivity", "NativeWorkout")
