-- SPDX-License-Identifier: MIT
-- The window that asks how a brand-new world begins (API 1.4 lf.scenarios):
-- one row per add-on story and a last one for no story, the picked row's
-- description beside them, and one button that answers for good.
--
-- It opens from the runtime's one-second task, which stands still while the
-- game is paused, so it comes after the game's own Survival Guide is closed.
-- While it is open the world is paused and the window takes the mouse, the
-- keys and the gamepad. Only the key for the game's own menu passes (Start
-- on a gamepad), so the player can always leave; without an answer the
-- question comes back with the window, or at the next load.
require "ISUI/ISPanelJoypad"
require "ISUI/ISScrollingListBox"
require "ISUI/ISButton"
require "SCUIFormat"
require "SCScenarios"
local SC = LivingFellows
local UI = {}
SC.ScenarioUI = UI

-- The box's usual width (wider with a larger font), the margin kept around
-- it, padding, the gap between parts, a row's and a button's inner padding,
-- and the room kept for the list's scroll bar.
local WIDTH, MARGIN, PAD, GAP, ROW_PAD, BUTTON_PAD, SCROLL = 760, 40, 14, 6, 7, 6, 18
local LINES_WIDE, LINES_TALL, LIST_SHARE = 42, 9, .38
local COLORS = {
    background = { .055, .07, .06 }, border = { .39, .43, .31 }, title = { .94, .9, .74 },
    text = { .9, .91, .86 }, dim = { .7, .74, .69 }, over = { .86, .78, .59 }, off = { .5, .52, .48 },
    picked = { .43, .53, .36 },
}

local window
-- The answer could not be written: not asked again until the next load, so
-- nobody is held in a paused world.
local gaveUp = false

local function U() return SC.GameplayUtil end

local function waiting()
    local _, state = SC.Scenarios.current()
    return state == "waiting"
end

local function menuOpen()
    return MainScreen ~= nil and MainScreen.instance ~= nil and MainScreen.instance:isVisible() == true
end

-- The key that opens the game's own menu, as MainScreen.lua reads it.
local function opensMenu(key)
    local core = getCore()
    if core:getKey(KeybindId.MAIN_MENU) == 0 then return key == Keyboard.KEY_ESCAPE end
    return core:isKey(KeybindId.MAIN_MENU, key) == true
end

-- What stands under a story's description: how many join, or why it can't be
-- picked. A story without people has no such line.
local function peopleLine(row)
    local count = tostring(row.people)
    if row.reason then
        local limit = tostring(U().config("maxCompanions"))
        return U().text("UI_SC_Story_OverLimit", "This story brings " .. count .. " people. Your companion limit is "
            .. limit .. ".", count, limit)
    end
    if row.people == 0 then return nil end
    if row.people == 1 then return U().text("UI_SC_Story_OnePerson", "1 person joins you.") end
    return U().text("UI_SC_Story_People", count .. " people join you.", count)
end

-- The stories to choose from and the row without one, or nil when there is
-- nothing to ask.
local function currentRows()
    local rows = SC.Scenarios.offer()
    if not rows then return nil end
    for _, row in ipairs(rows) do row.joins = peopleLine(row) end
    rows[#rows + 1] = {
        label = U().text("UI_SC_Story_None", "On your own"),
        description = U().text("UI_SC_Story_NoneText", "Nobody comes with you. Who you meet is up to the road."),
    }
    return rows
end

