-- SPDX-License-Identifier: MIT

require "Entity/TimedActions/ISGenericCraftStart"
require "Entity/TimedActions/ISItemSlotAddAction"
require "Entity/TimedActions/ISItemSlotRemoveAction"
require "TimedActions/ISTimedActionQueue"

local SC = LivingFellows
if SC.PreserveRack then return SC.PreserveRack end
local Rack = {}
SC.PreserveRack = Rack

local rackKinds = {
    Herb_Drying_Rack = "herb",
    Simple_Herb_Drying_Rack = "herb",
    Drying_Rack = "grain",
    Simple_Drying_Rack = "grain",
}

local recipes = {}
local function recipe(kind, name, input, output)
    recipes["Base." .. input] = {
        kind = kind, id = name, input = "Base." .. input, output = "Base." .. output,
    }
end

recipe("herb", "DryBasil", "Basil", "BasilDried")
recipe("herb", "DryChamomile", "Chamomile", "ChamomileDried")
recipe("herb", "DryChives", "Chives", "ChivesDried")
recipe("herb", "DryCilantro", "Cilantro", "CilantroDried")
recipe("herb", "DryMarigold", "Marigold", "MarigoldDried")
recipe("herb", "dry_mint", "MintHerb", "MintHerbDried")
recipe("herb", "DryOregano", "Oregano", "OreganoDried")
recipe("herb", "DryParsley", "Parsley", "ParsleyDried")
recipe("herb", "DryRosemary", "Rosemary", "RosemaryDried")
recipe("herb", "DrySage", "Sage", "SageDried")
recipe("herb", "DryThyme", "Thyme", "ThymeDried")
recipe("herb", "DryWildGarlic", "WildGarlic2", "WildGarlicDried")
recipe("herb", "DryJalapenos", "PepperJalapeno", "PepperJalapenoDried")
recipe("herb", "DryHabaneros", "PepperHabanero", "PepperHabaneroDried")
recipe("grain", "DryWheat", "WheatSheaf", "WheatSheafDried")
recipe("grain", "DryRye", "RyeSheaf", "RyeSheafDried")
recipe("grain", "DryBarley", "BarleySheaf", "BarleySheafDried")

-- Handle and game objects live here only. The camp owns the durable receipt.
local operations = setmetatable({}, { __mode = "k" })

local function read(object, method, ...)
    local value, okay = SC.GameplayUtil.call(object, method, ...)
    if okay then return value end
end

local function nativeName(object)
    local name = read(object, "getName")
    return type(name) == "string" and (name:match("^Base%.(.+)$") or name) or nil
end

local function itemId(item)
    return tonumber(read(item, "getID"))
end

local function stockRack(object)
    local kind = rackKinds[nativeName(read(object, "getEntityScript"))]
    local component = ComponentType and ComponentType.DryingCraftLogic
    local logic = kind and component and read(object, "getComponent", component)
    if logic and StartMode and read(logic, "getStartMode") == StartMode.Manual then
        return kind, logic
    end
end

function Rack.describe(object)
    local kind = stockRack(object)
    return kind
end

function Rack.recipeFor(kind, item)
    local fullType = type(item) == "string" and item or read(item, "getFullType")
    local definition = recipes[fullType]
    return definition and definition.kind == kind and definition or nil
end

local function resource(logic, method)
    local list = read(logic, method)
    if read(list, "size") == 1 then return read(list, "get", 0) end
end

