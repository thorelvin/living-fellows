-- SPDX-License-Identifier: MIT

-- Asks before a save with Living Fellows opens while the mod's Java part
-- isn't running. Without it nobody can appear, and a camp stands empty.
require "ISUI/ISModalRichText"

LivingFellows = LivingFellows or {}
local SC = LivingFellows

SC.LoadWarning = SC.LoadWarning or {}
local Warning = SC.LoadWarning

local WIDTH, HEIGHT = 620, 300
local accepted = nil
-- What is certain in the main menu. "Not ready" is normal there: the Java
-- part only becomes ready with a world and a player.
local BROKEN = { bridge_missing = true, protocol_mismatch = true, bridge_error = true }

-- A newer game than this release knows. The Java part then refuses to run.
local function wrongGame()
    local ok, reason = SC.Call.static(SCBridge, "checkReady")
    reason = ok and tostring(reason or "") or ""
    if string.sub(reason, 1, 24) ~= "requires Project Zomboid" then return nil end
    return "This release of Living Fellows " .. reason .. ". Look for an update of Living Fellows."
end

local function usesLivingFellows(info)
    local mods = info and info.activeMods or ActiveMods.getById("default")
    return mods ~= nil and mods:isModActive(SC.Identity.modId) == true, mods
end

-- The problem and what to do about it, or nil when all is well.
function Warning.reason(fromResetLua)
    local world = getWorld():getWorld()
    if accepted == world then return nil end
    local uses, mods = usesLivingFellows(getSaveInfo(world))
    if not uses then return nil end
    -- The game is about to load this save's own mods and ask again.
    if not fromResetLua and ActiveMods.requiresResetLua(mods) then return nil end
    local status = SC.Actor.bridgeStatus(true)
    if status.ready then return nil end
    if BROKEN[status.code] then return SC.Support.bridgeHelp(status) end
    return status.code == "bridge_not_ready" and wrongGame() or nil
end

local function ask(help, go)
    local text = SC.GameplayUtil.text
    local body = text("UI_SC_LoadWarning_Body",
        "This save uses Living Fellows, but part of the mod isn't running. Your companions won't appear if you open the save now. They stay saved, and come back when this is fixed.")
    local question = text("UI_SC_LoadWarning_Ask", "Open the save anyway?")
    local world = getWorld():getWorld()
    local core = getCore()
    local modal = ISModalRichText:new(core:getScreenWidth() / 2 - WIDTH / 2, core:getScreenHeight() / 2 - HEIGHT / 2,
        WIDTH, HEIGHT, body .. " <LINE> <LINE> " .. help .. " <LINE> <LINE> " .. question, true, nil,
        function(_, button)
            MainScreen.instance.checkSavefileModal = nil
            if button.internal == "YES" then
                accepted = world
                return go()
            end
            MainScreen.resetLuaIfNeeded()
            local pad = JoypadState.getMainMenuJoypad()
            if pad then
                pad.focus = MainScreen.instance
                updateJoypadFocus(pad)
            end
        end)
    modal:initialise()
    modal:addToUIManager()
    modal:setAlwaysOnTop(true)
    MainScreen.instance.checkSavefileModal = modal
    local pad = JoypadState.getMainMenuJoypad()
    if pad then
        pad.focus = modal
        updateJoypadFocus(pad)
    end
    return modal
end

function Warning.install()
    if not MainScreen or not MainScreen.continueLatestSaveAux or MainScreen.LFLoadWarning then return false end
    MainScreen.LFLoadWarning = true
    local continue = MainScreen.continueLatestSaveAux
    MainScreen.continueLatestSaveAux = function(fromResetLua, checkWorldVersion, ...)
        -- A fault in this check must never keep a save shut.
        local ok, help = pcall(Warning.reason, fromResetLua)
        if ok and help then
            if pcall(ask, help, function() return continue(fromResetLua, checkWorldVersion) end) then return end
        end
        return continue(fromResetLua, checkWorldVersion, ...)
    end
    return true
end

return Warning
