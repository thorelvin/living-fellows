-- SPDX-License-Identifier: MIT
-- Inputs for the original Follow delegate and shared exit policy.
local observe = assert(SC_TEST_DECISION_DELEGATE_CASE)
local SC = LivingFellows

local function car(id, sqlId)
    local vehicle = { id = id }
    function vehicle:getSqlId() return sqlId end
    return vehicle
end

local function twoCars(c)
    c.actor.vehicle = car("companion_car", 11)
    c.player.vehicle = car("leader_car", 22)
end

local function sameCar(c)
    c.actor.vehicle = car("shared_car", 11)
    c.player.vehicle = c.actor.vehicle
end

local function exitAdapters(c)
    c:set("Vehicle.isStationary", true)
    c:set("Vehicle.transactionStatus")
    c:set("Vehicle.cancelTransaction", true)
    SC.Vehicle.EXIT_ANIMATING = "fixture_exit_animating"
end

local function exitDispatch(c, accepted, reason)
    c:set("GameplayUtil.move", accepted, reason)
end

observe("follow", "player_missing", function(c) c.player = nil end)
observe("follow", "player_invalid", function(c) c.player.invalid = true end)
observe("follow", "same_car_continues", sameCar)
observe("follow", "other_car_owned_by_convoy", function(c)
    twoCars(c)
    c:set("Convoy.ownsSeat", true)
end)
observe("follow", "exit_when_player_vehicle_unknown", function(c)
    exitAdapters(c)
    c.actor.vehicle = car("companion_car", 11)
    c.player.getVehicle = nil
end)

local exits = {
    { name = "same_car_opt_out", arrange = function(c)
        sameCar(c)
        c.commands.rideWithPlayer = false
    end },
    { name = "other_car", arrange = twoCars },
    { name = "leader_on_foot", arrange = function(c)
        c.actor.vehicle = car("companion_car", 11)
    end },
}
for _, case in ipairs(exits) do
    local function register(suffix, configure)
        observe("follow", case.name .. "_" .. suffix, function(c)
            exitAdapters(c)
            case.arrange(c)
            configure(c)
        end)
    end
    register("vehicle_adapter_missing", function(c) c:omit("Vehicle.isStationary") end)
    register("moving", function(c) c:set("Vehicle.isStationary", false, "vehicle is moving") end)
    register("speed_unknown", function(c) c:set("Vehicle.isStationary", false, "fixture_speed_unknown") end)
    register("exit_rejected", function(c) exitDispatch(c, false, "fixture_exit_blocked") end)
    register("exit_accepted", function(c) exitDispatch(c, true, "fixture_exit_begun") end)
    register("exit_animating", function(c) exitDispatch(c, false, SC.Vehicle.EXIT_ANIMATING) end)
end

local function boarding(name, configure)
    observe("follow", "boarding_" .. name, function(c)
        c.player.vehicle = car("leader_car", 22)
        c:set("Vehicle.isStationary", true)
        c:set("Vehicle.assignmentFor", { seat = 2, manifest = "fixture_manifest" })
        c:set("Vehicle.beginBoarding", { supervisorToken = "fixture_board_owner" })
        c:set("Vehicle.preflightBoard", { seat = 3, approach = "fixture_door" })
        c:set("Vehicle.boardingSquares", { { x = 6, y = 0, z = 0 } }, 2)
        c:set("Vehicle.cancelTransaction", true)
        c:set("Vehicle.failTransaction", true)
        c:set("Navigation.requestAny", true, "fixture_approaching_vehicle")
        configure(c)
    end)
end

for _, method in ipairs({ "preflightBoard", "boardingSquares", "beginBoarding",
    "isStationary", "assignmentFor" }) do
    boarding("missing_" .. method, function(c) c:omit("Vehicle." .. method) end)
