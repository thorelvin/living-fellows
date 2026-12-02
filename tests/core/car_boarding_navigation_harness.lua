-- SPDX-License-Identifier: MIT
-- Real car boarding and requestAny policy; the ordinary route owner below
-- emulates a yielding detour and the world's eventual physical door arrival.
local SC, checks = LivingFellows, 0
local Car, Navigation, U = SC.ExpeditionCar, SC.Navigation, SC.GameplayUtil
local Vehicle, Supervisor = SC.Vehicle, SC.ActionSupervisor
local function check(value, message)
    checks = checks + 1
    assert(value, "car boarding navigation " .. checks .. ": " .. message)
end
local now, nativeNearest, routeCalls, boardCalls, failures = 1000000, 0, 0, 0, 0
local diagnostics, printed = {}, {}
local oldPrint = print
function print(message) printed[#printed + 1] = tostring(message) end
local source = { x = 11979, y = 6921, z = 0 }
local target = { x = 11990, y = 6900, z = 0 }
for _, square in ipairs({ source, target }) do
    function square:getX() return self.x end
    function square:getY() return self.y end
    function square:getZ() return self.z end
    function square:getRoom() return nil end
end
local driver = { id = "leader", x = 11979.5, y = 6921.465, z = 0, square = source }
function driver:getX() return self.x end
function driver:getY() return self.y end
function driver:getZ() return self.z end
function driver:isDead() return false end
local car = { x = 11990, y = 6900, z = 0, occupied = {} }
function car:getX() return self.x end
function car:getY() return self.y end
function car:getZ() return self.z end
function car:getSqlId() return 46 end
local passenger = { id = "mate", car = car, seat = 1, isDead = function() return false end }
car.occupied[1] = passenger
local trip = { sqlId = 46, state = "boarding_home", leg = "home",
    seats = { leader = 0, mate = 1 }, boardStartedAt = now }
local mission = { leader = { id = "leader", actor = driver },
    roster = { { id = "leader", actor = driver }, { id = "mate", actor = passenger } },
    members = { [driver] = true, [passenger] = true },
    scout = { phase = "boarding_home", vehicle = trip } }
local token = { serial = 91 }
local beginBlocked, routeFailure
SC.Registry.idOf = function(actor) return actor.id end
SC.ExpeditionPrototype = { current = function() return mission end }
SC.Vehicle = {
    loadedBySqlId = function(id) return id == 46 and car or nil end,
    isNativeSeated = function(actor) return actor.car ~= nil, actor.car, actor.seat end,
    beginBoarding = function()
        if beginBlocked then return nil, "action_cooldown" end
        return { supervisorToken = token }
    end,
    preflightBoard = function(actor, vehicle, seat)
        if actor.square ~= target then return nil, "companion is not at the passenger door" end
        return { actorId = actor.id, vehicle = vehicle, seat = seat }
    end,
    boardingSquares = function() return { target }, 0 end,
    boardDriver = function(actor, vehicle, options)
        check(actor.square == target and options.allowVirtualSeat == false,
            "native entry requires the real reached driver door and forbids virtual seats")
        boardCalls = boardCalls + 1
        actor.car, actor.seat, vehicle.occupied[0] = vehicle, 0, actor
        return true, "native_seat"
    end,
    failTransaction = function(_, _, detail)
        failures = failures + 1
        check(detail.reason == routeFailure, "transaction failure keeps the exact route blocker")
    end,
}
SC.Driving = { hasKey = function() return false end }
SC.ActionSupervisor = {
    isCurrent = function(value) return value == token end,
    movementPermission = function() return true end,
}
SC.NativeActions = { pathToNearest = function()
    nativeNearest = nativeNearest + 1
    return false, "native_route_blocked_by_locked_door"
end }
U.nowMs = function() return now end
U.isValidActor = function(value) return value == driver end
U.squareOf = function(value) return value and (value.square or value) end
U.isSquareFree = function() return true end
U.safehouseBlocker = function() return false end
U.arrived = function(actor, square) return actor.square == square end
U.diagnostic = function(_, actor, text)
    diagnostics[#diagnostics + 1] = { actor = actor, text = text }
end
Navigation._maintainTraversalForRequest = function() return nil end
Navigation._readyForNavigation = function() return true end
Navigation.request = function(actor, goal, _, intent)
    routeCalls = routeCalls + 1
    check(actor == driver and goal == target and intent.supervisorToken == token,
        "the same vehicle owner retains each bounded detour planning slice")
    if intent.preferVerifiedPath then check(intent.verifiedSelectedGoal == true,
        "boarding requests immediate physical verification of its assigned seat contact route") end
    if routeFailure then return false, routeFailure end
    return true, "path_searching"
end

local accepted = Navigation.requestAny(driver, { target }, "walk", {
    action = "approach_vehicle", supervisorToken = token, arrivalDistance = 0.15,
})
check(accepted and nativeNearest == 1 and routeCalls == 1,
    "positive control proves an ordinary nearest request enters the opaque native shortcut")
now = now + 5001 -- Expire the positive control's native-failure cooldown.
do
    -- An engine nearest path would end at once on a candidate tile the body
    -- already stands on, so the single-target route finishes the approach.
    local savedArrived, savedSame = U.arrived, U.sameSquare
    U.arrived = function() return false end
    U.sameSquare = function(actor, square) return actor.square == square end
    driver.square = target
    local onTile = Navigation.requestAny(driver, { target }, "walk", {
        action = "approach_vehicle", supervisorToken = token, arrivalDistance = 0.15,
    })
    check(onTile and nativeNearest == 1 and routeCalls == 2,
        "a body already on a candidate tile finishes with the single-target route")
    driver.square = source
    U.arrived, U.sameSquare = savedArrived, savedSame
end
routeCalls = 0
local order = Car.boardingOrderFor(driver)
for _ = 1, 2 do
    local handled, reason = Car.boardMember(driver, order, {})
    check(handled and reason == "path_searching" and nativeNearest == 1
            and failures == 0 and boardCalls == 0 and driver.square == source,
        "returning driver keeps the portal-aware detour instead of restarting a blocked native route")
end
check(routeCalls == 2 and trip.boardingStatus.leader.navigationReason == "path_searching",
    "yielding planning neither fails the seat transaction nor reports a completed boarding")
-- The world advances the body along that route; the boarding controller does
-- not change coordinates or force a seat while planning is incomplete.
driver.square, driver.x, driver.y = target, 11990.5, 6900.5
check(Car.boardMember(driver, order, {}) and boardCalls == 1 and driver.car == car,
    "the assigned native seat commits once after physical door arrival")
check(Car.boardMember(driver, order, {}) and boardCalls == 1,
    "rechecking an already occupied assigned seat never boards twice")

driver.car, driver.seat, car.occupied[0] = nil, nil, nil
driver.square, driver.x, driver.y = source, 11979.5, 6921.465
routeFailure = "path_blocked:door_locked"
local handled, reason = Car.boardMember(driver, order, {})
check(not handled and reason == routeFailure and failures == 1
        and diagnostics[#diagnostics].text:find(routeFailure, 1, true)
        and diagnostics[#diagnostics].text:find("11979.5", 1, true),
    "boarding failure reports its actual navigation reason and physical driver position")
beginBlocked = true
Car.boardMember(driver, order, {})
check(trip.boardingStatus.leader.reason == "action_cooldown"
        and trip.boardingStatus.leader.navigationReason == routeFailure,
    "a later supervisor cooldown cannot erase the last physical route failure")
now = now + 120001
check(Car.pulse(mission, now) and trip.state == "boarding_rollback"
        and trip.blocker == "boarding_deadline" and passenger.car == car,
    "a genuinely unreachable driver retains the bounded safe boarding deadline")
local explained = false
for _, message in ipairs(printed) do
    if message:find("action=boarding_deadline", 1, true)
        and message:find("actor=leader", 1, true)
        and message:find("navigation=" .. routeFailure, 1, true) then explained = true end
end
check(explained, "deadline diagnostics identify the missing driver and last blocked route")

trip.state, trip.boardStartedAt, trip.boardingRally = "boarding_home", now - 9000, nil
local danger, fresh, notices = true, true, 0
SC.Senses.cached = function(actor)
    return { valid = true, reflexTime = fresh and now or now - 3000,
        immediateCount = actor == driver and danger and 1 or 0 }
end
SC.ExpeditionPrototype.reportBoardingHold = function(active, summary)
    check(active == mission and summary.seated == 1 and summary.total == 2
        and summary.name == "leader" and summary.reason == "boarding_zombies_nearby",
        "radio describes the current named blocker and verified headcount")
    notices = notices + 1
    return notices == 2
end
Car.pulse(mission, now)
local approachCalls = routeCalls
local _, holding = Car.boardMember(driver, order, SC.Senses.cached(driver))
check(holding == "boarding_zombies_nearby" and routeCalls == approachCalls,
    "the troop cannot start another foot approach while the car holds")
now = now + 119000
Car.pulse(mission, now)
check(notices == 0 and trip.state == "boarding_home", "danger pauses the ordinary deadline before the notice")
now = now + 1000
Car.pulse(mission, now)
check(notices == 1 and passenger.car == car, "the first notice attempt leaves the seated passenger in place")
now = now + 30000
Car.pulse(mission, now)
now = now + 30000
Car.pulse(mission, now)
check(notices == 2, "a successful receipt stops further reports during the same hold")
danger, fresh = false, false
now = now + 6000
Car.pulse(mission, now)
check(trip.boardingRally.hold ~= nil, "stale observations do not open the approach")
fresh = true
for _ = 1, 5 do now = now + 1000 Car.pulse(mission, now) end
check(trip.boardingRally.hold ~= nil, "four seconds of observed clearance still holds the crew")
now = now + 1000
Car.pulse(mission, now)
check(trip.boardingRally.hold == nil and now - trip.boardStartedAt == 9000,
    "five clear seconds resume the same unfinished boarding budget")
now = now + 111001
Car.pulse(mission, now)
check(trip.state == "boarding_rollback", "a physical blocker still rolls back after the remaining budget")

trip.state, trip.boardStartedAt, trip.boardingRally = "boarding_home", now, nil
passenger.x, passenger.y, passenger.z = source.x + 1.2, source.y + 1.2, 0
function passenger:getX() return self.x end
function passenger:getY() return self.y end
function passenger:getZ() return self.z end
passenger.car, passenger.seat, passenger.square, car.occupied[1] = nil, nil, source, nil
local stage = { x = target.x - 1, y = target.y, z = 0 }
function stage:getVehicleContainer() return nil end
function car:getCell() return { getGridSquare = function(_, x, y, z)
    if x == stage.x and y == stage.y and z == stage.z then return stage end
end } end
local locked = true
function car:getPassengerDoor() return { getDoor = function() return
    { isLocked = function() return locked end }
end } end
local goals = {}
Navigation.requestAny = function(actor, squares)
    goals[actor] = squares[1]
    return true, "path_searching"
end
beginBlocked = false
Car.boardMember(driver, Car.boardingOrderFor(driver), {})
local _, waitingDoor = Car.boardMember(passenger, Car.boardingOrderFor(passenger), {})
check(goals[driver] == target and goals[passenger] == stage and waitingDoor == "waiting_for_driver_unlock",
    "a locked passenger stages outside the claimed driver contact")
driver.square, driver.x, driver.y = target, target.x + 0.5, target.y + 0.5
Car.boardMember(driver, Car.boardingOrderFor(driver), {})
locked = false
Car.boardMember(passenger, Car.boardingOrderFor(passenger), {})
check(goals[passenger] == target, "unlocking and seating the driver releases the real contact for the passenger")
do
    local previousKey = SC.Driving.hasKey
    local previousClock = U.activeNowMs
    local active = now
    U.activeNowMs = function() return active end
    SC.Driving.hasKey = function(actor, vehicle) return actor == driver and vehicle == car end
    local canUnlock, lockedDoor, attempts = false, true, 0
    local doorPresent, readable = true, true
    local door = {
        isLocked = function()
            assert(readable, "fixture temporarily cannot read the native lock")
            return lockedDoor
        end,
        setLocked = function(_, value)
            attempts = attempts + 1
            if canUnlock then lockedDoor = value end
        end,
    }
    function car:getScriptName() return "Base.CarNormal" end
    function car:getCharacter(seat) return self.occupied[seat] end
    function car:getPassengerDoor()
        if doorPresent then return { getDoor = function() return door end } end
    end
    trip.script = car:getScriptName()
    trip.state, trip.boardStartedAt, trip.boardingRally = "boarding_home", active, nil
    driver.car, driver.seat, car.occupied[0] = nil, nil, nil

    Car.pulse(mission, now)
    check(trip.state == "boarding_home" and trip.blocker == "passenger_door_locked"
        and attempts == 1, "a failed passenger lock update retains the active two-person boarding attempt")
    now = now + 2514000
    Car.pulse(mission, now)
    check(trip.state == "boarding_home" and attempts == 1,
        "the door retry window ignores a long period without active play")
    canUnlock = true
    active, now = active + 1000, now + 1000
    Car.pulse(mission, now)
    check(trip.state == "boarding_home" and trip.blocker == nil and not lockedDoor
        and trip.boardStartedAt == active - 1000 and attempts == 2,
        "the exact passenger door unlocks on the bounded retry without restarting either boarding clock")

    lockedDoor, canUnlock = true, false
    trip.boardStartedAt = active
    Car.pulse(mission, now)
    active, now = active + 15001, now + 15001
    Car.pulse(mission, now)
    check(trip.state == "boarding_rollback" and trip.blocker == "passenger_door_locked",
        "a persistent refusal uses the existing short active recovery allowance and keeps its cause")

    local occupiedBy = {}
    local beforeRetry = attempts
    trip.state, trip.boardStartedAt, trip.boardingRally = "boarding_home", active, nil
    Car.pulse(mission, now)
    car.occupied[1] = occupiedBy
    active, now = active + 1000, now + 1000
    Car.pulse(mission, now)
    check(attempts == beforeRetry + 1 and lockedDoor and car.occupied[1] == occupiedBy,
        "a retry proves assigned passenger occupancy before mutating a door again")
    car.occupied[1] = nil

    trip.state, trip.boardStartedAt, trip.boardingRally = "boarding_home", active - 119500, nil
    Car.pulse(mission, now)
    active, now = active + 501, now + 501
    Car.pulse(mission, now)
    check(trip.state == "boarding_rollback" and trip.blocker == "passenger_door_locked",
        "the team deadline takes precedence over a newly started door retry")

    trip.state, trip.boardStartedAt, trip.boardingRally = "boarding_home", active, nil
    readable = false
    Car.pulse(mission, now)
    check(trip.state == "boarding_home" and trip.blocker == "passenger_door_unreadable",
        "an advertised door with unreadable lock state waits for the next checked read")
    doorPresent = false
    active, now = active + 1000, now + 1000
    Car.pulse(mission, now)
    check(trip.state == "boarding_home" and trip.blocker == nil,
        "a vehicle without a passenger door remains eligible for native boarding")
    U.activeNowMs, SC.Driving.hasKey = previousClock, previousKey
end

do
    local priorActor = SC.Actor.isCompanion
    SC.Vehicle, SC.ActionSupervisor = Vehicle, Supervisor
    SC.Actor.isCompanion = function(actor) return actor == driver or actor == passenger end
    SC.Vehicle.loadedBySqlId = function(id) return id == trip.sqlId and car or nil end
    function car:getId() return 46 end
    function car:getScriptName() return "Base.CarNormal" end
    function car:getCharacter(seat) return self.occupied[seat] end
    trip.script = car:getScriptName()
    driver.car, driver.seat, car.occupied[0] = nil, nil, nil
    passenger.car, passenger.seat, car.occupied[1] = nil, nil, nil
    function car:getCurrentSpeedKmHour() return 0 end
    function car:getMaxPassengers() return 4 end
    function car:isSeatInstalled(seat) return seat >= 0 and seat < 4 end
    function car:isSeatOccupied(seat) return self.occupied[seat] ~= nil end
    function driver:getVehicle() return self.car end
    function passenger:getVehicle() return self.car end
    mission.radioSession = "two-person-rally"

    local owned = assert(Vehicle.beginBoarding(driver, car, 0, {
        driverSeat = true, expeditionBoardingId = mission.radioSession,
    }))
    local foreign = assert(Vehicle.beginBoarding(passenger, car, 1, {}))
    trip.state, trip.boardStartedAt, trip.boardingRally = "boarding_home", now, nil
    danger, fresh = true, true
    Car.pulse(mission, now)
    check(trip.boardingRally.hold ~= nil and not Supervisor.isCurrent(owned.supervisorToken)
        and not Vehicle.isSeatReserved(car, 0),
        "the two-person safety hold releases its exact owned approach and its seat")
    check(Supervisor.isCurrent(foreign.supervisorToken) and Vehicle.isSeatReserved(car, 1),
        "the safety hold preserves a foreign boarding owner on the same physical car")

    assert(Vehicle.cancelTransaction(passenger, "fixture_cleanup"))
    local committing = assert(Vehicle.beginBoarding(driver, car, 0, {
        driverSeat = true, expeditionBoardingId = mission.radioSession,
    }))
    assert(Supervisor.transition(committing.supervisorToken, "committing"))
    trip.boardingRally = nil
    now = now + 1000
    Car.pulse(mission, now)
    check(trip.boardingRally.hold ~= nil and Supervisor.isCurrent(committing.supervisorToken)
        and Vehicle.isSeatReserved(car, 0),
        "a competing safety hold preserves an in-flight native board commit and its seat")
    assert(Vehicle.cancelTransaction(driver, "fixture_cleanup"))
    SC.Actor.isCompanion = priorActor
end

print = oldPrint
SC_TEST_REPORT = "CAR_BOARDING_NAVIGATION_PASS checks=" .. checks
