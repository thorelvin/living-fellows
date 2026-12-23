-- SPDX-License-Identifier: MIT
-- Disposable clone only. API 1.4 escorts on a real stranger. When the run's
-- config asks for this probe, a test add-on registers on the 1.4 preview as
-- the game loads, spawns its own stranger, and escorts them to a spot 5 to 16 m
-- down a clear line. The player is placed at the spot; the stranger walks after the
-- player through LF's own follow, arrives, becomes a stranger holding the
-- spot, and a second escort is stopped by the add-on.
local Probe = {}
local CONFIG_FILE = "LivingFellowsHarness/config.ini"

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
local addon, registerFailure
if configured("escort_probe") == "true" then
    local SC = LivingFellows
    if SC and SC.ApiHost and SC.API and SC.ApiHost.preview("1.4") then
        local okay, value, reason = pcall(SC.API.addon,
            { id = "live.probe", name = "Live probe", version = "1", api = "1.4" })
        addon = okay and value or nil
        registerFailure = okay and reason or value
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

-- A free square beside the player, off the escort's line.
local function freeSquareBeside(U, player, step)
    local x, y, z = math.floor(player:getX()), math.floor(player:getY()), math.floor(player:getZ())
    for _, offset in ipairs({ { 2, 0 }, { 0, 2 }, { -2, 0 }, { 0, -2 }, { 1, 1 }, { -1, 1 }, { 1, -1 }, { -1, -1 } }) do
        local square = squareAt(x + offset[1], y + offset[2], z)
        if square and U.isSquareFree(square) and offset[1] * step[1] + offset[2] * step[2] <= 0 then return square end
    end
end

