-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local Notes, UI, Planner = SC.ExpeditionNotes, SC.ExpeditionNotesUI, SC.UIExpeditions
local search = {task = "search", siteId = "house", label = "Oak Street house", status = "searched",
    at = {x = 1030, y = 1050, z = 0}, facts = {containersSearched = 3, itemsTaken = 0, visibleThreats = 2, searchCategory = "medicine"},
    revisit = {placeId = "house", travelMode = "road"}}
local scout = {task = "scout", siteId = "house", label = "Oak Street", status = "observed",
    at = {x = 1030, y = 1050, z = 0}, facts = {visibleSquares = 12}}
local fish = {task = "fish", siteId = "bank", label = "Fishing bank", status = "worked",
    at = {x = 1000, y = 1000, z = 0}, facts = {catches = 0, casts = 4}, revisit = {siteId = "bank"}}
local partial = {task = "search", siteId = "garage", label = "Garage", status = "partial",
    at = {x = 1080, y = 1050, z = 0}}
assert(Notes.publishReceipt({tripId = "first", leader = "Ada", observations = {search, scout, fish, partial}}))

UIFont = {Small = "Small"}
function getText(key, ...)
    local label = string.gsub(key, "^UI_SC_MapNotes_", "")
    for _, value in ipairs({...}) do label = label .. " " .. tostring(value) end
    return label
end
local metricsCalls = 0
SC.UI = {text = function(key) return key == "UI_SC_Expedition_Medicine" and "Medicine" or key end}
function getTextManager()
    return {
        MeasureStringX = function(_, _, label)
            metricsCalls = metricsCalls + 1
            return #label * 8
        end,
        getFontHeight = function() return 16 end,
    }
end

local labels = {}
local canShow, shownMap, queries = true, 0, 0
local query = Notes.query
Notes.query = function(...)
    queries = queries + 1
    return query(...)
end
local map = {width = 800, height = 600, playerNum = 0, symbolsUI = {},
    centerX = 1000, centerY = 1000, zoom = 18, closes = 0}
map.mapAPI = {
    getCenterWorldX = function() return map.centerX end,
    getCenterWorldY = function() return map.centerY end,
    getZoomF = function() return map.zoom end,
    uiToWorldX = function(_, x) return map.centerX + (x - 400) / 4 end,
    uiToWorldY = function(_, _, y) return map.centerY + (y - 300) / 4 end,
    worldToUIX = function(_, x) return (x - map.centerX) * 4 + 400 end,
    worldToUIY = function(_, _, y) return (y - map.centerY) * 4 + 300 end,
}
function map:drawRect() end
function map:drawRectBorder() end
function map:drawText(value, x, y) labels[value] = {x = x, y = y} end
function map:drawTextCentre(value, x, y) labels[value] = {x = x, y = y} end
function map:isVisible() return self.visible end
function map:close()
    if self.closeDenied then error("stock close refused") end
    self.closes, self.visible = self.closes + 1, false
end
ISWorldMap = {
    IsAllowed = function() return canShow end,
    ShowWorldMap = function(_, x, y, zoom)
        shownMap = shownMap + 1
        map.centerX, map.centerY, map.zoom = x, y, zoom
        ISWorldMap_instance, map.visible = map, true
    end,
}

local context = {}
SC.ContextMenu = {
    group = function(menu, key, label)
        menu.options = {{scMenuKey = key, scLFContext = true}}
        menu.child = {}
        return menu.child
    end,
    action = function(menu, key, _, _, callback)
        menu[key] = callback
        return {}
    end,
    removeOwned = function() end,
}

UI.render(map)
assert(UI.lastDrawCount == 3 and labels["X 2"] and labels["~"] and labels["/"],
    "completed search must keep the X beside a distinct warning, and nearby reports must cluster")
local previousMeasures = metricsCalls
UI.render(map)
assert(queries == 1 and metricsCalls == previousMeasures + 1, "a stationary map must reuse marker layout")
assert(not UI.click(map, 522, 502, true), "a note marker yields to native map media")
assert(UI.click(map, 522, 502))
labels = {}
UI.render(map)
assert(labels["Oak Street house"] and labels["Containers 3"] and labels["Items 0"] and labels["Threats 2"]
    and labels["Scope Medicine"])
