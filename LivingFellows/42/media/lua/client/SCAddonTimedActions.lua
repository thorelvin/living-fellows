-- SPDX-License-Identifier: MIT
-- Private supervised path for an add-on's single stock timed action.
local SC = LivingFellows
local Addon = {}
SC.AddonTimedActions = Addon

local scopes, outcomes, unsureInvocations = {}, {}, {}
local function kit() return SC.NativeWorkKit end
local function supervisor() return SC.ActionSupervisor end
local function read(object, method, ...)
    local ok, value = kit().invoke(object, method, ...)
    if ok then return value end
end

local function nativeQueue(actor)
    local engine = ISTimedActionQueue
    if type(engine) ~= "table" or type(engine.getTimedActionQueue) ~= "function"
        or type(engine.add) ~= "function" then return nil end
    local ok, queue = pcall(engine.getTimedActionQueue, actor)
    if ok and type(queue) == "table" and queue.character == actor
        and type(queue.queue) == "table" then return queue, engine end
end

local function membership(row)
    local queue = nativeQueue(row.actor)
    if queue ~= row.queue or queue.queue ~= row.entries or row.action.character ~= row.actor then return nil end
    local queued = queue.current == row.action
    for _, action in ipairs(row.entries) do
        if action == row.action then queued = true; break end
    end
    local timer = row.timer
    if timer == nil then return queued, false, false end
    if row.action.action ~= timer then return nil end
    local list = read(row.actor, "getCharacterActions")
    local held = read(list, "contains", timer)
    local pending = read(row.actor, "isCompanionActionStartPending", timer)
    if type(held) ~= "boolean" or type(pending) ~= "boolean" then return nil end
    return queued, held, pending
end

local function quiet(queue, actor)
    local list = read(actor, "getCharacterActions")
    return queue.current == nil and #queue.queue == 0 and read(list, "size") == 0
end

local function rememberUncertainty(row, reason)
    if row.uncertain then return end
    row.uncertain = reason
    if SC.Diagnostics and SC.Diagnostics.report then
        pcall(SC.Diagnostics.report, "addon-timed-action", row.actorId, reason, row.id)
    end
end

local function captureTimer(row, action)
    if row.action ~= action or action.character ~= row.actor or action.action == nil then return false end
    if row.timer == nil and row.submitting then row.timer = action.action end
    return row.timer == action.action
end

local function wrapNativeCallback(row, name, callback)
    row.action[name] = function(action, ...)
        if row.closed or not captureTimer(row, action) or row.callbacks[name] ~= nil then return false end
        if row.cancelRequested and name ~= "stop" then return false end
        row.callbacks[name] = "running"
        local queue = row.queue
        local previousReset
        if name == "stop" then
            -- Stock ISBaseTimedAction.stop resets the whole actor queue. The
            -- exact actor/timer must settle before unrelated actions advance.
            if nativeQueue(row.actor) ~= queue or queue.queue ~= row.entries then
                rememberUncertainty(row, "native_action_queue_replaced")
                return false
            end
            previousReset = rawget(queue, "resetQueue")
            queue.resetQueue = function() end
        end
        local ok, result = pcall(callback, action, ...)
        if name == "stop" then queue.resetQueue = previousReset end
        row.callbacks[name] = ok and result ~= false and "done" or "refused"
        if not ok then rememberUncertainty(row, "native_action_" .. name .. "_error") end
        if ok then return result end
        return false
    end
end

