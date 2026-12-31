-- SPDX-License-Identifier: MIT
-- Expedition planner. Draft changes do not issue commands.
require "SCExpeditionKinds"
require "SCExpeditionMap"
if type(require) == "function" then require "SCSupplyCategories" end
require "SCUIExpeditionPresets"
require "ISUI/ISTextBox"
LivingFellows = LivingFellows or {}
local SC = LivingFellows
SC.UIExpeditions = SC.UIExpeditions or {}
local Planner, Kinds = SC.UIExpeditions, SC.ExpeditionKinds

local GROUPS = {
    { value = "alpha", key = "UI_SC_Select_GroupAlpha" },
    { value = "bravo", key = "UI_SC_Select_GroupBravo" },
    { value = "charlie", key = "UI_SC_Select_GroupCharlie" },
}
local TASKS, TRAP_TASKS = Kinds.plannerOptions()
local STYLES = {
    { value = "stealth", key = "UI_SC_Doctrine_Stealth" },
    { value = "close_defense", key = "UI_SC_Doctrine_CloseDefense" },
    { value = "weapons_free", key = "UI_SC_Expedition_Aggressive" },
}
local DRIVE_TRAVEL = { value = "drive", key = "UI_SC_Expedition_DriveCar" }
local TRAVEL = {
    { value = "road", key = "UI_SC_Expedition_RoadTravel" },
    { value = "straight", key = "UI_SC_Expedition_StraightTravel" },
    DRIVE_TRAVEL,
}
local TRAP_TRAVEL = {
    { value = "straight", key = "UI_SC_Select_MoveWalk" },
    DRIVE_TRAVEL,
}
local TIMES = {
    { value = 1, key = "UI_SC_Expedition_OneHour" },
    { value = 2, key = "UI_SC_Expedition_TwoHours" },
    { value = 4, key = "UI_SC_Expedition_FourHours" },
    { value = 8, key = "UI_SC_Expedition_EightHours" },
    { value = 12, key = "UI_SC_Expedition_TwelveHours" },
    { value = 24, key = "UI_SC_Expedition_TwentyFourHours" },
}
local CATEGORIES = SC.SupplyCategories.searchOptions
local FORAGE_FOCUS = {
    { value = "anything", key = "UI_SC_Expedition_ForageAnything" },
    { value = "medicinal", key = "UI_SC_Expedition_ForageMedicinal" },
    { value = "food", key = "UI_SC_Expedition_Food" },
    { value = "materials", key = "UI_SC_Expedition_ForageMaterials" },
}
local QUANTITIES = {
    { value = 1, label = "1" }, { value = 2, label = "2" },
    { value = 4, label = "4" }, { value = 8, label = "8" },
}
local addedQuantities = {}

local function addedSearchCategory(category)
    local definition = SC.SupplyCategories.byId(category)
    return definition and definition.added and definition or nil
end

local function searchQuantityOptions(category)
    local definition = addedSearchCategory(category)
    if not definition then return QUANTITIES end
    local maximum = definition.maxQuantity
    local options = addedQuantities[maximum]
    if not options then
        options = {}
        for quantity = 1, maximum do
            options[quantity] = { value = quantity, label = tostring(quantity) }
        end
        addedQuantities[maximum] = options
    end
    return options
end

local WOOD_QUANTITIES = {
    { value = 1, label = "1" }, { value = 2, label = "2" },
    { value = 4, label = "4" }, { value = 8, label = "8" },
    { value = 12, label = "12" }, { value = 24, label = "24" },
    { value = "full", key = "UI_SC_Expedition_WoodFullLoad" },
}
local FUEL_QUANTITIES = {
    { value = "full", key = "UI_SC_Expedition_FuelFull" },
    { value = "car", key = "UI_SC_Expedition_FuelCarOnly" },
    { value = 1, label = "1" }, { value = 2, label = "2" },
    { value = 4, label = "4" }, { value = 8, label = "8" },
    { value = 12, label = "12" }, { value = 24, label = "24" },
}
local presets = SC.UIExpeditionPresets.create({
    tasks = TASKS, traps = TRAP_TASKS, styles = STYLES, hours = TIMES,
    travel = TRAVEL, trapTravel = TRAP_TRAVEL, categories = CATEGORIES, forageCategories = FORAGE_FOCUS,
    quantities = QUANTITIES, searchQuantityOptions = searchQuantityOptions,
    isMissingSearchCategory = SC.SupplyCategories.isMissingAddon,
    woodQuantities = WOOD_QUANTITIES, fuelQuantities = FUEL_QUANTITIES,
})

-- A building usually sits well within this of its street; name longer
-- off-road stretches in the review.
local OFF_ROAD_NOTE = 25
local ZOOM_STEPS = 10
local currentTeam

local function campRequired()
    local expedition = SC.Expedition
    return expedition and type(expedition.hasCamp) == "function" and not expedition.hasCamp()
end

local function trapMode(draft)
    return Kinds.plannerTrapMode(draft.kind)
end

local function tr(key, ...)
    return SC.UI.text(key, ...)
end

local function readableName(value)
    if type(value) ~= "string" then return nil end
    local name = string.gsub(string.gsub(value, "^%s+", ""), "%s+$", "")
    if name == "" or name == "?" or string.match(string.lower(name), "^sc%-") then
        return nil
    end
    return name
end

local function recordName(record)
    if type(record) ~= "table" then return nil end
    local identity = type(record.identity) == "table" and record.identity or {}
    local first, last = identity.forename, identity.surname
    if identity.nameText and SC.FolkIdentity then first, last = SC.FolkIdentity.nameParts(identity) end
    first, last = readableName(first), readableName(last)
    if first then return first .. (last and (" " .. last) or "") end
    if last then return last end
    local name = readableName(record.name) or readableName(record.fullName)
    if name then return name end
    local utility = SC.GameplayUtil
    if record.actor and utility and type(utility.nameOf) == "function" then
        local ok, value = pcall(utility.nameOf, record.actor)
        if ok and readableName(value) then return readableName(value) end
    end
    return nil
end

-- Backend reports and old delivery receipts can contain an internal companion
-- id in their name field. Resolve it at the presentation boundary, preserving
-- the id used by squad selections and mission ownership.
local function memberName(value, fallback)
    local record = type(value) == "table" and value or nil
    local id = record and (record.id or record.companionId)
        or type(value) == "string" and string.match(value, "^sc%-") and value or nil
    if id and SC.Registry and type(SC.Registry.byId) == "function" then
        local ok, registered = pcall(SC.Registry.byId, id)
        local name = ok and recordName(registered) or nil
        if name then return name end
    end
    local name = recordName(record) or readableName(value)
    if name then return name end
    if fallback ~= nil then return memberName(fallback) end
    return tr("UI_SC_Expedition_SquadMember")
end

-- getText returns the key itself for a missing entry. A phase without its own
-- phrase falls back to the plain "leader nearby" line, never a raw key.
local function observedPhaseText(phase)
    local key = "UI_SC_Expedition_Phase_" .. tostring(phase)
    local value = tr(key)
    if type(value) ~= "string" or value == "" or value == key then return nil end
    return value
end

local function returnHandoffText(reason)
    if not reason then return nil end
    if reason == "return_to_camp_for_delivery" then return tr("UI_SC_Expedition_EnteringCamp") end
    if reason == "return_camp_entry_unavailable" then return tr("UI_SC_Expedition_CampEntryBlocked") end
    local keys = {
        return_marked_camp_changed = "UI_SC_Expedition_CampChanged",
        return_camp_assembling = "UI_SC_Expedition_CampAssembling",
        return_camp_unsafe = "UI_SC_Expedition_CampUnsafe",
        return_camp_safety_check = "UI_SC_Expedition_CampSafetyCheck",
        return_camp_primary_map_wait = "UI_SC_Expedition_CampPrimaryMapWait",
        return_camp_remote_save_wait = "UI_SC_Expedition_CampRemoteSaveWait",
        return_camp_remote_unavailable = "UI_SC_Expedition_CampRemoteUnavailable",
        return_delivery_queue_full = "UI_SC_Expedition_CampQueueFull",
        return_delivery_save_wait = "UI_SC_Expedition_CampSaveWait",
        return_car_stop_unverified = "UI_SC_Expedition_CampCarWait",
        return_car_save_unverified = "UI_SC_Expedition_CampCarSaveWait",
    }
    if keys[reason] then return tr(keys[reason]) end
    if reason == "return_member_not_assembled" then return tr("UI_SC_Expedition_MeetReturningCrew") end
    return tr("UI_SC_Expedition_ReturnHandoffWaiting")
end

local function returnCampName(camp)
    local base = SC.BaseLife and SC.BaseLife.active and SC.BaseLife.active()
    if base and base.id == camp.id and type(base.name) == "string" and base.name ~= "" then
        return base.name
    end
    return tr("UI_SC_Expedition_ReturnCampName")
end

local function carRecoveryText(seconds)
    seconds = tonumber(seconds)
    if not seconds or seconds ~= seconds or seconds == math.huge
        or seconds == -math.huge then return nil end
    seconds = math.max(0, math.ceil(seconds))
    return tr("UI_SC_Expedition_CarRecovery",
        string.format("%d:%02d", math.floor(seconds / 60), seconds % 60))
end

local function feedback(detail, message, success)
    detail.feedback = message
    detail.feedbackSuccess = success == true
    local now = SC.GameplayUtil and SC.GameplayUtil.nowMs
        and SC.GameplayUtil.nowMs() or 0
    detail.feedbackUntil = now + 6000
    detail.feedbackWrapKey, detail.feedbackWrapLines = nil, nil
end

local function joinedExpeditionView(mission)
    return mission ~= nil and mission.leader ~= nil
        and mission.leader.actor ~= nil
        and (SC.ViewSession == nil
            or type(SC.ViewSession.owner) ~= "function"
            or SC.ViewSession.owner() == "expedition")
        and type(getSpecificPlayer) == "function"
        and getSpecificPlayer(1) == mission.leader.actor
end

local function readExpeditionZoom(mission)
    if not joinedExpeditionView(mission) or SCBridge == nil
        or SCBridge.readExpeditionZoom == nil then
        return nil
    end
    local values = {}
    local called, ready = pcall(SCBridge.readExpeditionZoom, values)
    if not called or ready ~= true then return nil end
    local minimum = tonumber(values.min)
    local maximum = tonumber(values.max)
    local target = tonumber(values.target)
    if minimum == nil or maximum == nil or target == nil
        or minimum ~= minimum or maximum ~= maximum or target ~= target
        or minimum >= maximum then return nil end
    return { min = minimum, max = maximum, target = target }
end

local function zoomStep(values)
    local fraction = (values.target - values.min) / (values.max - values.min)
    return math.max(1, math.min(ZOOM_STEPS,
        math.floor(fraction * (ZOOM_STEPS - 1) + 0.5) + 1))
end

local function zoomPercent(value)
    return math.floor(value * 100 + 0.5)
end

local function setZoomLabel(slider, target)
    local label = slider and slider.scZoomLabel
    if label == nil then return end
    local name = tr("UI_SC_Expedition_ViewZoomValue", zoomPercent(target))
    if type(label.setName) == "function" then label:setName(name)
    else label.name = name end
end

