-- SPDX-License-Identifier: MIT
-- The engine's side of the game's own UI Lua, for the story window's test.
-- ISUIElement, ISPanelJoypad, ISButton, ISScrollBar, ISScrollingListBox and
-- JoyPadSetup are the game's files; this stands in for the Java element
-- under them, the UI manager's hit testing and key routing (as in
-- UIManager.java and UIElement.java, 42.23), the screen, the fonts, the
-- clock's speed and the game's menu. Drawing is recorded, not done.
SCENARIO_UI = { manager = {}, drawn = {}, screen = { width = 1280, height = 720 }, line = 15, letter = 7,
    speed = 1, speeds = {}, mouse = { x = -1, y = -1 } }
local F = SCENARIO_UI
function require() return true end
function isServer() return false end
function isClient() return false end

-- Java element -----------------------------------------------------------------
local Element = {}
Element.__index = Element
UIElement = { new = function(owner)
    return setmetatable({ owner = owner, controls = {}, visible = true, yScroll = 0, scrollHeight = 0,
        consume = true }, Element)
end }
for _, field in ipairs({ "X", "Y", "Width", "Height", "ScrollHeight", "YScroll" }) do
    local key = field:sub(1, 1):lower() .. field:sub(2)
    Element["set" .. field] = function(self, value) self[key] = value end
    Element["get" .. field] = function(self) return self[key] end
end
for _, name in ipairs({ "setAnchorLeft", "setAnchorRight", "setAnchorTop", "setAnchorBottom",
    "setWantExtraMouseEvents", "setForceCursorVisible", "repaintStencilRect",
    "setScrollWithParent", "DrawTexture", "DrawTextureColor", "DrawTextureScaled", "DrawTextureScaledAspect" }) do
    Element[name] = function() end
end
function Element:setStencilRect(x, y, width, height)
    self.clip = { top = y, bottom = y + height, left = x, right = x + width }
end
function Element:clearStencilRect() self.clip = nil end
function Element:getXScroll() return 0 end
function Element:setWantKeyEvents(value) self.wantKeys = value end
function Element:setConsumeMouseEvents(value) self.consume = value end
function Element:isConsumeMouseEvents() return self.consume end
function Element:setAlwaysOnTop(value) self.alwaysOnTop = value end
function Element:bringToTop() F.top = self end
function Element:setCapture(value) self.capture = value end
function Element:isCapture() return self.capture == true end
function Element:setVisible(value) self.visible = value end
function Element:isVisible() return self.visible end
function Element:isReallyVisible()
    if self.parent then return self.visible and self.parent:isReallyVisible() end
    return self.visible and F.inManager(self)
