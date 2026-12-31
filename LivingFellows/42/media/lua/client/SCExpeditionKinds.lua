-- SPDX-License-Identifier: MIT
-- Trip type is the runtime definition. Mission kind is the existing saved
-- discriminator. Planner, map and progress-report kinds each keep their names.
-- Launch plans and restored active itineraries each bind a runtime trip row.
-- Repeat plans and archived debriefs have no saved row. Repeat keys use their
-- planner namespace. Debrief validation, copy, missing Trap Line work, export
-- schema selection and planner display derive their policy from legacy fields.
LivingFellows = LivingFellows or {}

local SC = LivingFellows
if not SC.SupplyCategories and type(require) == "function" then require "SCSupplyCategories" end
if not SC.ExpeditionPhases and type(require) == "function" then require "SCExpeditionPhases" end
local Phases = SC.ExpeditionPhases
local Kinds = {}
SC.ExpeditionKinds = Kinds

Kinds.contract = {
    id = "Stable identifier for this trip type.",
    missionKind = "Kind stored on the plan and saved itinerary.",
    block = "Type-specific itinerary block, or false.",
    category = "Special Search request category, or false for the default.",
    plannerKinds = "Existing planner draft kinds, or false.",
    view = "Visible expedition status, preparation, and radio presentation, or false.",
    workSafety = "Work phases and crew threat rules, or false.",
    plannerUI = "Player options, labels, draft and preview policy, or false.",
    deliveryUI = "Presentation of this type's deliveries, or false.",
    mapTarget = "Existing map target kind, or false.",
    mapArea = "The map selector supports area selection.",
    mapKnownOnly = "The known-only destination setting applies to this map target.",
    mapBoundsMargin = "Distance outside the named map bounds allowed by the target.",
    reportKind = "Named progress report kind, or false for legacy unnamed or no report.",
    report = "Progress report validation and copy hooks, or false.",
    deliversToCamp = "Uses ordinary expedition delivery rather than Send Home handover.",
    legacyDelivery = "Creates a delivery even without a marked return camp.",
    requireFreeDelivery = "Needs a free delivery slot even without a marked camp.",
    prevalidateDelivery = "The raw work block requires queue capacity before plan validation.",
    deliveryQueueReason = "Existing full-queue refusal.",
    module = "Feature owner on LivingFellows, or false for shared implementation.",
    viewKind = "Kind published by the companion view.",
    nearbyCancelable = "Uses nearby expedition cancellation.",
    cancelPending = "Tests pending type-specific return work, or false.",
    earlyReturnReasons = "Reasons allowed to return before work starts, or false.",
    resourceBlock = "Itinerary block whose receipts are visible in the expedition panel, or false.",
    plannedSite = "Produces the type-specific destination label, or false.",
    preferSiteLabel = "The type-specific destination takes priority over map and building labels.",
    radioService = "Name of the radio contact serving this trip.",
    radio = "Trip-specific order, recall and status report policy.",
    radioStatus = "Status is always available, requires this work block, or is unavailable.",
    launch = "Departure policy and type-specific preparation hooks.",
    site = "Work-site start and return handling, or false.",
    route = "Arrival and special travel behavior, or false for the shared route.",
    validatePlan = "Validates the specialized work block or false for shared validation.",
    repeatPlan = "Existing repeat-plan key, selection and request policy, or false.",
    deliveryKind = "Named camp delivery record kind or false for the original unnamed record.",
    integration = "Camp delivery validation, cargo and update hooks.",
    debrief = "Return report validation, copy and completion hooks.",
    pulse = "Trip-specific steps in the ordered expedition pulse.",
    departure = "Departure gear, cargo and preparation policy, or false.",
    save = "Specialized saved schema and restore hooks, or false for the shared walking format.",
}

-- Helpers are grouped in tables to keep file-scope locals under the Kahlua limit.
local Report, Work, Launch, Plan, Departure, Pulse = {}, {}, {}, {}, {}, {}

function Report.countWithin(value, minimum, maximum)
    return type(value) == "number" and value >= minimum and value <= maximum
        and value == math.floor(value)
end

function Report.ordinaryReport(value, validHour, maximumCollected, minimumRequested, maximumRequested)
    return validHour(value.at)
        and Report.countWithin(value.collected, 0, maximumCollected)
        and Report.countWithin(value.requested, minimumRequested, maximumRequested)
        and type(value.phase) == "string" and #value.phase <= 32
        and (value.mode == nil or value.mode == "count" or value.mode == "full")
        and (value.carried == nil or Report.countWithin(value.carried, 0, 256))
        and (value.stored == nil or Report.countWithin(value.stored, 0, 256))
end

function Report.copyOrdinaryReport(value)
    return { at = value.at, collected = value.collected,
        requested = value.requested, phase = value.phase,
        kind = value.kind, mode = value.mode, carried = value.carried, stored = value.stored,
        supplyCategory = value.kind == nil and value.supplyCategory or nil }
end

function Report.validSearchReport(value, validHour, scout, validSearch)
    local named = value.supplyCategory ~= nil
    local maximum = 16
    -- An acknowledgement can trail the active pack search, never exceed it.
    if not named and type(value.collected) == "number" and value.collected > maximum then
        local search = type(scout) == "table" and scout.kind == "search" and scout.search
        if type(validSearch) ~= "function" or not validSearch(search)
            or search.request.fillPacks ~= true or value.requested ~= search.request.quantity then
            return false
        end
        maximum = #search.acquisitions
    end
    return (not named or SC.StableValue.isAddonKind(value.supplyCategory))
        and Report.ordinaryReport(value, validHour, maximum, 1, named and 16 or 8)
end

function Report.validScoutReport(value, validHour)
    return Report.ordinaryReport(value, validHour, 16, 0, 8)
end

function Report.validWoodReport(value, validHour)
    return Report.ordinaryReport(value, validHour, 256, 1, 256)
end

function Report.validForageReport(value, validHour)
    local owner = SC.ForageExpedition
    return owner and validHour(value.at) and type(value.phase) == "string" and #value.phase <= 32
        and Report.countWithin(value.collected, 0, owner.MAX_CARGO)
        and Report.countWithin(value.discarded, 0, 100000)
end

function Report.copyForageReport(value)
    return { kind = "forage", at = value.at, phase = value.phase, collected = value.collected,
        discarded = value.discarded, source = "radio" }
end

function Report.validTrapReport(value, validHour)
    return validHour(value.at) and (value.mode == "set" or value.mode == "check")
        and (value.phase == "preparing" or value.phase == "outbound" or value.phase == "working"
            or value.phase == "returning" or value.phase == "delivered")
        and Report.countWithin(value.sites, 0, 4)
end

function Report.copyTrapReport(value)
    return { kind = "trap_line", at = value.at, mode = value.mode,
        phase = value.phase, sites = value.sites, source = "radio" }
end

function Report.validFuelReport(value)
    return SC.ExpeditionFuel and SC.ExpeditionFuel.validReport(value)
end

function Report.copyFuelReport(value)
    if not SC.ExpeditionFuel.validReport(value) then return nil end
    return { kind = "fuel", at = value.at, phase = value.phase, requested = value.requested,
        collected = value.collected, carFuelAdded = value.carFuelAdded,
        generatorFuelUsed = value.generatorFuelUsed, carriedLitres = value.carriedLitres,
        storedLitres = value.storedLitres, filled = value.filled, cans = value.cans,
        reason = value.reason, source = "radio" }
end

function Work.pendingReason(pending, reason)
    if reason == nil then return pending end
    return pending == reason
end

function Work.trapCancelPending(line, reason)
    return line and Work.pendingReason(line.pendingReturn, reason)
end

function Work.woodCancelPending(wood, reason)
    return wood and (Work.pendingReason(wood.pendingReturnReason, reason)
        or Work.pendingReason(wood.pendingCarReturnReason, reason))
end

function Work.fuelCancelPending(fuel, reason)
    return reason == nil and fuel and fuel.cleanupRequested
end

function Work.forageSite(itinerary)
    return itinerary.forage and itinerary.forage.site.label
end

function Work.trapSite(itinerary)
    return itinerary.trapLine and ("Trap line " .. itinerary.destination.x .. ", " .. itinerary.destination.y)
end

function Work.fishingSite(itinerary)
    return itinerary.search and itinerary.search.request.category == "fish"
        and ("Fishing bank " .. itinerary.destination.x .. ", " .. itinerary.destination.y)
end

function Work.woodSite(itinerary)
    return itinerary.wood and itinerary.wood.sites[itinerary.wood.siteIndex].label
end

function Work.fuelSite(itinerary)
    return itinerary.fuel and itinerary.fuel.sites[itinerary.fuel.siteIndex].label
end

function Launch.launchPolicy(options)
    return {
        minimumDistance = options.minimumDistance,
        radius = options.radius or false,
        driveRadius = options.driveRadius or false,
        radiusOption = options.radiusOption or "expeditionDestinationRadius",
        fieldTrip = options.fieldTrip == true,
        admit = options.admit or false,
        prepare = options.prepare or false,
        roadGoal = options.roadGoal or false,
        approveCar = options.approveCar or false,
        approveBeforeTrap = options.approveBeforeTrap == true,
        planCar = options.planCar or false,
        mapKind = options.mapKind or false,
        validateMap = options.validateMap or false,
        validateRoute = options.validateRoute or false,
        installWork = options.installWork or false,
        afterScout = options.afterScout or false,
    }
end

function Launch.prepareForage(plan, context)
    local work = SC.ForageExpedition
    if not work then return false, "forage_unavailable" end
    return work.prepareLaunchPlan(plan, context)
end

function Launch.approveForageCar(plan, context)
    if not SC.ForageExpedition.inRange(context.carPlan.exit, plan.destination) then
        return false, "forage_too_far_from_road"
    end
    return true
end

function Launch.approveWoodCar(plan, context)
    if plan.wood and plan.wood.version == 2
        and not SC.ExpeditionTargets.woodAreaReachable(plan.wood.areaBounds, context.carPlan.exit) then
        return false, "wood_area_car_reach"
    end
    return true
