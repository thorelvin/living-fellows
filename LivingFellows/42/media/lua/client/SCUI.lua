-- SPDX-License-Identifier: MIT

require "ISUI/ISPanel"
require "ISUI/ISButton"
require "ISUI/ISTickBox"
require "ISUI/ISComboBox"
require "ISUI/ISLabel"
require "ISUI/ISScrollingListBox"
require "ISUI/ISModalDialog"
require "RadioCom/ISUIRadio/ISSliderPanel"
pcall(require, "ISUI/ISUI3DModel")
require "SCUIBounds"
require "SCUIPanelLayout"
require "SCUIBridge"
require "SCMedicalUI"
require "SCUIFormat"
require "SCUIPixels"
if type(require) == "function" then require "SCSupplyCategories" end
require "SCUIExpeditions"
require "SCUIHomeTrip"
require "SCCompanionView"
require "SCInteraction"
require "SCUIGuidance"
require "SCActionFeedback"
require "SCUIAttention"
require "SCUISocial"

LivingFellows = LivingFellows or {}
local SC = LivingFellows
SC.UI = SC.UI or {}
local UI = SC.UI
local Bounds = SC.UIBounds
local PanelLayout = SC.UIPanelLayout
local Bridge = SC.UIBridge
local Format = SC.UIFormat
local Pixels = SC.UIPixels

UI.SETTINGS_KEY = "SC_UISettings"
UI.SETTINGS_VISIBILITY_REVISION = 1
-- The action name deliberately differs from the former "menu" binding so an
-- existing saved F7 default cannot follow the upgrade into Build 42 debug mode.
UI.HOTKEY_ACTION = "Toggle Living Fellows panel"
UI.DEFAULT_HOTKEY = Keyboard.KEY_HOME
-- Shows or hides the base layout overlay: zone tints and registered storage.
UI.LAYOUT_HOTKEY_ACTION = "Toggle Living Fellows base layout"
UI.DEFAULT_LAYOUT_HOTKEY = Keyboard.KEY_INSERT
-- Hold rather than toggle: the local player remains active and vulnerable
-- while the camera borrows the selected companion's position.
UI.PEEK_HOTKEY_ACTION = "Hold to peek through selected companion"
UI.DEFAULT_PEEK_HOTKEY = Keyboard.KEY_NUMPAD1
UI.WATCH_HOTKEY_ACTION = "Toggle watch selected companion"
UI.DEFAULT_WATCH_HOTKEY = Keyboard.KEY_NUMPAD2
UI.STEER_HOTKEY_ACTION = "Hold to steer selected companion"
UI.DEFAULT_STEER_HOTKEY = Keyboard.KEY_NUMPAD3
UI.MENU_OPEN_SOUND = "UIVehicleMenuOpen"
UI.MENU_CLOSE_SOUND = "UIVehicleMenuClose"
UI.instance = UI.instance or nil
UI.launcher = UI.launcher or nil
UI._hooksInstalled = UI._hooksInstalled or false
UI._gameStarted = UI._gameStarted or false

local function registerHotkey()
    if type(keyBinding) ~= "table" then return false end
    local categoryFound, panelFound, layoutFound, peekFound, watchFound, steerFound =
        false, false, false, false, false, false
    for _, binding in ipairs(keyBinding) do
        if binding.value == "[Living Fellows]" then categoryFound = true end
        if binding.value == UI.HOTKEY_ACTION then panelFound = true end
        if binding.value == UI.LAYOUT_HOTKEY_ACTION then layoutFound = true end
        if binding.value == UI.PEEK_HOTKEY_ACTION then peekFound = true end
        if binding.value == UI.WATCH_HOTKEY_ACTION then watchFound = true end
        if binding.value == UI.STEER_HOTKEY_ACTION then steerFound = true end
    end
    if not categoryFound then
        table.insert(keyBinding, { value = "[Living Fellows]" })
    end
    if not panelFound then
        table.insert(keyBinding, {
            value = UI.HOTKEY_ACTION,
            key = UI.DEFAULT_HOTKEY,
        })
    end
    if not layoutFound then
        table.insert(keyBinding, {
            value = UI.LAYOUT_HOTKEY_ACTION,
            key = UI.DEFAULT_LAYOUT_HOTKEY,
        })
    end
    if not peekFound then
        table.insert(keyBinding, {
            value = UI.PEEK_HOTKEY_ACTION,
            key = UI.DEFAULT_PEEK_HOTKEY,
        })
    end
    if not watchFound then
        table.insert(keyBinding, {
            value = UI.WATCH_HOTKEY_ACTION,
            key = UI.DEFAULT_WATCH_HOTKEY,
        })
    end
    if not steerFound then
        table.insert(keyBinding, {
            value = UI.STEER_HOTKEY_ACTION,
            key = UI.DEFAULT_STEER_HOTKEY,
        })
    end
    return true
end

UI._hotkeyRegistered = registerHotkey()

-- Keep the main navigation stable and task-oriented. Less frequently used
-- management and support screens remain valid views reached through More.
local TAB_IDS = {
    "status", "orders", "groups", "expeditions", "loadout", "more",
}
local TAB_KEYS = {
    status = "UI_SC_Tab_Status",
    orders = "UI_SC_Tab_Orders",
    groups = "UI_SC_Tab_Squad",
    expeditions = "UI_SC_Tab_Expeditions",
    loadout = "UI_SC_Tab_Loadout",
    base = "UI_SC_Tab_Base",
    more = "UI_SC_Tab_More",
    -- Secondary views opened from the More launcher (not in the tab row).
    factions = "UI_SC_Tab_Factions",
    journal = "UI_SC_Tab_Journal",
    notebook = "UI_SC_Tab_Notebook",
    sheet = "UI_SC_Tab_Sheet",
    support = "UI_SC_Tab_Support",
    debug = "UI_SC_Tab_Debug",
    talk = "UI_SC_Tab_Talk",
}

function UI.tabIds()
    local result = {}
    for _, id in ipairs(TAB_IDS) do result[#result + 1] = id end
    return result
end

local MORE_TABS = {
    base = true,
    factions = true,
    journal = true,
    notebook = true,
    sheet = true,
    support = true,
    debug = true,
}

local COMBAT_DOCTRINES = {
    { id = "stealth", key = "UI_SC_Doctrine_Stealth" },
    { id = "close_defense", key = "UI_SC_Doctrine_CloseDefense" },
    { id = "ranged_support", key = "UI_SC_Doctrine_RangedSupport" },
    { id = "weapons_free", key = "UI_SC_Doctrine_WeaponsFree" },
}

local MAIN_ORDERS = {
    { id = "follow", key = "UI_SC_Select_OrderFollow", command = "follow" },
    { id = "stay", key = "UI_SC_Select_OrderStay", command = "stay" },
    { id = "guard", key = "UI_SC_Select_OrderGuard", command = "guard" },
}
local FOLLOW_DISTANCES = {
    { id = 1, key = "UI_SC_Select_Distance1" },
    { id = 2, key = "UI_SC_Select_Distance2" },
    { id = 3, key = "UI_SC_Select_Distance3" },
    { id = 5, key = "UI_SC_Select_Distance5" },
    { id = 8, key = "UI_SC_Select_Distance8" },
}
local MOVE_MODES = {
    { id = "copy", key = "UI_SC_Select_MoveCopyPlayer" },
    { id = "walk", key = "UI_SC_Select_MoveWalk" },
    { id = "sneak", key = "UI_SC_Select_MoveSneak" },
    { id = "jog", key = "UI_SC_Select_MoveRun" },
}
local WEAPON_PRIORITIES = {
    { id = "best", key = "UI_SC_Select_WeaponBest" },
    { id = "melee", key = "UI_SC_Select_WeaponMelee" },
    { id = "firearm", key = "UI_SC_Select_WeaponFirearm" },
    { id = "quiet", key = "UI_SC_Select_WeaponQuiet" },
}
local BASE_STORAGE_CATEGORIES = SC.SupplyCategories.storageOptions
local BASE_RESERVE_LEVELS = {
    { id = 0, key = "UI_SC_Base_Reserve_0" },
    { id = 1, key = "UI_SC_Base_Reserve_1" },
    { id = 2, key = "UI_SC_Base_Reserve_2" },
    { id = 5, key = "UI_SC_Base_Reserve_5" },
    { id = 10, key = "UI_SC_Base_Reserve_10" },
}
local PRODUCTION_OPERATIONS = {
    { id = "fell_trees", key = "UI_SC_Base_ProductionOperation_fell_trees" },
    { id = "saw_planks", key = "UI_SC_Base_ProductionOperation_saw_planks" },
    { id = "dig_graves", key = "UI_SC_Base_ProductionOperation_dig_graves" },
    { id = "bury_bodies", key = "UI_SC_Base_ProductionOperation_bury_bodies" },
    { id = "collect_bodies", key = "UI_SC_Base_ProductionOperation_collect_bodies" },
    { id = "burn_bodies", key = "UI_SC_Base_ProductionOperation_burn_bodies" },
}
local BASE_JOB_ROLES = {
    { id = "off", key = "UI_SC_Base_JobRole_off", command = "follow" },
    { id = "generalist", key = "UI_SC_Base_JobRole_generalist" },
    { id = "woodcutter", key = "UI_SC_Base_JobRole_woodcutter" },
    { id = "builder", key = "UI_SC_Base_JobRole_builder" },
    { id = "farmer", key = "UI_SC_Base_JobRole_farmer" },
    { id = "chef", key = "UI_SC_Base_JobRole_chef" },
    { id = "angler", key = "UI_SC_Base_JobRole_angler" },
    { id = "trapper", key = "UI_SC_Base_JobRole_trapper" },
    { id = "forager", key = "UI_SC_Base_JobRole_forager" },
    { id = "corpsekeeper", key = "UI_SC_Base_JobRole_corpsekeeper" },
    { id = "maintainer", key = "UI_SC_Base_JobRole_maintainer" },
    { id = "quartermaster", key = "UI_SC_Base_JobRole_quartermaster" },
    { id = "medic", key = "UI_SC_Base_JobRole_medic" },
    { id = "guard", key = "UI_SC_Base_JobRole_guard" },
}
local PRODUCTION_OPERATION_KEYS = {}
for _, option in ipairs(PRODUCTION_OPERATIONS) do PRODUCTION_OPERATION_KEYS[option.id] = option.key end
local PRODUCTION_UNIT_KEYS = {
    trees = "UI_SC_Base_ProductionUnit_trees",
    planks = "UI_SC_Base_ProductionUnit_planks",
    graves = "UI_SC_Base_ProductionUnit_graves",
    bodies = "UI_SC_Base_ProductionUnit_bodies",
}
local GROUPS = {
    { id = "", key = "UI_SC_Select_GroupNone" },
    { id = "alpha", key = "UI_SC_Select_GroupAlpha" },
    { id = "bravo", key = "UI_SC_Select_GroupBravo" },
    { id = "charlie", key = "UI_SC_Select_GroupCharlie" },
}

local CQB_ROLE_KEYS = {
    point = "UI_SC_CQB_Role_point",
    assault = "UI_SC_CQB_Role_assault",
    ranged_support = "UI_SC_CQB_Role_ranged_support",
    rear_guard = "UI_SC_CQB_Role_rear_guard",
}

UI.commandGroups = {
    personalOrders = {},
    squadMovementSignals = {
        { key = "UI_SC_Action_WhistleRegroup", signal = "whistle" },
        { key = "UI_SC_Action_HandSignFollow", signal = "follow" },
        { key = "UI_SC_Action_HandSignHold", signal = "hold" },
        { key = "UI_SC_Action_HandSignRegroup", signal = "regroup" },
        { key = "UI_SC_Action_HandSignCautious", signal = "cautious" },
        { key = "UI_SC_Action_HandSignMoveOut", signal = "move_out" },
        { key = "UI_SC_Action_HandSignFallBack", signal = "fall_back" },
    },
    squadFireSignals = {
        { key = "UI_SC_Action_HandSignCeaseFire", signal = "cease_fire" },
        { key = "UI_SC_Action_HandSignFire", signal = "fire" },
    },
}
for _, action in ipairs({ "follow", "stay", "guard", "regroup", "retreat" }) do
    local descriptor = SC.Interaction.descriptor(action)
    UI.commandGroups.personalOrders[#UI.commandGroups.personalOrders + 1] = {
        key = descriptor.key, command = action,
    }
end

function UI.normalizeTab(tab)
    if type(tab) ~= "string" then
        return nil
    end
    local normalized = string.lower(tab)
    if TAB_KEYS[normalized] and (normalized ~= "debug"
        or SC.Config and type(SC.Config.get) == "function"
            and SC.Config.get("debugSpawnEnabled") == true) then
        return normalized
    end
    return nil
end

local function safeMethod(object, methodName, ...)
    if not object then
        return nil
    end
    local method = object[methodName]
    if type(method) ~= "function" then
        return nil
    end
    local ok, value, second = pcall(method, object, ...)
    if not ok then
        if SC.Call and type(SC.Call.logEngineFailure) == "function" then
            SC.Call.logEngineFailure(methodName, value)
        end
        return nil
    end
    return value, second
end

-- Project Zomboid's Kahlua runtime does not consistently expose Lua's global
-- next() to mods. Iterating is portable across the supported Build 42 runtime
-- and avoids crashing a tab merely to decide whether a payload is empty.
local function tableHasEntries(value)
    if type(value) ~= "table" then return false end
    for _, _ in pairs(value) do return true end
    return false
end

function UI.hotkeyName()
    local key = UI.DEFAULT_HOTKEY
    local core = getCore and getCore() or nil
    local configured = core and safeMethod(core, "getKey", UI.HOTKEY_ACTION) or nil
    if tonumber(configured) and tonumber(configured) > 0 then
        key = tonumber(configured)
    end
    if getKeyName then
        local ok, name = pcall(getKeyName, key)
        if ok and name and name ~= "" then return tostring(name) end
    end
    return "Home"
end

function UI.peekHotkey()
    local core = getCore and getCore() or nil
    local configured = core and safeMethod(core, "getKey", UI.PEEK_HOTKEY_ACTION) or nil
    if configured ~= nil and tonumber(configured) ~= nil then return tonumber(configured) end
    return UI.DEFAULT_PEEK_HOTKEY
end

function UI.watchHotkey()
    local core = getCore and getCore() or nil
    local configured = core and safeMethod(core, "getKey", UI.WATCH_HOTKEY_ACTION) or nil
    if configured ~= nil and tonumber(configured) ~= nil then return tonumber(configured) end
    return UI.DEFAULT_WATCH_HOTKEY
end

function UI.steerHotkey()
    local core = getCore and getCore() or nil
    local configured = core and safeMethod(core, "getKey", UI.STEER_HOTKEY_ACTION) or nil
    if configured ~= nil and tonumber(configured) ~= nil then return tonumber(configured) end
    return UI.DEFAULT_STEER_HOTKEY
end

-- The roster row is refreshed from the live registry and deliberately remains
-- available while the panel is collapsed, so Peek does not require an open UI.
function UI.selectedActor()
    local row = UI.instance and UI.instance.selectedRow or nil
    return row and row.actor or nil
end

local function screenSize()
    local core = getCore and getCore() or nil
    local width = core and safeMethod(core, "getScreenWidth") or 1280
    local height = core and safeMethod(core, "getScreenHeight") or 720
    return tonumber(width) or 1280, tonumber(height) or 720
end

function UI.text(key, ...)
    if getText then
        local ok, value = pcall(getText, key, ...)
        if ok and value then
            return value
        end
    end
    return key
end

function UI.baseActionSuccess(result)
    local left = type(result) == "table" and tonumber(result.fishingNetsLeftBehind) or 0
    if left and left > 0 then return UI.text("UI_SC_Base_FishingNetsLeftBehind", left) end
    return UI.text("UI_SC_Base_ActionAccepted")
end

local PRESERVE_REASONS = {
    preserve_recipe_unknown = "UI_SC_Base_PreserveRecipeUnknown",
    preserve_supplies_missing = "UI_SC_Base_PreserveSuppliesMissing",
    preserve_oven_unavailable = "UI_SC_Base_PreserveOvenUnavailable",
    preserve_reserve_full = "UI_SC_Base_PreserveReserveFull",
    preserve_pantry_full = "UI_SC_Base_PreservePantryFull",
    preserve_rack_busy = "UI_SC_Base_PreserveRackBusy",
    preserve_rack_unloaded = "UI_SC_Base_PreserveRackUnloaded",
    preserve_oven_unloaded = "UI_SC_Base_PreserveOvenUnloaded",
    preserve_oven_hot = "UI_SC_Base_PreserveOvenHot",
    preserve_needs_review = "UI_SC_Base_PreserveReview",
    preserve_destination_missing = "UI_SC_Base_PreserveDestinationMissing",
    preserve_rack_unavailable = "UI_SC_Base_PreserveRackUnavailable",
    preserve_rack_limit = "UI_SC_Base_PreserveRackLimit",
    preserve_rack_unmarked = "UI_SC_Base_PreserveRackUnmarked",
    preserve_rack_in_use = "UI_SC_Base_PreserveRackBusy",
    preserve_rack_unreachable = "UI_SC_Base_PreserveRackUnavailable",
    preserve_supplies_changed = "UI_SC_Base_PreserveSuppliesChanged",
    preserve_supplies_return_blocked = "UI_SC_Base_PreserveSupplyReturn",
    preserve_transfer_blocked = "UI_SC_Base_PreserveTransferBlocked",
    preserve_work_unavailable = "UI_SC_Base_PreserveCheckStation",
    preserve_oven_no_power = "UI_SC_Base_PreserveOvenUnavailable",
    preserve_oven_changed = "UI_SC_Base_PreserveCheckStation",
    preserve_jar_recipe_unknown = "UI_SC_Base_PreserveRecipeUnknown",
    preserve_jar_recipe_unavailable = "UI_SC_Base_PreserveCheckStation",
    preserve_jar_missing_knife = "UI_SC_Base_PreserveMissingKnife",
    preserve_jar_missing_jar = "UI_SC_Base_PreserveMissingJar",
    preserve_jar_missing_lid = "UI_SC_Base_PreserveMissingLid",
    preserve_jar_missing_produce = "UI_SC_Base_PreserveSuppliesMissing",
    preserve_jar_missing_vinegar = "UI_SC_Base_PreserveMissingVinegar",
    preserve_jar_missing_salt = "UI_SC_Base_PreserveMissingSalt",
    preserve_jar_missing_water = "UI_SC_Base_PreserveMissingWater",
    preserve_jar_native_requirements = "UI_SC_Base_PreserveSuppliesChanged",
    preserve_jar_inputs_changed = "UI_SC_Base_PreserveSuppliesChanged",
}

local PRESERVE_PHASES = {
    gather = "UI_SC_Base_PreserveGather",
    load = "UI_SC_Base_PreserveLoad",
    starting = "UI_SC_Base_PreserveLoad",
    heat_load = "UI_SC_Base_PreserveHeatLoad",
    jarring = "UI_SC_Base_PreserveJarring",
    drying = "UI_SC_Base_PreserveDrying",
    heating = "UI_SC_Base_PreserveHeating",
    ready = "UI_SC_Base_PreserveReady",
    deliver = "UI_SC_Base_PreserveDeliver",
    review = "UI_SC_Base_PreserveReview",
}

-- Terminal advice requests known sentences only. General menu feedback keeps
-- its existing fallback; internal reason codes remain available in logs.
function UI.baseFailureReason(reason, knownOnly)
    if PRESERVE_REASONS[reason] then return UI.text(PRESERVE_REASONS[reason]) end
    if SC.ActionFeedback then
        local feedback = SC.ActionFeedback.reason(reason)
        if feedback.known then return SC.ActionFeedback.describe(feedback) end
    end
    if type(reason) ~= "string" then return not knownOnly and UI.humanize(tostring(reason)) or nil end
    local homeReason = string.gsub(reason, "^group_prevalidation:", "")
    if string.sub(homeReason, 1, 5) == "home_" and SC.HomeTrip and SC.HomeTrip.reasonText then
        return SC.HomeTrip.reasonText(homeReason, nil, knownOnly)
    end
    local cookReasons = {
        chef_cooker_outside_camp = "UI_SC_Base_CookOutside",
        chef_cooker_unsafe = "UI_SC_Base_CookUnsafe",
        chef_cook_ground_occupied = "UI_SC_Base_CookGround",
        chef_cooker_not_ground_level = "UI_SC_Base_CookGroundLevel",
        chef_fire_shutdown_pending = "UI_SC_Base_CookShutdownPending",
        chef_oven_shutdown_pending = "UI_SC_Base_OvenShutdownPending",
        chef_cook_clearance = "UI_SC_Base_CookClearance",
        chef_cook_clearance_unloaded = "UI_SC_Base_CookUnloaded",
        chef_cook_spot_unloaded = "UI_SC_Base_CookUnloaded",
        chef_cook_spot_has_other_fire = "UI_SC_Base_CookAlreadyBuilt",
        chef_cook_site_unavailable = "UI_SC_Base_CookSiteUnavailable",
        chef_fire_stones_missing = "UI_SC_Base_CookStones",
        chef_fire_fuel_missing = "UI_SC_Base_CookFuel",
        chef_fire_ignition_missing = "UI_SC_Base_CookIgnition",
        chef_propane_needed = "UI_SC_Base_CookPropane",
        chef_outdoor_night = "UI_SC_Base_CookNight",
        chef_outdoor_rain = "UI_SC_Base_CookRain",
        chef_fire_recovery_required = "UI_SC_Base_CookRecovery",
        chef_hot_cook_recovery_pending = "UI_SC_Base_CookFinishHeat",
        base_abandon_worker_busy = "UI_SC_Base_Reason_work_stopping",
        base_abandon_worker_unavailable = "UI_SC_Base_AbandonWorkerAway",
    }
    if cookReasons[reason] then return UI.text(cookReasons[reason]) end
    local workReasons = {
        floor_pickup_animation_replaced = "work_pickup_interrupted",
        haul_scan_changed = "work_storage_changed",
        floor_pickup_animation_failed = "work_pickup_interrupted",
        floor_pickup_animation_rejected = "work_pickup_interrupted",
        loot_animation_replaced = "work_pickup_interrupted",
        floor_pickup_cancel_pending = "work_stopping",
        floor_pickup_unverified = "work_item_unconfirmed",
        floor_deposit_unverified = "work_item_unconfirmed",
        floor_return_unverified = "work_item_unconfirmed",
        floor_trash_drop_unverified = "work_item_unconfirmed",
        floor_cargo_owner_unknown = "work_item_unconfirmed",
        floor_cargo_unaccounted = "work_item_unconfirmed",
        floor_marker_clear_failed = "work_item_unconfirmed",
        floor_storage_full = "work_storage_full",
        destination_full = "work_storage_full",
        haul_destinations_full = "work_storage_full",
        floor_storage_missing = "work_storage_missing",
        floor_storage_unavailable = "work_storage_unavailable",
        base_storage_unloaded = "work_storage_unavailable",
        base_storage_changed = "work_storage_unavailable",
        storage_access_unavailable = "work_storage_unavailable",
        source_storage_locked = "work_storage_locked",
        destination_storage_locked = "work_storage_locked",
        source_item_rejected = "work_storage_cannot_remove_item",
        storage_compartment_marked = "storage_compartment_marked",
        storage_compartment_unavailable = "storage_compartment_unavailable",
        base_storage_withdrawals_disabled = "work_supplies_unavailable",
        floor_trash_pile_missing = "work_trash_missing",
        floor_trash_pile_unavailable = "work_trash_unavailable",
        floor_worker_full = "work_carry_full",
        floor_item_too_heavy = "work_item_heavy",
        floor_zone_missing = "work_sorting_area_missing",
        floor_source_unloaded = "work_source_unloaded",
        floor_source_changed = "work_item_moved",
        floor_cargo_absent = "work_item_moved",
        floor_cargo_other_worker = "work_item_claimed",
        floor_item_claim_failed = "work_item_claimed",
        floor_worker_unavailable = "work_worker_unavailable",
        floor_worker_missing = "work_worker_unavailable",
        floor_worker_gone = "work_worker_unavailable",
        floor_approach_failed = "work_path_blocked",
        path_blocked = "work_path_blocked",
        work_side_blocked = "work_side_blocked",
        work_side_busy = "work_side_busy",
        cleaning_supplies_scanning = "cleaning_searching",
        cleaning_preparing_mixture = "cleaning_preparing",
        cleaning_using_mixture = "cleaning_using_mixture",
        cleaning_tool_missing = "cleaning_tool_missing",
        cleaning_cleaner_missing = "cleaning_cleaner_missing",
        cleaning_water_or_bucket_missing = "cleaning_water_or_bucket_missing",
        cleaning_water_source_changed = "cleaning_water_missing",
        cleaning_water_unreachable = "work_path_blocked",
        cleaning_supply_changed = "work_item_moved",
        cleaning_carry_capacity_low = "work_carry_full",
        cleaning_mixture_changed = "cleaning_mixture_changed",
        cleaning_mixture_transfer_unverified = "cleaning_mixture_uncertain",
        movement_rejected = "work_path_blocked",
        missing_tool = "work_tool_missing",
        missing_supply = "work_supplies_missing",
        missing_build_supply = "work_supplies_missing",
        missing_planks = "work_supplies_missing",
        unsafe_area = "work_unsafe",
    }
    local workKey = workReasons[reason:match("^([^:]+)")]
    if workKey then return UI.text("UI_SC_Base_Reason_" .. workKey) end
    if reason == "sort_cargo_uses_storage" or reason == "work_order_uses_storage"
        or reason == "work_receipt_uses_storage" or reason == "farm_receipt_uses_storage"
        or reason == "production_order_uses_storage" then
        return UI.text("UI_SC_Base_Reason_storage_in_use")
    end
    local known = {
        room_unavailable = true,
        room_out_of_reach = true,
        room_manual_overlap = true,
        zone_limit = true,
        last_base_area = true,
        base_area_in_use = true,
        work_order_uses_zone = true,
        production_order_uses_zone = true,
        player_build_in_progress = true,
        farm_recovery_pending = true,
        base_missing = true,
        base_abandon_cancel_failed = true,
        farm_release_failed = true,
        farm_action_stop_failed = true,
        build_action_cancel_failed = true,
        base_work_cancel_unavailable = true,
        production_interrupt_failed = true,
        service_cab_reserved = true,
        car_identity_unavailable = true,
        car_out_of_camp_reach = true,
        car_moving = true,
        car_engine_on = true,
        car_fuel_tank_missing = true,
        car_tank_full = true,
        base_gasoline_missing = true,
        car_occupied = true,
        parking_footprint_outside_area = true,
        parking_exit_blocked = true,
        door_inaccessible = true,
        road_access_blocked = true,
        road_access_vehicle_blocked = true,
        tires_at_rated_pressure = true,
        car_clean = true,
        base_tire_pump_missing = true,
        base_wash_water_missing = true,
        generator_missing = true,
        generator_outside_base = true,
        generator_identity_unavailable = true,
        generator_fuel_unavailable = true,
        generator_full = true,
        actor_or_car_missing = true,
        not_recruited = true,
        driving_bridge_unavailable = true,
        car_too_far = true,
        player_in_car = true,
        car_has_player = true,
        car_is_moving = true,
        driver_seat_occupied = true,
        driver_impaired = true,
        car_not_driveable = true,
        car_has_no_fuel = true,
        car_needs_key_or_hotwire = true,
        one_follow_car_at_a_time = true,
        road_blocked = true,
        engine_failed = true,
        trail_out_of_range = true,
        route_rejected = true,
        follow_car_out_of_reach = true,
        follow_car_parking_unreachable = true,
        no_safe_exit = true,
        barricade_target_unloaded = true,
        barricade_target_gone = true,
        camp_job_target_gone = true,
        farm_water_plot_unreachable = true,
        forager_storage_visual_unverified = true,
        trap_craft_receipt_unavailable = true,
        fire_spread = true,
    }
    if known[reason] then return UI.text("UI_SC_Base_Reason_" .. reason) end
    return not knownOnly and (SC.ActionFeedback and SC.ActionFeedback.describe(SC.ActionFeedback.reason(reason))
        or UI.text("UI_SC_Feedback_unknown_cause")) or nil
end

function UI.baseJobBlocker(job, zones)
    local reason = job.blocker or "blocked"
    if reason == "log_yard_rope_missing" or reason == "cleaning_carry_capacity_low"
        or reason == "floor_storage_unavailable" then
        return UI.text("UI_SC_Base_Reason_" .. reason)
    end
    if reason == "farm_water_plot_unreachable" and type(job.target) == "table" then
        local target = job.target
        for _, zone in ipairs(zones or {}) do
            if zone.id == target.zoneId and type(target.x) == "number"
                and type(target.y) == "number" then
                return UI.text("UI_SC_Base_WaterPlotBlocked", zone.name,
                    target.x - zone.x1, target.y - zone.y1)
            end
        end
    end
    if job.parked and job.effectUncertain then
        return UI.baseFailureReason(reason, true) or UI.text("UI_SC_Base_Reason_work_effect_uncertain")
    end
    return UI.baseFailureReason(reason)
end

function UI.fontHeight(font, override)
    local explicit = tonumber(override)
    if explicit then
        return math.max(1, math.floor(explicit + 0.5))
    end
    local manager = getTextManager and getTextManager() or nil
    local height = manager and safeMethod(manager, "getFontHeight", font or UIFont.Small) or nil
    return math.max(1, math.floor((tonumber(height) or 14) + 0.5))
end

function UI.textWidth(font, value)
    local manager = getTextManager and getTextManager() or nil
    local width = manager and safeMethod(manager, "MeasureStringX", font or UIFont.Small, tostring(value or "")) or nil
    return tonumber(width) or (string.len(tostring(value or "")) * 8)
end

function UI.layoutMetrics(fontHeightOverride)
    local fontHeight = UI.fontHeight(UIFont.Small, fontHeightOverride)
    local lineHeight = fontHeight + 4
    local buttonHeight = math.max(26, fontHeight + 12)
    return {
        fontHeight = fontHeight,
        lineHeight = lineHeight,
        infoLineHeight = fontHeight + 5,
        sectionHeight = fontHeight + 10,
        buttonHeight = buttonHeight,
        tabHeight = buttonHeight,
        headerHeight = math.max(36, buttonHeight + 10),
        rosterItemHeight = (lineHeight * 4) + 10,
    }
end

local function unknownValue()
    return UI.text("UI_SC_Value_Unknown")
end

function UI.stateText(value)
    local registry = SC.OrderRegistry
    if registry and registry.addonOrderLabel then
        local label = registry.addonOrderLabel(value)
        if label then return label end
    end
    return Format.stateText(value, UI.text)
end

function UI.booleanText(value)
    return Format.booleanText(value, UI.text)
end

function UI.humanize(value)
    return Format.humanize(value)
end

local function playerForUI()
    if type(getSpecificPlayer) == "function" then
        local player = getSpecificPlayer(0)
        if player ~= nil then return player end
    end
    if getPlayer then
        return getPlayer()
    end
    return nil
end

function UI.toggleWatch(player)
    local view = SC.ViewControl
    if not view or type(view.watch) ~= "function"
        or type(view.stopWatching) ~= "function"
        or type(view.status) ~= "function" then return false, "watch_unavailable" end
    local subject = player or playerForUI()
    local status = view.status()
    if status and status.watching == true then
        local stopped, reason = view.stopWatching()
        if stopped and subject then
            safeMethod(subject, "setHaloNote", UI.text("UI_SC_Watch_Stopped"))
        end
        return stopped, reason
    end
    local row = UI.instance and UI.instance.selectedRow or nil
    if not row or not row.actor then
        if subject then
            safeMethod(subject, "setHaloNote", UI.text("UI_SC_Watch_NoSelection"))
        end
        return false, "no_selection"
    end
    local watched, reason = view.watch(row.id, row.actor)
    if subject then
        safeMethod(subject, "setHaloNote", watched == true
            and UI.text("UI_SC_Watch_Started", row.name)
            or UI.text("UI_SC_Watch_Failed", tostring(reason or "unavailable")))
    end
    return watched, reason
end

local function configuredOpacity(multiplier, minimum, maximum)
    local configured = SC.Config and type(SC.Config.get) == "function"
        and SC.Config.get("uiPanelOpacity")
    local value = configured * (tonumber(multiplier) or 1)
    return math.max(tonumber(minimum) or 0.12, math.min(tonumber(maximum) or 0.92, value))
end

local function makeButtonTranslucent(button)
    if not button then return end
    button.backgroundColor = { r = 0.035, g = 0.04, b = 0.035,
        a = configuredOpacity(0.88, 0.22, 0.78) }
    button.backgroundColorMouseOver = { r = 0.28, g = 0.30, b = 0.25,
        a = configuredOpacity(1.18, 0.48, 0.9) }
end
UI.makeButtonTranslucent = makeButtonTranslucent

local signatureExcludedFields = {
    actor = true,
    distance = true,
    tooltip = true,
    ageMs = true,
    phaseAgeMs = true,
    remainingMs = true,
    retryRemainingMs = true,
    retryAt = true,
    failedAt = true,
    at = true,
}

local function stableSignatureValue(value, depth, budget, seen)
    local valueType = type(value)
    if valueType == "nil" then return "nil" end
    if valueType == "boolean" or valueType == "string" then return tostring(value) end
    if valueType == "number" then return string.format("%.2f", value) end
    if valueType ~= "table" or depth <= 0 or budget.count <= 0 then
        return valueType
    end
    if seen[value] then return "cycle" end
    seen[value] = true
    local keys = {}
    for key, _ in pairs(value) do
        if (type(key) == "string" or type(key) == "number")
            and not signatureExcludedFields[key] then
            keys[#keys + 1] = key
        end
    end
    table.sort(keys, function(left, right) return tostring(left) < tostring(right) end)
    local parts = {}
    for _, key in ipairs(keys) do
        if budget.count <= 0 then break end
        budget.count = budget.count - 1
        parts[#parts + 1] = tostring(key) .. "="
            .. stableSignatureValue(value[key], depth - 1, budget, seen)
    end
    seen[value] = nil
    return "{" .. table.concat(parts, ",") .. "}"
end

local function detailRowSignature(row)
    if type(row) ~= "table" then return "none" end
    local distance = tonumber(row.distance)
    local distanceBand = distance == nil and "unknown"
        or (distance <= 4 and "touch"
            or (distance <= 16 and "conversation" or "far"))
    return distanceBand .. ":"
        .. stableSignatureValue(row, 4, { count = 160 }, {})
end

local function blockedReturn()
    local service = SC.Persistence
    return service and type(service.hasBlockedPatient) == "function" and service.hasBlockedPatient() == true
end

-- The common live panels have a stable control tree. Health, distance, action
-- text and selector values must not tear that tree down (especially while a
-- combo is open); only branches that add/remove controls are structural.
local function detailStructureSignature(row, tab)
    if tab=="support" and SC.Guidance then return "support:"..SC.Guidance.signature() end
    if tab == "expeditions" then
        return SC.UIExpeditions.viewStructureSignature()
            .. (SC.UIHomeTrip and (":" .. SC.UIHomeTrip.viewStructureSignature()) or "")
    end
    if (tab == "groups" or tab == "orders" or tab == "base") and SC.UIHomeTrip then
        return detailRowSignature(row) .. ":" .. SC.UIHomeTrip.viewStructureSignature()
            .. (tab == "groups" and (":" .. tostring(UI.homeTripOwnsSquadRow(row))) or "")
    end
    if tab == "talk" then
        local conversation = row and SC.Interaction.state(row.id) or nil
        return stableSignatureValue({
            id = row and row.id or nil,
            name = row and row.name or nil,
            activity = row and row.activity or nil,
            need = row and row.currentNeed or nil,
            relationship = row and row.relationshipTier or nil,
            recruited = row and row.recruited == true,
            serial = conversation and conversation.serial or 0,
            social = SC.UISocial and SC.UISocial.signature(row) or "",
        }, 2, { count = 24 }, {})
    end
    if tab == "status" then
        local actionFailure = UI.actionFailureText(row and row.actionSummary or nil)
        return stableSignatureValue({
            row = row ~= nil,
            returnBlocked = blockedReturn(),
            guidance = SC.Guidance and SC.Guidance.signature() or "",
            attention = SC.UIAttention and SC.UIAttention.signature() or "",
            recentProblems = UI._recentProblems == true,
            recentProblemsLocale = UI._recentProblems and SC.AddonText and SC.AddonText.localeToken() or nil,
            recentFailure = UI._recentProblems and row and row.actionSummary
                and row.actionSummary.lastFailure and row.actionSummary.lastFailure.at or nil,
            recruit = row ~= nil and row.recruited ~= true,
            request = row and type(row.pendingRequest) == "table"
                and row.pendingRequest.kind or nil,
            actionFailure = actionFailure ~= nil,
            grief = row and type(row.grief) == "table" or false,
            expectation = row and row.currentExpectation ~= nil or false,
            episode = row and row.activeEpisode ~= nil or false,
        }, 3, { count = 32 }, {})
    end
    if tab == "orders" then return row and "orders:row" or "orders:none" end
    if tab == "base" then
        -- The base page uses this resident's identity and duty order, not live
        -- health/hunger/activity. Base-wide state has its own signature below.
        return stableSignatureValue({
            id = row and row.id or nil,
            name = row and row.name or nil,
            order = row and row.order or nil,
        }, 2, { count = 8 }, {})
    end
    if tab == "loadout" then
        local vehicle = row and row.vehicleStatus or nil
        return stableSignatureValue({
            row = row ~= nil,
            vehicle = type(vehicle) == "table",
            status = type(vehicle) == "table" and vehicle.status or nil,
            capacityWait = type(vehicle) == "table" and vehicle.capacityWait == true,
            canExit = type(vehicle) == "table" and vehicle.status == "in_vehicle"
                and vehicle.canExitNow == true,
        }, 3, { count = 32 }, {})
    end
    return detailRowSignature(row)
end

local function factionDetailSignature()
    if not SC.Factions or type(SC.Factions.list) ~= "function" then return "factions:none" end
    local rows = {}
    for _, group in ipairs(SC.Factions.list(false)) do
        local summary = SC.Factions.summary(group.id)
        if SC.Trade and type(SC.Trade.canOpen) == "function" then
            local canOpen, reason = SC.Trade.canOpen(group.id, playerForUI())
            summary.tradeAccess = canOpen == true and "open" or tostring(reason)
        end
        rows[#rows + 1] = summary
    end
    local worldVersion = SC.FactionWorld and type(SC.FactionWorld.version) == "function"
        and SC.FactionWorld.version() or 0
    return "factions:" .. stableSignatureValue(rows, 6, { count = 640 }, {})
        .. ":world:" .. tostring(worldVersion)
end

local function baseDetailSignature()
    if not SC.BaseLife or type(SC.BaseLife.summary) ~= "function" then return "base:none" end
    local summary = SC.BaseLife.summary()
    local operations = summary.operations or {}
    -- Countdown text changes by the displayed minute, rather than rebuilding
    -- the scrolling page for every millisecond in the summary's retry clock.
    local jobRetries = {}
    for _, job in ipairs(summary.rows or {}) do
        if job.state == "blocked" and job.autoRetry == true then
            jobRetries[#jobRetries + 1] = { id = job.id, text = UI.baseJobRetryText(job) }
        end
    end
    local disposalOrders = {}
    for index, order in ipairs(summary.productionOrders or {}) do
        if index > 6 then break end
        if order.operation == "collect_bodies" then
            disposalOrders[index] = { id = order.id, zoneId = order.zoneId }
        end
    end
    local visuals = SC.BaseVisuals and type(SC.BaseVisuals.status) == "function"
        and SC.BaseVisuals.status() or {}
    local crises = SC.InfectionCrisis and type(SC.InfectionCrisis.summary) == "function"
        and SC.InfectionCrisis.summary() or { rows = {} }
    local crisisSignatures = {}
    for _, crisis in ipairs(crises.rows or {}) do
        -- Match the visible percentage and action gates, not fractional health
        -- changes or history. A separate budget keeps a busy base from hiding
        -- a crisis change behind its other controls' signature limit.
        crisisSignatures[#crisisSignatures + 1] = stableSignatureValue({
            id = crisis.id, subjectId = crisis.subjectId, subjectName = crisis.subjectName,
            subjectIsPlayer = crisis.subjectIsPlayer, phase = crisis.phase,
            strategy = crisis.strategy, outcome = crisis.outcome,
            infectionLevel = math.floor(tonumber(crisis.infectionLevel) or 0),
            finalAuthorized = crisis.finalAuthorized, knownToViewer = crisis.knownToViewer,
            restriction = crisis.restriction,
            decisionRevision = crisis.decisionRevision, stage = crisis.stage,
            pendingReason = crisis.pendingReason, canRetry = crisis.canRetry,
            canAuthorize = crisis.canAuthorize, canOfferBleach = crisis.canOfferBleach,
        }, 2, { count = 24 }, {})
    end
    local locale = SC.AddonText and SC.AddonText.localeToken()
    return "base:" .. (locale and locale .. ":" or "") .. stableSignatureValue({
        configured = summary.configured, name = summary.name, zones = summary.zones,
        storages = summary.storages, residents = summary.residents, duty = summary.duty,
        jobs = summary.jobs, rows = summary.rows, zoneRows = summary.zoneRows,
        jobRetries = jobRetries,
        storageRows = summary.storageRows, maintenanceRows = summary.maintenanceRows,
        residentRows = summary.residentRows,
        chickenBlocker = summary.farm and summary.farm.chickenBlocker,
        operations = {
            readiness = operations.readiness, stock = operations.stock, craftStock = operations.craftStock,
            alerts = operations.alerts, policies = operations.policies,
            activeGuard = operations.activeGuard,
            unloadedStores = operations.unloadedStores,
        },
        visuals = visuals,
        baseWatch = SC.BaseWatch and SC.BaseWatch.describe
            and SC.BaseWatch.describe() or nil,
    }, 6, { count = 480 }, {}) .. ":crises:" .. table.concat(crisisSignatures, ";")
        .. ":disposal:" .. stableSignatureValue(disposalOrders, 3, { count = 32 }, {})
end

function UI.getSettings()
    local player = playerForUI()
    local modData = player and safeMethod(player, "getModData") or nil
    if type(modData) == "table" then
        if type(modData[UI.SETTINGS_KEY]) ~= "table" then
            modData[UI.SETTINGS_KEY] = {}
        end
        if modData[UI.SETTINGS_KEY].showNicknames == nil then
            modData[UI.SETTINGS_KEY].showNicknames = true
        end
        return modData[UI.SETTINGS_KEY]
    end
    UI._sessionSettings = UI._sessionSettings or {}
    if UI._sessionSettings.showNicknames == nil then
        UI._sessionSettings.showNicknames = true
    end
    return UI._sessionSettings
end

local function actorAndId(entry)
    local actor = entry
    local id = nil
    if type(entry) == "table" then
        actor = entry.actor or entry.javaObject or entry
        id = entry.id or entry.companionId
    end
    if not id and actor then
        local modData = safeMethod(actor, "getModData")
        if type(modData) == "table" then
            id = modData.SC_Id
        end
    end
    return actor, id
end

local function actorName(actor)
    local descriptor = safeMethod(actor, "getDescriptor")
    local forename = descriptor and safeMethod(descriptor, "getForename") or nil
    local surname = descriptor and safeMethod(descriptor, "getSurname") or nil
    if forename and surname and surname ~= "" then
        return tostring(forename) .. " " .. tostring(surname)
    end
    if forename and forename ~= "" then
        return tostring(forename)
    end
    local fullName = safeMethod(actor, "getFullName")
    if fullName and fullName ~= "" then
        return tostring(fullName)
    end
    return UI.text("UI_SC_Value_UnknownCompanion")
end

function UI.displayName(entry, fallback, showNicknames)
    if not SC.Names or type(SC.Names.displayName) ~= "function" then
        return fallback
    end
    local actor, id = actorAndId(entry)
    return SC.CompanionView.displayName(entry, actor, id, fallback, showNicknames, UI.getSettings)
end

function UI.describeSnapshotEntry(entry, player, public)
    local primary = playerForUI()
    local data = primary and safeMethod(primary, "getModData") or nil
    local settings = UI._sessionSettings
    if type(data) == "table" then settings = data[UI.SETTINGS_KEY] end
    local showNicknames = type(settings) ~= "table" or settings.showNicknames ~= false
    return UI.describeEntry(entry, player or primary, showNicknames, public), showNicknames
end

function UI.setShowNicknames(enabled)
    UI.getSettings().showNicknames = enabled == true
    if Bridge and type(Bridge.invalidateNearbyInventoryLabels) == "function" then
        Bridge.invalidateNearbyInventoryLabels()
    end
    if type(UI.refresh) == "function" then UI.refresh() end
    return UI.getSettings().showNicknames
end

local function actorHealth(actor)
    local bodyDamage = safeMethod(actor, "getBodyDamage")
    return bodyDamage and safeMethod(bodyDamage, "getHealth") or nil
end

local function actorDistance(actor, player)
    if not actor or not player then
        return nil
    end
    return safeMethod(player, "DistTo", actor)
end

local function copySummary(row, summary)
    if type(summary) ~= "table" then
        return
    end
    row.id = summary.id or summary.companionId or row.id
    row.actor = summary.actor or row.actor
    row.name = summary.name or summary.fullName or row.name
    row.health = summary.health or row.health
    if summary.hunger ~= nil then row.hunger = summary.hunger end
    if summary.thirst ~= nil then row.thirst = summary.thirst end
    if summary.endurance ~= nil then row.endurance = summary.endurance end
    if summary.fatigue ~= nil then row.fatigue = summary.fatigue end
    row.distance = summary.distance or row.distance
    row.order = summary.order or row.order
    row.activity = summary.activity or row.activity
    row.actionSummary = summary.actionSummary or row.actionSummary
    row.intent = summary.intent or row.intent
    row.combatPlan = summary.combatPlan
    row.combatDoctrine = summary.combatDoctrine or summary.combat_doctrine or row.combatDoctrine
    row.combatStance = summary.combatStance or summary.combatMode
        or summary.combat_mode or row.combatStance
    if summary.holdFire ~= nil then row.holdFire = summary.holdFire end
    if summary.followFanOut ~= nil then row.followFanOut = summary.followFanOut end
    row.weaponPriority = summary.weaponPriority or summary.weapon_priority or row.weaponPriority
    row.equippedWeapon = summary.equippedWeapon or summary.equipped_weapon or row.equippedWeapon
    row.followDistance = summary.followDistance or summary.follow_distance
    row.moveMode = summary.moveMode or summary.move_mode or row.moveMode
    if summary.scavenge ~= nil then row.scavenge = summary.scavenge end
    row.scavengeStatus = summary.scavengeStatus
    if summary.allowOverload ~= nil then row.allowOverload = summary.allowOverload end
    if summary.rideWithPlayer ~= nil then row.rideWithPlayer = summary.rideWithPlayer end
    row.vehicleStatus = summary.vehicleStatus
    row.workMode = summary.workMode or summary.work_mode or row.workMode
    if summary.group ~= nil then row.group = summary.group end
    row.knox = summary.knox or summary.knoxStatus or summary.knox_status or row.knox
    if summary.alive ~= nil then row.alive = summary.alive end
    if summary.available ~= nil then row.available = summary.available end
    row.wounds = summary.wounds or row.wounds
    row.supplies = summary.supplies or row.supplies
    if summary.loadWeight ~= nil then row.loadWeight = summary.loadWeight end
    if summary.loadCapacity ~= nil then row.loadCapacity = summary.loadCapacity end
    if summary.loadRatio ~= nil then row.loadRatio = summary.loadRatio end
    row.loadRole = summary.loadRole or row.loadRole
    local supplyAmmunition = type(summary.supplies) == "table" and summary.supplies.ammunition or nil
    row.ammunition = summary.ammunition or summary.ammo or supplyAmmunition or row.ammunition
    row.personality = summary.personality or row.personality
    row.profession = summary.profession or row.profession
    row.aptitude = summary.aptitude or row.aptitude
    row.backgroundLabel = summary.backgroundLabel or row.backgroundLabel
    row.relationshipProgress = summary.relationshipProgress or row.relationshipProgress
    row.relationshipReasons = summary.relationshipReasons or row.relationshipReasons
    row.helpFoodMultiplier = summary.helpFoodMultiplier
    row.helpWaterMultiplier = summary.helpWaterMultiplier
    if summary.trust ~= nil then row.trust = summary.trust end
    if summary.bond ~= nil then row.bond = summary.bond end
    if summary.morale ~= nil then row.morale = summary.morale end
    if summary.stress ~= nil then row.stress = summary.stress end
    row.stressResponse = summary.stressResponse or row.stressResponse
    row.stressResponseLabel = summary.stressResponseLabel or row.stressResponseLabel
    row.joyResponse = summary.joyResponse or row.joyResponse
    row.joyResponseLabel = summary.joyResponseLabel or row.joyResponseLabel
    if summary.boredom ~= nil then row.boredom = summary.boredom end
    row.topThoughts = summary.topThoughts or row.topThoughts
    row.currentExpectation = summary.currentExpectation
    row.activeEpisode = summary.activeEpisode
    row.inspiration = summary.inspiration
    row.pendingRequest = summary.pendingRequest
    row.relationshipTier = summary.relationshipTier or row.relationshipTier
    row.mood = summary.mood or row.mood
    row.currentNeed = summary.currentNeed or row.currentNeed
    row.recentMemory = summary.recentMemory or row.recentMemory
    row.background = summary.background or row.background
    row.personalityProfile = summary.personalityProfile or row.personalityProfile
    row.objectives = summary.objectives or row.objectives
    row.possessions = summary.possessions or row.possessions
    row.journal = summary.journal or row.journal
    if summary.timeTogetherHours ~= nil then row.timeTogetherHours = summary.timeTogetherHours end
    if summary.recruited ~= nil then row.recruited = summary.recruited end
    if summary.factionMember ~= nil then row.factionMember = summary.factionMember end
    row.factionId = summary.factionId or row.factionId
    row.factionRole = summary.factionRole or row.factionRole
    row.factionStanding = summary.factionStanding or row.factionStanding
end

-- Active travel and an exact unfinished home handover own this Squad row.
function UI.homeTripOwnsSquadRow(row)
    if type(row) ~= "table" or not row.id then return false end
    if SC.HomeTrip and SC.HomeTrip.isMemberId and SC.HomeTrip.isMemberId(row.id) then return true end
    local expedition = SC.Expedition
    return expedition and expedition.pendingHomeMember
        and expedition.pendingHomeMember(row.id) == true or false
end

-- A home trip's joined second view is an observation of its exact leader.
-- This only controls roster facts; direct-order authority stays in canRecall.
function UI.homeTripViewObserves(actor, id, player)
    local home = SC.HomeTrip
    local active = home and home.current and home.current()
    return actor ~= nil and active ~= nil and active.leader ~= nil
        and active.leader.id == id and active.leader.actor == actor
        and SC.ViewSession and SC.ViewSession.owner and SC.ViewSession.owner() == "expedition"
        and type(getSpecificPlayer) == "function" and getSpecificPlayer(0) == player
        and getSpecificPlayer(1) == actor or false
end

function UI.projectExpeditionRow(row, player, showNicknames)
    local expedition = SC.Expedition
    if type(row) ~= "table" or expedition == nil
        or type(expedition.isMemberId) ~= "function"
        or not expedition.isMemberId(row.id) then return row end
    row.expeditionMember = true
    local home = SC.HomeTrip and SC.HomeTrip.isMemberId and SC.HomeTrip.isMemberId(row.id)
    local homeView = home and SC.HomeTrip.describe and SC.HomeTrip.describe(player)
    local seenInView = home and UI.homeTripViewObserves(row.actor, row.id, player)
    if row.actor ~= nil
        and (seenInView or type(expedition.playerCanObserve) == "function"
            and expedition.playerCanObserve(row.actor, player)) then
        row.order = home and "UI_SC_HomeTrip_GoingHome" or "expedition"
        if home then row.activity = SC.UIHomeTrip and SC.UIHomeTrip.rosterActivity
            and SC.UIHomeTrip.rosterActivity(homeView) or "UI_SC_HomeTrip_Walking" end
        return row
    end
    local name = type(expedition.memberName) == "function"
        and expedition.memberName(row.id) or row.name
    return {
        id = row.id,
        name = UI.displayName(row, name, showNicknames) or UI.text("UI_SC_Value_UnknownCompanion"),
        group = row.group, recruited = true, available = false,
        order = home and "UI_SC_HomeTrip_GoingHome" or "expedition",
        activity = home and homeView and homeView.observed
            and (seenInView and "UI_SC_HomeTrip_Walking" or "UI_SC_HomeTrip_WithGroup") or "away",
        expeditionAway = true, expeditionMember = true,
    }
end

function UI.describeEntry(entry, player, showNicknames, public)
    local performance = not public and SC.Performance or nil
    local started = performance and type(performance.preciseNowMs) == "function"
        and performance.preciseNowMs() or nil
    local actor, id = actorAndId(entry)
    local expedition = SC.Expedition
    if id and expedition and type(expedition.isMemberId) == "function"
        and expedition.isMemberId(id)
        and (actor == nil
            or not UI.homeTripViewObserves(actor, id, player)
                and (type(expedition.playerCanObserve) ~= "function"
                    or not expedition.playerCanObserve(actor, player))) then
        return UI.projectExpeditionRow({ id = id,
            group = type(entry) == "table" and entry.group or nil,
        }, player, showNicknames)
    end
    local row = {
        actor = actor,
        id = id,
        name = actorName(actor),
        health = actorHealth(actor),
        distance = actorDistance(actor, player),
        order = nil,
        activity = nil,
        alive = true,
    }
    if id and SC.Commands and type(SC.Commands.describe) == "function" then
        local ok, summary = pcall(SC.Commands.describe, id, player, public)
        if ok then
            copySummary(row, summary)
        end
    end
    if type(entry) == "table" then
        copySummary(row, entry)
    end
    row.name = UI.displayName(entry, row.name, showNicknames)
    row.name = row.name or UI.text("UI_SC_Value_UnknownCompanion")
    row.id = row.id or ""
    if started and type(performance.record) == "function" then
        performance.record("ui.describe-entry", nil,
            math.max(0, performance.preciseNowMs() - started))
    end
    return UI.projectExpeditionRow(row, player, showNicknames)
end

local function numericText(value, decimals)
    return Format.numberText(value, decimals, UI.text)
end

function UI.summaryText(value)
    return Format.summaryText(value, UI.text)
end

function UI.formatWounds(value)
    return Format.formatWounds(value, UI.text)
end

function UI.formatSupplies(value)
    return Format.formatSupplies(value, UI.text)
end

function UI.formatAmmunition(value)
    return Format.formatAmmunition(value, UI.text)
end

function UI.formatKnox(value)
    return Format.formatKnox(value, UI.text)
end

function UI.healthText(value)
    value = tonumber(value)
    if value == nil or value ~= value or value == math.huge or value == -math.huge then
        return UI.text("UI_SC_Value_Unknown")
    end
    return UI.text("UI_SC_Value_Health", numericText(value, 0))
end

function UI.statPercentText(value)
    value = tonumber(value)
    if value == nil or value ~= value or value == math.huge or value == -math.huge then
        return UI.text("UI_SC_Value_Unknown")
    end
    return numericText(math.max(0, math.min(1, value)) * 100, 0) .. "%"
end

function UI.distanceText(value)
    value = tonumber(value)
    if value == nil or value ~= value or value == math.huge or value == -math.huge then
        return UI.text("UI_SC_Value_Unknown")
    end
    return UI.text("UI_SC_Value_Distance", numericText(value, 1))
end

local function actionTitle(action)
    local stable = SC.StableValue
    if action.action == "api_work_steps" or stable and stable.isAddonKind and stable.isAddonKind(action.action) then
        local label = action.targetLabelKey and SC.AddonText
            and SC.AddonText.resolve({ translate = action.targetLabelKey }, 48) or action.targetLabel
        if type(label) == "string" and label ~= "" then return label, true end
    end
    return UI.stateText(action.action), false
end

local function patient(row)
    return SC.Interaction and SC.Interaction.patient and SC.Interaction.patient(row, playerForUI())
end

function UI.orderText(row)
    if patient(row) then return UI.text("UI_SC_Rescue_OnHold") end
    return UI.stateText(row.order)
end

function UI.activityText(row, value)
    local choices = patient(row)
    if choices and (value or row.activity) ~= "receiving_player_medical_check" then
        return UI.text(choices.label)
    end
    value = value or row.activity
    local action = row.actionSummary
    if type(action) == "table" and action.active == true
        and (action.action == value or action.action == "api_work_steps" and value == row.activity) then
        local label, authored = actionTitle(action)
        if authored or action.action == value then return label end
    end
    return UI.stateText(value)
end

function UI.actionSummaryText(summary)
    if type(summary) ~= "table" then return UI.text("UI_SC_Value_Unknown") end
    if summary.active ~= true then return UI.text("UI_SC_ActionState_Idle") end
    if summary.owner == "rescue" then
        if summary.action == "carry" then return UI.text("UI_SC_Rescue_Carrying") end
        if summary.action == "help_walk" then return UI.text("UI_SC_Rescue_Helping") end
    end
    local title, usesTarget = actionTitle(summary)
    local value = title .. " - " .. UI.stateText(summary.phase)
    if not usesTarget and type(summary.targetLabel) == "string" and summary.targetLabel ~= "" then
        value = value .. " | " .. summary.targetLabel
    end
    local progress = summary.progress
    if type(progress) == "table" then
        local current = tonumber(progress.current or progress.progress or progress.index)
        local total = tonumber(progress.total or progress.count)
        if current and total then value = value .. " | " .. tostring(current) .. "/" .. tostring(total) end
    end
    local seconds = math.floor(math.max(0, tonumber(summary.ageMs) or 0) / 1000)
    if seconds > 0 then value = value .. " | " .. tostring(seconds) .. "s" end
    return value
end

function UI.actionFailureText(summary)
    if SC.ActionFeedback then
        local feedback = SC.ActionFeedback.failure(summary)
        if not feedback then return nil end
        return actionTitle(feedback) .. ": " .. SC.ActionFeedback.describe(feedback)
    end
    local failure = type(summary) == "table" and summary.lastFailure or nil
    if type(failure) ~= "table" then return nil end
    local value = actionTitle(failure) .. ": " .. UI.stateText(failure.reason)
    local retry = summary.retry
    if type(retry) == "table" and (tonumber(retry.remainingMs) or 0) > 0 then
        value = value .. " | " .. UI.text("UI_SC_ActionState_RetryIn",
            math.max(1, math.ceil((tonumber(retry.remainingMs) or 0) / 1000)))
    end
    return value
end

function UI.baseJobRetryText(job)
    if type(job) ~= "table" or job.state ~= "blocked" then return nil end
    if job.blocker == "chef_restart_needs_recovery" then return nil end
    if job.autoRetry == true then
        local remaining = math.max(0, tonumber(job.retryRemainingMs) or 0)
        if remaining > 0 then
            return UI.text("UI_SC_Base_JobRetryMinutes", math.ceil(remaining / 60000))
        end
        return UI.text("UI_SC_Base_JobRetryReady")
    end
    return UI.text("UI_SC_Base_JobRetryWaiting")
end

local function summaryTooltip(row)
    return table.concat({
        tostring(row.name or unknownValue()),
        UI.text("UI_SC_Roster_Health", UI.healthText(row.health)),
        UI.text("UI_SC_Roster_Distance", UI.distanceText(row.distance)),
        UI.text("UI_SC_Roster_Order", UI.orderText(row)),
        UI.text("UI_SC_Roster_Activity", UI.activityText(row)),
    }, "\n")
end

local function fitText(font, textValue, maximumWidth)
    local value = tostring(textValue or "")
    if UI.textWidth(font, value) <= maximumWidth then
        return value
    end
    local suffix = "..."
    while string.len(value) > 1 and UI.textWidth(font, value .. suffix) > maximumWidth do
        value = string.sub(value, 1, string.len(value) - 1)
    end
    return value .. suffix
end
UI.fitText = fitText

function UI.wrapText(font, textValue, maximumWidth)
    local value = tostring(textValue or "")
    if value == "" or UI.textWidth(font, value) <= maximumWidth then
        return { value }
    end
    local lines = {}
    local current = ""
    for word in string.gmatch(value, "%S+") do
        local candidate = current == "" and word or (current .. " " .. word)
        if current ~= "" and UI.textWidth(font, candidate) > maximumWidth then
            lines[#lines + 1] = current
            current = word
        else
            current = candidate
        end
    end
    if current ~= "" then
        lines[#lines + 1] = current
    end
    if #lines == 0 then
        lines[1] = fitText(font, value, maximumWidth)
    end
    for index, line in ipairs(lines) do
        if UI.textWidth(font, line) > maximumWidth then
            lines[index] = fitText(font, line, maximumWidth)
        end
    end
    return lines
end

local SCUIRoster = ISScrollingListBox:derive("SCUIRoster")

function SCUIRoster:new(x, y, width, height, owner)
    local object = ISScrollingListBox.new(self, x, y, width, height)
    object.owner = owner
    object.font = UIFont.Small
    object.metrics = UI.layoutMetrics()
    object.fontHgt = object.metrics.fontHeight
    object.itemheight = object.metrics.rosterItemHeight
    object.drawBorder = true
    object.backgroundColor = { r = 0.02, g = 0.025, b = 0.02,
        a = configuredOpacity(0.58, 0.18, 0.72) }
    return object
end

function SCUIRoster:doDrawItem(y, item, alternate)
    local row = item.item
    local metrics = self.metrics or UI.layoutMetrics()
    local height = metrics.rosterItemHeight
    item.height = height
    local selected = self.selected == item.index
    local away = row.expeditionMember == true or row.expeditionAway == true
    if selected then
        self:drawRect(0, y, self:getWidth(), height, 0.34, 0.36, 0.43, 0.31)
    elseif alternate then
        self:drawRect(0, y, self:getWidth(), height, 0.12, 0.12, 0.12, 0.2)
    end
    if selected then
        self:drawRect(0, y, 3, height, 0.95, 0.94, 0.72, 0.33)
        self:drawRectBorder(0, y, self:getWidth(), height,
            0.85, 0.94, 0.72, 0.33)
    else
        self:drawRectBorder(0, y, self:getWidth(), height,
            0.22, 0.55, 0.58, 0.51)
    end
    local maximumWidth = self:getWidth() - 16
    local lineY = y + 5
    self:drawText(fitText(UIFont.Small, row.name, maximumWidth), 8, lineY,
        selected and 0.99 or away and 0.64 or 0.92,
        selected and 0.86 or away and 0.67 or 0.93,
        selected and 0.46 or away and 0.65 or 0.89, 1, UIFont.Small)
    lineY = lineY + metrics.lineHeight
    local summary = row.expeditionAway == true and UI.text("UI_FriendState_Away")
        or UI.text("UI_SC_Roster_HealthDistance", UI.healthText(row.health), UI.distanceText(row.distance))
    self:drawText(fitText(UIFont.Small, summary, maximumWidth), 8, lineY,
        away and 0.56 or 0.72, away and 0.60 or 0.77,
        away and 0.59 or 0.72, 1, UIFont.Small)
    lineY = lineY + metrics.lineHeight
    self:drawText(fitText(UIFont.Small, UI.text("UI_SC_Roster_Order", UI.orderText(row)), maximumWidth), 8, lineY,
        away and 0.56 or 0.78, away and 0.60 or 0.80,
        away and 0.59 or 0.73, 1, UIFont.Small)
    lineY = lineY + metrics.lineHeight
    self:drawText(fitText(UIFont.Small, UI.text("UI_SC_Roster_Activity", UI.activityText(row)), maximumWidth), 8, lineY,
        away and 0.54 or 0.67, away and 0.58 or 0.72,
        away and 0.57 or 0.68, 1, UIFont.Small)
    item.tooltip = row.tooltip
    return y + height
end

function SCUIRoster:onMouseDown(x, y)
    local result = ISScrollingListBox.onMouseDown(self, x, y)
    if self.owner then
        self.owner:onRosterSelectionChanged(self.selected)
    end
    return result
end

local RECRUITED_COMMANDS = {
    dismiss = true,
    follow = true,
    stay = true,
    guard = true,
    regroup = true,
    retreat = true,
    set_follow_distance = true,
    set_scavenge = true,
    set_allow_overload = true,
    set_ride_with_player = true,
    set_move_mode = true,
    set_combat_doctrine = true,
    set_weapon_priority = true,
    set_hold_fire = true,
    set_follow_fan_out = true,
    hold_fire = true,
    fire_at_will = true,
    move_to = true,
    open_door = true,
    close_door = true,
    check_room = true,
    board_vehicle = true,
    exit_vehicle = true,
    open_inventory = true,
    bandage = true,
    emote = true,
    relationship = true,
    encourage = true,
    praise = true,
    set_group = true,
    base_duty = true,
    set_base_role = true,
}

local PROXIMITY_LIMITS = {
    power_night = 16,
    status = 16,
    needs = 16,
    memory = 16,
    background = 16,
    opinion = 16,
    relationship = 16,
    encourage = 16,
    praise = 16,
    plans = 16,
    emote = 16,
    recruit = 16,
    open_inventory = tonumber(Bridge and Bridge.NEARBY_DISTANCE) or 4,
}

local function usableGroup(group)
    if group == nil then
        return false
    end
    local normalized = string.lower(tostring(group))
    return normalized ~= "" and normalized ~= "none"
end

function UI.commandAvailability(row, command, payload)
    if row and row.actor and SC.Commands and SC.Commands.blocksOrder
        and SC.Commands.blocksOrder(row.actor, command) then
        return false, "UI_SC_Feedback_cannot_walk_cause"
    end
    if SC.HomeTrip and SC.HomeTrip.isMemberId then
        if (command == "follow" or command == "regroup") and type(payload) == "table"
            and payload.scope == "group" then
            local group = payload.group or row and row.group
            local hasHome, hasOthers = false, false
            for _, entry in ipairs(UI.instance and UI.instance.roster and UI.instance.roster.items or {}) do
                local member = entry.item
                if member and member.recruited == true and member.group == group then
                    if SC.HomeTrip.isMemberId(member.id) then hasHome = true else hasOthers = true end
                end
            end
            if hasHome and hasOthers then return false, "UI_SC_HomeTrip_MixedGroup" end
            if hasHome then
                local allowed, reason = SC.HomeTrip.canRecall(playerForUI())
                return allowed == true, allowed ~= true and SC.HomeTrip.reasonText(reason) or nil
            end
        end
        if row and SC.HomeTrip.isMemberId(row.id) then
            if command == "follow" or command == "regroup" then
                local allowed, reason = SC.HomeTrip.canRecall(playerForUI())
                return allowed == true, allowed ~= true and SC.HomeTrip.reasonText(reason, row.name) or nil
            end
            return false, "UI_SC_HomeTrip_RecallFirst"
        end
    end
    if SC.Interaction and SC.Interaction.descriptor(command)
        and type(payload) ~= "table" then
        return SC.Interaction.availability(row, command, playerForUI())
    end
    if not row or not row.id or row.id == "" then
        return false, "UI_SC_Disabled_NoSelection"
    end
    if row.alive == false then
        return false, "UI_SC_Disabled_NotAlive"
    end
    if row.available == false then
        return false, "UI_SC_Disabled_Unavailable"
    end
    if not SC.Commands or type(SC.Commands.issue) ~= "function" then
        return false, "UI_SC_Disabled_CommandService"
    end
    if command == "recruit" and row.recruited == true then
        return false, "UI_SC_Disabled_AlreadyRecruited"
    end
    if command == "send_away" then
        local record = SC.Registry and SC.Registry.byId and SC.Registry.byId(row.id)
        if not record or record.householdRefugee ~= true or row.recruited == true then
            return false, "UI_SC_Refugee_NotSheltering"
        end
        if SC.HouseholdRefugee and SC.HouseholdRefugee.isLeaving(record) then
            return false, "UI_SC_Refugee_Leaving"
        end
    end
    if command == "recruit" and SC.BanditCaptivity and SC.Registry and SC.Registry.byId then
        local record = SC.Registry.byId(row.id)
        if record and record.formerBandit then
            local ready, reason = SC.BanditCaptivity.canRecruit(record.formerBandit)
            if not ready then
                return false, reason == "bandit_prisoner_leaving" and "UI_SC_Bandit_PrisonerLeaving"
                    or "UI_SC_Bandit_PrisonerNeedsTime"
            end
        end
    end
    if RECRUITED_COMMANDS[command] and row.recruited == false then
        return false, "UI_SC_Disabled_RecruitedOnly"
    end
    if type(payload) == "table" and payload.scope == "group" and not usableGroup(row.group or payload.group) then
        return false, "UI_SC_Disabled_NoGroup"
    end
    if command == "board_vehicle" and not (type(payload) == "table" and payload.vehicle) then
        local player = playerForUI()
        if not player then
            return false, "UI_SC_Disabled_NoPlayer"
        end
        if not safeMethod(player, "getVehicle") then
            return false, "UI_SC_Disabled_NoPlayerVehicle"
        end
    end
    if command == "exit_vehicle" then
        local status = row.vehicleStatus
        if type(status) ~= "table" or status.status ~= "in_vehicle"
            or status.canExitNow ~= true then
            return false, "UI_SC_Disabled_UnsafeVehicleExit"
        end
    end
    if command == "bandage" then
        return UI.bandageAvailability(row, playerForUI())
    end
    if command == "open_health" then
        return SC.MedicalUI.availability(row.actor, playerForUI())
    end
    local limit = PROXIMITY_LIMITS[command]
    if limit then
        local distance = tonumber(row.distance)
        if not distance or distance > limit then
            return false, "UI_SC_Disabled_TooFar", limit
        end
    end
    return true, nil
end

function UI.bandageAvailability(row, activePlayer)
    if not row or row.recruited ~= true or not row.id then
        return false, "UI_SC_Disabled_RecruitedOnly"
    end
    if not SC.Medical or type(SC.Medical.playerBandagePreflight) ~= "function"
        or not SC.Registry or type(SC.Registry.byId) ~= "function" then
        return false, "UI_SC_Disabled_BandageUnavailable"
    end
    local ok, record = pcall(SC.Registry.byId, row.id)
    if not ok or type(record) ~= "table" or not record.actor then
        return false, "UI_SC_Disabled_InvalidActor"
    end
    local checked, ready, reason = pcall(SC.Medical.playerBandagePreflight,
        record.actor, activePlayer or playerForUI())
    if not checked then return false, "UI_SC_Disabled_BandageUnavailable" end
    if ready == true then return true, nil end
    if reason == "no_treatable_wound" then
        return false, "UI_SC_Disabled_NoTreatableWound"
    elseif reason == "no_bandage" then
        return false, "UI_SC_Disabled_NoBandage"
    elseif reason == "out_of_range" then
        local limit = SC.Config and type(SC.Config.get) == "function"
            and SC.Config.get("medicalPlayerBandageRange")
        return false, "UI_SC_Disabled_TooFar", limit
    elseif reason == "invalid_player" then
        return false, "UI_SC_Disabled_NoPlayer"
    elseif reason == "invalid_companion" then
        return false, "UI_SC_Disabled_InvalidActor"
    end
    return false, "UI_SC_Disabled_BandageUnavailable"
end

function UI.signalAvailability(root, signal, activePlayer)
    local player = activePlayer or playerForUI()
    if not player then
        return false, "UI_SC_Disabled_NoPlayer"
    end
    if signal == "whistle" then
        if not SC.Commands or type(SC.Commands.whistle) ~= "function" then
            return false, "UI_SC_Disabled_CommandService"
        end
        return true, nil
    end
    if not SC.Commands or type(SC.Commands.isHandSign) ~= "function"
        or not SC.Commands.isHandSign(signal) then
        return false, "UI_SC_Disabled_CommandService"
    end
    if not SC.Commands or type(SC.Commands.handSign) ~= "function" then
        return false, "UI_SC_Disabled_CommandService"
    end
    local uncertain = false
    local items = root and root.roster and root.roster.items or {}
    for _, item in ipairs(items) do
        local row = item.item
        if row and row.alive ~= false and row.available ~= false and row.recruited ~= false then
            local actor = row.actor
            if row.recruited == nil or not actor then
                uncertain = true
            else
                local visible = safeMethod(actor, "CanSee", player)
                if visible == nil then
                    visible = safeMethod(actor, "canSee", player)
                end
                if visible == true then
                    return true, nil
                end
                if visible == nil then
                    uncertain = true
                end
            end
        end
    end
    if uncertain then
        -- Missing visibility/recruitment metadata is not grounds for a false
        -- negative; SC.Commands.handSign still performs authoritative checks.
        return true, nil
    end
    return false, "UI_SC_Disabled_NoVisibleRecruits"
end

local function commandResultDescription(first, second, third)
    if type(first) == "table" then return first end
    if type(second) == "table" then return second end
    if type(third) == "table" then return third end
    return nil
end

local function buttonFeedbackLabel(button)
    if button and type(button.scLabel) == "string" and button.scLabel ~= "" then
        return button.scLabel
    end
    return button and UI.humanize(button.scCommand or button.scSignal or "command")
        or UI.text("UI_SC_CommandAccepted")
end

local function setButtonFeedback(target, message, success)
    if not target then return end
    target.feedback = message
    target.feedbackSuccess = success == true
    local now = SC.GameplayUtil and type(SC.GameplayUtil.nowMs) == "function"
        and SC.GameplayUtil.nowMs() or 0
    target.feedbackUntil = now + 4500
    target.feedbackWrapKey = nil
    target.feedbackWrapLines = nil
end

-- A deferred order finishes on the actor's normal work tick. Only update the
-- matching selection; another companion's panel must not inherit its result.
function UI.reportOrderResult(id, command, accepted, reason)
    local root = UI.instance
    if not root or root.collapsed or (type(root.isVisible) == "function" and not root:isVisible())
        or not root.detail or not root.selectedRow or root.selectedRow.id ~= id then return false end
    local descriptor = SC.Interaction and SC.Interaction.descriptor(command)
    local name = descriptor and UI.text(descriptor.key) or UI.humanize(command)
    local message = UI.text(accepted and "UI_SC_CommandAcceptedDetail"
        or "UI_SC_CommandRejectedDetail", name)
    if not accepted or reason == "base_order_cargo_retained" then
        message = message .. ": " .. UI.baseFailureReason(reason)
    end
    setButtonFeedback(root.detail, message, accepted)
    return true
end

local function dismissDialogAnswer(request, answer)
    if answer and answer.internal == "YES" and request
        and type(request.execute) == "function" then
        request.execute()
    end
end

function UI.confirmDismiss(companionName, execute, messageKey)
    if type(execute) ~= "function" or not ISModalDialog then return false end
    local request = { execute = execute }
    local modal = ISModalDialog:new(0, 0, 350, 150,
        UI.text(messageKey or "UI_SC_Dismiss_Confirm", companionName or unknownValue()),
        true, request, dismissDialogAnswer, nil)
    modal:initialise()
    modal.moveWithMouse = true
    modal:addToUIManager()
    if type(modal.setAlwaysOnTop) == "function" then modal:setAlwaysOnTop(true) end
    return true
end

function UI.confirmBaseAction(message, execute)
    if type(execute) ~= "function" or not ISModalDialog then return false end
    local request = { execute = execute }
    local modal = ISModalDialog:new(0, 0, 390, 160, message, true,
        request, dismissDialogAnswer, nil)
    modal:initialise()
    modal.moveWithMouse = true
    modal:addToUIManager()
    if type(modal.setAlwaysOnTop) == "function" then modal:setAlwaysOnTop(true) end
    return true
end

local function commandAvailable(target, button, row)
    local available, reason, argument = UI.commandAvailability(row, button.scCommand, button.scPayload)
    if not available then
        local key = reason or "UI_SC_CommandRejected"
        local message = argument ~= nil and UI.text(key, argument) or UI.text(key)
        setButtonFeedback(target, message, false)
    end
    return available
end

local function issueCommandButton(target, button, requestedRow)
    local row = requestedRow or target.root and target.root.selectedRow or nil
    if not commandAvailable(target, button, row) then return false end
    local player = playerForUI()
    local ok, accepted, reason, extra
    if SC.Interaction and SC.Interaction.descriptor(button.scCommand)
        and type(button.scPayload) ~= "table" then
        ok, accepted, reason, extra = pcall(SC.Interaction.issue,
            row, button.scCommand, player)
    else
        ok, accepted, reason, extra = pcall(SC.Commands.issue,
            row.id, button.scCommand, button.scPayload, player)
    end
    if not ok or accepted ~= true then
        setButtonFeedback(target,
            UI.text("UI_SC_CommandRejectedDetail", buttonFeedbackLabel(button)), false)
        local descriptor = SC.Interaction and SC.Interaction.descriptor(button.scCommand)
        if descriptor and descriptor.kind == "order" then
            setButtonFeedback(target, UI.text("UI_SC_CommandRejectedDetail",
                buttonFeedbackLabel(button)) .. ": " .. UI.baseFailureReason(reason), false)
        elseif descriptor then
            setButtonFeedback(target, SC.Interaction.reasonText(reason, extra), false)
        elseif type(reason) == "string" and (string.find(reason, "home_", 1, true)
            or string.find(reason, "rollback_incomplete:", 1, true)) then
            setButtonFeedback(target, UI.baseFailureReason(reason), false)
        elseif type(reason) == "string" and string.sub(reason, 1, 6) == "UI_SC_" then
            setButtonFeedback(target, UI.text(reason), false)
        end
    else
        local resultText
        if reason == "base_order_pending" then
            setButtonFeedback(target, UI.text("UI_SC_CommandQueuedDetail",
                buttonFeedbackLabel(button), UI.baseFailureReason(reason)), true)
            target.feedbackUntil = (SC.GameplayUtil and SC.GameplayUtil.nowMs
                and SC.GameplayUtil.nowMs() or 0) + 21000
        elseif reason == "base_order_cargo_retained" then
            resultText = UI.baseFailureReason(reason)
        end
        if reason == "home_recall_staged" then resultText = UI.text("UI_SC_HomeTrip_CalledOff") end
        if button.scCommand == "set_weapon_priority" then
            local weaponName = type(extra) == "table" and extra.weaponName or nil
            if (reason == "weapon_equipped" or reason == "weapon_already_equipped") and weaponName then
                resultText = UI.text("UI_SC_Result_WeaponEquipped", weaponName)
            elseif reason == "weapon_equip_started" and weaponName then
                resultText = UI.text("UI_SC_Result_WeaponDrawing", weaponName)
            elseif reason == "weapon_priority_equip_deferred" then
                resultText = UI.text("UI_SC_Result_WeaponDeferred")
            end
        end
        if reason ~= "base_order_pending" then setButtonFeedback(target,
            resultText and UI.text("UI_SC_CommandAcceptedResult",
                buttonFeedbackLabel(button), resultText)
                or UI.text("UI_SC_CommandAcceptedDetail", buttonFeedbackLabel(button)),
            true) end
    end
    if button.scCommand == "status" and ok and accepted == true
        and not (target.root and target.root.selectedTab == "talk") then
        local description = commandResultDescription(accepted, reason, extra)
        if description then
            UI.showStatus(description)
        else
            UI.open("status", row.id)
        end
    else
        UI.refresh()
    end
    return ok and accepted == true, reason
end

local function onCommandButton(target, button)
    if button.scCommand == "dismiss" or button.scCommand == "send_away" then
        local row = target.root and target.root.selectedRow or nil
        if not commandAvailable(target, button, row) then return false end
        UI.confirmDismiss(row.name, function()
            -- Bind the confirmation to the companion named in the prompt even
            -- if selection changes while the modal is open.
            issueCommandButton(target, button, row)
        end, button.scCommand == "send_away" and "UI_SC_SendAway_Confirm" or nil)
        return false
    end
    return issueCommandButton(target, button)
end

local function onBooleanCommand(target, index, selected, command, payloadKey, tickBox)
    local row = target.root and target.root.selectedRow or nil
    local previous = row and row[tickBox.scRowField] == true or false
    local payload = {}
    payload[payloadKey] = selected == true
    if tickBox.scScope then payload.scope = tickBox.scScope end
    local accepted = onCommandButton(target, {
        scCommand = command,
        scPayload = payload,
        scLabel = tickBox.scLabel,
    })
    if accepted ~= true and tickBox and type(tickBox.setSelected) == "function" then
        tickBox:setSelected(index, previous)
    end
end

local function selectComboValue(combo, value)
    for index = 1, #(combo.options or {}) do
        local data = combo:getOptionData(index)
        if type(data) == "table" and data.value == value then
            combo.selected = index
            return true
        end
    end
    return false
end

local function onCommandSelector(target, combo)
    if not combo or not combo.selected then return end
    local option = combo:getOptionData(combo.selected)
    if type(option) ~= "table" or option.command == nil
        or option.value == combo.scValue then return end
    local previous = combo.scValue
    local payload = {}
    if type(option.payload) == "table" then
        for key, value in pairs(option.payload) do payload[key] = value end
    end
    if option.payloadKey then payload[option.payloadKey] = option.value end
    local accepted, reason = onCommandButton(target, {
        scCommand = option.command,
        scPayload = tableHasEntries(payload) and payload or nil,
        scLabel = UI.text("UI_SC_Select_Command", combo.scLabel, option.label),
    })
    if accepted == true and reason ~= "base_order_pending" then
        combo.scValue = option.value
    else
        selectComboValue(combo, previous)
    end
end

local function signalResultText(value)
    if type(value) == "number" then
        return UI.text("UI_SC_Signal_Recipients", math.floor(value))
    end
    if type(value) ~= "string" or value == "" then
        return nil
    end
    if string.sub(value, 1, 6) == "UI_SC_" or string.sub(value, 1, 8) == "IGUI_SC_" then
        return UI.text(value)
    end
    return UI.humanize(value)
end

function UI.signalSuccessText(signal, count)
    return Format.formatSignalSuccess(signal, count, UI.text)
end

local function onSignalButton(target, button)
    local player = playerForUI()
    if not player then
        setButtonFeedback(target, UI.text("UI_SC_Disabled_NoPlayer"), false)
        return
    end
    local available = UI.signalAvailability(target.root, button.scSignal, player)
    if not available then
        return
    end
    local ok, accepted, reason, extra, results
    if button.scSignal == "whistle" then
        ok, accepted, reason, extra, results = pcall(SC.Commands.whistle, player)
    else
        ok, accepted, reason, extra, results = pcall(SC.Commands.handSign, player, button.scSignal)
    end
    if not ok or accepted ~= true then
        setButtonFeedback(target, signalResultText(reason)
            or UI.text("UI_SC_CommandRejectedDetail", buttonFeedbackLabel(button)), false)
    else
        local resultText = UI.signalSuccessText(reason, extra)
            or (type(accepted) ~= "boolean" and signalResultText(accepted))
        setButtonFeedback(target,
            resultText and UI.text("UI_SC_CommandAcceptedResult",
                buttonFeedbackLabel(button), resultText)
                or UI.text("UI_SC_CommandAcceptedDetail", buttonFeedbackLabel(button)),
            true)
    end
    UI.refresh()
end

local function onCrisisButton(target, button)
    if not SC.InfectionCrisis then return end
    if button.scCrisisAction == "authorize" and not button.scFinalConfirmed then
        local snapshot = {}
        for key, value in pairs(button) do
            if type(key) == "string" and key:sub(1, 2) == "sc" then snapshot[key] = value end
        end
        snapshot.scFinalConfirmed = true
        local message = UI.text("UI_SC_Feedback_confirm_final", button.scSubjectName or "?",
            UI.text("UI_SC_Base_Outcome_" .. tostring(button.scOutcome)))
        local modal = ISModalDialog:new(0, 0, 460, 190, message, true, {}, function(_, answer)
            if answer.internal == "YES" then onCrisisButton(target, snapshot) end
        end)
        modal:initialise()
        -- The stock (0, 0) placement follows the mouse. Center the final size,
        -- including any expansion for translated text, independently of LF.
        local screenWidth, screenHeight = screenSize()
        modal:setX(math.max(0, math.floor((screenWidth - modal:getWidth()) / 2)))
        modal:setY(math.max(0, math.floor((screenHeight - modal:getHeight()) / 2)))
        modal.onGainJoypadFocus = function(self, joypadData)
            ISPanelJoypad.onGainJoypadFocus(self, joypadData)
            self:clearJoypadButtonsList()
            self:insertNewLineOfButtons(self.no, self.yes)
            self.joypadIndex, self.joypadIndexY = 1, 1
            self:setISButtonForB(self.no)
        end
        -- Stock ISModalDialog.destroy forces speed 1. This confirmation is
        -- player-opened, but must preserve the player's current game speed.
        modal.destroy = function(self) self:setVisible(false); self:removeFromUIManager() end
        modal.onKeyRelease = function(self, key)
            if key == Keyboard.KEY_ESCAPE or key == Keyboard.KEY_RETURN then self:destroy(); return true end
            return false
        end
        modal:addToUIManager()
        modal:setAlwaysOnTop(true)
        modal:bringToTop()
        return
    end
    local ok, accepted, reason
    if button.scCrisisAction == "authorize" then
        ok, accepted, reason = pcall(SC.InfectionCrisis.authorize, button.scCrisisId,
            button.scOutcome, button.scDecisionRevision)
    elseif button.scCrisisAction == "release" then
        ok, accepted, reason = pcall(SC.InfectionCrisis.release, button.scCrisisId,
            "player_released", button.scDecisionRevision)
    elseif button.scCrisisAction == "retry" then
        ok, accepted, reason = pcall(SC.InfectionCrisis.retry, button.scCrisisId, button.scDecisionRevision)
    else
        ok, accepted, reason = pcall(SC.InfectionCrisis.choose, button.scCrisisId,
            button.scOutcome, button.scDecisionRevision)
    end
    local crisisFailure = {
        bleach_declined = "UI_SC_Base_BleachDeclined",
        bleach_missing = "UI_SC_Base_BleachMissing",
        bleach_transfer_failed = "UI_SC_Base_BleachTransferFailed",
        bleach_only_when_turning = "UI_SC_Base_BleachTooEarly",
        native_bleach_drink_unavailable = "UI_SC_Base_BleachUnavailable",
    }
    setButtonFeedback(target,
        ok and accepted == true
            and UI.text("UI_SC_CommandAcceptedDetail", buttonFeedbackLabel(button))
            or (crisisFailure[reason] and UI.text(crisisFailure[reason])
                or (SC.ActionFeedback and SC.ActionFeedback.describe(SC.ActionFeedback.reason(reason))
                    or UI.text("UI_SC_Base_ActionFailed", tostring(reason or accepted)))),
        ok and accepted == true)
    UI.refresh()
end

local function onBaseToggle(target, index, selected, policyKey, _argument, tickBox)
    local previous = tickBox.scSelected == true
    if not SC.BaseLife or type(SC.BaseLife.setPolicy) ~= "function" then
        tickBox:setSelected(index, previous)
        return
    end
    if SC.BaseWatch and SC.BaseWatch.isRemote(playerForUI()) then
        tickBox:setSelected(index, previous)
        setButtonFeedback(target, UI.text("UI_SC_BaseWatch_RadioOnly"), false)
        return
    end
    local ok, accepted, reason = pcall(SC.BaseLife.setPolicy, policyKey, selected == true)
    if ok and accepted == true then
        tickBox.scSelected = selected == true
    else
        tickBox:setSelected(index, previous)
    end
    setButtonFeedback(target, ok and accepted == true
        and UI.text("UI_SC_Base_PolicyUpdated")
        or UI.text("UI_SC_Base_ActionFailed", tostring(reason or accepted)),
        ok and accepted == true)
    UI.refresh()
end

local function runBaseManagementAction(target, action, payload)
    if not SC.BaseLife then return false end
    if SC.BaseWatch and SC.BaseWatch.isRemote(playerForUI())
        and action ~= "toggle_visuals" and action ~= "focus_zone"
        and action ~= "focus_storage" and action ~= "toggle_blueprints" then
        setButtonFeedback(target, UI.text("UI_SC_BaseWatch_RadioOnly"), false)
        return false
    end
    payload = type(payload) == "table" and payload or {}
    local method, arguments
    if action == "remove_zone" then
        method, arguments = SC.BaseLife.removeZone, { payload.id }
    elseif action == "abandon_base" then
        method, arguments = function()
            local okay, reason = SC.BaseLife.abandon()
            if okay and SC.Commands
                and type(SC.Commands.leaveAbandonedBase) == "function" then
                SC.Commands.leaveAbandonedBase(playerForUI())
            end
            return okay, reason
        end, {}
    elseif action == "remove_storage" then
        method, arguments = SC.BaseLife.removeStorage, { payload.id }
    elseif action == "set_storage_category" then
        method, arguments = SC.BaseLife.setStorageCategory,
            { payload.id, payload.category }
    elseif action == "set_storage_reserve" then
        method, arguments = SC.BaseLife.setReserve,
            { payload.id, nil, payload.amount }
    elseif action == "cancel_job" then
        method, arguments = SC.BaseLife.cancelJob, { payload.id }
    elseif action == "unload_vehicle" and SC.VehicleUnload then
        method, arguments = SC.VehicleUnload.queue, { payload.vehicleId }
    elseif action == "build_blueprint" and SC.ConstructionPlanner then
        method, arguments = SC.ConstructionPlanner.buildSegment,
            { playerForUI(), payload.id }
    elseif action == "toggle_blueprints" then
        method, arguments = function()
            return SC.BaseLife.setBlueprintsVisible(
                not SC.BaseLife.blueprintsVisible())
        end, {}
    elseif action == "start_gather" then
        method, arguments = SC.BaseLife.createGatherOrder, { {
            material = payload.material, requested = payload.requested,
            zoneId = payload.zoneId, destinationStorageId = payload.storageId,
            workers = { payload.workerId }, enableDuty = true,
        } }
    elseif action == "pause_gather" then
        method, arguments = SC.BaseLife.pauseGatherOrder, { payload.id, "player_paused" }
    elseif action == "resume_gather" then
        method, arguments = SC.BaseLife.resumeGatherOrder, { payload.id }
    elseif action == "cancel_gather" then
        method, arguments = SC.BaseLife.cancelGatherOrder, { payload.id }
    elseif action == "release_gather_cargo" then
        method, arguments = SC.BaseLife.releaseGatherCargo,
            { payload.id, payload.workerId }
    elseif action == "add_gather_worker" then
        method, arguments = SC.BaseLife.addGatherWorker,
            { payload.id, payload.workerId }
    elseif action == "change_gather_destination" then
        method, arguments = SC.BaseLife.changeGatherDestination,
            { payload.id, payload.storageId }
    elseif action == "start_production" then
        method, arguments = SC.BaseLife.createProductionOrder, { {
            operation = payload.operation, requested = payload.requested,
            zoneId = payload.zoneId, sourceStorageId = payload.sourceStorageId,
            destinationStorageId = payload.destinationStorageId,
            settings = payload.settings, workers = { payload.workerId }, enableDuty = true,
        } }
    elseif action == "pause_production" then
        method, arguments = SC.BaseLife.pauseProductionOrder, { payload.id, "player_paused" }
    elseif action == "resume_production" then
        method, arguments = SC.BaseLife.resumeProductionOrder, { payload.id }
    elseif action == "cancel_production" then
        method, arguments = SC.BaseLife.cancelProductionOrder, { payload.id }
    elseif action == "add_production_worker" then
        method, arguments = SC.BaseLife.addProductionWorker,
            { payload.id, payload.workerId }
    elseif action == "set_maintenance_enabled" then
        method, arguments = SC.BaseLife.setMaintenanceTargetEnabled,
            { payload.id, payload.enabled == true }
    elseif action == "remove_maintenance" then
        method, arguments = SC.BaseLife.removeMaintenanceTarget, { payload.id }
    elseif action == "toggle_visuals" and SC.BaseVisuals then
        method, arguments = SC.BaseVisuals.toggle, {}
    elseif action == "focus_zone" and SC.BaseVisuals then
        method, arguments = SC.BaseVisuals.focus, { "zone", payload.id }
    elseif action == "focus_storage" and SC.BaseVisuals then
        method, arguments = SC.BaseVisuals.focus, { "storage", payload.id }
    end
    if type(method) ~= "function" then
        setButtonFeedback(target, UI.text("UI_SC_Base_ActionFailed", "unsupported_action"), false)
        return false
    end
    local ok, accepted, reason = pcall(method, unpack(arguments))
    setButtonFeedback(target, ok and accepted == true
        and UI.baseActionSuccess(reason)
        or UI.text("UI_SC_Base_ActionFailed",
            UI.baseFailureReason(reason or accepted)),
        ok and accepted == true)
    if ok and accepted == true and SC.BaseVisuals
        and type(SC.BaseVisuals.refresh) == "function" then
        SC.BaseVisuals.refresh()
    end
    UI.refresh()
    return ok and accepted == true
end

local function onBaseManagementButton(target, button)
    local execute = function()
        runBaseManagementAction(target, button.scBaseAction, button.scBasePayload)
    end
    if button.scConfirm then
        UI.confirmBaseAction(button.scConfirm, execute)
        return
    end
    execute()
end

local function onBaseRecordSelector(target, combo)
    if not combo or not combo.selected then return end
    local option = combo:getOptionData(combo.selected)
    if type(option) ~= "table" or option.value == combo.scValue then return end
    local previous = combo.scValue
    local payload = { id = combo.scRecordId }
    payload[combo.scPayloadKey] = option.value
    if runBaseManagementAction(target, combo.scBaseAction, payload) then
        combo.scValue = option.value
    else
        selectComboValue(combo, previous)
    end
end

local function onBasePolicySelector(target, combo)
    if not combo or not combo.selected or not SC.BaseLife
        or type(SC.BaseLife.setPolicy) ~= "function" then return end
    local option = combo:getOptionData(combo.selected)
    if type(option) ~= "table" or option.value == combo.scValue then return end
    local previous = combo.scValue
    if SC.BaseWatch and SC.BaseWatch.isRemote(playerForUI()) then
        selectComboValue(combo, previous)
        setButtonFeedback(target, UI.text("UI_SC_BaseWatch_RadioOnly"), false)
        return
    end
    local ok, accepted, reason = pcall(SC.BaseLife.setPolicy,
        combo.scPolicyKey, option.value)
    if ok and accepted == true then
        combo.scValue = option.value
    else
        selectComboValue(combo, previous)
    end
    setButtonFeedback(target, ok and accepted == true
        and UI.text("UI_SC_Base_PolicyUpdated")
        or UI.text("UI_SC_Base_ActionFailed", tostring(reason or accepted)),
        ok and accepted == true)
    UI.refresh()
end

local function onAutonomyButton(target, button)
    local row = target.root and target.root.selectedRow or nil
    if not row or not SC.Autonomy or type(SC.Autonomy.respond) ~= "function" then return end
    local ok, accepted, reason = pcall(
        SC.Autonomy.respond, row.id, button.scAutonomyChoice, playerForUI())
    setButtonFeedback(target,
        ok and accepted == true
            and UI.text("UI_SC_CommandAcceptedDetail", buttonFeedbackLabel(button))
            or UI.text("UI_SC_Base_ActionFailed", tostring(reason or accepted)),
        ok and accepted == true)
    UI.refresh()
end

local function newestFactionId(discoveredOnly)
    if not SC.Factions or type(SC.Factions.list) ~= "function" then return nil end
    local rows = SC.Factions.list(discoveredOnly == true)
    return rows[#rows] and rows[#rows].id or nil
end

local function onTradeChoice(target, index, selected, side, factionId, tickBox)
    target.tradeSelections = target.tradeSelections or {}
    local selection = target.tradeSelections[factionId]
    if not selection then
        selection = { offer = {}, request = {} }
        target.tradeSelections[factionId] = selection
    end
    local bucket = side == "offer" and selection.offer or selection.request
    if tickBox and tickBox.scTradeRow and tickBox.scTradeRow.item then
        bucket[tickBox.scTradeRow.item] = selected == true and tickBox.scTradeRow or nil
    end
    target:rebuild(true)
end

local function selectedTradeRows(target, factionId)
    local selection = target.tradeSelections and target.tradeSelections[factionId] or nil
    local offer, request = {}, {}
    for _, row in pairs(selection and selection.offer or {}) do offer[#offer + 1] = row end
    for _, row in pairs(selection and selection.request or {}) do request[#request + 1] = row end
    return offer, request
end

local function debugHouseDirection(dx, dy)
    local horizontal = dx < 0 and "W" or "E"
    local vertical = dy < 0 and "N" or "S"
    local absoluteX, absoluteY = math.abs(dx), math.abs(dy)
    if absoluteX < 1 and absoluteY < 1 then return "HERE" end
    if absoluteX > absoluteY * 2 then return horizontal end
    if absoluteY > absoluteX * 2 then return vertical end
    return vertical .. horizontal
end

function UI.debugHouseLocation(factionOrSummary, player)
    local summary = factionOrSummary
    if type(summary) == "string" and SC.Factions
        and type(SC.Factions.summary) == "function" then
        summary = SC.Factions.summary(summary)
    elseif type(summary) == "table" and summary.house == nil and summary.id
        and SC.Factions and type(SC.Factions.summary) == "function" then
        summary = SC.Factions.summary(summary.id) or summary
    end
    local oddballSite = type(summary) == "table" and type(summary.oddball) == "table"
        and summary.oddball.site or nil
    local anchor = type(oddballSite) == "table" and oddballSite.spawn
        or type(summary) == "table" and type(summary.house) == "table"
            and summary.house.anchor or nil
    local x, y, z = anchor and tonumber(anchor.x), anchor and tonumber(anchor.y),
        anchor and tonumber(anchor.z) or 0
    if not x or not y then return nil end
    player = player or playerForUI()
    local px, py
    if player and SC.GameplayUtil and type(SC.GameplayUtil.position) == "function" then
        px, py = SC.GameplayUtil.position(player)
    end
    local dx, dy = (px and x - px or 0), (py and y - py or 0)
    local distance = px and py and math.sqrt(dx * dx + dy * dy) or nil
    return {
        factionId = summary and summary.id or nil,
        x = math.floor(x), y = math.floor(y), z = math.floor(z or 0),
        distance = distance,
        direction = px and py and debugHouseDirection(dx, dy) or "?",
    }
end

function UI.clearDebugHouseLocator()
    local locator = UI._debugHouseLocator
    if type(locator) == "table" then
        if locator.square then safeMethod(locator.square, "remove") end
        if locator.homing then safeMethod(locator.homing, "remove") end
    end
    UI._debugHouseLocator = nil
    return true
end

function UI.locateDebugFactionHouse(factionId)
    local location = UI.debugHouseLocation(factionId, playerForUI())
    if not location then return false, UI.text("UI_SC_Debug_HouseUnavailable") end
    UI.clearDebugHouseLocator()
    local player = playerForUI()
    local markers
    if type(getWorldMarkers) == "function" then
        local ok, value = pcall(getWorldMarkers)
        if ok then markers = value end
    end
    local locator = { factionId = location.factionId }
    if markers and player then
        local square = SC.GameplayUtil and type(SC.GameplayUtil.gridSquare) == "function"
            and SC.GameplayUtil.gridSquare(location.x, location.y, location.z) or nil
        if square then
            local ok, marker = pcall(function()
                return markers:addGridSquareMarker(square, 0.92, 0.76, 0.18, true, 2.5)
            end)
            if ok then
                locator.square = marker
                if marker then safeMethod(marker, "setScaleCircleTexture", true) end
            end
        end
        local ok, homing = pcall(function()
            return markers:addPlayerHomingPoint(player, location.x, location.y,
                0.92, 0.76, 0.18, 1)
        end)
        if ok then locator.homing = homing end
    end
    UI._debugHouseLocator = locator
    return true, UI.text("UI_SC_Debug_HouseLocation", location.x, location.y,
        location.z, location.direction, numericText(location.distance, 1))
end

local function questTextLines(value, maximumWidth, font)
    return UI.wrapText(font or UIFont.Small, value, maximumWidth)
end

local function playUISound(soundName)
    local utility = SC.GameplayUtil
    if utility and type(utility.playUISound) == "function" then
        local ok, played = pcall(utility.playUISound, soundName, "UIActivateButton")
        if ok then return played == true end
    end
    -- SCUI can be restored before every gameplay helper is available. Keep the
    -- two custom, non-ISButton entry points audible with the same direct call
    -- vanilla ISButton uses, including its known-good activation fallback.
    local ok, manager = pcall(function() return getSoundManager() end)
    if not ok or manager == nil then return false end
    local function direct(name)
        local invoked, handle = pcall(function() return manager:playUISound(name) end)
        return invoked and tonumber(handle) ~= nil and tonumber(handle) ~= 0
    end
    if direct(soundName) then return true end
    return soundName ~= "UIActivateButton" and direct("UIActivateButton") or false
end

local SCUIClippedScrollPanel
local SCUIQuestDialog = ISPanel:derive("SCUIQuestDialog")

local SCUIGiftDialog = ISPanel:derive("SCUIGiftDialog")

function SCUIGiftDialog:new(actor, item, player)
    local screenWidth, screenHeight = screenSize()
    local width, height = math.min(420, screenWidth - 32), math.min(190, screenHeight - 32)
    local object = ISPanel.new(self, math.floor((screenWidth - width) / 2),
        math.floor((screenHeight - height) / 2), width, height)
    object.actor, object.item, object.player = actor, item, player
    object.background = false
    object.moveWithMouse = true
    return object
end

function SCUIGiftDialog:createChildren()
    ISPanel.createChildren(self)
    local width = math.min(120, math.floor((self:getWidth() - 48) / 2))
    local y = self:getHeight() - 44
    self.acceptButton = ISButton:new(self:getWidth() - width * 2 - 32, y,
        width, 30, UI.text("UI_SC_Gift_Accept"), self, SCUIGiftDialog.onButton)
    self.acceptButton.scGiftAction = "accept"
    self.acceptButton:initialise()
    self:addChild(self.acceptButton)
    self.declineButton = ISButton:new(self:getWidth() - width - 16, y,
        width, 30, UI.text("UI_SC_Gift_Decline"), self, SCUIGiftDialog.onButton)
    self.declineButton.scGiftAction = "decline"
    self.declineButton:initialise()
    self:addChild(self.declineButton)
end

function SCUIGiftDialog:close()
    self:removeFromUIManager()
    if UI._giftDialog == self then UI._giftDialog = nil end
end

function SCUIGiftDialog:onButton(button)
    local gifts = SC.CompanionGifts
    if not gifts then self:close() return end
    if button.scGiftAction == "decline" then
        gifts.decline(self.actor, self.player)
        return
    end
    local accepted, reason = gifts.accept(self.actor, self.player)
    if accepted then
        playUISound("UIActivatePlayButton")
    else
        self.feedback = UI.text("UI_SC_Gift_Failed", UI.humanize(reason))
    end
end

function SCUIGiftDialog:prerender()
    ISPanel.prerender(self)
    self:drawRect(0, 0, self:getWidth(), self:getHeight(), 0.96, 0.08, 0.09, 0.08)
    self:drawRectBorder(0, 0, self:getWidth(), self:getHeight(), 0.95, 0.63, 0.57, 0.38)
    local actorName = SC.GameplayUtil and SC.GameplayUtil.nameOf(self.actor) or "Companion"
    local itemName = SC.GameplayUtil and SC.GameplayUtil.itemName(self.item) or "item"
    self:drawText(fitText(UIFont.Medium, UI.text("UI_SC_Gift_Title", actorName),
        self:getWidth() - 32), 16, 18, 0.96, 0.90, 0.70, 1, UIFont.Medium)
    self:drawText(fitText(UIFont.Small, UI.text("UI_SC_Gift_Offer", actorName, itemName),
        self:getWidth() - 32), 16, 70, 0.91, 0.91, 0.87, 1, UIFont.Small)
    if self.feedback then
        self:drawText(fitText(UIFont.Small, self.feedback, self:getWidth() - 32),
            16, 102, 0.96, 0.38, 0.32, 1, UIFont.Small)
    end
end

function UI.canOpenGiftOffer()
    return UI._giftDialog == nil and UI._questDialog == nil
        and not (SC.MedicalUI and type(SC.MedicalUI.current) == "function"
            and SC.MedicalUI.current() ~= nil)
end

function UI.openGiftOffer(actor, item, player)
    if not UI.canOpenGiftOffer() or not actor or not item or not player then
        return false, "gift_dialog_busy"
    end
    local dialog = SCUIGiftDialog:new(actor, item, player)
    dialog:initialise()
    dialog:instantiate()
    dialog:addToUIManager()
    dialog:setAlwaysOnTop(true)
    UI._giftDialog = dialog
    return true, "gift_dialog_opened"
end

function UI.closeGiftOffer()
    if UI._giftDialog then UI._giftDialog:close() end
    return true
end

function SCUIQuestDialog:new(factionId, mode, contract)
    local screenWidth, screenHeight = screenSize()
    local width, height = math.min(620, screenWidth - 32), math.min(440, screenHeight - 32)
    local object = ISPanel.new(self, math.floor((screenWidth - width) / 2),
        math.floor((screenHeight - height) / 2), width, height)
    object.factionId, object.mode, object.contract = factionId, mode, contract
    object.selectedReward, object.feedback = nil, nil
    object.background = false
    object.moveWithMouse = true
    return object
end

function SCUIQuestDialog:createChildren()
    ISPanel.createChildren(self)
    local buttonY, buttonHeight = self:getHeight() - 46, 30
    local metrics = UI.layoutMetrics()
    local bodyHeight = self:getHeight() - (self.mode == "offer" and 145 or 245)
    local body = SCUIClippedScrollPanel:new(16, 48,
        self:getWidth() - 32, math.max(60, bodyHeight))
    body:initialise()
    body:instantiate()
    body:setScrollChildren(true)
    body:addScrollBars(false)
    self:addChild(body)
    self.bodyPanel = body
    local y = 4
    local textWidth = math.max(80, body:getWidth() - 24)
    local function addLine(value, red, green, blue)
        for _, line in ipairs(questTextLines(value, textWidth, UIFont.Small)) do
            local label = ISLabel:new(6, y, metrics.fontHeight, line,
                red, green, blue, 1, UIFont.Small, true)
            label:initialise()
            label.tooltip = tostring(value or "")
            body:addChild(label)
            y = y + metrics.infoLineHeight
        end
    end
    addLine(self.contract.narrative or UI.text("UI_SC_Quest_DefaultNarrative"),
        0.88, 0.88, 0.84)
    y = y + 10
    addLine(UI.text("UI_SC_Quest_Objective"), 0.94, 0.73, 0.28)
    addLine(self.contract.objective or UI.text("UI_SC_Quest_TargetPreparing"),
        0.92, 0.92, 0.90)
    y = y + 8
    local location = self.contract.location or {}
    addLine(UI.text("UI_SC_Quest_Location", tostring(location.address
        or UI.text("UI_SC_Quest_TargetPreparing"))), 0.72, 0.84, 0.91)
    addLine(UI.text("UI_SC_Quest_Coordinates",
        tostring(location.coordinates or "-")), 0.64, 0.67, 0.64)
    y = y + 10
    if self.mode == "offer" then
        addLine(UI.text("UI_SC_Quest_ChooseRewardLater"), 0.88, 0.78, 0.49)
    end
    body:setScrollWidth(body:getWidth())
    body:setScrollHeight(math.max(body:getHeight(), y + 8))
    if self.mode == "offer" then
        self.acceptButton = ISButton:new(self:getWidth() - 250, buttonY, 112, buttonHeight,
            UI.text("UI_SC_Quest_Accept"), self, SCUIQuestDialog.onButton)
        self.acceptButton.scQuestAction = "accept"
        self.acceptButton:initialise()
        self.acceptButton.enable = self.contract.preparation == nil
            or self.contract.preparation == "ready"
        self:addChild(self.acceptButton)
        self.declineButton = ISButton:new(self:getWidth() - 130, buttonY, 112, buttonHeight,
            UI.text("UI_SC_Quest_Decline"), self, SCUIQuestDialog.onButton)
        self.declineButton.scQuestAction = "decline"
        self.declineButton:initialise()
        self:addChild(self.declineButton)
    else
        local choices = self.contract.rewardChoices or {}
        for index = 1, 2 do
            local choice = choices[index] or {}
            local fullTitle = tostring(choice.title or ("Reward " .. tostring(index)))
            local button = ISButton:new(22 + (index - 1) * math.floor((self:getWidth() - 54) / 2),
                self:getHeight() - 146, math.floor((self:getWidth() - 62) / 2), 38,
                fitText(UIFont.Small, fullTitle,
                    math.floor((self:getWidth() - 62) / 2) - 16), self,
                SCUIQuestDialog.onButton)
            button.scQuestAction, button.scRewardChoice = "select_reward", index
            button:initialise()
            button.tooltip = fullTitle
            self:addChild(button)
            self["rewardButton" .. tostring(index)] = button
        end
        self.completeButton = ISButton:new(self:getWidth() - 250, buttonY, 112, buttonHeight,
            UI.text("UI_SC_Quest_Complete"), self, SCUIQuestDialog.onButton)
        self.completeButton.scQuestAction = "complete"
        self.completeButton:initialise()
        self.completeButton.enable = false
        self:addChild(self.completeButton)
        self.cancelButton = ISButton:new(self:getWidth() - 130, buttonY, 112, buttonHeight,
            UI.text("UI_SC_Quest_Cancel"), self, SCUIQuestDialog.onButton)
        self.cancelButton.scQuestAction = "cancel"
        self.cancelButton:initialise()
        self:addChild(self.cancelButton)
    end
end

function SCUIQuestDialog:close()
    self:removeFromUIManager()
    if UI._questDialog == self then UI._questDialog = nil end
end

function SCUIQuestDialog:onButton(button)
    local action = button.scQuestAction
    if action == "cancel" then self:close(); return end
    if action == "select_reward" then
        self.selectedReward = button.scRewardChoice
        if self.completeButton then self.completeButton.enable = true end
        return
    end
    local ok, accepted, reason
    if action == "accept" then
        ok, accepted, reason = pcall(SC.FactionContracts.accept, self.factionId,
            playerForUI(), false)
    elseif action == "decline" then
        ok, accepted, reason = pcall(SC.FactionContracts.declineOffer, self.factionId,
            playerForUI(), false)
    elseif action == "complete" then
        ok, accepted, reason = pcall(SC.FactionContracts.chooseReward, self.factionId,
            playerForUI(), self.selectedReward, false)
    end
    if ok and accepted == true then
        if action == "accept" then playUISound("UIActivatePlayButton")
        elseif action == "complete" then playUISound("UIAchievement") end
        self:close()
        if type(UI.refresh) == "function" then UI.refresh() end
    else
        self.feedback = UI.text("UI_SC_Quest_ActionFailed", UI.stateText(reason or accepted))
    end
end

function SCUIQuestDialog:prerender()
    ISPanel.prerender(self)
    self:drawRect(0, 0, self:getWidth(), self:getHeight(), 0.96, 0.08, 0.09, 0.08)
    self:drawRectBorder(0, 0, self:getWidth(), self:getHeight(), 0.95, 0.63, 0.57, 0.38)
    self:drawText(fitText(UIFont.Medium,
        tostring(self.contract.title or UI.text("UI_SC_Quest_Title")),
        self:getWidth() - 44), 22, 18,
        0.96, 0.90, 0.70, 1, UIFont.Medium)
    if self.mode ~= "offer" then
        self:drawText(UI.text("UI_SC_Quest_SelectReward"), 22,
            self:getHeight() - 177, 0.94, 0.73, 0.28, 1, UIFont.Small)
        local choices = self.contract.rewardChoices or {}
        for index = 1, 2 do
            local choice = choices[index] or {}
            self:drawText(fitText(UIFont.Small,
                tostring(choice.description or ""),
                math.floor((self:getWidth() - 62) / 2) - 16),
                28 + (index - 1) * math.floor((self:getWidth() - 54) / 2),
                self:getHeight() - 101, self.selectedReward == index and 0.98 or 0.70,
                self.selectedReward == index and 0.87 or 0.72, 0.48, 1, UIFont.Small)
        end
    end
    if self.feedback then
        self:drawText(fitText(UIFont.Small, self.feedback,
            self:getWidth() - 44), 22, self:getHeight() - 74,
            0.96, 0.38, 0.32, 1, UIFont.Small)
    end
end

local function openQuestDialog(factionId, mode)
    if not SC.FactionContracts or type(SC.FactionContracts.summary) ~= "function" then
        return false, "quest_service_unavailable"
    end
    local summary, reason = SC.FactionContracts.summary(factionId)
    local contract = summary and (mode == "offer" and summary.offer or summary.active) or nil
    if not contract then return false, reason or "quest_unavailable" end
    if UI._questDialog then UI._questDialog:close() end
    local dialog = SCUIQuestDialog:new(factionId, mode, contract)
    dialog:initialise()
    dialog:instantiate()
    dialog:addToUIManager()
    dialog:setAlwaysOnTop(true)
    UI._questDialog = dialog
    return true, "quest_dialog_opened"
end

function UI.openQuestOffer(factionId) return openQuestDialog(factionId, "offer") end
function UI.openQuestTurnIn(factionId) return openQuestDialog(factionId, "turnin") end

local function onFactionButton(target, button)
    if not SC.Factions then return end
    local action, factionId = button.scFactionAction, button.scFactionId
    local ok, accepted, reason
    if string.sub(tostring(action), 1, 5) == "talk_" then
        ok, accepted, reason = pcall(SC.FactionContracts.talk, factionId,
            playerForUI(), string.sub(action, 6), false)
    elseif action == "accept_shelter" or action == "decline_shelter" then
        ok, accepted, reason = pcall(SC.FactionLife.replyToShelterOffer,
            factionId, playerForUI(), action == "accept_shelter")
        if accepted == true then
            reason = UI.text(action == "accept_shelter" and "UI_SC_Faction_ShelterAccepted"
                or "UI_SC_Faction_ShelterDeclined")
        end
    elseif action == "recruitment_ask" then
        ok, accepted, reason = pcall(SC.FactionRecruitment.ask,
            factionId, playerForUI(), false)
    elseif action == "recruitment_trial" then
        ok, accepted, reason = pcall(SC.FactionRecruitment.startTrial,
            factionId, playerForUI(), false)
    elseif action == "recruitment_decide" then
        ok, accepted, reason = pcall(SC.FactionRecruitment.decide,
            factionId, playerForUI())
    elseif action == "recruitment_return" then
        ok, accepted, reason = pcall(SC.FactionRecruitment.returnNow,
            factionId, playerForUI(), false)
    elseif action == "recruitment_debug_prepare" then
        ok, accepted, reason = pcall(SC.FactionRecruitment.debugPrepare, factionId)
    elseif action == "recruitment_debug_candidate" then
        ok, accepted, reason = pcall(SC.FactionRecruitment.debugCandidate,
            factionId, playerForUI())
    elseif action == "recruitment_debug_trial" then
        ok, accepted, reason = pcall(SC.FactionRecruitment.debugTrial,
            factionId, playerForUI())
    elseif string.sub(tostring(action), 1, 27) == "recruitment_debug_decision_" then
        ok, accepted, reason = pcall(SC.FactionRecruitment.debugDecision,
            factionId, playerForUI(), string.sub(action, 28))
    elseif action == "accept_contract" then
        local contractSummary = SC.FactionContracts.summary(factionId)
        local offer = contractSummary and contractSummary.offer or nil
        if offer and (offer.kind == "retrieve_item" or offer.kind == "clear_horde"
            or offer.kind == "bandit_camp") then
            local opened, openReason = UI.openQuestOffer(factionId)
            setButtonFeedback(target, opened and UI.text("UI_SC_Quest_OfferOpened")
                or UI.text("UI_SC_Quest_ActionFailed", tostring(openReason)), opened)
            return
        end
        ok, accepted, reason = pcall(SC.FactionContracts.accept,
            factionId, playerForUI(), false)
    elseif action == "fulfill_contract" then
        local contractSummary = SC.FactionContracts.summary(factionId)
        local active = contractSummary and contractSummary.active or nil
        if active and (active.kind == "retrieve_item" or active.kind == "clear_horde"
            or active.kind == "bandit_camp") then
            local progress = contractSummary.progress
            if not progress or progress.ready ~= true then
                setButtonFeedback(target, UI.text("UI_SC_Quest_ObjectiveIncomplete"), false)
                return
            end
            local opened, openReason = UI.openQuestTurnIn(factionId)
            setButtonFeedback(target, opened and UI.text("UI_SC_Quest_TurnInOpened")
                or UI.text("UI_SC_Quest_ActionFailed", tostring(openReason)), opened)
            return
        end
        ok, accepted, reason = pcall(SC.FactionContracts.fulfill,
            factionId, playerForUI(), false)
    elseif action == "withdraw_contract" then
        local summary = SC.Factions.summary(factionId)
        local social = summary and summary.social
        local contract = social and social.active
        local contractId = contract and contract.id
        local campCleared = contract and contract.kind == "bandit_camp"
            and social.progress and social.progress.ready == true
        local now = SC.GameplayUtil and type(SC.GameplayUtil.nowMs) == "function"
            and SC.GameplayUtil.nowMs() or 0
        local pending = target.pendingContractWithdraw
        if not pending or pending.factionId ~= factionId or pending.contractId ~= contractId
            or now > (tonumber(pending.untilMs) or 0) then
            target.pendingContractWithdraw = {
                factionId = factionId, contractId = contractId, untilMs = now + 8000,
            }
            setButtonFeedback(target, UI.text(campCleared and "UI_SC_Quest_WaiveCampRewardConfirm"
                or "UI_SC_Faction_WithdrawConfirm"), false)
            return
        end
        target.pendingContractWithdraw = nil
        ok, accepted, reason = pcall(SC.FactionContracts.withdraw,
            factionId, playerForUI(), false)
    elseif action == "request_access" then
        ok, accepted, reason = pcall(SC.FactionContracts.requestAccess,
            factionId, playerForUI(), false)
    elseif action == "respect_boundary" or action == "appeal_objection" then
        ok, accepted, reason = pcall(SC.FactionContracts.resolveAccessDispute,
            factionId, playerForUI(), action == "respect_boundary"
                and "respect_boundary" or "appeal", false)
    elseif string.sub(tostring(action), 1, 15) == "contract_offer_" then
        ok, accepted, reason = pcall(SC.FactionContracts.debugOffer,
            factionId or newestFactionId(false), string.sub(action, 16))
    elseif string.sub(tostring(action), 1, 13) == "complication_" then
        ok, accepted, reason = pcall(SC.FactionContracts.debugComplication,
            factionId or newestFactionId(false), string.sub(action, 14))
    elseif action == "complete_contract" then
        ok, accepted, reason = pcall(SC.FactionContracts.debugComplete,
            factionId or newestFactionId(false))
    elseif action == "expire_contract" then
        ok, accepted, reason = pcall(SC.FactionContracts.debugExpire,
            factionId or newestFactionId(false))
    elseif string.sub(tostring(action), 1, 16) == "contract_access_" then
        ok, accepted, reason = pcall(SC.FactionContracts.debugAccess,
            factionId or newestFactionId(false), string.sub(action, 17))
    elseif action == "request" then
        ok, accepted, reason = pcall(SC.Factions.fulfillRequest, factionId, playerForUI())
    elseif action == "barter" then
        local offered, requested = selectedTradeRows(target, factionId)
        ok, accepted, reason = pcall(SC.Trade.barter, factionId,
            playerForUI(), offered, requested)
        if ok and accepted == true and target.tradeSelections then
            target.tradeSelections[factionId] = nil
        end
    elseif action == "reconcile" then
        local offered = selectedTradeRows(target, factionId)
        ok, accepted, reason = pcall(SC.Trade.payRestitution, factionId,
            playerForUI(), offered)
        if ok and accepted == true and target.tradeSelections then
            target.tradeSelections[factionId] = nil
        end
    elseif action == "spawn_1" or action == "spawn_2" or action == "spawn_3" then
        ok, accepted, reason = pcall(SC.Factions.debugSpawnHousehold, playerForUI(),
            tonumber(string.sub(action, -1)))
    elseif action == "spawn_random" then
        ok, accepted, reason = pcall(SC.Factions.debugSpawnHousehold, playerForUI(), "random")
    elseif action == "spawn_oddball_random" then
        if SC.Oddballs and type(SC.Oddballs.debugSpawnRandom) == "function" then
            ok, accepted, reason = pcall(SC.Oddballs.debugSpawnRandom, playerForUI())
        else
            ok, accepted, reason = true, false, UI.text("UI_SC_Debug_OddballUnavailable")
        end
    elseif action == "spawn_bandits_random" then
        ok, accepted, reason = pcall(SC.Factions.debugSpawnBanditCamp,
            playerForUI(), "random")
    elseif action == "spawn_bandits_melee" or action == "spawn_bandits_armed" then
        ok, accepted, reason = pcall(SC.Factions.debugSpawnBanditCamp,
            playerForUI(), "random",
            action == "spawn_bandits_armed" and "armed" or "melee")
    elseif action == "locate_house" then
        local located, message = UI.locateDebugFactionHouse(factionId or newestFactionId(false))
        setButtonFeedback(target, message, located == true)
        return
    elseif action == "clear_house_marker" then
        UI.clearDebugHouseLocator()
        setButtonFeedback(target, UI.text("UI_SC_Debug_HouseMarkerCleared"), true)
        return
    elseif string.sub(tostring(action), 1, 12) == "world_event_" then
        ok, accepted, reason = pcall(SC.FactionWorld.debugForceEvent,
            string.sub(action, 13))
    elseif action == "advance_job" then
        ok, accepted, reason = pcall(SC.Factions.debugAdvanceJob,
            factionId or newestFactionId(false))
    elseif action == "bandit_unaware" or action == "bandit_attacking" then
        ok, accepted, reason = pcall(SC.Factions.debugSetBanditEngagement,
            factionId or newestFactionId(false),
            action == "bandit_attacking" and "attacking" or "unaware")
    elseif action == "bandit_patrol_due" then
        ok, accepted, reason = pcall(SC.Factions.debugStartBanditPatrol,
            factionId or newestFactionId(false))
    elseif action == "force_wary" or action == "force_trusted" or action == "force_hostile" then
        local standing = action == "force_wary" and "Wary"
            or action == "force_trusted" and "Trusted" or "Hostile"
        ok, accepted, reason = pcall(SC.Factions.forceStanding,
            factionId or newestFactionId(false), standing)
    elseif action == "force_request" then
        ok, accepted, reason = pcall(SC.Factions.debugForceRequest,
            factionId or newestFactionId(false), "materials")
    elseif action == "unlock_barter" or action == "lock_barter" then
        ok, accepted, reason = pcall(SC.Factions.debugSetBarter,
            factionId or newestFactionId(false), action == "unlock_barter")
    elseif action == "ask_rumour" then
        ok, accepted, reason = pcall(SC.FactionLife.shareRumour,
            factionId or newestFactionId(false), playerForUI(), false)
    elseif string.sub(tostring(action), 1, 12) == "personality_" then
        local personality = string.sub(action, 13)
        ok, accepted, reason = pcall(SC.FactionLife.debugSetPersonality,
            factionId or newestFactionId(false), personality)
    elseif string.sub(tostring(action), 1, 7) == "crisis_" then
        local crisis = string.sub(action, 8)
        ok, accepted, reason = pcall(SC.FactionLife.debugTriggerCrisis,
            factionId or newestFactionId(false), crisis)
    elseif action == "resolve_crisis" then
        ok, accepted, reason = pcall(SC.FactionLife.debugResolveCrisis,
            factionId or newestFactionId(false))
    elseif action == "advance_routine" then
        ok, accepted, reason = pcall(SC.FactionLife.debugAdvanceRoutine,
            factionId or newestFactionId(false))
    elseif action == "audit_resources" then
        ok, accepted, reason = pcall(SC.FactionLife.debugAuditResources,
            factionId or newestFactionId(false))
    elseif action == "share_rumour" then
        ok, accepted, reason = pcall(SC.FactionLife.debugShareRumour,
            factionId or newestFactionId(false), playerForUI())
    elseif action == "delete" then
        local id = factionId or newestFactionId(false)
        if target.pendingDebugDeleteId ~= id then
            target.pendingDebugDeleteId = id
            setButtonFeedback(target, UI.text("UI_SC_Debug_DeleteConfirm"), false)
            return
        end
        target.pendingDebugDeleteId = nil
        ok, accepted, reason = pcall(SC.Factions.debugDelete, id)
    elseif action == "inspect" then
        local summary = SC.Factions.summary(factionId or newestFactionId(false))
        if summary then
            setButtonFeedback(target, UI.text("UI_SC_Debug_InspectResult",
                summary.id, summary.lifecycle, summary.alive, summary.active), true)
        else
            setButtonFeedback(target, UI.text("UI_SC_Base_ActionFailed", "No faction exists."), false)
        end
        return
    end
    local successful = ok and accepted == true
    if action == "spawn_oddball_random" and not successful then
        local reasonKeys = {
            debug_tools_disabled = "UI_SC_Debug_OddballDisabled",
            actor_provider_unavailable = "UI_SC_Debug_OddballProviderUnavailable",
            oddball_spawn_pending = "UI_SC_Debug_OddballPending",
            all_strange_folk_used = "UI_SC_Debug_OddballAllUsed",
            no_eligible_loaded_site = "UI_SC_Debug_OddballNoSite",
        }
        local key = reasonKeys[tostring(reason)]
        if key then reason = UI.text(key) end
    end
    if successful and (action == "spawn_1" or action == "spawn_2"
        or action == "spawn_3" or action == "spawn_random"
        or action == "spawn_oddball_random"
        or action == "spawn_bandits_random" or action == "spawn_bandits_melee"
        or action == "spawn_bandits_armed") then
        local located, locationText = UI.locateDebugFactionHouse(reason)
        if located then reason = locationText end
    end
    setButtonFeedback(target, successful
        and UI.text("UI_SC_CommandAcceptedResult", button.scLabel, tostring(reason or "Done"))
        or UI.text("UI_SC_Base_ActionFailed", tostring(reason or accepted)), successful)
    UI.refresh()
end

local function onSupportButton(target, button)
    local action = button and button.scSupportAction or "refresh"
    if action == "loot_retry" then
        local row = target.root and target.root.selectedRow
        local accepted = row and SC.Logistics and SC.Logistics.retryLootDelivery
            and SC.Logistics.retryLootDelivery(row.actor)
        setButtonFeedback(target, UI.text(accepted and "UI_SC_Loot_RetryQueued" or "UI_SC_Support_Unavailable"), accepted == true)
        UI.refresh()
        return
    end
    -- The combat tracer is a developer switch, not a support action, so it does
    -- not require the support module to be present.
    local traceSwitches = {
        combat_trace = "combatTraceEnabled",
        ranged_trace = "combatRangedTrace",
        clothing_trace = "logisticsClothingTrace",
        vitals_trace = "vitalsStatTrace",
    }
    if traceSwitches[action] then
        if SC.Config == nil or type(SC.Config.get) ~= "function"
            or type(SC.Config.setTraceEnabled) ~= "function" then
            setButtonFeedback(target, UI.text("UI_SC_Debug_TraceUnavailable"), false)
            return
        end
        local key = traceSwitches[action]
        local nextState = SC.Config.get(key) ~= true
        SC.Config.setTraceEnabled(key, nextState)
        if nextState and action == "combat_trace" and SC.CombatTrace
            and type(SC.CombatTrace.reset) == "function" then
            pcall(SC.CombatTrace.reset)
        end
        if nextState and action == "vitals_trace" and SC.VitalsTrace
            and type(SC.VitalsTrace.reset) == "function" then
            pcall(SC.VitalsTrace.reset)
        end
        local enabledKey = action == "vitals_trace"
            and "UI_SC_Debug_VitalsTraceEnabled" or "UI_SC_Debug_TraceEnabled"
        local disabledKey = action == "vitals_trace"
            and "UI_SC_Debug_VitalsTraceDisabled" or "UI_SC_Debug_TraceDisabled"
        setButtonFeedback(target, UI.text(nextState and enabledKey or disabledKey), true)
        return
    end
    if not SC.Support then
        setButtonFeedback(target, UI.text("UI_SC_Support_Unavailable"), false)
        return
    end
    if action == "copy" then
        local ok, reason = SC.Support.copySummary(true)
        setButtonFeedback(target, tostring(reason), ok == true)
    elseif action == "performance_copy" then
        local ok, reason = SC.Support.copyPerformance()
        setButtonFeedback(target, tostring(reason), ok == true)
    elseif action == "performance_reset" then
        local ok, reason = SC.Support.resetPerformance()
        setButtonFeedback(target, tostring(reason), ok == true)
    elseif action == "performance_refresh" then
        setButtonFeedback(target, UI.text("UI_SC_Debug_PerformanceRefreshed"), true)
    elseif action == "movement_copy" then
        local row = target.root and target.root.selectedRow or nil
        local ok, reason = SC.Support.copyMovement(row and row.actor or nil)
        setButtonFeedback(target, tostring(reason), ok == true)
    elseif action == "movement_clear" then
        local row = target.root and target.root.selectedRow or nil
        local ok, reason = SC.Support.clearMovement(row and row.actor or nil)
        setButtonFeedback(target, tostring(reason), ok == true)
    elseif action == "movement_refresh" then
        setButtonFeedback(target, UI.text("UI_SC_Debug_MovementRefreshed"), true)
    elseif action == "retry" then
        local ok, count = SC.Support.retryFailures()
        setButtonFeedback(target, ok and UI.text("UI_SC_Support_Retried", count or 0)
            or UI.text("UI_SC_Support_Unavailable"), ok == true)
    else
        local status = SC.Support.snapshot(true)
        local bridge = status and status.bridge or {}
        setButtonFeedback(target, bridge.ready == true
            and UI.text("UI_SC_Support_Ready")
            or tostring(bridge.reason or UI.text("UI_SC_Support_Unavailable")),
            bridge.ready == true)
    end
    target:rebuild(true)
end

local SCUIDetail = ISPanel:derive("SCUIDetail")

SCUIClippedScrollPanel = ISPanel:derive("SCUIClippedScrollPanel")

-- Vanilla tick boxes put their tooltips directly in UIManager. Removing a
-- scrolling detail panel does not remove those separate tooltip windows, so a
-- base status refresh can leave a policy tooltip over unrelated rows.
local function dismissChildTooltips(element)
    for _, child in ipairs(element.childrenInOrder or {}) do
        dismissChildTooltips(child)
    end
    local tooltip = element.tooltipUI
    if tooltip and tooltip.getIsVisible and tooltip:getIsVisible() then
        tooltip:setVisible(false)
        tooltip:removeFromUIManager()
    end
    element.tooltipUI = nil
end

function SCUIClippedScrollPanel:new(x, y, width, height)
    local object = ISPanel.new(self, x, y, width, height)
    object.background = false
    return object
end

function SCUIClippedScrollPanel:prerender()
    ISPanel.prerender(self)
    self:setStencilRect(0, 0, self:getWidth(), self:getHeight())
end

function SCUIClippedScrollPanel:render()
    ISPanel.render(self)
    self:clearStencilRect()
    self:repaintStencilRect(0, 0, self:getWidth(), self:getHeight())
end

function SCUIClippedScrollPanel:onMouseWheel(delta)
    self:setYScroll(self:getYScroll() - delta * 30)
    return true
end

local function detailRefreshClock()
    if SC.GameplayUtil and type(SC.GameplayUtil.nowMs) == "function" then
        return SC.GameplayUtil.nowMs()
    end
    return math.floor((os.clock and os.clock() or 0) * 1000)
end

function SCUIDetail:new(x, y, width, height, root)
    local object = ISPanel.new(self, x, y, width, height)
    object.root = root
    object.background = false
    object.borderColor = { r = 0.45, g = 0.47, b = 0.41, a = 0.5 }
    object.tab = "status"
    object.feedback = nil
    object.feedbackUntil = nil
    object.feedbackSuccess = false
    object.metrics = UI.layoutMetrics()
    object.lastContentHeight = 0
    return object
end

function SCUIDetail:createChildren()
    ISPanel.createChildren(self)
    self:rebuild()
end

-- Command feedback owns a fixed footer below the scroll viewport. Keeping the
-- space reserved even while the message is hidden prevents a late "Order
-- sent" banner from covering the final information line or command button.
function SCUIDetail:feedbackFooterHeight()
    local metrics = self.metrics or UI.layoutMetrics()
    return 12 + (2 * metrics.infoLineHeight)
end

function SCUIDetail:contentViewportHeight()
    return math.max(1, self:getHeight() - self:feedbackFooterHeight() - 2)
end

function SCUIDetail:addInformationLine(panel, y, labelKey, value, style)
    local provider = type(value) == "function" and value or nil
    local resolved = provider and value() or value
    local textValue = UI.text(labelKey, resolved or unknownValue())
    local metrics = self.metrics or UI.layoutMetrics()
    local maximumWidth = math.max(80, panel:getWidth() - 32)
    local lines
    if style and style.wrapWords then
        lines = Format.wrap(textValue, maximumWidth, function(line) return UI.textWidth(UIFont.Small, line) end)
    else
        lines = UI.wrapText(UIFont.Small, textValue, maximumWidth)
    end
    local r, g, b = 0.88, 0.89, 0.83
    if style and style.highlight then r, g, b = 0.94, 0.84, 0.55 end
    local labels = {}
    for _, line in ipairs(lines) do
        local label = ISLabel:new(8, y, metrics.fontHeight, line, r, g, b, 1, UIFont.Small, true)
        label:initialise()
        label.tooltip = style and style.tooltip or textValue
        panel:addChild(label)
        labels[#labels + 1] = label
        panel.scContentWidth = math.max(panel.scContentWidth or panel:getWidth(), UI.textWidth(UIFont.Small, line) + 24)
        y = y + metrics.infoLineHeight
    end
    if provider then
        self.infoBindings = self.infoBindings or {}
        self.infoBindings[#self.infoBindings + 1] = {
            provider = provider, labelKey = labelKey, labels = labels,
            maximumWidth = maximumWidth,
        }
    end
    return y
end

function SCUIDetail:addSection(panel, y, labelKey)
    local metrics = self.metrics or UI.layoutMetrics()
    local textValue = UI.text(labelKey)
    local lines = UI.wrapText(UIFont.Small, textValue,
        math.max(80, panel:getWidth() - 32))
    for _, line in ipairs(lines) do
        local label = ISLabel:new(8, y, metrics.fontHeight, line,
            0.79, 0.73, 0.48, 1, UIFont.Small, true)
        label:initialise()
        label.tooltip = textValue
        panel:addChild(label)
        y = y + metrics.infoLineHeight
    end
    panel.scContentWidth = panel:getWidth()
    return y + 5
end

function SCUIDetail:addCommand(panel, y, labelKey, command, payload)
    local metrics = self.metrics or UI.layoutMetrics()
    local availableWidth = math.max(100, panel:getWidth() - 28)
    local fullLabel = UI.text(labelKey)
    local buttonWidth = availableWidth
    local visibleLabel = fitText(UIFont.Small, fullLabel, math.max(40, buttonWidth - 16))
    local button = ISButton:new(8, y, buttonWidth, metrics.buttonHeight, visibleLabel, self, onCommandButton)
    button:initialise()
    makeButtonTranslucent(button)
    button:setWidth(buttonWidth)
    button.scCommand = command
    button.scPayloadProvider = type(payload) == "function" and payload or nil
    button.scPayload = button.scPayloadProvider and button.scPayloadProvider() or payload
    button.scLabel = fullLabel
    local enabled, reasonKey, reasonArgument = UI.commandAvailability(
        self.root and self.root.selectedRow or nil, command, button.scPayload)
    if button.setEnable then
        button:setEnable(enabled)
    end
    button.enable = enabled
    if not enabled then
        if reasonArgument ~= nil then
            button.tooltip = UI.text(reasonKey, reasonArgument)
        else
            button.tooltip = UI.text(reasonKey)
        end
    else
        button.tooltip = fullLabel
    end
    panel:addChild(button)
    if SC.Guidance then
        local tip = command=="recruit" and "invite"
            or (command=="follow" or command=="stay" or command=="retreat") and "order"
        if tip then SC.Guidance.control(button,tip,panel) end
    end
    panel.scContentWidth = panel:getWidth()
    return y + metrics.buttonHeight + 4
end

function SCUIDetail:addBooleanCommand(panel, y, labelKey, command, rowField, selected)
    local metrics = self.metrics or UI.layoutMetrics()
    local availableWidth = math.max(100, panel:getWidth() - 28)
    local fullLabel = UI.text(labelKey)
    local boxHeight = math.max(18, metrics.fontHeight)
    local visibleLabel = fitText(UIFont.Small, fullLabel,
        math.max(40, availableWidth - boxHeight - 14))
    local tickBox = ISTickBox:new(12, y, availableWidth, boxHeight, "", self,
        onBooleanCommand, command, "enabled")
    -- addOption resizes an unparented native widget; retain its scroll-content Y.
    tickBox.keepOnScreen = false
    tickBox:initialise()
    tickBox.background = false
    tickBox:addOption(visibleLabel, command)
    tickBox:setSelected(1, selected == true)
    tickBox.scLabel = fullLabel
    tickBox.scRowField = rowField
    tickBox.scScope = command == "set_follow_fan_out" and "team" or nil
    tickBox.scOptionLabel = visibleLabel
    tickBox.scAvailabilityCommand = command
    local row = self.root and self.root.selectedRow or nil
    local enabled, reasonKey, reasonArgument = UI.commandAvailability(row, command,
        { enabled = selected == true, scope = tickBox.scScope })
    if not enabled then
        tickBox:disableOption(visibleLabel, true)
        tickBox.tooltip = reasonArgument ~= nil and UI.text(reasonKey, reasonArgument)
            or UI.text(reasonKey)
    else
        tickBox.tooltip = fullLabel
    end
    panel:addChild(tickBox)
    panel.scContentWidth = panel:getWidth()
    return y + math.max(metrics.buttonHeight, tickBox:getHeight()) + 4
end

function SCUIDetail:addCommandSelector(panel, y, labelKey, currentValue, options,
        command, payloadKey, tooltipKey)
    local metrics = self.metrics or UI.layoutMetrics()
    local availableWidth = math.max(100, panel:getWidth() - 28)
    local label = UI.text(labelKey)
    local combo = ISComboBox:new(8, y, availableWidth, metrics.buttonHeight,
        self, onCommandSelector)
    combo:initialise()
    combo:instantiate()
    combo.backgroundColor = { r = 0.035, g = 0.04, b = 0.035,
        a = configuredOpacity(0.88, 0.22, 0.78) }
    combo.backgroundColorMouseOver = { r = 0.28, g = 0.30, b = 0.25,
        a = configuredOpacity(1.18, 0.48, 0.9) }
    combo.scValue = currentValue
    combo.scLabel = label
    local selectorFields = {
        ["set_order:order"] = "order",
        ["set_follow_distance:distance"] = "followDistance",
        ["set_move_mode:mode"] = "moveMode",
        ["set_combat_doctrine:doctrine"] = "combatDoctrine",
        ["set_weapon_priority:priority"] = "weaponPriority",
        ["set_group:group"] = "group",
    }
    combo.scRowField = selectorFields[tostring(command) .. ":" .. tostring(payloadKey)]
    local selected = false
    for index, option in ipairs(options or {}) do
        local optionLabel = UI.text(option.key)
        local optionCommand = option.command or command
        local optionPayload = option.payload
        combo:addOptionWithData(fitText(UIFont.Small, optionLabel,
            math.max(40, availableWidth - 28)), {
            value = option.id,
            label = optionLabel,
            command = optionCommand,
            payload = optionPayload,
            payloadKey = option.payloadKey or (optionCommand == command and payloadKey) or nil,
        }, option.tooltipKey and UI.text(option.tooltipKey) or optionLabel)
        if option.id == currentValue then combo.selected, selected = index, true end
    end
    if not selected and currentValue ~= nil then
        local currentLabel = UI.text("UI_SC_Select_Current", UI.stateText(currentValue))
        combo:addOptionWithData(fitText(UIFont.Small, currentLabel,
            math.max(40, availableWidth - 28)), {
            value = currentValue, label = currentLabel, command = nil,
        }, currentLabel)
        combo.selected = #(combo.options or {})
    end
    local first = options and options[1] or nil
    local availabilityCommand = first and (first.command or command) or command
    local availabilityPayload = {}
    local firstKey = first and (first.payloadKey or (availabilityCommand == command and payloadKey))
    if firstKey then
        availabilityPayload[firstKey] = first.id
    elseif first and type(first.payload) == "table" then
        availabilityPayload = first.payload
    end
    local row = self.root and self.root.selectedRow or nil
    local enabled, reasonKey, reasonArgument = UI.commandAvailability(
        row, availabilityCommand,
        tableHasEntries(availabilityPayload) and availabilityPayload or nil)
    combo:setEnabled(enabled)
    combo.scAvailabilityCommand = availabilityCommand
    combo.scAvailabilityPayload = tableHasEntries(availabilityPayload)
        and availabilityPayload or nil
    combo.tooltip = enabled and UI.text(tooltipKey or labelKey)
        or (reasonArgument ~= nil and UI.text(reasonKey, reasonArgument) or UI.text(reasonKey))
    panel:addChild(combo)
    if SC.Guidance and command=="set_base_role" then SC.Guidance.control(combo,"job",panel) end
    panel.scContentWidth = panel:getWidth()
    return y + metrics.buttonHeight + 4
end

local function selectedRowValue(detail, formatter)
    return function()
        local row = detail.root and detail.root.selectedRow or nil
        return formatter(row or {})
    end
end

function SCUIDetail:refreshValues()
    if SC.UINotebook and (self.tab == "notebook" or self.tab == "more")
        and not SC.UINotebook.refresh(self) then return false end
    if (self.tab == "expeditions" or self.tab == "groups"
            and SC.HomeTrip and SC.HomeTrip.current and SC.HomeTrip.current())
        and SC.UIExpeditions.refreshZoom(self) ~= true then
        return false
    end
    for _, binding in ipairs(self.infoBindings or {}) do
        local ok, value = pcall(binding.provider)
        if not ok then return false end
        local textValue = UI.text(binding.labelKey, value or unknownValue())
        local lines = UI.wrapText(UIFont.Small, textValue, binding.maximumWidth)
        if #lines ~= #(binding.labels or {}) then return false end
        for index, line in ipairs(lines) do
            local label = binding.labels[index]
            if type(label.setName) == "function" then label:setName(line)
            else label.name = line end
            label.tooltip = textValue
        end
    end
    local row = self.root and self.root.selectedRow or nil
    if (self.tab == "loadout" or self.tab == "orders") and self.scPatient ~= patient(row) then return false end
    for _, control in ipairs(self.content and self.content.childrenInOrder or {}) do
        if control.scRowField ~= nil and control.isCombobox == true then
            local value = row and row[control.scRowField] or control.scValue
            selectComboValue(control, value)
            control.scValue = value
            local enabled, reasonKey, reasonArgument = UI.commandAvailability(
                row, control.scAvailabilityCommand, control.scAvailabilityPayload)
            if type(control.setEnabled) == "function" then control:setEnabled(enabled) end
            control.tooltip = enabled and control.scLabel
                or (reasonArgument ~= nil and UI.text(reasonKey, reasonArgument)
                    or UI.text(reasonKey))
        elseif control.scRowField ~= nil and type(control.setSelected) == "function" then
            local selected = row and row[control.scRowField] == true or false
            control:setSelected(1, selected)
            local enabled, reasonKey, reasonArgument = UI.commandAvailability(
                row, control.scAvailabilityCommand,
                { enabled = selected, scope = control.scScope })
            if type(control.disableOption) == "function" and control.scOptionLabel then
                control:disableOption(control.scOptionLabel, enabled ~= true)
            end
            control.tooltip = enabled and control.scLabel
                or (reasonArgument ~= nil and UI.text(reasonKey, reasonArgument)
                    or UI.text(reasonKey))
        elseif control.scCare then
            if not row or row.actor ~= control.scCare.actor or row.id ~= control.scCare.id
                or self.scCarePlayer ~= playerForUI() then return false end
            self:refreshCareButton(control)
        elseif control.scCommand ~= nil then
            if control.scPayloadProvider then
                local ok, payload = pcall(control.scPayloadProvider)
                if not ok then return false end
                control.scPayload = payload
            end
            local enabled, reasonKey, reasonArgument = UI.commandAvailability(
                row, control.scCommand, control.scPayload)
            if type(control.setEnable) == "function" then control:setEnable(enabled) end
            control.enable = enabled
            control.tooltip = enabled and control.scLabel
                or (reasonArgument ~= nil and UI.text(reasonKey, reasonArgument)
                    or UI.text(reasonKey))
        end
    end
    return true
end

function SCUIDetail:addSignal(panel, y, labelKey, signal)
    local metrics = self.metrics or UI.layoutMetrics()
    local availableWidth = math.max(100, panel:getWidth() - 28)
    local fullLabel = UI.text(labelKey)
    local buttonWidth = availableWidth
    local visibleLabel = fitText(UIFont.Small, fullLabel, math.max(40, buttonWidth - 16))
    local button = ISButton:new(8, y, buttonWidth, metrics.buttonHeight, visibleLabel, self, onSignalButton)
    button:initialise()
    makeButtonTranslucent(button)
    button:setWidth(buttonWidth)
    button.scSignal = signal
    button.scLabel = fullLabel
    local enabled, reasonKey = UI.signalAvailability(self.root, signal)
    if button.setEnable then
        button:setEnable(enabled)
    end
    button.enable = enabled
    button.tooltip = enabled and fullLabel or UI.text(reasonKey)
    panel:addChild(button)
    panel.scContentWidth = panel:getWidth()
    return y + metrics.buttonHeight + 4
end

function SCUIDetail:addCrisisAction(panel, y, labelKey, crisisId, outcome, action, revision, subjectName, watchSelected)
    local metrics = self.metrics or UI.layoutMetrics()
    local label = UI.text(watchSelected and "UI_SC_Base_Outcome_watch_current" or labelKey)
    local width = math.max(100, panel:getWidth() - 28)
    local visibleLabel = fitText(UIFont.Small, label, math.max(40, width - 16))
    local button = ISButton:new(8, y, width, metrics.buttonHeight, visibleLabel, self, onCrisisButton)
    button:initialise()
    makeButtonTranslucent(button)
    button.scCrisisId, button.scOutcome = crisisId, outcome
    button.scCrisisAction = action or "choose"
    button.scDecisionRevision, button.scSubjectName = revision, subjectName
    button.scLabel = label
    button:setEnable(watchSelected ~= true)
    button.tooltip = watchSelected and UI.text("UI_SC_Base_Outcome_watch_current_hint") or label
    panel:addChild(button)
    panel.scContentWidth = panel:getWidth()
    return y + metrics.buttonHeight + 4
end

function SCUIDetail:addBaseToggle(panel, y, labelKey, policyKey, selected)
    local metrics = self.metrics or UI.layoutMetrics()
    local width = math.max(100, panel:getWidth() - 28)
    local label = UI.text(labelKey)
    local boxHeight = math.max(18, metrics.fontHeight)
    local tickBox = ISTickBox:new(12, y, width, boxHeight, "", self,
        onBaseToggle, policyKey)
    tickBox.keepOnScreen = false
    tickBox:initialise()
    tickBox.background = false
    local labelX = 12 + tickBox.boxSize + tickBox.textGap
    local lines = UI.wrapText(UIFont.Small, label,
        math.max(40, width - tickBox.boxSize - tickBox.textGap))
    tickBox:addOption(lines[1], policyKey)
    tickBox:setSelected(1, selected == true)
    tickBox.scSelected = selected == true
    local remote = SC.BaseWatch and SC.BaseWatch.isRemote(playerForUI())
    local enabled = SC.BaseLife and type(SC.BaseLife.setPolicy) == "function"
        and not remote
    tickBox:disableOption(lines[1], not enabled)
    tickBox.enable = enabled == true
    tickBox.tooltip = remote and UI.text("UI_SC_BaseWatch_RadioOnly") or nil
    panel:addChild(tickBox)
    -- Show the entire policy name without a floating tooltip over stock rows.
    -- Continuations align with the native checkbox's first text line.
    local lineY = y + tickBox:getHeight()
    for index = 2, #lines do
        local tint = enabled and 0.7 or 0.5
        local continuation = ISLabel:new(labelX, lineY, metrics.fontHeight,
            lines[index], tint, tint, tint, 1, UIFont.Small, true)
        continuation:initialise()
        panel:addChild(continuation)
        lineY = lineY + metrics.infoLineHeight
    end
    panel.scContentWidth = panel:getWidth()
    return math.max(y + metrics.buttonHeight, lineY) + 8
end

function SCUIDetail:addBasePolicySelector(panel, y, labelKey, policyKey, current, options)
    local metrics = self.metrics or UI.layoutMetrics()
    local width = math.max(100, panel:getWidth() - 28)
    local combo = ISComboBox:new(8, y, width, metrics.buttonHeight,
        self, onBasePolicySelector)
    combo:initialise()
    combo:instantiate()
    combo.backgroundColor = { r = 0.035, g = 0.04, b = 0.035,
        a = configuredOpacity(0.88, 0.22, 0.78) }
    combo.backgroundColorMouseOver = { r = 0.28, g = 0.30, b = 0.25,
        a = configuredOpacity(1.18, 0.48, 0.9) }
    combo.scPolicyKey, combo.scValue = policyKey, current
    for index, option in ipairs(options or {}) do
        local label = UI.text(option.key)
        combo:addOptionWithData(fitText(UIFont.Small, label,
            math.max(40, width - 28)), { value = option.id }, label)
        if option.id == current then combo.selected = index end
    end
    combo.tooltip = UI.text(labelKey)
    panel:addChild(combo)
    panel.scContentWidth = panel:getWidth()
    return y + metrics.buttonHeight + 4
end

local function onBaseWatchLeaderChanged(target, combo)
    if combo == nil or combo.selected == nil then return end
    local option = combo:getOptionData(combo.selected)
    if type(option) == "table" then target.baseWatchLeaderId = option.id end
end

local function onBaseWatchButton(target, button)
    local watch = SC.BaseWatch
    if watch == nil then return end
    local action = button.scBaseWatchAction
    if action == "start" and SC.HomeTrip and SC.HomeTrip.current and SC.HomeTrip.current() then
        setButtonFeedback(target, UI.text("UI_SC_HomeTrip_NoViewTrip"), false)
        return
    end
    local ok, accepted, reason = pcall(function()
        if action == "start" then
            return watch.start(target.baseWatchLeaderId)
        elseif action == "cancel" then
            return watch.cancelBeforeDeparture()
        elseif action == "status" then
            return watch.sendRadio(playerForUI(), "status")
        elseif action == "defense" then
            return watch.sendRadio(playerForUI(), "defense",
                button.scBaseWatchValue)
        end
        return false, "unsupported_base_watch_action"
    end)
    local messages = {
        base_watch_started = "UI_SC_BaseWatch_Started",
        base_watch_finished = "UI_SC_BaseWatch_Finished",
        base_watch_leader_unavailable = "UI_SC_BaseWatch_NoLeader",
        player_not_at_base = "UI_SC_BaseWatch_PlayerAtBase",
        expedition_uses_companion_view = "UI_SC_BaseWatch_ViewBusy",
        companion_view_in_use = "UI_SC_BaseWatch_ViewBusy",
        base_watch_return_not_ready = "UI_SC_BaseWatch_Joining",
        base_watch_radio_no_ack = "UI_SC_BaseWatch_NoAck",
        base_watch_report_not_received = "UI_SC_BaseWatch_NoAck",
        base_watch_radio_unavailable = "UI_SC_BaseWatch_RadioUnavailable",
        local_view_restore_bridge_unavailable = "UI_SC_View_BridgeUpdateRequired",
        local_view_restore_event_unavailable = "UI_SC_View_RenderUnavailable",
    }
    local message = messages[reason] and UI.text(messages[reason])
        or (ok and accepted == true and type(reason) == "string"
            and string.sub(reason, 1, 11) ~= "base_watch_" and reason)
        or (ok and accepted == true and UI.text("UI_SC_BaseWatch_Accepted"))
        or UI.text("UI_SC_Base_ActionFailed", tostring(reason or accepted))
    setButtonFeedback(target, message, ok and accepted == true)
    UI.refresh()
end

function SCUIDetail:addBaseWatchAction(panel, y, labelKey, action, value)
    local metrics = self.metrics or UI.layoutMetrics()
    local width = math.max(100, panel:getWidth() - 28)
    local label = UI.text(labelKey)
    local button = ISButton:new(8, y, width, metrics.buttonHeight,
        fitText(UIFont.Small, label, math.max(40, width - 16)), self,
        onBaseWatchButton)
    button:initialise()
    makeButtonTranslucent(button)
    button.scBaseWatchAction = action
    button.scBaseWatchValue = value
    button.tooltip = label
    if action == "start" and SC.HomeTrip and SC.HomeTrip.current and SC.HomeTrip.current() then
        button.enable = false
        if button.setEnable then button:setEnable(false) end
        button.tooltip = UI.text("UI_SC_HomeTrip_NoViewTrip")
    end
    panel:addChild(button)
    panel.scContentWidth = panel:getWidth()
    return y + metrics.buttonHeight + 4
end

function SCUIDetail:buildBaseWatch(panel, y)
    local watch = SC.BaseWatch
    if watch == nil then return y end
    y = self:addSection(panel, y + 4, "UI_SC_BaseWatch_Section")
    local view = watch.describe()
    if view then
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
            UI.text("UI_SC_BaseWatch_Active", view.leaderName))
        if view.restoring then
            y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                UI.text("UI_SC_BaseWatch_Restoring"))
        elseif view.joining then
            y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                UI.text("UI_SC_BaseWatch_Joining"))
        elseif view.coverageLost then
            y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                UI.text("UI_SC_BaseWatch_CoverageLost"))
        elseif view.departed then
            y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                UI.text("UI_SC_BaseWatch_ReturnHint"))
        else
            y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                UI.text("UI_SC_BaseWatch_DepartHint"))
            if not view.joining then
                y = self:addBaseWatchAction(panel, y,
                    "UI_SC_BaseWatch_Cancel", "cancel")
            end
        end
        if view.technicalIssue and not view.restoring then
            y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                UI.text("UI_SC_BaseWatch_Technical", view.technicalIssue))
        end
        if view.lastReport then
            y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                view.lastReport)
        end
        if watch.isRemote(playerForUI()) and SC.RadioOrdersUI then
            y = SC.RadioOrdersUI.addCardButton(panel, y, "watch")
        elseif watch.isRemote(playerForUI()) then
            y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                watch.radioAvailable(playerForUI())
                    and UI.text("UI_SC_BaseWatch_RadioReady")
                    or UI.text("UI_SC_BaseWatch_RadioUnavailable"))
            y = self:addBaseWatchAction(panel, y,
                "UI_SC_BaseWatch_Status", "status")
            for _, policy in ipairs({
                { "rotation", "UI_SC_Base_Defense_rotation" },
                { "role_based", "UI_SC_Base_Defense_role_based" },
                { "all_hands", "UI_SC_Base_Defense_all_hands" },
            }) do
                y = self:addBaseWatchAction(panel, y, policy[2],
                    "defense", policy[1])
            end
            y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                UI.text("UI_SC_BaseWatch_RadioOnly"))
        end
        return y
    end
    if SC.HomeTrip and SC.HomeTrip.current and SC.HomeTrip.current() then
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message", UI.text("UI_SC_HomeTrip_NoViewTrip"))
        return self:addBaseWatchAction(panel, y, "UI_SC_BaseWatch_Start", "start")
    end
    local candidates = watch.candidates()
    if #candidates == 0 then
        return self:addInformationLine(panel, y, "UI_SC_Info_Message",
            UI.text("UI_SC_BaseWatch_NoLeader"))
    end
    local selected = false
    for _, candidate in ipairs(candidates) do
        if candidate.id == self.baseWatchLeaderId then selected = true break end
    end
    if not selected then self.baseWatchLeaderId = candidates[1].id end
    local metrics = self.metrics or UI.layoutMetrics()
    local combo = ISComboBox:new(8, y,
        math.max(100, panel:getWidth() - 28), metrics.buttonHeight,
        self, onBaseWatchLeaderChanged)
    combo:initialise()
    combo:instantiate()
    for index, candidate in ipairs(candidates) do
        combo:addOptionWithData(fitText(UIFont.Small, candidate.name,
            math.max(40, combo:getWidth() - 28)), { id = candidate.id },
            candidate.name)
        if candidate.id == self.baseWatchLeaderId then combo.selected = index end
    end
    combo.tooltip = UI.text("UI_SC_BaseWatch_Select")
    panel:addChild(combo)
    y = y + metrics.buttonHeight + 4
    y = self:addBaseWatchAction(panel, y,
        "UI_SC_BaseWatch_Start", "start")
    return self:addInformationLine(panel, y, "UI_SC_Info_Message",
        UI.text("UI_SC_BaseWatch_NoRadioHint"))
end

function SCUIDetail:buildProductionSection(panel, y, base, row)
    y = self:addSection(panel, y + 4, "UI_SC_Base_Section_Production")
    y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
        UI.text("UI_SC_Base_AutonomousProductionHint"))
    for index, order in ipairs(base.productionOrders or {}) do
        if index > 6 then break end
        local label = PRODUCTION_OPERATION_KEYS[order.operation]
            and UI.text(PRODUCTION_OPERATION_KEYS[order.operation])
            or UI.humanize(order.operation)
        local unit = PRODUCTION_UNIT_KEYS[order.unit]
            and UI.text(PRODUCTION_UNIT_KEYS[order.unit]) or tostring(order.unit or "")
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
            UI.text("UI_SC_Base_ProductionProgress", label, order.completed,
                order.requested, unit, UI.humanize(order.state)))
        if order.operation == "collect_bodies" then
            for _, zone in ipairs(base.zoneRows or {}) do
                if zone.id == order.zoneId then
                    local key = zone.kind == "pyre" and "UI_SC_Base_ProductionBurnAt"
                        or "UI_SC_Base_ProductionBuryAt"
                    y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                        UI.text(key, Format.baseZoneLabel(zone, UI.text)))
                    break
                end
            end
        end
        if order.blocker then
            y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                UI.text("UI_SC_Base_ProductionBlocker", UI.humanize(order.blocker)))
        end
    end
    for index, order in ipairs(base.workOrders or {}) do
        if index > 4 then break end
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
            UI.text("UI_SC_Base_GatherProgress", UI.humanize(order.material),
                order.delivered, order.requested, order.carried or 0,
                UI.humanize(order.state)))
    end
    return y
end
function SCUIDetail:addBaseManagementAction(panel, y, label, action, payload, confirmation)
    local metrics = self.metrics or UI.layoutMetrics()
    local width = math.max(100, panel:getWidth() - 28)
    local button = ISButton:new(8, y, width, metrics.buttonHeight,
        fitText(UIFont.Small, label, math.max(40, width - 16)), self,
        onBaseManagementButton)
    button:initialise()
    makeButtonTranslucent(button)
    button.scBaseAction, button.scBasePayload = action, payload
    button.scConfirm, button.scLabel, button.tooltip = confirmation, label, label
    panel:addChild(button)
    panel.scContentWidth = panel:getWidth()
    return y + metrics.buttonHeight + 4
end

function SCUIDetail:addBaseRecordSelector(panel, y, labelKey, current, options,
        action, recordId, payloadKey)
    local metrics = self.metrics or UI.layoutMetrics()
    local width = math.max(100, panel:getWidth() - 28)
    local combo = ISComboBox:new(8, y, width, metrics.buttonHeight,
        self, onBaseRecordSelector)
    combo:initialise()
    combo:instantiate()
    combo.backgroundColor = { r = 0.035, g = 0.04, b = 0.035,
        a = configuredOpacity(0.88, 0.22, 0.78) }
    combo.backgroundColorMouseOver = { r = 0.28, g = 0.30, b = 0.25,
        a = configuredOpacity(1.18, 0.48, 0.9) }
    combo.scValue, combo.scBaseAction = current, action
    combo.scRecordId, combo.scPayloadKey = recordId, payloadKey
    local selected = false
    for index, option in ipairs(options or {}) do
        local label = UI.text(option.key)
        local fullLabel = UI.text(labelKey, label)
        combo:addOptionWithData(fitText(UIFont.Small, fullLabel,
            math.max(40, width - 28)), { value = option.id }, fullLabel)
        if option.id == current then combo.selected, selected = index, true end
    end
    if not selected then
        local label = tostring(current)
        local fullLabel = UI.text(labelKey, label)
        combo:addOptionWithData(fitText(UIFont.Small, fullLabel,
            math.max(40, width - 28)), { value = current }, fullLabel)
        combo.selected = #(combo.options or {})
    end
    combo.tooltip = UI.text(labelKey, UI.stateText(current))
    panel:addChild(combo)
    panel.scContentWidth = panel:getWidth()
    return y + metrics.buttonHeight + 4
end

function SCUIDetail:addAutonomyAction(panel, y, labelKey, choice)
    local metrics = self.metrics or UI.layoutMetrics()
    local label = UI.text(labelKey)
    local width = math.max(100, panel:getWidth() - 28)
    local visibleLabel = fitText(UIFont.Small, label, math.max(40, width - 16))
    local button = ISButton:new(8, y, width, metrics.buttonHeight, visibleLabel, self, onAutonomyButton)
    button:initialise()
    makeButtonTranslucent(button)
    button.scAutonomyChoice, button.scLabel = choice, label
    button.tooltip = label
    panel:addChild(button)
    panel.scContentWidth = panel:getWidth()
    return y + metrics.buttonHeight + 4
end

function SCUIDetail:addFactionAction(panel, y, labelKey, action, factionId)
    local metrics = self.metrics or UI.layoutMetrics()
    local width = math.max(100, panel:getWidth() - 28)
    local label = UI.text(labelKey)
    local button = ISButton:new(8, y, width, metrics.buttonHeight,
        fitText(UIFont.Small, label, math.max(40, width - 16)), self, onFactionButton)
    button:initialise()
    makeButtonTranslucent(button)
    button.scFactionAction, button.scFactionId, button.scLabel = action, factionId, label
    button.tooltip = label
    panel:addChild(button)
    panel.scContentWidth = panel:getWidth()
    return y + metrics.buttonHeight + 4
end

function SCUIDetail:addSupportAction(panel, y, labelKey, action)
    local metrics = self.metrics or UI.layoutMetrics()
    local width = math.max(100, panel:getWidth() - 28)
    local label = UI.text(labelKey)
    local button = ISButton:new(8, y, width, metrics.buttonHeight,
        fitText(UIFont.Small, label, math.max(40, width - 16)), self, onSupportButton)
    button:initialise()
    makeButtonTranslucent(button)
    button.scSupportAction, button.scLabel = action, label
    button.tooltip = label
    panel:addChild(button)
    panel.scContentWidth = panel:getWidth()
    return y + metrics.buttonHeight + 4
end

function SCUIDetail:addTradeChoice(panel, y, side, factionId, row, selected)
    local metrics = self.metrics or UI.layoutMetrics()
    local width = math.max(100, panel:getWidth() - 28)
    local name = SC.GameplayUtil and SC.GameplayUtil.itemName
        and SC.GameplayUtil.itemName(row.item) or UI.humanize(row.type)
    if row.source == "stash" then name = UI.text("UI_SC_Faction_StashRow", name) end
    local tick = ISTickBox:new(12, y, width, math.max(18, metrics.fontHeight), "",
        self, onTradeChoice, side, factionId)
    tick.keepOnScreen = false
    tick:initialise()
    tick.background = false
    local label = fitText(UIFont.Small,
        tostring(name) .. " | value " .. tostring(row.value or 0),
        math.max(40, width - tick.boxSize - tick.textGap))
    tick:addOption(label, row.item)
    tick:setSelected(1, selected == true)
    tick.scTradeRow = row
    tick.tooltip = tostring(name) .. " | trade value " .. tostring(row.value or 0)
    panel:addChild(tick)
    panel.scContentWidth = panel:getWidth()
    return y + math.max(metrics.buttonHeight, tick:getHeight()) + 2
end

local function onTalkLinkButton(target)
    if target.root then target.root:setSelectedTab("talk", true) end
end

local function onTalkTopicButton(target, button)
    target.talkTopic = button.scTalkTopic
    target:rebuild()
end

local function onTalkOrdersButton(target)
    if target.root then target.root:setSelectedTab("orders", true) end
end

function SCUIDetail:addTalkLink(panel, y)
    local metrics = self.metrics or UI.layoutMetrics()
    local title = UI.text("UI_SC_Talk_Open")
    local width = math.max(100, panel:getWidth() - 28)
    local button = ISButton:new(8, y, width,
        metrics.buttonHeight, fitText(UIFont.Small, title,
            math.max(40, width - 16)), self, onTalkLinkButton)
    button:initialise()
    makeButtonTranslucent(button)
    button.tooltip = title
    panel:addChild(button)
    return y + metrics.buttonHeight + 4
end

function SCUIDetail:buildTalk(panel, row)
    local y = 7
    if not row then
        return self:addInformationLine(panel, y, "UI_SC_Info_Message",
            UI.text("UI_SC_NoSelection"))
    end
    local metrics = self.metrics or UI.layoutMetrics()
    y = self:addSection(panel, y, "UI_SC_Section_Talk")
    local topic = self.talkTopic or "check_in"
    -- Keep the topic row inside the same scrollbar gutter as the actions below.
    local topicWidth = math.floor((panel:getWidth() - 28) / #SC.Interaction.categories)
    for index, category in ipairs(SC.Interaction.categories) do
        local title = UI.text(category.key)
        local button = ISButton:new(8 + (index - 1) * topicWidth, y,
            topicWidth - 2, metrics.buttonHeight,
            fitText(UIFont.Small, title, topicWidth - 12), self, onTalkTopicButton)
        button:initialise()
        makeButtonTranslucent(button)
        button.scTalkTopic = category.id
        button.tooltip = title
        if topic == category.id then
            button.backgroundColor = { r = 0.34, g = 0.38, b = 0.27, a = 0.8 }
        end
        panel:addChild(button)
    end
    y = y + metrics.buttonHeight + 6
    for _, choice in ipairs(SC.Interaction.choices(topic, row)) do
        local descriptor = SC.Interaction.descriptor(choice.action)
        y = self:addCommand(panel, y, descriptor.key, choice.action)
    end
    -- Add-on conversation topics filed under this topic.
    if SC.AddonDialogueTopics then y = SC.AddonDialogueTopics.build(self, panel, y, row, topic) end
    if SC.UISocial then y = SC.UISocial.build(self, panel, y + 4, row) end
    local portraitY = y
    local portraitHeight = 104
    local portraitDrawn = false
    if row.actor and ISUI3DModel then
        local ok = pcall(function()
            local portrait = ISUI3DModel:new(8, y, 70, 100)
            panel:addChild(portrait)
            portrait:setCharacter(row.actor)
            portrait:setIsometric(false)
            portrait:setDirection(IsoDirections.S)
            portrait:setDoRandomExtAnimations(false)
            portrait:setState("idle")
            portrait:setZoom(-3)
            portrait:setYOffset(0)
        end)
        portraitDrawn = ok
    end
    if not portraitDrawn then
        local fallback = ISLabel:new(28, y + 20, metrics.fontHeight, "?",
            0.78, 0.78, 0.68, 1, UIFont.Medium, true)
        fallback:initialise()
        panel:addChild(fallback)
    end
    for _, value in ipairs({
        row.name or unknownValue(),
        UI.text("UI_SC_Roster_Activity", UI.activityText(row)),
        UI.text("UI_SC_Info_CurrentNeed", UI.stateText(row.currentNeed)),
        UI.text("UI_SC_Info_Relationship", UI.stateText(row.relationshipTier)),
    }) do
        local available = math.max(50, panel:getWidth() - 102)
        local header = ISLabel:new(86, y, metrics.fontHeight,
            fitText(UIFont.Small, value, available), 0.88, 0.89, 0.83, 1,
            UIFont.Small, true)
        header:initialise()
        header.tooltip = value
        panel:addChild(header)
        y = y + metrics.infoLineHeight
    end
    y = math.max(portraitY + portraitHeight, y) + 6
    local conversation = SC.Interaction.state(row.id)
    y = self:addSection(panel, y + 4, "UI_SC_Talk_Recent")
    if conversation.state ~= "idle" then
        local stateKeys = {
            approaching = "UI_SC_Talk_State_approaching",
            replied = "UI_SC_Talk_State_replied",
            interrupted = "UI_SC_Talk_State_interrupted",
        }
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
            UI.text(stateKeys[conversation.state] or "UI_SC_Talk_State_interrupted"))
    end
    if #conversation.lines == 0 then
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
            UI.text("UI_SC_Talk_Empty"))
    else
        -- Keep the latest reply at the top of the recent words list.
        for index = #conversation.lines, 1, -1 do
            local line = conversation.lines[index]
            local speaker = line.speaker == "player" and UI.text("UI_SC_Talk_You")
                or line.speaker == "companion" and row.name
                or UI.text("UI_SC_Talk_System")
            y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                tostring(speaker) .. ": " .. tostring(line.text))
        end
    end
    if row.recruited ~= true then return y end
    local ordersTitle = UI.text("UI_SC_Talk_OpenOrders")
    local ordersWidth = math.max(100, panel:getWidth() - 28)
    local orders = ISButton:new(8, y + 4, ordersWidth,
        metrics.buttonHeight, fitText(UIFont.Small, ordersTitle,
            math.max(40, ordersWidth - 16)), self,
        onTalkOrdersButton)
    orders:initialise()
    makeButtonTranslucent(orders)
    orders.tooltip = ordersTitle
    panel:addChild(orders)
    y = y + metrics.buttonHeight + 8
    return y
end

function SCUIDetail:buildStatus(panel, row)
    local y = 7
    local notice = self.root and PanelLayout.notice(self.root.layoutStorageState)
    if notice then
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message", UI.text(notice))
    end
    if SC.UIAttention then y = SC.UIAttention.build(self, panel, y, row) end
    if SC.UIGuidance then y=SC.UIGuidance.build(self,panel,y) end
    if row and row.recruited ~= true and SC.UISocial then
        y = SC.UISocial.addJoiningLink(self, panel, y, row)
        y = y + 4
    end
    -- Requests are time-sensitive, so they stay above the general readout.
    if row and type(row.pendingRequest) == "table"
        and row.pendingRequest.kind == "supply_run" then
        y = self:addSection(panel, y, "UI_SC_Section_Request")
        y = self:addInformationLine(panel, y, "UI_SC_Info_Request",
            UI.text("UI_SC_Request_SupplyRun"))
        y = self:addAutonomyAction(panel, y, "UI_SC_Request_Soon", "soon")
        y = self:addAutonomyAction(panel, y, "UI_SC_Request_ComeWithMe", "come_with_me")
        y = self:addAutonomyAction(panel, y, "UI_SC_Request_NotNow", "not_now")
        y = self:addAutonomyAction(panel, y, "UI_SC_Request_CannotSpare", "cannot_spare")
        y = y + 4
    end
    y = self:addSection(panel, y, "UI_SC_Section_Status")
    if blockedReturn() then
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message", UI.text("UI_SC_Rescue_ReturnBlocked"),
            { wrapWords = true })
        if not row then return y end
    end
    local data = row and row.actor and SC.GameplayUtil.modData(row.actor)
    if data and data.LF_LootReturnPending and SC.BaseLife and SC.BaseLife.isInside(row.actor) then
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message", UI.text("UI_SC_Loot_Pending"))
        y = self:addSupportAction(panel, y, "UI_SC_Loot_Retry", "loot_retry")
    end
    if not row then
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message", UI.text("UI_SC_NoSelection"))
    else
        y = self:addInformationLine(panel, y, "UI_SC_Info_Name",
            selectedRowValue(self, function(value) return value.name end))
        y = self:addInformationLine(panel, y, "UI_SC_Info_Health",
            selectedRowValue(self, function(value) return UI.healthText(value.health) end))
        y = self:addInformationLine(panel, y, "UI_SC_Info_Hunger",
            selectedRowValue(self, function(value)
                return numericText((tonumber(value.hunger) or 0) * 100, 0) .. "%"
            end))
        y = self:addInformationLine(panel, y, "UI_SC_Info_Thirst",
            selectedRowValue(self, function(value)
                return numericText((tonumber(value.thirst) or 0) * 100, 0) .. "%"
            end))
        y = self:addInformationLine(panel, y, "UI_SC_Info_Stamina",
            selectedRowValue(self, function(value) return UI.statPercentText(value.endurance) end))
        y = self:addInformationLine(panel, y, "UI_SC_Info_Tiredness",
            selectedRowValue(self, function(value) return UI.statPercentText(value.fatigue) end))
        y = self:addInformationLine(panel, y, "UI_SC_Info_CurrentAction",
            selectedRowValue(self, function(value)
                return UI.actionSummaryText(value.actionSummary)
            end))
        local actionFailure = UI.actionFailureText(row.actionSummary)
        if actionFailure then
            y = self:addInformationLine(panel, y, "UI_SC_Feedback_why_paused",
                selectedRowValue(self, function(value)
                    return UI.actionFailureText(value.actionSummary)
                end))
        end
        if row.actionSummary and row.actionSummary.lastFailure then
            local metrics = self.metrics or UI.layoutMetrics()
            local toggle = ISButton:new(8, y, math.max(100, panel:getWidth() - 28), metrics.buttonHeight,
                UI.text("UI_SC_Feedback_recent"), nil, function()
                    UI._recentProblems = not UI._recentProblems
                    if UI.instance and UI.instance.detail then UI.instance.detail:rebuild(true) end
                end)
            toggle:initialise(); panel:addChild(toggle)
            y = y + metrics.buttonHeight + 5
            if UI._recentProblems then
                local recent = row.actor and SC.ActionSupervisor and SC.ActionSupervisor.history(row.actor, 20)
                    or { row.actionSummary.lastFailure }
                local shown = 0
                for index = #recent, 1, -1 do
                    local event = recent[index]
                    if event.event == "failed" or event == row.actionSummary.lastFailure then
                        y = self:addInformationLine(panel, y, "UI_SC_Info_Message", actionTitle(event)
                            .. ": " .. SC.ActionFeedback.describe(SC.ActionFeedback.reason(event.reason)))
                        shown = shown + 1
                        if shown == 3 then break end
                    end
                end
            end
        end
        y = self:addInformationLine(panel, y, "UI_SC_Info_Order",
            selectedRowValue(self, UI.orderText))
        y = self:addInformationLine(panel, y, "UI_SC_Info_Intent",
            selectedRowValue(self, function(value)
                return UI.activityText(value, value.intent)
            end))
        if row.combatPlan then
            y = self:addInformationLine(panel, y, "UI_SC_Info_CombatPlan",
                selectedRowValue(self, function(value) return value.combatPlan end))
        end
        y = self:addInformationLine(panel, y, "UI_SC_Info_Distance",
            selectedRowValue(self, function(value) return UI.distanceText(value.distance) end))
        y = self:addSection(panel, y + 4, "UI_SC_Section_RelationshipSummary")
        y = self:addInformationLine(panel, y, "UI_SC_Info_Mood",
            selectedRowValue(self, function(value) return UI.stateText(value.mood) end))
        y = self:addInformationLine(panel, y, "UI_SC_Info_Relationship",
            selectedRowValue(self, function(value)
                return UI.stateText(value.relationshipTier)
            end))
        y = self:addInformationLine(panel, y, "UI_SC_Info_CurrentNeed",
            selectedRowValue(self, function(value) return UI.stateText(value.currentNeed) end))
        y = self:addInformationLine(panel, y, "UI_SC_Info_RecentMemory",
            selectedRowValue(self, function(value) return UI.summaryText(value.recentMemory) end))
        if type(row.grief) == "table" then
            y = self:addInformationLine(panel, y, "UI_SC_Info_Grief",
                selectedRowValue(self, function(value)
                    local grief = value.grief or {}
                    return UI.text("UI_SC_Info_GriefValue",
                        grief.subjectDisplayName or grief.subjectName or unknownValue(),
                        UI.stateText(grief.stage),
                        numericText(grief.currentIntensity, 0))
                end))
        end
        if row.currentExpectation then
            y = self:addInformationLine(panel, y, "UI_SC_Info_Expectation",
                selectedRowValue(self, function(value)
                    return UI.stateText(value.currentExpectation)
                end))
        end
        if row.activeEpisode then
            y = self:addInformationLine(panel, y, "UI_SC_Info_MentalEpisode",
                selectedRowValue(self, function(value)
                    return UI.stateText(value.activeEpisode)
                end))
        end
    end
    y = self:addTalkLink(panel, y + 4)
    return y
end

function SCUIDetail:addBaseRoleSelector(panel, y, row, showAssignment)
    local life = SC.BaseLife
    local resident = life and life.resident and life.resident(row.id) or nil
    -- An off-duty companion retains their preference without holding a job.
    local assigned = resident and resident.duty == true and row.order == "base_duty"
    if showAssignment then
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
            UI.text("UI_SC_Base_Resident", row.name,
                UI.text(assigned and ("UI_SC_Base_JobRole_" .. resident.role)
                    or "UI_SC_Base_JobRole_unassigned"), UI.booleanText(assigned == true)))
    end
    y = self:addCommandSelector(panel, y, "UI_SC_Base_JobRoleSelector",
        assigned and resident.role or "off", BASE_JOB_ROLES, "set_base_role", "role",
        "UI_SC_Base_JobRoleHint")
    if assigned and resident.role == "corpsekeeper" then
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
            UI.text("UI_SC_Base_GravekeeperDisposalHint"))
    end
    if assigned and resident.role == "forager" then
        local status = SC.ForagerWork and SC.ForagerWork.status and SC.ForagerWork.status(row.id)
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
            UI.text("UI_SC_Base_ForagerStatus_" .. tostring(status or "forager_starting")))
    end
    local forager = life and life.suggestedForager and life.suggestedForager() or nil
    if forager then
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
            UI.text("UI_SC_Base_SuggestedForager", UI.displayName(forager, actorName(forager.actor))))
    end
    local suggestion = life and life.suggestedTrapper and life.suggestedTrapper() or nil
    if suggestion then
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
            UI.text("UI_SC_Base_SuggestedTrapper", UI.displayName(suggestion, actorName(suggestion.actor))))
    end
    return y
end

function SCUIDetail:addTrappingStatus(panel, y, row, trapping)
    if not trapping then return y end
    local life = SC.BaseLife
    local resident = row and life and life.resident and life.resident(row.id)
    if (trapping.set or 0) > 0 or resident and resident.role == "trapper" and resident.duty then
        return self:addInformationLine(panel, y, "UI_SC_Info_Message",
            UI.text("UI_SC_Base_TrappingSummary", trapping.set or 0,
                trapping.baited or 0, trapping.catches or 0))
    end
    return y
end

function SCUIDetail:buildOrders(panel)
    local y = 7
    local row = self.root and self.root.selectedRow or nil
    if SC.UIHomeTrip then
        local bottom, handled = SC.UIHomeTrip.buildOrders(self, panel, y, row)
        if handled then return bottom end
    end
    y = self:addSection(panel, y, "UI_SC_Section_DirectOrders")
    self.scPatient = patient(row)
    if self.scPatient then
        y = self:addInformationLine(panel, y, "UI_SC_Info_Order", UI.text("UI_SC_Rescue_OnHold"))
    else
        y = self:addCommandSelector(panel, y, "UI_SC_Select_MainOrder",
            row and row.order or nil, MAIN_ORDERS)
    end
    if row and SC.BaseLife and SC.BaseLife.active and SC.BaseLife.active() then
        y = self:addBaseRoleSelector(panel, y, row, false)
    end
    y = self:addCommand(panel, y, "UI_SC_Action_Regroup", "regroup", nil)
    y = self:addCommand(panel, y, "UI_SC_Action_Retreat", "retreat", nil)
    y = self:addSection(panel, y + 4, "UI_SC_Section_Movement")
    y = self:addCommandSelector(panel, y, "UI_SC_Select_FollowDistance",
        row and tonumber(row.followDistance) or 3, FOLLOW_DISTANCES,
        "set_follow_distance", "distance")
    y = self:addCommandSelector(panel, y, "UI_SC_Select_MovementMode",
        row and row.moveMode or "copy", MOVE_MODES, "set_move_mode", "mode")
    y = self:addSection(panel, y + 4, "UI_SC_Section_Combat")
    -- Doctrine controls engagement behaviour. Weapon preference is configured in
    -- Loadout, while Hold Fire remains an explicit hard override. "Apply to all"
    -- pushes only the doctrine to the whole squad (scope = team).
    y = self:addCommandSelector(panel, y, "UI_SC_Select_Combat",
        row and row.combatDoctrine or "close_defense", COMBAT_DOCTRINES,
        "set_combat_doctrine", "doctrine")
    y = self:addCommand(panel, y, "UI_SC_Action_ApplyToAll", "set_combat_doctrine",
        function()
            local current = self.root and self.root.selectedRow or nil
            return { doctrine = current and current.combatDoctrine or "close_defense",
                scope = "team" }
        end)
    y = self:addBooleanCommand(panel, y, "UI_SC_Toggle_HoldFire",
        "set_hold_fire", "holdFire", row and row.holdFire == true)
    y = self:addBooleanCommand(panel, y, "UI_SC_Toggle_FollowFanOut",
        "set_follow_fan_out", "followFanOut",
        row and row.followFanOut == true)
    y = self:addInformationLine(panel, y, "UI_SC_Orders_TargetHint",
        UI.text("UI_SC_Orders_TargetHintValue"))
    y = self:addSection(panel, y + 4, "UI_SC_Section_WorkAutonomy")
    y = self:addBooleanCommand(panel, y, "UI_SC_Toggle_Scavenging",
        "set_scavenge", "scavenge", row and row.scavenge == true)
    return y
end

function SCUIDetail:refreshCareButton(button)
    local ok, reason = SC.Interaction.careAvailable(button.scCare, self.scCarePlayer,
        self.scPatient, button.scChoice.action)
    button:setEnable(ok == true)
    button.tooltip = UI.text(ok and button.scChoice.key or reason or "UI_SC_Context_Changed")
end

function SCUIDetail:onCareButton(button)
    local row = self.root and self.root.selectedRow
    local bound = button.scCare
    if not row or row.actor ~= bound.actor or row.id ~= bound.id or playerForUI() ~= self.scCarePlayer then
        setButtonFeedback(self, UI.text("UI_SC_Context_Changed"), false)
        return
    end
    local ok, message = SC.Interaction.provideCare(bound, self.scCarePlayer, button.scPatient,
        button.scChoice.action)
    if message then setButtonFeedback(self, UI.text(message), ok) end
end

function SCUIDetail:addPatientActions(panel, y, row)
    self.scPatient, self.scCarePlayer = patient(row), playerForUI()
    if not self.scPatient then return y end
    local metrics = self.metrics or UI.layoutMetrics()
    local width = math.max(100, panel:getWidth() - 28)
    for _, choice in ipairs(self.scPatient) do
        local title = fitText(UIFont.Small, UI.text(choice.key), math.max(40, width - 16))
        local button = ISButton:new(8, y, width, metrics.buttonHeight, title, self, self.onCareButton)
        button:initialise()
        makeButtonTranslucent(button)
        button.scCare, button.scChoice = { id = row.id, actor = row.actor }, choice
        button.scPatient = self.scPatient
        self:refreshCareButton(button)
        panel:addChild(button)
        y = y + metrics.buttonHeight + 4
    end
    return y
end

function SCUIDetail:buildLoadout(panel, row)
    local y = 7
    -- Keep the primary inventory action visible even in the smallest detail pane.
    y = self:addCommand(panel, y, "UI_SC_Action_OpenInventory", "open_inventory", nil)
    y = self:addSection(panel, y, "UI_SC_Section_Health")
    if not row then
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message", UI.text("UI_SC_NoSelection"))
    else
        y = self:addInformationLine(panel, y, "UI_SC_Info_Health",
            selectedRowValue(self, function(value) return UI.healthText(value.health) end))
        y = self:addInformationLine(panel, y, "UI_SC_Info_Wounds",
            selectedRowValue(self, function(value) return UI.formatWounds(value.wounds) end))
        y = self:addInformationLine(panel, y, "UI_SC_Info_Knox",
            selectedRowValue(self, function(value) return UI.formatKnox(value.knox) end))
    end
    y = self:addCommand(panel, y, "UI_SC_Action_OpenHealth", "open_health", nil)
    y = self:addCommand(panel, y, "UI_SC_Action_Bandage", "bandage", nil)
    y = self:addPatientActions(panel, y, row)
    y = self:addSection(panel, y + 4, "UI_SC_Section_Gear")
    if row then
        y = self:addInformationLine(panel, y, "UI_SC_Info_EquippedWeapon",
            selectedRowValue(self, function(value)
                return value.equippedWeapon or UI.text("UI_SC_State_none")
            end))
        y = self:addInformationLine(panel, y, "UI_SC_Info_WeaponPriority",
            selectedRowValue(self, function(value)
                return UI.stateText(value.weaponPriority)
            end))
        y = self:addInformationLine(panel, y, "UI_SC_Info_Supplies",
            selectedRowValue(self, function(value) return UI.formatSupplies(value.supplies) end))
        if row and row.actor and SC.MedicKit and SC.Logistics.roleOf(row.actor)=="medic" then
            y = self:addInformationLine(panel,y,"UI_SC_Info_Message",function()
                local facts,message=SC.MedicKit.summary(row.actor)
                return UI.text(facts.kit and "UI_SC_MedicKit_Stock" or "UI_SC_MedicKit_Missing",
                    facts.kitDressings,facts.splints) .. (message and message~="medic_kit_ready"
                        and (" | " .. UI.stateText(message)) or "")
            end)
        end
        y = self:addInformationLine(panel, y, "UI_SC_Info_Ammunition",
            selectedRowValue(self, function(value)
                return UI.formatAmmunition(value.ammunition)
            end))
        y = self:addInformationLine(panel, y, "UI_SC_Info_Load",
            selectedRowValue(self, function(value)
                local textValue = numericText(value.loadWeight, 1) .. " / "
                    .. numericText(value.loadCapacity, 1) .. " ("
                    .. numericText((tonumber(value.loadRatio) or 0) * 100, 0) .. "%)"
                if value.loadRole then
                    textValue = textValue .. " | " .. UI.stateText(value.loadRole)
                end
                return textValue
            end))
    end
    y = self:addSection(panel, y + 4, "UI_SC_Section_WeaponPriority")
    y = self:addCommandSelector(panel, y, "UI_SC_Select_WeaponPriority",
        row and row.weaponPriority or "best", WEAPON_PRIORITIES,
        "set_weapon_priority", "priority")
    y = self:addSection(panel, y + 4, "UI_SC_Section_LoadPolicy")
    y = self:addBooleanCommand(panel, y, "UI_SC_Toggle_AllowOverload",
        "set_allow_overload", "allowOverload", row and row.allowOverload == true)
    y = self:addSection(panel, y + 4, "UI_SC_Section_Vehicle")
    y = self:addBooleanCommand(panel, y, "UI_SC_Toggle_RideWithPlayer",
        "set_ride_with_player", "rideWithPlayer", row and row.rideWithPlayer ~= false)
    if row and type(row.vehicleStatus) == "table" then
        y = self:addInformationLine(panel, y, "UI_SC_Info_VehicleStatus",
            selectedRowValue(self, function(value)
                local status = type(value.vehicleStatus) == "table"
                    and value.vehicleStatus.status or "on_foot"
                return UI.text("UI_SC_VehicleStatus_" .. tostring(status))
            end))
        if row.vehicleStatus.capacityWait == true then
            y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                selectedRowValue(self, function(value)
                    local status = value.vehicleStatus or {}
                    return UI.text("UI_SC_Vehicle_Waiting", status.assigned or 0,
                        status.capacity or 0, status.waiting or 0)
                end))
        elseif row.vehicleStatus.status == "approaching_vehicle" then
            y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                selectedRowValue(self, function(value)
                    local status = value.vehicleStatus or {}
                    return UI.text("UI_SC_Vehicle_Assigned", status.seat or "?",
                        status.assigned or 0, status.capacity or 0,
                        status.waiting or 0)
                end))
        end
        if row.vehicleStatus.status == "in_vehicle"
            and row.vehicleStatus.canExitNow == true then
            y = self:addCommand(panel, y, "UI_SC_Action_ExitVehicleNow",
                "exit_vehicle", nil)
        end
    end
    return y
end

-- Launcher handler: jump to a secondary view reachable from More.
local function onMoreButton(target, button)
    if target and target.root and type(target.root.setSelectedTab) == "function" then
        target.root:setSelectedTab(button.scMoreTab, true)
    end
end

local function onShowNicknames(_target, _index, selected)
    UI.setShowNicknames(selected)
end

local function onMoreBackButton(target)
    if target and target.root and type(target.root.setSelectedTab) == "function" then
        target.root:setSelectedTab("more", true)
    end
end

function SCUIDetail:addMoreNavigation(panel, y, titleKey)
    local metrics = self.metrics or UI.layoutMetrics()
    local width = math.max(100, panel:getWidth() - 28)
    local title = UI.text(titleKey)
    local breadcrumbText = UI.text("UI_SC_More_Breadcrumb", title)
    local breadcrumb = ISLabel:new(8, y, metrics.fontHeight,
        fitText(UIFont.Small, breadcrumbText, math.max(40, width - 16)),
        0.79, 0.73, 0.48, 1,
        UIFont.Small, true)
    breadcrumb:initialise()
    breadcrumb.tooltip = breadcrumbText
    panel:addChild(breadcrumb)
    y = y + metrics.sectionHeight
    local label = UI.text("UI_SC_More_Back")
    local button = ISButton:new(8, y, width, metrics.buttonHeight,
        fitText(UIFont.Small, label, math.max(40, width - 16)), self,
        onMoreBackButton)
    button:initialise()
    makeButtonTranslucent(button)
    button.tooltip = label
    panel:addChild(button)
    return y + metrics.buttonHeight + 8
end

function SCUIDetail:buildMore(panel, row)
    local y = 7
    y = self:addSection(panel, y, "UI_SC_Section_More")
    local metrics = self.metrics or UI.layoutMetrics()
    local width = math.max(100, panel:getWidth() - 28)
    local showLabel = UI.text("UI_SC_Nickname_Show")
    local show = ISTickBox:new(12, y, width, math.max(18, metrics.fontHeight), "",
        self, onShowNicknames)
    show.keepOnScreen = false
    show:initialise()
    show.background = false
    show:addOption(showLabel, "showNicknames")
    show:setSelected(1, UI.getSettings().showNicknames ~= false)
    show.tooltip = showLabel
    panel:addChild(show)
    y = y + math.max(metrics.buttonHeight, show:getHeight()) + 8
    for _, entry in ipairs({
        { key = "UI_SC_Tab_Base", tab = "base", description = "UI_SC_More_Base" },
        { key = "UI_SC_Tab_Factions", tab = "factions", description = "UI_SC_More_Factions" },
        { key = "UI_SC_Tab_Sheet", tab = "sheet", description = "UI_SC_More_Sheet" },
        { key = "UI_SC_Tab_Journal", tab = "journal", description = "UI_SC_More_Journal" },
        { key = "UI_SC_Tab_Notebook", tab = "notebook", description = "UI_SC_More_Notebook" },
        { key = "UI_SC_Tab_Support", tab = "support", description = "UI_SC_More_Support" },
    }) do
        if entry.tab ~= "notebook" or SC.UINotebook and SC.UINotebook.hasEntries() then
            local label = UI.text(entry.key)
            local visibleLabel = fitText(UIFont.Small, label, math.max(40, width - 16))
            local button = ISButton:new(8, y, width, metrics.buttonHeight,
                visibleLabel, self, onMoreButton)
            button:initialise()
            makeButtonTranslucent(button)
            button:setWidth(width)
            button.scMoreTab = entry.tab
            button.tooltip = label
            panel:addChild(button)
            y = y + metrics.buttonHeight + 4
            y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                UI.text(entry.description))
        end
    end
    if SC.UINotebook then SC.UINotebook.capture(self) end
    if SC.Config and type(SC.Config.get) == "function"
        and SC.Config.get("debugSpawnEnabled") == true then
        local label = UI.text("UI_SC_Tab_Debug")
        local button = ISButton:new(8, y, width, metrics.buttonHeight,
            fitText(UIFont.Small, label, math.max(40, width - 16)), self,
            onMoreButton)
        button:initialise()
        makeButtonTranslucent(button)
        button.scMoreTab = "debug"
        button.tooltip = label
        panel:addChild(button)
        y = y + metrics.buttonHeight + 4
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
            UI.text("UI_SC_More_Debug"))
    end
    return y
end

function SCUIDetail:buildBase(panel, row)
    local y = self:addMoreNavigation(panel, 7, "UI_SC_Tab_Base")
    local base = SC.BaseLife and SC.BaseLife.summary and SC.BaseLife.summary() or { configured = false }
    local crises = SC.InfectionCrisis and SC.InfectionCrisis.summary
        and SC.InfectionCrisis.summary() or { rows = {} }
    local crisisByResident = {}
    for _, crisis in ipairs(crises.rows or {}) do
        if crisis.subjectId then crisisByResident[crisis.subjectId] = crisis end
    end
    if base.configured then
        y = self:addSection(panel, y + 4, "UI_SC_Base_Section_Selected")
        if row then
            y = self:addBaseRoleSelector(panel, y, row, true)
            local restriction = SC.BaseLife and SC.BaseLife.restriction
                and SC.BaseLife.restriction(row.id) or nil
            if restriction then
                y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                    UI.text("UI_SC_Base_WorkRestricted", UI.humanize(restriction)))
            end
        else
            y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                UI.text("UI_SC_NoSelection"))
        end
    end
    y = self:addSection(panel, y, "UI_SC_Base_Section_Status")
    if not base.configured then
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message", UI.text("UI_SC_Base_NotConfigured"))
    else
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
            UI.text("UI_SC_Base_Summary", base.name or "Main Camp", base.zones or 0,
                base.storages or 0, base.residents or 0, base.duty or 0))
        -- The camp alarm, while one is up (SCBaseAlert).
        local alarmLine = SC.BaseAlert and type(SC.BaseAlert.statusLine) == "function"
            and SC.BaseAlert.statusLine(UI.text, function(id)
                for _, residentRow in ipairs(base.residentRows or {}) do
                    if residentRow.id == id then return residentRow.name end
                end
                return nil
            end) or nil
        if alarmLine then
            y = self:addInformationLine(panel, y, "UI_SC_Info_Message", alarmLine)
        end
        y = self:buildBaseWatch(panel, y)
        local visualStatus = SC.BaseVisuals and type(SC.BaseVisuals.status) == "function"
            and SC.BaseVisuals.status() or { enabled = false }
        y = self:addBaseManagementAction(panel, y,
            visualStatus.enabled and UI.text("UI_SC_Base_Visual_Hide")
                or UI.text("UI_SC_Base_Visual_Show"),
            "toggle_visuals", {}, nil)
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
            UI.text("UI_SC_Base_Visual_Hint"))
        local jobs = base.jobs or {}
        local woolRows=0
        for _,job in ipairs(base.rows or {}) do
            if job.target and job.target.operation=="animal_shear" and SC.AnimalShearing then
                local progress=SC.AnimalShearing.progress(job)
                y=self:addInformationLine(panel,y,"UI_SC_Info_Message",
                    UI.text("UI_SC_Base_SheepWool",progress.collected,progress.carried,progress.stored))
                woolRows=woolRows+1
                if woolRows>=4 then break end
            end
        end
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
            UI.text("UI_SC_Base_Jobs", jobs.pending or 0, jobs.active or 0, jobs.blocked or 0))
        y = self:addTrappingStatus(panel, y, row, base.trapping)
        if base.farm and base.farm.chickenBlocker and SC.ActionFeedback then
            y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                SC.ActionFeedback.describe(SC.ActionFeedback.reason(base.farm.chickenBlocker)))
        end
        -- The count includes every blocked job, including ones that will
        -- retry automatically. Show the same set with their actual reasons.
        local stalled, residentNames = {}, {}
        local preserveStatus = SC.Preserve and SC.Preserve.status and SC.Preserve.status()
        local hasPreserveJob = false
        for _, residentRow in ipairs(base.residentRows or {}) do
            residentNames[residentRow.id] = residentRow.name
        end
        for _, job in ipairs(base.rows or {}) do
            if job.type == "preserve" then
                hasPreserveJob = true
                local phase = type(job.target) == "table" and PRESERVE_PHASES[job.target.phase]
                if phase and job.state ~= "blocked" then
                    y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                        UI.text("UI_SC_Base_PreserveProgress", UI.text(phase)))
                end
            end
            if job.state == "blocked" or job.state == "pending"
                and job.blocker == "expired_job_subsystem_owned" then
                stalled[#stalled + 1] = job
            end
        end
        if not hasPreserveJob and PRESERVE_REASONS[preserveStatus] then
            y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                UI.text("UI_SC_Base_PreserveProgress", UI.text(PRESERVE_REASONS[preserveStatus])))
        end
        if #stalled > 0 then
            y = self:addSection(panel, y + 4, "UI_SC_Base_Section_Stalled")
            for _, job in ipairs(stalled) do
                if UI._focusAttention == job.id then self.scAttentionScroll = y; UI._focusAttention = nil end
                local kind = SC.CampJobs.label and SC.CampJobs.label(job.type)
                    or job.type == "preserve" and UI.text("UI_SC_Base_Preserve")
                    or UI.humanize(job.kind or job.type)
                local definition = SC.CampJobs.definition(job.type)
                local worker = job.assignedId and residentNames[job.assignedId]
                local storageFull = job.blocker == "destination_full"
                    or job.blocker == "haul_destinations_full"
                    or job.blocker == "floor_storage_full"
                    or job.blocker == "car_unload_storage_full_or_missing"
                local rowKey = storageFull and not definition.floorStorage
                    and "UI_SC_Base_StorageFullRow"
                    or "UI_SC_Base_StalledRow"
                local blocker = job.blocker == "chef_restart_needs_recovery"
                    and UI.text("UI_SC_Base_ChefRestartRecovery")
                    or job.state == "pending" and job.blocker == "expired_job_subsystem_owned"
                        and UI.text("UI_SC_Base_RecoveryPending")
                    or UI.baseJobBlocker(job, base.zoneRows)
                if definition.floorStorage then
                    local category = type(job.target) == "table"
                        and job.target.floorCategory or nil
                    if job.blocker == "floor_storage_missing" then
                        blocker = UI.text("UI_SC_Base_FloorStorageMissing",
                            UI.humanize(category or "item"))
                    elseif job.blocker == "floor_storage_full" then
                        blocker = UI.text("UI_SC_Base_FloorStorageFull",
                            UI.humanize(category or "item"))
                    elseif job.blocker == "floor_trash_pile_missing" then
                        blocker = UI.text("UI_SC_Base_FloorTrashMissing")
                    end
                end
                local retryText = UI.baseJobRetryText(job)
                if retryText then blocker = blocker .. " — " .. retryText end
                y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                    UI.text(rowKey,
                        worker and (kind .. " (" .. worker .. ")") or kind,
                        blocker))
                y = self:addBaseManagementAction(panel, y,
                    UI.text("UI_SC_Base_CancelJob", kind), "cancel_job", { id = job.id },
                    UI.text("UI_SC_Base_CancelJobConfirm", kind))
            end
        end
        y = self:addBaseManagementAction(panel, y,
            UI.text(SC.BaseLife.blueprintsVisible()
                and "UI_SC_Base_Blueprint_Hide" or "UI_SC_Base_Blueprint_Show"),
            "toggle_blueprints", {}, nil)
        local constructionRows = {}
        for _, job in ipairs(base.rows or {}) do
            if SC.CampJobs.definition(job.type).constructionKind then
                constructionRows[#constructionRows + 1] = job
            end
        end
        if #constructionRows > 0 then
            y = self:addSection(panel, y + 4, "UI_SC_Base_Section_Queue")
            for _, job in ipairs(constructionRows) do
                local target = type(job.target) == "table" and job.target or {}
                local label = UI.text("UI_SC_Base_Blueprint_Row",
                    UI.humanize(job.kind or job.type),
                    UI.humanize(job.state),
                    tostring(target.x or "?") .. "," .. tostring(target.y or "?"))
                y = self:addInformationLine(panel, y, "UI_SC_Info_Message", label)
                if job.blocker then
                    y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                        UI.text("UI_SC_Base_Blueprint_Blocked", job.blocker))
                end
            end
        end
        local operations = base.operations or {}
        y = self:addSection(panel, y + 4, "UI_SC_Base_Section_Operations")
        y = self:addInformationLine(panel, y, "UI_SC_Base_Readiness",
            tostring(operations.readiness or 0))
        if (operations.unloadedStores or 0) > 0 then
            y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                UI.text("UI_SC_Base_UnloadedStores", operations.unloadedStores))
        end
        for _, stock in ipairs(operations.stock or {}) do
            y = self:addInformationLine(panel, y, "UI_SC_Base_Stock",
                UI.text("UI_SC_Base_StockValue", UI.humanize(stock.category),
                    stock.count, stock.target, stock.status))
            y = y + 3
        end
        local craftStock = operations.craftStock
        if craftStock then
            y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                UI.text("UI_SC_Base_CraftStock", craftStock["Base.Twine"] or 0))
            y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                UI.text("UI_SC_Base_CraftPoultices", craftStock["Base.PlantainCataplasm"] or 0,
                    craftStock["Base.ComfreyCataplasm"] or 0, craftStock["Base.WildGarlicCataplasm"] or 0))
        end
        for alertIndex = 1, math.min(5, #(operations.alerts or {})) do
            y = self:addInformationLine(panel, y, "UI_SC_Base_Alert",
                operations.alerts[alertIndex])
            y = y + 3
        end
        y = self:addSection(panel, y + 4, "UI_SC_Base_Section_Policies")
        local policies = operations.policies or {}
        y = self:addBasePolicySelector(panel, y, "UI_SC_Base_DefensePolicy", "defense",
            policies.defense or "rotation", {
                { id = "rotation", key = "UI_SC_Base_Defense_rotation" },
                { id = "role_based", key = "UI_SC_Base_Defense_role_based" },
                { id = "all_hands", key = "UI_SC_Base_Defense_all_hands" },
            })
        y = self:addBasePolicySelector(panel, y, "UI_SC_Base_WorkloadPolicy", "workload",
            policies.workload or "balanced", {
                { id = "essential", key = "UI_SC_Base_Workload_essential" },
                { id = "balanced", key = "UI_SC_Base_Workload_balanced" },
                { id = "continuous", key = "UI_SC_Base_Workload_continuous" },
            })
        y = self:addBaseToggle(panel, y, "UI_SC_Base_WorkOutsideAtNight",
            "workOutsideAtNight", policies.workOutsideAtNight == true)
        y = self:addBaseToggle(panel, y, "UI_SC_Base_RoutineToggle", "routines",
            policies.routines ~= false)
        y = self:addBaseToggle(panel, y, "UI_SC_Base_MaintenanceToggle", "autoMaintenance",
            policies.autoMaintenance ~= false)
        y = self:addBaseToggle(panel, y, "UI_SC_Base_UnloadCarInventory",
            "unloadCarInventory", policies.unloadCarInventory == true)
        if SC.VehicleUnload and type(SC.VehicleUnload.rows) == "function" then
            local cars = SC.VehicleUnload.rows()
            if #cars > 0 then
                y = self:addSection(panel, y + 4, "UI_SC_Base_ParkedCars")
                for _, car in ipairs(cars) do
                    y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                        UI.text("UI_SC_Base_ParkedCarRow", car.name, car.count))
                    if car.count > 0 then
                        y = self:addBaseManagementAction(panel, y,
                            UI.text("UI_SC_Base_UnloadToBase"),
                            "unload_vehicle", { vehicleId = car.id })
                    end
                end
            end
        end
        y = self:addSection(panel, y + 4, "UI_SC_Base_Section_Staffing")
        for _, residentRow in ipairs(base.residentRows or {}) do
            y = self:addInformationLine(panel, y, "UI_SC_Base_StaffingRow",
                UI.text("UI_SC_Base_StaffingValue", residentRow.name,
                    UI.text("UI_SC_Base_JobRole_" .. residentRow.role),
                    residentRow.restriction
                        and UI.text("UI_SC_Base_StateRestricted",
                            UI.humanize(residentRow.restriction))
                        or residentRow.guarding and UI.text("UI_SC_Base_StateGuard")
                        or residentRow.job and (SC.CampJobs.label and SC.CampJobs.label(residentRow.job)
                            or UI.humanize(residentRow.job))
                        or residentRow.duty and UI.text("UI_SC_Base_StateAvailable")
                        or UI.text("UI_SC_Base_StateOffDuty")))
            local crisis = crisisByResident[residentRow.id]
            if residentRow.restriction and crisis and not crisis.finalAuthorized then
                y = self:addCrisisAction(panel, y, "UI_SC_Base_ReleaseCrisis",
                    crisis.id, nil, "release", crisis.decisionRevision, crisis.subjectName)
            end
        end
        y = self:buildProductionSection(panel, y, base, row)
        y = self:addSection(panel, y + 4, "UI_SC_Base_Section_Zones")
        if type(base.zoneRows) ~= "table" or #base.zoneRows == 0 then
            y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                UI.text("UI_SC_Base_NoZones"))
        else
            for _, zone in ipairs(base.zoneRows) do
                local zoneLabel = Format.baseZoneLabel(zone, UI.text)
                y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                    UI.text("UI_SC_Base_ZoneRow", zoneLabel, UI.humanize(zone.kind),
                        zone.x1, zone.y1, zone.x2, zone.y2, zone.z))
                y = self:addBaseManagementAction(panel, y,
                    UI.text("UI_SC_Base_Visual_FocusZone", zoneLabel), "focus_zone",
                    { id = zone.id }, nil)
                -- The same check removeZone enforces, so a confirmed removal
                -- cannot fail on a rule this list did not know about.
                local removable, refusal = SC.BaseLife.canRemoveZone(zone.id)
                if removable ~= true then
                    y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                        refusal == "last_base_area" and UI.text("UI_SC_Base_CoreZoneProtected")
                            or UI.baseFailureReason(refusal))
                else
                    y = self:addBaseManagementAction(panel, y,
                        UI.text("UI_SC_Base_RemoveZone", zoneLabel), "remove_zone",
                        { id = zone.id }, UI.text("UI_SC_Base_RemoveZoneConfirm", zoneLabel))
                end
            end
        end
        y = self:addSection(panel, y + 4, "UI_SC_Base_Section_MaintenanceTargets")
        if type(base.maintenanceRows) ~= "table" or #base.maintenanceRows == 0 then
            y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                UI.text("UI_SC_Base_NoMaintenanceTargets"))
        else
            for _, target in ipairs(base.maintenanceRows) do
                y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                    UI.text("UI_SC_Base_MaintenanceRow", UI.humanize(target.kind),
                        target.x, target.y, target.z, target.enabled
                            and UI.text("UI_SC_Base_StateEnabled")
                            or UI.text("UI_SC_Base_StateDisabled")))
                y = self:addBaseManagementAction(panel, y, target.enabled
                        and UI.text("UI_SC_Base_MaintenanceDisable")
                        or UI.text("UI_SC_Base_MaintenanceEnable"),
                    "set_maintenance_enabled",
                    { id = target.id, enabled = target.enabled ~= true }, nil)
                y = self:addBaseManagementAction(panel, y,
                    UI.text("UI_SC_Base_RemoveMaintenance"), "remove_maintenance",
                    { id = target.id }, UI.text("UI_SC_Base_RemoveMaintenanceConfirm"))
            end
        end
        -- Moving the camp: abandon this one, then set a new camp core.
        y = self:addSection(panel, y + 4, "UI_SC_Base_Section_Abandon")
        y = self:addBaseManagementAction(panel, y, UI.text("UI_SC_Base_Abandon"),
            "abandon_base", {}, UI.text("UI_SC_Base_AbandonConfirm",
                base.name or "Main Camp"))
    end
    y = self:addSection(panel, y + 4, "UI_SC_Base_Section_Crisis")
    if #crises.rows == 0 then
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message", UI.text("UI_SC_Base_NoCrisis"))
    else
        for _, crisis in ipairs(crises.rows) do
            if UI._focusAttention == crisis.id then self.scAttentionScroll = y; UI._focusAttention = nil end
            if crisis.knownToViewer then
                y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                    (crisis.subjectName or crisis.subjectId) .. ": "
                        .. (SC.ActionFeedback and SC.ActionFeedback.crisis(crisis) or UI.humanize(crisis.phase)))
            else
                y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                    UI.text("UI_SC_Base_RestrictedCrisisRow",
                        crisis.subjectName or crisis.subjectId,
                        UI.humanize(crisis.restriction)))
            end
            -- A resolved crisis keeps its outcome buttons. The companions vote
            -- for themselves once deliberation expires, and hiding the buttons
            -- at that moment left the player with no way to overrule them --
            -- and no way to end a quarantine or exile that was already running.
            if crisis.phase ~= "terminal" and not crisis.finalAuthorized then
                if crisis.knownToViewer then
                    for _, outcome in ipairs({ "watch", "quarantine", "exile", "mercy", "bleach" }) do
                        if (outcome ~= "mercy" and outcome ~= "bleach"
                            or not crisis.subjectIsPlayer)
                            and (outcome ~= "bleach" or crisis.canOfferBleach) then
                            y = self:addCrisisAction(panel, y, "UI_SC_Base_Outcome_" .. outcome,
                                crisis.id, outcome, "choose", crisis.decisionRevision, crisis.subjectName,
                                outcome == "watch" and crisis.outcome == "watch"
                                    and crisis.phase == "resolved" and crisis.stage == "watching")
                        end
                    end
                end
                y = self:addCrisisAction(panel, y, "UI_SC_Base_ReleaseCrisis",
                    crisis.id, nil, "release", crisis.decisionRevision, crisis.subjectName)
            end
            if crisis.canRetry then
                y = self:addCrisisAction(panel, y, "UI_SC_Feedback_retry_route", crisis.id, nil,
                    "retry", crisis.decisionRevision, crisis.subjectName)
            end
            if crisis.canAuthorize then
                y = self:addCrisisAction(panel, y,
                    crisis.outcome == "bleach" and "UI_SC_Base_AuthorizeBleach"
                        or "UI_SC_Base_AuthorizeFinal",
                    crisis.id, crisis.outcome, "authorize", crisis.decisionRevision, crisis.subjectName)
            end
        end
    end
    if base.configured then
        y = self:addSection(panel, y + 4, "UI_SC_Base_Section_Storages")
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
            UI.text("UI_SC_Base_StorageHelp"))
        if type(base.storageRows) ~= "table" or #base.storageRows == 0 then
            y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                UI.text("UI_SC_Base_NoStorages"))
        else
            for _, storage in ipairs(base.storageRows) do
                local record = SC.BaseLife.storage(storage.id)
                local container, object, reason, complete
                if record then
                    if storage.category == "milk" then
                        container, object, reason, complete = SC.BaseLife.resolveFluidContainer(record)
                    else
                        container, object, reason, complete = SC.BaseLife.resolveContainer(record, true)
                    end
                end
                if storage.category=="milk" or storage.category=="manure" then
                    local milk=storage.category=="milk" and SC.FarmStorage.milkInfo(object)
                    y=self:addInformationLine(panel,y,"UI_SC_Info_Message",
                        milk and (milk.amount<=0.0001 or milk.fluid) and UI.text("UI_SC_Base_MilkAmount",string.format("%.1f",milk.amount),
                            string.format("%.1f",milk.capacity))
                        or storage.category=="manure" and UI.text("UI_SC_Base_ManureAmount",
                            SC.FarmStorage.manureCount(container) or UI.text("UI_SC_State_unavailable"))
                        or milk and UI.text("UI_SC_Base_MilkIncompatible") or UI.text("UI_SC_State_unavailable"))
                end
                local line = UI.text("UI_SC_Base_StorageRow",
                    UI.text("UI_SC_Base_Storage_" .. storage.category),
                    storage.x, storage.y, storage.z, storage.reserve or 0)
                if type(storage.containerIndex) == "number" and type(storage.containerType) == "string" then
                    local kind = type(getTextOrNull) == "function"
                        and getTextOrNull("IGUI_ContainerTitle_" .. storage.containerType)
                        or UI.humanize(storage.containerType)
                    line = UI.text("UI_SC_Base_StorageWithCompartment", line,
                        UI.text("UI_SC_Base_StorageCompartmentNumbered", kind, storage.containerIndex + 1))
                end
                y = self:addInformationLine(panel, y, "UI_SC_Info_Message", line)
                y = self:addBaseManagementAction(panel, y,
                    UI.text("UI_SC_Base_Visual_FocusStorage",
                        UI.text("UI_SC_Base_Storage_" .. storage.category)),
                    "focus_storage", { id = storage.id }, nil)
                y = self:addBaseRecordSelector(panel, y,
                    "UI_SC_Base_StorageCategorySelector", storage.category,
                    BASE_STORAGE_CATEGORIES, "set_storage_category", storage.id, "category")
                if storage.category ~= "milk" and storage.category ~= "preserved_reserve" then
                    y = self:addBaseRecordSelector(panel, y, "UI_SC_Base_StorageReserveSelector",
                        tonumber(storage.reserve) or 0, BASE_RESERVE_LEVELS,
                        "set_storage_reserve", storage.id, "amount")
                end
                if complete and (reason == "object_identity_mismatch"
                    or reason == "storage_compartment_unavailable" or reason == "object_has_no_container") then
                    y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                        UI.text("UI_SC_Base_StorageMissing"))
                end
                y = self:addBaseManagementAction(panel, y,
                    UI.text("UI_SC_Base_RemoveStorage", storage.x, storage.y, storage.z),
                    "remove_storage", { id = storage.id },
                    UI.text("UI_SC_Base_RemoveStorageConfirm"))
            end
        end
    end
    return y
end

function SCUIDetail:buildJournal(panel, row)
    local y = self:addMoreNavigation(panel, 7, "UI_SC_Tab_Journal")
    if not row or type(row.journal) ~= "table" then
        y = self:addSection(panel, y, "UI_SC_Section_Journal")
        return self:addInformationLine(panel, y, "UI_SC_Info_Message", UI.text("UI_SC_NoSelection"))
    end
    local journal = row.journal
    local profile = type(journal.profile) == "table" and journal.profile or {}
    y = self:addSection(panel, y, "UI_SC_Journal_Who")
    local backgroundProfile = type(journal.backgroundProfile) == "table"
        and journal.backgroundProfile or {}
    y = self:addInformationLine(panel, y, "UI_SC_Journal_Profession",
        backgroundProfile.profession or unknownValue())
    y = self:addInformationLine(panel, y, "UI_SC_Journal_Aptitude",
        backgroundProfile.aptitude or unknownValue())
    y = self:addInformationLine(panel, y, "UI_SC_Journal_PreferredRole",
        UI.stateText(backgroundProfile.preferredRole))
    y = self:addInformationLine(panel, y, "UI_SC_Journal_Personality", profile.label or unknownValue())
    y = self:addInformationLine(panel, y, "UI_SC_Journal_Dimensions",
        UI.text("UI_SC_Journal_DimensionValues",
            numericText(profile.courage, 0), numericText(profile.caution, 0),
            numericText(profile.compassion, 0), numericText(profile.practicality, 0)))
    local background = type(journal.background) == "table" and journal.background or {}
    if #background == 0 then
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message", UI.text("UI_SC_Journal_PrivateBackground"))
    else
        for _, fact in ipairs(background) do
            y = self:addInformationLine(panel, y, "UI_SC_Journal_Fact",
                UI.text("UI_SC_Journal_FactValue", fact.label or fact.key,
                    fact.spoken and fact.value or UI.humanize(fact.value)))
        end
    end

    local relationship = type(journal.relationship) == "table" and journal.relationship or {}
    y = self:addSection(panel, y + 4, "UI_SC_Journal_Relationship")
    y = self:addInformationLine(panel, y, "UI_SC_Journal_Tier", UI.stateText(relationship.tier))
    y = self:addInformationLine(panel, y, "UI_SC_Journal_Mood", UI.stateText(relationship.mood))
    for _, reason in ipairs(type(relationship.reasons) == "table" and relationship.reasons or {}) do
        y = self:addInformationLine(panel, y, "UI_SC_Journal_Reason", reason)
    end

    local objective = type(journal.objective) == "table" and journal.objective or {}
    y = self:addSection(panel, y + 4, "UI_SC_Journal_Goal")
    if objective.known then
        y = self:addInformationLine(panel, y, "UI_SC_Journal_GoalName", objective.label)
        y = self:addInformationLine(panel, y, "UI_SC_Journal_Progress",
            numericText((tonumber(objective.progress) or 0) * 100, 0) .. "%")
    else
        local key = objective.status == "none" and "UI_SC_Journal_NoGoal" or "UI_SC_Journal_PrivateGoal"
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message", UI.text(key))
    end

    local keepsake = type(journal.keepsake) == "table" and journal.keepsake or {}
    y = self:addSection(panel, y + 4, "UI_SC_Journal_Keepsake")
    if keepsake.known then
        y = self:addInformationLine(panel, y, "UI_SC_Journal_KeepsakeKind", UI.stateText(keepsake.kind))
        y = self:addInformationLine(panel, y, "UI_SC_Journal_KeepsakeStatus", UI.stateText(keepsake.status))
    else
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message", UI.text("UI_SC_Journal_PrivateKeepsake"))
    end

    local ritual = type(journal.ritual) == "table" and journal.ritual or {}
    y = self:addSection(panel, y + 4, "UI_SC_Journal_Ritual")
    if ritual.known then
        y = self:addInformationLine(panel, y, "UI_SC_Journal_RitualName",
            ritual.label or UI.stateText(ritual.id))
        -- addInformationLine fills only %1; format both values first.
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
            UI.text("UI_SC_Journal_RitualStage", UI.stateText(ritual.stage),
                tostring(math.floor(tonumber(ritual.completions) or 0))))
        if ritual.relicStatus then
            y = self:addInformationLine(panel, y, "UI_SC_Journal_RelicStatus",
                UI.stateText(ritual.relicStatus))
        end
    else
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
            UI.text("UI_SC_Journal_NoRitual"))
    end

    y = self:addSection(panel, y + 4, "UI_SC_Journal_Memories")
    local memories = type(journal.memories) == "table" and journal.memories or {}
    if #memories == 0 then
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message", UI.text("IGUI_SC_Memory_None"))
    else
        for _, memory in ipairs(memories) do
            y = self:addInformationLine(panel, y, "UI_SC_Journal_Memory", memory.text)
        end
    end
    y = self:addSection(panel, y + 4, "UI_SC_Journal_SharedLife")
    y = self:addInformationLine(panel, y, "UI_SC_Info_TimeTogether",
        numericText(journal.timeTogetherHours, 1))
    local care = type(journal.care) == "table" and journal.care or {}
    y = self:addInformationLine(panel, y, "UI_SC_Journal_Care",
        UI.text("UI_SC_Journal_CareValues", tonumber(care.treatment) or 0,
            tonumber(care.meals) or 0, tonumber(care.rescues) or 0,
            tonumber(care.goalsCompleted) or 0))
    y = self:addTalkLink(panel, y + 4)
    return y
end

function SCUIDetail:buildGroups(panel, row)
    if SC.UIHomeTrip and self.homeTripSheet then return SC.UIHomeTrip.buildSheet(self, panel) end
    local y = 7
    if SC.UIHomeTrip then y = SC.UIHomeTrip.buildCard(self, panel, y, "groups") end
    local cqbRole, column, fireteamSize
    if row and row.actor and SC.Positioning
        and type(SC.Positioning.cqbRole) == "function" then
        cqbRole, column, fireteamSize = SC.Positioning.cqbRole(
            row.actor, playerForUI())
    end
    if cqbRole then
        local roleLabel = UI.text(CQB_ROLE_KEYS[cqbRole] or "UI_SC_Value_Unknown")
        y = self:addInformationLine(panel, y, "UI_SC_Info_CQBRole",
            UI.text("UI_SC_CQB_RolePosition", roleLabel,
                tonumber(column) or 0, tonumber(fireteamSize) or 0))
    end
    y = self:addSection(panel, y, "UI_SC_Section_GroupAssignment")
    y = self:addCommandSelector(panel, y, "UI_SC_Select_Group",
        row and (row.group or "") or "", GROUPS, "set_group", "group")
    y = self:addSection(panel, y + 4, "UI_SC_Section_GroupOrders")
    -- Field work reports one global job, without a selected-group owner.
    -- A home traveller's Squad controls must not act on that unrelated job.
    local homeOwned = UI.homeTripOwnsSquadRow(row)
    local field = not homeOwned and SC.FieldWork and SC.FieldWork.status and SC.FieldWork.status()
    if field then
        local destination = field.carId and UI.text("UI_SC_Field_Car", field.carId)
            or UI.text("UI_SC_Field_Carry")
        local progress = tostring(field.completed or 0)
            .. (field.targetCount and "/" .. tostring(field.targetCount) or "")
        local detail = UI.text("UI_SC_Field_Summary", field.kind, field.phase,
            progress, destination,
            field.blocker or (field.note == "car_trunk_locked_carry_only"
                and UI.text("UI_SC_Field_CarryFallback")) or "-")
        y = self:addInformationLine(panel, y, "UI_SC_Field_Status", detail)
        if field.phase == "working" or field.phase == "unlocking"
            or field.phase == "paused" then
            y = self:addCommand(panel, y, "UI_SC_Field_Stop", "stop_field_work",
                { scope = "team" })
        end
        if field.phase == "paused" then
            y = self:addCommand(panel, y, "UI_SC_Field_Resume", "resume_field_work",
                { scope = "team" })
        end
    end
    local group = row and row.group or nil
    y = self:addCommand(panel, y, "UI_SC_Action_GroupFollow", "follow", { scope = "group", group = group })
    y = self:addCommand(panel, y, "UI_SC_Action_GroupStay", "stay", { scope = "group", group = group })
    y = self:addCommand(panel, y, "UI_SC_Action_GroupGuard", "guard", { scope = "group", group = group })
    y = self:addCommand(panel, y, "UI_SC_Action_GroupRegroup", "regroup", { scope = "group", group = group })
    y = self:addCommand(panel, y, "UI_SC_Action_GroupRetreat", "retreat", { scope = "group", group = group })
    if SC.UIHomeTrip then y = SC.UIHomeTrip.addGroupOrder(self, panel, y, group) end
    y = self:addSection(panel, y + 4, "UI_SC_Section_SquadMovementSignals")
    for _, descriptor in ipairs(UI.commandGroups.squadMovementSignals) do
        y = self:addSignal(panel, y, descriptor.key, descriptor.signal)
    end
    y = self:addSection(panel, y + 4, "UI_SC_Section_SquadFireSignals")
    for _, descriptor in ipairs(UI.commandGroups.squadFireSignals) do
        y = self:addSignal(panel, y, descriptor.key, descriptor.signal)
    end
    y = self:addSection(panel, y + 4, "UI_SC_Section_Membership")
    if row and row.recruited == true then
        y = self:addCommand(panel, y, "UI_SC_Action_Dismiss", "dismiss", nil)
    else
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
            UI.text("UI_SC_NoSelection"))
    end
    return y
end

local function requestItemsText(items)
    local rows = {}
    for _, item in ipairs(type(items) == "table" and items or {}) do
        local label = item.label or item.type or item.category
            or type(item.types) == "table" and table.concat(item.types, " / ") or "item"
        rows[#rows + 1] = tostring(item.count or 0) .. " x " .. UI.humanize(label)
    end
    return #rows > 0 and table.concat(rows, ", ") or UI.text("UI_SC_Value_None")
end

function SCUIDetail:buildFactions(panel)
    local y = self:addMoreNavigation(panel, 7, "UI_SC_Tab_Factions")
    y = self:addSection(panel, y, "UI_SC_Factions_Discovered")
    local factions = SC.Factions and type(SC.Factions.list) == "function"
        and SC.Factions.list(true) or {}
    if #factions == 0 then
        return self:addInformationLine(panel, y, "UI_SC_Info_Message",
            UI.text("UI_SC_Factions_None"))
    end
    for index, faction in ipairs(factions) do
        local summary = SC.Factions.summary(faction.id)
        if index > 1 then y = y + 6 end
        local isBandit = summary.archetype == "bandit_camp"
        local capabilities = type(summary.capabilities) == "table"
            and summary.capabilities or {}
        y = self:addSection(panel, y, isBandit
            and "UI_SC_Factions_BanditCamp" or "UI_SC_Factions_Household")
        y = self:addInformationLine(panel, y, "UI_SC_Faction_Name", summary.name)
        y = self:addInformationLine(panel, y, "UI_SC_Faction_Type",
            UI.stateText(summary.archetype or "barricaded_household"))
        local location = type(summary.location) == "table" and summary.location or {}
        local coordinates = type(location.coordinates) == "table"
            and location.coordinates or {}
        y = self:addInformationLine(panel, y, "UI_SC_Faction_Coordinates",
            UI.text("UI_SC_Faction_CoordinatesValue", tostring(coordinates.x or "?"),
                tostring(coordinates.y or "?"), tostring(coordinates.z or 0)))
        local street = type(location.nearestStreet) == "table"
            and location.nearestStreet or nil
        local streetValue = UI.text("UI_SC_Faction_StreetUnavailable")
        if street and street.name then
            streetValue = UI.text("UI_SC_Faction_StreetValue", tostring(street.name),
                tostring(math.floor((tonumber(street.distance) or 0) + 0.5)))
        end
        y = self:addInformationLine(panel, y, "UI_SC_Faction_NearestStreet", streetValue)
        y = self:addInformationLine(panel, y, "UI_SC_Faction_Standing", summary.standing)
        y = self:addInformationLine(panel, y, "UI_SC_Faction_Lifecycle",
            UI.stateText(summary.lifecycle))
        y = self:addInformationLine(panel, y, "UI_SC_Faction_Members",
            tostring(summary.alive) .. " alive | " .. tostring(summary.active) .. " active")
        if isBandit and type(summary.bandit) == "table" then
            y = self:addInformationLine(panel, y, "UI_SC_Faction_Threat",
                UI.stateText(summary.bandit.threatTier or "melee"))
            y = self:addInformationLine(panel, y, "UI_SC_Faction_Patrol",
                UI.stateText(summary.bandit.patrolPhase or "guarding"))
        end
        local world = summary.world
        if world then
            y = self:addSection(panel, y + 4, "UI_SC_FactionWorld_Section")
            if #world.relations == 0 then
                y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                    UI.text("UI_SC_FactionWorld_None"))
            else
                for _, relation in ipairs(world.relations) do
                    y = self:addInformationLine(panel, y, "UI_SC_FactionWorld_Relation",
                        UI.text("UI_SC_FactionWorld_RelationValue", relation.name,
                            UI.stateText(relation.status), tostring(relation.score)))
                end
            end
            for newsIndex = 1, math.min(#world.news, 3) do
                y = self:addInformationLine(panel, y, "UI_SC_FactionWorld_News",
                    tostring(world.news[newsIndex].message))
            end
        end
        local social = summary.social
        if social then
            y = self:addSection(panel, y + 4, "UI_SC_Faction_Conversation")
            local canTalk, talkReason = SC.FactionContracts.canTalk(
                summary.id, playerForUI())
            if canTalk then
                if SC.FactionLife and SC.FactionLife.shelterOffer
                    and SC.FactionLife.shelterOffer(summary.id, playerForUI()) then
                    y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                        UI.text("UI_SC_Faction_ShelterRequest"))
                    y = self:addFactionAction(panel, y, "UI_SC_Faction_AcceptShelter",
                        "accept_shelter", summary.id)
                    y = self:addFactionAction(panel, y, "UI_SC_Faction_DeclineShelter",
                        "decline_shelter", summary.id)
                end
                y = self:addFactionAction(panel, y, "UI_SC_Faction_AskStatus",
                    "talk_status", summary.id)
                y = self:addFactionAction(panel, y, "UI_SC_Faction_AskNeeds",
                    "talk_needs", summary.id)
                y = self:addFactionAction(panel, y, "UI_SC_Faction_AskMembers",
                    "talk_members", summary.id)
                y = self:addFactionAction(panel, y, "UI_SC_Faction_AskTrade",
                    "talk_trade", summary.id)
                y = self:addFactionAction(panel, y, "UI_SC_Faction_AskDanger",
                    "talk_danger", summary.id)
                y = self:addFactionAction(panel, y, "UI_SC_Faction_AskRumours",
                    "talk_rumours", summary.id)
                if social.privateContactAvailable then
                    y = self:addFactionAction(panel, y, "UI_SC_Faction_PrivateTalk",
                        "talk_private", summary.id)
                end
            else
                y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                    UI.text("UI_SC_Faction_TalkUnavailable", UI.stateText(talkReason)))
            end
            if social.lastResponse then
                y = self:addInformationLine(panel, y, "UI_SC_Faction_LastResponse",
                    tostring(social.lastSpeaker or "Representative") .. ": "
                        .. tostring(social.lastResponse))
            end
            y = self:addInformationLine(panel, y, "UI_SC_Faction_Access",
                UI.text("UI_SC_Faction_AccessValue", UI.stateText(social.access.state),
                    UI.stateText(social.access.reason),
                    social.access.safeRest and UI.text("UI_SC_Faction_SafeRestGranted")
                        or UI.text("UI_SC_Faction_SafeRestDenied")))
            local canRest, restReason = SC.FactionContracts.safeRestStatus(
                summary.id, playerForUI())
            y = self:addInformationLine(panel, y, "UI_SC_Faction_SafeRest",
                canRest and UI.text("UI_SC_Faction_SafeRestReady")
                    or UI.text("UI_SC_Faction_SafeRestBlocked", UI.stateText(restReason)))
            if canTalk and social.access.state ~= "guest"
                and social.access.state ~= "contested" then
                y = self:addFactionAction(panel, y, "UI_SC_Faction_RequestAccess",
                    "request_access", summary.id)
            elseif canTalk and social.access.state == "contested" then
                y = self:addFactionAction(panel, y, "UI_SC_Faction_RespectBoundary",
                    "respect_boundary", summary.id)
                y = self:addFactionAction(panel, y, "UI_SC_Faction_AppealObjection",
                    "appeal_objection", summary.id)
            end
            y = self:addSection(panel, y + 4, "UI_SC_Faction_Contract")
            local contract = social.active or social.offer
            if not contract then
                y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                    UI.text("UI_SC_Faction_NoContract"))
            else
                y = self:addInformationLine(panel, y, "UI_SC_Faction_ContractTitle",
                    tostring(contract.title))
                y = self:addInformationLine(panel, y, "UI_SC_Faction_ContractStatus",
                    UI.stateText(contract.status))
                if contract.status == "active" or contract.revealed
                    and (contract.hiddenSeverity ~= true or summary.standing == "Trusted") then
                    if contract.requirements then
                        y = self:addInformationLine(panel, y, "UI_SC_Faction_ContractTerms",
                            requestItemsText(contract.requirements))
                    elseif contract.kind == "retrieve_item" or contract.kind == "clear_horde"
                        or contract.kind == "bandit_camp" then
                        y = self:addInformationLine(panel, y, "UI_SC_Faction_ContractTerms",
                            tostring(contract.objective or UI.text("UI_SC_Quest_TargetPreparing")))
                        if contract.location then
                            y = self:addInformationLine(panel, y, "UI_SC_Quest_Location",
                                tostring(contract.location.address or contract.location.coordinates))
                        end
                    elseif contract.target then
                        y = self:addInformationLine(panel, y, "UI_SC_Faction_ContractTerms",
                            UI.text("UI_SC_Faction_ThreatTerms", contract.target.x,
                                contract.target.y, contract.requiredKills or 0))
                    end
                else
                    y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                        UI.text("UI_SC_Faction_AskNeedFirst"))
                end
                local campContract = contract.kind == "bandit_camp"
                local generatedQuest = contract.kind == "retrieve_item"
                    or contract.kind == "clear_horde" or campContract
                if contract.status == "offered" and contract.revealed and canTalk
                    and (not generatedQuest or contract.preparation == "ready") then
                    y = self:addFactionAction(panel, y, "UI_SC_Faction_AcceptContract",
                        "accept_contract", summary.id)
                elseif contract.status == "offered" and contract.revealed and generatedQuest then
                    y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                        UI.text("UI_SC_Quest_TargetPreparing"))
                elseif contract.status == "active" then
                    if not campContract then
                        y = self:addInformationLine(panel, y, "UI_SC_Faction_Deadline",
                            UI.text("UI_SC_Faction_DeadlineValue",
                                string.format("%.1f", tonumber(social.progress
                                    and social.progress.hoursRemaining) or 0),
                                UI.stateText(social.progress and social.progress.urgency or "normal")))
                    end
                    local progress = social.progress
                    local campCleared = campContract and progress and progress.ready == true
                    if progress and contract.kind == "local_threat" then
                        y = self:addInformationLine(panel, y, "UI_SC_Faction_Progress",
                            UI.text("UI_SC_Faction_ThreatProgress", progress.kills or 0,
                                progress.requiredKills or 0,
                                progress.remainingThreats == nil and "unknown"
                                    or tostring(progress.remainingThreats),
                                progress.loadedSquares or 0,
                                progress.minimumLoadedSquares or 0))
                    elseif progress and contract.kind == "retrieve_item" then
                        y = self:addInformationLine(panel, y, "UI_SC_Faction_Progress",
                            UI.text("UI_SC_Quest_RetrieveProgress", progress.questItemCount or 0,
                                tostring(progress.questItemLabel or "quest item")))
                    elseif progress and contract.kind == "clear_horde" then
                        y = self:addInformationLine(panel, y, "UI_SC_Faction_Progress",
                            UI.text("UI_SC_Quest_HordeProgress", progress.kills or 0,
                                progress.requiredKills or 0, UI.stateText(progress.hordeState)))
                    elseif progress and campContract then
                        y = self:addInformationLine(panel, y, "UI_SC_Faction_Progress",
                            UI.stateText("bandit_camp_" .. tostring(progress.campState)))
                    elseif progress then
                        for _, requirement in ipairs(progress.requirements or {}) do
                            y = self:addInformationLine(panel, y, "UI_SC_Faction_Progress",
                                UI.text("UI_SC_Faction_DeliveryProgress", requirement.label,
                                    requirement.available or 0, requirement.required or 0,
                                    requirement.remaining or 0))
                        end
                    end
                    if contract.marker then
                        y = self:addInformationLine(panel, y, "UI_SC_Faction_MapMarker",
                            UI.text(contract.marker.added and "UI_SC_Faction_MapMarkerActive"
                                or "UI_SC_Faction_MapMarkerPending"))
                    end
                    if (contract.kind == "local_threat" or canTalk)
                        and (not campContract or campCleared) then
                        y = self:addFactionAction(panel, y,
                            campCleared and "UI_SC_Quest_CollectCampReward" or "UI_SC_Faction_FulfillContract",
                            "fulfill_contract", summary.id)
                    end
                    if canTalk then
                        y = self:addFactionAction(panel, y,
                            campCleared and "UI_SC_Quest_WaiveCampReward" or "UI_SC_Faction_WithdrawContract",
                            "withdraw_contract", summary.id)
                    end
                end
            end
            y = self:addInformationLine(panel, y, "UI_SC_Faction_ContractHistory",
                UI.text("UI_SC_Faction_ContractHistoryValue", social.completedContracts,
                    social.brokenPromises, social.memoryCount))
            if social.householdDebt > 0 then
                y = self:addInformationLine(panel, y, "UI_SC_Faction_HouseholdDebt",
                    tostring(social.householdDebt))
            end
            if social.futureRecruitConsideration then
                y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                    UI.text("UI_SC_Faction_FutureRecruitment"))
            end
            local notifications = social.notifications or {}
            local latest = notifications[#notifications]
            if latest then
                y = self:addInformationLine(panel, y, "UI_SC_Faction_LatestUpdate",
                    tostring(latest.message))
            end
        end
        local recruitment = summary.recruitment
        if recruitment then
            y = self:addSection(panel, y + 4, "UI_SC_Faction_Recruitment")
            y = self:addInformationLine(panel, y, "UI_SC_Faction_RecruitmentStatus",
                UI.stateText(recruitment.status))
            if recruitment.candidateName then
                y = self:addInformationLine(panel, y, "UI_SC_Faction_RecruitmentCandidate",
                    recruitment.candidateName)
            end
            y = self:addInformationLine(panel, y, "UI_SC_Faction_RecruitmentRequirements",
                UI.text("UI_SC_Faction_RecruitmentRequirementsValue",
                    recruitment.contractsCompleted or 0, recruitment.contractsRequired or 0,
                    recruitment.presentResidents or 0))
            if recruitment.status == "trial" then
                y = self:addInformationLine(panel, y, "UI_SC_Faction_RecruitmentTrial",
                    UI.text("UI_SC_Faction_RecruitmentTrialValue",
                        numericText(recruitment.hoursOnTrial, 1),
                        numericText(recruitment.hoursUntilDecision, 1)))
            elseif recruitment.cooldownHours and recruitment.cooldownHours > 0 then
                y = self:addInformationLine(panel, y, "UI_SC_Faction_RecruitmentCooldown",
                    numericText(recruitment.cooldownHours, 1))
            end
            y = self:addInformationLine(panel, y, "UI_SC_Faction_RecruitmentReason",
                UI.stateText(recruitment.reason or "unknown"))
            if recruitment.canAsk then
                y = self:addFactionAction(panel, y, "UI_SC_Faction_RecruitmentAsk",
                    "recruitment_ask", summary.id)
            elseif recruitment.canStartTrial then
                y = self:addFactionAction(panel, y, "UI_SC_Faction_RecruitmentStartTrial",
                    "recruitment_trial", summary.id)
            elseif recruitment.status == "trial" then
                if recruitment.canDecide then
                    y = self:addFactionAction(panel, y, "UI_SC_Faction_RecruitmentAskDecision",
                        "recruitment_decide", summary.id)
                end
                y = self:addFactionAction(panel, y, "UI_SC_Faction_RecruitmentEndTrial",
                    "recruitment_return", summary.id)
            elseif recruitment.status == "joined" then
                y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                    UI.text("UI_SC_Faction_RecruitmentJoined"))
            elseif recruitment.status == "returned" then
                y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                    UI.text("UI_SC_Faction_RecruitmentReturned"))
            end
        end
        local life = summary.life
        if life then
            y = self:addSection(panel, y + 4, isBandit
                and "UI_SC_Faction_BanditLife" or "UI_SC_Faction_Life")
            y = self:addInformationLine(panel, y, "UI_SC_Faction_Personality",
                life.personality)
            y = self:addInformationLine(panel, y, "UI_SC_Faction_Resources",
                UI.text("UI_SC_Faction_ResourceValue",
                    UI.stateText(life.resources.level),
                    UI.humanize(life.resources.shortage or "none")))
            if not isBandit then
                y = self:addInformationLine(panel, y, "UI_SC_Faction_Representative",
                    UI.stateText(life.representative.state or "inside"))
            end
            if type(life.mourning) == "table" then
                y = self:addInformationLine(panel, y, "UI_SC_Faction_Mourning",
                    UI.text("UI_SC_Faction_MourningValue",
                        life.mourning.subjectDisplayName
                            or life.mourning.subjectName or unknownValue(),
                        numericText(life.mourning.hoursRemaining, 1)))
            end
            for _, member in ipairs(life.members or {}) do
                y = self:addInformationLine(panel, y, "UI_SC_Faction_Routine",
                    UI.text("UI_SC_Faction_RoutineValue", member.name,
                        UI.stateText(member.routine), UI.humanize(member.role)))
            end
            for _, relation in ipairs(life.relations or {}) do
                y = self:addInformationLine(panel, y, "UI_SC_Faction_Relationship",
                    UI.text("UI_SC_Faction_RelationshipValue", relation.leftName,
                        relation.rightName, relation.kind, relation.trust, relation.tension))
            end
            if life.crisis then
                y = self:addInformationLine(panel, y, "UI_SC_Faction_Crisis",
                    UI.stateText(life.crisis.kind))
            else
                y = self:addInformationLine(panel, y, "UI_SC_Faction_Crisis",
                    UI.text("UI_SC_Value_None"))
            end
            if not isBandit then
                y = self:addInformationLine(panel, y, "UI_SC_Faction_Rumours",
                    UI.text("UI_SC_Faction_RumoursValue",
                        life.rumoursShared, life.rumoursTotal))
                if (summary.standing == "Tolerated" or summary.standing == "Trusted")
                    and life.rumoursShared < life.rumoursTotal then
                    y = self:addFactionAction(panel, y, "UI_SC_Faction_AskRumour",
                        "ask_rumour", summary.id)
                end
            end
        end
        if summary.request and not social and not isBandit then
            y = self:addInformationLine(panel, y, "UI_SC_Faction_Request",
                summary.request.label .. ": " .. requestItemsText(summary.request.required))
            y = self:addInformationLine(panel, y, "UI_SC_Faction_Reward",
                requestItemsText(summary.request.reward))
            if summary.request.status == "available" then
                y = self:addFactionAction(panel, y, "UI_SC_Faction_FulfillRequest",
                    "request", summary.id)
            end
        end
        if (tonumber(summary.unresolvedOffenses) or 0) > 0
            and not isBandit then
            y = self:addSection(panel, y + 4, "UI_SC_Faction_Restitution")
            if summary.permanentHostility then
                y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                    UI.text("UI_SC_Faction_RestitutionPermanent"))
            else
                local canReconcile, reconcileReason = SC.Factions.canReconcile(summary.id)
                y = self:addInformationLine(panel, y, "UI_SC_Faction_RestitutionValue",
                    tostring(summary.restitutionRequired or 0))
                if not canReconcile then
                    y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                        UI.text("UI_SC_Faction_RestitutionUnavailable",
                            UI.stateText(reconcileReason)))
                else
                    local canOffer, offerReason = SC.Trade.canOfferRestitution(
                        summary.id, playerForUI())
                    if not canOffer then
                        y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                            UI.text("UI_SC_Faction_RestitutionUnavailable",
                                UI.stateText(offerReason)))
                    else
                        local playerRows = SC.Trade.playerCatalog(playerForUI()) or {}
                        local selection = self.tradeSelections and self.tradeSelections[summary.id]
                            or { offer = {}, request = {} }
                        for itemIndex = 1, math.min(#playerRows, 48) do
                            local tradeRow = playerRows[itemIndex]
                            y = self:addTradeChoice(panel, y, "offer", summary.id, tradeRow,
                                selection.offer[tradeRow.item] ~= nil)
                        end
                        local offered = selectedTradeRows(self, summary.id)
                        y = self:addInformationLine(panel, y, "UI_SC_Faction_RestitutionOffer",
                            tostring(SC.Trade.selectionValue(offered)) .. " / "
                                .. tostring(summary.restitutionRequired or 0))
                        y = self:addFactionAction(panel, y, "UI_SC_Faction_OfferRestitution",
                            "reconcile", summary.id)
                    end
                end
            end
        end
        if capabilities.trade == true then
            y = self:addInformationLine(panel, y, "UI_SC_Faction_Barter",
                summary.barterUnlocked and UI.text("UI_SC_Faction_BarterUnlocked")
                    or UI.text("UI_SC_Faction_BarterLocked"))
        end
        if capabilities.trade == true and social
            and type(social.reserveSummary) == "table" and #social.reserveSummary > 0 then
            y = self:addSection(panel, y + 4, "UI_SC_Faction_Reserves")
            for _, reserve in ipairs(social.reserveSummary) do
                y = self:addInformationLine(panel, y, "UI_SC_Faction_Reserve",
                    reserve.count == -1
                        and UI.text("UI_SC_Faction_ReserveAll", UI.humanize(reserve.category),
                            reserve.reason)
                        or UI.text("UI_SC_Faction_ReserveCount", reserve.count,
                            UI.humanize(reserve.category), reserve.reason))
            end
        end
        if capabilities.trade == true and summary.barterUnlocked and SC.Trade then
            local canOpen, unavailable = SC.Trade.canOpen(summary.id, playerForUI())
            if not canOpen then
                y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                    UI.text("UI_SC_Faction_BarterUnavailable", UI.stateText(unavailable)))
            else
                local playerRows = SC.Trade.playerCatalog(playerForUI()) or {}
                local factionRows, stockReason, stashReason = SC.Trade.catalog(summary.id)
                factionRows = factionRows or {}
                local selection = self.tradeSelections and self.tradeSelections[summary.id]
                    or { offer = {}, request = {} }
                y = self:addSection(panel, y + 4, "UI_SC_Faction_YourOffer")
                for itemIndex = 1, math.min(#playerRows, 48) do
                    local tradeRow = playerRows[itemIndex]
                    y = self:addTradeChoice(panel, y, "offer", summary.id, tradeRow,
                        selection.offer[tradeRow.item] ~= nil)
                end
                if #playerRows == 0 then
                    y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                        UI.text("UI_SC_Faction_NoOfferItems"))
                end
                y = self:addSection(panel, y + 4, "UI_SC_Faction_TheirGoods")
                if stockReason or stashReason then
                    y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                        UI.stateText(stockReason or stashReason))
                end
                for itemIndex = 1, math.min(#factionRows, 48) do
                    local tradeRow = factionRows[itemIndex]
                    y = self:addTradeChoice(panel, y, "request", summary.id, tradeRow,
                        selection.request[tradeRow.item] ~= nil)
                end
                if #factionRows == 0 then
                    y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                        UI.text("UI_SC_Faction_NoGoods"))
                end
                local offered, requested = selectedTradeRows(self, summary.id)
                local quote = SC.Trade.quote(summary.id, offered, requested)
                if quote then
                    y = self:addInformationLine(panel, y, "UI_SC_Faction_Quote",
                        UI.text("UI_SC_Faction_QuoteValue", quote.offerValue,
                            quote.requiredOffer, quote.counterOffer, quote.refusedText))
                end
                y = self:addFactionAction(panel, y, "UI_SC_Faction_CompleteBarter",
                    "barter", summary.id)
            end
        end
    end
    return y
end

function SCUIDetail:buildDebug(panel)
    local y = self:addMoreNavigation(panel, 7, "UI_SC_Tab_Debug")
    if not SC.Config or type(SC.Config.get) ~= "function"
        or SC.Config.get("debugSpawnEnabled") ~= true then
        return self:addInformationLine(panel, y, "UI_SC_Info_Message",
            UI.text("UI_SC_Debug_Disabled"))
    end
    -- CB-01 combat phase tracer. Off by default; flipping it here means a
    -- playtest can start capturing the attack-continuation stutter without
    -- restarting the game or editing a config file.
    y = self:addSection(panel, y, "UI_SC_Debug_Trace")
    local traceOn = SC.Config.get("combatTraceEnabled") == true
    y = self:addInformationLine(panel, y, "UI_SC_Debug_TraceState",
        UI.booleanText(traceOn))
    if SC.CombatTrace and type(SC.CombatTrace.snapshot) == "function" then
        local ok, snapshot = pcall(SC.CombatTrace.snapshot)
        if ok and type(snapshot) == "table" then
            y = self:addInformationLine(panel, y, "UI_SC_Debug_TraceCounts",
                "pairs " .. tostring(snapshot.peakPairs)
                    .. " / sustained " .. tostring(snapshot.sustained)
                    .. " / entries " .. tostring(snapshot.entries)
                    .. " / dropped " .. tostring(snapshot.dropped))
        end
    end
    y = self:addSupportAction(panel, y,
        traceOn and "UI_SC_Debug_TraceOff" or "UI_SC_Debug_TraceOn", "combat_trace")
    -- The two investigation switches. Both are off in any shipped build and
    -- exist so a playtest can answer a question rather than describe it.
    local rangedOn = SC.Config.get("combatRangedTrace") == true
    y = self:addInformationLine(panel, y, "UI_SC_Debug_RangedTraceState",
        UI.booleanText(rangedOn))
    y = self:addSupportAction(panel, y,
        rangedOn and "UI_SC_Debug_RangedTraceOff" or "UI_SC_Debug_RangedTraceOn",
        "ranged_trace")
    local clothingOn = SC.Config.get("logisticsClothingTrace") == true
    y = self:addInformationLine(panel, y, "UI_SC_Debug_ClothingTraceState",
        UI.booleanText(clothingOn))
    y = self:addSupportAction(panel, y,
        clothingOn and "UI_SC_Debug_ClothingTraceOff" or "UI_SC_Debug_ClothingTraceOn",
        "clothing_trace")
    local vitalsOn = SC.Config.get("vitalsStatTrace") == true
    y = self:addInformationLine(panel, y, "UI_SC_Debug_VitalsTraceState",
        UI.booleanText(vitalsOn))
    if SC.VitalsTrace and type(SC.VitalsTrace.snapshot) == "function" then
        local ok, snapshot = pcall(SC.VitalsTrace.snapshot)
        if ok and type(snapshot) == "table" then
            y = self:addInformationLine(panel, y, "UI_SC_Debug_VitalsTraceActors",
                tostring(snapshot.actorCount or 0))
        end
    end
    y = self:addSupportAction(panel, y,
        vitalsOn and "UI_SC_Debug_VitalsTraceOff" or "UI_SC_Debug_VitalsTraceOn",
        "vitals_trace")

    local selected = self.root and self.root.selectedRow or nil
    local movement = selected and selected.actor and SC.Locomotion
        and type(SC.Locomotion.snapshot) == "function"
        and SC.Locomotion.snapshot(selected.actor) or nil
    y = self:addSection(panel, y, "UI_SC_Debug_Movement")
    if movement then
        local navigation, telemetry = movement.navigation or {}, movement.telemetry or {}
        local blocker = navigation.lastBlocker or {}
        y = self:addInformationLine(panel, y, "UI_SC_Debug_MovementState",
            tostring(movement.name) .. " | " .. tostring(movement.phase)
                .. " | " .. tostring(movement.owner) .. " | " .. tostring(movement.action))
        y = self:addInformationLine(panel, y, "UI_SC_Debug_MovementTarget",
            tostring(movement.target or "none") .. " / " .. tostring(movement.next or "none"))
        y = self:addInformationLine(panel, y, "UI_SC_Debug_MovementNative",
            tostring(movement.activityPhase) .. " / " .. tostring(movement.activityOwner)
                .. " / " .. tostring(movement.activityName) .. " | path "
                .. tostring(telemetry.active == true) .. " | pending "
                .. tostring(telemetry.pending == true))
        y = self:addInformationLine(panel, y, "UI_SC_Debug_MovementBlocker",
            tostring(blocker.type or "none") .. " / "
                .. tostring(blocker.recoveryResult or "none") .. " | events "
                .. tostring(#(movement.events or {})))
        y = self:addSupportAction(panel, y, "UI_SC_Debug_MovementCopy", "movement_copy")
        y = self:addSupportAction(panel, y, "UI_SC_Debug_MovementRefresh", "movement_refresh")
        y = self:addSupportAction(panel, y, "UI_SC_Debug_MovementClear", "movement_clear")
    else
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
            UI.text("UI_SC_Debug_MovementUnavailable"))
    end
    local performance = SC.Performance and type(SC.Performance.snapshot) == "function"
        and SC.Performance.snapshot() or nil
    y = self:addSection(panel, y + 4, "UI_SC_Debug_Performance")
    if performance then
        y = self:addInformationLine(panel, y, "UI_SC_Debug_PerformanceFrame",
            string.format("%.2f / %.2f / %.2f ms",
                tonumber(performance.lastFrameMs) or 0,
                tonumber(performance.p95FrameMs) or 0,
                tonumber(performance.maxFrameMs) or 0))
        y = self:addInformationLine(panel, y, "UI_SC_Debug_PerformanceLoad",
            tostring(performance.loadLevel or 0) .. " / "
                .. tostring(performance.overBudgetFrames or 0) .. " / "
                .. tostring(performance.deferredFrames or 0))
        y = self:addInformationLine(panel, y, "UI_SC_Debug_PerformanceWork",
            tostring(performance.yieldedJobs or 0) .. " / "
                .. tostring(performance.cacheHits or 0) .. " / "
                .. tostring(performance.cacheMisses or 0))
        for index = 1, math.min(5, #(performance.topSystems or {})) do
            local metric = performance.topSystems[index]
            y = self:addInformationLine(panel, y, "UI_SC_Debug_PerformanceSystem",
                string.format("%s | p95 %.2f ms | max %.2f ms | %d yields",
                    tostring(metric.label or metric.key), tonumber(metric.p95Ms) or 0,
                    tonumber(metric.maxMs) or 0, tonumber(metric.yielded) or 0))
        end
        for index = 1, math.min(5, #(performance.topActors or {})) do
            local metric = performance.topActors[index]
            y = self:addInformationLine(panel, y, "UI_SC_Debug_PerformanceActor",
                string.format("%s | p95 %.2f ms | max %.2f ms",
                    tostring(metric.label or metric.key), tonumber(metric.p95Ms) or 0,
                    tonumber(metric.maxMs) or 0))
        end
        y = self:addSupportAction(panel, y, "UI_SC_Debug_PerformanceCopy", "performance_copy")
        y = self:addSupportAction(panel, y, "UI_SC_Debug_PerformanceRefresh", "performance_refresh")
        y = self:addSupportAction(panel, y, "UI_SC_Debug_PerformanceReset", "performance_reset")
    else
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
            UI.text("UI_SC_Debug_PerformanceUnavailable"))
    end
    y = self:addSection(panel, y + 4, "UI_SC_Debug_Spawn")
    y = self:addFactionAction(panel, y, "UI_SC_Debug_SpawnOne", "spawn_1")
    y = self:addFactionAction(panel, y, "UI_SC_Debug_SpawnTwo", "spawn_2")
    y = self:addFactionAction(panel, y, "UI_SC_Debug_SpawnThree", "spawn_3")
    y = self:addFactionAction(panel, y, "UI_SC_Debug_SpawnRandom", "spawn_random")
    y = self:addFactionAction(panel, y, "UI_SC_Debug_SpawnOddballRandom",
        "spawn_oddball_random")
    y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
        UI.text("UI_SC_Debug_OddballSpawnHint"))
    y = self:addFactionAction(panel, y, "UI_SC_Debug_SpawnBandits",
        "spawn_bandits_random")
    y = self:addFactionAction(panel, y, "UI_SC_Debug_SpawnBanditsMelee",
        "spawn_bandits_melee")
    y = self:addFactionAction(panel, y, "UI_SC_Debug_SpawnBanditsArmed",
        "spawn_bandits_armed")
    if UI._debugHouseLocator then
        y = self:addFactionAction(panel, y, "UI_SC_Debug_ClearHouseMarker",
            "clear_house_marker")
    end
    local factions = SC.Factions and SC.Factions.list(false) or {}
    if #factions >= 2 and SC.FactionWorld then
        y = self:addSection(panel, y + 4, "UI_SC_Debug_FactionWorld")
        y = self:addFactionAction(panel, y, "UI_SC_Debug_WorldWarning",
            "world_event_shared_warning")
        y = self:addFactionAction(panel, y, "UI_SC_Debug_WorldTrade",
            "world_event_supply_exchange")
        y = self:addFactionAction(panel, y, "UI_SC_Debug_WorldAid",
            "world_event_medical_aid")
        y = self:addFactionAction(panel, y, "UI_SC_Debug_WorldDispute",
            "world_event_boundary_dispute")
    end
    y = self:addSection(panel, y + 4, "UI_SC_Debug_Selected")
    if #factions == 0 then
        y = self:addInformationLine(panel, y, "UI_SC_Debug_Target",
            UI.text("UI_SC_Value_None"))
    end
    for _, faction in ipairs(factions) do
        local id = faction.id
        local location = UI.debugHouseLocation(faction, playerForUI())
        y = self:addInformationLine(panel, y + 4, "UI_SC_Debug_Target",
            tostring(faction.name or id) .. " [" .. tostring(id) .. "]")
        if location then
            y = self:addInformationLine(panel, y, "UI_SC_Debug_House",
                UI.text("UI_SC_Debug_HouseLocation", location.x, location.y,
                    location.z, location.direction, numericText(location.distance, 1)))
            y = self:addFactionAction(panel, y, "UI_SC_Debug_LocateHouse",
                "locate_house", id)
        end
        y = self:addFactionAction(panel, y, "UI_SC_Debug_Inspect", "inspect", id)
        if faction.archetype ~= "bandit_camp" then
        y = self:addFactionAction(panel, y, "UI_SC_Debug_ForceWary", "force_wary", id)
        y = self:addFactionAction(panel, y, "UI_SC_Debug_ForceTrusted", "force_trusted", id)
        y = self:addFactionAction(panel, y, "UI_SC_Debug_ForceHostile", "force_hostile", id)
        y = self:addFactionAction(panel, y, "UI_SC_Debug_ForceRequest", "force_request", id)
        y = self:addFactionAction(panel, y, "UI_SC_Debug_UnlockBarter", "unlock_barter", id)
        y = self:addFactionAction(panel, y, "UI_SC_Debug_LockBarter", "lock_barter", id)
        y = self:addFactionAction(panel, y, "UI_SC_Debug_AdvanceJob", "advance_job", id)
        y = self:addSection(panel, y + 4, "UI_SC_Debug_FactionLife")
        y = self:addFactionAction(panel, y, "UI_SC_Debug_PersonalityParanoid",
            "personality_Paranoid", id)
        y = self:addFactionAction(panel, y, "UI_SC_Debug_PersonalityGenerous",
            "personality_Generous", id)
        y = self:addFactionAction(panel, y, "UI_SC_Debug_PersonalityMilitarized",
            "personality_Militarized", id)
        y = self:addFactionAction(panel, y, "UI_SC_Debug_PersonalityDesperate",
            "personality_Desperate", id)
        y = self:addFactionAction(panel, y, "UI_SC_Debug_PersonalityIsolationist",
            "personality_Isolationist", id)
        y = self:addFactionAction(panel, y, "UI_SC_Debug_PersonalityResourceful",
            "personality_Resourceful", id)
        y = self:addFactionAction(panel, y, "UI_SC_Debug_CrisisSupply",
            "crisis_supply_collapse", id)
        y = self:addFactionAction(panel, y, "UI_SC_Debug_CrisisIllness",
            "crisis_illness", id)
        y = self:addFactionAction(panel, y, "UI_SC_Debug_CrisisDispute",
            "crisis_internal_dispute", id)
        y = self:addFactionAction(panel, y, "UI_SC_Debug_ResolveCrisis",
            "resolve_crisis", id)
        y = self:addFactionAction(panel, y, "UI_SC_Debug_AdvanceRoutine",
            "advance_routine", id)
        y = self:addFactionAction(panel, y, "UI_SC_Debug_AuditResources",
            "audit_resources", id)
        y = self:addFactionAction(panel, y, "UI_SC_Debug_ShareRumour",
            "share_rumour", id)
        y = self:addSection(panel, y + 4, "UI_SC_Debug_SocialContracts")
        y = self:addFactionAction(panel, y, "UI_SC_Debug_ContractSupply",
            "contract_offer_supply", id)
        y = self:addFactionAction(panel, y, "UI_SC_Debug_ContractMedical",
            "contract_offer_medical", id)
        y = self:addFactionAction(panel, y, "UI_SC_Debug_ContractThreat",
            "contract_offer_local_threat", id)
        y = self:addFactionAction(panel, y, "UI_SC_Debug_ContractRetrieve",
            "contract_offer_retrieve_item", id)
        y = self:addFactionAction(panel, y, "UI_SC_Debug_ContractHorde",
            "contract_offer_clear_horde", id)
        for _, complication in ipairs({
            { id = "none", key = "UI_SC_Debug_Complication_none" },
            { id = "hidden_severity", key = "UI_SC_Debug_Complication_hidden_severity" },
            { id = "diverted_delivery", key = "UI_SC_Debug_Complication_diverted_delivery" },
            { id = "rival_objection", key = "UI_SC_Debug_Complication_rival_objection" },
            { id = "broken_reward", key = "UI_SC_Debug_Complication_broken_reward" },
            { id = "private_dissent", key = "UI_SC_Debug_Complication_private_dissent" },
        }) do
            y = self:addFactionAction(panel, y, complication.key,
                "complication_" .. complication.id, id)
        end
        y = self:addFactionAction(panel, y, "UI_SC_Debug_CompleteContract",
            "complete_contract", id)
        y = self:addFactionAction(panel, y, "UI_SC_Debug_ExpireContract",
            "expire_contract", id)
        y = self:addFactionAction(panel, y, "UI_SC_Debug_AccessGuest",
            "contract_access_guest", id)
        y = self:addFactionAction(panel, y, "UI_SC_Debug_AccessDenied",
            "contract_access_denied", id)
        y = self:addFactionAction(panel, y, "UI_SC_Debug_AccessContested",
            "contract_access_contested", id)
        y = self:addSection(panel, y + 4, "UI_SC_Debug_Recruitment")
        y = self:addFactionAction(panel, y, "UI_SC_Debug_RecruitmentPrepare",
            "recruitment_debug_prepare", id)
        y = self:addFactionAction(panel, y, "UI_SC_Debug_RecruitmentCandidate",
            "recruitment_debug_candidate", id)
        y = self:addFactionAction(panel, y, "UI_SC_Debug_RecruitmentTrial",
            "recruitment_debug_trial", id)
        y = self:addFactionAction(panel, y, "UI_SC_Debug_RecruitmentMoreTime",
            "recruitment_debug_decision_more_time", id)
        y = self:addFactionAction(panel, y, "UI_SC_Debug_RecruitmentJoin",
            "recruitment_debug_decision_join", id)
        y = self:addFactionAction(panel, y, "UI_SC_Debug_RecruitmentReturn",
            "recruitment_debug_decision_return", id)
        end
        if faction.archetype == "bandit_camp" then
            y = self:addSection(panel, y + 4, "UI_SC_Debug_BanditControls")
            y = self:addFactionAction(panel, y, "UI_SC_Debug_BanditUnaware",
                "bandit_unaware", id)
            y = self:addFactionAction(panel, y, "UI_SC_Debug_BanditAttacking",
                "bandit_attacking", id)
            y = self:addFactionAction(panel, y, "UI_SC_Debug_BanditPatrol",
                "bandit_patrol_due", id)
        end
        if faction.debugCreated == true then
            y = self:addFactionAction(panel, y, "UI_SC_Debug_Delete", "delete", id)
        end
    end
    return y
end

-- A bar drawn from a 0..10 perk level. Deliberately the same glyph run for
-- every ability so a companion's shape is readable at a glance rather than
-- needing the numbers to be compared one at a time.
local function abilityBar(level)
    level = math.max(0, math.min(10, math.floor(tonumber(level) or 0)))
    local filled, bar = level, ""
    for index = 1, 10 do
        bar = bar .. (index <= filled and "|" or ".")
    end
    return bar
end

local function sheetActor(row)
    if not row or row.id == nil or not SC.Registry
        or type(SC.Registry.byId) ~= "function" then
        return nil
    end
    local ok, record = pcall(SC.Registry.byId, row.id)
    if not ok or type(record) ~= "table" then return nil end
    return record.actor
end

-- The character sheet. Every number here is read back from the live actor, so
-- it reports what Build 42 currently believes about this companion rather than
-- what the mod intended when it spawned them.
function SCUIDetail:buildSheet(panel, row)
    local y = self:addMoreNavigation(panel, 7, "UI_SC_Tab_Sheet")
    local actor = sheetActor(row)
    if actor == nil or not SC.Background or type(SC.Background.sheet) ~= "function" then
        return self:addInformationLine(panel, y, "UI_SC_Info_Message",
            UI.text("UI_SC_Sheet_Unavailable"))
    end
    local ok, sheet = pcall(SC.Background.sheet, actor, row.background)
    if not ok or type(sheet) ~= "table" then
        return self:addInformationLine(panel, y, "UI_SC_Info_Message",
            UI.text("UI_SC_Sheet_Unavailable"))
    end

    y = self:addSection(panel, y, "UI_SC_Sheet_Who")
    y = self:addInformationLine(panel, y, "UI_SC_Sheet_Profession",
        tostring(sheet.profession or UI.text("UI_SC_Value_Unknown")))
    y = self:addInformationLine(panel, y, "UI_SC_Sheet_Aptitude",
        tostring(sheet.aptitude or UI.text("UI_SC_Value_Unknown")))
    y = self:addInformationLine(panel, y, "UI_SC_Sheet_Role",
        UI.humanize(sheet.role or "generalist"))
    y = self:addInformationLine(panel, y, "UI_SC_Sheet_Herbalist",
        UI.text(sheet.herbalist == true and "UI_SC_Sheet_Herbalist_Yes"
            or sheet.herbalist == false and "UI_SC_Sheet_Herbalist_No" or "UI_SC_Value_Unknown"))

    y = self:addSection(panel, y + 4, "UI_SC_Sheet_Abilities")
    for _, ability in ipairs(sheet.abilities or {}) do
        local level = tonumber(ability.level)
        local value = level == nil and UI.text("UI_SC_Value_Unknown")
            or (abilityBar(level) .. "  " .. tostring(level)
                .. (ability.band and ("  " .. ability.band) or ""))
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
            tostring(ability.label) .. "   " .. value)
    end

    y = self:addSection(panel, y + 4, "UI_SC_Sheet_Traits")
    if #(sheet.traits or {}) == 0 then
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
            UI.text("UI_SC_Value_None"))
    else
        local line = ""
        for _, trait in ipairs(sheet.traits) do
            line = line == "" and trait.label or (line .. ", " .. trait.label)
        end
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message", line)
    end

    y = self:addSection(panel, y + 4, "UI_SC_Sheet_Skills")
    if #(sheet.skills or {}) == 0 then
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
            UI.text("UI_SC_Sheet_NoSkills"))
    else
        for _, skill in ipairs(sheet.skills) do
            y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
                UI.humanize(skill.id) .. "   " .. tostring(skill.level))
        end
    end
    return y
end

function SCUIDetail:buildSupport(panel)
    local y = self:addMoreNavigation(panel, 7, "UI_SC_Tab_Support")
    local notice = self.root and PanelLayout.notice(self.root.layoutStorageState)
    if notice then
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message", UI.text(notice))
    end
    local row = self.root and self.root.selectedRow
    local failure = row and row.actionSummary and row.actionSummary.lastFailure
    if failure then
        y = self:addInformationLine(panel, y, "UI_SC_Info_Message",
            tostring(failure.action) .. " | " .. tostring(failure.reason) .. " | "
                .. tostring(failure.targetLabelKey or failure.targetLabel or failure.targetKey))
    end
    if SC.TrapperWork and SC.TrapperWork.summary then
        y = self:addTrappingStatus(panel, y, row, SC.TrapperWork.summary())
    end
    if SC.UIGuidance then y=SC.UIGuidance.buildTips(self,panel,y) end
    y = self:addSection(panel, y, "UI_SC_Support_Health")
    if not SC.Support or type(SC.Support.snapshot) ~= "function" then
        return self:addInformationLine(panel, y, "UI_SC_Info_Message",
            UI.text("UI_SC_Support_Unavailable"))
    end
    local status = SC.Support.snapshot(false)
    local bridge = status.bridge or {}
    local scheduler = status.scheduler or {}
    local diagnostics = status.diagnostics or {}
    local supervisor = status.actionSupervisor or {}
    y = self:addInformationLine(panel, y, "UI_SC_Support_Release", status.release)
    y = self:addInformationLine(panel, y, "UI_SC_Support_GameBuild",
        tostring(status.gameVersion) .. " / " .. tostring(status.expectedGameVersion))
    y = self:addInformationLine(panel, y, "UI_SC_Support_Runtime",
        UI.booleanText(status.runtimeActive))
    y = self:addInformationLine(panel, y, "UI_SC_Support_Bridge",
        UI.humanize(bridge.code or "unknown"))
    y = self:addInformationLine(panel, y, "UI_SC_Support_Provider",
        bridge.provider or UI.text("UI_SC_Value_None"))
    y = self:addInformationLine(panel, y, "UI_SC_Support_Protocol",
        tostring(bridge.observedProtocol or "unavailable") .. " / "
            .. tostring(bridge.expectedProtocol or "unknown"))
    y = self:addInformationLine(panel, y, "UI_SC_Support_BridgeDetail",
        bridge.reason or UI.text("UI_SC_Value_None"))
    y = self:addInformationLine(panel, y, "UI_SC_Support_Action", bridge.advice)
    y = self:addInformationLine(panel, y, "UI_SC_Support_WorldCounts",
        tostring(status.companions or 0) .. " / " .. tostring(status.factions or 0))
    y = self:addInformationLine(panel, y, "UI_SC_Support_Scheduler",
        tostring(scheduler.taskCount or 0) .. " / "
            .. tostring(scheduler.exceptions or 0) .. " / "
            .. tostring(scheduler.deferredFrames or 0))
    y = self:addInformationLine(panel, y, "UI_SC_Support_Diagnostics",
        tostring(diagnostics.reports or 0) .. " / "
            .. tostring(diagnostics.open or 0) .. " / "
            .. tostring(diagnostics.recoveries or 0))
    y = self:addInformationLine(panel, y, "UI_SC_Support_ActionSupervisor",
        tostring(supervisor.active or 0) .. " / "
            .. tostring(supervisor.reservations or 0) .. " / "
            .. tostring(supervisor.leakedReservations or 0) .. " / "
            .. tostring(supervisor.coolingDown or 0))
    if status.disabledReason ~= nil then
        y = self:addInformationLine(panel, y, "UI_SC_Support_DisabledReason",
            status.disabledReason)
    end
    if SC.UIAddonList then y = SC.UIAddonList.build(self, panel, y) end
    y = self:addSection(panel, y + 4, "UI_SC_Support_Actions")
    y = self:addSupportAction(panel, y, "UI_SC_Support_Copy", "copy")
    y = self:addSupportAction(panel, y, "UI_SC_Support_Recheck", "refresh")
    if (tonumber(diagnostics.open) or 0) > 0 then
        y = self:addSupportAction(panel, y, "UI_SC_Support_Retry", "retry")
    end
    return y
end

function SCUIDetail:rebuild(preserveScroll)
    if SC.UIHomeTrip then SC.UIHomeTrip.clearFooter(self) end
    local tracing = SC.Performance and type(SC.Performance.isTracing) == "function"
        and SC.Performance.isTracing() == true
    local rebuildStarted = tracing and detailRefreshClock() or nil
    local rebuildScope = tracing and SC.Performance.beginScope("ui.detail-rebuild") or nil
    local previousY = 0
    if preserveScroll and self.content and self.content.getYScroll then
        previousY = tonumber(self.content:getYScroll()) or 0
    end
    self.infoBindings = {}
    if self.content then
        self.content:setVisible(false)
        dismissChildTooltips(self.content)
        self:removeChild(self.content)
        self.content = nil
    end
    local panel = SCUIClippedScrollPanel:new(
        0, 0, self:getWidth(), self:contentViewportHeight())
    panel:initialise()
    panel.background = false
    panel:instantiate()
    if panel.setScrollChildren then
        panel:setScrollChildren(true)
    end
    if panel.addScrollBars then
        panel:addScrollBars(false)
    end
    self:addChild(panel)
    self.content = panel
    panel.scContentWidth = panel:getWidth()
    local row = self.root and self.root.selectedRow or nil
    self.displayedTab = self.tab
    self.displayedCompanionId = row and row.id or nil
    local bottom = 0
    if self.tab == "status" then
        bottom = self:buildStatus(panel, row)
    elseif self.tab == "talk" then
        bottom = self:buildTalk(panel, row)
    elseif self.tab == "orders" then
        bottom = self:buildOrders(panel)
    elseif self.tab == "loadout" then
        bottom = self:buildLoadout(panel, row)
    elseif self.tab == "base" then
        bottom = self:buildBase(panel, row)
    elseif self.tab == "more" then
        bottom = self:buildMore(panel, row)
    elseif self.tab == "journal" then
        bottom = self:buildJournal(panel, row)
    elseif self.tab == "notebook" and SC.UINotebook then
        bottom = SC.UINotebook.build(self, panel)
    elseif self.tab == "sheet" then
        bottom = self:buildSheet(panel, row)
    elseif self.tab == "groups" then
        bottom = self:buildGroups(panel, row)
    elseif self.tab == "expeditions" then
        bottom = SC.UIExpeditions.build(self, panel)
    elseif self.tab == "factions" then
        bottom = self:buildFactions(panel)
    elseif self.tab == "support" then
        bottom = self:buildSupport(panel)
    elseif self.tab == "debug" then
        bottom = self:buildDebug(panel)
    end
    local contentHeight = math.max(panel:getHeight(), bottom + 8)
    local contentWidth = panel:getWidth()
    self.lastContentHeight = contentHeight
    self.lastContentWidth = contentWidth
    panel:setScrollWidth(contentWidth)
    panel:setScrollHeight(contentHeight)
    local maximumScroll = math.max(0, contentHeight - panel:getHeight())
    if self.scAttentionScroll then previousY = -self.scAttentionScroll; self.scAttentionScroll = nil end
    panel:setYScroll(Bounds.clamp(previousY, -maximumScroll, 0))
    if rebuildScope then
        SC.Performance.endScope(rebuildScope)
        SC.Performance.record("ui.detail-rebuild", self.displayedCompanionId,
            detailRefreshClock() - rebuildStarted, #(panel.childrenInOrder or {}), false)
    end
end

function SCUIDetail:setTab(tab)
    if self.tab == "notebook" and tab ~= "notebook" and SC.UINotebook then SC.UINotebook.leave(self) end
    self.tab = UI.normalizeTab(tab) or "status"
    self.feedback = nil
    self.feedbackUntil = nil
    self:rebuild()
end

function SCUIDetail:render()
    ISPanel.render(self)
    if self.feedback then
        local metrics = self.metrics or UI.layoutMetrics()
        local now = SC.GameplayUtil and type(SC.GameplayUtil.nowMs) == "function"
            and SC.GameplayUtil.nowMs() or 0
        if self.feedbackUntil and now > self.feedbackUntil then
            self.feedback = nil
            self.feedbackUntil = nil
            return
        end
        local wrapWidth = math.max(80, self:getWidth() - 24)
        local wrapKey = tostring(self.feedback) .. "\0" .. tostring(wrapWidth)
        if self.feedbackWrapKey ~= wrapKey then
            self.feedbackWrapKey = wrapKey
            self.feedbackWrapLines = UI.wrapText(UIFont.Small, self.feedback, wrapWidth)
        end
        local lines = self.feedbackWrapLines or {}
        local count = math.min(2, #lines)
        local bannerHeight = 10 + count * metrics.infoLineHeight
        local footerHeight = self:feedbackFooterHeight()
        local footerTop = self:getHeight() - footerHeight
        local top = footerTop + math.max(2, math.floor((footerHeight - bannerHeight) / 2))
        self:drawRect(4, footerTop, self:getWidth() - 8, 1,
            0.72, 0.62, 0.64, 0.55)
        if self.feedbackSuccess then
            self:drawRect(4, top, self:getWidth() - 8, bannerHeight,
                0.82, 0.13, 0.24, 0.12)
        else
            self:drawRect(4, top, self:getWidth() - 8, bannerHeight,
                0.82, 0.36, 0.10, 0.08)
        end
        for index = 1, count do
            self:drawText(lines[index], 10,
                top + 5 + (index - 1) * metrics.infoLineHeight,
                0.94, 0.95, 0.88, 1, UIFont.Small)
        end
    end
end

local function onCollapseButton(target)
    target:setCollapsed(true)
end

local function onDockButton(target)
    target.dockSide = target.dockSide == "right" and "left" or "right"
    target:applyScreenBounds()
    target:updateDockButton()
    target:saveSettings("dock")
    playUISound(UI.MENU_OPEN_SOUND)
end

local function onTabButton(target, button)
    target:setSelectedTab(button.scTab, true)
end

local function onTalkHeaderButton(target)
    target:setSelectedTab("talk", true)
end

local SCUIRoot = ISPanel:derive("SCUIRoot")

function SCUIRoot:setVisible(visible)
    if not visible and self.detail and SC.UINotebook then SC.UINotebook.leave(self.detail) end
    ISPanel.setVisible(self, visible)
    if UI.instance ~= self then return end
    local enabled = self:isVisible() and self.collapsed == false
    if not enabled then UI._scheduledRefreshJob = nil end
    if SC.Scheduler and type(SC.Scheduler.setEnabled) == "function" then
        SC.Scheduler.setEnabled("ui-refresh", enabled)
    end
end

-- Private playtest builds record the UI hit area when a sustained right-click
-- does not put the local player into aim. This keeps an intermittent input
-- blocker observable after it clears, without changing mouse ownership.
local rightHoldStartedAt, rightHoldReported = nil, false

local function probeRightMouseBlocker()
    if not (SC.Config and type(SC.Config.get) == "function"
        and SC.Config.get("debugSpawnEnabled") == true)
        or type(isMouseButtonDown) ~= "function" then return end
    if not isMouseButtonDown(1) then
        rightHoldStartedAt, rightHoldReported = nil, false
        return
    end
    local now = type(getTimestampMs) == "function" and getTimestampMs() or 0
    if not rightHoldStartedAt then rightHoldStartedAt = now; return end
    if rightHoldReported or now - rightHoldStartedAt < 350 then return end
    rightHoldReported = true
    local player = type(getSpecificPlayer) == "function" and getSpecificPlayer(0) or nil
    if not player or safeMethod(player, "getVehicle") ~= nil
        or safeMethod(player, "isAiming") == true then return end
    local mx = type(getMouseX) == "function" and getMouseX() or -1
    local my = type(getMouseY) == "function" and getMouseY() or -1
    local hits = {}
    local elements = UIManager and type(UIManager.getUI) == "function"
        and UIManager.getUI() or nil
    local countValue = elements and safeMethod(elements, "size")
    local count = tonumber(countValue) or 0
    for index = count - 1, 0, -1 do
        local element = safeMethod(elements, "get", index)
        if element and safeMethod(element, "isVisible") == true
            and (safeMethod(element, "isCapture") == true
                or safeMethod(element, "isPointOver", mx, my) == true) then
            local tableValue = safeMethod(element, "getTable")
            local name = tableValue and tableValue.Type or tostring(element)
            hits[#hits + 1] = tostring(name) .. "@"
                .. tostring(safeMethod(element, "getX")) .. ","
                .. tostring(safeMethod(element, "getY")) .. ":"
                .. tostring(safeMethod(element, "getWidth")) .. "x"
                .. tostring(safeMethod(element, "getHeight"))
                .. (safeMethod(element, "isCapture") == true and ":captured" or "")
            if #hits == 5 then break end
        end
    end
    print("[LivingFellows/input] right_hold_no_aim mouse="
        .. tostring(mx) .. "," .. tostring(my)
        .. " panel=" .. tostring(UI.instance and UI.instance.collapsed
            and "collapsed" or "expanded")
        .. " ui=" .. (#hits > 0 and table.concat(hits, " | ") or "none"))
end

function SCUIRoot:new(rect, settings)
    local object = ISPanel.new(self, rect.x, rect.y, rect.width, rect.height)
    object.settings = settings or {}
    object.dockSide = rect.dockSide
    -- The expanded window and collapsed launcher are separate top-level UI
    -- elements. Keeping the root expanded prevents the Collapse button's
    -- mouse-up from also activating a newly shrunken root under the cursor.
    object.collapsed = false
    object.selectedTab = UI.normalizeTab(settings.selectedTab) or "status"
    object.selectedId = nil
    object.selectedRow = nil
    object.metrics = UI.layoutMetrics()
    object.backgroundColor = { r = 0.055, g = 0.065, b = 0.06,
        a = configuredOpacity(1, 0.25, 0.85) }
    object.borderColor = { r = 0.45, g = 0.49, b = 0.42, a = 0.9 }
    object.moveWithMouse = false
    object.resizable = false
    return object
end

function SCUIRoot:createChildren()
    ISPanel.createChildren(self)
    -- A saved collapsed root is intentionally compact. Build hidden children against safe
    -- provisional expanded dimensions, then lay them out when the tab opens.
    local provisionalWidth = math.max(self:getWidth(), Bounds.defaults.expandedMinWidth)
    local provisionalHeight = math.max(self:getHeight(), Bounds.defaults.expandedMinHeight)
    local metrics = self.metrics or UI.layoutMetrics()
    local collapseWidth = math.max(82, UI.textWidth(UIFont.Small, UI.text("UI_SC_Collapse")) + 18)
    local dockWidth = math.max(
        100,
        UI.textWidth(UIFont.Small, UI.text("UI_SC_DockLeft")) + 18,
        UI.textWidth(UIFont.Small, UI.text("UI_SC_DockRight")) + 18
    )
    self.collapseButton = ISButton:new(6, 5, collapseWidth, metrics.buttonHeight, UI.text("UI_SC_Collapse"), self, onCollapseButton)
    self.collapseButton:initialise()
    makeButtonTranslucent(self.collapseButton)
    self:addChild(self.collapseButton)
    self.dockButton = ISButton:new(12 + collapseWidth, 5, dockWidth, metrics.buttonHeight, "", self, onDockButton)
    self.dockButton:initialise()
    makeButtonTranslucent(self.dockButton)
    self:addChild(self.dockButton)
    self.talkButton = ISButton:new(0, 5, 58, metrics.buttonHeight,
        UI.text("UI_SC_Tab_Talk"), self, onTalkHeaderButton)
    self.talkButton:initialise()
    makeButtonTranslucent(self.talkButton)
    self:addChild(self.talkButton)
    self.roster = SCUIRoster:new(6, metrics.headerHeight + 1, 160, provisionalHeight - metrics.headerHeight - 7, self)
    self.roster:initialise()
    self:addChild(self.roster)
    self.tabButtons = {}
    for _, tab in ipairs(UI.tabIds()) do
        local button = ISButton:new(0, 0, 80, metrics.tabHeight, UI.text(TAB_KEYS[tab]), self, onTabButton)
        button:initialise()
        makeButtonTranslucent(button)
        button.scTab = tab
        self:addChild(button)
        self.tabButtons[#self.tabButtons + 1] = button
        if SC.Guidance then
            if tab=="expeditions" then SC.Guidance.control(button,"expeditions",self,false,true)
            elseif tab=="more" then SC.Guidance.control(button,"job",self,false,true) end
        end
    end
    self.detail = SCUIDetail:new(170, metrics.headerHeight + (2 * metrics.tabHeight) + 4, provisionalWidth - 176, provisionalHeight - metrics.headerHeight - (2 * metrics.tabHeight) - 11, self)
    self.detail:initialise()
    self.detail:instantiate()
    self:addChild(self.detail)
    self.detail:setTab(self.selectedTab)
    self:updateDockButton()
    self:applyLayout()
end

function SCUIRoot:updateDockButton()
    if not self.dockButton then
        return
    end
    local key = self.dockSide == "right" and "UI_SC_DockLeft" or "UI_SC_DockRight"
    self.dockButton:setTitle(UI.text(key))
end

function SCUIRoot:applyLayout()
    if not self.roster then
        return
    end
    local width = self:getWidth()
    local height = self:getHeight()
    local metrics = UI.layoutMetrics()
    self.metrics = metrics
    local headerHeight = metrics.headerHeight
    local rosterWidth = Bounds.clamp(math.floor(width * 0.39), 145, 210)
    local detailX = rosterWidth + 12
    local detailWidth = width - detailX - 6
    local tabTop = headerHeight + 1
    local tabHeight = metrics.tabHeight
    local tabColumns = 3
    local maximumTabLabelWidth = 0
    for _, tab in ipairs(UI.tabIds()) do
        maximumTabLabelWidth = math.max(maximumTabLabelWidth, UI.textWidth(UIFont.Small, UI.text(TAB_KEYS[tab])) + 16)
    end
    while tabColumns > 1 and math.floor(detailWidth / tabColumns) < maximumTabLabelWidth do
        tabColumns = tabColumns - 1
    end
    -- At minimum window height and large UI fonts, a one-column tab stack
    -- leaves almost no scrollable detail. Shorten tab captions to keep room.
    local minimumDetailHeight = (5 * metrics.infoLineHeight)
        + (12 + 2 * metrics.infoLineHeight) + 14
    local tabBudget = math.max(tabHeight,
        height - tabTop - 10 - minimumDetailHeight)
    local affordableRows = math.max(1, math.floor(tabBudget / tabHeight))
    tabColumns = math.min(3, math.max(tabColumns,
        math.ceil(#self.tabButtons / affordableRows)))
    local tabRows = math.ceil(#self.tabButtons / tabColumns)
    local tabWidth = math.floor(detailWidth / tabColumns)
    local collapseWidth = math.max(82, UI.textWidth(UIFont.Small, UI.text("UI_SC_Collapse")) + 18)
    local dockWidth = math.max(
        100,
        UI.textWidth(UIFont.Small, UI.text("UI_SC_DockLeft")) + 18,
        UI.textWidth(UIFont.Small, UI.text("UI_SC_DockRight")) + 18
    )
    self.collapseButton:setX(6)
    self.collapseButton:setY(5)
    self.collapseButton:setWidth(collapseWidth)
    self.collapseButton:setHeight(metrics.buttonHeight)
    self.dockButton:setX(12 + collapseWidth)
    self.dockButton:setY(5)
    self.dockButton:setWidth(dockWidth)
    self.dockButton:setHeight(metrics.buttonHeight)
    self.talkButton:setX(width - 64)
    self.talkButton:setY(5)
    self.talkButton:setWidth(58)
    self.talkButton:setHeight(metrics.buttonHeight)
    self.titleX = 18 + collapseWidth + dockWidth
    self.roster:setX(6)
    self.roster:setY(headerHeight + 1)
    self.roster:setWidth(rosterWidth)
    self.roster:setHeight(height - headerHeight - 7)
    self.roster.metrics = metrics
    self.roster.fontHgt = metrics.fontHeight
    self.roster.itemheight = metrics.rosterItemHeight
    for _, item in ipairs(self.roster.items or {}) do
        item.height = metrics.rosterItemHeight
    end
    for index, button in ipairs(self.tabButtons) do
        local column = (index - 1) % tabColumns
        local row = math.floor((index - 1) / tabColumns)
        local buttonWidth = column == tabColumns - 1
            and detailWidth - (column * tabWidth) or tabWidth
        local title = UI.text(TAB_KEYS[button.scTab])
        button:setX(detailX + (column * tabWidth))
        button:setY(tabTop + (row * tabHeight))
        button:setWidth(buttonWidth)
        button:setHeight(tabHeight)
        button:setTitle(fitText(UIFont.Small, title,
            math.max(24, buttonWidth - 12)))
        button.tooltip = title
    end
    local detailY = tabTop + (tabRows * tabHeight) + 3
    self.detail:setX(detailX)
    self.detail:setY(detailY)
    self.detail:setWidth(detailWidth)
    self.detail:setHeight(height - detailY - 7)
    self.detail.metrics = metrics
    if self.detail.content then
        self.detail.content:setWidth(detailWidth)
        self.detail.content:setHeight(self.detail:contentViewportHeight())
    end
    self.detail:rebuild(true)
    self:updateTabButtons()
    self.cachedTitleKey, self.cachedTitle = nil, nil
end

function SCUIRoot:updateTabButtons()
    if self.talkButton then
        self.talkButton.backgroundColor = self.selectedTab == "talk"
            and { r = 0.34, g = 0.38, b = 0.27,
                a = configuredOpacity(1.15, 0.46, 0.88) }
            or { r = 0.12, g = 0.13, b = 0.12,
                a = configuredOpacity(0.88, 0.22, 0.78) }
    end
    for _, button in ipairs(self.tabButtons or {}) do
        if button.scTab == self.selectedTab
            or (button.scTab == "more" and MORE_TABS[self.selectedTab] == true) then
            button.backgroundColor = { r = 0.34, g = 0.38, b = 0.27,
                a = configuredOpacity(1.15, 0.46, 0.88) }
        else
            button.backgroundColor = { r = 0.12, g = 0.13, b = 0.12,
                a = configuredOpacity(0.88, 0.22, 0.78) }
        end
    end
end

function SCUIRoot:setSelectedTab(tab, clicked)
    local previous = self.selectedTab
    self.selectedTab = UI.normalizeTab(tab) or "status"
    if SC.Guidance then SC.Guidance.report("tab",{tab=self.selectedTab}) end
    -- Leaving the Loadout tab (where the companion inventory is opened): hand the
    -- player's loot pane back the way it was if we borrowed it.
    if previous == "loadout" and self.selectedTab ~= "loadout" then
        UI.restoreInventory()
    end
    self.detail:setTab(self.selectedTab)
    self:updateTabButtons()
    if not self.profileLayout or clicked and self.selectedTab ~= "debug" then
        self:saveSettings("tab")
    end
end

function SCUIRoot:restorePreferredTab()
    if self.profileLayout and self.selectedTab ~= self.settings.selectedTab then
        self:setSelectedTab(self.settings.selectedTab)
    end
end

function SCUIRoot:setChromeVisible(visible)
    if self.collapseButton then self.collapseButton:setVisible(visible) end
    if self.dockButton then self.dockButton:setVisible(visible) end
    if self.talkButton then self.talkButton:setVisible(visible) end
    if self.roster then self.roster:setVisible(visible) end
    if self.detail then self.detail:setVisible(visible) end
    for _, button in ipairs(self.tabButtons or {}) do
        button:setVisible(visible)
    end
end

function SCUIRoot:applyRect(rect)
    if not rect then return end
    -- Build 42 clamps setX() against the element's current width. Applying the
    -- edge position before shrinking a right-docked panel leaves the tab at the
    -- expanded panel's old left edge. Size first, then place, for both docks.
    self:setWidth(rect.width)
    self:setHeight(rect.height)
    self:setX(rect.x)
    self:setY(rect.y)
end

function SCUIRoot:setCollapsed(collapsed, initial, soundHandled, temporary)
    local requested = collapsed == true
    local changed = self.collapsed ~= requested
    local sw, sh = screenSize()
    if requested then
        -- Minimizing the panel: give the player's loot pane back if we borrowed it.
        UI.restoreInventory()
        if not self.collapsed and not self.profileLayout then
            self.settings.expandedY = self:getY()
            self.settings.width = self:getWidth()
            self.settings.height = self:getHeight()
            if not initial then
                self.settings.edgeY = self:getY()
            end
        end
        self.collapsed = true
        if not self.profileLayout then self.settings.collapsed = true end
        self:setVisible(false)
        UI.showCollapsedLauncher(self)
    else
        self.collapsed = false
        if not self.profileLayout then self.settings.collapsed = false end
        if changed and not initial and not temporary then self:restorePreferredTab() end
        UI.hideCollapsedLauncher()
        local rect = Bounds.expandedRect(
            sw, sh, self.dockSide,
            self.settings.expandedY or self:getY(),
            self.settings.width,
            self.settings.height)
        self:applyRect(rect)
        self:setChromeVisible(true)
        self:applyLayout()
        self:refreshRoster()
        self:setVisible(true)
        self:bringToTop()
    end
    if not initial then
        if not temporary then self:saveSettings("collapse") end
        if changed and soundHandled ~= true then
            playUISound(requested and UI.MENU_CLOSE_SOUND or UI.MENU_OPEN_SOUND)
        end
    end
end

function SCUIRoot:applyScreenBounds()
    local sw, sh = screenSize()
    if self.collapsed then
        UI.showCollapsedLauncher(self)
    else
        local rect = Bounds.expandedRect(sw, sh, self.dockSide, self:getY(), self:getWidth(), self:getHeight())
        self:applyRect(rect)
        self:applyLayout()
    end
    self.lastScreenWidth = sw
    self.lastScreenHeight = sh
end

function SCUIRoot:saveSettings(change)
    if self.profileLayout then
        local settings = self.settings
        if change == "tab" then
            settings.selectedTab = PanelLayout.tab(self.selectedTab)
        elseif change == "dock" then
            settings.dockSide = self.dockSide
        elseif change == "resize" then
            settings.expandedY = self:getY()
            settings.width = self:getWidth()
            settings.height = self:getHeight()
        elseif change == "move" then
            settings.expandedY = self:getY()
        elseif change == "launcher" then
            settings.edgeY = UI.launcher and UI.launcher:getY() or settings.edgeY
        elseif change == "collapse" then
            settings.collapsed = self.collapsed
            if self.collapsed and settings.edgeY == nil and UI.launcher then
                settings.edgeY = UI.launcher:getY()
            end
        else
            return
        end
        if self.layoutPending then return end
        local ok, state = PanelLayout.save(settings)
        self.layoutStorageState = ok and "ok" or (PanelLayout.notice(state) and state or "failed")
        if not ok then
            setButtonFeedback(self.detail, UI.text(PanelLayout.notice(self.layoutStorageState)), false)
        end
        return
    end

    local settings = UI.getSettings()
    settings.dockSide = self.dockSide
    settings.collapsed = self.collapsed
    settings.selectedTab = self.selectedTab
    settings.x = self:getX()
    settings.y = self:getY()
    if self.collapsed then
        settings.edgeY = UI.launcher and UI.launcher:getY()
            or self.settings.edgeY or self:getY()
    else
        settings.expandedY = self:getY()
        settings.width = self:getWidth()
        settings.height = self:getHeight()
    end
    self.settings = settings
end

local function serviceActorEntry(value)
    if not value then return false end
    local actor = type(value) == "table" and value.actor or nil
    if type(value) == "table" and actor == nil and type(value.id) == "string"
        and SC.Registry and type(SC.Registry.byId) == "function" then
        local record = SC.Registry.byId(value.id)
        actor = record and record.actor
    end
    if type(value) ~= "table" then actor = value end
    return actor ~= nil and (SC.TaxiService and SC.TaxiService.isDriver
        and SC.TaxiService.isDriver(actor) == true
        or SC.TraderVisits and SC.TraderVisits.isActor(actor) == true)
end

function SCUIRoot:refreshRoster(preferredId, description, preserveScroll, deferDetailRefresh)
    if not self.roster then
        return
    end
    local previousSelectedId = self.selectedId
    local selectedId = preferredId or self.selectedId
    local descriptionId = type(description) == "table" and (description.id or description.companionId) or nil
    selectedId = selectedId or descriptionId
    local previousScroll = tonumber(self.roster:getYScroll()) or 0
    local player = playerForUI()
    local preparedEntries = self.preparedRefreshEntries
    self.preparedRefreshEntries = nil
    local entries = type(preparedEntries) == "table" and preparedEntries or {}
    local descriptionApplied = false
    local livingFn = SC.Registry and (SC.Registry.livingFor or SC.Registry.living)
    if preparedEntries == nil and type(livingFn) == "function" then
        local token = SC.Runtime and type(SC.Runtime.frameSerial) == "function"
            and SC.Runtime.frameSerial() or nil
        local ok, living = pcall(livingFn, token)
        if ok and type(living) == "table" then
            for _, entry in pairs(living) do
                local row = UI.describeEntry(entry, player)
                if row.factionMember ~= true and row.factionId == nil then
                    if type(description) == "table" and row.id == (descriptionId or selectedId) then
                        copySummary(row, description)
                        row = UI.projectExpeditionRow(row, player)
                        descriptionApplied = true
                    end
                    entries[#entries + 1] = row
                end
            end
        end
    end
    if type(description) == "table" and not descriptionApplied then
        local row = UI.describeEntry(description, player)
        if row.id ~= "" and row.factionMember ~= true and row.factionId == nil then
            entries[#entries + 1] = row
            descriptionApplied = true
        end
    end
    -- A household guest can be the explicit conversation target without adding
    -- the whole household to the companion roster or enabling party commands.
    if self.socialFocusId then
        local included = false
        for _, row in ipairs(entries) do if row.id == self.socialFocusId then included = true; break end end
        local record = not included and SC.Registry and SC.Registry.byId(self.socialFocusId)
        if record and record.actor then
            local row = UI.describeEntry(record.actor, player)
            if row.id == self.socialFocusId and row.alive ~= false then entries[#entries + 1] = row end
        end
    end
    local expedition = SC.Expedition
    local view = expedition and type(expedition.describeForPlayer) == "function"
        and expedition.describeForPlayer(player) or nil
    if view and type(view.members) == "table" then
        local included = {}
        for _, row in ipairs(entries) do included[row.id] = true end
        for _, member in ipairs(view.members) do
            if not included[member.id] then
                entries[#entries + 1] = UI.projectExpeditionRow({
                    id = member.id, name = member.name, recruited = true,
                }, player)
            end
        end
    end
    for index = #entries, 1, -1 do
        if serviceActorEntry(entries[index]) then table.remove(entries, index) end
    end
    for index, row in ipairs(entries) do
        row.name = UI.displayName(row, row.name)
        entries[index] = UI.projectExpeditionRow(row, player)
    end
    table.sort(entries, function(left, right)
        local leftPriority = Format.rosterPriority(left)
        local rightPriority = Format.rosterPriority(right)
        if leftPriority ~= rightPriority then
            return leftPriority < rightPriority
        end
        local leftName = string.lower(tostring(left.name or ""))
        local rightName = string.lower(tostring(right.name or ""))
        if leftName == rightName then
            return tostring(left.id or "") < tostring(right.id or "")
        end
        return leftName < rightName
    end)
    local selectedIndex = nil
    for index, row in ipairs(entries) do
        row.tooltip = summaryTooltip(row)
        if selectedId and row.id == selectedId then selectedIndex = index end
    end
    if not selectedIndex and #entries > 0 then selectedIndex = 1 end

    -- Scheduled refresh runs twice per second. Replacing all ISUI children at
    -- that cadence causes visible flashes. When roster membership/order is
    -- unchanged, replace only the row data that drawItem reads and rebuild the
    -- selected detail view solely when its meaningful state changed.
    local canReuse = #entries == #(self.roster.items or {})
    if canReuse then
        for index, row in ipairs(entries) do
            local item = self.roster.items[index]
            if not item or not item.item or item.item.id ~= row.id then
                canReuse = false
                break
            end
        end
    end
    if canReuse then
        for index, row in ipairs(entries) do
            local item = self.roster.items[index]
            item.item = row
            item.text = row.name
            item.tooltip = row.tooltip
        end
        self.roster.selected = selectedIndex or 0
        self.selectedRow = selectedIndex and entries[selectedIndex] or nil
        self.selectedId = self.selectedRow and self.selectedRow.id or nil
        -- The debug panel can contain hundreds of controls once several
        -- households exist.  Rebuilding it on every scheduled roster pulse made
        -- merely leaving Debug open cost 190-600 ms.  Its movement/performance
        -- sections already have explicit Refresh buttons, so scheduled work may
        -- update the cheap roster rows while leaving the diagnostic snapshot
        -- stable until the user requests it.  Membership changes still take the
        -- full rebuild path below so selection never points at a removed actor.
        if deferDetailRefresh == true then return end
        local signature = detailStructureSignature(self.selectedRow, self.selectedTab)
        if self.selectedTab == "factions" or self.selectedTab == "debug" then
            signature = signature .. ":" .. factionDetailSignature()
        elseif self.selectedTab == "base" then
            signature = signature .. ":" .. baseDetailSignature()
        end
        local detailChanged = self.detail and (
            self.detail.displayedCompanionId ~= self.selectedId
            or self.detail.displayedTab ~= self.detail.tab
            or self.detailRowSignature ~= signature)
        self.detailRowSignature = signature
        if detailChanged then self.detail:rebuild(true)
        elseif self.detail and self.detail:refreshValues() ~= true then
            self.detail:rebuild(true)
        end
        return
    end

    self.roster.smoothScrollTargetY = nil
    self.roster.smoothScrollY = nil
    self.roster:setYScroll(0)
    self.roster:setScrollHeight(0)
    self.roster:clear()
    self.roster:setScrollHeight(0)
    local contentHeight = 0
    for index, row in ipairs(entries) do
        self.roster:addItem(row.name, row, row.tooltip)
        contentHeight = contentHeight + (self.roster.itemheight or 0)
    end
    self.roster:setScrollHeight(contentHeight)
    local maximumScroll = math.max(0, contentHeight - self.roster:getHeight())
    local desiredScroll = preserveScroll == false and 0 or previousScroll
    self.roster:setYScroll(Bounds.clamp(desiredScroll, -maximumScroll, 0))
    self.roster.selected = selectedIndex or 0
    local actualSelectedId = selectedIndex and entries[selectedIndex] and entries[selectedIndex].id or nil
    self:onRosterSelectionChanged(self.roster.selected, previousSelectedId ~= nil and previousSelectedId == actualSelectedId)
end

function SCUIRoot:onRosterSelectionChanged(index, preserveDetailScroll)
    local item = self.roster and self.roster.items[index] or nil
    self.selectedRow = item and item.item or nil
    self.selectedId = self.selectedRow and self.selectedRow.id or nil
    self.detailRowSignature = detailStructureSignature(self.selectedRow, self.selectedTab)
    if self.selectedTab == "factions" or self.selectedTab == "debug" then
        self.detailRowSignature = self.detailRowSignature .. ":" .. factionDetailSignature()
    elseif self.selectedTab == "base" then
        self.detailRowSignature = self.detailRowSignature .. ":" .. baseDetailSignature()
    end
    if self.detail then
        self.detail:rebuild(preserveDetailScroll == true)
    end
end

function SCUIRoot:isUserInteracting()
    if self.dragging or self.resizingNow then return true end
    local rosterBar = self.roster and self.roster.vscroll or nil
    local content = self.detail and self.detail.content or nil
    local detailBar = content and content.vscroll or nil
    if rosterBar and (rosterBar.scrolling == true
        or safeMethod(rosterBar, "getIsCaptured") == true) then return true end
    if detailBar and (detailBar.scrolling == true
        or safeMethod(detailBar, "getIsCaptured") == true) then return true end
    -- ISUIElement.children is keyed by global element IDs, so ipairs normally
    -- sees none of these controls. childrenInOrder is the engine-maintained
    -- dense list. Guard both halves of the click as well as the open popup so a
    -- 500 ms roster refresh cannot destroy a combo between mouse-down and-up.
    for _, child in ipairs(content and content.childrenInOrder or {}) do
        if child and child.isCombobox == true
            and (child.sawMouseDown == true or child.expanded == true) then return true end
    end
    if type(isMouseButtonDown) == "function" and isMouseButtonDown(0)
        and safeMethod(self, "isMouseOver") == true then return true end
    return false
end

function SCUIRoot:onMouseDown(x, y)
    self.dragStartY = self:getY()
    self.dragStartWidth, self.dragStartHeight = self:getWidth(), self:getHeight()
    self.dragDistance = 0
    self.dragging = true
    self.resizingNow = not self.collapsed and x >= self:getWidth() - 14 and y >= self:getHeight() - 14
    if self.setCapture then self:setCapture(true) end
    return true
end

function SCUIRoot:onMouseMove(dx, dy)
    if not self.dragging then
        return false
    end
    self.dragDistance = self.dragDistance + math.abs(tonumber(dx) or 0) + math.abs(tonumber(dy) or 0)
    if self.resizingNow then
        local widthDelta = tonumber(dx) or 0
        if self.dockSide == "right" then
            widthDelta = -widthDelta
        end
        local sw, sh = screenSize()
        local rect = Bounds.resizedRect(sw, sh, self.dockSide, self:getY(), self:getWidth() + widthDelta, self:getHeight() + (tonumber(dy) or 0))
        self:applyRect(rect)
        self:applyLayout()
    else
        local sw, sh = screenSize()
        local requestedY = self:getY() + (tonumber(dy) or 0)
        local rect
        if self.collapsed then
            rect = Bounds.collapsedRect(sw, sh, self.dockSide, requestedY)
        else
            rect = Bounds.expandedRect(sw, sh, self.dockSide, requestedY, self:getWidth(), self:getHeight())
        end
        self:setX(rect.x)
        self:setY(rect.y)
    end
    return true
end

function SCUIRoot:onMouseUp(x, y)
    local change
    if self.dragging then
        if self.resizingNow and (self:getWidth() ~= self.dragStartWidth
            or self:getHeight() ~= self.dragStartHeight) then
            change = "resize"
        elseif not self.resizingNow and self:getY() ~= self.dragStartY then
            change = "move"
        end
    end
    self.dragging = false
    self.resizingNow = false
    if self.setCapture then self:setCapture(false) end
    if change or not self.profileLayout then self:saveSettings(change) end
    return true
end

function SCUIRoot:onMouseMoveOutside(dx, dy)
    return self:onMouseMove(dx, dy)
end

function SCUIRoot:onMouseUpOutside(x, y)
    return self:onMouseUp(x, y)
end

function SCUIRoot:prerender()
    probeRightMouseBlocker()
    local sw, sh = screenSize()
    if sw ~= self.lastScreenWidth or sh ~= self.lastScreenHeight then
        self:applyScreenBounds()
    end
    local opacity = configuredOpacity(1, 0.25, 0.85)
    if self.cachedBackgroundOpacity ~= opacity then
        self.cachedBackgroundOpacity = opacity
        self.backgroundColor = { r = 0.055, g = 0.065, b = 0.06, a = opacity }
    end
    ISPanel.prerender(self)
end

function SCUIRoot:render()
    ISPanel.render(self)
    if SC.UIAttention then SC.UIAttention.present(self) end
    if SC.UIGuidance then SC.UIGuidance.draw(self) end
    local metrics = self.metrics or UI.layoutMetrics()
    local titleX = self.titleX or 202
    local maximumTitleWidth = math.max(1, self:getWidth() - titleX - 72)
    local core = type(getCore) == "function" and getCore() or nil
    local locale = core and safeMethod(core, "getOptionLanguageName") or ""
    local translatedTitle = UI.text("UI_SC_Title")
    local titleKey = tostring(maximumTitleWidth) .. "\0" .. tostring(locale)
        .. "\0" .. tostring(translatedTitle)
    if self.cachedTitleKey ~= titleKey then
        self.cachedTitleKey = titleKey
        self.cachedTitle = fitText(UIFont.Small, translatedTitle, maximumTitleWidth)
    end
    local title = self.cachedTitle or translatedTitle
    self:drawText(title, titleX, math.floor((metrics.headerHeight - metrics.fontHeight) / 2), 0.91, 0.89, 0.76, 1, UIFont.Small)
    Pixels.draw(self, "grip", self:getWidth() - 11, self:getHeight() - 11, 2, 0.58, 0.60, 0.51, 0.8)
end

local SCUICollapsedLauncher = ISPanel:derive("SCUICollapsedLauncher")

function SCUICollapsedLauncher:new(rect, root)
    local object = ISPanel.new(self, rect.x, rect.y, rect.width, rect.height)
    object.root = root
    object.dockSide = rect.dockSide
    object.background = false
    object.moveWithMouse = false
    object.dragging = false
    object.dragDistance = 0
    return object
end

function SCUICollapsedLauncher:applyRect(rect)
    self.dockSide = rect.dockSide
    self:setWidth(rect.width)
    self:setHeight(rect.height)
    self:setX(rect.x)
    self:setY(rect.y)
end

function SCUICollapsedLauncher:applyScreenBounds(savedY)
    local sw, sh = screenSize()
    local dockSide = self.root and self.root.dockSide or self.dockSide
    self:applyRect(Bounds.collapsedRect(sw, sh, dockSide, savedY or self:getY()))
    self.lastScreenWidth = sw
    self.lastScreenHeight = sh
end

function SCUICollapsedLauncher:onMouseDown(x, y)
    if not UI.launcherContains(x, y, self:getWidth(), self:getHeight()) then return false end
    self.dragging = true
    self.dragDistance = 0
    self.dragStartY = self.root and self.root.profileLayout and self:getY() or nil
    if self.setCapture then self:setCapture(true) end
    return true
end

function SCUICollapsedLauncher:onMouseMove(dx, dy)
    if not self.dragging then return false end
    self.dragDistance = self.dragDistance
        + math.abs(tonumber(dx) or 0) + math.abs(tonumber(dy) or 0)
    self:applyScreenBounds(self:getY() + (tonumber(dy) or 0))
    return true
end

function SCUICollapsedLauncher:onMouseMoveOutside(dx, dy)
    return self:onMouseMove(dx, dy)
end

function SCUICollapsedLauncher:onMouseUp(x, y)
    -- The launcher can be inserted into UIManager during the Collapse
    -- button's mouse-up dispatch. Ignore that release unless this separate
    -- element received its own preceding mouse-down.
    if not self.dragging then return false end
    local wasClick = (self.dragDistance or 0) < 4
        and UI.launcherContains(x, y, self:getWidth(), self:getHeight())
    self.dragging = false
    if self.setCapture then self:setCapture(false) end
    if wasClick and self.root then
        -- Play while the launcher still owns the completed click. Opening the
        -- large panel can rebuild many controls before setCollapsed returns;
        -- passing soundHandled prevents the shared transition from replaying it.
        playUISound(UI.MENU_OPEN_SOUND)
        self.root:setCollapsed(false, false, true)
    elseif self.root and (not self.root.profileLayout or self:getY() ~= self.dragStartY) then
        self.root:saveSettings("launcher")
    end
    return true
end

function SCUICollapsedLauncher:onMouseUpOutside(x, y)
    return self:onMouseUp(x, y)
end

function UI.launcherContains(x, y, width, height)
    if x < 0 or y < 0 or x > width or y > height then return false end
    -- The rounded artwork is scaled independently along each axis.
    local radiusX, radiusY = 10 * width / 64, 10 * height / 80
    local cx = Bounds.clamp(x, radiusX, width - radiusX)
    local cy = Bounds.clamp(y, radiusY, height - radiusY)
    return ((x - cx) / radiusX) ^ 2 + ((y - cy) / radiusY) ^ 2 <= 1
end

function SCUICollapsedLauncher:prerender()
    probeRightMouseBlocker()
    local sw, sh = screenSize()
    if sw ~= self.lastScreenWidth or sh ~= self.lastScreenHeight then
        self:applyScreenBounds()
    end
    ISPanel.prerender(self)
    if SC.UIAttention then SC.UIAttention.present(self) end
    if SC.UIGuidance then SC.UIGuidance.launcher(self) end
    UI._launcherTextures = UI._launcherTextures or {
        fill = getTexture("media/textures/UI/LFLauncherFill.png"),
        border = getTexture("media/textures/UI/LFLauncherBorder.png"),
        badge = getTexture("media/textures/UI/LFAlertBadge.png"),
    }
    local textures = UI._launcherTextures
    local width, height = self:getWidth(), self:getHeight()
    local scale = width / Bounds.defaults.collapsedWidth
    local hover = UI.launcherContains(self:getMouseX(), self:getMouseY(), width, height)
    local down = self.dragging and (self.dragDistance or 0) < 4
    local offset = down and math.max(1, math.floor(scale)) or 0
    if textures.fill then
        self:drawTextureScaled(textures.fill, 0, 0, width, height, .96,
            down and .075 or hover and .14 or .106, down and .08 or hover and .15 or .114, .106)
        self:drawTextureScaled(textures.border, 0, 0, width, height, hover and 1 or .55, .851, .525, .231)
    end
    local labelX, arrowX = math.floor(width * .33), math.floor(width * .73)
    local font = UIFont.Large or UIFont.Small
    if UI.textWidth(font, "LF") > width * .48 then font = UIFont.Medium or UIFont.Small end
    if UI.textWidth(font, "LF") > width * .48 then font = UIFont.Small end
    self:drawTextCentre("LF", labelX, math.floor((height - UI.fontHeight(font)) / 2) + offset,
        .851, .525, .231, 1, font)
    local chevron = self.dockSide == "right" and "chevronLeft" or "chevronRight"
    local iconScale = math.max(2, math.floor(2 * scale))
    local chevronWidth, chevronHeight = Pixels.measure(chevron, iconScale)
    local arrowTop = 0
    local count = SC.UIAttention and SC.UIAttention.count() or 0
    if count > 0 and textures.badge then
        local size, top = math.floor(18 * scale), math.floor(2 * scale)
        self:drawTextureScaled(textures.badge, arrowX - size / 2, top, size, size, 1, .90, .58, .24)
        self:drawTextCentre(SC.UIAttention.urgent() and "!" or tostring(math.min(99, count)), arrowX,
            top + (size - UI.fontHeight(UIFont.Small)) / 2, .08, .09, .08, 1, UIFont.Small)
        arrowTop = top + size
    end
    Pixels.draw(self, chevron, arrowX - math.floor(chevronWidth / 2),
        math.floor((arrowTop + height - chevronHeight) / 2) + offset, iconScale, .85, .77, .65, 1)
    self.tooltip = UI.text("UI_SC_Feedback_launcher_hint", UI.hotkeyName())
end

function UI.showCollapsedLauncher(root)
    if not root then return nil end
    local sw, sh = screenSize()
    local settings = root.settings or UI.getSettings()
    local rect = Bounds.collapsedRect(sw, sh, root.dockSide,
        settings.edgeY or settings.expandedY or root:getY())
    local launcher = UI.launcher
    if not launcher then
        launcher = SCUICollapsedLauncher:new(rect, root)
        launcher:initialise()
        launcher:instantiate()
        launcher:addToUIManager()
        UI.launcher = launcher
    else
        launcher.root = root
        launcher:applyRect(rect)
    end
    launcher.lastScreenWidth = sw
    launcher.lastScreenHeight = sh
    launcher:setVisible(true)
    launcher:bringToTop()
    root:setVisible(false)
    return launcher
end

function UI.hideCollapsedLauncher()
    if UI.launcher then
        UI.launcher:setVisible(false)
    end
end

local function primaryLayoutData()
    local player = type(getSpecificPlayer) == "function" and getSpecificPlayer(0) or nil
    local data = safeMethod(player, "getModData")
    if type(data) == "table" then return data end
end

function UI.ensureControl()
    if UI.instance and UI.instance.layoutPending and primaryLayoutData() then
        UI.close()
    end
    if UI.instance then
        if UI.instance.collapsed then
            UI.showCollapsedLauncher(UI.instance)
        else
            UI.instance:setVisible(true)
        end
        return UI.instance
    end
    local primary = primaryLayoutData()
    local settings, state = PanelLayout.load(primary, UI.SETTINGS_KEY, UI.SETTINGS_VISIBILITY_REVISION)
    local profileLayout = settings ~= nil
    if not profileLayout then
        settings = UI.getSettings()
        if tonumber(settings.visibilityRevision) ~= UI.SETTINGS_VISIBILITY_REVISION then
            -- Old, almost-invisible launcher positions get one expanded startup.
            settings.collapsed = false
            settings.visibilityRevision = UI.SETTINGS_VISIBILITY_REVISION
        elseif settings.collapsed == nil then
            settings.collapsed = false
        end
    end
    settings.dockSide = Bounds.normalizeDock(settings.dockSide)
    local sw, sh = screenSize()
    local rect = Bounds.expandedRect(
        sw, sh, settings.dockSide,
        settings.expandedY, settings.width, settings.height)
    local root = SCUIRoot:new(rect, settings)
    root.profileLayout = profileLayout
    root.layoutPending = state == "missing" and primary == nil
    root.layoutStorageState = state
    root:initialise()
    root:instantiate()
    root:addToUIManager()
    -- Keep both forms of the dashboard in the normal stack so the next world menu can cover them.
    root.lastScreenWidth = sw
    root.lastScreenHeight = sh
    UI.instance = root
    root:setCollapsed(settings.collapsed == true, true)
    return root
end

function UI.open(tab, companionId, description)
    if SC.Guidance then SC.Guidance.report("panel") end
    local root = UI.ensureControl()
    local requestedTab = UI.normalizeTab(tab) or (description and "status" or nil)
    root:setVisible(true)
    root:bringToTop()
    if root.collapsed then
        root:setCollapsed(false, false, false, root.profileLayout and requestedTab ~= nil)
    end
    root:applyScreenBounds()
    local descriptionId = type(description) == "table" and (description.id or description.companionId) or nil
    root.socialFocusId = requestedTab == "talk" and (companionId or descriptionId) or nil
    root:refreshRoster(companionId or descriptionId, description, true)
    if requestedTab == "talk" and SC.PeopleStrangers then
        SC.PeopleStrangers.greet(root.socialFocusId)
    end
    if requestedTab then
        root:setSelectedTab(requestedTab)
    else
        root:restorePreferredTab()
    end
    return root
end

function UI.showStatus(description)
    local companionId = type(description) == "table" and (description.id or description.companionId) or nil
    return UI.open("status", companionId, description)
end

function UI.reviewAttention(row)
    if row.support then
        UI.open("support")
        return
    end
    UI._focusAttention = row.crisis and row.id or row.jobId
    UI.open("base", row.subjectId)
    if UI._focusAttention and UI.instance and UI.instance.detail then UI.instance.detail:rebuild(false) end
end

function UI.openInventory(actor, player)
    return Bridge.openInventory(actor, player or playerForUI())
end

-- Put the local player's loot pane back after we borrowed it for a companion's
-- inventory (called when the panel closes/minimizes or leaves the Loadout tab,
-- and on companion removal / world reset).
function UI.restoreInventory()
    if Bridge and type(Bridge.restoreInventory) == "function" then
        return Bridge.restoreInventory()
    end
    return true
end

function UI.openHealth(actor, player)
    return SC.MedicalUI.open(actor, player or playerForUI())
end

function UI.isOpen()
    return UI.instance ~= nil and UI.instance:isVisible() and UI.instance.collapsed == false
end

local function uiRefreshClock()
    if SC.GameplayUtil and type(SC.GameplayUtil.nowMs) == "function" then
        return SC.GameplayUtil.nowMs()
    end
    return math.floor((os.clock and os.clock() or 0) * 1000)
end

local function uiRefreshDurationClock()
    if SC.Performance and type(SC.Performance.preciseNowMs) == "function" then
        return SC.Performance.preciseNowMs()
    end
    return uiRefreshClock()
end

local function beginScheduledUIRefresh(root, current)
    local sources = {}
    local livingFn = SC.Registry and (SC.Registry.livingFor or SC.Registry.living)
    if type(livingFn) == "function" then
        local token = SC.Runtime and type(SC.Runtime.frameSerial) == "function"
            and SC.Runtime.frameSerial() or nil
        local ok, living = pcall(livingFn, token)
        if ok and type(living) == "table" then
            for _, entry in pairs(living) do sources[#sources + 1] = entry end
        end
    end
    if SC.Performance and type(SC.Performance.count) == "function" then
        SC.Performance.count("ui.refresh.started")
        SC.Performance.count("ui.refresh.sources", #sources)
    end
    local maximumLag = math.max(50,
        SC.Config.get("uiRefreshMaximumLagMs"))
    local availablePulses = math.max(1, math.floor(maximumLag / 50))
    UI._scheduledRefreshJob = {
        root = root, sources = sources, index = 1, entries = {},
        player = playerForUI(), startedAt = current, workMs = 0,
        minimumPerPulse = math.max(2, math.ceil(#sources / availablePulses)),
    }
    return UI._scheduledRefreshJob
end

function UI.scheduledRefresh()
    if not UI.isOpen() then
        UI._scheduledRefreshJob = nil
        if SC.Performance and type(SC.Performance.count) == "function" then
            SC.Performance.count("ui.refresh.closed")
        end
        return false
    end
    if UI.instance:isUserInteracting() then
        UI.instance.refreshPending = true
        if SC.Performance and type(SC.Performance.count) == "function" then
            SC.Performance.count("ui.refresh.interacting")
        end
        return false
    end
    local current = uiRefreshClock()
    local job = UI._scheduledRefreshJob
    if job == nil then
        -- A completed roster pass stays fresh for the configured cadence.
        -- The 50 ms scheduler beat is for slicing an in-progress pass, not
        -- permission to rebuild the same roster ten times per second.
        local cadence = math.max(50,
            SC.Config.get("uiRefreshCadenceMs"))
        local last = tonumber(UI.instance.lastScheduledRefreshAt)
        if last ~= nil and current - last < cadence then
            if SC.Performance and type(SC.Performance.count) == "function" then
                SC.Performance.count("ui.refresh.cadence")
            end
            return false
        end
        if Bridge and type(Bridge.maintainInventory) == "function" then
            Bridge.maintainInventory()
        end
        job = beginScheduledUIRefresh(UI.instance, current)
    elseif job.root ~= UI.instance then
        if SC.Performance and type(SC.Performance.count) == "function" then
            SC.Performance.count("ui.refresh.root-replaced")
        end
        job = beginScheduledUIRefresh(UI.instance, current)
    end
    local budget = math.max(0.1,
        SC.Config.get("uiRefreshSliceBudgetMs"))
    local pulseStarted = uiRefreshDurationClock()
    local deadline = pulseStarted + budget
    local processed = 0
    repeat
        local entry = job.sources[job.index]
        if entry == nil then break end
        job.index = job.index + 1
        processed = processed + 1
        local row = UI.describeEntry(entry, job.player)
        if row.factionMember ~= true and row.factionId == nil then
            job.entries[#job.entries + 1] = row
        end
    until processed >= job.minimumPerPulse and uiRefreshDurationClock() >= deadline
    job.workMs = job.workMs + math.max(0, uiRefreshDurationClock() - pulseStarted)
    if job.index <= #job.sources then
        if SC.Performance and type(SC.Performance.count) == "function" then
            SC.Performance.count("ui.refresh.yielded")
        end
        return false, "yielded"
    end

    UI._scheduledRefreshJob = nil
    UI.instance.refreshPending = false
    UI.instance.lastScheduledRefreshAt = uiRefreshClock()
    if SC.Performance and type(SC.Performance.count) == "function" then
        SC.Performance.count("ui.refresh.completed")
    end
    local deferDetailRefresh = UI.instance.selectedTab == "debug"
        or UI.instance.selectedTab == "factions"
    UI.instance.preparedRefreshEntries = job.entries
    UI.instance:refreshRoster(nil, nil, true, deferDetailRefresh)
    if SC.UIHomeTrip then SC.UIHomeTrip.update(UI.instance.detail) end
    if SC.Performance and type(SC.Performance.isTracing) == "function"
        and SC.Performance.isTracing() == true then
        SC.Performance.record("ui.roster-refresh", nil,
            job.workMs, #job.entries, false)
    end
    return true
end

function UI.close()
    if SC.UIAttention then SC.UIAttention.reset() end
    if UI._questDialog then UI._questDialog:close() end
    if SC.CompanionGifts and type(SC.CompanionGifts.reset) == "function" then
        SC.CompanionGifts.reset()
    else
        UI.closeGiftOffer()
    end
    if SC.BaseVisuals and type(SC.BaseVisuals.setEnabled) == "function" then
        SC.BaseVisuals.setEnabled(false)
    end
    if not UI.instance then
        return
    end
    UI.restoreInventory()
    if SC.UIHomeTrip and UI.instance.detail then SC.UIHomeTrip.clearFooter(UI.instance.detail) end
    if not UI.instance.profileLayout then UI.instance:saveSettings() end
    UI.instance:setVisible(false)
    UI.instance:removeFromUIManager()
    UI.instance = nil
    if UI.launcher then
        UI.launcher:removeFromUIManager()
        UI.launcher = nil
    end
end

function UI.toggle()
    if not UI.instance then
        local root = UI.open()
        playUISound(UI.MENU_OPEN_SOUND)
        return root
    end
    UI.instance:setCollapsed(not UI.instance.collapsed)
    return UI.instance
end

-- Shows or hides the base layout overlay and confirms it over the player.
function UI.toggleBaseLayout(player)
    if not SC.BaseVisuals or type(SC.BaseVisuals.toggle) ~= "function" then return false end
    local called, accepted, shown = pcall(SC.BaseVisuals.toggle)
    if not called or accepted ~= true then return false end
    local subject = player or playerForUI()
    if subject then
        safeMethod(subject, "setHaloNote", UI.text(shown and "UI_SC_Base_Visual_Shown"
            or "UI_SC_Base_Visual_Hidden"))
    end
    UI.refresh()
    return true, shown
end

function UI.onKeyPressed(key)
    if not playerForUI() then return end
    local configured = UI.DEFAULT_HOTKEY
    local core = getCore and getCore() or nil
    local bound = core and safeMethod(core, "getKey", UI.HOTKEY_ACTION) or nil
    if tonumber(bound) and tonumber(bound) > 0 then configured = tonumber(bound) end
    if tonumber(key) == configured then UI.toggle() return end
    if tonumber(key) == UI.watchHotkey() then UI.toggleWatch() return end
    local layout = UI.DEFAULT_LAYOUT_HOTKEY
    local layoutBound = core and safeMethod(core, "getKey", UI.LAYOUT_HOTKEY_ACTION) or nil
    if tonumber(layoutBound) and tonumber(layoutBound) > 0 then layout = tonumber(layoutBound) end
    if tonumber(key) == layout then UI.toggleBaseLayout() end
end

function UI.refreshTalk(companionId)
    local root = UI.instance
    if not root or not root:isVisible() or root.selectedTab ~= "talk"
        or root.selectedId ~= companionId or not root.detail then return false end
    if root:isUserInteracting() then
        root.refreshPending = true
        return false
    end
    root.detail:rebuild(false)
    return true
end

function UI.refresh()
    UI._scheduledRefreshJob = nil
    if UI.instance and UI.instance:isVisible() then
        if UI.instance:isUserInteracting() then
            UI.instance.refreshPending = true
            return false
        end
        UI.instance.refreshPending = false
        UI.instance:refreshRoster(nil, nil, true)
    end
    return true
end

function UI.reset()
    if SC.UIExpeditions and SC.UIExpeditions.cancelLaunch then SC.UIExpeditions.cancelLaunch() end
    UI._launcherTextures, UI._recentProblems = nil, nil
    UI.clearDebugHouseLocator()
    if SC.MedicalUI then SC.MedicalUI.close("world_reset") end
    UI.close()
    if SC.Interaction then SC.Interaction.reset() end
    UI._gameStarted = false
    UI._scheduledRefreshJob = nil
end

function UI.onCreatePlayer(playerIndex, player)
    -- Build the menu only after the in-game UI manager has reached OnGameStart.
    -- Some load paths fire OnCreatePlayer while top-level UI elements are still
    -- being reset, which used to leave a saved collapsed launcher invisible.
    if UI._gameStarted then
        UI.restoreStartupVisibility()
    end
end

function UI.restoreStartupVisibility()
    if not playerForUI() then return false end
    local root = UI.ensureControl()
    if root.collapsed then
        -- Force a real false-to-true transition after the game's startup UI
        -- reset. This makes the already-created launcher drawable immediately.
        UI.hideCollapsedLauncher()
        UI.showCollapsedLauncher(root)
    else
        UI.hideCollapsedLauncher()
        root:setVisible(true)
        root:bringToTop()
    end
    return true
end

function UI.onGameStart()
    UI._gameStarted = true
    UI.restoreStartupVisibility()
end

function UI.installHooks()
    if UI._hooksInstalled then
        return
    end
    if Events and Events.OnCreatePlayer then
        Events.OnCreatePlayer.Add(UI.onCreatePlayer)
    end
    if Events and Events.OnGameStart then
        Events.OnGameStart.Add(UI.onGameStart)
    end
    if Events and Events.OnKeyPressed then
        Events.OnKeyPressed.Add(UI.onKeyPressed)
    end
    if Events and Events.OnMainMenuEnter then
        Events.OnMainMenuEnter.Add(UI.reset)
    end
    UI._hooksInstalled = true
end

UI.installHooks()
require "SCUIContext"

SC.provideRole("companionControls", "UI")
return UI
