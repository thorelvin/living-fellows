-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local Addon, Supervisor, Native = SC.AddonTimedActions, SC.ActionSupervisor, SC.NativeActions
local checks, firstFailure = 0, nil
local function check(result, label)
    if not result then firstFailure = firstFailure or label end
    assert(firstFailure == nil, "ADDON_TIMED_ACTION_" .. tostring(firstFailure))
    checks = checks + 1
end

local function container(root)
    local result = { items = {} }
    function result:contains(item) return self.items[item] == true end
    function result:getOutermostContainer() return root or self end
    function result:AddItem(item)
        if self.reject == item then return false end
        assert(item.container == nil)
        self.items[item], item.container = true, self
        return item
    end
    function result:Remove(item)
        if item.container ~= self or not self:contains(item) then return false end
        self.items[item], item.container = nil, nil
        return true
    end
    return result
end
local function item(source)
    local result = { getContainer = function(self) return self.container end }
    assert(source:AddItem(result))
    return result
end

local registry, index = {}, 0
SC.Registry = {
    idOf = function(actor) return actor.id end,
    byId = function(id) return registry[id] end,
    isActive = function(actor, id) return registry[id].actor == actor end,
}
local function character(existingId)
    index = index + 1
    local actor = { id = existingId or "npc" .. index, inventory = container(), live = {}, pending = {} }
    registry[actor.id] = { actor = actor, recruited = true }
    function actor:getInventory() return self.inventory end
    function actor:getPrimaryHandItem() return self.primary end
    function actor:getSecondaryHandItem() return self.secondary end
    function actor:setPrimaryHandItem(value) self.primary = value end
    function actor:setSecondaryHandItem(value) self.secondary = value end
    function actor:isDead() return false end
    function actor:setIsFarming(value) self.farming = value end
    function actor:setTimedActionToRetrigger(value) self.retrigger = value end
    function actor:StartAction(timer) self.pending[timer] = true end
    function actor:getCharacterActions() return self.live end
    function actor:isCompanionActionStartPending(timer) return self.pending[timer] == true end
    function actor:cancelCompanionPendingAction(timer)
        if self.refusePendingStop then return false end
        local old = self.pending[timer]
        self.pending[timer] = nil
        return old == true
    end
    function actor.live:contains(timer) return self[timer] == true end
    function actor.live:size()
        local count = 0
        for key in pairs(self) do if type(key) == "table" then count = count + 1 end end
        return count
    end
    return actor
end

LuaTimedActionNew = { new = function(action, actor)
    return {
        action = action,
        actor = actor,
        forceStop = function(self) self.stopping = true end,
        isStarted = function(self) return self.actor.live[self] == true end,
    }
end }
local Work = ISBaseTimedAction:derive("LFPrivateTimedActionFixture")
function Work:isValid() return not self.invalid end
function Work:complete()
    self.effects = (self.effects or 0) + 1
    if self.consume then
        assert(self.character.inventory:Remove(self.consume))
        self.consume.container = self.character.inventory -- A stale native holder after verified consumption.
    end
    if self.urgentDuringComplete then
        self.deferredCancel = not Supervisor.cancel(self.character, "reentrant_stock_cancel", nil, true)
    end
    if self.completeThrows then error("fixture committed before error") end
    return true
end
function Work:perform()
    self.performed = (self.performed or 0) + 1
    ISBaseTimedAction.perform(self)
end
function Work:stop()
    self.stopped = (self.stopped or 0) + 1
    ISBaseTimedAction.stop(self)
end
local function timer(actor)
    local action = Work:new(actor)
    action.maxTime = 1
    return action
end
local function dispatch(action)
    local actor, engine = action.character, assert(action.action)
    assert(actor.pending[engine], "expected stock deferred native start")
    actor.pending[engine], actor.live[engine] = nil, true
    return engine
end
local function complete(action)
    local engine = dispatch(action)
    action:complete()
    action:perform()
    action.character.live[engine] = nil
end
local function stopNative(action)
    action:stop()
    action.character.live[action.action] = nil
