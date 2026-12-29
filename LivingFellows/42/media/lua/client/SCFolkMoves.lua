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
-- Route style (Q6c). A leg has the time limit of an add-on's moveTo
-- leg; a stop's line is heard within 16 m on the same floor, at most once
-- every 10 game minutes per stop (user, 2026-12-24). After 5 s without an
-- update (a fight, a talk) the round goes on from the nearest point; with
-- every point skipped in a row the Folk holds the home for 30 s.
local ROUTE_ARRIVAL, ROUTE_ARRIVED = 1.0, 1.25
local ROUTE_HEARING, ROUTE_LINE_GAP_HOURS = 16, 10 / 60
local ROUTE_RESUME_GAP_MS, ROUTE_REST_MS, ROUTE_NAV_FAILURES = 5000, 30000, 3
local LEG_BASE_MS, LEG_PER_METER_MS, LEG_MAX_MS = 30000, 1500, 300000
local EMOTE_TRY_MS, EMOTE_HOLD_MS = 3000, 2500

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

-- engine: the route style's walk home (off hours, or resting from a round
-- with no usable point) is a short scripted walk for the game's pathfinder;
-- the stock styles keep LF's own search.
local function holdPost(actor, post, settings, exactSquare, engine)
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
            action = "faction_home", requireSameSquare = true, arrivalDistance = 0.5,
            engineRoute = engine == true or nil })
    end
    return nav.request(actor, square, "walk", { action = "faction_home", arrivalDistance = 1.5,
        engineRoute = engine == true or nil })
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

-- From the start of hour from until the start of hour to, wrapping past
-- midnight.
local function onHours(hours)
    if not hours then return true end
    local time = type(getGameTime) == "function" and getGameTime() or nil
    local hour = time and tonumber((SC.GameplayUtil.call(time, "getTimeOfDay")))
    if hour == nil then return true end
    hour = math.floor(hour)
    if hours.from < hours.to then return hour >= hours.from and hour < hours.to end
    return hour >= hours.from or hour < hours.to
end

local function worldAgeHours()
    local time = type(getGameTime) == "function" and getGameTime() or nil
    return time and tonumber((SC.GameplayUtil.call(time, "getWorldAgeHours"))) or nil
end

-- On the point's floor: navigation's own 0.05 tolerance on a body's height.
local function onFloor(z, floor)
    return z ~= nil and math.abs(z - floor) <= 0.05
end

local function nearestPoint(points, x, y, z)
    local best, bestScore
    for index, point in ipairs(points) do
        local dx, dy = point.x + 0.5 - x, point.y + 0.5 - y
        local score = dx * dx + dy * dy + (onFloor(z, point.z) and 0 or 1000000)
        if not bestScore or score < bestScore then best, bestScore = index, score end
    end
    return best
end

local function playerHears(player, x, y, z)
    local utility = SC.GameplayUtil
    if not player or utility.isDead(player) then return false end
    local px, py, pz = utility.position(player)
    return px ~= nil and math.floor(pz or 0) == math.floor(z or 0)
        and (px - x) ^ 2 + (py - y) ^ 2 <= ROUTE_HEARING * ROUTE_HEARING
end

local function sayAtStop(actor, player, x, y, z, index, point, settings)
    if not point.say or not settings.say or not playerHears(player, x, y, z) then return end
    local age, last = worldAgeHours(), settings.lineClock[index]
    if not age or last ~= nil and age >= last and age - last < ROUTE_LINE_GAP_HOURS then return end
    local called, said = pcall(settings.say, actor, index, point.say)
    if called and said == true then settings.lineClock[index] = age end
end

local function skipPoint(actor, post, state, settings, index, reason, now)
    if not settings.skipped[index] then
        settings.skipped[index] = true
        local diagnostics = SC.Diagnostics
        if diagnostics and type(diagnostics.report) == "function" then
            diagnostics.report("oddballs", settings.folk or settings.mode, "placed Folk route point skipped",
                index .. " " .. tostring(reason))
        end
    end
    local count = #settings.route.points
    state.leg, state.failures = nil, 0
    state.index, state.skips = index % count + 1, (state.skips or 0) + 1
    if state.skips < count then return true, reason end
    -- No point usable: hold the home for a while, then start again.
    state.skips, state.restUntil = 0, now + ROUTE_REST_MS
    return holdPost(actor, post, settings, state.movePost ~= nil, true)
end

