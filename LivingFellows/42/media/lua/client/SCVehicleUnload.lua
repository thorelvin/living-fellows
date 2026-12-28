-- SPDX-License-Identifier: MIT
-- Parked vehicle cargo is a base job. Item identity stays in the native trunk,
-- worker inventory, or marked destination at every step; no virtual cargo.
LivingFellows = LivingFellows or {}
local SC = LivingFellows
if not SC.Custody and type(require) == "function" then require "SCCustody" end
local Custody = SC.Custody
SC.VehicleUnload = SC.VehicleUnload or {}
local Unload = SC.VehicleUnload

local states = setmetatable({}, { __mode = "k" })
local MARKER = "LF_CarUnloadJob"

local function U() return SC.GameplayUtil end
local function call(object, method, ...)
    if object == nil then return nil end
    local value, ok = U().call(object, method, ...)
    return ok and value or nil
end

local function itemMarker(item)
    local data = call(item, "getModData")
    return data and data[MARKER] or nil
end

local function mark(item, jobId)
    local data = call(item, "getModData")
    if not data then return false end
    data[MARKER] = jobId
    return true
end

-- True: owned or returning after save restore. False: positive stale proof.
-- Nil: policy inputs unavailable. Keep the owner's conservative selection in
-- that case. The later unavailable-owner decision governs routine views.
local function pendingOwnership(item, jobId)
    if type(jobId) ~= "string" then return false end
    if not SC.BaseLife or type(SC.BaseLife.job) ~= "function" then return nil end
    local job = SC.BaseLife.job(jobId)
    if not job then
        local persistence = SC.Persistence
        if persistence and type(persistence.restoreStatus) == "function"
            and persistence.restoreStatus() ~= true then return true end
        return false
    end
    if job.type ~= "unload_vehicle" or job.state == "cancelled" or job.state == "completed" then
        return false
    end
    if type(job.assignedId) ~= "string" then return false end
    local gone, record = SC.Lifecycle.isGone(job.assignedId)
    if gone == true then return false end
    local actor = record and record.actor
    if not actor then return true end
    local inventory = U().inventory(actor)
    if not inventory then return true end
    local source, sourceRead = U().call(item, "getContainer")
    if not sourceRead or not source then return true end
    local contains, containsRead = U().call(inventory, "contains", item)
    if not containsRead or type(contains) ~= "boolean" then return true end
    return contains or source == inventory
end

local function acceptsCargo(item, jobId, markedFor)
    return markedFor == nil or markedFor == jobId or pendingOwnership(item, markedFor) == false
end

local function expeditionReceipt(item)
    return SC.Expedition
        and type(SC.Expedition.receiptPending) == "function"
        and SC.Expedition.receiptPending(item) == true
end

-- Only the camp sorter may move a read note to a marked shelf. A note
-- waiting for its reader stays in the trunk, even on an automatic order.
local function availableCargo(item)
    return not expeditionReceipt(item)
        and not (Custody and Custody.noteProtected(item, "authored_note_sort"))
end

local function trunkFor(vehicle, allowLocked)
    if not SC.Vehicle or type(SC.Vehicle.cargoPart) ~= "function" then
        return nil, nil, "car_cargo_unavailable"
    end
    local part, container, reason = SC.Vehicle.cargoPart(vehicle)
    if not part or not container then return nil, nil, reason or "car_trunk_missing" end
    if allowLocked ~= true and call(vehicle, "isTrunkLocked") == true then
        return nil, nil, "car_trunk_locked"
    end
    return part, container
end

local function parked(vehicle)
    if not vehicle or not SC.Vehicle or not SC.ExpeditionCar then
        return nil, "car_not_parked_at_base"
    end
    if SC.Vehicle.isStationary(vehicle) ~= true then return nil, "parking_not_stationary" end
    local reason
    for _, zone in ipairs(SC.ExpeditionCar.parkingAreas()) do
        local fits, blocker = SC.ExpeditionCar.fitsParking(vehicle, zone, {})
        if fits == true then return zone end
        reason = reason or blocker
    end
    return nil, reason or "car_not_parked_at_base"
