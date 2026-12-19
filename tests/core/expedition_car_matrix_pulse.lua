-- SPDX-License-Identifier: MIT
local Matrix = SC_TEST_EXPEDITION_CAR_MATRIX

local function rows(F, group, defaultState, defaultLeg, cases)
    for _, entry in ipairs(cases) do
        local name, spec = entry[1], entry[2] or {}
        spec.state, spec.leg = spec.state or defaultState, spec.leg or defaultLeg
        F.case("pulse/" .. group .. "/" .. name, spec)
    end
end

local function recovery(ctx, kind, remaining, reason, lastAt)
    ctx.trip.recovery = { kind = kind, remainingMs = remaining,
        reason = reason or "car_not_loaded", attempts = 1,
        lastAt = lastAt or ctx.now, nextAttemptAt = ctx.now + 10000 }
end

local function missing(ctx) ctx.T.cars = {} end

local function held(ctx, resumeState, blocker, elapsed)
    ctx.trip.resumeState, ctx.trip.blocker = resumeState, blocker
    if elapsed then ctx.trip.recoveryAt = ctx.now - elapsed end
end

local function guards(F)
    rows(F, "guard", "driving_out", "outbound", {
        { "missing-trip", { prepare = function(c) c.scout.vehicle = nil end } },
        { "abandoned", { state = "abandoned" } },
        { "settled-camp", { state = "home_wait", leg = "home" } },
        { "settled-field-loaded", { state = "home_wait", field = true, leg = "home" } },
        { "radio-hold", { state = "held", prepare = function(c)
            c.trip.radioResumeState = "driving_home"
            recovery(c, "road", 250000, "car_not_loaded", 1)
        end } },
        { "preparing-supplies", { state = "walking_to_car", prepare = function(c)
            c.scout.departurePreparation = {}
            recovery(c, "road", 250000, "car_not_loaded", 1)
        end } },
        { "boarding-safety", { state = "boarding_out", prepare = function(c)
            c.set(c.SC, "Senses", { cached = function()
                return { valid = true, time = c.now, immediateCount = 1 }
            end })
            recovery(c, "road", 250000, "car_not_loaded", 1)
        end } },
    })
    rows(F, "site", "parked_at_site", "outbound", {
        { "wait", { phase = "searching", prepare = missing } },
        { "inbound-resumes-car", { phase = "inbound", prepare = function(c)
            c.trip.boardStartedAt = 500
        end } },
        { "guard-before-deadline", { phase = "searching", worldHour = 30, prepare = function(c)
            c.scout.turnHomeAtHour = 25
        end } },
    })
end

