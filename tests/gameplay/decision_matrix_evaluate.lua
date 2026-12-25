-- SPDX-License-Identifier: MIT
-- Evaluate the production candidate selector in a fresh, isolated camp for
-- each scenario. Keep the game comparator and the real personality adapter.
local SC = LivingFellows
local Decision = SC.Decision
local sortCandidates = assert(SC.GameplayUtil.sortByScoreDescending)
local Personality = assert(SC.Personality)
local expeditionOffers = assert(SC.Expedition.decisionCandidates)

local modules = {
    "GameplayUtil", "Personality", "Objectives", "Background", "Autonomy",
    "Medical", "MedicalVisits", "Performance", "BanditsAdapter", "ALifeAdapter",
    "Positioning", "InfectionCrisis", "Needs", "BaseLife", "BaseWork",
    "Combat", "Vehicle", "Factions", "FactionBehavior", "BanditRaidParty",
    "Production", "AnimalWork", "BaseAlert", "Expedition", "ForceEntry",
    "FieldWork", "Logistics", "Downtime", "Encounter", "Habits", "GuardPost", "AddonStandoff",
}

local function result(value)
    return function() return value end
end

local function position(subject)
    return subject.x, subject.y, subject.z
end

local function distanceSq(a, b)
    return (a.x - b.x)^2 + (a.y - b.y)^2 + (a.z - b.z)^2
end

local function person(id, x)
    return {
        id = id, x = x, y = 0, z = 0,
        getVehicle = function(subject) return subject.vehicle end,
        isMoving = function(subject) return subject.moving == true end,
    }
end

local function inspect(candidates, kind)
    for index, candidate in ipairs(candidates) do
        if candidate.kind == kind then return candidate, index end
    end
end

local function expect(candidates, kind, score, key)
    local candidate, index = inspect(candidates, kind)
    assert(candidate, "missing decision candidate " .. kind)
    if score ~= nil then
        assert(candidate.score == score, kind .. " score changed from " .. score .. " to " .. candidate.score)
    end
    if key ~= nil then
        assert(candidate.key == key, kind .. " decision identity changed to " .. candidate.key)
    end
    return candidate, index
end

local function absent(candidates, kind)
    assert(not inspect(candidates, kind), "unexpected decision candidate " .. kind)
end

local function tied(candidates, first, second, score)
    local _, left = expect(candidates, first, score)
    local _, right = expect(candidates, second, score)
    assert(left < right, first .. " must precede " .. second .. " on equal score")
end

local function quiet()
    return {
        threats = {}, allies = {}, immediateAttackers = {}, escapeSquares = {},
        threatCount = 0, immediateCount = 0, closeThreatCount = 0, pressure = 0,
        player = { danger = 0 },
    }
end

local function combat(context, immediate, pressure)
    local snapshot = context.snapshot
    snapshot.threatCount, snapshot.immediateCount = 1, immediate or 0
    snapshot.pressure = pressure or 0
end

local function human(context, visible)
    context.snapshot.humanThreat = {
        id = "contact", actor = person("contact", 8), visible = visible,
    }
end

local expeditionGetters = {
    { method = "forceEntryRequestFor", kind = "expedition_force_entry" },
    { method = "fuelRequestFor", kind = "expedition_fuel" },
    { method = "trapLineRequestFor", kind = "expedition_trap_line" },
    { method = "forageRequestFor", kind = "expedition_forage" },
    { method = "departurePreparationFor", kind = "departure_preparation" },
    { method = "woodPreparationFor", kind = "wood_preparation" },
    { method = "woodRequestFor", kind = "wood" },
    { method = "fishingPreparationFor", kind = "fishing_preparation" },
    { method = "fishingRequestFor", kind = "fishing" },
}

