-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local Exchange, Trade, Persistence = SC.FolkExchange, SC.Trade, SC.Persistence
local checks, nextId = 0, 0
local function check(value, message)
    checks = checks + 1
    assert(value, tostring(checks) .. ": " .. message)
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
    return value
end

local player, folk = actor("folk-test-player"), actor("folk-test-actor")
local group = {
    id = "folk-choice-test", members = { { actorId = folk.id, role = "leader" } },
    oddball = { id = "example.folk:mechanic", stage = "unmet" },
}
local loaded = true
local function resolve(id) if loaded and id == folk.id then return folk end end
SC.Registry.byId = function(id)
    local current = resolve(id)
    if current then return { actor = current } end
end
SC.Factions = { group = function(id) if id == group.id then return group end end }
SC.GameplayUtil.idOf = function(value) return value and value.id end
SC.GameplayUtil.resolveActor = resolve
SC.GameplayUtil.canSee = function() return true end
SC.GameplayUtil.distance = function() return 1 end
InventoryItemFactory = { CreateItem = item }

local playerInventory, folkInventory = player.inventory, folk.inventory
local nickel = playerInventory:AddItem(item("Base.Nails", { payload = "first" }))
local penny = playerInventory:AddItem(item("Base.Nails", { payload = "second" }))
local saw = folkInventory:AddItem(item("Base.Saw", { payload = "stock" }))
local function originalOwners()
    return nickel.container == playerInventory and penny.container == playerInventory
        and saw.container == folkInventory and #folkInventory.items == 1
        and #playerInventory.items == 2
end
local result = {
    ask = { "Base.Nails", "Base.Nails" }, give = { "Base.Saw" },
    say = "sale", stage = "paid",
}
local speeches, unexpectedSpeeches = 0, 0
local function speak()
    check(group.oddball.stage == "unmet", "speech precedes stage commit")
    check(nickel.container == folkInventory and penny.container == folkInventory
        and saw.container == playerInventory, "verified items precede speech")
    speeches = speeches + 1
    return true
end
local function failBeforeSpeech()
    unexpectedSpeeches = unexpectedSpeeches + 1
    error("a failed trade must not attempt speech")
end
local ok, reason
local before = playerInventory.mutations + folkInventory.mutations
ok, reason = Exchange.run(group, folk, player, {
    ask = { "Base.Nails", "Base.Nails", "Base.Nails" },
    give = { "Base.Saw" }, say = "sale", stage = "paid",
}, failBeforeSpeech)
check(not ok and reason == "folk_choice_items_missing" and originalOwners(),
    "duplicate requested type requires another exact physical instance")
ok = Exchange.run(group, folk, player, {
    ask = { "Base.Nails" }, give = { "Base.Nails" }, say = "sale", stage = "paid",
}, failBeforeSpeech)
check(not ok and playerInventory.mutations + folkInventory.mutations == before,
    "the player payment cannot also serve as missing Folk stock")
ok = Exchange.run(group, folk, player, {
    ask = { "base.Nails" }, give = { "Base.Saw" }, say = "sale", stage = "paid",
}, failBeforeSpeech)
check(not ok and originalOwners(), "full type match is case-sensitive")

local capture = Persistence.captureDetachedItem
Persistence.captureDetachedItem = function(candidate)
    if candidate == saw then return nil, "injected snapshot refusal" end
    return capture(candidate)
end
ok, reason = Exchange.run(group, folk, player, result, failBeforeSpeech)
Persistence.captureDetachedItem = capture
check(not ok and reason == "folk_choice_recovery_unavailable" and originalOwners()
    and playerInventory.mutations + folkInventory.mutations == before,
    "missing durable state refuses the deal before touching either inventory")

folkInventory.capacity = 1
ok, reason = Exchange.run(group, folk, player, result, failBeforeSpeech)
check(not ok and reason == "faction_inventory_full" and originalOwners()
    and not Exchange.blocked(group) and group.oddball.stage == "unmet",
    "capacity refusal restores each exact item and leaves no recovery")
folkInventory.capacity = 8
playerInventory.throwAfterAdd = saw
ok = Exchange.run(group, folk, player, result, failBeforeSpeech)
check(not ok and originalOwners() and not Exchange.blocked(group),
    "an AddItem exception after mutation rolls back both sides")
ok, reason = Exchange.run(group, folk, player, result, function() return false end)
check(not ok and reason == "folk_choice_speech_refused" and originalOwners()
    and group.oddball.stage == "unmet", "speech refusal rolls back the exchange")
-- The group can change between selection and the move: the transaction
-- checks the exact actor again before anything leaves an inventory.
local factionsGroup, lookups = SC.Factions.group, 0
SC.Factions.group = function(id) lookups = lookups + 1; if lookups == 1 then return factionsGroup(id) end end
before = playerInventory.mutations + folkInventory.mutations
ok, reason = Exchange.run(group, folk, player, result, failBeforeSpeech)
SC.Factions.group = factionsGroup
check(not ok and reason == "trade_selection_changed" and originalOwners()
    and playerInventory.mutations + folkInventory.mutations == before, "a changed group is refused before any move")

-- The final item reaches the player before native insertion throws. Refuse
-- removal there so rollback must record the actual recipient and hold the item.
playerInventory.throwAfterAdd = saw
playerInventory.refuseRemove = saw
ok, reason = Exchange.run(group, folk, player, result, failBeforeSpeech)
check(not ok and reason == "transaction_rollback_failed" and Exchange.blocked(group)
    and saw.container == playerInventory and group.oddball.stage == "unmet" and speeches == 0,
    "failed compensation retains exact custody without stage or speech")
