-- SPDX-License-Identifier: MIT
-- Exercise the installed game's stock timed actions with deterministic engine boundaries.
local SC = LivingFellows
local f, native = SC.TestFixture, SC.NativeMedicalActions
local checks = 0
local function check(value, label)
    checks = checks + 1
    assert(value, "first aid " .. checks .. ": " .. label)
end

Perks = { Doctor = "Doctor" }
BodyPartType = { Groin = 11, ToIndex = function(value) return value end }
CharacterTrait = { HEMOPHOBIC = "Hemophobic" }
ItemTag = { REUSABLE_BANDAGE = "ReusableBandage" }
function isMultiplayer() return false end
function getText(key) return key end
function ZombRandFloat(lower, upper) return (lower + upper) / 2 end
local spentTypes = { ["Base.Bandage"] = "Base.BandageDirty", ["Base.RippedSheets"] = "Base.RippedSheetsDirty" }
function getScriptManager()
    return { FindItem = function(_, name)
        if not name then return end
        return {
            hasTag = function(_, tag) return tag == ItemTag.REUSABLE_BANDAGE and string.find(name, "Dirty", 1, true) ~= nil end,
            isDisappearOnUse = function() return true end,
            getReplaceOnUse = function() return spentTypes[name] end,
        }
    end }
