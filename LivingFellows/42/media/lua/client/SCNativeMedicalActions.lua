-- SPDX-License-Identifier: MIT
-- Native first aid owns the timed action and its stock treatment receipt.
local SC = LivingFellows
local Medical = {}
SC.NativeMedicalActions = Medical

local context
local function invoke(object, name, ...)
    return SC.Call.method(object, name, ...)
end
local nativeListGet = SC.NativeActionSupport.nativeListGet
local Carried = SC.NativeCarriedActions

local firstAid = {
    records = setmetatable({}, { __mode = "k" }),
    splintSupports = { Plank = true, TreeBranch2 = true, WoodenStick2 = true,
        TreeBranch = true, WoodenStick = true },
}

function Medical.configure(value)
    context = value
end

function firstAid.partMatches(record)
    local read, body = invoke(record.patient, "getBodyDamage")
    local typed, partType = invoke(record.part, "getType")
    if not read or not typed or not partType then return false end
    local found, current = invoke(body, "getBodyPart", partType)
    return found and current == record.part
end

function firstAid.observe(record)
    local xpRead, xpModel = invoke(record.actor, "getXp")
    local earned, score = invoke(xpModel, "getXP", Perks.Doctor)
    if not xpRead or not earned or not tonumber(score) then return nil end
    local part = record.part
    if record.splint then
        local stateRead, active = invoke(part, "isSplint")
        local amountRead, factor = invoke(part, "getSplintFactor")
        local typeRead, fullType = invoke(part, "getSplintItem")
        local flagRead, eligible = invoke(part, "isGetSplintXp")
        if not stateRead or not amountRead or not typeRead or not flagRead
            or type(active) ~= "boolean" or type(eligible) ~= "boolean"
            or not tonumber(factor) then return nil end
        return { attached = active, amount = tonumber(factor), fullType = fullType,
            eligible = eligible, xp = tonumber(score) }
    end
    local stateRead, active = invoke(part, "bandaged")
    local amountRead, life = invoke(part, "getBandageLife")
    local typeRead, fullType = invoke(part, "getBandageType")
    local bleedRead, bleeding = invoke(part, "bleeding")
    local flagRead, eligible = invoke(part, "isGetBandageXp")
    if not stateRead or not amountRead or not typeRead or not bleedRead or not flagRead
        or type(active) ~= "boolean" or type(bleeding) ~= "boolean"
        or type(eligible) ~= "boolean" or not tonumber(life) then return nil end
    return { attached = active, amount = tonumber(life), fullType = fullType,
        eligible = eligible, bleeding = bleeding, xp = tonumber(score) }
end

function firstAid.actualItems(inventory)
    local read, items = invoke(inventory, "getItems")
    if not read or items == nil then return nil end
    local count
    if type(items) == "table" then
        count = #items
    else
        local sizeRead, size = invoke(items, "size")
        if sizeRead then count = tonumber(size) end
    end
    if not count or count < 0 then return nil end
    local entries = {}
    for index = 0, count - 1 do
        local item = nativeListGet(items, index)
        if not item then return nil end
        entries[item] = true
    end
    return entries
end

function firstAid.removalOutputs(record, before)
    local fullType = before.fullType
    if not fullType then return {} end
    if record.splint then
        local expected = { [fullType] = 1 }
        if fullType ~= "Base.Splint" then expected["Base.RippedSheets"] = (expected["Base.RippedSheets"] or 0) + 1 end
        return expected
    end
    if before.amount > 0 then return { [fullType] = 1 } end

    local reusableRead, reusable = invoke(record.removalScript, "hasTag",
        ItemTag and ItemTag.REUSABLE_BANDAGE)
    local disappearRead, disappears = invoke(record.removalScript, "isDisappearOnUse")
    if not reusableRead or type(reusable) ~= "boolean" or not disappearRead
        or type(disappears) ~= "boolean" then return nil end
    if reusable or not disappears then return { [fullType] = 1 } end

    -- The game calls UseAndSync on a spent clean dressing and may create
    -- its script-declared dirty replacement. A dirty dressing already tagged
    -- as reusable is returned unchanged.
    local replacementRead, replacement = invoke(record.removalScript, "getReplaceOnUse")
    if not replacementRead then return nil end
    local expected = {}
    if type(replacement) == "string" and replacement ~= "" then
        if not string.find(replacement, ".", 1, true) then
            local moduleRead, module = invoke(record.removalScript, "getModuleName")
            if not moduleRead or type(module) ~= "string" or module == "" then return nil end
            replacement = module .. "." .. replacement
        end
        expected[replacement] = 1
    end
    return expected