local function deliverySignature(expedition)
    local parts, seen = {}, {}
    local debrief = expedition and expedition.lastDebrief
        and expedition.lastDebrief(true) or nil
    local latest = debrief and debrief.integration
    if debrief and debrief.returnCamp then
        parts[#parts + 1] = tostring(debrief.returnCamp.id)
    end
    local notes = SC.ExpeditionNotes
    if debrief and debrief.notesTripId and notes and notes.revision then
        parts[#parts + 1] = debrief.notesTripId
        parts[#parts + 1] = tostring(notes.revision())
    end
    local function append(record)
        if not record or seen[record.tripId] then return end
        seen[record.tripId] = true
        parts[#parts + 1] = record.tripId
        parts[#parts + 1] = tostring(record.carried or "")
        parts[#parts + 1] = tostring(record.toolsPending or false)
        parts[#parts + 1] = tostring(record.toolReason or "")
        parts[#parts + 1] = tostring(record.woodStaminaWaiting == true)
        if Kinds.deliveryPresentation(record.kind).trapSignature then
            local pending = record.trapLinePending == true
                or record.trapLine and record.trapLine.phase ~= "delivered" or false
            parts[#parts + 1] = tostring(pending)
            parts[#parts + 1] = record.trapLineReason or ""
        end
        for _, row in ipairs(record.items or {}) do
            parts[#parts + 1] = row.stored and "stored"
                or row.released and row.destination and row.destination.kind
                or row.reason or "pending"
        end
        for _, member in ipairs(record.members or {}) do
            parts[#parts + 1] = member.dutyReason or "restocking"
        end
    end
    for _, report in ipairs(expedition and expedition.pendingDeliveryReports
            and expedition.pendingDeliveryReports() or {}) do
        append(report.summary)
    end
    append(latest)
    return table.concat(parts, ":")
end

function Planner.viewStructureSignature()
    local expedition = SC.Expedition
    local mission = expedition and type(expedition.current) == "function"
        and expedition.current() or nil
    if mission == nil then
        local signature = deliverySignature(expedition)
        local state = campRequired() and "expedition:camp-required" or "expedition:idle"
        local locale = SC.SupplyCategories.localizedSearch and SC.AddonText and SC.AddonText.localeToken()
        if locale then state = state .. ":" .. locale end
        return signature == "" and state or state .. ":" .. signature
    end
    local viewer = type(getSpecificPlayer) == "function"
        and getSpecificPlayer(0) or nil
    local view = expedition and type(expedition.describeForPlayer) == "function"
        and expedition.describeForPlayer(viewer) or nil
    local request = view and view.helpRequest or nil
    return table.concat({ "expedition", tostring(mission.radioSession or mission),
        joinedExpeditionView(mission) and "joined" or "pending",
        tostring(view and view.plannedSite or ""),
        tostring(view and view.preparation or ""),
        tostring(view and view.preparationMemberId or ""),
        tostring(view and view.trapLineStatus and view.trapLineStatus.phase or ""),
        tostring(view and view.trapLineStatus and view.trapLineStatus.sites or ""),
        tostring(view and view.trapLineStatus and view.trapLineStatus.reason or ""),
        tostring(view and view.trapLineStatus and view.trapLineStatus.at or ""),
        Planner.departurePreparationSignature(view and view.departurePreparation),
        tostring(view and view.observedPhase or ""),
        tostring(view and view.returnHandoff or ""),
        tostring(view and view.boarding and view.boarding.seated or ""),
        tostring(view and view.boarding and view.boarding.total or ""),
        tostring(view and view.boarding and view.boarding.name or ""),
        tostring(view and view.boarding and view.boarding.reason or ""),
        tostring(view and view.vehicleRecoveryRemainingSeconds ~= nil),
        tostring(view and view.visibleMembers or 0),
        tostring(view and view.supplyProgress
            and view.supplyProgress.collected or ""),
        tostring(view and view.supplyProgress
            and view.supplyProgress.at or ""),
        tostring(view and view.forageStatus and view.forageStatus.discarded or ""),
        tostring(view and view.woodProgress and view.woodProgress.collected or ""),
        tostring(view and view.woodProgress and view.woodProgress.carried or ""),
        tostring(view and view.woodProgress and view.woodProgress.stored or ""),
        tostring(view and view.woodProgress and view.woodProgress.reason or ""),
        tostring(view and view.delivery and view.delivery.broughtBack or ""),
        tostring(view and view.delivery and view.delivery.stored or ""),
        tostring(view and view.delivery and view.delivery.pending or ""),
        tostring(view and view.delivery and view.delivery.woodStaminaWaiting == true),
        deliverySignature(expedition),
        tostring(request and request.mode or ""),
        tostring(request and request.shelter or ""),
        tostring(request and request.x or ""),
        tostring(request and request.y or ""),
    }, ":")
end

local function activeTrapLine()
    return SC.BaseLife and SC.BaseLife.trapLine and SC.BaseLife.trapLine() or nil
end

local function presetTrapContext(kind, line)
    local life, expedition = SC.BaseLife, SC.Expedition
    if not SC.TrapLineWork or not life or not life.trapLine or not expedition
        or not expedition.startTrapLine or not expedition.previewTrapLine then
        return nil, "UI_SC_Expedition_Unavailable"
    end
    local camp = life.active and life.active()
    local player = type(getSpecificPlayer) == "function" and getSpecificPlayer(0)
    if not camp or not player or not life.isInside(player) then
        return nil, "UI_SC_Expedition_TrapLineCampRequired"
    end
    local sites = line and line.sites or {}
    local mode = Kinds.plannerTrapMode(kind)
    if mode == "set" and #sites > 0 then return nil, "UI_SC_Expedition_PresetTrapAlreadySet" end
    if mode == "check" and #sites == 0 then return nil, "UI_SC_Expedition_TrapLineMissing" end

    -- Include the reviewed line geometry so a replacement line with the same
    -- operation still requires a fresh review. The backend owns field eligibility.
    local parts = { tostring(camp.id) }
    if mode == "check" then
        parts[#parts + 1] = tostring(line.id)
        parts[#parts + 1] = tostring(line.anchor.x) .. "," .. tostring(line.anchor.y)
        for _, site in ipairs(sites) do
            parts[#parts + 1] = table.concat({ site.x, site.y, site.z,
                site.id or "", site.kind or "", site.trapType or "" }, ",")
        end
    end
    return table.concat(parts, "|")
end

local function clearTrapReview(draft)
    draft.review, draft.preview, draft.previewError, draft.presetTrapReview = false, nil, nil, nil
    draft.trapDrivePreviewDone, draft.trapDrivePreviewAt = nil, nil
end

function Planner.refreshZoom(detail)
    local draft = detail and detail.expeditionDraft
    if Planner.launchPending and Planner.launchPending(detail) then return true end
    if detail and detail.expeditionPresetsOpen then return true end
    if detail and detail.tab == "expeditions" and draft and trapMode(draft) then
        if draft.presetTrapKind then
            local context = presetTrapContext(draft.presetTrapKind, activeTrapLine())
            if context ~= draft.presetTrapContext then return false end
            if not context then return true end
        end
        local forestChanged = Planner.refreshTrapLinePreview(detail)
        local driveChanged = Planner.refreshTrapDrivePreview(detail)
        if forestChanged or driveChanged then return false end
    end
    local policy = draft and Kinds.plannerPolicy(draft.kind)
    local refresh = policy and Planner[policy.refreshMethod]
    if refresh and detail.tab ~= "groups" and (not policy.entryTab or detail.tab == policy.entryTab)
        and refresh(detail) then return false end
    local slider = detail and detail.expeditionZoomSlider
    local expedition = SC.Expedition
    local mission = expedition and type(expedition.current) == "function"
        and expedition.current() or nil
    if slider == nil then
        -- The native view may join before its zoom framebuffer is ready.
        -- Rebuild once it becomes readable, without polling it for an idle tab.
        return not (joinedExpeditionView(mission)
            and readExpeditionZoom(mission) ~= nil)
    end
    local values = readExpeditionZoom(mission)
    if values == nil then return false end
    setZoomLabel(slider, values.target)
    if slider.dragInside ~= true then
        local step = zoomStep(values)
        slider.scZoomStep = step
        slider:setCurrentValue(step, true)
    end
    return true
end

function Planner.onZoomSliderChange(detail, value, slider)
    if slider == nil or slider.scZoomStep == nil then return end
    local step = math.max(1, math.min(ZOOM_STEPS,
        math.floor((tonumber(value) or slider.scZoomStep) + 0.5)))
    if step == slider.scZoomStep then return end
    local mission = SC.Expedition and SC.Expedition.current
        and SC.Expedition.current() or nil
    if not joinedExpeditionView(mission) or SCBridge == nil
        or SCBridge.setExpeditionZoomStep == nil then
        slider:setCurrentValue(slider.scZoomStep, true)
        return
    end
    local called, changed = pcall(SCBridge.setExpeditionZoomStep, step)
    if not called or changed ~= true then
        slider:setCurrentValue(slider.scZoomStep, true)
        feedback(detail, tr("UI_SC_Expedition_ViewZoomUnavailable"), false)
        return
    end
    slider.scZoomStep = step
    local values = readExpeditionZoom(mission)
    if values then setZoomLabel(slider, values.target)
    else
        local target = slider.scZoomMin + (slider.scZoomMax
            - slider.scZoomMin) * (step - 1) / (ZOOM_STEPS - 1)
        setZoomLabel(slider, target)
    end
end

local function addZoomSlider(detail, panel, y, values)
    local metrics = detail.metrics or SC.UI.layoutMetrics()
    y = detail:addSection(panel, y + 8, "UI_SC_Expedition_ViewZoom")
    local label = ISLabel:new(8, y, metrics.fontHeight,
        tr("UI_SC_Expedition_ViewZoomValue", zoomPercent(values.target)),
        0.88, 0.89, 0.83, 1, UIFont.Small, true)
    label:initialise()
    panel:addChild(label)
    y = y + metrics.infoLineHeight
    local width = math.max(36, panel:getWidth() - 28)
    local slider = ISSliderPanel:new(8, y, width,
        metrics.buttonHeight, detail, Planner.onZoomSliderChange)
    slider:initialise()
    slider:instantiate()
    slider:setDoButtons(false)
    slider:setValues(1, ZOOM_STEPS, 1, 1, true)
    slider.scZoomStep = zoomStep(values)
    slider.scExpeditionZoomSlider = true
    slider.scZoomMin, slider.scZoomMax = values.min, values.max
    slider.scZoomLabel = label
    slider:setCurrentValue(slider.scZoomStep, true)
    slider.tooltip = tr("UI_SC_Expedition_ViewZoomTip")
    panel:addChild(slider)
    detail.expeditionZoomSlider = slider
    return y + metrics.buttonHeight + 7
end

function Planner.buildViewZoom(detail, panel, y)
    detail.expeditionZoomSlider = nil
    local expedition = SC.Expedition
    local mission = expedition and expedition.current and expedition.current() or nil
    local values = readExpeditionZoom(mission)
    if values then return addZoomSlider(detail, panel, y, values) end
    return detail:addInformationLine(panel, y, "UI_SC_Info_Message",
        tr(joinedExpeditionView(mission) and "UI_SC_Expedition_ViewZoomUnavailable"
            or "UI_SC_Expedition_ViewZoomPending"))
end

local function squadRows(detail, group)
    local result = {}
    local items = detail.root and detail.root.roster
        and detail.root.roster.items or {}
    for _, item in ipairs(items) do
        local row = item.item
        if row and row.group == group and row.recruited == true
            and row.alive ~= false and row.available ~= false
            and row.id and row.actor then
            result[#result + 1] = row
        end
    end
    return result
end

local function draftType(draft)
    local tripType = Kinds.byId(draft.tripType)
    local names = tripType and tripType.plannerKinds
    if names and draft.kind and (names[1] == draft.kind or names[2] == draft.kind) then return tripType end
    tripType = Kinds.byPlanner(draft.kind)
    draft.tripType = tripType and tripType.id
    return tripType
end

local function draftMapKind(draft)
    local tripType = draftType(draft)
    return tripType and tripType.mapTarget or draft.kind
end

local function newDraft(detail, group)
    local row = detail.root and detail.root.selectedRow
    group = group or row and row.group
    if group ~= "alpha" and group ~= "bravo" and group ~= "charlie" then group = "alpha" end
    return { kind = "scout", tripType = Kinds.byPlanner("scout").id, style = "stealth", hours = 2, travelMode = "road",
        restockBaseDuty = false, fillPacks = false, category = "food", quantity = 4, places = {}, placePage = 1,
        group = group }
end

local function selectedPlace(draft)
    local policy = Kinds.plannerPolicy(draft.kind)
    if draft.mapTarget and not policy.area then return draft.mapPlace end
    if policy.site then return draft[policy.site] end
    if draft.repeatPlace and draft.repeatPlace.id == draft.placeId then return draft.repeatPlace end
    for _, place in ipairs(draft.places or {}) do
        if place.id == draft.placeId then return place end
    end
    return nil
end

local function woodOptions(draft)
    return { mapTarget = draft.mapTarget, turnHomeAfterHours = draft.hours,
        doctrine = draft.style, travelMode = draft.travelMode,
        restockBaseDuty = draft.restockBaseDuty == true,
        parkingZoneId = draft.parkingZoneId, vehicleSqlId = draft.vehicleSqlId,
        request = draft.woodQuantity == "full" and { mode = "full" }
            or { mode = "count", quantity = tonumber(draft.woodQuantity) or 12 } }
end

local function forageOptions(draft)
    return { turnHomeAfterHours = draft.hours, doctrine = draft.style,
        travelMode = draft.travelMode, restockBaseDuty = draft.restockBaseDuty == true,
        parkingZoneId = draft.parkingZoneId, vehicleSqlId = draft.vehicleSqlId,
        focus = draft.forageFocus or "anything" }
end

local function trapOptions(draft)
    local drive = draft.trapTravelMode == "drive"
    return { turnHomeAfterHours = draft.hours, doctrine = draft.style,
        restockBaseDuty = draft.restockBaseDuty == true,
        travelMode = drive and "drive" or "straight",
        parkingZoneId = drive and draft.parkingZoneId or nil,
        vehicleSqlId = drive and draft.vehicleSqlId or nil }
end

-- Trips share the forest search and its reasons. One that can go to a logging
-- area on the map instead has its own text for these.
local FOREST_REASONS = { no_suitable_forest = true, no_reachable_forest = true }

local function woodReason(reason, knownOnly, kind)
    local policy = FOREST_REASONS[reason] and kind and Kinds.plannerPolicy(kind)
    if policy and policy.noForestKey then return tr(policy.noForestKey) end
    if type(reason)=="string" and reason:match("^fuel_") and SC.ExpeditionFuel then
        local message = SC.ExpeditionFuel.reason(reason)
        if not knownOnly or message ~= reason then return message end
    end
    if type(reason)=="string" and reason:match("^wood_area_") and SC.ExpeditionMap then
        return SC.ExpeditionMap.reason(reason, knownOnly)
    end
    local keys = {
        driver_impaired = "UI_SC_Expedition_DriverImpaired",
        forest_scan_pending = "UI_SC_Expedition_WoodFindingForest",
        forest_not_found = "UI_SC_Expedition_WoodNoForest",
        forest_unavailable = "UI_SC_Expedition_WoodNoForest",
        wood_forest_too_far_from_road = "UI_SC_Expedition_WoodForestRoadAccess",
        forage_unavailable = "UI_SC_Expedition_Unavailable",
        no_suitable_forest = "UI_SC_Expedition_ForageNoForest",
        no_reachable_forest = "UI_SC_Expedition_ForageNoRoute",
        forage_too_far_from_road = "UI_SC_Expedition_ForageRoadAccess",
        forage_site_changed = "UI_SC_Expedition_ForageSiteChanged",
        forage_site_empty = "UI_SC_Expedition_ForageEmpty",
        forage_dark = "UI_SC_Expedition_ForageDark",
        forage_heavy_rain = "UI_SC_Expedition_ForageHeavyRain",
        forage_launch_dark = "UI_SC_Expedition_ForageLaunchDark",
        forage_launch_late = "UI_SC_Expedition_ForageLaunchLate",
        forage_launch_rain = "UI_SC_Expedition_ForageLaunchRain",
        forage_team_full = "UI_SC_Expedition_ForageFull",
        forage_cargo_limit = "UI_SC_Expedition_ForageFull",
        invalid_forage_plan = "UI_SC_Expedition_ForageSiteChanged",
        forage_action_settling = "UI_SC_Expedition_ForageSettling",
        wood_axe_missing = "UI_SC_Expedition_WoodAxeWaiting",
        axe_missing = "UI_SC_Expedition_WoodAxeWaiting",
        wood_no_carry_capacity = "UI_SC_Expedition_WoodCarrySpace",
        no_log_capacity = "UI_SC_Expedition_WoodCarrySpace",
        wood_carry_capacity = "UI_SC_Expedition_WoodCarrySpace",
        wood_trunk_capacity = "UI_SC_Expedition_WoodCarrySpace",
        wood_capacity_full = "UI_SC_Expedition_WoodCargoFull",
        wood_capacity_reached = "UI_SC_Expedition_WoodCargoFull",
        wood_trunk_full = "UI_SC_Expedition_WoodCargoFull",
        wood_storage_pending = "UI_SC_Expedition_WoodStorageWaiting",
        cargo_pending = "UI_SC_Expedition_WoodCargoPending",
        wood_tool_broken = "UI_SC_Expedition_WoodAxeBroken",
        wood_axe_unavailable = "UI_SC_Expedition_WoodAxeBroken",
        wood_preparing_axe = "UI_SC_Expedition_WoodPreparingAxe",
        wood_preparing_axes = "UI_SC_Expedition_WoodPreparingAxe",
        wood_waiting_for_daylight = "UI_SC_Expedition_WoodWaitingDaylight",
        wood_night = "UI_SC_Expedition_WoodNightReturn",
        wood_unsafe = "UI_SC_Expedition_WoodUnsafeReturn",
        wood_injured = "UI_SC_Expedition_WoodUnsafeReturn",
        wood_worker_dead = "UI_SC_Expedition_WoodUnsafeReturn",
        wood_exhausted = "UI_SC_Expedition_WoodExhaustedReturn",
        wood_forest_empty = "UI_SC_Expedition_WoodForestEmpty",
        wood_forest_unloaded = "UI_SC_Expedition_WoodGroundUnloaded",
        forest_no_mature_trees = "UI_SC_Expedition_WoodForestEmpty",
        forest_unloaded = "UI_SC_Expedition_WoodGroundUnloaded",
        wood_logs_unreachable = "UI_SC_Expedition_WoodLogsUnreachable",
        wood_target_met = "UI_SC_Expedition_WoodTargetMet",
        wood_quota_met = "UI_SC_Expedition_WoodTargetMet",
        wood_quantity_met = "UI_SC_Expedition_WoodTargetMet",
        wood_storage_missing = "UI_SC_Expedition_WoodStorageMissing",
        wood_base_missing = "UI_SC_Expedition_WoodStorageMissing",
        wood_return_carry_capacity = "UI_SC_Expedition_WoodReturnCarryCapacity",
        wood_already_carrying_log = "UI_SC_Expedition_WoodAlreadyCarryingLog",
        wood_delivery_rest = "UI_SC_Expedition_WoodStaminaWaiting",
        tall_fence_exhausted = "UI_SC_Expedition_TallFenceExhausted",
        tall_fence_retry_wait = "UI_SC_Expedition_WoodRouteInterrupted",
        traversal_exited_without_destination = "UI_SC_Expedition_WoodRouteInterrupted",
        traversal_exited_without_progress = "UI_SC_Expedition_WoodRouteInterrupted",
        -- A recall is an order, not a failure: no retry wording.
        radio_return = "UI_SC_Expedition_ReturnRecalled",
        called_off_nearby = "UI_SC_Expedition_ReturnCalledOff",
        trap_line_camp_unavailable = "UI_SC_Expedition_TrapLineCampRequired",
        trap_line_camp_changed = "UI_SC_Expedition_TrapLineCampChanged",
        trap_line_area_loaded = "UI_SC_Expedition_TrapLineAreaLoaded",
        trap_line_too_close = "UI_SC_Expedition_TrapLineTooClose",
        trap_line_forest_required = "UI_SC_Expedition_TrapLineChooseForest",
        trap_line_road_preview_pending = "UI_SC_Expedition_TrapLineRoadPreviewPending",
        trap_line_too_far_from_road = "UI_SC_Expedition_TrapLineRoadAccess",
        trap_line_missing = "UI_SC_Expedition_TrapLineMissing",
        trap_line_delivery_pending = "UI_SC_Expedition_TrapLineDeliveryPending",
        trapper_storage_full_or_unavailable = "UI_SC_Expedition_TrapLineStorageWaiting",
        trap_line_knife_missing = "UI_SC_Expedition_TrapLineKnifeMissing",
        trap_line_bait_missing = "UI_SC_Expedition_TrapLineBaitMissing",
        trap_line_supplies_missing = "UI_SC_Expedition_TrapLineSuppliesMissing",
        trap_line_field_complete = "UI_SC_Expedition_TrapLineFieldComplete",
        trap_line_new_player_order = "UI_SC_Expedition_TrapLineOrderPaused",
        trap_line_cargo_recovered = "UI_SC_Expedition_TrapLineCargoRecovered",
    }
    if keys[reason] then return tr(keys[reason]) end
    if SC.UI and type(SC.UI.baseFailureReason) == "function" then
        local message = SC.UI.baseFailureReason(reason, knownOnly)
        if not knownOnly or message ~= reason then return message end
    end
    if not knownOnly then return tostring(reason or "") end
end

function Planner.departureFailure(reason, kind)
    local keys = {
        repeat_squad_changed = "UI_SC_Expedition_RepeatCrewChanged",
        squad_empty = "UI_SC_Expedition_NoMembers",
        squad_too_large = "UI_SC_Expedition_TooMany",
        expedition_requires_one_to_four_companions = "UI_SC_Expedition_TooMany",
        infection_restriction = "UI_SC_Expedition_MemberRestricted",
        place_no_longer_selectable = "UI_SC_Map_Reason_map_target_changed",
        fuel_insufficient = "UI_SC_Expedition_CarNeedsFuel",
        fuel_unreadable = "UI_SC_HomeTrip_FuelUnreadable",
        driver_needs_key = "UI_SC_HomeTrip_NeedsKey",
        driver_needs_key_from_player = "UI_SC_HomeTrip_NeedsKey",
        engine_unusable = "UI_SC_HomeTrip_EngineUnusable",
        wheel_unusable = "UI_SC_HomeTrip_WheelUnusable",
        too_few_seats = "UI_SC_HomeTrip_TooFewSeats",
        seat_unavailable = "UI_SC_HomeTrip_SeatUnavailable",
        car_has_other_occupants = "UI_SC_HomeTrip_CarOccupied",
        road_access_not_loaded = "UI_SC_HomeTrip_RoadAccess",
        road_access_unavailable = "UI_SC_HomeTrip_RoadAccess",
        road_access_too_far = "UI_SC_HomeTrip_RoadAccess",
        car_unavailable = "UI_SC_Expedition_NoUsableCar",
        car_moved = "UI_SC_Expedition_NoUsableCar",
        car_reserved = "UI_SC_Expedition_NoUsableCar",
        player_car = "UI_SC_Expedition_NoUsableCar",
        car_identity_unavailable = "UI_SC_Expedition_NoUsableCar",
        car_orientation_unavailable = "UI_SC_Expedition_NoUsableCar",
        parking_missing = "UI_SC_Expedition_NoUsableCar",
        car_moving = "UI_SC_Base_Reason_car_moving",
        parking_not_stationary = "UI_SC_Base_Reason_car_moving",
        parking_exit_blocked = "UI_SC_Base_Reason_parking_exit_blocked",
        door_inaccessible = "UI_SC_Base_Reason_door_inaccessible",
        road_access_blocked = "UI_SC_Base_Reason_road_access_blocked",
        road_access_vehicle_blocked = "UI_SC_Base_Reason_road_access_vehicle_blocked",
        parking_footprint_outside_area = "UI_SC_Base_Reason_parking_footprint_outside_area",
        squad_changed = "UI_SC_Map_ReviewChanged",
        leader_unavailable = "UI_SC_Map_Reason_leader_unavailable",
        destination_required = "UI_SC_Expedition_DestinationRequired",
        destination_changed = "UI_SC_Expedition_DestinationRequired",
        expedition_camp_required = "UI_SC_Expedition_RequiresCamp",
        return_delivery_queue_full = "UI_SC_Expedition_CampQueueFull",
        wood_delivery_queue_full = "UI_SC_Expedition_CampQueueFull",
        local_view_restore_bridge_unavailable = "UI_SC_View_BridgeUpdateRequired",
        local_view_restore_event_unavailable = "UI_SC_View_RenderUnavailable",
        review_required = "UI_SC_Expedition_PresetReviewRequired",
        preset_review_required = "UI_SC_Expedition_PresetReviewRequired",
        repeat_check_changed = "UI_SC_Expedition_RepeatCheckChanged",
        map_review_changed = "UI_SC_Map_ReviewChanged",
        expedition_launch_timed_out = "UI_SC_Expedition_LaunchTimedOut",
        expedition_unavailable = "UI_SC_Expedition_Unavailable",
        UI_SC_Expedition_Unavailable = "UI_SC_Expedition_Unavailable",
        UI_SC_Expedition_TrapLineCampRequired = "UI_SC_Expedition_TrapLineCampRequired",
        UI_SC_Expedition_TrapLineMissing = "UI_SC_Expedition_TrapLineMissing",
        UI_SC_Expedition_PresetTrapAlreadySet = "UI_SC_Expedition_PresetTrapAlreadySet",
        UI_SC_Expedition_PresetTrapLineChanged = "UI_SC_Expedition_PresetTrapLineChanged",
        UI_SC_Expedition_PresetReviewRequired = "UI_SC_Expedition_PresetReviewRequired",
    }
    local message
    if type(reason) == "table" then message = reason.gearMessage
    elseif reason == "expedition_member_unavailable" or reason == "team_unavailable" then
        message = tr("UI_SC_HomeTrip_MemberUnavailable", tr("UI_SC_Expedition_SquadMember"))
    elseif keys[reason] then message = tr(keys[reason])
    elseif type(reason) == "string" then
        if reason:match("^map_") and SC.ExpeditionMap then message = SC.ExpeditionMap.reason(reason, true) end
        message = message or woodReason(reason, true, kind)
    end
    if message then return tr("UI_SC_Expedition_CannotLeaveReason", message) end
    return tr("UI_SC_Expedition_CannotLeave")
end

function Planner.refreshForestPreview(detail)
    local draft = detail and detail.expeditionDraft
    local expedition = SC.Expedition
    if not draft or draft.repeatTripId and draft.review or Kinds.plannerPolicy(draft.kind).refreshMethod ~= "refreshForestPreview" or draft.woodPreviewComplete
        or not expedition or expedition.current()
        or type(expedition.previewWoodCollection) ~= "function" then return false end
    local records, teamReason = currentTeam(detail)
    local previous = tostring(draft.previewError) .. ":" .. tostring(draft.forestSite and draft.forestSite.id)
    local preview, reason
    if records then preview, reason = expedition.previewWoodCollection(records, woodOptions(draft))
    else reason = teamReason end
    draft.preview, draft.previewError = preview, reason
    draft.forestSite = preview and preview.site or nil
    draft.woodPreviewComplete = preview ~= nil or (reason ~= "forest_scan_pending" and reason ~= "wood_area_route_pending")
    return previous ~= tostring(reason) .. ":" .. tostring(draft.forestSite and draft.forestSite.id)
end

function Planner.refreshForagePreview(detail)
    local draft, expedition = detail and detail.expeditionDraft, SC.Expedition
    if not draft or Kinds.plannerPolicy(draft.kind).refreshMethod ~= "refreshForagePreview" or draft.foragePreviewComplete
        or draft.repeatTripId and draft.review or not expedition or expedition.current()
        or type(expedition.previewForage) ~= "function" then return false end
    local team, reason = currentTeam(detail)
    local previousReason, previousSite = draft.previewError, draft.forageSite
    local preview
    if team then
        local options = forageOptions(draft)
        options.refresh = draft.forageRefreshRequested
        draft.forageRefreshRequested = nil
        preview, reason = expedition.previewForage(team, options)
    end
    draft.preview, draft.previewError = preview, reason
    draft.forageSite = preview and preview.site or nil
    draft.foragePreviewComplete = preview ~= nil or (reason ~= "forest_scan_pending"
        and reason ~= "DATA_NOT_READY")
    return previousReason ~= reason or (previousSite and previousSite.id) ~= (draft.forageSite and draft.forageSite.id)
end

function Planner.refreshTrapLinePreview(detail)
    local draft = detail and detail.expeditionDraft
    local expedition = SC.Expedition
    if not draft or trapMode(draft) ~= "set" or draft.trapPreviewDone or not expedition
        or expedition.current() or not expedition.trapLineCandidates then return false end
    local now = SC.GameplayUtil.nowMs()
    if now < (draft.trapPreviewAt or 0) then return false end
    draft.trapPreviewAt = now + 150
    local choices, reason = expedition.trapLineCandidates(draft.leaderId)
    local changed = reason ~= draft.trapPreviewReason or choices ~= nil
    draft.trapChoices, draft.trapPreviewReason = choices, reason
    draft.trapPreviewDone = choices ~= nil or reason ~= "forest_scan_pending"
        and reason ~= "trap_line_camp_unavailable" and reason ~= "leader_unavailable"
    return changed
end

function Planner.refreshTrapDrivePreview(detail)
    local draft = detail and detail.expeditionDraft
    local expedition = SC.Expedition
    local mode = draft and trapMode(draft)
    if not mode or draft.trapTravelMode ~= "drive" or draft.trapDrivePreviewDone
        or mode == "set" and not draft.trapForestId or not expedition
        or not expedition.previewTrapLine or expedition.current() then return false end
    local now = SC.GameplayUtil.nowMs()
    if now < (draft.trapDrivePreviewAt or 0) then return false end
    draft.trapDrivePreviewAt = now + 150
    local records, reason = currentTeam(detail)
    local preview
    if records then
        preview, reason = expedition.previewTrapLine(records, mode,
            mode == "set" and draft.trapForestId or nil, trapOptions(draft))
    end
    local changed = preview ~= nil or reason ~= draft.previewError
    draft.preview, draft.previewError = preview, reason
    draft.trapDrivePreviewDone = preview ~= nil or (reason ~= "forest_scan_pending"
        and reason ~= "trap_line_camp_unavailable")
    return changed
end

local function fuelOptions(draft)
    local value=draft.fuelQuantity or "full"
    return {mapTarget=draft.mapTarget,turnHomeAfterHours=draft.hours,doctrine=draft.style,travelMode="drive",
        restockBaseDuty=draft.restockBaseDuty==true,parkingZoneId=draft.parkingZoneId,vehicleSqlId=draft.vehicleSqlId,
        request=value=="full" and {mode="full"} or value=="car" and {mode="car"} or {mode="count",quantity=tonumber(value)}}
end
function Planner.refreshFuelPreview(detail)
    local draft=detail and detail.expeditionDraft
    local expedition=SC.Expedition
    if not draft or draft.repeatTripId and draft.review or Kinds.plannerPolicy(draft.kind).refreshMethod ~= "refreshFuelPreview"
        or draft.fuelPreviewComplete or not expedition or expedition.current() then return false end
    local now=SC.GameplayUtil.nowMs()
    if draft.fuelPreviewAt and now<draft.fuelPreviewAt then return false end
    draft.fuelPreviewAt=now+100
    local records,why=currentTeam(detail)
    local before=tostring(draft.previewError)..":"..tostring(draft.fuelSite and draft.fuelSite.id)
    local preview,reason
    if records then preview,reason=expedition.previewFuelCollection(records,fuelOptions(draft)) else reason=why end
    draft.preview,draft.previewError,draft.fuelSite=preview,reason,preview and preview.site
    draft.fuelPreviewComplete=preview~=nil or reason~="fuel_station_scan_pending"
    return before~=tostring(reason)..":"..tostring(draft.fuelSite and draft.fuelSite.id)
end

local function optionLabel(option)
    if type(option.label) == "table" then
        return SC.AddonText and SC.AddonText.resolve(option.label, 48) or option.value
    end
    return option.label or tr(option.key)
end

local function selectedLabel(options, value)
    for _, option in ipairs(options) do
        if option.value == value then return optionLabel(option) end
    end
    return value
end

function Planner.searchCategoryLabel(category)
    for _, option in ipairs(CATEGORIES) do
        if option.value == category then return optionLabel(option) end
    end
end

local function fitQuantity(draft, options)
    local amount = options[1].value
    for _, option in ipairs(options) do
        if type(draft.quantity) ~= "number" or option.value > draft.quantity then break end
        amount = option.value
    end
    draft.quantity = amount
end

local function setSearchCategory(draft, category)
    local previous = draft.category
    draft.category = category
    if addedSearchCategory(previous) or addedSearchCategory(category) then
        fitQuantity(draft, searchQuantityOptions(category))
    end
end

local function setTripKind(draft, kind, previousKind)
    local tripType = Kinds.byPlanner(kind)
    local policy, previous = Kinds.plannerPolicy(kind), Kinds.plannerPolicy(previousKind)
    if policy.travel then
        if not previous.travel then draft.previousTravelMode = draft.travelMode end
        draft.travelMode = policy.travel
        draft[policy.quantityField] = draft[policy.quantityField] or policy.quantityDefault
    elseif previous.travel then
        draft.travelMode, draft.previousTravelMode = draft.previousTravelMode or "road", nil
    end
    if policy.quantityField == "quantity" and not policy.categoryField and addedSearchCategory(draft.category) then
        fitQuantity(draft, QUANTITIES)
    end
    draft.kind, draft.tripType = kind, tripType and tripType.id
end

local function onSelect(detail, combo)
    if campRequired() then
        detail:rebuild(false)
        return
    end
    local option = combo:getOptionData(combo.selected)
    if not option then return end
    local draft = detail.expeditionDraft
    local before = draft[combo.scField]
    if combo.scField == "category" then
        setSearchCategory(draft, option.value)
    else
        draft[combo.scField] = option.value
    end
    draft.trapDrivePreviewDone, draft.trapDrivePreviewAt = nil, nil
    draft.preview, draft.previewError = nil, nil
    draft.woodPreviewComplete, draft.forestSite = nil, nil
    draft.foragePreviewComplete, draft.forageSite = nil, nil
    draft.fuelPreviewComplete,draft.fuelSite=nil,nil
    if combo.scField == "kind" then
        setTripKind(draft, option.value, before)
        draft.presetTrapKind, draft.presetTrapContext, draft.presetTrapReview = nil, nil, nil
        if draft.mapTarget and draft.mapTarget.kind ~= draft.kind then
            if Kinds.plannerPolicy(draft.mapTarget.kind).sharedMapChoice
                and Kinds.plannerPolicy(draft.kind).sharedMapChoice then
                draft.mapTarget.kind = draft.kind
            else
                draft.mapTarget, draft.mapPlace = nil, nil
            end
        end
        draft.browsePlaces = false
    end
    local policy = Kinds.plannerPolicy(draft.kind)
    if policy.area and draft[policy.quantityField] == nil then
        draft[policy.quantityField] = policy.quantityDefault
    end
    if combo.scField == "group" then
        draft.leaderId = nil
        if draft.repeatTripId then
            if before ~= option.value then draft.repeatCrew = nil end
        else
            local preferred = SC.ExpeditionCar and SC.ExpeditionCar.preference(draft.group) or nil
            draft.parkingZoneId = preferred and preferred.zoneId or nil
            draft.vehicleSqlId = preferred and preferred.sqlId or nil
        end
    end
    if combo.scField == "parkingZoneId" then draft.vehicleSqlId = nil end
    if combo.scField == "placeId" then
        draft.mapTarget, draft.mapPlace, draft.repeatPlace, draft.repeatLabel = nil, nil, nil, nil
    end
    if (combo.scField == "parkingZoneId"
        or combo.scField == "vehicleSqlId") and SC.ExpeditionCar then
        SC.ExpeditionCar.setPreference(draft.group, draft.parkingZoneId,
            draft.vehicleSqlId)
    end
    if combo.scField == "group" or combo.scField == "leaderId"
        or combo.scField == "kind" then
        draft.trapChoices, draft.trapPreviewDone, draft.trapPreviewAt = nil, nil, nil
        draft.trapPreviewReason, draft.trapForestId = nil, nil
        draft.placesLoaded = false
        if not draft.mapTarget and (not draft.repeatTripId or combo.scField == "kind") then
            draft.placeId, draft.repeatPlace, draft.repeatLabel = nil, nil, nil
        end
        draft.placePage = 1
    end
    if combo.scField == "travelMode" then
        draft.placesLoaded = false
        draft.placePage = 1
    end
    draft.review = false
    detail:rebuild(true)
end

local function addSelector(detail, panel, y, titleKey, field, options, onChange, current)
    local metrics = detail.metrics or SC.UI.layoutMetrics()
    if not onChange then current = detail.expeditionDraft[field] end
    y = detail:addInformationLine(panel, y, "UI_SC_Info_Message", tr(titleKey))
    local width = math.max(100, panel:getWidth() - 28)
    local combo = ISComboBox:new(8, y, width,
        metrics.buttonHeight, detail, onChange or onSelect)
    combo:initialise()
    combo:instantiate()
    combo.scField = field
    for index, option in ipairs(options) do
        local label = optionLabel(option)
        combo:addOptionWithData(SC.UI.fitText(UIFont.Small, label,
            math.max(40, width - 28)), option, label)
        if option.value == current then
            combo.selected = index
        end
    end
    panel:addChild(combo)
    return y + metrics.buttonHeight + 7
end

local function addButton(detail, panel, y, key, action, tripId, x, width)
    local metrics = detail.metrics or SC.UI.layoutMetrics()
    width = width or math.max(100, panel:getWidth() - 28)
    local title = tr(key)
    local button = ISButton:new(x or 8, y, width,
        metrics.buttonHeight, SC.UI.fitText(UIFont.Small, title,
            math.max(40, width - 16)), detail, Planner.onButton)
    button:initialise()
    button.backgroundColor = { r = 0.12, g = 0.13, b = 0.12, a = 0.78 }
    button.scExpeditionAction = action
    button.scTripId = tripId
    button.tooltip = title
    panel:addChild(button)
    return y + metrics.buttonHeight + 7
end

local PRESET_ERRORS = {
    ["missing-preset"] = "UI_SC_Expedition_PresetMissing",
    ["invalid-name"] = "UI_SC_Expedition_PresetBadName",
    ["duplicate-name"] = "UI_SC_Expedition_PresetDuplicateName",
    ["limit"] = "UI_SC_Expedition_PresetLimit",
    ["invalid-settings"] = "UI_SC_Expedition_PresetSettingsInvalid",
    unavailable = "UI_SC_Expedition_PresetStorageUnavailable",
    damaged = "UI_SC_Expedition_PresetStorageDamaged",
    future = "UI_SC_Expedition_PresetStorageFuture",
    recovered = "UI_SC_Expedition_PresetStorageRecovered",
}

local function presetEditable(state)
    return state == "ok" or state == "missing" or state == "recovered"
end

local function onSelectPreset(detail, combo)
    local option = combo:getOptionData(combo.selected)
    detail.expeditionPresetName = option and option.value
    detail:rebuild(true)
end

local function buildPresets(detail, panel, y)
    local rows, state = presets.list()
    local selected = presets.find(detail.expeditionPresetName)
    y = detail:addSection(panel, y + 4, "UI_SC_Expedition_Presets")
    y = addButton(detail, panel, y, "UI_SC_Expedition_PresetsBack", "preset_back")
    if PRESET_ERRORS[state] then
        y = detail:addInformationLine(panel, y, "UI_SC_Info_Message", tr(PRESET_ERRORS[state]))
    end
    if #rows > 0 then
        local options = { { key = "UI_SC_Expedition_PresetChoose" } }
        for _, row in ipairs(rows) do
            local task = TRAP_TASKS[row.kind] and optionLabel(TRAP_TASKS[row.kind])
                or selectedLabel(TASKS, row.kind)
            options[#options + 1] = { value = row.name, label = row.name .. "  (" .. task .. ")" }
        end
        y = addSelector(detail, panel, y, "UI_SC_Expedition_PresetSelect", "presetName", options,
            onSelectPreset, selected and selected.name)
        if selected then y = addButton(detail, panel, y, "UI_SC_Expedition_PresetUse", "preset_use") end
    end
    if presetEditable(state) then
        y = addButton(detail, panel, y, "UI_SC_Expedition_PresetSave", "preset_save")
        if selected then
            y = addButton(detail, panel, y, "UI_SC_Expedition_PresetUpdate", "preset_update")
            y = addButton(detail, panel, y, "UI_SC_Expedition_PresetRename", "preset_rename")
            y = addButton(detail, panel, y, "UI_SC_Expedition_PresetDelete", "preset_delete")
        end
    end
    return y
end

local function idlePlanner()
    local expedition = SC.Expedition
    if not expedition or not expedition.current or expedition.current() then return false end
    local home = SC.HomeTrip
    return not (home and home.current and home.current())
end

local function applyPreset(detail, preset)
    local context
    if TRAP_TASKS[preset.kind] then
        local issue
        context, issue = presetTrapContext(preset.kind, activeTrapLine())
        if not context then return nil, issue end
    end
    local oldGroup = detail.expeditionDraft and detail.expeditionDraft.group
    local oldSquad = squadRows(detail, oldGroup)
    local draft = newDraft(detail, #oldSquad > 0 and #oldSquad <= 4 and oldGroup or nil)
    draft.presetLoaded = true
    draft.hours, draft.style, draft.restockBaseDuty = preset.hours, preset.style, preset.restockBaseDuty
    draft.fillPacks = preset.fillPacks == true
    setTripKind(draft, preset.kind, draft.kind)
    local policy = Kinds.plannerPolicy(preset.kind)
    if context then
        draft.trapTravelMode = preset.travel
        draft.presetTrapKind, draft.presetTrapContext = preset.kind, context
    elseif not policy.travel then
        draft.travelMode = preset.travel
    end
    if policy.categoryField then draft[policy.categoryField] = preset.category end
    if policy.quantityField then draft[policy.quantityField] = preset.quantity end
    -- The old map picker validates draft identity before it can update a plan.
    detail.expeditionDraft = draft
    return true
end

local function onPresetButton(detail, action)
    if not idlePlanner() or Planner.launchPending(detail) then return end
    if action == "presets" or action == "preset_back" then
        detail.expeditionPresetsOpen = action == "presets"
        detail:rebuild(false)
        return
    end
    if not detail.expeditionPresetsOpen then return end
    local draft = detail.expeditionDraft
    local selected = presets.find(detail.expeditionPresetName)
    if action == "preset_use" then
        local applied, issue
        if selected then applied, issue = applyPreset(detail, selected) end
        if applied then detail.expeditionPresetsOpen = false end
        feedback(detail, tr(applied and "UI_SC_Expedition_PresetApplied"
            or issue or PRESET_ERRORS["missing-preset"]), applied == true)
        detail:rebuild(not applied)
        return
    end

    local _, state = presets.list()
    if not presetEditable(state) then return end
    local operation = action:match("^preset_(.+)$")
    if operation ~= "save" and not selected then return end
    local owner = SC.UI.instance
    local function change(name)
        if not idlePlanner() or Planner.launchPending(detail) or campRequired()
            or detail.expeditionDraft ~= draft or not detail.expeditionPresetsOpen or detail.tab ~= "expeditions"
            or SC.UI.instance ~= owner then return end
        local ok, failure, chosen = presets.change(operation, name, draft, selected and selected.name)
        if ok then detail.expeditionPresetName = chosen end
        feedback(detail, tr(ok and (operation == "delete" and "UI_SC_Expedition_PresetDeleted"
            or "UI_SC_Expedition_PresetSaved") or PRESET_ERRORS[failure]
            or "UI_SC_Expedition_PresetWriteFailed"), ok == true)
        detail:rebuild(true)
    end
    if operation == "save" or operation == "rename" then
        local title = tr(operation == "save" and "UI_SC_Expedition_PresetSavePrompt"
            or "UI_SC_Expedition_PresetRenamePrompt")
        local modal = ISTextBox:new(0, 0, 340, 165, title,
            operation == "rename" and selected.name or "", nil, function(_, button)
                if button and button.internal == "OK" then
                    change(button.parent.entry:getText())
                end
            end, 0)
        modal:initialise()
        modal:setValidateFunction(nil, function(_, name) return presets.nameValid(name) end)
        modal:setValidateTooltipText(tr(PRESET_ERRORS["invalid-name"]))
        modal:addToUIManager()
    elseif operation == "update" or operation == "delete" then
        SC.UI.confirmBaseAction(tr(operation == "update" and "UI_SC_Expedition_PresetUpdateConfirm"
            or "UI_SC_Expedition_PresetDeleteConfirm", selected.name), change)
    end
end

local function addReviewActions(detail, panel, y, primaryKey, primaryAction)
    local gap = 7
    local width = panel:getWidth() - 28
    local editWidth = math.floor((width - gap) * 0.42)
    local primaryWidth = width - gap - editWidth
    local editKey = "UI_SC_Expedition_Edit"
    local editTitle, primaryTitle = tr(editKey), tr(primaryKey)
    if editWidth >= 70 and primaryWidth >= 70
        and SC.UI.fitText(UIFont.Small, editTitle, editWidth - 16) == editTitle
        and SC.UI.fitText(UIFont.Small, primaryTitle, primaryWidth - 16) == primaryTitle then
        addButton(detail, panel, y, editKey, "edit", nil, 8, editWidth)
        return addButton(detail, panel, y, primaryKey, primaryAction, nil, 8 + editWidth + gap, primaryWidth)
    end
    y = addButton(detail, panel, y, primaryKey, primaryAction)
    return addButton(detail, panel, y, editKey, "edit")
end

local function addCarChooser(detail, panel, y, draft)
    local areas = SC.ExpeditionCar and SC.ExpeditionCar.parkingAreas()
        or {}
    local areaOptions = { { value = nil,
        key = "UI_SC_Expedition_AnyParking" } }
    local selectedArea
    for _, area in ipairs(areas) do
        areaOptions[#areaOptions + 1] = { value = area.id,
            label = SC.UIFormat.baseZoneLabel(area, tr) }
        if area.id == draft.parkingZoneId then selectedArea = area end
    end
    if draft.parkingZoneId ~= nil and not selectedArea then
        areaOptions[#areaOptions + 1] = {
            value = draft.parkingZoneId,
            label = tr("UI_SC_Expedition_ParkingMissing"),
        }
    end
    y = addSelector(detail, panel, y, "UI_SC_Expedition_ParkingArea",
        "parkingZoneId", areaOptions)
    local cars = SC.ExpeditionCar and
        SC.ExpeditionCar.parkedCars(draft.parkingZoneId, true) or {}
    table.sort(cars, function(a, b)
        if a.name ~= b.name then return a.name < b.name end
        return a.sqlId < b.sqlId
    end)
    local carOptions = { { value = nil,
        key = "UI_SC_Expedition_AnyVehicle" } }
    local chosenPresent, chosenReason = false, nil
    for _, car in ipairs(cars) do
        local label
        if car.unavailableReason then
            label = tr("UI_SC_Expedition_CarBlockedOption", car.name, car.sqlId)
        elseif selectedArea then
            label = tr("UI_SC_Expedition_CarOptionInArea", car.name, car.sqlId, car.seats)
        else
            label = tr("UI_SC_Expedition_CarOption", car.name, car.sqlId, car.seats,
                SC.UIFormat.baseZoneLabel(car.zone, tr))
        end
        carOptions[#carOptions + 1] = { value = car.sqlId, label = label }
        if car.sqlId == draft.vehicleSqlId then
            chosenPresent, chosenReason = true, car.unavailableReason
        end
    end
    if draft.vehicleSqlId ~= nil and not chosenPresent then
        carOptions[#carOptions + 1] = { value = draft.vehicleSqlId,
            label = tr("UI_SC_Expedition_CarMissing",
                draft.vehicleSqlId) }
    end
    y = addSelector(detail, panel, y, "UI_SC_Expedition_Vehicle",
        "vehicleSqlId", carOptions)
    if chosenReason then
        y = detail:addInformationLine(panel, y, "UI_SC_Info_Message", woodReason(chosenReason))
    end
    y = addButton(detail, panel, y,
        "UI_SC_Expedition_RefreshCars", "refresh_cars")
    return y
end

currentTeam = function(detail)
    local draft = detail.expeditionDraft
    local player = type(getSpecificPlayer) == "function"
        and getSpecificPlayer(0) or nil
    local rows = squadRows(detail, draft.group)
    if draft.repeatTripId and SC.Registry and SC.Registry.records then
        rows = {}
        for _, record in ipairs(SC.Registry.records()) do
            local state = SC.Commands.describe(record.id, player)
            if state and state.recruited == true and state.group == draft.group then
                rows[#rows + 1] = record
            end
        end
    end
    if draft.repeatCrew then
        local present = {}
        for _, row in ipairs(rows) do present[row.id] = true end
        if #rows ~= #draft.repeatCrew then return nil, "repeat_squad_changed" end
        for _, id in ipairs(draft.repeatCrew) do
            if not present[id] then return nil, "repeat_squad_changed" end
        end
    end
    if #rows < 1 then return nil, "squad_empty" end
    if #rows > 4 then return nil, "squad_too_large" end
    local records = {}
    local leader
    for _, row in ipairs(rows) do
        local record = SC.Registry and SC.Registry.byId(row.id)
        local state = SC.Commands and SC.Commands.describe(row.id, player)
        if not record or not record.actor or not state
            or state.recruited ~= true or state.group ~= draft.group
            or state.alive == false or state.available == false then
            return nil, draft.repeatCrew and "repeat_squad_changed" or "squad_changed"
        end
        if row.id == draft.leaderId then leader = record
        else records[#records + 1] = record end
    end
    if not leader then return nil, "leader_unavailable" end
    if draft.repeatCrew then
        local byId, ordered = {}, {}
        for _, record in ipairs(records) do byId[record.id] = record end
        for _, id in ipairs(draft.repeatCrew) do
            if id ~= leader.id then ordered[#ordered + 1] = byId[id] end
        end
        records = ordered
    end
    table.insert(records, 1, leader)
    return records
end

local function gearMessage(reason, name, record)
    if reason == "fishing_rod_missing" then
        return tr("UI_SC_Expedition_FishingRodMissing", memberName(name, record))
    end
    if reason == "fishing_bait_missing" then
        return tr("UI_SC_Expedition_FishingBaitMissing", memberName(name, record))
    end
end

local function fishingPreparationMessage(view, mission)
    local keys = {
        fishing_preparing_rod = "UI_SC_Expedition_FishingPreparingRod",
        fishing_preparing_bait = "UI_SC_Expedition_FishingPreparingBait",
        fishing_rod_missing = "UI_SC_Expedition_FishingRodWaiting",
        fishing_bait_missing = "UI_SC_Expedition_FishingBaitWaiting",
    }
    local key = view and keys[view.preparation]
    if not key then return nil end
    return tr(key, memberName(view.preparationMemberId, mission and mission.leader))
end

function Planner.departurePreparationSignature(summary)
    if not summary then return "" end
    local parts = { tostring(summary.ready), tostring(summary.total) }
    for _, row in ipairs(summary.members or {}) do
        local assessment = row.assessment or {}
        parts[#parts + 1] = table.concat({ tostring(row.id), tostring(row.stage),
            tostring(row.reason), tostring(row.ready), tostring(row.retrying),
            tostring(assessment.carryWeight), tostring(assessment.carryCapacity),
            tostring(assessment.rawFree), tostring(assessment.cargoReady),
            tostring(assessment.cargoBagId), tostring(assessment.cargoBagName),
            tostring(assessment.itemName),
            tostring(assessment.cargoDeficit and assessment.cargoDeficit.raw),
            tostring(assessment.cargoDeficit and assessment.cargoDeficit.effective) }, ",")
        for _, bag in ipairs(assessment.bags or {}) do
            parts[#parts + 1] = table.concat({ tostring(bag.id), tostring(bag.name),
                tostring(bag.weight), tostring(bag.capacity), tostring(bag.free) }, ",")
        end
        for _, warning in ipairs(assessment.warnings or {}) do parts[#parts + 1] = tostring(warning) end
        for _, category in ipairs({ "food", "water", "medicine" }) do
            local supply = assessment.supplies and assessment.supplies[category] or {}
            parts[#parts + 1] = tostring(supply.carried) .. "/" .. tostring(supply.required)
        end
    end
    return table.concat(parts, ";")
end

function Planner.buildDeparturePreparation(detail, panel, y, summary)
    if not summary then return y end
    y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
        tr("UI_SC_Expedition_PreparationProgress", summary.ready or 0, summary.total or 0))
    local blocked = false
    for _, row in ipairs(summary.members or {}) do
        local keys = { gear = "Gear", assessing = "Packing", packing = "Packing", pack = "Packing",
            repack = "Packing", stash = "Stashing", staging = "Stashing", stashing = "Stashing",
            supplies = "Supplies", topup = "Supplies", bag = "Bag", wear = "Bag", unwear = "Bag",
            ready = "Ready", blocked = "Blocked" }
        local key = keys[row.stage] or "Packing"
        local reasons = { loadout_seeking_tool = "ToolSearch", loadout_tool_missing = "ToolMissing",
            loadout_seeking_bag = "BagSearch", loadout_seeking_food = "FoodSearch",
            loadout_seeking_water = "WaterSearch", loadout_seeking_medicine = "MedicineSearch",
            loadout_inventory_pending = "InventoryWaiting", storage_route_pending = "StorageRoute",
            loadout_capacity_unavailable = "CapacityUnknown", loadout_move_limit = "MoveLimit",
            loadout_transfer_changed = "TransferChanged", loadout_action_cancelled = "ActionCancelled" }
        if row.stage == "blocked" then
            blocked = true
            local reason = tostring(row.reason or "")
            if string.find(reason, "storage", 1, true) then key = "StorageWaiting"
            elseif string.find(reason, "capacity", 1, true) or string.find(reason, "cargo", 1, true) then key = "CargoWaiting"
            elseif string.find(reason, "tool", 1, true) or string.find(reason, "axe", 1, true) then key = "Gear"
            elseif string.find(reason, "inventory_pending", 1, true) then key = "InventoryWaiting"
            elseif string.find(reason, "camp_changed", 1, true) then key = "CampChanged"
            elseif string.find(reason, "scan_limit", 1, true) then key = "InventoryLimit"
            elseif string.find(reason, "unsafe", 1, true) then key = "SafetyWaiting" end
        end
        key = reasons[row.reason] or key
        y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
            tr("UI_SC_Expedition_PreparationMember", memberName(row), tr("UI_SC_Expedition_Preparation" .. key)))
        local assessment = row.assessment or {}
        if readableName(assessment.itemName) then
            y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                tr("UI_SC_Expedition_PreparationItem", readableName(assessment.itemName)))
        end
        if type(assessment.carryWeight) == "number" and type(assessment.carryCapacity) == "number"
            and type(assessment.rawFree) == "number" then
            y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                tr("UI_SC_Expedition_PreparationCarry", string.format("%.1f", assessment.carryWeight),
                    string.format("%.1f", assessment.carryCapacity), string.format("%.1f", assessment.rawFree)))
        end
        if type(assessment.bags) == "table" then
            local count = 0
            for _, bag in ipairs(assessment.bags) do if bag.id ~= "inventory" then count = count + 1 end end
            y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                tr("UI_SC_Expedition_PreparationBags", count))
            for _, bag in ipairs(assessment.bags) do
                if bag.id ~= "inventory" and type(bag.weight) == "number" and type(bag.capacity) == "number" then
                    y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                        tr("UI_SC_Expedition_PreparationBagLoad", readableName(bag.name)
                            or tr("UI_SC_Expedition_PreparationBagName"), string.format("%.1f", bag.weight),
                            string.format("%.1f", bag.capacity)))
                end
            end
        end
        if assessment.cargoBagId then
            y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                tr("UI_SC_Expedition_PreparationCargoBag", assessment.cargoBagId == "inventory"
                    and tr("UI_SC_Expedition_PreparationRootInventory")
                    or readableName(assessment.cargoBagName) or tr("UI_SC_Expedition_PreparationBagName")))
        end
        for _, category in ipairs({ "food", "water", "medicine" }) do
            local supply = assessment.supplies and assessment.supplies[category]
            if supply and type(supply.carried) == "number" and type(supply.required) == "number"
                and supply.carried < supply.required then
                local labels = { food = "Food", water = "Water", medicine = "Medicine" }
                y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                    tr("UI_SC_Expedition_PreparationStock" .. labels[category], supply.carried, supply.required))
            end
        end
        local deficit = assessment.cargoDeficit
        if type(deficit) == "table" and ((tonumber(deficit.raw) or 0) > 0 or (tonumber(deficit.effective) or 0) > 0) then
            y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                tr("UI_SC_Expedition_PreparationDeficit", string.format("%.1f", tonumber(deficit.raw) or 0),
                    string.format("%.1f", tonumber(deficit.effective) or 0)))
        end
        local warnings = { loadout_storage_unavailable = "Storage", loadout_storage_unreachable = "StorageRoute",
            loadout_stashing_deferred = "StashingDeferred",
            loadout_supplies_deferred = "SuppliesDeferred",
            loadout_food_shortage = "Food",
            loadout_water_shortage = "Water", loadout_medicine_shortage = "Medicine",
            loadout_reduced_cargo_room = "Cargo" }
        for _, warning in ipairs(assessment.warnings or {}) do
            if warnings[warning] then
                y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                    tr("UI_SC_Expedition_PreparationWarning" .. warnings[warning]))
            end
        end
    end
    if blocked then
        y = detail:addInformationLine(panel, y, "UI_SC_Info_Message", tr("UI_SC_Expedition_PreparationRetryWait"))
        y = addButton(detail, panel, y, "UI_SC_Expedition_PreparationRetry", "retry_preparation", summary.tripId)
    end
    return y
end

local function mapContext(detail)
    local draft=detail.expeditionDraft
    local ctx=SC.ExpeditionTargets.context(draft.leaderId,draft.travelMode)
    ctx.records=currentTeam(detail)
    return ctx
end

local specializedOptions = { wood = woodOptions, fuel = fuelOptions, forage = forageOptions }

local function tripOptions(draft)
    local tripType = draftType(draft)
    local policy = tripType and tripType.plannerUI or Kinds.plannerPolicy(draft.kind)
    local build = specializedOptions[policy.options]
    if build then return build(draft) end
    return { mapTarget = draft.mapTarget, turnHomeAfterHours = draft.hours, doctrine = draft.style,
        travelMode = draft.travelMode, restockBaseDuty = draft.restockBaseDuty == true,
        parkingZoneId = draft.parkingZoneId, vehicleSqlId = draft.vehicleSqlId,
        request = policy.quantityField and
            { category = tripType.category or draft.category, quantity = draft[policy.quantityField],
                fillPacks = Kinds.plannerAllowsPackFill(draft.kind) and not addedSearchCategory(draft.category)
                    and draft.fillPacks == true or nil } or nil }
end

local function previewPlace(team, place, draft)
    local expedition = SC.Expedition
    local tripType = draftType(draft)
    local policy = tripType and tripType.plannerUI or Kinds.plannerPolicy(draft.kind)
    local places = policy.places
    if draft.travelMode == "drive" then
        return expedition.previewDrive(team, place, places ~= nil and places.water == true,
            draft.parkingZoneId, draft.vehicleSqlId)
    end
    local preview = places and expedition[places.preview] or expedition.previewAtPlace
    return preview(team[1], place, draft.travelMode)
end

function Planner.reviewRepeat(detail, team, teamIssue)
    local draft, expedition = detail.expeditionDraft, SC.Expedition
    local options, reason, preview = tripOptions(draft), teamIssue
    local policy = Kinds.plannerPolicy(draft.kind)
    draft.review, draft.preview, draft.repeatReadiness, draft.reviewFingerprint = true, nil, nil, nil
    if team then
        if draft.mapTarget then
            local fresh
            fresh, reason = SC.ExpeditionTargets.validate(draft.mapTarget, mapContext(detail))
            draft.mapPlace = fresh and fresh.place or nil
            if fresh and fresh.kind == draftMapKind(draft) then
                preview, reason = expedition.previewMapTarget(team, fresh, options)
                draft.reviewFingerprint = SC.ExpeditionTargets.reviewFingerprint(draft.mapTarget, options, team)
            else
                reason = reason or "map_target_changed"
            end
        elseif policy.previewMethod then
            preview, reason = expedition[policy.previewMethod](team, options)
            draft[policy.site] = preview and preview.site
        elseif draft.placeId then
            draft.repeatPlace, reason = expedition.resolvePlace(team[1], draft.placeId, draft.kind)
            if draft.repeatPlace then preview, reason = previewPlace(team, draft.repeatPlace, draft) end
        else
            reason = "destination_required"
        end
    end
    if preview then
        draft.repeatReadiness = expedition.repeatReadiness(team, draft.kind, preview)
        local parts = { tostring(preview.carSqlId), tostring(preview.site and preview.site.id) }
        for _, row in ipairs(draft.repeatReadiness) do
            parts[#parts + 1] = tostring(row.name) .. ":" .. tostring(row.reason)
        end
        draft.repeatFingerprint = table.concat(parts, "|")
    end
    draft.preview, draft.previewError = preview, reason
    return preview ~= nil, reason
end

function Planner.repeatDraft(plan)
    local request, target = plan.request, plan.target
    local tripType = Kinds.byPlanner(plan.kind)
    local policy = Kinds.plannerPolicy(plan.kind)
    local draft = { kind = plan.kind, tripType = tripType and tripType.id, group = plan.group, leaderId = plan.leaderId,
        style = plan.doctrine, hours = plan.hours, travelMode = plan.travelMode,
        restockBaseDuty = plan.restock, parkingZoneId = plan.parkingZoneId, vehicleSqlId = plan.vehicleSqlId,
        repeatTripId = plan.tripId, repeatCrew = plan.crew, repeatLabel = plan.label,
        mapTarget = target, placeId = target and target.id or plan.placeId,
        category = "food", quantity = 4,
        places = {}, placePage = 1, browsePlaces = plan.intent == "place", review = true }
    if policy.categoryField then
        draft[policy.categoryField] = request[policy.requestCategoryField] or draft[policy.categoryField]
    end
    draft.fillPacks = Kinds.plannerAllowsPackFill(plan.kind) and request.fillPacks == true
    if policy.quantityField then
        if policy.quantityField == "quantity" then draft.quantity = request.quantity or draft.quantity
        else draft[policy.quantityField] = request.quantity or request.mode end
    end
    return draft
end

function Planner.applyMapTarget(detail,target,review,travelMode)
    local draft=detail.expeditionDraft
    if not draft or campRequired() then return false end
    local tripType = Kinds.byMap(target.kind)
    local kind = tripType and tripType.plannerKinds[1] or target.kind
    if kind ~= draft.kind then
        draft.presetTrapKind, draft.presetTrapContext, draft.presetTrapReview = nil, nil, nil
    end
    setTripKind(draft, kind, draft.kind)
    if travelMode then draft.travelMode=travelMode end
    draft.browsePlaces=false
    draft.mapTarget=SC.ExpeditionTargets.copy(target)
    draft.repeatPlace,draft.repeatLabel=nil,nil
    draft.placeId=target.id
    draft.review,draft.preview,draft.previewError=false,nil,nil
    draft.woodPreviewComplete,draft.forestSite=nil,nil
    draft.foragePreviewComplete,draft.forageSite=nil,nil
    draft.fuelPreviewComplete,draft.fuelSite=nil,nil
    draft.mapPlace=nil
    local fresh,reason=SC.ExpeditionTargets.validate(target,mapContext(detail))
    draft.mapPlace=fresh and fresh.place or nil
    if not fresh then feedback(detail,SC.ExpeditionMap.reason(reason),false) end
    if review and currentTeam(detail) then Planner.onButton(detail,{scExpeditionAction="review"})
    else detail:rebuild(true) end
    return true
end

function Planner.planRevisit(map, note)
    local expedition = SC.Expedition
    if not expedition or campRequired() then return false, "expedition_camp_required" end
    local root = SC.UI.instance
    local previous = root and root.detail and root.detail.expeditionDraft
    if expedition.current() or root and root.detail and Planner.launchPending(root.detail) then
        return false, "expedition_active"
    end
    local revisit, kind = note.revisit, note.task
    if not SC.ExpeditionNotesUI.hasRevisit(note) then
        return false, "map_notes_revisit_changed"
    end
    local policy = Kinds.plannerPolicy(kind)
    local mode = policy.travel or revisit.travelMode or previous and previous.travelMode or "road"
    local target, forestId
    if TRAP_TASKS[kind] then
        local line = SC.BaseLife and SC.BaseLife.trapLine and SC.BaseLife.trapLine()
        if line and #line.sites > 0 and line.id == (revisit.trapTargetId or revisit.id) then
            kind = Kinds.plannerTrapTask(line)
        elseif Kinds.plannerTrapMode(kind) == "set" and (not line or #line.sites == 0) and revisit.trapForestId then
            forestId = revisit.trapForestId
        else
            return false, "map_notes_revisit_changed"
        end
    else
        local record = previous and previous.leaderId and SC.Registry
            and SC.Registry.byId(previous.leaderId)
        local actor = record and record.actor or root and root.selectedRow and root.selectedRow.actor
            or getSpecificPlayer(0)
        local mapData = SCBridge and SCBridge.loadedWorldMap and map.javaObject
            and SCBridge.loadedWorldMap(map.javaObject) or nil
        local targets = SC.ExpeditionTargets
        if mapData then targets.mapData = mapData end
        local context = targets.context(actor, mode, mapData)
        local reason
        local expected = revisit.placeId or revisit.siteId or revisit.id
        if policy.area and revisit.minX and revisit.minY and revisit.maxX and revisit.maxY then
            target, reason = targets.resolveWoodArea({x1 = revisit.minX, y1 = revisit.minY,
                x2 = revisit.maxX, y2 = revisit.maxY, z = 0}, context)
        else
            local x, y = revisit.x, revisit.y
            if not x and type(expected) == "string" then
                local x1, y1, x2, y2 = expected:match("^(%d+):(%d+):(%d+):(%d+)$")
                if x1 then x, y = math.floor((tonumber(x1) + tonumber(x2)) / 2),
                    math.floor((tonumber(y1) + tonumber(y2)) / 2) end
            end
            target, reason = targets.resolveAtPoint(kind,
                {x = x or note.at.x, y = y or note.at.y, z = 0}, context, expected)
        end
        if not target then return false, reason end
        if expected and target.id ~= expected then return false, "map_notes_revisit_changed" end
    end
    local closed, reason = SC.CompanionMap.closeWorldMap(map)
    if not closed then return false, reason end
    local window = SC.UI.open("expeditions")
    local detail = window and window.detail
    if not detail or not detail.expeditionDraft then return false, "leader_unavailable" end
    local draft = detail.expeditionDraft
    draft.repeatTripId, draft.repeatCrew, draft.repeatLabel, draft.repeatPlace = nil, nil, nil, nil
    draft.repeatReadiness, draft.repeatFingerprint = nil, nil
    draft.preview, draft.previewError, draft.review = nil, nil, false
    if target then
        local category = note.facts and note.facts.searchCategory
        if policy.categoryField == "category" then
            for _, option in ipairs(CATEGORIES) do
                if option.value == category then
                    setSearchCategory(draft, category)
                    break
                end
            end
        end
        return Planner.applyMapTarget(detail, target, false, mode)
    end
    setTripKind(draft, kind, draft.kind)
    draft.trapTravelMode = mode == "drive" and "drive" or "straight"
    draft.mapTarget, draft.mapPlace, draft.placeId = nil, nil, nil
    draft.trapForestId = forestId
    draft.trapChoices, draft.trapPreviewDone, draft.trapPreviewAt = nil, nil, nil
    draft.trapDrivePreviewDone, draft.trapDrivePreviewAt = nil, nil
    detail:rebuild(true)
    return true
end

local function dispatchPlan(detail)
    local draft = detail.expeditionDraft
    local tripType = draftType(draft)
    local policy = tripType and tripType.plannerUI or Kinds.plannerPolicy(draft.kind)
    if draft.presetLoaded and (not draft.review or not draft.preview or trapMode(draft)) then
        return false, "preset_review_required"
    end
    if not draft.repeatTripId and not policy.automaticAction and not selectedPlace(draft) then
        return false, "destination_changed"
    end
    local expedition = SC.Expedition
    if not expedition or type(expedition.startAtPlace) ~= "function"
        or SCSplitScreenProbe == nil then
        return false, "local_view_unavailable"
    end
    if expedition.current() then return false, "expedition_already_active" end
    local records, reason = currentTeam(detail)
    if not records then return false, reason end
    if draft.repeatTripId then
        if not draft.review or not draft.preview then return false, "review_required" end
        local former = draft.repeatFingerprint
        local ready, issue = Planner.reviewRepeat(detail, records)
        if not ready then return false, issue end
        if former ~= draft.repeatFingerprint then return false, "repeat_check_changed" end
    end
    if draft.mapTarget then
        local options=tripOptions(draft)
        if not draft.review or draft.reviewFingerprint~=SC.ExpeditionTargets.reviewFingerprint(draft.mapTarget,options,records) then
            return false,"map_review_changed"
        end
        local target,why=SC.ExpeditionTargets.validate(draft.mapTarget,mapContext(detail))
        if not target or target.kind~=draftMapKind(draft) then return false,why or "map_target_changed" end
        draft.mapPlace=target.place
    end
    local options = tripOptions(draft)
    local place = selectedPlace(draft)
    options.repeatSelection = { group = draft.group, placeId = draft.placeId, label = place and place.label }
    if policy.start then
        local start = expedition[policy.start]
        if policy.startUnavailable and type(start) ~= "function" then return false, policy.startUnavailable end
        if policy.expectedSite then
            local site = draft[policy.site]
            options.expectedSiteId = site and site.id
        end
        local called, accepted, failure = pcall(start, records, options)
        if called and accepted == true then return true, woodReason(failure) end
        return false, called and failure or nil
    end
    local ok, accepted, result, memberName
    if policy.places and policy.places.start then
        ok, accepted, result, memberName = pcall(expedition[policy.places.start], records, draft.placeId, options)
    else
        ok, accepted, result, memberName = pcall(expedition.startAtPlace, records, draft.placeId, draft.kind, options)
    end
    if not ok or accepted ~= true then
        local gear = ok and gearMessage(result, memberName, records[1])
        return false, gear and { gearMessage = gear } or ok and result or nil
    end
    return true
end

local function dispatchTrapLine(detail)
    local draft = detail.expeditionDraft
    local mode = trapMode(draft)
    if not mode then return false, "expedition_unavailable" end
    if draft.presetTrapKind then
        local context, issue = presetTrapContext(draft.presetTrapKind, activeTrapLine())
        if not context or context ~= draft.presetTrapReview then
            clearTrapReview(draft)
            return false, issue or "UI_SC_Expedition_PresetTrapLineChanged"
        end
    end
    local records, reason = currentTeam(detail)
    if not records then return false, reason end
    if not draft.review or not draft.preview then
        return false, draft.previewError or "trap_line_road_preview_pending"
    end
    local options = trapOptions(draft)
    if options.travelMode == "drive" then options.vehicleSqlId = draft.preview.carSqlId end
    return SC.Expedition.startTrapLine(records, mode,
        mode == "set" and draft.trapForestId or nil, options)
end

local function finishTrapLine(detail, accepted, reason)
    local draft = detail.expeditionDraft
    if accepted ~= true then
        draft.preview, draft.previewError = nil, reason
        draft.trapDrivePreviewDone, draft.trapDrivePreviewAt = nil, nil
    else
        draft.review = false
    end
    feedback(detail, accepted and tr("UI_SC_Expedition_TrapLineStarted")
        or Planner.departureFailure(reason), accepted == true)
    detail:rebuild(accepted ~= true)
end

local function finishDispatch(detail, ok, reason)
    local draft = detail.expeditionDraft
    local preparation
    if ok then
        local expedition = SC.Expedition
        local mission = expedition.current()
        local scout = mission and mission.scout
        local resources = scout and Kinds.workOf(scout, "wood")
        local pending = scout and scout.fishingPreparation
        -- The accepted plan is known even when the leader is out of sight.
        -- Ordinary active status still uses only the observed description.
        if pending then
            preparation = fishingPreparationMessage({
                preparation = pending.reason,
                preparationMemberId = mission.leader and mission.leader.id,
            }, mission)
        elseif resources and resources.preparation then
            preparation = woodReason(resources.preparationReason or "wood_preparing_axes")
        elseif mission and mission.scout and mission.scout.departurePreparation then
            preparation = tr("UI_SC_Expedition_PreparationProgress", 0, #mission.scout.departurePreparation.members)
        end
    end
    feedback(detail, ok and (preparation or tr("UI_SC_Expedition_Departed"))
        or Planner.departureFailure(reason), ok)
    if ok then
        draft.review, draft.repeatTripId, draft.repeatCrew = false, nil, nil
    end
    detail:rebuild(false)
end

local function reviewPlan(detail)
    local draft = detail.expeditionDraft
    local policy = Kinds.plannerPolicy(draft.kind)
    local team, reason = currentTeam(detail)
    if draft.repeatTripId then
        Planner.reviewRepeat(detail, team, reason)
    elseif trapMode(draft) then
        local mode = trapMode(draft)
        local preview
        if team then
            preview, reason = SC.Expedition.previewTrapLine(team, mode,
                mode == "set" and draft.trapForestId or nil, trapOptions(draft))
        end
        draft.preview, draft.previewError = preview, reason
    elseif draft.mapTarget then
        if not team then return false, Planner.departureFailure(reason) end
        local fresh,why=SC.ExpeditionTargets.validate(draft.mapTarget,mapContext(detail))
        if not fresh or fresh.kind~=draftMapKind(draft) then
            draft.review = false
            return false, Planner.departureFailure(why or "map_target_changed")
        end
        draft.mapPlace=fresh.place
        local options=tripOptions(draft)
        draft.preview,draft.previewError=SC.Expedition.previewMapTarget(team,fresh,options)
        draft.forestSite=draft.preview and draft.preview.site or nil
        draft.reviewFingerprint=SC.ExpeditionTargets.reviewFingerprint(draft.mapTarget,options,team)
    elseif policy.refreshMethod and team then
        if policy.resetReviewScan then draft[policy.previewFlag] = nil end
        Planner[policy.refreshMethod](detail)
    elseif not team or not selectedPlace(draft) then
        local places = policy.places
        local missing = places and ((draft.placesTotal or 0) == 0 and places.empty or places.missing)
        if not team then return false, Planner.departureFailure(reason) end
        return false, tr("UI_SC_Expedition_CannotLeaveReason",
            tr(missing or "UI_SC_Expedition_DestinationRequired"))
    else
        draft.preview, draft.previewError = previewPlace(team, selectedPlace(draft), draft)
    end
    draft.review = true
    return true
end

local function finishReview(detail, accepted, reason)
    if not accepted then feedback(detail, reason, false) end
    detail:rebuild(not accepted)
end

local activeLaunch
local PREPARATION_TASK = "expedition-planner"

local function preparationNowMs()
    local activeNowMs = SC.GameplayUtil and SC.GameplayUtil.activeNowMs
    if type(activeNowMs) == "function" then return activeNowMs() end
end

function Planner.launchPending(detail)
    return activeLaunch ~= nil and activeLaunch.detail == detail
end

function Planner.cancelLaunch(detail)
    if not activeLaunch or detail and activeLaunch.detail ~= detail then return end
    local launch = activeLaunch
    activeLaunch = nil
    SC.Scheduler.unregister(PREPARATION_TASK)
    SC.ExpeditionRoute.cancelLaunchPreparation(launch.preparation)
end

function Planner.pulseLaunch(_, budgetMs)
    local launch = activeLaunch
    if not launch then return end
    local detail, route = launch.detail, SC.ExpeditionRoute
    local root = detail.root
    if detail.expeditionDraft ~= launch.draft or detail.tab ~= "expeditions"
        or launch.owner ~= SC.UI.instance
        or root and (root.collapsed or root.isVisible and not root:isVisible()) then
        Planner.cancelLaunch(detail)
        return
    end
    if campRequired() then
        Planner.cancelLaunch(detail)
        launch.finish(detail, false, launch.review and tr("UI_SC_Expedition_RequiresCamp")
            or "expedition_camp_required")
        return
    end
    local now = preparationNowMs()
    -- A click before the first world tick has no active time yet.
    launch.activeStartedAt = launch.activeStartedAt or now
    if now and now - launch.activeStartedAt > 12000 then
        Planner.cancelLaunch(detail)
        launch.finish(detail, false, launch.review and tr("UI_SC_Expedition_LaunchTimedOut")
            or "expedition_launch_timed_out")
        return
    end
    if budgetMs and budgetMs < 1 then return true, nil, true end
    local advanced, ready, reason = pcall(route.advanceLaunchPreparation, launch.preparation, budgetMs)
    if advanced and not ready then return true, nil, true end
    if not advanced or reason then
        Planner.cancelLaunch(detail)
        launch.finish(detail, false, launch.review
            and Planner.departureFailure(advanced and reason, launch.draft and launch.draft.kind)
            or advanced and reason or nil)
        return
    end

    -- Repeat re-review changes preview fields even while the route is pending.
    -- Keep the displayed draft until the public dispatch reaches a result.
    local working = {}
    for key, value in pairs(launch.draft) do working[key] = value end
    detail.expeditionDraft = working
    local called, accepted, result = pcall(route.withPreparation, launch.preparation, launch.dispatch, detail)
    detail.expeditionDraft = launch.draft
    if called and launch.preparation.pending then return true, nil, true end
    Planner.cancelLaunch(detail)
    detail.expeditionDraft = working
    launch.finish(detail, called and accepted == true, called and result
        or not called and launch.review and Planner.departureFailure() or nil)
end

local function beginLaunch(detail, dispatch, finish, review)
    if activeLaunch then return end
    local route = SC.ExpeditionRoute
    if not route then
        finish(detail, dispatch(detail))
        return
    end
    if not route.newLaunchPreparation or not (SC.Scheduler and SC.Scheduler.register) then
        if route.withQueryReuse then finish(detail, route.withQueryReuse(dispatch, detail))
        else finish(detail, dispatch(detail)) end
        return
    end
    activeLaunch = {
        detail = detail, draft = detail.expeditionDraft, owner = SC.UI.instance,
        dispatch = dispatch, finish = finish, review = review,
        preparation = route.newLaunchPreparation(),
        activeStartedAt = preparationNowMs(),
    }
    local scheduled = SC.Scheduler.register(PREPARATION_TASK, 16, 60, Planner.pulseLaunch,
        { initialDelayMs = 1, maxDelayMs = 160, fixedInterval = true, continuations = true })
    if not scheduled then
        Planner.cancelLaunch(detail)
        finish(detail, false, review and tr("UI_SC_Expedition_Unavailable") or "expedition_unavailable")
        return
    end
    detail:rebuild(false)
end

local reportedMissingDraft = {}
local function discardMissingDraft(detail)
    local draft = detail.expeditionDraft
    local policy = draft and Kinds.plannerPolicy(draft.kind)
    local field = policy and policy.categoryField
    local category = field and draft[field]
    if not SC.SupplyCategories.isMissingAddon(category) then return false end
    Planner.cancelLaunch(detail)
    detail.expeditionDraft = nil
    if not reportedMissingDraft[category] then
        reportedMissingDraft[category] = true
        print("[LivingFellows/expedition] Dropped draft for missing Search category " .. category)
    end
    return true
end

function Planner.onButton(detail, button)
    if discardMissingDraft(detail) then
        detail:rebuild(false)
        return
    end
    local draft = detail.expeditionDraft
    local policy = draft and Kinds.plannerPolicy(draft.kind)
    local action = button.scExpeditionAction
    local automatic = Kinds.plannerAutomaticAction(action)
    if action == "cancel_launch" then
        Planner.cancelLaunch(detail)
        detail:rebuild(false)
        return
    end
    if action == "view_map_notes" then
        local row = SC.ExpeditionNotes and SC.ExpeditionNotes.firstForTrip(button.scTripId)
        if row and SC.ExpeditionNotesUI then
            local okay, reason = SC.ExpeditionNotesUI.open(row.id)
            if not okay then feedback(detail, SC.ExpeditionMap.reason(reason), false) end
        end
        return
    end
    if campRequired() and action ~= "retry_delivery" and action ~= "retry_preparation"
        and action ~= "retry_force_entry" then
        local message = (action == "launch" or action == "start_trap_line")
            and Planner.departureFailure("expedition_camp_required") or tr("UI_SC_Expedition_RequiresCamp")
        feedback(detail, message, false)
        detail:rebuild(false)
        return
    end
    if action == "presets" or type(action) == "string" and action:match("^preset_") then
        return onPresetButton(detail, action)
    end
    if draft and (action == "start_trap_line" or action == "review") and draft.presetTrapKind then
        local context, issue = presetTrapContext(draft.presetTrapKind, activeTrapLine())
        if not context or action == "start_trap_line" and context ~= draft.presetTrapReview then
            local reason = issue or (draft.review and "UI_SC_Expedition_PresetTrapLineChanged"
                or "UI_SC_Expedition_PresetReviewRequired")
            clearTrapReview(draft)
            feedback(detail, action == "start_trap_line" and Planner.departureFailure(reason)
                or tr(reason), false)
            detail:rebuild(true)
            return
        end
        if action == "review" then draft.presetTrapContext, draft.presetTrapReview = context, context end
    end
    if action == "start_trap_line" then
        beginLaunch(detail, dispatchTrapLine, finishTrapLine)
        return
    elseif action == "repeat" then
        local expedition = SC.Expedition
        local debrief = not expedition.current() and expedition.lastDebrief and expedition.lastDebrief(true)
        local plan = debrief and debrief.repeatPlan
        if not plan or plan.tripId ~= button.scTripId then return end
        draft = Planner.repeatDraft(plan)
        detail.expeditionDraft = draft
        local team, reason = currentTeam(detail)
        Planner.reviewRepeat(detail, team, reason)
        detail:rebuild(false)
        return
    elseif action == "use_current_squad" and draft.repeatTripId then
        draft.repeatCrew = nil
        local members = squadRows(detail, draft.group)
        local hasLeader = false
        for _, row in ipairs(members) do if row.id == draft.leaderId then hasLeader = true break end end
        if not hasLeader then draft.leaderId = members[1] and members[1].id end
        local team, reason = currentTeam(detail)
        Planner.reviewRepeat(detail, team, reason)
    elseif action == "choose_map" then
        local owner=detail.root
        local opened,reason=SC.ExpeditionMap.begin(owner,draft,function() return mapContext(detail) end,
            function(target) Planner.applyMapTarget(detail,target,false) end,nil,
            function() return SC.UI.instance==owner and detail.expeditionDraft==draft end)
        if not opened then feedback(detail,SC.ExpeditionMap.reason(reason),false) end
        return
    elseif action == "browse_places" then
        draft.browsePlaces=true
        draft.placesLoaded=false
        draft.review=false
    elseif automatic then
        draft.mapTarget, draft.mapPlace = nil, nil
        draft[automatic.previewFlag], draft[automatic.site] = nil, nil
        draft.review = false
    elseif action == "refresh" and policy and policy.refreshMethod then
        if policy.resetReviewScan then
            local records = currentTeam(detail)
            if records then SC.FuelStations.candidates(records[1].actor, true) end
        end
        draft[policy.previewFlag], draft[policy.site] = nil, nil
        if policy.refreshStyle then draft.forageRefreshRequested = true end
        if not policy.resetReviewScan and not policy.refreshStyle then Planner[policy.refreshMethod](detail) end
        draft.review = false
        if policy.refreshStyle then Planner[policy.refreshMethod](detail) end
    elseif action == "toggle_reports" then
        draft.showReports=not draft.showReports
    elseif action == "retry_delivery" then
        local called, accepted, why = pcall(SC.Expedition.retryDelivery, button.scTripId)
        feedback(detail, called and accepted == true and tr("UI_SC_Expedition_DeliveryRetryQueued")
            or woodReason(why or accepted), called and accepted == true)
    elseif action == "retry_preparation" then
        local called, accepted = pcall(SC.Expedition.retryDeparturePreparation, button.scTripId)
        feedback(detail, tr(called and accepted == true and "UI_SC_Expedition_PreparationRetryQueued"
            or "UI_SC_Expedition_PreparationBlocked"), called and accepted == true)
    elseif action == "retry_force_entry" then
        local called, accepted, why = pcall(SC.Expedition.retryForceEntry, button.scTripId)
        feedback(detail, tr(called and accepted == true and "UI_SC_State_force_open_queued"
            or "UI_SC_State_" .. tostring(why or "force_open_failed")), called and accepted == true)
    elseif action == "refresh_cars" then
        draft.woodPreviewComplete, draft.foragePreviewComplete = nil, nil
        if trapMode(draft) then
            draft.preview, draft.previewError = nil, nil
            draft.trapDrivePreviewDone, draft.trapDrivePreviewAt = nil, nil
        end
        draft.review = false
    elseif action == "refresh" or action == "next_places"
        or action == "previous_places" then
        if action == "next_places" then
            draft.placePage = math.min(128, (draft.placePage or 1) + 1)
        elseif action == "previous_places" then
            draft.placePage = math.max(1, (draft.placePage or 1) - 1)
        end
        local placesPolicy = policy and policy.places
        local candidates = placesPolicy and SC.Expedition[placesPolicy.candidate] or SC.Expedition.placeCandidates
        -- Paging reuses the last shoreline scan; only Refresh asks for a new one.
        local places, reason, total = candidates(
            draft.leaderId, draft.placePage or 1, action == "refresh")
        if places and #places == 0 and (draft.placePage or 1) > 1 then
            draft.placePage = draft.placePage - 1
            places, reason, total = candidates(
                draft.leaderId, draft.placePage)
        end
        draft.places = places or {}
        draft.placesTotal = total or 0
        draft.placeError = places and nil or reason
        if not draft.repeatTripId and not selectedPlace(draft) then draft.placeId = nil end
        draft.review = false
    elseif action == "review" then
        beginLaunch(detail, reviewPlan, finishReview, true)
        return
    elseif action == "edit" then
        draft.review = false
    elseif action == "launch" then
        beginLaunch(detail, dispatchPlan, finishDispatch)
        return
    end
    detail:rebuild(action ~= "review" and action ~= "edit" and action ~= "launch")
end

local function forageDeliveryText(report)
    return tr("UI_SC_Expedition_ForageDeliveryCounts", report.collected or 0,
        report.broughtBack or 0, report.stored or 0, report.pending or 0)
end

local function woodDeliveryText(report)
    return tr("UI_SC_Expedition_WoodDeliveryCounts", report.collected or 0,
        report.carried or 0, report.stored or 0, report.pending or 0)
end

local function generalDeliveryText(report)
    return tr("UI_SC_Expedition_DeliveryCounts", report.requested,
        report.collected, report.broughtBack, report.stored, report.pending)
end

local deliveryHeaders = {}

function deliveryHeaders.trap(detail, panel, y, report)
    local status = report.trapLinePending and "UI_SC_Expedition_TrapLineDeliveryPending"
        or report.trapLineReason == "trap_line_cargo_recovered" and "UI_SC_Expedition_TrapLineCargoRecovered"
        or report.trapLineReason and "UI_SC_Expedition_TrapLineDeliveryStopped"
        or "UI_SC_Expedition_TrapLinePhase_delivered"
    y = detail:addInformationLine(panel, y, "UI_SC_Info_Message", tr(status))
    if report.trapLineReason and report.trapLineReason ~= "trap_line_cargo_recovered" then
        y = detail:addInformationLine(panel, y, "UI_SC_Info_Message", woodReason(report.trapLineReason))
    end
    if report.trapLinePending then
        y = addButton(detail, panel, y, "UI_SC_Expedition_TrapLineRetryDelivery", "retry_delivery", report.tripId)
    end
    return y
end

function deliveryHeaders.forage(detail, panel, y, report)
    y = detail:addInformationLine(panel, y, "UI_SC_Info_Message", forageDeliveryText(report))
    return y
end

function deliveryHeaders.scout(detail, panel, y, report)
    y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
        tr(report.deliveryPending and "UI_SC_Expedition_ScoutRestockPending"
            or "UI_SC_Expedition_ScoutRestockComplete"))
    return y
end

function deliveryHeaders.fuel(detail, panel, y, report)
    y=detail:addInformationLine(panel,y,"UI_SC_Info_Message",tr("UI_SC_Expedition_FuelProgress",
        report.filled or 0,report.requested or report.cans or 0,string.format("%.1f",report.carFuelAdded or 0),
        string.format("%.1f",report.carriedLitres or 0),string.format("%.1f",report.storedLitres or 0)))
    y=detail:addInformationLine(panel,y,"UI_SC_Info_Message",tr("UI_SC_Expedition_FuelAccounting",
        string.format("%.1f",report.collected or 0),string.format("%.1f",report.generatorFuelUsed or 0)))
    if report.warning then y=detail:addInformationLine(panel,y,"UI_SC_Info_Message",SC.ExpeditionFuel.reason(report.warning)) end
    if report.deliveryPending then
        y=addButton(detail,panel,y,"UI_SC_Expedition_WoodRetryDelivery","retry_delivery",report.tripId)
    end
    return y
end

function deliveryHeaders.wood(detail, panel, y, report)
    y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
        woodDeliveryText(report))
    if report.toolsPending then
        y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
            tr("UI_SC_Expedition_WoodToolsPending"))
    end
    if report.deliveryPending or (report.pending or 0) > 0 then
        y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
            tr(report.woodStaminaWaiting and "UI_SC_Expedition_WoodStaminaWaiting"
                or (tonumber(report.retryRemainingMs) or 0) > 0
                and "UI_SC_Expedition_WoodStorageWaiting"
                or "UI_SC_Expedition_WoodDeliveryPending"))
        y = addButton(detail, panel, y, "UI_SC_Expedition_WoodRetryDelivery",
            "retry_delivery", report.tripId)
    end
    return y
end

local deliveryItemLabels = {
    wood = function() return tr("UI_SC_Expedition_WoodLog") end,
    fuel = function(row) return tr("UI_SC_Expedition_FuelCan", string.format("%.1f", row.amount or 0)) end,
}

local function addDeliveryItems(detail, panel, y, report)
    local policy = Kinds.deliveryPresentation(report.kind)
    local header = deliveryHeaders[policy.header or (report.version == 2 and "wood")]
    if header then y = header(detail, panel, y, report)
    else y = detail:addInformationLine(panel, y, "UI_SC_Info_Message", generalDeliveryText(report)) end
    if (report.trunkPending or 0) > 0 then
        y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
            tr("UI_SC_Expedition_TrunkDeliveryCount", report.trunkPending))
    end
    if (report.trunkUnverified or 0) > 0 then
        y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
            tr("UI_SC_Expedition_TrunkLastSeen", report.trunkUnverified))
    end
    local maximum = policy.limit or (report.version == 2 and 8) or 16
    local itemLabel = deliveryItemLabels[policy.item]
    local overflowShown = false
    for index, row in ipairs(report.items) do
        if index > maximum then
            y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                tr(policy.more or "UI_SC_Expedition_WoodMoreLogs", #report.items - maximum))
            -- A full pack can have more receipts than the debrief displays.
            if not overflowShown then
                for remaining = index, #report.items do
                    local hidden = report.items[remaining]
                    if not hidden.stored and not hidden.released and hidden.reason == "camp_overflow_full" then
                        y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                            tr("UI_SC_HomeTrip_CargoOverflowFull"))
                        break
                    end
                end
            end
            break
        end
        local full = not row.stored and not row.released and row.reason == "camp_overflow_full"
        if full then overflowShown = true end
        y = detail:addInformationLine(panel, y,
            "UI_SC_Info_Message", tr("UI_SC_Expedition_DeliveryItem",
                itemLabel and itemLabel(row) or row.itemType,
                memberName(row.finderName, row.finderId),
                row.carrierKind == "trunk"
                    and (row.carrierName == "Car trunk"
                        and tr("UI_SC_Expedition_TrunkOnly")
                        or tr("UI_SC_Expedition_TrunkCarrier",
                            memberName(row.carrierName, row.carrierId)))
                    or memberName(row.carrierName, row.carrierId),
                row.stored and tr("UI_SC_Expedition_Stored")
                    or row.released and row.destination and tr("UI_SC_Base_Zone_" .. row.destination.kind)
                    or full and tr("UI_SC_HomeTrip_CargoOverflowFull")
                    or row.reason and (policy.resourceReasons and woodReason(row.reason)
                        or SC.UI.baseFailureReason(row.reason))
                    or tr("UI_SC_Expedition_Pending")))
    end
    for _, member in ipairs(report.members) do
        for category, amount in pairs(member.shortages) do
            y = detail:addInformationLine(panel, y,
                "UI_SC_Info_Message", tr(
                    "UI_SC_Expedition_RestockShortage",
                    memberName(member.name, member.id), category, amount))
        end
    end
    return y
end

function Planner._buildActiveDelivery(detail, panel, y, report)
    local policy = Kinds.deliveryPresentation(report.kind)
    if policy.compact == "complete" then return addDeliveryItems(detail, panel, y, report) end
    local text = (policy.compact == "wood" or report.version == 2) and woodDeliveryText(report)
        or policy.compact == "forage" and forageDeliveryText(report)
        or generalDeliveryText(report)
    return detail:addInformationLine(panel, y, "UI_SC_Info_Message", text)
end

local function addReturnReports(detail, panel, y, expedition)
    local debrief = expedition and expedition.lastDebrief
        and expedition.lastDebrief(true) or nil
    local tripType = Kinds.fromPlan(debrief)
    local isHome = tripType and not tripType.deliversToCamp
    if debrief and not isHome then
        y = detail:addSection(panel, y + 4, "UI_SC_Expedition_Debrief")
        if debrief.returnCamp then
            y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                tr("UI_SC_Expedition_CrewAtCamp", returnCampName(debrief.returnCamp)))
        end
    end
    if tripType and tripType.plannerUI and tripType.plannerUI.bycatch then
        local bycatch = debrief.fishingBycatch or {}
        local pulled, kept = bycatch.pulled or 0, bycatch.kept or 0
        y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
            tr("UI_SC_Expedition_FishingBycatch", pulled, kept, pulled - kept))
    end
    if debrief and debrief.forage then
        local forage = debrief.forage
        y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
            tr("UI_SC_Expedition_ForageDebrief", forage.site and forage.site.label or "?",
                selectedLabel(FORAGE_FOCUS, forage.focus or "anything")))
        y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
            tr("UI_SC_Expedition_ForageDiscarded", forage.discarded or 0))
        local counts, types = {}, {}
        for _, row in ipairs(debrief.acquisitions or {}) do
            local kind = row.itemType
            if kind and not counts[kind] then types[#types + 1] = kind end
            if kind then counts[kind] = (counts[kind] or 0) + 1 end
        end
        table.sort(types)
        for _, kind in ipairs(types) do
            local name = type(getItemNameFromFullType) == "function" and getItemNameFromFullType(kind) or kind
            y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                tr("UI_SC_Expedition_ForageFind", name, counts[kind]))
        end
        if debrief.endReason then
            y = detail:addInformationLine(panel, y, "UI_SC_Info_Message", woodReason(debrief.endReason))
        end
    end
    if debrief and debrief.trapLine then
        y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
            tr("UI_SC_Expedition_TrapLineDebrief", #debrief.trapLine.sites))
        if debrief.endReason then
            y = detail:addInformationLine(panel, y, "UI_SC_Info_Message", woodReason(debrief.endReason))
        end
    end
    if debrief and debrief.endReason == "site_entry_blocked" then
        y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
            tr("UI_SC_Expedition_SiteEntryBlocked"))
    end
    if debrief and Kinds.deliveryPresentation(debrief.kind).resourceReasons and debrief.endReason then
        y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
            woodReason(debrief.endReason))
    end
    if debrief and debrief.carFailure then
        y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
            tr("UI_SC_Expedition_CarFailure", SC.UI.baseFailureReason(debrief.carFailure.reason)))
    end
    local latest = debrief and not isHome and debrief.integration
    if latest and SC.ExpeditionIntegration
        and (not Kinds.deliveryPresentation(latest.kind).restockOnly or latest.restock == true) then
        local summary = SC.ExpeditionIntegration.summary(latest)
        if summary then
            y = addDeliveryItems(detail, panel, y, summary)
        end
    end
    if debrief and debrief.abandonedCarAt then
        y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
            tr("UI_SC_Expedition_CarAbandoned",
                math.floor(debrief.abandonedCarAt.x),
                math.floor(debrief.abandonedCarAt.y)))
    end
    local notesTripId = debrief and debrief.notesTripId
    if notesTripId and SC.ExpeditionNotes and SC.ExpeditionNotes.firstForTrip(notesTripId) then
        y = addButton(detail, panel, y, "UI_SC_MapNotes_View", "view_map_notes", notesTripId)
    end
    if debrief and debrief.repeatPlan and not expedition.current() and not campRequired() then
        y = addButton(detail, panel, y, "UI_SC_Expedition_Repeat", "repeat", debrief.repeatPlan.tripId)
    end
    local older
    for _, report in ipairs(expedition and expedition.pendingDeliveryReports
            and expedition.pendingDeliveryReports() or {}) do
        local homeTripId = isHome and debrief.integration and debrief.integration.tripId
        if report.summary and report.tripId ~= homeTripId and (not latest
            or report.tripId ~= latest.tripId) then
            if not older then
                y = detail:addSection(panel, y + 4,
                    "UI_SC_Expedition_OlderPendingDeliveries")
                older = true
            end
            y = addDeliveryItems(detail, panel, y, report.summary)
        end
    end
    return y
