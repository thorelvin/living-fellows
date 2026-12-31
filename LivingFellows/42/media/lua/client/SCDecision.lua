-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows
if not SC.GameplayUtil and type(require) == "function" then pcall(require, "SCGameplayUtil") end
if not SC.Positioning and type(require) == "function" then pcall(require, "SCPositioning") end

SC.Decision = SC.Decision or {}
local Decision = SC.Decision
local states = setmetatable({}, { __mode = "k" })
local lastGroupThreatWarningAt = -math.huge
-- The last sitting zombie any companion called out, so the party names it once.
local lastSittingCallout
local workReservations = {}
local inactiveDragReleaseReasons = { not_hauling = true, not_towing = true }
local targetedWorkKinds = { barricade = true, remove_barricade = true, dismantle = true, force_open = true }

Decision.SafetyTier = Decision.SafetyTier or {
    IDLE = "idle",
    ROUTINE = "routine",
    TACTICAL = "tactical",
    SURVIVAL = "survival",
}
local safetyRank = {
    [Decision.SafetyTier.IDLE] = 1,
    [Decision.SafetyTier.ROUTINE] = 2,
    [Decision.SafetyTier.TACTICAL] = 3,
    [Decision.SafetyTier.SURVIVAL] = 4,
}
-- Equal scores remain independent so tuning one candidate leaves its peers alone.
local PRIORITY = {
    medical_receiving_care = 150,
    medical_self_downed = 140,
    retreat_player_avoid = 125,
    retreat_order = 122,
    follow_board_vehicle = 110,
    conversation = 94,
    logistics_field_return_cleanup = 94,
    logistics_field_return_cargo = 94,
    expedition_delivery = 94,
    field_work = 93,
    logistics_overloaded = 92,
    follow_seek_care = 90,
    expedition_force_entry = 88,
    expedition_fuel = 87,
    base_work_settlement = 86,
    expedition_trap_line = 86,
    expedition_forage = 86,
    wood_preparation = 86,
    wood = 86,
    fishing_preparation = 86,
    fishing = 86,
    departure_preparation = 86,
    downtime_passenger_reading = 85,
    encounter_with_threat = 84,
    encounter_standoff = 110,
    follow_regroup = 82,
    follow_expedition_moving = 82,
    logistics_gift_or_weapon = 82,
    base_work_assigned = 77,
    force_tool_return = 77,
    scavenge_retained_search = 76,
    logistics_camp_deposit = 74,
    logistics_routine = 74,
    alert_close = 66,
    tactical_work_order = 62,
    downtime_follow_smoke_break = 62,
    medical_wound_care = 60,
    water_refill = 59,
    base_work_routine = 58,
    scavenge_follow_settled = 58,
    tactical_hold_post = 56,
    tactical_direct_order = 56,
    downtime_follow_indoors = 52,
    downtime_stay_habit = 52,
    encounter_quiet = 48,
    follow_routine = 48,
    alert_distant = 45,
    scavenge_stay_or_guard = 40,
    scavenge_survey = 32,
    downtime_hold_post = 30,
    downtime_stay_without_habit = 30,
    follow_during_passenger_reading = 22,
    follow_during_smoke_break = 22,
    follow_during_indoor_downtime = 22,
    downtime_fallback = 10,

    -- Base scores and weights for candidates whose urgency changes.
    medical_self_base = 96,
    medical_self_per_bleed = 8,
    -- Above combat_critical_floor: a critical fellow that is bleeding and safe
    -- enough to dress the wound does so before fighting on.
    medical_self_critical_bleed = 114,
    medical_rescue_base = 64,
    needs_active = 112,
    needs_base = 62,
    needs_pressure_weight = 42,
    needs_tool_return = 77,
    needs_pee_overdue = 86,
    needs_pee_due = 68,
    combat_base = 72,
    combat_per_attacker = 17,
    combat_pressure_weight = 5,
    combat_weapons_free_bonus = 14,
    combat_stealth_quiet = 30,
    combat_close_defense_quiet = 28,
    combat_human_visible = 106,
    combat_human_out_of_sight = 84,
    combat_external_human_not_urgent = 28,
    combat_critical_floor = 112,
    combat_targetless_own_task_cap = 20,
    combat_targetless_follow_cap = 28,
}

-- The three scheduling pipelines keep their own execution order. This index
-- owns only complete decision definitions and their callbacks.
local DECISION_KINDS = {}
local KindRegistration = { sealed = false, missing = {} }
KindRegistration.stock = {
    alert = { tier = "TACTICAL", interval = { default = 167 } },
    base_alert = { tier = "TACTICAL", interval = { default = 167 } },
    base_work = { keepsDrag = true, tier = "ROUTINE" },
    combat = {
        keepsDrag = true,
        tier = "TACTICAL",
        interval = {
            default = 100, configKey = "combatDecisionIntervalMs",
            emergency = { default = 50, configKey = "combatReflexIntervalMs" },
        },
    },
    conversation = { tier = "IDLE", interval = { default = 167, configKey = "followIntervalMs" } },
    departure_preparation = { tier = "ROUTINE" },
    downtime = { tier = "IDLE", interval = { default = 1500, configKey = "downtimeIntervalMs" } },
    encounter = { tier = "ROUTINE", interval = { default = 1000, configKey = "encounterIntervalMs" } },
    expedition_delivery = { tier = "ROUTINE" },
    expedition_forage = { tier = "ROUTINE", interval = { default = 1000 } },
    expedition_force_entry = { tier = "ROUTINE" },
    expedition_fuel = { tier = "ROUTINE" },
    expedition_trap_line = { tier = "ROUTINE" },
    faction = { tier = "ROUTINE" },
    field_work = { tier = "ROUTINE" },
    fishing = { tier = "ROUTINE" },
    fishing_preparation = { tier = "ROUTINE" },
    follow = { tier = "ROUTINE", interval = { default = 167, configKey = "followIntervalMs" } },
    force_tool_return = { tier = "ROUTINE" },
    grief_response = { tier = "IDLE", interval = { default = 167 } },
    infection_crisis = { tier = "TACTICAL", interval = { default = 500, configKey = "infectionCrisisIntervalMs" } },
    joy_response = { tier = "IDLE" },
    logistics = { tier = "ROUTINE", interval = { default = 750, configKey = "logisticsUpdateIntervalMs" } },
    medical = {
        tier = "TACTICAL",
        interval = {
            default = 250,
            emergency = { default = 100 },
        },
    },
    mental_episode = { tier = "IDLE", interval = { default = 167 } },
    needs = { tier = "ROUTINE" },
    purposeful_idle = { tier = "IDLE" },
    retreat = { tier = "TACTICAL", interval = { default = 100 } },
    ritual = { tier = "IDLE" },
    scavenge = { tier = "ROUTINE", interval = { default = 1000, configKey = "encounterIntervalMs" } },
    social_participant = { tier = "IDLE", interval = { default = 167 } },
    tactical = { tier = "TACTICAL", interval = { default = 167, configKey = "followIntervalMs" } },
    water_refill = { tier = "ROUTINE" },
    wood = { tier = "ROUTINE" },
    wood_preparation = { tier = "ROUTINE" },
}

-- Orders that give a companion its own task to carry on with while combat
-- has nothing it may engage.
local ownTaskOrders = {
    stay = true, guard = true, base_duty = true,
    work = true, move_to = true, check_room = true, interact = true,
}

function KindRegistration.dropMissing(kind)
    if not SC.StableValue or not SC.StableValue.isAddonKind(kind) then return false end
    if not KindRegistration.missing[kind] then
        KindRegistration.missing[kind] = true
        print("[LivingFellows][decision-orphan] missing decision dropped " .. kind)
    end
    return true
end

local function safetyTierFor(kind, emergency, detail, entry)
    if emergency == true then return Decision.SafetyTier.SURVIVAL end
    if kind == "follow" and type(detail) == "table" and detail.mode == "board_vehicle" then
        return Decision.SafetyTier.TACTICAL
    end
    -- Quiet-time wound care is a chore: if it cannot start, the companion
    -- simply carries on following or working.
    if kind == "medical" and type(detail) == "table" and detail.mode == "wound_care" then
        return Decision.SafetyTier.ROUTINE
    end
    if kind == "faction" and type(detail) == "table"
        and (detail.mode == "hostile" or detail.mode == "bandit_human") then
        return Decision.SafetyTier.SURVIVAL
    end
    entry = entry or DECISION_KINDS[kind]
    return Decision.SafetyTier[entry and entry.tier or "ROUTINE"]
end

local function U()
    return SC.GameplayUtil
end

local function stateFor(actor, runtime)
    local utility = U()
    local rootRuntime = utility.actorState(actor, runtime)
    rootRuntime.decision = rootRuntime.decision or {}
    states[actor] = rootRuntime.decision
    return rootRuntime.decision, rootRuntime
end

local function commandsFor(actor)
    if SC.Commands and (type(SC.Commands.effective) == "function"
        or type(SC.Commands.peek) == "function") then
        local reader = type(SC.Commands.effective) == "function"
            and SC.Commands.effective or SC.Commands.peek
        local ok, value = pcall(reader, actor)
        if ok and type(value) == "table" then
            if SC.Expedition and SC.Expedition.isMember(actor) then
                local homecoming = SC.Expedition.current()
                if homecoming and homecoming.scout
                    and homecoming.scout.phase == "awaiting_player"
                    and not homecoming.scout.wood
                    and not homecoming.returnCamp
                    and homecoming.integration
                    and value.order == "base_duty" then
                    return value
                end
                local missionOrder = {}
                for key, entry in pairs(value) do missionOrder[key] = entry end
                missionOrder.expeditionMember = true
                if type(SC.Expedition.effectiveDoctrineFor) == "function" then
                    missionOrder = SC.Expedition.effectiveDoctrineFor(
                        actor, missionOrder)
                end
                local follower = SC.Expedition.isFollower(actor)
                local expedition = SC.Expedition.current()
                missionOrder.scavenge, missionOrder.scavengeTargetContainer,
                    missionOrder.scavengeRequestedCategory, missionOrder.scavengeMissionId,
                    missionOrder.scavengeSite, missionOrder.scavengeSiteRadius =
                        SC.Expedition.searchOrderFor(actor)
                local searching = missionOrder.scavenge and expedition and expedition.scout
                    and expedition.scout.phase == "searching"
                local regroup = follower and expedition
                    and expedition.cohesionHold ~= nil
                missionOrder.order = regroup and "regroup"
                    or follower and not searching and "follow" or "stay"
                if follower then
                    missionOrder.followDistance =
                        SC.Expedition.followDistanceFor(actor)
                            or missionOrder.followDistance
                    missionOrder.expeditionRoad =
                        SC.Expedition.roadFormationFor(actor)
                end
                missionOrder.expeditionCohesionHold = regroup == true
                missionOrder.anchor = nil
                missionOrder.tacticalTarget = nil
                missionOrder.pendingInteraction = nil
                local rally, arriving
                if SC.Expedition.campRallyTargetFor then
                    rally, arriving = SC.Expedition.campRallyTargetFor(actor)
                end
                local waypoint = rally
                if arriving then
                    missionOrder.order = "stay"
                else
                    waypoint = SC.Expedition.routeWaypointFor(actor)
                end
                missionOrder.expeditionCampRally = rally ~= nil
                missionOrder.expeditionHomeApproach = rally ~= nil or SC.Expedition.campEntryFor
                    and SC.Expedition.campEntryFor(actor) or SC.HomeTrip
                    and SC.HomeTrip.finalApproachFor and SC.HomeTrip.finalApproachFor(actor) == true
                local phase = expedition and expedition.scout
                    and expedition.scout.phase or nil
                -- Keep the squad on the trip while the leader replans, waits
                -- for the tail, or stages cargo at the vehicle. A safety hold
                -- during staging must not send the carrier to an indoor seat.
                missionOrder.expeditionMoving =
                    SC.Expedition.routeWaypointActiveFor(actor)
                    or phase == "outbound" or phase == "inbound"
                    or phase == "walking_to_car" or phase == "returning_to_car"
                    or phase == "searching" or phase == "entering_site"
                    or phase == "observing"
                    or phase == "awaiting_player"
                if waypoint ~= nil then
                    missionOrder.order = "move_to"
                    missionOrder.moveMode = "walk"
                    missionOrder.tacticalTarget = waypoint
                    missionOrder.doorBashAsLastResort = rally == nil
                end
                if type(SC.Expedition.siteEntryTargetsFor) == "function" then
                    local entryTargets, portal, outside = SC.Expedition.siteEntryTargetsFor(actor)
                    if entryTargets ~= nil then
                        missionOrder.order = "move_to"
                        missionOrder.moveMode = "walk"
                        missionOrder.tacticalTarget = entryTargets[1]
                        missionOrder.expeditionEntryTargets = entryTargets
                        missionOrder.expeditionEntryPortal = portal
                        missionOrder.expeditionEntryFrom = outside
                        missionOrder.doorBashAsLastResort = true
                    end
                end
                if type(SC.Expedition.supportActiveFor) == "function"
                    and SC.Expedition.supportActiveFor(actor) then
                    missionOrder.scavenge = false
                    missionOrder.expeditionMoving = true
                    missionOrder.combatMode = "defensive"
                    local support = SC.Expedition.supportTargetFor(actor)
                    if support and U().distance(actor, support) > 2.5 then
                        missionOrder.order = "move_to"
                        missionOrder.moveMode = "run"
                        missionOrder.tacticalTarget = support
                    else
                        missionOrder.order = "stay"
                        missionOrder.tacticalTarget = nil
                    end
                end
                return missionOrder
            end
            return value
        end
    end
    return {
        recruited = false,
        order = "wander",
        followDistance = U().config("followDistance"),
        moveMode = "walk",
        scavenge = false,
        combatMode = "defensive",
        combatDoctrine = "close_defense",
        rideWithPlayer = true,
    }
end

local function commandMoveMode(commands, player)
    local requested = commands and commands.moveMode or "walk"
    if SC.Positioning and type(SC.Positioning.resolveMoveMode) == "function" then
        return SC.Positioning.resolveMoveMode(requested, player)
    end
    return requested == "copy" and "walk" or requested
end

local function medicalAssessment(actor, runtime, maxAgeMs, quietPersonal)
    local medical = SC.Medical
    local personal = quietPersonal ~= nil and medical and medical.assessPersonal
    local assess = personal or medical and (medical.assessCached or medical.assess)
    if type(assess) == "function" then
        local ageOrQuiet = maxAgeMs
        if personal then ageOrQuiet = quietPersonal end
        local ok, assessment = pcall(assess, actor, runtime, ageOrQuiet)
        if ok and type(assessment) == "table" then return assessment end
    end
    return {
        health = U().nativeHealth(actor), alive = not U().isDead(actor),
        critical = false, needsBandage = false, downed = false,
    }
end

local function actionableMedical(actor, assessment, allowRecovery)
    if SC.Medical and type(SC.Medical.hasActionableNeed) == "function" then
        return SC.Medical.hasActionableNeed(actor, assessment, allowRecovery)
    end
    return assessment and (allowRecovery == true and assessment.downed == true
        or assessment.needsBandage == true or (tonumber(assessment.bleedingCount) or 0) > 0
        or assessment.critical == true and (assessment.needsBandageChange == true
            or (tonumber(assessment.dirtyBandages) or 0) > 0))
end

-- A friend still in its own fight is not walked to. Nobody can dress a wound
-- beside its zombies: in sixteen-fellow fights, helpers from up to 16 m away
-- took turns claiming each bleeding fighter and none finished, while the claim
-- kept the friend from dressing the wound itself in a lull. A downed friend is
-- still helped. Without senses for the friend the old rule stands.
function Decision.friendStillFighting(patient, assessment)
    if patient == nil or type(assessment) == "table" and assessment.downed == true
        or U().config("medicalRescueSkipsFightingFriend") == false
        or not SC.Medical or type(SC.Medical.canTreatNow) ~= "function"
        or not SC.Senses or type(SC.Senses.cached) ~= "function" then
        return false
    end
    local record = SC.Registry and type(SC.Registry.byId) == "function"
        and type(SC.Registry.idOf) == "function" and SC.Registry.byId(SC.Registry.idOf(patient)) or nil
    local snapshot = SC.Senses.cached(patient, type(record) == "table" and record.runtime or nil)
    if type(snapshot) ~= "table" then return false end
    return SC.Medical.canTreatNow(patient, snapshot) ~= true
end

