-- SPDX-License-Identifier: MIT
local observe = assert(SC_TEST_DECISION_DELEGATE_CASE)
local SC = LivingFellows
local downtimeOwner = assert(SC.Downtime.holdOwned)

local function hold(name, prepare)
    observe("hold", name, prepare)
end

local function supervised(c, owner, fields)
    local token = { owner = owner, action = "owned_job", phase = "active" }
    for key, value in pairs(fields or {}) do token[key] = value end
    c:set("ActionSupervisor.current", token)
end

local function native(c, owner, name, phase)
    c:set("NativeActions.activityStatus", phase or "active", owner, name)
end

local function wirePoll(c, callback, outcome)
    if outcome == "error" then
        c:fail(callback)
    elseif outcome == "reason" then
        c:set(callback, true, "fixture_poll_reason")
    else
        c:set(callback, true)
    end
end

hold("quiet_yields")
hold("native_adapter_missing", function(c) SC.NativeActions = nil end)

for _, outcome in ipairs({ "success", "error" }) do
    hold("resume_follow_" .. outcome, function(c)
        if outcome == "error" then c:fail("Downtime.resumeFollow")
        else c:set("Downtime.resumeFollow", true, "fixture_resumed") end
        native(c, "visual", "read")
    end)
end

local function episode(c, released, why)
    c.commands.order, c.needs.hungry = "base_duty", true
    c:set("Autonomy.episodeStatus", { paused = false })
    c:set("Autonomy.pauseForNeeds", released, why)
end

hold("episode_released", function(c) episode(c, true) end)
hold("episode_waits_for_needs_release", function(c) episode(c, false) end)
hold("episode_reports_release_reason", function(c) episode(c, false, "fixture_episode_busy") end)
hold("episode_urgent_respects_combat", function(c)
    episode(c, false)
    c.snapshot.immediateCount = 1
end)

hold("emergency_vehicle_exit_wins_over_supervised", function(c)
    supervised(c, "player_control")
    c:set("Vehicle.finishEmergencyExit", true)
end)
hold("emergency_vehicle_exit_yields_to_supervised", function(c)
    supervised(c, "player_control")
    c:set("Vehicle.finishEmergencyExit", false)
end)

for _, entry in ipairs({
    { "chef_heat", "chef-heat", "ChefWork.pollOutdoorHeat" },
    { "combat_loadout", "combat-loadout", "Combat.updateWeaponEquip" },
    { "medical", "medical", "Medical.update", function(c)
        c:set("Medical.peek", { patient = c.player })
    end },
    { "departure", "logistics", "Expedition.updateDeparturePreparation", function(c)
        c:set("Expedition.departurePreparationFor", { id = "packing" })
    end },
    { "radio", "radio_work", "BaseWork.update", function(c)
        c.commands.order = "base_duty"
    end },
}) do
    for _, outcome in ipairs({ "reason", "nil_reason", "error" }) do
        hold("supervised_" .. entry[1] .. "_" .. outcome, function(c)
            supervised(c, entry[2])
            if entry[4] then entry[4](c) end
            wirePoll(c, entry[3], outcome)
        end)
    end
end

hold("supervised_chef_heat_finished", function(c)
    supervised(c, "chef-heat")
    c:set("ChefWork.pollOutdoorHeat", false, "fixture_completed")
end)
hold("supervised_combat_loadout_finished", function(c)
    supervised(c, "combat-loadout")
    c:set("Combat.updateWeaponEquip", false, "fixture_completed")
end)
hold("supervised_medical_finished", function(c)
    supervised(c, "medical")
    local treatment = { patient = c.player }
    c:spy("Medical.peek", function() return treatment end)
    c:spy("Medical.update", function()
        treatment = nil
        return false, "fixture_completed"
    end)
end)
hold("supervised_medical_still_has_patient", function(c)
    supervised(c, "medical")
    c:set("Medical.peek", { patient = c.player })
    c:set("Medical.update", false)
end)

for _, outcome in ipairs({ "reason", "nil_reason", "error" }) do
    hold("supervised_downtime_" .. outcome, function(c)
        supervised(c, "downtime")
        c:spy("Downtime.holdOwned", downtimeOwner)
        wirePoll(c, "Downtime.update", outcome)
    end)
end
hold("supervised_rollback_keeps_receipt", function(c)
    supervised(c, "inventory", { rollbackObligation = "held_cargo" })
end)
hold("supervised_committing_holds", function(c)
    supervised(c, "inventory", { phase = "committing" })
end)
hold("supervised_verifying_holds", function(c)
    supervised(c, "inventory", { phase = "verifying" })
end)

local function urgentSupervised(c)
    c.snapshot.immediateCount = 1
    supervised(c, "inventory")
    c:set("ActionSupervisor.cancel", false)
end

