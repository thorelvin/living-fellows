-- SPDX-License-Identifier: MIT
-- Disposable clone only. API 1.4 add-on bandit camps (0.27.470) on the real
-- map. A test add-on registers on the 1.4 preview as the game loads and
-- defines two camps:
--   live.camp:raiders  placed at the probe's two-storey house about 190 m
--     east of the seed camp (radius 14, building protection), three people
--     by order: Rex Raider (leader, his own pistol), a woman of the game's
--     choosing (watch, a bat as her kit) and a man with no gear (builder).
--     The pistol makes it an armed camp; the third gets LF's camp gear and
--     no gun.
--   live.camp:rovers   random, two men with no gear: LF's day rule.
-- It also defines one conversation, to be refused for camp members.
-- Strange Folk, households, encounters and first meetings are off; bandit
-- camps are on, but LF's own camp roll is held from the first tick and made
-- only by the probe (with the seed save's "rolled today" marks cleared).
--
-- Beyond 100 m (at the camp) the placed camp waits. The forced roll is made
-- in a far town (Rosewood, then Muldraugh, then Riverside), where the seed
-- player has never been: it must make the rovers (an add-on camp first) in a
-- real house LF picks, armed by LF's rule for the day. 40 m from the placed
-- house LF's picker must refuse it as reserved. Released, the placed camp
-- must appear once, in the house, on squares the player cannot see, with
-- names, roles, arms and gear, the house protected, outside LF's camp limit.
-- A patrol (at midday, made due) must keep its points inside the radius and
-- its people near home; the add-on may read a member but not talk to one.
-- The watch is taken prisoner through LF's own prisoner step:
-- person.left captured, then prisoner. The game is saved for
-- -AddonCampResume -SeedSave <the stage clone>: after the reload both camps
-- read the same and neither is made again. With -AddonCampRemoved the
-- resume loads without the add-on: both camps leave unseen (person.left
-- addon_missing, dispersed), the protection is put back, and the ledger
-- keeps both.
local Probe = {}
local CONFIG_FILE = "LivingFellowsHarness/config.ini"
local PROOF = "LF_AddonCampProbeProof"
local PLACED, RANDOM = "live.camp:raiders", "live.camp:rovers"
local HOME = { x = 12093, y = 6729, z = 0 }
local RADIUS = 14
local TOWNS = { { name = "Rosewood", x = 8150, y = 11650 }, { name = "Muldraugh", x = 10650, y = 9700 },
    { name = "Riverside", x = 6450, y = 5350 } }
local GUNS = { "Base.Pistol", "Base.DoubleBarrelShotgun" }
local MELEE = { "Base.Crowbar", "Base.BaseballBat", "Base.HandAxe", "Base.HuntingKnife" }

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
local probeOn = configured("addon_camp_probe") == "true"
local removed = probeOn and configured("addon_camp_removed") == "true"
local addon, registerFailure, definedPlaced, definedRandom, definedTalk
local rollHeld = { allow = false, held = 0, left = {} }
if probeOn then
    local SC = LivingFellows
    if SC and SC.Factions and type(SC.Factions.banditProductionPulse) == "function" then
        local real = SC.Factions.banditProductionPulse
        rollHeld.real = real
        SC.Factions.banditProductionPulse = function(...)
            if not rollHeld.allow then
                rollHeld.held = rollHeld.held + 1
                return false, "probe_holds_the_roll"
            end
            return real(...)
        end
    end
    -- People events from the first tick (a gone add-on's camps may leave in
    -- the first seconds after the load).
    if SC and SC.Lifecycle then
        SC.Lifecycle.on("person.left", "live-camp-probe", function(payload)
            rollHeld.left[#rollHeld.left + 1] = payload
        end)
    end
    if removed then
        registerFailure = "removed"
    elseif SC and SC.ApiHost and SC.API and SC.ApiHost.preview("1.4") then
        local okay, value, reason = pcall(SC.API.addon,
            { id = "live.camp", name = "Live camp probe", version = "1", api = "1.4" })
        addon = okay and value or nil
        registerFailure = okay and reason or value
        if addon then
            definedPlaced = { addon.groups.define({
                name = "raiders", kind = "bandits", label = "The Raider Place",
                members = {
                    { identity = { forename = "Rex", surname = "Raider", gender = "male" },
                        weapon = { type = "Base.Pistol", loaded = true, ammo = 6 } },
                    { identity = { gender = "female" }, kit = { "Base.BaseballBat" } },
                    { identity = { gender = "male" } },
                },
                where = { at = HOME, radius = RADIUS }, protect = "building",
            }) }
            definedRandom = { addon.groups.define({
                name = "rovers", kind = "bandits",
                members = { { identity = { gender = "male" } }, { identity = { gender = "male" } } },
            }) }
            definedTalk = { addon.dialogue.define({ name = "chat", start = "hello", nodes = {
                hello = { text = "Never shown to a camp member.", choices = { { label = "Leave", close = true } } },
            } }) }
        end
    else
        registerFailure = "preview_unavailable"
    end
end

-- Bandit camps on, everything else that brings people off.
local function quietWorld(SC)
    local sandbox = type(SandboxVars) == "table" and SandboxVars.LivingFellows
    for option, key in pairs({ EncountersEnabled = "productionEncounterEnabled", FirstMeetingEnabled = "firstMeetingEnabled",
        HouseholdSpawnsEnabled = "factionEnabled", OddballsEnabled = "oddballsEnabled" }) do
        if sandbox then sandbox[option] = false end
        SC.Config._setForTests(key, false)
    end
    if sandbox then sandbox.BanditCampsEnabled = true end
    SC.Config._setForTests("banditFactionEnabled", true)
end

local function squareAt(x, y, z) return getCell():getGridSquare(x, y, z) end
local function teleport(player, x, y, z) return pcall(function() player:teleportTo(x + 0.5, y + 0.5, z) end) end
local function distance(ax, ay, bx, by) return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2) end

local function metersToBounds(x, y, bounds)
    local dx = math.max(bounds.x1 - x, 0, x - (bounds.x2 + 1))
    local dy = math.max(bounds.y1 - y, 0, y - (bounds.y2 + 1))
    return math.sqrt(dx * dx + dy * dy)
end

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

-- Every group of the add-on's, ended ones too (Factions.list leaves out
-- dispersed groups).
local function allGroupsOf(SC, id)
    local count = 0
    for _, group in pairs(SC.Factions.export().groups or {}) do
        if type(group.addon) == "table" and group.addon.id == id then count = count + 1 end
    end
    return count