end

local settingOptions = {
    category = CATEGORIES, forageFocus = FORAGE_FOCUS, quantity = QUANTITIES,
    woodQuantity = WOOD_QUANTITIES, fuelQuantity = FUEL_QUANTITIES,
}

local function buildTripSettings(detail, panel, y, draft)
    y = detail:addSection(panel, y + 4, "UI_SC_Expedition_TripSettings")
    local policy = Kinds.plannerPolicy(draft.kind)
    local settings = policy.settings
    if settings then
        for _, selector in ipairs(settings) do
            local options = policy.categoryField == "category" and selector.field == "quantity"
                and searchQuantityOptions(draft.category) or settingOptions[selector.field]
            y = addSelector(detail, panel, y, selector.key, selector.field, options)
        end
    end
    if Kinds.plannerAllowsPackFill(draft.kind) and not addedSearchCategory(draft.category) then
        y = addSelector(detail, panel, y, "UI_SC_Expedition_FillPacks", "fillPacks", {
            { value = false, key = "UI_SC_Expedition_No" },
            { value = true, key = "UI_SC_Expedition_Yes" },
        })
        if draft.fillPacks then
            y = detail:addInformationLine(panel, y, "UI_SC_Info_Message", tr("UI_SC_Expedition_FillPacksHelp"))
        end
    end
    y = addSelector(detail, panel, y, "UI_SC_Expedition_TurnHome",
        "hours", TIMES)
    y = addSelector(detail, panel, y, "UI_SC_Expedition_Combat",
        "style", STYLES)
    y = addSelector(detail, panel, y,
        "UI_SC_Expedition_RestockBaseDuty", "restockBaseDuty", {
            { value = false, key = "UI_SC_Expedition_No" },
            { value = true, key = "UI_SC_Expedition_Yes" },
        })
    return y
