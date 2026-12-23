-- SPDX-License-Identifier: MIT
-- The window for add-on conversations (API 1.4 lf.dialogue). It shows only
-- the current step: the person's name as the title, the step's lines, LF's
-- refusal line when the add-on's code turned the last choice down, then one
-- button per choice. It opens over the game without pausing it, when the
-- person has walked over, and goes when the conversation ends. The title
-- bar's X button and Escape close it (reason player); on a gamepad A picks
-- the highlighted choice and B closes. Everything it shows comes from
-- SC.AddonDialogue.current(); every click goes back through choose().
require "ISUI/ISCollapsableWindowJoypad"
require "ISUI/ISButton"
require "SCAddonDialogue"
local SC = LivingFellows
local UI = {}
SC.AddonDialogueUI = UI

-- Width, the wider width for a step too tall for the screen, padding, the
-- gap between rows, a button's inner padding, the room kept below the
-- window and the margin kept around it.
local WIDTH, WIDE, PAD, GAP, BUTTON_PAD, BOTTOM, MARGIN = 440, 760, 12, 6, 5, 140, 40
local REFUSED_KEY, REFUSED_TEXT = "UI_SC_Dialogue_Refused", "You can't do that now."
local COLORS = {
    background = { r = .055, g = .07, b = .06, a = 1 }, border = { r = .39, g = .43, b = .31, a = 1 },
    text = { .9, .91, .86 }, refused = { .86, .78, .59 }, choice = { .94, .9, .74 },
}

local window

-- Lines no wider than width: words fill a line greedily; a word wider than
-- the whole line stands on a line of its own.
function UI.wrap(text, width, measure)
    local lines, line = {}, nil
    for word in string.gmatch(text, "%S+") do
        if not line then
            line = word
        elseif measure(line .. " " .. word) > width then
            lines[#lines + 1] = line
            line = word
        else
            line = line .. " " .. word
        end
    end
    if line then lines[#lines + 1] = line end
    if #lines == 0 then lines[1] = "" end
    return lines
end

-- Where everything goes for a view, below a title bar of top pixels: rows
-- of text { text, y, color }, then one button { index, lines, y, height }
-- per visible choice in order, and the window's height.
function UI.layout(view, width, top, lineHeight, measure)
    local inner = width - PAD * 2
    local rows, buttons, y = {}, {}, top + PAD
    for _, line in ipairs(view.text) do
        for _, piece in ipairs(UI.wrap(line, inner, measure)) do
            rows[#rows + 1] = { text = piece, y = y, color = COLORS.text }
            y = y + lineHeight
        end
        y = y + GAP / 2
    end
    if view.refused then
        y = y + GAP / 2
        local refusal = SC.GameplayUtil.text(REFUSED_KEY, REFUSED_TEXT)
        for _, piece in ipairs(UI.wrap(refusal, inner, measure)) do
            rows[#rows + 1] = { text = piece, y = y, color = COLORS.refused }
            y = y + lineHeight
        end
    end
    y = y + GAP
    for _, choice in ipairs(view.choices) do
        local lines = UI.wrap(choice.label, inner - BUTTON_PAD * 2, measure)
        local height = #lines * lineHeight + BUTTON_PAD * 2
        buttons[#buttons + 1] = { index = choice.index, lines = lines, y = y, height = height }
        y = y + height + GAP
    end
    return { rows = rows, buttons = buttons, height = y + PAD - GAP, width = width }
end

-- The layout at the usual width, or wider when the step would not fit the
-- screen's height at that width.
function UI.plan(view, top, lineHeight, measure, screenWidth, screenHeight)
    local plan = UI.layout(view, WIDTH, top, lineHeight, measure)
    if plan.height <= screenHeight - MARGIN then return plan end
    return UI.layout(view, math.max(WIDTH, math.min(WIDE, screenWidth - MARGIN)), top, lineHeight, measure)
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
    for index, line in ipairs(self.lfLines) do
        self:drawText(line, BUTTON_PAD + 2, BUTTON_PAD + (index - 1) * lineHeight,
            COLORS.choice[1], COLORS.choice[2], COLORS.choice[3], 1, UIFont.Small)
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

function Window:onJoypadDown(button, joypadData)
    if button == Joypad.BButton then return UI.closeByPlayer() end
    return ISCollapsableWindowJoypad.onJoypadDown(self, button, joypadData)
end

function Window:onGainJoypadFocus(joypadData)
    ISCollapsableWindowJoypad.onGainJoypadFocus(self, joypadData)
    self:clearJoypadButtonsList()
    for _, button in ipairs(self.lfButtons or {}) do self:insertNewLineOfButtons(button) end
    self.joypadIndex, self.joypadIndexY = 1, 1
end

function Window:prerender()
    -- A conversation torn down without a word (a reload) takes the window with it.
    if not SC.AddonDialogue.isOpen() then return UI.dismiss() end
    ISCollapsableWindowJoypad.prerender(self)
end

function Window:render()
    ISCollapsableWindowJoypad.render(self)
    for _, row in ipairs(self.lfRows or {}) do
        self:drawText(row.text, PAD, row.y, row.color[1], row.color[2], row.color[3], 1, UIFont.Small)
    end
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
    for _, button in ipairs(window.lfButtons or {}) do window:removeChild(button) end
    local core = getCore()
    local plan = UI.plan(view, window:titleBarHeight(), fontHeight(), measure,
        core:getScreenWidth(), core:getScreenHeight())
    window.lfRows, window.lfButtons = plan.rows, {}
    for _, spot in ipairs(plan.buttons) do
        local index, drawing = spot.index, view.view
        local button = ChoiceButton:new(PAD, spot.y, plan.width - PAD * 2, spot.height, "", window, function()
            return SC.AddonDialogue.choose(drawing, index)
        end)
        button.lfLines = spot.lines
        button:initialise()
        window:addChild(button)
        window.lfButtons[#window.lfButtons + 1] = button
    end
    if window:getWidth() ~= plan.width then
        window:setWidth(plan.width)
        window:setX(math.floor((core:getScreenWidth() - plan.width) / 2))
    end
    window:setHeight(plan.height)
    if not window.lfPlaced then
        -- Low and centred: the player and the person stay in view above it.
        window:setY(math.max(20, core:getScreenHeight() - plan.height - BOTTOM))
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
