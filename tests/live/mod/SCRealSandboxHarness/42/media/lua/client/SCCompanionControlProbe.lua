-- SPDX-License-Identifier: MIT
-- Disposable clone only. API 1.4's companion control on a real companion:
-- built-in orders, a stock emote, a move refused without touching the current
-- order, a real move to native arrival, and a move interrupted by a player
-- order. The decision loop runs normally, so arrival is LF's own.
local Probe = {}
local OWNER = "live.probe"

local function call(object, method, ...)
    if object == nil then return nil end
    local ok, value = pcall(function(...) return object[method](object, ...) end, ...)
    return ok and value or nil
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

local function freeSquareBeside(U, player)
    local x, y, z = math.floor(player:getX()), math.floor(player:getY()), math.floor(player:getZ())
    for _, offset in ipairs({ { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 }, { 1, 1 }, { -1, 1 }, { 1, -1 }, { -1, -1 } }) do
        local square = squareAt(x + offset[1], y + offset[2], z)
        if square and U.isSquareFree(square) then return square end
    end
end

-- A free square between the given distances on the companion's own side of
-- the walls, so LF's path is short and certain.
local function freeSquareAway(U, actor, nearest, farthest, avoid)
    local x, y, z = math.floor(actor:getX()), math.floor(actor:getY()), math.floor(actor:getZ())
    local from = actor:getCurrentSquare()
    local outside = from and from:isOutside()
    for distance = nearest, farthest do
        for step = 0, 15 do
            local angle = step * math.pi / 8
            local square = squareAt(x + math.floor(math.cos(angle) * distance + 0.5),
                y + math.floor(math.sin(angle) * distance + 0.5), z)
            if square and square ~= avoid and U.isSquareFree(square) and square:isOutside() == outside then
                return square
            end
        end
    end
end

-- Inside the active camp, LF's stay and guard put a companion on camp duty.
local function held(SC, actor, order)
    local camp = SC.BaseLife
    if camp and camp.active and camp.active() and camp.isInside and camp.isInside(actor) == true then
        return "base_duty"
    end
    return order
end

local function blockedSquareNear(U, actor)
    local x, y, z = math.floor(actor:getX()), math.floor(actor:getY()), math.floor(actor:getZ())
    for radius = 1, 8 do
        for dx = -radius, radius do
            for dy = -radius, radius do
                local square = squareAt(x + dx, y + dy, z)
                if square and not U.isSquareFree(square) then return square end
            end
        end
    end
end

local function point(square)
    return { x = square:getX(), y = square:getY(), z = square:getZ() }
end

local function state(SC, actor)
    return SC.Commands.peek(actor) or {}
end

