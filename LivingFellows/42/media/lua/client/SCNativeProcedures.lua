-- SPDX-License-Identifier: MIT

require "TimedActions/ISStitch"
require "TimedActions/ISDisinfect"
require "TimedActions/ISRemoveBullet"
require "TimedActions/ISRemoveGlass"
require "TimedActions/ISCleanBurn"
require "TimedActions/ISPlantainCataplasm"
require "TimedActions/ISComfreyCataplasm"
require "TimedActions/ISGarlicCataplasm"

local SC = LivingFellows
local procedures = {}
SC.NativeProcedures = procedures

local stock = {
    stitch_wound = function() return ISStitch end,
    remove_stitches = function() return ISStitch end,
    disinfect_wound = function() return ISDisinfect end,
    clean_burn = function() return ISCleanBurn end,
    remove_bullet = function() return ISRemoveBullet end,
    remove_glass = function() return ISRemoveGlass end,
    apply_plantain = function() return ISPlantainCataplasm end,
    apply_comfrey = function() return ISComfreyCataplasm end,
    apply_garlic = function() return ISGarlicCataplasm end,
}
local results = {
    stitch_wound = "wound_stitched",
    remove_stitches = "stitches_removed",
    disinfect_wound = "wound_disinfected",
    clean_burn = "burn_cleaned",
    remove_bullet = "bullet_removed",
    remove_glass = "glass_removed",
}
local partNumbers = {
    stitch_wound = { stitchTime = "getStitchTime", deepTime = "getDeepWoundTime", bleedingTime = "getBleedingTime" },
    remove_stitches = { stitchTime = "getStitchTime", deepTime = "getDeepWoundTime", bleedingTime = "getBleedingTime" },
    disinfect_wound = { alcohol = "getAlcoholLevel" },
    clean_burn = { burnTime = "getBurnTime", lastWash = "getLastTimeBurnWash" },
    remove_bullet = { deepTime = "getDeepWoundTime", bleedingTime = "getBleedingTime" },
    remove_glass = { deepTime = "getDeepWoundTime" },
}
local partFlags = {
    stitch_wound = { stitched = "stitched", stitchXp = "isGetStitchXp", glass = "haveGlass",
        deep = "isDeepWounded", bleeding = "bleeding", infected = "isInfectedWound" },
    remove_stitches = { stitched = "stitched", stitchXp = "isGetStitchXp",
        deep = "isDeepWounded", bleeding = "bleeding", infected = "isInfectedWound" },
    disinfect_wound = { infected = "isInfectedWound" },
    clean_burn = { needsWash = "isNeedBurnWash" },
    remove_bullet = { bullet = "haveBullet", deep = "isDeepWounded", bleeding = "bleeding" },
    remove_glass = { glass = "haveGlass" },
}

local function call(object, name, ...)
    return SC.GameplayUtil.call(object, name, ...)
end

local function number(object, name, ...)
    local value, okay = call(object, name, ...)
    value = okay and tonumber(value) or nil
    if value and value == value and value > -math.huge and value < math.huge then return value end
end

local function flag(object, name, ...)
    local value, okay = call(object, name, ...)
    if okay and type(value) == "boolean" then return value end
end

local function close(a, b)
    return a ~= nil and b ~= nil and math.abs(a - b) < 0.001
end

local function poultice(kind)
    local clinical = SC.MedicalProcedures
    return clinical and clinical.poultices and clinical.poultices[kind]
end

local function examine(helper, part, kind)
    local xp = call(helper, "getXp")
    local sample = {
        pain = number(part, "getAdditionalPain"),
        xp = number(xp, "getXP", Perks.Doctor),
        bandaged = flag(part, "bandaged"),
    }
    if sample.pain == nil or sample.xp == nil or sample.bandaged == nil then return nil end
    local herbal = poultice(kind)
    if herbal then
        sample.factor = number(part, herbal.factor)
        sample.splintFactor = number(part, "getSplintFactor")
        if sample.factor == nil or sample.splintFactor == nil then return nil end
        return sample
    end
    for field, method in pairs(partNumbers[kind]) do
        sample[field] = number(part, method)
        if sample[field] == nil then return nil end
    end
    for field, method in pairs(partFlags[kind]) do
        sample[field] = flag(part, method)
        if sample[field] == nil then return nil end
    end
    return sample
end

local function needRemains(patient, part, kind, before)
    if poultice(kind) then
        local index = number(part, "getIndex")
        local wound = index and SC.Medical.inspectWound(part, index)
        return wound ~= nil and SC.MedicalProcedures.poulticeNeeded(wound, kind)
    end
    if before.bandaged then return false end
    if kind == "stitch_wound" then return not before.stitched and not before.glass and before.deepTime > 0 end
    if kind == "remove_stitches" then return before.stitched and before.stitchTime >= 40 end
    if kind == "remove_glass" then return before.glass end
    if kind == "remove_bullet" then return before.bullet end
    if kind == "clean_burn" then return before.needsWash and before.burnTime > 0 end
    local index = number(part, "getIndex")
    return before.infected and index ~= nil
        and SC.MedicalProcedures.disinfectReady(patient, index, before.alcohol)
