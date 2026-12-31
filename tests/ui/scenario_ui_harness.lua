-- SPDX-License-Identifier: MIT
-- Add-on API step Q9b: the window that asks how a brand-new world begins
-- (SCScenarioUI), over the real SCScenarios and the game's own list, button,
-- panel and gamepad Lua. The engine under them is the fixture's; the live
-- -ScenarioProbe clicks the real window in the real game.
local SC = LivingFellows
local S, UI, U, F = SC.Scenarios, SC.ScenarioUI, SC.GameplayUtil, SCENARIO_UI
local checks = 0
local function check(value, message)
    checks = checks + 1
    assert(value, "story window check " .. tostring(checks) .. ": " .. message)
end

-- The world: brand new, a living player, an answer that can be written.
local limit, saved, writable, reports = 16, nil, true, {}
local config = U.config
U.config = function(key) if key == "maxCompanions" then return limit end return config(key) end
U.nowMs = function() return 100000 end
SC.Diagnostics.report = function(feature, _, message, detail) reports[#reports + 1] = feature .. ": " .. message .. ": " .. detail end
SC.PeopleSetup = { validate = function() return {} end }
SC.Registry = { isValidId = function() return true end }
SC.Persistence = { restoreStatus = function() return true end, lastDocument = function() return nil end }
local clock = { getWorldAgeHours = function() return 2 end, getStartTimeOfDay = function() return 9 end,
    getTrueMultiplier = function() return 1 end }
function getGameTime() return clock end
local player = {}
function player:isAsleep() return self.asleep == true end
U.isDead = function(subject) return subject.dead == true end
function getSpecificPlayer(index) if index == 0 then return player end end
S.bindHost({
    read = function() return saved end,
    write = function(value) if not writable then return false end saved = value return true end,
}, function() return true end)

local translated = {}
function getText(key, first, second)
    local text = translated[key]
    if not text then return key end
    return (text:gsub("%%1", tostring(first)):gsub("%%2", tostring(second)))
end

local ran, off = {}, {}
local LONG = "Three friends from the plant, one pickup, and a promise to Lowell's sister in Riverside that none of "
    .. "you has kept yet. You know these two, and they know what you did in March. Nobody talks about it. The pickup "
    .. "is gone, the phone is dead, and the road east is the only one without smoke over it. If you ever do get to "
    .. "Riverside, she'll want to know why it took you this long."
local function people(count)
    local list = {}
    for index = 1, count do list[index] = { key = "p" .. index } end
    return list
end
local function story(owner, name, label, description, count, content)
    local id = owner .. ":" .. name
    assert(S.define({ id = id, name = name, label = label, description = description, people = people(count), content = content,
        enabled = function() return not off[id] end, run = function(context) ran[#ran + 1] = context.name end }))
    return id
end
local FRIENDS = story("a.one", "friends", "Old Friends", LONG, 2, {
    strangeFolk = false, survivors = false, firstMeeting = false, households = false,
    bandits = false, emma = false, lockedComputers = false, rareComputers = false, diaries = false,
    nicknames = false, famousNames = false, intrusiveThoughts = false,
})
local NURSE = story("a.one", "nurse", "The Last Nurse", "She kept the clinic open.", 1,
    { nicknames = false, households = false, bandits = false })
local CROWD = story("b.two", "crowd", "The whole street", "Everybody made it out.", 4)
local QUIET = story("b.two", "quiet", "A quiet start, just you and the radio you never sold", "Only you.", 0)

-- A new session in the same world (nil), or a brand-new world.
local function session(document)
    UI.reset()
    saved, writable, ran = document, true, {}
    F.speed, F.speeds = 1, {}
    S.start()
end
local function state() return select(2, S.current()) end
local function window() return UI.window() end
local function element() return window().javaObject end
local function open()
    session(nil)
    UI.update()
    F.frame()
    return assert(window(), "the window did not open")
end
-- Screen positions, found the way a player does: by looking.
local function rowCentre(index)
    local list, y = window().lfList, 0
    for at = 1, index - 1 do y = y + list.items[at].height end
    return list:getAbsoluteX() + 40, list:getAbsoluteY() + list:getYScroll() + y + list.items[index].height / 2
end
local function pick(index)
    local x, y = rowCentre(index)
    check(F.click(x, y), "a click on row " .. index .. " was not taken")
    F.frame()
end
local function begin()
    local button = window().lfButton
    return F.click(button:getAbsoluteX() + button:getWidth() / 2, button:getAbsoluteY() + button:getHeight() / 2)
end
local function drawn(text)
    for _, entry in ipairs(F.drawn) do if entry.text == text then return entry end end
end
local function detailText()
    local panel, parts = window().lfDetail, {}
    for _, entry in ipairs(F.drawn) do
        if entry.text and entry.owner == panel then
            local y = entry.y - panel:getAbsoluteY()
            if y >= 0 and y + F.line <= panel:getHeight() then parts[#parts + 1] = entry.text end
        end
    end
    return table.concat(parts, " ")
end
local OFF = "EMMA is off at the start."
local MAY = "EMMA may turn off later."
local HEADING = "This story turns off these settings at the start"
local ALL = "Strange Folk encounters Spawn independent survivors Guarantee a first meeting Spawn new survivor households "
    .. "Spawn bandit camps Enable EMMA Chance of a locked computer Unusual computers Companions keep private diaries "
    .. "Companion nicknames Rare famous namesakes Rare intrusive-thought banter"
local PART = "Spawn new survivor households Spawn bandit camps Companion nicknames"
local LATER = "The story can change which features it turns off as you play. Anything you turned off stays off."
local LOSS = "Without EMMA, the whole terminal is unavailable. You lose camp reports and help, radio watch controls, "
    .. "Power Night, computer maintenance, file and lock recovery and grid radio actions. Camp jobs continue and your "
    .. "saved computer data stays intact."
local FULL = LONG .. " 2 people join you. " .. HEADING .. " " .. ALL .. " " .. LATER .. " " .. LOSS

-- When it opens ---------------------------------------------------------------------
session(nil)
check(state() == "waiting" and window() == nil and F.speed == 1, "nothing opens before the runtime's task")
player.dead = true
UI.update()
check(window() == nil, "no window over a dead player")
player.dead, player.asleep = nil, true
UI.update()
check(window() == nil, "no window while the player sleeps")
player.asleep = nil
UI.update()
local first = window()
check(first ~= nil and F.inManager(first.javaObject) and first:isVisible(), "the window opens in a new world")
check(F.speed == 0, "the world is paused while it is open")
check(first.javaObject.alwaysOnTop == true and F.top == first.javaObject, "it lies above every other window")
UI.update()
check(window() == first and #F.manager == 1, "a second task does not open another one")

-- What it shows ---------------------------------------------------------------------
F.frame()
check(drawn("How does your story start?") and drawn("You only choose once."), "the title and the line under it")
check(drawn("Old Friends") and drawn("The Last Nurse") and drawn("The whole street") and drawn("On your own"),
    "every story and the choice without one is listed")
check(#first.lfList.items == 5 and first.lfRows[1].id == FRIENDS and first.lfRows[4].id == QUIET
    and first.lfRows[5].id == nil, "in add-on order, no story last")
check(first.lfList.selected == -1 and detailText() == "" and first.lfButton.enable == false,
    "nothing is picked for the player")
check(begin() and window() == first and state() == "waiting", "Begin does nothing before a pick")
pick(1)
check(first.lfList.selected == 1 and detailText():find(LONG .. " 2 people join you.", 1, true) == 1 and first.lfButton.enable == true,
    "a picked story shows its description and who joins: " .. detailText())
check(detailText() == FULL, "all twelve Sandbox labels in order, the player's control and the full terminal warning")
check(drawn(OFF) and not drawn(MAY), "EMMA starts disabled beside Begin")
pick(2)
check(detailText() == "She kept the clinic open. 1 person joins you. " .. HEADING .. " " .. PART .. " " .. LATER .. " " .. LOSS,
    "one person, only the three initial switches and the full possible loss")
check(drawn(MAY) and not drawn(OFF), "a possible later change is distinct from an initial EMMA restriction")
pick(4)
check(detailText() == "Only you. " .. LATER .. " " .. LOSS and drawn(MAY),
    "a story without people or initial switches still warns of later changes")
pick(5)
check(detailText() == "Nobody comes with you. Who you meet is up to the road." and not drawn(MAY) and not drawn(OFF),
    "the choice without a story has no restrictions")
check(state() == "waiting" and saved.state == "waiting" and #ran == 0 and F.speed == 0, "picking is not answering")

-- Everything inside the box, nothing over anything else.
local function fits(rows, screenWidth, screenHeight, line, letter)
    local measure = function(text) return #text * letter end
    local plan = UI.layout(rows, line * 2, line, measure, screenWidth, screenHeight)
    if plan.x < 0 or plan.y < 0 or plan.x + plan.width > screenWidth or plan.y + plan.height > screenHeight then
        return false, "the box leaves the screen"
    end
    local list, detail, button = plan.list, plan.detail, plan.button
    if list.x + list.width >= detail.x or detail.x + detail.width > plan.width then return false, "the columns overlap" end
    if detail.y + detail.height > button.y or button.y + button.height > plan.height then return false, "the button is covered" end
    for _, row in ipairs(rows) do
        local bottom = 0
        for _, part in ipairs(row.detail) do
            if measure(part.text) > detail.width - 28 - 18 then return false, "a line is too wide: " .. part.text end
            if part.y < bottom then return false, "two lines overlap: " .. part.text end
            bottom = part.y + line
        end
        if row.detailHeight ~= bottom + 14 then return false, "the last line cannot scroll into view" end
        if #row.more * line > plan.footer.height then return false, "the warning leaves the footer" end
        for _, text in ipairs(row.more) do
            if measure(text) > plan.footer.width then return false, "the warning runs into Begin" end
        end
        for _, text in ipairs(row.lines) do
            if measure(text) > list.width then return false, "a label is too wide: " .. text end
        end
    end
    return true, plan
end
local okay, plan = fits(first.lfRows, 1280, 720, 15, 7)
check(okay, tostring(plan))
check(plan.width == 760 and plan.x == 260 and plan.y == math.floor((720 - plan.height) / 2), "centred at the usual width")
okay, plan = fits(first.lfRows, 1920, 1080, 30, 14)
check(okay and plan.width == 1260, "a larger font makes a wider box: " .. tostring(okay and plan.width or plan))
okay, plan = fits(first.lfRows, 1280, 800, 54, 25)
check(okay, "the largest font on a small screen: " .. tostring(plan))
check(first.lfRows[1].detailHeight > plan.detail.height, "a long story can scroll on a small screen")
okay, plan = fits(first.lfRows, 1280, 720, 15, 7)
check(okay and #first.lfRows[4].lines == 2 and first.lfRows[4].height == 2 * 15 + 14, "a long label takes two lines")
check(first.lfRows[1].detailHeight <= plan.detail.height, "the ordinary screen shows the complete warning at once")

-- Input: nothing gets past it but the key for the game's menu --------------------------
check(F.click(5, 5) and F.click(1270, 700) and F.rightClick(640, 5) and F.wheel(5, 700, 1),
    "clicks and the wheel beside the box never reach the world")
check(F.click(plan.x + plan.width - 5, plan.y + 5) and window() == first, "a click on the box itself does nothing")
check(F.key(Keyboard.KEY_F2) and F.key(Keyboard.KEY_E) and F.key(Keyboard.KEY_TAB), "keys never reach the game")
check(not F.key(Keyboard.KEY_ESCAPE), "Escape reaches the game's menu")
F.menuKey = Keyboard.KEY_TAB
check(F.key(Keyboard.KEY_ESCAPE) and not F.key(Keyboard.KEY_TAB), "the player's own key for the menu passes instead")
F.menuKey = 0
check(not F.key(Keyboard.KEY_ESCAPE) and F.key(Keyboard.KEY_TAB), "Escape passes when the menu has no key")
F.menuKey = Keyboard.KEY_ESCAPE
pick(1)
F.pressMenuKey()
check(MainScreen.instance:isVisible() and not first:isVisible(), "the menu opens over the hidden window")
-- Quitting starts the clock while the menu is still open; it must keep going.
setGameSpeed(1)
first:prerender()
check(F.speed == 1, "the clock is the menu's while the menu is open")
F.pressMenuKey()
check(first:isVisible() and F.speed == 1, "closing the menu starts the clock")
F.frame()
check(F.speed == 0 and window() == first and first.lfList.selected == 1, "the window pauses again and keeps the pick")

-- A new screen size draws it afresh.
F.screen = { width = 1920, height = 1080 }
F.frame()
check(first:getWidth() == 1920 and first.lfPlan.x == 580 and first.lfList:getAbsoluteX() == 580 + 14
    and #element().controls == 3, "it follows the screen's size, with one list, one detail and one button")
F.screen = { width = 1280, height = 720 }
F.frame()

-- Answers -----------------------------------------------------------------------------
pick(1)
check(begin(), "Begin is clicked")
check(S.current() == FRIENDS and state() == "chosen" and saved.id == FRIENDS and #ran == 1 and ran[1] == "friends",
    "Begin answers with the picked story, once")
check(window() == nil and #F.manager == 0 and F.speed == 1, "the window goes and the world starts")
UI.update()
check(window() == nil and F.speed == 1, "an answered world is not asked again")
session(saved)
UI.update()
check(window() == nil and state() == "chosen", "nor after a reload")

open()
pick(5)
begin()
check(state() == "none" and saved.state == "none" and #ran == 0 and window() == nil and F.speed == 1,
    "on your own is an answer too")

-- Unanswered: the question comes back with the next load.
open()
pick(2)
session(saved)
check(window() == nil and #F.manager == 0 and F.speed == 1, "leaving the world takes the window along")
UI.update()
check(window() ~= nil and window().lfList.selected == -1 and F.speed == 0, "the next load asks again, with nothing picked")

-- More people than the companion limit.
limit = 2
open()
local crowded = drawn("The whole street")
check(crowded.color[1] < .6 and drawn("Old Friends").color[1] > .8, "a story over the limit is grey, one at the limit is not")
pick(3)
check(detailText() == "Everybody made it out. This story brings 4 people. Your companion limit is 2. " .. LATER .. " " .. LOSS
    and window().lfButton.enable == false, "it can be read, with the reason: " .. detailText())
check(begin() and window() ~= nil and state() == "waiting", "but not picked")
window():answer()
check(state() == "waiting" and window().lfList.selected == 3, "by any way in")
pick(1)
check(window().lfButton.enable == true, "another one still can")
limit = 16

-- The add-on went away while the window was open: the list is drawn again.
open()
pick(1)
off[FRIENDS] = true
begin()
F.frame()
check(window() ~= nil and #window().lfList.items == 4 and window().lfRows[1].id == NURSE and window().lfList.selected == -1
    and #element().controls == 3 and state() == "waiting" and #ran == 0, "a story that is gone leaves the list")
off[NURSE], off[CROWD], off[QUIET] = true, true, true
F.frame()
check(window() == nil and F.speed == 1, "without any story left the window goes")
off = {}
UI.update()
check(window() ~= nil, "and comes back with them")

-- An answer that can't be saved never holds the player in a paused world.
open()
pick(1)
writable = false
begin()
check(window() == nil and F.speed == 1 and state() == "waiting" and #ran == 0 and #reports == 1,
    "the world goes on without an answer, and the log says why")
writable = true
UI.update()
check(window() == nil, "not asked again this session")
session(saved)
UI.update()
check(window() ~= nil, "but at the next load")

-- Answered elsewhere: the window goes by itself.
S.choose(nil)
F.frame()
check(window() == nil and F.speed == 1, "a window without a question closes")
-- Torn down while the game's menu is open: the clock stays the menu's.
open()
F.pressMenuKey()
UI.reset()
check(window() == nil and F.speed == 0 and #F.manager == 0, "a reset under the menu leaves the clock alone")
F.pressMenuKey()

-- In the player's language.
translated = { UI_SC_Story_Title = "Titel", UI_SC_Story_Once = "Einmal", UI_SC_Story_None = "Allein",
    UI_SC_Story_NoneText = "Niemand", UI_SC_Story_Begin = "Los", UI_SC_Story_OnePerson = "Einer",
    UI_SC_Story_People = "Es sind %1", UI_SC_Story_OverLimit = "%1 von %2",
    UI_SC_Story_Off = "Aus", UI_SC_Story_Later = "Spaeter", UI_SC_Story_EmmaOff = "Terminal aus",
    UI_SC_Story_EmmaLater = "Vielleicht", UI_SC_Story_EmmaLoss = "Kein Terminal",
    Sandbox_LivingFellows_HouseholdSpawnsEnabled = "Haushalte", Sandbox_LivingFellows_BanditCampsEnabled = "Lager",
    Sandbox_LivingFellows_NicknamesEnabled = "Spitznamen" }
limit = 3
open()
check(drawn("Titel") and drawn("Einmal") and drawn("Allein") and drawn("Los"), "the window's own text is translated")
pick(1)
check(detailText():find(LONG .. " Es sind 2 Aus ", 1, true) == 1 and drawn("Terminal aus"),
    "with the number of people and the current terminal warning")
pick(2)
check(detailText() == "She kept the clinic open. Einer Aus Haushalte Lager Spitznamen Spaeter Kein Terminal"
    and drawn("Vielleicht"), "the story uses translated Sandbox labels and the possible terminal warning")
pick(3)
check(detailText() == "Everybody made it out. 4 von 3 Spaeter Kein Terminal", "and both numbers of the limit: " .. detailText())
pick(5)
check(detailText() == "Niemand", "and the choice without a story")
translated, limit = {}, 16

-- Read through a long story at the largest font. Check complete lines that
-- were actually in view across frames, not just the layout's strings.
F.line, F.letter, F.screen = 54, 25, { width = 1280, height = 720 }
local small = open()
pick(1)
local panel = small.lfDetail
local function footer()
    local parts = {}
    for _, entry in ipairs(F.drawn) do
        if entry.owner == small and entry.text and entry.y >= small.lfPlan.y + small.lfPlan.footer.y then
            parts[#parts + 1] = entry.text
        end
    end
    return table.concat(parts, " ")
end
check(panel:getScrollHeight() > panel:getHeight() and footer() == OFF .. " More below.",
    "a short screen keeps the warning visible and points to more below")
check(small.lfButton.enable and drawn("Begin"), "scrolling never gates Begin")
F.menuKey = Keyboard.KEY_NEXT
check(not F.key(Keyboard.KEY_NEXT) and panel:getYScroll() == 0, "a remapped menu key cannot scroll the story")
F.menuKey = Keyboard.KEY_ESCAPE
check(F.key(Keyboard.KEY_NEXT) and panel:getYScroll() < 0 and F.key(Keyboard.KEY_PRIOR) and panel:getYScroll() == 0,
    "Page Down and Page Up move the details both ways")
local function readAll()
    local seen, words = {}, {}
    for _ = 1, 100 do
        F.frame()
        for _, entry in ipairs(F.drawn) do
            if entry.text and entry.owner == panel then
                local y = entry.y - panel:getAbsoluteY()
                local at = y - panel:getYScroll()
                if not entry.clip or entry.clip.top ~= 0 or entry.clip.bottom ~= panel:getHeight()
                    or entry.clip.left ~= 0 or entry.clip.right ~= panel:getWidth() then return "unclipped" end
                if y >= 0 and y + F.line <= panel:getHeight() and not seen[at] then
                    seen[at], words[#words + 1] = true, entry.text
                end
            end
        end
        if panel.javaObject.clip then return "clip leaked" end
        if panel:getScrollHeight() + panel:getYScroll() <= panel:getHeight() then return table.concat(words, " ") end
        if not F.wheel(panel:getAbsoluteX() + 20, panel:getAbsoluteY() + 20, 1) then return "wheel leaked" end
    end
    return "stuck"
end
check(readAll() == FULL, "the wheel reveals every line with clipping and no missing words")
check(footer() == OFF and state() == "waiting", "the warning stays at the bottom and the scroll hint goes")
pick(2)
check(panel:getYScroll() == 0 and detailText():find("She kept", 1, true) == 1, "a new pick starts at its own description")
pick(1)
check(begin() and S.current() == FRIENDS, "Begin keeps its usual single click even when the details can scroll")
F.line, F.letter, F.screen = 15, 7, { width = 1280, height = 720 }

-- A gamepad: the game's own JoyPadSetup drives it, in a paused game -----------------------
UI.reset()
local controller, pad = JoypadState.controllers[0], JoypadState.joypads[1]
pad:setController(controller)
pad.player, JoypadState.players[1] = 0, pad
local function press(button)
    F.held = button
    onJoypadRenderTick()
    F.held = -1
    onJoypadRenderTick()
    F.frame()
end
F.held = -1
onJoypadRenderTick()
open()
onJoypadRenderTick()
local padded = window()
check(pad.focus == padded and padded.lfButton.isJoypad == true, "the gamepad drives the window, Begin shows its button")
F.screen = { width = 1920, height = 1080 }
F.frame()
check(padded.lfButton.isJoypad == true and pad.focus == padded, "a window drawn afresh keeps its gamepad")
F.screen = { width = 1280, height = 720 }
F.frame()
press(Joypad.AButton)
check(window() == padded and state() == "waiting", "A does nothing before a pick")
press(Joypad.DPadDown)
check(padded.lfList.selected == 1 and padded.lfButton.enable == true and detailText():sub(1, 13) == "Three friends",
    "down picks the first story")
F.screen = { width = 1280, height = 480 }
F.frame()
press(Joypad.DPadDown)
press(Joypad.DPadRight)
check(padded.lfDetail:getYScroll() < 0 and detailText():find(LOSS, 1, true) and state() == "waiting",
    "gamepad right reveals the terminal services without answering")
press(Joypad.DPadLeft)
check(padded.lfDetail:getYScroll() == 0 and padded.lfList.selected == 1, "gamepad left returns to the description")
F.screen = { width = 1280, height = 720 }
F.frame()
press(Joypad.DPadDown)
press(Joypad.DPadDown)
press(Joypad.DPadUp)
press(Joypad.DPadUp)
check(padded.lfList.selected == 5, "up from the first wraps to the last")
press(Joypad.BButton)
press(Joypad.XButton)
press(Joypad.DPadLeft)
press(Joypad.DPadRight)
check(window() == padded and padded.lfList.selected == 5 and state() == "waiting", "the other buttons do nothing")
press(Joypad.Start)
check(MainScreen.instance:isVisible() and pad.focus == MainScreen.instance and F.speed == 0 and not padded:isVisible(),
    "Start opens the game's menu with the gamepad on it")
press(Joypad.Start)
check(not MainScreen.instance:isVisible() and pad.focus == padded and F.speed == 0 and padded:isVisible()
    and padded.lfList.selected == 5, "Start again comes back to the window, paused")
press(Joypad.DPadDown)
press(Joypad.DPadDown)
check(padded.lfList.selected == 2, "down wraps to the first")
press(Joypad.AButton)
check(S.current() == NURSE and window() == nil and pad.focus == nil and F.speed == 1,
    "A answers, and the gamepad goes back to the player")
-- A gamepad picked up while the window is open, and one that something else holds.
JoypadState.players[1] = nil
open()
check(not window().lfButton.isJoypad, "without a gamepad Begin shows no button")
JoypadState.players[1] = pad
F.frame()
onJoypadRenderTick()
check(pad.focus == window() and window().lfButton.isJoypad == true, "a gamepad picked up later finds the window")
local other = { onGainJoypadFocus = function() end, onLoseJoypadFocus = function() end, toString = function() return "" end,
    isVisible = function() return true end }
setJoypadFocus(0, other)
onJoypadRenderTick()
check(not window().lfButton.isJoypad, "Begin shows its button only while the gamepad is on the window")
UI.reset()
check(pad.focus == other, "a focus the window no longer holds is left alone")
open()
check(pad.focus == window(), "a panel the gamepad was on gives way to the window")
UI.reset()
JoypadState.players[1] = nil

-- Eight stories and none: the list scrolls, the last row stays in reach -------------------
for index = 5, 8 do story("c.three" .. index, "extra", "A long label for story number " .. index .. " of eight", LONG, 1) end
F.screen = { width = 1280, height = 480 }
open()
local list = window().lfList
check(#list.items == 9 and list:getScrollHeight() > list:getHeight(), "nine rows don't fit a low screen")
check(fits(window().lfRows, 1280, 480, 15, 7), "the box still does")
for _ = 1, 40 do F.wheel(list:getAbsoluteX() + 20, list:getAbsoluteY() + 20, 1) F.frame() end
pick(9)
check(list.selected == 9 and detailText() == "Nobody comes with you. Who you meet is up to the road.",
    "the wheel brings the last row into reach")
begin()
check(state() == "none", "and it can be chosen")
UI.reset()

-- The Solo setup dialog edits an answer for the caller. The map remains
-- visible underneath. None of the running world's services are available.
local function setupChecks()
    limit = 3
    session(nil)
    local offers = S.offer()
    local prior = saved
    local function unavailable() error("setup consulted a running world") end
    local current, offer, choose = S.current, S.offer, S.choose
    local speed, change, specific = getGameSpeed, setGameSpeed, getSpecificPlayer
    S.current, S.offer, S.choose = unavailable, unavailable, unavailable
    getGameSpeed, setGameSpeed, getSpecificPlayer = unavailable, unavailable, unavailable
    local confirmed, cancelled, id = 0, 0, nil
    local function confirm(value)
        assert(not UI.setupWindow(), "confirmation before dismissal")
        confirmed, id = confirmed + 1, value
    end
    local function cancel()
        assert(not UI.setupWindow(), "cancellation before dismissal")
        cancelled = cancelled + 1
    end
    local function show(selected, joypad)
        return UI.openSetup(offers, selected, confirm, cancel, joypad)
    end
    local function click(button)
        return F.click(button:getAbsoluteX() + button:getWidth() / 2, button:getAbsoluteY() + button:getHeight() / 2)
    end
    check(not show() and not UI.setupWindow(), "setup only opens over the new game map")
    local map = F.setupMap()
    check(not UI.openSetup({}, nil, confirm, cancel), "nothing to ask without stories")
    map.textEntry:focus()
    check(show() and not show(NURSE) and #F.manager == 2 and not window(), "setup opens once above the map")
    local dialog = UI.setupWindow()
    F.frame()
    check(dialog.javaObject.alwaysOnTop and F.top == dialog.javaObject and not map.textEntry:isFocused(),
        "the draft takes input from a focused save name")
    check(dialog.lfList.selected == 1 and dialog:picked().id == nil and dialog:picked().label == "Normal play"
        and dialog:picked().description == "Start at your chosen location without a story."
        and not dialog:picked().status and dialog.lfButton.enable, "normal play is first and preselected without a warning")
    check(drawn("You can change your choice before you start.") and drawn("Choose") and drawn("Cancel")
        and not drawn("You only choose once.") and not drawn("Begin"), "setup does not claim to start the world")
    check(#offers == 8 and not offers[1].settings and not offers[1].detail and not offers[1].lines
        and offers[1].id == FRIENDS, "preview layout leaves the caller's offers unchanged")
    check(F.click(2, 2) and F.rightClick(2, 2) and F.wheel(2, 2, 1) and F.key(Keyboard.KEY_E)
        and map.leaks == 0 and confirmed == 0 and cancelled == 0, "background input never reaches the map")
    check(F.key(Keyboard.KEY_RETURN, true) and F.key(Keyboard.KEY_ESCAPE, true)
        and UI.setupWindow() == dialog and map.leaks == 0, "releasing an opening key alone cannot choose or cancel")
    check(F.key(Keyboard.KEY_DOWN) and dialog:picked().id == FRIENDS and confirmed == 0 and cancelled == 0,
        "Down only previews the next story")
    F.frame()
    local parts = {}
    for _, part in ipairs(dialog:picked().detail) do parts[#parts + 1] = part.text end
    check(table.concat(parts, " ") == FULL and drawn(OFF .. " More below."),
        "setup preserves the people, all settings, service loss and visible warning")
    check(F.key(Keyboard.KEY_NEXT) and dialog.lfDetail:getYScroll() < 0
        and F.key(Keyboard.KEY_PRIOR) and dialog.lfDetail:getYScroll() == 0, "setup pages details in both directions")
    check(F.key(Keyboard.KEY_UP) and dialog:picked().id == nil and confirmed == 0, "Up only previews normal play")
    check(F.key(Keyboard.KEY_RETURN) and not UI.setupWindow() and confirmed == 1 and id == nil
        and map.leaks == 0 and map.textEntry:isFocused(), "Return confirms normal play once and restores the save name")
    dialog:answer()
    dialog:cancel()
    check(confirmed == 1 and cancelled == 0, "an old setup button cannot answer again")
    map.textEntry:unfocus()
    map.seedPanel.seedTextBox:focus()
    assert(show(NURSE))
    dialog = UI.setupWindow()
    F.frame()
    check(dialog.lfList.selected == 3 and dialog:picked().id == NURSE and not map.seedPanel.seedTextBox:isFocused(),
        "setup preselects the caller's draft and takes focus from the seed")
    F.key(Keyboard.KEY_UP)
    check(F.key(Keyboard.KEY_ESCAPE) and not UI.setupWindow() and confirmed == 1 and cancelled == 1 and map.leaks == 0
        and map.seedPanel.seedTextBox:isFocused(), "Escape cancels without replacing the prior draft and restores the seed")
    map.seedPanel.seedTextBox:unfocus()
    assert(show("removed:missing"))
    dialog = UI.setupWindow()
    F.frame()
    check(dialog:picked().id == nil, "a vanished draft falls back to normal play")
    local choices = dialog.lfList
    local x = choices:getAbsoluteX() + 32
    local y = choices:getAbsoluteY() + choices.items[1].height + choices.items[2].height / 2
    check(F.click(x, y) and dialog:picked().id == FRIENDS and confirmed == 1, "a mouse pick only previews")
    check(click(dialog.lfButton) and not UI.setupWindow() and confirmed == 2 and id == FRIENDS and cancelled == 1,
        "Choose confirms the selected qualified id")
    assert(show(CROWD))
    dialog = UI.setupWindow()
    F.frame()
    check(not dialog.lfButton.enable and F.key(Keyboard.KEY_RETURN) and click(dialog.lfButton)
        and UI.setupWindow() == dialog and confirmed == 2, "a disabled story cannot be confirmed")
    check(click(dialog.lfCancel) and cancelled == 2 and id == FRIENDS, "Cancel keeps the previous answer")

    translated = { UI_SC_Story_Normal = "Normaal", UI_SC_Story_NormalText = "Zonder verhaal",
        UI_SC_Story_Setup = "Kies een verhaal", UI_SC_Story_Choose = "Kiezen", UI_btn_cancel = "Annuleren" }
    assert(show())
    F.frame()
    check(drawn("Normaal") and drawn("Zonder verhaal") and drawn("Kies een verhaal") and drawn("Kiezen")
        and drawn("Annuleren"), "setup uses translated labels, controls and guidance")
    UI.dismissSetup()
    translated = {}
    assert(show(offers[8].id))
    dialog = UI.setupWindow()
    for _ = 1, 36 do F.frame() end
    check(dialog:picked().id == offers[8].id and dialog.lfList:getYScroll() < 0,
        "the last preselected row scrolls into reach")
    F.line, F.letter, F.screen = 54, 25, { width = 1280, height = 720 }
    F.frame()
    local plan = dialog.lfPlan
    check(dialog:picked() and dialog:picked().id == offers[8].id and #dialog.javaObject.controls == 4
        and plan.detail.height >= F.line and plan.footer.width > 0
        and plan.x + 14 + plan.footer.width < dialog.lfCancel:getAbsoluteX()
        and dialog.lfCancel:getAbsoluteX() + dialog.lfCancel:getWidth() < dialog.lfButton:getAbsoluteX(),
        "large-font resize keeps the draft, warning and both buttons apart")
    F.line, F.letter, F.screen = 15, 7, { width = 1280, height = 480 }
    UI.dismissSetup()
    check(not UI.setupWindow() and confirmed == 2 and cancelled == 2, "silent dismissal sends no answer")

    pad.player, pad.inMainMenu, pad.focus = nil, true, map
    updateJoypadFocus(pad)
    assert(show(nil, pad))
    dialog = UI.setupWindow()
    check(pad.focus == dialog and dialog.lfButton.isJoypad and dialog.lfCancel.isJoypad,
        "setup owns the menu controller and shows both buttons")
    onJoypadDeactivate(0)
    F.frame()
    check(not pad.focus and not dialog.lfButton.isJoypad, "a deactivated menu pad stays released")
    onJoypadReactivate(0)
    check(pad.focus == map, "the stock menu reactivates over the underlying map")
    F.frame()
    check(pad.focus == dialog and dialog.lfButton.isJoypad and dialog.lfCancel.isJoypad,
        "the story picker takes back a reactivated map controller")
    local child = ISPanel:new(0, 0, 12, 12)
    child:initialise()
    child:instantiate()
    map:addChild(child)
    pad.focus = child
    updateJoypadFocus(pad)
    F.modal = true
    F.frame()
    check(pad.focus == child, "a higher modal prevents gamepad capture")
    F.modal, F.keyboard = false, true
    F.frame()
    check(pad.focus == child, "the on-screen keyboard prevents gamepad capture")
    F.keyboard = false
    F.frame()
    check(pad.focus == dialog, "the picker recovers focus from the map list")
    pad.focus = other
    updateJoypadFocus(pad)
    F.frame()
    check(pad.focus == other, "a different focused panel keeps the controller")
    pad.focus = map
    updateJoypadFocus(pad)
    F.frame()
    map:removeChild(child)
    press(Joypad.DPadDown)
    press(Joypad.DPadRight)
    check(dialog:picked().id == FRIENDS and dialog.lfDetail:getYScroll() < 0 and confirmed == 2,
        "the gamepad previews and scrolls a setup story")
    press(Joypad.DPadLeft)
    press(Joypad.DPadUp)
    check(dialog.lfDetail:getYScroll() == 0 and dialog:picked().id == nil, "the gamepad can return to normal play")
    press(Joypad.BButton)
    check(pad.focus == map and not UI.setupWindow() and cancelled == 3 and confirmed == 2 and map.leaks == 0,
        "B cancels once and restores the map controller")
    assert(show(NURSE))
    press(Joypad.AButton)
    check(id == NURSE and confirmed == 3 and cancelled == 3 and pad.focus == map and not UI.setupWindow(),
        "a detected menu controller confirms with A and returns to the map")
    local offered = { id = "owner:home", label = "An evening at home", description = "An injured companion.",
        site = "Bedroom", people = 1, outfit = { player = "White shirt and jeans.", partner = "Blue shirt." } }
    local choice, accepted = nil, 0
    local function pickOutfit(key, wear)
        choice, accepted = wear, accepted + 1
        assert(key == offered.id)
    end
    assert(UI.openSetup({ offered }, offered.id, pickOutfit, cancel, pad))
    dialog = UI.setupWindow()
    F.frame()
    local title = "  " .. string.char(8211) .. "  " .. offered.label
    check(#dialog.lfRows == 3 and dialog:picked().wear == false
        and dialog:picked().label == "Keep my clothes" .. title
        and dialog.lfRows[3].label == "Wear story outfit" .. title,
        "both clothing choices are explicit and the first keeps my clothes")
    check(drawn("Your optional outfit") and drawn("White shirt and jeans.")
        and drawn("Your partner's outfit") and drawn("Blue shirt."),
        "a short screen previews both looks before changing anything")
    press(Joypad.DPadDown)
    check(dialog:picked().wear and accepted == 0, "highlighting an outfit gives no consent")
    press(Joypad.AButton)
    check(accepted == 1 and choice == true and pad.focus == map, "controller confirms the optional outfit")
    assert(UI.openSetup({ offered }, offered.id, pickOutfit, cancel, pad, true))
    dialog = UI.setupWindow()
    check(dialog:picked().wear == true, "reopening the same draft highlights its chosen outfit")
    F.key(Keyboard.KEY_UP)
    F.key(Keyboard.KEY_RETURN)
    check(accepted == 2 and choice == false and not UI.setupWindow(), "keyboard can revoke consent")
    assert(show(FRIENDS))
    dialog = UI.setupWindow()
    map:setVisible(false)
    F.frame()
    check(not UI.setupWindow() and pad.focus == nil and confirmed == 3 and cancelled == 3,
        "leaving the map silently drops the dialog and its focus")
    dialog:answer()
    map:setVisible(true)
    assert(show(FRIENDS))
    MainScreen.instance.mapSpawnSelect = nil
    UI.setupWindow():answer()
    check(not UI.setupWindow() and confirmed == 3 and cancelled == 3, "a stale map cannot commit before the next render")
    map:removeFromUIManager()
    pad.inMainMenu = false
    MainScreen.instance.inGame = true
    MainScreen.instance:setVisible(false)
    getGameSpeed, setGameSpeed, getSpecificPlayer = speed, change, specific
    S.current, S.offer, S.choose = current, offer, choose
    check(saved == prior and state() == "waiting" and #ran == 0 and #F.speeds == 0 and #F.manager == 0,
        "setup never answers the running world, starts a callback or changes speed")
end
setupChecks()

-- A choice can become unavailable after the player edits Sandbox options.
limit = 2
session(nil)
UI.explainRejection(CROWD)
UI.update()
F.frame()
local retry = "Your story couldn't start. Choose another story or start on your own."
check(drawn(retry) and window():picked() and window():picked().id == CROWD and not window().lfButton.enable
    and detailText():find("This story brings 4 people. Your companion limit is 2.", 1, true),
    "the fallback immediately explains the disabled draft")
window():answer()
check(state() == "waiting" and #ran == 0, "an explanation cannot start the refused story")
session(nil)
UI.explainRejection(FRIENDS)
UI.update()
F.frame()
check(drawn(retry) and not window():picked() and not window().lfButton.enable,
    "a changed but eligible draft must be chosen again")
session(nil)
UI.explainRejection("removed:other")
UI.update()
F.frame()
check(drawn(retry) and not window():picked(), "a removed story cannot select its old row")
open()
check(not drawn(retry) and not window():picked(), "the fallback hint cannot cross into the next world")
UI.reset()

-- A site is a localized label on an offer. Its geometry stays outside the UI.
local function siteChecks()
    local house = "North Muldraugh, two-storey house"
    local travel = "You may travel briefly to this house while we check it. If you can't start there, you'll return to your regular starting location."
    local function details(row)
        local lines = {}
        for _, part in ipairs(row.detail) do lines[#lines + 1] = part.text end
        return table.concat(lines, " ")
    end
    session(nil)
    local offers = S.offer()
    offers[2].site = house
    translated[house] = "This label was already translated"
    F.screen = { width = 960, height = 360 }
    local map = F.setupMap()
    local answer
    assert(UI.openSetup(offers, NURSE, function(id) answer = id end, function() end))
    F.frame()
    local dialog = UI.setupWindow()
    local row = dialog:picked()
    check(row.site == house and not offers[2].travel and not offers[2].detail, "the setup copies the site without editing the offer")
    check(details(row):find("1 person joins you. " .. house .. " " .. travel, 1, true)
        and row.travel == travel, "the chosen house has its own travel and fallback paragraph")
    check(not dialog.lfRows[1].site and not dialog.lfRows[1].travel and not dialog.lfRows[2].travel,
        "normal play and site-free stories promise no travel")
    check(row.detailHeight > dialog.lfDetail:getHeight() and F.key(Keyboard.KEY_NEXT)
        and dialog.lfDetail:getYScroll() < 0 and dialog.lfButton.enable, "a low screen can page the site and still choose")
    check(F.key(Keyboard.KEY_RETURN) and answer == NURSE and not UI.setupWindow(), "the site keeps the original story ID")
    map:removeFromUIManager()
    MainScreen.instance.mapSpawnSelect = nil
    MainScreen.instance.inGame = true
    MainScreen.instance:setVisible(false)
    F.screen = { width = 1280, height = 720 }
    local offer, reason = S.offer
    S.offer = function()
        return { { id = NURSE, people = 1, label = "The Last Nurse", description = "She kept the clinic open.",
            site = house, reason = reason } }
    end
    UI.update()
    pick(1)
    check(window().lfButton.enable and detailText():find(house .. " " .. travel, 1, true),
        "the in-world offer also explains travel and the regular starting location")
    local scenarios = {
        { "home_not_a_house", "This house or room is missing from the map." },
        { "site_interrupted", "The house check was interrupted." },
        { "home_unloaded", "The whole house couldn't be loaded." },
        { "site_occupied", "This house is occupied or reserved." },
        { "home_protected", "This house is occupied or reserved." },
        { "site_explored", "There are signs of activity in this house." },
        { "site_stash", "There are signs of activity in this house." },
        { "site_barricaded", "There's no clear starting spot or safe way out." },
        { "home_inaccessible", "There's no clear starting spot or safe way out." },
        { "site_toxic", "It's dangerous inside this house." },
        { "site_unsafe", "We couldn't confirm that this house is safe." },
        { "site_claim_probe_limit", "We couldn't confirm that this house is safe." },
        { "home_unknown", "We couldn't confirm that this house is safe." },
    }
    for _, sample in ipairs(scenarios) do
        UI.dismiss()
        reason = sample[1]
        UI.explainRejection(NURSE)
        UI.update()
        F.frame()
        local message = sample[2] .. " Choose another story or normal play."
        check(window():picked().joins == message and not window().lfButton.enable and detailText():find(message, 1, true),
            "a refused house explains " .. reason)
        window():answer()
        check(state() == "waiting" and #ran == 0, "the refused house cannot be confirmed")
    end
    UI.dismiss()
    reason = "companion_limit_reached"
    UI.explainRejection(NURSE)
    UI.update()
    F.frame()
    check(window():picked().joins:find("Your companion limit is", 1, true), "a site does not hide the capacity reason")
    S.offer, translated[house] = offer, nil
    UI.reset()
end

local function coverChecks()
    session(nil)
    local heading = "Checking the house..."
    local returning = "Returning to your starting location..."
    local house = "North Muldraugh, two-storey house"
    local function checkScreen(panel)
        local bottom, dark, lines = 0, false, 0
        for _, item in ipairs(F.drawn) do
            if item.owner == panel then
                if item.text then
                    local width = getTextManager():MeasureStringX(item.font, item.text)
                    check(item.x >= 0 and item.x + width <= F.screen.width and item.y >= bottom, "cover text fits without overlap")
                    bottom, lines = item.y + getTextManager():getFontHeight(item.font), lines + 1
                elseif item.x == 0 and item.y == 0 and item.width == F.screen.width and item.height == F.screen.height
                    and item.alpha == 1 and item.color[1] < .2 and item.color[2] < .2 and item.color[3] < .2 then
                    dark = true
                end
            end
        end
        check(dark and lines > 0 and bottom <= F.screen.height and panel:getWidth() == F.screen.width
            and panel:getHeight() == F.screen.height, "the dark cover fills the whole screen")
    end
    local speed, change, specific, current = getGameSpeed, setGameSpeed, getSpecificPlayer, S.current
    local function forbidden() error("the cover must leave the clock, player and running story alone") end
    getGameSpeed, setGameSpeed, getSpecificPlayer, S.current = forbidden, forbidden, forbidden, forbidden
    UI.returning()
    UI.hideSite()
    check(#F.manager == 0, "there is no return cover without a site check")
    UI.showSite(house)
    UI.update()
    F.frame()
    check(#F.manager == 1 and not window() and F.manager[1].alwaysOnTop and F.top == F.manager[1],
        "the cover alone is above the running world")
    local panel = F.manager[1].owner
    check(drawn(heading) and drawn(house) and panel.activeWhilePaused, "the cover identifies the house during the check")
    checkScreen(panel)
    check(F.click(1, 1) and F.rightClick(1279, 719) and F.wheel(40, 40, 1), "the cover blocks all clicks and world zoom")
    F.menuKey = Keyboard.KEY_TAB
    check(F.key(Keyboard.KEY_E) and not F.key(Keyboard.KEY_ESCAPE) and not F.key(Keyboard.KEY_TAB), "Escape and the bound menu key pass")
    F.menuKey = Keyboard.KEY_ESCAPE
    UI.showSite("Another location")
    F.frame()
    check(#F.manager == 1 and F.manager[1].owner == panel and drawn("Another location") and not drawn(house),
        "a replacement check reuses the panel and refreshes its name")
    F.screen = { width = 720, height = 320 }
    F.line, F.letter = 32, 16
    UI.showSite("A long location name beyond the old church road")
    F.frame()
    checkScreen(panel)
    UI.returning()
    F.frame()
    check(drawn(returning) and not drawn(heading) and #F.drawn == 2, "the return replaces both the checking text and the destination")
    checkScreen(panel)
    translated.UI_SC_Story_SiteReturning = "Returning now"
    UI.returning()
    F.frame()
    check(drawn("Returning now"), "the cover uses translated text")
    F.screen = { width = 480, height = 320 }
    translated.UI_SC_Story_SiteReturning = "We are returning to the starting point you picked"
    UI.returning()
    F.frame()
    local parts = {}
    for _, part in ipairs(F.drawn) do if part.text then parts[#parts + 1] = part.text end end
    check(#parts > 1 and table.concat(parts, " ") == translated.UI_SC_Story_SiteReturning,
        "a long translated heading wraps on a narrow screen")
    checkScreen(panel)
    translated.UI_SC_Story_SiteReturning = nil
    getGameSpeed, setGameSpeed, getSpecificPlayer, S.current = speed, change, specific, current
    check(#F.speeds == 0 and F.speed == 1 and state() == "waiting" and #ran == 0, "the cover leaves world state untouched")
    F.pressMenuKey()
    check(MainScreen.instance:isVisible() and not panel:isVisible(), "the stock menu can hide the cover")
    F.pressMenuKey()
    check(not MainScreen.instance:isVisible() and panel:isVisible(), "the cover survives returning from the menu")
    F.line, F.letter = 15, 7
    F.screen = { width = 1280, height = 720 }
    local speedCalls = #F.speeds
    UI.hideSite()
    UI.hideSite()
    check(#F.manager == 0 and #F.speeds == speedCalls, "closing a cover twice leaves input and time alone")
    UI.update()
    check(window() and window().lfList.selected == -1, "the waiting story window can return after the cover closes")
    UI.dismiss()
    UI.showSite(house)
    UI.reset()
    check(#F.manager == 0 and not window(), "reset removes an unfinished cover")
end
siteChecks()
coverChecks()

print("scenario_ui_harness: " .. tostring(checks) .. " checks passed")