assert(UI.click(map, 522, 502))
labels = {}
UI.render(map)
assert(labels["Oak Street"] and labels["Observed 12"], "repeated marker clicks cycle through grouped reports")
assert(UI.fillContext(map, context, 522, 502))
context.child["map.notes.filter.Warnings"]()
labels = {}
UI.render(map)
assert(UI.lastDrawCount == 1 and labels["X"] and labels["Title - Warnings"])
context.child["map.notes.filter.Revisit"]()
labels = {}
UI.render(map)
assert(UI.lastDrawCount == 3 and labels["/"] and labels["~"] and labels["+"])
assert(UI.click(map, 400, 18, true) and not Notes.visible(), "map media cannot cover the LF toolbar")
UI.render(map)
assert(UI.lastDrawCount == 0)
assert(UI.click(map, 400, 18) and Notes.visible())
map.symbolsUI.currentTool = {}
UI.render(map)
assert(UI.lastDrawCount == 0, "stock symbol editing has precedence")
map.symbolsUI.currentTool = nil
SC.ExpeditionMap = {session = {map = map}}
UI.render(map)
assert(UI.lastDrawCount == 0 and not UI.click(map, 400, 18))
SC.ExpeditionMap.session = nil
canShow = false
assert(not UI.open("search:house") and shownMap == 0)
canShow = true
assert(UI.open("search:house") and shownMap == 1 and map.centerX == 1030.5)
labels = {}
UI.render(map)
assert(labels["Oak Street house"] and labels["Plan"] and labels["X"])
map.keyUI = {x = 10, y = 10, width = 350, height = 380, isVisible = function() return true end}
map.symbolsUI = {x = 693, isVisible = function() return true end}
labels = {}
UI.render(map)
assert(labels["Oak Street house"].x > 360, "when needed the details card fits to the right of the map key")
map.keyUI.height = 220
labels = {}
UI.render(map)
assert(labels["Oak Street house"].x < 40 and labels["Oak Street house"].y > 230,
    "when there is room the same details card moves below the map key")
map.symbolsUI.x = 466
labels = {}
UI.render(map)
assert(labels["Oak Street house"].y > labels["Title"].y + 24, "a narrow toolbar cannot cover the details card")
map.keyUI, map.symbolsUI = nil, {}
labels = {}
UI.render(map)
local pin = Notes.setPinned
Notes.setPinned = function() return false, "map_notes_pin_limit" end
local button = labels["Pin"]
assert(UI.click(map, button.x, button.y + 1, true))
labels = {}
UI.render(map)
assert(labels["PinLimit"], "a rejected pin shows the cap error even over native map media")
Notes.setPinned = pin
local modal
ISTextBox = {
    new = function(_, _, _, _, _, _, _, _, callback)
        modal = {initialise = function() end, addToUIManager = function() end, callback = callback}
        return modal
    end,
}
local comment = Notes.setComment
Notes.setComment = function() return false, "map_notes_invalid_comment" end
button = labels["Add"]
assert(UI.click(map, button.x, button.y + 1))
modal.callback(nil, {internal = "OK", parent = {entry = {getText = function() return "first\nsecond" end}}})
labels = {}
UI.render(map)
assert(labels["SingleLine"], "a rejected comment shows entry-format feedback")
Notes.setComment = comment

local camp, active, exact, applied = true, false, true, 0
local draft = {kind = "scout", group = "alpha", travelMode = "road"}
local detail = {expeditionDraft = draft, rebuild = function() end}
local apply = Planner.applyMapTarget
function getSpecificPlayer() return {} end
SC.UI = {open = function(tab) assert(tab == "expeditions") return {detail = detail} end}
SC.Expedition = {
    current = function() return active end,
    hasCamp = function() return camp end,
}
SC.ExpeditionTargets = {
    context = function(_, mode) return {travelMode = mode} end,
    resolveAtPoint = function(kind, at, ctx, expected)
        assert(kind == "search" and at.x == 1030 and at.y == 1050 and at.z == 0 and ctx.travelMode == "road"
            and expected == "house")
        return {kind = kind, id = exact and "house" or "neighbor"}
    end,
}
Planner.applyMapTarget = function(desiredDetail, target, review, mode)
    assert(desiredDetail == detail and target.id == "house" and review == false and mode == "road")
    applied = applied + 1
    return true
end
local mark = Notes.get("search:house")
camp = false
assert(not Planner.planRevisit(map, mark))
camp, active = true, true
assert(not Planner.planRevisit(map, mark))
active, exact = false, false
assert(not Planner.planRevisit(map, mark))
assert(map.closes == 0 and applied == 0, "failed revalidation must leave the map open")
exact = true
map.closeDenied = true
local reopened, why = Planner.planRevisit(map, mark)
assert(not reopened and why == "map_close_unavailable" and map.closes == 0 and applied == 0,
    "refused close cannot change the planner draft")
map.closeDenied = false
assert(Planner.planRevisit(map, mark) and map.closes == 1 and applied == 1,
    "a revisit must open the normal editable draft without dispatch")
