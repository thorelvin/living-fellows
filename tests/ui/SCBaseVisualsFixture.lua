-- SPDX-License-Identifier: MIT

require = function(name)
    if name == "ISUI/ISUIElement" then return ISUIElement end
    error("SCBaseVisuals must not depend on server-side helper modules: " .. tostring(name))
end

UIFont = { Small = "Small" }

local function event()
    local value = { callback = nil }
    value.Add = function(callback)
        assert(value.callback == nil)
        value.callback = callback
    end
    value.Remove = function(callback)
        assert(value.callback == callback)
        value.callback = nil
    end
    return value
end

Events = {
    OnRenderTick = event(),
    OnPreUIDraw = event(),
}

local fixture = {
    clock = 1000,
    zoom = 2,
    mouseX = 140,
    mouseY = 160,
    lines = {},
    circles = {},
    labels = {},
    reports = {},
    draft = nil,
    splitScreen = false,
    cameraShift = {},
    viewportTop = {},
    worldElements = {},
}
SCBaseVisualsFixture = fixture

ISUIElement = {}
function ISUIElement:derive(name)
    return setmetatable({ Type = name }, { __index = self })
end
function ISUIElement:new(x, y, width, height)
    return setmetatable({ x = x, y = y, width = width, height = height }, { __index = self })
