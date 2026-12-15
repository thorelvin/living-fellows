-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local transport, personal, baseWork = SC.WorkTransport, SC.PersonalItems, SC.BaseWork
local itemId, selfId, otherId = 1701, "matrix-asker", "matrix-other"
local markers = {
    LF_BaseReturnOwner = "BaseLife",
    LF_CarUnloadJob = "VehicleUnload",
    LF_CleanConcentrateJobId = "CleaningSupplies",
    LF_CleanLiquidJobId = "CleaningSupplies",
    LF_CleanToolJobId = "CleaningSupplies",
    LF_CleanWaterJobId = "CleaningSupplies",
    LF_DressingWashJob = "BandageWashing",
    LF_ExpeditionFuel = "ExpeditionFuel",
    LF_ExpeditionWood = "ExpeditionWood",
    LF_ExpeditionWoodTool = "ExpeditionWood",
    LF_FarmReceiptId = "FarmWork",
    LF_FieldBorrowedAxe = "FieldWork",
    LF_FieldCarryWorker = "FieldWork",
    LF_FieldOrder = "FieldWork",
    LF_FloorSortJob = "BaseLife",
    LF_ForageFind = "ForagerWork",
    LF_ForceEntryTool = "ForceEntry",
    LF_LogYardBundle = "LogYard",
    LF_LogYardSplit = "LogYard",
    LF_MedicKitLoan = "MedicKit",
    LF_PersonalItem = "PersonalItems",
    LF_ProductionOrderId = "BaseLife",
    LF_ProductionToolKey = "Production",
    LF_ProductionToolLoan = "Production",
    LF_QuestItem = "Factions",
    LF_QuestReward = "Factions",
    LF_RefuelJobId = "BaseFuel",
    LF_SortBatchJob = "SortBatch",
    LF_TaxiPaid = "TaxiFares",
    LF_TaxiReceipt = "TaxiFares",
    LF_TradeRecoveryBuildId = "Trade",
    LF_TradeRecoveryId = "Trade",
    LF_TradeRecoveryState = "Trade",
    LF_TraderKey = "TraderVisits",
    LF_TrapSupply = "TrapCraftWork",
    LF_TrapperCarry = "TrapperWork",
    LF_UpkeepJobId = "BaseFuel",
    LF_WorkReceiptBuildId = "BaseLife",
    LF_WorkReceiptId = "BaseLife",
    LF_WorkReceiptState = "BaseLife",
    LF_WorkTransport = "WorkTransport",
    LF_WorkoutLoan = "NativeWorkout",
    SC_BookLoan = "Reading",
    SC_ChefJobId = "ChefWork",
    SC_ChefPotJobId = "ChefWork",
    SC_ChefPrepJobId = "ChefWork",
    SC_ChefSupplyReceipt = "BaseLife",
    SC_GivenByPlayer = "Loadout",
    SC_LootTransferUncertain = "Encounter",
    SC_ManualEquipFor = "Loadout",
    SC_ManualEquipSerial = "Loadout",
    SC_ManualWearFor = "Loadout",
    SC_PersonalOwnerId = "PersonalItems",
    SC_TailoringLoan = "Tailoring",
}
local early = {
    "LF_FieldBorrowedAxe", "LF_FieldCarryWorker", "LF_FieldOrder",
    "LF_ProductionToolKey", "LF_ProductionOrderId", "LF_FarmReceiptId",
}
local holderKeys = {
    "LF_BaseReturnOwner", "LF_ExpeditionFuel", "LF_FieldCarryWorker", "LF_ForageFind",
    "LF_ForceEntryTool", "LF_TrapperCarry", "LF_TrapSupply", "LF_WorkoutLoan",
    "LF_MedicKitLoan", "SC_BookLoan", "SC_ChefSupplyReceipt", "SC_ManualEquipFor",
    "SC_PersonalOwnerId", "SC_TailoringLoan",
}
local operationKeys = {
    "<nil>", "bandit_raid_loot", "base_build", "base_clean", "base_haul",
    "base_return_deposit", "build_material", "camp_fire", "camp_reading_borrow",
    "camp_supply", "chef_fire", "clothing_tear", "craft_material", "dry_self", "equip",
    "farm_borrow", "farm_deposit", "farm_return", "farm_tool", "force_open",
    "habit_consume", "kept_harvest_deposit", "loadout", "logistics_take",
    "medical_consume", "needs_consume", "player_move", "production_deposit",
    "production_release", "read", "release_work_cargo", "repair", "restore",
    "return_to_owner", "surplus_sort", "tailoring", "transactional_move",
    "trade", "trap_craft", "wash_bandage", "wash_favorite_bandage", "work_gather", "work_transport", "workout",
}

