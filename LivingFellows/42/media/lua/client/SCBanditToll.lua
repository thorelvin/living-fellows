-- SPDX-License-Identifier: MIT

local SC = LivingFellows
SC.BanditToll = SC.BanditToll or {}
local Toll = SC.BanditToll

local SUPPLY_VALUE_CAP = 30
local MAX_SUPPLIES = 6
local MAX_TOLL_ITEMS = MAX_SUPPLIES + 1
local MAX_CARGO = 32
local MAX_SQUARE_ITEMS = 192
local RETRY_MS = 3000
local seedTypes = {
    "Base.TinnedBeans", "Base.WaterRationCan", "Base.Bandage",
    "Base.CigarettePack", "Base.Whiskey",
}
local runtimeByOwner = setmetatable({}, { __mode = "k" })

local function U() return SC.GameplayUtil end

local function runtime(owner)
    local state = runtimeByOwner[owner]
    if not state then
        state = {}
        runtimeByOwner[owner] = state
    end
    return state
end

function Toll.forgetRuntime(owner)
    if owner then runtimeByOwner[owner] = nil end
end

local function integer(value, lo, hi)
    return type(value) == "number" and value >= lo and value <= hi and value == math.floor(value)
end

local function validText(value, maximum)
    return type(value) == "string" and #value > 0 and #value <= maximum
end

local function storagePosition(value)
    return type(value) == "table" and integer(value.x, -1000000, 1000000)
        and integer(value.y, -1000000, 1000000) and integer(value.z, -32, 32)
end

local function optionalBoolean(value)
    return value == nil or type(value) == "boolean"
end

local function optionalKey(value)
    return value == nil or validText(value, 128)
end

