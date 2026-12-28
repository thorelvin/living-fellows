-- SPDX-License-Identifier: MIT
-- Disposable clone only. Definition status (0.27.484) in the real game, with
-- tests/api/fixtures/definition-status installed as its own mod. Each of the
-- 14 kinds has one good and one bad definition. Checks: the rows its first
-- game.ready read, with the game's own translations behind them; that 300
-- events queued right behind game.ready never push it out; and the order of
-- the callback, the return and the event for a stopped and an ended walk.
local Probe = {}
local CONFIG_FILE = "LivingFellowsHarness/config.ini"
local FLOOD = 300

local function enabled()
    local storage = type(getModStorage) == "function" and getModStorage() or nil
    local reader = storage and storage:reader(CONFIG_FILE)
        or type(getFileReader) == "function" and getFileReader(CONFIG_FILE, true) or nil
    if not reader then return false end
    local found
    while true do
        local line = reader:readLine()
        if line == nil then break end
        if string.match(line, "^definition_probe=(.*)$") == "true" then found = true end
    end
    reader:close()
    return found == true
end

local trace, flooded, installed = {}, 0, false
local SC, F = LivingFellows, LFDefinitionStatusFixture
if enabled() and SC and F and F.main then
    installed = F.main.events.on("move.finished", function(data)
        if string.sub(data.handle, 1, 6) == "flood:" then flooded = flooded + 1
        else trace[#trace + 1] = "event " .. tostring(F.main.companions.moveStatus(data.handle)) end
    end)
    local notify = SC.Lifecycle.notify
    SC.Lifecycle.notify = function(name, ...)
        local first, second = notify(name, ...)
        if name == "game.ready" then
            for index = 1, FLOOD do
                SC.Lifecycle.publishMoveFinished("fixture.b-definitions", "sc-flood", "flood:" .. index, "arrived")
            end
        end
        return first, second
    end
end

-- The farthest square, 3 to 8 away, in a straight line without furniture,
-- walls, windows or doors, so the walk there is certain.
local function clearLine(actor)
    local U = SC.GameplayUtil
    local x, y, z = math.floor(actor:getX()), math.floor(actor:getY()), math.floor(actor:getZ())
    for _, step in ipairs({ { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 } }) do
        local previous, best = actor:getCurrentSquare(), nil
        for distance = 1, 8 do
            local square = getCell():getGridSquare(x + step[1] * distance, y + step[2] * distance, z)
            if not previous or not square or not U.isSquareFree(square) or U.edgeBlocked(previous, square) then break end
            if distance >= 3 then best = { x = x + step[1] * distance, y = y + step[2] * distance, z = z } end
            previous = square
        end
        if best then return best end
    end
end

function Probe.step(H, current, check, result, setPhase)
    local player = H.player
    H.definitionState = H.definitionState or {}
    local s = H.definitionState
    local function finish()
        if s.ghost ~= nil then player:setGhostMode(s.ghost) end
        if s.god ~= nil then player:setGodMod(s.god) end
        setPhase("finish", current)
    end
    local function fail(what, detail)
        result("FAIL", "definition_" .. what, tostring(detail))
        finish()
    end
    local function waited(ms) return current - H.phaseStartedAt >= ms end

    if H.phase == "definition_load" then
        if not (F and installed == true) then return fail("load", "the fixture mod did not load") end
        if not s.loadAt then
            s.ghost, s.god, s.loadAt = player:isGhostMode(), player:isGodMod(), current
            player:setGhostMode(true)
            player:setGodMod(true)
            return
        end
        if not waited(8000) then return end
        check("definition_ready_kept", F.atReady ~= nil,
            "game.ready with " .. FLOOD .. " events behind it; " .. flooded .. " of them delivered")
        check("definition_queue_bound", flooded > 0 and flooded < FLOOD, "delivered " .. flooded)
        if not F.atReady then return finish() end
        local wrong = {}
        for index, want in ipairs(F.expected) do
            local row = F.atReady[index] or {}
            if row.kind ~= want[1] or row.name ~= want[2] or row.state ~= want[3] or row.reason ~= want[4]
                or row.fieldPath ~= want[5] then
                wrong[#wrong + 1] = want[1] .. " " .. want[2] .. ": " .. tostring(row.state) .. "/"
                    .. tostring(row.reason) .. " at " .. tostring(row.fieldPath)
            end
        end
        check("definition_rows", #wrong == 0 and #F.atReady == #F.expected,
            #F.expected - #wrong .. " of " .. #F.expected .. " rows as expected " .. table.concat(wrong, "; "))
        check("definition_good_kept", SC.CampJobs.isAddonKind("fixture.b-definitions:good")
            and SC.Dialogue.has("fixture.b-definitions:good"), "the good job and voice topic are bound")
        local report, line = {}, nil
        SC.ApiHost.appendSupportSummary(report)
        for _, value in ipairs(report) do
            if value:find("API definitions fixture.b-definitions", 1, true) then line = value end
        end
        check("definition_report", line ~= nil and line:find("15 of 30 definitions ready", 1, true) ~= nil, tostring(line))
        local loaded = 0
        for _, record in ipairs(SC.Registry.records()) do
            if not s.target and record.recruited and record.actor and not record.actor:isDead()
                and not record.actor:getVehicle() then
                loaded = loaded + 1
                s.id, s.target = record.id, clearLine(record.actor)
            end
        end
        if not s.target then return fail("target", "no clear line beside any of " .. loaded .. " companions") end
        return setPhase("definition_walk", current)
    end

    -- One walk stopped at once, then one that ends by itself.
    if H.phase == "definition_walk" then
        local lf = F.main
        local function walk()
            local handle, reason = lf.companions.moveTo(s.id, s.target, function(data)
                s.outcome = data.outcome
                trace[#trace + 1] = "callback " .. tostring(lf.companions.moveStatus(data.handle))
            end)
            return handle, reason
        end
        if not s.stopped then
            local handle, reason = walk()
            if not handle then return fail("walk", tostring(reason)) end
            local okay, why = lf.companions.stopMove(handle)
            trace[#trace + 1] = "returned " .. tostring(okay) .. " " .. tostring(why)
            s.stopped = current
            return
        end
        if not s.walked then
            if current - s.stopped < 2500 then return end
            local order = table.concat(trace, ", ")
            check("definition_stop_order", order == "callback interrupted, returned true nil, event interrupted", order)
            trace = {}
            local handle, reason = walk()
            if not handle then return fail("walk", tostring(reason)) end
            trace[#trace + 1] = "returned"
            s.walked = current
            return
        end
        if #trace < 3 and current - s.walked < 60000 then return end
        local order = table.concat(trace, ", ")
        check("definition_walk_order", s.outcome == "arrived"
            and order == "returned, callback arrived, event arrived", order)
        return finish()
    end
end

SCRealSandboxHarnessProbes = SCRealSandboxHarnessProbes or {}
SCRealSandboxHarnessProbes.SCDefinitionProbe = Probe
return Probe
