-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local carPolicy, integration = SC.ExpeditionCar, SC.ExpeditionIntegration
local checks = 0
local function check(ok, description)
    checks = checks + 1
    assert(ok, "camp car check " .. checks .. ": " .. description)
end

local engineRunning, engineStops, foreignOccupant = false, 0, nil
local car = {
    getSqlId = function() return 12 end,
    getMaxPassengers = function() return 4 end,
    getCharacter = function(_, seat) if seat == 0 then return foreignOccupant end end,
    getX = function() return 500.5 end, getY = function() return 512.5 end,
    getZ = function() return 0 end,
    isEngineRunning = function() return engineRunning end,
    isEngineStarted = function() return false end,
    shutOff = function() engineStops = engineStops + 1 engineRunning = false end,
}
local receipt = {
    version = 1, sqlId = 12, tagUUID = "lf-home-12345678-1234-1234-1234-123456789abc",
    x = 500.5, y = 512.5, z = 0, worldVersion = 1, byteLength = 128,
    sha256 = string.rep("a", 64),
}
local loaded, stationary, status = car, true, "pending"
local requests, restored, cancellations = 0, 0, 0
SC.GameplayUtil = { nowMs = function() return SC_TEST_CLOCK end }
SC.Vehicle = {
    loadedBySqlId = function(id) if id == receipt.sqlId then return loaded end end,
    isStationary = function() return stationary, "car_not_stopped" end,
    isNativeSeated = function() return false end,
}
SCSplitScreenProbe = {
    homeVehicleSaveCapability = function() return true end,
    primaryRetainsHomeVehicle = function(vehicle, id)
        return vehicle == car and id == receipt.sqlId
    end,
    requestHomeVehicleSave = function(vehicle)
        check(vehicle == car, "save uses the original native vehicle")
        requests = requests + 1
        return 10 + requests
    end,
    restoreHomeVehicleSave = function(value)
        check(value.sqlId == receipt.sqlId and value.sha256 == receipt.sha256,
            "cold restore uses the exact saved vehicle receipt")
        restored = restored + 1
        return 20 + restored
    end,
    pollHomeVehicleSave = function() return status end,
    homeVehicleSaveReceipt = function() return receipt end,
    cancelHomeVehicleSave = function()
        cancellations = cancellations + 1
        return true
    end,
}

local trip = {
    state = "unloading_home", leg = "home", sqlId = receipt.sqlId, script = "Base.TestCar",
    parkingZoneId = "bay", seats = { ["sc-one"] = 0 }, departureFuel = 10,
    departureHeading = 0, parking = { x1 = 500, y1 = 510, x2 = 510, y2 = 520, z = 0 },
    departure = { x = 500, y = 512, z = 0 }, home = { x = 500, y = 512, z = 0 },
    siteStop = { x = 700, y = 500, z = 0 },
}
local mission = {
    scout = { kind = "scout", phase = "unloading_home", vehicle = trip }, returnCamp = { id = "camp" },
    homeBaseId = "camp", radioSession = "test-trip", restockBaseDuty = false,
    roster = { { id = "sc-one", name = "Scout" } }, members = {},
}

local bridge = SCSplitScreenProbe
SCSplitScreenProbe = nil
check(carPolicy.pulse(mission, SC_TEST_CLOCK) and trip.state == "home_wait" and requests == 0,
    "without native vehicle saving, parking remains eligible for joined handoff")
local ok, why = carPolicy.campSaveReady(mission)
check(not ok and why == "return_car_save_unavailable",
    "a bridge-less fixture never treats the joined fallback as durable proof")
SCSplitScreenProbe = bridge
trip.state, mission.scout.phase = "unloading_home", "unloading_home"
check(carPolicy.pulse(mission, SC_TEST_CLOCK) and trip.state == "unloading_home"
    and trip.blocker == "return_car_save_pending" and requests == 1,
    "primary-owned parking waits for the native vehicle database to commit")
check(carPolicy.pulse(mission, SC_TEST_CLOCK) and trip.blocker == "return_car_save_pending" and requests == 1,
    "polling uses a single pending ticket")
status = "ready"
check(carPolicy.pulse(mission, SC_TEST_CLOCK) and trip.state == "home_wait"
    and trip.campSaveReceipt and trip.campSaveReceipt.sha256 == receipt.sha256,
    "snapshot is committed before the squad can leave either viewer's coverage")

mission.integration = integration.create(mission)
local saved = integration.copy(mission.integration)
check(saved and saved.kind == "scout" and saved.campHandoff and not saved.restock
    and saved.requested == 0 and saved.members[1].dutyDone,
    "restock-off scouting has an independent zero-item camp handoff")
check(saved.carId == receipt.sqlId and saved.carSaveReceipt and saved.carSaveReceipt.sha256 == receipt.sha256,
    "scouting debrief retains the exact car proof for native commit")
local fuel = SC.ExpeditionFuel.create({ mode = "count", quantity = 1 }, { {
    id = "station", label = "Gas station", anchor = { x = 710, y = 710, z = 0 },
    bounds = { x = 700, y = 700, x2 = 720, y2 = 720 },
} }, true)
fuel.tripId = mission.radioSession
mission.scout.fuel, mission.commandSerials = fuel, {}
local fuelDelivery = integration.copy(integration.create(mission))
check(fuelDelivery and fuelDelivery.kind == "fuel" and fuelDelivery.campHandoff
    and fuelDelivery.carSaveReceipt and fuelDelivery.carSaveReceipt.sha256 == receipt.sha256,
    "fuel retains its specialized delivery and exact vehicle proof")
