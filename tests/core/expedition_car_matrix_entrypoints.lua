-- SPDX-License-Identifier: MIT
-- Deterministic non-pulse rows for the expedition car replay.
local Matrix = SC_TEST_EXPEDITION_CAR_MATRIX
local states = {
    { "walking_to_car", "outbound" }, { "boarding_out", "outbound" },
    { "driving_out", "outbound" }, { "unloading_site", "outbound" },
    { "parked_at_site", "outbound" }, { "returning_to_car", "home" },
    { "boarding_home", "home" }, { "driving_home", "home" },
    { "parking_home", "home" }, { "unloading_home", "home" },
    { "boarding_rollback", "outbound" }, { "fallback_unloading", "outbound" },
    { "held", "outbound" }, { "interrupted_by_load", "outbound" },
    { "home_wait", "home" }, { "abandoned", "outbound" },
}

local function pass() return true end
local function refuse() return false end

local function addCase(F, id, state, leg, prepare, run, observe)
    F.case(id, { state = state, leg = leg, prepare = prepare, run = run, observe = observe })
end

local function seatMember(c, index)
    local actor = c.mission.roster[index].actor
    local seat = c.trip.seats[actor.id]
    actor.car, actor.seat = c.car, seat
    c.car.occupied[seat] = actor
end

local function fillFieldTrip(c)
    local trip = c.trip
    trip.field = true
    trip.siteStop = trip.departure
    trip.homeStop = {
        kind = "parking", baseId = c.T.base.id, zoneId = trip.parkingZoneId,
        point = trip.departure, core = trip.home, roadEntry = trip.homeRoadEntry,
        parking = trip.parking, boundaries = { trip.parking },
    }
end

local function recovery(kind)
    return {
        kind = kind, attempts = 2, remainingMs = 11753, reason = "test_recovery",
        origin = { x = 104, y = 102, z = 0 },
    }
end

local function recall(c, reason)
    return c.Car.requestReturn(c.mission, c.now, reason or "radio_return")
end

local function recallPost(c)
    return {
        returnRequested = c.scout.returnRequested, carReturnRequested = c.trip.returnRequested,
        boardStartedAt = c.trip.boardStartedAt, routePresent = c.mission.routeWaypoint ~= nil,
        searchEndReason = c.scout.search and c.scout.search.endReason,
        departurePreparation = c.scout.departurePreparation,
        forageReturn = c.scout.forageReturn, trapLine = c.scout.trapLine, wood = c.scout.wood,
    }
end

local function stopMethod(c, object, key, mode, reason)
    c.spy(object, key, function()
        if mode == "accept" then return true end
        return false, mode == "reason" and reason or nil
    end)
end

local function setupTrapRecall(c)
    c.scout.trapLine = { phase = "working" }
    c.mission.routeWaypoint = { active = true }
    c.spy(c.SC.Navigation, "peek", function() return { goalAction = "ordered_move" } end)
    c.spy(c.SC.Navigation, "cancel", pass)
    c.spy(c.SC.Expedition, "clearRouteWaypoint", function() c.mission.routeWaypoint = nil end)
end