end

function Launch.validateWoodMap(plan, target)
    if not SC.ExpeditionTargets.matchesMission(target, { kind = "wood", wood = plan.wood }) then
        return false, "map_target_changed"
    end
    return true
end

function Launch.validateFishingMap(plan, target)
    if plan.destination.x ~= target.anchor.x or plan.destination.y ~= target.anchor.y then
        return false, "map_target_changed"
    end
    return true
end

function Launch.validateFuelMap(plan, target)
    local fuel = plan.fuel
    local sites = type(fuel) == "table" and fuel.sites
    local firstSite = type(sites) == "table" and sites[1]
    if type(firstSite) ~= "table" then return false, "invalid_scout_plan" end
    if firstSite.id ~= target.id then return false, "map_target_changed" end
    return true
end

function Launch.installFishingWork(scout, _, context)
    if SC.Fishing and not SC.Fishing.checkGear(context.leader) then
        scout.fishingPreparation = { reason = "fishing_preparing_rod" }
    end
    return true
end

function Launch.finishFishingLaunch(scout, context)
    if scout.fishingPreparation then
        local _, missing = SC.Fishing.checkGear(context.leader)
        if missing == "fishing_bait_missing" then
            scout.fishingPreparation.reason = "fishing_preparing_bait"
        end
    end
end

function Launch.admitHome(plan, context)
    local ready, reason
    if SC.HomeTrip then ready, reason = SC.HomeTrip.validateStart(context.records, plan) end
    if ready ~= true then return false, reason or "home_service_unavailable" end
    return true
end

function Launch.planHomeCar(plan, context)
    local car, reason = SC.ExpeditionCar.prepareField(context.records,
        plan.fieldVehicle or SC.Vehicle.loadedBySqlId(plan.vehicleSqlId), context.homeBase,
        { reviewedPlan = plan.fieldCarPlan })
    if car and not SC.HomeTrip.sameStop(plan.home.carStop, car.homeStop) then
        return nil, "home_review_changed"
    end
    return car, reason
end

function Launch.validateHomeRoute(plan, context)
    local car = context.carPlan
    local distance = car and car.distance
        or SC.HomeTrip.routeDistance(context.roadRoute, context.leader, plan.destination)
    if type(distance) ~= "number" or distance > (car and 5000 or 1000) then
        return false, "home_too_far"
    end
    return true
end

function Launch.installHomeWork(scout, plan, context)
    scout.home = SC.HomeTrip.copyState(plan.home)
    if context.carPlan then
        scout.vehicle = SC.ExpeditionCar.fieldDescriptor(context.carPlan, plan.home.camp)
        if not scout.vehicle then return false, "home_invalid_plan" end
        Phases.set(scout, scout.vehicle.state)
    end
    return true
end

function Plan.acceptRepeat(policy, itinerary)
    local block = policy.block and itinerary[policy.block]
    local intent = itinerary.mapTarget and "map" or policy.automatic and "automatic" or "place"
    return block and block.request or nil, intent
end

function Plan.repeatPolicy(kind, block, automatic, copier)
    return { kind = kind, block = block, automatic = automatic, copy = copier, accept = Plan.acceptRepeat }
end

function Plan.copySearchRepeat(category)
    return function(value, context)
        local request = value.request
        if not context.validRequest(request)
            or (request.category == "fish") ~= (category == "fish")
            or (request.category == "forage") ~= (category == "forage") then return false end
        return true, context.copyRequest(request)
    end
end

function Plan.copyWoodRepeat(value, context)
    if not context.validWoodRequest(value.request) then return false end
    return true, context.copyWoodRequest(value.request)
end

function Plan.copyFuelRepeat(value)
    if type(value.request) ~= "table" or value.travelMode ~= "drive" or not SC.ExpeditionFuel then return false end
    local request = SC.ExpeditionFuel.normalizeRequest(value.request)
    return request ~= nil, request
end

function Plan.integrationPolicy(options)
    options = options or {}
    return {
        floorCargo = options.floorCargo == true,
        create = options.create or false,
        cargo = options.cargo or false,
        validate = options.validate or false,
        updateBeforeReady = options.updateBeforeReady or false,
        updateReady = options.updateReady or false,
        updateNoItem = options.updateNoItem or false,
        updateItem = options.updateItem or false,
    }
end

function Plan.integrationMethod(name)
    return function(...) return SC.ExpeditionIntegration[name](...) end
end

function Plan.workDebrief(workBlock, woodRequest, receiptLimit, allowBycatch)
    return {
        workBlock = workBlock,
        valid = function(_, value, context)
            local validator = woodRequest and context.validWoodRequest or context.validRequest
            return context.validWork(value, validator, receiptLimit)
        end,
        copy = function(_, value, context)
            local copier = woodRequest and context.copyWoodRequest or context.copyRequest
            return context.copyWork(value, copier, allowBycatch)
        end,
        finish = function(kind, active, context)
            local copier = woodRequest and context.copyWoodRequest or context.copyRequest
            return context.finishWork(active, workBlock, kind.missionKind, copier, allowBycatch)
        end,
    }
end

function Departure.departurePolicy(options)
    options = options or {}
    return {
        begin = true,
        pending = options.pending or false,
        pendingOrder = options.pendingOrder or false,
        update = options.update or false,
        finish = options.finish or false,
        finishOrder = options.finishOrder or false,
        cargoWeight = options.cargoWeight or function() return 1 end,
        cargoOverride = options.cargoOverride or false,
        cargoOrder = options.cargoOrder or false,
        keepItems = options.keepItems or false,
        cargoItem = options.cargoItem or false,
        emptyCargo = options.emptyCargo == true,
        prepareCargo = options.prepareCargo or false,
        reopen = options.reopen or false,
        retry = options.retry or false,
    }
end

function Departure.workPreparing(work, stage)
    if stage == "sync" then return work and work.preparation == true end
    return work and work.preparation
end

function Departure.fishingPreparing(scout, stage)
    if stage == "sync" then return scout.fishingPreparation ~= nil end
    return scout.fishingPreparation
end

function Departure.prepareFishingGear(active, actor, preparation)
    local scout, fishing = active.scout, SC.Fishing
    local search = scout.search
    if search and search.request.category == "fish" and active.leader.actor == actor
        and fishing and fishing.checkGear and not fishing.checkGear(actor) then
        local _, missing = fishing.checkGear(actor)
        scout.fishingPreparation = { reason = missing == "fishing_bait_missing"
            and "fishing_preparing_bait" or "fishing_preparing_rod" }
        for _, member in ipairs(preparation.members) do member.ready, member.retryRequested = false, true end
        return true
    end
    return false
end

function Departure.finishWoodDeparture(active, preparation)
    local scout, wood = active.scout, SC.ExpeditionWood
    if not scout.wood or not wood or not wood.departureReady then return false end
    local allowed = {}
    for _, row in ipairs(preparation.members) do allowed[row.id] = row.allowHeldBag ~= false end
    local ready, issue = wood.departureReady(active.roster, scout.wood,
        scout.vehicle and scout.vehicle.state ~= "abandoned" and scout.vehicle or nil,
        { allowHeldById = allowed })
    return true, ready, issue
end

function Departure.keepWoodGear(scout, actor)
    local wood = SC.ExpeditionWood
    if not scout.wood or not wood or not wood.departureGear then return false end
    local items, allowHeldBag = wood.departureGear(actor, scout.wood)
    return true, items, allowHeldBag
end

function Departure.reopenWoodDeparture(scout, preparation, issue)
    if not scout.wood or issue ~= "wood_axe_missing" then return false end
    scout.wood.preparation, scout.wood.preparationReason = true, "wood_preparing_axes"
    for _, row in ipairs(preparation.members) do row.ready, row.retryRequested = false, true end
    return true
end

function Departure.prepareFuelCargo(scout)
    if not scout.fuel or scout.fuel.prepared then return false end
    scout.fuel.preparation, scout.fuel.stage = true, "finding_cans"
    return true
end

function Departure.finishFuelDeparture(active)
    local fuel = active.scout.fuel
    if fuel then return true, fuel.prepared == true, "fuel_preparation_pending" end
    return false
end

function Departure.fuelDepartureWeight(scout)
    if scout.fuel then return true, SC.ExpeditionFuel.departureCargoWeight() end
    return false
end

function Departure.checkTrapCargo(scout)
    -- Setup already carries its exact traps and bait. A check needs catch space.
    if scout.trapLine and scout.trapLine.mode == "set" then return true, 0 end
    return false
end

local ordinaryDeparture = Departure.departurePolicy()

function Pulse.pulsePolicy(options)
    options = options or {}
    return {
        beforeClock = options.beforeClock or false,
        outer = options.outer or false,
        trapReturn = options.trapReturn or false,
        fuelCleanup = options.fuelCleanup or false,
        woodCarReturn = options.woodCarReturn or false,
        woodReturn = options.woodReturn or false,
        forageReturn = options.forageReturn or false,
        fuelParked = options.fuelParked or false,
        woodSafety = options.woodSafety or false,
    }
end

function Pulse.pulseStep(name)
    return function(scout, frame, steps) return steps[name](scout, frame) end
end

Kinds.sharedPulse = Pulse.pulsePolicy()

function Pulse.stopForageOnLeaderLoss(active, expedition)
    local stopped, reason = expedition._stopForageWork(active, "expedition_leader_dead")
    if stopped ~= true then return false, reason or "forage_action_settling" end
    return true
end

function Pulse.stopTrapLineOnLeaderLoss(active, expedition)
    local stopped, reason = expedition._stopTrapLineWork(active, "expedition_leader_dead")
    if stopped ~= true then return false, reason or "trap_line_action_settling" end
    return true
end

function Pulse.stopWoodOnLeaderLoss(active)
    local work = active.scout and active.scout.wood
    if not work then return true end
    local stopped, reason = SC.ExpeditionWood.stop(work, "expedition_leader_dead")
    if stopped ~= true then return false, reason or "wood_work_settling" end
    return true
