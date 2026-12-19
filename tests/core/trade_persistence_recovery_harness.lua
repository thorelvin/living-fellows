-- SPDX-License-Identifier: MIT

local checks = 0
local function check(value, message)
    checks = checks + 1
    assert(value, "check " .. tostring(checks) .. " failed: " .. tostring(message))
end

local SC = LivingFellows
local Trade, Persistence = SC.Trade, SC.Persistence
local nextItemId = 7000
local factoryOptions = {}
local originalInventoryItemFactory = InventoryItemFactory

local function makeItem(itemType, options)
    local value = options or {}
    nextItemId = nextItemId + 1
    value.__class = value.__class or "InventoryItem"
    value.itemType = itemType
    value.nativeId = value.nativeId or nextItemId
    value.condition = value.condition or 10
    value.modData = value.modData or {}
    value.parts = value.parts or {}
    function value:getID()
        if self.failIdOnce then
            self.failIdOnce = false
            error("injected native identity failure")
        end
        return self.nativeId
    end
    function value:setID(id) self.nativeId = id end
    function value:getFullType() return self.itemType end
    function value:getActualWeight() return 1 end
    function value:getCondition() return self.condition end
    function value:setCondition(amount) self.condition = amount end
    function value:isFavorite() return self.favorite == true end
    function value:setFavorite(enabled)
        if self.failFavoriteOnce then
            self.failFavoriteOnce = false
            error("injected favourite restore failure")
        end
        self.favorite = enabled == true
    end
    function value:getModData()
        if self.failModDataOnce then
            self.failModDataOnce = false
            error("injected marker failure")
        end
        return self.modData
    end
    function value:getInventory() return nil end
    function value:getContainer() return self.container end
    function value:getWorldItem() return self.worldItem end
    function value:getAllWeaponParts() return self.parts end
    function value:attachWeaponPart(part)
        if self.failAttachOnce then
            self.failAttachOnce = false
            error("injected weapon-part attachment failure")
        end
        self.parts[#self.parts + 1] = part
        part.container = nil
    end
    return value
end

InventoryItemFactory = {
    CreateItem = function(itemType)
        local options = factoryOptions
        factoryOptions = {}
        return makeItem(itemType, options)
    end,
}

local function makeInventory()
    local value = { items = {} }
    function value:getItems() return self.items end
    function value:getCapacityWeight() return #self.items end
    function value:getEffectiveCapacity() return self.capacity or 64 end
    function value:hasRoomFor() return #self.items < self:getEffectiveCapacity() end
    function value:AddItem(candidate)
        if type(candidate) ~= "table" then
            candidate = makeItem(candidate, {
                failFavoriteOnce = self.failGeneratedFavoriteOnce == true,
                failModDataOnce = self.failGeneratedModDataOnce == true,
            })
            self.failGeneratedFavoriteOnce = false
            self.failGeneratedModDataOnce = false
        end
        self.items[#self.items + 1] = candidate
        candidate.container = self
        local itemType = candidate:getFullType()
        if self.throwAfterAddType == itemType then
            self.throwAfterAddType = nil
            error("injected add failure after mutation")
        end
        if self.rejectAfterAddType == itemType then
            self.rejectAfterAddType = nil
            return nil
        end
        return candidate
    end
    function value:Remove(candidate)
        if self.rejectRemove == true or self.rejectRemoveItem == candidate then return false end
        for index, current in ipairs(self.items) do
            if current == candidate then
                table.remove(self.items, index)
                candidate.container = nil
                return
            end
        end
    end
    return value
end

local function makeActor(id)
    local value = { __class = "IsoPlayer", id = id, inventory = makeInventory() }
    value.inventory.owner = value
    function value:getInventory() return self.inventory end
    return value
end

local player, resident = makeActor("recovery-player"), makeActor("recovery-resident")
local actors = { [resident.id] = resident }
local originalResolve, originalIdOf = SC.GameplayUtil.resolveActor, SC.GameplayUtil.idOf
SC.GameplayUtil.resolveActor = function(id) return actors[id], actors[id] and nil or "missing" end
SC.GameplayUtil.idOf = function(actor) return actor and actor.id or nil end

local function snapshotFor(recoveryId, itemType)
    local root = makeItem(itemType, {
        condition = 4, favorite = true,
        modData = {
            LF_TradeRecoveryId = recoveryId,
            LF_TradeRecoveryState = "original",
            payload = "preserved",
        },
    })
    root.parts[1] = makeItem("Base.Scope", {
        condition = 3, modData = { partPayload = "preserved" },
    })
    local snapshot, reason = Persistence.captureDetachedItem(root)
    check(snapshot ~= nil, "detached fixture captures: " .. tostring(reason))
    return snapshot
end

local function envelope(recoveryId, itemType, options)
    options = options or {}
    return {
        version = 1, serial = 1, cursorSerial = 0,
        entries = { {
            recoveryId = recoveryId, serial = 1, factionId = options.factionId or "recovery-test",
            recordedAt = SC_TEST_CLOCK, attempts = options.attempts or 0,
            phase = options.phase or "recovery_pending",
            detachedProof = options.detachedProof == true,
            sourceOwner = options.sourceOwner or { kind = "player" },
            destinationOwner = options.destinationOwner
                or { kind = "actor", id = resident.id },
            itemState = snapshotFor(recoveryId, itemType),
        } },
    }
end

local function countType(inventory, itemType)
    local count, found = 0, nil
    for _, candidate in ipairs(inventory.items) do
        if candidate:getFullType() == itemType then count, found = count + 1, candidate end
    end
    return count, found
end

do
    local root=makeItem("Base.LegacyDetachedWeapon",{condition=4,modData={legacy="root"}})
    local part=makeItem("Base.Scope",{condition=3,modData={legacy="part"}})
    root.parts[1]=part
    function root:getID() error("ordinary detached capture must not request exact native identity") end
    function part:getID() error("list availability true is not exact native identity permission") end
    -- The actual NativeList.get(part,index) returns (part,true), which Lua
    -- forwards to the new private context argument. Public extra arguments also
    -- retain their historical ignored semantics rather than granting policy.
    local snapshot,reason=Persistence.captureDetachedItem(root,true)
    check(snapshot and snapshot.count==2 and snapshot.preserveNativeIds==nil
            and snapshot.roots[1].nativeId==nil and snapshot.roots[1].condition==4
            and snapshot.roots[1].weaponParts[1].nativeId==nil
            and snapshot.roots[1].weaponParts[1].condition==3
            and snapshot.roots[1].weaponParts[1].modData.legacy=="part",
        "legacy detached root/weapon-part capture ignores availability and extra booleans without requesting exact IDs: "..tostring(reason))
    local checked,why=Persistence.validateDetachedItem(snapshot)
    check(checked and checked.preserveNativeIds==nil,
        "legacy detached capture retains its existing validator contract: "..tostring(why))
    local restored,restoreReason=Persistence.restoreDetachedItem(player,checked)
    check(restored and restored:getID()~=root.nativeId and #restored.parts==1
            and restored.parts[1]:getID()~=part.nativeId and restored.parts[1].condition==3,
        "legacy detached reconstruction keeps factory-assigned root/part IDs rather than interpreting a Boolean as authority: "..tostring(restoreReason))
    player.inventory:Remove(restored)
end

-- R1: reconstruction must journal the factory-created native object before an
-- AddItem call can mutate and then throw or return a rejection result.
for _, fault in ipairs({ "throwAfterAddType", "rejectAfterAddType" }) do
    local id = "lf-trade:r1:" .. fault
    local itemType = "Base.Recovery" .. fault
    player.inventory[fault] = itemType
    player.inventory.rejectRemove = true
    check(Trade.restore(envelope(id, itemType, { detachedProof = true })),
        "R1 root insertion fixture restores for " .. fault)
    Trade.recoverPending(player, 1, true)
    local count, partial = countType(player.inventory, itemType)
    check(count == 1 and partial ~= nil and Trade.pendingRecoveryCount() == 1,
        "R1 root mutation retains exactly one journaled partial for " .. fault)
    Trade.recoverPending(player, 1, true)
    check(select(1, countType(player.inventory, itemType)) == 1,
        "R1 retry cannot duplicate the root after " .. fault)
    player.inventory.rejectRemove = false
    check(Trade.recoverPending(player, 1, true),
        "R1 root cleanup and reconstruction complete for " .. fault)
    count, partial = countType(player.inventory, itemType)
    check(count == 1 and partial.modData.LF_TradeRecoveryId == nil,
        "R1 leaves one verified root after " .. fault)
    player.inventory:Remove(partial)
end

-- R1: a weapon part is also journaled before its AddItem boundary.
do
    local id, itemType = "lf-trade:r1:part", "Base.RecoveryPartRoot"
    player.inventory.throwAfterAddType = "Base.Scope"
    player.inventory.rejectRemove = true
    check(Trade.restore(envelope(id, itemType, { detachedProof = true })),
        "R1 weapon-part insertion fixture restores")
    Trade.recoverPending(player, 1, true)
    check(select(1, countType(player.inventory, itemType)) == 1
            and select(1, countType(player.inventory, "Base.Scope")) == 1,
        "R1 weapon-part mutation retains one root and one part")
    Trade.recoverPending(player, 1, true)
    check(select(1, countType(player.inventory, itemType)) == 1
            and select(1, countType(player.inventory, "Base.Scope")) == 1,
        "R1 weapon-part retry creates no copies")
    player.inventory.rejectRemove = false
    check(Trade.recoverPending(player, 1, true),
        "R1 weapon-part cleanup and reconstruction complete")
    local count, rebuilt = countType(player.inventory, itemType)
    check(count == 1 and #rebuilt.parts == 1
            and select(1, countType(player.inventory, "Base.Scope")) == 0,
        "R1 final weapon tree contains one attached part")
    player.inventory:Remove(rebuilt)
end

-- R1: native-ID failure occurs after the root pointer and durable marker have
-- already been retained, so a rejected cleanup cannot orphan the object.
do
    local id, itemType = "lf-trade:r1:id", "Base.RecoveryIdFailure"
    factoryOptions = { failIdOnce = true }
    player.inventory.rejectRemove = true
    check(Trade.restore(envelope(id, itemType, { detachedProof = true })),
        "R1 native-ID failure fixture restores")
    Trade.recoverPending(player, 1, true)
    local count, partial = countType(player.inventory, itemType)
    check(count == 1 and partial.modData.LF_TradeRecoveryId == id
            and Trade.pendingRecoveryCount() == 1,
        "R1 native-ID failure retains its marked root reference")
    Trade.recoverPending(player, 1, true)
    check(select(1, countType(player.inventory, itemType)) == 1,
        "R1 native-ID failure retry creates no copy")
    player.inventory.rejectRemove = false
    check(Trade.recoverPending(player, 1, true),
        "R1 native-ID failure recovers after cleanup becomes available")
    count, partial = countType(player.inventory, itemType)
    check(count == 1, "R1 native-ID recovery leaves one root")
    player.inventory:Remove(partial)
end

-- Failure after the root marker and before full state completion must keep the
-- exact partial object until its removal is proven. A retry may not add a copy.
do
    local id, itemType = "lf-trade:integration:after", "Base.RecoveryRifleAfter"
    factoryOptions = { failFavoriteOnce = true }
    player.inventory.rejectRemove = true
    check(Trade.restore(envelope(id, itemType, { detachedProof = true })),
        "post-marker recovery fixture restores")
    Trade.recoverPending(player, 1, true)
    local count, partial = countType(player.inventory, itemType)
    check(count == 1 and partial.modData.LF_TradeRecoveryState == "building"
            and Trade.pendingRecoveryCount() == 1,
        "failed reconstruction retains one marked partial root")
    Trade.recoverPending(player, 1, true)
    check(select(1, countType(player.inventory, itemType)) == 1,
        "a rejected partial cleanup never creates a second root")
    player.inventory.rejectRemove = false
    local recovered = Trade.recoverPending(player, 1, true)
    count, partial = countType(player.inventory, itemType)
    check(recovered and count == 1 and #partial.parts == 1
            and partial.parts[1]:getFullType() == "Base.Scope"
            and partial.modData.payload == "preserved"
            and partial.modData.LF_TradeRecoveryId == nil
            and Trade.pendingRecoveryCount() == 0,
        "verified cleanup rebuilds exactly one complete root with its weapon part")
    player.inventory:Remove(partial)
end

-- Even a failure before the Lua marker is written has a persisted native ID.
-- A simulated restart must find and clean that exact identity before rebuilding.
do
    local id, itemType = "lf-trade:integration:before", "Base.RecoveryRifleBefore"
    factoryOptions = { failModDataOnce = true }
    player.inventory.rejectRemove = true
    check(Trade.restore(envelope(id, itemType, { detachedProof = true })),
        "pre-marker recovery fixture restores")
    Trade.recoverPending(player, 1, true)
    local saved = Trade.export()
    check(saved and saved.entries[1].reconstructionPartial == true
            and saved.entries[1].partialNativeId ~= nil
            and select(1, countType(player.inventory, itemType)) == 1,
        "pre-marker failure exports its exact native identity")
    check(Trade.restore(saved), "pre-marker recovery survives a simulated restart")
    Trade.recoverPending(player, 1, true)
    check(select(1, countType(player.inventory, itemType)) == 1,
        "restart retry does not duplicate an unmarked partial root")
    player.inventory.rejectRemove = false
    local recovered = Trade.recoverPending(player, 1, true)
    local count, rebuilt = countType(player.inventory, itemType)
    check(recovered and count == 1 and #rebuilt.parts == 1
            and Trade.pendingRecoveryCount() == 0,
        "native identity cleanup completes before one verified rebuild")
    player.inventory:Remove(rebuilt)
end

-- List membership and InventoryItem.getContainer must agree before a marker can
-- close the journal.
do
    local id, itemType = "lf-trade:integration:owner", "Base.RecoveryOwnerConflict"
    local saved = envelope(id, itemType, { detachedProof = false })
    local conflicting = makeItem(itemType, {
        modData = {
            LF_TradeRecoveryId = id,
            LF_TradeRecoveryState = "original",
        },
    })
    player.inventory:AddItem(conflicting)
    conflicting.container = resident.inventory
    check(Trade.restore(saved), "owner-conflict recovery fixture restores")
    local recovered = Trade.recoverPending(player, 1, true)
    check(not recovered and Trade.pendingRecoveryCount() == 1
            and conflicting.modData.LF_TradeRecoveryId == id,
        "a conflicting native owner pointer cannot falsely finish recovery")
    conflicting.container = player.inventory
    player.inventory:Remove(conflicting)
    Trade.reset()
end

-- Absence from the two original inventories after restart is not world-wide
-- absence. Without a durable detached proof, keep the snapshot quarantined.
do
    local id, itemType = "lf-trade:integration:third", "Base.RecoveryThirdContainer"
    local saved = envelope(id, itemType, {
        detachedProof = false,
        attempts = SC.Config.get("tradeRecoveryMaxAttempts") - 1,
    })
    local stash = makeInventory()
    local original = makeItem(itemType, {
        modData = {
            LF_TradeRecoveryId = id,
            LF_TradeRecoveryState = "original",
        },
    })
    stash:AddItem(original)
    check(Trade.restore(saved), "third-container recovery fixture restores")
    local recovered = Trade.recoverPending(player, 1, true)
    local quarantined = Trade.export()
    check(recovered and stash.items[1] == original
            and select(1, countType(player.inventory, itemType)) == 0
            and quarantined.entries[1].phase == "recovery_quarantined",
        "ambiguous absence quarantines the snapshot without duplicating a third-container item")
    Trade.reset()
end


-- R2: a persisted partial flag without a located artifact is not proof that
-- the old object disappeared globally. Third-container and rebuilt-ID cases
-- remain non-creating quarantines.
for _, rebuiltIdentity in ipairs({ false, true }) do
    local suffix = rebuiltIdentity and "rebuilt" or "stash"
    local id, itemType = "lf-trade:r2:" .. suffix, "Base.RecoveryR2" .. suffix
    local saved = envelope(id, itemType, {
        detachedProof = false,
        attempts = SC.Config.get("tradeRecoveryMaxAttempts") - 1,
    })
    saved.entries[1].reconstructionPartial = true
    saved.entries[1].partialNativeId = "424242"
    local partial = makeItem(itemType, {
        nativeId = rebuiltIdentity and 525252 or 424242,
        modData = rebuiltIdentity and {} or { LF_TradeRecoveryBuildId = id },
    })
    local owner = rebuiltIdentity and resident.inventory or makeInventory()
    owner:AddItem(partial)
    check(Trade.restore(saved), "R2 missing-partial fixture restores for " .. suffix)
    local settled = Trade.recoverPending(player, 1, true)
    local exported = Trade.export()
    check(settled and Trade.pendingRecoveryCount() == 1
            and select(1, countType(player.inventory, itemType)) == 0
            and owner.items[1] == partial
            and exported.entries[1].phase == "recovery_quarantined"
            and exported.entries[1].reconstructionPartial == true
            and exported.entries[1].partialNativeId == "424242"
            and exported.entries[1].detachedProof == false,
        "R2 unknown partial location cannot authorize reconstruction for " .. suffix)
    owner:Remove(partial)
    Trade.reset()
end

-- Exercise the ordinary barter entry point with a real-holder lookalike
-- and validate the cold journal using the same persistence code as actors.
do
    local U = SC.GameplayUtil
    local original = { factions = SC.Factions, registry = SC.Registry, stash = SC.HouseholdStash,
        senses = SC.Senses, life = SC.FactionLife, distance = U.distance, canSee = U.canSee,
        getSpecificPlayer = getSpecificPlayer }
    local group = { id = "household-trade-fixture", archetype = "barricaded_household",
        standing = "Trusted", barterUnlocked = true, members = {
            { role = "leader", actorId = resident.id },
        }, jobs = {} }
    local stash, exactIdentity, loaded = makeInventory(), "holder-1", true
    local openReceipts, depositReceipts = {}, {}
    SC.Registry = { byId = function(id) return { actor = actors[id] } end }
    SC.HouseholdStash = {
        identity = function(candidate)
            if candidate == group then return exactIdentity end
        end,
        container = function(candidate)
            if candidate ~= group then return nil, "household_stash_unavailable" end
            if not loaded then return nil, "household_stash_unloaded" end
            return stash
        end,
    }
    SC.provideRole("survivorGroups", "Factions")
    SC.Factions = {
        group = function(id) if id == group.id then return group end end,
        noteTradedContainerItem = function(id, owner, source, item)
            openReceipts[#openReceipts + 1] = { id, owner, source, item }
        end,
        noteTradedContainerDeposit = function(id, owner, source, item)
            depositReceipts[#depositReceipts + 1] = { id, owner, source, item }
        end,
    }
    SC.Senses, SC.FactionLife = nil, nil
    U.distance, U.canSee = function() return 1 end, function() return true end
    getSpecificPlayer = function() return player end

    local function catalogRow(catalog, exact, kind)
        for _, row in ipairs(catalog or {}) do
            if row.item == exact and (kind == nil or row.source == kind) then return row end
        end
        return nil
    end

    local function put(inventory, itemType, options)
        return inventory:AddItem(makeItem(itemType, options))
    end

    local function selectTrade(stock)
        return catalogRow(Trade.catalog(group.id), stock, "stash")
    end

    local payment = put(player.inventory, "Base.Axe")
    local paymentRow = catalogRow(Trade.playerCatalog(player), payment)
    local carried = put(resident.inventory, "Base.Hammer")
    local stock = put(stash, "Base.Saw", { condition = 3, modData = { origin = "house" } })
    local protected = put(stash, "Base.Keepsake", { modData = { LF_QuestItem = true } })
    local food = {}
    for index = 1, 5 do
        food[index] = put(stash, "Base.CannedCornedBeef")
        food[index].getCategory = function() return "Food" end
    end
    local traderRows = Trade.catalog(group.id)
    local stockRow = catalogRow(traderRows, stock, "stash")
    check(stockRow and stockRow.stashId == exactIdentity and stockRow.container == stash
        and traderRows[1] == stockRow and catalogRow(traderRows, carried, "trader"),
        "barter shows real stash and carried goods together, with the small stash listed first")
    check(not catalogRow(traderRows, food[1]) and not catalogRow(traderRows, food[4])
        and catalogRow(traderRows, food[5]) and not catalogRow(traderRows, protected),
        "stash stock respects shared food reserves and quest protection")
    resident.getPrimaryHandItem = function() return carried end
    check(not catalogRow(Trade.catalog(group.id), carried), "barter still protects equipped gear")
    resident.getPrimaryHandItem = nil
    SC.FactionLife = { canTrade = function() return false end }
    check(not Trade.canOpen(group.id, player) and not Trade.catalog(group.id),
        "the sole laid-up resident cannot open barter")
    SC.FactionLife = nil
    local good, why = Trade.barter(group.id, player, { paymentRow }, { stockRow })
    check(good and stock.container == player.inventory and payment.container == resident.inventory
            and stock.condition == 3 and stock.modData.origin == "house"
            and stock.modData.LF_TradeRecoveryId == nil,
        "successful native-style barter swaps the exact live objects: " .. tostring(why))
    check(#openReceipts == 1 and openReceipts[1][1] == group.id
        and openReceipts[1][2] == player and openReceipts[1][3] == stash
        and openReceipts[1][4] == stock, "only the exact sold item is removed from theft evidence")
    check(Trade.pendingRecoveryCount() == 0, "ordinary stash barter needs no durable recovery")
    player.inventory:Remove(stock)
    resident.inventory:Remove(payment)
    resident.inventory:Remove(carried)

    payment = put(player.inventory, "Base.Axe")
    paymentRow = catalogRow(Trade.playerCatalog(player), payment)
    stock = put(stash, "Base.Screwdriver")
    stockRow = selectTrade(stock)
    local originalHolder = stash
    exactIdentity, stash = "holder-2", makeInventory()
    local lookalike = put(stash, "Base.Screwdriver")
    good, why = Trade.barter(group.id, player, { paymentRow }, { stockRow })
    check(not good and why == "household_stash_changed" and lookalike.container == stash
        and stock.container == originalHolder and payment.container == player.inventory,
        "same-type replacement furniture and stock do not satisfy a stale request")
    stockRow = selectTrade(lookalike)
    player.inventory.capacity = 0
    good, why = Trade.barter(group.id, player, { paymentRow }, { stockRow })
    check(not good and why == "player_inventory_full" and lookalike.container == stash
        and payment.container == player.inventory and #openReceipts == 1,
        "capacity failure rolls both exact items back without granting a theft receipt")
    player.inventory.capacity = nil
    lookalike.failIdOnce = true
    good, why = Trade.barter(group.id, player, { paymentRow }, { stockRow })
    check(not good and why == "household_stash_item_unavailable"
        and lookalike.container == stash and payment.container == player.inventory,
        "stash recovery evidence has to be capturable before either item moves")

    local remove = stash.Remove
    function stash:Remove(item)
        remove(self, item)
        if item == lookalike then loaded = false end
    end
    good, why = Trade.barter(group.id, player, { paymentRow }, { stockRow })
    check(not good and why == "transaction_rollback_failed" and lookalike.container == nil
        and payment.container == player.inventory and #openReceipts == 1,
        "unload after native detachment preserves the offered payment and journals the stash item")
    local journal = Trade.export()
    local entry = journal and journal.entries[1]
    check(entry and entry.detachedProof and entry.sourceOwner.kind == "stash"
        and entry.sourceOwner.stashId == exactIdentity
        and entry.itemState.roots[1].nativeId == lookalike.nativeId,
        "the durable journal contains the exact furniture, item identity and detachment proof")
    Trade.reset()
    check(Trade.restore(journal), "the cold stash journal restores before the room streams")
    local clock = SC_TEST_CLOCK
    SC_TEST_CLOCK = clock + 86400000
    Trade.recoverPending(player, 1, true)
    local pending = Trade.export().entries[1]
    check(pending and pending.phase == "recovery_pending" and pending.attempts == 0,
        "an unloaded room cannot consume retries or expire detached stock")
    loaded = true
    SC_TEST_CLOCK = SC_TEST_CLOCK + 10000
    local untouched = Trade.export().entries[1]
    check(untouched and untouched.attempts == 0 and #stash.items == 0,
        "save export is passive even when a pending holder becomes available")
    local getItems = stash.getItems
    function stash:getItems()
        return { size = function() error("injected unreadable native list") end }
    end
    check(not Trade.recoverPending(player, 1, true) and #stash.items == 0,
        "a failed native item-list read cannot prove that the stock is absent")
    stash.getItems = getItems
    check(Trade.recoverPending(player, 1, true), "the journal restores when the exact room returns")
    SC_TEST_CLOCK = clock
    local count, recovered = countType(stash, "Base.Screwdriver")
    check(count == 1 and recovered.nativeId == lookalike.nativeId
        and recovered.container == stash and recovered.modData.LF_TradeRecoveryId == nil
        and Trade.pendingRecoveryCount() == 0 and payment.container == player.inventory,
        "a cold resume restores one item with the same native ID, clears its marker and keeps payment")
    Trade.recoverPending(player, 1, true)
    check(select(1, countType(stash, "Base.Screwdriver")) == 1,
        "repeated recovery cannot produce additional stock")
    stash.Remove = remove
    stash:Remove(recovered)

    -- The native item can survive a marker loss. Never mint a second item
    -- over that stable identity, even with durable detachment evidence.
    local idCollision = put(stash, "Base.Screwdriver", { nativeId = lookalike.nativeId })
    check(Trade.restore(journal), "same-ID collision fixture restores")
    check(not Trade.recoverPending(player, 1, true)
        and select(1, countType(stash, "Base.Screwdriver")) == 1
        and idCollision.container == stash, "an unmarked matching ID prevents reconstruction")
    Trade.reset()
    stash:Remove(idCollision)

    exactIdentity, stash = "replaced-holder", makeInventory()
    check(Trade.restore(journal), "removed-holder fixture restores")
    check(Trade.recoverPending(player, 1, true), "proven detached stock can go back to the resident")
    local returnedCount, returned = countType(resident.inventory, "Base.Screwdriver")
    check(#stash.items == 0 and returnedCount == 1 and returned.nativeId == lookalike.nativeId
        and Trade.pendingRecoveryCount() == 0, "compensation never fills replacement furniture")
    resident.inventory:Remove(returned)

    local tradedThenMoved = put(stash, "Base.Screwdriver")
    local tradedThenMovedRow = selectTrade(tradedThenMoved)
    local oldStash = stash
    local add = player.inventory.AddItem
    function player.inventory:AddItem(item)
        local result = add(self, item)
        if item == tradedThenMoved then
            exactIdentity, stash = "replaced-mid-attach", makeInventory()
        end
        return result
    end
    good, why = Trade.barter(group.id, player, { paymentRow }, { tradedThenMovedRow })
    player.inventory.AddItem = add
    check(not good and why == "transaction_rollback_failed"
        and payment.container == player.inventory and tradedThenMoved.container == player.inventory
        and openReceipts[2][4] == tradedThenMoved,
        "a late holder change keeps the verified player-side item and pending compensation")
    local unsettled = Trade.export().entries[1]
    check(unsettled and not unsettled.detachedProof and unsettled.sourceOwner.stashId
        == "replaced-holder", "a placed item cannot claim detachment during compensation")
    check(Trade.recoverPending(player, 1, true) and tradedThenMoved.container == resident.inventory
        and #stash.items == 0 and #oldStash.items == 0 and payment.container == player.inventory,
        "the exact player-side item compensates the resident when the old shelf disappears")
    resident.inventory:Remove(tradedThenMoved)
    resident.inventory.capacity = 0
    local shelfStock = put(stash, "Base.Saw")
    local shelfRow = selectTrade(shelfStock)
    stash.capacity = 0
    local receiptCount = #openReceipts
    good, why = Trade.barter(group.id, player, { paymentRow }, { shelfRow })
    check(not good and why == "household_stash_full" and shelfStock.container == stash
        and payment.container == player.inventory and #openReceipts == receiptCount
        and Trade.pendingRecoveryCount() == 0,
        "a full resident and shelf reject the whole sale with both exact items restored")
    stash.capacity = 1
    good, why = Trade.barter(group.id, player, { paymentRow }, { shelfRow })
    check(good and why == "trade_paid_to_stash" and payment.container == stash
        and shelfStock.container == player.inventory and #openReceipts == receiptCount + 1
        and openReceipts[#openReceipts][4] == shelfStock,
        "a safe swap uses the exact space freed from the full resident's loaded shelf")
    check(#resident.inventory.items == 0 and Trade.pendingRecoveryCount() == 0,
        "routine barter deliberately leaves neither a journal nor overloaded carrier")
    check(#depositReceipts == 1 and depositReceipts[1][1] == group.id
        and depositReceipts[1][2] == player and depositReceipts[1][3] == stash
        and depositReceipts[1][4] == payment,
        "the exact newly deposited payment immediately enters the stash theft baseline")
    player.inventory:Remove(shelfStock)
    stash:Remove(payment)
    player.inventory:AddItem(payment)
    shelfStock = put(stash, "Base.Saw")
    shelfRow = selectTrade(shelfStock)

    -- Insertion into the shelf succeeded immediately before the room unloaded.
    -- Hold both receipts until the exact shelf and actor can be inspected.
    local addToShelf = stash.AddItem
    function stash:AddItem(item)
        local result = addToShelf(self, item)
        if item == payment then loaded = false end
        return result
    end
    good, why = Trade.barter(group.id, player, { paymentRow }, { shelfRow })
    stash.AddItem = addToShelf
    check(not good and why == "transaction_rollback_failed" and payment.container == stash
        and shelfStock.container == nil and Trade.pendingRecoveryCount() == 2,
        "a failed native shelf payment retains both original owners in the journal")
    local mixedJournal = Trade.export()
    local paymentReceipt, stockReceipt = mixedJournal.entries[1], mixedJournal.entries[2]
    check(paymentReceipt.sourceOwner.kind == "player"
        and paymentReceipt.destinationOwner.kind == "stash"
        and paymentReceipt.destinationOwner.stashId == exactIdentity
        and paymentReceipt.itemState.roots[1].nativeId == payment.nativeId
        and not paymentReceipt.detachedProof and stockReceipt.detachedProof,
        "world-destination and world-source proofs remain distinct in the same save")
    Trade.reset()
    check(Trade.restore(mixedJournal) and not Trade.recoverPending(player, 2, true)
        and payment.container == stash and #player.inventory.items == 0,
        "cold replay waits for the exact unloaded native payment destination")
    local originalShelf, originalIdentity = stash, exactIdentity
    stash, exactIdentity, loaded = makeInventory(), "same-type-lookalike", true
    check(not Trade.recoverPending(player, 1, true) and #stash.items == 0
        and #player.inventory.items == 0 and payment.container == originalShelf,
        "a different holder never authorizes recreating a payment")
    stash, exactIdentity = originalShelf, originalIdentity

    -- Reject the refund to the payer immediately after removing it from the
    -- shelf, then restart again with the new, proven detached item state.
    add = player.inventory.AddItem
    function player.inventory:AddItem(item)
        if item == payment then return false end
        return add(self, item)
    end
    check(not Trade.recoverPending(player, 2, true) and payment.container == nil,
        "compensation can fail after the exact payment leaves the shelf")
    player.inventory.AddItem = add
    local refundJournal = Trade.export()
    check(#refundJournal.entries == 1 and refundJournal.entries[1].detachedProof
        and refundJournal.entries[1].destinationOwner.kind == "stash",
        "a second save retains fresh detachment proof before retrying the refund")
    Trade.reset()
    check(Trade.restore(refundJournal) and Trade.recoverPending(player, 1, true),
        "the detached refund replays after a second cold restart")
    local amount, refunded = countType(player.inventory, "Base.Axe")
    local stockCount, returnedStock = countType(stash, "Base.Saw")
    check(amount == 1 and stockCount == 1 and returnedStock.nativeId == shelfStock.nativeId
        and refunded.nativeId == payment.nativeId and refunded.container == player.inventory
        and refunded.modData.LF_TradeRecoveryId == nil and #openReceipts == receiptCount + 2
        and #depositReceipts == 1,
        "both original IDs return once and only the exact refund is removed from theft evidence")
    player.inventory:Remove(refunded)
    resident.inventory.capacity = nil
    Trade.reset()

    SC.Factions, SC.Registry, SC.HouseholdStash = original.factions, original.registry, original.stash
    SC.Senses, SC.FactionLife = original.senses, original.life
    U.distance, U.canSee = original.distance, original.canSee
    getSpecificPlayer = original.getSpecificPlayer
end

SC.GameplayUtil.resolveActor, SC.GameplayUtil.idOf = originalResolve, originalIdOf
InventoryItemFactory = originalInventoryItemFactory
print("TRADE_PERSISTENCE_RECOVERY_PASS checks=" .. tostring(checks))
