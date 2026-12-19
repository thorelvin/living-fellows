-- SPDX-License-Identifier: MIT
-- A stock ladder joins two ordinary same-floor walks. Only the loaded,
-- verified geometry is admitted, and only companion decisions use these legs.
local SC = LivingFellows
local Ladder = {}
SC.LadderNavigation = Ladder

local RANGE, SCAN_SLICE = 24, 48
local BAN_MS, APPROACH_MS = 300000, 30000
local legs = setmetatable({}, { __mode = "k" })
local known, scanFrame, scanCount = {}, nil, 0

local function U() return SC.GameplayUtil end
local function Native() return SC.NativeTraversalActions end
local function Traffic() return SC.NavTraffic end
local function Nav() return SC.Navigation end

local function point(value)
    local x, y, z = U().position(value)
    if x ~= nil and y ~= nil and z ~= nil then
        return { x = math.floor(x), y = math.floor(y), z = math.floor(z) }
    end
end

local function gap(a, b)
    return (a.x - b.x)^2 + (a.y - b.y)^2
end

local function load(at)
    return at and U().gridSquare(at.x, at.y, at.z)
end

function Ladder.allowsIntent(intent)
    if type(intent) ~= "table" or intent.ladderApproach or intent.draggingBody then return false end
    return intent.ladderOrder == true or intent.ladderExpedition == true
        or intent.workCampOnly == true or intent.ladderRetreat == true
        or intent.portal and intent.portal.kind == "ladder"
        or intent.followRecovery == true or intent.action == "follow_formation"
        or intent.action == "regroup"
end

local function ends(link, from, to)
    local bottom, top = point(link.bottom), point(link.top)
    if not bottom or not top then return end
    if bottom.z == from.z and top.z == to.z then return link.bottom, link.top, false end
    if top.z == from.z and bottom.z == to.z then return link.top, link.bottom, true end
end

local function acceptedLink(link, from, to, intent, state, now)
    if not link or type(link.key) ~= "string" then return end
    if state and state.ladderBan and (state.ladderBan[link.key] or 0) > now then return end
    local entry, exit, down = ends(link, from, to)
    if not entry then return end
    if intent.ladderRetreat and down then return end
    if intent.workCampOnly then
        local camp = SC.role("camp")
        if not camp or not camp.isInside(entry) or not camp.isInside(exit)
            or not camp.isInside(load(from)) or not camp.isInside(load(to))
            or intent.workIndoorOnly and (camp.isOutdoorSquare(entry) or camp.isOutdoorSquare(exit))
            or not camp.allowsFloorTransit(entry, exit, intent, link) then return end
    end
    return entry, exit, down
end

