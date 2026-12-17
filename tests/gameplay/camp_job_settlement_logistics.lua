-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local F = CampJobSettlement
local Life = SC.BaseLife
local U = SC.GameplayUtil

local function transferShelves(ctx)
    local sourceObject, source = ctx.object("Source crate", "crate")
    local destinationObject = ctx.object("Destination crate", "crate")
    local sourceRow = ctx.storage("general", sourceObject)
    local destinationRow = ctx.storage("tools", destinationObject)
    ctx.job.target = {
        sourceStorageId = sourceRow.id,
        destinationStorageId = destinationRow.id,
        sourceCategory = "general",
        destinationCategory = "tools",
    }
    return sourceRow, destinationRow, source
end

F.case("fetch", "explicit_shelves", { role = "quartermaster" }, function(ctx)
    local _, _, source = transferShelves(ctx)
    ctx.item("Base.Hammer", {}, source)
end)

F.case("fetch", "blocked_delivery", {
    role = "quartermaster", assigned = true, blocked = "destination_full",
}, function(ctx)
    local _, _, source = transferShelves(ctx)
    ctx.item("Base.Hammer", {}, source)
end)

F.case("haul", "legacy_explicit_shelves", { role = "quartermaster", assigned = true }, function(ctx)
    local _, _, source = transferShelves(ctx)
    ctx.item("Base.Hammer", {}, source)
    ctx.afterRestore = function(restored)
        assert(restored.job.type == "sort" and restored.job.singleItemTransfer == true,
            "legacy targeted Haul restores as a single-item Sort")
    end
end)

local function sortBatch(ctx)
    local source, destination = transferShelves(ctx)
    local inventory = ctx.inventory(ctx.worker)
    local cargoIds = {}
    for index = 1, 2 do
        local item = ctx.item("Base.Hammer", { LF_SortBatchJob = ctx.job.id }, inventory)
        local itemId = item:getID()
        cargoIds[index] = itemId
        ctx.markHolder(item, "LF_SortBatchJob", function(value)
            local job = Life.job(value)
            local batch = job and job.target and job.target.stockBatch
            for _, id in ipairs(batch and batch.ids or {}) do
                if id == itemId then return true end
            end
            return false
        end)
    end
    local target = ctx.job.target
    target.stockBatch = {
        owner = ctx.worker, sourceId = source.id, destinationId = destination.id,
        ids = cargoIds, phase = "deposit", assigned = true,
    }
    ctx.markProbe = function(item, mark)
        if mark == "LF_SortBatchJob" then return not SC.SortBatch.protected(item) end
    end
end

F.case("sort", "carrying_two_exact_items", { role = "quartermaster", assigned = true, leased = true }, sortBatch)
F.case("sort", "blocked_exact_batch", {
    role = "quartermaster", assigned = true, blocked = "haul_cargo_owner_unknown",
}, sortBatch)
F.case("haul", "legacy_blocked_batch", {
    role = "quartermaster", assigned = true, blocked = "haul_cargo_owner_unknown",
}, function(ctx)
    sortBatch(ctx)
    ctx.afterRestore = function(restored)
        assert(restored.job.type == "sort" and #restored.job.target.stockBatch.ids == 2,
            "legacy Haul restore must keep both exact items on its Sort receipt")
    end
end)

local function maintenance(ctx)
    local object = ctx.object("Wooden door")
    local marked, target = Life.registerMaintenanceTarget(object, "maintain")
    assert(marked, target)
    ctx.job.target = { x = target.x, y = target.y, z = target.z, maintenanceId = target.id }
end

F.case("repair", "maintenance_target", { role = "maintainer", assigned = true, leased = true }, maintenance)
F.case("maintain", "legacy_maintenance_target", { role = "maintainer", assigned = true }, function(ctx)
    maintenance(ctx)
    ctx.afterRestore = function(restored)
        assert(restored.job.type == "repair" and restored.base.maintenanceTargets[1].kind == "maintain",
            "legacy Maintain restores as Repair and keeps the maintenance target")
    end
end)

