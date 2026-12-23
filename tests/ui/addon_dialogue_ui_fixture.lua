-- SPDX-License-Identifier: MIT
-- Stand-ins for the game's UI classes the add-on conversation window uses:
-- a collapsable joypad window with its title bar buttons, plain buttons,
-- the UI manager, fonts, keys and the gamepad focus. Only what the window
-- touches; drawing is recorded, not done.
ADDON_DIALOGUE_UI = { manager = {}, drawn = {} }
local F = ADDON_DIALOGUE_UI

UIFont = { Small = "small" }
Keyboard = { KEY_ESCAPE = 1, KEY_RETURN = 28, KEY_1 = 2 }
Joypad = { AButton = 0, BButton = 1 }
JoypadState = { players = {} }
F.screen = { width = 1280, height = 720 }
function getCore()
    return { getScreenWidth = function() return F.screen.width end,
        getScreenHeight = function() return F.screen.height end }
end
function getTextManager()
    return { getFontHeight = function() return 15 end,
        MeasureStringX = function(_, _, text) return #text * 7 end }
end
-- As in the game: setting the focus only records it; the next joypad
-- update tells the newly focused element.
function setJoypadFocus(_, element)
    local pad = JoypadState.players[1]
    if not pad then return end
    pad.focus = element
end
function F.updateFocus()
    local pad = JoypadState.players[1]
    if pad and pad.lastfocus ~= pad.focus then
        pad.lastfocus = pad.focus
        if pad.focus then pad.focus:onGainJoypadFocus(pad) end
    end
end

local Element = {}
Element.__index = Element
function Element:derive(name)
    local class = setmetatable({}, { __index = self })
    class.__index, class.Type = class, name
    return class
end
function Element:new(x, y, width, height)
    local object = setmetatable({}, self)
    object.x, object.y, object.width, object.height = x, y, width, height
    object.children, object.visible = {}, true
    return object
end
function Element:initialise() end
function Element:addChild(child) self.children[#self.children + 1] = child; child.parent = self end
function Element:removeChild(child)
    for index = #self.children, 1, -1 do
        if self.children[index] == child then table.remove(self.children, index) end
    end
    child.parent = nil
end
function Element:setVisible(value) self.visible = value end
function Element:isVisible() return self.visible end
function Element:getX() return self.x end
function Element:setX(value) self.x = value end
function Element:getWidth() return self.width end
function Element:setWidth(value) self.width = value end
function Element:getY() return self.y end
function Element:setY(value) self.y = value end
function Element:getHeight() return self.height end
function Element:setHeight(value) self.height = value end
function Element:bringToTop() self.onTop = true end
function Element:setAlwaysOnTop(value) self.alwaysOnTop = value end
function Element:setEnable(value) self.enable = value end
function Element:setWantKeyEvents(value) self.wantKeys = value end
function Element:drawText(text, x, y) F.drawn[#F.drawn + 1] = { text = text, x = x, y = y, owner = self } end
function Element:prerender() end
function Element:render() end

ISButton = Element:derive("ISButton")
function ISButton:new(x, y, width, height, title, target, onclick)
    local object = Element.new(self, x, y, width, height)
    object.title, object.target, object.onclick, object.isButton = title, target, onclick, true
    return object
end
function ISButton:forceClick() return self.onclick(self.target, self) end

ISCollapsableWindowJoypad = Element:derive("ISCollapsableWindowJoypad")
function ISCollapsableWindowJoypad:new(x, y, width, height)
    local object = Element.new(self, x, y, width, height)
    object.resizable = true
    return object
end
function ISCollapsableWindowJoypad:createChildren()
    self.closeButton = ISButton:new(1, 1, 14, 14, "", self, function(window) window:close() end)
    self.pinButton = ISButton:new(20, 1, 14, 14, "", self, function() end)
    self.collapseButton = ISButton:new(40, 1, 14, 14, "", self, function() end)
    self.resizeShown = self.resizable
    for _, button in ipairs({ self.closeButton, self.pinButton, self.collapseButton }) do self:addChild(button) end
end
function ISCollapsableWindowJoypad:addToUIManager()
    if not self.created then
        self.created = true
        self:createChildren()
    end
    F.manager[#F.manager + 1] = self
end
function ISCollapsableWindowJoypad:removeFromUIManager()
    for index = #F.manager, 1, -1 do
        if F.manager[index] == self then table.remove(F.manager, index) end
    end
    self.removed = true
end
function ISCollapsableWindowJoypad:setTitle(title) self.title = title end
function ISCollapsableWindowJoypad:titleBarHeight() return 16 end
function ISCollapsableWindowJoypad:onGainJoypadFocus() self.joypadFocused = true end
function ISCollapsableWindowJoypad:clearJoypadButtonsList() self.joypadButtons = {} end
function ISCollapsableWindowJoypad:insertNewLineOfButtons(button)
    self.joypadButtons[#self.joypadButtons + 1] = button
end
function ISCollapsableWindowJoypad:onJoypadDown(button)
    if button == Joypad.AButton then
        local selected = self.joypadButtons and self.joypadButtons[self.joypadIndexY or 1]
        if selected then selected:forceClick() end
    end
end

function F.inManager(window)
    for _, entry in ipairs(F.manager) do
        if entry == window then return true end
    end
    return false
end
