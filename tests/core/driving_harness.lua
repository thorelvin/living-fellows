-- SPDX-License-Identifier: MIT
local SC, T = LivingFellows, SC_DRIVING_TEST
local Driving, Supervisor = SC.Driving, SC.ActionSupervisor
local checks = 0
local function check(ok, message)
    checks = checks + 1
    assert(ok, "driving check " .. tostring(checks) .. ": " .. message)
end
local player = { id = "player", x = 99, y = 100, z = 0, getVehicle = function() return nil end }
local goal = { x = 200, y = 100, z = 0 }
local function manual(id)
    local actor = T.actor(id)
    check(Driving.start(actor), "native wheel starts under a drive lease")
    return actor
end
local function managed(id, options)
    local actor = T.actor(id)
    check(Driving.drive(actor, goal, options), "bounded driving job starts")
    return actor
end

do
    local actor = T.actor("seat-animation-departure")
    local oldPending = SC.Vehicle.seatAnimationPending
    local pending = true
    SC.Vehicle.seatAnimationPending = function(vehicle) return pending and vehicle == actor.vehicle end
    local started, reason = Driving.drive(actor, goal)
    check(started and reason == "vehicle_seat_animating" and not T.native[actor],
        "managed route accepts the lease without starting the native wheel during exact seat animation")
    Driving.tick()
    check(not T.native[actor] and Driving.jobStatus(actor).phase == "waiting",
        "repeated powertrain polling cannot pull away during a seat transition")
    pending = false
    Driving.tick()
    check(T.native[actor] and T.native[actor].active,
        "the original drive lease starts automatically after all exact seats finish")
    check(Driving.stop(actor, "test_done"), "the settled drive releases normally")
    SC.Vehicle.seatAnimationPending = oldPending
    T.records[actor.id] = nil
end

do
    local actor = managed("emergency-seat-exit")
    local vehicle, token = actor.vehicle, Supervisor.current(actor)
    check(not Driving.releaseForEmergencyExit(actor, {}) and Supervisor.isCurrent(token)
        and T.native[actor].active, "emergency exit cannot release a different car's driving job")
    vehicle.driver = {}
    check(not Driving.releaseForEmergencyExit(actor, vehicle) and Supervisor.isCurrent(token),
        "emergency exit requires that same actor still physically owns the driver's seat")
    vehicle.driver = actor
    check(Driving.releaseForEmergencyExit(actor, vehicle) and not Supervisor.isCurrent(token)
        and not T.native[actor].active, "the parked exact driver lease releases before emergency exit")
    T.records[actor.id] = nil
end

do
    local actor = T.actor("impaired-driver")
    SC.provideRole("drivingFitness", "Habits")
    SC.Habits = { isImpairedDriver = function(candidate)
        return candidate == actor and candidate.impaired == true
    end }
    actor.impaired = true
    check(select(2, Driving.drive(actor, goal)) == "driver_impaired"
        and not Supervisor.current(actor) and T.native[actor] == nil,
        "impairment refuses an owned route before a native start or lease")
    check(select(2, Driving.takeWheel(actor, actor.vehicle)) == "driver_impaired",
        "impairment refuses to take the wheel")
    actor.impaired = false
    check(Driving.drive(actor, goal), "the same sober driver can take the route")
    actor.impaired = true
    check(select(2, Driving.cruise(actor, 12, 0, true)) == "driver_impaired",
        "impairment refuses propulsion on an existing lease")
    Driving.tick()
    local status = Driving.jobStatus(actor)
    check(status and status.result == "failed" and status.reason == "driver_impaired",
        "the driving tick safely parks a newly impaired driver with its own reason")
    check(Driving.stop(actor, "test_done") and Supervisor.current(actor) == nil,
        "impairment still allows normal wheel release")
    actor.impaired = false
    check(Driving.start(actor), "the sober driver can also enter manual wheel mode")
    actor.impaired = true
    check(Driving.hold(actor), "impairment still allows an existing manual driver to brake")
    check(Driving.stop(actor, "test_done"), "an impaired manual driver can release the wheel")
    SC.Habits = nil
    T.records[actor.id] = nil
end

do
    local actor, other = T.actor("popup-driver"), T.actor("popup-other")
    local oldProtection = SC.Actor.setPlayerAttackProtected
    local oldLiving = SC.Registry.living
    local oldScanLane = SCBridge.scanLane
    local writes, scans = 0, 0
    SC.Actor.setPlayerAttackProtected = function() writes = writes + 1; return true end
    SCBridge.scanLane = function() return true end
    SC.Registry.living = function() scans = scans + 1; return { actor, other } end
    check(SC.Commands.peekExisting(actor) == nil and SC.Commands.peekExisting(nil) == nil,
        "a cold popup command read does not initialize actor state")
    local cold = SC.Convoy.popupFacts({ actor, other })
    check(cold.commands[actor] == nil and writes == 0 and scans == 0,
        "popup convoy facts do not initialize cold state or rescan the roster")
    local command = SC.Commands.peek(actor)
    check(SC.Commands.peekExisting(actor) == command,
        "existing command reads return the initialized actor state")
    writes = 0
    local states = { [actor] = command, [other] = { recruited = true, order = "follow" } }
    local facts = SC.Convoy.popupFacts({ actor, other }, states)
    states[other].followCarSqlId = 999
    local car = actor.vehicle
    actor.vehicle, car.driver = nil, nil
    function car:getSqlId() return 909 end
    check(SC.Convoy.preflight(actor, car, player, facts) == 909
        and SC.Convoy.preflight(other, car, player, facts) == 909
        and scans == 0 and writes == 0 and SC.Commands.peekExisting(other) == nil,
        "many popup preflights reuse captured facts without state writes or nested roster scans")
    -- Someone on an add-on's escort never takes a car's wheel.
    local idOf = SC.GameplayUtil.idOf
    SC.GameplayUtil.idOf = function(value) return value == actor and "sc-escorted" or idOf(value) end
    SC.PeopleEscort = { isEscortedId = function(id) return id == "sc-escorted" end }
    check(select(2, SC.Convoy.preflight(actor, car, player, facts)) == "not_recruited"
        and SC.Convoy.preflight(other, car, player, facts) == 909,
        "the escorted person is refused as a driver while a companion is not")
    SC.PeopleEscort, SC.GameplayUtil.idOf = nil, idOf
    local assigned = SC.Convoy.popupFacts({ actor, other }, states)
    check(select(2, SC.Convoy.preflight(actor, car, player, assigned)) == "one_follow_car_at_a_time",
        "one popup snapshot records the other follow-car assignment")
    other.data.SC_FollowCarSqlId = 999
    check(select(2, SC.Convoy.preflight(actor, car, player)) == "one_follow_car_at_a_time"
        and scans == 1,
        "ordinary command preflight revalidates a fresh assignment after popup capture")
    SC.Actor.setPlayerAttackProtected, SC.Registry.living = oldProtection, oldLiving
    SCBridge.scanLane = oldScanLane
    T.records[actor.id], T.records[other.id] = nil, nil
end

do
    local actor = managed("car-hold-owned-stop")
    local vehicle, token = actor.vehicle, Supervisor.current(actor)
    local parks = T.parks
    check(select(2, Driving._stopOwnedVehicle(actor, {})) == "drive_owner_mismatch"
        and T.parks == parks and T.native[actor].active,
        "car hold cannot stop a managed job through a replacement vehicle object")
    actor.vehicle = {}
    check(not Driving._stopOwnedVehicle(actor, vehicle) and T.parks == parks,
        "car hold requires the actor to remain in its job's exact native vehicle")
    actor.vehicle = vehicle
    vehicle.driver = {}
    check(not Driving._stopOwnedVehicle(actor, vehicle) and T.parks == parks,
        "car hold cannot stop a different native driver")
    vehicle.driver = actor
    local isCurrent = Supervisor.isCurrent
    Supervisor.isCurrent = function(candidate)
        if candidate == token then return false end
        return isCurrent(candidate)
    end
    check(not Driving._stopOwnedVehicle(actor, vehicle) and T.parks == parks,
        "car hold cannot use a superseded managed supervisor token")
    Supervisor.isCurrent = isCurrent
    actor.companion = false
    check(not Driving._stopOwnedVehicle(actor, vehicle) and T.parks == parks,
        "car hold cannot stop a stale unregistered native actor")
    actor.companion = true
    T.stopRejected = true
    check(not Driving._stopOwnedVehicle(actor, vehicle, "home_radio_hold")
        and Supervisor.current(actor) == token and Driving.jobStatus(actor).phase == "stopping",
        "a rejected owned stop retains the exact token for braking retry")
    T.stopRejected = false
    check(Driving._stopOwnedVehicle(actor, vehicle, "home_radio_hold")
        and not T.native[actor].active and Supervisor.current(actor) == nil,
        "a verified owned stop releases only its exact managed job")
    parks = T.parks
    check(not Driving._stopOwnedVehicle(actor, vehicle) and T.parks == parks,
        "car hold has no native-stop fallback after the managed job is gone")
    local direct = manual("car-hold-manual-negative")
    parks = T.parks
    check(not Driving._stopOwnedVehicle(direct, direct.vehicle) and T.parks == parks,
        "car hold cannot claim an unrelated manual wheel lease")
    Driving.release(direct)
end

do
    local actor = managed("taxi-corner-speed", { speedKmh = 20,
        cornerSpeedScale = 2 })
    check(T.tunedFollow and T.tunedFollow.actor == actor
        and T.tunedFollow.speed == 20 and T.tunedFollow.scale == 2,
        "taxi route forwards its corner setting to the native bridge")
    Driving.release(actor)
    T.tunedFollow = nil
end

