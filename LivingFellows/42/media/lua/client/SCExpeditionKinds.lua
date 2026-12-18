-- SPDX-License-Identifier: MIT
-- Trip type is the runtime definition. Mission kind is the existing saved
-- discriminator. Planner, map and progress-report kinds each keep their names.
LivingFellows = LivingFellows or {}

local SC = LivingFellows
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
    radioStatus = "Status is always available, requires this work block, or is unavailable.",
    launch = "Departure policy and type-specific preparation hooks.",
    validatePlan = "Validates the specialized work block or false for shared validation.",
    repeatPlan = "Existing repeat-plan key, selection and request policy, or false.",
    deliveryKind = "Named camp delivery record kind or false for the original unnamed record.",
    integration = "Camp delivery validation, cargo and update hooks.",
    debrief = "Return report validation, copy and completion hooks.",
    pulse = "Trip-specific steps in the ordered expedition pulse.",
    save = "Specialized saved schema and restore hooks, or false for the shared walking format.",
}

local function countWithin(value, minimum, maximum)
    return type(value) == "number" and value >= minimum and value <= maximum
        and value == math.floor(value)
end

local function ordinaryReport(value, validHour, maximumCollected, minimumRequested, maximumRequested)
    return validHour(value.at)
        and countWithin(value.collected, 0, maximumCollected)
        and countWithin(value.requested, minimumRequested, maximumRequested)
        and type(value.phase) == "string" and #value.phase <= 32
        and (value.mode == nil or value.mode == "count" or value.mode == "full")
        and (value.carried == nil or countWithin(value.carried, 0, 256))
        and (value.stored == nil or countWithin(value.stored, 0, 256))
end

local function copyOrdinaryReport(value)
    return { at = value.at, collected = value.collected,
        requested = value.requested, phase = value.phase,
        kind = value.kind, mode = value.mode, carried = value.carried, stored = value.stored }
end

local function validSearchReport(value, validHour)
    return ordinaryReport(value, validHour, 16, 1, 8)
end

local function validScoutReport(value, validHour)
    return ordinaryReport(value, validHour, 16, 0, 8)
end

local function validWoodReport(value, validHour)
    return ordinaryReport(value, validHour, 256, 1, 256)
end

local function validForageReport(value, validHour)
    local owner = SC.ForageExpedition
    return owner and validHour(value.at) and type(value.phase) == "string" and #value.phase <= 32
        and countWithin(value.collected, 0, owner.MAX_CARGO)
        and countWithin(value.discarded, 0, 100000)
end

local function copyForageReport(value)
    return { kind = "forage", at = value.at, phase = value.phase, collected = value.collected,
        discarded = value.discarded, source = "radio" }
end

local function validTrapReport(value, validHour)
    return validHour(value.at) and (value.mode == "set" or value.mode == "check")
        and (value.phase == "preparing" or value.phase == "outbound" or value.phase == "working"
            or value.phase == "returning" or value.phase == "delivered")
        and countWithin(value.sites, 0, 4)
end

local function copyTrapReport(value)
    return { kind = "trap_line", at = value.at, mode = value.mode,
        phase = value.phase, sites = value.sites, source = "radio" }
end

local function validFuelReport(value)
    return SC.ExpeditionFuel and SC.ExpeditionFuel.validReport(value)
end

local function copyFuelReport(value)
    if not SC.ExpeditionFuel.validReport(value) then return nil end
    return { kind = "fuel", at = value.at, phase = value.phase, requested = value.requested,
        collected = value.collected, carFuelAdded = value.carFuelAdded,
        generatorFuelUsed = value.generatorFuelUsed, carriedLitres = value.carriedLitres,
        storedLitres = value.storedLitres, filled = value.filled, cans = value.cans,
        reason = value.reason, source = "radio" }
end

local function pendingReason(pending, reason)
    if reason == nil then return pending end
    return pending == reason
end

local function trapCancelPending(line, reason)
    return line and pendingReason(line.pendingReturn, reason)
end

local function woodCancelPending(wood, reason)
    return wood and (pendingReason(wood.pendingReturnReason, reason)
        or pendingReason(wood.pendingCarReturnReason, reason))
end

local function fuelCancelPending(fuel, reason)
    return reason == nil and fuel and fuel.cleanupRequested
end

