-- SPDX-License-Identifier: MIT
-- The window that asks how a brand-new world begins (lf.scenarios):
-- one row per add-on story and a last one for no story, the picked row's
-- description and settings beside them, and one button that answers for good.
--
-- It opens from the runtime's one-second task, which stands still while the
-- game is paused, so it comes after the game's own Survival Guide is closed.
-- While it is open the world is paused and the window takes the mouse, the
-- keys and the gamepad. Only the key for the game's own menu passes (Start
-- on a gamepad), so the player can always leave; without an answer the
-- question comes back with the window, or at the next load.
--
-- In Solo setup the same controls edit a tentative choice. Normal play is
-- first. Closing this dialog never answers the in-world question.
require "ISUI/ISPanel"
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

local window, setup, rejectedId, cover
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

local function siteRefusal(reason)
    if reason == "home_not_a_house" or reason == "home_has_no_ground_floor" then
        return U().text("UI_SC_Story_SiteMissing", "This house or room is missing from the map. Choose another story or normal play.")
    elseif reason == "site_interrupted" then
        return U().text("UI_SC_Story_SiteInterrupted", "The house check was interrupted. Choose another story or normal play.")
    elseif reason == "home_unloaded" then
        return U().text("UI_SC_Story_SiteUnloaded", "The whole house couldn't be loaded. Choose another story or normal play.")
    elseif reason == "site_occupied" or reason == "site_claimed" or reason == "home_claimed"
        or reason == "home_in_camp" or reason == "home_safehouse" or reason == "home_protected" then
        return U().text("UI_SC_Story_SiteTaken", "This house is occupied or reserved. Choose another story or normal play.")
    elseif reason == "site_visited" or reason == "site_explored" or reason == "site_special"
        or reason == "site_stash" or reason == "site_remains" then
        return U().text("UI_SC_Story_SiteDisturbed", "There are signs of activity in this house. Choose another story or normal play.")
    elseif reason == "home_inaccessible" or reason == "home_no_clear_square" or reason == "site_barricaded" then
        return U().text("UI_SC_Story_SiteBlocked", "There's no clear starting spot or safe way out. Choose another story or normal play.")
    elseif reason == "site_fire" or reason == "home_burned" or reason == "site_toxic" then
        return U().text("UI_SC_Story_SiteDanger", "It's dangerous inside this house. Choose another story or normal play.")
    end
    return U().text("UI_SC_Story_SiteUnsafe", "We couldn't confirm that this house is safe. Choose another story or normal play.")
end

-- What stands under a story's description: how many join, or why it can't be
-- picked. A story without people has no such line.
local function peopleLine(row)
    local count = tostring(row.people)
    if row.reason and row.reason ~= "companion_limit_reached" then return siteRefusal(row.reason) end
    if row.reason then
        local limit = tostring(U().config("maxCompanions"))
        return U().text("UI_SC_Story_OverLimit", "This story brings " .. count .. " people. Your companion limit is "
            .. limit .. ".", count, limit)
    end
    if row.people == 0 then return nil end
    if row.people == 1 then return U().text("UI_SC_Story_OnePerson", "1 person joins you.") end
    return U().text("UI_SC_Story_People", count .. " people join you.", count)
end