function Ladder.remember(link)
    for index = #known, 1, -1 do
        if known[index].key == link.key then table.remove(known, index) end
    end
    known[#known + 1] = { key = link.key, bottom = point(link.bottom), top = point(link.top) }
    if #known > 32 then table.remove(known, 1) end
end

local function nearbyKnown(actor, from, to, intent, state, now)
    local best, cost
    for index = #known, 1, -1 do
        local row = known[index]
        local near, far = row.bottom, row.top
        if near.z ~= from.z then near, far = far, near end
        if near.z == from.z and far.z == to.z then
            local start, finish = gap(near, from), gap(far, to)
            if start <= RANGE^2 and finish <= RANGE^2 and (not cost or start + finish < cost) then
                local link = SC.Topology.ladderLink(load(near), actor)
                if link and link.key == row.key and acceptedLink(link, from, to, intent, state, now) then
                    best, cost = link, start + finish
                end
            end
        end
    end
    return best
end

local function offset(radius, edge)
    if radius == 0 then return 0, 0 end
    local side = radius * 2
    if edge < side then return -radius + edge, -radius end
    if edge < side * 2 then return radius, -radius + edge - side end
    if edge < side * 3 then return radius - edge + side * 2, radius end
    return -radius, radius - edge + side * 3
end

local function scan(actor, state, from, to, intent, now)
    local search = state.ladderSurvey
    if not search or search.from.z ~= from.z or search.to.z ~= to.z
        or gap(search.from, from) > 25 or gap(search.to, to) > 25
        or search.retryAt and now >= search.retryAt then
        search = { from = from, to = to, radius = 0, edge = 0, side = 1 }
        state.ladderSurvey = search
    end
    if search.retryAt then return nil, false end

    local performance = SC.Performance
    local frame = performance and performance.frameId and performance.frameId()
    if frame == nil or frame ~= scanFrame then scanFrame, scanCount = frame, 0 end
    local available = SCAN_SLICE - scanCount
    if available <= 0 then return nil, true end
    local function slice()
        for _ = 1, available do
            scanCount = scanCount + 1
            local center = search.side == 1 and search.from or search.to
            local dx, dy = offset(search.radius, search.edge)
            local square = U().gridSquare(center.x + dx, center.y + dy, center.z)
            search.side = search.side + 1
            if search.side > 2 then
                search.side, search.edge = 1, search.edge + 1
                if search.edge >= math.max(1, search.radius * 8) then
                    search.radius, search.edge = search.radius + 1, 0
                end
            end
            if square and SC.Topology.ladderCandidate(square) then
                local link = SC.Topology.ladderLink(square, actor)
                if link then
                    local entry, exit = acceptedLink(link, from, to, intent, state, now)
                    if entry and gap(point(entry), from) <= RANGE^2 and gap(point(exit), to) <= RANGE^2 then
                        return link
                    end
                end
            end
            if search.radius > RANGE then search.retryAt = now + 15000; break end
        end
    end
    local link = SC.Topology.withReadBatch(slice)
    return link, not search.retryAt
end

local function ban(state, link, now)
    state.ladderBan = state.ladderBan or {}
    for key, expires in pairs(state.ladderBan) do
        if expires <= now then state.ladderBan[key] = nil end
    end
    state.ladderBan[link.key] = now + BAN_MS
    state.ladderSurvey = nil
end

local function release(actor, leg, confirmedPreEntry)
    Traffic().releaseLadder(leg.link, actor, confirmedPreEntry == true)
    legs[actor], leg.state.ladderLeg = nil, nil
end

local function walkOnFloor(actor, square, intent)
    local move = U().copyShallow(intent)
    move.ladderApproach = true
    move.portal, move.followRecovery, move.movingFormation, move.interceptPosition = nil, nil, nil, nil
    move.goalCandidates, move.multiGoalFallback, move.stalledReturnReceipt = nil, nil, nil
    move.requireSameSquare, move.arrivalDistance, move.weaponReady = true, 0.45, false
    return Nav().request(actor, square, "walk", move)
end

local function preciseMove(actor, x, y, z, action, intent)
    local ax, ay = U().position(actor)
    if not ax then return false, "ladder_actor_unavailable" end
    return U().move(actor, "walk", {
        action = action, dx = x - ax, dy = y - ay,
        movementTarget = true, targetPosition = { x = x, y = y, z = z },
        targetKind = "world", movementArrivalTolerance = 0.075,
        movementTargetTtlMs = 650, direct = true, collisionValidated = true,
        continuousFollow = true, weaponReady = false, urgent = intent.urgent,
        supervisorToken = intent.supervisorToken,
    })
end

local exitOffsets = { {0,-1}, {1,0}, {0,1}, {-1,0} }
local function clearExit(actor, leg)
    local at, goal = point(actor), leg.goal
    if not at then return "ladder_landing_unavailable" end
    local best, score, preferred
    for _, offset in ipairs(exitOffsets) do
        local position = { x = at.x + offset[1], y = at.y + offset[2], z = at.z }
        local square = load(position)
        if square and Nav().campFireEdge(actor, U().squareOf(actor), square)
            and not U().movingBlocker(square, actor, { swept = true }) then
            local distance = at.z == goal.z and gap(position, goal) or 0
            -- Finish clearing a committed climb even if the camp was edited.
            -- Prefer marked space and leave the subsequent job to normal routing.
            local inside = not leg.intent.workCampOnly or SC.role("camp").isInside(square) == true
            if not best or inside and not preferred or inside == preferred and distance < score then
                best, score, preferred = position, distance, inside
            end
        end
    end
    if not best then return "ladder_landing_crowded" end
    preciseMove(actor, best.x + 0.5, best.y + 0.5, best.z, "clearing_ladder", leg.intent)
    return "clearing_ladder"
end

function Ladder.pulse(actor)
    local leg = legs[actor]
    if not leg or leg.phase == "approach" then return end
    local now = U().nowMs()
    Traffic().pulseLadder(actor, now)
    if leg.phase == "climbing" then
        local phase, reason, receipt = Native().poll(actor, now)
        if phase == "starting" or phase == "active" then
            if phase == "active" then leg.entered = true end
            leg.state.lastProgressAt = now
            leg.state.lastMovementReason = reason
            return true, reason or "climbing_ladder"
        end
        if not receipt and U().call(actor, "isCompanionVerticalClimbProtected") == true then
            return true, "climbing_ladder"
        end
        if phase ~= "completed" then ban(leg.state, leg.link, now) end
        if receipt then Native().reset(actor) end
        if phase ~= "completed" and not leg.entered and phase == "cancelled" then
            release(actor, leg, true)
            return
        end
        leg.phase = "exit"
    end
    if Traffic().ladderCleared(leg.link, actor) then
        release(actor, leg, false)
        leg.state.lastProgressAt = now
        leg.state.nextRepathAt = 0
        return
    end
    leg.state.lastProgressAt = now
    local reason = clearExit(actor, leg)
    leg.state.lastMovementReason = reason
    return true, reason
end

function Ladder.cancel(actor, reason)
    local leg = legs[actor]
    if not leg then return false end
    if leg.phase == "climbing" then
        local phase = Native().poll(actor, U().nowMs())
        if phase == "starting" then
            local cancelled = Native().cancel(actor, reason)
            if cancelled then
                Native().reset(actor)
                release(actor, leg, true)
                return false
            end
        end
        return true
    end
    if leg.phase == "exit" then return true end
    release(actor, leg, true)
    return false
end

function Ladder.status(actor)
    return legs[actor]
end

local function transientRefusal(reason)
    return reason == "ladder_danger_below" or reason == "ladder_danger_above"
        or reason == "ladder_danger_unassessed" or reason == "ladder_landing_occupied"
        or reason == "ladder_hands_full" or reason == "ladder_actor_busy"
        or reason == "ladder_footing_unavailable"
end

local function approach(actor, leg, source, intent, now, onDispatch)
    local entry = load(leg.entry)
    local current = entry and SC.Topology.ladderLink(entry, actor)
    if not current or current.key ~= leg.link.key then
        ban(leg.state, leg.link, now)
        release(actor, leg, true)
        return false, "ladder_link_changed"
    end
    leg.link = current
    if intent.workCampOnly and not acceptedLink(current, point(source), leg.goal, intent, leg.state, now) then
        release(actor, leg, true)
        return false, "ladder_outside_camp"
    end
    local reserved, queueReason, waitSquare = Traffic().reserveLadder(current, actor,
        { player = intent.player, groupParticipants = intent.groupParticipants, cohortKey = intent.cohortKey,
            ladderDown = leg.down, urgent = intent.urgent, action = intent.action }, now)
    if not reserved then
        if waitSquare and not U().sameSquare(source, waitSquare) then walkOnFloor(actor, waitSquare, intent)
        else U().stop(actor) end
        leg.deadline = now + APPROACH_MS
        return true, queueReason or "ladder_queued"
    end
    local safety = intent
    if intent.ladderRetreat then
        safety = U().copyShallow(intent)
        safety.ladderEscape = true
    end
    local safe, reason = Native().ladderSafety(actor, current, leg.down, safety)
    if safe ~= true then
        release(actor, leg, true)
        if not transientRefusal(reason) then ban(leg.state, current, now) end
        U().stop(actor)
        if reason == "ladder_danger_below" and leg.down and SC.role("nearbySpeech") and SC.role("nearbySpeech").sayNearPlayer then
            pcall(SC.role("nearbySpeech").sayNearPlayer, actor, "ladder.danger")
        end
        return transientRefusal(reason) and not intent.ladderRetreat, reason
    end
    if now > leg.deadline then
        ban(leg.state, current, now)
        release(actor, leg, true)
        return false, "ladder_approach_timeout"
    end
    if not U().sameSquare(source, entry) then
        local moved, moveReason = walkOnFloor(actor, entry, intent)
        return moved, moveReason or "approach_ladder"
    end
    local x, y, z = Native().ladderPose(current, leg.down)
    local ax, ay = U().position(actor)
    if not x or not ax then return false, "ladder_pose_unavailable" end
    if (x - ax)^2 + (y - ay)^2 > 0.13^2 then
        return preciseMove(actor, x, y, z, "approach_ladder", intent)
    end
    onDispatch(actor, leg.state)
    local start = U().copyShallow(intent)
    start.action = leg.down and "climb_down_ladder" or "climb_ladder"
    start.fromSquare, start.toSquare = entry, load(leg.exit)
    start.targetSquare, start.nextSquare = start.toSquare, start.toSquare
    start.ladderLink, start.nativeAffordance, start.weaponReady = current, "ladder", false
    start.ladderEscape = intent.ladderRetreat == true
    local moved, why = U().move(actor, "walk", start)
    if moved then
        Traffic().markLadderStarted(current, actor, entry, start.toSquare)
        leg.phase = "climbing"
        leg.state.lastProgressAt = now
        if SC.role("nearbySpeech") and SC.role("nearbySpeech").sayNearPlayer then
            pcall(SC.role("nearbySpeech").sayNearPlayer, actor, leg.down and "ladder.down" or "ladder.up")
        end
        return true, why or start.action
    end
    if why and type(why) == "string" and why:find("pending", 1, true) then return true, why end
    release(actor, leg, true)
    if not transientRefusal(why) then ban(leg.state, current, now) end
    if why == "ladder_hands_full" and SC.role("nearbySpeech") and SC.role("nearbySpeech").sayNearPlayer then
        pcall(SC.role("nearbySpeech").sayNearPlayer, actor, "ladder.hands")
    end
    return false, why or "ladder_action_rejected"
end

function Ladder.request(actor, state, source, goal, intent, now, onDispatch)
    if not Ladder.allowsIntent(intent) then return end
    local _, _, actorZ = U().position(actor)
    if not actorZ or math.abs(actorZ - math.floor(actorZ + .5)) > .05 then return end
    local from, to = point(source), point(goal)
    if not from or not to or from.z == to.z then
        if legs[actor] then Ladder.cancel(actor, "ladder_goal_changed") end
        return
    end
    local leg = legs[actor]
    if leg and (leg.entry.z ~= from.z or leg.exit.z ~= to.z or leg.intent.action ~= intent.action
        or gap(leg.goal, to) > RANGE^2) then
        Ladder.cancel(actor, "ladder_goal_changed")
        leg = nil
    end
    if not leg then
        local hint = intent.ladderLink or intent.portal and intent.portal.ladder
        local link
        if hint then
            local entry = ends(hint, from, to)
            local current = entry and SC.Topology.ladderLink(load(point(entry)), actor)
            if current and current.key == hint.key and acceptedLink(current, from, to, intent, state, now) then
                link = current
            elseif intent.ladderRetreat or intent.portal and intent.portal.kind == "ladder" then
                return false, "ladder_link_changed"
            end
        end
        if not link and SC.Topology.ladderCandidate(source) then
            local current = SC.Topology.ladderLink(source, actor)
            if acceptedLink(current, from, to, intent, state, now) then link = current end
        end
        link = link or nearbyKnown(actor, from, to, intent, state, now)
        if not link then
            local needsSearch = state.ladderSurvey ~= nil
                or (state.multiLevelFailureCount or 0) > 0
                or intent.workCampOnly and SC.role("camp") and not SC.role("camp").allowsFloorTransit(source, goal, intent)
                or intent.ladderExpedition and not state.nativeLease
            if not needsSearch then return end
            local pending
            link, pending = scan(actor, state, from, to, intent, now)
            if not link then
                if pending then return true, "searching_for_ladder" end
                return
            end
        end
        local entry, exit, down = acceptedLink(link, from, to, intent, state, now)
        if not entry then return end
        Ladder.remember(link)
        leg = { link = link, entry = point(entry), exit = point(exit), down = down,
            goal = to, intent = U().copyShallow(intent), phase = "approach",
            deadline = now + APPROACH_MS, state = state }
        legs[actor], state.ladderLeg = leg, leg
    else
        leg.goal = to
    end
    return approach(actor, leg, source, intent, now, onDispatch)
end

-- Long walking trips need a local waypoint on the new floor before their
-- ordinary streamed route planner can choose a leg toward a distant target.
function Ladder.expeditionWaypoint(actor, target, itinerary, discover, now)
    local source, to = point(actor), point(target)
    if not source or not to or source.z == to.z then return nil, false end
    local intent = { ladderExpedition = true, action = "ordered_move" }
    local span = math.sqrt(gap(source, to))
    local localTarget = to
    if span > RANGE then
        local scale = RANGE / span
        localTarget = { x = math.floor(source.x + (to.x - source.x) * scale),
            y = math.floor(source.y + (to.y - source.y) * scale), z = to.z }
    end
    local link = nearbyKnown(actor, source, localTarget, intent, Nav().peek(actor), now)
    local at = U().squareOf(actor)
    if not link and at and SC.Topology.ladderCandidate(at) then
        local current = SC.Topology.ladderLink(at, actor)
        if acceptedLink(current, source, localTarget, intent, Nav().peek(actor), now) then link = current end
    end
    local pending
    if not link and discover then link, pending = scan(actor, itinerary, source, localTarget, intent, now) end
    if not link then return nil, pending end
    local _, exit = ends(link, source, localTarget)
    if not exit then return nil, false end
    Ladder.remember(link)
    return point(exit), false
end

function Ladder.retreatTarget(actor, snapshot)
    local danger = snapshot and snapshot.nearestThreat
    if not danger or type(danger.x) ~= "number" or type(danger.y) ~= "number" then return end
    local source = U().squareOf(actor)
    local from = point(source)
    if not from then return end
    local now, state = U().nowMs(), Nav().peek(actor)
    local intent = { action = "retreat_ladder", ladderRetreat = true, ladderEscape = true,
        urgent = true, snapshot = snapshot }
    local best, cost
    for index = #known, 1, -1 do
        local row = known[index]
        if row.bottom.z == from.z and gap(row.bottom, from) <= 8^2 then
            local destination = load(row.top)
            local link = destination and SC.Topology.ladderLink(load(row.bottom), actor)
            local distance = gap(row.bottom, from)
            if link and (not cost or distance < cost)
                and gap(row.bottom, danger) + 1 >= gap(from, danger)
                and acceptedLink(link, from, row.top, intent, state, now)
                and Native().ladderSafety(actor, link, false, intent) then
                best, cost = link, distance
            end
        end
    end
    if best then return best.top, best end
end

function Ladder.reset()
    known, scanFrame, scanCount = {}, nil, 0
    legs = setmetatable({}, { __mode = "k" })
end

return Ladder