end
local function list()
    local values = {}
    function values:add(value) self[#self + 1] = value end
    function values:contains(value)
        for _, entry in ipairs(self) do if value == entry then return true end end
        return false
    end
    function values:remove(value)
        for index, entry in ipairs(self) do
            if value == entry then table.remove(self, index); return end
        end
    end
    function values:isEmpty() return #self == 0 end
    return values
end

local function survivor(id, x)
    local actor = f.actor(id, x, 4, {})
    actor.characterActions = list()
    actor.doctorXp = 0
    function actor:getCharacterActions() return self.characterActions end
    function actor:isLocalPlayer() return self.localPlayer == true end
    function actor:isTimedActionInstant() return false end
    function actor:getPerkLevel() return 2 end
    function actor:getXp() return { getXP = function() return self.doctorXp end } end
    function actor:hasTrait() return false end
    function actor:SetVariable() end
    function actor:reportEvent(event) self.lastEvent = event end
    function actor:playSound() return 1 end
    function actor:playerVoiceSound() return 1 end
    function actor:getEmitter() return { isPlaying = function() return false end } end
    return actor
end

local stockEffects = 0
local failSync = false
function addXp(helper, perk, xp)
    assert(perk == Perks.Doctor)
    helper.doctorXp = helper.doctorXp + xp
end
function syncBodyPart()
    stockEffects = stockEffects + 1
    if failSync then error("stock effect threw after mutation") end
end
ISMedicalCheckAction = {}
ISHealthPanel = {
    DidPatientMove = function(helper, patient, x, y)
        return helper ~= patient and (patient:getX() ~= x or patient:getY() ~= y)
    end,
    getBandageType = function() return "Hand" end,
    setBodyPartActionForPlayer = function(patient, part, action) part.displayedAction = action end,
}

local function dressing(kind)
    local item = f.item(kind, "Item", {})
    function item:getModule() return "Base" end
    function item:getBandagePower() return 4 end
    function item:isAlcoholic() return false end
    function item:isInfected() return false end
    function item:hasTag(tag)
        return tag == ItemTag.REUSABLE_BANDAGE and string.find(kind, "Dirty", 1, true) ~= nil
    end
    function item:UseAndSync()
        local container = self:getContainer()
        if spentTypes[kind] then container:AddItem(dressing(spentTypes[kind])) end
        container:Remove(self)
    end
    function item:setJobDelta(delta) self.progress = delta end
    function item:setJobType() end
    return item
end
function instanceItem(fullType) return dressing(fullType) end

local function wound(patient)
    local part = { activeBleeding = true, bandageLife = 0, bandageXp = true, splintFactor = 0, splintXp = true }
    function part:getType() return "Hand_L" end
    function part:getIndex() return 0 end
    function part:bandaged() return self.hasBandage == true end
    function part:getBandageLife() return self.bandageLife end
    function part:getBandageType() return self.bandageType end
    function part:bleeding() return self.activeBleeding == true end
    function part:getBleedingTime() return 15 end
    function part:isGetBandageXp() return self.bandageXp end
    function part:manipulatingUsername() return self.username end
    function part:setManipulatingUsername(username) self.username = username end
    function part:HasInjury() return true end
    function part:isSplint() return self.hasSplint == true end
    function part:getSplintFactor() return self.splintFactor end
    function part:getSplintItem() return self.splintItem end
    function part:isGetSplintXp() return self.splintXp end
    function part:setSplint(active, factor)
        self.hasSplint, self.splintFactor = active, factor
        if active then self.splintXp = false end
    end
    function part:setSplintItem(fullType) self.splintItem = fullType end
    local body = patient:getBodyDamage()
    function body:getBodyPart(partType) if partType == part:getType() then return part end end
    function body:SetBandaged(index, active, life, _, fullType)
        assert(index == part:getIndex())
        part.hasBandage, part.bandageLife, part.bandageType = active, life, fullType
        part.activeBleeding = not active
        if active then part.bandageXp = false end
    end
    return part
end

local helper, patient = survivor("helper", 4), survivor("patient", 5)
local part, bag = wound(patient), f.inventory({})
patient.localPlayer = true
local playerQueue = ISTimedActionQueue.getTimedActionQueue(patient)
local unrelatedPlayerAction = {}
playerQueue.current, playerQueue.queue[1] = unrelatedPlayerAction, unrelatedPlayerAction
local pack = f.item("Base.Bag_Schoolbag", "Container", { nestedInventory = bag })
function bag:getContainingItem() return pack end
local inventory = helper:getInventory()
inventory:AddItem(pack)
local function supply(fullType, destination)
    local item = dressing(fullType)
    destination:AddItem(item)
    return item
end
local valid = true
local options = {
    token = "medical-reservation",
    valid = function() return valid, "test_context_lost" end,
    commit = function(effect) return effect() end,
}
local function start(actor, target, bodyPart, kind, item, settings)
    local okay, reason, token = SC_TEST_NATIVE_STARTERS.startFirstAid(actor, target, bodyPart, kind, item, settings or options)
    check(okay and token, kind .. " starts exact stock timed action: " .. tostring(reason))
    return token
end
local function finish(actor, action, want)
    local completed = action:complete()
    check(completed == (want == "completed"), "completion returns proof result")
    action:perform()
    local status, reason, receipt = native.firstAidStatus(actor, action)
    check(status == want and receipt.actionToken == action, "terminal status owns exact action: " .. tostring(reason))
    return receipt
end

local clean = supply("Base.Bandage", bag)
local action = start(helper, patient, part, "bandage", clean)
check(action.Type == "ISApplyBandage" and inventory:contains(clean), "stock action receives exact staged nested dressing")
check(native.cancelFirstAid(helper, {}, "wrong_action") and native.firstAidStatus(helper, action) == "active",
    "a stale cancellation token cannot stop the owned action")
local receipt = finish(helper, action, "completed")
check(receipt.started and receipt.invoked and receipt.achieved and not receipt.uncertain and receipt.changed,
    "confirmed native application includes physical receipt")
check(receipt.ownerToken == options.token and receipt.part == part and receipt.patient == patient and receipt.item == clean,
    "receipt ties native results to original reservation, patient, part, and input")
check(not bag:contains(clean) and not inventory:contains(clean) and clean:getContainer() == nil,
    "native effect consumes the exact dressing once")
check(part:bandaged() and not part:bleeding() and part:getBleedingTime() > 0 and helper.doctorXp == 5,
    "native bandage stops the bleeding flag, retains residual bleeding time and awards native XP")
action:complete()
check(stockEffects == 1 and helper.doctorXp == 5 and playerQueue.current == unrelatedPlayerAction,
    "duplicate native callback cannot repeat treatment or disturb patient queue")

part.bandageLife = 0
action = start(helper, patient, part, "remove_bandage")
receipt = finish(helper, action, "completed")
check(not part:bandaged() and #receipt.returnedItems == 1
    and receipt.returnedItems[1]:getFullType() == "Base.BandageDirty"
    and inventory:contains(receipt.returnedItems[1]) and helper.doctorXp == 5,
    "naturally spoiled clean dressing returns the exact script-declared dirty replacement with no new XP")
clean = supply("Base.Bandage", bag)
action = start(helper, patient, part, "bandage", clean)
local helperQueue = ISTimedActionQueue.getTimedActionQueue(helper)
local unrelatedHelperAction = {}
helperQueue.queue[2] = unrelatedHelperAction
function helperQueue:onCompleted() self.current = self.queue[1] end
local observedCancel
action.SC_onFirstAidCancelled = function(self)
    observedCancel = self == action and self.item == clean and inventory:contains(clean)
end
check(native.cancelFirstAid(helper, action, "test_cancelled") and observedCancel,
    "exact owned action announces cancellation before the supply is returned")
check(helperQueue.current == unrelatedHelperAction and helperQueue.queue[1] == unrelatedHelperAction
    and bag:contains(clean) and not action:complete() and stockEffects == 2,
    "cancellation preserves foreign doctor's work, restores exactly the nested input and seals the old callback")
helperQueue.current, helperQueue.queue = nil, {}

action = start(helper, patient, part, "bandage", clean)
valid = false
receipt = finish(helper, action, "failed")
check(not receipt.invoked and not receipt.uncertain and bag:contains(clean) and not part:bandaged(),
    "changed context safely cancels with no stock mutation and returns the dressing")
valid = true
local refusal = {
    token = "uncommitted",
    valid = options.valid,
    commit = function() return false, "test_commit_refused" end,
}
action = start(helper, patient, part, "bandage", clean, refusal)
receipt = finish(helper, action, "failed")
check(not receipt.invoked and not receipt.uncertain and bag:contains(clean),
    "a supervisory refusal before the effect preserves the exact nested item")
action = start(helper, patient, part, "bandage", clean)
failSync = true
check(not action:complete(), "native mutation followed by a sync exception is unverified")
failSync = false
local cancelled, _, cancelledReceipt = native.cancelFirstAid(helper, action, "survival_priority")
local failed, _, receipt = native.firstAidStatus(helper, action)
check(cancelled and failed == "failed" and cancelledReceipt.uncertain and receipt.actionToken == action,
    "urgent cancellation releases the native queue while preserving the uncertain result for quarantine")
check(receipt.invoked and receipt.uncertain and receipt.changed and part:bandaged()
    and clean:getContainer() == nil and helper.doctorXp == 5,
    "physical change before a stock exception is marked uncertain and never restored or retried")
action:complete()
check(stockEffects == 3, "duplicate callback cannot retry uncertain treatment")

local selfPart = wound(helper)
local prepared = supply("Base.Splint", bag)
action = start(helper, helper, selfPart, "splint", prepared)
check(action.Type == "ISSplint" and action.rippedSheet == nil and action.plank == prepared
    and helper.lastAnimation == CharacterActionAnims.Bandage, "prepared splint uses native self-action and only its one item")
receipt = finish(helper, action, "completed")
check(selfPart:isSplint() and selfPart:getSplintFactor() == 1.5 and receipt.item == prepared
    and prepared:getContainer() == nil and helper.doctorXp == 20, "native self-splint has exact factor, inventory and XP")
action = start(helper, helper, selfPart, "remove_splint")
receipt = finish(helper, action, "completed")
check(not selfPart:isSplint() and #receipt.returnedItems == 1
    and receipt.returnedItems[1]:getFullType() == "Base.Splint" and helper.doctorXp == 20,
    "prepared splint returns as native exact output")
local plank, sheet = supply("Base.Plank", bag), supply("Base.RippedSheets", bag)
options.rippedSheet = sheet
action = start(helper, helper, selfPart, "splint", plank)
receipt = finish(helper, action, "completed")
check(receipt.sheet == sheet and plank:getContainer() == nil and sheet:getContainer() == nil and helper.doctorXp == 20,
    "improvised splint consumes its two exact inputs with no repeated XP")
options.rippedSheet = nil
action = start(helper, helper, selfPart, "remove_splint")
receipt = finish(helper, action, "completed")
check(#receipt.returnedItems == 2 and helper.doctorXp == 20, "improvised stock removal returns two verified parts")

local playerDressing = supply("Base.Bandage", patient:getInventory())
check(not SC_TEST_NATIVE_STARTERS.startFirstAid(patient, helper, selfPart, "bandage", playerDressing, options),
    "a local player requires explicit stock queue permission")
options.allowLocal = true
check(not SC_TEST_NATIVE_STARTERS.startFirstAid(patient, helper, selfPart, "bandage", playerDressing, options)
    and playerQueue.current == unrelatedPlayerAction, "explicit patient care cannot replace unrelated human action")
playerQueue.current, playerQueue.queue = nil, {}
action = start(patient, helper, selfPart, "bandage", playerDressing)
receipt = finish(patient, action, "completed")
check(selfPart:bandaged() and patient.doctorXp == 5 and receipt.helper == patient,
    "explicit human doctor uses their own native action and XP")

SC_TEST_REPORT = "Native first-aid stock ownership: " .. checks .. " checks"
