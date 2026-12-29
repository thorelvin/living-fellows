-- SPDX-License-Identifier: MIT

if type(require) == "function" then require "SCLifecycle" end
if type(require) == "function" then pcall(require, "SCNativeList") end

local SC = LivingFellows
if not SC.Custody then require "SCCustody" end
local Custody = SC.Custody
local WorkChecks = SC.CustodyWorkChecks
if not SC.SaveSections and type(require) == "function" then require "SCSaveSections" end
SC.Trade = SC.Trade or {}

local Trade = SC.Trade
local authorized = false
local authorizationSerial = 0
local pendingRecoveries = {}
local recoverySerial = 0
local recoveryCursorSerial = 0
local recoveryMarker = "LF_TradeRecoveryId"
local recoveryStateMarker = "LF_TradeRecoveryState"
local recoveryBuildMarker = "LF_TradeRecoveryBuildId"

if not Custody.registered("trade-recovery", "SCTrade") then
    Custody.claim {
        name = "trade-recovery", owner = "SCTrade",
        marks = { "LF_TradeRecoveryId", "LF_TradeRecoveryState", "LF_TradeRecoveryBuildId" },
        check = WorkChecks.tradeRecovery,
        variants = { truthy = WorkChecks.tradeRecoveryTruthy, taxi = WorkChecks.tradeRecoveryTaxi },
    }
end

if not Custody.registered("quest-reward", "SCTrade") then
    Custody.claim {
        name = "quest-reward", owner = "SCTrade", marks = { "LF_QuestReward" },
        check = WorkChecks.questReward,
        variants = { truthy = WorkChecks.questRewardTruthy },
    }
end

local values = {
    ["Base.Plank"] = 4, ["Base.Nails"] = 1, ["Base.NailsBox"] = 20,
    ["Base.Hammer"] = 18, ["Base.HandAxe"] = 28, ["Base.Axe"] = 45,
    ["Base.Bandage"] = 6, ["Base.Disinfectant"] = 18, ["Base.FirstAidKit"] = 32,
    ["Base.WaterBottle"] = 10, ["Base.CannedSardines"] = 8,
    ["Base.CannedCornedBeef"] = 10, ["Base.Battery"] = 5, ["Base.Lighter"] = 7,
}
local categoryValues = {
    food = 6, water = 8, ammunition = 4, medicine = 8,
    weapon = 10, tools = 8, construction = 3, clothing = 2, other = 1,
}

local function U()
    return SC.GameplayUtil
end

local function clampInteger(value, minimum, maximum)
    return math.max(minimum, math.min(maximum, math.floor(value)))
end

local function recoveryEntryLimit()
    return clampInteger(U().config("tradeRecoveryMaxEntries"), 1, 4096)
end

local function pendingRecoveryCount()
    local count = 0
    for _ in pairs(pendingRecoveries) do count = count + 1 end
    return count
end

local function invoke(object, methodName, ...)
    local value, called, b, c = U().call(object, methodName, ...)
    return called, value, b, c
end

local function perceptionRuntime(actor)
    if actor == nil or not SC.Registry or type(SC.Registry.idOf) ~= "function"
        or type(SC.Registry.byId) ~= "function" then return nil end
    local id = SC.Registry.idOf(actor)
    local record = id and SC.Registry.byId(id) or nil
    return record and record.runtime or nil
end

local function safePerceptionComplete(snapshot)
    if SC.Senses and type(SC.Senses.isCompleteObservation) == "function" then
        local called, safe, reason = pcall(SC.Senses.isCompleteObservation, snapshot)
        if not called then return false, "danger_check_unavailable" end
        return safe == true, reason
    end
    if type(snapshot) ~= "table" or snapshot.valid ~= true then
        return false, "danger_check_unavailable"
    end
    if (tonumber(snapshot.threatCount) or 0) > 0 then return false, "danger_nearby" end
    if snapshot.scanComplete ~= true or snapshot.scanDiscoveryComplete ~= true
        or snapshot.scanVisualComplete ~= true then
        return false, "danger_check_pending"
    end
    if type(snapshot.nativeDiscovery) == "table"
        and (snapshot.nativeDiscovery.complete ~= true
            or snapshot.nativeDiscovery.freshComplete ~= true) then
        return false, "danger_check_pending"
    end
    return true
end

local listSize = SC.NativeList.size
local listGet = SC.NativeList.get

local function fullType(item)
    local ok, value = invoke(item, "getFullType")
    return ok and type(value) == "string" and value or ""
end

local function itemCategory(item)
    local ok, category = invoke(item, "getCategory")
    category = ok and string.lower(tostring(category or "")) or ""
    local itemType = string.lower(fullType(item))
    local foodOk, food = invoke(item, "isFood")
    if (foodOk and food == true) or category == "food" then return "food" end
    local waterOk, water = invoke(item, "isWaterSource")
    if (waterOk and water == true) or string.find(itemType, "water", 1, true) then return "water" end
    if string.find(category, "ammo", 1, true) or string.find(itemType, "ammo", 1, true)
        or string.find(itemType, "bullets", 1, true) then return "ammunition" end
    if string.find(itemType, "bandage", 1, true)
        or string.find(itemType, "disinfect", 1, true)
        or string.find(itemType, "rippedsheets", 1, true)
        or string.find(itemType, "alcoholwipes", 1, true)
        or string.find(itemType, "firstaid", 1, true)
        or string.find(category, "medical", 1, true) then return "medicine" end
    local weaponOk, weapon = invoke(item, "IsWeapon")
    if weaponOk and weapon == true then return "weapon" end
    if string.find(itemType, "hammer", 1, true) or string.find(itemType, "saw", 1, true)
        or string.find(itemType, "screwdriver", 1, true) then return "tools" end
    if string.find(itemType, "plank", 1, true) or string.find(itemType, "nails", 1, true)
        or category == "material" then return "construction" end
    return category
end

Trade.itemCategory = itemCategory

local function readableItems(container)
    local ok, items = invoke(container, "getItems")
    if not ok or items == nil then return nil end
    if type(items) == "table" and type(items.size) ~= "function" then return items, #items end
    local sizeOk, count = invoke(items, "size")
    count = tonumber(count)
    if sizeOk and count and count >= 0 and count <= 8192 and count % 1 == 0 then
        return items, count
    end
    return nil
end