local function rescueNeed(actor, player, snapshot, avoidPlayer)
    local performance = SC.Performance
    local started = performance and type(performance.preciseNowMs) == "function"
        and performance.preciseNowMs() or nil
    local candidates = {}
    local function livingPatient(patient, assessment)
        if SC.Medical and type(SC.Medical.isLivingPatient) == "function" then
            return SC.Medical.isLivingPatient(patient, assessment)
        end
        return assessment and assessment.alive ~= false and not U().isDead(patient)
            and (tonumber(assessment.health) or U().nativeHealth(patient)) > 0
            and assessment.terminalKnox ~= true
    end
    local assess = SC.Medical and (SC.Medical.assessCached or SC.Medical.assess)
    if player and not avoidPlayer and type(assess) == "function"
        and (not SC.Medical or type(SC.Medical.travelRescueEligible) ~= "function"
            or SC.Medical.travelRescueEligible(actor, player, player))
        and (not SC.Medical or type(SC.Medical.sameCareGroup) ~= "function"
            or SC.Medical.sameCareGroup(actor, player)) then
        local ok, assessment = pcall(assess, player, nil, 500)
        if ok and assessment and livingPatient(player, assessment)
            and (actionableMedical(player, assessment, false)
                or (tonumber(assessment.openWounds) or 0) > 0)
            and not (SC.Medical.playerSelfCareActive
                and SC.Medical.playerSelfCareActive(player)) then
            local splintCount = assessment.needsSplint
                and SC.Medical.hasSplint and SC.Medical.hasSplint(actor)
                and (tonumber(assessment.unsplintedFractures) or 1) or 0
            local treatable = (tonumber(assessment.bleedingCount) or 0) > 0
                or splintCount > 0
                or (tonumber(assessment.openWounds) or 0) > 0
                or assessment.critical and assessment.needsBandageChange
            local playerScore = treatable and ((assessment.critical and 35 or 0)
                + (assessment.bleedingCount or 0) * 22
                + (assessment.openWounds or 0) * 14
                + (assessment.downed and 45 or 0)
                + splintCount * 28) or 0
            if playerScore > 0 then
                candidates[#candidates + 1] = { score = playerScore, target = player }
            end
        end
    end
    if snapshot and type(snapshot.allies) == "table" then
        for _, ally in ipairs(snapshot.allies) do
            -- Healthy allies need no relationship, care group or route checks.
            local assessment = medicalAssessment(ally.actor, nil, 500)
            local splintCount = assessment.needsSplint
                and SC.Medical and SC.Medical.hasSplint
                and SC.Medical.hasSplint(actor)
                and (tonumber(assessment.unsplintedFractures) or 1) or 0
            local treatable = (tonumber(assessment.bleedingCount) or 0) > 0
                or splintCount > 0
                or (tonumber(assessment.openWounds) or 0) > 0
                or assessment.critical and assessment.needsBandageChange
            local eligible = treatable
            if eligible and ally.relationship ~= nil and SC.Factions
                and type(SC.Factions.areAlliesBetween) == "function" then
                local ok, value = pcall(SC.Factions.areAlliesBetween,
                    actor, ally.actor, player)
                eligible = ok and value == true
            end
            if eligible and (not SC.Medical
                or type(SC.Medical.sameCareGroup) ~= "function"
                or SC.Medical.sameCareGroup(actor, ally.actor))
                and (not SC.Medical
                    or type(SC.Medical.travelRescueEligible) ~= "function"
                    or SC.Medical.travelRescueEligible(actor, ally.actor, player)) then
                local allyScore = (assessment.critical and 25 or 0)
                    + (assessment.bleedingCount or 0) * 18
                    + (assessment.openWounds or 0) * 12
                    + (assessment.downed and 40 or 0)
                    + splintCount * 25
                if livingPatient(ally.actor, assessment)
                    and (actionableMedical(ally.actor, assessment, false)
                        or (tonumber(assessment.openWounds) or 0) > 0)
                    and allyScore > 0
                    and not Decision.friendStillFighting(ally.actor, assessment) then
                    candidates[#candidates + 1] = { score = allyScore, target = ally.actor }
                end
            end
        end
    end
    if started and type(performance.record) == "function" then
        performance.record("decision.rescue", nil,
            math.max(0, performance.preciseNowMs() - started))
    end
    -- A casualty is not an actionable rescue for a helper with no dressing or
    -- splint. Otherwise medical wins repeatedly and treat() can only refuse it.
    -- The most urgent patient this helper can actually treat wins: a critical
    -- player who needs a splint it lacks must not hide a bleeding ally it can
    -- dress. Ties keep the player first, then the snapshot's ally order.
    for index, candidate in ipairs(candidates) do candidate.order = index end
    table.sort(candidates, function(a, b)
        if a.score ~= b.score then return a.score > b.score end
        return a.order < b.order
    end)
    local canTreat = SC.Medical and type(SC.Medical.canTreatPatient) == "function"
        and SC.Medical.canTreatPatient or nil
    for _, candidate in ipairs(candidates) do
        if canTreat == nil or canTreat(actor, candidate.target) == true then
            return candidate.score, candidate.target
        end
    end
    return 0, nil
end

-- A noise nobody here made, loud enough and recent enough to be worth a word.
-- One remark per companion per cooldown, and the nearest such noise wins, so a
-- street full of alarms does not become a street full of commentary.
local function noisyEventFor(actor, snapshot, state, current)
    if type(snapshot) ~= "table" or type(snapshot.sounds) ~= "table" then return nil end
    if SC.Senses == nil or type(SC.Senses.noiseTopic) ~= "function" then return nil end
    local memory = U().config("noiseRemarkMemoryMs")
    local best, bestDistanceSq, bestTopic
    for _, sound in ipairs(snapshot.sounds) do
        local topic = SC.Senses.noiseTopic(sound.kind)
        if topic ~= nil and sound.source ~= actor
            and (tonumber(sound.ageMs) or math.huge) <= memory then
            local distanceSq = tonumber(sound.distanceSq) or math.huge
            if best == nil or distanceSq < bestDistanceSq then
                best, bestDistanceSq, bestTopic = sound, distanceSq, topic
            end
        end
    end
    if best == nil then return nil end
    local soundTime = tonumber(best.time) or (current - (tonumber(best.ageMs) or 0))
    if soundTime <= (tonumber(state.lastNoiseRemarkFor) or -math.huge) then return nil end
    return best, bestTopic, soundTime
end

-- Optional speech, so it waits for anything that actually matters.
function Decision.remarkOnNoise(actor, snapshot, state, current)
    if type(state) ~= "table" then return false, "no_state" end
    if (tonumber(snapshot and snapshot.immediateCount) or 0) > 0 then
        return false, "busy_fighting"
    end
    local cooldown = U().config("noiseRemarkCooldownMs")
    if current < (tonumber(state.nextNoiseRemarkAt) or 0) then return false, "noise_remark_cooldown" end
    local sound, topic, soundTime = noisyEventFor(actor, snapshot, state, current)
    if sound == nil then return false, "no_noise_worth_remarking" end
    if SC.Dialogue == nil or type(SC.Dialogue.say) ~= "function" then
        return false, "speech_unavailable"
    end
    local spoken = SC.Dialogue.say(actor, topic, nil, nil, { snapshot = snapshot })
    if spoken ~= true then return false, "noise_remark_declined" end
    state.lastNoiseRemarkFor = soundTime
    state.nextNoiseRemarkAt = current + cooldown
    return true, topic
end

local function recentSharedAlert(actor, snapshot, state, current)
    if type(snapshot) ~= "table" or type(snapshot.sounds) ~= "table" then return nil end
    local newest
    for _, sound in ipairs(snapshot.sounds) do
        local soundTime = tonumber(sound.time) or (current - (tonumber(sound.ageMs) or 0))
        if sound.kind == "companion_alert" and sound.source ~= actor
            and current - soundTime <= (U().config("sharedAlertMemoryMs"))
            and soundTime > (state.lastHandledAlertTime or -math.huge)
            and (not newest or soundTime > (tonumber(newest.time) or -math.huge)) then
            newest = sound
        end
    end
    return newest
end

-- Followers keep formation for a moment after the leader stops. Idle
-- downtime, opportunistic scavenging and voluntary idle moods wait until the
-- leader has stood still (no movement input, no position change) for
-- followSettleMs, plus a stable per-companion share of followSettleStaggerMs
-- so a group does not break formation in one beat.
local leaderStillness = setmetatable({}, { __mode = "k" })

local function leaderSettled(actor, player, current)
    if player == nil or current == nil then return false end
    local utility = U()
    local record = leaderStillness[player]
    if not record then
        record = {}
        leaderStillness[player] = record
    end
    local x, y, z = utility.position(player)
    local moving, movingOk = utility.call(player, "isMoving")
    local shifted = x ~= nil and record.x ~= nil
        and ((x - record.x) * (x - record.x) + (y - record.y) * (y - record.y) > 0.04
            or math.floor(z or 0) ~= math.floor(record.z or 0))
    if x == nil or (movingOk and moving == true) or shifted then
        record.since = nil
    elseif record.since == nil then
        record.since = current
    end
    record.x, record.y, record.z = x, y, z
    if record.since == nil then return false end
    local settle = utility.config("followSettleMs")
    local stagger = math.floor(math.max(0, utility.config("followSettleStaggerMs")))
    if stagger > 0 then
        settle = settle + math.abs(tonumber(utility.stableHash(
            tostring(utility.idOf(actor)) .. ":follow-settle")) or 0) % stagger
    end
    return current - record.since >= settle
end

-- True for a short window after this companion's combat pass found no target
-- it may engage (every visible zombie out of reach or not credible for the
-- doctrine).
local function combatRecentlyTargetless(actor, current)
    local combat = SC.Combat
    if type(combat) ~= "table" or type(combat.peek) ~= "function" or current == nil then
        return false
    end
    local ok, record = pcall(combat.peek, actor)
    local at = ok and type(record) == "table" and tonumber(record.noCredibleAt) or nil
    return at ~= nil and current >= at
        and current - at < (U().config("combatNoTargetFollowMs"))
end

-- Every threat in view is one combat just judged it may not engage, and
-- nothing is close, attacking, human or surrounding (SCCombat owns this).
local function onlyUnreachableThreats(actor, snapshot, current)
    local combat = SC.Combat
    if type(combat) ~= "table" or type(combat.onlyUnreachableThreats) ~= "function" then
        return false
    end
    local ok, result = pcall(combat.onlyUnreachableThreats, actor, snapshot, current)
    return ok and result == true
end

local function adjustedDecisionScore(actor, snapshot, commands, kind, score, emergency, detail)
    if emergency ~= true then
        if SC.Personality and type(SC.Personality.adjustDecision) == "function" then
            score = score + SC.Personality.adjustDecision(commands.personalityProfile,
                { kind = kind, score = score }, {
                    rescue = type(detail) == "table" and detail.rescue == true,
                    indoors = type(snapshot) == "table" and snapshot.indoors == true,
                })
        end
        if SC.Objectives and type(SC.Objectives.decisionBonus) == "function" then
            score = score + SC.Objectives.decisionBonus(commands.objectives, kind)
        end
        if SC.Autonomy and type(SC.Autonomy.decisionBonus) == "function" then
            score = score + SC.Autonomy.decisionBonus(actor, kind)
        end
    end
    return score
end

-- Candidate selection and active-action preemption must agree: a distant
-- Bandit outside this doctrine's engagement rules cannot restart treatment.
local function humanThreatUrgent(snapshot, commands, actor, player)
    local threat = type(snapshot) == "table" and snapshot.humanThreat or nil
    if not threat then return false end
    local adapter = threat.external == "project_alife" and SC.ALifeAdapter
        or threat.external == "bandits2" and SC.BanditsAdapter
    if not adapter then return true end
    commands = type(commands) == "table" and commands or {}
    local doctrine = commands.combatDoctrine
        or (commands.combatMode == "aggressive" and "weapons_free")
        or (commands.combatMode == "passive" and "stealth") or "close_defense"
    if doctrine == "weapons_free" then return threat.visible == true end
    actor = actor or snapshot.actor
    player = player or (type(snapshot.player) == "table" and snapshot.player.actor or nil)
    local distanceSq = tonumber(threat.distanceSq)
    local distance = actor and threat.actor and U().distance(actor, threat.actor)
        or tonumber(threat.distance)
        or (distanceSq and math.sqrt(math.max(0, distanceSq)))
        or math.huge
    if distance <= 6 then return true end
    return adapter ~= nil and type(adapter.isAttacking) == "function"
        and (actor ~= nil and adapter.isAttacking(threat.actor, actor)
            or commands.recruited == true and player ~= nil
                and adapter.isAttacking(threat.actor, player)) == true
end

local function needsDecisionScore(needs, active)
    needs = type(needs) == "table" and needs or {}
    -- Keep an admitted camp meal ahead of chores between bites until it ends.
    -- Otherwise radio work wins selection and immediately yields to it again.
    local mealPressure = needs.mealInProgress and (U().config("needsHungerThreshold")) or 0
    local pressure = math.max(needs.hunger or 0, needs.thirst or 0, mealPressure)
    local score = (active or needs.active) and PRIORITY.needs_active
        or (PRIORITY.needs_base + pressure * PRIORITY.needs_pressure_weight)
    if needs.peeDue then
        score = math.max(score, needs.peeOverdue and PRIORITY.needs_pee_overdue or PRIORITY.needs_pee_due)
    end
    if needs.tinReturnDue then score = math.max(score, PRIORITY.needs_tool_return) end
    return score
end

local function raidDefersRoutineNeeds(actor, commands, needs)
    if commands.recruited or type(needs) ~= "table" or needs.emergency == true
        or needs.peeOverdue == true then return false end
    local party, factions = SC.BanditRaidParty, SC.Factions
    if not party or not party.intentFor or not factions or not factions.affiliation then return false end
    local affiliation = factions.affiliation(actor)
    return affiliation ~= nil and party.intentFor(affiliation.group, affiliation.member) ~= nil
end

local function withdrawingToPlayerVehicle(actor, player, commands, snapshot, assessment, needs)
    if not player or commands.recruited ~= true or commands.rideWithPlayer == false
        or commands.expeditionMember or commands.temporaryStay or commands.followCarSqlId
        or (commands.order ~= "follow" and commands.order ~= "regroup") then return false end
    local vehicle, playerKnown = U().call(player,"getVehicle")
    local ownVehicle, actorKnown = U().call(actor,"getVehicle")
    if not playerKnown or not vehicle or not actorKnown or ownVehicle then return false end
    if (tonumber(snapshot.immediateCount) or #(snapshot.immediateAttackers or {})) > 0
        or snapshot.encircled == true or assessment.downed or assessment.critical
        or (tonumber(assessment.bleedingCount) or 0) > 0
        or needs and needs.emergency then return false end
    -- A distant shooter or zombie behind glass must not turn departure into
    -- another pursuit. Keep contact defence when a human is within striking range.
    local human = snapshot.humanThreat
    if human and human.visible ~= false then
        local distanceSq=tonumber(human.distanceSq)
        local distance = human.actor and U().distance(actor,human.actor)
            or tonumber(human.distance)
            or distanceSq and math.sqrt(math.max(0,distanceSq)) or math.huge
        if distance <= 2.5 then return false end
    end
    -- Withdrawing replaces combat only when boarding can actually begin.
    -- Full, moving or distant cars must leave normal threat handling available.
    local V=SC.Vehicle
    if not V or type(V.isStationary)~="function" or type(V.assignmentFor)~="function"
        or not U().sameFloor(actor,vehicle) or U().distance(actor,vehicle)>12 then return false end
    local okay,stationary=pcall(V.isStationary,vehicle)
    if not okay or stationary~=true then return false end
    local assigned,seat=pcall(V.assignmentFor,actor,vehicle,player)
    return assigned and type(seat)=="table" and seat.seat~=nil
end

local nonMedicalSurvivalNeedsImmediateControl

local function stayScavengeHabit(actor, commands, snapshot, state, current)
    if not SC.Habits or type(SC.Habits.candidate) ~= "function" then return nil end
    local serial = tonumber(commands.commandSerial) or 0
    if state.stayHabitSerial ~= serial
        or U().isDue(actor, "decision_stay_habit", U().config("downtimeIntervalMs"), current) then
        local habit = SC.Habits.candidate(actor, commands, snapshot, current)
        state.stayHabitSerial = serial
        state.stayHabitKind = habit and habit.kind or nil
    end
    return state.stayHabitKind
end

local EMPTY_CARE = {}

local function isCandidateLeaderSettled(context)
    if context.settled == nil then
        context.settled = leaderSettled(context.actor, context.player, context.current)
    end
    return context.settled
end

local function addCandidate(context, kind, score, emergency, detail)
    local entry = DECISION_KINDS[kind]
    if not entry and KindRegistration.dropMissing(kind) then return end
    local candidates = context.candidates
    score = adjustedDecisionScore(context.actor, context.snapshot, context.commands, kind, score, emergency, detail)
    -- Stable decision identity (review 2.4): `kind` is the category used for
    -- interrupt/cancel policy; `key` distinguishes candidates that share a kind
    -- but are different decisions (e.g. self- vs rescue-medicine, or rescuing
    -- different subjects), so hysteresis and fallback act on the exact decision.
    local mode = type(detail) == "table" and detail.mode or nil
    local targetId = type(detail) == "table" and detail.targetId or nil
    local key = kind
    if mode ~= nil then key = key .. ":" .. tostring(mode) end
    if targetId ~= nil then key = key .. ":" .. tostring(targetId) end
    candidates[#candidates + 1] = {
        kind = kind,
        key = key,
        score = score,
        emergency = emergency == true,
        safetyTier = safetyTierFor(kind, emergency, detail, entry),
        detail = detail,
    }
    candidates[#candidates].safetyRank = safetyRank[candidates[#candidates].safetyTier]
    if kind == "downtime" then context.downtimeAdded = true end
end

-- Feature files register named offer functions. The original feature API
-- remains responsible for deciding whether its work is available.
local Offers = {}

function Offers.registeredCandidate(context, provider)
    local providers = SC.DecisionCandidateOffers
    local offer = providers and providers[provider.module]
    if not offer then return end
    local kind, score, detail = offer(context, provider.scores, provider.scoreField, isCandidateLeaderSettled)
    if kind then addCandidate(context, kind, score, false, detail) end
end

function Offers.expeditionCandidates(context, provider)
    if not context.recruitedOffers then return end
    local module = SC[provider.module]
    local offer = module and module[provider.method]
    if type(offer) ~= "function" or context.threatCount ~= 0
        or context.bleeding or context.humanThreat ~= nil then return end
    local candidates = offer(context)
    if candidates then
        for _, candidate in ipairs(candidates) do
            addCandidate(context, candidate.kind, provider.scores[candidate.kind], false, candidate.detail)
        end
    end
end

local CANDIDATE_PROVIDERS = {
    conversation = {
        run = Offers.registeredCandidate,
        module = "Positioning",
        scores = { conversation = PRIORITY.conversation },
    },
    infection_crisis = {
        run = Offers.registeredCandidate,
        module = "InfectionCrisis",
        scoreField = { infection_crisis = "priority" },
    },
    water_refill = {
        run = Offers.registeredCandidate,
        module = "Needs",
        scores = { water_refill = PRIORITY.water_refill },
    },
    expedition_delivery = {
        run = Offers.registeredCandidate,
        module = "ExpeditionIntegration",
        scores = { expedition_delivery = PRIORITY.expedition_delivery },
    },
    field_work = {
        run = Offers.registeredCandidate,
        module = "FieldWork",
        scores = { field_work = PRIORITY.field_work },
    },
    base_alert = {
        run = Offers.registeredCandidate,
        module = "BaseAlert",
        scoreField = { base_alert = "score" },
    },
    base_work = {
        run = Offers.registeredCandidate,
        module = "BaseWork",
        scores = {
            base_work = {
                settlement = PRIORITY.base_work_settlement,
                assigned = PRIORITY.base_work_assigned,
                routine = PRIORITY.base_work_routine,
            },
        },
    },
    force_tool_return = {
        run = Offers.registeredCandidate,
        module = "ForceEntry",
        scores = { force_tool_return = PRIORITY.force_tool_return },
    },
    expedition = {
        run = Offers.expeditionCandidates,
        module = "Expedition",
        method = "decisionCandidates",
        scores = {
            expedition_force_entry = PRIORITY.expedition_force_entry,
            expedition_fuel = PRIORITY.expedition_fuel,
            expedition_trap_line = PRIORITY.expedition_trap_line,
            expedition_forage = PRIORITY.expedition_forage,
            departure_preparation = PRIORITY.departure_preparation,
            wood_preparation = PRIORITY.wood_preparation,
            wood = PRIORITY.wood,
            fishing_preparation = PRIORITY.fishing_preparation,
            fishing = PRIORITY.fishing,
        },
    },
}

function Offers.medical(context)
    local actor, player, snapshot = context.actor, context.player, context.snapshot
    local commands, assessment = context.commands, context.assessment
    local needs, current = context.needs, context.current
    -- Untreated bleeding: no chores until the wound is dressed.
    local bleeding = (tonumber(assessment.bleedingCount) or 0) > 0
    local selfMedicalNeed = actionableMedical(actor, assessment, true)
    local selfCareBlocked = selfMedicalNeed and SC.Medical
        and type(SC.Medical.selfCareBlocker) == "function"
        and SC.Medical.selfCareBlocker(actor) or nil
    local receivingCare = SC.Medical and type(SC.Medical.isReceivingCare) == "function"
        and SC.Medical.isReceivingCare(actor, current)
    local visitingCare = false
    if not receivingCare and SC.MedicalVisits and type(SC.MedicalVisits.isPatientHeld) == "function" then
        local okay, held = pcall(SC.MedicalVisits.isPatientHeld, actor,
            { snapshot = snapshot }, assessment, current)
        visitingCare = okay and held == true
    end
    if not receivingCare and not visitingCare and SC.Medical
        and type(SC.Medical.isCompanionCareHeld)=="function" then
        local okay,held=pcall(SC.Medical.isCompanionCareHeld,actor,
            {snapshot=snapshot},assessment,current)
        visitingCare=okay and held==true
    end
    if receivingCare or visitingCare then
        -- Visiting holds validate current danger and their exact owner; player
        -- care keeps its separate existing hold and cancellation semantics.
        addCandidate(context, "medical", PRIORITY.medical_receiving_care, true, { mode = "receiving_care" })
    end
    if selfMedicalNeed and (assessment.downed == true or selfCareBlocked == nil)
        and (assessment.needsSplint ~= true
            or (tonumber(assessment.bleedingCount) or 0) > 0
            or assessment.critical and assessment.needsBandageChange
            or SC.Medical and SC.Medical.hasSplint
                and SC.Medical.hasSplint(actor))
        and (not SC.Medical or type(SC.Medical.canTreatNow) ~= "function"
            or SC.Medical.canTreatNow(actor, snapshot)) then
        if assessment.downed or (assessment.health > 0
            and assessment.health <= (U().config("downedHealth"))) then
            addCandidate(context, "medical", PRIORITY.medical_self_downed, true)
        else
            local selfScore = PRIORITY.medical_self_base
                + (assessment.bleedingCount or 0) * PRIORITY.medical_self_per_bleed
            -- The critical combat floor kept a bleeding fellow swinging, with
            -- no zombie close, until the wound killed it.
            if assessment.critical and (tonumber(assessment.bleedingCount) or 0) > 0 then
                selfScore = math.max(selfScore, PRIORITY.medical_self_critical_bleed)
            end
            addCandidate(context, "medical", selfScore, (tonumber(assessment.bleedingCount) or 0) > 0)
        end
    end
    -- A bleeding companion that cannot dress the wound itself stays with the
    -- leader and asks for a bandage. When self-care fails the decision falls
    -- back to this instead of scavenging or washing while it bleeds out.
    if bleeding and commands.recruited and player
        and selfCareBlocked ~= nil
        and selfCareBlocked ~= "patient_already_treated" then
        addCandidate(context, "follow", PRIORITY.follow_seek_care, false, { mode = "seek_care" })
    end
    local care = type(commands.care) == "table" and commands.care or EMPTY_CARE
    local avoidsPlayer = (tonumber(care.playerStrikes) or 0) >= 2
        or care.playerCeasefire == true or care.playerHostile == true
    -- The same independent pressure that preempts an active medical approach
    -- (holdOwnedActivityOrPacing) holds back a new rescue walk; offering it
    -- anyway restarted and cancelled the approach on every beat.
    if (snapshot.immediateCount or 0) == 0
        and not nonMedicalSurvivalNeedsImmediateControl(snapshot, needs, commands, actor, player)
        and (not SC.Medical or type(SC.Medical.canRescueNow) ~= "function"
            or SC.Medical.canRescueNow(actor, snapshot)) then
        local rescue, rescueTarget = rescueNeed(actor, player, snapshot, avoidsPlayer)
        if rescue > 0 then
            -- Rescue medicine is a distinct decision identity from self-medicine (and
            -- from rescuing a different subject): carry the mode/target so hysteresis
            -- and fallback treat "patch myself", "patch the player" and "patch ally X"
            -- as separate candidates that can fall back to one another (review 2.4).
            addCandidate(context, "medical", PRIORITY.medical_rescue_base + rescue, rescue >= 40, {
                rescue = true,
                mode = "rescue",
                targetId = rescueTarget and U().idOf(rescueTarget) or nil,
            })
        end
    end
    context.bleeding, context.selfMedicalNeed, context.care = bleeding, selfMedicalNeed, care
end

local function readOfferConditions(context)
    local actor, player, snapshot = context.actor, context.player, context.snapshot
    local commands, assessment = context.commands, context.assessment
    local needs, current = context.needs, context.current
    local threatCount = snapshot.threatCount or #(snapshot.threats or {})
    local immediate = snapshot.immediateCount or #(snapshot.immediateAttackers or {})
    local boarding = withdrawingToPlayerVehicle(actor,player,commands,snapshot,assessment,needs)
    local routineNeeds=not SC.Needs or type(SC.Needs.routineAllowed)~="function"
        or SC.Needs.routineAllowed(actor,player,commands,current)
    context.threatCount, context.immediate = threatCount, immediate
    context.boarding, context.routineNeeds = boarding, routineNeeds
end

function Offers.playerAvoidance(context)
    local actor, player, snapshot = context.actor, context.player, context.snapshot
    local commands, care = context.commands, context.care
    local threatCount, immediate = context.threatCount, context.immediate
    -- After a second player hit, give the companion room even if its current
    -- order is to work or stay. Immediate danger and urgent care still win.
    if commands.recruited and player and (tonumber(care.playerStrikes) or 0) >= 2
        and care.playerHostile ~= true and threatCount == 0 and immediate == 0
        and (snapshot.humanThreat == nil)
        and U().sameFloor(actor, player) and U().distance(actor, player) < 7 then
        addCandidate(context, "retreat", PRIORITY.retreat_player_avoid, true, { mode = "player_avoid" })
    end
end

function Offers.quietCare(context)
    local actor, player, snapshot = context.actor, context.player, context.snapshot
    local commands, assessment = context.commands, context.assessment
    local bleeding, threatCount, immediate = context.bleeding, context.threatCount, context.immediate
    -- Quiet-time wound care: dress a wound that stopped bleeding before anyone
    -- covered it, or change a soiled dressing, once nothing is around and a
    -- follower's leader has stopped. Offered only when there is something to
    -- dress it with, so a companion without supplies never stands waiting.
    local careDue = (tonumber(assessment.openWounds) or 0) > 0
        or (tonumber(assessment.dirtyBandages) or 0) > 0
        or assessment.needsMaintenance == true
        or assessment.needsProcedure == true
        or SC.Medical and type(SC.Medical.careNeed) == "function"
            and SC.Medical.careNeed(actor, assessment) ~= nil
    local quietCare = SC.Medical and (SC.Medical.quietCareAvailable or SC.Medical.canReplaceDirtyBandage)
    if careDue and not bleeding and threatCount == 0 and immediate == 0
        and snapshot.humanThreat == nil
        and (commands.order ~= "follow" or isCandidateLeaderSettled(context))
        and type(quietCare) == "function" then
        local available=quietCare(actor,assessment)==true
        if not available and type(SC.Medical.preferredStitchHelper)=="function" then
            available=SC.Medical.preferredStitchHelper(actor,snapshot,player,assessment)~=nil
        end
        if available then addCandidate(context, "medical", PRIORITY.medical_wound_care, false, { mode = "wound_care" }) end
    end
end

function Offers.needs(context)
    local actor, commands, needs = context.actor, context.commands, context.needs
    local threatCount, routineNeeds = context.threatCount, context.routineNeeds
    if type(needs) == "table" and (needs.active or needs.hungry or needs.thirsty
        or needs.peeDue or needs.tinReturnDue)
        and threatCount == 0
        and (routineNeeds or needs.active or needs.emergency or needs.peeDue)
        and not raidDefersRoutineNeeds(actor, commands, needs) then
        addCandidate(context, "needs", needsDecisionScore(needs), needs.emergency)
    end
end

function Offers.combat(context)
    local actor, player, snapshot = context.actor, context.player, context.snapshot
    local commands, assessment, current = context.commands, context.assessment, context.current
    local threatCount, immediate = context.threatCount, context.immediate
    local boarding, candidates = context.boarding, context.candidates
    local humanThreat = type(snapshot) == "table" and snapshot.humanThreat or nil
    context.humanThreat = humanThreat
    if (threatCount > 0 or humanThreat) and not boarding then
        local humanUrgent = humanThreat and humanThreat.visible == true
        local externalHuman = humanThreat and (humanThreat.external == "bandits2"
            or humanThreat.external == "project_alife" and SC.ALifeAdapter)
        if externalHuman then
            humanUrgent = humanThreatUrgent(snapshot, commands, actor, player)
        end
        -- Nothing is attacking the companion, close to it, or attacking the
        -- player. Every rule below that relaxes combat requires this.
        local noCloseDanger = immediate == 0
            and (tonumber(snapshot.closeThreatCount) or 0) == 0
            and (tonumber(snapshot.player and snapshot.player.immediateThreats) or 0) == 0
        -- An urgent visible contact can use the human combat lane while the
        -- only zombies in sight are distant. Close danger keeps the zombie lane.
        local preferHuman = humanThreat and (threatCount == 0
            or externalHuman and humanThreat.visible == true and humanUrgent
                and noCloseDanger and snapshot.encircled ~= true)
        local combatScore = PRIORITY.combat_base + immediate * PRIORITY.combat_per_attacker
            + Decision._engagementPressure(snapshot) * PRIORITY.combat_pressure_weight
        local doctrine = commands.combatDoctrine
            or (commands.combatMode == "aggressive" and "weapons_free")
            or (commands.combatMode == "passive" and "stealth")
            or "close_defense"
        local drawAlert = doctrine == "close_defense" and noCloseDanger
            and SC.Combat and SC.Combat.alertWeaponContact
            and SC.Combat.alertWeaponContact(actor, snapshot)
        if doctrine == "weapons_free" then combatScore = combatScore + PRIORITY.combat_weapons_free_bonus end
        if doctrine == "stealth" and immediate == 0
            and (snapshot.player and snapshot.player.danger or 0) == 0 then
            combatScore = PRIORITY.combat_stealth_quiet
        elseif doctrine == "close_defense" and noCloseDanger and not drawAlert then
            combatScore = PRIORITY.combat_close_defense_quiet
        end
        if preferHuman then
            combatScore = humanThreat.visible == true and PRIORITY.combat_human_visible
                or PRIORITY.combat_human_out_of_sight
            if externalHuman and doctrine ~= "weapons_free" then
                if not humanUrgent then combatScore = PRIORITY.combat_external_human_not_urgent end
            end
        end
        -- Critical health still makes real danger urgent, even when there is no
        -- wound medicine can treat. Combat retains its health-aware retreat logic.
        if assessment.critical then combatScore = math.max(combatScore, PRIORITY.combat_critical_floor) end
        -- A follower whose last combat pass found nothing it may engage keeps
        -- moving with its leader, and a companion with its own task (stay,
        -- guard, base duty, work) carries on with it. Combat re-checks on a
        -- short cadence, and anything close, immediate or human wins at once.
        local ownTask = ownTaskOrders[commands.order] == true
        if commands.recruited
            and (commands.order == "follow" or commands.order == "regroup" or ownTask)
            and noCloseDanger and not drawAlert and not humanThreat and snapshot.encircled ~= true
            and not assessment.critical
            and combatRecentlyTargetless(actor, current) then
            combatScore = math.min(combatScore, ownTask and PRIORITY.combat_targetless_own_task_cap
                or PRIORITY.combat_targetless_follow_cap)
        end
        addCandidate(context, "combat", combatScore,
            assessment.critical or immediate > 0 or snapshot.encircled
                or humanUrgent,
            preferHuman and {
                mode = "human_hostile",
                targetId = humanThreat.id,
                humanThreat = humanThreat,
            } or nil)
        -- Critical health alone made this an emergency: nothing is close,
        -- attacking, human or surrounding the companion.
        local added = candidates[#candidates]
        if added and added.kind == "combat" then
            added.criticalOnly = assessment.critical == true and noCloseDanger
                and snapshot.encircled ~= true
                and not (humanThreat and humanThreat.visible == true)
        end
    end
end

function Offers.autonomy(context)
    local actor, player, commands = context.actor, context.player, context.commands
    local snapshot, needs = context.snapshot, context.needs
    local current, bleeding = context.current, context.bleeding
    if commands.recruited and commands.temporaryStay ~= true
        and SC.Autonomy and type(SC.Autonomy.intentFor) == "function" then
        local okay, intent = pcall(SC.Autonomy.intentFor, actor, player, snapshot, commands, needs)
        -- A follower's voluntary idle moments (joy, restless or supply idles,
        -- ordinary rituals) also wait for the leader to settle. Episodes, grief
        -- and urgent ritual recovery are never held back.
        local voluntary = okay and type(intent) == "table"
            and (intent.kind == "joy_response" or intent.kind == "purposeful_idle"
                or (intent.kind == "ritual" and (tonumber(intent.priority) or 0) < 84))
        if okay and type(intent) == "table" and tonumber(intent.priority)
            and not (voluntary and bleeding)
            and not (voluntary and commands.expeditionMoving)
            and not (voluntary and commands.order == "follow"
                and not isCandidateLeaderSettled(context)) then
            addCandidate(context, intent.kind, tonumber(intent.priority), false, intent)
        end
    end
end

function Offers.logistics(context)
    local actor, player, commands = context.actor, context.player, context.commands
    local snapshot, threatCount, immediate = context.snapshot, context.threatCount, context.immediate
    local humanThreat, bleeding = context.humanThreat, context.bleeding
    local factionIntent
    if not commands.recruited and SC.FactionBehavior
        and type(SC.FactionBehavior.intentFor) == "function" then
        local ok, value = pcall(SC.FactionBehavior.intentFor, actor, player, snapshot)
        if ok and type(value) == "table" and tonumber(value.priority) then
            factionIntent = value
        end
    end

    local campDeposit = commands.order == "base_duty" and SC.Logistics
        and SC.Logistics.ownsCampDeposit and SC.Logistics.ownsCampDeposit(actor)

    -- A resident's carried planks and nails are household construction stock.
    -- Generic companion logistics sees that weight as overload and otherwise
    -- preempts the faction policy forever, repeatedly trying to pack/deposit the
    -- exact materials the resident needs for barricade jobs.
    if threatCount == 0 and immediate == 0 and humanThreat == nil
        and factionIntent == nil and not bleeding
        and commands.temporaryStay ~= true and commands.expeditionMember ~= true
        and campDeposit then
        addCandidate(context, "logistics", PRIORITY.logistics_camp_deposit, false)
    elseif threatCount == 0 and factionIntent == nil and not bleeding
        and commands.expeditionMember ~= true
        and SC.Logistics and type(SC.Logistics.status) == "function" then
        local ok, load = pcall(SC.Logistics.status, actor)
        -- Bag, clothing and packing chores wait for a following leader to
        -- settle, like idle work; being overloaded does not.
        -- Routine shelving under the Strength limit is upkeep, like a water
        -- refill: it never walks a Stay or Guard companion off its post, never
        -- starts for an expedition member, whose mission owns them, and never
        -- takes a worker off a work order, which scores below it (a barricade
        -- worker shelved logs and pasta for minutes with its job in hand).
        -- A direct order (Move Here, Check Room, Interact) scores below all of
        -- it, so every trip to storage and every chore waits: a companion sent
        -- somewhere shelved item by item, or stocked a medic's kit, until the
        -- order's time ran out (found by the API test bench, 0.27.465 and
        -- 0.27.477).
        -- An expedition owns its cargo and route, including when overweight.
        -- Home unloading/loan returns resume after the mission releases them.
        local order = commands.order
        local direct = order == "move_to" or order == "check_room" or order == "interact"
        local routine, urgent = false, false
        if ok and type(load) == "table" then
            routine = type(load.surplus) == "table" and load.surplus.shelveOnly == true
            urgent = load.overloaded or load.fieldReturnCleanup == true or load.fieldReturnCargo == true
                or load.giftPending == true or load.weaponReady == true
        end
        local waits = commands.recruited and not urgent
            and (direct or routine and (order == "stay" or order == "guard" or order == "work"))
        if ok and load and load.shouldManage and commands.temporaryStay ~= true
            and not waits
            and (urgent
            or not (commands.recruited and commands.order == "follow")
            or isCandidateLeaderSettled(context)) then
            -- Overload beats routine follow/work, but never urgent medicine,
            -- needs, retreat, or combat survival.
            addCandidate(context, "logistics", load.fieldReturnCleanup and PRIORITY.logistics_field_return_cleanup
                or load.fieldReturnCargo and PRIORITY.logistics_field_return_cargo
                or load.overloaded and PRIORITY.logistics_overloaded
                or (load.giftPending or load.weaponReady) and PRIORITY.logistics_gift_or_weapon
                or PRIORITY.logistics_routine, false, load)
        end
    end
    context.factionIntent, context.campDeposit = factionIntent, campDeposit
end

function Offers.faction(context)
    local factionIntent = context.factionIntent
    if factionIntent then
        addCandidate(context, "faction", tonumber(factionIntent.priority),
            factionIntent.mode == "hostile" or factionIntent.mode == "bandit_human"
                or factionIntent.mode == "bandit_night_defend"
                or factionIntent.mode == "pyromaniac_stay",
            factionIntent)
    end
end

function Offers.encounter(context)
    local actor, snapshot, state, current = context.actor, context.snapshot, context.state, context.current
    local commands, threatCount = context.commands, context.threatCount
    if context.factionIntent then
        -- Faction residents use their territorial policy and can never fall
        -- through to the generic recruitable encounter state.
    elseif not commands.recruited then
        local priority = threatCount > 0 and PRIORITY.encounter_with_threat or PRIORITY.encounter_quiet
        -- A robber in an add-on's standoff parleys and fights at the
        -- priority of LF's own camp bandits while no walkers are near.
        if threatCount == 0 and SC.AddonStandoff and SC.AddonStandoff.pressing(actor) then
            priority = PRIORITY.encounter_standoff
        end
        addCandidate(context, "encounter", priority, threatCount > 0)
    else
        context.recruitedOffers = true
        context.alert = threatCount == 0 and recentSharedAlert(actor, snapshot, state, current) or nil
    end
end

function Offers.sharedAlert(context)
    local actor, alert = context.actor, context.alert
    if alert then
        local closeRadius = U().config("sharedAlertCloseRadius")
        local distanceSq = tonumber(alert.distanceSq) or U().distanceSq(actor, alert)
        addCandidate(context, "alert", distanceSq <= closeRadius * closeRadius and PRIORITY.alert_close or PRIORITY.alert_distant,
            false, alert)
    end
end

function Offers.order(context)
    if not context.recruitedOffers then return end
    local actor, player, snapshot = context.actor, context.player, context.snapshot
    local commands, state, current = context.commands, context.state, context.current
    local threatCount, immediate = context.threatCount, context.immediate
    local humanThreat, boarding = context.humanThreat, context.boarding
    local bleeding, selfMedicalNeed = context.bleeding, context.selfMedicalNeed
    -- Retreat runs from something; with nothing in view the order
    -- regroups on the leader instead of freezing without a direction.
    local retreatFrom = threatCount > 0 or immediate > 0 or humanThreat ~= nil
    if boarding then
        addCandidate(context, "follow", PRIORITY.follow_board_vehicle, false, {mode="board_vehicle"})
    elseif commands.order == "retreat" and retreatFrom then
        addCandidate(context, "retreat", PRIORITY.retreat_order, true)
    elseif commands.order == "retreat" or commands.order == "regroup" then
        addCandidate(context, "follow", PRIORITY.follow_regroup, false)
    elseif commands.order == "follow" then
        local close = player and U().distance(actor, player)
            <= math.max(3, (commands.followDistance or 3) + 1.5)
        local passengerReading = threatCount == 0 and not bleeding
            and SC.Downtime and type(SC.Downtime.canReadOnTrip) == "function"
            and SC.Downtime.canReadOnTrip(actor, player)
        -- Indoor downtime only once the leader has settled: a follower
        -- still stepping into its slot keeps formation.
        if passengerReading then
            addCandidate(context, "downtime", PRIORITY.downtime_passenger_reading, false)
            addCandidate(context, "follow", PRIORITY.follow_during_passenger_reading, false)
        elseif commands.expeditionMoving then
            addCandidate(context, "follow", PRIORITY.follow_expedition_moving, false)
        elseif close and not bleeding and not selfMedicalNeed and snapshot.indoors ~= true
            and SC.Habits and SC.Habits.canPauseInField(actor, snapshot, current)
            and isCandidateLeaderSettled(context) then
            -- A confirmed post-fight break can precede an idle loot survey.
            -- Exact loot work still has a higher score and keeps its lease.
            addCandidate(context, "downtime", PRIORITY.downtime_follow_smoke_break, false, { desiredKind = "smoke_break" })
            addCandidate(context, "follow", PRIORITY.follow_during_smoke_break, false)
        elseif close and snapshot.indoors == true and not bleeding
            and isCandidateLeaderSettled(context) then
            addCandidate(context, "downtime", PRIORITY.downtime_follow_indoors, false)
            addCandidate(context, "follow", PRIORITY.follow_during_indoor_downtime, false)
        else
            addCandidate(context, "follow", PRIORITY.follow_routine, false)
        end
    elseif commands.order == "stay" or commands.order == "guard" then
        local post = SC.GuardPost and SC.GuardPost.forActor(actor, state, commands, current)
        local anchor = type(commands.anchor) == "table" and U().loadedSquare(commands.anchor) or nil
        local allowed = commands.order == "guard" and (U().config("guardRadius")) or 0.7
        local outside = anchor and U().squareOf(actor) ~= anchor
            and U().distance(actor, anchor) > allowed
        local patrolDue = commands.order == "guard" and not post and (
            state.guardPatrolTarget ~= nil or current >= (state.guardPatrolDue or 0))
        local combat = SC.Combat and SC.Combat.peek and SC.Combat.peek(actor)
        local stairReset = combat and combat.stairShoves and combat.stairShoves.count >= 2
            and current - (combat.stairShoves.at or 0) <= 20000
            or state.stairReset
        if commands.handoverShelter or post or stairReset or #(snapshot.stairIncoming or {}) > 0 or outside or patrolDue then
            addCandidate(context, "tactical", PRIORITY.tactical_hold_post, false)
        end
        if not post and not commands.handoverShelter and not bleeding and not commands.expeditionMoving
            and #(snapshot.stairIncoming or {}) == 0 then
            if commands.order == "stay" and commands.scavenge then
                context.stayMayRest, context.stayAtAnchor = true, not outside
            else
                addCandidate(context, "downtime", PRIORITY.downtime_hold_post, false)
            end
        end
    elseif commands.order == "move_to" or commands.order == "check_room"
        or commands.order == "interact" or commands.order == "work" then
        addCandidate(context, "tactical", commands.order == "work" and PRIORITY.tactical_work_order or PRIORITY.tactical_direct_order,
            false)
    elseif commands.order == "base_duty" then
        context.campDuty = true
    end
end

function Offers.currentAddonOrder(commands)
    local intent = commands.addonIntent
    return intent and intent.order == commands.order and intent.serial == commands.commandSerial
end

function Offers.scavenge(context)
    if not context.recruitedOffers or Offers.currentAddonOrder(context.commands) then return end
    local actor, player, commands = context.actor, context.player, context.commands
    local snapshot, state, current = context.snapshot, context.state, context.current
    local threatCount, immediate, humanThreat = context.threatCount, context.immediate, context.humanThreat
    local bleeding, selfMedicalNeed = context.bleeding, context.selfMedicalNeed
    -- A companion with its own task (an expedition leader searching its
    -- site) keeps looting while combat has just judged every zombie in
    -- view out of reach. Encounter still refuses under attack or pressure.
    local lootBesideUnreachable = ownTaskOrders[commands.order] == true
        and onlyUnreachableThreats(actor, snapshot, current)
    -- Follow may fail briefly while a car or wall is being routed around.
    -- Do not turn that movement failure into a new scavenging excursion.
    -- Existing transfers retain their supervised commit/rollback ownership
    -- above; new opportunistic searches require a close, settled leader.
    local followLootAllowed = commands.order ~= "follow" or player
        and U().sameFloor(actor, player)
        and U().distance(actor, player) <= math.max(3,
            (tonumber(commands.followDistance) or 3) + 1.5)
        and isCandidateLeaderSettled(context)
    if commands.scavenge and followLootAllowed
        and (threatCount == 0 or lootBesideUnreachable)
        and not bleeding
        and commands.order ~= "regroup"
        and commands.order ~= "retreat" then
        local scavengeScore = PRIORITY.scavenge_survey
        local ongoing, stayHabit
        if SC.Encounter and type(SC.Encounter.peek) == "function" then
            local ok, value = pcall(SC.Encounter.peek, actor)
            if ok and type(value) == "table" then ongoing = value end
        end
        if context.stayAtAnchor and not commands.temporaryStay and not selfMedicalNeed
            and threatCount == 0 and immediate == 0 and humanThreat == nil
            and not commands.scavengeMissionId and not commands.scavengeSite
            and not commands.scavengeRequestedCategory and not (ongoing and ongoing.task) then
            -- A routine survey holds no exact loot target. It can wait while a
            -- ready habit settles. Scored transactions keep their existing lead.
            stayHabit = stayScavengeHabit(actor, commands, snapshot, state, current)
            context.stayHabit = stayHabit
        end
        if ongoing and (ongoing.task or not stayHabit and (ongoing.selectionJob or ongoing.containerSearch)) then
            scavengeScore = PRIORITY.scavenge_retained_search
        elseif commands.order == "follow" and player then
            local close = U().distance(actor, player)
                <= math.max(3, (commands.followDistance or 3) + 1.5)
            if close and isCandidateLeaderSettled(context) then
                -- Opportunistic looting beats a no-op formation hold once the
                -- leader has settled, but never pulls a follower off a moving
                -- or just-stopped leader.
                scavengeScore = PRIORITY.scavenge_follow_settled
            end
        elseif commands.order == "stay" or commands.order == "guard" then
            scavengeScore = PRIORITY.scavenge_stay_or_guard
        end
        addCandidate(context, "scavenge", scavengeScore, false)
    end
end

function Offers.downtime(context)
    if not context.recruitedOffers or Offers.currentAddonOrder(context.commands) then return end
    local commands, snapshot = context.commands, context.snapshot
    local threatCount, bleeding = context.threatCount, context.bleeding
    local stayMayRest, stayHabit = context.stayMayRest, context.stayHabit
    if stayMayRest then
        addCandidate(context, "downtime", stayHabit and PRIORITY.downtime_stay_habit or PRIORITY.downtime_stay_without_habit, false,
            stayHabit and { desiredKind = stayHabit, stayHabit = true } or nil)
    end
    if threatCount == 0 and not context.downtimeAdded and not bleeding
        and not commands.expeditionMoving
        and (commands.order ~= "follow" or snapshot.indoors == true) then
        addCandidate(context, "downtime", PRIORITY.downtime_fallback, false)
    end
end

-- Annotate provider descriptors once when laying out the offer order.
function Offers.withContextFields(provider, name, reads, sets)
    provider.name, provider.reads, provider.sets = name, reads, sets
    return provider
end

-- Offer order preserves both candidate insertion order and the order of feature queries.
local CANDIDATE_OFFERS = {
    { name = "medical", run = Offers.medical, reads = {}, sets = { "bleeding", "selfMedicalNeed", "care" } },
    { name = "conditions", run = readOfferConditions, reads = {},
        sets = { "threatCount", "immediate", "boarding", "routineNeeds" } },
    { name = "player_avoidance", run = Offers.playerAvoidance,
        reads = { "care", "threatCount", "immediate" }, sets = {} },
    Offers.withContextFields(CANDIDATE_PROVIDERS.conversation, "conversation", { "threatCount" }, {}),
    { name = "quiet_care", run = Offers.quietCare,
        reads = { "bleeding", "threatCount", "immediate", "settled" }, sets = { "settled" } },
    Offers.withContextFields(CANDIDATE_PROVIDERS.infection_crisis, "infection_crisis", {}, {}),
    { name = "needs", run = Offers.needs, reads = { "threatCount", "routineNeeds" }, sets = {} },
    Offers.withContextFields(CANDIDATE_PROVIDERS.water_refill, "water_refill",
        { "threatCount", "bleeding", "routineNeeds", "settled" }, { "settled" }),
    { name = "combat", run = Offers.combat, reads = { "threatCount", "immediate", "boarding" },
        sets = { "humanThreat" } },
    { name = "autonomy", run = Offers.autonomy, reads = { "bleeding", "settled" }, sets = { "settled" } },
    { name = "logistics", run = Offers.logistics,
        reads = { "threatCount", "immediate", "humanThreat", "bleeding", "settled" },
        sets = { "factionIntent", "campDeposit", "settled" } },
    Offers.withContextFields(CANDIDATE_PROVIDERS.expedition_delivery, "expedition_delivery",
        { "threatCount", "bleeding" }, {}),
    { name = "faction", run = Offers.faction, reads = { "factionIntent" }, sets = {} },
    { name = "encounter", run = Offers.encounter, reads = { "threatCount", "factionIntent" },
        sets = { "recruitedOffers", "alert" } },
    Offers.withContextFields(CANDIDATE_PROVIDERS.field_work, "field_work",
        { "recruitedOffers", "bleeding", "selfMedicalNeed", "threatCount", "immediate", "humanThreat" }, {}),
    { name = "shared_alert", run = Offers.sharedAlert, reads = { "alert" }, sets = {} },
    { name = "order", run = Offers.order,
        reads = { "recruitedOffers", "threatCount", "immediate", "humanThreat", "boarding", "bleeding",
            "selfMedicalNeed", "settled" },
        sets = { "stayMayRest", "stayAtAnchor", "campDuty", "settled", "downtimeAdded" } },
    Offers.withContextFields(CANDIDATE_PROVIDERS.base_alert, "base_alert",
        { "campDuty", "immediate" }, { "baseAlarm" }),
    Offers.withContextFields(CANDIDATE_PROVIDERS.base_work, "base_work",
        { "campDuty", "bleeding", "selfMedicalNeed", "threatCount", "immediate", "humanThreat",
            "campDeposit", "baseAlarm" }, {}),
    Offers.withContextFields(CANDIDATE_PROVIDERS.expedition, "expedition",
        { "recruitedOffers", "threatCount", "bleeding", "humanThreat" }, {}),
    Offers.withContextFields(CANDIDATE_PROVIDERS.force_tool_return, "force_tool_return",
        { "recruitedOffers", "threatCount", "humanThreat", "bleeding", "selfMedicalNeed" }, {}),
    { name = "scavenge", run = Offers.scavenge,
        reads = { "recruitedOffers", "threatCount", "immediate", "humanThreat", "bleeding",
            "selfMedicalNeed", "stayAtAnchor", "settled" }, sets = { "stayHabit", "settled" } },
    { name = "downtime", run = Offers.downtime,
        reads = { "recruitedOffers", "threatCount", "bleeding", "stayMayRest", "stayHabit", "downtimeAdded" },
        sets = { "downtimeAdded" } },
}

local addonOffers
function Decision.bindAddonOffers(offers)
    addonOffers = offers
end

local function runCandidateOffers(context)
    for i = 1, #CANDIDATE_OFFERS do
        local offer = CANDIDATE_OFFERS[i]
        offer.run(context, offer)
    end
    if addonOffers then addonOffers(context, addCandidate) end
    U().sortByScoreDescending(context.candidates)
end

local function evaluate(actor, player, snapshot, commands, assessment, needs, state, current)
    local candidates = {}
    local context = state.candidateProviderContext or {}
    state.candidateProviderContext = context.next
    context.next = nil
    context.actor, context.player, context.snapshot, context.commands = actor, player, snapshot, commands
    context.assessment, context.needs, context.state, context.current = assessment, needs, state, current
    context.candidates = candidates
    context.downtimeAdded = false

    local okay, failure = pcall(runCandidateOffers, context)
    -- Drop offer references even on failure; the caller may retain this state
    -- after the actor or any of its targets have left the loaded world.
    context.actor, context.player, context.snapshot, context.commands = nil, nil, nil, nil
    context.assessment, context.needs, context.state, context.current = nil, nil, nil, nil
    context.candidates, context.downtimeAdded, context.settled = nil, nil, nil
    context.bleeding, context.selfMedicalNeed, context.care = nil, nil, nil
    context.threatCount, context.immediate, context.humanThreat = nil, nil, nil
    context.boarding, context.routineNeeds, context.factionIntent, context.campDeposit = nil, nil, nil, nil
    context.recruitedOffers, context.alert, context.campDuty, context.baseAlarm = nil, nil, nil, nil
    context.stayMayRest, context.stayAtAnchor, context.stayHabit = nil, nil, nil
    context.next = state.candidateProviderContext
    state.candidateProviderContext = context
    if not okay then error(failure, 0) end
    return candidates
end

-- Read-only test seam (review 2.4): expose the scored candidate list so tests can
-- assert decision identity (`key`) without driving the whole update/delegate path.
function Decision._evaluateForTests(actor, player, snapshot, commands, assessment,
        needs, state, current)
    return evaluate(actor, player, snapshot, commands, assessment, needs,
        state or {}, current or 0)
end

local function selectWithHysteresis(state, candidates, now)
    local best = candidates[1]
    if not best then return nil end
    if best.emergency then return best end
    -- Personality, inspiration, and goal bonuses can lift a routine chore
    -- above the fixed Talk score. A pending player request takes that routine
    -- slot until it answers or times out, while tactical/survival work wins.
    if (best.safetyRank or 0) <= safetyRank[Decision.SafetyTier.ROUTINE] then
        for _, candidate in ipairs(candidates) do
            if candidate.kind == "conversation" then return candidate end
        end
    end
    if state.currentKey and now < (state.minimumUntil or 0) then
        local currentCandidate
        for _, candidate in ipairs(candidates) do
            if candidate.key == state.currentKey then currentCandidate = candidate break end
        end
        if currentCandidate and (currentCandidate.safetyRank or 0) >= (best.safetyRank or 0)
            and best.score < currentCandidate.score + (U().config("decisionHysteresis")) then
            return currentCandidate
        end
    end
    return best
end
Decision._selectWithHysteresisForTests = selectWithHysteresis

local function vehicleExitRequested(actor, intent)
    local accepted, reason = U().move(actor, "walk", intent)
    return accepted or SC.Vehicle and SC.Vehicle.EXIT_ANIMATING
        and reason == SC.Vehicle.EXIT_ANIMATING
end

local Follow = {}

function Follow.waitForVehicleStop(vehicle)
    if not SC.Vehicle or type(SC.Vehicle.isStationary) ~= "function" then
        return false, "vehicle_adapter_unavailable"
    end
    local stopped, stopReason = SC.Vehicle.isStationary(vehicle)
    if stopped ~= true then
        return true, stopReason == "vehicle is moving"
            and "waiting_for_safe_exit" or "vehicle_speed_unavailable"
    end
end

function Follow.requestVehicleExit(actor, vehicle, snapshot, policyDisabled, followPlayer,
        rejectedReason, exitReason)
    if not vehicleExitRequested(actor, {
        action = "exit_vehicle",
        snapshot = snapshot,
        vehicle = vehicle,
        policyDisabled = policyDisabled,
        followPlayer = followPlayer,
        transactional = true,
        restoreByDoor = true,
    }) then return false, rejectedReason end
    return true, exitReason
end

function Follow.exitWhenStopped(actor, vehicle, snapshot, policyDisabled, followPlayer,
        rejectedReason, exitReason)
    local handled, reason = Follow.waitForVehicleStop(vehicle)
    if handled ~= nil then return handled, reason end
    return Follow.requestVehicleExit(actor, vehicle, snapshot, policyDisabled, followPlayer,
        rejectedReason, exitReason)
end

local function enforceVehicleExitPolicy(actor, player, commands, snapshot)
    -- Only the player's party follows the player's vehicle policy. Authored
    -- residents such as Loretta own their seat independently of the observer.
    if commands.recruited ~= true then return nil end
    local utility = U()
    local actorVehicle, actorVehicleOk = utility.call(actor, "getVehicle")
    if not actorVehicleOk or actorVehicle == nil then return nil end
    local expedition = SC.Expedition
    local wood = expedition and type(expedition.woodRequestFor) == "function"
        and expedition.woodRequestFor(actor) or nil
    local worker = wood and wood.wood and wood.wood.workers
        and wood.wood.workers[utility.idOf(actor)]
    local carId, carKnown = utility.call(actorVehicle, "getSqlId")
    if worker and worker.phase == "loading" and carKnown
        and tonumber(carId) == wood.carId and type(expedition.updateWood) == "function" then
        -- Trunk access deliberately boards, unlocks and exits this car. The
        -- generic owned-seat hold must not starve its next native unlock/exit step.
        local safe, handled, reason = utility.safeSubsystem("wood-cargo", actor,
            expedition.updateWood, actor, snapshot)
        return safe and handled == true, reason or "wood_cargo_pending"
    end
    if SC.ExpeditionCar and SC.ExpeditionCar.ownsSeat(actor, actorVehicle) then
        return true, "expedition_car_seat"
    end
    if SC.PickupService and SC.PickupService.ownsSeat(actor,actorVehicle) then
        return true,"pickup_driver_seat"
    end
    if SC.Convoy and SC.Convoy.ownsSeat(actor, actorVehicle, player) then
        return true, "follow_car_seat"
    end
    local playerVehicle, playerVehicleOk = utility.call(player, "getVehicle")
    local mustExit = commands.rideWithPlayer == false
        or not playerVehicleOk or playerVehicle == nil or playerVehicle ~= actorVehicle
    if not mustExit then return nil end
    local handled, reason = Follow.waitForVehicleStop(actorVehicle)
    if handled ~= nil then return handled, reason end
    local transaction = SC.Vehicle.transactionStatus and SC.Vehicle.transactionStatus(actor)
    if transaction and transaction.action ~= "exit_vehicle" and type(SC.Vehicle.cancelTransaction) == "function" then
        SC.Vehicle.cancelTransaction(actor, "vehicle_exit_policy_changed")
    end
    return Follow.requestVehicleExit(actor, actorVehicle, snapshot,
        commands.rideWithPlayer == false, playerVehicle ~= actorVehicle,
        "policy_exit_vehicle_rejected", "exiting_vehicle")
end

Decision._enforceVehicleExitPolicyForTests = enforceVehicleExitPolicy

function Follow.boardPlayerVehicle(ctx, playerVehicle)
    local actor, player, commands = ctx.actor, ctx.player, ctx.commands
    local utility, snapshot, trace = ctx.utility, ctx.snapshot, ctx.trace
    if not SC.Vehicle or type(SC.Vehicle.preflightBoard) ~= "function"
        or type(SC.Vehicle.boardingSquares) ~= "function"
        or type(SC.Vehicle.beginBoarding) ~= "function"
        or type(SC.Vehicle.isStationary) ~= "function"
        or type(SC.Vehicle.assignmentFor) ~= "function" then
        return false, "vehicle_adapter_unavailable"
    end
    if commands.rideWithPlayer == false then
        if type(SC.Vehicle.cancelTransaction) == "function" then
            SC.Vehicle.cancelTransaction(actor, "ride_with_player_disabled")
        end
        if not utility.stop(actor) then return false, "vehicle_opt_out_stop_rejected" end
        return true, "ride_with_player_disabled"
    end
    if trace then trace:mark("follow.vehicle_assignment") end
    local assignment, assignmentReason = SC.Vehicle.assignmentFor(
        actor, playerVehicle, player)
    if assignment == nil then
        if type(SC.Vehicle.cancelTransaction) == "function" then
            SC.Vehicle.cancelTransaction(actor, assignmentReason or "vehicle_assignment_lost")
        end
        if assignmentReason == "vehicle_capacity_wait"
            or assignmentReason == "vehicle_entry_seat_wait" then
            if assignmentReason == "vehicle_capacity_wait" and SC.Convoy then
                local handled, convoyReason = SC.Convoy.boardOverflow(
                    actor, player, snapshot)
                if handled ~= nil then return handled, convoyReason end
            end
            if not utility.stop(actor) then return false, "vehicle_capacity_wait_stop_rejected" end
            return true, assignmentReason
        end
        return false, "vehicle_manifest_rejected:" .. tostring(assignmentReason)
    end
    local stopped, stopReason = SC.Vehicle.isStationary(playerVehicle)
    if stopped ~= true then
        if type(SC.Vehicle.cancelTransaction) == "function" then
            SC.Vehicle.cancelTransaction(actor, "vehicle_moving_before_board")
        end
        if not utility.stop(actor) then return false, "vehicle_wait_stop_rejected" end
        return true, stopReason == "vehicle is moving"
            and "waiting_for_vehicle_to_stop" or "vehicle_speed_unavailable"
    end
    if trace then trace:mark("follow.vehicle_boarding") end
    local transaction, transactionReason = SC.Vehicle.beginBoarding(
        actor, playerVehicle, assignment.seat, { followPlayer = true,commandSerial=commands.commandSerial })
    if transaction == nil then
        if transactionReason=="retry_cooldown" or transactionReason=="retry_exhausted" then
            if not utility.stop(actor) then return false,"vehicle_retry_wait_stop_rejected" end
            return true,"waiting_to_retry_vehicle_boarding"
        end
        return false, "vehicle_transaction_rejected:" .. tostring(transactionReason)
    end
    local prepared, prepareReason = SC.Vehicle.preflightBoard(
        actor, playerVehicle, assignment.seat)
    if prepared ~= nil then
        if not utility.stop(actor) then return false, "vehicle_boarding_stop_rejected" end
        if not utility.move(actor, "walk", {
            action = "board_vehicle",
            vehicle = playerVehicle,
            seat = prepared.seat,
            preflight = prepared,
            followPlayer = true,
            transactional = true,
            allowVirtualSeat = false,
            supervisorToken = transaction.supervisorToken,
        }) then
            SC.Vehicle.failTransaction(actor, "board_vehicle_dispatch_rejected")
            return false, "board_vehicle_rejected"
        end
        return true, "boarding_vehicle"
    end
    if prepareReason ~= "companion is not at the passenger door" then
        SC.Vehicle.failTransaction(actor, "vehicle_board_preflight_failed", {
            reason = prepareReason,
        })
        return false, "board_vehicle_rejected:" .. tostring(prepareReason)
    end
    if trace then trace:mark("follow.vehicle_approach") end
    local targets, seat, targetReason = SC.Vehicle.boardingSquares(
        actor, playerVehicle, assignment.seat)
    if targets == nil then
        SC.Vehicle.failTransaction(actor, "vehicle_boarding_square_failed", {
            reason = targetReason,
        })
        return false, "vehicle_approach_rejected:" .. tostring(targetReason)
    end
    if not SC.Navigation or type(SC.Navigation.requestAny) ~= "function" then
        SC.Vehicle.failTransaction(actor, "vehicle_navigation_unavailable")
        return false, "navigation_unavailable"
    end
    local distance = utility.distance(actor, targets[1])
    local accepted, reason = SC.Navigation.requestAny(actor, targets,
        (ctx.boardingWithdrawal or distance > 8) and "run" or "walk", {
        action = "approach_vehicle",
        vehicle = playerVehicle,
        seat = seat,
        player = player,
        snapshot = snapshot,
        desiredDistance = 0,
        arrivalDistance = 0.15,
        urgent = false,
        continuousApproach = true,
        movementPriority = 30,
        supervisorToken = transaction.supervisorToken,
    })
    if accepted ~= true then
        SC.Vehicle.failTransaction(actor, "vehicle_approach_failed", { reason = reason })
    end
    return accepted, reason
end

function Follow.vehicle(ctx)
    local actor, player, commands = ctx.actor, ctx.player, ctx.commands
    local utility, snapshot = ctx.utility, ctx.snapshot
    if ctx.trace then ctx.trace:mark("follow.vehicle_policy") end
    if not player or not utility.isValidActor(player) then return true, false, "player_unavailable" end
    local playerVehicle, playerVehicleOk = utility.call(player, "getVehicle")
    local actorVehicle, actorVehicleOk = utility.call(actor, "getVehicle")
    if playerVehicleOk and playerVehicle and actorVehicleOk and actorVehicle == playerVehicle then
        if commands.rideWithPlayer ~= false then return true, true, "riding_with_player" end
        return true, Follow.exitWhenStopped(actor, actorVehicle, snapshot, true, nil,
            "policy_exit_vehicle_rejected", "exiting_vehicle")
    elseif playerVehicleOk and playerVehicle and actorVehicleOk and actorVehicle ~= nil then
        if SC.Convoy and SC.Convoy.ownsSeat(actor, actorVehicle, player) then
            return true, true, "following_in_other_car"
        end
        return true, Follow.exitWhenStopped(actor, actorVehicle, snapshot, nil, true,
            "wrong_vehicle_exit_rejected", "exiting_wrong_vehicle")
    elseif playerVehicleOk and playerVehicle then
        return true, Follow.boardPlayerVehicle(ctx, playerVehicle)
    elseif actorVehicleOk and actorVehicle and (not playerVehicleOk or not playerVehicle) then
        return true, Follow.exitWhenStopped(actor, actorVehicle, snapshot, nil, true,
            "exit_vehicle_rejected", "exiting_vehicle")
    end
    return false
end

function Follow.holdFormation(ctx)
    local actor, player, commands = ctx.actor, ctx.player, ctx.commands
    local utility, snapshot, trace = ctx.utility, ctx.snapshot, ctx.trace
    if trace then trace:mark("follow.release_vehicle") end
    if SC.Vehicle and type(SC.Vehicle.cancelTransaction) == "function" then
        SC.Vehicle.cancelTransaction(actor, "player_not_in_vehicle")
    end
    if not SC.Positioning or type(SC.Positioning.formationTarget) ~= "function" then
        return true, false, "positioning_unavailable"
    end
    if trace then trace:mark("follow.formation_target") end
    local target, formation
    if trace and trace.totals ~= nil then
        target, formation = SC.Positioning.formationTarget(actor, player, commands, snapshot, trace)
    else
        target, formation = SC.Positioning.formationTarget(actor, player, commands, snapshot)
    end
    local waiting = not target and formation and formation.mode == "indoor_wait"
    if not target then
        if not waiting then return true, false, "no_formation_target" end
        -- No safe place to move yet. Release stale follow movement through
        -- the ordinary hold below, without interrupting someone else's action.
        local route = SC.Navigation and SC.Navigation.peek and SC.Navigation.peek(actor)
        local traversal = SC.NativeTraversalActions
        if route and (route.nativeLease or route.goalAction ~= "follow_formation"
                and route.goalAction ~= "regroup")
            or SC.ActionSupervisor and SC.ActionSupervisor.current(actor)
            or utility.movementStateBlocker(actor)
            or traversal and traversal.activityStatus and traversal.activityStatus(actor) == "active" then
            return true, false, "no_formation_target"
        end
    end
    if trace then trace:mark("follow.formation_hold_check") end
    local leaderDistance = utility.distance(actor, player)
    local desired = commands.followDistance or 3
    ctx.target, ctx.formation = target, formation
    ctx.leaderDistance, ctx.desired = leaderDistance, desired
    local holding = waiting
    if not waiting and commands.order ~= "regroup" then
        if trace and trace.totals ~= nil then
            holding = SC.Positioning.shouldHold(actor, target, formation, trace)
        else
            holding = SC.Positioning.shouldHold(actor, target, formation)
        end
    end
    if holding then
        -- A formation hold ends the previous follow route. Stopping the native
        -- actor alone leaves its Lua lease active (and its status stuck at
        -- native_path/moving) until another request services that lease.
        if trace then trace:mark("follow.formation_cancel_route") end
        if SC.Navigation and type(SC.Navigation.peek) == "function"
            and type(SC.Navigation.cancel) == "function" then
            local navigation = SC.Navigation.peek(actor)
            if navigation and (navigation.goalAction == "follow_formation"
                    or navigation.goalAction == "regroup") then
                SC.Navigation.cancel(actor, "holding_formation")
            end
        end
        -- Stop first: the regular stop adapter deliberately clears tactical
        -- posture. Copy the player's posture only after locomotion has stopped
        -- so a crouched companion stays crouched instead of flickering upright.
        if trace then trace:mark("follow.formation_stop") end
        if not utility.stop(actor) then return true, false, "formation_stop_rejected" end
        local aware, awarenessReason
        if trace then trace:mark("follow.hold_awareness") end
        if type(SC.Positioning.updateHoldAwareness) == "function" then
            aware, awarenessReason = SC.Positioning.updateHoldAwareness(
                actor, player, snapshot)
        end
        if trace then trace:mark("follow.hold_posture") end
        if type(SC.Positioning.syncCopiedPosture) == "function" then
            local synced, syncReason = SC.Positioning.syncCopiedPosture(
                actor, player, commands.moveMode)
            if synced == false then return true, false, syncReason end
        end
        if aware ~= nil then return true, aware == true, awarenessReason end
        return true, true, "holding_formation"
    end
    return false
end

function Follow.routeOptions(ctx, posture)
    local actor, player, commands = ctx.actor, ctx.player, ctx.commands
    local utility, snapshot, formation = ctx.utility, ctx.snapshot, ctx.formation
    return {
        action = commands.order == "regroup" and "regroup" or "follow_formation",
        player = player,
        snapshot = snapshot,
        followRecovery = true,
        ladderExpedition = commands.expeditionMember == true,
        followExitVehicle = SC.Vehicle and type(SC.Vehicle.recentExitFor) == "function"
            and SC.Vehicle.recentExitFor(actor) or nil,
        preferVerifiedPath = commands.expeditionCohesionHold == true,
        -- A team member separated by a locked door may need the same
        -- certified last-resort breach as the travelling leader. Navigation
        -- still searches ordinary doors and windows first.
        doorBashAsLastResort = commands.expeditionMoving == true,
        desiredDistance = ctx.desired,
        -- Catch-up speed is selected by Positioning.followMode. Navigation's
        -- urgent flag is reserved for a genuine far-behind regroup because it
        -- intentionally relaxes hazard, room-entry and reservation policy.
        urgent = ctx.leaderDistance >= (utility.config("followFarDistance")),
        movementPriority = 20,
        stressPosture = posture,
        formationMode = formation and formation.mode or nil,
        -- The arrival radius can reach across a doorway from the previous tile.
        requireSameSquare = formation and formation.indoor == true or nil,
        formationShape = formation and formation.shape or nil,
        trailRevision = formation and formation.trailRevision or nil,
        followTrack = formation and formation.followTrack or nil,
        interceptPosition = formation and formation.interceptPosition or nil,
        movingFormation = formation and formation.mode == "open"
            and formation.movingLeader == true
            and formation.interceptPosition ~= nil,
        portalKey = formation and formation.portalKey or nil,
        portal = formation and formation.portal or nil,
        columnIndex = formation and formation.columnIndex or nil,
        cqbRole = formation and formation.cqbRole or nil,
        fireteamSize = formation and formation.fireteamSize or nil,
        cohortKey = formation and formation.cohortKey or nil,
        groupParticipants = formation and formation.participants or nil,
    }
end

function Follow.route(ctx)
    local actor, player, commands = ctx.actor, ctx.player, ctx.commands
    local trace, formation = ctx.trace, ctx.formation
    if trace then trace:mark("follow.mode") end
    local mode, posture
    if trace and trace.totals ~= nil then
        mode, posture = SC.Positioning.followMode(
            commands.moveMode or "copy", commands.stress, ctx.leaderDistance, player, ctx.desired,
            actor, commands.commandSerial, formation and formation.slotLag, trace)
    else
        mode, posture = SC.Positioning.followMode(
            commands.moveMode or "copy", commands.stress, ctx.leaderDistance, player, ctx.desired,
            actor, commands.commandSerial, formation and formation.slotLag)
    end
    if not SC.Navigation or type(SC.Navigation.request) ~= "function" then return false, "navigation_unavailable" end
    if trace then trace:mark("follow.route_intent") end
    return SC.Navigation.request(actor, ctx.target, mode, Follow.routeOptions(ctx, posture))
end

function Follow.run(ctx)
    ctx.utility = U()
    ctx.trace = SC.Performance and SC.Performance.slowFollowTraceFor
        and SC.Performance.slowFollowTraceFor(ctx.actor)

    -- Vehicle and formation steps each report whether they own this beat.
    -- Their result has two values, even when the handled value is nil.
    local applied, handled, reason = Follow.vehicle(ctx)
    if applied then return handled, reason end
    applied, handled, reason = Follow.holdFormation(ctx)
    if applied then return handled, reason end
    return Follow.route(ctx)
end

function Follow.finish(ctx, okay, ...)
    ctx.actor, ctx.player, ctx.commands, ctx.snapshot, ctx.boardingWithdrawal = nil, nil, nil, nil, nil
    ctx.utility, ctx.trace, ctx.target, ctx.formation = nil, nil, nil, nil
    ctx.leaderDistance, ctx.desired = nil, nil
    ctx.next = Follow.available
    Follow.available = ctx
    if not okay then error((...), 0) end
    return ...
end

local function doFollow(actor, player, rootRuntime, commands, snapshot, boardingWithdrawal)
    -- Keep idle contexts detached from actors and world objects. Taking a
    -- context out of the pool also leaves a reentrant call its own context.
    local ctx = Follow.available or {}
    Follow.available = ctx.next
    ctx.next = nil
    ctx.actor, ctx.player, ctx.commands, ctx.snapshot = actor, player, commands, snapshot
    ctx.boardingWithdrawal = boardingWithdrawal
    return Follow.finish(ctx, pcall(Follow.run, ctx))
end

-- Test seam for the complete follow/vehicle policy path.  Keeping this on the
-- controller (rather than testing Vehicle.board in isolation) catches the
-- regression where a valid manifest was built but Decision never dispatched
-- entry, or never dispatched exit after the player left the car.
Decision._doFollowForTests = doFollow

local function anchorSquare(commands)
    if type(commands.anchor) ~= "table" then return nil end
    return U().loadedSquare(commands.anchor)
end

local function switchToStay(actor, player)
    if not SC.Commands or type(SC.Commands.issue) ~= "function" then
        return false, "stay_transition_commands_unavailable"
    end
    local called, accepted, reason = pcall(
        SC.Commands.issue,
        U().idOf(actor),
        "stay",
        nil,
        player
    )
    if not called then return false, "stay_transition_error" end
    if accepted ~= true then
        return false, "stay_transition_rejected:" .. tostring(reason or "unknown")
    end
    return true, "stay"
end

local function reportRoomCheck(actor, target, snapshot)
    local targetRoom, targetRoomOk = U().call(target, "getRoom")
    local actorSquare = U().squareOf(actor)
    local actorRoom, actorRoomOk = U().call(actorSquare, "getRoom")
    local contacts = 0
    if targetRoomOk and targetRoom ~= nil then
        for _, threat in ipairs(snapshot and snapshot.threats or {}) do
            local threatSquare = threat.square or U().squareOf(threat.actor)
            local threatRoom, threatRoomOk = U().call(threatSquare, "getRoom")
            if threatRoomOk and threatRoom == targetRoom and threat.visible == true
                and threat.obstructed ~= true then contacts = contacts + 1 end
        end
    end
    local topic, key, fallback
    local current = U().nowMs()
    local snapshotAge = snapshot and tonumber(snapshot.time)
        and current - tonumber(snapshot.time) or math.huge
    local coverageFresh = snapshotAge >= 0
        and snapshotAge <= (U().config("roomCheckCoverageMaxAgeMs"))
    local originSquare = snapshot and type(snapshot.origin) == "table"
        and (snapshot.origin.square or U().loadedSquare(snapshot.origin)) or nil
    local coverageHere = U().squareKey(originSquare) ~= nil
        and U().squareKey(originSquare) == U().squareKey(actorSquare)
    local coverageComplete = snapshot and snapshot.scanComplete == true
        and snapshot.scanDiscoveryComplete == true
        and snapshot.scanVisualComplete == true
    if contacts == 1 then
        topic, key, fallback = "tactical.room_one", "IGUI_SC_Room_One", "Contact - one infected."
    elseif contacts > 1 then
        topic, key, fallback = "tactical.room_multiple", "IGUI_SC_Room_Multiple", "Multiple contacts."
    elseif targetRoomOk and targetRoom ~= nil and actorRoomOk and actorRoom == targetRoom
        and coverageComplete and coverageFresh and coverageHere
        and (tonumber(snapshot.heardThreatCount) or 0) == 0 then
        topic, key, fallback = "tactical.room_clear", "IGUI_SC_Room_Clear", "Room clear."
    else
        topic, key, fallback = "tactical.room_uncertain", "IGUI_SC_Room_Uncertain", "Can't verify the whole room."
    end
    local line = U().text(key, fallback)
    if SC.Dialogue and type(SC.Dialogue.say) == "function" then
        SC.Dialogue.say(actor, topic, nil, nil, { fallback = line, recentLimit = 2 })
    else
        U().say(actor, line)
    end
    return contacts
end

Decision._reportRoomCheckForTests = reportRoomCheck

local function finishRoomCheck(actor, player)
    if not SC.Commands or type(SC.Commands.issue) ~= "function" then
        return false, "room_check_finish_commands_unavailable"
    end
    local called, accepted, reason = pcall(SC.Commands.issue, U().idOf(actor),
        "finish_room_check", nil, player)
    if not called then return false, "room_check_finish_error" end
    if accepted ~= true then
        return false, "room_check_finish_rejected:" .. tostring(reason or "unknown")
    end
    return true, reason or "room_check_complete"
end

local function finishInteraction(actor, player)
    if not SC.Commands or type(SC.Commands.issue) ~= "function" then
        return false, "interaction_finish_commands_unavailable"
    end
    local called, accepted, reason = pcall(SC.Commands.issue, U().idOf(actor),
        "finish_interaction", nil, player)
    if not called then return false, "interaction_finish_error" end
    if accepted ~= true then
        return false, "interaction_finish_rejected:" .. tostring(reason or "unknown")
    end
    return true, reason or "interaction_complete"
end

local function navigationArrived(actor, target, status)
    if status == "arrived" then return true end
    local actorKey = U().squareKey(U().squareOf(actor))
    local targetKey = U().squareKey(U().loadedSquare(target))
    return actorKey ~= nil and actorKey == targetKey
end

local function resolveWorkObject(commands)
    local utility = U()
    local target = type(commands.workTarget) == "table" and commands.workTarget or nil
    if not target or targetedWorkKinds[target.kind] ~= true
        or type(target.objectId) ~= "string" then
        return nil, nil, "invalid_work_target"
    end
    local square = utility.loadedSquare(target)
    if not square then return nil, nil, "work_target_not_loaded" end
    if not SC.BaseLife or type(SC.BaseLife.resolveObject) ~= "function" then
        return nil, square, "work_identity_resolver_unavailable"
    end
    local object, identityReason = SC.BaseLife.resolveObject(target)
    if not object then
        return nil, square, "work_target_changed:" .. tostring(identityReason or "identity_mismatch")
    end
    if target.kind == "barricade" or target.kind == "remove_barricade" then
        if not utility.hasMethod(object, "getBarricadeForCharacter") then
            return nil, square, "work_target_changed"
        end
    elseif target.kind == "dismantle" then
        local isThumpable = false
        if type(instanceof) == "function" then
            local called, value = pcall(instanceof, object, "IsoThumpable")
            isThumpable = called and value == true
        end
        local dismantlable, dismantlableOk = utility.call(object, "isDismantable")
        if not isThumpable or not dismantlableOk or dismantlable ~= true then
            return nil, square, "work_target_changed"
        end
    end
    local currentIndex, indexOk = utility.call(object, "getObjectIndex")
    if not indexOk or tonumber(currentIndex) == nil or tonumber(currentIndex) < 0 then
        return nil, square, "work_target_changed:invalid_object_index"
    end
    target.objectIndex = math.floor(tonumber(currentIndex))
    target.object = object
    return object, square, nil
end

Decision._resolveWorkObjectForTests = resolveWorkObject

local function selectedBarricade(object, actor, target)
    local method = type(target) == "table" and target.barricadeSide == "same"
        and "getBarricadeOnSameSquare"
        or type(target) == "table" and target.barricadeSide == "opposite"
            and "getBarricadeOnOppositeSquare" or nil
    if method then
        local barricade, ok = U().call(object, method)
        if ok then return barricade end
    end
    local barricade, ok = U().call(object, "getBarricadeForCharacter", actor)
    return ok and barricade or nil
end

local function selectedBarricadePlanks(object, actor, target)
    local barricade = selectedBarricade(object, actor, target)
    if not barricade then return nil end
    local count, countOk = U().call(barricade, "getNumPlanks")
    return countOk and math.max(0, math.floor(tonumber(count) or 0)) or 0
end

local function workKey(commands)
    local target = type(commands) == "table" and commands.workTarget or nil
    if type(target) ~= "table" or type(target.objectId) ~= "string" then return nil end
    return "work:" .. target.objectId
end

local function releaseWorkReservation(actor, state)
    local key = state and state.workReservationKey or nil
    local reservation = key and workReservations[key] or nil
    if reservation and reservation.actor == actor then workReservations[key] = nil end
    if state then state.workReservationKey = nil end
end

local function reserveWork(actor, commands, state, current)
    local key = workKey(commands)
    if not key then return false, "invalid_work_reservation" end
    if state.workReservationKey and state.workReservationKey ~= key then
        releaseWorkReservation(actor, state)
    end
    local reservation = workReservations[key]
    if reservation and reservation.actor ~= actor and reservation.expires > current then
        return false, "work_reserved_by_companion"
    end
    workReservations[key] = {
        actor = actor,
        expires = current + (U().config("workReservationMs")),
    }
    state.workReservationKey = key
    return true, "work_reserved"
end

local function cancelWork(actor, state, reason)
    if SC.ForceEntry and state.workAction and state.workAction.kind == "force_open" then
        local stopped, why = SC.ForceEntry.cancel(actor, reason)
        if stopped ~= true then return false, why end
    end
    local cancelled, cancelReason = true, nil
    if SC.NativeActions and type(SC.NativeActions.cancelWork) == "function" then
        local called
        called, cancelled, cancelReason = pcall(SC.NativeActions.cancelWork, actor, reason)
        if not called then cancelled, cancelReason = false, cancelled end
    end
    if cancelled ~= true then return false, "work_cancel_failed:" .. tostring(cancelReason) end
    state.workAction = nil
    -- Temporary preemption stops the native action, not the lifetime of its
    -- order. doWork resets these budgets when the command identity changes.
    state.workApproachSide = nil
    state.workSideKey = nil
    state.workSideBusyAt = nil
    if SC.Encounter and type(SC.Encounter.cancelPlayerSupply) == "function" then
        SC.Encounter.cancelPlayerSupply(actor)
    end
    releaseWorkReservation(actor, state)
    return true, reason or "work_cancelled"
end

local function finishWork(actor, player, state, reason)
    if SC.NativeActions and type(SC.NativeActions.finishWork) == "function" then
        local called, finished, finishReason = pcall(SC.NativeActions.finishWork, actor)
        if not called or finished ~= true then
            return false, "work_cleanup_failed:" .. tostring(finishReason or finished)
        end
    end
    state.workAction = nil
    state.workAssignedAt = nil
    state.workFetches = nil
    state.workCommandSerial, state.workProgressKey = nil, nil
    state.workApproachSide = nil
    state.workSideKey = nil
    state.workSideBusyAt = nil
    if SC.Encounter and type(SC.Encounter.cancelPlayerSupply) == "function" then
        SC.Encounter.cancelPlayerSupply(actor)
    end
    releaseWorkReservation(actor, state)
    if not SC.Commands or type(SC.Commands.issue) ~= "function" then
        return false, "work_finish_commands_unavailable"
    end
    local called, accepted, commandReason = pcall(
        SC.Commands.issue, U().idOf(actor), "finish_work", { reason = reason }, player)
    if not called or accepted ~= true then
        return false, "work_finish_failed:" .. tostring(commandReason or accepted)
    end
    return true, reason or "work_finished"
end

local function reportWorkFailure(actor, player, reason, snapshot)
    local lowered = string.lower(tostring(reason or ""))
    if SC.Dialogue and type(SC.Dialogue.missingToolKind) == "function"
        and type(SC.Dialogue.requestMissingTool) == "function" then
        local tool = SC.Dialogue.missingToolKind(reason)
        if tool then
            SC.Dialogue.requestMissingTool(actor, player, tool, snapshot)
            return
        end
    end
    local key, fallback, topic = "IGUI_SC_Work_Cannot", "I can't do that safely.", "work.cannot"
    if lowered == "force_open_failed" then
        key, fallback, topic = "IGUI_SC_Work_ForceFailed", "That lock held. Tell me if you want another try.", "work.force_failed"
    elseif lowered == "force_crowbar_missing" then
        key, fallback, topic = "IGUI_SC_Work_NeedCrowbar", "I need a usable crowbar to force that lock.", "work.crowbar"
    elseif string.find(lowered, "hammer", 1, true) then
        key, fallback, topic = "IGUI_SC_Work_NeedHammer", "I need a hammer.", "work.hammer"
    elseif string.find(lowered, "plank", 1, true) then
        key, fallback, topic = "IGUI_SC_Work_NeedPlank", "I need a plank.", "work.plank"
    elseif string.find(lowered, "nail", 1, true) then
        key, fallback, topic = "IGUI_SC_Work_NeedNails", "I need two nails.", "work.nails"
    elseif string.find(lowered, "saw", 1, true) then
        key, fallback, topic = "IGUI_SC_Work_NeedSaw", "I need a saw.", "work.saw"
    elseif string.find(lowered, "screwdriver", 1, true) then
        key, fallback, topic = "IGUI_SC_Work_NeedScrewdriver", "I need a screwdriver.", "work.screwdriver"
    elseif string.find(lowered, "blowtorch", 1, true) then
        key, fallback, topic = "IGUI_SC_Work_NeedBlowTorch", "I need a fueled blowtorch.", "work.blowtorch"
    elseif string.find(lowered, "remove", 1, true)
        or string.find(lowered, "pry", 1, true) then
        key, fallback, topic = "IGUI_SC_Work_NeedPryTool", "I need a tool that can remove barricades.", "work.pry"
    elseif string.find(lowered, "timed action", 1, true)
        or string.find(lowered, "already", 1, true) then
        key, fallback, topic = "IGUI_SC_Work_Busy", "I need to finish what I'm doing first.", "work.busy"
    end
    if SC.Dialogue and type(SC.Dialogue.say) == "function" then
        SC.Dialogue.say(actor, topic, nil, nil, { fallback = U().text(key, fallback) })
    else
        U().say(actor, U().text(key, fallback))
    end
end

local Work = {}

function Work.forceOpen(ctx)
    local actor, player, commands, snapshot, state = ctx.actor, ctx.player, ctx.commands, ctx.snapshot, ctx.state
    local target = ctx.target
    if target and target.kind == "force_open" and SC.ForceEntry then
        local object, _, why = resolveWorkObject(commands)
        if not object then
            local stopped, reason = SC.ForceEntry.cancel(actor, why)
            if stopped ~= true then return true, false, reason end
            return true, finishWork(actor, player, state, why)
        end
        target.forceEntry = target.forceEntry or {}
        state.workAction = { kind = "force_open" }
        local handled, reason, done = SC.ForceEntry.step(actor, target, target.forceEntry, {
            object = object, snapshot = snapshot, borrow = true,
            useId = "manual:" .. tostring(U().idOf(actor)) .. ":" .. tostring(commands.commandSerial),
            current = function()
                local latest = SC.Commands.peekExisting(actor)
                return latest and latest.order == "work" and latest.workTarget == target
            end,
            persist = function() SC.Commands.persist(actor) end,
        })
        if done then
            if reason ~= "force_open_succeeded" then reportWorkFailure(actor, player, reason, snapshot) end
            return true, finishWork(actor, player, state, reason)
        end
        return true, handled, reason
    end
end

function Work.prepare(ctx)
    local actor, player, commands, state = ctx.actor, ctx.player, ctx.commands, ctx.state
    local utility, current, target = ctx.utility, ctx.current, ctx.target
    local progressKey = tostring(workKey(commands)) .. ":" .. tostring(target and target.kind)
        .. ":" .. tostring(target and target.baseJobId)
    if state.workCommandSerial ~= commands.commandSerial or state.workProgressKey ~= progressKey then
        state.workAssignedAt, state.workFetches = current, nil
        state.workCommandSerial, state.workProgressKey = commands.commandSerial, progressKey
    end
    state.workAssignedAt = state.workAssignedAt or current
    if not (type(commands.workTarget) == "table"
            and commands.workTarget.kind == "barricade" and state.workAction)
        and current - state.workAssignedAt > (utility.config("workApproachTimeoutMs")) then
        return true, finishWork(actor, player, state, "work_timeout")
    end
    -- BaseWork.update stops renewing a job's lease once it hands the job to this
    -- order. Without this the job is released mid-task and a second worker claims it.
    if commands.workTarget and commands.workTarget.baseJobId ~= nil and SC.BaseLife
        and type(SC.BaseLife.touchJob) == "function" then
        local ownerId = utility.idOf(actor)
        local valid, why = false, "barricade_authority_unavailable"
        if type(SC.BaseLife.barricadeJobCurrent) == "function" then
            valid, why = SC.BaseLife.barricadeJobCurrent(commands.workTarget.baseJobId,
                ownerId, commands.workTarget.objectId)
        end
        local touched = valid and SC.BaseLife.touchJob(commands.workTarget.baseJobId, ownerId)
        if touched ~= true then
            local stopped, reason = cancelWork(actor, state, why or "barricade_job_not_owned")
            if stopped ~= true then return true, false, reason end
            return true, finishWork(actor, player, state, why or "barricade_job_not_owned")
        end
    end
    local object, targetSquare, targetReason = resolveWorkObject(commands)
    if not object then return true, finishWork(actor, player, state, targetReason) end
    local reserved, reservationReason = reserveWork(actor, commands, state, current)
    if not reserved then
        if not utility.stop(actor) then return true, false, "work_wait_stop_rejected" end
        return true, true, reservationReason
    end
    ctx.object, ctx.targetSquare = object, targetSquare
end

function Work.interactionSquare(ctx)
    local actor, player, commands, state = ctx.actor, ctx.player, ctx.commands, ctx.state
    local utility, current = ctx.utility, ctx.current
    local object, targetSquare = ctx.object, ctx.targetSquare
    local interactionSquare, sideReason
    if commands.workTarget.kind == "barricade"
        or commands.workTarget.kind == "remove_barricade" then
        if not SC.Navigation or type(SC.Navigation.barricadeWorkSquare) ~= "function" then
            return true, finishWork(actor, player, state, "work_navigation_unavailable")
        end
        local sideKey = workKey(commands)
        if state.workSideKey ~= sideKey then
            state.workSideKey, state.workApproachSide = sideKey, nil
        end
        local requestedSide = commands.workTarget.barricadeSide
            or state.workApproachSide
        local workSide
        interactionSquare, sideReason, workSide = SC.Navigation.barricadeWorkSquare(
            actor, object, targetSquare, requestedSide, {
                workCampOnly = commands.workTarget.baseJobId ~= nil,
                workReach = commands.workTarget.baseJobId ~= nil,
            })
        if not interactionSquare and state.workApproachSide
            and commands.workTarget.barricadeSide == nil then
            state.workApproachSide = nil
            interactionSquare, sideReason, workSide = SC.Navigation.barricadeWorkSquare(
                actor, object, targetSquare, nil, {
                    workCampOnly = commands.workTarget.baseJobId ~= nil,
                    workReach = commands.workTarget.baseJobId ~= nil,
                })
        end
        if interactionSquare and commands.workTarget.barricadeSide == nil then
            state.workApproachSide = workSide
        end
    else
        interactionSquare = targetSquare
    end
    if not interactionSquare then
        if sideReason == "work_side_busy" then
            state.workSideBusyAt = state.workSideBusyAt or current
            if current - state.workSideBusyAt < 8000 then
                if not utility.stop(actor) then return true, false, "work_wait_stop_rejected" end
                return true, true, "work_side_busy"
            end
        end
        return true, finishWork(actor, player, state, sideReason or "work_side_unloaded")
    end
    state.workSideBusyAt = nil
    ctx.interactionSquare = interactionSquare
end

function Work.fetchSupplies(ctx)
    local actor, player, commands, snapshot, state = ctx.actor, ctx.player, ctx.commands, ctx.snapshot, ctx.state
    local utility, current, object, targetSquare = ctx.utility, ctx.current, ctx.object, ctx.targetSquare
    -- Fetch materials before walking to the window. A worker sent to storage from
    -- the window's own square would be called straight back by the approach below,
    -- and the two routes would cancel each other until the work timed out.
    if commands.workTarget.kind == "barricade" and not state.workAction
        and SC.Logistics and type(SC.Logistics.prepareBuild) == "function" then
        local boarded = selectedBarricade(object, actor, commands.workTarget)
        local finished = boarded and select(1, utility.call(boarded, "canAddPlank")) == false
        if commands.workTarget.baseJobId == nil then
            finished = (selectedBarricadePlanks(object, actor, commands.workTarget) or 0)
                > math.max(0, math.floor(tonumber(commands.workTarget.initialPlanks) or 0))
        end
        if not finished then
            local ready, handled, supplyReason = SC.Logistics.prepareBuild(
                actor, targetSquare, snapshot, commandMoveMode(commands, player))
            if not ready then
                if handled then
                    -- An item in hand is real progress on a long fetch, but only
                    -- so often, or items going missing again could loop forever.
                    if supplyReason == "camp_supply_taken" and (state.workFetches or 0) < 6 then
                        state.workFetches = (state.workFetches or 0) + 1
                        state.workAssignedAt = current
                    end
                    return true, true, supplyReason or "gathering_build_supplies"
                end
                reportWorkFailure(actor, player, supplyReason, snapshot)
                -- Camp work waits for materials, and resumes once they are stocked.
                -- A one-shot order has nothing to come back to, so it just ends.
                return true, finishWork(actor, player, state, commands.workTarget.baseJobId ~= nil
                    and "missing_build_supply:" .. tostring(supplyReason or "materials")
                    or "build_supplies_unavailable")
            end
        end
    end
end

function Work.approach(ctx)
    local actor, player, commands, snapshot = ctx.actor, ctx.player, ctx.commands, ctx.snapshot
    local utility, object, interactionSquare = ctx.utility, ctx.object, ctx.interactionSquare
    -- Boarding needs the exact tile. Without this the route calls half a tile
    -- from its centre arrived: on the tile's edge, which is the next square,
    -- so the side check above sends the worker here again until it times out.
    -- The tile is the whole test: reaching across furniture can leave a worker
    -- anywhere on it further than the usual radius from the window.
    local exactTile = commands.workTarget.kind == "remove_barricade"
        or commands.workTarget.kind == "barricade"
    local offWorkTile = exactTile
        and utility.squareKey(utility.squareOf(actor)) ~= utility.squareKey(interactionSquare)
    if offWorkTile or not exactTile and utility.distance(actor, object) > 1.75 then
        if not SC.Navigation or type(SC.Navigation.request) ~= "function" then
            return true, finishWork(actor, player, ctx.state, "work_navigation_unavailable")
        end
        return true, SC.Navigation.request(actor, interactionSquare, commandMoveMode(commands, player), {
            action = "approach_interaction",
            targetSquare = interactionSquare,
            object = object,
            snapshot = snapshot,
            arrivalDistance = exactTile and 0.7 or nil,
            requireSameSquare = exactTile or nil,
            workCampOnly = commands.workTarget.baseJobId ~= nil,
            workReach = commands.workTarget.baseJobId ~= nil,
        })
    end
end

function Work.prepareRemoval(ctx)
    local actor, player, commands, state = ctx.actor, ctx.player, ctx.commands, ctx.state
    local object = ctx.object
    local currentPlanks = selectedBarricadePlanks(object, actor, commands.workTarget)
    if currentPlanks == nil then
        return true, finishWork(actor, player, state, "barricade_removed")
    end
    ctx.currentPlanks = currentPlanks
end

function Work.removeProgress(ctx, work)
    local actor, player, state, utility = ctx.actor, ctx.player, ctx.state, ctx.utility
    local currentPlanks = ctx.currentPlanks
    if SC.NativeActions and type(SC.NativeActions.isWorkActive) == "function"
        and SC.NativeActions.isWorkActive(actor) then
        return true, "removing_barricade"
    end
    local elapsed = utility.nowMs() - (work.startedAt or 0)
    if elapsed <= 500 then return true, "remove_barricade_starting" end
    if currentPlanks < (work.initialPlanks or currentPlanks) then
        local cleaned, cleanupReason = SC.NativeActions.finishWork(actor)
        if cleaned ~= true then return false, cleanupReason end
        state.workAction = nil
        return true, "remove_barricade_continuing"
    end
    local cancelled, cancelReason = cancelWork(actor, state, "remove_barricade_interrupted")
    if not cancelled then return false, cancelReason end
    return finishWork(actor, player, state, "remove_barricade_interrupted")
end

function Work.startRemoval(ctx)
    local actor, player, commands, snapshot, state = ctx.actor, ctx.player, ctx.commands, ctx.snapshot, ctx.state
    local utility, object, interactionSquare = ctx.utility, ctx.object, ctx.interactionSquare
    local currentPlanks = ctx.currentPlanks
    local accepted, rejectionReason = utility.move(actor, "walk", {
        action = "remove_barricade",
        object = object,
        targetSquare = interactionSquare,
        transactional = true,
    })
    if not accepted then
        reportWorkFailure(actor, player, rejectionReason, snapshot)
        return finishWork(actor, player, state, "remove_barricade_rejected")
    end
    state.workAction = {
        startedAt = utility.nowMs(),
        initialPlanks = currentPlanks,
        objectIndex = commands.workTarget.objectIndex,
    }
    return true, "remove_barricade_started"
end

function Work.dismantleProgress(ctx, work)
    local actor, player, state, utility = ctx.actor, ctx.player, ctx.state, ctx.utility
    if SC.NativeActions and type(SC.NativeActions.isWorkActive) == "function"
        and SC.NativeActions.isWorkActive(actor) then
        return true, "dismantling"
    end
    local elapsed = utility.nowMs() - (work.startedAt or 0)
    if elapsed <= 500 then return true, "dismantle_starting" end
    local cancelled, cancelReason = cancelWork(actor, state, "dismantle_interrupted")
    if not cancelled then return false, cancelReason end
    return finishWork(actor, player, state, "dismantle_interrupted")
end

function Work.startDismantle(ctx)
    local actor, player, commands, snapshot, state = ctx.actor, ctx.player, ctx.commands, ctx.snapshot, ctx.state
    local utility, object, targetSquare = ctx.utility, ctx.object, ctx.targetSquare
    local accepted, rejectionReason = utility.move(actor, "walk", {
        action = "dismantle",
        object = object,
        targetSquare = targetSquare,
        transactional = true,
    })
    if not accepted then
        reportWorkFailure(actor, player, rejectionReason, snapshot)
        return finishWork(actor, player, state, "dismantle_rejected")
    end
    state.workAction = {
        startedAt = utility.nowMs(),
        objectIndex = commands.workTarget.objectIndex,
    }
    return true, "dismantle_started"
end

function Work.prepareBarricade(ctx)
    local actor, player, commands, state = ctx.actor, ctx.player, ctx.commands, ctx.state
    local utility, object = ctx.utility, ctx.object
    local currentPlanks = selectedBarricadePlanks(object, actor, commands.workTarget) or 0
    local baseBarricade = commands.workTarget.baseJobId ~= nil
    local selected = selectedBarricade(object, actor, commands.workTarget)
    local canAdd = selected and select(1, utility.call(selected, "canAddPlank"))
    if baseBarricade and selected and canAdd == false then
        if SC.NativeActions and type(SC.NativeActions.isWorkActive) == "function"
            and SC.NativeActions.isWorkActive(actor) then
            return true, true, "barricade_finishing"
        end
        return true, finishWork(actor, player, state, "barricade_completed")
    end
    ctx.currentPlanks, ctx.baseBarricade = currentPlanks, baseBarricade
end

function Work.barricadeProgress(ctx, work)
    local actor, player, state, utility = ctx.actor, ctx.player, ctx.state, ctx.utility
    local currentPlanks, baseBarricade = ctx.currentPlanks, ctx.baseBarricade
    if currentPlanks > (work.initialPlanks or 0) then
        if SC.NativeActions and type(SC.NativeActions.isWorkActive) == "function"
            and SC.NativeActions.isWorkActive(actor) then
            return true, "barricade_finishing"
        end
        if baseBarricade then
            local cleaned, cleanupReason = SC.NativeActions.finishWork(actor)
            if cleaned ~= true then return false, cleanupReason end
            state.workAction = nil
            state.workFetches = nil
            state.workAssignedAt = utility.nowMs()
            return true, "barricade_continuing"
        end
        return finishWork(actor, player, state, "barricade_completed")
    end
    local nativeActions, actionsOk = utility.call(actor, "getCharacterActions")
    local elapsed = utility.nowMs() - (work.startedAt or 0)
    if actionsOk and utility.listSize(nativeActions) > 0 and elapsed <= 30000 then
        return true, "barricading"
    end
    if elapsed <= 500 then return true, "barricade_starting" end
    local cancelled, cancelReason = cancelWork(actor, state, "barricade_interrupted")
    if not cancelled then return false, cancelReason end
    return finishWork(actor, player, state, "barricade_interrupted")
end

function Work.startBarricade(ctx)
    local actor, player, commands, snapshot, state = ctx.actor, ctx.player, ctx.commands, ctx.snapshot, ctx.state
    local utility, object, targetSquare = ctx.utility, ctx.object, ctx.targetSquare
    local currentPlanks, baseBarricade = ctx.currentPlanks, ctx.baseBarricade
    -- The baseline is persisted with the one-shot order. If the world already
    -- contains the requested extra plank after a save/load (or another worker
    -- completed the same queued job), finish the role transition without
    -- applying the construction twice.
    local initialPlanks = math.max(0,
        math.floor(tonumber(commands.workTarget.initialPlanks) or 0))
    if not baseBarricade and currentPlanks > initialPlanks then
        return finishWork(actor, player, state, "barricade_already_completed")
    end

    local accepted, rejectionReason = utility.move(actor, "walk", {
        action = "barricade",
        object = object,
        targetSquare = targetSquare,
        baseJobId = commands.workTarget.baseJobId,
        objectId = commands.workTarget.objectId,
        transactional = true,
    })
    if not accepted then
        reportWorkFailure(actor, player, rejectionReason, snapshot)
        return finishWork(actor, player, state, "barricade_rejected")
    end
    state.workAction = {
        startedAt = utility.nowMs(),
        initialPlanks = currentPlanks,
        objectIndex = commands.workTarget.objectIndex,
    }
    state.workAssignedAt = state.workAction.startedAt
    return true, "barricade_started"
end

Work.steps = { Work.forceOpen, Work.prepare, Work.interactionSquare, Work.fetchSupplies, Work.approach }

Work.WORK_KINDS = {
    remove_barricade = { before = Work.prepareRemoval, progress = Work.removeProgress, start = Work.startRemoval },
    dismantle = { progress = Work.dismantleProgress, start = Work.startDismantle },
    barricade = { before = Work.prepareBarricade, progress = Work.barricadeProgress, start = Work.startBarricade },
}

function Work.act(ctx, kind, finished, ...)
    if finished then return ... end
    local work = ctx.state.workAction
    if work then return kind.progress(ctx, work) end
    return kind.start(ctx)
end

-- Each step can stop the pass while forwarding its exact result tuple.
function Work.advance(ctx, index, finished, ...)
    if finished then return ... end
    local step = Work.steps[index]
    if step then return Work.advance(ctx, index + 1, step(ctx)) end
    local kind = Work.WORK_KINDS[ctx.commands.workTarget.kind] or Work.WORK_KINDS.barricade
    if kind.before then return Work.act(ctx, kind, kind.before(ctx)) end
    return Work.act(ctx, kind)
end

local function doWork(actor, player, commands, snapshot, state)
    local utility = U()
    local current = utility.nowMs()
    return Work.advance({
        actor = actor, player = player, commands = commands, snapshot = snapshot,
        state = state, utility = utility, current = current, target = commands.workTarget,
    }, 1)
end

local Tactical = {
    patrolOffsets = {
        { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 },
        { 1, 1, diagonal = true }, { -1, 1, diagonal = true },
        { -1, -1, diagonal = true }, { 1, -1, diagonal = true },
    },
    -- The move order serial each companion last reached, keyed weakly.
    arrivedSerials = setmetatable({}, { __mode = "k" }),
    heldSerials = setmetatable({}, { __mode = "k" }),
}

function Tactical.stopAtPost(actor, commands, utility)
    if not utility.stop(actor) then return false, "tactical_stop_rejected" end
    return true, commands.order
end

function Tactical.guardPatrol(actor, commands, snapshot, state, anchor, allowed, utility)
    local current = utility.nowMs()
    local patrolTarget = state.guardPatrolTarget
        and utility.loadedSquare(state.guardPatrolTarget) or nil
    if patrolTarget and SC.Navigation
        and type(SC.Navigation.standingSquareClear) == "function"
        and not SC.Navigation.standingSquareClear(actor, patrolTarget) then
        patrolTarget, state.guardPatrolTarget = nil, nil
    end
    if patrolTarget and utility.distance(actor, patrolTarget) <= 0.8 then
        state.guardPatrolTarget = nil
        state.guardPatrolDue = current + (utility.config("guardPatrolIntervalMs"))
        if not utility.stop(actor) then return false, "guard_patrol_stop_rejected" end
        return true, "guard_patrol_complete"
    end
    if not patrolTarget and current >= (state.guardPatrolDue or 0) then
        local ax, ay, az = utility.position(anchor)
        local radius = math.max(2, math.min(4, math.floor(allowed)))
        local offsets = Tactical.patrolOffsets
        local start = ((state.guardPatrolIndex or utility.stableHash(utility.idOf(actor)))
            % #offsets) + 1
        for step = 0, #offsets - 1 do
            local offset = offsets[((start + step - 1) % #offsets) + 1]
            local reach = offset.diagonal and radius - 1 or radius
            local candidate = utility.gridSquare(ax + offset[1] * reach, ay + offset[2] * reach, az)
            if candidate and SC.Navigation
                and type(SC.Navigation.standingSquareClear) == "function"
                and SC.Navigation.standingSquareClear(actor, candidate) then
                patrolTarget = candidate
                state.guardPatrolTarget = {
                    x = select(1, utility.position(candidate)),
                    y = select(2, utility.position(candidate)),
                    z = select(3, utility.position(candidate)),
                }
                state.guardPatrolIndex = start + step
                break
            end
        end
        if not patrolTarget then
            state.guardPatrolDue = current + (utility.config("guardPatrolIntervalMs"))
            if not utility.stop(actor) then return false, "guard_patrol_stop_rejected" end
            return true, "guard_holding"
        end
    end
    if patrolTarget then
        if not SC.Navigation or type(SC.Navigation.request) ~= "function" then
            return false, "navigation_unavailable"
        end
        return SC.Navigation.request(actor, patrolTarget, "walk", {
            action = "guard_patrol",
            targetSquare = patrolTarget,
            snapshot = snapshot,
        })
    end
    return Tactical.stopAtPost(actor, commands, utility)
end

function Tactical.holdPost(ctx)
    local actor, player, commands, snapshot = ctx.actor, ctx.player, ctx.commands, ctx.snapshot
    local state, rootRuntime, utility = ctx.state, ctx.rootRuntime, ctx.utility
    if commands.handoverShelter then
        local shelter=anchorSquare(commands)
        local handled,reason=false,"shelter_unavailable"
        local point=commands.anchor
        if not shelter and type(point)=='table' and type(point.x)=='number'
            and type(point.y)=='number' and type(point.z)=='number' then
            handled,reason=true,"shelter_unloaded"
        end
        if shelter and SC.Navigation then
            handled,reason=SC.Navigation.request(actor,shelter,"walk",{
                action="handover_shelter",snapshot=snapshot,
                arrivalDistance=0.35,requireSameSquare=true,
            })
        end
        if SC.HandoverRescue and SC.HandoverRescue.navigationResult then
            SC.HandoverRescue.navigationResult(actor,commands.anchor,handled,reason)
        end
        return handled,reason
    end
    if SC.StairCombat then
        local held, why = SC.StairCombat.hold(actor, rootRuntime, snapshot, utility.nowMs())
        if held ~= nil then return held, why end
    end
    local post = SC.GuardPost and SC.GuardPost.forActor(actor, rootRuntime, commands, utility.nowMs())
    if post then
        state.guardPatrolTarget = nil
        if post.withdrawn and SC.GuardPost.release(actor, player, post) then return true, "guard_choke_withdrawal" end
        return SC.GuardPost.move(actor, post, snapshot)
    end
    local anchor = anchorSquare(commands) or utility.squareOf(actor)
    local allowed = commands.order == "guard" and (utility.config("guardRadius")) or 0.7
    if utility.distance(actor, anchor) > allowed then
        state.guardPatrolTarget = nil
        if SC.Navigation and type(SC.Navigation.request) == "function" then
            return SC.Navigation.request(actor, anchor, commandMoveMode(commands, player), {
                action = "return_to_" .. commands.order,
                snapshot = snapshot,
            })
        end
        return false, "navigation_unavailable"
    end
    if commands.order == "guard" then
        return Tactical.guardPatrol(actor, commands, snapshot, state, anchor, allowed, utility)
    end
    return Tactical.stopAtPost(actor, commands, utility)
end

function Tactical.orderedMove(ctx)
    local actor, player, commands, snapshot = ctx.actor, ctx.player, ctx.commands, ctx.snapshot
    local target, utility = ctx.target, ctx.utility
    if commands.expeditionEntryTargets ~= nil then
        if not SC.Navigation or type(SC.Navigation.requestAny) ~= "function" then
            return false, "navigation_unavailable"
        end
        local accepted, reason = SC.Navigation.requestAny(actor,
            commands.expeditionEntryTargets, "walk", {
                action = "expedition_enter_site", snapshot = snapshot,
                ladderExpedition = true,
                preferVerifiedPath = commands.expeditionEntryPortal == true,
                expeditionEntryPortal = commands.expeditionEntryPortal == true,
                expeditionEntryFrom = commands.expeditionEntryFrom,
                targetSignature = commands.expeditionEntryPortal and
                    (commands.expeditionEntryFrom
                        and ("site_entry_threshold:" .. tostring(utility.squareKey(commands.expeditionEntryFrom)))
                        or "site_entry_exterior") or nil,
                doorBashAsLastResort = not commands.expeditionEntryPortal,
                arrivalDistance = 0.35, requireSameSquare = true,
                movementPriority = 60,
            })
        if SC.Expedition.noteEntryBlocked then
            SC.Expedition.noteEntryBlocked(actor, reason, accepted)
        end
        return accepted, reason
    end
    if not SC.Navigation or type(SC.Navigation.request) ~= "function" then
        return false, "navigation_unavailable"
    end
    local expedition = SC.Expedition
    local returnReceipt = expedition and expedition.stalledReturnReceiptFor
        and expedition.stalledReturnReceiptFor(actor, target)
    local exactApproach = commands.expeditionHomeApproach == true or type(returnReceipt) == "table"
    local ok, status = SC.Navigation.request(actor, target, commandMoveMode(commands, player), {
        action = "ordered_move", snapshot = snapshot,
        ladderOrder = commands.recruited == true and commands.expeditionMember ~= true,
        ladderExpedition = commands.expeditionMember == true,
        arrivalDistance = exactApproach and 0.35 or nil,
        requireSameSquare = exactApproach,
        stalledReturnReceipt = returnReceipt,
        continuousApproach = returnReceipt and returnReceipt.shelterPause ~= nil or nil,
        expeditionHomeApproach = commands.expeditionHomeApproach == true,
        doorBashAsLastResort = commands.doorBashAsLastResort == true,
        -- A follower in combat can request priority 80; the mission
        -- leader needs the right of way to get the whole team through.
        movementPriority = commands.expeditionTravelCombat and 90 or nil,
    })
    if not ok and returnReceipt then
        expedition.rejectStalledReturnReceipt(actor, returnReceipt, status)
    end
    if ok and not commands.expeditionCampRally and navigationArrived(actor, target, status) then
        if SC.Expedition
            and SC.Expedition.routeWaypointFor(actor) then
            SC.Expedition.noteRouteWaypointArrived(actor)
        else
            -- Add-on moves read which move order arrived and the order it
            -- left behind (SCCompanionControl).
            Tactical.arrivedSerials[actor] = commands.commandSerial
            Tactical.heldSerials[actor] = nil
            local transitioned, transitionReason = switchToStay(actor, player)
            if not transitioned then return false, transitionReason end
            -- Stay changes this live state in place, so its serial is the new one.
            Tactical.heldSerials[actor] = commands.commandSerial
        end
    end
    return ok, status
end

-- The move order that arrived, and the order serial it left behind.
function Decision.arrivedMoveSerial(actor)
    if not actor then return nil end
    return Tactical.arrivedSerials[actor], Tactical.heldSerials[actor]
end

function Tactical.checkRoom(ctx)
    local actor, player, snapshot, state = ctx.actor, ctx.player, ctx.snapshot, ctx.state
    local target, utility = ctx.target, ctx.utility
    local _, _, actorZ = utility.position(actor)
    local _, _, targetZ = utility.position(target)
    if math.floor(actorZ or 0) ~= math.floor(targetZ or 0) then return false, "room_check_floor_changed" end
    if not SC.Navigation or type(SC.Navigation.request) ~= "function" then
        return false, "navigation_unavailable"
    end
    local ok, status = SC.Navigation.request(actor, target, "sneak", {
        action = "check_room", snapshot = snapshot, orderedFloor = math.floor(targetZ or 0),
    })
    if ok and navigationArrived(actor, target, status) then
        if not state.roomCheckAt then
            if not utility.move(actor, "walk", {
                action = "room_sweep",
                targetSquare = target,
                stableFacing = true,
                orderedFloor = targetZ,
            }) then return false, "room_sweep_rejected" end
            state.roomCheckAt = utility.nowMs()
            state.roomCheckReported = nil
        elseif utility.nowMs() - state.roomCheckAt >= 1500 then
            -- The completion command can fail transiently (for example while
            -- persistence is unavailable). Report once, then retain the
            -- tactical order for a later transition attempt without repeating
            -- the same speech every decision pass.
            if state.roomCheckReported ~= true then
                reportRoomCheck(actor, target, snapshot)
                state.roomCheckReported = true
            end
            local transitioned, transitionReason = finishRoomCheck(actor, player)
            if not transitioned then return false, transitionReason end
            state.roomCheckAt = nil
            state.roomCheckReported = nil
        end
    end
    return ok, status
end

function Tactical.interact(ctx)
    local actor, player, commands, snapshot = ctx.actor, ctx.player, ctx.commands, ctx.snapshot
    local utility = ctx.utility
    if not SC.Navigation then return false, "navigation_unavailable" end
    local pending = commands.pendingInteraction
    local current = utility.nowMs()
    local timedOut = current - (tonumber(pending.startedAt) or current)
        >= (utility.config("interactionOrderTimeoutMs"))
    local objectSquare = utility.squareOf(pending.object)
    if timedOut or not objectSquare then
        local transitioned, transitionReason = finishInteraction(actor, player)
        if not transitioned then return false, transitionReason end
        return false, timedOut and "interaction_timeout" or "interaction_target_removed"
    end
    if utility.distance(actor, pending.object) <= 1.75 then
        if type(SC.Navigation.interact) ~= "function" then return false, "navigation_unavailable" end
        local accepted, status = SC.Navigation.interact(actor, pending.object, pending.action)
        local open, openOk = utility.call(pending.object, "IsOpen")
        if not openOk then open, openOk = utility.call(pending.object, "isOpen") end
        local desiredOpen = pending.action == "open_door"
        local verified = openOk and open == desiredOpen
        local terminalSuccess = accepted == true
            and (status == "done" or status == "already_set" or verified)
        local terminalFailure = accepted ~= true and (status == "invalid_target"
            or status == "locked_door" or status == "obstructed_door"
            or status == "door_open_failed" or status == "door_close_failed"
            or status == "action_rejected" or status == "unsupported_door_action")
        if terminalSuccess or terminalFailure then
            local transitioned, transitionReason = finishInteraction(actor, player)
            if not transitioned then return false, transitionReason end
        end
        return accepted, status
    end
    if type(SC.Navigation.request) ~= "function" then return false, "navigation_unavailable" end
    return SC.Navigation.request(actor, objectSquare,
        commandMoveMode(commands, player), {
        action = "approach_interaction", snapshot = snapshot,
    })
end

function Tactical.work(ctx)
    return doWork(ctx.actor, ctx.player, ctx.commands, ctx.snapshot, ctx.state)
end

Tactical.TACTICAL_ORDERS = {
    work = { run = Tactical.work },
    stay = { run = Tactical.holdPost },
    guard = { run = Tactical.holdPost },
    move_to = { run = Tactical.orderedMove, requiresTarget = true },
    check_room = { run = Tactical.checkRoom, requiresTarget = true },
    interact = { run = Tactical.interact, requiresInteraction = true },
}

function Tactical.run(ctx)
    local commands = ctx.commands
    local order = Tactical.TACTICAL_ORDERS[commands.order]
    if order and not order.requiresTarget and not order.requiresInteraction then
        return order.run(ctx)
    end

    local tactical = commands.tacticalTarget
    local target = tactical and ctx.utility.loadedSquare(tactical)
    if not order or order.requiresTarget and not target
        or order.requiresInteraction and not commands.pendingInteraction then
        return false, "no_tactical_target"
    end
    ctx.target = target
    return order.run(ctx)
end

function Tactical.finish(ctx, okay, ...)
    ctx.actor, ctx.player, ctx.rootRuntime, ctx.commands = nil, nil, nil, nil
    ctx.snapshot, ctx.state, ctx.utility, ctx.target = nil, nil, nil, nil
    ctx.next = Tactical.available
    Tactical.available = ctx
    if not okay then error((...), 0) end
    return ...
end

local function doTactical(actor, player, rootRuntime, commands, snapshot, state)
    -- Keep idle contexts detached from actors and world objects. Taking a
    -- context out of the pool also leaves a reentrant call its own context.
    local ctx = Tactical.available or {}
    Tactical.available = ctx.next
    ctx.next = nil
    ctx.actor, ctx.player, ctx.rootRuntime, ctx.commands = actor, player, rootRuntime, commands
    ctx.snapshot, ctx.state, ctx.utility = snapshot, state, U()
    return Tactical.finish(ctx, pcall(Tactical.run, ctx))
end

Decision._doTacticalForTests = doTactical

-- Both an ordered withdrawal and a combat retreat can use the same verified
-- upward route. The ordinary retreat owns fallback when no ladder is safe.
function Decision.requestLadderRetreat(actor, snapshot)
    local navigation = SC.Navigation
    if not (navigation and navigation.ladderRetreatTarget and navigation.request) then return false end
    local target, link = navigation.ladderRetreatTarget(actor, snapshot)
    if not target or not link then return false end
    return navigation.request(actor, target, "walk", {
        action = "retreat_ladder", snapshot = snapshot, urgent = true,
        ladderRetreat = true, ladderLink = link,
    })
end

local function doRetreat(actor, player, snapshot, commands)
    local fled, ladderReason = Decision.requestLadderRetreat(actor, snapshot)
    if fled then return true, ladderReason end
    if SC.Combat and type(SC.Combat.sharedRetreatTarget) == "function"
        and type(SC.Navigation) == "table" and type(SC.Navigation.request) == "function" then
        local shared, plan = SC.Combat.sharedRetreatTarget(actor, player, snapshot)
        if shared then
            return SC.Navigation.request(actor, shared, "jog", {
                action = "ordered_retreat", snapshot = snapshot, urgent = true,
                escapeSpeedOverride = true, sharedRetreat = plan,
            })
        end
    end
    if SC.Navigation and type(SC.Navigation.retreatTarget) == "function"
        and type(SC.Navigation.request) == "function" then
        local remembered, plan = SC.Navigation.retreatTarget(actor, snapshot)
        if remembered then
            return SC.Navigation.request(actor, remembered, "jog", {
                action = "ordered_retreat", snapshot = snapshot, urgent = true,
                escapeSpeedOverride = true, retreatPlan = plan,
            })
        end
    end
    local escape = snapshot.escapeSquares and snapshot.escapeSquares[1]
    if escape and SC.Navigation and type(SC.Navigation.request) == "function" then
        return SC.Navigation.request(actor, escape.square, "jog", {
            action = "ordered_retreat", snapshot = snapshot, urgent = true,
            escapeSpeedOverride = true,
        })
    end
    if escape then
        local accepted = U().move(actor, "jog", {
            action = "ordered_retreat", targetSquare = escape.square,
            enginePath = true, snapshot = snapshot,
            urgent = true, escapeSpeedOverride = true,
        })
        return accepted == true, accepted and "retreating" or "retreat_rejected"
    end
    local immediate = snapshot.immediateAttackers and snapshot.immediateAttackers[1] or nil
    local known = immediate or (snapshot.threats and snapshot.threats[1])
    local threat = type(known) == "table" and known.actor or known
    if threat == nil then return false, "retreat_direction_unavailable" end
    local accepted = U().move(actor, "jog", {
        action = "ordered_retreat", awayFrom = threat,
        urgent = true, escapeSpeedOverride = true,
    })
    return accepted == true, accepted and "retreating" or "retreat_rejected"
end

local function doPlayerAvoid(actor, player, snapshot)
    if not player or not SC.Navigation
        or type(SC.Navigation.requestAny) ~= "function" then
        return false, "player_avoid_unavailable"
    end
    local ax, ay, az = U().position(actor)
    local px, py = U().position(player)
    if not ax or not px then return false, "player_avoid_position_unavailable" end
    local dx, dy = ax - px, ay - py
    local length = math.sqrt(dx * dx + dy * dy)
    if length < 0.25 then dx, dy, length = 1, 0, 1 end
    local forwardX, forwardY = dx / length, dy / length
    local candidates = {}
    for _, depth in ipairs({ 5, 4, 3 }) do
        for _, flank in ipairs({ 0, 2, -2 }) do
            local square = U().gridSquare(ax + forwardX * depth - forwardY * flank,
                ay + forwardY * depth + forwardX * flank, az)
            if square and U().isSquareFree(square)
                and U().distance(square, player) > length + 1 then
                candidates[#candidates + 1] = square
            end
        end
    end
    if #candidates == 0 then return false, "player_avoid_no_space" end
    return SC.Navigation.requestAny(actor, candidates, "walk", {
        action = "ordered_move", snapshot = snapshot,
        playerAvoidance = true, arrivalDistance = 0.85,
    })
end

local function doSharedAlert(actor, candidate, state)
    local alert = candidate and candidate.detail or nil
    if type(alert) ~= "table" or type(alert.x) ~= "number" or type(alert.y) ~= "number" then
        return false, "invalid_shared_alert"
    end
    local accepted = U().move(actor, "walk", {
        action = "face_alert",
        targetPosition = { x = alert.x, y = alert.y, z = tonumber(alert.z) or 0 },
        stableFacing = true,
        sharedAlert = true,
    })
    if accepted ~= true then return false, "shared_alert_facing_rejected" end
    state.lastHandledAlertTime = tonumber(alert.time)
        or (U().nowMs() - (tonumber(alert.ageMs) or 0))
    return true, "shared_threat_alert"
end

local function callSubsystem(name, actor, callback)
    local safe, handled, reason = U().safeSubsystem(name, actor, callback)
    if not safe then return false, reason end
    return handled == true, reason
end

local function profiledDecisionPhase(name, actor, callback, ...)
    local performance = SC.Performance
    if not performance or type(performance.preciseNowMs) ~= "function"
        or type(performance.record) ~= "function" then return callback(...) end
    local tracing = type(performance.isTracing) == "function"
        and performance.isTracing() == true
    local key = "decision." .. tostring(name)
    local token = tracing and performance.beginScope(key) or nil
    local candidate = name == "delegate" and select(1, ...) or nil
    local kind = type(candidate) == "table" and candidate.kind or nil
    local started = performance.preciseNowMs()
    local followTrace = kind == "follow" and type(performance.beginSlowFollow) == "function"
        and performance.beginSlowFollow(actor, started) or nil
    local values = SC.Call.pack(pcall(callback, ...))
    if token then performance.endScope(token) end
    local ended = performance.preciseNowMs()
    local elapsed = math.max(0, ended - started)
    performance.record(key, tracing and U().idOf(actor) or nil, elapsed)
    if type(kind) == "string" then
        performance.record(key .. "." .. kind, nil, elapsed)
    end
    if followTrace then
        local commands = select(5, ...)
        local reason = values[2]
        if values[1] == true then reason = values[3] end
        performance.endSlowFollow(followTrace, values[1] == true and values[2] == true,
            reason, type(commands) == "table" and commands.expeditionMember == true, ended)
    end
    if values[1] ~= true then error(values[2], 0) end
    return SC.Call.unpack(values, 2, values.n)
end

local function runAutonomy(candidate, actor, player, rootRuntime)
    if not SC.Autonomy or type(SC.Autonomy.update) ~= "function" then
        return false, "autonomy_unavailable"
    end
    return callSubsystem("autonomy", actor, function()
        return SC.Autonomy.update(actor, player, rootRuntime, candidate.detail)
    end)
end
KindRegistration.stock.mental_episode.run = runAutonomy
KindRegistration.stock.grief_response.run = runAutonomy
KindRegistration.stock.purposeful_idle.run = runAutonomy
KindRegistration.stock.joy_response.run = runAutonomy
KindRegistration.stock.social_participant.run = runAutonomy
KindRegistration.stock.ritual.run = runAutonomy

function KindRegistration.stock.medical.run(candidate, actor, player, rootRuntime)
    if not SC.Medical or type(SC.Medical.update) ~= "function" then return false, "medical_unavailable" end
    return callSubsystem("medical", actor, function() return SC.Medical.update(actor, player, rootRuntime) end)
end

function KindRegistration.stock.combat.run(candidate, actor, player, rootRuntime, commands, snapshot, state)
    if type(candidate.detail) == "table" and candidate.detail.humanThreat
        and SC.FactionBehavior
        and type(SC.FactionBehavior.updateHumanCombat) == "function" then
        local handled, reason = callSubsystem("human-combat", actor, function()
            return SC.FactionBehavior.updateHumanCombat(actor, player, rootRuntime,
                candidate.detail.humanThreat, snapshot)
        end)
        if not handled and reason == "hold_fire" and commands.holdFire == true
            and commands.order == "move_to" and snapshot.encircled ~= true
            and (tonumber(snapshot.immediateCount) or #(snapshot.immediateAttackers or {})) == 0 then
            return doTactical(actor, player, rootRuntime, commands, snapshot, state)
        end
        return handled, reason
    end
    if not SC.Combat or type(SC.Combat.update) ~= "function" then return false, "combat_unavailable" end
    return callSubsystem("combat", actor, function() return SC.Combat.update(actor, player, rootRuntime) end)
end

local function runEncounter(candidate, actor, player, rootRuntime)
    if not SC.Encounter or type(SC.Encounter.update) ~= "function" then return false, "encounter_unavailable" end
    return callSubsystem("encounter", actor, function() return SC.Encounter.update(actor, player, rootRuntime) end)
end
KindRegistration.stock.encounter.run = runEncounter

KindRegistration.stock.scavenge.run = runEncounter
function KindRegistration.stock.logistics.run(candidate, actor, player, rootRuntime)
    if not SC.Logistics or type(SC.Logistics.update) ~= "function" then
        return false, "logistics_unavailable"
    end
    return callSubsystem("logistics", actor, function()
        return SC.Logistics.update(actor, player, rootRuntime)
    end)
end

function KindRegistration.stock.downtime.run(candidate, actor, player, rootRuntime, commands, snapshot, state, assessment)
    if not SC.Downtime or type(SC.Downtime.update) ~= "function" then return false, "downtime_unavailable" end
    return callSubsystem("downtime", actor, function()
        local detail = candidate.detail
        local handled, reason = SC.Downtime.update(actor, player, rootRuntime,
            detail and detail.desiredKind, nil, nil, assessment)
        if not handled and detail and detail.stayHabit then state.stayHabitKind = nil end
        return handled, reason
    end)
end

function KindRegistration.stock.needs.run(candidate, actor, player, rootRuntime, commands)
    if not SC.Needs or type(SC.Needs.update) ~= "function" then return false, "needs_unavailable" end
    if SC.Autonomy and type(SC.Autonomy.pauseForNeeds) == "function" then
        local released, why = SC.Autonomy.pauseForNeeds(actor)
        if released ~= true then return true, why or "episode_release_pending" end
    end
    return callSubsystem("needs", actor, function()
        return SC.Needs.update(actor, player, rootRuntime,
            { expeditionTravel = commands.expeditionMoving == true,
                expeditionMember = commands.expeditionMember == true, commands=commands })
    end)
end

function KindRegistration.stock.water_refill.run(candidate, actor, player, rootRuntime, commands)
    if not SC.Needs or type(SC.Needs.refill) ~= "function" then
        return false, "water_refill_unavailable"
    end
    return callSubsystem("water-refill", actor, function()
        return SC.Needs.refill(actor, player, rootRuntime,
            candidate.detail and candidate.detail.mode or "nearby",{commands=commands})
    end)
end

function KindRegistration.stock.base_work.run(candidate, actor, player, rootRuntime)
    if not SC.BaseWork or type(SC.BaseWork.update) ~= "function" then
        return false, "base_work_unavailable"
    end
    if SC.Logistics and type(SC.Logistics.yieldToWork) == "function" then
        local ready, reason = SC.Logistics.yieldToWork(actor)
        if ready ~= true then
            -- Let an exact transfer finish instead of blocking the new
            -- farm/production job on the old transaction's owner token.
            if type(SC.Logistics.update) == "function" then
                return callSubsystem("logistics", actor, function()
                    return SC.Logistics.update(actor, player, rootRuntime)
                end)
            end
            return true, reason or "logistics_release_pending"
        end
    end
    return callSubsystem("base-work", actor, function()
        return SC.BaseWork.update(actor, player, rootRuntime)
    end)
end

function KindRegistration.stock.expedition_delivery.run(candidate, actor, player, rootRuntime)
    if not SC.Expedition then return false, "expedition_delivery_unavailable" end
    return callSubsystem("expedition-delivery", actor, function()
        return SC.Expedition.updateIntegration(actor, player, rootRuntime)
    end)
end

function KindRegistration.stock.force_tool_return.run(candidate, actor, player, rootRuntime, commands, snapshot)
    if not SC.ForceEntry then return false, "force_tool_return_unavailable" end
    return callSubsystem("force-tool-return", actor, function()
        return SC.ForceEntry.returnPending(actor, snapshot)
    end)
end

function KindRegistration.stock.expedition_force_entry.run(candidate, actor, player, rootRuntime, commands, snapshot)
    if not SC.Expedition then return false, "expedition_force_entry_unavailable" end
    return callSubsystem("expedition-force-entry", actor, function()
        return SC.Expedition.updateForceEntry(actor, snapshot)
    end)
end

function KindRegistration.stock.field_work.run(candidate, actor, player)
    if not SC.FieldWork then return false, "field_work_unavailable" end
    return callSubsystem("field-work", actor, function()
        return SC.FieldWork.update(actor, player)
    end)
end

function KindRegistration.stock.expedition_fuel.run(candidate, actor, player, rootRuntime, commands, snapshot)
    if not SC.Expedition then return false, "expedition_fuel_unavailable" end
    return callSubsystem("fuel-expedition",actor,function() return SC.Expedition.updateFuel(actor,snapshot) end)
end

function KindRegistration.stock.departure_preparation.run(candidate, actor, player, rootRuntime)
    if not SC.Expedition
        or type(SC.Expedition.updateDeparturePreparation) ~= "function" then
        return false, "departure_preparation_unavailable"
    end
    return callSubsystem("departure-preparation", actor, function()
        return SC.Expedition.updateDeparturePreparation(actor, rootRuntime)
    end)
end

function KindRegistration.stock.expedition_forage.run(candidate, actor, player)
    if not SC.Expedition then return false, "expedition_forage_unavailable" end
    return callSubsystem("expedition-forage", actor, function()
        return SC.Expedition.updateForage(actor, player)
    end)
end

function KindRegistration.stock.expedition_trap_line.run(candidate, actor, player, rootRuntime)
    if not SC.Expedition then return false, "expedition_trap_line_unavailable" end
    return callSubsystem("expedition-trap-line", actor, function()
        return SC.Expedition.updateTrapLine(actor, player, rootRuntime)
    end)
end

local function runWood(candidate, actor, player, rootRuntime, commands, snapshot)
    if not SC.Expedition or type(SC.Expedition.updateWood) ~= "function" then
        return false, "wood_expedition_unavailable"
    end
    return callSubsystem("wood-expedition", actor, function()
        return SC.Expedition.updateWood(actor, snapshot)
    end)
end
KindRegistration.stock.wood.run = runWood
KindRegistration.stock.wood_preparation.run = runWood

function KindRegistration.stock.fishing_preparation.run(candidate, actor)
    if not SC.Expedition
        or type(SC.Expedition.updateFishingPreparation) ~= "function" then
        return false, "fishing_preparation_unavailable"
    end
    return callSubsystem("fishing-preparation", actor, function()
        return SC.Expedition.updateFishingPreparation(actor)
    end)
end

function KindRegistration.stock.fishing.run(candidate, actor, player, rootRuntime, commands, snapshot)
    if not SC.Fishing or type(SC.Fishing.update) ~= "function" then
        return false, "fishing_unavailable"
    end
    return callSubsystem("fishing", actor, function()
        return SC.Fishing.update(actor, "expedition", candidate.detail,
            player, rootRuntime.snapshot)
    end)
end

function KindRegistration.stock.infection_crisis.run(candidate, actor, player, rootRuntime, commands, snapshot)
    if not SC.InfectionCrisis or type(SC.InfectionCrisis.updateActor) ~= "function" then
        return false, "infection_crisis_unavailable"
    end
    return callSubsystem("infection-crisis", actor, function()
        return SC.InfectionCrisis.updateActor(actor, player, rootRuntime.snapshot)
    end)
end

function KindRegistration.stock.faction.run(candidate, actor, player, rootRuntime)
    if not SC.FactionBehavior or type(SC.FactionBehavior.update) ~= "function" then
        return false, "faction_behavior_unavailable"
    end
    return callSubsystem("faction", actor, function()
        return SC.FactionBehavior.update(actor, player, rootRuntime, candidate.detail)
    end)
end

function KindRegistration.stock.follow.run(candidate, actor, player, rootRuntime, commands, snapshot, state, assessment, followTrace)
    if followTrace then followTrace:mark("follow.preflight") end
    local boarding = type(candidate.detail) == "table" and candidate.detail.mode == "board_vehicle"
    if boarding and SC.Combat and type(SC.Combat.disengage) == "function" then
        local released, why = SC.Combat.disengage(actor,rootRuntime,"player_boarding")
        if released ~= true then return false, why or "combat_withdrawal_pending" end
    end
    if type(candidate.detail) == "table" and candidate.detail.mode == "seek_care"
        and SC.Medical and type(SC.Medical.requestHelp) == "function" then
        pcall(SC.Medical.requestHelp, actor, player)
    end
    return callSubsystem("navigation", actor, function() return doFollow(actor, player, rootRuntime, commands, snapshot, boarding) end)
end

function KindRegistration.stock.tactical.run(candidate, actor, player, rootRuntime, commands, snapshot, state)
    return callSubsystem("navigation", actor, function() return doTactical(actor, player, rootRuntime, commands, snapshot, state) end)
end

function KindRegistration.stock.retreat.run(candidate, actor, player, rootRuntime, commands, snapshot)
    return callSubsystem("navigation", actor, function()
        if type(candidate.detail) == "table"
            and candidate.detail.mode == "player_avoid" then
            return doPlayerAvoid(actor, player, snapshot)
        end
        return doRetreat(actor, player, snapshot, commands)
    end)
end

function KindRegistration.stock.alert.run(candidate, actor, player, rootRuntime, commands, snapshot, state)
    return callSubsystem("navigation", actor, function() return doSharedAlert(actor, candidate, state) end)
end

function KindRegistration.stock.base_alert.run(candidate, actor, player, rootRuntime, commands, snapshot)
    if not SC.BaseAlert or type(SC.BaseAlert.act) ~= "function" then
        return false, "base_alert_unavailable"
    end
    return callSubsystem("base-alert", actor, function()
        return SC.BaseAlert.act(actor, player, candidate.detail, snapshot)
    end)
end

function KindRegistration.stock.conversation.run(candidate, actor, player, rootRuntime, commands, snapshot)
    if not SC.Positioning or type(SC.Positioning.updateConversation) ~= "function" then
        return false, "positioning_unavailable"
    end
    return callSubsystem("positioning", actor, function()
        return SC.Positioning.updateConversation(actor, snapshot)
    end)
end

local function delegate(candidate, actor, player, rootRuntime, commands, snapshot, state, assessment)
    local entry = DECISION_KINDS[candidate.kind]
    if not entry and KindRegistration.dropMissing(candidate.kind) then
        return false, "unknown_decision"
    end
    -- Base hauling and an authored scene may each own a real corpse drag.
    -- Any other subsystem, including a fallback after stalled base work, gets
    -- an actor that has put the body down. Combat is left out: a re-check of
    -- unreachable zombies must not tear down the haul, and a real threat
    -- already cancels base work or makes the hauler drop the body itself.
    local followTrace = candidate.kind == "follow" and SC.Performance
        and SC.Performance.slowFollowTraceFor and SC.Performance.slowFollowTraceFor(actor)
    if followTrace then followTrace:mark("delegate.release_drag") end
    local sceneDrag = candidate.kind == "faction" and SC.Oddballs
        and type(SC.Oddballs.ownsCorpseDrag) == "function"
        and SC.Oddballs.ownsCorpseDrag(actor) == true
    if not (entry and entry.keepsDrag) and not sceneDrag
        and SC.Production and type(SC.Production.releaseDrag) == "function" then
        SC.Call.checkedUnless("decision", "change-task-release-drag", inactiveDragReleaseReasons,
            SC.Production.releaseDrag, actor, "decision_" .. tostring(candidate.kind))
    end
    if not entry or not entry.run then return false, "unknown_decision" end
    return entry.run(candidate, actor, player, rootRuntime, commands, snapshot, state, assessment, followTrace)
end

Decision._delegateForTests = delegate

-- A failed high-safety candidate must never expose the actor to a routine
-- fallback in the same decision pass. If another action already owns the
-- actor, waiting is deliberately side-effect free; otherwise stop translation
-- and keep a visible threat faced while fresh senses choose the next action.
-- The supervisor refuses `begin` for two unrelated reasons: the actor is really
-- unavailable, or queued urgent survival work was just dispatched and the caller
-- must stand down for a cycle.  The second is not a failure -- the companion is
-- already acting on something more important -- so it must not descend the
-- fallback ladder (which would stack a second owner on top of the urgent) or
-- record a safety hold (which would report a stall that never happened).
local function deferredToUrgentWork(reason)
    local supervisor = SC.ActionSupervisor
    if type(supervisor) ~= "table"
        or type(supervisor.containsDeferredStatus) ~= "function" then return false end
    local ok, deferred = pcall(supervisor.containsDeferredStatus, reason)
    return ok and deferred == true
end

Decision._deferredToUrgentWorkForTests = deferredToUrgentWork

local function guardedSafetyHold(actor, snapshot, selected)
    local supervisor = SC.ActionSupervisor
    if type(supervisor) == "table" and type(supervisor.current) == "function" then
        local ok, owner = pcall(supervisor.current, actor)
        if ok and owner ~= nil then
            return true, "safety_wait_owner:" .. tostring(owner.owner or "action")
        end
    end
    local native = SC.NativeActions
    if type(native) == "table" and type(native.activityStatus) == "function" then
        local ok, phase, owner, action = pcall(native.activityStatus, actor)
        if ok and (phase == "active" or phase == "result_pending") then
            return true, "safety_wait_native:" .. tostring(owner or "native")
                .. ":" .. tostring(action or "activity")
        end
    end
    if U().stop(actor) ~= true then return false, "safety_hold_stop_rejected" end
    local record = type(snapshot) == "table"
        and ((snapshot.immediateAttackers or {})[1] or (snapshot.threats or {})[1]) or nil
    if SC.Combat and type(SC.Combat.facingThreat) == "function" then
        record = SC.Combat.facingThreat(actor, snapshot) or record
    end
    local target = type(record) == "table" and (record.actor or record.target) or record
    if target ~= nil then
        -- Failure to raise/focus a weapon does not invalidate the stationary
        -- safety hold; stopping translation is the important invariant.
        U().move(actor, "walk", {
            action = "ready_weapon", facingTarget = target,
            target = target, stableFacing = true, survivalCritical = true,
        })
    end
    return true, "safety_guarded_hold:" .. tostring(selected and selected.kind or "unknown")
end

Decision._guardedSafetyHoldForTests = guardedSafetyHold

-- A tactical hold that combat cannot resolve (for example a zombie visible
-- behind a tall fence that only a large horde can break) must not strand a
-- follower. Once no threat is immediate and the hold has lasted the leash time
-- while the leader walks away, rejoin the leader instead of guarding forever.
-- Survival holds, immediate attackers, encirclement and hostile humans keep the
-- stationary hold unchanged. Consecutive hold ticks form one episode; a gap of
-- more than 1.5 s (another decision acted) starts a new one.
function Decision._safetyLeashCandidate(actor, player, snapshot, selected, candidates,
        commands, state, current)
    local utility = U()
    if state.safetyHoldSince == nil
        or current - (tonumber(state.safetyHoldLastAt) or -math.huge) > 1500 then
        state.safetyHoldSince = current
    end
    state.safetyHoldLastAt = current
    local rank = selected and (selected.safetyRank or safetyRank[selected.safetyTier]) or nil
    if rank ~= safetyRank[Decision.SafetyTier.TACTICAL] then return nil end
    if commands.order ~= "follow" and commands.order ~= "regroup" then return nil end
    if type(snapshot) ~= "table" or snapshot.encircled == true or snapshot.humanThreat ~= nil
        or (tonumber(snapshot.immediateCount) or #(snapshot.immediateAttackers or {})) > 0 then
        return nil
    end
    if current - state.safetyHoldSince
        < (utility.config("decisionSafetyHoldLeashMs")) then return nil end
    local leash = (tonumber(commands.followDistance) or utility.config("followDistance"))
        + (utility.config("decisionSafetyHoldLeashDistance"))
    local leaderDistance = player and tonumber(utility.distance(actor, player)) or nil
    if leaderDistance == nil or leaderDistance <= leash then return nil end
    for _, candidate in ipairs(candidates or {}) do
        if candidate.kind == "follow" then return candidate end
    end
    return nil
end

-- Combat that found nothing it may engage (a far or unreachable zombie, a
-- doctrine that holds fire at that range) is not a failed defense. A
-- follower keeps moving with its leader, and a companion on stay, guard or
-- base duty goes back to its own work instead of aiming for minutes at a
-- zombie behind the fence that it will never fight. Survival combat,
-- immediate attackers, encirclement and hostile humans keep the stationary
-- hold. A badly wounded companion whose only emergency is its own health
-- still follows: alone in an aiming hold is the worse place to be.
local dutyFallbackRanks = { base_work = 4, tactical = 3, scavenge = 2, downtime = 1 }
function Decision._targetlessFollowCandidate(selected, failure, snapshot, candidates, commands)
    if (failure ~= "no_credible_target"
            and failure ~= "safe_barrier_target") or type(selected) ~= "table"
        or selected.kind ~= "combat"
        or (selected.emergency == true and selected.criticalOnly ~= true) then
        return nil
    end
    if type(snapshot) ~= "table" or snapshot.encircled == true or snapshot.humanThreat ~= nil
        or (tonumber(snapshot.immediateCount) or #(snapshot.immediateAttackers or {})) > 0 then
        return nil
    end
    local order = commands.order
    if order == "follow" or order == "regroup" then
        for _, candidate in ipairs(candidates or {}) do
            if candidate.kind == "follow" then return candidate end
        end
        return nil
    end
    if not ownTaskOrders[order] then return nil end
    local best, bestRank
    for _, candidate in ipairs(candidates or {}) do
        local rank = dutyFallbackRanks[candidate.kind]
        if rank and (bestRank == nil or rank > bestRank) then best, bestRank = candidate, rank end
    end
    return best
end

-- Navigation can resume a road leg if Combat finds no reachable target. A
-- returning scout can also resume its leg when Combat verifies a safe exit.
function Decision._unscoredExpeditionMoveCandidate(selected, failure,
        candidates, commands)
    if type(selected) ~= "table" or selected.kind ~= "combat"
        or type(commands) ~= "table"
        or commands.order ~= "move_to"
        or commands.tacticalTarget == nil then return nil end
    if failure ~= "scout_return_clear"
        and ((failure ~= "no_threat" and failure ~= "no_credible_target")
            or type(commands.expeditionTravelCombat) ~= "table") then return nil end
    for _, candidate in ipairs(candidates or {}) do
        if candidate.kind == "tactical" then return candidate end
    end
    return nil
end

-- Bounded evidence for an otherwise silent stationary hold: which decision
-- failed, why, how close the danger and the leader are, and for how long.
function Decision._noteSafetyHold(actor, player, snapshot, kind, failure, state, current, outcome,
        order)
    local utility = U()
    -- The threat list is in scan order, not distance order, so the first entry
    -- is whichever square the sweep reached first. Reporting it as "nearest"
    -- made a hold look correct that was not: a companion being bitten by two
    -- zombies was recorded with the closest threat 24 tiles away, because that
    -- was simply the first one found. Measure the minimum.
    local nearest
    for _, threat in ipairs(type(snapshot) == "table" and snapshot.threats or {}) do
        local distance = tonumber(type(threat) == "table" and threat.distance) or nil
        if distance == nil then
            local squared = tonumber(type(threat) == "table" and threat.distanceSq) or nil
            distance = squared ~= nil and squared >= 0 and math.sqrt(squared) or nil
        end
        if distance ~= nil and (nearest == nil or distance < nearest) then nearest = distance end
    end
    local leader = player and tonumber(utility.distance(actor, player)) or nil
    local needsState = kind == "needs" and SC.Needs
        and type(SC.Needs.peek) == "function" and SC.Needs.peek(actor) or nil
    local hunger = kind == "needs" and tonumber(needsState and needsState.hunger)
        or nil
    local thirst = kind == "needs" and tonumber(needsState and needsState.thirst)
        or nil
    utility.diagnostic("safety-hold", actor,
        "kind=" .. tostring(kind or "unknown")
            .. " failure=" .. tostring(failure or "none")
            .. " outcome=" .. tostring(outcome or "held")
            .. " threats=" .. tostring(type(snapshot) == "table"
                and tonumber(snapshot.threatCount) or 0)
            .. " immediate=" .. tostring(type(snapshot) == "table"
                and tonumber(snapshot.immediateCount) or 0)
            .. " nearest=" .. (nearest and string.format("%.1f", nearest) or "none")
            .. " leader=" .. (leader and string.format("%.1f", leader) or "none")
            .. (kind == "needs" and (" hunger="
                .. (hunger and string.format("%.0f%%", hunger * 100) or "unknown")
                .. " thirst="
                .. (thirst and string.format("%.0f%%", thirst * 100) or "unknown")) or "")
            .. " heldMs=" .. tostring(math.floor(current
                - (tonumber(state.safetyHoldSince) or current)))
            .. " order=" .. tostring(order or "unknown"))
end

local function candidateInterval(candidate)
    local entry = DECISION_KINDS[candidate.kind]
    local interval = entry and entry.interval
    if not interval then return 250 end
    local rule = candidate.emergency and interval.emergency or interval
    return rule.configKey and U().config(rule.configKey) or rule.default
end

local retainedApproachKinds = {
    force_tool_return = true, expedition_force_entry = true,
    logistics = true, infection_crisis = true, encounter = true,
    scavenge = true, downtime = true, needs = true, water_refill = true,
    base_work = true, expedition_delivery = true, fishing = true,
    expedition_trap_line = true, expedition_forage = true,
    fishing_preparation = true, wood = true, wood_preparation = true,
    departure_preparation = true,
    faction = true, purposeful_idle = true,
    field_work = true,
    joy_response = true, ritual = true,
}

local function candidateDue(actor, candidate, current)
    if addonOffers and candidate.detail and candidate.detail.receipt
        and SC.StableValue.isAddonKind(candidate.kind) then return true end
    return U().isDue(actor, "decision_" .. candidate.kind, candidateInterval(candidate), current)
end

function Decision._siteRouteDue(actor, candidate, commands, current)
    if candidate.kind ~= "scavenge" and candidate.kind ~= "encounter" then return false end
    local siteId = commands.scavengeSite and commands.scavengeSite.buildingId
    local encounter = SC.Encounter
    if commands.scavenge ~= true or commands.scavengeMissionId == nil or siteId == nil
        or commands.scavengeTargetContainer ~= nil or commands.order == "regroup" or commands.order == "retreat"
        or not encounter or type(encounter.peek) ~= "function" then return false end
    local state = encounter.peek(actor)
    local selection = state and not state.task and state.selectionJob or nil
    local access = selection and selection.siteRouteAccess
    local survey = selection and selection.routeBatch and selection.routeSurvey
        and selection.routeSurvey.navigationChoice
    if not survey or survey.winnerId or survey.failedReason or not access or access.siteId ~= siteId
        or selection.scavengeMissionId ~= commands.scavengeMissionId
        or selection.scavengeRequestedCategory ~= commands.scavengeRequestedCategory
        or selection.commandSerial ~= (tonumber(commands.commandSerial) or 0) then return false end
    -- An existing proof gets more of the normal decision beats while discovery,
    -- new shortlists and inventory transfers keep their existing cadence.
    return U().isDue(actor, "decision_site_route", 125, current)
end

-- speechOnly: the companion is busy with an owned activity or a pause, so the
-- silent hand signal (which moves and holds it) is not available. When that
-- signal would have been the right warning, a busy companion stays quiet
-- instead of shouting, leaving the episode for when it is free.
local function warnAboutThreat(actor, snapshot, commands, state, current, speechOnly)
    -- A resident who has just called the camp alarm has said it already.
    if SC.BaseAlert and type(SC.BaseAlert.voiced) == "function"
        and SC.BaseAlert.voiced(actor, current) then return end
    local count = tonumber(snapshot.threatCount) or #(snapshot.threats or {})
    if count <= 0 then
        if state.threatClearAt == nil then state.threatClearAt = current end
        if current - state.threatClearAt
            >= (U().config("threatWarningClearMs")) then
            state.lastWarnedThreat = nil
            state.lastThreatBand = nil
            state.lastThreatBandRank = nil
        end
        return
    end
    state.threatClearAt = nil
    local strongest = type(snapshot.threats) == "table" and snapshot.threats[1] or nil
    local threat = strongest and strongest.actor or nil
    local dangerTopic, band, bandRank = "danger.zombie", "one", 1
    if SC.Dialogue and type(SC.Dialogue.threatTopic) == "function" then
        dangerTopic, band, bandRank = SC.Dialogue.threatTopic("danger", count)
    end
    local immediate = tonumber(snapshot.immediateCount) or #(snapshot.immediateAttackers or {})
    local escalated = bandRank > (tonumber(state.lastThreatBandRank) or 0)
    -- Sitting wall zombies are live contacts, even if their floor flag is set.
    -- The unusual posture earns one callout per zombie, by whichever companion
    -- speaks first. Close contact stays with combat's own bark, a crowd or a
    -- band that has risen since the last warning keeps its own warning, and
    -- the party cooldown below still applies, so it never sets off a chorus.
    local sittingThreat
    for _, candidate in ipairs(snapshot.threats or {}) do
        if candidate.posture == "sitting" and candidate.visible == true
            and (tonumber(candidate.distanceSq) or math.huge) <= 64 then
            sittingThreat = candidate
            break
        end
    end
    local sittingFresh = sittingThreat ~= nil and immediate == 0 and bandRank <= 3
        and not (escalated and state.lastThreatBandRank ~= nil)
        and lastSittingCallout ~= sittingThreat.actor
        and current - (state.lastSittingWarningAt or -math.huge) >= 30000
    if sittingFresh then
        dangerTopic = "danger.sitting"
        threat = sittingThreat.actor
    end
    -- The senses ranking can swap the first entry between nearby zombies every
    -- perception tick. Cool down the warning category, not the object identity;
    -- otherwise each swap restarts the same freeze hand signal and looks like an
    -- endless raised-hand loop. A genuinely higher danger band still bypasses it.
    if current < (state.nextThreatWarningAt or 0) and not escalated
        and not sittingFresh then return end
    -- Once this actor has acknowledged a continuous visible-threat episode,
    -- elapsed cooldown alone must not make the same pack feel newly discovered.
    -- A higher band still gets one immediate escalation warning; ordinary
    -- warnings resume only after the configured threat-free reset window.
    if state.lastThreatBandRank ~= nil and not escalated
        and not sittingFresh then return end
    local player = snapshot.player and snapshot.player.actor or nil
    local threatDistance = threat and U().distance(actor, threat) or 0
    local quietPreferred = immediate == 0
        and not sittingFresh
        and threatDistance > (U().config("dangerSignalImmediateRadius"))
        and threatDistance <= (U().config("dangerSignalMaxThreatDistance"))
        and player ~= nil
        and U().distance(actor, player) <= (U().config("dangerSignalMaxDistance"))
        and U().canSee(player, actor)
        and (tonumber(snapshot.player and snapshot.player.danger) or 0) <= 0
    if speechOnly == true and quietPreferred then return end
    state.lastWarnedThreat = threat
    state.lastThreatBand = band
    state.lastThreatBandRank = bandRank
    state.nextThreatWarningAt = current + (U().config("threatWarningCooldownMs"))
    -- Immediate contact is resolved in the same decision by Combat. Reserving
    -- the overhead line lets the more useful Engage or Fall back bark describe
    -- the action instead of first showing a generic warning and then replacing
    -- it. Distant contacts retain the existing hand signal or warning.
    if immediate > 0 then return end
    if current - lastGroupThreatWarningAt
        < (U().config("threatWarningGroupCooldownMs"))
        and not (escalated and band == "horde") then return end
    lastGroupThreatWarningAt = current
    if sittingFresh then
        lastSittingCallout = threat
        state.lastSittingWarningAt = current
    end
    local quietSignal = quietPreferred
    local recognitionCandidate = count == 1 and threat and SC.Quirks
        and type(SC.Quirks.recognitionCandidate) == "function"
        and SC.Quirks.recognitionCandidate(actor, threat, snapshot, commands, current) or nil
    local recognitionSpoken = false
    if quietSignal then
        local signalled = U().move(actor, "walk", {
            action = "hand_signal",
            emote = "freeze",
            target = threat,
            facingTarget = threat,
            faceTargetBeforeEmote = true,
            stableFacing = true,
            silent = true,
        })
        if signalled ~= true then
            quietSignal = false
        else
            if recognitionCandidate and SC.Quirks
                and type(SC.Quirks.speakRecognition) == "function" then
                recognitionSpoken = SC.Quirks.speakRecognition(
                    actor, recognitionCandidate, commands, current) == true
            end
            if not recognitionSpoken and SC.Dialogue
                and type(SC.Dialogue.say) == "function" then
                local signalTopic = SC.Dialogue.threatTopic("signal", count)
                SC.Dialogue.say(actor, signalTopic, nil, nil, {
                    recentLimit = 4,
                    salt = tostring(current) .. ":" .. tostring(count),
                })
            end
        end
    end
    if not quietSignal then
        if recognitionCandidate and SC.Quirks
            and type(SC.Quirks.speakRecognition) == "function" then
            recognitionSpoken = SC.Quirks.speakRecognition(
                actor, recognitionCandidate, commands, current) == true
        end
        if not recognitionSpoken and SC.Dialogue and type(SC.Dialogue.say) == "function" then
            SC.Dialogue.say(actor, dangerTopic, nil, nil,
                { fallback = U().text("IGUI_SC_Threat_Warning", "Zombie! Watch out!") })
        elseif not recognitionSpoken then
            U().say(actor, U().text("IGUI_SC_Threat_Warning", "Zombie! Watch out!"))
        end
    end
    local x, y, z = U().position(threat or actor)
    if x and SC.Senses and type(SC.Senses.hear) == "function" then
        pcall(SC.Senses.hear, actor, x, y, z, 24, 18, "companion_alert")
    end
    local actorX, actorY, actorZ = U().position(actor)
    if not quietSignal and actorX and type(addSound) == "function" then
        local radius = U().config("threatWarningSoundRadius")
        pcall(addSound, actor, actorX, actorY, actorZ, radius, 12)
    end
    if quietSignal then
        local native = SC.NativeActions
        if type(native) == "table" and type(native.beginPacing) == "function" then
            local holdMs = U().config("dangerSignalHoldMs")
            pcall(native.beginPacing, actor, "threat_signal", {
                minimumMs = holdMs,
                maximumMs = holdMs,
                lookChancePercent = 0,
                interruptForFollow = false,
                holdReason = "threat_signal",
            })
        end
    end
    return quietSignal
end
Decision._warnAboutThreatForTests = warnAboutThreat

local function warnAboutHeardThreat(actor, snapshot, state, current)
    local visibleCount = tonumber(snapshot.threatCount) or #(snapshot.threats or {})
    if visibleCount > 0 then return end
    local heard = type(snapshot.lastHeardDanger) == "table" and snapshot.lastHeardDanger
        or type(snapshot.heardThreats) == "table" and snapshot.heardThreats[1]
        or nil
    if not heard then return end
    local heardAt = tonumber(heard.heardAt) or (current - (tonumber(heard.ageMs) or 0))
    if current - heardAt > (U().config("heardThreatMemoryMs")) then return end
    if SC.Dialogue and type(SC.Dialogue.lastSpokenAt) == "function"
        and current - SC.Dialogue.lastSpokenAt(actor) < 3000 then return end
    if current < (state.nextHeardThreatWarningAt or 0) then return end
    if heardAt <= (state.lastWarnedHeardAt or -math.huge) then return end

    state.lastWarnedHeardAt = heardAt
    state.nextHeardThreatWarningAt = current
        + (U().config("heardThreatWarningCooldownMs"))
    if SC.Dialogue and type(SC.Dialogue.say) == "function" then
        SC.Dialogue.say(actor, "danger.heard", nil, nil, {
            fallback = "*listens* I heard a walker.",
            recentLimit = 4,
            salt = tostring(current) .. ":" .. tostring(heard.direction or "unknown"),
        })
    else
        U().say(actor, "*listens* I heard a walker.")
    end
end

local function survivalNeedsImmediateControl(snapshot, assessment, needs, commands, actor, player)
    snapshot = type(snapshot) == "table" and snapshot or {}
    local immediate = tonumber(snapshot.immediateCount)
        or #(snapshot.immediateAttackers or {})
    local playerDanger = type(snapshot.player) == "table"
        and tonumber(snapshot.player.danger) or 0
    return immediate > 0 or humanThreatUrgent(snapshot, commands, actor, player)
        or Decision._engagementPressure(snapshot) >= 1.5
        or playerDanger > 0 or commands.order == "retreat"
        or assessment.downed == true
        or assessment.critical == true and ((tonumber(snapshot.threatCount) or #(snapshot.threats or {})) > 0
            or assessment.needsBandageChange == true or (tonumber(assessment.dirtyBandages) or 0) > 0)
        or (tonumber(assessment.bleedingCount) or 0) > 0
        or type(needs) == "table" and needs.emergency == true
end

function nonMedicalSurvivalNeedsImmediateControl(snapshot, needs, commands, actor, player)
    snapshot = type(snapshot) == "table" and snapshot or {}
    local immediate = tonumber(snapshot.immediateCount)
        or #(snapshot.immediateAttackers or {})
    local playerDanger = type(snapshot.player) == "table"
        and tonumber(snapshot.player.danger) or 0
    return immediate > 0 or humanThreatUrgent(snapshot, commands, actor, player)
        or Decision._engagementPressure(snapshot) >= 1.5
        or playerDanger > 0 or commands.order == "retreat"
        or type(needs) == "table" and needs.emergency == true
end

local function ownerNeedsImmediatePreemption(owner, snapshot, assessment, needs, commands,
        policyEmergency, actor, player, nativeAction)
    if not policyEmergency and withdrawingToPlayerVehicle(actor,player,commands,snapshot,assessment,needs) then
        if owner == "combat" then return true end
        -- Continue the exact door approach/seat transaction despite distant
        -- combat pressure. Fresh contact or urgent care still interrupts above.
        if owner == "vehicle" then return false end
    end
    if owner == "combat-loadout" or owner == "weapon_equip" then
        return (SC.Combat and SC.Combat.weaponInReach
                and SC.Combat.weaponInReach(actor, snapshot)) == true
            or assessment.downed == true or assessment.critical == true
            or (tonumber(assessment.bleedingCount) or 0) > 0
            or type(needs) == "table" and needs.emergency == true
            or commands.order == "retreat"
            or withdrawingToPlayerVehicle(actor, player, commands, snapshot, assessment, needs)
    end
    if owner == "drive" then
        -- Foot combat contacts do not transfer control from a seated driver.
        -- Medical, needs and explicit control emergencies still park the car;
        -- an actual zombie grab is handled by the runtime's grabbed branch.
        return assessment.downed == true or assessment.critical == true
            or (tonumber(assessment.bleedingCount) or 0) > 0
            or type(needs) == "table" and needs.emergency == true
            or commands.order == "retreat" or policyEmergency == true
    end
    if (owner == "native" or owner == "combat")
        and (nativeAction == "reload" or nativeAction == "unjam") then
        -- Servicing a firearm is part of fighting. Repeated distant sightings
        -- must not replace that action with a survival reassessment every tick.
        -- Contact, urgent medical needs and explicit withdrawal still preempt.
        local immediate = tonumber(snapshot.immediateCount)
            or #(snapshot.immediateAttackers or {})
        return immediate > 0 or humanThreatUrgent(snapshot, commands, actor, player)
            or assessment.downed == true or assessment.critical == true
            or (tonumber(assessment.bleedingCount) or 0) > 0
            or needs and needs.emergency == true or commands.order == "retreat"
            or policyEmergency == true
            or (snapshot.player and (tonumber(snapshot.player.danger) or 0) > 0)
            or withdrawingToPlayerVehicle(actor, player, commands, snapshot, assessment, needs)
    end
    -- Eating/drinking resolves the very hunger/thirst emergency that selected
    -- it. Restarting that timed action every beat prevents its effects from
    -- ever committing; independent danger or medical pressure still interrupts.
    if owner == "needs" then
        return survivalNeedsImmediateControl(snapshot, assessment, nil, commands, actor, player)
            or policyEmergency == true
    end
    local urgent = survivalNeedsImmediateControl(snapshot, assessment, needs, commands, actor, player)
    -- Bleeding/critical assessment is the reason a medical owner exists. Treating
    -- it as a fresh survival interrupt made emergency self-care cancel its own rip
    -- and bandage animations every decision tick. Only independent pressure may
    -- preempt an already-active medical transaction.
    if urgent and owner == "medical" and policyEmergency ~= true
        and not nonMedicalSurvivalNeedsImmediateControl(snapshot, needs, commands, actor, player) then
        return false
    end
    return urgent or policyEmergency == true
end

Decision._ownerNeedsImmediatePreemptionForTests = ownerNeedsImmediatePreemption

local function factionNeedsImmediateControl(actor, player, snapshot, commands)
    if commands.recruited or not SC.FactionBehavior
        or type(SC.FactionBehavior.intentFor) ~= "function" then return false end
    local ok, intent = pcall(SC.FactionBehavior.intentFor, actor, player, snapshot)
    return ok and type(intent) == "table"
        and (intent.mode == "hostile" or intent.mode == "bandit_human"
            or intent.mode == "bandit_night_defend"
            or intent.mode == "extortion_raid_combat" and intent.humanThreat
                and intent.humanThreat.visible == true)
end

local function pacingFollowMustMove(actor, player, commands, record)
    if type(record) == "table" and record.interruptForFollow == false then return false end
    if commands.order ~= "follow" and commands.order ~= "regroup" then return false end
    if not player then return false end
    local moving, movingOk = U().call(player, "isMoving")
    local slack = U().config("actionPacingFollowSlack")
    local limit = math.max(3, tonumber(commands.followDistance) or 3) + slack
    return U().distance(actor, player) > limit or (movingOk and moving == true
        and U().distance(actor, player) > math.max(2, limit - 1.5))
end

local function queueUrgentReassessment(actor, state, source)
    local service = SC.ActionSupervisor
    if type(service) ~= "table" or type(service.queueUrgent) ~= "function" then
        return false, "urgent_queue_unavailable"
    end
    return service.queueUrgent(actor, {
        owner = "decision", action = "survival_reassess",
        priority = service.Priority and service.Priority.SURVIVAL or 100,
        targetKey = "actor:" .. tostring(U().idOf(actor) or actor),
        reason = "survival_priority_waiting_for_owner",
        detail = { source = source },
        dispatch = function()
            -- The concrete survival action is deliberately selected on the
            -- next decision pass from fresh senses.  This callback is the
            -- observable hand-off from the former non-cancellable owner.
            state.current, state.currentKey, state.quietHold = "urgent", "urgent_reassessment", nil
            state.intent = "survival_reassess_released"
            state.urgentReleasedAt = U().nowMs()
            state.lastHandledAt = 0
            return true, "survival_reassess_dispatched", { source = source }
        end,
    })
end

local function ownedTokenIntent(ctx)
    return tostring(ctx.token.owner) .. ":" .. tostring(ctx.token.action)
end

local function pollChefHeat(ctx)
    return SC.ChefWork.pollOutdoorHeat, ctx.actor
end

local function pollCombatLoadout(ctx)
    return SC.Combat.updateWeaponEquip, ctx.actor, ctx.rootRuntime
end

local function pollMedical(ctx)
    return SC.Medical.update, ctx.actor, ctx.player, ctx.rootRuntime or {}
end

local function pollDeparturePreparation(ctx)
    return SC.Expedition.updateDeparturePreparation, ctx.actor, ctx.rootRuntime or {}
end

local function pollRadioWork(ctx)
    return SC.BaseWork.update, ctx.actor, ctx.player, ctx.rootRuntime or {}
end

local function releaseFinishedPoll(safe, handled)
    return safe and handled ~= true
end

-- Controllers above the rollback marker may finish or reconcile owned work.
-- Downtime and radio yielding must stay below that marker.
local DECISION_OWNERS = {
    {
        owner = "chef-heat",
        applies = function()
            return SC.ChefWork and SC.ChefWork.pollOutdoorHeat
        end,
        label = "chef-heat",
        poll = pollChefHeat,
        current = "activity",
        currentKey = "chef-heat",
        failedIntent = "chef_heat_update_failed",
        release = releaseFinishedPoll,
    },
    {
        owner = "combat-loadout",
        applies = function()
            return SC.Combat and type(SC.Combat.updateWeaponEquip) == "function"
        end,
        label = "combat-loadout",
        poll = pollCombatLoadout,
        current = "activity",
        currentKey = "combat-loadout",
        failedIntent = "equip_update_failed",
        release = releaseFinishedPoll,
    },
    {
        owner = "medical",
        applies = function(ctx)
            -- A healthy helper still owns its patient's procedure.
            return SC.Medical and type(SC.Medical.peek) == "function"
                and SC.Medical.peek(ctx.actor) and type(SC.Medical.update) == "function"
        end,
        label = "medical",
        poll = pollMedical,
        current = "medical",
        currentKey = "medical",
        intent = "owned_medical_polled",
        failedIntent = "owned_medical_poll_failed",
        release = function(safe, handled, ctx)
            return safe and handled ~= true and not SC.Medical.peek(ctx.actor)
        end,
    },
    {
        owner = "logistics",
        applies = function(ctx)
            -- Preparation owns transfer through verification and reconciliation.
            return SC.Expedition and type(SC.Expedition.departurePreparationFor) == "function"
                and type(SC.Expedition.updateDeparturePreparation) == "function"
                and SC.Expedition.departurePreparationFor(ctx.actor) ~= nil
        end,
        label = "departure-preparation",
        poll = pollDeparturePreparation,
        current = "departure_preparation",
        currentKey = "departure_preparation",
        intent = "preparing_loadout",
        failedIntent = "departure_preparation_failed",
    },
    {
        applies = function(ctx) return ctx.token.rollbackObligation ~= nil end,
        current = "activity",
        currentKey = "owned_rollback",
        intent = ownedTokenIntent,
    },
    {
        owner = "downtime",
        applies = function()
            return SC.Downtime and type(SC.Downtime.update) == "function"
        end,
        hold = function(ctx)
            return SC.Downtime.holdOwned(ctx.actor, ctx.player, ctx.commands, ctx.state,
                ctx.current, ctx.rootRuntime, ctx.snapshot, ctx.assessment)
        end,
    },
    {
        owner = "radio_work",
        applies = function(ctx)
            -- Poll the radio job while its child typing pose owns the actor.
            return ctx.commands.order == "base_duty"
                and SC.BaseWork and type(SC.BaseWork.update) == "function"
        end,
        label = "radio-work",
        poll = pollRadioWork,
        current = "base_work",
        currentKey = "base_work",
        intent = "radio_work_listening",
        failedIntent = "radio_work_poll_failed",
    },
    {
        applies = function(ctx)
            local token = ctx.token
            return token.owner == "player_control"
                or token.phase == "committing" or token.phase == "verifying"
        end,
        current = "activity",
        currentKey = "owned_supervision",
        intent = ownedTokenIntent,
    },
}

local function holdDecisionOwner(entry, ctx)
    if entry.hold then return entry.hold(ctx) end
    local intent
    if entry.poll then
        local safe, handled, reason = U().safeSubsystem(entry.label, ctx.actor, entry.poll(ctx))
        if entry.release and entry.release(safe, handled, ctx) then return false end
        intent = safe and (reason or entry.intent) or entry.failedIntent
    else
        intent = entry.intent(ctx)
    end
    local state = ctx.state
    state.current = entry.current
    state.currentKey = entry.currentKey
    state.intent = intent
    state.lastHandledAt = ctx.current
    return true, state.intent
end

local OwnedActivity = {}

function OwnedActivity.borrow(actor, player, snapshot, assessment, needs, commands, state, current, rootRuntime)
    local ctx = OwnedActivity.spare or {}
    OwnedActivity.spare, ctx.next = ctx.next, nil
    ctx.actor, ctx.player, ctx.snapshot, ctx.assessment = actor, player, snapshot, assessment
    ctx.needs, ctx.commands, ctx.state, ctx.current = needs, commands, state, current
    ctx.rootRuntime, ctx.native = rootRuntime, SC.NativeActions
    return ctx
end

function OwnedActivity.finish(ctx, okay, ...)
    -- Release the context before returning or rethrowing. A nested call
    -- borrows another slot and can never overwrite the outer decision.
    ctx.actor, ctx.player, ctx.snapshot, ctx.assessment = nil, nil, nil, nil
    ctx.needs, ctx.commands, ctx.state, ctx.current, ctx.rootRuntime = nil, nil, nil, nil, nil
    ctx.native, ctx.activityKnown, ctx.nativePhase, ctx.nativeOwner, ctx.nativeName = nil, nil, nil, nil, nil
    ctx.factionEmergency, ctx.urgent, ctx.alarm, ctx.alarmDirective = nil, nil, nil, nil
    ctx.raidDefersNeeds, ctx.supervisedOwner, ctx.token, ctx.ownerEntry = nil, nil, nil, nil
    ctx.needsTransfer = nil
    ctx.next, OwnedActivity.spare = OwnedActivity.spare, ctx
    if not okay then error((...), 0) end
    return ...
end

function OwnedActivity.yield()
    return false
end

function OwnedActivity.held(ctx)
    if ctx.needsTransfer then return true, ctx.state.intent, true end
    return true, ctx.state.intent
end

function OwnedActivity.delegateOwner(ctx)
    return holdDecisionOwner(ctx.ownerEntry, ctx)
end

function OwnedActivity.resumeDowntime(ctx)
    if SC.Downtime and type(SC.Downtime.resumeFollow) == "function" then
        U().safeSubsystem("downtime", ctx.actor, SC.Downtime.resumeFollow,
            ctx.actor, ctx.player, ctx.snapshot, ctx.current)
    end
end

function OwnedActivity.prepareUrgency(ctx)
    local actor, player, snapshot = ctx.actor, ctx.player, ctx.snapshot
    -- A hostile household must evaluate before a medical owner can mask it.
    ctx.factionEmergency = factionNeedsImmediateControl(actor, player, snapshot, ctx.commands)
    ctx.urgent = survivalNeedsImmediateControl(snapshot, ctx.assessment, ctx.needs,
        ctx.commands, actor, player) or ctx.factionEmergency
end

function OwnedActivity.pauseEpisode(ctx)
    local autonomy, actor, commands, needs = SC.Autonomy, ctx.actor, ctx.commands, ctx.needs
    local episode = autonomy and autonomy.episodeStatus and autonomy.episodeStatus(actor)
    local campNeeds = commands.order == "base_duty" and not commands.expeditionMember
        and not commands.expeditionMoving and SC.BaseLife and SC.BaseLife.isInside(actor)
        and needs and (needs.hungry or needs.thirsty or needs.mealInProgress)
    if episode and not episode.paused and campNeeds and not ctx.urgent
        and type(autonomy.pauseForNeeds) == "function" then
        local released, why = autonomy.pauseForNeeds(actor)
        if released == true then return OwnedActivity.yield end
        local state = ctx.state
        state.current, state.currentKey = "mental_episode", "episode_release_pending"
        state.intent, state.lastHandledAt = why or "episode_release_pending", ctx.current
        return OwnedActivity.held
    end
end

function OwnedActivity.prepareCampAlarm(ctx)
    local alarm = ctx.commands.order == "base_duty" and SC.BaseAlert
        and type(SC.BaseAlert.preempts) == "function"
        and SC.BaseAlert.preempts(ctx.actor, ctx.current) == true
    ctx.alarm = alarm
    ctx.alarmDirective = alarm and type(SC.BaseAlert.directiveFor) == "function"
        and SC.BaseAlert.directiveFor(ctx.actor, ctx.current) or nil
end

function OwnedActivity.alarmPreempts(ctx, owner)
    -- The alarm interrupts chores, downtime and meals. Treatment, driving
    -- and the player's own control retain their lease.
    if not ctx.alarm or owner == "medical" or owner == "player_control"
        or owner == "drive" then return false end
    local directive, needs = ctx.alarmDirective, ctx.needs
    if owner == "needs" and directive
        and directive.mode ~= "fall_back" and directive.level ~= "fall_back" then
        if needs and needs.emergency == true then return false end
        -- A low contact should not cancel a meal that would immediately win
        -- the scored decision and start again.
        local ownScore = adjustedDecisionScore(ctx.actor, ctx.snapshot, ctx.commands, "needs",
            needsDecisionScore(needs, true), false)
        local alarmScore = adjustedDecisionScore(ctx.actor, ctx.snapshot, ctx.commands, "base_alert",
            directive.score or 0, false, directive)
        return alarmScore >= ownScore
    end
    return true
end

function OwnedActivity.emergencyExit(ctx)
    if SC.Vehicle and SC.Vehicle.finishEmergencyExit
        and SC.Vehicle.finishEmergencyExit(ctx.actor, ctx.snapshot) == true then
        ctx.state.intent = "emergency_vehicle_exit"
        return OwnedActivity.held
    end
end

function OwnedActivity.supervised(ctx)
    local actor, player, snapshot = ctx.actor, ctx.player, ctx.snapshot
    local assessment, needs, commands = ctx.assessment, ctx.needs, ctx.commands
    ctx.raidDefersNeeds = raidDefersRoutineNeeds(actor, commands, needs)
    if not SC.ActionSupervisor or type(SC.ActionSupervisor.current) ~= "function" then return end

    local token = SC.ActionSupervisor.current(actor)
    if not token then return end
    ctx.supervisedOwner = token.owner
    local urgent = ownerNeedsImmediatePreemption(
        token.owner, snapshot, assessment, needs, commands, ctx.factionEmergency, actor, player)
        or OwnedActivity.alarmPreempts(ctx, token.owner)
        or ctx.raidDefersNeeds and token.owner == "needs"
        or token.owner == "radio_work" and type(needs) == "table"
            and (needs.active or needs.hungry or needs.thirsty or needs.peeDue)
    ctx.urgent = urgent
    local serialChanged = token.owner == "downtime"
        and type(token.metadata) == "table"
        and tonumber(token.metadata.commandSerial) ~= (tonumber(commands.commandSerial) or 0)
    -- The generic native hold runs before scored leave policy. A reissued
    -- authored order must release its previous timer here, even if the
    -- behavior kind is the same at the new post.
    local authoredChanged = token.owner == "addon_timed_action" and type(token.metadata) == "table"
        and token.metadata.addonCommandSerial ~= nil
        and (token.metadata.addonCommandSerial ~= commands.commandSerial or token.metadata.addonOrder ~= commands.order)
    -- Job IDs belong to BaseLife. Other work-step owners use their own IDs.
    local workStepsJob = token.action == "api_work_steps" and type(token.targetKey) == "string"
        and string.sub(token.targetKey, 1, 4) == "job:"
    local jobReleased = workStepsJob and not urgent
        and (commands.order ~= "base_duty" or commands.expeditionMoving
            or select(1, U().call(actor, "getVehicle")) ~= nil
            or not (SC.BaseWork and type(SC.BaseWork.ownsWorkSteps) == "function"
                and SC.BaseWork.ownsWorkSteps(actor, token.targetKey)))
    local addonBoarding = token.metadata and token.metadata.addonDowntime
        and (select(1, U().call(actor, "getVehicle")) ~= nil
            or commands.order == "follow" and commands.rideWithPlayer ~= false and player ~= nil
                and select(1, U().call(player, "getVehicle")) ~= nil)
    if urgent or serialChanged or authoredChanged or jobReleased or addonBoarding then
        local cancelled, cancelReason = SC.ActionSupervisor.cancel(actor,
            urgent and "survival_priority" or jobReleased and "base_job_released"
                or addonBoarding and "vehicle_boarding" or "command_changed",
            urgent and SC.ActionSupervisor.Priority.SURVIVAL
                or SC.ActionSupervisor.Priority.PLAYER, false)
        if cancelled == true then
            ctx.supervisedOwner = nil
            return
        end

        local state = ctx.state
        state.current, state.currentKey = "activity", "supervised_cancel_pending"
        if urgent then
            local queued, queueReason = queueUrgentReassessment(actor,
                state, tostring(token.owner) .. ":" .. tostring(token.action)
                    .. ":" .. tostring(token.phase))
            state.intent = queued and (queueReason or "urgent_queued")
                or (queueReason or cancelReason or "action_cancel_pending")
        else
            state.intent = cancelReason or "action_cancel_pending"
        end
        state.lastHandledAt = ctx.current
        return OwnedActivity.held
    end

    ctx.token = token
    if workStepsJob and not token.rollbackObligation then
        ctx.ownerEntry = OwnedActivity.BASE_WORK_POLL
        return OwnedActivity.delegateOwner
    end
    for _, entry in ipairs(DECISION_OWNERS) do
        if (not entry.owner or entry.owner == token.owner) and entry.applies(ctx) then
            ctx.ownerEntry = entry
            return OwnedActivity.delegateOwner
        end
    end
end

function OwnedActivity.readNativeActivity(ctx)
    local native = ctx.native
    if type(native) ~= "table" then return OwnedActivity.yield end
    if type(native.activityStatus) ~= "function" then return end

    local phase, owner, name, _, record = native.activityStatus(ctx.actor)
    ctx.activityKnown, ctx.nativePhase, ctx.nativeOwner, ctx.nativeName = true, phase, owner, name
    -- A supervised procedure's native visual child keeps its parent's
    -- protection. Without a parent, evaluate the native action's own policy.
    local effectiveOwner = ctx.supervisedOwner or owner
    -- Needs owns its exact pickup, any traversal to it and the deposit
    -- that returns a borrowed tin opener or knife.
    if not ctx.supervisedOwner and (owner == "visual" or owner == "traversal")
        and (phase == "active" or phase == "result_pending")
        and (SC.Encounter and type(SC.Encounter.ownsNeedsWithdrawal) == "function"
            and SC.Encounter.ownsNeedsWithdrawal(ctx.actor, owner, name, record)
            or SC.Needs and type(SC.Needs.ownsTinReturn) == "function"
            and SC.Needs.ownsTinReturn(ctx.actor, owner, name)) then
        effectiveOwner = "needs"
        ctx.needsTransfer = true
    end
    ctx.urgent = ownerNeedsImmediatePreemption(effectiveOwner, ctx.snapshot, ctx.assessment,
        ctx.needs, ctx.commands, ctx.factionEmergency, ctx.actor, ctx.player, name)
        or OwnedActivity.alarmPreempts(ctx, effectiveOwner)
        or ctx.raidDefersNeeds and effectiveOwner == "needs"
        or name=="open_tin" and SC.Needs and SC.Needs.tinInterrupted
            and SC.Needs.tinInterrupted(ctx.actor,ctx.commands,ctx.snapshot)
end

function OwnedActivity.floorPickup(ctx)
    if not ctx.activityKnown then return end
    local floor, actor, native = SC.FloorSort, ctx.actor, ctx.native
    if not floor or type(floor.pendingPickup) ~= "function" then return end
    local pickupJob, pickupToken = floor.pendingPickup(actor)
    if not pickupJob or not pickupToken or type(native.visualToken) ~= "function"
        or native.visualToken(actor, "loot_container") ~= pickupToken then return end

    local state, phase, owner = ctx.state, ctx.nativePhase, ctx.nativeOwner
    local job = SC.BaseLife and SC.BaseLife.jobFor(U().idOf(actor))
    local matches = job and job.id == pickupJob and job.type == "sort_floor"
        and ctx.commands.order == "base_duty"
    if ctx.urgent or not matches then
        local released, why = floor.pause(actor, matches and job or nil,
            ctx.urgent and "survival_priority" or "floor_job_released")
        if released == true then return OwnedActivity.yield end
        state.current, state.currentKey = "base_work", "base_work"
        state.intent = why or "floor_pickup_cancel_pending"
        state.lastHandledAt = ctx.current
        return OwnedActivity.held
    end
    if owner == "visual" and (phase == "active" or phase == "result_pending")
        and SC.BaseWork and type(SC.BaseWork.update) == "function" then
        local safe, _, why = U().safeSubsystem("floor-sort", actor,
            SC.BaseWork.update, actor, ctx.player, ctx.rootRuntime or {})
        state.current, state.currentKey = "base_work", "base_work"
        state.intent = safe and (why or "owned_floor_pickup_polled") or "owned_floor_pickup_poll_failed"
        state.lastHandledAt = ctx.current
        return OwnedActivity.held
    end
end

function OwnedActivity.forageApplies(ctx)
    return ctx.nativeName == "foraging" and SC.Expedition and SC.Expedition.forageRequestFor
        and SC.Expedition.forageRequestFor(ctx.actor)
end

function OwnedActivity.pollForage(ctx)
    return SC.Expedition.updateForage, ctx.actor, ctx.player
end

function OwnedActivity.woodApplies(ctx)
    return SC.Expedition and type(SC.Expedition.woodRequestFor) == "function"
        and SC.Expedition.woodRequestFor(ctx.actor) and type(SC.Expedition.updateWood) == "function"
end

function OwnedActivity.pollWood(ctx)
    return SC.Expedition.updateWood, ctx.actor, ctx.snapshot
end

function OwnedActivity.baseWorkApplies(ctx)
    return ctx.commands.order == "base_duty" and SC.BaseWork and type(SC.BaseWork.update) == "function"
end

function OwnedActivity.pollBaseWork(ctx)
    return SC.BaseWork.update, ctx.actor, ctx.player, ctx.rootRuntime or {}
end

OwnedActivity.BASE_WORK_POLL = {
    applies = OwnedActivity.baseWorkApplies, label = "base-work", poll = OwnedActivity.pollBaseWork,
    current = "base_work", currentKey = "base_work",
    intent = "owned_work_polled", failedIntent = "owned_work_poll_failed",
}

function OwnedActivity.fieldWorkApplies(ctx)
    return ctx.commands.order == "follow" and SC.FieldWork
        and type(SC.FieldWork.wants) == "function" and SC.FieldWork.wants(ctx.actor, ctx.player, ctx.commands)
        and type(SC.FieldWork.update) == "function"
end

function OwnedActivity.pollFieldWork(ctx)
    return SC.FieldWork.update, ctx.actor, ctx.player
end

-- Poll before the generic native hold so work controllers can advance their
-- exact leases and completion proofs while the animation still owns the actor.
OwnedActivity.NATIVE_WORK_POLLS = {
    {
        applies = OwnedActivity.forageApplies, label = "expedition-forage", poll = OwnedActivity.pollForage,
        current = "expedition_forage", currentKey = "expedition_forage", failedIntent = "owned_forage_work_poll_failed",
    },
    {
        applies = OwnedActivity.woodApplies, label = "wood-expedition", poll = OwnedActivity.pollWood,
        current = "wood", currentKey = "wood",
        intent = "owned_wood_work_polled", failedIntent = "owned_wood_work_poll_failed",
    },
    OwnedActivity.BASE_WORK_POLL,
    {
        applies = OwnedActivity.fieldWorkApplies, label = "field-work", poll = OwnedActivity.pollFieldWork,
        current = "field_work", currentKey = "field_work",
        intent = "owned_field_work_polled", failedIntent = "owned_field_work_poll_failed",
    },
}

function OwnedActivity.workPoll(ctx)
    if ctx.urgent or ctx.nativeOwner ~= "work"
        or (ctx.nativePhase ~= "active" and ctx.nativePhase ~= "result_pending") then return end
    for _, entry in ipairs(OwnedActivity.NATIVE_WORK_POLLS) do
        if entry.applies(ctx) then
            local safe, _, reason = U().safeSubsystem(entry.label, ctx.actor, entry.poll(ctx))
            local state = ctx.state
            state.current, state.currentKey = entry.current, entry.currentKey
            state.intent = safe and (reason or entry.intent) or entry.failedIntent
            state.lastHandledAt = ctx.current
            return OwnedActivity.held
        end
    end
end

function OwnedActivity.nativeHold(ctx)
    local phase, owner, name = ctx.nativePhase, ctx.nativeOwner, ctx.nativeName
    local actor, state, native = ctx.actor, ctx.state, ctx.native
    if phase == "active" and not ctx.urgent then
        if owner == "native" and (name == "reload" or name == "unjam")
            and SC.Combat and type(SC.Combat.updateRangedService) == "function" then
            U().safeSubsystem("combat-gun-service", actor, SC.Combat.updateRangedService, actor, ctx.snapshot)
        end
        state.current, state.currentKey = "activity", "native_activity_hold"
        state.intent = tostring(owner) .. ":" .. tostring(name)
        state.lastHandledAt = ctx.current
        return OwnedActivity.held
    end
    if ctx.urgent and phase ~= nil and phase ~= "none" then
        local interrupted, interruptReason = false, "activity_not_interruptible"
        if type(native.interruptOwnedActivity) == "function" then
            interrupted, interruptReason = native.interruptOwnedActivity(actor, "survival_priority")
        end
        if interrupted == true then
            -- Release the old approach before survival can choose a route.
            if SC.Navigation and type(SC.Navigation.cancel) == "function" then
                SC.Call.checkedUnless("decision", "survival-priority-path", false,
                    SC.Navigation.cancel, actor, "survival_priority")
            end
            return OwnedActivity.yield
        end
        local queued, queueReason = queueUrgentReassessment(actor, state,
            tostring(owner) .. ":" .. tostring(name) .. ":" .. tostring(phase))
        state.current, state.currentKey = "activity", "native_cancel_pending"
        state.intent = queued and (queueReason or "urgent_queued")
            or (queueReason or interruptReason or "urgent_queue_rejected")
        state.lastHandledAt = ctx.current
        return OwnedActivity.held
    end
end

OwnedActivity.pacingDirections = { { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 } }

function OwnedActivity.pacing(ctx)
    local native, actor, player, commands = ctx.native, ctx.actor, ctx.player, ctx.commands
    if type(native.pacingStatus) ~= "function" then return end
    local pacing, record = native.pacingStatus(actor, ctx.current)
    if not pacing then return end
    local serialChanged = tonumber(record.commandSerial) ~= (tonumber(commands.commandSerial) or 0)
    local inVehicle = select(1, U().call(actor, "getVehicle")) ~= nil
    if ctx.urgent or serialChanged or inVehicle
        or pacingFollowMustMove(actor, player, commands, record) then
        if type(native.cancelPacing) == "function" then
            native.cancelPacing(actor, ctx.urgent and "survival_priority"
                or serialChanged and "new_order"
                or inVehicle and "vehicle_transition" or "follow_resumed")
        end
        return OwnedActivity.yield
    end

    if record.stopped ~= true then
        local stopped = type(native.stopDirect) == "function" and native.stopDirect(actor, {
            preservePosture = commands.moveMode == "copy",
        })
            or U().stop(actor)
        record.stopped = stopped == true
    end
    -- Keep the team's crouch posture while thinking without starting a route.
    if commands.moveMode == "copy" and SC.Positioning
        and type(SC.Positioning.syncCopiedPosture) == "function" then
        SC.Positioning.syncCopiedPosture(actor, player, "copy")
    end
    local looked = false
    if record.shouldLook == true and record.looked ~= true
        and ctx.current >= (tonumber(record.lookDueAt) or math.huge) then
        local x, y, z = U().position(actor)
        if x ~= nil then
            local direction = OwnedActivity.pacingDirections[(tonumber(record.lookDirection) or 0) % 4 + 1]
            local accepted = U().move(actor, "walk", {
                action = "rear_scan",
                targetPosition = { x = x + direction[1] * 3, y = y + direction[2] * 3, z = z or 0 },
                pacingObservation = true,
                humanAnimationOnly = true,
            })
            looked = accepted == true
        end
        record.looked = true
    end
    local state = ctx.state
    state.current, state.currentKey = "pacing", "pacing_hold"
    state.intent = type(record.holdReason) == "string" and record.holdReason
        or (looked and "looking_around" or "thinking")
    state.lastHandledAt = ctx.current
    return OwnedActivity.held
end

OwnedActivity.OWNED_ACTIVITY_STEPS = {
    OwnedActivity.resumeDowntime,
    OwnedActivity.prepareUrgency,
    OwnedActivity.pauseEpisode,
    OwnedActivity.prepareCampAlarm,
    OwnedActivity.emergencyExit,
    OwnedActivity.supervised,
    OwnedActivity.readNativeActivity,
    OwnedActivity.floorPickup,
    OwnedActivity.workPoll,
    OwnedActivity.nativeHold,
    OwnedActivity.pacing,
}

function OwnedActivity.run(ctx)
    for _, step in ipairs(OwnedActivity.OWNED_ACTIVITY_STEPS) do
        local terminal = step(ctx)
        if terminal then return terminal(ctx) end
    end
    return false
end

local function holdOwnedActivityOrPacing(actor, player, snapshot, assessment,
        needs, commands, state, current, rootRuntime)
    local ctx = OwnedActivity.borrow(actor, player, snapshot, assessment, needs, commands, state, current, rootRuntime)
    return OwnedActivity.finish(ctx, pcall(OwnedActivity.run, ctx))
end
Decision._holdOwnedActivityOrPacingForTests = holdOwnedActivityOrPacing

local function chooseHumanThreat(actor, player, external, faction)
    if external and external.external == "bandits2" and (not SC.BanditsAdapter
        or SC.BanditsAdapter.relationship(external.actor, actor) ~= "hostile") then
        external = nil
    end
    if external and external.external == "project_alife"
        and not U().isALifeHostileToParty(external.actor, player, actor) then
        external = nil
    end
    if external == nil then return faction end
    if faction == nil then return external end
    if external.visible ~= faction.visible then
        return external.visible == true and external or faction
    end
    local externalDistance = tonumber(external.distance)
        or U().distance(actor, external.actor or external)
    local factionDistance = tonumber(faction.distance)
        or U().distance(actor, faction.actor or faction)
    return externalDistance <= factionDistance and external or faction
end
Decision._chooseHumanThreatForTests = chooseHumanThreat

-- A resident holding a stationary activity in a calm camp or at its post keeps
-- that owner between full passes. Senses still refresh on every beat, and any
-- danger, new order or route ends the window at once.
local QUIET_HOLD_MS = 400
local quietHoldOrders = { base_duty = true, stay = true, guard = true }

local function commandSerialOf(actor)
    local commands = SC.Commands and SC.Commands.peekExisting
        and SC.Commands.peekExisting(actor)
    return commands and commands.commandSerial
end

local function quietSurroundings(actor, snapshot)
    local player = type(snapshot.player) == "table" and snapshot.player or {}
    local route = SC.Navigation and SC.Navigation.peek and SC.Navigation.peek(actor)
    return snapshot.valid == true and snapshot.humanThreat == nil
        and snapshot.lastKnownDanger == nil and snapshot.threatOverflow ~= true
        and (tonumber(snapshot.threatCount) or 0) == 0
        and (tonumber(snapshot.immediateCount) or 0) == 0
        and (tonumber(snapshot.heardThreatCount) or 0) == 0
        and #(snapshot.stairIncoming or {}) == 0
        and (tonumber(player.danger) or 0) == 0
        and (tonumber(player.immediateThreats) or 0) == 0
        and not (route and route.goalSquare)
end

local function checkDecisionCleanup(label, callback, ...)
    -- A refusal is advisory here. A thrown cleanup error still exits the decision.
    local called, failure = SC.Call.checked("decision", label, callback, ...)
    if not called then error(failure, 0) end
end

KindRegistration.stock.field_work.leave = {
    slot = "early",
    run = function(selected, recheck, actor)
        if selected.kind ~= "field_work"
            and not recheck and SC.FieldWork and SC.FieldWork.interrupt then
            checkDecisionCleanup("leave-field-work", SC.FieldWork.interrupt, actor)
        end
        return true
    end,
}

KindRegistration.stock.expedition_force_entry.leave = {
    slot = "early",
    run = function(selected, recheck, actor)
        if selected.kind ~= "expedition_force_entry"
            and not recheck and SC.Expedition and SC.Expedition.cancelForceEntry then
            local stopped, why = SC.Expedition.cancelForceEntry(actor, "force_open_interrupted")
            if stopped ~= true then return false, why end
        end
        return true
    end,
}

KindRegistration.stock.force_tool_return.leave = {
    slot = "early",
    run = function(selected, recheck, actor)
        if selected.kind ~= "force_tool_return"
            and not recheck and SC.ForceEntry then
            local stopped, why = SC.ForceEntry.cancel(actor, "force_tool_return_interrupted")
            if stopped ~= true then return false, why end
        end
        return true
    end,
}

KindRegistration.stock.fishing.leave = {
    slot = "early",
    run = function(selected, recheck, actor)
        if selected.kind ~= "fishing" and not recheck
            and SC.Fishing and type(SC.Fishing.cancel) == "function" then
            checkDecisionCleanup("leave-fishing", SC.Fishing.cancel, actor, "fishing_preempted")
        end
        return true
    end,
}

KindRegistration.stock.expedition_forage.leave = {
    slot = "early",
    run = function(selected, recheck, actor)
        if selected.kind ~= "expedition_forage"
            and not recheck and SC.Expedition and SC.Expedition.cancelForage then
            local stopped, why = SC.Expedition.cancelForage(actor, "forage_preempted")
            if stopped ~= true then return false, why end
        end
        return true
    end,
}

KindRegistration.stock.expedition_trap_line.leave = {
    slot = "early",
    run = function(selected, recheck, actor)
        if selected.kind ~= "expedition_trap_line"
            and not recheck and SC.TrapLineWork then
            local stopped, why = SC.TrapLineWork.cancel(actor, "trap_line_preempted")
            if stopped ~= true then return false, why end
        end
        return true
    end,
}

KindRegistration.stock.expedition_delivery.leave = {
    slot = "early",
    run = function(selected, recheck, actor)
        if selected.kind ~= "expedition_delivery" and not recheck then
            if SC.Expedition and SC.Expedition.cancelTrapLineDelivery then
                local stopped, why = SC.Expedition.cancelTrapLineDelivery(actor, "trap_line_delivery_preempted")
                if stopped ~= true then return false, why end
            end
            if SC.ExpeditionIntegration and SC.ExpeditionIntegration.cancelFloorDelivery then
                SC.ExpeditionIntegration.cancelFloorDelivery(actor, "expedition_delivery_preempted")
            end
        end
        return true
    end,
}

KindRegistration.stock.downtime.leave = {
    slot = "afterWork",
    run = function(selected, recheck, actor, state)
        -- Downtime owns a timed animation and sometimes a reserved object. Release
        -- both before another decision may translate the actor; otherwise the old
        -- kneeling pose can move with the new follow path.
        if selected.kind ~= "downtime" and not recheck
            and SC.Downtime and type(SC.Downtime.peek) == "function"
            and type(SC.Downtime.cancel) == "function" then
            local downtimeState = SC.Downtime.peek(actor)
            if downtimeState and (downtimeState.active or downtimeState.curtainTask) then
                local cancelled, cancelReason = SC.Downtime.cancel(actor, "decision_preempted")
                if cancelled ~= true then
                    state.intent = cancelReason or "downtime_preempt_failed"
                    return false, state.intent
                end
            end
        end
        return true
    end,
}

KindRegistration.stock.water_refill.leave = {
    slot = "afterNeeds",
    run = function(selected, recheck, actor)
        if selected.kind ~= "water_refill"
            and not recheck and SC.Needs
            and type(SC.Needs.cancelRefill) == "function" then
            local nativeActive = SC.NativeActions
                and type(SC.NativeActions.needsStatus) == "function"
                and SC.NativeActions.needsStatus(actor) == true
            if not nativeActive then
                checkDecisionCleanup("leave-water-refill",
                    SC.Needs.cancelRefill, actor, "water_refill_deferred")
            end
        end
        return true
    end,
}

function KindRegistration.copyInterval(interval, allowEmergency)
    if type(interval) ~= "table" or getmetatable(interval) ~= nil
        or type(interval.default) ~= "number"
        or not (interval.default > 0 and interval.default < math.huge)
        or (interval.configKey ~= nil and (type(interval.configKey) ~= "string"
            or interval.configKey == "")) then return nil end
    local emergency
    if interval.emergency ~= nil then
        if not allowEmergency then return nil end
        emergency = KindRegistration.copyInterval(interval.emergency, false)
        if not emergency then return nil end
    end
    return { default = interval.default, configKey = interval.configKey, emergency = emergency }
end

-- Internal composition path. The public add-on binder will pass its own
-- validated proposal and delegates here during world startup.
function Decision.define(kind, definition)
    if KindRegistration.sealed then return false, "decision_registry_sealed" end
    if type(kind) ~= "string" then return false, "decision_kind_invalid" end
    if DECISION_KINDS[kind] then return false, "decision_kind_duplicate" end
    local stock = KindRegistration.stock
    local stable = SC.StableValue
    if not (stock and stock[kind]) and not (stable and stable.isAddonKind(kind)) then
        return false, "decision_kind_invalid"
    end
    if type(definition) ~= "table" or getmetatable(definition) ~= nil
        or Decision.SafetyTier[definition.tier] == nil or type(definition.run) ~= "function"
        or (definition.keepsDrag ~= nil and type(definition.keepsDrag) ~= "boolean") then
        return false, "decision_definition_invalid"
    end
    local interval = definition.interval and KindRegistration.copyInterval(definition.interval, true)
    if definition.interval ~= nil and not interval then return false, "decision_interval_invalid" end
    local leave = definition.leave
    if leave ~= nil then
        if type(leave) ~= "table" or getmetatable(leave) ~= nil or type(leave.run) ~= "function"
            or (leave.slot ~= "early" and leave.slot ~= "afterWork" and leave.slot ~= "afterNeeds") then
            return false, "decision_leave_invalid"
        end
        leave = { slot = leave.slot, run = leave.run }
    end
    DECISION_KINDS[kind] = {
        tier = definition.tier, interval = interval, keepsDrag = definition.keepsDrag,
        run = definition.run, leave = leave,
    }
    return true
end

function Decision.seal()
    KindRegistration.sealed = true
    return true
end

function KindRegistration.installStock()
    local ids = {}
    for kind in pairs(KindRegistration.stock) do ids[#ids + 1] = kind end
    table.sort(ids)
    for _, kind in ipairs(ids) do
        local defined, reason = Decision.define(kind, KindRegistration.stock[kind])
        assert(defined, "invalid stock decision " .. kind .. ": " .. tostring(reason))
    end
    KindRegistration.stock = nil
end

KindRegistration.installStock()

local function leaveDecisionAt(slot, previous, selected, recheck, actor, state)
    local entry = DECISION_KINDS[previous]
    local leave = entry and entry.leave
    if leave and leave.slot == slot then return leave.run(selected, recheck, actor, state) end
    return true
end

-- Name the policy and preparation frames so Kahlua can propagate thrown errors.
local function ignoreDecisionCleanup(_, _, callback, ...)
    pcall(callback, ...)
    return true
end

local function pendingDecisionCleanup(_, state, callback, ...)
    local called, cancelled, cancelReason = pcall(callback, ...)
    if not called or cancelled ~= true then
        -- A Chef may still own a native action or hot vessel. Preserve the
        -- receipt and claim while urgent combat or retreat takes priority.
        state.baseWorkEmergencyPending = called and cancelReason or cancelled
    else
        state.baseWorkEmergencyPending = nil
    end
    return true
end

local function logDecisionCleanup(entry, _, callback, ...)
    checkDecisionCleanup(entry.label, callback, ...)
    return true
end

local function refuseDecisionCleanup(entry, state, callback, ...)
    local cancelled, cancelReason = callback(...)
    if cancelled ~= true then
        if entry.fallback then cancelReason = cancelReason or entry.fallback end
        state.intent = cancelReason
        return false, cancelReason
    end
    return true
end

local CLEANUP_POLICIES = {
    ignore = ignoreDecisionCleanup,
    pending = pendingDecisionCleanup,
    log = logDecisionCleanup,
    refuse = refuseDecisionCleanup,
}

local function prepareRitualPreemption(previous, selected, _, actor)
    if previous == "ritual" and selected.kind ~= "ritual"
        and SC.Autonomy and type(SC.Autonomy.interrupt) == "function" then
        return SC.Autonomy.interrupt, actor, "decision_preempted"
    end
end

local function prepareSurvivalRitualPreemption(_, selected, recheck, actor)
    if selected.kind ~= "mental_episode" and selected.kind ~= "social_participant"
        and (selected.kind == "combat" or selected.kind == "retreat"
            or selected.kind == "medical" and selected.emergency) and not recheck then
        if SC.Autonomy and type(SC.Autonomy.interrupt) == "function" then
            return SC.Autonomy.interrupt, actor, "survival_priority"
        end
    end
end

local function prepareCampWorkEmergency(previous, selected, recheck, actor)
    if previous == "base_work" and selected.kind ~= "base_work" and not recheck
        and (selected.kind == "combat" or selected.kind == "retreat"
            or selected.kind == "base_alert" or selected.emergency)
        and SC.BaseWork and type(SC.BaseWork.cancel) == "function" then
        return SC.BaseWork.cancel, actor, "danger_preempted_base_work"
    end
end

local function prepareFishingCleanup(previous, selected, recheck, actor)
    if selected.kind ~= "fishing_preparation" and not recheck and SC.Fishing
        and type(SC.Fishing.cancelPreparation) == "function"
        and (previous == "fishing_preparation" or (SC.Expedition
            and type(SC.Expedition.fishingPreparationFor) == "function"
            and SC.Expedition.fishingPreparationFor(actor) ~= nil)) then
        return SC.Fishing.cancelPreparation, actor, "fishing_preparation_preempted"
    end
end

local function prepareWorkCleanup(_, selected, recheck, actor, state, commands)
    if state.workAction and not recheck
        and (selected.kind ~= "tactical" or commands.order ~= "work") then
        return cancelWork, actor, state, "work_preempted"
    end
end

local function prepareNeedsCleanup(previous, selected, recheck, actor, _, commands, _, needs)
    local releaseRaidNeeds = selected.kind == "faction" and selected.detail
        and selected.detail.mode == "bandit_night_party"
        and type(needs) == "table" and (previous == "needs" or needs.active)
        and raidDefersRoutineNeeds(actor, commands, needs)
    if selected.kind ~= "needs" and not recheck and (selected.kind == "combat"
        or selected.kind == "retreat" or selected.emergency or releaseRaidNeeds) then
        if SC.Needs and type(SC.Needs.cancel) == "function" then
            return SC.Needs.cancel, actor, "needs_preempted"
        end
    end
end

local function prepareTravelRescueCleanup(_, selected, _, actor, _, _, player)
    -- A running leader can leave a medic's route behind. Release the
    -- route and patient claim before Follow requests a new one.
    if selected.kind ~= "medical" and SC.Medical
        and type(SC.Medical.peek) == "function"
        and type(SC.Medical.travelRescueEligible) == "function"
        and type(SC.Medical.cancel) == "function" then
        local treatment = SC.Medical.peek(actor)
        if treatment and treatment.patient ~= actor
            and not SC.Medical.travelRescueEligible(
                actor, treatment.patient, player) then
            return SC.Medical.cancel, actor, "travel_rescue_deferred"
        end
    end
end

-- Prepare returns the exact callback and arguments for the declared policy.
-- An absent callback leaves the companion's current ownership intact.
local DECISION_CLEANUPS = {
    {
        name = "ritual-preemption",
        policy = "ignore",
        prepare = prepareRitualPreemption,
    },
    {
        name = "survival-ritual-preemption",
        policy = "ignore",
        prepare = prepareSurvivalRitualPreemption,
    },
    {
        name = "camp-work-emergency",
        policy = "pending",
        prepare = prepareCampWorkEmergency,
    },
    { slot = "early" },
    {
        name = "fishing-preparation",
        policy = "log",
        label = "leave-fishing-preparation",
        prepare = prepareFishingCleanup,
    },
    {
        name = "work-action",
        policy = "refuse",
        prepare = prepareWorkCleanup,
    },
    { slot = "afterWork" },
    {
        name = "needs",
        policy = "refuse",
        fallback = "needs_preempt_failed",
        prepare = prepareNeedsCleanup,
    },
    { slot = "afterNeeds" },
    {
        name = "travel-rescue",
        policy = "log",
        label = "leave-travel-rescue",
        prepare = prepareTravelRescueCleanup,
    },
}

local function applyDecisionCleanup(entry, state, callback, ...)
    if not callback then return true end
    local policy = CLEANUP_POLICIES[entry.policy]
    local proceed, reason = policy(entry, state, callback, ...)
    return proceed, reason
end

local function cleanBeforeDecision(previous, selected, recheck, actor, state, commands, player, needs)
    for _, entry in ipairs(DECISION_CLEANUPS) do
        local proceed, reason
        if entry.slot then
            proceed, reason = leaveDecisionAt(entry.slot, previous, selected, recheck, actor, state)
        else
            proceed, reason = applyDecisionCleanup(entry, state,
                entry.prepare(previous, selected, recheck, actor, state, commands, player, needs))
        end
        if proceed ~= true then return false, reason end
    end
    return true
end

local decisionPreamble = {}

function decisionPreamble.call(ctx, step, label, callback, ...)
    if step.protect then
        local okay, result, reason = ctx.utility.safeSubsystem(label or step.name, ctx.actor, callback, ...)
        return okay, result, reason
    end
    return true, callback(...)
end

function decisionPreamble.settleCampFire(ctx)
    local actor, state = ctx.actor, ctx.state
    if (state.current == "base_work" or state.current == "chef-heat")
        and SC.BaseWork and SC.BaseWork.cancel
        and SC.BaseWork.cancel(actor, "camp_fire_priority") ~= true then
        return false
    end
    if state.current == "downtime" and SC.Downtime and SC.Downtime.cancel
        and SC.Downtime.cancel(actor, "camp_fire_priority") ~= true then
        return false
    end
    return true
end

function decisionPreamble.borrow(actor, player, runtime, roundTimestamp)
    local owner = actor and states[actor] or nil
    local ctx = owner and owner.preambleContext or nil
    if ctx then
        owner.preambleContext, ctx.next = ctx.next, nil
    elseif decisionPreamble.spareContext then
        ctx, decisionPreamble.spareContext = decisionPreamble.spareContext, nil
    else
        ctx = {}
        -- The fire response calls with no arguments. Bind the adapter once
        -- to the borrowed context rather than closing over every update.
        ctx.settleCampFire = function() return decisionPreamble.settleCampFire(ctx) end
    end
    ctx.actor, ctx.player, ctx.suppliedRuntime, ctx.roundTimestamp = actor, player, runtime, roundTimestamp
    ctx.borrowedFrom = owner
    return ctx
end

function decisionPreamble.release(ctx)
    local owner = ctx.actor and states[ctx.actor] or nil
    local stillOwned = owner ~= nil and (owner == ctx.state or (ctx.state == nil and owner == ctx.borrowedFrom))
    ctx.actor, ctx.player, ctx.suppliedRuntime, ctx.roundTimestamp, ctx.borrowedFrom = nil, nil, nil, nil, nil
    ctx.utility, ctx.runtime, ctx.state, ctx.current, ctx.climbProtected = nil, nil, nil, nil, nil
    ctx.snapshot, ctx.assessment, ctx.needs, ctx.commands = nil, nil, nil, nil
    ctx.convoyEmergency, ctx.departurePreparation = nil, nil
    if stillOwned then
        ctx.next, owner.preambleContext = owner.preambleContext, ctx
    elseif decisionPreamble.spareContext == nil then
        decisionPreamble.spareContext = ctx
    end
end

function decisionPreamble.valid_actor(ctx)
    local actor = ctx.actor
    local utility = U()
    if not utility or not utility.isValidActor(actor) then return true, false, "invalid_actor" end
    ctx.utility = utility
    ctx.current = tonumber(ctx.roundTimestamp) or utility.nowMs()
    ctx.climbProtected = utility.call(actor, "isCompanionVerticalClimbProtected") == true
end

function decisionPreamble.order_handback(ctx, step)
    local climbProtected, actor, player, current = ctx.climbProtected, ctx.actor, ctx.player, ctx.current
    if not climbProtected and SC.Commands and type(SC.Commands.updatePendingOrder) == "function" then
        decisionPreamble.call(ctx, step, "order-handback", SC.Commands.updatePendingOrder, actor, player, current)
    end
end

function decisionPreamble.initialize_state(ctx)
    local actor = ctx.actor
    ctx.state, ctx.runtime = stateFor(actor, ctx.suppliedRuntime)
end

function decisionPreamble.needs_rate(ctx, step)
    local actor, rootRuntime, current = ctx.actor, ctx.runtime, ctx.current
    if SC.Needs and type(SC.Needs.updateRates) == "function" then
        decisionPreamble.call(ctx, step, "needs-rate", SC.Needs.updateRates,
            actor, rootRuntime, current)
    end
end

function decisionPreamble.senses(ctx, step)
    local rootRuntime, utility, actor, player = ctx.runtime, ctx.utility, ctx.actor, ctx.player
    local current = ctx.current
    local snapshot = rootRuntime.senses and rootRuntime.senses.current or rootRuntime.snapshot
    if utility.isDue(actor, "perception", utility.config("perceptionIntervalMs"), current) then
        if SC.Senses and type(SC.Senses.snapshot) == "function" then
            local safe, value = decisionPreamble.call(ctx, step, "senses", SC.Senses.snapshot, actor, player, rootRuntime)
            if safe and type(value) == "table" then snapshot = value end
        end
    end
    snapshot = snapshot or {
        threats = {}, immediateAttackers = {}, escapeSquares = {}, allies = {},
        threatCount = 0, immediateCount = 0, pressure = 0,
        player = { danger = 0 },
    }
    if SC.Senses and type(SC.Senses.refreshImmediate) == "function" then
        local safe, value = decisionPreamble.call(ctx, step, "senses-reflex", SC.Senses.refreshImmediate, actor, player, snapshot, rootRuntime)
        if safe and type(value) == "table" then snapshot = value end
    end
    ctx.snapshot, rootRuntime.snapshot = snapshot, snapshot
end

function decisionPreamble.ladder_route(ctx, step)
    local actor, snapshot, state, current = ctx.actor, ctx.snapshot, ctx.state, ctx.current
    if SC.LadderNavigation and type(SC.LadderNavigation.pulse) == "function" then
        local ok, held, reason = decisionPreamble.call(ctx, step, "ladder-route", SC.LadderNavigation.pulse, actor, snapshot)
        if ok and held == true then
            state.intent, state.lastHandledAt = reason or "native_climb_in_progress", current
            return true, true, state.intent
        end
    end
end

function decisionPreamble.native_climb(ctx)
    local climbProtected, actor, current, state = ctx.climbProtected, ctx.actor, ctx.current, ctx.state
    -- Keep collecting contacts while the native climb owns movement. The
    -- runtime still resolves incoming attacks using this observation.
    if climbProtected then
        local traversal = SC.NativeTraversalActions
        if traversal and type(traversal.poll) == "function" then
            traversal.poll(actor, current)
        end
        state.intent, state.lastHandledAt = "native_climb_in_progress", current
        return true, true, state.intent
    end
end

function decisionPreamble.quiet_hold(ctx)
    local state, current, actor, snapshot = ctx.state, ctx.current, ctx.actor, ctx.snapshot
    local quietHold = state.quietHold
    if quietHold then
        if current < quietHold.untilAt and quietHold.serial == commandSerialOf(actor)
            and quietSurroundings(actor, snapshot) then
            return true, true, state.intent
        end
        state.quietHold = nil
    end
end

function decisionPreamble.conversation_danger(ctx, step)
    local actor, snapshot = ctx.actor, ctx.snapshot
    if SC.Positioning and type(SC.Positioning.cancelConversation) == "function"
        and ((tonumber(snapshot.threatCount) or 0) > 0
            or (tonumber(snapshot.immediateCount) or 0) > 0
            or snapshot.humanThreat ~= nil) then
        decisionPreamble.call(ctx, step, nil, SC.Positioning.cancelConversation,
            actor, "conversation_interrupted_by_danger")
    end
end

function decisionPreamble.relationship(ctx, step)
    local actor, player, snapshot = ctx.actor, ctx.player, ctx.snapshot
    if SC.Commands and type(SC.Commands.observeRelationship) == "function" then
        decisionPreamble.call(ctx, step, "relationship", SC.Commands.observeRelationship, actor, player, snapshot)
    end
end

function decisionPreamble.commands_and_human_threat(ctx)
    local actor, player, snapshot = ctx.actor, ctx.player, ctx.snapshot
    local commands = commandsFor(actor)
    if SC.HandoverRescue and SC.HandoverRescue.commands then
        commands = SC.HandoverRescue.commands(actor, player, commands)
    end
    if commands.recruited and SC.FactionBehavior
        and type(SC.FactionBehavior.humanThreatFor) == "function" then
        local ok, humanThreat = pcall(SC.FactionBehavior.humanThreatFor, actor, player)
        local externalThreat = snapshot.humanThreat
        snapshot.humanThreat = chooseHumanThreat(actor, player,
            externalThreat, ok and humanThreat or nil)
    elseif snapshot.humanThreat and (snapshot.humanThreat.external == "bandits2"
        or snapshot.humanThreat.external == "project_alife") then
        snapshot.humanThreat = chooseHumanThreat(actor, player, snapshot.humanThreat, nil)
    else
        snapshot.humanThreat = nil
    end
    ctx.commands = commands
end

function decisionPreamble.field_work_interrupt(ctx, step)
    local actor, snapshot = ctx.actor, ctx.snapshot
    if SC.FieldWork and SC.FieldWork.interrupt
        and ((tonumber(snapshot.threatCount) or 0) > 0
            or (tonumber(snapshot.immediateCount) or 0) > 0
            or snapshot.humanThreat ~= nil) then
        decisionPreamble.call(ctx, step, nil, SC.FieldWork.interrupt, actor)
    end
end

function decisionPreamble.formation_rejoin(ctx, step)
    local actor, player, commands = ctx.actor, ctx.player, ctx.commands
    if SC.Encounter and type(SC.Encounter.formationRejoinRequired) == "function"
        and type(SC.Encounter.cancelScavenge) == "function" then
        local rejoin, rejoinReason = SC.Encounter.formationRejoinRequired(
            actor, player, commands)
        if rejoin == true then
            decisionPreamble.call(ctx, step, "scavenge-formation", SC.Encounter.cancelScavenge, actor,
                rejoinReason or "formation_rejoin")
        end
    end
end

function decisionPreamble.loot_and_combat(ctx, step)
    local actor, commands, snapshot, current = ctx.actor, ctx.commands, ctx.snapshot, ctx.current
    if SC.Combat and type(SC.Combat.observe) == "function" then
        if SC.Encounter and SC.Encounter.observeLoot then
            decisionPreamble.call(ctx, step, "loot-observe", SC.Encounter.observeLoot,
                actor, commands, snapshot, current)
        end
        decisionPreamble.call(ctx, step, "combat-observe", SC.Combat.observe, actor)
    end
end

function decisionPreamble.habits_observe(ctx, step)
    local actor, snapshot, current = ctx.actor, ctx.snapshot, ctx.current
    if SC.Habits then
        decisionPreamble.call(ctx, step, nil, SC.Habits.observe, actor, snapshot, current)
    end
end

function decisionPreamble.lighting(ctx, step)
    local actor, player, rootRuntime, snapshot = ctx.actor, ctx.player, ctx.runtime, ctx.snapshot
    local commands, current = ctx.commands, ctx.current
    -- Carrying a light is not an activity, so it is upkeep rather than a
    -- behaviour candidate: a companion lights its torch and keeps walking.
    if SC.Lighting and type(SC.Lighting.observe) == "function" then
        decisionPreamble.call(ctx, step, "lighting", SC.Lighting.observe,
            actor, player, rootRuntime, snapshot, commands, current)
    end
end

function decisionPreamble.autonomy(ctx, step)
    local actor, player, rootRuntime, snapshot = ctx.actor, ctx.player, ctx.runtime, ctx.snapshot
    local commands = ctx.commands
    if SC.Autonomy and type(SC.Autonomy.observe) == "function" then
        decisionPreamble.call(ctx, step, "autonomy-observe", SC.Autonomy.observe,
            actor, player, rootRuntime, snapshot, commands)
    end
end

function decisionPreamble.camp_alarm(ctx, step)
    local actor, player, snapshot, commands = ctx.actor, ctx.player, ctx.snapshot, ctx.commands
    local current = ctx.current
    -- A resident's own sighting raises or keeps the camp alarm, even while it
    -- is busy; sleepers see nothing (SCBaseAlert).
    if SC.BaseAlert and type(SC.BaseAlert.observe) == "function" then
        decisionPreamble.call(ctx, step, "base-alert-observe", SC.BaseAlert.observe,
            actor, player, snapshot, commands, current)
    end
end

function decisionPreamble.stairs_forecast(ctx, step)
    local actor, player, snapshot, state = ctx.actor, ctx.player, ctx.snapshot, ctx.state
    local rootRuntime, current = ctx.runtime, ctx.current
    if SC.Combat and SC.Combat.forecastStairs then
        decisionPreamble.call(ctx, step, nil, SC.Combat.forecastStairs, actor, player, snapshot)
    end
    state.stairReset = rootRuntime.stairCombat and rootRuntime.stairCombat.recovery
        and current < rootRuntime.stairCombat.recovery.expires or false
end

function decisionPreamble.medical_assessment(ctx)
    local snapshot, actor, rootRuntime = ctx.snapshot, ctx.actor, ctx.runtime
    local quietMedical = snapshot.valid == true and (tonumber(snapshot.threatCount) or 0) == 0
        and (tonumber(snapshot.immediateCount) or 0) == 0
        and (tonumber(snapshot.closeThreatCount) or 0) == 0 and snapshot.humanThreat == nil
        and (not snapshot.player or (tonumber(snapshot.player.danger) or 0) == 0)
    ctx.assessment = medicalAssessment(actor, rootRuntime, 100, quietMedical)
end

function decisionPreamble.needs_assessment(ctx, step)
    local actor, rootRuntime, player, commands = ctx.actor, ctx.runtime, ctx.player, ctx.commands
    local current = ctx.current
    local needs
    if SC.Needs and SC.Needs.tinInterrupted and SC.Needs.tinInterrupted(actor,commands,ctx.snapshot) then
        decisionPreamble.call(ctx,step,"tin-meal-interrupt",SC.Needs.cancel,actor,"tin_meal_interrupted")
    end
    if SC.Needs and type(SC.Needs.assess) == "function" then
        local ok, value = pcall(SC.Needs.assess, actor, rootRuntime)
        if ok and type(value) == "table" then needs = value end
    end
    if SC.Needs and type(SC.Needs.routineAllowed)=="function"
        and type(SC.Needs.pauseRoutine)=="function"
        and not SC.Needs.routineAllowed(actor,player,commands,current) then
        decisionPreamble.call(ctx, step, "needs-travel-pause", SC.Needs.pauseRoutine,
            actor,"leader_moving",needs)
    end
    ctx.needs = needs
end

function decisionPreamble.dead(ctx)
    local assessment, actor, utility, state = ctx.assessment, ctx.actor, ctx.utility, ctx.state
    if not assessment.alive or assessment.health <= 0 or assessment.terminalKnox then
        if SC.VehicleHotwire and type(SC.VehicleHotwire.cancel) == "function" then
            SC.VehicleHotwire.cancel(actor, "companion_dead")
        end
        if SC.Driving and type(SC.Driving.stop) == "function" then
            SC.Driving.stop(actor, "driver_dead")
        end
        if not utility.stop(actor) then
            state.intent = "dead_stop_rejected"
            return true, false, state.intent
        end
        state.current, state.currentKey, state.intent = "dead", "dead", "dead"
        return true, false, "dead"
    end
end

function decisionPreamble.combat_banter(ctx, step)
    local actor, player, snapshot, commands = ctx.actor, ctx.player, ctx.snapshot, ctx.commands
    local assessment, current = ctx.assessment, ctx.current
    -- Speech-only banter: a surrounded companion's deadpan distraction or a
    -- taunt for a grabbed ally. It never changes what the companion does.
    if SC.Banter and type(SC.Banter.combatPulse) == "function" then
        decisionPreamble.call(ctx, step, "banter-combat", SC.Banter.combatPulse,
            actor, player, snapshot, commands, assessment, current)
    end
end

function decisionPreamble.ambient_dialogue(ctx, step)
    local actor, player, snapshot, commands = ctx.actor, ctx.player, ctx.snapshot, ctx.commands
    local current = ctx.current
    -- World observations only add a line to this actor's ChatElement. Run
    -- them before an owned scavenge or downtime action returns early; those
    -- activities occupy most calm play and must not silence nearby speakers.
    if SC.Dialogue and type(SC.Dialogue.ambientPulse) == "function" then
        decisionPreamble.call(ctx, step, "ambient-dialogue", SC.Dialogue.ambientPulse, actor, player, snapshot, commands, current)
    end
end

function decisionPreamble.medical_panel(ctx)
    local actor, snapshot, state, current = ctx.actor, ctx.snapshot, ctx.state, ctx.current
    -- The player is examining or treating this companion through the native
    -- health panel. The opening command already stopped its route; do not let
    -- a fresh downtime, need, crowd-yield, or combat recheck move the patient
    -- between vanilla treatment actions. Release the panel for immediate danger.
    local medicalPanel = SC.MedicalUI and type(SC.MedicalUI.current) == "function"
        and SC.MedicalUI.current() or nil
    if medicalPanel and medicalPanel.actor == actor then
        local immediate = tonumber(snapshot.immediateCount) or 0
        local human = snapshot.humanThreat
        if immediate > 0 or (human and human.visible == true) then
            SC.MedicalUI.close("danger")
        else
            if SC.Needs and SC.Needs.interruptRestMeal then SC.Needs.interruptRestMeal(actor) end
            state.current, state.currentKey = "medical", "player_medical_check"
            state.intent = "receiving_player_medical_check"
            state.lastHandledAt = current
            return true, true, state.intent
        end
    end
end

function decisionPreamble.resting_patient(ctx, step)
    local rescue = SC.Rescue
    local actor = ctx.actor
    if rescue and rescue.blocksMovement(actor) and rescue.mobility(actor) ~= "independent" then
        local state = ctx.state
        if SC.Needs and SC.Needs.restingMeal then
            decisionPreamble.call(ctx, step, "resting-meal", SC.Needs.restingMeal,
                actor, ctx.runtime, ctx.needs, ctx.snapshot, ctx.assessment, ctx.commands)
        end
        if SC.Medical and SC.Medical.restingCare then
            decisionPreamble.call(ctx, step, "resting-care", SC.Medical.restingCare,
                actor, ctx.runtime, ctx.assessment, ctx.snapshot)
        end
        state.current, state.currentKey = "medical", "resting_patient"
        state.intent = "waiting_for_help"
        state.lastHandledAt = ctx.current
        return true, true, state.intent
    end
end

function decisionPreamble.convoy_survival(ctx)
    local snapshot, assessment, needs, commands = ctx.snapshot, ctx.assessment, ctx.needs, ctx.commands
    local actor, player = ctx.actor, ctx.player
    -- A convoy emergency must hold its follow-car order suspended until the
    -- survival action releases control. Otherwise the next branch restarts
    -- the wheel immediately after Driving.stop() succeeds.
    local convoyEmergency = ownerNeedsImmediatePreemption("drive", snapshot,
        assessment, needs, commands,
        factionNeedsImmediateControl(actor, player, snapshot, commands), actor, player)
    if SC.Convoy and type(SC.Convoy.suspendForSurvival) == "function" then
        local token = SC.ActionSupervisor and SC.ActionSupervisor.current
            and SC.ActionSupervisor.current(actor) or nil
        local wasSuspended = SC.Convoy.isSurvivalSuspended(actor)
        local medicalStillActive = wasSuspended and token and token.owner == "medical"
        local needsStillActive = false
        if wasSuspended and SC.NativeActions
            and type(SC.NativeActions.needsStatus) == "function" then
            needsStillActive = SC.NativeActions.needsStatus(actor) == true
        end
        SC.Convoy.suspendForSurvival(actor,
            convoyEmergency or medicalStillActive or needsStillActive)
    end

    if SC.PickupService then SC.PickupService.suspendForSurvival(actor,convoyEmergency) end
    ctx.convoyEmergency = convoyEmergency
end

function decisionPreamble.driving(ctx)
    local actor, player, snapshot, commands = ctx.actor, ctx.player, ctx.snapshot, ctx.commands
    local convoyEmergency, state, current = ctx.convoyEmergency, ctx.state, ctx.current
    -- A drive owns its parked/waiting seat as well as its moving wheel. Keep
    -- autonomous combat and the stopped-vehicle exit policy behind that lease.
    if SC.Driving and type(SC.Driving.isDriving) == "function"
        and SC.Driving.isDriving(actor) then
        local factionEmergency = factionNeedsImmediateControl(actor, player, snapshot, commands)
        if convoyEmergency then
            local stopped, stopReason = SC.Driving.stop(actor,
                factionEmergency and "faction_priority" or "survival_priority")
            if not stopped then
                state.current, state.currentKey = "driving", "drive_stop_pending"
                state.intent = stopReason or "drive_stop_pending"
                return true, false, state.intent
            end
        else
            state.current, state.currentKey = "driving", "drive_route"
            state.intent, state.lastHandledAt = "driving", current
            warnAboutThreat(actor, snapshot, commands, state, current, true)
            warnAboutHeardThreat(actor, snapshot, state, current)
            Decision.remarkOnNoise(actor, snapshot, state, current)
            return true, true, "driving"
        end
    end
end

function decisionPreamble.camp_pickup(ctx)
    local convoyEmergency, actor, player, snapshot = ctx.convoyEmergency, ctx.actor, ctx.player, ctx.snapshot
    local state, current = ctx.state, ctx.current
    if SC.PickupService and not convoyEmergency then
        local handled,reason=SC.PickupService.step(actor,player,snapshot)
        if handled~=nil then
            state.current,state.currentKey="vehicle","camp_pickup"
            state.intent,state.lastHandledAt=reason or "camp_pickup",current
            return true, handled==true,state.intent
        end
    end
end

function decisionPreamble.hotwire(ctx)
    local actor, snapshot, state, current = ctx.actor, ctx.snapshot, ctx.state, ctx.current
    -- A manual hotwire owns the driver seat until the car resolves its native
    -- attempt. Run before the ordinary exit policy and follow movement.
    if SC.VehicleHotwire and SC.VehicleHotwire.active(actor) then
        local worked, why = SC.VehicleHotwire.step(actor, snapshot)
        state.current, state.currentKey = "vehicle", "hotwire"
        state.intent, state.lastHandledAt = why or "hotwire", current
        return true, worked == true, state.intent
    end
end

function decisionPreamble.field_trunk_unlock(ctx, step)
    local actor, player, snapshot, state = ctx.actor, ctx.player, ctx.snapshot, ctx.state
    local current = ctx.current
    -- Field work owns its short trunk-unlock seat until the follower is back
    -- on foot. Run before ordinary vehicle exit and follow movement.
    if SC.FieldWork and SC.FieldWork.unlocking
        and SC.FieldWork.unlocking(actor)
        and (tonumber(snapshot.immediateCount) or 0) == 0
        and (tonumber(snapshot.threatCount) or 0) == 0
        and snapshot.humanThreat == nil then
        local safe, worked, why = decisionPreamble.call(ctx, step, "field-trunk-unlock", SC.FieldWork.update, actor, player, snapshot)
        state.current, state.currentKey = "vehicle", "field_trunk_unlock"
        state.intent, state.lastHandledAt = safe and (why or "field_trunk_unlock")
            or "field_trunk_unlock_failed", current
        return true, safe and worked == true, state.intent
    end
end

function decisionPreamble.departure_preparation(ctx)
    local actor = ctx.actor
    ctx.departurePreparation = SC.Expedition
        and type(SC.Expedition.departurePreparationFor) == "function"
        and SC.Expedition.departurePreparationFor(actor) or nil
end

function decisionPreamble.car_boarding(ctx)
    local actor, departurePreparation, snapshot, state = ctx.actor, ctx.departurePreparation, ctx.snapshot, ctx.state
    local current = ctx.current
    -- Car expeditions reserve the exact native seat before motion. Drive
    -- ownership above still wins for the leader once the wheel is engaged.
    local carOrder = SC.ExpeditionCar
        and SC.ExpeditionCar.boardingOrderFor(actor) or nil
    if carOrder and not departurePreparation and (tonumber(snapshot.immediateCount) or 0) == 0 then
        if SC.WorkSteps and SC.WorkSteps.ownsAdopted and SC.WorkSteps.ownsAdopted(actor) then
            local released, why = SC.ActionSupervisor.cancel(actor, "expedition_boarding")
            if released ~= true then
                state.current, state.currentKey = "vehicle", "expedition_board"
                state.intent, state.lastHandledAt = why or "action_cancel_pending", current
                return true, true, state.intent
            end
        end
        if carOrder.returnApproach then
            local moving, why = SC.ExpeditionCar.boardMember(actor, carOrder, snapshot)
            state.current, state.currentKey = "vehicle", "expedition_return_to_car"
            state.intent, state.lastHandledAt = why or "expedition_return_to_car", current
            return true, moving == true, state.intent
        end
        -- A shelving or packing move begun at camp holds this actor's action
        -- owner, and this branch returns before logistics could finish it,
        -- so the seat would be refused until the boarding deadline. The
        -- departure outranks routine load management: release it first.
        if SC.Logistics and type(SC.Logistics.busy) == "function"
            and SC.Logistics.busy(actor) then
            SC.Logistics.reset(actor)
        end
        -- A completed pose that no supervised owner is left to claim still
        -- reads as a live native activity and refuses the seat. With no owner
        -- at all, nothing can still commit from it: clear it.
        local native = SC.NativeActions
        if SC.ActionSupervisor and type(SC.ActionSupervisor.current) == "function"
            and SC.ActionSupervisor.current(actor) == nil and native
            and type(native.visualStatus) == "function"
            and type(native.cancelVisual) == "function"
            and native.visualStatus(actor) == "completed" then
            native.cancelVisual(actor, "expedition_boarding")
        end
        local boarded, boardReason = SC.ExpeditionCar.boardMember(
            actor, carOrder, snapshot)
        state.current, state.currentKey = "vehicle", "expedition_board"
        state.intent, state.lastHandledAt = boardReason or "boarding", current
        return true, boarded == true, state.intent
    end
end

function decisionPreamble.departure_transfer(ctx, step)
    local commands, departurePreparation, convoyEmergency, snapshot = ctx.commands, ctx.departurePreparation, ctx.convoyEmergency, ctx.snapshot
    local actor, player, rootRuntime, state = ctx.actor, ctx.player, ctx.runtime, ctx.state
    local current = ctx.current
    -- A walking departure can inherit one real inventory transfer started at
    -- camp. Cancel its approach or finish that exact in-flight transaction;
    -- never begin another home deposit while the mission owns this actor.
    if commands.expeditionMember and not departurePreparation and not convoyEmergency
        and (tonumber(snapshot.immediateCount) or 0) == 0
        and SC.Logistics and type(SC.Logistics.busy) == "function"
        and SC.Logistics.busy(actor) and type(SC.Logistics.yieldToWork) == "function" then
        local released, releaseReason = SC.Logistics.yieldToWork(actor)
        if released ~= true then
            local safe, worked, why = decisionPreamble.call(ctx, step, "logistics", SC.Logistics.update, actor, player, rootRuntime)
            state.current, state.currentKey = "logistics", "expedition_transfer_settling"
            state.intent, state.lastHandledAt = safe and (why or releaseReason)
                or "expedition_transfer_failed", current
            return true, safe and worked == true, state.intent
        end
    end
end

function decisionPreamble.convoy(ctx)
    local snapshot, actor, player, state = ctx.snapshot, ctx.actor, ctx.player, ctx.state
    local current = ctx.current
    if SC.Convoy and (tonumber(snapshot.immediateCount) or 0) == 0 then
        local convoyHandled, convoyReason = SC.Convoy.step(actor, player, snapshot)
        if convoyHandled ~= nil then
            state.current, state.currentKey = "vehicle", "follow_car"
            state.intent, state.lastHandledAt = convoyReason or "follow_car", current
            return true, convoyHandled == true, state.intent
        end
    end
end

function decisionPreamble.combat_lease(ctx, step)
    local assessment, actor, utility, rootRuntime = ctx.assessment, ctx.actor, ctx.utility, ctx.runtime
    local state, current = ctx.state, ctx.current
    -- A completed hit may remove the final perceived threat before the native
    -- swing exits. Keep that animation owner even though evaluate() would no
    -- longer propose combat. Actionable critical medicine and native hit reactions
    -- retain precedence; a failed stationary hold must not fall through to Follow.
    if not assessment.downed and not (actionableMedical(actor, assessment, false)
        and (assessment.critical or assessment.health <= (utility.config("downedHealth"))))
        and SC.Combat and type(SC.Combat.holdNativeAttack) == "function" then
        local safe, held, holdReason = decisionPreamble.call(ctx, step, "combat-lease", SC.Combat.holdNativeAttack, actor, rootRuntime)
        if not safe or held ~= nil then
            state.current, state.currentKey = "combat", "combat"
            state.intent = holdReason or "native_combat_hold_failed"
            state.lastHandledAt = current
            return true, safe and held == true, state.intent
        end
    end
end

function decisionPreamble.preparation_handoff(ctx, step)
    local actor, departurePreparation, state, snapshot = ctx.actor, ctx.departurePreparation, ctx.state, ctx.snapshot
    local assessment, needs, commands, player = ctx.assessment, ctx.needs, ctx.commands, ctx.player
    local rootRuntime, current = ctx.runtime, ctx.current
    -- A mission changes the effective order without issuing another Commands
    -- serial. Settle the previous camp task before its native owner can hold
    -- this leader indefinitely. Do this once per preparation descriptor so a
    -- later gear pickup is never mistaken for the old task being cancelled.
    local preparation = SC.Expedition
        and type(SC.Expedition.fishingPreparationFor) == "function"
        and SC.Expedition.fishingPreparationFor(actor) or nil
    local preparationKind = "fishing_preparation"
    local woodPreparation = SC.Expedition
        and type(SC.Expedition.woodPreparationFor) == "function"
        and SC.Expedition.woodPreparationFor(actor) or nil
    if woodPreparation then
        preparation = woodPreparation.wood
        preparationKind = "wood_preparation"
    end
    if departurePreparation then
        preparation = departurePreparation
        preparationKind = "departure_preparation"
    end
    if preparation == nil then
        state.fishingPreparationHandoff = nil
    elseif state.fishingPreparationHandoff ~= preparation
        and (tonumber(snapshot.threatCount) or 0) == 0
        and not ownerNeedsImmediatePreemption("work", snapshot, assessment, needs,
            commands, factionNeedsImmediateControl(actor, player, snapshot, commands), actor, player) then
        local safe, settled, settleReason = decisionPreamble.call(ctx, step, preparationKind .. "-handoff", function()
                local packing = SC.Logistics and type(SC.Logistics.busy) == "function"
                    and SC.Logistics.busy(actor)
                local token = packing and SC.ActionSupervisor
                    and type(SC.ActionSupervisor.current) == "function"
                    and SC.ActionSupervisor.current(actor) or nil
                if token and (token.phase == "committing" or token.phase == "verifying"
                    or token.rollbackObligation ~= nil) then
                    if type(SC.Logistics.update) == "function" then
                        -- Only the transaction proven busy above is serviced;
                        -- its updater returns before selecting new logistics.
                        SC.Logistics.update(actor, player, rootRuntime)
                    end
                    return false, preparationKind .. "_inventory_pending"
                end
                if SC.BaseWork and type(SC.BaseWork.cancel) == "function" then
                    local cancelled, why = SC.BaseWork.cancel(actor,
                        "expedition_" .. preparationKind)
                    if cancelled ~= true then return false, why end
                end
                local cancelled, why = cancelWork(actor, state,
                    "expedition_" .. preparationKind)
                if cancelled ~= true then return false, why end
                if SC.Downtime and type(SC.Downtime.peek) == "function"
                    and type(SC.Downtime.cancel) == "function" then
                    local quiet = SC.Downtime.peek(actor)
                    if quiet and (quiet.active or quiet.curtainTask) then
                        local stopped, stopReason = SC.Downtime.cancel(actor,
                            "expedition_" .. preparationKind)
                        if stopped ~= true then return false, stopReason end
                    end
                end
                if packing and type(SC.Logistics.reset) == "function" then
                    SC.Logistics.reset(actor)
                end
                return true
            end)
        if not safe or settled ~= true then
            state.current, state.currentKey = preparationKind, preparationKind
            state.intent = settleReason or preparationKind .. "_handoff_pending"
            state.lastHandledAt = current
            return true, true, state.intent
        end
        state.fishingPreparationHandoff = preparation
    end
end

function decisionPreamble.generator_field_service(ctx)
    local actor, snapshot, assessment, needs = ctx.actor, ctx.snapshot, ctx.assessment, ctx.needs
    local commands, player, state, current = ctx.commands, ctx.player, ctx.state, ctx.current
    if SC.GeneratorServices and SC.GeneratorServices.fieldPending(actor) then
        local serviceUrgent = survivalNeedsImmediateControl(snapshot, assessment, needs, commands, actor, player)
            or factionNeedsImmediateControl(actor, player, snapshot, commands)
        local serviceHandled, serviceReason = SC.GeneratorServices.updateField(actor, commands, serviceUrgent)
        if serviceHandled ~= nil then
            state.current, state.currentKey = "generator_service", "generator_service"
            state.intent, state.lastHandledAt = serviceReason or "generator_service", current
            return true, serviceHandled == true, state.intent
        end
    end
end

function decisionPreamble.camp_fire(ctx, step)
    local actor, commands, snapshot, assessment = ctx.actor, ctx.commands, ctx.snapshot, ctx.assessment
    local needs, state, current = ctx.needs, ctx.state, ctx.current
    if SC.CampFireResponse then
        local safe, responding, why = decisionPreamble.call(ctx, step, "camp-fire", SC.CampFireResponse.update,
            actor, commands, snapshot, assessment, needs, ctx.settleCampFire)
        if safe and responding == true then
            state.current, state.currentKey = "base_work", "camp_fire"
            state.intent, state.lastHandledAt = why or "fire_extinguishing", current
            return true, true, state.intent
        end
    end
end

function decisionPreamble.owned_activity(ctx)
    local actor, player, snapshot, assessment = ctx.actor, ctx.player, ctx.snapshot, ctx.assessment
    local needs, commands, state, current = ctx.needs, ctx.commands, ctx.state, ctx.current
    local rootRuntime = ctx.runtime
    local held, heldReason, needsTransfer = holdOwnedActivityOrPacing(
        actor, player, snapshot, assessment, needs, commands, state, current, rootRuntime)
    if held then
        -- Callouts are speech only. A companion busy with an owned activity
        -- (reading, eating, base work, looting, treatment) or pausing between
        -- actions still names a zombie it sees, a walker it hears or a noise
        -- worth a word. Returning before them left every busy companion
        -- silent; only the silent hand signal waits until it is free.
        warnAboutThreat(actor, snapshot, commands, state, current, true)
        warnAboutHeardThreat(actor, snapshot, state, current)
        Decision.remarkOnNoise(actor, snapshot, state, current)
        -- Recheck transfers each beat so fresh medical urgency can interrupt
        -- and Needs can settle a finished transfer immediately.
        if not needsTransfer and commands.recruited and commands.expeditionMember ~= true
            and quietHoldOrders[commands.order]
            and (tonumber(assessment.bleedingCount) or 0) == 0 and not assessment.critical
            and quietSurroundings(actor, snapshot) then
            state.quietHold = { untilAt = current + QUIET_HOLD_MS, serial = commandSerialOf(actor) }
        end
        return true, true, heldReason
    end
end

function decisionPreamble.vehicle_exit(ctx)
    local actor, player, commands, snapshot = ctx.actor, ctx.player, ctx.commands, ctx.snapshot
    local state, current = ctx.state, ctx.current
    local vehicleHandled, vehicleReason = enforceVehicleExitPolicy(actor, player, commands, snapshot)
    if vehicleHandled ~= nil then
        state.current, state.currentKey = "vehicle", "vehicle_exit_policy"
        state.intent = vehicleReason or "vehicle_policy"
        state.lastHandledAt = current
        return true, vehicleHandled == true, state.intent
    end
end

function decisionPreamble.recognition(ctx, step)
    local actor, snapshot, commands, current = ctx.actor, ctx.snapshot, ctx.commands, ctx.current
    if SC.Quirks and type(SC.Quirks.observeRecognitionResolution) == "function" then
        decisionPreamble.call(ctx, step, "recognition-resolution", SC.Quirks.observeRecognitionResolution,
            actor, snapshot, commands, current)
    end
end

function decisionPreamble.threat_signal(ctx)
    local actor, snapshot, commands, state = ctx.actor, ctx.snapshot, ctx.commands, ctx.state
    local current = ctx.current
    local threatSignalled = warnAboutThreat(actor, snapshot, commands, state, current)
    warnAboutHeardThreat(actor, snapshot, state, current)
    Decision.remarkOnNoise(actor, snapshot, state, current)
    if threatSignalled then
        state.current, state.currentKey, state.intent = "alert", "threat_signal", "threat_signal"
        state.lastHandledAt = current
        return true, true, state.intent
    end
end

function decisionPreamble.crowd_yield(ctx, step)
    local actor, snapshot, state, current = ctx.actor, ctx.snapshot, ctx.state, ctx.current
    if SC.Navigation and type(SC.Navigation.serviceCrowdYield) == "function" then
        local safe, moved, moveReason = decisionPreamble.call(ctx, step, "crowd-yield", SC.Navigation.serviceCrowdYield, actor, snapshot)
        if safe and moved == true then
            state.current, state.currentKey = "movement", "crowd_yield"
            state.intent = moveReason or "crowd_yield_pathing"
            state.lastHandledAt = current
            return true, true, state.intent
        end
    end
end

decisionPreamble.steps = {
    { name = "valid_actor", kind = "hold", protect = false, writes = {},
        run = decisionPreamble.valid_actor },
    { name = "order_handback", kind = "observer", protect = true, writes = {},
        run = decisionPreamble.order_handback },
    { name = "initialize_state", kind = "setup", protect = false, writes = {},
        run = decisionPreamble.initialize_state },
    { name = "needs_rate", kind = "observer", protect = true, writes = {},
        run = decisionPreamble.needs_rate },
    { name = "senses", kind = "observer", protect = true, writes = {},
        run = decisionPreamble.senses },
    { name = "ladder_route", kind = "hold", protect = true, writes = { "intent", "lastHandledAt" },
        run = decisionPreamble.ladder_route },
    { name = "native_climb", kind = "hold", protect = false, writes = { "intent", "lastHandledAt" },
        run = decisionPreamble.native_climb },
    { name = "quiet_hold", kind = "hold", protect = false, writes = {},
        run = decisionPreamble.quiet_hold },
    { name = "conversation-danger", kind = "observer", protect = true, writes = {},
        run = decisionPreamble.conversation_danger },
    { name = "relationship", kind = "observer", protect = true, writes = {},
        run = decisionPreamble.relationship },
    { name = "commands_and_human_threat", kind = "setup", protect = false, writes = {},
        run = decisionPreamble.commands_and_human_threat },
    { name = "field-work-interrupt", kind = "observer", protect = true, writes = {},
        run = decisionPreamble.field_work_interrupt },
    { name = "formation_rejoin", kind = "observer", protect = true, writes = {},
        run = decisionPreamble.formation_rejoin },
    { name = "loot_and_combat", kind = "observer", protect = true, writes = {},
        run = decisionPreamble.loot_and_combat },
    { name = "habits-observe", kind = "observer", protect = true, writes = {},
        run = decisionPreamble.habits_observe },
    { name = "lighting", kind = "observer", protect = true, writes = {},
        run = decisionPreamble.lighting },
    { name = "autonomy", kind = "observer", protect = true, writes = {},
        run = decisionPreamble.autonomy },
    { name = "camp_alarm", kind = "observer", protect = true, writes = {},
        run = decisionPreamble.camp_alarm },
    { name = "stairs-forecast", kind = "observer", protect = true, writes = {},
        run = decisionPreamble.stairs_forecast },
    { name = "medical_assessment", kind = "setup", protect = false, writes = {},
        run = decisionPreamble.medical_assessment },
    { name = "needs_assessment", kind = "setup", protect = true, writes = {},
        run = decisionPreamble.needs_assessment },
    { name = "dead", kind = "hold", protect = false, writes = { "current", "currentKey", "intent" },
        run = decisionPreamble.dead },
    { name = "combat_banter", kind = "observer", protect = true, writes = {},
        run = decisionPreamble.combat_banter },
    { name = "ambient_dialogue", kind = "observer", protect = true, writes = {},
        run = decisionPreamble.ambient_dialogue },
    { name = "medical_panel", kind = "hold", protect = false, writes = { "current", "currentKey", "intent", "lastHandledAt" },
        run = decisionPreamble.medical_panel },
    { name = "resting_patient", kind = "hold", protect = false, writes = { "current", "currentKey", "intent", "lastHandledAt" },
        run = decisionPreamble.resting_patient },
    { name = "convoy_survival", kind = "setup", protect = false, writes = {},
        run = decisionPreamble.convoy_survival },
    { name = "driving", kind = "hold", protect = false, writes = { "current", "currentKey", "intent", "lastHandledAt" },
        run = decisionPreamble.driving },
    { name = "camp_pickup", kind = "hold", protect = false, writes = { "current", "currentKey", "intent", "lastHandledAt" },
        run = decisionPreamble.camp_pickup },
    { name = "hotwire", kind = "hold", protect = false, writes = { "current", "currentKey", "intent", "lastHandledAt" },
        run = decisionPreamble.hotwire },
    { name = "field_trunk_unlock", kind = "hold", protect = true, writes = { "current", "currentKey", "intent", "lastHandledAt" },
        run = decisionPreamble.field_trunk_unlock },
    { name = "departure_preparation", kind = "setup", protect = false, writes = {},
        run = decisionPreamble.departure_preparation },
    { name = "car_boarding", kind = "hold", protect = false, writes = { "current", "currentKey", "intent", "lastHandledAt" },
        run = decisionPreamble.car_boarding },
    { name = "departure_transfer", kind = "hold", protect = true, writes = { "current", "currentKey", "intent", "lastHandledAt" },
        run = decisionPreamble.departure_transfer },
    { name = "convoy", kind = "hold", protect = false, writes = { "current", "currentKey", "intent", "lastHandledAt" },
        run = decisionPreamble.convoy },
    { name = "combat_lease", kind = "hold", protect = true, writes = { "current", "currentKey", "intent", "lastHandledAt" },
        run = decisionPreamble.combat_lease },
    { name = "preparation_handoff", kind = "hold", protect = true, writes = { "current", "currentKey", "intent", "lastHandledAt" },
        run = decisionPreamble.preparation_handoff },
    { name = "generator_field_service", kind = "hold", protect = false, writes = { "current", "currentKey", "intent", "lastHandledAt" },
        run = decisionPreamble.generator_field_service },
    { name = "camp_fire", kind = "hold", protect = true, writes = { "current", "currentKey", "intent", "lastHandledAt" },
        run = decisionPreamble.camp_fire },
    { name = "owned_activity", kind = "hold", protect = false, writes = {}, ownerWrites = true,
        run = decisionPreamble.owned_activity },
    { name = "vehicle_exit", kind = "hold", protect = false, writes = { "current", "currentKey", "intent", "lastHandledAt" },
        run = decisionPreamble.vehicle_exit },
    { name = "recognition", kind = "observer", protect = true, writes = {},
        run = decisionPreamble.recognition },
    { name = "threat_signal", kind = "hold", protect = false, writes = { "current", "currentKey", "intent", "lastHandledAt" },
        run = decisionPreamble.threat_signal },
    { name = "crowd_yield", kind = "hold", protect = true, writes = { "current", "currentKey", "intent", "lastHandledAt" },
        run = decisionPreamble.crowd_yield },
}

function decisionPreamble.run(ctx)
    for index = 1, #decisionPreamble.steps do
        local step = decisionPreamble.steps[index]
        local stopped, handled, reason = step.run(ctx, step)
        if stopped then return true, handled, reason end
    end
end

function Decision.update(actor, player, runtime, roundTimestamp)
    local ctx = decisionPreamble.borrow(actor, player, runtime, roundTimestamp)
    local okay, stopped, handled, reason = pcall(decisionPreamble.run, ctx)
    if not okay or stopped then
        decisionPreamble.release(ctx)
        if not okay then error(stopped, 0) end
        return handled, reason
    end
    local utility, state, rootRuntime, current = ctx.utility, ctx.state, ctx.runtime, ctx.current
    local snapshot, commands, assessment, needs = ctx.snapshot, ctx.commands, ctx.assessment, ctx.needs
    decisionPreamble.release(ctx)
    local previousKind = state.current
    if previousKind and not DECISION_KINDS[previousKind] and KindRegistration.dropMissing(previousKind) then
        state.current, state.currentKey, state.intent, state.minimumUntil = nil, nil, nil, nil
    end
    local candidates = profiledDecisionPhase("evaluate", actor, evaluate,
        actor, player, snapshot, commands, assessment, needs, state, current)
    local selected = profiledDecisionPhase("targeting", actor,
        selectWithHysteresis, state, candidates, current)
    if not selected then
        if not utility.stop(actor) then
            state.intent = "idle_stop_rejected"
            return false, state.intent
        end
        state.current, state.currentKey, state.intent = "idle", nil, "stable_idle"
        return false, "no_candidate"
    end

    if not candidateDue(actor, selected, current)
        and not SC.Decision._siteRouteDue(actor, selected, commands, current) then
        -- Work discovery/transfer stays on its normal one-second cadence.
        -- While the same Scavenge task is approaching a container, Navigation
        -- owns the retained route and refreshes native movement input on every
        -- ordinary decision beat. Its input otherwise expires after 250 ms.
        if (selected.kind == "scavenge" or selected.kind == "encounter")
            and SC.Navigation and type(SC.Navigation.sustainScavenge) == "function"
            and SC.Encounter and type(SC.Encounter.peek) == "function" then
            local encounter = SC.Encounter.peek(actor)
            local task = encounter and encounter.task
            if task and task.phase == "approach" then
                local sustained, sustainReason = SC.Navigation.sustainScavenge(
                    actor, task, snapshot)
                if sustained then
                    state.current = selected.kind
                    state.currentKey = selected.key
                    state.intent = sustainReason or "approaching_container"
                    state.lastHandledAt = current
                    return true, state.intent
                end
            end
        end
        if retainedApproachKinds[selected.kind]
            and state.current == selected.kind and state.currentKey == selected.key
            and SC.Navigation
            and type(SC.Navigation.sustainDecisionApproach) == "function" then
            local sustained, sustainReason = SC.Navigation.sustainDecisionApproach(
                actor, selected.kind, selected.key, snapshot)
            if sustained then
                state.intent = sustainReason or "approaching"
                state.lastHandledAt = current
                return true, state.intent
            end
        end
        return false, "deferred"
    end

    local previous = state.current
    local previousKey = state.currentKey
    -- A combat re-check against zombies it just judged out of reach must not
    -- tear down the companion's own work; if it finds a real target, the next
    -- decision is no longer a re-check and preempts as usual.
    local recheck = selected.kind == "combat"
        and (selected.emergency ~= true or selected.criticalOnly == true)
        and onlyUnreachableThreats(actor, snapshot, current)
    local canLeave, leaveReason = cleanBeforeDecision(previous, selected, recheck, actor, state,
        commands, player, needs)
    if canLeave ~= true then return false, leaveReason end
    local navigationSerial = SC.Navigation
        and type(SC.Navigation.requestSerial) == "function"
        and SC.Navigation.requestSerial(actor) or 0
    local handled, reason = profiledDecisionPhase("delegate", actor, delegate,
        selected, actor, player, rootRuntime, commands, snapshot, state, assessment)
    if handled then state.safetyHoldSince, state.safetyHoldLastAt = nil, nil end
    if not handled and deferredToUrgentWork(reason) then
        -- Urgent work owns the actor for this pulse. Yield it intact: leave the
        -- selection bookkeeping alone so the next pulse re-selects against fresh
        -- senses, and leave any running safety-hold window untouched because the
        -- urgent action is what is now keeping the companion safe.
        state.intent = tostring(reason)
        state.lastHandledAt = current
        return true, state.intent
    end
    if not handled then
        local selectedFailure = reason
        local selectedRank = selected.safetyRank or safetyRank[selected.safetyTier] or 1
        local strictSafetyFallback = selectedRank >= safetyRank[Decision.SafetyTier.TACTICAL]
        -- A preferred subsystem may have no concrete action (for example no
        -- bandage). Try lower utilities once, without recursive subsystem calls.
        -- Survival/tactical decisions may only fall back within their own tier;
        -- descending to follow, loot, or downtime during danger is unsafe.
        for _, fallback in ipairs(candidates) do
            if fallback ~= selected and fallback.key ~= selected.key
                and (not strictSafetyFallback
                    or (fallback.safetyRank or safetyRank[fallback.safetyTier] or 1)
                        == selectedRank)
                and candidateDue(actor, fallback, current) then
                local fallbackNavigationSerial = SC.Navigation
                    and type(SC.Navigation.requestSerial) == "function"
                    and SC.Navigation.requestSerial(actor) or 0
                local fallbackHandled, fallbackReason = profiledDecisionPhase(
                    "delegate", actor, delegate, fallback, actor, player,
                    rootRuntime, commands, snapshot, state, assessment)
                if fallbackHandled then
                    handled, reason, selected = true, fallbackReason, fallback
                    navigationSerial = fallbackNavigationSerial
                    break
                end
            end
        end
        local dangerPresent = type(snapshot) == "table" and (
            (tonumber(snapshot.threatCount) or #(snapshot.threats or {})) > 0
            or (tonumber(snapshot.immediateCount) or #(snapshot.immediateAttackers or {})) > 0
            or snapshot.humanThreat ~= nil)
        if not handled and (selectedRank >= safetyRank[Decision.SafetyTier.SURVIVAL]
            or dangerPresent) then
            local heldKind = selected.kind
            local leashFollow = Decision._safetyLeashCandidate(actor, player, snapshot,
                selected, candidates, commands, state, current)
            local followOutcome = "rejoined_leader"
            if not leashFollow then
                leashFollow = Decision._targetlessFollowCandidate(selected, selectedFailure,
                    snapshot, candidates, commands)
                followOutcome = leashFollow and leashFollow.kind ~= "follow"
                    and "resumed_order" or "followed_leader"
            end
            if not leashFollow then
                leashFollow = Decision._unscoredExpeditionMoveCandidate(
                    selected, selectedFailure, candidates, commands)
                if leashFollow then followOutcome = "resumed_order" end
            end
            local outcome = "held"
            if leashFollow then
                local followNavigationSerial = SC.Navigation
                    and type(SC.Navigation.requestSerial) == "function"
                    and SC.Navigation.requestSerial(actor) or 0
                local followHandled, followReason = profiledDecisionPhase(
                    "delegate", actor, delegate, leashFollow, actor, player,
                    rootRuntime, commands, snapshot, state)
                if followHandled then
                    handled, reason, selected = true, followReason, leashFollow
                    navigationSerial = followNavigationSerial
                    outcome = followOutcome
                end
            end
            -- Nothing else to do while the only threats are out of reach:
            -- stand idle rather than freeze in an aiming hold.
            local tolerated = (selectedRank < safetyRank[Decision.SafetyTier.SURVIVAL]
                    or selected.criticalOnly == true)
                and onlyUnreachableThreats(actor, snapshot, current)
            if not handled and not tolerated then
                handled, reason = guardedSafetyHold(actor, snapshot, selected)
            elseif not handled then
                outcome = "idle_unreachable"
            end
            Decision._noteSafetyHold(actor, player, snapshot, heldKind, selectedFailure,
                state, current, outcome, commands.order)
        end
        if not handled then reason = selectedFailure end
    end

    if handled then
        if retainedApproachKinds[selected.kind] and SC.Navigation
            and type(SC.Navigation.retainDecisionApproach) == "function" then
            SC.Navigation.retainDecisionApproach(actor, selected.kind,
                selected.key, navigationSerial)
        end
        if previousKey ~= selected.key then
            state.enteredAt = current
            state.minimumUntil = current + (utility.config("decisionMinStateMs"))
        end
        state.current = selected.kind
        state.currentKey = selected.key
        state.intent = reason or selected.kind
        state.score = selected.score
        state.lastHandledAt = current
        return true, state.intent
    end
    state.intent = reason or "not_handled"
    return false, state.intent
end

Decision._doWorkForTests = doWork
Decision._cancelWorkForTests = cancelWork

function Decision.peek(actor)
    return actor and states[actor] or nil
end

function Decision.cancelWork(actor, reason)
    if actor == nil then return false, "invalid_actor" end
    local state = states[actor]
    if not state then
        if SC.Encounter and type(SC.Encounter.cancelPlayerSupply) == "function" then
            SC.Encounter.cancelPlayerSupply(actor)
        end
        local runtime = U().peekActorState(actor)
        state = runtime and runtime.decision or nil
    end
    if not state then
        if SC.NativeActions and type(SC.NativeActions.cancelWork) == "function" then
            return SC.NativeActions.cancelWork(actor, reason)
        end
        return true, reason or "no_work_state"
    end
    return cancelWork(actor, state, reason)
end

function Decision.reset(actor)
    if actor then
        Decision.cancelWork(actor, "decision_reset")
        if SC.Needs and type(SC.Needs.reset) == "function" then SC.Needs.reset(actor) end
        if SC.Logistics and type(SC.Logistics.reset) == "function" then SC.Logistics.reset(actor) end
        if SC.NativeActions and type(SC.NativeActions.resetActivity) == "function" then
            SC.NativeActions.resetActivity(actor)
        end
        if SC.Locomotion and type(SC.Locomotion.reset) == "function" then
            SC.Locomotion.reset(actor)
        end
        states[actor] = nil
        local runtime = U().peekActorState(actor)
        if runtime then runtime.decision = nil end
    else
        for candidate, state in pairs(states) do
            cancelWork(candidate, state, "decision_reset")
        end
        states = setmetatable({}, { __mode = "k" })
        workReservations = {}
        lastGroupThreatWarningAt = -math.huge
    end
end

-- Combat is not loaded in every context that reads a snapshot, and the existing
-- code guards SC.Combat for exactly that reason. A missing combat module
-- degrades to the old broad value rather than throwing.
function Decision._engagementPressure(snapshot)
    local combat = SC.Combat
    if type(combat) == "table" and type(combat._engagementPressure) == "function" then
        return combat._engagementPressure(snapshot)
    end
    return math.max(0, tonumber(type(snapshot) == "table" and snapshot.pressure) or 0)
end

function Decision.resetAll()
    for actor, state in pairs(states) do cancelWork(actor, state, "world_reset") end
    local modules = { SC.Locomotion, SC.Senses, SC.ZombieTargeting, SC.Navigation, SC.Combat, SC.Medical, SC.Needs,
        SC.Logistics, SC.Encounter, SC.Downtime, SC.BaseWork, SC.Positioning, SC.Commands }
    modules[#modules + 1] = SC.FactionLife
    modules[#modules + 1] = SC.FactionContracts
    modules[#modules + 1] = SC.FactionBehavior
    for _, module in ipairs(modules) do
        if type(module) == "table" and type(module.reset) == "function" then
            local ok, result = pcall(module.reset, nil)
            if not ok or result == false then return false, "reset_failed" end
        end
    end
    states = setmetatable({}, { __mode = "k" })
    workReservations = {}
    leaderStillness = setmetatable({}, { __mode = "k" })
    if SC.NativeActions and type(SC.NativeActions.resetWork) == "function" then
        SC.NativeActions.resetWork(nil)
    end
    if SC.NativeActions and type(SC.NativeActions.resetActivity) == "function" then
        SC.NativeActions.resetActivity(nil)
    end
    if SC.NativeActions and type(SC.NativeActions.resetFinal) == "function" then
        SC.NativeActions.resetFinal(nil)
    end
    if SC.NativeActions and type(SC.NativeActions.resetNeeds) == "function" then
        SC.NativeActions.resetNeeds(nil)
    end
    if SC.NativeActions and type(SC.NativeActions.clearVisual) == "function" then
        SC.NativeActions.clearVisual(nil)
    end
    lastGroupThreatWarningAt = -math.huge
    KindRegistration.missing = {}
    if U() and type(U().clearActorState) == "function" then U().clearActorState(nil) end
    return true
end

return Decision