end

function Planner.buildTrapLine(detail, panel, y, draft, line)
    draft.trapTravelMode = draft.trapTravelMode or "straight"
    y = addSelector(detail, panel, y, "UI_SC_Expedition_Travel", "trapTravelMode", TRAP_TRAVEL)
    local drive = draft.trapTravelMode == "drive"
    if drive then y = addCarChooser(detail, panel, y, draft) end
    y = detail:addSection(panel, y + 4, "UI_SC_Expedition_Destination")
    local destinationReady
    if trapMode(draft) == "check" and line then
        y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
            tr("UI_SC_Expedition_TrapLineDestination", line.anchor.x, line.anchor.y, #line.sites))
        destinationReady = true
    else
        local places = { { key = "UI_SC_Expedition_TrapLineChooseForest" } }
        for _, site in ipairs(draft.trapChoices or {}) do
            places[#places + 1] = { value = site.id,
                label = tr("UI_SC_Expedition_TrapLineForestOption", site.label, site.distance) }
            if draft.trapForestId == site.id then destinationReady = true end
        end
        if #places > 1 then
            y = addSelector(detail, panel, y, "UI_SC_Expedition_Destination", "trapForestId", places)
        elseif draft.trapPreviewReason then
            y = detail:addInformationLine(panel, y, "UI_SC_Info_Message", woodReason(draft.trapPreviewReason))
        end
    end
    if drive and destinationReady then
        Planner.refreshTrapDrivePreview(detail)
        if not draft.preview then
            local reason = draft.previewError
            local checking = not reason or reason == "forest_scan_pending" or reason == "DATA_NOT_READY"
                or reason == "trap_line_road_preview_pending"
            y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                checking and woodReason(reason == "forest_scan_pending" and reason
                    or "trap_line_road_preview_pending") or Planner.departureFailure(reason))
            destinationReady = false
        end
    end
    y = buildTripSettings(detail, panel, y, draft)
    if destinationReady then
        y = addButton(detail, panel, y + 4, "UI_SC_Expedition_Review", "review")
    end
    return y