local function expedition(context, offered)
    SC.Expedition = { decisionCandidates = expeditionOffers }
    context.providerCalls = {}
    for _, getter in ipairs(expeditionGetters) do
        -- Bind the actual getter to this closure on the stock Lua VM.
        local name, kind = getter.method, getter.kind
        SC.Expedition[name] = function(actor)
            assert(actor == context.actor, name .. " must use the companion")
            local calls = context.providerCalls
            calls[#calls + 1] = name
            if offered[kind] then return { mode = "field", targetId = kind } end
        end
    end
end

local function settledCampWork(context)
    context.commands.order = "base_duty"
    SC.Production = { settlementFor = result(true) }
end

function SC_TEST_DECISION_EVALUATE(emit, kinds)
    local original = {}
    for _, name in ipairs(modules) do original[name] = SC[name] end
    local seen, observations = {}, 0
    local previousSettle = SC.Config._setForTests("followSettleMs", 0)
    local previousStagger = SC.Config._setForTests("followSettleStaggerMs", 0)

    local function observe(name, setup, inspectRow)
        for _, module in ipairs(modules) do SC[module] = nil end
        local context = {
            actor = person("companion", 0), player = person("player", 2),
            snapshot = quiet(),
            assessment = { health = 100, alive = true, bleedingCount = 0 },
            commands = { recruited = true, order = "follow", followDistance = 3,
                commandSerial = 1, personalityProfile = {} },
            needs = {}, state = {}, current = 10000,
        }
        SC.GameplayUtil = {
            config = SC.Config.get,
            position = position,
            sameFloor = function(a, b) return a.z == b.z end,
            distanceSq = distanceSq,
            distance = function(a, b) return math.sqrt(distanceSq(a, b)) end,
            idOf = function(actor) return actor.id end,
            isDead = function(actor) return actor.dead == true end,
            nativeHealth = function(actor) return actor.health or 100 end,
            loadedSquare = function(square) return square end,
            squareOf = function(subject) return subject.square or subject end,
            call = function(value, method, ...)
                if value and type(value[method]) == "function" then return value[method](value, ...), true end
                return nil, false
            end,
            isDue = result(true),
            sortByScoreDescending = sortCandidates,
        }
        if setup then setup(context) end
        local candidates = Decision._evaluateForTests(context.actor, context.player,
            context.snapshot, context.commands, context.assessment, context.needs,
            context.state, context.current)
        local ordered, scores = {}, {}
        for index, candidate in ipairs(candidates) do
            local kind = candidate.kind
            seen[kind] = true
            scores[kind] = scores[kind] or {}
            assert(not scores[kind][candidate.score],
                name .. " offers " .. kind .. " twice at score " .. tostring(candidate.score))
            scores[kind][candidate.score] = true
            ordered[index] = { kind = kind, key = candidate.key, score = candidate.score,
                emergency = candidate.emergency, tier = candidate.safetyTier }
        end
        if inspectRow then inspectRow(candidates, context) end
        emit("evaluate", name, ordered, context.providerCalls)
        observations = observations + 1
    end

    observe("quiet_follow")
    observe("receiving_care", function()
        SC.Medical = { isReceivingCare = result(true) }
    end)
    observe("self_care_downed", function(c)
        c.assessment.downed, c.assessment.health = true, 12
    end)
    observe("self_care_bleeding", function(c)
        c.assessment.bleedingCount = 2
    end)
    observe("follow_to_seek_care", function(c)
        c.assessment.bleedingCount = 1
        SC.Medical = { selfCareBlocker = result("no_clean_bandage") }
    end)
    observe("rescue_player", function(c)
        SC.Medical = { assess = function(candidate)
            assert(candidate == c.player, "player medical assessment must target the casualty")
            return { health = 72, alive = true, bleedingCount = 1 }
        end }
    end)
    observe("player_avoidance_after_strikes", function(c)
        c.commands.care = { playerStrikes = 2 }
    end)
    observe("conversation_while_settled", function()
        SC.Positioning = { activeConversation = result(true) }
    end)
    observe("quiet_wound_care", function(c)
        c.assessment.dirtyBandages = 1
        SC.Medical = { quietCareAvailable = result(true) }
    end)
    observe("infection_crisis", function()
        SC.InfectionCrisis = { intentFor = result({ mode = "quarantine", priority = 91 }) }
    end)

    observe("ongoing_needs", function(c) c.needs.active = true end,
        function(rows) expect(rows, "needs", 112) end)
    observe("hunger_pressure", function(c)
        c.needs.hungry, c.needs.hunger = true, .75
    end)
    observe("bathroom_due", function(c) c.needs.peeDue = true end)
    observe("bathroom_overdue", function(c)
        c.needs.peeDue, c.needs.peeOverdue, c.needs.emergency = true, true, true
    end)
    observe("water_refill_at_camp", function(c)
        c.commands.order = "base_duty"
        SC.Needs = { refillDue = result(true) }
        SC.BaseLife = { isInside = result(true) }
    end)
    observe("water_refill_near_leader", function()
        SC.Needs = { refillDue = result(true) }
        SC.BaseLife = { isInside = result(false) }
    end)

    observe("combat_contact", function(c) combat(c, 1, 2) end)
    observe("combat_weapons_free", function(c)
        combat(c, 1, 1)
        c.commands.combatDoctrine = "weapons_free"
    end)
    observe("combat_stealth_at_a_distance", function(c)
        combat(c)
        c.commands.combatDoctrine = "stealth"
    end)
    observe("combat_close_defence_unprovoked", function(c) combat(c) end)
    observe("combat_human_visible", function(c) human(c, true) end)
    observe("combat_human_hidden", function(c) human(c, false) end)
    observe("combat_external_human_within_view_but_safe", function(c)
        human(c, true)
        c.snapshot.humanThreat.external = "bandits2"
        SC.BanditsAdapter = { isAttacking = result(false) }
    end)
    observe("combat_critical_health_floor", function(c)
        combat(c)
        c.assessment.critical = true
    end)
    for _, order in ipairs({ "follow", "work" }) do
        observe("combat_targetless_" .. order, function(c)
            combat(c, 0, 3)
            c.commands.order = order
            c.commands.combatDoctrine = "weapons_free"
            SC.Combat = {
                alertWeaponContact = result(false),
                peek = result({ noCredibleAt = c.current - 100 }),
            }
        end)
    end

    for _, kind in ipairs({
        "mental_episode", "grief_response", "purposeful_idle",
        "joy_response", "social_participant", "ritual",
    }) do
        observe("autonomy_" .. kind, function()
            SC.Autonomy = { intentFor = result({ kind = kind, mode = "chosen", priority = 72 }) }
        end, function(rows)
            expect(rows, kind, 72, kind .. ":chosen")
        end)
    end
    observe("voluntary_idle_yields_to_moving_leader", function(c)
        c.player.moving = true
        SC.Autonomy = { intentFor = result({ kind = "joy_response", priority = 72 }) }
    end, function(rows) absent(rows, "joy_response") end)
    observe("urgent_ritual_can_interrupt_moving_follow", function(c)
        c.player.moving = true
        SC.Autonomy = { intentFor = result({ kind = "ritual", priority = 84 }) }
    end, function(rows) expect(rows, "ritual", 84) end)

    observe("camp_owned_deposit", function(c)
        c.commands.order = "base_duty"
        SC.Logistics = { ownsCampDeposit = result(true) }
    end)
    for _, variant in ipairs({
        { name = "field_return_cleanup", key = "fieldReturnCleanup" },
        { name = "field_return_cargo", key = "fieldReturnCargo" },
        { name = "overloaded", key = "overloaded" },
        { name = "ready_weapon", key = "weaponReady" },
        { name = "routine" },
    }) do
        observe("logistics_" .. variant.name, function()
            local load = { shouldManage = true }
            if variant.key then load[variant.key] = true end
            SC.Logistics = { status = result(load) }
        end)
    end
    observe("expedition_reserved_cargo_delivery", function()
        SC.Expedition = { integrationFor = result(true) }
    end)
    observe("faction_territorial_policy", function(c)
        c.commands.recruited = false
        SC.FactionBehavior = { intentFor = result({ mode = "construction", priority = 77 }) }
    end)
    observe("faction_hostile_contact", function(c)
        c.commands.recruited = false
        SC.FactionBehavior = { intentFor = result({ mode = "hostile", priority = 94 }) }
    end)
    observe("unrecruited_encounter_quiet", function(c) c.commands.recruited = false end)
    observe("unrecruited_encounter_under_threat", function(c)
        c.commands.recruited = false
        combat(c, 1)
    end)
    -- A robber in an add-on's standoff (0.27.471): camp bandit priority, and
    -- the walkers' encounter priority while walkers are near.
    observe("standoff_robber", function(c)
        c.commands.recruited = false
        SC.AddonStandoff = { pressing = function(actor) return actor == c.actor end }
    end)
    observe("standoff_robber_under_threat", function(c)
        c.commands.recruited = false
        SC.AddonStandoff = { pressing = function(actor) return actor == c.actor end }
        combat(c, 1)
    end)
    observe("field_work_near_leader", function()
        SC.FieldWork = { wants = result(true) }
    end)
    for _, distance in ipairs({ 5, 11 }) do
        observe("shared_alert_" .. distance, function(c)
            c.snapshot.sounds = {{ kind = "companion_alert", x = distance, y = 0, z = 0,
                time = c.current, distanceSq = distance ^ 2 }}
        end)
    end

    observe("board_leader_vehicle", function(c)
        c.player.vehicle = person("car", 3)
        SC.Vehicle = { isStationary = result(true), assignmentFor = result({ seat = 1 }) }
    end)
    observe("retreat_under_threat", function(c)
        c.commands.order = "retreat"
        combat(c, 1)
    end)
    observe("retreat_without_threat_regroups", function(c) c.commands.order = "retreat" end)
    observe("passenger_reading", function()
        SC.Downtime = { canReadOnTrip = result(true) }
    end)
    observe("rolling_expedition_follow", function(c) c.commands.expeditionMoving = true end)
    observe("settled_outdoor_smoke_break", function()
        SC.Habits = { canPauseInField = result(true) }
    end)
    observe("settled_indoor_downtime", function(c) c.snapshot.indoors = true end)
    observe("guard_waypoint_due", function(c) c.commands.order = "guard" end)
    observe("named_tactical_work", function(c) c.commands.order = "work" end)
    observe("direct_tactical_order", function(c) c.commands.order = "move_to" end)

    observe("base_alarm", function(c)
        c.commands.order = "base_duty"
        SC.BaseAlert = { directiveFor = result({ mode = "respond", score = 83 }) }
    end)
    observe("base_assigned_work", function(c)
        c.commands.order = "base_duty"
        SC.BaseLife = { priorityWorkFor = result({ id = "work:1" }) }
    end)
    observe("base_routine_work", function(c) c.commands.order = "base_duty" end)
    observe("tie_base_settlement_before_expedition_forage", function(c)
        settledCampWork(c)
        expedition(c, { expedition_forage = true })
    end, function(rows) tied(rows, "base_work", "expedition_forage", 86) end)
    observe("tie_created_by_background_and_autonomy", function(c)
        settledCampWork(c)
        expedition(c, { expedition_fuel = true })
        SC.Personality = Personality
        SC.Background = { decisionModifier = function(profile, kind)
            assert(profile == c.commands.personalityProfile)
            return kind == "base_work" and 2 or 0
        end }
        SC.Autonomy = { decisionBonus = function(actor, kind)
            assert(actor == c.actor)
            return kind == "expedition_fuel" and 1 or 0
        end }
    end, function(rows) tied(rows, "base_work", "expedition_fuel", 88) end)

    observe("expedition_force_entry_and_trap_line", function(c)
        expedition(c, { expedition_force_entry = true, expedition_trap_line = true })
    end)
    observe("expedition_departure_without_preparation", function(c)
        expedition(c, { departure_preparation = true, wood = true })
    end, function(rows) tied(rows, "departure_preparation", "wood", 86) end)
    observe("expedition_preparations_own_their_requests", function(c)
        expedition(c, { wood_preparation = true, wood = true, fishing_preparation = true,
            fishing = true, departure_preparation = true })
    end, function(rows)
        tied(rows, "fishing_preparation", "wood_preparation", 86)
        absent(rows, "wood")
        absent(rows, "fishing")
        absent(rows, "departure_preparation")
    end)
    observe("tie_fishing_with_departure_suppressed_by_fuel", function(c)
        expedition(c, { expedition_fuel = true, fishing = true, expedition_trap_line = true,
            departure_preparation = true })
    end, function(rows)
        tied(rows, "expedition_trap_line", "fishing", 86)
        absent(rows, "departure_preparation")
    end)
    observe("fuel_alone_suppresses_departure", function(c)
        expedition(c, { expedition_fuel = true, departure_preparation = true })
    end, function(rows)
        expect(rows, "expedition_fuel", 87)
        absent(rows, "departure_preparation")
    end)
    observe("expedition_requests_yield_to_visible_threat", function(c)
        combat(c)
        expedition(c, { departure_preparation = true, wood = true, expedition_forage = true })
    end, function(rows, c)
        assert(#c.providerCalls == 0, "threat gate must prevent expedition candidate queries")
        absent(rows, "departure_preparation")
    end)
    observe("expedition_requests_yield_to_bleeding", function(c)
        c.assessment.bleedingCount = 1
        expedition(c, { departure_preparation = true, wood = true })
    end, function(rows, c)
        assert(#c.providerCalls == 0, "bleeding must prevent expedition candidate queries")
        absent(rows, "wood")
    end)
    observe("expedition_requests_yield_to_human_contact", function(c)
        human(c, true)
        expedition(c, { expedition_force_entry = true, wood = true })
    end, function(rows, c)
        assert(#c.providerCalls == 0, "human contact must prevent expedition candidate queries")
        absent(rows, "expedition_force_entry")
    end)
    observe("force_entry_tool_return_at_camp", function(c)
        c.commands.order = "base_duty"
        SC.ForceEntry = { pendingReturn = result(true) }
    end)

    observe("scavenge_retains_exact_search", function(c)
        c.commands.scavenge = true
        SC.Encounter = { peek = result({ containerSearch = {} }) }
    end)
    observe("scavenge_settled_follower", function(c) c.commands.scavenge = true end)
    observe("scavenge_at_held_post", function(c)
        c.commands.order, c.commands.scavenge = "guard", true
    end)
    observe("scavenge_survey_on_camp_duty", function(c)
        c.commands.order, c.commands.scavenge = "base_duty", true
    end)
    observe("stay_scavenge_yields_to_habit", function(c)
        c.commands.order, c.commands.scavenge = "stay", true
        SC.Habits = { candidate = result({ kind = "read" }) }
    end)
    observe("stay_scavenge_keeps_idle_fallback", function(c)
        c.commands.order, c.commands.scavenge = "stay", true
    end)

    for _, kind in ipairs(kinds) do
        assert(seen[kind], "no evaluate scenario offers " .. kind)
    end
    SC.Config._setForTests("followSettleMs", previousSettle)
    SC.Config._setForTests("followSettleStaggerMs", previousStagger)
    for _, name in ipairs(modules) do SC[name] = original[name] end
    return observations
end