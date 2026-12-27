-- SPDX-License-Identifier: MIT
-- Disposable clone only. A direct order comes before chores (0.27.477). A
-- camp resident gets magazines, which belong on the camp's literature shelf
-- (one is marked when the camp has none). While the resident is on the way to
-- it, the player says Move here. The resident must come straight away, must
-- not carry on shelving before arriving, and must put the magazines away
-- afterwards. With 0.27.476's Lua they shelve first.
require "SCApiBenchProbe"
local Probe = {}
local MAGAZINE, COUNT = "Base.Magazine", 4

local function watchJob(s, life, id, current, note, check)
    local job = life.job(id)
    if not s.blockedAt then
        if job and job.state == "blocked" and job.blocker == "path_blocked:blocked_dynamic" then
            s.blockedAt = job.updatedAt
            local pause = job.retryAt - job.updatedAt
            note("clear_doorway", string.format("%s blocked, pause %.1f s, attempts %d. Step aside now.",
                id, pause / 1000, job.attempts or 0))
            check("chore_crowd_short_pause", pause == 2000
                and (s.attempts == nil or s.attempts == job.attempts), "pause " .. pause .. " ms")
        elseif job then
            s.attempts = job.attempts
        end
        return false
    end
    if not s.reclaimedAt and job and (job.state == "active" or job.state == "reserved") then
        s.reclaimedAt = current
        local ms = current - s.blockedAt
        local own = math.floor(s.ownTime or 0)
        check("chore_crowd_reclaimed", ms - own <= 10000, id .. " reclaimed in " .. ms .. " ms, " .. own .. " of them on the worker's own needs")
    end
    local base = life.active()
    for _, row in ipairs(base and base.completed or {}) do
        if row.id == id and row.completedAt >= s.blockedAt then
            if not s.reclaimedAt then
                check("chore_crowd_reclaimed", row.completedAt - s.blockedAt - (s.ownTime or 0) <= 10000,
                    id .. " completed between samples")
            end
            check("chore_crowd_completed", true, id .. " completed in "
                .. (row.completedAt - s.blockedAt) .. " ms")
            return true
        end
    end
    return false
end

local function stand(actor, square)
    local x, y, z = square:getX() + 0.5, square:getY() + 0.5, square:getZ()
    actor:setX(x); actor:setY(y); actor:setZ(z)
    actor:setNextX(x); actor:setNextY(y)
    actor:setLastX(x); actor:setLastY(y); actor:setLastZ(z)
    actor:setCurrentSquareFromPosition()
    actor:setMovingSquare(actor:getCurrentSquare())
end

-- A camp square with one way in, and that way in.
local function deadEnd(SC, worker)
    local U, life = SC.GameplayUtil, SC.BaseLife
    local best, opening, near
    for _, zone in ipairs(life.active().zones or {}) do
        for x = zone.x1, zone.kind == "area" and zone.x2 or zone.x1 - 1 do
            for y = zone.y1, zone.y2 do
                local square = U.gridSquare(x, y, zone.z)
                if square and U.isSquareFree(square) and square:getRoom() and life.isInside(square, "sorting_floor") ~= true
                    and life.isInside(square, "trash_pile") ~= true then
                    local ways, way = 0, nil
                    for _, offset in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
                        local other = U.gridSquare(x + offset[1], y + offset[2], zone.z)
                        local edge = other and SC.Topology.classifyEdge(worker, square, other)
                        if edge and edge.traversable and U.isSquareFree(other) then ways, way = ways + 1, other end
                    end
                    local away = U.distance(worker, square)
                    if ways == 1 and zone.z == math.floor(worker:getZ()) and away > 4 and (not near or away < near) then
                        best, opening, near = square, way, away
                    end
                end
            end
        end
    end
    return best, opening
end