-- Use the player's own Sandbox labels. A story supplies keys, never the
-- warning or a translation of what a switch does.
local SETTINGS = {
    strangeFolk = { "Sandbox_LivingFellows_OddballsEnabled", "Strange Folk encounters" },
    survivors = { "Sandbox_LivingFellows_EncountersEnabled", "Spawn independent survivors" },
    firstMeeting = { "Sandbox_LivingFellows_FirstMeetingEnabled", "Guarantee a first meeting" },
    households = { "Sandbox_LivingFellows_HouseholdSpawnsEnabled", "Spawn new survivor households" },
    bandits = { "Sandbox_LivingFellows_BanditCampsEnabled", "Spawn bandit camps" },
    emma = { "Sandbox_LivingFellows_EmmaEnabled", "Enable EMMA" },
    lockedComputers = { "Sandbox_LivingFellows_LockedComputerPercent", "Chance of a locked computer" },
    rareComputers = { "Sandbox_LivingFellows_RareComputers", "Unusual computers" },
    diaries = { "Sandbox_LivingFellows_DiariesEnabled", "Companions keep private diaries" },
    nicknames = { "Sandbox_LivingFellows_NicknamesEnabled", "Companion nicknames" },
    famousNames = { "Sandbox_LivingFellows_FamousNamesakes", "Rare famous namesakes" },
    intrusiveThoughts = { "Sandbox_LivingFellows_IntrusiveThoughtsEnabled", "Rare intrusive-thought banter" },
}

function UI.outfitChoice(wear, label)
    local tail = "  " .. string.char(8211) .. "  " .. label
    if wear then return U().text("UI_SC_Story_Wear", "Wear story outfit" .. tail, label) end
    return U().text("UI_SC_Story_Keep", "Keep my clothes" .. tail, label)
end

