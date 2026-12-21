-- SPDX-License-Identifier: MIT
-- Exercise the published kit against the real host and controlled engine boundaries.
local SC = LivingFellows
local kit = assert(SC.NativeWorkKit, "named native work kit did not load")
local host = SC.NativeActions
local cases, checks = {}, 0

local function check(condition, label)
    assert(condition, "NATIVE_WORK_KIT_" .. label)
    checks = checks + 1
end

local function near(actual, expected)
    return math.abs(actual - expected) < 0.00001
end

local function container()
    local result = { items = {} }
    function result:contains(item) return self.items[item] == true end
    function result:AddItem(item)
        if self.reject == item then return false end
        assert(item.container == nil, "fixture item already has a container")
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
    local result = {}
    function result:getContainer() return self.container end
    source:AddItem(result)
    return result
end

local function actor()
    local subject = { inventory = container(), characterActions = {} }
    subject.primary = item(subject.inventory)
    subject.secondary = item(subject.inventory)
    function subject:getInventory() return self.inventory end
    function subject:getPrimaryHandItem() return self.primary end
    function subject:getSecondaryHandItem() return self.secondary end
    function subject:setPrimaryHandItem(value) self.primary = value end
    function subject:setSecondaryHandItem(value) self.secondary = value end
    function subject:isDead() return self.dead == true end
    function subject:getCharacterActions() return self.characterActions end
    function subject:cancelCompanionPendingAction(token) self.cancelledNative = token end
    function subject.characterActions:add(action) self[action] = true end
    function subject.characterActions:remove(action) if action then self[action] = nil end end
    function subject.characterActions:contains(action) return self[action] == true end
    return subject
end

local function stagedTool(subject, source)
    local tool = item(source)
    local record, failure = kit.prepareWorkInventory(subject, { tool }, tool)
    assert(record, failure)
    return record, tool
end

function cases.invoke()
    local receiver, sentinel = {}, {}
    function receiver:probe(left, missing, right)
        assert(self == receiver and left == "left" and missing == nil and right == "right")
        return false, nil, sentinel
    end
    local result = SC.Call.pack(kit.invoke(receiver, "probe", "left", nil, "right"))
    check(result.n == 4 and result[1] == true and result[2] == false
        and result[3] == nil and result[4] == sentinel, "INVOKE_RESULT_ORDER")

    local ok, reason = kit.invoke(receiver, "missing")
    check(ok == false and reason == "method unavailable: missing", "INVOKE_MISSING_METHOD")
    function receiver:explode() error("fixture-throw") end
    ok, reason = kit.invoke(receiver, "explode")
    check(ok == false and string.find(reason, "fixture-throw", 1, true) ~= nil, "INVOKE_PROTECTED_ERROR")
end

