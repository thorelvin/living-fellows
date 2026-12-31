-- SPDX-License-Identifier: MIT
-- The expedition page names the real reason a squad stays home. The generic
-- route advice is only for reasons without a sentence.
local SC = LivingFellows
function require() return true end
function getText(key, ...)
    local parts = { key, ... }
    for index = 1, #parts do parts[index] = tostring(parts[index]) end
    return table.concat(parts, "|")
end
SC.ExpeditionKinds = { plannerOptions = function() return {}, {} end,
    byPlanner = function() end, plannerPolicy = function() return {} end }
DepartureReasonTests = function()
    local describe = SC.UIExpeditions.departureFailure
    local prefix = "UI_SC_Expedition_CannotLeaveReason|"
    local noCar = "UI_SC_Expedition_NoUsableCar"
    local road = "UI_SC_HomeTrip_RoadAccess"
    local expected = {
        fuel_insufficient = "UI_SC_Expedition_CarNeedsFuel",
        fuel_unreadable = "UI_SC_HomeTrip_FuelUnreadable",
        driver_needs_key = "UI_SC_HomeTrip_NeedsKey",
        driver_needs_key_from_player = "UI_SC_HomeTrip_NeedsKey",
        engine_unusable = "UI_SC_HomeTrip_EngineUnusable",
        wheel_unusable = "UI_SC_HomeTrip_WheelUnusable",
        too_few_seats = "UI_SC_HomeTrip_TooFewSeats",
        seat_unavailable = "UI_SC_HomeTrip_SeatUnavailable",
        car_has_other_occupants = "UI_SC_HomeTrip_CarOccupied",
        road_access_not_loaded = road, road_access_unavailable = road, road_access_too_far = road,
        car_unavailable = noCar, car_moved = noCar, car_reserved = noCar, player_car = noCar,
        car_identity_unavailable = noCar, car_orientation_unavailable = noCar, parking_missing = noCar,
        car_moving = "UI_SC_Base_Reason_car_moving", parking_not_stationary = "UI_SC_Base_Reason_car_moving",
        infection_restriction = "UI_SC_Expedition_MemberRestricted",
        squad_too_large = "UI_SC_Expedition_TooMany",
        expedition_requires_one_to_four_companions = "UI_SC_Expedition_TooMany",
        place_no_longer_selectable = "UI_SC_Map_Reason_map_target_changed",
        parking_exit_blocked = "UI_SC_Base_Reason_parking_exit_blocked",
        door_inaccessible = "UI_SC_Base_Reason_door_inaccessible",
        road_access_blocked = "UI_SC_Base_Reason_road_access_blocked",
        road_access_vehicle_blocked = "UI_SC_Base_Reason_road_access_vehicle_blocked",
        parking_footprint_outside_area = "UI_SC_Base_Reason_parking_footprint_outside_area",
    }
    local wrong = {}
    for reason, key in pairs(expected) do
        local shown = describe(reason)
        if shown ~= prefix .. key then wrong[#wrong + 1] = reason .. " shows " .. shown end
    end
    for _, reason in ipairs({ "expedition_member_unavailable", "team_unavailable" }) do
        local shown = describe(reason)
        if shown ~= prefix .. "UI_SC_HomeTrip_MemberUnavailable|UI_SC_Expedition_SquadMember" then
            wrong[#wrong + 1] = reason .. " shows " .. shown
        end
    end
    for _, reason in ipairs({ "NO_ENTRY_CANDIDATE", "road_plan_failed", "a_new_internal_reason" }) do
        if describe(reason) ~= "UI_SC_Expedition_CannotLeave" then wrong[#wrong + 1] = reason end
    end
    -- Wood trips and foraging fail with the same forest reasons.
    for reason, forage in pairs({ no_suitable_forest = "UI_SC_Expedition_ForageNoForest",
        no_reachable_forest = "UI_SC_Expedition_ForageNoRoute" }) do
        for kind, key in pairs({ wood = "UI_SC_Expedition_WoodNoForest", forage = forage }) do
            local shown = describe(reason, kind)
            if shown ~= prefix .. key then wrong[#wrong + 1] = reason .. " on a " .. kind .. " trip shows " .. shown end
        end
    end
    table.sort(wrong)
    assert(#wrong == 0, table.concat(wrong, "\n"))
end
