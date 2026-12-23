-- SPDX-License-Identifier: MIT
-- Disposable clone only. API 1.4 zombie clearing on the real map. When the
-- run's config asks for this probe, a test add-on registers on the 1.4 preview
-- as the game loads. The harness puts zombies around the player on squares the
-- player can and cannot see, clears a 10 m circle, and checks against every
-- decision the pass made: each removed zombie was clearable, each one left was
-- not, nothing outside went, and the counts in the event and the callback
-- match the world. Then a spawn asks for a clear around a spot with a hidden
-- zombie 1 to 2 m away, which only the clear lets the arrival pass.
local Probe = {}
local CONFIG_FILE = "LivingFellowsHarness/config.ini"
local RADIUS = 10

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
if configured("clear_probe") == "true" then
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

local function gone(zombie)
    local okay, exists = pcall(function() return zombie:isExistInTheWorld() end)
    if okay and exists == false then return true end
    local listed, inList = pcall(function() return getCell():getZombieList():contains(zombie) end)
    return listed and inList == false
end

local function spawnZombie(square)
    local okay, list = pcall(addZombiesInOutfit, square:getX(), square:getY(), square:getZ(), 1, nil, 0)
    local zombie = okay and list and list:size() > 0 and list:get(0) or nil
    if zombie then pcall(function() zombie:setTarget(nil) end) end
    return zombie
end

local function distanceFrom(value, cx, cy)
    local dx, dy = value:getX() - cx, value:getY() - cy
    return math.sqrt(dx * dx + dy * dy)
end

