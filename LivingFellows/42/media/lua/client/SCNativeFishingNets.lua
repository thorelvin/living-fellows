-- SPDX-License-Identifier: MIT

require "TimedActions/Fishing/TimedActions/ISPlaceFishingNetAction"
require "TimedActions/Fishing/TimedActions/ISAddBaitToFishNetAction"
require "TimedActions/Fishing/TimedActions/ISCheckFishingNetAction"
require "TimedActions/Fishing/TimedActions/ISRemoveFishingNetAction"

local SC = LivingFellows
SC.NativeFishingNets = SC.NativeFishingNets or {}
local Net = SC.NativeFishingNets
local records = setmetatable({}, { __mode = "k" })
local context

local actions = {
    place = "fishing_net_setting",
    bait = "fishing_net_baiting",
    check = "fishing_net_checking",
    remove = "fishing_net_recovering",
}

local function read(object, method, ...)
    local okay, value = context.invoke(object, method, ...)
    if okay then return value end
end

function Net.find(square)
    local objects = read(square, "getObjects")
    if not objects then return nil, "fishing_net_water_unloaded" end
    local found
    for index = 0, SC.GameplayUtil.listSize(objects) - 1 do
        local object = SC.GameplayUtil.listGet(objects, index)
        if read(object, "getName") == "FishingNet" then
            if found then return nil, "fishing_net_water_occupied" end
            found = object
        end
    end
    return found
end

function Net.age(square)
    local data = read(square, "getModData")
    local timestamp = type(data) == "table" and data.fishingNetTS
    local current = read(read(getGameTime(), "getCalender"), "getTimeInMillis")
    if type(timestamp) ~= "number" or type(current) ~= "number"
        or timestamp < 0 or current < timestamp then return nil end
    return math.floor((current - timestamp) / 3600000), timestamp
end

function Net.baitStrength(square)
    local data = read(square, "getModData")
    return type(data) == "table" and tonumber(data.fishingNetBait) or nil
end

local function exactStand(record)
    local stand, square = read(record.actor, "getCurrentSquare"), record.square
    if stand ~= record.spec.stand or read(stand, "getZ") ~= 0 or read(square, "getZ") ~= 0
        or read(getCell(), "getGridSquare", record.x, record.y, 0) ~= square
        or not SC.Topology.squareIsWater(square) or SC.Topology.squareIsWater(stand) then return false end
    local dx, dy = math.abs(record.x - read(stand, "getX")), math.abs(record.y - read(stand, "getY"))
    return dx + dy > 0 and dx * dx + dy * dy <= 4
end

local function valid(record)
    if record.cancelled or records[record.actor] ~= record
        or not SC.ActionSupervisor.isCurrent(record.ownerToken)
        or read(record.actor, "isDead") ~= false or read(record.actor, "isAsleep") == true
        or read(record.actor, "getVehicle") ~= nil or not exactStand(record) then return false end
    local spec = record.spec
    if not spec.valid() then return false end
    local object, blocker = Net.find(record.square)
    if blocker then return false end
    if record.operation == "place" then
        return object == nil and read(spec.item, "getFullType") == "Base.FishingNet"
            and read(spec.item, "isFavorite") ~= true and context.rootOwns(record, spec.item)
    end
    if object ~= spec.object then return false end
    if record.operation == "bait" then
        return read(spec.item, "getFullType") == "Base.BaitFish"
            and read(spec.item, "isFavorite") ~= true and read(spec.item, "isRotten") ~= true
            and context.rootOwns(record, spec.item)
            and (tonumber(read(spec.item, "getHungChange")) or 0) < 0
            and not Net.baitStrength(record.square)
    end
    if record.operation == "check" then
        local age, timestamp = Net.age(record.square)
        return age ~= nil and age >= 8 and timestamp == record.timestamp
    end
    return true
end

local function inventorySet(record)
    local contents = read(record.inventory, "getItems")
    if not contents then return nil end
    local items = {}
    for index = 0, SC.GameplayUtil.listSize(contents) - 1 do
        items[SC.GameplayUtil.listGet(contents, index)] = true
    end
    return items
end