local function forageSite(itinerary)
    return itinerary.forage and itinerary.forage.site.label
end

local function trapSite(itinerary)
    return itinerary.trapLine and ("Trap line " .. itinerary.destination.x .. ", " .. itinerary.destination.y)
end

local function fishingSite(itinerary)
    return itinerary.search and itinerary.search.request.category == "fish"
        and ("Fishing bank " .. itinerary.destination.x .. ", " .. itinerary.destination.y)
end

local function woodSite(itinerary)
    return itinerary.wood and itinerary.wood.sites[itinerary.wood.siteIndex].label
end

local function fuelSite(itinerary)
    return itinerary.fuel and itinerary.fuel.sites[itinerary.fuel.siteIndex].label
end

local function launchPolicy(options)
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

local function prepareForage(plan, context)
    local work = SC.ForageExpedition
    if not work then return false, "forage_unavailable" end
    return work.prepareLaunchPlan(plan, context)
end

local function approveForageCar(plan, context)
    if not SC.ForageExpedition.inRange(context.carPlan.exit, plan.destination) then
        return false, "forage_too_far_from_road"
    end
    return true
end

local function approveWoodCar(plan, context)
    if plan.wood and plan.wood.version == 2
        and not SC.ExpeditionTargets.woodAreaReachable(plan.wood.areaBounds, context.carPlan.exit) then
        return false, "wood_area_car_reach"
    end
    return true
end

local function validateWoodMap(plan, target)
    if not SC.ExpeditionTargets.matchesMission(target, { kind = "wood", wood = plan.wood }) then
        return false, "map_target_changed"
    end
    return true
end

local function validateFishingMap(plan, target)
    if plan.destination.x ~= target.anchor.x or plan.destination.y ~= target.anchor.y then
        return false, "map_target_changed"
    end
    return true
end

local function validateFuelMap(plan, target)
    local fuel = plan.fuel
    local sites = type(fuel) == "table" and fuel.sites
    local firstSite = type(sites) == "table" and sites[1]
    if type(firstSite) ~= "table" then return false, "invalid_scout_plan" end
    if firstSite.id ~= target.id then return false, "map_target_changed" end
    return true
end

local function installFishingWork(scout, _, context)
    if SC.Fishing and not SC.Fishing.checkGear(context.leader) then
        scout.fishingPreparation = { reason = "fishing_preparing_rod" }
    end
    return true
end

local function finishFishingLaunch(scout, context)
    if scout.fishingPreparation then
        local _, missing = SC.Fishing.checkGear(context.leader)
        if missing == "fishing_bait_missing" then
            scout.fishingPreparation.reason = "fishing_preparing_bait"
        end
    end
end

local function admitHome(plan, context)
    local ready, reason
    if SC.HomeTrip then ready, reason = SC.HomeTrip.validateStart(context.records, plan) end
    if ready ~= true then return false, reason or "home_service_unavailable" end
    return true
end

local function planHomeCar(plan, context)
    local car, reason = SC.ExpeditionCar.prepareField(context.records,
        plan.fieldVehicle or SC.Vehicle.loadedBySqlId(plan.vehicleSqlId), context.homeBase,
        { reviewedPlan = plan.fieldCarPlan })
    if car and not SC.HomeTrip.sameStop(plan.home.carStop, car.homeStop) then
        return nil, "home_review_changed"
    end
    return car, reason
end

local function validateHomeRoute(plan, context)
    local car = context.carPlan
    local distance = car and car.distance
        or SC.HomeTrip.routeDistance(context.roadRoute, context.leader, plan.destination)
    if type(distance) ~= "number" or distance > (car and 5000 or 1000) then
        return false, "home_too_far"
    end
    return true
end

local function installHomeWork(scout, plan, context)
    scout.home = SC.HomeTrip.copyState(plan.home)
    if context.carPlan then
        scout.vehicle = SC.ExpeditionCar.fieldDescriptor(context.carPlan, plan.home.camp)
        if not scout.vehicle then return false, "home_invalid_plan" end
        Phases.set(scout, scout.vehicle.state)
    end
    return true
end

local function acceptRepeat(policy, itinerary)
    local block = policy.block and itinerary[policy.block]
    local intent = itinerary.mapTarget and "map" or policy.automatic and "automatic" or "place"
    return block and block.request or nil, intent
