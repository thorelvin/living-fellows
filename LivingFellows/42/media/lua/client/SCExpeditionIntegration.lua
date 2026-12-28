-- SPDX-License-Identifier: MIT
-- Exact expedition receipts are delivered by the carrier, through the same
-- approached/animated/verified storage transaction used by base workers.
LivingFellows = LivingFellows or {}
local SC = LivingFellows
if not SC.SupplyCategories and type(require) == "function" then require "SCSupplyCategories" end
if not SC.ExpeditionKinds and type(require) == "function" then require "SCExpeditionKinds" end
SC.ExpeditionIntegration = SC.ExpeditionIntegration or {}
local Integration, Kinds = SC.ExpeditionIntegration, SC.ExpeditionKinds
local searchType, scoutType = Kinds.byId("search"), Kinds.byId("scout")
local woodType, fuelType = Kinds.byId("wood"), Kinds.byId("fuel")
local homeType, trapType, forageType = Kinds.byId("home"), Kinds.byId("trap_line"), Kinds.byId("forage")

-- Untyped and unrecognized historical delivery records use ordinary Search rules.
local function deliveryType(record)
    return Kinds.byDelivery(record.kind) or searchType
end

local states = setmetatable({}, { __mode = "k" })
local locationCache = setmetatable({}, { __mode = "k" })
local retryClocks = setmetatable({}, { __mode = "k" })
local settlementClocks = setmetatable({}, { __mode = "k" })
local ESSENTIALS = SC.SupplyCategories.restockCategories
local WOOD_LIMIT, WOOD_RETRY_MS = 256, 180000
local STORAGE_SURVEY_MS = 90000
local SHELF_ROUTE_RETRY_MS = 60000
local WOOD_RESUME_ENDURANCE = 0.50
local woodToolsPending

local function U() return SC.GameplayUtil end
local function call(object, method, ...)
    local value, okay = U().call(object, method, ...)
    if okay then return value end
    return nil
end
local function validId(value, limit)
    return type(value) == "string" and #value > 0 and #value <= (limit or 160)
end
local function safeReason(reason)
    if reason == nil then return nil end
    return string.sub(tostring(reason), 1, 96)
end
local function woodRecord(record)
    return type(record) == "table" and record.version == 2 and record.kind == "wood"
end
local function woodFloor(kind)
    return kind == "log_yard" or kind == "sorting_floor"
end
local function woodFloorSquare(destination)
    if destination.kind == "log_yard" and SC.LogYard then
        return SC.LogYard.tile(destination.x, destination.y, destination.z, destination.zoneId)
    end
    if destination.kind == "sorting_floor" and SC.FloorSort then
        return SC.FloorSort.sortingTile(destination.zoneId, destination.x, destination.y, destination.z)
    end
end
local function remainingRetry(row)
    if row.retryRemainingMs == nil then return nil end
    local current = U().nowMs()
    local clock = retryClocks[row]
    if clock then
        row.retryRemainingMs = math.max(0, row.retryRemainingMs
            - math.max(0, current - clock))
    end
    retryClocks[row] = current
    return row.retryRemainingMs
end