local function holds(F)
    rows(F, "hold", "held", "home", {
        { "road-player", { prepare = function(c)
            recovery(c, "road", 30000)
            c.T.playerAboard = true
        end } },
        { "road-managed-stop-pending", { prepare = function(c)
            recovery(c, "road", 30000)
            c.T.driveStatus = { managed = true, phase = "following" }
            c.spy(c.SC.Driving, "_stopOwnedVehicle", function() return false, "drive_stop_pending" end)
        end } },
        { "road-missing-walks-to-load", { prepare = function(c)
            missing(c)
            recovery(c, "road", 30000)
        end } },
        { "road-missing-team-unavailable", { prepare = function(c)
            missing(c)
            recovery(c, "road", 0)
            c.mission.members[c.T.team[2].actor] = nil
        end } },
        { "road-retry-delay", { prepare = function(c) recovery(c, "road", 30000) end } },
        { "road-retry-home", { prepare = function(c)
            recovery(c, "road", 30000)
            c.trip.recovery.nextAttemptAt = c.now
        end } },
        { "road-retry-outbound", { leg = "outbound", phase = "outbound", prepare = function(c)
            recovery(c, "road", 30000)
            c.trip.recovery.nextAttemptAt = c.now
        end } },
        { "road-expires-loaded", { prepare = function(c) recovery(c, "road", 0) end } },
        { "road-expires-absent", { prepare = function(c)
            missing(c)
            recovery(c, "road", 0)
        end } },
        { "wall-clock-preserves-recovery", { now = 301001, prepare = function(c)
            c.spy(c.SC.GameplayUtil, "activeNowMs", function() return 1000 end)
            recovery(c, "road", 300000, "route_blocked", 1000)
            c.trip.recovery.nextAttemptAt = 11000
        end } },
        { "car-not-loaded-approach", { prepare = function(c)
            held(c, "returning_to_car", "car_not_loaded")
            missing(c)
        end } },
        { "field-parking-owner-released", { field = true, prepare = function(c)
            held(c, "parking_home", "parking_bay_blocked")
            c.T.driveStatus = { phase = "released", reason = "parking_blocked", owned = false }
        end } },
        { "field-parking-check-later", { field = true, prepare = function(c)
            held(c, "parking_home", "parking_bay_blocked")
            c.trip.nextRecoveryCheckAt = c.now + 1
        end } },
        { "field-parking-check-now", { field = true, prepare = function(c)
            held(c, "parking_home", "parking_bay_blocked")
        end } },
        { "restart-check-later", { prepare = function(c)
            held(c, "interrupted_by_load", "car_not_loaded")
            c.trip.nextRestartCheckAt = c.now + 1
        end } },
        { "restart-car-reappeared", { prepare = function(c)
            held(c, "interrupted_by_load", "restart_team_unavailable")
            c.trip.missingSince = 900
        end } },
        { "restart-absent-starts-sixty-seconds", { prepare = function(c)
            held(c, "interrupted_by_load", "car_not_loaded")
            missing(c)
        end } },
        { "restart-absent-expires", { prepare = function(c)
            held(c, "interrupted_by_load", "car_not_loaded", 0)
            missing(c)
        end } },
        { "restart-absent-roster-pending", { prepare = function(c)
            held(c, "interrupted_by_load", "car_not_loaded", 0)
            missing(c)
            c.mission.members[c.T.team[2].actor] = nil
        end } },
        { "generic-player-aboard", { prepare = function(c)
            held(c, "driving_home", "player_aboard", 1)
            c.T.playerAboard = true
        end } },
        { "generic-retry-parking", { prepare = function(c)
            held(c, "parking_home", "parking_bay_blocked")
        end } },
        { "generic-starts-fifteen-seconds", { prepare = function(c)
            held(c, "driving_home", "parked_other_car")
        end } },
        { "generic-expires-loaded", { prepare = function(c)
            held(c, "driving_home", "parked_other_car", 0)
        end } },
        { "generic-absent-seated", { prepare = function(c)
            held(c, "driving_home", "parked_other_car", 1)
            c.seat()
            missing(c)
        end } },
        { "generic-absent-drive-stop-pending", { prepare = function(c)
            held(c, "driving_home", "parked_other_car", 1)
            missing(c)
            c.spy(c.SC.Driving, "isDriving", function() return true end)
            c.T.stopPending = true
        end } },
        { "generic-absent-walk", { prepare = function(c)
            held(c, "driving_home", "parked_other_car", 1)
            missing(c)
            c.spy(c.SC.Driving, "isDriving", function() return true end)
        end } },
    })
end

local function deadlines(F)
    local function deadline(c)
        c.scout.turnHomeAtHour, c.scout.arriveByHour = 25, 24
    end
    rows(F, "deadline", "driving_out", "outbound", {
        { "world-hour-nil", { prepare = deadline } },
        { "before", { worldHour = 23.99, prepare = deadline } },
        { "arrival-reserve", { worldHour = 24, prepare = deadline } },
        { "return-time", { worldHour = 25, prepare = deadline } },
        { "return-stop-pending", { worldHour = 25, prepare = function(c)
            deadline(c)
            c.T.stopPending = true
        end } },
        { "walk-to-car-recall", { state = "walking_to_car", worldHour = 25, prepare = deadline } },
        { "boarding-recall", { state = "boarding_out", worldHour = 25, prepare = deadline } },
        { "ignore-on-home-leg", { state = "driving_home", leg = "home", worldHour = 25, prepare = deadline } },

    })
end

local function trapCaller(F)
    for _, state in ipairs({
        "held", "interrupted_by_load", "fallback_unloading", "boarding_rollback",
        "walking_to_car", "boarding_out", "driving_out",
    }) do
        F.case("caller/trap-return/" .. state, {
            state = state, leg = "outbound", worldHour = 25,
            prepare = function(c)
                c.scout.turnHomeAtHour = 24
                c.scout.trapLine = { pendingReturn = "radio_return" }
                c.spy(c.SC.ExpeditionKinds, "beforeSiteReturn", function() return false end)
                local pulse = c.Car.pulse
                c.spy(c.Car, "pulse", function(active, now, hour)
                    return pulse(active, now, hour)
                end)
            end,
            run = function(c) return Matrix.trapReturn(c.mission, { now = c.now }) end,
        })
    end
end

