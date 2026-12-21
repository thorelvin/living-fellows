-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows

SC.NativeCombatActions = SC.NativeCombatActions or {}
local Combat = SC.NativeCombatActions
local context
local workKit, carried

function Combat.configure(value)
    assert(type(value) == "table", "native combat context is required")
    context = value
    workKit, carried = SC.NativeWorkKit, SC.NativeCarriedActions
    return Combat
end

function Combat.handles(action)
    return action == "reload" or action == "unjam"
        or action == "attack_firearm" or action == "attack_melee"
        or action == "shove" or action == "stomp"
end

-- Read the actual native owner; do not mistake servicing this actor's held gun
-- for unrelated work which ordinary combat sightings should interrupt.
function Combat.serviceKind(actor)
    local queues = type(ISTimedActionQueue) == "table" and ISTimedActionQueue.queues
    local queue = queues and queues[actor]
    local active = queue and queue.current
    if not active or active.character ~= actor or not active.gun then return nil end
    if type(SC.GameplayUtil) ~= "table" then return nil end
    local gun, okay = SC.GameplayUtil.call(actor, "getPrimaryHandItem")
    if not okay or active.gun ~= gun then return nil end
    if active.Type == "ISRackFirearm" then return "unjam", active end
    if active.Type == "ISReloadWeaponAction" or active.Type == "ISInsertMagazine"
        or active.Type == "ISEjectMagazine" then return "reload", active end
    return nil
end

-- A walking step may coexist with this exact native gun action. A stale
-- receipt, another actor's action, running, or a modded action which disallows
-- walking must still pass through the ordinary ownership protections.
function Combat.permitsServiceWalk(actor, mode, intent)
    if mode ~= "walk" or type(intent) ~= "table" or intent.action ~= "backstep"
        or intent.enginePath or intent.keepFacing or intent.weaponReady then return false end
    local kind, active = Combat.serviceKind(actor)
    return kind ~= nil and intent.firearmService == active
        and intent.weapon == active.gun and active.stopOnWalk == false
        and active.stopOnRun == true
end

-- IsoPlayer's input update resets AttackType to NONE. LF deliberately omits
-- that local-player controller; after a finished shot, its retained SHOT input
-- can keep shouldBeTurning() true and exclude the native reload animation.
-- Release only that completed input, never a committed swing or its receipt.
function Combat.releaseCompletedInput(actor)
    local utility = SC.GameplayUtil
    local attacking, readable = utility.call(actor, "isAttacking")
    if not readable or attacking ~= true then return true end
    local ready, why = SC.NativeActions.combatReadiness(actor, "reload")
    if not ready then return false, why end
    local okay, none = pcall(function() return AttackType.NONE end)
    if not okay or none == nil then return false, "native_attack_input_unavailable" end
    local _, changed = utility.call(actor, "setAttackType", none)
    local retained, checked = utility.call(actor, "isAttacking")
    return changed and (not checked or retained ~= true), "native_attack_input_released"
end

-- This handler is reachable only after SCNativeActions has applied pacing,
-- activity-ownership, interruption, effect-claim, and seating guards.
function Combat.dispatch(actor, action, intent, provider)
    if action == "reload" then return context.reload(actor, intent, provider) end
    if action == "unjam" then return context.unjam(actor, intent, provider) end
    if action == "attack_firearm" or action == "attack_melee"
        or action == "shove" or action == "stomp" then
        return context.attack(actor, action, intent, provider)
    end
    return false, "unsupported native combat action: " .. tostring(action)
end

local equip = { records = setmetatable({}, { __mode = "k" }) }

function equip.hands(actor)
    local primaryRead, primary = workKit.invoke(actor, "getPrimaryHandItem")
    local secondaryRead, secondary = workKit.invoke(actor, "getSecondaryHandItem")
    return primaryRead and secondaryRead, primary, secondary
end

function equip.attachment(actor, item)
    local read, slots = workKit.invoke(actor, "getAttachedItems")
    if not read or not slots then return false end
    return workKit.invoke(slots, "getLocation", item)
end

function equip.knownHands(actor, primary, secondary)
    local read, held, offhand = equip.hands(actor)
    return read and held == primary and offhand == secondary
end