end

local subject, other = character(), character()
local bag = container(subject.inventory)
local tool, weapon = item(bag), item(subject.inventory)
subject.primary = weapon
local action, scope, starts = timer(subject), nil, 0
local wrong = timer(other)
local misuse = timer(subject)
local pendingMisuse = {}
local stoppedActor, clearedList = false, false
function subject:StopAllActionQueue() stoppedActor = true end
function subject.live:clear() clearedList = true end
local zombieReceiver = { __class = "IsoZombie", moved = false }
function zombieReceiver:pathToLocation() self.moved = true end
local foreignTool = item(other.inventory)
local queued, status = Addon.start(subject, "fixture:observe", function(kit, actor)
    scope = kit
    starts = starts + 1
    check(actor == subject, "START_ACTOR")
    local got, root = kit.invoke(actor, "getInventory")
    local made, constructed = kit.invoke(Work, "new", actor)
    local appended, value = kit.invoke({ add = function(_, value) return value end }, "add", "ordinary")
    check(got and root == subject.inventory and made and constructed.character == subject
        and appended and value == "ordinary", "SCOPED_INVOKE_PRESERVES_ORDINARY_METHODS")
    local denied, reason = kit.invoke(actor, "StartAction", pendingMisuse)
    check(not denied and reason == "native_action_queue_owner_required" and not subject.pending[pendingMisuse],
        "SCOPED_INVOKE_CANNOT_START_NATIVE_TIMER")
    denied, reason = kit.invoke(actor, "StopAllActionQueue")
    check(not denied and reason == "native_action_queue_owner_required" and not stoppedActor,
        "SCOPED_INVOKE_CANNOT_STOP_ALL_NATIVE_ACTIONS")
    local queue = ISTimedActionQueue.getTimedActionQueue(subject)
    denied, reason = kit.invoke(ISTimedActionQueue, "add", misuse)
    check(not denied and reason == "native_action_queue_owner_required", "SCOPED_INVOKE_CANNOT_USE_STOCK_QUEUE_ADD")
    denied, reason = kit.invoke(queue, "addToQueue", misuse)
    check(not denied and reason == "native_action_queue_owner_required" and misuse.action == nil and queue.current == nil,
        "SCOPED_INVOKE_CANNOT_USE_QUEUE_INSTANCE_ADD")
    denied, reason = kit.invoke(queue, "resetQueue")
    check(not denied and reason == "native_action_queue_owner_required", "SCOPED_INVOKE_CANNOT_RESET_QUEUE")
    denied, reason = kit.invoke(subject:getCharacterActions(), "clear")
    check(not denied and reason == "native_action_queue_owner_required" and not clearedList,
        "SCOPED_INVOKE_CANNOT_CLEAR_NATIVE_TIMER_LIST")
    denied, reason = kit.invoke(misuse, "begin")
    check(not denied and reason == "native_action_queue_owner_required" and misuse.action == nil,
        "SCOPED_INVOKE_CANNOT_BEGIN_STOCK_ACTION")
    denied, reason = kit.invoke(zombieReceiver, "pathToLocation", 1, 2, 0)
    check(not denied and reason == "native_action_zombie_receiver" and not zombieReceiver.moved,
        "SCOPED_INVOKE_CANNOT_OPERATE_ON_ZOMBIE")
    check(kit.queue(wrong) == false and wrong.action == nil, "WRONG_ACTOR_REFUSAL")
    check(kit.prepare({ foreignTool }) == false and other.inventory:contains(foreignTool), "FOREIGN_ITEM_REFUSAL")
    check(kit.prepare({ tool }, tool) and subject.primary == tool and subject.inventory:contains(tool), "STAGE_EXACT_HELD_TOOL")
    check(kit.queue(action) == true and kit.queue(timer(subject)) == false, "ONE_NATIVE_SUBMISSION")
end)
check(queued and status == "active" and Native.workKind(subject) == "fixture:observe", "SHARED_WORK_LEDGER:" .. tostring(status))
check(scope.invoke(subject, "getInventory") == false and scope.restore() == false, "SCOPE_EXPIRES_AFTER_START")
check(Addon.poll(subject, "fixture:observe") == "active" and starts == 1, "NO_REPEATED_START")
check(Native.finishWork(subject) == false, "GENERIC_WORK_CANNOT_CLAIM_ADDON_RESULT")
complete(action)
bag.reject = tool
check(Addon.poll(subject, "fixture:observe") == "active" and Supervisor.current(subject) ~= nil
    and tool:getContainer() == subject.inventory and action.effects == 1, "FAILED_RETURN_KEEPS_EXACT_RESERVATION")