-- Several unfinished trips may share one carrier. Keep their runtime routes
-- and receipt retries separate, with a bound above the saved delivery limit.
local function stateFor(record, actor, create)
    local bucket = states[actor]
    if not bucket then
        if not create then return nil end
        bucket = { byId = {}, order = {} }
        states[actor] = bucket
    end
    local state = bucket.byId[record.tripId]
    if not state and create then
        if #bucket.order >= 8 then
            bucket.byId[table.remove(bucket.order, 1)] = nil
        end
        state = { tripId = record.tripId, retryByReceipt = {} }
        bucket.byId[record.tripId] = state
        bucket.order[#bucket.order + 1] = record.tripId
    end
    return state
end

local function deferReceipt(state, row, delay)
    if state.homeStorage and state.homeStorage.receipt == row then
        state.homeStorage, state.navigationChoice = nil, nil
    end
    if row.retryRemainingMs ~= nil then
        row.retryRemainingMs = WOOD_RETRY_MS
        retryClocks[row] = U().nowMs()
    else state.retryByReceipt[row.id] = U().nowMs() + delay end
end

local function woodRestPending(actor, state)
    return state and state.woodResting == true
        and U().characterStatValue(actor, "ENDURANCE", 1) < WOOD_RESUME_ENDURANCE
end

local function pauseWoodDelivery(actor, state, row)
    if not U().companionSeverelyExerted or not U().companionSeverelyExerted(actor)
        or call(actor, "getVehicle") then return false end
    local native = SC.NativeActions
    if state.currentReceiptId == row.id and (state.receiptItem or state.visualAt)
        and native and native.visualStatus then
        local phase = native.visualStatus(actor, "loot_container")
        if phase == "active" or phase == "completed" then return false end
    end
    local traversal = SC.NativeTraversalActions
    if traversal and traversal.poll then
        local phase = traversal.poll(actor)
        if phase == "starting" or phase == "active" then return false end
    end
    -- Let the normal needs/downtime policy take over. The receipt stays with
    -- its current owner and other crew can still handle the trunk.
    local navigation = SC.Navigation
    local motion = navigation and navigation.peek and navigation.peek(actor)
    if state.currentReceiptId and motion and navigation.cancel and (motion.goalAction == "move_to_car_trunk"
        or motion.goalAction == "expedition_wood_storage") then
        navigation.cancel(actor, "wood_delivery_rest")
    end
    state.woodResting = true
    state.navigationChoice, state.woodDrop, state.deliveryApproach = nil, nil, nil
    state.receiptItem, state.receiptVisualToken, state.visualAt, state.storageVisualToken = nil, nil, nil, nil
    row.reason = "wood_delivery_rest"
    return true
end

local function copyRow(row)
    local destination = row.destination
    return { id = row.id, itemType = row.itemType, nativeId = row.nativeId,
        finderId = row.finderId, finderName = row.finderName,
        carrierId = row.carrierId, carrierName = row.carrierName,
        carrierKind = row.carrierKind, returned = row.returned == true,
        stored = row.stored == true, released = row.released == true, storageId = row.storageId,
        reason = row.reason, retryRemainingMs = remainingRetry(row),
        destination = type(destination) == "table" and {
            kind = destination.kind, id = destination.id, zoneId = destination.zoneId,
            x = destination.x, y = destination.y, z = destination.z } or nil }
end

function Integration._validWoodDelivery(value)
    return (value.requestedMode == "count" or value.requestedMode == "full")
        and type(value.retryRemainingMs) == "number"
        and value.retryRemainingMs >= 0 and value.retryRemainingMs <= WOOD_RETRY_MS
        and value.retryRemainingMs == math.floor(value.retryRemainingMs)
        and type(value.returnedToBase) == "boolean"
        and (value.toolReason == nil or type(value.toolReason) == "string" and #value.toolReason <= 96)
        and (value.woodWork == nil or SC.ExpeditionWood and SC.ExpeditionWood.valid(value.woodWork))
end

function Integration._validForageDelivery(value)
    local forage = SC.ForageExpedition
    return forage and value.campHandoff and value.baseId ~= nil
        and value.requested == forage.MAX_CARGO and #value.members > 0
end

function Integration._validTrapLineDelivery(value)
    if value.version ~= 1 or value.baseId == nil or value.requested ~= 4
        or not validId(value.trapLineLeaderId, 128) or not SC.Expedition
        or not SC.Expedition._copyTrapLine(value.trapLine)
        or (value.trapLine.phase ~= "returning" and value.trapLine.phase ~= "delivered")
        or (value.trapLineReason ~= nil and not validId(value.trapLineReason, 96)) then return false end
    for _ in pairs(value.items) do return false end
    return true
end

function Integration._validScoutDelivery(value)
    if (value.restock ~= true and not value.campHandoff) or value.requested ~= 0
        or value.baseId == nil or #value.members < 1 then return false end
    for _ in pairs(value.items) do return false end
    return true
end

function Integration._validHomeDelivery(value)
    return value.version == 1 and value.restock == true and value.requested == 1
        and #value.members > 0 and SC.HomeTrip and SC.HomeTrip.validCamp(value.homeCamp)
        and value.baseId == value.homeCamp.id
end

function Integration.valid(value)
    if type(value) ~= "table" then return false end
    local tripType = deliveryType(value)
    local validate = tripType.integration.validate
    if tripType == fuelType then return validate(value) end
    local wood = tripType == woodType and value.version == 2
    local home = tripType == homeType
    local forage = tripType == forageType and SC.ForageExpedition
    if value.fillPacks ~= nil and (type(value.fillPacks) ~= "boolean" or not Kinds.fillsPacks(tripType)) then return false end
    local named = value.supplyCategory ~= nil
    if named and (not Kinds.supportsNamedSupplyDelivery(tripType) or not SC.StableValue.isAddonKind(value.supplyCategory)) then return false end
    if (value.version ~= 1 and not wood)
        or not validId(value.tripId, 128)
        or (value.baseId ~= nil and not validId(value.baseId, 128))
        or (value.carId ~= nil and (type(value.carId) ~= "number"
            or value.carId < 0 or value.carId > 2147483647
            or value.carId ~= math.floor(value.carId)))
        or type(value.restock) ~= "boolean"
        or type(value.requested) ~= "number" or value.requested < (tripType == scoutType and 0 or 1)
        or value.requested > (wood and WOOD_LIMIT or forage and forage.MAX_CARGO or named and 16 or 8)
        or value.requested ~= math.floor(value.requested)
        or (wood and not validate(value))
        or type(value.items) ~= "table" or #value.items > ((wood or home or value.fillPacks) and WOOD_LIMIT or forage and forage.MAX_CARGO or 16)
        or type(value.members) ~= "table" or #value.members > 4 then return false end
    if tripType == forageType and not validate(value) then return false end
    if value.campHandoff ~= nil and type(value.campHandoff) ~= "boolean" then return false end
    if validate and tripType ~= woodType and tripType ~= forageType and not validate(value) then return false end
    if (value.carSaveReceipt ~= nil or home and value.carId ~= nil)
        and (value.carId == nil or not SC.HomeTrip or not SC.HomeTrip.validCarReceipt
            or not SC.HomeTrip.validCarReceipt(value.carSaveReceipt, value.carId)) then return false end
    local ids,nativeIds = {},{}
    for _, row in ipairs(value.items) do
        if type(row) ~= "table" or not validId(row.id)
            or ids[row.id] or not validId(row.itemType)
            or not validId(row.finderId, 128)
            or not validId(row.finderName, 80)
            or (row.carrierId ~= nil and not validId(row.carrierId, 128))
            or (row.carrierName ~= nil and not validId(row.carrierName, 80))
            or (row.carrierKind ~= nil and row.carrierKind ~= "member"
                and row.carrierKind ~= "trunk")
            or type(row.returned) ~= "boolean"
            or type(row.stored) ~= "boolean"
            or (row.released ~= nil and type(row.released) ~= "boolean")
            or (row.stored and row.released == true)
            or (row.storageId ~= nil and not validId(row.storageId, 128))
            or (row.reason ~= nil and (type(row.reason) ~= "string"
                or #row.reason > 96))
            or (wood and (row.itemType ~= "Base.Log"
                or type(row.retryRemainingMs) ~= "number"
                or row.retryRemainingMs < 0 or row.retryRemainingMs > WOOD_RETRY_MS
                or row.retryRemainingMs ~= math.floor(row.retryRemainingMs)))
            or (row.stored and (not row.returned or row.storageId == nil)) then
            return false
        end
        if row.destination ~= nil then
            local destination = row.destination
            if type(destination) ~= "table" then return false end
            if wood then
                if destination.kind ~= "container" and not woodFloor(destination.kind) then return false end
            elseif not tripType.integration.floorCargo or not row.returned or row.stored
                or destination.kind ~= "sorting_floor" and destination.kind ~= "trash_pile" then return false end
            if destination.kind == "container" then
                if not validId(destination.id, 128) then return false end
            else
                if not validId(destination.zoneId, 128) then return false end
                for _, axis in ipairs({ "x", "y", "z" }) do
                    local coordinate = destination[axis]
                    if type(coordinate) ~= "number" or coordinate ~= math.floor(coordinate)
                        or coordinate < (axis == "z" and -32 or 0)
                        or coordinate > (axis == "z" and 31 or 30000) then return false end
                end
            end
        end
        ids[row.id] = true
        if home then
            if type(row.nativeId)~="number" or row.nativeId~=math.floor(row.nativeId)
                or row.nativeId < -2147483648 or row.nativeId>2147483647 or nativeIds[row.nativeId] then return false end
            nativeIds[row.nativeId]=true
        end
    end
    local members = {}
    for _, row in ipairs(value.members) do
        if type(row) ~= "table" or not validId(row.id, 128)
            or members[row.id] or not validId(row.name, 80)
            or type(row.commandSerial) ~= "number"
            or row.commandSerial < 0 or row.commandSerial > 10000000
            or row.commandSerial ~= math.floor(row.commandSerial)
            or type(row.restockIndex) ~= "number"
            or row.restockIndex < 1 or row.restockIndex > #ESSENTIALS + 1
            or row.restockIndex ~= math.floor(row.restockIndex)
            or type(row.dutyDone) ~= "boolean"
            or (row.dutyReason ~= nil and (type(row.dutyReason) ~= "string"
                or #row.dutyReason > 96))
            or type(row.shortages) ~= "table" then return false end
        for key, amount in pairs(row.shortages) do
            if key ~= "food" and key ~= "water" and key ~= "medicine"
                and key ~= "ammunition" or type(amount) ~= "number"
                or amount < 0 or amount > 100 then return false end
        end
        members[row.id] = true
        if home then
            if type(row.cleanupDone) ~= "boolean" or type(row.restocked) ~= "table"
                or (row.cleanupReason ~= nil and (type(row.cleanupReason) ~= "string" or #row.cleanupReason > 96)) then return false end
            for category,count in pairs(row.restocked) do
                if SC.SupplyCategories.restockIds[category] ~= true
                    or type(count) ~= "number" or count < 0 or count > 100 or count ~= math.floor(count) then return false end
            end
        end
    end
    return tripType ~= trapType or members[value.trapLineLeaderId] == true
end

function Integration.copy(value)
    if type(value)=="table" and value.kind=="fuel" then return SC.ExpeditionFuel.copyDelivery(value) end
    if not Integration.valid(value) then return nil end
    local copy = { version = value.version, kind = value.kind,
        campHandoff = value.campHandoff == true or nil,
        requestedMode = value.requestedMode, tripId = value.tripId,
        supplyCategory = value.supplyCategory, fillPacks = value.fillPacks == true or nil,
        retryRemainingMs = remainingRetry(value),
        returnedToBase = value.returnedToBase,
        toolReason = value.toolReason,
        woodWork = woodRecord(value) and value.woodWork and SC.ExpeditionWood.copy(value.woodWork) or nil,
        baseId = value.baseId, carId = value.carId,
        carSaveReceipt = value.carSaveReceipt and SC.HomeTrip.copyCarReceipt(value.carSaveReceipt, value.carId) or nil,
        homeCamp = value.kind == "home" and SC.HomeTrip.copyCamp(value.homeCamp) or nil,
        restock = value.restock, requested = value.requested,
        items = {}, members = {} }
    if value.kind == "trap_line" then
        copy.trapLine = SC.Expedition._copyTrapLine(value.trapLine)
        copy.trapLineLeaderId, copy.trapLineReason = value.trapLineLeaderId, value.trapLineReason
    end
    for index, row in ipairs(value.items) do copy.items[index] = copyRow(row) end
    for index, row in ipairs(value.members) do
        local shortages = {}
        for key, amount in pairs(row.shortages) do shortages[key] = amount end
        copy.members[index] = { id = row.id, name = row.name,
            commandSerial = row.commandSerial,
            restockIndex = row.restockIndex, dutyDone = row.dutyDone,
            dutyReason = row.dutyReason, shortages = shortages }
        if value.kind == "home" then
            copy.members[index].cleanupDone, copy.members[index].cleanupReason = row.cleanupDone, row.cleanupReason
            copy.members[index].restocked = {}
            for category,count in pairs(row.restocked) do copy.members[index].restocked[category] = count end
        end
    end
    return copy
end

function Integration._scoutCargo(mission)
    if mission.returnCamp then return { request = { quantity = 0 }, acquisitions = {} } end
end

function Integration._homeCargo(_, scout)
    return { request = { quantity = 1 }, acquisitions = scout[homeType.block].cargo or {} }
end

local function missionDeliveryType(mission, scout, tripType, recoveryCargo)
    if not recoveryCargo then
        if scout[fuelType.block] then return fuelType end
        if tripType == woodType then return woodType end
        if scout[trapType.block] then return trapType end
        if scout[forageType.block] then return forageType end
        if tripType == scoutType and mission.returnCamp then return scoutType end
        if tripType == homeType then return homeType end
    end
    return searchType
end

function Integration.create(mission)
    local scout = mission and mission.scout
    if not scout then return nil end
    local tripType = Kinds.forActive(scout)
    local orphan = mission.orphanedTrip
    local recoveryCargo = orphan and #orphan.cargo > 0 and orphan.cargo or nil
    local recordType = missionDeliveryType(mission, scout, tripType, recoveryCargo)
    local create = recordType.integration.create
    if create then return create(mission) end
    local wood, home = tripType == woodType, tripType == homeType
    local cargo = tripType and tripType.integration.cargo
    local search = recoveryCargo and { request = { quantity = #recoveryCargo },
            acquisitions = recoveryCargo }
        or wood and scout[woodType.block] or scout[searchType.block] or cargo and cargo(mission, scout)
    if not search then return nil end
    local base = SC.BaseLife and SC.BaseLife.active()
    local request = search.request or {}
    local category = Kinds.supportsNamedSupplyDelivery(recordType) and SC.SupplyCategories.byId(request.category)
    local car = scout.vehicle
    local carSaveReceipt = home and scout[homeType.block].carSaveReceipt
        or mission.returnCamp and car and car.campSaveReceipt or nil
    local record = { version = wood and 2 or 1, kind = recordType.deliveryKind or nil,
        campHandoff = mission.returnCamp ~= nil or nil,
        requestedMode = wood and request.mode or nil, tripId = mission.radioSession,
        fillPacks = request.fillPacks == true or nil,
        supplyCategory = category and category.added and category.id
            or recoveryCargo and orphan.id or nil,
        retryRemainingMs = wood and 0 or nil,
        woodWork = wood and SC.ExpeditionWood and SC.ExpeditionWood.copy(search) or nil,
        baseId = mission.homeBaseId or base and base.id or nil,
        carId = car and car.sqlId or nil,
        carSaveReceipt = car and carSaveReceipt and SC.HomeTrip.copyCarReceipt(carSaveReceipt, car.sqlId) or nil,
        requested = wood and request.mode == "full" and WOOD_LIMIT or request.quantity,
        restock = mission.restockBaseDuty == true,
        homeCamp = home and SC.HomeTrip.copyCamp(scout[homeType.block].camp) or nil,
        items = {}, members = {} }
    local line = scout[trapType.block]
    if line then
        record.trapLine = SC.Expedition._copyTrapLine(line)
        record.trapLineLeaderId = mission.leader.id
    end
    if wood then record.returnedToBase = false end
    local names = {}
    for _, member in ipairs(mission.roster) do
        names[member.id] = member.name or member.id
        local state = member.actor and SC.Commands and SC.Commands.peek(member.actor)
        record.members[#record.members + 1] = {
            id = member.id, name = names[member.id],
            commandSerial = mission.commandSerials
                and mission.commandSerials[member.id]
                or tonumber(state and state.commandSerial) or 0,
            restockIndex = 1, dutyDone = not record.restock,
            shortages = {},
            cleanupDone = not home,
            restocked = home and {} or nil,
        }
    end
    for _, receipt in ipairs(search.acquisitions) do
        record.items[#record.items + 1] = {
            id = receipt.id, itemType = receipt.itemType, nativeId = receipt.nativeId,
            finderId = receipt.memberId or mission.leader and mission.leader.id,
            finderName = names[receipt.memberId or mission.leader and mission.leader.id] or receipt.memberId,
            returned = false, stored = false,
            reason = record.baseId == nil and "base_missing" or nil,
            carrierKind = home and "trunk" or nil,
            carrierName = home and "Car trunk" or nil,
            retryRemainingMs = wood and 0 or nil,
        }
    end
    return record
end

local function scan(container, wanted, result, holder, member, kind,
        depth, seen, budget)
    if container == nil or depth > 4 or seen[container] or budget.left <= 0 then
        return
    end
    seen[container] = true
    for _, item in ipairs(U().inventoryItems(container,
            math.min(budget.left, 2048))) do
        budget.left = budget.left - 1
        local id = U().itemStableId(item, false)
        if wanted[id] and result[id] == nil
            and U().itemType(item) == wanted[id] then
            result[id] = { item = item, source = container,
                holder = holder, member = member, kind = kind }
        end
        local nested = call(item, "getItemContainer") or call(item, "getInventory")
        if nested and nested ~= container then
            scan(nested, wanted, result, holder, member, kind,
                depth + 1, seen, budget)
        end
        if budget.left <= 0 then break end
    end
end

local function trunkFor(record, lookup)
    if lookup and lookup.trunkChecked then return lookup.trunk, lookup.car end
    local car = record.carId and SC.Vehicle
        and SC.Vehicle.loadedBySqlId(record.carId)
    local _, trunk
    if car and type(SC.Vehicle.cargoPart) == "function" then _, trunk = SC.Vehicle.cargoPart(car) end
    if lookup then
        lookup.trunk, lookup.car, lookup.trunkChecked = trunk, car, true
    end
    return trunk, car
end

local function locations(record, lookup)
    local now = U().nowMs()
    local cached = locationCache[record]
    if cached and now - cached.at >= 0 and now - cached.at < 750 then
        return cached.rows
    end
    local wanted, result = {}, {}
    for _, row in ipairs(record.items) do
        if not row.stored and not row.released then wanted[row.id] = row.itemType end
    end
    for _, member in ipairs(record.members) do
        local registered = SC.Registry and SC.Registry.byId(member.id)
        local actor = registered and registered.actor
        if actor and not U().isDead(actor) then
            scan(U().inventory(actor), wanted, result, actor, member, nil,
                0, {}, { left = 2048 })
        end
    end
    local trunk, car = trunkFor(record, lookup)
    if trunk then
        scan(trunk, wanted, result, car, nil, "trunk",
            0, {}, { left = 2048 })
    end
    locationCache[record] = { at = now, rows = result }
    return result
end

local function sourceWithin(source, root)
    local current, seen = source, {}
    for _ = 1, 12 do
        if current == root then return true end
        if current == nil or seen[current] then return false end
        seen[current] = true
        local holder = call(current, "getContainingItem")
        local parent = holder and call(holder, "getContainer")
        if not parent or not U().inventoryContains(parent, holder) then
            return false
        end
        current = parent
    end
    return false
end

local function locate(record, row, rescanned, lookup)
    local entry = locations(record, lookup)[row.id]
    if record.kind=="home" and entry and call(entry.item,"getID")~=row.nativeId then return nil end
    if entry and U().inventoryContains(entry.source, entry.item)
        and call(entry.item, "getContainer") == entry.source then
        local root
        if entry.kind == "trunk" then
            root = trunkFor(record, lookup)
        else
            root = entry.holder and U().inventory(entry.holder)
        end
        if root and sourceWithin(entry.source, root) then
            return entry.item, entry.source, entry.holder,
                entry.member, entry.kind
        end
    end
    if entry and not rescanned then
        -- A player can rearrange a bag inside the cache window. A mismatched
        -- source invalidates the snapshot; it never proves the item is absent.
        locationCache[record] = nil
        return locate(record, row, true, lookup)
    end
    return nil
end

-- Ordinary discovery is cached and bounded. Only a transition that could
-- release work needs this complete, fresh inspection of authorized holders.
local function inspectCargo(record)
    local found, complete = {}, true
    local wanted = {}
    local wantedNative = {}
    for _, row in ipairs(record.items) do
        if not row.stored and not row.released then wanted[row.id],wantedNative[row.id] = row.itemType,row.nativeId end
    end
    local function inspect(root)
        if root == nil then complete = false return end
        local pending, seen, examined, containers = { root }, {}, 0, 0
        while #pending > 0 do
            local container = table.remove(pending)
            containers = containers + 1
            if seen[container] or containers > 64 then complete = false return end
            seen[container] = true
            local items, readable = U().call(container, "getItems")
            if not readable or items == nil then complete = false return end
            local count, counted = U().call(items, "size")
            if not counted and type(items) == "table" and type(items.size) ~= "function" then
                count = #items
                for index in pairs(items) do
                    if type(index) ~= "number" or index < 1 or index > count
                        or index ~= math.floor(index) then complete = false return end
                end
                counted = true
            end
            if not counted or type(count) ~= "number" or count ~= count
                or count < 0 or count ~= math.floor(count) or examined + count > 4096 then
                complete = false return
            end
            for index = 0, count - 1 do
                local item, read = U().call(items, "get", index)
                if not read and type(items) == "table" and type(items.get) ~= "function" then
                    item, read = items[index + 1], true
                end
                if not read or item == nil then complete = false return end
                examined = examined + 1
                if call(item, "getContainer") ~= container then complete = false return end
                local id = U().itemStableId(item, false)
                if wanted[id] and U().itemType(item) == wanted[id]
                    and (record.kind~="home" or call(item,"getID")==wantedNative[id]) then found[id] = true end
                local nested
                for _, method in ipairs({ "getItemContainer", "getInventory" }) do
                    local value, okay = U().call(item, method)
                    local hasMethod = U().hasMethod and U().hasMethod(item, method)
                        or type(item) == "table" and type(item[method]) == "function"
                    if not okay and hasMethod then complete = false return end
                    nested = nested or value
                end
                if nested then pending[#pending + 1] = nested end
            end
        end
    end
    for _, member in ipairs(record.members) do
        local registered = SC.Registry and SC.Registry.byId(member.id)
        local actor = registered and registered.actor
        if actor and not U().isDead(actor) then inspect(U().inventory(actor)) end
    end
    if record.carId ~= nil then
        local car = SC.Vehicle and SC.Vehicle.loadedBySqlId(record.carId)
        local _, trunk
        if car and SC.Vehicle.cargoPart then _, trunk = SC.Vehicle.cargoPart(car) end
        inspect(trunk)
    end
    return found, complete
end

local function woodMarker(item)
    local data = U().modData and U().modData(item) or call(item, "getModData")
    return data and data.LF_ExpeditionWood, data
end
local function ownsWood(record, row, item)
    if not woodRecord(record) then return true end
    local marker = woodMarker(item)
    return marker == nil or type(marker) == "table"
        and marker.tripId == record.tripId and marker.id == row.id
end
local function finishWoodStorage(record, row, item, storageId)
    if not ownsWood(record, row, item) then
        row.reason = "cargo_claim_changed"
        return false
    end
    local marker, data = woodMarker(item)
    if marker ~= nil and data then data.LF_ExpeditionWood = nil end
    row.stored, row.returned, row.storageId, row.reason = true, true, storageId, nil
    row.retryRemainingMs = 0
    retryClocks[row] = nil
    locationCache[record] = nil
    return true
end
local function exactIn(container, row)
    if not container then return nil end
    for _, item in ipairs(U().inventoryItems(container, 4096)) do
        if U().itemStableId(item, false) == row.id and U().itemType(item) == row.itemType
            and call(item, "getContainer") == container
            and U().inventoryContains(container, item) then return item end
    end
    return nil
end

local function exactOnFloor(destination, row, limit, nativeId)
    local square = U().gridSquare(destination.x, destination.y, destination.z)
    local objects = square and call(square, "getWorldObjects")
    local count
    if SC.NativeList and SC.NativeList.checkedSize then
        count = SC.NativeList.checkedSize(objects)
    elseif objects and U().listSize then
        count = U().listSize(objects)
    end
    if type(count) ~= "number" or count > limit then return nil, false end
    local complete = true
    for index = 0, count - 1 do
        local world = U().listGet(objects, index)
        local item = world and call(world, "getItem")
        local id = item and U().itemStableId(item, false)
        if not item or not id and not call(item, "getModData") then
            -- A temporarily unreadable entry is not evidence that cargo vanished.
            complete = false
        elseif id == row.id then
            local itemType = U().itemType(item)
            local actualId = nativeId and call(item, "getID")
            if not itemType or itemType == "" or nativeId and actualId == nil then
                complete = false
            elseif itemType == row.itemType and (not nativeId or actualId == nativeId) then
                local container, readable = U().call(item, "getContainer")
                if readable and container == nil and call(item, "getWorldItem") == world
                    and U().worldItemPresent(square, world) == true then return item, true end
                return nil, false
            end
        end
    end
    return nil, complete
end

local function finishTripDrop(record, row, item)
    if SC.FloorSort then SC.FloorSort.settleTripDrop(item) end
    row.released, row.reason = true, nil
    locationCache[record] = nil
end

local function restoreFinished()
    local persistence = SC.Persistence
    return type(persistence) ~= "table"
        or type(persistence.restoreStatus) ~= "function"
        or persistence.restoreStatus() == true
end

-- "unknown" covers a dormant or not-yet-respawned companion: its inventory
-- cannot be inspected, so nothing it might carry can be declared lost.
local function memberPresence(member)
    local registered = SC.Registry and SC.Registry.byId(member.id)
    local actor = registered and registered.actor
    if actor then
        if U().isDead(actor) then return "gone" end
        return "present", actor
    end
    if registered then
        local runtime = registered.runtime
        if type(runtime) == "table" and runtime.unrecoverable == true then
            return "gone"
        end
        return "unknown"
    end
    if not restoreFinished() then return "unknown" end
    local persistence = SC.Persistence
    if type(persistence) == "table" and type(persistence.isPending) == "function"
        and persistence.isPending(member.id) == true then return "unknown" end
    return "gone"
end

local function reconcileTripDrop(record, row)
    if not row.destination or woodRecord(record) then return false, true end
    local item, inspected = exactOnFloor(row.destination, row, 4096, row.nativeId)
    if item then
        for _, member in ipairs(record.members) do
            if memberPresence(member) == "unknown" then return false, false end
        end
        local held, complete = inspectCargo(record)
        if not complete or held[row.id] then return false, false end
        finishTripDrop(record, row, item)
        return true, true
    end
    return false, inspected
end
-- The destination is journalled before the native effect. A mutation followed
-- by an exception is reconciled by exact identity, never by making another log.
local function reconcileWoodStorage(record, row)
    local destination = row.destination
    if not woodRecord(record) or row.stored or row.released or not destination then return false end
    local item, storageId
    if destination.kind == "container" then
        for _, storage in ipairs(SC.BaseLife and SC.BaseLife.storageRows(nil, false) or {}) do
            if storage.id == destination.id then
                item = exactIn(SC.BaseLife.resolveContainer(storage), row)
                storageId = storage.id
                break
            end
        end
    else
        -- The journal records the tile at commit time. A later zone edit
        -- does not change the location of the original dropped item.
        item, storageId = exactOnFloor(destination, row, 128), destination.zoneId
    end
    if item then
        if locate(record, row) then
            row.reason = "cargo_ownership_ambiguous"
            return false
        end
        return finishWoodStorage(record, row, item, storageId)
    end
    return false
end

local function atBase(holder)
    if not SC.BaseLife then return false end
    return SC.BaseLife.isInside(holder) == true
        or SC.BaseLife.isInside(holder, "parking") == true
end

local function woodCarAtHome(record, car)
    if not woodRecord(record) or not car or record.carId == nil
        or not SC.Vehicle or SC.Vehicle.loadedBySqlId(record.carId) ~= car
        or type(SC.Vehicle.isStationary) ~= "function"
        or SC.Vehicle.isStationary(car) ~= true
        or call(car, "isEngineRunning") ~= false then return false end
    if atBase(car) then return true end
    if not SC.BaseLife or type(SC.BaseLife.withinWorkReach) ~= "function"
        or SC.BaseLife.withinWorkReach(car) ~= true then return false end
    -- A stopped owned car in the reach band is home only after an actual crew
    -- member has returned to camp. Passing the boundary outbound is not return.
    if record.returnedToBase == true then return true end
    for _, member in ipairs(record.members) do
        local registered = SC.Registry and SC.Registry.byId(member.id)
        if registered and registered.actor and not U().isDead(registered.actor)
            and atBase(registered.actor) then record.returnedToBase = true return true end
    end
    return false
end

local function returnedCarrierNearBase(record, actor)
    if not SC.BaseLife or type(SC.BaseLife.withinWorkReach) ~= "function"
        or SC.BaseLife.withinWorkReach(actor) ~= true then return false end
    -- A delivery may need a standing tile just beyond the marked camp edge.
    -- Only an item already credited at camp keeps that route alive; an
    -- expedition merely passing through the reach band must still return.
    for _, row in ipairs(record.items) do
        if row.returned and not row.stored and not row.released then
            local item, _, holder = locate(record, row)
            if item and holder == actor then return true end
        end
    end
    return false
end

local function homeTrunkReason(reason)
    if reason == "car_not_parked_at_base" then return "home_trunk_waiting_parking" end
    return safeReason(reason) or "trunk_transfer_unavailable"
end

local function homeTrunkReady(record, car)
    local unload = SC.VehicleUnload
    if not unload or not unload.eligible then return false, "trunk_transfer_unavailable" end
    if car == nil and SC.Vehicle and SC.Vehicle.loadedBySqlId then
        car = SC.Vehicle.loadedBySqlId(record.carId)
    end
    local ready, reason = unload.eligible(car, { homeVehicleId = record.carId })
    if ready == true then
        if atBase(car) then return true end
        return false, "home_trunk_waiting_parking"
    end
    return false, homeTrunkReason(reason)
end

function Integration.refresh(record)
    if record and record.kind=="fuel" then return SC.ExpeditionFuel.settleDelivery(record) end
    if not Integration.valid(record) then return false end
    local homeReady, homeReason
    for _, row in ipairs(record.items) do
        if not row.stored and not row.released then
            reconcileWoodStorage(record, row)
            reconcileTripDrop(record, row)
            local item, _, holder, member, kind = locate(record, row)
            local homeTrunk = record.kind == "home" and (kind == "trunk"
                or not item and row.carrierKind == "trunk" and not row.carrierId)
            if homeTrunk and homeReady == nil then
                homeReady, homeReason = homeTrunkReady(record, kind == "trunk" and holder or nil)
            end
            if item then
                if atBase(holder, kind) or homeTrunk and homeReady
                    or kind == "trunk" and woodCarAtHome(record, holder) then row.returned = true end
                if woodRecord(record) and atBase(holder) then record.returnedToBase = true end
                if kind == "trunk" then row.carrierKind = "trunk"
                elseif row.carrierKind ~= "trunk" then
                    row.carrierKind = "member"
                end
                row.carrierId = member and member.id or nil
                row.carrierName = member and member.name or "Car trunk"
                if homeTrunk then
                    if not homeReady then row.reason = homeReason
                    elseif row.reason == "home_trunk_waiting_parking" then row.reason = nil end
                elseif woodRecord(record) and not row.returned then row.reason = "cargo_pending"
                elseif record.kind ~= "home" and row.reason ~= "camp_overflow_full"
                    and (not woodRecord(record) or (remainingRetry(row) or 0) <= 0
                    and (remainingRetry(record) or 0) <= 0) then
                    row.reason = record.baseId == nil and "base_missing" or nil
                end
            elseif homeTrunk and not homeReady then
                row.reason = homeReason
            elseif row.stored or row.released then
                row.reason = nil
            elseif row.returned then
                row.reason = woodRecord(record) and "cargo_pending" or "item_no_longer_with_squad"
            else
                row.reason = woodRecord(record) and "cargo_pending" or "item_not_found"
            end
        end
    end
    return true
end

function Integration.woodDestinationAvailable(actor)
    local base = SC.BaseLife and SC.BaseLife.active and SC.BaseLife.active()
    if not base then return false, "wood_base_missing" end
    if SC.LogYard and SC.LogYard.hasZone and SC.LogYard.hasZone() then
        return true, "wood_log_yard_registered"
    end
    for _, zone in ipairs(base.zones or {}) do
        if zone.kind == "sorting_floor" then return true, "wood_storage_registered" end
    end
    for _, category in ipairs({ "construction", "general" }) do
        for _, storage in ipairs(SC.BaseLife.depositStorageRows(category)) do
            if storage.deposits ~= false then return true, "wood_storage_registered" end
        end
    end
    return false, "wood_storage_missing"
end

local function woodStoragePoint(storage)
    if woodFloor(storage.kind) then return storage end
    local object = SC.BaseLife.resolveObject and SC.BaseLife.resolveObject(storage)
    local x, y, z = U().position(object)
    if type(x) == "number" and type(y) == "number" and type(z) == "number" then
        return { x = x, y = y, z = z }
    end
end

local function nearWoodCar(car, point)
    return car and point and point.z == car.z
        and (point.x - car.x)^2 + (point.y - car.y)^2 <= 400
end

local function woodCarPoint(carId)
    local car = carId and SC.Vehicle and SC.Vehicle.loadedBySqlId(carId)
    if not car then return nil end
    local x, y, z = U().position(car)
    if type(x) == "number" and type(y) == "number" and type(z) == "number"
        and SC.Vehicle.isStationary(car) == true then return { x = x, y = y, z = z } end
end

local function nearestZonePoint(zone, point)
    return { x = math.max(zone.x1, math.min(math.floor(point.x), zone.x2)),
        y = math.max(zone.y1, math.min(math.floor(point.y), zone.y2)), z = zone.z }
end

local function visitZoneFrom(zone, center, radius, visit)
    for ring = 0, radius do
        for y = math.max(zone.y1, center.y - ring), math.min(zone.y2, center.y + ring) do
            for x = math.max(zone.x1, center.x - ring), math.min(zone.x2, center.x + ring) do
                if math.max(math.abs(x - center.x), math.abs(y - center.y)) == ring and visit(x, y) then
                    return true
                end
            end
        end
    end
    return false
end

local function overflowSquares(base, car)
    local squares = {}
    if not car or not SC.FloorSort or not SC.BaseLife.canPlaceLootOverflowFloor
        or SC.BaseLife.lootOverflowFloor() then return squares end
    for _, zone in ipairs(base.zones or {}) do
        if zone.kind == "area" and zone.z == car.z then
            local center = nearestZonePoint(zone, car)
            if nearWoodCar(car, center) then
                local settled = visitZoneFrom(zone, center, 4, function(x, y)
                    if not nearWoodCar(car, { x = x, y = y, z = zone.z }) then return false end
                    local square = U().gridSquare(x, y, zone.z)
                    if SC.FloorSort.clearOverflowTile(square) and SC.BaseLife.canPlaceLootOverflowFloor(square) then
                        squares[#squares + 1] = square
                    end
                    return #squares == 4
                end)
                if settled then return squares end
            end
        end
    end
    return squares
end

local function campLogRoute(car, target)
    return target and (nearWoodCar(car, target)
        or target.z == car.z and SC.BaseLife.isInside(target) == true)
end

-- Before departure, check whether the parked car has a plausible unloading
-- destination. Capacity and the route from the trunk are checked on return.
function Integration.woodReturnShuttleAvailable(actor, carId)
    local base = SC.BaseLife.active()
    local car = woodCarPoint(carId)
    if not base or not car then return false end
    for _, zone in ipairs(base.zones or {}) do
        if woodFloor(zone.kind) and campLogRoute(car, nearestZonePoint(zone, car)) then return true end
    end
    for _, category in ipairs({ "construction", "general" }) do
        for _, storage in ipairs(SC.BaseLife.depositStorageRows(category)) do
            if storage.deposits ~= false and campLogRoute(car, woodStoragePoint(storage)) then return true end
        end
    end
    return #overflowSquares(base, car) > 0
end

function Integration.summary(record)
    if record and record.kind=="fuel" then return SC.ExpeditionFuel.deliverySummary(record) end
    if not Integration.valid(record) then return nil end
    -- One live trunk lookup per report. Each receipt still checks its exact source.
    local lookup = record.carId and {} or nil
    local result = { version = record.version, kind = record.kind, tripId = record.tripId,
        carId = record.carId, trunkPending = 0, trunkUnverified = 0,
        requested = record.requested, collected = #record.items,
        requestedMode = record.requestedMode, requestMode = record.requestedMode,
        broughtBack = 0, returned = 0, carried = 0, stored = 0, dropped = 0, released = 0, unknown = 0, pending = 0,
        deliveryPending = false, complete = false, items = {}, members = {} }
    result.retryRemainingMs = remainingRetry(record)
    for _, row in ipairs(record.items) do
        if row.returned then result.broughtBack = result.broughtBack + 1 end
        if row.stored then result.stored = result.stored + 1
        elseif row.released and row.destination then result.dropped = result.dropped + 1
        elseif row.released then result.released = result.released + 1
        else
            result.pending = result.pending + 1
            local item, _, _, _, kind = locate(record, row, false, lookup)
            if item then
                result.carried = result.carried + 1
                if kind == "trunk" then result.trunkPending = result.trunkPending + 1 end
            else
                result.unknown = result.unknown + 1
                if row.carrierKind == "trunk" and not row.carrierId then
                    result.trunkUnverified = result.trunkUnverified + 1
                end
            end
        end
        result.items[#result.items + 1] = copyRow(row)
    end
    result.returned = result.broughtBack
    result.toolsPending = woodToolsPending and woodToolsPending(record) or false
    result.toolReason = record.toolReason
    result.trapLinePending = record.kind == "trap_line" and record.trapLine.phase ~= "delivered"
    result.trapLineReason = record.trapLineReason
    result.deliveryPending = result.pending > 0 or result.toolsPending or result.trapLinePending
    result.complete = not result.deliveryPending
    for _, member in ipairs(record.members) do
        local shortages = {}
        for key, amount in pairs(member.shortages) do shortages[key] = amount end
        result.members[#result.members + 1] = { id = member.id,
            name = member.name, dutyDone = member.dutyDone,
            dutyReason = member.dutyReason, shortages = shortages,
            expectedCommandSerial = member.commandSerial }
        local registered = SC.Registry and SC.Registry.byId(member.id)
        local command = registered and registered.actor and SC.Commands and SC.Commands.peek(registered.actor)
        result.members[#result.members].actualCommandSerial = command and command.commandSerial or nil
        local actor = registered and registered.actor
        if record.kind == "scout" and not member.dutyDone then
            result.deliveryPending, result.complete = true, false
        end
        if woodRecord(record) and result.pending > 0 and actor and not U().isDead(actor)
            and (woodRestPending(actor, stateFor(record, actor, false))
                or U().companionSeverelyExerted and U().companionSeverelyExerted(actor) and atBase(actor)) then
            result.woodStaminaWaiting = true
        end
        if record.kind == "home" then
            local row = result.members[#result.members]
            row.cleanupDone, row.cleanupReason, row.restocked = member.cleanupDone, member.cleanupReason, {}
            for category,count in pairs(member.restocked) do row.restocked[category] = count end
            if not member.cleanupDone or not member.dutyDone then
                result.deliveryPending, result.complete = true, false
            end
        end
    end
    return result
end

-- A borrowed axe stays owed while its borrower may still carry it. The loan
-- ends without a return once the borrower is gone, the borrower's whole
-- inventory was read without the exact axe (the player took it), or the
-- storage it came from is no longer marked. A loan nothing can repay must not
-- hold the trip record, and with it the axe's protection, forever.
local function woodLoansSettled(record, lostBase)
    local loans = record.woodWork and record.woodWork.loans
    if type(loans) ~= "table" then return true end
    local worker = SC.ExpeditionWood
    local base = SC.BaseLife
    for memberId, loan in pairs(loans) do
        local presence, actor = memberPresence({ id = memberId })
        local orphaned = restoreFinished() and base and type(base.storage) == "function"
            and type(loan) == "table" and base.storage(loan.storageId) == nil
        if not lostBase and presence ~= "gone" and not orphaned then
            if presence ~= "present" or not worker or type(worker.loanState) ~= "function"
                or worker.loanState(record.woodWork, memberId, actor) ~= "missing" then
                return false
            end
        end
    end
    return true
end

-- A trip record ends once nothing it waits for can still happen: an item
-- eaten, dropped or handed over before storage, a dead or reassigned
-- restocking member, or a camp that was moved. Without this the bounded
-- delivery list fills with records that can never finish.
function Integration.settle(record)
    local fuel = type(record) == "table" and record.kind == "fuel"
    if not fuel and not Integration.valid(record) then return true end
    local base = SC.BaseLife and SC.BaseLife.active and SC.BaseLife.active()
    local lostBase = restoreFinished() and (base == nil and "camp_missing"
        or record.baseId ~= nil and base.id ~= record.baseId
            and "camp_changed") or nil
    if fuel then
        local summary = SC.ExpeditionFuel.settleDelivery(record, lostBase)
        if not summary or summary.pending > 0 then return false end
        if not record.restock then return true end
    end
    local wood = woodRecord(record)
    -- Exact logs follow the same evidence rule as supply rows below: a log
    -- stays owed while any crew member is unknown or the trunk is unloaded,
    -- and is released only once every possible holder was inspected.
    if wood then Integration.refresh(record) end
    if record.kind == "home" and restoreFinished() and not SC.HomeTrip.campUnchanged(record.homeCamp) then lostBase = "camp_changed" end
    local settled, conclusive = true, true
    for _, member in ipairs(record.members) do
        local presence, actor = memberPresence(member)
        local trapWorker = record.kind == "trap_line" and record.trapLine.phase ~= "delivered"
            and member.id == record.trapLineLeaderId
        local restocking = record.restock and not member.dutyDone
        local command = (trapWorker or restocking) and actor and SC.Commands and SC.Commands.peek(actor)
        local newerOrder = command and tonumber(command.commandSerial) ~= member.commandSerial
            and command.order ~= "base_duty"
        if presence == "unknown" then conclusive = false end
        if trapWorker then
            if lostBase or presence == "gone" then
                record.trapLine.phase = "delivered"
                record.trapLineReason = lostBase or "member_unavailable"
            elseif newerOrder and SC.TrapLineWork and SC.TrapLineWork.deliveryDisposition
                and SC.TrapLineWork.deliveryDisposition(actor, record.trapLine) == "empty" then
                record.trapLine.phase, record.trapLineReason = "delivered", "trap_line_cargo_recovered"
            else
                if newerOrder then record.trapLineReason = "trap_line_new_player_order" end
                settled = false
            end
        end
        if restocking then
            if lostBase then
                member.dutyDone, member.dutyReason = true, lostBase
                if record.kind == "home" then member.cleanupDone, member.cleanupReason = true, lostBase end
            elseif presence == "gone" then
                member.dutyDone, member.dutyReason = true, "member_unavailable"
                if record.kind == "home" then member.cleanupDone, member.cleanupReason = true, "member_unavailable" end
            elseif newerOrder then
                member.dutyDone, member.dutyReason = true, "new_player_order"
                if record.kind == "home" then member.cleanupDone, member.cleanupReason = true, "new_player_order" end
            else
                settled = false
            end
        end
        if record.kind == "home" and not member.cleanupDone then settled = false end
    end
    if record.carId ~= nil and not (SC.Vehicle and SC.Vehicle.loadedBySqlId
        and SC.Vehicle.loadedBySqlId(record.carId)) then conclusive = false end
    local inspected, complete
    for _, row in ipairs(record.items) do
        if not row.stored and not row.released then
            local onFloor, checkedFloor = reconcileTripDrop(record, row)
            if onFloor then
                -- Native placement is now proven; no further carrier work.
            elseif lostBase then
                if not wood then row.destination = nil end
                row.reason, row.released = lostBase, true
            elseif locate(record, row) then
                settled = false
            elseif conclusive and checkedFloor then
                if inspected == nil then inspected, complete = inspectCargo(record) end
                if complete and not inspected[row.id] then
                    if not wood then row.destination = nil end
                    row.reason = row.returned and "item_no_longer_with_squad" or "item_not_found"
                    row.released = true
                else settled = false end
            else
                settled = false
            end
        end
    end
    if wood and settled then settled = woodLoansSettled(record, lostBase) end
    return settled
end

local function accessFailure(reason)
    return type(reason) == "string" and (reason == "no_interaction_targets"
        or reason == "no_reachable_interaction_target"
        or reason == "invalid_destination"
        or reason == "engine_path_rejected"
        or reason == "work_path_outside_camp"
        or reason == "navigation_unavailable"
        or reason == "base_storage_action_rejected"
        or string.sub(reason, 1, 13) == "path_blocked:")
end

local function approachTimedOut(state, actor, storage, row)
    local now = U().nowMs()
    local x, y, z = U().position(actor)
    local watch = state.deliveryApproach
    if not watch or watch.storageId ~= storage.id or watch.itemId ~= row.id
        or now < watch.at then
        state.deliveryApproach = {
            storageId = storage.id, itemId = row.id,
            x = x, y = y, z = z, at = now,
        }
        return false
    end
    if x ~= nil and y ~= nil and watch.x ~= nil and watch.y ~= nil
        and z == watch.z
        and (x - watch.x) ^ 2 + (y - watch.y) ^ 2 >= 0.75 ^ 2 then
        watch.x, watch.y, watch.z, watch.at = x, y, z, now
        return false
    end
    -- Storage routes can spend up to 75 seconds planning a valid door detour,
    -- or up to 150 seconds for exact Home cargo. Give the carrier time to walk
    -- the result before declaring the container unreachable.
    return now - watch.at >= 180000
end

local function canOverflow(reason)
    return reason == "matching_storage_missing" or reason == "matching_storage_full"
        or reason == "matching_storage_unreachable" or reason == "storage_route_unknown"
        or reason == "base_storage_deposits_disabled"
end

local function shelfAccessSignature(actor, object)
    local topology = SC.Topology
    local square = object and U().squareOf(object)
    if not square or not topology or not topology.localSignature then return nil end
    local x, y, z = U().position(square)
    if x == nil then return nil end
    local parts = { topology.localSignature(actor, square) }
    for _, offset in ipairs({ { -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 } }) do
        local side = U().gridSquare(x + offset[1], y + offset[2], z)
        if side then
            parts[#parts + 1] = tostring(U().squareOccupyingObject(side))
                .. ":" .. topology.localSignature(actor, side)
        else
            parts[#parts + 1] = "unloaded"
        end
    end
    return table.concat(parts, "|")
end

local function rememberShelfRouteFailure(state, actor, id, object)
    state.shelfFailures = state.shelfFailures or {}
    state.shelfFailures[id] = { object = object, expiresAt = U().nowMs() + SHELF_ROUTE_RETRY_MS,
        signature = shelfAccessSignature(actor, object) }
end

local function learnedShelfRouteFailure(state, actor, id, object)
    local failure = state.shelfFailures and state.shelfFailures[id]
    if not failure then return false end
    -- Expiry gives the next receipt a fresh search. It cannot invalidate an
    -- ongoing floor transfer by itself. Changed access still cancels the drop.
    local committing = state.floor and state.floor.transaction
    if failure.object ~= object or U().nowMs() >= failure.expiresAt and not committing
        or failure.signature ~= shelfAccessSignature(actor, object) then
        state.shelfFailures[id] = nil
        return false
    end
    return true
end

local function shelfApproachFailed(state, route, actor, storage, reason)
    route.selected, state.navigationChoice = nil, nil
    if reason == "expedition_storage_approach_timeout"
        or accessFailure(reason) and reason ~= "invalid_destination" and reason ~= "navigation_unavailable"
            and reason ~= "base_storage_action_rejected" then
        rememberShelfRouteFailure(state, actor, storage.id, SC.BaseLife.resolveObject(storage))
    else
        route.failed[storage.id] = true
    end
end

local function storageRouteFor(state, row)
    state.storageRoutes = state.storageRoutes or {}
    local route = state.storageRoutes[row.id]
    if not route then
        route = { failed = {}, diagnostics = Integration.traceStorageRoutes and {} or nil }
        state.storageRoutes[row.id] = route
    end
    return route
end

function Integration.storageRouteProgress(record, actor)
    local state = record and actor and stateFor(record, actor, false)
    local route = state and state.storageRoutes and state.storageRoutes[state.currentReceiptId]
    return route and route.diagnostics, state and state.currentReceiptId
end

local function deliveryCategory(item, supplyCategory)
    local category, certain = SC.BaseWork.classifyItem(item)
    if category == "food" or category == "fresh_food" then
        return SC.BaseLife.foodDepositCategory(item)
    elseif supplyCategory and certain == false and SC.SupplyCategories.matchesAdded(supplyCategory, item) == true then
        return SC.SupplyCategories.byId(supplyCategory).storage
    end
    return category
end

local function selectStorage(actor, item, state, homeReceipt, fromTrunk, forage, supplyCategory, capacityOnly, route)
    if not SC.BaseWork or not SC.BaseLife then return nil, nil, "base_unavailable" end
    local category = deliveryCategory(item, supplyCategory)
    local rows = forage and SC.ForagerWork and SC.ForagerWork.depositRows(item)
        or SC.BaseLife.depositStorageRows(category)
    if not (forage and SC.ForagerWork) then
        if category == "food" or category == "fresh_food" then
            local other = category == "food" and "fresh_food" or "food"
            for _, storage in ipairs(SC.BaseLife.depositStorageRows(other)) do rows[#rows + 1] = storage end
        end
        if category ~= "general" then
            for _, storage in ipairs(SC.BaseLife.depositStorageRows("general")) do rows[#rows + 1] = storage end
        end
    end
    if #rows == 0 then return nil, nil, "matching_storage_missing" end
    local unavailable = "matching_storage_full"
    local choices, routeFailed = {}, false
    local retained = homeReceipt and state.homeStorage or route and route.selected
    if retained and (retained.receipt ~= homeReceipt or retained.item ~= item
        or retained.category ~= category) then retained = nil end
    for _, storage in ipairs(rows) do
        local container = SC.BaseLife.resolveContainer(storage)
        if container then
            local accepts, depositReason = SC.BaseLife.storageAcceptsDeposit(storage, container)
            local room, roomReason
            if SC.WorkTransport and SC.WorkTransport.hasRoom then
                room, roomReason = SC.WorkTransport.hasRoom(container, actor, item)
            end
            if accepts == true and room == true then
                local blocked = not route and state.blockedStorage
                    and (state.blockedStorage[storage.id] or 0) > U().nowMs()
                local object = route and SC.BaseLife.resolveObject and SC.BaseLife.resolveObject(storage)
                if route and (route.failed[storage.id] or learnedShelfRouteFailure(state, actor, storage.id, object)) then
                    routeFailed = true
                elseif capacityOnly then
                    return storage, container
                elseif blocked then
                    unavailable = "matching_storage_unreachable"
                elseif not SC.Navigation
                    or type(SC.Navigation.selectInteraction) ~= "function"
                    or type(SC.BaseLife.resolveObject) ~= "function" then
                    return storage, container
                else
                    object = object or SC.BaseLife.resolveObject(storage)
                    if object then
                        local tier = storage.category == category and 1 or storage.category == "general" and 3 or 2
                        -- Keep the chosen shelf across transfer and approach polls.
                        if retained and retained.storageId == storage.id
                            and retained.container == container and retained.object == object
                            and (not choices[1] or choices[1].tier >= tier) then
                            return storage, container
                        end
                        choices[#choices + 1] = {
                            id = storage.id, object = object, storage = storage, container = container,
                            tier = tier,
                        }
                    else unavailable = "matching_storage_unloaded" end
                end
            elseif homeReceipt and accepts ~= true then
                unavailable = safeReason(depositReason) or "base_storage_deposits_disabled"
            elseif room == nil or roomReason == "capacity_unavailable" then
                unavailable = "matching_storage_unloaded"
            end
        else
            unavailable = "matching_storage_unloaded"
        end
    end
    if routeFailed then unavailable = "matching_storage_unreachable" end
    if capacityOnly then return nil, nil, unavailable end
    if state.homeStorage or route and route.selected then
        state.homeStorage, state.navigationChoice = nil, nil
        if route then route.selected = nil end
    end
    if #choices == 0 then return nil, nil, unavailable end
    local selected, reason
    if homeReceipt and #choices == 1 and U().directInteractionAccess and SC.BaseLife.withinWorkReach
        and SC.BaseLife.withinWorkReach(actor) == true then
        local choice = choices[1]
        local atStorage, targets = U().directInteractionAccess(actor, choice.object)
        if atStorage then
            selected = choice
        elseif targets and #targets > 0 then
            if not fromTrunk then
                -- The deposit action will approach with the item already in hand.
                selected = choice
            elseif SC.Navigation.requestAny then
                -- Prove physical access to the sole destination before fetching
                -- a trunk item. The normal work route owns the approach.
                local moving, approachReason = SC.Navigation.requestAny(actor, targets, "walk", {
                    action = "move_to_base_storage", targetSquare = U().squareOf(choice.object),
                    object = choice.object, requireSameSquare = true, arrivalDistance = 0.35,
                    workCampOnly = true, workReach = true, movementPriority = 60,
                    continuousApproach = true, stationaryFastRoute = true, workRouteClass = "storage",
                    homeCargoRoute = true,
                })
                if moving == true and (not route or not approachTimedOut(state, actor, choice.storage, homeReceipt)) then
                    return nil, nil, "storage_route_pending"
                end
                if route then shelfApproachFailed(state, route, actor, choice.storage, approachReason) end
                if approachReason == "path_blocked:budget_exhausted" then
                    return nil, nil, "storage_route_unknown"
                end
                return nil, nil, "matching_storage_unreachable"
            end
        end
    end
    if not selected then
        local now = U().nowMs()
        if route then route.startedAt = route.startedAt or now end
        if route and route.diagnostics then route.diagnostics.receiptAge = now - route.startedAt end
        local deadline = route and now - route.startedAt >= STORAGE_SURVEY_MS
        if deadline then
            reason = "unknown"
            for _, choice in ipairs(choices) do route.failed[choice.id] = true end
            if route.diagnostics then route.diagnostics.result = "receipt_deadline" end
        else
            selected, reason = SC.Navigation.selectInteraction(actor, state,
                "expedition_delivery:" .. tostring(state.currentReceiptId), choices,
                { nodeBudget = 1800, workCampOnly = true, workReach = true,
                    deliverySurvey = route ~= nil, diagnostics = route and route.diagnostics })
        end
        local survey = route and state.navigationChoice
        if survey and reason ~= "pending" then
            local batchExpired = survey.job and (deadline or reason == "unknown")
                and now - (survey.batchAt or now) >= 15000
            for _, choice in ipairs(choices) do
                local index = survey.order and survey.order[choice.id]
                if selected ~= choice and (survey.failedChoices and survey.failedChoices[choice.id]
                    or batchExpired and index and index >= survey.batchStart and index < survey.batch) then
                    rememberShelfRouteFailure(state, actor, choice.id, choice.object)
                end
            end
        end
    end
    if selected then
        if homeReceipt or route then
            local destination = { receipt = homeReceipt, item = item,
                category = category, storageId = selected.storage.id,
                container = selected.container, object = selected.object }
            if homeReceipt then state.homeStorage = destination
            else route.selected = destination end
            if route then route.startedAt = nil end
        end
        return selected.storage, selected.container
    end
    if reason == "pending" then return nil, nil, "storage_route_pending" end
    if route then state.navigationChoice = nil end
    if reason == "unknown" then return nil, nil, "storage_route_unknown" end
    return nil, nil, "matching_storage_unreachable"
end

local function woodFloorId(kind, zoneId, x, y, z)
    return kind .. ":" .. tostring(zoneId) .. ":" .. x .. ":" .. y .. ":" .. z
end

local function woodFloorHasRoom(square)
    local contents = square and SC.LogYard and SC.LogYard.contents(square, true)
    if not contents then return false, "matching_storage_unloaded" end
    if contents.splitPending then return false, "log_yard_split_pending" end
    if contents.units >= 4 then return false, "matching_storage_full" end
    return true
end

local function selectWoodStorage(actor, item, state, carId, overloaded)
    local base, car = SC.BaseLife.active(), woodCarPoint(carId)
    if not base then return nil, nil, "matching_storage_missing" end
    local x, y, z = U().position(actor)
    if x == nil then return nil, nil, "matching_storage_unreachable" end
    local origin = car or { x = x, y = y, z = z }
    local choices, now = {}, U().nowMs()
    local function available(id)
        return not state.blockedStorage or (state.blockedStorage[id] or 0) <= now
    end
    local function tierFor(target, tier)
        if not overloaded or nearWoodCar(car, target) then return tier end
        if target and target.z == origin.z and SC.BaseLife.isInside(target) == true then return tier + 5 end
    end
    local function add(storage, object, container, tier)
        if tier and available(storage.id) then
            choices[#choices + 1] = { id = storage.id, object = object, tier = tier,
                storage = storage, container = container }
        end
    end

    if SC.LogYard and SC.LogYard.select then
        local function addYard(tier)
            local yard = SC.LogYard.select(actor, nil, function(square, zone)
                local x, y, z = U().position(square)
                return tierFor({ x = x, y = y, z = z }, 1) == tier
                    and available(woodFloorId("log_yard", zone.id, x, y, z))
            end)
            if yard then
                yard.id = woodFloorId(yard.kind, yard.zoneId, yard.x, yard.y, yard.z)
                add(yard, yard.square, yard.square, tier)
            end
        end
        addYard(1)
        if overloaded then addYard(6) end
    end
    local unavailable = "matching_storage_missing"
    for index, category in ipairs({ "construction", "general" }) do
        for _, storage in ipairs(SC.BaseLife.depositStorageRows(category)) do
            local object = SC.BaseLife.resolveObject and SC.BaseLife.resolveObject(storage)
            local container = object and SC.BaseLife.resolveContainer(storage)
            if not available(storage.id) then unavailable = "matching_storage_unreachable"
            elseif not container then unavailable = "matching_storage_unloaded"
            elseif SC.BaseLife.storageAcceptsDeposit(storage, container) == true
                and SC.WorkTransport.hasRoom(container, actor, item) == true then
                local ox, oy, oz = U().position(object)
                if ox ~= nil then
                    add(storage, object, container, tierFor({ x = ox, y = oy, z = oz }, index + 1))
                end
            else unavailable = "matching_storage_full" end
        end
    end
    local function addFloor(square, zone, tier)
        if not square then return false end
        local x, y, z = U().position(square)
        local point = { x = x, y = y, z = z }
        local id = woodFloorId("sorting_floor", zone and zone.id, x, y, z)
        tier = tierFor(point, tier)
        if not tier or not available(id) then return false end
        local room, reason = woodFloorHasRoom(square)
        if not room then unavailable = reason return false end
        add({ kind = "sorting_floor", zoneId = zone and zone.id, id = id,
            x = x, y = y, z = z }, square, square, tier)
        return true
    end
    if SC.FloorSort then
        for _, zone in ipairs(base.zones or {}) do
            if zone.kind == "sorting_floor" then
                local added = 0
                local center = nearestZonePoint(zone, origin)
                local radius = math.max(center.x - zone.x1, zone.x2 - center.x,
                    center.y - zone.y1, zone.y2 - center.y)
                visitZoneFrom(zone, center, radius, function(sx, sy)
                    if addFloor(SC.FloorSort.sortingTile(zone.id, sx, sy, zone.z),
                        zone, zone.lootOverflow and 5 or 4) then added = added + 1 end
                    return added == 4
                end)
            end
        end
        for _, square in ipairs(overflowSquares(base, car)) do addFloor(square, nil, 5) end
    end
    if #choices == 0 then return nil, nil, unavailable end
    local navigation = SC.Navigation
    if not navigation or not navigation.selectInteraction then
        if not overloaded and choices[1].storage.zoneId then return choices[1].storage, choices[1].container end
        return nil, nil, "matching_storage_unreachable"
    end
    local selected, reason, route = navigation.selectInteraction(actor, state,
        "wood_delivery:" .. tostring(state.currentReceiptId), choices,
        { nodeBudget = 1800, workCampOnly = true, workReach = true, retainRoute = true })
    if not selected or overloaded and reason ~= "selected" then
        if reason == "pending" then return nil, nil, "storage_route_pending" end
        if reason == "unknown" then return nil, nil, "storage_route_unknown" end
        return nil, nil, "matching_storage_unreachable"
    end
    local storage, container = selected.storage, selected.container
    if storage.kind == "sorting_floor" and not storage.zoneId then
        local zone = SC.BaseLife.ensureLootOverflowFloor(container)
        if not zone or SC.FloorSort.sortingTile(zone.id, storage.x, storage.y, storage.z) ~= container then
            return nil, nil, "matching_storage_unreachable"
        end
        storage.zoneId = zone.id
        storage.id = woodFloorId(storage.kind, zone.id, storage.x, storage.y, storage.z)
    end
    return storage, container, nil, route
end

local function rememberWoodDestination(row, storage)
    if woodFloor(storage.kind) then
        row.destination = { kind = storage.kind, zoneId = storage.zoneId,
            x = storage.x, y = storage.y, z = storage.z }
    else row.destination = { kind = "container", id = storage.id } end
end

local function approachWoodStorage(actor, state, object, targets, reason)
    if not targets or #targets == 0 then return false, reason or "no_interaction_targets" end
    if not SC.Navigation or not SC.Navigation.requestAny then return false, "navigation_unavailable" end
    return SC.Navigation.requestAny(actor, targets, "walk", {
        action = "expedition_wood_storage", targetSquare = U().squareOf(object), object = object,
        arrivalDistance = 0.35, requireSameSquare = true, continuousApproach = true,
        workCampOnly = true, workReach = true, movementPriority = 60,
        stationaryFastRoute = true, workRouteClass = "storage",
        interactionRouteReceipt = state.woodDrop and state.woodDrop.route,
        interactionRouteOwner = state,
    })
end

local function woodDeposit(actor, state, storage, destination, item, source, record, row)
    local root = U().inventory(actor)
    if not sourceWithin(source, root) or not U().inventoryContains(source, item)
        or call(item, "getContainer") ~= source or not ownsWood(record, row, item) then
        return false, "wood_cargo_ownership_changed"
    end
    local checked = state.woodDrop and state.woodDrop.checkedPoint
    if checked then
        local current = woodStoragePoint(storage)
        if not current or current.x ~= checked.x or current.y ~= checked.y or current.z ~= checked.z then
            return false, "base_storage_changed"
        end
    end
    if woodFloor(storage.kind) then
        local square = woodFloorSquare(storage)
        if not square then return false, "base_storage_unloaded" end
        if not woodFloorHasRoom(square) then return false, "destination_full" end
        local atFloor, targets, why = U().directInteractionAccess(actor, square)
        if atFloor ~= true then
            return approachWoodStorage(actor, state, square, targets, why)
        end
        rememberWoodDestination(row, storage)
        local dropped, world = U().dropItem(source, square, item)
        if not U().inventoryContains(source, item) and call(item, "getContainer") == nil
            and world and call(world, "getItem") == item and call(item, "getWorldItem") == world
            and U().worldItemPresent(square, world) == true then
            if storage.kind == "log_yard" and SC.LogYard.arrange then SC.LogYard.arrange(square) end
            return true, "wood_supply_deposited"
        end
        if reconcileWoodStorage(record, row) then
            if storage.kind == "log_yard" and SC.LogYard.arrange then SC.LogYard.arrange(square) end
            return true, "wood_supply_deposited"
        end
        return false, dropped and "wood_drop_unverified" or world or "wood_drop_failed"
    end
    if SC.BaseLife.storageAcceptsDeposit(storage, destination) ~= true
        or SC.BaseLife.resolveContainer(storage) ~= destination then
        return false, "base_storage_deposits_disabled"
    end
    local object = SC.BaseLife.resolveObject and SC.BaseLife.resolveObject(storage)
    if not object then return false, "base_storage_unloaded" end
    local atStorage, targets, why = U().directInteractionAccess(actor, object)
    if atStorage ~= true then
        return approachWoodStorage(actor, state, object, targets, why)
    end
    local native = SC.NativeActions
    if not native or not native.visualStatus then return false, "wood_storage_animation_unavailable" end
    if state.visualAt ~= nil then
        if state.storageVisualToken ~= nil and native.visualToken
            and native.visualToken(actor, "loot_container") ~= state.storageVisualToken then
            state.visualAt, state.storageVisualToken = nil, nil
            return false, "wood_storage_visual_changed"
        end
        local status = native.visualStatus(actor, "loot_container")
        if status == "active" then return true, "base_storage_looting" end
        state.visualAt, state.storageVisualToken = nil, nil
        if status ~= "completed" then return false, "wood_storage_animation_" .. tostring(status) end
        if native.clearVisual then native.clearVisual(actor) end
    else
        if SC.Navigation and SC.Navigation.cancel then SC.Navigation.cancel(actor, "wood_storage_interaction") end
        if native.stopDirect then native.stopDirect(actor) elseif U().stop then U().stop(actor) end
        if U().move(actor, "walk", { action = "loot_container", container = destination,
            item = item, baseStorage = true }) ~= true then return false, "base_storage_action_rejected" end
        local status = native.visualStatus(actor, "loot_container")
        if status == "active" then
            state.visualAt = U().nowMs()
            state.storageVisualToken = native.visualToken and native.visualToken(actor, "loot_container")
            return true, "base_storage_looting"
        end
        if status ~= "completed" then return false, "wood_storage_animation_" .. tostring(status) end
        if native.clearVisual then native.clearVisual(actor) end
    end
    if SC.BaseLife.storageAcceptsDeposit(storage, destination) ~= true then return false, "base_storage_deposits_disabled" end
    local room, why = SC.WorkTransport.hasRoom(destination, actor, item)
    if room ~= true then return false, why or "destination_full" end
    rememberWoodDestination(row, storage)
    local moved, reason = SC.WorkTransport.transferVerified(source, destination, item, actor)
    if moved == true and U().inventoryContains(destination, item)
        and call(item, "getContainer") == destination and not U().inventoryContains(source, item) then
        return true, "wood_supply_deposited"
    end
    if reconcileWoodStorage(record, row) then return true, "wood_supply_deposited" end
    return false, reason or "wood_deposit_unverified"
end

local function itemForWorker(record, actor, state)
    if woodRecord(record) and (remainingRetry(record) or 0) > 0 then return nil end
    local homeReady, homeReason, floorRow, floorItem, floorSource, floorHolder, floorKind, floorIndex
    local start = state and state.searchReceiptIndex or 1
    for offset = 0, #record.items - 1 do
        local index = (start + offset - 1) % #record.items + 1
        local row = record.items[index]
        if not row.stored and not row.released and (not state or not state.retryByReceipt
            or (state.retryByReceipt[row.id] or 0) <= U().nowMs())
            and (remainingRetry(row) or 0) <= 0 then
            local item, source, holder, _, kind = locate(record, row)
            local available = item and holder == actor
            if record.kind == "home" and (kind == "trunk"
                or not item and row.carrierKind == "trunk" and not row.carrierId) then
                if homeReady == nil then
                    homeReady, homeReason = homeTrunkReady(record, kind == "trunk" and holder or nil)
                end
                if not homeReady then row.reason = homeReason
                elseif item then available = true end
            elseif item and kind == "trunk" and (atBase(holder) or woodCarAtHome(record, holder)) then
                available = true
            end
            if available then
                local floor = state and state.floor
                if not state or not state.floorReceipts or not state.floorReceipts[row.id]
                    or floor and floor.row == row and floor.transaction then
                    return row, item, source, holder, kind, index
                end
                if not floorRow then
                    floorRow, floorItem, floorSource, floorHolder, floorKind, floorIndex =
                        row, item, source, holder, kind, index
                end
            end
        end
    end
    return floorRow, floorItem, floorSource, floorHolder, floorKind, floorIndex
end

function Integration.retry(record, receiptId)
    if record and record.kind=="fuel" then return SC.ExpeditionFuel.retryDelivery(record) end
    if not Integration.valid(record) then return false, "invalid_delivery_record" end
    local found = receiptId == nil
    if receiptId ~= nil then
        for _, row in ipairs(record.items) do
            if not row.stored and not row.released and row.id == receiptId then found = true break end
        end
    end
    if not found then return false, "delivery_receipt_missing" end
    if record.kind == "trap_line" and record.trapLine.phase ~= "delivered" then
        local presence, actor = memberPresence({ id = record.trapLineLeaderId })
        if presence ~= "present" then return false, "member_unavailable" end
        local command = SC.Commands and SC.Commands.peek(actor)
        for _, member in ipairs(record.members) do
            if member.id == record.trapLineLeaderId then
                member.commandSerial = tonumber(command and command.commandSerial) or member.commandSerial
                break
            end
        end
        record.trapLineReason = nil
    end
    if woodRecord(record) then
        record.retryRemainingMs = 0
        retryClocks[record] = nil
    end
    for _, row in ipairs(record.items) do
        if not row.stored and not row.released and (receiptId == nil or receiptId == row.id) then
            if row.retryRemainingMs ~= nil then row.retryRemainingMs = 0 end
            retryClocks[row] = nil
            row.reason = nil
        end
    end
    for _, bucket in pairs(states) do
        local state = bucket.byId[record.tripId]
        if state then
            if receiptId then state.retryByReceipt[receiptId] = nil
            else state.retryByReceipt = {} end
            state.blockedStorage, state.woodStorage, state.shelfFailures = nil, nil, nil
            if state.storageRoutes then
                if receiptId then state.storageRoutes[receiptId] = nil
                else state.storageRoutes = nil end
            end
            if not receiptId or state.currentReceiptId == receiptId then state.navigationChoice = nil end
            if record.kind == "trap_line" then state.trapRetryAt = nil end
            if record.kind == "home" and (receiptId == nil or state.homeStorage
                and state.homeStorage.receipt.id == receiptId) then
                state.homeStorage, state.navigationChoice = nil, nil
            end
        end
    end
    locationCache[record] = nil
    return true, "delivery_retry_queued"
end

local function memberFor(record, actor)
    local members = type(record) == "table" and record.members
    if type(members) ~= "table" or #members > 4 then return nil end
    local id = U().idOf(actor)
    if id == nil then return nil end
    for _, member in ipairs(members) do
        if type(member) == "table" and member.id == id then return member end
    end
    return nil
end

woodToolsPending = function(record, actor)
    if not woodRecord(record) or not record.woodWork then return false end
    local id = actor and U().idOf(actor)
    if SC.ExpeditionWood and SC.ExpeditionWood.toolsPending then
        if id then return SC.ExpeditionWood.toolsPending(record.woodWork, id) == true end
        for _, member in ipairs(record.members) do
            if SC.ExpeditionWood.toolsPending(record.woodWork, member.id) then return true end
        end
        return false
    end
    local loans = record.woodWork.loans
    if type(loans) ~= "table" then return false end
    if id then return loans[id] ~= nil end
    for _ in pairs(loans) do return true end
    return false
end

local function returnWoodTools(record, actor)
    if not woodToolsPending(record, actor) then return true, "wood_tools_returned", true end
    local worker = SC.ExpeditionWood
    if not worker or not worker.returnTools then return false, "wood_tool_return_unavailable", false end
    local roster = {}
    for _, member in ipairs(record.members) do
        local registered = SC.Registry and SC.Registry.byId(member.id)
        roster[#roster + 1] = { id = member.id, name = member.name, actor = registered and registered.actor }
    end
    return worker.returnTools(actor, { missionId = record.tripId, wood = record.woodWork,
        roster = roster, carId = record.carId, phase = "return_tools" })
end

local function woodDeliveryReach(record, actor)
    if not woodRecord(record) or not SC.BaseLife.withinWorkReach
        or SC.BaseLife.withinWorkReach(actor) ~= true then return false end
    if woodToolsPending(record, actor) then return true end
    local car = record.carId and SC.Vehicle and SC.Vehicle.loadedBySqlId(record.carId)
    if not woodCarAtHome(record, car) then return false end
    for _, row in ipairs(record.items) do
        if not row.stored and not row.released then
            local item, _, holder, _, kind = locate(record, row)
            if item and kind == "trunk" and holder == car then return true end
        end
    end
    return false
end

local function homeDeliveryReach(record, actor)
    if record.kind ~= "home" or record.carId == nil
        or not SC.BaseLife or type(SC.BaseLife.withinWorkReach) ~= "function"
        or SC.BaseLife.withinWorkReach(actor) ~= true then return false end
    local member = memberFor(record, actor)
    local registered = member and SC.Registry and SC.Registry.byId(member.id)
    if not registered or registered.actor ~= actor then return false end
    local car = SC.Vehicle and SC.Vehicle.loadedBySqlId and SC.Vehicle.loadedBySqlId(record.carId)
    if not car or SC.BaseLife.withinWorkReach(car) ~= true
        or not homeTrunkReady(record, car) then return false end
    -- The assigned worker can cross the bounded gap to its actual parked
    -- cargo before pickup. A car, a completed row, or an item in another
    -- holder alone cannot keep this delivery owner alive outside camp.
    for _, row in ipairs(record.items) do
        if not row.stored and not row.released then
            local item, _, holder, _, kind = locate(record, row)
            if item and holder == car and kind == "trunk"
                and call(item, "getID") == row.nativeId and U().itemType(item) == row.itemType then return true end
        end
    end
    return false
end

local function woodTakeExact(record, actor, item, source, state, row)
    if not ownsWood(record, row, item) then return false, "wood_cargo_ownership_changed" end
    local car = record.carId and SC.Vehicle and SC.Vehicle.loadedBySqlId(record.carId)
    if not woodCarAtHome(record, car) then return false, "cargo_pending" end
    local logging, worker = SC.LoggingWork, SC.ExpeditionWood
    if not logging or not logging.cargo or not worker or not worker.carryDestination then
        return false, "wood_cargo_transfer_unavailable"
    end
    local vehicle, trunk, why, handled = logging.cargo(actor, record.carId, state, nil,
        { action = "move_to_car_trunk", workCampOnly = true, workReach = true, movementPriority = 60,
            stationaryFastRoute = true, workRouteClass = "storage" })
    if not vehicle then
        local moving = handled == true or why == "wood_approaching" or why == "wood_unlocking_trunk"
            or why == "pending" or why == "arrived"
        return moving, why
    end
    if vehicle ~= car or not woodCarAtHome(record, vehicle)
        or call(item, "getContainer") ~= source or not sourceWithin(source, trunk)
        or U().inventoryContains(source, item) ~= true then
        return false, "wood_cargo_ownership_changed"
    end
    local destination, reason = worker.carryDestination(actor, item)
    local overloaded = not destination
    if overloaded then destination, reason = worker.returnLogDestination(actor, item) end
    if not destination then return false, reason or "wood_carry_capacity" end
    if not sourceWithin(destination, U().inventory(actor)) then return false, "wood_carrier_changed" end
    -- Survey from the actual trunk interaction tile. In particular, an
    -- overloaded carrier must have a reachable same-floor deposit first.
    local storage, container, routeReason, route = selectWoodStorage(actor, item, state, record.carId, overloaded)
    if not storage then
        if routeReason == "storage_route_pending" then return true, routeReason end
        record.retryRemainingMs = WOOD_RETRY_MS
        retryClocks[record] = U().nowMs()
        return false, routeReason
    end
    local native = SC.NativeActions
    if not native or not native.visualStatus then return false, "wood_cargo_animation_unavailable" end
    if state.receiptItem ~= item then
        if U().move(actor, "walk", { action = "loot_container", container = trunk,
            item = item, baseStorage = true }) ~= true then return false, "car_trunk_action_rejected" end
        local status = native.visualStatus(actor, "loot_container")
        if status ~= "active" and status ~= "completed" then return false, "car_unload_visual_" .. tostring(status) end
        state.receiptItem = item
        state.receiptVisualToken = native.visualToken and native.visualToken(actor, "loot_container")
        return true, "car_trunk_looting"
    end
    if state.receiptVisualToken ~= nil and native.visualToken
        and native.visualToken(actor, "loot_container") ~= state.receiptVisualToken then
        state.receiptItem, state.receiptVisualToken = nil, nil
        return false, "car_trunk_visual_changed"
    end
    local status = native.visualStatus(actor, "loot_container")
    if status == "active" then return true, "car_trunk_looting" end
    state.receiptItem, state.receiptVisualToken = nil, nil
    if status ~= "completed" then return false, "car_unload_visual_" .. tostring(status) end
    if native.clearVisual then native.clearVisual(actor) end
    local moved, failure = SC.WorkTransport.transferVerified(source, destination, item, actor)
    if call(item, "getContainer") == destination and U().inventoryContains(destination, item) == true
        and U().inventoryContains(source, item) ~= true then
        state.woodDrop = { storage = storage, container = container, route = route,
            checkedPoint = overloaded and woodStoragePoint(storage) or nil }
        return true, "car_item_carried"
    end
    return false, failure or (moved and "car_receipt_transfer_unverified" or "wood_cargo_transfer_failed")
end

local function safeSupply(item, category, actor)
    if category == "food" then
        return SC.Needs and SC.Needs.isSafeFoodItem
            and SC.Needs.isSafeFoodItem(item) == true
    elseif category == "water" then
        return SC.Needs and SC.Needs.isSafeWaterItem
            and SC.Needs.isSafeWaterItem(item) == true
    elseif category == "medicine" then
        local itemType = U().itemType(item)
        if SC.Logistics.itemCategory(item) ~= "medicine"
            or type(itemType) == "string"
                and string.find(string.lower(itemType), "dirty", 1, true)
            or call(item, "isDirty") == true then return false end
        return true
    end
    local weapon = call(actor, "getPrimaryHandItem")
    if not weapon or call(weapon, "isRanged") ~= true then
        weapon = call(actor, "getSecondaryHandItem")
    end
    if not weapon or call(weapon, "isRanged") ~= true then return false end
    -- getAmmoType is an AmmoType object; getItemKey names the item it loads.
    local ammo = call(call(weapon, "getAmmoType"), "getItemKey")
    local magazine = call(weapon, "getMagazineType")
    local itemType = U().itemType(item)
    if magazine and magazine ~= "" and itemType == magazine then
        return (tonumber(call(item, "getCurrentAmmoCount")) or 0) > 0
    end
    return ammo ~= nil and ammo ~= "" and itemType == ammo
end

local function restock(actor, member, record, state)
    local category = ESSENTIALS[member.restockIndex]
    if not category then
        if not member.dutyDone then
            local okay, reason = SC.Commands.resumeBaseDutyIfUnchanged(
                member.id, member.commandSerial, record.baseId)
            member.dutyDone, member.dutyReason = true,
                okay and "base_duty_resumed" or reason
        end
        return true, member.dutyReason or "restock_complete"
    end
    local minimums = SC.Logistics and SC.Logistics.roleMinimums(actor) or {}
    local target = tonumber(minimums[category]) or 0
    if category == "ammunition" then
        local primary = call(actor, "getPrimaryHandItem")
        local secondary = call(actor, "getSecondaryHandItem")
        if call(primary, "isRanged") ~= true
            and call(secondary, "isRanged") ~= true then target = 0 end
    end
    if target == 0 then member.restockIndex = member.restockIndex + 1
        return true, "restock_not_needed" end
    local held = 0
    for _, item in ipairs(U().inventoryItemsDeep(U().inventory(actor), 512, 24)) do
        if safeSupply(item, category, actor) then held = held + 1 end
    end
    if held >= target then member.restockIndex = member.restockIndex + 1
        state.restockSince, state.restock = nil, nil
        return true, "restock_minimum_met" end
    state.restockSince = state.restockSince or U().nowMs()
    if U().nowMs() - state.restockSince >= 30000 then
        member.shortages[category] = target - held
        member.restockIndex = member.restockIndex + 1
        state.restockSince, state.restock = nil, nil
        return true, "restock_unreachable_" .. category
    end
    local storageCategory = SC.SupplyCategories.byId(category).storage
    local rows = category == "food" and SC.BaseLife.foodDepositRows
        and (function()
            local fresh = SC.BaseLife.storageRows("fresh_food", true)
            local stable = SC.BaseLife.storageRows("food", true)
            for _, row in ipairs(fresh) do stable[#stable + 1] = row end
            return stable
        end)() or SC.BaseLife.storageRows(storageCategory, true)
    if #rows == 0 then rows = SC.BaseLife.storageRows("general", true) end
    local blocked = false
    for _, storage in ipairs(rows) do
        local blockedUntil = state.restockBlocked
            and state.restockBlocked[storage.id] or 0
        if blockedUntil > U().nowMs() then
            blocked = true
        else
            local container = SC.BaseLife.resolveContainer(storage)
            if container then
                for _, item in ipairs(U().inventoryItems(container, 512)) do
                    if safeSupply(item, category, actor) then
                        state.restock = state.restock or {}
                        local taken, reason = SC.BaseWork.withdrawFromStorage(
                            actor, state.restock, storage, container, item)
                        if taken ~= true and accessFailure(reason) then
                            state.restockBlocked = state.restockBlocked or {}
                            state.restockBlocked[storage.id] = U().nowMs() + 15000
                        end
                        if taken == true and reason == "base_supply_taken" then
                            if not U().inventoryContains(U().inventory(actor), item)
                                or U().inventoryContains(container, item) then
                                return false, "restock_transfer_unverified"
                            end
                            if record.kind == "home" then
                                member.restocked[category] = (member.restocked[category] or 0) + 1
                            end
                        end
                        return taken, reason
                    end
                end
            end
        end
    end
    if blocked then return false, "restock_storage_unreachable" end
    member.shortages[category] = target - held
    member.restockIndex = member.restockIndex + 1
    state.restockSince, state.restock = nil, nil
    return true, "restock_shortage_" .. category
end

SC.DecisionCandidateOffers = SC.DecisionCandidateOffers or {}
function SC.DecisionCandidateOffers.ExpeditionIntegration(context, scores)
    local actor, commands = context.actor, context.commands
    local threatCount, bleeding = context.threatCount, context.bleeding
    if threatCount == 0 and not bleeding and commands.recruited
        and commands.temporaryStay ~= true
        and SC.Expedition
        and type(SC.Expedition.integrationFor) == "function"
        and SC.Expedition.integrationFor(actor, true) then
        -- Delivering the reserved exact cargo also relieves overload; generic
        -- packing and follow field work must not keep it in the carrier's bag.
        return "expedition_delivery", scores.expedition_delivery
    end
end

function Integration.wants(record, actor, includeRecovery)
    -- Each camp actor polls pending deliveries. Only crew need full receipt validation.
    if not actor then return false end
    local member = memberFor(record, actor)
    if not member then return false end
    if record.kind=="fuel" then
        if SC.ExpeditionFuel.deliveryPending(record) then return SC.ExpeditionFuel.deliveryWants(record,actor) end
    end
    if U().isDead(actor) or not Integration.valid(record) then return false end
    local base = SC.BaseLife and SC.BaseLife.active()
    if base and record.baseId == nil then record.baseId = base.id end
    if not base or record.baseId ~= base.id then return false end
    if record.kind == "home" and not SC.HomeTrip.campUnchanged(record.homeCamp) then return false end
    local trapDelivery = record.kind == "trap_line" and record.trapLine.phase ~= "delivered"
        and member.id == record.trapLineLeaderId and SC.TrapLineWork
    if not atBase(actor) and not returnedCarrierNearBase(record, actor)
        and not woodDeliveryReach(record, actor) and not homeDeliveryReach(record, actor) then
        if not trapDelivery or not SC.BaseLife.withinWorkReach(actor) then return false end
    end
    local command = SC.Commands and SC.Commands.peek(actor)
    if command and tonumber(command.commandSerial) ~= member.commandSerial
        and command.order ~= "base_duty" then
        if record.restock and not member.dutyDone then
            member.dutyDone, member.dutyReason = true, "new_player_order"
            if record.kind == "home" then member.cleanupDone, member.cleanupReason = true, "new_player_order" end
        end
        return false
    end
    local state = stateFor(record, actor, false)
    if trapDelivery then
        return not state or not state.trapRetryAt or U().nowMs() >= state.trapRetryAt
    end
    if woodRecord(record) and ((remainingRetry(record) or 0) > 0
        or not includeRecovery and woodRestPending(actor, state)) then return false end
    if itemForWorker(record, actor, state) then return true end
    if woodRecord(record) then
        local unfinished = false
        for _, row in ipairs(record.items) do
            if not row.stored and not row.released then unfinished = true break end
        end
        if unfinished then
            local now, last = U().nowMs(), settlementClocks[record]
            if last == nil or now < last or now - last >= 5000 then
                settlementClocks[record] = now
                Integration.settle(record)
            end
            for _, row in ipairs(record.items) do
                if not row.stored and not row.released then return false end
            end
        end
        if woodToolsPending(record, actor) then return true end
        if woodToolsPending(record) then return false end
    end
    return record.kind == "home" and not member.cleanupDone or record.restock and member.dutyDone ~= true
end

function Integration._updateFuelDelivery(record, actor)
    if not SC.ExpeditionFuel.deliveryPending(record) then return false end
    return true, SC.ExpeditionFuel.deliveryUpdate(record, actor)
end

function Integration._updateTrapLineDelivery(record, actor, state)
    if record.trapLine.phase == "delivered" or U().idOf(actor) ~= record.trapLineLeaderId then return false end
    local context = state.trapDeliveryMission
    if not context then
        context = { homeBaseId = record.baseId, radioSession = record.tripId,
            leader = { id = record.trapLineLeaderId, actor = actor },
            scout = { trapLine = record.trapLine } }
        state.trapDeliveryMission = context
    end
    local handled, reason, completed = SC.TrapLineWork.deliver(actor, record.trapLine, context)
    record.trapLineReason = safeReason(reason)
    if completed then
        record.trapLine.phase, record.trapLineReason = "delivered", nil
    end
    if not handled then state.trapRetryAt = U().nowMs() + 3000 end
    return true, handled, reason
end

function Integration._updateHomeDelivery(record, actor)
    local member = memberFor(record, actor)
    if member.cleanupDone then return false end
    -- The cleanup policy chooses surplus while keeping protected gear and role minimums.
    -- Persist the obligation separately and resume it while loaded.
    local data = call(actor, "getModData")
    if type(data) ~= "table" or not SC.Logistics or not SC.Logistics.update then
        member.cleanupReason = "home_cleanup_unavailable"
        return true, false, member.cleanupReason
    end
    data.LF_FieldReturnCleanup = true
    local registered = SC.Registry and SC.Registry.byId(member.id)
    local handled, reason = SC.Logistics.update(actor, nil, registered and registered.runtime)
    member.cleanupReason = safeReason(reason)
    if data.LF_FieldReturnCleanup == nil then member.cleanupDone = true end
    return true, handled, reason
end

function Integration._updateWoodTools(record, actor)
    local handled, reason, done = returnWoodTools(record, actor)
    if done ~= true then
        record.toolReason = safeReason(reason)
        if handled ~= true then
            record.retryRemainingMs = WOOD_RETRY_MS
            retryClocks[record] = U().nowMs()
        end
        return true, handled, reason
    end
    record.toolReason = nil
    if not record.restock then return true, handled, reason end
    return false
end

function Integration._updateWoodItem(actor, state, row)
    if woodRestPending(actor, state) then return true, false, "wood_delivery_rest", WOOD_RESUME_ENDURANCE end
    state.woodResting = nil
    if pauseWoodDelivery(actor, state, row) then return true, false, "wood_delivery_rest", WOOD_RESUME_ENDURANCE end
    return false
end

local function depositWoodDelivery(record, actor, state, storage, container, item, source, row)
    local moved, reason = woodDeposit(actor, state, storage, container, item, source, record, row)
    if moved == true and reason == "wood_supply_deposited" then
        if finishWoodStorage(record, row, item, storage.zoneId or storage.id) then
            state.visualAt, state.deliveryApproach = nil, nil
            return true, "expedition_supply_stored"
        end
        return false, row.reason
    end
    row.reason = safeReason(reason)
    if moved == true and reason == "base_storage_looting" then state.deliveryApproach = nil
    elseif moved == true and approachTimedOut(state, actor, storage, row) then
        state.blockedStorage = state.blockedStorage or {}
        state.blockedStorage[storage.id] = U().nowMs() + WOOD_RETRY_MS * 2
        state.deliveryApproach = nil
        state.woodDrop = nil
        row.reason = "expedition_storage_approach_timeout"
        deferReceipt(state, row, WOOD_RETRY_MS)
        return false, row.reason
    elseif moved ~= true then
        state.deliveryApproach = nil
        state.woodDrop = nil
        if accessFailure(reason) then
            state.blockedStorage = state.blockedStorage or {}
            state.blockedStorage[storage.id] = U().nowMs() + WOOD_RETRY_MS * 2
        end
        deferReceipt(state, row, WOOD_RETRY_MS)
    end
    return moved, reason
end

local function protectedTripItem(actor, item)
    local personal, logistics = SC.PersonalItems, SC.Logistics
    return call(item, "isFavorite") == true
        or personal and personal.isProtected and personal.isProtected(item, actor, "expedition_delivery")
        or logistics and logistics.tripGearProtected and logistics.tripGearProtected(actor, item)
end

local function clearTripFloor(actor, state, reason)
    local floor = state.floor
    if floor then
        SC.Logistics.cancelTripDrop(actor, floor, reason)
        SC.FloorSort.releaseTripOverflow(floor)
    end
    state.floor = nil
end

local function tripFloorDestination(actor, state, row, item)
    local floor = state.floor
    if not floor then
        floor = { row = row, item = item, startedAt = U().nowMs() }
        state.floor = floor
    end
    if not floor.destination then
        local now = U().nowMs()
        if now - floor.startedAt >= STORAGE_SURVEY_MS then
            -- A physical approach can outlast the survey. After a failed walk,
            -- give overflow one bounded turn without picking that floor again.
            if not floor.rejectedTiles or floor.overflowOnly then return nil, "camp_overflow_unavailable" end
            floor.overflowOnly, floor.startedAt = true, now
            floor.tripFloorTiles, floor.overflowSurvey, floor.navigationChoice = nil, nil, nil
        end
        local kind = SC.Logistics.isTrash(item) and "trash_pile" or "sorting_floor"
        local destination, why, route = SC.FloorSort.overflowDestination(actor, floor, kind)
        if not destination then return nil, why or "camp_overflow_unavailable" end
        floor.destination, floor.interactionRouteReceipt = destination, route
    end
    return floor
end

local function dropTripItem(record, actor, state, floor, row, item, source, forage, route)
    local destination = floor.destination
    local function validate()
        if call(item, "getContainer") ~= source or not sourceWithin(source, U().inventory(actor))
            or call(item, "getWorldItem") ~= nil
            or protectedTripItem(actor, item) then return false, "logistics_item_reserved" end
        if not SC.FloorSort.canDropTripCargo(actor, destination, item) then
            return false, "camp_overflow_unavailable"
        end
        local _, _, why = selectStorage(actor, item, state, nil, false,
            forage, record.supplyCategory, true, route)
        if not canOverflow(why) then return false, "overflow_storage_changed" end
        local x, y, z = U().position(destination.square)
        row.destination = { kind = destination.kind, zoneId = destination.zoneId, x = x, y = y, z = z }
        if destination.kind == "sorting_floor" then
            SC.FloorSort.noteTripDrop(item, deliveryCategory(item, record.supplyCategory), true)
        end
        return true
    end
    local handled, why = SC.Logistics.dropTripCargo(actor, floor, item, source, destination, validate)
    if handled and why == "surplus_dropped" then
        finishTripDrop(record, row, item)
        clearTripFloor(actor, state)
        state.storageRoutes[row.id] = nil
        return true, "expedition_supply_dropped"
    end
    if handled and floor.transaction and floor.transaction.phase == "approach"
        and approachTimedOut(state, actor, { id = destination.zoneId }, row) then
        handled, why = false, "expedition_storage_approach_timeout"
    end
    if not handled then
        if row.destination and call(item, "getContainer") == source
            and U().inventoryContains(source, item) and call(item, "getWorldItem") == nil then
            SC.FloorSort.noteTripDrop(item, nil)
            row.destination = nil
        end
        if destination.marked and (accessFailure(why) or why == "camp_overflow_unavailable"
            or why == "expedition_storage_approach_timeout"
            or type(why) == "string" and string.sub(why, 1, 19) == "recovery_exhausted:") then
            SC.Logistics.cancelTripDrop(actor, floor, why)
            floor.rejectedTiles = floor.rejectedTiles or {}
            floor.rejectedTiles[U().squareKey(destination.square)] = true
            floor.destination, floor.interactionRouteReceipt, state.deliveryApproach = nil, nil, nil
            row.reason = safeReason(why)
            return true, "storage_route_pending"
        end
        clearTripFloor(actor, state, why)
        state.floorReceipts[row.id] = nil
        if why ~= "overflow_storage_changed" then state.storageRoutes[row.id] = nil end
        deferReceipt(state, row, why == "overflow_storage_changed" and 0 or 30000)
    end
    row.reason = safeReason(why)
    return handled, why
end

local function deliverItem(record, actor, state, row, item, source, kind, tripType)
    local home, forage = tripType == homeType, tripType == forageType
    local wood = tripType == woodType and record.version == 2
    local floorAllowed = tripType.integration.floorCargo and SC.FloorSort and SC.Logistics
        and SC.Logistics.dropTripCargo
    local route = floorAllowed and storageRouteFor(state, row) or nil
    if row.reason == "camp_overflow_full" then row.reason = nil end
    if state.currentReceiptId ~= row.id then
        clearTripFloor(actor, state, "expedition_receipt_changed")
        state.deliveryApproach, state.visualAt, state.storageVisualToken = nil, nil, nil
        state.woodDrop = nil
        if home then state.homeStorage, state.navigationChoice = nil, nil end
        state.currentReceiptId = row.id
    end
    row.returned = true
    row.carrierKind = kind or row.carrierKind or "member"
    if kind == "trunk" then row.carrierId = nil
    else row.carrierId = U().idOf(actor) end
    row.carrierName = kind and "Car trunk"
        or memberFor(record, actor).name
    if tripType.integration.floorCargo and protectedTripItem(actor, item) then
        clearTripFloor(actor, state, "logistics_item_reserved")
        if route then state.storageRoutes[row.id] = nil end
        if row.destination then SC.FloorSort.noteTripDrop(item, nil) end
        row.destination = nil
        row.released, row.reason = true, "logistics_item_reserved"
        return true, row.reason
    end
    local storage, container, why, floor
    if wood then
        if kind ~= "trunk" then
            if state.woodDrop then
                storage, container = state.woodDrop.storage, state.woodDrop.container
            else
                local carId = row.carrierKind == "trunk" and record.carId or nil
                local load, maximum = U().carryLoad(actor)
                local overloaded = carId ~= nil and (not load or not maximum or load > maximum)
                local route
                storage, container, why, route = selectWoodStorage(actor, item, state, carId, overloaded)
                if storage then
                    state.woodDrop = { storage = storage, container = container, route = route,
                        checkedPoint = overloaded and woodStoragePoint(storage) or nil }
                end
            end
        end
    elseif floorAllowed and state.floor and state.floor.transaction then
        return dropTripItem(record, actor, state, state.floor, row, item, source, forage, route)
    else
        storage, container, why = selectStorage(actor, item, state,
            home and row or nil, kind == "trunk", forage, record.supplyCategory, false, route)
        if floorAllowed and canOverflow(why) then
            state.floorReceipts = state.floorReceipts or {}
            if not state.floorReceipts[row.id] then
                -- Give every shelf delivery for this carrier its turn before
                -- approaching a floor with any of the remaining receipts.
                state.floorReceipts[row.id] = true
                row.reason = why
                return true, why
            end
            floor, why = tripFloorDestination(actor, state, row, item)
            if not floor and (why == "camp_overflow_unavailable" or why == "camp_overflow_full") then
                clearTripFloor(actor, state, why)
                state.floorReceipts[row.id] = nil
                state.storageRoutes[row.id] = nil
                row.reason = why
                deferReceipt(state, row, 30000)
                return false, why
            end
        elseif state.floor then
            clearTripFloor(actor, state, "overflow_storage_changed")
        end
    end
    if not storage and not floor and not (wood and kind == "trunk") then
        if why == "storage_route_pending" then
            if home then row.reason = why end
            return true, why
        end
        state.deliveryApproach = nil
        row.reason = why
        deferReceipt(state, row, 5000)
        if wood then
            record.retryRemainingMs = WOOD_RETRY_MS
            retryClocks[record] = U().nowMs()
        elseif not tripType.integration.rotateReceipts then
            local member = memberFor(record, actor)
            if record.restock and member and not member.dutyDone then
                return restock(actor, member, record, state)
            end
        end
        return false, why
    end
    if kind == "trunk" then
        state.deliveryApproach = nil
        if not wood and (not SC.VehicleUnload or not SC.VehicleUnload.takeExact) then
            row.reason = "trunk_transfer_unavailable"
            return false, row.reason
        end
        local taken, reason
        if wood then taken, reason = woodTakeExact(record, actor, item, source, state, row)
        else
            taken, reason = SC.VehicleUnload.takeExact(actor, record.carId, item, state, source,
                home)
        end
        row.reason = home and reason and homeTrunkReason(reason) or safeReason(reason)
        if home and taken ~= true and accessFailure(reason) then
            state.homeStorage, state.navigationChoice = nil, nil
        end
        if taken == true and reason == "car_item_carried" then
            locationCache[record] = nil
            row.carrierId, row.carrierName, row.carrierKind =
                U().idOf(actor), memberFor(record, actor).name, "trunk"
        elseif wood and taken ~= true then
            deferReceipt(state, row, WOOD_RETRY_MS)
        end
        return taken, reason
    end
    if wood then
        return depositWoodDelivery(record, actor, state, storage, container, item, source, row)
    end
    if floor then return dropTripItem(record, actor, state, floor, row, item, source, forage, route) end
    local inventory = U().inventory(actor)
    if source ~= inventory then
        state.deliveryApproach = nil
        local staged, reason = SC.WorkTransport.transferVerified(
            source, inventory, item, actor)
        if not staged then row.reason = safeReason(reason)
            return false, reason end
        if call(item, "getContainer") ~= inventory then
            return false, "bag_transfer_unverified"
        end
        locationCache[record] = nil
        return true, "receipt_taken_from_bag"
    end
    local moved, reason = SC.BaseWork.depositToStorage(actor, state, storage, container, item,
        { movementPriority = 60, homeCargoRoute = home })
    if moved == true and reason == "base_supply_returned" then
        if call(item, "getContainer") ~= container
            or U().inventoryContains(inventory, item)
            or not U().inventoryContains(container, item) then
            row.reason = "deposit_unverified"
            return false, row.reason
        end
        row.stored, row.storageId, row.reason = true, storage.id, nil
        if row.destination then SC.FloorSort.noteTripDrop(item, nil) end
        row.destination = nil
        locationCache[record] = nil
        state.visualAt = nil
        state.deliveryApproach = nil
        if home then state.homeStorage, state.navigationChoice = nil, nil end
        if route then state.storageRoutes[row.id] = nil end
        return true, "expedition_supply_stored"
    end
    if moved == true and reason == "base_storage_looting" then
        state.deliveryApproach = nil
    elseif moved == true and approachTimedOut(state, actor, storage, row) then
        if route then
            shelfApproachFailed(state, route, actor, storage, "expedition_storage_approach_timeout")
        else
            state.blockedStorage = state.blockedStorage or {}
            state.blockedStorage[storage.id] = U().nowMs() + 15000
        end
        state.deliveryApproach = nil
        row.reason = "expedition_storage_approach_timeout"
        deferReceipt(state, row, 2500)
        return false, row.reason
    end
    row.reason = safeReason(reason)
    if moved ~= true then
        state.deliveryApproach = nil
        if accessFailure(reason) then
            if route then
                shelfApproachFailed(state, route, actor, storage, reason)
            else
                state.blockedStorage = state.blockedStorage or {}
                state.blockedStorage[storage.id] = U().nowMs() + 15000
            end
        end
        deferReceipt(state, row, 2500)
    end
    return moved, reason
end

function Integration.update(record, actor)
    local tripType = record and deliveryType(record) or searchType
    local hooks = tripType.integration
    if hooks.updateBeforeReady then
        local consumed, handled, reason = hooks.updateBeforeReady(record, actor)
        if consumed then return handled, reason end
    end
    if not Integration.wants(record, actor, true) then return false, "delivery_not_ready" end
    local state = stateFor(record, actor, true)
    if hooks.updateReady then
        local consumed, handled, reason = hooks.updateReady(record, actor, state)
        if consumed then return handled, reason end
    end
    local wood = tripType == woodType and record.version == 2
    local row, item, source, _, kind, index = itemForWorker(record, actor, state)
    if not row then
        if tripType == homeType then state.homeStorage, state.navigationChoice = nil, nil end
        if wood and hooks.updateNoItem then
            local consumed, handled, reason = hooks.updateNoItem(record, actor)
            if consumed then return handled, reason end
        end
        return restock(actor, memberFor(record, actor), record, state)
    end
    if wood and hooks.updateItem then
        local consumed, handled, reason, detail = hooks.updateItem(actor, state, row)
        if consumed then return handled, reason, detail end
    end
    if not hooks.rotateReceipts then return deliverItem(record, actor, state, row, item, source, kind, tripType) end
    -- Finish this receipt across polls. On failure, give the next receipt its
    -- turn even if the failed receipt's cooldown has expired by then.
    state.searchReceiptIndex = index
    local handled, reason = deliverItem(record, actor, state, row, item, source, kind, tripType)
    if not handled then
        if SC.ActionSupervisor and SC.ActionSupervisor.containsDeferredStatus
            and SC.ActionSupervisor.containsDeferredStatus(reason) then return false, reason end
        if (state.retryByReceipt[row.id] or 0) <= U().nowMs() then deferReceipt(state, row, 2500) end
        state.searchReceiptIndex = index + 1
        -- A failed shelf or transfer only yields this receipt. Keep the work
        -- slot while the carrier has another receipt to try on the next poll.
        if itemForWorker(record, actor, state) then return true, reason end
    end
    return handled, reason
end

function Integration.cancelFloorDelivery(actor, reason)
    local bucket = states[actor]
    for _, id in ipairs(bucket and bucket.order or {}) do
        clearTripFloor(actor, bucket.byId[id], reason)
    end
end

function Integration.reset()
    if SC.ExpeditionFuel then SC.ExpeditionFuel.reset() end
    if SC.FuelStations then SC.FuelStations.reset() end
    states = setmetatable({}, { __mode = "k" })
    locationCache = setmetatable({}, { __mode = "k" })
    retryClocks = setmetatable({}, { __mode = "k" })
    settlementClocks = setmetatable({}, { __mode = "k" })
end

return Integration