local function initializers(F)
    F.case("entry/initial/camp-dispatch", {
        run = function(c)
            local plan = { sqlId = 44, script = c.trip.script, seats = c.trip.seats,
                zone = c.T.zone, departure = c.trip.departure, entry = c.trip.homeRoadEntry,
                heading = c.trip.departureHeading, exit = c.trip.siteStop, fuel = c.trip.departureFuel }
            return SC_TEST_CAPTURED_LOCALS.SCExpedition.departureCarDescriptor(plan, c.trip.home)
        end,
    })
    F.case("entry/initial/field-dispatch", {
        run = function(c) return c.makeField() end,
    })
end

local function returnToCar(F)
    local function fishing(c) c.scout.search.request.category = "fish" end
    local function expired(c) recovery(c, "stream", 0) end
    rows(F, "return", "returning_to_car", "home", {
        { "fishing-walk", { prepare = fishing } },
        { "fishing-car-unloaded", { prepare = function(c) fishing(c) missing(c) end } },
        { "fishing-stream-expired-loaded", { prepare = function(c) fishing(c) expired(c) end } },
        { "fishing-stream-expired-missing", { prepare = function(c)
            fishing(c) expired(c) missing(c)
        end } },
        { "fishing-stream-expired-roster-missing", { prepare = function(c)
            fishing(c) expired(c) missing(c)
            c.mission.members[c.T.team[2].actor] = nil
        end } },
        { "fishing-cancel-approach-waits", { prepare = function(c)
            fishing(c) c.nearCar(4)
            c.spy(c.SC.Navigation, "peek", function() return { goalAction = "expedition_return_to_car" } end)
            c.spy(c.SC.Navigation, "cancel", function() return false, "navigation_settling" end)
        end } },
        { "fishing-reloaded-and-boards", { prepare = function(c)
            fishing(c) c.nearCar(4)
            recovery(c, "stream", 220000)
            c.spy(c.SC.Navigation, "peek", function() return { goalAction = "expedition_return_to_car" } end)
        end } },
        { "missing-approach", { prepare = missing } },
        { "missing-approach-refused", { prepare = function(c)
            missing(c)
            c.spy(c.SC.Expedition, "approachReturnCar", function() return false, "no_loaded_approach" end)
        end } },
        { "missing-stream-expires", { prepare = function(c) missing(c) expired(c) end } },
        { "missing-stream-expires-seated", { prepare = function(c) c.seat() missing(c) expired(c) end } },
        { "reload-clears-stream", { prepare = function(c) recovery(c, "stream", 2000) end } },
        { "driver-key-denied", { prepare = function(c) c.T.key = false end } },
    })
    rows(F, "stream", "interrupted_by_load", "outbound", {
        { "road-missing", { state = "driving_out", prepare = missing } },
        { "field-home-wait-road-missing", { state = "home_wait", field = true, leg = "home", prepare = function(c)
            c.trip.engineStopped = true
            missing(c)
        end } },
        { "field-home-wait-committed", { state = "home_wait", field = true, leg = "home", prepare = function(c)
            Matrix.unloadedFieldStop(c, true)
        end } },
        { "field-home-wait-proof-pending", { state = "home_wait", field = true, leg = "home", prepare = function(c)
            Matrix.unloadedFieldStop(c, false)
        end } },
        { "field-home-wait-recovery-approaches", { field = true, state = "held", leg = "home", prepare = function(c)
            c.trip.engineStopped = true
            missing(c) held(c, "home_wait", "car_not_loaded") recovery(c, "road", 200000)
        end } },
        { "restart-missing-start", { prepare = missing } },
        { "restart-missing-at-limit", { prepare = function(c)
            missing(c) c.trip.missingSince = c.now - 30000
        end } },
        { "restart-missing-after-limit", { prepare = function(c)
            missing(c) c.trip.missingSince = c.now - 30001
        end } },
        { "road-reloaded-expired", { state = "boarding_out", prepare = function(c) recovery(c, "road", 0) end } },
    })
end

local function locked(c)
    c.spy(c.car, "getPassengerDoor", function()
        return { getDoor = function()
            return { isLocked = function() return true end }
        end }
    end)
end

