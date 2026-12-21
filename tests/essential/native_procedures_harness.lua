-- SPDX-License-Identifier: MIT
-- Actual Build 42.22.2 timed actions with deterministic engine boundaries.
local SC = LivingFellows
local f, adapter, owner = SC.TestFixture, SC.NativeProcedures, SC.NativeMedicalActions
local checks = 0
local function check(value, reason)
    checks = checks + 1
    assert(value, "native procedure " .. checks .. ": " .. reason)
end

Perks.Doctor = "Doctor"
CharacterTrait.HEMOPHOBIC = "Hemophobic"
BodyPartType = { Groin = 11, ToIndex = function(value) return value end }
ComponentType = { FluidContainer = "fluid" }
function isMultiplayer() return false end
function getText(key) return key end
function ZombRandFloat(lower, upper) return (lower + upper) / 2 end
function ZombRand() return 1 end
function sendItemStats() end
SC.PersonalItems = { isProtected = function(item) return item.protected == true end }
SC.MedicKit.mayUseContents = function(_, bag) return bag.issuedKit == true end
ISMedicalCheckAction = {}
ISHealthPanel = {
    DidPatientMove = function(helper, patient, x, y)
        return helper ~= patient and (patient:getX() ~= x or patient:getY() ~= y)
    end,
    getBandageType = function() return "Hand" end,
    setBodyPartActionForPlayer = function(_, part, action) part.displayedAction = action end,
}