local function recalls(F)
    for _, row in ipairs(states) do
        addCase(F, "return/state/" .. row[1], row[1], row[2], function(c)
            if row[1] == "held" then
                c.trip.resumeState, c.trip.blocker = "driving_out", "road_closed"
            end
        end, recall, recallPost)
    end
    addCase(F, "return/no-car", "walking_to_car", "outbound", function(c)
        c.scout.vehicle = nil
    end, recall, recallPost)
    addCase(F, "return/held-road", "held", "outbound", function(c)
        c.trip.recovery, c.trip.resumeState = recovery("road"), "driving_out"
    end, recall, recallPost)
    addCase(F, "return/driving-missing-driver", "driving_out", "outbound", function(c)
        c.mission.leader = nil
    end, recall, recallPost)
    addCase(F, "return/driving-stop-pending", "driving_out", "outbound", function(c)
        c.T.stopPending = true
    end, recall, recallPost)
    addCase(F, "return/fuel-stop-before-trip-check", "walking_to_car", "outbound", function(c)
        c.scout.fuel, c.scout.vehicle = {}, nil
        c.spy(c.SC.ExpeditionFuel, "requestReturn", refuse)
    end, recall, recallPost)

    local setup = {
        forage = function(c, mode)
            c.scout.forage = {}
            stopMethod(c, c.SC.Expedition, "_stopForageWork", mode, "fixture_forage_busy")
        end,
        trap_line = function(c, mode)
            setupTrapRecall(c)
            stopMethod(c, c.SC.Expedition, "_stopTrapLineWork", mode, "fixture_trap_busy")
        end,
        departure = function(c, mode)
            c.scout.departurePreparation = { members = {} }
            stopMethod(c, c.SC.Expedition, "_cancelDeparturePreparation", mode, "fixture_packing_busy")
        end,
        wood = function(c, mode)
            c.scout.wood = { preparation = true, preparationReason = "fixture_packing",
                loans = { leader = { itemId = "axe-1" } } }
            stopMethod(c, c.SC.ExpeditionWood, "stop", mode, "fixture_wood_busy")
        end,
    }
    for _, job in ipairs({ "forage", "trap_line", "departure", "wood" }) do
        for _, mode in ipairs({ "accept", "reason", "default" }) do
            addCase(F, "return/" .. job .. "/" .. mode, "parked_at_site", "outbound",
                function(c) setup[job](c, mode) end, recall, recallPost)
        end
    end
    addCase(F, "return/wood/unavailable", "parked_at_site", "outbound", function(c)
        c.scout.wood = { preparation = true }
        c.set(c.SC.ExpeditionWood, "stop", nil)
    end, recall, recallPost)
    addCase(F, "return/all-stops-in-order", "parked_at_site", "outbound", function(c)
        c.scout.fuel = {}
        c.spy(c.SC.ExpeditionFuel, "requestReturn", pass)
        for _, job in ipairs({ "forage", "trap_line", "departure", "wood" }) do setup[job](c, "accept") end
    end, recall, recallPost)

    for _, location in ipairs({ "camp", "parking", "outside" }) do
        addCase(F, "return/called-off-without-boarding/" .. location, "walking_to_car", "outbound",
            function(c)
                setup.departure(c, "accept")
                c.spy(c.SC.BaseLife, "isInside", function(_, kind)
                    return location == "camp" or location == "parking" and kind == "parking"
                end)
            end, function(c) return recall(c, "called_off_nearby") end, recallPost)
    end
    addCase(F, "return/called-off-with-passenger", "walking_to_car", "outbound", function(c)
        setup.departure(c, "accept")
        seatMember(c, 2)
    end, function(c) return recall(c, "called_off_nearby") end, recallPost)
end

local function carPost(c)
    return {
        abandonedAt = c.trip.abandonedAt, engineStopped = c.trip.engineStopped,
        leaderSeat = c.T.team[1].actor.seat, passengerSeat = c.T.team[2].actor.seat,
        travelMode = c.scout.travelMode, trail = c.scout.trail,
        radioResumeState = c.trip.radioResumeState, holding = c.trip.radioHoldCar ~= nil,
        departureFuel = c.trip.departureFuel, parkingRefusal = c.trip.parkingRefusal,
        lastFailure = c.trip.lastFailure, destination = c.scout.destination, siteStop = c.trip.siteStop,
        fuelMultiSite = c.trip.fuelMultiSite, campSaveReceipt = c.trip.campSaveReceipt,
        integration = c.mission.integration,
    }
end

local function method(name)
    return function(c) return c.Car[name](c.mission, c.now) end
end

