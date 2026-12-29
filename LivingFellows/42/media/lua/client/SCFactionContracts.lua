-- SPDX-License-Identifier: MIT

local SC = LivingFellows
if not SC.Custody then require "SCCustody" end
local Custody = SC.Custody
local WorkChecks = SC.CustodyWorkChecks
if not SC.StableValue and type(require) == "function" then pcall(require, "SCStableValue") end
SC.FactionContracts = SC.FactionContracts or {}

local Contracts = SC.FactionContracts

if not Custody.registered("quest-item", "SCFactionContracts") then
    Custody.claim {
        name = "quest-item", owner = "SCFactionContracts", marks = { "LF_QuestItem" },
        check = WorkChecks.questItem,
        variants = { truthy = WorkChecks.questItemTruthy },
    }
end
local SOCIAL_SCHEMA = 3
local actorStates = setmetatable({}, { __mode = "k" })
local localThreatDeathCredits = setmetatable({}, { __mode = "k" })
local zombieHookInstalled = false
local targetSearchJobs = {}
local targetRetryAt = {}
local threatScanStates = {}

local contractKinds = {
    supply = true, medical = true, local_threat = true,
    retrieve_item = true, clear_horde = true, bandit_camp = true,
}
local questKinds = { retrieve_item = true, clear_horde = true }
local questItems = {
    { type = "LivingFellows.SealedMedicalCase", label = "sealed medical case" },
    { type = "LivingFellows.FamilyPhoto", label = "family photograph" },
    { type = "LivingFellows.SurvivorLedger", label = "survivor ledger" },
    { type = "LivingFellows.MilitaryDispatch", label = "sealed military dispatch" },
    { type = "LivingFellows.EvacuationMap", label = "marked evacuation map" },
    { type = "LivingFellows.RecordedMessage", label = "recorded message" },
}
local rewardBundles = {
    { title = "Medical cache", items = {
        { type = "Base.Bandage", count = 2, label = "2 bandages" },
        { type = "Base.Disinfectant", count = 1, label = "disinfectant" },
    } },
    { title = "Travel supplies", items = {
        { type = "Base.WaterBottle", count = 1, label = "water bottle" },
        { type = "Base.CannedSardines", count = 2, label = "2 cans of food" },
    } },
    { title = "Repair kit", items = {
        { type = "Base.Hammer", count = 1, label = "hammer" },
        { type = "Base.NailsBox", count = 1, label = "box of nails" },
    } },
    { title = "Field tools", items = {
        { type = "Base.HandAxe", count = 1, label = "hand axe" },
        { type = "Base.Lighter", count = 1, label = "lighter" },
    } },
}
local campRewardBundles = {
    { title = "Repair tools", description = "Hand axe, hammer, box of nails",
        items = { { type = "Base.HandAxe", count = 1 }, { type = "Base.Hammer", count = 1 },
            { type = "Base.NailsBox", count = 1 } } },
    { title = "Medical supplies", description = "3 disinfectants, 2 bandages",
        items = { { type = "Base.Disinfectant", count = 3 }, { type = "Base.Bandage", count = 2 } } },
}
local campMarkerOffsets = { { 0, 1 }, { 1, 1 }, { 1, 0 }, { 1, -1 },
    { 0, -1 }, { -1, -1 }, { -1, 0 }, { -1, 1 } }

local complications = {
    "none", "hidden_severity", "diverted_delivery", "rival_objection",
    "broken_reward", "private_dissent",
}
local complicationValues = {}
for _, value in ipairs(complications) do complicationValues[value] = true end
local accessStates = {
    threshold = true, lower_weapon = true, guest = true, denied = true, contested = true,
}

local tones = {
    Paranoid = "Careful answer:", Generous = "Straight answer:",
    Militarized = "Situation report:", Desperate = "We will be honest:",
    Isolationist = "This stays at the gate:", Resourceful = "Here is what matters:",
}

local function U()
    return SC.GameplayUtil
end

local function existingModData(value)
    if type(value) == "table" then return value.modData or value.__modData end
    local hasData, called = U().call(value, "hasModData")
    if called and hasData ~= true then return nil end
    return U().modData and U().modData(value) or nil
end

local function worldHour(requireClock)
    if type(getGameTime) == "function" then
        local ok, value = pcall(getGameTime)
        if ok and value then
            local age, called = U().call(value, "getWorldAgeHours")
            if called and tonumber(age) then return tonumber(age) end
        end
    end
    if not requireClock then return U().nowMs() / 3600000 end
end

local function worldDay()
    return math.floor(worldHour() / 24)
end

local function hash(value)
    local result = 5381
    value = tostring(value or "")
    for index = 1, #value do
        result = (result * 33 + string.byte(value, index)) % 2147483647
    end
    return result
end

local function clamp(value, minimum, maximum)
    return math.max(minimum, math.min(maximum, tonumber(value) or minimum))
end

local function clampLimit(value)
    return math.max(1, math.min(4096, math.floor(value)))
end

local function localPlayer()
    if type(getPlayer) ~= "function" then return nil end
    local ok, value = pcall(getPlayer)
    return ok and value or nil
end