end

function Pulse.prepareDeadCargoDelivery(active, unavailable)
    local record = active.integration or SC.ExpeditionIntegration.create(active)
    if not record then return true, false, nil, unavailable end
    SC.ExpeditionIntegration.refresh(record)
    return true, true, record
end

function Pulse.recoverDeadWood(active)
    local work = active.scout and active.scout.wood
    if not work then return false end
    work.endReason = "all_dead"
    return Pulse.prepareDeadCargoDelivery(active, "wood_recovery_record_unavailable")
end

function Pulse.recoverDeadFuel(active)
    if not (active.scout and active.scout.fuel) then return false end
    local stopped, reason = SC.ExpeditionFuel.stop(active, "all_dead")
    if not stopped then return true, false, nil, reason end
    local work = active.scout.fuel
    work.endReason = "all_dead"
    if work.generator then work.generatorWarning = "fuel_generator_left_for_manual_recovery" end
    return Pulse.prepareDeadCargoDelivery(active, "fuel_recovery_record_unavailable")
end

function Pulse.deadFuelDebrief(active)
    if active.scout.fuel then return SC.ExpeditionFuel.debrief(active) end
end

function Pulse.savePolicy(schema, module, workPhase, missingReason, export)
    return {
        schema = schema, workPhase = workPhase, export = export,
        restore = function(saved, context, kind)
            local owner = SC[module]
            if not owner and missingReason then return false, missingReason end
            return owner.restoreMission(saved, context, kind)
        end,
    }
end

local TripRadio = { reports = {}, recalls = {} }
TripRadio.scoutReports = {
    outbound = { "ScoutOutbound", "Still on our way. We haven't reached the site yet." },
    driving_out = { "ScoutDriving", "We're still driving. We haven't reached the site yet." },
    observing = { "ScoutObserving", "We're here. Taking a look around." },
    inbound = { "ScoutInbound", "We're on our way back to camp." },
    awaiting_player = { "ScoutWaiting", "We're holding here for you." },
}

function TripRadio.policy(options)
    options = options or {}
    return {
        send = options.send or false, report = options.report or false, reportRank = options.reportRank or false,
        recallAtArrival = options.recallAtArrival or false, pendingReturn = options.pendingReturn or false,
        cargoCounts = options.cargoCounts or false, supplyTopic = options.supplyTopic or false,
        supplyFormat = options.supplyFormat or false, describeScout = options.describeScout or false,
    }
end

function TripRadio.sendHome(active, player, command, payload, endpoint, expectedItem)
    if endpoint ~= nil then return false, "home_radio_unavailable" end
    local verb = command == "come_back" and "come_back" or command == "hold_position" and "hold"
        or command == "progress_report" and payload == "status" and "status"
        or command == "expedition_decision" and payload == "push_on" and "push_on"
    if not verb then return false, "home_radio_unavailable" end
    return SC.HomeTrip.requestRadio(player, verb, active.radioSession, expectedItem)
end

