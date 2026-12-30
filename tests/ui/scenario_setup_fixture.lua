-- SPDX-License-Identifier: MIT
-- Stock screen boundaries used by SCScenarioSetup. The modal window and
-- declaration host have their own groups. Only the setup hooks run here.
SCENARIO_SETUP = {}
local F, SC = SCENARIO_SETUP, LivingFellows
GameMode = {}
for _, mode in ipairs({ "APOCALYPSE", "OUTBREAK", "RISING", "EXTINCTION", "SANDBOX" }) do
    GameMode[mode] = { name = mode, toString = function(self) return self.name end }
end
function getWorld() return F.world end
function sanitizeWorldName(text) return (text:gsub("!", "")) end
function isDemo() return F.demo end
function isClient() return F.client end
function isServer() return F.server end
function getCore()
    return { isChallenge = function() return F.challenge end, isTutorial = function() return F.tutorial end }
end
function getTextManager() return { MeasureStringX = function(_, font, text) return #text * 7 end } end
UIFont = { Small = 1 }
Keyboard = { KEY_RETURN = 1, KEY_ESCAPE = 2, KEY_S = 3 }
OnScreenKeyboard = { IsVisible = function() return F.keyboard end }
UIManager = { isModalVisible = function() return F.modal end }
JoypadState = { getMainMenuJoypad = function() return F.pad end }
ISButton = {}
function ISButton:new(x, y, width, height, title, target, click)
    local button = { click = click, initialise = function() end, instantiate = function() end }
    function button:isVisible() return self.visible end
    for _, property in ipairs({ "Visible", "Title", "Width", "Height", "X", "Y" }) do
        local field = string.lower(property)
        button["set" .. property] = function(self, value) self[field] = value end
    end
    return button
end

SC.GameplayUtil = { text = function(_, fallback) return fallback end, nowMs = getTimestampMs }
SC.Diagnostics = { report = function(_, _, message, reason) F.failure = { message, reason } end }
SC.ScenarioUI = {
    setupWindow = function() return F.window end,
    dismissSetup = function() F.window = nil end,
    explainRejection = function(id) F.rejectedId = id end,
    outfitChoice = function(wear, label) return (wear and "Wear " or "Keep ") .. label end,
    openSetup = function(rows, id, choose, close, pad, wear)
        F.window = { rows = rows, id = id, choose = choose, close = close, pad = pad, wear = wear }
    end,
}
SC.Scenarios = {
    preview = function()
        F.previewed = F.previewed + 1
        F.rows = F.empty and {} or { { id = "author:one", label = "Safe house" } }
        return F.rows
    end,
    applySetup = function(rows, id, wear)
        F.calls = F.calls + 1
        F.answer = { rows = rows, id = id, wear = wear }
        if F.refuse then return false, "scenario_not_found" end
        return true
    end,
}

function F.menu(mode)
    SC.ScenarioSetup.reset()
    F.demo, F.client, F.server, F.tutorial, F.challenge, F.empty, F.refuse = nil, nil, nil, nil, nil, nil, nil
    F.keyboard, F.modal, F.pad, F.name, F.answer, F.failure = nil, nil, nil, nil, nil, nil
    F.calls, F.previewed, F.rejectedId = 0, 0, nil
    F.world = {
        mode = GameMode[mode or "RISING"], map = "Kentucky",
        getGameMode = function(self) return self.mode end,
        getMap = function(self) return self.map end,
        getWorld = function(self) return self.name end,
    }
    local list = {}
    function list:setISButtonForY(button) self.ISButtonY = button end
    function list:clearISButtonY() self.ISButtonY = nil end
    local function focused(self) return self.focused end
    local map = {
        listbox = list, width = 850, previousScreen = "NewGameScreen", selectedRegion = {},
        textEntry = { isFocused = focused, getText = function() return F.name or "Trip!" end },
        seedTextBox = { isFocused = focused },
        backButton = { getRight = function() return 100 end, getY = function() return 5 end,
            getHeight = function() return 26 end },
        nextButton = { getX = function() return F.map.width - 100 end },
    }
    function map:getWidth() return self.width end
    function map:isReallyVisible() return self.visible end
    function map:setVisible(value) self.visible = value return "visible" end
    function map:addChild(button) self.child = button end
    function map:removeChild(button) if self.child == button then self.child = nil end end
    function map:clickNext()
        F.world.name = sanitizeWorldName(self.textEntry:getText())
        self:setVisible(false)
        return "next"
    end
    function map:clickBack() self:setVisible(false) return "back" end
    function map:prerender() return "draw" end
    function map:onKeyRelease(key) return key end
    local main = { createWorld = true, mapSpawnSelect = map, charCreationMain = {}, desc = {},
        soloScreen = { selectedItem = { data = { mode = F.world.mode.name } } } }
    function main.soloScreen:clickPlay(value) return value end
    function main.charCreationMain:initPlayer() return main.desc end
    MainScreen = { instance = main }
    F.map, F.main, F.original = map, main, map.clickNext
    SC.ScenarioSetup.install()
    return map
end