local function floorCargo(ctx)
    local square = ctx.square(100, 100, 0)
    local zone = ctx.zone("sorting_floor", square)
    local key = "LF_FloorSortJob"
    local item = ctx.item("Base.Nails", { [key] = ctx.job.id }, ctx.inventory(ctx.worker))
    local itemId = item:getID()
    ctx.markHolder(item, key, function(value)
        local job = Life.job(value)
        local claim = job and job.target and job.target.floorCargo
        return claim and claim.itemId == itemId
    end)
    ctx.markProbe = function(candidate, mark, value)
        if mark ~= key then return nil end
        local floor = SC_TEST_CAPTURED_LOCALS.SCFloorSort
        local writerReady = floor.eligible(candidate, ctx.actors[ctx.successor])
        local accepted = writerReady and floor.mark(candidate, "job:9201") or false
        candidate:getModData()[mark] = value
        return accepted
    end
    ctx.job.target = {
        zoneId = zone.id, x = 100, y = 100, z = 0,
        floorCargo = { zoneId = zone.id, itemId = item:getID(), x = 100, y = 100, z = 0 },
    }
end

F.case("sort_floor", "carrying", { role = "quartermaster", assigned = true, leased = true }, floorCargo)
F.case("sort_floor", "destination_full", {
    role = "quartermaster", assigned = true, blocked = "floor_storage_full",
}, floorCargo)

local function logRope(ctx)
    local square = ctx.square(100, 100, 0)
    ctx.zone("log_yard", square)
    local shelf = ctx.storage("crafting")
    local token = "lf-item:yard-rope"
    local key = "LF_LogYardBundle"
    local item = ctx.item("Base.Rope", {
        [key] = ctx.job.id, LF_ItemStableId = token,
    }, ctx.inventory(ctx.worker))
    ctx.markHolder(item, key, function(value)
        local job = Life.job(value)
        for _, rope in ipairs(job and job.target and job.target.ropes or {}) do
            if rope.id == token then return true end
        end
        return false
    end)
    ctx.markProbe = function(candidate, mark, value)
        if mark ~= key then return nil end
        local eligible = not SC.LogYard.reserved(candidate)
        candidate:getModData()[mark] = value
        return eligible
    end
    ctx.job.target = {
        x = 100, y = 100, z = 0, stage = "preparing",
        ropes = { { id = token, sourceId = shelf.id } },
    }
end

F.case("stack_logs", "borrowed_rope", { role = "woodcutter", assigned = true, leased = true }, logRope)

local function hideStorage(ctx, shelf)
    local original = U.gridSquare
    ctx.override(U, "gridSquare", function(x, y, z)
        if x == shelf.x and y == shelf.y and z == shelf.z then return nil end
        return original(x, y, z)
    end)
end

F.case("stack_logs", "rope_home_unloaded", {
    role = "woodcutter", assigned = true, blocked = "base_storage_unloaded",
}, function(ctx)
    logRope(ctx)
    hideStorage(ctx, assert(Life.storage(ctx.job.target.ropes[1].sourceId)))
end)

local function generator(ctx)
    local object = ctx.object("IsoGenerator")
    function object:isActivated() return true end
    function object:isConnected() return true end
    function object:getFuel() return 25 end
    function object:getCondition() return 70 end
    ctx.job.target = assert(Life.describeObject(object, true))
end

F.case("generator_service", "saved_service_started", {
    role = "maintainer", assigned = true, leased = true,
}, function(ctx)
    generator(ctx)
    ctx.job.target.operation, ctx.job.target.serviceStarted = "stop", true
end)

local VEHICLE_ID = 41
local function parkedVehicle(ctx, locked)
    local zone = ctx.zone("parking", ctx.square(100, 100, 0))
    zone.x1, zone.x2, zone.y1, zone.y2 = 98, 102, 98, 103
    local _, trunk = ctx.object("Vehicle cargo fixture", "truckbed")
    local cargo = {}
    function cargo:getItemContainer() return trunk end
    function cargo:getId() return "TruckBed" end
    function cargo:getArea() return "TruckBed" end

    local vehicle = {}
    function vehicle:getSqlId() return VEHICLE_ID end
    function vehicle:getX() return 100.5 end
    function vehicle:getY() return 100.5 end
    function vehicle:getZ() return 0 end
    function vehicle:getCurrentSpeedKmHour() return 0 end
    function vehicle:isTrunkLocked() return locked == true end
    function vehicle:getPartCount() return 1 end
    function vehicle:getPartByIndex(index) if index == 0 then return cargo end end
    function vehicle:getPoly()
        return { x1 = 99.6, y1 = 98.4, x2 = 101.4, y2 = 98.4,
            x3 = 101.4, y3 = 102.6, x4 = 99.6, y4 = 102.6 }
    end
    local cell = type(getCell) == "function" and getCell() or nil
    local loaded = {
        size = function() return 1 end,
        get = function(_, index) if index == 0 then return vehicle end end,
    }
    ctx.override(_G, "getCell", function()
        return {
            getVehicles = function() return loaded end,
            getGridSquare = cell and function(_, ...) return cell:getGridSquare(...) end or nil,
        }
    end)
    ctx.job.target = { x = 100, y = 100, z = 0, zoneId = zone.id, vehicleId = VEHICLE_ID, manual = true }
    return trunk
