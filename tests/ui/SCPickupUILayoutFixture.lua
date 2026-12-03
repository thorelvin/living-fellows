-- SPDX-License-Identifier: MIT
function require() end

local fixture = { screenWidth = 900, screenHeight = 950, fontHeight = 26 }
PickupUILayoutFixture = fixture
UIFont = { Small = 1, Large = 2 }

local function fontHeight(font)
    return fixture.fontHeight + (font == UIFont.Large and 8 or 0)
end

local manager = {}
function manager:getFontHeight(font) return fontHeight(font) end
function manager:MeasureStringX(font, value) return #value * fontHeight(font) * .5 end
function getTextManager() return manager end
function getCore()
    return {
        getScreenWidth = function() return fixture.screenWidth end,
        getScreenHeight = function() return fixture.screenHeight end,
    }
end

local function wrapText(font, value, width)
    local lines, line = {}, ""
    for word in tostring(value):gmatch("%S+") do
        local nextLine = line == "" and word or line .. " " .. word
        if line ~= "" and manager:MeasureStringX(font, nextLine) > width then
            lines[#lines + 1], line = line, word
        else
            line = nextLine
        end
    end
    if line ~= "" then lines[#lines + 1] = line end
    return lines
end

LivingFellows = {
    UI = {
        wrapText = wrapText,
        fontHeight = fontHeight,
        textWidth = function(font, value) return manager:MeasureStringX(font, value) end,
    },
    PickupService = {
        current = function() return fixture.trip end,
        previewCurrent = function() return fixture.preview end,
        beginPreview = function() return true end,
        closePreview = function() fixture.preview = nil end,
        describe = function() return {} end,
    },
}

ISPanel = {}
function ISPanel:derive()
    local class = setmetatable({}, { __index = self })
    class.__index = class
    return class
end
function ISPanel:new(x, y, width, height)
    return setmetatable({ x = x, y = y, width = width, height = height,
        visible = true, children = {}, textLines = {} }, { __index = self })
end
function ISPanel:getX() return self.x end
function ISPanel:getY() return self.y end
function ISPanel:getWidth() return self.width end
function ISPanel:getHeight() return self.height end
function ISPanel:getBottom() return self.y + self.height end
function ISPanel:setX(x) self.x = x end
function ISPanel:setY(y) self.y = y end
function ISPanel:setWidth(width) self.width = width end
function ISPanel:setHeight(height) self.height = height end
function ISPanel:setVisible(visible) self.visible = visible end
function ISPanel:isVisible() return self.visible end
function ISPanel:initialise() end
function ISPanel:instantiate() self:createChildren() end
function ISPanel:addToUIManager() fixture.window = self end
function ISPanel:removeFromUIManager() fixture.window = nil end
function ISPanel:addChild(child) self.children[#self.children + 1] = child end
function ISPanel:createChildren() end
function ISPanel:update() end
function ISPanel:render() end
function ISPanel:drawText(value, x, y, r, g, b, a, font)
    self.textLines[#self.textLines + 1] = { text = value, y = y, bottom = y + fontHeight(font) }
end

ISButton = ISPanel:derive()
function ISButton:new(x, y, width, height, title, target, callback)
    local button = ISPanel.new(self, x, y, width, height)
    button.title, button.target, button.onclick = title, target, callback
    return button
end
function ISButton:setTitle(title) self.title = title end
function ISButton:setEnable(enabled) self.enabled = enabled end

ISComboBox = ISPanel:derive()
function ISComboBox:clear() self.options, self.selected = {}, 1 end
function ISComboBox:addOption(title) self.options[#self.options + 1] = title end
