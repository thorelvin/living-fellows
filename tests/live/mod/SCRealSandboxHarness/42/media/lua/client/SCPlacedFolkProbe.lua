-- SPDX-License-Identifier: MIT
-- Disposable clone only. API 1.4 placed Folk (0.27.467) on the real map. A
-- test add-on registers on the 1.4 preview as the game loads and defines Walt
-- Tester at a fixed home in a real two-storey house about 170 m east of
-- where the seed save's player stands (config placed_folk_home=x,y,z moves
-- it), with radius 12, building
-- protection and a clear of 8 m, and a second placed Folk far away that is
-- never visited. Households, bandits and arrivals are off and the random
-- Strange Folk pool is held quiet, so only placed Folk can appear.
--
-- Beyond 100 m nothing happens. The player is then put about 40 m west of the
-- home (the game loads about 50 m around the player): while the house loads,
-- LF's own house picker must refuse it as reserved. Released, the Folk must appear once, inside the radius, on a
-- square the player could not see, after one clear at the home, with the
-- house protected; then hold the home square. A zombie in the territory is
-- fought and the Folk walks home again. Within 12 m of the house the
-- protection ends. Killed, the Folk stays dead and never appears again; the
-- game is saved for -PlacedFolkResume -SeedSave <the stage clone>, which
-- checks after a reload that the Folk is still dead and not created again,
-- and the unvisited Folk still waits with nothing saved. With
-- placed_folk_removed=true the resume loads with the placed add-on gone
-- (removed before the far Folk was ever met, after Walt's death) and a second
-- add-on in its place: nothing may appear, Walt's ending stays in the ledger
-- for a return, and the other add-on's placed Folk must still be ready (the
-- ledger was not quarantined).
--
-- With placed_folk_dormant=N (performance runs) it instead defines N placed
-- Folk that wait within wake range but can never appear: the odd ones are
-- ready and stand in the camp (each try stops at home_in_camp), the even ones
-- wait for world day 9999 (homes on a ring 60 m out). The game keeps squares
-- loaded farther than 100 m around the player, so an unloaded home in range
-- does not stay one. A minute in, it times the real placed pulse, steady and
-- with every cooldown cleared before each call (the worst case), and prints
-- both with the loaded width.
local Probe = {}
local CONFIG_FILE = "LivingFellowsHarness/config.ini"
local PROOF = "LF_PlacedFolkProbeProof"
local FOLK, FAR = "live.placed:warden", "live.placed:faraway"
local RADIUS, CLEAR = 12, 8
-- The seed save's player and camp stand at about 11900,6756 (camp radius 12).
local START = { x = 11900, y = 6756 }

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

local function homeFromConfig()
    local x, y, z = string.match(tostring(configured("placed_folk_home") or ""), "^(%-?%d+),(%-?%d+),(%-?%d+)$")
    if x then return { x = tonumber(x), y = tonumber(y), z = tonumber(z) } end
    return { x = 12093, y = 6729, z = 0 }
end

-- Registration has to happen while the game loads, before add-ons seal.
local HOME, FAR_HOME = homeFromConfig(), { x = 12035, y = 6900, z = 0 }
local ROUTE = {
    { x = HOME.x, y = HOME.y, z = HOME.z },
    { x = HOME.x + 4, y = HOME.y - 2, z = HOME.z, wait = 4, emote = "wavehi" },
    { x = HOME.x - 1, y = HOME.y + 4, z = HOME.z, say = "Shelves are bare again." },
    { x = HOME.x + 8, y = HOME.y + 4, z = HOME.z, wait = 2 },
}
local ROUTE_HOURS = { from = 6, to = 22 }
local addon, registerFailure, defined, farDefined, dormant
local probeOn = configured("placed_folk_probe") == "true"
local removed = probeOn and configured("placed_folk_removed") == "true"
local survey = probeOn and configured("placed_folk_survey") == "true"
-- Route mode (0.27.468): Walt walks a round of four points in the house's
-- open ground-floor room and out of its east door (picked from a survey
-- run), from 6 to 22, without protection.
local routeMode = probeOn and configured("placed_folk_route") == "true"
local OTHER = "live.other:watch"
local dormantCount = tonumber(configured("placed_folk_dormant") or "")
if dormantCount and dormantCount < 1 then dormantCount = nil end
if probeOn or dormantCount then
    local SC = LivingFellows
    if SC and SC.ApiHost and SC.API and SC.ApiHost.preview("1.4") then
        local okay, value, reason = pcall(SC.API.addon, removed
            and { id = "live.other", name = "Live other probe", version = "1", api = "1.4" }
            or { id = "live.placed", name = "Live placed probe", version = "1", api = "1.4" })
        addon = okay and value or nil
        registerFailure = okay and reason or value
        if addon and removed then
            defined = { addon.folk.define({ name = "watch",
                identity = { forename = "Wes", surname = "Tester", gender = "male" },
                appearance = { outfit = "Tourist" }, moves = "post", where = { at = FAR_HOME, radius = 6 } }) }
        elseif addon and probeOn then
            defined = { addon.folk.define({ name = "warden",
                identity = { forename = "Walt", surname = "Tester", gender = "male" },
                appearance = { outfit = "Tourist" }, moves = routeMode and "route" or "post",
                route = routeMode and { points = ROUTE, hours = ROUTE_HOURS } or nil,
                where = { at = HOME, radius = RADIUS }, protect = not routeMode and "building" or nil, clear = CLEAR,
                canRecruit = function() return true end }) }
            farDefined = { addon.folk.define({ name = "faraway",
                identity = { forename = "Faye", surname = "Tester", gender = "female" },
                appearance = { outfit = "Tourist" }, moves = "pace", where = { at = FAR_HOME, radius = 6 } }) }
        elseif addon then
            dormant = 0
            for index = 1, math.min(dormantCount, 32) do
                local angle = index * 2 * math.pi / math.min(dormantCount, 32)
                local inCamp = index % 2 == 1
                local reach = inCamp and 6 or 60
                local okay2 = addon.folk.define({ name = "dormant" .. index,
                    identity = { forename = "Dee", surname = "Tester", gender = "female" },
                    appearance = { outfit = "Tourist" }, moves = "post", firstDay = not inCamp and 9999 or nil,
                    where = { at = { x = math.floor(START.x + reach * math.cos(angle)),
                        y = math.floor(START.y + reach * math.sin(angle)), z = 0 }, radius = 10 } })
                if okay2 == true then dormant = dormant + 1 end
            end
            print("SC_REAL_SANDBOX|NOTE|placed_folk_dormant|defined=" .. dormant)
            -- A minute in, time the real pulse: steady, then the worst case.
            local measured
            local function measure()
                local player = getPlayer and getPlayer()
                local P, clock = SC.PlacedSites, SC.Performance and SC.Performance.preciseNowMs
                if measured or not player or not P or not clock or not SC.Runtime then return end
                measured = true
                Events.EveryOneMinute.Remove(measure)
                local inRange, wake = 0, SC.Config.get("factionWakeDistance")
                for _, definition in ipairs(SC.Oddballs.placedDefinitions()) do
                    local home = definition.placed
                    if (home.x - player:getX()) ^ 2 + (home.y - player:getY()) ^ 2 < wake * wake then
                        inRange = inRange + 1
                    end
                end
                local steady, worst, peak = 0, 0, 0
                for _ = 1, 200 do
                    local started = clock()
                    P.pulse(player, SC.GameplayUtil.nowMs())
                    steady = steady + clock() - started
                end
                for _ = 1, 200 do
                    P.reset()
                    local started = clock()
                    P.pulse(player, SC.GameplayUtil.nowMs())
                    local spent = clock() - started
                    worst, peak = worst + spent, math.max(peak, spent)
                end
                P.reset()
                local width = getCell():getChunkMap(0):getWidthInTiles()
                print(string.format("SC_REAL_SANDBOX|NOTE|placed_folk_pulse_cost|homes=%d in_range=%d steady_ms=%.4f"
                    .. " worst_ms=%.4f worst_peak_ms=%.4f player=%d,%d loaded_width=%s", dormant, inRange, steady / 200,
                    worst / 200, peak, math.floor(player:getX()), math.floor(player:getY()), tostring(width)))
            end
            Events.EveryOneMinute.Add(measure)
        end
    else
        registerFailure = "preview_unavailable"
    end
