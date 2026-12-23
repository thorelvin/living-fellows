-- SPDX-License-Identifier: MIT
-- Disposable clone only. API 1.4 conversations on a real companion. When the
-- run's config asks for this probe, a test add-on registers on the 1.4
-- preview as the game loads and defines a two-node conversation. A staying
-- companion 5 to 9 m away is asked to talk: LF's own Talk approach walks
-- them over, the first node opens on arrival, and they stay and face the
-- player well past LF's five-second hold. One choice runs the add-on's code
-- and moves on, a close choice finishes it, and dialogue.closed says so.
-- From 0.27.460 the run goes through LF's conversation window: it appears
-- on arrival with the companion's name, a screenshot is taken, and its real
-- buttons are clicked. Reopened, the window's X and then Escape close it
-- as the player. Reopened once more, the player steps 20 m away and it
-- closes as distance, taking the window with it.
-- From 0.27.461 a second conversation is a topic: it shows in the real Talk
-- tab under Check in, greys with LF's reason while the player is 20 m off,
-- and opens on a click. Then the add-on's own stranger appears and the same
-- topic is chosen from the real right-click menu. Last, the add-on's own
-- Folk is placed 3 to 5 m away, and a bystander stands on the spot LF would
-- first pick for them to talk from: they must pick another (found live with
-- the stranger left on it, they searched past the 30 s limit). A menu
-- choice of theirs that names a conversation is picked from the real
-- right-click menu: it opens, the Folk walks over, the choice greys while
-- it is open, and they count as met.
local Probe = {}
local CONFIG_FILE = "LivingFellowsHarness/config.ini"
local NAME = "probe"
local FOLK_ID = "live.probe:pike"
local FOLK_CHOICE = "Ask about the Folk probe"

local function configured(key)
    local storage = type(getModStorage) == "function" and getModStorage() or nil
    local reader = storage and storage:reader(CONFIG_FILE)
        or type(getFileReader) == "function" and getFileReader(CONFIG_FILE, true) or nil
    if not reader then return nil end
    local found
    while true do
        local line = reader:readLine()
        if line == nil then break end
        local name, value = string.match(line, "^([%w_]+)=(.*)$")
        if name == key then found = value end
    end
    reader:close()
    return found
end