end

function Unload.eligible(vehicle, options)
    if SC.TraderVisits and SC.TraderVisits.ownsVehicle(vehicle) then return false, "trader_vehicle_reserved" end
    options = type(options) == "table" and options or nil
    local homeId = options and options.homeVehicleId
    if homeId ~= nil and not vehicle then return false, "car_unloaded" end
    if SC.TaxiCab and type(SC.TaxiCab.isOwned) == "function"
        and SC.TaxiCab.isOwned(vehicle) then
        return false, "service_cab_reserved"
    end
    local id = tonumber(call(vehicle, "getSqlId"))
    if not id or id < 0 or id % 1 ~= 0 then
        return false, "car_identity_unavailable"
    end
    if homeId ~= nil then
        if id ~= homeId then return false, "car_identity_changed" end
        local engine, read = U().call(vehicle, "isEngineRunning")
        if not read or type(engine) ~= "boolean" then return false, "car_engine_unavailable" end
        if engine then return false, "car_engine_running" end
    end
    local zone, blocker = parked(vehicle)
    if not zone then return false, homeId ~= nil and blocker or "car_not_parked_at_base" end
    -- Home receipts may wait for the ordinary native unlock transaction.
    local part, trunk, reason = trunkFor(vehicle, homeId ~= nil or options and options.allowLocked == true)
    if not trunk then return false, reason end
    return true, { id = id, zoneId = zone.id, part = part, trunk = trunk }
end

function Unload.rows()
    local rows = {}
    if not SC.Vehicle or type(SC.Vehicle.loadedVehicles) ~= "function" then return rows end
    for _, vehicle in ipairs(SC.Vehicle.loadedVehicles()) do
        local okay, info = Unload.eligible(vehicle)
        if okay then
            local items = U().inventoryItems(info.trunk, 4096)
            local available = 0
            for _, item in ipairs(items) do
                if availableCargo(item) then available = available + 1 end
            end
            local name = call(vehicle, "getScriptName") or "Car"
            rows[#rows + 1] = {
                id = info.id, zoneId = info.zoneId, name = tostring(name),
                count = available,
            }
        end
    end
    table.sort(rows, function(a, b) return a.id < b.id end)
    return rows
end

local function openJob(vehicleId)
    local base = SC.BaseLife and SC.BaseLife.active()
    for _, job in ipairs(base and base.jobs or {}) do
        if job.type == "unload_vehicle" and job.state ~= "completed"
            and job.state ~= "cancelled" and type(job.target) == "table"
            and tonumber(job.target.vehicleId) == vehicleId then return job end
    end
    return nil
end

function Unload.queue(vehicleId)
    vehicleId = tonumber(vehicleId)
    if not vehicleId or vehicleId < 0 or vehicleId % 1 ~= 0 then
        return false, "car_identity_unavailable"
    end
    local vehicle = SC.Vehicle and SC.Vehicle.loadedBySqlId(vehicleId)
    local okay, info = Unload.eligible(vehicle)
    if not okay then return false, info end
    local available = false
    for _, item in ipairs(U().inventoryItems(info.trunk, 4096)) do
        if availableCargo(item) then available = true break end
    end
    if not available then
        return false, "car_trunk_empty_or_reserved"
    end
    local current = openJob(vehicleId)
    if current then return false, "car_unload_already_queued" end
    return SC.BaseLife.enqueueJob({ type = "unload_vehicle", priority = 3,
        target = { vehicleId = vehicleId, zoneId = info.zoneId,
            x = math.floor(tonumber(call(vehicle, "getX")) or 0),
            y = math.floor(tonumber(call(vehicle, "getY")) or 0), z = 0 } })
end

function Unload.audit()
    for _, row in ipairs(Unload.rows()) do
        if row.count > 0 and not openJob(row.id) then
            return Unload.queue(row.id)
        end
    end
    return false, "no_parked_car_cargo"
