-- SPDX-License-Identifier: MIT
-- A deterministic route harness. Geometry, engine dispatch and the choke are
-- exercised separately with their actual implementations.
local SC = LivingFellows
local Ladder = SC.LadderNavigation

local function at(x, y, z)
    return { x = x, y = y, z = z }
end

local function same(a, b)
    return a and b and math.floor(a.x) == math.floor(b.x)
        and math.floor(a.y) == math.floor(b.y) and math.floor(a.z) == math.floor(b.z)
end

local bottom, top = at(15, 15, 0), at(15, 14, 2)
local link = { key = "test-ladder", bottom = bottom, top = top }
local clock, frame, cells, phase, reset, rejected, owned
local current, moved, calls, option, extraFloor
local actor = {}
local function fresh()
    Ladder.reset()
    clock, frame, cells = 1000, 1, 0
    phase, reset, rejected, owned = nil, 0, nil, false
    current, moved, calls, option, extraFloor = at(10.5, 15.5, 0), nil, {}, nil, false
    return {}, at(18, 14, 2)
end

SC.GameplayUtil = {
    position = function(p) if p == actor then p = current end; if p then return p.x, p.y, p.z end end,
    gridSquare = function(x, y, z)
        cells = cells + 1
        if same(at(x, y, z), bottom) then return bottom end
        if same(at(x, y, z), top) then return top end
        return at(x, y, z)
    end,
    copyShallow = function(value)
        local copy = {}
        for key, field in pairs(value) do copy[key] = field end
        return copy
    end,
    nowMs = function() return clock end,
    squareOf = function() return current end,
    sameSquare = same,
    movingBlocker = function() return false end,
    stop = function() calls[#calls + 1] = "stop"; return true end,
    call = function() return false end,
    move = function(_, _, intent)
        moved = intent
        if intent.action == "climb_ladder" or intent.action == "climb_down_ladder" then
            phase = "starting"
        elseif intent.targetPosition then
            current = intent.targetPosition
        end
        return true, intent.action
    end,
}
SC.Performance = { frameId = function() return frame end }
SC.Topology = {
    ladderCandidate = function(square) return same(square, bottom) or same(square, top) end,
    ladderLink = function(square)
        if same(square, bottom) or same(square, top) then return link end
    end,
    withReadBatch = function(fn) return fn() end,
}
SC.Navigation = {
    request = function(_, square, _, intent)
        assert(intent.ladderApproach and intent.requireSameSquare and not intent.portal)
        calls[#calls + 1] = square
        return true, "same_floor_approach"
    end,
    peek = function() return nil end,
    campFireEdge = function() return true end,
}
SC.BaseLife = {
    isInside = function(square) return extraFloor or square.z == 0 end,
    allowsFloorTransit = function(_, _, _, edge) return edge == link end,
}
SC.provideRole("camp", "BaseLife")
SC.NavTraffic = {
    reserveLadder = function(_, _, intent)
        option = intent
        if rejected then return false, "ladder_waiting", at(13, 13, current.z) end
        owned = true
        return true
    end,
    markLadderStarted = function() assert(owned) end,
    pulseLadder = function() return owned end,
    releaseLadder = function() owned = false end,
    ladderCleared = function() return not same(current, top) and not same(current, bottom) end,
}
SC.NativeTraversalActions = {
    ladderPose = function(_, down)
        if down then return 15.5, 14.7, 2 end
        return 15.5, 15.5, 0
    end,
    ladderSafety = function(_, _, _, intent)
        if intent.snapshot and intent.snapshot.danger and not intent.ladderEscape then
            return false, "ladder_danger_below"
        end
        return true
    end,
    poll = function() return phase, phase, phase and {} end,
    reset = function() reset = reset + 1; phase = nil end,
    cancel = function() return phase == "starting" end,
}
local function request(state, goal, order)
    return Ladder.request(actor, state, current, goal, order, clock, function() end)
end

do
    local state, goal = fresh()
    local intent = { action = "follow_formation", portal = { kind = "ladder", ladder = link },
        groupParticipants = { actor }, cohortKey = "crew" }
    assert(request(state, goal, intent))
    assert(calls[#calls] == bottom and owned and option.groupParticipants[1] == actor)
    current = at(15.5, 15.5, 0)
    assert(request(state, goal, intent) and moved.action == "climb_ladder")
    assert(Ladder.pulse(actor) and state.ladderLeg.phase == "climbing")
    phase = "active"
    assert(Ladder.pulse(actor) and Ladder.cancel(actor, "changed_order"))
    assert(owned and reset == 0)
    current, phase = at(15.5, 14.5, 2), "completed"
    assert(Ladder.pulse(actor) and moved.action == "clearing_ladder" and reset == 1)
    assert(Ladder.pulse(actor) == nil and Ladder.status(actor) == nil and not owned)
end

do
    local state = fresh()
    current = at(15.5, 14.5, 2)
    local intent = { action = "ordered_move", ladderOrder = true, ladderLink = link, snapshot = { danger = true } }
    local ok, reason = request(state, at(15, 15, 0), intent)
    assert(ok and reason == "ladder_danger_below" and not owned and moved == nil)
    intent.snapshot = {}
    assert(request(state, at(15, 15, 0), intent) and moved.action == "approach_ladder")
    assert(math.abs(current.y - 14.7) < 0.01)
    assert(request(state, at(15, 15, 0), intent) and moved.action == "climb_down_ladder")
    assert(Ladder.cancel(actor, "new_order") == false and not owned and state.ladderLeg == nil)
end

do
    local state, goal = fresh()
    local intent = { action = "ordered_move", ladderOrder = true }
    assert(request(state, goal, intent) == nil and cells == 0, "ordinary stairs should get the first attempt")
    state.multiLevelFailureCount = 1
    local ok, reason = request(state, goal, intent)
    assert(ok and reason == "searching_for_ladder" and cells == 48, "one bounded slice")
    assert(request(state, goal, intent) and cells == 48, "budget resets only on a new frame")
    for _ = 1, 9 do
        frame = frame + 1
        request(state, goal, intent)
        if state.ladderLeg then break end
    end
    assert(state.ladderLeg and calls[#calls] == bottom, "bounded discovery never chose an unloaded ladder")
end

do
    local state, goal = fresh()
    local intent = { action = "camp_work", workCampOnly = true, ladderLink = link }
    assert(request(state, goal, intent) ~= false and not owned, "camp must not cross an unmarked floor")
    extraFloor = true
    assert(request(state, goal, intent) and owned)
    local _, bad = request(state, goal, { action = "camp_work", workCampOnly = true, draggingBody = true })
    assert(not bad, "corpse dragging cannot own a ladder move")
    extraFloor = false
    local ok, reason = request(state, goal, intent)
    assert(ok == false and reason == "ladder_outside_camp" and not owned,
        "unmarking the far floor releases an undispatched ladder")
    extraFloor = true
    current = at(15.5, 15.5, 0)
    assert(request(state, goal, intent) and moved.action == "climb_ladder")
    extraFloor = false
    current, phase = at(15.5, 14.5, 2), "completed"
    assert(Ladder.pulse(actor) and moved.action == "clearing_ladder",
        "an actor already on a ladder clears the landing even if camp changes")
    assert(not Ladder.pulse(actor) and not owned, "camp edits cannot hold an empty ladder")
end

do
    fresh()
    Ladder.remember(link)
    assert(Ladder.retreatTarget(actor, { nearestThreat = at(16, 15, 0) }) == nil)
    assert(Ladder.retreatTarget(actor, { nearestThreat = at(6, 15, 0) }) == top)
    local waypoint = Ladder.expeditionWaypoint(actor, at(500, 14, 2), {}, false, clock)
    assert(waypoint and same(waypoint, top), "a distant trip needs a loaded cross-floor waypoint")
end

print("LADDER_ROUTE_PASS sharing cancellation danger discovery camp flee expedition")
