-- SPDX-License-Identifier: MIT
-- Disposable clone only. API 1.4's companion control on a real companion:
-- built-in orders, a stock emote, a move refused without touching the current
-- order, a real move to native arrival, a move interrupted by a player order,
-- a three-stop route with a wait and a wave, and a loop ended by stopMove.
-- The decision loop runs normally, so arrival is LF's own.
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
    avoid = avoid or {}
    local x, y, z = math.floor(actor:getX()), math.floor(actor:getY()), math.floor(actor:getZ())
    local from = actor:getCurrentSquare()
    local outside = from and from:isOutside()
    for distance = nearest, farthest do
        for step = 0, 15 do
            local angle = step * math.pi / 8
            local square = squareAt(x + math.floor(math.cos(angle) * distance + 0.5),
                y + math.floor(math.sin(angle) * distance + 0.5), z)
            if square and not avoid[square] and U.isSquareFree(square) and square:isOutside() == outside then
                return square
            end
        end
    end
end

-- The farthest square in a straight clear line from the companion: every
-- step free of furniture, no wall, window or door between, the same side of
-- the walls. LF's walk there is certain.
local function clearLine(U, actor, nearest, farthest, used)
    used = used or {}
    local x, y, z = math.floor(actor:getX()), math.floor(actor:getY()), math.floor(actor:getZ())
    local from = actor:getCurrentSquare()
    local outside = from and from:isOutside()
    for index, step in ipairs({ { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 } }) do
        local previous, best = from, nil
        for distance = 1, used[index] and 0 or farthest do
            local square = squareAt(x + step[1] * distance, y + step[2] * distance, z)
            if not square or not U.isSquareFree(square) or U.edgeBlocked(previous, square)
                or square:isOutside() ~= outside then break end
            if distance >= nearest then best = square end
            previous = square
        end
        if best then
            used[index] = true
            return best, used
        end
    end
end

local function where(value)
    if not value then return "nil" end
    return tostring(math.floor(value:getX())) .. ":" .. tostring(math.floor(value:getY()))
end

