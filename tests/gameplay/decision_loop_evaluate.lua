-- SPDX-License-Identifier: MIT
-- Pin the offer sequence as well as the sorted candidates when independent
-- features compete or a shared gate changes.
function SC_TEST_DECISION_LOOP_EVALUATE(observe)
    local function zombies(c, immediate)
        local snapshot = c.snapshot
        snapshot.threatCount, snapshot.immediateCount = 1, immediate or 0
        snapshot.closeThreatCount = immediate or 0
        snapshot.pressure = immediate or 0
    end

    local function human(c)
        c.snapshot.humanThreat = {
            id = "contact", visible = true, distance = 7,
            actor = { id = "contact", x = 7, y = 0, z = 0 },
        }
    end

    local function moving(c, moved)
        c.player.moving = moved
        c.player.isMoving = function() return moved end
    end

    local function bleeding(c, count)
        c.assessment.bleedingCount = count or 1
        c:set("Medical.hasActionableNeed", true)
    end

    local function quietWound(c)
        c.assessment.dirtyBandages = 1
        c:set("Medical.quietCareAvailable", true)
    end

    local function rescue(c, open, bleed)
        c:set("Medical.hasActionableNeed", false)
        c:set("Medical.canRescueNow", true)
        c:set("Medical.assessCached", {
            alive = true, health = 70, openWounds = open, bleedingCount = bleed, needsBandage = bleed > 0,
        })
    end

    local function loadout(c, load)
        c:set("Logistics.status", load)
    end

    local function together(c)
        c:set("Positioning.activeConversation", true)
        c:set("InfectionCrisis.intentFor", { mode = "quiet_watch", priority = 67 })
        c:set("Needs.refillDue", true)
        c:set("Needs.routineAllowed", true)
        c:set("BaseLife.isInside", true)
        c:set("Expedition.integrationFor", true)
        c:set("FieldWork.wants", true)
        c:set("Expedition.fishingRequestFor", { mode = "bank", targetId = "bank:1" })
        c.snapshot.sounds = {
            { kind = "companion_alert", time = c.current, distanceSq = 9, x = 3, y = 0, z = 0 },
        }
        loadout(c, { shouldManage = true, overloaded = true })
    end

    observe("quiet_follow_order")
    observe("shared_follow_offers_in_source_order", together)
    observe("distant_contacts_suspend_ordinary_offers", function(c) together(c); zombies(c) end)
    observe("human_contact_suspends_ordinary_offers", function(c) together(c); human(c) end)

    observe("medical_receiving_care", function(c) c:set("Medical.isReceivingCare", true) end)
    observe("medical_held_for_visit", function(c) c:set("MedicalVisits.isPatientHeld", true) end)
    observe("medical_held_for_companion", function(c) c:set("Medical.isCompanionCareHeld", true) end)
    observe("medical_self_bleeding", function(c) bleeding(c, 2) end)
    observe("medical_critical_bleeding", function(c) bleeding(c); c.assessment.critical = true end)
    observe("medical_self_downed", function(c)
        c:set("Medical.hasActionableNeed", true)
        c.assessment.downed, c.assessment.health = true, 12
    end)
    observe("medical_self_stops_when_not_safe", function(c)
        bleeding(c)
        c:set("Medical.canTreatNow", false)
        zombies(c, 1)
    end)
    observe("medical_seek_care_blocked", function(c)
        bleeding(c)
        c:set("Medical.selfCareBlocker", "no_clean_bandage")
    end)
    observe("medical_seek_care_existing_treatment", function(c)
        bleeding(c)
        c:set("Medical.selfCareBlocker", "patient_already_treated")
    end)
    observe("medical_player_open_wound", function(c) rescue(c, 1, 0) end)
    observe("medical_player_bleeding", function(c)
        rescue(c, 1, 2)
        c:set("Medical.hasActionableNeed", true)
        c:set("Medical.canTreatNow", false)
    end)
    observe("medical_no_rescue_under_attack", function(c) rescue(c, 1, 2); zombies(c, 1) end)
    observe("medical_player_is_self_treating", function(c)
        rescue(c, 1, 2)
        c:set("Medical.playerSelfCareActive", true)
    end)
    observe("medical_quiet_open_wound_or_dressing", quietWound)
    observe("medical_quiet_wound_while_leader_moves", function(c) quietWound(c); moving(c, true) end)
    observe("medical_quiet_wound_excludes_bleeding", function(c) quietWound(c); bleeding(c) end)

    observe("avoid_player_after_two_strikes", function(c) c.commands.care = { playerStrikes = 2 } end)
    observe("avoid_player_single_strike", function(c) c.commands.care = { playerStrikes = 1 } end)
    observe("conversation_request", function(c) c:set("Positioning.activeConversation", true) end)
    observe("conversation_request_under_threat", function(c)
        c:set("Positioning.activeConversation", true)
        zombies(c, 1)
    end)
    observe("infection_crisis_offer", function(c)
        c:set("InfectionCrisis.intentFor", { mode = "alone", priority = 92 })
    end)
    observe("infection_crisis_without_priority", function(c)
        c:set("InfectionCrisis.intentFor", { mode = "alone", priority = 0 })
    end)

    observe("needs_active", function(c) c.needs.active, c.needs.hungry = true, true end)
    observe("needs_does_not_start_on_threat", function(c) c.needs.hungry = true; zombies(c) end)
    observe("needs_routine_not_allowed", function(c)
        c.needs.hungry = true
        c:set("Needs.routineAllowed", false)
    end)
    observe("needs_overdue_bathroom", function(c)
        c.needs.peeDue, c.needs.peeOverdue, c.needs.emergency = true, true, true
        c:set("Needs.routineAllowed", false)
    end)
    observe("water_refill_in_camp", function(c)
        c.commands.order = "base_duty"
        c:set("Needs.refillDue", true)
        c:set("BaseLife.isInside", true)
    end)
    observe("water_refill_after_follower_settles", function(c)
        c:set("Needs.refillDue", true)
        c:set("BaseLife.isInside", false)
        moving(c, false)
    end)
    observe("water_refill_while_following_moving_leader", function(c)
        c:set("Needs.refillDue", true)
        moving(c, true)
    end)
    observe("water_refill_never_leaves_a_post", function(c)
        c.commands.order = "stay"
        c:set("Needs.refillDue", true)
    end)

    observe("combat_zombies_only", function(c) zombies(c, 2) end)
    observe("combat_human_only", human)
    observe("combat_zombies_and_human", function(c) zombies(c, 1); human(c) end)
    local function board(c)
        local car = { id = "car", x = c.actor.x + 3, y = c.actor.y, z = c.actor.z }
        c.player.vehicle = car
        c.player.getVehicle = function() return car end
        c.actor.getVehicle = function() return nil end
        c:set("Vehicle.isStationary", true)
        c:set("Vehicle.assignmentFor", { seat = 1 })
    end
    observe("combat_suspended_for_boarding", function(c) board(c); zombies(c) end)
    observe("combat_not_suspended_when_car_full", function(c)
        board(c); zombies(c); c:set("Vehicle.assignmentFor", nil)
    end)
    observe("combat_not_suspended_when_attacked", function(c) board(c); zombies(c, 1) end)

    observe("autonomy_when_follow_settled", function(c)
        moving(c, false)
        c:set("Autonomy.intentFor", { kind = "purposeful_idle", mode = "warmth", priority = 39 })
    end)
    observe("autonomy_yields_when_follow_moving", function(c)
        moving(c, true)
        c:set("Autonomy.intentFor", { kind = "purposeful_idle", mode = "warmth", priority = 39 })
    end)
    observe("logistics_scaling_when_overloaded", function(c)
        moving(c, true)
        loadout(c, { shouldManage = true, overloaded = true })
    end)
    observe("logistics_routine_yields_when_follow_moving", function(c)
        moving(c, true)
        loadout(c, { shouldManage = true })
    end)
    observe("logistics_preserves_camp_deposit", function(c)
        c.commands.order = "base_duty"
        c:set("Logistics.ownsCampDeposit", true)
        loadout(c, { shouldManage = true, overloaded = true })
    end)
    observe("logistics_yields_to_expedition", function(c)
        c.commands.expeditionMember = true
        loadout(c, { shouldManage = true, overloaded = true })
        c:set("Expedition.integrationFor", true)
    end)
    observe("faction_intent_precludes_recruitable_encounter", function(c)
        c.commands.recruited = false
        c:set("FactionBehavior.intentFor", { mode = "construction", priority = 77 })
        loadout(c, { shouldManage = true, overloaded = true })
    end)
    observe("unrecruited_without_faction_intent", function(c)
        c.commands.recruited = false
        c:set("FactionBehavior.intentFor", nil)
        loadout(c, { shouldManage = true, overloaded = true })
    end)

    for _, order in ipairs({ "follow", "stay", "work", "base_duty", "retreat", "guard" }) do
        observe("order_" .. order .. "_settled", function(c)
            c.commands.order = order
            c.snapshot.indoors = true
            moving(c, false)
        end)
        observe("order_" .. order .. "_moving", function(c)
            c.commands.order = order
            c.snapshot.indoors = true
            moving(c, true)
        end)
    end

    observe("base_alarm_before_camp_work_and_return", function(c)
        c.commands.order = "base_duty"
        c:set("BaseAlert.directiveFor", { mode = "assist", score = 68 })
        c:set("Production.settlementFor", { id = "settlement" })
        c:set("BaseLife.priorityWorkFor", { id = "job" })
        c:set("Expedition.forageRequestFor", { mode = "field", targetId = "forage" })
        c:set("ForceEntry.pendingReturn", true)
    end)
    observe("base_work_before_provider_and_force_return", function(c)
        c.commands.order = "base_duty"
        c:set("BaseLife.priorityWorkFor", { id = "job" })
        c:set("Expedition.trapLineRequestFor", { mode = "field", targetId = "traps" })
        c:set("ForceEntry.pendingReturn", true)
    end)
    observe("base_work_waits_for_owned_deposit", function(c)
        c.commands.order = "base_duty"
        c:set("Logistics.ownsCampDeposit", true)
        c:set("BaseLife.priorityWorkFor", { id = "job" })
        c:set("AnimalWork.doorJob", false)
    end)
    observe("base_work_animal_door_preempts_deposit", function(c)
        c.commands.order = "base_duty"
        c:set("Logistics.ownsCampDeposit", true)
        c:set("BaseLife.priorityWorkFor", { id = "door_job" })
        c:set("AnimalWork.doorJob", true)
    end)
    observe("force_return_not_offered_while_fighting", function(c)
        c.commands.order = "stay"
        c:set("ForceEntry.pendingReturn", true)
        zombies(c, 1)
    end)
    observe("stay_habit_before_generic_fallback", function(c)
        c.commands.order, c.commands.scavenge = "stay", true
        c:set("Habits.candidate", { kind = "read" })
    end)
    observe("stay_habit_yields_to_exact_loot", function(c)
        c.commands.order, c.commands.scavenge = "stay", true
        c:set("Habits.candidate", { kind = "read" })
        c:set("Encounter.peek", { task = { id = "loot" } })
    end)
    observe("fallback_downtime_without_direct_order", function(c) c.commands.order = "idle" end)
    observe("fallback_no_duplicate_after_indoor_downtime", function(c)
        c.snapshot.indoors = true
        moving(c, false)
    end)
end