hold("supervised_cancel_succeeds", function(c)
    urgentSupervised(c)
    c:set("ActionSupervisor.cancel", true)
end)
hold("supervised_cancel_queues_urgent", function(c)
    urgentSupervised(c)
    c:set("ActionSupervisor.queueUrgent", true)
end)
hold("supervised_cancel_reports_queue", function(c)
    urgentSupervised(c)
    c:set("ActionSupervisor.queueUrgent", false, "fixture_queue_denied")
end)
hold("supervised_cancel_fallback_reason", function(c)
    urgentSupervised(c)
    c:set("ActionSupervisor.queueUrgent", false)
end)
hold("supervised_cancel_no_urgent_adapter", function(c)
    urgentSupervised(c)
    c:omit("ActionSupervisor.queueUrgent")
end)
hold("supervised_cancel_reports_cancel_failure", function(c)
    urgentSupervised(c)
    c:set("ActionSupervisor.cancel", false, "fixture_cancel_pending")
    c:set("ActionSupervisor.queueUrgent", false)
end)
hold("supervised_downtime_serial_changed", function(c)
    supervised(c, "downtime", { metadata = { commandSerial = 0 } })
    c:set("ActionSupervisor.cancel", false)
end)
hold("supervised_radio_releases_for_routine_needs", function(c)
    supervised(c, "radio_work")
    c.commands.order, c.needs.hungry = "base_duty", true
    c:set("ActionSupervisor.cancel", false, "fixture_radio_release")
    c:set("ActionSupervisor.queueUrgent", true)
end)
hold("supervised_faction_requires_control", function(c)
    c.commands.recruited = false
    c:set("FactionBehavior.intentFor", { mode = "hostile" })
    supervised(c, "inventory")
end)
hold("supervised_raid_releases_routine_needs", function(c)
    c.commands.recruited, c.needs.hungry = false, true
    c:set("Factions.affiliation", { group = "raid-group", member = "raid-member" })
    c:set("BanditRaidParty.intentFor", { mode = "raid" })
    supervised(c, "needs")
end)

local function campAlarm(c, score, mode)
    c.commands.order, c.needs.hungry = "base_duty", true
    c:set("BaseAlert.preempts", true)
    c:set("BaseAlert.directiveFor", { score = score, mode = mode })
end

hold("camp_alarm_yields_to_higher_scored_meal", function(c)
    campAlarm(c, 1, "contact")
    native(c, "needs", "eat")
end)
hold("camp_alarm_preempts_lower_scored_meal", function(c)
    campAlarm(c, 500, "contact")
    native(c, "needs", "eat")
    c:set("NativeActions.interruptOwnedActivity", true)
end)
hold("camp_alarm_yields_to_emergency_meal", function(c)
    campAlarm(c, 500, "contact")
    c.needs.emergency = true
    native(c, "needs", "eat")
end)
hold("camp_alarm_fallback_beats_emergency_meal", function(c)
    campAlarm(c, 1, "fall_back")
    c.needs.emergency = true
    native(c, "needs", "eat")
    c:set("NativeActions.interruptOwnedActivity", true)
end)

local function floorPickup(c, phase)
    c.commands.order = "base_duty"
    native(c, "visual", "loot_container", phase)
    c:set("FloorSort.pendingPickup", "floor-job", "pickup-token")
    c:set("NativeActions.visualToken", "pickup-token")
    c:set("BaseLife.jobFor", { id = "floor-job", type = "sort_floor" })
end

for _, outcome in ipairs({ "reason", "nil_reason", "error" }) do
    hold("native_floor_poll_" .. outcome, function(c)
        floorPickup(c, outcome == "reason" and "result_pending" or "active")
        wirePoll(c, "BaseWork.update", outcome)
    end)
end

hold("native_floor_urgent_released", function(c)
    floorPickup(c)
    c.snapshot.immediateCount = 1
    c:set("FloorSort.pause", true)
end)
hold("native_floor_urgent_release_pending", function(c)
    floorPickup(c)
    c.snapshot.immediateCount = 1
    c:set("FloorSort.pause", false)
end)
hold("native_floor_stale_job_release_pending", function(c)
    floorPickup(c)
    c:set("BaseLife.jobFor", { id = "different-job", type = "sort_floor" })
    c:set("FloorSort.pause", false, "fixture_floor_cleanup")
end)
hold("native_floor_different_visual_token", function(c)
    floorPickup(c)
    c:set("NativeActions.visualToken", "new-token")
end)

for _, entry in ipairs({
    { "forage", "foraging", "Expedition.updateForage", function(c)
        c:set("Expedition.forageRequestFor", { id = "forage" })
    end },
    { "wood", "chop_tree", "Expedition.updateWood", function(c)
        c:set("Expedition.woodRequestFor", { id = "wood" })
    end },
    { "base_work", "build", "BaseWork.update", function(c)
        c.commands.order = "base_duty"
    end },
    { "field_work", "clear_vegetation", "FieldWork.update", function(c)
        c.commands.order = "follow"
        c:set("FieldWork.wants", true)
    end },
}) do
    for _, outcome in ipairs({ "reason", "nil_reason", "error" }) do
        hold("native_" .. entry[1] .. "_poll_" .. outcome, function(c)
            native(c, "work", entry[2], outcome == "reason" and "result_pending" or "active")
            entry[4](c)
            wirePoll(c, entry[3], outcome)
        end)
    end
