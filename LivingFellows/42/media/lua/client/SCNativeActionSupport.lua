-- SPDX-License-Identifier: MIT
-- Internal stock action adapters shared by native action owners.
local SC = LivingFellows
local Support = {}
SC.NativeActionSupport = Support

local function invoke(object, name, ...)
    return SC.Call.method(object, name, ...)
end

-- Cancel exactly one timed-action instance owned by Living Fellows, leaving any
-- unrelated third-party action queued on the companion untouched. Never clear the
-- whole queue (ISTimedActionQueue.clear(actor)) -- on a companion an unknown mod's
-- action can be sharing the queue.
function Support.cancelOwnedTimedAction(queue, timedAction)
    if timedAction ~= nil and timedAction.character ~= nil and timedAction.action ~= nil then
        -- SCNativeCompanion defers StartAction until the originating Lua call has
        -- unwound. Cancellation must revoke that hand-off as well as stopping an
        -- action which has already entered the native stack.
        invoke(timedAction.character, "cancelCompanionPendingAction", timedAction.action)
    end
    if timedAction ~= nil and timedAction.action ~= nil then
        SC.Call.checked("native-actions", "cancel-owned-timed-action", timedAction.forceStop, timedAction)
    end
    if type(queue) == "table" and type(queue.removeFromQueue) == "function" then
        pcall(queue.removeFromQueue, queue, timedAction)
        if queue.current == timedAction then queue.current = nil end
    end
end

function Support.nativeListSize(list)
    if list == nil then return 0 end
    if type(list) == "table" then return #list end
    local ok, size = invoke(list, "size")
    return ok and tonumber(size) or 0
end

function Support.nativeListGet(list, index)
    if type(list) == "table" then return list[index + 1] end
    local ok, value = invoke(list, "get", index)
    return ok and value or nil
end

function Support.newJavaList(values)
    local listClass = type(_G) == "table" and rawget(_G, "ArrayList") or nil
    if type(listClass) ~= "table" and type(listClass) ~= "userdata" then return nil end
    local created, list = pcall(function() return listClass.new() end)
    if not created or list == nil then return nil end
    for _, value in ipairs(values or {}) do
        local added = invoke(list, "add", value)
        if not added then return nil end
    end
    return list
end

-- Build 42 resolves handcraft recipes by their script name. Keep the lookup
-- here so the production layer never touches ScriptManager directly.
function Support.craftRecipe(name)
    local manager = type(_G) == "table" and rawget(_G, "getScriptManager") or nil
    if type(manager) ~= "function" then return nil end
    local managerOk, scripts = pcall(manager)
    if not managerOk or scripts == nil then return nil end
    for _, candidate in ipairs({ name, string.match(name, "[^%.]+$") }) do
        local found, recipe = invoke(scripts, "getCraftRecipe", candidate)
        if found and recipe ~= nil then return recipe end
    end
    return nil
end

return Support