end
function ISUIElement:initialise() end
function ISUIElement:setWantMouseEvents(value) self.wantMouseEvents = value end
function ISUIElement:setFollowGameWorld(value) self.followGameWorld = value end
function ISUIElement:setRenderThisPlayerOnly(index) self.worldPlayer = index end
function ISUIElement:addToUIManager()
    assert(not self.added, "element registered twice")
    self.added, self.removed = true, false
    fixture.worldElements[#fixture.worldElements + 1] = self
end
function ISUIElement:removeFromUIManager()
    for index, element in ipairs(fixture.worldElements) do
        if element == self then
            table.remove(fixture.worldElements, index)
            self.added, self.removed = false, true
            return
        end
    end
    error("removed an unregistered element")
end

function fixture.drawWorldNames()
    for _, element in ipairs(fixture.worldElements) do
        assert(element.followGameWorld == true and element.worldPlayer ~= nil,
            "companion name elements must be pinned to a world viewport")
        fixture.worldPlayer = element.worldPlayer
        element:render()
        fixture.worldPlayer = nil
    end
end

local player = { x = 10, y = 10, z = 0 }
function player:getX() return self.x end
function player:getY() return self.y end
function player:getZ() return self.z end
function player:getPlayerNum() return 0 end
fixture.player = player
local secondPlayer = { x = 12, y = 11, z = 0 }
function secondPlayer:getX() return self.x end
function secondPlayer:getY() return self.y end
function secondPlayer:getZ() return self.z end
function secondPlayer:getPlayerNum() return 1 end
fixture.secondPlayer = secondPlayer

local companionSquare = { visible = true, couldSee = true }
function companionSquare:getCanSee(index)
    assert(index == 0 or index == 1)
    return self.visible
end
function companionSquare:isCouldSee(index)
    assert(index == 0 or index == 1)
    return self.couldSee
end
local companion = {
    x = 12, y = 11, z = 0, square = companionSquare, speech = "",
    renderOffsetX = 6, renderOffsetY = -10, alpha = 1, targetAlpha = 1,
    speaking = false,
}
function companion:getX() return self.x end
function companion:getY() return self.y end
function companion:getZ() return self.z end
function companion:getCurrentSquare() return self.square end
function companion:getTargetAlpha(index) assert(index == 0 or index == 1); return self.targetAlpha end
function companion:getAlpha(index) assert(index == 0 or index == 1); return self.alpha end
function companion:getVehicle() return nil end
function companion:isDead() return false end
function companion:getSayLine() return self.speech end
function companion:isSpeaking() return self.speaking end
function companion:getOffsetX() return self.renderOffsetX end
function companion:getOffsetY() return self.renderOffsetY end
fixture.companion = companion
fixture.records = {
    { id = "sc-addy", actor = companion, recruited = true,
        identity = { forename = "Addy", surname = "Ratliff" }, runtime = {} },
}
fixture.config = {
    companionNameLabels = true,
    companionNameLabelDistance = 20,
    companionNameLabelHeadClearance = 120,
    companionNameLabelOffsetY = 2,
}

function getSpecificPlayer(index)
    if index == 0 then return player end
    if index == 1 and fixture.splitScreen then return fixture.secondPlayer end
    return nil
end
function getPlayer() return player end
function getPlayerScreenLeft(index)
    return fixture.splitScreen and index == 1 and 960 or 0
end
function getPlayerScreenTop(index) return fixture.viewportTop[index] or 0 end
function getPlayerScreenWidth(index) return fixture.splitScreen and 960 or 1920 end
function getPlayerScreenHeight(index) return 1080 end
function isoToScreenX(index, x, y, z)
    return getPlayerScreenLeft(index) + 321 + (x - 12) * 10
        + (fixture.cameraShift[index] or 0)
end
function isoToScreenY(index, x, y, z)
    return getPlayerScreenTop(index) + 222 + (y - 11) * 10
end
function getMouseX() return fixture.mouseX end
function getMouseY() return fixture.mouseY end

ISCoordConversion = {
    ToWorld = function(x, y)
        return x / 10, y / 10
    end,
    ToScreen = function(x, y)
        return x * 10, y * 10
    end,
}

function renderIsoLine(x1, y1, z1, x2, y2, z2, thickness, red, green, blue, alpha)
    fixture.lines[#fixture.lines + 1] = {
        x1 = x1, y1 = y1, z1 = z1, x2 = x2, y2 = y2, z2 = z2,
        thickness = thickness, red = red, green = green, blue = blue, alpha = alpha,
    }
end

function renderIsoCircle(x, y, z, radius, segments, thickness, red, green, blue, alpha)
    fixture.circles[#fixture.circles + 1] = {
        x = x, y = y, z = z, radius = radius, segments = segments,
        thickness = thickness, red = red, green = green, blue = blue, alpha = alpha,
    }
end

fixture.fills = {}
function addAreaHighlightForPlayer(playerIndex, x1, y1, x2, y2, z, red, green, blue, alpha)
    fixture.fills[#fixture.fills + 1] = {
        player = playerIndex, x1 = x1, y1 = y1, x2 = x2, y2 = y2, z = z,
        red = red, green = green, blue = blue, alpha = alpha,
    }
end

local textManager = {}
function textManager:getFontHeight(font)
    assert(font == UIFont.Small)
    return 14
end
function textManager:MeasureStringX(font, value)
    assert(font == UIFont.Small)
    return #value * 8
end
function textManager:DrawStringCentre(font, x, y, value, red, green, blue, alpha)
    -- The engine adds the viewport origin during the world text pass.
    local index = fixture.worldPlayer
    local left = index ~= nil and getPlayerScreenLeft(index) or 0
    local top = index ~= nil and getPlayerScreenTop(index) or 0
    fixture.labels[#fixture.labels + 1] = {
        font = font, x = x + left, y = y + top, value = value,
        localX = x, localY = y, view = index,
        red = red, green = green, blue = blue, alpha = alpha,
    }
end
fixture.legend = {}
function textManager:DrawString(font, x, y, value, red, green, blue, alpha)
    fixture.legend[#fixture.legend + 1] = {
        font = font, x = x, y = y, value = value,
        red = red, green = green, blue = blue, alpha = alpha,
    }
end
function getTextManager() return textManager end

local core = {}
function core:getScreenWidth() return 1920 end
function core:getScreenHeight() return 1080 end
function core:getZoom(index) assert(index == 0 or index == 1); return fixture.zoom end
function getCore() return core end
Core = { getTileScale = function() return 2 end }

Vector2 = {}
function Vector2.new()
    local value = { x = 0, y = 0 }
    function value:getX() return self.x end
    function value:getY() return self.y end
    return value
end
IsoGameCharacter = {}
function IsoGameCharacter.getNameCoords(x, y, z, offsetX, offsetY, zoom, output)
    fixture.nameCoordsCall = {
        x = x, y = y, z = z, offsetX = offsetX, offsetY = offsetY, zoom = zoom,
    }
    output.x, output.y = 321, 222
end

local translations = {
    UI_SC_Base_Storage_food = "Food",
    UI_SC_Base_Storage_medical = "Medical",
    UI_SC_Base_Zone_work = "Work",
}
function getTextOrNull(key) return translations[key] end
function getText(key) return translations[key] or key end

local function storageObject()
    local object = { calls = {} }
    local function record(self, name, ...)
        self.calls[#self.calls + 1] = { name = name, args = { ... } }
    end
    function object:setHighlighted(...) record(self, "setHighlighted", ...) end
    function object:setHighlightColor(...) record(self, "setHighlightColor", ...) end
    function object:setOutlineHighlight(...) record(self, "setOutlineHighlight", ...) end
    function object:setOutlineHighlightCol(...) record(self, "setOutlineHighlightCol", ...) end
    return object
end

fixture.foodObject = storageObject()
fixture.upperObject = storageObject()
fixture.summary = {
    configured = true,
    zoneRows = {
        { id = "zone:area", kind = "area", name = "Camp area",
            x1 = 8, y1 = 8, x2 = 18, y2 = 18, z = 0 },
        { id = "zone:work", kind = "work", name = "Workshop",
            x1 = 12, y1 = 12, x2 = 14, y2 = 14, z = 0 },
        { id = "zone:upper", kind = "rest", name = "Upstairs",
            x1 = 8, y1 = 8, x2 = 10, y2 = 10, z = 1 },
        { id = "zone:far", kind = "guard", name = "Far guard",
            x1 = 200, y1 = 200, x2 = 202, y2 = 202, z = 0 },
    },
    storageRows = {
        { id = "storage:food", category = "food",
            x = 13, y = 13, z = 0, objectIndex = 2,
            objectId = "object:food", objectSignature = "fixture|food|container",
            object = fixture.foodObject },
        { id = "storage:upper", category = "medical",
            x = 9, y = 9, z = 1, objectIndex = 3,
            objectId = "object:upper", objectSignature = "fixture|upper|container",
            object = fixture.upperObject },
    },
}

LivingFellows = {
    Config = {
        get = function(key) return fixture.config[key] end,
    },
    GameplayUtil = {
        nowMs = function() return fixture.clock end,
    },
    Diagnostics = {
        report = function(...)
            fixture.reports[#fixture.reports + 1] = { ... }
        end,
    },
    BaseLife = {
        summary = function() return fixture.summary end,
        visualRows = function() return fixture.summary end,
        resolveObject = function(record)
            if type(record.objectId) ~= "string" then
                return nil, "legacy_object_identity_unavailable"
            end
            return record.object
        end,
        zoneDraft = function() return fixture.draft end,
        isInside = function(point)
            return point.z == 0 and point.x >= 8 and point.x <= 18
                and point.y >= 8 and point.y <= 18
        end,
        zoneInsideAreaUnion = function(zone)
            return zone.z == 0 and zone.x1 >= 8 and zone.x2 <= 18
                and zone.y1 >= 8 and zone.y2 <= 18
        end,
        parkingZoneValid = function(zone)
            return zone.z == 0 and zone.x1 >= 8 and zone.x2 <= 38
                and zone.y1 >= 8 and zone.y2 <= 38
        end,
    },
    Registry = {
        records = function() return fixture.records end,
        isActive = function(actor, id)
            return (actor == companion and id == "sc-addy")
                or (actor == fixture.otherCompanion and id == "sc-beth")
        end,
    },
}
