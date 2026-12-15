-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local Work, Personal, Wash, Batch = SC.WorkTransport, SC.PersonalItems, SC.BandageWash, SC.BandageWashing
local checks, serial = 0, 0
local function check(value, message)
    assert(value, message)
    checks = checks + 1
end
local inventory = { items = {} }
function inventory:contains(expected)
    for _, item in ipairs(self.items) do
        if item == expected then return true end
    end
    return false
end
local actor = {
    getInventory = function() return inventory end,
    getModData = function() return { SC_Id = "wash-owner" } end,
}
local function make(favorite, data)
    serial = serial + 1
    local id = serial
    local item = {
        getID = function() return id end,
        getFullType = function() return "Base.BandageDirty" end,
        isFavorite = function() return favorite end,
        getModData = function() return data end,
        getContainer = function() return inventory end,
    }
    inventory.items[#inventory.items + 1] = item
    return item, { { item = item, source = inventory, ancestors = {} } }
end
local favorite, entries = make(true, {})
local plain, plainEntries = make(false, {})
local quest, questEntries = make(true, { LF_QuestItem = true })
local recovery = make(false, { LF_TradeRecoveryId = "active-recovery" })
local fuel = make(false, { LF_ExpeditionFuel = { ownerId = "another" } })
SC.ExpeditionFuel = { reserved = function(item) return item == fuel end }
local job = {
    id = "job:wash", type = "wash_dressings", state = "active", reservedBy = "wash-owner",
    target = { dressingBatch = {
        phase = "wash", owner = "wash-owner", ids = { favorite:getID() },
        types = { "Base.BandageDirty" }, washed = { false }, index = 1,
    } },
}
SC.BaseLife = {
    job = function(id) if id == job.id then return job end end,
    productionOrderLive = function(id)
        if id == "expired-order" then return false end
        if id == "active-order" then return true end
    end,
}
check(Personal.isProtected(favorite, actor, "needs_consume"), "narrow protects favourite")
check(Personal.isProtected(quest, actor, "needs_consume"), "narrow protects quests")
check(Personal.isProtected(recovery, actor, "needs_consume"), "narrow protects recovery")
check(Personal.isProtected(fuel, actor, "needs_consume"), "narrow protects someone else's fuel")
for _, item in ipairs({ favorite, quest, recovery, fuel }) do
    check(Work.isCargoProtected(item, actor, "loadout") == false,
        "cargo remains an exact work classification")
end
check(Personal.isProtected(favorite, actor, "equip") == false and
    Personal.isProtected(favorite, actor, "loadout") == true, "equip exception leaves disposal guarded")
check(Personal.isProtected(quest, actor, "equip"), "quest check still applies to equip")

local keepsake = make(true, { SC_PersonalOwnerId = "wash-owner",
    SC_PersonalKey = "wash-owner:keepsake", SC_PersonalKind = "memento", SC_PersonalVersion = 1 })
for _, operation in ipairs({ "read", "repair", "restore", "transactional_move", "return_to_owner" }) do
    check(not Personal.isProtected(keepsake, actor, operation),
        "a favourite keepsake retains its existing allowance for " .. operation)
end
local otherActor = { getModData = function() return { SC_Id = "other-owner" } end }
check(Personal.isProtected(keepsake, otherActor, "return_to_owner"), "a different requester cannot use the owner allowance")
keepsake:getModData().LF_QuestItem = true
check(Personal.isProtected(keepsake, actor, "return_to_owner"), "quest custody still applies to the personal return")
check(not Personal.isProtected(favorite, actor, "dry_self"), "native drying can replace a favourite towel")
check(Personal.isProtected(quest, actor, "dry_self") and Personal.isProtected(recovery, actor, "dry_self")
    and Personal.isProtected(fuel, actor, "dry_self"), "drying keeps quest, recovery and foreign fuel protected")
check(Wash.isInputAllowed(actor, plain, nil, plainEntries), "ordinary dressing is eligible")
check(Wash.isInputAllowed(actor, favorite, nil, entries), "candidate allows favourite dirty dressing")
check(not Wash.isInputAllowed(actor, quest, nil, questEntries), "quest favourite cannot be a candidate")
check(not Personal.isProtected(favorite, actor, "wash_favorite_bandage") and
    Personal.isProtected(favorite, actor, "wash_bandage"), "favourite exemption only on explicit wash operation")
check(Personal.isProtected(recovery, actor, "wash_favorite_bandage") and
    Personal.isProtected(quest, actor, "wash_favorite_bandage") and
    Personal.isProtected(fuel, actor, "wash_favorite_bandage"), "favourite exemption doesn't relax other holds")

local data = favorite:getModData()
data.LF_DressingWashJob = job.id
local claim = Batch.claim(actor, job)
check(claim and Batch.ownsInput(actor, favorite, job.id), "real current job and native item identity")
check(not Wash.isInputAllowed(actor, favorite, claim, entries),
    "camp stock exact claim retains its original favourite refusal")
check(not Wash.isInputAllowed(actor, plain, claim, plainEntries),
    "same claim cannot admit a different dressing")
data.LF_DressingWashJob = nil
local stockData = plain:getModData()
stockData.LF_DressingWashJob = job.id
job.target.dressingBatch.ids[1] = plain:getID()
check(Wash.isInputAllowed(actor, plain, claim, plainEntries),
    "exact claimed non-favourite dressing still washes")
stockData.LF_QuestItem = true
check(not Wash.isInputAllowed(actor, plain, claim, plainEntries), "exact claim still blocks quest custody")
stockData.LF_QuestItem = nil
job.target.dressingBatch.phase = "washing"
check(Wash.isInputAllowed(actor, plain, claim, plainEntries), "revalidation during native washing")
job.target.dressingBatch.washed[1] = true
check(not Wash.isInputAllowed(actor, plain, claim, plainEntries), "settled receipt cannot be reused")

local staleData = { LF_ProductionOrderId = "expired-order" }
local stale = make(true, staleData)
local held, reason = Work.foreignProtected(stale, actor)
check(held and reason == "favorite_item" and staleData.LF_ProductionOrderId == nil,
    "Foreign settles a stale production mark before using its favourite reason")
local live = make(true, { LF_ProductionOrderId = "active-order" })
held, reason = Work.foreignProtected(live, actor)
check(held and reason == "production_item_owned", "actual production custody remains stronger than favourite")
SC_TEST_REPORT = "CORRECTED_201_RUNTIME_PASS checks=" .. checks