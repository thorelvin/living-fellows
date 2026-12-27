-- SPDX-License-Identifier: MIT
-- The add-on notebook under More. The panel owns scrolling and the buttons.
local SC = LivingFellows
local Notebook = {}
SC.UINotebook = Notebook

local CONFIRM_MS = 8000
local ENDED = { done = "Done", failed = "Failed", dropped = "Dropped" }
local limits = { title = 64, text = 400, giver = 96, place = 96 }

local function text(key, ...)
    return SC.UI.text("UI_SC_Notebook_" .. key, ...)
end

local function resolve(value, bytes)
    return SC.AddonText.resolve(value, bytes) or SC.StableValue.addonTextKey(value)
end

local function line(detail, panel, y, value, tooltip, highlight)
    return detail:addInformationLine(panel, y, "UI_SC_Info_Message", value,
        { tooltip = tooltip, highlight = highlight, wrapWords = true })
end

local function mapAllowed()
    return not (SC.ExpeditionMap and SC.ExpeditionMap.session) and SC.CompanionMap
        and ISWorldMap and type(ISWorldMap.IsAllowed) == "function" and ISWorldMap.IsAllowed() == true
end

local function onMap(detail, button)
    if detail.tab ~= "notebook" or not mapAllowed() then return end
    local at = button.scNotebookEntry.at
    SC.CompanionMap.openWorldMap(at.x + .5, at.y + .5, 18)
end

local function updateButton(button, label, tooltip, enabled)
    if button.scNotebookLabel ~= label then
        button:setTitle(SC.UI.fitText(UIFont.Small, label, math.max(40, button:getWidth() - 16)))
        button.scNotebookLabel = label
    end
    button.tooltip = tooltip or label
    button:setEnable(enabled)
end

local function onDrop(detail, button)
    if detail.tab ~= "notebook" then return end
    local row, now = button.scNotebookEntry, SC.GameplayUtil.nowMs()
    local confirm = detail.notebookConfirm
    if confirm and confirm.created == row.created and now < confirm.untilMs then
        detail.notebookConfirm = nil
        SC.Quests.drop(row.owner, row.name, row.created)
        detail:rebuild(true)
    else
        detail.notebookConfirm = { created = row.created, untilMs = now + CONFIRM_MS }
        Notebook.refresh(detail)
    end
end

local function addButton(detail, panel, y, row, action, metrics)
    local button = ISButton:new(8, y, panel:getWidth() - 28, metrics.buttonHeight, "", detail,
        action == "map" and onMap or onDrop)
    button:initialise()
    SC.UI.makeButtonTranslucent(button)
    button.scNotebookEntry = row
    button.scNotebookAction = action
    panel:addChild(button)
    return y + metrics.buttonHeight + 4
end

function Notebook.leave(detail)
    if not detail.notebookConfirm then return end
    detail.notebookConfirm = nil
    for _, button in ipairs(detail.content and detail.content.childrenInOrder or {}) do
        if button.scNotebookAction == "drop" then updateButton(button, text("Drop"), nil, true) end
    end
end

function Notebook.hasEntries()
    return SC.Quests ~= nil and SC.Quests.hasVisible()
end

function Notebook.capture(detail)
    detail.notebookRevision = SC.Quests and SC.Quests.revision()
    detail.notebookLocale = SC.AddonText and SC.AddonText.localeToken()
end

function Notebook.refresh(detail)
    local revision = SC.Quests and SC.Quests.revision()
    if detail.tab == "more" then
        return detail.notebookRevision == revision
    end
    if detail.notebookRevision ~= revision or detail.notebookLocale ~= SC.AddonText.localeToken() then
        return false
    end
    local confirm = detail.notebookConfirm
    if confirm and SC.GameplayUtil.nowMs() >= confirm.untilMs then
        Notebook.leave(detail)
        confirm = nil
    end
    local allowed = mapAllowed()
    for _, button in ipairs(detail.content and detail.content.childrenInOrder or {}) do
        if button.scNotebookAction == "map" then
            updateButton(button, text("Map"), not allowed and text("MapUnavailable") or nil, allowed == true)
        elseif button.scNotebookAction == "drop" then
            local armed = confirm and confirm.created == button.scNotebookEntry.created
            updateButton(button, text(armed and "DropConfirm" or "Drop"), nil, true)
        end
    end
    return true
end

local function openRow(detail, panel, y, row, metrics)
    local title = resolve(row.title, limits.title)
    y = line(detail, panel, y, title, text("From", row.displayName), true)
    if row.text then y = line(detail, panel, y, resolve(row.text, limits.text)) end
    if row.giver then y = line(detail, panel, y, text("Giver", resolve(row.giver, limits.giver))) end
    if row.place then y = line(detail, panel, y, text("Place", resolve(row.place, limits.place))) end
    for _, step in ipairs(row.steps or {}) do
        y = line(detail, panel, y, text(step.done and "StepDone" or "Step", resolve(step.text, 120)))
    end
    if row.at then y = addButton(detail, panel, y, row, "map", metrics) end
    if row.canDrop then y = addButton(detail, panel, y, row, "drop", metrics) end
    return y + 6
end

function Notebook.build(detail, panel)
    local metrics = detail.metrics or SC.UI.layoutMetrics()
    local y = detail:addMoreNavigation(panel, 7, "UI_SC_Tab_Notebook")
    local open, ended = {}, {}
    if SC.Quests then open, ended = SC.Quests.visible() end
    y = detail:addSection(panel, y, "UI_SC_Notebook_Open")
    if #open == 0 then y = line(detail, panel, y, text("Empty")) end
    for _, row in ipairs(open) do y = openRow(detail, panel, y, row, metrics) end
    if #ended > 0 then y = detail:addSection(panel, y, "UI_SC_Notebook_Ended") end
    for _, row in ipairs(ended) do
        local label = text(ENDED[row.state], resolve(row.title, limits.title))
        local fit = SC.UI.fitText(UIFont.Small, label, math.max(80, panel:getWidth() - 32))
        y = line(detail, panel, y, fit, label .. "\n" .. text("From", row.displayName))
    end
    Notebook.capture(detail)
    Notebook.refresh(detail)
    return y
end

return Notebook
