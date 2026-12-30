-- SPDX-License-Identifier: MIT
-- Disposable clone only. The API test bench (tests/addons/api-test-bench,
-- 0.27.465) in the real game. The run installs the bench as its own mod; this
-- probe ticks the bench's three opt-in tests, presses Run all and plays the
-- player's part for the hands-on rows the way a player would: it steps out
-- of the watched circle and back, picks lines with the conversation window's
-- own buttons, and clicks the bench's entries in the real right-click menu.
-- Then it presses Finish and judges every row. A row may skip only for a
-- reason this sandbox cannot provide (no camp, the first
-- save round trip, a sandbox without reanimation).
local Probe = {}

-- Skips a sandbox run cannot avoid, by row and by the start of the reason.
local ALLOWED_SKIPS = {
    ["save round trip"] = "first run in this game",
    ["lf.camp.get"] = "no active camp",
    ["camp job"] = "no active camp",
    ["camp downtime"] = "no active camp",
    ["lf.companions.zombify"] = "zombify_unavailable",
    -- The seed save is an old world; -ScenarioProbe covers the question itself.
    ["the story window"] = "this world was made before the bench was added",
}
-- Events the run itself must produce.
local REQUIRED_EVENTS = {
    "game.ready", "companion.recruited", "order.changed", "spawn.finished", "relationship.changed",
    "inventory.transferred", "move.reached", "move.finished", "escort.finished", "place.entered", "place.left",
    "clear.finished", "dialogue.closed", "standoff.finished", "quest.dropped", "timer.finished",
}
local HANDS_ON = { "lf.dialogue.open", "lf.dialogue topic", "lf.interactions (menu)", "lf.orders (menu)",
    "let go of a notebook entry" }

local function squareAt(x, y, z) return getCell():getGridSquare(x, y, z) end

local function teleport(player, x, y, z)
    return pcall(function() player:teleportTo(x + 0.5, y + 0.5, z) end)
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

local function personMenu(SC, actor, name)
    local context = ISContextMenu.get(0, 200, 200)
    SC.UIContext.fillWorldObjectContextMenu(0, context, { actor }, false)
    return findNamed(context, name, 1), context
end

-- The real right-click menu with this person clicked; clicks the named row.
local function clickMenu(SC, actor, name)
    local option, context = personMenu(SC, actor, name)
    local clicked, why = false, "no menu row named " .. name
    if option and not option.notAvailable and option.onSelect then
        clicked, why = pcall(option.onSelect, option.target, option.param1, option.param2, option.param3,
            option.param4, option.param5)
        why = clicked and "clicked" or tostring(why)
    elseif option then
        why = "the row " .. name .. " is greyed out"
    end
    pcall(function() context:setVisible(false) end)
    return clicked, why
end

-- Clicks the conversation window's button with this label.
local function clickButton(label)
    local ui = LivingFellows.AddonDialogueUI
    local window = ui and ui.window()
    for _, button in ipairs(window and window.lfButtons or {}) do
        if table.concat(button.lfLines or {}, " ") == label then
            button:forceClick()
            return true
        end
    end
    return false
end

-- The seed saves were played with an unlimited weight mod: the player carries
-- far over capacity (a comb handed over would be refused) and the heavy load
-- drains health through the run. Everything but worn clothes is taken out of
-- this cloned save, bags emptied too, not dropped: a pile on the floor in camp
-- gives the residents minutes of floor sorting (no free time for the downtime
-- row) and gives a companion outside loot to pick up.
local function makeRoom(player)
    local inventory = player:getInventory()
    local dropped = 0
    player:setPrimaryHandItem(nil)
    player:setSecondaryHandItem(nil)
    local function empty(container, depth)
        local items = container:getItems()
        for index = items:size() - 1, 0, -1 do
            local item = items:get(index)
            local bag = item and item.getItemContainer and item:getItemContainer() or nil
            if bag and depth < 4 then empty(bag, depth + 1) end
            if item and not (container == inventory and player:getWornItems():contains(item)) then
                container:Remove(item)
                dropped = dropped + 1
            end
        end
    end
    empty(inventory, 0)
    return dropped, string.format("%.1f/%.1f, max %.1f", inventory:getCapacityWeight(),
        inventory:getEffectiveCapacity(player), player:getMaxWeight())
