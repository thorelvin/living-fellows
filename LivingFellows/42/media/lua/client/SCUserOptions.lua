-- SPDX-License-Identifier: MIT

-- Player preferences live in the game's built-in Options > Mods file, not in
-- world sandbox settings or companion save data. Register before the options
-- screen is built; load again on game start before the first NPC update.
require "SCNamespace"
if PZAPI == nil or PZAPI.ModOptions == nil then
    require "PZAPI/ModOptions"
end

local SC = LivingFellows
SC.UserOptions = SC.UserOptions or {}
local UserOptions = SC.UserOptions

local MOD_ID = "LivingFellows"
local LEGACY_MOD_ID = "SurvivorCompanion"
local scopedStorage = type(getModStorage) == "function"
local legacyOptionsReady = false
local CHATTER = { "normal", "less", "rare" }
local COUGH_SNEEZES = { "normal", "rare", "off" }
local NATURAL = { "full", "calm", "off" }
local SPEECH_COLORS = { "speaker", "white" }
local LAMP = { "flash", "steady", "off" }
local BANDIT_CAMPS = { "world", "none", "fewer", "more" }
local values = {
    showTips = true,
    chatter = "normal",
    naturalBehaviour = "full",
    coughSneezes = "normal",
    ordinaryColds = true,
    protectRecruitedCompanions = false,
    banditsCompatibility = true,
    alifeCompatibility = true,
    banditCamps = "world",
    speechColors = "speaker",
    terminalLamp = "flash",
    emmaMissedLog = not scopedStorage,
}

local api = PZAPI.ModOptions
local options = api:getOptions(MOD_ID)
if options == nil then
    options = api:create(MOD_ID, "UI_SC_ModOptions_Title")
end

local function combo(id, label, tooltip, choices, choiceLabels)
    local option = options:getOption(id)
    if option == nil then
        option = options:addComboBox(id, label, tooltip)
        for index, key in ipairs(choices) do
            option:addItem(choiceLabels[index], index == 1)
        end
    end
    return option
end

local function tickBox(id, label, default, tooltip)
    return options:getOption(id) or options:addTickBox(id, label, default, tooltip)
end

local chatterOption = combo("chatter", "UI_SC_ModOptions_Chatter",
    "UI_SC_ModOptions_Chatter_Tooltip", CHATTER, {
        "UI_SC_ModOptions_Normal", "UI_SC_ModOptions_Less", "UI_SC_ModOptions_Rare",
    })
local coughOption = combo("coughSneezes", "UI_SC_ModOptions_CoughSneezes",
    "UI_SC_ModOptions_CoughSneezes_Tooltip", COUGH_SNEEZES, {
        "UI_SC_ModOptions_Normal", "UI_SC_ModOptions_Rare", "UI_SC_ModOptions_Off",
    })
local coldOption = tickBox("ordinaryColds", "UI_SC_ModOptions_OrdinaryColds",
    true, "UI_SC_ModOptions_OrdinaryColds_Tooltip")
local protectionOption = tickBox("protectRecruitedCompanions",
    "UI_SC_ModOptions_ProtectRecruitedCompanions", false,
    "UI_SC_ModOptions_ProtectRecruitedCompanions_Tooltip")
local banditsOption = tickBox("banditsCompatibility", "UI_SC_ModOptions_BanditsCompatibility",
    true, "UI_SC_ModOptions_BanditsCompatibility_Tooltip")
local alifeOption = tickBox("alifeCompatibility", "UI_SC_ModOptions_ALifeCompatibility",
    true, "UI_SC_ModOptions_ALifeCompatibility_Tooltip")
local banditCampsOption = combo("banditCamps", "UI_SC_ModOptions_BanditCamps",
    "UI_SC_ModOptions_BanditCamps_Tooltip", BANDIT_CAMPS, {
        "UI_SC_ModOptions_BanditCampsWorld", "UI_SC_ModOptions_BanditCampsNone",
        "UI_SC_ModOptions_BanditCampsFewer", "UI_SC_ModOptions_BanditCampsMore",
    })
