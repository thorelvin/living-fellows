-- SPDX-License-Identifier: MIT
-- Host-side seams used when Kahlua runs without a rendered game or a world.
local callbacks = {}
Events = setmetatable({}, { __index = function(events, name)
    local members = {}
    callbacks[name] = members
    local event = {}
    function event.Add(callback)
        assert(type(callback) == "function", name .. ".Add requires a callback")
        members[#members + 1] = callback
    end
    function event.Remove(callback)
        for index, member in ipairs(members) do
            if member == callback then
                table.remove(members, index)
                return
            end
        end
    end
    rawset(events, name, event)
    return event
end })

function triggerEvent(name, ...)
    for _, handler in ipairs(callbacks[name] or {}) do handler(...) end
end

function getSpecificPlayer() return nil end
function getPlayer() return getSpecificPlayer(0) end
function getText(key) return key end
function getTextOrNull() return nil end
function isDebugEnabled() return false end
function isTable(value) return type(value) == "table" end
function round(value) return math.floor(value + 0.5) end
function getGameTime()
    return { getWorldAgeHours = function() return 0 end, getHour = function() return 12 end,
        getStartTimeOfDay = function() return 7 end }
end

function ModData.get(key) return SC_TEST_GLOBAL_MOD_DATA[key] end
function ModData.exists(key) return SC_TEST_GLOBAL_MOD_DATA[key] ~= nil end
function ModData.remove(key) SC_TEST_GLOBAL_MOD_DATA[key] = nil end
function ModData.add(key, value) SC_TEST_GLOBAL_MOD_DATA[key] = value end

CGlobalObjects = { getSystemCount = function() return 0 end }
SGlobalObjects = { getSystemCount = function() return 0 end }
ArrayList = {
    new = function()
        local self = {}
        function self:size() return #self end
        function self:get(index) return self[index + 1] end
        function self:add(value) self[#self + 1] = value return true end
        function self:clear() for index = #self, 1, -1 do self[index] = nil end end
        return self
    end,
}

-- The stock action queue indexes these native animation-state singletons.
for _, name in ipairs({
    "ClimbThroughWindowState", "ClimbOverFenceState", "ClimbOverWallState",
    "ClimbState", "ClimbDownState", "CloseWindowState", "OpenWindowState", "ForceOpenState",
}) do
    local instance = {}
    _G[name] = { instance = function() return instance end }
end

local function nativeEnum()
    return setmetatable({}, { __index = function(_, value) return value end })
end
ItemBodyLocation = nativeEnum()

UIFont = nativeEnum()
function getTextManager()
    return { getFontHeight = function() return 12 end, MeasureStringX = function(_, _, value) return #value * 7 end }
end

local core = {
    getGoodHighlitedColor = function() return { r = 1, g = 1, b = 1, a = 1 } end,
}
function getCore() return core end
ISInventoryPage = {}
local texture = { getWidth = function() return 32 end, getHeight = function() return 32 end }
function getTexture() return texture end
Metabolics = nativeEnum()
function getDebug() return false end
Keyboard = { KEY_HOME = 199, KEY_INSERT = 210, KEY_NUMPAD1 = 79, KEY_NUMPAD2 = 80, KEY_NUMPAD3 = 81 }
IsoGridSquare = { ignoreBlockingSprites = ArrayList.new() }
core.getBadHighlitedColor = function() return { r = 1, g = 0, b = 0, a = 1 } end
IsoFlagType = nativeEnum()
IsoDirections = nativeEnum()
