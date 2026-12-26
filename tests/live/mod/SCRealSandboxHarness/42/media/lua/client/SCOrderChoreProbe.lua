-- SPDX-License-Identifier: MIT
-- Disposable clone only. A direct order comes before chores (0.27.477). A
-- camp resident gets magazines, which belong on the camp's literature shelf
-- (one is marked when the camp has none). While the resident is on the way to
-- it, the player says Move here. The resident must come straight away, must
-- not carry on shelving before arriving, and must put the magazines away
-- afterwards. With 0.27.476's Lua they shelve first.
local Probe = {}
local MAGAZINE, COUNT = "Base.Magazine", 4

function Probe.step(H, current, check, result, setPhase)
    local SC, player = LivingFellows, H.player
    H.choreState = H.choreState or { owners = {} }
    local s = H.choreState
    local function finish()
        if s.ghost ~= nil then player:setGhostMode(s.ghost) end
        if s.god ~= nil then player:setGodMod(s.god) end
        setPhase("finish", current)
    end
    local function fail(what, detail)
        result("FAIL", "chore_" .. what, tostring(detail))
        finish()
    end
    local function note(what, detail)
        print("SC_REAL_SANDBOX|NOTE|chore_" .. what .. "|" .. tostring(detail))
    end
    local function waited(ms) return current - H.phaseStartedAt >= ms end
    local function meters(target) return SC.GameplayUtil.distance(s.actor, target) or 999 end
    local function carried() return s.actor:getInventory():getItemCountRecurse(MAGAZINE) end
    local function owner()
        local token = SC.ActionSupervisor.current(s.actor)
        return token and token.owner or "none"
    end
    -- Where a walk's time goes: planning the way, walking it or getting unstuck.
    local function pace()
        local phase = tostring(SC.Navigation.status(s.actor).phase)
        s.pace[phase] = (s.pace[phase] or 0) + (s.pacedAt and current - s.pacedAt or 0)
        s.pacedAt = current
    end
    local function paced(from, seconds)
        local parts = {}
        for name, ms in pairs(s.pace) do parts[#parts + 1] = string.format("%s %.1f", name, ms / 1000) end
        table.sort(parts)
        return string.format("%.1f m in %.1f s: %s", from, seconds, table.concat(parts, ", "))
    end

    if H.phase == "chore_load" then
        if not s.loadAt then
            s.ghost, s.god, s.loadAt = player:isGhostMode(), player:isGodMod(), current
            player:setGhostMode(true)
            player:setGodMod(true)
            return
        end
        if not waited(6000) then return end
        local shelves = SC.BaseLife.storageRows("literature", true)
        if #shelves == 0 then
            local general = SC.BaseLife.storageRows("general", true)[1]
            if not general then return fail("shelf", "the camp has no literature or general storage") end
            note("shelf", "marked " .. tostring(general.id) .. " "
                .. tostring(SC.BaseLife.setStorageCategory(general.id, "literature")))
        end
        -- The resident farthest away, so there is a way to walk.
        local best = 0
        for _, record in ipairs(SC.Registry.records()) do
            if record.recruited and record.actor and SC.BaseLife.isInside(record.actor) == true then
                local away = SC.GameplayUtil.distance(record.actor, player) or 0
                if away > best and away < 40 then best, s.actor, s.id = away, record.actor, record.id end
            end
        end
        if not s.actor then return fail("resident", "no resident inside the camp") end
        for _ = 1, COUNT do s.actor:getInventory():AddItem(MAGAZINE) end
        note("resident", s.id .. " at " .. math.floor(best) .. " m, order "
            .. tostring(SC.Commands.peek(s.actor).order) .. ", magazines " .. carried())
        return setPhase("chore_trip", current)
    end

    -- On the way to the shelf with at least two still carried.
    if H.phase == "chore_trip" then
        local load = SC.Logistics.status(s.actor)
        if owner() == "logistics" and s.actor:isMoving() and carried() >= 2 then
            s.before = carried()
            local px, py, pz = math.floor(player:getX()), math.floor(player:getY()), math.floor(player:getZ())
            -- Somewhere to walk to: a free square 6 to 14 m from the resident.
            for radius = 1, 14 do
                for dx = -radius, radius do
                    for dy = -radius, radius do
                        local square = getCell():getGridSquare(px + dx, py + dy, pz)
                        if not s.target and square and SC.GameplayUtil.isSquareFree(square) and square:getRoom()
                            and meters(square) >= 6 and meters(square) <= 14 then s.target = square end
                    end
                end
            end
            if not s.target then return end
            local surplus = load and load.surplus
            note("order", "shelving " .. tostring(surplus and surplus.category) .. ", carrying " .. s.before
                .. ", " .. string.format("%.1f", meters(s.target)) .. " m to go")
            local accepted, why = SC.Commands.issue(s.id, "move_to", { square = s.target, x = s.target:getX(),
                y = s.target:getY(), z = s.target:getZ() }, player)
            if not check("chore_order_taken", accepted == true, tostring(why)) then return finish() end
            s.from, s.way, s.pace, s.pacedAt = SC.GameplayUtil.squareOf(s.actor), meters(s.target), {}, nil
            return setPhase("chore_move", current)
        end
        if waited(180000) then
            return fail("trip", "no storage trip in 180 s: owner " .. owner() .. ", surplus "
                .. tostring(load and load.surplus and load.surplus.category) .. ", carrying " .. carried())
        end
        return
    end

    if H.phase == "chore_move" then
        local now = owner()
        s.owners[now] = (s.owners[now] or 0) + 1
        s.least = math.min(s.least or carried(), carried())
        pace()
        local arrived = meters(s.target) <= 1.2
        if not arrived and not waited(60000) then return end
        local seconds = (current - H.phaseStartedAt) / 1000
        local parts = {}
        for name, count in pairs(s.owners) do parts[#parts + 1] = name .. "=" .. count end
        table.sort(parts)
        local detail = string.format("%.1f s, %.1f m left, owners %s, magazines %d -> %d", seconds, meters(s.target),
            table.concat(parts, " "), s.before, s.least)
        note("walk", paced(s.way, seconds))
        -- No tight limit: most of a short walk in this camp is spent planning
        -- the way, also without a chore (30 of 41 s here, 15 of 30 s idle).
        check("chore_arrived", arrived, detail)
        check("chore_waited", s.least == s.before and (s.owners.logistics or 0) == 0, detail)
        return setPhase("chore_after", current)
    end

    -- The chore isn't forgotten.
    if H.phase == "chore_after" then
        if carried() > 0 and not waited(240000) then return end
        check("chore_done_later", carried() < s.before, string.format("%d magazines left after %.0f s, order %s",
            carried(), (current - H.phaseStartedAt) / 1000, tostring(SC.Commands.peek(s.actor).order)))
        return setPhase("chore_idle", current)
    end

    -- The same resident's pace on a like walk with nothing to put away, for
    -- comparison. Other camp work may be going on; the order ends it.
    if H.phase == "chore_idle" then
        if not s.idle then
            if not waited(8000) then return end
            s.idle = meters(s.from) > meters(s.target) and s.from or s.target
            s.way, s.pace, s.pacedAt, s.idleAt = meters(s.idle), {}, nil, current
            local accepted, why = SC.Commands.issue(s.id, "move_to", { square = s.idle, x = s.idle:getX(),
                y = s.idle:getY(), z = s.idle:getZ() }, player)
            if accepted ~= true then
                note("idle_walk", "refused: " .. tostring(why))
                return finish()
            end
            return
        end
        pace()
        local arrived = meters(s.idle) <= 1.2
        if not arrived and current - s.idleAt < 60000 then return end
        note("idle_walk", (arrived and "" or "not there, ") .. paced(s.way, (current - s.idleAt) / 1000))
        return finish()
    end
end

SCRealSandboxHarnessProbes = SCRealSandboxHarnessProbes or {}
SCRealSandboxHarnessProbes.SCOrderChoreProbe = Probe
return Probe