bag.reject = nil
check(Addon.poll(subject, "fixture:observe") == "completed" and bag:contains(tool) and subject.primary == weapon
    and Native.workKind(subject) == nil and Supervisor.current(subject) == nil, "VERIFIED_EFFECT_AND_RETURN")
check(Addon.poll(subject, "fixture:observe") == "completed" and starts == 1, "RESULT_QUERY_WITHOUT_RESTART")
local consumable, consumeAction = item(bag), timer(subject)
consumeAction.consume, subject.primary = consumable, consumable
check(Addon.start(subject, "fixture:consume", function(kit)
    return kit.prepare({ consumable }, consumable) and kit.queue(consumeAction)
end), "CONSUME_SETUP")
complete(consumeAction)
check(Addon.poll(subject, "fixture:consume") == "completed" and consumable:getContainer() == subject.inventory
    and not subject.inventory:contains(consumable) and not bag:contains(consumable) and subject.primary == nil,
    "PROVEN_CONSUMPTION_WITH_STALE_NATIVE_HOLDER")
subject.primary = weapon

local second, foreign = timer(subject), timer(subject)
check(Addon.start(subject, "fixture:stop", function(kit) return kit.queue(second) end), "STOP_SETUP")
local engine = dispatch(second)
local queue = ISTimedActionQueue.getTimedActionQueue(subject)
ISTimedActionQueue.add(foreign)
local token = Supervisor.current(subject)
local stopped = Supervisor.cancel(subject, "forced_by_stock", nil, true)
check(stopped == false and engine.stopping and Supervisor.isCurrent(token) and not foreign.action,
    "FORCED_CANCEL_KEEPS_SUPERVISOR_UNTIL_NATIVE_STOP")
stopNative(second)
check(queue.queue[1] == second and queue.queue[2] == foreign and queue.current == second,
    "STOCK_STOP_CANNOT_CLEAR_FOREIGN_QUEUE")
check(Addon.poll(subject, "fixture:stop") == "failed" and queue.queue[1] == foreign and queue.current == foreign
    and foreign.action ~= nil and subject.pending[foreign.action] and second.stopped == 1,
    "EXACT_STOP_PRESERVES_AND_ADVANCES_FOREIGN_ACTION")
SC_TEST_CLOCK = SC_TEST_CLOCK + SC.Config.get("actionRollbackRetryMs")
Supervisor.update(subject)
check(not Supervisor.isCurrent(token), "STOP_TOKEN_SETTLES_AFTER_PROOF")
complete(foreign)

local clean = character()
local legacy = assert(Supervisor.begin(clean, { owner = "legacy", action = "legacy", onCancel = function() return false end }))
check(Supervisor.cancel(clean, "legacy_force", nil, true) and not Supervisor.isCurrent(legacy), "LEGACY_FORCE_UNCHANGED")

local pending = timer(subject)
check(Addon.start(subject, "fixture:pending", function(kit) return kit.queue(pending) end), "DEFERRED_SETUP")
local pendingEngine = pending.action
check(Native.cancelWork(subject, "stock_order_change") and not subject.pending[pendingEngine]
    and queue.current == nil and pending.effects == nil, "EXACT_DEFERRED_START_REVOKED")

local thrown, admission = timer(subject), {}
local stockAdd = ISTimedActionQueue.add
ISTimedActionQueue.add = function(value)
    stockAdd(value)
    error("fixture throw after exact insertion")