local function board(F)
    rows(F, "board", "boarding_out", "outbound", {
        { "walk-out", { state = "walking_to_car" } },
        { "walk-home-field", { state = "walking_to_car", field = true, leg = "home" } },
        { "walk-key-denied", { state = "walking_to_car", prepare = function(c) c.T.key = false end } },
        { "restart-out", { state = "interrupted_by_load" } },
        { "restart-home", { state = "interrupted_by_load", leg = "home" } },
        { "restart-fallback-walk", { state = "interrupted_by_load", prepare = function(c) c.T.fuel = 0 end } },
        { "restart-recoverable-route", { state = "interrupted_by_load", prepare = function(c)
            c.T.routeFailure = "no_route"
        end } },
        { "restart-held-health", { state = "interrupted_by_load", prepare = function(c)
            c.T.health = 20
        end } },
        { "field-locked-held", { state = "boarding_home", field = true, leg = "home", prepare = locked } },
        { "locked-waits", { prepare = function(c)
            c.trip.boardStartedAt = c.now - 1000 locked(c)
        end } },
        { "locked-deadline", { prepare = function(c)
            c.trip.boardStartedAt = c.now - 120000 locked(c)
        end } },
        { "locked-retry-expired", { prepare = function(c)
            c.trip.boardStartedAt = c.now - 20000 locked(c)
            c.trip.boardingRally = { leg = "outbound", doorRetry = {
                startedAt = 2000, nextAt = 5000, deadline = 20000, reason = "passenger_door_locked",
            } }
        end } },
        { "team-wait", { prepare = function(c) c.trip.boardStartedAt = c.now - 2000 end } },
        { "team-deadline-equal", { now = 120000, prepare = function(c) c.trip.boardStartedAt = 0 end } },
        { "team-deadline-expired", { now = 120001, prepare = function(c) c.trip.boardStartedAt = 0 end } },
        { "team-deadline-uses-active-clock", { now = 301001, prepare = function(c)
            c.trip.boardStartedAt = 0
            c.spy(c.SC.GameplayUtil, "activeNowMs", function() return 1000 end)
        end } },
        { "depart-recovery", { prepare = function(c) c.seat() c.T.routeFailure = "no_route" end } },
        { "depart-rollback", { prepare = function(c) c.seat() c.car.script = "Base.Van" end } },
        { "drive-start", { prepare = function(c) c.seat() end } },
        { "drive-start-home", { state = "boarding_home", leg = "home", prepare = function(c) c.seat() end } },
        { "drive-start-recovery", { prepare = function(c)
            c.seat()
            c.spy(c.SC.Driving, "drive", function() return false, "engine_failed" end)
        end } },
        { "drive-start-rollback", { prepare = function(c) c.seat() c.T.startBlocked = true end } },
        { "deferred-waits", { prepare = function(c) c.seat() c.T.deferDrive = true end } },
        { "deferred-deadline", { now = 120001, prepare = function(c)
            c.seat() c.T.deferDrive = true c.trip.boardStartedAt = 0
        end } },
    })
end

local function driving(F)
    local function status(c, result, reason, phase)
        c.T.driveStatus = { result = result, phase = phase or "following", reason = reason }
    end
    rows(F, "drive", "driving_out", "outbound", {
        { "arrive-site", { prepare = function(c) status(c, "arrived") end } },
        { "arrive-home", { state = "driving_home", leg = "home", prepare = function(c) status(c, "arrived") end } },
        { "arrive-released", { prepare = function(c) status(c, "arrived", nil, "released") end } },
        { "road-recovery-expires", { prepare = function(c) recovery(c, "road", 0) end } },
        { "road-recovery-progress", { prepare = function(c)
            recovery(c, "road", 2000)
            c.trip.recovery.origin = { x = c.car.x - 14, y = c.car.y, z = 0 }
            status(c)
        end } },
        { "failed-stream", { prepare = function(c) status(c, "failed", "streaming_stalled") end } },
        { "failed-near-road-park", { state = "driving_home", leg = "home", prepare = function(c)
            status(c, "failed", "route_blocked")
        end } },
        { "failed-far-road-recovers", { state = "driving_home", leg = "home", prepare = function(c)
            c.car.x = 126
            status(c, "failed", "route_blocked")
        end } },
        { "failed-unsupported-fallback", { prepare = function(c) status(c, "failed", "unknown_engine_fault") end } },
        { "failed-road-recovers", { prepare = function(c)
            status(c, "failed", "road_access_vehicle_blocked")
            c.T.driveStatus.circles = { { x = 110, y = 103, radius = 1.5, fixedTerrain = true } }
        end } },
        { "interrupted-player", { prepare = function(c)
            status(c, "interrupted")
            c.T.playerAboard = true
        end } },
        { "interrupted-unloads", { prepare = function(c) status(c, "interrupted", "manual_stop") end } },
        { "status-missing", {} },
        { "status-still-missing-at-limit", { prepare = function(c) c.trip.statusMissingSince = c.now - 5000 end } },
        { "status-still-missing-after-limit", { prepare = function(c) c.trip.statusMissingSince = c.now - 5001 end } },
        { "status-returns", { prepare = function(c)
            status(c)
            c.trip.statusMissingSince = c.now - 6000
        end } },
    })