fuelDelivery.carSaveReceipt.sqlId = 999
check(not integration.valid(fuelDelivery), "fuel also rejects a receipt for a different vehicle")
mission.scout.fuel = nil
foreignOccupant = {}
ok, why = carPolicy.campSaveReady(mission)
check(not ok and why == "car_return_still_occupied",
    "a committed ticket cannot finish remotely while the live car has an occupant")
foreignOccupant = nil
stationary = false
ok, why = carPolicy.campSaveReady(mission)
check(not ok and why == "car_not_stopped", "a moved car blocks finalization")
stationary = true
local _, ticket = carPolicy.campSaveReady(mission)
check(ticket == 11 and requests == 1, "finalization attaches the existing exact vehicle ticket")
check(carPolicy.releaseCampSave(mission) and cancellations == 1 and trip.campSaveTicket == nil,
    "post-teardown cleanup releases the native ticket")

trip.state = "abandoned"
trip.abandonedAt = { x = receipt.x, y = receipt.y, z = receipt.z }
local resumed = carPolicy.restoreDescriptor(trip, mission.roster, "sc-one")
check(resumed and resumed.abandonedAt.x == receipt.x and resumed.campSaveReceipt
    and resumed.campSaveReceipt.x == receipt.x,
    "the roadside stop and its proof survive a descriptor round trip")
mission.scout.vehicle, loaded = resumed, nil
resumed.engineStopped = nil
check(carPolicy.campReturnReady(resumed), "the committed roadside receipt proves an unloaded car was stopped")
local success, newTicket = carPolicy.campSaveReady(mission)
check(success and newTicket == 21 and restored == 1 and requests == 1,
    "an unloaded abandoned car resumes through its original database receipt")
carPolicy.releaseCampSave(mission)
resumed.campSaveReceipt = nil
check(not carPolicy.campReturnReady(resumed), "an unloaded car without any stop proof remains unsettled")
ok, why = carPolicy.campSaveReady(mission)
check(not ok and why == "return_car_save_missing",
    "an unloaded legacy car without a receipt cannot claim verified arrival")

saved.carSaveReceipt.sqlId = 99
check(not integration.valid(saved), "a receipt for a different SQL vehicle cannot enter the delivery ledger")

local survivor = { isDead = function() return false end }
mission.roster[1].actor, mission.members[survivor] = survivor, true
loaded, foreignOccupant, engineRunning = car, {}, true
resumed.state = "parked_at_site"
SC.Vehicle.hasPlayerAboard = function() return true end
check(carPolicy.recoverDeadDriver(mission) and resumed.state == "abandoned"
    and requests == 1 and engineStops == 0,
    "survivors on foot can leave an occupied player car alone")
resumed.state = "parked_at_site"
SC.Vehicle.hasPlayerAboard = function() return false end
resumed.seats[mission.roster[1].id] = 1
SC.Vehicle.isNativeSeated = function() return true, car, 1 end
local exited = false
SC.Vehicle.exit = function() exited = true return true end
ok, why = carPolicy.recoverDeadDriver(mission)
check(not ok and why == "car_has_other_occupants" and not exited and engineStops == 0,
    "a seated survivor waits while another occupant controls the car")
SC.Vehicle.isNativeSeated = function() return false end
check(carPolicy.recoverDeadDriver(mission) and resumed.state == "abandoned"
    and requests == 1 and engineStops == 0,
    "a foreign passenger also prevents stopping or saving the car")
resumed.state, foreignOccupant = "parked_at_site", nil
check(carPolicy.recoverDeadDriver(mission) and resumed.state == "abandoned"
    and requests == 2 and engineStops == 1 and resumed.campSaveReceipt,
    "a car still owned by the expedition is stopped before its roadside save")
do
    local failed = assert(carPolicy.copyDescriptor(trip, mission.roster, "sc-one"))
    failed.state, failed.leg, failed.blocker = "boarding_rollback", "outbound", "boarding_deadline"
    failed.campSaveReceipt = nil
    local fallbackMission = {
        returnCamp = mission.returnCamp, homeBaseId = mission.homeBaseId,
        radioSession = "outbound-timeout", roster = mission.roster, members = mission.members,
        leader = { id = "sc-one", actor = survivor },
        scout = { kind = "wood", vehicle = failed, phase = "boarding_rollback" },
    }
    SC.Driving = { isDriving = function() return false end }
    SC.GameplayUtil.position = function() return 500, 511, 0 end
    status = "pending"
    local before = requests
    check(carPolicy.pulse(fallbackMission, SC_TEST_CLOCK) and failed.state == "boarding_rollback"
        and failed.blocker == "return_car_save_pending" and requests == before + 1,
        "outbound rollback stays blocked on the real pending vehicle save")
    local cold = assert(carPolicy.exportDescriptor(failed, mission.roster, "sc-one"))
    check(cold.blocker == "boarding_deadline",
        "a save during the transient barrier retains the original outbound failure")
    status = "ready"
    check(carPolicy.pulse(fallbackMission, SC_TEST_CLOCK + 1) and failed.state == "abandoned"
        and fallbackMission.scout.phase == "outbound" and failed.blocker == "boarding_deadline"
        and requests == before + 1 and failed.campSaveReceipt.sha256 == receipt.sha256,
        "the same ticket commits before walking and the temporary save status is cleared")
end
print("CAMP_EXPEDITION_CAR_PASS checks=" .. checks)