do
    local actor = managed("expedition-cruise-cap", { expedition = true, speedKmh = 90,
        cornerSpeedScale = 2 })
    check(T.tunedFollow.actor == actor and T.tunedFollow.speed == 40 and T.tunedFollow.scale == 2,
        "an expedition road drive forwards at most 40 with the unchanged corner scale")
    Driving.release(actor)

    actor = managed("ordinary-cruise-cap", { speedKmh = 90, cornerSpeedScale = 2 })
    check(T.tunedFollow.actor == actor and T.tunedFollow.speed == 30,
        "an ordinary managed drive still forwards at most 30")
    Driving.release(actor)

    actor = managed("ordinary-cruise-default", { cornerSpeedScale = 2 })
    check(T.tunedFollow.actor == actor and T.tunedFollow.speed == 10,
        "an omitted managed speed still defaults to 10")
    Driving.release(actor)

    actor = T.actor("booked-passenger-cruise-cap")
    local car, originalStart = actor.vehicle, SCBridge.driveStartWithPassenger
    local passenger = { getVehicle = function() return car end }
    function car:getMaxPassengers() return 2 end
    function car:getCharacter(seat) return seat == 0 and actor or passenger end
    SCBridge.driveStartWithPassenger = SCBridge.driveStart
    check(Driving.drive(actor, goal, { passenger = passenger, speedKmh = 90, cornerSpeedScale = 2 })
            and T.tunedFollow.actor == actor and T.tunedFollow.speed == 50,
        "a booked passenger drive still forwards the native 50 km/h ceiling")
    Driving.release(actor)
    SCBridge.driveStartWithPassenger, T.tunedFollow = originalStart, nil
end

do
    local plan = SCBridge.planRoadRouteAvoidingAll
    SCBridge.planRoadRouteAvoidingAll = function(_, _, _, tx, ty, _, out)
        out.status, out.fingerprint = "READY", "long-driveway"
        out.geometry = "150,100,12,0,Road;" .. tostring(tx) .. ","
            .. tostring(ty) .. ",8,0,Road"
        return true
    end
    local actor = managed("expedition-long-driveway", {
        roadAccessEntry = { x = 150, y = 100, z = 0 } })
    check(T.lastFollowRoute
            and T.lastFollowRoute:find("^100%.00,100%.00,5%.0;150%.00,100%.00,5%.0;") ~= nil,
        "a driveway adjoining a wide street keeps both connector endpoints centred")
    Driving.release(actor)
    local changed = managed("expedition-driveway-changed", {
        roadAccessEntry = { x = 160, y = 100, z = 0 } })
    check(Driving.jobStatus(changed).result == "failed"
            and Driving.jobStatus(changed).reason == "road_access_changed",
        "a different road attachment cannot reuse a previously checked driveway")
    Driving.release(changed)
    SCBridge.planRoadRouteAvoidingAll = plan
end

do
    -- Reproduce the bank return's two-tile lateral road attachment. The native
    -- follower must see the westbound road first, while real driveways stay narrow.
    local savedPlan, savedCar = SCBridge.planRoadRouteAvoidingAll, SC.ExpeditionCar
    local shape = "road"
    SC.ExpeditionCar = { footprint = function(car)
        if shape == "unknown" then return nil end
        local half = shape == "over_edge" and 2 or 0.9
        return { x1=car.x-2.4,y1=car.y-half, x2=car.x+2.4,y2=car.y-half,
            x3=car.x+2.4,y3=car.y+half, x4=car.x-2.4,y4=car.y+half }
    end }
    SCBridge.planRoadRouteAvoidingAll = function(_, _, _, _, _, _, out)
        out.status, out.fingerprint = "READY", "bank-return"
        out.geometry = "12072.53125,6773,8,0,Road;12032.8671875,6773,8,0,Road"
        return true
    end
    local target = { x=12032.8671875,y=6773,z=0 }
    local function start(id, y)
        local actor = T.actor(id)
        actor.x, actor.y = 12072.53125, y
        actor.vehicle.x, actor.vehicle.y = actor.x, actor.y
        check(Driving.drive(actor,target,{roadAccessEntry={x=actor.x,y=6773,z=0},
            roadAccessExit={entry=target,bay={x=target.x,y=6754.3984375,z=0}}}),
            "the return geometry fixture acquires ordinary native driving ownership")
        return actor, T.lastFollowRoute
    end
    local actor, text = start("return-on-mapped-road",6775.1328125)
    check(text:find("^12072%.53,6773%.00,8%.0;") ~= nil,
        "the live roadside pose keeps its westbound road heading and width8")
    check(text:find(";12032%.87,6773%.00,5%.0;12032%.87,6765%.00,5%.0$") ~= nil,
        "the same return still enters its real driveway with width5")
    Driving.release(actor)
    actor, text = start("return-off-road-access",6754.3984375)
    check(text:find("^12072%.53,6754%.40,5%.0;12072%.53,6773%.00,5%.0;") ~= nil,
        "a genuine off-road approach retains both narrow checked connector endpoints")
    check(text:find(";12036%.87,6773%.00,8%.0;12032%.87,6773%.00,5%.0;") ~= nil,
        "two narrow access ends cannot erase the incoming main-road width")
    Driving.release(actor)
    for _, kind in ipairs({"unknown","over_edge"}) do
        shape=kind
        actor,text=start("return-road-negative-"..kind,6775.1328125)
        check(text:find("^12072%.53,6775%.13,5%.0;12072%.53,6773%.00,5%.0;") ~= nil,
            "unknown geometry or a body crossing the road edge cannot gain road admission: "..kind)
        Driving.release(actor)
    end
    -- The extra road-width anchor must share the existing native route limit.
    for _, count in ipairs({510,511}) do
        SCBridge.planRoadRouteAvoidingAll=function(_,_,_,_,_,_,out)
            out.status,out.fingerprint="READY","bounded-exit"
            local rows={}
            for i=1,count do rows[i]=string.format("%.3f,100,%d,0,Road",
                i==count and 200 or 100+(i-1)*98/(count-2),i==count and 8 or 5) end
            out.geometry=table.concat(rows,";")
            return true
        end
        actor=managed("return-road-point-limit-"..count,{roadAccessExit={
            entry=goal,bay={x=200,y=80,z=0}}})
        text=T.lastFollowRoute
        local _,separators=text:gsub(";","")
        check(separators+1==(count==510 and 512 or 511),
            "width-preserving exit admission respects the native512-point limit: "
                ..count.." -> "..(separators+1).." tail="..text:sub(-100))
        check(count==510 and text:find(";200%.00,92%.00,5%.0$") ~= nil
            or count==511 and text:find(";200%.00,100%.00,8%.0$") ~= nil,
            "an over-budget driveway extension leaves the original safe road stop")
        Driving.release(actor)
    end
    SCBridge.planRoadRouteAvoidingAll,SC.ExpeditionCar=savedPlan,savedCar
end

do
    local actor = managed("roadside-tree-buffer")
    T.native[actor].obstacleKind = "tree"
    T.block(actor, 150, 100)
    Driving.tick(60000)
    Driving.tick(65000)
    check(Driving.jobStatus(actor).circles[1].radius == 4,
        "a single roadside tree uses a narrow buffer while retaining native collision checks")
    T.block(actor, 151, 100)
    Driving.tick(66000)
    Driving.tick(71000)
    check(Driving.jobStatus(actor).circles[1].radius == 6,
        "a repeated tree obstruction grows its bounded clearance conservatively")
    Driving.release(actor)
end

do
    local actor = managed("parked-vehicle-along-route")
    T.native[actor].obstacleKind = "vehicle"
    for attempt = 1, 3 do
        T.block(actor, 140, 100)
        Driving.tick(160000 + attempt * 10000)
        Driving.tick(165000 + attempt * 10000)
        local status = Driving.jobStatus(actor)
        check(status.circles[1].radius == 2 + attempt * 2 and status.result ~= "failed",
            "parked-car detours far from the destination do not become whole-road closures")
    end
    T.block(actor, 180, 100)
    Driving.tick(200000)
    Driving.tick(205000)
    check(Driving.jobStatus(actor).reason == "route_blocked",
        "tighter near-home clearance retains the existing three-replan safety limit")
    Driving.release(actor)
end

do
    local actor = managed("preserve-existing-road-hazard", {
        circles = { { x = 176, y = 100, radius = 16 } } })
    T.native[actor].obstacleKind = "vehicle"
    T.block(actor, 180, 100)
    Driving.tick(210000)
    Driving.tick(215000)
    check(Driving.jobStatus(actor).circles[1].radius >= 16,
        "a nearby vehicle cannot shrink an already established road avoidance area")
    Driving.release(actor)
end

do
    -- Home leg: the street route ends at the goal, where a verified straight
    -- driveway runs 20 tiles north to the parking bay. The follower turns
    -- into it, so the slow parking legs start facing the bay.
    local plan = SCBridge.planRoadRouteAvoidingAll
    SCBridge.planRoadRouteAvoidingAll = function(_, _, _, tx, ty, _, out)
        out.status, out.fingerprint = "READY", "home-driveway"
        out.geometry = "100,100,8,0,Road;" .. tostring(tx) .. ","
            .. tostring(ty) .. ",8,0,Road"
        return true
    end
    local function homeRoute(id, bay, entry)
        T.lastFollowRoute = nil
        local actor = managed(id, { roadAccessExit = {
            entry = entry or { x = goal.x, y = goal.y, z = 0 }, bay = bay } })
        local route = T.lastFollowRoute
        Driving.release(actor)
        return route
    end
    local into = homeRoute("expedition-home-driveway", { x = 200, y = 80, z = 0 })
    check(into and into:find(";200%.00,100%.00,5%.0;200%.00,92%.00,5%.0$") ~= nil,
        "the home route turns eight tiles into a long driveway: " .. tostring(into))
    -- The final street is reached by turning at a junction that carries the
    -- wider previous street. Its own width still marks the last stretch.
    SCBridge.planRoadRouteAvoidingAll = function(_, _, _, tx, ty, _, out)
        out.status, out.fingerprint = "READY", "home-driveway-after-turn"
        out.geometry = "160,130,12,0,Wide;160,100,12,1,Wide;" .. tostring(tx) .. ","
            .. tostring(ty) .. ",8,0,Road"
        return true
    end
    local turned = homeRoute("expedition-home-after-wide-junction", { x = 200, y = 80, z = 0 })
    check(turned and turned:find(";160%.00,100%.00,12%.0;196%.00,100%.00,8%.0;200%.00,100%.00,5%.0;200%.00,92%.00,5%.0$") ~= nil,
        "a final street reached from a wider junction keeps its own width before the driveway: "
            .. tostring(turned))
    SCBridge.planRoadRouteAvoidingAll = function(_, _, _, tx, ty, _, out)
        out.status, out.fingerprint = "READY", "home-driveway"
        out.geometry = "100,100,8,0,Road;" .. tostring(tx) .. ","
            .. tostring(ty) .. ",8,0,Road"
        return true
    end
    local offset = homeRoute("expedition-home-offset-entry", { x = 203, y = 80, z = 0 },
        { x = 203, y = 100, z = 0 })
    check(offset and offset:find(";200%.00,100%.00,8%.0;203%.00,100%.00,5%.0;203%.00,92%.00,5%.0$") ~= nil,
        "a road end beside the driveway mouth steers to the mouth first: " .. tostring(offset))
    local short = homeRoute("expedition-home-short-driveway", { x = 200, y = 96, z = 0 })
    check(short and short:find(";200%.00,100%.00,8%.0$") ~= nil,
        "a bay right off the street keeps the plain road route: " .. tostring(short))
    local distant = homeRoute("expedition-home-distant-entry", { x = 210, y = 80, z = 0 },
        { x = 210, y = 100, z = 0 })
    check(distant and distant:find(";200%.00,100%.00,8%.0$") ~= nil,
        "a driveway that does not meet the route's end is never cut across to: "
            .. tostring(distant))
    SCBridge.planRoadRouteAvoidingAll = plan