end

local function stopAtRoadside(ctx, ready)
    local stop = ctx.makeField("roadside").homeStop
    ctx.trip.homeStop = stop
    ctx.car.x, ctx.car.y = stop.point.x, stop.point.y
    ctx.T.ready = ready
end

local function parking(F)
    local function approaching(c, stage, result, phase)
        c.car.x = 95
        c.trip.approachStartedAt = c.now - 200
        c.trip.approachStage = stage
        c.T.driveStatus = { phase = phase or "approaching", result = result }
    end
    local function roadApproach(c)
        c.car.x = 79
        c.T.driveStatus = { roadGoal = { x = 85, y = 102, z = 0 } }
    end
    rows(F, "park", "parking_home", "home", {
        { "field-roadside-clear", { field = true, prepare = function(c) stopAtRoadside(c, true) end } },
        { "field-roadside-refused", { field = true, prepare = function(c) stopAtRoadside(c, false) end } },
        { "bay-changed", { prepare = function(c) c.T.zone.x2 = 111 end } },
        { "bay-not-stationary", { prepare = function(c) c.T.ready = false end } },
        { "bay-settle-at-limit", { prepare = function(c)
            c.T.ready = false c.trip.parkingSettleStartedAt = c.now - 10000
        end } },
        { "bay-settle-after-limit", { prepare = function(c)
            c.T.ready = false c.trip.parkingSettleStartedAt = c.now - 10001
        end } },
        { "bay-settle-owned-arrival", { prepare = function(c)
            c.trip.approachStartedAt = c.now - 1000
            c.T.ready = false c.T.driveStatus = { result = "arrived" }
        end } },
        { "bay-fits", {} },
        { "approach-failed", { prepare = function(c)
            approaching(c, "bay", "failed")
            c.T.driveStatus.firstParkingRefusal = "parking_bay_blocked"
        end } },
        { "approach-released", { prepare = function(c) approaching(c, "bay", nil, "released") end } },
        { "approach-arrived-road", { prepare = function(c) approaching(c, "road", "arrived") end } },
        { "approach-arrived-driveway", { prepare = function(c) approaching(c, "driveway", "arrived") end } },
        { "approach-arrived-bay-outside", { prepare = function(c) approaching(c, "bay", "arrived") end } },
        { "approach-aligning", { prepare = function(c) approaching(c, "bay", nil, "parking_aligning") end } },
        { "approach-resumes-after-aligning", { prepare = function(c)
            approaching(c, "bay")
            c.trip.parkingAligning = true
        end } },
        { "approach-running", { prepare = function(c) approaching(c, "bay") end } },
        { "approach-timeout", { prepare = function(c)
            approaching(c, "bay")
            c.trip.approachStartedAt = c.now - 30001
        end } },
        { "road-end-unavailable", { prepare = function(c) c.car.x = 70 end } },
        { "road-leg", { prepare = roadApproach } },
        { "road-leg-refused", { prepare = function(c)
            roadApproach(c)
            c.spy(c.SC.Driving, "approach", function() return false, "road_start_refused" end)
        end } },
        { "driveway-leg", { prepare = function(c)
            c.car.x = 87
            c.T.driveStatus = { roadGoal = { x = 85, y = 102, z = 0 } }
        end } },
        { "bay-leg", { prepare = function(c) c.car.x = 95 end } },
        { "bay-leg-recenters", { prepare = function(c)
            c.car.x = 95
            c.trip.departure = { x = 100, y = 102, z = 0 }
        end } },
        { "bay-leg-obstruction", { prepare = function(c)
            c.car.x = 95 c.T.accessBlocked = true
        end } },
        { "bay-leg-refused", { prepare = function(c)
            c.car.x = 95
            c.spy(c.SC.Driving, "approach", function() return false, "bay_start_refused" end)
        end } },
    })
end

