-- SPDX-License-Identifier: MIT
local SC, T = LivingFellows, CAR_TEST
local Car = SC.ExpeditionCar
local checks = 0
local function check(value, label)
    checks = checks + 1
    assert(value, "car expedition " .. tostring(checks) .. ": " .. label)
end
local destination = { x = 160, y = 105, z = 0 }

check(#Car.parkingAreas() == 1, "only valid marked parking is offered")
check(Car.areaById("zone:42") == T.zone, "stable parking ID resolves")
check(Car.areaById("zone:missing") == nil, "deleted zone is rejected")
check(#Car.candidates(T.zone) == 1, "only the car actually in the zone is offered")
check(Car.candidates(T.zone)[1].name == "Masterson Horizon",
    "parking choice uses the game's translated model name")
T.cars[#T.cars + 1] = T.car(45, 300, 300)
check(#Car.candidates(T.zone) == 1, "off-zone car is not offered")
check(#Car.parkedCars() == 1 and Car.parkedCars()[1].sqlId == 44,
    "all-area parking discovery excludes cars outside every bay")

T.player = { modData = {}, getModData = function(self) return self.modData end }
check(Car.setPreference("alpha", T.zone.id, 44)
    and Car.preference("alpha").sqlId == 44,
    "a squad's preferred car is saved with its parking area")
check(Car.preference("bravo") == nil, "squad preferences stay separate")
T.base.id = "base:2"
check(Car.preference("alpha") == nil,
    "a preference from another base is not reused")
check(Car.setPreference("alpha", nil, nil),
    "a second base can keep its own automatic car choice")
T.base.id = "base:1"
check(Car.preference("alpha").sqlId == 44,
    "returning to the original base restores its car choice")
check(Car.setPreference("alpha", nil, nil)
    and Car.preference("alpha").sqlId == nil,
    "choosing any parked car clears the fixed vehicle preference")
T.player = nil

local second = T.car(46, 106, 106)
second.script = "Base.Van"
T.cars[#T.cars + 1] = second
check(#Car.parkedCars() == 2
    and Car.parkedCars()[2].name == "Franklin Valuline",
    "parking discovery includes each car's readable model")
local automatic = Car.preflight(T.team, nil, nil, destination)
check(automatic and automatic.sqlId == 44,
    "no car or area choice selects a usable parked car")
check(Car.preflight(T.team, T.zone.id, nil, destination).sqlId == 44,
    "a parking area without a car choice uses any usable car in that area")
T.cars[1].occupied[0] = { id = "other" }
automatic = Car.preflight(T.team, nil, nil, destination)
check(automatic and automatic.sqlId == 46,
    "automatic choice skips a parked car with an occupied driver seat")
check(select(2, Car.preflight(T.team, nil, 44, destination))
    == "seat_unavailable", "explicit car choice never changes cars")
second.occupied[0] = { id = "another" }
check(select(2, Car.preflight(T.team, nil, nil, destination))
    == "seat_unavailable", "automatic choice reports why all parked cars fail")
T.cars[1].occupied[0] = nil
second.occupied[0] = nil
table.remove(T.cars)

do
    local previous = SC.Driving.isImpaired
    local impaired = T.team[1].actor
    SC.Driving.isImpaired = function(actor) return actor == impaired end
    local plan, reason = Car.preflight(T.team, nil, nil, destination)
    check(not plan and reason == "driver_impaired",
        "automatic car selection cannot substitute a sober passenger for the selected leader")
    check(select(2, Car.ensureDriverKey(T.team, T.cars[1])) == "driver_impaired",
        "the final key handoff rejects an impaired leader before touching inventory")
    impaired = T.team[2].actor
    local soberLead = Car.preflight(T.team, T.zone.id, 44, destination)
    check(soberLead and soberLead.seats.leader == 0 and soberLead.seats.mate == 1,
        "an impaired passenger does not change a sober expedition leader")
    SC.Driving.isImpaired = previous
end

local ready, reason = Car.preflight(T.team, T.zone.id, 44, destination)
check(ready ~= nil and reason == nil, "usable car passes preflight")
check(T.routeCalls[1].origin.x == 102 and T.routeCalls[1].origin.z == 0,
    "route starts from car, not upstairs leader")
check(ready.seats.leader == 0 and ready.seats.mate == 1,
    "driver and passenger get exact physical seats")
check(ready.fuelRequired > 0 and ready.fuelRequired < ready.fuel,
    "measured fuel model includes reserve")
check(Car.fitsParking(T.cars[1], T.zone, ready.seats),
    "actual vehicle corners and exits fit the marked parking area")
T.polyOffset = 12
check(#Car.candidates(T.zone) == 0,
    "selector omits cars whose footprint is outside the parking area")
local unavailable = Car.candidates(T.zone, nil, true)
check(#unavailable == 1 and unavailable[1].sqlId == 44
        and unavailable[1].unavailableReason == "parking_footprint_outside_area",
    "review discovery retains an in-zone car and its exact footprint refusal")
unavailable = Car.parkedCars(T.zone.id, true)
check(#unavailable == 1 and unavailable[1].unavailableReason == "parking_footprint_outside_area",
    "parked-car review discovery preserves unavailable car diagnostics")
check(select(2, Car.preflight(T.team, nil, 44, destination))
    == "parking_footprint_outside_area",
    "explicit car review preserves the footprint refusal when no area is selected")
check(select(2, Car.fitsParking(T.cars[1], T.zone, ready.seats))
    == "parking_footprint_outside_area",
    "centre inside the area cannot conceal an outside vehicle corner")
local largerZone = { id = "zone:larger", kind = "parking", z = 0,
    x1 = 100, y1 = 100, x2 = 118, y2 = 110 }
T.zones[#T.zones + 1] = largerZone
unavailable = Car.parkedCars(nil, true)
check(#unavailable == 1 and unavailable[1].zone == largerZone
        and unavailable[1].unavailableReason == nil
        and Car.preflight(T.team, nil, nil, destination).zone == largerZone,
    "overlapping parking outlines prefer the zone that fully contains the same car")
table.remove(T.zones)
T.polyOffset = nil
T.exitBlocked = 1
check(select(2, Car.fitsParking(T.cars[1], T.zone, ready.seats))
    == "parking_exit_blocked", "parking requires passenger exit clearance")
T.exitBlocked = nil

T.key = false
check(select(2, Car.preflight(T.team, T.zone.id, 44, destination))
    == "driver_needs_key", "missing key refuses dispatch")
T.cars[1].hotwired = true
check(Car.preflight(T.team, T.zone.id, 44, destination) ~= nil
    and Car.ensureDriverKey(T.team, T.cars[1]) == true,
    "hotwired car dispatches and starts without inventing or transferring a key")
T.cars[1].script = "Base.Van"
local hotwiredVan = Car.preflight(T.team, T.zone.id, 44, destination)
check(hotwiredVan ~= nil and hotwiredVan.fuelRequired > ready.fuelRequired,
    "a hotwired non-CarNormal vehicle uses a conservative fuel budget and can depart")
T.cars[1].script = "Base.CarNormal"
T.cars[1].hotwired = false
T.key = nil
local passengerInventory = T.team[2].actor.inventory
local leaderInventory = T.team[1].actor.inventory
local key = { container = passengerInventory,
    getKeyId = function() return 44 end,
    getContainer = function(self) return self.container end }
passengerInventory.items[1] = key
check(Car.preflight(T.team, T.zone.id, 44, destination) ~= nil,
    "passenger-owned exact key qualifies without inventing a copy")
check(Car.ensureDriverKey(T.team, T.cars[1])
    and key.container == leaderInventory
    and #leaderInventory.items == 1 and #passengerInventory.items == 0,
    "verified exact passenger key transfer reaches driver")
leaderInventory.items = {}
key.container = nil
T.key = true
T.fuel = 0
check(select(2, Car.preflight(T.team, T.zone.id, 44, destination))
    == "fuel_insufficient", "empty tank refuses dispatch")
T.fuel = nil
T.installedSeats = 1
check(select(2, Car.preflight(T.team, T.zone.id, 44, destination))
    == "seat_unavailable", "missing installed passenger seat refuses dispatch")
T.installedSeats = nil
T.entryX = 150
local longAccess = Car.preflight(T.team, T.zone.id, 44, destination)
check(longAccess and longAccess.access > 45,
    "a clear driveway beyond fifteen tiles remains eligible for car travel")
T.entryX = 203
check(select(2, Car.preflight(T.team, T.zone.id, 44, destination))
    == "road_access_too_far", "connector beyond the native road limit refuses dispatch")
T.entryX = nil
T.accessBlocked = true
check(select(2, Car.preflight(T.team, T.zone.id, 44, destination))
    == "road_access_blocked", "wall across driveway refuses dispatch")
T.accessBlocked = nil
T.accessTree = true
check(select(2, Car.preflight(T.team, T.zone.id, 44, destination))
    == "road_access_blocked", "trees in the driveway refuse dispatch before native driving")
T.accessTree = nil
T.accessPole = true
check(select(2, Car.preflight(T.team, T.zone.id, 44, destination)) == "road_access_blocked",
    "a StopCar pole blocks departure even without solid or tree flags")
T.accessPole, T.accessShape = nil, "Tree"
check(select(2, Car.preflight(T.team, T.zone.id, 44, destination)) == "road_access_blocked",
    "tree-shaped fixture physics is included in departure checks")
T.accessShape, T.accessPoleX, T.accessPoleY = nil, 98, 103
check(Car.accessBetween(T.cars[1],{x=102,y=102,z=0},{x=90,y=110,z=0}) == false,
    "the strip also inspects the diagonal tile skipped between the old centre and edge rays")
T.accessPoleX, T.accessPoleY = nil, nil
T.mappedAccess, T.parkedAccessBlocker, T.accessBlocker = true, true, {}
local accessCalls = #T.routeCalls
local alternative = Car.preflight(T.team, T.zone.id, 44, destination)
check(alternative and alternative.entry.x == 90 and alternative.entry.y ~= 102
        and alternative.route.points[1].y == alternative.entry.y,
    "a parked car across the nearest connector permits a verified clear alternative on the same road")
check(#T.routeCalls - accessCalls <= 7,
    "road-access recovery performs at most one initial plan and six alternative plans")
T.allAccessVehicleBlocked = true
accessCalls = #T.routeCalls
check(select(2, Car.preflight(T.team, T.zone.id, 44, destination))
        == "road_access_vehicle_blocked" and #T.routeCalls - accessCalls <= 7,
    "cars blocking every connector retain the refusal within the bounded planning limit")
T.allAccessVehicleBlocked, T.noAccessGeometry = nil, true
accessCalls = #T.routeCalls
check(select(2, Car.preflight(T.team, T.zone.id, 44, destination))
        == "road_access_vehicle_blocked" and #T.routeCalls - accessCalls == 1,
    "a blocked connector without mapped road direction never invents an alternative")
T.mappedAccess, T.parkedAccessBlocker, T.accessBlocker, T.noAccessGeometry = nil, nil, nil, nil
T.doorBlocked = 1
local rearSeat = Car.preflight(T.team, T.zone.id, 44, destination)
check(rearSeat and rearSeat.seats.leader == 0 and rearSeat.seats.mate == 2,
    "a blocked front passenger door selects an accessible rear seat")
T.cars[1].occupied[1] = { id = "stranger" }
check(select(2, Car.preflight(T.team, T.zone.id, 44, destination))
    == "car_has_other_occupants",
    "a stranger in an unassigned low-numbered seat still prevents departure")
T.cars[1].occupied[1] = nil
T.doorBlocked = nil
T.missingSeats = { [1] = true }
rearSeat = Car.preflight(T.team, T.zone.id, 44, destination)
check(rearSeat and rearSeat.seats.mate == 2,
    "a missing front passenger seat does not conceal an installed accessible rear seat")
T.missingSeats = nil
T.doorBlocked = 0
check(select(2, Car.preflight(T.team, T.zone.id, 44, destination))
    == "door_inaccessible", "a blocked driver door still refuses dispatch")
T.doorBlocked = nil
T.blockedDoors = { [1] = true, [2] = true, [3] = true }
check(select(2, Car.preflight(T.team, T.zone.id, 44, destination))
    == "door_inaccessible", "blocking every passenger door refuses dispatch")
T.blockedDoors = nil

local descriptor = {
    state = "driving_out", leg = "outbound", sqlId = 44,
    script = "Base.CarNormal", seats = { leader = 0, mate = 1 },
    parkingZoneId = T.zone.id,
    parking = { x1 = 100, y1 = 100, x2 = 110, y2 = 110, z = 0 },
    departure = { x = 102, y = 102, z = 0 },
    homeRoadEntry = { x = 90, y = 102, z = 0 },
    home = { x = 103, y = 102, z = 0 },
    siteStop = { x = 160, y = 105, z = 0 },
    position = { x = 105, y = 102, z = 0 },
    departureFuel = 10,
    departureHeading = 0,
}
local saved = Car.copyDescriptor(descriptor, T.team, "leader")
check(saved and saved.seats.mate == 1, "stable descriptor copies the seat map")
check(saved.homeRoadEntry.x == 90,
    "verified outbound road attachment survives the car descriptor copy")
saved.homeRoadEntry.x = 91
check(descriptor.homeRoadEntry.x == 90,
    "saved road attachment does not alias the live trip")
saved.homeRoadEntry.x = 220
local oldRetry = Car.restoreDescriptor(saved, T.team, "leader")
check(oldRetry and not oldRetry.homeRoadEntry and oldRetry.departure.x == 102,
    "an old roadside attachment beyond driveway reach falls back to the saved camp bay")

do
    local legacy = assert(Car.copyDescriptor(descriptor, T.team, "leader"))
    legacy.homeRoadEntry = { x = 132, y = 102, z = 0 }
    local clean = assert(Car.restoreDescriptor(legacy, T.team, "leader"))
    check(clean.homeRoadEntry.x == 132 and clean.homeRoadEntrySource == nil,
        "a legacy trip with no failure keeps its saved road entry")
    legacy.lastFailure = { reason = "route_blocked", at = { x = 132, y = 102, z = 0 } }
    local old = assert(Car.restoreDescriptor(legacy, T.team, "leader"))
    check(old.homeRoadEntry == nil and old.homeRoadEntrySource == nil
        and old.departure.x == 102 and old.lastFailure.reason == "route_blocked",
        "a failed legacy trip drops an unverified road entry even within driveway reach")
    check(legacy.homeRoadEntry.x == 132, "legacy recovery does not mutate the saved descriptor")

    legacy.homeRoadEntrySource = "bay"
    local current = assert(Car.copyDescriptor(legacy, T.team, "leader"))
    local reloaded = assert(Car.restoreDescriptor(current, T.team, "leader"))
    check(reloaded.homeRoadEntry.x == 132 and reloaded.homeRoadEntrySource == "bay",
        "a new verified bay entry survives both save and restore after a drive failure")
    current.homeRoadEntry.x = 220
    local tooFar = assert(Car.restoreDescriptor(current, T.team, "leader"))
    check(tooFar.homeRoadEntry == nil and tooFar.homeRoadEntrySource == nil,
        "a road entry beyond driveway reach is removed with its marker")
    current.homeRoadEntrySource = true
    check(select(2, Car.copyDescriptor(current, T.team, "leader")) == "vehicle_road_entry_source_invalid",
        "a saved bay marker must use the canonical source value")

    local parking = descriptor.parking
    local field = assert(Car.fieldDescriptor({
        field = true, sqlId = descriptor.sqlId, script = descriptor.script,
        seats = descriptor.seats, roster = T.team, leaderId = "leader",
        departure = descriptor.position, fuel = descriptor.departureFuel, heading = 0,
        homeStop = {
            kind = "parking", baseId = "base", zoneId = descriptor.parkingZoneId,
            parking = parking, boundaries = { parking }, point = descriptor.departure,
            core = descriptor.home, roadEntry = descriptor.homeRoadEntry,
        },
    }, { id = "base", core = descriptor.home }))
    field.lastFailure = legacy.lastFailure
    local fieldReloaded = assert(Car.restoreDescriptor(field, T.team, "leader"))
    check(fieldReloaded.homeRoadEntry.x == field.homeStop.roadEntry.x
        and fieldReloaded.homeRoadEntrySource == nil,
        "a legacy field delivery preserves its independently validated road entry after a failure")
end

saved.seats.mate = 3
check(descriptor.seats.mate == 1, "descriptor does not alias live seat map")
local resumed = Car.restoreDescriptor(descriptor, T.team, "leader")
check(resumed.state == "interrupted_by_load" and resumed.leg == "outbound",
    "moving car becomes checked interruption on load")
descriptor.state, descriptor.resumeState = "held", "driving_out"
local held = Car.restoreDescriptor(descriptor, T.team, "leader")
check(held.state == "held" and held.resumeState == "driving_out",
    "explicit player hold survives load")
descriptor.state, descriptor.resumeState = "driving_out", nil
descriptor.seats.mate = 0
check(Car.restoreDescriptor(descriptor, T.team, "leader") == nil,
    "duplicate driver seat quarantines car descriptor")
descriptor.seats.mate = 1

T.mission = { roster = T.team, leader = T.team[1],
    members = { [T.team[1].actor] = true, [T.team[2].actor] = true },
    scout = { vehicle = Car.restoreDescriptor(descriptor, T.team, "leader"),
        phase = "interrupted_by_load" } }
T.mission.scout.vehicle.position = { x = 102, y = 102, z = 0 }
local preparingTrip = T.mission.scout.vehicle
local priorState, priorPhase = preparingTrip.state, T.mission.scout.phase
preparingTrip.state, T.mission.scout.phase = "walking_to_car", "walking_to_car"
T.mission.scout.wood = { preparation = true, loans = { leader = { itemId = "axe-1" } } }
check(Car.boardingOrderFor(T.team[1].actor) == nil and Car.boardingOrderFor(T.team[2].actor) == nil,
    "wood gear preparation suppresses early driver and passenger boarding orders")
local staleOrder = { car = T.cars[1], seat = 0, sqlId = 44 }
check(not Car.boardMember(T.team[1].actor, staleOrder) and T.team[1].actor.car == nil,
    "a stale boarding order cannot take native ownership during wood preparation")
local beforePreparationDrive = T.driveCalls
check(Car.pulse(T.mission, 999, 999) and preparingTrip.state == "walking_to_car"
    and T.driveCalls == beforePreparationDrive,
    "car pulse holds deadlines, key transfers and travel until wood preparation finishes")
T.mission.scout.wood.preparation = nil
check(Car.boardingOrderFor(T.team[1].actor) ~= nil,
    "verified wood preparation completion immediately releases ordinary boarding")
T.mission.scout.wood.preparation = true
T.mission.scout.wood.pendingReturnReason = "radio_return"
local originalWood, stopReady = SC.ExpeditionWood, false
SC.ExpeditionWood = { stop = function() return stopReady, "wood_work_settling" end }
check(not Car.requestReturn(T.mission, 999) and preparingTrip.state == "walking_to_car"
    and T.mission.scout.wood.pendingCarReturnReason == "radio_return",
    "predeparture recall waits for native wood gear actions to settle")
stopReady = true
check(Car.requestReturn(T.mission, 1000) and preparingTrip.state == "boarding_rollback"
    and not T.mission.scout.wood.preparation and T.mission.scout.wood.endReason == "radio_return"
    and T.mission.scout.wood.pendingCarReturnReason == nil
    and T.mission.scout.wood.pendingReturnReason == nil
    and T.mission.scout.wood.loans.leader.itemId == "axe-1",
    "settled recall clears preparation and retains exact borrowed-tool obligations")
preparingTrip.state, preparingTrip.leg = "held", "outbound"
T.mission.scout.wood.preparation = true
check(not Car.requestReturn(T.mission, 1001, "wood_night")
    and T.mission.scout.wood.pendingCarReturnReason == "wood_night"
    and not T.mission.scout.wood.preparation,
    "held car recall settles preparation but keeps its requested direction queued during recovery")
preparingTrip.state, preparingTrip.leg = "parked_at_site", "outbound"
T.mission.scout.phase = "wood_working"
T.mission.scout.wood.doneReason = "wood_quantity_met"
check(Car.requestReturn(T.mission, 1002, "wood_quantity_met")
    and preparingTrip.state == "returning_to_car" and preparingTrip.leg == "home"
    and T.mission.scout.phase == "returning_to_car"
    and T.mission.scout.wood.pendingCarReturnReason == nil,
    "wood quota completion at the forest changes the native car leg before boarding home")
do
    local savedBase, savedExpedition = SC.BaseLife, SC.Expedition
    local canPack, inventoryReleases = false, 0
    local scout = T.mission.scout
    scout.departurePreparation = { members = {} }
    scout.wood.preparation, scout.wood.complete = true, nil
    scout.returnRequested = nil
    preparingTrip.state, preparingTrip.leg, scout.phase = "walking_to_car", "outbound", "outbound"
    SC.BaseLife = { isInside = function() return true end }
    SC.Expedition = { _cancelDeparturePreparation = function(m, _, retain)
        inventoryReleases = inventoryReleases + 1
        if canPack and not retain then m.scout.departurePreparation = nil end
        return canPack, "inventory_settling"
    end }
    check(not Car.requestReturn(T.mission, 1003, "called_off_nearby")
        and scout.departurePreparation.returnReason == "called_off_nearby" and preparingTrip.leg == "outbound",
        "the parked trip keeps recall pending while an exact inventory owner is busy")
    canPack, stopReady = true, false
    check(not Car.requestReturn(T.mission, 1004, "called_off_nearby")
        and scout.wood.pendingCarReturnReason == "called_off_nearby" and scout.departurePreparation,
        "native wood work gets to settle before the trip releases preparation")
    stopReady = true
    check(Car.requestReturn(T.mission, 1005, "called_off_nearby")
        and inventoryReleases == 3 and not scout.departurePreparation
        and preparingTrip.state == "home_wait" and preparingTrip.leg == "home" and scout.phase == "awaiting_player"
        and scout.wood.loans.leader.itemId == "axe-1", "local recall leaves the car parked and keeps the exact tool loan")
    local loader = SC.Vehicle.loadedBySqlId
    SC.Vehicle.loadedBySqlId = function() error("a crew that never boarded must not need the parked car") end
    check(not Car.pulse(T.mission, 1006, 999) and not Car.requestReturn(T.mission, 1006, "called_off_nearby")
        and T.driveCalls == beforePreparationDrive, "further updates or duplicate orders cannot reopen the car")
    SC.Vehicle.loadedBySqlId = loader
    scout.returnRequested = nil
    SC.BaseLife, SC.Expedition = savedBase, savedExpedition
    preparingTrip.state, preparingTrip.leg, scout.phase = "walking_to_car", "outbound", "walking_to_car"
    check(Car.requestReturn(T.mission, 1007, "called_off_nearby") and preparingTrip.state == "boarding_rollback",
        "after packing releases boarding, recall still settles any in-flight vehicle ownership")
    scout.returnRequested = nil
end
SC.ExpeditionWood = originalWood
T.mission.scout.wood = nil
preparingTrip.state, preparingTrip.leg, T.mission.scout.phase = priorState, "outbound", priorPhase
preparingTrip.blocker = nil
T.mission.scout.fishingPreparation = { reason = "fishing_preparing_rod" }
check(Car.boardingOrderFor(T.team[1].actor) == nil and Car.pulse(T.mission, 1000)
    and preparingTrip.state == priorState,
    "the same native boarding gate also preserves fishing preparation")
T.mission.scout.fishingPreparation = nil
check(Car.boardingOrderFor(T.team[1].actor) == nil,
    "load interruption cannot board before car and roster revalidation")
check(Car.pulse(T.mission, 1000) and
    T.mission.scout.vehicle.state == "boarding_out",
    "healthy restored car and team automatically begin reboarding")
local driver = Car.boardingOrderFor(T.team[1].actor)
check(driver and driver.seat == 0, "original leader is assigned driver door")
check(Car.boardMember(T.team[1].actor, driver), "leader boards exact seat")
local passenger = Car.boardingOrderFor(T.team[2].actor)
check(Car.boardMember(T.team[2].actor, passenger), "passenger boards exact seat")
check(Car.ownsSeat(T.team[2].actor, T.cars[1]),
    "expedition owns passenger seat before drive lease")
check(Car.pulse(T.mission, 2000) and T.driveCalls == 1
    and T.mission.scout.vehicle.state == "driving_out"
    and T.mission.scout.vehicle.homeRoadEntry.x == 103
    and T.mission.scout.vehicle.homeRoadEntrySource == "bay"
    and T.lastDriveOptions.expedition and T.lastDriveOptions.speedKmh == 40
    and T.lastDriveOptions.cornerSpeedScale == 2,
    "after exact boarding, the outbound road drive targets 40 km/h with the same corner scale")
check(Car.requestReturn(T.mission, 2500) and
    T.mission.scout.vehicle.state == "boarding_home"
    and T.mission.scout.vehicle.leg == "home",
    "radio return stops outbound driving before planning home leg")
local homeTrip = T.mission.scout.vehicle
check(Car.pulse(T.mission, 2600) and homeTrip.state == "driving_home"
        and T.lastDriveOptions and T.lastDriveOptions.roadAccessExit
        and T.lastDriveOptions.expedition and T.lastDriveOptions.speedKmh == 40
        and T.lastDriveOptions.cornerSpeedScale == 2
        and T.lastDriveOptions.roadAccessExit.entry == homeTrip.homeRoadEntry
        and T.lastDriveOptions.roadAccessExit.bay == homeTrip.departure,
    "the home drive is told to turn into the planned driveway toward the bay: "
        .. tostring(homeTrip.state) .. " " .. tostring(homeTrip.blocker))

T.team[1].actor.car, T.team[1].actor.seat = nil, nil
T.team[2].actor.car, T.team[2].actor.seat = nil, nil
T.mission.scout.vehicle.state = "interrupted_by_load"
T.fuel = 0
local drives = T.driveCalls
check(Car.pulse(T.mission, 3000) and
    T.mission.scout.vehicle.state == "fallback_unloading"
        and T.driveCalls == drives,
    "fuel removed on load triggers verified walking fallback")
T.fuel = nil
T.team[1].actor.car, T.team[1].actor.seat = T.cars[1], 0
T.team[2].actor.car, T.team[2].actor.seat = T.cars[1], 1
T.cars[1].x = 96
T.mission.scout.vehicle = Car.copyDescriptor(descriptor, T.team, "leader")
T.mission.scout.vehicle.state = "parking_home"
T.mission.scout.vehicle.leg = "home"
T.mission.scout.phase = "parking_home"
T.driveStatus = { result = "arrived" }
local parkingPulse = Car.pulse(T.mission, 4000)
check(parkingPulse and T.approaches == 1
    and T.approachGoal.x == 102
    and T.mission.scout.vehicle.state == "parking_home",
    "arrival outside the bay starts one bounded precise approach: "
        .. tostring(T.mission.scout.vehicle.state) .. " / "
        .. tostring(T.mission.scout.vehicle.blocker) .. " / "
        .. tostring(T.approaches))
T.cars[1].x = 102
T.driveStatus = { result = "arrived" }
T.ready = false
check(Car.pulse(T.mission, 4500)
        and T.mission.scout.vehicle.state == "parking_home"
        and T.approaches == 1,
    "a coasting car inside the bay settles before any new parking drive")
T.ready = true
check(Car.pulse(T.mission, 5000) and
    T.mission.scout.vehicle.state == "unloading_home",
    "verified footprint and heading permit home unloading")
T.mission.scout.vehicle.state = "parking_home"
T.mission.scout.vehicle.approachStartedAt = nil
T.cars[1].x = 96
T.accessBlocked = true
check(Car.pulse(T.mission, 6000) and
    T.mission.scout.vehicle.state == "held" and T.approaches == 1,
    "blocked access never starts a second parking approach")
T.accessBlocked = nil

T.team[1].actor.car, T.team[1].actor.seat = nil, nil
T.team[2].actor.car, T.team[2].actor.seat = nil, nil
T.cars[1].occupied = {}
T.cars[1].x = 102
T.mission.scout.vehicle = Car.restoreDescriptor(descriptor, T.team, "leader")
T.mission.scout.vehicle.position = { x = 102, y = 102, z = 0 }
T.mission.scout.phase = "interrupted_by_load"
local retained = T.cars[1]
T.cars = {}
check(Car.pulse(T.mission, 40000) and
    T.mission.scout.vehicle.state == "interrupted_by_load",
    "unloaded car waits before restart decision")
check(Car.pulse(T.mission, 72000) and
    T.mission.scout.vehicle.state == "held"
        and T.mission.scout.vehicle.blocker == "car_not_loaded",
    "bounded unloaded wait reports a recoverable hold")
T.cars = { retained }
check(Car.pulse(T.mission, 74000) and
    T.mission.scout.vehicle.state == "interrupted_by_load",
    "late car load automatically reopens checked restart")
check(Car.pulse(T.mission, 75000) and
    T.mission.scout.vehicle.state == "boarding_out",
    "late car load rechecks team and begins fresh boarding: "
        .. tostring(T.mission.scout.vehicle.state) .. "/"
        .. tostring(T.mission.scout.vehicle.blocker))
T.mission.scout.vehicle = Car.restoreDescriptor(descriptor, T.team, "leader")
T.mission.scout.vehicle.position = { x = 102, y = 102, z = 0 }
T.accessBlocked = true
check(Car.pulse(T.mission, 76000) and
    T.mission.scout.vehicle.state == "held"
        and T.mission.scout.vehicle.blocker == "road_access_blocked",
    "restart checks vehicle-width road access before boarding")
T.accessBlocked = nil
T.mission.scout.vehicle = Car.restoreDescriptor(descriptor, T.team, "leader")
T.mission.scout.vehicle.position = { x = 102, y = 102, z = 0 }
T.doorBlocked, T.doorReason = 1, "no safe loaded passenger-door square"
check(Car.pulse(T.mission, 77000) and
    T.mission.scout.vehicle.state == "held"
        and T.mission.scout.vehicle.blocker == "restart_door_not_loaded",
    "an unloaded door square waits instead of abandoning the car")
T.doorBlocked, T.doorReason = nil, nil
T.mission.scout.vehicle = Car.restoreDescriptor(descriptor, T.team, "leader")
T.mission.scout.vehicle.position = { x = 102, y = 102, z = 0 }
T.health = 20
check(Car.pulse(T.mission, 78000) and
    T.mission.scout.vehicle.state == "held"
        and T.mission.scout.vehicle.blocker == "restart_team_unfit",
    "an injured teammate prevents automatic reboarding")
T.health = nil
T.mission.scout.vehicle = Car.restoreDescriptor(descriptor, T.team, "leader")
T.mission.scout.vehicle.position = { x = 102, y = 102, z = 0 }
T.cars[1].occupied[2] = { id = "stranger" }
check(Car.pulse(T.mission, 79000) and
    T.mission.scout.vehicle.state == "fallback_unloading"
        and T.mission.scout.vehicle.blocker == "car_has_other_occupants",
    "a stranger in the exact car prevents reboarding")
T.cars[1].occupied[2] = nil
T.mission.scout.vehicle = Car.copyDescriptor(descriptor, T.team, "leader")
T.mission.scout.vehicle.state = "fallback_unloading"
T.mission.scout.vehicle.leg = "outbound"
T.mission.scout.phase = "fallback_unloading"
T.mission.scout.returnRequested = nil
for index, member in ipairs(T.team) do
    member.actor.car, member.actor.seat = T.cars[1], index - 1
    T.cars[1].occupied[index - 1] = member.actor
end
T.exitBlocked = 1
check(Car.pulse(T.mission, 80000) and
    T.mission.scout.vehicle.state == "fallback_unloading"
        and T.mission.scout.vehicle.blocker == "exit_blocked"
        and T.team[2].actor.car == T.cars[1],
    "a blocked passenger exit prevents walking fallback")
T.exitBlocked = nil
check(Car.pulse(T.mission, 81000) and
    T.mission.scout.vehicle.state == "abandoned"
        and T.team[1].actor.car == nil
        and T.team[2].actor.car == nil
        and T.mission.scout.phase == "outbound",
    "walking fallback starts only after the whole team exits")

local function freshTrip(state, leg, phase)
    local trip = Car.copyDescriptor(descriptor, T.team, "leader")
    trip.state, trip.leg = state, leg or "outbound"
    T.mission.scout.vehicle = trip
    T.mission.scout.phase = phase or state
    T.mission.scout.search = { request = { category = "scavenge" } }
    T.mission.scout.search.endReason = nil
    T.mission.scout.returnRequested = nil
    return trip
end

do
    local trip = freshTrip("driving_out")
    local scout = T.mission.scout
    local line = { phase = "outbound" }
    scout.trapLine = line
    local settleNative, waypointCleared = true, false
    local expedition = SC.Expedition
    expedition._stopTrapLineWork = function(mission)
        check(mission == T.mission, "trap cancellation uses its own mission")
        return settleNative, "trap_line_action_settling"
    end
    expedition.clearRouteWaypoint = function() waypointCleared = true end
    T.stopPending = true
    local summoned, why = Car.requestReturn(T.mission, 3000, "radio_return")
    check(not summoned and why == "drive_stop_pending" and line.pendingReturn == "radio_return"
            and trip.leg == "outbound" and line.phase == "outbound",
        "an owned moving car must stop before the recall changes physical direction")
    check(Car.requestReturn(T.mission, 3001, line.pendingReturn) and trip.leg == "home"
            and trip.state == "boarding_home" and line.phase == "returning" and not line.pendingReturn
            and scout.search.endReason == "radio_return", "verified stop completes the queued recall once")
    trip.state, trip.leg, scout.phase, line.phase = "parked_at_site", "outbound", "searching", "working"
    settleNative = false
    check(not Car.requestReturn(T.mission, 3002, "trap_line_field_complete") and trip.state == "parked_at_site"
            and line.pendingReturn == "trap_line_field_complete", "field work owns its native action until confirmed stopped")
    settleNative = true
    check(Car.requestReturn(T.mission, 3003, line.pendingReturn) and trip.state == "returning_to_car"
            and waypointCleared and line.phase == "returning", "finished field work takes the ordinary same-car return")
    scout.trapLine = nil
    expedition._stopTrapLineWork, expedition.clearRouteWaypoint = nil, nil
end

do
    local trip = freshTrip("returning_to_car", "home")
    local scout, leader, passenger, car = T.mission.scout, T.team[1].actor, T.team[2].actor, T.cars[1]
    local lx, ly, lz, px, py, pz = leader.x, leader.y, leader.z, passenger.x, passenger.y, passenger.z
    local approach, begin = SC.Expedition.approachReturnCar, SC.Vehicle.beginBoarding
    local radioSession = T.mission.radioSession
    T.mission.radioSession = "fishing-long-return"
    scout.search.request.category = "fish"
    trip.sitePoint = { x = car.x + 6, y = car.y, z = 0 }
    leader.x, leader.y, leader.z = car.x - 92, car.y, 0
    passenger.x, passenger.y, passenger.z = leader.x, leader.y, 0
    local calls = 0
    SC.Expedition.approachReturnCar = function(actor, stop, state)
        check(actor == leader and stop.x == car.x and stop.y == car.y and state.currentCarPosition,
            "the long walk targets the loaded car's actual position")
        calls = calls + 1
        return true, "moving"
    end
    SC.Vehicle.beginBoarding = function() error("native boarding must wait for the squad") end
    check(Car.pulse(T.mission, 230000) and trip.state == "returning_to_car" and not trip.boardStartedAt,
        "a loaded parked car does not start the boarding deadline from the fishing bank")
    local order = assert(Car.boardingOrderFor(leader))
    check(order.returnApproach and not Car.boardingOrderFor(passenger) and Car.boardMember(leader, order, {}) and calls == 1,
        "the leader owns the long approach while the passenger follows, with no seat reservation")
    local accepted = Car.boardMember(leader, { car = car, sqlId = trip.sqlId, seat = 0,
        expeditionId = T.mission.radioSession }, {})
    check(not accepted, "a stale boarding order cannot acquire the seat during long travel")
    check(Car.pulse(T.mission, 351000) and trip.state == "returning_to_car" and not trip.boardStartedAt,
        "the walk is still active after the full 120-second boarding window would have elapsed")
    local saved = assert(Car.exportDescriptor(trip, T.team, "leader"))
    trip = assert(Car.restoreDescriptor(saved, T.team, "leader"))
    scout.vehicle = trip
    check(trip.state == "returning_to_car" and trip.recovery.remainingMs == 179000,
        "cold load retains the remaining walk allowance")
    leader.x = car.x - 8
    check(Car.pulse(T.mission, 352000) and trip.state == "returning_to_car" and not trip.boardStartedAt,
        "a trailing passenger has time to reach the same car")
    passenger.x, passenger.z = car.x - 8, 1
    check(Car.pulse(T.mission, 353000) and not trip.boardStartedAt,
        "boarding waits for a passenger on another floor")
    passenger.z = 0
    SC.Vehicle.beginBoarding = begin
    check(Car.pulse(T.mission, 354000) and trip.state == "boarding_home" and trip.boardStartedAt == 354000
        and not trip.recovery, "the complete nearby squad gets a fresh boarding deadline")
    local boarding = assert(Car.boardingOrderFor(leader))
    check(boarding.car == car and boarding.expeditionId == T.mission.radioSession and not boarding.returnApproach,
        "the normal boarding order retains the reviewed car and its expedition scope")
    trip = freshTrip("returning_to_car", "home")
    scout.search.request.category = "fish"
    local present = T.mission.members[passenger]
    T.mission.members[passenger] = nil
    check(Car.pulse(T.mission, 360000) and Car.pulse(T.mission, 660001)
        and trip.state == "returning_to_car" and trip.recovery.remainingMs == 0 and not trip.boardStartedAt,
        "an expired fishing approach cannot leave a missing living member behind even when the car is loaded")
    T.mission.members[passenger] = present
    leader.x = car.x - 92
    check(Car.pulse(T.mission, 660002) and trip.state == "fallback_unloading",
        "an exhausted approach uses checked fallback once the full squad is present")
    leader.x, leader.y, leader.z, passenger.x, passenger.y, passenger.z = lx, ly, lz, px, py, pz
    SC.Expedition.approachReturnCar, T.mission.radioSession = approach, radioSession
end

do
    freshTrip("boarding_out")
    local actor, car, locked = T.team[2].actor, T.cars[1], true
    local priorCar, priorSeat, priorOccupant, priorDoor = actor.car, actor.seat, car.occupied[1], car.getPassengerDoor
    actor.car, actor.seat, car.occupied[1] = nil, nil, nil
    car.getPassengerDoor = function() return { getDoor = function()
        return { isLocked = function() return locked end }
    end } end
    local order = { car = car, seat = 1, sqlId = car:getSqlId() }
    for _ = 1, 10 do
        local accepted, reason = Car.boardMember(actor, order, {})
        check(accepted and reason == "waiting_for_driver_unlock" and actor.car == nil,
            "a passenger arriving first waits without entering a locked door or burning boarding retries")
    end
    locked = false
    check(Car.boardMember(actor, order, {}) and actor.car == car and actor.seat == 1,
        "the same passenger boards normally once the driver unlocks its door")
    actor.car, actor.seat, car.occupied[1], car.getPassengerDoor = priorCar, priorSeat, priorOccupant, priorDoor
end

do
    local loaded,prototype=SC.Vehicle.loadedBySqlId,SC.Expedition
    local car,visible=T.cars[1],false
    SC.Vehicle.loadedBySqlId=function()return visible and car or nil end
    SC.Expedition={approachReturnCar=function(actor,target)
        check(actor==T.mission.leader.actor and target.x==96 and target.y==99,
            "parked-car recovery walks the actual view owner toward its saved stop")
        return true,"moving"
    end}
    for _,kind in ipairs({"scout","search","fish","wood"}) do
        local trip=freshTrip("returning_to_car","home")
        trip.sitePoint={x=96.5,y=99.5,z=0}
        T.mission.scout.kind=kind=="scout" and "scout" or "search"
        T.mission.scout.wood=kind=="wood" and {} or nil
        T.mission.scout.search=kind~="scout" and {request={category=kind=="fish" and "fish" or "scavenge"}} or nil
        visible=false
        check(Car.pulse(T.mission,1000) and Car.pulse(T.mission,100000)
            and trip.state=="returning_to_car" and trip.recovery.remainingMs==201000,
            kind.." approaches an unloaded parked car beyond the former short abandonment timer")
        visible=true
        if kind=="fish" then
            local positions = {}
            for index, member in ipairs(T.team) do
                local actor = member.actor
                positions[index] = { actor.x, actor.y, actor.z }
                actor.x, actor.y, actor.z = car.x, car.y, car.z
            end
            check(Car.pulse(T.mission,101000) and trip.state=="boarding_home" and trip.recovery==nil,
                "a nearby fishing crew boards after the car streams back in")
            for index, member in ipairs(T.team) do
                member.actor.x, member.actor.y, member.actor.z = unpack(positions[index])
            end
        else
            check(Car.pulse(T.mission,101000) and trip.state=="boarding_home" and trip.recovery==nil,
                kind.." resolves the reloaded car and resumes checked boarding")
        end
    end
    visible=false
    local trip=freshTrip("returning_to_car","home")
    trip.sitePoint={x=96.5,y=99.5,z=0}
    Car.pulse(T.mission,200000) Car.pulse(T.mission,320000)
    local savedRecovery=assert(Car.copyDescriptor(trip,T.team,"leader"))
    local restoredRecovery=assert(Car.restoreDescriptor(savedRecovery,T.team,"leader"))
    check(savedRecovery.recovery.remainingMs==180000 and restoredRecovery.recovery.remainingMs==180000
        and restoredRecovery.recovery.lastAt==nil and restoredRecovery.recovery.nextAttemptAt==nil,
        "save/load preserves only the unused five-minute recovery allowance, not native timers")
    for _,invalid in ipairs({"180000",-1,300001,math.huge,0/0}) do
        savedRecovery.recovery.remainingMs=invalid
        local okay,copied=pcall(Car.copyDescriptor,savedRecovery,T.team,"leader")
        check(okay and copied==nil,
            "malformed or oversized saved recovery budgets are rejected without throwing")
    end
    savedRecovery.recovery.remainingMs=180000
    T.mission.scout.vehicle,T.mission.scout.phase=restoredRecovery,"returning_to_car"
    Car.pulse(T.mission,900000) Car.pulse(T.mission,1079999)
    check(restoredRecovery.state=="returning_to_car" and restoredRecovery.recovery.remainingMs==1,
        "loading does not grant a new five-minute parked-car search")
    Car.pulse(T.mission,1080000)
    check(restoredRecovery.state=="abandoned" and T.mission.scout.phase=="inbound",
        "a car that never loads uses walking fallback only after its remaining allowance expires")
    SC.Vehicle.loadedBySqlId,SC.Expedition=loaded,prototype
    T.mission.scout.wood=nil
end

local nearRoadFailure = freshTrip("driving_home", "home")
T.cars[1].x, T.cars[1].y = 89, 102
T.driveStatus = { result = "failed", reason = "route_blocked",
    roadGoal = { x = 90, y = 102, z = 0 } }
check(Car.pulse(T.mission, 81000)
        and nearRoadFailure.state == "parking_home"
        and nearRoadFailure.parkingRecovery == true,
    "a stationary failed home drive near the saved road entry tries parking")
local approachesAtRoad = T.approaches
check(Car.pulse(T.mission, 82000)
        and T.approaches == approachesAtRoad + 1
        and nearRoadFailure.parkingRecovery == nil,
    "near-road recovery starts one checked parking segment")
local farRoadFailure = freshTrip("driving_home", "home")
local nearNoRoute = farRoadFailure
T.cars[1].x, T.cars[1].y = 89, 102
T.driveStatus = { result = "failed", reason = "no_route" }
check(Car.pulse(T.mission, 82100) and nearNoRoute.state == "parking_home"
        and nearNoRoute.parkingRecovery == true,
    "a failed road detour beside the home entry still tries checked parking")
local approachesAfterNoRoute = T.approaches
check(Car.pulse(T.mission, 82200) and T.approaches == approachesAfterNoRoute + 1,
    "no-route recovery retains the normal parking approach checks")
farRoadFailure = freshTrip("driving_home", "home")
T.cars[1].x = 50
T.driveStatus = { result = "failed", reason = "route_blocked" }
check(Car.pulse(T.mission, 83000)
        and farRoadFailure.state == "held" and farRoadFailure.recovery.kind=="road",
    "a failed drive far from the road entry receives bounded car recovery before walking fallback")
T.cars[1].x, T.cars[1].y = 102, 102
T.driveStatus = nil

farRoadFailure.fallbackReason = "boarding_deadline"
check(Car.pulse(T.mission, 93000) and farRoadFailure.state == "boarding_home"
    and farRoadFailure.fallbackReason == nil,
    "a fresh road recovery attempt leaves the previous fallback cause behind")

local early = freshTrip("boarding_out")
check(Car.requestReturn(T.mission, 82000, "radio_return")
    and early.leg == "home" and early.state == "boarding_rollback"
    and T.mission.scout.search.endReason == "radio_return",
    "recall before boarding preserves return intent and Search reason")
check(Car.pulse(T.mission, 83000) and early.state == "abandoned"
    and T.mission.scout.phase == "inbound",
    "pre-departure recall returns on foot instead of resuming outbound")

local deadline = freshTrip("walking_to_car")
T.mission.scout.turnHomeAtHour = 10
check(Car.pulse(T.mission, 84000, 11)
    and deadline.leg == "home"
    and T.mission.scout.search.endReason == "return_time_reached",
    "scheduled recall records its actual early Search reason")
T.mission.scout.turnHomeAtHour = nil

local deferred = freshTrip("boarding_out")
for index, member in ipairs(T.team) do
    member.actor.car, member.actor.seat = T.cars[1], index - 1
    T.cars[1].occupied[index - 1] = member.actor
end
T.deferDrive = true
check(Car.pulse(T.mission, 85000) and deferred.state == "boarding_out"
    and deferred.blocker == "deferred:urgent_action_pending",
    "temporary supervisor deferral keeps the team aboard")
T.mission.scout.wood = {version=2}
check(Car.pulse(T.mission, 86000) and deferred.state == "driving_out",
    "deferred car drive retries successfully")
check(T.lastDriveOptions.stopShortTiles == 0,
    "manual logging reaches the approved hauling stop without the legacy setback")
T.mission.scout.wood = nil
local expiredDeferral = freshTrip("boarding_out")
expiredDeferral.boardStartedAt = 1000
T.deferDrive = true
check(Car.pulse(T.mission, 125000)
    and expiredDeferral.state == "boarding_rollback"
    and expiredDeferral.blocker == "drive_deferred_deadline",
    "persistent drive deferral eventually follows the bounded fallback")

local deadDriver = freshTrip("driving_out")
local previousDead = T.team[1].actor.isDead
T.team[1].actor.isDead = function() return true end
T.stopPending = true
check(select(2, Car.recoverDeadDriver(T.mission)) == "drive_stop_pending"
    and deadDriver.state == "driving_out",
    "failed native stop is retried before handoff")
T.exitBlocked = 1
local recovered, recoveryReason = Car.recoverDeadDriver(T.mission)
check(recovered == false and recoveryReason == "exit_blocked"
    and deadDriver.state == "driving_out",
    "surviving passenger waits for a safe exit: " .. tostring(recoveryReason))
T.exitBlocked = nil
check(Car.recoverDeadDriver(T.mission) == true
    and deadDriver.state == "abandoned"
    and T.team[2].actor.car == nil
    and T.mission.scout.phase == "outbound",
    "dead driver leaves the living passenger on foot for leader handoff")
T.team[1].actor.isDead = previousDead

local alreadyAbandoned = freshTrip("abandoned", "outbound", "outbound")
check(Car.recoverDeadDriver(T.mission) == true
    and alreadyAbandoned.state == "abandoned",
    "former driver death on a walking trip does not hold the lifecycle")
local parked = freshTrip("parked_at_site", "outbound", "searching")
T.team[1].actor.isDead = function() return true end
check(Car.recoverDeadDriver(T.mission) == true
    and parked.state == "abandoned"
    and T.mission.scout.phase == "searching",
    "death after unloading preserves a walking Search phase for handoff")
T.team[1].actor.isDead = previousDead
local allDead = freshTrip("driving_out")
T.team[1].actor.isDead = function() return true end
local mateDead = T.team[2].actor.isDead
T.team[2].actor.isDead = function() return true end
check(Car.recoverDeadDriver(T.mission) == true
    and allDead.state == "abandoned",
    "all-dead car trip advances to the ordinary corpse teardown")
T.team[1].actor.isDead = previousDead
T.team[2].actor.isDead = mateDead

local movingParking = freshTrip("parking_home", "home")
T.cars[1].x, T.cars[1].y = 96, 102
T.driveStatus = { result = "arrived" }
Car.pulse(T.mission, 166000)
local movingApproaches = T.approaches
T.ready = false
T.driveStatus = { phase = "approaching", owned = true }
Car.pulse(T.mission, 167000)
Car.pulse(T.mission, 178000)
check(movingParking.state == "parking_home" and movingParking.parkingSettleStartedAt == nil
        and T.approaches == movingApproaches,
    "an owned moving driveway leg does not spend the post-arrival settling deadline")
T.ready, T.cars[1].x = true, 102
T.driveStatus = { result = "arrived" }
check(Car.pulse(T.mission, 179000) and movingParking.state == "unloading_home",
    "the same driveway leg reaches a verified bay and unloads after settling")

local edgeBay = freshTrip("parking_home", "home")
edgeBay.departure.x = T.zone.x1 + 0.25
T.cars[1].x, T.cars[1].y = T.zone.x1 - 1, 102
T.driveStatus = { result = "arrived" }
local centerX, centerY = (T.zone.x1 + T.zone.x2 + 1) / 2, (T.zone.y1 + T.zone.y2 + 1) / 2
check(Car.pulse(T.mission, 179500) and edgeBay.approachStage == "bay"
        and T.approachGoal.x == centerX and T.approachGoal.y == centerY,
    "when the original position clips the outline, use the checked bay center")
T.cars[1].x, T.cars[1].y = centerX, centerY
T.driveStatus = { result = "arrived" }
check(Car.pulse(T.mission, 179600) and edgeBay.state == "unloading_home",
    "the fallback target still requires a verified whole-car stop inside the bay")

local longDriveway = freshTrip("parking_home", "home")
T.cars[1].x, T.cars[1].y = 86, 102
T.driveStatus = { result = "arrived",
    roadGoal = { x = 90, y = 102, z = 0 } }
local roadApproaches = T.approaches
check(Car.pulse(T.mission, 180000)
    and longDriveway.approachStage == "road"
    and T.approaches == roadApproaches + 1,
    "early road stop centers at the road attachment before a long driveway")
T.cars[1].x = 90
T.driveStatus = { result = "arrived",
    roadGoal = { x = 90, y = 102, z = 0 } }
check(Car.pulse(T.mission, 181000)
    and longDriveway.approachStage == nil
    and longDriveway.approachStartedAt == nil,
    "verified road centering releases the final parking stage")
check(Car.pulse(T.mission, 182000)
    and longDriveway.approachStage == "bay"
    and T.approaches == roadApproaches + 2,
    "the checked driveway approach starts from the actual road end")
T.driveStatus = nil

local extendedDriveway = freshTrip("parking_home", "home")
T.cars[1].x, T.cars[1].y = 54, 102
for index, expectedX in ipairs({ 66, 78, 90, 102 }) do
    T.driveStatus = { result = "arrived",
        roadGoal = { x = 54, y = 102, z = 0 } }
    local pulsed = Car.pulse(T.mission, 183000 + index * 2000)
    check(pulsed and T.approachGoal
            and math.abs(T.approachGoal.x - expectedX) < 0.01
            and extendedDriveway.approachStage == (index == 4 and "bay" or "driveway"),
        "long home driveway advances one checked parking segment at a time: "
            .. tostring(index) .. " stage=" .. tostring(extendedDriveway.approachStage)
            .. " goal=" .. tostring(T.approachGoal and T.approachGoal.x)
            .. " blocker=" .. tostring(extendedDriveway.blocker))
    T.cars[1].x = expectedX
    T.driveStatus = { result = "arrived",
        roadGoal = { x = 54, y = 102, z = 0 } }
    Car.pulse(T.mission, 184000 + index * 2000)
end
check(extendedDriveway.state == "unloading_home",
    "the segmented driveway reaches the marked bay without an endless road approach")
T.driveStatus = nil

local recoveringParking = freshTrip("held", "home", "parking_home")
recoveringParking.resumeState = "parking_home"
recoveringParking.blocker = "road_access_blocked"
T.cars[1].x = 96
T.accessBlocked = true
check(Car.pulse(T.mission, 190000)
    and recoveringParking.state == "parking_home",
    "held parking retries its original state during the grace period")
T.accessBlocked = nil
local approachesBeforeRecovery = T.approaches
check(Car.pulse(T.mission, 191000)
    and recoveringParking.state == "parking_home"
    and T.approaches == approachesBeforeRecovery + 1,
    "cleared parking access can resume its car approach")

local blockedParking = freshTrip("held", "home", "parking_home")
blockedParking.resumeState = "parking_home"
blockedParking.blocker = "road_access_blocked"
for index, member in ipairs(T.team) do
    member.actor.car, member.actor.seat = T.cars[1], index - 1
    T.cars[1].occupied[index - 1] = member.actor
end
T.accessBlocked = true
check(Car.pulse(T.mission, 200000)
    and blockedParking.state == "parking_home"
    and Car.pulse(T.mission, 201000)
    and blockedParking.state == "held",
    "persistent parking obstruction is rechecked during its grace period")
check(Car.pulse(T.mission, 216000)
    and blockedParking.state == "fallback_unloading",
    "a persistent parking hold enters the verified walking fallback")
T.accessBlocked = nil
T.exitBlocked = 1
check(Car.pulse(T.mission, 217000)
    and blockedParking.state == "fallback_unloading"
    and T.team[2].actor.car == T.cars[1],
    "fallback does not walk through a blocked passenger door")
T.exitBlocked = nil
check(Car.pulse(T.mission, 218000)
    and blockedParking.state == "abandoned"
    and T.mission.scout.phase == "inbound",
    "crew exits the blocked car and continues home on foot")
T.cars[1].x = 102

local missingDuringDrive = freshTrip("driving_out")
for index, member in ipairs(T.team) do
    member.actor.car, member.actor.seat = T.cars[1], index - 1
    T.cars[1].occupied[index - 1] = member.actor
end
local unloadedCar = T.cars[1]
T.cars = {}
check(Car.pulse(T.mission, 220000)
    and Car.pulse(T.mission, 251000)
    and missingDuringDrive.state == "held"
    and missingDuringDrive.blocker == "car_not_loaded",
    "a missing car stops an active trip with a visible blocker")
check(Car.pulse(T.mission, 252000)
    and Car.pulse(T.mission, 268000)
    and missingDuringDrive.state == "held",
    "seated crew never abandons an unloaded vehicle")
T.cars = { unloadedCar }
check(Car.pulse(T.mission, 269000)
    and missingDuringDrive.state == "boarding_out"
    and Car.pulse(T.mission, 270000)
    and missingDuringDrive.state == "driving_out"
    and T.team[1].actor.car==unloadedCar and T.team[2].actor.car==unloadedCar,
    "a reloaded seated car resumes fresh boarding and checked driving without ejecting its crew")
local unresolvedSeats=freshTrip("driving_out")
T.cars={}
Car.pulse(T.mission,300000) Car.pulse(T.mission,600000)
check(unresolvedSeats.state=="held" and unresolvedSeats.recovery.remainingMs==0
    and T.team[1].actor.car==unloadedCar and T.team[2].actor.car==unloadedCar,
    "even an expired recovery cannot abandon passengers whose native seats remain unresolved")
T.cars={unloadedCar}
Car.pulse(T.mission,600001) Car.pulse(T.mission,600002)
check(unresolvedSeats.state=="abandoned" and not unloadedCar.engine
    and not T.team[1].actor.car and not T.team[2].actor.car,
    "expired missing-car recovery exits only after the real car reloads and is safely stopped")

local missingOnFoot = freshTrip("returning_to_car", "home")
T.cars = {}
check(Car.pulse(T.mission, 280000)
    and Car.pulse(T.mission, 311000)
    and missingOnFoot.state == "returning_to_car"
    and Car.pulse(T.mission, 580000)
    and missingOnFoot.state == "abandoned"
    and T.mission.scout.phase == "inbound",
    "on-foot crew walks home only after five minutes without a reloaded parked car")

local missingAfterLoad = freshTrip("interrupted_by_load", "home")
check(Car.pulse(T.mission, 340000)
    and Car.pulse(T.mission, 371000)
    and missingAfterLoad.state == "held",
    "restored trip waits for a late car load")
check(Car.pulse(T.mission, 372000)
    and Car.pulse(T.mission, 433000)
    and missingAfterLoad.state == "abandoned"
    and T.mission.scout.phase == "inbound",
    "restored crew continues home on foot if the car never loads")
local incompleteRoster = freshTrip("held", "home", "returning_to_car")
incompleteRoster.resumeState = "returning_to_car"
incompleteRoster.blocker = "car_not_loaded"
local missingMate = T.team[2].actor
T.team[2].actor = nil
check(Car.pulse(T.mission, 440000)
    and Car.pulse(T.mission, 456000)
    and Car.pulse(T.mission, 757000)
    and incompleteRoster.state ~= "abandoned",
    "an expired parked-car search cannot abandon a missing living roster member")
T.team[2].actor = missingMate
check(Car.pulse(T.mission, 758000)
    and incompleteRoster.state == "abandoned",
    "expired walking fallback resumes only after the full living roster is present")
T.cars = { unloadedCar }

local occupiedBay = freshTrip("held", "home", "parking_home")
occupiedBay.resumeState = "parking_home"
occupiedBay.blocker = "parking_bay_occupied"
check(Car.pulse(T.mission, 458000) and occupiedBay.state == "parking_home",
    "temporarily occupied parking footprint receives the bounded retry")

local recalledUnload = freshTrip("unloading_site")
for index, member in ipairs(T.team) do
    member.actor.car, member.actor.seat = T.cars[1], index - 1
    T.cars[1].occupied[index - 1] = member.actor
end
check(Car.requestReturn(T.mission, 459000, "radio_return")
    and T.mission.scout.returnRequested == true,
    "accepted unload-time recall is retained at mission level")
local originalDead = T.team[1].actor.isDead
T.team[1].actor.isDead = function() return true end
check(Car.recoverDeadDriver(T.mission) == true
    and recalledUnload.state == "abandoned"
    and T.mission.scout.phase == "inbound",
    "driver casualty during recalled unload sends living passenger home")
T.team[1].actor.isDead = originalDead
T.team[1].actor.car, T.team[2].actor.car = nil, nil
T.cars[1].occupied = {}

local casualty = T.team[2].actor
T.team[2].actor = nil
T.mission.members[casualty] = nil
T.mission.survivors = { leader = true }
local survivingDriver = freshTrip("interrupted_by_load", "home")
survivingDriver.position = { x = T.cars[1].x, y = T.cars[1].y, z = 0 }
check(Car.pulse(T.mission, 460000)
    and survivingDriver.state == "boarding_home",
    "reload reboards a surviving driver without waiting for a saved casualty")
local missingWithCasualty = freshTrip("interrupted_by_load", "home")
T.cars = {}
check(Car.pulse(T.mission, 461000)
    and Car.pulse(T.mission, 492000)
    and Car.pulse(T.mission, 493000)
    and Car.pulse(T.mission, 554000)
    and missingWithCasualty.state == "abandoned"
    and T.mission.scout.phase == "inbound",
    "missing car falls back on foot once every saved survivor is present")
local missingLiving = freshTrip("interrupted_by_load", "home")
T.mission.survivors = { leader = true, mate = true }
check(Car.pulse(T.mission, 555000)
    and Car.pulse(T.mission, 586000)
    and Car.pulse(T.mission, 587000)
    and Car.pulse(T.mission, 648000)
    and missingLiving.state == "held",
    "a genuinely missing living passenger still blocks walking fallback")
T.team[2].actor = casualty
T.mission.members[casualty] = true
T.mission.survivors = nil
T.cars = { unloadedCar }

do
    local car = T.cars[1]
    local function seatedTrip(state, leg)
        local trip = freshTrip(state, leg)
        car.occupied, car.engine, car.starting = {}, true, false
        for index, member in ipairs(T.team) do
            member.actor.car, member.actor.seat = car, index - 1
            car.occupied[index - 1] = member.actor
        end
        return trip
    end
    local unrelated = T.car(99, 108, 108)
    unrelated.engine = true
    T.cars[2] = unrelated
    local keyAction
    local recoverKey = SC.Vehicle.recoverDriverKeyAfterExit
    SC.Vehicle.leaveDriverKeyInIgnition = function(driver, vehicle)
        check(vehicle == car and driver == T.team[1].actor and car.occupied[0] == driver
            and not car.engine and not car.starting,
            "parking places the key while its own driver is still seated and the car is off")
        keyAction = "ignition"
        return true, "key_left_in_ignition"
    end
    SC.Vehicle.recoverDriverKeyAfterExit = function(driver, sqlId)
        check(driver == T.team[1].actor and not driver.car and sqlId == car:getSqlId(),
            "a key carried on from a stop is recovered after verified exit")
        keyAction = "recover"
        return true
    end
    for index, state in ipairs({ "unloading_site", "unloading_home",
        "fallback_unloading", "boarding_rollback" }) do
        keyAction = nil
        local trip = seatedTrip(state, state == "unloading_site" and "outbound" or "home")
        local stops = car.engineStops or 0
        check(Car.pulse(T.mission, 700000 + index * 10000)
                and car.engine == false and car.engineStops == stops + 1
                and T.team[1].actor.car == nil and T.team[2].actor.car == nil,
            state .. " switches off the exact expedition car before any member exits")
        check(trip.state == (state == "unloading_site" and "parked_at_site"
                or state == "unloading_home" and "home_wait" or "abandoned"),
            state .. " completes only after verified engine shutdown and exits")
        check(keyAction == ((state == "unloading_home" or state == "fallback_unloading")
                and "ignition" or "recover"), state .. " uses the key handoff for that stop")
    end
    SC.Vehicle.leaveDriverKeyInIgnition = nil
    SC.Vehicle.recoverDriverKeyAfterExit = recoverKey
    check(unrelated.engine and not unrelated.engineStops,
        "unloading never shuts off another parked car")
    T.cars[2] = nil

    local delayed = seatedTrip("unloading_home", "home")
    car.stopDelayed = true
    local stops = car.engineStops or 0
    check(Car.pulse(T.mission, 750000) and delayed.state == "unloading_home"
            and delayed.blocker == "engine_shutdown_pending"
            and car.engineStops == stops + 1 and T.team[1].actor.car == car
            and T.team[2].actor.car == car,
        "a shutdown request that has not taken effect retains the whole seated crew")
    check(Car.pulse(T.mission, 750500) and car.engineStops == stops + 1,
        "engine shutdown does not repeat every frame while waiting")
    car.occupied[2] = { id = "player" }
    check(Car.pulse(T.mission, 753000) and car.engineStops == stops + 1
            and car.engine and delayed.state == "unloading_home",
        "a player boarding during shutdown revokes further engine-control authority")
    car.occupied[2] = nil
    car.engine, car.stopDelayed = false, nil
    check(Car.pulse(T.mission, 754000) and delayed.state == "home_wait"
            and car.engineStops == stops + 1,
        "an observed eventual shutdown completes unloading without another effect")

    local starting = seatedTrip("boarding_rollback", "home")
    car.engine, car.starting = false, true
    stops = car.engineStops or 0
    check(Car.pulse(T.mission, 760000) and starting.state == "abandoned"
            and car.starting == false and car.engineStops == stops + 1,
        "a starting engine is switched off even though isEngineRunning is false")

    local failed = seatedTrip("fallback_unloading", "home")
    car.stopError = true
    stops = car.engineStops or 0
    for index = 1, 3 do Car.pulse(T.mission, 770000 + index * 2000) end
    check(Car.pulse(T.mission, 790000) and car.engineStops == stops + 3
            and failed.state == "fallback_unloading"
            and failed.blocker == "engine_shutdown_failed"
            and T.team[1].actor.car == car and T.team[2].actor.car == car,
        "failed native shutdown has three spaced attempts and cannot falsely finish or burst forever")
    car.engine, car.stopError = false, nil
    check(Car.pulse(T.mission, 791000) and failed.state == "abandoned",
        "external engine recovery unblocks a retained failed unload")

    local unreadable = seatedTrip("unloading_home", "home")
    local engineProbe = car.isEngineRunning
    car.isEngineRunning = function() return nil end
    stops = car.engineStops or 0
    check(Car.pulse(T.mission, 800000) and unreadable.state == "unloading_home"
            and unreadable.blocker == "engine_state_unreadable"
            and (car.engineStops or 0) == stops and T.team[1].actor.car == car,
        "unreadable engine state fails closed without calling shutdown or exiting")
    car.isEngineRunning = engineProbe
    T.ready = false
    check(Car.pulse(T.mission, 801000) and (car.engineStops or 0) == stops
            and T.team[1].actor.car == car,
        "a moving car is never switched off as part of unloading")
    T.ready = true
    local playerDriver = { id = "player-driver" }
    car.occupied[0] = playerDriver
    check(Car.pulse(T.mission, 802000) and car.engine
            and (car.engineStops or 0) == stops,
        "a replacement driver prevents shutdown of a car no longer owned by the crew")
    car.occupied[0] = T.team[1].actor
    Car.pulse(T.mission, 803000)

    local wrongIdentity = seatedTrip("unloading_home", "home")
    local loader = SC.Vehicle.loadedBySqlId
    SC.Vehicle.loadedBySqlId = function() return unrelated end
    check(Car.pulse(T.mission, 804000) and wrongIdentity.state == "unloading_home"
            and wrongIdentity.blocker == "car_identity_changed"
            and unrelated.engine and not unrelated.engineStops,
        "a resolver returning the wrong vehicle identity cannot stop that vehicle")
    SC.Vehicle.loadedBySqlId = loader
    Car.pulse(T.mission, 805000)

    local failedStart = seatedTrip("driving_home", "home")
    T.driveStatus = { phase = "failed", managed = true, result = "failed", reason = "engine_failed" }
    check(Car.pulse(T.mission, 805500) and failedStart.state == "held"
            and failedStart.recovery.remainingMs == 300000
            and failedStart.lastFailure.reason == "engine_failed"
            and T.team[1].actor.car == car and T.team[2].actor.car == car,
        "failed native cranking retains the crew for checked recovery instead of immediately abandoning the car")
    T.driveStatus = nil
    local failedRoad = seatedTrip("driving_home", "home")
    car.x, car.y = 160, 160
    local nativeStatus = SC.Driving.status
    local stopOwned = SC.Driving._stopOwnedVehicle
    local stopAllowed,stopCalls=false,0
    SC.Driving._stopOwnedVehicle=function(actor,expected,reason)
        check(actor==T.team[1].actor and expected==car and reason=="expedition_car_recovery",
            "recovery releases only the failed driver's exact native car")
        stopCalls=stopCalls+1
        if not stopAllowed then return false,"drive_owner_mismatch" end
        T.driveStatus={phase="released",managed=true,owned=false}
        return true
    end
    SC.Driving.status = function() return { obstacleKind = "solid" } end
    T.driveStatus = { phase="failed",managed=true,result = "failed", reason = "route_blocked", attempts = 3 }
    check(Car.pulse(T.mission, 806000) and failedRoad.lastFailure.reason == "route_blocked"
        and failedRoad.lastFailure.obstacle == "solid" and failedRoad.lastFailure.at.x == 160
        and failedRoad.state=="held" and T.team[1].actor.car==car and T.team[2].actor.car==car,
        "a failed home drive retains its physical crew and truthful failure during recovery")
    check(Car.pulse(T.mission, 807000) and failedRoad.state == "held"
        and failedRoad.blocker=="drive_owner_mismatch" and stopCalls==1
        and T.team[1].actor.car==car and T.team[2].actor.car==car,
        "rejected managed release retains the crew and refuses an unowned stop or retry")
    stopAllowed=true
    check(Car.pulse(T.mission,808000) and failedRoad.state=="held" and stopCalls==2
        and failedRoad.recovery.remainingMs==298000 and T.team[1].actor.car==car,
        "a verified lease release preserves the original cooldown and remaining recovery allowance")
    SC.Driving._stopOwnedVehicle=stopOwned
    T.driveStatus = nil
    T.routeFailure="no_route"
    Car.pulse(T.mission,816000) Car.pulse(T.mission,817000)
    check(failedRoad.state=="held" and failedRoad.recovery.remainingMs==289000
        and T.team[1].actor.car==car and T.team[2].actor.car==car,
        "a rejected fresh route retains passengers without replenishing the recovery budget")
    T.routeFailure=nil
    local beforeRetry=T.driveCalls
    Car.pulse(T.mission,827000) Car.pulse(T.mission,828000)
    check(failedRoad.state=="driving_home" and T.driveCalls==beforeRetry+1
        and failedRoad.recovery.remainingMs==278000
        and T.lastDriveOptions.expedition and T.lastDriveOptions.speedKmh==40
        and T.lastDriveOptions.cornerSpeedScale==2,
        "a clear retry revalidates the actual car and uses 40 km/h within the original recovery budget")
    Car.pulse(T.mission,1106000)
    check(failedRoad.state=="fallback_unloading" and T.team[1].actor.car==car,
        "five-minute recovery exhaustion still requires verified stopping and exits")
    check(Car.pulse(T.mission,1106001) and failedRoad.state=="abandoned" and not car.engine,
        "expired recovery switches off and leaves only the actual owned car")
    local retainedFailure = Car.copyDescriptor(failedRoad, T.team, "leader")
    check(retainedFailure and retainedFailure.lastFailure.reason == "route_blocked"
        and retainedFailure.lastFailure.obstacle == "solid",
        "precise drive failure survives abandonment and stable descriptor export")
    retainedFailure.lastFailure.at.x = 0
    check(failedRoad.lastFailure.at.x == 160, "saved failure coordinates cannot alias the live trip")
    SC.Driving.status = nativeStatus

    local outward = seatedTrip("driving_out", "outbound")
    T.driveStatus = { phase = "failed", owned = false, result = "failed", reason = "route_blocked",
        circles = {
            { x = 147, y = 160, radius = 20, fixedTerrain = true },
            { x = 169, y = 160, radius = 12 },
        },
        blockedX = 161, blockedY = 165, blockedFixedRadius = 4 }
    check(Car.pulse(T.mission, 1110000) and outward.state == "held",
        "the outward road failure keeps the crew seated during recovery")
    T.driveStatus = nil
    T.entryX, T.entryY = 160, 161
    check(Car.pulse(T.mission, 1120000) and outward.state == "boarding_out"
            and Car.pulse(T.mission, 1120001) and outward.state == "driving_out"
            and T.lastDriveOptions.roadAccessEntry.x == 160
            and outward.homeRoadEntry.x == 90,
        "outbound recovery drives from the actual car but retains the camp driveway")
    local retained = T.lastDriveOptions.circles
    check(retained and #retained == 2 and retained[1].x == 147 and retained[1].radius == 20
        and retained[1].fixedTerrain and retained[2].x == 161,
        "same-leg recovery passes the widened fixed wall and terminal hit to the next drive")
    car.x = 175
    T.driveStatus = { phase = "following" }
    check(Car.pulse(T.mission, 1120002) and not outward.recovery,
        "the usual movement acknowledgement clears the road recovery timer")
    T.driveStatus = { phase = "failed", owned = false, result = "failed", reason = "no_route" }
    check(Car.pulse(T.mission, 1120003) and outward.state == "held",
        "a further failure can hold after motion has resumed")
    T.driveStatus = nil
    check(Car.pulse(T.mission, 1130003) and outward.state == "boarding_out"
            and Car.pulse(T.mission, 1130004) and outward.state == "driving_out"
            and #T.lastDriveOptions.circles == 2,
        "later same-leg recovery still avoids the proven fixed geometry")
    check(Car.requestReturn(T.mission, 1130005, "radio_return")
            and Car.pulse(T.mission, 1130006) and outward.state == "driving_home"
            and T.lastGoal.x == 90 and T.lastDriveOptions.roadAccessExit.bay.x == 102
            and T.lastDriveOptions.circles == nil,
        "the recovered expedition drives back through the original driveway without retaining outbound restrictions")
    car.x, car.y = 106, 102
    local insideBay = seatedTrip("driving_out", "outbound")
    T.driveStatus = { phase = "failed", owned = false, result = "failed", reason = "no_route" }
    check(Car.pulse(T.mission, 1140000) and insideBay.state == "held",
        "a real road hold can occur before the car has left a broad camp bay")
    T.driveStatus = nil
    T.entryX, T.entryY = 106, 102
    check(Car.pulse(T.mission, 1150000) and insideBay.state == "boarding_out"
            and Car.pulse(T.mission, 1150001) and insideBay.state == "driving_out"
            and T.lastDriveOptions.roadAccessEntry.x == 106
            and insideBay.homeRoadEntry.x == 90,
        "an inside-bay retry uses the interrupted pose without replacing the original camp entrance")
    check(Car.requestReturn(T.mission, 1150002, "radio_return")
            and Car.pulse(T.mission, 1150003) and insideBay.state == "driving_home"
            and T.lastGoal.x == 90 and T.lastDriveOptions.roadAccessExit.bay.x == 102,
        "the inside-bay retry still returns through the original camp entrance")

    local missingEntry = seatedTrip("boarding_out", "outbound")
    missingEntry.homeRoadEntry = nil
    T.routeFailure = "no_route"
    check(Car.pulse(T.mission, 1160000) and missingEntry.state == "held",
        "initial departure can need recovery before there is a camp road entry")
    T.routeFailure = nil
    check(Car.pulse(T.mission, 1170000) and missingEntry.state == "boarding_out"
            and Car.pulse(T.mission, 1170001) and missingEntry.state == "driving_out"
            and missingEntry.homeRoadEntry.x == 106 and missingEntry.homeRoadEntrySource == "bay",
        "checked recovery can initialize an absent camp entrance inside the bay")
    T.entryX, T.entryY = nil, nil
    car.x, car.y = 102, 102

    local dead = seatedTrip("driving_home", "home")
    local aliveDriver, alivePassenger = T.team[1].actor.isDead, T.team[2].actor.isDead
    T.team[1].actor.isDead = function() return true end
    check(Car.recoverDeadDriver(T.mission) and dead.state == "abandoned"
            and car.engine == false and T.team[2].actor.car == nil,
        "dead-driver recovery switches off the owned car before its living passenger exits")
    local allDeadTrip = seatedTrip("driving_out")
    T.team[2].actor.isDead = function() return true end
    check(Car.recoverDeadDriver(T.mission) and allDeadTrip.state == "abandoned"
            and car.engine == false,
        "all-dead trip cleanup still switches off its own unattended car")
    T.team[1].actor.isDead, T.team[2].actor.isDead = aliveDriver, alivePassenger
    for _, member in ipairs(T.team) do member.actor.car, member.actor.seat = nil, nil end
    car.occupied = {}
end
do
    local active, oldClock = 10500, SC.GameplayUtil.activeNowMs
    SC.GameplayUtil.activeNowMs = function() return active end
    local car = T.cars[1]
    local trip = freshTrip("walking_to_car")
    check(Car.pulse(T.mission, 1200000) and trip.state == "boarding_out" and trip.boardStartedAt == active,
        "an outbound team starts its deadline in the active game clock")
    check(Car.pulse(T.mission, 3714000) and trip.state == "boarding_out",
        "more than forty minutes without active ticks leaves the approaching team in its original mission")
    for index, member in ipairs(T.team) do
        member.actor.car, member.actor.seat = car, index - 1
        car.occupied[index - 1] = member.actor
    end
    check(Car.pulse(T.mission, 3714020) and trip.state == "driving_out",
        "after that gap the team can still board the same car and start the outbound drive")
    for _, member in ipairs(T.team) do member.actor.car, member.actor.seat = nil, nil end
    car.occupied = {}

    trip = freshTrip("returning_to_car", "home")
    check(Car.pulse(T.mission, 3714120) and trip.state == "boarding_home" and trip.boardStartedAt == active,
        "reboarding receives a separate fresh deadline")
    active = active + 120001
    check(Car.pulse(T.mission, 3840000) and trip.state == "boarding_rollback"
        and trip.blocker == "boarding_deadline",
        "a genuinely unseated team still rolls back after two active minutes")
    SC.GameplayUtil.activeNowMs = oldClock
end
print("EXPEDITION_CAR_PASS checks=" .. checks)