end

for _, phase in ipairs({ "active", "result_pending" }) do
    hold("native_forage_precedes_wood_" .. phase, function(c)
        native(c, "work", "foraging", phase)
        c:set("Expedition.forageRequestFor", { id = "forage" })
        c:set("Expedition.woodRequestFor", { id = "wood" })
        c:set("Expedition.updateForage", true, "fixture_forage")
        c:set("Expedition.updateWood", true, "fixture_wood")
    end)
end

for _, outcome in ipairs({ "success", "error" }) do
    hold("native_ranged_service_" .. outcome, function(c)
        c.snapshot.pressure = 2
        native(c, "native", outcome == "success" and "reload" or "unjam")
        if outcome == "error" then c:fail("Combat.updateRangedService")
        else c:set("Combat.updateRangedService", true) end
    end)
end

hold("native_medical_recomputes_bleeding_urgency", function(c)
    c.assessment.bleedingCount = 1
    native(c, "medical", "bandage")
    c:set("NativeActions.interruptOwnedActivity", true)
end)
hold("native_medical_child_uses_supervised_owner", function(c)
    c.assessment.bleedingCount = 1
    supervised(c, "medical")
    native(c, "visual", "bandage")
    c:set("NativeActions.interruptOwnedActivity", true)
end)
hold("native_needs_recomputes_own_emergency", function(c)
    c.needs.emergency = true
    native(c, "needs", "eat")
    c:set("NativeActions.interruptOwnedActivity", true)
end)

local function urgentNative(c)
    c.snapshot.immediateCount = 1
    native(c, "visual", "read")
end

hold("native_interrupt_releases_route", function(c)
    urgentNative(c)
    c:set("NativeActions.interruptOwnedActivity", true)
    c:set("Navigation.cancel", true)
end)
hold("native_interrupt_queues_urgent", function(c)
    urgentNative(c)
    c:set("NativeActions.interruptOwnedActivity", false)
    c:set("ActionSupervisor.queueUrgent", true)
end)
hold("native_interrupt_reports_queue_denial", function(c)
    urgentNative(c)
    c:set("NativeActions.interruptOwnedActivity", false)
    c:set("ActionSupervisor.queueUrgent", false, "fixture_queue_denied")
end)
hold("native_interrupt_no_adapter", function(c)
    urgentNative(c)
    c:set("ActionSupervisor.queueUrgent", false)
end)
hold("native_interrupt_queue_fallback", function(c)
    urgentNative(c)
    c:set("NativeActions.interruptOwnedActivity", false)
    c:set("ActionSupervisor.queueUrgent", false)
end)
hold("native_interrupt_reason_without_queue", function(c)
    urgentNative(c)
    c:set("NativeActions.interruptOwnedActivity", false, "fixture_interrupt_wait")
    c:set("ActionSupervisor.queueUrgent", false)
end)

local function pacing(c, fields)
    local record = { commandSerial = c.commands.commandSerial, stopped = true }
    for key, value in pairs(fields or {}) do record[key] = value end
    c:set("NativeActions.pacingStatus", true, record)
    c:set("NativeActions.cancelPacing", true)
end

hold("pacing_thinking", function(c)
    pacing(c)
end)
hold("pacing_custom_hold_reason", function(c)
    pacing(c, { holdReason = "fixture_pacing_reason" })
end)
hold("pacing_native_stop_copy_posture", function(c)
    c.commands.moveMode = "copy"
    pacing(c, { stopped = false })
    c:set("NativeActions.stopDirect", true)
    c:set("Positioning.syncCopiedPosture", true)
end)
hold("pacing_stop_fallback", function(c)
    pacing(c, { stopped = false })
    c:set("NativeActions.stopDirect", false)
end)
hold("pacing_observation_before_due", function(c)
    pacing(c, { shouldLook = true, lookDueAt = c.current + 1 })
end)
for direction = 0, 3 do
    hold("pacing_observation_direction_" .. direction, function(c)
        pacing(c, { shouldLook = true, lookDueAt = c.current, lookDirection = direction })
    end)
end
hold("pacing_observation_refused", function(c)
    pacing(c, { shouldLook = true, lookDueAt = c.current })
    c:set("GameplayUtil.move", false)
end)
hold("pacing_cancels_in_danger", function(c)
    c.snapshot.immediateCount = 1
    pacing(c)
end)
hold("pacing_cancels_on_new_order", function(c)
    pacing(c, { commandSerial = 0 })
end)
hold("pacing_cancels_in_vehicle", function(c)
    pacing(c)
    c.actor.vehicle = { id = "car" }
end)
hold("pacing_cancels_to_follow_opening_gap", function(c)
    pacing(c)
    c.player.x = 12
end)
hold("pacing_cancels_to_follow_moving_leader", function(c)
    pacing(c)
    c.player.x, c.player.moving = 5, true
end)
hold("pacing_deliberately_holds_while_leader_moves", function(c)
    pacing(c, { interruptForFollow = false })
    c.player.x, c.player.moving = 12, true
end)
