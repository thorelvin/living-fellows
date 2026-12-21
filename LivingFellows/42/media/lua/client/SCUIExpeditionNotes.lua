-- SPDX-License-Identifier: MIT
require "ISUI/Maps/ISWorldMap"
require "ISUI/ISTextBox"
require "SCContextMenu"
require "SCExpeditionNotes"

LivingFellows = LivingFellows or {}
local SC = LivingFellows
local UI = {}
SC.ExpeditionNotesUI = UI

local taskStyle = {
    scout = { "Scouted", "+", .94, .78, .44 },
    search = { "Searched", "X", .98, .76, .43 },
    fish = { "Fishing", "~", .61, .85, .98 },
    wood = { "Wood", "W", .67, .88, .64 },
    forage = { "Forage", "*", .77, .91, .54 },
    fuel = { "Fuel", "F", .94, .78, .55 },
    trap_set = { "Trap", "T", .86, .76, .97 },
    trap_check = { "Trap", "T", .86, .76, .97 },
}

local factLabels = {
    { "containersSearched", "Containers" }, { "itemsTaken", "Items" },
    { "poisonDiscarded", "PoisonDiscarded" },
    { "remaining", "Remaining" }, { "visibleSquares", "Observed" },
    { "visibleThreats", "Threats" }, { "catches", "Catches" },
    { "casts", "Casts" }, { "logsCut", "LogsCut" }, { "logsTaken", "LogsTaken" },
    { "litersCollected", "FuelTaken" }, { "trapsPlaced", "TrapsPlaced" },
    { "trapsChecked", "TrapsChecked" }, { "trapsRebaited", "TrapsRebaited" },
    { "trapCatches", "TrapCatches" },
}
local filters = { "All", "Revisit", "Warnings" }
local selectedFilter = filters[1]
local MIN_TOOLBAR_WIDTH = 126
local states = setmetatable({}, { __mode = "k" })

local function tr(key, ...)
    return getText("UI_SC_MapNotes_" .. key, ...)
end

local function textWidth(font, text)
    return getTextManager():MeasureStringX(font, text)
end

local function pickerOpen(map)
    local session = SC.ExpeditionMap and SC.ExpeditionMap.session
    return session and session.map == map
end

local function stateFor(map)
    local state = states[map]
    if not state then
        state = {}
        states[map] = state
    end
    return state
end

local function warning(row)
    local facts = row.facts or {}
    return row.status == "blocked" or facts.danger == true or (tonumber(facts.visibleThreats) or 0) > 0
end

function UI.hasRevisit(row)
    if type(row.revisit) ~= "table" then return false end
    for _ in pairs(row.revisit) do return true end
    return false
end

local function matches(row)
    if selectedFilter == "Warnings" then return warning(row) end
    if selectedFilter == "Revisit" then
        return row.pinned or row.status == "partial" or row.status == "observed"
            or (tonumber(row.facts and row.facts.remaining) or 0) > 0
            or (UI.hasRevisit(row) and row.status == "worked"
                and row.task ~= "search")
    end
    return true
end

local function markerStyle(row)
    local style = taskStyle[row.task]
    if not style then return nil end
    if row.status == "blocked" then return "!", .99, .53, .47 end
    if row.task == "search" and row.status ~= "searched" then return "/", 1, .86, .56 end
    return style[2], style[3], style[4], style[5]
end

local function statusFor(row)
    if row.task == "search" and row.status == "partial" then return tr("Status_partialSearch") end
    return tr("Status_" .. row.status)
end

local function titleFor(row)
    return type(row.label) == "string" and row.label ~= "" and row.label
        or tr(taskStyle[row.task][1])
end

local function viewport(map, state, zoom)
    local api, width, height = map.mapAPI, map.width, map.height
    local x1, y1 = api:uiToWorldX(0, 0), api:uiToWorldY(0, 0)
    local x2, y2 = api:uiToWorldX(width, 0), api:uiToWorldY(width, 0)
    local x3, y3 = api:uiToWorldX(0, height), api:uiToWorldY(0, height)
    local x4, y4 = api:uiToWorldX(width, height), api:uiToWorldY(width, height)
    local minX, minY = math.min(x1, x2, x3, x4), math.min(y1, y2, y3, y4)
    local maxX, maxY = math.max(x1, x2, x3, x4), math.max(y1, y2, y3, y4)
    local step = 128
    local bounds = state.bounds
    local revision = SC.ExpeditionNotes.revision()
    if bounds and bounds[1] <= minX and bounds[2] <= minY and bounds[3] >= maxX
        and bounds[4] >= maxY and state.revision == revision and math.abs(zoom - state.queryZoom) < .7 then
        return state.rows, minX, minY, maxX, maxY
    end
    state.bounds = {
        math.floor(minX / step) * step - step, math.floor(minY / step) * step - step,
        math.ceil(maxX / step) * step + step, math.ceil(maxY / step) * step + step,
    }
    local b = state.bounds
    state.revision, state.queryZoom = revision, zoom
    state.rows = SC.ExpeditionNotes.query(b[1], b[2], b[3], b[4])
    return state.rows, minX, minY, maxX, maxY