local function appendBounded(rows, value, maximum)
    rows[#rows + 1] = value
    while #rows > maximum do table.remove(rows, 1) end
end

local copyLimits = {
    requirements = { maxDepth = 4, maxEntries = 96 },
    relation = { maxDepth = 3, maxEntries = 32 },
    marker = { maxDepth = 3, maxEntries = 32 },
    contract = { maxDepth = 6, maxEntries = 512 },
    access = { maxDepth = 3, maxEntries = 48 },
    notifications = { maxDepth = 4, maxEntries = 192 },
}

local function strictCopy(value, limit, path)
    if not SC.StableValue or type(SC.StableValue.copyStrict) ~= "function" then
        return nil, "stable copy unavailable at " .. tostring(path or "$.factionContracts")
    end
    return SC.StableValue.copyStrict(value, {
        maxDepth = limit.maxDepth,
        maxEntries = limit.maxEntries,
        path = path or "$.factionContracts",
    })
end

local function groupFor(value)
    if type(value) == "table" then return value end
    return SC.Factions and SC.Factions.group(value) or nil
end

local function livingMembers(group)
    local result = {}
    for _, member in ipairs(group and group.members or {}) do
        if member.alive ~= false and member.away == nil and member.departed ~= true then
            result[#result + 1] = member
        end
    end
    return result
end

local function memberName(member)
    local identity = member and member.identity or {}
    return tostring(identity.forename or "Unknown") .. " "
        .. tostring(identity.surname or "Survivor")
end

local function memberByKey(group, key)
    for _, member in ipairs(group and group.members or {}) do
        if member.key == key then return member end
    end
    return nil
end

local function representative(group)
    local wanted = group.life and group.life.representative
        and group.life.representative.memberKey or nil
    local fallback
    for _, member in ipairs(livingMembers(group)) do
        if member.key == wanted then return member end
        if member.role == "leader" then fallback = member end
        fallback = fallback or member
    end
    return fallback
end

local function recordForMember(member)
    return member and member.actorId and SC.Registry and SC.Registry.byId(member.actorId) or nil
end

local function personality(group)
    return group.life and group.life.personality or {
        primary = "Resourceful", secondary = "Generous",
        values = { caution = 50, generosity = 50, discipline = 50,
            solidarity = 50, openness = 50 },
    }
end

local function highestTensionRelation(group)
    local selected
    for _, relation in pairs(group.life and group.life.relationships or {}) do
        if not selected or (tonumber(relation.tension) or 0)
            > (tonumber(selected.tension) or 0) then selected = relation end
    end
    return selected
end

local function addMemory(group, kind, detail, memberKey)
    local social = group.social
    appendBounded(social.memories, {
        hour = worldHour(), day = worldDay(), kind = kind,
        detail = tostring(detail or ""), memberKey = memberKey,
    }, clampLimit(U().config("factionContractMemoryLimit")))
end

local function notify(group, player, kind, message, onceKey)
    local social = group and group.social
    if type(social) ~= "table" then return false end
    social.notifications = type(social.notifications) == "table" and social.notifications or {}
    social.notificationFlags = type(social.notificationFlags) == "table"
        and social.notificationFlags or {}
    social.notificationFlagOrder = type(social.notificationFlagOrder) == "table"
        and social.notificationFlagOrder or {}
    if onceKey and social.notificationFlags[onceKey] == true then return false end
    if onceKey then
        social.notificationFlags[onceKey] = true
        social.notificationFlagOrder[#social.notificationFlagOrder + 1] = onceKey
        while #social.notificationFlagOrder
            > clampLimit(U().config("factionNotificationFlagLimit")) do
            local removed = table.remove(social.notificationFlagOrder, 1)
            social.notificationFlags[removed] = nil
        end
    end
    local row = {
        serial = (tonumber(social.notificationSerial) or 0) + 1,
        hour = worldHour(), kind = tostring(kind or "contract"),
        message = tostring(message or "Contract updated."),
    }
    social.notificationSerial = row.serial
    appendBounded(social.notifications, row,
        clampLimit(U().config("factionNotificationLimit")))
    if player == nil then player = localPlayer() end
    if player then U().call(player, "setHaloNote", row.message, 238, 196, 82, 300) end
    return true
end

local function addPromise(group, contract, status)
    appendBounded(group.social.promises, {
        id = contract.id, kind = contract.kind, status = status,
        madeHour = contract.acceptedHour, deadlineHour = contract.deadlineHour,
        resolvedHour = status ~= "active" and worldHour() or nil,
    }, clampLimit(U().config("factionContractPromiseLimit")))
end

local function relationNames(group, relation)
    if not relation then return "two residents" end
    return memberName(memberByKey(group, relation.left)) .. " and "
        .. memberName(memberByKey(group, relation.right))
end

local function contractTarget(group, serial)
    local anchor = group.house and group.house.anchor or { x = 0, y = 0, z = 0 }
    local seed = hash(group.id .. ":contract-target:" .. tostring(serial))
    local distance = U().config("factionContractTargetDistance")
    local angle = (seed % 6283) / 1000
    return {
        x = math.floor(anchor.x + math.cos(angle) * distance),
        y = math.floor(anchor.y + math.sin(angle) * distance), z = 0,
    }
end

local function rewardChoices(contractId)
    local first = (hash(contractId .. ":reward:a") % #rewardBundles) + 1
    local second = (hash(contractId .. ":reward:b") % (#rewardBundles - 1)) + 1
    if second >= first then second = second + 1 end
    local result = {}
    for _, bundleIndex in ipairs({ first, second }) do
        local source = rewardBundles[bundleIndex]
        local row = { title = source.title, items = {} }
        local labels = {}
        for _, item in ipairs(source.items) do
            row.items[#row.items + 1] = {
                type = item.type, count = item.count, label = item.label,
            }
            labels[#labels + 1] = item.label
        end
        row.description = table.concat(labels, ", ")
        result[#result + 1] = row
    end
    return result
end

local function questTargetReady(contract)
    return type(contract) == "table" and questKinds[contract.kind] == true
        and contract.preparation == "ready" and type(contract.target) == "table"
end

local function prepareQuestTarget(group, contract, player, cacheClaims)
    if not contract or not questKinds[contract.kind] then return true, "target_not_required" end
    if questTargetReady(contract) then return true, "quest_target_ready" end
    if U().nowMs() < (tonumber(targetRetryAt[contract.id]) or 0) then
        return false, "quest_target_search_deferred"
    end
    player = player or localPlayer()
    if not player or not SC.Factions or type(SC.Factions.pollHouseSearch) ~= "function" then
        return false, "quest_target_waiting_for_player"
    end
    local status, house, reason, nextJob = SC.Factions.pollHouseSearch(player, {
        origin = group.house and group.house.anchor or nil,
        minimumDistance = U().config("factionQuestTargetMinDistance"),
        maximumDistance = U().config("factionQuestTargetMaxDistance"),
        sampleBudget = U().config("factionQuestHouseSampleBudget"),
        allowSeen = cacheClaims == nil, purpose = "quest", sourceFactionId = group.id,
        excludeHouseIds = cacheClaims,
    }, targetSearchJobs[contract.id])
    targetSearchJobs[contract.id] = nextJob
    if status == "pending" then
        contract.preparation = "searching"
        return false, reason or "quest_target_searching"
    end
    if status ~= "complete" or type(house) ~= "table" then
        contract.preparation = "pending"
        contract.preparationAttempts = (tonumber(contract.preparationAttempts) or 0) + 1
        targetRetryAt[contract.id] = U().nowMs() + 30000
        return false, reason or "quest_target_unavailable"
    end
    targetRetryAt[contract.id] = nil
    contract.houseId = house.id
    contract.target = { x = house.anchor.x, y = house.anchor.y, z = house.anchor.z or 0 }
    contract.targetBounds = {
        x1 = house.bounds.x1, y1 = house.bounds.y1,
        x2 = house.bounds.x2, y2 = house.bounds.y2,
    }
    contract.location = SC.Factions.describeLocation and SC.Factions.describeLocation(contract.target)
        or { address = "House near " .. tostring(contract.target.x) .. ", "
            .. tostring(contract.target.y), coordinates = tostring(contract.target.x)
            .. ", " .. tostring(contract.target.y) .. ", " .. tostring(contract.target.z) }
    if contract.kind == "retrieve_item" then
        contract.container = house.questContainer
        if type(contract.container) ~= "table" then
            contract.preparation = "pending"
            return false, "quest_container_unavailable"
        end
        contract.objective = "Recover the " .. tostring(contract.questItem.label)
            .. " from a container in the marked house."
    else
        contract.objective = "Clear the marked horde and return to the faction representative."
    end
    contract.preparation = "ready"
    return true, "quest_target_ready"
end

local function questItemInContainer(container, contractId)
    for _, item in ipairs(U().inventoryItems(container,
        U().config("factionQuestInventoryScanLimit"))) do
        local data = existingModData(item)
        if type(data) == "table" and data.LF_QuestItem == true
            and data.LF_QuestId == contractId then return item end
    end
    return nil
end

local function addPreparedItem(container, fullType, metadata)
    local item, addReason = U().addItem(container, fullType)
    if not item then return nil, "quest_item_add_failed:" .. tostring(addReason) end
    local data = U().modData(item)
    if type(data) ~= "table" then
        U().call(container, "Remove", item)
        return nil, "quest_item_metadata_unavailable"
    end
    for key, value in pairs(metadata) do data[key] = value end
    return item
end

local function materializeQuestItem(group, contract)
    if contract.kind ~= "retrieve_item" then return true, "quest_item_not_required" end
    contract.progress.spawn = type(contract.progress.spawn) == "table" and contract.progress.spawn
        or { state = "pending", attempts = 0 }
    if contract.progress.spawn.state == "spawned" then return true, "quest_item_already_spawned" end
    if not SC.Factions or type(SC.Factions.resolveQuestContainer) ~= "function" then
        return false, "quest_container_resolver_unavailable"
    end
    local container, reason, resolvedLocator = SC.Factions.resolveQuestContainer(
        contract.container, contract.targetBounds, contract.target)
    if not container then return false, reason end
    if type(resolvedLocator) == "table" then contract.container = resolvedLocator end
    local existing = questItemInContainer(container, contract.id)
    if existing then
        contract.progress.spawn.state = "spawned"
        return true, "quest_item_already_present"
    end
    local instanceId = contract.id .. ":objective:1"
    local item, reason = addPreparedItem(container, contract.questItem.type, {
        LF_QuestItem = true, LF_QuestId = contract.id, LF_QuestFactionId = group.id,
        LF_QuestInstanceId = instanceId,
    })
    if not item then return false, reason end
    contract.progress.spawn = {
        state = "spawned", hour = worldHour(), attempts = contract.progress.spawn.attempts,
        itemType = contract.questItem.type, instanceId = instanceId,
    }
    return true, "quest_item_spawned"
end

-- A lead reuses the same real-house search and loaded-container materializer.
-- It stocks ordinary loot. A slot receipt survives transfer and save, so
-- emptying the cupboard never restocks it.
local rumourSupplies = { "Base.CannedSardines", "Base.WaterBottle", "Base.Bandage" }

local function abandonRumourCache(cache, reason)
    cache.preparation = "pending"
    cache.houseId, cache.target, cache.targetBounds = nil, nil, nil
    cache.container, cache.location, cache.objective = nil, nil, nil
    cache.progress.spawn = nil
    targetSearchJobs[cache.id], targetRetryAt[cache.id] = nil, nil
    return false, reason
end

function Contracts.prepareRumourCache(group, cache, player, cacheClaims)
    cacheClaims = cacheClaims or {}
    local receipt = cache.progress.spawn
    if receipt and receipt.state == "spawned" then return true, "rumour_cache_seeded" end
    if receipt and receipt.state == "closed" then return false, "rumour_cache_lost" end
    local prepared, status = prepareQuestTarget(group, cache, player, cacheClaims)
    if not prepared then return false, status end
    if cacheClaims[cache.houseId] and not receipt then
        return abandonRumourCache(cache, "rumour_house_claimed")
    end
    local locator, bounds = cache.container, cache.targetBounds
    local container, reason = SC.Factions.resolveQuestContainer(locator, bounds, cache.target)
    if reason == "container_square_unloaded" then return false, reason end
    if not container or reason == "quest_container_relocated" then
        if receipt and #receipt.slots > 0 then
            receipt.state = "closed"
            return false, "rumour_cache_lost"
        end
        return abandonRumourCache(cache, reason or "rumour_container_missing")
    end
    local square = U().gridSquare(locator.x, locator.y, locator.z)
    local seen = select(1, U().call(square, "isSeen", 0))
    local room = select(1, U().call(square, "getRoom"))
    local definition = select(1, U().call(room, "getRoomDef"))
    local explored = select(1, U().call(definition, "isExplored"))
    local px, py = U().position(player)
    local playerInside = px and py and px >= bounds.x1 and px < bounds.x2 + 1
        and py >= bounds.y1 and py < bounds.y2 + 1
    if not square then return false, "container_square_unloaded" end
    if seen == true or explored == true or playerInside then
        if receipt and #receipt.slots > 0 then
            receipt.state = "spawned"
            return true, "rumour_cache_seeded"
        end
        return abandonRumourCache(cache, "rumour_house_seen")
    end
    receipt = receipt or { state = "pending", slots = {} }
    cache.progress.spawn = receipt
    local existing = {}
    if #receipt.slots < #rumourSupplies then
        for _, item in ipairs(U().inventoryItems(container,
            U().config("factionQuestInventoryScanLimit"))) do
            local data = existingModData(item)
            if type(data) == "table" and data.LF_RumourCacheId == cache.id
                and rumourSupplies[data.LF_RumourCacheSlot] == U().itemType(item) then
                existing[data.LF_RumourCacheSlot] = true
            end
        end
    end
    for index = #receipt.slots + 1, #rumourSupplies do
        if not existing[index] then
            local item, addReason = addPreparedItem(container, rumourSupplies[index], {
                LF_RumourCacheId = cache.id, LF_RumourCacheSlot = index,
            })
            if not item then return false, addReason end
        end
        receipt.slots[index] = true
    end
    receipt.state = "spawned"
    return true, "rumour_cache_seeded"
end

local function coordinate(value)
    return type(value) == "number" and value % 1 == 0
end

function Contracts.validateRumourCache(cache)
    if type(cache) ~= "table" or type(cache.id) ~= "string" or #cache.id > 128
        or cache.kind ~= "retrieve_item" or type(cache.progress) ~= "table"
        or type(cache.questItem) ~= "table" or cache.questItem.label ~= "supplies" then return false end
    if cache.preparation == "pending" or cache.preparation == "searching" then
        return cache.target == nil and cache.houseId == nil and cache.container == nil
            and cache.targetBounds == nil and cache.progress.spawn == nil
    end
    local target, locator, bounds, receipt =
        cache.target, cache.container, cache.targetBounds, cache.progress.spawn
    if cache.preparation ~= "ready" or type(cache.houseId) ~= "string"
        or type(target) ~= "table" or type(locator) ~= "table" or type(bounds) ~= "table"
        or not coordinate(target.x) or not coordinate(target.y) or target.z ~= 0
        or not coordinate(locator.x) or not coordinate(locator.y)
        or not coordinate(locator.z) or locator.z < 0 or locator.z > 2
        or not coordinate(locator.objectIndex) or locator.objectIndex < 0
        or type(locator.containerType) ~= "string"
        or not coordinate(bounds.x1) or not coordinate(bounds.x2)
        or not coordinate(bounds.y1) or not coordinate(bounds.y2)
        or target.x < bounds.x1 or target.x > bounds.x2
        or target.y < bounds.y1 or target.y > bounds.y2
        or locator.x < bounds.x1 or locator.x > bounds.x2
        or locator.y < bounds.y1 or locator.y > bounds.y2 then return false end
    if receipt == nil then return true end
    if type(receipt) ~= "table" or type(receipt.slots) ~= "table"
        or (receipt.state ~= "pending" and receipt.state ~= "spawned"
            and receipt.state ~= "closed") then return false end
    for index, delivered in pairs(receipt.slots) do
        if not coordinate(index) or index < 1 or index > #receipt.slots
            or index > #rumourSupplies or delivered ~= true then return false end
    end
    for index = 1, #receipt.slots do
        if receipt.slots[index] ~= true then return false end
    end
    return receipt.state == "pending" or #receipt.slots >= 1
end

local function validateRetrievalTarget(contract)
    if type(contract) ~= "table" or contract.kind ~= "retrieve_item" then
        return true, "retrieval_target_not_required"
    end
    if not SC.Factions or type(SC.Factions.resolveQuestContainer) ~= "function" then
        return false, "quest_container_resolver_unavailable"
    end
    local container, reason, resolvedLocator = SC.Factions.resolveQuestContainer(
        contract.container, contract.targetBounds, contract.target)
    if container ~= nil then
        if type(resolvedLocator) == "table" then contract.container = resolvedLocator end
        return true, reason or "quest_container_ready"
    end
    if reason == "container_square_unloaded" then
        return true, "quest_container_materialization_deferred"
    end
    if reason == "quest_container_missing" then
        contract.preparation = "pending"
        contract.target, contract.targetBounds, contract.houseId = nil, nil, nil
        contract.container, contract.location, contract.objective = nil, nil, nil
        targetSearchJobs[contract.id], targetRetryAt[contract.id] = nil, nil
        return false, "quest_target_changed_retry_offer"
    end
    return false, reason or "quest_container_unavailable"
end

local function markerPosition(group, contract)
    if (contract.kind == "local_threat" or contract.kind == "bandit_camp"
        or questKinds[contract.kind])
        and type(contract.target) == "table" then
        return contract.target
    end
    return group.house and group.house.anchor or { x = 0, y = 0, z = 0 }
end

local function ensureContractMarker(group, contract)
    if not contract or contract.status ~= "active" then return false, "contract_not_active" end
    local position = markerPosition(group, contract)
    contract.marker = type(contract.marker) == "table" and contract.marker or {
        text = "[LF Contract] " .. tostring(contract.title or "Household promise")
            .. " @ " .. tostring(math.floor(tonumber(position.x) or 0)) .. ", "
            .. tostring(math.floor(tonumber(position.y) or 0)),
        x = position.x, y = position.y, status = "active",
    }
    contract.marker.x, contract.marker.y, contract.marker.status =
        position.x, position.y, "active"
    if contract.marker.added == true
        and U().nowMs() < (tonumber(contract.marker.nextSyncAt) or 0) then
        return true, "world_map_symbol_recently_synced"
    end
    if SC.FactionLife and type(SC.FactionLife.addMapAnnotation) == "function" then
        local ok, result, detail = pcall(SC.FactionLife.addMapAnnotation,
            contract.marker.text, contract.marker.x, contract.marker.y,
            { 0.94, 0.42, 0.20, 1.0 })
        contract.marker.added = ok and result == true
        contract.marker.lastResult = ok and detail or tostring(result)
        contract.marker.nextSyncAt = U().nowMs() + 60000
        return contract.marker.added, contract.marker.lastResult
    end
    contract.marker.added, contract.marker.lastResult = false, "map_bridge_unavailable"
    return false, contract.marker.lastResult
end

local function closeContractMarker(contract, outcome)
    if not contract or type(contract.marker) ~= "table" then return true end
    contract.marker.status = tostring(outcome or "closed")
    local removed, reason = true, "world_map_symbol_absent"
    if SC.FactionLife and type(SC.FactionLife.removeMapAnnotation) == "function" then
        local ok, result, detail = pcall(SC.FactionLife.removeMapAnnotation,
            contract.marker.text, contract.marker.x, contract.marker.y)
        removed, reason = ok and result == true, ok and detail or tostring(result)
    end
    contract.marker.removed, contract.marker.lastResult = removed, reason
    return removed, reason
end

local function supplyRequirements(group)
    if type(group.request) == "table" and type(group.request.required) == "table" then
        return strictCopy(group.request.required, copyLimits.requirements,
            "$.factionContracts.offer.requirements")
    end
    local kind = group.shortageKind or "food"
    if kind == "water" then return { { category = "water", count = 3 } }
    elseif kind == "medicine" then return { {
        label = "clean bandages", count = 3,
        types = { "Base.Bandage", "Base.AlcoholBandage", "Base.RippedSheets" },
    } }
    elseif kind == "tools" then return { { type = "Base.Hammer", count = 1 } }
    elseif kind == "materials" then return { { type = "Base.Plank", count = 4 } }
    elseif kind == "ammunition" then return { { type = "Base.Bullets9mmBox", count = 1 } }
    end
    return { { category = "food", count = 5 } }, nil
end

-- A household asks for help only once the camp has really come for its
-- supplies: a collection must have ended, seen or unseen, since the camp
-- began squeezing this house.
local function extortingCamp(group)
    local terms = group.extortion
    local camp = group.archetype == "barricaded_household" and terms
        and terms.active == true and terms.lastOutcome ~= nil and groupFor(terms.campId) or nil
    if camp and camp.archetype == "bandit_camp" and camp.lifecycle ~= "destroyed"
        and camp.lifecycle ~= "dispersed" and camp.house and camp.house.anchor then return camp end
    return nil
end

-- The leader marks the camp on the player's map, as a tip-off does, so an
-- unfound camp stays a full week from the acceptance before it moves on.
-- The camp itself stays undiscovered until the player finds it.
local function keepMarkedCamp(contract)
    local camp = groupFor(contract.campId)
    if not camp or camp.archetype ~= "bandit_camp" then return false end
    local life = SC.FactionLife and type(SC.FactionLife.initialize) == "function"
        and SC.FactionLife.initialize(camp) or camp.life
    if type(life) ~= "table" then return false end
    local now = worldHour()
    if not ((tonumber(life.banditTipHour) or -math.huge) >= now) then life.banditTipHour = now end
    return true
end

local function campContractStatus(contract)
    local camp = groupFor(contract.campId)
    if not camp or camp.archetype ~= "bandit_camp" or camp.lifecycle == "dispersed" then
        return "dispersed"
    end
    return camp.lifecycle == "destroyed" and "destroyed" or "active"
end

local function chooseContractKind(group, serial, forcedKind)
    if contractKinds[forcedKind] then return forcedKind end
    local crisis = group.life and group.life.crisis and group.life.crisis.active or nil
    if crisis and crisis.kind == "illness" then return "medical" end
    if crisis and crisis.kind == "supply_collapse" then return "supply" end
    local order = { "supply", "medical", "retrieve_item", "clear_horde", "local_threat" }
    return order[(hash(group.id .. ":contract:" .. tostring(serial)) % #order) + 1]
end

local function chooseComplication(group, kind, serial, forced)
    if kind == "bandit_camp" then return "none" end
    if complicationValues[forced] then return forced end
    if questKinds[kind] then return "none" end
    local primary = personality(group).primary
    if primary == "Desperate" and (kind == "supply" or kind == "medical") then
        return "hidden_severity"
    end
    local eligible = { "none", "diverted_delivery", "rival_objection",
        "broken_reward", "private_dissent" }
    if highestTensionRelation(group) == nil then
        eligible = { "none", "broken_reward", "hidden_severity" }
    end
    return eligible[(hash(group.id .. ":complication:" .. tostring(serial)) % #eligible) + 1]
end

local function makeContract(group, forcedKind, forcedComplication)
    local social = group.social
    local serial = math.max(0,
        math.floor(tonumber(social.contract.sequence) or 0)) + 1
    local kind = chooseContractKind(group, serial, forcedKind)
    local complication = chooseComplication(group, kind, serial, forcedComplication)
    local contract = {
        id = group.id .. ":social:" .. tostring(serial), kind = kind,
        status = "offered", createdHour = worldHour(), revealed = false,
        complication = complication, hiddenSeverity = complication == "hidden_severity",
        reward = { barter = true, access = true, rumour = true,
            safeRest = kind ~= "local_threat" and kind ~= "clear_horde",
            futureRecruitConsideration = true },
        progress = {},
    }
    if kind == "supply" then
        contract.title = "Urgent supply delivery"
        local requirements, requirementsReason = supplyRequirements(group)
        if not requirements then return nil, requirementsReason end
        contract.requirements = requirements
        contract.resource = group.shortageKind or "food"
        contract.progress.delivered = false
    elseif kind == "medical" then
        local members = livingMembers(group)
        local crisis = group.life and group.life.crisis and group.life.crisis.active
        local target = crisis and crisis.kind == "illness" and memberByKey(group, crisis.target)
            or members[(hash(group.id .. ":patient:" .. tostring(serial))
                % math.max(1, #members)) + 1]
        contract.title = "Medical help"
        contract.targetMemberKey = target and target.key or nil
        contract.requirements = {
            { label = "clean bandages", count = 2,
                types = { "Base.Bandage", "Base.AlcoholBandage", "Base.RippedSheets" } },
            { label = "disinfectant", count = 1,
                types = { "Base.Disinfectant", "Base.AlcoholWipes" } },
        }
        contract.progress.delivered = false
    elseif kind == "bandit_camp" then
        local camp = extortingCamp(group)
        if not camp then return nil, "bandit_camp_unavailable" end
        local anchor = camp.house.anchor
        local offset = campMarkerOffsets[hash(contract.id) % #campMarkerOffsets + 1]
        local distance = group.standing == "Trusted" and 3 or 5
        contract.campId = camp.id
        contract.target = { x = anchor.x + offset[1] * distance,
            y = anchor.y + offset[2] * distance, z = anchor.z or 0 }
        contract.location = { address = "Near the marked position",
            coordinates = tostring(contract.target.x) .. ", " .. tostring(contract.target.y) }
        contract.title = "Deal with the camp"
        contract.narrative = "People from the camp have been taking our supplies. We know where they sleep."
        contract.objective = "End the threat from the bandit camp."
        contract.rewardChoices = strictCopy(campRewardBundles, copyLimits.contract,
            "$.factionContracts.offer.campRewards")
        if not contract.rewardChoices then return nil, "camp_reward_plan_unavailable" end
        contract.reward.rumour = false
        contract.preparation = "ready"
    elseif kind == "retrieve_item" then
        local item = questItems[(hash(contract.id .. ":item") % #questItems) + 1]
        contract.title = "Recover " .. item.label
        contract.narrative = "A resident left something irreplaceable in another house. "
            .. "Bring it back unopened."
        contract.questItem = { type = item.type, label = item.label }
        contract.rewardChoices = rewardChoices(contract.id)
        contract.preparation = "pending"
        contract.progress.recovered = false
        contract.progress.spawn = { state = "pending", attempts = 0 }
    elseif kind == "clear_horde" then
        local minimum = math.max(1, math.floor(U().config("factionQuestHordeMinSize")))
        local maximum = math.max(minimum, math.floor(U().config("factionQuestHordeMaxSize")))
        contract.title = "Break the nearby horde"
        contract.narrative = "A concentrated group of dead is cutting off the nearby houses. "
            .. "Thin it out before it drifts toward us."
        contract.rewardChoices = rewardChoices(contract.id)
        contract.preparation = "pending"
        contract.radius = U().config("factionContractThreatRadius")
        contract.horde = {
            state = "dormant", total = minimum + (hash(contract.id .. ":horde")
                % (maximum - minimum + 1)), spawned = 0, dead = 0,
        }
        contract.progress.kills = 0
        contract.progress.visited = false
    else
        contract.title = "Clear a local threat"
        contract.target = contractTarget(group, serial)
        contract.radius = U().config("factionContractThreatRadius")
        contract.requiredKills = 2 + (hash(contract.id) % 3)
        contract.progress.kills = 0
        contract.progress.visited = false
    end
    local relation = highestTensionRelation(group)
    if complication == "rival_objection" or complication == "private_dissent" then
        if relation then
            local rival, rivalReason = strictCopy(relation, copyLimits.relation,
                "$.factionContracts.offer.rival")
            if not rival then return nil, rivalReason end
            contract.rival = rival
        end
    end
    social.contract.sequence = serial
    return contract, nil
end

local function ensureOffer(group, forcedKind, forcedComplication, bypassCooldown)
    local social = group.social
    if type(social) ~= "table" or type(social.contract) ~= "table" then
        social = Contracts.initialize(group)
    end
    if social.contract.active then return social.contract.active end
    local offer = social.contract.offer
    local crisis = group.life and group.life.crisis and group.life.crisis.active
    local crisisKind = crisis and (crisis.kind == "illness" and "medical"
        or crisis.kind == "supply_collapse" and "supply" or nil)
    if offer == nil and bypassCooldown ~= true and not crisisKind
        and worldHour() < (tonumber(social.contract.cooldownUntilHour) or 0) then
        return nil, "contract_cooldown"
    end
    local camp = extortingCamp(group)
    local priorityKind = crisisKind or (camp and "bandit_camp" or nil)
    local staleCampOffer = offer and offer.kind == "bandit_camp"
        and (not camp or offer.campId ~= camp.id)
    if forcedKind or forcedComplication or offer == nil or staleCampOffer
        or (priorityKind and offer.status == "offered" and (offer.kind ~= priorityKind
            or crisisKind == "medical" and offer.targetMemberKey ~= crisis.target)) then
        local candidate, candidateReason = makeContract(group,
            forcedKind or priorityKind, forcedComplication)
        if not candidate then return nil, candidateReason end
        offer = candidate
        social.contract.offer = offer
    end
    return offer, nil
end

function Contracts.initialize(group, preserveOffer)
    if type(group) ~= "table" then return nil, "faction_unavailable" end
    local social = type(group.social) == "table" and group.social or {}
    group.social = social
    social.schema = SOCIAL_SCHEMA
    social.access = type(social.access) == "table" and social.access or {
        state = "threshold", reason = "not_invited", invitedUntilHour = 0,
        hostMemberKey = nil, objectorMemberKey = nil, safeRest = false,
    }
    local rest = social.access.safeRestUntilHour
    if rest ~= nil and (social.access.state ~= "guest" or not SC.StableValue.isFinite(rest)
        or worldHour() > rest) then
        social.access.safeRest, social.access.safeRestUntilHour = false, nil
    end
    social.contract = type(social.contract) == "table" and social.contract or {
        sequence = 0, offer = nil, active = nil, history = {}, cooldownUntilHour = 0,
    }
    social.contract.history = type(social.contract.history) == "table"
        and social.contract.history or {}
    social.memories = type(social.memories) == "table" and social.memories or {}
    social.promises = type(social.promises) == "table" and social.promises or {}
    social.dialogue = type(social.dialogue) == "table" and social.dialogue or {
        lastTopic = nil, lastResponse = nil, lastSpeakerKey = nil,
    }
    social.trade = type(social.trade) == "table" and social.trade or {
        favor = 0, debt = 0, completedContracts = 0, brokenPromises = 0,
    }
    social.notifications = type(social.notifications) == "table" and social.notifications or {}
    social.notificationFlags = type(social.notificationFlags) == "table"
        and social.notificationFlags or {}
    social.notificationFlagOrder = type(social.notificationFlagOrder) == "table"
        and social.notificationFlagOrder or {}
    social.notificationSerial = math.max(0, math.floor(tonumber(social.notificationSerial) or 0))
    social.privateContact = type(social.privateContact) == "table"
        and social.privateContact or nil
    local offerReason
    local contract = social.contract
    local cooldownComplete = worldHour()
        >= (tonumber(contract.cooldownUntilHour) or 0)
    local crisis = group.life and group.life.crisis and group.life.crisis.active
    if preserveOffer ~= true and group.lifecycle ~= "destroyed" and group.lifecycle ~= "departed"
        and #livingMembers(group) > 0
        and (contract.active ~= nil or contract.offer ~= nil or cooldownComplete
            or crisis and crisis.kind == "illness") then
        local ignored
        ignored, offerReason = ensureOffer(group)
    end
    return social, offerReason
end

local function canTalk(group, player, forced)
    if group.lifecycle == "departed" then return false, "faction_unavailable" end
    if forced == true then return true, nil end
    if group.standing == "Hostile" or group.lifecycle == "hostile" then
        return false, "faction_hostile"
    end
    if SC.FactionLife and type(SC.FactionLife.canTalk) == "function" then
        return SC.FactionLife.canTalk(group, player)
    end
    return false, "representative_unavailable"
end

function Contracts.canTalk(groupOrId, player)
    local group = groupFor(groupOrId)
    if not group then return false, "faction_unavailable" end
    return canTalk(group, player, false)
end

local function rememberDialogue(group, topic, response, speakerKey, private)
    local dialogue = group.social.dialogue
    dialogue.lastTopic, dialogue.lastResponse = topic, tostring(response or "")
    dialogue.lastSpeakerKey, dialogue.lastHour = speakerKey, worldHour()
    dialogue.private = private == true
    addMemory(group, private and "private_conversation" or "conversation",
        topic .. ": " .. tostring(response or ""), speakerKey)
end

local function toneFor(group, actor)
    local primary = personality(group).primary
    local fallback = tones[primary] or "Straight answer:"
    if actor and SC.Dialogue and type(SC.Dialogue.choose) == "function" then
        local line = SC.Dialogue.choose(actor, "faction.tone." .. tostring(primary),
            nil, nil, { fallback = fallback })
        if type(line) == "string" and line ~= "" then return line end
    end
    return fallback
end

local function visibleOfferText(group, offer)
    if offer.hiddenSeverity and group.standing ~= "Trusted" and offer.status == "offered" then
        return "We need a few things. It is better if we do not discuss the details out here."
    end
    if offer.kind == "supply" then
        return "Our " .. tostring(offer.resource or "supply")
            .. " stock is failing. We need a delivery before it becomes a disaster."
    elseif offer.kind == "medical" then
        local patient = memberName(memberByKey(group, offer.targetMemberKey))
        return patient .. " is ill. We need clean bandages and disinfectant."
    elseif offer.kind == "retrieve_item" then
        if not questTargetReady(offer) then return "We have a job, but we are still confirming the house." end
        return tostring(offer.narrative) .. " " .. tostring(offer.objective) .. " Location: "
            .. tostring(offer.location and offer.location.address or "marked on the map") .. "."
    elseif offer.kind == "bandit_camp" then
        local record = recordForMember(representative(group))
        local fallback = "People from a nearby camp have been taking our supplies. We can show you where they are."
        if record and record.actor and SC.Dialogue and SC.Dialogue.choose then
            return SC.Dialogue.choose(record.actor, "faction.extortion.offer", nil, nil,
                { fallback = fallback }) or fallback
        end
        return fallback
    elseif offer.kind == "clear_horde" then
        if not questTargetReady(offer) then return "We heard about a horde, but we are still confirming where it is." end
        return tostring(offer.narrative) .. " " .. tostring(offer.objective) .. " Location: "
            .. tostring(offer.location and offer.location.address or "marked on the map") .. "."
    end
    return "There is a dangerous pocket of dead near " .. tostring(offer.target.x)
        .. ", " .. tostring(offer.target.y) .. ". We need someone to make it safe."
end

function Contracts.tradePolicy(groupOrId)
    local group = groupFor(groupOrId)
    if not group then return nil, "faction_unavailable" end
    local social = Contracts.initialize(group)
    local primary = personality(group).primary
    local markup = group.standing == "Trusted" and 1.0
        or group.standing == "Tolerated" and 1.2 or 1.4
    if primary == "Generous" then markup = markup - 0.08
    elseif primary == "Isolationist" then markup = markup + 0.15
    elseif primary == "Desperate" then markup = markup + 0.1
    elseif primary == "Resourceful" then markup = markup - 0.04 end
    markup = clamp(markup - math.min(0.15, (tonumber(social.trade.favor) or 0) / 200), 1, 1.65)
    local refused, refusedReasons, reasons = {}, {}, {}
    local levels = group.life and group.life.resources and group.life.resources.levels or {}
    for category, level in pairs(levels or {}) do
        if level == "Critical" then
            refused[category] = true
            refusedReasons[category] = "critical household stock"
        end
    end
    if primary == "Militarized" then
        refused.ammunition, refused.weapon = true, true
        refusedReasons.ammunition, refusedReasons.weapon =
            "militarized household reserve", "militarized household reserve"
    end
    local crisis = group.life and group.life.crisis and group.life.crisis.active or nil
    if crisis and crisis.kind == "illness" then
        refused.medicine = true
        refusedReasons.medicine = "active illness"
    end
    for category, _ in pairs(refused) do reasons[#reasons + 1] = category end
    table.sort(reasons)
    return {
        markup = markup, refused = refused, refusedReasons = refusedReasons,
        refusalText = #reasons > 0 and table.concat(reasons, ", ") or "none",
        counterOffers = true,
    }
end

local function membersResponse(group)
    local relation = highestTensionRelation(group)
    if relation and (tonumber(relation.tension) or 0) >= 45 then
        return relationNames(group, relation) .. " do not agree about recent decisions."
    end
    local names = {}
    for _, member in ipairs(livingMembers(group)) do names[#names + 1] = memberName(member) end
    return "We are " .. table.concat(names, ", ") .. ". We make decisions as a household."
end

local function dangerResponse(group, offer)
    if offer and (offer.kind == "local_threat" or offer.kind == "clear_horde"
        or offer.kind == "bandit_camp") then
        return visibleOfferText(group, offer)
    end
    local crisis = group.life and group.life.crisis and group.life.crisis.active or nil
    if crisis then return "Our immediate danger is the " .. tostring(crisis.kind)
        .. " inside this house." end
    local sighting = SC.FactionRumours and SC.FactionRumours.recentSighting(group, worldHour())
    if sighting then
        return U().text("UI_SC_Faction_HordeSeen",
            "We saw at least " .. tostring(sighting.count) .. " walkers near the house.",
            sighting.count)
    end
    return "Nothing specific. That does not mean the roads are safe."
end

function Contracts.talk(groupOrId, player, topic, forced)
    local group = groupFor(groupOrId)
    if not group then return false, "faction_unavailable" end
    local ready, reason = canTalk(group, player, forced)
    if not ready then return false, reason end
    local social = Contracts.initialize(group)
    topic = tostring(topic or "status")
    local offer, offerReason = ensureOffer(group)
    if not offer and (offerReason ~= "contract_cooldown" or topic == "needs") then
        if offerReason == "contract_cooldown" then return false, offerReason end
        return false, "contract_offer_copy_failed:" .. tostring(offerReason)
    end
    local speaker = representative(group)
    local speakerKey = speaker and speaker.key or nil
    local response
    if topic == "needs" then
        if questKinds[offer.kind] and not questTargetReady(offer) then
            prepareQuestTarget(group, offer, player)
        end
        offer.revealed = true
        response = visibleOfferText(group, offer)
    elseif topic == "members" then response = membersResponse(group)
    elseif topic == "trade" then
        local policy = Contracts.tradePolicy(group)
        response = "Current markup is " .. tostring(math.floor(policy.markup * 100 + 0.5))
            .. "%. Reserved categories: " .. policy.refusalText .. "."
    elseif topic == "danger" then response = dangerResponse(group, offer)
    elseif topic == "rumours" then
        local shared, detail = false, "rumour_unavailable"
        if SC.FactionLife and type(SC.FactionLife.shareRumour) == "function" then
            shared, detail = SC.FactionLife.shareRumour(group, player, forced == true)
        end
        if shared then
            response = U().text("UI_SC_Faction_RumourMarked",
                "I marked it on your map. " .. tostring(detail) .. ".", detail)
        elseif detail == "rumour_search_pending" then
            response = U().text("UI_SC_Faction_RumourChecking", "Give me a minute to think.")
        else
            response = U().text("UI_SC_Faction_RumourNone", "I don't have a lead right now.")
        end
    elseif topic == "access" then
        local record = recordForMember(memberByKey(group, speakerKey))
        if record and record.actor and SC.Dialogue and type(SC.Dialogue.choose) == "function" then
            response = SC.Dialogue.choose(record.actor, "faction.access", nil, nil,
                { fallback = "Ask clearly and keep your weapon lowered. The household will decide." })
        else
            response = "Ask clearly and keep your weapon lowered. The household will decide."
        end
    elseif topic == "private" then
        local contact = social.privateContact
        if not contact or contact.available ~= true then return false, "no_private_contact" end
        contact.available, contact.delivered, contact.deliveredHour = false, true, worldHour()
        speakerKey = contact.memberKey
        response = contact.message
    elseif topic == "status" then
        local mourning = group.life and group.life.mourning or nil
        local record = recordForMember(memberByKey(group, speakerKey))
        local actor = record and record.actor or nil
        if mourning and worldHour() < (tonumber(mourning.untilHour) or 0) then
            local subject = tostring(mourning.subjectName or "someone from this house")
            response = SC.Dialogue and type(SC.Dialogue.choose) == "function"
                and SC.Dialogue.choose(actor, "faction.status.mourning", nil, { subject },
                    { fallback = "We lost %1. We are keeping watch, but give us time to grieve." })
                or ("We lost " .. subject .. ". We are keeping watch, but give us time to grieve.")
        else
            local standingKey = string.lower(tostring(group.standing or "wary"))
            local supplyKey = string.lower(tostring(group.life
                and group.life.resources and group.life.resources.level or "unknown"))
            local standing = ({ trusted = "on good terms with you",
                tolerated = "willing to deal with you",
                wary = "wary of you", hostile = "hostile to you" })[standingKey]
                or "wary of you"
            local supplies = ({ stable = "steady", low = "low",
                critical = "critical", unknown = "uncertain" })[supplyKey]
                or "uncertain"
            response = SC.Dialogue and type(SC.Dialogue.choose) == "function"
                and SC.Dialogue.choose(actor, "faction.status.normal", nil,
                    { standing, supplies }, { fallback = "We are %1. Supplies are %2." })
                or ("We are " .. standing .. ". Supplies are " .. supplies .. ".")
        end
    else return false, "unknown_conversation_topic" end
    local record = recordForMember(memberByKey(group, speakerKey))
    response = toneFor(group, record and record.actor or nil) .. " " .. response
    rememberDialogue(group, topic, response, speakerKey, topic == "private")
    local spoke = record and record.actor and U().say(record.actor, response) == true
    return true, response, spoke, response
end

function Contracts.accept(groupOrId, player, forced)
    local group = groupFor(groupOrId)
    if not group then return false, "faction_unavailable" end
    local ready, reason = canTalk(group, player, forced)
    if not ready then return false, reason end
    local social = Contracts.initialize(group)
    if social.contract.active then return false, "one_contract_already_active" end
    local offer, offerReason = ensureOffer(group)
    if not offer then
        if offerReason == "contract_cooldown" then return false, offerReason end
        return false, "contract_offer_copy_failed:" .. tostring(offerReason)
    end
    if not offer.revealed and forced ~= true then return false, "ask_about_need_first" end
    if offer.kind == "bandit_camp" and campContractStatus(offer) ~= "active" then
        return false, "bandit_camp_unavailable"
    end
    if questKinds[offer.kind] and not questTargetReady(offer) then
        local prepared, preparedReason = prepareQuestTarget(group, offer, player)
        if not prepared then return false, preparedReason end
    end
    local validTarget, targetReason = validateRetrievalTarget(offer)
    if not validTarget then return false, targetReason end
    local activeOffer, activeCopyReason = strictCopy(offer, copyLimits.contract,
        "$.factionContracts.active")
    if not activeOffer then
        return false, "contract_accept_copy_failed:" .. tostring(activeCopyReason)
    end
    if questKinds[activeOffer.kind] then
        if not SC.Trade or type(SC.Trade.prepareQuestRewards) ~= "function" then
            return false, "quest_reward_service_unavailable"
        end
        local rewardsReady, rewardReason = SC.Trade.prepareQuestRewards(group, activeOffer)
        if not rewardsReady then return false, rewardReason end
    end
    social.contract.offer = nil
    social.contract.active = activeOffer
    offer = activeOffer
    offer.status, offer.acceptedHour = "active", worldHour()
    if offer.kind == "bandit_camp" then
        keepMarkedCamp(offer)
    else
        offer.deadlineHour = offer.acceptedHour
            + (U().config("factionContractDeadlineHours"))
    end
    addPromise(group, offer, "active")
    addMemory(group, "promise_made", offer.kind, nil)
    ensureContractMarker(group, offer)
    if offer.kind == "retrieve_item" then
        local spawned, spawnReason = materializeQuestItem(group, offer)
        offer.progress.spawn.lastResult = spawnReason
        if not spawned then offer.progress.spawn.attempts =
            (tonumber(offer.progress.spawn.attempts) or 0) + 1 end
    end
    notify(group, player, "accepted", "Contract accepted: " .. tostring(offer.title) .. ".",
        offer.id .. ":accepted")
    if offer.complication == "private_dissent" then
        local relation = offer.rival or highestTensionRelation(group)
        local memberKey = relation and relation.right
            or livingMembers(group)[2] and livingMembers(group)[2].key or nil
        if memberKey then
            social.privateContact = {
                available = true, delivered = false, memberKey = memberKey,
                message = "Do not trust the deal exactly as it was presented. Someone here disagrees.",
                contractId = offer.id,
            }
        end
    end
    return true, offer.kind .. "_contract_accepted"
end

local function beginThreatScan(contract)
    local radius = math.max(1, math.floor(tonumber(contract.radius) or 12))
    local state = {
        x = tonumber(contract.target and contract.target.x),
        y = tonumber(contract.target and contract.target.y),
        z = tonumber(contract.target and contract.target.z) or 0,
        radius = radius, cursor = 0, total = 0, loaded = 0,
        unavailable = 0, crowded = 0, threats = 0, visited = {},
    }
    for dx = -radius, radius do
        for dy = -radius, radius do
            if dx * dx + dy * dy <= radius * radius then state.total = state.total + 1 end
        end
    end
    threatScanStates[contract.id] = state
    return state
end

local function threatScanMatches(state, contract)
    local target = contract and contract.target or nil
    return type(state) == "table" and type(target) == "table"
        and state.x == tonumber(target.x) and state.y == tonumber(target.y)
        and state.z == (tonumber(target.z) or 0)
        and state.radius == math.max(1, math.floor(tonumber(contract.radius) or 12))
end

local function publishThreatScan(contract, state)
    local finished = state.cursor >= state.total
    local complete = finished and state.unavailable == 0 and state.crowded == 0
    if finished and not state.completedAt then state.completedAt = U().nowMs() end
    contract.progress.lastScanCount = state.threats
    contract.progress.loadedSquares = state.loaded
    contract.progress.scanTotalSquares = state.total
    contract.progress.scanUnavailableSquares = state.unavailable
    contract.progress.scanCrowdedSquares = state.crowded
    contract.progress.scanComplete = complete
    contract.progress.scanFinished = finished
    contract.progress.lastScanHour = finished and worldHour()
        or contract.progress.lastScanHour
    return state.threats, state.loaded, complete, finished,
        state.unavailable, state.crowded
end

local function threatsNear(contract)
    if type(contract) ~= "table" or type(contract.target) ~= "table" then
        return 0, 0, false, false, 1, 0
    end
    local state = threatScanStates[contract.id]
    local now = U().nowMs()
    if not threatScanMatches(state, contract)
        or (state.completedAt and now - state.completedAt > 5000) then
        state = beginThreatScan(contract)
    elseif state.completedAt then
        return publishThreatScan(contract, state)
    end

    local processed, footprintIndex, budget = 0, 0, 625
    for dx = -state.radius, state.radius do
        for dy = -state.radius, state.radius do
            if dx * dx + dy * dy <= state.radius * state.radius then
                footprintIndex = footprintIndex + 1
                if footprintIndex > state.cursor and processed < budget then
                    processed, state.cursor = processed + 1, footprintIndex
                    local square = U().gridSquare(state.x + dx, state.y + dy, state.z)
                    if square == nil then
                        state.unavailable = state.unavailable + 1
                    else
                        state.loaded = state.loaded + 1
                        local objects, objectsOk = U().call(square, "getMovingObjects")
                        if not objectsOk or objects == nil then
                            state.unavailable = state.unavailable + 1
                        else
                            local count = U().listSize(objects)
                            if count > 24 then state.crowded = state.crowded + 1 end
                            for index = 0, math.min(count, 24) - 1 do
                                local value = U().listGet(objects, index)
                                if value ~= nil and U().isZombie(value)
                                    and not U().isDead(value) and not state.visited[value] then
                                    state.visited[value] = true
                                    state.threats = state.threats + 1
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    return publishThreatScan(contract, state)
end

local function deadlineProgress(contract)
    if not contract or contract.status ~= "active" or contract.kind == "bandit_camp" then return nil end
    local remaining = (tonumber(contract.deadlineHour) or worldHour()) - worldHour()
    local urgency = remaining <= 0 and "expired" or remaining <= 3 and "critical"
        or remaining <= 12 and "due_soon" or "normal"
    return math.max(0, remaining), urgency
end

function Contracts.progress(groupOrId, player, scanThreat)
    local group = groupFor(groupOrId)
    if not group then return nil, "faction_unavailable" end
    local social = Contracts.initialize(group)
    local contract = social.contract.active or social.contract.offer
    if not contract then return nil, "contract_unavailable" end
    local marker, markerReason = strictCopy(contract.marker, copyLimits.marker,
        "$.factionContracts.progress.marker")
    if markerReason ~= nil then
        return nil, "contract_progress_copy_failed:" .. tostring(markerReason)
    end
    local result = {
        id = contract.id, kind = contract.kind, status = contract.status,
        ready = false, requirements = {}, marker = marker,
    }
    result.hoursRemaining, result.urgency = deadlineProgress(contract)
    if contract.kind == "retrieve_item" then
        if player == nil then player = localPlayer() end
        local count, reason = 0, "player_inventory_unavailable"
        if player and SC.Trade and type(SC.Trade.questItemProgress) == "function" then
            count, reason = SC.Trade.questItemProgress(player, contract.id)
        end
        result.questItemCount = tonumber(count) or 0
        result.questItemLabel = contract.questItem and contract.questItem.label or "quest item"
        result.ready = contract.status == "active" and result.questItemCount >= 1
        result.reason = (not result.ready)
            and (reason or "quest_item_not_recovered") or nil
        result.location = contract.location
        result.objective = contract.objective
        return result
    elseif contract.kind == "clear_horde" then
        local horde = contract.horde or {}
        result.kills = tonumber(horde.dead) or tonumber(contract.progress.kills) or 0
        result.requiredKills = tonumber(horde.spawned) > 0 and tonumber(horde.spawned)
            or tonumber(horde.total) or 0
        result.hordeState = horde.state or "dormant"
        result.ready = contract.status == "active" and horde.state == "cleared"
        result.location = contract.location
        result.objective = contract.objective
        return result
    elseif contract.kind == "bandit_camp" then
        result.campState = campContractStatus(contract)
        result.ready = contract.status == "active" and result.campState == "destroyed"
        result.reason = not result.ready and "bandit_camp_" .. result.campState or nil
        result.location, result.objective = contract.location, contract.objective
        return result
    end
    if contract.kind == "local_threat" then
        result.kills = tonumber(contract.progress and contract.progress.kills) or 0
        result.requiredKills = tonumber(contract.requiredKills) or 0
        result.remainingThreats = tonumber(contract.progress and contract.progress.lastScanCount)
        result.loadedSquares = tonumber(contract.progress and contract.progress.loadedSquares) or 0
        result.minimumLoadedSquares = U().config("factionContractThreatMinLoadedSquares")
        if scanThreat == true and player and U().distance(player, contract.target)
            <= math.min(12, tonumber(contract.radius) or 18) then
            result.remainingThreats, result.loadedSquares, result.scanComplete,
                result.scanFinished, result.unavailableSquares, result.crowdedSquares =
                threatsNear(contract)
        end
        result.scanComplete = result.scanComplete == true
            or contract.progress.scanComplete == true
        result.scanFinished = result.scanFinished == true
            or contract.progress.scanFinished == true
        result.unavailableSquares = result.unavailableSquares
            or tonumber(contract.progress.scanUnavailableSquares) or 0
        result.crowdedSquares = result.crowdedSquares
            or tonumber(contract.progress.scanCrowdedSquares) or 0
        result.areaLoaded = result.scanComplete
        result.ready = contract.status == "active" and result.scanComplete
            and result.kills >= result.requiredKills and result.remainingThreats == 0
        return result
    end
    if player == nil then player = localPlayer() end
    if player and SC.Trade and type(SC.Trade.previewRequirements) == "function" then
        local rows, ready, reason = SC.Trade.previewRequirements(player,
            contract.requirements, false)
        result.requirements, result.ready, result.reason = rows or {}, ready == true, reason
    else
        for index, requirement in ipairs(contract.requirements or {}) do
            result.requirements[index] = {
                index = index, label = requirement.label or requirement.type
                    or requirement.category or "item",
                required = tonumber(requirement.count) or 0, available = 0,
                remaining = tonumber(requirement.count) or 0, ready = false,
            }
        end
        result.reason = "player_inventory_unavailable"
    end
    return result
end

local function resolveLifeCrisis(group, contract)
    if not SC.FactionLife or not SC.FactionLife.resolveCrisis then return end
    local crisis = group.life and group.life.crisis and group.life.crisis.active
    if not crisis then return end
    if contract.kind == "medical" and crisis.kind == "illness"
        and contract.targetMemberKey == crisis.target then
        SC.FactionLife.resolveCrisis(group, "player_help", "illness")
    elseif contract.kind == "supply" and crisis.kind == "supply_collapse" then
        SC.FactionLife.resolveCrisis(group, "player_help", "supply_collapse")
    end
end

local function completionOutcome(contract)
    if contract and contract.rewardWaived == true then return "camp_reward_waived" end
    local complication = contract and contract.complication
    return complication == "diverted_delivery" and "part_of_delivery_diverted"
        or complication == "rival_objection" and "invitation_contested"
        or complication == "broken_reward" and "promised_payment_unavailable"
        or "agreement_honored"
end

local function historyCopy(contract, status, hourKey, hour, outcome, path)
    local staged, sourceReason = strictCopy(contract, copyLimits.contract, path)
    if sourceReason ~= nil then return nil, sourceReason end
    staged.status = status
    staged[hourKey] = hour
    staged.outcome = outcome
    return strictCopy(staged, copyLimits.contract, path)
end

local function completeContract(group, contract, forced)
    local social = group.social
    local complication = contract.complication
    local outcome = completionOutcome(contract)
    local completedHour = worldHour()
    local historyRow, historyReason = historyCopy(contract, "completed", "completedHour",
        completedHour, outcome, "$.factionContracts.history.completed")
    if not historyRow then
        return false, "contract_history_copy_failed:" .. tostring(historyReason)
    end
    contract.status, contract.completedHour, contract.outcome =
        "completed", completedHour, outcome
    if complication == "diverted_delivery" then
        local relation = highestTensionRelation(group)
        if relation then relation.tension = clamp((relation.tension or 0) + 15, 0, 100) end
        addMemory(group, "delivery_diverted", "A resident hid part of the delivery.",
            relation and relation.right or nil)
    elseif complication == "rival_objection" then
        local relation = contract.rival or highestTensionRelation(group)
        social.access.state, social.access.reason = "contested", "resident_objected"
        social.access.hostMemberKey = representative(group) and representative(group).key or nil
        social.access.objectorMemberKey = relation and relation.right or nil
        social.access.invitedUntilHour = worldHour()
            + (U().config("factionGuestAccessHours"))
        addMemory(group, "access_contested", relationNames(group, relation),
            social.access.objectorMemberKey)
    elseif complication == "broken_reward" then
        social.trade.debt = clamp((social.trade.debt or 0) + 25, 0, 200)
        addMemory(group, "reward_unpaid", "The household could not honor its full promise.")
    end
    if complication ~= "rival_objection" then
        social.access.state, social.access.reason = "guest", "contract_completed"
        social.access.hostMemberKey = representative(group) and representative(group).key or nil
        social.access.objectorMemberKey = nil
        social.access.invitedUntilHour = worldHour()
            + (U().config("factionGuestAccessHours"))
        social.access.safeRest, social.access.safeRestUntilHour = contract.reward.safeRest == true, nil
    end
    social.trade.completedContracts = (tonumber(social.trade.completedContracts) or 0) + 1
    social.trade.favor = clamp((social.trade.favor or 0) + 20, 0, 100)
    social.trade.futureRecruitConsideration = contract.reward.futureRecruitConsideration == true
    social.trade.futureRecruitCandidate = social.trade.completedContracts >= 2
    group.barterUnlocked = true
    if type(group.request) == "table" and group.request.status == "available" then
        group.request.status, group.request.rewardReserved = "superseded", false
    end
    if SC.Factions and type(SC.Factions.adjustStanding) == "function" then
        pcall(SC.Factions.adjustStanding, group.id, complication == "broken_reward" and 18 or 28,
            "social_contract_completed")
    end
    resolveLifeCrisis(group, contract)
    addMemory(group, "contract_completed", contract.kind)
    closeContractMarker(contract, "completed")
    notify(group, nil, "completed", "Contract completed: " .. tostring(contract.title) .. ".",
        contract.id .. ":completed")
    for index = #(social.promises or {}), 1, -1 do
        if social.promises[index].id == contract.id and social.promises[index].status == "active" then
            social.promises[index].status = "kept"
            social.promises[index].resolvedHour = worldHour()
            break
        end
    end
    appendBounded(social.contract.history, historyRow,
        clampLimit(U().config("factionContractHistoryLimit")))
    threatScanStates[contract.id] = nil
    social.contract.active = nil
    social.contract.cooldownUntilHour = worldHour()
        + (U().config("factionContractCooldownHours"))
    if contract.reward.rumour and SC.FactionLife and type(SC.FactionLife.shareRumour) == "function"
        and forced ~= true then
        local player = localPlayer()
        if player then pcall(SC.FactionLife.shareRumour, group, player, false) end
    end
    return true, contract.outcome
end

local function creditHouseholdRescue(group)
    if SC.FactionWorld and SC.FactionWorld.notePlayerAction then
        pcall(SC.FactionWorld.notePlayerAction, group.id, "rescue")
    end
    local record = recordForMember(representative(group))
    if record and record.actor and SC.Dialogue and SC.Dialogue.say then
        SC.Dialogue.say(record.actor, "faction.extortion.thanks", nil, nil,
            { fallback = "We can sleep upstairs again. Thank you for that." })
    end
end

function Contracts.chooseReward(groupOrId, player, choiceIndex, forced)
    local group = groupFor(groupOrId)
    if not group then return false, "faction_unavailable" end
    local social = Contracts.initialize(group)
    local contract = social.contract.active
    local campContract = contract and contract.kind == "bandit_camp"
    if not contract or not (questKinds[contract.kind] or campContract) then return false, "quest_unavailable" end
    choiceIndex = math.floor(tonumber(choiceIndex) or 0)
    if choiceIndex < 1 or choiceIndex > 2 then return false, "select_quest_reward" end
    if forced == true and not campContract then
        if contract.kind == "retrieve_item" then contract.progress.recovered = true
        else
            contract.horde.state, contract.horde.dead = "cleared", contract.horde.total
            contract.progress.kills = contract.horde.total
        end
        if SC.Trade and type(SC.Trade.releaseQuestRewards) == "function" then
            SC.Trade.releaseQuestRewards(group, contract)
        end
        return completeContract(group, contract, true)
    end
    local ready, reason = canTalk(group, player, false)
    if not ready then return false, reason end
    local progress, progressReason = Contracts.progress(group, player, false)
    if not progress or progress.ready ~= true then
        return false, progressReason or progress and progress.reason or "quest_objective_incomplete"
    end
    local payout = SC.Trade and SC.Trade[campContract and "completeCampReward" or "completeQuest"]
    if type(payout) ~= "function" then return false, "quest_reward_service_unavailable" end
    local completed, completeReason = payout(group, player, contract, choiceIndex, function()
        contract.selectedReward = choiceIndex
        return completeContract(group, contract, false)
    end)
    if completed and campContract then creditHouseholdRescue(group) end
    return completed, completeReason
end

function Contracts.fulfill(groupOrId, player, forced)
    local group = groupFor(groupOrId)
    if not group then return false, "faction_unavailable" end
    local social = Contracts.initialize(group)
    local contract = social.contract.active
    if not contract then return false, "no_active_contract" end
    local ignoredHistory, contractCopyReason = historyCopy(contract, "completed",
        "completedHour", worldHour(), completionOutcome(contract),
        "$.factionContracts.history.completed")
    if not ignoredHistory then
        return false, "contract_fulfill_copy_failed:" .. tostring(contractCopyReason)
    end
    if questKinds[contract.kind] or contract.kind == "bandit_camp" then
        if forced == true then return Contracts.chooseReward(group, player, 1, true) end
        local ready, reason = canTalk(group, player, false)
        if not ready then return false, reason end
        local progress, progressReason = Contracts.progress(group, player, false)
        if not progress or progress.ready ~= true then
            return false, progressReason or progress and progress.reason
                or "quest_objective_incomplete"
        end
        return false, "reward_choice_required"
    end
    if forced ~= true then
        local ready, reason = canTalk(group, player, false)
        if contract.kind ~= "local_threat" and not ready then return false, reason end
    end
    if forced ~= true and contract.kind ~= "local_threat" then
        if not SC.Trade or type(SC.Trade.deliverRequirements) ~= "function" then
            return false, "trade_unavailable"
        end
        local delivered, reason, receipt = SC.Trade.deliverRequirements(
            group, player, contract.requirements)
        if not delivered then return false, reason end
        contract.progress.delivered = true
        contract.progress.receipt = receipt
    elseif forced ~= true then
        if U().distance(player, contract.target) > math.min(12, contract.radius) then
            return false, "travel_to_reported_area"
        end
        contract.progress.visited = true
        local remaining, scanned, complete, finished, unavailable, crowded =
            threatsNear(contract)
        if not finished then return false, "reported_area_scan_pending" end
        if not complete then
            return false, "reported_area_not_fully_loaded:"
                .. tostring(unavailable) .. ":" .. tostring(crowded)
        end
        if remaining > 0 or (tonumber(contract.progress.kills) or 0) < contract.requiredKills then
            return false, "danger_remains:" .. tostring(remaining)
        end
    else
        if contract.kind == "local_threat" then
            contract.progress.visited = true
            contract.progress.kills = contract.requiredKills
        else contract.progress.delivered = true end
    end
    return completeContract(group, contract, forced)
end

function Contracts.declineOffer(groupOrId, player, forced)
    local group = groupFor(groupOrId)
    if not group then return false, "faction_unavailable" end
    local social = Contracts.initialize(group)
    local contract = social.contract.offer
    if not contract or contract.status ~= "offered" then
        return false, "no_contract_offer"
    end
    if forced ~= true then
        local ready, reason = canTalk(group, player, false)
        if not ready then return false, reason end
    end
    local declinedHour = worldHour()
    local historyRow, historyReason = historyCopy(contract, "declined", "declinedHour",
        declinedHour, "offer_declined", "$.factionContracts.history.declined")
    if not historyRow then
        return false, "contract_history_copy_failed:" .. tostring(historyReason)
    end
    contract.status, contract.declinedHour, contract.outcome =
        "declined", declinedHour, "offer_declined"
    closeContractMarker(contract, "declined")
    targetSearchJobs[contract.id], targetRetryAt[contract.id] = nil, nil
    appendBounded(social.contract.history, historyRow,
        clampLimit(U().config("factionContractHistoryLimit")))
    social.contract.offer = nil
    social.contract.cooldownUntilHour = declinedHour + math.min(6,
        U().config("factionContractCooldownHours"))
    return true, "offer_declined"
end

function Contracts.withdraw(groupOrId, player, forced)
    local group = groupFor(groupOrId)
    if not group then return false, "faction_unavailable" end
    local social = Contracts.initialize(group)
    local contract = social.contract.active
    if not contract then return false, "no_active_contract" end
    local campStatus = contract.kind == "bandit_camp" and campContractStatus(contract)
    if campStatus == "dispersed" then return Contracts.closeDispersedCamp(group, contract) end
    if forced ~= true then
        local ready, reason = canTalk(group, player, false)
        if not ready then return false, reason end
    end
    if campStatus == "destroyed" then
        local trade = SC.Trade
        if trade and trade.recoverPending then
            trade.recoverPending(player, U().config("tradeRecoveryPerPulse"))
        end
        if trade and trade.hasCampRewardRecovery and trade.hasCampRewardRecovery(group.id, contract.id) then
            return false, "trade_recovery_pending"
        end
        contract.rewardWaived = true
        local completed, reason = completeContract(group, contract, forced)
        if not completed then
            contract.rewardWaived = nil
            return false, reason
        end
        if trade and trade.releaseQuestRewards then trade.releaseQuestRewards(group, contract) end
        creditHouseholdRescue(group)
        return true, reason
    end
    local failedHour = worldHour()
    local historyRow, historyReason = historyCopy(contract, "failed", "failedHour",
        failedHour, "promise_withdrawn", "$.factionContracts.history.withdrawn")
    if not historyRow then
        return false, "contract_history_copy_failed:" .. tostring(historyReason)
    end
    contract.status, contract.failedHour, contract.outcome =
        "failed", failedHour, "promise_withdrawn"
    closeContractMarker(contract, "withdrawn")
    if questKinds[contract.kind] and SC.Trade
        and type(SC.Trade.releaseQuestRewards) == "function" then
        SC.Trade.releaseQuestRewards(group, contract)
    end
    appendBounded(social.contract.history, historyRow,
        clampLimit(U().config("factionContractHistoryLimit")))
    threatScanStates[contract.id] = nil
    social.contract.active = nil
    social.contract.cooldownUntilHour = worldHour()
        + (U().config("factionContractCooldownHours"))
    social.trade.brokenPromises = (tonumber(social.trade.brokenPromises) or 0) + 1
    social.access.state, social.access.reason = "denied", "promise_broken"
    addMemory(group, "promise_broken", contract.kind)
    notify(group, player, "withdrawn", "Promise withdrawn: " .. tostring(contract.title) .. ".",
        contract.id .. ":withdrawn")
    if SC.Factions then pcall(SC.Factions.adjustStanding, group.id, -12, "promise_broken") end
    return true, "promise_withdrawn"
end

-- Author invitations share the household's ordinary entry record. They do
-- not grant rest or extend the rest period earned through a contract.
function Contracts.inviteGuest(group, hours)
    local host = representative(group)
    local access = group.social and group.social.access
    local player = type(getSpecificPlayer) == "function" and getSpecificPlayer(0) or nil
    if not host or access and access.state == "contested"
        or player and U().call(player, "isAiming") == true then
        return false, "household_invite_unavailable"
    end
    local now = worldHour(true)
    if not SC.StableValue.isFinite(now) or now < 0 or now + hours <= now then
        return false, "api_unavailable"
    end
    access = Contracts.initialize(group, true).access
    local untilHour = now + hours
    local prior = access.state == "guest" and tonumber(access.invitedUntilHour) or nil
    if prior and prior >= untilHour then return true end
    if prior and prior >= now and access.safeRest == true then
        access.safeRestUntilHour = access.safeRestUntilHour or prior
    else
        access.safeRest, access.safeRestUntilHour = false, nil
    end
    access.state, access.reason = "guest", "invited"
    access.hostMemberKey, access.objectorMemberKey = host.key, nil
    access.invitedUntilHour = untilHour
    if not prior or prior < now then
        addMemory(group, "access_granted", "The visitor was invited inside.")
    end
    return true
end

function Contracts.requestAccess(groupOrId, player, forced)
    local group = groupFor(groupOrId)
    if not group then return false, "faction_unavailable" end
    local ready, reason = canTalk(group, player, forced)
    if not ready then return false, reason end
    local social = Contracts.initialize(group)
    local aiming, aimingOk = U().call(player, "isAiming")
    if forced ~= true and aimingOk and aiming == true then
        social.access.state, social.access.reason = "lower_weapon", "lower_weapon_required"
        addMemory(group, "weapon_demand", "The visitor was told to lower their weapon.")
        return false, "lower_weapon_required"
    end
    if social.access.state == "contested" then return false, "invitation_contested" end
    local completed = tonumber(social.trade.completedContracts) or 0
    local open = tonumber(personality(group).values.openness) or 50
    if forced == true or group.standing == "Trusted"
        or group.standing == "Tolerated" and completed >= 1
        or group.standing == "Tolerated" and open >= 70 then
        social.access.state, social.access.reason = "guest", "invited"
        social.access.hostMemberKey = representative(group) and representative(group).key or nil
        social.access.objectorMemberKey = nil
        social.access.invitedUntilHour = worldHour()
            + (U().config("factionGuestAccessHours"))
        social.access.safeRest, social.access.safeRestUntilHour = completed >= 1, nil
        addMemory(group, "access_granted", "The visitor was invited inside.")
        return true, "guest_access_granted"
    end
    social.access.state, social.access.reason = "denied", "trust_too_low"
    addMemory(group, "access_denied", "The visitor was kept outside.")
    return false, "trust_too_low"
end

function Contracts.resolveAccessDispute(groupOrId, player, choice, forced)
    local group = groupFor(groupOrId)
    if not group then return false, "faction_unavailable" end
    local ready, reason = canTalk(group, player, forced)
    if not ready then return false, reason end
    local social = Contracts.initialize(group)
    if social.access.state ~= "contested" then return false, "no_access_dispute" end
    if choice == "respect_boundary" then
        social.access.state, social.access.reason = "denied", "visitor_respected_objection"
        social.access.invitedUntilHour, social.access.safeRest = 0, false
        social.trade.favor = clamp((social.trade.favor or 0) + 5, 0, 100)
        addMemory(group, "objection_respected", "The visitor stayed outside.")
        return true, "boundary_respected"
    end
    if choice == "appeal" and (group.standing == "Trusted"
        or (tonumber(social.trade.completedContracts) or 0) >= 2 or forced == true) then
        social.access.state, social.access.reason = "guest", "household_overruled_objection"
        social.access.safeRest, social.access.safeRestUntilHour = true, nil
        addMemory(group, "objection_overruled", "The household honored the invitation.")
        return true, "guest_access_granted"
    end
    social.access.state, social.access.reason = "denied", "appeal_rejected"
    social.access.invitedUntilHour, social.access.safeRest = 0, false
    addMemory(group, "appeal_rejected", "The household sided with the objector.")
    return false, "appeal_rejected"
end

local function isMilliGuest(group)
    return type(group.oddball) == "table"
        and group.oddball.id == "milli_tea_and_trouble"
end

local function oddballGuestAccess(group)
    return isMilliGuest(group) and group.oddball.guestAccess == true
        and (group.standing == "Tolerated" or group.standing == "Trusted")
        and group.lifecycle ~= "hostile"
        and group.lifecycle ~= "destroyed"
end

function Contracts.hasAccess(groupOrId, player)
    local group = groupFor(groupOrId)
    if not group then return false end
    if isMilliGuest(group) then return oddballGuestAccess(group) end
    local access = Contracts.initialize(group).access
    if group.standing == "Hostile" or group.lifecycle == "hostile" then
        access.state, access.reason, access.safeRest = "denied", "hostile", false
        access.invitedUntilHour = 0
        return false
    end
    if access.state == "guest" and worldHour() <= (tonumber(access.invitedUntilHour) or 0) then
        return true
    end
    if access.state == "guest" then
        access.state, access.reason, access.safeRest = "threshold", "invitation_expired", false
    end
    return false
end

function Contracts.safeRestStatus(groupOrId, player)
    local group = groupFor(groupOrId)
    if not group then return false, "faction_unavailable" end
    if isMilliGuest(group) and not oddballGuestAccess(group) then
        return false, "house_access_required"
    end
    local social = not isMilliGuest(group)
        and Contracts.initialize(group) or nil
    if not Contracts.hasAccess(group, player) then return false, "house_access_required" end
    if social and social.access.safeRest ~= true then
        return false, "safe_rest_not_granted"
    end
    local aiming, aimingOk = U().call(player, "isAiming")
    if aimingOk and aiming == true then return false, "lower_weapon_required" end
    local x, y = U().position(player)
    local bounds = group.house and group.house.bounds or nil
    if not x or not bounds or x < tonumber(bounds.x1) or x > tonumber(bounds.x2)
        or y < tonumber(bounds.y1) or y > tonumber(bounds.y2) then
        return false, "enter_house_to_rest"
    end
    return true, "safe_rest_available"
end

function Contracts.noteAction(groupOrId, kind, detail)
    local group = groupFor(groupOrId)
    if not group then return false, "faction_unavailable" end
    Contracts.initialize(group)
    kind = tostring(kind or "unknown")
    local memoryKind = kind == "aim" and "threat" or kind
    addMemory(group, memoryKind, detail or kind)
    if kind == "theft" or kind == "aim" or kind == "damage"
        or kind == "barricade" or kind == "murder" then
        group.social.access.state, group.social.access.reason = "denied", kind
        group.social.access.invitedUntilHour, group.social.access.safeRest = 0, false
    end
    if kind == "fair_trade" then
        group.social.trade.favor = clamp((tonumber(group.social.trade.favor) or 0) + 2, 0, 100)
    elseif kind == "help" or kind == "request_completed" then
        group.social.trade.favor = clamp((tonumber(group.social.trade.favor) or 0) + 8, 0, 100)
    end
    return true, "action_remembered"
end

local function closeContractWithoutBlame(group, contract, outcome, message)
    if not contract then return true end
    local failedHour = worldHour()
    local historyRow, historyReason = historyCopy(contract, "failed", "failedHour",
        failedHour, outcome, "$.factionContracts.history." .. tostring(outcome))
    if not historyRow then
        return false, "contract_history_copy_failed:" .. tostring(historyReason)
    end
    contract.status, contract.failedHour, contract.outcome = "failed", failedHour, outcome
    closeContractMarker(contract, outcome)
    appendBounded(group.social.contract.history, historyRow,
        clampLimit(U().config("factionContractHistoryLimit")))
    for index = #(group.social.promises or {}), 1, -1 do
        local promise = group.social.promises[index]
        if promise.id == contract.id and promise.status == "active" then
            promise.status, promise.resolvedHour = outcome, worldHour()
            break
        end
    end
    threatScanStates[contract.id] = nil
    group.social.contract.active = nil
    group.social.contract.cooldownUntilHour = worldHour() + 12
    addMemory(group, outcome, message)
    notify(group, nil, "closed", message, contract.id .. ":" .. outcome)
    return true
end

function Contracts.closeDispersedCamp(group, contract)
    if not group or not contract or contract.kind ~= "bandit_camp"
        or group.social.contract.active ~= contract or campContractStatus(contract) ~= "dispersed" then
        return false, "bandit_camp_unavailable"
    end
    return closeContractWithoutBlame(group, contract, "camp_dispersed",
        "The bandits moved on. The household no longer needs you to clear their camp.")
end

function Contracts.onHouseholdDeparture(group)
    local social = group and group.social
    if not social or not social.contract then return true end
    local active = social.contract.active
    local closed, reason = closeContractWithoutBlame(group, active,
        "household_departed", "The household has moved on. Its contract has ended.")
    if not closed then return false, reason end
    if active and (questKinds[active.kind] or active.kind == "bandit_camp")
        and SC.Trade and SC.Trade.releaseQuestRewards then
        SC.Trade.releaseQuestRewards(group, active)
    end
    social.contract.offer, social.privateContact = nil, nil
    social.access.state, social.access.reason, social.access.safeRest = "denied", "household_departed", false
    social.access.hostMemberKey, social.access.objectorMemberKey = nil, nil
    social.access.invitedUntilHour = 0
    return true
end

function Contracts.onResidentDeparture(group, memberKey)
    local social = group and group.social
    if not social or not social.contract then return true end
    local active, offer = social.contract.active, social.contract.offer
    if active and active.kind == "medical" and active.targetMemberKey == memberKey then
        local closed, reason = closeContractWithoutBlame(group, active,
            "patient_departed", "The patient has moved on. They no longer expect medical help.")
        if not closed then return false, reason end
    end
    if offer and offer.kind == "medical" and offer.targetMemberKey == memberKey then
        social.contract.offer = nil
    end
    if social.privateContact and social.privateContact.memberKey == memberKey then
        social.privateContact = nil
    end
    if social.access.hostMemberKey == memberKey or social.access.objectorMemberKey == memberKey then
        social.access.state, social.access.reason, social.access.safeRest =
            "threshold", "household_membership_changed", false
        social.access.hostMemberKey, social.access.objectorMemberKey = nil, nil
        social.access.invitedUntilHour = 0
    end
    return true
end

function Contracts.memberDied(groupOrId, memberOrActorId)
    local group = groupFor(groupOrId)
    if not group then return false, "faction_unavailable" end
    local social = Contracts.initialize(group)
    local deadMember
    for _, member in ipairs(group.members or {}) do
        if member.key == memberOrActorId or member.actorId == memberOrActorId then
            deadMember = member
            break
        end
    end
    local alive = livingMembers(group)
    if #alive == 0 or group.lifecycle == "destroyed" then
        local closed, closeReason = closeContractWithoutBlame(group,
            social.contract.active, "household_destroyed",
            "The household is gone. Its contract has ended.")
        if not closed then return false, closeReason end
        social.contract.offer, social.privateContact = nil, nil
        social.access.state, social.access.reason, social.access.safeRest =
            "denied", "household_destroyed", false
        social.access.invitedUntilHour = 0
        return true, "household_contracts_closed"
    end
    local active = social.contract.active
    if active and active.kind == "medical" and deadMember
        and active.targetMemberKey == deadMember.key then
        local closed, closeReason = closeContractWithoutBlame(group, active, "patient_died",
            "The patient died before medical help could arrive.")
        if not closed then return false, closeReason end
    end
    local offer = social.contract.offer
    if offer and offer.kind == "medical" and deadMember
        and offer.targetMemberKey == deadMember.key then
        local replacement, replacementReason = ensureOffer(group, "medical", offer.complication)
        if not replacement then
            return false, "contract_offer_copy_failed:" .. tostring(replacementReason)
        end
    end
    if deadMember and (social.access.hostMemberKey == deadMember.key
        or social.access.objectorMemberKey == deadMember.key) then
        social.access.state, social.access.reason, social.access.safeRest =
            "threshold", "household_membership_changed", false
        social.access.hostMemberKey, social.access.objectorMemberKey = nil, nil
        social.access.invitedUntilHour = 0
    end
    return true, "member_death_reconciled"
end

local function failExpiredContract(group, contract)
    local failedHour = worldHour()
    local historyRow, historyReason = historyCopy(contract, "failed", "failedHour",
        failedHour, "promise_expired", "$.factionContracts.history.expired")
    if not historyRow then
        return false, "contract_history_copy_failed:" .. tostring(historyReason)
    end
    contract.status, contract.failedHour, contract.outcome =
        "failed", failedHour, "promise_expired"
    closeContractMarker(contract, "expired")
    if questKinds[contract.kind] and SC.Trade
        and type(SC.Trade.releaseQuestRewards) == "function" then
        SC.Trade.releaseQuestRewards(group, contract)
    end
    local social = group.social
    appendBounded(social.contract.history, historyRow,
        clampLimit(U().config("factionContractHistoryLimit")))
    threatScanStates[contract.id] = nil
    social.contract.active = nil
    social.contract.cooldownUntilHour = worldHour()
        + (U().config("factionContractCooldownHours"))
    social.trade.brokenPromises = (tonumber(social.trade.brokenPromises) or 0) + 1
    social.access.state, social.access.reason = "denied", "promise_expired"
    addMemory(group, "promise_broken", "The promised help never arrived.")
    notify(group, nil, "expired", "Contract expired: " .. tostring(contract.title) .. ".",
        contract.id .. ":expired")
    if SC.Factions then pcall(SC.Factions.adjustStanding, group.id, -15, "promise_expired") end
    return true
end

local hordeOffsets = {
    { -4, -2 }, { 4, 2 }, { -2, 4 }, { 2, -4 }, { -5, 1 }, { 5, -1 },
    { -1, -5 }, { 1, 5 }, { -4, 4 }, { 4, -4 }, { -6, 0 }, { 6, 0 },
    { 0, -6 }, { 0, 6 }, { -3, -5 }, { 3, 5 },
}

local function spawnQuestHorde(group, contract, player)
    local horde = contract and contract.horde
    if type(horde) ~= "table" or contract.kind ~= "clear_horde" then
        return false, "horde_plan_unavailable"
    end
    if horde.state == "active" or horde.state == "cleared" then
        return true, "horde_already_materialized"
    end
    local activation = U().config("factionQuestHordeActivationRadius")
    if not player or U().distance(player, contract.target) > activation then
        return false, "horde_waiting_for_player"
    end
    if U().gridSquare(contract.target.x, contract.target.y, contract.target.z or 0) == nil then
        return false, "horde_area_unloaded"
    end
    if type(addZombiesInOutfit) ~= "function" then return false, "horde_spawn_api_unavailable" end
    horde.state = "spawning"
    local wanted, spawned = math.max(1, math.floor(tonumber(horde.total) or 1)), 0
    for index = 1, math.min(wanted, #hordeOffsets) do
        local offset = hordeOffsets[index]
        local x, y, z = contract.target.x + offset[1], contract.target.y + offset[2],
            contract.target.z or 0
        local square = U().gridSquare(x, y, z)
        if square and U().isSafeSpawnSquare(square) then
            local ok, zombies = pcall(addZombiesInOutfit, x, y, z, 1, nil, 50)
            if ok and zombies ~= nil then
                U().each(zombies, 2, function(zombie)
                    local data = U().modData(zombie)
                    if type(data) == "table" then
                        data.LF_QuestHorde, data.LF_QuestId = true, contract.id
                        data.LF_QuestFactionId = group.id
                        spawned = spawned + 1
                    end
                end)
            end
        end
    end
    if spawned <= 0 then
        horde.state = "dormant"
        horde.spawnAttempts = (tonumber(horde.spawnAttempts) or 0) + 1
        return false, "no_safe_horde_spawn_square"
    end
    horde.spawned, horde.total, horde.dead = spawned, spawned, tonumber(horde.dead) or 0
    horde.state, horde.spawnedHour = "active", worldHour()
    contract.progress.visited = true
    notify(group, player, "progress", "The marked horde is active: " .. tostring(spawned)
        .. " dead to clear.", contract.id .. ":horde_spawned")
    return true, "quest_horde_spawned"
end

function Contracts.pulseGroup(group, player, current)
    local social = Contracts.initialize(group)
    current = tonumber(current) or U().nowMs()
    if current < (tonumber(social.nextPulseAt) or 0) then return true, "contract_pulse_throttled" end
    social.nextPulseAt = current + (U().config("factionContractPulseIntervalMs"))
    if social.access.state == "guest"
        and worldHour() > (tonumber(social.access.invitedUntilHour) or 0) then
        social.access.state, social.access.reason, social.access.safeRest =
            "threshold", "invitation_expired", false
    end
    local active = social.contract.active
    local pendingOffer = social.contract.offer
    if not active and pendingOffer and questKinds[pendingOffer.kind]
        and not questTargetReady(pendingOffer) then
        prepareQuestTarget(group, pendingOffer, player)
    end
    if active and active.kind == "bandit_camp" then
        local status = campContractStatus(active)
        if status == "dispersed" then return Contracts.closeDispersedCamp(group, active) end
        ensureContractMarker(group, active)
        if status == "destroyed" then
            if player and SC.Trade and SC.Trade.prepareCampRewards then
                SC.Trade.prepareCampRewards(group, player, active)
            end
            notify(group, player, "progress", "The camp is gone. Visit the household to choose your reward.",
                active.id .. ":objective_ready")
        end
    elseif active and worldHour() > (tonumber(active.deadlineHour) or math.huge) then
        local expired, expireReason = failExpiredContract(group, active)
        if not expired then return false, expireReason end
    elseif active then
        ensureContractMarker(group, active)
        local hours, urgency = deadlineProgress(active)
        if urgency == "critical" then
            notify(group, player, "deadline", "Contract deadline is under 3 hours away.",
                active.id .. ":deadline_critical")
        elseif urgency == "due_soon" then
            notify(group, player, "deadline", "Contract deadline is under 12 hours away.",
                active.id .. ":deadline_soon")
        end
        if active.kind == "retrieve_item" then
            local spawned, spawnReason = materializeQuestItem(group, active)
            active.progress.spawn.lastResult = spawnReason
            if not spawned then active.progress.spawn.attempts =
                (tonumber(active.progress.spawn.attempts) or 0) + 1 end
            local progress = player and Contracts.progress(group, player, false) or nil
            if progress and progress.ready then
                active.progress.recovered = true
                notify(group, player, "progress", "Quest item recovered. Return for your reward.",
                    active.id .. ":objective_ready")
            end
        elseif active.kind == "clear_horde" then
            spawnQuestHorde(group, active, player)
            local progress = player and Contracts.progress(group, player, false) or nil
            if progress and progress.ready then
                notify(group, player, "progress", "Horde cleared. Return for your reward.",
                    active.id .. ":objective_ready")
            end
        elseif active.kind ~= "local_threat" and player then
            local progress = Contracts.progress(group, player, false)
            local available, required = 0, 0
            for _, row in ipairs(progress and progress.requirements or {}) do
                available = available + math.min(tonumber(row.available) or 0,
                    tonumber(row.required) or 0)
                required = required + (tonumber(row.required) or 0)
            end
            if active.progress.lastAvailable ~= nil
                and active.progress.lastAvailable ~= available then
                notify(group, player, "progress", "Delivery progress: "
                    .. tostring(available) .. "/" .. tostring(required)
                    .. " required items ready.", active.id .. ":delivery:" .. tostring(available))
            end
            if progress and progress.ready then
                notify(group, player, "progress", "All contract goods are ready to deliver.",
                    active.id .. ":delivery_ready")
            end
            active.progress.lastAvailable, active.progress.requiredItems = available, required
        end
    elseif not active and social.contract.offer == nil
        and worldHour() >= (tonumber(social.contract.cooldownUntilHour) or 0) then
        local offer, offerReason = ensureOffer(group)
        if not offer then
            return false, "contract_offer_copy_failed:" .. tostring(offerReason)
        end
    end
    return true, "social_contract_updated"
end

local function isPlayerPartyKill(attacker, player)
    if attacker == player then return true end
    if attacker == nil or not SC.Registry
        or type(SC.Registry.idOf) ~= "function"
        or type(SC.Registry.byId) ~= "function" then return false end
    local idOk, id = pcall(SC.Registry.idOf, attacker)
    if not idOk or id == nil then return false end
    local recordOk, record = pcall(SC.Registry.byId, id)
    if not recordOk or type(record) ~= "table" or record.actor ~= attacker
        or record.recruited ~= true then return false end
    if type(SC.Registry.isActive) == "function" then
        local activeOk, active = pcall(SC.Registry.isActive, attacker, id)
        if not activeOk or active ~= true then return false end
    end
    if SC.Commands and type(SC.Commands.peek) == "function" then
        local stateOk, state = pcall(SC.Commands.peek, attacker)
        if not stateOk or type(state) ~= "table" or state.recruited ~= true then
            return false
        end
    end
    return true
end

function Contracts.onZombieDead(zombie)
    if zombie == nil then return end
    local data = existingModData(zombie)
    if type(data) == "table" and data.LF_QuestHorde == true
        and data.LF_QuestDeathCounted ~= true then
        local group = groupFor(data.LF_QuestFactionId)
        local active = group and group.social and group.social.contract
            and group.social.contract.active or nil
        if active and active.id == data.LF_QuestId and active.kind == "clear_horde"
            and active.status == "active" then
            data.LF_QuestDeathCounted = true
            active.horde.dead = math.min(tonumber(active.horde.spawned) or 0,
                (tonumber(active.horde.dead) or 0) + 1)
            active.progress.kills = active.horde.dead
            if active.horde.dead >= (tonumber(active.horde.spawned) or math.huge) then
                active.horde.state, active.progress.visited = "cleared", true
            end
            local questPlayer = localPlayer()
            notify(group, questPlayer, "progress", "Horde progress: "
                .. tostring(active.horde.dead) .. "/" .. tostring(active.horde.spawned)
                .. " confirmed.", active.id .. ":kill:" .. tostring(active.horde.dead))
        end
    end
    local attacker, attackerOk = U().call(zombie, "getAttackedBy")
    if attackerOk and SC.Habits then SC.Habits.noteKill(attacker, zombie, U().nowMs()) end
    local player = localPlayer()
    -- Faction contracts already owns the zombie-death event. Share this
    -- callback with authored encounters so each death is observed once.
    if SC.Oddballs and type(SC.Oddballs.onZombieDead) == "function" then
        SC.Oddballs.onZombieDead(zombie, attackerOk and attacker or nil, player)
    end
    if attackerOk and attacker == player and SC.Oddballs
        and type(SC.Oddballs.notePlayerKill) == "function" then
        SC.Oddballs.notePlayerKill(player, zombie)
    end
    if not attackerOk or not isPlayerPartyKill(attacker, player) then return end
    for _, group in ipairs(SC.Factions and SC.Factions.list(false) or {}) do
        local active = group.social and group.social.contract and group.social.contract.active or nil
        if active and active.kind == "local_threat" and active.status == "active"
            and U().distance(zombie, active.target) <= (tonumber(active.radius) or 18) then
            local deathData = U().modData and U().modData(zombie) or nil
            deathData = type(deathData) == "table" and deathData or nil
            local credits = deathData and deathData.LF_LocalThreatKillCredits
                or localThreatDeathCredits[zombie]
            if type(credits) ~= "table" then
                credits = {}
                if deathData then deathData.LF_LocalThreatKillCredits = credits end
                localThreatDeathCredits[zombie] = credits
            end
            if credits[active.id] ~= true then
                credits[active.id] = true
                local before = tonumber(active.progress.kills) or 0
                active.progress.kills = math.min(active.requiredKills, before + 1)
                if active.progress.kills > before then
                    addMemory(group, "local_threat_kill", tostring(active.progress.kills)
                        .. "/" .. tostring(active.requiredKills))
                    notify(group, player, "progress", "Local threat progress: "
                        .. tostring(active.progress.kills) .. "/"
                        .. tostring(active.requiredKills) .. " confirmed kills.",
                        active.id .. ":kill:" .. tostring(active.progress.kills))
                end
            end
        end
    end
end

function Contracts.installHooks()
    if zombieHookInstalled then return true end
    local configured, configuredReason = Contracts.validateConfiguration()
    if not configured then return false, configuredReason end
    if type(Events) ~= "table" or not Events.OnZombieDead
        or type(Events.OnZombieDead.Add) ~= "function" then
        return false, "OnZombieDead event is unavailable"
    end
    local ok, reason = pcall(Events.OnZombieDead.Add, Contracts.onZombieDead)
    if not ok then return false, tostring(reason) end
    zombieHookInstalled = true
    return true
end

function Contracts.removeHooks()
    if not zombieHookInstalled then return true end
    if type(Events) ~= "table" or not Events.OnZombieDead
        or type(Events.OnZombieDead.Remove) ~= "function" then
        return false, "OnZombieDead removal is unavailable"
    end
    local ok, reason = pcall(Events.OnZombieDead.Remove, Contracts.onZombieDead)
    if not ok then return false, tostring(reason) end
    zombieHookInstalled = false
    return true
end

function Contracts.hooksInstalled()
    return zombieHookInstalled
end

local function actorState(actor)
    local state = actorStates[actor]
    if not state then
        state = { nextSpeechAt = 0, nextPoseAt = 0 }
        actorStates[actor] = state
    end
    return state
end

local function actorMember(group, actor)
    local id = U().idOf(actor)
    for _, member in ipairs(group.members or {}) do
        if member.actorId == id then return member end
    end
    return nil
end

function Contracts.intentFor(actor, group, player)
    local social = Contracts.initialize(group)
    local contact = social.privateContact
    if not contact or contact.available ~= true or group.discovered ~= true
        or group.standing == "Hostile" then return nil end
    local member = actorMember(group, actor)
    if not member or member.key ~= contact.memberKey then return nil end
    local outer = U().config("factionPrivateContactRadius")
    if U().distance(player, group.house and group.house.anchor) > outer + 20 then return nil end
    return { priority = 64, mode = "contract_private_contact", memberKey = member.key }
end

function Contracts.updateActor(actor, player, runtime, intent, group)
    local contact = group.social and group.social.privateContact or nil
    if not contact or contact.available ~= true then return false, "private_contact_unavailable" end
    local distance = U().distance(actor, player)
    if distance > 2.4 then
        local square = U().squareOf(player)
        if square and SC.Navigation then
            local movementIntent = {
                action = "faction_private_contact", targetSquare = square,
            }
            if SC.FactionBehavior
                and type(SC.FactionBehavior.navigationIntent) == "function" then
                movementIntent = SC.FactionBehavior.navigationIntent(group, movementIntent)
            end
            return SC.Navigation.request(actor, square, "walk", movementIntent)
        end
        return false, "private_contact_path_unavailable"
    end
    U().stop(actor)
    local state, current = actorState(actor), U().nowMs()
    if current >= state.nextSpeechAt then
        state.nextSpeechAt = current + 30000
        U().say(actor, contact.message)
        contact.available, contact.delivered, contact.deliveredHour = false, true, worldHour()
        rememberDialogue(group, "private", toneFor(group, actor) .. " " .. contact.message,
            contact.memberKey, true)
    end
    if current >= state.nextPoseAt then
        state.nextPoseAt = current + 10000
        return U().move(actor, "walk", {
            action = "conversation_pose", target = player, targetPosition = player,
            emote = "undecided",
        })
    end
    return true, "private_contact_delivered"
end

function Contracts.summary(groupOrId)
    local group = groupFor(groupOrId)
    if not group then return nil end
    local social = Contracts.initialize(group)
    local offer = social.contract.offer
    local active = social.contract.active
    local current = active or offer
    local response = social.dialogue.lastResponse
    local contact = social.privateContact
    local player = localPlayer()
    local progress = current and Contracts.progress(group, player, false) or nil
    local reserves = SC.Trade and type(SC.Trade.reserveSummary) == "function"
        and SC.Trade.reserveSummary(group) or nil
    local access, copyReason = strictCopy(social.access, copyLimits.access,
        "$.factionContracts.summary.access")
    if copyReason ~= nil then
        return nil, "contract_summary_copy_failed:" .. tostring(copyReason)
    end
    local offerCopy
    offerCopy, copyReason = strictCopy(offer, copyLimits.contract,
        "$.factionContracts.summary.offer")
    if copyReason ~= nil then
        return nil, "contract_summary_copy_failed:" .. tostring(copyReason)
    end
    local activeCopy
    activeCopy, copyReason = strictCopy(active, copyLimits.contract,
        "$.factionContracts.summary.active")
    if copyReason ~= nil then
        return nil, "contract_summary_copy_failed:" .. tostring(copyReason)
    end
    local notifications
    notifications, copyReason = strictCopy(social.notifications,
        copyLimits.notifications, "$.factionContracts.summary.notifications")
    if copyReason ~= nil then
        return nil, "contract_summary_copy_failed:" .. tostring(copyReason)
    end
    return {
        access = access,
        offer = offerCopy,
        active = activeCopy,
        currentTitle = current and current.title or nil,
        currentKind = current and current.kind or nil,
        lastResponse = response,
        lastTopic = social.dialogue.lastTopic,
        lastSpeaker = social.dialogue.lastSpeakerKey
            and memberName(memberByKey(group, social.dialogue.lastSpeakerKey)) or nil,
        privateContactAvailable = contact and contact.available == true or false,
        privateContactMember = contact and memberName(memberByKey(group, contact.memberKey)) or nil,
        completedContracts = tonumber(social.trade.completedContracts) or 0,
        brokenPromises = tonumber(social.trade.brokenPromises) or 0,
        householdDebt = tonumber(social.trade.debt) or 0,
        futureRecruitCandidate = social.trade.futureRecruitCandidate == true,
        futureRecruitConsideration = social.trade.futureRecruitConsideration == true,
        memoryCount = #social.memories,
        contractHistoryCount = #social.contract.history,
        tradePolicy = Contracts.tradePolicy(group),
        progress = progress,
        reserveSummary = reserves,
        notifications = notifications or {},
    }
end

function Contracts.debugOffer(id, kind)
    if U().config("debugSpawnEnabled") ~= true then return false, "debug_tools_disabled" end
    local group = groupFor(id)
    if not group or not contractKinds[kind] then return false, "invalid_contract_kind" end
    local social = Contracts.initialize(group)
    local candidate, candidateReason = makeContract(group, kind, "none")
    if not candidate then
        return false, "contract_offer_copy_failed:" .. tostring(candidateReason)
    end
    if social.contract.active then threatScanStates[social.contract.active.id] = nil end
    social.contract.active = nil
    social.contract.offer = candidate
    social.contract.offer.revealed = true
    return true, kind
end

function Contracts.debugComplication(id, value)
    if U().config("debugSpawnEnabled") ~= true then return false, "debug_tools_disabled" end
    local group = groupFor(id)
    if not group or not complicationValues[value] then return false, "invalid_complication" end
    local social = Contracts.initialize(group)
    local contract = social.contract.active or social.contract.offer
    if not contract then return false, "contract_unavailable" end
    local rival
    if value == "rival_objection" or value == "private_dissent" then
        local rivalReason
        rival, rivalReason = strictCopy(highestTensionRelation(group),
            copyLimits.relation, "$.factionContracts.debug.rival")
        if rivalReason ~= nil then
            return false, "contract_rival_copy_failed:" .. tostring(rivalReason)
        end
    end
    contract.complication, contract.hiddenSeverity = value, value == "hidden_severity"
    if value == "rival_objection" or value == "private_dissent" then
        contract.rival = rival
    end
    return true, value
end

function Contracts.debugComplete(id)
    if U().config("debugSpawnEnabled") ~= true then return false, "debug_tools_disabled" end
    local group = groupFor(id)
    if not group then return false, "faction_unavailable" end
    local social = Contracts.initialize(group)
    if not social.contract.active then
        local accepted, reason = Contracts.accept(group, nil, true)
        if not accepted then return false, reason end
    end
    return Contracts.fulfill(group, nil, true)
end

function Contracts.debugExpire(id)
    if U().config("debugSpawnEnabled") ~= true then return false, "debug_tools_disabled" end
    local group = groupFor(id)
    if not group then return false, "faction_unavailable" end
    local active = Contracts.initialize(group).contract.active
    if not active then return false, "no_active_contract" end
    active.deadlineHour = worldHour() - 1
    group.social.nextPulseAt = 0
    Contracts.pulseGroup(group, nil, U().nowMs())
    return true, "contract_expired"
end

function Contracts.debugAccess(id, state)
    if U().config("debugSpawnEnabled") ~= true then return false, "debug_tools_disabled" end
    local group = groupFor(id)
    if not group or (state ~= "guest" and state ~= "denied" and state ~= "contested") then
        return false, "invalid_access_state"
    end
    local access = Contracts.initialize(group).access
    access.state, access.reason = state, "debug"
    access.invitedUntilHour = state == "guest" and worldHour() + 24 or 0
    access.safeRest, access.safeRestUntilHour = state == "guest", nil
    return true, state
end

local function validCampContract(group, contract)
    if group.archetype ~= "barricaded_household" or type(contract.campId) ~= "string"
        or #contract.campId == 0 or #contract.campId > 96 or contract.campId == group.id
        or type(contract.target) ~= "table" or not coordinate(contract.target.x)
        or not coordinate(contract.target.y) or not coordinate(contract.target.z)
        or contract.preparation ~= "ready" or contract.complication ~= "none"
        or contract.deadlineHour ~= nil or type(contract.rewardChoices) ~= "table"
        or #contract.rewardChoices ~= #campRewardBundles then return false end
    local slotCount = 0
    for index, expected in ipairs(campRewardBundles) do
        local bundle = contract.rewardChoices[index]
        if type(bundle) ~= "table" or bundle.title ~= expected.title
            or bundle.description ~= expected.description or type(bundle.items) ~= "table"
            or #bundle.items ~= #expected.items then return false end
        for itemIndex, entry in ipairs(expected.items) do
            local saved = bundle.items[itemIndex]
            if type(saved) ~= "table" or saved.type ~= entry.type or saved.count ~= entry.count then return false end
            slotCount = slotCount + entry.count
        end
    end
    local ledger = contract.rewardStash
    if ledger == nil then return true end
    if type(ledger) ~= "table" or type(ledger.identity) ~= "string" or #ledger.identity == 0
        or #ledger.identity > 128 or type(ledger.slots) ~= "table"
        or (ledger.ready ~= nil and type(ledger.ready) ~= "boolean") then return false end
    local native, stable = {}, {}
    local recorded = 0
    for index, row in pairs(ledger.slots) do
        if type(index) ~= "number" or index < 1 or index > slotCount or index % 1 ~= 0
            or type(row) ~= "table" or type(row.nativeId) ~= "string"
            or #row.nativeId > 32 or not coordinate(tonumber(row.nativeId))
            or type(row.stableId) ~= "string" or #row.stableId == 0 or #row.stableId > 128
            or native[row.nativeId] or stable[row.stableId] then return false end
        native[row.nativeId], stable[row.stableId] = true, true
        recorded = recorded + 1
    end
    return ledger.ready ~= true or recorded == slotCount
end

function Contracts.validate(group)
    if type(group) ~= "table" then return false end
    local social = Contracts.initialize(group, true)
    if not social or social.schema ~= SOCIAL_SCHEMA or type(social.access) ~= "table"
        or type(social.contract) ~= "table" or type(social.contract.history) ~= "table"
        or type(social.memories) ~= "table" or type(social.promises) ~= "table"
        or type(social.dialogue) ~= "table" or type(social.trade) ~= "table"
        or type(social.notifications) ~= "table" or type(social.notificationFlags) ~= "table"
        or type(social.notificationFlagOrder) ~= "table"
        or #social.contract.history > clampLimit(U().config("factionContractHistoryLimit"))
        or #social.memories > clampLimit(U().config("factionContractMemoryLimit"))
        or #social.promises > clampLimit(U().config("factionContractPromiseLimit")) then
        return false
    end
    if #social.notifications > clampLimit(U().config("factionNotificationLimit"))
        or #social.notificationFlagOrder
            > clampLimit(U().config("factionNotificationFlagLimit")) then return false end
    if not accessStates[social.access.state] then return false end
    local active, offer = social.contract.active, social.contract.offer
    if active and (not contractKinds[active.kind] or active.status ~= "active") then return false end
    if offer and (not contractKinds[offer.kind] or offer.status ~= "offered") then return false end
    if active and offer then return false end
    for _, contract in pairs({ active, offer }) do
        if contract and (type(contract.id) ~= "string" or #contract.id > 160
            or (contract.requirements ~= nil and (type(contract.requirements) ~= "table"
                or #contract.requirements > 8))
            or (contract.kind == "local_threat" and type(contract.target) ~= "table")
            or (contract.kind == "bandit_camp" and not validCampContract(group, contract))
            or (questKinds[contract.kind] and contract.preparation == "ready"
                and type(contract.target) ~= "table")
            or (questKinds[contract.kind] and (type(contract.rewardChoices) ~= "table"
                or #contract.rewardChoices ~= 2))) then
            return false
        end
    end
    return true
end

function Contracts.validateConfiguration()
    for _, key in ipairs({
        "factionContractHistoryLimit",
        "factionContractMemoryLimit",
        "factionContractPromiseLimit",
        "factionNotificationLimit",
        "factionNotificationFlagLimit",
    }) do
        local value = U().config(key)
        if type(value) ~= "number" or value ~= value or value < 1
            or value > 4096 or value ~= math.floor(value) then
            return false, "invalid faction limit: " .. key
        end
    end
    return true
end

function Contracts.reset(actor)
    if actor then actorStates[actor] = nil
    else
        actorStates = setmetatable({}, { __mode = "k" })
        localThreatDeathCredits = setmetatable({}, { __mode = "k" })
        targetSearchJobs = {}
        targetRetryAt = {}
        threatScanStates = {}
    end
end

return Contracts
