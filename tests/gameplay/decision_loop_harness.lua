-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local Call = SC.Call
local fixture = assert(SC_TEST_DECISION_LOOP_FIXTURE)
local contracts = assert(SC_TEST_DECISION_LOOP_CONTRACTS)
contracts.install()
local rows, gaps, cases = {}, {}, {}
local holdKeys = {}
local keyedHolds = {
    ["update/followup_death_hold"] = true,
    ["update/followup_drive_stop_hold"] = true,
    ["update/followup_vehicle_exit_hold"] = true,
    ["update/owned_activity_player_control"] = true,
    ["update/owned_activity_sets_quiet_hold"] = true,
    ["update/owned_activity_supervised_cancel_pending"] = true,
    ["update/owned_activity_supervised_rollback"] = true,
    ["update/owned_activity_with_danger_cancel_pending"] = true,
    ["update/owned_episode_release_pending"] = true,
    ["update/pacing_holds"] = true,
}
local updateCount, curatedCount, legacyCount = 0, 0, 0
local encode, emit

function encode(value)
    if value == nil then return "-" end
    if type(value) == "string" then return string.format("%q", value) end
    if type(value) == "boolean" or type(value) == "number" then return tostring(value) end
    assert(type(value) == "table", "unsupported observation " .. type(value))
    local parts = {}
    for key, entry in pairs(value) do parts[#parts + 1] = encode(key) .. "=" .. encode(entry) end
    table.sort(parts)
    return "{" .. table.concat(parts, ",") .. "}"
end

function emit(name, ...)
    assert(not cases[name], "duplicate decision scenario " .. name)
    cases[name] = true
    local line = { name }
    for i = 1, select("#", ...) do line[#line + 1] = encode(select(i, ...)) end
    rows[#rows + 1] = table.concat(line, " | ")
end

local function boolGap(name, code, matches)
    if matches then
        gaps[#gaps + 1] = name .. " | " .. code
        return code
    end
end

local function summarize(c, name, options)
    contracts.beginUpdate(name)
    local tuple = c:beat(name)
    contracts.endUpdate()
    contracts.assertPoolsIdle(c.state)
    local state = c.state
    if keyedHolds[name] then holdKeys[name] = state.currentKey end
    local nameK1 = boolGap(name, "K1", options and options.observer and not c.candidates)
    local nameK2 = boolGap(name, "K2", c.previousKind ~= state.current
        and c.previousKey ~= nil and state.currentKey == c.previousKey)
    emit(name, tuple[1], Call.unpack(tuple, 2, tuple.n))
    -- Append the continuation in its own fixed order so the return tuple can
    -- preserve zero, two, three or more values including trailing nils.
    local details = {
        encode(table.concat(c.calls, ",")), encode(state.current), encode(state.currentKey),
        encode(state.intent), encode(state.lastHandledAt), encode(state.quietHold),
        encode(state.fishingPreparationHandoff), encode(state.baseWorkEmergencyPending),
        encode(c.offers), encode(c.candidates), encode(nameK1 or nameK2),
    }
    rows[#rows] = rows[#rows] .. " | " .. table.concat(details, " | ")
    updateCount = updateCount + 1
    return c
end

local function update(name, prepare, options)
    local c = fixture()
    if prepare then prepare(c) end
    return summarize(c, "update/" .. name, options)
end

update("quiet_default")
update("invalid_actor", function(c) c.actor.invalid = true end)
update("without_order_handback", function(c) c:omit("Commands.updatePendingOrder") end)
update("without_need_rates", function(c) c:omit("Needs.updateRates") end)
update("perception_not_due", function(c) c.notDue = { perception = true } end)
update("without_reflex_refresh", function(c) c:omit("Senses.refreshImmediate") end)
update("snapshot_refresh", function(c)
    local fresh = { valid = true, threatCount = 0, immediateCount = 0, player = { danger = 0 } }
    c:set("Senses.refreshImmediate", fresh)
end)
update("ladder_holds", function(c) c:set("LadderNavigation.pulse", true, "ladder_route_held") end)
update("ladder_yields", function(c) c:set("LadderNavigation.pulse", false) end)
update("native_climb_with_contacts", function(c) c.actor.climb = true; c:contact(true) end)
update("quiet_hold", function(c)
    c.state.quietHold = { untilAt = c.current + 100, serial = 1 }
end)
update("quiet_hold_command_changed", function(c)
    c.commands.commandSerial = 2
    c.state.quietHold = { untilAt = c.current + 100, serial = 1 }
end)
update("quiet_hold_ends_on_danger", function(c)
    c.state.quietHold = { untilAt = c.current + 100, serial = 1 }
    c:contact(true)
end)
update("without_relationship", function(c) c:omit("Commands.observeRelationship") end)
update("handover_rescue_commands", function(c)
    c:set("HandoverRescue.commands", { recruited = true, order = "stay", followDistance = 3,
        commandSerial = 1, personalityProfile = {} })
end)
update("human_threat_forecast", function(c) c:human() end)
update("scavenge_formation_rejoin", function(c)
    c:set("Encounter.formationRejoinRequired", true, "formation_rejoin")
end)
update("without_combat_observe", function(c) c:omit("Combat.observe") end)
update("without_habits", function(c) c:omit("Habits.observe"); LivingFellows.Habits = nil end)
update("without_lighting", function(c) c:omit("Lighting.observe") end)
update("without_autonomy_observe", function(c) c:omit("Autonomy.observe") end)
update("without_camp_alarm_observe", function(c) c:omit("BaseAlert.observe") end)
update("stairs_recovery", function(c)
    c.runtime.stairCombat = { recovery = { expires = c.current + 100 } }
end)
update("without_stair_forecast", function(c) c:omit("Combat.forecastStairs") end)
update("medical_no_personal_assessor", function(c) c:omit("Medical.assessPersonal") end)
update("needs_travel_pause", function(c) c:set("Needs.routineAllowed", false) end)
update("dead_with_hotwire", function(c)
    c.assessment.alive = false
    c:set("VehicleHotwire.active", true)
end)
update("dead_with_driving", function(c)
    c.assessment.health = 0
    c:set("Driving.isDriving", true)
end)
update("dead_stop_refused", function(c)
    c.assessment.health = 0
    c:set("GameplayUtil.stop", false)
end)
update("without_banter", function(c) c:omit("Banter.combatPulse") end)
update("without_ambient_dialogue", function(c) c:omit("Dialogue.ambientPulse") end)
update("player_health_panel", function(c) c:set("MedicalUI.current", { actor = c.actor }) end)
update("player_health_panel_immediate_danger", function(c)
    c:set("MedicalUI.current", { actor = c.actor }); c:contact(true)
end)
-- A leg injury blocks work even when a nearby threat closes the health panel.
-- Once healed, the next eligible action can resume in the same update.
local function patient(c, marked, mobility)
    c:spy("Rescue.blocksMovement", function(actor)
        assert(actor == c.actor, "checked another patient")
        return marked
    end)
    c:spy("Rescue.mobility", function(actor)
        assert(marked and actor == c.actor, "unexpected mobility check")
        return mobility
    end)
    c:set("PickupService.step", true, "pickup_arriving")
end
update("resting_patient_down", function(c) patient(c, true, "down") end)
update("resting_patient_assisted_danger", function(c)
    patient(c, true, "assisted")
    c:set("MedicalUI.current", { actor = c.actor })
    c:contact(true)
end)
update("resting_patient_healed", function(c) patient(c, true, "independent") end)
update("resting_patient_unmarked", function(c) patient(c, false) end)
update("convoy_survival_stop_succeeds", function(c)
    c:contact(true)
    c.assessment.bleedingCount = 1
    c:set("Driving.isDriving", true)
end)
local function rejectedDrive(c)
    c:contact(true)
    c.assessment.bleedingCount = 1
    c:set("Driving.isDriving", true)
    c:set("Driving.stop", false, "fixture_brake_pending")
end
update("convoy_survival_stop_refused", rejectedDrive)
update("convoy_survival_stop_refused_without_reason", function(c)
    rejectedDrive(c); c:set("Driving.stop", false)
end)
update("convoy_medical_suspension_continues", function(c)
    c:set("Convoy.isSurvivalSuspended", true)
    c:set("ActionSupervisor.current", { owner = "medical" })
end)
update("driving_beats_hotwire", function(c)
    c:set("Driving.isDriving", true)
    c:set("VehicleHotwire.active", true)
end)
update("pickup_beats_hotwire", function(c)
    c:set("PickupService.step", true, "pickup_arriving")
    c:set("VehicleHotwire.active", true)
end)
update("hotwire_holds", function(c) c:set("VehicleHotwire.active", true) end)
update("field_trunk_unlock", function(c) c:set("FieldWork.unlocking", true) end)
update("field_trunk_unlock_yields_to_danger", function(c)
    c:set("FieldWork.unlocking", true); c:contact(true)
end)
update("expedition_car_board", function(c)
    c:set("ExpeditionCar.boardingOrderFor", {})
end)
update("expedition_car_return_approach", function(c)
    c:set("ExpeditionCar.boardingOrderFor", { returnApproach = true })
end)
update("expedition_car_boarding_releases_old_pose", function(c)
    c:set("ExpeditionCar.boardingOrderFor", {})
    c:set("Logistics.busy", true)
    c:set("NativeActions.visualStatus", "completed")
end)
update("expedition_departure_beats_car_order", function(c)
    c:set("ExpeditionCar.boardingOrderFor", {})
    c:set("Expedition.departurePreparationFor", { id = "loadout" })
    c:set("Expedition.updateDeparturePreparation", true, "packing")
    c:set("BaseWork.cancel", false, "pending_work")
end)
update("expedition_departure_transfer_pending", function(c)
    c.commands.expeditionMember = true
    c:set("Logistics.busy", true)
    c:set("Logistics.yieldToWork", false, "finishing_transfer")
end)
update("expedition_departure_transfer_released", function(c)
    c.commands.expeditionMember = true
    c:set("Logistics.busy", true)
end)
update("convoy_follow_car", function(c) c:set("Convoy.step", true, "following_car") end)
update("combat_native_swing", function(c) c:set("Combat.holdNativeAttack", true, "finish_swing") end)
update("combat_swing_with_critical_medicine", function(c)
    c:set("Combat.holdNativeAttack", true, "finish_swing")
    c.assessment.health, c.assessment.critical, c.assessment.needsBandage = 12, true, true
end)
update("fishing_preparation_handoff", function(c)
    c:set("Expedition.fishingPreparationFor", { id = "fishing" })
    c:set("Expedition.updateFishingPreparation", true, "packing")
end)
update("fishing_preparation_handoff_declined", function(c)
    c:set("Expedition.fishingPreparationFor", { id = "fishing" })
    c:set("BaseWork.cancel", false, "pending_work")
end)
update("wood_preparation_handoff_with_downtime", function(c)
    c:set("Expedition.woodPreparationFor", { wood = { id = "wood" } })
    c:set("Expedition.updateWood", true, "packing")
    c:set("Downtime.peek", { active = true })
end)
update("departure_committing_transfer_not_cancelled", function(c)
    c:set("Expedition.departurePreparationFor", { id = "loadout" })
    c:set("Logistics.busy", true)
    c:set("ActionSupervisor.current", { owner = "logistics", phase = "committing" })
end)
update("generator_field_service", function(c) c:set("GeneratorServices.fieldPending", true) end)
update("generator_field_service_urgent", function(c)
    c:set("GeneratorServices.fieldPending", true); c:contact(true)
end)
update("camp_fire_while_working", function(c)
    c.fire = true
    c.state.current, c.state.currentKey = "base_work", "base_work"
end)
update("camp_fire_while_in_downtime", function(c)
    c.fire = true
    c.state.current, c.state.currentKey = "downtime", "downtime"
end)
update("camp_fire_work_cancel_refuses", function(c)
    c.fire = true
    c.state.current, c.state.currentKey = "base_work", "base_work"
    c:set("BaseWork.cancel", false, "work_held")
end)
update("owned_activity_sets_quiet_hold", function(c)
    c.commands.order = "stay"
    c:set("NativeActions.activityStatus", "active", "visual", "read")
end)
update("owned_activity_with_danger_cancel_pending", function(c)
    c:contact(true)
    c:set("NativeActions.activityStatus", "active", "visual", "read")
    c:set("NativeActions.interruptOwnedActivity", false, "native_pending")
end)
update("owned_activity_supervised_cancel_pending", function(c)
    c:contact(true)
    c:set("ActionSupervisor.current", { owner = "native", action = "read", phase = "active" })
    c:set("ActionSupervisor.cancel", false, "cancel_pending")
end)
update("owned_activity_supervised_rollback", function(c)
    c:set("ActionSupervisor.current", { owner = "inventory", action = "transfer",
        phase = "active", rollbackObligation = {} })
end)
update("owned_activity_player_control", function(c)
    c:set("ActionSupervisor.current", { owner = "player_control", action = "guide", phase = "active" })
end)
update("owned_episode_release_pending", function(c)
    c.commands.order = "base_duty"
    c.needs.hungry = true
    c:set("Autonomy.episodeStatus", { paused = false })
    c:set("Autonomy.pauseForNeeds", false, "episode_pending")
end)
update("pacing_holds", function(c)
    c:set("NativeActions.pacingStatus", true, { commandSerial = 1, interruptForFollow = false, stopped = true })
end)
local function exitVehicle(c)
    c.actor.vehicle = { getSqlId = function() return 12 end }
end
update("vehicle_exit_policy", exitVehicle)
update("vehicle_policy_moving", function(c)
    exitVehicle(c); c:set("Vehicle.isStationary", false, "vehicle is moving")
end)
update("vehicle_policy_owned_seat", function(c)
    exitVehicle(c); c:set("Convoy.ownsSeat", true)
end)
update("without_recognition_observer", function(c) c:omit("Quirks.observeRecognitionResolution") end)
update("threat_signal", function(c) c:contact(false, 7) end)
update("crowd_yield", function(c) c:set("Navigation.serviceCrowdYield", true, "fixture_crowd_yield") end)
update("no_candidate", function(c)
    c.commands.order, c.commands.expeditionMoving = "unrecognized", true
end)

-- Keep Follow inside its minimum time while a stronger routine offer
-- competes on the beat after each hold.
for _, row in ipairs({
    { "vehicle_exit", exitVehicle },
    { "drive_stop", rejectedDrive },
    { "death", function(c) c.assessment.alive = false end },
}) do
    local label, hold = row[1], row[2]
    local c = update("followup_" .. label .. "_hold", function(ctx)
        ctx.state.minimumUntil = ctx.current + 1000
        hold(ctx)
    end)
    c.current = c.current + 100
    c.actor.vehicle = nil
    c.assessment = { health = 100, alive = true, bleedingCount = 0 }
    c.snapshot.threats, c.snapshot.immediateAttackers = {}, {}
    c.snapshot.threatCount, c.snapshot.immediateCount = 0, 0
    c:set("Driving.isDriving", false)
    SC.Config._setForTests("decisionHysteresis", 50)
    c:set("Logistics.status", { shouldManage = true, overloaded = true })
    summarize(c, "update/followup_" .. label .. "_next_beat")
end

local function pressured(c)
    c:contact(true)
end

local function cleanup(c, previous)
    c.state.current, c.state.currentKey = previous, previous
    if previous == "work_action" then c.state.workAction = { kind = "cut" } end
    if previous == "travel_rescue" then
        c:set("Medical.peek", { patient = c.player })
        c:set("Medical.travelRescueEligible", false)
    end
end

for _, row in ipairs({
    { "ritual", "Autonomy.interrupt" },
    { "base_work", "BaseWork.cancel" },
    { "fishing_preparation", "Fishing.cancelPreparation" },
    { "work_action", "NativeActions.cancelWork" },
    { "needs", "Needs.cancel" },
    { "travel_rescue", "Medical.cancel" },
}) do
    local previous, callback = row[1], row[2]
    for _, outcome in ipairs({ "success", "refusal", "error" }) do
        update("cleanup_" .. previous .. "_combat_" .. outcome, function(c)
            pressured(c)
            cleanup(c, previous)
            if outcome == "refusal" then c:set(callback, false, "fixture_refused") end
            if outcome == "error" then c:fail(callback) end
        end)
    end
end

for _, previous in ipairs({ "ritual", "fishing_preparation", "work_action", "travel_rescue" }) do
    update("cleanup_" .. previous .. "_follow", function(c) cleanup(c, previous) end)
end

update("cleanup_after_work_slot_precedes_needs", function(c)
    pressured(c)
    cleanup(c, "downtime")
    c.state.workAction = { kind = "cut" }
    c:set("Downtime.peek", { active = true })
end)
update("cleanup_after_needs_slot_precedes_travel_rescue", function(c)
    pressured(c)
    cleanup(c, "water_refill")
    c:set("Medical.peek", { patient = c.player })
    c:set("Medical.travelRescueEligible", false)
end)
update("cleanup_early_slot_precedes_work", function(c)
    pressured(c)
    cleanup(c, "field_work")
    c.state.workAction = { kind = "cut" }
end)
update("cleanup_recheck_does_not_interrupt_work", function(c)
    c:contact(false)
    cleanup(c, "base_work")
    c:set("Combat.onlyUnreachableThreats", true)
end)
update("deferred_scavenge_sustains_route", function(c)
    c.commands.order, c.commands.scavenge = "stay", true
    c.notDue = { decision_scavenge = true }
    c:set("Encounter.peek", { task = { phase = "approach" } })
    c:set("Navigation.sustainScavenge", true, "search_sustained")
end)
update("deferred_follow_sustains_approach", function(c)
    c.notDue = { decision_follow = true }
    c:set("Navigation.sustainDecisionApproach", true, "approach_sustained")
end)
update("failed_delegate_same_tier_fallback", function(c)
    c:contact(true)
    c.assessment.bleedingCount = 1
    c:set("Medical.update", false, "fixture_medical_refused")
end)
update("failed_delegate_keeps_safety_hold", function(c)
    c:contact(true)
    c:set("Combat.update", false, "fixture_combat_refused")
end)
update("failed_delegate_safety_leash", function(c)
    c:contact(false, 9)
    c.commands.combatDoctrine = "weapons_free"
    c:set("GameplayUtil.canSee", false)
    c.player.x = 20
    c.state.safetyHoldSince, c.state.safetyHoldLastAt = c.current - 5000, c.current - 100
    c:set("Combat.update", false, "fixture_combat_refused")
end)

-- Key guards are verified separately from a call's normal row. A successful
-- guard and an unprotected observer both append the actual callback trace.
for _, observer in ipairs({
    { "order_handback", "Commands.updatePendingOrder" },
    { "need_rates", "Needs.updateRates" },
    { "senses", "Senses.snapshot" },
    { "senses_reflex", "Senses.refreshImmediate" },
    { "conversation_danger", "Positioning.cancelConversation", pressured },
    { "relationship", "Commands.observeRelationship" },
    { "field_interrupt", "FieldWork.interrupt", pressured },
    { "formation_cancel", "Encounter.cancelScavenge", function(c)
        c:set("Encounter.formationRejoinRequired", true, "formation_rejoin")
    end },
    { "loot", "Encounter.observeLoot" },
    { "combat_observe", "Combat.observe" },
    { "habits", "Habits.observe" },
    { "lighting", "Lighting.observe" },
    { "autonomy", "Autonomy.observe" },
    { "base_alarm", "BaseAlert.observe" },
    { "stairs_forecast", "Combat.forecastStairs" },
    { "needs_travel_pause", "Needs.pauseRoutine", function(c)
        c:set("Needs.routineAllowed", false)
    end },
    { "banter", "Banter.combatPulse" },
    { "ambient_dialogue", "Dialogue.ambientPulse" },
    { "recognition", "Quirks.observeRecognitionResolution" },
}) do
    local label, callback, prepare = observer[1], observer[2], observer[3]
    local c = update("observer_fault/" .. label, function(scenario)
        if prepare then prepare(scenario) end
        scenario:fail(callback)
    end, { observer = true })
    assert(c.faults["fixture fault at " .. callback], "unexercised observer: " .. callback)
end

assert(SC_TEST_DECISION_LOOP_EVALUATE)(function(name, prepare)
    local c = fixture()
    if prepare then prepare(c) end
    c:evaluate()
    emit("evaluate/" .. name, table.concat(c.calls, ","), c.offers, c.candidates)
    curatedCount = curatedCount + 1
end)

SC_TEST_DECISION_LOOP_RESTORE()
-- The original matrix stays an independent gate. Run its evaluate collector
-- again here so all 80 existing scenarios remain a subset of the loop corpus
-- (two standoff robber rows since 0.27.471).
SC_TEST_DECISION_EVALUATE(function(_, name, ...)
    emit("evaluate/legacy/" .. name, ...)
end, {})
legacyCount = #rows - updateCount - curatedCount
assert(legacyCount == 80, "decision loop no longer includes the 80 legacy evaluate rows")

local contractReport = contracts.verify()
table.sort(rows)
table.sort(gaps)
local gapText = table.concat(gaps, "\n")
if SC_TEST_MATRIX_RAW then
    SC_TEST_REPORT = "DECISION_LOOP_GAPS_BEGIN\n" .. gapText .. "\nDECISION_LOOP_GAPS_END"
else
    local expected = string.gsub(assert(SC_TEST_DECISION_LOOP_GAPS), "\n$", "")
    if gapText ~= expected then
        local known, seen = {}, {}
        for gap in string.gmatch(expected, "[^\r\n]+") do known[gap] = true end
        for _, gap in ipairs(gaps) do
            assert(known[gap], "new decision-loop gap " .. gap)
            seen[gap] = true
        end
        for gap in pairs(known) do assert(seen[gap], "closed decision-loop gap " .. gap) end
        error("decision-loop gap list is out of order")
    end
    -- A bare key can only collide with a kind. Every candidate key with
    -- a mode or target ID includes a colon.
    local kinds = assert(SC_TEST_CAPTURED_LOCALS.SCDecision.DECISION_KINDS)
    local seenKeys = {}
    for name in pairs(keyedHolds) do
        local key = holdKeys[name]
        assert(type(key) == "string" and key ~= "" and not string.find(key, ":", 1, true)
            and not kinds[key] and not seenKeys[key], "hold key collides with a decision: " .. name)
        seenKeys[key] = true
    end
    SC_TEST_REPORT = "DECISION_LOOP_PASS rows=" .. #rows .. " updates=" .. updateCount
        .. " evaluated=" .. curatedCount .. " legacy_evaluate=" .. legacyCount .. " known_gaps=" .. #gaps
        .. "\n" .. contractReport
end
SC_TEST_GOLDEN = table.concat(rows, "\n")
