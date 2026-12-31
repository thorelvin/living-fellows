-- SPDX-License-Identifier: MIT
-- Add-on API author tools (0.27.477): the debug menu itself, built by the real
-- world menu (SCUIContext) with the installed ISContextMenu. The owners it
-- asks are recorders here; addon-debug runs them for real.
local T, SC = MEDICAL_CONTEXT_TEST, LivingFellows
local Context = SC.UIContext
local checks = 0
local function check(value, message)
    checks = checks + 1
    assert(value, "add-on debug menu check " .. tostring(checks) .. ": " .. message)
end
local restoreNative = T.installNativeMenus()

local debugMode, hideDebug, storyCount = true, false, 1
function isDebugEnabled() return debugMode end
function getDebugOptions()
    return { getBoolean = function(_, name)
        assert(name == "UI.HideDebugContextMenuOptions")
        return hideDebug
    end }
end
local texture = {}
function getTexture(path) return path == "media/textures/Item_Plumpabug_Left.png" and texture or nil end

local player = T.doctor
player.x, player.y, player.z = 100, 200, 0
local halo
function player:setHaloNote(note) halo = note end
function getSpecificPlayer() return player end
local U = SC.GameplayUtil
U.debugMode = function() return isDebugEnabled() == true end
U.position = function(value) return value.x, value.y, value.z end
if not U.call then U.call = function(target, method, ...)
    if not target or not target[method] then return nil, false end
    return target[method](target, ...), true