end

do
    for _, entry in ipairs({ "begin", "drive" }) do
        local actor = T.actor("drive-urgent-" .. entry)
        local savedNativeActions, held, urgentToken = SC.NativeActions, true, nil
        SC.NativeActions = { activityStatus = function(candidate)
            if candidate == actor and held then return "active", "native", "held_action", SC_TEST_CLOCK end
            return "none"
        end }
        check(Supervisor.queueUrgent(actor, {
            owner = "survival", action = "flee", priority = Supervisor.Priority.SURVIVAL,
            dispatch = function(candidate)
                urgentToken = assert(Supervisor.begin(candidate, {
                    owner = "survival", action = "flee", priority = Supervisor.Priority.SURVIVAL,
                }))
                return true, "flee_started"
            end,
        }) and urgentToken == nil, "urgent work queues behind an existing native action")
        held = false
        local motion, parks, plans = T.motionCalls, T.parks, #T.plans
        local accepted, reason = Driving[entry](actor, goal)
        SC.NativeActions = savedNativeActions
        check(not accepted and string.find(tostring(reason), "deferred:", 1, true) == 1
            and Supervisor.containsDeferredStatus(reason) and Supervisor.current(actor) == urgentToken,
            entry .. " preserves the urgent owner's deferred response for a later retry")
        check(Driving.jobStatus(actor) == nil and not Driving.isDriving(actor)
            and T.motionCalls == motion and T.parks == parks and #T.plans == plans
            and (T.native[actor] == nil or not T.native[actor].active)
            and Supervisor.retryStatusAny(actor, "drive_route", "200:100:0") == nil,
            "deferring to urgent work creates no drive job, native control or retry refusal")
        check(Supervisor.cancel(actor, "urgent_finished", nil, true) and Driving.drive(actor, goal),
            "the deferred caller can start its route after urgent work releases ownership")
        Driving.release(actor)
    end
end

do
    local actor = T.actor("drive-preflight-wait")
    check(Driving.begin(actor, goal), "preflight claims the parked seat before planning")
    local exits = T.exits
    check(SC.Decision.update(actor, player, T.runtime()) and T.exits == exits,
        "normal AI cannot eject a waiting preflight driver")
    check(Driving.drive(actor, goal) and Driving.jobStatus(actor).phase == "following",
        "the job adopts its matching unstarted waiting lease")
    Driving.release(actor)
end

do
    local actor = manual("drive-held")
    T.block(actor, 145, 100)
    local exits, combat = T.exits, T.combatCalls
    local handled, reason = SC.Decision.update(actor, player, T.runtime())
    check(handled and reason == "driving" and T.exits == exits and T.combatCalls == combat,
        "a stopped blocked driver retains seat zero before combat and exit policy")
    SC_TEST_CLOCK = SC_TEST_CLOCK + 600000
    check(Supervisor.current(actor).owner == "drive", "a long wait has no arbitrary deadline")
    T.native[actor].mode, T.native[actor].state = "arrived", "arrived"
    Driving.tick()
    check(T.native[actor].active and Driving.isDriving(actor),
        "a manual route arrival keeps its wheel available for the caller's return turn")
    check(Driving.release(actor), "explicit release gives back the wheel and lease")
    check(Supervisor.current(actor) == nil and T.native[actor].active == false,
        "release clears both native and Lua ownership")
end

do
    local savedFaction = SC.FactionBehavior
    local zombie = { x = 101, y = 100, z = 0 }
    local human = { actor = { x = 102, y = 100, z = 0 }, distance = 2, visible = true }
    local healthy = { downed = false, critical = false, bleedingCount = 0 }
    for _, mode in ipairs({ "stopped", "moving", "turning" }) do
        local actor = manual("drive-foot-threat-" .. mode)
        if mode == "moving" then
            check(Driving.followRoute(actor, { { x = 100, y = 100 }, { x = 200, y = 100 } }),
                "the healthy threat fixture follows a moving route")
        elseif mode == "turning" then
            check(Driving.turnAround(actor, true), "the healthy threat fixture turns its car")
        end
        for _, threat in ipairs({
            { name = "immediate zombie contact", snapshot = { immediateCount = 1,
                immediateAttackers = { { actor = zombie } }, threats = { { actor = zombie } }, threatCount = 1 } },
            { name = "engagement pressure", snapshot = { pressure = 4 } },
            { name = "player danger", snapshot = { player = { danger = 2 } } },
            { name = "human threat", snapshot = { humanThreat = human } },
        }) do
            local runtime = T.runtime()
            for key, value in pairs(threat.snapshot) do runtime.snapshot[key] = value end
            SC.FactionBehavior = { humanThreatFor = function() return threat.snapshot.humanThreat end }
            local exits, parks = T.exits, T.parks
            local handled, reason = SC.Decision.update(actor, player, runtime)
            check(handled and reason == "driving" and T.exits == exits and T.parks == parks
                and T.native[actor].active and Supervisor.current(actor).owner == "drive",
                "healthy " .. mode .. " driver retains its wheel and seat during " .. threat.name)
            check(SC.Decision._ownerNeedsImmediatePreemptionForTests(
                "work", runtime.snapshot, healthy, {}, { order = "follow" }) == true,
                threat.name .. " still preempts the existing on-foot work owner")
        end
        Driving.release(actor)
    end
    SC.FactionBehavior = savedFaction
end

do
    local savedNeeds = SC.Needs
    SC.Needs = { assess = function(actor) return { emergency = actor.needsEmergency == true } end }
    for _, emergency in ipairs({ "critical", "downed", "needsEmergency", "retreat" }) do
        local actor = manual("drive-emergency-" .. emergency)
        if emergency == "retreat" then
            actor.data.SC_Order = "retreat"
            SC.Commands.reset(actor)
        else actor[emergency] = true end
        check(SC.Decision.update(actor, player, T.runtime())
            and Driving.jobStatus(actor).reason == "survival_priority"
            and not T.native[actor].active and Supervisor.current(actor) == nil,
            emergency .. " still parks and releases a seated driver")
    end
    SC.Needs = savedNeeds
end

do
    local actor = manual("drive-medical")
    actor.bleeding = true
    local exits = T.exits
    check(SC.Decision.update(actor, player, T.runtime()), "survival preemption reaches normal control")
    check(Driving.jobStatus(actor).reason == "survival_priority"
        and T.native[actor].active == false and Supervisor.current(actor) == nil
        and T.exits == exits + 1, "bleeding parks before the ordinary safe-exit policy")
end

do
    local actor = manual("drive-hostile")
    actor.data.SC_Recruited, T.records[actor.id].recruited = false, false
    SC.Commands.reset(actor)
    local exits, controlled = T.exits, false
    SC.FactionBehavior = {
        intentFor = function() return { mode = "hostile", priority = 120 } end,
        update = function(who, _, _, intent)
            controlled = who == actor and intent.mode == "hostile"
            return controlled, "hostile"
        end,
    }
    local originalDue = SC.GameplayUtil.isDue
    SC.GameplayUtil.isDue = function(_, key) return key == "decision_faction" end
    local handled, reason = SC.Decision.update(actor, player, T.runtime())
    SC.GameplayUtil.isDue = originalDue
    check(handled, "hostile faction policy preempts the lease: " .. tostring(reason))
    check(Driving.jobStatus(actor).reason == "faction_priority" and not T.native[actor].active,
        "faction emergency uses the existing immediate-control policy")
    check(controlled and T.exits == exits,
        "the independent faction chooses its own seat policy after releasing the wheel")
    SC.FactionBehavior = nil
end

do
    local actor = manual("drive-orders")
    check(SC.Commands.issue(actor.id, "set_follow_distance", 5, player),
        "a valid policy change remains available while driving")
    check(Driving.isDriving(actor), "policy controls do not release the wheel")
    check(not SC.Commands.issue(actor.id, "unknown_command", nil, player)
        and Driving.isDriving(actor), "a rejected non-order does not interrupt driving")
    check(SC.Commands.issue(actor.id, "follow", nil, player), "player movement order is accepted")
    check(Driving.jobStatus(actor).reason == "player_order"
        and Supervisor.current(actor) == nil and not T.native[actor].active,
        "player order parks before changing physical control")
end