end
subject.refusePendingStop = true
local accepted, why = Addon.start(subject, "fixture:uncertain", function(kit)
    check(kit.prepare({ tool }, tool), "THROW_SETUP_TOOL")
    return kit.queue(thrown)
end, admission)
ISTimedActionQueue.add = stockAdd
check(accepted == false and why == "native_action_submission_uncertain" and Addon.isTracking(subject, "fixture:uncertain")
    and queue.current == thrown
    and subject.primary == tool and subject.pending[thrown.action], "INSERTION_THROW_RETAINS_CUSTODY")
check(Addon.start(subject, "fixture:uncertain", function() error("must not run") end, {}) == false,
    "NEW_INVOCATION_CANNOT_OVERLAP_UNCERTAIN_NATIVE_TIMER")
subject.refusePendingStop = nil
check(Addon.poll(subject, "fixture:uncertain") == "uncertain" and not Addon.isTracking(subject, "fixture:uncertain")
    and queue.current == nil and bag:contains(tool),
    "SUBMISSION_RECOVERY_CANCELS_ONLY_EXACT_TIMER")
check(Addon.start(subject, "fixture:uncertain", function() error("must not repeat") end, admission) == false,
    "UNCERTAIN_INVOCATION_CANNOT_REPEAT")

local committing = timer(subject)
committing.urgentDuringComplete = true
check(Addon.start(subject, "fixture:reentrant", function(kit) return kit.queue(committing) end), "REENTRANT_SETUP")
complete(committing)
check(Addon.poll(subject, "fixture:reentrant") == "completed" and committing.deferredCancel
    and committing.effects == 1 and committing.performed == 1, "CANCEL_CANNOT_INTERRUPT_NATIVE_COMMIT")
SC_TEST_CLOCK = SC_TEST_CLOCK + SC.Config.get("actionRollbackRetryMs")
Supervisor.update(subject)

local partial = timer(subject)
partial.completeThrows = true
check(Addon.start(subject, "fixture:partial", function(kit) return kit.queue(partial) end), "PARTIAL_SETUP")
complete(partial)
partial:complete()
check(Addon.poll(subject, "fixture:partial") == "uncertain" and partial.effects == 1
    and partial.performed == 1 and not Native.isWorkActive(subject), "THROW_AFTER_EFFECT_NEVER_REPLAYS")
local unproved = timer(subject)
check(Addon.start(subject, "fixture:unproved", function(kit) return kit.queue(unproved) end), "UNPROVED_SETUP")
subject.pending[unproved.action] = nil
queue:removeFromQueue(unproved)
queue.current = nil
check(Addon.poll(subject, "fixture:unproved") == "uncertain" and unproved.effects == nil,
    "EMPTY_QUEUE_IS_NOT_COMPLETION")

local replacement = timer(subject)
check(Addon.start(subject, "fixture:queue_identity", function(kit) return kit.queue(replacement) end), "QUEUE_ID_SETUP")
ISTimedActionQueue.queues[subject] = nil
local unrelated = ISTimedActionQueue.getTimedActionQueue(subject)
check(Addon.poll(subject, "fixture:queue_identity") == "uncertain" and unrelated.current == nil
    and subject.pending[replacement.action], "REPLACED_QUEUE_CANNOT_CONFISCATE_TIMER")
ISTimedActionQueue.queues[subject] = queue
check(Native.cancelWork(subject, "fixture_recovered_queue") and queue.current == nil, "EXACT_QUEUE_RECOVERY")

local water = timer(subject)
local source, bottle = {}, item(subject.inventory)
water.item, water.waterObject, water.startUsedAmount, water.waterUnit = bottle, source, 0.5, 4
function water:transferFluid(amount) return amount end
local oldProjectedCarry = SC.GameplayUtil.projectedCarryLoad
SC.GameplayUtil.projectedCarryLoad = function(value) assert(value == subject); return 8, 10 end
subject.primary = bottle
check(Addon.start(subject, "fixture:water", function(kit)
    check(kit.limitWaterFill(water, 0.8) and water.waterUnit == 0.8 and subject.primary == nil, "SAFE_WATER_CAP")
    return kit.queue(water)
end), "WATER_VALID_DURING_SINGLE_SUBMISSION")
complete(water)
check(Addon.poll(subject, "fixture:water") == "completed" and subject.primary == bottle
    and water:transferFluid(1) == nil, "WATER_SCOPE_AND_HAND_RESTORE")
