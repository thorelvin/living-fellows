-- SPDX-License-Identifier: MIT
-- Disposable clone or a new world made by the harness. API 1.4 story starts
-- (lf.scenarios, 0.27.475). A test add-on registers on the 1.4 preview as
-- the game loads and defines two stories: live.story:pair brings Nora Storey
-- (close by, with a bat and trust 30) and Emil Storey (walks in);
-- live.story:alone brings nobody. The answer is given in LF's own window
-- (0.27.476), clicked through the engine's mouse routing. scenario_mode:
--   start     a new world: the window opens and the world stands still; the
--             pair is chosen, both come.
--   ask       a new world: asked, saved with the window still open.
--   answer    the save from ask: still asked; the pair is chosen, both come.
--   none      a new world: started without a story.
--   chosen    the save from start or answer: the same story and people, told
--             once, nothing made again.
--   existing  an ordinary save: never asked.
-- The player stays where the game put them, with god and ghost mode.
local Probe = {}
local CONFIG_FILE = "LivingFellowsHarness/config.ini"
local PROOF = "LF_ScenarioProbeProof"
local PAIR, ALONE = "live.story:pair", "live.story:alone"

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
local mode = configured("scenario_mode")
local addon, registerFailure, definedPair, definedAlone
local seen = { ran = {}, started = {}, recruited = {} }
if mode and mode ~= "" then
    local SC = LivingFellows
    if SC and SC.ApiHost and SC.API and SC.ApiHost.preview("1.4") then
        local okay, value, reason = pcall(SC.API.addon,
            { id = "live.story", name = "Live story probe", version = "1", api = "1.4" })
        addon = okay and value or nil
        registerFailure = okay and reason or value
        if addon then
            definedPair = { addon.scenarios.define({
                name = "pair", label = "Live: the three of you",
                description = "Nora Storey is with you, and Emil Storey is on the way.",
                people = {
                    { key = "nora", identity = { forename = "Nora", surname = "Storey", gender = "female" },
                        kit = { "Base.BaseballBat" }, relationship = { trust = 30 } },
                    { key = "emil", how = "walk_in",
                        identity = { forename = "Emil", surname = "Storey", gender = "male" } },
                },
                run = function(context) seen.ran[#seen.ran + 1] = context.name end,
            }) }
            definedAlone = { addon.scenarios.define({ name = "alone", label = "Live: alone",
                description = "Nobody comes with you." }) }
            addon.events.on("game.ready", function()
                local name, state = addon.scenarios.current()
                seen.ready = tostring(name) .. "," .. tostring(state)
            end)
            addon.events.on("scenario.started", function(data) seen.started[#seen.started + 1] = data end)
            addon.events.on("companion.recruited", function(data) seen.recruited[#seen.recruited + 1] = data end)
        end
    else
        registerFailure = "preview_unavailable"
    end
end

local function describe(rows)
    local parts = {}
    for _, row in ipairs(rows or {}) do
        parts[#parts + 1] = tostring(row.key) .. "=" .. tostring(row.outcome) .. ":" .. tostring(row.id)
            .. ":" .. tostring(row.reason)
    end
    return table.concat(parts, " ")
end

function Probe.step(H, current, check, result, setPhase)
    local SC, player = LivingFellows, H.player
    H.scenarioState = H.scenarioState or {}
    local s = H.scenarioState
    local function finish()
        if s.ghost ~= nil then player:setGhostMode(s.ghost) end
        if s.god ~= nil then player:setGodMod(s.god) end
        setPhase("finish", current)
    end
    local function fail(what, detail)
        result("FAIL", "scenario_" .. what, tostring(detail))
        finish()
    end
    local function note(what, detail)
        print("SC_REAL_SANDBOX|NOTE|scenario_" .. what .. "|" .. tostring(detail))
    end
    local function waited(ms) return current - H.phaseStartedAt >= ms end
    local function state()
        local name, word = addon.scenarios.current()
        return tostring(name) .. "," .. tostring(word)
    end
    local function saved()
        local document = ModData.get("LF_AddonsV1")
        return type(document) == "table" and document.scenario or nil
    end
    -- Recruited companions with this name, so a second one made by mistake counts.
    local function named(forename)
        local found = {}
        for _, record in ipairs(SC.Registry.records()) do
            local descriptor = record.recruited and record.actor and record.actor:getDescriptor()
            if descriptor and descriptor:getForename() == forename and descriptor:getSurname() == "Storey" then
                found[#found + 1] = record
            end
        end
        return found
    end
    local function companions()
        local count = 0
        for _, record in ipairs(SC.Registry.records()) do if record.recruited then count = count + 1 end end
        return count
    end
    local function meters(actor) return SC.GameplayUtil.distance(actor, player) or 999 end
    local function save(what)
        local written = SC.Runtime.save()
        result(written and "PASS" or "FAIL", "scenario_" .. what .. "_saved", "saved=" .. tostring(written))
        finish()
    end

    if H.phase == "scenario_load" then
        if not s.loadAt then
            s.ghost, s.god = player:isGhostMode(), player:isGodMod()
            player:setGhostMode(true)
            player:setGodMod(true)
            s.loadAt = current
            return
        end
        if not waited(3000) then return end
        if not addon then return fail("addon", "the test add-on did not register: " .. tostring(registerFailure)) end
        check("scenario_defined", definedPair[1] == true and definedAlone[1] == true,
            tostring(definedPair[2]) .. " " .. tostring(definedPair[3]) .. " | " .. tostring(definedAlone[2]))
        local clock = getGameTime()
        note("world", "age=" .. tostring(clock:getWorldAgeHours()) .. " start=" .. tostring(clock:getStartTimeOfDay())
            .. " hour=" .. tostring(clock:getTimeOfDay()) .. " at=" .. math.floor(player:getX()) .. ","
            .. math.floor(player:getY()) .. "," .. math.floor(player:getZ()) .. " indoors="
            .. tostring(player:getCurrentSquare() and player:getCurrentSquare():getRoom() ~= nil))
        if mode == "existing" then
            check("scenario_existing_not_asked", seen.ready == "nil,not_offered" and state() == "nil,not_offered"
                    and SC.Scenarios.offer() == nil and saved() == nil,
                "at game.ready " .. tostring(seen.ready) .. " now " .. state())
            local okay, reason = SC.Scenarios.choose(PAIR)
            check("scenario_existing_refused", okay == false and reason == "scenario_not_waiting", tostring(reason))
            return setPhase("scenario_existing", current)
        end
        if mode == "chosen" then return setPhase("scenario_chosen", current) end
        local rows = SC.Scenarios.offer() or {}
        check("scenario_asked", seen.ready == "nil,waiting" and state() == "nil,waiting" and #rows == 2
                and rows[1].id == PAIR and rows[1].people == 2 and rows[1].reason == nil and rows[2].id == ALONE,
            "at game.ready " .. tostring(seen.ready) .. " now " .. state() .. " rows=" .. #rows)
        check("scenario_waiting_saved", saved() and saved().state == "waiting", "state=" .. tostring(saved() and saved().state))
        s.companionsBefore = companions()
        return setPhase("scenario_window", current)
    end

    if H.phase == "scenario_existing" then
        if not waited(5000) then return end
        check("scenario_existing_no_window", SC.ScenarioUI.window() == nil and not isGamePaused(),
            "speed=" .. tostring(getGameSpeed()))
        return finish()
    end

    -- Input the way UIManager.java hands it out: from the top window down
    -- until one takes it. The answer says whether LF's window did.
    local function click(x, y)
        local list, mine = UIManager.getUI(), SC.ScenarioUI.window().javaObject
        for index = list:size() - 1, 0, -1 do
            local element = list:get(index)
            if element:isVisible() and element:isPointOver(x, y)
                and element:onConsumeMouseButtonDown(0, x - element:getX(), y - element:getY()) then
                element:onConsumeMouseButtonUp(0, x - element:getX(), y - element:getY())
                return element == mine
            end
        end
        return false
    end
    local function clickRow(index)
        local list, y = SC.ScenarioUI.window().lfList, 0
        for at = 1, index - 1 do y = y + list.items[at].height end
        return click(list:getAbsoluteX() + 30, list:getAbsoluteY() + list:getYScroll() + y + list.items[index].height / 2)
    end
    local function clickBegin()
        local button = SC.ScenarioUI.window().lfButton
        return click(button:getAbsoluteX() + button:getWidth() / 2, button:getAbsoluteY() + button:getHeight() / 2)
    end
    local function age() return getGameTime():getWorldAgeHours() end
    local function open()
        local window = SC.ScenarioUI.window()
        return window ~= nil and window:isReallyVisible() and isGamePaused()
    end

    -- The window: paused world, every click and key taken but the game's menu.
    if H.phase == "scenario_window" then
        local window = SC.ScenarioUI.window()
        if not s.step then
            if not window and not waited(10000) then return end
            if not window then return fail("window", "no window after 10 s") end
            s.step, s.at, s.age, s.openedAt = "shown", current, age(), current
            check("scenario_window_opened", open() and window:getWidth() == getCore():getScreenWidth()
                    and window:getHeight() == getCore():getScreenHeight() and #window.lfList.items == 3
                    and window.lfList.selected == -1 and window.lfButton.enable == false,
                "speed=" .. tostring(getGameSpeed()) .. " size=" .. window:getWidth() .. "x" .. window:getHeight()
                    .. " rows=" .. #window.lfList.items .. " box=" .. window.lfPlan.width .. "x" .. window.lfPlan.height)
            return
        end
        if not window then return fail("window", "it went away at step " .. s.step) end
        if current - s.at < 1200 then return end
        s.at = current
        if s.step == "shown" then
            getCore():TakeFullScreenshot("lf-story-window.png")
            s.step = "input"
        elseif s.step == "input" then
            local core, menuKey = getCore(), getCore():getKey(KeybindId.MAIN_MENU)
            local taken = UIManager.onKeyPress(Keyboard.KEY_F2) and UIManager.onKeyRelease(Keyboard.KEY_F2)
                and UIManager.onKeyPress(Keyboard.KEY_E) and UIManager.onKeyRelease(Keyboard.KEY_E)
            check("scenario_window_keys", taken and not UIManager.onKeyPress(menuKey) and not UIManager.onKeyRelease(menuKey),
                "taken=" .. tostring(taken) .. " menu key=" .. tostring(menuKey))
            check("scenario_window_clicks", click(8, 8) and click(core:getScreenWidth() - 8, core:getScreenHeight() - 8)
                and clickBegin() and state() == "nil,waiting" and open(), state())
            check("scenario_window_pick", clickRow(1) and window.lfList.selected == 1 and window.lfButton.enable == true
                and state() == "nil,waiting" and open(), "selected=" .. tostring(window.lfList.selected))
            s.step = "picked"
        elseif s.step == "picked" then
            getCore():TakeFullScreenshot("lf-story-window-picked.png")
            s.step = "menu"
        elseif s.step == "menu" then
            ToggleEscapeMenu(getCore():getKey(KeybindId.MAIN_MENU))
            s.step = "in_menu"
        elseif s.step == "in_menu" then
            check("scenario_window_menu_opens", MainScreen.instance:isVisible() and not window:isVisible() and isGamePaused(),
                "menu=" .. tostring(MainScreen.instance:isVisible()) .. " window=" .. tostring(window:isVisible()))
            ToggleEscapeMenu(getCore():getKey(KeybindId.MAIN_MENU))
            s.step = "back"
        elseif s.step == "back" then
            check("scenario_window_menu_back", not MainScreen.instance:isVisible() and open() and window.lfList.selected == 1,
                "speed=" .. tostring(getGameSpeed()) .. " selected=" .. tostring(window.lfList.selected))
            s.step = "still"
        elseif current - s.openedAt >= 15000 then
            -- The menu let the clock run for one frame on the way out.
            check("scenario_window_world_stands", math.abs(age() - s.age) < .002,
                string.format("%.5f h in %.1f s", age() - s.age, (current - s.openedAt) / 1000))
            return setPhase("scenario_waiting", current)
        end
        return
    end

    -- Unanswered, nothing happens and LF's first visitor stays away.
    if H.phase == "scenario_waiting" then
        check("scenario_unanswered_quiet", state() == "nil,waiting" and companions() == s.companionsBefore
                and #seen.ran == 0 and #seen.started == 0 and SC.FirstMeeting.export().phase == "new",
            state() .. " companions=" .. companions() .. " visitor=" .. tostring(SC.FirstMeeting.export().phase))
        if mode == "ask" then return save("ask") end
        s.age = age()
        if mode == "none" then clickRow(3) end
        local clicked = clickBegin()
        if mode == "none" then
            check("scenario_none_now", clicked and state() == "nil,none" and #seen.ran == 0 and saved().state == "none", state())
        else
            check("scenario_chosen_now", clicked and state() == "pair,chosen" and #seen.ran == 1 and seen.ran[1] == "pair"
                and saved().state == "chosen", state() .. " run=" .. table.concat(seen.ran, ","))
        end
        check("scenario_window_closed", SC.ScenarioUI.window() == nil and not isGamePaused() and getGameSpeed() == 1,
            "speed=" .. tostring(getGameSpeed()))
        if state() == "nil,waiting" then return finish() end
        return setPhase(mode == "none" and "scenario_none" or "scenario_arrivals", current)
    end

    -- On your own: the world runs, nobody comes from a story.
    if H.phase == "scenario_none" then
        if not waited(20000) then return end
        check("scenario_none_runs", age() > s.age and SC.ScenarioUI.window() == nil and state() == "nil,none"
                and companions() == s.companionsBefore and #seen.started == 0,
            string.format("%.4f h, companions=%d", age() - s.age, companions()))
        return save("none")
    end

    if H.phase == "scenario_arrivals" then
        -- Where each stands when first seen, and whether the player sees it.
        for _, forename in ipairs({ "Nora", "Emil" }) do
            local record = named(forename)[1]
            if record and not s[forename] then
                s[forename] = { after = current - H.phaseStartedAt, meters = meters(record.actor),
                    seen = SC.GameplayUtil.canSee(player, record.actor),
                    floor = math.floor(record.actor:getZ()) == math.floor(player:getZ()) }
                note(string.lower(forename), string.format("after %d ms at %.1f m, seen=%s, same floor=%s",
                    s[forename].after, s[forename].meters, tostring(s[forename].seen), tostring(s[forename].floor)))
            end
        end
        if #seen.started == 0 then
            if waited(180000) then
                local people = saved() and saved().people or {}
                local parts = {}
                for _, person in ipairs(people) do
                    parts[#parts + 1] = tostring(person.key) .. "=" .. tostring(person.state) .. ":" .. tostring(person.reason)
                end
                return fail("arrivals", "no scenario.started after 180 s: " .. table.concat(parts, " "))
            end
            return
        end
        local event = seen.started[1]
        local nora, emil = named("Nora"), named("Emil")
        check("scenario_started", event.name == "pair" and #event.people == 2 and event.people[1].key == "nora"
                and event.people[1].outcome == "spawned" and event.people[2].key == "emil"
                and event.people[2].outcome == "spawned", tostring(event.name) .. " " .. describe(event.people))
        if #nora ~= 1 or #emil ~= 1 then
            return fail("people", "Nora x" .. #nora .. ", Emil x" .. #emil)
        end
        check("scenario_people", event.people[1].id == nora[1].id and event.people[2].id == emil[1].id
            and companions() == s.companionsBefore + 2, "companions=" .. companions())
        check("scenario_recruited", #seen.recruited == 2, "companion.recruited x" .. #seen.recruited)
        check("scenario_nora_near", s.Nora and s.Nora.meters <= 9 and s.Nora.floor,
            s.Nora and string.format("%.1f m", s.Nora.meters) or "never seen")
        check("scenario_emil_walks_in", s.Emil and s.Emil.meters > 3 and s.Emil.seen ~= true,
            s.Emil and string.format("%.1f m, seen=%s", s.Emil.meters, tostring(s.Emil.seen)) or "never seen")
        local bat = nora[1].actor:getInventory():containsTypeRecurse("BaseballBat")
        check("scenario_nora_kit", bat == true, "bat=" .. tostring(bat))
        local view = addon.people.get(event.people[1].id)
        note("nora_view", "trust=" .. tostring(view and view.relationship and view.relationship.trust))
        s.ids = { nora = nora[1].id, emil = emil[1].id }
        return setPhase("scenario_gather", current)
    end

    -- Both must reach the player as ordinary companions do.
    if H.phase == "scenario_gather" then
        local nora, emil = named("Nora")[1], named("Emil")[1]
        if not nora or not emil then return fail("gather", "someone is gone") end
        local first, second = meters(nora.actor), meters(emil.actor)
        if (first > 8 or second > 8) and not waited(150000) then return end
        check("scenario_gathered", first <= 8 and second <= 8, string.format("after %d s: Nora %.1f m, Emil %.1f m",
            math.floor((current - H.phaseStartedAt) / 1000), first, second))
        check("scenario_no_visitor", SC.FirstMeeting.export().phase ~= "seeking" and #seen.started == 1
            and #seen.recruited == 2, "visitor=" .. tostring(SC.FirstMeeting.export().phase))
        local proof = ModData.getOrCreate(PROOF)
        proof.nora, proof.emil = s.ids.nora, s.ids.emil
        return save("start")
    end

    if H.phase == "scenario_chosen" then
        if not waited(25000) then return end
        local proof = ModData.get(PROOF)
        if not proof then return fail("proof", "no proof from the earlier run") end
        check("scenario_reload_same", seen.ready == "pair,chosen" and state() == "pair,chosen"
                and SC.Scenarios.offer() == nil and saved() and saved().told == true,
            "at game.ready " .. tostring(seen.ready) .. " now " .. state())
        local nora, emil = named("Nora"), named("Emil")
        check("scenario_reload_people", #nora == 1 and #emil == 1 and nora[1].id == proof.nora
                and emil[1].id == proof.emil, "Nora x" .. #nora .. ", Emil x" .. #emil)
        check("scenario_reload_no_window", SC.ScenarioUI.window() == nil and not isGamePaused(),
            "speed=" .. tostring(getGameSpeed()))
        check("scenario_reload_quiet", #seen.ran == 0 and #seen.started == 0 and #seen.recruited == 0,
            "run=" .. #seen.ran .. " started=" .. #seen.started .. " recruited=" .. #seen.recruited)
        return finish()
    end
end

SCRealSandboxHarnessProbes = SCRealSandboxHarnessProbes or {}
SCRealSandboxHarnessProbes.SCScenarioProbe = Probe
return Probe