-- Puts things to sort in a dead end, has the player stand in its opening and
-- gives the job to one resident. Returns the job's id.
local function stageBlockedWay(SC, player, s, note, fail)
    local U, life = SC.GameplayUtil, SC.BaseLife
    local worker, id
    for _, record in ipairs(SC.Registry.records()) do
        if record.recruited and record.actor and not record.actor:isDead() and life.isInside(record.actor) then
            if not worker then worker, id = record.actor, record.id else SC.Actor.remove(record.actor) end
        end
    end
    if not worker then return fail("resident", "no resident inside the camp") end
    local square, opening = deadEnd(SC, worker)
    if not square then return fail("dead_end", "no square in the camp with one way in") end
    for _, kind in ipairs({ "sorting_floor" }) do
        local begun, why = life.beginZone(kind, square)
        local finished, zone = false, why
        if begun then finished, zone = life.finishZone(square, kind) end
        if not finished then return fail("sorting_floor", zone) end
        s.zone = zone
    end
    local shelf = life.storageRows("general", true)[1] or life.storageRows(nil, true)[1]
    if not shelf then return fail("shelf", "the camp has no marked storage") end
    life.setStorageCategory(shelf.id, "literature")
    for index = 1, COUNT do
        local item = worker:getInventory():AddItem(MAGAZINE)
        U.dropItem(worker:getInventory(), square, item, 0.3 + index * 0.1, 0.5, 0)
    end
    s.aside = player:getCurrentSquare()
    stand(player, opening)
    life.assign(id, "quartermaster", true)
    SC.Commands.issue(id, "base_duty", nil, player)
    local queued, job = life.enqueueJob({ type = "sort_floor", priority = 5, assignedId = id,
        target = { zoneId = s.zone.id, x = square:getX(), y = square:getY(), z = square:getZ() } })
    if not queued then return fail("job", job) end
    note("doorway", string.format("%s: things at %d,%d,%d, the player stands at %d,%d", job.id,
        square:getX(), square:getY(), square:getZ(), opening:getX(), opening:getY()))
    return job.id