end

function firstAid.verify(record, before, after, returned, expected)
    local xpDelta = after.xp - before.xp
    local expectedXp = record.apply and before.eligible and not record.dirty
    local xpOkay = xpDelta >= 0 and (expectedXp
        and (record.doctorLevel >= 10 or xpDelta > 0) or not expectedXp and xpDelta == 0)
    if not xpOkay or after.eligible ~= (not record.apply and before.eligible) then
        return false, "first_aid_xp_unverified"
    end
    if not record.apply then
        if after.attached or after.amount ~= 0 then return false, "first_aid_removal_unverified" end
        for _, item in ipairs(returned) do
            local _, fullType = invoke(item, "getFullType")
            if not expected[fullType] or expected[fullType] == 0 then
                return false, "first_aid_return_unverified"
            end
            expected[fullType] = expected[fullType] - 1
        end
        for _, count in pairs(expected) do
            if count ~= 0 then return false, "first_aid_return_unverified" end
        end
        return true, record.splint and "splint_removed" or "bandage_removed"
    end
    if not Carried.consumed(record, record.item)
        or record.sheet and not Carried.consumed(record, record.sheet) then
        return false, "first_aid_consumption_unverified"
    end
    if not after.attached or after.fullType ~= record.itemType then
        return false, "first_aid_attachment_unverified"
    end
    if record.splint then
        if math.abs(after.amount - (record.timedAction.doctorLevel + 1) / 2) > 0.01 then
            return false, "first_aid_splint_factor_unverified"
        end
        return true, "splinted"
    end
    if after.bleeding then return false, "first_aid_bleeding_unverified" end
    if record.dirty and after.amount ~= 0 or not record.dirty and (after.amount <= 0
            or after.amount < record.bandagePower + (record.timedAction.doctorLevel + 1) * 0.5 - 0.01
            or after.amount > record.bandagePower + record.timedAction.doctorLevel + 1 + 0.01) then
        return false, "first_aid_bandage_life_unverified"
    end
    return true, "bandaged"
end

function firstAid.clearPresentation(record, action)
    if record.presentationCleared or not record.startAttempted then return end
    record.presentationCleared = true
    invoke(action, "stopSound")
    for _, item in ipairs(record.inputs) do invoke(item, "setJobDelta", 0) end
    if record.clearPresentation then pcall(record.clearPresentation, action) end
    if ISHealthPanel and type(ISHealthPanel.setBodyPartActionForPlayer) == "function" then
        pcall(ISHealthPanel.setBodyPartActionForPlayer, record.patient, record.part, nil, nil, nil)
    end
end

function firstAid.snapshot(record)
    return {
        actionToken = record.timedAction, ownerToken = record.ownerToken, helper = record.actor,
        patient = record.patient, part = record.part, kind = record.operation, item = record.item,
        sheet = record.sheet, started = record.started == true, startAttempted = record.startAttempted == true,
        attempted = record.attempted == true,
        invoked = record.invoked == true, achieved = record.achieved == true,
        uncertain = record.invoked == true and record.achieved ~= true,
        changed = record.changed == true, before = record.before, after = record.after,
        returnedItems = record.returnedItems, clinical = record.clinicalReceipt,
    }
end

function firstAid.keepsInputs(record)
    for _, item in ipairs(record.inputs) do
        if not Carried.rootOwns(record, item) then return false end
    end
    return true
end

