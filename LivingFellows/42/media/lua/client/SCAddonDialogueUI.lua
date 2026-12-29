-- SPDX-License-Identifier: MIT
-- The window for add-on conversations (lf.dialogue). It shows only
-- the current step: the person's name as the title, the step's lines, LF's
-- refusal line when the add-on's code turned the last choice down, then one
-- button per choice. It opens over the game without pausing it, when the
-- person has walked over, and goes when the conversation ends. The title
-- bar's X button and Escape close it (reason player); on a gamepad A picks
-- the highlighted choice and B closes. Everything it shows comes from
-- SC.AddonDialogue.current(); every click goes back through choose().
require "ISUI/ISCollapsableWindowJoypad"
require "ISUI/ISButton"
require "SCUIFormat"
require "SCAddonDialogue"
local SC = LivingFellows
local UI = {}
SC.AddonDialogueUI = UI

-- Width, the wider width for a step too tall for the screen, padding, the
-- gap between rows, a button's inner padding, the room kept below the
-- window and the margin kept around it.
local WIDTH, WIDE, PAD, GAP, BUTTON_PAD, BOTTOM, MARGIN = 440, 760, 12, 6, 5, 140, 40
local SCROLLBAR = 18
local REFUSED_KEY, REFUSED_TEXT = "UI_SC_Dialogue_Refused", "You can't do that now."
local COLORS = {
    background = { r = .055, g = .07, b = .06, a = 1 }, border = { r = .39, g = .43, b = .31, a = 1 },
    text = { .9, .91, .86 }, refused = { .86, .78, .59 }, choice = { .94, .9, .74 },
    disabled = { .65, .65, .65 },
}

local window