function Probe.step(H, current, check, result, setPhase)
    local SC, U = LivingFellows, LivingFellows.GameplayUtil
    local Control = SC.CompanionControl
    H.control = H.control or {}
    local s = H.control
    local function fail(name, detail)
        result("FAIL", "companion_control_" .. name, tostring(detail))
        setPhase("finish", current)
    end
    if H.phase == "companion_control_load" then
        if not s.loadAt then
            disableArrivals(SC)
            s.loadAt = current
            return
        end
        if current - s.loadAt < 1500 then return end
        if not Control then return fail("module", "SC.CompanionControl is missing") end
        local square = freeSquareBeside(U, H.player)
        if not square then return fail("site", "no free square beside the player") end
        H.clearZombiesNear(square, 80)
        local ticket, why = SC.Actor.beginSpawn(square, { recruited = true,
            background = { profession = "unemployed", aptitude = "fast_learner", abilitySeed = "companion-control" },
            state = { personality = { version = 2, courage = 60, caution = 50, compassion = 50, practicality = 50 } },
            identity = { forename = "Move", surname = "Tester", gender = "man", outfit = "Generic01", visualSeed = 4410 } })
        if not ticket then return fail("spawn", why) end
        s.ticket = ticket
        setPhase("companion_control_poll", current)
        return
    end
    if H.phase == "companion_control_poll" then
        local actor, why = SC.Actor.pollSpawn(s.ticket)
        if not actor then
            if why ~= "spawn_pending" or current - H.phaseStartedAt > 15000 then return fail("spawn", why) end
            return
        end
        s.actor, s.id = actor, SC.Registry.idOf(actor)
        setPhase("companion_control_order", current)
        return
    end
    if H.phase == "companion_control_order" then
        if current - H.phaseStartedAt < 2000 then return end
        local invalid, invalidWhy = Control.order(s.id, "retreat")
        local stay, stayWhy = Control.order(s.id, "stay")
        local stayed, expected = state(SC, s.actor).order, held(SC, s.actor, "stay")
        local follow = Control.order(s.id, "follow")
        local followed = state(SC, s.actor).order
        check("companion_control_order", invalid == false and invalidWhy == "order_invalid" and stay == true
                and stayed == expected and follow == true and followed == "follow",
            "invalid=" .. tostring(invalidWhy) .. " stay=" .. tostring(stay) .. "/" .. tostring(stayWhy)
                .. " order=" .. tostring(stayed) .. "/" .. tostring(expected) .. " then=" .. tostring(followed))
        setPhase("companion_control_emote", current)
        return
    end
    if H.phase == "companion_control_emote" then
        if not s.emoted then
            local played, why = Control.emote(s.id, "wavehi")
            s.emoteWhy = why
            if not played then
                if current - H.phaseStartedAt > 20000 then
                    check("companion_control_emote", false, "refused=" .. tostring(why))
                    setPhase("companion_control_refuse", current)
                end
                return
            end
            s.emoted, s.emotedAt = true, current
            return
        end
        local name = call(s.actor, "getVariableString", "emote")
        local playing = call(s.actor, "getVariableBoolean", "EmotePlaying")
        if name == "wavehi" or playing == true or current - s.emotedAt > 1500 then
            check("companion_control_emote", name == "wavehi" or playing == true,
                "emote=" .. tostring(name) .. " playing=" .. tostring(playing) .. " after=" .. tostring(s.emoteWhy))
            setPhase("companion_control_refuse", current)
        end
        return
    end
    if H.phase == "companion_control_refuse" then
        if current - H.phaseStartedAt < 1500 then return end
        Control.order(s.id, "guard")
        local before = state(SC, s.actor)
        local order, serial, expected = before.order, before.commandSerial, held(SC, s.actor, "guard")
        local blocked = blockedSquareNear(U, s.actor)
        if not blocked then return fail("refuse", "no blocked square near the companion") end
        local handle, why = Control.moveTo(OWNER, s.id, point(blocked))
        local after = state(SC, s.actor)
        check("companion_control_refused_move", handle == nil and why == "destination_invalid" and order == expected
                and after.order == order and after.commandSerial == serial,
            "why=" .. tostring(why) .. " order=" .. tostring(after.order) .. " serial=" .. tostring(serial)
                .. "/" .. tostring(after.commandSerial))
        setPhase("companion_control_arrive", current)
        return
    end
    if H.phase == "companion_control_arrive" then
        if not s.move then
            if current - H.phaseStartedAt < 1000 then return end
            local target = freeSquareAway(U, s.actor, 5, 7)
            if not target then return fail("arrive", "no free square five meters away") end
            H.clearZombiesNear(target, 80)
            s.target = target
            s.move, s.moveWhy = Control.moveTo(OWNER, s.id, point(target), function(finished)
                s.finished = finished
            end)
            if not s.move then return fail("arrive", "moveTo refused: " .. tostring(s.moveWhy)) end
            s.inside = Control.moveStatus(OWNER, s.move) == "pending" and s.finished == nil
            return
        end
        local status, why = Control.moveStatus(OWNER, s.move)
        if status == "pending" then
            if current - H.phaseStartedAt > 60000 then
                check("companion_control_arrived", false, "still pending after 60 s")
                setPhase("finish", current)
            end
            return
        end
        local distance = U.distance(s.actor, s.target)
        local order, expected = state(SC, s.actor).order, held(SC, s.actor, "stay")
        check("companion_control_arrived", status == "arrived" and why == nil and s.inside == true
                and s.finished and s.finished.outcome == "arrived" and distance <= 1.5 and order == expected,
            "status=" .. tostring(status) .. "/" .. tostring(why) .. " callback=" .. tostring(s.finished and s.finished.outcome)
                .. " distance=" .. string.format("%.2f", tonumber(distance) or -1) .. " order=" .. tostring(order)
                .. "/" .. tostring(expected))
        s.move, s.finished = nil, nil
        setPhase("companion_control_interrupt", current)
        return
    end
    if H.phase == "companion_control_interrupt" then
        if not s.move then
            if current - H.phaseStartedAt < 1500 then return end
            local target = freeSquareAway(U, s.actor, 9, 14, s.target)
            if not target then return fail("interrupt", "no free square 9 to 14 meters away") end
            s.move, s.moveWhy = Control.moveTo(OWNER, s.id, point(target), function(finished)
                s.finished = finished
            end)
            if not s.move then return fail("interrupt", "moveTo refused: " .. tostring(s.moveWhy)) end
            s.movedAt = current
            return
        end
        if not s.ordered then
            if current - s.movedAt < 1500 then return end
            s.ordered = true
            s.playerOrder = SC.Commands.issue(s.id, "follow", nil, H.player)
            return
        end
        local status, why = Control.moveStatus(OWNER, s.move)
        if status == "pending" and current - s.movedAt < 10000 then return end
        local order = state(SC, s.actor).order
        check("companion_control_interrupted", s.playerOrder == true and status == "interrupted"
                and why == "order_changed" and s.finished and s.finished.reason == "order_changed" and order == "follow",
            "status=" .. tostring(status) .. "/" .. tostring(why) .. " callback=" .. tostring(s.finished and s.finished.reason)
                .. " order=" .. tostring(order))
        setPhase("finish", current)
        return
    end
end

SCRealSandboxHarnessProbes = SCRealSandboxHarnessProbes or {}
SCRealSandboxHarnessProbes.SCCompanionControlProbe = Probe
return Probe