function firstAid.wrap(record, action, options)
    local stockValid, stockStart, stockComplete, stockPerform =
        action.isValid, action.start, action.complete, action.perform

    action.isValid = function(self)
        if record.cancelled then return false end
        if record.achieved then return true end
        if record.reason or self.character ~= record.actor
            or self.otherPlayer ~= record.patient or self.bodyPart ~= record.part
            or not firstAid.keepsInputs(record)
            or not record.clinicalEffect and (self.doIt ~= record.apply
                or not record.splint and self.item ~= record.item
                or record.splint and (self.plank ~= record.item or self.rippedSheet ~= record.sheet)) then
            return false
        end
        local read, manipulating = invoke(record.part, "manipulatingUsername")
        if not read or manipulating ~= nil then
            record.reason = "first_aid_part_busy"
            return false
        end
        local checked, valid, reason = pcall(options.valid, self)
        if not checked or valid ~= true then
            record.reason = checked and reason or "first_aid_context_changed"
            return false
        end
        local stockChecked, stockReady = pcall(stockValid, self)
        if not stockChecked then record.reason = "first_aid_native_validation_failed" end
        return stockChecked and stockReady == true
    end

    action.start = function(self)
        if record.startAttempted or not self:isValid() then return end
        record.startAttempted = true
        local okay = pcall(stockStart, self)
        record.started = okay
        if not okay then record.reason = "first_aid_native_start_failed" end
    end

    action.complete = function(self)
        if record.attempted then return record.achieved == true end
        record.attempted = true
        if not record.started or not context.tracked(record.actor, record)
            or not self:isValid() or not firstAid.partMatches(record) then
            record.reason = record.reason or "first_aid_inputs_changed"
            return false
        end
        local function effect()
            if record.invoked or not context.tracked(record.actor, record)
                or not self:isValid() or not firstAid.partMatches(record) then
                return false, record.reason or "first_aid_inputs_changed", firstAid.snapshot(record)
            end
            if record.clinicalEffect then
                -- Latch at the native call boundary, even if the verifier
                -- throws before returning physical proof.
                local function completeStock(currentAction)
                    if record.invoked then return false end
                    record.invoked = true
                    return stockComplete(currentAction)
                end
                local ok, verified, why, result = pcall(record.clinicalEffect, completeStock, self)
                if ok then record.clinicalReceipt = result end
                record.changed = record.clinicalReceipt and record.clinicalReceipt.changed == true
                record.achieved = ok and verified == true and record.invoked == true
                record.reason = ok and why or "medical_native_effect_unverified"
                SC.GameplayUtil.touchInventoryIndex(record.inventory)
                return record.achieved, record.reason, firstAid.snapshot(record)
            end
            local before = firstAid.observe(record)
            if not before or before.attached == record.apply
                or not record.apply and before.fullType ~= record.removalType then
                return false, "first_aid_effect_precondition_changed", firstAid.snapshot(record)
            end
            local expected, inventoryBefore
            if not record.apply then
                expected = firstAid.removalOutputs(record, before)
                if not expected then
                    return false, "first_aid_return_type_unavailable", firstAid.snapshot(record)
                end
                inventoryBefore = firstAid.actualItems(record.inventory)
                if not inventoryBefore then
                    return false, "first_aid_return_inventory_unavailable", firstAid.snapshot(record)
                end
            end
            record.before, record.invoked = before, true
            local called, completed = pcall(stockComplete, self)
            local after = firstAid.observe(record)
            local returned = {}
            local inventoryAfter = inventoryBefore and firstAid.actualItems(record.inventory)
            for added in pairs(inventoryAfter or {}) do
                if not inventoryBefore[added] then returned[#returned + 1] = added end
            end
            record.after, record.returnedItems = after, returned
            record.changed = #returned > 0 or record.item ~= nil and not Carried.rootOwns(record, record.item)
                or record.sheet ~= nil and not Carried.rootOwns(record, record.sheet)
                or after ~= nil and (after.attached ~= before.attached or after.fullType ~= before.fullType
                    or after.amount ~= before.amount or after.bleeding ~= before.bleeding or after.xp ~= before.xp)
            SC.GameplayUtil.touchInventoryIndex(record.inventory)
            if not called or completed ~= true or not after or inventoryBefore and not inventoryAfter then
                record.reason = "first_aid_native_effect_unverified"
                return false, record.reason, firstAid.snapshot(record)
            end
            record.achieved, record.reason = firstAid.verify(record, before, after, returned, expected)
            return record.achieved, record.reason, firstAid.snapshot(record)
        end
        local called, accepted, reason = pcall(options.commit, effect, self)
        if not called or accepted ~= true or not record.invoked or not record.achieved then
            if record.achieved then record.reason = nil end
            record.achieved = false
            record.reason = record.reason or (called and reason) or "first_aid_commit_failed"
            return false
        end
        return true
    end

    action.stop = function(self)
        firstAid.clearPresentation(record, self)
        record.reason = record.reason or "first_aid_interrupted"
        -- Stock stop resets every entry in the doctor's queue.
        Carried.stopQueueAction(record, self)
    end

    action.perform = function(self)
        if not pcall(stockPerform, self) then
            firstAid.clearPresentation(record, self)
            Carried.stopQueueAction(record, self)
            record.reason = record.reason or "first_aid_native_perform_failed"
        else
            record.presentationCleared = true
        end
    end
end


function Medical.firstAidSupplyOwned(helper, item)
    local read, inventory = invoke(helper, "getInventory")
    return read and inventory ~= nil and Carried.ownsItem({ inventory = inventory }, item) == true
end

function firstAid.canStart(helper, options)
    if (type(isClient) == "function" and isClient()) or (type(isServer) == "function" and isServer()) then
        return false, "first_aid_singleplayer_required"
    end
    local localRead, localDoctor = invoke(helper, "isLocalPlayer")
    if not localRead or localDoctor == true and options.allowLocal ~= true then
        return false, "first_aid_companion_required"
    end
    local prior = firstAid.records[helper]
    if prior and not prior.cleaned then return false, "first_aid_busy" end
    local occupied = context.activity(helper)
    if occupied ~= "none" then return false, "first_aid_busy" end
    return true
end

function firstAid.launch(record, action, options)
    if not action or not tonumber(action.maxTime) or tonumber(action.maxTime) <= 0
        or type(action.complete) ~= "function" or type(action.isValid) ~= "function"
        or type(action.start) ~= "function" or type(action.perform) ~= "function" then
        return false, "first_aid_native_creation_failed"
    end
    local helper = record.actor
    record.timedAction = action
    firstAid.wrap(record, action, options)
    firstAid.records[helper] = record
    for _, item in ipairs(record.inputs) do
        if not Carried.stage(record, item) then
            record.reason = "first_aid_inventory_stage_failed"
            break
        end
    end
    if not record.reason and options.afterStaging then
        local ok, valid, why = pcall(options.afterStaging, action)
        if not ok or valid ~= true then record.reason = why or "first_aid_inputs_invalid" end
    end
    if not record.reason then
        local queued, reason = Carried.enqueue(record, action)
        if queued then return true, "first_aid_started", action end
        record.reason = record.reason or reason
    end
    if context.tracked(helper, record) then
        record.cancelled = true
        return false, record.reason, action
    end
    firstAid.clearPresentation(record, action)
    if Carried.restore(record) then
        if record.startAttempted then
            record.cleaned = true
            return false, record.reason, action
        end
        firstAid.records[helper] = nil
        return false, record.reason
    end
    return false, "first_aid_inventory_restore_pending", action
end

function Medical.startOwnedFirstAid(helper, patient, part, kind, action, inputs, options)
    if not helper or not patient or not part or type(kind) ~= "string"
        or type(action) ~= "table" or type(inputs) ~= "table" or type(options) ~= "table"
        or type(options.valid) ~= "function" or type(options.commit) ~= "function"
        or type(options.performEffect) ~= "function" then return false, "first_aid_intent_invalid" end
    local ready, why = firstAid.canStart(helper, options)
    if not ready then return false, why end
    local read, inventory = invoke(helper, "getInventory")
    if not read or not inventory then return false, "first_aid_doctor_unavailable" end
    local record = { actor = helper, patient = patient, part = part, operation = kind,
        kind = "first_aid", inputs = inputs, inventory = inventory, staged = {},
        ownerToken = options.token, clinicalEffect = options.performEffect,
        clearPresentation = options.clearPresentation, startedAt = context.now() }
    if not firstAid.partMatches(record) then return false, "first_aid_part_unavailable" end
    return firstAid.launch(record, action, options)
end

function Medical.startFirstAid(helper, patient, part, kind, item, options)
    local apply = kind == "bandage" or kind == "splint"
    local splint = kind == "splint" or kind == "remove_splint"
    if not helper or not patient or not part or not (apply or kind == "remove_bandage" or splint)
        or type(options) ~= "table" or type(options.valid) ~= "function"
        or type(options.commit) ~= "function" or (item ~= nil) ~= apply then
        return false, "first_aid_intent_invalid"
    end
    local ready, why = firstAid.canStart(helper, options)
    if not ready then return false, why end
    local stock = splint and ISSplint or ISApplyBandage
    if type(stock) ~= "table" or type(stock.new) ~= "function"
        or not ISHealthPanel or not ISMedicalCheckAction or not Perks or not Perks.Doctor then
        return false, "first_aid_native_unavailable"
    end
    local inventoryRead, inventory = invoke(helper, "getInventory")
    local levelRead, level = invoke(helper, "getPerkLevel", Perks.Doctor)
    if not inventoryRead or not inventory or not levelRead or not tonumber(level) then
        return false, "first_aid_doctor_unavailable"
    end
    local sheet = options.rippedSheet
    if sheet and (kind ~= "splint" or sheet == item) then return false, "first_aid_inputs_invalid" end
    local record = { actor = helper, patient = patient, part = part, operation = kind,
        kind = "first_aid", item = item, sheet = sheet, inventory = inventory,
        apply = apply, splint = splint, staged = {}, inputs = { item, sheet }, ownerToken = options.token,
        doctorLevel = tonumber(level), startedAt = context.now() }
    local before = firstAid.partMatches(record) and firstAid.observe(record) or nil
    if not before or before.attached == apply then return false, "first_aid_part_unavailable" end
    if apply then
        local typeRead, itemType = invoke(item, "getType")
        local fullTypeRead, fullType = invoke(item, "getFullType")
        if not typeRead or type(itemType) ~= "string" or not fullTypeRead or type(fullType) ~= "string" then
            return false, "first_aid_inputs_invalid"
        end
        record.itemType = fullType
        if splint then
            local sheetRead, sheetType = invoke(sheet, "getType")
            if (not sheet and fullType ~= "Base.Splint")
                or sheet and (not firstAid.splintSupports[itemType] or not sheetRead or sheetType ~= "RippedSheets") then
                return false, "first_aid_inputs_invalid"
            end
        else
            local powerRead, power = invoke(item, "getBandagePower")
            if not powerRead or not tonumber(power) or tonumber(power) <= 0 then
                return false, "first_aid_inputs_invalid"
            end
            record.bandagePower, record.dirty = tonumber(power), string.find(itemType, "Dirty", 1, true) ~= nil
        end
    else
        record.removalType = before.fullType
        if splint or before.fullType ~= nil then
            local scripts = type(getScriptManager) == "function" and getScriptManager()
            local found, script = invoke(scripts, "FindItem", before.fullType)
            if type(before.fullType) ~= "string" or before.fullType == "" or not found or not script then
                return false, "first_aid_return_type_unavailable"
            end
            record.removalScript = script
        end
    end
    local created, action
    if splint then created, action = pcall(stock.new, stock, helper, patient, sheet, item, part, apply)
    else created, action = pcall(stock.new, stock, helper, patient, item, part, apply) end
    if not created then return false, "first_aid_native_creation_failed" end
    return firstAid.launch(record, action, options)
end

function Medical.firstAidStatus(helper, actionToken)
    local record = helper and firstAid.records[helper] or nil
    if not record then return "none" end
    if actionToken ~= nil and actionToken ~= record.timedAction then return "different" end
    if context.tracked(helper, record) then return "active", record.reason, firstAid.snapshot(record) end
    if not record.cleaned then
        firstAid.clearPresentation(record, record.timedAction)
        if not Carried.restore(record) then return "active", "first_aid_inventory_restore_pending", firstAid.snapshot(record) end
        record.cleaned = true
    end
    return record.achieved and "completed" or "failed",
        record.reason or "first_aid_interrupted", firstAid.snapshot(record)
end

function Medical.cancelFirstAid(helper, actionToken, reason)
    local record = helper and firstAid.records[helper] or nil
    if not record or actionToken ~= nil and actionToken ~= record.timedAction then
        return true, "first_aid_no_longer_owned"
    end
    if not record.cleaned then
        record.cancelled = true
        record.reason = record.reason or reason or "first_aid_cancelled"
        local action = record.timedAction
        if action and type(action.SC_onFirstAidCancelled) == "function" then
            pcall(action.SC_onFirstAidCancelled, action)
        end
        if context.tracked(helper, record) then
            Carried.stopQueueAction(record, record.timedAction)
            if context.tracked(helper, record) then return false, "first_aid_cancel_pending" end
        end
        firstAid.clearPresentation(record, record.timedAction)
        if not Carried.restore(record) then return false, "first_aid_inventory_restore_pending" end
        record.cleaned = true
    end
    local receipt = firstAid.snapshot(record)
    -- The owner may need to quarantine a partially applied result after a
    -- generic urgent interrupt. Keep the receipt after releasing the queue.
    if reason == "runtime_reset" or reason == "actor_released" then firstAid.records[helper] = nil end
    return true, record.reason or "first_aid_no_longer_owned", receipt
end

function Medical.activity(actor)
    local aid = firstAid.records[actor]
    if aid and not aid.cleaned then
        return context.tracked(actor, aid) and "active" or "result_pending",
            "first_aid", aid.operation, aid.startedAt
    end
    return "none"
end

function Medical.reset(actor)
    if actor ~= nil then
        Medical.cancelFirstAid(actor, nil, "runtime_reset")
    else
        for helper in pairs(firstAid.records) do Medical.cancelFirstAid(helper, nil, "runtime_reset") end
    end
end

function Medical.retireActor(actor)
    SC.Call.checked("native-actions", "retire-first-aid",
        Medical.cancelFirstAid, actor, nil, "actor_released")
    firstAid.records[actor] = nil
end

return Medical