end

local function buildListedDestinations(detail, panel, y, draft)
    local policy = Kinds.plannerPolicy(draft.kind).places or Kinds.plannerPolicy(nil).places
    local places = { { key = policy.select } }
    local selectedListed = false
    for _, place in ipairs(draft.places) do
        local suffix = place.street and (" - " .. place.street) or ""
        places[#places + 1] = { value = place.id,
            label = place.label .. suffix .. " (" .. tostring(place.distance or "?") .. " meters)" }
        if place.id == draft.placeId then selectedListed = true end
    end
    if draft.repeatTripId and draft.placeId and not selectedListed then
        local place = selectedPlace(draft)
        places[#places + 1] = { value = draft.placeId,
            label = place and place.label or tr("UI_SC_Expedition_RepeatDestinationMissing", draft.repeatLabel or "?") }
    end
    y = addSelector(detail, panel, y, policy.title, "placeId", places)
    local first = (#draft.places > 0) and ((draft.placePage or 1) - 1) * 32 + 1 or 0
    local last = first > 0 and first + #draft.places - 1 or 0
    if (draft.placesTotal or 0) > 0 then
        y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
            tr(policy.page, first, last, draft.placesTotal))
    end
    if policy.empty and (draft.placesTotal or 0) == 0 and not draft.placeError then
        y = detail:addInformationLine(panel, y, "UI_SC_Info_Message", tr(policy.empty))
    end
    if (draft.placePage or 1) > 1 then
        y = addButton(detail, panel, y, "UI_SC_Expedition_PreviousPlaces",
            "previous_places")
    end
    if last < (draft.placesTotal or 0) then
        y = addButton(detail, panel, y, "UI_SC_Expedition_NextPlaces",
            "next_places")
    end
    if draft.placeError then
        y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
            woodReason(draft.placeError))
    elseif selectedPlace(draft)
        and selectedPlace(draft).knowledge == "map_metadata_unconfirmed" then
        y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
            tr("UI_SC_Expedition_MapUnconfirmed"))
    elseif selectedPlace(draft)
        and selectedPlace(draft).knowledge == "map_water_unconfirmed" then
        y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
            tr("UI_SC_Expedition_FishingShoreUnconfirmed"))
    end
    y = addButton(detail, panel, y, policy.refresh, "refresh")
    return y