end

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
    local function beginWalk(target)
        s.startX, s.startY = s.actor:getX(), s.actor:getY()
        s.firstStep, s.walkAt, s.way, s.pace, s.pacedAt = nil, current, meters(target), {}, current
        note("route", string.format("%.2f,%.2f to %d,%d,%d",
            s.startX, s.startY, target:getX(), target:getY(), target:getZ()))
    end
    local function pace()
        local walk = SC.Navigation.status(s.actor)
        local phase = tostring(walk.phase)
        -- What the route search spends its time on, once a second.
        if walk.pathSearchAgeMs and s.searchAge and walk.pathSearchAgeMs < s.searchAge then s.searches = (s.searches or 0) + 1 end
        s.searchAge = walk.pathSearchAgeMs
        if current >= (s.nextWalkTrace or 0) then
            s.nextWalkTrace = current + 1000
            note("walk_trace", string.format("%.1f s, %.0f fps, load %s, %s, %s nodes, search %s ms old, %d restarts, slice %s ms %s, path %s, movement %s, blocker %s",
                (current - s.walkAt) / 1000, getAverageFPS(), tostring(SC.Performance.loadLevel()), phase, tostring(walk.expandedNodes), tostring(walk.pathSearchAgeMs), s.searches or 0,
                tostring(walk.searchSliceBudgetMs), tostring(walk.searchSliceBudgetReason), tostring(walk.pathReason),
                tostring(walk.lastMovementReason), tostring(walk.blockerType)))
        end
        s.pace[phase] = (s.pace[phase] or 0) + current - s.pacedAt
        s.pacedAt = current
        if s.firstStep == nil and (s.actor:getX() - s.startX) ^ 2
                + (s.actor:getY() - s.startY) ^ 2 >= 0.25 ^ 2 then
            s.firstStep = current - s.walkAt
        end
    end
    local function arrived()
        return SC.Decision.arrivedMoveSerial(s.actor) == s.walkSerial
    end
    local function paced(arrived)
        local parts = {}
        for name, ms in pairs(s.pace) do parts[#parts + 1] = string.format("%s %.1f", name, ms / 1000) end
        table.sort(parts)
        local first = s.firstStep and string.format("%.2f s", s.firstStep / 1000) or "unobserved"
        return string.format("%.1f m, first step %s, %s %.2f s, %s", s.way, first,
            arrived and "arrived in" or "timed out at", (current - s.walkAt) / 1000, table.concat(parts, ", "))
    end

    local jobId = H.config and H.config.order_chore_blocked_job
    if jobId == "auto" then
        if not s.loadAt then
            s.god, s.loadAt = player:isGodMod(), current
            player:setGodMod(true)
            SCRealSandboxHarnessProbes.SCApiBenchProbe.makeRoom(player)
        end
        if not waited(8000) then return end
        s.jobId = s.jobId or stageBlockedWay(SC, player, s, note, fail)
        jobId = s.jobId
        if not jobId then return end
        if s.blockedAt and not s.steppedAside then
            s.steppedAside = true
            stand(player, s.aside)
        end
    end
    if jobId and jobId ~= "" then
        if not s.observing then
            s.observing = true
            note("doorway", "Watching " .. jobId .. ". Keep the doorway blocked until chore_clear_doorway.")
        end
        if watchJob(s, SC.BaseLife, jobId, current, note, check) then return finish() end
        local seen = SC.BaseLife.job(jobId)
        local line = seen and tostring(seen.state) .. " " .. tostring(seen.blocker) .. " attempts " .. tostring(seen.attempts)
            .. " in " .. string.format("%.1f", math.max(0, (seen.retryAt or 0) - current) / 1000) .. " s"
        local hand = seen and seen.reservedBy and SC.Registry.byId(seen.reservedBy)
        -- What the worker does between two tries at the job.
        s.worker = hand and hand.actor or s.worker
        if s.worker then
            local held = SC.ActionSupervisor.current(s.worker)
            local intent, owner = (SC.Decision.peek(s.worker) or {}).intent, held and held.owner
            -- A worker may look after their own needs while the job waits. That time doesn't count.
            if s.blockedAt and not s.reclaimedAt and (intent == "searching_for_supplies" or owner == "encounter") then
                s.ownTime = (s.ownTime or 0) + math.min(1000, current - (s.lookedAt or current))
            end
            s.lookedAt = current
            local doing = tostring(intent) .. ", owner " .. tostring(owner)
            if doing ~= s.doing then
                s.doing = doing
                note("doing", string.format("%.1f s: %s, job %s", (current - (s.doingFrom or current)) / 1000, doing, tostring(seen and seen.state)))
                s.doingFrom = s.doingFrom or current
            end
        end
        if hand and hand.actor and current >= (s.nextTrace or 0) then
            s.nextTrace = current + 10000
            local walk = SC.Navigation.status(hand.actor)
            local token = SC.ActionSupervisor.current(hand.actor)
            note("worker", string.format("at %.1f,%.1f navigation %s/%s, owner %s, intent %s", hand.actor:getX(), hand.actor:getY(),
                tostring(walk.phase), tostring(walk.reason), tostring(token and token.owner), tostring((SC.Decision.peek(hand.actor) or {}).intent)))
        end
        if hand and hand.actor then
            -- Every change in the worker's walk, up to 120 lines.
            local walk, held = SC.Navigation.status(hand.actor), SC.Navigation.peek(hand.actor) or {}
            local rejections = {}
            for name, count in pairs(held.pathSearch and held.pathSearch.route.search and held.pathSearch.route.search.rejections or {}) do
                rejections[#rejections + 1] = name .. " " .. count
            end
            local step = table.concat({ tostring(walk.phase), tostring(walk.action), tostring(walk.pathReason), tostring(walk.lastMovementReason),
                tostring(walk.terminalReason), tostring(walk.pathFailureClass), tostring(walk.blockerType), tostring(walk.target) }, ", ")
            if step ~= s.lastStep and (s.stepLines or 0) < 120 then
                s.lastStep, s.stepLines = step, (s.stepLines or 0) + 1
                note("worker_step", string.format("%.1f s: %s, %s squares, turned away by %s", (current - (s.takenAt or current)) / 1000, step,
                    tostring(walk.expandedNodes), table.concat(rejections, " ")))
            end
        end
        if line and (seen.state ~= s.seenState or seen.blocker ~= s.seenBlocker) then
            s.seenState, s.seenBlocker = seen.state, seen.blocker
            note("job", line)
        end
        -- Nothing else to do until the staged job is taken. The time to get stuck counts from there.
        if jobId == s.jobId and not s.takenAt then
            if seen and seen.state == "active" then
                s.takenAt = current
            else
                local jobs = SC.BaseLife.active().jobs
                for index = #jobs, 1, -1 do
                    if jobs[index].id ~= jobId then SC.BaseLife.cancelJob(jobs[index].id, "cancelled", "probe_quiet_camp") end
                end
            end
        end
        if s.takenAt and current - s.takenAt >= 240000 or not s.takenAt and waited(300000) then
            local job = SC.BaseLife.job(jobId)
            return fail("crowd_timeout", (s.blockedAt and "no completion after dynamic block"
                or "no dynamic block observed") .. ", last blocker " .. tostring(job and job.blocker))
        end
        return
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
        if owner() == "logistics" and s.actor:isMoving() and carried() >= 2
            and current >= (s.nextTargetAt or 0) then
            s.nextTargetAt = current + 1000
            s.before = carried()
            local px, py, pz = math.floor(player:getX()), math.floor(player:getY()), math.floor(player:getZ())
            -- Somewhere to walk to: an unoccupied square in the short range.
            for radius = 1, 14 do
                for dx = -radius, radius do
                    for dy = -radius, radius do
                        local square = math.max(math.abs(dx), math.abs(dy)) == radius
                            and getCell():getGridSquare(px + dx, py + dy, pz)
                        if square and SC.GameplayUtil.isSquareFree(square) and square:getRoom()
                            and meters(square) >= 6 and meters(square) <= 11 then s.target = square break end
                    end
                    if s.target then break end
                end
                if s.target then break end
            end
            if not s.target then return end
            local surplus = load and load.surplus
            note("order", "shelving " .. tostring(surplus and surplus.category) .. ", carrying " .. s.before
                .. ", " .. string.format("%.1f", meters(s.target)) .. " m to go")
            s.from = SC.GameplayUtil.squareOf(s.actor)
            beginWalk(s.target)
            local accepted, why = SC.Commands.issue(s.id, "move_to", { square = s.target, x = s.target:getX(),
                y = s.target:getY(), z = s.target:getZ() }, player)
            if not check("chore_order_taken", accepted == true and why ~= "base_order_pending",
                    tostring(why)) then return finish() end
            s.walkSerial = SC.Commands.peek(s.actor).commandSerial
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
        local atTarget = arrived()
        if not atTarget and not waited(60000) then return end
        local seconds = (current - H.phaseStartedAt) / 1000
        local parts = {}
        for name, count in pairs(s.owners) do parts[#parts + 1] = name .. "=" .. count end
        table.sort(parts)
        local detail = string.format("%.1f s, %.1f m left, owners %s, magazines %d -> %d", seconds, meters(s.target),
            table.concat(parts, " "), s.before, s.least)
        note("walk", paced(atTarget))
        check("chore_arrived", atTarget, detail)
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
            beginWalk(s.idle)
            local accepted, why = SC.Commands.issue(s.id, "move_to", { square = s.idle, x = s.idle:getX(),
                y = s.idle:getY(), z = s.idle:getZ() }, player)
            if accepted ~= true or why == "base_order_pending" then
                return fail("idle_order", why)
            end
            s.walkSerial = SC.Commands.peek(s.actor).commandSerial
            return
        end
        pace()
        local atTarget = arrived()
        if not atTarget and current - s.walkAt < 60000 then return end
        note("idle_walk", paced(atTarget))
        check("chore_idle_arrived", atTarget and s.firstStep ~= nil, paced(atTarget))
        return finish()
    end
end

SCRealSandboxHarnessProbes = SCRealSandboxHarnessProbes or {}
SCRealSandboxHarnessProbes.SCOrderChoreProbe = Probe
return Probe