function equip.safeTarget(record)
    local actor, item = record.actor, record.item
    local read, location = equip.attachment(actor, item)
    local wornRead, worn = workKit.invoke(actor, "isEquippedClothing", item)
    local _, broken = workKit.invoke(item, "isBroken")
    local _, back = workKit.invoke(actor, "getClothingItem_Back")
    local _, replacing = workKit.invoke(back, "hasTag", ItemTag and ItemTag.REPLACE_PRIMARY)
    return read and location == record.location and wornRead and worn ~= true
        and broken ~= true and replacing ~= true
        and equip.knownHands(actor, record.primary, record.secondary)
        and select(2, workKit.invoke(record.primary, "isForceDropHeavyItem")) ~= true
        and select(2, workKit.invoke(record.secondary, "isForceDropHeavyItem")) ~= true
        and (not location or select(2, workKit.invoke(actor, "getAttachedItem", location)) == item)
end

function equip.clearPresentation(record)
    if record.presentationCleared or not record.started then return end
    record.presentationCleared = true
    workKit.invoke(record.item, "setJobDelta", 0)
    workKit.invoke(record.timedAction, "restoreWeaponType")
end

function equip.snapshot(record)
    return { actionToken = record.timedAction, ownerToken = record.ownerToken,
        item = record.item, started = record.started == true, invoked = record.invoked == true,
        achieved = record.achieved == true, uncertain = record.uncertain == true,
        fromAttachment = record.location, durationTicks = record.timedAction and record.timedAction.maxTime }
end

function equip.apply(record)
    local actor, item = record.actor, record.item
    local location = record.location
    record.invoked = true
    local detached = not location or workKit.invoke(actor, "removeAttachedItem", item)
        and select(2, workKit.invoke(actor, "getAttachedItem", location)) == nil
    local assigned = detached and workKit.invoke(actor, "setPrimaryHandItem", item)
    if assigned and select(2, workKit.invoke(actor, "getSecondaryHandItem")) ~= record.nextSecondary then
        assigned = workKit.invoke(actor, "setSecondaryHandItem", record.nextSecondary)
    end
    if assigned and equip.knownHands(actor, item, record.nextSecondary)
        and carried.rootOwns(record, item) then
        local read, attached = equip.attachment(actor, item)
        if read and attached == nil then
            record.staged = {}
            SC.GameplayUtil.touchInventoryIndex(record.inventory)
            return true, "weapon_equipped"
        end
    end

    -- Restore only hands/slots still reachable from this exact change.
    -- A manual change or another mod may already own a different value.
    local read, primary, secondary = equip.hands(actor)
    if read and (primary == item or primary == record.primary or primary == nil)
        and (secondary == item or secondary == record.secondary or secondary == nil) then
        if primary ~= record.primary and (not record.primary or carried.rootOwns(record, record.primary)) then
            workKit.invoke(actor, "setPrimaryHandItem", record.primary)
        end
        if secondary ~= record.secondary and (not record.secondary or carried.rootOwns(record, record.secondary)) then
            workKit.invoke(actor, "setSecondaryHandItem", record.secondary)
        end
    end
    if location and select(2, workKit.invoke(actor, "getAttachedItem", location)) == nil
        and equip.knownHands(actor, record.primary, record.secondary) and carried.rootOwns(record, item) then
        workKit.invoke(actor, "setAttachedItem", location, item)
    end
    record.uncertain = not equip.safeTarget(record)
    return false, record.uncertain and "weapon_equip_unverified" or "weapon_equip_refused"
end