-- The farthest square in a straight clear line from the player: every step
-- free, no wall, window or door between, the same side of the walls.
local function clearLine(U, actor, nearest, farthest)
    local x, y, z = math.floor(actor:getX()), math.floor(actor:getY()), math.floor(actor:getZ())
    local from = actor:getCurrentSquare()
    local outside = from and from:isOutside()
    local reach = {}
    for _, step in ipairs({ { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 } }) do
        local previous, best, clear = from, nil, 0
        for distance = 1, farthest do
            local square = squareAt(x + step[1] * distance, y + step[2] * distance, z)
            if not square or not U.isSquareFree(square) or U.edgeBlocked(previous, square)
                or square:isOutside() ~= outside then break end
            if distance >= nearest then best = square end
            previous, clear = square, distance
        end
        if best then return best, step end
        reach[#reach + 1] = tostring(clear)
    end
    return nil, nil, table.concat(reach, "/") .. " m clear, outside=" .. tostring(outside)
end

local function place(player, square)
    return pcall(function()
        local x, y, z = square:getX() + 0.5, square:getY() + 0.5, square:getZ()
        player:setX(x); player:setY(y); player:setZ(z)
        player:setNextX(x); player:setNextY(y)
        player:setLastX(x); player:setLastY(y); player:setLastZ(z)
        player:setCurrentSquareFromPosition()
        player:setSquare(player:getCurrentSquare())
        player:setMovingSquare(player:getCurrentSquare())
    end)
end

local function where(value)
    if not value then return "nil" end
    return tostring(math.floor(value:getX())) .. ":" .. tostring(math.floor(value:getY()))
end

local function meters(actor, square)
    local dx, dy = actor:getX() - (square:getX() + 0.5), actor:getY() - (square:getY() + 0.5)
    return math.sqrt(dx * dx + dy * dy)
end

local function worldHour()
    local time = getGameTime and getGameTime()
    return time and time:getWorldAgeHours() or nil
end

function Probe.step(H, current, check, result, setPhase)
    local SC, U = LivingFellows, LivingFellows.GameplayUtil
    H.escort = H.escort or {}
    local s = H.escort
    local function fail(name, detail)
        result("FAIL", "escort_" .. name, tostring(detail))
        setPhase("finish", current)
    end
    local function waited(ms) return current - H.phaseStartedAt >= ms end
    local player = H.player
    if H.phase == "escort_load" then
        if not s.loadAt then
            disableArrivals(SC)
            s.loadAt = current
            return
        end
        if current - s.loadAt < 1500 then return end
        if not addon then return fail("addon", "the test add-on did not register: " .. tostring(registerFailure)) end
        s.finished = {}
        addon.events.on("escort.finished", function(data) s.finished[#s.finished + 1] = data end)
        s.home = player:getCurrentSquare()
        local target, step, reach = clearLine(U, player, 5, 16)
        if not target then
            return fail("site", "no clear line 5 to 16 m from the player at " .. where(player) .. ": " .. tostring(reach))
        end
        s.target = target
        local beside = freeSquareBeside(U, player, step)
        if not beside then return fail("site", "no free square beside the player off the line") end
        s.spawn, s.spawnWhy = addon.people.spawn({ how = "appear", recruited = false, key = "escortee",
            at = { x = beside:getX(), y = beside:getY(), z = beside:getZ() },
            identity = { gender = "female", forename = "Ada", surname = "Hale" }, stayGameHours = 24 })
        if not s.spawn then return fail("spawn", "spawn refused: " .. tostring(s.spawnWhy)) end
        setPhase("escort_spawn", current)
        return
    end
    if H.phase == "escort_spawn" then
        local state, value = addon.people.spawnStatus(s.spawn)
        if state == "spawned" then
            s.id = value
            s.record = SC.Registry.byId(value)
            if not s.record or not s.record.actor then return fail("spawn", "no record for " .. tostring(value)) end
            setPhase("escort_start", current)
            return
        end
        if state ~= "pending" or waited(20000) then
            return fail("spawn", "spawn " .. tostring(state) .. " " .. tostring(value))
        end
        return
    end
    if H.phase == "escort_start" then
        if not waited(2000) then return end
        local target = s.target
        s.called = {}
        s.handle, s.why = addon.people.escort(s.id, { at = { x = target:getX(), y = target:getY(), z = target:getZ() },
            radius = 3 }, function(data) s.called[#s.called + 1] = data end)
        if not s.handle then return fail("start", "escort refused: " .. tostring(s.why)) end
        local actor = s.record.actor
        local commands = SC.Commands.peek(actor) or {}
        local row = { id = s.id, actor = actor, name = "Ada", recruited = true, alive = true, available = true,
            distance = U.distance(actor, player) }
        local open, lock, words = SC.Interaction.availability(row, "stay", player)
        local talk, talkWhy = SC.Interaction.availability(row, "status", player)
        local issued, issueWhy = SC.Commands.issue(s.id, "stay", nil, player)
        local listed = false
        for _, id in ipairs(addon.companions.list() or {}) do
            if id == s.id or type(id) == "table" and id.id == s.id then listed = true end
        end
        local seen = addon.people.get(s.id)
        print("SC_REAL_SANDBOX|NOTE|escort_lock|" .. tostring(lock) .. " " .. tostring(words))
        check("escort_started", s.record.recruited == true and commands.order == "follow"
                and addon.people.escortStatus(s.handle) == "pending",
            "handle=" .. tostring(s.handle) .. " recruited=" .. tostring(s.record.recruited)
                .. " order=" .. tostring(commands.order) .. " target=" .. where(target))
        check("escort_locked", open == false and (lock == "UI_SC_Escort_Locked" or lock == "UI_SC_Escort_LockedSomewhere")
                and talk == true and not issued and issueWhy == "person_escorted" and not listed
                and seen and seen.recruited == false,
            "stay=" .. tostring(open) .. "/" .. tostring(lock) .. " talk=" .. tostring(talk) .. "/" .. tostring(talkWhy) .. " issue="
                .. tostring(issueWhy) .. " listed=" .. tostring(listed) .. " person=" .. tostring(seen and seen.recruited))
        setPhase("escort_walk", current)
        return
    end
    if H.phase == "escort_walk" then
        if not s.placed then
            s.placed = place(player, s.target)
            if not s.placed then return fail("place", "the player could not be placed at the spot") end
            return
        end
        local state = addon.people.escortStatus(s.handle)
        if state == "pending" and not waited(45000) then return end
        -- Events reach add-ons from the queue on a later tick.
        s.doneAt = s.doneAt or current
        if state ~= "pending" and current - s.doneAt < 2000 then return end
        local actor = s.record.actor
        local commands = SC.Commands.peek(actor) or {}
        local hour = worldHour()
        local event = s.finished[#s.finished]
        check("escort_arrived", state == "arrived" and #s.called == 1 and s.called[1].outcome == "arrived"
                and event and event.handle == s.handle and event.outcome == "arrived"
                and meters(actor, s.target) <= 3.5,
            "state=" .. tostring(state) .. " called=" .. tostring(#s.called) .. " events=" .. tostring(#s.finished)
                .. " person=" .. where(actor) .. " spot=" .. where(s.target) .. " after "
                .. tostring(s.doneAt - H.phaseStartedAt) .. " ms")
        check("escort_released", s.record.recruited == false and commands.order == "stay"
                and type(commands.anchor) == "table" and hour ~= nil
                and math.abs((s.record.personStayUntil or 0) - (hour + 24)) < 0.5
                and not SC.PeopleEscort.isEscorted(s.record),
            "recruited=" .. tostring(s.record.recruited) .. " order=" .. tostring(commands.order)
                .. " stay=" .. tostring(s.record.personStayUntil) .. " hour=" .. tostring(hour))
        s.releasedAt = { x = actor:getX(), y = actor:getY() }
        setPhase("escort_hold", current)
        return
    end
    if H.phase == "escort_hold" then
        if not s.left then
            s.left = place(player, s.home)
            return
        end
        if not waited(8000) then return end
        local actor = s.record.actor
        local dx, dy = actor:getX() - s.releasedAt.x, actor:getY() - s.releasedAt.y
        local moved = math.sqrt(dx * dx + dy * dy)
        check("escort_holds_spot", moved <= 2 and U.distance(actor, player) >= 4,
            "moved " .. string.format("%.1f", moved) .. " m; " .. string.format("%.1f", U.distance(actor, player))
                .. " m from the player")
        setPhase("escort_stop", current)
        return
    end
    if H.phase == "escort_stop" then
        if not s.second then
            s.second, s.secondWhy = addon.people.escort(s.id, { at = { x = s.home:getX(), y = s.home:getY(),
                z = s.home:getZ() }, radius = 3 })
            if not s.second then return fail("second", "second escort refused: " .. tostring(s.secondWhy)) end
            return
        end
        if not waited(3000) then return end
        local stopped = addon.people.stopEscort(s.second)
        local state, reason = addon.people.escortStatus(s.second)
        check("escort_stopped", stopped == true and state == "interrupted" and reason == "escort_stopped"
                and s.record.recruited == false and not SC.PeopleEscort.isEscorted(s.record),
            "stop=" .. tostring(stopped) .. " state=" .. tostring(state) .. "/" .. tostring(reason)
                .. " recruited=" .. tostring(s.record.recruited))
        setPhase("finish", current)
        return
    end
end

SCRealSandboxHarnessProbes = SCRealSandboxHarnessProbes or {}
SCRealSandboxHarnessProbes.SCEscortProbe = Probe
return Probe