end
boarding("opt_out_before_assignment", function(c) c.commands.rideWithPlayer = false end)
boarding("opt_out_stop_rejected", function(c)
    c.commands.rideWithPlayer = false
    c:set("GameplayUtil.stop", false)
end)
boarding("assignment_without_reason", function(c) c:set("Vehicle.assignmentFor") end)
boarding("assignment_rejected", function(c)
    c:set("Vehicle.assignmentFor", nil, "fixture_manifest_invalid")
end)
boarding("capacity_wait", function(c)
    c:set("Vehicle.assignmentFor", nil, "vehicle_capacity_wait")
    c:set("Convoy.boardOverflow")
end)
boarding("capacity_wait_stop_rejected", function(c)
    c:set("Vehicle.assignmentFor", nil, "vehicle_capacity_wait")
    c:set("Convoy.boardOverflow")
    c:set("GameplayUtil.stop", false)
end)
boarding("capacity_routed_to_convoy", function(c)
    c:set("Vehicle.assignmentFor", nil, "vehicle_capacity_wait")
    c:set("Convoy.boardOverflow", true, "fixture_overflow_started")
end)
boarding("capacity_convoy_refused", function(c)
    c:set("Vehicle.assignmentFor", nil, "vehicle_capacity_wait")
    c:set("Convoy.boardOverflow", false, "fixture_overflow_refused")
end)
boarding("entrance_seat_wait", function(c)
    c:set("Vehicle.assignmentFor", nil, "vehicle_entry_seat_wait")
end)
boarding("moving_waits", function(c)
    c:set("Vehicle.isStationary", false, "vehicle is moving")
end)
boarding("speed_unknown", function(c)
    c:set("Vehicle.isStationary", false, "fixture_speed_unknown")
end)
boarding("moving_stop_rejected", function(c)
    c:set("Vehicle.isStationary", false, "vehicle is moving")
    c:set("GameplayUtil.stop", false)
end)
boarding("cooldown", function(c)
    c:set("Vehicle.beginBoarding", nil, "retry_cooldown")
end)
boarding("retry_exhausted", function(c)
    c:set("Vehicle.beginBoarding", nil, "retry_exhausted")
end)
boarding("retry_stop_rejected", function(c)
    c:set("Vehicle.beginBoarding", nil, "retry_cooldown")
    c:set("GameplayUtil.stop", false)
end)
boarding("transaction_rejected", function(c)
    c:set("Vehicle.beginBoarding", nil, "fixture_lease_conflict")
end)
boarding("stop_rejected", function(c) c:set("GameplayUtil.stop", false) end)
boarding("dispatch_rejected", function(c) c:set("GameplayUtil.move", false, "fixture_board_refused") end)
boarding("starts_with_preflight_seat", function(c) c.commands.commandSerial = 7 end)
boarding("preflight_rejected", function(c)
    c:set("Vehicle.preflightBoard", nil, "fixture_door_locked")
end)

local function approach(name, configure)
    boarding("approach_" .. name, function(c)
        c:set("Vehicle.preflightBoard", nil, "companion is not at the passenger door")
        configure(c)
    end)
end
approach("squares_rejected", function(c)
    c:set("Vehicle.boardingSquares", nil, nil, "fixture_door_unreachable")
end)
approach("navigation_missing", function(c) c:omit("Navigation.requestAny") end)
approach("navigation_rejected", function(c)
    c:set("Navigation.requestAny", false, "fixture_route_rejected")
end)
approach("distance_eight_walks", function(c)
    c:set("Vehicle.boardingSquares", { { x = 8, y = 0, z = 0 } }, 2)
end)
approach("distance_over_eight_runs", function(c)
    c:set("Vehicle.boardingSquares", { { x = 8.01, y = 0, z = 0 } }, 2)
end)
approach("withdrawal_runs_nearby", function(c) c.boardingWithdrawal = true end)

local function formation(name, configure)
    observe("follow", "formation_" .. name, function(c)
        c:set("Vehicle.cancelTransaction", true)
        c:set("Positioning.formationTarget", c.player)
        c:set("Positioning.shouldHold", true)
        c:set("Positioning.followMode", "walk", "fixture_posture")
        c:set("Navigation.request", true, "fixture_follow_route")
        configure(c)
    end)
