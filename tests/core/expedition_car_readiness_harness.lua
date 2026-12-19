-- SPDX-License-Identifier: MIT
local SC, fixture = LivingFellows, CAR_TEST
local Car = SC.ExpeditionCar
local failures = {}
local checks = 0

local function expect(label, expectedReady, expectedReason, ready, reason)
    checks = checks + 1
    if ready ~= expectedReady or reason ~= expectedReason then
        failures[#failures + 1] = string.format("%s expected (%s, %s), got (%s, %s)",
            label, tostring(expectedReady), tostring(expectedReason), tostring(ready), tostring(reason))
    end
end

local camp = { sqlId = 44, state = "home_wait" }
local car = fixture.cars[1]
expect("loaded camp car is stopped", true, nil, Car.campReturnReady(camp))
fixture.cars = {}
expect("unloaded camp car is unverified", false, "return_car_stop_unverified", Car.campReturnReady(camp))
camp.engineStopped = true
expect("unloaded camp car has a verified engine stop", true, nil, Car.campReturnReady(camp))

camp.engineStopped = nil
camp.campSaveReceipt = { sqlId = 44 }
SC.HomeTrip = {
    validCarReceipt = function(receipt, vehicleId)
        return receipt == camp.campSaveReceipt and receipt.sqlId == vehicleId
    end,
}
expect("unloaded camp car has a committed receipt", true, nil, Car.campReturnReady(camp))

local field = { field = true, sqlId = 44, state = "abandoned" }
local leader, passenger = fixture.team[1], fixture.team[2]
local mission = {
    roster = fixture.team, leader = leader,
    members = { [leader.actor] = true, [passenger.actor] = true },
    scout = { vehicle = field },
}
fixture.cars = { car }
expect("loaded abandoned field car has no verified stop", false, "home_car_unsettled",
    Car.homeArrivalReady(mission))
field.engineStopped = true
expect("loaded abandoned field car has a verified engine stop", true, nil, Car.homeArrivalReady(mission))
car.engine = true
expect("loaded abandoned field car is still running", false, "engine_shutdown_pending",
    Car.homeArrivalReady(mission))
fixture.cars = {}
expect("unloaded abandoned field car has a verified engine stop", true, nil, Car.homeArrivalReady(mission))

assert(#failures == 0, table.concat(failures, "\n"))
SC_TEST_REPORT = "EXPEDITION_CAR_READINESS_PASS checks=" .. checks