function equip.wrap(record, action, options)
    local stockStart = action.start
    action.animEvent = function() end -- Stock detachConnect is owned by the local hotbar.
    -- Exact already-held requests finish before creating this action. A stale
    -- attachment on an otherwise held item still needs its timed handoff.
    action.isAlreadyEquipped = function() return false end
    action.isValid = function(self)
        if record.achieved then return true end
        if record.cancelled or record.reason or self.item ~= record.item or self.character ~= record.actor
            or not carried.rootOwns(record, record.item) or not equip.safeTarget(record) then return false end
        local checked, valid, why = pcall(options.valid, self)
        if not checked or valid ~= true then record.reason = checked and why or "weapon_equip_context_changed" end
        return checked and valid == true
    end
    action.start = function(self)
        if record.started or not self:isValid() then return end
        record.started = true
        if not pcall(stockStart, self) then record.reason = "weapon_equip_start_failed" end
    end
    action.complete = function(self)
        if record.attempted then return record.achieved == true end
        record.attempted = true
        if not record.started or not context.tracked(record.actor, record) or not self:isValid() then
            record.reason = record.reason or "weapon_equip_context_changed"
            return false
        end
        local verified, reason
        local function effect()
            if record.invoked or not context.tracked(record.actor, record) or not self:isValid() then
                return false, "weapon_equip_context_changed", equip.snapshot(record)
            end
            verified, reason = equip.apply(record)
            local proof = equip.snapshot(record)
            proof.achieved = verified
            return verified, reason, proof
        end
        local called, accepted, why = pcall(options.commit, effect, self)
        record.achieved = called and accepted == true and verified == true
        if record.invoked and (verified == nil or verified and not record.achieved) then record.uncertain = true end
        record.reason = record.achieved and "weapon_equipped" or reason and reason ~= "weapon_equipped" and reason
            or called and why or "weapon_equip_commit_failed"
        return record.achieved
    end
    action.stop = function(self)
        record.cancelled = true
        record.reason = record.reason or "weapon_equip_interrupted"
        equip.clearPresentation(record)
        carried.stopQueueAction(record, self)
    end
    action.perform = function(self)
        equip.clearPresentation(record)
        if record.achieved then
            local _, emitter = workKit.invoke(record.actor, "getEmitter")
            local _, sound = workKit.invoke(record.item, "getEquipSound")
            if sound then workKit.invoke(emitter, "playSound", sound) end
            workKit.invoke(record.inventory, "setDrawDirty", true)
        end
        if not pcall(ISBaseTimedAction.perform, self) then carried.stopQueueAction(record, self) end
    end
end

function equip.release(record)
    equip.clearPresentation(record)
    if record.cleaned then return true end
    if record.uncertain then
        -- A partially applied hand change keeps the exact item safely in the
        -- actor's inventory. Do not move an item that may now be equipped.
        record.staged = {}
    elseif not carried.restore(record) then
        if not carried.rootOwns(record, record.item) then return false end
        record.staged = {}
        record.reason = "weapon_equip_item_retained"
    end
    record.cleaned = true
    return true
end

function Combat.startWeaponEquip(actor, item, options)
    if not actor or not SC.GameplayUtil.instanceOf(item, "HandWeapon")
        or type(options) ~= "table" or type(options.valid) ~= "function"
        or type(options.commit) ~= "function" then return false, "weapon_equip_intent_invalid" end
    if (type(isClient) == "function" and isClient()) or (type(isServer) == "function" and isServer()) then
        return false, "weapon_equip_singleplayer_required"
    end
    local read, localPlayer = workKit.invoke(actor, "isLocalPlayer")
    if not read or localPlayer ~= false then return false, "weapon_equip_companion_required" end
    local hands, primary, secondary = equip.hands(actor)
    local twoRead, twoHand = workKit.invoke(item, "isTwoHandWeapon")
    local requiresRead, requiresBoth = workKit.invoke(item, "isRequiresEquippedBothHands")
    local attached, location = equip.attachment(actor, item)
    local _, inventory = workKit.invoke(actor, "getInventory")
    if not hands or not twoRead or not requiresRead or not attached or not inventory then
        return false, "weapon_equip_inventory_unavailable"
    end
    local record = { actor = actor, item = item, inventory = inventory, kind = "weapon_equip",
        staged = {}, ownerToken = options.token, startedAt = context.now(),
        primary = primary, secondary = secondary, location = location }
    if not carried.ownsItem(record, item) or not equip.safeTarget(record) then
        return false, "weapon_equip_target_unavailable"
    end
    local twoHands = twoHand == true or requiresBoth == true
    if primary == item and not location and ((secondary == item) == twoHands) then
        return true, "weapon_already_equipped"
    end
    local prior = equip.records[actor]
    if prior and not prior.cleaned then return false, "weapon_equip_busy" end
    if context.activity(actor) ~= "none" or select(2, workKit.invoke(actor, "isAttackStarted")) == true then
        return false, "weapon_equip_busy"
    end
    local standing, why = context.leaveSeating(actor)
    if standing ~= true then return false, why end

    if type(ISEquipWeaponAction) ~= "table" or not ISBaseTimedAction then
        return false, "weapon_equip_native_unavailable"
    end
    local _, swing = workKit.invoke(item, "getSwingAnim")
    local _, secondaryBoth = workKit.invoke(secondary, "isRequiresEquippedBothHands")
    if twoHands then record.nextSecondary = item
    elseif secondary ~= item and secondary ~= primary and secondaryBoth ~= true
        and (swing ~= "Handgun" or not SC.GameplayUtil.instanceOf(secondary, "HandWeapon")) then
        record.nextSecondary = secondary
    end
    -- Construct a stock equip action using its non-hotbar fields.
    -- The native pose and timer remain vanilla. Only this action's hand effect
    -- avoids local inventory UI, clothing conversions and heavy item drops.
    local action = ISBaseTimedAction.new(ISEquipWeaponAction, actor)
    action.item, action.primary, action.twoHands = item, true, twoHands
    action.maxTimeInit = location and 20 or 50
    action.maxTime = select(2, workKit.invoke(actor, "isTimedActionInstant")) == true and 1 or action.maxTimeInit
    action.stopOnAim, action.stopOnWalk, action.stopOnRun = false, false, true
    action.ignoreHandsWounds, action.useProgressBar, action.fromHotbar = true, location == nil, false
    record.timedAction = action
    equip.wrap(record, action, options)
    equip.records[actor] = record
    local staged = carried.stage(record, item)
    local accepted, reason
    if staged then accepted, reason = carried.enqueue(record, action) end
    if accepted then return true, "weapon_equip_started", action end
    record.cancelled, record.reason = true, record.reason or reason or "weapon_equip_stage_failed"
    if context.tracked(actor, record) or not equip.release(record) or record.started then
        return false, record.reason, action
    end
    equip.records[actor] = nil
    return false, record.reason