local function publicStops(F)
    for _, situation in ipairs({ "drive_pending", "exit_blocked", "passenger_exits",
        "parked_at_site", "all_dead", "abandoned" }) do
        local state = situation == "parked_at_site" and "parked_at_site"
            or situation == "abandoned" and "abandoned" or "driving_out"
        addCase(F, "entry/recoverDeadDriver/" .. situation, state, "outbound", function(c)
            c.T.team[1].actor.isDead = pass
            if situation == "all_dead" then c.T.team[2].actor.isDead = pass end
            if situation == "drive_pending" then c.T.stopPending = true end
            if situation == "parked_at_site" then c.scout.phase = "searching" end
            if situation == "exit_blocked" or situation == "passenger_exits" then
                c.car.engine = true
                seatMember(c, 2)
                if situation == "exit_blocked" then c.T.exitBlocked = 1 end
            end
        end, method("recoverDeadDriver"), carPost)
    end
    for _, situation in ipairs({ "walking", "seated", "trapping", "preparing", "boarding_cancel" }) do
        addCase(F, "entry/releaseTrapLineCarForReunion/" .. situation, "parked_at_site", "outbound",
            function(c)
                setupTrapRecall(c)
                c.spy(c.SC.Expedition, "_stopTrapLineWork", situation == "trapping"
                    and function() return false, "fixture_trap_busy" end or pass)
                c.spy(c.SC.Expedition, "_cancelDeparturePreparation", situation == "preparing"
                    and function() return false, "fixture_packing_busy" end or pass)
                if situation == "seated" then seatMember(c, 2) end
                if situation == "boarding_cancel" then
                    c.spy(c.SC.Vehicle, "cancelExpeditionBoarding",
                        function() return false, "fixture_boarding_busy" end)
                end
            end, method("releaseTrapLineCarForReunion"), carPost)
    end
    for _, situation in ipairs({ "unavailable", "no_route", "fuel_insufficient", "ready" }) do
        addCase(F, "entry/retargetFuelStation/" .. situation, "parked_at_site", "outbound", function(c)
            if situation ~= "unavailable" then c.scout.fuel = {} end
            if situation == "fuel_insufficient" then c.T.fuel = .0001 end
            c.spy(c.Car, "planRoadAccess", function(_, _, anchor)
                if situation == "no_route" then return nil, "fixture_no_route" end
                return { roadLength = 60 }, nil, { exitX = anchor.x, exitY = anchor.y }
            end)
            c.spy(c.SC.Expedition, "routeWaypointFor", pass)
            c.spy(c.SC.Expedition, "clearRouteWaypoint", pass)
        end, function(c)
            return c.Car.retargetFuelStation(c.mission, { anchor = { x = 154, y = 112, z = 0 } })
        end, carPost)
    end
    for _, field in ipairs({ false, true }) do
        addCase(F, "entry/parkingFailed/" .. (field and "field" or "camp"), "parking_home", "home",
            function(c)
                if field then fillFieldTrip(c) end
                c.trip.approachStartedAt, c.trip.parkingAligning = 123, true
            end, function(c)
                return c.Car.parkingFailed(c.mission, c.trip, c.car, "fixture_approach_failed",
                    { firstParkingRefusal = "fixture_first_refusal" })
            end, carPost)
    end
end


local function enableFieldParking(c)
    fillFieldTrip(c)
    c.T.base.core = c.trip.home
end

local function fieldDriveSetup(c, state)
    enableFieldParking(c)
    c.trip.radioResumeState = state
    c.spy(c.SC.Actor, "stop", pass)
    c.spy(c.SC.Navigation, "cancel", pass)
    c.spy(c.SC.Vehicle, "cancelTransaction", pass)
end

local function fieldNativeSave(c, okay)
    c.set(c.SC, "HomeTrip", {})
    c.spy(c.SC.HomeTrip, "carStopReady", function()
        if okay then return true end
        return false, "home_car_save_pending"
    end)
end

local function receipt(c)
    return {
        version = 1, sqlId = c.trip.sqlId, tagUUID = "lf-home-12345678-1234-1234-1234-123456789abc",
        x = c.car.x, y = c.car.y, z = 0, worldVersion = 1, byteLength = 128,
        sha256 = string.rep("a", 64),
    }
end

local function campNativeSave(c, status)
    local proof = receipt(c)
    c.set(c.SC, "HomeTrip", {})
    c.spy(c.SC.HomeTrip, "copyCarReceipt", function(value, vehicleId)
        return value and value.sqlId == vehicleId and value or nil
    end)
    c.set(_G, "SCSplitScreenProbe", {})
    c.spy(SCSplitScreenProbe, "homeVehicleSaveCapability", pass)
    c.spy(SCSplitScreenProbe, "requestHomeVehicleSave", function() return 17 end)
    c.spy(SCSplitScreenProbe, "pollHomeVehicleSave", function() return status end)
    c.spy(SCSplitScreenProbe, "homeVehicleSaveReceipt", function() return proof end)
end

local function holdAndResume(F)
    for _, situation in ipairs({ "on_foot", "active_driver", "stop_pending", "team_not_seated",
        "car_missing", "camp_rejected" }) do
        local state = (situation == "active_driver" or situation == "stop_pending"
            or situation == "team_not_seated") and "driving_home" or "walking_to_car"
        addCase(F, "entry/holdHome/" .. situation, state, "home", function(c)
            if situation ~= "camp_rejected" then fieldDriveSetup(c) end
            if situation == "car_missing" then c.T.cars = {} end
            if state == "driving_home" then
                seatMember(c, 1)
                if situation ~= "team_not_seated" then seatMember(c, 2) end
                c.car.engine = true
                if situation == "stop_pending" then c.T.stopPending = true end
            end
        end, method("holdHome"), carPost)
    end
    for _, situation in ipairs({ "not_held", "walking", "interrupted", "driving", "parking_clear",
        "parking_drives_again", "start_refused" }) do
        local state = ({
            walking = "walking_to_car", interrupted = "interrupted_by_load",
            parking_clear = "parking_home", parking_drives_again = "parking_home",
        })[situation] or "driving_home"
        addCase(F, "entry/resumeHome/" .. situation, state, "home", function(c)
            if situation == "not_held" then enableFieldParking(c) return end
            fieldDriveSetup(c, state)
            if state == "driving_home" or state == "parking_home" then
                seatMember(c, 1)
                seatMember(c, 2)
            end
            if situation == "parking_drives_again" then c.T.polyOffset = 30 end
            if situation == "start_refused" then c.T.startBlocked = true end
            c.spy(c.Car, "planRoadAccess", function(_, at, goal)
                return { roadLength = 60 }, nil,
                    { entryX = at.x, entryY = at.y, exitX = goal.x, exitY = goal.y }
            end)
        end, method("resumeHome"), carPost)
    end
