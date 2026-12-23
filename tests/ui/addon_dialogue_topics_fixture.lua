-- SPDX-License-Identifier: MIT
-- Stand-ins for what the topic module and SCInteractions reach for: LF's
-- context menu builder, the order-menu registry and the panel helpers.
-- Loaded after the window fixture, which supplies ISButton and fonts.
ADDON_DIALOGUE_TOPICS = { menus = {}, refreshed = {}, clock = 1000 }
local F = ADDON_DIALOGUE_TOPICS
local SC = LivingFellows

function getTimestampMs() return F.clock end

SC.UI = SC.UI or {}
SC.UI.layoutMetrics = function() return { buttonHeight = 25 } end
SC.UI.makeButtonTranslucent = function(button) button.translucent = true end
SC.UI.refreshTalk = function(id) F.refreshed[#F.refreshed + 1] = id end

-- A context menu: options with keys, submenus found again by key.
local function newMenu()
    return { options = {} }
end
F.newMenu = newMenu
SC.ContextMenu = {
    group = function(menu, key, label)
        for _, option in ipairs(menu.options) do
            if option.key == key and option.child then return option.child end
        end
        local option = { key = key, name = label, child = newMenu() }
        menu.options[#menu.options + 1] = option
        return option.child
    end,
    action = function(menu, key, label, target, callback, ...)
        local option = { key = key, name = label, target = target, onSelect = callback, params = { ... } }
        menu.options[#menu.options + 1] = option
        return option
    end,
    reason = function(option, description)
        option.isDisabled, option.toolTip = true, description
        return option
    end,
}
function F.select(option)
    return option.onSelect(option.target, unpack(option.params))
end
SC.OrderRegistry = { defineMenu = function(slot, entries) F.menus[slot] = entries end }
function F.render(row)
    local menu = newMenu()
    for _, entry in ipairs(F.menus["person.tail"] or {}) do entry.render(menu, { row = row }) end
    return menu
end
