-- SPDX-License-Identifier: MIT
-- Exercise the real seat planner and both independent ride capabilities.
local SC = LivingFellows
local driver, passenger, stranger = { id = "driver" }, {}, {}
local vehicle = { occupants = { [1] = passenger }, speed = 0 }
local pickup, taxi = SC.PickupService, SC.TaxiService
local checks, calls = 0, {}
local rejected = "someone who is not a companion is in this vehicle"

local function check(okay, what)
    checks = checks + 1
    assert(okay, "BOOKED_RIDE_ROLES_FAIL " .. what)
end

function driver:getVehicle() return self.vehicle end
function driver:getX() return 100 end
function driver:getY() return 100 end
function driver:getZ() return 0 end
function vehicle:getId() return 77 end
function vehicle:getX() return 100 end
function vehicle:getY() return 100 end
function vehicle:getZ() return 0 end
function vehicle:getCurrentSpeedKmHour() return self.speed end
function vehicle:getMaxPassengers() return 3 end
function vehicle:getCharacter(seat) return self.occupants[seat] end
function vehicle:isSeatOccupied(seat) return self.occupants[seat] ~= nil end
function vehicle:isSeatInstalled() return true end
function vehicle:getEnterSeatDistance() return 1 end
function vehicle:getSeat(actor) return actor == self.occupants[0] and 0 or -1 end

SC.Actor = { isCompanion = function(actor) return actor == driver end }
SC.Registry = {
    idOf = function(actor) return actor.id end,
    byId = function(id) return id == driver.id and { recruited = true } end,
}

local function driverProbe(label, result)
    return function(actor)
        check(actor == driver, label .. " actor")
        calls[#calls + 1] = label
        return result
    end
end

local function passengerProbe(label, result)
    return function(actor, car)
        check(actor == passenger and car == vehicle, label .. " passenger and car")
        calls[#calls + 1] = label
        return result
    end
end

local function preflight(label, expectedReason, expectedCalls, permitted)
    calls = {}
    local plan, reason = SC.Vehicle.preflightBoard(driver, vehicle, 0, true, permitted)
    check(table.concat(calls, ",") == expectedCalls,
        label .. " provider order: " .. table.concat(calls, ","))
    if expectedReason then
        check(plan == nil and reason == expectedReason, label .. " refusal: " .. tostring(reason))
    else
        check(plan and plan.seat == 0 and plan.vehicle == vehicle, label .. " booked driver plan")
    end
end

-- Taxi registered first by the group. Pickup must still get the first answer.
pickup.isBookedPassenger = passengerProbe("pickup-passenger", "booked")
pickup.isDriver = driverProbe("pickup-driver", "driving")
taxi.isDriver = driverProbe("taxi-driver", true)
taxi.isBookedPassenger = passengerProbe("taxi-passenger", true)
preflight("no permitted passenger", rejected, "", nil)
preflight("Pickup wins even when Taxi agrees", nil, "pickup-passenger,pickup-driver", passenger)

pickup.isBookedPassenger = passengerProbe("pickup-passenger", false)
preflight("failed pickup booking falls through", nil, "pickup-passenger,taxi-driver,taxi-passenger", passenger)
pickup.isBookedPassenger = passengerProbe("pickup-passenger", true)
pickup.isDriver = driverProbe("pickup-driver", false)
local both = "pickup-passenger,pickup-driver,taxi-driver,taxi-passenger"
preflight("failed pickup driver falls through", nil, both, passenger)

taxi.isDriver = driverProbe("taxi-driver", "driving")
preflight("Taxi driver must return true", rejected, "pickup-passenger,pickup-driver,taxi-driver", passenger)
taxi.isDriver = driverProbe("taxi-driver", true)
taxi.isBookedPassenger = passengerProbe("taxi-passenger", "booked")
preflight("Taxi passenger must return true", rejected, both, passenger)
taxi.isBookedPassenger = nil
preflight("missing Taxi booking method", rejected, "pickup-passenger,pickup-driver,taxi-driver", passenger)
taxi.isDriver = nil
preflight("missing Taxi driver method", rejected, "pickup-passenger,pickup-driver", passenger)

local providers = SC.roleProviders("bookedRides")
SC.PickupService = nil
SC.TaxiService = {
    allowsBookedPassenger = taxi.allowsBookedPassenger,
    isDriver = driverProbe("replacement-driver", true),
    isBookedPassenger = passengerProbe("replacement-passenger", true),
}
check(SC.roleProviders("bookedRides") == providers, "provider list identity remains stable")
preflight("look up the replacement at call time", nil, "replacement-driver,replacement-passenger", passenger)
vehicle.occupants[2] = stranger
preflight("another foreign passenger still blocks boarding", rejected,
    "replacement-driver,replacement-passenger", passenger)
vehicle.occupants[2] = nil

SC.TraderVisits = { mayDrive = function(actor, car)
    check(actor == driver and car == vehicle, "trader reservation uses the exact driver and car")
    return false
end }
SC.provideRole("vehicleReservations", "TraderVisits")
preflight("trader reservation precedes booking", "trader_vehicle_reserved", "", passenger)

driver.vehicle, vehicle.occupants[0] = vehicle, driver
local window = { isHittable = function() return false end }
local door = { findWindow = function() return window end }
function vehicle:getPassengerDoor() return door end
local defenseCalls = 0
SC.TaxiService.canDefend = function(actor, car)
    check(actor == driver and car == vehicle, "Taxi defense uses the exact driver and car")
    defenseCalls = defenseCalls + 1
    return true
end
local ready, why = SC.Vehicle.canPassengerFire(driver, {}, "weapons_free")
check(ready and why == "vehicle_fire_ready" and defenseCalls == 1 and #calls == 0,
    "Taxi defense does not run booking providers")
vehicle.speed = 1
ready, why = SC.Vehicle.canPassengerFire(driver, {}, "weapons_free")
check(not ready and why == "vehicle_too_fast_to_fire" and defenseCalls == 2 and #calls == 0,
    "Taxi keeps its stopped-car defense limit")

SC_TEST_REPORT = "BOOKED_RIDE_ROLES_PASS checks=" .. tostring(checks)