local cases = {
    { task = "scout", at = { x = 1049, y = 1049, z = 0 }, revisit = {placeId = "1000:1000:1020:1020"},
        expected = "1000:1000:1020:1020", x = 1010, y = 1010, mode = "road" },
    { task = "fuel", at = { x = 1090, y = 1090, z = 0 }, revisit = {siteId = "station", x = 1120, y = 1100},
        expected = "station", x = 1120, y = 1100, mode = "drive" },
    { task = "fish", at = { x = 1049, y = 1049, z = 0 }, revisit = {siteId = "bank:1049:1049"},
        expected = "bank:1049:1049", x = 1049, y = 1049, mode = "road" },
}
for _, request in ipairs(cases) do
    draft.travelMode = "road"
    SC.ExpeditionTargets.resolveAtPoint = function(kind, at, ctx, expected)
        assert(kind == request.task and at.x == request.x and at.y == request.y
            and ctx.travelMode == request.mode and expected == request.expected)
        return {kind = kind, id = expected}
    end
    Planner.applyMapTarget = function(_, target, review, mode)
        assert(target.id == request.expected and review == false and mode == request.mode)
        return true
    end
    map.visible = true
    assert(Planner.planRevisit(map, request))
end
Planner.applyMapTarget = apply
SC.ExpeditionTargets.copy = function(value) return value end
SC.ExpeditionTargets.validate = function(target, context)
    assert(context.travelMode == "straight" or context.travelMode == "drive")
    return target
end
draft.kind, draft.travelMode = "search", "straight"
assert(apply(detail, {kind = "fuel", id = "station"}, false, "drive"))
assert(draft.travelMode == "drive" and draft.previousTravelMode == "straight")
assert(apply(detail, {kind = "scout", id = "place"}, false, "drive"))
assert(draft.travelMode == "drive" and draft.previousTravelMode == nil,
    "the requested revisit mode survives leaving the Fuel task")
SC.BaseLife = {trapLine = function() return {id = "trap-line", sites = {{}}} end}
map.visible = true
assert(Planner.planRevisit(map, {task = "trap_set", revisit = {trapTargetId = "trap-line", travelMode = "drive"}}))
assert(draft.kind == "trap_check" and draft.trapTravelMode == "drive")
map.visible = true
assert(Planner.planRevisit(map, {task = "trap_check", revisit = {trapTargetId = "trap-line", travelMode = "straight"}}))
assert(draft.trapTravelMode == "straight")
assert(UI.open("fish:bank"))
labels = {}
UI.render(map)
assert(labels["Catches 0"] and labels["Casts 4"], "a worked fishing bank can report zero caught fish")
SC.Expedition.lastDebrief = function(omitNotesReceipt)
    assert(omitNotesReceipt, "the planner should skip copying note rows out of the debrief")
    return {notesTripId = "first"}
end
local signature = Planner.viewStructureSignature()
assert(Notes.hide("fish:bank") and not UI.open("fish:bank"), "a hidden note cannot reopen through the map API")
assert(signature ~= Planner.viewStructureSignature(), "edits refresh the last debrief map link")
local labelKey, locale = "UI_Test_SearchReportScope", "EN"
SCBridge = SCBridge or {}
SCBridge.addonEnglishText = function(key)
    if key == labelKey then return "Repair supplies" end
end
SCBridge.addonLocaleText = function(key)
    if key ~= labelKey then return nil end
    if locale == "EN" then return "Repair supplies" end
    if locale == "PTBR" then return "Material de reparo" end
end
SCBridge.addonTextLanguage = function() return locale end
local category = "example.notes:repair"
local label = assert(SC.AddonText.copy({ translate = labelKey }, 48))
assert(SC.SupplyCategories.add({ id = category, label = label, items = { "Base.NailsBox" } }))
assert(Notes.publishReceipt({tripId = "localized", leader = "Ada", observations = {{
    task = "search", siteId = "localized", status = "searched",
    at = {x = 1200, y = 1200, z = 0}, facts = {searchCategory = category},
}}}))
assert(SC.CompanionMap.closeWorldMap(map))
assert(UI.open("search:localized"))
labels = {}
UI.render(map)
assert(labels["Scope Repair supplies"], "report scope starts with the English label")
locale = "PTBR"
labels = {}
UI.render(map)
assert(labels["Scope Material de reparo"] and not labels["Scope Repair supplies"],
    "a locale change refreshes the already-open map card without changing the report")
locale = "RU"
labels = {}
UI.render(map)
assert(labels["Scope Repair supplies"], "map report uses English when the current scope label is missing")
assert(Notes.export().rows["search:localized"].facts.searchCategory == category,
    "the save-owned map report carries the category ID")
UI.closed(map)
print("EXPEDITION_NOTES_MAP_PASS")