local function collect(container, rows, depth, budget, flat)
    if container == nil then return end
    if depth > 4 or budget.count <= 0 then
        budget.complete = false
        return
    end
    local items, count = readableItems(container)
    if not items then
        budget.complete = false
        return
    end
    for index = 0, count - 1 do
        if budget.count <= 0 then budget.complete = false break end
        budget.count = budget.count - 1
        local item, available = listGet(items, index)
        if not available or not item then
            budget.complete = false
            return
        end
        rows[#rows + 1] = { item = item, container = container }
        if not flat then
            local nestedOk, nested = invoke(item, "getInventory")
            if nestedOk and nested ~= nil and nested ~= container then
                collect(nested, rows, depth + 1, budget)
            end
        end
    end
end

local function actorInventory(actor)
    local ok, inventory = invoke(actor, "getInventory")
    return ok and inventory or nil
end

local function actorForGroup(group, forBarter)
    if type(group) ~= "table" then return nil end
    local fallback, unavailable
    for _, member in ipairs(group.members or {}) do
        if member.alive ~= false and member.away == nil and member.departed ~= true
            and member.actorId then
            local record = SC.Registry and SC.Registry.byId(member.actorId) or nil
            if record and record.actor then
                local allowed, reason = true, nil
                if forBarter and SC.FactionLife and SC.FactionLife.canTrade then
                    allowed, reason = SC.FactionLife.canTrade(group, record.actor)
                end
                if allowed then
                    if member.role == "leader" then return record.actor end
                    fallback = fallback or record.actor
                else
                    unavailable = unavailable or reason
                end
            end
        end
    end
    return fallback, unavailable
end

local function actorForGroupExcluding(group, excludedActorId)
    if type(group) ~= "table" then return nil end
    local fallback
    for _, member in ipairs(group.members or {}) do
        if member.alive ~= false and member.away == nil and member.departed ~= true
            and member.actorId and member.actorId ~= excludedActorId then
            local record = SC.Registry and SC.Registry.byId(member.actorId) or nil
            if record and record.actor then
                if member.role == "leader" then return record.actor end
                fallback = fallback or record.actor
            end
        end
    end
    return fallback
end

local function isEquipped(actor, item)
    local ok, primary = invoke(actor, "getPrimaryHandItem")
    if ok and primary == item then return true end
    ok, primary = invoke(actor, "getSecondaryHandItem")
    if ok and primary == item then return true end
    local wornOk, worn = invoke(actor, "getWornItems")
    if wornOk and worn ~= nil then
        local containsOk, contains = invoke(worn, "contains", item)
        if containsOk and contains == true then return true end
    end
    return false
end

local function clearQuestTags(item)
    local data = U().modData(item)
    if type(data) ~= "table" then return end
    data.LF_QuestItem, data.LF_QuestReward = nil, nil
    data.LF_QuestId, data.LF_QuestInstanceId = nil, nil
    data.LF_QuestFactionId, data.LF_QuestRewardChoice = nil, nil
end

local function existingModData(item)
    if type(item) == "table" then return item.modData or item.__modData end
    local hasData, called = invoke(item, "hasModData")
    if called and hasData ~= true then return nil end
    return U().modData(item)
end

local function readTradeData(item)
    local data = existingModData(item)
    if type(data) == "table" then return data end
end

local function tradeQuestHeld(item, data)
    if not data or (data.LF_QuestItem ~= true and data.LF_QuestReward ~= true) then return end
    local group = data.LF_QuestFactionId and SC.Factions and type(SC.Factions.group) == "function"
        and SC.Factions.group(data.LF_QuestFactionId) or nil
    local active = group and group.social and group.social.contract and group.social.contract.active or nil
    if active and active.id == data.LF_QuestId and active.status == "active" then return true end
    -- Settle tags on a known withdrawn contract. An unavailable faction can still own the item.
    if group then clearQuestTags(item) else return true end
end

Custody.define("trade", {
    { steps = {
        { check = function(item, _, ctx)
            return ctx.allowHeld ~= true and isEquipped(ctx.actor, item)
        end },
    } },
    { read = readTradeData, steps = {
        "trade-recovery",
        { name = "trader-key", fallback = WorkChecks.traderKeyMarked },
        { check = tradeQuestHeld },
        { check = function(item, _, ctx)
            if SC.PersonalItems and type(SC.PersonalItems.isProtected) == "function" then
                local operation = ctx.operation and "authored_note_handover" or "trade"
                local ok, result = pcall(SC.PersonalItems.isProtected, item, ctx.actor, operation, nil, nil, ctx.operation)
                if ok and result == true then return true end
            end
        end },
    } },
})

local function protected(actor, item, allowHeld, noteKey)
    if Custody.noteProtected(item, noteKey and "authored_note_handover", noteKey) then return true end
    return (Custody.check("trade", item, actor, noteKey, nil, nil, nil, nil, allowHeld))
end

Trade._protected = protected

local function hasContents(item)
    local ok, nested = invoke(item, "getInventory")
    if not ok or nested == nil then return false end
    local itemsOk, items = invoke(nested, "getItems")
    return itemsOk and items ~= nil and listSize(items) > 0
end

local function containerBelongsTo(container, root, depth)
    if container == root then return true end
    if container == nil or root == nil or (depth or 0) > 5 then return false end
    local itemOk, containingItem = invoke(container, "getContainingItem")
    if not itemOk or containingItem == nil then return false end
    local parentOk, parent = invoke(containingItem, "getContainer")
    if not parentOk or parent == container then return false end
    return containerBelongsTo(parent, root, (depth or 0) + 1)
end

local containerMembership

local function validateRows(rows, actor, root, allowProtected, stash, stashId, authoredNotes)
    local seen = {}
    for _, row in ipairs(rows or {}) do
        if type(row) ~= "table" or row.item == nil or row.container == nil then
            return false, "invalid_trade_selection"
        end
        if seen[row.item] then return false, "duplicate_trade_selection" end
        seen[row.item] = true
        local currentOk, current = invoke(row.item, "getContainer")
        local fromStash = stash ~= nil and row.container == stash
        if row.stashId ~= nil and (not fromStash or row.stashId ~= stashId) then
            return false, "household_stash_changed"
        end
        if not currentOk or current ~= row.container
            or (not fromStash and not containerBelongsTo(row.container, root, 0))
            or containerMembership(row.container, row.item) ~= true then
            return false, "trade_selection_changed"
        end
        if hasContents(row.item) then return false, "container_must_be_empty" end
        local noteKey = authoredNotes and row.authoredNote
        if noteKey and (not SC.Notes or SC.Notes.itemKey(row.item) ~= noteKey) then
            return false, "trade_selection_changed"
        end
        if allowProtected and Custody.noteProtected(row.item, noteKey and "authored_note_handover", noteKey)
            or not allowProtected and protected(actor, row.item, nil, noteKey) then
            return false, "protected_trade_item"
        end
    end
    return true
end

local function matches(row, requirement)
    if requirement.type then return fullType(row.item) == requirement.type end
    if requirement.category then return itemCategory(row.item) == requirement.category end
    local rowType, rowCategory = fullType(row.item), itemCategory(row.item)
    for _, value in ipairs(type(requirement.types) == "table" and requirement.types or {}) do
        if rowType == value then return true end
    end
    for _, value in ipairs(type(requirement.categories) == "table"
        and requirement.categories or {}) do
        if rowCategory == value then return true end
    end
    return false
end

local function requirementHasCategory(requirement, wanted)
    if requirement.category == wanted then return true end
    for _, value in ipairs(type(requirement.categories) == "table"
        and requirement.categories or {}) do
        if value == wanted then return true end
    end
    return false
end

local function positiveRemainingUses(item)
    local inspected = false
    for _, methodName in ipairs({ "getCurrentUses", "getDrainableUsesInt" }) do
        local ok, value = invoke(item, methodName)
        if ok and tonumber(value) ~= nil then
            inspected = true
            if tonumber(value) > 0 then return true end
        end
    end
    local deltaOk, delta = invoke(item, "getUsedDelta")
    if deltaOk and tonumber(delta) ~= nil then
        inspected = true
        if tonumber(delta) > 0 then return true end
    end
    return not inspected
end

-- Tainted or poisoned water is not drinking water. A household asking for
-- water must not accept a bottle of it as the clean water it asked for.
local function unsafeWater(item, fluid)
    local itemTaintedOk, itemTainted = invoke(item, "isTaintedWater")
    if itemTaintedOk and itemTainted == true then return true end
    if fluid == nil then return false end
    local poisonOk, poisonous = invoke(fluid, "isPoisonous")
    if poisonOk and poisonous == true then return true end
    local taintedOk, tainted = invoke(fluid, "isTainted")
    if taintedOk and tainted == true then return true end
    local constantOk, taintedWater = pcall(function() return Fluid and Fluid.TaintedWater end)
    if constantOk and taintedWater ~= nil then
        local containsOk, contains = invoke(fluid, "contains", taintedWater)
        if containsOk and contains == true then return true end
    end
    return false
end

local function suitableForRequirement(item, requirement)
    local category = itemCategory(item)
    local brokenOk, broken = invoke(item, "isBroken")
    if brokenOk and broken == true then return false, "broken" end
    local conditionOk, condition = invoke(item, "getCondition")
    if conditionOk and tonumber(condition) ~= nil and tonumber(condition) <= 0 then
        return false, "broken"
    end
    if category == "food" or requirementHasCategory(requirement, "food") then
        local rottenOk, rotten = invoke(item, "isRotten")
        local burntOk, burnt = invoke(item, "isBurnt")
        if rottenOk and rotten == true then return false, "rotten" end
        if burntOk and burnt == true then return false, "burnt" end
    end
    if category == "water" or requirementHasCategory(requirement, "water") then
        local waterOk, water = invoke(item, "isWaterSource")
        if not waterOk or water ~= true then return false, "empty_or_unsafe_water" end
        local fluidOk, fluid = invoke(item, "getFluidContainer")
        if fluidOk and fluid ~= nil then
            local amountOk, amount = invoke(fluid, "getAmount")
            if not amountOk or tonumber(amount) == nil or tonumber(amount) <= 0 then
                return false, "empty_or_unsafe_water"
            end
        end
        if unsafeWater(item, fluidOk and fluid or nil) then return false, "empty_or_unsafe_water" end
    end
    if category == "medicine" or requirementHasCategory(requirement, "medicine") then
        if not positiveRemainingUses(item) then return false, "exhausted" end
    end
    return true
end

local function requirementLabel(requirement)
    if type(requirement.label) == "string" and requirement.label ~= "" then
        return requirement.label
    end
    if requirement.type then return requirement.type end
    if requirement.category then return requirement.category end
    if type(requirement.types) == "table" and #requirement.types > 0 then
        return table.concat(requirement.types, " or ")
    end
    if type(requirement.categories) == "table" and #requirement.categories > 0 then
        return table.concat(requirement.categories, " or ")
    end
    return "item"
end

local function selectRequirements(actor, requirements, allowProtected, visitorQuality)
    local function suitable(item, requirement)
        return suitableForRequirement(item, requirement)
            and (not visitorQuality or visitorQuality(item, requirement, actor) == true)
    end
    local inventory = actorInventory(actor)
    if not inventory then return nil, "inventory_unavailable" end
    local rows = {}
    collect(inventory, rows, 0, {
        count = U().config("factionTradeInventoryScanLimit"),
    })
    local selected, used, progress, firstMissing = {}, {}, {}, nil
    for index, requirement in ipairs(requirements or {}) do
        local remaining = math.max(0, math.floor(tonumber(requirement.count) or 0))
        local required, available, chosen, matched, protectedMatches, unusable =
            remaining, 0, 0, 0, 0, 0
        local observedTypes = {}
        for _, row in ipairs(rows) do
            if not used[row.item] and matches(row, requirement) then
                matched = matched + 1
                local rowType = fullType(row.item)
                if #observedTypes < 8 then observedTypes[#observedTypes + 1] = rowType end
                local qualifies = suitable(row.item, requirement)
                if not qualifies then
                    unusable = unusable + 1
                elseif allowProtected or not protected(actor, row.item) then
                    available = available + 1
                else protectedMatches = protectedMatches + 1 end
            end
        end
        for _, row in ipairs(rows) do
            if remaining <= 0 then break end
            if not used[row.item] and matches(row, requirement)
                and suitable(row.item, requirement)
                and (allowProtected or not protected(actor, row.item)) then
                used[row.item] = true
                selected[#selected + 1] = row
                remaining = remaining - 1
                chosen = chosen + 1
            end
        end
        progress[#progress + 1] = {
            index = index, label = requirementLabel(requirement), required = required,
            available = available, selected = chosen, remaining = remaining,
            ready = remaining <= 0, matched = matched,
            protected = protectedMatches, unusable = unusable,
            observedTypes = observedTypes,
        }
        if remaining > 0 then
            firstMissing = firstMissing or ("missing_" .. requirementLabel(requirement)
                .. ":" .. tostring(remaining))
        end
    end
    if firstMissing then return nil, firstMissing, progress end
    return selected, nil, progress
end

function Trade.previewRequirements(actor, requirements, allowProtected)
    if actor == nil or type(requirements) ~= "table" or #requirements == 0 then
        return nil, "delivery_unavailable"
    end
    local selected, reason, progress = selectRequirements(actor, requirements,
        allowProtected == true)
    return progress, selected ~= nil, reason
end

-- Select concrete player-held payment candidates for a fixed visitor offer.
function Trade.visitorRequirements(player, requirements, quality)
    if player == nil or type(requirements) ~= "table" or #requirements == 0
        or type(quality) ~= "function" then return nil, "invalid_trade_selection" end
    return selectRequirements(player, requirements, false, quality)
end

local function destinationAccepts(container, owner, item)
    local ok, allowed = invoke(container, "hasRoomFor", owner, item)
    if not ok then return false, "capacity_check_unavailable" end
    if allowed ~= true then return false, "destination_full" end
    return true
end

local function destinationAcceptsAll(container, owner, rows)
    -- A one-way delivery may move items out of an already-overloaded player.
    -- Capacity is relevant only when this destination actually receives rows.
    if type(rows) ~= "table" or #rows == 0 then return true end
    local weightOk, currentWeight = invoke(container, "getCapacityWeight")
    local capacityOk, capacity = invoke(container, "getEffectiveCapacity", owner)
    if not capacityOk then capacityOk, capacity = invoke(container, "getCapacity") end
    -- Vanilla transfers into a character's inventory check this same physical
    -- limit; carrying past the Strength limit is Heavy Load, not a refusal.
    if not weightOk or not capacityOk or tonumber(currentWeight) == nil
        or tonumber(capacity) == nil then
        return false, "capacity_check_unavailable"
    end
    local incoming = 0
    for _, row in ipairs(rows or {}) do
        -- The native single-item room check uses incoming unequipped weight.
        local itemWeightOk, itemWeight = invoke(row.item, "getUnequippedWeight")
        if not itemWeightOk then itemWeightOk, itemWeight = invoke(row.item, "getActualWeight") end
        if not itemWeightOk or tonumber(itemWeight) == nil then
            return false, "capacity_check_unavailable"
        end
        incoming = incoming + math.max(0, tonumber(itemWeight))
    end
    if tonumber(currentWeight) + incoming > tonumber(capacity) + 0.001 then
        return false, "destination_full"
    end
    for _, row in ipairs(rows or {}) do
        local accepted, reason = destinationAccepts(container, owner, row.item)
        if not accepted then return false, reason end
    end
    return true
end

-- Membership in getItems() is authoritative. getContainer() is checked as a
-- second invariant because native fault paths can update only one side.
containerMembership = function(container, item)
    if container == nil or item == nil then return nil end
    local items, count = readableItems(container)
    if not items or count > 8192 then return nil end
    -- A native list can find the item without crossing into Lua for every
    -- slot on every ownership check. Confirm the identity at the returned
    -- index. Non-native lists and equal-but-distinct matches still scan.
    if type(items) == "userdata" then
        local ok, index = invoke(items, "indexOf", item)
        if ok and type(index) == "number" then
            if index == -1 then return false end
            if index >= 0 and index < count and index % 1 == 0 then
                local match, available = listGet(items, index)
                if available and match == item then return true end
            end
        end
    end
    for index = 0, count - 1 do
        local candidate, available = listGet(items, index)
        if not available then return nil end
        if candidate == item then return true end
    end
    return false
end

local function verifiedOwner(item, expected, other)
    local expectedMember = containerMembership(expected, item)
    local otherMember = containerMembership(other, item)
    local ownerOk, owner = invoke(item, "getContainer")
    return expectedMember == true and otherMember == false
        and ownerOk and owner == expected
end

local function detachedItemVerified(item, source, destination)
    if item == nil then return false end
    if containerMembership(source, item) ~= false
        or containerMembership(destination, item) ~= false then return false end
    local ownerOk, owner = invoke(item, "getContainer")
    local worldOk, worldItem = invoke(item, "getWorldItem")
    return ownerOk and owner == nil and worldOk and worldItem == nil
end

local function detachedIdentityVerified(transfer)
    return detachedItemVerified(transfer.item, transfer.source, transfer.destination)
end

local function removeIdentity(container, item)
    local present = containerMembership(container, item)
    if present == nil then return false end
    if present == false then return true end
    invoke(container, "Remove", item)
    return containerMembership(container, item) == false
end

local function addIdentity(container, item)
    local present = containerMembership(container, item)
    local ownerOk, owner = invoke(item, "getContainer")
    if present == nil or not ownerOk then return false end
    if present == true and ownerOk and owner == container then return true end
    if present == true and not removeIdentity(container, item) then return false end
    if owner ~= nil and owner ~= container then
        local ownerMember = containerMembership(owner, item)
        if ownerMember == nil then return false end
        if ownerMember == true and not removeIdentity(owner, item) then return false end
    end
    local addedOk, added = invoke(container, "AddItem", item)
    if not addedOk or added == false then return false end
    local afterOk, after = invoke(item, "getContainer")
    return containerMembership(container, item) == true
        and afterOk and after == container
end

local function householdStash(group)
    local stash = SC.HouseholdStash
    if not group or not stash or not stash.container or not stash.identity then return nil end
    local identity = stash.identity(group)
    if type(identity) ~= "string" or identity == "" then return nil end
    local container, reason = stash.container(group)
    return container, reason, identity
end

local function resolveStash(descriptor)
    local group = SC.Factions and SC.Factions.group(descriptor.id) or nil
    if not group then return nil, "household_stash_group_unavailable" end
    local container, reason, identity = householdStash(group)
    if identity ~= descriptor.stashId then return nil, "household_stash_missing", group end
    return container, reason, group
end

local function stashHolderPresent(transfer)
    return (not transfer.stashOwner or resolveStash(transfer.stashOwner) == transfer.source)
        and (not transfer.stashDestination
            or resolveStash(transfer.stashDestination) == transfer.destination)
end

local function noteStashRemoval(descriptor, player, container, item)
    if SC.Factions and SC.Factions.noteTradedContainerItem then
        pcall(SC.Factions.noteTradedContainerItem, descriptor.id, player, container, item)
    end
end

local function rollback(transfers)
    local complete, failures = true, {}
    for index = #transfers, 1, -1 do
        local transfer = transfers[index]
        if transfer.phase == "planned" then
            transfer.resolved = true
        elseif transfer.resolved ~= true and not stashHolderPresent(transfer) then
            -- After an insertion attempt, the exact world holder may still
            -- own the goods. An unavailable holder must be checked on retry.
            complete = false
            failures[#failures + 1] = "transaction_stash_unavailable"
        elseif transfer.resolved ~= true then
            local destinationMember = containerMembership(transfer.destination, transfer.item)
            local destinationCleared = destinationMember == false
            if destinationMember == true then
                destinationCleared = removeIdentity(transfer.destination, transfer.item)
            end
            if destinationMember == nil or not destinationCleared then
                complete = false
                failures[#failures + 1] = "destination_remove_unverified"
            end
            if destinationCleared then
                if not addIdentity(transfer.source, transfer.item)
                    or not verifiedOwner(transfer.item, transfer.source, transfer.destination) then
                    complete = false
                    failures[#failures + 1] = "source_restore_unverified"
                else
                    transfer.resolved = true
                end
            end
        end
    end
    return complete, #failures > 0 and table.concat(failures, ";") or nil
end

local function ownerDescriptor(actor, player)
    if actor == nil then return nil end
    if actor == player then return { kind = "player" } end
    local id = U().idOf(actor)
    if type(id) == "string" and id ~= "" then
        return { kind = "actor", id = id }
    end
    return nil
end

local function primaryPlayer(candidate)
    if candidate ~= nil then return candidate end
    if type(getSpecificPlayer) == "function" then
        local ok, value = pcall(getSpecificPlayer, 0)
        if ok and value ~= nil then return value end
    end
    if type(getPlayer) == "function" then
        local ok, value = pcall(getPlayer)
        if ok then return value end
    end
    return nil
end

local function resolveOwner(descriptor, player)
    if type(descriptor) ~= "table" then return nil end
    if descriptor.kind == "player" then return primaryPlayer(player) end
    if descriptor.kind ~= "actor" or type(descriptor.id) ~= "string" then return nil end
    return select(1, U().resolveActor(descriptor.id))
end

local function markerOf(item)
    local data = existingModData(item)
    return type(data) == "table" and data[recoveryMarker] or nil
end

local function recoveryStateOf(item, recoveryId)
    local data = existingModData(item)
    if type(data) ~= "table" or data[recoveryMarker] ~= recoveryId then return nil end
    local state = data[recoveryStateMarker]
    -- Recovery records created before the reconstruction state marker existed
    -- always refer to the original native item, never a generated partial.
    return state == nil and "original" or state
end

local function recoveryBuildOf(item)
    local data = existingModData(item)
    return type(data) == "table" and data[recoveryBuildMarker] or nil
end

local function nativeItemId(item)
    local ok, value = invoke(item, "getID")
    if not ok or value == nil then return nil end
    return tostring(value)
end

local function recoveryStateReady(item, recoveryId)
    local state = recoveryStateOf(item, recoveryId)
    return state == "original" or state == "verified"
end

local function scanRecovery(inventory, recoveryId, partialNativeId, exactNativeId)
    if inventory == nil then return nil, 0, false, nil, {}, {} end
    local rows, budget = {}, { count = 8192, complete = true }
    collect(inventory, rows, 0, budget)
    local found, count, container, matches, artifacts = nil, 0, nil, {}, {}
    for _, row in ipairs(rows) do
        local marked = markerOf(row.item) == recoveryId
        local itemId = (partialNativeId ~= nil or exactNativeId ~= nil)
            and nativeItemId(row.item) or nil
        if marked then
            found, container, count = found or row.item, container or row.container, count + 1
            matches[#matches + 1] = row.item
        end
        local artifact = recoveryBuildOf(row.item) == recoveryId
            or (partialNativeId ~= nil and itemId == tostring(partialNativeId))
        if artifact then
            artifacts[#artifacts + 1] = { item = row.item, container = row.container }
        elseif exactNativeId ~= nil and (marked ~= (itemId == tostring(exactNativeId))
            or itemId == nil) then
            -- A missing marker does not prove that the original item vanished.
            budget.complete = false
        end
    end
    return found, count, budget.complete ~= false, container, matches, artifacts
end

local function clearMarker(item, recoveryId)
    local data = existingModData(item)
    if type(data) == "table" and data[recoveryMarker] == recoveryId then
        data[recoveryMarker] = nil
        data[recoveryStateMarker] = nil
    end
    if type(data) == "table" and data[recoveryBuildMarker] == recoveryId then
        data[recoveryBuildMarker] = nil
    end
end

local function placementVerifiedIn(container, item, recoveryId)
    if not recoveryStateReady(item, recoveryId)
        or containerMembership(container, item) ~= true then return false end
    local ownerOk, owner = invoke(item, "getContainer")
    return ownerOk and owner == container
end

local function currentPlacementVerified(item, recoveryId)
    if item == nil or not recoveryStateReady(item, recoveryId) then return false end
    local ownerOk, owner = invoke(item, "getContainer")
    if ownerOk and owner ~= nil and containerMembership(owner, item) == true then
        return true, "current_container_verified", owner
    end
    local worldOk, worldItem = invoke(item, "getWorldItem")
    if ownerOk and owner == nil and worldOk and worldItem ~= nil then
        return true, "current_world_item_verified", worldItem
    end
    return false
end

local function finishRecovery(transfer, item, matches, artifacts)
    transfer.resolved = true
    clearMarker(item or transfer.item, transfer.recoveryId)
    for _, candidate in ipairs(matches or {}) do
        clearMarker(candidate, transfer.recoveryId)
    end
    for _, artifact in ipairs(artifacts or {}) do
        clearMarker(artifact.item or artifact, transfer.recoveryId)
    end
    transfer.reconstructionPartial = nil
    transfer.partialNativeId = nil
    pendingRecoveries[transfer.recoveryId] = nil
end

local function discardBuildArtifacts(transfer, artifacts)
    local rows, seen = {}, {}
    for _, artifact in ipairs(artifacts or {}) do
        local item = artifact.item or artifact
        if item ~= nil and not seen[item] then
            seen[item] = true
            rows[#rows + 1] = { item = item, container = artifact.container }
        end
    end
    local candidate = transfer.item
    if candidate ~= nil and (transfer.reconstructionPartial == true
        or recoveryBuildOf(candidate) == transfer.recoveryId)
        and not seen[candidate] then
        local ownerOk, owner = invoke(candidate, "getContainer")
        if not ownerOk then return false, "partial_reconstruction_owner_unavailable" end
        rows[#rows + 1] = { item = candidate, container = owner }
        seen[candidate] = true
    end
    if #rows == 0 and (transfer.reconstructionPartial == true
        or transfer.partialNativeId ~= nil) then
        -- A persisted partial flag says an earlier native object may still
        -- exist. Failure to locate it in these two inventories is not proof
        -- that it vanished from the world, a corpse, or a third container.
        return false, "partial_reconstruction_not_located"
    end
    for index = #rows, 1, -1 do
        local row = rows[index]
        local inventory = row.container
        if inventory ~= nil and containerMembership(inventory, row.item) == true
            and not removeIdentity(inventory, row.item) then
            return false, "partial_reconstruction_cleanup_failed"
        end
        local ownerOk, owner = invoke(row.item, "getContainer")
        if not ownerOk or owner ~= nil then
            return false, "partial_reconstruction_cleanup_unverified"
        end
        local worldOk, worldItem = invoke(row.item, "getWorldItem")
        if not worldOk or worldItem ~= nil then
            return false, "partial_reconstruction_world_ownership_unverified"
        end
    end
    for _, row in ipairs(rows) do clearMarker(row.item, transfer.recoveryId) end
    if candidate ~= nil and seen[candidate] then transfer.item = nil end
    return true, nil, #rows
end

local function rememberRecovery(transfers, group, reason, rollbackReason, player, preserveRecoveryOwner)
    local retained, captureFailure = 0, nil
    for _, transfer in ipairs(transfers) do
        if transfer.resolved ~= true then
            recoverySerial = recoverySerial + 1
            transfer.serial = recoverySerial
            transfer.recoveryId = "lf-trade:" .. tostring(U().nowMs())
                .. ":" .. tostring(recoverySerial)
            transfer.factionId = group and group.id or nil
            transfer.reason = tostring(reason or "transaction_failed")
            transfer.rollbackReason = tostring(rollbackReason or "ownership_unverified")
            transfer.recordedAt = U().nowMs()
            transfer.attempts = 0
            transfer.nextAttemptAt = transfer.recordedAt
            transfer.phase = "recovery_pending"
            transfer.folkChoice = transfer.folkSnapshot ~= nil and true or nil
            transfer.reconstructionPartial, transfer.partialNativeId = nil, nil
            transfer.detachedProof = detachedIdentityVerified(transfer)
            transfer.sourceOwner = transfer.stashOwner or ownerDescriptor(transfer.sourceActor, player)
            transfer.destinationOwner = transfer.stashDestination
                or ownerDescriptor(transfer.destinationActor, player)
            local data = U().modData(transfer.item)
            if type(data) ~= "table" or transfer.sourceOwner == nil
                or transfer.destinationOwner == nil then
                captureFailure = captureFailure or "trade recovery identity is unavailable"
            elseif pendingRecoveryCount() >= recoveryEntryLimit() then
                captureFailure = captureFailure or "trade recovery capacity is exhausted"
            else
                data[recoveryMarker] = transfer.recoveryId
                data[recoveryStateMarker] = "original"
                data[recoveryBuildMarker] = nil
                pendingRecoveries[transfer.recoveryId] = transfer
                retained = retained + 1
                local capture = SC.Persistence
                    and type(SC.Persistence.captureDetachedItem) == "function"
                    and SC.Persistence.captureDetachedItem or nil
                local snapshot, snapshotReason
                if transfer.folkSnapshot or (transfer.stashSnapshot
                    and (transfer.stashOwner or transfer.stashDestination)) then
                    snapshot = transfer.folkSnapshot or transfer.stashSnapshot
                    local item = snapshot.roots[1]
                    item.modData = item.modData or {}
                    item.modData[recoveryMarker] = transfer.recoveryId
                    item.modData[recoveryStateMarker] = "original"
                elseif capture then
                    local exact = preserveRecoveryOwner ~= nil and transfer.sourceActor == preserveRecoveryOwner
                    snapshot, snapshotReason = capture(transfer.item, exact and { preserveNativeIds = true } or nil)
                else
                    snapshotReason = "detached item persistence is unavailable"
                end
                if snapshot == nil then
                    captureFailure = captureFailure or snapshotReason
                else
                    transfer.itemState = snapshot
                end
            end
        end
    end
    if SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
        SC.Diagnostics.report("trade-transaction", group and group.id or nil,
            "item ownership retained for recovery",
            tostring(reason) .. "; " .. tostring(rollbackReason)
                .. (captureFailure and "; " .. tostring(captureFailure) or ""))
    end
    return retained > 0 and captureFailure == nil, captureFailure
end

local function worldTransfer(transfer)
    return transfer.sourceOwner.kind == "stash" or transfer.destinationOwner.kind == "stash"
end

local function recoveryTraderId(transfer)
    local source, destination = transfer.sourceOwner, transfer.destinationOwner
    local actor = source.kind == "actor" and destination.kind == "player" and source
        or source.kind == "player" and destination.kind == "actor" and destination
    if not actor or transfer.factionId ~= "trader:" .. actor.id then return nil end
    local snapshot = transfer.itemState
    if not snapshot or (actor == source and (snapshot.preserveNativeIds ~= true
        or not snapshot.roots or not snapshot.roots[1] or snapshot.roots[1].nativeId == nil)) then return nil end
    return actor.id
end

local function retainedTrader(transfer)
    local id = recoveryTraderId(transfer)
    local visits = SC.TraderVisits
    return id and visits and type(visits.retainsTradeOwner) == "function"
        and visits.retainsTradeOwner(id) == true or false
end

local function waitingForOwner(reason)
    return reason == "owner_unavailable" or reason == "source_inventory_unavailable"
        or reason == "destination_inventory_unavailable"
end

-- A shelf can disappear after removal from the payer but before insertion.
-- While the native item is available, a later move invalidates the proof
-- for both the next recovery attempt and a cold load.
local function detachedForRecovery(transfer)
    if transfer.detachedProof ~= true then return false end
    if transfer.exchangeKind ~= "household" or transfer.destinationOwner.kind ~= "stash" then return true end
    if transfer.reconstructionPartial or transfer.partialNativeId then return false end
    return not transfer.item or markerOf(transfer.item) == transfer.recoveryId and detachedIdentityVerified(transfer)
end

local function recoverTransfer(transfer, player)
    local traderId = recoveryTraderId(transfer)
    local function currentOwner(descriptor, previousActor)
        local actor = resolveOwner(descriptor, player)
        -- An archived trader's earlier native actor is no longer an owner.
        if traderId and descriptor.kind == "actor" and descriptor.id == traderId then return actor end
        return actor or previousActor
    end
    local sourceActor = currentOwner(transfer.sourceOwner, transfer.sourceActor)
    local sourceInventory, destinationInventory, exactNativeId, returningToResident
    local stashSource = transfer.sourceOwner.kind == "stash"
    local stashDestination = transfer.destinationOwner.kind == "stash"
    local snapshot = transfer.itemState
    if snapshot and snapshot.preserveNativeIds == true then
        exactNativeId = snapshot.roots[1].nativeId
    end
    if stashSource then
        local reason, group
        sourceInventory, reason, group = resolveStash(transfer.sourceOwner)
        if not sourceInventory then
            if reason ~= "household_stash_missing" then return false, reason end
            sourceActor = actorForGroup(group)
            sourceInventory = actorInventory(sourceActor)
            if sourceInventory == nil then return false, "household_stash_missing" end
            returningToResident = true
        end
    else
        if sourceActor == nil then return false, "owner_unavailable" end
        sourceInventory = actorInventory(sourceActor)
    end
    if sourceInventory == nil then return false, "source_inventory_unavailable" end
    if stashDestination then
        local reason
        destinationInventory, reason = resolveStash(transfer.destinationOwner)
        if not destinationInventory then
            if reason ~= "household_stash_missing" or transfer.exchangeKind ~= "household"
                or not detachedForRecovery(transfer) then return false, reason end
            -- Only the payer remains to scan and compensate. No shelf
            -- withdrawal occurred, so do not send a stash removal notice.
            destinationInventory, stashDestination = sourceInventory, false
        end
    else
        local destinationActor = currentOwner(transfer.destinationOwner, transfer.destinationActor)
        if destinationActor == nil then return false, "owner_unavailable" end
        destinationInventory = actorInventory(destinationActor)
    end
    if destinationInventory == nil then return false, "destination_inventory_unavailable" end
    local function scan(inventory, partialNativeId)
        return scanRecovery(inventory, transfer.recoveryId, partialNativeId, exactNativeId)
    end
    local sourceItem, sourceCount, sourceComplete, sourceContainer, sourceMatches,
        sourceArtifacts = scan(sourceInventory, transfer.partialNativeId)
    local destinationItem, destinationCount, destinationComplete, destinationContainer,
        destinationMatches, destinationArtifacts
    if destinationInventory == sourceInventory then
        destinationItem, destinationCount, destinationComplete, destinationContainer,
            destinationMatches, destinationArtifacts = nil, 0, sourceComplete, nil, {}, {}
    else
        destinationItem, destinationCount, destinationComplete, destinationContainer,
            destinationMatches, destinationArtifacts = scan(destinationInventory,
                transfer.partialNativeId)
    end
    if not sourceComplete or not destinationComplete then return false, "inventory_scan_pending" end
    if sourceCount + destinationCount > 1 then return false, "duplicate_recovery_identity" end
    if sourceCount + destinationCount == 1 then
        local item = sourceItem or destinationItem
        local container = sourceCount == 1 and sourceContainer or destinationContainer
        if recoveryStateReady(item, transfer.recoveryId)
            and placementVerifiedIn(container, item, transfer.recoveryId) then
            if exactNativeId and nativeItemId(item) ~= tostring(exactNativeId) then
                return false, "recovered_native_identity_mismatch"
            end
            if sourceCount ~= 1 then
                -- A safe item at the transaction recipient is still an
                -- uncompensated half trade. Move the same identity back to the
                -- original source before closing its recovery record.
                if not addIdentity(sourceInventory, item)
                    or not placementVerifiedIn(sourceInventory, item, transfer.recoveryId)
                    or containerMembership(container, item) ~= false then
                    if exactNativeId or transfer.folkChoice then
                        transfer.item = item
                        transfer.detachedProof = detachedItemVerified(item, container, sourceInventory)
                    end
                    return false, "source_compensation_unverified"
                end
                if exactNativeId and type(U().refreshContainerVisuals) == "function" then
                    pcall(U().refreshContainerVisuals, container, sourceInventory)
                end
                container, sourceMatches, sourceArtifacts = sourceInventory,
                    destinationMatches, destinationArtifacts
            end
            if stashDestination then
                noteStashRemoval(transfer.destinationOwner, sourceActor, destinationInventory, item)
            end
            finishRecovery(transfer, item,
                sourceCount == 1 and sourceMatches or destinationMatches,
                sourceCount == 1 and sourceArtifacts or destinationArtifacts)
            return true, sourceCount == 1 and "source_owner_verified"
                or "source_owner_compensated"
        end
        if recoveryStateOf(item, transfer.recoveryId) ~= "building" then
            return false, "reconstruction_state_unverified"
        end
    end

    local artifacts = {}
    for _, artifact in ipairs(sourceArtifacts or {}) do artifacts[#artifacts + 1] = artifact end
    for _, artifact in ipairs(destinationArtifacts or {}) do artifacts[#artifacts + 1] = artifact end
    if #artifacts > 0 or transfer.reconstructionPartial == true
        or recoveryBuildOf(transfer.item) == transfer.recoveryId then
        local expectedPartialNativeId = transfer.partialNativeId
        local discarded, discardReason, discardedCount =
            discardBuildArtifacts(transfer, artifacts)
        if not discarded then return false, discardReason end
        sourceItem, sourceCount, sourceComplete = scan(sourceInventory, expectedPartialNativeId)
        if destinationInventory == sourceInventory then
            destinationItem, destinationCount, destinationComplete = nil, 0, sourceComplete
        else
            destinationItem, destinationCount, destinationComplete =
                scan(destinationInventory, expectedPartialNativeId)
        end
        if not sourceComplete or not destinationComplete
            or sourceCount + destinationCount ~= 0 then
            return false, "partial_reconstruction_cleanup_unverified"
        end
        if (discardedCount or 0) < 1 then
            return false, "partial_reconstruction_cleanup_unproven"
        end
        transfer.reconstructionPartial, transfer.partialNativeId = nil, nil
        transfer.detachedProof = true
    end

    local candidate = transfer.item
    if candidate ~= nil and markerOf(candidate) ~= transfer.recoveryId then candidate = nil end
    if exactNativeId and candidate ~= nil and nativeItemId(candidate) ~= tostring(exactNativeId) then
        return false, worldTransfer(transfer) and "household_stash_item_changed"
            or "recovered_native_identity_mismatch"
    end
    if candidate ~= nil then
        local placed, placementReason = currentPlacementVerified(
            candidate, transfer.recoveryId)
        if placementReason == "current_world_item_verified" then
            return false, "world_item_compensation_pending"
        end
        if not placed and transfer.detachedProof ~= true then
            return false, "current_item_placement_unverified"
        end
        if returningToResident and placed then
            -- A moved piece of furniture can still hold the original item.
            -- Leave it wherever it was moved rather than taking it twice.
            return false, "household_stash_item_placed_elsewhere"
        end
        if not addIdentity(sourceInventory, candidate) then
            if exactNativeId or transfer.folkChoice then
                transfer.detachedProof = detachedItemVerified(candidate, sourceInventory, destinationInventory)
            end
            return false, "source_restore_unverified"
        end
    else
        if transfer.detachedProof ~= true then return false, "detached_absence_unproven" end
        local persistence = SC.Persistence
        local restore = persistence and (stashSource and not returningToResident
            and persistence.restoreDetachedItemIn or persistence.restoreDetachedItem) or nil
        if restore == nil then return false, "detached_item_restore_unavailable" end
        local owner = stashSource and not returningToResident and sourceInventory or sourceActor
        local restored, restoreReason, partial, partialNativeId, cleanupVerified = restore(
            owner, transfer.itemState, transfer.recoveryId)
        if restored == nil then
            if partial ~= nil then
                transfer.item = partial
                transfer.reconstructionPartial = true
                transfer.partialNativeId = partialNativeId or nativeItemId(partial)
                transfer.detachedProof = false
            elseif cleanupVerified == true then
                transfer.detachedProof = true
            end
            return false, restoreReason
        end
        candidate, transfer.item = restored, restored
    end

    sourceItem, sourceCount, sourceComplete, sourceContainer, sourceMatches,
        sourceArtifacts = scan(sourceInventory, transfer.partialNativeId)
    if destinationInventory == sourceInventory then
        destinationItem, destinationCount, destinationComplete = nil, 0, sourceComplete
    else
        destinationItem, destinationCount, destinationComplete =
            scan(destinationInventory, transfer.partialNativeId)
    end
    if sourceComplete and destinationComplete and sourceCount == 1
        and destinationCount == 0 and recoveryStateReady(sourceItem, transfer.recoveryId)
        and placementVerifiedIn(sourceContainer, sourceItem, transfer.recoveryId) then
        if stashDestination then
            noteStashRemoval(transfer.destinationOwner, sourceActor,
                destinationInventory, sourceItem or candidate)
        end
        finishRecovery(transfer, sourceItem or candidate, sourceMatches, sourceArtifacts)
        if exactNativeId and type(U().refreshContainerVisuals) == "function" then
            pcall(U().refreshContainerVisuals, sourceInventory, destinationInventory)
        end
        return true
    end
    return false, "source_restore_unverified"
end

local function reportRecoveryTerminal(transfer, reason, settled)
    if SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
        SC.Diagnostics.report("trade-recovery", transfer.factionId,
            settled and "bounded recovery settled at current owner"
                or "bounded recovery quarantined without creating a copy",
            tostring(reason) .. "; attempts=" .. tostring(transfer.attempts or 0)
                .. "; recovery=" .. tostring(transfer.recoveryId))
    end
end

local function quarantineRecovery(transfer, reason)
    transfer.phase = "recovery_quarantined"
    transfer.quarantineReason = tostring(reason or "recovery_limit_reached")
    transfer.quarantinedAt = U().nowMs()
    transfer.nextAttemptAt = nil
    reportRecoveryTerminal(transfer, transfer.quarantineReason, false)
    return false
end

local function pruneQuarantined(current, restoring)
    current = tonumber(current) or U().nowMs()
    local retention = clampInteger(U().config("tradeRecoveryQuarantineRetentionMs"), 10000, 86400000)
    local maximum = clampInteger(U().config("tradeRecoveryMaxQuarantinedEntries"), 1, 1024)
    local rows = {}
    for id, transfer in pairs(pendingRecoveries) do
        if transfer.phase == "recovery_quarantined" and not worldTransfer(transfer)
            and not transfer.folkChoice
            and not (restoring and recoveryTraderId(transfer)) and not retainedTrader(transfer) then
            rows[#rows + 1] = { id = id, transfer = transfer,
                at = tonumber(transfer.quarantinedAt) or current }
        end
    end
    table.sort(rows, function(left, right)
        if left.at == right.at then return tostring(left.id) < tostring(right.id) end
        return left.at < right.at
    end)
    local excess = math.max(0, #rows - maximum)
    for index, row in ipairs(rows) do
        if index <= excess or current - row.at >= retention then
            clearMarker(row.transfer.item, row.transfer.recoveryId)
            pendingRecoveries[row.id] = nil
            if SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
                SC.Diagnostics.report("trade-recovery", row.transfer.factionId,
                    "expired terminal quarantine record",
                    "recovery=" .. tostring(row.transfer.recoveryId))
            end
        end
    end
end

function Trade.recoverPending(player, maximum, force)
    pruneQuarantined()
    local records = {}
    for _, record in pairs(pendingRecoveries) do
        if record.phase == "recovery_quarantined" and waitingForOwner(record.quarantineReason)
            and retainedTrader(record) then
            record.phase, record.attempts, record.nextAttemptAt = "recovery_pending", 0, 0
            record.quarantineReason, record.quarantinedAt = nil, nil
        end
        if record.phase == "recovery_pending"
            or (force == true and record.phase == "recovery_quarantined") then
            records[#records + 1] = record
        end
    end
    table.sort(records, function(left, right)
        return (tonumber(left.serial) or 0) < (tonumber(right.serial) or 0)
    end)
    if #records == 0 then return true end
    local start = 1
    for index, record in ipairs(records) do
        if (tonumber(record.serial) or 0) > recoveryCursorSerial then
            start = index
            break
        end
        if index == #records then start = 1 end
    end
    local processed, visited, now = 0, 0, U().nowMs()
    local limit = math.max(0, math.floor(tonumber(maximum) or #records))
    local maximumAttempts = clampInteger(U().config("tradeRecoveryMaxAttempts"), 1, 64)
    local maximumAge = clampInteger(U().config("tradeRecoveryMaxAgeMs"), 1000, 3600000)
    local retryBase = clampInteger(U().config("tradeRecoveryRetryBaseMs"), 50, 60000)
    local retryMaximum = clampInteger(U().config("tradeRecoveryRetryMaximumMs"), retryBase, 300000)
    while visited < #records and processed < limit do
        local index = ((start + visited - 1) % #records) + 1
        local record = records[index]
        visited = visited + 1
        recoveryCursorSerial = math.max(0, math.floor(tonumber(record.serial) or 0))
        local age = math.max(0, now - (tonumber(record.recordedAt) or now))
        local stash, trader = worldTransfer(record), retainedTrader(record)
        local durable = stash or trader or record.folkChoice
        if force == true or (not durable and age >= maximumAge)
            or now >= (tonumber(record.nextAttemptAt) or 0) then
            processed = processed + 1
            record.attempts = math.max(0, math.floor(tonumber(record.attempts) or 0)) + 1
            record.lastAttemptAt = now
            local restored, reason = recoverTransfer(record, player)
            if not restored then
                record.rollbackReason = tostring(reason or record.rollbackReason)
                local unavailable = waitingForOwner(reason)
                local stashWaiting = stash and (unavailable or reason == "household_stash_unloaded"
                    or reason == "household_stash_missing" or reason == "household_stash_group_unavailable"
                    or reason == "household_stash_unavailable")
                if stashWaiting or (unavailable and (trader or record.folkChoice
                    or (force ~= true and age < maximumAge))) then
                    -- Dormant companions commonly spawn after persistence is
                    -- restored. Missing runtime owners are not failed item
                    -- reconstruction attempts while the restored bounded
                    -- availability window is open or an archived trader
                    -- still owns the outstanding exchange.
                    record.attempts = math.max(0, record.attempts - 1)
                    record.nextAttemptAt = now + retryMaximum
                elseif not record.folkChoice
                    and (record.attempts >= maximumAttempts or (not durable and age >= maximumAge)) then
                    quarantineRecovery(record, reason or "recovery_limit_reached")
                else
                    local delay = math.min(retryMaximum,
                        retryBase * (2 ^ math.min(10, record.attempts - 1)))
                    record.nextAttemptAt = now + delay
                end
            end
        end
    end
    local pending = false
    for _, record in pairs(pendingRecoveries) do
        if record.phase == "recovery_pending" then pending = true break end
    end
    return not pending, pending and "trade_recovery_pending" or nil
end

function Trade.pendingRecoveryCount()
    return pendingRecoveryCount()
end

local function pendingChoiceReturns(kind)
    local rows = {}
    for _, transfer in pairs(pendingRecoveries) do
        if transfer.folkChoice and transfer.exchangeKind == kind and transfer.sourceOwner.kind ~= "retired"
            and transfer.destinationOwner.kind ~= "retired" then
            local roots = transfer.itemState and transfer.itemState.roots
            rows[#rows + 1] = {
                factionId = transfer.factionId,
                itemType = roots and roots[1] and roots[1].type,
                attempts = transfer.attempts or 0,
                serial = transfer.serial,
            }
        end
    end
    table.sort(rows, function(left, right) return left.serial < right.serial end)
    return rows
end

function Trade.pendingFolkReturns()
    return pendingChoiceReturns(nil)
end

function Trade.pendingCompanionReturns()
    return pendingChoiceReturns("companion")
end

function Trade.hasPendingFaction(factionId)
    if type(factionId) ~= "string" or factionId == "" then return false end
    for _, transfer in pairs(pendingRecoveries) do
        if transfer.factionId == factionId
            and (transfer.phase == "recovery_pending" or retainedTrader(transfer)
                or (transfer.folkChoice and transfer.sourceOwner.kind ~= "retired"
                    and transfer.destinationOwner.kind ~= "retired")) then
            return true
        end
    end
    return false
end

function Trade.hasPendingActor(actor)
    local id = type(actor) == "string" and actor or U().idOf(actor)
    for _, transfer in pairs(pendingRecoveries) do
        if id and id == recoveryTraderId(transfer) and retainedTrader(transfer) then return true end
        if transfer.phase == "recovery_pending" then
            for _, descriptor in ipairs({ transfer.sourceOwner, transfer.destinationOwner }) do
                if type(descriptor) == "table"
                    and ((descriptor.kind == "player" and actor == primaryPlayer())
                        or (descriptor.kind == "actor" and descriptor.id == id)) then return true end
            end
        end
    end
    return false
end

function Trade.prepareActorLifecycle(actor, player)
    if not Trade.hasPendingActor(actor) then return true end
    Trade.recoverPending(player, 32, true)
    if Trade.hasPendingActor(actor) then return false, "trade_recovery_pending" end
    return true
end

local function descriptorReferencesActor(descriptor, actorId)
    return type(descriptor) == "table" and descriptor.kind == "actor"
        and descriptor.id == actorId
end

function Trade.prepareActorDeath(actor, player)
    local actorId = U().idOf(actor)
    if type(actorId) ~= "string" or actorId == "" then
        return false, "dead trade owner identity is unavailable"
    end
    local records = {}
    for _, transfer in pairs(pendingRecoveries) do
        if descriptorReferencesActor(transfer.sourceOwner, actorId)
            or descriptorReferencesActor(transfer.destinationOwner, actorId) then
            records[#records + 1] = transfer
        end
    end
    table.sort(records, function(left, right)
        return (tonumber(left.serial) or 0) < (tonumber(right.serial) or 0)
    end)
    for _, transfer in ipairs(records) do
        local recovered, reason = recoverTransfer(transfer, player)
        if not recovered and pendingRecoveries[transfer.recoveryId] ~= nil then
            local retired = { kind = "retired", id = actorId }
            if descriptorReferencesActor(transfer.sourceOwner, actorId) then
                transfer.sourceOwner, transfer.sourceActor = retired, nil
            end
            if descriptorReferencesActor(transfer.destinationOwner, actorId) then
                transfer.destinationOwner, transfer.destinationActor = retired, nil
            end
            quarantineRecovery(transfer, "owner_retired:" .. tostring(reason))
        end
    end
    return true
end

local function journalRows(rows, sourceActor, destination, destinationActor, journal)
    for _, row in ipairs(rows or {}) do
        journal[#journal + 1] = {
            item = row.item,
            source = row.container,
            destination = destination,
            sourceActor = sourceActor,
            destinationActor = destinationActor,
            phase = "planned",
        }
    end
end

local function captureStashItem(item)
    local persistence = SC.Persistence
    if not persistence or type(persistence.captureDetachedItem) ~= "function" then return nil end
    local snapshot = persistence.captureDetachedItem(item, { preserveNativeIds = true })
    if snapshot and type(U().modData(item)) == "table" then return snapshot end
    return nil
end

local function prepareStashJournal(journal, group, stash, stashId, paymentCount)
    local descriptor
    for index = paymentCount + 1, #journal do
        local transfer = journal[index]
        if transfer.source == stash then
            descriptor = descriptor or { kind = "stash", id = group.id, stashId = stashId }
            transfer.stashSnapshot = captureStashItem(transfer.item)
            if not transfer.stashSnapshot then return false, "household_stash_item_unavailable" end
            transfer.stashOwner = descriptor
        end
    end
    if descriptor then
        -- The payment can still go to the actor if one item cannot supply
        -- the stricter snapshot required for a world destination.
        for index = 1, paymentCount do
            local transfer = journal[index]
            transfer.stashSnapshot = captureStashItem(transfer.item)
        end
    end
    return true, nil, descriptor
end

local function routePaymentToStash(journal, paymentRows, stash, descriptor, trader)
    if resolveStash(descriptor) ~= stash then return false, "household_stash_changed" end
    local allowed, reason = destinationAcceptsAll(stash, trader, paymentRows)
    if not allowed then
        return false, reason == "destination_full" and "household_stash_full"
            or "household_stash_unavailable"
    end
    for index = 1, #paymentRows do
        local transfer = journal[index]
        if not transfer.stashSnapshot or not detachedIdentityVerified(transfer)
            or containerMembership(stash, transfer.item) ~= false then
            return false, "household_stash_item_unavailable"
        end
    end
    for index = 1, #paymentRows do
        local transfer = journal[index]
        transfer.destination, transfer.stashDestination = stash, descriptor
    end
    return true
end

local function noteStashChanges(journal, player, completed)
    local refreshed = {}
    for _, transfer in ipairs(journal) do
        if transfer.phase ~= "planned" and (transfer.stashOwner or transfer.stashDestination) then
            local container = transfer.stashOwner and transfer.source or transfer.destination
            if transfer.stashOwner and verifiedOwner(transfer.item, transfer.destination, transfer.source) then
                noteStashRemoval(transfer.stashOwner, player, container, transfer.item)
            elseif transfer.stashDestination then
                if completed and SC.Factions and SC.Factions.noteTradedContainerDeposit
                    and verifiedOwner(transfer.item, transfer.destination, transfer.source) then
                    pcall(SC.Factions.noteTradedContainerDeposit, transfer.stashDestination.id,
                        player, container, transfer.item)
                elseif not completed and verifiedOwner(transfer.item, transfer.source, transfer.destination) then
                    noteStashRemoval(transfer.stashDestination, player, container, transfer.item)
                end
            end
            if not refreshed[container] and type(U().refreshContainerVisuals) == "function" then
                refreshed[container] = true
                pcall(U().refreshContainerVisuals, transfer.source, transfer.destination)
            end
        end
    end
end

local function detachJournal(journal)
    for _, transfer in ipairs(journal) do
        if not stashHolderPresent(transfer) then return false, "household_stash_changed" end
        if transfer.stashOwner and transfer.exchangeKind == "household"
            and not U().canRemoveFromContainer(transfer.source, transfer.sourceActor, transfer.item) then
            return false, "household_stash_unavailable"
        end
        transfer.phase = "detach_attempted"
        local removedOk, removed = invoke(transfer.source, "Remove", transfer.item)
        local member = containerMembership(transfer.source, transfer.item)
        local ownerOk, owner = invoke(transfer.item, "getContainer")
        if not removedOk or removed == false or member ~= false
            or not ownerOk or owner == transfer.source
            or ((transfer.stashOwner or transfer.stashDestination) and not detachedIdentityVerified(transfer)) then
            return false, "source_remove_failed"
        end
        transfer.phase = "detached"
    end
    return true
end

local function attachJournal(journal)
    for _, transfer in ipairs(journal) do
        if not stashHolderPresent(transfer) then return false, "household_stash_changed" end
        local accepted, reason = destinationAccepts(
            transfer.destination, transfer.destinationActor, transfer.item)
        if not accepted then return false, reason end
        transfer.phase = "attach_attempted"
        local addedOk, added = invoke(transfer.destination, "AddItem", transfer.item)
        if not addedOk or added == false
            or not verifiedOwner(transfer.item, transfer.destination, transfer.source) then
            return false, "destination_add_failed"
        end
        if not stashHolderPresent(transfer) then return false, "household_stash_changed" end
        transfer.phase = "attached"
    end
    return true
end

local function snapshotGroup(group)
    if not SC.StableValue or type(SC.StableValue.copyStrict) ~= "function" then
        return nil, "stable group snapshot unavailable"
    end
    return SC.StableValue.copyStrict(group, {
        maxDepth = 20, maxEntries = 200000, path = "$.trade.finalize.group",
    })
end

local function restoreGroup(group, snapshot)
    if type(group) ~= "table" or type(snapshot) ~= "table" then return false end
    local ok = pcall(function()
        for key in pairs(group) do group[key] = nil end
        for key, value in pairs(snapshot) do group[key] = value end
    end)
    return ok
end

local function proximityOkay(group, player, trader, allowHostile, maximumDistance)
    if player == nil or trader == nil then return false, "trade_actor_unavailable" end
    maximumDistance = tonumber(maximumDistance)
        or (U().config("factionTradeDistance"))
    if U().distance(player, trader) > maximumDistance then
        return false, "too_far_to_trade"
    end
    if U().canSee and U().canSee(player, trader) ~= true then return false, "line_of_sight_lost" end
    if allowHostile ~= true and (group.standing == "Hostile" or group.lifecycle == "hostile") then
        return false, "faction_hostile"
    end
    if SC.Senses and type(SC.Senses.snapshot) == "function" then
        -- Reuse the actor's real runtime. A fresh table restarted the global
        -- zombie cursor at every click and could authorize trade after seeing
        -- only the first bounded chunk.
        local ok, snapshot = pcall(SC.Senses.snapshot, trader, player,
            perceptionRuntime(trader))
        if not ok then return false, "danger_check_unavailable" end
        local safe, reason = safePerceptionComplete(snapshot)
        if not safe then return false, reason or "danger_check_unavailable" end
    end
    return true
end

-- Count already captured plain data like StableValue, including each table.
-- Stop at the save limit without allocating a second copy of the item tree.
local function recoveryRoom(value, room, depth)
    if room < 1 or depth < 0 or type(value) ~= "table" then return nil end
    room = room - 1
    for _, child in pairs(value) do
        if type(child) == "table" then
            room = recoveryRoom(child, room, depth - 1)
            if not room then return nil end
        elseif room == 0 then
            return nil
        else
            room = room - 1
        end
    end
    return room
end

local function journalRoom(count)
    local section = Trade.saveSection
    -- Five values for the envelope. Each export row can grow to a table,
    -- fifteen scalar fields and two owner descriptors of up to four values.
    local room = section.entries - 5 - 24 * (pendingRecoveryCount() + count)
    local depth = section.depth - 3 -- entries[index].itemState
    for _, entry in pairs(pendingRecoveries) do
        room = recoveryRoom(entry.itemState, room, depth)
        if not room then return nil end
    end
    return room, depth
end

local function transaction(group, player, playerRows, factionRows, options)
    options = type(options) == "table" and options or {}
    Trade.recoverPending(player, U().config("tradeRecoveryPerPulse"))
    if Trade.hasPendingFaction(group.id) then return false, "trade_recovery_pending" end
    local possibleRecoveries = #(playerRows or {}) + #(factionRows or {})
    if pendingRecoveryCount() + possibleRecoveries > recoveryEntryLimit() then
        return false, "trade_recovery_capacity_exhausted"
    end
    -- An author's choice names a particular resident, never the group's
    -- representative. Validate that exact live membership again below.
    local trader, unavailable = options.resident
    if not trader then trader, unavailable = actorForGroup(group, options.allowStash) end
    if not trader and unavailable then return false, unavailable end
    local ready, reason = proximityOkay(group, player, trader, options.allowHostile == true,
        options.maximumDistance)
    if not ready then return false, reason end
    local playerInventory, factionInventory = actorInventory(player), actorInventory(trader)
    if not playerInventory or not factionInventory then return false, "inventory_unavailable" end
    local valid, validationReason = validateRows(playerRows, player, playerInventory,
        options.allowProtectedPlayer == true)
    if not valid then return false, validationReason end
    local stash, _, stashId
    local deposit = options.deposit
    if options.allowStash or deposit then stash, _, stashId = householdStash(group) end
    if deposit and deposit ~= stash then return false, "household_stash_changed" end
    valid, validationReason = validateRows(factionRows, trader, factionInventory,
        options.allowProtectedFaction == true, stash, stashId, options.authoredNotes)
    if not valid then return false, validationReason end
    if type(options.validate) == "function" then
        local called, accepted, currentReason = pcall(options.validate,
            playerRows, factionRows, trader)
        if not called then return false, "transaction_validation_exception:" .. tostring(accepted) end
        if accepted ~= true then return false, currentReason or "trade_selection_changed" end
    end
    local groupSnapshot
    if type(options.finalize) == "function" then
        groupSnapshot, reason = snapshotGroup(group)
        if groupSnapshot == nil then
            return false, "transaction_finalize_snapshot_failed:" .. tostring(reason)
        end
    end
    local journal = {}
    journalRows(playerRows, player, deposit or factionInventory, trader, journal)
    journalRows(factionRows, trader, playerInventory, player, journal)
    if options.folkChoice then
        -- Snapshot before native mutation so a verified detached item can be
        -- recovered even when its source cannot accept it during rollback.
        local persistence = SC.Persistence
        local refusal = options.snapshotRefusal or "folk_choice_recovery_unavailable"
        local shelf = deposit and { kind = "stash", id = group.id, stashId = stashId }
        local room, depth = journalRoom(#journal)
        if not room then return false, "trade_recovery_capacity_exhausted" end
        local limit = U().config("persistenceMaxItemModDataEntries")
        for _, transfer in ipairs(journal) do
            if type(U().modData(transfer.item)) ~= "table" or not persistence
                or type(persistence.captureDetachedItem) ~= "function" then
                return false, refusal
            end
            -- A world shelf needs native identity as well as the durable
            -- snapshot. Bind both ends before even the first removal.
            if shelf and transfer.source == deposit then transfer.stashOwner = shelf end
            if shelf and transfer.destination == deposit then transfer.stashDestination = shelf end
            local world = transfer.stashOwner or transfer.stashDestination
            local called, snapshot = pcall(persistence.captureDetachedItem, transfer.item,
                world and { preserveNativeIds = true } or nil)
            if not called or not snapshot or not snapshot.roots or not snapshot.roots[1] then
                return false, refusal
            end
            local root = snapshot.roots[1]
            -- Save two markers on the root. Reconstruction also holds one
            -- temporary build marker on the root and each part until verified.
            if root.modData and not recoveryRoom(root.modData, limit - 3, 5) then return false, refusal end
            for _, part in ipairs(root.weaponParts or {}) do
                if part.modData and not recoveryRoom(part.modData, limit - 1, 5) then return false, refusal end
            end
            room = recoveryRoom(snapshot, room - (root.modData and 2 or 3), depth)
            if not room then return false, "trade_recovery_capacity_exhausted" end
            transfer.folkSnapshot = snapshot
            transfer.exchangeKind = options.exchangeKind
        end
    end
    local stashTrade
    if stash and not deposit then
        local prepared, stashReason
        prepared, stashReason, stashTrade = prepareStashJournal(
            journal, group, stash, stashId, #(playerRows or {}))
        if not prepared then return false, stashReason end
    end
    authorizationSerial = authorizationSerial + 1
    authorized = { serial = authorizationSerial, factionId = group.id }
    local finalizeStarted = false
    -- A caller that keeps its own receipt learns whether anything moved and
    -- which recovery records hold the items when rollback cannot verify.
    local report = type(options.report) == "table" and options.report or nil
    if report then report.started = true end
    local function execute()
        local ok, transferReason = detachJournal(journal)
        if not ok then return false, transferReason end
        local accepted, capacityReason = destinationAcceptsAll(
            deposit or factionInventory, trader, playerRows)
        local paidToStash = false
        if not accepted then
            if not stashTrade or capacityReason ~= "destination_full" then
                return false, capacityReason == "capacity_check_unavailable"
                    and "faction_capacity_check_unavailable" or "faction_inventory_full"
            end
            local routed, routingReason = routePaymentToStash(journal, playerRows, stash, stashTrade, trader)
            if not routed then return false, routingReason end
            paidToStash = true
        end
        accepted, capacityReason = destinationAcceptsAll(
            playerInventory, player, factionRows)
        if not accepted then
            return false, capacityReason == "capacity_check_unavailable"
                and "player_capacity_check_unavailable" or "player_inventory_full"
        end
        ok, transferReason = attachJournal(journal)
        if not ok then return false, transferReason end
        if deposit and householdStash(group) ~= deposit then return false, "household_stash_changed" end
        if paidToStash then transferReason = "trade_paid_to_stash" end
        if type(options.finalize) == "function" then
            finalizeStarted = true
            local finalized, finalReason = options.finalize()
            if finalized ~= true then
                return false, finalReason or "transaction_finalize_failed"
            end
            transferReason = finalReason or transferReason
        end
        return true, transferReason or "transaction_complete"
    end

    local called, ok, transferReason = pcall(execute)
    authorized = false
    if not called then
        ok, transferReason = false, "transaction_exception:" .. tostring(ok)
    end
    if ok == true then
        if stash then noteStashChanges(journal, player, true) end
        return true, transferReason or "transaction_complete"
    end

    local finalizeRestored = true
    if finalizeStarted then
        finalizeRestored = restoreGroup(group, groupSnapshot)
        if type(options.compensate) == "function" then
            local compensated, result = pcall(options.compensate)
            finalizeRestored = finalizeRestored and compensated and result ~= false
        end
    end
    local restored, rollbackReason = rollback(journal)
    if stash then noteStashChanges(journal, player) end
    if not restored then
        local retained, retainReason = rememberRecovery(
            journal, group, transferReason, rollbackReason, player, options.preserveRecoveryOwner)
        if not retained then
            if report then report.uncertain = true end
            return false, "transaction_recovery_capture_failed:" .. tostring(retainReason)
        end
        if report then
            report.recoveries = {}
            for _, transfer in ipairs(journal) do
                if pendingRecoveries[transfer.recoveryId] == transfer then
                    report.recoveries[#report.recoveries + 1] = transfer.recoveryId
                end
            end
        end
        return false, "transaction_rollback_failed"
    end
    if not finalizeRestored then return false, "transaction_finalize_recovery_failed" end
    return false, transferReason or "transaction_failed"
end

function Trade.isAuthorizedTransfer(factionId)
    return type(authorized) == "table" and authorized.factionId == factionId
end

function Trade.completeRequest(group, player)
    if type(group) ~= "table" or type(group.request) ~= "table" then
        return false, "request_unavailable"
    end
    local trader = actorForGroup(group)
    local ready, reason = proximityOkay(group, player, trader)
    if not ready then return false, reason end
    local offered, offeredReason = selectRequirements(player, group.request.required, false)
    if not offered then return false, offeredReason end
    local reward, rewardReason = selectRequirements(trader, group.request.reward, true)
    if not reward then return false, "reserved_reward_missing:" .. tostring(rewardReason) end
    return transaction(group, player, offered, reward)
end

function Trade.deliverRequirements(group, player, requirements)
    if type(group) ~= "table" or type(requirements) ~= "table" or #requirements == 0 then
        return false, "delivery_unavailable"
    end
    local trader = actorForGroup(group)
    local ready, reason = proximityOkay(group, player, trader)
    if not ready then return false, reason end
    local offered, offeredReason, progress = selectRequirements(player, requirements, false)
    if not offered then return false, offeredReason end
    local delivered, reason = transaction(group, player, offered, {})
    if not delivered then return false, reason end
    local receipt, counts = { requirements = progress, items = {} }, {}
    for _, row in ipairs(offered) do
        local itemType = fullType(row.item)
        counts[itemType] = (counts[itemType] or 0) + 1
    end
    for itemType, count in pairs(counts) do
        receipt.items[#receipt.items + 1] = { type = itemType, count = count }
    end
    table.sort(receipt.items, function(left, right) return left.type < right.type end)
    return true, reason, receipt
end

-- A gift uses the same ownership journal and recovery as barter, but has one
-- exact recipient and no requested stock. This context is never a new faction.
function Trade.giveToActor(actor, player, row, options)
    options = type(options) == "table" and options or {}
    local id = actor and U().idOf(actor)
    local record = id and SC.Registry and SC.Registry.byId(id)
    if not record or record.actor ~= actor then return false, "trade_actor_unavailable" end
    local group = options.factionId and SC.Factions and SC.Factions.group(options.factionId)
    if options.factionId and not group then return false, "faction_unavailable" end
    local context = {
        id = group and group.id or "personal-help:" .. tostring(id),
        standing = group and group.standing,
        lifecycle = group and group.lifecycle,
        members = { { actorId = id, role = "leader" } },
    }
    return transaction(context, player, { row }, {}, options)
end

-- The smallest proven transfer step beneath Folk and companion exchanges:
-- distinct exact objects on both sides, a durable snapshot of each before any
-- inventory changes, then the ownership journal with its recovery. The caller
-- owns who the actor is; current() rechecks that inside the transaction.
local function selectExact(owner, types, eligible, missingReason, flat, allowNotes, step)
    if #types == 0 then return {} end
    local inventory = actorInventory(owner)
    if not inventory then return nil, "inventory_unavailable" end
    local requested, hasNotes = {}, false
    for _, itemType in ipairs(types) do
        requested[itemType] = (requested[itemType] or 0) + 1
        if allowNotes and string.find(itemType, ":", 1, true) then hasNotes = true end
    end
    local rows, selected, used = {}, {}, {}
    local limit = U().config("factionTradeInventoryScanLimit")
    if not step or step.storage ~= "stash" then
        local budget = { count = limit }
        collect(inventory, rows, 0, budget, flat)
        -- An incomplete scan cannot prove that the stash comes second.
        if step and step.deposit and budget.complete == false then return nil, "inventory_unavailable" end
    end
    if step and step.deposit then
        local first, budget = #rows + 1, { count = limit }
        collect(step.deposit, rows, 0, budget, true)
        if budget.complete == false then return nil, "household_stash_unavailable" end
        for index = first, #rows do rows[index].stashId = step.stashId end
    end
    for _, row in ipairs(rows) do
        local noteKey = hasNotes and SC.Notes and SC.Notes.itemKey(row.item) or nil
        local itemType = noteKey or fullType(row.item)
        local remaining = requested[itemType]
        if remaining and remaining > 0 and not used[row.item] and not hasContents(row.item)
            and not protected(owner, row.item, nil, noteKey) and (not eligible or eligible(owner, row.item, noteKey)) then
            if row.stashId and not U().canRemoveFromContainer(row.container, owner, row.item) then
                return nil, "household_stash_unavailable"
            end
            row.authoredNote = noteKey
            selected[#selected + 1] = row
            requested[itemType] = remaining - 1
            used[row.item] = true
            if #selected == #types then return selected end
        end
    end
    return nil, missingReason
end

local function exchangeExact(context, actor, player, ask, give, step)
    local payment, reason = selectExact(player, ask, step.eligible, step.missingReason, step.flat)
    if not payment then return false, reason end
    local stock
    stock, reason = selectExact(actor, give, step.eligible, step.missingReason, step.flat, true, step)
    if not stock then return false, reason end
    return transaction(context, player, payment, stock, {
        folkChoice = true,
        exchangeKind = step.kind,
        resident = step.storage and actor,
        deposit = step.deposit,
        authoredNotes = true,
        snapshotRefusal = step.snapshotRefusal,
        finalize = step.finalize,
        report = step.report,
        validate = function(_, _, actual)
            if actual ~= actor or not step.current() then return false, "trade_selection_changed" end
            if step.storage then
                -- Recovery and the safety observation can run after selection.
                -- Recheck work claims and direct access before withdrawing.
                for _, rows in ipairs({ payment, stock }) do
                    for _, row in ipairs(rows) do
                        if not step.eligible(rows == payment and player or actor, row.item, row.authoredNote) then
                            return false, step.missingReason
                        end
                    end
                end
                if step.deposit then
                    local shelf, failure, id = step.checkStash(context, actor, player)
                    if shelf ~= step.deposit or id ~= step.stashId then
                        return false, failure or "household_stash_changed"
                    end
                end
            end
            return true
        end,
    })
end

-- Add-on choices reserve existing items on both sides before touching either
-- inventory. Native validation, capacity checks and recovery stay in transaction.
function Trade.exchangeFolk(group, actor, player, ask, give, finalize)
    local function currentActor()
        return SC.Factions and SC.Factions.group(group.id) == group
            and actorForGroup(group) == actor
    end
    if actor == player or not currentActor() then return false, "trade_actor_unavailable" end
    local context = {
        id = group.id, standing = group.standing, lifecycle = group.lifecycle,
        members = { { actorId = U().idOf(actor), role = "leader" } },
    }
    return exchangeExact(context, actor, player, ask, give, {
        current = currentActor, finalize = finalize, missingReason = "folk_choice_items_missing",
    })
end

-- In a companion exchange an item leaves its owner, companion or player,
-- only when no LF owner holds it: no favourite, no live custody mark and no
-- chore reservation, on top of the trade view's equipped, quest, keepsake
-- and loan checks. Only loose items in the main inventory move: nothing
-- inside a bag, and no container that holds anything.
local function exchangeMayMove(_, item, noteKey)
    if select(2, invoke(item, "isFavorite")) == true then return false end
    if Custody.anyLive(item, noteKey and SC.Notes.itemMark()) then return false end
    local work = SC.BaseWork
    return not (work and type(work.choreReserved) == "function" and work.choreReserved(item))
end

-- Being in the house is distinct from having a usable side of its shelf.
-- Compare actual room buildings, not distance to the anchor or the bounding
-- rectangle alone. A marked cupboard in another building is not this stash.
local function exchangeStash(group, actor, player)
    local utility, home = U(), group.house
    local residentSquare, playerSquare = utility.squareOf(actor), utility.squareOf(player)
    local building = utility.call(residentSquare, "getBuilding")
    local def = building and utility.call(building, "getDef")
    local b = home and home.bounds
    if not def or not b or utility.call(playerSquare, "getBuilding") ~= building
        or utility.call(def, "getX") ~= b.x1 or utility.call(def, "getX2") ~= b.x2
        or utility.call(def, "getY") ~= b.y1 or utility.call(def, "getY2") ~= b.y2 then
        return nil, "too_far_to_trade"
    end
    local unavailable = "household_stash_unavailable"
    if not SC.HouseholdStash or not SC.HouseholdStash.validate(group) then return nil, unavailable end
    local stash, _, identity = householdStash(group)
    if not stash then return nil, unavailable end
    local locator = group.stash.locator
    local square = utility.gridSquare(locator.x, locator.y, locator.z)
    local parent = utility.call(stash, "getParent")
    if not parent or not square or utility.squareOf(parent) ~= square
        or utility.call(parent, "getContainer") ~= stash or utility.call(parent, "isDestroyed") == true
        or Custody.preparedProtected(parent)
        or utility.call(square, "getBuilding") ~= building
        or utility.call(stash, "isLockedToCharacter", actor) ~= false
        or utility.call(stash, "isLockedToCharacter", player) ~= false
        or not (utility.directInteractionAccess(actor, parent)
            or utility.directInteractionAccess(player, parent)) then
        return nil, unavailable
    end
    return stash, nil, identity
end

function Trade.exchangeHousehold(group, actor, player, ask, give, storage, current, report)
    if actor == player or group.archetype ~= "barricaded_household" then
        return false, "trade_actor_unavailable"
    end
    local step = {
        kind = "household", storage = storage, current = current, report = report,
        eligible = exchangeMayMove, flat = true, missingReason = "exchange_items_missing",
        snapshotRefusal = "exchange_recovery_unavailable",
    }
    if storage == "stash" or storage == "both" then
        local reason
        step.checkStash = exchangeStash
        step.deposit, reason, step.stashId = exchangeStash(group, actor, player)
        if not step.deposit then return false, reason end
    elseif storage ~= "resident" then
        return false, "trade_selection_changed"
    end
    return exchangeExact(group, actor, player, ask, give, step)
end

-- The companion's items an exchange could take, counted by exact full type
-- with the same checks as the exchange itself. A read only: the exchange
-- selects again, so a stale count is refused there.
function Trade.companionItems(actor)
    local inventory = actorInventory(actor)
    if not inventory then return nil, "inventory_unavailable" end
    local rows, counts, items = {}, {}, {}
    collect(inventory, rows, 0, { count = U().config("factionTradeInventoryScanLimit") }, true)
    for _, row in ipairs(rows) do
        local itemType = fullType(row.item)
        if type(itemType) == "string" and not hasContents(row.item)
            and not protected(actor, row.item) and exchangeMayMove(actor, row.item) then
            if not counts[itemType] then
                counts[itemType] = { type = itemType, count = 0 }
                items[#items + 1] = counts[itemType]
            end
            counts[itemType].count = counts[itemType].count + 1
        end
    end
    table.sort(items, function(left, right) return left.type < right.type end)
    return items
end

function Trade.recoveryOpen(recoveryId)
    return type(recoveryId) == "string" and pendingRecoveries[recoveryId] ~= nil
end

-- A recruited companion who is here exchanges exact items with the player,
-- with the same durable recovery as a Folk choice. Recovery keys on the two
-- owners, so it needs no faction and survives the requester's removal.
function Trade.exchangeCompanion(actor, player, ask, give, finalize, report)
    local id = actor and U().idOf(actor)
    local function current()
        local record = type(id) == "string" and SC.Registry and SC.Registry.byId(id)
        return record ~= nil and record.actor == actor and record.recruited == true
            and not U().isDead(actor)
            and not (SC.Expedition and SC.Expedition.isMemberId and SC.Expedition.isMemberId(id))
            and not (SC.Vehicle and SC.Vehicle.contains and SC.Vehicle.contains(id))
    end
    if actor == player or not current() then return false, "trade_actor_unavailable" end
    local contextId = "companion:" .. id
    -- Recovery records cap their owner IDs; real companion IDs are far shorter.
    if #contextId > 96 then return false, "trade_actor_unavailable" end
    return exchangeExact({ id = contextId, members = { { actorId = id, role = "leader" } } },
        actor, player, ask, give, {
            kind = "companion", current = current, finalize = finalize, eligible = exchangeMayMove,
            flat = true, report = report,
            missingReason = "exchange_items_missing", snapshotRefusal = "exchange_recovery_unavailable",
        })
end

-- A traveling merchant is an exact actor. Keep the recovery journal and both
-- inventories in the native transaction used for faction barter.
function Trade.barterWithActor(actor, player, offeredRows, requestedRows, options)
    if type(offeredRows) ~= "table" or #offeredRows == 0
        or type(requestedRows) ~= "table" or #requestedRows == 0
        or type(options) ~= "table" or type(options.validate) ~= "function" then
        return false, "select_both_sides"
    end
    local id = actor and U().idOf(actor)
    local record = id and SC.Registry and SC.Registry.byId(id)
    local visits = SC.TraderVisits
    local visit = visits and visits.tradeActor and visits.tradeActor(player, actor)
    if not record or record.actor ~= actor or not visit or visit.id ~= options.visitId then
        return false, "trade_actor_unavailable"
    end
    local context = { id = "trader:" .. tostring(id),
        members = { { actorId = id, role = "leader" } } }
    local success, reason = transaction(context, player, offeredRows, requestedRows, {
        maximumDistance = SC.TraderCatalog.tradeDistance,
        preserveRecoveryOwner = actor,
        validate = function(payment, stock, actual)
            local current = visits.tradeActor(player, actor)
            if actual ~= actor or not current or current.id ~= visit.id then
                return false, "trade_selection_changed"
            end
            return options.validate(payment, stock, current)
        end,
        finalize = options.finalize,
        compensate = options.compensate,
    })
    if success then
        pcall(function()
            local playerRoot, traderRoot = actorInventory(player), actorInventory(actor)
            local containers = {}
            if playerRoot then containers[playerRoot] = true end
            if traderRoot then containers[traderRoot] = true end
            for _, rows in ipairs({ offeredRows, requestedRows }) do
                for _, row in ipairs(rows) do containers[row.container] = true end
            end
            for container in pairs(containers) do U().touchInventoryIndex(container) end
            U().refreshContainerVisuals(playerRoot, traderRoot)
        end)
    end
    return success, reason
end

local function matchingQuestRows(actor, contractId, rewardChoice)
    local inventory = actorInventory(actor)
    if not inventory then return nil, "inventory_unavailable" end
    local rows, selected = {}, {}
    collect(inventory, rows, 0, {
        count = U().config("factionQuestInventoryScanLimit"),
    })
    for _, row in ipairs(rows) do
        local data = existingModData(row.item)
        if type(data) == "table" and data.LF_QuestId == contractId then
            if rewardChoice == nil and data.LF_QuestItem == true then
                selected[#selected + 1] = row
            elseif rewardChoice ~= nil and data.LF_QuestReward == true
                and tonumber(data.LF_QuestRewardChoice) == tonumber(rewardChoice) then
                selected[#selected + 1] = row
            end
        end
    end
    return selected
end

local function expectedRewardCount(contract, choiceIndex)
    local choice = type(contract.rewardChoices) == "table"
        and contract.rewardChoices[choiceIndex] or nil
    local expected = 0
    for _, spec in ipairs(choice and choice.items or {}) do
        expected = expected + math.max(1, math.floor(tonumber(spec.count) or 1))
    end
    return expected
end

local function completeRewardRows(actor, contract)
    if actor == nil then return nil, "reward_holder_unavailable" end
    local combined = {}
    for choiceIndex = 1, 2 do
        local rows, reason = matchingQuestRows(actor, contract.id, choiceIndex)
        if not rows or #rows ~= expectedRewardCount(contract, choiceIndex) then
            return nil, reason or "selected_quest_reward_missing"
        end
        for _, row in ipairs(rows) do combined[#combined + 1] = row end
    end
    return combined
end

local function markRewardUnavailable(contract, reason)
    contract.rewardMaterialization = type(contract.rewardMaterialization) == "table"
        and contract.rewardMaterialization or {}
    contract.rewardMaterialization.state = "unavailable"
    contract.rewardMaterialization.reason = tostring(reason or "reward_holder_lost")
    return false, "quest_reward_unavailable:" .. contract.rewardMaterialization.reason
end

local function campPayoutReady(group, contract)
    if type(group) ~= "table" or type(contract) ~= "table" then return false end
    local active = group and group.social and group.social.contract
        and group.social.contract.active
    local camp = SC.Factions and SC.Factions.group(contract.campId)
    return active == contract and contract.kind == "bandit_camp" and contract.status == "active"
        and camp and camp.archetype == "bandit_camp" and camp.lifecycle == "destroyed"
end

local function campRewardSlots(contract)
    local slots = {}
    for choice, bundle in ipairs(contract.rewardChoices or {}) do
        for _, spec in ipairs(bundle.items or {}) do
            for _ = 1, spec.count do
                local index = #slots + 1
                slots[index] = { choice = choice, itemType = spec.type,
                    tag = contract.id .. ":stash:" .. tostring(index) }
            end
        end
    end
    return slots
end

local function campRewardItems(stash, group, contract)
    local items, count = readableItems(stash)
    if not items or count > 8192 then return nil, "household_stash_unavailable" end
    local matches = {}
    for index = 0, count - 1 do
        local item, available = listGet(items, index)
        if not available or not item then return nil, "household_stash_unavailable" end
        local data = existingModData(item)
        if data and data.LF_QuestReward == true and data.LF_QuestFactionId == group.id
            and data.LF_QuestId == contract.id then
            local tag = data.LF_QuestInstanceId
            if type(tag) == "string" then
                if matches[tag] ~= nil then matches[tag] = false
                else matches[tag] = item end
            end
        end
    end
    return matches
end

local function matchesCampReward(item, stash, group, contract, slot, receipt)
    local data = existingModData(item)
    local ownerOk, owner = invoke(item, "getContainer")
    return receipt and data and data.LF_QuestReward == true
        and data.LF_QuestFactionId == group.id and data.LF_QuestId == contract.id
        and data.LF_QuestInstanceId == slot.tag and data.LF_QuestRewardChoice == slot.choice
        and fullType(item) == slot.itemType and nativeItemId(item) == receipt.nativeId
        and U().itemStableId(item, false) == receipt.stableId and not hasContents(item)
        and ownerOk and owner == stash and containerMembership(stash, item) == true
end

local function prepareCampRewardRows(group, contract, player, choiceIndex)
    local stash, reason, stashId = householdStash(group)
    if not stash then return nil, reason or "household_stash_unavailable" end
    local ledger = contract.rewardStash
    if ledger and ledger.identity ~= stashId then return nil, "household_stash_changed" end
    ledger = ledger or { identity = stashId, slots = {} }
    local slots = campRewardSlots(contract)
    local items, itemsReason = campRewardItems(stash, group, contract)
    if not items then return nil, itemsReason end
    local existing, additions = {}, {}
    for index, slot in ipairs(slots) do
        local item, receipt = items[slot.tag], ledger.slots[index]
        local required = choiceIndex == nil or slot.choice == choiceIndex
        if receipt then
            if item and matchesCampReward(item, stash, group, contract, slot, receipt) then
                existing[index] = { item = item, container = stash, stashId = stashId }
            elseif required then
                return nil, "camp_reward_stock_missing"
            end
        elseif item ~= nil then
            if required then return nil, "camp_reward_identity_conflict" end
        elseif required or not contract.rewardStash then
            local created = type(instanceItem) == "function" and instanceItem(slot.itemType)
            local data = created and U().modData(created)
            local nativeId = created and nativeItemId(created)
            local stableId = created and U().itemStableId(created, true)
            if type(data) ~= "table" or not nativeId or not stableId then
                return nil, "camp_reward_item_unavailable"
            end
            data.LF_QuestReward, data.LF_QuestId = true, contract.id
            data.LF_QuestFactionId, data.LF_QuestInstanceId = group.id, slot.tag
            data.LF_QuestRewardChoice = slot.choice
            additions[#additions + 1] = { item = created, container = stash, stashId = stashId,
                index = index, receipt = { nativeId = nativeId, stableId = stableId } }
        end
    end
    local capacity, capacityReason = destinationAcceptsAll(stash, player, additions)
    if not capacity then
        return nil, capacityReason == "destination_full" and "camp_reward_shelf_full"
            or "household_stash_unavailable"
    end
    contract.rewardStash = ledger
    for _, row in ipairs(additions) do
        if householdStash(group) ~= stash then return nil, "household_stash_changed" end
        local index, item = row.index, row.item
        ledger.slots[index] = row.receipt
        invoke(stash, "AddItem", item)
        local current = householdStash(group) == stash
        if not current or not matchesCampReward(item, stash, group, contract, slots[index], row.receipt) then
            local ownerOk, owner = invoke(item, "getContainer")
            local worldOk, world = invoke(item, "getWorldItem")
            if current and ownerOk and owner == nil and worldOk and world == nil
                and containerMembership(stash, item) == false then
                ledger.slots[index] = nil
            end
            return nil, "camp_reward_store_failed"
        end
        existing[index] = { item = item, container = stash, stashId = stashId }
        if SC.Factions and SC.Factions.noteTradedContainerDeposit then
            pcall(SC.Factions.noteTradedContainerDeposit, group.id, player, stash, item)
        end
    end
    if #additions > 0 and type(U().refreshContainerVisuals) == "function" then
        pcall(U().refreshContainerVisuals, stash)
    end
    ledger.ready = true
    for index = 1, #slots do
        if not ledger.slots[index] then ledger.ready = false break end
    end
    return existing, nil, slots
end

function Trade.reconcileQuestRewardHolder(group, departingActorId, suppliedContract)
    local contract = suppliedContract or (type(group) == "table" and group.social
        and group.social.contract and group.social.contract.active or nil)
    if type(group) ~= "table" or type(contract) ~= "table"
        or type(contract.rewardChoices) ~= "table" or contract.kind == "bandit_camp" then
        return true, "quest_reward_not_applicable"
    end
    local holderId = contract.rewardHolderActorId or departingActorId
    if type(departingActorId) == "string" and type(contract.rewardHolderActorId) == "string"
        and contract.rewardHolderActorId ~= departingActorId then
        return true, "departing_actor_not_reward_holder"
    end

    local sourceRecord = holderId and SC.Registry and SC.Registry.byId(holderId) or nil
    local source = sourceRecord and sourceRecord.actor or nil
    local currentTrader = actorForGroup(group)
    local currentId = currentTrader and U().idOf(currentTrader) or nil
    if source == nil and currentTrader ~= nil then
        local currentRows = completeRewardRows(currentTrader, contract)
        if currentRows then
            contract.rewardHolderActorId = currentId
            contract.rewardMaterialization = {
                state = "ready", itemCount = #currentRows, holderActorId = currentId,
            }
            return true, "quest_reward_holder_recovered"
        end
    end
    if source == nil then return markRewardUnavailable(contract, "reward_holder_lost") end

    local rows, rowReason = completeRewardRows(source, contract)
    if not rows then return markRewardUnavailable(contract, rowReason) end
    local sourceId = U().idOf(source) or holderId
    local destination = type(departingActorId) == "string"
        and actorForGroupExcluding(group, sourceId) or currentTrader
    if destination == source then
        contract.rewardHolderActorId = sourceId
        contract.rewardMaterialization = {
            state = "ready", itemCount = #rows, holderActorId = sourceId,
        }
        return true, "quest_reward_holder_current"
    end
    if destination == nil then return markRewardUnavailable(contract, "replacement_holder_unavailable") end
    local sourceInventory, destinationInventory = actorInventory(source), actorInventory(destination)
    if sourceInventory == nil or destinationInventory == nil then
        return markRewardUnavailable(contract, "reward_inventory_unavailable")
    end
    local valid, validationReason = validateRows(rows, source, sourceInventory, true)
    if not valid then return markRewardUnavailable(contract, validationReason) end
    local capacity, capacityReason = destinationAcceptsAll(destinationInventory, destination, rows)
    if not capacity then return markRewardUnavailable(contract, capacityReason) end

    local journal = {}
    journalRows(rows, source, destinationInventory, destination, journal)
    authorizationSerial = authorizationSerial + 1
    authorized = { serial = authorizationSerial, factionId = group.id }
    local called, moved, moveReason = pcall(function()
        local detached, detachReason = detachJournal(journal)
        if not detached then return false, detachReason end
        return attachJournal(journal)
    end)
    authorized = false
    if not called then moved, moveReason = false, tostring(moved) end
    if moved ~= true then
        local restored, rollbackReason = rollback(journal)
        if not restored then
            rememberRecovery(journal, group, moveReason, rollbackReason, nil)
        end
        return markRewardUnavailable(contract, moveReason or rollbackReason)
    end
    local destinationId = U().idOf(destination)
    contract.rewardHolderActorId = destinationId
    contract.rewardMaterialization = {
        state = "ready", itemCount = #rows, holderActorId = destinationId,
    }
    return true, "quest_reward_holder_reassigned"
end

function Trade.questItemProgress(player, contractId)
    if player == nil or type(contractId) ~= "string" then return 0, nil end
    local rows, reason = matchingQuestRows(player, contractId, nil)
    return rows and #rows or 0, reason
end

function Trade.prepareQuestRewards(group, contract)
    if type(group) ~= "table" or type(contract) ~= "table"
        or type(contract.rewardChoices) ~= "table" then return false, "reward_plan_unavailable" end
    local trader = actorForGroup(group)
    local inventory = actorInventory(trader)
    if not inventory then return false, "trader_inventory_unavailable" end
    local existing = matchingQuestRows(trader, contract.id, 1) or {}
    local second = matchingQuestRows(trader, contract.id, 2) or {}
    if #existing > 0 and #second > 0 then
        local holderId = U().idOf(trader)
        contract.rewardHolderActorId = holderId
        contract.rewardMaterialization = {
            state = "ready", itemCount = #existing + #second, holderActorId = holderId,
        }
        return true, "quest_rewards_already_ready"
    end
    if #existing > 0 or #second > 0 then return false, "partial_quest_reward_materialization" end
    local created = {}
    for choiceIndex, choice in ipairs(contract.rewardChoices) do
        for _, spec in ipairs(choice.items or {}) do
            local count = math.max(1, math.floor(tonumber(spec.count) or 1))
            for itemIndex = 1, count do
                local item, reason = U().addItem(inventory, spec.type)
                if item == nil then
                    for _, createdItem in ipairs(created) do invoke(inventory, "Remove", createdItem) end
                    return false, "quest_reward_add_failed:" .. tostring(reason)
                end
                local data = U().modData(item)
                if type(data) ~= "table" then
                    invoke(inventory, "Remove", item)
                    for _, createdItem in ipairs(created) do invoke(inventory, "Remove", createdItem) end
                    return false, "quest_reward_metadata_unavailable"
                end
                data.LF_QuestReward, data.LF_QuestId = true, contract.id
                data.LF_QuestFactionId = group.id
                data.LF_QuestRewardChoice = choiceIndex
                data.LF_QuestInstanceId = contract.id .. ":reward:" .. tostring(choiceIndex)
                    .. ":" .. tostring(itemIndex)
                created[#created + 1] = item
            end
        end
    end
    local holderId = U().idOf(trader)
    contract.rewardHolderActorId = holderId
    contract.rewardMaterialization = {
        state = "ready", itemCount = #created, holderActorId = holderId,
    }
    return true, "quest_rewards_ready"
end

function Trade.releaseQuestRewards(group, contract)
    if type(contract) ~= "table" then return false, "quest_unavailable" end
    if contract.kind == "bandit_camp" then
        local stash, reason, stashId = householdStash(group)
        if not contract.rewardStash or contract.rewardStash.identity ~= stashId or not stash then
            return false, reason or "household_stash_unavailable"
        end
        local items, itemsReason = campRewardItems(stash, group, contract)
        if not items then return false, itemsReason end
        for index, slot in ipairs(campRewardSlots(contract)) do
            local item = items[slot.tag]
            if item and matchesCampReward(item, stash, group, contract, slot, contract.rewardStash.slots[index]) then
                clearQuestTags(item)
            end
        end
        return true, "quest_rewards_released"
    end
    local trader = actorForGroup(group)
    if not trader then return false, "trader_unavailable" end
    for choiceIndex = 1, 2 do
        for _, row in ipairs(matchingQuestRows(trader, contract.id, choiceIndex) or {}) do
            clearQuestTags(row.item)
        end
    end
    return true, "quest_rewards_released"
end

function Trade.hasCampRewardRecovery(groupId, contractId)
    for _, receipt in pairs(pendingRecoveries) do
        local state = receipt.itemState and receipt.itemState.roots[1]
        local tags = state and state.modData
        if receipt.factionId == groupId and tags and tags.LF_QuestReward == true
            and tags.LF_QuestId == contractId then return true end
    end
    return false
end

function Trade.prepareCampRewards(group, player, contract)
    if not campPayoutReady(group, contract) then return false, "camp_reward_unavailable" end
    if Trade.hasPendingFaction(group.id) or Trade.hasCampRewardRecovery(group.id, contract.id) then
        return false, "trade_recovery_pending"
    end
    if contract.rewardStash and contract.rewardStash.ready == true then return true end
    local trader = actorForGroup(group, true)
    local ready, reason = proximityOkay(group, player, trader)
    if not ready then return false, reason end
    local rows, failure = prepareCampRewardRows(group, contract, player)
    return rows ~= nil, failure
end

function Trade.completeCampReward(group, player, contract, choiceIndex, finalize)
    if type(contract) ~= "table" or not campPayoutReady(group, contract)
        or type(finalize) ~= "function" then
        return false, "camp_reward_unavailable"
    end
    if not contract.rewardChoices[choiceIndex] then return false, "select_quest_reward" end
    local trader = actorForGroup(group, true)
    local ready, reason = proximityOkay(group, player, trader)
    if not ready then return false, reason end
    Trade.recoverPending(player, U().config("tradeRecoveryPerPulse"))
    if Trade.hasPendingFaction(group.id) or Trade.hasCampRewardRecovery(group.id, contract.id) then
        return false, "trade_recovery_pending"
    end

    local rows, failure, slots = prepareCampRewardRows(group, contract, player, choiceIndex)
    if not rows then return false, failure end
    local selected = {}
    for index, slot in ipairs(slots) do
        if slot.choice == choiceIndex then
            local row = rows[index]
            if not row then return false, "camp_reward_stock_missing" end
            row.rewardSlot = index
            selected[#selected + 1] = row
        end
    end
    if #selected == 0 or Trade.selectionValue(selected) < 60 then
        return false, "camp_reward_stock_missing"
    end
    local completed, outcome = transaction(group, player, {}, selected, {
        allowStash = true, allowProtectedFaction = true,
        validate = function(_, requested)
            if campPayoutReady(group, contract) ~= true then return false, "camp_reward_unavailable" end
            for _, row in ipairs(requested) do
                local index = row.rewardSlot
                if not matchesCampReward(row.item, row.container, group, contract,
                    slots[index], contract.rewardStash.slots[index]) then
                    return false, "camp_reward_stock_missing"
                end
            end
            return Trade.selectionValue(requested) >= 60, "camp_reward_stock_missing"
        end,
        finalize = finalize,
    })
    if not completed then return false, outcome end
    for _, row in ipairs(selected) do clearQuestTags(row.item) end
    Trade.releaseQuestRewards(group, contract)
    return true, outcome
end

function Trade.completeQuest(group, player, contract, choiceIndex, finalize)
    choiceIndex = math.floor(tonumber(choiceIndex) or 0)
    if type(group) ~= "table" or type(contract) ~= "table" then
        return false, "quest_unavailable"
    end
    local choice = type(contract.rewardChoices) == "table" and contract.rewardChoices[choiceIndex] or nil
    if choiceIndex < 1 or choiceIndex > 2 or type(choice) ~= "table" then
        return false, "select_quest_reward"
    end
    local holderReady, holderReason = Trade.reconcileQuestRewardHolder(group, nil, contract)
    local rewardUnavailable = contract.rewardMaterialization
        and contract.rewardMaterialization.state == "unavailable"
    if not holderReady and not rewardUnavailable then return false, holderReason end
    local trader = actorForGroup(group)
    local playerRows = {}
    if contract.kind == "retrieve_item" then
        local found, reason = matchingQuestRows(player, contract.id, nil)
        if not found or #found == 0 then return false, reason or "quest_item_missing" end
        playerRows[1] = found[1]
    end
    local factionRows, rewardReason = {}, nil
    if not rewardUnavailable then
        factionRows, rewardReason = matchingQuestRows(trader, contract.id, choiceIndex)
    end
    local expected = 0
    for _, spec in ipairs(choice.items or {}) do
        expected = expected + math.max(1, math.floor(tonumber(spec.count) or 1))
    end
    if not rewardUnavailable and (not factionRows or #factionRows ~= expected) then
        return false, rewardReason or "selected_quest_reward_missing"
    end
    local completed, reason = transaction(group, player, playerRows, factionRows, {
        allowProtectedPlayer = true,
        allowProtectedFaction = true,
        finalize = finalize,
    })
    if not completed then return false, reason end
    for _, row in ipairs(playerRows) do clearQuestTags(row.item) end
    for _, row in ipairs(factionRows) do clearQuestTags(row.item) end
    Trade.releaseQuestRewards(group, contract)
    if rewardUnavailable then return true, "quest_complete_reward_unavailable_no_blame" end
    return true, reason or "quest_complete"
end

function Trade.itemValue(item)
    local itemType = fullType(item)
    if itemType == "" then return 0 end
    local brokenOk, broken = invoke(item, "isBroken")
    local rottenOk, rotten = invoke(item, "isRotten")
    local burntOk, burnt = invoke(item, "isBurnt")
    if (brokenOk and broken == true) or (rottenOk and rotten == true)
        or (burntOk and burnt == true) then return 0 end

    local nominal = values[itemType]
    local weightOk, weight = invoke(item, "getActualWeight")
    if nominal == nil then
        local category = itemCategory(item)
        nominal = categoryValues[category] or categoryValues.other
        local numericWeight = weightOk and tonumber(weight) or 0
        nominal = nominal + math.floor(math.min(2, math.max(0, numericWeight)) * 2)
    end

    local factor = 1
    local conditionOk, condition = invoke(item, "getCondition")
    local maximumOk, maximum = invoke(item, "getConditionMax")
    if conditionOk and maximumOk and tonumber(condition) and tonumber(maximum)
        and tonumber(maximum) > 0 then
        factor = factor * U().clamp(tonumber(condition) / tonumber(maximum), 0, 1)
    end
    local currentOk, currentUses = invoke(item, "getCurrentUses")
    local usesOk, maximumUses = invoke(item, "getMaxUses")
    if currentOk and usesOk and tonumber(currentUses) and tonumber(maximumUses)
        and tonumber(maximumUses) > 1 then
        factor = factor * U().clamp(tonumber(currentUses) / tonumber(maximumUses), 0, 1)
    else
        local usedOk, usedDelta = invoke(item, "getUsedDelta")
        if usedOk and tonumber(usedDelta) then
            factor = factor * U().clamp(tonumber(usedDelta), 0, 1)
        end
    end
    local fluidOk, fluid = invoke(item, "getFluidContainer")
    if fluidOk and fluid ~= nil then
        local amountOk, amount = invoke(fluid, "getAmount")
        local capacityOk, fluidCapacity = invoke(fluid, "getCapacity")
        if not amountOk or not capacityOk or tonumber(amount) == nil
            or tonumber(fluidCapacity) == nil or tonumber(fluidCapacity) <= 0 then
            return 0
        end
        local ratio = U().clamp(tonumber(amount) / tonumber(fluidCapacity), 0, 1)
        factor = factor * math.max(0.1, ratio)
    end
    return math.max(0, math.floor(nominal * factor + 0.5))
end

local baseValue = Trade.itemValue

function Trade.reserveSummary(groupId)
    local group = type(groupId) == "table" and groupId
        or SC.Factions and SC.Factions.group(groupId) or nil
    if not group then return nil, "faction_unavailable" end
    local living, firstPassOpen, finalPassOpen = 0, 0, 0
    for _, member in ipairs(group.members or {}) do
        if member.alive ~= false and member.away == nil and member.departed ~= true then
            living = living + 1
        end
    end
    for _, job in ipairs(group.jobs or {}) do
        if job.phase == "first" and job.status ~= "completed" then
            firstPassOpen = firstPassOpen + 1
        end
        if job.phase == "final" and job.status ~= "completed"
            and job.status ~= "cancelled" then finalPassOpen = finalPassOpen + 1 end
    end
    local rows = {
        { category = "food", count = math.max(2, living * 4), reason = "household meals" },
        { category = "water", count = math.max(2, living * 2), reason = "household water" },
        { category = "medicine", count = math.max(2, living), reason = "emergency treatment" },
    }
    local planks = math.min(48, math.max(firstPassOpen * 2, finalPassOpen * 4))
    local nails = math.min(96, math.max(firstPassOpen * 4, finalPassOpen * 8))
    if planks > 0 then rows[#rows + 1] = {
        category = "planks", count = planks, reason = "open barricade jobs",
    } end
    if nails > 0 then rows[#rows + 1] = {
        category = "nails", count = nails, reason = "open barricade jobs",
    } end
    local policy = SC.FactionContracts
        and type(SC.FactionContracts.tradePolicy) == "function"
        and SC.FactionContracts.tradePolicy(group) or nil
    for category, refused in pairs(policy and policy.refused or {}) do
        if refused == true then rows[#rows + 1] = {
            category = category, count = -1,
            reason = policy.refusedReasons and policy.refusedReasons[category]
                or "household policy",
        } end
    end
    table.sort(rows, function(left, right)
        if left.category == right.category then return left.count < right.count end
        return left.category < right.category
    end)
    return rows
end

local function reserveTargets(group)
    local living, firstPassOpen, finalPassOpen = 0, 0, 0
    for _, member in ipairs(group.members or {}) do
        if member.alive ~= false and member.away == nil and member.departed ~= true then
            living = living + 1
        end
    end
    for _, job in ipairs(group.jobs or {}) do
        if job.phase == "first" and job.status ~= "completed" then
            firstPassOpen = firstPassOpen + 1
        end
        if job.phase == "final" and job.status ~= "completed"
            and job.status ~= "cancelled" then finalPassOpen = finalPassOpen + 1 end
    end
    return {
        food = math.max(2, living * 4), water = math.max(2, living * 2),
        medicine = math.max(2, living),
        planks = math.min(48, math.max(firstPassOpen * 2, finalPassOpen * 4)),
        nails = math.min(96, math.max(firstPassOpen * 4, finalPassOpen * 8)),
    }
end

local function factionReserveItems(group, trader, rows, policy)
    local reserved, targets = {}, reserveTargets(group)
    if type(group.request) == "table" and group.request.status == "available"
        and group.request.rewardReserved == true then
        local selected = selectRequirements(trader, group.request.reward, true)
        for _, row in ipairs(selected or {}) do reserved[row.item] = "request_reward" end
    end
    for _, row in ipairs(rows or {}) do
        local item, category = row.item, itemCategory(row.item)
        if reserved[item] == nil and policy and policy.refused
            and policy.refused[category] == true then
            reserved[item] = "category_refused"
        elseif reserved[item] == nil and category == "food" and targets.food > 0
            and suitableForRequirement(item, { category = "food" }) then
            targets.food, reserved[item] = targets.food - 1, "food"
        elseif reserved[item] == nil and category == "water" and targets.water > 0
            and suitableForRequirement(item, { category = "water" }) then
            targets.water, reserved[item] = targets.water - 1, "water"
        elseif reserved[item] == nil and category == "medicine" and targets.medicine > 0
            and suitableForRequirement(item, { category = "medicine" }) then
            targets.medicine, reserved[item] = targets.medicine - 1, "medicine"
        elseif reserved[item] == nil and fullType(item) == "Base.Plank" and targets.planks > 0 then
            targets.planks, reserved[item] = targets.planks - 1, "planks"
        elseif reserved[item] == nil and fullType(item) == "Base.Nails" and targets.nails > 0 then
            targets.nails, reserved[item] = targets.nails - 1, "nails"
        end
    end
    return reserved
end

local function currentFactionReserve(group, trader)
    local inventory = actorInventory(trader)
    if inventory == nil then return nil, "trader_inventory_unavailable" end
    local rows, budget = {}, {
        count = U().config("factionTradeInventoryScanLimit"),
        complete = true,
    }
    collect(inventory, rows, 0, budget)
    local stash, stashReason, stashId = householdStash(group)
    if stash then
        local firstStashRow = #rows + 1
        -- Only items directly in the named shelf have that durable holder.
        collect(stash, rows, 0, budget, true)
        for index = firstStashRow, #rows do rows[index].stashId = stashId end
    end
    if budget.complete == false then return nil, "household_reserve_scan_incomplete" end
    local policy = SC.FactionContracts
        and type(SC.FactionContracts.tradePolicy) == "function"
        and SC.FactionContracts.tradePolicy(group) or nil
    return factionReserveItems(group, trader, rows, policy), nil, rows, stashReason
end

function Trade.catalog(groupId)
    local group = SC.Factions and SC.Factions.group(groupId) or nil
    if not group then return nil, "faction_unavailable" end
    if group.barterUnlocked ~= true then return nil, "barter_locked" end
    local trader, unavailable = actorForGroup(group, true)
    if not trader then return nil, unavailable or "trader_unavailable" end
    local reserved, reserveReason, rows, stashReason = currentFactionReserve(group, trader)
    if not reserved then return nil, reserveReason end
    local result, carried = {}, {}
    for _, row in ipairs(rows) do
        local category = itemCategory(row.item)
        if reserved[row.item] == nil and not protected(trader, row.item)
            and not hasContents(row.item) then
            local stock = row.stashId and result or carried
            stock[#stock + 1] = {
                item = row.item, container = row.container, type = fullType(row.item),
                category = category, value = baseValue(row.item), stashId = row.stashId,
                source = row.stashId and "stash" or "trader",
            }
        end
    end
    for _, row in ipairs(carried) do result[#result + 1] = row end
    return result, nil, stashReason
end

function Trade.playerCatalog(player)
    local inventory = actorInventory(player)
    if not inventory then return nil, "inventory_unavailable" end
    local rows, result = {}, {}
    local budget = { count = 512, complete = true }
    collect(inventory, rows, 0, budget)
    for _, row in ipairs(rows) do
        if not protected(player, row.item) and not hasContents(row.item) then
            result[#result + 1] = {
                item = row.item, container = row.container, type = fullType(row.item),
                category = itemCategory(row.item), value = baseValue(row.item),
            }
        end
    end
    return result, nil, budget.complete ~= false
end

function Trade.usableTollSupply(item, category)
    return suitableForRequirement(item, { category = category })
end

function Trade.canOfferHeldWeapon(player, item)
    if not player or not item or protected(player, item, true) or hasContents(item)
        or Trade.itemValue(item) <= 0 then return false end
    local weapon = U().instanceOf(item, "HandWeapon")
        or U().instanceOf(item, "zombie.inventory.types.HandWeapon")
    if not weapon then return false end
    local primary = U().call(player, "getPrimaryHandItem")
    local secondary = U().call(player, "getSecondaryHandItem")
    local worn = U().call(player, "getWornItems")
    return (primary == item or secondary == item)
        and not (worn and U().call(worn, "contains", item) == true)
end


function Trade.canOpen(groupId, player)
    local group = SC.Factions and SC.Factions.group(groupId) or nil
    if not group then return false, "faction_unavailable" end
    if group.barterUnlocked ~= true then return false, "barter_locked" end
    local trader, unavailable = actorForGroup(group, true)
    if not trader and unavailable then return false, unavailable end
    return proximityOkay(group, player, trader)
end

function Trade.canOfferRestitution(groupId, player)
    local group = SC.Factions and SC.Factions.group(groupId) or nil
    if not group then return false, "faction_unavailable" end
    local ready, reason = SC.Factions.canReconcile(groupId)
    if ready ~= true then return false, reason end
    return proximityOkay(group, player, actorForGroup(group), true,
        U().config("factionWarningOuterRadius"))
end

function Trade.selectionValue(rows)
    local result = 0
    for _, row in ipairs(rows or {}) do result = result + baseValue(row.item or row) end
    return result
end

function Trade.payRestitution(groupId, player, offeredRows)
    local group = SC.Factions and SC.Factions.group(groupId) or nil
    if not group then return false, "faction_unavailable" end
    local ready, reason = SC.Factions.canReconcile(groupId)
    if ready ~= true then return false, reason end
    if type(offeredRows) ~= "table" or #offeredRows == 0 then
        return false, "select_restitution_items"
    end
    local required = SC.Factions.restitutionRequired(groupId) or math.huge
    local offeredValue = Trade.selectionValue(offeredRows)
    if offeredValue < required then return false, "restitution_too_small" end
    return transaction(group, player, offeredRows, {}, {
        allowHostile = true,
        maximumDistance = U().config("factionWarningOuterRadius"),
        finalize = function() return SC.Factions.reconcile(groupId, offeredValue) end,
    })
end

function Trade.quote(groupId, offeredRows, requestedRows)
    local group = SC.Factions and SC.Factions.group(groupId) or nil
    if not group then return nil, "faction_unavailable" end
    local offer, request = 0, 0
    for _, row in ipairs(offeredRows or {}) do offer = offer + baseValue(row.item or row) end
    for _, row in ipairs(requestedRows or {}) do request = request + baseValue(row.item or row) end
    local policy = SC.FactionContracts
        and type(SC.FactionContracts.tradePolicy) == "function"
        and SC.FactionContracts.tradePolicy(group) or nil
    local markup = policy and tonumber(policy.markup)
        or (group.standing == "Trusted" and 1.0 or 1.25)
    local required = math.ceil(request * markup)
    return {
        offerValue = offer, requestValue = request, requiredOffer = required,
        markup = markup, accepted = offer >= required,
        counterOffer = math.max(0, required - offer),
        refusedText = policy and policy.refusalText or "none",
    }
end

function Trade.barter(groupId, player, offeredRows, requestedRows)
    local group = SC.Factions and SC.Factions.group(groupId) or nil
    if not group or group.barterUnlocked ~= true then return false, "barter_locked" end
    if type(offeredRows) ~= "table" or #offeredRows == 0
        or type(requestedRows) ~= "table" or #requestedRows == 0 then
        return false, "select_both_sides"
    end
    local quote = Trade.quote(groupId, offeredRows, requestedRows)
    if not quote or quote.accepted ~= true then return false, "offer_too_low" end
    local trader, unavailable = actorForGroup(group, true)
    if not trader then return false, unavailable or "trader_unavailable" end
    local policy = SC.FactionContracts
        and type(SC.FactionContracts.tradePolicy) == "function"
        and SC.FactionContracts.tradePolicy(group) or nil
    for _, row in ipairs(requestedRows or {}) do
        if policy and policy.refused and policy.refused[itemCategory(row.item)] == true then
            return false, "household_reserve_refused"
        end
        if protected(trader, row.item) then return false, "protected_faction_item" end
    end
    local function reserveStillAvailable(_, _, verifiedTrader)
        local reserved, reserveReason = currentFactionReserve(group, verifiedTrader or trader)
        if not reserved then return false, reserveReason end
        for _, row in ipairs(requestedRows or {}) do
            if reserved[row.item] ~= nil then return false, "household_reserve_changed" end
        end
        return true
    end
    local traded, reason = transaction(group, player, offeredRows, requestedRows, {
        allowStash = true, validate = reserveStillAvailable,
    })
    if traded and SC.FactionContracts and type(SC.FactionContracts.noteAction) == "function" then
        pcall(SC.FactionContracts.noteAction, group, "fair_trade", "A fair barter was completed.")
    end
    if traded and SC.FactionWorld and type(SC.FactionWorld.notePlayerAction) == "function" then
        pcall(SC.FactionWorld.notePlayerAction, group.id, "fair_trade", 1)
    end
    return traded, reason
end

local function copyOwnerDescriptor(source)
    if type(source) ~= "table" then return nil end
    if source.kind == "player" then return { kind = "player" } end
    if source.kind == "stash" and type(source.id) == "string"
        and source.id ~= "" and #source.id <= 96 and type(source.stashId) == "string"
        and source.stashId ~= "" and #source.stashId <= 128 then
        return { kind = "stash", id = source.id, stashId = source.stashId }
    end
    if (source.kind == "actor" or source.kind == "retired")
        and type(source.id) == "string"
        and source.id ~= "" and #source.id <= 96 then
        return { kind = source.kind, id = source.id }
    end
    return nil
end

function Trade.export()
    -- Saving may call export again after checking the actor inventories.
    -- Runtime recovery owns mutations, so export must leave ownership as it was.
    local entries = {}
    for _, transfer in pairs(pendingRecoveries) do
        if type(transfer.itemState) ~= "table" then
            return nil, "pending trade item has no durable state"
        end
        entries[#entries + 1] = {
            recoveryId = transfer.recoveryId,
            serial = transfer.serial,
            factionId = transfer.factionId,
            folkChoice = transfer.folkChoice,
            exchangeKind = transfer.exchangeKind,
            reason = transfer.reason,
            rollbackReason = transfer.rollbackReason,
            recordedAt = transfer.recordedAt,
            attempts = transfer.attempts,
            phase = transfer.phase == "recovery_quarantined"
                and "recovery_quarantined" or "recovery_pending",
            quarantineReason = transfer.quarantineReason,
            quarantinedAt = transfer.quarantinedAt,
            reconstructionPartial = transfer.reconstructionPartial == true,
            partialNativeId = transfer.partialNativeId ~= nil
                and tostring(transfer.partialNativeId) or nil,
            detachedProof = detachedForRecovery(transfer),
            sourceOwner = copyOwnerDescriptor(transfer.sourceOwner),
            destinationOwner = copyOwnerDescriptor(transfer.destinationOwner),
            itemState = transfer.itemState,
        }
    end
    table.sort(entries, function(left, right)
        return (tonumber(left.serial) or 0) < (tonumber(right.serial) or 0)
    end)
    return {
        version = 1, serial = recoverySerial,
        cursorSerial = recoveryCursorSerial, entries = entries,
    }
end

function Trade.restore(source)
    if type(source) ~= "table" or source.version ~= 1
        or type(source.entries) ~= "table" or #source.entries > recoveryEntryLimit() then
        return false, "invalid trade recovery envelope"
    end
    local restoredAt = U().nowMs()
    local candidate, seen, maximumSerial = {}, {}, math.max(0,
        math.floor(tonumber(source.serial) or 0))
    for _, entry in ipairs(source.entries) do
        local recoveryId = type(entry) == "table" and entry.recoveryId or nil
        local serial = type(entry) == "table" and math.floor(tonumber(entry.serial) or -1) or -1
        local sourceOwner = type(entry) == "table" and copyOwnerDescriptor(entry.sourceOwner) or nil
        local destinationOwner = type(entry) == "table"
            and copyOwnerDescriptor(entry.destinationOwner) or nil
        local phase = type(entry) == "table" and entry.phase or nil
        local partialNativeId = type(entry) == "table" and entry.partialNativeId or nil
        if type(recoveryId) ~= "string" or recoveryId == "" or #recoveryId > 128
            or seen[recoveryId] or serial < 1 or sourceOwner == nil
            or destinationOwner == nil or (phase ~= "recovery_pending"
                and phase ~= "recovery_quarantined")
            or (partialNativeId ~= nil and (#tostring(partialNativeId) > 64
                or tostring(partialNativeId) == "")) then
            return false, "invalid trade recovery entry"
        end
        local validate = SC.Persistence
            and type(SC.Persistence.validateDetachedItem) == "function"
            and SC.Persistence.validateDetachedItem or nil
        local itemState, stateReason
        if validate then
            itemState, stateReason = validate(entry.itemState)
        else
            stateReason = "detached item validation is unavailable"
        end
        if itemState == nil then
            return false, "invalid detached trade item: " .. tostring(stateReason)
        end
        local root = itemState.roots[1]
        if type(root.modData) ~= "table" or root.modData[recoveryMarker] ~= recoveryId then
            return false, "detached trade item identity does not match its recovery"
        end
        local stashSource = sourceOwner.kind == "stash"
        local stashDestination = destinationOwner.kind == "stash"
        if entry.folkChoice ~= nil then
            local owner = sourceOwner.kind == "player" and destinationOwner
                or destinationOwner.kind == "player" and sourceOwner
            local shelf = entry.exchangeKind == "household" and owner and owner.kind == "stash"
            if entry.folkChoice ~= true or type(entry.factionId) ~= "string"
                or entry.factionId == "" or #entry.factionId > 96 or not owner
                or (not shelf and owner.kind ~= "actor"
                    and (owner.kind ~= "retired" or phase ~= "recovery_quarantined")) then
                return false, "invalid Folk choice recovery identity"
            end
        end
        if entry.exchangeKind == "household" then
            local shelf = stashSource and sourceOwner or stashDestination and destinationOwner
            if entry.folkChoice ~= true or not entry.factionId:match("^faction%-household%-")
                or shelf and shelf.stashId ~= entry.factionId .. ":household-stash" then
                return false, "invalid household exchange recovery identity"
            end
        elseif entry.exchangeKind ~= nil then
            local owner = sourceOwner.kind == "player" and destinationOwner
                or destinationOwner.kind == "player" and sourceOwner
            if entry.exchangeKind ~= "companion" or entry.folkChoice ~= true or not owner
                or entry.factionId ~= "companion:" .. tostring(owner.id) then
                return false, "invalid companion exchange recovery identity"
            end
        end
        if stashSource or stashDestination then
            local stash = stashSource and sourceOwner or destinationOwner
            local payer = stashSource and destinationOwner or sourceOwner
            if stash.id ~= entry.factionId or payer.kind ~= "player"
                or itemState.preserveNativeIds ~= true or root.nativeId == nil then
                return false, "invalid household stash trade recovery identity"
            end
        end
        seen[recoveryId] = true
        candidate[recoveryId] = {
            recoveryId = recoveryId, serial = serial,
            factionId = type(entry.factionId) == "string" and entry.factionId or nil,
            folkChoice = entry.folkChoice,
            exchangeKind = entry.exchangeKind,
            reason = tostring(entry.reason or "transaction_failed"),
            rollbackReason = tostring(entry.rollbackReason or "ownership_unverified"),
            recordedAt = phase == "recovery_pending" and restoredAt
                or (tonumber(entry.recordedAt) or restoredAt),
            attempts = math.max(0, math.floor(tonumber(entry.attempts) or 0)),
            nextAttemptAt = 0, phase = phase,
            quarantineReason = phase == "recovery_quarantined"
                and tostring(entry.quarantineReason or "restored_quarantine") or nil,
            quarantinedAt = phase == "recovery_quarantined"
                and restoredAt or nil,
            reconstructionPartial = entry.reconstructionPartial == true,
            partialNativeId = partialNativeId ~= nil and tostring(partialNativeId) or nil,
            detachedProof = entry.detachedProof == true,
            sourceOwner = sourceOwner,
            destinationOwner = destinationOwner, itemState = itemState,
        }
        maximumSerial = math.max(maximumSerial, serial)
    end
    pendingRecoveries, recoverySerial = candidate, maximumSerial
    recoveryCursorSerial = math.max(0, math.min(maximumSerial,
        math.floor(tonumber(source.cursorSerial) or 0)))
    -- Trader profiles restore after this journal. Give them a
    -- chance to prove the exact trader owner before terminal retention runs.
    pruneQuarantined(restoredAt, true)
    return true
end

function Trade.reset()
    authorized = false
    authorizationSerial = 0
    -- Runtime teardown has already persisted the durable envelope and disposed
    -- native actors. Never retry against those obsolete containers or carry an
    -- old world's recovery ledger into the next world.
    pendingRecoveries = {}
    recoverySerial = 0
    recoveryCursorSerial = 0
    return true
end

local function prepareActorTransfer(...)
    local owner = SC.Trade
    if owner == nil or type(owner.prepareActorLifecycle) ~= "function" then return true end
    return owner.prepareActorLifecycle(...)
end

SC.Lifecycle.on("actor-removing", "trade", prepareActorTransfer, {
    order = 10, veto = true, prefix = "actor removal blocked by unresolved trade ownership: ",
})
SC.Lifecycle.on("actor-transfer", "trade", prepareActorTransfer, { order = 10 })
SC.Lifecycle.on("actor-retiring", "trade", function(actor)
    local owner = SC.Trade
    if owner == nil or type(owner.prepareActorDeath) ~= "function" then return true end
    return owner.prepareActorDeath(actor)
end, {
    order = 20, veto = true, prefix = "dead actor trade ownership could not be finalized: ",
})

if SC.SaveSections then SC.SaveSections.publish("Trade", Trade) end

return Trade