-- Where everything goes for a view, below a title bar of top pixels: rows
-- of text { text, y, color }, then one button { index, lines, y, height }
-- per visible choice in order, and the window's height.
function UI.layout(view, width, top, lineHeight, measure, compact)
    local inner = width - PAD * 2
    local gap, padding = compact and 1 or GAP, compact and 2 or BUTTON_PAD
    local rows, buttons, y = {}, {}, top + PAD
    for _, line in ipairs(view.text) do
        for _, piece in ipairs(SC.UIFormat.wrap(line, inner, measure)) do
            rows[#rows + 1] = { text = piece, y = y, color = COLORS.text }
            y = y + lineHeight
        end
        y = y + gap / 2
    end
    if view.refused then
        y = y + gap / 2
        local refusal = SC.GameplayUtil.text(REFUSED_KEY, REFUSED_TEXT)
        for _, piece in ipairs(SC.UIFormat.wrap(refusal, inner, measure)) do
            rows[#rows + 1] = { text = piece, y = y, color = COLORS.refused }
            y = y + lineHeight
        end
    end
    y = y + gap
    for _, choice in ipairs(view.choices) do
        local width = inner - padding * 2
        local lines = SC.UIFormat.wrap(choice.label, width, measure)
        if choice.disabledReason then
            for _, line in ipairs(SC.UIFormat.wrap(choice.disabledReason, width, measure)) do
                lines[#lines + 1] = line
            end
        end
        local height = #lines * lineHeight + padding * 2
        buttons[#buttons + 1] = { index = choice.index, lines = lines, y = y, height = height,
            disabled = choice.disabledReason ~= nil, padding = padding }
        y = y + height + gap
    end
    return { rows = rows, buttons = buttons, height = y + PAD - gap, width = width }
end

-- The layout at the usual width, or wider when the step would not fit the
-- screen's height at that width.
function UI.plan(view, top, lineHeight, measure, screenWidth, screenHeight)
    local width, height = screenWidth - MARGIN, screenHeight - MARGIN
    local plan = UI.layout(view, math.min(WIDTH, width), top, lineHeight, measure)
    if plan.height <= height then return plan end
    plan = UI.layout(view, math.min(WIDE, width), top, lineHeight, measure)
    if plan.height <= height then return plan end
    -- A grey answer can add a second full-length line of explanation.
    plan = UI.layout(view, width, top, lineHeight, measure, true)
    if plan.height <= height then return plan end
    -- Keep all the text, including at larger font sizes. Only the body
    -- scrolls, so the title and close button always stay in reach.
    plan = UI.layout(view, width - SCROLLBAR, 0, lineHeight, measure)
    plan.bodyWidth, plan.bodyHeight = plan.width, plan.height
    plan.width, plan.height = width, height
    return plan
end

local function fontHeight()
    return getTextManager():getFontHeight(UIFont.Small)
end

local function measure(text)
    return getTextManager():MeasureStringX(UIFont.Small, text)
end

-- A choice: a plain button whose label is drawn wrapped, left-aligned.
local ChoiceButton = ISButton:derive("LFAddonDialogueChoice")

function ChoiceButton:render()
    ISButton.render(self)
    local lineHeight = fontHeight()
    local color = self.lfDisabled and COLORS.disabled or COLORS.choice
    for index, line in ipairs(self.lfLines) do
        self:drawText(line, self.lfPad + 2, self.lfPad + (index - 1) * lineHeight,
            color[1], color[2], color[3], 1, UIFont.Small)
    end
end

local Window = ISCollapsableWindowJoypad:derive("LFAddonDialogueWindow")

function Window:createChildren()
    ISCollapsableWindowJoypad.createChildren(self)
    -- A conversation window neither collapses nor pins: only the X stays.
    if self.pinButton then self.pinButton:setVisible(false) end
    if self.collapseButton then self.collapseButton:setVisible(false) end
end

-- The title bar's X calls close.
function Window:close()
    UI.closeByPlayer()
end

function Window:isKeyConsumed(key)
    return key == Keyboard.KEY_ESCAPE
end

function Window:onKeyRelease(key)
    if key == Keyboard.KEY_ESCAPE then UI.closeByPlayer() end
end

-- Up/down still selects an enabled reply. Left/right pages through the
-- lines and explanations even when every choice is disabled.
local function page(body, direction)
    body:setYScroll(body:getYScroll() - direction * math.max(fontHeight(), body:getHeight() - fontHeight()))
end

function Window:onJoypadDirLeft(joypadData)
    if self.lfBody then return page(self.lfBody, -1) end
    ISCollapsableWindowJoypad.onJoypadDirLeft(self, joypadData)
end

function Window:onJoypadDirRight(joypadData)
    if self.lfBody then return page(self.lfBody, 1) end
    ISCollapsableWindowJoypad.onJoypadDirRight(self, joypadData)
end

-- The stock joypad handler calls this on a change of row. The selected
-- child is inside the scrolling body, not directly under the title bar.
function Window:ensureVisible()
    local body = self.lfBody
    if not body then return end
    local choice = self:getJoypadFocus()
    if not choice then return end
    local y, offset = choice:getY(), body:getYScroll()
    local bottom = y + choice:getHeight()
    if y + offset < 0 or choice:getHeight() > body:getHeight() then
        body:setYScroll(-y)
    elseif bottom + offset > body:getHeight() then
        body:setYScroll(body:getHeight() - bottom)
    end
    return offset ~= body:getYScroll()
end

function Window:onJoypadDown(button, joypadData)
    if button == Joypad.BButton then return UI.closeByPlayer() end
    -- After paging away, A first reveals the answer it would pick.
    if button == Joypad.AButton and self:ensureVisible() then return end
    return ISCollapsableWindowJoypad.onJoypadDown(self, button, joypadData)
end

function Window:onGainJoypadFocus(joypadData)
    ISCollapsableWindowJoypad.onGainJoypadFocus(self, joypadData)
    self:clearJoypadButtonsList()
    for _, button in ipairs(self.lfButtons or {}) do
        if not button.lfDisabled then self:insertNewLineOfButtons(button) end
    end
    self.joypadIndex, self.joypadIndexY = 1, 1
    self:ensureVisible()
end

function Window:prerender()
    -- A conversation torn down without a word (a reload) takes the window with it.
    if not SC.AddonDialogue.isOpen() then return UI.dismiss() end
    ISCollapsableWindowJoypad.prerender(self)
end

local function drawRows(panel)
    for _, row in ipairs(panel.lfRows or {}) do
        panel:drawText(row.text, PAD, row.y, row.color[1], row.color[2], row.color[3], 1, UIFont.Small)
    end
end

function Window:render()
    ISCollapsableWindowJoypad.render(self)
    if not self.lfBody then drawRows(self) end
end

local function scrollBody(plan, top)
    local body = ISPanel:new(0, top, plan.width, plan.height - top)
    body:initialise()
    body:instantiate()
    body:noBackground()
    body:setScrollChildren(true)
    body:addScrollBars()
    body.vscroll.doRepaintStencil = true
    body:setScrollHeight(plan.bodyHeight)
    body.lfRows = plan.rows
    function body:prerender()
        self:setStencilRect(0, 0, self:getWidth(), self:getHeight())
        ISPanel.prerender(self)
    end
    function body:render()
        drawRows(self)
        self:clearStencilRect()
    end
    function body:onMouseWheel(delta)
        self:setYScroll(self:getYScroll() - delta * fontHeight() * 3)
        return true
    end
    return body
end

local function joypad()
    return JoypadState and JoypadState.players and JoypadState.players[1] or nil
end

local function create()
    local core = getCore()
    local created = Window:new(math.floor((core:getScreenWidth() - WIDTH) / 2), 0, WIDTH, 100)
    created.backgroundColor, created.borderColor = COLORS.background, COLORS.border
    created.resizable = false
    created:initialise()
    created:addToUIManager()
    -- Above LF's own panel, which stays on top while it is open.
    created:setAlwaysOnTop(true)
    created:setWantKeyEvents(true)
    return created
end

-- Draws a view: title, rows and fresh buttons wired to this drawing.
local function show(view)
    if not window then window = create() end
    window:setTitle(view.personName)
    if window.lfBody then
        window:removeChild(window.lfBody)
        window.lfBody = nil
    else
        for _, button in ipairs(window.lfButtons or {}) do window:removeChild(button) end
    end
    local core, top = getCore(), window:titleBarHeight()
    local plan = UI.plan(view, top, fontHeight(), measure, core:getScreenWidth(), core:getScreenHeight())
    if window:getWidth() ~= plan.width then
        window:setWidth(plan.width)
        window:setX(math.floor((core:getScreenWidth() - plan.width) / 2))
    end
    window:setHeight(plan.height)
    if plan.bodyHeight then
        window.lfBody = scrollBody(plan, top)
        window:addChild(window.lfBody)
    end
    local parent = window.lfBody or window
    window.lfRows, window.lfButtons = plan.rows, {}
    for _, spot in ipairs(plan.buttons) do
        local index, drawing = spot.index, view.view
        local button = ChoiceButton:new(PAD, spot.y, (plan.bodyWidth or plan.width) - PAD * 2, spot.height, "", window, function()
            return SC.AddonDialogue.choose(drawing, index)
        end)
        button.lfLines, button.lfDisabled, button.lfPad = spot.lines, spot.disabled, spot.padding
        button:initialise()
        if spot.disabled then button:setEnable(false) end
        parent:addChild(button)
        window.lfButtons[#window.lfButtons + 1] = button
    end
    if not window.lfPlaced then
        -- Low and centred: the player and the person stay in view above it.
        local room = core:getScreenHeight() - plan.height
        window:setY(math.max(0, math.min(room, math.max(20, room - BOTTOM))))
        window.lfPlaced = true
    elseif window:getY() + plan.height > core:getScreenHeight() then
        window:setY(math.max(0, core:getScreenHeight() - plan.height))
    end
    window:bringToTop()
    local pad = joypad()
    if pad and pad.focus ~= window then
        setJoypadFocus(0, window)
    elseif pad then
        window:onGainJoypadFocus(pad)
    end
end

-- Removes the window and gives input back: the gamepad's focus returns to
-- the game and the window takes no more keys.
function UI.dismiss()
    if not window then return end
    local closing = window
    window = nil
    local pad = joypad()
    if pad and pad.focus == closing then setJoypadFocus(0, nil) end
    closing:setVisible(false)
    closing:removeFromUIManager()
end

-- The model's close takes the window with it; a window left over from a
-- conversation that is already gone just goes.
function UI.closeByPlayer()
    local dialogue = SC.AddonDialogue
    if dialogue.close() or dialogue.isOpen() then return end
    UI.dismiss()
end

-- Every change in the model: no node yet (still walking over) or no
-- conversation means no window.
function UI.refresh()
    local view = SC.AddonDialogue.current()
    if not view or not view.node then return UI.dismiss() end
    show(view)
end

function UI.window()
    return window
end

SC.AddonDialogue.listen(UI.refresh)

return UI
