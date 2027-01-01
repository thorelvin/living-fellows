-- SPDX-License-Identifier: MIT
local F, S = SCENARIO_SETUP, LivingFellows.ScenarioSetup
local checks = 0
local function check(value, message)
    checks = checks + 1
    assert(value, "scenario setup check " .. checks .. ": " .. message)
end
local function show()
    F.play = F.main.soloScreen:clickPlay("play")
    F.visible = F.map:setVisible(true)
    return F.map.child
end
local function choose()
    local window = F.window
    F.window = nil
    window.choose("author:one")
end
local function start()
    F.map:clickNext()
    return F.main.charCreationMain:initPlayer()
end
local function accept(reverse)
    if reverse then S.bindWorld(true) S.initWorld() else S.initWorld() S.bindWorld(true) end
end

for _, mode in ipairs({ "APOCALYPSE", "OUTBREAK", "RISING", "EXTINCTION", "SANDBOX" }) do
    local map = F.menu(mode)
    if mode == "SANDBOX" then map.previousScreen = "WorldSelect" end
    local button = show()
    check(F.play == "play" and F.visible == "visible" and button and button.visible
        and button.title:find("Normal play", 1, true), mode .. " offers Normal without changing stock returns")
    check(button.title:find("Choose a story", 1, true) and button.textColor.r > button.textColor.b, "and the button says what it is for")
    button.click()
    check(F.window.rows == F.rows and F.window.id == nil, mode .. " opens a fresh preview")
    choose()
    check(button.title:find("Safe house", 1, true) and start() == F.main.desc and F.world.name == "Trip",
        mode .. " keeps the stock character and sanitized world")
    accept(mode == "OUTBREAK")
    check(F.calls == 0, mode .. " does nothing before runtime")
    MainScreen.instance = { inGame = true }
    S.apply(true)
    S.apply(true)
    check(F.calls == 1 and F.answer.rows == F.rows and F.answer.id == "author:one" and not F.failure
        and map.child == nil and map.clickNext == F.original, mode .. " applies once after loading and restores the map")
end

local function clothingChoice(change)
    F.menu()
    local button = show()
    F.rows[1].outfit = {}
    button.click()
    local window = F.window
    F.window = nil
    window.choose("author:one", true)
    check((button.tooltip or button.title):find("Wear " .. F.rows[1].label, 1, true), "the location screen shows the chosen look")
    button.click()
    local reopened = F.window
    F.window = nil
    check(reopened.wear == true and reopened.id == "author:one", "the same draft remembers explicit consent")
    if change then
        reopened.choose("author:one", false)
        check((button.tooltip or button.title):find("Keep " .. F.rows[1].label, 1, true), "the map now shows the ordinary outfit")
    else
        reopened.close()
    end
    start()
    accept()
    S.apply(true)
    S.apply(true)
    check(F.calls == 1 and F.answer.id == "author:one" and F.answer.wear == (not change),
        "only the final consent reaches this new character")
end
clothingChoice(false)
clothingChoice(true)

local function standard()
    F.menu()
    show().click()
    choose()
end
F.menu()
show()
start()
accept()
S.apply(true)
check(F.calls == 1 and F.answer.id == nil, "leaving Normal selected answers without opening the window")
standard()
start()
accept()
F.refuse = true
S.apply(true)
S.apply(true)
check(F.calls == 1 and F.failure and F.failure[2] == "scenario_not_found" and F.rejectedId == "author:one", "a rejected choice is reported once without retry")

local function blocked(name, edit)
    F.menu()
    edit()
    local button = show()
    start()
    accept()
    S.apply(true)
    check(not button and F.calls == 0 and not F.failure, name .. " leaves stock setup alone")
end
for _, flag in ipairs({ "client", "server", "demo", "tutorial", "challenge", "empty" }) do
    blocked(flag, function() F[flag] = true end)
end
blocked("challenge row", function() F.main.soloScreen.selectedItem.data.challenge = true end)
blocked("arrow", function() F.main.soloScreen.selectedItem.data.arrowButton = true end)
blocked("other mode", function() F.main.soloScreen.selectedItem.data.mode = "OTHER" end)
blocked("different mode", function() F.world.mode = GameMode.OUTBREAK end)
blocked("load screen", function() F.map.previousScreen = "LoadGameScreen" end)
blocked("existing world", function() F.main.createWorld = false end)
blocked("in game", function() F.main.inGame = true end)
blocked("no map", function() F.main.mapSpawnSelect = nil end)

-- Change one link at a time while all other launch facts stay identical.
local function stale(name, edit)
    standard()
    edit()
    S.apply(true)
    check(F.calls == 0 and not F.failure, "ignores " .. name)