end

local function supplyAllowed(helper, kind, plan)
    local owner = SC.NativeMedicalActions
    local clinical = SC.MedicalProcedures
    for label, entry in pairs({ fresh = plan.fresh, consumable = plan.consumable,
            tool = plan.tool, needle = plan.needle, holder = plan.holder }) do
        local function allowed(item, ancestor)
            if not owner.firstAidSupplyOwned(helper, item) then return false end
            if (kind == "stitch_wound" or poultice(kind)) and label ~= "fresh" then
                return SC.MedicalMedicines.itemAllowed(helper, item, ancestor)
            end
            return clinical.itemAllowed(helper, item, entry.rank == 4, ancestor)
        end
        if not entry.item or not allowed(entry.item, false) then return false end
        for _, bag in ipairs(entry.ancestors or {}) do
            if not allowed(bag, true) then return false end
        end
        if label == "tool" or label == "needle" or label == "holder" then
            if (number(entry.item, "getCondition") or 0) <= 0 then return false end
        end
    end
    return true
end

local function itemsIn(container)
    local native = call(container, "getItems")
    if not native then return nil end
    local count = type(native) == "table" and #native or number(native, "size")
    if not count or count < 0 then return nil end
    local identities = {}
    for index = 0, count - 1 do
        local item = type(native) == "table" and native[index + 1] or call(native, "get", index)
        if not item then return nil end
        identities[item] = true
    end
    return identities
end

local function useReplacement(item, uses)
    local replacement, read = call(item, "getReplaceOnUseFullType")
    if not read then return nil, false end
    if type(replacement) == "string" and replacement ~= "" then return replacement, true end
    if uses == 1 and flag(item, "IsDrainable") then
        replacement, read = call(item, "getReplaceOnDeplete")
        if not read then return nil, false end
        if type(replacement) == "string" and replacement ~= ""
            and not string.find(replacement, ".", 1, true) then
            local module = call(item, "getModule")
            if type(module) ~= "string" or module == "" then return nil, false end
            replacement = module .. "." .. replacement
        end
    end
    return type(replacement) == "string" and replacement ~= "" and replacement or nil, true
end

local function stockInputs(action, kind, item)
    if kind == "stitch_wound" or kind == "remove_stitches" then
        return action.item == item and action.doIt == (kind == "stitch_wound")
    end
    if kind == "clean_burn" then return action.bandage == item end
    if kind == "disinfect_wound" then return action.alcohol == item end
    if poultice(kind) then return action.item == item end
    return kind ~= "remove_glass" or action.handPain == false
end

local function effectExpectation(helper, action, kind, plan, before)
    local level = number(helper, "getPerkLevel", Perks.Doctor)
    local doctor = tonumber(action.doctorLevel)
    local root = call(helper, "getInventory")
    if not level or not doctor or not root then return nil end
    local expected = { root = root, level = level, doctor = doctor, xp = 0 }
    local entry = plan.consumable
    if entry then
        local item = entry.item
        expected.item = item
        if call(item, "getContainer") ~= root then return nil end
        if poultice(kind) then
            if not SC.MedicalProcedures.poulticeItem(item, kind) then return nil end
            expected.items = itemsIn(root)
            if not expected.items or not expected.items[item] then return nil end
            expected.wholeItem = true
            return expected
        end
        if entry.kind == "fluid" then
            local fluid = call(item, "getFluidContainer")
            local amount = number(fluid, "getAmount")
            local properties = call(fluid, "getProperties")
            local alcohol = number(properties, "getAlcohol")
            local drainable = flag(item, "IsDrainable")
            local legacy = 0
            if drainable then legacy = number(item, "getAlcoholPower") end
            if not amount or not close(amount, entry.amount) or amount <= 0.15 or not alcohol
                or alcohol / amount + 0.001 < 0.4 or fluid ~= entry.fluid or drainable == nil or legacy == nil
                or not flag(item, "hasComponent", ComponentType and ComponentType.FluidContainer) then return nil end
            local power = 4 * alcohol / amount
            expected.fluid, expected.amount = fluid, amount
            expected.alcohol, expected.pain = before.alcohol + legacy + power, power * 13 - doctor / 2
            return expected
        end
        local uses = number(item, "getCurrentUses")
        if not uses or uses < 1 or entry.uses and entry.uses ~= uses then return nil end
        if kind == "clean_burn" and ((number(item, "getBandagePower") or 0) < 2 or flag(item, "isDirty"))
            or kind == "stitch_wound" and plan.suture ~= (call(item, "getType") == "SutureNeedle") then return nil end
        local replacement, read = useReplacement(item, uses)
        if not read then return nil end
        expected.items = itemsIn(root)
        if not expected.items or not expected.items[item] then return nil end
        expected.uses, expected.replacement = uses, replacement
        if kind == "disinfect_wound" then
            local power = number(item, "getAlcoholPower")
            if power ~= 4 or not flag(item, "IsDrainable")
                or not SC.GameplayUtil.instanceOf(item, "DrainableComboItem") then return nil end
            expected.alcohol, expected.pain = before.alcohol + power, power * 13 - doctor / 2
        end
    end
    if kind == "remove_bullet" then expected.xp, expected.pain = 20, 80 - doctor
    elseif kind == "remove_glass" then expected.xp, expected.pain = 15, 30 - doctor
    elseif kind == "clean_burn" then expected.xp, expected.pain = 10, 60 - doctor
    elseif kind == "stitch_wound" or kind == "remove_stitches" then
        local base = 5
        if kind == "stitch_wound" then
            local hasHolder = flag(root, "contains", "SutureNeedleHolder")
            if hasHolder == nil then return nil end
            local suture = call(expected.item, "getType") == "SutureNeedle"
            base = (hasHolder or suture) and 10 or 20
        end
        expected.pain = math.max(0, base - doctor)
        expected.xp = before.stitchXp and 15 or 0
    end
    return expected
