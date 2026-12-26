-- SPDX-License-Identifier: MIT
-- API 1.4 step Q5b: the add-on conversation window (SCAddonDialogueUI) over
-- the real conversation model, LF's real SCPositioning and the public
-- facade. The window's own drawing is the fixture's; the live
-- -DialogueProbe opens the real one.

local SC = LivingFellows
local API, Host, Dialogue, Positioning, UI = SC.API, SC.ApiHost, SC.AddonDialogue, SC.Positioning, SC.AddonDialogueUI
local U = SC.GameplayUtil
local F = ADDON_DIALOGUE_UI
local checks = 0
function require() return true end

local function check(value, message)
    checks = checks + 1
    assert(value, "dialogue window check " .. tostring(checks) .. ": " .. message)
end

SC.Scheduler = { setEnabled = function() return true end }
local clock = 100000
U.nowMs = function() return clock end
U.position = function(value) if type(value) == "table" and value.x then return value.x, value.y, value.z end end
U.isDead = function(value) return type(value) == "table" and value.dead == true end
U.isValidActor = function(value) return type(value) == "table" and value.x ~= nil and not value.removed end
U.stop = function() return true end
U.move = function() return true end
SC.Navigation = { conversationAccess = function() return true end }

local function body(x, y, forename, surname)
    local actor = { x = x, y = y, z = 0 }
    function actor:getVehicle() return nil end
    function actor:getDescriptor()
        return { getForename = function() return forename end, getSurname = function() return surname end }
    end
    return actor
end
local player = body(10.5, 10.5, "Player", "One")
function getSpecificPlayer() return player end

local records, snapshots = {}, {}
local function person(id, fields, forename, surname)
    local record = { id = id, actor = body(12.5, 10.5, forename, surname), runtime = {} }
    for key, value in pairs(fields) do record[key] = value end
    records[id] = record
    return record
end
SC.Registry = {
    byId = function(id) return records[id] end,
    isActive = function(actor, id) return records[id] ~= nil and records[id].actor == actor end,
}
SC.PeopleStrangers = {
    source = function(record) return record.source end,
    is = function(record) return record.stranger == true end,
    isFolk = function(record) return record.folk == true end,
    isCampMember = function(record) return record.camp == true end,
}
SC.Senses = { cached = function(actor) return snapshots[actor] end }
SC.Expedition = { isMember = function() return false end }
SC.HomeTrip = { isMemberId = function() return false end }
local lowell = person("sc-lowell", { recruited = true }, "Lowell", "Embry")
local stranger = person("sc-stranger", { source = "ui.a1", stranger = true }, "Beverly", "Kirby")

-- The player's language: none at first, so LF's English line shows.
local translated = {}
function getText(key) return translated[key] or key end

