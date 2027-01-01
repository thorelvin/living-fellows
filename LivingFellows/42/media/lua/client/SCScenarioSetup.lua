-- SPDX-License-Identifier: MIT
-- A Solo answer belongs to one trip through the starting-location screen.
-- No menu action can start a story or write to a world. Keep the choice in
-- this Lua session only, until the engine confirms creation of that world.
require "SCScenarioUI"
local SC = LivingFellows
local UI, Setup = SC.ScenarioUI, {}
SC.ScenarioSetup = Setup

local installed, draft, armed, incoming
local GAP = 12
-- Lighter than the screen's own buttons, which look like part of the frame.
local GOLD = { r = 0.93, g = 0.78, b = 0.42, a = 1 }

local function supported(mode)
    return mode == GameMode.APOCALYPSE:toString() or mode == GameMode.OUTBREAK:toString()
        or mode == GameMode.RISING:toString() or mode == GameMode.EXTINCTION:toString()
        or mode == GameMode.SANDBOX:toString()
end

local function solo()
    return not isClient() and not isServer() and not getCore():isChallenge()
        and not getCore():isTutorial() and not isDemo()
end

local function forget()
    draft, armed, incoming = nil, nil, nil
    UI.dismissSetup()
end

-- A modded or missing screen should leave the stock controls alone. A
-- displayed choice which could not reach the world is offered there again.
local function protect(callback, ...)
    local ok, detail = pcall(callback, ...)
    if not ok then
        draft, armed, incoming = nil, nil, nil
        -- Retire a partially installed control as well as its pending data.
        pcall(Setup.reset)
        SC.Diagnostics.report("story-setup", nil, "could not offer a story in setup", detail)
    end
end

local function isMenu(link)
    return installed == link and MainScreen.instance == link.main and not link.main.inGame
        and link.main.mapSpawnSelect == link.map and link.main.createWorld == true
end

local function location(link)
    return draft and draft.link == link and isMenu(link) and link.map:isReallyVisible()
end

local function releaseButton(link)
    local list, button = link.map.listbox, link.map.lfStoryButton
    if not button then return end
    if list and list.ISButtonY == button then list:clearISButtonY() end
    button:setVisible(false)
end

local function arrange(link)
    local map, button = link.map, link.map.lfStoryButton
    local left, right = map.backButton:getRight() + GAP, map.nextButton:getX() - GAP
    local room = right - left
    local text, metrics = SC.GameplayUtil.text, getTextManager()
    local label = text("UI_SC_Story_Normal", "Normal play")
    for _, row in ipairs(draft.rows) do
        if row.id == draft.id then
            label = row.label
            if row.outfit then label = UI.outfitChoice(draft.wear, label) end
            break
        end
    end
    local caption = text("UI_SC_SetupButton", "Choose a story") .. ":   " .. label
    local pad = JoypadState.getMainMenuJoypad()
    local hint = not pad and "   [S]" or ""
    local width = metrics:MeasureStringX(UIFont.Small, caption .. hint) + 60
    if width > room then
        caption = text("UI_SC_SetupShort", "Story")
        width = metrics:MeasureStringX(UIFont.Small, caption .. hint) + 60
        button.tooltip = label
    else
        button.tooltip = nil
    end
    if width > room then
        releaseButton(link)
        draft = nil
        return
    end
    width = math.min(room, math.max(220, width))
    button:setTitle(caption .. hint)
    button:setWidth(width)
    button:setX(math.floor(left + (room - width) / 2))
    button:setY(map.backButton:getY())
    button:setHeight(map.backButton:getHeight())
    button:setVisible(true)
    draft.width, draft.pad = map:getWidth(), pad
end

local function show(link)
    if not location(link) or UI.setupWindow() or not link.map.lfStoryButton:isVisible() then return end
    local shown = draft
    local function close()
        if draft == shown then shown.closed = SC.GameplayUtil.nowMs() end
    end
    local function selectStory(id, wear)
        if draft ~= shown or not location(link) then return end
        close()
        shown.id, shown.wear = id, wear == true
        arrange(link)
    end
    UI.openSetup(shown.rows, shown.id, selectStory, close, JoypadState.getMainMenuJoypad(), shown.wear)
