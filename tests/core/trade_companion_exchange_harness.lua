-- SPDX-License-Identifier: MIT
-- Add-on API step Q3a: the exact-item exchange step shared with Folk choices,
-- run for a recruited companion. No faction exists for the companion, and its
-- durable recovery survives a cold restore without becoming a Folk return.

local SC = LivingFellows
local Trade, Persistence, Custody = SC.Trade, SC.Persistence, SC.Custody
local checks, nextId = 0, 0
local function check(value, message)
    checks = checks + 1
    assert(value, "companion exchange check " .. tostring(checks) .. ": " .. message)
end

local function item(itemType, data)
    nextId = nextId + 1
    local value = { __class = "InventoryItem", itemType = itemType,
        nativeId = nextId, modData = data or {}, condition = 6 }
    function value:getID() return self.nativeId end
    function value:getFullType() return self.itemType end
    function value:getActualWeight() return 1 end
    function value:getCondition() return self.condition end
    function value:setCondition(condition) self.condition = condition end
    function value:isFavorite() return self.favorite == true end
    function value:setFavorite(favorite) self.favorite = favorite end
    function value:getContainer() return self.container end
    function value:getWorldItem() return nil end
    function value:getModData() return self.modData end
    return value
end

local function actor(id)
    local inventory = { items = {}, capacity = 8, mutations = 0 }
    function inventory:getItems() return self.items end
    function inventory:getCapacityWeight() return #self.items end
    function inventory:getEffectiveCapacity() return self.capacity end
    function inventory:hasRoomFor() return #self.items < self.capacity end
    function inventory:AddItem(candidate)
        self.mutations = self.mutations + 1
        if self.refuse == candidate then return false end
        if type(candidate) == "string" then candidate = item(candidate) end
        self.items[#self.items + 1] = candidate
        candidate.container = self
        if self.throwAfterAdd == candidate then
            self.throwAfterAdd = nil
            error("failed after AddItem changed inventory")
        end
        return candidate
    end
    function inventory:Remove(candidate)
        self.mutations = self.mutations + 1
        if self.refuseRemove == candidate then return false end
        for index, current in ipairs(self.items) do
            if current == candidate then
                table.remove(self.items, index)
                candidate.container = nil
                return true
            end
        end
        return false
    end
    local value = { __class = "IsoPlayer", id = id, inventory = inventory }
    function value:getInventory() return self.inventory end
    function value:getPrimaryHandItem() return self.primary end
    function value:getSecondaryHandItem() return nil end
    return value
end

local player, mate = actor("sc-exchange-player"), actor("sc-exchange-mate")
local record = { actor = mate, recruited = true }
local loaded, away = true, false
local function resolve(id) if loaded and id == mate.id then return mate end end
SC.Registry.byId = function(id) if resolve(id) then return record end end
SC.Factions = { group = function() return nil end }
SC.Expedition = { isMemberId = function(id) return away and id == mate.id end }
SC.GameplayUtil.idOf = function(value) return value and value.id end
SC.GameplayUtil.resolveActor = resolve
SC.GameplayUtil.isDead = function(value) return value ~= nil and value.dead == true end
SC.GameplayUtil.canSee = function() return true end
SC.GameplayUtil.distance = function() return 1 end
InventoryItemFactory = { CreateItem = item }
local reserved = {}
SC.BaseWork = { choreReserved = function(candidate) return reserved[candidate] == true end }
check(Custody.claim({ name = "test-hold", owner = "companion-exchange-test", marks = { "TEST_Hold" } }),
    "a test custody owner registers its mark")

local playerInventory, mateInventory = player.inventory, mate.inventory
local nails = playerInventory:AddItem(item("Base.Nails", { payload = "nails" }))
local saw = mateInventory:AddItem(item("Base.Saw", { payload = "saw" }))
local function originalOwners()
    return nails.container == playerInventory and saw.container == mateInventory
        and #playerInventory.items == 1 and #mateInventory.items == 1
end
local function mutations() return playerInventory.mutations + mateInventory.mutations end

-- Custody.anyLive reads only registered marks on the item itself.
check(not Custody.anyLive(item("Base.Saw")) and not Custody.anyLive(item("Base.Saw", { OTHER = "x" }))
    and Custody.anyLive(item("Base.Saw", { TEST_Hold = "job-1" })), "only a registered live mark holds an item")

-- Refusals happen before either inventory changes.
local before = mutations()
local ok, reason = Trade.exchangeCompanion(mate, player, { "Base.Nails" }, { "Base.Hammer" })
check(not ok and reason == "exchange_items_missing" and originalOwners() and mutations() == before,
    "a missing companion item refuses the whole exchange")
record.recruited = false
ok, reason = Trade.exchangeCompanion(mate, player, { "Base.Nails" }, { "Base.Saw" })
record.recruited = true
check(not ok and reason == "trade_actor_unavailable" and mutations() == before, "someone not recruited is refused")
away = true
ok, reason = Trade.exchangeCompanion(mate, player, { "Base.Nails" }, { "Base.Saw" })
away = false
check(not ok and reason == "trade_actor_unavailable" and mutations() == before, "a companion away is refused")
check(not Trade.exchangeCompanion(player, player, {}, { "Base.Nails" }), "the player is never the other side")

-- A companion's held items are never chosen: favourite, custody, chore, in hand.
local function onlyHeld(prepare, restore, label)
    prepare()
    local held, why = Trade.exchangeCompanion(mate, player, {}, { "Base.Saw" })
    restore()
    check(not held and why == "exchange_items_missing" and originalOwners() and mutations() == before, label)
end
onlyHeld(function() saw.favorite = true end, function() saw.favorite = nil end, "a favourite item stays")
onlyHeld(function() saw.modData.TEST_Hold = "job-2" end, function() saw.modData.TEST_Hold = nil end,
    "an item under custody stays")
onlyHeld(function() reserved[saw] = true end, function() reserved[saw] = nil end, "a chore-reserved item stays")
onlyHeld(function() mate.primary = saw end, function() mate.primary = nil end, "an item in hand stays")

local capture = Persistence.captureDetachedItem
Persistence.captureDetachedItem = function(candidate)
    if candidate == saw then return nil, "injected snapshot refusal" end
    return capture(candidate)
end
ok, reason = Trade.exchangeCompanion(mate, player, { "Base.Nails" }, { "Base.Saw" })
Persistence.captureDetachedItem = capture
check(not ok and reason == "exchange_recovery_unavailable" and originalOwners() and mutations() == before,
    "no durable snapshot, no exchange")

-- The companion can leave between selection and the move.
local memberChecks = 0
SC.Expedition.isMemberId = function(id) memberChecks = memberChecks + 1; return memberChecks >= 2 and id == mate.id end
ok, reason = Trade.exchangeCompanion(mate, player, { "Base.Nails" }, { "Base.Saw" })
SC.Expedition.isMemberId = function(id) return away and id == mate.id end
check(not ok and reason == "trade_selection_changed" and originalOwners() and mutations() == before,
    "a companion who left after selection is refused before any move")

-- A failed final step puts both exact objects back.
ok, reason = Trade.exchangeCompanion(mate, player, { "Base.Nails" }, { "Base.Saw" },
    function() return false, "finish_refused" end)
check(not ok and reason == "finish_refused" and originalOwners() and Trade.pendingRecoveryCount() == 0,
    "a refused finish rolls both sides back with nothing pending")

-- Rollback that cannot verify the return keeps durable custody, labelled as
-- a companion exchange rather than a Folk return.
playerInventory.throwAfterAdd = saw
playerInventory.refuseRemove = saw
ok, reason = Trade.exchangeCompanion(mate, player, { "Base.Nails" }, { "Base.Saw" })
check(not ok and reason == "transaction_rollback_failed" and saw.container == playerInventory,
    "failed compensation retains the exact item")
local journal = Trade.export()
local entry = journal.entries[1]
check(#journal.entries == 1 and entry.folkChoice == true and entry.exchangeKind == "companion"
    and entry.factionId == "companion:" .. mate.id and entry.sourceOwner.id == mate.id
    and entry.destinationOwner.kind == "player" and saw.modData.LF_TradeRecoveryId == entry.recoveryId,
    "the recovery record names the companion exchange and its two owners")
check(#Trade.pendingFolkReturns() == 0 and #Trade.pendingCompanionReturns() == 1,
    "a companion return is not a Folk return")
local report = SC.Support.summary()
check(report:find("Companion exchange return pending: companion:" .. mate.id .. " | item Base.Saw", 1, true)
    and not report:find("Folk return pending:", 1, true), "support names the pending companion return")
ok, reason = Trade.exchangeCompanion(mate, player, { "Base.Nails" }, {})
check(not ok and reason == "trade_recovery_pending", "a pending return blocks the next exchange with that companion")

-- The record survives a cold restore and waits for an unloaded companion.
Trade.reset()
check(Trade.restore(journal) and Trade.export().entries[1].exchangeKind == "companion",
    "the companion kind survives a cold restore")
loaded = false
SC_TEST_CLOCK = SC_TEST_CLOCK + 100000000
check(not Trade.recoverPending(player, 1, true) and #playerInventory.items == 2
    and Trade.export().entries[1].phase == "recovery_pending", "an unloaded companion waits without a new item")
loaded = true
local limit = SC.GameplayUtil.config("tradeRecoveryMaxAttempts")
for _ = 1, limit + 1 do
    SC_TEST_CLOCK = SC_TEST_CLOCK + SC.GameplayUtil.config("tradeRecoveryRetryMaximumMs")
    Trade.recoverPending(player, 1)
end
check(Trade.export().entries[1].phase == "recovery_pending", "a loaded companion return is never quarantined")
playerInventory.refuseRemove = nil
SC_TEST_CLOCK = SC_TEST_CLOCK + 300001
check(Trade.recoverPending(player, 1, true) and originalOwners() and saw.modData.LF_TradeRecoveryId == nil
    and Trade.pendingRecoveryCount() == 0, "recovery moves the exact item home once")

-- A tampered record cannot claim another companion's exchange.
local forged = { version = 1, serial = entry.serial, cursorSerial = 0, entries = { entry } }
entry.factionId = "companion:sc-somebody-else"
local restored, why = Trade.restore(forged)
check(not restored and why == "invalid companion exchange recovery identity", "a mismatched owner is refused on load")
entry.factionId, entry.exchangeKind = "companion:" .. mate.id, "folk"
restored, why = Trade.restore(forged)
check(not restored and why == "invalid companion exchange recovery identity", "an unknown exchange kind is refused")
Trade.reset()

-- The exchange itself: exact objects, data kept, finish after both arrive.
local finished = 0
ok, reason = Trade.exchangeCompanion(mate, player, { "Base.Nails" }, { "Base.Saw" }, function()
    check(nails.container == mateInventory and saw.container == playerInventory, "both items arrive before the finish")
    finished = finished + 1
    return true
end)
check(ok and finished == 1 and nails.container == mateInventory and saw.container == playerInventory
    and nails.modData.payload == "nails" and saw.modData.payload == "saw" and saw.condition == 6
    and Trade.pendingRecoveryCount() == 0, "a two-way exchange moves the original objects")
local hammer = playerInventory:AddItem(item("Base.Hammer"))
check(Trade.exchangeCompanion(mate, player, { "Base.Hammer" }, {}) and hammer.container == mateInventory,
    "a one-way gift to the companion works")
check(Trade.exchangeCompanion(mate, player, {}, { "Base.Hammer" }) and hammer.container == playerInventory,
    "a one-way gift to the player works")

SC_TEST_REPORT = "TRADE_COMPANION_EXCHANGE_PASS checks=" .. tostring(checks)