check(Host.preview("1.4"), "the preview opens 1.4")
local addon = assert(API.addon({ id = "ui.a1", name = "Window", version = "1", api = "1.4" }))
local heard = {}
check(addon.events.on("dialogue.closed", function(data) heard[#heard + 1] = data end), "the add-on listens")
local world = { give = true, gave = 0, road = 0, stock = 1 }
local function node(text, choices) return { text = text, choices = choices } end
local long = "I walked from Muldraugh with a broken pack and a dog that would not stop barking at the trees."
check(addon.dialogue.define({ name = "delivery", start = "ask", nodes = {
    ask = node({ "Got a bandage to spare?", long }, {
        { label = "Give a bandage", next = "thanks", run = function()
            if not world.give then return false end
            world.gave = world.gave + 1
            return true
        end },
        { label = "Hidden one", next = "road", available = function() return false end },
        { label = "Ask about the road", next = "road", run = function() world.road = world.road + 1; return true end },
        { label = "Trade a tin", next = "thanks", available = function() return world.stock > 0 end },
        { label = "Not now", close = true },
    }),
    thanks = node("Thanks. I won't forget it.", { { label = "Goodbye", close = true } }),
    road = node("Stay off Route 9.", { { label = "Back", next = "ask" }, { label = "Leave", close = true } }),
} }) == true, "a conversation is defined")
-- The longest step the rules allow: four 189-byte lines and eight
-- 189-byte choices.
local widest = string.rep("word ", 37) .. "end"
local crowded = {}
for index = 1, 8 do crowded[index] = { label = widest:sub(1, 188) .. tostring(index), close = true } end
check(addon.dialogue.define({ name = "crowded", start = "a", nodes = {
    a = node({ widest, widest, widest, widest }, crowded),
} }) == true, "the longest step is defined")
-- A short step, then a tall one that no longer fits where the window sits.
check(addon.dialogue.define({ name = "grows", start = "a", nodes = {
    a = node("Short.", { { label = "More", next = "b" } }),
    b = node({ widest, widest, widest }, { crowded[1], crowded[2], crowded[3] }),
} }) == true, "a growing conversation is defined")
SC.State = SC.State or {}
SC.State.active = false
check(Host.seal(), "the add-on seals")
SC.State.active = true
local delivered
Host.startRuntime({
    lowestStockPriority = function() return 2 end,
    register = function(_, _, _, callback) delivered = callback; return true end,
    unregister = function() delivered = nil; return true end,
}, { preciseNowMs = function() return 0 end })
local function drain()
    for _ = 1, 20 do
        if not delivered then return end
        local _, _, more = delivered(nil, 1000)
        if not more then return end
    end
end
local function lastClosed(reason, name)
    drain()
    local last = heard[#heard]
    return last ~= nil and last.reason == reason and last.name == (name or "delivery")
end

local function arrive(record)
    record.actor.x, record.actor.y = player.x + 1.5, player.y
    return Positioning.updateConversation(record.actor, {})
end
local function rows(window)
    local list = {}
    for _, row in ipairs(window.lfRows) do list[#list + 1] = row.text end
    return list
end
local function buttonText(button) return table.concat(button.lfLines, " ") end
local function buttons(window)
    local list = {}
    for _, button in ipairs(window.lfButtons) do list[#list + 1] = buttonText(button) end
    return table.concat(list, "|")
end
local function childCount(window, class)
    local count = 0
    for _, child in ipairs(window.children) do
        if getmetatable(child) == class then count = count + 1 end
    end
    return count
end
local function clickLabel(window, label)
    for _, button in ipairs(window.lfButtons) do
        if buttonText(button) == label then return button:forceClick() end
    end
    error("no button " .. label)
end
local function measure(text) return #text * 7 end
local function fits(window)
    if window:getY() < 0 or window:getY() + window:getHeight() > F.screen.height then return false end
    if window:getX() < 0 or window:getX() + window:getWidth() > F.screen.width then return false end
    for _, row in ipairs(window.lfRows) do
        if measure(row.text) > window:getWidth() - 24 then return false end
    end
    for _, button in ipairs(window.lfButtons) do
        if button.y + button.height > window:getHeight() or button.height < #button.lfLines * 15 + 10 then return false end
        for _, line in ipairs(button.lfLines) do
            if measure(line) > button.width - 10 then return false end
        end
    end
    return true
end

-- Wrapping on its own.
local wrap = SC.UIFormat.wrap
local wrapped = wrap("one two three four", 70, measure)
check(#wrapped == 2 and wrapped[1] == "one two" and wrapped[2] == "three four", "words fill lines up to the width")
local cut = wrap("a " .. string.rep("x", 20) .. " b", 50, measure)
check(table.concat(cut, "|") == "a|xxxxxxx|xxxxxxx|xxxxxx|b", "a word wider than a line is cut where the line is full")
check(#wrap("abc", 1, measure) == 3, "one letter a line at the least")
check(#wrap("", 50, measure) == 1, "an empty line is one empty row")

-- Walking over: no window until the person has arrived.
check(UI.window() == nil, "no window before a conversation")
check(addon.dialogue.open("sc-lowell", "delivery") == true, "the conversation opens")
check(UI.window() == nil, "no window while the person walks over")
arrive(lowell)
local window = UI.window()
check(window ~= nil and F.inManager(window) and window:isVisible(), "the window appears when the person arrives")
check(window.title == "Lowell Embry", "the title is the person's name")
check(window.wantKeys == true and window.resizable == false, "the window takes keys and does not resize")
check(window.closeButton:isVisible() and not window.pinButton:isVisible() and not window.collapseButton:isVisible(),
    "the title bar keeps only the X")
check(window.onTop == true and window.alwaysOnTop == true, "the window comes to the top and stays above LF's panel")
local text = rows(window)
check(text[1] == "Got a bandage to spare?" and #text >= 3, "the first line, then the long line wrapped")
check(table.concat(text, " ", 2) == long, "the wrapped rows keep every word of the long line in order")
check(buttons(window) == "Give a bandage|Ask about the road|Trade a tin|Not now", "one button per visible choice, in order")
check(window:getWidth() == 440 and window:getX() == (1280 - 440) / 2, "the usual width, centred")
check(window:getY() == F.screen.height - window:getHeight() - 140, "placed low on the screen")
check(fits(window), "everything fits inside the window and the screen")
for index = 2, #window.lfButtons do
    local above = window.lfButtons[index - 1]
    check(window.lfButtons[index].y >= above.y + above.height, "button " .. index .. " sits below the one before")
end
check(window.lfButtons[1].y > window.lfRows[#window.lfRows].y, "the first button is below the last row")
-- What is drawn: every row in the window, every label line on its button.
F.drawn = {}
window:render()
for _, button in ipairs(window.lfButtons) do button:render() end
local drawn = {}
for _, entry in ipairs(F.drawn) do drawn[#drawn + 1] = entry.text end
local expected = {}
for _, row in ipairs(window.lfRows) do expected[#expected + 1] = row.text end
for _, button in ipairs(window.lfButtons) do
    for _, line in ipairs(button.lfLines) do expected[#expected + 1] = line end
end
check(table.concat(drawn, "|") == table.concat(expected, "|"), "the rows and the choice labels are drawn")
check(F.drawn[1].owner == window and F.drawn[#F.drawn].owner == window.lfButtons[#window.lfButtons],
    "rows are drawn on the window and labels on their buttons")

-- Moving through the steps reuses the window.
local first = window.lfButtons[1]
local placedAt = window:getY()
clickLabel(window, "Ask about the road")
check(world.road == 1 and UI.window() == window, "a click runs the choice and keeps the same window")
check(rows(window)[1] == "Stay off Route 9." and buttons(window) == "Back|Leave", "the next step is drawn")
check(childCount(window, getmetatable(first)) == 2, "the last step's buttons are gone")
check(window:getY() == placedAt, "the window stays where it was")
check(select(2, first:forceClick()) == "stale" and world.gave == 0, "an old button from the last step does nothing")
clickLabel(window, "Back")
check(buttons(window) == "Give a bandage|Ask about the road|Trade a tin|Not now", "Back returns to the first step")

-- The world changing after the window was drawn: the tin is gone when the
-- player clicks, so the step is drawn again without it and nothing moves.
world.stock = 0
clickLabel(window, "Trade a tin")
check(buttons(window) == "Give a bandage|Ask about the road|Not now" and rows(window)[1] == "Got a bandage to spare?",
    "a choice no longer available when clicked is dropped from the redrawn step")
world.stock = 1
clickLabel(window, "Ask about the road")
clickLabel(window, "Back")
check(buttons(window) == "Give a bandage|Ask about the road|Trade a tin|Not now", "it comes back when available again")

-- A refusal shows LF's line, in its own colour, until the next click.
world.give = false
clickLabel(window, "Give a bandage")
local refusal = window.lfRows[#window.lfRows]
check(refusal.text == "You can't do that now." and refusal.color ~= window.lfRows[1].color,
    "a turned-down choice shows the refusal line in its own colour")
check(buttons(window) == "Give a bandage|Ask about the road|Trade a tin|Not now", "the same step stays")
translated.UI_SC_Dialogue_Refused = "Translated refusal."
clickLabel(window, "Give a bandage")
check(window.lfRows[#window.lfRows].text == "Translated refusal.", "the refusal line follows the player's language")
translated.UI_SC_Dialogue_Refused = nil
world.give = true
clickLabel(window, "Give a bandage")
check(world.gave == 1 and rows(window)[1] == "Thanks. I won't forget it.", "a granted choice moves on")
for _, row in ipairs(window.lfRows) do
    check(row.text ~= "You can't do that now.", "the refusal line is gone after the next click")
end
clickLabel(window, "Goodbye")
check(UI.window() == nil and not F.inManager(window) and window.removed and not window:isVisible(),
    "a closing choice hides and removes the window")
check(lastClosed("finished"), "the add-on hears finished")

-- Escape and the X close it as the player.
check(addon.dialogue.open("sc-lowell", "delivery") == true, "it opens again")
arrive(lowell)
window = UI.window()
check(window:isKeyConsumed(Keyboard.KEY_ESCAPE) and not window:isKeyConsumed(Keyboard.KEY_RETURN),
    "the window keeps Escape and nothing else")
window:onKeyRelease(Keyboard.KEY_RETURN)
check(UI.window() == window, "another key leaves it open")
window:onKeyRelease(Keyboard.KEY_ESCAPE)
check(UI.window() == nil and not F.inManager(window), "Escape closes the window")
check(lastClosed("player") and not Dialogue.isOpen(), "the add-on hears player")
check(addon.dialogue.open("sc-lowell", "delivery") == true, "it opens again")
arrive(lowell)
window = UI.window()
window.closeButton:forceClick()
check(UI.window() == nil and lastClosed("player"), "the X closes it as the player")

-- The model ending it takes the window: the player walks off.
check(addon.dialogue.open("sc-lowell", "delivery") == true, "it opens again")
arrive(lowell)
window = UI.window()
player.x = player.x + 20
Dialogue.pulse()
check(UI.window() == nil and not F.inManager(window) and lastClosed("distance"), "walking away closes the window")
player.x = player.x - 20
-- So does a click after walking away, without running the choice.
check(addon.dialogue.open("sc-lowell", "delivery") == true, "it opens again")
arrive(lowell)
window = UI.window()
player.x = player.x + 20
clickLabel(window, "Ask about the road")
check(world.road == 2 and UI.window() == nil and lastClosed("distance"), "a click after walking away closes it unrun")
player.x = player.x - 20
-- And danger.
check(addon.dialogue.open("sc-lowell", "delivery") == true, "it opens again")
arrive(lowell)
snapshots[lowell.actor] = { threatCount = 1 }
Dialogue.pulse()
snapshots[lowell.actor] = nil
check(UI.window() == nil and lastClosed("danger"), "danger closes the window")
-- A reload tears it down without an event.
check(addon.dialogue.open("sc-lowell", "delivery") == true, "it opens again")
arrive(lowell)
window = UI.window()
local count = #heard
Dialogue.reset()
drain()
check(UI.window() == nil and not F.inManager(window) and #heard == count, "a reload removes the window silently")
-- A window left behind by a conversation that went without a word goes
-- on its next frame; its X then just removes it.
check(addon.dialogue.open("sc-lowell", "delivery") == true, "it opens again")
arrive(lowell)
window = UI.window()
local isOpen = Dialogue.isOpen
Dialogue.isOpen = function() return false end
window:prerender()
Dialogue.isOpen = isOpen
check(UI.window() == nil and not F.inManager(window), "a window without a conversation removes itself")
Dialogue.close()
drain()
check(addon.dialogue.open("sc-lowell", "delivery") == true, "it opens again")
arrive(lowell)
window = UI.window()
local close = Dialogue.close
Dialogue.close = function() return false end
Dialogue.isOpen = function() return false end
window.closeButton:forceClick()
Dialogue.close, Dialogue.isOpen = close, isOpen
check(UI.window() == nil, "the X removes a window whose conversation is already gone")
Dialogue.close()
drain()
-- While the model will not close (inside the add-on's code), the X waits.
check(addon.dialogue.open("sc-lowell", "delivery") == true, "it opens again")
arrive(lowell)
window = UI.window()
Dialogue.close = function() return false end
window.closeButton:forceClick()
Dialogue.close = close
check(UI.window() == window and Dialogue.isOpen(), "the X leaves an open conversation that cannot close yet")
window.closeButton:forceClick()
check(UI.window() == nil and lastClosed("player"), "the next X closes it")

-- Strangers get their own name.
check(addon.dialogue.open("sc-stranger", "delivery") == true, "a stranger's conversation opens")
arrive(stranger)
check(UI.window().title == "Beverly Kirby", "a stranger's window has the stranger's name")
UI.window():onKeyRelease(Keyboard.KEY_ESCAPE)
drain()

-- The longest step: wider, still on the screen, nothing cut off.
check(addon.dialogue.open("sc-lowell", "crowded") == true, "the longest step opens")
arrive(lowell)
window = UI.window()
check(#window.lfButtons == 8 and window:getWidth() > 440 and window:getWidth() <= 760, "a step too tall grows wider")
check(window:getX() == (1280 - window:getWidth()) / 2 and fits(window), "the wide window is centred and everything fits")
local plan = UI.plan(Dialogue.current(), 16, 15, measure, 1280, 720)
check(plan.height <= 720 - 40, "the widest layout fits a 720-pixel-high screen")
check(UI.plan(Dialogue.current(), 16, 15, measure, 700, 720).width == 660, "on a narrow screen it grows only to the margin")
window:onKeyRelease(Keyboard.KEY_ESCAPE)
check(lastClosed("player", "crowded"), "the longest step closes")
-- Placed low for a short step, the window moves up when a taller one
-- would run off the bottom of the screen.
check(addon.dialogue.open("sc-lowell", "grows") == true, "a growing conversation opens")
arrive(lowell)
window = UI.window()
local lowAt = window:getY()
check(lowAt == F.screen.height - window:getHeight() - 140, "the short step sits low")
clickLabel(window, "More")
check(window:getY() < lowAt and window:getY() + window:getHeight() <= F.screen.height and fits(window),
    "the taller step moves the window up to stay on the screen")
window:onKeyRelease(Keyboard.KEY_ESCAPE)
check(lastClosed("player", "grows"), "the growing conversation closes")

-- A gamepad: the window takes the focus, lists the choices, A picks and B
-- closes; the focus goes back to the game.
JoypadState.players[1] = {}
local pad = JoypadState.players[1]
check(addon.dialogue.open("sc-lowell", "delivery") == true, "it opens with a gamepad")
check(pad.focus == nil, "no focus while the person walks over")
arrive(lowell)
window = UI.window()
check(pad.focus == window, "the window takes the gamepad's focus")
F.updateFocus()
check(#window.joypadButtons == 4 and window.joypadButtons[2] == window.lfButtons[2], "the choices are the gamepad's rows")
window.joypadIndexY = 2
window:onJoypadDown(Joypad.AButton)
check(world.road == 3 and buttons(window) == "Back|Leave", "A picks the highlighted choice")
check(#window.joypadButtons == 2 and window.joypadButtons[1] == window.lfButtons[1]
    and window.joypadIndexY == 1, "the next step's choices replace the rows, from the top")
window:onJoypadDown(Joypad.BButton)
check(UI.window() == nil and pad.focus == nil and lastClosed("player"), "B closes and gives the focus back")
-- Focus held by something else is left alone when the conversation ends elsewhere.
check(addon.dialogue.open("sc-lowell", "delivery") == true, "it opens with a gamepad again")
arrive(lowell)
local other = {}
pad.focus = other
player.x = player.x + 20
Dialogue.pulse()
player.x = player.x - 20
check(UI.window() == nil and pad.focus == other, "a focus the window no longer holds is not taken away")
drain()
JoypadState.players[1] = nil

print("addon_dialogue_ui_harness: " .. tostring(checks) .. " checks passed")