end

local function begin(link)
    forget()
    releaseButton(link)
    local selected = link.main.soloScreen.selectedItem
    local mode = selected and selected.data
    if mode and not mode.challenge and not mode.arrowButton and supported(mode.mode) then
        draft = { link = link, mode = mode.mode }
    end
end

local function offer(link)
    local map = link.map
    releaseButton(link)
    if not draft or draft.link ~= link or not isMenu(link)
        or (map.previousScreen ~= "NewGameScreen" and map.previousScreen ~= "WorldSelect")
        or not solo() or getWorld():getGameMode():toString() ~= draft.mode then
        forget()
        return
    end
    local rows = SC.Scenarios.preview()
    if #rows == 0 then forget() return end
    draft = { link = link, mode = draft.mode, map = getWorld():getMap(), rows = rows }
    if not map.lfStoryButton then
        local button = ISButton:new(0, 0, 1, 1, "", link, function() protect(show, link) end)
        button:initialise()
        button:instantiate()
        button.borderColor = { r = GOLD.r, g = GOLD.g, b = GOLD.b, a = GOLD.a }
        button.textColor = { r = GOLD.r, g = GOLD.g, b = GOLD.b, a = GOLD.a }
        map:addChild(button)
        map.lfStoryButton = button
    end
    arrange(link)
end

function Setup.key(key)
    if not installed or not draft or not draft.rows or key ~= Keyboard.KEY_S then return end
    local map = installed.map
    if not location(installed) or UI.setupWindow() or map.textEntry:isFocused()
        or map.seedTextBox:isFocused() or OnScreenKeyboard.IsVisible() or UIManager.isModalVisible() then return end
    protect(show, installed)
end

local function refresh(link)
    if not draft or draft.link ~= link or not draft.rows then return end
    local map = link.map
    local pad = JoypadState.getMainMenuJoypad()
    if draft.width ~= map:getWidth() or draft.pad ~= pad then arrange(link) end
    if not draft then return end
    local list = map.listbox
    if pad and pad.focus == list and not UI.setupWindow() then
        if not list.ISButtonY then list:setISButtonForY(map.lfStoryButton) end
    elseif list.ISButtonY == map.lfStoryButton then
        list:clearISButtonY()
    end
end

local function matches(choice)
    local world = getWorld()
    return solo() and choice.mode == world:getGameMode():toString()
        and choice.map == world:getMap() and choice.world == world:getWorld()
end

local function remember(link)
    local map = link.map
    if not draft or draft.link ~= link or not draft.rows or not isMenu(link)
        or not map.selectedRegion or not map.lfStoryButton:isVisible() then
        forget()
        return
    end
    draft.world = sanitizeWorldName(map.textEntry:getText())
    draft.region = map.selectedRegion
    if draft.world == "" or not matches(draft) then forget() end
end

-- initPlayer is called by the actual Play button, after all profession,
-- appearance and Sandbox choices. Its result is still the game's character.
local function arm(link, character)
    local chosen = draft
    draft, armed, incoming = nil, nil, nil
    if not chosen or chosen.link ~= link or not chosen.world or not isMenu(link)
        or character ~= link.main.charCreationMain or not link.main.desc
        or chosen.region ~= link.map.selectedRegion or not matches(chosen) then return end
    chosen.desc = link.main.desc
    armed = chosen
end

-- These events both belong to this launch. Only scalar menu facts and
-- preview rows travel beyond them. MainScreen is rebuilt for the game.
local function confirm(field)
    local chosen = armed
    armed, incoming = nil, nil
    if not chosen or chosen[field] or not matches(chosen) or not isMenu(chosen.link)
        or chosen.desc ~= chosen.link.main.desc or chosen.region ~= chosen.link.map.selectedRegion then return end
    chosen[field] = true
    if chosen.created and chosen.worldInit then
        chosen.link, chosen.desc, chosen.region = nil, nil, nil
        incoming = chosen
    else
        armed = chosen
    end
