-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local Tailoring, Care = assert(SC.Tailoring), assert(SC.NativeCareActions)
local keys = { "GameplayUtil", "BaseLife", "BaseWatch", "PersonalItems", "MedicKit",
    "ActionSupervisor", "InventoryIndex", "BaseWork", "Registry" }
local saved = {}
for _, key in ipairs(keys) do saved[key] = SC[key] end
local oldGarmentUI, oldPerks, oldXp, oldRemove, oldSync =
    ISGarmentUI, Perks, addXp, sendRemoveItemFromContainer, syncItemFields
local ids = 0
local function box(root)
    local result = { items = {}, outer = root }
    function result:add(item)
        self.items[#self.items + 1], item.container = item, self
        return item
    end
    function result:contains(item)
        for _, entry in ipairs(self.items) do if entry == item then return true end end
        return false
    end
    function result:Remove(item)
        for index, entry in ipairs(self.items) do
            if entry == item then
                table.remove(self.items, index)
                item.container = nil
                return true
            end
        end
    end
    function result:getItems() return self.items end
    return result
end
local function item(itemType, root, fields)
    ids = ids + 1
    local result = fields or {}
    result.id, result.itemType, result.modData = ids, itemType, {}
    function result:getID() return self.id end
    function result:getCondition() return 10 end
    function result:getCurrentUses() return self.uses or 0 end
    function result:getContainer() return self.container end
    function result:getOutermostContainer() return self.container and (self.container.outer or self.container) end
    function result:getFabricType() return self.fabric end
    function result:isFavorite() return self.favorite == true end
    function result:IsDrainable() return self.uses ~= nil end
    function result:UseAndSync()
        self.uses = self.uses - 1
        if self.uses == 0 then self.container:Remove(self) end
    end
    return root:add(result)
end
local function cloth(root, fabric, part)
    local result = item("Base.TestGarment", root, { fabric = fabric, holes = { [part] = 1 }, patches = {} })
    function result:getHolesNumber() return self.holes[part] or 0 end
    function result:getVisual() return self end
    function result:getHole(target) return self.holes[target] or 0 end
    function result:getPatchType(target) return self.patches[target] end
    function result:getCoveredParts() return { part } end
    function result:canFullyRestore(actor, target, material)
        return actor.level >= 8 and self.holes[target] == 1 and self.fabric == material.fabric
    end
    function result:addPatch(actor, target, material)
        if not self:canFullyRestore(actor, target, material) then self.patches[target] = material.fabric end
        self.holes[target] = 0
    end
    return result
end
local root, stock, medical, reserved = box(), box(), box(), box()
local pouch = box(root)
local actor = { id = "actor:1", level = 0, xp = 0, worn = {} }
function actor:getWornItems()
    local worn = {}
    for _, wornItem in ipairs(self.worn) do
        worn[#worn + 1] = { getItem = function() return wornItem end }
    end
    return worn
end
function actor:isEquippedClothing(item)
    for _, worn in ipairs(self.worn) do if worn == item then return true end end
    return false
end
function actor:getPerkLevel() return self.level end
function actor:getInventory() return root end
function actor:getXp() return { getXP = function() return self.xp end } end
function actor:isTimedActionInstant() return false end
local other = { id = "actor:2" }
local torso, hands, boots = cloth(root, "cotton", "Torso_Upper"), cloth(root, "cotton", "Hand_L"),
    cloth(root, "denim", "Foot_L")
actor.worn = { torso, hands, boots }
local scrap1 = item("Base.RippedSheets", pouch, { fabric = "cotton" })
local scrap2 = item("Base.DenimStrips", pouch, { fabric = "denim" })
item("Base.LeatherStrips", pouch, { fabric = "leather" })
local favorite = item("Base.Thread", pouch, { uses = 7, favorite = true })
local kitNeedle = item("Base.Needle", pouch, { kit = true })
local stockNeedle = item("Base.Needle", stock)
local stockThread = item("Base.Thread", stock, { uses = 2 })
local medNeedle = item("Base.Needle", medical)
local reserveThread = item("Base.Thread", reserved, { uses = 8 })
local camp = { id = "camp:1", storages = {
    { id = "medical", category = "medical", box = medical, distance = 0 },
    { id = "reserve", category = "crafting", box = reserved, distance = 1, reserve = true },
    { id = "stash", category = "crafting", box = stock, distance = 196 },
} }
local commands = { recruited = true, order = "base_duty" }
local token
local loanAccess, cancelledTransfers = true, 0

SC.GameplayUtil = {
    call = function(object, method, ...)
        local fn = object and object[method]
        if not fn then return nil, false end
        return fn(object, ...), true
    end,
    idOf = function(who) return type(who) == "table" and who.id or who end,
    itemType = function(value) return value and value.itemType end,
    modData = function(value) return value and value.modData end,
    inventory = function(who) return who == actor and root or nil end,
    instanceOf = function(value, kind) return kind == "Clothing" and value.holes ~= nil end,
    containerContainsIdentity = function(container, value) return container:contains(value) end,
    listSize = function(list) return #(list or {}) end,
    listGet = function(list, offset) return list and list[offset + 1] end,
    itemHasTag = function(value, tag) return value.tags and value.tags[tag] or false end,
    sameFloor = function() return false end,
    distanceSq = function(_, storage) return storage.distance end,
    squareKey = function() return "1:1:0" end,
    canRemoveFromContainer = function(container, _, value) return container:contains(value) end,
    isValidActor = function() return true end,
    isDead = function() return false end,
}
SC.BaseLife = {
    active = function() return camp end,
    isInside = function() return true end,
    storageRevision = function() return 0 end,
    storageRows = function() return camp.storages end,
    storage = function(id)
        for _, row in ipairs(camp.storages) do if row.id == id then return row end end
    end,
    withdrawable = function() return true end,
    resolveContainer = function(storage) return storage.box end,
    storageAcceptsDeposit = function() return true end,
    storageReserve = function(storage) return storage.reserve and 1 or 0 end,
    availableCountExact = function(storage) return storage.reserve and 0 or 1 end,
}
SC.BaseWatch = { isLeader = function() return false end }
SC.Registry = { byId = function(id) if id == actor.id then return { actor = actor } end end }
SC.PersonalItems = {
    isProtected = function(value, who, purpose) return Tailoring.isLoanProtected(value, who, purpose) end,
}
SC.MedicKit = {
    resourceMatches = function(value, kind)
        return value.itemType == "Base.Needle" and kind == "needle"
            or value.itemType == "Base.Thread" and kind == "thread" and value.uses > 0
    end,
    retained = function(_, value) return value.kit == true end,
}
SC.ActionSupervisor = {
    current = function(who) return who == actor and token or nil end,
    isReserved = function(value)
        for _, entry in ipairs(token and token.reservations or {}) do if entry == value then return true end end
        return false
    end,
}
SC.InventoryIndex = {
    get = function()
        local result = { itemSet = {} }
        for _, container in ipairs({ root, pouch }) do
            for _, value in ipairs(container.items) do result.itemSet[value] = true end
        end
        return result
    end,
}
SC.BaseWork = {
    withdrawFromStorage = function(_, _, _, container, value, options)
        assert(options.validate())
        container:Remove(value)
        root:add(value)
        return true, "base_supply_taken"
    end,
    cancelHabitWithdrawal = function() cancelledTransfers = cancelledTransfers + 1; return true end,
    restoreDepositToStorage = function(_, _, destination, value, source)
        if not loanAccess then return false, "destination_full" end
        assert(source:Remove(value))
        destination:add(value)
        return true
    end,
}
ISGarmentUI = { setBodyPartActionForPlayer = function() end }
Perks = { Tailoring = {} }
local xpCalls = 0
addXp = function(who, perk, amount)
    assert(who == actor and perk == Perks.Tailoring and amount == 2)
    who.xp, xpCalls = who.xp + amount, xpCalls + 1
end
sendRemoveItemFromContainer = function() end
syncItemFields = function() error("a patch did not leave the exact garment worn") end

local function selectPatch(level)
    actor.level = level
    local activity = assert(Tailoring.candidate(actor, commands, {}, 100000))
    assert(activity.kind == "patch" and activity.item == boots and activity.part == "Foot_L",
        "active order ranks worn feet above hands and torso")
    assert(activity.thread == stockThread and activity.needle == stockNeedle,
        "medical storage, reserves, marked favourites and dedicated kit supplies remain unavailable")
    assert(Care.prepare(actor, activity) and #activity.nativeInputs == 4)
    token = { owner = "downtime", action = "patch", reservations = activity.nativeInputs }
    assert(Tailoring.withdraw(actor, activity, commands) == nil)
    assert(Tailoring.withdraw(actor, activity, commands) == nil)
    assert(Tailoring.withdraw(actor, activity, commands) == true)
    assert(root:contains(stockNeedle) and root:contains(stockThread))
    assert(Tailoring.isLoanProtected(stockNeedle, other, "tailoring")
        and Tailoring.isLoanProtected(stockThread, actor, "compact")
        and not Tailoring.isLoanProtected(stockNeedle, actor, "tailoring"))
    return activity
end
-- A well-stocked camp takes many calls to read. The search keeps its place
-- (it used to restart every 30 s and never finished past ~320 items).
do
    actor.level = 0
    local general = box()
    for _ = 1, 800 do item("Base.Junk", general) end
    table.insert(camp.storages, 3, { id = "general", category = "general", box = general, distance = 4 })
    local state, clock, found = {}, 100000, nil
    for call = 1, 120 do
        if Tailoring.candidate(actor, commands, state, clock) then found = call; break end
        clock = clock + 1500
    end
    table.remove(camp.storages, 3)
    assert(found and found > 20, "800 stored items still lead to the sewing shelf: " .. tostring(found))
end
local activity = selectPatch(0)
assert(activity.fabric == scrap1, "ordinary mend prefers cheap cotton to carried denim and leather")
actor.worn = { torso, hands }
assert(not Tailoring.valid(actor, activity) and not Tailoring.before(actor, activity),
    "a forced outfit swap invalidates the exact native patch")
loanAccess = false
assert(Tailoring.release(actor, activity, "outfit_changed")
    and root:contains(stockNeedle) and root:contains(stockThread)
    and Tailoring.isLoanProtected(stockNeedle, actor, "sort"),
    "failed repayment keeps the original unspent exact loans protected")
token, loanAccess = nil, true
local retry = {}
Tailoring.repayDeferred(actor, retry, 100000)
Tailoring.repayDeferred(actor, retry, 116000)
assert(stock:contains(stockNeedle) and stock:contains(stockThread) and stockThread.uses == 2)
assert(not Tailoring.isLoanProtected(stockNeedle, other, "sort"))
assert(xpCalls == 0)
actor.worn = { torso, hands, boots }

activity = selectPatch(8)
assert(activity.fabric == scrap2, "stock level-8 full restoration takes matching fabric before cheap repair")
assert(Tailoring.valid(actor, activity) and Care.before(actor, activity))
pouch:Remove(scrap2)
root:add(scrap2)
local action, effect = Care.create(actor, activity, {})
assert(action and effect == "complete" and action.part == "Foot_L")
assert(action:complete() and Care.after(actor, activity, action, {}),
    "stock full restoration can succeed without writing a patch record")
assert(xpCalls == 1 and actor.xp == 2 and boots:getHole("Foot_L") == 0 and not boots:getPatchType("Foot_L"))
assert(Tailoring.release(actor, activity, "complete") and stock:contains(stockNeedle) and stock:contains(stockThread))
assert(stockThread.uses == 1 and favorite.uses == 7 and reserveThread.uses == 8
    and pouch:contains(kitNeedle) and medical:contains(medNeedle))
token = nil

activity = assert(Tailoring.candidate(actor, commands, {}, 100000))
assert(activity.item == hands and activity.part == "Hand_L", "next patch moves to the hands")
assert(Care.prepare(actor, activity))
token = { owner = "downtime", action = "patch", reservations = activity.nativeInputs }
for _ = 1, 3 do Tailoring.withdraw(actor, activity, commands) end
assert(Care.before(actor, activity))
pouch:Remove(scrap1)
root:add(scrap1)
action = Care.create(actor, activity, {})
actor.level = 0
activity.fullRestore = false
assert(action:complete() and Care.after(actor, activity, action, {}),
    "ordinary patch validates one debit when the last thread use removes the spool")
assert(hands:getPatchType("Hand_L") == "cotton"
    and not root:contains(stockThread) and not stock:contains(stockThread) and xpCalls == 2)
assert(Tailoring.release(actor, activity, "complete") and stock:contains(stockNeedle))
token = nil
local sitting = {}
for _ = 1, 3 do Tailoring.afterSittingPiece(sitting, 100000) end
assert(not Tailoring.candidate(actor, commands, sitting, 101000) and sitting.patchSession.count == 3,
    "three paid pieces pause the sitting")
assert(not Tailoring.eligible(actor, { recruited = true, order = "guard" })
    and not Tailoring.eligible(actor, { recruited = true, order = "follow", expeditionMember = true }))
assert(cancelledTransfers == 0, "settled stock loans don't leave a dangling transfer pose")

-- Verification: an open hole or an unpaid thread is not a finished patch.
do
    local garment = cloth(root, "cotton", "UpperLeg_L")
    actor.worn = { garment }
    local used = item("Base.RippedSheets", box(), { fabric = "cotton" })
    local thread, needle = item("Base.Thread", root, { uses = 3 }), item("Base.Needle", root)
    local check = { item = garment, part = "UpperLeg_L", fabric = used, thread = thread, needle = needle,
        threadBefore = 3, fullRestore = false, needleCondition = 10, xpBefore = actor.xp }
    actor.xp, garment.patches.UpperLeg_L, thread.uses = actor.xp + 1, "cotton", 2
    assert(not Tailoring.after(actor, check), "a hole that is still open is not a finished patch")
    garment.holes.UpperLeg_L, thread.uses = 0, 3
    assert(not Tailoring.after(actor, check), "a patch that spent no thread is not verified")
    thread.uses = 2
    assert(Tailoring.after(actor, check), "a closed, patched and paid hole is verified")
end

-- A loan whose shelf was unmarked goes to the borrower instead of locking the
-- item forever; a receipt on an item nobody borrowed it for locks nothing.
do
    local shelf = box()
    local needle, thread = item("Base.Needle", root), item("Base.Thread", root, { uses = 4 })
    camp.storages[#camp.storages + 1] = { id = "spare", category = "crafting", box = shelf, distance = 2 }
    for _, borrowed in ipairs({ needle, thread }) do
        borrowed.modData.SC_TailoringLoan = { actorId = actor.id, baseId = camp.id, storageId = "spare" }
    end
    assert(Tailoring.isLoanProtected(needle, other, "medical_consume"), "a live loan is protected")
    table.remove(camp.storages)
    Tailoring.repayDeferred(actor, {}, 500000)
    Tailoring.repayDeferred(actor, {}, 520000)
    assert(root:contains(needle) and root:contains(thread)
        and needle.modData.SC_TailoringLoan == nil and thread.modData.SC_TailoringLoan == nil
        and not Tailoring.isLoanProtected(needle, actor, "medical_consume"),
        "an unmarked shelf leaves the supplies with the borrower, unlocked")
    local shelved = item("Base.Needle", stock)
    shelved.modData.SC_TailoringLoan = { actorId = actor.id, baseId = camp.id, storageId = "stash" }
    assert(not Tailoring.isLoanProtected(shelved, other, "medical_consume")
        and shelved.modData.SC_TailoringLoan == nil, "a receipt on a shelf item is stale and dropped")
    local looted = item("Base.Needle", stock)
    looted.modData.SC_TailoringLoan = { actorId = "actor:gone", baseId = camp.id, storageId = "stash" }
    assert(not Tailoring.isLoanProtected(looted, actor, "base_haul"),
        "a dead borrower's receipt locks nothing")
end

for _, key in ipairs(keys) do SC[key] = saved[key] end
ISGarmentUI, Perks, addXp, sendRemoveItemFromContainer, syncItemFields =
    oldGarmentUI, oldPerks, oldXp, oldRemove, oldSync