end

local function buildDestination(detail, panel, y, draft)
    y = detail:addSection(panel, y + 4, "UI_SC_Expedition_Destination")
    local policy = Kinds.plannerPolicy(draft.kind)
    if policy.scanningKey then
        local site = draft[policy.site]
        local status = site and site.label
            or draft[policy.previewFlag] and woodReason(draft.previewError, nil, draft.kind)
            or tr(policy.scanningKey)
        y = detail:addInformationLine(panel, y, "UI_SC_Info_Message", status)
        return addButton(detail, panel, y, policy.refreshKey, "refresh")
    end
    if SC.ExpeditionMap then
        if draft.mapTarget then
            local distance=SC.ExpeditionTargets.distance(draft.mapTarget.anchor,mapContext(detail))
            y=detail:addInformationLine(panel,y,"UI_SC_Info_Message",
                tr("UI_SC_Map_Selected",draft.mapTarget.label,distance and math.ceil(distance) or "?"))
        end
        if draft.mapTarget and draft.mapTarget.version==2 then
            local b=draft.mapTarget.workBounds
            y=detail:addInformationLine(panel,y,"UI_SC_Info_Message",tr("UI_SC_Map_WoodDimensions",b.x2-b.x1+1,b.y2-b.y1+1))
            y=detail:addInformationLine(panel,y,"UI_SC_Info_Message",tr("UI_SC_Map_WoodTreesHint"))
        end
        y = addButton(detail, panel, y, policy.mapChoose or "UI_SC_Map_Choose", "choose_map")
        if draft.mapTarget and policy.automaticAction then
            y = addButton(detail, panel, y, policy.automaticKey, policy.automaticAction)
        elseif policy.places and not draft.browsePlaces then
            y = addButton(detail, panel, y, "UI_SC_Map_Browse", "browse_places")
        end
    end
    if draft.browsePlaces then
        y = buildListedDestinations(detail, panel, y, draft)
    elseif not draft.mapTarget and policy.automaticAction then
        local site = draft.forestSite or draft.fuelSite
        if site or draft.previewError then
            y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                site and site.label or woodReason(draft.previewError, nil, draft.kind))
        end
        y = addButton(detail, panel, y, policy.refreshKey, "refresh")
    end
    return y