function cases.prepare()
    local subject = actor()
    local primary, secondary = subject.primary, subject.secondary
    local left, right = container(), container()
    local tool, supply = item(left), item(right)
    local record = kit.prepareWorkInventory(subject, { tool, supply }, tool, supply)
    check(record and record.oldPrimary == primary and record.oldSecondary == secondary
        and subject.primary == tool and subject.secondary == supply
        and subject.inventory:contains(tool) and subject.inventory:contains(supply), "PREPARE_EXACT_STAGING")
    check(record.moved[1].item == tool and record.moved[1].container == left
        and record.moved[2].item == supply and record.moved[2].container == right, "PREPARE_ORIGINAL_SOURCES")
    check(kit.restoreWorkInventory(subject, record) == true, "PREPARE_CONTROL_SETTLES")

    subject.inventory.reject = supply
    local rejected, reason = kit.prepareWorkInventory(subject, { tool, supply }, tool, supply)
    check(rejected == nil and reason == "needs item could not enter the main inventory"
        and left:contains(tool) and right:contains(supply)
        and tool:getContainer() == left and supply:getContainer() == right
        and subject.primary == primary and subject.secondary == secondary, "PREPARE_ROLLBACK")

    subject.inventory.reject = nil
    function subject:setPrimaryHandItem(value)
        if value ~= tool then self.primary = value end
    end
    rejected, reason = kit.prepareWorkInventory(subject, { tool }, tool)
    check(rejected == nil and reason == "work tool equipment was not retained"
        and left:contains(tool) and subject.primary == primary, "PREPARE_SILENT_EQUIP_REFUSAL")
    record = kit.prepareWorkInventory(subject)
    check(record and #record.moved == 0, "PREPARE_OPTIONAL_ITEMS")
end

function cases.restore()
    local subject = actor()
    local primary, secondary = subject.primary, subject.secondary
    local source = container()
    local tool, consumed = item(source), item(source)
    local record = assert(kit.prepareWorkInventory(subject, { tool, consumed }, tool, consumed))
    record.verifySurvivingItems = true
    assert(subject.inventory:Remove(consumed))
    consumed.container = subject.inventory
    source.reject = tool

    local ok, reason = kit.restoreWorkInventory(subject, record)
    check(ok == false and reason == "previous hand equipment could not be restored"
        and subject.inventory:contains(tool) and tool:getContainer() == subject.inventory
        and not source:contains(tool), "RESTORE_FAILED_RETURN_KEEPS_ITEM")
    check(subject.primary == primary and subject.secondary == secondary, "RESTORE_HAND_SNAPSHOT")

    source.reject = nil
    ok, reason = kit.restoreWorkInventory(subject, record)
    check(ok == true and reason == "work_inventory_restored"
        and source:contains(tool) and tool:getContainer() == source, "RESTORE_RETRY_EXACT_ITEM")
    check(not source:contains(consumed) and not subject.inventory:contains(consumed), "RESTORE_CONSUMED_STAYS_ABSENT")

    function subject:getInventory() error("no-mutation record must bypass inventory") end
    ok, reason = kit.restoreWorkInventory(subject, { noInventoryMutation = true })
    check(ok == true and reason == "work_inventory_unchanged", "RESTORE_NO_MUTATION")
end

local function timedAction(subject)
    local action = ISBaseTimedAction.new(ISBaseTimedAction, subject)
    function action:isValid() return self.valid ~= false end
    function action:start() self.started = true end
    return action
end

function cases.queue()
    local subject, other = actor(), actor()
    local source = container()
    local record, tool = stagedTool(subject, source)
    record.baseJobId = "fixture:work"
    local action = timedAction(subject)
    local ok, reason = kit.queueTrackedWork(subject, action, record, "fixture")
    local queue = ISTimedActionQueue.getTimedActionQueue(subject)
    check(ok == true and reason == "fixture_timed_action_started" and queue.current == action
        and queue.queue[1] == action and action.started == true, "QUEUE_RETAINED_ACTION_STARTS")
    check(host.workKind(subject) == "fixture" and host.workJobId(subject) == "fixture:work"
        and host.workKind(other) == nil, "QUEUE_ACTOR_OWNERSHIP")

    ISBaseTimedAction.perform(action)
    check(host.finishWork(subject) == true and host.workKind(subject) == nil
        and source:contains(tool), "QUEUE_RESULT_SETTLES_IN_EXISTING_LEDGER")

    record, tool = stagedTool(other, source)
    local invalid = timedAction(other)
    invalid.valid = false
    local stockAdd, adds = ISTimedActionQueue.add, 0
    ISTimedActionQueue.add = function(candidate)
        adds = adds + 1
        return stockAdd(candidate)
    end
    ok, reason = kit.queueTrackedWork(other, invalid, record, "fixture")
    check(ok == false and reason == "fixture action rejected its tools or target"
        and adds == 0 and source:contains(tool), "QUEUE_INVALID_NEVER_ADDED")

    record, tool = stagedTool(other, source)
    local rejected, foreign = timedAction(other), timedAction(other)
    local otherQueue = ISTimedActionQueue.getTimedActionQueue(other)
    local pending, stopped = {}, false
    function rejected:forceStop() stopped = true end
    ISTimedActionQueue.add = function(candidate)
        assert(candidate == rejected)
        candidate.action = pending
        otherQueue.current, otherQueue.queue[1] = foreign, foreign
        return otherQueue
    end
    ok, reason = kit.queueTrackedWork(other, rejected, record, "fixture")
    ISTimedActionQueue.add = stockAdd
    check(ok == false and reason == "native fixture action did not enter the queue"
        and host.workKind(other) == nil, "QUEUE_EXACT_RETENTION")
    check(stopped and other.cancelledNative == pending and otherQueue.current == foreign
        and otherQueue.queue[1] == foreign and #otherQueue.queue == 1
        and source:contains(tool), "QUEUE_REJECTION_RELEASES_ONLY_OWN_ACTION")
end

function cases.water()
    local subject = actor()
    local bottle = item(subject.inventory)
    local source = {}
    local fluid = { amount = 0.6 }
    function fluid:getAmount() return self.amount end
    function bottle:getFluidContainer() return fluid end
    subject.primary, subject.secondary = bottle, bottle

    local weight, limit, allowed = 9.35, 10, true
    SC.GameplayUtil = {
        projectedCarryLoad = function(value, includeHeld)
            assert(value == subject and includeHeld == false)
            return weight, limit
        end,
        inventoryContains = function(inventory, value) return inventory:contains(value) end,
        inventory = function(value) return value:getInventory() end,
    }
    local action = { character = subject, waterObject = source, item = bottle, waterUnit = 2, startUsedAmount = 0.6 }
    function action:getDuration() return self.waterUnit * 100 end
    function action:isValid() return true end
    function action:transferFluid(amount)
        fluid.amount = fluid.amount + amount
        return amount
    end
    local function guard() return allowed end

    check(kit.limitWorkWaterFill(subject, action, 1, guard) == true and near(action.waterUnit, 0.5)
        and near(action.endUsedAmount, 1.1) and near(action.maxTime, 50), "WATER_INITIAL_LIMIT")
    check(subject.primary == nil and subject.secondary == nil and subject.inventory:contains(bottle)
        and action:isValid() == true, "WATER_BOTTLE_WEIGHT_RETAINED")
    weight = 9.7
    local amount = action:transferFluid(0.4)
    check(amount ~= nil and near(amount, 0.15) and near(fluid.amount, 0.75), "WATER_RECHECK_ROOM")

    allowed = false
    check(action:isValid() == false and action:transferFluid(0.2) == nil and near(fluid.amount, 0.75),
        "WATER_RECHECK_GUARD")
    allowed, action.waterObject = true, {}
    check(action:isValid() == false and action:transferFluid(0.2) == nil and near(fluid.amount, 0.75),
        "WATER_EXACT_SOURCE")
    action.waterObject, weight = source, 9.9
    check(kit.limitWorkWaterFill(subject, action, 1, guard) == false, "WATER_REJECT_NO_ROOM")
end

local name = string.match(SC_TEST_GROUP, "^native%-work%-kit%-(%w+)$")
assert(cases[name], "unknown native work kit fixture")()
SC_TEST_REPORT = "NATIVE_WORK_KIT_CASE_PASS " .. name .. " checks=" .. checks
