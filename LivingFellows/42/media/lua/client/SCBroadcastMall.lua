-- SPDX-License-Identifier: MIT
-- The Last Broadcast: the radio in the mall. It stands on the table in the
-- security room, switched on, and nothing turns it off: not the switch, the
-- dial, the volume or the battery. It can't be picked up, turned round or
-- taken apart. A sledgehammer or a fire still works, and then it is gone for
-- good. Only this one radio, and only in the story; every other radio is the
-- game's own. Without the mod it is an ordinary radio.
local SC = LivingFellows
local M = {}
SC.BroadcastMall = M

M.MARK = "LF_LastBroadcastRadio"
-- Crossroads Mall, security room: the table behind the chair at the monitors.
M.AT = { x = 13895, y = 5885, z = 0 }
M.ROOM = "security"
-- A ham radio (Base.HamRadio1), its front into the room. An ordinary radio
-- stops at 108 MHz and can't be tuned to Marla's channel.
local SPRITE, LOOK_MS, VOLUME = "appliances_com_01_1", 1000, 0.6
local lookAt = nil

local function U() return SC.GameplayUtil end
local function call(object, method, ...)
    if object == nil then return nil end
    return (select(1, U().call(object, method, ...)))
end

local function marked(object)
    local data = call(object, "getModData")
    return type(data) == "table" and data[M.MARK] == true
end

-- Whether this is the radio that stays on.
function M.isStuck(object)
    return object ~= nil and SC.Broadcast.isActive() and marked(object)
end

local function square()
    local cell = type(getCell) == "function" and getCell() or nil
    return call(cell, "getGridSquare", M.AT.x, M.AT.y, M.AT.z)
end

-- The radio on that square, and how high the table under it is.
local function look(at)
    local objects, found, height = call(at, "getObjects"), nil, 0
    for index = 0, math.min(tonumber(call(objects, "size")) or 0, 32) - 1 do
        local object = call(objects, "get", index)
        if marked(object) then found = object else
            local surface = call(call(call(object, "getSprite"), "getProperties"), "get", "Surface")
            height = math.max(height, tonumber(surface) or 0)
        end
    end
    return found, height
end

-- Stuck means on, on its channel, and never flat. The microphone is dead.
local function hold(radio)
    local data = call(radio, "getDeviceData")
    if not data then return false end
    if call(data, "getHasBattery") ~= true then call(data, "setHasBattery", true) end
    if (tonumber(call(data, "getPower")) or 0) < 0.5 then call(data, "setPower", 1) end
    if call(data, "getChannel") ~= SC.BroadcastMarla.CHANNEL then call(data, "setChannel", SC.BroadcastMarla.CHANNEL) end
    if (tonumber(call(data, "getDeviceVolume")) or 0) <= 0 then call(data, "setDeviceVolume", VOLUME) end
    if call(data, "getMicIsMuted") ~= true then call(data, "setMicIsMuted", true) end
    if call(data, "getIsTurnedOn") ~= true then call(data, "setIsTurnedOn", true) end
    return true
end

local function place(at, height)
    local sprite = type(getSprite) == "function" and getSprite(SPRITE) or nil
    if not sprite or not IsoRadio then return nil end
    local okay, radio = pcall(IsoRadio.new, getCell(), at, sprite)
    if not okay or not radio or not call(radio, "getDeviceData") then return nil end
    call(radio, "getModData")[M.MARK] = true
    -- As the game places things on tables: some sprites are drawn raised already.
    local properties = call(sprite, "getProperties")
    if call(properties, "has", "IsSurfaceOffset") == true then
        height = height - (tonumber(call(properties, "get", "Surface")) or 0)
    end
    call(radio, "setRenderYOffset", height)
    call(at, "AddSpecialObject", radio)
    return radio
end

function M.pulse(current)
    local state = SC.Broadcast.story()
    if not state then return false end
    if lookAt and current >= lookAt - LOOK_MS and current < lookAt then return true end
    lookAt = current + LOOK_MS
    if state.radioGone then return true end
    local at = square()
    if not at then return true end
    local radio, height = look(at)
    if not radio then
        -- Broken or burnt. Nobody puts another one there.
        if state.radio then state.radioGone = true return true end
        -- A map without this room has no radio to find. The voice doesn't need it.
        local room = call(call(at, "getRoom"), "getName")
        if room ~= M.ROOM then return true end
        radio = place(at, height)
        if not radio then return true end
        state.radio = true
    end
    hold(radio)
    return true
end

local function note(player, key, fallback)
    call(player, "setHaloNote", U().text(key, fallback))
    local state = SC.Broadcast.story()
    if state then state.tried = math.min(99, (tonumber(state.tried) or 0) + 1) end
end
local function click(player)
    note(player, "UI_SC_Broadcast_Stuck", "It clicks. The light stays on.")
    -- Marla beside them sees it too.
    SC.BroadcastEnding.sawIt(SC.BroadcastMarla.beside(player))
end
local function dial(player) note(player, "UI_SC_Broadcast_Dial", "It turns. Nothing changes.") end

-- The game's own functions run for everything else. Ours only answers for
-- the one radio.
local function wrap(owner, name, answer)
    local stock = type(owner) == "table" and owner[name] or nil
    if type(stock) ~= "function" then return false end
    owner[name] = function(self, ...)
        local stuck, result, chance = answer(self, ...)
        if stuck then return result, chance end
        return stock(self, ...)
    end
    return true
end

local installed = false
function M.install()
    if installed then return true end
    installed = true
    local function control(say)
        return function(self)
            if not M.isStuck(self.device) then return false end
            say(self.character)
            return true
        end
    end
    wrap(ISRadioAction, "performToggleOnOff", control(click))
    wrap(ISRadioAction, "performSetChannel", control(dial))
    wrap(ISRadioAction, "performMuteVolume", control(dial))
    wrap(ISRadioAction, "performSetVolume", control(dial))
    wrap(ISRadioAction, "performMuteMicrophone", control(click))
    wrap(ISDeviceBatteryAction, "invoke", function(self)
        local parent = call(self.deviceData, "getParent")
        if not M.isStuck(parent) then return false end
        click(self.character)
        return true
    end)
    wrap(ISMoveableSpriteProps, "canPickUpMoveable", function(_, _, _, object) return M.isStuck(object), false end)
    wrap(ISMoveableSpriteProps, "canRotateMoveable", function(_, _, object) return M.isStuck(object), false end)
    wrap(ISMoveableSpriteProps, "canScrapObject", function(self) return M.isStuck(self.object), { canScrap = false }, 0 end)
    return true
end

function M.reset() lookAt = nil end

return M