end

function Setup.initWorld()
    protect(confirm, "worldInit")
end

function Setup.bindWorld(isNew)
    if isNew ~= true then forget() return end
    protect(confirm, "created")
end

-- Run only after the world store, people, places, household services and
-- add-on scheduler have started, just before the game.ready notification.
function Setup.apply(ready)
    local chosen = incoming
    Setup.reset()
    if not ready or not chosen or not matches(chosen) then return end
    local accepted, reason = SC.Scenarios.applySetup(chosen.rows, chosen.id, chosen.wear)
    if not accepted then
        if chosen.id then UI.explainRejection(chosen.id) end
        SC.Diagnostics.report("story-setup", nil, "story choice unavailable at world start", reason)
    end
end

-- Install on this one front end. Other menus, a restarted Lua environment
-- and in-game character creation never inherit these methods.
local function hook(link, panel, field, handler)
    local prior = panel[field]
    local function wrap(self, ...)
        if installed ~= link then return prior(self, ...) end
        return handler(prior, self, ...)
    end
    link.restore[#link.restore+1] = function()
        if panel[field] == wrap then panel[field] = prior end
    end
    panel[field] = wrap
end

function Setup.reset()
    local link = installed
    installed = nil
    forget()
    if not link then return end
    for _, restore in ipairs(link.restore) do restore() end
    local map = link.map
    releaseButton(link)
    if map.lfStoryButton then
        map:removeChild(map.lfStoryButton)
        map.lfStoryButton = nil
    end
end

function Setup.install()
    Setup.reset()
    local main = MainScreen and MainScreen.instance
    if not main or main.inGame or not main.soloScreen or not main.mapSpawnSelect
        or not main.charCreationMain then return end
    local map = main.mapSpawnSelect
    if not map.listbox or not map.seedTextBox or not map.textEntry or not map.nextButton
        or not map.backButton or not main.soloScreen.clickPlay or not main.charCreationMain.initPlayer
        or not map.clickNext or not map.clickBack or not map.prerender or not map.onKeyRelease then return end
    local link = { main = main, map = map, restore = {} }
    installed = link
    hook(link, main.soloScreen, "clickPlay", function(prior, self, ...)
        protect(begin, link)
        return prior(self, ...)
    end)
    hook(link, map, "setVisible", function(prior, self, value, ...)
        local result = prior(self, value, ...)
        if value then protect(offer, link) end
        return result
    end)
    hook(link, map, "prerender", function(prior, self, ...)
        local result = prior(self, ...)
        if draft and draft.rows then protect(refresh, link) end
        return result
    end)
    hook(link, map, "onKeyRelease", function(prior, self, key)
        if UI.setupWindow() then return end
        if draft and draft.closed and SC.GameplayUtil.nowMs() - draft.closed < 180
            and (key == Keyboard.KEY_RETURN or key == Keyboard.KEY_ESCAPE) then return end
        return prior(self, key)
    end)
    hook(link, map, "clickBack", function(prior, self, ...)
        -- Back can return just one step to the list of map groups. Its Next
        -- button reopens this screen without going through Solo again.
        local mode = self.previousScreen == "WorldSelect" and draft and draft.link == link and draft.mode
        forget()
        releaseButton(link)
        if mode then draft = { link = link, mode = mode } end
        return prior(self, ...)
    end)
    hook(link, map, "clickNext", function(prior, self, ...)
        if UI.setupWindow() then return end
        local result = prior(self, ...)
        protect(remember, link)
        return result
    end)
    hook(link, main.charCreationMain, "initPlayer", function(prior, self, ...)
        local result = prior(self, ...)
        protect(arm, link, self)
        return result
    end)
end

return Setup