local function newActor(id, x)
    local actor = f.actor(id, x, 4, {})
    local native = {}
    function native:add(action) self[#self + 1] = action end
    function native:contains(action)
        for _, known in ipairs(self) do if known == action then return true end end
        return false
    end
    function native:remove(action)
        for index, known in ipairs(self) do
            if known == action then table.remove(self, index); return end
        end
    end
    function native:isEmpty() return #self == 0 end
    actor.characterActions, actor.doctorXp = native, 0
    function actor:getCharacterActions() return self.characterActions end
    function actor:isLocalPlayer() return self.localPlayer == true end
    function actor:isTimedActionInstant() return false end
    function actor:getPerkLevel() return 2 end
    function actor:getXp()
        return {
            getXP = function() return self.doctorXp end,
            AddXP = function(_, perk, amount) assert(perk == Perks.Doctor); self.doctorXp = self.doctorXp + amount end,
        }
    end
    function actor:hasTrait() return false end
    function actor:SetVariable(key, value) self[key] = value end
    function actor:reportEvent(event) self.lastEvent = event end
    function actor:playSound() return 1 end
    function actor:getEmitter() return { isPlaying = function() return false end } end
    return actor
end

local stockEffects, partial = 0, false
function addXp(helper, perk, xp)
    assert(perk == Perks.Doctor)
    helper.doctorXp = helper.doctorXp + xp
end
function syncBodyPart()
    stockEffects = stockEffects + 1
    if partial then error("failure after native effect") end
end

local function newItem(kind, values)
    local item = f.item(kind, "Item", values or {})
    function item:getModule() return "Base" end
    function item:getBandagePower() return self.bandagePower or 4 end
    function item:getCurrentUses() return self.uses end
    function item:getAlcoholPower() return self.alcoholPower or 0 end
    function item:IsDrainable() return self.drainable == true end
    function item:hasComponent(component) return component == ComponentType.FluidContainer and self.fluid ~= nil end
    function item:getFluidContainer() return self.fluid end
    function item:getReplaceOnUseFullType() return self.replacement end
    function item:getReplaceOnDeplete() return self.replacementOnDeplete end
    function item:setJobDelta(delta) self.progress = delta end
    function item:setJobType() end
    function item:UseAndSync()
        local source = assert(self:getContainer())
        self.uses = self.uses - 1
        if self.replacement then source:AddItem(newItem(self.replacement)) end
        if self.uses == 0 then source:Remove(self) end
    end
    return item
end

local function wound(patient)
    local part = { pain = 4, alcohol = 0, deepTime = 12, bleedTime = 10, burnTime = 28, lastWash = 0,
        stitchTime = 0, bandage = false, bullet = false, glass = false, stitch = false,
        getStitchXp = true, infected = false, needWash = false }
    function part:getType() return "Hand_L" end
    function part:getIndex() return 0 end
    function part:manipulatingUsername() return nil end
    function part:bandaged() return self.bandage end
    function part:haveBullet() return self.bullet end
    function part:setHaveBullet(value)
        self.bullet = value
        if not value then self.deepTime, self.bleedTime = 16, 19 end
    end
    function part:haveGlass() return self.glass end
    function part:setHaveGlass(value) self.glass = value end
    function part:isDeepWounded() return self.deepTime > 0 end
    function part:getDeepWoundTime() return self.deepTime end
    function part:bleeding() return self.bleedTime > 0 end
    function part:getBleedingTime() return self.bleedTime end
    function part:getAdditionalPain() return self.pain end
    function part:setAdditionalPain(amount) self.pain = amount end
    function part:stitched() return self.stitch end
    function part:setStitched(value)
        self.stitch = value
        if value then self.getStitchXp, self.deepTime, self.bleedTime = false, 0, 0
        else self.stitchTime = 0 end
    end
    function part:isGetStitchXp() return self.getStitchXp end
    function part:getStitchTime() return self.stitchTime end
    function part:setStitchTime(value) self.stitchTime = value end
    function part:isInfectedWound() return self.infected end
    function part:setInfectedWound(value) self.infected = value end
    function part:getAlcoholLevel() return self.alcohol end
    function part:setAlcoholLevel(level) self.alcohol = level end
    function part:getBurnTime() return self.burnTime end
    function part:getLastTimeBurnWash() return self.lastWash end
    function part:isNeedBurnWash() return self.needWash end
    function part:setNeedBurnWash(value)
        self.needWash = value
        if not value then self.lastWash = self.burnTime end
    end
    local damage = patient:getBodyDamage()
    function damage:getBodyPart(partType) if partType == part:getType() then return part end end
    return part
end

local helper, patient = newActor("medic", 4), newActor("patient", 5)
local part, pocket = wound(patient), f.inventory({})
local inventory = helper:getInventory()
local bag = newItem("Base.Bag_ALICEpack", { nestedInventory = pocket, issuedKit = true })
bag:getModData().LF_MedicKitLoan = "owned loan"
function pocket:getContainingItem() return bag end
inventory:AddItem(bag)
local function supply(kind, container, values)
    local item = newItem(kind, values)
    container:AddItem(item)
    return item
end
local fresh = supply("Base.Bandage", pocket)
local tool = supply("Base.Tweezers", pocket)
local function fromPocket(item, kind)
    return { item = item, kind = kind, source = pocket, ancestors = { bag } }
end
local valid = true
local options = {
    token = "clinical-reservation",
    valid = function() return valid, "test_guard_refused" end,
    commit = function(effect) return effect() end,
}
local function start(kind, data)
    if data then
        data.kind = kind
        if not SC.MedicalProcedures.poultices[kind] then data.fresh = fromPocket(fresh) end
    end
    local okay, why, action = adapter.start(helper, patient, part, kind, data, options)
    check(okay and action, kind .. " enters stock queue: " .. tostring(why))
    return action
end
local function finish(action, expected)
    local completed = action:complete()
    action:perform()
    local status, why, receipt = owner.firstAidStatus(helper, action)
    check(completed == (expected == "completed"), "stock completion returns its verification: " .. tostring(why))
    check(status == expected and receipt.ownerToken == options.token, "right action retains its result: " .. tostring(why))
    return receipt
end

part.bullet = true
local action = start("remove_bullet", { tool = fromPocket(tool) })
check(action.Type == "ISRemoveBullet" and helper.lastAnimation == "Loot" and helper.lastEvent == "EventLootItem",
    "stock bullet action animates the distinct medic")
local proof = finish(action, "completed")
check(proof.clinical.bodyVerified and proof.clinical.changed and proof.clinical.xpRequested == 20
    and part.pain == 82 and part.deepTime == 16 and pocket:contains(tool) and helper.doctorXp == 20,
    "native extraction leaves its real wound, pain and XP and retains the exact nested tool")
action:complete()
check(stockEffects == 1, "duplicate completion cannot repeat native extraction")

part.glass = true
action = start("remove_glass", { tool = fromPocket(tool) })
tool.favorite = true
proof = finish(action, "failed")
check(not proof.invoked and not proof.uncertain and part.glass and stockEffects == 1,
    "protecting the reserved tool while animating stops before stock mutation")
tool.favorite = false
action = start("remove_glass", { tool = fromPocket(tool) })
check(action.Type == "ISRemoveGlass" and action.handPain == false, "stock glass action uses tool-assisted time and pain")
proof = finish(action, "completed")
check(proof.clinical.bodyVerified and not part.glass and part.pain == 110 and helper.doctorXp == 35
    and pocket:contains(tool), "stock glass extraction leaves the wound and exact tool")

part.needWash = true
local burnDressing = supply("Base.Bandage", pocket, { replacement = "Base.BandageDirty" })
action = start("clean_burn", { consumable = fromPocket(burnDressing, "bandage") })
check(action.Type == "ISCleanBurn" and action.bandage == burnDressing
    and inventory:contains(burnDressing) and pocket:contains(fresh), "burn's two supplies remain distinct")
proof = finish(action, "completed")
check(proof.clinical.debitVerified and proof.clinical.returnedItems[1]:getFullType() == "Base.BandageDirty"
    and not part.needWash and part.burnTime == part.lastWash and helper.doctorXp == 45
    and burnDressing:getContainer() == nil and pocket:contains(fresh),
    "burn cleans one exact supply and inherits its actual dirty replacement with fresh bandage untouched")

part.infected = true
local fluid = { amount = 0.45 }
function fluid:getAmount() return self.amount end
function fluid:getProperties() return { getAlcohol = function() return self.amount end } end
function fluid:adjustAmount(amount) self.amount = amount end
local disinfectant = supply("Base.Disinfectant", pocket, { fluid = fluid })
local dose = fromPocket(disinfectant, "fluid")
dose.amount, dose.fluid = fluid.amount, fluid
action = start("disinfect_wound", { consumable = dose })
proof = finish(action, "completed")
check(proof.clinical.debitVerified and math.abs(fluid.amount - 0.30) < 0.0001 and part.alcohol == 4
    and part.infected and helper.doctorXp == 45 and pocket:contains(disinfectant),
    "fluid stock disinfect uses exactly 0.15 litres and starts the real alcohol effect without XP")

local wipes = supply("Base.AlcoholWipes", pocket, { __class = "DrainableComboItem",
    alcoholPower = 4, uses = 5, drainable = true })
function wipes:IsDrainable() return true end
part.alcohol = 0
local wipeDose = fromPocket(wipes, "uses")
wipeDose.uses = 5
action = start("disinfect_wound", { consumable = wipeDose })
proof = finish(action, "completed")
check(proof.clinical.usesBefore == 5 and proof.clinical.usesAfter == 4 and pocket:contains(wipes),
    "stock wipe consumes one exact use and returns the still-carried item to its original bag")

local thread = supply("Base.Thread", pocket, { uses = 20 })
local needle = supply("Base.Needle", pocket)
local holder = supply("Base.SutureNeedleHolder", pocket)
local threadEntry = fromPocket(thread, "uses")
threadEntry.uses = 20
local stitchPlan = { consumable = threadEntry, needle = fromPocket(needle), holder = fromPocket(holder), suture = false }
action = start("stitch_wound", stitchPlan)
check(action.Type == "ISStitch" and action.maxTime == 142 and action.item == thread and inventory:contains(holder),
    "the exact nested holder is staged before recalculating the stock stitch duration")
proof = finish(action, "completed")
check(part.stitch and part.deepTime == 0 and part.bleedTime == 0 and not part.getStitchXp
    and pocket:contains(needle) and pocket:contains(holder) and pocket:contains(thread)
    and proof.clinical.usesAfter == 19 and helper.doctorXp == 60,
    "native stitch closes the wound, consumes thread only and preserves owned issued kit")

part.stitchTime = 25
check(not adapter.start(helper, patient, part, "remove_stitches", nil, options),
    "immature stitch remains untouched before stock admission")
part.stitchTime = 45
action = start("remove_stitches")
check(action.Type == "ISStitch" and action.doIt == false, "healed removal uses stock ISStitch without a consumable")
proof = finish(action, "completed")
check(not part.stitch and part.stitchTime == 0 and part.deepTime == 0 and helper.doctorXp == 60,
    "stock mature stitch removal never reopens a deep wound or repeats its XP")

part.deepTime, part.bleedTime = 18, 15
local suture = supply("Base.SutureNeedle", pocket)
local suturePlan = { consumable = fromPocket(suture, "item"), suture = true }
action = start("stitch_wound", suturePlan)
partial = true
check(not action:complete(), "stock failure after applying one suture stays unverified")
partial = false
local stopped, _, cancellation = owner.cancelFirstAid(helper, action, "survival_priority")
check(stopped and cancellation.uncertain and cancellation.clinical.invoked and cancellation.clinical.changed
    and suture:getContainer() == nil and part.stitch and not action:complete() and stockEffects == 8,
    "partial native effect keeps exact one mutation and a retained uncertain receipt")
-- The genuine stock actions keep old dressings/splints, set one matching
-- factor and remove the exact staged item without relying on drainable uses.
local poultices = {
    { kind = "apply_plantain", item = "Base.PlantainCataplasm", class = "ISPlantainCataplasm",
        factor = "PlantainFactor", result = "plantain_applied" },
    { kind = "apply_comfrey", item = "Base.ComfreyCataplasm", class = "ISComfreyCataplasm",
        factor = "ComfreyFactor", result = "comfrey_applied" },
    { kind = "apply_garlic", item = "Base.WildGarlicCataplasm", class = "ISGarlicCataplasm",
        factor = "GarlicFactor", result = "garlic_applied" },
}
part.bleedTime, part.deepTime = 0, 0
part.stitch, part.infected, part.bandage, part.splint, part.infectionLevel = false, false, false, 0, 0
function part:getFractureTime() return self.fracture or 0 end
function part:getSplintFactor() return self.splint end
function part:getScratchTime() return self.scratch or 0 end
function part:getWoundInfectionLevel() return self.infectionLevel end
function part:isBandageDirty() return self.dirtyBandage == true end
for _, sample in ipairs(poultices) do
    local factor = sample.factor
    part["get" .. factor] = function(self) return self[factor] or 0 end
    part["set" .. factor] = function(self, value) self[factor] = value end
end
local medical = SC.MedicalProcedures
local harmlessWound = { part = part, bitten = true, woundInfectionLevel = 0 }
check(not medical.poulticeNeeded(harmlessWound, "apply_garlic"), "a Knox bite alone is excluded")
local dressed = { part = part, bandaged = true, scratched = true }
check(medical.poulticeNeeded(dressed, "apply_plantain"), "a clean dressed scratch takes plantain")
for _, blocker in ipairs({ "bleeding", "lodged", "dirtyBandage" }) do
    dressed[blocker] = true
    check(not medical.poulticeNeeded(dressed, "apply_plantain"), "plantain waits while the wound is " .. blocker)
    dressed[blocker] = nil
end
part.PlantainFactor = 3
check(not medical.poulticeNeeded(dressed, "apply_plantain"), "an active plantain poultice is not repeated")
part.PlantainFactor = nil
for index, sample in ipairs(poultices) do
    local item = supply(sample.item, pocket, { uses = 1 })
    local backup = supply(sample.item, pocket, { uses = 1, favorite = true })
    local plan = { kind = sample.kind, consumable = fromPocket(item, "whole_item") }
    check(not adapter.start(helper, patient, part, sample.kind, plan, options),
        "herbal action with no matching stabilized wound refuses before stock admission")
    check(pocket:contains(item), "failed preflight restores the exact staged supply")
    if index == 1 then part.scratch, part.bandage = 21, true
    elseif index == 2 then part.fracture, part.splint = 24, 1
    else part.infected, part.infectionLevel = true, 4 end
    action = start(sample.kind, plan)
    local beforeXp = helper.doctorXp
    item.favorite = true
    proof = finish(action, "failed")
    check(not proof.invoked and pocket:contains(item) and helper.doctorXp == beforeXp,
        "late protection restores the exact item and pays no medical XP")
    item.favorite = false
    action = start(sample.kind, plan)
    check(action.Type == sample.class and inventory:contains(item), "native animation stages exactly the selected poultice")
    proof = finish(action, "completed")
    check(proof.clinical.bodyVerified and proof.clinical.debitVerified and proof.clinical.itemRemoved
        and proof.clinical.xpRequested == 1 and helper.doctorXp == beforeXp + 1
        and part[sample.factor] == 12.25 and part.bandage and pocket:contains(backup),
        "real herbal verification preserves covering and spare while rewarding only one exact poultice")
    action:complete()
    check(helper.doctorXp == beforeXp + 1 and not adapter.start(helper, patient, part, sample.kind, plan, options),
        "an active native factor and duplicate completion cannot repay XP")
end
-- A stock roll outside 10 + (Doctor + 1) * [0.5, 1] is not the poultice the
-- medic applied: it stays unverified and pays no XP.
part.PlantainFactor = 0
local weak = supply("Base.PlantainCataplasm", pocket, { uses = 1 })
local roll = ZombRandFloat
ZombRandFloat = function(lower) return lower - 1 end
action = start("apply_plantain", { consumable = fromPocket(weak, "whole_item") })
local weakXp = helper.doctorXp
action:complete()
action:perform()
ZombRandFloat = roll
local _, _, weakReceipt = owner.firstAidStatus(helper, action)
check(weakReceipt and weakReceipt.clinical and not weakReceipt.clinical.bodyVerified
    and helper.doctorXp == weakXp, "a factor below the stock band is not verified and pays no XP")
SC_TEST_REPORT = "Stock clinical procedure ownership: " .. checks .. " checks"
