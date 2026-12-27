-- SPDX-License-Identifier: MIT
-- Disposable camp clone. The 0.27.483 answers to player feedback in the real
-- game: the bandit choice in Options > Mods, saved habits, the text above the
-- player at Strange Folk, a lost storage and a squad that can't leave.
-- stage saves the world; resume loads that clone and reads the habits again.
local Probe = {}
local CONFIG_FILE = "LivingFellowsHarness/config.ini"
local FOLK, NAME = "live.probe:pike", "Robin"
local HABITS = { smokingHabit = "social", drinkingHabit = "recovery", nextSmokeHour = 90000.5,
    nextDrinkHour = 90001.5, nextPeeHour = 90002.5, lastShowerHour = 0.25 }
local LINES = { "LF_LIVE_LINE_A", "LF_LIVE_LINE_B" }
local halos = {}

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

local mode = configured("player_feedback")
local folkDefined, folkWhy
if mode == "stage" and LivingFellows and LivingFellows.API and LivingFellows.API.supports("1.4") then
    local addon, reason = LivingFellows.API.addon({ id = "live.probe", name = "Live probe", version = "1", api = "1.4" })
    folkWhy = reason
    if addon then
        folkDefined, folkWhy = addon.folk.define({ name = "pike",
            identity = { forename = "Pike", surname = "Tester", gender = "female" },
            appearance = { outfit = "Tourist" }, where = { roadside = true }, moves = "roadside",
            lines = { no = { "Not today, friend." } },
            menu = {
                { name = "works", label = "Probe works", run = function() return { stage = "works" } end },
                { name = "items", label = "Probe items", run = function()
                    return { ask = { "Base.Katana" }, stage = "works" } end },
                { name = "declines", label = "Probe declines", run = function() return nil end },
                { name = "spoken", label = "Probe spoken", run = function() return { say = "no" } end },
                { name = "breaks", label = "Probe breaks", run = function() error("live_probe_secret_detail") end },
            } })
    end
end

local function squareAt(x, y, z) return getCell():getGridSquare(math.floor(x), math.floor(y), math.floor(z or 0)) end

local function near(U, object, first, last, accept)
    local x, y, z = U.position(object)
    for radius = first, last do
        for dx = -radius, radius do
            for dy = -radius, radius do
                if math.max(math.abs(dx), math.abs(dy)) == radius then
                    local square = squareAt(x + dx, y + dy, z)
                    if square and U.isSquareFree(square) and accept(square) then return square end
                end
            end
        end
    end
end