local function validRows(rows, maximum, allowEmpty, validate)
    if type(rows) ~= "table" or #rows > maximum or (#rows == 0 and not allowEmpty) then
        return false
    end
    local seen, count = {}, 0
    for index, row in pairs(rows) do
        if not integer(index, 1, #rows) or type(row) ~= "table"
            or not validText(row.id, 180) or not validText(row.type, 180)
            or seen[row.id] or not validate(row) then return false end
        seen[row.id] = true
        count = count + 1
    end
    return count == #rows
end

function Toll.validateDrop(drop)
    return type(drop) == "table" and storagePosition(drop.square)
        and optionalKey(drop.collectorKey) and optionalBoolean(drop.settled) and optionalBoolean(drop.announced)
        and validRows(drop.items, MAX_TOLL_ITEMS, false, function(row)
            return optionalBoolean(row.resolved)
        end)
end

function Toll.validateDemand(demand)
    return type(demand) == "table" and validText(demand.label, 640)
        and (demand.speech == nil or validText(demand.speech, 640))
        and optionalBoolean(demand.heldWeapon) and optionalBoolean(demand.exact)
        and not (demand.heldWeapon == true and demand.exact == true)
        and validRows(demand.items, MAX_TOLL_ITEMS, false, function(row) return true end)
        and (demand.heldWeapon ~= true or #demand.items == 1)
        and (demand.refund == nil or Toll.validateDrop(demand.refund))
end

function Toll.validateStash(stash)
    if type(stash) ~= "table" then return false end
    local locator = stash.locator
    return (locator == nil or storagePosition(locator)
            and (locator.objectIndex == nil or integer(locator.objectIndex, 0, 1023))
            and (locator.containerType == nil or validText(locator.containerType, 120)))
        and (stash.seedIndex == nil or integer(stash.seedIndex, 0, #seedTypes + 2))
        and (stash.cargo == nil or validRows(stash.cargo, MAX_CARGO, true, function(row)
            return validText(row.memberKey, 128)
        end))
end

local function position(value)
    local x, y, z = U().position(value)
    if x == nil or y == nil or z == nil then return nil end
    return { x = math.floor(x), y = math.floor(y), z = math.floor(z) }
end

local function existingData(item)
    if not item or U().call(item, "hasModData") == false then return nil end
    return U().modData(item)
end

local function identity(item)
    if not item or U().call(item, "hasModData") == false then return nil end
    return U().itemStableId(item, false)
end

local function favorite(item)
    return U().call(item, "isFavorite") == true
end

local function nameFor(item, fullType)
    local name = U().call(item, "getDisplayName")
    return validText(name, 80) and name:gsub("[%c]", " ") or fullType
end

local function labelFor(selected)
    local labels, count = {}, {}
    for _, row in ipairs(selected) do
        local label = nameFor(row.item, row.type)
        if count[label] == nil then
            labels[#labels + 1] = label
            count[label] = 0
        end
        count[label] = count[label] + 1
    end
    for index, label in ipairs(labels) do
        if count[label] > 1 then labels[index] = tostring(count[label]) .. " × " .. label end
    end
    return table.concat(labels, ", ")
end

-- Spoken list: "the chips, the canned beans and the water bottle". Saying
-- "the" covers any count, so speech needs no number or symbol.
local function speechFor(selected)
    local names, seen = {}, {}
    for _, row in ipairs(selected) do
        local name = "the " .. string.lower(nameFor(row.item, row.type))
        if not seen[name] then
            seen[name] = true
            names[#names + 1] = name
        end
    end
    if #names < 2 then return names[1] end
    return table.concat(names, ", ", 1, #names - 1) .. " and " .. names[#names]
end

local function heldWeapon(player, expected)
    for _, getter in ipairs({ "getPrimaryHandItem", "getSecondaryHandItem" }) do
        local item = U().call(player, getter)
        if item and (expected == nil or identity(item) == expected.id)
            and SC.Trade.canOfferHeldWeapon(player, item) and not favorite(item) then
            return { item = item, container = U().call(item, "getContainer"), type = U().itemType(item) }
        end
    end
end

-- An add-on's standoff (API 1.4) may name exact items: the player's own
-- items of those types, up to each count, never favourites. No value or
-- freshness rule and no held-weapon fallback: the add-on asked for these.
local function quoteExact(player, wanted)
    local rows, reason = SC.Trade.playerCatalog(player)
    if not rows then return nil, reason end
    local need, selected = {}, {}
    for _, row in ipairs(wanted) do need[row.type] = (need[row.type] or 0) + row.count end
    for _, row in ipairs(rows) do
        if #selected >= MAX_TOLL_ITEMS then break end
        if (need[row.type] or 0) > 0 and not favorite(row.item) then
            need[row.type] = need[row.type] - 1
            selected[#selected + 1] = row
        end
    end
    if #selected == 0 then return nil, "bandit_toll_nothing_to_take" end
    local demand = { items = {}, label = labelFor(selected), speech = speechFor(selected), exact = true }
    for _, row in ipairs(selected) do
        demand.items[#demand.items + 1] = { id = U().itemStableId(row.item, true), type = row.type }
    end
    if not Toll.validateDemand(demand) then return nil, "bandit_toll_unreadable" end
    return demand
end

function Toll.quote(group, player)
    if not group or not group.bandit or not player then return nil, "bandit_toll_unavailable" end
    if type(group.take) == "table" then return quoteExact(player, group.take) end
    local rows, reason = SC.Trade.playerCatalog(player)
    if not rows then return nil, reason end
    local tier = group.bandit.threatTier
    local selected, used = {}, {}
    local mostValuable
    if tier == "armed" then
        for _, row in ipairs(rows) do
            if not favorite(row.item) and (tonumber(row.value) or 0) > 0
                and (not mostValuable or row.value > mostValuable.value)
                and SC.Trade.usableTollSupply(row.item, row.category) then
                mostValuable = row
            end
        end
        if mostValuable then used[mostValuable.item] = true end
    end
    local spent = 0
    local function supplies(category)
        for _, row in ipairs(rows) do
            if #selected >= MAX_SUPPLIES then break end
            local value = tonumber(row.value) or 0
            if row.category == category and value > 0 and spent + value <= SUPPLY_VALUE_CAP
                and not used[row.item] and not favorite(row.item)
                and SC.Trade.usableTollSupply(row.item, category) then
                spent = spent + value
                selected[#selected + 1], used[row.item] = row, true
            end
        end
    end
    if tier == "mixed" or tier == "armed" then supplies("ammunition") end
    supplies("food")
    supplies("water")
    if mostValuable then selected[#selected + 1] = mostValuable end
    local fallback = #selected == 0
    if fallback then
        local weapon = heldWeapon(player)
        if not weapon then return nil, "bandit_toll_nothing_to_take" end
        selected[1] = weapon
    end
    local demand = { items = {}, label = labelFor(selected), speech = speechFor(selected),
        heldWeapon = fallback or nil }
    for _, row in ipairs(selected) do
        demand.items[#demand.items + 1] = { id = U().itemStableId(row.item, true), type = row.type }
    end
    if not Toll.validateDemand(demand) then return nil, "bandit_toll_unreadable" end
    return demand
end

-- Match saved receipts only on the original loaded square. A matching item
-- type on its own never confers custody, even after a restart.
local function worldMatches(square, rows)
    local objects, read = U().call(square, "getWorldObjects")
    if not read or objects == nil then return nil end
    local count, countRead = U().call(objects, "size")
    if not countRead and type(objects) == "table" then count = #objects end
    if not integer(count, 0, MAX_SQUARE_ITEMS) then return nil end
    local wanted, found = {}, {}
    for _, row in ipairs(rows) do
        if not row.resolved then wanted[row.id] = row.type end
    end
    for index = 0, count - 1 do
        local wrapper, readable = SC.NativeList.get(objects, index)
        if not readable then return nil end
        local item, itemRead = U().call(wrapper, "getItem")
        if not itemRead then return nil end
        local id = identity(item)
        if id and wanted[id] and U().itemType(item) == wanted[id] then
            if found[id] ~= nil then found[id] = false
            else found[id] = { item = item, wrapper = wrapper } end
        end
    end
    return found
end

local function reachableBox(actor, group, target, action)
    local accessible, targets, reason = U().directInteractionAccess(actor, target, { maximum = 6 })
    if accessible then return true end
    if #targets == 0 or not SC.Navigation or type(SC.Navigation.requestAny) ~= "function" then
        return false, false, reason
    end
    local intent = { action = action, requireSameSquare = true, arrivalDistance = 0.65 }
    if SC.FactionBehavior and SC.FactionBehavior.navigationIntent then
        intent = SC.FactionBehavior.navigationIntent(group, intent)
    end
    local moving, result = SC.Navigation.requestAny(actor, targets, "walk", intent)
    return false, moving, result
end

local function recoveryEntry(owner, id)
    local entry = runtime(owner)[id]
    return entry and U().pendingWorldRecovery(entry.item) and entry or nil
end

-- True once an exact toll item has left the drop square without the collector
-- taking it. Nil while the floor cannot be read, so an unloaded or crowded
-- square never counts as a refusal.
function Toll.dropTakenBack(drop)
    if type(drop) ~= "table" or drop.settled == true or not Toll.validateDrop(drop) then return nil end
    local square = U().loadedSquare(drop.square)
    if not square then return nil end
    local found = worldMatches(square, drop.items)
    if not found then return nil end
    for _, row in ipairs(drop.items) do
        if not row.resolved and found[row.id] == nil and not recoveryEntry(drop, row.id) then
            return true
        end
    end
    return false
end

function Toll.resumeRefund(player, holder)
    local refund = holder and holder.refund
    if not refund then return true end
    if not Toll.validateDrop(refund) then return false, "bandit_toll_refund_pending" end
    local square = U().gridSquare(refund.square.x, refund.square.y, refund.square.z)
    if not square or not U().directInteractionAccess(player, square, { maximum = 6 }) then
        return false, "bandit_toll_refund_pending"
    end
    local found = worldMatches(square, refund.items)
    if not found then return false, "bandit_toll_refund_pending" end
    local inventory = U().inventory(player)
    for _, row in ipairs(refund.items) do
        if not row.resolved then
            local entry = found[row.id]
            if entry == nil then entry = recoveryEntry(refund, row.id) end
            if entry == nil then
                row.resolved = true
            elseif entry and inventory and U().takeWorldItemVerified(entry.wrapper, inventory, entry.item) then
                row.resolved = true
            else
                return false, "bandit_toll_refund_pending"
            end
        end
    end
    holder.refund = nil
    Toll.forgetRuntime(refund)
    return false, "bandit_toll_refunded"
end

local function paymentRows(player, demand)
    local expected, result, seen = {}, {}, {}
    for index, row in ipairs(demand.items) do expected[row.id] = index end
    local rows
    if demand.heldWeapon then
        local weapon = heldWeapon(player, demand.items[1])
        rows = weapon and { weapon } or {}
    else
        rows = SC.Trade.playerCatalog(player) or {}
    end
    for _, row in ipairs(rows) do
        local id = identity(row.item)
        local index = id and expected[id]
        if index then
            if seen[id] then return nil end
            seen[id] = true
            local usable = demand.heldWeapon or demand.exact or ((tonumber(row.value) or 0) > 0
                and SC.Trade.usableTollSupply(row.item, row.category))
            if usable and demand.items[index].type == row.type and not favorite(row.item)
                and U().containerContainsIdentity(row.container, row.item) == true then
                result[index] = row
            end
        end
    end
    for index = 1, #demand.items do if not result[index] then return nil end end
    return result
end

local function restoreHands(player, item, source, primary, secondary)
    if U().containerContainsIdentity(source, item) ~= true then return end
    if primary == item then U().call(player, "setPrimaryHandItem", item) end
    if secondary == item then U().call(player, "setSecondaryHandItem", item) end
end

function Toll.pay(group, player, demand)
    local bandit = group and group.bandit
    if not player or not bandit or bandit.demand ~= demand
        or bandit.engagement ~= "demanding" or not Toll.validateDemand(demand) then
        return false, "bandit_toll_stale"
    end
    if bandit.refund then return false, "bandit_toll_refund_pending" end
    local ready, refundReason = Toll.resumeRefund(player, demand)
    if not ready then return false, refundReason end
    local square = U().squareOf(player)
    local point = square and position(square)
    if not point then return false, "bandit_toll_drop_unavailable" end
    local rows = paymentRows(player, demand)
    if not rows then return false, "bandit_toll_items_changed" end
    local drop = { square = point, items = {} }
    local primary = U().call(player, "getPrimaryHandItem")
    local secondary = U().call(player, "getSecondaryHandItem")
    local rolled = {}
    for index, row in ipairs(rows) do
        if demand.heldWeapon then
            if primary == row.item then U().call(player, "setPrimaryHandItem", nil) end
            if secondary == row.item then U().call(player, "setSecondaryHandItem", nil) end
        end
        local item = demand.items[index]
        local dropped, wrapper = U().dropItem(row.container, square, row.item)
        if not dropped then wrapper = U().call(row.item, "getWorldItem") end
        if wrapper then rolled[#rolled + 1] = { wrapper = wrapper, row = row, item = item } end
        if not dropped or U().call(wrapper, "getItem") ~= row.item
            or U().worldItemPresent(square, wrapper) ~= true
            or U().containerContainsIdentity(row.container, row.item) ~= false then
            local refund = { square = point, items = {} }
            for rollback = #rolled, 1, -1 do
                local trial = rolled[rollback]
                local restored, _, detail = U().takeWorldItemVerified(
                    trial.wrapper, trial.row.container, trial.row.item)
                if not restored and U().containerContainsIdentity(trial.row.container, trial.row.item) ~= true then
                    refund.items[#refund.items + 1] = trial.item
                    if detail and detail.recovery then
                        runtime(refund)[trial.item.id] = { wrapper = trial.wrapper, item = trial.row.item }
                    end
                end
                restoreHands(player, trial.row.item, trial.row.container, primary, secondary)
            end
            restoreHands(player, row.item, row.container, primary, secondary)
            if #refund.items > 0 then demand.refund = refund end
            return false, demand.refund and "bandit_toll_refund_pending" or "bandit_toll_drop_failed"
        end
        drop.items[#drop.items + 1] = { id = item.id, type = item.type }
    end
    return true, drop
end

local function memberActor(member)
    if not member or member.alive == false or member.departed == true or member.away
        or member.surrendered == true or not member.actorId then return nil end
    local record = SC.Registry.byId(member.actorId)
    local actor = record and record.actor
    return actor and U().isValidActor(actor) and U().squareOf(actor) and actor or nil
end

local function rowForMember(rows, memberKey)
    for index, row in ipairs(rows or {}) do
        if row.memberKey == memberKey then return row, index end
    end
end

function Toll.acceptCollectionCargo(group, memberKey, source, item, verifiedTake)
    local bandit = group and group.bandit
    if not bandit or not source or not item then return false, "bandit_collection_cargo_unavailable" end
    local stash = bandit.stash or {}
    local cargo = stash.cargo or {}
    if #cargo >= MAX_CARGO then return false, "bandit_stash_has_pending_cargo" end
    local actor
    for _, member in ipairs(group.members) do
        if member.key == memberKey then actor = memberActor(member) break end
    end
    local inventory = actor and U().inventory(actor)
    if not inventory or U().containerContainsIdentity(source, item) ~= true
        or U().containerHasRoom(inventory, actor, item) ~= true then
        return false, "bandit_cannot_carry_collection"
    end
    local id, kind = U().itemStableId(item, true), U().itemType(item)
    if not id or not kind then return false, "bandit_collection_item_unidentified" end
    for _, row in ipairs(cargo) do
        if row.id == id then return false, "bandit_collection_item_already_claimed" end
    end
    local moved, reason
    if verifiedTake then
        local transport = SC.WorkTransport
        if not transport or type(transport.transferVerified) ~= "function" then
            return false, "bandit_collection_transfer_unavailable"
        end
        moved, reason = transport.transferVerified(source, inventory, item, actor)
    else
        moved, reason = U().transferItemVerified(source, inventory, item)
    end
    if not moved then return false, reason end
    if U().containerContainsIdentity(inventory, item) ~= true
        or U().containerContainsIdentity(source, item) ~= false then
        U().transferItemVerified(inventory, source, item)
        return false, "bandit_collection_ownership_unverified"
    end
    local receipt = { id = id, type = kind, memberKey = memberKey }
    cargo[#cargo + 1] = receipt
    stash.cargo, bandit.stash = cargo, stash
    return true, "bandit_collection_cargo_carried", receipt
end

local function collector(group, drop)
    local state = runtime(drop)
    local now = U().nowMs()
    local best, bestDistance
    for _, member in ipairs(group.members) do
        local actor = memberActor(member)
        if actor and U().sameFloor(actor, drop.square)
            and now >= (state[member.key] or 0) then
            if member.key == drop.collectorKey then return member end
            local distance = U().distance(actor, drop.square)
            if not best or distance < bestDistance then
                best, bestDistance = member, distance
            end
        end
    end
    drop.collectorKey = best and best.key or nil
    return best
end

function Toll.intent(actor, group, player)
    local bandit = group and group.bandit
    if not bandit or not player then return nil end
    local drop = bandit.drop
    if drop and not drop.settled and bandit.engagement == "paid"
        and bandit.collectionReleased == true and U().loadedSquare(drop.square) then
        local member = collector(group, drop)
        if member and memberActor(member) == actor then
            return { kind = "faction", mode = "bandit_collect_toll", priority = 44,
                factionId = group.id, memberKey = member.key }
        end
    end
    local stash = bandit.stash
    if stash and stash.locator and stash.cargo and #stash.cargo > 0
        and U().loadedSquare(stash.locator) and U().nowMs() >= (runtime(stash)[actor] or 0) then
        for _, member in ipairs(group.members) do
            if memberActor(member) == actor and rowForMember(stash.cargo, member.key) then
                return { kind = "faction", mode = "bandit_store_toll", priority = 38,
                    factionId = group.id, memberKey = member.key }
            end
        end
    end
end

local function resolveStash(group)
    local stash = group.bandit.stash
    if not stash or not stash.locator then return nil, "bandit_stash_unavailable" end
    local container, reason, locator = SC.Factions.resolveQuestContainer(
        stash.locator, group.house.bounds, group.house.anchor)
    if container and locator then stash.locator = locator end
    return container, reason
end

local function seedType(group, index)
    if seedTypes[index] then return seedTypes[index] end
    local tier = group.bandit.threatTier
    if index == #seedTypes + 1 and (tier == "mixed" or tier == "armed") then
        return group.bandit.firearmKind == "shotgun" and "Base.ShotgunShellsBox" or "Base.Bullets9mmBox"
    end
    if index == #seedTypes + 2 and tier == "armed" and U().stableHash(group.id) % 4 == 0 then
        return group.bandit.firearmKind == "shotgun" and "Base.Shotgun" or "Base.Pistol"
    end
end

local function pruneCargo(group, stash)
    if not stash.cargo or #stash.cargo == 0 then return end
    local present = {}
    for _, member in ipairs(group.members) do
        if member.alive ~= false and member.departed ~= true and not member.away then present[member.key] = true end
    end
    for index = #stash.cargo, 1, -1 do
        if not present[stash.cargo[index].memberKey] then table.remove(stash.cargo, index) end
    end
end

function Toll.seedStash(group, actor)
    local stash = group and group.bandit and group.bandit.stash
    if not stash or not actor then return false, "bandit_stash_unavailable" end
    pruneCargo(group, stash)
    local nextIndex = (stash.seedIndex or 0) + 1
    local itemType = seedType(group, nextIndex)
    if not itemType then return true, "bandit_stash_seeded" end
    local state = runtime(stash)
    local now = U().nowMs()
    if now < (state.seedRetry or 0) then return false, "bandit_stash_waiting" end
    local container, reason = resolveStash(group)
    if not container then
        state.seedRetry = now + RETRY_MS
        return false, reason
    end
    local tag = group.id .. ":stash:" .. tostring(nextIndex)
    for _, item in ipairs(U().inventoryItems(container, MAX_SQUARE_ITEMS)) do
        local data = existingData(item)
        if data and data.LF_BanditStashSeed == tag then
            stash.seedIndex = nextIndex
            return true, "bandit_stash_seed_exists"
        end
    end
    local item = type(instanceItem) == "function" and instanceItem(itemType) or nil
    local data = item and U().modData(item)
    if not data or not U().containerHasRoom(container, actor, item) then
        state.seedRetry = now + RETRY_MS
        return false, "bandit_stash_seed_waiting"
    end
    data.LF_BanditStashSeed = tag
    if not U().addItem(container, item) or U().containerContainsIdentity(container, item) ~= true then
        state.seedRetry = now + RETRY_MS
        return false, "bandit_stash_seed_waiting"
    end
    stash.seedIndex = nextIndex
    U().refreshContainerVisuals(container)
    return true, "bandit_stash_seed_added"
end

local function announceCollection(actor, group, drop)
    if drop.announced then return end
    drop.announced = true
    local now = U().nowMs()
    if now < (tonumber(group.nextBarkAt) or 0) then return end
    group.nextBarkAt = now + (U().config("factionBarkCooldownMs"))
    if SC.Dialogue and type(SC.Dialogue.say) == "function" then
        SC.Dialogue.say(actor, "faction.bandit.collect", nil, nil, { fallback = "I've got it." })
    else
        U().say(actor, "I've got it.")
    end
end

local function collectDrop(actor, group, player, memberKey)
    local bandit = group.bandit
    local drop = bandit.drop
    if not player or bandit.engagement ~= "paid" or bandit.collectionReleased ~= true or not drop
        or drop.settled or drop.collectorKey ~= memberKey or U().distance(player, drop.square) < 3 then
        return false, "bandit_toll_collection_stale"
    end
    local square = U().loadedSquare(drop.square)
    if not square then return false, "bandit_toll_collection_unloaded" end
    local at, moved, reason = reachableBox(actor, group, square, "bandit_collect_toll")
    if not at then
        if not moved then runtime(drop)[memberKey] = U().nowMs() + RETRY_MS end
        return moved, reason
    end
    local found = worldMatches(square, drop.items)
    if not found then
        runtime(drop)[memberKey] = U().nowMs() + RETRY_MS
        return false, "bandit_toll_collection_unreadable"
    end
    local inventory = U().inventory(actor)
    local state = runtime(drop)
    local stash = bandit.stash or {}
    bandit.stash = stash
    stash.cargo = stash.cargo or {}
    for _, row in ipairs(drop.items) do
        if not row.resolved then
            local exact = found[row.id]
            if exact == nil then exact = recoveryEntry(drop, row.id) end
            if exact == nil then
                row.resolved = true
            else
                local accepted, _, detail
                if exact and inventory and #stash.cargo < MAX_CARGO
                    and U().containerHasRoom(inventory, actor, exact.item) then
                    accepted, _, detail = U().takeWorldItemVerified(exact.wrapper, inventory, exact.item)
                end
                if not accepted then
                    if detail and detail.recovery then state[row.id] = exact end
                    state[memberKey] = U().nowMs() + RETRY_MS
                    return false, "bandit_toll_collection_retry"
                end
                state[row.id] = nil
                stash.cargo[#stash.cargo + 1] = { id = row.id, type = row.type, memberKey = memberKey }
                row.resolved = true
                local pending = false
                for _, remaining in ipairs(drop.items) do if not remaining.resolved then pending = true end end
                drop.settled = not pending
                announceCollection(actor, group, drop)
                if drop.settled then Toll.forgetRuntime(drop) end
                return true, "bandit_toll_collected"
            end
        end
    end
    drop.settled = true
    Toll.forgetRuntime(drop)
    return true, "bandit_toll_settled"
end

local function storeToll(actor, group, memberKey, raid)
    local stash = group.bandit.stash
    if not stash then return false, "bandit_toll_storage_stale" end
    local owner = raid or stash
    if raid and (not stash.locator or not U().loadedSquare(stash.locator)
        or U().nowMs() < (runtime(owner)[actor] or 0)) then
        return false, "bandit_raid_intake_waiting"
    end
    local indices, byId = {}, {}
    for index, row in ipairs(stash.cargo or {}) do
        if row.memberKey == memberKey and (not raid or SC.BanditRaidLoot.matchesCargo(raid, row)) then
            indices[#indices + 1], byId[row.id] = index, row
            if not raid then break end
        end
    end
    if #indices == 0 then return false, "bandit_toll_storage_stale" end
    local function defer(reason)
        runtime(owner)[actor] = U().nowMs() + RETRY_MS
        return false, reason
    end
    local container, reason = resolveStash(group)
    if not container then return defer(reason) end
    local object = U().call(container, "getParent") or U().loadedSquare(stash.locator)
    local at, moved, moveReason = reachableBox(actor, group, object, "bandit_store_toll")
    if not at then
        if not moved then return defer(moveReason) end
        return moved, moveReason
    end
    local inventory = U().inventory(actor)
    local carried, remaining = {}, #indices
    for _, item in ipairs(U().inventoryItems(inventory, MAX_SQUARE_ITEMS)) do
        local id = identity(item)
        local row = byId[id]
        if row and not carried[id] and U().itemType(item) == row.type then
            carried[id] = item
            remaining = remaining - 1
            if remaining == 0 then break end
        end
    end
    local failure = "bandit_toll_carrier_item_missing"
    for _, index in ipairs(indices) do
        local item = carried[stash.cargo[index].id]
        if item then
            local room, roomReason = U().containerHasRoom(container, actor, item)
            if room then
                local stored, storeReason = U().transferItemVerified(inventory, container, item)
                if not stored then return defer(storeReason) end
                table.remove(stash.cargo, index)
                return true, "bandit_toll_stored"
            end
            failure = roomReason
        end
    end
    return defer(failure)
end

function Toll.storeRaidCargo(actor, group, raid, memberKey)
    if not actor or not group or not group.bandit or not raid or group.nightParty ~= raid
        or raid.kind ~= "raid" or raid.phase ~= "returning" then
        return false, "bandit_raid_intake_stale"
    end
    local member = SC.Factions.member(group, memberKey)
    local row = member and SC.BanditRaidParty.row(group, member)
    if not row or row.returned or memberActor(member) ~= actor then
        return false, "bandit_raid_intake_stale"
    end
    return storeToll(actor, group, memberKey, raid)
end

function Toll.update(actor, group, player, intent)
    if not group or not group.bandit or not intent or not intent.memberKey then
        return false, "bandit_toll_stale"
    end
    for _, member in ipairs(group.members) do
        if member.key == intent.memberKey and memberActor(member) == actor then
            if intent.mode == "bandit_collect_toll" then
                return collectDrop(actor, group, player, member.key)
            elseif intent.mode == "bandit_store_toll" then
                return storeToll(actor, group, member.key)
            end
        end
    end
    return false, "bandit_toll_stale"
end

return Toll
