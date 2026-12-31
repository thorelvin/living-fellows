-- SPDX-License-Identifier: MIT
-- Map streets guide the next loaded leg; Navigation alone moves the actor.
LivingFellows = LivingFellows or {}
local SC = LivingFellows
SC.ExpeditionRoute = SC.ExpeditionRoute or {}
local Route = SC.ExpeditionRoute
local planningQueries
local MAX_REUSED_QUERIES = 24
local PREPARED_ORIGIN_REACH = 12
local LOCAL_ENTRY_CHECK = 45
local FAST_ENTRY_MAX_STEPS = 8
local ENTRY_JOIN_REACH = 4
local MAX_ROAD_ATTACHMENT = 100

local function routeWorld()
    return type(getWorld) == "function" and getWorld() or nil
end

-- A synchronous launch or boarding transition may check the exact same road
-- query several times. Store only the native answer, never the live car/actor
-- admission or a route table a caller can modify. The scope ends on error too.
function Route.withPreparation(preparation, callback, ...)
    if planningQueries then return callback(...) end
    planningQueries = preparation
    preparation.currentSource = nil
    local ok, first, second, third, fourth = pcall(callback, ...)
    planningQueries = nil
    if not ok then error(first, 0) end
    return first, second, third, fourth
end

function Route.withQueryReuse(callback, ...)
    if planningQueries then return callback(...) end
    return Route.withPreparation({}, callback, ...)
end

function Route.newLaunchPreparation()
    return { async = true, entries = {} }
end

function Route.isPreparingLaunch()
    return planningQueries and planningQueries.async == true
end

function Route.prepareLaunchView(actor, sqlId)
    if not Route.isPreparingLaunch() or not SC.ViewSession.prepareClaim then return true end
    if planningQueries.viewActor and planningQueries.viewActor ~= actor
        and SC.ViewSession.cancelPreparedClaim then
        SC.ViewSession.cancelPreparedClaim("expedition", planningQueries.viewActor)
    end
    planningQueries.viewActor = actor
    local ready, reason = SC.ViewSession.prepareClaim("expedition", actor, sqlId)
    if not ready and reason == "companion_view_lighting_pending" then
        planningQueries.pending = { kind = "view" }
    end
    return ready, reason
end

local function resetNativeQueries(preparation)
    if preparation.nativeId then
        SC.Call.static(preparation.bridge, "endRoadPreparation", preparation.nativeId)
    end
    for index = #preparation, 1, -1 do preparation[index] = nil end
    preparation.entries = {}
    preparation.nativeId, preparation.api, preparation.bridge = nil, nil, nil
    preparation.world, preparation.currentSource = nil, nil
end

function Route.cancelLaunchPreparation(preparation)
    resetNativeQueries(preparation)
    if preparation.viewActor and SC.ViewSession and SC.ViewSession.cancelPreparedClaim then
        SC.ViewSession.cancelPreparedClaim("expedition", preparation.viewActor)
    end
    preparation.viewActor, preparation.pending, preparation.entryRebased = nil, nil, nil
end

local function bridgeHas(bridge, name)
    local ok, member = pcall(function() return bridge[name] end)
    return ok and member ~= nil
end

local function copyAnswer(source)
    local result = {}
    for key, value in pairs(source) do result[key] = value end
    return result
end

local function findRoadAnswer(request)
    if not planningQueries then return nil end
    for index = #planningQueries, 1, -1 do
        local query = planningQueries[index]
        if query.api == request.api and query.bridge == request.bridge
            and query.world == request.world and query.actor == request.actor
            and query.tx == request.tx and query.ty == request.ty
            and query.circles == request.circles and query.ax == request.ax
            and query.ay == request.ay and query.radius == request.radius then
            local dx, dy = query.x - request.x, query.y - request.y
            if (dx == 0 and dy == 0) or request.actor ~= nil
                and dx * dx + dy * dy <= PREPARED_ORIGIN_REACH^2 then
                return copyAnswer(query.answer), query
            end
        end
    end
end

local function roadQuery(api, bridge, x, y, target, avoidance, circlesText, actor, world)
    return {
        api = api, bridge = bridge, world = world, actor = actor,
        x = x, y = y, tx = target.x, ty = target.y,
        ax = avoidance and avoidance.x, ay = avoidance and avoidance.y,
        radius = avoidance and avoidance.radius, circles = circlesText or "",
    }
end

