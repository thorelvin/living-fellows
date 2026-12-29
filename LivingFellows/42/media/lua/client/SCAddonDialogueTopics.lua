-- SPDX-License-Identifier: MIT
-- Add-on conversation topics (0.27.461). A companion's Talk tab
-- lists them after LF's own choices under the topic each names; the
-- right-click menu of an add-on's own strangers and Folk lists them in that
-- add-on's submenu. A topic that cannot open now is greyed with the reason.
-- The add-on's own check runs when the list is built and again on a click;
-- the greyed state is LF's own readiness, checked twice a second.
require "ISUI/ISButton"
require "SCAddonDialogue"
local SC = LivingFellows
local Topics = {}
SC.AddonDialogueTopics = Topics

local RECHECK_MS = 500
-- LF's own Talk lines where they fit; detail (floor, expedition) first.
local MESSAGES = {
    dialogue_busy = { "UI_SC_Talk_Busy", "Finish this conversation first." },
    floor = { "UI_SC_Talk_DifferentFloor", "Move to the same floor to talk." },
    expedition = { "UI_SC_Talk_RadioRequired", "This companion is on an expedition. Use the radio for orders." },
    person_too_far = { "UI_SC_Dialogue_TooFar", "Get within 16 meters to talk." },
    danger_nearby = { "UI_SC_Dialogue_Danger", "Deal with the danger first." },
}
local OTHER = { "UI_SC_Dialogue_Unavailable", "They can't talk right now." }

local function now()
    return type(getTimestampMs) == "function" and getTimestampMs() or 0
end

function Topics.message(reason, detail)
    local entry = MESSAGES[detail] or MESSAGES[reason] or OTHER
    return SC.GameplayUtil.text(entry[1], entry[2])
end

local function recheck(button)
    local time = now()
    if time < (button.lfCheckAt or 0) then return end
    button.lfCheckAt = time + RECHECK_MS
    local reason, detail = SC.AddonDialogue.readiness(button.lfOwner, button.lfId, button.lfName)
    button:setEnable(reason == nil)
    button.tooltip = reason and Topics.message(reason, detail) or button.lfLabel
end

local function onTopic(_, button)
    local opened, reason = SC.AddonDialogue.openTopic(button.lfOwner, button.lfId, button.lfName)
    if opened then return end
    -- The add-on's check now says no: rebuild the tab without it.
    if reason == "topic_unavailable" and SC.UI and SC.UI.refreshTalk then SC.UI.refreshTalk(button.lfId) end
    button.lfCheckAt = 0
end

-- The Talk tab, after LF's own choices for this topic. Returns the next y.
function Topics.build(detail, panel, y, row, under)
    if not row or type(row.id) ~= "string" then return y end
    local metrics = detail.metrics or SC.UI.layoutMetrics()
    local width = math.max(100, panel:getWidth() - 28)
    for _, topic in ipairs(SC.AddonDialogue.topics(row.id, "talk", under)) do
        local caption = SC.UI.fitText and SC.UI.fitText(UIFont.Small, topic.label, math.max(40, width - 16)) or topic.label
        local button = ISButton:new(8, y, width, metrics.buttonHeight, caption, nil, onTopic)
        button:initialise()
        if SC.UI.makeButtonTranslucent then SC.UI.makeButtonTranslucent(button) end
        button.lfOwner, button.lfId, button.lfName, button.lfLabel = topic.owner, row.id, topic.name, topic.label
        local base = button.prerender
        button.prerender = function(self)
            recheck(self)
            return base(self)
        end
        recheck(button)
        panel:addChild(button)
        y = y + metrics.buttonHeight + 4
    end
    return y
end

local function openFromMenu(id, owner, name)
    SC.AddonDialogue.openTopic(owner, id, name)
end

local function residentTalk(binding)
    if SC.AddonDialogue.readiness(binding.owner, binding.id, binding.name) then return end
    local current = SC.AddonDialogue.residentTopic(binding.id, binding.actor)
    if not current or current.name ~= binding.name or current.owner ~= binding.owner then return end
    SC.AddonDialogue.open(current.owner, current.id, current.name)
end

-- Direct clicks put Talk in the outer menu. A person picked from a
-- list can have a different caption in this submenu. Compare the full
-- label, before the game shortens it for the available width.
local function ordinaryTalk(menu, id, fallback)
    local key = "talk:" .. id
    while menu and menu.options do
        for _, option in ipairs(menu.options) do
            if option.scLFContext and option.scMenuKey == key then
                return option.scFullLabel or option.name
            end
        end
        menu = menu.parent
    end
    return fallback
end

local function addResidentTalk(menu, row)
    local talk = SC.AddonDialogue.residentTopic(row.id, row.actor)
    if not talk then return end
    local name = row.name or SC.GameplayUtil.nameOf(row.actor)
    local named = SC.GameplayUtil.text("UI_SC_Talk_To", "Talk to " .. name, name)
    local caption = talk.label or named
    if caption == ordinaryTalk(menu, row.id, named) then
        -- Kahlua truncates a literal en dash in Lua source to a control character.
        caption = SC.GameplayUtil.text("UI_SC_Dialogue_Story", "Story " .. string.char(8211) .. " " .. caption, caption)
    end
    local option = SC.ContextMenu.action(menu, "addon.household:" .. row.id, caption, talk, residentTalk)
    local reason, detail = SC.AddonDialogue.readiness(talk.owner, row.id, talk.name)
    if reason and option then
        option.notAvailable = true
        SC.ContextMenu.reason(option, Topics.message(reason, detail))
    end
end

-- The right-click menu of a stranger or Folk: in the add-on's own submenu,
-- after its interactions.
function Topics.renderMenu(menu, row)
    if not row or type(row.id) ~= "string" or not SC.ContextMenu then return end
    if not row.recruited then addResidentTalk(menu, row) end
    for _, topic in ipairs(SC.AddonDialogue.topics(row.id, "menu")) do
        if topic.ownerLabel then
            local child = SC.ContextMenu.group(menu, "addon.interactions:" .. topic.owner, topic.ownerLabel)
            local option = SC.ContextMenu.action(child, "addon.topic:" .. topic.owner .. ":" .. topic.name,
                topic.label, row.id, openFromMenu, topic.owner, topic.name)
            local reason, detail = SC.AddonDialogue.readiness(topic.owner, row.id, topic.name)
            if reason and option then
                option.notAvailable = true
                SC.ContextMenu.reason(option, Topics.message(reason, detail))
            end
        end
    end
end

return Topics
