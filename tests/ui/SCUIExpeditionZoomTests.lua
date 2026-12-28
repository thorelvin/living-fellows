-- SPDX-License-Identifier: MIT
local Planner = LivingFellows.UIExpeditions
local fixture = ExpeditionZoomFixture
assert(Planner ~= nil)

local function newPanel(width)
    local panel = { width = width, children = {} }
    function panel:getWidth() return self.width end
    function panel:addChild(child)
        self.children[#self.children + 1] = child
    end
    return panel
end

local function newDetail()
    local detail = { metrics = { fontHeight = 16, infoLineHeight = 20,
        buttonHeight = 26 }, lines = {} }
    function detail:addSection(_, y, key)
        self.lines[#self.lines + 1] = "section:" .. tostring(key)
        return y + 20
    end
    function detail:addInformationLine(_, y, _, value)
        self.lines[#self.lines + 1] = value
        return y + 20
    end
    return detail
end

local detail = newDetail()
local pendingPanel = newPanel(132)
local pendingSignature = Planner.viewStructureSignature()
fixture.setCamp(false)
Planner.build(detail, pendingPanel)
fixture.setCamp(true)
assert(detail.expeditionZoomSlider == nil,
    "pending slot 1 must not show a usable slider")
assert(detail.lines[#detail.lines] == "UI_SC_Expedition_ViewZoomPending")
assert(detail.lines[#detail.lines - 1] == "UI_SC_Expedition_AwayStatus",
    "a remote expedition keeps its phase private")

fixture.view.leaderVisible = true
fixture.view.visibleMembers = 1
fixture.view.observedPhase = "searching"
local nearbySignature = Planner.viewStructureSignature()
local nearbyDetail = newDetail()
Planner.build(nearbyDetail, newPanel(132))
assert(nearbySignature ~= pendingSignature
    and nearbyDetail.lines[#nearbyDetail.lines - 1]
        == "Leader nearby. Mission phase: searching for supplies.",
    "seeing the leader replaces the misleading away message with observed phase")
fixture.view.observedPhase = "phase_without_phrase"
local untranslatedDetail = newDetail()
Planner.build(untranslatedDetail, newPanel(132))
assert(untranslatedDetail.lines[#untranslatedDetail.lines - 1]
        == "UI_SC_Expedition_LeaderNearby",
    "a phase without its own phrase shows the plain nearby line, not a raw key")
fixture.view.observedPhase = "searching"
fixture.view.departurePreparation = {total=1,ready=0,members={}}
local preparingDetail = newDetail()
Planner.build(preparingDetail, newPanel(132))
assert(not string.find(table.concat(preparingDetail.lines,"\n"),"searching for supplies",1,true),
    "visible equipment preparation must not also claim the crew is searching at its destination")
fixture.view.departurePreparation = nil
fixture.view.trapLineStatus = { phase = "working", sites = 2 }
local trapStatus = newDetail()
Planner.build(trapStatus, newPanel(132))
local trapStatusText = table.concat(trapStatus.lines, "\n")
assert(string.find(trapStatusText, "UI_SC_Expedition_TrapLineProgress", 1, true)
    and not string.find(trapStatusText, "searching for supplies", 1, true),
    "a visible trap line reports its own work phase")
fixture.view.trapLineStatus = nil
fixture.view.observedPhase = "awaiting_player"
local beforeHandoff = Planner.viewStructureSignature()
fixture.view.returnHandoff = "return_member_not_assembled"
local handoffDetail = newDetail()
Planner.build(handoffDetail, newPanel(132))
assert(Planner.viewStructureSignature() ~= beforeHandoff
    and handoffDetail.lines[#handoffDetail.lines - 1] == "UI_SC_Expedition_MeetReturningCrew",
    "a local returned crew tells the player how to complete the handoff")
for reason, label in pairs({
    return_camp_remote_save_wait = "UI_SC_Expedition_CampRemoteSaveWait",
    return_camp_remote_unavailable = "UI_SC_Expedition_CampRemoteUnavailable",
    return_car_save_unverified = "UI_SC_Expedition_CampCarSaveWait",
}) do
    fixture.view.returnHandoff = reason
    local waiting = newDetail()
    Planner.build(waiting, newPanel(132))
    assert(waiting.lines[#waiting.lines - 1] == label,
        "a crew at camp explains the actual pending handoff step")
end
fixture.view.returnHandoff = nil
fixture.view.leaderVisible = nil
fixture.view.visibleMembers = nil
fixture.view.observedPhase = nil

fixture.join()
fixture.setOwner("base_watch")
local baseWatchPanel = newPanel(132)
Planner.build(detail, baseWatchPanel)
assert(detail.expeditionZoomSlider == nil,
    "a stale mission must not show zoom while Base Watch owns slot 1")
fixture.setOwner("expedition")
local readySignature = Planner.viewStructureSignature()
assert(readySignature ~= pendingSignature,
    "the roster refresh must rebuild the tab when slot 1 joins")
local panel = newPanel(132)
local original = fixture.zoom.target
Planner.build(detail, panel)
local slider = detail.expeditionZoomSlider
assert(slider ~= nil and slider.width == 104 and slider.doButtons == false,
    "slider should be horizontal and fit the narrow detail pane")
assert(slider.minimum == 1 and slider.maximum == 10 and slider.step == 1,
    "there must be exactly ten selectable positions")
assert(slider.currentValue == 6,
    "initial slider position must be nearest to the live zoom")
assert(slider.scZoomLabel.name == "Zoom: 125%"
    and fixture.zoom.target == original and #fixture.changes == 0,
    "opening the tab must retain and display actual camera zoom")

local targets = {}
for step = 1, 10 do
    slider:setCurrentValue(step, false)
    targets[#targets + 1] = fixture.zoom.target
    assert(fixture.changes[#fixture.changes] == step)
end
assert(#fixture.changes == 10 and targets[1] == fixture.zoom.min
    and targets[10] == fixture.zoom.max,
    "all ten endpoints and intermediate zoom choices must reach native bridge")
for step = 2, 10 do
    assert(targets[step] > targets[step - 1],
        "native steps must map to distinct, evenly ordered magnifications")
end
slider:setCurrentValue(10, false)
assert(#fixture.changes == 10,
    "repeated callbacks at the same step must not call the bridge")
assert(slider.scZoomLabel.name == "Zoom: 200%")

fixture.zoom.target = 1.5
assert(Planner.refreshZoom(detail) == true)
assert(slider.scZoomLabel.name == "Zoom: 150%"
    and slider.currentValue == 7,
    "external camera zoom must update the label and slider")

fixture.setSetterWorks(false)
slider:setCurrentValue(8, false)
assert(slider.currentValue == 7 and #fixture.changes == 10,
    "a rejected zoom change must restore the prior slider position")
fixture.setSetterWorks(true)

fixture.setReaderWorks(false)
assert(Planner.viewStructureSignature() == readySignature,
    "structural checks must not repeatedly call the native zoom reader")
assert(Planner.refreshZoom(detail) == false)
fixture.setReaderWorks(true)
local unavailablePanel = newPanel(132)
fixture.setReaderWorks(false)
Planner.build(detail, unavailablePanel)
assert(detail.expeditionZoomSlider == nil,
    "joining before the native zoom buffer is ready should show status")
fixture.setReaderWorks(true)
assert(Planner.refreshZoom(detail) == false,
    "the tab must rebuild as soon as native zoom becomes readable")
fixture.leave()
assert(Planner.viewStructureSignature() == pendingSignature,
    "released slot must return to pending state during a live mission")
fixture.endTrip()
assert(Planner.viewStructureSignature() == "expedition:idle",
    "mission completion must remove the active zoom control")

local latest = { tripId = "recent", items = { { stored = true } },
    members = {}, summary = { requested = 1, collected = 1,
        broughtBack = 1, stored = 1, pending = 0,
        items = { { itemType = "Base.Hammer", finderName = "Alice",
            carrierName = "Alice", stored = true } }, members = {} } }
local older = { tripId = "older", summary = { requested = 1,
    collected = 1, broughtBack = 1, stored = 0, pending = 1,
    items = { { itemType = "Base.Nails", finderName = "Bob",
        carrierName = "Bob", reason = "matching_storage_full" } },
    members = {} } }
fixture.setDebrief({ integration = latest })
fixture.setPendingReports({ { tripId = "recent", summary = latest.summary },
    older })
local reportSignature = Planner.viewStructureSignature()
local reportDetail = newDetail()
Planner.build(reportDetail, newPanel(132))
local counts, earlier = 0, 0
for _, line in ipairs(reportDetail.lines) do
    if line == "UI_SC_Expedition_DeliveryCounts" then counts = counts + 1 end
    if line == "section:UI_SC_Expedition_OlderPendingDeliveries" then
        earlier = earlier + 1
    end
end
assert(reportSignature ~= "expedition:idle" and counts == 2
    and earlier == 1,
    "the latest debrief and earlier unfinished delivery remain visible once")
do
    local ui, rows = LivingFellows.UI, older.summary.items
    local text = ui.text
    ui.text = function(key, ...)
        if key == "UI_SC_Expedition_DeliveryItem" then return (select(4, ...)) end
        return text(key, ...)
    end
    local function reportLines()
        local detail = newDetail()
        Planner.build(detail, newPanel(300))
        return table.concat(detail.lines, "\n")
    end
    local reason = rows[1].reason
    rows[1].reason = "camp_overflow_full"
    assert(string.find(reportLines(), "UI_SC_HomeTrip_CargoOverflowFull", 1, true),
        "the blocked expedition receipt uses the overflow warning")
    rows[1].reason = reason
    for n = 2, 19 do rows[n] = { stored = true, itemType = "Base.Nails" } end
    rows[20] = { itemType = "Base.Hammer", reason = "camp_overflow_full" }
    assert(string.find(reportLines(), "UI_SC_HomeTrip_CargoOverflowFull", 1, true),
        "the debrief still explains a full overflow when only the last item is waiting")
    for n = 20, 2, -1 do rows[n] = nil end
    rows[1].released, rows[1].destination = true, { kind = "sorting_floor" }
    assert(string.find(reportLines(), "UI_SC_Base_Zone_sorting_floor", 1, true),
        "a dropped receipt identifies its actual floor")
    rows[1].released, rows[1].destination, ui.text = nil, nil, text
end
do
    local returned = { kind = "search", request = { category = "food" },
        integration = { tripId = older.tripId, summary = older.summary },
        returnCamp = { id = "firehouse", core = { x = 8142, y = 11743, z = 0 } },
        abandonedCarAt = { x = 8165, y = 11773, z = 0 } }
    fixture.setDebrief(returned)
    fixture.setPendingReports({ older })
    local campReport = newDetail()
    Planner.build(campReport, newPanel(300))
    local text = table.concat(campReport.lines, "\n")
    assert(string.find(text, "UI_SC_Expedition_CrewAtCamp", 1, true)
        and string.find(text, "UI_SC_Expedition_DeliveryCounts", 1, true)
        and string.find(text, "UI_SC_Expedition_CarAbandoned", 1, true),
        "the crew's camp arrival is visible alongside pending cargo and the abandoned car")
    fixture.setDebrief({ kind = "scout", returnCamp = returned.returnCamp,
        integration = { tripId = "scout-without-restock", kind = "scout", restock = false,
            summary = { kind = "scout", items = {}, members = {} } } })
    campReport.lines = {}
    Planner.build(campReport, newPanel(300))
    text = table.concat(campReport.lines, "\n")
    assert(string.find(text, "UI_SC_Expedition_CrewAtCamp", 1, true)
        and not string.find(text, "UI_SC_Expedition_ScoutRestock", 1, true),
        "the Scout debrief records arrival without claiming that unrequested restocking ran")
    fixture.setDebrief({ integration = latest })
    fixture.setPendingReports({ { tripId = "recent", summary = latest.summary }, older })
end
do
    local ui = LivingFellows.UI
    local previousText, bycatchArgs = ui.text, nil
    ui.text = function(key, ...)
        if key == "UI_SC_Expedition_FishingBycatch" then bycatchArgs = { ... } end
        return previousText(key, ...)
    end
    fixture.setDebrief({ kind = "search", request = { category = "fish" },
        fishingBycatch = { pulled = 7, kept = 2 }, integration = latest })
    Planner.build(newDetail(), newPanel(132))
    assert(bycatchArgs and bycatchArgs[1] == 7 and bycatchArgs[2] == 2 and bycatchArgs[3] == 5,
        "the fishing debrief counts pulled, packed and released bycatch")
    fixture.setDebrief({ kind = "search", request = { category = "fish" } })
    Planner.build(newDetail(), newPanel(132))
    assert(bycatchArgs[1] == 0 and bycatchArgs[2] == 0 and bycatchArgs[3] == 0,
        "a fishing debrief saved before bycatch tracking displays zero totals")
    fixture.setDebrief({ integration = latest })
    ui.text = previousText
end
fixture.startTrip()
local nextTripDetail = newDetail()
Planner.build(nextTripDetail, newPanel(132))
local previousShown = false
for _, line in ipairs(nextTripDetail.lines) do
    if line == "section:UI_SC_Expedition_OlderPendingDeliveries" then
        previousShown = true
    end
end
assert(previousShown and Planner.viewStructureSignature() ~= reportSignature,
    "a subsequent expedition keeps earlier pending supplies in the tab")

-- Registry records have identity fields, not necessarily a top-level name.
-- Exercise the actual review and launch callbacks, including legacy reports
-- whose saved name strings were internal companion ids.
fixture.endTrip()
local id = "sc-1.792185651862E9-2-990140"
local record = { id = id, actor = { name = "Actor Name" },
    identity = { forename = "  Tess ", surname = "Nolan " } }
LivingFellows.Registry = { byId = function(value)
    return value == id and record or nil
end }
LivingFellows.Commands = { describe = function()
    return { recruited = true, group = "alpha", alive = true, available = true }
end }
LivingFellows.GameplayUtil = { nameOf = function(actor) return actor.name end }
local originalText = LivingFellows.UI.text
LivingFellows.UI.text = function(key, ...)
    local values = { ... }
    if key == "UI_SC_Expedition_SquadMember" then return "A squad member" end
    for index, value in ipairs(values) do values[index] = tostring(value) end
    return key .. (#values > 0 and (":" .. table.concat(values, "|")) or "")
end
LivingFellows.UI.fitText = function(_, value) return value end
SCSplitScreenProbe = {}
local expedition = LivingFellows.Expedition
local gearReason, gearMember = "fishing_rod_missing", id
expedition.fishingGearStatus = function() return false, gearReason, gearMember end
expedition.startAtPlace = function() return false end
expedition.startAtFishingBank = function() return false, gearReason, gearMember end
expedition.placeCandidates = function() return {} end
expedition.fishingBankCandidates = function() return {} end
local gearDetail = newDetail()
gearDetail.root = { roster = { items = { { item = { id = id, actor = record.actor,
    name = id, group = "alpha", recruited = true } } } } }
gearDetail.expeditionDraft = { kind = "fish", group = "alpha", leaderId = id,
    placeId = "bank", places = { { id = "bank", label = "River bank" } },
    placesLoaded = true, placesTotal = 1, travelMode = "road" }
function gearDetail:rebuild() end
do
    local draft = gearDetail.expeditionDraft
    draft.review = true
    local function reviewCopy(reason, preview)
        draft.previewError, draft.preview = reason, preview
        gearDetail.lines = {}
        Planner.build(gearDetail, newPanel(360))
        return table.concat(gearDetail.lines, "\n")
    end
    for _, sample in ipairs({
        { nil, "UI_SC_Expedition_CannotLeave" },
        { "internal_unknown_preview", "UI_SC_Expedition_CannotLeave" },
        { "driver_impaired", "UI_SC_Expedition_CannotLeaveReason:UI_SC_Expedition_DriverImpaired" },
        { "forest_scan_pending", "UI_SC_Expedition_WoodFindingForest" },
    }) do
        local copy = reviewCopy(sample[1])
        assert(copy:find(sample[2], 1, true) and not copy:find("UI_SC_Expedition_RadioHint", 1, true)
            and not copy:find("internal_unknown_preview", 1, true), "review gives only the relevant route status")
        if sample[1] == "forest_scan_pending" then assert(not copy:find("CannotLeave", 1, true)) end
    end
    local copy = reviewCopy(nil, { distance = 35, mode = "straight" })
    assert(copy:find("UI_SC_Expedition_RadioHint", 1, true) and not copy:find("CannotLeave", 1, true))
    draft.review, draft.preview = nil, nil
end
gearReason = "internal_unknown_launch"
Planner.onButton(gearDetail, { scExpeditionAction = "launch" })
assert(gearDetail.feedback == "UI_SC_Expedition_CannotLeave", "unknown launch failures use the safe fallback")
gearReason = "fishing_rod_missing"
Planner.onButton(gearDetail, { scExpeditionAction = "launch" })
assert(gearDetail.feedback == "UI_SC_Expedition_CannotLeaveReason:UI_SC_Expedition_FishingRodMissing:Tess Nolan",
    "a missing-rod footer resolves the registry identity instead of showing its id")
for reason, key in pairs({
    local_view_restore_bridge_unavailable = "UI_SC_View_BridgeUpdateRequired",
    local_view_restore_event_unavailable = "UI_SC_View_RenderUnavailable",
}) do
    gearReason = reason
    Planner.onButton(gearDetail, { scExpeditionAction = "launch" })
    assert(gearDetail.feedback == "UI_SC_Expedition_CannotLeaveReason:" .. key
        and not gearDetail.feedbackSuccess,
        "expedition capability failures explain the missing update or render event")
end
record.identity = nil
record.name = "Mara Ellis"
gearReason = "fishing_bait_missing"
Planner.onButton(gearDetail, { scExpeditionAction = "launch" })
assert(gearDetail.feedback == "UI_SC_Expedition_CannotLeaveReason:UI_SC_Expedition_FishingBaitMissing:Mara Ellis",
    "a record without identity fields uses its saved human name")
record.name = id
Planner.onButton(gearDetail, { scExpeditionAction = "launch" })
assert(gearDetail.feedback == "UI_SC_Expedition_CannotLeaveReason:UI_SC_Expedition_FishingBaitMissing:Actor Name",
    "an invalid saved name falls back to the actor's own name")
record.actor.name = id
Planner.onButton(gearDetail, { scExpeditionAction = "launch" })
assert(gearDetail.feedback == "UI_SC_Expedition_CannotLeaveReason:UI_SC_Expedition_FishingBaitMissing:A squad member",
    "a missing human identity uses a readable fallback and never an internal id")
record.identity = { forename = "Tess", surname = "Nolan" }
gearReason, gearMember = "fishing_rod_missing", record
Planner.onButton(gearDetail, { scExpeditionAction = "launch" })
assert(gearDetail.feedback == "UI_SC_Expedition_CannotLeaveReason:UI_SC_Expedition_FishingRodMissing:Tess Nolan",
    "the gear status may also return the affected member record")
gearMember = id
Planner.onButton(gearDetail, { scExpeditionAction = "launch" })
assert(string.find(gearDetail.feedback, "Tess Nolan", 1, true)
        and not string.find(gearDetail.feedback, id, 1, true),
    "launch rejection resolves the same name before wrapping the footer")

fixture.setDebrief(nil)
fixture.setPendingReports({})
local namingPanel = newPanel(300)
Planner.build(gearDetail, namingPanel)
local leaderOption
for _, child in ipairs(namingPanel.children) do
    if child.scField == "leaderId" then leaderOption = child.options[1] end
end
assert(leaderOption and leaderOption.label == "Tess Nolan"
        and leaderOption.data.value == id,
    "leader selectors show a real name while preserving the exact internal selection id")
expedition.fishingGearStatus = function()
    error("review must allow automatic preparation instead of requiring carried gear")
end
expedition.previewAtFishingBank = function() return { mode = "straight", distance = 10 } end
Planner.onButton(gearDetail, { scExpeditionAction = "review" })
assert(gearDetail.expeditionDraft.review, "fishing review never refuses missing carried gear")
gearDetail.lines = {}
Planner.build(gearDetail, newPanel(300))
assert(string.find(table.concat(gearDetail.lines, "\n"),
    "UI_SC_Expedition_FishingPreparationPlan", 1, true),
    "fishing review explains automatic collection from shared camp storage")
local planningSignature = Planner.viewStructureSignature()
fixture.setCamp(false)
gearDetail.lines = {}
local campRequiredPanel = newPanel(300)
Planner.build(gearDetail, campRequiredPanel)
local requiredText = table.concat(gearDetail.lines, "\n")
assert(#campRequiredPanel.children == 0
    and string.find(requiredText, "UI_SC_Expedition_RequiresCamp", 1, true)
    and string.find(requiredText, "UI_SC_Base_NotConfigured", 1, true)
    and not string.find(requiredText, "UI_SC_Expedition_NoMembers", 1, true)
    and not gearDetail.expeditionDraft.review,
    "a missing camp makes setup the only planner action before squad selection")
assert(Planner.viewStructureSignature() ~= planningSignature,
    "marking or removing a camp refreshes the open planner")
Planner.onButton(gearDetail, { scExpeditionAction = "launch" })
assert(gearDetail.feedback == "UI_SC_Expedition_CannotLeaveReason:UI_SC_Expedition_RequiresCamp",
    "a stale launch control explains the camp requirement")
assert(Planner.applyMapTarget(gearDetail, {}) == false,
    "a stale map callback cannot choose a destination without a camp")
fixture.setCamp(true)
assert(Planner.viewStructureSignature() == planningSignature)
Planner.onButton(gearDetail, { scExpeditionAction = "review" })
assert(gearDetail.expeditionDraft.review,
    "the same planner can review a trip after camp setup")
LivingFellows.BaseLife = { active = function() return { id = "firehouse", name = "Firehouse" } end }
expedition.plannedReturnCamp = function() return { id = "firehouse" } end
gearDetail.lines = {}
Planner.build(gearDetail, newPanel(300))
local campReview = table.concat(gearDetail.lines, "\n")
assert(string.find(campReview, "UI_SC_Expedition_PlannedReturnCamp:Firehouse", 1, true)
    and not string.find(campReview, "UI_SC_Expedition_RestockChoice", 1, true),
    "the review names the camp return independently of optional restocking")
LivingFellows.BaseLife = nil
expedition.plannedReturnCamp = nil
local preparationVisible = true
expedition.startAtFishingBank = function()
    fixture.startTrip()
    local trip = expedition.current()
    trip.leader.id = id
    trip.scout = { fishingPreparation = { reason = "fishing_preparing_rod" } }
    fixture.view.preparation = preparationVisible and "fishing_preparing_rod" or nil
    fixture.view.preparationMemberId = preparationVisible and id or nil
    return true
end
Planner.onButton(gearDetail, { scExpeditionAction = "launch" })
assert(gearDetail.feedbackSuccess and gearDetail.feedback
        == "UI_SC_Expedition_FishingPreparingRod:Tess Nolan",
    "accepted fishing preparation must not claim the squad has already departed")
fixture.endTrip()
preparationVisible = false
Planner.onButton(gearDetail, { scExpeditionAction = "launch" })
assert(gearDetail.feedbackSuccess and gearDetail.feedback
        == "UI_SC_Expedition_FishingPreparingRod:Tess Nolan",
    "launch feedback uses the known accepted plan even when the leader is unseen")
local unseen = newDetail()
Planner.build(unseen, newPanel(300))
local unseenText = table.concat(unseen.lines, "\n")
assert(string.find(unseenText, "UI_SC_Expedition_AwayStatus", 1, true)
        and not string.find(unseenText, "UI_SC_Expedition_FishingPreparingRod", 1, true),
    "the active tab still keeps an unobserved leader's preparation private")
fixture.view.preparationMemberId = id
local previousPreparationSignature
for _, phase in ipairs({
    { "fishing_preparing_rod", "UI_SC_Expedition_FishingPreparingRod" },
    { "fishing_preparing_bait", "UI_SC_Expedition_FishingPreparingBait" },
    { "fishing_rod_missing", "UI_SC_Expedition_FishingRodWaiting" },
    { "fishing_bait_missing", "UI_SC_Expedition_FishingBaitWaiting" },
}) do
    fixture.view.preparation = phase[1]
    local signature = Planner.viewStructureSignature()
    assert(signature ~= previousPreparationSignature, "preparation changes refresh the tab")
    previousPreparationSignature = signature
    local preparation = newDetail()
    Planner.build(preparation, newPanel(300))
    local text = table.concat(preparation.lines, "\n")
    assert(string.find(text, phase[2] .. ":Tess Nolan", 1, true)
            and not string.find(text, id, 1, true)
            and not string.find(text, "UI_SC_Expedition_AwayStatus", 1, true),
        "active gear collection or waiting has a named status rather than an away message")
end
fixture.view.preparation, fixture.view.preparationMemberId = nil, nil
assert(Planner.viewStructureSignature() ~= previousPreparationSignature,
    "finishing preparation restores ordinary expedition status")
fixture.view.leaderName = id
local activeNames = newDetail()
Planner.build(activeNames, newPanel(300))
assert(string.find(table.concat(activeNames.lines, "\n"), "Tess Nolan", 1, true)
        and not string.find(table.concat(activeNames.lines, "\n"), id, 1, true),
    "active expedition summaries resolve old leader-name ids")
fixture.endTrip()
fixture.setPendingReports({ { tripId = "legacy-names", summary = {
    requested = 1, collected = 1, broughtBack = 1, stored = 0, pending = 1,
    items = { { itemType = "Base.Hammer", finderName = id, carrierName = id } },
    members = { { id = id, name = id, shortages = { food = 1 } } },
} } })
local deliveryNames = newDetail()
deliveryNames.expeditionDraft={kind="scout",group="alpha",placesLoaded=true,places={},showReports=true}
Planner.build(deliveryNames, newPanel(300))
local deliveryText = table.concat(deliveryNames.lines, "\n")
assert(string.find(deliveryText, "Tess Nolan", 1, true)
        and not string.find(deliveryText, id, 1, true),
    "legacy finder, carrier and restock reports never expose companion ids")
fixture.setPendingReports({})
do
    local UI = LivingFellows.UI
    local originalText = UI.text
    UI.text = function(key, ...)
        if key == "UI_SC_Expedition_DeliveryItem" then
            local item, _, _, reason = ...
            return item .. " / " .. reason
        end
        return originalText(key, ...)
    end
    local versionTwo = { tripId = "legacy-wood", version = 2, items = {}, members = {} }
    for index = 1, 9 do
        versionTwo.items[index] = { itemType = "Legacy-" .. index, reason = "wood_trunk_full" }
    end
    fixture.setPendingReports({ { tripId = versionTwo.tripId, summary = versionTwo } })
    local function render()
        local legacy = newDetail()
        legacy.expeditionDraft = { kind = "scout", group = "alpha", placesLoaded = true,
            places = {}, showReports = true }
        Planner.build(legacy, newPanel(300))
        return table.concat(legacy.lines, "\n")
    end
    local text = render()
    assert(text:find("UI_SC_Expedition_WoodDeliveryCounts", 1, true)
        and text:find("Legacy-8 / wood_trunk_full", 1, true)
        and text:find("UI_SC_Expedition_WoodMoreLogs", 1, true)
        and not text:find("Legacy-9", 1, true),
        "legacy version two keeps wood counts and the eight-item limit with original items and reasons")

    versionTwo.kind = "forage"
    local mixed = render()
    assert(mixed:find("UI_SC_Expedition_ForageDeliveryCounts", 1, true)
        and mixed:find("UI_SC_Expedition_ForageMoreFinds", 1, true),
        "the full report keeps its explicit Forage presentation even with legacy version two")
    fixture.startTrip()
    fixture.view.delivery = versionTwo
    local active = render()
    assert(active:find("UI_SC_Expedition_WoodDeliveryCounts", 1, true),
        "the compact report prioritizes legacy version two")
    fixture.view.delivery = nil
    fixture.endTrip()
    fixture.setPendingReports({})
    UI.text = originalText
end
local trapDraft = { kind = "trap_set", leaderId = id }
local trapPreview = { expeditionDraft = trapDraft }
local arrivedAtCamp = false
local originalClock = LivingFellows.GameplayUtil.nowMs
LivingFellows.GameplayUtil.nowMs = function() return 1000 end
expedition.trapLineCandidates = function()
    if not arrivedAtCamp then return nil, "trap_line_camp_unavailable" end
    return { { id = "woodland-beyond-camp" } }
end
assert(Planner.refreshTrapLinePreview(trapPreview) and not trapDraft.trapPreviewDone)
arrivedAtCamp, trapDraft.trapPreviewAt = true, nil
assert(Planner.refreshTrapLinePreview(trapPreview)
    and trapDraft.trapChoices[1].id == "woodland-beyond-camp",
    "the same open draft resumes forest discovery after the leader reaches camp")
expedition.trapLineCandidates = nil
LivingFellows.GameplayUtil.nowMs = originalClock
local woodDetail = newDetail()
woodDetail.root = gearDetail.root
woodDetail.rebuild = function() end
woodDetail.expeditionDraft = { kind = "wood", group = "alpha", leaderId = id,
    travelMode = "road", restockBaseDuty = false }
local previewCalls, launchOptions = 0, nil
expedition.previewWoodCollection = function(records, options)
    assert(records[1] == record and options.request.quantity == 12,
        "wood uses the actual crew and defaults to twelve logs")
    previewCalls = previewCalls + 1
    if previewCalls == 1 then return nil, "forest_scan_pending" end
    return { mode = "road", distance = 90,
        site = { id = "forest-test", label = "Woodland northeast of camp" } }
end
expedition.placeCandidates = function() error("wood finds woodland automatically") end
expedition.startWoodCollection = function(records, options)
    assert(records[1] == record)
    launchOptions = options
    return true
end
local woodPanel = newPanel(400)
Planner.build(woodDetail, woodPanel)
assert(woodDetail.expeditionDraft.previewError == "forest_scan_pending",
    "a bounded woodland scan stays pending")
local quantityCombo
for _, child in ipairs(woodPanel.children) do
    if child.scField == "woodQuantity" then quantityCombo = child end
    assert(child.scField ~= "quantity" and child.scField ~= "placeId",
        "wood has its own quantity and no manual destination selector")
end
assert(quantityCombo and #quantityCombo.options == 7,
    "wood offers six log counts and full load")
assert(quantityCombo.options[quantityCombo.selected].data.value == 12,
    "the displayed default matches the twelve-log launch request")
local choices = { 1, 2, 4, 8, 12, 24, "full" }
for index, expected in ipairs(choices) do
    assert(quantityCombo.options[index].data.value == expected)
end
assert(Planner.refreshForestPreview(woodDetail)
        and woodDetail.expeditionDraft.forestSite.id == "forest-test",
    "later bounded slices provide a readable automatic forest destination")
Planner.onButton(woodDetail, { scExpeditionAction = "review" })
woodDetail.lines = {}
Planner.build(woodDetail, newPanel(400))
local woodReview = table.concat(woodDetail.lines, "\n")
assert(string.find(woodReview, "UI_SC_Expedition_WoodCountPlan:12", 1, true)
        and string.find(woodReview, "UI_SC_Expedition_WoodEquipmentPlan", 1, true),
    "review explains the quantity and automatic axe/storage plan")
Planner.onButton(woodDetail, { scExpeditionAction = "launch" })
assert(launchOptions.request.mode == "count" and launchOptions.request.quantity == 12
        and launchOptions.restockBaseDuty == false,
    "count launch preserves the independent restock setting")
woodDetail.expeditionDraft.woodQuantity = "full"
Planner.onButton(woodDetail, { scExpeditionAction = "launch" })
assert(launchOptions.request.mode == "full" and launchOptions.request.quantity == nil,
    "full load uses its explicit request mode")
fixture.startTrip()
expedition.current().scout = { kind = "wood", wood = { preparation = true,
    preparationReason = "wood_axe_missing" } }
fixture.view.kind, fixture.view.preparation = "wood", "wood_axe_missing"
fixture.view.woodProgress = { collected = 2, carried = 1, stored = 0 }
local woodSignature = Planner.viewStructureSignature()
fixture.view.woodProgress.carried = 2
assert(Planner.viewStructureSignature() ~= woodSignature,
    "physical cargo changes refresh the wood display even in the same phase")
local preparingWood = newDetail()
Planner.build(preparingWood, newPanel(400))
assert(string.find(table.concat(preparingWood.lines, "\n"),
        "UI_SC_Expedition_WoodAxeWaiting", 1, true),
    "wood preparation explains missing axes without claiming departure")
fixture.endTrip()
fixture.view.kind, fixture.view.preparation, fixture.view.woodProgress = nil, nil, nil
local pendingWood = { tripId = "wood-delivery", summary = {
    kind = "wood", version = 2, tripId = "wood-delivery", requested = 12,
    collected = 3, carried = 2, returned = 3, stored = 1, pending = 2,
    deliveryPending = true, items = {}, members = {},
} }
fixture.setPendingReports({ pendingWood })
local retryTrip
expedition.retryDelivery = function(tripId)
    retryTrip = tripId
    return true, "delivery_retry_queued"
end
local delivery = newDetail()
delivery.root, delivery.rebuild = gearDetail.root, function() end
delivery.expeditionDraft = { kind = "scout", group = "alpha", placesLoaded = true, places = {}, showReports = true }
local deliveryPanel = newPanel(400)
Planner.build(delivery, deliveryPanel)
assert(string.find(table.concat(delivery.lines, "\n"),
        "UI_SC_Expedition_WoodDeliveryCounts:3|2|1|2", 1, true),
    "the delivery report separates collected, carried, stored and pending")
for _, child in ipairs(deliveryPanel.children) do
    if child.scExpeditionAction == "retry_delivery" then Planner.onButton(delivery, child) end
end
assert(retryTrip == "wood-delivery" and delivery.feedbackSuccess,
    "manual delivery retry retains the exact trip identity")
local atWorkSignature = Planner.viewStructureSignature()
pendingWood.summary.woodStaminaWaiting = true
delivery.lines = {}
Planner.build(delivery, newPanel(400))
assert(Planner.viewStructureSignature() ~= atWorkSignature
        and string.find(table.concat(delivery.lines, "\n"), "UI_SC_Expedition_WoodStaminaWaiting", 1, true),
    "the expedition tab refreshes to show the stamina hold while cargo counts stay the same")
local pendingTrap = { tripId = "trap-delivery", summary = {
    kind = "trap_line", tripId = "trap-delivery", trapLinePending = true, items = {}, members = {},
} }
fixture.setPendingReports({ pendingTrap })
local trapWaiting = Planner.viewStructureSignature()
pendingTrap.summary.trapLineReason = "trapper_storage_full_or_unavailable"
local trapBlocked = Planner.viewStructureSignature()
assert(trapBlocked ~= trapWaiting, "trap deliveries refresh on a newly detected storage blocker")
pendingTrap.summary.trapLinePending, pendingTrap.summary.trapLineReason = false, nil
assert(Planner.viewStructureSignature() ~= trapBlocked
        and Planner.viewStructureSignature() ~= trapWaiting,
    "trap completion updates the report despite unchanged generic item counts")
fixture.setDebrief({ kind = "wood", endReason = "forest_no_mature_trees",
    carFailure = { reason = "route_blocked" } })
fixture.setPendingReports({ { tripId = "wood-cargo", summary = {
    kind = "wood", version = 2, tripId = "wood-cargo", requested = 2,
    collected = 1, carried = 0, stored = 0, pending = 1,
    items = { { itemType = "Base.Log", finderName = "Tess Nolan",
        carrierName = "Tess Nolan", reason = "cargo_pending" } }, members = {},
} } })
delivery.lines = {}
Planner.build(delivery, newPanel(400))
local partialWoodText = table.concat(delivery.lines, "\n")
assert(string.find(partialWoodText,"section:UI_SC_Expedition_Debrief",1,true)
    < string.find(partialWoodText,"UI_SC_Expedition_WoodForestEmpty",1,true),
    "the old trip heading precedes its outcome so it cannot read as the active mission's result")
assert(string.find(partialWoodText, "UI_SC_Expedition_WoodForestEmpty", 1, true)
        and string.find(partialWoodText, "UI_SC_Expedition_WoodCargoPending", 1, true)
        and string.find(partialWoodText, "UI_SC_Expedition_WoodLog", 1, true)
        and string.find(partialWoodText, "UI_SC_Expedition_CarFailure", 1, true)
        and not string.find(partialWoodText, "Base.Log", 1, true),
    "partial wood debriefs explain empty woodland and pending cargo with readable log names")
-- A recall is the player's order. The report says so instead of falling
-- through to the generic "stopped before completion, retry" wording.
fixture.setPendingReports({})
for _, case in ipairs({ { "called_off_nearby", "UI_SC_Expedition_ReturnCalledOff" },
    { "radio_return", "UI_SC_Expedition_ReturnRecalled" } }) do
    for _, kind in ipairs({ "wood", "fuel" }) do
        fixture.setDebrief({ kind = kind, endReason = case[1] })
        delivery.lines = {}
        Planner.build(delivery, newPanel(400))
        local recallText = table.concat(delivery.lines, "\n")
        assert(string.find(recallText, case[2], 1, true) and not string.find(recallText, case[1], 1, true),
            kind .. " report explains a " .. case[1] .. " recall: " .. recallText)
    end
end
fixture.setDebrief(nil)
local preparation = { total = 1, ready = 0, members = { { name = "Tess Nolan", stage = "supplies",
    reason = "loadout_seeking_food", assessment = { cargoBagId = "bag:test", cargoBagName = "Hiking Bag", itemName = "Fresh peach",
        supplies = { food = { carried = 0, required = 2 } } } } } }
local packing = newDetail()
Planner.buildDeparturePreparation(packing, newPanel(400), 0, preparation)
local packingText = table.concat(packing.lines, "\n")
assert(string.find(packingText, "UI_SC_Expedition_PreparationFoodSearch", 1, true)
    and string.find(packingText, "UI_SC_Expedition_PreparationCargoBag:Hiking Bag", 1, true)
    and string.find(packingText, "UI_SC_Expedition_PreparationItem:Fresh peach", 1, true)
    and string.find(packingText, "UI_SC_Expedition_PreparationStockFood:0|2", 1, true),
    "preparation names the current search, selected cargo bag and actual ration shortfall")
local priorPackingSignature = Planner.departurePreparationSignature(preparation)
preparation.members[1].assessment.supplies.food.carried = 1
assert(Planner.departurePreparationSignature(preparation) ~= priorPackingSignature,
    "acquiring a ration refreshes preparation even when its stage stays the same")
preparation.members[1].stage, preparation.members[1].reason = "blocked", "loadout_tool_missing"
packing.lines = {}
Planner.buildDeparturePreparation(packing, newPanel(400), 0, preparation)
assert(string.find(table.concat(packing.lines, "\n"), "UI_SC_Expedition_PreparationToolMissing", 1, true),
    "a completed unsuccessful tool search explains missing or broken equipment")
;(function()
    local SC = LivingFellows
    fixture.endTrip()
    local site = { id = "saved-site", label = "Selected destination" }
    local missingPlace, missingCar, extraMember, loadChanged
    SC.ExpeditionTargets = {
        context = function() return {} end,
        validate = function(target)
            if missingPlace then return nil, "map_target_changed" end
            return { kind = target.kind, id = target.id, place = site }
        end,
        reviewFingerprint = function(target) return target.id end,
    }
    SC.Registry.records = function()
        if extraMember then return { record, { id = "sc-extra", actor = {} } } end
        return { record }
    end
    expedition.resolvePlace = function(_, wanted)
        if missingPlace then return nil, "place_no_longer_selectable" end
        assert(wanted == site.id, "Repeat must resolve the selected destination by exact ID")
        return site
    end
    local function preview(_, options)
        if missingCar then return nil, "car_unavailable" end
        return { mode = "local", distance = 18, carSqlId = 11, site = site }
    end
    expedition.previewAtPlace = preview
    expedition.previewAtFishingBank = preview
    expedition.previewDrive = preview
    expedition.previewMapTarget = preview
    expedition.previewWoodCollection = preview
    expedition.previewFuelCollection = preview
    expedition.repeatReadiness = function()
        return loadChanged and { { reason = "pack_space_needed", name = "Tess Nolan" } } or {}
    end
    local dispatches, recorded = 0, nil
    local function accept(rows, options)
        dispatches, recorded = dispatches + 1, options
        assert(rows[1] == record, "Repeat must pass the current actor for the approved leader ID")
        return true
    end
    expedition.startAtPlace = function(rows, placeId, _, options)
        assert(placeId == site.id)
        return accept(rows, options)
    end
    expedition.startAtFishingBank = function(rows, placeId, options)
        assert(placeId == site.id)
        return accept(rows, options)
    end
    expedition.startWoodCollection = accept
    expedition.startFuelCollection = accept
    local detail = newDetail()
    detail.root = gearDetail.root
    function detail:rebuild() end

    local cases = {
        { kind = "scout", intent = "place", placeId = site.id },
        { kind = "search", intent = "map", target = { kind = "search", id = site.id },
            request = { category = "medicine", quantity = 2 } },
        { kind = "fish", intent = "place", placeId = site.id, request = { category = "fish", quantity = 4 } },
        { kind = "wood", intent = "map", target = { kind = "wood", id = site.id }, request = { mode = "full" } },
        { kind = "fuel", intent = "automatic", request = { mode = "car" } },
    }
    for index, plan in ipairs(cases) do
        plan.tripId, plan.crew, plan.leaderId, plan.group = "repeat-" .. index, { id }, id, "alpha"
        plan.doctrine, plan.hours, plan.restock = "close_defense", 8, true
        plan.travelMode, plan.vehicleSqlId, plan.parkingZoneId = "drive", 11, "firehouse-parking"
        fixture.setDebrief({ kind = plan.kind, repeatPlan = plan })
        Planner.onButton(detail, { scExpeditionAction = "repeat", scTripId = plan.tripId })
        local draft = detail.expeditionDraft
        assert(draft.review and draft.preview and dispatches == index - 1
            and draft.vehicleSqlId == 11 and draft.leaderId == id and draft.restockBaseDuty,
            plan.kind .. " opens a prefilled review with zero dispatches")
        Planner.onButton(detail, { scExpeditionAction = "launch" })
        assert(detail.feedbackSuccess and dispatches == index and recorded.turnHomeAfterHours == 8
            and recorded.doctrine == "close_defense" and recorded.restockBaseDuty and recorded.vehicleSqlId == 11
            and (recorded.mapTarget == plan.target)
            and (not plan.request or recorded.request.quantity == plan.request.quantity
                and recorded.request.mode == plan.request.mode and recorded.request.category == plan.request.category),
            plan.kind .. " confirmation reuses the approved choices")
    end
    local scout = cases[1]
    fixture.setDebrief({ kind = "scout", repeatPlan = scout })
    extraMember = true
    Planner.onButton(detail, { scExpeditionAction = "repeat", scTripId = scout.tripId })
    assert(detail.expeditionDraft.review and detail.expeditionDraft.previewError == "repeat_squad_changed"
        and dispatches == 5, "a changed squad is explicit and never substitutes a member")
    extraMember, missingPlace = false, true
    Planner.onButton(detail, { scExpeditionAction = "repeat", scTripId = scout.tripId })
    assert(detail.expeditionDraft.review and not detail.expeditionDraft.preview and dispatches == 5
        and detail.expeditionDraft.placeId == site.id, "a missing destination stays selected for editing")
    missingPlace = false
    Planner.onButton(detail, { scExpeditionAction = "repeat", scTripId = scout.tripId })
    missingCar = true
    Planner.onButton(detail, { scExpeditionAction = "launch" })
    assert(not detail.feedbackSuccess and detail.expeditionDraft.previewError == "car_unavailable"
        and dispatches == 5, "launch rechecks the exact car and refuses a newly missing vehicle")
    local mapTrip = cases[2]
    fixture.setDebrief({ kind = "search", repeatPlan = mapTrip })
    Planner.onButton(detail, { scExpeditionAction = "repeat", scTripId = mapTrip.tripId })
    detail.lines = {}
    Planner.build(detail, newPanel(400))
    assert(table.concat(detail.lines, "\n"):find(
        "UI_SC_Expedition_CannotLeaveReason:UI_SC_Expedition_NoUsableCar", 1, true),
        "a map target with a failed car preflight shows the expedition parking advice")
    missingCar = false
    fixture.setDebrief({ kind = "scout", repeatPlan = scout })
    Planner.onButton(detail, { scExpeditionAction = "repeat", scTripId = scout.tripId })
    loadChanged = true
    Planner.onButton(detail, { scExpeditionAction = "launch" })
    assert(not detail.feedbackSuccess and detail.expeditionDraft.repeatReadiness[1].reason == "pack_space_needed"
        and dispatches == 5, "a change in readiness brings the updated review back before dispatch")
end)()

;(function()
    local SC = LivingFellows
    local area = { id = "camp-parking", name = "Camp parking" }
    local line, routeFailure = nil, "trap_line_too_far_from_road"
    local launches, previewCount = {}, 0
    local currentTime = 0
    SC.GameplayUtil.nowMs = function() return currentTime end
    SC.TrapLineWork = {}
    SC.BaseLife = { trapLine = function() return line end }
    SC.ExpeditionCar = {
        parkingAreas = function() return { area } end,
        parkedCars = function(zoneId)
            assert(zoneId == nil or zoneId == area.id)
            return { { name = "Station wagon", zone = area, seats = 4, sqlId = 71 } }
        end,
        setPreference = function(group, zoneId, sqlId)
            assert(group == "alpha" and zoneId == area.id and (sqlId == nil or sqlId == 71))
        end,
    }
    expedition.trapLineCandidates = function(leaderId)
        assert(leaderId == id)
        return { { id = "woods", label = "Woodland", distance = 160 } }
    end
    expedition.previewTrapLine = function(rows, mode, targetId, options)
        assert(rows[1] == record)
        assert(line and mode == "check" and targetId == nil
            or not line and mode == "set" and targetId == "woods")
        if options.travelMode == "straight" then
            return { mode = "straight", distance = 160, site = { label = "Woodland" } }
        end
        previewCount = previewCount + 1
        if routeFailure then return nil, routeFailure end
        return { mode = "road", distance = 145, carSqlId = 71, carName = "Station wagon", offRoadEnd = 19 }
    end
    expedition.startTrapLine = function(rows, mode, targetId, options)
        assert(rows[1] == record)
        launches[#launches + 1] = { mode = mode, targetId = targetId, options = options }
        return true
    end
    local detail = newDetail()
    detail.tab, detail.root = "expeditions", gearDetail.root
    detail.expeditionDraft = { kind = "trap_set", group = "alpha", leaderId = id,
        travelMode = "drive", hours = 2, style = "stealth" }
    local panelWidth = 360
    function detail:rebuild()
        self.lines, self.panel = {}, newPanel(panelWidth)
        Planner.build(self, self.panel)
    end
    local function child(value)
        for index, widget in ipairs(detail.panel.children) do
            if widget.scField == value or widget.scExpeditionAction == value then return widget, index end
        end
    end
    local function position(field)
        local control, index = child(field)
        assert(control, field)
        return index
    end
    local function select(field, value)
        local combo = assert(child(field), field)
        for index, option in ipairs(combo.options) do
            if option.data.value == value then
                combo.selected = index
                combo.onChange(combo.target, combo)
                return
            end
        end
        error("missing choice " .. field)
    end
    local function review()
        assert(not child("start_trap_line"), "the editor only offers review")
        Planner.onButton(detail, assert(child("review")))
        assert(detail.expeditionDraft.review and child("edit") and child("start_trap_line"),
            "review offers sending and editing")
    end
    detail:rebuild()
    assert(child("trapTravelMode").selected == 1 and not child("vehicleSqlId"),
        "Trap Line defaults to Walk even when the other expedition draft was set to Drive")
    select("trapForestId", "woods")
    assert(position("kind") < position("group") and position("group") < position("leaderId")
        and position("leaderId") < position("trapTravelMode")
        and position("trapTravelMode") < position("trapForestId")
        and position("trapForestId") < position("hours") and position("style") < position("review"),
        "setup follows task, crew, travel, destination and trip settings")
    review()
    assert(string.find(table.concat(detail.lines, "\n"), "UI_SC_Expedition_SetTrapLine|UI_SC_Select_GroupAlpha", 1, true),
        "review names the task and squad using their interface labels")
    assert(child("edit").y == child("start_trap_line").y
        and child("edit").x + child("edit").width < child("start_trap_line").x,
        "review actions sit together without overlapping")
    panelWidth = 132
    detail:rebuild()
    assert(child("edit").y > child("start_trap_line").y, "review actions stack in a narrow panel")
    panelWidth = 360
    detail:rebuild()
    Planner.onButton(detail, assert(child("start_trap_line")))
    assert(#launches == 1 and previewCount == 0 and launches[1].mode == "set"
        and launches[1].targetId == "woods" and launches[1].options.travelMode == "straight"
        and launches[1].options.vehicleSqlId == nil, "walking Set launches without a car preview")

    select("trapTravelMode", "drive")
    assert(child("parkingZoneId") and child("vehicleSqlId") and not child("start_trap_line")
        and string.find(table.concat(detail.lines, "\n"), "UI_SC_Expedition_TrapLineRoadAccess", 1, true),
        "a Set destination beyond the last permitted road stop gives a useful reason instead of Launch")
    Planner.onButton(detail, { scExpeditionAction = "start_trap_line" })
    assert(#launches == 1 and not detail.feedbackSuccess, "a stale Launch click cannot bypass a failed preview")
    routeFailure = "fuel_insufficient"
    Planner.onButton(detail, assert(child("refresh_cars")))
    assert(not child("review") and table.concat(detail.lines, "\n"):find(
        "UI_SC_Expedition_CannotLeaveReason:UI_SC_Expedition_CarNeedsFuel", 1, true),
        "the trap-line editor shows the car preflight's fuel advice before Review")
    routeFailure = nil
    Planner.onButton(detail, assert(child("refresh_cars")))
    review()
    assert(string.find(table.concat(detail.lines, "\n"), "UI_SC_Expedition_TrapLineWalkFromCar:19", 1, true),
        "refresh reports the approved final walking leg")
    Planner.onButton(detail, assert(child("start_trap_line")))
    assert(launches[2].options.vehicleSqlId == 71, "automatic Set dispatch pins the previewed car")

    line = { anchor = { x = 1030, y = 1320 }, sites = { {} } }
    routeFailure = "trap_line_camp_unavailable"
    detail:rebuild()
    assert(detail.expeditionDraft.kind == "trap_check" and not child("start_trap_line"),
        "switching to the saved line requires a new Check route preview")
    currentTime, routeFailure = 200, nil
    assert(Planner.refreshZoom(detail) == false, "a return to camp automatically refreshes a pending preview")
    select("parkingZoneId", area.id)
    assert(string.find(child("vehicleSqlId").options[2].label, "UI_SC_Expedition_CarOptionInArea", 1, true),
        "filtered cars omit the parking area already selected above")
    select("vehicleSqlId", 71)
    review()
    Planner.onButton(detail, assert(child("start_trap_line")))
    assert(launches[3].mode == "check" and launches[3].targetId == nil
        and launches[3].options.travelMode == "drive" and launches[3].options.vehicleSqlId == 71
        and launches[3].options.parkingZoneId == area.id, "Check dispatches to the saved line by the selected car")
    select("trapTravelMode", "straight")
    review()
    Planner.onButton(detail, assert(child("start_trap_line")))
    assert(launches[4].mode == "check" and launches[4].options.travelMode == "straight"
        and launches[4].options.parkingZoneId == nil and launches[4].options.vehicleSqlId == nil,
        "switching back to Walk leaves parked-car preferences out of the trip")

    local pendingPulse, cancelled, terminal = nil, 0, nil
    LivingFellows.Scheduler = {
        register = function(name, _, _, callback, options)
            assert(name == "expedition-planner" and options.continuations)
            pendingPulse = callback
            return true
        end,
        unregister = function(name)
            assert(name == "expedition-planner")
            pendingPulse = nil
        end,
    }
    LivingFellows.ExpeditionRoute = {
        newLaunchPreparation = function() return {} end,
        withPreparation = function(scope, callback, owner)
            if not scope.attempted then
                scope.attempted, scope.pending = true, true
                return false, "DATA_NOT_READY"
            end
            return callback(owner)
        end,
        advanceLaunchPreparation = function(scope)
            if scope.pending then
                scope.pending = nil
                return true, terminal
            end
            return true
        end,
        cancelLaunchPreparation = function()
            cancelled = cancelled + 1
        end,
    }
    Planner.onButton(detail, { scExpeditionAction = "review" })
    assert(child("cancel_launch") and pendingPulse, "explicit Review queues a cancellable scheduler job")
    pendingPulse()
    assert(child("cancel_launch") and not child("start_trap_line"), "pending Review stays busy across a slice")
    Planner.onButton(detail, assert(child("cancel_launch")))
    assert(not pendingPulse and cancelled == 1 and #launches == 4, "Cancel clears the Review job")
    Planner.onButton(detail, { scExpeditionAction = "review" })
    pendingPulse()
    pendingPulse()
    assert(child("start_trap_line") and not pendingPulse, "completed Review restores ordinary review actions")
    local launchButton = assert(child("start_trap_line"))
    Planner.onButton(detail, launchButton)
    Planner.onButton(detail, launchButton)
    assert(#launches == 4 and child("cancel_launch"), "double click stays pending and sends no extra order")
    pendingPulse()
    pendingPulse()
    assert(#launches == 5 and not pendingPulse, "one ordinary launch commits after preparation")
    Planner.onButton(detail, { scExpeditionAction = "review" })
    pendingPulse()
    pendingPulse()
    Planner.onButton(detail, assert(child("start_trap_line")))
    pendingPulse()
    terminal = "street_read_failed"
    pendingPulse()
    assert(#launches == 5 and not pendingPulse and not detail.feedbackSuccess,
        "a terminal planning error cancels before retrying the public dispatch")
    local scheduler, route = LivingFellows.Scheduler, LivingFellows.ExpeditionRoute
    LivingFellows.Scheduler, LivingFellows.ExpeditionRoute = nil, nil
    if detail.expeditionDraft.review then Planner.onButton(detail, { scExpeditionAction = "edit" }) end

    select("kind", "fish")
    select("travelMode", "straight")
    select("kind", "fuel")
    assert(not child("travelMode") and child("vehicleSqlId"), "fuel always shows its required car")
    select("kind", "fish")
    assert(detail.expeditionDraft.travelMode == "straight" and not child("vehicleSqlId"),
        "a mandatory fuel car does not change the ordinary walking choice")

    local files = {}
    getModStorage = function()
        return {
            exists = function(_, path) return files[path] ~= nil end,
            reader = function(_, path)
                local source = files[path]
                if not source then return nil end
                local offset = 1
                return { close = function() end, readLine = function()
                    if offset > #source then return nil end
                    local last = source:find("\n", offset, true) or #source + 1
                    local text = source:sub(offset, last - 1)
                    offset = last + 1
                    return text
                end }
            end,
            writer = function(_, path)
                return { close = function() end,
                    write = function(_, text) files[path] = text end }
            end,
        }
    end
    local entry, confirm
    ISTextBox = { new = function(_, _, _, _, _, _, _, _, callback)
        return {
            initialise = function() end,
            setValidateFunction = function() end,
            setValidateTooltipText = function() end,
            addToUIManager = function()
                entry = function(value)
                    callback(nil, { internal = "OK", parent = {
                        entry = { getText = function() return value end },
                    } })
                end
            end,
        }
    end }
    SC.UI.confirmBaseAction = function(_, callback)
        confirm = callback
        return true
    end
    local function press(action)
        Planner.onButton(detail, assert(child(action), action))
    end
    local function writeNamed(action, name)
        entry = nil
        press(action)
        assert(entry, "preset names use the text entry dialog")
        entry(name)
    end
    local function saw(key)
        for _, value in ipairs(detail.lines) do
            if value == key then return true end
        end
        return false
    end
    local draft = detail.expeditionDraft
    assert(position("presets") < position("kind"), "Presets precedes the task")
    press("presets")
    assert(not child("kind") and not child("launch"), "preset manager replaces the editor")
    draft.travelMode, draft.quantity, draft.hours, draft.style = "drive", 8, 12, "close_defense"
    draft.restockBaseDuty, draft.parkingZoneId, draft.vehicleSqlId = true, "world-A-parking", 1967
    draft.placeId, draft.mapTarget, draft.leaderId = "world-A-bank", { id = "world-A-map" }, "world-A-crew"
    draft.review, draft.preview = true, { carSqlId = 1967 }
    writeNamed("preset_save", "  Fishing run  ")
    assert(detail.feedbackSuccess and detail.expeditionPresetName == "Fishing run")
    writeNamed("preset_save", "fIsHiNg RuN")
    assert(detail.feedback == "UI_SC_Expedition_PresetDuplicateName")
    writeNamed("preset_save", "\tBad")
    assert(detail.feedback == "UI_SC_Expedition_PresetBadName")
    writeNamed("preset_save", string.rep("x", 49))
    assert(detail.feedback == "UI_SC_Expedition_PresetBadName")
    writeNamed("preset_save", "   ")
    assert(detail.feedback == "UI_SC_Expedition_PresetBadName")
    local fishData = ""
    for _, content in pairs(files) do fishData = fishData .. content end
    assert(fishData:find("Fishing run\tfish\tdrive\t12\tclose_defense\t1\t\t8", 1, true))
    for _, localValue in ipairs({ "world-A-parking", "1967", "world-A-crew", "world-A-bank", "world-A-map" }) do
        assert(not fishData:find(localValue, 1, true), "preset leaked " .. localValue)
    end

    local jobs = {
        { "search", "A Supplies", "straight", "medicine", 4, "A Supplies\tsearch\tstraight\t12\tclose_defense\t1\tmedicine\t4" },
        { "scout", "b Scout", "road", nil, nil, "b Scout\tscout\troad\t12\tclose_defense\t1\t\t" },
        { "wood", "c Wood", "drive", nil, "full", "c Wood\twood\tdrive\t12\tclose_defense\t1\t\tfull" },
        { "fuel", "d Fuel", nil, nil, "car", "d Fuel\tfuel\t\t12\tclose_defense\t1\t\tcar" },
        { "trap_set", "e Set", "drive", nil, nil, "e Set\ttrap_set\tdrive\t12\tclose_defense\t1\t\t" },
        { "trap_check", "f Check", "straight", nil, nil, "f Check\ttrap_check\tstraight\t12\tclose_defense\t1\t\t" },
        { "forage", "g Forage", "road", "medicinal", nil, "g Forage\tforage\troad\t12\tclose_defense\t1\tmedicinal\t" },
    }
    for _, job in ipairs(jobs) do
        draft.kind = job[1]
        draft.travelMode, draft.trapTravelMode, draft.category = job[3], job[3], job[4]
        draft.forageFocus = job[1] == "forage" and job[4] or nil
        draft.quantity, draft.woodQuantity, draft.fuelQuantity = job[5], job[5], job[5]
        writeNamed("preset_save", job[2])
        assert(detail.feedbackSuccess, job[1])
        local matched = false
        for _, content in pairs(files) do
            if content:find(job[6], 1, true) then matched = true end
        end
        assert(matched, "incorrect portable fields for " .. job[1])
    end
    local choices = assert(child("presetName")).options
    assert(choices[2].data.value == "A Supplies" and choices[3].data.value == "b Scout"
        and choices[#choices - 1].data.value == "Fishing run"
        and choices[#choices].data.value == "g Forage", "the catalog sorts names case-insensitively")
    select("presetName", "A Supplies")
    writeNamed("preset_rename", "Fishing run")
    assert(detail.feedback == "UI_SC_Expedition_PresetDuplicateName")
    writeNamed("preset_rename", "A Medicine")
    assert(detail.expeditionPresetName == "A Medicine")
    draft.kind, draft.travelMode = "search", "straight"
    assert(not draft.fillPacks, "legacy search drafts default to leaving at the quota")
    draft.category, draft.quantity, draft.hours = "medicine", 2, 4
    draft.fillPacks = true
    press("preset_update")
    assert(confirm, "updating a preset requires confirmation")
    confirm()
    assert(detail.feedbackSuccess)
    local packed = false
    for _, content in pairs(files) do
        if content:find("A Medicine\tsearch\tstraight\t4\tclose_defense\t1\tmedicine\t2\t1", 1, true) then
            packed = true
        end
    end
    assert(packed, "the search preset writes the enabled packing option")
    select("presetName", "b Scout")
    confirm = nil
    press("preset_delete")
    assert(confirm and child("preset_use"), "deleting a preset requires confirmation")
    confirm()
    assert(detail.feedbackSuccess and not child("preset_use"))

    local camp = { id = "current-camp" }
    SC.BaseLife.active = function() return camp end
    SC.BaseLife.isInside = function() return true end
    local placeCandidates = expedition.placeCandidates
    expedition.placeCandidates = function() return {} end
    select("presetName", "A Medicine")
    press("preset_use")
    assert(detail.expeditionDraft.fillPacks == true, "loading the named search preset restores packing")
    draft = detail.expeditionDraft
    press("presets")
    expedition.placeCandidates = placeCandidates
    line = { id = "current-line", anchor = { x = 1030, y = 1320, z = 0 },
        sites = { { x = 1031, y = 1320, z = 0 } } }
    select("presetName", "e Set")
    press("preset_use")
    assert(detail.expeditionDraft == draft and detail.feedback == "UI_SC_Expedition_PresetTrapAlreadySet",
        "Set cannot replace the current draft at a camp with a line")
    select("presetName", "f Check")
    press("preset_use")
    assert(detail.expeditionDraft ~= draft and detail.expeditionDraft.kind == "trap_check")
    review()
    assert(detail.expeditionDraft.presetTrapReview)
    line.sites[1].x = 1032
    local oldReview = detail.expeditionDraft.presetTrapReview
    assert(not Planner.refreshZoom(detail), "changed trap geometry requests a rebuild while reviewing")
    assert(detail.expeditionDraft.presetTrapReview == oldReview)
    local launchesBefore = #launches
    press("start_trap_line")
    assert(#launches == launchesBefore and not detail.expeditionDraft.review and not child("start_trap_line"),
        "a stale Check action cannot use a changed line")
    review()

    terminal = nil
    LivingFellows.Scheduler, LivingFellows.ExpeditionRoute = scheduler, route
    press("start_trap_line")
    pendingPulse()
    line.sites[1].x = 1033
    pendingPulse()
    assert(#launches == launchesBefore and not detail.expeditionDraft.review
        and detail.feedback == "UI_SC_Expedition_CannotLeaveReason:UI_SC_Expedition_PresetTrapLineChanged",
        "a changed line cannot dispatch after asynchronous preparation")
    LivingFellows.Scheduler, LivingFellows.ExpeditionRoute = nil, nil
    review()
    line = nil
    detail:rebuild()
    assert(detail.expeditionDraft.kind == "trap_check" and not child("review")
        and saw("UI_SC_Expedition_TrapLineMissing"), "Check never turns into Set after applying a preset")
    press("presets")
    select("presetName", "e Set")
    press("preset_use")
    assert(detail.expeditionDraft.kind == "trap_set" and detail.expeditionDraft.trapTravelMode == "drive"
        and not detail.expeditionDraft.trapForestId and not child("start_trap_line"))
    assert(detail.expeditionDraft.group == "alpha" and detail.expeditionDraft.leaderId == id)

    local bank = { id = "world-B-bank", label = "New water" }
    local fishingDispatches = 0
    expedition.fishingBankCandidates = function() return { bank } end
    expedition.previewDrive = function(team, place, fishing, zoneId, carId)
        assert(team[1] == record and place == bank and fishing and zoneId == area.id and carId == 71)
        return { mode = "road", distance = 280, carSqlId = carId }
    end
    expedition.startAtFishingBank = function(team, placeId, options)
        fishingDispatches = fishingDispatches + 1
        assert(team[1] == record and placeId == bank.id and options.vehicleSqlId == 71)
        assert(options.request.category == "fish" and options.request.quantity == 8)
        assert(options.turnHomeAfterHours == 12 and options.doctrine == "close_defense"
            and options.restockBaseDuty == true)
        return true
    end
    detail.expeditionDraft.vehicleSqlId, detail.expeditionDraft.parkingZoneId = 1967, "world-A-parking"
    detail.expeditionDraft.repeatTripId, detail.expeditionDraft.repeatCrew = "previous-trip", { "world-A-crew" }
    press("presets")
    select("presetName", "Fishing run")
    press("preset_use")
    local fishing = detail.expeditionDraft
    assert(fishing.kind == "fish" and fishing.travelMode == "drive" and fishing.leaderId == id)
    assert(not fishing.vehicleSqlId and not fishing.parkingZoneId and not fishing.placeId
        and not fishing.mapTarget and not fishing.review and not fishing.repeatTripId and not fishing.repeatCrew)
    Planner.onButton(detail, { scExpeditionAction = "launch" })
    assert(fishingDispatches == 0 and not detail.feedbackSuccess, "a new preset cannot dispatch before review")
    select("parkingZoneId", area.id)
    select("vehicleSqlId", 71)
    select("placeId", bank.id)
    Planner.onButton(detail, { scExpeditionAction = "launch" })
    assert(fishingDispatches == 0 and not detail.feedbackSuccess, "selection alone cannot dispatch a loaded preset")
    press("review")
    press("launch")
    assert(fishingDispatches == 1 and detail.feedbackSuccess, "Review and Start dispatch the current world's fishing trip")

    press("presets")
    select("presetName", "g Forage")
    press("preset_use")
    local forage = detail.expeditionDraft
    assert(forage.kind == "forage" and forage.travelMode == "road" and forage.forageFocus == "medicinal"
        and not forage.mapTarget and not forage.review, "foraging focus survives applying a portable preset")

    expedition.placeCandidates = function() return {} end
    select("kind", "search")
    local function quantities()
        local values = {}
        for index, option in ipairs(assert(child("quantity")).options) do
            values[index] = tostring(option.data.value)
        end
        return table.concat(values, ",")
    end
    assert(#assert(child("category")).options == 7 and quantities() == "1,2,4,8",
        "ordinary Search retains its exact category and quantity choices")
    assert(SC.SupplyCategories.add({
        id = "test.planner:herbs", label = "Find herbs", items = { "Base.Garlic" }, maxQuantity = 16,
    }))
    local leavesKey, locale = "UI_Test_FindLeaves", "EN"
    SCBridge.addonEnglishText = function(key)
        if key == leavesKey then return "Find leaves" end
    end
    SCBridge.addonLocaleText = function(key)
        if key ~= leavesKey then return nil end
        if locale == "EN" then return "Find leaves" end
        if locale == "PTBR" then return "Procurar folhas" end
    end
    SCBridge.addonTextLanguage = function() return locale end
    local leavesLabel = assert(SC.AddonText.copy({ translate = leavesKey }, 48))
    assert(SC.SupplyCategories.add({
        id = "test.planner:leaves", label = leavesLabel, items = { "Base.Garlic" }, maxQuantity = 3,
    }))
    leavesLabel.translate = "UI_Test_ChangedAfterAdmission"
    detail:rebuild()
    local categories = assert(child("category")).options
    assert(#categories == 9 and categories[8].data.value == "test.planner:herbs"
        and categories[8].label == "Find herbs" and categories[9].data.value == "test.planner:leaves"
        and categories[9].label == "Find leaves",
        "a category registered after planner loading appends its literal label to the live selector")
    select("category", "test.planner:herbs")
    assert(quantities() == "1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16",
        "an added search exposes every quantity in its registered range")
    select("quantity", 16)
    press("presets")
    writeNamed("preset_save", "Herb run")
    assert(detail.feedbackSuccess and detail.expeditionPresetName == "Herb run",
        "a namespaced Search can save a quantity above the stock maximum")
    local saved
    for _, content in pairs(files) do
        if content:find("test.planner:herbs\t16", 1, true) then saved = true end
    end
    assert(saved, "a Search preset persists the namespaced category and its added quantity")
    press("preset_use")
    local herbs = detail.expeditionDraft
    assert(herbs.kind == "search" and herbs.category == "test.planner:herbs"
        and herbs.quantity == 16 and not herbs.review and child("quantity").selected == 16,
        "a saved namespaced Search restores its valid quantity and still needs review")
    select("category", "test.planner:leaves")
    assert(herbs.quantity == 3 and quantities() == "1,2,3",
        "switching to a smaller added category clamps the previously selected quantity")
    local englishSignature = Planner.viewStructureSignature()
    locale = "PTBR"
    assert(Planner.viewStructureSignature() ~= englishSignature,
        "an already-open Search planner refreshes on a locale change")
    detail:rebuild(true)
    local leaves = assert(child("category"))
    assert(herbs.category == "test.planner:leaves" and herbs.quantity == 3
        and leaves.selected == 9 and leaves.options[9].label == "Procurar folhas",
        "the refreshed combo keeps its category and quantity while displaying the current locale")
    locale = "RU"
    detail:rebuild(true)
    assert(child("category").options[9].label == "Find leaves",
        "the same Search option falls back to English if the locale has no matching key")
    select("category", "food")
    assert(herbs.quantity == 2 and quantities() == "1,2,4,8",
        "leaving an added category restores the familiar stock quantity choices")
    select("category", "test.planner:herbs")
    select("quantity", 16)
    select("kind", "fish")
    assert(herbs.quantity == 8 and quantities() == "1,2,4,8",
        "a fishing trip cannot inherit a quantity above the stock limit")
end)()

LivingFellows.UI.text = originalText
print("SCUI expedition zoom and planner tests passed")