local speechColorsOption = combo("speechColors", "UI_SC_ModOptions_SpeechColors",
    "UI_SC_ModOptions_SpeechColors_Tooltip", SPEECH_COLORS, {
        "UI_SC_ModOptions_SpeakerColors", "UI_SC_ModOptions_WhiteText",
    })
local lampOption=combo("terminalLamp","UI_SC_ModOptions_TerminalLamp","UI_SC_ModOptions_TerminalLamp_Tooltip",LAMP,{
    "UI_SC_ModOptions_LampFlash","UI_SC_ModOptions_LampSteady","UI_SC_ModOptions_LampOff"})
local tipsOption=tickBox("showTips","UI_SC_ModOptions_ShowTips",true,"UI_SC_ModOptions_ShowTips_Tooltip")
local emmaLogOption=tickBox("emmaMissedLog","UI_SC_ModOptions_EmmaMissedLog",true,"UI_SC_ModOptions_EmmaMissedLog_Tooltip")
local naturalOption = combo("naturalBehaviour", "UI_SC_ModOptions_Natural",
    "UI_SC_ModOptions_Natural_Tooltip", NATURAL, {
        "UI_SC_ModOptions_NaturalFull", "UI_SC_ModOptions_NaturalCalm", "UI_SC_ModOptions_Off",
    })
local resetTipsOption
if type(options.addButton)=="function" then
    if not options:getOption("resetTips") then
        options:addButton("resetTips","UI_SC_ModOptions_ResetTips","UI_SC_ModOptions_ResetTips_Tooltip",function()
            if SC.Guidance then SC.Guidance.resetTips() end
            UserOptions.setShowTips(true)
        end)
    end
else
    resetTipsOption=tickBox("resetTips","UI_SC_ModOptions_ResetTips",false,"UI_SC_ModOptions_ResetTips_Tooltip")
end

-- The game's Mods page shows tooltips for tick boxes and drops the ones on dropdowns.
local function showDropdownTooltips()
    for _, option in ipairs(options.data) do
        if option.type == "combobox" and option.tooltip and option.element then
            option.element:setToolTipMap({ defaultTooltip = getText(option.tooltip) })
        end
    end
end
if MainOptions and type(MainOptions.addModOptionsPanel) == "function" and not MainOptions.LFTooltipsWrapped then
    MainOptions.LFTooltipsWrapped = true
    local addPanel = MainOptions.addModOptionsPanel
    MainOptions.addModOptionsPanel = function(...)
        addPanel(...)
        pcall(showDropdownTooltips)
    end
end

local function seedLegacyOptions()
    if api:getOptions(LEGACY_MOD_ID) ~= nil then return end
    local reader
    if scopedStorage then
        local storage = getModStorage()
        reader = storage:reader("ModOptions.ini")
        if not reader and storage:exists("ModOptions.ini") then error("Could not read saved mod options") end
    else
        reader = getFileReader("ModOptions.ini", false)
    end
    if not reader then return end
    local legacy, consumed = {}, nil
    local read, reason = pcall(function()
        while true do
            local line = reader:readLine()
            if not line then break end
            local kind, id, token = line:match("^([^|]+)|" .. LEGACY_MOD_ID .. "|([^|]+)|([^|]+)$")
            local option = id and options:getOption(id)
            if option and kind == option.type then
                consumed = consumed or {}
                consumed[id] = { values = {} }
                if kind == "tickbox" and (token == "true" or token == "false") then
                    legacy[id] = token == "true"
                elseif kind == "combobox" then
                    local index = tonumber(token)
                    if index and index % 1 == 0 and index >= 1 and index <= #option.values then
                        legacy[id] = index
                    end
                end
            end
        end
    end)
    reader:close()
    if not read then error(reason) end
    if not consumed then return end

    -- The next stock load applies current settings over these defaults. The old
    -- rows are recognized by the reader and omitted by the next ordinary save.
    -- Register in Dict only so the migration creates no second Options group.
    for id, value in pairs(legacy) do
        options:getOption(id):setValue(value)
    end
    api.Dict[LEGACY_MOD_ID] = { dict = consumed }
