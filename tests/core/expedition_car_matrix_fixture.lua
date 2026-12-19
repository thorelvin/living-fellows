-- SPDX-License-Identifier: MIT
-- Observe the stock car trip from the same isolated fixture for each row.
local M = {}
SC_TEST_EXPEDITION_CAR_MATRIX = M

local installCar = "function Restore.installCar(savedScout, car, carReason)"
local trapReturn = "function ScoutPulse.workSafety(scout, frame)"
SC_TEST_LOCAL_CAPTURES = { ["SCExpedition.lua"] = "departureCarDescriptor" }
SC_TEST_LOCAL_PROBES = { ["SCExpedition.lua"] = { { installCar, [[
function SC_TEST_EXPEDITION_CAR_MATRIX.installCar(active, savedScout, car, reason)
    local previous = mission
    mission = active
    local ok, result = pcall(Restore.installCar, savedScout, car, reason)
    mission = previous
    if not ok then error(result, 0) end
    return result
end

]] .. installCar }, { trapReturn, [[
function SC_TEST_EXPEDITION_CAR_MATRIX.trapReturn(active, frame)
    local previous = mission
    mission = active
    local okay, result = pcall(ScoutPulse.trapReturn, active.scout, frame)
    mission = previous
    if not okay then error(result, 0) end
    return result
end

]] .. trapReturn } } }

M.states = {
    "walking_to_car", "boarding_out", "driving_out", "unloading_site",
    "parked_at_site", "returning_to_car", "boarding_home", "driving_home",
    "parking_home", "unloading_home", "boarding_rollback", "fallback_unloading",
    "held", "interrupted_by_load", "home_wait", "abandoned",
}