end
stale("Back", function() F.map:clickBack() start() accept() end)
stale("blank name", function() F.name = "!" start() accept() end)
stale("missing region", function() F.map.selectedRegion = nil start() accept() end)
stale("different region", function() F.map:clickNext() F.map.selectedRegion = {} F.main.charCreationMain:initPlayer() accept() end)
stale("missing descriptor", function() F.main.desc = nil start() accept() end)
stale("another character", function() start() F.main.desc = {} accept() end)
stale("another menu", function() start() MainScreen.instance = {} accept() end)
stale("another map", function() start() F.world.map = "Elsewhere" accept() end)
stale("another mode", function() start() F.world.mode = GameMode.OUTBREAK accept() end)
stale("another world", function() start() accept() F.world.name = "Retry" end)
stale("load instead of create", function() start() S.initWorld() S.bindWorld(false) end)
stale("init only", function() start() S.initWorld() end)
stale("creation only", function() start() S.bindWorld(true) end)
stale("duplicate init", function() start() S.initWorld() accept() end)
stale("duplicate creation", function() start() accept() S.bindWorld(true) end)
stale("no Play", function() F.map:clickNext() accept() end)
stale("no Next", function() F.main.charCreationMain:initPlayer() accept() end)
stale("same-name retry", function() start() show() accept() end)
stale("menu reset", function() start() accept() S.install() end)
stale("failed runtime", function() start() accept() S.apply(false) end)

local map = F.menu()
local button = show()
local function key() S.key(Keyboard.KEY_S) end
map.textEntry.focused = true
key()
check(not F.window, "typing the name keeps S")
map.textEntry.focused, map.seedTextBox.focused = false, true
key()
check(not F.window, "typing the seed keeps S")
map.seedTextBox.focused, F.keyboard = false, true
key()
check(not F.window, "the on-screen keyboard keeps S")
F.keyboard, F.modal = false, true
key()
check(not F.window, "a modal keeps S")
F.modal = false
S.key(Keyboard.KEY_RETURN)
check(not F.window, "only S opens the window")
key()
local prior = F.window
key()
check(prior and F.window == prior and not map:clickNext() and not F.world.name
    and not map:onKeyRelease(Keyboard.KEY_ESCAPE), "an open window owns input")
choose()
check(not map:onKeyRelease(Keyboard.KEY_RETURN) and not map:onKeyRelease(Keyboard.KEY_ESCAPE), "no key leaks after closing")
SC_TEST_CLOCK = SC_TEST_CLOCK + 200
check(map:onKeyRelease(Keyboard.KEY_RETURN) == Keyboard.KEY_RETURN, "the map gets Enter back")
local list, other = map.listbox, {}
F.pad = { focus = list }
list.ISButtonY = other
map:prerender()
check(list.ISButtonY == other, "another Y binding survives")
list.ISButtonY = nil
check(map:prerender() == "draw" and list.ISButtonY == button and not button.title:find("[S]", 1, true),
    "the focused list gets Y without a keyboard hint")
button.click()
map:prerender()
check(F.window.pad == F.pad and F.window.id == "author:one" and not list.ISButtonY, "the window takes the pad")
map:clickBack()
check(not F.window and not button.visible, "Back dismisses the setup window and button")
show()
prior.choose("author:one")
check(button.title:find("Normal play", 1, true), "stale callbacks cannot edit a new draft")
map.width = 380
map:prerender()
check(button.visible and button.tooltip and button.x > 100 and button.x + button.width < map.width - 100,
    "the compact caption stays clear of navigation")
map.width = 300
map:prerender()
start()
accept()
S.apply(true)
check(not button.visible and F.calls == 0, "no usable gap leaves the in-world fallback")

map = F.menu()
show()
local wrapped = map.clickNext
local function later(self) return wrapped(self) end
map.clickNext, map.listbox.ISButtonY = later, other
S.reset()
check(map.clickNext == later and map:clickNext() == "next" and map.listbox.ISButtonY == other,
    "reset leaves subsequent hooks and pad controls intact")
F.menu()
F.map.nextButton = nil
show()
check(F.failure and not F.map.child and F.map.clickNext == F.original, "a broken screen retires partial hooks")
F.menu()
F.map.listbox = nil
S.install()
check(not show() and F.map.clickNext == F.original, "a missing list prevents installation")
-- Back to WorldSelect returns to the location screen directly. No
-- second Solo click is made, and a previous map's choice must be gone.
local function anotherMap()
    local map = F.menu()
    map.previousScreen = "WorldSelect"
    local button = show()
    button.click()
    choose()
    local first = F.rows
    check(map:clickBack() == "back" and not button.visible, "Back to WorldSelect hides the story button")
    F.world.map, map.selectedRegion = "Another map", {}
    map:setVisible(true)
    check(F.previewed == 2 and first ~= F.rows and button.visible and button.title:find("Normal play", 1, true),
        "returning from WorldSelect starts a fresh Normal selection")
    return button
end
anotherMap()
start()
accept()
S.apply(true)
check(F.calls == 1 and F.answer.id == nil, "the second map keeps Normal by default")
anotherMap().click()
choose()
start()
accept()
S.apply(true)
check(F.calls == 1 and F.answer.rows == F.rows and F.answer.id == "author:one", "the second map owns its new selection")
map = F.menu()
show()
map:clickBack()
map:setVisible(true)
check(not map.child.visible and F.previewed == 1, "returning from Solo needs a new Play click")
map = F.menu()
show()
map.listbox = nil
S.reset()
check(not map.child and map.clickNext == F.original, "a list removed by another hook still allows cleanup")

print("SCENARIO_SETUP_PASS checks=" .. checks)
