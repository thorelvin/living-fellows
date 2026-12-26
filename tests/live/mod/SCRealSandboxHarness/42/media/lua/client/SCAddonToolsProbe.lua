-- SPDX-License-Identifier: MIT
-- Disposable clone only. API 1.4 author tools (0.27.477) on the real map. A
-- test add-on registers as the game loads: live.tools:pat (a random Strange
-- Folk for any kitchen, from day 900), live.tools:hermit (placed),
-- live.tools:family (a random household of two, from day 900), a story
-- without people, a task that takes 6 ms and a task that fails.
-- addon_tools_mode:
--   debug   the game runs with -debug. The right-click menu is the game's
--           own (ISWorldObjectContextMenu.createMenu). Pat and the family
--           are brought near, taken away in plain sight and brought back;
--           the story is offered again in LF's window; the Support page
--           lists the add-on; the support report has its numbers.
--   normal  an ordinary game: no menu entry, and every tool refuses.
-- Other people sources are off. The player has god and ghost mode.
local Probe = {}
local CONFIG_FILE = "LivingFellowsHarness/config.ini"
local PAT, HERMIT, FAMILY = "live.tools:pat", "live.tools:hermit", "live.tools:family"
-- Used in turn when nothing near the player fits.
local TOWNS = { { name = "Muldraugh", x = 10650, y = 9700 }, { name = "Riverside", x = 6450, y = 5350 },
    { name = "Rosewood", x = 8150, y = 11650 } }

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