end

local function readyAndCancel(F)
    for _, situation in ipairs({ "loaded", "moving", "running", "unloaded_stopped", "unloaded_uncertain",
        "unsettled" }) do
        local state = situation == "unsettled" and "unloading_home" or "home_wait"
        addCase(F, "entry/campReturnReady/" .. situation, state, "home", function(c)
            if situation == "moving" then c.T.ready = false end
            if situation == "running" then c.car.engine = true end
            if situation == "unloaded_stopped" or situation == "unloaded_uncertain" then
                c.T.cars = {}
                c.trip.engineStopped = situation == "unloaded_stopped"
            end
        end, function(c) return c.Car.campReturnReady(c.trip) end, carPost)
    end
    for _, situation in ipairs({ "settled", "pending", "occupied", "identity_changed", "no_bridge",
        "no_trip", "unsettled" }) do
        local state = situation == "unsettled" and "unloading_home" or "home_wait"
        addCase(F, "entry/campSaveReady/" .. situation, state, "home", function(c)
            if situation == "no_trip" then c.scout.vehicle = nil return end
            c.mission.integration = {}
            if situation == "identity_changed" then c.mission.integration.carId = 99 end
            if situation == "occupied" then seatMember(c, 2) end
            if situation == "settled" or situation == "pending" then
                campNativeSave(c, situation == "settled" and "ready" or "pending")
            elseif situation == "no_bridge" then c.set(_G, "SCSplitScreenProbe", nil) end
        end, method("campSaveReady"), carPost)
    end
    for _, situation in ipairs({ "clear", "seated", "engine_on", "unsettled", "no_car", "unloaded_committed",
        "abandoned_stopped", "abandoned_loaded_stopped", "camp_trip" }) do
        local abandoned = situation == "abandoned_stopped" or situation == "abandoned_loaded_stopped"
        local state = abandoned and "abandoned" or situation == "unsettled" and "unloading_home" or "home_wait"
        addCase(F, "entry/homeArrivalReady/" .. situation, state, "home", function(c)
            if situation ~= "camp_trip" then enableFieldParking(c) end
            if situation == "seated" then seatMember(c, 2) end
            if situation == "engine_on" then c.car.engine = true end
            if situation == "no_car" or situation == "abandoned_stopped" then c.T.cars = {} end
            if situation == "unloaded_committed" then Matrix.unloadedFieldStop(c, true) end
            if abandoned then c.trip.engineStopped = true end
        end, method("homeArrivalReady"), carPost)
    end
    for _, situation in ipairs({ "abandon", "save_pending", "exit_blocked", "car_missing",
        "already_abandoned", "camp_trip" }) do
        local state = situation == "already_abandoned" and "abandoned" or "driving_home"
        addCase(F, "entry/cancelField/" .. situation, state, "home", function(c)
            if situation ~= "camp_trip" then enableFieldParking(c) end
            if situation == "car_missing" or situation == "already_abandoned" then c.T.cars = {} end
            if situation == "already_abandoned" then c.trip.engineStopped = true end
            if situation == "abandon" or situation == "save_pending" or situation == "exit_blocked" then
                seatMember(c, 1)
                seatMember(c, 2)
                c.car.engine = true
                if situation == "exit_blocked" then c.T.exitBlocked = 1 end
                fieldNativeSave(c, situation ~= "save_pending")
            end
        end, method("cancelField"), carPost)
    end
end