local function navigation(SC, actor)
    local status = SC.Navigation and SC.Navigation.status and SC.Navigation.status(actor)
    if type(status) ~= "table" then return "none" end
    return tostring(status.phase) .. "/" .. tostring(status.reason or status.failure)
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
            local target = clearLine(U, s.actor, 5, 7)
            if not target then return fail("arrive", "no clear line five meters long") end
            s.from = where(s.actor)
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
                .. "/" .. tostring(expected) .. " from=" .. s.from .. " target=" .. where(s.target)
                .. " at=" .. where(s.actor) .. " nav=" .. navigation(SC, s.actor))
        s.move, s.finished = nil, nil
        setPhase("companion_control_interrupt", current)
        return
    end
    if H.phase == "companion_control_interrupt" then
        if not s.move then
            if current - H.phaseStartedAt < 1500 then return end
            local target = freeSquareAway(U, s.actor, 9, 14, { [s.target] = true })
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
        s.move, s.finished = nil, nil
        setPhase("companion_control_follow_move", current)
        return
    end
    -- Diagnostic, not counted: the player's own Move Here right after Follow.
    -- The route stage then starts from Stay.
    if H.phase == "companion_control_follow_move" then
        if not s.followMove then
            if current - H.phaseStartedAt < 1500 then return end
            local target = clearLine(U, s.actor, 3, 6)
            if not target then
                print("SC_REAL_SANDBOX|NOTE|companion_control_follow_move|no clear line")
                s.followMove = { done = true }
            else
                local accepted = SC.Commands.issue(s.id, "move_to", point(target), H.player)
                s.followMove = { target = target, from = where(s.actor), serial = state(SC, s.actor).commandSerial,
                    accepted = accepted, at = current }
            end
            return
        end
        local probe = s.followMove
        if not probe.done then
            local arrived = SC.Decision.arrivedMoveSerial(s.actor) == probe.serial
            if not arrived and current - probe.at < 45000 then return end
            print("SC_REAL_SANDBOX|NOTE|companion_control_follow_move|accepted=" .. tostring(probe.accepted)
                .. " arrived=" .. tostring(arrived) .. " seconds=" .. string.format("%.1f", (current - probe.at) / 1000)
                .. " from=" .. probe.from .. " target=" .. where(probe.target) .. " at=" .. where(s.actor)
                .. " order=" .. tostring(state(SC, s.actor).order) .. " nav=" .. navigation(SC, s.actor))
            probe.done, probe.doneAt = true, current
            Control.order(s.id, "stay")
            return
        end
        if probe.doneAt and current - probe.doneAt < 2000 then return end
        setPhase("companion_control_route", current)
        return
    end
    if H.phase == "companion_control_route" then
        if not s.move then
            if current - H.phaseStartedAt < 1500 then return end
            -- Out along a clear line, back to the start for the wave, then
            -- out along another clear line (or 2 m along the first).
            local first, used = clearLine(U, s.actor, 3, 6)
            local second = s.actor:getCurrentSquare()
            local third = first and (clearLine(U, s.actor, 3, 6, used) or clearLine(U, s.actor, 2, 2))
            if not first or not second or not third then return fail("route", "no clear line near the companion") end
            s.from, s.points = where(s.actor), where(first) .. "," .. where(second) .. "," .. where(third)
            if not s.reachedHook then
                local original = SC.Lifecycle.publishMoveReached
                s.reachedHook = original
                SC.Lifecycle.publishMoveReached = function(owner, id, handle, point, round)
                    if owner == OWNER and s.reached then
                        s.reached[#s.reached + 1] = { handle = handle, point = point, round = round, at = U.nowMs() }
                    end
                    return original(owner, id, handle, point, round)
                end
            end
            s.reached, s.third = {}, third
            local middle = point(second)
            middle.wait, middle.emote = 3, "wavehi"
            s.move, s.moveWhy = Control.moveTo(OWNER, s.id, { points = { point(first), middle, point(third) } },
                function(finished) s.finished = finished end)
            if not s.move then return fail("route", "moveTo refused: " .. tostring(s.moveWhy)) end
            return
        end
        local status, why, at = Control.moveStatus(OWNER, s.move)
        if status == "pending" then
            if at == 2 and (call(s.actor, "getVariableString", "emote") == "wavehi"
                or call(s.actor, "getVariableBoolean", "EmotePlaying") == true) then
                s.sawWave = true
            end
            if current - H.phaseStartedAt > 120000 then
                check("companion_control_route", false, "still pending after 120 s at point " .. tostring(at))
                setPhase("finish", current)
            end
            return
        end
        local points, held = {}, nil
        for _, row in ipairs(s.reached) do points[#points + 1] = tostring(row.point) end
        if #s.reached == 3 then held = s.reached[3].at - s.reached[2].at end
        local distance = U.distance(s.actor, s.third)
        check("companion_control_route", status == "arrived" and why == nil and at == 3
                and table.concat(points, ",") == "1,2,3" and s.reached[1].handle == s.move
                and held ~= nil and held >= 3000 and s.sawWave == true
                and s.finished and s.finished.outcome == "arrived" and distance <= 1.5,
            "status=" .. tostring(status) .. "/" .. tostring(why) .. " point=" .. tostring(at)
                .. " reached=" .. table.concat(points, ",") .. " stop2=" .. tostring(held) .. "ms wave="
                .. tostring(s.sawWave) .. " callback=" .. tostring(s.finished and s.finished.outcome)
                .. " distance=" .. string.format("%.2f", tonumber(distance) or -1) .. " from=" .. s.from
                .. " points=" .. s.points .. " at=" .. where(s.actor) .. " nav=" .. navigation(SC, s.actor))
        s.move, s.finished = nil, nil
        setPhase("companion_control_loop", current)
        return
    end
    if H.phase == "companion_control_loop" then
        if not s.move then
            if current - H.phaseStartedAt < 1500 then return end
            local first = clearLine(U, s.actor, 3, 6)
            local second = s.actor:getCurrentSquare()
            if not first or not second then return fail("loop", "no clear line near the companion") end
            s.reached = {}
            s.move, s.moveWhy = Control.moveTo(OWNER, s.id, { points = { point(first), point(second) }, loop = true },
                function(finished) s.finished = finished end)
            if not s.move then return fail("loop", "moveTo refused: " .. tostring(s.moveWhy)) end
            return
        end
        local status, _, at, round = Control.moveStatus(OWNER, s.move)
        if status == "pending" and (tonumber(round) or 0) < 2 then
            if current - H.phaseStartedAt > 120000 then
                check("companion_control_loop", false, "round " .. tostring(round) .. " after 120 s")
                setPhase("finish", current)
            end
            return
        end
        local stopped, stopWhy = Control.stopMove(OWNER, s.move)
        local callback = s.finished and s.finished.reason
        local final, reason, _, lastRound = Control.moveStatus(OWNER, s.move)
        local order, expected = state(SC, s.actor).order, held(SC, s.actor, "stay")
        local again = select(2, Control.stopMove(OWNER, s.move))
        check("companion_control_loop", stopped == true and callback == "move_stopped" and final == "interrupted"
                and reason == "move_stopped" and lastRound == 2 and (order == expected or order == "stay")
                and again == "move_not_found",
            "stop=" .. tostring(stopped) .. "/" .. tostring(stopWhy) .. " callback=" .. tostring(callback)
                .. " status=" .. tostring(final) .. "/" .. tostring(reason) .. " round=" .. tostring(lastRound)
                .. " point=" .. tostring(at) .. " order=" .. tostring(order) .. "/" .. tostring(expected)
                .. " again=" .. tostring(again))
        if s.reachedHook then SC.Lifecycle.publishMoveReached = s.reachedHook end
        setPhase("finish", current)
        return
    end
end

SCRealSandboxHarnessProbes = SCRealSandboxHarnessProbes or {}
SCRealSandboxHarnessProbes.SCCompanionControlProbe = Probe
return Probe