end

-- Only placed Folk may appear: households, bandits and arrivals off, the
-- Strange Folk switch on (placed Folk obey it), the random pool held quiet.
local function quietWorld(SC)
    local sandbox = type(SandboxVars) == "table" and SandboxVars.LivingFellows
    for option, key in pairs({ EncountersEnabled = "productionEncounterEnabled", FirstMeetingEnabled = "firstMeetingEnabled",
        HouseholdSpawnsEnabled = "factionEnabled", BanditCampsEnabled = "banditFactionEnabled" }) do
        if sandbox then sandbox[option] = false end
        SC.Config._setForTests(key, false)
    end
    if sandbox then sandbox.OddballsEnabled = true end
    SC.Config._setForTests("oddballsEnabled", true)
    SC.Oddballs.pulse = function() return true, "placed_probe_quiet", false end
end

local function squareAt(x, y, z) return getCell():getGridSquare(x, y, z) end
local function teleport(player, x, y, z) return pcall(function() player:teleportTo(x + 0.5, y + 0.5, z) end) end

local function distance(ax, ay, bx, by) return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2) end

local function homeDistance(actor)
    return distance(actor:getX(), actor:getY(), HOME.x + 0.5, HOME.y + 0.5)
end

local function metersToBounds(x, y, bounds)
    local dx = math.max(bounds.x1 - x, 0, x - (bounds.x2 + 1))
    local dy = math.max(bounds.y1 - y, 0, y - (bounds.y2 + 1))
    return math.sqrt(dx * dx + dy * dy)
end

-- A free outdoor square nearest..farthest m from the building.
local function spotNear(bounds, nearest, farthest)
    for x = bounds.x1 - farthest, bounds.x2 + farthest do
        for y = bounds.y1 - farthest, bounds.y2 + farthest do
            local square = squareAt(x, y, 0)
            local meters = metersToBounds(x, y, bounds)
            if square and square:isFree(false) and square:getBuilding() == nil
                and meters >= nearest and meters <= farthest then return square end
        end
    end
end