local function boardingOrders(F)
    for _, situation in ipairs({ "driver", "passenger", "missing", "reload_rally", "preparing",
        "radio_hold", "not_boarding", "fishing_far", "fishing_near", "fishing_passenger" }) do
        local fishing = situation:match("^fishing_") ~= nil
        local state = fishing and "returning_to_car" or situation == "not_boarding" and "driving_out"
            or "boarding_out"
        addCase(F, "entry/boardingOrderFor/" .. situation, state, fishing and "home" or "outbound",
            function(c)
                if situation == "preparing" then c.scout.departurePreparation = {} end
                if situation == "radio_hold" then c.trip.radioResumeState = "boarding_out" end
                if situation == "missing" or situation == "reload_rally" then c.T.cars = {} end
                if situation == "reload_rally" then c.trip.boardingRally = { hold = true } end
                if fishing then c.scout.search.request.category = "fish" end
                if situation == "fishing_near" then
                    local actor, at = c.T.team[1].actor, c.trip.position
                    actor.x, actor.y, actor.z = at.x, at.y, at.z
                end
            end, function(c)
                local passenger = situation == "passenger" or situation == "fishing_passenger"
                c.order = c.Car.boardingOrderFor(c.T.team[passenger and 2 or 1].actor)
                return c.order ~= nil
            end, function(c)
                local order = c.order
                return order and { seat = order.seat, sqlId = order.sqlId, car = order.car ~= nil,
                    returnApproach = order.returnApproach, expeditionId = order.expeditionId } or nil
            end)
    end
end

local function save(c, restore)
    local transform = restore and c.Car.restoreDescriptor or c.Car.copyDescriptor
    local descriptor = c.badDescriptor ~= nil and c.badDescriptor or c.trip
    local roster = c.badRoster ~= nil and c.badRoster or c.mission.roster
    local result, reason = transform(descriptor, roster, c.mission.leader.id)
    c.savedOutput = result
    return result ~= nil, reason
end

local function copy(c) return save(c, false) end
local function restore(c) return save(c, true) end
local function copied(c) return c.savedOutput end

local function restored(c)
    local trip = c.savedOutput
    if trip then
        return {
            state = trip.state, leg = trip.leg, resumeState = trip.resumeState,
            radioResumeState = trip.radioResumeState, field = trip.field,
            blocker = trip.blocker, recovery = trip.recovery, engineStopped = trip.engineStopped,
        }
    end
end

local function roadsideTrip(c)
    fillFieldTrip(c)
    local trip = c.trip
    local stop = trip.homeStop
    stop.kind, stop.zoneId, stop.parking = "roadside", nil, nil
    stop.radius, stop.roadWidth = 2, 8
    stop.point = { x = 122, y = 102, z = 0 }
    trip.homeStop, trip.departure, trip.siteStop = stop, stop.point, stop.point
    trip.parkingZoneId = "field:roadside"
end