-- Free squares 3 to 8 m from the player on their floor, sorted by whether the
-- player can see them now.
local function survey(U, player)
    local x, y, z = math.floor(player:getX()), math.floor(player:getY()), math.floor(player:getZ())
    local number = player:getPlayerNum()
    local seen, hidden = {}, {}
    for dx = -8, 8 do
        for dy = -8, 8 do
            local length = math.sqrt(dx * dx + dy * dy)
            local square = length >= 3 and length <= 8 and squareAt(x + dx, y + dy, z) or nil
            if square and U.isSquareFree(square) then
                if square:isCanSee(number) then seen[#seen + 1] = square else hidden[#hidden + 1] = square end
            end
        end
    end
    return seen, hidden
end

-- Every zombie on the floor within reach of the circle, with where it stood.
local function snapshot(cx, cy, z, reach)
    local rows = {}
    local list = getCell():getZombieList()
    for index = 0, list:size() - 1 do
        local zombie = list:get(index)
        if zombie and not zombie:isDead() and math.floor(zombie:getZ()) == z
            and distanceFrom(zombie, cx, cy) <= reach then
            rows[#rows + 1] = { zombie = zombie, distance = distanceFrom(zombie, cx, cy) }
        end
    end
    return rows
end

-- The probe's own zombies that are still about, so none of them reaches the
-- player in a later step.
local function removeLeftovers(s)
    local list = {}
    for _, zombie in ipairs(s.zombies or {}) do list[#list + 1] = zombie end
    list[#list + 1] = s.outside
    list[#list + 1] = s.lurker
    for _, zombie in ipairs(list) do
        if zombie and not gone(zombie) then
            pcall(function() zombie:removeFromWorld(); zombie:removeFromSquare() end)
        end
    end
end

local function restore(H, s)
    local SC = LivingFellows
    removeLeftovers(s)
    if s.canClear then SC.SpawnSafety.canClear, s.canClear = s.canClear, nil end
    if s.ghost ~= nil then pcall(function() H.player:setGhostMode(s.ghost) end); s.ghost = nil end
end

function Probe.step(H, current, check, result, setPhase)
    local SC, U = LivingFellows, LivingFellows.GameplayUtil
    H.clear = H.clear or {}
    local s = H.clear
    local function fail(name, detail)
        restore(H, s)
        result("FAIL", "clear_" .. name, tostring(detail))
        setPhase("finish", current)
    end
    local function waited(ms) return current - H.phaseStartedAt >= ms end
    local player = H.player
    if H.phase == "clear_load" then
        if not s.loadAt then
            disableArrivals(SC)
            s.loadAt = current
            return
        end
        if current - s.loadAt < 1500 then return end
        if not addon then return fail("addon", "the test add-on did not register: " .. tostring(registerFailure)) end
        if type(addZombiesInOutfit) ~= "function" then return fail("site", "addZombiesInOutfit unavailable") end
        -- Ghost mode keeps the zombies from turning on the player; what the
        -- player sees still decides which ones may go.
        s.ghost = player:isGhostMode()
        player:setGhostMode(true)
        s.finished, s.called = {}, {}
        addon.events.on("clear.finished", function(data) s.finished[#s.finished + 1] = data end)
        local seen, hidden = survey(U, player)
        if #seen == 0 or #hidden < 2 then
            return fail("site", "squares 3 to 8 m away: " .. #seen .. " seen, " .. #hidden .. " hidden")
        end
        s.zombies = {}
        for index = 1, math.min(3, #seen) do
            s.zombies[#s.zombies + 1] = spawnZombie(seen[math.floor((index - 1) * #seen / 3) + 1])
        end
        for index = 1, math.min(4, #hidden) do
            s.zombies[#s.zombies + 1] = spawnZombie(hidden[math.floor((index - 1) * #hidden / 4) + 1])
        end
        local x, y, z = math.floor(player:getX()), math.floor(player:getY()), math.floor(player:getZ())
        s.outside = nil
        for _, offset in ipairs({ { 14, 0 }, { -14, 0 }, { 0, 14 }, { 0, -14 } }) do
            local square = squareAt(x + offset[1], y + offset[2], z)
            if not s.outside and square and U.isSquareFree(square) then s.outside = spawnZombie(square) end
        end
        if #s.zombies < 3 or not s.outside then
            return fail("site", "spawned " .. #s.zombies .. " inside and " .. tostring(s.outside ~= nil) .. " outside")
        end
        s.centre = { x = x, y = y, z = z }
        setPhase("clear_start", current)
        return
    end
    if H.phase == "clear_start" then
        if not waited(1500) then return end
        for _, zombie in ipairs(s.zombies) do pcall(function() zombie:setTarget(nil) end) end
        pcall(function() s.outside:setTarget(nil) end)
        local cx, cy, z = s.centre.x + 0.5, s.centre.y + 0.5, s.centre.z
        s.before = snapshot(cx, cy, z, RADIUS + 6)
        -- Every decision the pass makes, kept per zombie: the last one counts.
        s.decisions = {}
        s.canClear = SC.SpawnSafety.canClear
        local original = s.canClear
        SC.SpawnSafety.canClear = function(zombie, who)
            local clearable = original(zombie, who)
            s.decisions[zombie] = clearable == true
            return clearable
        end
        s.handle, s.why = addon.places.clear({ x = s.centre.x, y = s.centre.y, z = z, radius = RADIUS },
            function(data) s.called[#s.called + 1] = data end)
        if not s.handle then return fail("start", "clear refused: " .. tostring(s.why)) end
        check("clear_started", addon.places.clearStatus(s.handle) == "pending",
            "handle=" .. tostring(s.handle) .. " zombies near=" .. #s.before)
        setPhase("clear_wait", current)
        return
    end
    if H.phase == "clear_wait" then
        local state = addon.places.clearStatus(s.handle)
        if state == "pending" and not waited(35000) then return end
        -- Events reach add-ons from the queue on a later tick.
        s.doneAt = s.doneAt or current
        if state ~= "pending" and current - s.doneAt < 2000 then return end
        SC.SpawnSafety.canClear, s.canClear = s.canClear, nil
        local cx, cy = s.centre.x + 0.5, s.centre.y + 0.5
        local removedSeen, leftSeen, wrong, outsideGone, decided = 0, 0, {}, 0, 0
        for _, row in ipairs(s.before) do
            local zombie, decision = row.zombie, s.decisions[row.zombie]
            if decision ~= nil then decided = decided + 1 end
            if gone(zombie) then
                if decision == true then removedSeen = removedSeen + 1
                else wrong[#wrong + 1] = string.format("%.1f m decided=%s", row.distance, tostring(decision)) end
                if row.distance > RADIUS + 1 then outsideGone = outsideGone + 1 end
            elseif decision == false then
                leftSeen = leftSeen + 1
            end
        end
        local event, called = s.finished[#s.finished], s.called[1]
        check("clear_finished", state == "cleared" and #s.called == 1 and called.outcome == "cleared"
                and event and event.handle == s.handle and event.outcome == "cleared"
                and event.removed == called.removed and event.left == called.left,
            "state=" .. tostring(state) .. " called=" .. #s.called .. " events=" .. #s.finished
                .. " after " .. tostring(s.doneAt - H.phaseStartedAt) .. " ms")
        local removed, left = called and called.removed, called and called.left
        print("SC_REAL_SANDBOX|NOTE|clear_counts|removed=" .. tostring(removed) .. " left=" .. tostring(left)
            .. " decided=" .. decided .. " near=" .. #s.before)
        check("clear_removed_only_clearable", #wrong == 0 and outsideGone == 0 and not gone(s.outside)
                and removed == removedSeen and removedSeen >= 1,
            "removed=" .. tostring(removed) .. " gone and clearable=" .. removedSeen .. " wrong="
                .. table.concat(wrong, "; ") .. " outside gone=" .. outsideGone)
        check("clear_left_counted", left == leftSeen and leftSeen >= 1,
            "left=" .. tostring(left) .. " decided not clearable and still here=" .. leftSeen)
        removeLeftovers(s)
        setPhase("clear_spawn", current)
        return
    end
    if H.phase == "clear_spawn" then
        if not s.spot then
            -- A hidden zombie 1 to 2 m from a free spot: without the clear the
            -- arrival check would refuse the spot.
            local _, hidden = survey(U, player)
            for _, square in ipairs(hidden) do
                if s.spot then break end
                for _, offset in ipairs({ { 2, 0 }, { 0, 2 }, { -2, 0 }, { 0, -2 }, { 1, 1 }, { -1, -1 } }) do
                    local spot = squareAt(square:getX() + offset[1], square:getY() + offset[2], square:getZ())
                    if spot and U.isSquareFree(spot) and SC.SpawnSafety.checkArrival(spot) then
                        s.spot, s.lurkerSquare = spot, square
                        break
                    end
                end
            end
            if not s.spot then return fail("spawn_site", "no free spot beside a hidden square") end
            s.lurker = spawnZombie(s.lurkerSquare)
            if not s.lurker then return fail("spawn_site", "the hidden zombie did not spawn") end
            return
        end
        if not s.spawn then
            if not waited(1500) then return end
            pcall(function() s.lurker:setTarget(nil) end)
            local blocked = not SC.SpawnSafety.checkArrival(s.spot)
            local clearable = SC.SpawnSafety.canClear(s.lurker, player)
            if not blocked or not clearable then
                return fail("spawn_site", "blocked=" .. tostring(blocked) .. " clearable=" .. tostring(clearable))
            end
            s.spawn, s.spawnWhy = addon.people.spawn({ how = "appear", recruited = false, key = "cleared",
                at = { x = s.spot:getX(), y = s.spot:getY(), z = s.spot:getZ() }, clear = 5,
                identity = { gender = "male", forename = "Hollis", surname = "Reed" }, stayGameHours = 2 })
            if not s.spawn then return fail("spawn", "spawn refused: " .. tostring(s.spawnWhy)) end
            s.spawnAt = current
            return
        end
        local state, value = addon.people.spawnStatus(s.spawn)
        if state == "pending" and current - s.spawnAt < 25000 then return end
        local record = state == "spawned" and SC.Registry.byId(value) or nil
        local actor = record and record.actor
        check("clear_spawn_arrived", state == "spawned" and actor ~= nil and gone(s.lurker)
                and distanceFrom(actor, s.spot:getX() + 0.5, s.spot:getY() + 0.5) <= 1.5,
            "state=" .. tostring(state) .. "/" .. tostring(value) .. " zombie gone=" .. tostring(gone(s.lurker))
                .. " after " .. tostring(current - s.spawnAt) .. " ms")
        restore(H, s)
        setPhase("finish", current)
        return
    end
end

SCRealSandboxHarnessProbes = SCRealSandboxHarnessProbes or {}
SCRealSandboxHarnessProbes.SCClearProbe = Probe
return Probe
