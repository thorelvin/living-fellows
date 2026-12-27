-- SPDX-License-Identifier: MIT
-- Real LF detail and notebook layout using the panel fixtures.
local SC, F = LivingFellows, BasePolicyFixture
local previous = getText
local words = {
    UI_SC_Info_Message = "%1",
    UI_SC_Notebook_Giver = "%1 asked for this.",
    UI_SC_Notebook_Place = "Place: %1",
    UI_SC_Notebook_Step = "[ ] %1",
    UI_SC_Notebook_StepDone = "[x] %1",
    UI_SC_Notebook_Done = "Done: %1",
    UI_SC_Notebook_Dropped = "Let go: %1",
    UI_SC_Notebook_From = "From %1",
    UI_SC_Notebook_Empty = "Nothing left to do that you wrote down.",
    UI_SC_Notebook_Map = "Show on map",
    UI_SC_Notebook_MapUnavailable = "There's no map to look at.",
    UI_SC_Notebook_Drop = "Let it go",
    UI_SC_Notebook_DropConfirm = "Yes, let it go",
}
function getText(key, value)
    if not words[key] then return previous(key, value) end
    return (string.gsub(words[key], "%%1", function() return tostring(value) end))
end
SC.Config = { get = function(key) return key == "uiPanelOpacity" and 0.6 or false end }
SC.UI.getSettings = function() return {} end

ISButton = ISPanel:derive("ISButton")
function ISButton:new(x, y, width, height, title, target, onClick)
    local button = ISPanel.new(self, x, y, width, height)
    button.title, button.target, button.onClick = title, target, onClick
    return button
end
function ISButton:setTitle(value) self.title = value end
function ISButton:setEnable(value) self.enable = value end

local now, rev, drops, allowed = 50, 0, 0, true
local opened
SC.GameplayUtil = { nowMs = function() return now end }
ISWorldMap = { IsAllowed = function() return allowed end }
SC.CompanionMap = { openWorldMap = function(x, y, zoom) opened = { x, y, zoom } end }
SC.ExpeditionMap = {}
local first = {
    owner = "test.one", displayName = "Fixture", name = "note", created = 2, state = "open",
    title = "Write this down", text = string.rep("a", 70),
    giver = "The caretaker", place = "A small workshop", at = { x = 42, y = 61 },
    steps = { { text = "Try" }, { text = "Done", done = true } }, canDrop = true,
}
local open, ended = {}, {}
SC.Quests = {
    revision = function() return rev end,
    hasVisible = function() return #open + #ended > 0 end,
    visible = function() return open, ended end,
    drop = function(owner, name, created)
        assert(owner == "test.one" and name == "note" and created == 2)
        drops = drops + 1
        open, ended, rev = {}, {}, rev + 1
        return true
    end,
}

local root = setmetatable({
    setSelectedTab = function(self, tab) self.detail:setTab(tab) end,
    profileLayout = true,
    isVisible = function(self) return self.visible == true end,
    removeFromUIManager = function() end,
}, { __index = F.classes.SCUIRoot })
local detail = F.classes.SCUIDetail:new(0, 0, 200, 120, root)
root.detail = detail
local function find(field, value)
    for _, child in ipairs(detail.content.childrenInOrder) do
        if child[field] == value then return child end
    end
end
local function button(name) return assert(find("scNotebookAction", name), "missing " .. name) end
local function click(control) control.onClick(control.target, control) end
local function info(value) return find("name", value) end

detail:setTab("more")
assert(not find("scMoreTab", "notebook"), "empty More hides Notebook")
open[1], rev = first, rev + 1
assert(not detail:refreshValues(), "More detects when Notebook has appeared")
detail:rebuild(true)
local journal = assert(find("scMoreTab", "journal"))
local notebook = assert(find("scMoreTab", "notebook"))
local support = assert(find("scMoreTab", "support"))
assert(journal.y < notebook.y and notebook.y < support.y, "Notebook sits after Journal")
click(notebook)
assert(detail.tab == "notebook" and not root.selectedRow, "Notebook opens without a companion")
assert(info("Write this down").tooltip == "From Fixture", "title identifies the add-on")
assert(info("[ ] Try") and info("[x] Done"), "step brackets are literal label text")
assert(info("Place: A small") and find("tooltip", "The caretaker asked for this."), "place and giver wrap with tooltips")
assert(find("tooltip", string.rep("a", 70)), "full long text is available")
local function labelWidths()
    local count = 0
    for _, child in ipairs(detail.content.childrenInOrder) do
        if child.tooltip == first.text then count = count + 1 end
        if child.name then assert(child:getWidth() <= detail:getWidth() - 29, "wrapped label " .. child.name) end
    end
    return count