local function snapshotInventory(row, items, primary, secondary)
    local actor = row.actor
    local root = read(actor, "getInventory")
    if root == nil then return nil, "native_action_inventory_unavailable" end
    local primaryOk, oldPrimary = kit().invoke(actor, "getPrimaryHandItem")
    local secondaryOk, oldSecondary = kit().invoke(actor, "getSecondaryHandItem")
    if not primaryOk or not secondaryOk then return nil, "native_action_inventory_unavailable" end
    local moved, seen, staging, count = {}, {}, {}, 0
    local function include(item)
        if item == nil or seen[item] then return true end
        local source = read(item, "getContainer")
        if source == nil or SC.GameplayUtil.containerContainsIdentity(source, item) ~= true
            or source ~= root and read(source, "getOutermostContainer") ~= root then return false end
        seen[item] = true
        staging[#staging + 1] = item
        if source ~= root then moved[#moved + 1] = { item = item, container = source } end
        return true
    end
    if items ~= nil then
        if type(items) ~= "table" or getmetatable(items) ~= nil or #items > 32 then
            return nil, "native_action_inventory_invalid"
        end
        for index in pairs(items) do
            count = count + 1
            if type(index) ~= "number" or index < 1 or index ~= math.floor(index) or index > #items then
                return nil, "native_action_inventory_invalid"
            end
        end
        if count ~= #items then return nil, "native_action_inventory_invalid" end
        for _, item in ipairs(items) do
            if not include(item) then return nil, "native_action_item_not_carried" end
        end
    end
    if not include(primary) or not include(secondary) then return nil, "native_action_item_not_carried" end
    return {
        oldPrimaryOk = true, oldPrimary = oldPrimary, oldSecondaryOk = true, oldSecondary = oldSecondary,
        moved = moved, verifySurvivingItems = true, root = root,
    }, staging
end

local function completionObserved(row)
    return row.callbacks.perform == "done" and (not row.requiresComplete or row.callbacks.complete == "done")
end

local function restoreInventory(row)
    local record = row.inventory
    if not record then return true, "native_action_inventory_unchanged" end
    local root = read(row.actor, "getInventory")
    if root ~= record.root then return false, "native_action_inventory_replaced" end
    local allowConsumed = not row.uncertain and completionObserved(row)
    local contains = SC.GameplayUtil.containerContainsIdentity
    for _, moved in ipairs(record.moved) do
        local ok, holder = kit().invoke(moved.item, "getContainer")
        if not ok or holder == nil and not allowConsumed
            or holder ~= nil and holder ~= root and holder ~= moved.container then
            return false, "native_action_item_location_uncertain"
        end
    end
    local restored = kit().restoreWorkInventory(row.actor, record)
    if not restored then return false, "native_action_inventory_restore_pending" end
    for _, moved in ipairs(record.moved) do
        local ok, holder = kit().invoke(moved.item, "getContainer")
        local returned = holder == moved.container and contains(holder, moved.item) == true
        -- Native consumption can leave a stale holder pointer. Only an exact
        -- successful effect and absence from both known containers settles it.
        local consumed = allowConsumed and (holder == nil or holder == root or holder == moved.container)
            and contains(root, moved.item) == false and contains(moved.container, moved.item) == false
        if not ok or not (returned or consumed) then return false, "native_action_inventory_restore_pending" end
    end
    local function handRestored(getter, old)
        if old ~= nil and allowConsumed then
            local known, holder = kit().invoke(old, "getContainer")
            if known and contains(root, old) == false and (holder == nil
                or (holder == root or read(holder, "getOutermostContainer") == root)
                and contains(holder, old) == false) then old = nil end
        end
        local ok, equipped = kit().invoke(row.actor, getter)
        return ok and equipped == old
    end
    if not handRestored("getPrimaryHandItem", record.oldPrimary)
        or not handRestored("getSecondaryHandItem", record.oldSecondary) then
        return false, "native_action_inventory_restore_pending"
    end
    row.inventory = nil
    return true, "native_action_inventory_restored"
end

local function unqueue(row)
    local queue = row.queue
    local ok
    if queue.current == row.action then
        if type(queue.onCompleted) ~= "function" then return false end
        local previousReset = rawget(queue, "resetQueue")
        local retrigger = row.action.retriggerLastAction
        queue.resetQueue = function() end
        row.action.retriggerLastAction = false
        ok = pcall(queue.onCompleted, queue, row.action)
        row.action.retriggerLastAction = retrigger
        queue.resetQueue = previousReset
    elseif type(queue.removeFromQueue) == "function" then
        ok = pcall(queue.removeFromQueue, queue, row.action)
    end
    local queued, held, pending = membership(row)
    return ok == true and queued == false and not held and not pending
end

local function settle(row, status, reason, fromCancel)
    if row.closed then return true end
    local restored, why = restoreInventory(row)
    if not restored then return false, why end
    row.closed, row.status, row.reason = true, status, reason
    SC.NativeActions.releaseAddonWork(row.actor, row)
    scopes[row.actor] = nil
    outcomes[row.actor] = { id = row.id, status = status, reason = reason }
    if status == "uncertain" then
        local archived = unsureInvocations[row.actor] or {}
        unsureInvocations[row.actor] = archived
        archived[row.id] = { invocation = row.invocation, reason = reason }
    end
    if not fromCancel and supervisor().isCurrent(row.token) then
        if status == "completed" then supervisor().complete(row.token, reason)
        else supervisor().fail(row.token, reason) end
    end
    return true, reason
end

local function callbackRunning(row)
    return row.callbacks.perform == "running" or row.callbacks.complete == "running" or row.callbacks.stop == "running"
end

local function stop(row, reason, fromCancel)
    if callbackRunning(row) then return false, "native_action_callback_in_progress" end
    row.cancelRequested = reason or row.cancelRequested or "native_action_cancelled"
    if row.open or row.submitting then return false, "native_action_start_in_progress" end
    if row.action ~= nil then
        local queued, held, pending = membership(row)
        if queued == nil then return false, "native_action_ownership_uncertain" end
        if pending then
            kit().invoke(row.actor, "cancelCompanionPendingAction", row.timer)
            queued, held, pending = membership(row)
            if queued == nil or pending then return false, "native_action_stop_pending" end
        end
        if held then
            if not row.stopRequested then
                local sent, result = kit().invoke(row.timer, "forceStop")
                row.stopRequested = sent and result ~= false
            end
            return false, "native_action_stop_pending"
        end
        if row.stopRequested and row.callbacks.stop ~= "done" then
            rememberUncertainty(row, "native_action_stop_unverified")
        end
        if queued then
            -- Restore the actor's hands before starting any next queued action.
            if row.inventory ~= nil and read(read(row.actor, "getCharacterActions"), "size") ~= 0 then
                return false, "native_action_inventory_restore_pending"
            end
            local restored, why = restoreInventory(row)
            if not restored then return false, why end
            if not unqueue(row) then return false, "native_action_stop_pending" end
        end
    end
    if row.inventory ~= nil and not quiet(row.queue, row.actor) then
        return false, "native_action_inventory_restore_pending"
    end
    if row.uncertain then return settle(row, "uncertain", row.uncertain, fromCancel) end
    if completionObserved(row) then return settle(row, "completed", "native_action_completed", fromCancel) end
    return settle(row, "failed", row.cancelRequested, fromCancel)
end

local function contextLive(row)
    return row.open and not row.cancelRequested and scopes[row.actor] == row and supervisor().isCurrent(row.token)
end

local nativeLifecycle = {
    StartAction = true, StopAllActionQueue = true, cancelCompanionPendingAction = true,
    forceStop = true, forceComplete = true, forceCancel = true,
    addToQueue = true, addAfter = true, addGetUpAndThen = true, queueActions = true,
    resetQueue = true, cancelQueue = true, clearQueue = true, removeFromQueue = true, onCompleted = true,
}
local queueMutation = { add = true, clear = true, remove = true, set = true, tick = true, new = true }
local actionLifecycle = { begin = true, start = true, stop = true, perform = true, complete = true, update = true }

-- Keep the cooperating add-on's stock work on the supervised submission path.
-- Add-ons still share the game's Lua environment.
local function invokeScoped(row, object, method, ...)
    if not contextLive(row) then return false, "native_action_scope_closed" end
    if SC.GameplayUtil.instanceOf(object, "IsoZombie") then return false, "native_action_zombie_receiver" end
    if nativeLifecycle[method] or queueMutation[method] and object ~= nil
        and (object == ISTimedActionQueue or object == row.queue or object == row.entries
            or getmetatable(object) == ISTimedActionQueue or object == read(row.actor, "getCharacterActions")) then
        return false, "native_action_queue_owner_required"
    end
    if actionLifecycle[method] and type(object) == "table" then
        local checked, action = pcall(function()
            return object.character ~= nil and type(object.begin) == "function" and type(object.perform) == "function"
        end)
        if checked and action then return false, "native_action_queue_owner_required" end
    end
    return kit().invoke(object, method, ...)
end

local function submit(row, action)
    if not contextLive(row) then return false, "native_action_scope_closed" end
    if row.preparationFailed then return false, "native_action_inventory_rejected" end
    if row.attempted then return false, "native_action_already_submitted" end
    if row.waterAction ~= nil and row.waterAction ~= action then return false, "native_action_invalid" end
    if type(action) ~= "table" or action.character ~= row.actor or action.action ~= nil
        or type(action.isValid) ~= "function" or type(action.begin) ~= "function"
        or type(action.perform) ~= "function" or type(action.stop) ~= "function" then
        return false, "native_action_invalid"
    end
    local queue, engine = nativeQueue(row.actor)
    if queue ~= row.queue or queue.queue ~= row.entries or not quiet(queue, row.actor) then
        return false, "native_action_queue_busy"
    end
    local checked, valid = pcall(action.isValid, action)
    if not checked or valid ~= true or action.character ~= row.actor or action.action ~= nil then
        return false, "native_action_rejected"
    end
    if not contextLive(row) or nativeQueue(row.actor) ~= queue or queue.queue ~= row.entries
        or not quiet(queue, row.actor) then return false, "native_action_queue_busy" end
    row.attempted, row.action, row.submitting = true, action, true
    wrapNativeCallback(row, "perform", action.perform)
    wrapNativeCallback(row, "stop", action.stop)
    if type(action.complete) == "function" then
        row.requiresComplete = true
        wrapNativeCallback(row, "complete", action.complete)
    end
    local submitted = pcall(engine.add, action)
    captureTimer(row, action)
    row.submitting = nil
    local queued, held, pending = membership(row)
    if submitted and queued == true and queue.current == action and row.entries[1] == action
        and row.timer ~= nil and (held or pending or row.callbacks.perform == "done") then
        row.accepted = true
        return true, "native_action_queued"
    end
    if queued == false and not held and not pending and row.timer == nil
        and row.callbacks.perform == nil and row.callbacks.complete == nil then
        return false, "native_action_queue_rejected"
    end
    rememberUncertainty(row, "native_action_submission_uncertain")
    row.cancelRequested = row.uncertain
    return false, row.uncertain
end

function Addon.poll(actor, id)
    local row = scopes[actor]
    if not row then
        local receipt = outcomes[actor]
        if receipt and (id == nil or id == receipt.id) then return receipt.status, receipt.reason end
        return "none"
    end
    if id ~= nil and id ~= row.id then return "none" end
    if row.open or row.submitting or callbackRunning(row) then
        return "active", "native_action_callback_in_progress"
    end
    if row.cancelRequested then
        local stopped, reason = stop(row, row.cancelRequested, false)
        if not stopped then return row.uncertain and "uncertain" or "active", reason end
        return row.status, row.reason
    end
    local queued, held, pending = membership(row)
    if queued == nil then
        rememberUncertainty(row, "native_action_ownership_uncertain")
        return "uncertain", row.uncertain
    end
    if held or pending then return row.uncertain and "uncertain" or "active", row.uncertain end
    if queued and (row.callbacks.stop == "done" or row.callbacks.stop == "refused") then
        if row.callbacks.stop == "refused" then rememberUncertainty(row, "native_action_stop_unverified") end
        row.cancelRequested = "native_action_stopped"
        return Addon.poll(actor, id)
    end
    if queued then
        rememberUncertainty(row, "native_action_timer_missing")
        row.cancelRequested = row.uncertain
        return "uncertain", row.uncertain
    end
    if not completionObserved(row) then
        rememberUncertainty(row, "native_action_result_unverified")
    end
    if row.inventory ~= nil and not quiet(row.queue, actor) then
        return row.uncertain and "uncertain" or "active", "native_action_inventory_restore_pending"
    end
    local status = row.uncertain and "uncertain" or "completed"
    local closed, reason = settle(row, status, row.uncertain or "native_action_completed", false)
    if not closed then return row.uncertain and "uncertain" or "active", reason end
    return status, reason
end

function Addon.isTracking(actor, id)
    local row = scopes[actor]
    return row ~= nil and (id == nil or id == row.id)
end

function Addon.cancel(actor, reason)
    local row = scopes[actor]
    if not row then return true, "native_action_idle" end
    if supervisor().isCurrent(row.token) then return supervisor().cancel(actor, reason) end
    return stop(row, reason, false)
end

function Addon.start(actor, id, run, invocation)
    if actor == nil or type(id) ~= "string" or type(run) ~= "function" then
        return false, "native_action_invalid"
    end
    local registry = SC.Registry
    local actorId = registry.idOf(actor)
    local record = actorId and registry.byId(actorId)
    if not record or record.actor ~= actor or record.recruited ~= true or not registry.isActive(actor, actorId)
        or SC.GameplayUtil.isDead(actor) then return false, "native_action_actor_unavailable" end
    if scopes[actor] then return false, "native_action_busy" end
    local archived = unsureInvocations[actor]
    local previous = archived and archived[id]
    if previous and (invocation == nil or invocation == previous.invocation) then return false, previous.reason end
    local queue = nativeQueue(actor)
    if not queue then return false, "native_action_queue_unavailable" end
    if not quiet(queue, actor) then return false, "native_action_queue_busy" end
    local native = SC.NativeActions
    local ready, blocked = native.combatReadiness(actor)
    if not ready then return false, blocked end

    local row = { actor = actor, actorId = actorId, id = id, invocation = invocation,
        queue = queue, entries = queue.queue, callbacks = {}, open = true }
    local sup = supervisor()
    local metadata
    if type(invocation) == "table" and type(invocation.order) == "string"
        and type(invocation.serial) == "number" then
        metadata = { addonOrder = invocation.order, addonCommandSerial = invocation.serial }
    end
    local token, why = sup.begin(actor, {
        owner = "addon_timed_action", action = "addon_timed_action", targetKey = id,
        priority = sup.Priority.DOWNTIME, phase = "animating", verifiedCancel = true, metadata = metadata,
        onCancel = function(_, reason) return stop(row, reason, true) end,
        cancelVerified = function() return row.closed == true end,
    })
    if not token or why ~= "started" then return false, why end
    row.token = token
    if not native.trackAddonWork(actor, row) then
        sup.fail(token, "native_action_busy")
        return false, "native_action_busy"
    end

    -- A stock timer can acquire a path while the old combat stance still
    -- owns movement. Release that stance only after this timer owns the actor.
    local pose = read(actor, "getCompanionActionStateName")
    if pose == "aim" or pose == "strafe" or read(actor, "isAiming") == true then
        local lowered, reason = native.lowerWeaponForNavigation(actor)
        if not lowered then
            native.releaseAddonWork(actor, row)
            sup.fail(token, reason)
            return false, reason
        end
    end
    scopes[actor], outcomes[actor] = row, nil
    local scope = {
        invoke = function(object, method, ...) return invokeScoped(row, object, method, ...) end,
        prepare = function(items, primary, secondary)
            if not contextLive(row) then return false, "native_action_scope_closed" end
            if row.attempted or row.prepared or row.waterAction then return false, "native_action_already_prepared" end
            local saved, staging = snapshotInventory(row, items, primary, secondary)
            if not saved then return false, staging end
            row.inventory, row.prepared = saved, true
            local prepared, failure = kit().prepareWorkInventory(actor, staging, primary, secondary)
            if not prepared then row.preparationFailed = true; return false, failure end
            return true, "native_action_inventory_prepared"
        end,
        restore = function()
            if not contextLive(row) then return false, "native_action_scope_closed" end
            if row.attempted then return false, "native_action_already_submitted" end
            return restoreInventory(row)
        end,
        limitWaterFill = function(action, maximum)
            if not contextLive(row) then return false, "native_action_scope_closed" end
            if row.attempted or row.waterAction or row.preparationFailed
                or type(action) ~= "table" or action.character ~= actor or action.action ~= nil or action.item == nil
                or type(maximum) ~= "number" or maximum ~= maximum or maximum <= 0 or maximum == math.huge then
                return false, "native_action_water_invalid"
            end
            local saved, reason = snapshotInventory(row, { action.item })
            if not saved then return false, reason end
            row.inventory = row.inventory or saved
            row.waterAction = action
            local applied = kit().limitWorkWaterFill(actor, action, maximum, function()
                return not row.closed and scopes[actor] == row and not row.cancelRequested
                    and (row.action == action or row.action == nil and row.open)
            end)
            if not applied then row.preparationFailed = true; return false, "native_action_water_rejected" end
            return true, "native_action_water_limited"
        end,
        queue = function(action) return submit(row, action) end,
    }
    local ok, result, reason = pcall(run, scope, actor)
    row.open = nil
    if ok and result ~= false and row.accepted and not row.cancelRequested then return true, "active" end
    if row.accepted then rememberUncertainty(row, "native_action_callback_after_submission") end
    local failure = row.uncertain or (ok and reason) or (not ok and "native_action_callback_failed")
        or "native_action_not_submitted"
    stop(row, failure, false)
    return false, failure
end

function Addon.activity(actor, row)
    local phase = Addon.poll(actor, row.id)
    if scopes[actor] ~= row then return "none" end
    return phase == "active" and "active" or "result_pending", "work", row.id, row.startedAt
end

function Addon.retire(actor)
    local row = scopes[actor]
    if row then
        stop(row, "native_action_actor_retired", false)
        row.closed = true
        scopes[actor] = nil
    end
    outcomes[actor], unsureInvocations[actor] = nil, nil
end

function Addon.reset()
    for actor in pairs(scopes) do Addon.retire(actor) end
    outcomes, unsureInvocations = {}, {}
end

return Addon