end

local function insideCamp(areas, x, y, z)
    for _, area in ipairs(areas) do
        if z == area.z and x >= area.x1 and x <= area.x2 and y >= area.y1 and y <= area.y2 then return true end
    end
    return false
end

-- A free square 6 m past the camp's edge, the nearest of four straight walks
-- out. Inside a camp, stay is camp duty and idle behaviors wait behind camp
-- work; just outside, the camp's residents stay loaded for its own rows.
local function outsideCamp(areas, x, y, z)
    local best, bestSteps
    for _, direction in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
        for steps = 1, 120 do
            local px, py = x + direction[1] * steps, y + direction[2] * steps
            if not insideCamp(areas, px, py, z) then
                for extra = 6, 12 do
                    local qx, qy = px + direction[1] * extra, py + direction[2] * extra
                    local square = squareAt(qx, qy, z)
                    if square and square:isFree(false) and square:TreatAsSolidFloor()
                        and not insideCamp(areas, qx, qy, z) then
                        if not bestSteps or steps + extra < bestSteps then best, bestSteps = { x = qx, y = qy, z = z }, steps + extra end
                        break
                    end
                end
                break
            end
        end
    end
    return best
end

-- A free square 2 to 3 m from x, y on a straight line with no wall between.
local function besideOnClearLine(x, y, z)
    for _, direction in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
        local previous, best = squareAt(x, y, z), nil
        for step = 1, 3 do
            local square = squareAt(x + direction[1] * step, y + direction[2] * step, z)
            if not square or not square:isFree(false) or not square:TreatAsSolidFloor()
                or square:getMovingObjects():size() > 0 or previous:isBlockedTo(square) then break end
            if step >= 2 then best = { x = x + direction[1] * step, y = y + direction[2] * step, z = z } end
            previous = square
        end
        if best then return best end
    end
end