end

local reviewCopy = {}

local function reviewLine(detail, panel, y, key, ...)
    return detail:addInformationLine(panel, y, "UI_SC_Info_Message", tr(key, ...))
end

function reviewCopy.trapReview(detail, panel, y)
    return reviewLine(detail, panel, y, "UI_SC_Expedition_TrapLinePlan")
end

function reviewCopy.fuelReview(detail, panel, y)
    y = reviewLine(detail, panel, y, "UI_SC_Expedition_FuelPlan")
    return reviewLine(detail, panel, y, "UI_SC_Expedition_FuelGeneratorPlan")
end

function reviewCopy.woodReview(detail, panel, y, draft)
    if draft.woodQuantity == "full" then
        y = reviewLine(detail, panel, y, "UI_SC_Expedition_WoodFullPlan")
    else
        y = reviewLine(detail, panel, y, "UI_SC_Expedition_WoodCountPlan", tonumber(draft.woodQuantity) or 12)
    end
    return reviewLine(detail, panel, y, "UI_SC_Expedition_WoodEquipmentPlan")
end

function reviewCopy.forageReview(detail, panel, y, draft)
    return reviewLine(detail, panel, y, "UI_SC_Expedition_ForagePlan",
        selectedLabel(FORAGE_FOCUS, draft.forageFocus or "anything"))
end

function reviewCopy.fishReview(detail, panel, y, draft)
    y = reviewLine(detail, panel, y, "UI_SC_Expedition_FishRequest", draft.quantity)
    return reviewLine(detail, panel, y, "UI_SC_Expedition_FishingPreparationPlan")
end

function reviewCopy.searchReview(detail, panel, y, draft)
    y = reviewLine(detail, panel, y, "UI_SC_Expedition_SearchRequest",
        selectedLabel(CATEGORIES, draft.category), draft.quantity)
    if draft.fillPacks and not addedSearchCategory(draft.category) then
        y = reviewLine(detail, panel, y, "UI_SC_Expedition_FillPacksHelp")
    end
    return y
end

function Planner._buildTypeReview(policy, detail, panel, y, draft)
    if policy.review then return policy.review(reviewCopy, detail, panel, y, draft) end
    return y
end