end

local function repeatPolicy(kind, block, automatic, copier)
    return { kind = kind, block = block, automatic = automatic, copy = copier, accept = acceptRepeat }
end

local function copySearchRepeat(category)
    return function(value, context)
        local request = value.request
        if not context.validRequest(request)
            or (request.category == "fish") ~= (category == "fish")
            or (request.category == "forage") ~= (category == "forage") then return false end
        return true, context.copyRequest(request)
    end
end

local function copyWoodRepeat(value, context)
    if not context.validWoodRequest(value.request) then return false end
    return true, context.copyWoodRequest(value.request)
end

local function copyFuelRepeat(value)
    if type(value.request) ~= "table" or value.travelMode ~= "drive" or not SC.ExpeditionFuel then return false end
    local request = SC.ExpeditionFuel.normalizeRequest(value.request)
    return request ~= nil, request
end

local function integrationPolicy(options)
    options = options or {}
    return {
        create = options.create or false,
        cargo = options.cargo or false,
        validate = options.validate or false,
        updateBeforeReady = options.updateBeforeReady or false,
        updateReady = options.updateReady or false,
        updateNoItem = options.updateNoItem or false,
        updateItem = options.updateItem or false,
    }
end

local function integrationMethod(name)
    return function(...) return SC.ExpeditionIntegration[name](...) end
end

local function workDebrief(workBlock, woodRequest, receiptLimit, allowBycatch)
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

local function pulsePolicy(options)
    options = options or {}
    return {
        beforeClock = options.beforeClock or false,
        trapReturn = options.trapReturn or false,
        fuelCleanup = options.fuelCleanup or false,
        woodCarReturn = options.woodCarReturn or false,
        woodReturn = options.woodReturn or false,
        forageReturn = options.forageReturn or false,
        preparation = options.preparation or false,
        fuelParked = options.fuelParked or false,
        woodSafety = options.woodSafety or false,
    }
end

local function pulseStep(name)
    return function(scout, frame, steps) return steps[name](scout, frame) end
end

Kinds.sharedPulse = pulsePolicy()

local function savePolicy(schema, module, workPhase, missingReason, export)
    return {
        schema = schema, workPhase = workPhase, export = export,
        restore = function(saved, context, kind)
            local owner = SC[module]
            if not owner and missingReason then return false, missingReason end
            return owner.restoreMission(saved, context, kind)
        end,
    }
end

local searchRepeat = repeatPolicy("search", "search", false, copySearchRepeat(false))
local searchDebrief = workDebrief("search", false, 16, false)
local searchIntegration = integrationPolicy()
local searchReport = { valid = validSearchReport, copy = copyOrdinaryReport }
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

