-- SPDX-License-Identifier: MIT
-- Disposable clone only. API 1.0's places on the real map: the player's own
-- spot described from the game's street data and the building there, and a
-- watched circle entered, left, entered again and unwatched, with the player
-- placed by the harness each time. Every check reads the real player.
local Probe = {}
local OWNER = "live.probe"
local KINDS = { house = true, store = true, gas_station = true, police = true, fire_station = true,
    building = true, outdoors = true }
local DIRECTIONS = { north = true, south = true, east = true, west = true,
    northeast = true, northwest = true, southeast = true, southwest = true }

local function disableArrivals(SC)
    local sandbox = type(SandboxVars) == "table" and SandboxVars.LivingFellows
    for option, key in pairs({ EncountersEnabled = "productionEncounterEnabled", FirstMeetingEnabled = "firstMeetingEnabled",
        HouseholdSpawnsEnabled = "factionEnabled", OddballsEnabled = "oddballsEnabled",
        BanditCampsEnabled = "banditFactionEnabled" }) do
        if sandbox then sandbox[option] = false end
        SC.Config._setForTests(key, false)
    end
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

-- A free square 8 to 12 m from the player, on the same floor.
local function freeSquareAway(U, player)
    local x, y, z = math.floor(player:getX()), math.floor(player:getY()), math.floor(player:getZ())
    for distance = 8, 12 do
        for step = 0, 15 do
            local angle = step * math.pi / 8
            local square = getCell():getGridSquare(x + math.floor(math.cos(angle) * distance + 0.5),
                y + math.floor(math.sin(angle) * distance + 0.5), z)
            if square and U.isSquareFree(square) then return square end
        end
    end
end

local function words(result)
    if type(result) ~= "table" then return tostring(result) end
    return "kind=" .. tostring(result.kind) .. " street=" .. tostring(result.street) .. " meters="
        .. tostring(result.meters) .. " direction=" .. tostring(result.direction) .. " text=" .. tostring(result.text)
end

-- The phrase must follow the approved forms for its parts.
local function consistent(result)
    if type(result) ~= "table" or not KINDS[result.kind] then return false end
    local label = ({ house = "house", store = "store", gas_station = "gas station", police = "police station",
        fire_station = "fire station", building = "building" })[result.kind]
    if result.street == nil then
        return result.meters == nil and result.direction == nil
            and result.text == (label and ("the " .. label) or nil)
    end
    if type(result.street) ~= "string" or type(result.meters) ~= "number" or result.meters % 1 ~= 0
        or result.meters < 0 or not DIRECTIONS[result.direction] then return false end
    local where = result.meters <= 20 and ("on " .. result.street)
        or (tostring(result.meters) .. " meters " .. result.direction .. " of " .. result.street)
    return result.text == (label and ("the " .. label .. " " .. where) or where)
end

function Probe.step(H, current, check, result, setPhase)
    local SC, U = LivingFellows, LivingFellows.GameplayUtil
    local Places = SC.Places
    H.places = H.places or {}
    local s = H.places
    local function fail(name, detail)
        result("FAIL", "places_" .. name, tostring(detail))
        setPhase("finish", current)
    end
    local function waited(ms) return current - H.phaseStartedAt >= ms end
    if H.phase == "places_load" then
        if not s.loadAt then
            disableArrivals(SC)
            s.loadAt = current
            return
        end
        if current - s.loadAt < 1500 then return end
        if not Places then return fail("module", "SC.Places is missing") end
        local player = H.player
        s.home = player:getCurrentSquare()
        local here = Places.describe({ x = math.floor(player:getX()), y = math.floor(player:getY()),
            z = math.floor(player:getZ()) })
        local far = Places.describe({ x = math.floor(player:getX()) + 150, y = math.floor(player:getY()) })
        check("places_describe", consistent(here) and here.street ~= nil and consistent(far),
            "here: " .. words(here) .. " | 150 m east: " .. words(far))
        local target = freeSquareAway(U, player)
        if not target or not s.home then return fail("site", "no free square 8 to 12 m from the player") end
        s.target, s.entries = target, {}
        s.handle, s.why = Places.watch(OWNER, { x = target:getX(), y = target:getY(), radius = 2 },
            function(data) s.entries[#s.entries + 1] = data end)
        if not s.handle then return fail("watch", "watch refused: " .. tostring(s.why)) end
        setPhase("places_enter", current)
        return
    end
    if H.phase == "places_enter" then
        if not s.placedIn then
            if not waited(1500) then return end
            check("places_away", #s.entries == 0, "entries before entering=" .. tostring(#s.entries))
            s.placedIn = place(H.player, s.target)
            if not s.placedIn then return fail("place", "the player could not be placed in the circle") end
            return
        end
        if not waited(5000) then return end
        local entry = s.entries[1]
        check("places_entered", #s.entries == 1 and entry.handle == s.handle
                and math.abs(entry.x - s.target:getX()) <= 1 and math.abs(entry.y - s.target:getY()) <= 1,
            "entries=" .. tostring(#s.entries) .. " at=" .. tostring(entry and entry.x) .. ":" .. tostring(entry and entry.y)
                .. " target=" .. tostring(s.target:getX()) .. ":" .. tostring(s.target:getY()))
        setPhase("places_reenter", current)
        return
    end
    if H.phase == "places_reenter" then
        if not s.left then
            s.left = place(H.player, s.home)
            if not s.left then return fail("place", "the player could not be placed back home") end
            return
        end
        if not s.back then
            if not waited(2500) then return end
            s.back = place(H.player, s.target)
            return
        end
        if not waited(6000) then return end
        check("places_reentered", #s.entries == 2, "entries after leaving and coming back=" .. tostring(#s.entries))
        local removed = Places.unwatch(OWNER, s.handle)
        local again = select(2, Places.unwatch(OWNER, s.handle))
        check("places_unwatch", removed == true and again == "watch_not_found",
            "unwatch=" .. tostring(removed) .. " again=" .. tostring(again))
        setPhase("places_after", current)
        return
    end
    if H.phase == "places_after" then
        if not s.out then
            s.out = place(H.player, s.home)
            return
        end
        if not s.inAgain then
            if not waited(2500) then return end
            s.inAgain = place(H.player, s.target)
            return
        end
        if not waited(6000) then return end
        check("places_unwatched_silent", #s.entries == 2, "entries after unwatch=" .. tostring(#s.entries))
        place(H.player, s.home)
        setPhase("finish", current)
        return
    end
end

SCRealSandboxHarnessProbes = SCRealSandboxHarnessProbes or {}
SCRealSandboxHarnessProbes.SCPlacesProbe = Probe
return Probe