local function rememberAnswer(preparation, query, answer)
    if #preparation >= MAX_REUSED_QUERIES then table.remove(preparation, 1) end
    query.answer = copyAnswer(answer)
    preparation[#preparation + 1] = query
end

local function nativeSourceCurrent(preparation, api, bridge, world)
    if preparation.api ~= api or preparation.bridge ~= bridge or preparation.world ~= world then return false end
    if preparation.currentSource == nil then
        local called, current = SC.Call.static(bridge, "roadPreparationIsCurrent",
            preparation.nativeId, api)
        preparation.currentSource = called and current == true
    end
    return preparation.currentSource
end

local function queueRoad(preparation, query)
    preparation.pending = { kind = "road", query = query }
end

local function rememberEntry(preparation, entry)
    if #preparation.entries >= MAX_REUSED_QUERIES then table.remove(preparation.entries, 1) end
    preparation.entries[#preparation.entries + 1] = entry
end

-- Advance one native or loaded-grid planning slice. Retrying the public
-- dispatch remains the caller's responsibility after the pending result settles.
function Route.advanceLaunchPreparation(preparation, budgetMs)
    local pending = preparation.pending
    if not pending then return true end
    if pending.kind == "road" then
        local query = pending.query
        local api = SC.Factions and SC.Factions.streetDataApi
            and SC.Factions.streetDataApi() or nil
        if api ~= query.api or routeWorld() ~= query.world
            or rawget(_G, "SCBridge") ~= query.bridge then
            resetNativeQueries(preparation)
        else
            if not preparation.nativeId then
                local called, id = SC.Call.static(query.bridge, "beginRoadPreparation", api)
                if called and type(id) == "number" and id > 0 then
                    preparation.nativeId, preparation.api, preparation.bridge = id, api, query.bridge
                    preparation.world = query.world
                end
            end
            if not preparation.nativeId then
                return true, "road_bridge_failed"
            end
            local circles = query.circles
            if query.radius then
                circles = tostring(query.ax)..","..tostring(query.ay)..","..tostring(query.radius)
            end
            local answer = {}
            local called, accepted = SC.Call.static(query.bridge, "pollRoadPreparation",
                preparation.nativeId, api, query.x, query.y, query.tx, query.ty, circles, answer)
            if not called or accepted ~= true then
                return true, "road_bridge_failed"
            end
            if answer.status == "PENDING" then return false end
            if answer.reason == "street_source_changed" then
                resetNativeQueries(preparation)
            elseif answer.status == "DATA_NOT_READY" and answer.reason ~= "street_data_pending" then
                return true, answer.status
            else
                rememberAnswer(preparation, query, answer)
            end
        end
    elseif pending.kind == "entry" then
        local entry = pending.entry
        if entry.world == routeWorld() and SC.GameplayUtil.isSquareFree(entry.destination) then
            if budgetMs and entry.job and entry.job.options then
                entry.job.options.sliceBudgetMs = math.min(2, budgetMs)
            end
            local status, path = SC.Navigation.resumeBoundedPathSearch(entry.job, 96)
            if status == "pending" then return false end
            entry.path, entry.job = path, nil
            rememberEntry(preparation, entry)
        end
    end
    preparation.pending = nil
    return true
end

local function distance(x, y, point)
    return math.sqrt((x - point.x)^2 + (y - point.y)^2)
end

local function parseGeometry(value)
    if type(value) ~= "string" or #value > 65536 then return nil end
    local points = {}
    for item in string.gmatch(value, "[^;]+") do
        local sx, sy, widthText, junctionText, street =
            item:match("^([^,]+),([^,]+),([^,]+),([^,]+),(.*)$")
        if sx == nil then
            sx, sy, street = item:match("^([^,]+),([^,]+),(.*)$")
        end
        local x, y = tonumber(sx), tonumber(sy)
        local width = widthText and tonumber(widthText) or 0
        if not x or not y or x ~= x or y ~= y
            or x < 0 or y < 0 or x > 30000 or y > 30000
            or not width or width ~= width or width < 0 or width > 64
            or (junctionText ~= nil and junctionText ~= "0"
                and junctionText ~= "1")
            or not street or #street > 128 then return nil end
        points[#points + 1] = { x = x, y = y, street = street,
            width = width, junction = junctionText == "1" }
        if #points > 512 then return nil end
    end
    if #points < 2 then return nil end
    -- Break a long mapped street into bounded lane runs. Original junctions
    -- remain explicit centerline points; inserted anchors are ordinary road.
    local expanded = { points[1] }
    for index = 2, #points do
        local first, last = points[index - 1], points[index]
        local dx, dy = last.x - first.x, last.y - first.y
        local length = math.sqrt(dx * dx + dy * dy)
        if last.width >= 6 and length > 48 then
            local runs = math.ceil(length / 36)
            if #expanded + runs + (#points - index) <= 512 then
                for part = 1, runs - 1 do
                    local t = part / runs
                    expanded[#expanded + 1] = {
                        x = first.x + dx * t, y = first.y + dy * t,
                        street = last.street, width = last.width,
                        junction = false,
                    }
                end
            end
        end
        expanded[#expanded + 1] = last
    end
    return expanded
end

local function segmentDistance(x, y, first, last)
    local dx, dy = last.x - first.x, last.y - first.y
    local lengthSq = dx * dx + dy * dy
    local t = lengthSq > 0 and math.max(0, math.min(1,
        ((x - first.x) * dx + (y - first.y) * dy) / lengthSq)) or 0
    return math.sqrt((x - first.x - t * dx)^2
        + (y - first.y - t * dy)^2)
end

local function validAvoidance(value)
    return type(value) == "table"
        and type(value.x) == "number" and value.x == value.x
        and type(value.y) == "number" and value.y == value.y
        and type(value.radius) == "number" and value.radius == value.radius
        and value.x >= 0 and value.x <= 30000
        and value.y >= 0 and value.y <= 30000
        and value.radius >= 4 and value.radius <= 32
end

function Route.enabled()
    return SC.Config and SC.Config.get("expeditionRoadRoutingEnabled") == true
end

-- This is called only for review/dispatch and return replanning, never from a
-- frame tick. The native router returns a bounded geometry and explicit status.
local function plan(actor, target, continuingMission, avoidance, circlesText, circles, origin)
    if not Route.enabled() and continuingMission ~= true then
        return nil, "road_routing_unavailable"
    end
    if (actor == nil and origin == nil) or type(target) ~= "table" or target.z ~= 0 then
        return nil, "invalid_road_target"
    end
    local x, y, z
    if origin ~= nil then
        x, y, z = tonumber(origin.x), tonumber(origin.y), tonumber(origin.z)
    else
        x, y, z = SC.GameplayUtil.position(actor)
    end
    if x == nil or y == nil or z ~= 0 then
        return nil, "road_source_unavailable"
    end
    local api = SC.Factions and SC.Factions.streetDataApi
        and SC.Factions.streetDataApi() or nil
    if api == nil then return nil, "DATA_NOT_READY" end
    local bridge = type(_G) == "table" and rawget(_G, "SCBridge") or nil
    if bridge == nil or SC.Call == nil then
        return nil, "road_bridge_unavailable"
    end
    if avoidance ~= nil and not validAvoidance(avoidance) then
        return nil, "invalid_road_avoidance"
    end
    local preparation = planningQueries and planningQueries.async and planningQueries or nil
    if preparation and preparation.pending then return nil, "DATA_NOT_READY" end
    local world = preparation and routeWorld() or nil
    if preparation and preparation.nativeId and #preparation > 0
        and not nativeSourceCurrent(preparation, api, bridge, world) then
        resetNativeQueries(preparation)
    end
    local walking = preparation and origin == nil and actor or nil
    local request = roadQuery(api, bridge, x, y, target, avoidance, circlesText, walking, world)
    local result, prepared = findRoadAnswer(request)
    if not result and preparation and bridgeHas(bridge, "beginRoadPreparation") then
        queueRoad(preparation, request)
        return nil, "DATA_NOT_READY"
    end
    if not result then
        result = {}
        local called, accepted
        if circlesText ~= nil then
            called, accepted = SC.Call.static(bridge,
                "planRoadRouteAvoidingAll", api, x, y, target.x, target.y, circlesText, result)
        elseif avoidance ~= nil then
            called, accepted = SC.Call.static(bridge,
                "planRoadRouteAvoiding", api, x, y, target.x, target.y,
                avoidance.x, avoidance.y, avoidance.radius, result)
        else
            called, accepted = SC.Call.static(bridge, "planRoadRoute", api,
                x, y, target.x, target.y, result)
        end
        if not called or accepted ~= true then return nil, "road_bridge_failed" end
        if result.status == "READY" and planningQueries then
            rememberAnswer(planningQueries, request, result)
        end
    end
    if result.status ~= "READY" then
        return nil, result.status or "road_plan_failed", result
    end
    local points = parseGeometry(result.geometry)
    if not points then return nil, "road_geometry_invalid", result end
    local fingerprint = result.fingerprint
    if type(fingerprint) ~= "string" or #fingerprint > 32 then
        return nil, "road_fingerprint_invalid", result
    end
    local route = {
        points = points, index = 1, fingerprint = fingerprint,
        roadLength = tonumber(result.roadLength) or 0,
        inferredJunctions = tonumber(result.inferredJunctions) or 0,
        elapsedMs = tonumber(result.elapsedMs) or 0,
        goal = { x = target.x, y = target.y, z = target.z },
        avoidance = avoidance and { x = avoidance.x, y = avoidance.y,
            radius = avoidance.radius } or nil,
        avoidances = circles,
    }
    if walking then
        -- A prepared graph answer belongs to this actor and query. Its road
        -- geometry can be reused, but Review and Send need a current entry.
        local first = points[1]
        if prepared and (prepared.x ~= x or prepared.y ~= y) then
            local currentGap = distance(x, y, first)
            if currentGap > MAX_ROAD_ATTACHMENT
                or currentGap > LOCAL_ENTRY_CHECK
                    and distance(prepared.x, prepared.y, first) <= LOCAL_ENTRY_CHECK then
                queueRoad(preparation, request)
                return nil, "DATA_NOT_READY"
            end
        end
        local ready, reason = Route.verifyEntry(route, walking, prepared and request or nil)
        if not ready then return nil, reason end
    end
    return route, nil, result
end

function Route.plan(actor, target, continuingMission, avoidance)
    return plan(actor, target, continuingMission, avoidance)
end

-- Review and dispatch must route from the selected car's actual centre. The
-- leader may be upstairs or far from the parking area; moving an actor to
-- preview a route would alter the game world.
function Route.planFromPoint(origin, target, continuingMission)
    if type(origin) ~= "table" then return nil, "road_source_unavailable" end
    return plan(nil, target, continuingMission, nil, nil, nil, origin)
end

function Route.planAvoidingAll(actor, target, circles, origin)
    if type(circles) ~= "table" or #circles > 8 then return nil, "invalid_road_avoidance" end
    local parts, copied = {}, {}
    for key, circle in pairs(circles) do
        if type(key) ~= "number" or key % 1 ~= 0 or key < 1 or key > #circles
            or not validAvoidance(circle) then return nil, "invalid_road_avoidance" end
    end
    for _, circle in ipairs(circles) do
        copied[#copied + 1] = { x = circle.x, y = circle.y, radius = circle.radius }
        parts[#parts + 1] = string.format("%.2f,%.2f,%.2f", circle.x, circle.y, circle.radius)
    end
    return plan(actor, target, true, nil, table.concat(parts, ";"), copied, origin)
end

-- Use the leader's fresh visual contacts. A horde elsewhere in sight need not
-- divert a road journey; one contact must be near the road section ahead.
function Route.visibleHorde(route, actor, snapshot, livingCount, now, maxThreats)
    if type(route) ~= "table" or type(route.points) ~= "table"
        or type(route.index) ~= "number" or route.index > #route.points
        or type(snapshot) ~= "table" or snapshot.valid ~= true
        or type(snapshot.threats) ~= "table"
        or type(livingCount) ~= "number" or livingCount < 1
        or type(now) ~= "number"
        or type(snapshot.reflexTime) ~= "number"
        or now - snapshot.reflexTime < 0
        or now - snapshot.reflexTime > 2000 then return nil end
    local first = route.points[math.max(1, route.index - 1)]
    local last = route.points[route.index]
    local x, y = SC.GameplayUtil.position(actor)
    if x == nil or y == nil then return nil end
    if route.index <= 1 then
        first = { x = x, y = y }
    end
    if first == nil or last == nil then return nil end
    local dx, dy = last.x - first.x, last.y - first.y
    local lengthSq = dx * dx + dy * dy
    if lengthSq <= 0 then return nil end
    local progress = math.max(0, math.min(1,
        ((x - first.x) * dx + (y - first.y) * dy) / lengthSq))
    first = { x = first.x + dx * progress, y = first.y + dy * progress }
    local forwardX, forwardY = last.x - first.x, last.y - first.y
    if forwardX * forwardX + forwardY * forwardY <= 0 then return nil end
    local seen = {}
    for _, threat in ipairs(snapshot.threats) do
        if threat.visible == true and threat.obstructed ~= true
            and type(threat.x) == "number" and type(threat.y) == "number"
            and threat.x == threat.x and threat.y == threat.y
            and threat.x >= 0 and threat.x <= 30000
            and threat.y >= 0 and threat.y <= 30000
            and (threat.x - first.x) * forwardX
                + (threat.y - first.y) * forwardY >= 0 then
            seen[#seen + 1] = threat
        end
    end
    local threshold = tonumber(maxThreats) or livingCount * 3
    if #seen <= threshold then return nil end
    local cluster, bestGap
    -- A lone zombie beside the road must not mask a larger group a little
    -- farther along it. Test each road-near contact as a possible group center.
    for _, center in ipairs(seen) do
        local gap = segmentDistance(center.x, center.y, first, last)
        if gap <= 18 then
            local nearby = {}
            for _, threat in ipairs(seen) do
                if math.sqrt((threat.x - center.x)^2
                        + (threat.y - center.y)^2) <= 18 then
                    nearby[#nearby + 1] = threat
                end
            end
            if #nearby > threshold
                and (bestGap == nil or gap < bestGap) then
                cluster, bestGap = nearby, gap
            end
        end
    end
    -- The threshold belongs to the group on this road, not to unrelated
    -- contacts elsewhere in the leader's visual range.
    if cluster == nil then return nil end
    local x, y = 0, 0
    for _, threat in ipairs(cluster) do
        x, y = x + threat.x, y + threat.y
    end
    x, y = x / #cluster, y / #cluster
    local radius = 8
    for _, threat in ipairs(cluster) do
        radius = math.max(radius, math.sqrt((threat.x - x)^2
            + (threat.y - y)^2) + 5)
    end
    return { x = x, y = y, radius = math.min(24, radius),
        seen = #cluster }
end

-- Advance only when the leader reaches a street vertex. A source/exit access
-- leg may leave the street, but ordinary road legs aim at the next vertex.
function Route.target(route, actor, snapshot)
    if type(route) ~= "table" or type(route.points) ~= "table"
        or type(route.index) ~= "number" then return nil end
    local x, y = SC.GameplayUtil.position(actor)
    if x == nil or y == nil then return nil end
    if route.recoveryEntry then
        if distance(x, y, route.recoveryEntry) > 2 then return route.recoveryEntry end
        route.recoveryEntry = nil
    end
    local square = actor.getCurrentSquare and actor:getCurrentSquare() or nil
    local inside = square ~= nil and square.getRoom
        and square:getRoom() ~= nil
    while route.index <= #route.points
        and not inside
        and distance(x, y, route.points[route.index]) <= 4 do
        local reached = route.points[route.index]
        if reached.junction == true then
            local nextPoint = route.points[route.index + 1]
            route.passedJunction = {
                x = reached.x, y = reached.y, z = 0,
                street = nextPoint and nextPoint.street ~= ""
                    and nextPoint.street or reached.street,
            }
        end
        route.index = route.index + 1
        route.laneStage = nil
        route.laneIndex = nil
    end
    local point = route.points[route.index]
    if point then
        local previous = route.points[route.index - 1]
        if previous and (point.width or 0) >= 6 then
            local dx, dy = point.x - previous.x, point.y - previous.y
            local length = math.sqrt(dx * dx + dy * dy)
            if length >= 24 then
                route.laneChoices = route.laneChoices or {}
                if route.laneChoices[route.index] == nil then
                    route.laneChoices[route.index] =
                        type(ZombRand) == "function" and ZombRand(3) - 1
                        or math.random(3) - 2
                end
                local side = route.laneChoices[route.index]
                if side ~= 0 then
                    if route.laneIndex ~= route.index then
                        route.laneIndex, route.laneStage = route.index, 1
                    end
                    local offset = side * math.min(2.75,
                        point.width * 0.28, point.width * 0.5 - 1.25)
                    while route.laneStage <= 2 do
                        local fraction = route.laneStage == 1 and 0.22 or 0.78
                        local lane = {
                            x = previous.x + dx * fraction - dy / length * offset,
                            y = previous.y + dy * fraction + dx / length * offset,
                        }
                        local center = {
                            x = previous.x + dx * fraction,
                            y = previous.y + dy * fraction,
                        }
                        local towardThreat = false
                        for _, threat in ipairs(type(snapshot) == "table"
                                and snapshot.threats or {}) do
                            if threat.visible == true and threat.obstructed ~= true
                                and type(threat.x) == "number"
                                and type(threat.y) == "number"
                                and distance(lane.x, lane.y, threat) < 12
                                and distance(lane.x, lane.y, threat)
                                    < distance(center.x, center.y, threat) then
                                towardThreat = true
                                break
                            end
                        end
                        if towardThreat then
                            route.laneStage = 3
                            break
                        end
                        local lx, ly = math.floor(lane.x + 0.5),
                            math.floor(lane.y + 0.5)
                        local world = type(getWorld) == "function" and getWorld() or nil
                        local cell = world and world:getCell() or nil
                        local square = cell and cell:getGridSquare(lx, ly, 0) or nil
                        local passedLane = (x - previous.x) * dx
                            + (y - previous.y) * dy
                            >= fraction * length * length
                        if not passedLane and distance(x, y, lane) > 2.5
                            and (square == nil
                            or SC.GameplayUtil.isSquareFree(square)) then
                            return { x = lx, y = ly, z = 0 }
                        end
                        route.laneStage = route.laneStage + 1
                    end
                end
            end
        end
        return { x = math.floor(point.x + 0.5),
            y = math.floor(point.y + 0.5), z = 0 }
    end
    return route.goal
end

function Route.skipLane(route)
    if type(route) ~= "table" or route.laneIndex ~= route.index
        or route.laneStage == nil or route.laneStage > 2 then return false end
    route.laneStage = 3
    return true
end

function Route.takeJunction(route)
    if type(route) ~= "table" then return nil end
    local crossed = route.passedJunction
    route.passedJunction = nil
    return crossed
end

function Route.formationSegment(route, actor)
    if type(route) ~= "table" or type(route.index) ~= "number"
        or type(route.points) ~= "table" or actor == nil then return nil end
    local first, last = route.points[route.index - 1],
        route.points[route.index]
    if not first or not last or (last.width or 0) < 6 then return nil end
    local dx, dy = last.x - first.x, last.y - first.y
    local length = math.sqrt(dx * dx + dy * dy)
    if length < 14 then return nil end
    local x, y = SC.GameplayUtil.position(actor)
    if x == nil or y == nil
        or segmentDistance(x, y, first, last) > last.width * 0.5 then
        return nil
    end
    local along = ((x - first.x) * dx + (y - first.y) * dy) / length
    if along < 5 or along > length - 5 then return nil end
    return { first = first, last = last, width = last.width,
        forwardX = dx / length, forwardY = dy / length }
end

-- A nearby road entry must have a loaded local path before the squad leaves.
-- A distant one (the native router allows up to 100 tiles off-road) cannot be
-- streamed yet; the leader walks it in loaded local legs like the final
-- approach, and each leg is still checked against any avoided horde.
-- A finished search can still serve a walking actor who reached a later
-- square on that same path. Only reuse its remaining suffix, which must pass
-- the same live prefix checks as a search from the original source.
local function preparedEntryPath(result, source)
    if result.source == source then return true, result.path end
    local path = result.path
    if path == nil or #path > 100 then return false end
    for index = 2, #path do
        if path[index] == source then
            local suffix = {}
            for step = index, #path do suffix[#suffix + 1] = path[step] end
            return true, suffix
        end
    end
    return false
end

local function entryPathIssue(route, path, source, destination)
    if path == nil or #path < 1 or #path > 100 or path[1] ~= source
        or path[#path] ~= destination then
        return "NO_ENTRY_CANDIDATE"
    end
    if route.avoidance ~= nil then
        for _, square in ipairs(path) do
            local x, y = SC.GameplayUtil.position(square)
            if x == nil or y == nil or distance(x, y, route.avoidance) <= route.avoidance.radius + 2 then
                return "LOCAL_ACCESS_BLOCKED"
            end
        end
    end
end

local function checkedOpenEntry(actor, source, destination, reach)
    local tryOpen = SC.Navigation._fastOpenRouteForRequest
    if not tryOpen then return nil end
    return tryOpen(source, destination, { actor = actor,
        maximumSteps = reach, allowOccupiedFinal = false })
end

-- The live prefix check covers four edges. Only attach to an old connector
-- short enough for that check to revalidate every one of its edges.
local function joinShortEntry(route, actor, source, old, options)
    local verify = SC.Navigation.verifyBoundedPathStart
    if #old.path > 5 or not verify then return nil end
    local join = checkedOpenEntry(actor, source, old.source, ENTRY_JOIN_REACH)
    if entryPathIssue(route, join, source, old.source) or not verify(old.path, options) then
        return nil
    end
    for step = 2, #old.path do join[#join + 1] = old.path[step] end
    return join
end

function Route.verifyEntry(route, actor, rebaseRequest)
    if type(route) ~= "table" or type(route.points) ~= "table"
        or actor == nil then return false, "NO_ENTRY_CANDIDATE" end
    local entry = route.points[1]
    if not entry then return false, "NO_ENTRY_CANDIDATE" end
    local ax, ay, az = SC.GameplayUtil.position(actor)
    if ax == nil or ay == nil or az ~= 0 then return false, "road_source_unavailable" end
    if distance(ax, ay, entry) > LOCAL_ENTRY_CHECK then return true end
    local world = routeWorld()
    local cell = world and world:getCell() or nil
    local source = actor:getCurrentSquare()
    local destination = cell and cell:getGridSquare(
        math.floor(entry.x + 0.5), math.floor(entry.y + 0.5), 0) or nil
    if source == nil or destination == nil
        or SC.Navigation == nil or SC.Navigation.findPath == nil
        or not SC.GameplayUtil.isSquareFree(destination) then
        return false, "NO_ENTRY_CANDIDATE"
    end
    local path
    local options = { actor = actor, nodeBudget = 2500 }
    local preparation = planningQueries and planningQueries.async and planningQueries or nil
    if preparation and preparation.pending then return false, "DATA_NOT_READY" end
    if preparation and SC.Navigation.beginBoundedPathSearch
        and SC.Navigation.resumeBoundedPathSearch then
        local searched, nearest, nearestGap = false, nil, math.huge
        local sx, sy = SC.GameplayUtil.position(source)
        for index = #preparation.entries, 1, -1 do
            local result = preparation.entries[index]
            if result.world == world and result.actor == actor and result.destination == destination then
                local matches, candidate = preparedEntryPath(result, source)
                if matches then
                    if candidate and SC.Navigation.verifyBoundedPathStart
                        and not SC.Navigation.verifyBoundedPathStart(candidate, options) then
                        table.remove(preparation.entries, index)
                    else
                        searched, path = true, candidate
                    end
                    break
                elseif result.path and sx ~= nil and sy ~= nil then
                    local ox, oy = SC.GameplayUtil.position(result.source)
                    local gap = ox ~= nil and oy ~= nil and ((sx - ox)^2 + (sy - oy)^2) or math.huge
                    if gap < nearestGap and not entryPathIssue(route, result.path, result.source, destination) then
                        nearest, nearestGap = result, gap
                    end
                end
            end
        end
        if not searched then
            local result = { world = world, actor = actor, source = source, destination = destination }
            -- Prove a short open approach on this pulse. Even a small A*
            -- search can otherwise finish after a walking leader has left.
            path = checkedOpenEntry(actor, source, destination, FAST_ENTRY_MAX_STEPS)
            local issue = entryPathIssue(route, path, source, destination)
            if issue and nearest and nearestGap <= ENTRY_JOIN_REACH^2 then
                path = joinShortEntry(route, actor, source, nearest, options)
                issue = entryPathIssue(route, path, source, destination)
            end
            if not issue then
                result.path = path
                rememberEntry(preparation, result)
                return true
            end
            if nearest and nearestGap >= ENTRY_JOIN_REACH^2
                and rebaseRequest and not preparation.entryRebased then
                -- Reattach the street graph at the current position once
                -- when the actor has left a finished, otherwise valid entry.
                preparation.entryRebased = true
                queueRoad(preparation, rebaseRequest)
                return false, "DATA_NOT_READY"
            end
            options.reachabilityOnly, options.sliceBudgetMs = true, 2
            result.job = SC.Navigation.beginBoundedPathSearch(source, destination, options)
            preparation.pending = { kind = "entry", entry = result }
            return false, "DATA_NOT_READY"
        end
    else
        path = SC.Navigation.findPath(source, destination, options)
    end
    local issue = entryPathIssue(route, path, source, destination)
    if issue then return false, issue end
    return true
end

-- The ordinary entry check may defer distant connectors until they stream in.
-- An unattended resume requires a genuine loaded step toward the new route.
function Route.loadedReturnEntry(route, actor)
    local U = SC.GameplayUtil
    local x, y, z = U.position(actor)
    local cell = U.cell and U.cell()
    local source = actor and actor:getCurrentSquare()
    if x == nil or y == nil or z ~= 0 or cell == nil or source == nil then
        return nil, "return_entry_unavailable"
    end
    local target = route.goal
    for _, point in ipairs(route.points) do
        if distance(x, y, point) > 4 then target = point break end
    end
    if target == nil or distance(x, y, target) <= 2 then
        return nil, "return_entry_no_progress"
    end
    local fraction = math.min(1, 12 / distance(x, y, target))
    local entry = { x = math.floor(x + (target.x - x) * fraction + 0.5),
        y = math.floor(y + (target.y - y) * fraction + 0.5), z = 0 }
    local destination = cell:getGridSquare(entry.x, entry.y, entry.z)
    if destination == nil or not U.isSquareFree(destination) then
        return nil, "return_entry_unloaded_or_occupied"
    end
    return entry, nil, source, destination
end

-- With a search table the way is looked for in slices: "return_entry_searching"
-- until it is known. The search starts again when the leader or the entry moves.
-- A way found a moment ago is only walked through again, step by step.
local function stillOpen(path, actor)
    local nav = SC.Navigation
    if type(nav._adjacentStepForWorkRoutes) ~= "function"
        or type(nav._passableEdgeForWorkRoutes) ~= "function" then return false end
    local options = { actor = actor, allowHazards = false }
    local function walk()
        for index = 2, #path do
            if not nav._adjacentStepForWorkRoutes(path[index - 1], path[index])
                or nav._passableEdgeForWorkRoutes(path[index - 1], path[index], 1, options) ~= true then
                return false
            end
        end
        return true
    end
    if type(nav._withSearchReads) == "function" then return nav._withSearchReads(walk) end
    return walk()
end

function Route.verifyReturnEntry(route, actor, search, known)
    if not SC.Navigation or not SC.Navigation.findPath then
        return nil, "return_entry_unavailable"
    end
    local entry, issue, source, destination = Route.loadedReturnEntry(route, actor)
    if not entry then return nil, issue end
    local path
    if known and #known >= 2 and #known <= 40 and known[1] == source
        and known[#known] == destination and stillOpen(known, actor) then
        path = known
    elseif search and SC.Navigation.beginBoundedPathSearch and SC.Navigation.resumeBoundedPathSearch then
        if not search.job or search.source ~= source or search.destination ~= destination then
            search.source, search.destination = source, destination
            search.job = SC.Navigation.beginBoundedPathSearch(source, destination,
                { actor = actor, nodeBudget = 600, sliceBudgetMs = 6 })
        end
        local status, found = SC.Navigation.resumeBoundedPathSearch(search.job, 48)
        if status == "pending" then
            return nil, "return_entry_searching"
        end
        search.job, path = nil, found
    else
        path = SC.Navigation.findPath(source, destination, { actor = actor, nodeBudget = 600 })
    end
    if path == nil or #path < 2 or #path > 40 or path[1] ~= source
        or path[#path] ~= destination then return nil, "return_entry_unreachable" end
    if not Route.withinCorridor(route, path) then return nil, "return_entry_crosses_hazard" end
    return entry, nil, path
end

-- A paused crew needs a complete, different loaded leg. Square identities
-- can change during streaming even when their coordinates are unchanged.
function Route.stalledReturnPathKey(actor, destination, path, corridor)
    local U = SC.GameplayUtil
    local source = actor:getCurrentSquare()
    if type(path) ~= "table" or #path < 2 or #path > 40 or path[1] ~= source
        or path[#path] ~= destination or not U.isSquareFree(destination) then
        return nil, "return_entry_unreachable"
    end
    local keys = {}
    local outside = source:getRoom() == nil
    for index, square in ipairs(path) do
        local x, y, z = U.position(square)
        if x == nil or z ~= 0 or U.gridSquare(x, y, z) ~= square then
            return nil, "return_entry_square_unloaded"
        end
        local room = square:getRoom()
        if outside and room ~= nil then return nil, "return_entry_not_exterior" end
        if room == nil then outside = true end
        keys[index] = x .. ":" .. y .. ":" .. z
    end
    if not outside then return nil, "return_entry_not_exterior" end
    if corridor and not Route.withinCorridor(corridor, path) then
        return nil, "return_entry_crosses_hazard"
    end
    return table.concat(keys, ">")
end

local function hasThreatOverflow(snapshot)
    -- SCThreatSet returns counts, including zero, while older callers may
    -- supply booleans. Lua considers zero truthy.
    local threat, immediate = snapshot.threatOverflow, snapshot.immediateOverflow
    return threat == true or immediate == true
        or type(threat) == "number" and threat > 0
        or type(immediate) == "number" and immediate > 0
end

function Route.returnObservation(actor, snapshot, now)
    local origin = snapshot and snapshot.origin
    local native = snapshot and snapshot.nativeDiscovery
    if origin == nil or origin.square ~= actor:getCurrentSquare() or origin.z ~= 0
        or type(origin.x) ~= "number" or type(origin.y) ~= "number"
        or type(snapshot.radius) ~= "number" or type(snapshot.time) ~= "number"
        or snapshot.time > now or now - snapshot.time > 1500
        or snapshot.valid ~= true or snapshot.scanComplete ~= true
        or snapshot.scanDiscoveryComplete ~= true or snapshot.scanVisualComplete ~= true
        or hasThreatOverflow(snapshot)
        or snapshot.humanThreat ~= nil or #(snapshot.stairIncoming or {}) > 0
        or type(snapshot.threats) ~= "table" or (tonumber(snapshot.immediateCount) or 0) > 0
        or type(native) == "table" and (native.complete ~= true or native.freshComplete ~= true) then
        return nil
    end
    return origin
end

function Route.returnEntryObserved(actor, path, snapshot, now, threatLimit)
    local origin = Route.returnObservation(actor, snapshot, now)
    local U = SC.GameplayUtil
    if origin == nil or not U.canSee then return false, "return_entry_unobserved" end
    local nodes = {}
    for _, square in ipairs(path) do
        local x, y, z = U.position(square)
        if x == nil or y == nil or z ~= 0 or (x - origin.x)^2 + (y - origin.y)^2 > snapshot.radius^2
            or (square ~= origin.square and not U.canSee(actor, square)) then
            return false, "return_entry_unobserved"
        end
        nodes[#nodes + 1] = { x = x, y = y }
    end
    local near = 0
    for _, threat in ipairs(snapshot.threats) do
        if threat.visible == true and threat.obstructed ~= true
            and type(threat.x) == "number" and type(threat.y) == "number" then
            for index = 2, #nodes do
                if segmentDistance(threat.x, threat.y, nodes[index - 1], nodes[index]) <= 6 then
                    near = near + 1
                    if near > threatLimit then return false, "return_entry_horde" end
                    break
                end
            end
        end
    end
    return true
end

-- Check a bounded number of squares per beat. Senses supplies complete
-- discovery and contact checks. Loaded, unobstructed squares prove its
-- negative evidence covers this hazard and the intended first leg.
function Route.observeReturnClearance(actor, hazard, path, cursor, snapshot)
    local U = SC.GameplayUtil
    local senses = SC.Senses
    local cell = U.cell and U.cell()
    local source = actor and actor:getCurrentSquare()
    if cell == nil or source == nil or path[1] ~= source or not senses or not senses.isCompleteObservation
        or not senses.isCompleteObservation(snapshot, 1500)
        or hasThreatOverflow(snapshot)
        or (tonumber(snapshot.immediateCount) or 0) > 0
        or #(snapshot.threats or {}) > 0 or #(snapshot.heardThreats or {}) > 0
        or snapshot.lastKnownDanger ~= nil or snapshot.lastHeardDanger ~= nil or snapshot.humanThreat ~= nil then
        return "unobserved"
    end
    local origin = snapshot.origin
    local range = tonumber(snapshot.radius)
    local radius = hazard.radius + 2
    if not origin or origin.square ~= source or origin.z ~= 0 or not range
        or type(snapshot.time) ~= "number" or type(origin.x) ~= "number" or type(origin.y) ~= "number"
        or not U.canSee or distance(origin.x, origin.y, hazard) + radius > range then
        return "unobserved"
    end
    local minX, maxX = math.floor(hazard.x - radius), math.ceil(hazard.x + radius)
    local minY, maxY = math.floor(hazard.y - radius), math.ceil(hazard.y + radius)
    local now = U.nowMs()
    if cursor and (cursor.source ~= source or now - cursor.startedAt > 1500) then
        return "unobserved"
    end
    if cursor == nil then
        cursor = { source = source, startedAt = now, x = minX, y = minY, index = 1 }
    end
    local performance = SC.Performance
    local limit = performance and performance.claimUnits
        and performance.claimUnits("perception", 24, false) or 24
    for _ = 1, limit do
        if cursor.x <= maxX then
            local x, y = cursor.x, cursor.y
            cursor.y = cursor.y + 1
            if cursor.y > maxY then cursor.x, cursor.y = cursor.x + 1, minY end
            if distance(x, y, hazard) <= radius then
                local square = cell:getGridSquare(x, y, 0)
                if square == nil or (square ~= source and not U.canSee(actor, square)) then
                    return "unobserved"
                end
            end
        else
            local square = path[cursor.index]
            if square == nil then return "clear", nil, snapshot.time end
            local x, y, z = U.position(square)
            if x == nil or y == nil or z ~= 0
                or (x - origin.x)^2 + (y - origin.y)^2 > range^2
                or cell:getGridSquare(x, y, z) ~= square
                or (square ~= source and not U.canSee(actor, square)) then return "unobserved" end
            cursor.index = cursor.index + 1
        end
    end
    return "pending", cursor
end

-- One step of a route that may begin inside an avoidance circle. A step that
-- ends outside the circle is always allowed. A route that began outside never
-- enters it, a route never re-enters after leaving, and a route that began
-- inside may not move materially closer than its origin. The shelter survey
-- proves every edge with this rule, so every later check must use it too.
function Route.escapeStepAllowed(avoidance, originX, originY, fromX, fromY, toX, toY)
    if avoidance == nil then return true end
    if toX == nil or toY == nil then return false end
    local radius = avoidance.radius + 2
    local gap = distance(toX, toY, avoidance)
    if gap > radius then return true end
    if originX == nil or originY == nil or fromX == nil or fromY == nil then return false end
    local originGap = distance(originX, originY, avoidance)
    if originGap > radius or distance(fromX, fromY, avoidance) > radius then return false end
    return gap >= originGap - 1
end

-- Every edge of a square path under the step rule. The origin is the square
-- the route was proved from; it defaults to the path's first square.
function Route.escapeRouteAllowed(avoidance, path, origin)
    if avoidance == nil then return true end
    if type(path) ~= "table" or path[1] == nil then return false end
    local position = SC.GameplayUtil.position
    local ox, oy = position(origin or path[1])
    local fx, fy = position(path[1])
    for index = 2, #path do
        local tx, ty = position(path[index])
        if not Route.escapeStepAllowed(avoidance, ox, oy, fx, fy, tx, ty) then return false end
        fx, fy = tx, ty
    end
    return true
end

function Route.withinCorridor(route, path)
    if type(route) ~= "table" or type(path) ~= "table" then return false end
    local index, points = route.index, route.points
    if route.avoidance ~= nil then
        local radius = route.avoidance.radius + 2
        local startX, startY = SC.GameplayUtil.position(path[1])
        local startDistance = startX and startY
            and distance(startX, startY, route.avoidance) or math.huge
        local escaping = route.allowEscapeFromAvoidance == true
            and startDistance <= radius
        local leftHazard = false
        local lastDistance = startDistance
        for _, square in ipairs(path) do
            local x, y = SC.GameplayUtil.position(square)
            if x == nil or y == nil then return false end
            local gap = distance(x, y, route.avoidance)
            if gap <= radius then
                -- When contact already surrounds the leader, allow a verified
                -- path *out* of its circle. Never cut back into it or move
                -- materially closer to the observed cluster.
                if not escaping or leftHazard or gap < startDistance - 1 then
                    return false
                end
            else
                leftHazard = true
            end
            lastDistance = gap
        end
        if escaping and not leftHazard
            and lastDistance < startDistance + 1 then return false end
    end
    if index <= 1 or index > #points then return true end
    local first, last = points[index - 1], points[index]
    -- Combat or a blocked verge can briefly push the leader off the mapped
    -- street. Let a verified exterior path curve back toward it; the ordinary
    -- road corridor resumes as soon as the leader is near the centerline.
    local startX, startY = SC.GameplayUtil.position(path[1])
    local startOffset = startX and startY
        and segmentDistance(startX, startY, first, last) or 0
    local reentryWidth = startX and startY and math.min(24,
        math.max(12, startOffset + 8)) or 12
    for _, square in ipairs(path) do
        local x, y = SC.GameplayUtil.position(square)
        if x == nil or y == nil
            or segmentDistance(x, y, first, last) > reentryWidth then
            return false
        end
    end
    if startOffset > 12 then
        local endX, endY = SC.GameplayUtil.position(path[#path])
        if not endX or not endY or segmentDistance(endX, endY,
                first, last) >= startOffset - 1 then return false end
    end
    return true
end

-- Road waypoints are exterior. Indoor departure and return first seek an
-- exterior path; only the final site/player access leg may enter a building.
function Route.allowInteriorAccess(route, kind, phase, leaderInRoom)
    if route == nil then
        return phase == "inbound"
            or kind == "search" and (phase == "outbound"
                or phase == "entering_site")
    end
    if type(route.points) ~= "table" or type(route.index) ~= "number" then
        return false
    end
    if route.index > #route.points then
        return true
    end
    return false
end

function Route.descriptor(route, phase)
    if type(route) ~= "table" then return nil end
    return { version = 1, phase = phase,
        fingerprint = route.fingerprint, goal = route.goal,
        avoidance = route.avoidance }
end

function Route.validDescriptor(value)
    local function tile(number)
        return type(number) == "number" and number == number
            and number >= 0 and number <= 30000
            and number == math.floor(number)
    end
    return type(value) == "table" and value.version == 1
        and (value.phase == "outbound" or value.phase == "inbound")
        and type(value.fingerprint) == "string"
        and #value.fingerprint > 0 and #value.fingerprint <= 32
        and type(value.goal) == "table"
        and tile(value.goal.x) and tile(value.goal.y)
        and value.goal.z == 0
        and (value.avoidance == nil or validAvoidance(value.avoidance))
end

SC.provideRole("roads", "ExpeditionRoute")
return Route