end
assert(labelWidths() > 1, "an unbroken word wraps in a narrow panel")
F.fontHeight = 22
detail.metrics = SC.UI.layoutMetrics()
detail:rebuild(true)
assert(labelWidths() > 3, "long text still wraps at the larger font")
F.fontHeight = 16
detail.metrics = SC.UI.layoutMetrics()
detail:rebuild(true)

assert(detail:refreshValues(), "an unchanged book does not need a rebuild")
detail.content:setYScroll(-35)
first.steps[1].done, rev = true, rev + 1
assert(not detail:refreshValues(), "an edited step requests a rebuild")
detail:rebuild(true)
assert(detail.content:getYScroll() == -35 and info("[x] Try"), "refresh preserves scrolling and shows the edit")

click(button("map"))
assert(opened[1] == 42.5 and opened[2] == 61.5 and opened[3] == 18, "map centers on the entry")
allowed, opened = false, nil
detail:refreshValues()
assert(not button("map").enable and button("map").tooltip == "There's no map to look at.", "forbidden map is grey")
click(button("map"))
assert(not opened, "forbidden map cannot open")
allowed, SC.ExpeditionMap.session = true, {}
detail:refreshValues()
assert(not button("map").enable, "expedition picker owns the map")
click(button("map"))
assert(not opened, "picker cannot be interrupted by notebook")
SC.ExpeditionMap.session = nil
detail:refreshValues()
assert(button("map").enable, "map enables again when picker closes")

first.canDrop, first.at, rev = false, nil, rev + 1
detail:rebuild(true)
assert(not find("scNotebookAction", "drop") and not find("scNotebookAction", "map"),
    "no button for what the add-on doesn't allow or place")
first.canDrop, first.at, rev = true, { x = 42, y = 61 }, rev + 1
detail:rebuild(true)

click(button("drop"))
assert(drops == 0 and button("drop").title == "Yes, let it go", "first press only arms")
now = now + 8000
detail:refreshValues()
assert(button("drop").title == "Let it go", "confirmation expires after eight seconds")
click(button("drop"))
detail:setTab("more")
click(find("scMoreTab", "notebook"))
assert(button("drop").title == "Let it go", "leaving clears the pending confirmation")
click(button("drop"))
root:setVisible(false)
root:setVisible(true)
assert(not detail.notebookConfirm and button("drop").title == "Let it go", "hiding cancels and relabels the armed button")
click(button("drop"))
SC.UI.instance = root
SC.UI.restoreInventory = function() end
SC.UI.close()
assert(not detail.notebookConfirm and button("drop").title == "Let it go", "closing cancels the armed button")
click(button("drop"))
click(button("drop"))
assert(drops == 1 and detail.tab == "notebook", "second press drops without leaving the page")
assert(find("tooltip", "Nothing left to do that you wrote down."), "empty page has the approved line")
local endedHeading = getText("UI_SC_Notebook_Ended")
assert(not find("name", endedHeading), "no heading for endings before there is one")
ended[1], rev = { title = string.rep("e", 64), displayName = "Fixture", state = "done" }, rev + 1
detail:rebuild(true)
assert(not find("scNotebookAction", "map") and not find("scNotebookAction", "drop"), "ended entries are read-only")
assert(find("name", endedHeading), "the first ending brings its heading")
local tooltip = "Done: " .. ended[1].title .. "\nFrom Fixture"
local endingLabels = 0
for _, child in ipairs(detail.content.childrenInOrder) do
    if child.tooltip == tooltip then endingLabels = endingLabels + 1 end
end
assert(endingLabels == 1 and find("tooltip", tooltip).name ~= "Done: " .. ended[1].title,
    "exactly one ending line fits with the full title and owner in its tooltip")
detail:setTab("more")
assert(find("scMoreTab", "notebook"), "an ended entry keeps Notebook available")