end end
SC.State = { active = true }
local reports = {}
SC.Diagnostics = SC.Diagnostics or {}
SC.Diagnostics.guard = function(subsystem, _, callback, ...)
    local okay, failure = pcall(callback, ...)
    if not okay then reports[#reports + 1] = subsystem .. ": " .. tostring(failure) end
    return okay
end
SC.UI = SC.UI or {}
SC.UI.text = function(key, ...)
    local words = { ... }
    for index = 1, #words do words[index] = tostring(words[index]) end
    return key .. (#words > 0 and "<" .. table.concat(words, "|") .. ">" or "")
end

local states, asked = {}, {}
local folk = { ["old.friends:roy"] = { name = "Roy" }, ["old.friends:mill"] = { name = "Mill", placed = { x = 103, y = 204, z = 1 } } }
SC.Oddballs = { definition = function(id) return folk[id] end,
    debugSpawnAddon = function(subject, id) asked[#asked + 1] = "spawn " .. id assert(subject == player) return true, "g1" end,
    debugStartOver = function(id, subject) asked[#asked + 1] = "restart " .. id assert(subject == player) return true end,
    talkable = function() return {} end }
SC.AddonFolk = { status = function(id) return { state = states[id] or "waiting", folk = id } end }
SC.AddonGroups = { template = function(id) return id == "old.friends:kin" and { label = nil } or nil end,
    status = function(id) return { state = states[id] or "waiting", members = { { state = "waiting" } } } end,
    debugStartOver = function(id) asked[#asked + 1] = "restart " .. id return false, "joined_player" end }
SC.Factions = SC.Factions or {}
SC.Factions.debugSpawnAddonGroup = function(_, id) asked[#asked + 1] = "spawn " .. id return false, "no_valid_loaded_house:house_seen" end
SC.PlacedSites = { waitingReason = function() return "home_unloaded" end }
local resets = 0
SC.ScenarioUI = { reset = function() resets = resets + 1 end }
SC.Scenarios = { count = function() return storyCount end,
    debugOffer = function() if storyCount > 5 then return false, "story_starting" end return true end }
local addons = {}

local printed, realPrint = {}, print
print = function(line) printed[#printed + 1] = tostring(line) end

local function build()
    local menu = T.nativeMenu()
    T.nativeRoot = menu
    menu:addOption("Walk to", nil, function() end)
    Context.fillWorldObjectContextMenu(0, menu, {}, false)
    return menu
end
local function owned(menu)
    for _, option in ipairs(menu.options) do
        if option.scMenuKey == "addon-debug" then return option, menu:getSubMenu(option.subOption) end
    end
end
local function row(menu, name)
    for _, option in ipairs(menu.options) do
        if (option.scFullLabel or option.name) == name then return option end
    end
end
local function names(menu)
    local list = {}
    for _, option in ipairs(menu.options) do list[#list + 1] = option.scFullLabel or option.name end
    return table.concat(list, ", ")
end
local function click(option) return option.onSelect(option.target, option.param1, option.param2) end

check(owned(build()) == nil, "nothing before the add-ons are known")
storyCount = 0
SC.AddonDebug.bindRows(function() return addons end)
check(owned(build()) == nil, "nothing without an add-on")
storyCount = 1
addons = {
    { id = "old.friends", name = "Old Friends", folk = { "old.friends:roy", "old.friends:mill", "old.friends:refused" },
        groups = { "old.friends:kin" } },
    { id = "quiet.addon", name = "Quiet", folk = {}, groups = {} },
}
SC.State.active = false
check(owned(build()) == nil, "nothing before Living Fellows runs")
SC.State.active = true
-- Never in a normal game, and never when the player hides debug entries.
debugMode = false
check(owned(build()) == nil, "nothing in a normal game")
debugMode, hideDebug = true, true
check(owned(build()) == nil, "nothing when the player hides the game's own debug entries")
hideDebug = false

local menu = build()
check(#reports == 0, "the menu builds without a failure: " .. tostring(reports[1]))
local option, root = owned(menu)
check(option and (option.scFullLabel or option.name) == "UI_SC_AddonDebug_Menu" and option.iconTexture == texture
    and option.scLFWorld == true, "one entry with the game's debug icon")
check(names(root) == "Old Friends, UI_SC_AddonDebug_OfferStory",
    "each add-on with someone to show, then the story choice: " .. names(root))
local friends = root:getSubMenu(root.options[1].subOption)
check(names(friends) == "Roy, Mill, kin", "its Folk and groups by name, without one LF refused: " .. names(friends))
local roy = friends:getSubMenu(friends.options[1].subOption)
check(names(roy) == "UI_SC_AddonDebug_Spawn, UI_SC_AddonDebug_ShowStatus, UI_SC_AddonDebug_StartOver",
    "no home for one without: " .. names(roy))
check(not row(roy, "UI_SC_AddonDebug_Spawn").isDisabled and row(roy, "UI_SC_AddonDebug_StartOver").isDisabled
    and row(roy, "UI_SC_AddonDebug_StartOver").toolTip.description == "UI_SC_AddonDebug_Reason_not_appeared",
    "someone who hasn't appeared can come but not start over")
click(row(roy, "UI_SC_AddonDebug_Spawn"))
check(asked[1] == "spawn old.friends:roy" and halo == "UI_SC_AddonDebug_Coming<Roy>", "a click asks the owner")
local mill = friends:getSubMenu(friends.options[2].subOption)
check(names(mill) == "UI_SC_AddonDebug_Spawn, UI_SC_AddonDebug_ShowStatus, UI_SC_AddonDebug_ShowHome, UI_SC_AddonDebug_StartOver",
    "a placed one has a home to show: " .. names(mill))
check(row(mill, "UI_SC_AddonDebug_Spawn").isDisabled
    and row(mill, "UI_SC_AddonDebug_Spawn").toolTip.description == "UI_SC_AddonDebug_Reason_placed_home",
    "and can't come near the player")
click(row(mill, "UI_SC_AddonDebug_ShowHome"))
check(halo == "UI_SC_AddonDebug_Home<Mill|103, 204, 1|5>", "where the home is: " .. halo)
printed = {}
click(row(mill, "UI_SC_AddonDebug_ShowStatus"))
check(halo == "UI_SC_AddonDebug_Status<Mill|waiting>"
    and table.concat(printed, "\n"):find("old.friends:mill: waiting for home_unloaded", 1, true), "its status")
local kin = friends:getSubMenu(friends.options[3].subOption)
printed = {}
click(row(kin, "UI_SC_AddonDebug_ShowStatus"))
check(table.concat(printed, "\n"):find("    members[1].state = waiting", 1, true),
    "nested fields are named: " .. table.concat(printed, "\n"))
printed = {}
click(row(kin, "UI_SC_AddonDebug_Spawn"))
check(halo == "UI_SC_AddonDebug_Reason_no_place"
    and table.concat(printed, "\n"):find("old.friends:kin: no_valid_loaded_house:house_seen", 1, true),
    "a refusal in words, its code in the console")

-- Someone who is here.
states["old.friends:roy"], states["old.friends:kin"] = "active", "dispersed"
_, root = owned(build())
friends = root:getSubMenu(root.options[1].subOption)
roy = friends:getSubMenu(friends.options[1].subOption)
check(row(roy, "UI_SC_AddonDebug_Spawn").isDisabled
    and row(roy, "UI_SC_AddonDebug_Spawn").toolTip.description == "UI_SC_AddonDebug_Reason_appeared"
    and not row(roy, "UI_SC_AddonDebug_StartOver").isDisabled, "once here they can only start over")
click(row(roy, "UI_SC_AddonDebug_StartOver"))
check(halo == "UI_SC_AddonDebug_Removed<Roy>" and asked[#asked] == "restart old.friends:roy", "start over")
kin = friends:getSubMenu(friends.options[3].subOption)
click(row(kin, "UI_SC_AddonDebug_StartOver"))
check(halo == "UI_SC_AddonDebug_Reason_joined_player", "someone who joined keeps the group")

-- The story choice.
halo = nil
click(row(root, "UI_SC_AddonDebug_OfferStory"))
check(resets == 1 and halo == nil, "the story choice is offered again; its window shows it")
storyCount = 6
_, root = owned(build())
click(row(root, "UI_SC_AddonDebug_OfferStory"))
check(resets == 1 and halo == "UI_SC_AddonDebug_Reason_story_starting", "not while its people are on the way")
storyCount = 0
_, root = owned(build())
check(names(root) == "Old Friends", "no story, no entry")
addons[1] = { id = "old.friends", name = "Old Friends", folk = {}, groups = {} }
check(owned(build()) == nil, "an add-on with nothing to show makes no entry")

-- A second build on the same menu replaces the entry; a failure hides
-- only this entry.
storyCount = 1
menu = build()
Context.fillWorldObjectContextMenu(0, menu, {}, false)
local count = 0
for _, entry in ipairs(menu.options) do if entry.scMenuKey == "addon-debug" then count = count + 1 end end
check(count == 1, "one entry after a rebuild")
SC.Scenarios.count = function() error("stories broke") end
menu = build()
check(owned(menu) == nil and menu.options[1].name == "Walk to" and reports[#reports]:find("addon-debug: ", 1, true),
    "a failure is reported and the rest of the menu stays")
print = realPrint
restoreNative()
SC_TEST_REPORT = "ADDON_DEBUG_MENU_PASS checks=" .. checks