end

local function markerPriority(row)
    if row.pinned then return 5 end
    if warning(row) then return 4 end
    if row.status == "searched" then return 3 end
    if row.task == "search" then return 2 end
    return 1
end

local function markersFor(map, state)
    local api, width, height = map.mapAPI, map.width, map.height
    local zoom = api:getZoomF()
    local cx, cy = api:getCenterWorldX(), api:getCenterWorldY()
    local axis = api:worldToUIY(cx + 1, cy)
    local revision = SC.ExpeditionNotes.revision()
    local key = table.concat({width, height, cx, cy, zoom, axis, revision, selectedFilter}, "|")
    if state.layoutKey == key then return state.markers end
    local markers, cells = {}, {}
    local grid = zoom < 15 and 42 or zoom < 17 and 29 or 19
    local rows, minX, minY, maxX, maxY = viewport(map, state, zoom)
    local function put(row)
        if not row or row.hidden or not taskStyle[row.task] or not matches(row) then return end
        local worldX, worldY = row.at.x + .5, row.at.y + .5
        if worldX < minX or worldX > maxX or worldY < minY or worldY > maxY then return end
        local x, y = api:worldToUIX(worldX, worldY), api:worldToUIY(worldX, worldY)
        if x < 12 or y < 12 or x > width - 12 or y > height - 12 then return end
        local cell = math.floor(x / grid) .. "," .. math.floor(y / grid)
        local cluster = cells[cell]
        if cluster then
            if markerPriority(row) > markerPriority(cluster.rows[1]) then
                table.insert(cluster.rows, 1, row)
                cluster.x, cluster.y = x, y
            else
                cluster.rows[#cluster.rows + 1] = row
            end
            return
        end
        if #markers >= 192 then return end
        cluster = { x = x, y = y, rows = {row} }
        cells[cell] = cluster
        markers[#markers + 1] = cluster
    end
    local selectedFound = false
    for _, row in ipairs(rows) do
        put(row)
        if row.id == state.selected then selectedFound = true end
    end
    if state.selected and not selectedFound then put(SC.ExpeditionNotes.get(state.selected)) end
    local font = UIFont.Small
    local height = getTextManager():getFontHeight(font) + 3
    for _, marker in ipairs(markers) do
        local row = marker.rows[1]
        local glyph, r, g, b = markerStyle(row)
        marker.label = #marker.rows > 1 and glyph .. " " .. #marker.rows or glyph
        marker.r, marker.g, marker.b = r, g, b
        local width = math.max(19, textWidth(font, marker.label) + 10)
        marker.box = {x = marker.x - width / 2, y = marker.y - height / 2, w = width, h = height}
        for _, member in ipairs(marker.rows) do
            marker.hasWarning = marker.hasWarning or warning(member)
        end
    end
    state.layoutKey, state.markers = key, markers
    return markers
end

local function rect(map, box, alpha, r, g, b)
    map:drawRect(box.x, box.y, box.w, box.h, alpha, r, g, b)
end

local function outline(map, box, alpha, r, g, b)
    map:drawRectBorder(box.x, box.y, box.w, box.h, alpha, r, g, b)
end

local function contains(box, x, y)
    return box and x >= box.x and x < box.x + box.w and y >= box.y and y < box.y + box.h
end

local function drawMarker(map, marker, selectedId)
    local selected, row = false, marker.rows[1]
    if selectedId then
        for _, member in ipairs(marker.rows) do
            if member.id == selectedId then selected = true break end
        end
    end
    local box = marker.box
    rect(map, box, .94, .10, .10, .085)
    if selected then outline(map, {x = box.x - 2, y = box.y - 2, w = box.w + 4, h = box.h + 4}, 1, 1, 1, .9) end
    outline(map, box, .86, marker.r, marker.g, marker.b)
    map:drawTextCentre(marker.label, marker.x, box.y + 1, marker.r, marker.g, marker.b, 1, UIFont.Small)
    if row.pinned then map:drawRect(box.x + box.w - 4, box.y - 2, 4, 4, 1, .99, .87, .52) end
    if marker.hasWarning and row.status ~= "blocked" then
        map:drawRect(box.x, box.y, 4, 4, 1, .99, .53, .47)
    end
end

local function fit(font, value, width)
    if SC.UI and SC.UI.fitText then return SC.UI.fitText(font, value, width) end
    return value
end

local function canRevisit(row)
    return UI.hasRevisit(row)
        and SC.UIExpeditions and SC.UIExpeditions.planRevisit
end

local function editComment(row, state)
    local modal = ISTextBox:new(0, 0, 400, 170, tr("Personal"), row.comment or "", nil,
        function(_, button)
            if button and button.internal == "OK" and button.parent and button.parent.entry then
                local okay, reason = SC.ExpeditionNotes.setComment(row.id, button.parent.entry:getText())
                if okay then state.error = nil
                else state.error = tr(reason == "map_notes_invalid_comment" and "SingleLine" or "Changed") end
            end
        end, 0)
    modal:initialise()
    modal.maxChars = 120
    modal:addToUIManager()
end

local function planRevisit(map, row, state)
    local okay, reason = SC.UIExpeditions.planRevisit(map, row)
    if not okay then
        if reason == "expedition_camp_required" then
            state.error = getText("UI_SC_Expedition_RequiresCamp")
        elseif reason == "expedition_active" then
            state.error = tr("TripActive")
        elseif reason == "map_notes_revisit_changed" then
            state.error = tr("Changed")
        else
            state.error = SC.ExpeditionMap.reason(reason)
        end
    end
end

local function shown(panel)
    return panel and type(panel.isVisible) == "function" and panel:isVisible()
end

local function nativeBounds(map)
    local key, symbols = map.keyUI, map.symbolsUI
    return shown(key) and key.x + key.width + 9 or 14,
        shown(key) and key.y + key.height + 9 or 0,
        shown(symbols) and symbols.x - 9 or map.width - 14
end

local function buildCard(map, state, row, keyRight, keyBottom, symbolsLeft)
    local font = UIFont.Small
    local lineH = getTextManager():getFontHeight(font) + 3
    local width = math.min(330, map.width - 26)
    local x, y = 14, math.max(55, math.floor(map.height * .20))
    local lines = {{titleFor(row), 1, .88, .62}}
    local facts = row.facts or {}
    local glyph = markerStyle(row)
    lines[#lines + 1] = {glyph .. "  " .. statusFor(row), .94, .86, .73}
    if state.error then lines[#lines + 1] = {state.error, 1, .72, .53} end
    if row.leader and row.worldHour then
        lines[#lines + 1] = {tr("Reported", row.leader, math.floor(row.worldHour / 24) + 1)}
    end
    if (row.visitCount or 0) > 1 then lines[#lines + 1] = {tr("Visits", row.visitCount)} end
    local planner = SC.UIExpeditions
    local category = planner and planner.searchCategoryLabel and planner.searchCategoryLabel(facts.searchCategory)
    if row.task == "search" and category then lines[#lines + 1] = {tr("Scope", category)} end
    for _, definition in ipairs(factLabels) do
        local field = definition[1]
        local amount = tonumber(facts[field])
        local showZero = field == "containersSearched" or field == "itemsTaken"
            or field == "catches"
        if amount and (amount > 0 or amount == 0 and showZero) then
            if field == "litersCollected" then amount = string.format("%.1f", amount) end
            lines[#lines + 1] = {tr(definition[2], amount)}
        end
    end
    if type(facts.reason) == "string" and facts.reason ~= "" then
        local reason = getText("UI_SC_State_" .. facts.reason)
        if reason ~= "UI_SC_State_" .. facts.reason then
            lines[#lines + 1] = {reason, 1, .76, .56}
        elseif row.status == "blocked" then
            lines[#lines + 1] = {tr("Blocked"), 1, .76, .56}
        end
    end
    if row.comment and row.comment ~= "" then
        local comment = tr("Comment", row.comment)
        for _, part in ipairs(SC.UI and SC.UI.wrapText
            and SC.UI.wrapText(font, comment, width - 20) or {comment}) do
            lines[#lines + 1] = {part, .88, .93, 1}
        end
    end
    local actions = {
        {row.pinned and "Unpin" or "Pin", function()
            local okay, reason = SC.ExpeditionNotes.setPinned(row.id, not row.pinned)
            if okay then state.error = nil
            else state.error = tr(reason == "map_notes_pin_limit" and "PinLimit" or "Changed") end
        end},
        {row.comment and row.comment ~= "" and "Edit" or "Add", function() editComment(row, state) end},
        {"Hide", function()
            if SC.ExpeditionNotes.hide(row.id) then state.selected, state.error = nil, nil end
        end},
    }
    if canRevisit(row) then
        actions[#actions + 1] = {"Plan", function() planRevisit(map, row, state) end}
    end
    local extraRow = #actions > 3 and 1 or 0
    local fullHeight = 16 + lineH * (#lines + 1 + extraRow)
    if keyBottom > y then
        local besideWidth = symbolsLeft - keyRight
        if keyBottom + fullHeight <= map.height - 49 or besideWidth < 215 then
            y = keyBottom
            if besideWidth < MIN_TOOLBAR_WIDTH then y = y + lineH + 10 end
        else
            x, width = keyRight, math.min(width, besideWidth)
        end
    end
    local maxLines = math.max(2, math.floor((map.height - y - 69) / lineH) - extraRow)
    local count = math.min(#lines, maxLines)
    local card = {x = x, y = y, w = width, h = 16 + lineH * (count + 1 + extraRow)}
    local labels, buttons = {}, {}
    for index = 1, count do
        local line = lines[index]
        labels[index] = {
            value = fit(font, line[1], width - (index == 1 and 42 or 18)),
            x = x + 8, y = y + 6 + (index - 1) * lineH,
            r = line[2] or .91, g = line[3] or .91, b = line[4] or .87,
        }
    end
    local function button(label, x1, y1, w1, callback)
        buttons[#buttons + 1] = {x = x1, y = y1, w = w1, h = lineH,
            label = fit(font, label, w1 - 6), callback = callback}
    end
    button("X", x + width - 23, y + 4, 18, function() state.selected, state.error = nil, nil end)
    local buttonW = math.floor((width - 23) / 3)
    for index, action in ipairs(actions) do
        local bx, by = x + 7, y + 8 + lineH * count
        if index <= 3 then bx = bx + (index - 1) * (buttonW + 4)
        else by = by + lineH + 2 end
        button(tr(action[1]), bx, by, index <= 3 and buttonW or width - 14, action[2])
    end
    return card, labels, buttons
end

local function drawCard(map, state, row, version)
    local keyRight, keyBottom, symbolsLeft = nativeBounds(map)
    local locale = row.task == "search" and SC.AddonText and SC.AddonText.localeToken() or ""
    local key = table.concat({row.id, version, map.width, map.height, keyRight, keyBottom, symbolsLeft,
        state.error or "", locale}, "|")
    if state.cardKey ~= key then
        state.cardKey = key
        state.card, state.labels, state.buttons = buildCard(map, state, row, keyRight, keyBottom, symbolsLeft)
    end
    rect(map, state.card, .95, .105, .105, .09)
    outline(map, state.card, .98, .66, .55, .34)
    for _, label in ipairs(state.labels) do
        map:drawText(label.value, label.x, label.y, label.r, label.g, label.b, 1, UIFont.Small)
    end
    for _, box in ipairs(state.buttons) do
        rect(map, box, .9, .19, .17, .13)
        outline(map, box, .9, .59, .49, .31)
        map:drawTextCentre(box.label, box.x + box.w / 2, box.y + 1, .99, .90, .71, 1, UIFont.Small)
    end
end

local function drawToolbar(map, state, visible)
    local font = UIFont.Small
    local label = tr(visible and "Title" or "Hidden")
    if visible and selectedFilter ~= "All" then label = label .. " - " .. tr(selectedFilter) end
    local left, keyBottom, right = nativeBounds(map)
    local available = right - left
    local width = math.min(textWidth(font, label) + 18,
        available >= MIN_TOOLBAR_WIDTH and available or map.width - 28)
    label = fit(font, label, width - 18)
    local x, y = (map.width - width) / 2, 12
    if available >= MIN_TOOLBAR_WIDTH then x = math.max(left, math.min(x, right - width))
    else x, y = 14, math.max(12, keyBottom) end
    local bar = {x = x, y = y, w = width, h = getTextManager():getFontHeight(font) + 8}
    state.bar = bar
    rect(map, bar, .94, .105, .105, .09)
    outline(map, bar, .95, .68, .56, .35)
    map:drawTextCentre(label, bar.x + bar.w / 2, bar.y + 3, .99, .87, .65, 1, font)
end

function UI.render(map)
    UI.lastDrawCount = 0
    local notes = SC.ExpeditionNotes
    if not notes or not map.mapAPI or (map.playerNum or 0) ~= 0 or pickerOpen(map)
        or (map.symbolsUI and map.symbolsUI.currentTool) then return end
    local state = stateFor(map)
    local visible = notes.visible()
    if visible then
        for _, marker in ipairs(markersFor(map, state)) do
            drawMarker(map, marker, state.selected)
            UI.lastDrawCount = UI.lastDrawCount + 1
        end
    else
        state.selected, state.error, state.markers, state.layoutKey = nil, nil, nil, nil
    end
    local selected = state.selected and notes.get(state.selected)
    if selected and not selected.hidden and taskStyle[selected.task] then
        drawCard(map, state, selected, notes.revision())
    else
        state.cardKey, state.card, state.labels, state.buttons = nil, nil, nil, nil
    end
    drawToolbar(map, state, visible)
end

local function hitMarker(state, x, y)
    for index = #(state.markers or {}), 1, -1 do
        local marker = state.markers[index]
        if contains(marker.box, x, y) then return marker end
    end
end

local function selectRow(state, row)
    state.selected, state.error = row.id, nil
end

function UI.click(map, x, y, nativeMarker)
    if not SC.ExpeditionNotes or (map.playerNum or 0) ~= 0 or pickerOpen(map)
        or (map.symbolsUI and map.symbolsUI.currentTool) then return false end
    local state = states[map]
    if not state then return false end
    if contains(state.bar, x, y) then
        SC.ExpeditionNotes.setVisible(not SC.ExpeditionNotes.visible())
        return true
    end
    if not SC.ExpeditionNotes.visible() then return false end
    for _, box in ipairs(state.buttons or {}) do
        if contains(box, x, y) then box.callback() return true end
    end
    if contains(state.card, x, y) then return true end
    if nativeMarker then return false end
    local marker = hitMarker(state, x, y)
    if not marker then return false end
    local rows = marker.rows
    local nextIndex = 1
    for index, row in ipairs(rows) do
        if row.id == state.selected then nextIndex = index % #rows + 1 break end
    end
    selectRow(state, rows[nextIndex])
    return true
end

function UI.fillContext(map, context, x, y)
    local notes, menu = SC.ExpeditionNotes, SC.ContextMenu
    if not notes or not menu then return false end
    menu.removeOwned(context, function(option)
        return option.scLFContext and option.scExpeditionNotesAction
    end)
    if pickerOpen(map) then return false end
    local state = stateFor(map)
    local group = menu.group(context, "map.notes", tr("Title"))
    for _, option in ipairs(context.options or {}) do
        if option.scMenuKey == "map.notes" then option.scExpeditionNotesAction = true break end
    end
    local visible = notes.visible()
    menu.action(group, "map.notes.visible", tr(visible and "HideLayer" or "ShowLayer"), nil, function()
        notes.setVisible(not visible)
    end)
    for _, filter in ipairs(filters) do
        local option = menu.action(group, "map.notes.filter." .. filter, tr(filter), nil, function()
            selectedFilter = filter
            state.selected, state.error = nil, nil
            notes.setVisible(true)
        end)
        if group.setOptionChecked then group:setOptionChecked(option, visible and selectedFilter == filter) end
    end
    local marker = visible and hitMarker(state, x, y)
    for index, row in ipairs(marker and marker.rows or {}) do
        if index > 12 then break end
        menu.action(group, "map.notes.open." .. row.id, tr("Details", titleFor(row),
            statusFor(row)), nil, function() selectRow(state, row) end)
    end
    return true
end

function UI.open(id, detail)
    local notes = SC.ExpeditionNotes
    local row = notes and notes.get(id)
    if not row or row.hidden then return false, "map_notes_revisit_changed" end
    if SC.ExpeditionMap and SC.ExpeditionMap.session then return false, "map_picker_busy" end
    local map, reason = SC.CompanionMap.openWorldMap(row.at.x + .5, row.at.y + .5, 18)
    if not map then return false, reason end
    notes.setVisible(true)
    selectedFilter = "All"
    local state = stateFor(map)
    state.selected, state.error, state.layoutKey = detail ~= false and id or nil, nil, nil
    return true
end

function UI.closed(map)
    states[map] = nil
    UI.lastDrawCount = 0
end

return UI