local function pageText(root)
    local rows = {}
    for _, child in ipairs(root.detail.content.childrenInOrder or {}) do
        local value = child.name or child.title or child.text
        if type(value) == "string" then rows[#rows + 1] = value end
    end
    return table.concat(rows, " ")
end

local function contains(page, key, ...) return page:find(getText(key, ...), 1, true) ~= nil end

-- Brings a line of the page into view, then the caller waits before a picture.
local function scrollTo(root, key)
    local panel = root.detail.content
    local wanted = getText(key):sub(1, 24)
    for _, child in ipairs(panel.childrenInOrder or {}) do
        local value = child.name or child.title
        if type(value) == "string" and value:find(wanted, 1, true) then
            panel:setYScroll(-math.min(math.max(0, panel:getScrollHeight() - panel:getHeight()),
                math.max(0, child:getY() - 120)))
            return true
        end
    end
end

local function findNamed(menu, name, depth)
    if not menu or depth > 6 then return nil end
    for _, option in ipairs(menu.options or {}) do
        if type(option) == "table" then
            if option.name == name then return option, menu end
            local sub = option.subOption and menu:getSubMenu(option.subOption)
            local found, holder = findNamed(sub, name, depth + 1)
            if found then return found, holder end
        end
    end
end

local function menuNames(menu, depth, out)
    out = out or {}
    for _, option in ipairs(menu and menu.options or {}) do
        if type(option) == "table" then
            out[#out + 1] = tostring(option.name)
            if option.toolTip then out[#out + 1] = tostring(option.toolTip.description) end
            if option.subOption and depth < 6 then menuNames(menu:getSubMenu(option.subOption), depth + 1, out) end
        end
    end
    return out
end

local function placeFolk(SC, id, square)
    local definition = SC.Oddballs.definition(id)
    if not definition then return nil, "not_defined" end
    local point = { x = square:getX(), y = square:getY(), z = square:getZ() }
    return SC.Factions.createOddballGroup({ kind = definition.kind or "roamer", spawn = point, anchor = point,
        house = { id = "feedback-live-" .. id, anchor = point, interior = { point }, openings = {},
            bounds = { x1 = point.x - 8, x2 = point.x + 8, y1 = point.y - 8, y2 = point.y + 8, z = point.z },
            roomGroup = "outdoor_fixture" } }, definition, id ~= FOLK)
end

local function watchHalos()
    if Probe.watching then return end
    Probe.watching = true
    local methods = __classmetatables[IsoPlayer.class].__index
    local original = methods.setHaloNote
    methods.setHaloNote = function(object, value, ...)
        halos[#halos + 1] = tostring(value)
        print("[Feedback] halo " .. tostring(value))
        return original(object, value, ...)
    end
end

function Probe.step(H, current, check, result, setPhase)
    local SC, U = LivingFellows, LivingFellows.GameplayUtil
    H.feedback = H.feedback or {}
    local s, player = H.feedback, H.player
    local phase = H.phase
    local function age() return current - H.phaseStartedAt end
    local function go(name) setPhase("feedback_" .. name, current) end
    local function fail(name, why)
        result("FAIL", "feedback_" .. name, tostring(why))
        setPhase("finish", current)
    end
    local function shot(name) getCore():TakeFullScreenshot("lf-feedback-" .. name .. ".png") end
    local function habitsMatch(record)
        local down, wrong = record.state.downtime, {}
        for key, value in pairs(HABITS) do
            if down[key] ~= value then wrong[#wrong + 1] = key .. "=" .. tostring(down[key]) end
        end
        local lines = down.mediaLines or {}
        if lines[1] ~= LINES[1] or lines[2] ~= LINES[2] then wrong[#wrong + 1] = "mediaLines=" .. tostring(lines[1]) end
        return #wrong == 0, #wrong == 0 and "all seven fields" or table.concat(wrong, " ")
    end

    if phase == "feedback_setup" then
        if age() < 3000 then return end
        watchHalos()
        player:getInventory():clear()
        if mode == "resume" then
            local found
            for _, actor in ipairs(SC.Registry.living()) do
                local record = SC.Registry.byId(SC.Registry.idOf(actor))
                if record and record.identity and record.identity.forename == NAME then found = record end
            end
            if not found then
                if age() > 25000 then fail("habits_after_load", "the saved companion did not come back") end
                return
            end
            check("feedback_habits_after_load", habitsMatch(found))
            local missing = 0
            for _, row in ipairs(SC.BaseLife.storageRows(nil, true)) do
                local _, _, reason, complete = SC.BaseLife.resolveContainer(row, true)
                if complete and reason then missing = missing + 1 end
            end
            check("feedback_lost_storage_after_load", missing == 1, "storages reported as gone: " .. missing)
            setPhase("finish", current)
            return
        end
        for _, actor in ipairs(SC.Registry.living()) do SC.Actor.remove(actor) end
        local square = near(U, player, 2, 8, function(tile) return tile:isSafeToSpawn() ~= false end)
        if not square then return fail("spawn", "no free square") end
        local ticket, why = SC.Actor.beginSpawn(square, { recruited = true,
            identity = { forename = NAME, surname = "Tester", gender = "woman", outfit = "Generic01" } })
        if not ticket then return fail("spawn", why) end
        s.ticket = ticket
        go("spawn")
    elseif phase == "feedback_spawn" then
        local actor, why = SC.Actor.pollSpawn(s.ticket)
        if not actor then
            if why ~= "spawn_pending" or age() > 15000 then fail("spawn", why) end
            return
        end
        s.actor, s.id = actor, SC.Registry.idOf(actor)
        local record = SC.Registry.byId(s.id)
        local down = record.state.downtime or {}
        record.state.downtime = down
        for key, value in pairs(HABITS) do down[key] = value end
        down.mediaLines = { LINES[1], LINES[2] }
        local ledger = down.mediaLines
        local first = SC.Commands.issue(s.id, "follow", nil, player)
        local second = SC.Commands.issue(s.id, "stay", nil, player)
        SC.Commands.adjustRelationship(actor, 2, 1)
        local same, detail = habitsMatch(record)
        check("feedback_habits_after_orders", first and second and same
            and record.state.downtime.mediaLines == ledger, detail .. " after two orders and a change of trust")
        go("options_open")

    -- Options > Mods, with the game's own screen and Apply.
    elseif phase == "feedback_options_open" then
        if age() < 1000 then return end
        ToggleEscapeMenu(getCore():getKey(KeybindId.MAIN_MENU))
        local screen = MainScreen.instance and MainScreen.instance.mainOptions
        if not screen then return fail("options_screen", "no options screen in the pause menu") end
        screen:toUI()
        screen:setVisible(true)
        screen.tabs:activateView(getText("UI_mainscreen_mods"))
        s.screen = screen
        s.option = PZAPI.ModOptions:getOptions("LivingFellows"):getOption("banditCamps")
        local control = s.option and s.option.element
        if not control then return fail("options_row", "the option has no control on the screen") end
        local panel = screen.tabs:getActiveView()
        panel:setYScroll(-math.max(0, control:getY() - 260))
        s.world = { SC.Config.get("banditFactionEnabled"), SC.Config.get("banditFactionDailySpawnChancePercent"),
            SC.Config.get("banditFactionSpawnCooldownDays") }
        check("feedback_options_row", #control.options == 4 and control.selected == 1
            and control:getOptionTooltip(1) == getText("UI_SC_ModOptions_BanditCamps_Tooltip"),
            "choices=" .. #control.options .. " selected=" .. tostring(control.selected)
                .. " explanation=" .. tostring(control:getOptionTooltip(1)):sub(1, 60))
        control.isMouseOver = function() return true end
        control.getMouseX, control.getMouseY = function() return 60 end, function() return 10 end
        go("options_shot")
    elseif phase == "feedback_options_shot" then
        if age() < 900 then return end
        if not s.closedShot then
            shot("options")
            s.closedShot = true
            local control = s.option.element
            control.isMouseOver, control.getMouseX, control.getMouseY = nil, nil, nil
            control.expanded = true
            control:showPopup()
            s.popup = current
            return
        end
        if current - s.popup < 900 then return end
        shot("options-choices")
        s.option.element.expanded = false
        s.option.element:hidePopup()
        go("options_apply")
    elseif phase == "feedback_options_apply" then
        if age() < 500 then return end
        local before = s.world
        local function choose(index)
            s.option.element.selected = index
            s.screen:apply(false)
            return SC.Config.get("banditFactionEnabled"), SC.Config.get("banditFactionDailySpawnChancePercent"),
                SC.Config.get("banditFactionSpawnCooldownDays")
        end
        local report, okay = {}, true
        local wanted = {
            { 3, before[1], math.max(1, math.floor(before[2] / 2)), before[3] * 2 },
            { 4, before[1], math.min(100, before[2] * 2), math.max(1, before[3] / 2) },
            { 2, false, before[2], before[3] },
            { 4, before[1], math.min(100, before[2] * 2), math.max(1, before[3] / 2) },
            { 1, before[1], before[2], before[3] },
        }
        for _, row in ipairs(wanted) do
            local on, chance, days = choose(row[1])
            report[#report + 1] = row[1] .. ":" .. tostring(on) .. "/" .. tostring(chance) .. "%/" .. tostring(days) .. "d"
            okay = okay and on == row[2] and chance == row[3] and days == row[4]
        end
        check("feedback_options_apply", okay, table.concat(report, " "))
        ToggleEscapeMenu(getCore():getKey(KeybindId.MAIN_MENU))
        go("folk_place")

    -- The text above the player at Strange Folk.
    elseif phase == "feedback_folk_place" then
        if age() < 1500 then return end
        if folkDefined ~= true then return fail("folk_define", folkWhy) end
        SC.UI.close()
        s.folk = s.folk or {}
        local id = s.folk[1] and "fan_corey_biggs" or FOLK
        local home = player:getCurrentSquare()
        local square = near(U, player, 2, 6, function(tile)
            return tile:isOutside() == home:isOutside() and U.canSee(player, tile) ~= false
                and U.isClearActorSpawnSquare(tile) == true
        end)
        if not square then return fail("folk_place", "no free square in sight") end
        local group, why = placeFolk(SC, id, square)
        if not group then return fail("folk_place", id .. ": " .. tostring(why)) end
        s.folk[#s.folk + 1] = { id = id, group = group }
        go("folk_wait")
    elseif phase == "feedback_folk_wait" then
        local entry = s.folk[#s.folk]
        entry.actor = SC.OddballKit.livingActor(entry.group, 1)
        if not entry.actor then
            if age() > 60000 then fail("folk_wait", entry.id .. " got no body") end
            return
        end
        if #s.folk < 2 then return go("folk_place") end
        s.case = 1
        go("folk_menu")
    elseif phase == "feedback_folk_menu" then
        if age() < 4000 then return end
        local cases = {
            { 1, "Probe works", false },
            { 1, "Probe items", "UI_SC_Oddball_ItemsMissing" },
            { 1, "Probe declines", "UI_SC_Oddball_ActionUnavailable" },
            { 1, "Probe spoken", false },
            { 1, "Probe breaks", "UI_SC_Oddball_ActionUnavailable" },
            { 2, "Ask what Corey wrote", "UI_SC_Oddball_CoreyDiaryRecalled" },
        }
        local case = cases[s.case]
        if not case then
            s.home = { player:getX(), player:getY(), player:getZ() }
            return go("house_spawn")
        end
        local entry = s.folk[case[1]]
        if s.chosen then
            if current - s.chosen < 700 then return end
            local shown = halos[s.heard + 1]
            local wanted = case[3] and getText(case[3]) or nil
            shot("folk-" .. s.case)
            check("feedback_folk_" .. case[2]:gsub(" ", "_"), shown == wanted and #halos <= s.heard + 1,
                "above the player: " .. tostring(shown) .. ", expected " .. tostring(wanted))
            s.chosen, s.case = nil, s.case + 1
            H.phaseStartedAt = current - 1500
            return
        end
        if U.distance(entry.actor, player) > 5 then
            local tile = near(U, entry.actor, 2, 4, function() return true end)
            if tile then player:teleportTo(tile:getX() + 0.5, tile:getY() + 0.5, tile:getZ()) end
            H.phaseStartedAt = current - 2500
            return
        end
        local context = ISContextMenu.get(0, 200, 200)
        SC.UIContext.fillWorldObjectContextMenu(0, context, { entry.actor }, false)
        local option = findNamed(context, case[2], 1)
        local names = table.concat(menuNames(context, 1), " | ")
        pcall(function() context:setVisible(false) end)
        if not option or option.notAvailable then return fail("folk_menu", case[2] .. " not offered: " .. names) end
        if s.case == 1 or s.case == 6 then
            check("feedback_menu_no_codes_" .. case[1], not names:find("Story:", 1, true)
                and not names:find("%l_%l"), names:sub(1, 400))
        end
        s.heard, s.chosen = #halos, current
        option.onSelect(option.target, option.param1, option.param2, option.param3, option.param4, option.param5,
            option.param6, option.param7, option.param8)

    -- A household says no twice and then yes to letting the player in.
    elseif phase == "feedback_house_spawn" then
        if age() < 1000 then return end
        if not s.house then
            SC.Config._setForTests("debugSpawnEnabled", true)
            local okay, id = SC.Factions.debugSpawnHousehold(player, 1)
            if not okay then return fail("house_spawn", id) end
            s.house = SC.Factions.group(id)
        end
        local member = s.house.members[1]
        local record = member.actorId and SC.Registry.byId(member.actorId)
        if not record or not record.actor then
            if age() > 60000 then fail("house_spawn", "no body after 60 s") end
            return
        end
        s.host = record.actor
        local tile = near(U, s.host, 1, 3, function(square)
            return square:getRoom() == s.host:getCurrentSquare():getRoom()
        end)
        if not tile then return fail("house_spawn", "no free square beside them") end
        player:teleportTo(tile:getX() + 0.5, tile:getY() + 0.5, tile:getZ())
        s.case = 1
        go("house_ask")
    elseif phase == "feedback_house_ask" then
        if age() < 5000 then return end
        local answers = { { "aiming", "UI_SC_Faction_LowerWeapon" }, { "stranger", "UI_SC_Faction_TrustTooLow" },
            { "trusted", "UI_SC_Faction_AccessGranted" } }
        local answer = answers[s.case]
        if not answer then
            s.step = 1
            return go("contract")
        end
        if s.chosen then
            if current - s.chosen < 700 then return end
            shot("house-" .. answer[1])
            check("feedback_house_" .. answer[1], halos[s.heard + 1] == getText(answer[2]) and #halos == s.heard + 1
                and s.house.social.access.state == (s.case == 3 and "guest" or s.case == 2 and "denied" or "lower_weapon"),
                "above the player: " .. tostring(halos[s.heard + 1]) .. " access=" .. tostring(s.house.social.access.state))
            s.chosen, s.case = nil, s.case + 1
            H.phaseStartedAt = current - 2500
            return
        end
        if s.case == 3 then SC.Factions.forceStanding(s.house.id, "Trusted")
        else SC.Factions.forceStanding(s.house.id, "Wary") end
        local context = ISContextMenu.get(0, 200, 200)
        SC.UIContext.fillWorldObjectContextMenu(0, context, { s.host }, false)
        local option = findNamed(context, getText("UI_SC_Faction_RequestAccess"), 1)
        local names = table.concat(menuNames(context, 1), " | ")
        pcall(function() context:setVisible(false) end)
        if not option then return fail("house_menu", names) end
        if s.case == 1 then player:setIsAiming(true) end
        s.heard, s.chosen = #halos, current
        option.onSelect(option.target, option.param1, option.param2, option.param3, option.param4, option.param5,
            option.param6, option.param7, option.param8)
        player:setIsAiming(false)

    -- A promise made and broken from the same right-click menu.
    elseif phase == "feedback_contract" then
        if s.step > 1 and s.pictured ~= s.step and age() > 400 then
            s.pictured = s.step
            shot("contract-" .. s.step - 1)
        end
        if age() < 1200 then return end
        local rows = { "UI_SC_Faction_AcceptContract", "UI_SC_Faction_WithdrawContract",
            "UI_SC_Faction_WithdrawConfirmAction" }
        local social = s.house.social
        if s.step == 1 and not s.offered then
            s.offered = true
            local okay, why = SC.FactionContracts.debugOffer(s.house.id, "supply")
            if not okay then return fail("contract_offer", why) end
        end
        if s.step > #rows then
            player:teleportTo(s.home[1], s.home[2], s.home[3])
            return go("storage")
        end
        local context = ISContextMenu.get(0, 200, 200)
        local built, why = pcall(SC.UIContext.fillWorldObjectContextMenu, 0, context, { s.host }, false)
        local option = built and findNamed(context, getText(rows[s.step]), 1)
        local names = built and table.concat(menuNames(context, 1), " | ") or tostring(why)
        pcall(function() context:setVisible(false) end)
        if not option then return fail("contract_menu_" .. s.step, "row missing: " .. names:sub(-260)) end
        s.heard = #halos
        local ran, broke = pcall(option.onSelect, option.target, option.param1, option.param2, option.param3,
            option.param4, option.param5, option.param6, option.param7, option.param8)
        local active = social.contract.active
        local wanted = ({ active ~= nil, active ~= nil, active == nil })[s.step]
        local shown = table.concat(halos, " / ", s.heard + 1)
        check("feedback_contract_" .. s.step, ran and wanted and shown ~= "" and not shown:find("%l_%l"),
            "active=" .. tostring(active ~= nil) .. " above the player: " .. shown .. " " .. tostring(broke or ""))
        s.step = s.step + 1
        H.phaseStartedAt = current

    -- A marked storage that is gone.
    elseif phase == "feedback_storage" then
        if age() < 1500 then return end
        local core = SC.BaseLife.active().core
        local square = near(U, core, 1, 14, function(tile)
            return SC.BaseLife.isInside(tile) and U.distance(tile, player) > 1
        end)
        if not square then return fail("storage", "no free square in camp") end
        local crate = IsoThumpable.new(getCell(), square, "carpentry_01_16", false, {})
        crate:setIsContainer(true)
        crate:setContainer(ItemContainer.new("crate", square, crate))
        square:AddSpecialObject(crate)
        local okay, row = SC.BaseLife.registerStorage(crate, "tools")
        if not okay then return fail("storage", row) end
        s.crate, s.square, s.row = crate, square, row
        local root = SC.UI.open("base", s.id)
        s.before = pageText(root)
        s.rows = #SC.BaseLife.storageRows(nil, true)
        local clock = getTimestampMs
        local resolve = SC.BaseLife.resolveContainer
        local function build()
            local start = clock()
            for _ = 1, 20 do root.detail:rebuild(false) end
            return (clock() - start) / 20
        end
        build()
        local full = build()
        SC.BaseLife.resolveContainer = function() return nil end
        local bare = build()
        SC.BaseLife.resolveContainer = resolve
        print("[Feedback] base page " .. full .. " ms with the storage check, " .. bare .. " ms without, storages=" .. s.rows)
        check("feedback_storage_present", not contains(s.before, "UI_SC_Base_StorageMissing"),
            "no warning while all " .. s.rows .. " storages stand; page " .. full .. " ms, " .. bare .. " ms without the check")
        square:transmitRemoveItemFromSquare(crate)
        go("storage_gone")
    elseif phase == "feedback_storage_gone" then
        if age() < 1000 then return end
        local root = SC.UI.open("base", s.id)
        root.detail:rebuild(false)
        if not s.scrolled then
            local page = pageText(root)
            local first = page:find(getText("UI_SC_Base_StorageMissing"):sub(1, 30), 1, true)
            local second = first and page:find(getText("UI_SC_Base_StorageMissing"):sub(1, 30), first + 5, true)
            local after = first and page:find(getText("UI_SC_Base_RemoveStorage", s.square:getX(), s.square:getY(),
                s.square:getZ()), first, true)
            check("feedback_storage_gone", first ~= nil and second == nil and after ~= nil and after - first < 160,
                "one warning, right above its own Unmark button")
            s.scrolled = current
        end
        scrollTo(root, "UI_SC_Base_StorageMissing")
        if current - s.scrolled < 900 then return end
        shot("storage")
        go("trip")

    -- The expedition page: no car, no key, no fuel, and a squad that can leave.
    elseif phase == "feedback_trip" then
        if age() < 1200 then return end
        SC.Commands.issue(s.id, "set_group", { group = "alpha" }, player)
        SC.Commands.issue(s.id, "follow", nil, player)
        local tile = near(U, player, 1, 4, function() return true end)
        if tile then s.actor:teleportTo(tile:getX() + 0.5, tile:getY() + 0.5, tile:getZ()) end
        getGameTime():setTimeOfDay(11)
        -- The seed camp has cars of its own, so these trips use a fresh parking area.
        local spot
        for radius = 5, 30 do
            for dx = -radius, radius do
                for dy = -radius, radius do
                    if not spot and math.max(math.abs(dx), math.abs(dy)) == radius then
                        local clear = true
                        for ax = -4, 4 do
                            for ay = -5, 5 do
                                local around = squareAt(player:getX() + dx + ax, player:getY() + dy + ay, 0)
                                if clear and (not around or not around:isOutside() or not U.isSquareFree(around)
                                    or not SC.BaseLife.withinWorkReach(around)) then clear = false end
                            end
                        end
                        if clear then spot = squareAt(player:getX() + dx, player:getY() + dy, 0) end
                    end
                end
            end
            if spot then break end
        end
        if not spot then return fail("trip_car", "no open ground for a car") end
        local marked, zone = SC.BaseLife.beginZone("parking", { x = spot:getX() - 4, y = spot:getY() - 5, z = 0 })
        if marked then
            marked, zone = SC.BaseLife.finishZone({ x = spot:getX() + 4, y = spot:getY() + 5, z = 0 }, "Probe parking")
        end
        if not marked then return fail("trip_parking", zone) end
        s.spot, s.zone = spot, type(zone) == "table" and zone.id or zone
        s.trips = {
            { "nocar", "drive", "UI_SC_Expedition_NoUsableCar" },
            { "nokey", "drive", "UI_SC_HomeTrip_NeedsKey", "car" },
            { "nofuel", "drive", "UI_SC_Expedition_CarNeedsFuel", "key" },
            { "walk", "straight" },
        }
        s.trip = 1
        go("trip_review")
    elseif phase == "feedback_trip_review" then
        if age() < 1500 then return end
        local trip = s.trips[s.trip]
        if not trip then
            SC.UI.close()
            return go("save")
        end
        if trip[4] == "car" and not s.car then
            s.car = addVehicleDebug("Base.CarNormal", IsoDirections.N, nil, s.spot)
            s.car:setAlarmed(false)
            s.car:repair()
            local tank = s.car:getPartById("GasTank")
            tank:setContainerContentAmount(0)
            H.phaseStartedAt = current
            return
        end
        if trip[4] == "key" and not s.key then
            s.key = s.car:createVehicleKey()
            s.actor:getInventory():AddItem(s.key)
        end
        local root = SC.UI.open("expeditions", s.id)
        local draft = root.detail.expeditionDraft
        if not draft then return fail("trip_draft", "no draft on the page") end
        draft.group, draft.kind, draft.leaderId = "alpha", "scout", s.id
        if not s.place then
            SC.UIExpeditions.onButton(root.detail, { scExpeditionAction = "browse_places" })
            draft = root.detail.expeditionDraft
            local best
            for _, place in ipairs(draft.places or {}) do
                local approach = SC.ExpeditionPlaces.plannedApproach(place, s.actor)
                if approach then
                    local dx, dy = approach.x - player:getX(), approach.y - player:getY()
                    local far = math.sqrt(dx * dx + dy * dy)
                    if far >= 40 and (not best or far < best) then best, s.place = far, place.id end
                end
            end
            if not s.place then
                return fail("trip_place", "no place in reach, rows=" .. #(draft.places or {}) .. " " .. tostring(draft.placeError))
            end
            print("[Feedback] destination " .. tostring(s.place) .. " at " .. math.floor(best) .. " tiles")
        end
        draft.kind, draft.style, draft.hours, draft.group = "scout", "stealth", 2, "alpha"
        draft.leaderId, draft.placeId, draft.travelMode = s.id, s.place, trip[2]
        draft.parkingZoneId, draft.vehicleSqlId = trip[2] == "drive" and s.zone or nil, nil
        SC.UIExpeditions.onButton(root.detail, { scExpeditionAction = "review" })
        s.reviewed = current
        go("trip_result")
    elseif phase == "feedback_trip_result" then
        local trip, root = s.trips[s.trip], SC.UI.instance
        if SC.UIExpeditions.launchPending(root.detail) then
            if age() > 20000 then fail("trip_review", "the check never finished") end
            return
        end
        if age() < 800 then return end
        local draft, page = root.detail.expeditionDraft, pageText(root)
        if trip[3] then scrollTo(root, "UI_SC_Expedition_CannotLeave") else scrollTo(root, "UI_SC_Expedition_RadioHint") end
        if age() < 1600 then return end
        if not trip.shot then
            shot("trip-" .. trip[1])
            trip.shot = current
        end
        -- The picture is taken after this tick; leave the page up for it.
        if current - trip.shot < 500 then return end
        local radio = contains(page, "UI_SC_Expedition_RadioHint")
        local stay = contains(page, "UI_SC_Expedition_CannotLeave") or page:find("can't leave yet", 1, true) ~= nil
        local shown = page:match("(The squad can't leave yet%.[^|]-%.) ") or "-"
        if trip[3] then
            check("feedback_trip_" .. trip[1], contains(page, "UI_SC_Expedition_CannotLeaveReason", getText(trip[3]))
                and not radio, "code=" .. tostring(draft.previewError) .. " page: " .. shown)
        else
            check("feedback_trip_" .. trip[1], draft.preview ~= nil and radio and not stay,
                "ready=" .. tostring(draft.preview ~= nil) .. " radio text=" .. tostring(radio) .. " " .. shown)
        end
        SC.UIExpeditions.onButton(root.detail, { scExpeditionAction = "edit" })
        s.trip = s.trip + 1
        go("trip_review")
    elseif phase == "feedback_save" then
        if age() < 1500 then return end
        check("feedback_saved", SC.Runtime.save(), "stage world saved")
        setPhase("finish", current)
    end
end

SCRealSandboxHarnessProbes = SCRealSandboxHarnessProbes or {}
SCRealSandboxHarnessProbes.SCPlayerFeedbackProbe = Probe
return Probe