end

function Combat.weaponEquipStatus(actor, actionToken)
    local record = actor and equip.records[actor]
    if not record then return "none" end
    if actionToken and record.timedAction ~= actionToken then return "different" end
    if context.tracked(actor, record) then return "active", record.reason, equip.snapshot(record) end
    if not equip.release(record) then return "active", "weapon_equip_inventory_pending", equip.snapshot(record) end
    return record.achieved and "completed" or "failed",
        record.reason or "weapon_equip_interrupted", equip.snapshot(record)
end

function Combat.cancelWeaponEquip(actor, actionToken, reason)
    local record = actor and equip.records[actor]
    if not record or actionToken and record.timedAction ~= actionToken then
        return true, "weapon_equip_no_longer_owned"
    end
    record.cancelled, record.reason = true, record.reason or reason or "weapon_equip_cancelled"
    if context.tracked(actor, record) then
        carried.stopQueueAction(record, record.timedAction)
        if context.tracked(actor, record) then return false, "weapon_equip_cancel_pending" end
    end
    if not equip.release(record) then return false, "weapon_equip_inventory_pending" end
    if reason == "runtime_reset" or reason == "actor_released" then equip.records[actor] = nil end
    return true, record.reason, equip.snapshot(record)
end

function Combat.dispatchEquip(actor, intent, provider)
    if not intent.item then return false, "equip intent has no item" end
    local handled, reason = context.useProvider(provider, "equip", actor, intent.item, intent)
    if handled ~= nil then return handled, reason end
    if not provider.directNative then return false, reason end
    return Combat.startWeaponEquip(actor, intent.item, {
        token = intent.supervisorToken,
        valid = intent.validate or function()
            return not intent.supervisorToken or SC.ActionSupervisor.isCurrent(intent.supervisorToken)
        end,
        commit = intent.commit or function(effect) return effect() end,
    })
end

function Combat.equipActivity(actor)
    local drawing = equip.records[actor]
    if drawing and not drawing.cleaned then
        local status = Combat.weaponEquipStatus(actor, drawing.timedAction)
        if status == "active" then return "active", "weapon_equip", "equip_weapon", drawing.startedAt end
    end
    return "none"
end

function Combat.resetEquipment(actor)
    if actor ~= nil then
        Combat.cancelWeaponEquip(actor, nil, "runtime_reset")
    else
        for subject in pairs(equip.records) do Combat.cancelWeaponEquip(subject, nil, "runtime_reset") end
    end
end

function Combat.retireEquipment(actor)
    SC.Call.checked("native-actions", "retire-weapon-equip",
        Combat.cancelWeaponEquip, actor, nil, "actor_released")
    equip.records[actor] = nil
end

return Combat
