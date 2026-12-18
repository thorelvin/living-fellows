-- SPDX-License-Identifier: MIT
-- Trip type is the runtime definition. Mission kind is the existing saved
-- discriminator. Planner, map and progress-report kinds each keep their names.
LivingFellows = LivingFellows or {}

local SC = LivingFellows
local Kinds = {}
SC.ExpeditionKinds = Kinds

Kinds.contract = {
    id = "Stable identifier for this trip type.",
    missionKind = "Kind stored on the plan and saved itinerary.",
    block = "Type-specific itinerary block, or false.",
    category = "Special Search request category, or false for the default.",
    plannerKinds = "Existing planner draft kinds, or false.",
    mapTarget = "Existing map target kind, or false.",
    mapArea = "The map selector supports area selection.",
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

local searchReport = { valid = validSearchReport, copy = copyOrdinaryReport }
Kinds.rows = {
    { id = "scout", missionKind = "scout", block = false, category = false,
        plannerKinds = { "scout" }, mapTarget = "scout", mapArea = false, reportKind = "scout",
        report = { valid = validScoutReport, copy = copyOrdinaryReport },
        deliversToCamp = true, legacyDelivery = false, requireFreeDelivery = false,
        prevalidateDelivery = false, deliveryQueueReason = "return_delivery_queue_full",
        module = false, viewKind = "scout", nearbyCancelable = true, cancelPending = false,
        earlyReturnReasons = false, resourceBlock = false, plannedSite = false, preferSiteLabel = false,
        radioService = "expedition", radioStatus = true },
    { id = "search", missionKind = "search", block = "search", category = false,
        plannerKinds = { "search" }, mapTarget = "search", mapArea = false, reportKind = false,
        report = searchReport,
        deliversToCamp = true, legacyDelivery = true, requireFreeDelivery = false,
        prevalidateDelivery = false, deliveryQueueReason = "return_delivery_queue_full",
        module = false, viewKind = "search", nearbyCancelable = true, cancelPending = false,
        earlyReturnReasons = false, resourceBlock = "search", plannedSite = false, preferSiteLabel = false,
        radioService = "expedition", radioStatus = "search" },
    { id = "fishing", missionKind = "search", block = "search", category = "fish",
        plannerKinds = { "fish" }, mapTarget = "fish", mapArea = false, reportKind = false,
        report = searchReport,
        deliversToCamp = true, legacyDelivery = true, requireFreeDelivery = false,
        prevalidateDelivery = false, deliveryQueueReason = "return_delivery_queue_full",
        module = "Fishing", viewKind = "search", nearbyCancelable = true, cancelPending = false,
        earlyReturnReasons = false, resourceBlock = "search", plannedSite = fishingSite, preferSiteLabel = false,
        radioService = "expedition", radioStatus = "search" },
    { id = "forage", missionKind = "search", block = "forage", category = "forage",
        plannerKinds = { "forage" }, mapTarget = false, mapArea = false, reportKind = "forage",
        report = { valid = validForageReport, copy = copyForageReport },
        deliversToCamp = true, legacyDelivery = true, requireFreeDelivery = true,
        prevalidateDelivery = true, deliveryQueueReason = "return_delivery_queue_full",
        module = "ForageExpedition", viewKind = "forage", nearbyCancelable = true, cancelPending = false,
        earlyReturnReasons = { "forage_dark", "forage_heavy_rain" }, resourceBlock = "search",
        plannedSite = forageSite, preferSiteLabel = true, radioService = "expedition", radioStatus = "search" },
    { id = "trap_line", missionKind = "search", block = "trapLine", category = "trap_line",
        plannerKinds = { "trap_set", "trap_check" }, mapTarget = false, mapArea = false, reportKind = "trap_line",
        report = { valid = validTrapReport, copy = copyTrapReport },
        deliversToCamp = true, legacyDelivery = true, requireFreeDelivery = true,
        prevalidateDelivery = true, deliveryQueueReason = "return_delivery_queue_full",
        module = false, viewKind = "search", nearbyCancelable = true, cancelPending = trapCancelPending,
        earlyReturnReasons = { "trap_line_preparation_failed", "trap_line_camp_changed" }, resourceBlock = false,
        plannedSite = trapSite, preferSiteLabel = true, radioService = "expedition", radioStatus = "trapLine" },
    { id = "wood", missionKind = "wood", block = "wood", category = false,
        plannerKinds = { "wood" }, mapTarget = "wood", mapArea = true, reportKind = "wood",
        report = { valid = validWoodReport, copy = copyOrdinaryReport },
        deliversToCamp = true, legacyDelivery = true, requireFreeDelivery = false,
        prevalidateDelivery = false, deliveryQueueReason = "wood_delivery_queue_full",
        module = "ExpeditionWood", viewKind = "wood", nearbyCancelable = true, cancelPending = woodCancelPending,
        earlyReturnReasons = false, resourceBlock = "wood", plannedSite = woodSite, preferSiteLabel = false,
        radioService = "expedition", radioStatus = "wood" },
    { id = "fuel", missionKind = "fuel", block = "fuel", category = false,
        plannerKinds = { "fuel" }, mapTarget = "fuel", mapArea = false, reportKind = "fuel",
        report = { valid = validFuelReport, copy = copyFuelReport },
        deliversToCamp = true, legacyDelivery = true, requireFreeDelivery = true,
        prevalidateDelivery = false, deliveryQueueReason = "fuel_delivery_queue_full",
        module = "ExpeditionFuel", viewKind = "fuel", nearbyCancelable = true, cancelPending = fuelCancelPending,
        earlyReturnReasons = false, resourceBlock = false, plannedSite = fuelSite, preferSiteLabel = false,
        radioService = "expedition", radioStatus = "fuel" },
    { id = "home", missionKind = "home", block = "home", category = false,
        plannerKinds = false, mapTarget = false, mapArea = false, reportKind = false,
        report = false,
        deliversToCamp = false, legacyDelivery = false, requireFreeDelivery = false,
        prevalidateDelivery = false, deliveryQueueReason = "home_delivery_queue_full",
        module = "HomeTrip", viewKind = "home", nearbyCancelable = false, cancelPending = false,
        earlyReturnReasons = false, resourceBlock = false, plannedSite = false, preferSiteLabel = false,
        radioService = "home", radioStatus = false },
}

local byId, byMission, byCategory, byPlanner, byMap, byReport = {}, {}, {}, {}, {}, {}
local earlyReturnBlocks, prevalidationBlocks, cancelRows = {}, {}, {}
local earlySiteHooks, fallbackSiteHooks = {}, {}
for _, kind in ipairs(Kinds.rows) do
    byId[kind.id] = kind
    if kind.id == kind.missionKind then byMission[kind.missionKind] = kind end
    if kind.category then byCategory[kind.category] = kind end
    if kind.mapTarget then byMap[kind.mapTarget] = kind end
    if kind.reportKind then byReport[kind.reportKind] = kind end
    for _, key in ipairs(kind.plannerKinds or {}) do byPlanner[key] = kind end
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
function Kinds.byMap(key) return byMap[key] end
function Kinds.byReport(key)
    if key == nil then return byId.search end
    return byReport[key]
end

local function classify(kind, request)
    local definition = byMission[kind]
    if definition == byId.search and type(request) == "table" then
        return byCategory[request.category] or definition
    end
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

function Kinds.trapLineForRadio(scout)
    return scout[byId.trap_line.block]
end

function Kinds.hasRadioStatus(scout, kind)
    if scout.tripType then
        kind = kind or scout.tripType
        local status = kind.radioStatus
        return status == true or status and scout[status] or false
    end
    kind = kind or Kinds.of(scout)
    return scout[byId.search.block] or scout[byId.wood.block] or scout[byId.fuel.block]
        or Kinds.trapLineForRadio(scout) or kind and kind.radioStatus == true
end

return Kinds
