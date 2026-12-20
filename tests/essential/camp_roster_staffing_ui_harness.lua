-- SPDX-License-Identifier: MIT
-- Feed the real camp summary from the preceding fixture to the normal panel.
local SC, summary=LivingFellows,SC_TEST_STAFFING_VIEW
SC.BaseLife.summary=function() return summary end
SC.BaseLife.blueprintsVisible=function() return false end
SC.BaseLife.canRemoveZone=function() return false,"last_base_area" end
local detail=BasePolicyFixture.classes.SCUIDetail:new(0,0,450,400,{})
local function skip(_,_,y) return y end
detail.addMoreNavigation,detail.addSection=skip,skip
detail.buildBaseWatch,detail.addBasePolicySelector=skip,skip
detail.addBaseToggle,detail.buildProductionSection=skip,skip
detail.addBaseManagementAction=skip
local visible={}
function detail:addInformationLine(_,y,key,line)
    if key=="UI_SC_Base_StaffingRow" then visible[#visible+1]=line end
    return y
end
detail:buildBase(ISPanel:new(0,0,450,400))
local lines=table.concat(visible,"\n")
assert(#visible==17 and not lines:find("sc%-") and lines:find("Morgan Reed",1,true) and lines:find("Ellis West",1,true),
    "Staffing renders the sixteen living recruits and named dormant farmer without a dead ID")

SC.BaseLife.active = function() return {} end
detail.root.selectedRow = { id = "sc-trapper-fixture", order = "follow", name = "Morgan Reed" }
detail.addCommand, detail.addBooleanCommand = skip, skip
local roleOption
function detail:addCommandSelector(_, y, _, _, options, command, field)
    if command == "set_base_role" and field == "role" then
        for _, option in ipairs(options) do
            if option.id == "trapper" then roleOption = option.key break end
        end
    end
    return y
end
detail:buildOrders(ISPanel:new(0,0,450,400))
assert(roleOption == "UI_SC_Base_JobRole_trapper", "Orders exposes the ordinary Trapper assignment")
local ui = SC.UI
local label = "Guard 100% of Camp"
local failure = { event = "failed", action = "api_work_steps", targetLabel = label, reason = "unreachable" }
local action = { active = true, action = "api_work_steps", phase = "walking", targetLabel = label }
local working = { activity = "base_work", actionSummary = action }
assert(ui.activityText(working) == label, "the roster uses the authored name of an active add-on job")
assert(ui.activityText(working, "thirst") == ui.stateText("thirst"), "an explicit stock intent keeps its name")
local whittling = { activity = "example.perimeter:whittle", actionSummary = {
    active = true, action = "example.perimeter:whittle", targetLabel = "Whittling",
} }
assert(ui.activityText(whittling) == "Whittling", "the roster uses the authored name of an active add-on activity")
whittling.activity = "rest_floor"
assert(ui.activityText(whittling) == ui.stateText("rest_floor"), "an old action label cannot replace a new activity")

assert(ui.actionSummaryText(action) == label .. " - " .. ui.stateText("walking"),
    "Status shows the authored title in place of the step runner name")
SC.ActionFeedback = {
    failure = function(value) return value.lastFailure end,
    describe = function() return "No clear route." end,
    reason = function(value) return value end,
}
assert(ui.actionFailureText({ lastFailure = failure }) == label .. ": No clear route.",
    "Status keeps the title after the action fails")
ui._recentProblems = true
ISButton = { new = function() return { initialise = function() end } end }
local historyLine
detail.addTalkLink = function(_, _, y) return y end
function detail:addInformationLine(_, y, key, line)
    if key == "UI_SC_Info_Message" and type(line) == "string" then historyLine = line end
    return y
end
detail:buildStatus(ISPanel:new(0, 0, 450, 400), {
    recruited = true, actionSummary = { lastFailure = failure },
})
assert(historyLine == label .. ": No clear route.", "Recent Problems keeps the title too")

local activity = ".porch.habits:evening-task"
action.action, failure.action = activity, activity
assert(ui.actionSummaryText(action) == label .. " - " .. ui.stateText("walking"),
    "Status shows the exact authored downtime title")
assert(ui.actionFailureText({ lastFailure = failure }) == label .. ": No clear route.",
    "a failed downtime activity retains its title")
historyLine = nil
detail:buildStatus(ISPanel:new(0, 0, 450, 400), {
    recruited = true, actionSummary = { lastFailure = failure },
})
assert(historyLine == label .. ": No clear route.", "Recent Problems retains the downtime title")

SC_TEST_REPORT="CAMP_RESIDENT_CONSUMERS_PASS checks="..(SC_TEST_ROSTER_CHECKS+12)
SC_TEST_STAFFING_VIEW,SC_TEST_ROSTER_CHECKS=nil,nil