local function descriptorCopies(F)
    local accepted = {
        ordinary = function(c)
            local trip = c.trip
            trip.homeRoadEntrySource, trip.fuelMultiSite, trip.engineStopped = "bay", true, true
            trip.returnRequested, trip.blocker = true, string.rep("x", 135)
            trip.sitePoint, trip.abandonedAt = { x = 161, y = 105, z = 0 }, { x = 103, y = 103, z = 0 }
            trip.lastFailure = { reason = "old_failure", at = { x = 105, y = 102, z = 0 }, obstacle = "tree" }
            trip.parkingRefusal = "parking_turn"
            trip.boardStartedAt, trip.nextRecoveryCheckAt, trip.runtimeNoise = 1, 2, "do not save"
        end,
        field_parking = function(c)
            fillFieldTrip(c)
            c.trip.homeRoadEntrySource, c.trip.engineStopped, c.trip.radioResumeState =
                "bay", false, "parking_home"
        end,
        field_roadside = roadsideTrip,
        legacy_retry_road = function(c)
            c.trip.lastFailure = { reason = "legacy_retry" }
        end,
        legacy_far_road = function(c)
            c.trip.homeRoadEntrySource = "bay"
            c.trip.homeRoadEntry = { x = 240, y = 102, z = 0 }
        end,
        fallback_reason = function(c)
            c.trip.blocker, c.trip.fallbackReason = "unload_pending", "fallback_start"
        end,
        optional_points = function(c)
            c.trip.position, c.trip.sitePoint, c.trip.abandonedAt = {}, { x = -1, y = 1, z = 0 }, {}
        end,
        committed_car = function(c)
            campNativeSave(c, "ready")
            c.trip.campSaveReceipt = receipt(c)
        end,
        held_stream = function(c)
            c.trip.resumeState = "returning_to_car"
            c.trip.recovery = recovery("stream")
            c.trip.recovery.lastAt = 98201
        end,
    }
    for _, row in ipairs({
        { "ordinary", "driving_out", "outbound" }, { "field_parking", "parking_home", "home" },
        { "field_roadside", "unloading_home", "home" }, { "legacy_retry_road", "driving_out", "outbound" },
        { "legacy_far_road", "driving_out", "outbound" }, { "fallback_reason", "fallback_unloading", "home" },
        { "optional_points", "driving_out", "outbound" }, { "committed_car", "home_wait", "home" },
        { "held_stream", "held", "home" },
    }) do
        addCase(F, "save/copy/accept/" .. row[1], row[2], row[3], accepted[row[1]], copy, copied)
    end

    local rejects = {
        { "shape", function(c) c.badDescriptor = "descriptor" end },
        { "state", function(c) c.trip.state = "unknown" end },
        { "leg", function(c) c.trip.leg = "sideways" end },
        { "sql_id", function(c) c.trip.sqlId = 1.25 end },
        { "script", function(c) c.trip.script = "" end },
        { "parking_id", function(c) c.trip.parkingZoneId = "" end },
        { "seat_shape", function(c) c.trip.seats = 1 end },
        { "parking_anchor", function(c) c.trip.parking = { x1 = 1, x2 = 20, y1 = 1, y2 = 20, z = 0 } end },
        { "departure_anchor", function(c) c.trip.departure = { x = -1, y = 102, z = 0 } end },
        { "home_anchor", function(c) c.trip.home = nil end },
        { "site_anchor", function(c) c.trip.siteStop = { x = 102, y = 102, z = 1 } end },
        { "fuel_multisite_type", function(c) c.trip.fuelMultiSite = "yes" end },
        { "field_type", function(c) c.trip.field = 1 end },
        { "field_stop_invalid", function(c) c.trip.field, c.trip.leg = true, "home" end },
        { "field_outbound", function(c) fillFieldTrip(c) end },
        { "home_stop_without_field", function(c) fillFieldTrip(c) c.trip.field = false end },
        { "field_core_mismatch", function(c)
            c.trip.leg = "home" fillFieldTrip(c) c.trip.home = c.trip.departure
        end },
        { "field_road_entry_mismatch", function(c)
            c.trip.leg = "home" fillFieldTrip(c) c.trip.homeRoadEntry = c.trip.departure
        end },
        { "field_site_mismatch", function(c)
            c.trip.leg = "home" fillFieldTrip(c) c.trip.siteStop = c.trip.home
        end },
        { "field_parking_id_mismatch", function(c)
            c.trip.leg = "home" fillFieldTrip(c) c.trip.parkingZoneId = "another_bay"
        end },
        { "field_roadside_id_mismatch", function(c)
            c.trip.leg = "home" roadsideTrip(c) c.trip.parkingZoneId = "another_bay"
        end },
        { "road_entry_point", function(c) c.trip.homeRoadEntry = { x = 1, y = 2, z = 1 } end },
        { "road_entry_source", function(c) c.trip.homeRoadEntrySource = "unverified" end },
        { "roster", function(c) c.badRoster = "leader" end },
        { "duplicate_seat", function(c) c.trip.seats.mate = 0 end },
        { "driver_seat", function(c) c.trip.seats.leader = 3 end },
        { "passenger_seat", function(c) c.trip.seats.mate = 32 end },
        { "extra_seat", function(c) c.trip.seats.stranger = 2 end },
        { "fuel", function(c) c.trip.departureFuel = 1001 end },
        { "heading", function(c) c.trip.departureHeading = -361 end },
        { "camp_save_during_travel", function(c) c.trip.campSaveReceipt = receipt(c) end },
        { "camp_save_invalid_receipt", function(c)
            c.trip.state, c.trip.leg = "home_wait", "home"
            campNativeSave(c, "ready")
            c.trip.campSaveReceipt = { sqlId = 99 }
        end },
        { "failure_reason", function(c) c.trip.lastFailure = { reason = "" } end },
        { "failure_point", function(c) c.trip.lastFailure = { reason = "bad", at = {} } end },
        { "failure_obstacle", function(c) c.trip.lastFailure = { reason = "bad", obstacle = 3 } end },
        { "parking_refusal", function(c) c.trip.parkingRefusal = "" end },
        { "held_resume", function(c) c.trip.state, c.trip.resumeState = "held", "unknown" end },
        { "recovery_range", function(c)
            c.trip.recovery = recovery("road") c.trip.recovery.remainingMs = c.Car.Recovery.limitMs + 1
        end },
        { "recovery_origin", function(c)
            c.trip.recovery = recovery("road") c.trip.recovery.origin = { x = -1 }
        end },
        { "recovery_stream_state", function(c) c.trip.leg, c.trip.recovery = "home", recovery("stream") end },
        { "recovery_settled_state", function(c)
            c.trip.state, c.trip.leg, c.trip.recovery = "home_wait", "home", recovery("road")
        end },
        { "field_engine_state", function(c)
            c.trip.leg = "home" fillFieldTrip(c) c.trip.engineStopped = "stopped"
        end },
        { "radio_without_field", function(c) c.trip.radioResumeState = "walking_to_car" end },
        { "radio_held", function(c)
            c.trip.leg = "home" fillFieldTrip(c) c.trip.radioResumeState = "held"
        end },
        { "radio_abandoned", function(c)
            c.trip.leg = "home" fillFieldTrip(c) c.trip.radioResumeState = "abandoned"
        end },
        { "radio_settled", function(c)
            c.trip.leg = "home" fillFieldTrip(c) c.trip.radioResumeState = "home_wait"
        end },
        { "precedence_anchor_before_field_and_seats", function(c)
            c.trip.departure, c.trip.field, c.trip.seats.mate = {}, "yes", 0
        end },
        { "precedence_recovery_before_radio", function(c)
            c.trip.recovery, c.trip.radioResumeState = { kind = "unknown" }, "unknown"
        end },
    }
    for _, row in ipairs(rejects) do
        addCase(F, "save/copy/reject/" .. row[1], "driving_out", "outbound", row[2], copy, copied)
    end