end
function Element:AddChild(child) self.controls[#self.controls + 1] = child; child.parent = self end
function Element:RemoveChild(child)
    for index = #self.controls, 1, -1 do
        if self.controls[index] == child then table.remove(self.controls, index) end
    end
    child.parent = nil
end
function Element:getScrollChildren() return false end
function Element:getAbsoluteX() return self.x + (self.parent and self.parent:getAbsoluteX() or 0) end
function Element:getAbsoluteY() return self.y + (self.parent and self.parent:getAbsoluteY() or 0) end
function Element:isPointOver(x, y)
    local ax, ay = self:getAbsoluteX(), self:getAbsoluteY()
    return x >= ax and y >= ay and x < ax + self.width and y < ay + self.height
end
function Element:isMouseOver() return self.visible and self:isPointOver(F.mouse.x, F.mouse.y) end
function Element:DrawText(font, text, x, y, r, g, b)
    F.drawn[#F.drawn + 1] = { owner = self.owner, text = text, font = font, x = self:getAbsoluteX() + x,
        y = self:getAbsoluteY() + self.yScroll + y, color = { r, g, b }, clip = self.clip }
end
function Element:DrawTextCentre(font, text, x, y) self:DrawText(font, text, x, y) end
function Element:DrawTextureScaledColor(_, x, y, width, height, r, g, b, a)
    F.drawn[#F.drawn + 1] = { owner = self.owner, x = self:getAbsoluteX() + x,
        y = self:getAbsoluteY() + self.yScroll + y, width = width, height = height, color = { r, g, b }, alpha = a }
end

-- A Lua handler's answer as Java reads it: nothing returned counts as taken.
local function handle(element, name, ...)
    local handler = element.owner[name]
    if not handler then return false end
    local taken = handler(element.owner, ...)
    return taken == nil or taken == true
end
local function mouse(element, name, x, y)
    if not element.visible then return false end
    local taken = false
    for index = #element.controls, 1, -1 do
        local child = element.controls[index]
        local cx, cy = x - child.x, y - child.y
        if not taken and (cx >= 0 and cy >= 0 and cx < child.width and cy < child.height or child:isCapture()) then
            if mouse(child, name, cx, cy) then taken = true end
        elseif child.owner[name .. "Outside"] then
            child.owner[name .. "Outside"](child.owner, cx, cy)
        end
    end
    if taken then return true end
    return handle(element, name, x, y - element.yScroll)
end

-- UI manager ---------------------------------------------------------------------
function F.inManager(element)
    for _, entry in ipairs(F.manager) do if entry == element then return true end end
    return false
end
local function route(name, x, y)
    F.mouse.x, F.mouse.y = x, y
    for index = #F.manager, 1, -1 do
        local element = F.manager[index]
        if element.visible and element:isPointOver(x, y) and mouse(element, name, x - element.x, y - element.y) then
            return true
        end
    end
    return false
end
-- True when some window took the click, so the world never sees it.
function F.click(x, y)
    local down = route("onMouseDown", x, y)
    return route("onMouseUp", x, y) and down
end
function F.rightClick(x, y)
    local down = route("onRightMouseDown", x, y)
    return route("onRightMouseUp", x, y) and down
end
-- The wheel goes to the children first, and only an answer of true takes it.
local function wheel(element, amount)
    for index = #element.controls, 1, -1 do
        local child = element.controls[index]
        if child.visible and (child:isPointOver(F.mouse.x, F.mouse.y) or child:isCapture()) and wheel(child, amount) then
            return element.consume
        end
    end
    return element.owner.onMouseWheel ~= nil and element.owner:onMouseWheel(amount) == true
end
function F.wheel(x, y, amount)
    F.mouse.x, F.mouse.y = x, y
    for index = #F.manager, 1, -1 do
        local element = F.manager[index]
        if element.visible and element:isPointOver(x, y) and wheel(element, amount) then return true end
    end
    return false
end
-- True when some window took the key, so no key binding sees it.
function F.key(key, releaseOnly)
    for index = #F.manager, 1, -1 do
        local element = F.manager[index]
        if element.visible and element.wantKeys and element.owner.isKeyConsumed
            and element.owner:isKeyConsumed(key) then
            if not releaseOnly and element.owner.onKeyPress then element.owner:onKeyPress(key) end
            if element.owner.onKeyRelease then element.owner:onKeyRelease(key) end
            return true
        end
    end
    return false
end
function F.frame()
    F.drawn = {}
    local function draw(element)
        if not element.visible then return end
        if element.owner.prerender then element.owner:prerender() end
        for _, child in ipairs(element.controls) do draw(child) end
        if element.owner.render then element.owner:render() end
    end
    for _, element in ipairs({ unpack(F.manager) }) do draw(element) end
end

UIManager = {
    isModalVisible = function() return F.modal == true end,
    AddUI = function(element) F.manager[#F.manager + 1] = element end,
    RemoveElement = function(element)
        for index = #F.manager, 1, -1 do
            if F.manager[index] == element then table.remove(F.manager, index) end
        end
    end,
    getUI = function() return { size = function() return 0 end } end,
    getMillisSinceLastRender = function() return 33 end,
    getSpeedControls = function() return SCENARIO_UI.speedControls end,
}

-- Screen, fonts, keys, sounds ------------------------------------------------------
OnScreenKeyboard = { IsVisible = function() return F.keyboard == true end }
UIFont = { Small = "small", Medium = "medium", Large = "large" }
function getTextManager()
    local font = { getLineHeight = function() return F.line end }
    return {
        getFontHeight = function(_, name) return name == UIFont.Large and F.line * 2 or F.line end,
        getFontFromEnum = function() return font end,
        MeasureStringY = function() return F.line end,
        MeasureStringX = function(_, name, text) return #text * (name == UIFont.Large and F.letter * 2 or F.letter) end,
    }
end
Keyboard = { KEY_ESCAPE = 1, KEY_F2 = 60, KEY_E = 18, KEY_TAB = 15, KEY_PRIOR = 201, KEY_NEXT = 209,
    KEY_UP = 200, KEY_DOWN = 208, KEY_RETURN = 28 }
KeybindId = { MAIN_MENU = "Main Menu" }
F.menuKey = Keyboard.KEY_ESCAPE
function getCore()
    return {
        getScreenWidth = function() return F.screen.width end,
        getScreenHeight = function() return F.screen.height end,
        getOptionControllerButtonStyleString = function() return "" end,
        getKey = function(_, id) return id == KeybindId.MAIN_MENU and F.menuKey or -1 end,
        isKey = function(_, id, key) return id == KeybindId.MAIN_MENU and key == F.menuKey end,
    }
end
function getISUIStackTrace() return "" end
function isTable(value) return type(value) == "table" end
function getSoundManager() return { playUISound = function() end } end
function getMouseX() return F.mouse.x end
function getMouseY() return F.mouse.y end
function getTexture() return { Type = "Texture", getWidth = function() return 16 end, getHeight = function() return 16 end } end
UITransition = { new = function()
    return { setFadeIn = function() end, update = function() end, fraction = function() return 0 end }
end }

-- The clock's speed and the game's menu ----------------------------------------------
function getGameSpeed() return F.speed end
function setGameSpeed(value) F.speed = value; F.speeds[#F.speeds + 1] = value end
function isGamePaused() return F.speed == 0 end
F.speedControls = {
    getCurrentGameSpeed = function() return F.speed end,
    ButtonClicked = function(_, name) if name == "Play" then setGameSpeed(1) end end,
}
function getGameTime() return { getTrueMultiplier = function() return 1 end } end
-- Hides every window while it is open, as ISUIHandler and MainScreen.lua do.
local hidden = {}
local menu = { visible = false }
MainScreen = { instance = menu }
menu.inGame = true
function menu:isVisible() return self.visible end
function menu:isReallyVisible() return self.visible end
function menu:setVisible(value) self.visible = value end
function menu:addToUIManager() end
function menu:removeFromUIManager() end
function menu:onEnterFromGame() end
function menu:onReturnToGame() end
function menu:toString() return "menu" end
function menu:onGainJoypadFocus() end
function menu:onLoseJoypadFocus() end
function menu:onJoypadButtonReleased() end
function menu:getJoypadNavigateStartDelay() return 250 end
function menu:getCurrentFocusForController() return self.mapSpawnSelect end
-- The setup dialog sits above the map. Count any input that reaches it.
function F.setupMap()
    local map = ISPanel:new(0, 0, F.screen.width, F.screen.height)
    map:initialise()
    map:instantiate()
    map:addToUIManager()
    map:setWantKeyEvents(true)
    map.leaks = 0
    function map:leak() self.leaks = self.leaks + 1 return true end
    map.onMouseDown, map.onMouseUp, map.onMouseWheel = map.leak, map.leak, map.leak
    map.onRightMouseDown, map.onRightMouseUp = map.leak, map.leak
    function map:isKeyConsumed(key) return true end
    map.onKeyRelease, map.onJoypadDown = map.leak, map.leak
    local function entry()
        return {
            isReallyVisible = function() return map:isReallyVisible() end,
            isFocused = function(self) return self.focused end,
            focus = function(self) self.focused = true end,
            unfocus = function(self) self.focused = false end,
        }
    end
    map.textEntry, map.seedPanel = entry(), { seedTextBox = entry() }
    menu.mapSpawnSelect, menu.inGame = map, false
    menu:setVisible(true)
    return map
end
ISUIHandler = { setVisibleAllUI = function(visible)
    if visible then
        for _, element in ipairs(hidden) do element.owner:setVisible(true) end
        hidden = {}
        return
    end
    for _, element in ipairs(F.manager) do
        if element.visible then
            hidden[#hidden + 1] = element
            element.owner:setVisible(false)
        end
    end
end }
function setShowPausedMessage() end
function getCell() return { setDrag = function() end, getDrag = function() end } end
-- The key for the game's menu: nothing happens when a window keeps it.
function F.pressMenuKey()
    if F.key(F.menuKey == 0 and Keyboard.KEY_ESCAPE or F.menuKey) then return end
    ISUIHandler.setVisibleAllUI(menu:isVisible())
    menu:setVisible(not menu:isVisible())
    if menu:isVisible() then
        setGameSpeed(0)
        JoypadState.saveAllFocus()
    else
        setGameSpeed(1)
        JoypadState.restoreAllFocus()
    end
end

-- What JoyPadSetup.lua needs to load, and one controller ------------------------------
local nothing = function() end
DebugType = setmetatable({}, { __index = function()
    return { debugln = nothing, noise = nothing, printStackTrace = nothing, warn = nothing, trace = nothing }
end })
LogSeverity = {}
function getDebug() return false end
JoypadButton = { A = 0, B = 1, X = 2, Y = 3, LeftBump = 4, RightBump = 5, Back = 6, Start = 7, LeftStick = 8,
    RightStick = 9, Guide = 10, DPadUp = 11, DPadRight = 12, DPadDown = 13, DPadLeft = 14,
    isButtonDown = function(id, index) return id == 0 and F.held == index end,
    fromIndex = function(index) return index end }
JoypadAxis1d = { LeftStickX = 1, LeftStickY = 2, RightStickX = 3, RightStickY = 4, LeftTrigger = 5, RightTrigger = 6 }
JoypadAxis2d = { LeftStick = 1, RightStick = 2 }
JoypadIconTextureGetter = {
    new = function() return { Type = "Texture", icon = true, setFileNamePrefix = nothing } end,
    instanceof = function(_, texture) return texture.icon == true end,
}
function getButtonCount() return 16 end
F.held = -1
function isJoypadConnected(id) return id == 0 end
function getMaxActivePlayers() return 4 end
function getTimestampMs() return 1000 end
function setPlayerButtonsActive() end
function setJoypadIgnoreAim() end
function setJoypadIgnoreAimUntilCentered() end
for _, name in ipairs({ "isJoypadPressed", "isJoypadLTPressed", "isJoypadRTPressed" }) do
    _G[name] = function() return false end
end
-- The D-pad is polled as a direction as well as a button.
function isJoypadUp(id) return id == 0 and F.held == JoypadButton.DPadUp end
function isJoypadDown(id) return id == 0 and F.held == JoypadButton.DPadDown end
function isJoypadLeft(id) return id == 0 and F.held == JoypadButton.DPadLeft end
function isJoypadRight(id) return id == 0 and F.held == JoypadButton.DPadRight end
function getPlayerRadialMenu() end
ISVehicleRegulator = { onJoypadReleaseX = function() end }
function getPlayerData() end
function getJoypadMovementAxisX() return 0 end
getJoypadMovementAxisY, getJoypadAimingAxisX, getJoypadAimingAxisY =
    getJoypadMovementAxisX, getJoypadMovementAxisX, getJoypadMovementAxisX
Events = setmetatable({}, { __index = function(self, name)
    local event = { Add = nothing, Remove = nothing }
    self[name] = event
    return event
end })