end
formation("adapter_missing", function(c) c:omit("Positioning.formationTarget") end)
formation("target_missing", function(c) c:set("Positioning.formationTarget") end)
formation("hold_cancels_follow_route", function(c)
    c:set("Navigation.peek", { goalAction = "follow_formation" })
    c:set("Positioning.syncCopiedPosture", true)
end)
formation("hold_cancels_regroup_route", function(c)
    c:set("Navigation.peek", { goalAction = "regroup" })
    c:set("Positioning.updateHoldAwareness", true, "fixture_noticed_contact")
    c:set("Positioning.syncCopiedPosture", true)
end)
formation("hold_retains_other_route", function(c)
    c:set("Navigation.peek", { goalAction = "approach_container" })
end)
formation("hold_stop_rejected", function(c) c:set("GameplayUtil.stop", false) end)
formation("hold_awareness_refused", function(c)
    c:set("Positioning.updateHoldAwareness", false, "fixture_awareness_refused")
    c:set("Positioning.syncCopiedPosture", true)
end)
formation("hold_posture_refused", function(c)
    c:set("Positioning.updateHoldAwareness", true, "fixture_noticed_contact")
    c:set("Positioning.syncCopiedPosture", false, "fixture_posture_refused")
end)
formation("regroup_routes_without_holding", function(c)
    c.commands.order = "regroup"
    SC.Config._setForTests("followFarDistance", 18)
    c.player.x = 18
end)
formation("route_missing", function(c)
    c:set("Positioning.shouldHold", false)
    c:omit("Navigation.request")
end)
formation("route_rejected", function(c)
    c:set("Positioning.shouldHold", false)
    c:set("Navigation.request", false, "fixture_follow_refused")
end)
formation("open_route_at_urgent_threshold", function(c)
    c.commands.commandSerial = 17
    c.commands.followDistance, c.commands.stress, c.commands.moveMode = 5, 3, "copy"
    c.commands.expeditionMember, c.commands.expeditionMoving = true, true
    c.commands.expeditionCohesionHold = true
    SC.Config._setForTests("followFarDistance", 20)
    c.player.x = 20
    local target = { x = 17, y = 2, z = 0 }
    local positions = { { x = 12, y = 1, z = 0 }, { x = 17, y = 2, z = 0 } }
    local formationDetail = {
        mode = "open", shape = "wedge", trailRevision = 5, followTrack = positions,
        interceptPosition = positions[2], movingLeader = true, slotLag = 1.25,
        portalKey = "14:1:0", portal = { kind = "door", x = 14, y = 1, z = 0 },
        columnIndex = 2, cqbRole = "cover", fireteamSize = 3, cohortKey = "follow:fixture",
        participants = { c.actor, c.player },
    }
    c:set("Positioning.formationTarget", target, formationDetail)
    c:set("Positioning.shouldHold", false)
    c:set("Positioning.followMode", "run", "crouch")
    c:set("Vehicle.recentExitFor", { at = c.current - 200, vehicleId = 11 })
end)
formation("route_below_urgent_threshold", function(c)
    c:set("Positioning.shouldHold", false)
    SC.Config._setForTests("followFarDistance", 20)
    c.player.x = 19.99
end)
formation("closed_formation_does_not_intercept", function(c)
    c:set("Positioning.shouldHold", false)
    c:set("Positioning.formationTarget", c.player, {
        mode = "column", shape = "narrow", movingLeader = true,
        interceptPosition = { x = 2, y = 1, z = 0 },
    })
end)

local function policy(name, configure)
    observe("exit", name, function(c)
        exitAdapters(c)
        twoCars(c)
        configure(c)
    end)
end
policy("unrecruited_own_vehicle", function(c) c.commands.recruited = false end)
policy("actor_has_no_vehicle", function(c) c.actor.vehicle = nil end)
policy("actor_vehicle_unknown", function(c) c.actor.getVehicle = nil end)
policy("same_car_is_allowed", sameCar)
policy("expedition_owns_seat", function(c) c:set("ExpeditionCar.ownsSeat", true) end)
policy("pickup_owns_driver_seat", function(c) c:set("PickupService.ownsSeat", true) end)
policy("convoy_owns_seat", function(c) c:set("Convoy.ownsSeat", true) end)
policy("vehicle_adapter_missing", function(c) c:omit("Vehicle.isStationary") end)
policy("moving_waits", function(c) c:set("Vehicle.isStationary", false, "vehicle is moving") end)
policy("speed_unknown", function(c) c:set("Vehicle.isStationary", false, "fixture_speed_unknown") end)
policy("opt_out_same_car_cancels_old_transaction", function(c)
    sameCar(c)
    c.commands.rideWithPlayer = false
    c:set("Vehicle.transactionStatus", { action = "board_vehicle" })
end)
policy("opt_out_other_car_keeps_exit_transaction", function(c)
    c.commands.rideWithPlayer = false
    c:set("Vehicle.transactionStatus", { action = "exit_vehicle" })
end)
policy("exit_with_unknown_player_vehicle", function(c) c.player.getVehicle = nil end)
policy("exit_rejected", function(c) exitDispatch(c, false, "fixture_exit_blocked") end)
policy("exit_animating", function(c) exitDispatch(c, false, SC.Vehicle.EXIT_ANIMATING) end)

local function cargo(name, configure)
    policy("wood_cargo_" .. name, function(c)
        c:set("Expedition.woodRequestFor", {
            carId = 11, wood = { workers = { [c.actor.id] = { phase = "loading" } } },
        })
        c:set("Expedition.updateWood", true, "fixture_cargo_loading")
        configure(c)
    end)
end
cargo("handled", function() end)
cargo("pending_without_reason", function(c) c:set("Expedition.updateWood", false) end)
cargo("protected_failure", function(c) c:fail("Expedition.updateWood") end)
cargo("different_car", function(c) c.actor.vehicle = car("companion_car", 12) end)
