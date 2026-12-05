-- SPDX-License-Identifier: MIT
-- Click the production callback after selection changes, retaining exact payload.
local SC, UI = LivingFellows, LivingFellows.UI
local saved = { commands = SC.Commands, interaction = SC.Interaction, refresh = UI.refresh }
local issued = {}
SC.Commands = { issue = function(id, command, payload, player)
    issued[#issued + 1] = { id = id, command = command, payload = payload, player = player }
    return true
end }
SC.Interaction = nil
UI.refresh = function() end
ISButton = ISPanel:derive("ISButton")
function ISButton:new(x, y, width, height, title, target, onClick)
    local object = ISPanel.new(self, x, y, width, height)
    object.title, object.target, object.onClick = title, target, onClick
    return object
end
function ISButton:setEnable(value) self.enable = value end
local alice = { id = "interface-alice", recruited = true, available = true }
local bob = { id = "interface-bob", recruited = true, available = true }
local root = { selectedRow = alice }
local detail = BasePolicyFixture.classes.SCUIDetail:new(0, 0, 240, 300, root)
local panel, payload = ISPanel:new(0, 0, 240, 300), { group = "Beta" }
detail:addCommand(panel, 0, "UI_SC_Group_Apply", "set_group", payload)
local button = panel.childrenInOrder[1]
assert(#issued == 0, "building command controls is read-only")
root.selectedRow = bob
button.onClick(button.target, button)
assert(#issued == 1 and issued[1].id == bob.id and issued[1].command == "set_group"
    and issued[1].payload == payload and issued[1].player == getSpecificPlayer(0),
    "the real button routes the exact command and payload to the currently selected actor")
root.selectedRow = nil
button.onClick(button.target, button)
root.selectedRow = { id = bob.id, available = false }
button.onClick(button.target, button)
assert(#issued == 1, "missing and unavailable selections cannot dispatch")
-- Exercise the same production button with the order descriptor present:
-- this was the branch which replaced stock/work reasons with Talk_Cancelled.
root.selectedRow = bob
SC.Interaction = { descriptor = function(command)
    if command == "follow" then return { kind = "order", key = "UI_SC_Action_Follow" } end
end, availability = function() return true end,
issue = function() return false, "destination_full" end,
reasonText = function() return "The conversation ended before they answered." end }
local orderPanel = ISPanel:new(0, 0, 240, 300)
detail:addCommand(orderPanel, 0, "UI_SC_Action_Follow", "follow")
local follow = orderPanel.childrenInOrder[1]
follow.onClick(follow.target, follow)
assert(detail.feedback:find("Destination storage is full.", 1, true)
    and not detail.feedback:find("conversation", 1, true),
    "refused Follow preserves the storage cause instead of the Talk fallback")
SC.Interaction.issue = function() return false, "base_watch_leader_on_duty" end
follow.onClick(follow.target, follow)
assert(detail.feedback:find("Base Watch", 1, true), "watch leaders explain how to release duty")
SC.Interaction.issue = function() return true, "base_order_pending" end
follow.onClick(follow.target, follow)
assert(detail.feedback:find("20 seconds", 1, true), "accepted pending order explains its bounded wait")
local oldRoot = UI.instance
UI.instance = { selectedRow = alice, detail = detail }
local previousFeedback = detail.feedback
assert(UI.reportOrderResult(bob.id, "follow", false, "destination_full") == false
    and detail.feedback == previousFeedback, "completion cannot overwrite another selected companion")
UI.instance.selectedRow = bob
assert(UI.reportOrderResult(bob.id, "follow", false, "destination_full") == true
    and detail.feedback:find("Destination storage is full.", 1, true),
    "timed-out hand-back reports its real reason on the matching panel")

local oldCombo, oldLife = ISComboBox, SC.BaseLife
ISComboBox = ISPanel:derive("ISComboBox")
function ISComboBox:new(x, y, width, height, target, onChange)
    local combo = ISPanel.new(self, x, y, width, height)
    combo.target, combo.onChange, combo.options = target, onChange, {}
    return combo
end
function ISComboBox:addOptionWithData(_, data) self.options[#self.options + 1] = data end
function ISComboBox:getOptionData(index) return self.options[index] end
function ISComboBox:setEnabled(enabled) self.enabled = enabled end
bob.order = "base_duty"
SC.BaseLife = {
    active = function() return {} end,
    resident = function() return {role = "farmer", duty = true} end,
}
local pending, followAttempts = true, 0
SC.Interaction.issue = function(row, command)
    assert(row.id == bob.id and command == "follow")
    followAttempts = followAttempts + 1
    return true, pending and "base_order_pending" or "follow"
end
local orders = ISPanel:new(0, 0, 240, 300)
detail:buildOrders(orders)
local main, job
for _, control in ipairs(orders.childrenInOrder) do
    if control.scLabel == "UI_SC_Select_MainOrder" then main = control end
    if control.scLabel == "UI_SC_Base_JobRoleSelector" then job = control end
end
assert(main and job and main.scValue == "base_duty" and job.scValue == "farmer")
local function choose(combo, value)
    for index, option in ipairs(combo.options) do
        if option.value == value then
            combo.selected = index
            combo.onChange(combo.target, combo)
            return combo.options[combo.selected].value
        end
    end
end
local directIssues = #issued
assert(choose(main, "follow") == "base_duty" and main.scValue == "base_duty",
    "a queued Follow keeps the main selector on the committed Base duty order")
assert(choose(job, "off") == "farmer" and job.scValue == "farmer" and job.scAvailabilityPayload == nil)
assert(followAttempts == 2 and #issued == directIssues,
    "Off duty uses the same payload-free Follow path and a queued order changes neither selector")
assert(choose(main, "follow") == "base_duty" and followAttempts == 3,
    "an unchanged selection can retry Follow after the failed queue")
pending = false
assert(choose(main, "follow") == "follow" and main.scValue == "follow")
assert(choose(job, "off") == "off" and job.scValue == "off" and followAttempts == 5)
assert(choose(job, "chef") == "chef" and issued[#issued].command == "set_base_role"
    and issued[#issued].payload.role == "chef", "a named role continues to assign Base duty")
assert(choose(main, "stay") == "stay" and issued[#issued].command == "stay"
    and issued[#issued].payload == nil)
assert(choose(main, "guard") == "guard" and issued[#issued].command == "guard"
    and issued[#issued].payload == nil)
SC.BaseLife, ISComboBox = oldLife, oldCombo
UI.instance.collapsed = true
assert(UI.reportOrderResult(bob.id, "follow", false, "destination_full") == false,
    "a collapsed panel leaves late feedback available to the HUD")
UI.instance = oldRoot
SC.Commands, SC.Interaction, UI.refresh = saved.commands, saved.interaction, saved.refresh
SC_TEST_REPORT = (SC_TEST_REPORT or "") .. "; Selected command PASS: exact actor, payload and player; stale selection guarded"

-- Holding right mouse runs the real diagnostic with a native-style list size.
-- safeMethod returns a trailing nil; it must not become tonumber's radix.
local savedInput = { config = SC.Config, mouse = isMouseButtonDown,
    timestamp = getTimestampMs, player = getSpecificPlayer, manager = UIManager,
    prerender = ISPanel.prerender }
local clock, held, inspected = 1000, true, 0
SC.Config = { get = function(key) return key == "debugSpawnEnabled" and true or nil end }
isMouseButtonDown = function() return held end
getTimestampMs = function() return clock end
getSpecificPlayer = function() return {
    getVehicle = function() end, isAiming = function() return false end,
} end
UIManager = { getUI = function() return {
    size = function() inspected = inspected + 1 return 2 end,
    get = function() end,
} end }
ISPanel.prerender = function() end
local inputRoot = setmetatable({ lastScreenWidth = BasePolicyFixture.screenWidth,
    lastScreenHeight = BasePolicyFixture.screenHeight },
    { __index = BasePolicyFixture.classes.SCUIRoot })
inputRoot:prerender()
clock = 1400
inputRoot:prerender()
inputRoot:prerender()
assert(inspected == 1, "right-hold diagnostic accepts a numeric list size and reports only once")
held = false
inputRoot:prerender()
SC.Config, isMouseButtonDown, getTimestampMs, getSpecificPlayer, UIManager,
    ISPanel.prerender = savedInput.config, savedInput.mouse, savedInput.timestamp,
    savedInput.player, savedInput.manager, savedInput.prerender