end

local function verifyDebit(expected, receipt)
    local item, root = expected.item, expected.root
    if not item then return true end
    local owner, ownerRead = call(item, "getContainer")
    if expected.fluid then
        receipt.amountBefore, receipt.amountAfter = expected.amount, number(expected.fluid, "getAmount")
        return ownerRead and owner == root and SC.GameplayUtil.containerContainsIdentity(root, item) == true
            and call(item, "getFluidContainer") == expected.fluid and close(receipt.amountAfter, expected.amount - 0.15)
    end
    local after = itemsIn(root)
    if not after then return false end
    local additions = {}
    for added in pairs(after) do
        if not expected.items[added] then additions[#additions + 1] = added end
    end
    receipt.returnedItems = additions
    if expected.wholeItem then
        receipt.itemRemoved = ownerRead and owner ~= root and not after[item]
        if not receipt.itemRemoved or #additions > 0 then return false end
        for original in pairs(expected.items) do
            if original ~= item and not after[original] then return false end
        end
        return true
    end
    receipt.usesBefore, receipt.usesAfter = expected.uses, number(item, "getCurrentUses")
    if not ownerRead or receipt.usesAfter ~= expected.uses - 1 then return false end
    if receipt.usesAfter == 0 then
        if owner ~= nil or after[item] then return false end
    elseif owner ~= root or not after[item] then return false end
    if expected.replacement then
        return #additions == 1 and call(additions[1], "getFullType") == expected.replacement
    end
    return #additions == 0
end

local function verifyBody(kind, before, after, expected)
    if expected.wholeItem then
        local strength = expected.doctor + 1
        return before.factor == 0 and after.factor >= 10 + strength * 0.5 - 0.001
            and after.factor <= 10 + strength + 0.001
            and before.bandaged == after.bandaged and close(after.splintFactor, before.splintFactor)
            and close(after.xp, before.xp) and close(after.pain, before.pain)
    end
    if not close(after.pain, before.pain + expected.pain) or after.bandaged then return false end
    local gain = after.xp - before.xp
    if gain < 0 or expected.xp == 0 and not close(gain, 0)
        or expected.xp > 0 and expected.level < 10 and gain <= 0 then return false end
    if kind == "remove_bullet" then
        return not after.bullet and after.deep and after.deepTime > 0 and after.bleedingTime > 0
    elseif kind == "remove_glass" then
        return not after.glass and close(after.deepTime, before.deepTime)
    elseif kind == "clean_burn" then
        return not after.needsWash and close(after.burnTime, before.burnTime) and close(after.lastWash, before.burnTime)
    elseif kind == "disinfect_wound" then
        return close(after.alcohol, expected.alcohol) and after.infected == before.infected
    elseif kind == "remove_stitches" then
        return not after.stitched and after.stitchTime == 0 and after.stitchXp == before.stitchXp
            and after.deep == before.deep and close(after.deepTime, before.deepTime)
            and after.bleeding == before.bleeding and close(after.bleedingTime, before.bleedingTime)
    end
    local scale = (expected.doctor + 1) / 2
    return after.stitched and not after.stitchXp and not after.deep and not after.bleeding
        and after.deepTime == 0 and after.bleedingTime == 0
        and after.stitchTime >= 2 * scale - 0.001 and after.stitchTime <= 5 * scale + 0.001
end

local function perform(helper, patient, part, kind, plan, stockComplete, action)
    local receipt = { kind = kind, invoked = false, before = examine(helper, part, kind) }
    if not receipt.before or not needRemains(patient, part, kind, receipt.before)
        or not stockInputs(action, kind, plan.consumable and plan.consumable.item)
        or not supplyAllowed(helper, kind, plan) then
        return false, "medical_need_or_supply_changed", receipt
    end
    local expected = effectExpectation(helper, action, kind, plan, receipt.before)
    if not expected then return false, "medical_native_proof_unavailable", receipt end

    receipt.invoked, receipt.xpRequested = true, expected.xp
    local ran, complete = pcall(stockComplete, action)
    receipt.after = examine(helper, part, kind)
    receipt.debitVerified = verifyDebit(expected, receipt)
    receipt.bodyVerified = receipt.after ~= nil and verifyBody(kind, receipt.before, receipt.after, expected)
    receipt.item = expected.item
    receipt.changed = receipt.usesAfter ~= receipt.usesBefore or receipt.amountAfter ~= receipt.amountBefore
        or #(receipt.returnedItems or {}) > 0 or receipt.itemRemoved == true
    if receipt.after then
        for field, value in pairs(receipt.before) do
            if receipt.after[field] ~= value then receipt.changed = true; break end
        end
    end
    if not ran or complete ~= true or not receipt.bodyVerified or not receipt.debitVerified then
        return false, "medical_native_procedure_unverified", receipt
    end
    local herbal = poultice(kind)
    if herbal then
        -- The stock actions grant no XP. Reward this verified medic procedure
        -- once, after the engine has removed the exact item and set its factor.
        local xp = call(helper, "getXp")
        receipt.xpRequested = 1
        call(xp, "AddXP", Perks.Doctor, receipt.xpRequested, true, true, false, false)
        if SC.Dialogue and SC.Dialogue.sayNearPlayer then
            pcall(SC.Dialogue.sayNearPlayer, helper, "medic.poultice.apply")
        end
        return true, herbal.result, receipt
    end
    return true, results[kind], receipt
end

function procedures.start(helper, patient, part, kind, plan, options)
    local owner = SC.NativeMedicalActions
    local class = stock[kind] and stock[kind]()
    if not owner or type(owner.startOwnedFirstAid) ~= "function"
        or type(class) ~= "table" or type(class.new) ~= "function"
        or not helper or not patient or not part or not Perks or not Perks.Doctor or not ISHealthPanel
        or type(options) ~= "table" or type(options.valid) ~= "function" or type(options.commit) ~= "function"
        or plan ~= nil and type(plan) ~= "table"
        or kind ~= "remove_stitches" and (not plan or plan.kind ~= kind or not (plan.fresh or poultice(kind))) then
        return false, "medical_native_procedure_unavailable"
    end
    plan = plan or {}
    local item = plan.consumable and plan.consumable.item
    if ((kind == "remove_glass" or kind == "remove_bullet") and not plan.tool)
        or ((kind == "stitch_wound" or kind == "disinfect_wound" or kind == "clean_burn"
            or poultice(kind)) and not item)
        or kind == "stitch_wound" and not plan.suture and not plan.needle
        or kind == "remove_stitches" and item or item and plan.fresh and plan.fresh.item == item then
        return false, "medical_native_procedure_supply_unavailable"
    end

    local created, action
    if kind == "stitch_wound" or kind == "remove_stitches" then
        created, action = pcall(class.new, class, helper, patient, item, part, kind == "stitch_wound")
    elseif kind == "clean_burn" or kind == "disinfect_wound" or poultice(kind) then
        created, action = pcall(class.new, class, helper, patient, item, part)
    elseif kind == "remove_glass" then
        created, action = pcall(class.new, class, helper, patient, part, false)
    else
        created, action = pcall(class.new, class, helper, patient, part)
    end
    if not created or not action or not stockInputs(action, kind, item) then
        return false, "medical_native_procedure_creation_failed"
    end

    local inputs = {}
    if item then inputs[#inputs + 1] = item end
    if plan.holder then inputs[#inputs + 1] = plan.holder.item end
    return owner.startOwnedFirstAid(helper, patient, part, kind, action, inputs, {
        token = options.token,
        valid = options.valid,
        commit = options.commit,
        afterStaging = function(staged)
            if kind == "stitch_wound" then staged.maxTime = staged:getDuration() end
            local sample = examine(helper, part, kind)
            return sample ~= nil and needRemains(patient, part, kind, sample)
                and supplyAllowed(helper, kind, plan)
        end,
        performEffect = function(stockComplete, nativeAction)
            return perform(helper, patient, part, kind, plan, stockComplete, nativeAction)
        end,
    })
end

return procedures