end

local function markedCargo(actor, jobId)
    local inventory = U().inventory(actor)
    for _, item in ipairs(U().inventoryItems(inventory, 1024)) do
        if itemMarker(item) == jobId then return item end
    end
    return nil
end

local function trunkSquares(actor, vehicle, part)
    local area = call(part, "getArea")
    local centre = area and call(vehicle, "getAreaCenter", area) or nil
    local x = tonumber(centre and (call(centre, "getX") or centre.x))
        or tonumber(call(vehicle, "getX"))
    local y = tonumber(centre and (call(centre, "getY") or centre.y))
        or tonumber(call(vehicle, "getY"))
    local z = tonumber(call(vehicle, "getZ")) or 0
    if not x or not y then return {} end
    local result = {}
    for radius = 0, 2 do
        for dx = -radius, radius do
            for dy = -radius, radius do
                if math.max(math.abs(dx), math.abs(dy)) == radius then
                    local square = U().gridSquare(math.floor(x) + dx,
                        math.floor(y) + dy, math.floor(z))
                    if square and U().isSquareFree(square)
                        and not U().safehouseBlocker(square, actor) then
                        result[#result + 1] = square
                    end
                end
            end
        end
    end
    table.sort(result, function(a, b)
        return U().distanceSq(actor, a) < U().distanceSq(actor, b)
    end)
    return result
end

local function atAnySquare(actor, squares)
    for _, square in ipairs(squares) do
        if U().sameSquare(actor, square) then return true end
    end
    return false
end

local function visualStatus(actor)
    if not SC.NativeActions or type(SC.NativeActions.visualStatus) ~= "function" then
        return nil
    end
    return SC.NativeActions.visualStatus(actor, "loot_container")
end

local function clearVisual(actor)
    if SC.NativeActions and type(SC.NativeActions.clearVisual) == "function" then
        SC.NativeActions.clearVisual(actor)
    end
end

local function visualToken(actor)
    if SC.NativeActions and type(SC.NativeActions.visualToken) == "function" then
        return SC.NativeActions.visualToken(actor, "loot_container")
    end
    return nil
end

local function cancelOwnedVisual(actor, state)
    local token = state.trunkVisualToken or state.storageVisualToken
    if not token then
        if (state.phase == "taking" or state.visualAt ~= nil)
            and visualStatus(actor) == "active" then
            return false, "car_unload_visual_ownership_unknown"
        end
        return true
    end
    if not SC.NativeActions
        or type(SC.NativeActions.cancelVisualOwned) ~= "function" then
        return false, "car_unload_visual_ownership_unknown"
    end
    return SC.NativeActions.cancelVisualOwned(actor, token,
        "car_unload_cancelled")
end

-- The expedition stops its exact native driver and engine before asking to
-- unlock cargo. Failed or unsupported locks simply leave finds on the crew.
function Unload.unlockExpeditionCargo(actor, vehicle)
    local seated, current, seat = SC.Vehicle.isNativeSeated(actor)
    if not seated or current ~= vehicle or seat ~= 0 then return false end
    local locked, checked = U().call(vehicle, "isTrunkLocked")
    if not checked or locked ~= true then return checked and locked == false end
    local _, changed = U().call(vehicle, "setTrunkLocked", false)
    local after, verified = U().call(vehicle, "isTrunkLocked")
    return changed == true and verified == true and after == false
end

-- Stow the selected receipt during a return leg. This uses the same
-- native trunk access points as camp unloading and respects the lock.
function Unload.stashExact(actor, vehicle, item)
    if not vehicle or call(actor, "getVehicle")
        or Custody and Custody.noteProtected(item)
        or SC.Vehicle.isStationary(vehicle) ~= true
        or (U().call(vehicle, "isEngineRunning")) ~= false
        or not SC.PersonalItems.ownedBy(item, actor) then return false, "car_trunk_item_changed" end
    local locked, checked = U().call(vehicle, "isTrunkLocked")
    if not checked or locked ~= false then return false, "car_trunk_locked" end
    local part, trunk, reason = trunkFor(vehicle)
    if not trunk then return false, reason end
    if not SC.WorkTransport.hasRoom(trunk, actor, item) then return false, "car_trunk_full" end
    local squares = trunkSquares(actor, vehicle, part)
    if #squares == 0 then return false, "car_trunk_unreachable" end
    if not atAnySquare(actor, squares) then
        local moving, why = SC.Navigation.requestAny(actor, squares, "walk", {
            action = "move_to_car_trunk", vehicle = vehicle, arrivalDistance = 0.35,
            requireSameSquare = true,
        })
        return moving == true, why or "approaching_car_trunk"
    end
    local source = call(item, "getContainer")
    local moved, why = SC.WorkTransport.transferVerified(source, trunk, item, actor)
    if moved == true and call(item, "getContainer") == trunk then return true, "car_item_stowed" end
    return false, why or "car_trunk_transfer_unverified"
end

-- Extract only a receipt's exact native item. Unlike the general parked-car
-- job this never selects a different trunk item or a fallback destination.
function Unload.takeExact(actor, vehicleId, item, state, source, homeReceipt)
    if Custody and Custody.noteProtected(item) then return false, "car_trunk_item_changed" end
    local vehicle = SC.Vehicle and SC.Vehicle.loadedBySqlId(vehicleId)
    local part, trunk
    if homeReceipt then
        local ready, info = Unload.eligible(vehicle, { homeVehicleId = vehicleId })
        if not ready then return false, info end
        part, trunk = info.part, info.trunk
    elseif not vehicle or not parked(vehicle) then
        return false, "car_not_parked_at_base"
    end
    local locked, lockKnown = U().call(vehicle, "isTrunkLocked")
    if not lockKnown or type(locked) ~= "boolean" then
        return false, "car_trunk_lock_unavailable"
    end
    if locked == true or state.receiptUnlock
        or call(actor, "getVehicle") == vehicle then
        if not SC.FieldWork or not SC.FieldWork.unlockTrunkFor then
            return false, "car_trunk_unlock_unavailable"
        end
        state.receiptUnlock = state.receiptUnlock or {}
        local okay, reason = SC.FieldWork.unlockTrunkFor(
            actor, vehicle, state.receiptUnlock)
        if not okay or call(actor, "getVehicle") ~= nil then
            return okay, reason
        end
        state.receiptUnlock = nil
        part, trunk = nil, nil
    end
    if not trunk then
        local reason
        part, trunk, reason = trunkFor(vehicle)
        if not trunk then return false, reason end
    end
    source = source or call(item, "getContainer")
    if source == nil or source ~= call(item, "getContainer") then
        return false, "car_trunk_item_changed"
    end
    if not U().inventoryContains(source, item) then
        return false, "car_trunk_item_changed"
    end
    local current, seen = source, {}
    for _ = 1, 8 do
        if current == trunk then break end
        if seen[current] then return false, "car_trunk_item_changed" end
        seen[current] = true
        local holder = call(current, "getContainingItem")
        local parent = holder and call(holder, "getContainer")
        if not parent or not U().inventoryContains(parent, holder) then
            return false, "car_trunk_item_changed"
        end
        current = parent
    end
    if current ~= trunk then return false, "car_trunk_item_changed" end
    local squares = trunkSquares(actor, vehicle, part)
    if #squares == 0 then return false, "car_trunk_unreachable" end
    if not atAnySquare(actor, squares) then
        local moving, why = SC.Navigation.requestAny(actor, squares, "walk", {
            action = "move_to_car_trunk", vehicle = vehicle,
            targetSquare = squares[1], arrivalDistance = 0.35,
            requireSameSquare = true, workCampOnly = true, workReach = true,
            homeCargoRoute = homeReceipt == true,
        })
        return moving == true, why or "approaching_car_trunk"
    end
    if state.receiptItem ~= item then
        local accepted, why = U().move(actor, "walk", {
            action = "loot_container", container = trunk, item = item,
            baseStorage = true,
        })
        if accepted ~= true then return false, why or "car_trunk_action_rejected" end
        local status = visualStatus(actor)
        if status ~= "active" and status ~= "completed" then
            return false, "car_unload_visual_" .. tostring(status)
        end
        state.receiptItem = item
        state.receiptVisualToken = visualToken(actor)
        return true, "car_trunk_looting"
    end
    if state.receiptVisualToken ~= nil
        and visualToken(actor) ~= state.receiptVisualToken then
        state.receiptItem, state.receiptVisualToken = nil, nil
        return false, "car_trunk_visual_changed"
    end
    local status = visualStatus(actor)
    if status == "active" then return true, "car_trunk_looting" end
    if status ~= "completed" then
        state.receiptItem, state.receiptVisualToken = nil, nil
        return false, "car_unload_visual_" .. tostring(status)
    end
    clearVisual(actor)
    state.receiptItem, state.receiptVisualToken = nil, nil
    local taken, why = SC.WorkTransport.transferVerified(
        source, U().inventory(actor), item, actor)
    if taken ~= true then return false, why end
    if call(item, "getContainer") ~= U().inventory(actor)
        or U().inventoryContains(source, item) then
        return false, "car_receipt_transfer_unverified"
    end
    return true, "car_item_carried"
end

function Unload.update(actor, baseState, job)
    local target = type(job.target) == "table" and job.target or {}
    local vehicle = SC.Vehicle and SC.Vehicle.loadedBySqlId(target.vehicleId)
    local eligible, info = Unload.eligible(vehicle)
    job.assignedId = job.assignedId or U().idOf(actor)
    local state = states[actor]
    if not state or state.jobId ~= job.id then
        state = { jobId = job.id, phase = "select" }
        states[actor] = state
    end
    local item = markedCargo(actor, job.id)
    if item then
        local storage, container, why = SC.BaseWork.destinationForCarItem(actor, item)
        if Custody and Custody.noteProtected(item)
            and (not storage or Custody.noteProtected(item, "authored_note_sort")) then
            local _, reason = Unload.cancel(actor, job)
            return false, reason or why or "car_trunk_item_changed", true
        end
        if not storage then
            if not eligible then return false, info, true end
            local returned, reason = SC.WorkTransport.transferVerified(
                U().inventory(actor), info.trunk, item, actor)
            if not returned then return false, reason or why, true end
            mark(item, nil)
            state.phase, state.item = "select", nil
            return false, why, true
        end
        if state.visualAt ~= nil and state.storageVisualToken ~= nil
            and visualToken(actor) ~= state.storageVisualToken then
            return false, "car_storage_visual_changed", true
        end
        local moved, reason = SC.BaseWork.depositToStorage(
            actor, state, storage, container, item)
        if moved == true and reason == "base_supply_returned" then
            if U().inventoryContains(container, item) ~= true
                or U().inventoryContains(U().inventory(actor), item) ~= false
                or call(item, "getContainer") ~= container then
                return false, "car_delivery_unverified", true
            end
            mark(item, nil)
            state.phase, state.item, state.visualAt = "select", nil, nil
            state.storageVisualToken = nil
            return true, "car_item_stored"
        end
        if moved == true and reason == "base_storage_looting" then
            state.storageVisualToken = visualToken(actor)
        end
        -- Accepted navigation and an active loot pose are progress, not a
        -- verified deposit. Keep their lease and exact recovery marker.
        return moved == true, reason or "car_item_delivery_pending"
    end
    -- Settle marked cargo above even when the car has left the loaded area.
    if not vehicle then return false, "car_unloaded", true end
    if not eligible then return false, info, true end
    if info.zoneId ~= target.zoneId then
        return false, "car_parking_area_changed", true
    end
    if state.phase == "taking" then
        if state.trunkVisualToken ~= nil
            and visualToken(actor) ~= state.trunkVisualToken then
            return false, "car_trunk_visual_changed", true
        end
        local status = visualStatus(actor)
        if status == "active" then return true, "car_trunk_looting" end
        if status ~= "completed" then
            state.phase, state.item, state.trunkVisualToken = "select", nil, nil
            return false, "car_unload_visual_" .. tostring(status), true
        end
        clearVisual(actor)
        item = state.item
        state.phase, state.item, state.trunkVisualToken = "select", nil, nil
        if not item or not U().inventoryContains(info.trunk, item) then
            return false, "car_trunk_item_changed", true
        end
        if expeditionReceipt(item) then
            return false, "car_item_reserved_for_expedition", true
        end
        if Custody and Custody.noteProtected(item) then
            if Custody.noteProtected(item, "authored_note_sort") then return false, "car_trunk_item_changed", true end
            local storage, _, why = SC.BaseWork.destinationForCarItem(actor, item)
            if not storage then return false, why or "car_unload_storage_full_or_missing", true end
        end
        local previousMarker = itemMarker(item)
        if not acceptsCargo(item, job.id, previousMarker) then
            return false, "car_trunk_item_changed", true
        end
        if not mark(item, job.id) then return false, "car_item_marker_unavailable", true end
        local taken, reason = SC.WorkTransport.transferVerified(
            info.trunk, U().inventory(actor), item, actor)
        if not taken then
            -- Only restore the old stamp if the original trunk still has this
            -- exact item. An uncertain transfer may already be on the worker.
            if call(item, "getContainer") == info.trunk
                and U().inventoryContains(info.trunk, item) == true then
                mark(item, previousMarker)
            end
            return false, reason, true
        end
        return true, "car_item_carried"
    end
    item = nil
    local trunkItems = U().inventoryItems(info.trunk, 4096)
    local storageFound, capacityBlocked = false, false
    for _, candidate in ipairs(trunkItems) do
        local storage = SC.BaseWork.destinationForCarItem(actor, candidate)
        if storage and availableCargo(candidate)
            and acceptsCargo(candidate, job.id, itemMarker(candidate)) then
            storageFound = true
            local room = SC.WorkTransport
                and type(SC.WorkTransport.hasRoom) == "function"
                and SC.WorkTransport.hasRoom(U().inventory(actor), actor, candidate)
            if room == true then
                item = candidate
                break
            end
            capacityBlocked = true
        end
    end
    if not item then
        local available = false
        for _, candidate in ipairs(trunkItems) do
            if availableCargo(candidate) then available = true break end
        end
        if not available then
            states[actor] = nil
            return true, "car_trunk_unloaded", false, true
        end
        if storageFound and capacityBlocked then
            return false, "car_unload_worker_capacity", true
        end
        return false, "car_unload_storage_full_or_missing", true
    end
    local squares = trunkSquares(actor, vehicle, info.part)
    if #squares == 0 then return false, "car_trunk_unreachable", true end
    if not atAnySquare(actor, squares) then
        local moving, reason = SC.Navigation.requestAny(actor, squares, "walk", {
            action = "move_to_car_trunk", vehicle = vehicle,
            targetSquare = squares[1], arrivalDistance = 0.35,
            requireSameSquare = true, workCampOnly = true, workReach = true,
        })
        return moving == true, reason or "approaching_car_trunk",
            moving ~= true and reason == "no_route"
    end
    local accepted, reason = U().move(actor, "walk", {
        action = "loot_container", container = info.trunk, item = item,
        baseStorage = true,
    })
    if accepted ~= true then return false, reason or "car_trunk_action_rejected", true end
    local status = visualStatus(actor)
    if status ~= "active" and status ~= "completed" then
        return false, "car_unload_visual_" .. tostring(status), true
    end
    state.phase, state.item = "taking", item
    state.trunkVisualToken = visualToken(actor)
    return true, "car_trunk_looting"
end

-- A blocked job may choose another worker only when its first worker holds
-- neither marked cargo nor an unclaimed native loot action for this job.
-- A worker who died or was removed has left the registry and can never
-- finish its unload; a dormant worker keeps its record and may come back.
local function workerGone(job)
    return SC.BaseFuel and type(SC.BaseFuel.workerGone) == "function"
        and SC.BaseFuel.workerGone(job) == true or false
end

function Unload.releaseAffinity(actor, job)
    if job and not actor and workerGone(job) then
        job.assignedId = nil
        return true
    end
    if not actor or not job then return false end
    if markedCargo(actor, job.id) then return false end
    local state = states[actor]
    if state and state.jobId == job.id then
        if state.phase == "taking" then return false end
        local token = state.storageVisualToken or state.trunkVisualToken
        if token and visualToken(actor) == token then return false end
        states[actor] = nil
    end
    if job.assignedId == U().idOf(actor) then job.assignedId = nil end
    return true
end

function Unload.cancel(actor, job)
    if not job then return true end
    if not actor then
        if job.assignedId ~= nil and workerGone(job) then job.assignedId = nil end
        return job.assignedId == nil, "car_unload_worker_unavailable"
    end
    local state = states[actor]
    local ownedState = state and state.jobId == job.id and state or nil
    if ownedState then
        local cancelled, cancelReason = cancelOwnedVisual(actor, ownedState)
        if cancelled ~= true then return false, cancelReason end
    end
    local item = markedCargo(actor, job.id)
    if item and Custody and Custody.noteProtected(item) then
        -- No shelf or a cancelled order leaves the exact copy on the carrier.
        -- A full, locked or missing trunk cannot hold this order open.
        if call(item, "getContainer") ~= U().inventory(actor) or itemMarker(item) ~= job.id then
            return false, "car_trunk_item_changed"
        end
        if not mark(item, nil) or itemMarker(item) ~= nil then return false, "car_item_marker_unavailable" end
    elseif item then
        local car = SC.Vehicle and SC.Vehicle.loadedBySqlId(job.target.vehicleId)
        local okay, info = Unload.eligible(car)
        if not okay then return false, info end
        local restored, reason = SC.WorkTransport.transferVerified(
            U().inventory(actor), info.trunk, item, actor)
        if not restored then return false, reason end
        mark(item, nil)
    end
    if ownedState then states[actor] = nil end
    if job.assignedId == U().idOf(actor) then job.assignedId = nil end
    return true
end

-- The ordinary cancel stopped its loot pose before checking the lock.
-- If the worker is now idle, retire only its exact, ordinary unload stamps.
function Unload.abandonLockedTrunk(job, ownerId)
    local actor, why = SC.BaseWork.abandonWorker(ownerId)
    if not actor then return false, why end
    local state = states[actor]
    if state and state.jobId ~= job.id then return false, "base_abandon_worker_busy" end
    local personal = SC.PersonalItems
    if not personal or not personal.walkActorInventory then return false end
    local held, conflict = {}, false
    local _, complete = personal.walkActorInventory(actor, function(item)
        if itemMarker(item) ~= job.id then return end
        if personal.ownedBy(item, actor) ~= true then conflict = true return false end
        held[#held + 1] = item
    end, { budget = 4096 })
    if not complete or conflict or #held == 0 then return false end
    for _, item in ipairs(held) do
        if not mark(item, nil) then return false end
    end
    states[actor] = nil
    return true
end

if Custody and not Custody.registered("vehicle-unload", "SCVehicleUnload") then
    local function taxiHeld(_, data)
        return data[MARKER] ~= nil
    end
    Custody.claim {
        name = "vehicle-unload", owner = "SCVehicleUnload", marks = { MARKER },
        check = taxiHeld, jobId = true,
        variants = {
            taxi = taxiHeld,
            routine = function(item, data)
                local jobId = data and data[MARKER]
                if type(jobId) ~= "string" or jobId == "" then return end
                local held = pendingOwnership(item, jobId)
                if held == nil then return true, "item_owner_unavailable" end
                return held
            end,
        },
        clearOnHolderGone = true, deathOrder = 4,
    }
end

return Unload
