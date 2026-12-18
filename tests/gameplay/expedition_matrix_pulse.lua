-- SPDX-License-Identifier: MIT
-- Keep pulseScout's real guard order and observe the chosen native or work seam.
local M = SC_TEST_EXPEDITION_MATRIX
M.wrappers("SCExpedition.lua",
    "pollWorkSafety scoutWorldHour squadNeedsWithdrawal scoutFollowersNearLeader "
    .. "squadRoadSnapshot woodNight startReturnFromSite finalInboundLeg retryInboundRoute "
    .. "transmitBlockRequest scoutSiteSnapshot beginSearchAtSite pulseHomecoming homecomingRecord")

local function makeTrace(trace, name, callback)
    return function(...)
        trace[#trace + 1] = name
        if callback then return callback(...) end
    end
end

local function checkPulse(case, variant)
    local SC = LivingFellows
    local E = SC.Expedition
    M.withStateEnvironment(function(env)
        M.mountState(case, env)
        local mission = assert(E.current(), "pulse fixture cannot mount " .. tostring(case.key))
        local scout = assert(mission.scout)
        mission.restoring, mission.suspended = nil, nil
        scout.phase = case.phase
        if scout.phase == "observing" then scout.observingSince = env.clock - 6000 end
        if scout.search then scout.search.deadlineHour = scout.search.deadlineHour or 24 end
        local trace = {}
        local homePulse, carPulse = SC.HomeTrip.pulse, SC.ExpeditionCar.pulse
        if variant == "technical_hold" then
            mission.technicalIssue = { reason = "fixture_known_block" }
        elseif variant == "player_hold" then
            scout.pause = { mode = "holding", reason = "player_hold", playerHold = true }
        elseif variant == "departure_preparation" then
            scout.departurePreparation = {}
        elseif variant == "home_recall" then
            scout.home.recalling = true
        elseif variant == "trap_pending_return" then
            scout.trapLine.pendingReturn = "trap_line_finished"
        elseif variant == "fuel_cleanup" then
            scout.fuel.cleanupRequested = true
        elseif variant == "wood_pending_return" then
            scout.wood.pendingReturnReason = "wood_finished"
        elseif variant == "forage_pending_return" then
            scout.forageReturn = { reason = "fixture_return" }
        elseif variant == "fishing_preparation" then
            scout.fishingPreparation = { reason = "fishing_preparing_rod" }
        end
        local call = function(name, callback) return makeTrace(trace, name, callback) end
        local yes, no = function() return true end, function() return false end
        M.withOverrides(function(set)
            set(E, "_reconcileTrapLineCamp", call("trap_reconcile", no))
            set(E, "_syncDeparturePreparation", call("departure_preparation", no))
            set(E, "_resumeForageReturn", call("forage_return", yes))
            set(E, "_pulseForage", call("forage_work", yes))
            set(E, "_pulseSiteApproach", call("site_approach", yes))
            set(E, "_routeScoutLeg", call("route_leg", yes))
            set(E, "finishAtPlayer", call("finish_at_player", no))
            set(E, "_noteMapScout", call("map_scout"))
            set(E, "_pulseStalledReturn", call("stalled_return", no))
            set(E, "_isWalkingRoadPause", call("walking_pause", no))
            set(SC.HomeTrip, "pulse", call("home_pulse", homePulse))
            set(SC.HomeTrip, "campUnchanged", yes)
            set(SC.HomeTrip, "arrivalReady", call("home_arrival", no))
            set(SC.HomeTrip, "continueApproach", call("home_approach", yes))
            set(SC.ExpeditionCar, "pulse", call("car_pulse", function(...)
                local car = scout.vehicle
                if car.state == "parked_at_site" then return carPulse(...) end
                return car.state ~= "abandoned" and (car.state ~= "home_wait" or car.field ~= nil)
            end))
            set(SC.ExpeditionWood, "safety", call("work_safety"))
            set(SC.ExpeditionWood, "status", call("wood_work", function() return { done = false } end))
            set(SC.ExpeditionFuel, "requestReturn", call("fuel_return", yes))
            set(SC.ExpeditionPlaces, "actorInsideSite", call("inside_site", yes))
            set(SC.ExpeditionPlaces, "siteContainsPoint", call("player_at_site", no))
            set(SC.ExpeditionRoute, "visibleHorde", call("road_horde"))
            set(SC, "ExpeditionNotes", nil)
            set(SC, "Logistics", { expeditionLoadFull = call("load_full", no) })
            M.withLocalOverrides({
                pollWorkSafety = call("poll_work_safety", no),
                scoutWorldHour = call("world_hour", function() return 12 end),
                squadNeedsWithdrawal = call("wounded", function()
                    if variant == "wounded" then return true, mission.leader, 20 end
                    return false
                end),
                scoutFollowersNearLeader = call("followers_near", yes),
                squadRoadSnapshot = call("road_snapshot", function() return { threats = {} } end),
                woodNight = call("wood_night", no),
                startReturnFromSite = call("start_return", function(_, reason)
                    trace[#trace + 1] = tostring(reason)
                    return true
                end),
                finalInboundLeg = call("final_inbound_leg", no),
                retryInboundRoute = call("retry_inbound"),
                transmitBlockRequest = call("transmit_hold"),
                scoutSiteSnapshot = call("observation", function()
                    return { status = "complete" }, "fixture_complete"
                end),
                beginSearchAtSite = call("begin_search"),
                pulseHomecoming = call("homecoming"),
                homecomingRecord = call("homecoming_record"),
            }, function()
                local accepted, reason = M.locals.SCExpedition.pulseScout()
                assert(#trace > 0, "pulse fixture bailed before the guards")
                M.emit("pulse", case.key .. "/" .. variant, accepted, reason, trace,
                    scout.phase, scout.vehicle and scout.vehicle.state,
                    scout.returnRouteHold, scout.pause and scout.pause.reason,
                    mission.technicalIssue and mission.technicalIssue.reason)
            end)
        end)
        local current = E.current()
        if current then current.suspended = true end
        assert(E.reset())
    end)
end

function M.pulse()
    local added = {}
    local function extra(case, variant)
        if added[variant] then return end
        added[variant] = true
        checkPulse(case, variant)
    end
    for _, case in ipairs(M.stateCases) do
        checkPulse(case, "phase")
        if case.kind == "home" and case.phase == "inbound" and case.travel == "straight" then
            extra(case, "home_recall")
        end
        if case.phase == "outbound" then
            if case.kind == "scout" then
                extra(case, "technical_hold")
                extra(case, "player_hold")
                extra(case, "departure_preparation")
                extra(case, "wounded")
            elseif case.kind == "trap_line" then extra(case, "trap_pending_return")
            elseif case.kind == "fuel" then extra(case, "fuel_cleanup")
            elseif case.kind == "wood" then extra(case, "wood_pending_return")
            elseif case.kind == "forage" then extra(case, "forage_pending_return")
            elseif case.kind == "fishing" or case.kind == "fish" then extra(case, "fishing_preparation") end
        end
    end
end