Kinds.rows = {
    { id = "scout", missionKind = "scout", block = false, category = false,
        save = false,
        plannerUI = { option = task("scout", "Scout"), places = ordinaryPlaces, sharedMapChoice = true },
        deliveryUI = { header = "scout", restockOnly = true },
        pulse = Kinds.sharedPulse,
        repeatPlan = repeatPolicy("scout", false, false, function(value) return value.request == nil end),
        deliveryKind = "scout", integration = integrationPolicy {
            cargo = integrationMethod("_scoutCargo"), validate = integrationMethod("_validScoutDelivery"),
        },
        debrief = { workBlock = false,
            valid = function(_, value, context) return context.validScout(value) end,
            copy = function(_, value, context) return context.copyScout(value) end,
            finish = function(kind, active, context) return context.finishScout(active, kind.missionKind) end,
        },
        launch = launchPolicy { minimumDistance = 20 }, validatePlan = false,
        plannerKinds = { "scout" }, mapTarget = "scout", mapArea = false, mapKnownOnly = true,
        mapBoundsMargin = 0, reportKind = "scout",
        report = { valid = validScoutReport, copy = copyOrdinaryReport },
        deliversToCamp = true, legacyDelivery = false, requireFreeDelivery = false,
        prevalidateDelivery = false, deliveryQueueReason = "return_delivery_queue_full",
        module = false, viewKind = "scout", nearbyCancelable = true, cancelPending = false,
        earlyReturnReasons = false, resourceBlock = false, plannedSite = false, preferSiteLabel = false,
        radioService = "expedition", radioStatus = true },
    { id = "search", missionKind = "search", block = "search", category = false,
        save = false,
        plannerUI = { option = task("search", "Search"), places = ordinaryPlaces, sharedMapChoice = true,
            categoryField = "category", requestCategoryField = "category", quantityField = "quantity",
            settings = { setting("Supplies", "category"), quantitySetting }, review = plannerStep("searchReview") },
        deliveryUI = false,
        pulse = Kinds.sharedPulse,
        repeatPlan = searchRepeat,
        deliveryKind = false, integration = searchIntegration, debrief = searchDebrief,
        launch = launchPolicy { minimumDistance = 8 }, validatePlan = false,
        plannerKinds = { "search" }, mapTarget = "search", mapArea = false, mapKnownOnly = true,
        mapBoundsMargin = 0, reportKind = false,
        report = searchReport,
        deliversToCamp = true, legacyDelivery = true, requireFreeDelivery = false,
        prevalidateDelivery = false, deliveryQueueReason = "return_delivery_queue_full",
        module = false, viewKind = "search", nearbyCancelable = true, cancelPending = false,
        earlyReturnReasons = false, resourceBlock = "search", plannedSite = false, preferSiteLabel = false,
        radioService = "expedition", radioStatus = "search" },
    { id = "fishing", missionKind = "search", block = "search", category = "fish",
        save = false,
        plannerUI = { option = task("fish", "Fish"),
            places = { candidate = "fishingBankCandidates", preview = "previewAtFishingBank", water = true,
                select = "UI_SC_Expedition_SelectBank", title = "UI_SC_Expedition_FishingDestination",
                page = "UI_SC_Expedition_BankPage", refresh = "UI_SC_Expedition_RefreshBanks",
                empty = "UI_SC_Expedition_NoFishingBanks", missing = "UI_SC_Expedition_SelectBankFirst",
                start = "startAtFishingBank" },
            quantityField = "quantity", settings = { quantitySetting }, review = plannerStep("fishReview"),
            bycatch = true },
        deliveryUI = false,
        pulse = pulsePolicy {
            preparation = function(scout) return scout.fishingPreparation end,
        },
        repeatPlan = repeatPolicy("fish", "search", false, copySearchRepeat("fish")),
        deliveryKind = false, integration = searchIntegration, debrief = workDebrief("search", false, 16, true),
        launch = launchPolicy { minimumDistance = 8, radiusOption = "expeditionFishingRadius",
            mapKind = "fish", validateMap = validateFishingMap, installWork = installFishingWork,
            afterScout = finishFishingLaunch }, validatePlan = false,
        plannerKinds = { "fish" }, mapTarget = "fish", mapArea = false, mapKnownOnly = false,
        mapBoundsMargin = 0, reportKind = false,
        report = searchReport,
        deliversToCamp = true, legacyDelivery = true, requireFreeDelivery = false,
        prevalidateDelivery = false, deliveryQueueReason = "return_delivery_queue_full",
        module = "Fishing", viewKind = "search", nearbyCancelable = true, cancelPending = false,
        earlyReturnReasons = false, resourceBlock = "search", plannedSite = fishingSite, preferSiteLabel = false,
        radioService = "expedition", radioStatus = "search" },
    { id = "forage", missionKind = "search", block = "forage", category = "forage",
        save = false,
        plannerUI = { option = task("forage", "Forage"),
            site = "forageSite", previewMethod = "previewForage", refreshMethod = "refreshForagePreview",
            options = "forage", start = "startForage", expectedSite = true,
            previewFlag = "foragePreviewComplete", refreshKey = "UI_SC_Expedition_WoodRefreshForest",
            scanningKey = "UI_SC_Expedition_ForageScanning", refreshStyle = "forage",
            categoryField = "forageFocus", requestCategoryField = "focus", categoryDefault = "anything",
            entryTab = "expeditions", settings = { setting("ForageFocus", "forageFocus") },
            review = plannerStep("forageReview"), ownSupplyProgress = true },
        deliveryUI = { header = "forage", compact = "forage", more = "UI_SC_Expedition_ForageMoreFinds" },
        pulse = pulsePolicy { forageReturn = pulseStep("forageReturn") },
        repeatPlan = repeatPolicy("forage", "search", true, copySearchRepeat("forage")),
        deliveryKind = "forage", integration = integrationPolicy {
            validate = integrationMethod("_validForageDelivery"),
        },
        debrief = workDebrief("search", false, false, false),
        launch = launchPolicy { minimumDistance = 8, radius = 1000, prepare = prepareForage,
            approveCar = approveForageCar, approveBeforeTrap = true,
            installWork = function(scout, plan) scout.forage = plan.forage return true end },
        validatePlan = false,
        plannerKinds = { "forage" }, mapTarget = false, mapArea = false, mapKnownOnly = false,
        mapBoundsMargin = 0, reportKind = "forage",
        report = { valid = validForageReport, copy = copyForageReport },
        deliversToCamp = true, legacyDelivery = true, requireFreeDelivery = true,
        prevalidateDelivery = true, deliveryQueueReason = "return_delivery_queue_full",
        module = "ForageExpedition", viewKind = "forage", nearbyCancelable = true, cancelPending = false,
        earlyReturnReasons = { "forage_dark", "forage_heavy_rain" }, resourceBlock = "search",
        plannedSite = forageSite, preferSiteLabel = true, radioService = "expedition", radioStatus = "search" },
    { id = "trap_line", missionKind = "search", block = "trapLine", category = "trap_line",
        save = false,
        plannerUI = { alternatives = {
                set = task("trap_set", "SetTrapLine"), check = task("trap_check", "CheckTrapLine") },
            review = plannerStep("trapReview") },
        deliveryUI = { header = "trap", compact = "complete", trapSignature = true },
        pulse = pulsePolicy { trapReturn = pulseStep("trapReturn"),
            preparation = function(scout) return scout.trapLine and scout.trapLine.phase == "preparing" end,
        },
        repeatPlan = searchRepeat,
        deliveryKind = "trap_line", integration = integrationPolicy {
            validate = integrationMethod("_validTrapLineDelivery"),
            updateReady = integrationMethod("_updateTrapLineDelivery"),
        },
        debrief = searchDebrief,
        launch = launchPolicy { minimumDistance = 8, radius = 1000,
            installWork = function(scout, plan) scout.trapLine = SC.Expedition._copyTrapLine(plan.trapLine) return true end },
        validatePlan = function(plan, context) return SC.ExpeditionTrapLine.validatePlan(plan, context) end,
        plannerKinds = { "trap_set", "trap_check" }, mapTarget = false, mapArea = false, mapKnownOnly = false,
        mapBoundsMargin = 0, reportKind = "trap_line",
        report = { valid = validTrapReport, copy = copyTrapReport },
        deliversToCamp = true, legacyDelivery = true, requireFreeDelivery = true,
        prevalidateDelivery = true, deliveryQueueReason = "return_delivery_queue_full",
        module = "ExpeditionTrapLine", viewKind = "search", nearbyCancelable = true, cancelPending = trapCancelPending,
        earlyReturnReasons = { "trap_line_preparation_failed", "trap_line_camp_changed" }, resourceBlock = false,
        plannedSite = trapSite, preferSiteLabel = true, radioService = "expedition", radioStatus = "trapLine" },
    { id = "wood", missionKind = "wood", block = "wood", category = false,
        save = savePolicy(7, "ExpeditionWood", "wood_working", "saved wood itinerary is invalid", false),
        plannerUI = { option = task("wood", "Wood"), site = "forestSite", area = true,
            previewMethod = "previewWoodCollection", refreshMethod = "refreshForestPreview",
            options = "wood", start = "startWoodCollection", startUnavailable = "wood_expedition_unavailable",
            previewFlag = "woodPreviewComplete", refreshKey = "UI_SC_Expedition_WoodRefreshForest",
            mapChoose = "UI_SC_Map_WoodChoose", automaticKey = "UI_SC_Map_AutomaticWood",
            automaticAction = "automatic_wood", quantityField = "woodQuantity", quantityDefault = 12,
            review = plannerStep("woodReview"), resourcePreparation = true,
            settings = { setting("WoodQuantity", "woodQuantity") } },
        deliveryUI = { header = "wood", compact = "wood", limit = 8,
            item = "wood", resourceReasons = true },
        pulse = pulsePolicy {
            woodCarReturn = pulseStep("woodCarReturn"), woodReturn = pulseStep("woodReturn"),
            preparation = function(scout) return scout.wood and scout.wood.preparation end,
            woodSafety = pulseStep("woodSafety"),
        },
        repeatPlan = repeatPolicy("wood", "wood", true, copyWoodRepeat),
        deliveryKind = "wood", integration = integrationPolicy {
            validate = integrationMethod("_validWoodDelivery"),
            updateNoItem = integrationMethod("_updateWoodTools"),
            updateItem = integrationMethod("_updateWoodItem"),
        },
        debrief = workDebrief("wood", true, 256, false),
        launch = launchPolicy { minimumDistance = 8, radius = 1000,
            roadGoal = function(plan) return plan.wood and plan.wood.roadGoal end,
            approveCar = approveWoodCar, validateMap = validateWoodMap,
            installWork = function(scout, plan, context) scout.wood = context.copyWood(plan.wood) return true end },
        validatePlan = function(plan, context) return context.validWood(plan.wood) end,
        plannerKinds = { "wood" }, mapTarget = "wood", mapArea = true, mapKnownOnly = false,
        mapBoundsMargin = 0, reportKind = "wood",
        report = { valid = validWoodReport, copy = copyOrdinaryReport },
        deliversToCamp = true, legacyDelivery = true, requireFreeDelivery = false,
        prevalidateDelivery = false, deliveryQueueReason = "wood_delivery_queue_full",
        module = "ExpeditionWood", viewKind = "wood", nearbyCancelable = true, cancelPending = woodCancelPending,
        earlyReturnReasons = false, resourceBlock = "wood", plannedSite = woodSite, preferSiteLabel = false,
        radioService = "expedition", radioStatus = "wood" },
    { id = "fuel", missionKind = "fuel", block = "fuel", category = false,
        save = savePolicy(10, "ExpeditionFuel", "fuel_working", false, function(saved, scout)
            saved.schema, saved.baseSchema = 10, nil
            saved.scout.fuel = SC.ExpeditionFuel.copy(scout.fuel)
        end),
        plannerUI = { option = task("fuel", "Fuel"), site = "fuelSite",
            previewMethod = "previewFuelCollection", refreshMethod = "refreshFuelPreview",
            options = "fuel", start = "startFuelCollection",
            previewFlag = "fuelPreviewComplete", refreshKey = "UI_SC_Expedition_FuelRefresh",
            automaticKey = "UI_SC_Expedition_FuelAutomatic", automaticAction = "automatic_fuel",
            travel = "drive", quantityField = "fuelQuantity", quantityDefault = "full", resetReviewScan = true,
            settings = { setting("FuelQuantity", "fuelQuantity") }, review = plannerStep("fuelReview") },
        deliveryUI = { header = "fuel", item = "fuel", resourceReasons = true },
        pulse = pulsePolicy { fuelCleanup = pulseStep("fuelCleanup"), fuelParked = pulseStep("fuelParked") },
        repeatPlan = repeatPolicy("fuel", "fuel", true, copyFuelRepeat),
        deliveryKind = "fuel", integration = integrationPolicy {
            create = function(mission) return SC.ExpeditionFuel.delivery(mission) end,
            validate = function(value) return SC.ExpeditionFuel and SC.ExpeditionFuel.validDelivery(value) or false end,
            updateBeforeReady = integrationMethod("_updateFuelDelivery"),
        },
        debrief = { workBlock = "fuel",
            valid = function(_, value) return SC.ExpeditionFuel and SC.ExpeditionFuel.copyDebrief(value) ~= nil end,
            copy = function(_, value) return SC.ExpeditionFuel and SC.ExpeditionFuel.copyDebrief(value) end,
            finish = function(_, active) return SC.ExpeditionFuel.debrief(active) end,
        },
        launch = launchPolicy { minimumDistance = 20, radius = 5000,
            validateMap = validateFuelMap,
            installWork = function(scout, plan) scout.fuel = SC.ExpeditionFuel.copy(plan.fuel) return true end },
        validatePlan = function(plan, context)
            return context.travelMode == "drive" and SC.ExpeditionFuel.valid(plan.fuel)
        end,
        plannerKinds = { "fuel" }, mapTarget = "fuel", mapArea = false, mapKnownOnly = true,
        mapBoundsMargin = 64, reportKind = "fuel",
        report = { valid = validFuelReport, copy = copyFuelReport },
        deliversToCamp = true, legacyDelivery = true, requireFreeDelivery = true,
        prevalidateDelivery = false, deliveryQueueReason = "fuel_delivery_queue_full",
        module = "ExpeditionFuel", viewKind = "fuel", nearbyCancelable = true, cancelPending = fuelCancelPending,
        earlyReturnReasons = false, resourceBlock = false, plannedSite = fuelSite, preferSiteLabel = false,
        radioService = "expedition", radioStatus = "fuel" },
    { id = "home", missionKind = "home", block = "home", category = false,
        save = savePolicy(9, "HomeTrip", false, "saved home itinerary is invalid", function(saved, scout)
            saved.schema = 9
            saved.scout.home = SC.HomeTrip.copyState(scout.home)
        end),
        plannerUI = false, deliveryUI = false,
        pulse = pulsePolicy { beforeClock = function(active) return SC.HomeTrip.pulse(active) end },
        repeatPlan = false,
        deliveryKind = "home", integration = integrationPolicy {
            cargo = integrationMethod("_homeCargo"), validate = integrationMethod("_validHomeDelivery"),
            updateReady = integrationMethod("_updateHomeDelivery"),
        },
        debrief = { workBlock = false,
            valid = function(_, value) return SC.HomeTrip and SC.HomeTrip.validDebrief(value) or false end,
            copy = function(_, value) return SC.HomeTrip and SC.HomeTrip.copyDebrief(value) end,
            finish = function(_, active, _, reason) return SC.HomeTrip.debrief(active, reason) end,
        },
        launch = launchPolicy { minimumDistance = 0, radius = 1000, driveRadius = 5000, fieldTrip = true,
            admit = admitHome, planCar = planHomeCar, validateRoute = validateHomeRoute,
            installWork = installHomeWork }, validatePlan = false,
        plannerKinds = false, mapTarget = false, mapArea = false, mapKnownOnly = false,
        mapBoundsMargin = 0, reportKind = false,
        report = false,
        deliversToCamp = false, legacyDelivery = false, requireFreeDelivery = false,
        prevalidateDelivery = false, deliveryQueueReason = "home_delivery_queue_full",
        module = "HomeTrip", viewKind = "home", nearbyCancelable = false, cancelPending = false,
        earlyReturnReasons = false, resourceBlock = false, plannedSite = false, preferSiteLabel = false,
        radioService = "home", radioStatus = false },
}