end

local function probeFuelWriter(ctx, key)
    ctx.markProbe = function(candidate, name)
        if name ~= key then return nil end
        local fields = candidate:getModData()
        local before = fields[name]
        local accepted = SC.BaseFuel.mark(candidate, "job:9201", name)
        fields[name] = before
        return accepted
    end
end

local function exactBorrowing(ctx, key, itemType, category, unloaded)
    local shelf = ctx.storage(category)
    local item = ctx.item(itemType, {}, ctx.inventory(ctx.worker))
    ctx.job.target.stage = "carrying"
    ctx.job.target.sourceStorageId = shelf.id
    ctx.job.target.itemId = item:getID()
    assert(SC.BaseFuel.mark(item, ctx.job.id, key), "fuel owner writes the initial exact borrowed-item mark")
    ctx.markHolder(item, key, function() return SC.BaseFuel.liveMarker(item, key) ~= nil end)
    probeFuelWriter(ctx, key)
    if unloaded then hideStorage(ctx, shelf) end
end

local function refuelGenerator(ctx, unloaded)
    generator(ctx)
    exactBorrowing(ctx, SC.BaseFuel.MARKER, "Base.PetrolCan", "tools", unloaded)
end

F.case("refuel_generator", "carried_can", {
    role = "maintainer", assigned = true, leased = true,
}, refuelGenerator)
F.case("refuel_generator", "can_shelf_unloaded", {
    role = "maintainer", assigned = true, blocked = "base_storage_unloaded",
}, function(ctx)
    refuelGenerator(ctx, true)
end)

F.case("refuel_vehicle", "carried_can", { role = "maintainer", assigned = true, leased = true }, function(ctx)
    parkedVehicle(ctx)
    exactBorrowing(ctx, SC.BaseFuel.MARKER, "Base.PetrolCan", "tools")
end)

F.case("refuel_vehicle", "stale_shelf_mark", { role = "maintainer" }, function(ctx)
    parkedVehicle(ctx)
    local object, shelf = ctx.object("Fuel crate", "crate")
    ctx.storage("tools", object)
    local key = SC.BaseFuel.MARKER
    local item = ctx.item("Base.PetrolCan", { [key] = "job:9200" }, shelf)
    ctx.markHolder(item, key, function() return SC.BaseFuel.liveMarker(item, key) ~= nil end)
    probeFuelWriter(ctx, key)
end)

F.case("inflate_tires", "borrowed_pump", { role = "maintainer", assigned = true, leased = true }, function(ctx)
    parkedVehicle(ctx)
    exactBorrowing(ctx, SC.BaseFuel.UPKEEP_MARKER, "Base.TirePump", "tools")
end)

F.case("wash_vehicle", "borrowed_water_vessel", { role = "maintainer", assigned = true, leased = true }, function(ctx)
    parkedVehicle(ctx)
    exactBorrowing(ctx, SC.BaseFuel.UPKEEP_MARKER, "Base.Bucket", "water")
end)

local function unloadCargo(ctx, locked)
    parkedVehicle(ctx, locked)
    local key = "LF_CarUnloadJob"
    local item = ctx.item("Base.Hammer", { [key] = ctx.job.id }, ctx.inventory(ctx.worker))
    local unload = SC_TEST_CAPTURED_LOCALS.SCVehicleUnload
    ctx.markHolder(item, key, function(value) return not unload.acceptsCargo(item, "job:9201", value) end)
    ctx.markProbe = function(candidate, mark, value)
        if mark ~= key then return nil end
        local accepted = unload.acceptsCargo(candidate, "job:9201", value)
            and unload.mark(candidate, "job:9201") or false
        candidate:getModData()[mark] = value
        return accepted
    end
end

F.case("unload_vehicle", "carried_trunk_item", {
    role = "quartermaster", assigned = true, leased = true,
}, unloadCargo)
F.case("unload_vehicle", "trunk_locked", {
    role = "quartermaster", assigned = true, blocked = "car_trunk_locked",
}, function(ctx)
    unloadCargo(ctx, true)
end)