local function contents(slot)
    local count = read(slot, "storedSize")
    if type(count) ~= "number" or count < 0 or count > 20 then return nil end
    local items = {}
    for index = 0, count - 1 do
        local item = read(slot, "peekItem", index)
        if not itemId(item) then return nil end
        items[#items + 1] = item
    end
    return items
end

function Rack.inspect(object, actor)
    local kind, logic = stockRack(object)
    if not logic or not read(object, "getSquare") then return nil end
    local input = resource(logic, "getInputResources")
    local output = resource(logic, "getOutputResources")
    local inputs, outputs = contents(input), contents(output)
    local active = read(logic, "isRunning")
    local activeCount = read(logic, "getActiveCraftCount")
    local startRequested = read(logic, "isStartRequested")
    local stopRequested = read(logic, "isStopRequested")
    local usingPlayer, useRead = SC.GameplayUtil.call(object, "getUsingPlayer")
    if not inputs or not outputs or type(activeCount) ~= "number" or type(active) ~= "boolean"
        or type(startRequested) ~= "boolean" or type(stopRequested) ~= "boolean" or not useRead then
        return nil
    end
    local available = not active and not startRequested and not stopRequested
        and (usingPlayer == nil or usingPlayer == actor)
    return {
        kind = kind, logic = logic, input = input, output = output, inputs = inputs, outputs = outputs,
        active = active, activeCount = activeCount, startRequested = startRequested, stopRequested = stopRequested,
        currentRecipe = nativeName(read(logic, "getCurrentRecipe")), usingPlayer = usingPlayer,
        available = available, vacant = available and #inputs == 0 and #outputs == 0,
    }
end

local function sameInputs(kind, definition, items, ids)
    if #items ~= #ids then return false end
    local wanted = {}
    for _, id in ipairs(ids) do
        local number = tonumber(id)
        if not number or wanted[number] then return false end
        wanted[number] = true
    end
    for _, item in ipairs(items) do
        local id = itemId(item)
        if not wanted[id] or Rack.recipeFor(kind, item) ~= definition
            or read(item, "isRotten") == true or read(item, "isFavorite") == true then
            return false
        end
        wanted[id] = nil
    end
    return true
end

local function inRange(actor, object)
    local stand = read(actor, "getCurrentSquare")
    local square = read(object, "getSquare")
    if not stand or not square or read(stand, "getZ") ~= read(square, "getZ") then return false end
    local sx, sy = read(stand, "getX"), read(stand, "getY")
    local x, y = read(square, "getX"), read(square, "getY")
    return sx and sy and x and y and math.abs(sx - x) <= 1 and math.abs(sy - y) <= 1
end

local function attached(operation)
    local actor, object = operation.actor, operation.object
    return not operation.cancelled and read(object, "getSquare") == operation.square
        and read(object, "getObjectIndex") == operation.objectIndex
        and read(object, "isUsingPlayer", actor) == true and read(actor, "isDead") == false
        and read(actor, "getVehicle") == nil and inRange(actor, object)
end

local function authorized(operation)
    if not attached(operation) then return false end
    if not operation.validate then return true end
    local checked, valid = pcall(operation.validate)
    return checked and valid == true
end

local function release(operation)
    if operation.claimed and read(operation.object, "isUsingPlayer", operation.actor) == true then
        SC.GameplayUtil.call(operation.object, "setUsingPlayer", nil)
    end
    operation.claimed = false
end

local function rejectAction(operation)
    local action, queue = operation.action, operation.queue
    if not action then return end
    if action.action then
        SC.GameplayUtil.call(operation.actor, "cancelCompanionPendingAction", action.action)
        if type(action.forceStop) == "function" then
            local stopped, failure = pcall(action.forceStop, action)
            if not stopped then
                print("[LivingFellows][preservation] Rack action stop failed: " .. tostring(failure))
            end
        end
    end
    queue:removeFromQueue(action)
    if queue.current == action then queue.current = nil end
end

local function operationFor(actor, state, object, validate)
    if not actor or type(state) ~= "table" or operations[state]
        or (type(isClient) == "function" and isClient())
        or (type(isServer) == "function" and isServer()) then
        return nil, "preserve_rack_action_unavailable"
    end
    local rack = Rack.inspect(object, actor)
    local index = read(object, "getObjectIndex")
    if not rack or type(index) ~= "number" or index < 0 or not inRange(actor, object) then
        return nil, "preserve_rack_unreachable"
    end
    -- Even an existing use by this actor belongs to its current operation.
    if not rack.available or rack.usingPlayer ~= nil then return nil, "preserve_rack_in_use" end
    local queue = ISTimedActionQueue.getTimedActionQueue(actor)
    if queue.current or #queue.queue > 0 then return nil, "preserve_rack_actor_busy" end
    local operation = {
        actor = actor, object = object, square = read(object, "getSquare"), objectIndex = index, queue = queue,
        validate = validate, slot = { actionAnim = read(rack.logic, "getActionAnimOverride") },
    }
    return operation, nil, rack
end

local function schedule(state, operation, action)
    operation.action = action
    SC.GameplayUtil.call(operation.object, "setUsingPlayer", operation.actor)
    operation.claimed = read(operation.object, "isUsingPlayer", operation.actor) == true
    if not operation.claimed or not authorized(operation) then
        release(operation)
        return false, "preserve_rack_claim_changed"
    end
    local stockValid = action.isValid
    action.isValid = function(self)
        return attached(operation) and stockValid(self)
    end
    action.stop = function(self)
        self:stopSound()
        if self.item then SC.GameplayUtil.call(self.item, "setJobDelta", 0) end
        operation.slot.actionAdd, operation.slot.actionRemove = nil, nil
        if not operation.started then
            if operation.success == nil then
                operation.success, operation.reason = false, "preserve_rack_action_interrupted"
            end
            release(operation)
        end
        -- The stock base stop resets the whole actor queue. Remove only this action.
        operation.queue:removeFromQueue(self)
        if operation.queue.current == self then operation.queue.current = nil end
    end
    operations[state] = operation
    local queued = pcall(ISTimedActionQueue.add, action)
    if not queued or operation.queue.current ~= action then
        Rack.cancel(operation.actor, state, "preserve_rack_queue_rejected")
        return false, "preserve_rack_queue_rejected"
    end
    return true
end

local function transferEffect(operation, action, check, verify)
    local stockComplete = action.complete
    action.complete = function(self)
        if operation.success ~= nil then return operation.success end
        if not authorized(operation) or not check(self) then
            operation.success, operation.reason = false, "preserve_rack_contents_changed"
            return false
        end
        local called, result = pcall(stockComplete, self)
        operation.success = called and result == true and verify() == true
        operation.reason = not operation.success and "preserve_rack_transfer_unverified" or nil
        return operation.success
    end
end

function Rack.beginAdd(actor, state, object, item, loadedInputIds, validate)
    local operation, reason, rack = operationFor(actor, state, object, validate)
    if not operation then return false, reason end
    local definition = Rack.recipeFor(rack.kind, item)
    local id, inventory = itemId(item), read(actor, "getInventory")
    if not definition or not id or not inventory or type(loadedInputIds) ~= "table" then
        return false, "preserve_rack_input_unavailable"
    end
    local ids = {}
    for index, loadedId in ipairs(loadedInputIds) do ids[index] = loadedId end
    local function check(action)
        local current = Rack.inspect(object, actor)
        return (not action or action.item == item and action.resource == rack.input)
            and current and current.available and current.input == rack.input and #current.outputs == 0
            and sameInputs(rack.kind, definition, current.inputs, ids)
            and (read(rack.input, "getFreeItemCapacity") or 0) > 0
            and (read(rack.logic, "getFreeOutputSlotCount") or 0) > #ids
            and read(item, "getContainer") == inventory
            and SC.GameplayUtil.containerContainsIdentity(inventory, item) == true
            and read(item, "isFavorite") == false and read(item, "isRotten") ~= true
            and not read(rack.input, "getItemById", id)
    end
    if not check() then return false, "preserve_rack_input_unavailable" end
    local action = ISItemSlotAddAction:new(actor, object, item, rack.input, operation.slot)
    operation.item = item
    transferEffect(operation, action, check, function()
        return read(rack.input, "getItemById", id) == item
            and SC.GameplayUtil.containerContainsIdentity(inventory, item) == false
    end)
    return schedule(state, operation, action)
end

function Rack.beginStart(actor, state, object, recipeId, exactInputIds, validate)
    local operation, reason, rack = operationFor(actor, state, object, validate)
    if not operation then return false, reason end
    local definition = Rack.recipeFor(rack.kind, rack.inputs[1])
    if not definition or definition.id ~= recipeId or type(exactInputIds) ~= "table" then
        return false, "preserve_rack_recipe_changed"
    end
    local ids = {}
    for index, id in ipairs(exactInputIds) do ids[index] = id end
    local function ready()
        local current = Rack.inspect(object, actor)
        if not current or not current.available or current.logic ~= rack.logic or #current.outputs ~= 0
            or not sameInputs(current.kind, definition, current.inputs, ids) then return nil end
        local possible = read(rack.logic, "getPossibleRecipe")
        if nativeName(possible) == definition.id then return possible end
    end
    if not ready() then return false, "preserve_rack_recipe_changed" end
    operation.logic, operation.input, operation.output = rack.logic, rack.input, rack.output
    local action = ISGenericCraftStart:new(actor, object, rack.logic, function()
        return attached(operation) and read(rack.logic, "isRunning") == false
    end, function()
        local possible = authorized(operation) and ready()
        if possible then
            SC.GameplayUtil.call(rack.logic, "setRecipe", possible)
            if read(rack.logic, "canStart", actor) == true then
                SC.GameplayUtil.call(rack.logic, "start", actor)
                operation.started = read(rack.logic, "isStartRequested") == true
                if operation.started then return end
            end
        end
        operation.success, operation.reason = false, "preserve_rack_start_rejected"
    end)
    return schedule(state, operation, action)
end

function Rack.beginRemove(actor, state, object, item, validate)
    local operation, reason, rack = operationFor(actor, state, object, validate)
    if not operation then return false, reason end
    local id, inventory = itemId(item), read(actor, "getInventory")
    if not id or not inventory then return false, "preserve_rack_output_missing" end
    local function check(action)
        local current = Rack.inspect(object, actor)
        local free = read(inventory, "getFreeCapacity", actor)
        local weight = read(item, "getActualWeight")
        return (not action or action.targetItem == item and action.resource == rack.output)
            and current and current.available and current.output == rack.output and #current.inputs == 0
            and read(rack.output, "getItemById", id) == item
            and SC.GameplayUtil.containerContainsIdentity(inventory, item) == false
            and type(free) == "number" and type(weight) == "number" and free >= weight
    end
    if not check() then return false, "preserve_rack_output_unavailable" end
    local action = ISItemSlotRemoveAction:new(actor, object, rack.output, operation.slot, item)
    operation.item = item
    -- In single-player ResourceItem.removeItem cannot fall back to another
    -- item when getItemById proves the exact target immediately beforehand.
    transferEffect(operation, action, check, function()
        return read(rack.output, "getItemById", id) == nil
            and SC.GameplayUtil.containerContainsIdentity(inventory, item) == true
    end)
    return schedule(state, operation, action)
end

function Rack.poll(actor, state)
    local operation = operations[state]
    if not operation or operation.actor ~= actor then return false, "preserve_rack_action_missing" end
    if operation.success == nil and operation.started then
        if read(operation.logic, "isRunning") == true then
            operation.success = attached(operation) and read(operation.logic, "getActiveCraftCount") == 1
                and read(operation.input, "storedSize") == 0 and read(operation.output, "storedSize") == 0
            operation.reason = not operation.success and "preserve_rack_start_unverified" or nil
        elseif read(operation.logic, "isStartRequested") ~= true then
            operation.success, operation.reason = false, "preserve_rack_start_unverified"
        elseif attached(operation) then
            return nil
        end
    end
    if operation.success == nil then
        if attached(operation) and operation.queue.current == operation.action then return nil end
        Rack.cancel(actor, state, "preserve_rack_action_lost")
        return false, "preserve_rack_action_lost"
    end
    operations[state] = nil
    release(operation)
    return operation.success, operation.reason, operation.item
end

function Rack.cancel(actor, state, reason)
    local operation = operations[state]
    if not operation or operation.actor ~= actor then return false end
    operations[state] = nil
    operation.cancelled, operation.reason = true, reason
    rejectAction(operation)
    release(operation)
    return true
end

-- The companion releases the stock use claim during drying. Record any
-- actual player mutation so a second identical batch cannot satisfy its receipt.
local function playerRack(action)
    local preserve = SC.Preserve
    local notify = preserve and preserve.notePlayerRackMutation
    if type(notify) ~= "function" or type(getPlayer) ~= "function"
        or action.character ~= getPlayer() then return nil end
    local _, logic = stockRack(action.entity)
    if logic then return notify, logic end
end

local function recordPlayerMutation(notify, entity)
    local okay, failure = pcall(notify, entity)
    if not okay then
        print("[LivingFellows][preservation] Rack mutation could not be recorded: " .. tostring(failure))
    end
end

local function observeSlot(class)
    local complete = class and class.complete
    if type(complete) ~= "function" then return end
    class.complete = function(self, ...)
        local notify = playerRack(self)
        local before = notify and read(self.resource, "storedSize")
        local result = complete(self, ...)
        if type(before) == "number" and read(self.resource, "storedSize") ~= before then
            recordPlayerMutation(notify, self.entity)
        end
        return result
    end
end

observeSlot(ISItemSlotAddAction)
observeSlot(ISItemSlotRemoveAction)

local stockPerform = ISGenericCraftStart and ISGenericCraftStart.perform
if type(stockPerform) == "function" then
    ISGenericCraftStart.perform = function(self, ...)
        local notify, logic = playerRack(self)
        if not logic or self.component ~= logic then return stockPerform(self, ...) end
        local starting = read(logic, "isStartRequested")
        local stopping = read(logic, "isStopRequested")
        local result = stockPerform(self, ...)
        if read(logic, "isStartRequested") ~= starting or read(logic, "isStopRequested") ~= stopping then
            recordPlayerMutation(notify, self.entity)
        end
        return result
    end
end

return Rack