SC.GameplayUtil.projectedCarryLoad = oldProjectedCarry

local authored = timer(subject)
check(Addon.start(subject, "fixture:authored", function(kit) return kit.queue(authored) end,
    { order = "fixture:doorway", serial = 19 }), "AUTHORED_TIMER_SETUP")
local authoredOrder = Supervisor.current(subject).metadata or {}
check(authoredOrder.addonOrder == "fixture:doorway" and authoredOrder.addonCommandSerial == 19,
    "AUTHORED_TIMER_BINDS_ACTUAL_COMMAND")
check(Native.cancelWork(subject, "command_changed"), "AUTHORED_TIMER_CANCELLED")

local recovering = character()
recovering.aiming, recovering.attacking = true, true
recovering.tactical, recovering.aimTarget = true, {}
function recovering:isAiming() return self.aiming end
function recovering:isAttackStarted() return self.attacking end
function recovering:getCompanionActionStateName() return self.tactical and "strafe" or "idle" end
function recovering:setIsAiming(enabled) self.aiming = enabled end
function recovering:setCompanionTacticalMovement(enabled) self.tactical = enabled; return true end
function recovering:setCompanionAimTarget(target) self.aimTarget = target end
local recoveryAction, recoveryStarts = timer(recovering), 0
local function queueAfterCombat(scope)
    recoveryStarts = recoveryStarts + 1
    check(not recovering.aiming and not recovering.tactical and recovering.aimTarget == nil,
        "TIMED_HANDOFF_RELEASES_RETAINED_STRAFE")
    return scope.queue(recoveryAction)
end
local recoveryAccepted, recoveryReason = Addon.start(recovering, "fixture:after_combat", queueAfterCombat)
check(not recoveryAccepted and recoveryReason == "native_attack_active" and recovering.aiming
    and recovering.tactical and recoveryStarts == 0 and Supervisor.current(recovering) == nil,
    "TIMED_HANDOFF_LEAVES_COMMITTED_ATTACK_ALONE")
recovering.attacking = false
check(Addon.start(recovering, "fixture:after_combat", queueAfterCombat) and recoveryStarts == 1,
    "TIMED_HANDOFF_STARTS_AFTER_COMBAT")
complete(recoveryAction)
check(Addon.poll(recovering, "fixture:after_combat") == "completed", "TIMED_HANDOFF_SETTLES")

local retired = timer(subject)
check(Addon.start(subject, "fixture:retire", function(kit) return kit.queue(retired) end), "RETIRE_SETUP")
Native.resetWork(subject)
local successor = character(subject.id)
check(not subject.pending[retired.action] and retired:complete() == false and retired.effects == nil
    and Addon.poll(successor, "fixture:retire") == "none", "RETIRED_ACTOR_CANNOT_REPLAY_IN_NEW_IDENTITY")

local lost = item(container(successor.inventory))
local unknownUse = timer(successor)
unknownUse.consume, unknownUse.completeThrows = lost, true
check(Addon.start(successor, "fixture:uncertain_consume", function(localKit)
    return localKit.prepare({ lost }, lost) and localKit.queue(unknownUse)
end), "UNCERTAIN_CONSUMPTION_SETUP")
complete(unknownUse)
check(Addon.poll(successor, "fixture:uncertain_consume") == "uncertain" and Addon.isTracking(successor)
    and Native.isWorkActive(successor) and unknownUse.effects == 1,
    "UNCERTAIN_CONSUMPTION_RETAINS_CUSTODY")

SC_TEST_REPORT = "ADDON_TIMED_ACTION_SUPERVISION_PASS checks=" .. checks