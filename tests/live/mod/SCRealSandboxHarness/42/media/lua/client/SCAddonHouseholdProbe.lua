-- SPDX-License-Identifier: MIT
-- Disposable clone only. API 1.4 add-on households (0.27.469) on the real
-- map. A test add-on registers on the 1.4 preview as the game loads and
-- defines two households:
--   live.house:testers  placed at the probe's two-storey house about 190 m
--     east of the seed camp (radius 12, building protection), three people
--     by order: Ida Tester (leader, her own pistol), a watchman of the
--     game's choosing (watch, a bat as his kit) and Hank Tester (builder,
--     a kit of a hammer, three planks and six nails). Only Hank can
--     barricade: a kit replaces LF's gear.
--   live.house:drifters random, two men.
-- Strange Folk, bandits, encounters and first meetings are off; households
-- are on, but LF's own daily roll is held from the first tick and made only
-- by the probe (with the seed save's "rolled today" mark cleared once).
--
-- Beyond 100 m (at the camp) the placed household waits. LF makes
-- households only in houses the player has never seen, and the seed player
-- has seen West Point, so the forced roll is made in a far town (Rosewood,
-- then Muldraugh, then Riverside): it must make the drifters (an add-on
-- household first) in a real house LF picks, their bodies men. 40 m from
-- the placed house LF's picker must refuse it as reserved. Released, the
-- placed household must appear once, in the house,
-- on squares the player cannot see, with names, roles and the add-on's gear,
-- the house protected; Hank must barricade with his own planks. The game is
-- saved for -AddonHouseholdResume -SeedSave <the stage clone>: after the
-- reload both households read the same and neither is made again. With
-- -AddonHouseholdRemoved the resume loads without the add-on: both
-- households leave unseen (person.left addon_missing), the protection is put
-- back, and the ledger keeps both for a return.
local Probe = {}
local CONFIG_FILE = "LivingFellowsHarness/config.ini"
local PROOF = "LF_AddonHouseholdProbeProof"
local PLACED, RANDOM = "live.house:testers", "live.house:drifters"
local HOME = { x = 12093, y = 6729, z = 0 }
local RADIUS = 12
-- LF makes households only in houses the player has never seen, and the seed
-- player has seen West Point: the forced roll is made in towns far away.
local TOWNS = { { name = "Rosewood", x = 8150, y = 11650 }, { name = "Muldraugh", x = 10650, y = 9700 },
    { name = "Riverside", x = 6450, y = 5350 } }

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
local probeOn = configured("addon_household_probe") == "true"
local removed = probeOn and configured("addon_household_removed") == "true"
local addon, registerFailure, definedPlaced, definedRandom
local rollHeld = { allow = false, held = 0 }
if probeOn then
    local SC = LivingFellows
    -- LF's own daily roll waits for the probe from the first tick.
    if SC and SC.Factions and type(SC.Factions.productionPulse) == "function" then
        local real = SC.Factions.productionPulse
        rollHeld.real = real
        SC.Factions.productionPulse = function(...)
            if not rollHeld.allow then
                rollHeld.held = rollHeld.held + 1
                return false, "probe_holds_the_roll"
            end
            return real(...)
        end
    end
    if removed then
        registerFailure = "removed"
        -- A gone add-on's households may leave in the first seconds after
        -- the load (their people are out of sight): listen from the start.
        rollHeld.left = {}
        if SC and SC.Lifecycle then
            SC.Lifecycle.on("person.left", "live-household-probe", function(payload)
                rollHeld.left[#rollHeld.left + 1] = payload
            end)
        end
    elseif SC and SC.ApiHost and SC.API and SC.ApiHost.preview("1.4") then
        local okay, value, reason = pcall(SC.API.addon,
            { id = "live.house", name = "Live household probe", version = "1", api = "1.4" })
        addon = okay and value or nil
        registerFailure = okay and reason or value
        if addon then
            definedPlaced = { addon.groups.define({
                name = "testers", kind = "household", label = "The Tester Place",
                members = {
                    { identity = { forename = "Ida", surname = "Tester", gender = "female" },
                        weapon = { type = "Base.Pistol", loaded = true, ammo = 6 } },
                    { identity = { gender = "male" }, kit = { "Base.BaseballBat" } },
                    { identity = { forename = "Hank", surname = "Tester", gender = "male", background = "carpenter" },
                        kit = { "Base.Hammer", "Base.Plank", "Base.Plank", "Base.Plank",
                            "Base.Nails", "Base.Nails", "Base.Nails", "Base.Nails", "Base.Nails", "Base.Nails" },
                        skills = { Woodwork = 3 } },
                },
                where = { at = HOME, radius = RADIUS }, protect = "building",
            }) }
            definedRandom = { addon.groups.define({
                name = "drifters", kind = "household",
                members = { { identity = { gender = "male" } }, { identity = { gender = "male" } } },
            }) }
        end
    else
        registerFailure = "preview_unavailable"
    end
end

-- Households on, everything else that brings people off.
local function quietWorld(SC)
    local sandbox = type(SandboxVars) == "table" and SandboxVars.LivingFellows
    for option, key in pairs({ EncountersEnabled = "productionEncounterEnabled", FirstMeetingEnabled = "firstMeetingEnabled",
        BanditCampsEnabled = "banditFactionEnabled", OddballsEnabled = "oddballsEnabled" }) do
        if sandbox then sandbox[option] = false end
        SC.Config._setForTests(key, false)
    end
    if sandbox then sandbox.HouseholdSpawnsEnabled = true end
    SC.Config._setForTests("factionEnabled", true)
end

local function squareAt(x, y, z) return getCell():getGridSquare(x, y, z) end
local function teleport(player, x, y, z) return pcall(function() player:teleportTo(x + 0.5, y + 0.5, z) end) end
local function distance(ax, ay, bx, by) return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2) end

local function metersToBounds(x, y, bounds)
    local dx = math.max(bounds.x1 - x, 0, x - (bounds.x2 + 1))
    local dy = math.max(bounds.y1 - y, 0, y - (bounds.y2 + 1))
    return math.sqrt(dx * dx + dy * dy)
end

-- A free outdoor square nearest..farthest m from the building.
local function spotNear(bounds, nearest, farthest)
    for x = bounds.x1 - farthest, bounds.x2 + farthest do
        for y = bounds.y1 - farthest, bounds.y2 + farthest do
            local meters = metersToBounds(x, y, bounds)
            if meters >= nearest and meters <= farthest then
                local square = squareAt(x, y, 0)
                if square and square:isFree(false) and square:getBuilding() == nil then return square end
            end
        end
    end
end

local function groupsOf(SC, id)
    local list = {}
    for _, group in ipairs(SC.Factions.list(false)) do
        if type(group.addon) == "table" and group.addon.id == id then list[#list + 1] = group end
    end
    return list
end

local function memberActors(SC, group)
    local actors = {}
    for index, member in ipairs(group and group.members or {}) do
        local record = member.actorId and SC.Registry.byId(member.actorId)
        actors[index] = record and record.actor or nil
    end
    return actors
end

local function countItems(actor)
    local counts = {}
    local inventory = actor and actor:getInventory()
    local items = inventory and inventory:getItems()
    for index = 0, (items and items:size() or 0) - 1 do
        local kind = items:get(index):getFullType()
        counts[kind] = (counts[kind] or 0) + 1
    end
    return counts
end

local function itemText(counts)
    local parts = {}
    for kind, count in pairs(counts) do parts[#parts + 1] = kind .. "x" .. count end
    table.sort(parts)
    return table.concat(parts, ",")
end

local function describe(status)
    if type(status) ~= "table" then return tostring(status) end
    local members = {}
    for _, member in ipairs(status.members or {}) do
        members[#members + 1] = tostring(member.state) .. (member.person and ("/" .. member.person) or "")
    end
    local home = status.home
    return "state=" .. tostring(status.state) .. " members=" .. table.concat(members, ";") .. " home="
        .. (home and (home.x .. "," .. home.y .. "," .. home.z) or "nil")
end

local function protectionRecord(SC)
    local saved = SC.PlaceProtection.export()
    for handle, record in pairs(saved and saved.records or {}) do
        if record.folk == PLACED then return handle, record end
    end
end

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
    for _, locator in ipairs(record and record.objects or {}) do
        local object = DP.objectAt(locator)
        if object and DP.markerOf(object) then left[#left + 1] = locator.x .. "," .. locator.y end
    end
    return left
end

local function name(actor)
    local descriptor = actor and actor:getDescriptor()
    return descriptor and (tostring(descriptor:getForename()) .. " " .. tostring(descriptor:getSurname())) or "?"
end

-- Every body LF asks the game for, with whether the player could see its square.
local function watchSpawns(SC, s, player)
    local Actor, report = SC.Actor, SC.Diagnostics.report
    local begin = Actor.beginSpawn
    s.spawns, s.appeared, s.waits = {}, {}, {}
    Actor.beginSpawn = function(square, profile, ...)
        if square then
            s.spawns[#s.spawns + 1] = { x = square:getX(), y = square:getY(), z = square:getZ(),
                seen = SC.GameplayUtil.canSee(player, square) == true }
        end
        return begin(square, profile, ...)
    end
    SC.Diagnostics.report = function(category, id, message, detail, ...)
        if id == PLACED and message == "placed household appeared" then s.appeared[#s.appeared + 1] = tostring(detail)
        elseif id == PLACED and message == "placed household waiting" then s.waits[#s.waits + 1] = tostring(detail) end
        return report(category, id, message, detail, ...)
    end
    s.unwatch = function() Actor.beginSpawn, SC.Diagnostics.report = begin, report end
end

-- Every native action a member is asked to start, by actor.
local function watchMoves(SC, s)
    local U = SC.GameplayUtil
    local move = U.move
    s.moves = {}
    U.move = function(actor, mode, intent, ...)
        if type(intent) == "table" and (intent.action == "barricade" or intent.action == "remove_barricade") then
            local id = SC.Registry.idOf(actor)
            s.moves[#s.moves + 1] = { id = id, action = intent.action }
        end
        return move(actor, mode, intent, ...)
    end
    local before = s.unwatch
    s.unwatch = function() U.move = move; if before then before() end end
end

-- Today's roll marks cleared from LF's own record (the seed save, or a try
-- before, may have made today's roll).
local function clearRollMarks(SC)
    local doc = SC.Factions.export()
    if doc.lastProductionCheckDay == nil and doc.lastWorldSpawnDay == nil then return true end
    local copy = SC.StableValue.copyStrict(doc, { maxDepth = 16, maxEntries = 131072 })
    copy.lastProductionCheckDay, copy.lastWorldSpawnDay = nil, nil
    return SC.Factions.restore(copy)
end

function Probe.step(H, current, check, result, setPhase)
    local SC = LivingFellows
    H.addonHousehold = H.addonHousehold or {}
    local s = H.addonHousehold
    local player = H.player
    local function finish()
        if s.unwatch then s.unwatch() end
        if s.ghost ~= nil then player:setGhostMode(s.ghost) end
    end
    local function fail(what, detail)
        if s.realPulse then SC.PlacedSites.pulse, s.realPulse = s.realPulse, nil end
        finish()
        result("FAIL", "household_" .. what, tostring(detail))
        setPhase("finish", current)
    end
    local function waited(ms) return current - H.phaseStartedAt >= ms end

    if H.phase == "addon_hh_load" then
        if not s.loadAt then
            quietWorld(SC)
            s.ghost = player:isGhostMode()
            player:setGhostMode(true)
            s.loadAt = current
            return
        end
        if current - s.loadAt < 1500 then return end
        if not addon then return fail("addon", "the test add-on did not register: " .. tostring(registerFailure)) end
        check("household_defined", definedPlaced and definedPlaced[1] == true and definedRandom and definedRandom[1] == true,
            "testers=" .. tostring(definedPlaced and definedPlaced[2]) .. " at " .. tostring(definedPlaced and definedPlaced[3])
                .. " drifters=" .. tostring(definedRandom and definedRandom[2]))
        local placed, random = addon.groups.get("testers"), addon.groups.get("drifters")
        check("household_waiting", placed and placed.state == "waiting" and placed.home and placed.home.x == HOME.x
                and #placed.members == 3 and random and random.state == "waiting" and random.home == nil,
            describe(placed) .. " | " .. describe(random))
        check("household_roll_held", rollHeld.real ~= nil, "held=" .. rollHeld.held)
        -- The seed save may have made today's roll: clear its marks once.
        local doc = SC.Factions.export()
        print("SC_REAL_SANDBOX|NOTE|household_roll_marks|check_day=" .. tostring(doc.lastProductionCheckDay)
            .. " spawn_day=" .. tostring(doc.lastWorldSpawnDay) .. " held=" .. rollHeld.held)
        local cleared, why = clearRollMarks(SC)
        if not cleared then return fail("roll_marks", "could not clear the roll marks: " .. tostring(why)) end
        print("SC_REAL_SANDBOX|NOTE|household_start|player=" .. math.floor(player:getX()) .. "," .. math.floor(player:getY())
            .. " home_far=" .. math.floor(distance(player:getX(), player:getY(), HOME.x, HOME.y)))
        setPhase("addon_hh_far", current)
        return
    end

    -- The forced daily roll in a far town: the waiting add-on household
    -- first, in a real house LF picks (one the player has never seen).
    if H.phase == "addon_hh_roll" then
        if not s.rollStarted then
            s.rollStarted = true
            s.configs = {}
            for key, value in pairs({ factionFirstEligibleDay = 0, factionSpawnCooldownDays = 0,
                factionDailySpawnChancePercent = 100, factionMaxHouseholds = 12, factionHouseSampleBudget = 400 }) do
                s.configs[key] = SC.Config.get(key)
                SC.Config._setForTests(key, value)
            end
            s.rollCalls, s.rollTries, s.rollWhy = 0, 1, {}
        end
        if s.rollRetryAt then
            if current < s.rollRetryAt then return end
            s.rollRetryAt = nil
        end
        -- Once a try, before its first call (never while a search is pending).
        if s.clearBeforeTry then
            s.clearBeforeTry = nil
            local cleared, clearWhy = clearRollMarks(SC)
            if not cleared then return fail("roll_marks", "could not clear the roll marks: " .. tostring(clearWhy)) end
        end
        local made, why, more = rollHeld.real(player)
        s.rollCalls = s.rollCalls + 1
        if not made and more and not waited(90000) then return end
        local town = TOWNS[s.town]
        -- The ring 35 to 90 m out loads over a few seconds: one more try
        -- 10 s later, then the next town.
        if not made then
            s.rollWhy[#s.rollWhy + 1] = town.name .. ": " .. tostring(why)
            s.clearBeforeTry = true
            if s.rollTries < 2 then
                s.rollTries, s.rollRetryAt = s.rollTries + 1, current + 10000
                return
            end
            if TOWNS[s.town + 1] then
                s.rollTries = 1
                setPhase("addon_hh_travel", current)
                return
            end
        end
        for key, value in pairs(s.configs) do SC.Config._setForTests(key, value) end
        local group = made and SC.Factions.group(why)
        check("household_random_made", group ~= nil and type(group.addon) == "table" and group.addon.id == RANDOM
                and #group.members == 2,
            "made=" .. tostring(made) .. " in " .. tostring(TOWNS[s.town].name) .. " after (" .. table.concat(s.rollWhy, "; ")
                .. ") calls=" .. s.rollCalls)
        if not group then return fail("random", "the forced roll made nothing: " .. tostring(why)) end
        s.randomGroup = group.id
        s.randomBounds = group.house and group.house.bounds
        local status = addon.groups.get("drifters")
        check("household_random_status", status and status.state == "active" and status.home
                and status.home.x == group.house.anchor.x and status.home.y == group.house.anchor.y,
            describe(status))
        local b = group.house.bounds
        check("household_random_not_reserved", not (HOME.x >= b.x1 and HOME.x <= b.x2 and HOME.y >= b.y1 and HOME.y <= b.y2),
            "the roll used the placed household's house " .. tostring(group.house.id))
        print("SC_REAL_SANDBOX|NOTE|household_random_house|id=" .. tostring(group.house.id) .. " name=" .. tostring(group.name)
            .. " far=" .. math.floor(distance(player:getX(), player:getY(), group.house.anchor.x, group.house.anchor.y)))
        setPhase("addon_hh_random_bodies", current)
        return
    end

    if H.phase == "addon_hh_random_bodies" then
        local group = SC.Factions.group(s.randomGroup)
        local actors = memberActors(SC, group)
        if not (actors[1] and actors[2]) and not waited(120000) then return end
        local genders = {}
        for index = 1, 2 do genders[index] = actors[index] and (actors[index]:isFemale() and "female" or "male") or "none" end
        check("household_random_bodies", actors[1] ~= nil and actors[2] ~= nil and genders[1] == "male" and genders[2] == "male",
            "bodies " .. genders[1] .. "," .. genders[2] .. " after " .. (current - H.phaseStartedAt) .. " ms")
        local gear = actors[1] and countItems(actors[1]) or {}
        -- LF's role gear: a hammer, planks and nails (one and two when the
        -- household is short of materials) and the role's weapon.
        local roleWeapon = (gear["Base.KitchenKnife"] or 0) + (gear["Base.BaseballBat"] or 0) + (gear["Base.HandAxe"] or 0)
        check("household_random_stock_gear", (gear["Base.Hammer"] or 0) >= 1 and (gear["Base.Plank"] or 0) >= 1
                and (gear["Base.Nails"] or 0) >= 2 and roleWeapon >= 1,
            "a member without kit or weapon gets LF's gear: " .. itemText(gear))
        teleport(player, HOME.x - 40, HOME.y, 0)
        setPhase("addon_hh_approach", current)
        return
    end

    if H.phase == "addon_hh_release" then
        local homeSquare = squareAt(HOME.x, HOME.y, HOME.z)
        local picked, reason = SC.Factions.oddballHouseAt(homeSquare, player, true)
        check("household_reserved", picked == nil and reason == "house_reserved",
            "LF's picker said " .. tostring(picked and picked.id) .. "/" .. tostring(reason))
        SC.PlacedSites.pulse, s.realPulse = s.realPulse, nil
        watchSpawns(SC, s, player)
        s.releasedAt = current
        setPhase("addon_hh_appear", current)
        return
    end

    -- Beyond 100 m (at the camp) the placed household waits.
    if H.phase == "addon_hh_far" then
        if not waited(6000) then return end
        local far = distance(player:getX(), player:getY(), HOME.x, HOME.y)
        local status = addon.groups.get("testers")
        check("household_far_waits", far > 100 and status.state == "waiting" and #groupsOf(SC, PLACED) == 0
                and SC.PlacedSites.waitingReason(PLACED) == nil,
            describe(status) .. " reason=" .. tostring(SC.PlacedSites.waitingReason(PLACED)) .. " at " .. math.floor(far) .. " m")
        s.realPulse = SC.PlacedSites.pulse
        SC.PlacedSites.pulse = function() end
        s.town = 0
        setPhase("addon_hh_travel", current)
        return
    end

    -- To the next town, until its squares 60 m out are loaded and 12 s more.
    if H.phase == "addon_hh_travel" then
        if not s.townAt then
            s.town = s.town + 1
            local town = TOWNS[s.town]
            if not town then return fail("random", "no town gave a house: " .. table.concat(s.rollWhy or {}, "; ")) end
            teleport(player, town.x, town.y, 0)
            s.townAt, s.townLoaded = current, nil
            return
        end
        local town = TOWNS[s.town]
        if not s.townLoaded then
            if squareAt(town.x + 60, town.y, 0) and squareAt(town.x - 60, town.y, 0) then s.townLoaded = current
            elseif current - s.townAt < 45000 then return
            else s.townLoaded = current end
        end
        if current - s.townLoaded < 12000 then return end
        s.townAt = nil
        setPhase("addon_hh_roll", current)
        return
    end

    if H.phase == "addon_hh_approach" then
        local homeSquare = squareAt(HOME.x, HOME.y, HOME.z)
        local house, why = homeSquare and SC.Factions.placedHouseholdAt(homeSquare, HOME)
        if not house then
            if waited(30000) then return fail("house", "home house not ready: " .. tostring(why)) end
            return
        end
        if not s.settled then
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
        setPhase("addon_hh_release", current)
        return
    end

    -- Released: one household, in the house, out of sight, the add-on's people.
    if H.phase == "addon_hh_appear" then
        local list = groupsOf(SC, PLACED)
        local group = list[1]
        local actors = memberActors(SC, group)
        if not (actors[1] and actors[2] and actors[3]) then
            if waited(150000) then
                return fail("appear", "not all three after 150 s: " .. describe(addon.groups.get("testers"))
                    .. " waits=" .. table.concat(s.waits, ";"))
            end
            return
        end
        if not waited(2000) then return end
        s.placedGroup = group.id
        local b = s.house.bounds
        check("household_appeared", #list == 1 and #s.appeared == 1 and group.name == "The Tester Place"
                and group.members[1].role == "leader" and group.members[2].role == "watch" and group.members[3].role == "builder",
            "groups=" .. #list .. " reports=" .. #s.appeared .. " name=" .. tostring(group.name) .. " roles="
                .. tostring(group.members[1].role) .. "," .. tostring(group.members[2].role) .. "," .. tostring(group.members[3].role))
        local mine, outside, seen = 0, {}, {}
        -- Nothing else appears in the quiet world: every body asked for
        -- within 30 m of the home is the household's.
        for _, spawn in ipairs(s.spawns) do
            if distance(spawn.x, spawn.y, HOME.x, HOME.y) <= 30 then
                mine = mine + 1
                if spawn.seen then seen[#seen + 1] = spawn.x .. "," .. spawn.y end
                if spawn.x < b.x1 or spawn.x > b.x2 or spawn.y < b.y1 or spawn.y > b.y2 then
                    outside[#outside + 1] = spawn.x .. "," .. spawn.y
                end
            end
        end
        check("household_unseen", mine == 3 and #seen == 0 and #outside == 0,
            "spawns=" .. mine .. " seen=" .. table.concat(seen, ";") .. " outside=" .. table.concat(outside, ";"))
        check("household_names", name(actors[1]) == "Ida Tester" and actors[1]:isFemale()
                and name(actors[3]) == "Hank Tester" and not actors[3]:isFemale() and not actors[2]:isFemale(),
            name(actors[1]) .. " / " .. name(actors[2]) .. " / " .. name(actors[3]))
        local ida, watchman, hank = countItems(actors[1]), countItems(actors[2]), countItems(actors[3])
        local primary = actors[1]:getPrimaryHandItem()
        check("household_gear_weapon", (ida["Base.Pistol"] or 0) == 1 and primary ~= nil
                and primary:getFullType() == "Base.Pistol" and (ida["Base.Hammer"] or 0) == 0
                and (ida["Base.KitchenKnife"] or 0) == 0 and (ida["Base.Plank"] or 0) == 0,
            "Ida: " .. itemText(ida) .. " in hand " .. tostring(primary and primary:getFullType()))
        check("household_gear_kit", (watchman["Base.BaseballBat"] or 0) == 1 and (watchman["Base.Hammer"] or 0) == 0
                and (watchman["Base.Plank"] or 0) == 0,
            "watchman: " .. itemText(watchman))
        check("household_gear_builder", (hank["Base.Hammer"] or 0) == 1 and (hank["Base.Plank"] or 0) == 3
                and (hank["Base.Nails"] or 0) == 6 and (hank["Base.HandAxe"] or 0) == 0,
            "Hank: " .. itemText(hank))
        s.hankId, s.hankPlanks = group.members[3].actorId, hank["Base.Plank"] or 0
        local status = addon.groups.get("testers")
        check("household_status_active", status.state == "active" and status.members[1].person == group.members[1].actorId
                and status.members[3].state == "active" and status.home.x == group.house.anchor.x,
            describe(status))
        local handle, record = protectionRecord(SC)
        local held, wrong = 0, {}
        if record then held, wrong = protectedObjects(SC, handle, record) end
        check("household_protected", record ~= nil and record.state == "protected" and held > 0 and #wrong == 0,
            "record=" .. tostring(handle) .. " held=" .. held .. " wrong=" .. table.concat(wrong, "; "))
        print("SC_REAL_SANDBOX|NOTE|household_placed|lifecycle=" .. tostring(group.lifecycle) .. " jobs=" .. #(group.jobs or {})
            .. " after_ms=" .. (current - s.releasedAt))
        watchMoves(SC, s)
        setPhase("addon_hh_barricade", current)
        return
    end

    -- Only Hank has tools: any plank on the house is his, from his own kit.
    if H.phase == "addon_hh_barricade" then
        local group = SC.Factions.group(s.placedGroup)
        local hankRecord = s.hankId and SC.Registry.byId(s.hankId)
        local planks = hankRecord and countItems(hankRecord.actor)["Base.Plank"] or 0
        local progressed = 0
        for _, job in ipairs(group and group.jobs or {}) do
            if (job.attempts or 0) > 0 then progressed = progressed + 1 end
        end
        if not (planks < s.hankPlanks and progressed > 0) and not waited(240000) then return end
        local byHank, byOthers = 0, 0
        for _, move in ipairs(s.moves) do
            if move.action == "barricade" then
                if move.id == s.hankId then byHank = byHank + 1 else byOthers = byOthers + 1 end
            end
        end
        check("household_barricades_with_kit", planks < s.hankPlanks and progressed > 0 and byHank > 0,
            "Hank's planks " .. s.hankPlanks .. " -> " .. planks .. ", jobs with progress " .. progressed
                .. ", barricade starts by Hank " .. byHank .. ", by the others " .. byOthers .. " after "
                .. (current - H.phaseStartedAt) .. " ms, lifecycle " .. tostring(group and group.lifecycle))
        setPhase("addon_hh_save", current)
        return
    end

    if H.phase == "addon_hh_save" then
        local saved = SC.Runtime.save()
        local proof = ModData.getOrCreate(PROOF)
        local b = s.house.bounds
        proof.placed, proof.random = s.placedGroup, s.randomGroup
        proof.bounds = { x1 = b.x1, y1 = b.y1, x2 = b.x2, y2 = b.y2 }
        local ledger = SC.AddonGroups.export()
        check("household_ledger", ledger and ledger.created[PLACED] and ledger.created[PLACED].group == s.placedGroup
                and ledger.created[RANDOM] and ledger.created[RANDOM].group == s.randomGroup,
            "ledger " .. tostring(ledger and ledger.created[PLACED] and ledger.created[PLACED].group) .. ","
                .. tostring(ledger and ledger.created[RANDOM] and ledger.created[RANDOM].group))
        finish()
        result(saved and "PASS" or "FAIL", "household_stage_saved", "saved=" .. tostring(saved))
        setPhase("finish", current)
        return
    end

    -- Reload of the stage clone.
    if H.phase == "addon_hh_resume" then
        local proof = ModData.get(PROOF)
        if not s.ready then
            if not proof or not waited(4000) then
                if waited(60000) then return fail("resume_proof", "no proof from the stage run") end
                return
            end
            quietWorld(SC)
            s.ghost = player:isGhostMode()
            player:setGhostMode(true)
            watchSpawns(SC, s, player)
            s.left = rollHeld.left or {}
            s.recordBefore = select(2, protectionRecord(SC))
            local spot = spotNear(proof.bounds, 30, 40)
            if not spot then
                teleport(player, proof.bounds.x1 - 36, proof.bounds.y1, 0)
                if not waited(20000) then return end
                return fail("resume_spot", "no free square 30 to 40 m from the house")
            end
            teleport(player, spot:getX(), spot:getY(), 0)
            s.ready, s.walkedAt = true, current
            return
        end
        local placedGroup, randomGroup = SC.Factions.group(proof.placed), SC.Factions.group(proof.random)
        if removed then
            local gone = placedGroup and placedGroup.lifecycle == "destroyed" and randomGroup
                and randomGroup.lifecycle == "destroyed"
            -- People events go out on the next people pulse (about a second
            -- after the household leaves): wait for all five, or time out.
            local fromAddon = 0
            for _, payload in ipairs(s.left) do
                if payload.source == "live.house" and payload.reason == "addon_missing" then fromAddon = fromAddon + 1 end
            end
            if (not gone or fromAddon < 5) and current - s.walkedAt < 120000 then return end
            local actors = memberActors(SC, placedGroup)
            local ledger = SC.AddonGroups.export()
            check("household_removed_leaves", gone and not actors[1] and not actors[2] and not actors[3],
                "placed=" .. tostring(placedGroup and placedGroup.lifecycle) .. " random="
                    .. tostring(randomGroup and randomGroup.lifecycle) .. " after " .. (current - s.walkedAt) .. " ms")
            check("household_removed_person_left", fromAddon == 5,
                "person.left addon_missing=" .. fromAddon .. " of " .. #s.left .. " (3 placed, 2 random)")
            local handle, record = protectionRecord(SC)
            local left = markersLeft(SC, s.recordBefore)
            check("household_removed_unprotected", (record == nil or record.state ~= "protected") and #left == 0,
                "record=" .. tostring(handle) .. " state=" .. tostring(record and record.state) .. " left=" .. table.concat(left, "; "))
            check("household_removed_ledger_kept", ledger and ledger.created[PLACED] and ledger.created[RANDOM],
                "ledger kept placed=" .. tostring(ledger and ledger.created[PLACED] ~= nil))
            check("household_removed_nothing_new", #s.appeared == 0 and #groupsOf(SC, PLACED) == 1,
                "reports=" .. #s.appeared .. " groups=" .. #groupsOf(SC, PLACED))
            local saved = SC.Runtime.save()
            finish()
            result(saved and "PASS" or "FAIL", "household_removed_saved", "saved=" .. tostring(saved))
            setPhase("finish", current)
            return
        end
        if not addon then return fail("addon", "the test add-on did not register: " .. tostring(registerFailure)) end
        if current - s.walkedAt < 20000 then return end
        local status, random = addon.groups.get("testers"), addon.groups.get("drifters")
        check("household_resume_same", placedGroup and placedGroup.addon and placedGroup.addon.id == PLACED
                and placedGroup.name == "The Tester Place" and status and status.state == "active"
                and randomGroup and randomGroup.addon and randomGroup.addon.id == RANDOM
                and random and random.state == "active",
            describe(status) .. " | " .. describe(random))
        check("household_resume_once", #groupsOf(SC, PLACED) == 1 and #groupsOf(SC, RANDOM) == 1 and #s.appeared == 0,
            "groups " .. #groupsOf(SC, PLACED) .. "," .. #groupsOf(SC, RANDOM) .. " reports=" .. #s.appeared)
        local actors = memberActors(SC, placedGroup)
        check("household_resume_people", actors[1] and name(actors[1]) == "Ida Tester" and actors[3]
                and name(actors[3]) == "Hank Tester",
            name(actors[1]) .. " / " .. name(actors[3]))
        local saved = SC.Runtime.save()
        finish()
        result(saved and "PASS" or "FAIL", "household_resume_saved", "saved=" .. tostring(saved))
        setPhase("finish", current)
        return
    end
end

SCRealSandboxHarnessProbes = SCRealSandboxHarnessProbes or {}
SCRealSandboxHarnessProbes.SCAddonHouseholdProbe = Probe
return Probe