-- A stop: play its emote (retried briefly, as an add-on's moveTo stop does),
-- then its wait; false once it is over.
local function holdStop(actor, state, now)
    if not state.holdUntil then return false end
    if state.emotePending then
        local called, played = pcall(SC.Relationship.playEmote, actor, state.emotePending)
        if called and played == true then
            state.emotePending = nil
            state.holdUntil = math.max(state.holdUntil, now + EMOTE_HOLD_MS)
        elseif now >= state.emoteUntil then
            state.emotePending = nil
        end
    end
    if state.emotePending or now < state.holdUntil then return true end
    state.holdUntil = nil
    return false
end

local function arriveAt(actor, player, state, settings, index, point, x, y, z, now)
    local nav = SC.Navigation
    if nav and type(nav.cancel) == "function" then nav.cancel(actor, "folk_route_stop") end
    SC.GameplayUtil.stop(actor)
    state.leg, state.skips, state.failures, state.stopped = nil, 0, 0, true
    state.holdUntil = now + (point.wait or 0) * 1000
    if point.emote then state.emotePending, state.emoteUntil = point.emote, now + EMOTE_TRY_MS end
    sayAtStop(actor, player, x, y, z, index, point, settings)
    holdStop(actor, state, now)
    return true, "folk_route_arrived"
end

local function routeUpdate(actor, player, post, states, settings, moved)
    local route = settings.route
    if not post or not route then return true, settings.missingReason end
    local utility = SC.GameplayUtil
    local now = utility.nowMs()
    if not onHours(route.hours) then
        states[actor] = nil
        return holdPost(actor, post, settings, moved ~= nil, true)
    end
    local state = states[actor]
    if state and state.restUntil and now < state.restUntil then
        state.seenAt = now
        return holdPost(actor, post, settings, moved ~= nil, true)
    end
    local x, y, z = utility.position(actor)
    if x == nil then return false, "folk_position_unavailable" end
    local points = route.points
    if not state or state.restUntil or now - state.seenAt > ROUTE_RESUME_GAP_MS then
        state = { index = nearestPoint(points, x, y, z), skips = 0, failures = 0, movePost = moved }
        states[actor] = state
    end
    state.seenAt = now
    if holdStop(actor, state, now) then return true, "folk_route_waiting" end
    if state.stopped then
        state.stopped, state.index = nil, state.index % #points + 1
    end
    local index = state.index
    local point = points[index]
    local px, py = point.x + 0.5, point.y + 0.5
    local nav = SC.Navigation
    if onFloor(z, point.z) and (px - x) ^ 2 + (py - y) ^ 2 <= ROUTE_ARRIVED * ROUTE_ARRIVED then
        return arriveAt(actor, player, state, settings, index, point, x, y, z, now)
    end
    if not state.leg then
        state.leg = now + math.min(LEG_BASE_MS + LEG_PER_METER_MS * math.sqrt((px - x) ^ 2 + (py - y) ^ 2), LEG_MAX_MS)
    end
    local square = utility.gridSquare(point.x, point.y, point.z)
    if now >= state.leg then return skipPoint(actor, post, state, settings, index, "leg_timed_out", now) end
    if not square then return skipPoint(actor, post, state, settings, index, "point_unloaded", now) end
    if not nav or type(nav.request) ~= "function" then return false, "navigation_unavailable" end
    if liveNativePath(nav, actor) then return true, "folk_route_in_progress" end
    -- A leg stays inside the home's radius, a short scripted walk: the game's
    -- own pathfinder takes it (engineRoute), as a hitchhiker's walks do. LF's
    -- sliced search cost about 3.4 ms a call live and ran on nearly every
    -- update; the native lease still checks doors, hazards and progress.
    local walking, reason = nav.request(actor, square, "walk", {
        action = "faction_route", arrivalDistance = ROUTE_ARRIVAL, engineRoute = true })
    -- Navigation's own "arrived" is not taken as the stop: after a fight it
    -- may be walking to a recovery waypoint instead of the point (live, a stop
    -- counted 2.4 m short). Only the 1.25 m check above starts a stop.
    if walking == true then
        state.failures = 0
        return true, reason
    end
    state.failures = state.failures + 1
    if state.failures >= ROUTE_NAV_FAILURES then
        return skipPoint(actor, post, state, settings, index, reason or "no_path", now)
    end
    return true, reason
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
    route = { route = true },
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
    if style.route then
        -- Line clocks and skip reports belong to this Folk for the session,
        -- so a body made again on waking keeps them.
        settings.route, settings.say, settings.folk = options.route, options.say, options.folk
        settings.lineClock, settings.skipped = {}, {}
    end
    local states = (settings.offsets or style.route) and setmetatable({}, { __mode = "k" }) or nil
    return {
        intentFor = function(actor, player, snapshot, group)
            return intentFor(settings.mode, storyFor, snapshot, group)
        end,
        update = function(actor, player, runtime, intent, group)
            if not intent or intent.mode ~= settings.mode then return false end
            local control = SC.CompanionControl
            if control and control.updatePerson then
                local moving, reason = control.updatePerson(actor, runtime and runtime.snapshot, group)
                if moving ~= nil then
                    if states then states[actor] = nil end
                    return moving, reason
                end
            end
            -- A walk changes the post, never the house or the authored stops.
            -- Restart the round from the nearest stop, even for a short walk.
            local moved = group and group.oddball and group.oddball.movePost
            local post = moved or postFor(group)
            if style.route then
                local state = states[actor]
                if state and state.movePost ~= moved then states[actor] = nil end
                return routeUpdate(actor, player, post, states, settings, moved)
            end
            if moved then return holdPost(actor, post, settings, true) end
            if states then return loopUpdate(actor, post, states, settings) end
            return holdPost(actor, post, settings)
        end,
        siteFor = style.siteFor,
    }
end

return FolkMoves
