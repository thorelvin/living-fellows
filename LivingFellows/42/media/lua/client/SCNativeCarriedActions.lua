-- SPDX-License-Identifier: MIT
-- Internal custody and queue helpers for carried native actions.
local SC = LivingFellows
local Carried = {}
SC.NativeCarriedActions = Carried

local context
local function invoke(object, name, ...)
    return SC.Call.method(object, name, ...)
end
local cancelOwnedTimedAction = SC.NativeActionSupport.cancelOwnedTimedAction

function Carried.configure(value)
    context = value
end

function Carried.ownsContainer(record, container)
    if not container or not record.inventory then return false end
    for _ = 1, 12 do
        if container == record.inventory then return true end
        local bagRead, bag = invoke(container, "getContainingItem")
        if not bagRead or not bag then return false end
        local parentRead, parent = invoke(bag, "getContainer")
        if not parentRead or not parent
            or SC.GameplayUtil.containerContainsIdentity(parent, bag) ~= true then return false end
        container = parent
    end
    return false
end

function Carried.ownsItem(record, item)
    local read, source = invoke(item, "getContainer")
    return read and source and Carried.ownsContainer(record, source)
        and SC.GameplayUtil.containerContainsIdentity(source, item) == true
end

function Carried.stage(record, item)
    if not Carried.ownsItem(record, item) then return false end
    local _, source = invoke(item, "getContainer")
    if source == record.inventory then return true end
    local moved = SC.role("verifiedTransfer") and SC.role("verifiedTransfer").transferVerified
        and SC.role("verifiedTransfer").transferVerified(source, record.inventory, item, record.actor)
    if not moved then return false end
    record.staged[#record.staged + 1] = { item = item, originalContainer = source }
    return true
end

function Carried.restore(record)
    for index = #record.staged, 1, -1 do
        local entry = record.staged[index]
        local _, current = invoke(entry.item, "getContainer")
        if current == record.inventory and Carried.ownsItem(record, entry.item)
            and Carried.ownsContainer(record, entry.originalContainer) then
            local returned = context.restoreNeedsItem(record.actor, entry)
            if not returned then return false end
        end
        table.remove(record.staged, index)
    end
    return true
end

function Carried.queue(record)
    local api = ISTimedActionQueue
    if not api or type(api.getTimedActionQueue) ~= "function" then return nil end
    return api.getTimedActionQueue(record.actor)
end

function Carried.enqueue(record, action)
    local queue = Carried.queue(record)
    if not queue or queue.current ~= nil or type(queue.queue) ~= "table" or #queue.queue ~= 0 then
        return false, record.kind .. "_queue_busy"
    end
    local valid, ready = pcall(function()
        return (type(action.isValidStart) ~= "function" or action:isValidStart() == true)
            and action:isValid() == true
    end)
    if not valid or not ready then return false, record.kind .. "_inputs_changed" end
    record.timedAction = action
    local queued = pcall(ISTimedActionQueue.add, action)
    if not queued or queue.current ~= action or queue.queue[1] ~= action then
        cancelOwnedTimedAction(queue, action)
        return false, record.kind .. "_queue_rejected"
    end
    return true
end

function Carried.stopQueueAction(record, action)
    local queue = Carried.queue(record)
    if not queue then return end
    local wasCurrent = queue.current == action
    cancelOwnedTimedAction(queue, action)
    -- A vanilla stop clears unrelated entries. Advance the remaining queue
    -- the normal way once our own deferred or active native action is stopped.
    if wasCurrent and queue.current == nil and queue.queue[1] and type(queue.onCompleted) == "function" then
        queue:onCompleted(action)
    end
end

function Carried.rootOwns(record, item)
    local okay, container = invoke(item, "getContainer")
    return okay and container == record.inventory
        and SC.GameplayUtil.containerContainsIdentity(record.inventory, item) == true
end

function Carried.consumed(record, item)
    local okay, container = invoke(item, "getContainer")
    return okay and container == nil
        and SC.GameplayUtil.containerContainsIdentity(record.inventory, item) == false
end

return Carried