end

local function descriptorPrecedence(F)
    local groups = {
        { "header", "vehicle_invalid", function(trip) trip.script = "" end },
        { "anchors", "vehicle_anchor_invalid", function(trip) trip.departure = {} end },
        { "home-stop", "vehicle_field_invalid", function(trip) trip.field = true end },
        { "road-entry", "vehicle_road_entry_invalid", function(trip) trip.homeRoadEntry = {} end },
        { "seats", "vehicle_seat_map_invalid", function(trip) trip.seats.mate = 0 end },
        { "drive-limits", "vehicle_fuel_invalid", function(trip) trip.departureFuel = 1001 end },
        { "camp-receipt", "vehicle_camp_save_invalid", function(trip) trip.campSaveReceipt = {} end },
        { "failure", "vehicle_failure_invalid", function(trip) trip.lastFailure = { reason = "" } end },
        { "hold-and-recovery", "vehicle_recovery_invalid", function(trip) trip.recovery = { kind = "unknown" } end },
        { "field-and-radio", "vehicle_hold_invalid", function(trip) trip.radioResumeState = "walking_to_car" end },
    }
    for index = 1, #groups - 1 do
        local first, second = groups[index], groups[index + 1]
        F.case("save/copy/precedence/" .. first[1] .. "-before-" .. second[1], {
            state = "driving_out", leg = "outbound",
            run = function(c)
                local function reject(invalid, expected)
                    local value, reason = c.Car.copyDescriptor(invalid, c.mission.roster, c.mission.leader.id)
                    assert(value == nil and reason == expected,
                        "expected " .. expected .. ", got " .. tostring(reason))
                    return reason
                end
                local earlierOnly, laterOnly = c.clone(c.trip), c.clone(c.trip)
                first[3](earlierOnly)
                second[3](laterOnly)
                c.singleFailures = { earlier = reject(earlierOnly, first[2]), later = reject(laterOnly, second[2]) }
                first[3](c.trip)
                second[3](c.trip)
                local output, reason = c.Car.copyDescriptor(c.trip, c.mission.roster, c.mission.leader.id)
                return output ~= nil, reason
            end,
            observe = function(c) return c.singleFailures end,
        })
    end
end

local function descriptorRestores(F)
    -- Invalid combinations are part of the contract because validation occurs
    -- before remapping, and its rejection order controls the returned reason.
    for _, row in ipairs(states) do
        for _, kind in ipairs({ "none", "road", "stream" }) do
            for _, radio in ipairs({ false, true }) do
                for _, field in ipairs({ false, true }) do
                    local id = table.concat({ "save/restore", row[1], kind,
                        radio and "radio" or "live", field and "field" or "camp" }, "/")
                    local leg = (field or row[1] == "held" or row[1] == "interrupted_by_load")
                        and "home" or row[2]
                    addCase(F, id, row[1], leg, function(c)
                        if field then fillFieldTrip(c) end
                        if row[1] == "held" then c.trip.resumeState = "returning_to_car" end
                        if kind ~= "none" then c.trip.recovery = recovery(kind) end
                        if radio then c.trip.radioResumeState = "boarding_home" end
                    end, restore, restored)
                end
            end
        end
    end
    addCase(F, "save/restore/field-held-parking", "held", "home", function(c)
        fillFieldTrip(c)
        c.trip.resumeState = "parking_home"
    end, restore, restored)
    addCase(F, "save/restore/outbound-held", "held", "outbound", function(c)
        c.trip.resumeState = "driving_out"
    end, restore, restored)
end

