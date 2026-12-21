-- SPDX-License-Identifier: MIT
-- Exercise the actual installed ISEquipWeaponAction through the owned queue.
local SC = LivingFellows
local f, native = SC.TestFixture, SC.NativeActions
local checks = 0
local function check(value, reason)
    checks = checks + 1
    assert(value, "native weapon equip " .. checks .. ": " .. reason)
end

ItemTag = { REPLACE_PRIMARY = "replace_primary", WEARABLE = "wearable" }
function getText(key) return key end
function getPlayerHotbar() error("companion requested a human hotbar") end
function getPlayerInventory() error("companion requested a human inventory UI") end
function forceDropHeavyItems() error("companion attempted a world drop") end
function ISBaseTimedAction:getJobDelta() return self.testDelta or 0 end
function ISBaseTimedAction:restoreWeaponType() self.weaponTypeRestored = true end

local actor = f.actor("equip-worker", 4, 4, {})
actor.characterActions, actor.attachmentSlots = {}, {}
local actionsOnActor = actor.characterActions
function actionsOnActor:add(action) self[#self + 1] = action end
function actionsOnActor:contains(action)
    for _, entry in ipairs(self) do if entry == action then return true end end
    return false
end
function actionsOnActor:remove(action)
    for index, entry in ipairs(self) do
        if entry == action then table.remove(self, index); return end
    end
end
function actionsOnActor:isEmpty() return #self == 0 end
function actor:getCharacterActions() return self.characterActions end
function actor:isLocalPlayer() return self.localPlayer == true end
function actor:isTimedActionInstant() return false end
function actor:reportEvent(event) self.lastEquipEvent = event end
function actor:getAttachedItems()
    return { getLocation = function(_, sought)
        for location, item in pairs(self.attachmentSlots) do if item == sought then return location end end
    end }
end
function actor:setAttachedItem(location, item) self.attachmentSlots[location] = item end
function actor:getAttachedItem(location) return self.attachmentSlots[location] end
function actor:removeAttachedItem(item)
    local location = self:getAttachedItems():getLocation(item)
    if location then self.attachmentSlots[location] = nil end
end
function actor:getEmitter()
    return { playSound = function(_, sound) self.lastSound = sound end }
end
function actor:getClothingItem_Back() return self.back end

local function item(name, category, storage, properties)
    local value = f.item(name, category, properties or {})
    function value:isRequiresEquippedBothHands() return self.requiresBoth == true end
    function value:isForceDropHeavyItem() return self.heavy == true end
    function value:getSwingAnim() return self.swingAnimation end
    function value:getEquipSound() return self.equipSound end
    function value:setJobType(job) self.job = job end
    function value:setJobDelta(delta) self.delta = delta end
    storage:AddItem(value)
    return value
end

local root, bag = actor:getInventory(), f.inventory({})
local pack = item("Base.Bag_Schoolbag", "Container", root, { nestedInventory = bag })
function bag:getContainingItem() return pack end
function root:setDrawDirty(flag) self.drawDirty = flag end
local old = item("Base.Crowbar", "Weapon", root, { twoHanded = true })
local torch = item("Base.HandTorch", "Item", root)
local revolver = item("Base.Revolver", "Weapon", bag, { swingAnimation = "Handgun", equipSound = "DrawRevolver" })
local bat = item("Base.BaseballBat", "Weapon", root, { twoHanded = true })
local otherBat = item("Base.BaseballBat", "Weapon", root, { twoHanded = true })
local slot = "Big Weapon On Back"
actor:setPrimaryHandItem(old)
actor:setSecondaryHandItem(old)
actor:setAttachedItem(slot, bat)

local committed, context = 0, true
local options = {
    token = "loadout-reservation",
    valid = function() return context, "test_context_changed" end,
    commit = function(effect)
        committed = committed + 1
        return effect()
    end,
}
local queue = ISTimedActionQueue.getTimedActionQueue(actor)
function queue:onCompleted(completed)
    self:removeFromQueue(completed)
    self.current = self.queue[1]
    if self.current then self.current:begin() end
end
local function start(weapon)
    local okay, reason, action = SC_TEST_NATIVE_STARTERS.startWeaponEquip(actor, weapon, options)
    check(okay and action and queue.current == action, "request acquires exact stock action: " .. tostring(reason))
    check(action.Type == "ISEquipWeaponAction" and action.character == actor and action.item == weapon,
        "stock timed action is owned by the exact actor and item")
    return action
end
local function finish(action, expected)
    local okay = action:complete()
    action:perform()
    local status, why, proof = SC_TEST_NATIVE_STARTERS.weaponEquipStatus(actor, action)
    check(okay == (expected == "completed") and status == expected and proof.ownerToken == options.token,
        "stock queue and physical verification agree: " .. tostring(why))
    return proof
end

local action = start(revolver)
check(action.maxTimeInit == 50 and action.maxTime == 50 and not action.fromHotbar
    and actor.lastAnimation == "EquipItem" and actor.lastEquipEvent == "EventAttachItem",
    "a bagged weapon uses the real fifty-tick stock equip animation")
check(revolver:getContainer() == root and actor:getPrimaryHandItem() == old and actor:getSecondaryHandItem() == old,
    "staging the exact item cannot mutate either hand before completion")
action.testDelta = 0.3
action:update()
check(revolver.delta == 0.3 and revolver.job and committed == 0, "stock progress owns only the pose before completion")
action:animEvent("detachConnect")
check(committed == 0 and actor:getAttachedItem(slot) == bat,
    "stock hotbar-only events cannot detach a companion or local player item")
local foreign = ISBaseTimedAction.new(ISBaseTimedAction, actor)
function foreign:start() self.receivedForeignQueue = true end
queue.queue[2] = foreign
check(SC_TEST_NATIVE_STARTERS.cancelWeaponEquip(actor, {}, "foreign") and queue.current == action, "an old token cannot stop the live action")
local stopped, _, cancelled = SC_TEST_NATIVE_STARTERS.cancelWeaponEquip(actor, action, "incoming_threat")
check(stopped and cancelled.started and not cancelled.invoked and queue.current == foreign
    and foreign.receivedForeignQueue and actionsOnActor:contains(foreign.action), "cancel preserves and starts a foreign queued action")
check(revolver:getContainer() == bag and revolver.delta == 0 and action.weaponTypeRestored
    and actor:getPrimaryHandItem() == old and actor:getSecondaryHandItem() == old and not action:complete(),
    "cancel restores the exact original bag and old hands and latches late completion")
foreign:perform()

action = start(revolver)
local result = finish(action, "completed")
check(result.achieved and result.invoked and not result.uncertain and result.durationTicks == 50
    and actor:getPrimaryHandItem() == revolver and actor:getSecondaryHandItem() == nil
    and revolver:getContainer() == root and old:getContainer() == root
    and actor.lastSound == "DrawRevolver", "stock completion equips the exact handgun and clears the old two-hand grip")
action:complete()
check(committed == 1, "duplicate native callback cannot commit or transfer again")

actor:setSecondaryHandItem(torch)
action = start(bat)
check(action.maxTimeInit == 20 and action.maxTime == 20 and not action.fromHotbar
    and actor:getAttachedItem(slot) == bat and actor:getPrimaryHandItem() == revolver,
    "a native back item stays attached while the twenty-tick equip plays")
result = finish(action, "completed")
check(result.fromAttachment == slot and actor:getAttachedItem(slot) == nil
    and actor:getPrimaryHandItem() == bat and actor:getSecondaryHandItem() == bat
    and torch:getContainer() == root and otherBat:getContainer() == root,
    "timed attachment handoff equips the exact two-handed reference with no lost items")
local already, text, token = SC_TEST_NATIVE_STARTERS.startWeaponEquip(actor, bat, options)
check(already and text == "weapon_already_equipped" and token == nil and queue.current == nil,
    "the exact already-held item is a synchronous no-op")

actor:setAttachedItem(slot, otherBat)
action = start(otherBat)
actor.rejectOffHand = true
result = finish(action, "failed")
actor.rejectOffHand = false
check(result.invoked and not result.uncertain and actor:getPrimaryHandItem() == bat
    and actor:getSecondaryHandItem() == bat and actor:getAttachedItem(slot) == otherBat,
    "a refused second hand rolls back the exact primary and attachment only")

action = start(revolver)
actor:setPrimaryHandItem(torch)
result = finish(action, "failed")
check(not result.invoked and actor:getPrimaryHandItem() == torch and actor:getAttachedItem(slot) == otherBat,
    "manual hands changed during the pose are not overwritten by stale completion")

local heavy = item("Base.WaterDispenser", "Item", root, { heavy = true })
actor:setPrimaryHandItem(heavy)
check(not SC_TEST_NATIVE_STARTERS.startWeaponEquip(actor, revolver, options) and heavy:getContainer() == root
    and actor:getPrimaryHandItem() == heavy and queue.current == nil, "heavy hand custody is preserved without a stock world drop")
actor.localPlayer = true
check(not SC_TEST_NATIVE_STARTERS.startWeaponEquip(actor, bat, options) and actor:getPrimaryHandItem() == heavy,
    "the human player has no companion-owned equip request")

SC_TEST_REPORT = "Stock weapon equip ownership: " .. checks .. " checks"
