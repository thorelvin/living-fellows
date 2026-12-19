-- SPDX-License-Identifier: MIT
local F = CampJobRestoreFixture
local SC = LivingFellows
local rows = {}
local near, far = { x = 103, y = 102, z = 0 }, { x = 104, y = 103, z = 0 }

local function point(x, y)
    return { x = x, y = y, z = 0 }
end

local function observe(name, kind, setup)
    local Life, base, actors = F.setup()
    local traces, installed = {}, {}
    local zone, other
    if kind == "area" then
        zone = F.zone("area", point(299, 299), point(303, 303))
    elseif kind == "primary-area" then
        zone = base.zones[1]
    elseif kind ~= "missing" then
        zone = F.zone(kind, point(101, 100), near)
    end
    local id = zone and zone.id or "zone:missing"
    local ids = F.allJobs(function(spec, requestedKind)
        spec.target.zoneId = id
        if kind == "area" and requestedKind == "forage" then spec.target.x, spec.target.y = 301, 301 end
    end)
    if setup then other = setup(base, zone, ids, actors) end
    local function watch(module, key, label)
        local callback = assert(module[key])
        installed[#installed + 1] = { module, key, callback }
        module[key] = function(...)
            local args = {}
            for index = 1, select("#", ...) do
                local value = select(index, ...)
                args[index] = value == base and "@base" or F.encode(value)
            end
            traces[#traces + 1] = label .. "/" .. select("#", ...) .. "(" .. table.concat(args, ",") .. ")"
            return callback(...)
        end
    end

    watch(SC.FloorSort, "zoneInUse", "FloorSort.zoneInUse")
    watch(SC.FarmWork, "cancelZone", "FarmWork.cancelZone")
    watch(SC.FarmWork, "zoneRemoved", "FarmWork.zoneRemoved")
    watch(SC.FarmWork, "canCancelJob", "FarmWork.canCancelJob")
    watch(SC.FarmWork, "cancelJob", "FarmWork.cancelJob")
    watch(SC.ForagerWork, "invalidateSurvey", "ForagerWork.invalidateSurvey")
    watch(Life, "cancelJob", "BaseLife.cancelJob")
    local before = F.encode(Life.export())
    local preview = F.tuple(Life.canRemoveZone(id))
    local previewCalls = table.concat(traces, ";")
    assert(F.encode(Life.export()) == before, "zone preflight mutated the camp")
    traces = {}
    local removal = F.tuple(Life.removeZone(id))
    local actualCalls = table.concat(traces, ";")
    for _, record in ipairs(installed) do record[1][record[2]] = record[3] end
    SC_TEST_CAPTURED_LOCALS.SCFarmWork.states[actors.worker.actor] = nil
    local remainingZones = {}
    for _, candidate in ipairs(base.zones) do
        remainingZones[#remainingZones + 1] = candidate.id .. ":" .. candidate.kind
    end
    F.record(rows, name, "operations", preview, previewCalls, removal, actualCalls,
        F.encode(remainingZones), F.encode(base.autoFloorDisabled), other and other.id or "-")
    for _, requestedKind in ipairs(F.kinds) do
        local job = Life.job(ids[requestedKind])
        F.record(rows, name, requestedKind, job and F.encode({
            type = job.type, state = job.state, zoneId = job.target and job.target.zoneId,
            assignedId = job.assignedId, reservation = job.reservedBy, blocker = job.blocker,
        }) or "removed")
    end
end

observe("missing", "missing")
observe("sorting-floor", "sorting_floor")
observe("trash-pile", "trash_pile")
observe("sorting-floor-cargo", "sorting_floor", function(_, _, ids)
    SC.BaseLife.job(ids.sort_floor).target.floorCargo = { id = "lf-item:69" }
end)
observe("trash-pile-cargo", "trash_pile", function(_, zone, ids)
    local job = SC.BaseLife.job(ids.sort_floor)
    job.target.zoneId, job.target.trashZoneId = "zone:sorting-floor", zone.id
    job.target.floorCargo = { id = "lf-item:70" }
end)
observe("farm", "farm")
observe("farm-overlap", "farm", function() return F.zone("farm", F.point, far) end)
observe("farm-recovery", "farm", function(_, _, ids, actors)
    SC_TEST_CAPTURED_LOCALS.SCFarmWork.states[actors.worker.actor] = { jobId = ids.farm, work = {} }
end)
observe("area-no-longer-in-reach", "area")
observe("area-auto-floor", "area", function(_, zone) zone.autoStair = true end)
observe("last-area", "primary-area")
observe("area-in-use", "primary-area", function()
    return F.zone("area", point(299, 299), point(303, 303))
end)
observe("work-order", "sorting_floor", function(base, zone)
    base.work.orders[1] = { id = "work-order:1", zoneId = zone.id, state = "running" }
end)
observe("work-receipt", "sorting_floor", function(base, zone)
    base.work.receipts[1] = { id = "work-receipt:1", destinationZoneId = zone.id, state = "carried" }
end)
observe("production-order", "farm", function(base, zone)
    base.production.orders[1] = { id = "production-order:1", sourceZoneId = zone.id, state = "running" }
end)
observe("room-group", "sorting_floor", function(_, zone)
    local peer = F.zone("sorting_floor", point(106, 100), point(106, 101))
    zone.roomGroupId, peer.roomGroupId = "room:floor", "room:floor"
    return peer
end)
SC.BaseWatch = { current = function() return "watching" end }
observe("active-base-watch", "area")
SC.BaseWatch = nil

F.publish("CAMP_JOB_ZONE_MATRIX_PASS", rows)

-- The frozen rows carry real owner calls. Also cover concurrent generic
-- blockers, and an owner that can observe removal while its canceller is absent.
do
    local Life, base = F.setup()
    local zone = F.zone("sorting_floor", F.point, near)
    base.work.orders[1] = { id = "work-order:priority", zoneId = zone.id, state = "running" }
    local source = SC.FloorSort
    local checks = 0
    SC.FloorSort = { zoneInUse = function(...)
        assert(select("#", ...) == 1 and (...) == zone.id)
        checks = checks + 1
        return true
    end }
    local removable, reason = Life.canRemoveZone(zone.id)
    SC.FloorSort = source
    assert(not removable and reason == "floor_sort_cargo_uses_zone" and checks == 1,
        "floor cargo refusal must precede the shared work order check")
end

do
    local Life = F.setup()
    local zone = F.zone("farm", F.point, near)
    local ids = F.allJobs(function(spec) spec.target.zoneId = zone.id end)
    local source = SC.FarmWork
    local removed = 0
    SC.FarmWork = { zoneRemoved = function(...)
        assert(select("#", ...) == 1 and (...) == zone.id)
        removed = removed + 1
    end }
    local count = select("#", Life.removeZone(zone.id))
    SC.FarmWork = source
    assert(count == 1 and Life.job(ids.farm) and removed == 1,
        "a missing farm canceller leaves work intact and still notifies the available owner")
end