end

local function memberActors(SC, group)
    local actors = {}
    for index, member in ipairs(group and group.members or {}) do
        local record = member.actorId and not member.departed and SC.Registry.byId(member.actorId)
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

local function anyOf(counts, kinds)
    local total = 0
    for _, kind in ipairs(kinds) do total = total + (counts[kind] or 0) end
    return total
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
    return "kind=" .. tostring(status.kind) .. " state=" .. tostring(status.state) .. " standing="
        .. tostring(status.standing) .. " members=" .. table.concat(members, ";") .. " home="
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

local function leftFor(reason, source)
    local list = {}
    for _, payload in ipairs(rollHeld.left) do
        if payload.reason == reason and (source == nil or payload.source == source) then list[#list + 1] = payload end
    end
    return list
end

-- LF's day rule for a camp with no gear (SCFactions banditTierForDay).
local function dayTier(day)
    if day < 14 then return "melee" elseif day < 30 then return "mixed" end
    return "armed"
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
        if id == PLACED and message == "placed camp appeared" then s.appeared[#s.appeared + 1] = tostring(detail)
        elseif id == PLACED and message == "placed camp waiting" then s.waits[#s.waits + 1] = tostring(detail) end
        return report(category, id, message, detail, ...)
    end
    s.unwatch = function() Actor.beginSpawn, SC.Diagnostics.report = begin, report end
end

-- Every patrol leg a placed camp member asks for.
local function watchPatrol(SC, s, groupId)
    local Nav = SC.Navigation
    local request = Nav.request
    s.legs = {}
    Nav.request = function(actor, square, mode, intent, ...)
        if type(intent) == "table" and (intent.action == "bandit_patrol" or intent.action == "bandit_patrol_return")
            and square then
            local affiliation = SC.Factions.affiliation(actor)
            if affiliation and affiliation.group and affiliation.group.id == groupId then
                s.legs[#s.legs + 1] = { x = square:getX(), y = square:getY(), action = intent.action }
            end
        end
        return request(actor, square, mode, intent, ...)
    end
    local before = s.unwatch
    s.unwatch = function() Nav.request = request; if before then before() end end
end

local function clearRollMarks(SC)
    local doc = SC.Factions.export()
    if doc.lastBanditCheckDay == nil and doc.lastBanditSpawnDay == nil then return true end
    local copy = SC.StableValue.copyStrict(doc, { maxDepth = 16, maxEntries = 131072 })
    copy.lastBanditCheckDay, copy.lastBanditSpawnDay = nil, nil
    return SC.Factions.restore(copy)
end

function Probe.step(H, current, check, result, setPhase)
    local SC = LivingFellows
    H.addonCamp = H.addonCamp or {}
    local s = H.addonCamp
    local player = H.player
    local function finish()
        if s.unwatch then s.unwatch() end
        if s.ghost ~= nil then player:setGhostMode(s.ghost) end
        if s.god ~= nil then player:setGodMod(s.god) end
    end
    -- Out of sight of zombies and unhurt while it travels (run 1 died to two
    -- zombies in Rosewood with ghost mode alone).
    local function shield()
        s.ghost, s.god = player:isGhostMode(), player:isGodMod()
        player:setGhostMode(true)
        player:setGodMod(true)
    end
    local function fail(what, detail)
        if s.realPulse then SC.PlacedSites.pulse, s.realPulse = s.realPulse, nil end
        finish()
        result("FAIL", "camp_" .. what, tostring(detail))
        setPhase("finish", current)
    end
    local function waited(ms) return current - H.phaseStartedAt >= ms end

    if H.phase == "addon_camp_load" then
        if not s.loadAt then
            quietWorld(SC)
            shield()
            s.loadAt = current
            return
        end
        if current - s.loadAt < 1500 then return end
        if not addon then return fail("addon", "the test add-on did not register: " .. tostring(registerFailure)) end
        check("camp_defined", definedPlaced and definedPlaced[1] == true and definedRandom and definedRandom[1] == true
                and definedTalk and definedTalk[1] == true,
            "raiders=" .. tostring(definedPlaced and definedPlaced[2]) .. " at " .. tostring(definedPlaced and definedPlaced[3])
                .. " rovers=" .. tostring(definedRandom and definedRandom[2]) .. " chat=" .. tostring(definedTalk and definedTalk[2]))
        local placed, random = addon.groups.get("raiders"), addon.groups.get("rovers")
        check("camp_waiting", placed and placed.kind == "bandits" and placed.standing == "hostile"
                and placed.state == "waiting" and placed.home and placed.home.x == HOME.x and #placed.members == 3
                and random and random.kind == "bandits" and random.state == "waiting" and random.home == nil,
            describe(placed) .. " | " .. describe(random))
        local template = SC.AddonGroups.template(PLACED)
        check("camp_arms_bound", template and template.arms and template.arms.tier == "armed"
                and template.arms.firearmKind == "pistol" and SC.AddonGroups.template(RANDOM).arms == nil,
            "placed arms " .. tostring(template and template.arms and template.arms.tier))
        check("camp_roll_held", rollHeld.real ~= nil, "held=" .. rollHeld.held)
        -- A world keeps the sandbox options it was made with: the seed save
        -- has the old limit of one; LF's own default is three.
        check("camp_limit_default", SC.Config._gameplayDefault("banditFactionMaxCamps") == 3,
            "default=" .. tostring(SC.Config._gameplayDefault("banditFactionMaxCamps")) .. " this world="
                .. tostring(SC.Config.get("banditFactionMaxCamps")))
        local doc = SC.Factions.export()
        print("SC_REAL_SANDBOX|NOTE|camp_roll_marks|check_day=" .. tostring(doc.lastBanditCheckDay)
            .. " spawn_day=" .. tostring(doc.lastBanditSpawnDay) .. " held=" .. rollHeld.held
            .. " camps=" .. SC.Factions.count("bandit_camp"))
        local cleared, why = clearRollMarks(SC)
        if not cleared then return fail("roll_marks", "could not clear the roll marks: " .. tostring(why)) end
        setPhase("addon_camp_far", current)
        return
    end

    if H.phase == "addon_camp_far" then
        if not waited(6000) then return end
        local far = distance(player:getX(), player:getY(), HOME.x, HOME.y)
        local status = addon.groups.get("raiders")
        check("camp_far_waits", far > 100 and status.state == "waiting" and #groupsOf(SC, PLACED) == 0
                and SC.PlacedSites.waitingReason(PLACED) == nil,
            describe(status) .. " reason=" .. tostring(SC.PlacedSites.waitingReason(PLACED)) .. " at " .. math.floor(far) .. " m")
        s.realPulse = SC.PlacedSites.pulse
        SC.PlacedSites.pulse = function() end
        s.town = 0
        setPhase("addon_camp_travel", current)
        return
    end

    if H.phase == "addon_camp_travel" then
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
            if squareAt(town.x + 80, town.y, 0) and squareAt(town.x - 80, town.y, 0) then s.townLoaded = current
            elseif current - s.townAt < 45000 then return
            else s.townLoaded = current end
        end
        if current - s.townLoaded < 12000 then return end
        s.townAt = nil
        setPhase("addon_camp_roll", current)
        return
    end

    -- The forced camp roll in a far town: the waiting add-on camp first.
    if H.phase == "addon_camp_roll" then
        if not s.rollStarted then
            s.rollStarted = true
            s.configs = {}
            for key, value in pairs({ banditFactionFirstEligibleDay = 0, banditFactionSpawnCooldownDays = 0,
                banditFactionDailySpawnChancePercent = 100, factionHouseSampleBudget = 400 }) do
                s.configs[key] = SC.Config.get(key)
                SC.Config._setForTests(key, value)
            end
            s.rollCalls, s.rollTries, s.rollWhy = 0, 1, {}
        end
        if s.rollRetryAt then
            if current < s.rollRetryAt then return end
            s.rollRetryAt = nil
        end
        if s.clearBeforeTry then
            s.clearBeforeTry = nil
            local cleared, clearWhy = clearRollMarks(SC)
            if not cleared then return fail("roll_marks", "could not clear the roll marks: " .. tostring(clearWhy)) end
        end
        local made, why, more = rollHeld.real(player)
        s.rollCalls = s.rollCalls + 1
        if not made and more and not waited(90000) then return end
        local town = TOWNS[s.town]
        if not made then
            s.rollWhy[#s.rollWhy + 1] = town.name .. ": " .. tostring(why)
            s.clearBeforeTry = true
            if s.rollTries < 2 then
                s.rollTries, s.rollRetryAt = s.rollTries + 1, current + 10000
                return
            end
            if TOWNS[s.town + 1] then
                s.rollTries = 1
                setPhase("addon_camp_travel", current)
                return
            end
        end
        for key, value in pairs(s.configs) do SC.Config._setForTests(key, value) end
        local group = made and SC.Factions.group(why)
        check("camp_random_made", group ~= nil and group.archetype == "bandit_camp" and type(group.addon) == "table"
                and group.addon.id == RANDOM and #group.members == 2,
            "made=" .. tostring(made) .. " in " .. tostring(TOWNS[s.town].name) .. " after (" .. table.concat(s.rollWhy, "; ")
                .. ") calls=" .. s.rollCalls)
        if not group then return fail("random", "the forced roll made nothing: " .. tostring(why)) end
        s.randomGroup = group.id
        local bandit = group.bandit or {}
        local expected = dayTier(group.createdDay or 0)
        check("camp_random_day_rule", bandit.threatTier == expected
                and (bandit.armed == true) == (bandit.firearmMemberKey == "member-1")
                and (expected ~= "armed" or bandit.armed == true) and (expected ~= "melee" or bandit.armed ~= true),
            "day " .. tostring(group.createdDay) .. " tier=" .. tostring(bandit.threatTier) .. " (rule " .. expected
                .. ") armed=" .. tostring(bandit.armed) .. " gun=" .. tostring(bandit.firearmKind) .. " holder="
                .. tostring(bandit.firearmMemberKey))
        local status = addon.groups.get("rovers")
        check("camp_random_status", status and status.state == "active" and status.standing == "hostile" and status.home
                and status.home.x == group.house.anchor.x and status.home.y == group.house.anchor.y,
            describe(status))
        print("SC_REAL_SANDBOX|NOTE|camp_random_house|id=" .. tostring(group.house.id) .. " name=" .. tostring(group.name)
            .. " far=" .. math.floor(distance(player:getX(), player:getY(), group.house.anchor.x, group.house.anchor.y)))
        setPhase("addon_camp_random_bodies", current)
        return
    end

    if H.phase == "addon_camp_random_bodies" then
        local group = SC.Factions.group(s.randomGroup)
        local actors = memberActors(SC, group)
        if not (actors[1] and actors[2]) and not waited(120000) then return end
        local genders = {}
        for index = 1, 2 do genders[index] = actors[index] and (actors[index]:isFemale() and "female" or "male") or "none" end
        check("camp_random_bodies", actors[1] ~= nil and actors[2] ~= nil and genders[1] == "male" and genders[2] == "male",
            "bodies " .. genders[1] .. "," .. genders[2] .. " after " .. (current - H.phaseStartedAt) .. " ms")
        local lead, second = actors[1] and countItems(actors[1]) or {}, actors[2] and countItems(actors[2]) or {}
        local armed = group.bandit and group.bandit.firearmMemberKey == "member-1"
        check("camp_random_stock_gear", anyOf(lead, MELEE) >= 1 and (lead["Base.WaterBottle"] or 0) >= 1
                and anyOf(second, MELEE) >= 1 and anyOf(second, GUNS) == 0
                and (anyOf(lead, GUNS) == 1) == (armed == true),
            "LF's camp gear, its gun only for the leader of an armed camp: leader " .. itemText(lead) .. " | second "
                .. itemText(second))
        check("camp_random_counts", SC.Factions.count("bandit_camp") >= 1,
            "LF's camps counted: " .. SC.Factions.count("bandit_camp"))
        s.countBefore = SC.Factions.count("bandit_camp")
        teleport(player, HOME.x - 40, HOME.y, 0)
        setPhase("addon_camp_approach", current)
        return
    end

    if H.phase == "addon_camp_approach" then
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
        setPhase("addon_camp_release", current)
        return
    end

    if H.phase == "addon_camp_release" then
        local homeSquare = squareAt(HOME.x, HOME.y, HOME.z)
        local picked, reason = SC.Factions.oddballHouseAt(homeSquare, player, true)
        check("camp_reserved", picked == nil and reason == "house_reserved",
            "LF's picker said " .. tostring(picked and picked.id) .. "/" .. tostring(reason))
        SC.PlacedSites.pulse, s.realPulse = s.realPulse, nil
        watchSpawns(SC, s, player)
        s.releasedAt = current
        setPhase("addon_camp_appear", current)
        return
    end

    if H.phase == "addon_camp_appear" then
        local list = groupsOf(SC, PLACED)
        local group = list[1]
        local actors = memberActors(SC, group)
        if not (actors[1] and actors[2] and actors[3]) then
            if waited(150000) then
                return fail("appear", "not all three after 150 s: " .. describe(addon.groups.get("raiders"))
                    .. " waits=" .. table.concat(s.waits, ";"))
            end
            return
        end
        if not waited(2000) then return end
        s.placedGroup = group.id
        local b = s.house.bounds
        check("camp_appeared", #list == 1 and #s.appeared == 1 and group.archetype == "bandit_camp"
                and group.name == "The Raider Place" and group.members[1].role == "leader"
                and group.members[2].role == "watch" and group.members[3].role == "builder",
            "groups=" .. #list .. " reports=" .. #s.appeared .. " name=" .. tostring(group.name) .. " roles="
                .. tostring(group.members[1].role) .. "," .. tostring(group.members[2].role) .. "," .. tostring(group.members[3].role))
        local mine, outside, seen = 0, {}, {}
        for _, spawn in ipairs(s.spawns) do
            if distance(spawn.x, spawn.y, HOME.x, HOME.y) <= 30 then
                mine = mine + 1
                if spawn.seen then seen[#seen + 1] = spawn.x .. "," .. spawn.y end
                if spawn.x < b.x1 or spawn.x > b.x2 or spawn.y < b.y1 or spawn.y > b.y2 then
                    outside[#outside + 1] = spawn.x .. "," .. spawn.y
                end
            end
        end
        check("camp_unseen", mine == 3 and #seen == 0 and #outside == 0,
            "spawns=" .. mine .. " seen=" .. table.concat(seen, ";") .. " outside=" .. table.concat(outside, ";"))
        check("camp_names", name(actors[1]) == "Rex Raider" and not actors[1]:isFemale() and actors[2]:isFemale()
                and not actors[3]:isFemale(),
            name(actors[1]) .. " / " .. name(actors[2]) .. " / " .. name(actors[3]))
        local bandit = group.bandit or {}
        check("camp_arms", bandit.threatTier == "armed" and bandit.armed == true and bandit.firearmKind == "pistol"
                and bandit.firearmMemberKey == nil,
            "tier=" .. tostring(bandit.threatTier) .. " armed=" .. tostring(bandit.armed) .. " gun="
                .. tostring(bandit.firearmKind) .. " LF gun holder=" .. tostring(bandit.firearmMemberKey))
        local rex, watch, third = countItems(actors[1]), countItems(actors[2]), countItems(actors[3])
        local primary = actors[1]:getPrimaryHandItem()
        check("camp_gear_weapon", (rex["Base.Pistol"] or 0) == 1 and primary ~= nil and primary:getFullType() == "Base.Pistol"
                and (rex["Base.WaterBottle"] or 0) == 0 and anyOf(rex, MELEE) == 0,
            "Rex: " .. itemText(rex) .. " in hand " .. tostring(primary and primary:getFullType()))
        check("camp_gear_kit", (watch["Base.BaseballBat"] or 0) == 1 and (watch["Base.WaterBottle"] or 0) == 0
                and anyOf(watch, GUNS) == 0,
            "watch: " .. itemText(watch))
        check("camp_gear_stock_no_gun", anyOf(third, MELEE) >= 1 and (third["Base.WaterBottle"] or 0) >= 1
                and anyOf(third, GUNS) == 0 and (third["Base.Bullets9mm"] or 0) == 0,
            "third: " .. itemText(third))
        local status = addon.groups.get("raiders")
        check("camp_status_active", status.state == "active" and status.standing == "hostile"
                and status.members[1].person == group.members[1].actorId and status.home.x == group.house.anchor.x,
            describe(status))
        local handle, record = protectionRecord(SC)
        local held, wrong = 0, {}
        if record then held, wrong = protectedObjects(SC, handle, record) end
        check("camp_protected", record ~= nil and record.state == "protected" and held > 0 and #wrong == 0,
            "record=" .. tostring(handle) .. " held=" .. held .. " wrong=" .. table.concat(wrong, "; "))
        check("camp_outside_limit", SC.Factions.count("bandit_camp") == s.countBefore,
            "LF's camps counted " .. s.countBefore .. " -> " .. SC.Factions.count("bandit_camp"))
        check("camp_leash", SC.AddonGroups.leash(group) == RADIUS and SC.AddonGroups.leash(SC.Factions.group(s.randomGroup)) == nil,
            "leash=" .. tostring(SC.AddonGroups.leash(group)))
        -- Reads yes, talk no.
        local watchId = group.members[2].actorId
        local watchRecord = SC.Registry.byId(watchId)
        local person = addon.people.get(watchId)
        local opened, why = addon.dialogue.open(watchId, "chat")
        check("camp_member_read_not_talked", type(person) == "table" and SC.PeopleStrangers.isCampMember(watchRecord) == true
                and not opened and why == "person_unavailable",
            "people.get=" .. type(person) .. " open=" .. tostring(opened) .. "/" .. tostring(why))
        print("SC_REAL_SANDBOX|NOTE|camp_placed|lifecycle=" .. tostring(group.lifecycle) .. " after_ms=" .. (current - s.releasedAt)
            .. " time=" .. tostring(getGameTime():getTimeOfDay()))
        s.watchId = watchId
        setPhase("addon_camp_patrol", current)
        return
    end

    -- A patrol, made due at midday: its points inside the radius, its people near home.
    if H.phase == "addon_camp_patrol" then
        local group = SC.Factions.group(s.placedGroup)
        if not s.patrolAt then
            local hour = getGameTime():getTimeOfDay()
            if hour < 8 or hour > 20 then getGameTime():setTimeOfDay(12) end
            group.bandit = group.bandit or {}
            group.bandit.nextPatrolHour = 0
            watchPatrol(SC, s, group.id)
            s.patrolAt, s.farthest = current, 0
            return
        end
        for _, actor in pairs(memberActors(SC, group)) do
            local meters = distance(actor:getX(), actor:getY(), HOME.x, HOME.y)
            if meters > s.farthest then s.farthest = meters end
        end
        local outs = 0
        for _, leg in ipairs(s.legs) do if leg.action == "bandit_patrol" then outs = outs + 1 end end
        if (outs < 3 or not waited(30000)) and not waited(150000) then return end
        local outside = {}
        for _, leg in ipairs(s.legs) do
            local meters = distance(leg.x, leg.y, HOME.x, HOME.y)
            if meters > RADIUS + 0.75 then outside[#outside + 1] = leg.x .. "," .. leg.y .. "=" .. math.floor(meters) end
        end
        check("camp_patrol_inside", outs > 0 and #outside == 0,
            "legs=" .. #s.legs .. " out=" .. outs .. " outside radius " .. RADIUS .. ": " .. table.concat(outside, "; ")
                .. " patrol member=" .. tostring(group.bandit and group.bandit.patrolMemberKey))
        check("camp_stays_near_home", s.farthest <= RADIUS + 3,
            "farthest member " .. string.format("%.1f", s.farthest) .. " m from home over " .. (current - s.patrolAt) .. " ms")
        setPhase("addon_camp_capture", current)
        return
    end

    -- The watch is taken prisoner through LF's own step (the surrender
    -- itself, its range and the disarm are LF's unchanged rules).
    if H.phase == "addon_camp_capture" then
        local group = SC.Factions.group(s.placedGroup)
        if not s.capturedAt then
            local member = group.members[2]
            member.surrendered = true
            local taken, detail = SC.Factions.takeBanditPrisoner(group.id, member.key,
                { takenHour = getGameTime():getWorldAgeHours() })
            if not taken then return fail("capture", "the prisoner step refused: " .. tostring(detail)) end
            s.capturedAt = current
            return
        end
        local captured = leftFor("captured", "live.camp")
        if #captured < 1 and not waited(30000) then return end
        local record = SC.Registry.byId(s.watchId)
        local status = addon.groups.get("raiders")
        check("camp_capture_left", #captured == 1 and captured[1].id == s.watchId,
            "person.left captured=" .. #captured .. " of " .. #rollHeld.left)
        check("camp_capture_prisoner", status.members[2].state == "prisoner" and status.members[2].person == s.watchId
                and record and record.factionId == nil and SC.PeopleStrangers.isCampMember(record) == false
                and status.state == "active",
            describe(status))
        setPhase("addon_camp_save", current)
        return
    end

    if H.phase == "addon_camp_save" then
        local saved = SC.Runtime.save()
        local proof = ModData.getOrCreate(PROOF)
        local b = s.house.bounds
        proof.placed, proof.random, proof.watch = s.placedGroup, s.randomGroup, s.watchId
        proof.bounds = { x1 = b.x1, y1 = b.y1, x2 = b.x2, y2 = b.y2 }
        local ledger = SC.AddonGroups.export()
        check("camp_ledger", ledger and ledger.created[PLACED] and ledger.created[PLACED].group == s.placedGroup
                and ledger.created[RANDOM] and ledger.created[RANDOM].group == s.randomGroup,
            "ledger " .. tostring(ledger and ledger.created[PLACED] and ledger.created[PLACED].group) .. ","
                .. tostring(ledger and ledger.created[RANDOM] and ledger.created[RANDOM].group))
        finish()
        result(saved and "PASS" or "FAIL", "camp_stage_saved", "saved=" .. tostring(saved))
        setPhase("finish", current)
        return
    end

    if H.phase == "addon_camp_resume" then
        local proof = ModData.get(PROOF)
        if not s.ready then
            if not proof or not waited(4000) then
                if waited(60000) then return fail("resume_proof", "no proof from the stage run") end
                return
            end
            quietWorld(SC)
            shield()
            watchSpawns(SC, s, player)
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
            local gone = placedGroup and placedGroup.lifecycle == "dispersed" and randomGroup
                and randomGroup.lifecycle == "dispersed"
            local missing = #leftFor("addon_missing", "live.camp")
            if (not gone or missing < 4) and current - s.walkedAt < 120000 then return end
            local actors = memberActors(SC, placedGroup)
            local ledger = SC.AddonGroups.export()
            check("camp_removed_leaves", gone and not actors[1] and not actors[3],
                "placed=" .. tostring(placedGroup and placedGroup.lifecycle) .. " random="
                    .. tostring(randomGroup and randomGroup.lifecycle) .. " after " .. (current - s.walkedAt) .. " ms")
            check("camp_removed_person_left", missing == 4,
                "person.left addon_missing=" .. missing .. " of " .. #rollHeld.left .. " (2 placed, 2 random)")
            local handle, record = protectionRecord(SC)
            local left = markersLeft(SC, s.recordBefore)
            check("camp_removed_unprotected", (record == nil or record.state ~= "protected") and #left == 0,
                "record=" .. tostring(handle) .. " state=" .. tostring(record and record.state) .. " left=" .. table.concat(left, "; "))
            check("camp_removed_ledger_kept", ledger and ledger.created[PLACED] and ledger.created[RANDOM],
                "ledger kept placed=" .. tostring(ledger and ledger.created[PLACED] ~= nil))
            check("camp_removed_nothing_new", #s.appeared == 0 and allGroupsOf(SC, PLACED) == 1
                    and allGroupsOf(SC, RANDOM) == 1,
                "reports=" .. #s.appeared .. " groups=" .. allGroupsOf(SC, PLACED) .. "," .. allGroupsOf(SC, RANDOM))
            local prisoner = SC.Registry.byId(proof.watch)
            print("SC_REAL_SANDBOX|NOTE|camp_removed_prisoner|present=" .. tostring(prisoner ~= nil) .. " held="
                .. tostring(prisoner and SC.BanditCaptivity.isPrisoner(prisoner.formerBandit)))
            local saved = SC.Runtime.save()
            finish()
            result(saved and "PASS" or "FAIL", "camp_removed_saved", "saved=" .. tostring(saved))
            setPhase("finish", current)
            return
        end
        if not addon then return fail("addon", "the test add-on did not register: " .. tostring(registerFailure)) end
        if current - s.walkedAt < 20000 then return end
        local status, random = addon.groups.get("raiders"), addon.groups.get("rovers")
        check("camp_resume_same", placedGroup and placedGroup.addon and placedGroup.addon.id == PLACED
                and placedGroup.name == "The Raider Place" and status and status.state == "active"
                and randomGroup and randomGroup.addon and randomGroup.addon.id == RANDOM
                and random and random.state == "active",
            describe(status) .. " | " .. describe(random))
        check("camp_resume_once", #groupsOf(SC, PLACED) == 1 and #groupsOf(SC, RANDOM) == 1 and #s.appeared == 0,
            "groups " .. #groupsOf(SC, PLACED) .. "," .. #groupsOf(SC, RANDOM) .. " reports=" .. #s.appeared)
        local actors = memberActors(SC, placedGroup)
        check("camp_resume_people", actors[1] and name(actors[1]) == "Rex Raider" and status.members[2].state == "prisoner"
                and status.members[2].person == proof.watch,
            name(actors[1]) .. " / watch " .. tostring(status.members[2].state))
        check("camp_resume_leash", SC.AddonGroups.leash(placedGroup) == RADIUS, "leash=" .. tostring(SC.AddonGroups.leash(placedGroup)))
        local saved = SC.Runtime.save()
        finish()
        result(saved and "PASS" or "FAIL", "camp_resume_saved", "saved=" .. tostring(saved))
        setPhase("finish", current)
        return
    end
end

SCRealSandboxHarnessProbes = SCRealSandboxHarnessProbes or {}
SCRealSandboxHarnessProbes.SCAddonCampProbe = Probe
return Probe