function Planner.build(detail, panel)
    detail.expeditionZoomSlider = nil
    local initialY = 7
    if SC.UIHomeTrip then
        local active
        initialY, active = SC.UIHomeTrip.buildCard(detail, panel, initialY, "expeditions")
        if active then
            detail.expeditionPresetsOpen = false
            return initialY
        end
    end
    discardMissingDraft(detail)
    local draft = detail.expeditionDraft
    if not draft then
        draft = newDraft(detail)
        detail.expeditionDraft = draft
        local preferred = SC.ExpeditionCar and
            SC.ExpeditionCar.preference(draft.group) or nil
        draft.parkingZoneId = preferred and preferred.zoneId or nil
        draft.vehicleSqlId = preferred and preferred.sqlId or nil
    end
    local y = detail:addSection(panel, initialY, "UI_SC_Tab_Expeditions")
    local expedition = SC.Expedition
    if expedition and expedition.current and expedition.current() then
        detail.expeditionPresetsOpen = false
        local mission = expedition.current()
        local view = expedition.describeForPlayer(getSpecificPlayer(0))
        local viewPolicy = SC.ExpeditionKinds.plannerPolicy(view and view.kind)
        local leaderName = memberName(view and view.leaderName, mission.leader)
        y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
            tr("UI_SC_Expedition_Active", leaderName))
        if SC.RadioOrdersUI then y = SC.RadioOrdersUI.addCardButton(panel, y, "expedition") end
        if view and view.plannedSite then
            y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                tr("UI_SC_Expedition_PlannedDestination", view.plannedSite))
        end
        if view and view.trapLineStatus then
            local line = view.trapLineStatus
            y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                tr(line.source == "radio" and "UI_SC_Expedition_TrapLineRadioProgress"
                    or "UI_SC_Expedition_TrapLineProgress",
                    tr("UI_SC_Expedition_TrapLinePhase_" .. line.phase), line.sites,
                    line.at and string.format("%.1f", line.at) or ""))
            if line.reason then
                y = detail:addInformationLine(panel, y, "UI_SC_Info_Message", woodReason(line.reason))
            end
        end
        if mission.scout and mission.scout.forceEntry then
            local force = mission.scout.forceEntry
            y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                SC.UI.stateText(force.reason or "force_open_working"))
            if force.failed then
                y = addButton(detail, panel, y, "UI_SC_Action_RetryForceOpen", "retry_force_entry", mission.radioSession)
            end
        end
        if view and view.fuelProgress then
            local progress=view.fuelProgress
            y=detail:addInformationLine(panel,y,"UI_SC_Info_Message",tr("UI_SC_Expedition_FuelProgress",
                progress.filled,progress.requested or progress.cans,string.format("%.1f",progress.carFuelAdded),
                string.format("%.1f",progress.carriedLitres),string.format("%.1f",progress.storedLitres)))
            y=detail:addInformationLine(panel,y,"UI_SC_Info_Message",SC.ExpeditionFuel.reason(progress.reason)
                or tr("UI_SC_Expedition_FuelWorking"))
            if progress.warning then y=detail:addInformationLine(panel,y,"UI_SC_Info_Message",SC.ExpeditionFuel.reason(progress.warning)) end
            if mission.scout.fuel.preparation then
                y=addButton(detail,panel,y,"UI_SC_Expedition_PreparationRetry","retry_preparation",mission.radioSession)
            end
        end
        if view and view.vehicleState and not view.departurePreparation then
            local state = observedPhaseText(view.vehicleState)
            if state then
                y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                    tr("UI_SC_Expedition_CarState", state))
            end
        end
        local boarding = view and view.boarding
        if boarding then
            y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                tr(boarding.partial and "UI_SC_Expedition_BoardingVisible"
                    or "UI_SC_Expedition_BoardingCount", boarding.seated, boarding.total))
            if boarding.name then
                local reasonKeys = {
                    boarding_zombies_nearby = "UI_SC_Expedition_BoardingThreat",
                    waiting_for_driver_unlock = "UI_SC_Expedition_BoardingLock",
                    waiting_for_door_clearance = "UI_SC_Expedition_BoardingClearance",
                    walking_to_door = "UI_SC_Expedition_BoardingApproach",
                    path_searching = "UI_SC_Expedition_BoardingApproach",
                    path_following = "UI_SC_Expedition_BoardingApproach",
                }
                local key = reasonKeys[boarding.reason]
                local reason = key and tr(key) or tostring(boarding.reason):gsub("_", " ")
                y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                    tr("UI_SC_Expedition_BoardingMember", boarding.name, reason))
            end
        end
        if view and view.vehicleIssue then
            y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                tr("UI_SC_Expedition_CarIssue", woodReason(view.vehicleIssue)))
        end
        if carRecoveryText(view and view.vehicleRecoveryRemainingSeconds) then
            y = detail:addInformationLine(panel, y, "UI_SC_Info_Message", function()
                if expedition.current() ~= mission then return "" end
                local observed = expedition.describeForPlayer(getSpecificPlayer(0))
                return carRecoveryText(observed and observed.vehicleRecoveryRemainingSeconds) or ""
            end)
        end
        if view and view.supplyProgress and not viewPolicy.ownSupplyProgress then
            local progress = view.supplyProgress
            y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                tr(progress.source == "radio"
                    and "UI_SC_Expedition_RadioProgress"
                    or progress.partial
                    and "UI_SC_Expedition_VisibleProgressPartial"
                    or "UI_SC_Expedition_VisibleProgress",
                    progress.collected, progress.requested,
                    progress.at and string.format("%.1f", progress.at) or ""))
        end
        if view and view.delivery then
            y = Planner._buildActiveDelivery(detail, panel, y, view.delivery)
        end
        if view and view.forageStatus then
            local status = view.forageStatus
            local collected = status.collected or view.supplyProgress and view.supplyProgress.collected
            if collected ~= nil then
                y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                    tr("UI_SC_Expedition_ForageCollected", collected))
            end
            if (status.discarded or 0) > 0 then
                y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                    tr("UI_SC_Expedition_ForageDiscarded", status.discarded))
            end
        end
        if view and view.woodProgress then
            local progress = view.woodProgress
            y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                tr(progress.source == "radio" and "UI_SC_Expedition_WoodRadioProgress"
                    or progress.partial and "UI_SC_Expedition_WoodVisibleProgressPartial"
                    or "UI_SC_Expedition_WoodProgress", progress.collected or 0,
                    progress.carried or 0, progress.stored or 0,
                    progress.at and string.format("%.1f", progress.at) or ""))
            if progress.reason then
                y = detail:addInformationLine(panel, y, "UI_SC_Info_Message", woodReason(progress.reason))
            end
        end
        y = Planner.buildDeparturePreparation(detail, panel, y, view and view.departurePreparation)
        local preparation = fishingPreparationMessage(view, mission)
        local trapObserved = view and view.trapLineStatus and view.trapLineStatus.source ~= "radio"
        if not preparation and view and viewPolicy.resourcePreparation and view.preparation then
            preparation = woodReason(view.preparation)
        end
        if preparation then
            y = detail:addInformationLine(panel, y, "UI_SC_Info_Message", preparation)
        elseif view and view.helpRequest then
            local request = view.helpRequest
            if request.shelter then
                y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                    tr("UI_SC_Expedition_ShelterRequest", leaderName,
                        math.floor(request.x), math.floor(request.y)))
            else
                y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                    tr("UI_SC_Expedition_HelpRequest", leaderName,
                        math.floor(request.x), math.floor(request.y),
                        tr("UI_SC_Expedition_Help_" .. request.mode)))
            end
        elseif view and view.returnHandoff then
            y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                returnHandoffText(view.returnHandoff))
        elseif not trapObserved and view and not view.departurePreparation and view.observedPhase
            and observedPhaseText(view.observedPhase) then
            y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                tr("UI_SC_Expedition_NearbyStatus",
                    observedPhaseText(view.observedPhase)))
        elseif not trapObserved and view and view.leaderVisible then
            y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                tr("UI_SC_Expedition_LeaderNearby"))
        elseif not trapObserved and view and (tonumber(view.visibleMembers) or 0) > 0 then
            y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                tr("UI_SC_Expedition_MemberNearby"))
        elseif not trapObserved then
            y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                tr("UI_SC_Expedition_AwayStatus"))
        end
        local zoom = readExpeditionZoom(mission)
        if zoom then
            y = addZoomSlider(detail, panel, y, zoom)
        else
            y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                tr(joinedExpeditionView(mission)
                    and "UI_SC_Expedition_ViewZoomUnavailable"
                    or "UI_SC_Expedition_ViewZoomPending"))
        end
        return addReturnReports(detail, panel, y, expedition)
    end
    if campRequired() then
        draft.review, draft.preview, draft.previewError = false, nil, nil
        draft.woodPreviewComplete, draft.forestSite = nil, nil
        draft.foragePreviewComplete, draft.forageSite = nil, nil
        draft.fuelPreviewComplete, draft.fuelSite = nil, nil
        draft.trapDrivePreviewDone, draft.trapDrivePreviewAt = nil, nil
        y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
            tr("UI_SC_Expedition_RequiresCamp"))
        y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
            tr("UI_SC_Base_NotConfigured"))
        return addReturnReports(detail, panel, y, expedition)
    end
    if not expedition or not expedition.placeCandidates
        or not expedition.fishingBankCandidates
        or SCSplitScreenProbe == nil then
        y=addReturnReports(detail,panel,y,expedition)
        return detail:addInformationLine(panel, y, "UI_SC_Info_Message",
            tr("UI_SC_Expedition_Unavailable"))
    end
    if Planner.launchPending(detail) then
        local review = activeLaunch.review
        y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
            tr(review and "UI_SC_Expedition_CheckingRoute" or "UI_SC_Expedition_PreparingLaunch"))
        return addButton(detail, panel, y,
            review and "UI_SC_Expedition_CancelReview" or "UI_SC_Expedition_CancelLaunch", "cancel_launch")
    end
    if detail.expeditionPresetsOpen then return buildPresets(detail, panel, y) end
    local initialMembers = squadRows(detail, draft.group)
    if #initialMembers > 0 then
        local found = false
        for _, row in ipairs(initialMembers) do
            if row.id == draft.leaderId then found = true break end
        end
        if not found and not draft.repeatCrew then draft.leaderId = initialMembers[1].id end
    end
    local trapLine = activeTrapLine()
    local trapIssue
    if draft.presetTrapKind then
        local context
        context, trapIssue = presetTrapContext(draft.presetTrapKind, trapLine)
        if context ~= draft.presetTrapContext then
            local wasReviewed = draft.review
            clearTrapReview(draft)
            if SC.ExpeditionKinds.plannerTrapMode(draft.presetTrapKind) == "set" then
                draft.trapChoices, draft.trapPreviewDone, draft.trapPreviewAt = nil, nil, nil
                draft.trapPreviewReason, draft.trapForestId = nil, nil
            end
            if wasReviewed and not trapIssue then
                feedback(detail, tr("UI_SC_Expedition_PresetTrapLineChanged"), false)
            end
            draft.presetTrapContext = context
        end
    end
    local policy = SC.ExpeditionKinds.plannerPolicy(draft.kind)
    if not SC.ExpeditionMap and policy.places then
        draft.browsePlaces = true
    end
    if trapMode(draft) and not draft.presetTrapKind then
        local kind = SC.ExpeditionKinds.plannerTrapTask(trapLine)
        if draft.kind ~= kind then
            draft.kind = kind
            draft.review = false
            draft.preview, draft.previewError = nil, nil
            draft.trapDrivePreviewDone, draft.trapDrivePreviewAt = nil, nil
        end
    end
    local mode = trapMode(draft)
    if mode then
        if mode == "set" and not trapIssue then Planner.refreshTrapLinePreview(detail) end
    elseif policy.refreshMethod and (not policy.area or not draft.mapTarget) then
        if policy.travel then draft.travelMode = policy.travel end
        if policy.categoryDefault then
            draft[policy.categoryField] = draft[policy.categoryField] or policy.categoryDefault
        end
        if policy.area and draft[policy.quantityField] == nil then
            draft[policy.quantityField] = policy.quantityDefault
        end
        Planner[policy.refreshMethod](detail)
    elseif (not draft.repeatTripId or not draft.review)
        and draft.browsePlaces and not draft.placesLoaded then
        local candidates = policy.places and expedition[policy.places.candidate] or expedition.placeCandidates
        local places, reason, total = candidates(
            draft.leaderId, draft.placePage or 1)
        draft.places, draft.placeError = places or {}, places and nil or reason
        draft.placesTotal = total or 0
        draft.placesLoaded = true
    end
    if draft.review then
        local place = selectedPlace(draft)
        local trapTask = TRAP_TASKS[draft.kind]
        local travelMode = trapTask and (draft.trapTravelMode or "straight") or draft.travelMode
        local destination = place and place.label or draft.mapTarget and draft.mapTarget.label
            or draft.preview and draft.preview.site and draft.preview.site.label or draft.repeatLabel
        if mode == "check" and trapLine then
            destination = tr("UI_SC_Expedition_TrapLineName", trapLine.anchor.x, trapLine.anchor.y)
        end
        local team = squadRows(detail, draft.group)
        local leaderName = memberName(draft.leaderId)
        for _, row in ipairs(team) do
            if row.id == draft.leaderId then leaderName = memberName(row) break end
        end
        y = detail:addSection(panel, y + 4, "UI_SC_Expedition_Review")
        y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
            tr("UI_SC_Expedition_Summary", trapTask and optionLabel(trapTask) or selectedLabel(TASKS, draft.kind),
                selectedLabel(GROUPS, draft.group),
                leaderName, draft.repeatCrew and #draft.repeatCrew or #team,
                destination or "?", draft.hours, selectedLabel(STYLES, draft.style)))
        y = Planner._buildTypeReview(policy, detail, panel, y, draft)
        y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
            tr("UI_SC_Expedition_TravelSummary",
                selectedLabel(trapTask and TRAP_TRAVEL or TRAVEL, travelMode)))
        if travelMode == "drive" then
            y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                tr("UI_SC_Expedition_DriveOneX"))
            if draft.preview then
                y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                    tr("UI_SC_Expedition_ChosenCar",
                        draft.preview.carName or "Car",
                        draft.preview.carSqlId or "?"))
                y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                    tr("UI_SC_Expedition_DriveFuel",
                        draft.preview.fuel or "?",
                        draft.preview.fuelRequired or "?"))
            end
        end
        if place and place.knowledge == "map_metadata_unconfirmed" then
            y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                tr("UI_SC_Expedition_MapUnconfirmed"))
        elseif place and place.knowledge == "map_water_unconfirmed" then
            y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                tr("UI_SC_Expedition_FishingShoreUnconfirmed"))
        end
        if draft.preview then
            local itinerary = draft.preview.mode == "road"
                and table.concat(draft.preview.streets or {}, " > ")
                or tr("UI_SC_Expedition_LocalRoute")
            if #itinerary > 160 then itinerary = itinerary:sub(1, 157) .. "..." end
            y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                tr("UI_SC_Expedition_RoutePreview",
                    draft.preview.distance, itinerary))
            if (draft.preview.offRoadStart or 0) >= OFF_ROAD_NOTE then
                y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                    tr("UI_SC_Expedition_RouteOffRoadStart",
                        draft.preview.offRoadStart))
            end
            if travelMode == "drive" and trapTask and (draft.preview.offRoadEnd or 0) > 0 then
                y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                    tr("UI_SC_Expedition_TrapLineWalkFromCar", draft.preview.offRoadEnd))
            elseif (draft.preview.offRoadEnd or 0) >= OFF_ROAD_NOTE then
                y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                    tr("UI_SC_Expedition_RouteOffRoadEnd",
                        draft.preview.offRoadEnd))
            end
            if draft.preview.provisional then
                y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                    tr("UI_SC_Expedition_RouteProvisional"))
            end
        else
            local reason = draft.previewError
            local checking = reason == "forest_scan_pending" or reason == "wood_area_route_pending"
                or reason == "fuel_station_scan_pending" or reason == "DATA_NOT_READY"
            y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                checking and (woodReason(reason, true) or tr("UI_SC_Expedition_CheckingRoute"))
                or Planner.departureFailure(reason, draft.kind))
        end
        if draft.repeatTripId then
            for _, row in ipairs(draft.repeatReadiness or {}) do
                local reason = row.reason == "pack_space_needed" and tr("UI_SC_Expedition_RepeatPackSpace", memberName(row.name))
                    or row.reason == "pack_space_unknown" and tr("UI_SC_Expedition_RepeatPackUnknown", memberName(row.name))
                    or row.reason == "fishing_rod_missing" and tr("UI_SC_Expedition_FishingRodWaiting", memberName(row.name))
                    or row.reason == "fishing_bait_missing" and tr("UI_SC_Expedition_FishingBaitWaiting", memberName(row.name))
                    or woodReason(row.reason, true)
                if reason then y = detail:addInformationLine(panel, y, "UI_SC_Info_Message", reason) end
            end
        end
        local camp = expedition and expedition.plannedReturnCamp and expedition.plannedReturnCamp()
        y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
            camp and tr("UI_SC_Expedition_PlannedReturnCamp", returnCampName(camp))
                or tr("UI_SC_Expedition_PlannedRendezvous"))
        if draft.restockBaseDuty then
            y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                tr("UI_SC_Expedition_RestockChoice", tr("UI_SC_Expedition_Yes")))
        end
        y = detail:addInformationLine(panel, y, "UI_SC_Info_Message", tr("UI_SC_Map_TimerHint"))
        if draft.preview then
            y = detail:addInformationLine(panel, y, "UI_SC_Info_Message", tr("UI_SC_Expedition_RadioHint"))
            return addReviewActions(detail, panel, y + 4,
                "UI_SC_Expedition_Launch", trapTask and "start_trap_line" or "launch")
        end
        if draft.repeatCrew and (draft.previewError == "repeat_squad_changed"
            or draft.previewError == "leader_unavailable") then
            y = addButton(detail, panel, y, "UI_SC_Expedition_RepeatUseSquad", "use_current_squad")
        end
        return addReviewActions(detail, panel, y + 4, "UI_SC_Expedition_RecheckRoute", "review")
    end
    local tasks = TASKS
    if SC.TrapLineWork and expedition.startTrapLine then
        tasks = {}
        for _, task in ipairs(TASKS) do tasks[#tasks + 1] = task end
        local availableTrapTask = SC.ExpeditionKinds.plannerTrapTask(trapLine)
        tasks[#tasks + 1] = TRAP_TASKS[availableTrapTask]
        if draft.presetTrapKind and draft.presetTrapKind ~= availableTrapTask then
            tasks[#tasks + 1] = TRAP_TASKS[draft.presetTrapKind]
        end
    end
    y = addButton(detail, panel, y + 4, "UI_SC_Expedition_Presets", "presets")
    y = addSelector(detail, panel, y + 4, "UI_SC_Expedition_Task", "kind", tasks)
    y = addSelector(detail, panel, y, "UI_SC_Expedition_Squad", "group", GROUPS)
    local members = squadRows(detail, draft.group)
    if #members == 0 then
        y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
            tr("UI_SC_Expedition_NoMembers"))
    elseif #members > 4 then
        y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
            tr("UI_SC_Expedition_TooMany"))
    end
    local leaderOptions = {}
    for _, row in ipairs(members) do
        leaderOptions[#leaderOptions + 1] = { value = row.id, label = memberName(row) }
    end
    if #leaderOptions > 0 then
        local present = false
        for _, option in ipairs(leaderOptions) do
            if option.value == draft.leaderId then present = true break end
        end
        if not present then
            if draft.repeatCrew then
                leaderOptions[#leaderOptions + 1] = { value = draft.leaderId,
                    label = tr("UI_SC_Expedition_RepeatLeaderMissing") }
            else
                draft.leaderId = leaderOptions[1].value
            end
        end
        y = addSelector(detail, panel, y, "UI_SC_Expedition_Leader",
            "leaderId", leaderOptions)
    end
    local squadReady = #members > 0 and #members <= 4
    if trapIssue then
        y = detail:addInformationLine(panel, y, "UI_SC_Info_Message", tr(trapIssue))
    elseif trapMode(draft) and squadReady then
        y = Planner.buildTrapLine(detail, panel, y, draft, trapLine)
    elseif squadReady then
        if not policy.travel then
            y = addSelector(detail, panel, y, "UI_SC_Expedition_Travel", "travelMode", TRAVEL)
        end
        if draft.travelMode == "drive" then
            y = addCarChooser(detail, panel, y, draft)
        end
        y = buildDestination(detail, panel, y, draft)
        y = buildTripSettings(detail, panel, y, draft)
        if draft.mapTarget or selectedPlace(draft) or draft.preview then
            y = addButton(detail, panel, y + 4, "UI_SC_Expedition_Review", "review")
        elseif policy.places and not draft.browsePlaces then
            y = detail:addInformationLine(panel, y, "UI_SC_Info_Message",
                tr("UI_SC_Expedition_DestinationRequired"))
        end
    end
    local pending = expedition.pendingDeliveryReports and expedition.pendingDeliveryReports() or {}
    local last = expedition.lastDebrief and expedition.lastDebrief(true)
    local lastType = SC.ExpeditionKinds.fromPlan(last)
    if #pending > 0 or last and (not lastType or lastType.deliversToCamp) then
        y = addButton(detail, panel, y + 4,
            #pending > 0 and "UI_SC_Map_HistoryPending" or "UI_SC_Map_History", "toggle_reports")
        if draft.showReports then y = addReturnReports(detail, panel, y, expedition) end
    end
    return y
end

return Planner