local journal = Trade.export()
local receipt = journal.entries[1]
local receiptId = receipt.recoveryId
check(#journal.entries == 1 and receipt.folkChoice == true and receipt.detachedProof == false
    and receipt.sourceOwner.id == folk.id and receipt.destinationOwner.kind == "player"
    and saw.modData.LF_TradeRecoveryId == receiptId, "receipt identifies the original marked item")
Trade.reset()
check(Trade.restore(journal), "receipt survives cold restore")
loaded = false
SC_TEST_CLOCK = SC_TEST_CLOCK + 100000000
check(not Trade.recoverPending(player, 1, true) and Exchange.blocked(group)
    and #playerInventory.items == 3, "unloaded actor retains the journal without creating another item")
ok = Exchange.run(group, folk, player, { stage = "escaped" })
check(not ok and group.oddball.stage == "unmet", "unresolved custody blocks new choices")

-- Keep both owners loaded so these are failed compensations, not paused
-- owner lookups. Normal pulses must still retry beyond the ordinary cap.
loaded = true
local recoveryLimit = SC.GameplayUtil.config("tradeRecoveryMaxAttempts")
local retryInterval = SC.GameplayUtil.config("tradeRecoveryRetryMaximumMs")
for attempt = 1, recoveryLimit + 1 do
    SC_TEST_CLOCK = SC_TEST_CLOCK + retryInterval
    local settled = Trade.recoverPending(player, 1)
    local pending = Trade.export().entries[1]
    check(not settled and pending and pending.recoveryId == receiptId
        and pending.attempts == attempt and pending.phase == "recovery_pending",
        "loaded Folk return keeps retrying past the ordinary maximum (attempt " .. attempt .. ")")
end
check(Exchange.blocked(group) and group.oddball.stage == "unmet"
    and saw.container == playerInventory and #playerInventory.items == 3
    and saw.modData.LF_TradeRecoveryId == receiptId,
    "pending Folk return keeps exact custody past the ordinary maximum")
local returnLine = "Folk return pending: example.folk:mechanic (folk-choice-test) | item Base.Saw"
    .. " | attempts " .. tostring(recoveryLimit + 1)
local supportReport = SC.Support.summary()
local matchStart, matchEnd = supportReport:find(returnLine, 1, true)
check(matchStart and matchStart == supportReport:find("Folk return pending:", 1, true)
    and not supportReport:find("Folk return pending:", matchEnd + 1, true)
    and Trade.export().entries[1].attempts == recoveryLimit + 1,
    "support reports the only pending Folk return without retrying it")

-- Native container restore can give the same marked item a new runtime ID.
playerInventory.refuseRemove = nil
playerInventory:Remove(saw)
local restored = playerInventory:AddItem(item("Base.Saw", saw.modData))
saw.modData = {}
check(restored.nativeId ~= saw.nativeId, "fixture rehydrates a new runtime native ID")
saw = restored
folkInventory.refuse = saw
SC_TEST_CLOCK = SC_TEST_CLOCK + 300001
check(not Exchange.settled(group, folk, player) and saw.container == nil
    and Trade.export().entries[1].detachedProof == true,
    "a failed compensation insertion preserves proven detachment")
folkInventory.refuse = nil
SC_TEST_CLOCK = SC_TEST_CLOCK + 300001
check(Exchange.settled(group, folk, player) and originalOwners()
    and saw.modData.LF_TradeRecoveryId == nil and Trade.pendingRecoveryCount() == 0,
    "verified retry moves the exact marked object home, once")
check(not SC.Support.summary():find("Folk return pending:", 1, true),
    "a settled Folk return disappears from support")

-- If the original was provably detached when the session stopped, its captured
-- plain inventory snapshot is the only source allowed to rebuild that identity.
playerInventory.throwAfterAdd = saw
folkInventory.refuse = saw
ok, reason = Exchange.run(group, folk, player, result, failBeforeSpeech)
check(not ok and reason == "transaction_rollback_failed" and saw.container == nil,
    "rollback can fail with the item proved detached")
journal = Trade.export()
check(#journal.entries == 1 and journal.entries[1].detachedProof == true,
    "detached receipt holds durable item state")
Trade.reset()
folkInventory.refuse = nil
local loadedReceipt, loadReason = Trade.restore(journal)
local recovered, recoveryReason = Trade.recoverPending(player, 1, true)
local unresolved = Trade.export().entries[1]
check(loadedReceipt and recovered, "cold rollback can recover a provably detached original: "
    .. tostring(loadReason or recoveryReason) .. " / " .. tostring(unresolved and unresolved.rollbackReason))
local rehydrated = folkInventory.items[1]
check(#folkInventory.items == 1 and rehydrated ~= saw and saw.container == nil
    and rehydrated.modData.payload == "stock" and rehydrated.modData.LF_TradeRecoveryId == nil,
    "one item with its original state is restored, and its marker is cleared")
saw = rehydrated

ok = Exchange.run(group, folk, player, result, speak)
check(ok and group.oddball.stage == "paid" and speeches == 1
    and not Exchange.blocked(group), "accepted speech commits stage after exact transfer")
ok, reason = Exchange.run(group, folk, player, { say = "other", stage = "ignored" })
check(not ok and reason == "folk_choice_speech_unavailable"
    and group.oddball.stage == "paid", "unavailable speech cannot commit a pure choice")
check(unexpectedSpeeches == 0, "no pre-speech failure invokes the Dialogue seam")
SC_TEST_REPORT = "FOLK_EXCHANGE_PASS checks=" .. tostring(checks)
