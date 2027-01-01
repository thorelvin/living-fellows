-- SPDX-License-Identifier: MIT
W = { uses = true, resets = false, ready = false, code = "bridge_missing", notReady = "no player yet", world = "one", opened = 0, closed = 0 }
function require() end
local mods = { isModActive = function(_, id) return W.uses and id == LivingFellows.Identity.modId end }
ActiveMods = { getById = function() return mods end, requiresResetLua = function() return W.resets end }
function getSaveInfo() if W.broken then error("unreadable") end return { activeMods = not W.old and mods or nil } end
function getWorld() return { getWorld = function() return W.world end } end
function getCore() return { getScreenWidth = function() return 1280 end, getScreenHeight = function() return 720 end } end
JoypadState = { getMainMenuJoypad = function() return W.pad end }
function updateJoypadFocus() end
ISModalRichText = {}
function ISModalRichText:new(_, _, _, _, text, _, _, click)
    local modal = { text = text, click = click }
    for _, name in ipairs({ "initialise", "addToUIManager", "setAlwaysOnTop" }) do modal[name] = function() end end
    W.modal = modal
    return modal
end
MainScreen = { instance = {}, continueLatestSaveAux = function(from, version) W.opened, W.from, W.version = W.opened + 1, from, version end,
    resetLuaIfNeeded = function() W.closed = W.closed + 1 end }
LivingFellows.GameplayUtil = { text = function(_, fallback) return fallback end }
LivingFellows.Actor = { bridgeStatus = function() return { ready = W.ready, code = W.code } end }
SCBridge = {}
LivingFellows.Call = { static = function(_, name) if name == "checkReady" then return true, W.notReady end return false end }
LivingFellows.Support = { bridgeHelp = function(status) return "Help for " .. status.code end }