-- Where everything goes on a screen, from the box's corner: list, detail and
-- button as { x, y, width, height }. Fills each row's lines (its label),
-- height, text (its description) and note (its line about the people). The box keeps
-- one size whichever row is picked.
function UI.layout(rows, titleHeight, line, measure, screenWidth, screenHeight)
    local wrap = SC.UIFormat.wrap
    local width = math.min(screenWidth - MARGIN, math.max(WIDTH, line * LINES_WIDE))
    local top = PAD + titleHeight + GAP + line + PAD
    local listWidth = math.floor((width - PAD * 3) * LIST_SHARE)
    local detailX = PAD * 2 + listWidth
    local detailWidth = width - detailX - PAD
    local buttonHeight = line + BUTTON_PAD * 2
    local listed, told = 0, 0
    for _, row in ipairs(rows) do
        row.lines = wrap(row.label, listWidth - ROW_PAD * 2 - SCROLL, measure)
        row.height = #row.lines * line + ROW_PAD * 2
        row.text = wrap(row.description, detailWidth - PAD * 2, measure)
        row.note = row.joins and wrap(row.joins, detailWidth - PAD * 2, measure) or {}
        listed = listed + row.height
        told = math.max(told, (#row.text + #row.note) * line + (#row.note > 0 and GAP or 0) + PAD * 2)
    end
    local room = screenHeight - MARGIN - top - PAD * 2 - buttonHeight
    local body = math.min(room, math.max(listed, told, LINES_TALL * line))
    -- Only with the largest fonts on a small screen: the description gives
    -- way, never the line about the people.
    for _, row in ipairs(rows) do
        local fitting = math.floor((body - PAD * 2 - GAP) / line) - #row.note
        if #row.text > fitting then
            for index = #row.text, math.max(1, fitting) + 1, -1 do row.text[index] = nil end
            row.text[#row.text] = row.text[#row.text] .. "..."
        end
    end
    local height = top + body + PAD * 2 + buttonHeight
    return {
        x = math.floor((screenWidth - width) / 2), y = math.floor((screenHeight - height) / 2),
        width = width, height = height, titleHeight = titleHeight,
        list = { x = PAD, y = top, width = listWidth, height = body },
        detail = { x = detailX, y = top, width = detailWidth, height = body },
        button = { y = height - PAD - buttonHeight, height = buttonHeight },
    }
end

local function lineHeight()
    return getTextManager():getFontHeight(UIFont.Small)
end

local function measureSmall(text)
    return getTextManager():MeasureStringX(UIFont.Small, text)
end

local function draw(panel, text, x, y, color, font)
    panel:drawText(text, x, y, color[1], color[2], color[3], 1, font or UIFont.Small)
end

-- A row of the list: its label's lines, grey when it can't be picked.
local function drawRow(list, y, item)
    local row, line = item.item, lineHeight()
    if list.selected == item.index then
        local color = COLORS.picked
        list:drawRect(0, y, list:getWidth(), item.height - 1, .4, color[1], color[2], color[3])
    elseif list.mouseoverselected == item.index and list:isMouseOver() and not list:isMouseOverScrollBar() then
        list:drawRect(0, y, list:getWidth(), item.height - 1, .08, 1, 1, 1)
    end
    for index, text in ipairs(row.lines) do
        draw(list, text, ROW_PAD, y + ROW_PAD + (index - 1) * line, row.reason and COLORS.off or COLORS.text)
    end
    return y + item.height
end

-- Covers the whole screen, so nothing behind it takes a click.
local Window = ISPanelJoypad:derive("LFScenarioWindow")

function Window:picked()
    return self.lfRows[self.lfList.selected]
end

function Window:enableButton()
    local row = self:picked()
    self.lfButton:setEnable(row ~= nil and not row.reason)
end

-- Draws these rows afresh for the screen as it is now, with nothing picked,
-- so an answer always takes two steps.
function Window:build(rows)
    if self.lfList then self:removeChild(self.lfList) end
    if self.lfButton then self:removeChild(self.lfButton) end
    local core, line = getCore(), lineHeight()
    self:setWidth(core:getScreenWidth())
    self:setHeight(core:getScreenHeight())
    local plan = UI.layout(rows, getTextManager():getFontHeight(UIFont.Large), line, measureSmall,
        self:getWidth(), self:getHeight())
    self.lfRows, self.lfPlan = rows, plan

    local list = ISScrollingListBox:new(plan.x + plan.list.x, plan.y + plan.list.y, plan.list.width, plan.list.height)
    list:initialise()
    list:instantiate()
    list.drawBorder, list.doDrawItem = true, drawRow
    for _, row in ipairs(rows) do list:addItem(row.label, row).height = row.height end
    list.selected = -1
    list:setOnMouseDownFunction(self, Window.enableButton)
    self:addChild(list)

    local title = U().text("UI_SC_Story_Begin", "Begin")
    local width = math.max(120, measureSmall(title) + line * 3)
    local button = ISButton:new(plan.x + plan.width - PAD - width, plan.y + plan.button.y, width, plan.button.height,
        title, self, Window.answer)
    button:initialise()
    self:addChild(button)
    self.lfList, self.lfButton = list, button
    if self.joyfocus then self:setISButtonForA(button) end
    self:enableButton()
end

function Window:answer()
    local row = self:picked()
    if not row or row.reason then return end
    local answered, failure = SC.Scenarios.choose(row.id)
    if answered then return UI.dismiss() end
    if failure == "save_storage_unavailable" then
        gaveUp = true
        SC.Diagnostics.report("scenario-window", nil, "the story start could not be saved", failure)
        return UI.dismiss()
    end
    -- The stories changed since they were drawn.
    local rows = currentRows()
    if not rows then return UI.dismiss() end
    self:build(rows)
end

function Window:prerender()
    -- Answered or torn down elsewhere.
    if not waiting() then return UI.dismiss() end
    -- The game's menu sets the clock going when it closes.
    if not menuOpen() and getGameSpeed() ~= 0 then setGameSpeed(0) end
    local pad = JoypadState.players[1]
    if pad and pad.focus == nil then setJoypadFocus(0, self) end
    if self:getWidth() ~= getCore():getScreenWidth() or self:getHeight() ~= getCore():getScreenHeight() then
        self:build(self.lfRows)
    end
    local plan, line, row = self.lfPlan, lineHeight(), self:picked()
    local back, edge = COLORS.background, COLORS.border
    self:drawRect(0, 0, self:getWidth(), self:getHeight(), .6, 0, 0, 0)
    self:drawRect(plan.x, plan.y, plan.width, plan.height, 1, back[1], back[2], back[3])
    self:drawRectBorder(plan.x, plan.y, plan.width, plan.height, 1, edge[1], edge[2], edge[3])
    draw(self, U().text("UI_SC_Story_Title", "How does your story start?"), plan.x + PAD, plan.y + PAD,
        COLORS.title, UIFont.Large)
    draw(self, U().text("UI_SC_Story_Once", "You only choose once."), plan.x + PAD,
        plan.y + PAD + plan.titleHeight + GAP, COLORS.dim)
    local detail = plan.detail
    local x, y = plan.x + detail.x, plan.y + detail.y
    self:drawRectBorder(x, y, detail.width, detail.height, 1, edge[1], edge[2], edge[3])
    if not row then return end
    x, y = x + PAD, y + PAD
    for index, text in ipairs(row.text) do draw(self, text, x, y + (index - 1) * line, COLORS.text) end
    y = y + #row.text * line + GAP
    for index, text in ipairs(row.note) do
        draw(self, text, x, y + (index - 1) * line, row.reason and COLORS.over or COLORS.dim)
    end
end

-- A panel takes every click by itself, but lets the wheel through to the zoom.
function Window:onMouseWheel() return true end

function Window:isKeyConsumed(key)
    return not opensMenu(key)
end

function Window:onGainJoypadFocus(joypadData)
    ISPanelJoypad.onGainJoypadFocus(self, joypadData)
    self:setISButtonForA(self.lfButton)
end

function Window:onLoseJoypadFocus(joypadData)
    ISPanelJoypad.onLoseJoypadFocus(self, joypadData)
    self:clearISButtonA()
end

function Window:onJoypadDirUp() self.lfList:onJoypadDirUp() end
function Window:onJoypadDirDown() self.lfList:onJoypadDirDown() end

function Window:onJoypadDown(button, joypadData)
    if button == Joypad.AButton then return self.lfButton:forceClick() end
    if button == Joypad.Start and joypadData and joypadData.controller then
        -- In a paused game the pause button only starts the clock; in a
        -- running one it opens the game's menu.
        setGameSpeed(1)
        joypadData.controller:onPauseButtonPressed()
    end
end

function UI.window() return window end

-- Once a second from the runtime, only while the world is running.
function UI.update()
    if window or gaveUp or not waiting() then return end
    local player = type(getSpecificPlayer) == "function" and getSpecificPlayer(0) or nil
    if not player or U().isDead(player) or U().call(player, "isAsleep") == true then return end
    local rows = currentRows()
    if not rows then return end
    local created = Window:new(0, 0, getCore():getScreenWidth(), getCore():getScreenHeight())
    -- A gamepad works in a paused game only on a window that says so.
    created.activeWhilePaused = true
    created:initialise()
    created:instantiate()
    created:build(rows)
    created:addToUIManager()
    created:setAlwaysOnTop(true)
    created:setWantKeyEvents(true)
    created:bringToTop()
    window = created
    setGameSpeed(0)
    setJoypadFocus(0, created)
end

-- Takes the window away and starts the clock, unless the game's menu holds it.
function UI.dismiss()
    if not window then return end
    local closing = window
    window = nil
    local pad = JoypadState.players[1]
    if pad and pad.focus == closing then setJoypadFocus(0, nil) end
    closing:setVisible(false)
    closing:removeFromUIManager()
    if not menuOpen() and getGameSpeed() == 0 then setGameSpeed(1) end
end

function UI.reset()
    UI.dismiss()
    gaveUp = false
end

return UI
