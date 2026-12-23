-- SPDX-License-Identifier: MIT
-- 0.27.461: the real Talk tab hands add-on conversation topics the topic
-- being shown and the y below LF's own choices, and lays out what follows
-- below the topics. LF's button style is shared with the topic buttons.
local SC, UI, F = LivingFellows, LivingFellows.UI, BasePolicyFixture
local saved = { interaction = SC.Interaction, topics = SC.AddonDialogueTopics, social = SC.UISocial }
local calls, socialY = {}, nil
SC.Interaction = {
    categories = { { id = "check_in", key = "A" }, { id = "get_to_know", key = "B" }, { id = "support", key = "C" } },
    choices = function(topic) return topic == "support" and { { action = "x" }, { action = "y" } } or {} end,
    descriptor = function(action) return { key = "UI_SC_Command_" .. action } end,
    state = function() return { state = "idle", lines = {} } end,
}
SC.AddonDialogueTopics = { build = function(detail, panel, y, row, under)
    calls[#calls + 1] = { detail = detail, panel = panel, y = y, row = row, under = under }
    return y + 50
end }
SC.UISocial = { build = function(_, _, y) socialY = y; return y end }
local detail = setmetatable({}, { __index = F.classes.SCUIDetail })
detail.metrics = UI.layoutMetrics()
-- LF's own choices: one 29-pixel row each, as addCommand lays them.
function detail:addCommand(_, y) return y + 29 end
local row = { id = "sc-talker", name = "Alex" }
local function talk(topic)
    detail.talkTopic = topic
    local panel = ISPanel:new(0, 0, 320, 900)
    detail:buildTalk(panel, row)
    return panel
end
local panel = talk(nil)
local first = calls[1]
assert(#calls == 1 and first.detail == detail and first.panel == panel and first.row == row and first.under == "check_in",
    "the Talk tab hands topics the panel, the row and the topic shown")
assert(socialY == first.y + 54, "what follows the topics starts below them")
local plain = first.y
calls = {}
talk("support")
assert(calls[1].under == "support" and calls[1].y == plain + 58,
    "topics start below LF's own choices for that topic")
calls = {}
SC.AddonDialogueTopics = nil
talk("check_in")
assert(#calls == 0 and socialY == plain + 4, "without the module the tab lays out as before")
local button = ISButton:new(0, 0, 10, 10, "")
UI.makeButtonTranslucent(button)
assert(button.backgroundColor and button.backgroundColor.r == 0.035 and button.backgroundColorMouseOver.r == 0.28,
    "LF's button style is shared")
SC.Interaction, SC.AddonDialogueTopics, SC.UISocial = saved.interaction, saved.topics, saved.social
print("UI_TALK_TOPICS_PASS: topics follow LF's own choices in the Talk tab")