local function transitionPhases(F)
    local function add(id, state, leg, phase, resume, fieldOrFuel)
        addCase(F, "save/phase/" .. id, state, leg, function(c)
            c.trip.resumeState = resume
            if fieldOrFuel then c.trip[fieldOrFuel] = true end
        end, function(c) return c.Car.savedTransitionPhaseMatches(c.trip, phase) end)
    end
    for _, leg in ipairs({ "outbound", "home" }) do
        local valid = leg == "home" and "boarding_home" or "boarding_out"
        local invalid = leg == "home" and "boarding_out" or "boarding_home"
        add("rollback/" .. leg .. "/match", "boarding_rollback", leg, valid)
        add("rollback/" .. leg .. "/miss", "boarding_rollback", leg, invalid)
        for _, row in ipairs(states) do
            add("held/" .. leg .. "/" .. row[1], "held", leg, row[1], row[1])
        end
    end
    add("held/field-home-walking", "held", "home", "walking_to_car", "walking_to_car", "field")
    add("held/fuel-outbound-returning", "held", "outbound", "returning_to_car", "returning_to_car", "fuelMultiSite")
    add("held/resume-mismatch", "held", "home", "driving_home", "boarding_home")
    add("ordinary-state", "driving_home", "home", "driving_home", "driving_home")
end

local function outsidePost(c)
    local car = c.scout.vehicle
    return {
        state = car and car.state, phase = c.scout.phase, travelMode = c.scout.travelMode,
        kind = c.scout.kind, woodPreparation = c.scout.wood and c.scout.wood.preparation,
        issue = c.mission.vehicleRestoreIssue,
    }
end

local function outsideRestore(F)
    for _, situation in ipairs({ "fish_return", "not_fishing", "fish_preparation", "departure_preparation",
        "trap_preparation", "trap_out_of_reach", "unprepared" }) do
        local returning = situation == "fish_return" or situation == "not_fishing"
        local state = returning and "returning_to_car" or "walking_to_car"
        addCase(F, "save/outside/expedition/" .. situation, state, returning and "home" or "outbound",
            function(c)
                if situation == "fish_return" or situation == "fish_preparation" then
                    c.scout.search.request.category = "fish"
                end
                if situation == "fish_preparation" then c.scout.fishingPreparation = {} end
                if situation == "departure_preparation" then c.scout.departurePreparation = {} end
                if situation == "trap_preparation" or situation == "trap_out_of_reach" then
                    local anchor = situation == "trap_preparation" and c.trip.siteStop
                        or { x = 250, y = 105, z = 0 }
                    c.scout.trapLine = { phase = "preparing", anchor = anchor }
                end
            end, function(c)
                local loaded = assert(c.Car.restoreDescriptor(c.trip, c.mission.roster, c.mission.leader.id))
                c.installCar(c.mission, { phase = state, vehicle = c.trip }, loaded)
                return true
            end, outsidePost)
    end
    for _, situation in ipairs({ "prepared", "unprepared" }) do
        addCase(F, "save/outside/wood/" .. situation, "walking_to_car", "outbound", nil, function(c)
            local saved = { roster = { "leader", "mate" }, radioSession = c.mission.radioSession,
                scout = { kind = "wood", phase = "walking_to_car", vehicle = c.trip,
                    wood = { tripId = c.mission.radioSession, acquisitions = {}, preparation = situation == "prepared" },
                    destination = { x = 160, y = 105, z = 0 } } }
            local context = {
                workOf = function() return nil end, validWood = pass, validPoint = pass,
                withScout = function() return { scout = {} } end,
                stageWork = function() end, current = function() return c.mission end,
                copyWood = function(wood) return wood end,
                setPhase = c.SC.ExpeditionPhases.restore, syncDeparture = function() end,
                phaseAfterCar = function(phase, car)
                    return car and car.state == "interrupted_by_load" and "interrupted_by_load" or phase
                end,
                restore = function()
                    local loaded = assert(c.Car.restoreDescriptor(c.trip, c.mission.roster, c.mission.leader.id))
                    c.installCar(c.mission, saved.scout, loaded)
                    return true
                end,
            }
            return c.Wood.restoreMission(saved, context, c.SC.ExpeditionKinds.byId("wood"))
        end, outsidePost)
    end
end

function SC_TEST_EXPEDITION_CAR_MATRIX.entrypoints(F)
    recalls(F)
    publicStops(F)
    holdAndResume(F)
    readyAndCancel(F)
    boardingOrders(F)
    descriptorCopies(F)
    descriptorPrecedence(F)
    descriptorRestores(F)
    transitionPhases(F)
    outsideRestore(F)
end