local function folkGroups(SC)
    local list = {}
    for _, group in ipairs(SC.Factions.list(false)) do
        if type(group.oddball) == "table" and group.oddball.id == FOLK then list[#list + 1] = group end
    end
    return list
end

local function livingFolk(SC)
    for _, group in ipairs(folkGroups(SC)) do
        local actor = group.lifecycle ~= "destroyed" and SC.OddballKit.livingActor(group) or nil
        if actor then return actor, group end
    end
end

local function describe(status)
    if type(status) ~= "table" then return tostring(status) end
    local home = status.home
    return "state=" .. tostring(status.state) .. " stage=" .. tostring(status.stage) .. " person="
        .. tostring(status.person) .. " home=" .. (home and (home.x .. "," .. home.y .. "," .. home.z) or "nil")
end

local function protectionRecord(SC)
    local saved = SC.PlaceProtection.export()
    for handle, record in pairs(saved and saved.records or {}) do
        if record.folk == FOLK then return handle, record end
    end
end

-- Every object the home protection holds: protected and shut.
local function protectedObjects(SC, handle, record)
    local DP, wrong, held = SC.DoorProtection, {}, 0
    for _, locator in ipairs(record.objects or {}) do
        local object = DP.objectAt(locator)
        local marker = object and DP.markerOf(object)
        if marker and marker.owner == "addon:" .. handle and (object:IsOpen() or object:isLocked()) then
            held = held + 1
        else
            wrong[#wrong + 1] = locator.x .. "," .. locator.y .. " " .. tostring(locator.kind)
        end
    end
    return held, wrong
end

local function markersLeft(SC, record)
    local DP, left = SC.DoorProtection, {}
    for _, locator in ipairs(record.objects or {}) do
        local object = DP.objectAt(locator)
        if object and DP.markerOf(object) then left[#left + 1] = locator.x .. "," .. locator.y end
    end
    return left
end

-- Survey mode: the house and its yard, square by square, both floors.
-- . free outdoors, a letter free in a room (legend below), # blocked,
-- D door, W window, S stairs, ? not loaded, H the home.
local function printSurvey(bounds)
    local legend, letters = {}, {}
    for z = 0, 1 do
        for y = bounds.y1 - 4, bounds.y2 + 4 do
            local row = {}
            for x = bounds.x1 - 5, bounds.x2 + 5 do
                local square, mark = squareAt(x, y, z), "?"
                if square then
                    local door, window = false, false
                    local objects = square:getObjects()
                    for index = 0, objects:size() - 1 do
                        local object = objects:get(index)
                        if instanceof(object, "IsoDoor") or (instanceof(object, "IsoThumpable") and object:isDoor()) then door = true end
                        if instanceof(object, "IsoWindow") then window = true end
                    end
                    local room = square:getRoom()
                    if x == HOME.x and y == HOME.y and z == HOME.z then mark = "H"
                    elseif door then mark = "D"
                    elseif window then mark = "W"
                    elseif square:HasStairs() then mark = "S"
                    elseif not square:isFree(false) then mark = "#"
                    elseif room then
                        local name = tostring(room:getName())
                        if not letters[name] then
                            letters[name] = string.char(96 + (#legend % 26) + 1)
                            legend[#legend + 1] = letters[name] .. "=" .. name
                        end
                        mark = letters[name]
                    else mark = "." end
                end
                row[#row + 1] = mark
            end
            print("SC_REAL_SANDBOX|NOTE|placed_survey|z=" .. z .. " y=" .. y .. " x0=" .. (bounds.x1 - 5) .. " "
                .. table.concat(row))
        end
    end
    print("SC_REAL_SANDBOX|NOTE|placed_survey_legend|" .. table.concat(legend, " "))
end

-- Route mode: which point a square or position is.
local function routeIndex(x, y, z)
    for index, point in ipairs(ROUTE) do
        if point.x == x and point.y == y and point.z == z then return index end
    end
end

local function nearestRoutePoint(actor)
    local best, bestDistance
    for index, point in ipairs(ROUTE) do
        local d = distance(actor:getX(), actor:getY(), point.x + 0.5, point.y + 0.5)
        if not bestDistance or d < bestDistance then best, bestDistance = index, d end
    end
    return best, bestDistance
end

-- The real style's own decisions, read from what it asks of the game:
-- folk_route targets, folk_route_stop arrivals, emotes, lines, skips, and
-- the time its update takes.
local function watchRoute(SC, s, current)
    s.targets, s.arrivals, s.emotes, s.lines, s.skips, s.homeAsks = {}, {}, {}, {}, {}, {}
    s.updates, s.updateMax, s.updateSum = 0, 0, 0
    s.navCalls, s.navSum, s.navMax, s.navReasons = 0, 0, 0, {}
    s.phaseCost = {}
    local nav, rel, odd, beh, diag = SC.Navigation, SC.Relationship, SC.Oddballs, SC.FactionBehavior, SC.Diagnostics
    local realRequest, realCancel, realEmote = nav.request, nav.cancel, rel.playEmote
    local realSay, realUpdate, realReport = odd.say, beh.update, diag.report
    local clock = SC.Performance.preciseNowMs
    local function now() return getTimestampMs() end
    nav.request = function(actor, target, mode, intent)
        if actor == s.actor and type(intent) == "table" and intent.action == "faction_route" then
            local started = clock()
            local a, b = realRequest(actor, target, mode, intent)
            local spent = clock() - started
            s.navCalls, s.navSum, s.navMax = s.navCalls + 1, s.navSum + spent, math.max(s.navMax, spent)
            s.navReasons[tostring(b)] = (s.navReasons[tostring(b)] or 0) + 1
            local index = routeIndex(target:getX(), target:getY(), target:getZ())
            local last = s.targets[#s.targets]
            if not last or last.index ~= index then s.targets[#s.targets + 1] = { index = index, at = now() } end
            return a, b
        end
        if actor == s.actor and type(intent) == "table" and intent.action == "faction_home" then
            s.homeAsks[#s.homeAsks + 1] = now()
        end
        return realRequest(actor, target, mode, intent)
    end
    nav.cancel = function(actor, reason, ...)
        if actor == s.actor and reason == "folk_route_stop" then
            local index, d = nearestRoutePoint(actor)
            s.arrivals[#s.arrivals + 1] = { index = index, at = now(), distance = d }
        end
        return realCancel(actor, reason, ...)
    end
    rel.playEmote = function(actor, name)
        local accepted, why = realEmote(actor, name)
        if actor == s.actor then s.emotes[#s.emotes + 1] = { name = name, accepted = accepted == true, at = now() } end
        return accepted, why
    end
    odd.say = function(actor, line, options)
        local accepted, why = realSay(actor, line, options)
        if type(options) == "table" and options.id == FOLK and tostring(options.beat):sub(1, 5) == "route" then
            s.lines[#s.lines + 1] = { beat = options.beat, accepted = accepted, age = getGameTime():getWorldAgeHours(),
                line = line }
        end
        return accepted, why
    end
    beh.update = function(actor, ...)
        if actor ~= s.actor then return realUpdate(actor, ...) end
        local started = clock()
        local a, b, c = realUpdate(actor, ...)
        local spent = clock() - started
        s.updates, s.updateSum, s.updateMax = s.updates + 1, s.updateSum + spent, math.max(s.updateMax, spent)
        -- Per phase: the off-hours hold is the post style's cost, a baseline.
        local phase = tostring(s.phaseName)
        local bucket = s.phaseCost[phase] or { calls = 0, sum = 0, max = 0, gap = 0 }
        bucket.calls, bucket.sum, bucket.max = bucket.calls + 1, bucket.sum + spent, math.max(bucket.max, spent)
        -- The longest wait between two updates in the phase: the style starts
        -- again at the nearest point after 5 s.
        local stamp = now()
        if bucket.last then bucket.gap = math.max(bucket.gap, stamp - bucket.last) end
        bucket.last = stamp
        s.phaseCost[phase] = bucket
        return a, b, c
    end
    diag.report = function(category, id, message, detail, ...)
        if message == "placed Folk route point skipped" then s.skips[#s.skips + 1] = tostring(detail) end
        return realReport(category, id, message, detail, ...)
    end
    s.unwatchRoute = function()
        nav.request, nav.cancel, rel.playEmote = realRequest, realCancel, realEmote
        odd.say, beh.update, diag.report = realSay, realUpdate, realReport
    end
end

-- Arrivals in round order: each the point after the one before, and each
-- stop made at its point (the style stops within 1.25 m of the centre).
local function inOrder(arrivals, from)
    for index = from or 1, #arrivals do
        if arrivals[index].distance > 1.3 then return false end
        if index > (from or 1) and arrivals[index].index ~= arrivals[index - 1].index % #ROUTE + 1 then return false end
    end
    return true
end

local function arrivalText(arrivals, from)
    local parts = {}
    for index = from or 1, #arrivals do
        parts[#parts + 1] = arrivals[index].index .. string.format("@%.1f", arrivals[index].distance)
    end
    return table.concat(parts, " ")
end

-- A zombie in the Folk's own room, 2 to 4 m away on a straight open line, so
-- the Folk's senses pick it up and it can reach the Folk.
local function zombieNearFolk(SC, actor)
    local U = SC.GameplayUtil
    local from = actor:getCurrentSquare()
    local ax, ay = math.floor(actor:getX()), math.floor(actor:getY())
    for _, step in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
        local previous, best = from, nil
        for reach = 1, 4 do
            local square = getCell():getGridSquare(ax + step[1] * reach, ay + step[2] * reach, HOME.z)
            if not square or not U.isSquareFree(square) or U.edgeBlocked(previous, square)
                or square:getRoom() ~= from:getRoom() then break end
            if reach >= 2 then best = square end
            previous = square
        end
        if best then
            local zombies = addZombiesInOutfit(best:getX(), best:getY(), best:getZ(), 1, nil, 0)
            local zombie = zombies and zombies:size() > 0 and zombies:get(0) or nil
            if zombie then
                pcall(function() zombie:setTarget(actor) end)
                pcall(function() zombie:spotted(actor, true) end)
                return zombie, best
            end
        end
    end
end

local function spawnZombie(square)
    local okay, list = pcall(addZombiesInOutfit, square:getX(), square:getY(), square:getZ(), 1, nil, 0)
    return okay and list and list:size() > 0 and list:get(0) or nil
end

-- Watches for the placed Folk's appearance and clear, without changing them.
local function watch(SC, s, player)
    local Diagnostics, Clearing = SC.Diagnostics, SC.PlaceClearing
    local report, begin = Diagnostics.report, Clearing.begin
    local Placed, pulse, clock = SC.PlacedSites, SC.PlacedSites.pulse, SC.Performance.preciseNowMs
    s.unwatch = function() Diagnostics.report, Clearing.begin, Placed.pulse = report, begin, pulse end
    s.pulses, s.pulseMax, s.spike = 0, 0, nil
    Placed.pulse = function(...)
        local before, started = #s.appeared, clock()
        local a, b = pulse(...)
        local spent = clock() - started
        s.pulses, s.pulseMax = s.pulses + 1, math.max(s.pulseMax, spent)
        if #s.appeared > before then s.spike = spent end
        return a, b
    end
    -- What one activation spends, step by step.
    s.steps = {}
    local function timed(owner, name)
        local original = owner[name]
        local restore = s.unwatch
        s.unwatch = function() owner[name] = original; restore() end
        owner[name] = function(...)
            local started = clock()
            local a, b, c, d = original(...)
            s.steps[#s.steps + 1] = string.format("%s=%.2f", name, clock() - started)
            return a, b, c, d
        end
    end
    timed(SC.Factions, "placedHouseAt")
    timed(SC.Factions, "createOddballGroup")
    timed(SC.PlaceProtection, "startHome")
    timed(SC.Oddballs, "activatePlaced")
    Diagnostics.report = function(category, id, message, detail, ...)
        if id == FOLK and message == "placed Folk appeared" then
            local x, y, z = string.match(tostring(detail), "^(%-?%d+),(%-?%d+),(%-?%d+)$")
            local square = x and squareAt(tonumber(x), tonumber(y), tonumber(z))
            s.appeared[#s.appeared + 1] = { x = tonumber(x), y = tonumber(y), z = tonumber(z),
                seen = square ~= nil and SC.GameplayUtil.canSee(player, square), loaded = square ~= nil }
        elseif id == FOLK and message == "placed Folk waiting" then
            s.waits[#s.waits + 1] = tostring(detail)
        end
        return report(category, id, message, detail, ...)
    end
    Clearing.begin = function(area, viewer, ...)
        s.clears[#s.clears + 1] = { x = area.x, y = area.y, z = area.z, radius = area.radius }
        return begin(area, viewer, ...)
    end
end

function Probe.step(H, current, check, result, setPhase)
    local SC = LivingFellows
    H.placedFolk = H.placedFolk or { appeared = {}, waits = {}, clears = {} }
    local s = H.placedFolk
    s.phaseName = H.phase
    local player = H.player
    local function fail(name, detail)
        if s.unwatch then s.unwatch() end
        if s.realPulse then SC.PlacedSites.pulse, s.realPulse = s.realPulse, nil end
        result("FAIL", "placed_" .. name, tostring(detail))
        setPhase("finish", current)
    end
    local function waited(ms) return current - H.phaseStartedAt >= ms end

    if H.phase == "placed_load" then
        if not s.loadAt then
            quietWorld(SC)
            s.ghost = player:isGhostMode()
            player:setGhostMode(true)
            s.loadAt, s.lastSeedDay = current, SC.Oddballs.export().lastSeedDay
            return
        end
        if current - s.loadAt < 1500 then return end
        if not addon then return fail("addon", "the test add-on did not register: " .. tostring(registerFailure)) end
        check("placed_defined", defined and defined[1] == true and farDefined and farDefined[1] == true,
            "warden=" .. tostring(defined and defined[2]) .. " at " .. tostring(defined and defined[3])
                .. " faraway=" .. tostring(farDefined and farDefined[2]))
        local status = addon.folk.get("warden")
        check("placed_waiting", status and status.state == "waiting" and status.person == nil and status.home
                and status.home.x == HOME.x and status.home.y == HOME.y and status.home.z == HOME.z,
            describe(status))
        local far = distance(player:getX(), player:getY(), HOME.x, HOME.y)
        local camp = SC.BaseLife and SC.BaseLife.active and SC.BaseLife.active()
        local core = type(camp) == "table" and camp.core
        print("SC_REAL_SANDBOX|NOTE|placed_start|player=" .. math.floor(player:getX()) .. "," .. math.floor(player:getY())
            .. " camp=" .. (core and (core.x .. "," .. core.y .. " r" .. tostring(camp.radius)) or "none")
            .. " home=" .. HOME.x .. "," .. HOME.y .. "," .. HOME.z .. " far=" .. math.floor(far))
        if far <= 100 then return fail("site", "the player starts " .. math.floor(far) .. " m from the home") end
        s.startFar = far
        setPhase("placed_far", current)
        return
    end

    -- Beyond 100 m: nothing is tried.
    if H.phase == "placed_far" then
        if not waited(8000) then return end
        local status = addon.folk.get("warden")
        check("placed_far_waits", status.state == "waiting" and SC.PlacedSites.waitingReason(FOLK) == nil
                and SC.Oddballs.export().pending == nil and #folkGroups(SC) == 0,
            describe(status) .. " reason=" .. tostring(SC.PlacedSites.waitingReason(FOLK)) .. " at "
                .. math.floor(s.startFar) .. " m")
        -- Hold activation while the house loads, to ask LF's own picker.
        s.realPulse = SC.PlacedSites.pulse
        SC.PlacedSites.pulse = function() end
        teleport(player, HOME.x - 40, HOME.y, 0)
        setPhase("placed_approach", current)
        return
    end

    if H.phase == "placed_approach" then
        local homeSquare = squareAt(HOME.x, HOME.y, HOME.z)
        local house, why = homeSquare and SC.Factions.placedHouseAt(homeSquare, HOME)
        if not house then
            if waited(30000) then return fail("house", "home house not ready: " .. tostring(why)) end
            return
        end
        if not s.settled then
            -- A free outdoor square about 40 m west, so the player stands clear.
            for dx = 0, 6 do
                for dy = -6, 6 do
                    local square = not s.settled and squareAt(HOME.x - 40 - dx, HOME.y + dy, 0)
                    if square and square:isFree(false) and square:getBuilding() == nil then
                        teleport(player, square:getX(), square:getY(), 0)
                        s.settled = current
                    end
                end
            end
            s.settled = s.settled or current
            return
        end
        if current - s.settled < 2000 then return end
        s.house = house
        local b = house.bounds
        print("SC_REAL_SANDBOX|NOTE|placed_house|bounds=" .. b.x1 .. "," .. b.y1 .. "-" .. b.x2 .. "," .. b.y2
            .. " openings=" .. #(house.openings or {}) .. " player=" .. math.floor(player:getX()) .. ","
            .. math.floor(player:getY()))
        if survey then
            printSurvey(b)
            SC.PlacedSites.pulse, s.realPulse = s.realPulse, nil
            if s.ghost ~= nil then player:setGhostMode(s.ghost) end
            result("PASS", "placed_survey", "printed")
            setPhase("finish", current)
            return
        end
        local picked, reason = SC.Factions.oddballHouseAt(homeSquare, player, true)
        check("placed_reserved", picked == nil and reason == "house_reserved",
            "LF's picker said " .. tostring(picked and picked.id) .. "/" .. tostring(reason))
        SC.PlacedSites.pulse, s.realPulse = s.realPulse, nil
        watch(SC, s, player)
        s.releasedAt = current
        setPhase("placed_appear", current)
        return
    end

    -- Released: one Folk, inside the radius, out of sight, after one clear.
    if H.phase == "placed_appear" then
        local status = addon.folk.get("warden")
        local actor = livingFolk(SC)
        if not (actor and status and status.state == "active") then
            if waited(120000) then
                return fail("appear", "no Folk after 120 s: " .. describe(status) .. " waits="
                    .. table.concat(s.waits, ";"))
            end
            return
        end
        if not waited(1500) then return end
        s.actor = actor
        local spot = s.appeared[1]
        check("placed_appeared", homeDistance(actor) <= RADIUS + 0.75 and #s.appeared == 1,
            string.format("%.1f m from home after %d ms, reports=%d waits=%s", homeDistance(actor),
                current - s.releasedAt, #s.appeared, table.concat(s.waits, ";")))
        check("placed_unseen", spot ~= nil and spot.loaded and spot.seen == false
                and distance(spot.x, spot.y, HOME.x, HOME.y) <= RADIUS,
            spot and (spot.x .. "," .. spot.y .. "," .. spot.z .. " seen=" .. tostring(spot.seen)) or "no report")
        check("placed_once", #folkGroups(SC) == 1, "groups=" .. #folkGroups(SC))
        print(string.format("SC_REAL_SANDBOX|NOTE|placed_pulse_cost|pulses=%d max_ms=%.3f activation_ms=%s steps=%s",
            s.pulses, s.pulseMax, s.spike and string.format("%.3f", s.spike) or "none", table.concat(s.steps, " ")))
        local clear = s.clears[1]
        check("placed_cleared", #s.clears == 1 and clear.x == HOME.x and clear.y == HOME.y and clear.radius == CLEAR,
            "clears=" .. #s.clears)
        check("placed_status_active", status.person == SC.Registry.idOf(actor) and status.home.x == HOME.x,
            describe(status) .. " actor=" .. tostring(SC.Registry.idOf(actor)))
        check("placed_not_ambient", SC.Oddballs.export().lastSeedDay == s.lastSeedDay,
            "lastSeedDay " .. tostring(s.lastSeedDay) .. " -> " .. tostring(SC.Oddballs.export().lastSeedDay))
        local handle, record = protectionRecord(SC)
        local held, wrong = 0, {}
        if record then held, wrong = protectedObjects(SC, handle, record) end
        if routeMode then
            check("placed_route_unprotected", record == nil, "record=" .. tostring(handle))
            setPhase("placed_route_start", current)
            return
        end
        check("placed_protected", record ~= nil and record.state == "protected" and held > 0 and #wrong == 0,
            "record=" .. tostring(handle) .. " held=" .. held .. " wrong=" .. table.concat(wrong, "; "))
        s.handle, s.record = handle, record
        setPhase("placed_post", current)
        return
    end

    -- Route mode: noon, the player in the east yard within 16 m of every
    -- point, the style's decisions watched.
    if H.phase == "placed_route_start" then
        local actor = livingFolk(SC)
        if not actor then return fail("route", "the Folk is gone") end
        s.actor = actor
        local bat = actor:getInventory():AddItem("Base.BaseballBat")
        if bat then actor:setPrimaryHandItem(bat) end
        getGameTime():setTimeOfDay(12)
        local spot
        -- 8 to 10 m east of the home, north of point 4 (the survey's yard;
        -- farther east was not loaded from the approach spot).
        for dx = 10, 8, -1 do
            for dy = -3, 0 do
                local square = not spot and squareAt(HOME.x + dx, HOME.y + dy, 0)
                if square and square:isFree(false) and square:getBuilding() == nil then spot = square end
            end
        end
        if not spot then return fail("route", "no free square in the east yard") end
        teleport(player, spot:getX(), spot:getY(), 0)
        watchRoute(SC, s, current)
        print("SC_REAL_SANDBOX|NOTE|placed_route_start|player=" .. spot:getX() .. "," .. spot:getY()
            .. " folk=" .. math.floor(actor:getX()) .. "," .. math.floor(actor:getY()))
        setPhase("placed_route_round", current)
        return
    end

    if H.phase == "placed_route_round" then
        if not livingFolk(SC) then return fail("route", "the Folk is gone") end
        if #s.arrivals < 7 and not waited(240000) then return end
        local a = s.arrivals
        local seen = {}
        for _, arrival in ipairs(a) do seen[arrival.index] = true end
        check("placed_route_order", #a >= 7 and inOrder(a), "arrivals " .. arrivalText(a) .. " skips="
            .. table.concat(s.skips, ";"))
        check("placed_route_every_point", seen[1] and seen[2] and seen[3] and seen[4] and #s.skips == 0,
            "points reached: " .. arrivalText(a) .. " skips=" .. table.concat(s.skips, ";"))
        -- The wait at point 2: from its arrival to the next target asked.
        local dwell = {}
        for _, arrival in ipairs(a) do
            if arrival.index == 2 then
                for _, target in ipairs(s.targets) do
                    if target.at > arrival.at and target.index ~= 2 then
                        dwell[#dwell + 1] = target.at - arrival.at
                        break
                    end
                end
            end
        end
        local shortest = math.huge
        for _, ms in ipairs(dwell) do shortest = math.min(shortest, ms) end
        check("placed_route_waits", #dwell >= 1 and shortest >= 3900, "stop 2 held " .. table.concat(dwell, ",") .. " ms")
        local waves, twos = 0, 0
        for _, emote in ipairs(s.emotes) do if emote.accepted and emote.name == "wavehi" then waves = waves + 1 end end
        for _, arrival in ipairs(a) do if arrival.index == 2 then twos = twos + 1 end end
        check("placed_route_emote", waves >= 1 and waves <= twos, "waves=" .. waves .. " stop-2 arrivals=" .. twos
            .. " tries=" .. #s.emotes)
        local said, gapOk, lastAge = 0, true, nil
        for _, line in ipairs(s.lines) do
            if line.beat == "route3" and line.accepted then
                if lastAge and line.age - lastAge < 10 / 60 - 1e-6 then gapOk = false end
                said, lastAge = said + 1, line.age
            end
        end
        local threes = 0
        for _, arrival in ipairs(a) do if arrival.index == 3 then threes = threes + 1 end end
        check("placed_route_line", said >= 1 and gapOk and said <= threes, "said=" .. said .. " stop-3 arrivals=" .. threes
            .. " gaps ok=" .. tostring(gapOk) .. " others=" .. (#s.lines - said))
        local round = s.phaseCost.placed_route_round
        check("placed_route_update_gaps", round ~= nil and round.gap < 5000,
            "longest wait between updates " .. tostring(round and round.gap) .. " ms over "
                .. tostring(round and round.calls) .. " updates (the round restarts at the nearest point after 5 s)")
        s.roundArrivals = #a
        getGameTime():setTimeOfDay(23)
        setPhase("placed_route_hours", current)
        return
    end

    -- 23:00, outside 6-22: the Folk goes home and holds it for 15 s.
    if H.phase == "placed_route_hours" then
        local actor = livingFolk(SC)
        if not actor then return fail("route", "the Folk is gone") end
        if not s.homeSince then
            if homeDistance(actor) <= 1.5 and #s.homeAsks > 0 then
                s.homeSince, s.targetsAtHome, s.arrivalsAtHome = current, #s.targets, #s.arrivals
            elseif waited(60000) then
                return fail("route_off_hours", string.format("%.1f m from home after 60 s, home asks=%d", homeDistance(actor), #s.homeAsks))
            end
            return
        end
        s.homeFarthest = math.max(s.homeFarthest or 0, homeDistance(actor))
        if current - s.homeSince < 15000 then return end
        check("placed_route_off_hours", s.homeFarthest <= 1.5 and #s.targets == s.targetsAtHome
                and #s.arrivals == s.arrivalsAtHome,
            string.format("held home 15 s, farthest %.1f m, new targets %d, new arrivals %d", s.homeFarthest,
                #s.targets - s.targetsAtHome, #s.arrivals - s.arrivalsAtHome))
        getGameTime():setTimeOfDay(12)
        s.backFrom = #s.arrivals
        setPhase("placed_route_back", current)
        return
    end

    -- Back on hours: the round goes on from the nearest point (home = 1).
    if H.phase == "placed_route_back" then
        if not livingFolk(SC) then return fail("route", "the Folk is gone") end
        if #s.arrivals < s.backFrom + 2 and not waited(60000) then return end
        local next1, next2 = s.arrivals[s.backFrom + 1], s.arrivals[s.backFrom + 2]
        check("placed_route_resumes", next1 and next1.index == 1 and next2 and next2.index == 2,
            "after hours: " .. arrivalText(s.arrivals, s.backFrom + 1))
        setPhase("placed_route_defend", current)
        return
    end

    -- A zombie: the Folk fights it, then walks the round on from the
    -- nearest point, in order.
    if H.phase == "placed_route_defend" then
        local actor = livingFolk(SC)
        if not actor then return fail("route", "the Folk is gone") end
        if not s.zombie then
            s.zombie, s.zombieSquare = zombieNearFolk(SC, actor)
            if not s.zombie then return fail("route_defend", "no open square 2 to 4 m from the Folk in its room") end
            print("SC_REAL_SANDBOX|NOTE|placed_route_zombie|at=" .. s.zombieSquare:getX() .. "," .. s.zombieSquare:getY())
            return
        end
        local dead = s.zombie:isDead() or s.zombie:getHealth() <= 0
        if not dead and not waited(90000) then return end
        check("placed_route_defends", dead, "zombie dead=" .. tostring(dead) .. " after " .. (current - H.phaseStartedAt) .. " ms")
        if not dead then pcall(function() s.zombie:Kill(nil) end) end
        s.fightEnd = #s.arrivals
        setPhase("placed_route_after", current)
        return
    end

    if H.phase == "placed_route_after" then
        if not livingFolk(SC) then return fail("route", "the Folk is gone") end
        if #s.arrivals < s.fightEnd + 3 and not waited(90000) then return end
        check("placed_route_after_fight", #s.arrivals >= s.fightEnd + 3 and inOrder(s.arrivals, s.fightEnd + 1),
            "after the fight: " .. arrivalText(s.arrivals, s.fightEnd + 1))
        for phase, bucket in pairs(s.phaseCost) do
            print(string.format("SC_REAL_SANDBOX|NOTE|placed_route_phase_cost|%s|updates=%d avg_ms=%.4f max_ms=%.3f"
                .. " longest_gap_ms=%d", phase, bucket.calls, bucket.sum / bucket.calls, bucket.max, bucket.gap))
        end
        local reasons = {}
        for reason, count in pairs(s.navReasons) do reasons[#reasons + 1] = reason .. "=" .. count end
        table.sort(reasons)
        print(string.format("SC_REAL_SANDBOX|NOTE|placed_route_cost|updates=%d avg_ms=%.4f max_ms=%.3f arrivals=%d"
            .. " nav_calls=%d nav_avg_ms=%.4f nav_max_ms=%.3f nav=%s",
            s.updates, s.updates > 0 and s.updateSum / s.updates or 0, s.updateMax, #s.arrivals,
            s.navCalls, s.navCalls > 0 and s.navSum / s.navCalls or 0, s.navMax, table.concat(reasons, ",")))
        if s.unwatchRoute then s.unwatchRoute() end
        if s.unwatch then s.unwatch() end
        if s.ghost ~= nil then player:setGhostMode(s.ghost) end
        setPhase("finish", current)
        return
    end

    -- Post: the Folk walks to the home square and holds it.
    if H.phase == "placed_post" then
        local actor = livingFolk(SC)
        if not actor then return fail("post", "the Folk is gone") end
        if homeDistance(actor) > 1.5 and not waited(60000) then return end
        check("placed_holds_home", homeDistance(actor) <= 1.5,
            string.format("%.1f m from home after %d ms", homeDistance(actor), current - H.phaseStartedAt))
        -- A weapon in hand, so the defence below is a fight, not a shoving match.
        local bat = actor:getInventory():AddItem("Base.BaseballBat")
        if bat then actor:setPrimaryHandItem(bat) end
        setPhase("placed_defend", current)
        return
    end

    -- A zombie in the territory: fought, then the Folk walks home.
    if H.phase == "placed_defend" then
        local actor = livingFolk(SC)
        if not s.zombie then
            if not actor then return fail("defend", "the Folk is gone") end
            -- In the Folk's own room, 2 to 4 m away on a straight open line,
            -- so the Folk's senses pick it up and it can reach the Folk.
            local U = SC.GameplayUtil
            local from = actor:getCurrentSquare()
            local ax, ay = math.floor(actor:getX()), math.floor(actor:getY())
            for _, step in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
                local previous, best = from, nil
                for reach = 1, 4 do
                    local square = squareAt(ax + step[1] * reach, ay + step[2] * reach, HOME.z)
                    if not square or not U.isSquareFree(square) or U.edgeBlocked(previous, square)
                        or square:getRoom() ~= from:getRoom() then break end
                    if reach >= 2 then best = square end
                    previous = square
                end
                if best and not s.zombie then s.zombie, s.zombieSquare = spawnZombie(best), best end
            end
            if not s.zombie then return fail("defend", "no open square 2 to 4 m from the Folk in its room") end
            pcall(function() s.zombie:setTarget(actor) end)
            pcall(function() s.zombie:spotted(actor, true) end)
            s.maxDistance, s.closest = 0, math.huge
            print("SC_REAL_SANDBOX|NOTE|placed_zombie|at=" .. s.zombieSquare:getX() .. "," .. s.zombieSquare:getY()
                .. " folk=" .. ax .. "," .. ay)
            return
        end
        if actor then
            s.maxDistance = math.max(s.maxDistance, homeDistance(actor))
            s.closest = math.min(s.closest, distance(actor:getX(), actor:getY(), s.zombie:getX(), s.zombie:getY()))
        end
        local dead = s.zombie:isDead() or s.zombie:getHealth() <= 0
        if not (dead or not actor) and not waited(90000) then return end
        check("placed_defends", dead and actor ~= nil,
            "zombie dead=" .. tostring(dead) .. " folk alive=" .. tostring(actor ~= nil) .. " after "
                .. (current - H.phaseStartedAt) .. " ms, closest " .. string.format("%.1f", s.closest) .. " m, zombie health "
                .. string.format("%.2f", s.zombie:getHealth()))
        if not actor then return fail("defend", "the Folk died to one zombie") end
        if not dead then pcall(function() s.zombie:Kill(nil) end) end
        setPhase("placed_return", current)
        return
    end

    if H.phase == "placed_return" then
        local actor = livingFolk(SC)
        if not actor then return fail("return", "the Folk is gone") end
        s.maxDistance = math.max(s.maxDistance, homeDistance(actor))
        if homeDistance(actor) > 1.5 and not waited(45000) then return end
        check("placed_returns_home", homeDistance(actor) <= 1.5 and s.maxDistance <= RADIUS + 3,
            string.format("%.1f m from home, farthest %.1f m, after %d ms", homeDistance(actor), s.maxDistance,
                current - H.phaseStartedAt))
        local spot = spotNear(s.house.bounds, 6, 9)
        if not spot then return fail("near", "no free square 6 to 9 m from the house") end
        teleport(player, spot:getX(), spot:getY(), 0)
        setPhase("placed_near", current)
        return
    end

    -- Within 12 m of the house the protection ends; the Folk stays.
    if H.phase == "placed_near" then
        if not waited(4000) then return end
        local handle, record = protectionRecord(SC)
        local left = s.record and markersLeft(SC, s.record) or { "no record" }
        check("placed_protection_ends", (record == nil or record.state ~= "protected") and #left == 0,
            "record=" .. tostring(handle) .. " state=" .. tostring(record and record.state) .. " left="
                .. table.concat(left, "; "))
        check("placed_folk_stays", livingFolk(SC) ~= nil and addon.folk.get("warden").state == "active",
            describe(addon.folk.get("warden")))
        setPhase("placed_death", current)
        return
    end

    -- Killed: dead for good, never created again.
    if H.phase == "placed_death" then
        if not s.killed then
            local actor = livingFolk(SC)
            if not actor then return fail("death", "the Folk is gone before the kill") end
            s.killed = current
            s.reportsAtDeath = #s.appeared
            if not pcall(function() actor:Kill(nil) end) then actor:setHealth(0) end
            return
        end
        local status = addon.folk.get("warden")
        if not (status and status.state == "dead") and not waited(20000) then return end
        check("placed_dead", status and status.state == "dead", describe(status))
        setPhase("placed_no_respawn", current)
        return
    end

    if H.phase == "placed_no_respawn" then
        if not waited(25000) then return end
        local living = livingFolk(SC)
        check("placed_no_respawn", living == nil and SC.Oddballs.placedReady(FOLK) == false
                and #s.appeared == s.reportsAtDeath and SC.Oddballs.export().seeded[FOLK] ~= nil,
            "living=" .. tostring(living ~= nil) .. " ready=" .. tostring(SC.Oddballs.placedReady(FOLK))
                .. " reports=" .. #s.appeared .. " seeded=" .. tostring(SC.Oddballs.export().seeded[FOLK] ~= nil))
        local saved = SC.Runtime.save()
        local proof = ModData.getOrCreate(PROOF)
        local b = s.house.bounds
        proof.folk, proof.bounds = FOLK, { x1 = b.x1, y1 = b.y1, x2 = b.x2, y2 = b.y2 }
        if s.unwatch then s.unwatch() end
        if s.ghost ~= nil then player:setGhostMode(s.ghost) end
        result(saved and "PASS" or "FAIL", "placed_stage_saved", "saved=" .. tostring(saved))
        setPhase("finish", current)
        return
    end

    -- Reload of the stage clone: still dead, not created again; the
    -- unvisited Folk still waits with nothing saved.
    if H.phase == "placed_resume" then
        local proof = ModData.get(PROOF)
        if not s.ready then
            if not addon then return fail("addon", "the test add-on did not register: " .. tostring(registerFailure)) end
            if not proof or not waited(4000) then
                if waited(60000) then return fail("resume_proof", "no proof from the stage run") end
                return
            end
            quietWorld(SC)
            s.ghost = player:isGhostMode()
            player:setGhostMode(true)
            watch(SC, s, player)
            local spot = spotNear(proof.bounds, 6, 9)
            if not spot then
                teleport(player, proof.bounds.x2 + 8, proof.bounds.y1, 0)
                if not waited(20000) then return end
                return fail("resume_spot", "no free square 6 to 9 m from the house")
            end
            teleport(player, spot:getX(), spot:getY(), 0)
            s.ready, s.walkedAt = true, current
            return
        end
        if current - s.walkedAt < 20000 then return end
        if removed then
            local ledger = SC.Oddballs.export()
            local ready, why = SC.Oddballs.placedReady(OTHER)
            check("placed_removed_nothing_appears", livingFolk(SC) == nil and #s.appeared == 0 and #s.waits == 0,
                "living=" .. tostring(livingFolk(SC) ~= nil) .. " reports=" .. #s.appeared)
            check("placed_removed_ledger_kept", ledger.seeded[FOLK] ~= nil and ledger.seeded[FAR] == nil,
                "warden=" .. tostring(ledger.seeded[FOLK] ~= nil) .. " faraway=" .. tostring(ledger.seeded[FAR] ~= nil))
            check("placed_removed_other_ready", defined and defined[1] == true and ready == true,
                "defined=" .. tostring(defined and defined[2]) .. " ready=" .. tostring(ready) .. "/" .. tostring(why))
            local saved = SC.Runtime.save()
            if s.unwatch then s.unwatch() end
            if s.ghost ~= nil then player:setGhostMode(s.ghost) end
            result(saved and "PASS" or "FAIL", "placed_removed_saved", "saved=" .. tostring(saved))
            setPhase("finish", current)
            return
        end
        local status, far = addon.folk.get("warden"), addon.folk.get("faraway")
        check("placed_resume_dead", status and status.state == "dead", describe(status))
        check("placed_resume_no_respawn", livingFolk(SC) == nil and #s.appeared == 0
                and SC.Oddballs.placedReady(FOLK) == false,
            "living=" .. tostring(livingFolk(SC) ~= nil) .. " reports=" .. #s.appeared .. " waits="
                .. table.concat(s.waits, ";"))
        check("placed_resume_far_waits", far and far.state == "waiting" and SC.Oddballs.export().seeded[FAR] == nil,
            describe(far))
        if s.unwatch then s.unwatch() end
        if s.ghost ~= nil then player:setGhostMode(s.ghost) end
        setPhase("finish", current)
        return
    end
end

SCRealSandboxHarnessProbes = SCRealSandboxHarnessProbes or {}
SCRealSandboxHarnessProbes.SCPlacedFolkProbe = Probe
return Probe