local function benchRows(B, plans)
    local list = {}
    for _, id in ipairs(B.rows) do
        if plans[B.cases[id].plan] then list[#list + 1] = id end
    end
    return list
end

function Probe.step(H, current, check, result, setPhase)
    local SC = LivingFellows
    H.apiBench = H.apiBench or {}
    local s = H.apiBench
    local B = LFApiTestBench
    local function fail(name, detail)
        result("FAIL", "api_bench_" .. name, tostring(detail))
        setPhase("finish", current)
    end
    local function waited(ms) return current - H.phaseStartedAt >= ms end
    local player = H.player

    if H.phase == "api_bench_load" then
        if not waited(3000) then return end
        if not B then return fail("load", "the bench mod did not load (LFApiTestBench is missing)") end
        if B.unavailable then return fail("load", B.unavailable) end
        if not B.lf.isActive() then
            if waited(60000) then return fail("load", "the bench add-on never became active") end
            return
        end
        if H.config.api_compat_probe == "true" then
            local compat = SCRealSandboxHarnessProbes.SCApiCompatProbe
            if not compat or not compat.checkInstalled(SC, check) then
                return fail("compat", "compatibility add-ons or Support rows missing")
            end
        end
        check("api_bench_loaded", B.apiAsked == "1.0" and B.lf ~= nil and B.lf2 ~= nil and #B.rows == 142 and #B.eventOrder == 31
            and B.cases["event rescue.changed"] ~= nil
            and B.cases["lf.content.get"] ~= nil and B.cases["lf.content.set"] ~= nil,
            "the bench runs API 1.0 with story settings, " .. #B.rows .. " rows")
        local dropped, load = makeRoom(player)
        print("SC_API_BENCH|setup|made room: removed " .. dropped .. " items, now " .. load)
        local camp = B.lf.camp.get()
        local px, py, pz = math.floor(player:getX()), math.floor(player:getY()), math.floor(player:getZ())
        if camp and camp.active and insideCamp(camp.areas or {}, px, py, pz) then
            local spot = outsideCamp(camp.areas, px, py, pz)
            if not spot then return fail("site", "no free square just outside the camp") end
            teleport(player, spot.x, spot.y, spot.z)
            print("SC_API_BENCH|setup|stepped out of camp " .. tostring(camp.id) .. " to " .. spot.x .. "," .. spot.y)
            setPhase("api_bench_settle", current)
            return
        end
        setPhase("api_bench_settle", current)
        return
    end

    if H.phase == "api_bench_settle" then
        if not waited(4000) then return end
        B.options.hurt, B.options.clear, B.options.protect, B.options.zombify = true, true, true, true
        s.assists, s.log = {}, {}
        B.assist = {
            place = function(area) s.assists[#s.assists + 1] = { kind = "place", area = area } end,
            dialogue = function(id) s.assists[#s.assists + 1] = { kind = "dialogue", id = id } end,
            topic = function(id) s.assists[#s.assists + 1] = { kind = "topic", id = id } end,
            interaction = function(id) s.assists[#s.assists + 1] = { kind = "interaction", id = id } end,
            order = function(id) s.assists[#s.assists + 1] = { kind = "order", id = id } end,
            scavenge = function(id) s.assists[#s.assists + 1] = { kind = "scavenge", id = id } end,
            notebook = function(name) s.assists[#s.assists + 1] = { kind = "notebook", name = name } end,
        }
        local started = B.runAll()
        if not started then return fail("run", "Run all refused") end
        print("SC_API_BENCH|run_all|started")
        setPhase("api_bench_run", current)
        return
    end

    if H.phase == "api_bench_run" or H.phase == "api_bench_finish" then
        pcall(Probe.trace, SC, B, s, current)
        -- The bench companion looted a cupboard on the way in one run and then
        -- stood indoors, where rows that need open ground fail.
        Probe.watchOffers(SC, B, s)
        local hand = not s.lootingOff and B.personId("hand")
        if hand then
            s.lootingOff = true
            print("SC_API_BENCH|setup|scavenging off: "
                .. tostring(SC.Commands.issue(hand, "set_scavenge", { enabled = false }, player)))
        end
    end
    if H.phase == "api_bench_run" then
        -- The player's part, one assist at a time, once Run all has queued it.
        -- A part is played between rows, as a player would; the behavior row
        -- waits for the hold order's pick, so that one is played during it.
        local assist = s.assists[1]
        if assist and (not B.current or B.current.id == "behavior runs a timed action") then
            assist.at = assist.at or current
            local done = Probe.assist(SC, B, s, assist, current, player)
            if done then
                print("SC_API_BENCH|assist|" .. assist.kind .. "|" .. tostring(done))
                table.remove(s.assists, 1)
            elseif current - assist.at > 90000 then
                -- Close what it left open, so the next part is not blocked by it.
                local view = SC.AddonDialogue.current()
                print("SC_API_BENCH|assist|" .. assist.kind .. "|timed out; open conversation "
                    .. tostring(view and view.name) .. "/" .. tostring(view and view.phase))
                pcall(SC.AddonDialogue.close)
                if assist.home then teleport(player, assist.home.x, assist.home.y, assist.home.z) end
                table.remove(s.assists, 1)
            end
        end
        local open = B.busy() or #s.assists > 0
        if not open then
            for _, id in ipairs(HANDS_ON) do
                if B.status(id) == "wait" then open = true end
            end
            if B.status("lf.places.watch") == "wait" then open = true end
        end
        -- The sandbox camp's residents take the bench job and activity, and
        -- the bench companion its idle behavior, in their own time: up to six
        -- minutes after the rest is done.
        if not open then
            s.handsDoneAt = s.handsDoneAt or current
            for _, id in ipairs({ "camp job", "behavior runs a timed action" }) do
                if B.status(id) == "wait" and current - s.handsDoneAt < 360000 then open = true end
            end
            -- The activity is offered once the job is done. An add-on activity
            -- scores 24, below a seat (36 and up), bed rest or a wash, so it
            -- wins only while those are taken or on their repeat cooldown: up
            -- to fifteen minutes from then.
            if B.status("camp job") ~= "wait" then s.jobDoneAt = s.jobDoneAt or current end
            if B.status("camp downtime") == "wait" and (not s.jobDoneAt or current - s.jobDoneAt < 900000) then
                open = true
            end
        end
        if open and not waited(1800000) then return end
        local askedBy = 0
        for _ in pairs(B.downtimeAskedBy or {}) do askedBy = askedBy + 1 end
        print("SC_API_BENCH|downtime_asked|" .. tostring(B.downtimeAsked or 0) .. " times by " .. askedBy .. " residents")
        print("SC_API_BENCH|run_all|done")
        if not B.finish() then return fail("finish", "Finish refused") end
        setPhase("api_bench_finish", current)
        return
    end

    if H.phase == "api_bench_finish" then
        if B.busy() and not waited(300000) then return end
        -- Departures come once the people are out of sight; give them a while.
        if not waited(20000) then return end
        B.writeReport()
        Probe.judge(B, check)
        -- The bench's callbacks with the game's own clock (0.27.477).
        local report = {}
        SC.ApiHost.appendSupportSummary(report)
        for _, line in ipairs(report) do
            if line:find("API health", 1, true) then print("SC_REAL_SANDBOX|NOTE|api_bench_health|" .. line) end
        end
        setPhase(H.config.api_compat_probe == "true" and "api_compat_stage" or "finish", current)
    end
end

-- Plays one hands-on part; returns a short note when it is done, nil while
-- it is still waiting.
function Probe.assist(SC, B, s, assist, current, player)
    local kind = assist.kind
    if kind == "place" then
        local area, proof = assist.area, B.watchProof
        if not assist.out then
            if not proof or proof.failed or proof.left or proof.entered or proof.leftEvent or proof.enteredEvent
                or B.placeLeak or B.status("lf.places.watch") ~= "wait" then
                B.set("lf.places.watch", "fail", "unexpected crossing before the player moved")
                return "initial watch sample failed"
            end
            if current - assist.at < 1500 then return nil end
            proof.silent = true
            local x, y, z = area.x, area.y, area.z
            for _, offset in ipairs({ { 8, 0 }, { -8, 0 }, { 0, 8 }, { 0, -8 } }) do
                local square = squareAt(x + offset[1], y + offset[2], z)
                if square and square:isFree(false) and square:TreatAsSolidFloor() then
                    teleport(player, x + offset[1], y + offset[2], z)
                    assist.out, assist.outAt = true, current
                    return nil
                end
            end
            B.set("lf.places.watch", "fail", "no free square 8 m out")
            return "no free square 8 m out"
        end
        if not assist.back and (proof.leftEvent or proof.failed or current - assist.outAt > 8000) then
            if not proof.leftEvent then
                proof.failed = true
                B.set("lf.places.watch", "fail", "no matching place.left before returning")
            end
            teleport(player, area.x, area.y, area.z)
            assist.back, assist.backAt = true, current
            return nil
        end
        if assist.back and (B.status("lf.places.watch") ~= "wait" or current - assist.backAt > 8000) then
            if not proof.done and not proof.failed then
                proof.failed = true
                B.set("lf.places.watch", "fail", "no matching place.entered after returning")
            end
            print("SC_API_BENCH|crossing|silent=" .. tostring(proof.silent) .. "|handle=" .. tostring(proof.handle)
                .. "|left=" .. B.describe(proof.leftEvent) .. "|entered=" .. B.describe(proof.enteredEvent))
            return "stepped out 8 m and back in: " .. tostring(B.status("lf.places.watch"))
        end
        return nil
    end
    if kind == "dialogue" then
        if B.status("lf.dialogue.open") ~= "wait" then return "row " .. tostring(B.status("lf.dialogue.open")) end
        Probe.pickLines(SC, assist)
        return nil
    end
    if kind == "topic" then
        return Probe.topic(SC, B, assist, current, player)
    end
    if kind == "interaction" or kind == "order" then
        local row = kind == "interaction" and "lf.interactions (menu)" or "lf.orders (menu)"
        if B.status(row) ~= "wait" then return "row " .. tostring(B.status(row)) end
        if SC.AddonDialogue.current() then return nil end
        if not assist.clicked then
            local record = SC.Registry.byId(assist.id)
            if not record or not record.actor then return "the companion is gone" end
            local clicked, why = clickMenu(SC, record.actor, kind == "interaction" and "Bench check" or "Bench: hold here")
            assist.clicked = true
            if not clicked then return why end
        end
        return nil
    end
    if kind == "notebook" then return Probe.notebook(SC, B, assist, current) end
    if kind == "scavenge" then
        -- The panel's Scavenge when safe tick issues this command.
        local called, accepted, reason = pcall(SC.Commands.issue, assist.id, "set_scavenge", { enabled = false }, player)
        return "Scavenge when safe unticked: " .. tostring(called and accepted) .. " " .. tostring(reason)
    end
    return "unknown assist " .. tostring(kind)
end

-- Picks Go on, Done or Leave in an open conversation, once per step.
function Probe.pickLines(SC, assist)
    local view = SC.AddonDialogue.current()
    if not (view and view.phase == "open" and view.node) then return end
    -- A view number restarts at 0 in each conversation: key it by person and name too.
    local key = tostring(view.id) .. ":" .. tostring(view.name) .. ":" .. tostring(view.view)
    if assist.lastView == key then return end
    for _, label in ipairs({ "Go on", "Done", "Leave" }) do
        for _, choice in ipairs(view.choices or {}) do
            if choice.label == label then
                assist.lastView = key
                if not clickButton(label) then SC.AddonDialogue.choose(view.view, choice.index) end
                return
            end
        end
    end
end

local function findControl(root, predicate)
    if not root then return nil end
    if predicate(root) then return root end
    for _, child in pairs(root.children or {}) do
        local match = findControl(child, predicate)
        if match then return match end
    end
end

-- Lets the bench's spare note go: opens the page and presses its own button
-- twice through the game's hit testing. No other bench note can be let go.
function Probe.notebook(SC, B, assist, current)
    local row = B.status("let go of a notebook entry")
    if row ~= "wait" then
        SC.UI.close()
        return "row " .. tostring(row) .. " after " .. tostring(assist.presses or 0) .. " presses"
    end
    if assist.nextAt and current < assist.nextAt then return nil end
    assist.nextAt = current + 800
    if not assist.root then
        assist.root = SC.UI.open("notebook")
        return not assist.root and "the panel did not open" or nil
    end
    if (assist.presses or 0) >= 2 then return nil end
    local panel = assist.root.detail.content
    for _, button in ipairs(panel.childrenInOrder or {}) do
        if button.scNotebookAction == "drop" then
            panel:setYScroll(-math.min(math.max(0, panel:getScrollHeight() - panel:getHeight()),
                math.max(0, button:getY() - 28)))
            local x = button:getAbsoluteX() + button:getWidth() / 2
            local y = button:getAbsoluteY() + button:getHeight() / 2
            local list = UIManager.getUI()
            for index = list:size() - 1, 0, -1 do
                local element = list:get(index)
                if element:isVisible() and element:isPointOver(x, y)
                    and element:onConsumeMouseButtonDown(0, x - element:getX(), y - element:getY()) then
                    element:onConsumeMouseButtonUp(0, x - element:getX(), y - element:getY())
                    assist.presses = (assist.presses or 0) + 1
                    return nil
                end
            end
            return "nothing took the click"
        end
    end
    return "no button to let a note go"
end

-- The topic: Avery's Talk tab (Check in), then Morgan's right-click menu
-- from 3 m away, then back to where the player stood.
function Probe.topic(SC, B, assist, current, player)
    local row = "lf.dialogue topic"
    local people = type(assist.id) == "table" and assist.id or {}
    if assist.step == "menu_wait" and (not assist.logAt or current - assist.logAt >= 3000) then
        -- Why a menu conversation is still open: its phase and the walk over.
        assist.logAt = current
        local view = SC.AddonDialogue.current()
        local record = SC.Registry.byId(people.stranger)
        local actor = record and record.actor
        local nav = actor and SC.Navigation and SC.Navigation.peek and SC.Navigation.peek(actor)
        print("SC_API_BENCH|topic_wait|view=" .. tostring(view and view.name) .. "/" .. tostring(view and view.phase)
            .. "/" .. tostring(view and view.id) .. "|stranger=" .. (actor and string.format("%.1f,%.1f", actor:getX(), actor:getY()) or "none")
            .. "|player=" .. string.format("%.1f,%.1f", player:getX(), player:getY())
            .. "|goal=" .. tostring(nav and nav.goalAction) .. "|state=" .. tostring(nav and nav.state)
            .. "|row=" .. tostring(B.status("lf.dialogue topic")))
    end
    if B.status(row) == "pass" or B.status(row) == "fail" then
        if assist.home then teleport(player, assist.home.x, assist.home.y, assist.home.z) end
        pcall(SC.UI.close)
        return "row " .. B.status(row)
    end
    if B.status("lf.dialogue.open") == "wait" then return nil end
    if SC.AddonDialogue.current() then
        Probe.pickLines(SC, assist)
        return nil
    end
    assist.step = assist.step or "talk_open"
    if assist.step == "talk_open" then
        local panel = SC.UI.open("talk", people.companion)
        if not panel or not panel.detail then return "the Talk panel did not open" end
        panel.detail.talkTopic = "check_in"
        panel.detail:rebuild()
        assist.step, assist.stepAt = "talk_click", current
        return nil
    end
    if assist.step == "talk_click" then
        if current - assist.stepAt < 2000 then return nil end
        local button = findControl(SC.UI.instance, function(control)
            return control.lfOwner == B.id and control.lfName == "topic"
        end)
        if not button then return "no bench topic under Check in on Avery's Talk tab" end
        if button.enable ~= true then return "the Talk topic is greyed: " .. tostring(button.tooltip) end
        button:forceClick()
        assist.step, assist.stepAt = "talk_wait", current
        return nil
    end
    if assist.step == "talk_wait" then
        -- The conversation opened and closed (handled above); now the menu.
        if current - assist.stepAt < 1500 then return nil end
        pcall(SC.UI.close)
        if not people.stranger then return "no stranger for the menu part" end
        local record = SC.Registry.byId(people.stranger)
        if not record or not record.actor then return "the bench stranger is gone" end
        local actor = record.actor
        assist.home = { x = math.floor(player:getX()), y = math.floor(player:getY()), z = math.floor(player:getZ()) }
        local spot = besideOnClearLine(math.floor(actor:getX()), math.floor(actor:getY()), math.floor(actor:getZ()))
        if not spot then return "no free square 2 to 3 m from the stranger on a clear line" end
        teleport(player, spot.x, spot.y, spot.z)
        assist.step, assist.stepAt = "menu_click", current
        return nil
    end
    if assist.step == "menu_click" then
        if current - assist.stepAt < 2500 then return nil end
        local record = SC.Registry.byId(people.stranger)
        if not record or not record.actor then return "the bench stranger is gone" end
        local clicked, why = clickMenu(SC, record.actor, "Ask about the testing")
        assist.step, assist.stepAt = "menu_wait", current
        if not clicked then
            -- Why LF greyed it (diagnostic only): its readiness and where both stand.
            local reason, detail = SC.AddonDialogue.readiness(B.id, people.stranger, "topic")
            why = why .. " (readiness " .. tostring(reason) .. "/" .. tostring(detail) .. ", stranger "
                .. string.format("%.1f,%.1f,%.1f", record.actor:getX(), record.actor:getY(), record.actor:getZ())
                .. ", player " .. string.format("%.1f,%.1f,%.1f", player:getX(), player:getY(), player:getZ()) .. ")"
            teleport(player, assist.home.x, assist.home.y, assist.home.z)
            return why
        end
        return nil
    end
    return nil
end

-- Notes what Living Fellows weighs for the bench companion on each decision.
-- An add-on's idle behavior waits as long as something serious is among it.
function Probe.watchOffers(SC, B, s)
    if s.watching then return end
    s.watching = true
    local update, sort = SC.Decision.update, SC.GameplayUtil.sortByScoreDescending
    local deciding
    SC.Decision.update = function(actor, ...)
        local id = B.personId("hand")
        local record = id and SC.Registry.byId(id)
        deciding = record ~= nil and record.actor == actor
        return update(actor, ...)
    end
    SC.GameplayUtil.sortByScoreDescending = function(list, ...)
        if deciding and list[1] and list[1].safetyRank then
            local names = {}
            for index, offer in ipairs(list) do
                names[index] = tostring(offer.kind) .. "/" .. tostring(offer.safetyRank)
            end
            table.sort(names)
            s.offers = table.concat(names, ",")
        end
        return sort(list, ...)
    end
end

-- What keeps the bench stranger busy, logged when it changes.
function Probe.traceStranger(SC, B, s)
    local person = B.people and B.people.stranger
    local record = person and person.id and SC.Registry.byId(person.id)
    local actor = record and record.actor
    if not actor then return end
    local owner = SC.ActionSupervisor.peekOwner(actor)
    local phase, by, name = SC.NativeActions.activityStatus(actor)
    local pausing, pause = SC.NativeActions.pacingStatus(actor)
    local line = "row=" .. tostring(B.current and B.current.id) .. "|moving=" .. tostring(actor:isMoving())
        .. "|owner=" .. tostring(type(owner) == "table" and (owner.kind or owner.name or owner.id) or owner)
        .. "|native=" .. tostring(phase) .. ":" .. tostring(by) .. ":" .. tostring(name)
        .. "|pause=" .. tostring(pausing and pause.source or false)
    if line ~= s.strangerLine then
        s.strangerLine = line
        print("SC_API_BENCH|stranger|" .. line)
    end
end

-- What the bench companion is doing and carrying, logged when it changes.
function Probe.trace(SC, B, s, current)
    if s.traceAt and current - s.traceAt < 1000 then return end
    s.traceAt = current
    Probe.traceStranger(SC, B, s)
    local person = B.people and B.people.hand
    local id = person and person.id
    local record = id and SC.Registry.byId(id)
    local actor = record and record.actor
    if not actor then return end
    local snapshot = B.lf.companions.get(id) or {}
    local owner = SC.ActionSupervisor.peekOwner(actor)
    local native = SC.NativeActions.activityStatus(actor)
    local combs = {}
    local function walk(container, depth, label)
        local items = container and container:getItems()
        if not items then return end
        for index = 0, items:size() - 1 do
            local item = items:get(index)
            if item:getFullType() == "Base.Comb" then
                local custody = SC.Custody and SC.Custody.anyLive and SC.Custody.anyLive(item)
                combs[#combs + 1] = label .. (item:isFavorite() and "+fav" or "")
                    .. (custody and "+custody" or "") .. (item:getContainer() ~= container and "+?" or "")
            end
            if depth < 3 and instanceof(item, "InventoryContainer") then
                walk(item:getInventory(), depth + 1, label .. ">" .. item:getType())
            end
        end
    end
    walk(actor:getInventory(), 0, "main")
    local held = actor:getPrimaryHandItem()
    local line = "row=" .. tostring(B.current and B.current.id) .. "|order=" .. tostring(snapshot.order)
        .. "|activity=" .. tostring(snapshot.activity) .. "|moving=" .. tostring(actor:isMoving())
        .. "|owner=" .. tostring(type(owner) == "table" and (owner.kind or owner.name or owner.id) or owner)
        .. "|native=" .. tostring(native) .. "|items=" .. tostring(actor:getInventory():getItems():size())
        .. "|comb=" .. (#combs > 0 and table.concat(combs, ",") or "none")
        .. "|held=" .. tostring(held and held:getFullType())
        .. "|list=" .. tostring(#(B.lf.inventory.list(id) or {}))
    -- While the idle behavior waits: everything Living Fellows would rather do.
    if B.armed and B.armed.behavior and s.offers then
        line = line .. "|asked=" .. tostring(B.timed and B.timed.context ~= nil)
            .. "|started=" .. tostring(B.timed and B.timed.startCalls) .. "|offers=" .. s.offers
    end
    if line ~= s.traceLine then
        s.traceLine = line
        print("SC_API_BENCH|trace|" .. line)
    end
end

function Probe.judge(B, check)
    local passed, failed, skipped = 0, 0, 0
    local proof = B.watchProof
    check("api_bench_crossing", proof and proof.silent and proof.done and not proof.failed and not B.placeLeak
        and proof.leftEvent and proof.enteredEvent and B.status("lf.places.watch") == "pass",
        "silent start, leave and enter with matching owner events. Foreign delivery " .. tostring(B.placeLeak))
    for _, id in ipairs(B.rows) do
        local case, row = B.cases[id], B.results[id]
        print("SC_API_BENCH|row|" .. string.upper(row.status ~= "" and row.status or "not_run") .. "|" .. id
            .. "|" .. tostring(row.detail))
        if case.plan == "all" or case.plan == "finish" then
            if row.status == "pass" then
                passed = passed + 1
            elseif row.status == "skip" and ALLOWED_SKIPS[id]
                and string.find(row.detail, ALLOWED_SKIPS[id], 1, true) then
                skipped = skipped + 1
            else
                failed = failed + 1
                check("api_bench_row " .. id, false, row.status .. ": " .. tostring(row.detail))
            end
        end
    end
    for _, name in ipairs(REQUIRED_EVENTS) do
        local status = B.status("event " .. name)
        check("api_bench_event " .. name, status == "pass", tostring(status) .. ": " .. tostring(B.results["event " .. name].detail))
    end
    -- The turned companion's death and departure, or the dismissal's departure.
    if B.zombified then
        check("api_bench_event companion.died", B.status("event companion.died") == "pass",
            tostring(B.results["event companion.died"].detail))
    end
    for _, name in ipairs(B.eventOrder) do
        for _, payload in ipairs(B.events[name] and B.events[name].recent or {}) do
            print("SC_API_BENCH|event|" .. name .. "|" .. B.describe(payload))
        end
    end
    print("SC_API_BENCH|summary|passed=" .. passed .. "|failed=" .. failed .. "|skipped=" .. skipped)
    local quiet = not B.events["rescue.changed"] and B.status("event rescue.changed") == ""
    check("api_bench_rows", failed == 0 and quiet, passed .. " passed, " .. failed .. " failed, "
        .. skipped .. " allowed skips, no unexpected rescue event " .. tostring(quiet))
end

Probe.personMenu, Probe.clickMenu, Probe.clickButton = personMenu, clickMenu, clickButton
Probe.makeRoom, Probe.besideOnClearLine = makeRoom, besideOnClearLine
SCRealSandboxHarnessProbes = SCRealSandboxHarnessProbes or {}
SCRealSandboxHarnessProbes.SCApiBenchProbe = Probe