local function describeStory(row)
    row.joins, row.settings = peopleLine(row), {}
    if row.site then
        row.travel = U().text("UI_SC_Story_SiteTravel", "You may travel briefly to this house while we check it. If you can't start there, you'll return to your regular starting location.")
    end
    if row.wear ~= nil then
        row.playerLook = U().text("UI_SC_Story_PlayerLook", "Your optional outfit")
        row.partnerLook = U().text("UI_SC_Story_PartnerLook", "Your partner's outfit")
        row.kept = U().text("UI_SC_Story_SpareClothes", "If you change, your starting clothes stay in your inventory.")
    end
    local off = false
    for _, key in ipairs(row.content or {}) do
        local label = SETTINGS[key]
        row.settings[#row.settings + 1] = U().text(label[1], label[2])
        if key == "emma" then off = true end
    end
    if #row.settings > 0 then
        row.heading = U().text("UI_SC_Story_Off", "This story turns off these settings at the start")
    end
    row.later = U().text("UI_SC_Story_Later", "The story can change which features it turns off as you play. Anything you turned off stays off.")
    row.status = off and U().text("UI_SC_Story_EmmaOff", "EMMA is off at the start.")
        or U().text("UI_SC_Story_EmmaLater", "EMMA may turn off later.")
    row.loss = U().text("UI_SC_Story_EmmaLoss", "Without EMMA, the whole terminal is unavailable. You lose camp reports and help, radio watch controls, Power Night, computer maintenance, file and lock recovery and grid radio actions. Camp jobs continue and your saved computer data stays intact.")
end

-- The stories to choose from and the row without one, or nil when there is
-- nothing to ask.
local function currentRows()
    local rows = SC.Scenarios.offer()
    if not rows then return nil end
    for _, row in ipairs(rows) do describeStory(row) end
    rows[#rows + 1] = {
        label = U().text("UI_SC_Story_None", "On your own"),
        description = U().text("UI_SC_Story_NoneText", "Nobody comes with you. Who you meet is up to the road."),
    }
    return rows
end

-- Keep every line, even at the largest font. The detail scrolls separately
-- from the choices. The short EMMA warning always stays beside Begin.
local function layoutDetail(row, width, line, measure)
    local y = PAD
    row.detail = {}
    local function paragraph(value, color, gap)
        if not value then return end
        y = y + gap
        for _, text in ipairs(SC.UIFormat.wrap(value, width, measure)) do
            row.detail[#row.detail + 1] = { text = text, color = color, y = y }
            y = y + line
        end
    end
    if row.wear ~= nil then
        paragraph(row.playerLook, COLORS.title, 0)
        paragraph(row.outfit.player, COLORS.text, 0)
        paragraph(row.partnerLook, COLORS.title, GAP)
        paragraph(row.outfit.partner, COLORS.text, 0)
        paragraph(row.kept, COLORS.dim, GAP)
    end
    paragraph(row.description, COLORS.text, row.wear ~= nil and PAD or 0)
    paragraph(row.joins, row.reason and COLORS.over or COLORS.dim, GAP)
    paragraph(row.site, COLORS.title, PAD)
    paragraph(row.travel, COLORS.dim, GAP)
    paragraph(row.heading, COLORS.title, PAD)
    for _, setting in ipairs(row.settings or {}) do paragraph(setting, COLORS.text, 0) end
    paragraph(row.later, COLORS.dim, PAD)
    paragraph(row.loss, COLORS.over, GAP)
    row.detailHeight = y + PAD
end

-- The box keeps one size whichever row is picked.
function UI.layout(rows, titleHeight, line, measure, screenWidth, screenHeight, inSetup)
    local wrap = SC.UIFormat.wrap
    local width = math.min(screenWidth - MARGIN, math.max(WIDTH, line * LINES_WIDE))
    local hint = inSetup and U().text("UI_SC_Story_Setup", "You can change your choice before you start.")
        or rejectedId and U().text("UI_SC_Story_Recheck", "Your story couldn't start. Choose another story or start on your own.")
        or U().text("UI_SC_Story_Once", "You only choose once.")
    local hints = wrap(hint, width - PAD * 2, measure)
    local top = PAD + titleHeight + GAP + #hints * line + PAD
    local listWidth = math.floor((width - PAD * 3) * LIST_SHARE)
    local detailX = PAD * 2 + listWidth
    local detailWidth = width - detailX - PAD
    local begin = inSetup and U().text("UI_SC_Story_Choose", "Choose") or U().text("UI_SC_Story_Begin", "Begin")
    local cancel = inSetup and U().text("UI_btn_cancel", "Cancel")
    local more = U().text("UI_SC_Story_More", "More below.")
    local buttonWidth = math.max(120, measure(begin) + line * 3)
    local cancelWidth = cancel and math.max(120, measure(cancel) + line * 3) or 0
    local footerWidth = width - PAD * 3 - buttonWidth - (cancel and cancelWidth + GAP or 0)
    local buttonHeight, footer = line + BUTTON_PAD * 2, 0
    local listed, told = 0, 0
    for _, row in ipairs(rows) do
        row.lines = wrap(row.label, listWidth - ROW_PAD * 2 - SCROLL, measure)
        row.height = #row.lines * line + ROW_PAD * 2
        layoutDetail(row, detailWidth - PAD * 2 - SCROLL, line, measure)
        row.summary = row.status and wrap(row.status, footerWidth, measure) or {}
        row.more = wrap(row.status and row.status .. " " .. more or more, footerWidth, measure)
        footer = math.max(footer, #row.more * line, buttonHeight)
        listed = listed + row.height
        told = math.max(told, row.detailHeight)
    end
    local room = screenHeight - MARGIN - top - PAD * 2 - footer
    local body = math.min(room, math.max(listed, told, LINES_TALL * line))
    local height = top + body + PAD * 2 + footer
    return {
        x = math.floor((screenWidth - width) / 2), y = math.floor((screenHeight - height) / 2),
        width = width, height = height, titleHeight = titleHeight, hints = hints,
        list = { x = PAD, y = top, width = listWidth, height = body },
        detail = { x = detailX, y = top, width = detailWidth, height = body },
        footer = { y = height - PAD - footer, height = footer, width = footerWidth },
        button = { y = height - PAD - buttonHeight, height = buttonHeight, width = buttonWidth, title = begin },
        cancel = cancel and { width = cancelWidth, title = cancel },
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

local function detailPanel(plan)
    local box = plan.detail
    local panel = ISPanel:new(plan.x + box.x, plan.y + box.y, box.width, box.height)
    panel:initialise()
    panel:instantiate()
    panel:noBackground()
    panel:addScrollBars()
    panel.vscroll.doRepaintStencil = true
    function panel:prerender()
        self:setStencilRect(0, 0, self:getWidth(), self:getHeight())
    end
    function panel:render()
        if self.lfRow then
            for _, part in ipairs(self.lfRow.detail) do draw(self, part.text, PAD, part.y, part.color) end
        end
        self:clearStencilRect()
    end
    function panel:onMouseWheel(delta)
        local line = lineHeight()
        self:setYScroll(self:getYScroll() - delta * math.max(line, math.min(3 * line, self:getHeight() - line)))
        return true
    end
    return panel
end

-- Covers the whole screen, so nothing behind it takes a click.
local Window = ISPanelJoypad:derive("LFScenarioWindow")

function Window:picked()
    return self.lfRows[self.lfList.selected]
end

function Window:enableButton()
    local row = self:picked()
    self.lfDetail.lfRow = row
    self.lfDetail:setScrollHeight(row and row.detailHeight or 0)
    self.lfDetail:setYScroll(0)
    self.lfButton:setEnable(row ~= nil and not row.reason)
end

-- The in-world question never preselects an answer. If final settings
-- ruled out the draft, show that disabled row's reason immediately.
function Window:build(rows, selected)
    if self.lfList then self:removeChild(self.lfList) end
    if self.lfDetail then self:removeChild(self.lfDetail) end
    if self.lfButton then self:removeChild(self.lfButton) end
    if self.lfCancel then self:removeChild(self.lfCancel) end
    local core, line = getCore(), lineHeight()
    self:setWidth(core:getScreenWidth())
    self:setHeight(core:getScreenHeight())
    local title = U().text("UI_SC_Story_Title", "How does your story start?")
    local font = UIFont.Large
    if getTextManager():MeasureStringX(font, title) > self:getWidth() - MARGIN - PAD * 2 then font = UIFont.Small end
    local plan = UI.layout(rows, getTextManager():getFontHeight(font), line, measureSmall,
        self:getWidth(), self:getHeight(), self.lfMap ~= nil)
    plan.title, plan.font = title, font
    self.lfRows, self.lfPlan = rows, plan

    local list = ISScrollingListBox:new(plan.x + plan.list.x, plan.y + plan.list.y, plan.list.width, plan.list.height)
    list:initialise()
    list:instantiate()
    list.drawBorder, list.doDrawItem = true, drawRow
    for _, row in ipairs(rows) do list:addItem(row.label, row).height = row.height end
    if not self.lfMap and rejectedId then
        for index, row in ipairs(rows) do
            if row.id == rejectedId and row.reason then selected = index break end
        end
    end
    list.selected = selected or -1
    if selected then list:ensureVisible(selected) end
    list:setOnMouseDownFunction(self, Window.enableButton)
    self:addChild(list)

    self.lfDetail = detailPanel(plan)
    self:addChild(self.lfDetail)
    local width = plan.button.width
    local button = ISButton:new(plan.x + plan.width - PAD - width, plan.y + plan.button.y, width, plan.button.height,
        plan.button.title, self, self.answer)
    button:initialise()
    self:addChild(button)
    self.lfList, self.lfButton = list, button
    if self.joyfocus then self:setISButtonForA(button) end
    if plan.cancel then
        local cancel = ISButton:new(plan.x + plan.width - PAD - width - GAP - plan.cancel.width,
            plan.y + plan.button.y, plan.cancel.width, plan.button.height, plan.cancel.title, self, self.cancel)
        cancel:initialise()
        self:addChild(cancel)
        self.lfCancel = cancel
        if self.joyfocus then self:setISButtonForB(cancel) end
    end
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
    self:drawStory()
end

function Window:drawStory()
    if self:getWidth() ~= getCore():getScreenWidth() or self:getHeight() ~= getCore():getScreenHeight() then
        self:build(self.lfRows, self.lfMap and self.lfList.selected)
    end
    local plan, line, row = self.lfPlan, lineHeight(), self:picked()
    local back, edge = COLORS.background, COLORS.border
    self:drawRect(0, 0, self:getWidth(), self:getHeight(), .6, 0, 0, 0)
    self:drawRect(plan.x, plan.y, plan.width, plan.height, 1, back[1], back[2], back[3])
    self:drawRectBorder(plan.x, plan.y, plan.width, plan.height, 1, edge[1], edge[2], edge[3])
    draw(self, plan.title, plan.x + PAD, plan.y + PAD, COLORS.title, plan.font)
    for index, hint in ipairs(plan.hints) do
        draw(self, hint, plan.x + PAD, plan.y + PAD + plan.titleHeight + GAP + (index - 1) * line, COLORS.dim)
    end
    local detail = plan.detail
    local x, y = plan.x + detail.x, plan.y + detail.y
    self:drawRectBorder(x, y, detail.width, detail.height, 1, edge[1], edge[2], edge[3])
    if not row then return end
    local more = row.detailHeight + self.lfDetail:getYScroll() > detail.height
    local summary = more and row.more or row.summary
    y = plan.y + plan.footer.y + math.floor((plan.footer.height - #summary * line) / 2)
    for index, text in ipairs(summary) do
        draw(self, text, plan.x + PAD, y + (index - 1) * line, COLORS.title)
    end
end

-- A panel takes every click by itself, but lets the wheel through to the zoom.
function Window:onMouseWheel() return true end

function Window:isKeyConsumed(key)
    return not opensMenu(key)
end

local function page(panel, direction)
    local step = math.max(lineHeight(), panel:getHeight() - lineHeight())
    panel:setYScroll(panel:getYScroll() - direction * step)
end

function Window:onKeyRelease(key)
    if opensMenu(key) then return end
    if key == Keyboard.KEY_PRIOR then page(self.lfDetail, -1) end
    if key == Keyboard.KEY_NEXT then page(self.lfDetail, 1) end
end

function Window:onGainJoypadFocus(joypadData)
    ISPanelJoypad.onGainJoypadFocus(self, joypadData)
    self:setISButtonForA(self.lfButton)
    if self.lfCancel then self:setISButtonForB(self.lfCancel) end
end

function Window:onLoseJoypadFocus(joypadData)
    ISPanelJoypad.onLoseJoypadFocus(self, joypadData)
    self:clearISButtonA()
    if self.lfCancel then self:clearISButtonB() end
end

function Window:onJoypadDirUp() self.lfList:onJoypadDirUp() end
function Window:onJoypadDirDown() self.lfList:onJoypadDirDown() end
function Window:onJoypadDirLeft() page(self.lfDetail, -1) end
function Window:onJoypadDirRight() page(self.lfDetail, 1) end

function Window:onJoypadDown(button, joypadData)
    if button == Joypad.AButton then return self.lfButton:forceClick() end
    if button == Joypad.Start and joypadData and joypadData.controller then
        -- In a paused game the pause button only starts the clock; in a
        -- running one it opens the game's menu.
        setGameSpeed(1)
        joypadData.controller:onPauseButtonPressed()
    end
end

-- The Solo picker owns only a draft. Keep its lifecycle and input separate
-- from the running game's clock, player, scenario state and pause menu.
local Setup = Window:derive("LFScenarioSetup")

local function setupMap()
    local menu = MainScreen and MainScreen.instance
    local map = menu and not menu.inGame and menu.mapSpawnSelect
    if map and map:isReallyVisible() then return map end
end

function UI.setupWindow() return setup end

function UI.dismissSetup()
    local closing = setup
    if not closing then return end
    setup = nil
    closing:setVisible(false)
    closing:removeFromUIManager()
    local same = closing.lfMap == setupMap()
    local pad = closing.lfPad
    if pad and pad.focus == closing then
        pad.focus = same and closing.lfPrevious or nil
        updateJoypadFocus(pad)
    end
    local entry = closing.lfEntry
    if same and entry and entry:isReallyVisible() then entry:focus() end
end

function Setup:answer()
    if setup ~= self then return end
    if self.lfMap ~= setupMap() then return UI.dismissSetup() end
    local row = self:picked()
    if not row or row.reason then return end
    UI.dismissSetup()
    self.lfConfirm(row.id, row.wear == true)
end

function Setup:cancel()
    if setup ~= self then return end
    if self.lfMap ~= setupMap() then return UI.dismissSetup() end
    UI.dismissSetup()
    self.lfBack()
end

function Setup:takePad(pad)
    if not pad or pad.focus == self then return end
    -- MainScreen gives the map list focus again on a controller reconnect.
    -- Retake only the underlying map, never a dialog above us.
    if pad.focus and not pad:isFocusOnElementOrDescendant(self.lfMap) then return end
    if not pad.focus and not pad.isActive then return end
    if UIManager.isModalVisible() or OnScreenKeyboard.IsVisible() then return end
    self.lfPad, self.lfPrevious = pad, pad.focus
    pad.focus = self
    updateJoypadFocus(pad)
end

function Setup:prerender()
    if setup ~= self then return end
    if self.lfMap ~= setupMap() then return UI.dismissSetup() end
    self:takePad(JoypadState.getMainMenuJoypad())
    self:drawStory()
end

function Setup:isKeyConsumed(key) return true end

-- A release from the shortcut that opened the picker cannot confirm it.
function Setup:onKeyPress(key)
    self.lfKey, self.lfPressedRow = key, self:picked()
end

function Setup:onKeyRelease(key)
    if setup ~= self or self.lfKey ~= key then return end
    self.lfKey = nil
    if key == Keyboard.KEY_ESCAPE then return self.lfCancel:forceClick() end
    if key == Keyboard.KEY_RETURN and self.lfPressedRow == self:picked() then return self.lfButton:forceClick() end
    if key == Keyboard.KEY_UP then self:onJoypadDirUp() end
    if key == Keyboard.KEY_DOWN then self:onJoypadDirDown() end
    if key == Keyboard.KEY_PRIOR then page(self.lfDetail, -1) end
    if key == Keyboard.KEY_NEXT then page(self.lfDetail, 1) end
end

function Setup:onJoypadDown(button, joypadData)
    if button == Joypad.AButton then return self.lfButton:forceClick() end
    if button == Joypad.BButton then return self.lfCancel:forceClick() end
end

function UI.openSetup(rows, selectedId, onConfirm, onCancel, joypadData, selectedWear)
    local map = setupMap()
    if not map or setup or window or not rows or #rows == 0 then return false end
    local choices = { {
        label = U().text("UI_SC_Story_Normal", "Normal play"),
        description = U().text("UI_SC_Story_NormalText", "Start at your chosen location without a story."),
    } }
    local selected = 1
    local function add(offer, wear)
        local row = { id = offer.id, label = offer.label, description = offer.description,
            people = offer.people, content = offer.content, reason = offer.reason, site = offer.site,
            outfit = offer.outfit, wear = wear }
        if wear ~= nil then row.label = UI.outfitChoice(wear, offer.label) end
        describeStory(row)
        choices[#choices + 1] = row
        if selectedId == row.id and (wear == nil or wear == (selectedWear == true)) then selected = #choices end
    end
    for _, offer in ipairs(rows) do
        if offer.outfit then
            add(offer, false)
            add(offer, true)
        else
            add(offer)
        end
    end
    local created = Setup:new(0, 0, getCore():getScreenWidth(), getCore():getScreenHeight())
    created.lfMap, created.lfConfirm, created.lfBack = map, onConfirm, onCancel
    created:initialise()
    created:instantiate()
    created:build(choices, selected)
    local name, seed = map.textEntry, map.seedPanel and map.seedPanel.seedTextBox
    if name and name:isFocused() then created.lfEntry = name
    elseif seed and seed:isFocused() then created.lfEntry = seed end
    if created.lfEntry then created.lfEntry:unfocus() end
    created:addToUIManager()
    created:setAlwaysOnTop(true)
    created:setWantKeyEvents(true)
    created:bringToTop()
    setup = created
    created:takePad(joypadData or JoypadState.getMainMenuJoypad())
    return true
end

-- Keep this hint local to the current question. A removed or changed
-- story must not select an eligible row, even if its ID was reused.
function UI.explainRejection(id)
    rejectedId = id
end

-- The site check owns the clock and the player. This panel only covers the
-- world and its controls while leaving the game's own menu available.
local Cover = ISPanel:derive("LFScenarioSiteCover")

function Cover:isKeyConsumed(key)
    return not menuOpen() and key ~= Keyboard.KEY_ESCAPE and not opensMenu(key)
end

function Cover:onMouseWheel() return not menuOpen() end
Cover.onMouseDown, Cover.onMouseUp = Cover.onMouseWheel, Cover.onMouseWheel
Cover.onRightMouseDown, Cover.onRightMouseUp = Cover.onMouseWheel, Cover.onMouseWheel

local function coverText(panel, width, height, line)
    local text = getTextManager()
    local available = math.max(1, width - MARGIN)
    local font = UIFont.Large
    if text:MeasureStringX(font, panel.lfHeading) > available then font = UIFont.Small end
    local parts, y = {}, 0
    local function add(value, color)
        local function measure(s) return text:MeasureStringX(font, s) end
        for _, part in ipairs(SC.UIFormat.wrap(value, available, measure)) do
            parts[#parts + 1] = { text = part, font = font, color = color,
                x = math.floor((width - measure(part)) / 2), y = y }
            y = y + text:getFontHeight(font)
        end
    end
    add(panel.lfHeading, COLORS.title)
    if panel.lfSite then
        font, y = UIFont.Small, y + PAD
        add(panel.lfSite, COLORS.text)
    end
    panel.lfParts, panel.lfLine, panel.lfTop = parts, line, math.floor((height - y) / 2)
end

function Cover:prerender()
    if cover ~= self or menuOpen() then return end
    local width, height = getCore():getScreenWidth(), getCore():getScreenHeight()
    if width ~= self:getWidth() or height ~= self:getHeight() then
        self:setWidth(width)
        self:setHeight(height)
        self.lfParts = nil
    end
    local line = lineHeight()
    if not self.lfParts or self.lfLine ~= line then coverText(self, width, height, line) end
    local back = COLORS.background
    self:drawRect(0, 0, width, height, 1, back[1], back[2], back[3])
    for _, part in ipairs(self.lfParts) do
        draw(self, part.text, part.x, self.lfTop + part.y, part.color, part.font)
    end
end

function UI.showSite(name)
    if not cover then
        cover = Cover:new(0, 0, getCore():getScreenWidth(), getCore():getScreenHeight())
        cover.activeWhilePaused = true
        cover:initialise()
        cover:instantiate()
        cover:addToUIManager()
        cover:setAlwaysOnTop(true)
        cover:setWantKeyEvents(true)
        cover:bringToTop()
    end
    cover.lfHeading = U().text("UI_SC_Story_SiteChecking", "Checking the house...")
    cover.lfSite, cover.lfParts = name, nil
end

function UI.returning()
    if not cover then return end
    cover.lfHeading = U().text("UI_SC_Story_SiteReturning", "Returning to your starting location...")
    cover.lfSite, cover.lfParts = nil, nil
end

function UI.hideSite()
    if not cover then return end
    local closing = cover
    cover = nil
    closing:setVisible(false)
    closing:removeFromUIManager()
end

function UI.window() return window end

-- Once a second from the runtime, only while the world is running.
function UI.update()
    if cover then return end
    if setup or window or gaveUp or not waiting() then return end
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
    rejectedId = nil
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
    UI.hideSite()
    UI.dismissSetup()
    UI.dismiss()
    gaveUp = false
end

return UI