function TripRadio.reportTrapLine(active, routeNote, context, kind)
    local line, speak = active.scout.trapLine, context.speech
    if not line then return nil end
    local report = { kind = kind.reportKind, at = context.worldHour() or 0,
        mode = line.mode, phase = line.phase, sites = #line.sites }
    local count = report.sites
    local detail = speak(count == 1 and "TrapProgressOne" or "TrapProgress",
        "We've marked " .. count .. (count == 1 and " trap site." or " trap sites."), count)
    local phaseKey = "UI_SC_Expedition_TrapLinePhase_" .. report.phase
    local phase = type(getText) == "function" and getText(phaseKey)
    if routeNote then detail = detail .. " " .. routeNote
    elseif phase and phase ~= phaseKey then detail = detail .. " " .. phase .. "." end
    return report, detail
end

function TripRadio.reportFuel(active, routeNote, context)
    local scout = active.scout
    if not scout.fuel then return nil end
    local report = SC.ExpeditionFuel.progress(active)
    report.at, report.phase, report.source = context.worldHour() or 0, scout.phase, "radio"
    report.requested = scout.fuel.request.quantity or report.cans
    local detail = string.format("We put %.1f litres in the tank and filled %d of %d cans. %.1f litres with us, %.1f at camp. %s",
        report.carFuelAdded, report.filled, report.cans, report.carriedLitres, report.storedLitres,
        routeNote or SC.ExpeditionFuel.reason(report.reason) or "We're still working on it.")
    return report, detail
end

function TripRadio.reportForage(active, routeNote, context, kind)
    local scout, speak = active.scout, context.speech
    if not scout.forage then return nil end
    local report = { kind = kind.reportKind, at = context.worldHour() or 0, phase = scout.phase,
        collected = #scout.search.acquisitions, discarded = scout.forage.discarded }
    local count = report.collected
    local detail = speak(count == 1 and "ForageProgressOne" or "ForageProgress",
        "We've picked up " .. count .. (count == 1 and " forage find." or " forage finds."), count)
    if report.discarded > 0 then
        local discarded = report.discarded
        detail = detail .. " " .. speak(discarded == 1 and "ForageDiscardedOne" or "ForageDiscarded",
            "We left " .. discarded .. (discarded == 1 and " poisoned find." or " poisoned finds."), discarded)
    end
    if routeNote then detail = detail .. " " .. routeNote end
    return report, detail
end

function TripRadio.describeScout(scout, report, routeNote, speak)
    local travel, phase = scout.vehicle and scout.vehicle.state, report.phase
    local reportLine = TripRadio.scoutReports[travel == "driving_out" and phase == "outbound" and travel or phase]
    local detail = routeNote
    local site = scout.site and scout.site.label
    if not detail and phase == "observing" and site and site ~= "" then
        detail = speak("ScoutAtSite", "We're at " .. site .. ". Taking a look around.", site)
    end
    return detail or reportLine and speak(reportLine[1], reportLine[2])
        or speak("ScoutProgress", "We're still out here.")
end

function TripRadio.woodCargo(active, search)
    local car = active.scout.vehicle
    return SC.ExpeditionWood.cargoCounts(search, active.roster, nil, car and car.sqlId)
end

function TripRadio.supplyDetail(policy, report, routeNote, speak)
    local detail = speak(policy.supplyTopic, string.format(policy.supplyFormat, report.collected, report.requested),
        report.collected, report.requested)
    if report.carried then
        detail = detail .. " " .. speak("CargoProgress",
            "We've got " .. report.carried .. " loaded or in hand.", report.carried)
    end
    local phase = report.phase
    local phaseKey = "UI_SC_Expedition_Phase_" .. phase
    local phaseText = type(getText) == "function" and getText(phaseKey)
    if routeNote then return detail .. " " .. routeNote end
    if phase == "abandoned" then
        return detail .. " " .. speak("CarLeftBehind", "We had to leave the car behind.")
    end
    if phaseText and phaseText ~= phaseKey then
        return detail .. " " .. speak("SupplyPhase", "We're " .. phaseText .. ".", phaseText)
    end
    return detail
end

function TripRadio.ordinaryReport(active, routeNote, context)
    local scout = active.scout
    local work = scout.search or scout.wood
    local scouting = not work and scout.kind == "scout"
    if not work and not scouting then return nil end
    local wood = scout.wood and TripRadio.kinds.wood
    local counts = wood and wood.radio.cargoCounts(active, work) or nil
    local report = { at = context.worldHour() or 0, collected = work and #work.acquisitions or 0,
        requested = work and (work.request.quantity or 256) or 0, phase = scout.phase,
        kind = wood and wood.reportKind or scouting and TripRadio.kinds.scout.reportKind or nil,
        mode = wood and work.request.mode or nil,
        carried = counts and ((counts.carried or 0) + (counts.loaded or 0)), stored = counts and 0 }
    if scouting then return report, TripRadio.kinds.scout.radio.describeScout(scout, report, routeNote, context.speech) end
    if not wood then
        local category = SC.SupplyCategories.byId(work.request.category)
        report.supplyCategory = category and category.added and category.id or nil
    end
    local policy = wood and wood.radio or Kinds.forRequest(work.request).radio
    return report, TripRadio.supplyDetail(policy.supplyTopic and policy or TripRadio.kinds.search.radio,
        report, routeNote, context.speech)
end

TripRadio.supply = TripRadio.policy { supplyTopic = "SupplyProgress",
    supplyFormat = "We've found %d of %d requested supplies." }

local searchRepeat = Plan.repeatPolicy("search", "search", false, Plan.copySearchRepeat(false))
local searchDebrief = Plan.workDebrief("search", false, 16, false)
local searchIntegration = Plan.integrationPolicy { floorCargo = true }
searchIntegration.rotateReceipts = true
local searchReport = { valid = Report.validSearchReport, copy = Report.copyOrdinaryReport }
local ordinaryPlaces = {
    candidate = "placeCandidates", preview = "previewAtPlace",
    select = "UI_SC_Expedition_SelectPlace", title = "UI_SC_Expedition_Destination",
    page = "UI_SC_Expedition_PlacePage", refresh = "UI_SC_Expedition_Refresh",
}
local generalPlanner = { places = ordinaryPlaces }
local generalDelivery = {}

local function task(value, label)
    return { value = value, key = "UI_SC_Expedition_" .. label }
end

local function setting(label, field)
    return { key = "UI_SC_Expedition_" .. label, field = field }
end

local quantitySetting = setting("Quantity", "quantity")

local function plannerStep(name)
    return function(context, ...) return context[name](...) end
end

local Site = {}

local function sitePolicy(options)
    return {
        beforeReturn = options.beforeReturn or false,
        beforeReturnOrder = options.beforeReturnOrder or false,
        settleReturn = options.settleReturn or false,
        settleReturnOrder = options.settleReturnOrder or false,
        cancelPreparation = options.cancelPreparation or false,
        cancelWork = options.cancelWork or false,
        recordEnd = options.recordEnd or false,
        searchHours = options.searchHours or false,
        searchCategory = options.searchCategory or false,
        blockHours = options.blockHours or false,
        discovery = options.discovery == true,
        started = options.started or false,
    }
end

function Site.returnFromFuel(active, itinerary, reason, context, nextStep)
    if not itinerary.fuel then return nextStep(active, itinerary, reason, context) end
    if not SC.ExpeditionFuel.requestReturn(active, reason) then return false, "fuel_generator_cleanup_pending" end
    itinerary.fuel.preparation = nil
    local accepted, issue = SC.ExpeditionCar.requestReturn(active, SC.GameplayUtil.nowMs(), reason)
    if accepted or issue == "expedition_already_returning" then
        itinerary.fuel.cleanupRequested = nil
        itinerary.fuel.stage = "returning"
    end
    return accepted, issue
end

function Site.returnFromForage(active, itinerary, reason, context, nextStep)
    if not itinerary.forage then return nextStep(active, itinerary, reason, context) end
    itinerary.forageReturn = reason
    local stopped, issue = SC.Expedition._stopForageWork(active, "forage_returning")
    if stopped ~= true then return false, issue or "forage_action_settling" end
    local car = itinerary.vehicle
    if car and car.state ~= "abandoned" and car.state ~= "home_wait" and car.leg ~= "home" then
        local accepted, carIssue = SC.ExpeditionCar.requestReturn(active, SC.GameplayUtil.nowMs(), reason)
        if accepted then itinerary.forageReturn = nil end
        return accepted, carIssue
    end
    itinerary.forageReturn = nil
    return nextStep(active, itinerary, reason, context)
end

local function trapSiteHook(name)
    return function(...) return SC.ExpeditionTrapLine[name](...) end
end

function Site.returnFromWood(active, itinerary, reason, context, nextStep)
    local wood = itinerary.wood
    if not wood then return nextStep(active, itinerary, reason, context) end
    local car = itinerary.vehicle
    if car and car.state ~= "abandoned" then
        if car.leg == "home" or car.state == "home_wait" then
            wood.pendingReturnReason = nil
            return true
        end
        -- Car owns direction changes, native driver release, boarding
        -- rollback and the home route.
        wood.pendingCarReturnReason = reason
        local accepted, issue = SC.ExpeditionCar.requestReturn(active, SC.GameplayUtil.nowMs(), reason)
        if accepted then wood.pendingReturnReason = nil end
        return accepted, issue
    end
    wood.complete, wood.doneReason = true, wood.doneReason or reason
    local stopped, issue = SC.ExpeditionWood.stop(wood, reason)
    if stopped ~= true then
        wood.pendingReturnReason = reason
        wood.blocker = issue or "wood_work_settling"
        return false
    end
    wood.pendingReturnReason, wood.preparation, wood.preparationReason = nil, nil, nil
    wood.endReason = reason
    return nextStep(active, itinerary, reason, context)
end

function Site.cancelFishingPreparation(itinerary, context)
    if itinerary.fishingPreparation then
        context.cancelFishingPreparation()
        itinerary.fishingPreparation = nil
    end
end

function Site.cancelFishingWork(active, itinerary)
    local search = itinerary.search
    if not search or search.request.category ~= "fish" or not SC.Fishing then return end
    for _, member in ipairs(active.roster) do
        if member.actor then SC.Fishing.cancel(member.actor, "expedition_fishing_finished") end
    end
end

function Site.recordSearchEnd(active, itinerary, reason)
    local work = itinerary.search
    if work == nil then return false end
    if SC.GameplayUtil and type(SC.GameplayUtil.diagnostic) == "function" then
        SC.GameplayUtil.diagnostic("expedition-site-search", active.leader.actor,
            "action=finished reason=" .. tostring(reason)
                .. " category=" .. tostring(work.request.category)
                .. " collected=" .. tostring(#work.acquisitions)
                .. " requested=" .. tostring(work.request.quantity))
    end
    work.endReason = reason
    if SC.Encounter and type(SC.Encounter.cancelScavenge) == "function" then
        for _, member in ipairs(active.roster) do
            if member.actor ~= nil then
                SC.Encounter.cancelScavenge(member.actor, "expedition_search_finished")
            end
        end
    end
    return true
end

local searchSitePolicy = sitePolicy {
    recordEnd = Site.recordSearchEnd, searchHours = 0.75, discovery = true,
}

function Kinds.visibleMemberIds(members)
    local ids = {}
    for _, member in ipairs(members) do
        if member.visible then ids[member.id] = true end
    end
    return ids
end

local function woodViewProgress(active, resource, progress, delivery, members, leaderVisible)
    local carried, stored
    if progress.source == "visible" then
        if delivery and delivery.carried ~= nil then
            carried = delivery.carried
        else
            carried = SC.ExpeditionWood.cargoCounts(resource, active.roster,
                Kinds.visibleMemberIds(members)).carried
        end
        stored = delivery and delivery.stored or 0
    else
        carried, stored = active.lastProgressReport.carried, active.lastProgressReport.stored
    end
    local itinerary = active.scout
    return {
        collected = progress.collected, carried = carried, stored = stored,
        requested = progress.requested, mode = resource.request.mode,
        phase = leaderVisible and itinerary.phase or progress.phase,
        reason = leaderVisible and resource.endReason or nil,
        partial = progress.partial or itinerary.vehicle ~= nil and active.integration == nil,
        source = progress.source, at = progress.at,
    }
end

local Route = {}

function Route.arriveFuel(active, scout, work, context)
    work.startedHour = work.startedHour or context.worldHour()
    Phases.set(scout, "fuel_working")
    if active.routeWaypoint then SC.Expedition.clearRouteWaypoint(active.leader.actor) end
end

function Route.arriveWood(active, scout, work, context)
    local ready, reason = SC.ExpeditionForests.verify(
        work.sites[work.siteIndex], active.leader.actor)
    if ready == nil then return end
    if SC.ExpeditionNotes and (ready == true or reason == "forest_no_mature_trees") then
        local x, y, z = SC.GameplayUtil.position(SC.GameplayUtil.squareOf(active.leader.actor))
        SC.Expedition.noteMapWood(scout, { x = x, y = y, z = z },
            ready and "observed" or "blocked", not ready and reason or nil,
            { treesFelled = 0, logsCut = 0, logsTaken = 0 })
    end
    if ready ~= true then
        if work.version == 2 then
            work.cellResults = work.cellResults or {}
            work.cellResults[work.sites[work.siteIndex].id] = reason
        end
        if not context.nextWoodSite(scout) then context.startReturn(scout, reason) end
        return
    end
    work.startedHour = work.startedHour or context.worldHour()
    Phases.set(scout, "wood_working")
    if active.routeWaypoint then SC.Expedition.clearRouteWaypoint(active.leader.actor) end
end

function Route.retryWoodSite(scout, work, context)
    if work.version ~= 2 then return end
    work.doneReason = "inaccessible"
    return context.nextWoodSite(scout)
end

function Route.arriveSearch(active, scout, _, context, now)
    if scout.site ~= nil then
        Phases.set(scout, "entering_site")
        scout.siteEntryStartedAt = now
        scout.siteEntryCandidates = nil
        scout.siteEntryTarget = nil
        if active.routeWaypoint ~= nil then
            SC.Expedition.clearRouteWaypoint(active.leader.actor)
        end
        if type(SC.GameplayUtil.diagnostic) == "function" then
            SC.GameplayUtil.diagnostic("expedition-site-arrival", active.leader.actor,
                "action=arrived_exterior site=" .. tostring(scout.site.id))
        end
        return
    end
    if not context.beginSearch(scout, now) then return end
    if SC.Dialogue and type(SC.Dialogue.say) == "function"
        and type(ZombRand) == "function" and ZombRand(100) < 65 then
        local speaker = context.speaker(active, scout.destination, now)
        if speaker then SC.Dialogue.say(speaker, "expedition.search_arrival") end
    end
end

function Route.arriveScout(scout, now)
    Phases.set(scout, "observing")
    scout.observingSince = now
end

local templates = {
    ordinary = {
        block = false, category = false,
        site = false, departure = false, save = false,
        view = false, workSafety = false, plannerUI = false, deliveryUI = false,
        pulse = Kinds.sharedPulse, repeatPlan = false, deliveryKind = false,
        route = false, validatePlan = false,
        plannerKinds = false, mapTarget = false, mapArea = false, mapKnownOnly = false, mapBoundsMargin = 0,
        reportKind = false, report = false,
        deliversToCamp = true, legacyDelivery = true, requireFreeDelivery = false,
        prevalidateDelivery = false, deliveryQueueReason = "return_delivery_queue_full",
        module = false, nearbyCancelable = true, cancelPending = false, earlyReturnReasons = false,
        resourceBlock = false, plannedSite = false, preferSiteLabel = false,
        radioService = "expedition", radioStatus = false,
    },
    search = {
        missionKind = "search",
        block = "search",
        site = searchSitePolicy,
        departure = ordinaryDeparture,
        workSafety = {
            phase = "searching", allowUnreachable = true,
            requestCategory = function(scout) return scout.search.request.category end,
        },
        repeatPlan = searchRepeat,
        integration = searchIntegration,
        debrief = searchDebrief,
        route = { arrive = Route.arriveSearch, order = 30, inboundStairs = true },
        launch = Launch.launchPolicy { minimumDistance = 8 },
        mapTarget = "search",
        mapKnownOnly = true,
        report = searchReport,
        viewKind = "search",
        resourceBlock = "search",
        radio = TripRadio.supply,
        radioStatus = "search",
    },
}

-- Keep each row distinct while retaining the stock shared policy tables.
function Kinds.template(name, overrides)
    local template = assert(templates[name], "Unknown expedition template " .. tostring(name))
    local ordinary = templates.ordinary
    local row = {}
    for field, value in pairs(ordinary) do row[field] = value end
    if template ~= ordinary then
        for field, value in pairs(template) do row[field] = value end
    end
    for field, value in pairs(overrides) do row[field] = value end
    for field in pairs(Kinds.contract) do
        assert(row[field] ~= nil, tostring(row.id) .. " is missing expedition field " .. field)
    end
    for field in pairs(row) do
        assert(Kinds.contract[field] ~= nil, tostring(row.id) .. " has unknown expedition field " .. field)
    end
    return row
end

Kinds.rows = {
    Kinds.template("ordinary", { id = "scout", missionKind = "scout",
        departure = Departure.departurePolicy { cargoWeight = function() return 0 end, emptyCargo = true },
        plannerUI = { option = task("scout", "Scout"), places = ordinaryPlaces, sharedMapChoice = true },
        deliveryUI = { header = "scout", restockOnly = true },
        repeatPlan = Plan.repeatPolicy("scout", false, false, function(value) return value.request == nil end),
        deliveryKind = "scout", integration = Plan.integrationPolicy {
            cargo = Plan.integrationMethod("_scoutCargo"), validate = Plan.integrationMethod("_validScoutDelivery"),
        },
        debrief = { workBlock = false,
            valid = function(_, value, context) return context.validScout(value) end,
            copy = function(_, value, context) return context.copyScout(value) end,
            finish = function(kind, active, context) return context.finishScout(active, kind.missionKind) end,
        },
        launch = Launch.launchPolicy { minimumDistance = 20 },
        plannerKinds = { "scout" }, mapTarget = "scout", mapKnownOnly = true,
        reportKind = "scout",
        report = { valid = Report.validScoutReport, copy = Report.copyOrdinaryReport },
        legacyDelivery = false,
        viewKind = "scout",
        radio = TripRadio.policy { describeScout = TripRadio.describeScout },
        radioStatus = true }),
    Kinds.template("search", { id = "search",
        plannerUI = { option = task("search", "Search"), places = ordinaryPlaces, sharedMapChoice = true, fillPacks = true,
            categoryField = "category", requestCategoryField = "category", quantityField = "quantity",
            settings = { setting("Supplies", "category"), quantitySetting }, review = plannerStep("searchReview") },
        plannerKinds = { "search" } }),
    Kinds.template("search", { id = "fishing", category = "fish",
        site = sitePolicy {
            searchCategory = "fish", searchHours = 2,
            cancelPreparation = Site.cancelFishingPreparation, cancelWork = Site.cancelFishingWork,
        },
        departure = Departure.departurePolicy { pending = Departure.fishingPreparing, pendingOrder = 1, update = Departure.prepareFishingGear },
        view = {
            legacyPreparation = function(itinerary, leader)
                local preparation = itinerary.fishingPreparation
                if preparation then return preparation.reason, leader.id end
            end,
        },
        workSafety = { searchCrew = function(record, active) return record == active.leader end },
        plannerUI = { option = task("fish", "Fish"),
            places = { candidate = "fishingBankCandidates", preview = "previewAtFishingBank", water = true,
                select = "UI_SC_Expedition_SelectBank", title = "UI_SC_Expedition_FishingDestination",
                page = "UI_SC_Expedition_BankPage", refresh = "UI_SC_Expedition_RefreshBanks",
                empty = "UI_SC_Expedition_NoFishingBanks", missing = "UI_SC_Expedition_SelectBankFirst",
                start = "startAtFishingBank" },
            quantityField = "quantity", settings = { quantitySetting }, review = plannerStep("fishReview"),
            bycatch = true },
        repeatPlan = Plan.repeatPolicy("fish", "search", false, Plan.copySearchRepeat("fish")),
        debrief = Plan.workDebrief("search", false, 16, true),
        route = false,
        launch = Launch.launchPolicy { minimumDistance = 8, radiusOption = "expeditionFishingRadius",
            mapKind = "fish", validateMap = Launch.validateFishingMap, installWork = Launch.installFishingWork,
            afterScout = Launch.finishFishingLaunch },
        plannerKinds = { "fish" }, mapTarget = "fish", mapKnownOnly = false,
        module = "Fishing",
        plannedSite = Work.fishingSite,
        radio = TripRadio.policy { supplyTopic = "FishProgress", supplyFormat = "We've caught %d of %d fish." } }),
    Kinds.template("search", { id = "forage", block = "forage", category = "forage",
        site = sitePolicy {
            beforeReturn = Site.returnFromForage, beforeReturnOrder = 20, blockHours = 2,
            started = function(scout)
                if scout.forage then SC.Expedition._noteForage(scout, "observed") end
            end,
        },
        view = {
            statusField = "forageStatus", kindWithWork = true,
            status = function(_, work)
                return { focus = work.focus, discarded = work.discarded, site = work.site.label }
            end,
        },
        workSafety = { strictSearchBlock = true },
        plannerUI = { option = task("forage", "Forage"),
            site = "forageSite", previewMethod = "previewForage", refreshMethod = "refreshForagePreview",
            options = "forage", start = "startForage", expectedSite = true,
            previewFlag = "foragePreviewComplete", refreshKey = "UI_SC_Expedition_WoodRefreshForest",
            scanningKey = "UI_SC_Expedition_ForageScanning", refreshStyle = "forage",
            categoryField = "forageFocus", requestCategoryField = "focus", categoryDefault = "anything",
            entryTab = "expeditions", settings = { setting("ForageFocus", "forageFocus") },
            review = plannerStep("forageReview"), ownSupplyProgress = true },
        deliveryUI = { header = "forage", compact = "forage", more = "UI_SC_Expedition_ForageMoreFinds" },
        pulse = Pulse.pulsePolicy {
            forageReturn = Pulse.pulseStep("forageReturn"),
            outer = { leaderLoss = Pulse.stopForageOnLeaderLoss, leaderLossOrder = 1 },
        },
        repeatPlan = Plan.repeatPolicy("forage", "search", true, Plan.copySearchRepeat("forage")),
        deliveryKind = "forage", integration = Plan.integrationPolicy {
            floorCargo = true,
            validate = Plan.integrationMethod("_validForageDelivery"),
        },
        debrief = Plan.workDebrief("search", false, false, false),
        route = false,
        launch = Launch.launchPolicy { minimumDistance = 8, radius = 1000, prepare = Launch.prepareForage,
            approveCar = Launch.approveForageCar, approveBeforeTrap = true,
            installWork = function(scout, plan) scout.forage = plan.forage return true end },
        plannerKinds = { "forage" }, mapTarget = false, mapKnownOnly = false,
        reportKind = "forage",
        report = { valid = Report.validForageReport, copy = Report.copyForageReport },
        requireFreeDelivery = true,
        prevalidateDelivery = true,
        module = "ForageExpedition", viewKind = "forage",
        earlyReturnReasons = { "forage_dark", "forage_heavy_rain" },
        plannedSite = Work.forageSite, preferSiteLabel = true, radio = TripRadio.policy { report = TripRadio.reportForage, reportRank = 3 } }),
    Kinds.template("search", { id = "trap_line", block = "trapLine", category = "trap_line",
        site = sitePolicy {
            beforeReturn = trapSiteHook("siteTravelReturn"), beforeReturnOrder = 30,
            settleReturn = trapSiteHook("siteWorkReturn"), settleReturnOrder = 10,
            blockHours = 2, started = trapSiteHook("siteStarted"),
        },
        departure = Departure.departurePolicy {
            pending = function(scout) return scout.trapLine and scout.trapLine.phase == "preparing" end,
            pendingOrder = 4, cargoOverride = Departure.checkTrapCargo, cargoOrder = 2,
        },
        view = {
            statusField = "trapLineStatus", allowViewport = true, radioNeedsWork = true,
            status = function(active, work)
                return { mode = work.mode, phase = work.phase, sites = #work.sites, reason = active.trapLineStatus }
            end,
        },
        workSafety = { strictSearchBlock = true },
        plannerUI = { alternatives = {
                set = task("trap_set", "SetTrapLine"), check = task("trap_check", "CheckTrapLine") },
            review = plannerStep("trapReview") },
        deliveryUI = { header = "trap", compact = "complete", trapSignature = true },
        pulse = Pulse.pulsePolicy {
            trapReturn = Pulse.pulseStep("trapReturn"),
            outer = { leaderLoss = Pulse.stopTrapLineOnLeaderLoss, leaderLossOrder = 2 },
        },
        deliveryKind = "trap_line", integration = Plan.integrationPolicy {
            validate = Plan.integrationMethod("_validTrapLineDelivery"),
            updateReady = Plan.integrationMethod("_updateTrapLineDelivery"),
        },
        route = false,
        launch = Launch.launchPolicy { minimumDistance = 8, radius = 1000,
            installWork = function(scout, plan) scout.trapLine = SC.Expedition._copyTrapLine(plan.trapLine) return true end },
        validatePlan = function(plan, context) return SC.ExpeditionTrapLine.validatePlan(plan, context) end,
        plannerKinds = { "trap_set", "trap_check" }, mapTarget = false, mapKnownOnly = false,
        reportKind = "trap_line",
        report = { valid = Report.validTrapReport, copy = Report.copyTrapReport },
        requireFreeDelivery = true,
        prevalidateDelivery = true,
        module = "ExpeditionTrapLine", cancelPending = Work.trapCancelPending,
        earlyReturnReasons = { "trap_line_preparation_failed", "trap_line_camp_changed" }, resourceBlock = false,
        plannedSite = Work.trapSite, preferSiteLabel = true, radio = TripRadio.policy { report = TripRadio.reportTrapLine, reportRank = 1,
            recallAtArrival = function(scout) return scout.trapLine end,
            pendingReturn = function(scout) return scout.trapLine and scout.trapLine.pendingReturn end },
        radioStatus = "trapLine" }),
    Kinds.template("ordinary", { id = "wood", missionKind = "wood", block = "wood",
        site = sitePolicy { settleReturn = Site.returnFromWood, settleReturnOrder = 20 },
        departure = Departure.departurePolicy {
            pending = function(scout, stage) return Departure.workPreparing(scout.wood, stage) end,
            pendingOrder = 2, finish = Departure.finishWoodDeparture, finishOrder = 2,
            keepItems = Departure.keepWoodGear, reopen = Departure.reopenWoodDeparture,
            cargoWeight = function() return 9 end, cargoItem = "Base.Log",
        },
        save = Pulse.savePolicy(7, "ExpeditionWood", "wood_working", "saved wood itinerary is invalid", false),
        view = {
            progressField = "woodProgress", formatProgress = woodViewProgress,
            preparation = function(work) return work and work.preparation and work.preparationReason end,
        },
        workSafety = { phase = "wood_working" },
        plannerUI = { option = task("wood", "Wood"), site = "forestSite", area = true,
            noForestKey = "UI_SC_Expedition_WoodNoForest",
            previewMethod = "previewWoodCollection", refreshMethod = "refreshForestPreview",
            options = "wood", start = "startWoodCollection", startUnavailable = "wood_expedition_unavailable",
            previewFlag = "woodPreviewComplete", refreshKey = "UI_SC_Expedition_WoodRefreshForest",
            mapChoose = "UI_SC_Map_WoodChoose", automaticKey = "UI_SC_Map_AutomaticWood",
            automaticAction = "automatic_wood", quantityField = "woodQuantity", quantityDefault = 12,
            review = plannerStep("woodReview"), resourcePreparation = true,
            settings = { setting("WoodQuantity", "woodQuantity") } },
        deliveryUI = { header = "wood", compact = "wood", limit = 8,
            item = "wood", resourceReasons = true },
        pulse = Pulse.pulsePolicy {
            woodCarReturn = Pulse.pulseStep("woodCarReturn"), woodReturn = Pulse.pulseStep("woodReturn"),
            woodSafety = Pulse.pulseStep("woodSafety"),
            outer = { leaderLoss = Pulse.stopWoodOnLeaderLoss, leaderLossOrder = 3,
                recover = Pulse.recoverDeadWood, recoverOrder = 1 },
        },
        repeatPlan = Plan.repeatPolicy("wood", "wood", true, Plan.copyWoodRepeat),
        deliveryKind = "wood", integration = Plan.integrationPolicy {
            validate = Plan.integrationMethod("_validWoodDelivery"),
            updateNoItem = Plan.integrationMethod("_updateWoodTools"),
            updateItem = Plan.integrationMethod("_updateWoodItem"),
        },
        debrief = Plan.workDebrief("wood", true, 256, false),
        route = { arrive = Route.arriveWood, order = 20, inboundStairs = true,
            skipCampCheck = true, retrySite = Route.retryWoodSite },
        launch = Launch.launchPolicy { minimumDistance = 8, radius = 1000,
            roadGoal = function(plan) return plan.wood and plan.wood.roadGoal end,
            approveCar = Launch.approveWoodCar, validateMap = Launch.validateWoodMap,
            installWork = function(scout, plan, context) scout.wood = context.copyWood(plan.wood) return true end },
        validatePlan = function(plan, context) return context.validWood(plan.wood) end,
        plannerKinds = { "wood" }, mapTarget = "wood", mapArea = true,
        reportKind = "wood",
        report = { valid = Report.validWoodReport, copy = Report.copyOrdinaryReport },
        deliveryQueueReason = "wood_delivery_queue_full",
        module = "ExpeditionWood", viewKind = "wood", cancelPending = Work.woodCancelPending,
        resourceBlock = "wood", plannedSite = Work.woodSite,
        radio = TripRadio.policy { cargoCounts = TripRadio.woodCargo, supplyTopic = "WoodProgress",
            supplyFormat = "We've cut %d of %d logs." },
        radioStatus = "wood" }),
    Kinds.template("ordinary", { id = "fuel", missionKind = "fuel", block = "fuel",
        site = sitePolicy { beforeReturn = Site.returnFromFuel, beforeReturnOrder = 10 },
        departure = Departure.departurePolicy {
            pending = function(scout, stage) return stage ~= "pulse" and Departure.workPreparing(scout.fuel, stage) end,
            pendingOrder = 3, finish = Departure.finishFuelDeparture, finishOrder = 1,
            prepareCargo = Departure.prepareFuelCargo, cargoOverride = Departure.fuelDepartureWeight, cargoOrder = 1,
            retry = function(active)
                local fuel = active.scout.fuel
                if fuel and fuel.preparation then SC.ExpeditionFuel.retryPreparation(active) end
            end,
        },
        save = Pulse.savePolicy(10, "ExpeditionFuel", "fuel_working", false, function(saved, scout)
            saved.schema, saved.baseSchema = 10, nil
            saved.scout.fuel = SC.ExpeditionFuel.copy(scout.fuel)
        end),
        view = {
            statusField = "fuelProgress",
            status = function(active) return SC.ExpeditionFuel.progress(active) end,
        },
        workSafety = {
            phase = "fuel_working",
            crew = function(record, _, scout) return record.id == scout.fuel.workerId end,
            suspended = function(scout) return scout.fuel and scout.fuel.cleanupRequested end,
        },
        plannerUI = { option = task("fuel", "Fuel"), site = "fuelSite",
            previewMethod = "previewFuelCollection", refreshMethod = "refreshFuelPreview",
            options = "fuel", start = "startFuelCollection",
            previewFlag = "fuelPreviewComplete", refreshKey = "UI_SC_Expedition_FuelRefresh",
            automaticKey = "UI_SC_Expedition_FuelAutomatic", automaticAction = "automatic_fuel",
            travel = "drive", quantityField = "fuelQuantity", quantityDefault = "full", resetReviewScan = true,
            settings = { setting("FuelQuantity", "fuelQuantity") }, review = plannerStep("fuelReview") },
        deliveryUI = { header = "fuel", item = "fuel", resourceReasons = true },
        pulse = Pulse.pulsePolicy {
            fuelCleanup = Pulse.pulseStep("fuelCleanup"), fuelParked = Pulse.pulseStep("fuelParked"),
            outer = { recover = Pulse.recoverDeadFuel, recoverOrder = 2, debrief = Pulse.deadFuelDebrief },
        },
        repeatPlan = Plan.repeatPolicy("fuel", "fuel", true, Plan.copyFuelRepeat),
        deliveryKind = "fuel", integration = Plan.integrationPolicy {
            create = function(mission) return SC.ExpeditionFuel.delivery(mission) end,
            validate = function(value) return SC.ExpeditionFuel and SC.ExpeditionFuel.validDelivery(value) or false end,
            updateBeforeReady = Plan.integrationMethod("_updateFuelDelivery"),
        },
        debrief = { workBlock = "fuel",
            valid = function(_, value) return SC.ExpeditionFuel and SC.ExpeditionFuel.copyDebrief(value) ~= nil end,
            copy = function(_, value) return SC.ExpeditionFuel and SC.ExpeditionFuel.copyDebrief(value) end,
            finish = function(_, active) return SC.ExpeditionFuel.debrief(active) end,
        },
        route = { arrive = Route.arriveFuel, order = 10 },
        launch = Launch.launchPolicy { minimumDistance = 20, radius = 5000,
            validateMap = Launch.validateFuelMap,
            installWork = function(scout, plan) scout.fuel = SC.ExpeditionFuel.copy(plan.fuel) return true end },
        validatePlan = function(plan, context)
            return context.travelMode == "drive" and SC.ExpeditionFuel.valid(plan.fuel)
        end,
        plannerKinds = { "fuel" }, mapTarget = "fuel", mapKnownOnly = true,
        mapBoundsMargin = 64, reportKind = "fuel",
        report = { valid = Report.validFuelReport, copy = Report.copyFuelReport },
        requireFreeDelivery = true,
        deliveryQueueReason = "fuel_delivery_queue_full",
        module = "ExpeditionFuel", viewKind = "fuel", cancelPending = Work.fuelCancelPending,
        plannedSite = Work.fuelSite,
        radio = TripRadio.policy { report = TripRadio.reportFuel, reportRank = 2 },
        radioStatus = "fuel" }),
    Kinds.template("ordinary", { id = "home", missionKind = "home", block = "home",
        save = Pulse.savePolicy(9, "HomeTrip", false, "saved home itinerary is invalid", function(saved, scout)
            saved.schema = 9
            saved.scout.home = SC.HomeTrip.copyState(scout.home)
        end),
        pulse = Pulse.pulsePolicy {
            beforeClock = function(active) return SC.HomeTrip.pulse(active) end,
            outer = { release = function(active) SC.HomeTrip.releaseCarSave(active) end },
        },
        deliveryKind = "home", integration = Plan.integrationPolicy {
            floorCargo = true,
            cargo = Plan.integrationMethod("_homeCargo"), validate = Plan.integrationMethod("_validHomeDelivery"),
            updateReady = Plan.integrationMethod("_updateHomeDelivery"),
        },
        debrief = { workBlock = false,
            valid = function(_, value) return SC.HomeTrip and SC.HomeTrip.validDebrief(value) or false end,
            copy = function(_, value) return SC.HomeTrip and SC.HomeTrip.copyDebrief(value) end,
            finish = function(_, active, _, reason) return SC.HomeTrip.debrief(active, reason) end,
        },
        route = { directReturn = true },
        launch = Launch.launchPolicy { minimumDistance = 0, radius = 1000, driveRadius = 5000, fieldTrip = true,
            admit = Launch.admitHome, planCar = Launch.planHomeCar, validateRoute = Launch.validateHomeRoute,
            installWork = Launch.installHomeWork },
        deliversToCamp = false, legacyDelivery = false,
        deliveryQueueReason = "home_delivery_queue_full",
        module = "HomeTrip", viewKind = "home", nearbyCancelable = false,
        radio = TripRadio.policy { send = TripRadio.sendHome },
        radioService = "home" }),
}

local byId, byMission, byCategory, byPlanner, byMap, byReport, byDelivery = {}, {}, {}, {}, {}, {}, {}
local earlyReturnBlocks, prevalidationBlocks, cancelRows = {}, {}, {}
local earlySiteHooks, fallbackSiteHooks, pulseOwners = {}, {}, {}
local leaderLossHooks, deadRecoveryHooks, deadDebriefHooks = {}, {}, {}
local plannerOptions, trapOptions, trapModes, automaticActions = {}, {}, {}, {}
local departureHooks = { pending = {}, update = {}, finish = {}, cargoOverride = {},
    keepItems = {}, prepareCargo = {}, reopen = {}, retry = {} }
local departureOrderFields = { pending = "pendingOrder", finish = "finishOrder", cargoOverride = "cargoOrder" }
for _, kind in ipairs(Kinds.rows) do
    byId[kind.id] = kind
    if kind.radio.report then TripRadio.reports[kind.radio.reportRank] = kind end
    if kind.radio.recallAtArrival or kind.radio.pendingReturn then TripRadio.recalls[#TripRadio.recalls + 1] = kind.radio end
    local departure = kind.departure
    if departure then
        for name, hooks in pairs(departureHooks) do
            local hook = departure[name]
            if hook then
                local rank = departureOrderFields[name]
                hooks[rank and departure[rank] or #hooks + 1] = hook
            end
        end
    end
    if kind.id == kind.missionKind then byMission[kind.missionKind] = kind end
    if kind.category then byCategory[kind.category] = kind end
    if kind.mapTarget then byMap[kind.mapTarget] = kind end
    if kind.reportKind then byReport[kind.reportKind] = kind end
    for name, hook in pairs(kind.pulse) do
        if hook and name ~= "beforeClock" and name ~= "outer" then
            pulseOwners[name] = kind
        end
    end
    local outer = kind.pulse.outer
    if outer then
        if outer.leaderLoss then leaderLossHooks[outer.leaderLossOrder] = outer.leaderLoss end
        if outer.recover then deadRecoveryHooks[outer.recoverOrder] = outer.recover end
        if outer.debrief then deadDebriefHooks[#deadDebriefHooks + 1] = outer.debrief end
    end
    if kind.deliveryKind then byDelivery[kind.deliveryKind] = kind end
    for _, key in ipairs(kind.plannerKinds or {}) do byPlanner[key] = kind end
    local planner = kind.plannerUI
    if planner and planner.option then plannerOptions[#plannerOptions + 1] = planner.option end
    if planner and planner.automaticAction then automaticActions[planner.automaticAction] = planner end
    if planner and planner.alternatives then
        for mode, option in pairs(planner.alternatives) do
            trapOptions[option.value] = option
            trapModes[option.value] = mode
        end
    end
    for _, reason in ipairs(kind.earlyReturnReasons or {}) do earlyReturnBlocks[reason] = kind.block end
    if kind.prevalidateDelivery then prevalidationBlocks[#prevalidationBlocks + 1] = kind.block end
    if kind.cancelPending then cancelRows[#cancelRows + 1] = kind end
    if kind.plannedSite then
        local hooks = kind.preferSiteLabel and earlySiteHooks or fallbackSiteHooks
        hooks[#hooks + 1] = kind.plannedSite
    end
end

local legacyViewPreparation
local safetyPhases, safetySearchCrew, strictSearchBlocks, safetySuspends = {}, {}, {}, {}
for _, kind in ipairs(Kinds.rows) do
    if kind.view and kind.view.legacyPreparation then
        legacyViewPreparation = kind.view.legacyPreparation
    end
    local safety = kind.workSafety
    if safety then
        if safety.phase then safetyPhases[safety.phase] = safety end
        if safety.searchCrew then safetySearchCrew[kind.category] = safety.searchCrew end
        if safety.strictSearchBlock then strictSearchBlocks[#strictSearchBlocks + 1] = kind.block end
        if safety.suspended then safetySuspends[#safetySuspends + 1] = safety.suspended end
    end
end

-- Arrival uses the first work block in its historical order. Stairs and final
-- approach independently inspect the blocks because older itineraries can mix them.
local routeArrivals, routeRetries, inboundStairBlocks, campCheckSkipBlocks = {}, {}, {}, {}
for _, kind in ipairs(Kinds.rows) do
    local route = kind.route
    if route then
        if route.arrive then routeArrivals[#routeArrivals + 1] = kind end
        if route.retrySite then routeRetries[#routeRetries + 1] = kind end
        if route.inboundStairs then inboundStairBlocks[#inboundStairBlocks + 1] = kind.block end
        if route.skipCampCheck then campCheckSkipBlocks[#campCheckSkipBlocks + 1] = kind.block end
    end
end
table.sort(routeArrivals, function(a, b) return a.route.order < b.route.order end)
table.sort(routeRetries, function(a, b) return a.route.order < b.route.order end)

function Kinds.arriveOnRoute(active, scout, context, now)
    for _, kind in ipairs(routeArrivals) do
        local work = scout[kind.block]
        if work then
            kind.route.arrive(active, scout, work, context, now)
            return
        end
    end
    Route.arriveScout(scout, now)
end

function Kinds.takesInboundStairs(scout)
    for _, block in ipairs(inboundStairBlocks) do
        if scout[block] ~= nil then return true end
    end
    return false
end

function Kinds.skipsFinalCampCheck(scout)
    for _, block in ipairs(campCheckSkipBlocks) do
        if scout[block] then return true end
    end
    return false
end

function Kinds.retryRouteSite(scout, context)
    for _, kind in ipairs(routeRetries) do
        local work = scout[kind.block]
        if work then return kind.route.retrySite(scout, work, context) end
    end
end

function Kinds.allowsWalkingRoute(scout)
    local kind = byMission[scout.kind]
    return not (kind and kind.route and kind.route.directReturn)
end

-- Build the site stages once. Mixed legacy itineraries retain their original
-- precedence and may continue to a second owner without packing return values.
local function siteReturnStage(field, complete)
    local policies = {}
    for _, kind in ipairs(Kinds.rows) do
        if kind.site and kind.site[field] then policies[#policies + 1] = kind.site end
    end
    local order = field .. "Order"
    table.sort(policies, function(a, b) return a[order] < b[order] end)
    local nextStep = function(active, itinerary, reason, context)
        return context[complete](active, itinerary, reason)
    end
    for index = #policies, 1, -1 do
        local hook, following = policies[index][field], nextStep
        nextStep = function(active, itinerary, reason, context)
            return hook(active, itinerary, reason, context, following)
        end
    end
    return nextStep
end

Kinds.beforeSiteReturn = siteReturnStage("beforeReturn", "afterTravel")
Kinds.settleSiteReturn = siteReturnStage("settleReturn", "afterWork")

local function siteHooks(field)
    local hooks = {}
    for _, kind in ipairs(Kinds.rows) do
        if kind.site and kind.site[field] then hooks[#hooks + 1] = kind.site[field] end
    end
    return hooks
end

local function runSiteHooks(field)
    local hooks = siteHooks(field)
    return function(...)
        for _, hook in ipairs(hooks) do hook(...) end
    end
end

Kinds.cancelSitePreparation = runSiteHooks("cancelPreparation")
Kinds.cancelSiteWork = runSiteHooks("cancelWork")
Kinds.siteWorkStarted = runSiteHooks("started")

local siteEndRecorders = siteHooks("recordEnd")
function Kinds.recordSiteEnd(active, itinerary, reason)
    for _, record in ipairs(siteEndRecorders) do
        if record(active, itinerary, reason) then return end
    end
    itinerary.endReason = reason
end

local siteSearchCategories, siteSearchBlocks = {}, {}
for _, kind in ipairs(Kinds.rows) do
    local site = kind.site
    if site and site.searchCategory then siteSearchCategories[site.searchCategory] = site end
    if site and site.blockHours then
        siteSearchBlocks[#siteSearchBlocks + 1] = { block = kind.block, hours = site.blockHours }
    end
end

function Kinds.beginSiteWindow(active, scout, work, worldHour)
    work.startedHour = worldHour
    local carriersNeeded = math.min(#active.roster, work.request.quantity)
    local window = siteSearchCategories[work.request.category] or searchSitePolicy
    local hours = window.searchHours
    for _, override in ipairs(siteSearchBlocks) do
        if scout[override.block] then hours = override.hours end
    end
    work.deadlineHour = worldHour + hours + 0.25 * math.max(0, carriersNeeded - 1)
    return work, window.discovery
end

TripRadio.kinds = byId

function Kinds.tripRadioSender(scout)
    local kind = scout and byMission[scout.kind]
    return kind and kind.radio.send or false
end

function Kinds.radioRecallAtArrival(scout)
    for _, radio in ipairs(TripRadio.recalls) do
        if radio.recallAtArrival and radio.recallAtArrival(scout) then return true end
    end
    return false
end

function Kinds.radioReturnPending(scout)
    for _, radio in ipairs(TripRadio.recalls) do
        if radio.pendingReturn and radio.pendingReturn(scout) then return true end
    end
    return false
end

function Kinds.radioProgress(active, routeNote, context)
    for _, kind in ipairs(TripRadio.reports) do
        local report, detail = kind.radio.report(active, routeNote, context, kind)
        if report then return report, detail end
    end
    return TripRadio.ordinaryReport(active, routeNote, context)
end

function Kinds.byId(id) return byId[id] end
function Kinds.byPlanner(key) return byPlanner[key] end
function Kinds.plannerOptions() return plannerOptions, trapOptions end
function Kinds.plannerPolicy(key)
    local kind = byPlanner[key]
    return kind and kind.plannerUI or generalPlanner
end
function Kinds.plannerTrapMode(key) return trapModes[key] end
function Kinds.plannerAutomaticAction(action) return automaticActions[action] end
function Kinds.plannerTrapTask(line)
    local choices = byId.trap_line.plannerUI.alternatives
    if line and #line.sites > 0 then return choices.check.value end
    return choices.set.value
end
function Kinds.deliveryPresentation(kind)
    return byDelivery[kind] and byDelivery[kind].deliveryUI or generalDelivery
end
function Kinds.byMap(key) return byMap[key] end
function Kinds.byDelivery(key) return byDelivery[key] end
function Kinds.supportsNamedSupplyDelivery(kind) return kind.integration == searchIntegration end
function Kinds.byReport(key)
    if key == nil then return byId.search end
    return byReport[key]
end

function Kinds.forRequest(request)
    return type(request) == "table" and byCategory[request.category] or byId.search
end

function Kinds.fillsPacks(kind)
    return type(kind) == "table" and type(kind.plannerUI) == "table" and kind.plannerUI.fillPacks == true
end

function Kinds.canFillPacks(request)
    return Kinds.fillsPacks(Kinds.forRequest(request)) and SC.SupplyCategories.added[request.category] == nil
end

function Kinds.plannerAllowsPackFill(key)
    return Kinds.fillsPacks(byPlanner[key])
end

local function classify(kind, request)
    local definition = byMission[kind]
    if definition == byId.search then return Kinds.forRequest(request) end
    return definition
end

function Kinds.fromPlan(plan)
    if type(plan) ~= "table" then return nil end
    return classify(plan.kind, plan.request)
end

function Kinds.of(value, legacyKind)
    if type(value) ~= "table" then return nil end
    local kind = value.kind
    if kind == nil then kind = legacyKind end
    local request = value.request
    if type(value.search) == "table" then request = value.search.request end
    return classify(kind, request)
end

function Kinds.forActive(scout)
    if scout then return scout.tripType or Kinds.of(scout) end
end

function Kinds.searchingWork(itinerary)
    if itinerary and itinerary.phase == "searching" then return itinerary.search end
end

function Kinds.workOf(itinerary, id)
    return itinerary[byId[id].block]
end

function Kinds.searchWork(itinerary)
    return itinerary[templates.search.block]
end

function Kinds.eventIdentity(definition, itinerary, orphan)
    local search = byMission.search
    -- Missing add-on work uses the Scout return controller. Keep the same
    -- public Search identity that listeners saw at departure.
    if orphan then return search.id, orphan.id end
    local work = definition == search and itinerary and Kinds.searchWork(itinerary)
    local request = work and work.request
    local category = request and SC.SupplyCategories.byId(request.category)
    return (definition or byMission.scout).id, category and category.added and category.id or nil
end

function Kinds.hasSpecializedWork(itinerary)
    local searchBlock = templates.search.block
    for _, row in ipairs(Kinds.rows) do
        if row.block and row.block ~= searchBlock and itinerary[row.block] ~= nil then return true end
    end
    return false
end

function Kinds.validOrphanRoute(itinerary)
    return Kinds.of(itinerary) == byMission.scout and not Kinds.hasSpecializedWork(itinerary)
end

function Kinds.stopWorkOnLeaderLoss(active, expedition)
    for _, stop in ipairs(leaderLossHooks) do
        local stopped, reason = stop(active, expedition)
        if not stopped then return false, reason end
    end
    return true
end

function Kinds.recoverDeadCargo(active)
    -- Saved itineraries can contain multiple work blocks. Keep cargo recovery
    -- precedence separate from the legacy debrief selection below.
    for _, recover in ipairs(deadRecoveryHooks) do
        local handled, ok, record, reason = recover(active)
        if handled then return ok, record, reason end
    end
    return true
end

function Kinds.deadDebrief(active)
    for _, debrief in ipairs(deadDebriefHooks) do
        local result = debrief(active)
        if result then return result end
    end
end

function Kinds.releaseDeadTrip(active)
    local scout = active.scout
    local kind = scout and byMission[scout.kind]
    local outer = kind and kind.pulse.outer
    if outer and outer.release then outer.release(active) end
end

function Kinds.pulseHook(scout, profile, name)
    local hook = profile[name]
    if hook then return hook end
    local owner = pulseOwners[name]
    if name == "forageReturn" then
        if scout.forageReturn then return owner.pulse[name] end
    elseif scout[owner.block] then
        -- Some legacy descriptors can retain a second work block.
        return owner.pulse[name]
    end
end

-- The hook order preserves older itineraries with more than one work block.
local function firstDeparture(hooks, ...)
    for _, hook in ipairs(hooks) do
        local handled, result, reason = hook(...)
        if handled then return handled, result, reason end
    end
    return false
end

function Kinds.preparationPending(scout, stage)
    return firstDeparture(departureHooks.pending, scout, stage)
end

function Kinds.departureFor(scout)
    local kind = byMission[scout.kind]
    return kind and kind.departure or false
end

function Kinds.updateDepartureGear(active, actor, preparation)
    return firstDeparture(departureHooks.update, active, actor, preparation)
end

function Kinds.prepareDepartureCargo(scout)
    return firstDeparture(departureHooks.prepareCargo, scout)
end

function Kinds.finishDepartureCargo(active, preparation, sharedCargo)
    local handled, ready, issue = firstDeparture(departureHooks.finish, active, preparation)
    if handled then return ready, issue end
    local policy = Kinds.departureFor(active.scout)
    return sharedCargo(active, preparation, policy and policy.emptyCargo == true), "departure_cargo_capacity"
end

function Kinds.departureLoadout(scout, actor)
    local policy = Kinds.departureFor(scout) or ordinaryDeparture
    local weight = policy.cargoWeight(scout)
    for _, override in ipairs(departureHooks.cargoOverride) do
        local handled, adjusted = override(scout)
        if handled then weight = adjusted end
    end
    local handled, keepItems, allowHeldBag = firstDeparture(departureHooks.keepItems, scout, actor)
    if not handled then keepItems, allowHeldBag = {}, true end
    return weight, policy.cargoItem or nil, keepItems, allowHeldBag
end

function Kinds.reopenDepartureCargo(scout, preparation, issue)
    return firstDeparture(departureHooks.reopen, scout, preparation, issue)
end

function Kinds.retryDepartureGear(active)
    for _, retry in ipairs(departureHooks.retry) do retry(active) end
end

function Kinds.viewWork(itinerary, kind)
    local view = kind and kind.view
    return view, view and itinerary[kind.block]
end

function Kinds.viewPreparation(view, itinerary, work, leader)
    -- The raw preparation can survive in a legacy itinerary of another type.
    local reason, memberId = legacyViewPreparation(itinerary, leader)
    if not reason and view and view.preparation then reason = view.preparation(work) end
    return reason or nil, memberId or nil
end

function Kinds.viewDisplayedKind(view, itinerary, kind, work)
    return view and view.kindWithWork and work and kind.viewKind or itinerary and itinerary.kind or nil
end

function Kinds.attachViewStatus(summary, active, view, work, visible, report, reportType)
    if visible and view.status then
        summary[view.statusField] = view.status(active, work) or nil
    end
    local reportView = reportType and reportType.view
    if not reportView or not reportView.statusField or summary[reportView.statusField] then return end
    if reportView.radioNeedsWork and (reportView ~= view or not work) then return end
    summary[reportView.statusField] = reportType.report.copy(report) or nil
end

function Kinds.workSafetyEnabled(work)
    return safetyPhases[work] ~= nil
end

function Kinds.workSafetySuspended(scout)
    for _, suspended in ipairs(safetySuspends) do
        if suspended(scout) then return true end
    end
    return false
end

function Kinds.workSafetyCrew(scout, work)
    local policy = safetyPhases[work]
    if not policy then return nil, false end
    if not policy.requestCategory then return policy.crew, false end
    local crew = safetySearchCrew[policy.requestCategory(scout)]
    if crew then return crew, false end
    -- Mixed legacy searches keep stricter rules when a second work block is present.
    for _, block in ipairs(strictSearchBlocks) do
        if scout[block] then return nil, false end
    end
    return nil, policy.allowUnreachable
end

function Kinds.validProgressReport(value, validHour, scout, validSearch)
    if value == nil then return true end
    if type(value) ~= "table" then return false end
    local kind = Kinds.byReport(value.kind)
    if not kind then return false end
    return kind.report.valid(value, validHour, scout, validSearch)
end

function Kinds.copyProgressReport(value)
    if value == nil then return nil end
    local kind = Kinds.byReport(value.kind)
    if not kind then return Report.copyOrdinaryReport(value) end
    return kind.report.copy(value)
end

function Kinds.allowsEarlyReturn(itinerary, reason)
    local block = earlyReturnBlocks[reason]
    return block ~= nil and itinerary[block] ~= nil
end

function Kinds.requiresFreeDeliveryBeforeValidation(plan)
    if not plan then return false end
    for _, block in ipairs(prevalidationBlocks) do
        if plan[block] then return true end
    end
    return false
end

function Kinds.cancelPending(scout, reason)
    local active = scout.tripType
    if active then
        return active.cancelPending and active.cancelPending(scout[active.block], reason) or false
    end
    -- Legacy callers and fixtures can carry several work blocks at once.
    for _, kind in ipairs(cancelRows) do
        if kind.cancelPending(scout[kind.block], reason) then return true end
    end
    return false
end

local function firstSite(itinerary, hooks)
    for _, hook in ipairs(hooks) do
        local label = hook(itinerary)
        if label then return label end
    end
end

local function mappedSite(itinerary)
    return itinerary.mapTarget and itinerary.mapTarget.label
        or itinerary.site and itinerary.site.label
end

function Kinds.plannedSiteFor(itinerary, kind)
    if not itinerary then return nil end
    kind = kind or itinerary.tripType
    if itinerary.tripType then
        if kind.preferSiteLabel then return kind.plannedSite(itinerary) or mappedSite(itinerary) end
        return mappedSite(itinerary) or kind.plannedSite and kind.plannedSite(itinerary) or nil
    end
    return firstSite(itinerary, earlySiteHooks) or mappedSite(itinerary)
        or firstSite(itinerary, fallbackSiteHooks)
end

function Kinds.trapLineOf(scout)
    return scout[byId.trap_line.block]
end

function Kinds.forageOf(itinerary)
    return itinerary[byId.forage.block]
end

function Kinds.hasRadioStatus(scout, kind)
    if scout.tripType then
        kind = kind or scout.tripType
        local status = kind.radioStatus
        return status == true or status and scout[status] or false
    end
    kind = kind or Kinds.of(scout)
    return scout[byId.search.block] or scout[byId.wood.block] or scout[byId.fuel.block]
        or Kinds.trapLineOf(scout) or kind and kind.radioStatus == true
end

return Kinds