local mode = configured("addon_tools_mode")
local addon, registerFailure
local defined, left, met, lines = {}, {}, {}, {}
if mode and mode ~= "" then
    -- Living Fellows' own console lines, also kept here.
    local realPrint = print
    print = function(...)
        local line = tostring(select(1, ...))
        if line:find("[LivingFellows/", 1, true) then lines[#lines + 1] = line end
        return realPrint(...)
    end
    local SC = LivingFellows
    if SC and SC.ApiHost and SC.API and SC.ApiHost.preview("1.4") then
        local okay, value, reason = pcall(SC.API.addon,
            { id = "live.tools", name = "Live tools probe", version = "1", api = "1.4" })
        addon = okay and value or nil
        registerFailure = okay and reason or value
        if addon then
            defined[1] = { addon.folk.define({ name = "pat",
                identity = { forename = "Pat", surname = "Tools", gender = "female" },
                appearance = { outfit = "Farmer" },
                where = { roomContains = { "kitchen" } }, moves = "post", firstDay = 900,
                lines = { greet = { "You wanted to see me." } } }) }
            defined[2] = { addon.folk.define({ name = "hermit",
                identity = { forename = "Hermit", surname = "Tools", gender = "male" },
                appearance = { outfit = "Farmer" },
                where = { at = { x = 12093, y = 6729, z = 0 }, radius = 8 }, moves = "post",
                lines = { greet = { "Go away." } } }) }
            defined[3] = { addon.groups.define({ name = "family", kind = "household", label = "The Tools Family",
                firstDay = 900, members = { { identity = { gender = "female" } }, { identity = { gender = "male" } } } }) }
            defined[4] = { addon.scenarios.define({ name = "alone", label = "Live tools: alone",
                description = "Nobody comes with you." }) }
            addon.events.on("person.left", function(data) left[#left + 1] = data end)
            addon.events.on("folk.met", function(data) met[#met + 1] = data end)
            addon.events.on("game.ready", function()
                -- With -debug the game opens its Lua debugger on every error,
                -- caught or not, and stands still. Off, as on its debug
                -- toolstrip, before the failing task runs.
                UIManager.setShowLuaDebuggerOnError(false)
            end)
            addon.tasks.every({ name = "drags", intervalMs = 1000, lane = "background", run = function()
                local from = getTimestampMs()
                while getTimestampMs() - from < 6 do end
            end })
            defined[5] = { addon.tasks.every({ name = "breaks", intervalMs = 2000, lane = "background", run = function()
                local shelf = nil
                return shelf.items
            end }) }
        end
    else
        registerFailure = "preview_unavailable"
    end
end

local function quietWorld(SC)
    local sandbox = type(SandboxVars) == "table" and SandboxVars.LivingFellows
    for option, key in pairs({ EncountersEnabled = "productionEncounterEnabled", FirstMeetingEnabled = "firstMeetingEnabled",
        BanditCampsEnabled = "banditFactionEnabled" }) do
        if sandbox then sandbox[option] = false end
        SC.Config._setForTests(key, false)
    end
    -- On: the tools refuse what the world's settings switch off.
    if sandbox then sandbox.HouseholdSpawnsEnabled, sandbox.OddballsEnabled = true, true end
    SC.Config._setForTests("factionEnabled", true)
    SC.Config._setForTests("oddballsEnabled", true)
end

local function logged(fragment)
    for index = #lines, 1, -1 do if lines[index]:find(fragment, 1, true) then return lines[index] end end
end

local function menuRow(menu, name)
    for index, option in ipairs(menu and menu.options or {}) do
        if (option.scFullLabel or option.name) == name then
            return option, option.subOption and menu:getSubMenu(option.subOption) or nil, index
        end
    end
end

-- The game's own right-click menu at the player's feet.
local function openMenu(player)
    local square = player:getCurrentSquare()
    return ISWorldObjectContextMenu.createMenu(0, { square:getFloor() }, getPlayerScreenLeft(0) + 90,
        getPlayerScreenTop(0) + 60, false)
end

local function click(option) return option.onSelect(option.target, option.param1, option.param2) end

function Probe.step(H, current, check, result, setPhase)
    local SC, player = LivingFellows, H.player
    H.toolsState = H.toolsState or { town = 0 }
    local s = H.toolsState
    local text = function(key, ...) return SC.UI.text("UI_SC_AddonDebug_" .. key, ...) end
    local function finish()
        if s.ghost ~= nil then player:setGhostMode(s.ghost) end
        if s.god ~= nil then player:setGodMod(s.god) end
        setPhase("finish", current)
    end
    local function fail(what, detail)
        result("FAIL", "tools_" .. what, tostring(detail))
        finish()
    end
    local function note(what, detail)
        print("SC_REAL_SANDBOX|NOTE|tools_" .. what .. "|" .. tostring(detail))
    end
    local function waited(ms) return current - H.phaseStartedAt >= ms end
    local function shot(name) getCore():TakeFullScreenshot("lf-tools-" .. name .. ".png") end

    -- The add-on's submenu, opened fresh. Closes the menu again.
    local function entry(name, label)
        local menu = openMenu(player)
        local _, root = menuRow(menu, text("Menu"))
        local _, own = menuRow(root, "Live tools probe")
        local _, actions = menuRow(own, name)
        local option = actions and menuRow(actions, text(label))
        if menu then menu:closeAll() end
        return option
    end
    local function bodies(status)
        local ids = {}
        for _, member in ipairs(status.members or { status }) do
            if member.person then ids[#ids + 1] = member.person end
        end
        return ids
    end
    local function actorsNear()
        local found = {}
        for _, record in ipairs(SC.Registry.records()) do
            if record.actor then found[record.id] = record end
        end
        return found
    end

    if H.phase == "tools_load" then
        if not s.loadAt then
            s.ghost, s.god, s.loadAt = player:isGhostMode(), player:isGodMod(), current
            player:setGhostMode(true)
            player:setGodMod(true)
            quietWorld(SC)
            return
        end
        if not waited(4000) then return end
        if not addon then return fail("addon", "did not register: " .. tostring(registerFailure)) end
        local parts = {}
        for index = 1, 5 do parts[index] = tostring(defined[index][1]) .. "/" .. tostring(defined[index][2])
            .. "/" .. tostring(defined[index][3]) end
        if not check("tools_defined", defined[1][1] and defined[2][1] and defined[3][1] and defined[4][1]
            and defined[5][1], table.concat(parts, " ")) then return finish() end
        check("tools_mode", isDebugEnabled() == (mode == "debug"), "debug mode=" .. tostring(isDebugEnabled()))
        local menu = openMenu(player)
        local option, root = menuRow(menu, text("Menu"))
        if mode == "normal" then
            check("tools_normal_no_entry", menu ~= nil and #menu.options > 0 and option == nil,
                "options=" .. tostring(menu and #menu.options))
            menu:closeAll()
            local refused = {}
            for index, answer in ipairs({ { SC.Oddballs.debugSpawnAddon(player, PAT) }, { SC.Oddballs.debugStartOver(PAT, player) },
                { SC.Factions.debugSpawnAddonGroup(player, FAMILY) }, { SC.AddonGroups.debugStartOver(FAMILY, player) },
                { SC.Scenarios.debugOffer() } }) do
                refused[index] = tostring(answer[2])
            end
            check("tools_normal_refused", table.concat(refused, " ")
                == "debug_mode_required debug_mode_required debug_mode_required debug_mode_required debug_mode_required",
                table.concat(refused, " "))
            return setPhase("tools_support", current)
        end
        local _, own = menuRow(root, "Live tools probe")
        local names = {}
        for _, row in ipairs(own and own.options or {}) do names[#names + 1] = row.scFullLabel or row.name end
        check("tools_menu", option ~= nil and option.iconTexture ~= nil
            and table.concat(names, ", ") == "Pat Tools, Hermit Tools, The Tools Family"
            and menuRow(root, text("OfferStory")) ~= nil, "rows=" .. table.concat(names, ", "))
        if not own then return finish() end
        local spawn = menuRow(select(2, menuRow(own, "Hermit Tools")), text("Spawn"))
        check("tools_placed_grey", spawn and spawn.isDisabled == true, tostring(spawn and spawn.isDisabled))
        if SC.UI.instance then SC.UI.close() end
        s.menu, s.picture = menu, 0
        return setPhase("tools_picture", current)
    end

    -- One submenu further each second, as a mouse would.
    if H.phase == "tools_picture" then
        if not waited(1000) then return end
        s.picture = s.picture + 1
        local menu = s.menu
        for depth = 1, math.min(s.picture, 3) do
            local _, child, index = menuRow(menu, ({ text("Menu"), "Live tools probe", "Hermit Tools" })[depth])
            menu.mouseOut, menu.mouseOver = false, index
            menu = child
        end
        if s.picture == 5 then shot("menu") end
        if s.picture < 7 then H.phaseStartedAt = current return end
        s.menu:closeAll()
        return setPhase("tools_pat", current)
    end

    -- Bring someone, trying other towns when nothing here fits.
    local function bring(id, name, label, read, nextPhase)
        if s.waitUntil and current < s.waitUntil then return end
        if not s.asked then
            local option = entry(name, "Spawn")
            if not option then return fail(label .. "_entry", "no menu entry") end
            local from = getTimestampMs()
            click(option)
            s.took = getTimestampMs() - from
            local answer = logged("[LivingFellows/debug] " .. id .. ": ") or "nothing"
            -- A Folk reads active once their body is there, a group at once.
            if (lines[#lines - 1] or ""):find(text("Coming", name), 1, true) then
                s.asked = current
                note(label .. "_spawn", answer .. " in " .. s.took .. " ms at " .. (s.town == 0 and "the seed" or TOWNS[s.town].name))
                return
            end
            if not answer:find("no_", 1, true) or s.town == #TOWNS then return fail(label .. "_spawn", answer) end
            s.town = s.town + 1
            note(label .. "_moves_on", answer .. " in " .. s.took .. " ms, next " .. TOWNS[s.town].name)
            player:teleportTo(TOWNS[s.town].x + .5, TOWNS[s.town].y + .5, 0)
            s.waitUntil = current + 12000
            return
        end
        local status = read()
        local ids, near = bodies(status), actorsNear()
        local ready = status.state == "active" and #ids == (status.members and #status.members or 1)
        for _, person in ipairs(ids) do ready = ready and near[person] ~= nil end
        if not ready then
            if current - s.asked > 60000 then return fail(label .. "_arrive", "state=" .. status.state .. " people=" .. #ids) end
            return
        end
        local actor = near[ids[1]].actor
        local meters = SC.GameplayUtil.distance(actor, player) or 999
        check("tools_" .. label .. "_here", meters <= 60, string.format("%d people after %d ms, %.0f m away",
            #ids, current - s.asked, meters))
        s.asked, s.ids, s.waitUntil = nil, ids, nil
        setPhase(nextPhase, current)
    end
    -- Stand beside them, take them away while they are in sight, look again.
    local function away(id, name, label, read, nextPhase)
        if not s.beside then
            local actor = SC.Registry.byId(s.ids[1]).actor
            player:teleportTo(math.floor(actor:getX()) + 1.5, math.floor(actor:getY()) + .5, math.floor(actor:getZ()))
            s.beside, s.actor = current, actor
            return
        end
        if not s.gone then
            if current - s.beside < 4000 then return end
            s.square = s.actor:getCurrentSquare()
            local inSight = SC.GameplayUtil.canSee(player, s.actor)
            shot(label)
            note(label .. "_status", "in sight=" .. tostring(inSight))
            click(entry(name, "ShowStatus"))
            check("tools_" .. label .. "_status", logged("    state = active") ~= nil, tostring(logged("[LivingFellows/debug] " .. id)))
            s.leftBefore = #left
            click(entry(name, "StartOver"))
            local still = {}
            for _, person in ipairs(s.ids) do if SC.Registry.byId(person) then still[#still + 1] = person end end
            check("tools_" .. label .. "_removed", #still == 0 and read().state == "waiting",
                tostring(logged("[LivingFellows/debug] " .. id .. ": ")) .. " state=" .. read().state .. " still=" .. #still)
            s.gone = current
            return
        end
        if current - s.gone < 4000 then return end
        local standing = 0
        for x = -12, 12 do
            for y = -12, 12 do
                local square = getCell():getGridSquare(math.floor(player:getX()) + x, math.floor(player:getY()) + y, math.floor(player:getZ()))
                local movers = square and square:getMovingObjects()
                for index = 0, movers and movers:size() - 1 or -1 do
                    if movers:get(index) == s.actor then standing = standing + 1 end
                end
            end
        end
        local told = 0
        for index = s.leftBefore + 1, #left do if left[index].reason == "departed" then told = told + 1 end end
        check("tools_" .. label .. "_gone_from_the_map", standing == 0,
            "standing=" .. standing)
        check("tools_" .. label .. "_told", told == #s.ids, "person.left departed x" .. told .. " of " .. #s.ids)
        shot(label .. "-gone")
        s.beside, s.actor, s.gone, s.square = nil, nil, nil, nil
        setPhase(nextPhase, current)
    end
    local function pat() return addon.folk.get("pat") end
    local function family() return addon.groups.get("family") end

    if H.phase == "tools_pat" then return bring(PAT, "Pat Tools", "pat", pat, "tools_pat_away") end
    if H.phase == "tools_pat_away" then return away(PAT, "Pat Tools", "pat", pat, "tools_pat_again") end
    if H.phase == "tools_pat_again" then
        s.first = s.first or s.ids[1]
        return bring(PAT, "Pat Tools", "pat_again", pat, "tools_pat_back")
    end
    if H.phase == "tools_pat_back" then
        -- The first Pat was met when the player walked up; nobody met this one.
        check("tools_pat_new_body", s.ids[1] ~= s.first and #met == 1 and pat().met == false,
            tostring(s.first) .. " then " .. tostring(s.ids[1]) .. ", met events=" .. #met .. " met=" .. tostring(pat().met))
        return setPhase("tools_family", current)
    end
    if H.phase == "tools_family" then return bring(FAMILY, "The Tools Family", "family", family, "tools_family_away") end
    if H.phase == "tools_family_away" then return away(FAMILY, "The Tools Family", "family", family, "tools_home") end

    if H.phase == "tools_home" then
        click(entry("Hermit Tools", "ShowHome"))
        check("tools_home", logged("12093, 6729, 0") ~= nil, tostring(logged("Hermit Tools")))
        local menu = openMenu(player)
        local story = menuRow(select(2, menuRow(menu, text("Menu"))), text("OfferStory"))
        menu:closeAll()
        click(story)
        return setPhase("tools_story", current)
    end

    -- LF's window opens by itself and is answered: on your own.
    if H.phase == "tools_story" then
        local window = SC.ScenarioUI.window()
        if not window then
            if waited(10000) then return fail("story", "no window; " .. tostring(logged("[LivingFellows/debug] "))) end
            return
        end
        if not s.storyAt then
            s.storyAt = current
            return
        end
        if current - s.storyAt < 1500 then return end
        if not s.storyShot then
            s.storyShot = true
            check("tools_story_window", isGamePaused() and #window.lfList.items == 2, "rows=" .. #window.lfList.items)
            return shot("story")
        end
        if not s.picked then
            s.picked = true
            window.lfList:onMouseDown(20, window.lfList.items[1].height + window.lfList.items[2].height / 2)
            return
        end
        window.lfButton:forceClick()
        check("tools_story_answered", SC.ScenarioUI.window() == nil and select(2, addon.scenarios.current()) == "none",
            tostring(select(2, addon.scenarios.current())) .. " speed=" .. tostring(getGameSpeed()))
        return setPhase("tools_save", current)
    end

    if H.phase == "tools_save" then
        if not waited(2000) then return end
        local written, why = SC.Runtime.save()
        check("tools_saved", written == true, "saved=" .. tostring(written) .. " " .. tostring(why))
        return setPhase("tools_support", current)
    end

    if H.phase == "tools_support" then
        if not s.panel then
            local opened, root = pcall(SC.UI.open, "support")
            check("tools_support_open", opened and root and root.selectedTab == "support", tostring(root))
            s.panel = true
            return
        end
        if not waited(1500) then return end
        local content = SC.UI.instance.detail.content
        if not s.scrolled then
            -- The heading, by the text LF drew.
            for _, child in pairs(content:getChildren()) do
                if child.name == SC.UI.text("UI_SC_Addons_Heading") then s.heading = child:getY() end
                if type(child.name) == "string" and child.name:find("Live tools probe 1", 1, true) then s.line = child.name end
            end
            content:setYScroll(-math.max(0, math.min((s.heading or 0) - 40, content:getScrollHeight() - content:getHeight())))
            s.scrolled = current
            return
        end
        if current - s.scrolled < 1200 then return end
        shot("support")
        check("tools_support_list", s.heading ~= nil and s.line ~= nil, tostring(s.line))
        return setPhase("tools_health", current)
    end

    -- The slow task (named the third time) and the failing one.
    if H.phase == "tools_health" then
        if not (logged("breaks failed") and logged("drags was slow")) and not waited(120000) then return end
        local slow, failed = logged("tasks.drags was slow 3 times"), logged("breaks failed")
        check("tools_slow_named", slow ~= nil, tostring(slow))
        check("tools_failure_placed", failed ~= nil and failed:find("line %d+") ~= nil
            and failed:find("callback in SCAddonToolsProbe.lua", 1, true) ~= nil and failed:find("Users", 1, true) == nil,
            tostring(failed))
        local report = {}
        SC.ApiHost.appendSupportSummary(report)
        local own
        for _, line in ipairs(report) do if line:find("API health live.tools", 1, true) then own = line end end
        check("tools_report_line", own ~= nil and own:find(" 0 over", 1, true) == nil, tostring(own))
        return finish()
    end
end

SCRealSandboxHarnessProbes = SCRealSandboxHarnessProbes or {}
SCRealSandboxHarnessProbes.SCAddonToolsProbe = Probe
return Probe