local function clone(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for key, entry in pairs(value) do result[key] = clone(entry) end
    return result
end

local function scalar(value)
    if value == nil then return "-" end
    if type(value) == "number" then
        if value == math.floor(value) and math.abs(value) < 1000000000000 then
            return string.format("%.0f", value)
        end
        return string.format("%.6g", value)
    end
    if type(value) == "string" then
        return (value:gsub("[%%|{};,=\r\n]", function(char)
            return string.format("%%%02X", string.byte(char))
        end))
    end
    return tostring(value)
end

local function describe(value, depth)
    local kind = type(value)
    if kind == "function" then return "<function>" end
    if kind ~= "table" then return scalar(value) end
    if value.getSqlId then return "car:" .. scalar(value.id) end
    if value.inventory and value.id then return "actor:" .. scalar(value.id) end
    if depth == 0 then return "<table>" end
    local keys, items = {}, {}
    for key in pairs(value) do
        if type(key) == "number" or type(key) == "string" then keys[#keys + 1] = key end
    end
    table.sort(keys, function(left, right)
        if type(left) == type(right) then return left < right end
        return type(left) < type(right)
    end)
    for _, key in ipairs(keys) do
        items[#items + 1] = scalar(key) .. "=" .. describe(value[key], depth - 1)
    end
    return "{" .. table.concat(items, ",") .. "}"
end

local function arguments(...)
    local parts = {}
    for index = 1, select("#", ...) do
        parts[#parts + 1] = describe(select(index, ...), 2)
    end
    return table.concat(parts, ",")
end

local namespaces = {
    Driving = { "hasKey", "drive", "jobStatus", "status", "approach", "isDriving", "release" },
    Vehicle = { "loadedBySqlId", "isStationary", "boardingSquares", "isNativeSeated",
        "beginBoarding", "preflightBoard", "board", "boardDriver", "exit", "ignitionKey",
        "recoverDriverKeyAfterExit", "safeExitSquares", "hasPlayerAboard", "unlockPassengerDoor" },
    Navigation = { "cancel", "requestAny" },
    Expedition = { "approachReturnCar", "clearRouteWaypoint" },
    ExpeditionRoute = { "planFromPoint", "withQueryReuse" },
    ExpeditionPhases = { "set", "restore" },
}

local function descriptor(T)
    return {
        state = "driving_out", leg = "outbound", sqlId = 44,
        script = "Base.CarNormal", seats = { leader = 0, mate = 1 },
        parkingZoneId = T.zone.id, parking = { x1 = 100, y1 = 100, x2 = 110, y2 = 110, z = 0 },
        departure = { x = 102, y = 102, z = 0 },
        homeRoadEntry = { x = 90, y = 102, z = 0 },
        home = { x = 103, y = 102, z = 0 },
        siteStop = { x = 160, y = 105, z = 0 },
        position = { x = 105, y = 102, z = 0 },
        departureFuel = 10, departureHeading = 0,
    }
end

local function fieldDescriptor(T, Car, car, kind)
    local camp = { id = T.base.id, core = { x = 103, y = 102, z = 0 } }
    local bay = { x1 = 100, y1 = 100, x2 = 110, y2 = 110, z = 0 }
    local stop = { kind = kind or "parking", baseId = camp.id,
        point = { x = 102, y = 102, z = 0 }, core = camp.core,
        roadEntry = { x = 91, y = 102, z = 0 },
    }
    if stop.kind == "parking" then
        stop.zoneId, stop.parking, stop.boundaries = T.zone.id, bay, { bay }
    else
        stop.point = { x = 119, y = 102, z = 0 }
        stop.roadEntry, stop.boundaries = stop.point, { T.zones[1] }
        stop.radius, stop.roadWidth = 3, 12
    end
    return assert(Car.fieldDescriptor({
        field = true, sqlId = 44, script = "Base.CarNormal",
        seats = { leader = 0, mate = 1 }, roster = T.team, leaderId = "leader",
        departure = { x = car.x, y = car.y, z = car.z },
        fuel = 10, heading = 0, homeStop = stop,
    }, camp))
end

local function newTrip(T, initial, SC, spec)
    for key in pairs(T) do T[key] = nil end
    for key, value in pairs(initial) do T[key] = value end
    T.now = spec.now or 100000
    T.routeCalls, T.zones = {}, clone(initial.zones)
    T.zone = T.zones[2]
    T.base = { id = initial.base.id, zones = T.zones, core = { x = 103, y = 102, z = 0 } }
    T.cars, T.team = { T.car() }, clone(initial.team)
    local leader, mate, car = T.team[1], T.team[2], T.cars[1]
    local mission = { roster = T.team, leader = leader, members = {
        [leader.actor] = true, [mate.actor] = true,
    }, radioSession = "car-matrix" }
    local scout = {
        kind = spec.field and "home" or "search", travelMode = "drive",
        search = not spec.field and { request = { category = "scavenge" } } or nil,
        destination = { x = 160, y = 105, z = 0 },
    }
    mission.scout, T.mission = scout, mission
    local Car = SC.ExpeditionCar
    local function makeField(kind) return fieldDescriptor(T, Car, car, kind) end
    local trip = spec.field and makeField() or descriptor(T)
    trip.state = spec.state or "driving_out"
    trip.leg = spec.leg or (spec.field and "home" or "outbound")
    local phases = { held = "inbound", parked_at_site = "outbound",
        home_wait = spec.field and "inbound" or "awaiting_player", abandoned = "inbound" }
    scout.phase, scout.vehicle = spec.phase or phases[trip.state] or trip.state, trip
    local function seat()
        for index, member in ipairs(T.team) do
            member.actor.car, member.actor.seat = car, index - 1
            car.occupied[index - 1] = member.actor
        end
    end
    local function nearCar(gap)
        for _, member in ipairs(T.team) do
            member.actor.x, member.actor.y, member.actor.z = car.x + (gap or 0), car.y, car.z
        end
    end
    return { T = T, SC = SC, Car = Car, Wood = SC.ExpeditionWood, mission = mission,
        scout = scout, trip = trip, car = car, now = T.now, worldHour = spec.worldHour,
        seat = seat, nearCar = nearCar, makeField = makeField,
        installCar = assert(M.installCar), clone = clone }
end

local function nativeSpies(ctx, calls, changes)
    local owners = { [ctx.car] = "Car", [ctx.Car] = "ExpeditionCar" }
    for key, target in pairs(ctx.SC) do
        if type(target) == "table" then owners[target] = key end
    end
    function ctx.set(target, key, value)
        changes[#changes + 1] = { target = target, key = key, original = target[key] }
        target[key] = value
    end
    local function wrap(target, key, implementation, project)
        if not owners[target] then
            for id, candidate in pairs(ctx.SC) do
                if candidate == target then owners[target] = id break end
            end
            if target == SCSplitScreenProbe then owners[target] = "SCSplitScreenProbe" end
            assert(owners[target], "unknown spy scope for " .. key)
        end
        ctx.set(target, key, function(...)
            local args = project and project(...) or arguments(...)
            calls[#calls + 1] = owners[target] .. "." .. key .. "(" .. args .. ")"
            return implementation(...)
        end)
    end
    function ctx.spy(target, key, implementation)
        wrap(target, key, implementation)
    end
    for owner, methods in pairs(namespaces) do
        local target = ctx.SC[owner]
        if target then
            for _, key in ipairs(methods) do
                if type(target[key]) == "function" then
                    local project
                    if owner == "ExpeditionPhases" then project = function(_, id) return id end end
                    wrap(target, key, target[key], project)
                end
            end
        end
    end
    for _, key in ipairs({ "getX", "getY", "getZ", "shutOff", "isEngineRunning", "isEngineStarted" }) do
        wrap(ctx.car, key, ctx.car[key], function() return "" end)
    end
    return function()
        for index = #changes, 1, -1 do
            local change = changes[index]
            change.target[change.key] = change.original
        end
    end
end

local function observe(spec, ctx, calls, diagnostics)
    if spec.prepare then spec.prepare(ctx) end
    local scout = ctx.scout
    local trip = scout.vehicle or {}
    local input = { state = trip.state, leg = trip.leg, field = trip.field == true,
        phase = scout.phase, now = ctx.now, worldHour = ctx.worldHour,
        resumeState = trip.resumeState, blocker = trip.blocker }
    for index = #calls, 1, -1 do calls[index] = nil end
    local result, reason
    if spec.run then result, reason = spec.run(ctx)
    else result, reason = ctx.Car.pulse(ctx.mission, ctx.now, ctx.worldHour) end
    local out, live = {}, scout.vehicle or {}
    for _, key in ipairs({ "state", "leg", "resumeState", "blocker", "returnRequested",
        "boardStartedAt", "approachStartedAt", "approachStage", "parkingAligning",
        "parkingRecovery", "parkingSettleStartedAt", "nextRecoveryCheckAt",
        "nextRestartCheckAt", "recoveryAt", "missingSince", "statusMissingSince",
        "fallbackReason", "engineStopped", "radioResumeState", "recovery" }) do
        out[key] = live[key]
    end
    out.phase, out.travelMode = scout.phase, scout.travelMode
    local extra = spec.observe and spec.observe(ctx, result, reason) or nil
    return "input=" .. describe(input, 2) .. "|result=" .. describe(result, 4)
        .. "|reason=" .. describe(reason, 3) .. "|output=" .. describe(out, 3)
        .. "|calls=" .. table.concat(calls, ";") .. "|diagnostics=" .. table.concat(diagnostics, ";")
        .. "|extra=" .. describe(extra, 5)
end

function M.unloadedFieldStop(c, ready)
    c.T.cars = {}
    c.trip.engineStopped = true
    local receipt = { sqlId = c.trip.sqlId, tagUUID = "matrix-committed-field" }
    c.scout.home = { vehicleSqlId = c.trip.sqlId, carSaveReceipt = receipt }
    c.set(c.SC, "HomeTrip", {})
    c.spy(c.SC.HomeTrip, "validCarReceipt", function(value, sqlId)
        return value == receipt and sqlId == receipt.sqlId
    end)
    c.spy(c.SC.HomeTrip, "carStopReady", function(mission, car)
        assert(mission == c.mission and car == nil, "recheck the missing field car's native receipt")
        if ready then return true end
        return false, "home_car_save_pending"
    end)
end

function M.run()
    local SC, T = LivingFellows, CAR_TEST
    SC.Expedition = { current = function() return T.mission end,
        approachReturnCar = function() return true, "moving" end,
        clearRouteWaypoint = function() end }
    SC.ExpeditionFuel = SC.ExpeditionFuel or {}
    SC.Navigation.cancel = function() return true end
    SC.ExpeditionRoute.withQueryReuse = function(callback, ...) return callback(...) end
    SC.Vehicle.hasPlayerAboard = function() return T.playerAboard == true end
    local initial, originalPrint = {}, print
    for key, value in pairs(T) do initial[key] = value end
    local rows, seen = {}, {}
    function M.case(id, spec)
        assert(not seen[id], "duplicate car matrix row " .. id)
        seen[id] = true
        local ctx = newTrip(T, initial, SC, spec)
        local calls, diagnostics = {}, {}
        local releaseSpies = nativeSpies(ctx, calls, {})
        print = function(message, ...)
            if type(message) == "string"
                and message:find("[LivingFellows/expedition-car]", 1, true) == 1 then
                diagnostics[#diagnostics + 1] = message
            else originalPrint(message, ...) end
        end
        local ok, observed = pcall(observe, spec, ctx, calls, diagnostics)
        print = originalPrint
        releaseSpies()
        assert(ok, "car matrix " .. id .. ": " .. tostring(observed))
        rows[#rows + 1] = id .. " -> " .. observed
    end
    M.pulseCases(M)
    M.entrypoints(M)
    table.sort(rows)
    SC_TEST_GOLDEN = table.concat(rows, "\n")
    SC_TEST_REPORT = "EXPEDITION_CAR_MATRIX_PASS rows=" .. #rows
end