local function inventoryGain(record, before)
    local contents = read(record.inventory, "getItems")
    if not contents then return nil end
    local added = {}
    for index = 0, SC.GameplayUtil.listSize(contents) - 1 do
        local item = SC.GameplayUtil.listGet(contents, index)
        if item and not before[item] then added[#added + 1] = item end
    end
    return added
end

local function afterStock(record, before, bait)
    local kind, spec = record.operation, record.spec
    local object, blocker = Net.find(record.square)
    if blocker then return nil end
    if kind == "place" then
        if not object or not context.consumed(record, spec.item) or not Net.age(record.square) then return nil end
        return { object = object }
    elseif kind == "bait" then
        local strength = Net.baitStrength(record.square)
        if object ~= spec.object or not context.consumed(record, spec.item)
            or not strength or math.abs(strength - bait) > 0.01 then return nil end
        return { object = object }
    end
    local added = inventoryGain(record, before)
    if not added then return nil end
    local item = #added == 1 and added[1] or nil
    if kind == "remove" then
        if object ~= nil or read(item, "getFullType") ~= "Base.FishingNet" then return nil end
        return { recovered = item }
    end
    if object == nil then
        if record.hours <= 15 or read(item, "getFullType") ~= "Base.BrokenFishingNet" then return nil end
        return { broken = item, hours = record.hours }
    end
    local _, timestamp = Net.age(record.square)
    if object ~= spec.object or not timestamp or timestamp <= record.timestamp then return nil end
    local types = {}
    for _, fullType in ipairs(Fishing and Fishing.fishNet or {}) do types[fullType] = true end
    for _, fullType in ipairs(Fishing and Fishing.fishNetWithBait or {}) do types[fullType] = true end
    local catches = {}
    for _, candidate in ipairs(added) do
        if types[read(candidate, "getFullType")] then catches[#catches+1] = candidate end
    end
    return { object = object, catches = catches, hours = record.hours }
end

local function construct(record)
    local spec, actor = record.spec, record.actor
    if record.operation == "place" then
        return ISPlaceFishingNetAction:new(actor, spec.item, record.square, "constructedobjects_01_15")
    elseif record.operation == "bait" then
        return ISAddBaitToFishNetAction:new(actor, spec.object, spec.item)
    elseif record.operation == "check" then
        local hours, timestamp = Net.age(record.square)
        if not hours or hours < 8 then return nil end
        record.hours, record.timestamp = hours, timestamp
        return ISCheckFishingNetAction:new(actor, spec.object, hours)
    end
    return ISRemoveFishingNetAction:new(actor, spec.object)
end

local function complete(record, action, stock)
    if record.attempted then return record.effect ~= nil end
    if not record.started or not context.tracked(record.actor, record) or not action:isValid() then
        record.reason = "fishing_net_context_changed"
        return false
    end
    record.attempted = true
    local observed
    local okay, committed, reason = pcall(record.spec.commit, function()
        if not context.tracked(record.actor, record) or not action:isValid() then
            return false, "fishing_net_context_changed"
        end
        local before, bait
        if record.operation == "check" or record.operation == "remove" then
            before = inventorySet(record)
            if not before then return false, "fishing_net_inventory_unavailable" end
        elseif record.operation == "bait" then
            bait = math.min(200, -read(record.spec.item, "getHungChange") * 100)
        end
        if record.operation == "check" then
            -- The original validator allows a one-hour drift during wind-up.
            -- The actual completion uses the real native age, including breaks.
            record.hours = Net.age(record.square)
            action.hours = record.hours
        end
        record.invoked = true
        local called, result = pcall(stock, action)
        if not called or result ~= true then return false, "fishing_net_native_failed" end
        observed = afterStock(record, before, bait)
        if not observed then return false, "fishing_net_effect_unverified" end
        if record.spec.settle(observed) ~= true then return false, "fishing_net_receipt_failed" end
        return true, "fishing_net_native_verified", { hours = observed.hours,
            catches = observed.catches and #observed.catches or 0, broken = observed.broken ~= nil }
    end)
    if okay and committed == true and observed then
        record.effect = observed
        return true
    end
    record.reason = okay and reason or "fishing_net_commit_failed"
    record.uncertain = record.invoked == true
    return false
end

local function wrap(record, action)
    local stockValid, stockStart, stockComplete, stockStop =
        action.isValid, action.start, action.complete, action.stop
    action.stopOnWalk, action.stopOnRun = true, true
    action.isValid = function(self)
        if record.effect then return true end
        if not valid(record) then return false end
        local okay, accepted = pcall(stockValid, self)
        return okay and accepted == true
    end
    action.start = function(self)
        if not record.started and self:isValid() then
            record.started = pcall(stockStart, self)
        end
    end
    action.complete = function(self) return complete(record, self, stockComplete) end
    action.stop = function(self)
        record.cancelled = true
        record.reason = record.reason or "fishing_net_cancelled"
        stockStop(self)
    end
end

local function release(record)
    if record.cleaned then return true end
    if not context.restore(record) then return false end
    if record.spec.item then context.invoke(record.spec.item, "setJobDelta", 0) end
    record.cleaned = true
    return true
end

local function start(actor, spec)
    if not actor or type(spec) ~= "table" or not actions[spec.operation]
        or type(spec.valid) ~= "function" or type(spec.commit) ~= "function"
        or type(spec.settle) ~= "function" or not SC.ActionSupervisor.isCurrent(spec.token)
        or (type(isClient) == "function" and isClient())
        or (type(isServer) == "function" and isServer()) then return false, "fishing_net_context_invalid" end
    if read(actor, "isLocalPlayer") ~= false or read(actor, "isDead") ~= false
        or records[actor] and not records[actor].cleaned or context.activity(actor) ~= "none" then
        return false, "fishing_net_actor_busy"
    end
    local standing, reason = context.leaveSeating(actor)
    if standing ~= true then return false, reason end
    local record = { actor = actor, spec = spec, square = spec.square,
        inventory = read(actor, "getInventory"), staged = {}, kind = "fishing_net",
        operation = spec.operation, ownerToken = spec.token, startedAt = context.now(),
        x = read(spec.square, "getX"), y = read(spec.square, "getY") }
    if not record.inventory or not record.x or not record.y or not exactStand(record) then
        return false, "fishing_net_stand_unavailable"
    end
    local created, action = pcall(construct, record)
    if not created or not action then return false, "fishing_net_native_unavailable" end
    record.timedAction = action
    wrap(record, action)
    records[actor] = record
    local accepted, problem
    if not spec.item or context.stage(record, spec.item) then
        accepted, problem = context.enqueue(record, action)
    end
    if accepted then return true, actions[record.operation], action end
    record.cancelled, record.reason = true, problem or "fishing_net_supply_unavailable"
    if context.tracked(actor, record) or not release(record) then return false, record.reason, action end
    records[actor] = nil
    return false, record.reason
end

local function status(actor, handle)
    local record = records[actor]
    if not record or record.timedAction ~= handle then return "none" end
    if context.tracked(actor, record) then return "active" end
    if not release(record) then return "active", "fishing_net_supply_pending" end
    return record.effect and "completed" or "failed",
        record.reason or actions[record.operation], record.effect, record.uncertain
end

local function cancel(actor, handle, reason)
    local record = records[actor]
    if not record or handle and record.timedAction ~= handle then return true end
    record.cancelled = true
    record.reason = record.reason or reason
    if context.tracked(actor, record) then
        context.stopQueue(record, record.timedAction)
        if context.tracked(actor, record) then return false, "fishing_net_cancel_pending" end
    end
    if not release(record) then return false, "fishing_net_supply_pending" end
    records[actor] = nil
    return true
end

function Net.configure(facade, dependencies)
    context = dependencies
    facade.startFishingNetAction = start
    facade.fishingNetActionStatus = status
    facade.cancelFishingNetAction = cancel
end

function Net.activity(actor)
    local record = records[actor]
    if not record or record.cleaned then return "none" end
    return context.tracked(actor, record) and "active" or "result_pending",
        "fishing_net", actions[record.operation], record.startedAt, record
end

function Net.reset(actor, reason)
    if actor then
        cancel(actor, nil, reason)
        if reason == "actor_released" then records[actor] = nil end
    else
        for owner in pairs(records) do cancel(owner, nil, reason) end
    end
end

return Net