local function unload(F)
    local function save(c, ready)
        c.set(c.SC, "HomeTrip", {})
        c.spy(c.SC.HomeTrip, "carStopReady", function() return ready, not ready and "home_car_save_pending" or nil end)
    end
    rows(F, "unload", "unloading_site", "outbound", {
        { "engine-coasting", { prepare = function(c) c.T.ready = false end } },
        { "engine-shutdown-pending", { prepare = function(c)
            c.car.engine, c.car.stopDelayed = true, true
        end } },
        { "foreign-occupant", { prepare = function(c) c.car.occupied[2] = { id = "stranger" } end } },
        { "blocked-seat", { prepare = function(c) c.seat() c.T.exitBlocked = 1 end } },
        { "site-crew-exits", { prepare = function(c) c.seat() end } },
        { "site-retains-player-aboard-blocker", { prepare = function(c)
            c.seat()
            c.T.playerAboard = true
            c.set(c.SC.Vehicle, "EXIT_ANIMATING", "vehicle_exit_animating")
        end, run = function(c)
            assert(c.Car.pulse(c.mission, c.now))
            assert(c.trip.state == "unloading_site" and c.trip.blocker == "player_aboard",
                "a player aboard must first hold the site unload")
            c.T.playerAboard = false
            local result = c.Car.pulse(c.mission, c.now + 1000)
            assert(c.trip.state == "parked_at_site", "the site unload must then settle")
            return result
        end } },
        { "site-already-recalled", { prepare = function(c) c.trip.returnRequested = true end } },
        { "camp-home-settles", { state = "unloading_home", leg = "home", prepare = function(c) c.seat() end } },
        { "camp-save-waits", { state = "unloading_home", leg = "home", prepare = function(c)
            c.mission.returnCamp = {}
            c.spy(c.Car, "_campSaveBarrier", function() return false, "return_car_save_pending" end)
        end } },
        { "camp-save-ripe", { state = "unloading_home", leg = "home", prepare = function(c)
            c.mission.returnCamp = {}
            c.trip.blocker = "return_car_save_pending"
            c.spy(c.Car, "_campSaveBarrier", function() return true, 42 end)
        end } },
        { "field-save-waits", { field = true, state = "unloading_home", leg = "home", prepare = function(c) save(c, false) end } },
        { "field-save-ripe", { field = true, state = "unloading_home", leg = "home", prepare = function(c)
            save(c, true)
            c.trip.blocker, c.scout.road, c.scout.roadRoute = "home_car_save_pending", {}, {}
        end } },
        { "rollback-abandons", { state = "boarding_rollback", phase = "boarding_out", prepare = function(c)
            c.trip.blocker = "boarding_deadline"
        end } },
        { "fallback-home-abandons", { state = "fallback_unloading", leg = "home", prepare = function(c)
            c.trip.blocker = "manual_stop"
        end } },
        { "fallback-field-save-waits", { state = "fallback_unloading", field = true, leg = "home", prepare = function(c)
            save(c, false)
        end } },
        { "fallback-field-save-ripe", { state = "fallback_unloading", field = true, leg = "home", prepare = function(c)
            save(c, true)
        end } },
        { "fallback-board-cancel-pending", { state = "fallback_unloading", prepare = function(c)
            c.spy(c.SC.Vehicle, "cancelExpeditionBoarding", function() return false, "boarding_owned" end)
        end } },
        { "fallback-leader-position-absent", { state = "fallback_unloading", prepare = function(c)
            c.mission.leader.actor.x = nil
        end } },
        { "unknown-state", { state = "unknown_case", phase = "outbound" } },
    })
end

local function staleExitBlocker(F)
    F.case("pulse/unload/site-exit-blocker-through-successful-return", {
        state = "unloading_site", leg = "outbound",
        prepare = function(c)
            c.seat()
            local firstExit = true
            c.set(c.SC.Vehicle, "EXIT_ANIMATING", "vehicle_exit_animating")
            c.spy(c.SC.Vehicle, "exit", function(actor)
                if firstExit then
                    firstExit = false
                    return false, "vehicle_exit_animating"
                end
                assert(not actor.car.engine, "the engine must stop before exit")
                actor.car.occupied[actor.seat] = nil
                actor.car, actor.seat = nil, nil
                return true
            end)
            c.spy(c.Car, "_campSaveBarrier", function() return true, 42 end)
            c.mission.returnCamp = {}
        end,
        run = function(c)
            c.exitBlockerTimeline = {}
            local now = c.now
            local function pulse()
                assert(c.Car.pulse(c.mission, now))
                c.exitBlockerTimeline[#c.exitBlockerTimeline + 1] = {
                    state = c.trip.state, blocker = c.trip.blocker,
                }
                now = now + 1000
            end
            pulse()
            if c.trip.state ~= "unloading_site" or c.trip.blocker ~= "vehicle_exit_animating" then
                error("site exit lost its blocker before the animation completed")
            end
            pulse()
            if c.trip.state ~= "parked_at_site" or c.trip.blocker ~= nil then
                error("successful site unload clears the completed exit blocker")
            end
            assert(c.Car.requestReturn(c.mission, now, "radio_return"))
            pulse()
            c.seat()
            pulse()
            c.T.driveStatus = { phase = "arrived", result = "arrived" }
            pulse()
            pulse()
            pulse()
            return true
        end,
        observe = function(c) return c.exitBlockerTimeline end,
    })