do
    local savedBaseLife, assignments = SC.BaseLife, 0
    SC.BaseLife = {
        ROLES = { farmer = true },
        active = function() return { core = { x = 100, y = 100, z = 0 } } end,
        assign = function() return true end,
        applyResidentAssignment = function(assignment)
            local actor = T.records[assignment.actorId].actor
            if T.native[actor].active or Supervisor.current(actor) ~= nil then
                return false, "driver_not_parked"
            end
            assignments = assignments + 1
            return true
        end,
    }
    for _, parked in ipairs({ false, true }) do
        local actor = managed(parked and "drive-parked-base-role" or "drive-active-base-role")
        if parked then
            actor.vehicle.x, actor.vehicle.y = goal.x, goal.y
            T.native[actor].state, T.native[actor].mode = "arrived", "arrived"
            Driving.tick()
        end
        local assigned, reason = SC.Commands.issue(actor.id, "set_base_role", { role = "farmer" }, player)
        check(assigned and actor.data.SC_Order == "base_duty" and not T.native[actor].active
            and Supervisor.current(actor) == nil and Driving.jobStatus(actor).reason == "player_order",
            "a base-role order parks and releases the drive before assignment: " .. tostring(reason))
    end
    local actor = managed("drive-base-role-park-rejected")
    T.stopRejected = true
    check(not SC.Commands.issue(actor.id, "set_base_role", { role = "farmer" }, player)
        and assignments == 2 and actor.data.SC_Order == "follow" and T.native[actor].active,
        "a rejected park cannot commit the base-role assignment")
    T.stopRejected = false
    Driving.release(actor)
    SC.BaseLife = savedBaseLife
end

do
    local actor = manual("drive-player")
    actor.vehicle.playerAboard = true
    Driving.tick()
    check(Driving.jobStatus(actor).reason == "player_aboard"
        and Supervisor.current(actor) == nil and not T.native[actor].active,
        "player boarding releases native and Lua ownership")
    local cachedApi = SCBridge
    actor = manual("drive-bridge-loss")
    SCBridge = nil
    Driving.tick()
    check(not T.native[actor].active and Supervisor.current(actor) == nil
        and Driving.jobStatus(actor).reason == "bridge_failure",
        "missing global bridge parks through cached cleanup authority")
    SCBridge = cachedApi
    actor = manual("drive-native-release")
    T.native[actor].active, T.native[actor].reason = false, "no_controller"
    Driving.tick()
    check(Supervisor.current(actor) == nil and Driving.jobStatus(actor).reason == "no_controller",
        "native driver release cannot strand its Lua owner")
    actor = manual("drive-death")
    actor.dead = true
    Driving.tick()
    check(Supervisor.current(actor) == nil and not T.native[actor].active,
        "a driver death releases both ownership layers")
end

do
    local actor = manual("drive-open-health")
    SC.UI = { openHealth = function(patient)
        return patient == actor and T.native[actor].active == false
            and Supervisor.current(actor) == nil
    end }
    check(SC.Commands.issue(actor.id, "open_health", nil, player),
        "player treatment panel opens only after parking and releasing the drive")
    SC.UI = nil
    local first, second = manual("drive-group-one"), manual("drive-group-two")
    first.data.SC_Group, second.data.SC_Group = "alpha", "alpha"
    SC.Commands.reset(first)
    SC.Commands.reset(second)
    check(SC.Commands.issue(first.id, "stay", { scope = "group", group = "alpha" }, player)
        and not T.native[first].active and not T.native[second].active,
        "a committed group movement order preempts every driving group member")
end