-- Registration has to happen while the game loads, before add-ons seal.
local addon, registerFailure, defined, defineWhy, topicDefined, topicWhy
local folkTalk, folkTalkWhy, folkDefined, folkWhy
local runs, topicIds = 0, {}
if configured("dialogue_probe") == "true" then
    local SC = LivingFellows
    if SC and SC.ApiHost and SC.API and SC.ApiHost.preview("1.4") then
        local okay, value, reason = pcall(SC.API.addon,
            { id = "live.probe", name = "Live probe", version = "1", api = "1.4" })
        addon = okay and value or nil
        registerFailure = okay and reason or value
        if addon then
            defined, defineWhy = addon.dialogue.define({ name = NAME, start = "hello", nodes = {
                hello = { text = { "Live probe, first line.", "And a second." }, choices = {
                    { label = "Go on", next = "more", run = function() runs = runs + 1; return true end },
                    { label = "Never shown", next = "more", available = function() return false end },
                    { label = "Leave", close = true },
                } },
                more = { text = "Live probe, second node.", choices = { { label = "Done", close = true } } },
            } })
            topicDefined, topicWhy = addon.dialogue.define({ name = "topic", start = "a", nodes = {
                a = { text = "Live probe topic.", choices = { { label = "Leave", close = true } } },
            }, topic = { label = "Ask about the probe", under = "check_in",
                available = function(id) topicIds[#topicIds + 1] = id; return true end } })
            -- An add-on Folk whose menu choice opens a conversation. LF's own
            -- arrivals are off in the run, so it appears only when placed.
            folkTalk, folkTalkWhy = addon.dialogue.define({ name = "folkchat", start = "a", nodes = {
                a = { text = "Live probe Folk.", choices = { { label = "Leave", close = true } } },
            } })
            folkDefined, folkWhy = addon.folk.define({ name = "pike",
                identity = { forename = "Folk", surname = "Tester", gender = "female" },
                appearance = { outfit = "Tourist" }, where = { roadside = true }, moves = "roadside",
                menu = { { name = "chat", label = FOLK_CHOICE, dialogue = "folkchat" },
                    { name = "wave", label = "Wave", run = function() return nil end } } })
        end
    else
        registerFailure = "preview_unavailable"
    end
end

local function disableArrivals(SC)
    local sandbox = type(SandboxVars) == "table" and SandboxVars.LivingFellows
    for option, key in pairs({ EncountersEnabled = "productionEncounterEnabled", FirstMeetingEnabled = "firstMeetingEnabled",
        HouseholdSpawnsEnabled = "factionEnabled", OddballsEnabled = "oddballsEnabled",
        BanditCampsEnabled = "banditFactionEnabled" }) do
        if sandbox then sandbox[option] = false end
        SC.Config._setForTests(key, false)
    end
end

local function squareAt(x, y, z) return getCell():getGridSquare(x, y, z) end

-- A free square 5 to 9 m from the player along a straight clear line in one
-- of 16 directions: every square on the way free, nothing between them, on
-- the player's side of the walls. LF's approach has a certain way over.
local function startSquare(U, player, nearest, farthest)
    local px, py, z = player:getX(), player:getY(), math.floor(player:getZ())
    local from = player:getCurrentSquare()
    local outside = from and from:isOutside()
    local best, bestReach
    for step = 0, 15 do
        local angle = step * math.pi / 8
        local dx, dy = math.cos(angle), math.sin(angle)
        local previous, reach = from, nil
        for half = 1, farthest * 2 do
            local square = squareAt(math.floor(px + dx * half / 2), math.floor(py + dy * half / 2), z)
            if square ~= previous then
                if not square or not U.isSquareFree(square) or square:isOutside() ~= outside
                    or previous and previous:isBlockedTo(square) then break end
                previous = square
            end
            if half / 2 >= nearest then reach = square end
        end
        if reach then
            local rx, ry = reach:getX() + 0.5 - px, reach:getY() + 0.5 - py
            local length = math.sqrt(rx * rx + ry * ry)
            if not bestReach or length > bestReach then best, bestReach = reach, length end
        end
    end
    return best
end

-- LF's first choice of a spot to talk from, for someone standing at (fx,
-- fy): the player's position plus the preferred distance toward them, when
-- that square's centre is inside LF's talking window.
local function firstSpot(player, fx, fy, z)
    local config = LivingFellows.Config
    local px, py = player:getX(), player:getY()
    local dx, dy = fx - px, fy - py
    local length = math.sqrt(dx * dx + dy * dy)
    if length < 0.5 then return nil end
    local radius = config.get("conversationPreferredDistance")
    local square = squareAt(math.floor(px + dx / length * radius), math.floor(py + dy / length * radius), z)
    if not square then return nil end
    local cx, cy = square:getX() + 0.5 - px, square:getY() + 0.5 - py
    local reach = math.sqrt(cx * cx + cy * cy)
    if reach < config.get("conversationMinimumDistance")
        or reach > config.get("conversationMaximumDistance") - 0.15 then return nil end
    return square
end

-- A square 3 to 5 m from the player along a clear straight line, free to
-- spawn on, whose first spot to talk from is free for someone else to
-- stand on: the person placed there will find that spot taken.
local function crowdedApproach(U, player, nearest, farthest)
    local px, py, z = player:getX(), player:getY(), math.floor(player:getZ())
    local from = player:getCurrentSquare()
    local outside = from and from:isOutside()
    local best, bestSpot, bestReach
    for step = 0, 63 do
        local angle = step * math.pi / 32
        local dx, dy = math.cos(angle), math.sin(angle)
        local previous = from
        for half = 1, farthest * 2 do
            local square = squareAt(math.floor(px + dx * half / 2), math.floor(py + dy * half / 2), z)
            if square ~= previous then
                if not square or not U.isSquareFree(square) or square:isOutside() ~= outside
                    or previous and previous:isBlockedTo(square) then break end
                previous = square
            end
            local fx, fy = square:getX() + 0.5, square:getY() + 0.5
            local reach = math.sqrt((fx - px) ^ 2 + (fy - py) ^ 2)
            if reach >= nearest and reach <= farthest and (not bestReach or reach > bestReach)
                and U.isClearActorSpawnSquare(square) then
                local spot = firstSpot(player, fx, fy, z)
                if spot and spot ~= square and U.isClearActorSpawnSquare(spot) then
                    best, bestSpot, bestReach = square, spot, reach
                end
            end
        end
    end
    return best, bestSpot
end

local function distance(a, b)
    local dx, dy = a:getX() - b:getX(), a:getY() - b:getY()
    return math.sqrt(dx * dx + dy * dy)
end

local function labels(view)
    local list = {}
    for _, choice in ipairs(view and view.choices or {}) do list[#list + 1] = choice.label end
    return table.concat(list, "|")
end

local function quietKind(SC, actor)
    local quiet = SC.Downtime and type(SC.Downtime.peek) == "function" and SC.Downtime.peek(actor) or nil
    local active = quiet and quiet.active
    return active and active.kind or nil
end

-- What the companion is doing: the decision loop, navigation, LF's
-- conversation and the latest look around.
local function trace(SC, s, player)
    local record = SC.Registry.byId(s.id)
    local runtime = record and record.runtime or {}
    local decision = SC.Decision.peek(s.actor) or {}
    local navigation = SC.Navigation.peek(s.actor) or {}
    local conversation = SC.Positioning.activeConversation(s.actor)
    local snapshot = SC.Senses.cached(s.actor, runtime) or {}
    return "at=" .. string.format("%.1f", distance(s.actor, player))
        .. " last=" .. tostring(runtime.lastDecision) .. " handled=" .. tostring(runtime.lastDecisionHandled)
        .. " state=" .. tostring(decision.current) .. " intent=" .. tostring(decision.intent)
        .. " nav=" .. tostring(navigation.pathReason)
        .. " talk=" .. tostring(conversation and conversation.action)
        .. "/" .. tostring(conversation and conversation.onReady ~= nil)
        .. " threats=" .. tostring(snapshot.threatCount) .. "/" .. tostring(snapshot.immediateCount)
        .. "/" .. tostring(snapshot.humanThreat ~= nil)
        .. " downtime=" .. tostring(quietKind(SC, s.actor))
        .. " chair=" .. tostring(s.actor:isSittingOnFurniture()) .. " ground=" .. tostring(s.actor:isSitOnGround())
end

-- The scalar fields of a table, sorted, for a failure message.
local function scalars(value, limit)
    if type(value) ~= "table" then return tostring(value) end
    local keys = {}
    for key, entry in pairs(value) do
        local kind = type(entry)
        if kind == "string" or kind == "number" or kind == "boolean" then keys[#keys + 1] = tostring(key) end
    end
    table.sort(keys)
    local out = {}
    for index = 1, math.min(#keys, limit or 30) do out[#out + 1] = keys[index] .. "=" .. tostring(value[keys[index]]) end
    return "{" .. table.concat(out, ",") .. "}"
end

-- A person's navigation search, sampled while they should be walking.
local function searchSample(SC, actor, player, started, current, other)
    local state = SC.Navigation.peek(actor) or {}
    local pending = state.pathSearch
    local status = SC.Navigation.status(actor) or {}
    return "[" .. (current - started) .. "ms at=" .. string.format("%.1f", distance(actor, player))
        .. " folk=" .. string.format("%.2f,%.2f", actor:getX(), actor:getY())
        .. " player=" .. string.format("%.2f,%.2f", player:getX(), player:getY())
        .. " stranger=" .. (other and string.format("%.2f,%.2f", other:getX(), other:getY()) or "nil")
        .. " decision=" .. scalars(SC.Decision.peek(actor), 16)
        .. " talk=" .. scalars(SC.Positioning.activeConversation(actor), 20)
        .. " phase=" .. tostring(status.phase) .. " target=" .. tostring(status.target)
        .. " move=" .. tostring(status.lastMovementReason) .. " term=" .. tostring(status.terminalReason)
        .. " pending=" .. scalars(pending, 24) .. " route=" .. scalars(pending and pending.route, 24) .. "]"
end

-- The real window, checked against the screen: on it, titled, one button
-- per choice.
local function windowReport(expectedButtons, title)
    local UI = LivingFellows.AddonDialogueUI
    local window = UI and UI.window()
    if not window then return false, "window=nil" end
    local core = getCore()
    local inside = window:getX() >= 0 and window:getY() >= 0
        and window:getX() + window:getWidth() <= core:getScreenWidth()
        and window:getY() + window:getHeight() <= core:getScreenHeight()
    local buttons = {}
    for _, button in ipairs(window.lfButtons or {}) do buttons[#buttons + 1] = table.concat(button.lfLines, " ") end
    local okay = window.javaObject ~= nil and window:isVisible() and inside and window.title == (title or "Talk Tester")
        and table.concat(buttons, "|") == expectedButtons
    return okay, "title=" .. tostring(window.title) .. " visible=" .. tostring(window:isVisible())
        .. " box=" .. window:getX() .. "," .. window:getY() .. "," .. window:getWidth() .. "x" .. window:getHeight()
        .. " screen=" .. core:getScreenWidth() .. "x" .. core:getScreenHeight() .. " buttons=" .. table.concat(buttons, "|")
end

-- A control anywhere in a panel's tree.
local function find(root, predicate)
    if not root then return nil end
    if predicate(root) then return root end
    for _, child in pairs(root.children or {}) do
        local match = find(child, predicate)
        if match then return match end
    end
end

local function topicButton()
    return find(LivingFellows.UI.instance, function(control) return control.lfOwner == "live.probe" end)
end

-- An option anywhere in a context menu's submenus, by LF's menu key.
local function findOption(menu, key, depth)
    if not menu or depth > 6 then return nil end
    for _, option in ipairs(menu.options or {}) do
        if type(option) == "table" then
            if option.scMenuKey == key then return option end
            if option.subOption then
                local found = findOption(menu:getSubMenu(option.subOption), key, depth + 1)
                if found then return found end
            end
        end
    end
end

-- A right-click menu row by its text, in any submenu.
local function findNamed(menu, name, depth)
    if not menu or depth > 6 then return nil end
    for _, option in ipairs(menu.options or {}) do
        if type(option) == "table" then
            if option.name == name then return option end
            if option.subOption then
                local found = findNamed(menu:getSubMenu(option.subOption), name, depth + 1)
                if found then return found end
            end
        end
    end
end

-- The real right-click menu with this person clicked; the named row in it.
local function menuRow(SC, actor, name)
    local context = ISContextMenu.get(0, 200, 200)
    SC.UIContext.fillWorldObjectContextMenu(0, context, { actor }, false)
    return context, findNamed(context, name, 1)
end

local function awaySquare(U, player)
    local x, y, z = math.floor(player:getX()), math.floor(player:getY()), math.floor(player:getZ())
    for _, offset in ipairs({ { 20, 0 }, { -20, 0 }, { 0, 20 }, { 0, -20 } }) do
        local square = squareAt(x + offset[1], y + offset[2], z)
        if square and U.isSquareFree(square) then return square end
    end
end

local function clickButton(label)
    local window = LivingFellows.AddonDialogueUI.window()
    for _, button in ipairs(window and window.lfButtons or {}) do
        if table.concat(button.lfLines, " ") == label then
            button:forceClick()
            return true
        end
    end
    return false
end

-- Opens the conversation again and waits for the first node: "open" once
-- it shows, nil while waiting, or a failure.
local function reopen(s, current, started)
    if not s.again then
        if current - started < 2000 then return nil end
        local opened, why = s.addon.dialogue.open(s.id, NAME)
        if opened ~= true then return "open: " .. tostring(why) end
        s.again = true
        return nil
    end
    local view = LivingFellows.AddonDialogue.current()
    if not view then return "closed before arrival" end
    if view.node == nil then
        if current - started > 32000 then return "no arrival after 30 s" end
        return nil
    end
    s.again = nil
    return "open"
end

local function restore(H, s)
    if s.home then
        pcall(function() H.player:teleportTo(s.home.x, s.home.y, s.home.z) end)
        s.home = nil
    end
    local dialogue = LivingFellows.AddonDialogue
    if dialogue and dialogue.isOpen() then dialogue.close() end
end

function Probe.step(H, current, check, result, setPhase)
    local SC, U = LivingFellows, LivingFellows.GameplayUtil
    local Dialogue = SC.AddonDialogue
    H.dialogue = H.dialogue or {}
    local s = H.dialogue
    local function fail(name, detail)
        restore(H, s)
        result("FAIL", "dialogue_" .. name, tostring(detail))
        setPhase("finish", current)
    end
    local function waited(ms) return current - H.phaseStartedAt >= ms end
    local player = H.player
    if H.phase == "dialogue_load" then
        if not s.loadAt then
            disableArrivals(SC)
            s.loadAt = current
            return
        end
        if current - s.loadAt < 1500 then return end
        if not addon then return fail("addon", "the test add-on did not register: " .. tostring(registerFailure)) end
        if defined ~= true or not Dialogue then return fail("define", tostring(defineWhy)) end
        local square = startSquare(U, player, 5, 9)
        if not square then return fail("site", "no clear line 5 to 9 m from the player") end
        H.clearZombiesNear(square, 80)
        s.closed, s.addon, s.folkMet = {}, addon, {}
        addon.events.on("dialogue.closed", function(data) s.closed[#s.closed + 1] = data end)
        addon.events.on("folk.met", function(data) s.folkMet[#s.folkMet + 1] = data end)
        local ticket, why = SC.Actor.beginSpawn(square, { recruited = true,
            background = { profession = "unemployed", aptitude = "fast_learner", abilitySeed = "dialogue-probe" },
            state = { personality = { version = 2, courage = 60, caution = 50, compassion = 50, practicality = 50 } },
            identity = { forename = "Talk", surname = "Tester", gender = "woman", outfit = "Generic01", visualSeed = 4411 } })
        if not ticket then return fail("spawn", why) end
        s.ticket = ticket
        setPhase("dialogue_poll", current)
        return
    end
    if H.phase == "dialogue_poll" then
        local actor, why = SC.Actor.pollSpawn(s.ticket)
        if not actor then
            if why ~= "spawn_pending" or current - H.phaseStartedAt > 15000 then return fail("spawn", why) end
            return
        end
        s.actor, s.id = actor, SC.Registry.idOf(actor)
        local stayed, stayWhy = addon.companions.order(s.id, "stay")
        if not stayed then return fail("stay", stayWhy) end
        setPhase("dialogue_open", current)
        return
    end
    if H.phase == "dialogue_open" then
        if not waited(3000) then return end
        s.from = distance(s.actor, player)
        local opened, why = addon.dialogue.open(s.id, NAME)
        local again, busy = addon.dialogue.open(s.id, NAME)
        check("dialogue_open", opened == true and s.from >= 4.5 and again == false and busy == "dialogue_busy",
            "opened=" .. tostring(opened) .. "/" .. tostring(why) .. " from=" .. string.format("%.1f", s.from)
                .. " again=" .. tostring(busy))
        if opened ~= true then return fail("open", why) end
        setPhase("dialogue_walk", current)
        return
    end
    if H.phase == "dialogue_walk" then
        local view = Dialogue.current()
        if not view then return fail("walk", "the conversation ended during the walk: "
            .. tostring(s.closed[#s.closed] and s.closed[#s.closed].reason)) end
        if view.node == nil then
            if waited(30000) then return fail("walk", "no arrival after 30 s: " .. trace(SC, s, player)) end
            if current >= (s.traceAt or 0) then
                s.traceAt = current + 2000
                print("SC_DIALOGUE_PROBE|walk|" .. trace(SC, s, player))
            end
            return
        end
        local near = distance(s.actor, player)
        check("dialogue_walked_over", near <= 3.2 and view.text[1] == "Live probe, first line."
                and view.text[2] == "And a second." and labels(view) == "Go on|Leave",
            "from=" .. string.format("%.1f", s.from) .. " to=" .. string.format("%.1f", near)
                .. " after=" .. (current - H.phaseStartedAt) .. "ms choices=" .. labels(view))
        local shown, report = windowReport("Go on|Leave")
        check("dialogue_window_shown", shown, report)
        setPhase("dialogue_hold", current)
        return
    end
    if H.phase == "dialogue_hold" then
        if not waited(9000) then
            if not Dialogue.isOpen() then return fail("hold", "closed while held: "
                .. tostring(s.closed[#s.closed] and s.closed[#s.closed].reason)) end
            if waited(2000) and not s.shot then
                s.shot = true
                getCore():TakeFullScreenshot("lf-dialogue-window.png")
                print("SC_DIALOGUE_PROBE|screenshot|" .. tostring(getMyDocumentFolder()) .. "|lf-dialogue-window.png")
            end
            return
        end
        local conversation = SC.Positioning.activeConversation(s.actor)
        local near = distance(s.actor, player)
        check("dialogue_held", Dialogue.isOpen() and conversation ~= nil and conversation.action == "addon_dialogue"
                and near <= 3.2,
            "open=" .. tostring(Dialogue.isOpen()) .. " held=" .. tostring(conversation and conversation.action)
                .. " near=" .. string.format("%.1f", near))
        -- The window's own buttons.
        local window = SC.AddonDialogueUI.window()
        local clicked = clickButton("Go on")
        local second = Dialogue.current()
        local same, secondReport = windowReport("Done")
        local rows = window and window.lfRows or {}
        local kept = SC.AddonDialogueUI.window() == window
        local done = clickButton("Done")
        check("dialogue_choices", clicked and runs == 1 and second and second.node == "more" and same
                and kept and rows[1] and rows[1].text == "Live probe, second node."
                and done and not Dialogue.isOpen() and SC.AddonDialogueUI.window() == nil
                and window and not window:isVisible(),
            "clicked=" .. tostring(clicked) .. " runs=" .. runs .. " node=" .. tostring(second and second.node)
                .. " " .. secondReport .. " done=" .. tostring(done) .. " open=" .. tostring(Dialogue.isOpen()))
        setPhase("dialogue_finished", current)
        return
    end
    if H.phase == "dialogue_finished" then
        local last = s.closed[#s.closed]
        if not last and not waited(5000) then return end
        check("dialogue_closed_finished", last ~= nil and last.reason == "finished" and last.id == s.id
                and last.name == NAME and SC.Positioning.activeConversation(s.actor) == nil,
            "event=" .. tostring(last and last.reason) .. " held=" .. tostring(SC.Positioning.activeConversation(s.actor) ~= nil))
        s.heard = #s.closed
        setPhase("dialogue_x", current)
        return
    end
    -- The title bar's X, then Escape, close it as the player. The window
    -- goes at once; dialogue.closed reaches the add-on a moment later.
    if H.phase == "dialogue_x" or H.phase == "dialogue_escape" then
        if not s.acted then
            local state = reopen(s, current, H.phaseStartedAt)
            if state == nil then return end
            if state ~= "open" then return fail(H.phase, state) end
            local window = SC.AddonDialogueUI.window()
            local shown, report = windowReport("Go on|Leave")
            local consumed = window and window:isKeyConsumed(Keyboard.KEY_ESCAPE)
            if H.phase == "dialogue_x" then
                if window then window.closeButton:forceClick() end
            elseif window then
                window:onKeyRelease(Keyboard.KEY_ESCAPE)
            end
            local gone = not Dialogue.isOpen() and SC.AddonDialogueUI.window() == nil and window and not window:isVisible()
            s.acted = { at = current, okay = shown and consumed and gone,
                report = report .. " consumed=" .. tostring(consumed) .. " gone=" .. tostring(gone) }
            return
        end
        local last = s.closed[#s.closed]
        if #s.closed == s.heard and current - s.acted.at < 5000 then return end
        check(H.phase .. "_closes", s.acted.okay and #s.closed == s.heard + 1 and last.reason == "player",
            s.acted.report .. " events=" .. (#s.closed - s.heard) .. " reason=" .. tostring(last and last.reason)
                .. " after=" .. (current - s.acted.at) .. "ms")
        s.acted, s.heard = nil, #s.closed
        setPhase(H.phase == "dialogue_x" and "dialogue_escape" or "dialogue_reopen", current)
        return
    end
    if H.phase == "dialogue_reopen" then
        if not s.reopened then
            if not waited(2000) then return end
            local opened, why = addon.dialogue.open(s.id, NAME)
            if opened ~= true then return fail("reopen", why) end
            s.reopened = true
            return
        end
        local view = Dialogue.current()
        if not view then return fail("reopen", "closed before arrival") end
        if view.node == nil then
            if waited(30000) then return fail("reopen", "no arrival after 30 s") end
            return
        end
        -- The player walks off: 20 m along a clear square on this floor.
        local away = awaySquare(U, player)
        if not away then return fail("site", "no free square 20 m from the player") end
        s.home = { x = player:getX(), y = player:getY(), z = player:getZ() }
        player:teleportTo(away:getX() + 0.5, away:getY() + 0.5, away:getZ())
        setPhase("dialogue_distance", current)
        return
    end
    if H.phase == "dialogue_distance" then
        local last = s.closed[#s.closed]
        if #s.closed == s.heard and not waited(5000) then return end
        check("dialogue_closed_distance", #s.closed == s.heard + 1 and last.reason == "distance"
                and not Dialogue.isOpen() and SC.Positioning.activeConversation(s.actor) == nil
                and SC.AddonDialogueUI.window() == nil,
            "events=" .. (#s.closed - s.heard) .. " reason=" .. tostring(last and last.reason)
                .. " after=" .. (current - H.phaseStartedAt) .. "ms")
        restore(H, s)
        setPhase("dialogue_topic_tab", current)
        return
    end
    -- 0.27.461: the topic in LF's real Talk tab.
    if H.phase == "dialogue_topic_tab" then
        if topicDefined ~= true then return fail("topic_define", tostring(topicWhy)) end
        if not s.panel then
            if not waited(2000) then return end
            s.panel = SC.UI.open("talk", s.id)
            if not s.panel or not s.panel.detail then return fail("topic_tab", "the panel did not open") end
            s.panel.detail.talkTopic = "check_in"
            s.panel.detail:rebuild()
            return
        end
        if not waited(4000) then return end
        local button = topicButton()
        check("dialogue_topic_tab", button ~= nil and button.title == "Ask about the probe" and button.enable == true
                and button:isVisible() and topicIds[#topicIds] == s.id,
            "button=" .. tostring(button and button.title) .. " enabled=" .. tostring(button and button.enable)
                .. " checks=" .. #topicIds .. " id=" .. tostring(topicIds[#topicIds]))
        if not button then return fail("topic_tab", "no topic button in the Talk tab") end
        getCore():TakeFullScreenshot("lf-dialogue-topic-tab.png")
        local away = awaySquare(U, player)
        if not away then return fail("site", "no free square 20 m from the player") end
        s.home = { x = player:getX(), y = player:getY(), z = player:getZ() }
        player:teleportTo(away:getX() + 0.5, away:getY() + 0.5, away:getZ())
        setPhase("dialogue_topic_far", current)
        return
    end
    if H.phase == "dialogue_topic_far" then
        if not waited(2000) then return end
        local button = topicButton()
        check("dialogue_topic_greyed", button ~= nil and button.enable == false
                and button.tooltip == "Get within 16 meters to talk.",
            "enabled=" .. tostring(button and button.enable) .. " tooltip=" .. tostring(button and button.tooltip))
        getCore():TakeFullScreenshot("lf-dialogue-topic-far.png")
        player:teleportTo(s.home.x, s.home.y, s.home.z)
        s.home = nil
        setPhase("dialogue_topic_click", current)
        return
    end
    if H.phase == "dialogue_topic_click" then
        if not waited(2000) then return end
        local button = topicButton()
        if not button or button.enable ~= true then
            return fail("topic_click", "button=" .. tostring(button) .. " enabled=" .. tostring(button and button.enable)
                .. " tooltip=" .. tostring(button and button.tooltip))
        end
        s.heard, s.checks = #s.closed, #topicIds
        -- Busy with a camp activity (a chair, a book) they stop and come over.
        s.wasDoing = quietKind(SC, s.actor) or "none"
        button:forceClick()
        local view = Dialogue.current()
        check("dialogue_topic_opens", view ~= nil and view.name == "topic" and view.id == s.id
                and #topicIds == s.checks + 1,
            "view=" .. tostring(view and view.name) .. " checks=" .. (#topicIds - s.checks))
        if not view then return fail("topic_click", "nothing opened") end
        setPhase("dialogue_topic_open", current)
        return
    end
    if H.phase == "dialogue_topic_open" or H.phase == "dialogue_stranger_open" then
        local view = Dialogue.current()
        if not view then
            local last = s.closed[#s.closed]
            return fail(H.phase, "closed early: events=" .. (#s.closed - (s.heard or 0)) .. " reason="
                .. tostring(last and last.reason) .. " after=" .. (current - H.phaseStartedAt) .. "ms shownAt="
                .. tostring(s.shownAt and current - s.shownAt) .. " " .. trace(SC, s, player))
        end
        if view.node == nil then
            if waited(30000) then return fail(H.phase, "no arrival after 30 s " .. trace(SC, s, player)) end
            return
        end
        -- Let the new window draw before it is checked and captured.
        if not s.shownAt then s.shownAt = current end
        if current - s.shownAt < 700 then return end
        s.shownAt = nil
        local shown, report = windowReport("Leave")
        local stranger = H.phase == "dialogue_stranger_open"
        if stranger then
            -- The window's title is the stranger's name.
            local window = SC.AddonDialogueUI.window()
            shown = window ~= nil and window:isVisible() and window.title == "Menu Tester"
            getCore():TakeFullScreenshot("lf-dialogue-topic-stranger.png")
        end
        check(H.phase .. "_window", shown and view.text[1] == "Live probe topic."
                and (stranger or quietKind(SC, s.actor) == nil),
            report .. (stranger and "" or " was=" .. tostring(s.wasDoing) .. " walked="
                .. (current - H.phaseStartedAt) .. "ms now=" .. tostring(quietKind(SC, s.actor))))
        s.heard = #s.closed
        clickButton("Leave")
        setPhase(stranger and "dialogue_stranger_closed" or "dialogue_topic_closed", current)
        return
    end
    if H.phase == "dialogue_topic_closed" or H.phase == "dialogue_stranger_closed" then
        local last = s.closed[#s.closed]
        if #s.closed == s.heard and not waited(5000) then return end
        local stranger = H.phase == "dialogue_stranger_closed"
        check(H.phase, #s.closed == s.heard + 1 and last.name == "topic" and last.reason == "finished"
                and last.id == (stranger and s.strangerId or s.id) and not Dialogue.isOpen(),
            "events=" .. (#s.closed - s.heard) .. " name=" .. tostring(last and last.name)
                .. " reason=" .. tostring(last and last.reason))
        if stranger then
            restore(H, s)
            setPhase("dialogue_folk_spawn", current)
        else
            pcall(SC.UI.close)
            setPhase("dialogue_stranger_spawn", current)
        end
        return
    end
    -- The add-on's own stranger: the topic in the real right-click menu.
    if H.phase == "dialogue_stranger_spawn" then
        if not s.spawn then
            if not waited(1500) then return end
            local square = startSquare(U, player, 3, 6)
            if not square then return fail("site", "no clear line 3 to 6 m from the player") end
            s.spawn, s.spawnWhy = addon.people.spawn({ how = "appear", recruited = false, key = "talker",
                at = { x = square:getX(), y = square:getY(), z = square:getZ() },
                identity = { gender = "male", forename = "Menu", surname = "Tester" }, stayGameHours = 24 })
            if not s.spawn then return fail("stranger_spawn", tostring(s.spawnWhy)) end
            return
        end
        local state, value = addon.people.spawnStatus(s.spawn)
        if state == "pending" and not waited(20000) then return end
        if state ~= "spawned" then return fail("stranger_spawn", tostring(state) .. " " .. tostring(value)) end
        s.strangerId = value
        setPhase("dialogue_stranger_menu", current)
        return
    end
    if H.phase == "dialogue_stranger_menu" then
        if not waited(3000) then return end
        -- A right-click on the stranger: their body is among the clicked objects.
        local record = SC.Registry.byId(s.strangerId)
        if not record or not record.actor then return fail("stranger_menu", "no stranger actor") end
        local context = ISContextMenu.get(0, 200, 200)
        SC.UIContext.fillWorldObjectContextMenu(0, context, { record.actor }, false)
        local option = findOption(context, "addon.topic:live.probe:topic", 1)
        local names = {}
        for _, row in ipairs(context.options or {}) do
            if type(row) == "table" then names[#names + 1] = tostring(row.name) end
        end
        check("dialogue_stranger_menu", option ~= nil and option.name == "Ask about the probe" and not option.isDisabled,
            "option=" .. tostring(option and option.name) .. " disabled=" .. tostring(option and option.isDisabled)
                .. " why=" .. tostring((Dialogue.readiness("live.probe", s.strangerId, "topic")))
                .. " at=" .. string.format("%.1f", distance(record.actor, player))
                .. " top=" .. table.concat(names, " / "))
        if not option then
            pcall(function() context:setVisible(false) end)
            return fail("stranger_menu", "no topic in the right-click menu")
        end
        s.heard, s.checks = #s.closed, #topicIds
        local okay, why = pcall(option.onSelect, option.target, option.param1, option.param2, option.param3)
        pcall(function() context:setVisible(false) end)
        local view = Dialogue.current()
        check("dialogue_stranger_opens", okay and view ~= nil and view.name == "topic" and view.id == s.strangerId
                and topicIds[#topicIds] == s.strangerId,
            "ok=" .. tostring(okay) .. "/" .. tostring(why) .. " view=" .. tostring(view and view.name)
                .. " id=" .. tostring(view and view.id))
        if not view then return fail("stranger_menu", "nothing opened") end
        setPhase("dialogue_stranger_open", current)
        return
    end
    -- The add-on's own Folk: a menu choice that opens a conversation.
    if H.phase == "dialogue_folk_spawn" then
        if not s.bystander then
            if not waited(1500) then return end
            if folkTalk ~= true or folkDefined ~= true then
                return fail("folk_define", tostring(folkTalkWhy) .. " / " .. tostring(folkWhy))
            end
            local square, spot = crowdedApproach(U, player, 3, 5)
            if not square then return fail("site", "no clear line 3 to 5 m out with a free first spot") end
            s.folkSquare, s.spotSquare = square, spot
            s.bystander, s.bystanderWhy = addon.people.spawn({ how = "appear", recruited = false, key = "bystander",
                at = { x = spot:getX(), y = spot:getY(), z = spot:getZ() },
                identity = { gender = "female", forename = "Stand", surname = "Tester" }, stayGameHours = 24 })
            if not s.bystander then return fail("bystander_spawn", tostring(s.bystanderWhy)) end
            return
        end
        if not s.bystanderId then
            local state, value = addon.people.spawnStatus(s.bystander)
            if state == "pending" and not waited(20000) then return end
            if state ~= "spawned" then return fail("bystander_spawn", tostring(state) .. " " .. tostring(value)) end
            s.bystanderId = value
            return
        end
        if not s.folk then
            local bystander = SC.Registry.byId(s.bystanderId)
            local stands = bystander and bystander.actor and bystander.actor:getCurrentSquare()
            if stands ~= s.spotSquare and not waited(25000) then return end
            check("dialogue_folk_spot_taken", stands == s.spotSquare,
                "bystander on LF's first spot " .. s.spotSquare:getX() .. "," .. s.spotSquare:getY()
                    .. " stands=" .. tostring(stands and stands:getX()) .. "," .. tostring(stands and stands:getY()))
            local square = s.folkSquare
            local definition = SC.Oddballs.definition(FOLK_ID)
            if not definition then return fail("folk_define", "the Folk is not bound") end
            local point = { x = square:getX(), y = square:getY(), z = square:getZ() }
            local group, why = SC.Factions.createOddballGroup({ kind = "roamer", spawn = point, anchor = point,
                house = { id = "dialogue-live-folk", anchor = point, interior = { point }, openings = {},
                    bounds = { x1 = point.x - 8, x2 = point.x + 8, y1 = point.y - 8, y2 = point.y + 8, z = point.z },
                    roomGroup = "outdoor_fixture" } }, definition, false)
            if not group then return fail("folk_spawn", tostring(why)) end
            group.discovered = false
            s.folk = group
            local cancel = SC.Positioning.cancelConversation
            SC.Positioning.cancelConversation = function(actor, reason, ...)
                if actor ~= nil and actor == s.folkActor then s.folkCancel = reason end
                return cancel(actor, reason, ...)
            end
            return
        end
        local actor = SC.OddballKit.livingActor(s.folk)
        if not actor then
            if waited(60000) then return fail("folk_spawn", "no Folk body after 60 s") end
            return
        end
        s.folkActor, s.folkId = actor, SC.Registry.idOf(actor)
        setPhase("dialogue_folk_menu", current)
        return
    end
    if H.phase == "dialogue_folk_menu" then
        if not waited(3000) then return end
        local context, option = menuRow(SC, s.folkActor, FOLK_CHOICE)
        local wave = findNamed(context, "Wave", 1)
        check("dialogue_folk_menu", option ~= nil and option.notAvailable ~= true and option.onSelect ~= nil
                and wave ~= nil,
            "option=" .. tostring(option and option.name) .. " greyed=" .. tostring(option and option.notAvailable)
                .. " wave=" .. tostring(wave ~= nil) .. " at=" .. string.format("%.1f", distance(s.folkActor, player)))
        if not option or option.notAvailable or not option.onSelect then
            pcall(function() context:setVisible(false) end)
            return fail("folk_menu", "no open conversation choice in the Folk's menu")
        end
        s.heard, s.met = #s.closed, #s.folkMet
        local okay, why = pcall(option.onSelect, option.target, option.param1, option.param2, option.param3,
            option.param4, option.param5, option.param6)
        pcall(function() context:setVisible(false) end)
        local view = Dialogue.current()
        check("dialogue_folk_opens", okay and view ~= nil and view.name == "folkchat" and view.id == s.folkId,
            "ok=" .. tostring(okay) .. "/" .. tostring(why) .. " view=" .. tostring(view and view.name)
                .. " id=" .. tostring(view and view.id) .. " met=" .. tostring(s.folk.discovered))
        if not view then return fail("folk_menu", "nothing opened") end
        setPhase("dialogue_folk_open", current)
        return
    end
    if H.phase == "dialogue_folk_open" then
        local view = Dialogue.current()
        local folk = { id = s.folkId, actor = s.folkActor }
        if not view then
            local last = s.closed[#s.closed]
            return fail("folk_open", "closed early: reason=" .. tostring(last and last.reason) .. " lf="
                .. tostring(s.folkCancel) .. " " .. trace(SC, folk, player))
        end
        if view.node == nil then
            s.folkSamples = s.folkSamples or {}
            if current >= (s.sampleAt or 0) then
                s.sampleAt = current + 2000
                local stranger = SC.Registry.byId(s.strangerId)
                local sample = searchSample(SC, s.folkActor, player, H.phaseStartedAt, current, stranger and stranger.actor)
                s.folkSamples[#s.folkSamples + 1] = sample
                print("LF_DIALOGUE_FOLK_SAMPLE " .. sample)
            end
            if waited(30000) then
                return fail("folk_open", "no arrival after 30 s " .. trace(SC, folk, player)
                    .. " (samples in console.txt, LF_DIALOGUE_FOLK_SAMPLE)")
            end
            return
        end
        if not s.shownAt then s.shownAt = current end
        if current - s.shownAt < 700 then return end
        s.shownAt = nil
        local where = trace(SC, folk, player)
        local shown, report = windowReport("Leave", "Folk Tester")
        getCore():TakeFullScreenshot("lf-dialogue-folk.png")
        local stood = s.folkActor:getCurrentSquare()
        -- Clean runs walk the 5 m in about 3 s; LF's own search under load
        -- took 13 s to more than 30 s.
        check("dialogue_folk_window", shown and view.text[1] == "Live probe Folk." and stood ~= s.spotSquare
                and current - H.phaseStartedAt < 10000,
            report .. " walked=" .. (current - H.phaseStartedAt) .. "ms stood=" .. tostring(stood and stood:getX())
                .. "," .. tostring(stood and stood:getY()) .. " " .. where)
        -- While a conversation is open the Folk's choice is listed but greyed.
        local context, busy = menuRow(SC, s.folkActor, FOLK_CHOICE)
        pcall(function() context:setVisible(false) end)
        check("dialogue_folk_busy_greyed", busy ~= nil and busy.notAvailable == true,
            "option=" .. tostring(busy and busy.name) .. " greyed=" .. tostring(busy and busy.notAvailable))
        -- Met once, on first sight within 6 m; the conversation adds nothing.
        local met = s.folkMet[#s.folkMet]
        check("dialogue_folk_met", #s.folkMet == 1 and s.folk.discovered == true,
            "events=" .. #s.folkMet .. " beforeChoice=" .. tostring(s.met) .. " folk=" .. tostring(met and met.folk)
                .. " person=" .. tostring(met and met.person))
        s.heard = #s.closed
        clickButton("Leave")
        setPhase("dialogue_folk_closed", current)
        return
    end
    if H.phase == "dialogue_folk_closed" then
        local last = s.closed[#s.closed]
        if #s.closed == s.heard and not waited(5000) then return end
        check("dialogue_folk_closed", #s.closed == s.heard + 1 and last.name == "folkchat"
                and last.reason == "finished" and last.id == s.folkId and not Dialogue.isOpen(),
            "events=" .. (#s.closed - s.heard) .. " name=" .. tostring(last and last.name)
                .. " reason=" .. tostring(last and last.reason))
        restore(H, s)
        setPhase("finish", current)
        return
    end
end

SCRealSandboxHarnessProbes = SCRealSandboxHarnessProbes or {}
SCRealSandboxHarnessProbes.SCDialogueProbe = Probe
return Probe
