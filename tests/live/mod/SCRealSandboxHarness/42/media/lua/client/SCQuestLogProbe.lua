-- SPDX-License-Identifier: MIT
-- Disposable clone. A fixture add-on registers before the seal, then uses
-- the public quest API. The probe drives the real panel and observes native UI.
local Probe = {}
local function configured()
    local path = "LivingFellowsHarness/config.ini"
    local storage = type(getModStorage) == "function" and getModStorage() or nil
    local reader = storage and storage:reader(path)
        or type(getFileReader) == "function" and getFileReader(path, true) or nil
    if not reader then return end
    local mode
    while true do
        local line = reader:readLine()
        if not line then break end
        mode = line:match("^quest_log_mode=(%w+)$") or mode
    end
    reader:close()
    return mode
end

local mode = configured()
local addon, stageReason, loaded, routePoint
local dropped, notices = {}, {}
local originalThink
local function route(ticked)
    return { title = "Probe route", text = "A long notebook entry should wrap in the panel at both text sizes. "
        .. "The map button opens the place beside the starting square. This entry can be read without a companion.",
        giver = "Probe fixture", place = "Near the starting point", at = routePoint,
        steps = { { text = "Check the starting point", done = ticked }, { text = "Read the map" } } }
end

if mode == "stage" or mode == "resume" then
    local SC = LivingFellows
    if SC and SC.API and SC.API.supports("1.4") then
        addon, stageReason = SC.API.addon({ id = "live.notebook", name = "Notebook probe", version = "1", api = "1.4" })
    end
    if addon and addon.quests then
        originalThink = SC.AddonPlayer.think
        SC.AddonPlayer.think = function(owner, line)
            local okay, reason = originalThink(owner, line)
            if okay then
                for _, kind in ipairs({ "New", "DoneThought", "FailedThought" }) do
                    if line == getText("UI_SC_Notebook_" .. kind) then
                        notices[#notices + 1] = { kind = kind, time = SC.GameplayUtil.nowMs() }
                    end
                end
            end
            return okay, reason
        end
        addon.events.on("quest.dropped", function(event)
            dropped[#dropped + 1] = { name = event.name, state = addon.quests.get(event.name).state }
        end)
        addon.events.on("game.ready", function()
            local q = addon.quests
            if mode == "resume" then
                loaded = { route = q.get("route"), spare = q.get("spare"), late = q.get("late"), kept = q.get("kept") }
                return
            end
            local player = getSpecificPlayer(0)
            routePoint = { x = math.floor(player:getX()) + 12, y = math.floor(player:getY()) + 8,
                z = math.floor(player:getZ()) }
            local ok, reason = q.set("route", route(false))
            if ok then ok, reason = q.set("spare", { title = "Probe spare note", canDrop = true, quiet = true }) end
            if ok then ok, reason = q.set("late", { title = "Probe missed meeting" }) end
            if ok then ok, reason = q.set("kept", { title = "Probe saved note", quiet = true }) end
            loaded, stageReason = ok, reason
        end)
    end
end

local function find(controls, key, value)
    for _, control in ipairs(controls or {}) do
        if control[key] == value then return control end
    end
end

-- Send clicks through the same Java hit testing as the story window.
local function click(root, button)
    if not button or not button:isReallyVisible() then return false end
    local x = button:getAbsoluteX() + button:getWidth() / 2
    local y = button:getAbsoluteY() + button:getHeight() / 2
    local list = UIManager.getUI()
    for index = list:size() - 1, 0, -1 do
        local element = list:get(index)
        if element:isVisible() and element:isPointOver(x, y)
            and element:onConsumeMouseButtonDown(0, x - element:getX(), y - element:getY()) then
            element:onConsumeMouseButtonUp(0, x - element:getX(), y - element:getY())
            return element == root.javaObject
        end
    end
    return false
end

local function buttonAt(root, key, value)
    local panel = root.detail.content
    local button = find(panel.childrenInOrder, key, value)
    if not button then return false end
    panel:setYScroll(-math.min(math.max(0, panel:getScrollHeight() - panel:getHeight()),
        math.max(0, button:getY() - 28)))
    return click(root, button)
end

function Probe.step(H, current, check, result, setPhase)
    local SC = LivingFellows
    H.questLog = H.questLog or {}
    local s = H.questLog
    local phase = H.phase
    local function advanced(name) setPhase("questlog_" .. name, current) end
    local function age() return current - H.phaseStartedAt end
    local function restoreFont()
        if s.fonts then
            UIFont, s.fonts = s.fonts, nil
            if SC.UI.instance then SC.UI.instance:applyScreenBounds() end
        end
    end
    local function finish()
        restoreFont()
        if originalThink then SC.AddonPlayer.think = originalThink end
        setPhase("finish", current)
    end
    local function fail(name, detail)
        result("FAIL", "questlog_" .. name, tostring(detail))
        finish()
    end
    local function shot(name) getCore():TakeFullScreenshot("lf-notebook-" .. name .. ".png") end
    local root = SC.UI.instance
    local newest = notices[#notices]
    if mode == "stage" and newest and #notices > (s.shotAt or 0)
        and SC.GameplayUtil.nowMs() - newest.time >= 200 then
        shot(newest.kind)
        s.shotAt = #notices
    end

    if phase == "questlog_load" then
        if not loaded then
            if age() > 10000 then fail("ready", stageReason or "fixture did not reach game.ready") end
            return
        end
        if mode == "resume" then
            if age() < 12000 then return end
            local routeEntry, spare, late, kept = loaded.route, loaded.spare, loaded.late, loaded.kept
            check("questlog_saved_entries", routeEntry and routeEntry.state == "done" and routeEntry.steps[1].done
                and spare and spare.state == "dropped" and late and late.state == "failed"
                and kept and kept.state == "open", "all four states read at the resume game.ready")
            check("questlog_resume_silent", #notices == 0 and #dropped == 0, "no halo or drop event replayed")
            finish()
            return
        end
        root = SC.UI.open("status")
        if not click(root, find(root.tabButtons, "scTab", "more")) then return fail("more", "click did not reach More") end
        advanced("more")
    elseif phase == "questlog_more" then
        if not buttonAt(root, "scMoreTab", "notebook") or root.selectedTab ~= "notebook" then
            return fail("page", "click did not open Notebook")
        end
        advanced("normal")
    elseif phase == "questlog_normal" then
        if age() < 400 then return end
        shot("normal")
        s.normalHeight = root.detail.metrics.fontHeight
        -- Use the game fonts without changing or restarting the user's UI options.
        local fonts = UIFont
        s.fonts = fonts
        UIFont = setmetatable({ Small = fonts.Large }, { __index = function(_, name) return fonts[name] end })
        root:applyScreenBounds()
        advanced("large")
    elseif phase == "questlog_large" then
        if age() < 400 then return end
        check("questlog_font", root.detail.metrics.fontHeight > s.normalHeight, "larger native glyphs and reflow")
        shot("large")
        restoreFont()
        local ok, why = addon.quests.set("route", route(true))
        if not ok then return fail("tick", why) end
        advanced("step")
    elseif phase == "questlog_step" then
        local children = root.detail.content.childrenInOrder
        local label = getText("UI_SC_Notebook_StepDone", "Check the starting point")
        if not find(children, "name", label) then
            if age() > 5000 then fail("step_refresh", "the open page did not show the new tick") end
            return
        end
        shot("step")
        if not buttonAt(root, "scNotebookAction", "map") then return fail("map_button", "map click missed") end
        advanced("map")
    elseif phase == "questlog_map" then
        if age() < 500 then return end
        local map = ISWorldMap_instance
        if not map or not map:isReallyVisible() then return fail("map", "world map did not open") end
        local api = map.mapAPI
        check("questlog_map_center", math.abs(api:getCenterWorldX() - routePoint.x - .5) < .1
            and math.abs(api:getCenterWorldY() - routePoint.y - .5) < .1
            and math.abs(api:getZoomF() - 18) < .05, "native center and zoom")
        shot("map")
        map:close()
        advanced("drop")
    elseif phase == "questlog_drop" then
        if not buttonAt(root, "scNotebookAction", "drop") then return fail("drop_first", "first click missed") end
        local button = find(root.detail.content.childrenInOrder, "scNotebookAction", "drop")
        check("questlog_drop_armed", addon.quests.get("spare").state == "open" and #dropped == 0
            and button.scNotebookLabel == getText("UI_SC_Notebook_DropConfirm"), "first click arms only")
        advanced("confirm")
    elseif phase == "questlog_confirm" then
        if age() < 400 then return end
        shot("confirm")
        if not buttonAt(root, "scNotebookAction", "drop") then return fail("drop_second", "second click missed") end
        advanced("dropped")
    elseif phase == "questlog_dropped" then
        if #dropped == 0 then
            if age() > 5000 then fail("drop_event", "owner did not get quest.dropped") end
            return
        end
        check("questlog_dropped", #dropped == 1 and dropped[1].name == "spare" and dropped[1].state == "dropped",
            "owner heard once after commit")
        local okay, why = addon.quests.finish("route")
        if okay then okay, why = addon.quests.finish("late", "failed") end
        if not okay then return fail("endings", why) end
        advanced("notices")
    elseif phase == "questlog_notices" then
        local kinds, spaced = {}, true
        for index, notice in ipairs(notices) do
            kinds[notice.kind] = true
            if index > 1 and notice.time - notices[index - 1].time < 10000 then spaced = false end
        end
        if not (kinds.New and kinds.DoneThought and kinds.FailedThought) then
            if age() > 65000 then fail("notices", "creation, completion or failure halo did not appear") end
            return
        end
        if (s.shotAt or 0) < #notices then return end
        check("questlog_halo_spacing", spaced, "creation, completion and failure passed through the real halo path")
        check("questlog_saved", SC.Runtime.save(), "stage world saved")
        finish()
    end
end

SCRealSandboxHarnessProbes = SCRealSandboxHarnessProbes or {}
Probe.find, Probe.click, Probe.buttonAt = find, click, buttonAt

SCRealSandboxHarnessProbes.SCQuestLogProbe = Probe
return Probe
