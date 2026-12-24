-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local FolkMoves = {}
SC.FolkMoves = FolkMoves

local PAUSE_MS = 20000
local ARRIVAL = 0.22
local ROOM_OFFSETS = {
    { 0, 0 }, { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 },
    { 1, 1 }, { -1, 1 }, { -1, -1 }, { 1, -1 },
}
local LANDMARK_OFFSETS = { { 0, 0 }, { 3, 0 }, { 0, 3 }, { -3, 0 }, { 0, -3 } }

local function groupStory(group)
    return type(group) == "table" and group.oddball or nil
end

local function spawnPost(story)
    return story and story.site and story.site.spawn
end

local function intentFor(mode, storyFor, snapshot, group)
    if not storyFor(group) then return nil end
    if group.standing == "Hostile" then
        return { mode = "hostile", priority = 110 }
    end
    local threats = type(snapshot) == "table"
        and (tonumber(snapshot.threatCount) or #(snapshot.threats or {})) or 0
    if threats > 0 then return { mode = "zombie_defense", priority = 18 } end
    return { mode = mode, priority = 30 }
end

local function liveNativePath(nav, actor)
    local route = nav.peek and nav.peek(actor)
    local lease = route and route.nativeLease
    return lease ~= nil and (lease.expires == nil or lease.expires > SC.GameplayUtil.nowMs())
end

local function holdPost(actor, post, settings, exactSquare)
    if not post then return true, settings.missingReason end
    local utility = SC.GameplayUtil
    local x, y, z = utility.position(actor)
    if not exactSquare and x and z == (post.z or 0)
        and (x - post.x) ^ 2 + (y - post.y) ^ 2 <= 2.25 then
        return true, settings.arrivedReason
    end
    local square = utility.gridSquare(post.x, post.y, post.z or 0)
    if not square then return true, settings.unloadedReason end
    local nav = SC.Navigation
    if not nav or type(nav.request) ~= "function" then return false, "navigation_unavailable" end
    -- Velma's existing requests allow Navigation to maintain and finish its
    -- own lease. New styles can leave an already running native path alone.
    if not settings.stockRoutePolling and liveNativePath(nav, actor) then
        return true, "folk_route_in_progress"
    end
    if exactSquare then
        return nav.request(actor, square, "walk", {
            action = "faction_home", requireSameSquare = true, arrivalDistance = 0.5 })
    end
    return nav.request(actor, square, "walk", { action = "faction_home", arrivalDistance = 1.5 })
end

local function inArea(square, room)
    if not square then return false end
    local current, known = SC.GameplayUtil.call(square, "getRoom")
    return known and current == room
end

local function stopsFor(actorSquare, post, center, room, offsets)
    local utility = SC.GameplayUtil
    local stops = {}
    for _, offset in ipairs(offsets) do
        local x, y, z = post.x + offset[1], post.y + offset[2], post.z or 0
        local square = utility.gridSquare(x, y, z)
        if inArea(square, room) and (square == actorSquare or utility.isClearActorSpawnSquare(square)) then
            stops[#stops + 1] = { square = square, x = x + 0.5, y = y + 0.5, z = z }
            if #stops == 4 then break end
        end
    end
    return {
        center = center, room = room, stops = stops, lastIndex = 0,
        resumeAt = utility.nowMs() + PAUSE_MS,
        segment = { squareAdmission = function(square) return inArea(square, room) end },
    }
end

local function atStop(x, y, z, stop)
    return z == stop.z and (x - stop.x) ^ 2 + (y - stop.y) ^ 2 <= ARRIVAL ^ 2
end

local function pickStop(actor, x, y, z, state, nav)
    for offset = 1, #state.stops do
        local index = (state.lastIndex + offset - 1) % #state.stops + 1
        local stop = state.stops[index]
        if not atStop(x, y, z, stop) and SC.GameplayUtil.isClearActorSpawnSquare(stop.square)
            and nav.openSegment(actor, stop.x, stop.y, stop.z, state.segment) then
            state.lastIndex = index
            return stop
        end
    end
end

local function pause(state, now)
    state.target, state.resumeAt = nil, now + PAUSE_MS
end

local function walkShortLeg(actor, state, x, y, z, now, nav, settings)
    local utility = SC.GameplayUtil
    local stop = state.target
    if stop then
        if atStop(x, y, z, stop) then
            pause(state, now)
            utility.stop(actor)
            return true, settings.mode .. "_paused"
        end
        if not nav.openSegment(actor, stop.x, stop.y, stop.z, state.segment) then
            pause(state, now)
            utility.stop(actor)
            return true, settings.mode .. "_blocked"
        end
    else
        if now < state.resumeAt then return true, settings.mode .. "_paused" end
        stop = pickStop(actor, x, y, z, state, nav)
        if not stop then
            pause(state, now)
            return true, settings.mode .. "_no_open_stop"
        end
        state.target = stop
    end
    -- Sustain only the fixed, checked leg while the body turns and walks.
    -- This direct path never gives the general pathfinder a way out of the area.
    local walked, reason = utility.move(actor, "walk", {
        action = settings.mode, dx = stop.x - x, dy = stop.y - y,
        targetPosition = stop, movementTarget = true, movementArrivalTolerance = 0.15,
        movementTargetTtlMs = 750, collisionValidated = true, continuousFollow = true,
    })
    if walked ~= true then pause(state, now) end
    return walked, reason
end

local function loopUpdate(actor, post, states, settings)
    if not post then return true, settings.missingReason end
    local utility = SC.GameplayUtil
    local center = utility.gridSquare(post.x, post.y, post.z or 0)
    if not center then return true, settings.unloadedReason end
    local room, known = utility.call(center, "getRoom")
    -- A placed home's pace walks the room at the home square, or outdoors
    -- the small landmark round around it.
    local indoors, offsets = settings.indoors, settings.offsets
    if settings.anyArea and known then
        indoors = room ~= nil
        offsets = indoors and ROOM_OFFSETS or LANDMARK_OFFSETS
    end
    if not known or (room ~= nil) ~= indoors then return true, settings.unloadedReason end
    local current = utility.squareOf(actor)
    local x, y, z = utility.position(actor)
    if not current or x == nil then return false, "folk_position_unavailable" end
    local now = utility.nowMs()
    local state = states[actor]
    if not inArea(current, room) or z ~= (post.z or 0)
        or (not indoors and (x - post.x) ^ 2 + (y - post.y) ^ 2 > 36) then
        if state then pause(state, now) end
        return holdPost(actor, post, settings, true)
    end
    local nav = SC.Navigation
    if not nav or type(nav.openSegment) ~= "function" then return false, "navigation_unavailable" end
    if liveNativePath(nav, actor) then return true, "folk_route_in_progress" end
    if not state or state.center ~= center or state.room ~= room then
        state = stopsFor(current, post, center, room, offsets)
        states[actor] = state
    end
    return walkShortLeg(actor, state, x, y, z, now, nav, settings)
end

local function landmarkSite(square, player, allowSeen)
    local oddballs = SC.Oddballs
    if not oddballs or type(oddballs.findRoamerLandmark) ~= "function" then return nil end
    return oddballs.findRoamerLandmark(player, nil, false, nil, square, allowSeen)
end

local function roadsideSite(square, player, allowSeen)
    local oddballs = SC.Oddballs
    if not oddballs or type(oddballs.roadsidePost) ~= "function" then return nil end
    return oddballs.roadsidePost(square, player, allowSeen)
end

local styles = {
    post = {},
    pace = { offsets = ROOM_OFFSETS, indoors = true },
    landmark = { offsets = LANDMARK_OFFSETS, indoors = false, siteFor = landmarkSite },
    roadside = { siteFor = roadsideSite, arrivedReason = "waiting_roadside" },
}

-- Internal LF-owned factory. The API adapter chooses a style and wraps
-- authored dialogue separately from the native movement callbacks.
function FolkMoves.style(name, options)
    local style = styles[name]
    if not style then return nil, "unknown_folk_move" end
    options = options or {}
    local storyFor = options.story or groupStory
    local postFor = options.post or function(group) return spawnPost(storyFor(group)) end
    local settings = {
        mode = options.mode or ("folk_" .. name),
        missingReason = options.missingReason or "folk_post_unavailable",
        unloadedReason = options.unloadedReason or "folk_post_unloaded",
        arrivedReason = options.arrivedReason or style.arrivedReason or "at_folk_post",
        stockRoutePolling = options.stockRoutePolling == true,
        offsets = style.offsets, indoors = style.indoors, anyArea = options.anyArea == true,
    }
    local states = settings.offsets and setmetatable({}, { __mode = "k" }) or nil
    return {
        intentFor = function(actor, player, snapshot, group)
            return intentFor(settings.mode, storyFor, snapshot, group)
        end,
        update = function(actor, player, runtime, intent, group)
            if not intent or intent.mode ~= settings.mode then return false end
            local post = postFor(group)
            if states then return loopUpdate(actor, post, states, settings) end
            return holdPost(actor, post, settings)
        end,
        siteFor = style.siteFor,
    }
end

return FolkMoves
