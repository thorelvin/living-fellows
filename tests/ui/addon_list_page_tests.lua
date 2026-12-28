-- SPDX-License-Identifier: MIT
-- API 1.0 (0.27.477): the real Support page shows the add-on list between
-- the health lines and the buttons, and nothing without add-ons.
(function()
local SC, F = LivingFellows, BasePolicyFixture
local saved = { SC.Support, SC.TrapperWork, SC.UIGuidance }
SC.Support = { snapshot = function() return { release = "test" } end }
SC.TrapperWork, SC.UIGuidance = nil, nil
local shown
local page = setmetatable({
    addMoreNavigation = function(_, _, y) return y + 10 end,
    addSection = function(_, _, y, key) shown[#shown + 1] = key return y + 10 end,
    addInformationLine = function(_, _, y, key, value)
        shown[#shown + 1] = key == "UI_SC_Info_Message" and value or key
        return y + 10
    end,
    addSupportAction = function(_, _, y, key) shown[#shown + 1] = key return y + 10 end,
}, { __index = F.classes.SCUIDetail })
local function build(rows)
    shown = {}
    SC.UIAddonList.bindRows(function() return rows end)
    return page:buildSupport({}), table.concat(shown, " ")
end
local plain, words = build({})
assert(words:find("UI_SC_Support_ActionSupervisor UI_SC_Support_Actions", 1, true)
    and not words:find("UI_SC_Addons", 1, true), "no add-ons, no section: " .. words)
local taller
taller, words = build({ { id = "a.b", name = "Old Friends", version = "1.0", api = "1.0", state = "working", parts = {} } })
assert(taller == plain + 24 and words:find("UI_SC_Support_ActionSupervisor UI_SC_Addons_Heading ", 1, true)
    and words:find("UI_SC_Support_Actions", 1, true) > words:find("Old Friends 1.0", 1, true),
    "the list stands before the buttons and moves them down: " .. words)
SC.Support, SC.TrapperWork, SC.UIGuidance = saved[1], saved[2], saved[3]
SC_TEST_REPORT = (SC_TEST_REPORT or "") .. "; Add-on list PASS: on the Support page, only with add-ons"
end)()