end

local function activeDeadlines(F)
    local priorPauseMs = 1000000
    local function run(c, advance, afterExpiry, active, startedAt)
        local function pulse(activeDelta, wallDelta)
            active = active + activeDelta
            c.T.now = c.T.now + wallDelta
            assert(c.Car.pulse(c.mission, c.T.now))
        end
        c.set(c.SC.GameplayUtil, "activeNowMs", function() return active end)
        local originalState = c.trip.state
        pulse(0, 0)
        assert(c.trip.state == originalState, "the deadline must first be armed")
        if startedAt then
            assert(startedAt(c.trip) == active, "the timer must start on the active gameplay clock")
        end
        pulse(0, 400001)
        assert(c.trip.state == originalState, "paused wall time consumed the expedition deadline")
        pulse(advance - 1, advance - 1)
        assert(c.trip.state == originalState, "the deadline expired before the active-time limit")
        pulse(1, 1)
        assert(c.trip.state == afterExpiry, "the deadline did not expire at its active-time limit")
        return true
    end
    local cases = {
        { "generic-hold", { state = "held", prepare = function(c)
            held(c, "driving_home", "temporary_stop_pending")
        end }, 15000, "fallback_unloading" },
        { "initial-car-missing", { state = "interrupted_by_load", prepare = missing },
            30001, "held" },
        { "drive-status-missing", { state = "driving_out" }, 5001, "held" },
        { "parking-settle", { state = "parking_home", prepare = function(c) c.T.ready = false end },
            10001, "held" },
        { "parking-approach", { state = "parking_home", prepare = function(c, previousPause)
            c.car.x = 95
            c.trip.approachStage, c.trip.parkingAligning = "bay", true
            c.trip.approachStartedAt = c.now - (previousPause or 0) - 1000
            c.T.driveStatus = { phase = "approaching" }
        end }, 30001, "held" },
        { "field-parking-recheck", { state = "held", field = true, prepare = function(c)
            held(c, "parking_home", "parking_bay_blocked")
            c.trip.nextRecoveryCheckAt = c.now + 2000
        end }, 2000, "parking_home" },
        { "road-retry", { state = "held", prepare = function(c)
            held(c, "driving_home", "route_blocked")
            recovery(c, "road", 300000, "route_blocked")
        end }, 10000, "boarding_home" },
        { "stream-recovery", { state = "returning_to_car", prepare = missing },
            300000, "abandoned" },
    }
    -- Compare both clocks before the first pulse. Equal starts protect the
    -- existing pause test. Diverged starts also catch writing the wrong stamp.
    local starts = {
        ["generic-hold"] = function(trip) return trip.recoveryAt and trip.recoveryAt - 15000 end,
        ["initial-car-missing"] = function(trip) return trip.missingSince end,
        ["drive-status-missing"] = function(trip) return trip.statusMissingSince end,
        ["parking-settle"] = function(trip) return trip.parkingSettleStartedAt end,
        ["parking-approach"] = function(trip) return trip.approachStartedAt end,
        ["stream-recovery"] = function(trip) return trip.recovery and trip.recovery.lastAt end,
    }
    for _, entry in ipairs(cases) do
        local id, spec, advance, afterExpiry = entry[1], entry[2], entry[3], entry[4]
        spec.leg = spec.state == "driving_out" and "outbound" or "home"
        spec.run = function(c) return run(c, advance, afterExpiry, c.now) end
        F.case("pulse/active-deadline/" .. id, spec)
        local startedAt = starts[id]
        if startedAt then
            F.case("pulse/active-deadline/diverged-start/" .. id, {
                state = spec.state, leg = spec.leg, now = 100000 + priorPauseMs,
                prepare = spec.prepare and function(c) spec.prepare(c, priorPauseMs) end,
                run = function(c) return run(c, advance, afterExpiry, c.now - priorPauseMs, startedAt) end,
            })
        end
    end

    local function prepareRestart(c)
        held(c, "interrupted_by_load", "car_not_loaded")
        missing(c)
    end
    local function runRestart(c, active)
        c.set(c.SC.GameplayUtil, "activeNowMs", function() return active end)
        assert(c.Car.pulse(c.mission, c.now))
        assert(c.trip.recoveryAt == active + 60000, "cold restart must keep its 60-second allowance")
        assert(c.Car.pulse(c.mission, c.now + 400001))
        assert(c.trip.state == "held", "paused wall time consumed the restart hold")
        active = active + 60000
        assert(c.Car.pulse(c.mission, c.now + 460001))
        assert(c.trip.state == "abandoned", "expired active restart hold must allow walking")
        return true
    end
    F.case("pulse/active-deadline/restart-hold", {
        state = "held", leg = "home", prepare = prepareRestart,
        run = function(c) return runRestart(c, c.now) end,
    })
    F.case("pulse/active-deadline/diverged-start/restart-hold", {
        state = "held", leg = "home", prepare = prepareRestart, now = 100000 + priorPauseMs,
        run = function(c) return runRestart(c, c.now - priorPauseMs) end,
    })
    F.case("pulse/active-deadline/recovery-cold-restore", {
        state = "returning_to_car", leg = "home", prepare = missing,
        run = function(c)
            local active = c.now
            c.set(c.SC.GameplayUtil, "activeNowMs", function() return active end)
            assert(c.Car.pulse(c.mission, c.now))
            active = active + 1250
            assert(c.Car.pulse(c.mission, c.now + 1250))
            local saved = assert(c.Car.exportDescriptor(c.trip, c.T.team, "leader"))
            assert(saved.recovery.remainingMs == 298750, "save must keep the exact remaining active budget")
            local restored = assert(c.Car.restoreDescriptor(saved, c.T.team, "leader"))
            assert(not restored.recovery.lastAt and not restored.recovery.nextAttemptAt,
                "a cold recovery must start with fresh runtime timestamps")
            c.scout.vehicle = restored
            active = active + 400001
            assert(c.Car.pulse(c.mission, c.now + 401251))
            assert(restored.recovery.remainingMs == 298750, "offline time must not debit the recovery budget")
            active = active + 1000
            assert(c.Car.pulse(c.mission, c.now + 402251))
            assert(restored.recovery.remainingMs == 297750, "restored recovery must continue to spend active time")
            return true
        end,
    })

    local function runBoardingClear(c, active)
        local threatened = true
        local function pulse(activeDelta, wallDelta)
            active = active + activeDelta
            c.T.now = c.T.now + wallDelta
            assert(c.Car.pulse(c.mission, c.T.now))
        end
        c.set(c.SC.GameplayUtil, "activeNowMs", function() return active end)
        c.set(c.SC, "Senses", { cached = function()
            return { valid = true, time = c.T.now, immediateCount = threatened and 1 or 0 }
        end })
        c.trip.boardStartedAt = active
        pulse(0, 0)
        assert(c.trip.boardingRally.hold, "nearby threat must hold boarding")
        threatened = false
        pulse(1000, 1000)
        assert(c.trip.boardingRally.hold.clearSince == active, "the safe interval must start")
        pulse(0, 400001)
        assert(c.trip.boardingRally.hold, "paused wall time consumed the safe interval")
        pulse(4999, 4999)
        assert(c.trip.boardingRally.hold, "the safe interval ended too early")
        pulse(1, 1000)
        assert(not c.trip.boardingRally.hold, "a full active safe interval must release boarding")
        assert(c.trip.boardStartedAt == active, "the board age must exclude the full safety hold")
        return true
    end
    F.case("pulse/active-deadline/boarding-clear", {
        state = "boarding_out", leg = "outbound",
        run = function(c) return runBoardingClear(c, c.now) end,
    })
    F.case("pulse/active-deadline/diverged-start/boarding-clear", {
        state = "boarding_out", leg = "outbound", now = 100000 + priorPauseMs,
        run = function(c) return runBoardingClear(c, c.now - priorPauseMs) end,
    })
end


function Matrix.pulseCases(F)
    guards(F)
    holds(F)
    deadlines(F)
    trapCaller(F)
    initializers(F)
    returnToCar(F)
    board(F)
    driving(F)
    parking(F)
    unload(F)
    staleExitBlocker(F)
    activeDeadlines(F)
end