end

local function seedLegacyOnce()
    if not legacyOptionsReady and (scopedStorage or type(getFileReader) == "function") then
        legacyOptionsReady = pcall(seedLegacyOptions)
    end
end
seedLegacyOnce()

function UserOptions.setShowTips(value)
    tipsOption:setValue(value==true);values.showTips=value==true
    if type(api.save)=="function" then pcall(api.save,api) end
end

local function selectedChoice(option, choices)
    local index = tonumber(option.selected)
    if index == nil or index % 1 ~= 0 or index < 1 or index > #choices then
        index = 1
        option:setValue(index)
    end
    return choices[index]
end

function UserOptions.get(key)
    return values[key]
end

-- The native gates need the live choices before a new actor's first update.
function UserOptions.syncNative()
    if SCBridge == nil then return false end
    local ok, result, comfortResult = pcall(function()
        local protection = SCBridge.setProtectRecruitedCompanions(
            values.protectRecruitedCompanions == true)
        local comfort = SCBridge.setCompanionComfortOptions(
            values.coughSneezes, values.ordinaryColds == true)
        return protection, comfort
    end)
    return ok and result ~= false and comfortResult ~= false
end

function UserOptions.apply()
    values.showTips=tipsOption:getValue()==true
    values.emmaMissedLog = (not scopedStorage or legacyOptionsReady) and emmaLogOption:getValue() == true
    if resetTipsOption and resetTipsOption:getValue()==true then
        resetTipsOption:setValue(false)
        if SC.Guidance then SC.Guidance.resetTips() end
        tipsOption:setValue(true);values.showTips=true
    end
    local priorCoughSneezes = values.coughSneezes
    local priorOrdinaryColds = values.ordinaryColds
    values.chatter = selectedChoice(chatterOption, CHATTER)
    values.naturalBehaviour = selectedChoice(naturalOption, NATURAL)
    values.coughSneezes = selectedChoice(coughOption, COUGH_SNEEZES)
    values.ordinaryColds = coldOption:getValue() == true
    values.protectRecruitedCompanions = protectionOption:getValue() == true
    values.banditsCompatibility = banditsOption:getValue() == true
    values.alifeCompatibility = alifeOption:getValue() == true
    values.banditCamps = selectedChoice(banditCampsOption, BANDIT_CAMPS)
    SC.Config.setBanditCampRate(values.banditCamps)
    values.speechColors = selectedChoice(speechColorsOption, SPEECH_COLORS)
    values.terminalLamp = selectedChoice(lampOption,LAMP)
    if SC.State and SC.State.active and SC.BanditsAdapter then SC.BanditsAdapter.initialize() end
    if SC.State and SC.State.active and SC.ALifeAdapter then SC.ALifeAdapter.initialize() end
    UserOptions.syncNative()
    if (priorCoughSneezes ~= values.coughSneezes
            or priorOrdinaryColds ~= values.ordinaryColds)
        and SC.Gestures ~= nil
        and type(SC.Gestures.applyNativeOptions) == "function" then
        SC.Gestures.applyNativeOptions()
    end
end

function UserOptions.load()
    seedLegacyOnce()
    local ok, reason = pcall(function() api:load() end)
    if not ok then return false, tostring(reason) end
    UserOptions.apply()
    return true
end

-- MainOptions calls this immediately after applying its controls and before
-- the built-in ModOptions.ini save. Gameplay sees the new values in this frame.
function options:apply()
    UserOptions.apply()
end

return UserOptions