local byId, byMission, byCategory, byPlanner, byMap, byReport, byDelivery = {}, {}, {}, {}, {}, {}, {}
local earlyReturnBlocks, prevalidationBlocks, cancelRows = {}, {}, {}
local earlySiteHooks, fallbackSiteHooks, pulseOwners = {}, {}, {}
local plannerOptions, trapOptions, trapModes, automaticActions = {}, {}, {}, {}
for _, kind in ipairs(Kinds.rows) do
    byId[kind.id] = kind
    if kind.id == kind.missionKind then byMission[kind.missionKind] = kind end
    if kind.category then byCategory[kind.category] = kind end
    if kind.mapTarget then byMap[kind.mapTarget] = kind end
    if kind.reportKind then byReport[kind.reportKind] = kind end
    for name, hook in pairs(kind.pulse) do
        if hook and name ~= "preparation" and name ~= "beforeClock" then
            pulseOwners[name] = kind
        end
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
function Kinds.byReport(key)
    if key == nil then return byId.search end
    return byReport[key]
end

function Kinds.forRequest(request)
    return type(request) == "table" and byCategory[request.category] or byId.search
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

function Kinds.workOf(itinerary, id)
    return itinerary[byId[id].block]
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

function Kinds.preparationPending(scout)
    return byId.fishing.pulse.preparation(scout)
        or byId.wood.pulse.preparation(scout)
        or byId.trap_line.pulse.preparation(scout)
end

function Kinds.validProgressReport(value, validHour)
    if value == nil then return true end
    if type(value) ~= "table" then return false end
    local kind = Kinds.byReport(value.kind)
    if not kind then return false end
    return kind.report.valid(value, validHour)
end

function Kinds.copyProgressReport(value)
    if value == nil then return nil end
    local kind = Kinds.byReport(value.kind)
    if not kind then return copyOrdinaryReport(value) end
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