local entries = {
    { name = "cargo", run = function(item, ctx)
        return transport.isCargoProtected(item, ctx.actorOrId, ctx.operation,
            ctx.exceptWashJobId, ctx.chefFireJobId)
    end },
    { name = "foreign", run = function(item, ctx)
        return transport.foreignProtected(item, ctx.actor, ctx.exceptWashJobId, ctx.chefFireJobId)
    end },
    { name = "personal", run = function(item, ctx)
        return personal.isProtected(item, ctx.actorOrId, ctx.operation,
            ctx.exceptWashJobId, ctx.chefFireJobId)
    end },
    { name = "chore", run = function(item, ctx)
        return baseWork.choreReserved(item, ctx.exceptWashJobId)
    end },
}
for _, entry in ipairs(SC_TEST_ITEM_CUSTODY_EXTRA_ENTRIES or {}) do
    entries[#entries + 1] = entry
end

local function sortedKeys(values)
    local keys = {}
    for key in pairs(values) do keys[#keys + 1] = key end
    table.sort(keys)
    return keys
end

local function stableValue(value)
    if value == nil then return "nil" end
    if type(value) ~= "table" then return tostring(value) end
    local fields = {}
    for _, key in ipairs(sortedKeys(value)) do
        fields[#fields + 1] = tostring(key) .. ":" .. stableValue(value[key])
    end
    return "{" .. table.concat(fields, ",") .. "}"
end

local observation
local tracing = true
local function live(mark)
    local state = observation.state
    return state.live ~= false and not (state.stale and state.stale[mark])
end

local function has(mark)
    return observation.data and observation.data[mark] ~= nil
end

local function watchChanges()
    local active = observation
    for _, key in ipairs(active.watch) do
        local before = active.values[key]
        local value = active.data[key]
        if value ~= before then
            active.values[key] = value
            local change = value == nil and "clear:" .. key or "change:" .. key .. "=" .. stableValue(value)
            active.effects[#active.effects + 1] = change
        end
    end
    if active.water and active.water.carriedWaterSupply == nil then
        active.water = nil
        active.effects[#active.effects + 1] = "release:farm-carried-water"
    end
    local batch = active.jobs.LF_SortBatchJob
    if active.hasBatch and batch and batch.target.stockBatch == nil then
        active.hasBatch = false
        active.effects[#active.effects + 1] = "release:sort-batch"
    end
end

-- Trace identities: @i item, @d modData, @a requesting actor, @o other actor.
local function traceArgument(value)
    local active = observation
    if value == nil then return "nil" end
    if value == active.item then return "@i" end
    if value == active.data then return "@d" end
    if value == active.ctx.requester then return "@a" end
    if value == active.otherActor then return "@o" end
    return stableValue(value)
end

local function record(name, ...)
    if not tracing then return end
    watchChanges()
    local args = {}
    for index = 1, select("#", ...) do
        args[index] = traceArgument(select(index, ...))
    end
    local effects = observation.effects
    effects[#effects + 1] = name .. "(" .. table.concat(args, ",") .. ")"
end

local function operationArg(operation)
    if operation == observation.ctx.operation then return "$operation" end
    return operation == nil and "nil" or operation
end

local function ownerHook(module, method, call)
    local owner = SC[module] or {}
    SC[module] = owner
    local original = owner[method]
    owner[method] = function(...)
        return call(original, ...)
    end
end

local function dynamicMarkerProbe(module, method, firstMark, secondMark)
    ownerHook(module, method, function(_, item, ...)
        record(module .. "." .. method, item, ...)
        return has(firstMark) and live(firstMark) or secondMark ~= nil and has(secondMark) and live(secondMark)
    end)
end

local function installOwnerProbes()
    ownerHook("BaseLife", "job", function(_, id)
        record("job", id)
        for _, row in pairs(observation.jobs) do
            if row.id == id then return row end
        end
    end)
    ownerHook("BaseLife", "productionOrderLive", function(_, id)
        record("productionOrderLive", id)
        return live("LF_ProductionOrderId")
    end)
    ownerHook("BaseLife", "chefSupplyReserved", function(_, data)
        record("chefSupplyReserved", data)
        return live("SC_ChefSupplyReceipt")
    end)
    ownerHook("BaseLife", "workMarkerOrphan", function(_, id)
        record("workMarkerOrphan", id)
        return observation.state.workOrphan == true
    end)
    ownerHook("BaseLife", "workReceipt", function(_, id)
        record("workReceipt", id)
        if not observation.state.receiptMissing then
            return { phase = live("LF_WorkReceiptId") and "carrying" or "released" }
        end
    end)
    ownerHook("BaseLife", "farmReceipt", function(_, id)
        record("farmReceipt", id)
        return { id = id, phase = live("LF_FarmReceiptId") and "carrying" or "returned" }
    end)
    ownerHook("BaseLife", "resident", function(_, id)
        record("resident", id)
        return { role = observation.state.holderRole or "trapper" }
    end)
    ownerHook("BaseLife", "noteWorkOwnershipMutation", function(_, ...)
        record("workOwnershipChanged", ...)
    end)
    ownerHook("Lifecycle", "isGone", function(_, id)
        record("isGone", id)
        return observation.state.gone == true
    end)
    ownerHook("Persistence", "restoreStatus", function()
        record("restoreStatus")
        return observation.state.restoring ~= true
    end)
    ownerHook("BandageWashing", "reserved", function(original, item, except)
        record("wash", item, except)
        if SC.BaseLife then return original(item, except) end
        -- With no camp module, an unmarked item's owner check still returns false.
        assert(not has("LF_DressingWashJob"))
        return false
    end)
    ownerHook("ForceEntry", "protected", function(original, item)
        record("entry", item)
        return original(item)
    end)
    ownerHook("SortBatch", "protected", function(original, item, ...)
        record("sort", item, ...)
        return original(item, ...)
    end)
    ownerHook("FarmWork", "isItemProtected", function(original, item, actor, op)
        record("farm", item, actor, operationArg(op))
        return original(item, actor, op)
    end)
    ownerHook("BaseFuel", "reserved", function(original, item)
        record("baseFuel", item)
        return original(item)
    end)
    ownerHook("ExpeditionWood", "reserved", function(_, item, actor, op)
        record("wood", item, actor, operationArg(op))
        return has("LF_ExpeditionWood") and live("LF_ExpeditionWood")
            or has("LF_ExpeditionWoodTool") and live("LF_ExpeditionWoodTool")
    end)
    ownerHook("Tailoring", "isLoanProtected", function(_, item, actor, op)
        record("tailoring", item, actor, operationArg(op))
        return live("SC_TailoringLoan")
    end)
    ownerHook("TrapCraftWork", "reserved", function(_, loan)
        record("trapSupply", loan)
        return live("LF_TrapSupply")
    end)
    dynamicMarkerProbe("NativeWorkout", "borrowedWeight", "LF_WorkoutLoan")
    dynamicMarkerProbe("TrapperWork", "reserved", "LF_TrapperCarry")
    ownerHook("TrapLineWork", "reserved", function(_, item, data)
        record("trapLine", item, data)
        return observation.state.trapLine == true and live("LF_TrapperCarry")
    end)
    dynamicMarkerProbe("ForagerWork", "reserved", "LF_ForageFind")
    dynamicMarkerProbe("LogYard", "reserved", "LF_LogYardBundle")
    dynamicMarkerProbe("LogYard", "splitReserved", "LF_LogYardSplit")
    ownerHook("FieldWork", "reserved", function(_, item)
        record("FieldWork.reserved", item)
        return has("LF_FieldOrder") and live("LF_FieldOrder")
            or has("LF_FieldBorrowedAxe") and live("LF_FieldBorrowedAxe")
            or has("LF_FieldCarryWorker") and live("LF_FieldCarryWorker")
    end)
    dynamicMarkerProbe("Production", "toolReserved", "LF_ProductionToolKey")
    dynamicMarkerProbe("ExpeditionFuel", "reserved", "LF_ExpeditionFuel")
end

local Inventory = {}
function Inventory:getItems() return self.items end
function Inventory:getParent() return self.parent end
function Inventory:getOutermostContainer() return self end
function Inventory:contains(wanted)
    for _, item in ipairs(self.items) do if item == wanted then return true end end
    return false
end
local function inventory(parent, items)
    return setmetatable({ parent = parent, items = items or {} }, { __index = Inventory })
end

local Actor = {}
function Actor:getInventory() return self.inventory end
function Actor:getModData() return self.modData end
function Actor:getPrimaryHandItem() return self.equipped end
function Actor:getSecondaryHandItem() return nil end
function Actor:getWornItems() return {} end
function Actor:isEquipped(item) return item == self.equipped end
function Actor:isDead() return false end
local function actor(id)
    return setmetatable({ modData = { SC_Id = id, SC_ManualWeaponSerial = 16 } }, { __index = Actor })
end

local Item = {}
function Item:getModData() return self.modData end
function Item:hasModData() return self.modData ~= nil end
function Item:getContainer() return self.container end
function Item:getItemContainer() return self.bag end
function Item:getInventory() return self.bag end
function Item:getID() return self.id end
function Item:getFullType() return self.fullType or "Base.CannedSardines" end
function Item:getType() return self:getFullType():sub(6) end
function Item:getCategory() return self.category or "Food" end
function Item:getDisplayCategory() return self:getCategory() end
function Item:getDisplayName() return self:getType() end
function Item:isFood() return self:getCategory() == "Food" end
function Item:isFavorite() return self.favorite end
function Item:isQuestItem() return self.nativeQuest end
function Item:isEquipped() return self.equipped end
function Item:isRotten() return false end
function Item:isBroken() return false end
function Item:isTaintedWater() return false end
function Item:getCondition() return 10 end
function Item:getConditionMax() return 10 end
function Item:getActualWeight() return 0.3 end
function Item:getHungerChange() return -0.2 end
function Item:getBaseHunger() return -0.2 end

local function configureMarker(data, key, holder, state)
    if key == "LF_QuestItem" or key == "LF_QuestReward" then
        data.LF_QuestId, data.LF_QuestFactionId = "matrix-quest", "matrix-faction"
        data.LF_QuestInstanceId, data.LF_QuestRewardChoice = "matrix-instance", 1
        data[key] = true
    elseif key == "SC_PersonalOwnerId" then
        data.SC_PersonalKey, data.SC_PersonalKind, data.SC_PersonalVersion = "matrix-keepsake", "memento", 1
        data[key] = holder or ""
    elseif key == "LF_BaseReturnOwner" or key == "LF_FieldCarryWorker" then
        data[key] = holder or ""
    elseif key == "LF_ExpeditionFuel" then
        data[key] = { ownerId = holder, expeditionId = "matrix-trip" }
    elseif key == "LF_ForceEntryTool" then
        data[key] = { actorId = holder, phase = "claimed", untilMs = 600000 }
    elseif key == "LF_ForageFind" or key == "LF_TrapSupply" or key == "LF_TrapperCarry" then
        data[key] = { owner = holder, jobId = "matrix-job", role = "trapper" }
    elseif key == "LF_WorkoutLoan" or key == "SC_TailoringLoan" or key == "LF_MedicKitLoan" then
        local owner = key == "LF_MedicKitLoan" and state.live == false and otherId or holder
        data[key] = { actorId = owner, baseId = "matrix-base", storageId = "matrix-storage" }
    elseif key == "SC_BookLoan" then
        data[key] = { actorId = holder, finished = state.live == false or state.stale and state.stale[key] == true }
    elseif key == "SC_ManualEquipFor" then
        data[key] = holder or ""
        data.SC_ManualEquipSerial = (state.live == false or state.stale and state.stale[key]) and 15 or 16
    elseif key == "SC_ManualEquipSerial" then
        data[key] = 16
    elseif key == "SC_ManualWearFor" then
        data[key] = holder or ""
    elseif key == "LF_ExpeditionWood" or key == "LF_ExpeditionWoodTool" then
        data[key] = { ownerId = holder, tripId = "matrix-trip" }
    elseif key == "LF_PersonalItem" or key == "SC_GivenByPlayer" or key == "SC_LootTransferUncertain" then
        data[key] = true
    else
        data[key] = key .. ":mark"
    end
end

local cleaningKinds = {
    LF_CleanConcentrateJobId = "concentrate", LF_CleanLiquidJobId = "liquid",
    LF_CleanToolJobId = "tool", LF_CleanWaterJobId = "water",
}
local fuelMarks = { LF_RefuelJobId = "refuel_vehicle", LF_UpkeepJobId = "inflate_tires" }

local function buildJobs(state, data, holder)
    local jobs = {}
    for key in pairs(data) do
        local id = data[key]
        if key == "LF_DressingWashJob" then
            if not state.jobMissing then
                jobs[key] = { id = id, type = "wash_dressings", state = live(key) and "active" or "completed",
                    target = { dressingBatch = { ids = { itemId } } } }
            end
        elseif key == "LF_SortBatchJob" then
            jobs[key] = { id = id, type = "sort", assignedId = holder,
                target = { stockBatch = { ids = { live(key) and itemId or itemId + 1 }, owner = holder } } }
        elseif key == "LF_FloorSortJob" then
            jobs[key] = { id = id, type = "sort_floor", target = {
                floorCargo = { itemId = (live(key) and not state.floorStack) and itemId or itemId + 1 },
                floorStack = state.floorStack and { ids = { itemId } } or nil,
            } }
        elseif key == "SC_ChefSupplyReceipt" then
            jobs[key] = { id = "chef-job", type = "cook", state = live(key) and "active" or "cancelled",
                reservedBy = holder, target = { chefSupplies = { { heatSupply = true, token = id, oldId = itemId } } } }
        elseif cleaningKinds[key] then
            jobs[key] = { id = id, type = "clean", target = {
                cleanLoans = { [cleaningKinds[key]] = { itemId = live(key) and itemId or itemId + 1 } },
            } }
        elseif key == "LF_CarUnloadJob" then
            jobs[key] = { id = id, type = "unload_vehicle", assignedId = holder,
                state = live(key) and "active" or "completed" }
        elseif fuelMarks[key] then
            jobs[key] = { id = id, type = fuelMarks[key], state = live(key) and "active" or "completed",
                target = { itemId = itemId } }
        end
    end
    return jobs
end

local function prepare(state, context, operation)
    local asker, other = actor(selfId), actor(otherId)
    local holder = state.holder == "other" and other or asker
    if state.holder == "none" then holder = nil end
    local holderId = holder and holder.modData.SC_Id
    local item, data
    if state.noData then
        item = assert(SC_TEST_JAVA_OBJECT, "matrix needs Kahlua's unexposed Java value")
    else
        data = {}
        for _, key in ipairs(state.marks or {}) do configureMarker(data, key, holderId, state) end
        if state.workOrphan then
            data.LF_WorkReceiptState = "carrying"
            data.LF_WorkReceiptBuildId = data.LF_WorkReceiptId
        end
        item = setmetatable({ id = itemId, nativeId = itemId, modData = data,
            favorite = state.favorite == true, equipped = state.equipped == true,
            nativeQuest = state.nativeQuest == true }, { __index = Item })
        if data.LF_MedicKitLoan then
            item.category, item.fullType, item.bag = "Container", "Base.FirstAidKit", inventory()
        elseif data.SC_BookLoan then
            item.category, item.fullType = "Literature", "Base.Book"
        elseif state.bag then
            item.category, item.fullType = "Container", "Base.Bag_Schoolbag"
            item.bag = inventory(nil, { { getActualWeight = function() return 0.1 end } })
        end
    end
    asker.inventory = inventory(asker, holder == asker and { item } or nil)
    other.inventory = inventory(other, holder == other and { item } or nil)
    if state.equipped then asker.equipped = item end
    if data then item.container = holder and holder.inventory or nil end

    local ctx = {
        requester = asker, holder = holder, actor = asker, actorOrId = asker, operation = operation,
        keptHarvestDeposit = operation == "kept_harvest_deposit",
        baseReturnDeposit = operation == "base_return_deposit",
        allowHeld = context.allowHeld,
        exceptWashJobId = context.exceptWashJobId,
        chefFireJobId = context.chefFireJobId,
    }
    if context.identity == "none" then ctx.actor, ctx.actorOrId = nil, nil end
    if context.identity == "id" then ctx.actorOrId = selfId end
    observation = {
        item = item, data = data, state = state, ctx = ctx, otherActor = other,
        watch = sortedKeys(data or {}), values = {}, effects = {}, jobs = {},
    }
    if data then
        for key, value in pairs(data) do observation.values[key] = value end
        observation.jobs = buildJobs(state, data, holderId)
        observation.hasBatch = observation.jobs.LF_SortBatchJob ~= nil
        if state.trackWrites then
            local backing = data
            local proxy = setmetatable({}, {
                __index = backing,
                __newindex = function(_, key, value)
                    record("marker.write", key, value)
                    backing[key] = value
                end,
            })
            observation.data, item.modData = proxy, proxy
        end
    end
    if state.carriedWater then
        local water = SC.FarmWork._carriedWaterStateForTests(asker)
        water.carriedWaterSupply = { item = item, container = asker.inventory }
        observation.water = water
    end
    return item, ctx
end

local defaultContext = { name = "default" }
local holdContexts = {
    defaultContext, { name = "no-requester", identity = "none" },
    { name = "id-requester", identity = "id" },
}
local washJob = "LF_DressingWashJob:mark"
local states = { { name = "empty" }, { name = "no-mod-data", noData = true },
    { name = "empty:work-transport-missing", missing = "WorkTransport" },
    { name = "favorite", favorite = true }, { name = "equipped", equipped = true },
    { name = "nonempty-bag", bag = true }, { name = "favorite+equipped", favorite = true, equipped = true },
    { name = "native-quest-flag", nativeQuest = true },
    { name = "supervisor-reserved", supervisor = true }, { name = "supervisor-own", supervisor = true, supervisorOwned = true },
    { name = "base-work-cargo", baseWorkCargo = true }, { name = "fishing-gear", fishingGear = true },
    { name = "expedition-receipt", expeditionReceipt = true },
}
for _, key in ipairs(sortedKeys(markers)) do
    local role = key == "LF_ForageFind" and "forager" or nil
    states[#states + 1] = { name = key .. ":live", marks = { key }, holderRole = role }
    states[#states + 1] = { name = key .. ":stale", marks = { key }, live = false, holderRole = role,
        gone = key == "LF_ForceEntryTool" or nil }
    states[#states + 1] = { name = key .. ":owner-missing", marks = { key }, missing = markers[key], holderRole = role }
end
for _, key in ipairs(holderKeys) do
    for _, holder in ipairs({ "self", "other", "none" }) do
        states[#states + 1] = { name = key .. ":holder-" .. holder,
            marks = { key }, holder = holder, holderRole = key == "LF_ForageFind" and "forager" or nil,
            contexts = holdContexts }
    end
end

local overlap = { "LF_DressingWashJob", "SC_ChefSupplyReceipt" }
local overlapContexts = {}
for _, wash in ipairs({ "none", "match", "wrong" }) do
    for _, fire in ipairs({ "none", "match", "wrong" }) do
        overlapContexts[#overlapContexts + 1] = {
            name = "wash-" .. wash .. "+chef-" .. fire,
            exceptWashJobId = wash == "match" and washJob or wash == "wrong" and "wrong-wash" or nil,
            chefFireJobId = fire == "match" and "chef-job" or fire == "wrong" and "wrong-chef" or nil,
        }
    end
end
local scenarios = {
    { name = "wash+chef:exact-context", marks = overlap, contexts = overlapContexts },
    { name = "chef:context", marks = { "SC_ChefSupplyReceipt" }, contexts = overlapContexts },
    { name = "base-fuel:ordered-marker-clear", trackWrites = true, marks = {
        "LF_LogYardBundle", "LF_RefuelJobId", "LF_UpkeepJobId", "LF_CarUnloadJob",
        "LF_CleanToolJobId", "LF_CleanLiquidJobId", "LF_CleanConcentrateJobId", "LF_CleanWaterJobId",
    } },
    { name = "quest:ordered-withdrawn-clear", trackWrites = true, questStatus = "withdrawn",
        marks = { "LF_QuestItem", "LF_QuestReward" } },
    { name = "quest:owner-unknown", questStatus = "unknown", marks = { "LF_QuestItem" } },
    { name = "quest:different-active-contract", questStatus = "different_quest", marks = { "LF_QuestItem" } },
    { name = "farm-water:still-carried", carriedWater = true },
    { name = "farm-water:detached", carriedWater = true, holder = "none" },
    { name = "floor-sort:stack-sibling", marks = { "LF_FloorSortJob" }, floorStack = true },
    { name = "force-entry:borrower-gone", marks = { "LF_ForceEntryTool" }, gone = true },
    { name = "sort-batch:worker-gone", marks = { "LF_SortBatchJob" }, gone = true },
    { name = "wash:job-missing-restoring", marks = { "LF_DressingWashJob" }, jobMissing = true, restoring = true },
    { name = "wash:job-missing-restored", marks = { "LF_DressingWashJob" }, jobMissing = true },
    { name = "work-receipt:orphan", marks = { "LF_WorkReceiptId" }, workOrphan = true },
    { name = "work-receipt:record-missing", marks = { "LF_WorkReceiptId" }, receiptMissing = true },
    { name = "trapper:trap-line", marks = { "LF_TrapperCarry" }, trapLine = true },
    { name = "trapper:role-changed", marks = { "LF_TrapperCarry" }, holderRole = "builder" },
    { name = "forage:role-changed", marks = { "LF_ForageFind" }, holderRole = "builder" },
    { name = "fuel:other+refuel-stale", marks = { "LF_ExpeditionFuel", "LF_RefuelJobId" },
        holder = "other", stale = { LF_RefuelJobId = true } },
    { name = "personal:work-transport-missing", marks = { "SC_PersonalOwnerId" }, missing = "WorkTransport" },
    { name = "quest:held-override", marks = { "LF_QuestReward" }, equipped = true,
        contexts = { defaultContext, { name = "allow-held", allowHeld = true } } },
    { name = "supervisor+mark", supervisor = true, marks = { "LF_ProductionOrderId" } },
}
for _, state in ipairs(scenarios) do states[#states + 1] = state end

-- Exercise each early return against every other marker, with both outcomes
-- for the early mark. A live secondary claim can expose an accidental fallthrough.
local pairsCovered = {}
for _, first in ipairs(early) do
    for _, second in ipairs(sortedKeys(markers)) do
        if first ~= second then
            local key = first .. "+" .. second
            pairsCovered[key] = true
            states[#states + 1] = { name = "pair:" .. key .. ":live", marks = { first, second }, pair = true }
            states[#states + 1] = { name = "pair:" .. key .. ":early-stale", marks = { first, second },
                pair = true, stale = { [first] = true } }
        end
    end
end

local function result(count, held, reason, third)
    watchChanges()
    local effects = observation.effects
    if count ~= 1 then effects[#effects + 1] = "returns=" .. count end
    if count > 2 then effects[#effects + 1] = "extra=" .. stableValue(third) end
    return stableValue(held) .. "|" .. stableValue(reason) .. "|" .. table.concat(effects, ";")
end
local function observeReturns(...)
    return result(select("#", ...), ...)
end

local function observe(entry, state, context, op)
    local item, ctx = prepare(state, context, op ~= "<nil>" and op or nil)
    local owner
    if state.missing then owner, SC[state.missing] = SC[state.missing], nil end
    local function protectScenario(called, ...)
        if called then return observeReturns(...) end
        local reason = tostring((...))
        assert(state.missing, entry.name .. "/" .. state.name .. "/" .. op .. ": " .. reason)
        return result(0, "error", reason)
    end
    local value = protectScenario(pcall(entry.run, item, ctx, state))
    if state.missing then SC[state.missing] = owner end
    return value
end

local lines, expandedCount, classCount = {}, 0, 0
local function observeOperations(entry, state, context)
    local results, classes = {}, {}
    for _, op in ipairs(operationKeys) do
        local value = observe(entry, state, context, op)
        local group = results[value]
        if not group then
            group = { value = value, ops = {} }
            results[value] = group
            classes[#classes + 1] = group
        end
        group.ops[#group.ops + 1] = op
        expandedCount = expandedCount + 1
        if SC_TEST_MATRIX_RAW then
            lines[#lines + 1] = entry.name .. "|" .. state.name .. "|" .. op .. "|" .. context.name .. " -> " .. value
        end
    end
    if SC_TEST_MATRIX_RAW then return end
    -- The largest equal group is the complement of the operations listed by
    -- the other lines. The literal operation keys are executed before grouping.
    table.sort(classes, function(first, second)
        if #first.ops ~= #second.ops then return #first.ops > #second.ops end
        return first.ops[1] < second.ops[1]
    end)
    for index, group in ipairs(classes) do
        local op = index == 1 and "other" or table.concat(group.ops, ",")
        lines[#lines + 1] = entry.name .. "|" .. state.name .. "|" .. op .. "|" .. context.name
            .. " -> " .. group.value
        classCount = classCount + 1
    end
end

installOwnerProbes()
if SC_TEST_ITEM_CUSTODY_ADAPTER_INIT then
    SC_TEST_ITEM_CUSTODY_ADAPTER_INIT(record, function() return observation.state end)
end
for _, entry in ipairs(entries) do
    for _, state in ipairs(states) do
        if not state.pair or entry.name == "cargo" or entry.name == "foreign" then
            for _, context in ipairs(state.contexts or { defaultContext }) do
                if not entry.applies or entry.applies(state, context) then
                    observeOperations(entry, state, context)
                end
            end
        end
    end
end
table.sort(lines)
for index = 2, #lines do
    assert(lines[index - 1] ~= lines[index], "duplicate custody row")
end
SC_TEST_GOLDEN = table.concat(lines, "\n")
SC_TEST_REPORT = "ITEM_CUSTODY_MATRIX expanded=" .. expandedCount .. " emitted=" .. #lines
    .. " grouped=" .. classCount .. " states=" .. #states .. " marks=" .. #sortedKeys(markers)
    .. " early_pairs=" .. #sortedKeys(pairsCovered) .. " operations=" .. #operationKeys

-- Benchmark the same public functions with deterministic mixed inputs.
-- Java times the whole loop. The golden never includes variable timings.
local function benchmarkFor(entry)
    return function()
        local samples = {}
        local sampleStates = {
            { name = "empty" }, { name = "favorite", favorite = true },
            { marks = { "LF_RefuelJobId" } },
            { marks = { "LF_FieldBorrowedAxe", "LF_WorkReceiptId" } },
            { marks = { "LF_ExpeditionFuel" }, holder = "other" },
            { marks = { "SC_PersonalOwnerId" } },
            { marks = { "LF_ProductionToolKey" } },
            { marks = { "LF_DressingWashJob" } },
        }
        for index, state in ipairs(sampleStates) do
            local item, ctx = prepare(state, defaultContext, index % 2 == 0 and "work_gather" or "read")
            samples[index] = { observation = observation, item = item, ctx = ctx, state = state }
        end
        local held = 0
        tracing = false
        for index = 0, 99999 do
            local sample = samples[index % #samples + 1]
            observation = sample.observation
            if entry.run(sample.item, sample.ctx, sample.state) then held = held + 1 end
        end
        tracing = true
        return held
    end
end

SC_TEST_TIMINGS = {}
for index = 1, 4 do
    local entry = entries[index]
    SC_TEST_TIMINGS[entry.name] = benchmarkFor(entry)
end