do
    local actor = managed("drive-replan", {
        roadAccessEntry = { x = 150, y = 100, z = 0 } })
    check(T.plans[#T.plans].sx == 150 and T.plans[#T.plans].sy == 100
            and T.lastFollowRoute:find("^100%.00,100%.00,5%.0;150%.00,100%.00,") ~= nil,
        "initial driving preserves the verified road attachment and actual driveway segment")
    actor.x, actor.vehicle.x = 130, 130
    local before = #T.plans
    T.block(actor, 147, 106)
    Driving.tick(1000)
    Driving.tick(6000)
    local status = Driving.jobStatus(actor)
    check(status.attempts == 1 and #status.circles == 1
        and status.circles[1].x == 147 and status.circles[1].y == 106
        and T.plans[#T.plans].circles == "147.00,106.00,12.00" and #T.plans == before + 1
        and T.plans[#T.plans].sx == 130 and T.plans[#T.plans].sy == 100,
        "replanning avoids the reported point from the current position after consuming the driveway attachment")
    T.block(actor, 169, 102)
    Driving.tick(7000)
    Driving.tick(12000)
    check(T.plans[#T.plans].circles == "147.00,106.00,12.00;169.00,102.00,12.00",
        "later replanning retains all earlier avoidance circles")
    actor.vehicle.x, actor.vehicle.y = goal.x, goal.y
    T.native[actor].mode, T.native[actor].state = "arrived", "arrived"
    Driving.tick(12250)
    status = Driving.jobStatus(actor)
    check(status.phase == "arrived" and status.result == "arrived" and status.parked
        and not T.native[actor].active and Driving.isDriving(actor),
        "arrival releases pedals and preserves the parked seat lease")
    local exits = T.exits
    check(SC.Decision.update(actor, player, T.runtime()) and T.exits == exits,
        "arrival is not an implicit request to get out")
    actor.vehicle.playerAboard = true
    Driving.tick()
    check(Supervisor.current(actor) == nil, "player boarding also ends a terminal parked lease")
end

do
    T.planEnd = { x = 150, y = 100 }
    local actor = T.actor("drive-road-exit-arrival")
    local route = SC.ExpeditionRoute.planAvoidingAll(actor, goal, {})
    check(route and route.points[#route.points].x == 150 and route.goal.x == 200,
        "the expedition planner keeps its road exit distinct from the requested off-road goal")
    check(Driving.drive(actor, goal), "a route to a different road exit starts under managed control")
    T.planEnd = nil
    actor.vehicle.x, actor.vehicle.y = 150, 100
    T.native[actor].state, T.native[actor].mode, T.native[actor].remaining = "arrived", "arrived", 0
    Driving.tick()
    local status = Driving.jobStatus(actor)
    check(status.phase == "arrived" and status.result == "arrived"
        and status.parked and not T.native[actor].active and Driving.isDriving(actor),
        "the road attachment completes before the separate off-road approach")
    local exits = T.exits
    check(SC.Decision.update(actor, player, T.runtime()) and T.exits == exits,
        "road arrival parks and retains the job's seat lease for the next approach")
    Driving.release(actor)
    actor = managed("drive-near-goal-arrival")
    actor.vehicle.x, actor.vehicle.y = goal.x - 5, goal.y + 2.5
    T.native[actor].state, T.native[actor].mode = "arrived", "arrived"
    Driving.tick()
    check(Driving.jobStatus(actor).phase == "arrived" and not T.native[actor].active,
        "vehicle readback accepts the normal near-end window and right-lane offset")
    Driving.release(actor)
    actor = managed("drive-arrival-position-unavailable")
    actor.vehicle.getX = nil
    T.native[actor].state, T.native[actor].mode = "arrived", "arrived"
    Driving.tick()
    check(Driving.jobStatus(actor).reason == "goal_position_unavailable"
        and not T.native[actor].active and Driving.isDriving(actor),
        "an unreadable car position cannot verify managed arrival")
    Driving.release(actor)
end

do
    local actor = managed("drive-streaming-wait")
    local plans = #T.plans
    T.block(actor, 145, 100)
    T.native[actor].obstacleKind = "unloaded"
    Driving.tick(60000)
    Driving.tick(70000)
    local status = Driving.jobStatus(actor)
    check(status.phase == "streaming_wait" and #status.circles == 0
        and #T.plans == plans,
        "unloaded chunks wait for streaming without spending avoidance circles")
    Driving.tick(90001)
    status = Driving.jobStatus(actor)
    check(status.reason == "streaming_stalled" and #status.circles == 0
        and #T.plans == plans,
        "bounded streaming stall parks for recovery without a fake obstruction")
    Driving.release(actor)
end

do
    T.planEnd = { x = 190, y = 100 }
    local actor = managed("drive-road-attachment")
    actor.vehicle.x, actor.vehicle.y = 190, 100
    T.native[actor].state, T.native[actor].mode = "arrived", "arrived"
    Driving.tick()
    check(Driving.jobStatus(actor).result == "arrived",
        "road leg accepts its routed attachment before the separate driveway approach")
    Driving.release(actor)
    T.planEnd = nil

    actor = managed("drive-safety-brake")
    local plans = #T.plans
    T.native[actor].state, T.native[actor].mode = "safety_blocked", "follow"
    T.native[actor].blockedX, T.native[actor].blockedY = 105, 100
    Driving.tick(100000)
    Driving.tick(105000)
    check(Driving.jobStatus(actor).attempts == 1 and #T.plans == plans + 1,
        "real bumper safety brake enters the bounded route recovery despite FOLLOW")
    Driving.release(actor)

    actor = managed("drive-physical-stall")
    plans = #T.plans
    T.native[actor].engineRunning = true
    T.native[actor].cruiseKmh = 10
    T.native[actor].speedKmh = 0
    Driving.tick(120000)
    Driving.tick(132000)
    Driving.tick(137000)
    check(Driving.jobStatus(actor).attempts == 1 and #T.plans == plans + 1,
        "an engine-running car without physical displacement cannot follow forever")
    Driving.release(actor)

    -- Live 0.27.92 taxi: after its turnaround the cab stopped with the corner
    -- kerb 1.2 tiles ahead, right where the leg began. A circle there covered
    -- the cab and its road, and the replan went 512 tiles round the block.
    actor = managed("drive-start-kerb")
    plans = #T.plans
    local firstCircles = T.plans[#T.plans].circles
    T.native[actor].state, T.native[actor].mode = "safety_blocked", "follow"
    T.native[actor].obstacleKind = "solid"
    T.native[actor].blockedX, T.native[actor].blockedY = 102.5, 98.5
    Driving.tick(140000)
    Driving.tick(146000)
    local start = Driving.jobStatus(actor)
    check(start.attempts == 1 and #start.circles == 0 and #T.plans == plans + 1
        and T.plans[#T.plans].circles == firstCircles
        and T.native[actor].state == "following",
        "a kerb block where the leg began replans the same leg without an avoidance circle")
    T.native[actor].state, T.native[actor].mode = "safety_blocked", "follow"
    Driving.tick(147000)
    Driving.tick(153000)
    start = Driving.jobStatus(actor)
    check(start.attempts == 2 and #start.circles == 1 and #T.plans == plans + 2,
        "a second block at the start of the leg uses the normal avoidance circle")
    Driving.release(actor)

    actor = managed("drive-start-wreck")
    plans = #T.plans
    T.native[actor].state, T.native[actor].mode = "safety_blocked", "follow"
    T.native[actor].obstacleKind = "vehicle"
    T.native[actor].blockedX, T.native[actor].blockedY = 102.5, 100
    Driving.tick(160000)
    Driving.tick(166000)
    start = Driving.jobStatus(actor)
    check(start.attempts == 1 and #start.circles == 1 and #T.plans == plans + 1,
        "a parked car at the start keeps the narrow avoidance circle it had before")
    Driving.release(actor)
end

do
    local actor = managed("drive-limit")
    local planCount = #T.plans
    local obstructionKinds = { "solid", "tree", "vehicle", "wall" }
    for attempt = 1, 4 do
        T.block(actor, 140 + attempt * 10, 100)
        T.native[actor].obstacleKind = obstructionKinds[attempt]
        Driving.tick(attempt * 6000)
        Driving.tick(attempt * 6000 + 5000)
    end
    local status = Driving.jobStatus(actor)
    check(status.phase == "failed" and status.reason == "route_blocked"
        and status.attempts == 3 and #T.plans == planCount + 3 and #status.circles == 3,
        "three replans are a hard bound, then route_blocked is reported")
    check(status.circles[1].fixedTerrain and status.circles[2].fixedTerrain
        and not status.circles[3].fixedTerrain and status.blockedFixedRadius == 12,
        "the failed route reports terrain circles and the terminal wall while excluding a parked vehicle")
    check(not T.native[actor].active and Driving.isDriving(actor),
        "a route-blocked driver parks and stays with the car until release")
    Driving.release(actor)
    actor = managed("drive-repeated-block")
    T.block(actor, 150, 100)
    Driving.tick(30000)
    Driving.tick(35000)
    T.block(actor, 151, 100)
    Driving.tick(36000)
    Driving.tick(41000)
    local widened = Driving.jobStatus(actor)
    check(widened.attempts == 2 and #widened.circles == 1
        and widened.circles[1].radius == 20,
        "a repeated wall block widens the detour instead of repeating it")
    Driving.release(actor)
    local circles = {}
    for index = 1, 8 do circles[index] = { x = 50 + index, y = 90, radius = 12 } end
    actor = managed("drive-circle-cap", { circles = circles })
    T.block(actor, 150, 100)
    Driving.tick(40000)
    Driving.tick(45000)
    status = Driving.jobStatus(actor)
    check(status.reason == "route_blocked" and #status.circles == 8,
        "a blocked job never creates a ninth avoidance circle")
    Driving.release(actor)
    circles[9] = { x = 60, y = 90, radius = 12 }
    local plans = #T.plans
    check(SC.ExpeditionRoute.planAvoidingAll(actor, goal, circles) == nil and #T.plans == plans,
        "the public multi-circle Lua planner rejects nine circles before native dispatch")
    actor = T.actor("drive-nine-circles")
    check(not Driving.drive(actor, goal, { circles = circles })
        and Supervisor.current(actor) == nil, "invalid initial avoidance bounds release the lease")
end

do
    local function blockAt(actor, x, obstacle, current)
        T.block(actor, x, 100)
        T.native[actor].obstacleKind = obstacle
        Driving.tick(current)
        Driving.tick(current + 5000)
    end

    local actor = managed("drive-mixed-sighting", { expedition = true })
    blockAt(actor, 150, "character", 300000)
    blockAt(actor, 153, "wall", 310000)
    blockAt(actor, 200, "tree", 320000)
    blockAt(actor, 230, "solid", 330000)
    local status = Driving.jobStatus(actor)
    check(status.reason == "route_blocked" and #status.circles == 2
        and status.circles[1].x == 150 and status.circles[1].radius == 20
        and status.circles[1].fixedTerrain == true,
        "a confirmed wall on a character detour becomes a widened fixed obstruction")
    local trip = { leg = "outbound" }
    SC.ExpeditionCar.Recovery.rememberFixedObstructions(trip, status)
    local retained = SC.ExpeditionCar.Recovery.fixedCircles(trip)
    check(#retained == 3 and retained[1].x == 150 and retained[1].radius == 20
        and retained[2].x == 200 and retained[3].x == 230,
        "the real failed drive forwards the reclassified wall into road recovery")
    Driving.release(actor)

    actor = managed("drive-repeated-character", { expedition = true })
    blockAt(actor, 150, "character", 350000)
    T.planStatus = "NO_SAFE_ROAD_DETOUR"
    blockAt(actor, 153, "character", 390000)
    status = Driving.jobStatus(actor)
    check(status.reason == "no_route" and status.attempts == 2
        and #status.circles == 1 and status.circles[1].fixedTerrain == nil,
        "another character refreshes the temporary circle even after the first sighting aged out")
    T.planStatus = "READY"
    Driving.release(actor)

    actor = managed("drive-character-then-stall", { expedition = true })
    blockAt(actor, 150, "character", 400000)
    actor.vehicle.x = 153
    local native = T.native[actor]
    native.state, native.mode = "following", "follow"
    native.engineRunning, native.cruiseKmh, native.speedKmh = true, 40, 0
    native.obstacleKind = "wall"
    Driving.tick(410000)
    Driving.tick(422000)
    Driving.tick(427000)
    status = Driving.jobStatus(actor)
    check(status.attempts == 2 and #status.circles == 1
        and status.circles[1].x == 150 and status.circles[1].radius == 20
        and status.circles[1].fixedTerrain == nil,
        "a stall with a wall bumper reading cannot promote a prior character circle")
    Driving.release(actor)
end

do
    local trip = { leg = "outbound" }
    local history = {}
    for index = 1, 8 do
        history[index] = { x = 150 + index * 10, y = 30, radius = 4, fixedTerrain = true }
    end
    local recovery = SC.ExpeditionCar.Recovery
    recovery.rememberFixedObstructions(trip, { circles = history })
    local circles = recovery.fixedCircles(trip)
    check(#circles == 5 and circles[1].x == 190 and circles[5].x == 230
        and #trip.roadObstructions.circles == 8,
        "a recovery drive receives the five newest fixed circles and keeps the full history")

    recovery.rememberFixedObstructions(trip, {
        circles = circles, blockedX = 161, blockedY = 30, blockedFixedRadius = 12,
    })
    circles = recovery.fixedCircles(trip)
    check(#circles == 5 and circles[1].x == 200 and circles[5].x == 160
        and circles[5].radius == 12 and #trip.roadObstructions.circles == 8,
        "a fresh confirmed terminal obstruction renews an older matching circle")
    local actor = managed("drive-recovered-circle-budget", { expedition = true, circles = circles })
    for attempt = 1, 4 do
        T.block(actor, 130 + attempt * 10, 100)
        T.native[actor].obstacleKind = "wall"
        local current = 440000 + attempt * 7000
        Driving.tick(current)
        Driving.tick(current + 5000)
        local status = Driving.jobStatus(actor)
        check(status.attempts == math.min(attempt, 3)
            and #status.circles == 5 + math.min(attempt, 3)
            and (attempt < 4 and status.phase == "following" or status.reason == "route_blocked"),
            "five recovered circles preserve three new plans without a ninth circle")
    end
    Driving.release(actor)
end

do
    local actor = managed("drive-synthetic-stall", { expedition = true })
    actor.vehicle.x = 125
    for attempt = 1, 4 do
        local native = T.native[actor]
        native.state, native.mode = "following", "follow"
        native.engineRunning, native.cruiseKmh, native.speedKmh = true, 40, 0
        native.obstacleKind = "solid"
        local start = 150000 + attempt * 20000
        Driving.tick(start)
        Driving.tick(start + 12000)
        Driving.tick(start + 17000)
    end
    local failure = Driving.jobStatus(actor)
    check(failure.reason == "route_blocked" and failure.blockedX == 125
            and #failure.circles == 1 and not failure.circles[1].fixedTerrain
            and not failure.blockedFixedRadius,
        "a synthetic stall can replan but cannot turn a bumper reading into fixed terrain at the car")
    Driving.release(actor)
end

do
    local originalPlanner = SCBridge.planRoadRouteAvoidingAll
    SCBridge.planRoadRouteAvoidingAll = function(api, sx, sy, tx, ty, circles, out)
        local accepted = originalPlanner(api, sx, sy, tx, ty, circles, out)
        if circles:find("150", 1, true) and circles:find("210", 1, true) then
            out.status, out.reason = "NO_SAFE_ROAD_DETOUR", "horde_avoidance_blocked"
        end
        return accepted
    end
    for _, test in ipairs({
        { name = "older", blockedAt = 85000, attempts = 3, phase = "following", expected = 2 },
        { name = "recent", blockedAt = 62000, attempts = 2, phase = "failed", expected = 3 },
    }) do
        local actor = managed("drive-" .. test.name .. "-character-detour", {
            expedition = true, circles = {{ x = 60, y = 100, radius = 12 }},
        })
        T.block(actor, 150, 100)
        T.native[actor].obstacleKind = "character"
        Driving.tick(50000)
        Driving.tick(55000)
        T.block(actor, 210, 100)
        T.native[actor].obstacleKind = "vehicle"
        Driving.tick(test.blockedAt)
        Driving.tick(test.blockedAt + 5000)
        local status = Driving.jobStatus(actor)
        check(status.phase == test.phase and status.attempts == test.attempts
                and #status.circles == test.expected
                and status.circles[1].x == 60
                and status.circles[#status.circles].x == 210,
            "only the older character circle can be retried within the existing attempt budget")
        Driving.release(actor)
    end
    SCBridge.planRoadRouteAvoidingAll = originalPlanner
end

do
    T.planStatus = "NO_ROUTE"
    T.planReason = "road_too_far"
    local actor = managed("drive-no-route")
    check(Driving.jobStatus(actor).reason == "no_route" and not T.native[actor].active,
        "unavailable alternate route is reported with a parked car")
    local failure = Driving.jobStatus(actor)
    check(failure.routeFailureReason == "road_too_far" and failure.routeSourceX == 100
        and failure.routeSourceY == 100, "route failure retains its specific reason and actual source")
    Driving.release(actor)
    T.planReason = nil
    T.planStatus = "READY"
    actor = managed("drive-late-no-route-parking")
    actor.vehicle.x, actor.vehicle.y = goal.x - 2, goal.y
    T.planStatus = "NO_ROUTE"
    T.block(actor, goal.x, goal.y)
    Driving.tick(80000)
    Driving.tick(85000)
    check(Driving.jobStatus(actor).reason == "no_route"
        and Driving.approach(actor, { x = goal.x + 3, y = goal.y, z = 0 }, 30000, true),
        "a stopped late route failure at the verified road end can attempt checked parking")
    Driving.release(actor)
    T.planStatus = "READY"
    actor = managed("drive-turn-failure")
    T.native[actor].mode = "turn_failed"
    Driving.tick()
    check(Driving.jobStatus(actor).reason == "turn_failed" and not T.native[actor].active,
        "turn failure terminates the bounded job and parks")
    Driving.release(actor)
    actor = managed("drive-missing-block-position")
    T.block(actor, nil, nil)
    local plans = #T.plans
    Driving.tick(50000)
    Driving.tick(55000)
    check(Driving.jobStatus(actor).reason == "invalid_blocked_position" and #T.plans == plans,
        "missing world coordinates fail safely instead of guessing a blocked point")
    Driving.release(actor)
    actor = managed("drive-engine-failure")
    T.native[actor].state = "engine_failed"
    Driving.tick()
    check(Driving.jobStatus(actor).reason == "engine_failed" and not T.native[actor].active,
        "exhausted native engine-start attempts cannot leave the job following forever")
    Driving.release(actor)
end

do
    for _, result in ipairs({ "arrived", "failed" }) do
        local actor = managed("drive-terminal-" .. result)
        if result == "arrived" then actor.vehicle.x, actor.vehicle.y = goal.x, goal.y end
        T.native[actor].state, T.native[actor].mode = result == "arrived" and "arrived" or "turn_failed",
            result == "arrived" and "arrived" or "turn_failed"
        Driving.tick()
        local token, calls = Supervisor.current(actor), T.motionCalls
        local route = { { x = 100, y = 100 }, { x = 200, y = 100 } }
        for _, attempt in ipairs({
            { name = "start", call = function() return Driving.start(actor) end },
            { name = "followRoute", call = function() return Driving.followRoute(actor, route, 10) end },
            { name = "turnAround", call = function() return Driving.turnAround(actor, true) end },
            { name = "cruise", call = function() return Driving.cruise(actor, 10, 0, true) end },
            { name = "hold", call = function() return Driving.hold(actor) end },
        }) do
            local accepted, reason = attempt.call()
            check(accepted == false and reason == "drive_requires_release" and T.motionCalls == calls,
                result .. " managed lease rejects " .. attempt.name .. " before native motion dispatch")
        end
        local status = Driving.jobStatus(actor)
        check(status.phase == result and status.result == result and status.parked
            and Supervisor.current(actor) == token and not T.native[actor].active and Driving.isDriving(actor),
            "rejected motion preserves the terminal result and parked seat lease")
        check(Driving.release(actor) and Driving.drive(actor, goal)
            and T.native[actor].active and Driving.jobStatus(actor).phase == "following",
            "explicit release permits a fresh managed route after " .. result)
        Driving.release(actor)
    end
end

do
    local actor = managed("drive-active-motion-guard")
    local token, calls = Supervisor.current(actor), T.motionCalls
    local route = { { x = 100, y = 100 }, { x = 150, y = 100 } }
    for _, attempt in ipairs({
        { name = "start", call = function() return Driving.start(actor) end },
        { name = "followRoute", call = function() return Driving.followRoute(actor, route, 10) end },
        { name = "turnAround", call = function() return Driving.turnAround(actor, true) end },
        { name = "cruise", call = function() return Driving.cruise(actor, 10, 0, true) end },
        { name = "hold", call = function() return Driving.hold(actor) end },
    }) do
        local accepted, reason = attempt.call()
        check(accepted == false and reason == "drive_job_active" and T.motionCalls == calls,
            "the active managed route rejects public " .. attempt.name .. " before native dispatch")
    end
    Driving.tick()
    check(Driving.jobStatus(actor).phase == "following" and T.native[actor].state == "following"
        and Supervisor.current(actor) == token, "rejected manual motion leaves the managed route following")
    check(Driving.release(actor) and Driving.start(actor),
        "manual driving remains available after explicitly releasing a managed route")
    Driving.release(actor)
    check(Driving.jobStatus(actor) ~= nil and Driving.releaseActor(actor)
        and Driving.jobStatus(actor) == nil, "actor retirement explicitly clears the completed drive outcome")
    actor = managed("drive-retirement-park-rejected")
    T.stopRejected = true
    check(SC.Runtime.releaseActor(actor) == false and Supervisor.current(actor) ~= nil
        and Driving.jobStatus(actor) ~= nil and T.native[actor].active,
        "retirement retains the drive token and cleanup authority when parking fails")
    T.stopRejected = false
    check(SC.Runtime.releaseActor(actor) and Driving.jobStatus(actor) == nil
        and Supervisor.current(actor) == nil and not T.native[actor].active,
        "runtime retirement retries parking and clears the drive outcome after verification")
end

do
    local actor = managed("drive-arrived-ownership-snapshot")
    actor.vehicle.x, actor.vehicle.y = goal.x, goal.y
    T.native[actor].state, T.native[actor].mode = "arrived", "arrived"
    Driving.tick()
    local status = Driving.jobStatus(actor)
    check(status.managed and status.owned and status.parked
        and status.phase == "arrived" and status.result == "arrived",
        "an arrived job exposes its exact current managed lease after native control parks")
    check(Driving.release(actor, "ownership_probe_released"), "the arrived ownership fixture releases normally")
    status = Driving.jobStatus(actor)
    check(status.managed and not status.owned and status.parked
        and status.phase == "released" and status.result == "arrived"
        and status.reason == "ownership_probe_released",
        "a released arrived outcome cannot report the former lease as currently owned")

    actor = managed("drive-stale-arrived-ownership-snapshot")
    actor.vehicle.x, actor.vehicle.y = goal.x, goal.y
    T.native[actor].state, T.native[actor].mode = "arrived", "arrived"
    Driving.tick()
    check(Supervisor.complete(Supervisor.current(actor), "ownership_probe_stale"),
        "the stale ownership fixture retires only its supervisor token")
    status = Driving.jobStatus(actor)
    local motion = T.motionCalls
    local accepted, reason = Driving.approach(actor, { x = goal.x + 3, y = goal.y, z = 0 })
    check(status.managed and status.parked and not status.owned
        and status.phase == "arrived" and status.result == "arrived"
        and not accepted and reason == "parking_requires_arrived_drive"
        and T.motionCalls == motion,
        "a stale arrived token is visible without relaxing or dispatching the parking ownership guard")
    Driving.release(actor)
end

do
    local firstRefusal = "parking bay requires a clear forward approach"
    local target = { x = goal.x + 5, y = goal.y, z = 0 }
    local function arrived(id)
        local actor = managed(id)
        actor.vehicle.x, actor.vehicle.y = goal.x, goal.y
        T.native[actor].state, T.native[actor].mode = "arrived", "arrived"
        Driving.tick()
        return actor
    end
    local actor = arrived("drive-parking-alignment")
    local token, alignments, approaches = Supervisor.current(actor), T.alignments or 0, T.approaches or 0
    T.approachRejects = 1
    check(Driving.approach(actor, target, 30000, false, true)
        and Driving.jobStatus(actor).phase == "parking_aligning"
        and Driving.jobStatus(actor).owned and (T.alignments or 0) == alignments + 1
        and T.lastAlignment.x == target.x and T.lastAlignment.y == target.y
        and Supervisor.current(actor) == token and (T.approaches or 0) == approaches,
        "a real forward-cone refusal starts one bounded alignment under the same managed lease")
    check(Driving.jobStatus(actor).firstParkingRefusal == firstRefusal
        and Driving.jobStatus(actor).alignmentAttempts == 1,
        "alignment keeps the original native refusal and its bounded attempt count")
    actor.vehicle.x, actor.vehicle.y = goal.x + 1, goal.y + 1
    T.native[actor].state, T.native[actor].mode = "turned", "turned"
    T.stopRejected, T.stopDropsActive = true, true
    Driving.tick()
    check(Driving.jobStatus(actor).phase == "stopping" and Supervisor.current(actor) == token
        and Driving.jobStatus(actor).owned and not T.native[actor].active
        and (T.approaches or 0) == approaches,
        "a partial native stop keeps pending alignment cleanup authority without starting the parking leg")
    T.stopRejected, T.stopDropsActive = false, false
    Driving.tick()
    check(Driving.jobStatus(actor).phase == "approaching" and Driving.jobStatus(actor).owned
        and Supervisor.current(actor) == token and (T.approaches or 0) == approaches + 1
        and T.lastApproachRoute == "201.000,101.000,5;205.000,100.000,5"
        and Driving.jobStatus(actor).firstParkingRefusal == firstRefusal,
        "TURNED rebuilds the unchanged guarded forward leg from the actual post-alignment car pose")
    Driving.release(actor)

    actor = arrived("drive-parking-alignment-missing-api")
    local align = SCBridge.driveAlign
    SCBridge.driveAlign = nil T.approachRejects = 1
    local accepted, reason = Driving.approach(actor, target, 30000, false, true)
    SCBridge.driveAlign = align
    check(not accepted and reason == "parking_alignment_unavailable"
        and Driving.jobStatus(actor).owned and Driving.jobStatus(actor).parked
        and Driving.jobStatus(actor).result == "failed" and not T.native[actor].active
        and Driving.jobStatus(actor).firstParkingRefusal == firstRefusal,
        "an older bridge missing alignment safely parks without discarding the lease or first refusal")
    Driving.release(actor)

    actor = arrived("drive-parking-alignment-no-room")
    T.approachRejects, T.alignReject = 1, "parking alignment room is blocked or unloaded"
    check(not Driving.approach(actor, target, 30000, false, true)
        and Driving.jobStatus(actor).result == "failed" and Driving.jobStatus(actor).owned
        and Driving.jobStatus(actor).firstParkingRefusal == firstRefusal and not T.native[actor].active,
        "blocked alignment space cannot dispatch a parking leg or lose the truthful refusal")
    T.alignReject = nil Driving.release(actor)

    actor = arrived("drive-parking-alignment-failed")
    T.approachRejects = 1
    check(Driving.approach(actor, target, 30000, false, true), "a checked alignment begins before a later obstacle")
    T.native[actor].state, T.native[actor].mode = "turn_failed", "turn_failed"
    T.native[actor].turnReason = "parking_alignment_room_changed"
    Driving.tick()
    check(Driving.jobStatus(actor).reason == "parking_alignment_room_changed"
        and Driving.jobStatus(actor).owned and Driving.jobStatus(actor).parked
        and Driving.jobStatus(actor).firstParkingRefusal == firstRefusal,
        "a new obstruction stops alignment under its existing lease for safe unloading")
    Driving.release(actor)

    actor = arrived("drive-parking-alignment-starting-timeout")
    T.approachRejects = 1 Driving.approach(actor, target, 30000, false, true)
    T.native[actor].state, T.native[actor].mode = "starting", nil
    Driving.tick(SC_TEST_CLOCK + 22001)
    check(Driving.jobStatus(actor).reason == "parking_alignment_timeout"
        and Driving.jobStatus(actor).parked and not T.native[actor].active,
        "the Lua alignment deadline also bounds a stalled engine start before native turn polling")
    Driving.release(actor)

    actor = arrived("drive-parking-alignment-second-cone-refusal")
    alignments = T.alignments or 0 T.approachRejects = 2
    Driving.approach(actor, target, 30000, false, true)
    T.native[actor].state, T.native[actor].mode = "turned", "turned"
    Driving.tick()
    check(Driving.jobStatus(actor).result == "failed" and Driving.jobStatus(actor).parked
        and Driving.jobStatus(actor).firstParkingRefusal == firstRefusal
        and (T.alignments or 0) == alignments + 1,
        "a second forward-cone refusal never loops or relaxes the guard after alignment")
    Driving.release(actor)

    actor = arrived("drive-parking-alignment-stale-lease")
    T.approachRejects = 1 Driving.approach(actor, target, 30000, false, true)
    local motion = T.motionCalls
    Supervisor.complete(Supervisor.current(actor), "alignment_owner_retired")
    Driving.tick()
    check(Driving.jobStatus(actor).phase == "released" and not Driving.jobStatus(actor).owned
        and Driving.jobStatus(actor).firstParkingRefusal == firstRefusal and T.motionCalls == motion
        and not T.native[actor].active,
        "a stale alignment lease is released rather than reconstructed from an old arrived result")

    actor = arrived("drive-parking-alignment-world-reset")
    T.approachRejects = 1 Driving.approach(actor, target, 30000, false, true)
    alignments = T.alignments or 0
    check(Driving.reset() and Driving.jobStatus(actor) == nil
        and Supervisor.current(actor) == nil and not T.native[actor].active,
        "world teardown clears ephemeral alignment control, token and arrived outcome together")
    check(Driving.drive(actor, goal) and Driving.jobStatus(actor).owned
        and Driving.jobStatus(actor).phase == "following" and not Driving.jobStatus(actor).parked
        and Driving.jobStatus(actor).firstParkingRefusal == nil and (T.alignments or 0) == alignments,
        "a revalidated reload starts a fresh managed road owner without importing an old alignment lease")
    Driving.release(actor)
    T.approachRejects, T.nativeFailure = nil, nil
end

do
    local actor = managed("drive-precise-parking")
    actor.vehicle.x, actor.vehicle.y = goal.x, goal.y
    T.native[actor].state, T.native[actor].mode = "arrived", "arrived"
    Driving.tick()
    local token, before = Supervisor.current(actor), T.approaches or 0
    check(Driving.approach(actor, { x = 205, y = 100, z = 0 })
        and T.approaches == before + 1
        and Supervisor.current(actor) == token
        and Driving.jobStatus(actor).phase == "approaching",
        "precise approach reuses the arrived managed lease under native control")
    actor.vehicle.x = 204.8
    T.native[actor].state, T.native[actor].mode = "arrived", "arrived"
    Driving.tick()
    check(Driving.jobStatus(actor).result == "arrived"
        and Driving.jobStatus(actor).parked,
        "approach arrival uses a one-tile position readback")
    Driving.release(actor)

    actor = managed("drive-parking-blocked")
    actor.vehicle.x, actor.vehicle.y = goal.x, goal.y
    T.native[actor].state, T.native[actor].mode = "arrived", "arrived"
    Driving.tick()
    check(Driving.approach(actor, { x = 205, y = 100, z = 0 }),
        "second managed approach starts from a parked result")
    local plans = #T.plans
    T.native[actor].state, T.native[actor].mode = "blocked", "blocked"
    T.native[actor].obstacleKind = "solid"
    T.native[actor].blockedX, T.native[actor].blockedY = 203.5, 101.5
    Driving.tick()
    local parked = Driving.jobStatus(actor)
    check(parked.result == "failed"
        and parked.reason == "parking_approach_blocked"
        and #T.plans == plans,
        "blocked parking stops without road avoidance or a replanned detour")
    check(parked.parkingBlockedKind == "solid" and parked.parkingBlockedX == 203.5
        and parked.parkingBlockedY == 101.5,
        "the precise approach keeps its own obstruction after native control stops")
    Driving.release(actor)
end

do
    local actor = managed("drive-near-road-recovery")
    actor.vehicle.x, actor.vehicle.y = goal.x - 2, goal.y
    T.native[actor].state, T.native[actor].mode = "turn_failed", "turn_failed"
    Driving.tick()
    local token = Supervisor.current(actor)
    check(Driving.jobStatus(actor).result == "failed"
        and not Driving.approach(actor, { x = goal.x + 3,
            y = goal.y, z = 0 }),
        "failed road driving does not silently become a parking approach")
    check(Driving.approach(actor, { x = goal.x + 3,
            y = goal.y, z = 0 }, 30000, true)
        and Supervisor.current(actor) == token,
        "an explicitly verified stopped road failure can use the same parking lease")
    Driving.release(actor)
end

do
    local first, second = manual("drive-reset-one"), manual("drive-reset-two")
    T.stopRejected = true
    check(Driving.stop(first, "player_order") == false and Supervisor.current(first) ~= nil
        and Driving.jobStatus(first).phase == "stopping",
        "unverified native release keeps its token and cleanup authority for retry")
    local exits = T.exits
    check(SC.Decision.update(first, player, T.runtime()) and T.exits == exits,
        "an unverified park cannot fall through and walk the native driver out")
    check(SC.Runtime.reset(true) == false and Supervisor.current(first) ~= nil,
        "teardown cannot hide a native driver which rejected parking")
    T.stopRejected = false
    check(SC.Runtime.reset(true) and not T.native[first].active and not T.native[second].active
        and Driving.jobStatus(first) == nil and Driving.jobStatus(second) == nil,
        "runtime teardown releases every driver and leaves no resumable job")
end

do
    local Convoy = SC.Convoy
    local actor = T.actor("convoy-driver")
    local follower = actor.vehicle
    follower.sqlId = 501
    function follower:getSqlId() return self.sqlId end
    local lead = { x = 110, y = 100, z = 0 }
    local localPlayer = { x = 110, y = 100, z = 0, vehicle = lead }
    function localPlayer:getVehicle() return self.vehicle end
    function lead:getDriver() return localPlayer.vehicle and localPlayer or nil end
    local oldPlayer, oldPeek, oldLiving = getPlayer, SC.Commands.peek, SC.Registry.living
    local oldLoaded = SC.Vehicle.loadedBySqlId
    getPlayer = function() return localPlayer end
    SC.Commands.peek = function(candidate)
        if candidate == actor then
            return { recruited = true, order = "follow", followCarSqlId = 501 }
        end
        return nil
    end
    SC.Registry.living = function() return { actor } end
    SC.Vehicle.loadedBySqlId = function(id) return id == 501 and follower or nil end
    Convoy.activate(actor)
    check(Convoy.step(actor, localPlayer, {}) == true and Driving.isDriving(actor),
        "assigned driver takes the native wheel while the player is in another car")
    local started = SC_TEST_CLOCK + 1000
    Convoy.tick(started)
    check(T.convoyFollow and T.convoyFollow.actor == actor
        and T.convoyFollow.leader == lead and T.convoyFollow.speed == 50,
        "rolling route targets the player's car at the convoy speed cap")
    local calls = T.motionCalls
    Convoy.tick(started + 11000)
    check(Driving.isDriving(actor) and T.motionCalls >= calls,
        "a parked player car does not falsely mark the convoy blocked")
    actor.bleeding = true
    local exitsBeforeCare = T.exits
    SC.Decision.update(actor, localPlayer, T.runtime())
    check(not Driving.isDriving(actor) and Convoy.isSurvivalSuspended(actor)
        and T.exits == exitsBeforeCare + 1,
        "bleeding convoy driver parks and reaches the safe-exit policy")
    SC.Decision.update(actor, localPlayer, T.runtime())
    check(not Driving.isDriving(actor) and Convoy.isSurvivalSuspended(actor),
        "the follow-car order cannot restart during the same emergency")
    actor.bleeding = false
    SC.Decision.update(actor, localPlayer, T.runtime())
    check(not Convoy.isSurvivalSuspended(actor) and Driving.isDriving(actor),
        "convoy resumes after the emergency clears")
    -- Player exit starts a bounded approach, rather than dismounting far away.
    lead.x = 150
    localPlayer.vehicle = nil
    local exits = T.exits
    Convoy.tick(started + 11500)
    check(Driving.isDriving(actor) and T.exits == exits,
        "player exit retains the wheel until the follow car parks behind it")
    T.native[actor].convoyParked = true
    Convoy.tick(started + 11750)
    check(not Driving.isDriving(actor) and T.exits == exits + 1,
        "the follower exits after native parking confirms its spacing")
    Convoy.reset()
    getPlayer, SC.Commands.peek, SC.Registry.living = oldPlayer, oldPeek, oldLiving
    SC.Vehicle.loadedBySqlId = oldLoaded
end

do
    local Convoy = SC.Convoy
    local driver = T.actor("overflow-driver")
    local earlier = T.actor("overflow-A")
    local seated = T.actor("overflow-B")
    local car = driver.vehicle
    car.sqlId = 777
    function car:getSqlId() return self.sqlId end
    function car:getMaxPassengers() return 3 end
    function car:isSeatInstalled(seat) return seat == 1 or seat == 2 end
    function car:getCharacter(seat) return seat == 1 and seated or nil end
    seated.vehicle, earlier.vehicle = car, nil
    local lead = { x = 110, y = 100, z = 0 }
    local localPlayer = { x = 110, y = 100, z = 0, vehicle = lead }
    function localPlayer:getVehicle() return self.vehicle end
    function lead:getDriver() return localPlayer end
    local oldPeek, oldLiving, oldLoaded = SC.Commands.peek,
        SC.Registry.living, SC.Vehicle.loadedBySqlId
    local oldAssignment, oldReserved, oldSeated = SC.Vehicle.assignmentFor,
        SC.Vehicle.isSeatReserved, SC.Vehicle.isNativeSeated
    local oldBegin, oldPreflight, oldBoard = SC.Vehicle.beginBoarding,
        SC.Vehicle.preflightBoard, SC.Vehicle.board
    local optOut, boardedSeat = false, nil
    SC.Commands.peek = function(candidate)
        return { recruited = true, order = "follow",
            followCarSqlId = candidate == driver and 777 or nil,
            rideWithPlayer = candidate ~= seated or not optOut }
    end
    SC.Registry.living = function() return { driver, earlier, seated } end
    SC.Vehicle.loadedBySqlId = function(id) return id == 777 and car or nil end
    SC.Vehicle.assignmentFor = function() return nil, "vehicle_capacity_wait" end
    SC.Vehicle.isSeatReserved = function() return false end
    SC.Vehicle.isNativeSeated = function(candidate)
        if candidate == seated then return true, car, 1 end
        return false
    end
    SC.Vehicle.beginBoarding = function() return { supervisorToken = 1 } end
    SC.Vehicle.preflightBoard = function(_, _, seat) return { seat = seat } end
    SC.Vehicle.board = function(_, _, seat)
        boardedSeat = seat
        return true, "boarded"
    end
    check(Convoy.boardOverflow(earlier, localPlayer, {}) == true
        and boardedSeat == 2,
        "a new follower uses the free seat instead of displacing a seated follower")
    check(Convoy.ownsSeat(seated, car, localPlayer),
        "an opted-in overflow passenger owns the seated follow-car place")
    optOut = true
    check(not Convoy.ownsSeat(seated, car, localPlayer),
        "ride opt-out releases an overflow passenger's seat for safe exit")
    seated.data.SC_RideWithPlayer = false
    SC.Commands.reset(seated)
    local oldStationary, moving = SC.Vehicle.isStationary, true
    SC.Vehicle.isStationary = function()
        return not moving, moving and "vehicle is moving" or nil
    end
    local exitsBeforeOptOut = T.exits
    local waiting, waitReason = SC.Decision.update(seated, localPlayer, T.runtime())
    check(waiting and waitReason == "waiting_for_safe_exit"
        and T.exits == exitsBeforeOptOut,
        "an opted-out passenger waits inside a moving follow car")
    moving = false
    local exited, exitReason = SC.Decision.update(seated, localPlayer, T.runtime())
    check(exited and exitReason == "exiting_vehicle"
        and T.exits == exitsBeforeOptOut + 1,
        "an opted-out passenger exits once the follow car stops")
    SC.Vehicle.isStationary = oldStationary
    SC.Commands.peek, SC.Registry.living, SC.Vehicle.loadedBySqlId =
        oldPeek, oldLiving, oldLoaded
    SC.Vehicle.assignmentFor, SC.Vehicle.isSeatReserved,
        SC.Vehicle.isNativeSeated = oldAssignment, oldReserved, oldSeated
    SC.Vehicle.beginBoarding, SC.Vehicle.preflightBoard, SC.Vehicle.board =
        oldBegin, oldPreflight, oldBoard
    Convoy.reset()
end
do
    -- A follow car that cannot work is given up: one note, the wheel
    -- released and the assignment dropped, so the companion is not parked in
    -- that car or barred from the player's seats until a new order.
    local Convoy = SC.Convoy
    local actor = T.actor("convoy-lost")
    local car = actor.vehicle
    car.sqlId = 611
    function car:getSqlId() return self.sqlId end
    local lead = { x = 110, y = 100, z = 0 }
    local halos = 0
    local localPlayer = { x = 110, y = 100, z = 0, vehicle = lead }
    function localPlayer:getVehicle() return self.vehicle end
    function localPlayer:setHaloNote() halos = halos + 1 end
    function lead:getDriver() return localPlayer.vehicle == lead and localPlayer or nil end
    local oldPlayer, oldLiving, oldLoaded = getPlayer, SC.Registry.living,
        SC.Vehicle.loadedBySqlId
    local loaded = true
    getPlayer = function() return localPlayer end
    SC.Registry.living = function() return { actor } end
    SC.Vehicle.loadedBySqlId = function(id) return loaded and id == 611 and car or nil end
    local function assign()
        actor.data.SC_FollowCarSqlId = 611
        SC.Commands.reset(actor)
        Convoy.reset()
        Convoy.activate(actor)
    end
    assign()
    check(SC.Commands.peek(actor).followCarSqlId == 611,
        "the companion's command state names its follow car")
    check(Convoy.step(actor, localPlayer, {}) == true and Driving.isDriving(actor),
        "the assigned driver takes the wheel behind the player's car")
    local follow = SCBridge.driveFollowVehicle
    SCBridge.driveFollowVehicle = function() return false end
    local started = SC_TEST_CLOCK + 20000
    Convoy.tick(started)
    SCBridge.driveFollowVehicle = follow
    for pulse = 1, 8 do Convoy.tick(started + pulse * 250) end
    check(halos == 1, "a failed follow car is reported once, not on every convoy tick")
    check(not Driving.isDriving(actor)
        and SC.Commands.peek(actor).followCarSqlId == nil
        and actor.data.SC_FollowCarSqlId == nil,
        "a failed follow car releases the wheel and the saved assignment")
    check(Convoy.step(actor, localPlayer, {}) == nil,
        "the released companion is no longer held by the convoy")

    -- A blocked follower must eventually release its car even when the lead
    -- stops far ahead; leader motion is not evidence of follower progress.
    assign()
    lead.x, lead.y = 110, 100
    check(Convoy.step(actor, localPlayer, {}) == true,
        "reassigned follower resumes the same car")
    local savedFollow = Driving.followVehicle
    Driving.followVehicle = function() return true end
    local stalledAt = SC_TEST_CLOCK + 1000
    Convoy.tick(stalledAt)
    lead.x = 140
    Convoy.tick(stalledAt + 1000)
    Convoy.tick(stalledAt + 12000)
    check(SC.Commands.peek(actor).followCarSqlId == nil
        and not Driving.isDriving(actor),
        "stationary distant leader no longer masks a stalled follow car: assignment="
            .. tostring(SC.Commands.peek(actor).followCarSqlId)
            .. " driving=" .. tostring(Driving.isDriving(actor))
            .. " car=" .. tostring(car.x) .. " lead=" .. tostring(lead.x))
    Driving.followVehicle = savedFollow

    -- The car is outside the loaded area while the player drives another one.
    assign()
    actor.vehicle, loaded = nil, false
    local handled, reason = Convoy.step(actor, localPlayer, {})
    check(handled == nil and reason == "follow_car_unloaded"
        and SC.Commands.peek(actor).followCarSqlId == 611,
        "an unreachable follow car does not freeze the companion in place")
    local savedClock = SC_TEST_CLOCK
    SC_TEST_CLOCK = SC_TEST_CLOCK + 5000
    Convoy.step(actor, localPlayer, {})
    SC_TEST_CLOCK = savedClock
    check(SC.Commands.peek(actor).followCarSqlId == nil,
        "an out-of-reach follow car is released while the player drives off")

    -- A driver released from a car that really unloaded is a different case:
    -- it must retain its car while the runtime waits at that car's origin.
    assign()
    local record = T.records[actor.id]
    record.runtime = { unloadedCar = { sqlId = 611, seat = 0, x = car.x, y = car.y, z = 0 } }
    handled, reason = Convoy.step(actor, localPlayer, {})
    check(handled == true and reason == "follow_car_unloaded",
        "an unloaded driver does not fall through into ordinary foot following")
    SC_TEST_CLOCK = SC_TEST_CLOCK + 10000
    Convoy.step(actor, localPlayer, {})
    SC_TEST_CLOCK = savedClock
    check(SC.Commands.peek(actor).followCarSqlId == 611,
        "streaming out an occupied follow car does not discard its assignment")
    record.runtime.unloadedCar = nil

    -- The player drives the follow car; the companion should ride with them.
    assign()
    loaded, car.driver, localPlayer.vehicle = true, localPlayer, car
    local before = halos
    handled, reason = Convoy.step(actor, localPlayer, {})
    check(handled == nil and SC.Commands.peek(actor).followCarSqlId == nil
        and halos == before,
        "a player taking the follow car quietly hands it over")
    Convoy.reset()
    getPlayer, SC.Registry.living, SC.Vehicle.loadedBySqlId = oldPlayer, oldLiving, oldLoaded
end
SC_TEST_REPORT = "DRIVING_HARNESS_PASS checks=" .. tostring(checks)
print(SC_TEST_REPORT)
