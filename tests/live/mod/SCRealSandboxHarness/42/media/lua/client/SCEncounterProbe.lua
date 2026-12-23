-- SPDX-License-Identifier: MIT
-- Disposable clone only. API 1.4 encounter helpers (0.27.463) in the real
-- game. When the run's config asks for this probe, a test add-on registers
-- on the 1.4 preview as the game loads. It shows a thought above the player
-- (the game's own halo text), wounds the player with a scratch and a
-- laceration through the game's own calls (no infection), is refused below
-- the health floor and past two bleeding parts, then spawns its own stranger
-- and sends them away: they walk off from the player and, once out of
-- sight, are removed with person.left reason addon_leave.
local Probe = {}
local CONFIG_FILE = "LivingFellowsHarness/config.ini"
local THOUGHT = "Live probe thought."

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
if configured("encounter_probe") == "true" then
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

local function occupied(square)
    local movers = square and square:getMovingObjects()
    return movers ~= nil and movers:size() > 0
end

-- The farthest free square, nearest to farthest m out, on a straight clear
-- line from the actor (no wall, window or door between, same side of walls).
local function clearLine(U, actor, nearest, farthest)
    local x, y, z = math.floor(actor:getX()), math.floor(actor:getY()), math.floor(actor:getZ())
    local from = actor:getCurrentSquare()
    local outside = from and from:isOutside()
    for _, step in ipairs({ { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 } }) do
        local previous, best = from, nil
        for distance = 1, farthest do
            local square = squareAt(x + step[1] * distance, y + step[2] * distance, z)
            if not square or not U.isSquareFree(square) or U.edgeBlocked(previous, square)
                or square:isOutside() ~= outside then break end
            if distance >= nearest and not occupied(square) then best = square end
            previous = square
        end
        if best then return best end
    end
end

-- A free square far out of sight: 45 to 70 m away in any of eight directions.
local function farSquare(U, actor)
    local x, y, z = math.floor(actor:getX()), math.floor(actor:getY()), math.floor(actor:getZ())
    for _, distance in ipairs({ 60, 50, 70, 45 }) do
        for step = 0, 7 do
            local angle = step * math.pi / 4
            local square = squareAt(x + math.floor(math.cos(angle) * distance), y + math.floor(math.sin(angle) * distance), z)
            if square and U.isSquareFree(square) and not occupied(square) then return square end
        end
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

local function part(player, name)
    return player:getBodyDamage():getBodyPart(BodyPartType[name])
end

local function woundReport(p)
    return "scratched=" .. tostring(p:scratched()) .. " cut=" .. tostring(p:isCut()) .. " bleeding="
        .. tostring(p:bleeding()) .. " infected=" .. tostring(p:IsInfected()) .. " deep=" .. tostring(p:isDeepWounded())
end

function Probe.step(H, current, check, result, setPhase)
    local SC, U = LivingFellows, LivingFellows.GameplayUtil
    H.encounter = H.encounter or {}
    local s = H.encounter
    local function fail(name, detail)
        result("FAIL", "encounter_" .. name, tostring(detail))
        pcall(function() H.player:getBodyDamage():RestoreToFullHealth() end)
        if s.home then place(H.player, s.home) end
        setPhase("finish", current)
    end
    local function waited(ms) return current - H.phaseStartedAt >= ms end
    local player = H.player
    if H.phase == "api_encounter_load" then
        if not s.loadAt then
            disableArrivals(SC)
            s.loadAt = current
            return
        end
        if current - s.loadAt < 1500 then return end
        if not addon then return fail("addon", "the test add-on did not register: " .. tostring(registerFailure)) end
        s.home = player:getCurrentSquare()
        s.left = {}
        addon.events.on("person.left", function(data) s.left[#s.left + 1] = data end)
        -- A clean start: no wounds from the save.
        player:getBodyDamage():RestoreToFullHealth()
        setPhase("api_encounter_think", current)
        return
    end
    -- A thought above the player.
    if H.phase == "api_encounter_think" then
        if not s.thought then
            s.thought, s.thoughtWhy = addon.player.think(THOUGHT)
            s.again = select(2, addon.player.think("A second thought."))
            if not s.thought then return fail("think", "think refused: " .. tostring(s.thoughtWhy)) end
            return
        end
        if not waited(800) then return end
        local timer = player:getHaloTimerCount()
        getCore():TakeFullScreenshot("lf-encounter-think.png")
        check("encounter_think", s.thought == true and s.again == "think_cooldown" and timer > 0,
            "think=" .. tostring(s.thought) .. " again=" .. tostring(s.again) .. " haloTimer=" .. tostring(timer))
        setPhase("api_encounter_hurt", current)
        return
    end
    -- Safe wounds through the game's own calls.
    if H.phase == "api_encounter_hurt" then
        if not waited(1500) then return end
        local damage = player:getBodyDamage()
        damage:RestoreToFullHealth()
        local before = damage:getNumPartsBleeding()
        local okay, why = addon.player.hurt({ { part = "ForeArm_L", wound = "scratch" },
            { part = "Hand_R", wound = "laceration" } })
        local arm, hand = part(player, "ForeArm_L"), part(player, "Hand_R")
        check("encounter_hurt", okay == true and before == 0 and arm:scratched() and not arm:IsInfected()
                and hand:isCut() and hand:bleeding() and not hand:IsInfected() and not hand:isDeepWounded()
                and damage:getNumPartsBleeding() == 1,
            "hurt=" .. tostring(okay) .. "/" .. tostring(why) .. " arm " .. woundReport(arm) .. " hand " .. woundReport(hand)
                .. " bleeding=" .. tostring(damage:getNumPartsBleeding()) .. " health="
                .. string.format("%.1f", damage:getOverallBodyHealth()))
        -- Two more lacerations would leave three parts bleeding.
        local more, moreWhy = addon.player.hurt({ { part = "Foot_L", wound = "laceration" },
            { part = "Foot_R", wound = "laceration" } })
        local foot = part(player, "Foot_L")
        -- Below the health floor no wound at all.
        damage:setOverallBodyHealth(45)
        local low, lowWhy = addon.player.hurt({ { part = "Head", wound = "scratch" } })
        local head = part(player, "Head")
        check("encounter_hurt_limits", more == nil and moreWhy == "player_too_hurt" and not foot:isCut()
                and low == nil and lowWhy == "player_too_hurt" and not head:scratched(),
            "bleeding=" .. tostring(moreWhy) .. " foot " .. woundReport(foot) .. " floor=" .. tostring(lowWhy)
                .. " head " .. woundReport(head))
        damage:RestoreToFullHealth()
        setPhase("api_encounter_spawn", current)
        return
    end
    -- The add-on's own stranger, sent away.
    if H.phase == "api_encounter_spawn" then
        if not s.spawn then
            local spot = clearLine(U, player, 3, 5)
            if not spot then return fail("site", "no clear line 3 to 5 m from the player") end
            s.spawn, s.spawnWhy = addon.people.spawn({ how = "appear", recruited = false, key = "leaver",
                at = { x = spot:getX(), y = spot:getY(), z = spot:getZ() },
                identity = { gender = "male", forename = "Walt", surname = "Probe" }, stayGameHours = 24 })
            if not s.spawn then return fail("spawn", "spawn refused: " .. tostring(s.spawnWhy)) end
            return
        end
        local state, value = addon.people.spawnStatus(s.spawn)
        if state == "spawned" then
            s.id = value
            s.record = SC.Registry.byId(value)
            if not s.record or not s.record.actor then return fail("spawn", "no record for " .. tostring(value)) end
            setPhase("api_encounter_leave", current)
            return
        end
        if state ~= "pending" or waited(20000) then return fail("spawn", "spawn " .. tostring(state) .. " " .. tostring(value)) end
        return
    end
    if H.phase == "api_encounter_leave" then
        if not s.sent then
            if not waited(3000) then return end
            s.startMeters = U.distance(s.record.actor, player)
            s.sent, s.sentWhy = addon.people.leave(s.id)
            if not s.sent then return fail("leave", "leave refused: " .. tostring(s.sentWhy)) end
            s.recruitable = SC.PeopleStrangers.canRecruit(s.record)
            return
        end
        -- The walk counts when LF's walk-away route moved them (navigation
        -- action person_leave) and they got 3 m further from the player. Out
        -- of line of sight LF removes them after 2 s, wherever they are, so a
        -- removal after such a walk is the ending, not a failure.
        local function walked() return s.leaveRoute == true and (s.furthest or 0) >= s.startMeters + 3 end
        local function report()
            return string.format("%.1f m -> furthest %.1f m after %d ms", s.startMeters, s.furthest or s.startMeters,
                    current - H.phaseStartedAt)
                .. " route=" .. tostring(s.leaveRoute == true) .. " lastAction=" .. tostring(s.lastAction)
                .. " leaving=" .. tostring(s.record.personLeaving) .. " recruitable=" .. tostring(s.recruitable)
        end
        local actor = SC.Registry.byId(s.id) and s.record.actor or nil
        if not actor then
            check("encounter_walks_away", walked() and s.recruitable == false, "removed out of sight: " .. report())
            setPhase("api_encounter_gone", current)
            return
        end
        local meters = U.distance(actor, player) or 0
        local nav = SC.Navigation.peek(actor) or {}
        s.lastAction = nav.goalAction
        local x, y = actor:getX(), actor:getY()
        if s.lastX and nav.goalAction == "person_leave" and math.abs(x - s.lastX) + math.abs(y - s.lastY) > 0.05 then
            s.leaveRoute = true
        end
        s.lastX, s.lastY = x, y
        s.furthest = math.max(s.furthest or 0, meters)
        -- One trace line a second: where they are and what LF chose for them.
        if current >= (s.traceAt or 0) then
            s.traceAt = current + 1000
            local decision = SC.Decision.peek(actor) or {}
            local goal = nav.goalSquare
            print("SC_ENCOUNTER_TRACE|" .. string.format("t=%d m=%.1f at=%.1f:%.1f", current - H.phaseStartedAt,
                    meters, x, y)
                .. " kind=" .. tostring(decision.current) .. " intent=" .. tostring(decision.intent)
                .. " goal=" .. (goal and (goal:getX() .. ":" .. goal:getY()) or "none")
                .. " move=" .. tostring(nav.lastMovementReason) .. " action=" .. tostring(nav.goalAction))
        end
        -- LF's route search under load can take 15 s before the first step.
        if not (walked() and s.furthest >= s.startMeters + 4) and not waited(45000) then return end
        check("encounter_walks_away", walked() and s.record.personLeaving == true and s.recruitable == false,
            report() .. " at=" .. math.floor(x) .. ":" .. math.floor(y))
        getCore():TakeFullScreenshot("lf-encounter-leave.png")
        setPhase("api_encounter_gone", current)
        return
    end
    -- Out of sight, they are removed with person.left addon_leave.
    if H.phase == "api_encounter_gone" then
        if not s.away then
            local far = farSquare(U, player)
            if not far then return fail("site", "no free square 45 to 70 m away") end
            s.away = place(player, far)
            if not s.away then return fail("place", "the player could not be moved out of sight") end
            return
        end
        local event = s.left[#s.left]
        if not event and not waited(30000) then return end
        local gone = SC.Registry.byId(s.id) == nil
        check("encounter_gone", event ~= nil and event.id == s.id and event.reason == "addon_leave" and gone,
            "event=" .. tostring(event and event.reason) .. " id=" .. tostring(event and event.id) .. " gone="
                .. tostring(gone) .. " after " .. tostring(current - H.phaseStartedAt) .. " ms")
        place(player, s.home)
        setPhase("finish", current)
        return
    end
end

SCRealSandboxHarnessProbes = SCRealSandboxHarnessProbes or {}
SCRealSandboxHarnessProbes.SCEncounterProbe = Probe
return Probe
