-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows
if not SC.GameplayUtil and type(require) == "function" then pcall(require, "SCGameplayUtil") end
if not SC.Topology and type(require) == "function" then pcall(require, "SCTopology") end
if not SC.Performance and type(require) == "function" then pcall(require, "SCPerformance") end
if not SC.PathSearch and type(require) == "function" then pcall(require, "SCPathSearch") end
if not SC.NavTraffic and type(require) == "function" then pcall(require, "SCNavTraffic") end
if not SC.NavTraversal and type(require) == "function" then pcall(require, "SCNavTraversal") end
if not SC.StairTransition and type(require) == "function" then pcall(require, "SCStairTransition") end
if not SC.WorkRoutes and type(require) == "function" then pcall(require, "SCWorkRoutes") end

SC.Navigation = SC.Navigation or {}
local Navigation = SC.Navigation
local states = setmetatable({}, { __mode = "k" })
local curtainTimes = setmetatable({}, { __mode = "k" })
-- Rooms an engine route could only enter through a locked door, keyed by room
-- id and shared by every actor: { door, expires }.
local lockedRooms = {}
local squareEvidenceClasses = {
    static_square = true,
    dynamic_square = true,
}

local function U()
    return SC.GameplayUtil
end

local function P()
    return SC.PathSearch
end

local function T()
    return SC.NavTraffic
end

local function V()
    return SC.NavTraversal
end

local function recordMovement(actor, kind, fields)
    if SC.Locomotion and type(SC.Locomotion.recordNavigation) == "function" then
        SC.Locomotion.recordNavigation(actor, kind, fields)
    end
end

local function actionSupervisor()
    if type(SC.ActionSupervisor) == "table" then return SC.ActionSupervisor end
    return nil
end

local function supervisedToken(intent)
    local token = type(intent) == "table" and intent.supervisorToken or nil
    local service = actionSupervisor()
    if token and service and type(service.isCurrent) == "function"
        and service.isCurrent(token) then return service, token end
    return service, nil
end

-- Reject a competing route before it can mutate the active owner's path,
-- threshold sweep, reservations, or recovery timers.  Locomotion performs the
-- same permission check immediately before dispatch, but that is deliberately
-- too late for Navigation's state machine: a denied request may already have
-- cleared room-entry state while calculating its own route.
--
-- Urgent requests still reach Locomotion so its existing preemption/urgent-
-- queue policy remains the single authority for survival movement.
local function navigationOwnershipPermission(actor, intent)
    local service = actionSupervisor()
    if type(service) ~= "table" or type(service.movementPermission) ~= "function" then
        return true
    end
    local request = type(intent) == "table" and intent or {}
    local permitted, reason = service.movementPermission(
        actor, tostring(request.action or "move"), request)
    if permitted == true then return true end
    if request.urgent == true or request.emergency == true
        or request.survivalCritical == true then return true end
    return false, reason or "action_owned"
end

local function tokenSerial(intent)
    local _, token = supervisedToken(intent)
    return token and tonumber(token.serial) or nil
end

local function stateFor(actor)
    local state = states[actor]
    if not state then
        state = {
            path = nil,
            pathGoalSquare = nil,
            pathIndex = 1,
            openedDoors = {},
            indoorTrail = {},
            trailIndex = {},
            stuckAttempts = 0,
            blockedEdges = {},
            blockedEdgeCount = 0,
            blockedSquares = {},
            blockedSquareCount = 0,
            routeMemory = {},
            routeMemoryCount = 0,
            blockerHistory = {},
            lastProgressAt = U().nowMs(),
        }
        states[actor] = state
    end
    return state
end

local function sameSquare(a, b)
    if a == b and a ~= nil then return true end
    local utility = U()
    local ax, ay, az = utility.position(a)
    local bx, by, bz = utility.position(b)
    return ax and bx and math.floor(ax) == math.floor(bx)
        and math.floor(ay) == math.floor(by)
        and math.floor(az or 0) == math.floor(bz or 0)
end

local function differentFloor(a, b)
    local _, _, az = U().position(a)
    local _, _, bz = U().position(b)
    return az ~= nil and bz ~= nil and math.floor(az) ~= math.floor(bz)
end

local function adjacentStep(a, b, cardinalOnly)
    local ax, ay, az = U().position(a)
    local bx, by, bz = U().position(b)
    if ax == nil or bx == nil then return false end
    local dx, dy = math.abs(math.floor(ax) - math.floor(bx)),
        math.abs(math.floor(ay) - math.floor(by))
    local dz = math.abs(math.floor(az or 0) - math.floor(bz or 0))
    if dz == 0 then
        if cardinalOnly then return dx + dy <= 1 end
        return dx <= 1 and dy <= 1
    end
    if cardinalOnly then return false end
    return dz == 1 and dx + dy <= 1
end

local function squareKey(square)
    return U().squareKey(square)
end

local function edgeKey(fromSquare, toSquare)
    local fromKey, toKey = squareKey(fromSquare), squareKey(toSquare)
    if not fromKey or not toKey then return nil end
    return fromKey .. ">" .. toKey
end

local function blockerDuration(evidenceClass)
    if evidenceClass == "unknown" then
        return U().config("navigationUnknownBlockedEdgeMs") or 500
    end
    if evidenceClass == "dynamic" or evidenceClass == "dynamic_square" then
        return U().config("navigationDynamicBlockedEdgeMs") or 750
    end
    return U().config("navigationBlockedEdgeMs") or 4500
end

local function blacklistEdge(state, fromSquare, toSquare, blockerType, object, now,
        evidenceClass, confidence, durationOverride)
    local key = edgeKey(fromSquare, toSquare)
    if not key then return nil end
    state.blockedEdges = state.blockedEdges or {}
    local duration = tonumber(durationOverride) or blockerDuration(evidenceClass)
    local expires = now + duration
    -- A locked door the companion cannot open is blacklisted for as long as the
    -- room behind it. The generic failure handler runs immediately afterwards
    -- for the same edge, knows nothing of that, and was overwriting the ten
    -- minutes with the ordinary few seconds -- so the specialised memory only
    -- ever survived when the two callers happened to disagree about the edge.
    -- Keep the longer promise for the same obstacle. Releasing a door that has
    -- since changed is edgeBlacklistEntry's job; a shorter clock is not.
    local existing = state.blockedEdges[key]
    if existing ~= nil and existing.object == object
        and existing.type == (blockerType or "unknown")
        and (tonumber(existing.expires) or 0) > expires then
        expires = tonumber(existing.expires)
    end
    state.blockedEdges[key] = {
        type = blockerType or "unknown",
        object = object,
        square = toSquare,
        evidenceClass = evidenceClass or "unknown",
        confidence = confidence or "low",
        expires = expires,
        -- What made this door impassable, so a door that has since been opened,
        -- unlocked, removed or replaced can be told apart from one that has not.
        doorSignature = (blockerType == "door" and object ~= nil)
            and Navigation._doorSignature(object) or nil,
    }
    local count, oldestKey, oldestExpiry = 0, nil, math.huge
    for candidateKey, candidate in pairs(state.blockedEdges) do
        count = count + 1
        local expiry = tonumber(candidate.expires) or 0
        if expiry < oldestExpiry then oldestKey, oldestExpiry = candidateKey, expiry end
    end
    if count > 64 and oldestKey then
        state.blockedEdges[oldestKey] = nil
        count = count - 1
    end
    state.blockedEdgeCount = count
    return key
end

Navigation._blacklistEdgeForTests = blacklistEdge

local function sweepBlockedEdges(state, now)
    local edgeCount, squareCount = 0, 0
    for key, entry in pairs(state.blockedEdges or {}) do
        if (tonumber(entry.expires) or 0) <= now then
            state.blockedEdges[key] = nil
        else
            edgeCount = edgeCount + 1
        end
    end
    for key, entry in pairs(state.blockedSquares or {}) do
        if (tonumber(entry.expires) or 0) <= now then
            state.blockedSquares[key] = nil
        else
            squareCount = squareCount + 1
        end
    end
    state.blockedEdgeCount, state.blockedSquareCount = edgeCount, squareCount
end

local function blacklistSquare(state, square, blockerType, object, now,
        evidenceClass, confidence, durationOverride)
    local key = squareKey(square)
    if not key then return nil end
    state.blockedSquares = state.blockedSquares or {}
    local duration = tonumber(durationOverride) or blockerDuration(evidenceClass)
    state.blockedSquares[key] = {
        type = blockerType or "unknown", object = object,
        evidenceClass = evidenceClass or "unknown",
        confidence = confidence or "low", expires = now + duration,
    }
    local count, oldestKey, oldestExpiry = 0, nil, math.huge
    for candidateKey, candidate in pairs(state.blockedSquares) do
        count = count + 1
        local expiry = tonumber(candidate.expires) or 0
        if expiry < oldestExpiry then oldestKey, oldestExpiry = candidateKey, expiry end
    end
    if count > 32 and oldestKey then
        state.blockedSquares[oldestKey] = nil
        count = count - 1
    end
    state.blockedSquareCount = count
    return key
end

Navigation._blacklistSquareForTests = blacklistSquare
function Navigation.rememberCrowdedSquare(state, blocker, square, now)
    local utility = U()
    if blocker == nil or not utility.sameSquare(blocker, square) then return false end
    local companion = utility.isCompanion(blocker)
    if not companion and not utility.instanceOf(blocker, "IsoPlayer") then return false end
    blacklistSquare(state, square,
        companion and "companion_crowd" or "player_crowd", blocker, now,
        "dynamic_square", "high", companion and 10000 or 30000)
    return true
end

local function squareBlacklistEntry(blockedSquares, square, now, count, owner)
    if type(blockedSquares) ~= "table" or count == 0 then return nil end
    local key = squareKey(square)
    local entry = key and blockedSquares[key] or nil
    if entry and (tonumber(entry.expires) or 0) > (now or U().nowMs()) then
        -- A person standing in a passage is a temporary obstruction. Keep the
        -- detour long enough for an incremental search to finish, but release
        -- it immediately when that person leaves the tile.
        if (entry.type ~= "player_crowd" and entry.type ~= "companion_crowd")
            or entry.object == nil
            or (U().isValidActor(entry.object) and not U().isDead(entry.object)
                and U().sameSquare(entry.object, square)) then
            return entry
        end
    end
    if entry and key then
        blockedSquares[key] = nil
        if owner then owner.blockedSquareCount = math.max(0, owner.blockedSquareCount - 1) end
    end
    return nil
end

Navigation._squareBlacklistEntryForTests = squareBlacklistEntry

local function edgeBlacklistEntry(blockedEdges, fromSquare, toSquare, now, actor,
        count, owner)
    if type(blockedEdges) ~= "table" or count == 0 then return nil end
    local key = edgeKey(fromSquare, toSquare)
    local entry = key and blockedEdges[key] or nil
    if entry == nil then return nil end
    if (tonumber(entry.expires) or 0) <= (now or U().nowMs()) then
        if key then
            blockedEdges[key] = nil
            if owner then owner.blockedEdgeCount = math.max(0, owner.blockedEdgeCount - 1) end
        end
        return nil
    end
    -- A door is not a wall. The player opens it, or the companion finds its key,
    -- and the doorway is usable again -- but this cache was consulted before the
    -- live topology, so a newly open door stayed shut to the router until its
    -- own clock ran out. The row keeps the door it was written for, and the
    -- state it was written for, so a door that has genuinely not changed still
    -- keeps its full memory.
    if entry.doorSignature ~= nil and entry.object ~= nil then
        -- Asking the remembered door how it is doing is not the same as asking
        -- what is in the doorway now. A door that is removed or replaced can
        -- keep its old closed/locked flags, so the row stayed authoritative for
        -- a boundary its object no longer owns -- and because this cache is
        -- consulted before live topology, nothing downstream could correct it.
        -- Dropping the row is safe: passableEdge then classifies the real
        -- geometry, which rejects a genuinely blocked edge on its own evidence.
        if not Navigation._doorOwnsEdge(entry.object, fromSquare, toSquare)
            or Navigation._doorSignature(entry.object) ~= entry.doorSignature
            or Navigation._doorNowOpenable(actor, entry.object) then
            blockedEdges[key] = nil
            if owner then owner.blockedEdgeCount = math.max(0, owner.blockedEdgeCount - 1) end
            return nil
        end
    end
    return entry
end

Navigation._edgeBlacklistEntryForTests = edgeBlacklistEntry

local function recordBlocker(actor, state, blockerType, object, square, actorState, recovery, now,
        evidenceClass, confidence, attemptFrom, attemptTo)
    local entry = {
        type = blockerType or "unknown",
        object = object,
        objectLabel = U().objectLabel(object),
        square = square,
        squareKey = squareKey(square) or "unknown",
        actorState = actorState or "none",
        recoveryResult = recovery or "pending",
        evidenceClass = evidenceClass or "unknown",
        confidence = confidence or "low",
        time = now or U().nowMs(),
    }
    local ax, ay, az = U().position(actor)
    local nativeState = select(1, U().call(actor, "getCurrentState"))
    local actionState = select(1, U().call(actor, "getCompanionActionStateName"))
    local nextAction = select(1, U().call(actor, "getCompanionNextActionStateName"))
    local animations = select(1, U().call(actor, "getCompanionActiveAnimationNames"))
    local telemetry = {}
    if SC.NativeActions and type(SC.NativeActions.pathTelemetry) == "function" then
        local ok, value = pcall(SC.NativeActions.pathTelemetry, actor)
        if ok and type(value) == "table" then telemetry = value end
    end
    -- A cross-floor request is handed whole to the engine, so when it fails
    -- the blocker record on its own cannot say whether the handoff was even
    -- attempted: the 21 September playtest shows companions idle on an upper
    -- floor with no native path and nothing to classify on their own floor.
    -- These three say which route the request took, what the engine did with
    -- the lease it was given, and where it was ultimately trying to get to.
    local lease = state.nativeLease
    local leaseSummary = "none"
    if type(lease) == "table" then
        local startedAt = tonumber(lease.startedAt) or entry.time
        leaseSummary = tostring(lease.reason or "native")
            .. ":" .. tostring(lease.affordance or "none")
            .. ":" .. tostring(math.max(0, math.floor(entry.time - startedAt))) .. "ms"
            .. ":" .. ((tonumber(lease.expires) or 0) < entry.time and "expired" or "live")
    end
    entry.routeReason = tostring(state.pathReason or "none")
    entry.leaseSummary = leaseSummary
    entry.goalKey = squareKey(state.goalSquare) or "none"
    local attemptedEdge = "none"
    attemptFrom = attemptFrom or state.lastAttemptFrom
    attemptTo = attemptTo or state.lastAttemptTo
    if attemptFrom ~= nil and attemptTo ~= nil then
        local edgeObject, edgeKind = SC.Topology.barrierBetween(
            attemptFrom, attemptTo)
        attemptedEdge = tostring(squareKey(attemptFrom)) .. ">"
            .. tostring(squareKey(attemptTo)) .. ":"
            .. tostring(edgeKind) .. ":" .. tostring(edgeObject
                and SC.Topology.objectOpen(edgeObject))
    end
    local geometry = state.nativeLease or {
        fromSquare = state.lastAttemptFrom, toSquare = state.lastAttemptTo,
    }
    local progress, lateral = V().doorGeometry(geometry, actor)
    entry.failureReason = state.lastMovementReason
    entry.nativeState = U().objectLabel(nativeState)
    entry.actionState = tostring(actionState or "unknown")
    entry.diagnostic = " pos=" .. string.format("%.3f,%.3f,%.2f", ax or -1, ay or -1, az or -1)
        .. " fsm=" .. entry.nativeState .. " action=" .. entry.actionState
        .. " nextAction=" .. tostring(nextAction or "unknown")
        .. " anim=" .. string.sub(tostring(animations or "unknown"), 1, 160)
        .. " path=" .. tostring(telemetry.status or "unavailable") .. ":"
        .. tostring(telemetry.active) .. "/" .. tostring(telemetry.pending)
        .. " pathNext=" .. tostring(telemetry.pathNextIsSet) .. ":"
        .. tostring(telemetry.pathNextX) .. "," .. tostring(telemetry.pathNextY)
        .. " collided=" .. tostring(select(1, U().call(actor, "isCollidedThisFrame")))
        .. "/door:" .. tostring(select(1, U().call(actor, "isCollidedWithDoor")))
        .. "/polygon:" .. tostring(select(1, U().call(actor, "isCollidedWithVehicle")))
        .. " objectOpen=" .. tostring(select(1, U().call(object, "IsOpen")))
        .. " portal=" .. string.format("%.3f/%.3f", progress or -99, lateral or -99)
        .. " route=" .. entry.routeReason
        .. " lease=" .. entry.leaseSummary
        .. " attempt=" .. attemptedEdge
        .. " aiming=" .. tostring(select(1, U().call(actor, "isAiming")))
        .. " goal=" .. entry.goalKey
        .. " reason=" .. string.sub(tostring(entry.failureReason or "unknown"), 1, 120)
    local beforeStop = state.lastNativeFailureTelemetry
    if beforeStop and entry.time - beforeStop.at <= 1000 then
        entry.beforeStop = beforeStop
        entry.diagnostic = entry.diagnostic .. " beforeStop=" .. beforeStop.summary
        state.lastNativeFailureTelemetry = nil
    end
    state.lastBlocker = entry
    recordMovement(actor, "blocker", {
        blocker = entry.type, recovery = entry.recoveryResult,
        targetSquare = entry.square, status = entry.actorState,
        detail = entry.objectLabel .. ":" .. entry.evidenceClass .. ":" .. entry.confidence,
    })
    state.blockerHistory = state.blockerHistory or {}
    state.blockerHistory[#state.blockerHistory + 1] = entry
    while #state.blockerHistory > 8 do table.remove(state.blockerHistory, 1) end
    U().diagnostic("navigation-blocker", actor,
        "type=" .. tostring(entry.type)
        .. " object=" .. tostring(entry.objectLabel)
        .. " square=" .. tostring(entry.squareKey)
        .. " state=" .. tostring(entry.actorState)
        .. " evidence=" .. tostring(entry.evidenceClass)
        .. " confidence=" .. tostring(entry.confidence)
        .. " recovery=" .. tostring(entry.recoveryResult) .. entry.diagnostic)
    return entry
end

Navigation._recordBlockerForTests = recordBlocker

local function targetSquare(target)
    local utility = U()
    local square = utility.loadedSquare(target)
    if square then return square end
    return nil
end

local function directionBetween(fromSquare, toSquare)
    local fx, fy, fz = U().position(fromSquare)
    local tx, ty, tz = U().position(toSquare)
    if not fx or not tx then return nil end
    if math.floor(tz or 0) > math.floor(fz or 0) then return "up" end
    if math.floor(tz or 0) < math.floor(fz or 0) then return "down" end
    local dx, dy = tx - fx, ty - fy
    if math.abs(dx) > 0 and math.abs(dy) > 0 then
        if dx > 0 then return dy > 0 and "southeast" or "northeast" end
        return dy > 0 and "southwest" or "northwest"
    end
    if math.abs(dx) >= math.abs(dy) then return dx >= 0 and "east" or "west" end
    return dy >= 0 and "south" or "north"
end

local function barrierBetween(fromSquare, toSquare)
    if SC.Topology and type(SC.Topology.barrierBetween) == "function" then
        return SC.Topology.barrierBetween(fromSquare, toSquare)
    end
    local utility = U()
    if not fromSquare or not toSquare then return nil, "invalid" end
    local fx, fy, fz = utility.position(fromSquare)
    local tx, ty, tz = utility.position(toSquare)
    if not fx or not tx then return nil, "invalid" end
    if math.floor(fz or 0) ~= math.floor(tz or 0) then return nil, "stairs" end

    local owner, north = fromSquare, nil
    if ty < fy then north = true
    elseif ty > fy then owner, north = toSquare, true
    elseif tx < fx then north = false
    elseif tx > fx then owner, north = toSquare, false
    else return nil, "same" end

    local doorTo, doorToOk = utility.call(fromSquare, "isDoorTo", toSquare)
    if doorToOk and doorTo then
        local door, doorOk = utility.call(owner, "getDoor", north)
        if doorOk then return door, "door" end
        return nil, "door"
    end
    local windowTo, windowToOk = utility.call(fromSquare, "isWindowTo", toSquare)
    if windowToOk and windowTo then
        local window, windowOk = utility.call(owner, "getWindow", north)
        if windowOk and window ~= nil then return window, "window" end
        window, windowOk = utility.call(owner, "getThumpableWindow", north)
        if windowOk and window ~= nil then return window, "window" end
        local frame, frameOk = utility.call(owner, "getWindowFrame", north)
        if frameOk and frame ~= nil then return frame, "window_frame" end
        return nil, "window"
    end
    local hoppable, hopOk = utility.call(fromSquare, "isHoppableTo", toSquare)
    if hopOk and hoppable then return nil, "fence" end
    if utility.edgeBlocked(fromSquare, toSquare) then return nil, "blocked" end
    return nil, "open"
end

local function objectOpen(object)
    if SC.Topology and type(SC.Topology.objectOpen) == "function" then
        return SC.Topology.objectOpen(object)
    end
    local utility = U()
    local value, ok = utility.call(object, "IsOpen")
    if ok then return value == true end
    value, ok = utility.call(object, "isOpen")
    return ok and value == true
end

local function objectLocked(object)
    if SC.Topology and type(SC.Topology.objectLocked) == "function" then
        return SC.Topology.objectLocked(object)
    end
    local utility = U()
    local value, ok = utility.call(object, "isLocked")
    if ok and value == true then return true end
    value, ok = utility.call(object, "isPermaLocked")
    if ok and value == true then return true end
    for _, methodName in ipairs({ "isLockedByKey", "isLockedByPadlock", "isLockedByCode" }) do
        value, ok = utility.call(object, methodName)
        if ok and value == true then return true end
    end
    value, ok = utility.call(object, "getLockedByCode")
    if ok and type(value) == "number" and value > 0 then return true end
    local data = utility.modData(object)
    return type(data) == "table" and data.CustomLock == true
end

local function actorCanUnlock(actor, object, fromSquare)
    if SC.Topology and type(SC.Topology.actorCanUnlock) == "function" then
        return SC.Topology.actorCanUnlock(actor, object, fromSquare)
    end
    return false
end

-- What currently makes a door impassable, as a comparable value. Stored with a
-- blocked edge so a later lookup can tell "still the same shut door" from
-- "somebody opened it".
function Navigation._doorSignature(door)
    if door == nil then return nil end
    return tostring(objectOpen(door)) .. ":" .. tostring(objectLocked(door))
end

-- Whether the remembered door is still the thing standing in this doorway.
function Navigation._doorOwnsEdge(door, fromSquare, toSquare)
    if door == nil or fromSquare == nil or toSquare == nil then return false end
    local object, kind = barrierBetween(fromSquare, toSquare)
    return kind == "door" and object == door
end

-- The actor's own ability to pass can change without the door changing at all,
-- which is what finding a key means.
function Navigation._doorNowOpenable(actor, door)
    if actor == nil or door == nil then return false end
    return actorCanUnlock(actor, door, U().squareOf(actor)) == true
end

local function edgeThumpableBlocker(fromSquare, toSquare, actor)
    local utility = U()
    local found, kind
    local function inspect(object, ownerSquare)
        local moved, movedOk = utility.call(object, "isMovedThumpable")
        if ownerSquare == toSquare and movedOk and moved == true then
            found, kind = object, "moved_object" return false
        end
        local blockAll, blockOk = utility.call(object, "isBlockAllTheSquare")
        if ownerSquare == toSquare and blockOk and blockAll == true then
            found, kind = object, "full_square_thumpable" return false
        end
        if not utility.instanceOf(object, "IsoThumpable") then return end
        local door, doorOk = utility.call(object, "isDoor")
        local window, windowOk = utility.call(object, "isWindow")
        local pass, passOk = utility.call(object, "isCanPassThrough")
        if (not doorOk or door ~= true) and (not windowOk or window ~= true)
            and (not passOk or pass ~= true) then
            local collides, collisionOk = utility.call(
                object, "TestCollide", actor, fromSquare, toSquare)
            if collisionOk and collides == true then
                found, kind = object, "wall_thumpable"
                return false
            end
        end
    end
    utility.squareSpecialObjects(fromSquare, function(object)
        return inspect(object, fromSquare)
    end, 48)
    if not found then
        utility.squareSpecialObjects(toSquare, function(object)
            return inspect(object, toSquare)
        end, 48)
    end
    return found, kind
end

local function objectBarricaded(object)
    if SC.Topology and type(SC.Topology.objectBarricaded) == "function" then
        return SC.Topology.objectBarricaded(object)
    end
    local utility = U()
    local value, ok = utility.call(object, "isBarricaded")
    if ok and value then return true end
    local barricade, barricadeOk = utility.call(object, "getBarricadeForCharacter", nil)
    return barricadeOk and barricade ~= nil
end

local function windowSmashed(window)
    if SC.Topology and type(SC.Topology.windowSmashed) == "function" then
        return SC.Topology.windowSmashed(window)
    end
    local value, ok = U().call(window, "isSmashed")
    return ok and value == true
end

local function windowGlassRemoved(window)
    if SC.Topology and type(SC.Topology.windowGlassRemoved) == "function" then
        return SC.Topology.windowGlassRemoved(window)
    end
    local value, ok = U().call(window, "isGlassRemoved")
    return ok and value == true
end

local function windowInvincible(window)
    if SC.Topology and type(SC.Topology.windowInvincible) == "function" then
        return SC.Topology.windowInvincible(window)
    end
    local value, ok = U().call(window, "isInvincible")
    return ok and value == true
end

local function canClimbThrough(object, actor)
    if SC.Topology and type(SC.Topology.canClimbThrough) == "function" then
        return SC.Topology.canClimbThrough(object, actor)
    end
    local value, ok = U().call(object, "canClimbThrough", actor)
    if ok then return value == true end
    value, ok = U().call(object, "canClimbThrough", nil)
    return not ok or value == true
end

local function objectStateSignature(object)
    if SC.Topology and type(SC.Topology.objectStateSignature) == "function" then
        return SC.Topology.objectStateSignature(object)
    end
    if object == nil then return "none" end
    return table.concat({
        objectOpen(object) and "open" or "closed",
        objectLocked(object) and "locked" or "unlocked",
        objectBarricaded(object) and "barricaded" or "clear",
        windowSmashed(object) and "smashed" or "intact",
        windowGlassRemoved(object) and "glass-removed" or "glass-present",
    }, ":")
end

local function rememberRouteEdge(state, fromSquare, toSquare, success, kind, object, now)
    local key = edgeKey(fromSquare, toSquare)
    if not key then return end
    state.routeMemory = state.routeMemory or {}
    local duration = success and (U().config("navigationRouteMemorySuccessMs") or 30000)
        or (U().config("navigationRouteMemoryFailureMs") or 8000)
    state.routeMemory[key] = {
        success = success == true,
        kind = kind or "open",
        object = object,
        objectState = objectStateSignature(object),
        expires = now + duration,
    }
    local count, oldestKey, oldestExpiry = 0, nil, math.huge
    for candidateKey, entry in pairs(state.routeMemory) do
        count = count + 1
        local expiry = tonumber(entry.expires) or 0
        if expiry < oldestExpiry then oldestKey, oldestExpiry = candidateKey, expiry end
    end
    if count > 96 and oldestKey then
        state.routeMemory[oldestKey] = nil
        count = count - 1
    end
    state.routeMemoryCount = count
end

Navigation._rememberRouteEdgeForTests = rememberRouteEdge

local function routeMemoryAdjustment(memory, fromSquare, toSquare, now, count, owner)
    if type(memory) ~= "table" or count == 0 then return 0, 0 end
    local key = edgeKey(fromSquare, toSquare)
    local entry = key and memory[key] or nil
    if not entry then return 0, 0 end
    if (tonumber(entry.expires) or 0) <= (now or U().nowMs())
        or entry.objectState ~= objectStateSignature(entry.object) then
        memory[key] = nil
        if owner then owner.routeMemoryCount = math.max(0, owner.routeMemoryCount - 1) end
        return 0, 0
    end
    if entry.success == true then
        -- Familiar routes are a secondary preference only. Discounting their G
        -- cost made the octile heuristic overestimate the remaining discounted
        -- path and invalidated A*'s shortest-path guarantee.
        return 0, math.max(0,
            tonumber(U().config("navigationRouteMemorySuccessBonus")) or 0.25)
    end
    return U().config("navigationRouteMemoryFailurePenalty") or 4.5, 0
end

Navigation._routeMemoryAdjustmentForTests = routeMemoryAdjustment

local function squareHasStairs(square)
    if SC.Topology and type(SC.Topology.squareHasStairs) == "function" then
        return SC.Topology.squareHasStairs(square)
    end
    local utility = U()
    local value, ok = utility.call(square, "HasStairs")
    if ok then return value == true end
    value, ok = utility.call(square, "hasStairs")
    if ok then return value == true end
    local found = false
    utility.squareObjects(square, function(object)
        local stairs, stairsOk = utility.call(object, "isStairsObject")
        if stairsOk and stairs then found = true return false end
        local objectType, typeOk = utility.call(object, "getType")
        if typeOk and string.find(string.lower(tostring(objectType)), "stairs", 1, true) then
            found = true
            return false
        end
    end, 24)
    return found
end

local function squareHasSlope(square)
    if SC.Topology and type(SC.Topology.squareHasSlope) == "function" then
        return SC.Topology.squareHasSlope(square)
    end
    local value, ok = U().call(square, "hasSlopedSurface")
    return ok and value == true
end

function Navigation.edgeAffordance(fromSquare, toSquare)
    if not fromSquare or not toSquare or sameSquare(fromSquare, toSquare) then return nil end
    if differentFloor(fromSquare, toSquare) and SC.Topology.ladderCandidate
        and SC.Topology.ladderCandidate(fromSquare) then
        local player = type(getSpecificPlayer) == "function" and getSpecificPlayer(0) or nil
        local link = SC.Topology.ladderLink(fromSquare, player)
        if link then
            local down = sameSquare(fromSquare, link.top) and sameSquare(toSquare, link.bottom)
            if down or sameSquare(fromSquare, link.bottom) and sameSquare(toSquare, link.top) then
                return { key = link.key, kind = "ladder", ladder = link, down = down,
                    object = down and link.downObject or link.upObject,
                    fromSquare = fromSquare, toSquare = toSquare }
            end
        end
    end
    local object, kind = barrierBetween(fromSquare, toSquare)
    if kind == "open" and (squareHasStairs(fromSquare) or squareHasStairs(toSquare)
        or differentFloor(fromSquare, toSquare)) then kind = "stairs"
    elseif kind == "open" and (squareHasSlope(fromSquare) or squareHasSlope(toSquare)) then
        kind = "slope"
    end
    if kind ~= "door" and kind ~= "window" and kind ~= "window_frame"
        and kind ~= "stairs" and kind ~= "slope" and kind ~= "fence" then
        return nil
    end
    local key
    if kind == "door" and object ~= nil then
        key = "door:" .. tostring(object) .. ":" .. tostring(directionBetween(fromSquare, toSquare))
    else
        key = tostring(kind) .. ":" .. tostring(edgeKey(fromSquare, toSquare))
    end
    return {
        key = key,
        kind = kind,
        object = object,
        fromSquare = fromSquare,
        toSquare = toSquare,
        direction = directionBetween(fromSquare, toSquare),
    }
end

local function squareIsOutdoor(square)
    if not square then return false end
    local room, ok = U().call(square, "getRoom")
    return ok and room == nil
end

local function squareHasTree(square)
    if not square then return false end
    if SC.Topology and type(SC.Topology.squareHasTree) == "function" then
        return SC.Topology.squareHasTree(square)
    end
    local utility = U()
    local tree, treeOk = utility.call(square, "HasTree")
    if treeOk then return tree == true end
    tree, treeOk = utility.call(square, "getTree")
    if treeOk and tree ~= nil then return true end
    local found = false
    utility.squareObjects(square, function(object)
        if utility.instanceOf(object, "IsoTree") then found = true return false end
        local name, nameOk = utility.call(object, "getObjectName")
        if nameOk and string.lower(tostring(name or "")) == "tree" then
            found = true
            return false
        end
    end, 32)
    return found
end

local treeNeighborOffsets = {
    { -1, -1 }, { 0, -1 }, { 1, -1 },
    { -1, 0 },              { 1, 0 },
    { -1, 1 },  { 0, 1 },   { 1, 1 },
}

-- Clearance is shared by all routes, but not with the profiler's general
-- cache: perception fills that cache rapidly during a fight. Numeric keys
-- avoid string building on ordinary map squares. Each write owns one slot in
-- a fixed ring, so repeated searches cannot grow this table indefinitely.
Navigation._clearance = { facts = {}, order = {}, serial = 0, limit = 2048 }

function Navigation._clearanceKey(x, y, z)
    x, y, z = math.floor(x), math.floor(y), math.floor(z or 0)
    if x >= 0 and x < 65536 and y >= 0 and y < 65536
        and z >= -64 and z < 64 then
        return x + y * 65536 + (z + 64) * 4294967296
    end
    return tostring(x) .. ":" .. tostring(y) .. ":" .. tostring(z)
end

function Navigation._clearanceEntry(x, y, z, now, ttl)
    local cache = Navigation._clearance
    local key = Navigation._clearanceKey(x, y, z)
    local entry = cache.facts[key]
    if entry and now >= entry.at and now - entry.at <= ttl then
        return entry
    end
    cache.serial = cache.serial + 1
    local slot = (cache.serial - 1) % cache.limit + 1
    local old = cache.order[slot]
    if old then
        local previous = cache.facts[old.key]
        if previous and previous.serial == old.serial then
            cache.facts[old.key] = nil
        end
    end
    entry = entry or {}
    entry.at, entry.serial = now, cache.serial
    entry.tree, entry.vehicle, entry.furniture = nil, nil, nil
    cache.facts[key] = entry
    cache.order[slot] = { key = key, serial = cache.serial }
    return entry
end

-- Eight grid lookups and eight tree probes per edge. Every neighbour of every
-- expanded node pays it, and neighbours overlap, so the same squares were
-- recomputed for most of a woodland search. Cached exactly like the vehicle
-- clearance beside it, and with the same short TTL -- trees move a great deal
-- less than the vehicles that cache has always covered.
local function treeClearanceCost(square)
    if not square then return 0 end
    local utility = U()
    local x, y, z = utility.position(square)
    if x == nil then return 0 end
    local facts = Navigation._clearanceEntry(x, y, z, utility.nowMs(),
        utility.config("navigationClearanceCacheMs") or 500)
    if facts.tree ~= nil then return facts.tree end
    local count = 0
    for _, offset in ipairs(treeNeighborOffsets) do
        if squareHasTree(utility.gridSquare(x + offset[1], y + offset[2], z)) then
            count = count + 1
        end
    end
    local cost = count * (utility.config("navigationTreeClearancePenalty") or 4)
    facts.tree = cost
    return cost
end

local function squareNearTree(square)
    if not square then return false end
    if squareHasTree(square) then return true end
    local utility = U()
    local x, y, z = utility.position(square)
    if x == nil then return false end
    for _, offset in ipairs(treeNeighborOffsets) do
        if squareHasTree(utility.gridSquare(x + offset[1], y + offset[2], z)) then return true end
    end
    return false
end

local function squareVehicle(square)
    if not square then return nil end
    local vehicle, ok = U().call(square, "getVehicleContainer")
    return ok and vehicle or nil
end

local function vehicleClearanceCost(square)
    if not square then return 0 end
    local utility = U()
    local x, y, z = utility.position(square)
    if x == nil then return 0 end
    local facts = Navigation._clearanceEntry(x, y, z, utility.nowMs(),
        utility.config("navigationClearanceCacheMs") or 500)
    if facts.vehicle ~= nil then return facts.vehicle end
    local count = 0
    for _, offset in ipairs(treeNeighborOffsets) do
        if squareVehicle(utility.gridSquare(x + offset[1], y + offset[2], z)) then
            count = count + 1
        end
    end
    local cost = count * (utility.config("navigationVehicleClearancePenalty") or 2)
    facts.vehicle = cost
    return cost
end

-- A square can be nominally free while a neighbouring chair or bench intrudes
-- into the character capsule. Prefer an extra tile of clearance when there is
-- room, while still allowing an adjacent standing tile for using the furniture.
Navigation._furnitureNeighborOffsets = {
    { -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 },
}
function Navigation._furnitureClearanceCost(square)
    if not square then return 0 end
    local utility = U()
    local x, y, z = utility.position(square)
    if x == nil then return 0 end
    local facts = Navigation._clearanceEntry(x, y, z, utility.nowMs(),
        utility.config("navigationClearanceCacheMs") or 500)
    if facts.furniture ~= nil then return facts.furniture end
    local count = 0
    for _, offset in ipairs(Navigation._furnitureNeighborOffsets) do
        local neighbour = utility.gridSquare(x + offset[1], y + offset[2], z)
        local object = neighbour and utility.squareOccupyingObject(neighbour) or nil
        if object and select(1, utility.call(object, "getContainer")) == nil then
            count = count + 1
        end
    end
    facts.furniture = count * 1.5
    return facts.furniture
end

local function squareNearVehicle(square)
    if not square then return false end
    if squareVehicle(square) then return true end
    return vehicleClearanceCost(square) > 0
end

-- Tile occupancy alone misses a bumper/capsule overlap in a narrow car gap.
-- Ask the native polygon map about this edge, including during a search ahead
-- of the actor. Clearance itself is never cached: a moved car can reopen it.
function Navigation._vehicleEdgeBlocked(actor, fromSquare, toSquare)
    if actor == nil or fromSquare == nil or toSquare == nil
        or not U().sameFloor(fromSquare, toSquare)
        or sameSquare(fromSquare, toSquare) or not adjacentStep(fromSquare, toSquare)
        or not (squareNearVehicle(fromSquare) or squareNearVehicle(toSquare)) then
        return false
    end
    local clear, checked = U().call(actor, "isCompanionPathEdgeClear", fromSquare, toSquare)
    return checked and clear == false
end

local function treeEscapeDirection(actorSquare, actor, goalSquare)
    if not actorSquare then return nil end
    local utility = U()
    local x, y, z = utility.position(actorSquare)
    if x == nil then return nil end
    local actorX, actorY = utility.position(actor)
    local awayX, awayY, found = 0, 0, false
    local offsets = {
        { 0, 0 },
        { -1, -1 }, { 0, -1 }, { 1, -1 },
        { -1, 0 },              { 1, 0 },
        { -1, 1 },  { 0, 1 },   { 1, 1 },
    }
    for _, offset in ipairs(offsets) do
        local treeSquare = utility.gridSquare(x + offset[1], y + offset[2], z)
        if squareHasTree(treeSquare) then
            found = true
            if offset[1] == 0 and offset[2] == 0 then
                awayX = awayX + ((actorX or (x + 0.5)) - (x + 0.5))
                awayY = awayY + ((actorY or (y + 0.5)) - (y + 0.5))
            else
                local length = math.sqrt(offset[1] * offset[1] + offset[2] * offset[2])
                awayX = awayX - offset[1] / length
                awayY = awayY - offset[2] / length
            end
        end
    end
    if not found then return nil end
    if awayX * awayX + awayY * awayY < 0.04 then
        local gx, gy = utility.position(goalSquare)
        awayX, awayY = x - (gx or x), y - (gy or y)
        if awayX * awayX + awayY * awayY < 0.04 then awayX, awayY = -1, 0 end
    end
    if math.abs(awayX) >= math.abs(awayY) then return awayX >= 0 and 1 or -1, 0 end
    return 0, awayY >= 0 and 1 or -1
end

local function resolveFollowGoal(sourceSquare, requestedSquare, intent)
    if not requestedSquare then return nil, false end
    local utility = U()
    local function suitable(square)
        if not square or not utility.isSquareFree(square) or squareHasTree(square) then
            return false
        end
        if SC.Topology and type(SC.Topology.squareIsWater) == "function"
            and SC.Topology.squareIsWater(square) then return false end
        if SC.Topology and type(SC.Topology.squareHazards) == "function" then
            local hazards = SC.Topology.squareHazards(square)
            if hazards.fire or hazards.explosiveTrap then return false end
        end
        return true
    end
    if suitable(requestedSquare) then
        return requestedSquare, false
    end
    local action = type(intent) == "table" and tostring(intent.action or "") or ""
    local formation = type(intent) == "table" and intent.followRecovery == true
        or action == "follow_formation" or action == "regroup"
    if not formation then return nil, false end
    local gx, gy, gz = utility.position(requestedSquare)
    if gx == nil then return nil, false end
    local best, bestScore
    for radius = 1, 2 do
        for dx = -radius, radius do
            for dy = -radius, radius do
                if math.max(math.abs(dx), math.abs(dy)) == radius then
                    local square = utility.gridSquare(gx + dx, gy + dy, gz)
                    if suitable(square) then
                        local score = (math.abs(dx) + math.abs(dy)) * 4
                            + treeClearanceCost(square) * 2
                            + utility.distance(sourceSquare, square) * 0.05
                        if bestScore == nil or score < bestScore then
                            best, bestScore = square, score
                        end
                    end
                end
            end
        end
    end
    return best, best ~= nil
end

-- Build 42 tags a hedge on the square itself: the f_bushes_2_* tiles carry
-- Movement=HedgeLow or HedgeHigh, and that property is what
-- IsoGameCharacter.isInTrees2 reads to decide a character is pushing through
-- foliage. Scanning objects for canBeCut misses every one of them, which is why
-- a companion crossed a hedge the player has to slow-walk through as if it were
-- open lawn.
local hedgeMovement = { hedgelow = true, hedgehigh = true }

local function squareIsHedge(square)
    local utility = U()
    local properties, propertiesOk = utility.call(square, "getProperties")
    if not propertiesOk or properties == nil then return false end
    local movement, movementOk = utility.call(properties, "get", "Movement")
    if not movementOk or type(movement) ~= "string" then return false end
    return hedgeMovement[string.lower(movement)] == true
end

local function squareHasBush(square)
    if not square then return false end
    local utility = U()
    -- Ask the engine first: IsoGridSquare:hasBush() is the same predicate
    -- IsoGameCharacter uses, and both answers are one call instead of a
    -- bounded object sweep.
    local engineBush, engineBushOk = utility.call(square, "hasBush")
    if engineBushOk and engineBush == true then return true end
    if squareIsHedge(square) then return true end
    local foundBush = false
    utility.squareObjects(square, function(object)
        local sprite, spriteOk = utility.call(object, "getSprite")
        if not spriteOk or sprite == nil then return end
        local properties, propertiesOk = utility.call(sprite, "getProperties")
        if not propertiesOk or properties == nil then return end
        local flag = type(IsoFlagType) == "table" and IsoFlagType.canBeCut or "canBeCut"
        local cuttable, cuttableOk = utility.call(properties, "has", flag)
        if cuttableOk and cuttable == true then foundBush = true return false end
    end, 32)
    return foundBush
end

Navigation._treeClearanceCostForTests = treeClearanceCost
Navigation._vehicleClearanceCostForTests = vehicleClearanceCost
Navigation._squareHasBushForTests = squareHasBush
Navigation._squareIsHedgeForTests = squareIsHedge

local function squareVegetationCost(square)
    if not square then return 0, false end
    local utility = U()
    if squareHasTree(square) then
        return utility.config("navigationTreePenalty") or 12, false
    end
    local bush = squareHasBush(square)
    return bush and (utility.config("navigationBushPenalty") or 5.5) or 0, bush
end

local function pathHasBush(path)
    for index = 2, #(path or {}) do
        if squareHasBush(path[index]) then return true end
    end
    return false
end

-- Camp work stays inside the camp area; lumber work may also cross the
-- bounded reach band around it. SCBaseLife owns both geometries.
function Navigation._workSquareAdmitted(square, intent)
    local base = SC.BaseLife
    if type(base) ~= "table" then return false end
    if type(base.admitsWork) == "function" then
        local ok, admitted = pcall(base.admitsWork, square, intent)
        return ok and admitted == true
    end
    return type(base.isInside) == "function" and base.isInside(square) == true
end

-- A square can pass the tile-wide static test while a chair, table or counter
-- still occupies the centre where a standing action expects the actor to end.
-- Keep this decision with Navigation so patrols and work use the same rule.
function Navigation.standingSquareClear(actor, square)
    local utility = U()
    if not utility.isSquareFree(square) then return false, "static_blocker" end
    local furniture = utility.squareOccupyingObject(square)
    if furniture ~= nil then return false, "furniture" end
    if utility.movingBlocker(square, actor) then return false, "occupied" end
    return true
end

-- Barricades are attached to a window/door edge. The worker must stand on the
-- selected edge square, not merely within the usual interaction radius across
-- the wall. Automatic maintenance can choose either clear side. The third
-- result names the side, for a caller that wants to stay on it.
--
-- Low furniture can fill the edge square on both sides, as a kitchen counter
-- and a garden chair do at one front window we know of. Routes cannot enter those tiles
-- (canStand() accepts anything beside a window, so it proves nothing), but
-- nobody needs to: ISBarricadeAction has no reach limit, and the stock
-- AdjacentFreeTileFinder.FindWindowOrDoor falls back to neighbouring tiles the
-- same way. The worker stands beside the furniture, or one tile back from it,
-- and reaches across. Native boarding picks its side from the worker's row or
-- column (IsoBarricade.GetBarricadeForCharacter), and these keep that row.
function Navigation.barricadeWorkSquare(actor, object, objectSquare, side, intent)
    local utility = U()
    local x, y, z = utility.position(objectSquare)
    if x == nil then return nil, "work_side_unloaded" end
    local north, known = utility.call(object, "getNorth")
    local same = utility.loadedSquare(objectSquare)
    local opposite = known and utility.gridSquare(x + (north and 0 or -1),
        y + (north and -1 or 0), z) or nil
    local candidates = {}
    if side ~= "opposite" and same then candidates[#candidates + 1] = { square = same, side = "same" } end
    if side ~= "same" and opposite then candidates[#candidates + 1] = { square = opposite, side = "opposite" } end
    if #candidates == 0 then return nil, "work_side_unloaded" end
    local function admittedHere(square)
        return type(intent) ~= "table" or intent.workCampOnly ~= true
            or Navigation._workSquareAdmitted(square, intent)
    end
    local best, bestDistance, bestSide, busy
    for _, candidate in ipairs(candidates) do
        local clear, reason = Navigation.standingSquareClear(actor, candidate.square)
        local admitted = admittedHere(candidate.square)
        if admitted and reason == "occupied" then busy = true end
        if clear and admitted then
            local distance = utility.distance(actor, candidate.square)
            if distance ~= nil and (bestDistance == nil or distance < bestDistance) then
                best, bestDistance, bestSide = candidate.square, distance, candidate.side
            end
        end
        candidate.lowFurniture = reason == "furniture" or reason == "static_blocker"
            and select(2, utility.squareStaticBlocker(candidate.square)) == "solid_transparent"
    end
    if best ~= nil then return best, nil, bestSide end
    if busy then return nil, "work_side_busy" end
    for _, candidate in ipairs(candidates) do
        if candidate.lowFurniture then
            local ax, ay = utility.position(candidate.square)
            local back = candidate.side == "same" and 1 or -1
            local reachable = {
                { ax + (north and -1 or 0), ay + (north and 0 or -1), 0 },
                { ax + (north and 1 or 0), ay + (north and 0 or 1), 0 },
                { ax + (north and 0 or back), ay + (north and back or 0), 1 },
            }
            for _, point in ipairs(reachable) do
                local square = utility.gridSquare(point[1], point[2], z)
                -- isBlockedTo reads walls, windows and doors, not the furniture.
                local walled, wallKnown
                if square then walled, wallKnown = utility.call(candidate.square, "isBlockedTo", square) end
                if wallKnown and walled == false and admittedHere(square) then
                    local clear, reason = Navigation.standingSquareClear(actor, square)
                    if reason == "occupied" then busy = true end
                    local distance = clear and utility.distance(actor, square)
                    -- The tile one back is a longer reach: only take it when
                    -- the tiles beside the furniture are no nearer by a step.
                    distance = distance and distance + point[3]
                    if distance and (bestDistance == nil or distance < bestDistance) then
                        best, bestDistance, bestSide = square, distance, candidate.side
                    end
                end
            end
        end
    end
    if best ~= nil then return best, nil, bestSide end
    -- Use the same furniture admission as topology/pathfinding. canStand()
    -- alone accepts benches and counters that the retained route cannot enter,
    -- leaving a worker searching until the entire job times out.
    return nil, busy and "work_side_busy" or "work_side_blocked"
end

local function insideSecureBase(actor, snapshot)
    if type(SC.BaseLife) ~= "table" or type(SC.BaseLife.isInside) ~= "function" then return false end
    local ok, inside = pcall(SC.BaseLife.isInside, actor)
    if not ok or inside ~= true then return false end
    snapshot = type(snapshot) == "table" and snapshot or {}
    return (tonumber(snapshot.threatCount) or #(snapshot.threats or {})) == 0
        and (tonumber(snapshot.immediateCount) or #(snapshot.immediateAttackers or {})) == 0
end

local function poorSight(actor, sourceSquare, nextSquare, afterSquare, intent)
    if insideSecureBase(actor, intent and intent.snapshot) then return false end
    local dark, darkOk = U().call(actor, "tooDarkToRead")
    if darkOk and dark == true then return true end
    if squareVegetationCost(nextSquare) > 0 or squareVegetationCost(afterSquare) > 0 then return true end
    if afterSquare ~= nil and not U().canSee(actor, afterSquare) then return true end
    return false
end

local function stopAndObserve(actor, target, intent)
    local utility = U()
    if not utility.stop(actor) then return false end
    if intent and intent.draggingBody == true
        or insideSecureBase(actor, intent and intent.snapshot) then return true end
    local accepted = utility.move(actor, "walk", {
        action = "ready_weapon",
        targetSquare = target,
        facingTarget = target,
        stableFacing = true,
        weaponReady = true,
        humanAnimationOnly = true,
        supervisorToken = intent and intent.supervisorToken,
    })
    return accepted == true
end

local function rebuildTrailIndex(state)
    state.trailIndex = {}
    for index, square in ipairs(state.indoorTrail or {}) do
        local key = squareKey(square)
        if key then state.trailIndex[key] = index end
    end
end

local function appendTrailSquare(state, square)
    local key = squareKey(square)
    if not key then return end
    local existing = state.trailIndex[key]
    if existing then
        for index = #state.indoorTrail, existing + 1, -1 do
            state.indoorTrail[index] = nil
        end
        rebuildTrailIndex(state)
        return
    end
    state.indoorTrail[#state.indoorTrail + 1] = square
    state.trailIndex[key] = #state.indoorTrail
    local limit = U().config("navigationBreadcrumbLimit") or 64
    while #state.indoorTrail > limit do
        -- Keep a known exterior threshold whenever possible. Once indoors, the
        -- second-oldest breadcrumb is less valuable than the verified doorway.
        local removeAt = squareIsOutdoor(state.indoorTrail[1]) and 2 or 1
        table.remove(state.indoorTrail, removeAt)
    end
    rebuildTrailIndex(state)
end

local function observeSquare(state, square)
    local key = squareKey(square)
    if not key or key == state.lastObservedKey then return end
    if squareIsOutdoor(square) then
        state.lastOutdoorSquare = square
        state.indoorTrail = {}
        state.trailIndex = {}
        state.wasIndoor = false
        state.egressPath = nil
        state.egressTarget = nil
    else
        if not state.wasIndoor then
            state.indoorTrail = {}
            state.trailIndex = {}
            state.nextEgressScanAt = 0
            if state.lastOutdoorSquare then appendTrailSquare(state, state.lastOutdoorSquare) end
        end
        state.wasIndoor = true
        appendTrailSquare(state, square)
    end
    state.lastObservedKey = key
end

local function passableEdge(fromSquare, toSquare, vegetationScale, options)
    local utility = U()
    options = type(options) == "table" and options or {}
    if options.draggingBody == true and not adjacentStep(fromSquare, toSquare, true) then
        return false, math.huge, "drag_non_cardinal"
    end
    local state = options.actor and states[options.actor] or nil
    local edgeOwner = state and state.blockedEdges == options.blockedEdges
        and state or nil
    local squareOwner = state and state.blockedSquares == options.blockedSquares
        and state or nil
    local memoryOwner = state and state.routeMemory == options.routeMemory
        and state or nil
    local blockedEdge = edgeBlacklistEntry(
        options.blockedEdges, fromSquare, toSquare, options.now, options.actor,
        edgeOwner and edgeOwner.blockedEdgeCount, edgeOwner)
    if blockedEdge and not (options.allowDoorBash == true
        and blockedEdge.type == "door"
        and SC.Topology
        and SC.Topology.objectLocked(blockedEdge.object)
        and SC.Topology.doorBashable(blockedEdge.object,
            options.doorBashTool)) then
        return false, math.huge,
            "blacklisted_" .. tostring(blockedEdge.evidenceClass or "edge")
    end
    -- A remembered locked door remains blocked for ordinary travel. A
    -- bash-enabled search may ask current topology about that exact door;
    -- topology still rejects barricades, obstructions and a missing tool.
    local blockedSquare = squareBlacklistEntry(options.blockedSquares, toSquare,
        options.now, squareOwner and squareOwner.blockedSquareCount, squareOwner)
    if blockedSquare then
        return false, math.huge,
            "blacklisted_" .. tostring(blockedSquare.evidenceClass or "square")
    end
    local topology = SC.Topology and type(SC.Topology.classifyEdge) == "function"
        and SC.Topology.classifyEdge(options.actor, fromSquare, toSquare, options) or nil
    -- A flat route must not enter a staircase as a shortcut. The tread lifts
    -- the actor off this floor, even when both IsoGridSquares report the same
    -- integer Z. Cross-floor travel belongs to the native 3D path above.
    -- Someone already on a tread may still walk out of it.
    local fromStair = squareHasStairs(fromSquare) or squareHasSlope(fromSquare)
    local toStair = squareHasStairs(toSquare) or squareHasSlope(toSquare)
    if not fromStair and (toStair or topology and (topology.affordance == "stairs"
            or topology.affordance == "slope")) then
        if options.draggingBody == true then
            local kind = topology and topology.affordance
                or (squareHasStairs(toSquare) and "stairs" or "slope")
            return false, math.huge, "drag_" .. tostring(kind)
        end
        return false, math.huge, "planar_stair_entry"
    end
    local baseCost
    if topology ~= nil then
        if topology.traversable ~= true then
            return false, math.huge, topology.reason or topology.affordance,
                topology.object
        end
        local affordance = topology.affordance
        if options.draggingBody == true and (affordance == "window" or affordance == "window_frame"
            or affordance == "fence" or affordance == "stairs" or affordance == "slope") then
            return false, math.huge, "drag_" .. tostring(affordance), topology.object
        end
        if (affordance == "open" or affordance == "diagonal_open")
            and Navigation._vehicleEdgeBlocked(options.actor, fromSquare, toSquare) then
            return false, math.huge, "vehicle_clearance"
        end
        baseCost = tonumber(topology.cost) or 1
    else
        -- Compatibility fallback for unusual partial-load environments. Normal
        -- production and every supported harness load SCTopology first.
        if squareVehicle(toSquare) then return false, math.huge, "vehicle_footprint" end
        if not utility.isSquareFree(toSquare) then return false, math.huge, "square_blocked" end
        if utility.safehouseBlocker(toSquare, options.actor) then
            return false, math.huge, "safehouse_boundary"
        end
        local object, kind = barrierBetween(fromSquare, toSquare)
        if kind == "blocked" or kind == "invalid" or kind == "diagonal" then
            return false, math.huge, kind
        end
        if options.draggingBody == true and (kind == "window" or kind == "window_frame"
            or kind == "fence" or kind == "stairs" or kind == "slope") then
            return false, math.huge, "drag_" .. tostring(kind), object
        end
        local thumpable, thumpableKind = edgeThumpableBlocker(
            fromSquare, toSquare, options.actor)
        if thumpable then return false, math.huge, thumpableKind, thumpable end
        if kind == "door" then
            if not object or objectBarricaded(object)
                or objectLocked(object) and not objectOpen(object)
                    and not actorCanUnlock(options.actor, object, fromSquare) then
                return false, math.huge, "door_blocked", object
            end
            baseCost = objectOpen(object) and 1 or 2.2
        elseif kind == "window" then
            if not object or objectBarricaded(object)
                or windowInvincible(object) and not objectOpen(object) then
                return false, math.huge, "window_blocked", object
            end
            baseCost = objectOpen(object) and 2.5 or (windowSmashed(object) and 4 or 35)
        elseif kind == "window_frame" then
            if not object or not canClimbThrough(object, options.actor) then
                return false, math.huge, "window_frame_blocked", object
            end
            baseCost = 2.5
        elseif kind == "fence" then
            baseCost = 2.5
        elseif kind == "stairs" then
            if not (squareHasStairs(fromSquare) or squareHasStairs(toSquare)) then
                return false, math.huge, "stairs_not_confirmed"
            end
            baseCost = 3
        elseif kind == "slope" then
            baseCost = 2
        else
            baseCost = 1
        end
    end
    local scale = tonumber(vegetationScale)
    if scale == nil then scale = 1 end
    local crowdCost = 0
    if options.allowOccupiedGoal ~= true then
        local moving, movingKind = utility.movingBlocker(toSquare, options.actor)
        if movingKind == "pushable_object" then
            return false, math.huge, "pushable_object", moving
        end
        -- Formation selection asks whether the ground is open, not whether a
        -- teammate happens to be crossing it on this pulse. The actual route
        -- still scores crowds normally. Pushable objects remain blockers.
        if moving and options.ignoreLivingCrowds ~= true then
            crowdCost = utility.config("navigationCrowdPenalty") or 9
        end
    end
    local memoryPenalty, familiarity = routeMemoryAdjustment(
        options.routeMemory, fromSquare, toSquare, options.now,
        memoryOwner and memoryOwner.routeMemoryCount, memoryOwner)
    local vegetationCost, hasBush = squareVegetationCost(toSquare)
    -- The undergrowth share is reported separately so a caller can ask what an
    -- edge would cost on bare ground. Pushing through a bush is not a reason
    -- to plan a detour; a fence or a crowd is.
    local foliage = vegetationCost * math.max(0, scale) + treeClearanceCost(toSquare)
    local furnitureCost = Navigation._furnitureClearanceCost(toSquare)
    local fx, fy = utility.position(fromSquare)
    local tx, ty = utility.position(toSquare)
    if fx and tx and math.abs(tx - fx) == 1 and math.abs(ty - fy) == 1
        and (Navigation._furnitureClearanceCost(fromSquare) > 0
            or furnitureCost > 0) then
        -- A grid diagonal can be marked open while the actor's capsule clips
        -- a chair beside the corner. Prefer two cardinal steps near furniture.
        furnitureCost = furnitureCost + 1.5
    end
    return true, math.max(0.25, baseCost + foliage
        + vehicleClearanceCost(toSquare) + furnitureCost
        + crowdCost
        + memoryPenalty), nil, nil, familiarity, hasBush, foliage
end

local function heuristic(square, goal)
    local utility = U()
    local x, y, z = utility.position(square)
    local gx, gy, gz = utility.position(goal)
    if not x or not gx then return math.huge end
    local dx, dy = math.abs(x - gx), math.abs(y - gy)
    local diagonal = math.min(dx, dy)
    -- Octile distance is admissible for the 8-connected grid below (cardinal
    -- cost 1, diagonal cost sqrt(2)); Manhattan would overestimate and could
    -- discard the natural straight diagonal route.
    return dx + dy + (math.sqrt(2) - 2) * diagonal
        + math.abs((z or 0) - (gz or 0)) * 4
end

local cardinalOffsets = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }
local diagonalOffsets = { { 1, 1 }, { -1, 1 }, { -1, -1 }, { 1, -1 } }
local verticalOffsets = { -1, 1 }

local function neighbors(square, goal, rotation, cardinalOnly)
    local utility = U()
    local x, y, z = utility.position(square)
    if not x then return {} end
    local result, keys = {}, {}
    local offset = math.floor(tonumber(rotation) or 0) % #cardinalOffsets
    for step = 1, #cardinalOffsets do
        local delta = cardinalOffsets[((step - 1 + offset) % #cardinalOffsets) + 1]
        local nx, ny = x + delta[1], y + delta[2]
        local other = utility.gridSquare(nx, ny, z)
        if other then
            result[#result + 1] = other
            keys[#keys + 1] = Navigation._clearanceKey(nx, ny, z)
        end
    end
    if not cardinalOnly then
        for step = 1, #diagonalOffsets do
            local delta = diagonalOffsets[((step - 1 + offset) % #diagonalOffsets) + 1]
            local nx, ny = x + delta[1], y + delta[2]
            local other = utility.gridSquare(nx, ny, z)
            if other then
                result[#result + 1] = other
                keys[#keys + 1] = Navigation._clearanceKey(nx, ny, z)
            end
        end
    end
    -- Do not invent vertical graph edges. Build 42 stairs occupy several tiles and
    -- their upper endpoint depends on orientation; a same-X/Y z+1 edge is not a
    -- reliable representation. Production hands every cross-floor goal to the
    -- native PathFindBehavior2 route below, which owns the real stair affordance.
    return result, keys
end

local function stealthAvoidanceRequested(actor, movementMode, intent)
    if type(intent) == "table" then
        if intent.urgent == true or intent.ignoreStealthAvoidance == true then return false end
        if intent.stealthAvoidance ~= nil then return intent.stealthAvoidance == true end
    end
    if movementMode == "sneak" then return true end
    if SC.Commands and type(SC.Commands.peek) == "function" then
        local ok, commands = pcall(SC.Commands.peek, actor)
        if ok and type(commands) == "table" then
            return commands.combatDoctrine == "stealth" or commands.weaponPriority == "quiet"
        end
    end
    return false
end

local function stealthThreatPenalty(square, snapshot)
    if not square or type(snapshot) ~= "table" then return 0 end
    local utility = U()
    local squareX, squareY, squareZ = utility.position(square)
    if squareX == nil then return 0 end
    local visibleRadius = math.max(1,
        tonumber(utility.config("navigationStealthVisibleRadius")) or 10)
    local obstructedRadius = math.max(1,
        tonumber(utility.config("navigationStealthObstructedRadius")) or 6)
    local closeRadius = math.max(0.5,
        tonumber(utility.config("navigationStealthCloseRadius")) or 4)
    local basePenalty = math.max(0,
        tonumber(utility.config("navigationStealthThreatPenalty")) or 36)
    local closePenalty = math.max(0,
        tonumber(utility.config("navigationStealthClosePenalty")) or 90)
    local total = 0

    local function addThreat(threat, remembered)
        if type(threat) ~= "table" then return end
        local threatX, threatY, threatZ = tonumber(threat.x), tonumber(threat.y), tonumber(threat.z)
        if threatX == nil then
            threatX, threatY, threatZ = utility.position(threat.actor or threat.square or threat)
        end
        if threatX == nil then return end
        local dx, dy = squareX - threatX, squareY - threatY
        local dz = (squareZ or 0) - (threatZ or 0)
        local distanceSq = dx * dx + dy * dy + dz * dz * 9
        local distance = math.sqrt(math.max(0, distanceSq))
        local radius = threat.obstructed == true and obstructedRadius or visibleRadius
        if remembered == true then radius = math.min(radius, obstructedRadius) end
        if distance >= radius then return end
        local proximity = (radius - distance) / radius
        local penalty = basePenalty * proximity
        if distance < closeRadius then
            penalty = penalty + closePenalty * ((closeRadius - distance) / closeRadius + 0.25)
        end
        if threat.attacking == true then penalty = penalty * 1.25 end
        total = total + penalty
    end

    local threats = type(snapshot.stealthThreats) == "table" and snapshot.stealthThreats
        or (type(snapshot.threats) == "table" and snapshot.threats or {})
    for index = 1, math.min(#threats, 24) do addThreat(threats[index], false) end
    -- Outer perception is sampled over successive scans. Preserve the strongest
    -- recent contact during a sampling gap without double-counting a live list.
    if #threats == 0 and type(snapshot.lastKnownDanger) == "table" then
        addThreat(snapshot.lastKnownDanger, true)
    end
    return total
end

-- review 3.5: a stealth-avoidance search runs across several frames on a snapshot
-- captured once at request time. The threat entries carry live actor references, so
-- their positions stay current, but a contact that dies or leaves mid-search would
-- otherwise keep bending the route until the search finishes. Keep a small overlay
-- of just those threats and refresh it on a bounded cadence during the search,
-- dropping any whose actor is no longer a valid, living danger. A remembered or
-- square-only contact (no live actor) is retained as recorded.
local function buildStealthOverlay(snapshot)
    local overlay = { threats = {}, refreshedAt = nil }
    local source = type(snapshot) == "table"
        and (type(snapshot.stealthThreats) == "table" and snapshot.stealthThreats
            or (type(snapshot.threats) == "table" and snapshot.threats or {}))
        or {}
    for index = 1, math.min(#source, 24) do
        overlay.threats[#overlay.threats + 1] = U().copyShallow(source[index])
    end
    if type(snapshot) == "table" then overlay.lastKnownDanger = snapshot.lastKnownDanger end
    return overlay
end

local function refreshStealthOverlay(overlay, now)
    if type(overlay) ~= "table" or type(overlay.threats) ~= "table" then return false end
    local numericNow = tonumber(now)
    if numericNow ~= nil and overlay.refreshedAt ~= nil
        and numericNow - overlay.refreshedAt
            < (U().config("navigationStealthOverlayRefreshMs") or 250) then
        return false
    end
    if numericNow ~= nil then overlay.refreshedAt = numericNow end
    local utility = U()
    local kept = {}
    for _, threat in ipairs(overlay.threats) do
        local actor = type(threat) == "table" and threat.actor or nil
        if actor == nil or (utility.isValidActor(actor) and not utility.isDead(actor)) then
            local x, y, z = utility.position(actor or threat.square or threat)
            if x ~= nil then threat.x, threat.y, threat.z = x, y, z end
            kept[#kept + 1] = threat
        end
    end
    overlay.threats = kept
    return true
end

-- A flat ceiling assumes a route costs about one expansion per tile, which is
-- true in the open and false in woodland: most neighbours there are trees, so
-- the frontier snakes and a goal ten tiles away can cost hundreds of nodes.
-- The 25 September playtest exhausted the budget on nine- and ten-tile follow
-- goals and left companions standing while the request fell through to the
-- engine. Scale with the area the search may have to sweep, and keep a
-- ceiling so an impossible goal still gives up promptly.
function Navigation._derivedNodeBudget(distance)
    local base = math.max(1, math.floor(tonumber(U().config("navigationNodeBudget")) or 220))
    local reach = tonumber(distance)
    if reach == nil or reach ~= reach or reach <= 0 or reach == math.huge then
        return base
    end
    local perArea = math.max(0,
        tonumber(U().config("navigationNodeBudgetPerTileSquared")) or 6)
    local ceiling = math.max(base,
        math.floor(tonumber(U().config("navigationNodeBudgetMaximum")) or 1200))
    return math.max(base, math.min(ceiling, math.floor(reach * reach * perArea)))
end

-- Keep numeric identities inside PathSearch only. Route signatures, blockers,
-- work-route memory and diagnostics still use the shared string square keys.
function Navigation._pathNodeKey(square)
    local x, y, z = U().position(square)
    if x == nil then return nil end
    return Navigation._clearanceKey(x, y, z)
end

local pathSearchAdapter = {
    sameSquare = sameSquare,
    key = Navigation._pathNodeKey,
    heuristic = heuristic,
    neighbors = function(square, goal, options)
        -- Backward corpse hauling cannot safely pull the trailing grapple
        -- around a grid corner. Cardinal routes also avoid four extra native
        -- cardinal classifications for each diagonal considered by A*.
        return neighbors(square, goal, options and options.neighborRotation,
            options and options.draggingBody == true)
    end,
    edge = function(fromSquare, toSquare, options, allowOccupiedGoal)
        options = type(options) == "table" and options or {}
        if type(options.squareAdmission) == "function" then
            local admitted, allowed = pcall(options.squareAdmission, toSquare, fromSquare)
            if not admitted or allowed ~= true then
                return false, nil, "outside_admitted_area"
            end
        end
        options.allowOccupiedGoal = allowOccupiedGoal == true
        return passableEdge(fromSquare, toSquare, options.vegetationScale, options)
    end,
    nodeBudget = function(options)
        return Navigation._derivedNodeBudget(
            type(options) == "table" and options.routeDistance or nil)
    end,
}

-- Planar reach between the two ends, measured here rather than through
-- U.distance so building a job costs no distance call and no floor weighting:
-- a budget scales with ground to cover, not with height.
local function newBoundedPathJob(startSquare, goalSquare, options)
    if type(options) == "table" then
        local startX, startY = U().position(startSquare)
        local goalX, goalY = U().position(goalSquare)
        if startX ~= nil and goalX ~= nil then
            local dx, dy = goalX - startX, goalY - startY
            options.routeDistance = math.sqrt(dx * dx + dy * dy)
        else
            options.routeDistance = nil
        end
    end
    local adapter = pathSearchAdapter
    if type(options) == "table" and options.draggingBody == true then
        adapter = U().copyShallow(pathSearchAdapter)
        adapter.heuristic = function(square, goal)
            local x, y, z = U().position(square)
            local gx, gy, gz = U().position(goal)
            if x == nil or gx == nil then return math.huge end
            return math.abs(x - gx) + math.abs(y - gy)
                + math.abs((z or 0) - (gz or 0)) * 4
        end
    end
    if type(options) == "table" and options.reachabilityOnly == true then
        local movementEdge = adapter.edge
        adapter = U().copyShallow(adapter)
        adapter.edge = function(fromSquare, toSquare, edgeOptions)
            local passable, _, reason, object = movementEdge(
                fromSquare, toSquare, edgeOptions, false)
            if not passable then return false, math.huge, reason, object end
            -- Find a usable connection without optimizing the squad's eventual
            -- walking costs. Keep every blocker from the movement adapter.
            return true, heuristic(fromSquare, toSquare)
        end
    end
    return P().new(startSquare, goalSquare, options, adapter)
end

local function boundedPath(startSquare, goalSquare, options)
    local job = newBoundedPathJob(startSquare, goalSquare, options)
    local status, path, reason, expanded = P().resume(job, job.nodeBudget or 1)
    if status == "pending" then return nil, "budget", expanded end
    return path, reason, expanded
end

local function nearestGridCoordinate(value)
    if value >= 0 then return math.floor(value + 0.5) end
    return math.ceil(value - 0.5)
end

-- Common follow requests are short and cross completely open ground. Prove the
-- octile-straight route edge by edge before starting the resumable A-star job.
-- If any edge is blocked, hazardous, crowded or more expensive than open floor,
-- abandon this shortcut and let the full planner choose a detour.
local function fastOpenRouteWithinBatch(startSquare, goalSquare, options)
    options = type(options) == "table" and options or {}
    if options.stealthAvoidance == true or type(options.squarePenalty) == "function" then
        return nil, "scored_route_required"
    end
    local sx, sy, sz = U().position(startSquare)
    local gx, gy, gz = U().position(goalSquare)
    if sx == nil or gx == nil or math.floor(sz or 0) ~= math.floor(gz or 0) then
        return nil, "fast_route_floor_mismatch"
    end
    sx, sy, sz = math.floor(sx), math.floor(sy), math.floor(sz or 0)
    gx, gy = math.floor(gx), math.floor(gy)
    local dx, dy = gx - sx, gy - sy
    local steps = math.max(math.abs(dx), math.abs(dy))
    local maximum = math.floor(tonumber(options.maximumSteps)
        or tonumber(U().config("navigationFastFollowMaxSteps")) or 24)
    if steps <= 0 then return { startSquare }, nil end
    if maximum <= 0 or steps > maximum then return nil, "fast_route_out_of_range" end

    local path, current = { startSquare }, startSquare
    local previousX, previousY = sx, sy
    for step = 1, steps do
        local nextX = nearestGridCoordinate(sx + dx * step / steps)
        local nextY = nearestGridCoordinate(sy + dy * step / steps)
        local deltaX, deltaY = math.abs(nextX - previousX), math.abs(nextY - previousY)
        if deltaX > 1 or deltaY > 1 or deltaX + deltaY == 0 then
            return nil, "fast_route_invalid_step"
        end
        local nextSquare = U().gridSquare(nextX, nextY, sz)
        if nextSquare == nil then return nil, "fast_route_square_unavailable" end
        if type(options.squareAdmission) == "function" then
            local observed, admitted = pcall(options.squareAdmission, nextSquare, current)
            if not observed or admitted ~= true then return nil, "outside_admitted_area" end
        end
        options.allowOccupiedGoal = step == steps and options.allowOccupiedFinal ~= false
        local passable, cost, _, _, _, _, foliage = passableEdge(
            current, nextSquare, options.vegetationScale, options)
        local openCost = deltaX == 1 and deltaY == 1 and math.sqrt(2) or 1
        -- Comparing the whole cost against bare floor meant this shortcut could
        -- never fire outdoors in trees: every edge there carries a bush penalty
        -- or a tree-clearance surcharge. Each follow step of a tile or two then
        -- fell through to a full search that exhausted its budget, and the
        -- companion moved one tile at a time. Undergrowth is subtracted rather
        -- than allowed for, so a fence, a crowd or a remembered failure still
        -- sends the request to the planner exactly as before.
        local bare = tonumber(cost) and tonumber(cost) - (tonumber(foliage) or 0) or nil
        if passable ~= true or bare == nil or bare > openCost + 0.001 then
            return nil, "fast_route_requires_planner"
        end
        path[#path + 1] = nextSquare
        current, previousX, previousY = nextSquare, nextX, nextY
    end
    if not sameSquare(current, goalSquare) then return nil, "fast_route_goal_missed" end
    return path, nil
end

local function fastOpenRoute(startSquare, goalSquare, options)
    if SC.Topology and type(SC.Topology.withReadBatch) == "function" then
        return SC.Topology.withReadBatch(
            fastOpenRouteWithinBatch, startSquare, goalSquare, options)
    end
    return fastOpenRouteWithinBatch(startSquare, goalSquare, options)
end
Navigation._fastOpenRouteForRequest = fastOpenRoute
Navigation._fastOpenRouteForTests = fastOpenRoute

Navigation._fastOpenRouteWithinBatchForWorkRoutes = fastOpenRouteWithinBatch
Navigation._passableEdgeForWorkRoutes = passableEdge
Navigation._sameSquareForWorkRoutes = sameSquare
Navigation._adjacentStepForWorkRoutes = adjacentStep
Navigation.workRouteStats = function()
    return SC.WorkRoutes and SC.WorkRoutes.snapshot() or { entries = 0 }
end
local function finalizeWorkRouteSuccess(state, requestedKey, now)
    if requestedKey == nil or type(state) ~= "table"
        or state.workRouteKey ~= requestedKey or type(state.path) ~= "table"
        or (tonumber(state.pathIndex) or 1) < #state.path then return false end
    if state.finalizedWorkRoutePath == state.path
        and state.finalizedWorkRouteKey == requestedKey then return true end
    if state.activeWorkRoute then
        state.activeWorkRoute.successes =
            (tonumber(state.activeWorkRoute.successes) or 0) + 1
        state.activeWorkRoute.failures = 0
        state.activeWorkRoute.retryAt = nil
        state.activeWorkRoute.lastUsedAt = now
    elseif state.pathReason ~= "fast_stationary_route"
        and state.pathReason ~= "fast_open_route" then
        SC.WorkRoutes.record(requestedKey, state.path, now)
    end
    state.finalizedWorkRoutePath = state.path
    state.finalizedWorkRouteKey = requestedKey
    return true
end
Navigation._finalizeWorkRouteSuccess = finalizeWorkRouteSuccess
local function followTrackRouteWithinBatch(startSquare, goalSquare, track, options)
    if type(track) ~= "table" or track[1] == nil then return nil, "track_unavailable" end
    options = type(options) == "table" and options or {}
    if options.stealthAvoidance == true or type(options.squarePenalty) == "function" then
        return nil, "scored_route_required"
    end
    local maximum = math.max(2,
        math.floor(tonumber(U().config("formationTrackMaxSquares")) or 48))
    if #track > maximum then return nil, "track_too_long" end

    -- Open ground does not require literal breadcrumb replay. This is both a
    -- loop eraser and a string pull: a companion following a player around a
    -- circle takes the proven-clear chord to the current formation goal.
    local direct = fastOpenRouteWithinBatch(startSquare, goalSquare, options)
    if direct ~= nil then return direct, nil end

    -- When a portal blocks that chord, join a reachable point on the retained
    -- player track. Trying only the geometrically nearest point strands an actor
    -- on the wrong side of a fence/window because every nearby breadcrumb is
    -- beyond the barrier. Probe a bounded set, while always including the oldest
    -- retained approach point so the exact player crossing remains recoverable.
    local candidates = {}
    for index = 1, #track do
        local distance = U().distance(startSquare, track[index])
        candidates[#candidates + 1] = { index = index, distance = distance }
    end
    table.sort(candidates, function(left, right)
        if left.distance ~= right.distance then return left.distance < right.distance end
        return left.index < right.index
    end)
    local candidateLimit = math.max(1,
        math.floor(tonumber(U().config("formationTrackJoinCandidates")) or 12))
    local attempted, bestReason = {}, "track_join_blocked"

    local function routeFrom(joinIndex)
        attempted[joinIndex] = true
        local path, reason = fastOpenRouteWithinBatch(
            startSquare, track[joinIndex], options)
        if path == nil then return nil, reason or "track_join_blocked" end
        local current = path[#path]
        for index = joinIndex + 1, #track do
            local nextSquare = track[index]
            if nextSquare ~= nil and not sameSquare(current, nextSquare) then
                if not adjacentStep(current, nextSquare) then
                    return nil, "track_sample_gap"
                end
                options.allowOccupiedGoal = index == #track
                local passable = passableEdge(
                    current, nextSquare, options.vegetationScale, options)
                if passable ~= true then return nil, "track_edge_changed" end
                path[#path + 1] = nextSquare
                current = nextSquare
                if #path > maximum + 1 then return nil, "track_route_too_long" end
            end
        end
        if not sameSquare(current, goalSquare) then return nil, "track_goal_changed" end
        return path, nil
    end

    for rank = 1, math.min(#candidates, candidateLimit) do
        local path, reason = routeFrom(candidates[rank].index)
        if path ~= nil then return path, nil end
        bestReason = reason or bestReason
    end
    if not attempted[1] then
        local path, reason = routeFrom(1)
        if path ~= nil then return path, nil end
        bestReason = reason or bestReason
    end
    return nil, bestReason
end

local function followTrackRoute(startSquare, goalSquare, track, options)
    if SC.Topology and type(SC.Topology.withReadBatch) == "function" then
        return SC.Topology.withReadBatch(
            followTrackRouteWithinBatch, startSquare, goalSquare, track, options)
    end
    return followTrackRouteWithinBatch(startSquare, goalSquare, track, options)
end
Navigation._followTrackRouteForRequest = followTrackRoute
Navigation._followTrackRouteForTests = followTrackRoute

local function actualOpenSegmentWithinBatch(actor, targetX, targetY, targetZ, options)
    local actorX, actorY, actorZ = U().position(actor)
    if actorX == nil or targetX == nil
        or math.floor(actorZ or 0) ~= math.floor(targetZ or 0) then return false end
    local distance = math.sqrt((targetX - actorX)^2 + (targetY - actorY)^2)
    local samples = math.max(1, math.ceil(distance / 0.20))
    local previous = U().gridSquare(math.floor(actorX), math.floor(actorY),
        math.floor(actorZ or 0))
    if previous == nil then return false end
    options = U().copyShallow(options)
    options.allowOccupiedGoal = false
    for sample = 1, samples do
        local ratio = sample / samples
        local square = U().gridSquare(
            math.floor(actorX + (targetX - actorX) * ratio),
            math.floor(actorY + (targetY - actorY) * ratio),
            math.floor(targetZ or 0))
        if square == nil then return false end
        if not sameSquare(previous, square) then
            -- passableEdge answers "can a route cross this", which deliberately
            -- accepts a door to open, a window to climb and a fence to vault.
            -- A caller that is about to send a bare movement vector needs the
            -- narrower question, or it walks a companion into the barrier and
            -- never hands the crossing to the traversal owner. Undergrowth is
            -- still fine: a bush is a cost, not an action.
            -- Crowd cost makes an occupied tile expensive for a route, which
            -- is right when a planner can weigh it against a detour. A bare
            -- bearing has nothing to weigh it against and the segment check
            -- discards the cost, so the vector aimed straight at whoever was
            -- standing there.
            -- isSquareFree answers a static-topology question by contract, so
            -- the crowd guard added for the last review never saw a living
            -- occupant at all: a companion or zombie standing on open ground
            -- leaves it true. Ask the dynamic question instead, excluding the
            -- mover itself and the particles the utility already filters out.
            if options.directWalkOnly == true then
                local edge = Navigation.edgeAffordance(previous, square)
                local openDoor = options.allowOpenDoor == true and edge
                    and edge.kind == "door" and edge.object ~= nil
                    and objectOpen(edge.object)
                local blocker, blockerKind = U().movingBlocker(square, options.actor)
                -- A chair, desk or cooler can leave its tile statically free
                -- while its collision shape blocks a bare movement vector.
                -- The full route may weigh a passage around it; an unfinished
                -- route's provisional step must not walk into that shape.
                local furniture = U().squareOccupyingObject(square)
                local squareX, squareY = U().position(square)
                -- A conversation stops beside its partner; it does not enter
                -- that tile. Another person sharing the partner's tile must
                -- not be mistaken for an intervening body. Zombies, animals
                -- and pushable objects still block the direct line.
                local partnerSquareCrowd = options.allowGoalCharacterCrowd == true
                    and squareX == math.floor(targetX)
                    and squareY == math.floor(targetY)
                    and (blockerKind == "player_crowd"
                        or blockerKind == "companion_crowd"
                        or blockerKind == "actor_crowd")
                if (edge ~= nil and not openDoor)
                    or furniture ~= nil
                    or (blocker ~= nil and blocker ~= options.allowedBlocker
                        and not partnerSquareCrowd) then
                    return false
                end
            end
            local passable = passableEdge(previous, square,
                options.vegetationScale, options)
            if passable ~= true then return false end
            -- Camp areas are a union of rectangles, so a straight line between
            -- two admitted squares can leave the camp in the middle. The
            -- planner enforces this per square; a segment must too, or work
            -- routing escapes its own boundary while the real route is pending.
            if type(options.squareAdmission) == "function" then
                local observed, admitted = pcall(options.squareAdmission, square, previous)
                if not observed or admitted ~= true then return false end
            end
            previous = square
        end
    end
    return true
end

local function actualOpenSegment(actor, targetX, targetY, targetZ, options)
    if SC.Topology and type(SC.Topology.withReadBatch) == "function" then
        return SC.Topology.withReadBatch(actualOpenSegmentWithinBatch,
            actor, targetX, targetY, targetZ, options)
    end
    return actualOpenSegmentWithinBatch(actor, targetX, targetY, targetZ, options)
end
Navigation._actualOpenSegmentForTests = actualOpenSegment

-- Is the straight line from this actor to a world point provably walkable? Used
-- by combat before committing to a flanking position, so a companion never
-- crosses unproven ground to get around a zombie.
function Navigation.openSegment(actor, targetX, targetY, targetZ, options)
    if actor == nil or targetX == nil or targetY == nil then return false end
    options = type(options) == "table" and U().copyShallow(options) or {}
    options.actor = actor
    options.now = options.now or U().nowMs()
    options.directWalkOnly = true
    local _, _, actorZ = U().position(actor)
    return actualOpenSegment(actor, targetX, targetY, targetZ or actorZ, options) == true
end

-- Speech needs a clear line of sight, not a walkable route through the other
-- person's tile. A vehicle, chair or low obstacle can block a route while the
-- two people can still plainly see and speak to each other. The direct route
-- remains a fallback when the square LOS probe is unavailable or conservative.
function Navigation.conversationSightLine(from, to)
    local utility = U()
    local fromSquare = utility.squareOf(from)
    local toSquare = utility.squareOf(to)
    if not fromSquare or not toSquare then return false end
    return utility.canSee(fromSquare, toSquare) == true
        or utility.canSee(toSquare, fromSquare) == true
end

function Navigation.conversationAccess(actor, partner)
    local utility = U()
    if not utility or not utility.sameFloor(actor, partner) then return false end
    local x, y, z = utility.position(partner)
    if x == nil then return false end
    if Navigation.conversationSightLine(actor, partner) then return true end
    return actualOpenSegment(actor, x, y, z, {
        actor = actor, allowedBlocker = partner,
        allowOpenDoor = true, directWalkOnly = true,
        allowGoalCharacterCrowd = true,
    }) == true
end

-- When two people are already within speaking distance but a vehicle,
-- furniture or a wall clips the direct line, Positioning may ask for another
-- standing square. Check the line from that square's centre while retaining
-- the real companion as the topology and crowd owner. The square's getX/Y
-- report its corner, which can otherwise reject an open side of a doorway.
function Navigation.conversationStandAccessible(actor, standSquare, partner)
    local utility = U()
    if not utility or not utility.sameFloor(standSquare, partner) then return false end
    local sx, sy, sz = utility.position(standSquare)
    local px, py, pz = utility.position(partner)
    if sx == nil or px == nil then return false end
    if Navigation.conversationSightLine(standSquare, partner) then return true end
    return actualOpenSegment({ x = math.floor(sx) + 0.5,
        y = math.floor(sy) + 0.5, z = sz }, px, py, pz, {
        actor = actor, allowedBlocker = partner,
        allowOpenDoor = true, directWalkOnly = true,
        allowGoalCharacterCrowd = true,
    }) == true
end

-- Aim sustained manual travel several proven-open tiles ahead. The route and
-- first-square reservation remain authoritative; only the movement vector is
-- blended. Follow/regroup and explicit continuous approaches use this to remove
-- the tile-centre staircase and its abrupt 45/90-degree turns without cutting a
-- wall, closed portal, vehicle or hazardous edge.
local function continuousFollowVector(actor, state, sourceSquare, intent)
    if not actor or type(state) ~= "table" or type(state.path) ~= "table"
        or type(intent) ~= "table" then return nil end
    -- A stealth route bends around a threat on purpose. Smoothing asks only
    -- whether a straight chord to a later waypoint is physically clear, with
    -- neither the stealth flag nor the square penalty that produced the bend,
    -- so it could quietly straighten the detour back out during execution and
    -- walk the companion past the thing it was avoiding. fastOpenRoute refuses
    -- a scored route when it is told about one; here it was never told. Leave
    -- a scored route with the shape its scoring gave it.
    if intent.stealthAvoidance == true or state.pathStealthAvoidance == true then
        return nil
    end
    if intent.action ~= "follow_formation" and intent.action ~= "regroup"
        and intent.continuousApproach ~= true then return nil end
    local first = math.max(2, math.floor(tonumber(state.pathIndex) or 2))
    if state.path[first] == nil then return nil end
    -- Keep the chosen grid corner by seating instead of smoothing it into a
    -- diagonal through a furniture footprint that the square test misses.
    if Navigation._furnitureClearanceCost(sourceSquare) > 0
        or Navigation._furnitureClearanceCost(state.path[first]) > 0 then
        return nil
    end
    local lookahead = math.max(1, math.floor(tonumber(
        U().config("navigationContinuousFollowLookahead")) or 6))
    local last = math.min(#state.path, first + lookahead - 1)
    local openLast, previous = first - 1, sourceSquare
    for index = first, last do
        local candidate = state.path[index]
        if candidate == nil or Navigation.edgeAffordance(previous, candidate) ~= nil then break end
        openLast, previous = index, candidate
    end
    if openLast < first then return nil end

    local options = {
        actor = actor,
        blockedEdges = state.blockedEdges,
        blockedSquares = state.blockedSquares,
        routeMemory = state.routeMemory,
        allowHazards = intent.urgent == true,
        allowOccupiedFinal = false,
        -- The actor's position can send the chord across a different edge
        -- than the grid route. Bare steering cannot cross that edge's portal.
        directWalkOnly = true,
        now = U().nowMs(),
    }
    for index = openLast, first, -1 do
        local candidate = state.path[index]
        local route = fastOpenRoute(sourceSquare, candidate, options)
        if route ~= nil then
            local targetX, targetY, targetZ = U().position(candidate)
            targetX, targetY = targetX and targetX + 0.5, targetY and targetY + 0.5
            local intercept = index == #state.path and intent.interceptPosition or nil
            if type(intercept) == "table" and tonumber(intercept.x)
                and tonumber(intercept.y)
                and math.floor(intercept.x) == math.floor(targetX or math.huge)
                and math.floor(intercept.y) == math.floor(targetY or math.huge)
                and math.floor(intercept.z or targetZ or 0) == math.floor(targetZ or 0) then
                targetX, targetY, targetZ = intercept.x, intercept.y, intercept.z or targetZ
            end
            local actorX, actorY = U().position(actor)
            if actorX ~= nil and targetX ~= nil
                and actualOpenSegment(actor, targetX, targetY, targetZ, options) then
                return targetX - actorX, targetY - actorY, candidate, index
            end
        end
    end
    return nil
end
Navigation._continuousFollowVectorForTests = continuousFollowVector
Navigation._continuousFollowVectorForRequest = continuousFollowVector

-- Where to head while the route is still being planned. Planning deliberately
-- holds the companion still, which is invisible on open ground and several
-- seconds of standing in woodland, where the search has to wind. Aim at the
-- goal instead -- but only as far along that bearing as the ground is provably
-- open, and only a few tiles, so a trunk or a wall in the way means waiting
-- exactly as before rather than walking into it. The bearing is almost always
-- right for a follow; the bound is what keeps it honest when it is not.
function Navigation._provisionalAdvance(actor, state, goalSquare, intent, now)
    if U().config("navigationProvisionalStepping") ~= true then return nil end
    -- A stealth route is being planned precisely to avoid what the straight
    -- bearing crosses. The planner is given the threat overlay and a per-square
    -- penalty; this helper has neither, and its segment check asks only whether
    -- an edge can be crossed, not whether crossing it is safe. Setting off on
    -- the bearing would walk toward the danger the unfinished route exists to
    -- go around, which is worse than the pause it was meant to remove.
    if type(intent) == "table" and intent.stealthAvoidance == true then return nil end
    -- A nearby shelf can be on the far side of a wall. Keep the search origin
    -- stable until the route picks a reachable standing square and approach.
    if type(intent) == "table" and intent.action == "move_to_base_storage" then return nil end
    if actor == nil or type(state) ~= "table" or goalSquare == nil then return nil end
    local limit = math.max(1, math.floor(
        tonumber(U().config("navigationProvisionalAdvanceLimit")) or 3))
    if (tonumber(state.provisionalAdvances) or 0) >= limit then return nil end
    local actorX, actorY, actorZ = U().position(actor)
    local goalX, goalY, goalZ = U().position(goalSquare)
    if actorX == nil or goalX == nil
        or math.floor(actorZ or 0) ~= math.floor(goalZ or 0) then return nil end
    local dx, dy = (goalX + 0.5) - actorX, (goalY + 0.5) - actorY
    local span = math.sqrt(dx * dx + dy * dy)
    if span < 1 then return nil end
    local options = {
        actor = actor,
        blockedEdges = state.blockedEdges,
        blockedSquares = state.blockedSquares,
        routeMemory = state.routeMemory,
        allowHazards = type(intent) == "table" and intent.urgent == true,
        allowOccupiedFinal = false,
        -- This dispatches a movement vector, not a route: nothing downstream
        -- will open a door or climb a window for it.
        directWalkOnly = true,
        draggingBody = type(intent) == "table" and intent.draggingBody == true,
        now = now or U().nowMs(),
    }
    if type(intent) == "table" and intent.workCampOnly == true then
        options.squareAdmission = function(square)
            return SC.Navigation._workSquareAdmitted(square, intent)
        end
    end
    -- Furthest provable point first: a shorter hop aims worse but is still
    -- progress, and one blocked sample must not veto the whole bearing.
    local reach = math.min(span, math.max(1,
        tonumber(U().config("navigationProvisionalReach")) or 3))
    while reach >= 1 do
        local targetX = actorX + dx / span * reach
        local targetY = actorY + dy / span * reach
        if actualOpenSegment(actor, targetX, targetY, actorZ, options) then
            return targetX - actorX, targetY - actorY,
                U().gridSquare(math.floor(targetX), math.floor(targetY),
                    math.floor(actorZ or 0))
        end
        reach = reach - 1
    end
    return nil
end

local function egressNeighbors(square)
    local utility = U()
    local x, y, z = utility.position(square)
    if not x then return {} end
    local result = {}
    for _, delta in ipairs(cardinalOffsets) do
        local other = utility.gridSquare(x + delta[1], y + delta[2], z)
        if other then result[#result + 1] = other end
    end
    if squareHasStairs(square) then
        for _, dz in ipairs(verticalOffsets) do
            local vertical = utility.gridSquare(x, y, z + dz)
            if vertical then result[#result + 1] = vertical end
            for _, delta in ipairs(cardinalOffsets) do
                vertical = utility.gridSquare(x + delta[1], y + delta[2], z + dz)
                if vertical then result[#result + 1] = vertical end
            end
        end
    end
    return result
end

local function withinEgressRadius(startSquare, square)
    local utility = U()
    local sx, sy, sz = utility.position(startSquare)
    local x, y, z = utility.position(square)
    if not sx or not x then return false end
    local radius = utility.config("navigationEgressRadius") or 18
    return math.abs(x - sx) + math.abs(y - sy) + math.abs((z or 0) - (sz or 0)) * 4 <= radius
end

local function boundedOutdoorPath(startSquare, vegetationScale, actor)
    if not startSquare then return nil, "invalid_square", 0 end
    if squareIsOutdoor(startSquare) then return { startSquare }, nil, 0 end
    local startKey = squareKey(startSquare)
    if not startKey then return nil, "invalid_square", 0 end
    local nodes = {
        [startKey] = { square = startSquare, g = 0, f = 0, h = 0, parent = nil, seq = 0 },
    }
    local open, closed = { { key = startKey, f = 0, h = 0, seq = 0 } }, {}
    local seqCounter = 0
    local expanded = 0
    local nodeBudget = U().config("navigationEgressNodeBudget") or 160
    -- A walkable neighbour beyond the search radius means "not found nearby",
    -- not "sealed". Report that separately so callers do not treat a large
    -- floor or a long stair route as a trap.
    local clipped = false

    while #open > 0 and expanded < nodeBudget do
        local entry = P().heapPop(open)
        local bestKey = entry and entry.key or nil
        local current = bestKey and nodes[bestKey] or nil
        -- Dijkstra is still the right search for "nearest outdoor square"; use the
        -- same heap/lazy-deletion machinery as A* so the bounded scan is O(E log V)
        -- instead of repeatedly linearly scanning and removing from the open list.
        if current and not closed[bestKey] and entry.f == current.g then
            if bestKey ~= startKey and squareIsOutdoor(current.square) then
                return P().reconstruct(nodes, bestKey), nil, expanded
            end
            closed[bestKey] = true
            expanded = expanded + 1
            for _, otherSquare in ipairs(egressNeighbors(current.square)) do
                local otherKey = squareKey(otherSquare)
                local inside = otherKey and withinEgressRadius(startSquare, otherSquare)
                if otherKey and not inside and not clipped and not closed[otherKey]
                    and passableEdge(current.square, otherSquare, vegetationScale,
                        { actor = actor }) then
                    clipped = true
                end
                if otherKey and not closed[otherKey] and inside then
                    local passable, cost = passableEdge(
                        current.square, otherSquare, vegetationScale, { actor = actor })
                    if passable then
                        local tentative = current.g + cost
                        local known = nodes[otherKey]
                        if not known or tentative < known.g then
                            local seq = known and known.seq
                            if seq == nil then
                                seqCounter = seqCounter + 1
                                seq = seqCounter
                            end
                            nodes[otherKey] = {
                                square = otherSquare, g = tentative, f = tentative,
                                h = 0, parent = bestKey, seq = seq,
                            }
                            P().heapPush(open, {
                                key = otherKey, f = tentative, h = 0, seq = seq,
                            })
                        end
                    end
                end
            end
        end
    end
    return nil, expanded >= nodeBudget and "budget"
        or clipped and "egress_radius_limit" or "no_loaded_outdoor_route", expanded
end

local function reversedTrailPath(state, currentSquare, actor)
    local trail = state.indoorTrail or {}
    if #trail < 2 or not sameSquare(trail[#trail], currentSquare) then return nil end
    local path = { currentSquare }
    local previous = currentSquare
    for index = #trail - 1, 1, -1 do
        local square = trail[index]
        local passable = passableEdge(previous, square, nil, { actor = actor })
        if not passable then return nil end
        path[#path + 1] = square
        previous = square
    end
    return path
end

local function refreshEgress(state, currentSquare, now, actor)
    if squareIsOutdoor(currentSquare) then
        state.egressPath, state.egressTarget, state.egressReason = nil, nil, "already_outdoors"
        state.egressOriginKey = nil
        return
    end
    if now < (state.nextEgressScanAt or 0) then return end
    state.egressOriginKey = squareKey(currentSquare)
    local path, reason, expanded = boundedOutdoorPath(currentSquare, 1, actor)
    local emergency = pathHasBush(path)
    if not path then
        path, reason, expanded = boundedOutdoorPath(currentSquare,
            U().config("navigationEmergencyVegetationScale") or 0.2, actor)
        emergency = pathHasBush(path)
    end
    state.egressPath = path
    state.egressTarget = path and path[#path] or nil
    state.egressEmergencyVegetation = emergency == true
    state.egressReason = reason
    state.egressExpandedNodes = expanded
    state.nextEgressScanAt = now + (U().config("navigationEgressRefreshMs") or 2500)
end

local function routePoint(value, remembered)
    if value == nil then return nil end
    local record = type(value) == "table" and value or nil
    local x = record and tonumber(record.x) or nil
    local y = record and tonumber(record.y) or nil
    local z = record and tonumber(record.z) or nil
    if x == nil or y == nil then
        x, y, z = U().position(record and (record.actor or record.square) or value)
    end
    if x == nil or y == nil then return nil end
    return {
        x = x, y = y, z = z or 0,
        obstructed = record and record.obstructed == true or false,
        attacking = record and record.attacking == true or false,
        remembered = remembered == true,
    }
end

-- Capture each moving actor once, cooperatively, before evaluating route nodes.
-- Scoring then compares plain numbers instead of multiplying Kahlua-to-Java
-- getX/getY/getZ calls by path length and crowd size.
local function newRouteEvaluationContext(snapshot, options)
    snapshot = type(snapshot) == "table" and snapshot or {}
    options = type(options) == "table" and options or {}
    local dangerSnapshot = options.stealthOverlay or snapshot
    return {
        threats = {}, allies = {}, stealthAvoidance = options.stealthAvoidance == true,
        visibleRadius = math.max(1, tonumber(U().config("navigationStealthVisibleRadius")) or 10),
        obstructedRadius = math.max(1, tonumber(U().config("navigationStealthObstructedRadius")) or 6),
        closeRadius = math.max(0.5, tonumber(U().config("navigationStealthCloseRadius")) or 4),
        basePenalty = math.max(0, tonumber(U().config("navigationStealthThreatPenalty")) or 36),
        closePenalty = math.max(0, tonumber(U().config("navigationStealthClosePenalty")) or 90),
        snapshot = snapshot, dangerSnapshot = dangerSnapshot,
        stage = "threats", index = 1, ready = false,
    }
end

local function resumeRouteEvaluationContext(context, slice)
    if context.ready == true then return true end
    if context.source == nil then
        context.source = type(context.dangerSnapshot.threats) == "table"
            and context.dangerSnapshot.threats
            or (type(context.snapshot.threats) == "table" and context.snapshot.threats or {})
        context.threatLimit = context.stealthAvoidance and 24 or 16
    end
    while context.stage == "threats"
        and context.index <= math.min(#context.source, context.threatLimit) do
        if slice and P().sliceExpired(slice) then return false end
        local point = routePoint(context.source[context.index], false)
        if point then context.threats[#context.threats + 1] = point end
        context.index = context.index + 1
    end
    if context.stage == "threats" then
        if #context.source == 0 and type(context.dangerSnapshot.lastKnownDanger) == "table" then
            if slice and P().sliceExpired(slice) then return false end
            local point = routePoint(context.dangerSnapshot.lastKnownDanger, true)
            if point then context.threats[1] = point end
        end
        context.stage, context.index = "allies", 1
        context.source = type(context.snapshot.allies) == "table"
            and context.snapshot.allies or {}
    end
    while context.stage == "allies" and context.index <= #context.source do
        if slice and P().sliceExpired(slice) then return false end
        local point = routePoint(context.source[context.index], false)
        if point then context.allies[#context.allies + 1] = point end
        context.index = context.index + 1
    end
    if context.stage == "allies" then
        context.stage = "player"
    end
    if context.stage == "player" then
        local player = context.snapshot.player
        if type(player) == "table" and player.actor then
            if slice and P().sliceExpired(slice) then return false end
            local point = routePoint(player, false)
            if point then context.allies[#context.allies + 1] = point end
        end
        context.stage = "complete"
    end
    context.ready, context.source = true, nil
    context.snapshot, context.dangerSnapshot = nil, nil
    return true
end

local function routeEvaluationContext(snapshot, options)
    local context = newRouteEvaluationContext(snapshot, options)
    resumeRouteEvaluationContext(context)
    return context
end

local function pointDistanceSq(x, y, z, point)
    local dx, dy, dz = x - point.x, y - point.y, (z or 0) - (point.z or 0)
    return dx * dx + dy * dy + dz * dz * 9
end

local function routeDangerAt(x, y, z, context)
    if x == nil or type(context) ~= "table" then return 0 end
    local total = 0
    if context.stealthAvoidance == true then
        for _, threat in ipairs(context.threats or {}) do
            local distance = math.sqrt(math.max(0, pointDistanceSq(x, y, z, threat)))
            local radius = threat.obstructed and context.obstructedRadius or context.visibleRadius
            if threat.remembered then radius = math.min(radius, context.obstructedRadius) end
            if distance < radius then
                local penalty = context.basePenalty * ((radius - distance) / radius)
                if distance < context.closeRadius then
                    penalty = penalty + context.closePenalty
                        * ((context.closeRadius - distance) / context.closeRadius + 0.25)
                end
                if threat.attacking then penalty = penalty * 1.25 end
                total = total + penalty
            end
        end
        return total
    end
    for _, threat in ipairs(context.threats or {}) do
        local distanceSq = pointDistanceSq(x, y, z, threat)
        if distanceSq <= 2.25 then total = total + 5
        elseif distanceSq <= 6.25 then total = total + 2
        elseif distanceSq <= 12.25 then total = total + 0.5 end
    end
    return total
end

local function routeDanger(path, snapshot, options, context)
    if type(path) ~= "table" or type(snapshot) ~= "table" then return 0 end
    options = type(options) == "table" and options or {}
    context = context or routeEvaluationContext(snapshot, options)
    local last = options.stealthAvoidance == true and #path or math.min(#path, 6)
    local danger = 0
    for index = 2, last do
        local x, y, z = U().position(path[index])
        danger = danger + routeDangerAt(x, y, z, context)
    end
    return danger
end

local function routeCrowding(path, snapshot, context)
    if type(path) ~= "table" or type(snapshot) ~= "table" then return 0 end
    context = context or routeEvaluationContext(snapshot, {})
    local crowding = 0
    for index = 2, math.min(#path, 7) do
        local x, y, z = U().position(path[index])
        if x ~= nil then
            for _, other in ipairs(context.allies or {}) do
                local distanceSq = pointDistanceSq(x, y, z, other)
                if distanceSq <= 0.81 then crowding = crowding + 2
                elseif distanceSq <= 2.25 then crowding = crowding + 0.5 end
            end
        end
    end
    return crowding
end

local function routeTurns(path)
    if type(path) ~= "table" or #path < 3 then return 0 end
    local turns, lastX, lastY, lastZ = 0, nil, nil, nil
    for index = 2, #path do
        local ax, ay, az = U().position(path[index - 1])
        local bx, by, bz = U().position(path[index])
        if ax and bx then
            local dx, dy, dz = bx - ax, by - ay, (bz or 0) - (az or 0)
            if lastX ~= nil and (dx ~= lastX or dy ~= lastY or dz ~= lastZ) then
                turns = turns + 1
            end
            lastX, lastY, lastZ = dx, dy, dz
        end
    end
    return turns
end

local function routeTraversalCost(path, options)
    if type(path) ~= "table" then return math.huge end
    local cost, hasBush = 0, false
    for index = 2, #path do
        local passable, edgeCost, _, _, _, edgeHasBush =
            passableEdge(path[index - 1], path[index],
                options and options.vegetationScale, options)
        if not passable then return math.huge end
        cost = cost + edgeCost
        hasBush = hasBush or edgeHasBush == true
    end
    return cost, hasBush
end

local function routeSignature(path)
    local parts = {}
    for _, square in ipairs(path or {}) do parts[#parts + 1] = tostring(squareKey(square)) end
    return table.concat(parts, ">")
end

local function routeEvaluation(path, snapshot, originalIndex, options)
    local context = routeEvaluationContext(snapshot, options)
    local traversal, hasBush = routeTraversalCost(path, options)
    local danger = routeDanger(path,
        options and options.stealthOverlay or snapshot, options, context)
    local crowding = routeCrowding(path, snapshot, context)
    local turns = routeTurns(path)
    return {
        path = path,
        originalIndex = originalIndex,
        traversal = traversal,
        danger = danger,
        crowding = crowding,
        turns = turns,
        signature = routeSignature(path),
        emergencyVegetation = hasBush == true,
        score = traversal + danger * (options and options.stealthAvoidance and 1 or 4)
            + crowding * 2 + turns * 0.15,
    }
end

-- The incremental route chooser must time-slice scoring as well as A*. In
-- particular, rechecking traversal cost can otherwise issue a whole path's
-- worth of native obstacle queries after its search deadline has expired.
local function resumeRouteEvaluation(job, path, originalIndex, slice)
    if not resumeRouteEvaluationContext(job.evaluationContext, slice) then return nil end
    local evaluation = job.pendingEvaluation
    if not evaluation then
        local firstX, firstY, firstZ = U().position(path[1])
        evaluation = { path = path, originalIndex = originalIndex, index = 2,
            traversal = 0, danger = 0, crowding = 0, turns = 0,
            context = job.evaluationContext,
            previousX = firstX, previousY = firstY, previousZ = firstZ,
            signatureParts = { tostring(squareKey(path[1])) },
            emergencyVegetation = false }
        job.pendingEvaluation = evaluation
    end
    local options = job.pathOptions or {}
    while evaluation.index <= #path do
        if P().sliceExpired(slice) then return nil end
        local index = evaluation.index
        local previous, square = path[index - 1], path[index]
        if evaluation.traversal < math.huge then
            local passable, cost, _, _, _, hasBush = passableEdge(
                previous, square, options.vegetationScale, options)
            evaluation.traversal = passable and evaluation.traversal + cost or math.huge
            evaluation.emergencyVegetation = evaluation.emergencyVegetation
                or hasBush == true
        end
        local bx, by, bz = U().position(square)
        if options.stealthAvoidance == true or index <= 6 then
            evaluation.danger = evaluation.danger
                + routeDangerAt(bx, by, bz, evaluation.context)
        end
        if index <= 7 and bx ~= nil then
            for _, other in ipairs(evaluation.context.allies or {}) do
                local distanceSq = pointDistanceSq(bx, by, bz, other)
                if distanceSq <= 0.81 then evaluation.crowding = evaluation.crowding + 2
                elseif distanceSq <= 2.25 then evaluation.crowding = evaluation.crowding + 0.5 end
            end
        end
        if evaluation.previousX and bx then
            local dx, dy, dz = bx - evaluation.previousX, by - evaluation.previousY,
                (bz or 0) - (evaluation.previousZ or 0)
            if evaluation.lastX ~= nil and (dx ~= evaluation.lastX
                or dy ~= evaluation.lastY or dz ~= evaluation.lastZ) then
                evaluation.turns = evaluation.turns + 1
            end
            evaluation.lastX, evaluation.lastY, evaluation.lastZ = dx, dy, dz
        end
        evaluation.previousX, evaluation.previousY, evaluation.previousZ = bx, by, bz
        local key = bx ~= nil and (tostring(math.floor(bx)) .. ":"
            .. tostring(math.floor(by)) .. ":" .. tostring(math.floor(bz or 0)))
            or tostring(squareKey(square))
        evaluation.signatureParts[#evaluation.signatureParts + 1] = key
        evaluation.index = index + 1
    end
    job.pendingEvaluation = nil
    return { path = path, originalIndex = originalIndex, traversal = evaluation.traversal,
        danger = evaluation.danger, crowding = evaluation.crowding, turns = evaluation.turns,
        signature = table.concat(evaluation.signatureParts, ">"),
        nodeKeys = evaluation.signatureParts,
        emergencyVegetation = evaluation.emergencyVegetation == true,
        score = evaluation.traversal + evaluation.danger * (options.stealthAvoidance and 1 or 4)
            + evaluation.crowding * 2 + evaluation.turns * 0.15 }
end

local function chooseFollowRoute(startSquare, goalSquare, snapshot, pathOptions)
    local utility = U()
    pathOptions = type(pathOptions) == "table" and pathOptions or {}
    local primary, reason, expanded = boundedPath(startSquare, goalSquare, pathOptions)
    if not primary then return nil, reason, expanded, nil end
    local primaryEvaluation = routeEvaluation(primary, snapshot, 1, pathOptions)
    local candidates = { primaryEvaluation }
    local signatures = { [primaryEvaluation.signature] = true }
    local minimumLength = utility.config("navigationAlternativeMinLength") or 6
    local maximum = math.max(1, math.min(3,
        math.floor(tonumber(utility.config("navigationAlternativeRoutes")) or 3)))
    local totalExpanded = expanded or 0

    if #primary >= minimumLength and maximum > 1 then
        local penalties = {}
        local diversity = utility.config("navigationRouteDiversityPenalty") or 3.5
        for attempt = 2, maximum do
            local previous = candidates[#candidates].path
            for index = 2, math.min(#previous - 1, 12) do
                local key = Navigation._pathNodeKey(previous[index])
                if key then penalties[key] = (penalties[key] or 0) + diversity end
            end
            local alternativeOptions = U().copyShallow(pathOptions)
            alternativeOptions.nodeBudget = utility.config("navigationAlternativeNodeBudget") or 80
            alternativeOptions.neighborRotation = attempt - 1
            alternativeOptions.penalties = penalties
            local alternative, _, alternativeExpanded = boundedPath(startSquare, goalSquare, alternativeOptions)
            totalExpanded = totalExpanded + (alternativeExpanded or 0)
            local evaluation = alternative and routeEvaluation(
                alternative, snapshot, #candidates + 1, pathOptions) or nil
            if evaluation and not signatures[evaluation.signature] then
                signatures[evaluation.signature] = true
                candidates[#candidates + 1] = evaluation
            end
        end
    end

    table.sort(candidates, function(a, b)
        if a.score == b.score then return a.originalIndex < b.originalIndex end
        return a.score < b.score
    end)
    local selected = candidates[1]
    return selected.path, nil, totalExpanded, {
        candidateCount = #candidates,
        selectedOriginalIndex = selected.originalIndex,
        selectedScore = selected.score,
        selectedDanger = selected.danger,
        selectedSignature = selected.signature,
        selectedEmergencyVegetation = selected.emergencyVegetation == true,
        routes = candidates,
    }
end

local function finalizeRouteSearch(job, reason)
    job.complete = true
    job.reason = reason
    if #job.candidates > 0 then
        table.sort(job.candidates, function(left, right)
            if left.score == right.score then return left.originalIndex < right.originalIndex end
            return left.score < right.score
        end)
        local selected = job.candidates[1]
        job.path = selected.path
        job.reason = nil
        job.report = {
            candidateCount = #job.candidates,
            selectedOriginalIndex = selected.originalIndex,
            selectedScore = selected.score,
            selectedDanger = selected.danger,
            selectedSignature = selected.signature,
            selectedEmergencyVegetation = selected.emergencyVegetation == true,
            routes = job.candidates,
        }
    end
    return job
end

-- A search that found no route still knows the closest ground it reached.
-- Handing that back turns a dead stop into progress: the companion walks as far
-- toward the goal as it can prove, and the next attempt starts from there. A
-- goal that is genuinely walled off ends with the companion standing at the
-- nearest point to it, which is both sensible to watch and self-terminating --
-- the replan from there gains nothing and fails for real.
function Navigation._partialRouteFor(job)
    if U().config("navigationPartialRoutes") ~= true then return nil end
    if type(job) ~= "table" or type(job.search) ~= "table" then return nil end
    if type(P().partialPath) ~= "function" then return nil end
    local path = P().partialPath(job.search,
        tonumber(U().config("navigationPartialRouteMinimumGain")) or 2)
    return path
end

local function newRouteSearchJob(startSquare, goalSquare, snapshot, pathOptions, alternatives)
    pathOptions = type(pathOptions) == "table" and pathOptions or {}
    return {
        startSquare = startSquare,
        goalSquare = goalSquare,
        startKey = squareKey(startSquare),
        goalKey = squareKey(goalSquare),
        snapshot = snapshot,
        pathOptions = pathOptions,
        evaluationContext = newRouteEvaluationContext(snapshot, pathOptions),
        alternatives = alternatives == true,
        phase = "primary",
        search = newBoundedPathJob(startSquare, goalSquare, pathOptions),
        candidates = {},
        signatures = {},
        penalties = {},
        attempt = 1,
        totalExpanded = 0,
        complete = false,
    }
end

local function startAlternativeSearch(job)
    local utility = U()
    local previousEvaluation = job.candidates[#job.candidates]
    local previous = previousEvaluation and previousEvaluation.path or nil
    if not previous then return false end
    local diversity = utility.config("navigationRouteDiversityPenalty") or 3.5
    for index = 2, math.min(#previous - 1, 12) do
        local key = Navigation._pathNodeKey(previous[index])
        if key then job.penalties[key] = (job.penalties[key] or 0) + diversity end
    end
    local options = utility.copyShallow(job.pathOptions)
    options.nodeBudget = utility.config("navigationAlternativeNodeBudget") or 80
    options.neighborRotation = job.attempt - 1
    options.penalties = job.penalties
    job.search = newBoundedPathJob(job.startSquare, job.goalSquare, options)
    job.phase = "alternative"
    return true
end

-- Running out of expansions does not prove the goal unreachable. Extend the
-- existing frontier once instead of searching the same squares a second time.
-- Reweighting vegetation here would invalidate the scores already in the open
-- heap, so a continued search keeps the original route costs.
-- How many times this exact goal has run out of thinking from ground the
-- companion has not left. Going round a building means exploring away from the
-- goal first, which a distance-led search does last and a modest budget never
-- reaches -- so a companion stood at the wall with the player audible on the
-- other side. After a couple of honest failures, spend properly once.
function Navigation._noteBudgetFailure(state, goalSquare, now)
    if type(state) ~= "table" then return 0 end
    local key = tostring(squareKey(goalSquare))
    if state.budgetFailureGoal ~= key then
        state.budgetFailureGoal, state.budgetFailureCount = key, 0
    end
    state.budgetFailureCount = (tonumber(state.budgetFailureCount) or 0) + 1
    state.budgetFailureAt = now
    return state.budgetFailureCount
end

function Navigation._clearBudgetFailures(state)
    if type(state) ~= "table" then return end
    state.budgetFailureGoal, state.budgetFailureCount = nil, nil
end

-- The budget a fresh search for this goal deserves, given how often it has
-- already failed. Bounded and one tier only: this buys a detour, not a licence
-- to search the county.
function Navigation._detourNodeBudget(state, derived)
    derived = math.max(1, math.floor(tonumber(derived) or 1))
    if type(state) ~= "table" then return derived end
    local threshold = math.max(1, math.floor(
        tonumber(U().config("navigationDetourFailureThreshold")) or 2))
    if (tonumber(state.budgetFailureCount) or 0) < threshold then return derived end
    return math.max(derived, math.floor(
        tonumber(U().config("navigationDetourNodeBudget")) or 6000))
end

-- Options for a fresh search, with the budget raised once this goal has proved
-- it needs a detour. A caller that pinned its own ceiling is left alone: that
-- was its deliberate answer.
function Navigation._detourPathOptions(state, options, fromSquare, toSquare)
    if type(options) ~= "table" then return options end
    if tonumber(options.nodeBudget) ~= nil then return options end
    local threshold = math.max(1, math.floor(
        tonumber(U().config("navigationDetourFailureThreshold")) or 2))
    if type(state) ~= "table" then return options end
    -- The escalation belongs to the goal that earned it. The count is only
    -- rewritten when the *next failure* is recorded, so between a failure at A
    -- and the first failure at B the count still reads A's -- and B's very
    -- first search was handed the six-thousand-node ceiling A had paid for.
    if state.budgetFailureGoal ~= tostring(squareKey(toSquare)) then return options end
    if (tonumber(state.budgetFailureCount) or 0) < threshold then return options end
    local raised = U().copyShallow(options)
    local fx, fy = U().position(fromSquare)
    local tx, ty = U().position(toSquare)
    local span = (fx ~= nil and tx ~= nil)
        and math.sqrt((tx - fx) ^ 2 + (ty - fy) ^ 2) or nil
    raised.nodeBudget = Navigation._detourNodeBudget(state,
        Navigation._derivedNodeBudget(span))
    return raised
end

function Navigation._startBudgetRetrySearch(job)
    if job.budgetRetried == true then return false end
    -- A caller that pinned its own ceiling -- the alternative-route pass, the
    -- egress scan -- asked for exactly that much work. Running out is its
    -- answer, not a budget that needs raising. Only a route taking the derived
    -- budget is retried.
    if tonumber(type(job.pathOptions) == "table" and job.pathOptions.nodeBudget) ~= nil then
        return false
    end
    local utility = U()
    local search = job.search
    if type(search) ~= "table" or type(search.open) ~= "table"
        or #search.open == 0 then return false end
    job.budgetRetried = true
    local options = utility.copyShallow(job.pathOptions)
    options.nodeBudget = math.max(
        math.floor(tonumber(search.nodeBudget) or 0) + 1,
        math.floor(tonumber(utility.config("navigationBudgetRetryNodeBudget")) or 2400))
    job.pathOptions = options
    search.options = options
    search.nodeBudget = options.nodeBudget
    search.complete, search.reason = false, nil
    search.failureClass, search.nativeFallbackAllowed = nil, nil
    -- The resumed search reports its cumulative expansions at completion.
    job.totalExpanded = math.max(0, (tonumber(job.totalExpanded) or 0)
        - (tonumber(search.expanded) or 0))
    job.phase = "primary"
    return true
end

-- A local certificate for the case where an unreachable room is surrounded by
-- a much larger loaded outdoor search area. The normal search has already used
-- its larger retry budget. Inspect every loaded square in the target room and
-- reject the certificate if any ordinary entry, stair, unknown edge, or unloaded
-- boundary remains. The caller still runs a separate bash-enabled path search.
function Navigation._sealedGoalRoomForBash(actor, startSquare, goalSquare, tool)
    if actor == nil or startSquare == nil or goalSquare == nil or tool == nil
        or not SC.Topology then return false end
    local room = select(1, U().call(goalSquare, "getRoom"))
    local startRoom = select(1, U().call(startSquare, "getRoom"))
    if room == nil or room == startRoom then return false end
    local sx, sy, sz = U().position(startSquare)
    local gx, gy, gz = U().position(goalSquare)
    if sx == nil or gx == nil or sz ~= gz
        or math.max(math.abs(gx - sx), math.abs(gy - sy)) > 12 then
        return false
    end
    local cell = U().cell()
    if cell == nil then return false end
    local queue, seen = { goalSquare }, { [goalSquare] = true }
    local index, bashableEntries = 1, 0
    while index <= #queue do
        if index > 120 then return false end
        local inside = queue[index]
        index = index + 1
        if squareHasStairs(inside) then return false end
        local x, y, z = U().position(inside)
        for _, offset in ipairs({ { 1, 0 }, { -1, 0 },
                { 0, 1 }, { 0, -1 } }) do
            local outside, loaded = U().call(cell, "getGridSquare",
                math.floor(x) + offset[1], math.floor(y) + offset[2],
                math.floor(z))
            if not loaded or outside == nil then return false end
            if select(1, U().call(outside, "getRoom")) == room then
                if not seen[outside] then
                    seen[outside] = true
                    queue[#queue + 1] = outside
                end
            else
                local edge = SC.Topology.classifyEdge(actor, outside,
                    inside, { actor = actor })
                if edge == nil or edge.traversable then return false end
                if edge.reason == "door_locked"
                    and SC.Topology.doorBashable(edge.object, tool)
                    and not SC.Topology.actorCanUnlock(actor,
                        edge.object, outside) then
                    bashableEntries = bashableEntries + 1
                elseif edge.reason == "unloaded"
                    or edge.reason == "unknown" then
                    return false
                end
            end
        end
    end
    return bashableEntries > 0
end

-- Try an ordinary path, including open doors and breakable windows, before
-- admitting a locked door. An exhausted search alone cannot authorize a bash;
-- the sealed-room check gives that case an independent local proof.
function Navigation._startDoorBashFallbackSearch(job, reason)
    if job.bashRetried == true
        or type(job.pathOptions) ~= "table"
        or job.pathOptions.doorBashAsLastResort ~= true
        or job.pathOptions.doorBashTool == nil then return false end
    if reason ~= "unreachable"
        and not (reason == "budget" and job.budgetRetried == true
            and Navigation._sealedGoalRoomForBash(
                job.pathOptions.actor, job.startSquare, job.goalSquare,
                job.pathOptions.doorBashTool)) then
        return false
    end
    local options = U().copyShallow(job.pathOptions)
    options.allowDoorBash = true
    job.pathOptions = options
    job.evaluationContext = newRouteEvaluationContext(job.snapshot, options)
    job.pendingEvaluation = nil
    job.search = newBoundedPathJob(job.startSquare, job.goalSquare, options)
    job.phase = "primary"
    job.bashRetried = true
    return true
end
-- A quiet camp resident may spend a little longer on one bounded planning
-- slice. Recheck cached safety on every resume: an unfinished frontier must
-- immediately return to the ordinary budget when combat or an alarm starts.
function Navigation._routeSearchSliceBudget(job)
    local utility = U()
    local normal = math.max(0.1, tonumber(utility.config("navigationSliceBudgetMs")) or 3)
    local options = type(job) == "table" and type(job.pathOptions) == "table"
        and job.pathOptions or {}
    local cap = tonumber(options.sliceBudgetMs)
    local function budget(value, reason)
        if cap and cap > 0 then value = math.min(value, cap) end
        return value, reason
    end
    local actor = options.actor
    local action = tostring(options.action or "")
    if not actor or job.startSquare == nil or job.goalSquare == nil
        or options.urgent == true or options.emergency == true
        or options.survivalCritical == true or options.allowHazards == true
        or options.stealthAvoidance == true or string.find(action, "combat", 1, true)
        or string.find(action, "retreat", 1, true) or string.find(action, "alert", 1, true) then
        return budget(normal, "ordinary_intent")
    end
    -- The longer slice spends time past the frame budget. Offer it only while
    -- recent frames keep to budget: the performance governor raises its load
    -- level when they do not, and then every search gets the ordinary slice.
    local performance = SC.Performance
    if not performance or type(performance.loadLevel) ~= "function" then
        return budget(normal, "load_unknown")
    end
    local loadRead, load = pcall(performance.loadLevel)
    if not loadRead or load ~= 0 then return budget(normal, "load_pressure") end
    local base, senses, alert = SC.BaseLife, SC.Senses, SC.BaseAlert
    if not base or type(base.active) ~= "function" or type(base.isInside) ~= "function"
        or not senses or type(senses.cached) ~= "function"
        or type(senses.isCompleteObservation) ~= "function"
        or not alert or type(alert.peek) ~= "function" then
        return budget(normal, "safety_unavailable")
    end
    -- Commands.peek lazily initializes command state and personal items. Slice
    -- admission must be a read, including for a newly created survivor.
    local data, known = utility.call(actor, "getModData")
    local campOrder = known and type(data) == "table" and data.SC_Order == "base_duty"
    if known and type(data) == "table" and data.SC_Order == "work"
        and type(data.SC_WorkBaseJobId) == "string" and type(base.job) == "function" then
        local owned = base.job(data.SC_WorkBaseJobId)
        campOrder = owned ~= nil and owned.reservedBy == utility.idOf(actor)
            and (owned.state == "active" or owned.state == "reserved")
            and (tonumber(owned.leaseUntil) or 0) > utility.nowMs()
    end
    if not campOrder then
        return budget(normal, "not_base_duty")
    end
    local active, camp = pcall(base.active)
    if not active or camp == nil then return budget(normal, "no_active_camp") end
    for _, value in ipairs({ actor, job.startSquare, job.goalSquare }) do
        local checked, inside = pcall(base.isInside, value)
        if not checked or inside ~= true then return budget(normal, "outside_camp") end
    end
    -- Runtime supplies a registered survivor's record.runtime directly to
    -- Senses; it need not exist in GameplayUtil's fallback weak runtime map.
    local suppliedRuntime
    local registry = SC.Registry
    if registry and type(registry.byId) == "function" then
        local identified, id = pcall(utility.idOf, actor)
        local resolved, record = pcall(registry.byId, id)
        if not identified or not resolved then return budget(normal, "runtime_unavailable") end
        if record ~= nil then
            if type(record) ~= "table" or record.actor ~= actor
                or type(record.runtime) ~= "table" then
                return budget(normal, "runtime_identity_mismatch")
            end
            suppliedRuntime = record.runtime
        end
    end
    local cached, snapshot = pcall(senses.cached, actor, suppliedRuntime)
    local complete, safe = pcall(senses.isCompleteObservation, snapshot, 1500)
    if not cached or not complete or safe ~= true or type(snapshot) ~= "table" then
        return budget(normal, "observation_unavailable")
    end
    if (tonumber(snapshot.threatCount) or 0) > 0 or #(snapshot.threats or {}) > 0
        or (tonumber(snapshot.immediateCount) or 0) > 0 or #(snapshot.immediateAttackers or {}) > 0
        or (tonumber(snapshot.heardThreatCount) or 0) > 0 or #(snapshot.heardThreats or {}) > 0
        or #(snapshot.fencedThreats or {}) > 0 or #(snapshot.groundedThreats or {}) > 0
        or #(snapshot.stealthThreats or {}) > 0 or snapshot.humanThreat ~= nil
        or snapshot.lastKnownDanger ~= nil or snapshot.lastHeardDanger ~= nil
        or snapshot.threatOverflow == true or snapshot.immediateOverflow == true
        or (tonumber(snapshot.pressure) or 0) > 0
        or (tonumber(snapshot.directionalPressure) or 0) > 0 then
        return budget(normal, "danger")
    end
    local alarmKnown, alarm = pcall(alert.peek)
    if not alarmKnown or alarm ~= nil then return budget(normal, "camp_alarm") end
    local playerState = type(snapshot.player) == "table" and snapshot.player or {}
    if (tonumber(playerState.danger) or 0) > 0 or (tonumber(playerState.immediateThreats) or 0) > 0 then
        return budget(normal, "player_danger")
    end
    local player = playerState.actor
    local aiming, aimKnown = utility.call(player, "isAiming")
    local attacking, attackKnown = utility.call(player, "isAttacking")
    if not aimKnown or not attackKnown or aiming == true or attacking == true then
        return budget(normal, "player_combat_or_unknown")
    end
    local quiet = tonumber(utility.config("navigationQuietBaseSliceBudgetMs")) or normal
    return budget(math.max(normal, quiet), "quiet_base")
end

local function resumeRouteSearchSlice(job, expansionQuota)
    if type(job) ~= "table" then return "failed", nil, "invalid_job", 0, nil, 0 end
    if job.complete then
        return job.path and "complete" or "failed", job.path, job.reason,
            job.totalExpanded or 0, job.report, 0
    end
    local sliceBudget, sliceReason = Navigation._routeSearchSliceBudget(job)
    job.lastSliceBudgetMs, job.lastSliceBudgetReason = sliceBudget, sliceReason
    -- Millisecond wall-clock ticks can jump over a 3 ms slice before its first
    -- node. Use the bridge's monotonic duration clock; saved ages keep wall time.
    local sliceClock = job.pathOptions.clock
        or (SC.Performance and SC.Performance.preciseNowMs)
    local slice = P().newSlice({ clock = sliceClock,
        sliceBudgetMs = sliceBudget }, sliceBudget)
    job.lastYieldReason = nil
    -- Refresh the stealth danger overlay before this slice so later-expanded nodes
    -- score against threats that are still live (review 3.5). Bounded and throttled.
    if type(job.pathOptions) == "table" and job.pathOptions.stealthOverlay ~= nil then
        refreshStealthOverlay(job.pathOptions.stealthOverlay, U().nowMs())
    end
    local remaining = math.max(1, math.floor(tonumber(expansionQuota) or 1))
    local totalUsed, transitions = 0, 0
    while remaining > 0 and not job.complete and transitions < 8 do
        if P().sliceExpired(slice) then
            job.lastYieldReason = "deadline"
            return "pending", nil, "searching", job.totalExpanded
                + (job.search and job.search.expanded or 0), nil, totalUsed
        end
        transitions = transitions + 1
        local status, path, reason, expanded, used = P().resume(job.search, remaining, slice)
        used = math.max(0, tonumber(used) or 0)
        totalUsed = totalUsed + used
        remaining = remaining - used
        if status == "pending" then
            job.lastYieldReason = job.search.lastYieldReason or "quota"
            return "pending", nil, "searching", job.totalExpanded + expanded, nil, totalUsed
        end

        -- A completed search retains its result. Resume its cheap completion on
        -- the next slice instead of scoring alternatives after a costly edge.
        if P().sliceExpired(slice) then
            job.lastYieldReason = "deadline"
            return "pending", nil, "searching", job.totalExpanded + expanded, nil, totalUsed
        end

        local evaluation
        if status == "complete" and path then
            evaluation = resumeRouteEvaluation(job, path,
                job.phase == "primary" and 1 or #job.candidates + 1, slice)
            if not evaluation then
                job.lastYieldReason = "deadline"
                return "pending", nil, "searching", job.totalExpanded + expanded, nil, totalUsed
            end
        end

        job.totalExpanded = job.totalExpanded + (tonumber(expanded) or 0)
        if job.phase == "primary" then
            if status ~= "complete" or not path then
                if reason == "budget" and Navigation._startBudgetRetrySearch(job) then
                    -- The retry owns job.search now; let the loop resume it.
                elseif Navigation._startDoorBashFallbackSearch(job, reason) then
                    -- Ordinary routes were proved unreachable; a second bounded
                    -- search may now consider doors this axe can break.
                else
                    local partial = Navigation._partialRouteFor(job)
                    if partial ~= nil then
                        job.path = partial
                        finalizeRouteSearch(job, "partial")
                    else
                        job.failure = {
                            failureClass = job.search.failureClass or "blocked_static",
                            nativeFallbackAllowed = job.search.nativeFallbackAllowed == true,
                            rejections = job.search.rejections or {},
                        }
                        finalizeRouteSearch(job, reason or "unreachable")
                    end
                end
            elseif not job.alternatives then
                job.candidates[1] = evaluation
                job.signatures[evaluation.signature] = true
                finalizeRouteSearch(job)
            else
                job.candidates[1] = evaluation
                job.signatures[evaluation.signature] = true
                local minimumLength = U().config("navigationAlternativeMinLength") or 6
                local maximum = math.max(1, math.min(3,
                    math.floor(tonumber(U().config("navigationAlternativeRoutes")) or 3)))
                job.maximumAttempts = maximum
                job.attempt = 2
                if #path < minimumLength or maximum <= 1 or not startAlternativeSearch(job) then
                    finalizeRouteSearch(job)
                end
            end
        else
            if status == "complete" and path and evaluation then
                if not job.signatures[evaluation.signature] then
                    job.signatures[evaluation.signature] = true
                    job.candidates[#job.candidates + 1] = evaluation
                end
            end
            job.attempt = job.attempt + 1
            if job.attempt > (job.maximumAttempts or 1) or not startAlternativeSearch(job) then
                finalizeRouteSearch(job)
            end
        end

        -- A start-square completion may use zero expansions. State transitions
        -- above still make progress, but do not spin after the route is final.
        if used == 0 and not job.complete and job.search and not job.search.complete then break end
    end
    if job.complete then
        return job.path and "complete" or "failed", job.path, job.reason,
            job.totalExpanded, job.report, totalUsed
    end
    return "pending", nil, "searching", job.totalExpanded, nil, totalUsed
end

function Navigation._resumeRouteSearchTracked(job, expansionQuota)
    if type(job) ~= "table" then return resumeRouteSearchSlice(job, expansionQuota) end
    local search, context, evaluation = job.search, job.evaluationContext, job.pendingEvaluation
    local work = search and tonumber(search.workSerial) or 0
    local contextStage, contextIndex, contextReady = context and context.stage,
        context and context.index, context and context.ready
    local evaluationIndex = evaluation and evaluation.index
    local phase, complete = job.phase, job.complete
    local status, path, reason, expanded, report, used = resumeRouteSearchSlice(job, expansionQuota)
    if job.search ~= search or (search and (tonumber(search.workSerial) or 0) > (work or 0))
        or job.evaluationContext ~= context
        or (context and (context.stage ~= contextStage or context.index ~= contextIndex
            or context.ready ~= contextReady))
        or job.pendingEvaluation ~= evaluation
        or (evaluation and evaluation.index ~= evaluationIndex)
        or job.phase ~= phase or job.complete ~= complete then
        job.progressSerial = (tonumber(job.progressSerial) or 0) + 1
    end
    return status, path, reason, expanded, report, used
end

local function resumeRouteSearch(job, expansionQuota)
    if SC.Topology and type(SC.Topology.withReadBatch) == "function" then
        return SC.Topology.withReadBatch(Navigation._resumeRouteSearchTracked, job, expansionQuota)
    end
    return Navigation._resumeRouteSearchTracked(job, expansionQuota)
end

function Navigation._noteSearchSliceProgress(pending, expanded, usedNodes, now)
    if type(pending) ~= "table" then return false end
    local serial = pending.route and tonumber(pending.route.progressSerial) or 0
    local count = tonumber(expanded) or 0
    local progressed = count > (tonumber(pending.lastExpanded) or 0)
        or (tonumber(usedNodes) or 0) > 0
        or serial > (tonumber(pending.lastProgressSerial) or 0)
    pending.lastProgressSerial = serial
    if progressed then
        pending.lastExpanded = math.max(count, tonumber(pending.lastExpanded) or 0)
        pending.progressAt = now
        if pending.activeStartedAt ~= nil then pending.activeProgressAt = U().activeNowMs() end
    end
    return progressed
end

local function chooseRememberedEgress(state, currentSquare, now, snapshot, actor)
    refreshEgress(state, currentSquare, now, actor)
    local computed = state.egressPath
    local breadcrumb = reversedTrailPath(state, currentSquare, actor)
    local computedOutdoor = computed and squareIsOutdoor(computed[#computed])
    local breadcrumbOutdoor = breadcrumb and squareIsOutdoor(breadcrumb[#breadcrumb])
    if computedOutdoor and breadcrumbOutdoor then
        local computedDanger = routeDanger(computed, snapshot)
        local breadcrumbDanger = routeDanger(breadcrumb, snapshot)
        if #breadcrumb + breadcrumbDanger * 4 < #computed + computedDanger * 4 then
            return breadcrumb[#breadcrumb], {
                source = "entry_route", path = breadcrumb, outdoors = true, danger = breadcrumbDanger,
                emergencyVegetation = pathHasBush(breadcrumb),
            }
        end
        return computed[#computed], {
            source = "shortest_outdoor", path = computed, outdoors = true, danger = computedDanger,
            emergencyVegetation = state.egressEmergencyVegetation == true,
        }
    end
    if computedOutdoor then
        return computed[#computed], {
            source = "shortest_outdoor", path = computed, outdoors = true,
            danger = routeDanger(computed, snapshot),
            emergencyVegetation = state.egressEmergencyVegetation == true,
        }
    end
    if breadcrumb then
        return breadcrumb[#breadcrumb], {
            source = breadcrumbOutdoor and "entry_route" or "backtrack",
            path = breadcrumb,
            outdoors = breadcrumbOutdoor == true,
            danger = routeDanger(breadcrumb, snapshot),
            emergencyVegetation = pathHasBush(breadcrumb),
        }
    end
    return nil, { source = "none", reason = state.egressReason or "no_remembered_egress" }
end

function Navigation._followExitForRequest(actor, state, sourceSquare, goalSquare, now, intent)
    if type(intent) ~= "table" or intent.followRecovery ~= true
        or squareIsOutdoor(sourceSquare)
        or (U().distance(sourceSquare, goalSquare) or 0)
            <= (tonumber(U().config("navigationFollowEngineDistance")) or 24) then
        return nil, nil
    end
    local sourceRoom = select(1, U().call(sourceSquare, "getRoom"))
    local goalRoom = select(1, U().call(goalSquare, "getRoom"))
    if sourceRoom ~= nil and goalRoom ~= nil then
        local sourceBuilding = select(1, U().call(sourceRoom, "getBuilding"))
        local goalBuilding = select(1, U().call(goalRoom, "getBuilding"))
        if sourceBuilding ~= nil and sourceBuilding == goalBuilding then return nil, nil end
    end
    local exit, plan = chooseRememberedEgress(
        state, sourceSquare, now, intent.snapshot, actor)
    if exit and not sameSquare(exit, sourceSquare) then return exit, nil end
    -- Refuse only on proof: a scan from this very square that walked every
    -- reachable tile and found no way out. A budget or radius cut, or a scan
    -- remembered from an earlier square, leaves the distant engine route free
    -- to try, as before this check existed.
    if not plan or plan.reason ~= "no_loaded_outdoor_route"
        or state.egressOriginKey ~= squareKey(sourceSquare) then
        return nil, nil
    end
    return nil, "path_blocked:follow_no_reachable_exit"
end

local function threatArrivalMs(intent, square)
    local utility = U()
    local snapshot = intent and intent.snapshot
    if type(snapshot) ~= "table" then return math.huge end
    -- The threat list is ranked by relevance -- attacking, targeting, visible,
    -- breaching, close to the player -- not by distance, so its first twelve
    -- entries are not the twelve closest contacts. Taking their minimum as the
    -- nearest threat let twelve distant attackers push a zombie two tiles away
    -- down to rank thirteen, and this estimate is what decides whether there is
    -- time to clear the glass rather than dive through it. The list is already
    -- bounded by the perception limit, so measure all of it, together with the
    -- proximity-ranked immediate list beside it.
    local nearest = math.huge
    for _, threat in ipairs(type(snapshot.threats) == "table" and snapshot.threats or {}) do
        local distance = utility.distance(square, threat.actor or threat.square)
        if distance ~= nil and distance < nearest then nearest = distance end
    end
    for _, threat in ipairs(type(snapshot.immediateAttackers) == "table" and snapshot.immediateAttackers
        or type(snapshot.immediate) == "table" and snapshot.immediate or {}) do
        local distance = utility.distance(square, threat.actor or threat.square)
        if distance ~= nil and distance < nearest then nearest = distance end
    end
    if nearest == math.huge then return nearest end
    return math.max(0, (nearest - 0.8) / 1.05 * 1000)
end

Navigation._threatArrivalMsForTests = threatArrivalMs

local function actorClearOfDoorway(actor, entry)
    local progress = V().doorGeometry(entry, actor)
    return progress ~= nil
        and progress >= (U().config("doorClearanceDistance") or 0.38)
end

local trafficContext
local traversalContext = {
    objectOpen = objectOpen,
    objectLocked = objectLocked,
    actorCanUnlock = actorCanUnlock,
    objectBarricaded = objectBarricaded,
    windowSmashed = windowSmashed,
    windowGlassRemoved = windowGlassRemoved,
    windowInvincible = windowInvincible,
    canClimbThrough = canClimbThrough,
    directionBetween = directionBetween,
    threatArrivalMs = threatArrivalMs,
    sameSquare = sameSquare,
    record = recordMovement,
    actorPassageKey = function(actor, state) return T().actorPassageKey(actor, state) end,
    passageActive = function(key, now)
        return T().activePassageKey(key, now, trafficContext)
    end,
}

local function handleDoor(actor, state, door, fromSquare, toSquare, now)
    return V().handleDoor(actor, state, door, fromSquare, toSquare, now, traversalContext)
end

function Navigation._maintainDoorBashForRequest(actor, state, now)
    local pending = state.pendingDoorBash
    if pending == nil then return nil end
    local door = pending.door
    local index = select(1, U().call(door, "getObjectIndex"))
    local destroyed = select(1, U().call(door, "isDestroyed")) == true
        or tonumber(index) == -1
    local active = SC.NativeActions.isWorkActive(actor)
    if destroyed and not active then
        local finished, reason = SC.NativeActions.finishWork(actor)
        if not finished then return false, reason end
        V().release(door, actor)
        state.pendingDoorBash = nil
        state.path, state.pathSearch, state.pathGoalSquare = nil, nil, nil
        state.pathDoorBashTool = nil
        state.nextRepathAt = 0
        return true, "door_bashed_repath"
    end
    if active and now - pending.startedAt <= 30000 then
        return true, "bashing_door"
    end
    local cancelled, reason = SC.NativeActions.cancelWork(actor,
        active and "door_bash_timeout" or "door_bash_interrupted")
    if cancelled then
        V().release(door, actor)
        state.pendingDoorBash = nil
        state.path, state.pathSearch, state.pathGoalSquare = nil, nil, nil
        state.pathDoorBashTool = nil
        state.nextRepathAt = now
    end
    return false, cancelled and "door_bash_interrupted" or reason
end

function Navigation._beginDoorBashForRequest(actor, state, door, fromSquare, now, intent)
    local tool = state.pathDoorBashTool
    if tool == nil or not SC.Topology.doorBashable(door, tool) then
        return false, "door_bash_tool_or_target_unavailable"
    end
    if threatArrivalMs(intent, fromSquare) <= 10000 then
        return false, "door_bash_threat_too_close"
    end
    if not V().reserve(door, actor, now) then return false, "reserved" end
    local started, reason = U().move(actor, "walk", {
        action = "bash_door", door = door, tool = tool,
        interaction = true, supervisorToken = intent.supervisorToken,
    })
    if not started then
        V().release(door, actor)
        return false, reason or "door_bash_rejected"
    end
    state.pendingDoorBash = { door = door, startedAt = now }
    return true, "bashing_door"
end

local function handleWindow(actor, state, window, fromSquare, toSquare, now, intent)
    local admitted,why=V().admitWindow(actor,state,window,fromSquare,toSquare,now,intent)
    if admitted~=true then
        if SC.NativeActions then SC.NativeActions.stopDirect(actor,{preservePosture=true}) end
        return admitted,why
    end
    local aligned, status = V().alignWindowApproach(
        actor, fromSquare, toSquare, intent, traversalContext)
    if aligned ~= true then return aligned, status end
    return V().handleWindow(
        actor, state, window, fromSquare, toSquare, now, intent, traversalContext)
end

local function handleWindowFrame(actor, frame, fromSquare, toSquare, now, intent)
    local admitted,why=V().admitWindow(actor,nil,frame,fromSquare,toSquare,now,intent)
    if admitted~=true then
        if SC.NativeActions then SC.NativeActions.stopDirect(actor,{preservePosture=true}) end
        return admitted,why
    end
    local aligned, status = V().alignWindowApproach(
        actor, fromSquare, toSquare, intent, traversalContext)
    if aligned ~= true then return aligned, status end
    return V().handleWindowFrame(
        actor, frame, fromSquare, toSquare, now, intent, traversalContext)
end

local function alignDoorApproach(actor, fromSquare, toSquare, intent, affordance, state)
    return V().alignDoorApproach(
        actor, fromSquare, toSquare, intent, affordance, traversalContext, state)
end

-- Native PFB may start an open-window climb without a Lua edge. Its actor-only
-- gate refuses that call; take ownership of this exact portal before resuming.
function Navigation._windowForNativeLease(actor,state,lease,now)
    local from=U().squareOf(actor)
    -- Native next-waypoint telemetry is planar. On a stair it can project an
    -- upper landing onto a window below; stopping there cancels the crossing.
    -- Keep the engine's stair ownership until the actor reaches a level tile.
    if Navigation._betweenFloorHeights(actor) or squareHasStairs(from) then return nil end
    local step=lease.windowStep
    if not step then
        local denied=select(1,U().call(actor,"getCompanionBlockedWindow"))
        local ax,ay,az=U().position(actor)
        local nx,ny=U().position(lease.nativeNextSquare or lease.toSquare)
        local offsets
        if denied then offsets={{1,0},{-1,0},{0,1},{0,-1}}
        elseif ax and nx then
            local dx,dy=math.floor(nx)-math.floor(ax),math.floor(ny)-math.floor(ay)
            if math.abs(dx)+math.abs(dy)==1 then offsets={{dx,dy}} end
        end
        if not offsets then return nil end
        if from and ax then
            for _,offset in ipairs(offsets) do
                local to=U().gridSquare(math.floor(ax)+offset[1],math.floor(ay)+offset[2],az or 0)
                local object,kind=barrierBetween(from,to)
                -- Only intercept the actual next cardinal edge. A diagonal
                -- waypoint may pass a nearby window without crossing it.
                local ahead=nx and math.floor(nx)==math.floor(ax)+offset[1]
                    and math.floor(ny)==math.floor(ay)+offset[2]
                if object and (kind=="window" or kind=="window_frame") and (denied==object or not denied and ahead) then
                    step={object=object,kind=kind,from=from,to=to}
                    lease.windowStep=step
                    if SC.NativeActions then SC.NativeActions.stopDirect(actor,{preservePosture=true}) end
                    break
                end
            end
        end
    end
    if not step then return nil end
    local intent=U().copyShallow(lease.windowIntent)
    intent.windowGoal,intent.targetSquare=lease.ultimateGoal,lease.ultimateGoal
    local admitted,why=V().admitWindow(actor,state,step.object,step.from,step.to,now,intent)
    if admitted==nil then return "active",why end
    if not admitted then
        state.nativeLease=nil
        state.lastAttemptFrom,state.lastAttemptTo=step.from,step.to
        return "failed",why
    end
    local accepted,status
    if step.kind=="window" then
        accepted,status=handleWindow(actor,state,step.object,step.from,step.to,now,intent)
    else accepted,status=handleWindowFrame(actor,step.object,step.from,step.to,now,intent) end
    if accepted==false then
        state.nativeLease=nil
        state.lastAttemptFrom,state.lastAttemptTo=step.from,step.to
        return "failed",status
    end
    if SC.NativeTraversalActions and SC.NativeTraversalActions.activityStatus(actor)~="none" then
        state.nativeLease=nil
    end
    return "active",status or "window_crossing"
end

local function handleFence(actor, object, fromSquare, toSquare, intent)
    return V().handleFence(actor, object, fromSquare, toSquare, intent, traversalContext)
end
Navigation._handleFenceForRequest = handleFence

trafficContext = {
    record = recordMovement,
    doorGeometry = function(entry, value) return V().doorGeometry(entry, value) end,
    occupiesDoorway = function(value, entry) return V().occupiesDoorway(value, entry) end,
    sameSquare = sameSquare,
    differentFloor = differentFloor,
    squareHasStairs = squareHasStairs,
    squareHasSlope = squareHasSlope,
    edgeAffordance = Navigation.edgeAffordance,
    squareKey = squareKey,
}

function Navigation.observeGroupPassage(leader, edge, cohort, roster, current)
    if edge and edge.kind == "ladder" and edge.ladder and SC.LadderNavigation then
        SC.LadderNavigation.remember(edge.ladder)
    end
    return T().observeGroupPassage(
        leader, edge, cohort, roster, current, trafficContext)
end

-- Positioning keeps a fireteam in its ordered column until every nearby member
-- has cleared the same portal. This query deliberately exposes only the active
-- bit: passage ownership and mutation remain inside Navigation.
function Navigation.groupPassageActive(edge, cohort, current)
    return T().groupPassageActive(edge, cohort, current, trafficContext)
end

local function ensureGroupPassage(actor, state, sourceSquare, nextSquare, kind, intent, now)
    local admitted = T().ensureGroupPassage(
        actor, state, sourceSquare, nextSquare, kind, intent, now, trafficContext)
    if admitted == true then return true end
    if not stopAndObserve(actor, nextSquare, intent) then
        return false, "group_passage_stop_rejected"
    end
    return nil, "holding_group_passage"
end

local function markActorPassage(actor, state, now)
    return T().markActorPassage(actor, state, now, trafficContext)
end
Navigation._ensureGroupPassageForRequest = ensureGroupPassage
Navigation._markActorPassageForRequest = markActorPassage

local function nearbyOpenedDoor(state, actor, routeFrom, routeTo)
    return V().nearbyOpenedDoor(state, actor, traversalContext, routeFrom, routeTo)
end

local function closeOwnedDoors(actor, state, now, snapshot)
    return V().closeOwnedDoors(actor, state, now, snapshot, traversalContext)
end

local function releaseChoke(state, actor)
    return T().releaseChoke(state, actor, trafficContext)
end
Navigation._releaseChokeForRequest = releaseChoke

local function reserveChokeCorridor(sourceSquare, nextSquare, afterSquare, actor, state, intent, now)
    return T().reserveChoke(
        sourceSquare, nextSquare, afterSquare, actor, state, intent, now, trafficContext)
end

local function reserveStep(square, actor, state, intent, now)
    return T().reserveStep(square, actor, state, intent, now, trafficContext)
end

local function hasRightOfWay(actor, intent, blocker)
    local ownPriority = SC.NavTraffic.priority(intent)
    local otherState = blocker and states[blocker] or nil
    local otherPriority = otherState and tonumber(otherState.trafficPriority) or 10
    if ownPriority ~= otherPriority then return ownPriority > otherPriority end
    return tostring(U().idOf(actor)) < tostring(U().idOf(blocker))
end

-- An ally walking the same way just ahead is part of the file, not an
-- obstacle. Yielding to it made each follower stop, wait and sidestep behind
-- the one in front. A stopped, oncoming or crossing ally, or one practically
-- touching, still gets right of way.
local function allyFlowsAhead(actor, ally, tx, ty, now)
    local allyState = states[ally]
    local motionAt = allyState and tonumber(allyState.motionAt)
    local utility = U()
    if motionAt == nil
        or now - motionAt > (tonumber(utility.config("navigationFlowMotionMs")) or 700) then
        return false
    end
    local ax, ay = utility.position(actor)
    local bx, by = utility.position(ally)
    if ax == nil or bx == nil then return false end
    local dirX, dirY = tx + 0.5 - ax, ty + 0.5 - ay
    local length = math.sqrt(dirX * dirX + dirY * dirY)
    if length < 0.0001 then return false end
    dirX, dirY = dirX / length, dirY / length
    local gapX, gapY = bx - ax, by - ay
    local minimumGap = tonumber(utility.config("navigationFlowMinimumGap")) or 0.75
    if gapX * gapX + gapY * gapY < minimumGap * minimumGap then return false end
    if gapX * dirX + gapY * dirY <= 0 then return false end
    return (tonumber(allyState.motionX) or 0) * dirX
        + (tonumber(allyState.motionY) or 0) * dirY >= 0.5
end

local function personalSpaceBlocker(actor, nextSquare, snapshot, now)
    if type(snapshot) ~= "table" then return nil end
    local utility = U()
    local tx, ty = utility.position(nextSquare)
    if tx == nil then return nil end
    now = tonumber(now) or utility.nowMs()
    local spacing = utility.config("navigationBodyClearance") or 0.5
    for _, ally in ipairs(snapshot.allies or {}) do
        if ally.actor and ally.actor ~= actor and utility.sameFloor(ally.actor, nextSquare)
            and utility.bodyBlocksSegment(ally.actor, actor, tx + 0.5, ty + 0.5, spacing)
            and not allyFlowsAhead(actor, ally.actor, tx, ty, now)
            then return ally.actor end
    end
    local player = snapshot.player
    if type(player) == "table" and player.actor and player.actor ~= actor
        and utility.sameFloor(player.actor, nextSquare)
        and utility.bodyBlocksSegment(player.actor, actor, tx + 0.5, ty + 0.5, spacing)
        then return player.actor end
    return nil
end

-- Pick a nearby square that increases clearance from both the requester and
-- the contested step. The recipient follows an ordinary Navigation route to
-- it on its own decision tick, so doors, hazards and collision stay governed
-- by the same pathing rules as every other move.
local function crowdClearanceSquare(blocker, requester, contested, snapshot, corridor)
    local utility = U()
    local source = utility.squareOf(blocker)
    local sx, sy, sz = utility.position(source)
    local rx, ry = utility.position(requester)
    local tx, ty = utility.position(contested)
    if sx == nil or rx == nil then return nil end
    local function clearForYield(square)
        return square and utility.isSquareFree(square)
            and not utility.squareOccupyingObject(square)
            and not utility.movingBlocker(square, blocker)
            and not utility.safehouseBlocker(square, blocker)
            and not personalSpaceBlocker(blocker, square, snapshot)
    end
    if corridor then
        -- In a one-tile hall there is no adjacent sidestep. Search connected
        -- floor ahead of the blocker for the first passing bay or turn, never
        -- choosing a tempting tile across a wall or behind the requester.
        local forwardX, forwardY = sx - math.floor(rx), sy - math.floor(ry)
        local length = math.sqrt(forwardX * forwardX + forwardY * forwardY)
        if length > 0.1 then forwardX, forwardY = forwardX / length, forwardY / length end
        local queue = { { square = source, depth = 0 } }
        local seen = { [tostring(sx) .. ":" .. tostring(sy)] = true }
        local head = 1
        while head <= #queue and head <= 96 do
            local entry = queue[head]
            head = head + 1
            if entry.depth < 16 then
                local cx, cy = utility.position(entry.square)
                for _, step in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
                    local nx, ny = cx + step[1], cy + step[2]
                    local key = tostring(nx) .. ":" .. tostring(ny)
                    local square = not seen[key] and utility.gridSquare(nx, ny, sz) or nil
                    seen[key] = true
                    local hazards = square and SC.Topology
                        and type(SC.Topology.squareHazards) == "function"
                        and SC.Topology.squareHazards(square) or {}
                    local water = square and SC.Topology
                        and type(SC.Topology.squareIsWater) == "function"
                        and SC.Topology.squareIsWater(square)
                    if clearForYield(square) and not water
                        and not hazards.fire and not hazards.explosiveTrap
                        and not utility.edgeBlocked(entry.square, square)
                        and not utility.sameSquare(square, requester) then
                        local fromX, fromY = nx - sx, ny - sy
                        local ahead = fromX * forwardX + fromY * forwardY
                        local lateral = math.abs(fromX * forwardY - fromY * forwardX)
                        if ahead >= -0.1 and lateral >= 0.8 then
                            return square
                        end
                        queue[#queue + 1] = { square = square, depth = entry.depth + 1 }
                    end
                end
            end
        end
        return nil
    end
    local best, bestScore
    for _, offset in ipairs({
        { -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 },
        { -1, -1 }, { 1, -1 }, { -1, 1 }, { 1, 1 },
        { -2, 0 }, { 2, 0 }, { 0, -2 }, { 0, 2 },
    }) do
        local square = utility.gridSquare(sx + offset[1], sy + offset[2], sz)
        local hazards = square and SC.Topology
            and type(SC.Topology.squareHazards) == "function"
            and SC.Topology.squareHazards(square) or {}
        local water = square and SC.Topology
            and type(SC.Topology.squareIsWater) == "function"
            and SC.Topology.squareIsWater(square)
        local adjacent = math.abs(offset[1]) <= 1 and math.abs(offset[2]) <= 1
        local connected = adjacent and not utility.edgeBlocked(source, square)
        if not adjacent and square then
            local middle = utility.gridSquare(sx + offset[1] / 2,
                sy + offset[2] / 2, sz)
            connected = clearForYield(middle)
                and not utility.edgeBlocked(source, middle)
                and not utility.edgeBlocked(middle, square)
        end
        if clearForYield(square) and connected and not water
            and not hazards.fire and not hazards.explosiveTrap
            and not utility.sameSquare(square, requester) then
            local x, y = utility.position(square)
            local requesterClearance = (x - rx) * (x - rx) + (y - ry) * (y - ry)
            local contestedClearance = tx and ((x - tx) * (x - tx) + (y - ty) * (y - ty)) or 0
            local score = requesterClearance * 4 + contestedClearance * 2
                - (offset[1] * offset[1] + offset[2] * offset[2]) * 0.25
            if bestScore == nil or score > bestScore then best, bestScore = square, score end
        end
    end
    return best
end
Navigation._crowdClearanceSquareForRequest = crowdClearanceSquare

local function lateralYield(actor, state, sourceSquare, nextSquare, intent, now)
    local utility = U()
    local sx, sy, sz = utility.position(sourceSquare)
    local nx, ny = utility.position(nextSquare)
    if not sx or not nx then return false end
    local dx, dy = nx - sx, ny - sy
    if dx * dx + dy * dy < 0.25 then return false end
    local candidates = {
        utility.gridSquare(sx - dy, sy + dx, sz),
        utility.gridSquare(sx + dy, sy - dx, sz),
    }
    if utility.stableHash(utility.idOf(actor)) % 2 == 1 then
        candidates[1], candidates[2] = candidates[2], candidates[1]
    end
    for _, square in ipairs(candidates) do
        local hazards = SC.Topology and type(SC.Topology.squareHazards) == "function"
            and SC.Topology.squareHazards(square) or {}
        local water = SC.Topology and type(SC.Topology.squareIsWater) == "function"
            and SC.Topology.squareIsWater(square)
        if square and utility.isSquareFree(square) and not water
            and not hazards.fire and not hazards.explosiveTrap
            and not utility.edgeBlocked(sourceSquare, square)
            and (intent.draggingBody ~= true or select(1, passableEdge(
                sourceSquare, square, 1, { actor = actor, draggingBody = true,
                    now = now, allowOccupiedGoal = true })) == true)
            and not personalSpaceBlocker(actor, square, intent.snapshot)
            and reserveStep(square, actor, state, intent, now) then
            local accepted = utility.move(actor, "walk", {
                action = "right_of_way_yield",
                nextSquare = square,
                targetSquare = square,
                direction = directionBetween(sourceSquare, square),
                direct = true,
                collisionValidated = true,
                yieldFor = state.yieldBlocker,
                draggingBody = intent.draggingBody == true,
                supervisorToken = intent and intent.supervisorToken,
            })
            if accepted then
                state.path = nil
                state.pathGoalSquare = nil
                state.nextRepathAt = 0
                state.yieldSince = nil
                state.yieldBlocker = nil
                return true
            end
        end
    end
    return false
end

local function turnAt(sourceSquare, nextSquare, afterSquare)
    if not sourceSquare or not nextSquare or not afterSquare then return nil end
    local sx, sy, sz = U().position(sourceSquare)
    local nx, ny, nz = U().position(nextSquare)
    local ax, ay, az = U().position(afterSquare)
    if not sx or not nx or not ax or math.floor(sz or 0) ~= math.floor(nz or 0)
        or math.floor(nz or 0) ~= math.floor(az or 0) then return nil end
    local firstX, firstY = nx - sx, ny - sy
    local secondX, secondY = ax - nx, ay - ny
    local cross = firstX * secondY - firstY * secondX
    if math.abs(cross) < 0.5 then return nil end
    return cross > 0 and "right" or "left"
end

local function wallBehind(sourceSquare, facingTarget)
    local utility = U()
    local sx, sy, sz = utility.position(sourceSquare)
    local tx, ty = utility.position(facingTarget)
    if not sx or not tx then return false, nil end
    local dx, dy = tx - sx, ty - sy
    local behindX, behindY = 0, 0
    if math.abs(dx) >= math.abs(dy) then behindX = dx >= 0 and -1 or 1
    else behindY = dy >= 0 and -1 or 1 end
    local behind = utility.gridSquare(sx + behindX, sy + behindY, sz)
    if not behind then return true, nil end
    return utility.edgeBlocked(sourceSquare, behind) or not utility.isSquareFree(behind), behind
end

local function stairCrowded(actor, nextSquare, snapshot)
    if type(snapshot) ~= "table" then return false end
    local utility = U()
    local spacing = utility.config("navigationStairSpacing") or 1.75
    local spacingSq = spacing * spacing
    for _, ally in ipairs(snapshot.allies or {}) do
        if ally.actor and ally.actor ~= actor and utility.sameFloor(ally.actor, nextSquare)
            and utility.distanceSq(ally.actor, nextSquare) <= spacingSq then return true end
    end
    local player = snapshot.player
    if type(player) == "table" and player.available and player.actor
        and utility.sameFloor(player.actor, nextSquare)
        and utility.distanceSq(player.actor, nextSquare) <= spacingSq then return true end
    return false
end

local function roomOf(square)
    local room, ok = U().call(square, "getRoom")
    return ok and room or nil
end

local function quietContinuousApproach(intent)
    if type(intent) ~= "table" or intent.continuousApproach ~= true then
        return false
    end
    local snapshot = type(intent.snapshot) == "table" and intent.snapshot or {}
    return (tonumber(snapshot.immediateCount) or 0) == 0
        and (tonumber(snapshot.closeImmediateCount) or 0) == 0
        and (tonumber(snapshot.pressure) or 0) < 1.5
        and snapshot.humanThreat == nil
end

local function checkRoomEntry(actor, state, sourceSquare, nextSquare, intent, now)
    local utility = U()
    -- The explicit Check room command performs its own deliberate sweep after
    -- reaching the selected room. Running the generic threshold sweep as well
    -- made the actor stop twice at the door and left stale door-path ownership.
    if type(intent) == "table" and (intent.action == "check_room"
        or intent.action == "follow_formation" or intent.action == "regroup"
        or quietContinuousApproach(intent)) then
        state.roomEntryKey = nil
        state.roomEntryObserveUntil = nil
        state.roomEntrySweepPhase = nil
        if intent.action == "check_room" then return true, "explicit_room_check" end
        if intent.action == "follow_formation" or intent.action == "regroup" then
            return true, "formation_room_approach"
        end
        return true, "continuous_room_approach"
    end
    local sourceRoom, destinationRoom = roomOf(sourceSquare), roomOf(nextSquare)
    local entering = destinationRoom ~= nil and destinationRoom ~= sourceRoom
    if not entering or intent.urgent == true then
        state.roomEntryKey = nil
        state.roomEntryObserveUntil = nil
        state.roomEntrySweepPhase = nil
        return true, "no_room_entry"
    end

    -- Key the observation to the room transition, not one exact threshold
    -- tile. Double-wide openings legitimately alternate between adjacent route
    -- edges and must share the sweep already in progress.
    local key = "room-entry:" .. tostring(sourceRoom or "outside")
        .. ">" .. tostring(destinationRoom)
    if state.roomEntryKey ~= key then
        state.roomEntryKey = key
        state.roomEntryObserveUntil = now
            + (utility.config("navigationRoomEntryObserveMs") or 450)
        state.roomEntrySweepPhase = 0
    end
    if now < (state.roomEntryObserveUntil or 0) then
        if not stopAndObserve(actor, nextSquare, intent) then
            return false, "room_entry_stop_rejected"
        end
        return nil, "checking_room_entry"
    end

    local phase = tonumber(state.roomEntrySweepPhase) or 0
    if phase < 2 then
        if not utility.stop(actor) then return false, "room_entry_sweep_stop_rejected" end
        local sx, sy = utility.position(sourceSquare)
        local nx, ny = utility.position(nextSquare)
        if sx == nil or sy == nil or nx == nil or ny == nil then
            return false, "room_entry_direction_unavailable"
        end
        local dx, dy = nx - sx, ny - sy
        local length = math.sqrt(dx * dx + dy * dy)
        if length < 0.001 then dx, dy, length = 1, 0, 1 end
        local side = phase == 0 and "left" or "right"
        local accepted = utility.move(actor, "walk", {
            action = "room_sweep",
            sweepSide = side,
            sweepForwardX = dx / length,
            sweepForwardY = dy / length,
            targetSquare = nextSquare,
            stableFacing = true,
            roomEntryCheck = true,
            weaponReady = not insideSecureBase(actor, intent.snapshot),
            supervisorToken = intent and intent.supervisorToken,
        })
        if not accepted then return false, "room_entry_" .. side .. "_sweep_rejected" end
        state.roomEntrySweepPhase = phase + 1
        return nil, "checking_room_entry_" .. side
    end
    intent.roomEntryChecked = true
    return true, "room_entry_clear"
end

local function tacticalStep(actor, state, sourceSquare, nextSquare, afterSquare, kind, intent, now)
    local utility = U()
    local urgent = intent.urgent == true
    -- An approach to an enemy is time-sensitive, but crossing a one-person
    -- fence or doorway is not an escape. It keeps the choke reservation so
    -- several attackers do not enter the same source tile and climb over each
    -- other; the stair, landing and blind-corner pauses stay skipped for it.
    local reserveChoke = not urgent or intent.action == "combat_approach"
    local fence = kind == "fence"
    local stair = kind == "stairs" or kind == "slope"
        or squareHasStairs(sourceSquare) or squareHasStairs(nextSquare)
        or squareHasSlope(sourceSquare) or squareHasSlope(nextSquare)
    local choke = stair or kind == "door" or kind == "fence"
    local chokeAccepted, chokeOwner = true, nil
    if choke and reserveChoke then
        chokeAccepted, chokeOwner = reserveChokeCorridor(
            sourceSquare, nextSquare, afterSquare, actor, state, intent, now)
    end
    if choke and reserveChoke and not chokeAccepted then
        -- A queued fighter steps aside only after the same wait as any other
        -- right-of-way yield. Each sidestep replans, so yielding every tick
        -- left two fighters at one doorway jittering back and forth.
        if intent.action == "combat_approach"
            and now - (state.chokeQueueSince or now)
                >= (utility.config("navigationYieldMs") or 900) then
            local priorBlocker = state.yieldBlocker
            state.yieldBlocker = chokeOwner
            if lateralYield(actor, state, sourceSquare, nextSquare, intent, now) then
                state.chokeQueueSince = now
                return nil, "yielding_combat_choke"
            end
            state.yieldBlocker = priorBlocker
        end
        if not stopAndObserve(actor, nextSquare, intent) then
            return false, "choke_reservation_stop_rejected"
        end
        state.chokeQueueSince = state.chokeQueueSince or now
        state.chokeQueueOwner = chokeOwner
        return nil, "holding_choke_queue"
    end
    if not choke then
        state.chokeQueueSince = nil
        releaseChoke(state, actor)
    end
    -- The grapple already supplies its own backward pose. A room sweep or
    -- corner observation would rotate the hauler toward the route and leave
    -- the body ahead of the survivor at the next doorway.
    if intent.draggingBody == true then
        state.roomEntryKey, state.roomEntryObserveUntil = nil, nil
        state.roomEntrySweepPhase, state.cornerObserveKey = nil, nil
        state.cornerObserveUntil = nil
        return true, "dragging_body"
    end
    if fence then
        -- The landing side is not an ordinary doorway/corner yet. The native
        -- player climb owns alignment, visibility and the full transition, so
        -- stopping here for a room sweep or strafing toward an unseen turn can
        -- replace the climb with an unrelated tactical animation.
        state.roomEntryKey = nil
        state.roomEntryObserveUntil = nil
        state.roomEntrySweepPhase = nil
        intent.roomEntryChecked = nil
    else
        local roomEntryAccepted, roomEntryStatus = checkRoomEntry(
            actor, state, sourceSquare, nextSquare, intent, now)
        if roomEntryAccepted ~= true then return roomEntryAccepted, roomEntryStatus end
    end
    if stair then
        local key = "stair:" .. tostring(squareKey(nextSquare))
        if not urgent and state.onStairSequence ~= true then
            state.stairObserveKey = key
            state.stairObserveUntil = now + (utility.config("navigationStairObserveMs") or 450)
        end
        state.onStairSequence = true
        if not urgent and now < (state.stairObserveUntil or 0) then
            if not stopAndObserve(actor, afterSquare or nextSquare, intent) then
                return false, "stair_observe_stop_rejected"
            end
            return nil, "checking_stair_landing"
        end
        local crowded = stairCrowded(actor, nextSquare, intent.snapshot)
        if crowded and not urgent then
            state.stairSpacingSince = state.stairSpacingSince or now
            if now - state.stairSpacingSince < (utility.config("navigationChokeReservationMs") or 1400) then
                if not stopAndObserve(actor, afterSquare or nextSquare, intent) then
                    return false, "stair_spacing_stop_rejected"
                end
                return nil, "holding_stair_spacing"
            end
        else
            state.stairSpacingSince = nil
        end
        intent.tacticalStair = true
        intent.keepFacing = true
        intent.facingTarget = afterSquare or nextSquare
        intent.mode = "walk"
        intent.weaponReady = not insideSecureBase(actor, intent.snapshot)
    else
        state.onStairSequence = false
        state.stairObserveKey = nil
        state.stairObserveUntil = nil
        state.stairSpacingSince = nil
    end

    local turn = not fence and turnAt(sourceSquare, nextSquare, afterSquare) or nil
    local blind = turn ~= nil and not quietContinuousApproach(intent)
        and not utility.canSee(actor, afterSquare)
    if blind then
        local key = "corner:" .. tostring(squareKey(nextSquare)) .. ":" .. tostring(squareKey(afterSquare))
        if not urgent and state.cornerObserveKey ~= key then
            state.cornerObserveKey = key
            state.cornerObserveUntil = now + (utility.config("navigationCornerObserveMs") or 350)
        end
        if not urgent and now < (state.cornerObserveUntil or 0) then
            if not stopAndObserve(actor, afterSquare, intent) then
                return false, "corner_observe_stop_rejected"
            end
            return nil, "checking_blind_corner"
        end
        local backed, behind = wallBehind(sourceSquare, afterSquare)
        intent.tacticalCorner = true
        intent.tacticalStrafe = true
        intent.keepFacing = true
        intent.facingTarget = afterSquare
        intent.cornerTurn = turn
        intent.wallAtBack = backed
        intent.wallSquare = behind
        intent.mode = "sneak"
        intent.weaponReady = not insideSecureBase(actor, intent.snapshot)
    else
        state.cornerObserveKey = nil
        state.cornerObserveUntil = nil
    end
    return true, stair and "tactical_stair" or (blind and "tactical_corner" or "normal")
end

Navigation._tacticalStepForTests = tacticalStep

local function configureTacticalRetreat(actor, sourceSquare, nextSquare, afterSquare, kind, intent)
    local action = tostring(intent.action or "")
    if action ~= "combat_retreat" and action ~= "ordered_retreat" then return false end
    if intent.survivalCritical == true then
        -- An overrun is an escape, not a fighting withdrawal. Turning toward
        -- the route lets vanilla use the run blend instead of a slower aimed
        -- backstep while the companion is already being overwhelmed.
        intent.tacticalRetreat = nil
        intent.tacticalStrafe = nil
        intent.keepFacing = nil
        intent.facingTarget = nil
        intent.weaponReady = false
        return false
    end

    -- Backward movement is reserved for flat, visible, obstacle-free ground.
    -- At a choke point the companion must watch its feet, turn normally and
    -- let the door/window/stair/vegetation animation own the crossing.
    local snapshot = type(intent.snapshot) == "table" and intent.snapshot or {}
    local threat = intent.awayFrom or intent.facingTarget
    local immediate = tonumber(snapshot.closeImmediateCount)
        or tonumber(snapshot.immediateCount) or #(snapshot.immediateAttackers or {})
    local unsafe = kind ~= "open" or squareHasStairs(sourceSquare) or squareHasStairs(nextSquare)
        or squareHasBush(sourceSquare) or squareHasBush(nextSquare)
        or squareNearTree(sourceSquare) or squareNearTree(nextSquare)
        or squareNearVehicle(sourceSquare) or squareNearVehicle(nextSquare)
        or snapshot.encircled == true
        or immediate > (U().config("combatTacticalRetreatMaxImmediate") or 1)
    local distance = threat and U().distance(actor, threat) or math.huge
    unsafe = unsafe or threat == nil or not U().sameFloor(actor, threat)
        or not U().canSee(actor, threat)
        or distance < (U().config("combatTacticalRetreatMinDistance") or 1.45)
        or distance > (U().config("combatTacticalRetreatMaxDistance") or 6.5)
        or U().edgeBlocked(sourceSquare, nextSquare)
        or turnAt(sourceSquare, nextSquare, afterSquare) ~= nil

    if unsafe then
        intent.tacticalRetreat = nil
        intent.tacticalStrafe = nil
        intent.keepFacing = nil
        intent.facingTarget = nil
        intent.weaponReady = false
        return false
    end
    intent.tacticalRetreat = true
    intent.tacticalStrafe = true
    intent.keepFacing = true
    intent.facingTarget = threat
    intent.weaponReady = true
    intent.mode = "walk"
    return true
end

local function changedGoal(state, goalSquare)
    return not state.goalSquare or not sameSquare(state.goalSquare, goalSquare)
end

-- Collision recovery must temporarily own a fixed nearby destination. Without
-- this waypoint, Follow replaces the lateral escape square with the leader's
-- freshly sampled position every update and can pull the actor straight back
-- into the fence or corner it is trying to clear.
local function selectRecoveryWaypoint(actor, state, actorSquare, goalSquare, intent, now)
    local utility = U()
    local x, y, z = utility.position(actorSquare)
    if x == nil then return nil end
    local reference = state.lastAttemptTo or goalSquare
    local rx, ry = utility.position(reference)
    local dx, dy = (rx or x) - x, (ry or y) - y
    local forwardX, forwardY
    if math.abs(dx) >= math.abs(dy) then
        forwardX, forwardY = dx >= 0 and 1 or -1, 0
    else
        forwardX, forwardY = 0, dy >= 0 and 1 or -1
    end
    local offsets = {
        { -forwardY, forwardX }, { forwardY, -forwardX },
        { -forwardX, -forwardY }, { forwardX, forwardY },
    }
    if utility.stableHash(utility.idOf(actor)) % 2 == 1 then
        offsets[1], offsets[2] = offsets[2], offsets[1]
    end
    for _, offset in ipairs(offsets) do
        local square = utility.gridSquare(x + offset[1], y + offset[2], z)
        if square then
            local _, kind = barrierBetween(actorSquare, square)
            if kind == "open" and select(1, passableEdge(actorSquare, square)) == true
                and utility.isSquareFree(square)
                and not utility.edgeBlocked(actorSquare, square)
                and not edgeBlacklistEntry(state.blockedEdges, actorSquare, square,
                    now, actor, state.blockedEdgeCount, state)
                and not personalSpaceBlocker(actor, square, intent and intent.snapshot) then
                state.recoveryWaypoint = square
                state.recoveryWaypointExpires = now
                    + (utility.config("navigationRecoveryWaypointMs") or 5000)
                return square
            end
        end
    end
    return nil
end
Navigation._selectRecoveryWaypointForRequest = selectRecoveryWaypoint
Navigation._selectRecoveryWaypointForTests = selectRecoveryWaypoint

local function activeRecoveryWaypoint(actor, state, now, intent)
    local square = state and state.recoveryWaypoint
    if square == nil then return nil end
    local utility = U()
    local actorSquare = utility.squareOf(actor)
    local expires = tonumber(state.recoveryWaypointExpires) or 0
    local valid = actorSquare ~= nil and now <= expires
        and utility.sameFloor(actorSquare, square)
        and utility.isSquareFree(square)
        and not personalSpaceBlocker(actor, square, intent and intent.snapshot)
    if valid and not sameSquare(actorSquare, square)
        and not utility.arrived(actor, square, {
            targetKind = "square",
            distance = utility.config("navigationArrivalDistance") or 0.6,
        }) then
        return square
    end
    state.recoveryWaypoint = nil
    state.recoveryWaypointExpires = nil
    state.recoveryWaypointReason = nil
    return nil
end
Navigation._activeRecoveryWaypointForRequest = activeRecoveryWaypoint
Navigation._activeRecoveryWaypointForTests = activeRecoveryWaypoint

local function resetRouteProjection(state)
    state.routeCrossTrack, state.routeProjection, state.lastRouteProjection = nil, nil, nil
    state.crossTrackSince, state.reverseProgressSince = nil, nil
    state.routeProjectionSegment, state.routeProjectionAt = nil, nil
end
-- The large request dispatcher is at Kahlua's 60-upvalue ceiling. Share this
-- through its existing SC upvalue instead of capturing one more local helper.
Navigation._resetRouteProjection = resetRouteProjection

local function clearDirectMotion(state)
    state.directMotionAnchorX, state.directMotionAnchorY, state.directMotionAnchorZ = nil, nil, nil
    state.directMotionAnchorAt, state.lastDirectMotionCommandAt = nil, nil
end

local function clearMovementTransients(actor, state)
    if state.nativeLease then state.nativeLeaseEndReason = "route_transients_cleared" end
    resetRouteProjection(state)
    if state.pendingDoorBash and SC.NativeActions then
        pcall(SC.NativeActions.cancelWork, actor, "navigation_owner_changed")
        V().release(state.pendingDoorBash.door, actor)
        state.pendingDoorBash = nil
    end
    state.pathDoorBashTool = nil
    if state.nativeLease and SC.NativeActions
        and type(SC.NativeActions.stopDirect) == "function" then
        pcall(SC.NativeActions.stopDirect, actor, { preservePosture = true })
    end
    if state.pendingInteraction then V().release(state.pendingInteraction.object, actor) end
    state.pendingInteraction = nil
    SC.NavTraffic.releaseStep(state, actor)
    releaseChoke(state, actor)
    state.yieldSince = nil
    state.yieldBlocker = nil
    state.yieldSquare, state.triedCrowdClearance = nil, nil
    state.cornerObserveKey = nil
    state.cornerObserveUntil = nil
    state.roomEntryKey = nil
    state.roomEntryObserveUntil = nil
    state.roomEntrySweepPhase = nil
    state.doorFacingKey = nil
    state.doorFacingUntil = nil
    state.stairObserveKey = nil
    state.stairObserveUntil = nil
    state.stairSpacingSince = nil
    state.onStairSequence = false
    state.pathSearch = nil
    state.pathSearchHolding = nil
    state.pathGoalSquare = nil
    state.nativeLease = nil
    clearDirectMotion(state)
    state.openDoorDirectKey = nil
    state.openDoorDirectUntil = nil
    state.openDoorRetryKey = nil
    state.openDoorRetryAttempts = nil
end

local function holdForPathSearch(actor, state)
    -- The flag records that this search's stale forward pulse was cancelled,
    -- which is why an ordinary waiting pass does not stop again. Provisional
    -- movement issued afterwards is live input under that same flag, so a
    -- return to waiting has to stop once more -- otherwise the advance runs on
    -- until the bridge's own manual-input lifetime expires.
    if state.pathSearchHolding == true and state.provisionalMoving ~= true then
        return true
    end
    local stopped = false
    if SC.NativeActions and type(SC.NativeActions.stopDirect) == "function" then
        local ok, result = pcall(SC.NativeActions.stopDirect, actor, { preservePosture = true })
        stopped = ok and result == true
    else
        stopped = U().stop(actor) == true
    end
    state.pathSearchHolding = stopped
    if stopped then
        clearDirectMotion(state)
        state.provisionalMoving = nil
    end
    return stopped
end
Navigation._holdForPathSearchForTests = holdForPathSearch

-- A recovery episode is anchored where it started. Ordinary walking clears the
-- ladder, but a companion shuffling inside a thicket also moves: a fifth of a
-- tile of collision jitter was enough to zero the attempt count, so recovery
-- never escalated past its own first step. It stopped, replanned, shuffled,
-- zeroed the count, and stopped again -- the playtest shows one companion
-- replanning the same square twenty-four times without ever reaching the
-- lateral-clearance or terminal steps that exist for exactly this. Only
-- leaving the anchor counts as having got out of the problem.
local function recoveryAnchorCleared(state, x, y, z)
    local anchorX, anchorY = state.recoveryAnchorX, state.recoveryAnchorY
    if anchorX == nil or anchorY == nil then return true end
    if math.floor((z or 0) + 0.5) ~= math.floor((state.recoveryAnchorZ or 0) + 0.5) then
        return true
    end
    local dx, dy = x - anchorX, y - anchorY
    local radius = math.max(0.5,
        tonumber(U().config("navigationRecoveryProgressDistance")) or 1.5)
    return dx * dx + dy * dy >= radius * radius
end

local function clearRecoveryAnchor(state)
    state.recoveryAnchorX, state.recoveryAnchorY, state.recoveryAnchorZ = nil, nil, nil
end

local function anchorRecovery(actor, state)
    if state.recoveryAnchorX ~= nil then return end
    local x, y, z = U().position(actor)
    if x == nil then return end
    state.recoveryAnchorX, state.recoveryAnchorY, state.recoveryAnchorZ = x, y, z or 0
end
-- `gated` keeps the ladder when the companion has not yet left the square its
-- recovery started on. A genuinely new destination resets it outright.
function Navigation._resetRecoveryLadder(actor, state, gated)
    if type(state) ~= "table" then return false end
    if gated == true then
        local x, y, z = U().position(actor)
        if x ~= nil and not recoveryAnchorCleared(state, x, y, z) then return false end
    end
    state.stuckAttempts = 0
    clearRecoveryAnchor(state)
    return true
end
Navigation._recoveryAnchorClearedForTests = recoveryAnchorCleared

local function updateProgress(actor, state, now)
    local utility = U()
    local x, y, z = utility.position(actor)
    if not x then return false end
    local currentSquare = utility.squareOf(actor)
    if currentSquare and state.lastAttemptFrom and state.lastAttemptTo
        and sameSquare(currentSquare, state.lastAttemptTo) then
        if state.openDoorDirectKey
            == edgeKey(state.lastAttemptFrom, state.lastAttemptTo) then
            state.openDoorDirectKey = nil
            state.openDoorDirectUntil = nil
            state.openDoorRetryKey = nil
            state.openDoorRetryAttempts = nil
        end
        local object, kind = barrierBetween(state.lastAttemptFrom, state.lastAttemptTo)
        rememberRouteEdge(state, state.lastAttemptFrom, state.lastAttemptTo,
            true, kind, object, now)
        state.lastAttemptFrom, state.lastAttemptTo = nil, nil
        state.lastMovementReason = nil
    end
    if not state.lastX then
        state.lastX, state.lastY, state.lastZ = x, y, z
        state.lastProgressAt = now
        return true
    end
    local dx, dy, dz = x - state.lastX, y - state.lastY, (z or 0) - (state.lastZ or 0)
    if dx * dx + dy * dy + dz * dz >= 0.04 then
        -- Recent heading, so a follower behind can tell this actor is walking
        -- the same way rather than standing in the path.
        local planar = math.sqrt(dx * dx + dy * dy)
        if planar > 0.0001 then
            state.motionX, state.motionY = dx / planar, dy / planar
            state.motionAt = now
        end
        state.lastX, state.lastY, state.lastZ = x, y, z
        state.lastProgressAt = now
        SC.Navigation._clearNativeFailureStreak(state)
        state.nativeNoMotionX, state.nativeNoMotionY = nil, nil
        state.nativeNoMotionSince, state.nativeNoMotionStarts = nil, nil
        state.nativeRestartRecoveryDue = nil
        if recoveryAnchorCleared(state, x, y, z) then
            state.stuckAttempts = 0
            clearRecoveryAnchor(state)
        end
        return true
    end
    return false
end

Navigation._updateProgressForTests = updateProgress

local function pathTelemetry(actor)
    if SC.NativeActions and type(SC.NativeActions.pathTelemetry) == "function" then
        local ok, telemetry = pcall(SC.NativeActions.pathTelemetry, actor)
        if ok and type(telemetry) == "table" then return telemetry end
    end
    local behavior, behaviorOk = U().call(actor, "getPathFindBehavior2")
    if not behaviorOk or behavior == nil then return { available = false } end
    local result = { available = true, behavior = behavior }
    local checks = {
        shouldBeMoving = "shouldBeMoving",
        hasStartedMoving = "hasStartedMoving",
        turningToObstacle = "isTurningToObstacle",
        movingUsingPathFind = "isMovingUsingPathFind",
    }
    for key, methodName in pairs(checks) do
        local value, ok = U().call(behavior, methodName)
        if ok then result[key] = value == true end
    end
    result.active = result.movingUsingPathFind == true or result.turningToObstacle == true
        or (result.movingUsingPathFind == nil and result.shouldBeMoving == true)
    result.pending = result.active == true and result.hasStartedMoving == false
    return result
end

local function nativeTargets(targets)
    if type(targets) ~= "table" then return {} end
    if targets[1] ~= nil then return targets end
    return { targets }
end

-- A moving target (following the player) must not commit to a long native path
-- toward a goal captured when the lease began: when the leader turns, the actor
-- otherwise keeps running toward the stale goal until it drifts far enough away or
-- the lease times out (seen in playtests as "I turn, the companion keeps running
-- straight into a wall"). Such a lease re-aims on a much smaller goal drift and
-- expires much sooner so it tracks the leader instead of overshooting.
local function isMovingTargetIntent(context)
    return type(context) == "table"
        and (context.movingTarget == true or context.followRecovery == true
            or context.player ~= nil or context.action == "follow_formation"
            or context.action == "regroup")
end

local function goalResetDistance(context)
    if isMovingTargetIntent(context) then
        return U().config("navigationMovingGoalResetDistance") or 1.5
    end
    return U().config("navigationGoalResetDistance") or 3.0
end

-- The goal that lets a multi-goal request keep its current engine route: the
-- route's own tile when it is still offered. A moving target, such as a
-- patient walking away, offers new standing tiles on every step, so its route
-- is kept while its goal stays within the moving-goal reset distance of a
-- current tile instead of stopping to re-path on each step.
local function retainedLeaseGoal(state, candidates, intent)
    local goal = state.nativeLease and state.nativeLease.ultimateGoal
    local goalKey = goal and squareKey(goal)
    if goalKey == nil then return nil end
    for _, square in ipairs(candidates) do
        if squareKey(square) == goalKey then return square end
    end
    if not isMovingTargetIntent(intent) then return nil end
    local reset = goalResetDistance(intent)
    for _, square in ipairs(candidates) do
        if U().sameFloor(goal, square) and U().distance(goal, square) <= reset then return goal end
    end
    return nil
end
Navigation._retainedLeaseGoalForTests = retainedLeaseGoal

local function goalsShareHeading(actor, oldGoal, newGoal)
    local ax, ay, az = U().position(actor)
    local ox, oy, oz = U().position(oldGoal)
    local nx, ny, nz = U().position(newGoal)
    if ax == nil or ox == nil or nx == nil
        or math.floor(az or 0) ~= math.floor(oz or 0)
        or math.floor(az or 0) ~= math.floor(nz or 0) then return false end
    local odx, ody, ndx, ndy = ox - ax, oy - ay, nx - ax, ny - ay
    local oldLength = math.sqrt(odx * odx + ody * ody)
    local newLength = math.sqrt(ndx * ndx + ndy * ndy)
    if oldLength <= 0.6 or newLength <= 0.6 then return false end
    return (odx * ndx + ody * ndy) / (oldLength * newLength) >= 0.35
end

-- Home's final entry has a separate thirty-second mission watchdog. Spend a
-- bounded part of it on Lua A*, then let the normal exhausted-budget/native
-- lease path handle the real doorway before that outer watchdog discards it.
-- A caller's hint alone never grants this shorter search allowance.
function Navigation._homeApproachSearchForRequest(actor, sourceSquare, requestedGoal, goalSquare, intent, planningGoal)
    if type(intent) ~= "table" or intent.expeditionHomeApproach ~= true
        or intent.action ~= "ordered_move" or intent.workCampOnly == true
        or intent.draggingBody == true or intent.stealthAvoidance == true then return false end
    local home = SC.HomeTrip
    if not home or type(home.current) ~= "function" or type(home.finalApproachFor) ~= "function"
        or type(home.campUnchanged) ~= "function" then return false end
    local read, active = pcall(home.current)
    local scout = read and type(active) == "table" and active.scout
    local trip = type(scout) == "table" and scout.home
    local camp = type(trip) == "table" and trip.camp
    local core = type(camp) == "table" and camp.core
    local waypoint = read and type(active) == "table" and active.testWaypoint
    if type(core) ~= "table" or type(waypoint) ~= "table" or not active.leader
        or active.leader.actor ~= actor or active.homeRelease or active.technicalIssue or active.cohesionHold
        or trip.recalling or scout.pause or scout.kind ~= "home" or scout.phase ~= "inbound"
        or core.z ~= 0 or waypoint.x ~= core.x or waypoint.y ~= core.y or waypoint.z ~= core.z
        or scout.vehicle and scout.vehicle.state ~= "home_wait" and scout.vehicle.state ~= "abandoned" then return false end
    local approachRead, approach = pcall(home.finalApproachFor, actor)
    local campRead, unchanged = pcall(home.campUnchanged, camp)
    if not approachRead or approach ~= true or not campRead or unchanged ~= true then return false end
    local actorX, actorY, actorZ = U().position(actor)
    local _, _, sourceZ = U().position(sourceSquare)
    if actorZ ~= 0 or sourceZ ~= 0 or type(actorX) ~= "number" or type(actorY) ~= "number"
        or type(core.x) ~= "number" or type(core.y) ~= "number"
        or not ((actorX-core.x)^2 + (actorY-core.y)^2 <= 18^2)
        or requestedGoal == nil or goalSquare == nil or planningGoal == nil then return false end
    for _, target in ipairs({ requestedGoal, goalSquare, planningGoal }) do
        local x, y, z = U().position(target)
        if x ~= core.x or y ~= core.y or z ~= core.z then return false end
    end
    return true
end

function Navigation._isFollowRouting(intent)
    return intent ~= nil and (intent.followRecovery == true
        or intent.action == "follow_formation" or intent.action == "regroup")
end

-- Follow deadlines count active world updates, including updates in which the
-- scheduler deferred this actor. Other routes retain their wall-clock deadlines.
function Navigation._routeTimeoutAges(route, now)
    if route.activeStartedAt ~= nil then
        local activeNow = U().activeNowMs()
        if activeNow ~= nil then
            return activeNow - route.activeStartedAt,
                activeNow - (route.activeProgressAt or route.activeStartedAt), activeNow
        end
    end
    local startedAt = tonumber(route.startedAt) or now
    local progressAt = tonumber(route.positionProgressAt or route.progressAt) or startedAt
    return now - startedAt, now - progressAt
end

local function pathSearchBounds(pending)
    local leaseMs = tonumber(U().config("navigationPathSearchLeaseMs")) or 6500
    local hardMs = tonumber(U().config("navigationPathSearchHardMs")) or 30000
    if type(pending) == "table" and (pending.action == "move_to_base_storage"
        or pending.action == "move_to_car_trunk" and pending.workCampOnly == true
            and pending.workReach == true
        or pending.action == "expedition_wood_storage" and pending.workCampOnly == true
            and pending.workReach == true) then
        -- A marked container can be only a few tiles away across a room wall;
        -- reaching its door, or leaving it for a marked camp car, can need more
        -- than the ordinary 30-second search. The idle lease stays unchanged.
        hardMs = math.max(hardMs, 75000)
    end
    if type(pending) == "table" and pending.homeCargoRoute == true then
        -- Exact cargo may need the longer authorized detour around a house.
        -- A stalled search still uses the ordinary no-progress lease.
        hardMs = math.max(hardMs, 150000)
    end
    if type(pending) == "table" and pending.followRouting == true then
        leaseMs = math.min(leaseMs,
            tonumber(U().config("navigationFollowPathSearchLeaseMs")) or 2500)
        hardMs = math.min(hardMs,
            tonumber(U().config("navigationFollowPathSearchHardMs")) or 5000)
    end
    if type(pending) == "table" and pending.homeFinalApproach == true then
        leaseMs, hardMs = math.min(leaseMs, 6000), math.min(hardMs, 6000)
    end
    return leaseMs, math.max(leaseMs, hardMs)
end

-- A pending search older than its hard limit (a long detour around a parked
-- car, a crowded frame budget) is an exhausted budget, not proof that no
-- route exists.
function Navigation._pathSearchOverdue(pending, now)
    if type(pending) ~= "table" or tonumber(pending.startedAt) == nil
        or tonumber(now) == nil then
        return false
    end
    local leaseMs, hardLimit = pathSearchBounds(pending)
    local searchAge, stalledFor = Navigation._routeTimeoutAges(pending, tonumber(now))
    -- A search starved of frame budget past its lease is exhausted as well.
    return searchAge > hardLimit or stalledFor > leaseMs
end

-- A leader far away is reached with the engine pathfinder. The bounded Lua
-- search keeps the companion still while it runs and cannot finish a long,
-- winding route inside its follow budget.
function Navigation._followUsesEngine(intent, sourceSquare, goalSquare, followRouting)
    if type(intent) ~= "table" or intent.workCampOnly == true
        or intent.draggingBody == true or intent.stealthAvoidance then
        return false
    end
    -- A short scripted walk may ask for the engine outright. Under camp load
    -- the search is sliced to a few nodes a second; live, a hitchhiker stood
    -- beside the car for the whole thirty seconds before walking twelve metres.
    if intent.engineRoute == true then return true end
    if followRouting ~= true then return false end
    -- Vehicle footprints can close every tile-centre route while a fractional
    -- route around the bodywork remains open. Let the ordinary player polygon
    -- pathfinder own the complete outdoor detour for walkers as well as recent
    -- passengers. A failed adjacent edge is not a useful detour destination.
    -- Indoor, cross-floor, stealth and work-area routes keep their normal paths.
    local car = intent.followExitVehicle
    local nearParkedCar = squareNearVehicle(sourceSquare) or squareNearVehicle(goalSquare)
    if (car ~= nil or nearParkedCar) and intent.preferVerifiedPath ~= true then
        local sourceRoom, sourceKnown = U().call(sourceSquare, "getRoom")
        local goalRoom, goalKnown = U().call(goalSquare, "getRoom")
        if sourceKnown and goalKnown and sourceRoom == nil and goalRoom == nil
            and U().sameFloor(sourceSquare, goalSquare)
            and (nearParkedCar or U().sameFloor(sourceSquare, car)
                and U().distance(sourceSquare, car) <= 6) then
            return true
        end
    end
    local distance = U().distance(sourceSquare, goalSquare)
    return tonumber(distance) ~= nil
        and distance > (tonumber(U().config("navigationFollowEngineDistance")) or 24)
end

-- The actor is deliberately stationary while incremental A* yields. Let a
-- forward-moving formation goal drift a few tiles without discarding that whole
-- frontier; the completed route is repaired to the latest goal immediately.
-- A search keeps its original start through deliberate provisional movement
-- and small collision nudges. Re-keying on every tile boundary can otherwise
-- discard a live frontier while the stationary actor shuffles in a crowd.
-- Incidental drift is bounded against that original square, never the previous
-- sample; the completed route still needs a freshly checked local join.
function Navigation._searchSourceIdentity(state, sourceSquare)
    local pending = type(state) == "table" and state.pathSearch or nil
    if pending ~= nil and pending.anchorKey ~= nil then
        local route = pending.route
        local origin = route and route.startSquare
        local sx, sy, sz = U().position(sourceSquare)
        local ox, oy, oz = U().position(origin)
        local reach = 1
        local advances = tonumber(state.provisionalAdvances) or 0
        if advances > 0 then
            reach = math.max(1, math.min(advances,
                tonumber(U().config("navigationProvisionalAdvanceLimit")) or 3)
                * math.max(1, tonumber(U().config("navigationProvisionalReach")) or 3))
        end
        if sx ~= nil and ox ~= nil
            and math.floor(sz or 0) == math.floor(oz or 0)
            and math.abs(math.floor(sx) - math.floor(ox)) <= reach
            and math.abs(math.floor(sy) - math.floor(oy)) <= reach then
            return tostring(pending.anchorKey)
        end
    end
    return tostring(squareKey(sourceSquare))
end

local function usefulPendingMovingSearch(actor, state, goalSquare, context, now)
    local pending = state and state.pathSearch
    local route = pending and pending.route
    local oldGoal = route and route.goalSquare
    if oldGoal == nil or not isMovingTargetIntent(context) then return false end
    if tonumber(pending.startedAt) == nil then return false end
    local searchAge, stalledFor = Navigation._routeTimeoutAges(pending, now)
    local leaseMs, hardMs = pathSearchBounds(pending)
    if searchAge < 0 or stalledFor < 0 or stalledFor > leaseMs or searchAge > hardMs then
        return false
    end
    local sourceSquare = U().squareOf(actor)
    if sourceSquare == nil
        or tostring(route.startKey) ~= Navigation._searchSourceIdentity(state, sourceSquare) then
        return false
    end
    local ox, oy, oz = U().position(oldGoal)
    local nx, ny, nz = U().position(goalSquare)
    if ox == nil or nx == nil or math.floor(oz or 0) ~= math.floor(nz or 0) then
        return false
    end
    local drift = math.abs(math.floor(nx) - math.floor(ox))
        + math.abs(math.floor(ny) - math.floor(oy))
    local limit = math.max(1,
        math.floor(tonumber(U().config("navigationMovingRouteRepairDistance")) or 4))
    return drift <= limit and goalsShareHeading(actor, oldGoal, goalSquare)
end
Navigation._usefulPendingMovingSearchForRequest = usefulPendingMovingSearch
Navigation._usefulPendingMovingSearchForTests = usefulPendingMovingSearch

-- A formation destination moves a little on nearly every leader sample. Rebuilding
-- a complete A* frontier for each small drift wastes the already-valid route and
-- creates visible search pauses. Trim to an existing unconsumed goal, or safely
-- extend the endpoint with a short cardinal tail. Never append a retracing loop.
local function tryRepairMovingPath(actor, state, sourceSquare, goalSquare, context, now)
    if not isMovingTargetIntent(context) or type(state.path) ~= "table"
        or #state.path == 0 or not state.pathGoalSquare then return false end
    local utility = U()
    local oldX, oldY, oldZ = utility.position(state.pathGoalSquare)
    local goalX, goalY, goalZ = utility.position(goalSquare)
    local sourceX, sourceY = utility.position(sourceSquare)
    if oldX == nil or goalX == nil or sourceX == nil
        or math.floor(oldZ or 0) ~= math.floor(goalZ or 0) then return false end
    oldX, oldY = math.floor(oldX), math.floor(oldY)
    goalX, goalY = math.floor(goalX), math.floor(goalY)
    local manhattan = math.abs(goalX - oldX) + math.abs(goalY - oldY)
    local limit = math.max(1,
        math.floor(utility.config("navigationMovingRouteRepairDistance") or 4))
    if manhattan == 0 or manhattan > limit then return false end

    local oldVectorX, oldVectorY = oldX - sourceX, oldY - sourceY
    local newVectorX, newVectorY = goalX - sourceX, goalY - sourceY
    local oldLength = math.sqrt(oldVectorX * oldVectorX + oldVectorY * oldVectorY)
    local newLength = math.sqrt(newVectorX * newVectorX + newVectorY * newVectorY)
    if oldLength > 0.75 and newLength > 0.75
        and oldVectorX * newVectorX + oldVectorY * newVectorY < 0 then return false end

    local startedAt = utility.nowMs()
    local current = state.path[#state.path]
    if not sameSquare(current, state.pathGoalSquare) then return false end
    local activeIndex = math.max(2, math.floor(tonumber(state.pathIndex) or 2))
    local firstRetained = math.min(#state.path, activeIndex - 1)
    local maximumNodes = math.max(8,
        math.floor(tonumber(utility.config("navigationMovingRouteMaxNodes")) or 256))
    -- Keep one predecessor for continuous segment projection, not the entire
    -- route history. Decline oversized legacy tails and let normal replanning
    -- recover rather than spending an unbounded frame scanning them.
    if #state.path - firstRetained + 1 > maximumNodes then return false end
    local existingGoal
    for index = firstRetained, #state.path do
        if sameSquare(state.path[index], goalSquare) then
            if index < activeIndex then return false end
            existingGoal = index
            break
        end
    end
    local function commitRepair(tail, lastRetained, kind)
        local oldCount = #state.path
        local repaired = {}
        for index = firstRetained, lastRetained do
            repaired[#repaired + 1] = state.path[index]
        end
        for _, square in ipairs(tail) do repaired[#repaired + 1] = square end
        if #repaired > maximumNodes then return false end
        state.path = repaired
        state.pathIndex = activeIndex - firstRetained + 1
        state.pathGoalSquare = goalSquare
        resetRouteProjection(state)
        state.routeRepairCount = (state.routeRepairCount or 0) + 1
        state.lastRouteRepairAt, state.lastRouteRepairKind = now, kind
        state.lastRouteRepairAppended = #tail
        state.lastRouteRepairTrimmed = oldCount - lastRetained
        state.lastRouteRepairCompacted = firstRetained - 1
        recordMovement(actor, "route_repaired", {
            status = kind, targetSquare = goalSquare,
            detail = "nodes=" .. tostring(#repaired) .. " appended=" .. tostring(#tail)
                .. " trimmed=" .. tostring(oldCount - lastRetained)
                .. " compacted=" .. tostring(firstRetained - 1),
        })
        if SC.Performance and type(SC.Performance.record) == "function" then
            SC.Performance.record("navigation.repair", utility.idOf(actor),
                utility.nowMs() - startedAt, #tail, false)
        end
        return true
    end
    if existingGoal then return commitRepair({}, existingGoal, "trimmed") end
    local repairSlice = P().newSlice({ clock = utility.nowMs },
        utility.config("navigationSliceBudgetMs") or 2)
    local tail, seen = {}, {}
    for index = firstRetained, #state.path do
        local key = squareKey(state.path[index])
        if key then seen[key] = true end
    end
    for _ = 1, limit do
        if sameSquare(current, goalSquare) then break end
        local cx, cy, cz = utility.position(current)
        if cx == nil then return false end
        cx, cy = math.floor(cx), math.floor(cy)
        local candidates = {}
        if goalX ~= cx then
            candidates[#candidates + 1] = utility.gridSquare(
                cx + (goalX > cx and 1 or -1), cy, cz)
        end
        if goalY ~= cy then
            candidates[#candidates + 1] = utility.gridSquare(
                cx, cy + (goalY > cy and 1 or -1), cz)
        end
        local best, bestScore
        for _, candidate in ipairs(candidates) do
            if P().sliceExpired(repairSlice) then return false end
            local key = squareKey(candidate)
            if candidate and not seen[key] then
                local passable, cost = passableEdge(current, candidate,
                    context.urgent == true
                        and (utility.config("navigationEmergencyVegetationScale") or 0.2) or 1, {
                        actor = actor,
                        blockedEdges = state.blockedEdges,
                        blockedSquares = state.blockedSquares,
                        routeMemory = state.routeMemory,
                        now = now,
                        allowOccupiedGoal = sameSquare(candidate, goalSquare),
                    })
                local score = passable and (cost + heuristic(candidate, goalSquare)) or math.huge
                if score < (bestScore or math.huge) then best, bestScore = candidate, score end
            end
        end
        if not best then return false end
        tail[#tail + 1] = best
        seen[squareKey(best)] = true
        current = best
    end
    if not sameSquare(current, goalSquare) then return false end
    return commitRepair(tail, #state.path, "extended")
end

local function ordinaryFollowPathRequest(intent)
    return type(intent) == "table" and (intent.action == "follow_formation" or intent.action == "regroup")
        and intent.player ~= nil
        and not (intent.urgent or intent.emergency or intent.survivalCritical or intent.stealthAvoidance
            or intent.workCampOnly or intent.draggingBody
            or intent.engineRoute or intent.followExitVehicle or intent.multiGoalFallback
            or intent.expeditionEntryPortal or intent.interactionRouteReceipt or intent.stalledReturnReceipt)
end

-- A larger Follow slot shift can still reuse the checked path before a normal
-- goal reset clears it. Keep the old rules for special routes and active crossings.
function Navigation._tryRepairFollowGoalChange(actor, state, sourceSquare, goalSquare, intent, previous, now)
    local prior = previous and previous.intent
    if not ordinaryFollowPathRequest(intent) or not ordinaryFollowPathRequest(prior)
        or prior.player ~= intent.player or prior.action ~= intent.action
        or prior.formationShape ~= intent.formationShape
        or prior.portalKey ~= intent.portalKey or prior.cohortKey ~= intent.cohortKey
        or prior.preferVerifiedPath ~= intent.preferVerifiedPath
        or prior.doorBashAsLastResort ~= intent.doorBashAsLastResort
        or intent.goalAdjustedForObstacle then return false end
    if not state.path or state.pathIsPartial or state.pathStealthAvoidance ~= false
        or state.pathSearch or state.nativeLease or state.pendingInteraction
        or state.pathDoorBashTool or state.pendingDoorBash
        or state.onStairSequence or state.chokeReservationKeys
        or not sameSquare(previous.goal, state.pathGoalSquare)
        or not sameSquare(state.goalSquare, state.pathGoalSquare)
        or not U().sameFloor(sourceSquare, goalSquare) or Navigation._betweenFloorHeights(actor) then return false end
    local nextIndex = state.pathIndex or 2
    if not sameSquare(sourceSquare, state.path[nextIndex - 1])
        and not sameSquare(sourceSquare, state.path[nextIndex]) then return false end
    return tryRepairMovingPath(actor, state, sourceSquare, goalSquare, intent, now)
end

-- Native collision steering may place the actor beside (or farther along) the
-- Lua path. Rejoin a validated nearby suffix instead of discarding the route and
-- starting another whole search.
function Navigation._suffixWorkAdmitted(sourceSquare, target, context)
    if context.workCampOnly ~= true then return true end
    if not Navigation._workSquareAdmitted(target, context) then return false end
    local sx, sy, sz = U().position(sourceSquare)
    local tx, ty = U().position(target)
    if sx ~= nil and tx ~= nil and math.floor(sx) ~= math.floor(tx)
        and math.floor(sy) ~= math.floor(ty) then
        -- A diagonal traverses both corner legs; neither may leave camp.
        return Navigation._workSquareAdmitted(U().gridSquare(sx, ty, sz), context)
            and Navigation._workSquareAdmitted(U().gridSquare(tx, sy, sz), context)
    end
    return true
end

local function tryReusePathSuffix(actor, state, sourceSquare, context, now)
    if type(state.path) ~= "table" then return false end
    local startIndex = math.max(2, tonumber(state.pathIndex) or 2)
    local finishIndex = math.min(#state.path, startIndex
        + math.max(1, math.floor(U().config("navigationRouteSuffixLookahead") or 8)))
    local selected, exact
    for index = startIndex, finishIndex do
        if sameSquare(sourceSquare, state.path[index]) then
            selected, exact = index + 1, true
            break
        end
    end
    if not selected then
        -- Several consecutive suffix tiles can be adjacent once diagonal steps
        -- are legal. Prefer the furthest validated one so a collision detour does
        -- not make the companion step backwards before resuming the route.
        for index = finishIndex, startIndex, -1 do
            local candidate = state.path[index]
            if adjacentStep(sourceSquare, candidate, context.draggingBody == true)
                and Navigation._suffixWorkAdmitted(sourceSquare, candidate, context) then
                local passable = passableEdge(sourceSquare, candidate,
                    context.urgent == true
                        and (U().config("navigationEmergencyVegetationScale") or 0.2) or 1, {
                        actor = actor,
                        draggingBody = context.draggingBody == true,
                        blockedEdges = state.blockedEdges,
                        blockedSquares = state.blockedSquares,
                        routeMemory = state.routeMemory,
                        now = now,
                        allowOccupiedGoal = index == #state.path,
                    })
                if passable then selected = index break end
            end
        end
    end
    if not selected then return false end
    SC.NavTraffic.releaseStep(state, actor)
    state.pathIndex = selected
    resetRouteProjection(state)
    state.routeReuseCount = (state.routeReuseCount or 0) + 1
    state.lastRouteReuseAt = now
    recordMovement(actor, "route_suffix_reused", {
        status = exact and "exact" or "adjacent", nextSquare = state.path[selected],
        detail = "index=" .. tostring(selected),
    })
    if SC.Performance and type(SC.Performance.record) == "function" then
        SC.Performance.record("navigation.reuse", U().idOf(actor), 0, 1, false)
    end
    return true
end

-- The actor can have been nudged beside the origin while A* was yielding.
-- Joining its result is a new edge: validate it against current geometry and
-- work/hauling policy before projection or native movement sees the old path.
function Navigation._joinCompletedSearchPath(actor, state, sourceSquare,
        completedSearch, context, now)
    if not state.path or not completedSearch
        or sameSquare(sourceSquare, completedSearch.startSquare) then return true end
    local joined = tryReusePathSuffix(actor, state, sourceSquare, context, now)
    local nextSquare = joined and state.path[state.pathIndex]
    if joined and (nextSquare == nil or (adjacentStep(sourceSquare, nextSquare,
            context.draggingBody == true)
        and Navigation._suffixWorkAdmitted(sourceSquare, nextSquare, context)
        and passableEdge(sourceSquare, nextSquare,
            context.urgent == true
                and (U().config("navigationEmergencyVegetationScale") or 0.2) or 1, {
                actor = actor, draggingBody = context.draggingBody == true,
                blockedEdges = state.blockedEdges, blockedSquares = state.blockedSquares,
                routeMemory = state.routeMemory, now = now,
                allowOccupiedGoal = state.pathIndex == #state.path,
            }))) then return true end
    SC.NavTraffic.releaseStep(state, actor)
    state.path, state.pathGoalSquare, state.pathSearch = nil, nil, nil
    state.pathIndex, state.nextRepathAt = 1, 0
    context.pathSearchReason = "path_deviation"
    Navigation._resetRouteProjection(state)
    return false
end

local function correctRouteProjection(actor, state, sourceSquare, context, now)
    if type(state.path) ~= "table" or not state.path[state.pathIndex or 2]
        or state.nativeLease or state.pendingInteraction then
        resetRouteProjection(state)
        return true
    end
    local index = math.max(2, tonumber(state.pathIndex) or 2)
    local previous, following = state.path[index - 1], state.path[index]
    if Navigation.edgeAffordance(previous, following) then
        resetRouteProjection(state)
        return true
    end
    local segment = tostring(squareKey(previous)) .. ">" .. tostring(squareKey(following))
    if state.routeProjectionSegment ~= segment then resetRouteProjection(state) end
    state.routeProjectionSegment = segment
    local utility = U()
    local ax, ay = utility.position(actor)
    local px, py = utility.position(previous)
    local nx, ny = utility.position(following)
    if ax == nil or px == nil or nx == nil then resetRouteProjection(state) return true end
    px, py, nx, ny = px + 0.5, py + 0.5, nx + 0.5, ny + 0.5
    local dx, dy = nx - px, ny - py
    local lengthSq = dx * dx + dy * dy
    if lengthSq < 0.01 then resetRouteProjection(state) return true end
    local projection = ((ax - px) * dx + (ay - py) * dy) / lengthSq
    local clamped = math.max(0, math.min(1, projection))
    local closestX, closestY = px + dx * clamped, py + dy * clamped
    local crossTrack = math.sqrt((ax - closestX) ^ 2 + (ay - closestY) ^ 2)
    state.routeCrossTrack = crossTrack
    state.routeProjection = projection
    state.routeProjectionAt = now

    if projection > 1.05 and index < #state.path then
        local oldIndex = index
        while index < #state.path do
            local candidate = state.path[index + 1]
            if not candidate or utility.distance(actor, candidate) > 1.15 then break end
            index = index + 1
        end
        state.pathIndex = math.max(oldIndex + 1, index)
        state.routeOvershootCount = (state.routeOvershootCount or 0) + 1
        state.lastRouteOvershootAt = now
        resetRouteProjection(state)
        recordMovement(actor, "route_overshoot", {
            status = "advanced_suffix", nextSquare = state.path[state.pathIndex],
            detail = "index=" .. tostring(state.pathIndex)
                .. " cross-track=" .. string.format("%.2f", crossTrack),
        })
        return true
    end

    local crossLimit = tonumber(utility.config("navigationRouteCrossTrackDistance")) or 0.75
    if crossTrack > crossLimit then
        state.crossTrackSince = state.crossTrackSince or now
    else
        state.crossTrackSince = nil
    end
    if state.lastRouteProjection ~= nil and projection < state.lastRouteProjection - 0.12 then
        state.reverseProgressSince = state.reverseProgressSince or now
    elseif projection >= (state.lastRouteProjection or -math.huge) then
        state.reverseProgressSince = nil
    end
    state.lastRouteProjection = projection
    local unstableMs = tonumber(utility.config("navigationRouteInstabilityMs")) or 350
    if (state.crossTrackSince and now - state.crossTrackSince >= unstableMs)
        or (state.reverseProgressSince and now - state.reverseProgressSince >= unstableMs) then
        local reason = state.crossTrackSince and "cross_track" or "reverse_progress"
        SC.NavTraffic.releaseStep(state, actor)
        state.path, state.pathGoalSquare, state.pathSearch = nil, nil, nil
        state.pathIndex, state.nextRepathAt = 1, 0
        state.routeRestartCount = (state.routeRestartCount or 0) + 1
        state.lastRouteRestartAt, state.lastRouteRestartReason = now, reason
        context.pathSearchReason = "path_deviation"
        resetRouteProjection(state)
        recordMovement(actor, "route_restarted", {
            status = reason, detail = "cross-track=" .. string.format("%.2f", crossTrack),
        })
        return false
    end
    return true
end
Navigation._repairMovingPathForTests = tryRepairMovingPath
Navigation._reusePathSuffixForTests = tryReusePathSuffix
Navigation._correctRouteProjectionForTests = correctRouteProjection
-- Test seam (follow tracking): a moving target must re-plan on a much smaller goal
-- drift than a static goal so a following companion turns with the leader.
Navigation._goalResetDistanceForTests = goalResetDistance

-- Test seam (occupied-goal handling, review 3.2): static traversability and dynamic
-- occupancy are separate -- a mover adds crowd cost (and none when the goal is
-- allowed to be occupied), while a static blocker is always impassable.
Navigation._passableEdgeForTests = passableEdge
function Navigation.dragEdgeAllowed(actor, fromSquare, toSquare, now)
    local permitted, _, reason = passableEdge(fromSquare, toSquare, 1, {
        actor = actor, draggingBody = true, now = now,
        allowOccupiedGoal = true,
    })
    return permitted == true, reason
end

-- Test seams (stealth danger overlay, review 3.5): a long search's overlay prunes
-- dead/departed threats on a throttled cadence instead of scoring a frozen snapshot.
Navigation._buildStealthOverlayForTests = buildStealthOverlay
Navigation._refreshStealthOverlayForTests = refreshStealthOverlay
Navigation._stealthThreatPenaltyForTests = stealthThreatPenalty

local function rotatedVector(x, y, radians)
    local cosine, sine = math.cos(radians), math.sin(radians)
    return x * cosine - y * sine, x * sine + y * cosine
end

-- Combat spacing runs on a player-like reflex cadence and must not wait for A*.
-- Probe a short continuous step, then try deterministic nearby headings. The
-- actor's stable side preference prevents alternating left/right around the same
-- obstacle on consecutive combat ticks.
function Navigation.combatVector(actor, target, kind, snapshot, clearanceDistance)
    local utility = U()
    local ax, ay, az = utility.position(actor)
    local tx, ty = utility.position(target)
    if ax == nil or tx == nil then return nil, nil, false, "position_unavailable" end
    local towardX, towardY = tx - ax, ty - ay
    local length = math.sqrt(towardX * towardX + towardY * towardY)
    if length < 0.001 then return nil, nil, false, "overlapping_target" end
    towardX, towardY = towardX / length, towardY / length
    local side = utility.stableHash(utility.idOf(actor)) % 2 == 0 and 1 or -1
    local baseX, baseY = towardX, towardY
    if kind == "backstep" then
        baseX, baseY = -towardX, -towardY
    elseif kind == "kite" then
        baseX, baseY = -towardY * side, towardX * side
    end
    local angles = kind == "kite"
        and { 0, math.rad(45), -math.rad(45), math.pi }
        or { 0, side * math.rad(45), -side * math.rad(45),
            side * math.rad(90), -side * math.rad(90) }
    local probeDistance = math.max(0.1,
        tonumber(clearanceDistance) or
        tonumber(utility.config("combatSteeringProbeDistance")) or 0.45)
    local sourceSquare = utility.squareOf(actor)
    local nativeProbeAvailable = utility.hasMethod(actor, "isCompanionMovementClear")
    local best, bestCost, barrier, safeFenceLanding
    local threats = type(snapshot) == "table" and snapshot.threats or nil
    local threatFacts
    if type(threats) == "table" then
        threatFacts = {}
        for threatIndex = 1, math.min(#threats, 12) do
            local threat = threats[threatIndex]
            local other = threat and threat.actor
            if other and not utility.isDead(other) and utility.sameFloor(actor, other)
                and not (kind == "approach" and other == target) then
                local ox, oy = utility.position(other)
                if ox then
                    threatFacts[#threatFacts + 1] = { actor = other, x = ox, y = oy,
                        before = math.sqrt((ox - ax)^2 + (oy - ay)^2) }
                end
            end
        end
    end
    local crowdFacts = {}
    if type(snapshot) == "table" then
        local function addBody(other)
            if other == nil or other == actor or utility.isDead(other)
                or not utility.sameFloor(actor, other) then return end
            local ox, oy = utility.position(other)
            if ox and (ox - ax)^2 + (oy - ay)^2
                <= (probeDistance + 0.5)^2 then
                crowdFacts[#crowdFacts + 1] = { x = ox, y = oy }
            end
        end
        for _, ally in ipairs(snapshot.allies or {}) do
            addBody(ally and ally.actor)
        end
        if type(snapshot.player) == "table" then
            addBody(snapshot.player.actor)
        end
    end
    for index, angle in ipairs(angles) do
        local dx, dy = rotatedVector(baseX, baseY, angle)
        local toX, toY = ax + dx * probeDistance, ay + dy * probeDistance
        local clear = true
        if nativeProbeAvailable then
            local nativeClear, called = utility.call(
                actor, "isCompanionMovementClear", toX, toY, az or 0)
            clear = called and nativeClear == true
        end
        local destination = utility.gridSquare(math.floor(toX), math.floor(toY), az or 0)
        -- A fence or a window sits on the tile boundary, and this probe reaches
        -- less than half a tile, so the step nearly always lands back inside
        -- the actor's own square and the edge was never examined at all. The
        -- native clearance test does not report a climbable barrier either, so
        -- combat kept steering into a fence and grinding against it. Look at
        -- the edge toward the neighbouring tile in this direction, which is
        -- where the barrier actually lives.
        local neighbour = utility.gridSquare(
            math.floor(ax) + (dx > 0.35 and 1 or dx < -0.35 and -1 or 0),
            math.floor(ay) + (dy > 0.35 and 1 or dy < -0.35 and -1 or 0),
            az or 0)
        if (clear or (kind == "approach" and index == 1))
            and sourceSquare and neighbour
            and not sameSquare(sourceSquare, neighbour) then
            local affordance = Navigation.edgeAffordance(sourceSquare, neighbour)
            local affordanceKind = type(affordance) == "table" and affordance.kind or nil
            if affordanceKind == "door" and affordance.object
                and SC.Topology and type(SC.Topology.objectOpen) == "function"
                and SC.Topology.objectOpen(affordance.object)
                and not SC.Topology.objectBarricaded(affordance.object) then
                affordanceKind = nil
            end
            if affordanceKind ~= nil then
                clear = false
                -- A barrier a person can cross is a different answer from a
                -- wall: the caller routes for it instead of giving up.
                if affordanceKind == "fence" or affordanceKind == "window"
                    or affordanceKind == "window_frame" or affordanceKind == "door" then
                    barrier = barrier or affordanceKind
                end
                -- The direct route may meet a fence while an angled micro-step
                -- is clear. Repeating that side-step makes fighters pace along
                -- the rail forever. When the far side is empty and the zombie
                -- is well beyond it, hand the landing tile to Navigation's
                -- existing native climb owner instead.
                local nx, ny = utility.position(neighbour)
                if index == 1 and kind == "approach" and affordanceKind == "fence"
                    and nx ~= nil and ny ~= nil
                    and math.abs(math.floor(ax) - math.floor(nx))
                        + math.abs(math.floor(ay) - math.floor(ny)) == 1
                    and utility.isSquareFree(neighbour)
                    and select(1, utility.movingBlocker(neighbour, actor,
                        { swept = true })) == nil then
                    local lx, ly = math.floor(nx) + 0.5, math.floor(ny) + 0.5
                    local landingClear = (tx - lx)^2 + (ty - ly)^2 >= 2.5^2
                    if landingClear and type(threats) == "table" then
                        for _, threat in ipairs(threats) do
                            local other = threat and threat.actor
                            if other and not utility.isDead(other) then
                                local ox, oy = utility.position(other)
                                if ox and (ox - lx)^2 + (oy - ly)^2 < 2.25^2 then
                                    landingClear = false
                                    break
                                end
                            end
                        end
                    end
                    if landingClear then safeFenceLanding = neighbour end
                end
            end
        end
        if clear and sourceSquare and destination and not sameSquare(sourceSquare, destination) then
            if clearanceDistance ~= nil and probeDistance > 1 then
                -- A long escape proposal spans several square edges.
                clear = Navigation.openSegment(actor, toX, toY, az) == true
            else
                clear = select(1, passableEdge(sourceSquare, destination, 1, {
                    actor = actor, now = utility.nowMs(), allowOccupiedGoal = false,
                })) == true
            end
        end
        if clear then
            for _, body in ipairs(crowdFacts) do
                if utility.bodyBlocksSegmentAt(ax, ay, body.x, body.y,
                    toX, toY, 0.5) then
                    clear = false
                    break
                end
            end
        end
        local danger = index * 0.001
        if clear and threatFacts then
            for _, threat in ipairs(threatFacts) do
                local other, ox, oy, before = threat.actor, threat.x, threat.y,
                    threat.before
                local after = math.sqrt((ox - toX)^2 + (oy - toY)^2)
                if utility.bodyBlocksSegmentAt(ax, ay, ox, oy, toX, toY, 0.6)
                    or (before < 1.3 and after < before - 0.05)
                    or (other == target and after < before - 0.02) then
                    clear = false
                    break
                end
                danger = danger + math.max(0, 2.25 - after)^2
            end
        end
        if clear and (best == nil or danger < bestCost) then
            best, bestCost = { x = dx, y = dy, index = index }, danger
            if threats == nil or (index == 1 and bestCost <= 0.001) then break end
        end
    end
    if safeFenceLanding then
        return nil, nil, false, "barrier:fence", safeFenceLanding
    end
    if best then
        if best.index > 1 then
            local state = stateFor(actor)
            state.combatSteerCount = (state.combatSteerCount or 0) + 1
            state.lastCombatSteerAt = utility.nowMs()
            state.lastCombatSteerKind = kind
            recordMovement(actor, "combat_micro_steer", {
                action = kind, candidate = best.index,
            })
        end
        return best.x, best.y, best.index > 1, best.index > 1 and "steered" or "direct"
    end
    -- Every way forward was barred, and at least one of them by something a
    -- person climbs. Say so, so combat routes across it instead of reporting a
    -- dead end and steering into it again next tick.
    if barrier ~= nil then return nil, nil, false, "barrier:" .. tostring(barrier) end
    return nil, nil, false, "no_clear_alternative"
end

-- Consecutive engine failures from one spot. Position is compared rather than
-- square, because being wedged in furniture is a sub-tile condition: the square
-- never changes while the companion shuffles against a chair leg.
function Navigation._noteNativeFailureStuck(actor, state, now)
    local x, y, z = U().position(actor)
    if x == nil then return false end
    local key = string.format("%.1f:%.1f:%d", x, y, math.floor(z or 0))
    if state.nativeFailureKey ~= key then
        state.nativeFailureKey, state.nativeFailureStreak = key, 1
        return false
    end
    state.nativeFailureStreak = (tonumber(state.nativeFailureStreak) or 0) + 1
    local limit = math.max(1, math.floor(
        tonumber(U().config("navigationNativeFailureStuckAttempts")) or 3))
    return state.nativeFailureStreak >= limit
end

function Navigation._clearNativeFailureStreak(state)
    if type(state) ~= "table" then return end
    state.nativeFailureKey, state.nativeFailureStreak = nil, nil
    state.nativeRecoveryDue = nil
end

local function beginNativeLease(state, targets, fromSquare, toSquare, ultimateGoal,
        now, reason, multiGoal, movingTarget, affordance, actor, intent)
    clearDirectMotion(state)
    local list = nativeTargets(targets)
    local leaseMs = affordance == "multi_level"
        and (U().config("navigationMultiLevelLeaseMs") or 30000)
        or (movingTarget and (U().config("navigationMovingLeaseMs") or 2500)
            or (U().config("navigationNativeLeaseMs") or 6500))
    local worldX, worldY, worldZ = U().position(actor or fromSquare)
    local _, goalDistance = U().arrived(actor or fromSquare, ultimateGoal, {
        targetKind = "square", distance = 0,
    })
    state.nativeLease = {
        targets = list,
        fromSquare = fromSquare,
        toSquare = toSquare,
        ultimateGoal = ultimateGoal,
        ultimateGoalKey = squareKey(ultimateGoal),
        startedAt = now,
        activeStartedAt = Navigation._isFollowRouting(intent) and U().activeNowMs() or nil,
        expires = now + leaseMs,
        reason = reason or "native_corridor",
        multiGoal = multiGoal == true,
        movingTarget = movingTarget == true,
        affordance = affordance,
        progressSquareKey = squareKey(fromSquare),
        progressAt = now,
        positionProgressAt = now,
        activityHeartbeatAt = now,
        lastWorldX = worldX,
        lastWorldY = worldY,
        lastWorldZ = worldZ,
        lastGoalDistance = goalDistance,
        leaseMs = leaseMs,
        cohortKey = intent and intent.cohortKey,
        cqbRole = intent and intent.cqbRole,
        groupParticipants = intent and intent.groupParticipants,
        urgent = intent and intent.urgent == true,
        workCampOnly = intent and intent.workCampOnly == true,
        workIndoorOnly = intent and intent.workIndoorOnly == true,
        workReach = intent and intent.workReach == true,
        requireSameSquare = intent and intent.requireSameSquare == true,
        draggingBody = intent and intent.draggingBody == true,
        arrivalDistance = intent and tonumber(intent.arrivalDistance) or nil,
        supervisorToken = intent and intent.supervisorToken,
        windowIntent = U().copyShallow(intent),
    }
    -- A changing follow goal can cancel and restart the native path before
    -- its own stall timer fires. Count fresh leases from one unchanged actor
    -- position across those cancellations.
    if worldX and state.nativeNoMotionX and state.nativeNoMotionY
        and (worldX - state.nativeNoMotionX) ^ 2
            + (worldY - state.nativeNoMotionY) ^ 2 < 0.04 then
        state.nativeNoMotionStarts = (state.nativeNoMotionStarts or 0) + 1
    else
        state.nativeNoMotionX, state.nativeNoMotionY = worldX, worldY
        state.nativeNoMotionSince, state.nativeNoMotionStarts = now, 1
    end
    if (state.nativeNoMotionStarts or 0) >= 3
        and now - (state.nativeNoMotionSince or now) >= 3000 then
        state.nativeRestartRecoveryDue = true
    end
end
Navigation._beginNativeLeaseForTests = beginNativeLease

function Navigation._betweenFloorHeights(actor)
    local _, _, z = U().position(actor)
    return type(z) == "number"
        and math.abs(z - math.floor(z + 0.5)) > 0.05
end

function Navigation._campStairLanding(actor, lease)
    if not lease or lease.affordance ~= "multi_level"
        or lease.workCampOnly ~= true or not lease.ultimateGoal
        or not SC.BaseLife or type(SC.BaseLife.isInside) ~= "function"
        or SC.BaseLife.isInside(actor)
        or type(SC.BaseLife.allowsFloorTransit) ~= "function"
        or not SC.BaseLife.allowsFloorTransit(lease.fromSquare,
            lease.ultimateGoal, lease) then return false end
    local _, _, z = U().position(actor)
    local _, _, goalZ = U().position(lease.ultimateGoal)
    -- The engine sometimes reports the upper stair square at exact z=1,
    -- before the body reaches the camp's solid landing. Its lower neighbour
    -- need not itself be tagged as a stair tread. Stay with the verified
    -- native route for this short final approach.
    return z ~= nil and goalZ ~= nil and math.abs(z - goalZ) <= 0.05
        and U().distance(actor, lease.ultimateGoal) <= 4
end

function Navigation.isCampStairLanding(actor)
    local state = actor and states[actor] or nil
    return state ~= nil and Navigation._campStairLanding(actor, state.nativeLease) or false
end

local function nativeLeaseArrival(actor, lease)
    local arrival = lease and lease.arrivalDistance
        or U().config("navigationArrivalDistance") or 0.6
    for _, target in ipairs(lease and lease.targets or {}) do
        local reached = U().arrived(actor, target, {
            targetKind = "square", distance = arrival,
        })
        if reached and lease.requireSameSquare == true
            and not sameSquare(actor, target) then reached = false end
        -- getSquare() changes immediately as the character centre crosses the
        -- tile boundary. At a door that is too early: stopping PathFindBehavior2
        -- there leaves half the collision capsule in the leaf and the next pulse
        -- walks back to retry. Require continuous clearance through the door plane.
        if reached and (lease.affordance == "multi_level"
            or lease.affordance == "stairs" or lease.affordance == "slope"
            or lease.affordance == "stair_recovery") then
            local _, _, actorZ = U().position(actor)
            local _, _, targetZ = U().position(target)
            if actorZ == nil or targetZ == nil
                or math.abs(actorZ - math.floor(targetZ)) > 0.05 then
                reached = false
            end
        end
        if reached and lease.affordance == "door"
            and not actorClearOfDoorway(actor, lease) then reached = false end
        if reached then
            return target
        end
    end
    return nil
end

-- PathFindBehavior2 may need several frames before it publishes an active path.
-- A running leader can move the formation goal beyond the normal drift threshold
-- during that startup window. Keep the just-issued path when both goals are still
-- ahead in the same general direction; a turn or reversal still cancels at once.
local function usefulMovingGoalDuringStart(actor, lease, goalSquare, leaseAge)
    if not lease or lease.movingTarget ~= true then return false end
    local telemetry = pathTelemetry(actor)
    local grace = (telemetry.pending == true or lease.wasPending == true)
        and (tonumber(U().config("navigationNativePendingMs")) or 6500)
        or (tonumber(U().config("navigationNativeStartGraceMs")) or 650)
    if leaseAge >= grace then return false end
    return goalsShareHeading(actor, lease.ultimateGoal, goalSquare)
end

-- First closed door crossed by the grid line from (x, y) toward (tx, ty) on
-- floor z within `limit` edges, returned as door, fromSquare, toSquare.
local function closedDoorOnLine(x, y, z, tx, ty, limit)
    local utility = U()
    for _ = 1, limit do
        if x == tx and y == ty then return nil end
        local nx, ny = x, y
        if math.abs(tx - x) >= math.abs(ty - y) then
            nx = x + (tx > x and 1 or -1)
        else
            ny = y + (ty > y and 1 or -1)
        end
        local from, to = utility.gridSquare(x, y, z), utility.gridSquare(nx, ny, z)
        if from == nil or to == nil then return nil end
        local door, kind = barrierBetween(from, to)
        if kind == "door" and door ~= nil and not objectOpen(door) then
            return door, from, to
        end
        x, y = nx, ny
    end
    return nil
end

-- First closed door on the grid line from the actor toward its engine path's
-- next point (bounded), returned as door, fromSquare, toSquare.
local function nativePathDoorAhead(actor, lease, steps)
    local utility = U()
    local current = utility.squareOf(actor)
    local target = type(lease) == "table" and (lease.nativeNextSquare or lease.toSquare) or nil
    if current == nil or target == nil then return nil end
    local x, y, z = utility.position(current)
    local tx, ty, tz = utility.position(target)
    if x == nil or tx == nil then return nil end
    z = math.floor(z or 0)
    if math.floor(tz or 0) ~= z then return nil end
    local limit = math.max(1, math.floor(tonumber(steps)
        or tonumber(utility.config("navigationNativeDoorScanSteps")) or 6))
    return closedDoorOnLine(math.floor(x), math.floor(y), z,
        math.floor(tx), math.floor(ty), limit)
end

-- A native route to another floor has no same-floor destination to scan until
-- PathFindBehavior2 publishes its next waypoint. Even with a waypoint, its
-- straight grid scan can miss a door immediately beside a diagonal approach.
-- When the bridge reports that its current path step is physically held by a
-- closed door, inspect only the four edges touching the actor and choose the
-- door in the actual movement direction. Do not infer a door from the distant
-- upstairs goal: the route may first turn toward a staircase elsewhere.
function Navigation.nativeHeldDoorAtActor(actor, telemetry)
    local blocked, checked = U().call(actor, "isCompanionPathBlockedByDoor")
    if not checked or blocked ~= true then return nil end
    local utility = U()
    local current = utility.squareOf(actor)
    local ax, ay, az = utility.position(actor)
    if current == nil or ax == nil then return nil end
    local tx, ty = telemetry.pathNextX, telemetry.pathNextY
    if tx == nil or ty == nil or (tx - ax) ^ 2 + (ty - ay) ^ 2 < 0.01 then
        local facing, ok = utility.call(actor, "getForwardDirection")
        if not ok or facing == nil then return nil end
        tx, ty = utility.position(facing)
        if tx == nil or ty == nil then return nil end
        tx, ty = ax + tx, ay + ty
    end
    local dx, dy = tx - ax, ty - ay
    local length = math.sqrt(dx * dx + dy * dy)
    if length < 0.01 then return nil end
    dx, dy = dx / length, dy / length
    local x, y = math.floor(ax), math.floor(ay)
    local bestDoor, bestFrom, bestTo, bestScore
    for _, edge in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
        local alignment = dx * edge[1] + dy * edge[2]
        if alignment > 0.5 then
            local neighbor = utility.gridSquare(x + edge[1], y + edge[2], az or 0)
            if neighbor then
                local door, kind = barrierBetween(current, neighbor)
                if kind == "door" and door ~= nil and not objectOpen(door)
                    and (bestScore == nil or alignment > bestScore) then
                    bestDoor, bestFrom, bestTo, bestScore =
                        door, current, neighbor, alignment
                end
            end
        end
    end
    return bestDoor, bestFrom, bestTo
end

local function roomKeyOf(square)
    if square == nil then return nil end
    local utility = U()
    local id, ok = utility.call(square, "getRoomIDString")
    if ok and id ~= nil and tostring(id) ~= "" and tostring(id) ~= "-1" then
        return tostring(id)
    end
    id, ok = utility.call(square, "getRoomID")
    if ok and tonumber(id) ~= nil and tonumber(id) ~= -1 then return tostring(id) end
    return nil
end

local function rememberLockedRoom(square, door, now)
    local key = roomKeyOf(square)
    if key == nil or door == nil then return false end
    local utility = U()
    if lockedRooms[key] == nil then
        local count, oldestKey, oldestExpiry = 0, nil, math.huge
        for roomKey, entry in pairs(lockedRooms) do
            count = count + 1
            if entry.expires < oldestExpiry then oldestKey, oldestExpiry = roomKey, entry.expires end
        end
        if oldestKey and count >= math.max(1,
            tonumber(utility.config("navigationLockedRoomLimit")) or 32) then
            lockedRooms[oldestKey] = nil
        end
    end
    lockedRooms[key] = {
        door = door,
        expires = now + (tonumber(utility.config("navigationLockedRoomMemoryMs")) or 600000),
    }
    return true
end

-- True while `square` lies in a room an engine route could only enter through
-- a door that is still closed and locked to this actor. The actor's own room
-- never counts, and an opened or unlocked door clears the memory at once.
function Navigation.behindLockedDoor(actor, square, now)
    local remembered = false
    for _ in pairs(lockedRooms) do remembered = true break end
    if not remembered then return false end
    local key = roomKeyOf(square)
    local entry = key and lockedRooms[key] or nil
    if entry == nil then return false end
    now = tonumber(now) or U().nowMs()
    if now >= entry.expires or objectOpen(entry.door) or not objectLocked(entry.door) then
        lockedRooms[key] = nil
        return false
    end
    if actor ~= nil then
        if roomKeyOf(U().squareOf(actor)) == key then return false end
        if actorCanUnlock(actor, entry.door, U().squareOf(actor)) then return false end
    end
    return true
end

local function maintainNativeLease(actor, state, goalSquare, now)
    local lease = state.nativeLease
    if not lease then return nil, nil end
    local leaseAge, noProgressFor, activeNow = Navigation._routeTimeoutAges(lease, now)
    local goalMoved = lease.ultimateGoalKey and squareKey(goalSquare) ~= lease.ultimateGoalKey
        and lease.ultimateGoal and U().distance(lease.ultimateGoal, goalSquare)
            >= goalResetDistance(lease)
    -- A work selector may change goals while the engine is carrying the body
    -- between floors. Apply that change after the crossing reaches a landing.
    if goalMoved and Navigation._betweenFloorHeights(actor) then goalMoved = false end
    if goalMoved and not usefulMovingGoalDuringStart(actor, lease, goalSquare, leaseAge) then
        state.nativeLeaseEndReason = "native_goal_changed"
        -- Cancelling only the Lua lease leaves PathFindBehavior2 running toward
        -- its old destination while the replacement A* search yields over later
        -- frames. Stop the engine-owned path first so a follower cannot walk far
        -- away in a straight line during recalculation.
        if SC.NativeActions and type(SC.NativeActions.stopDirect) == "function" then
            pcall(SC.NativeActions.stopDirect, actor, { preservePosture = true })
        end
        state.nativeLease = nil
        return "cancelled", "native_goal_changed"
    elseif goalMoved then
        lease.deferredGoalSquare = goalSquare
        lease.deferredGoalKey = squareKey(goalSquare)
    end
    if lease.nativePaused == true then
        if now < (tonumber(lease.passagePausedUntil) or 0) then
            return "active", "holding_stair_passage"
        end
        state.nativeLease = nil
        return "cancelled", "native_stair_admission_retry"
    end
    local arrived = nativeLeaseArrival(actor, lease)
    if arrived then
        state.nativeLeaseEndReason = "native_arrived"
        markActorPassage(actor, state, now)
        rememberRouteEdge(state, lease.fromSquare,
            lease.multiGoal and arrived or lease.toSquare,
            true, lease.reason, nil, now)
        if SC.NativeActions and type(SC.NativeActions.stopDirect) == "function" then
            pcall(SC.NativeActions.stopDirect, actor, { preservePosture = true })
        end
        state.nativeLease = nil
        state.lastProgressAt = now
        return "arrived", arrived
    end
    -- A missed update can extend the route's motion budget. An expired
    -- corridor reservation may already belong to the next companion.
    if activeNow ~= nil and state.chokeReservationKeys
        and not SC.NavTraffic.ownsChoke(state, actor, now) then
        if SC.NativeActions and type(SC.NativeActions.stopDirect) == "function" then
            pcall(SC.NativeActions.stopDirect, actor, { preservePosture = true })
        end
        state.nativeLease = nil
        state.nativeLeaseEndReason = "native_choke_expired"
        releaseChoke(state, actor)
        return "cancelled", "native_choke_expired"
    end
    if lease.affordance == "door" then
        local currentDoor, currentKind = barrierBetween(lease.fromSquare, lease.toSquare)
        if currentKind == "door" and currentDoor ~= nil and not objectOpen(currentDoor) then
            -- The edge was validated while open, but doors are mutable.  Stop the
            -- stale engine path immediately and retain the Lua route so this same
            -- request can reopen/reclassify the threshold without a stall timeout
            -- or a false static-edge blacklist.
            if SC.NativeActions and type(SC.NativeActions.stopDirect) == "function" then
                pcall(SC.NativeActions.stopDirect, actor, { preservePosture = true })
            end
            state.nativeLease = nil
            state.openDoorDirectKey, state.openDoorDirectUntil = nil, nil
            state.openDoorRetryKey, state.openDoorRetryAttempts = nil, nil
            state.nextRepathAt = 0
            state.lastProgressAt = now
            recordMovement(actor, "portal_state_changed", {
                blocker = "door", status = "door_closed_during_native_path",
                targetSquare = lease.toSquare,
            })
            return "cancelled", "door_closed_retry"
        end
    end
    local currentSquare = U().squareOf(actor)
    local currentKey = squareKey(currentSquare)
    if lease.affordance == "multi_level" and lease.workCampOnly
        and currentKey ~= lease.progressSquareKey
        and not SC.Navigation._workSquareAdmitted(currentSquare, lease)
        and not (SC.BaseLife and type(SC.BaseLife.admitsStairTransit) == "function"
            and SC.BaseLife.admitsStairTransit(currentSquare, lease))
        and not Navigation._campStairLanding(actor, lease)
        and not Navigation._betweenFloorHeights(actor) then
        if SC.NativeActions and type(SC.NativeActions.stopDirect) == "function" then
            pcall(SC.NativeActions.stopDirect, actor, { preservePosture = true })
        end
        state.nativeLease = nil
        state.nativeLeaseEndReason = "work_path_outside_camp"
        return "failed", "path_blocked:cross_floor_work_area"
    end
    local progressed = false
    if currentKey and currentKey ~= lease.progressSquareKey then
        lease.progressSquareKey = currentKey
        progressed = true
        markActorPassage(actor, state, now)
    end
    local worldX, worldY, worldZ = U().position(actor)
    local progressDistance = tonumber(U().config("navigationProgressDistance")) or 0.08
    if worldX and lease.lastWorldX then
        local dx, dy = worldX - lease.lastWorldX, worldY - lease.lastWorldY
        if dx * dx + dy * dy >= progressDistance * progressDistance
            or math.abs((worldZ or 0) - (lease.lastWorldZ or 0)) >= 0.1 then
            progressed = true
        end
    end
    local _, goalDistance = U().arrived(actor, lease.ultimateGoal, {
        targetKind = "square", distance = 0,
    })
    local goalProgress = tonumber(U().config("navigationGoalProgressDistance")) or 0.05
    if goalDistance < math.huge and lease.lastGoalDistance
        and goalDistance <= lease.lastGoalDistance - goalProgress then
        progressed = true
    end
    local actorState = U().movementStateBlocker(actor)
    local telemetry = pathTelemetry(actor)
    lease.telemetry = telemetry
    if telemetry.pathNextIsSet == true and telemetry.pathNextX ~= nil
        and telemetry.pathNextY ~= nil then
        local _, _, actorZ = U().position(actor)
        local nextSquare = U().gridSquare(math.floor(telemetry.pathNextX),
            math.floor(telemetry.pathNextY), actorZ or 0)
        if nextSquare then
            lease.nativeNextSquare = nextSquare
            local nextKey = squareKey(nextSquare)
            if lease.draggingBody and currentSquare and nextKey ~= currentKey then
                local allowed, dragReason
                if adjacentStep(currentSquare, nextSquare) then
                    allowed, dragReason = SC.Navigation.dragEdgeAllowed(
                        actor, currentSquare, nextSquare, now)
                else
                    allowed, dragReason = false, "drag_unverified_native_edge"
                end
                if not allowed then
                    if SC.NativeActions and type(SC.NativeActions.stopDirect) == "function" then
                        pcall(SC.NativeActions.stopDirect, actor, { preservePosture = true })
                    end
                    state.nativeLease = nil
                    return "failed", "path_blocked:" .. tostring(dragReason)
                end
            end
            -- PathFindBehavior2 may advance its next waypoint while the actor
            -- remains wedged. Only translated actor position renews the lease.
            lease.nativeNextKey = nextKey
            state.lastAttemptFrom = U().squareOf(actor) or lease.fromSquare
            state.lastAttemptTo = nextSquare
            if lease.affordance == "multi_level" and currentSquare
                and nextKey ~= currentKey
                and not Navigation._betweenFloorHeights(actor)
                and (squareHasStairs(currentSquare) or squareHasStairs(nextSquare)
                    or differentFloor(currentSquare, nextSquare)) then
                local accepted, passageStatus = ensureGroupPassage(actor, state,
                    currentSquare, nextSquare, "stairs", {
                        cohortKey = lease.cohortKey,
                        cqbRole = lease.cqbRole,
                        groupParticipants = lease.groupParticipants,
                        urgent = lease.urgent,
                        supervisorToken = lease.supervisorToken,
                    }, now)
                if accepted ~= true then
                    if accepted == false then
                        if SC.NativeActions
                            and type(SC.NativeActions.stopDirect) == "function" then
                            pcall(SC.NativeActions.stopDirect, actor, {
                                preservePosture = true,
                            })
                        end
                        state.nativeLease = nil
                        return "failed", passageStatus or "stair_passage_stop_rejected"
                    end
                    lease.nativePaused = true
                    lease.passagePausedUntil = now
                        + (tonumber(U().config("navigationPassageYieldMs")) or 500)
                    return "active", passageStatus or "holding_stair_passage"
                end
                lease.nativePaused, lease.passagePausedUntil = nil, nil
            end
        end
    end
    local windowPhase,windowReason=Navigation._windowForNativeLease(actor,state,lease,now)
    if windowPhase then return windowPhase,windowReason end
    -- The engine pathfinder plans straight through closed doors, and a
    -- companion does not collide with them on its route, so it walked through
    -- locked doors that never opened. Open a closed door just ahead the normal
    -- way, or stop and mark the doorway blocked when it is locked.
    -- An actor updated rarely (a stranger on the one-second faction pulse)
    -- covers several tiles between checks at a jog, so look further ahead and
    -- open sooner the farther it moved since the last check. A closed door
    -- crossed in between is logged: that is the clipping this guard prevents.
    local checkX, checkY, checkZ = lease.doorCheckX, lease.doorCheckY, lease.doorCheckZ
    if checkX == nil then checkX, checkY, checkZ = U().position(lease.fromSquare) end
    local stride = 0
    if worldX and checkX and math.floor(checkZ or 0) == math.floor(worldZ or 0) then
        stride = math.sqrt((worldX - checkX) ^ 2 + (worldY - checkY) ^ 2)
    end
    lease.doorCheckX, lease.doorCheckY, lease.doorCheckZ = worldX, worldY, worldZ
    local baseSteps = math.max(1, math.floor(
        tonumber(U().config("navigationNativeDoorScanSteps")) or 6))
    local maxSteps = math.max(baseSteps, math.floor(
        tonumber(U().config("navigationNativeDoorMaxScanSteps")) or 12))
    local scanSteps = math.min(maxSteps, math.max(baseSteps, math.ceil(stride * 2) + 2))
    if stride >= 1 then
        local crossed = closedDoorOnLine(math.floor(checkX), math.floor(checkY),
            math.floor(worldZ or 0), math.floor(worldX), math.floor(worldY), scanSteps)
        local reopened = false
        for _, entry in ipairs(state.openedDoors or {}) do
            if entry.object == crossed then reopened = true break end
        end
        if crossed ~= nil and not reopened then
            U().diagnostic("navigation-door", actor, string.format(
                "action=crossed_closed_door stride=%.1f locked=%s",
                stride, tostring(objectLocked(crossed))))
        end
    end
    -- The native door probe tests PolygonalMap2 twice. Only ask after the
    -- actor has stopped translating long enough to suggest an actual hold.
    local aheadDoor, doorFrom, doorTo
    if noProgressFor >= 400 then
        aheadDoor, doorFrom, doorTo =
            Navigation.nativeHeldDoorAtActor(actor, telemetry)
    end
    if aheadDoor == nil then
        aheadDoor, doorFrom, doorTo = nativePathDoorAhead(actor, lease, scanSteps)
    end
    if aheadDoor ~= nil then
        if objectLocked(aheadDoor)
            and not actorCanUnlock(actor, aheadDoor, doorFrom) then
            if SC.NativeActions and type(SC.NativeActions.stopDirect) == "function" then
                pcall(SC.NativeActions.stopDirect, actor, { preservePosture = true })
            end
            state.nativeLease = nil
            -- A door this companion cannot unlock stays shut. The edge was
            -- being forgotten after the ordinary static blacklist of a few
            -- seconds, while the room behind it is remembered for ten minutes,
            -- so every replan re-explored the same locked door: the search
            -- spent its whole budget proving there is no way through, failed,
            -- and started again a few seconds later. Playtest: one companion
            -- did that against the same door for minutes. Hold the edge for as
            -- long as the room is held, so the search knows from the start.
            blacklistEdge(state, doorFrom, doorTo, "door", aheadDoor, now, "static_edge", "high",
                tonumber(U().config("navigationLockedRoomMemoryMs")) or 600000)
            recordBlocker(actor, state, "door", aheadDoor, doorTo, nil,
                "native_locked_door", now, "static_edge", "high")
            rememberLockedRoom(doorTo, aheadDoor, now)
            -- A follower may still hold a cached player-track route across
            -- this edge. Drop it now so the next request searches around the
            -- newly blacklisted door rather than retrying the same crossing.
            SC.NavTraffic.releaseStep(state, actor)
            state.path, state.pathGoalSquare, state.pathSearch = nil, nil, nil
            state.pathIndex, state.nextRepathAt = 1, 0
            state.pathReason, state.pathFailure = "native_locked_door", nil
            return "failed", "path_blocked:door_locked"
        end
        local openDistance = math.min(scanSteps, math.max(
            tonumber(U().config("navigationNativeDoorOpenDistance")) or 1.6, stride * 1.5 + 0.5))
        if U().distance(actor, doorTo) <= openDistance then
            local opened, openStatus = V().handleDoor(actor, state, aheadDoor,
                doorFrom, doorTo, now, traversalContext)
            if opened == false then
                if SC.NativeActions and type(SC.NativeActions.stopDirect) == "function" then
                    pcall(SC.NativeActions.stopDirect, actor, { preservePosture = true })
                end
                state.nativeLease = nil
                return "failed", openStatus or "door_open_failed"
            elseif opened == nil then
                return "active", openStatus or "opening_door"
            end
        end
    end
    if lease.draggingBody and SC.NativeActions
        and type(SC.NativeActions.faceDraggedCorpse) == "function" then
        SC.NativeActions.faceDraggedCorpse(actor,
            lease.nativeNextSquare or lease.toSquare)
    end
    local leaseMs = tonumber(lease.leaseMs) or U().config("navigationNativeLeaseMs") or 6500
    if progressed then
        noProgressFor = 0
        lease.progressAt = now
        lease.positionProgressAt = now
        lease.activeProgressAt = activeNow
        lease.lastWorldX, lease.lastWorldY, lease.lastWorldZ = worldX, worldY, worldZ
        lease.lastGoalDistance = goalDistance
        lease.expires = now + leaseMs
        state.lastProgressAt = now
    end
    if actorState ~= nil or telemetry.active == true then
        lease.activityHeartbeatAt = now
    end
    -- The stock tall-wall animation owns the body during an opaque engine
    -- route. Its climb can remain on the near side longer than a walking
    -- stall allows. Keep the route until the real animation exits or the
    -- existing stuck-climb watchdog is reached.
    local wallClimbTimedOut = false
    if lease.reason == "engine_goal" and actorState == "climbing"
        and U().objectLabel(select(1, U().call(actor, "getCurrentState"))) == "ClimbOverWallState" then
        local clock = activeNow or now
        lease.wallClimbStartedAt = lease.wallClimbStartedAt or clock
        local timeout = tonumber(U().config("navigationActorStateTimeoutMs")) or 12000
        if clock - lease.wallClimbStartedAt < timeout then
            SC.NavTraffic.extendChoke(state, actor, lease.expires)
            lease.lastActiveAt = now
            return "active", "native_animation_climbing"
        end
        wallClimbTimedOut = true
    else
        lease.wallClimbStartedAt = nil
    end
    local pendingGrace = tonumber(U().config("navigationNativePendingMs")) or 6500
    local nativePending = telemetry.pending == true or telemetry.status == "pending"
    if not wallClimbTimedOut and nativePending and leaseAge <= pendingGrace then
        lease.wasPending = true
        lease.expires = math.max(tonumber(lease.expires) or 0, now + pendingGrace - leaseAge)
        SC.NavTraffic.extendChoke(state, actor, lease.expires)
        lease.lastActiveAt = now
        return "active", "native_path_pending"
    elseif not wallClimbTimedOut and lease.wasPending == true then
        -- Ready/moving is a new phase: give native movement its normal no-progress
        -- allowance instead of charging the route-search time against it.
        lease.wasPending = nil
        if lease.deferredGoalSquare ~= nil then
            lease.ultimateGoal = lease.deferredGoalSquare
            lease.ultimateGoalKey = lease.deferredGoalKey
            lease.deferredGoalSquare, lease.deferredGoalKey = nil, nil
        end
        noProgressFor = 0
        lease.positionProgressAt = now
        lease.activeProgressAt = activeNow
        lease.lastWorldX, lease.lastWorldY, lease.lastWorldZ = worldX, worldY, worldZ
        lease.lastGoalDistance = goalDistance
        lease.expires = now + leaseMs
        state.lastProgressAt = now
    end
    local startGrace = tonumber(U().config("navigationNativeStartGraceMs")) or 650
    local stallMs = lease.affordance == "multi_level"
        and (tonumber(U().config("navigationMultiLevelStallMs")) or 3000)
        or (tonumber(U().config("navigationNativeStallMs")) or 1400)
    if telemetry.turningToObstacle == true then
        stallMs = math.max(stallMs,
            tonumber(U().config("navigationNativeTurnGraceMs")) or 900)
    end
    if activeNow ~= nil then
        -- Traffic reservations still take a wall-clock deadline.
        lease.expires = now + leaseMs - noProgressFor
    end
    if not wallClimbTimedOut and now <= lease.expires and noProgressFor <= stallMs
        and (actorState ~= nil or telemetry.active == true) then
        SC.NavTraffic.extendChoke(state, actor, lease.expires)
        lease.lastActiveAt = now
        local status = actorState and "native_animation_" .. tostring(actorState)
            or telemetry.turningToObstacle and "native_turning_to_obstacle"
            or telemetry.pending and "native_path_pending" or "native_path_owned"
        return "active", status
    end
    if not wallClimbTimedOut and leaseAge < startGrace then
        return "active", "native_path_starting"
    end
    -- stopDirect clears the route and often returns the FSM to idle. Preserve
    -- the failing native evidence before cleanup makes the blocker log lie.
    state.lastNativeFailureTelemetry = {
        at = now, status = telemetry.status, active = telemetry.active,
        pathNextIsSet = telemetry.pathNextIsSet, pathNextX = telemetry.pathNextX,
        pathNextY = telemetry.pathNextY,
        summary = tostring(telemetry.status or "unavailable") .. ":"
            .. tostring(telemetry.active) .. "/" .. tostring(telemetry.pending)
            .. ":next=" .. tostring(telemetry.pathNextIsSet) .. ":"
            .. tostring(telemetry.pathNextX) .. "," .. tostring(telemetry.pathNextY)
            .. ":fsm=" .. string.sub(U().objectLabel(select(1, U().call(actor, "getCurrentState"))), 1, 80),
    }
    if wallClimbTimedOut and SC.NativeActions
        and type(SC.NativeActions.cancelStuckClimb) == "function" then
        pcall(SC.NativeActions.cancelStuckClimb, actor)
    end
    if SC.NativeActions and type(SC.NativeActions.stopDirect) == "function" then
        pcall(SC.NativeActions.stopDirect, actor, { preservePosture = true })
    end
    state.nativeLease = nil
    state.nativeLeaseEndReason = wallClimbTimedOut and "native_path_wall_climb_timeout"
        or noProgressFor > stallMs and "native_path_stalled"
        or now > lease.expires and "native_path_timeout" or "native_path_failed"
    local openDoor, openDoorKind = barrierBetween(lease.fromSquare, lease.toSquare)
    if lease.affordance == "door" and openDoorKind == "door"
        and objectOpen(openDoor) then
        local retryKey = edgeKey(lease.fromSquare, lease.toSquare)
        if state.openDoorRetryKey ~= retryKey then
            state.openDoorRetryKey = retryKey
            state.openDoorRetryAttempts = 0
        end
        state.openDoorRetryAttempts = (tonumber(state.openDoorRetryAttempts) or 0) + 1
        local maximum = math.max(1, math.floor(tonumber(U().config(
            "navigationOpenDoorDirectAttempts")) or 2))
        if state.openDoorRetryAttempts > maximum then
            state.openDoorDirectKey, state.openDoorDirectUntil = nil, nil
            state.openDoorRetryKey, state.openDoorRetryAttempts = nil, 0
            -- An open threshold is not a locked/closed-door terminal. Hand the
            -- request back to the route planner so it can choose the other side
            -- of a double door or a slightly different collision-capsule line.
            return "cancelled", "open_door_replan"
        end
        state.openDoorDirectKey = retryKey
        state.openDoorDirectUntil = now
            + (tonumber(U().config("navigationOpenDoorDirectFallbackMs")) or 2000)
        return "cancelled", "open_door_direct_retry"
    end
    return "failed", state.nativeLeaseEndReason
end
Navigation._maintainNativeLeaseForTests = maintainNativeLease
Navigation._nativeLeaseArrivalForTests = nativeLeaseArrival

-- Work and scavenge can pick a new target while the body is halfway up a
-- staircase. Its occupied grid square has already changed floors, but its
-- actual height has not. Keep the engine's current crossing until the body
-- reaches a floor; an orphaned crossing gets a short native route off the
-- slope instead of a planar MoveForward step.
function Navigation._retainStairCrossingForRequest(actor, state, goalSquare,
        movementMode, intent, now)
    local lease = state.nativeLease
    if not Navigation._betweenFloorHeights(actor) then
        -- The native route can already report the upper stair square while
        -- the companion is still on its open tread. A camp scheduler may
        -- request the ground rally point because that square has no floor.
        -- Keep the active stair route until the actor clears the landing.
        if lease and lease.affordance == "multi_level"
            and lease.workCampOnly == true
            and SC.BaseLife and type(SC.BaseLife.admitsStairTransit) == "function"
            and type(SC.BaseLife.isInside) == "function"
            and not SC.BaseLife.isInside(actor)
            and (SC.BaseLife.admitsStairTransit(U().squareOf(actor), lease)
                or Navigation._campStairLanding(actor, lease)) then
            local phase, reason = maintainNativeLease(actor, state,
                lease.ultimateGoal, now)
            if phase == "active" then
                return true, reason or "native_camp_stair_crossing"
            end
        end
        if lease and lease.affordance == "stair_recovery" then
            if SC.NativeActions and type(SC.NativeActions.stopDirect) == "function" then
                pcall(SC.NativeActions.stopDirect, actor, { preservePosture = true })
            end
            state.nativeLease = nil
            state.path, state.pathSearch, state.pathGoalSquare = nil, nil, nil
            state.pathIndex, state.nextRepathAt = 1, 0
            state.lastProgressAt = now
        end
        return nil
    end
    -- A returning squad member can keep a stair-recovery lease aimed at an
    -- obsolete formation tile on the tread. The expedition supplies one
    -- verified exit for the whole crossing; use that stable target for the
    -- next native retry instead of recreating the old lease forever.
    local rejoinGoal = lease and lease.affordance == "stair_recovery"
        and type(intent) == "table" and intent.formationMode == "stair_rejoin"
    local crossingGoal = rejoinGoal and goalSquare
        or lease and lease.ultimateGoal or goalSquare
    if lease then
        local phase, reason = maintainNativeLease(actor, state, crossingGoal, now)
        if phase == "active" then return true, reason or "native_stair_crossing" end
    end
    local sourceSquare = U().squareOf(actor)
    if not sourceSquare or not crossingGoal then
        return false, "stair_recovery_square_unavailable"
    end
    local recoveryIntent = type(intent) == "table" and U().copyShallow(intent) or {}
    recoveryIntent.action = "stair_recovery"
    recoveryIntent.targetSquare = crossingGoal
    recoveryIntent.nextSquare = crossingGoal
    recoveryIntent.enginePath = true
    recoveryIntent.multiLevelPath = true
    recoveryIntent.nativeAffordance = "stair_recovery"
    recoveryIntent.weaponReady = false
    local moved, reason = U().move(actor, movementMode or "walk", recoveryIntent)
    if not moved then return false, reason or "stair_recovery_path_rejected" end
    state.path, state.pathSearch, state.pathGoalSquare = nil, nil, nil
    state.pathIndex = 1
    state.lastAttemptFrom, state.lastAttemptTo = sourceSquare, crossingGoal
    beginNativeLease(state, { crossingGoal }, sourceSquare, crossingGoal,
        crossingGoal, now, "stair_recovery", false, false,
        "stair_recovery", actor, recoveryIntent)
    return true, "native_stair_recovery"
end

local function classifyMovementBlocker(actor, fromSquare, toSquare, movementReason)
    local utility = U()
    local actorState, stateObject = utility.movementStateBlocker(actor)
    if actorState then
        return { type = "actor_state", object = stateObject, actorState = actorState,
            square = fromSquare, dynamic = true }
    end
    -- The selected route edge is durable evidence; collision flags may survive
    -- one or more frames after brushing a parked car beside a gate or fence. Give
    -- the actual portal precedence so recovery does not repeatedly relabel the
    -- same fence edge as a vehicle and blacklist the wrong tile.
    local barrier, barrierKind = barrierBetween(fromSquare, toSquare)
    if barrierKind == "open" and (squareHasSlope(fromSquare) or squareHasSlope(toSquare)) then
        barrierKind = "slope"
    end
    if barrierKind == "door" and not objectOpen(barrier) then
        return { type = "door", object = barrier, square = toSquare or fromSquare }
    end
    if barrierKind == "fence" or barrierKind == "stairs"
        or barrierKind == "slope" then
        return { type = barrierKind, object = barrier, square = toSquare or fromSquare }
    end
    if (barrierKind == "open" or barrierKind == "diagonal")
        and Navigation._vehicleEdgeBlocked(actor, fromSquare, toSquare) then
        return { type = "vehicle_clearance", square = toSquare,
            evidenceClass = "dynamic", confidence = "high" }
    end
    local collided, ok = utility.call(actor, "isCollidedWithVehicle")
    -- Despite its name, Build 42 sets this flag for ANY PolygonalMap2
    -- position correction, including walls and door geometry. A vehicle
    -- classification requires an actual overlapping vehicle object.
    local polygonCollision = ok and collided == true
    if polygonCollision then
        local vehicle = squareVehicle(toSquare) or squareVehicle(fromSquare)
        if vehicle then
            return { type = "vehicle", object = vehicle, square = toSquare or fromSquare }
        end
    end
    collided, ok = utility.call(actor, "isCollidedWithDoor")
    if ok and collided == true then
        local object = select(1, utility.call(actor, "getCollidedObject"))
        local collidedDoor = object or barrier
        if objectOpen(collidedDoor) then
            return { type = "open_door_threshold", object = collidedDoor,
                square = toSquare or fromSquare, evidenceClass = "unknown",
                confidence = "low", passageOnly = true }
        end
        return { type = "door", object = collidedDoor, square = toSquare or fromSquare }
    end
    local object, objectOk = utility.call(actor, "getCollidedObject")
    if objectOk and object ~= nil then
        if barrierKind == "door" and object == barrier and objectOpen(object) then
            return { type = "open_door_threshold", object = object, square = toSquare,
                evidenceClass = "unknown", confidence = "low", passageOnly = true }
        end
        local moved, movedOk = utility.call(object, "isMovedThumpable")
        local blockAll, blockOk = utility.call(object, "isBlockAllTheSquare")
        if (movedOk and moved == true) or (blockOk and blockAll == true)
            or utility.instanceOf(object, "IsoThumpable") then
            return { type = moved == true and "moved_object" or "thumpable",
                object = object, square = toSquare or utility.squareOf(object) or fromSquare }
        end
        if utility.instanceOf(object, "IsoTree") then
            return { type = "vegetation", object = object, square = utility.squareOf(object) or toSquare }
        end
        return { type = "world_object", object = object, square = toSquare or fromSquare }
    end
    -- Collision flags are transient.  If the failed edge itself is a known door,
    -- retain that stronger topology evidence instead of publishing `unknown` and
    -- applying generic recovery to a doorway problem.
    local static, staticKind = utility.squareStaticBlocker(toSquare)
    if static then return { type = staticKind, object = static, square = toSquare } end
    local thumpable, thumpableKind = edgeThumpableBlocker(fromSquare, toSquare, actor)
    if thumpable then return { type = thumpableKind, object = thumpable, square = toSquare } end
    local moving, movingKind = utility.movingBlocker(toSquare, actor, { swept = true })
    if moving then return { type = movingKind, object = moving, square = toSquare, dynamic = true } end
    if barrierKind == "door" then
        return { type = objectOpen(barrier) and "open_door_threshold" or "door",
            object = barrier, square = toSquare or fromSquare,
            evidenceClass = "unknown", confidence = "low", passageOnly = true }
    end
    if polygonCollision then
        local wedged, wedgedLabel = U().squareOccupyingObject(fromSquare)
        if wedged == nil then wedged, wedgedLabel = U().squareOccupyingObject(toSquare) end
        if wedged ~= nil then
            return { type = "furniture", square = toSquare or fromSquare,
                object = wedged, objectLabel = wedgedLabel,
                evidenceClass = "dynamic", confidence = "medium" }
        end
        return { type = "continuous_geometry", square = toSquare or fromSquare,
            evidenceClass = "unknown", confidence = "low" }
    end
    if squareHasStairs(fromSquare) or squareHasStairs(toSquare)
        or squareHasSlope(fromSquare) or squareHasSlope(toSquare) then
        return { type = "stairs_or_slope", square = toSquare }
    end
    if squareHasTree(toSquare) or squareNearTree(toSquare)
        or squareHasTree(fromSquare) or squareNearTree(fromSquare) then
        return { type = "vegetation", square = toSquare or fromSquare,
            nearTree = true }
    end
    -- A forest is bushes and hedges as well as trunks, and only trunks were
    -- ever considered here: the 21 September playtest classified 7 of 171
    -- blockers as vegetation across a session spent in woodland, and pushing
    -- through undergrowth came back as an unknown obstacle instead.
    if squareHasBush(toSquare) or squareHasBush(fromSquare) then
        return { type = "vegetation", square = toSquare or fromSquare,
            bush = true }
    end
    local reason = string.lower(tostring(movementReason or ""))
    if string.find(reason, "continuous_collision", 1, true) then
        return { type = "continuous_geometry", square = toSquare }
    end
    -- The engine failing to produce a route says nothing about this edge: there
    -- is no obstacle on it to find. Reporting that as an unknown obstacle sent
    -- generic obstacle recovery at a routing problem and, worse, blacklisted a
    -- perfectly good edge for it. `passageOnly` keeps the edge's record clean;
    -- the route, lease and goal fields on the blocker say what actually failed.
    if string.find(reason, "native_path", 1, true) then
        return { type = "native_route", square = toSquare or fromSquare,
            evidenceClass = "route", confidence = "high", passageOnly = true }
    end
    collided, ok = utility.call(actor, "isCollidedThisFrame")
    if ok and collided == true then return { type = "world_collision", square = toSquare } end
    return { type = "unknown", square = toSquare or fromSquare }
end
Navigation._classifyMovementBlockerForTests = classifyMovementBlocker

local function addBlockerEvidence(blocker)
    blocker = type(blocker) == "table" and blocker or { type = "unknown" }
    if blocker.evidenceClass then return blocker end
    local kind = blocker.type or "unknown"
    local blockAllValue, blockAllOk = nil, false
    if blocker.object then
        blockAllValue, blockAllOk = U().call(blocker.object, "isBlockAllTheSquare")
    end
    local blockAll = blockAllOk and blockAllValue == true
    if kind == "actor_state" then
        blocker.evidenceClass, blocker.confidence = "actor_state", "high"
    elseif string.find(kind, "_crowd", 1, true) then
        blocker.evidenceClass, blocker.confidence = "dynamic", "high"
    elseif kind == "vehicle" or kind == "moved_object" or kind == "pushable_object"
        or kind == "player" or kind == "companion" or kind == "zombie" then
        blocker.evidenceClass, blocker.confidence = "dynamic_square", "high"
    elseif kind == "full_square_thumpable" or kind == "full_square_object"
        or (kind == "thumpable" and blockAll) then
        blocker.evidenceClass, blocker.confidence = "static_square", "high"
    elseif kind == "door" or kind == "window" or kind == "window_frame"
        or kind == "fence" or kind == "stairs" or kind == "slope"
        or kind == "stairs_or_slope" or kind == "thumpable"
        or kind == "vegetation" then
        blocker.evidenceClass, blocker.confidence = "static_edge", "high"
    elseif kind == "safehouse" or kind == "policy" then
        blocker.evidenceClass, blocker.confidence = "policy", "high"
    else
        blocker.evidenceClass, blocker.confidence = "unknown", "low"
    end
    return blocker
end

-- Build 42.20.4 scores a climb from the actor, not from the edge:
-- ClimbOverWallState.setParams rolls against getClimbingFailChanceFloat and the
-- heavy-load moodle (see docs/navigation-climb-capabilities.md). An actor that
-- cannot clear this fence cannot clear the one beside it either, so the short
-- per-edge blacklist on its own lets a companion walk the length of a fence
-- retrying until something else interrupts it. Escalate the hold once the
-- failures repeat, which is what makes the route search give up on the whole
-- line and go around instead.
local function exhaustedTraversalDuration(state, reason, now)
    if type(reason) ~= "string"
        or string.sub(reason, 1, 25) ~= "traversal_exited_without_" then
        state.traversalFailures = 0
        return nil
    end
    local window = U().config("navigationTraversalRetryWindowMs") or 30000
    local within = now - (tonumber(state.traversalFailureAt) or 0) <= window
    local count = (within and (tonumber(state.traversalFailures) or 0) or 0) + 1
    state.traversalFailures, state.traversalFailureAt = count, now
    if count < (U().config("navigationTraversalRetryLimit") or 3) then return nil end
    return U().config("navigationExhaustedTraversalEdgeMs") or 120000
end

local function rememberFailure(actor, state, fromSquare, toSquare, reason, now, recovery)
    state.lastMovementReason = reason
    state.lastAttemptFrom, state.lastAttemptTo = fromSquare, toSquare
    if reason == "tall_fence_exhausted" or reason == "tall_fence_retry_wait" then
        -- Actor recovery is independent of the map and of other workers.
        -- Discard this actor's route without poisoning shared route memory.
        clearMovementTransients(actor, state)
        state.path, state.pathIndex, state.nextRepathAt, state.activeWorkRoute = nil, 1, 0, nil
        U().stop(actor)
        return { type = "actor_state", actorState = reason }
    end
    local blocker = addBlockerEvidence(
        classifyMovementBlocker(actor, fromSquare, toSquare, reason))
    local object, kind = barrierBetween(fromSquare, toSquare)
    if blocker.passageOnly ~= true then
        rememberRouteEdge(state, fromSquare, toSquare, false,
            blocker.type or kind, blocker.object or object, now)
    end
    if blocker.confidence == "low" then
        local remembered = state.routeMemory and state.routeMemory[edgeKey(fromSquare, toSquare)]
        if remembered then remembered.expires = now + blockerDuration("unknown") end
    end
    local exhausted = exhaustedTraversalDuration(state, reason, now)
    if blocker.type ~= "actor_state" and blocker.passageOnly ~= true
        and fromSquare and toSquare then
        blacklistEdge(state, fromSquare, toSquare, blocker.type, blocker.object, now,
            blocker.evidenceClass, blocker.confidence, exhausted)
    end
    if squareEvidenceClasses[blocker.evidenceClass] and adjacentStep(fromSquare, toSquare) then
        -- A collision capsule can fail on an otherwise topologically open tile
        -- beside a vehicle or moveable. Blocking only the directed edge lets A*
        -- choose the same bad tile from another side on its next search.
        blacklistSquare(state, blocker.square or toSquare, blocker.type,
            blocker.object, now, blocker.evidenceClass, blocker.confidence)
    end
    recordBlocker(actor, state, blocker.type, blocker.object, blocker.square,
        blocker.actorState, recovery or "edge_blacklisted", now,
        blocker.evidenceClass, blocker.confidence)
    if state.activeWorkRoute then
        SC.WorkRoutes.invalidate(state.activeWorkRoute, now,
            reason or blocker.type or "movement_failed")
        state.activeWorkRoute = nil
    end
    state.path = nil
    state.pathGoalSquare = nil
    state.pathSearch = nil
    state.pathSearchHolding = nil
    state.pathIndex = 1
    state.nextRepathAt = 0
    return blocker
end
Navigation._rememberFailureForTests = rememberFailure

local function topologySignatureAt(actor, centre)
    local utility = U()
    local x, y, z = utility.position(centre)
    if x == nil then return "unloaded" end
    local parts = {}
    local offsets = { { 0, 0 }, { -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 } }
    for _, offset in ipairs(offsets) do
        local square = utility.gridSquare(x + offset[1], y + offset[2], z)
        if not square then
            parts[#parts + 1] = tostring(offset[1]) .. "," .. tostring(offset[2]) .. "=missing"
        else
            local static, staticKind = utility.squareStaticBlocker(square)
            local edgeObject, edgeKind
            if offset[1] == 0 and offset[2] == 0 then
                edgeKind = "centre"
            else
                edgeObject, edgeKind = barrierBetween(centre, square)
            end
            local affordance = ""
            if edgeObject ~= nil then
                affordance = ":open=" .. tostring(objectOpen(edgeObject))
                    .. ":locked=" .. tostring(objectLocked(edgeObject))
                    .. ":barricaded=" .. tostring(objectBarricaded(edgeObject))
            end
            parts[#parts + 1] = tostring(offset[1]) .. "," .. tostring(offset[2])
                .. "=" .. tostring(edgeKind or "open") .. affordance
                .. ":static=" .. tostring(staticKind or (static and "blocked" or "none"))
                .. ":safehouse=" .. tostring(utility.safehouseBlocker(square, actor) == true)
        end
    end
    return table.concat(parts, "|")
end

local function topologySignature(actor, sourceSquare, goalSquare)
    return tostring(squareKey(sourceSquare)) .. "{" .. topologySignatureAt(actor, sourceSquare)
        .. "}>" .. tostring(squareKey(goalSquare)) .. "{"
        .. topologySignatureAt(actor, goalSquare) .. "}"
end

local function routeTargetSignature(goalSquare, intent)
    intent = type(intent) == "table" and intent or {}
    local moving = intent.movingTarget == true or intent.followRecovery == true
        or intent.player ~= nil or intent.action == "follow_formation"
        or intent.action == "regroup"
    local semanticTarget = intent.container or intent.object or intent.vehicle
        or intent.player or intent.item or "none"
    local explicit = intent.targetSignature or intent.capabilitySignature
        or intent.commandSerial or "none"
    return tostring(intent.action or "move") .. "|"
        .. (moving and "moving" or tostring(squareKey(goalSquare))) .. "|"
        .. tostring(semanticTarget) .. "|" .. tostring(intent.item or "none")
        .. "|" .. tostring(explicit) .. "|token=" .. tostring(tokenSerial(intent) or "none")
        .. (intent.draggingBody == true and "|dragging_body" or "")
        .. ((intent.action == "follow_formation" or intent.action == "regroup")
            and "|formation=" .. tostring(intent.formationMode or "none") or "")
end

local function clearTerminalEpisode(actor, state, reason, now)
    if state.terminalGoalKey ~= nil then
        recordMovement(actor, "terminal_cleared", {
            status = reason or "changed", targetSquare = state.goalSquare,
            blocker = state.terminalBlockerType,
        })
    end
    state.terminalGoalKey = nil
    state.terminalReason = nil
    state.terminalAt = nil
    state.terminalRetryAt = nil
    state.terminalTargetSignature = nil
    state.terminalTopologySignature = nil
    state.terminalActorSquareKey = nil
    state.terminalBlockerType = nil
    state.terminalAttempt = nil
    state.stuckAttempts = 0
    clearRecoveryAnchor(state)
    state.actorStateRecoveryAttempts = 0
    state.lastProgressAt = now or U().nowMs()
end

local function beginTerminalEpisode(actor, state, sourceSquare, goalSquare, intent,
        blocker, now)
    local blockerType = blocker and blocker.type or "unknown"
    state.terminalGoalKey = squareKey(goalSquare)
    state.terminalReason = "recovery_exhausted:" .. tostring(blockerType)
    state.terminalAt = now
    state.terminalRetryAt = now + (U().config("navigationTerminalRetryMs") or 8000)
    state.terminalTargetSignature = routeTargetSignature(goalSquare, intent)
    state.terminalTopologySignature = topologySignature(actor, sourceSquare, goalSquare)
    state.terminalActorSquareKey = squareKey(sourceSquare)
    state.terminalBlockerType = blockerType
    state.terminalAttempt = state.stuckAttempts
    recordBlocker(actor, state, blockerType, blocker and blocker.object,
        blocker and blocker.square or goalSquare, blocker and blocker.actorState,
        "recovery_exhausted", now)
    recordMovement(actor, "terminal_failure", {
        blocker = blockerType, recovery = "exhausted",
        targetSquare = goalSquare, status = state.terminalReason,
        detail = "attempt=" .. tostring(state.stuckAttempts),
    })
    local service, token = supervisedToken(intent)
    if service and token then
        if type(service.transition) == "function" then
            service.transition(token, "recovering", {
                blocker = blockerType, attempt = state.stuckAttempts,
            })
        end
        if type(service.progress) == "function" then
            service.progress(token, "recovery_exhausted:" .. tostring(state.stuckAttempts), {
                blocker = blockerType,
            })
        end
    end
    return state.terminalReason
end

local function terminalEpisodeActive(actor, state, sourceSquare, goalSquare, intent, now)
    if state.terminalGoalKey ~= squareKey(goalSquare) then return false end
    local reason
    if state.terminalTargetSignature ~= routeTargetSignature(goalSquare, intent) then
        reason = "target_changed"
    elseif state.terminalActorSquareKey ~= squareKey(sourceSquare) then
        reason = "actor_repositioned"
    elseif state.terminalTopologySignature ~= topologySignature(actor, sourceSquare, goalSquare) then
        reason = "topology_changed"
    elseif now >= (state.terminalRetryAt or math.huge) then
        reason = "retry_due"
    end
    if reason then
        clearTerminalEpisode(actor, state, reason, now)
        return false
    end
    return true, state.terminalReason or "recovery_exhausted:unknown"
end

local function hasRecentDirectMotion(state, now)
    local age = now - (tonumber(state.lastDirectMotionCommandAt) or -math.huge)
    return age >= 0 and age <= 750
end

function Navigation._noteDirectMotionCommand(state, now, accepted, reason)
    if accepted ~= true or reason == "turning_for_movement" or reason == "already_at_target"
        or type(reason) == "string" and string.find(reason, "activity_continues:", 1, true) == 1 then
        clearDirectMotion(state)
        return
    end
    -- A provider may acknowledge unleased steering as path_started or
    -- path_continues. Keep that evidence, but start over after an input gap.
    if not hasRecentDirectMotion(state, now) then clearDirectMotion(state) end
    state.lastDirectMotionCommandAt = now
end

-- Accepted steering can keep a collision capsule shuffling in one spot.
-- Measure net translation only while direct commands are being renewed.
local function directRouteNoNetMotion(actor, state, now, delayMs)
    if state.path == nil or not hasRecentDirectMotion(state, now) then
        clearDirectMotion(state)
        return false
    end
    local x, y, z = U().position(actor)
    if x == nil or y == nil then return false end
    local anchorX, anchorY, anchorZ = state.directMotionAnchorX,
        state.directMotionAnchorY, state.directMotionAnchorZ
    if anchorX == nil or anchorY == nil then
        state.directMotionAnchorX, state.directMotionAnchorY = x, y
        state.directMotionAnchorZ, state.directMotionAnchorAt = z, state.lastDirectMotionCommandAt
        return false
    end
    local dx, dy = x - anchorX, y - anchorY
    if dx * dx + dy * dy >= 0.36
        or math.abs((z or 0) - (anchorZ or 0)) >= 1 then
        state.directMotionAnchorX, state.directMotionAnchorY = x, y
        state.directMotionAnchorZ, state.directMotionAnchorAt = z, now
        return false
    end
    return now - (tonumber(state.directMotionAnchorAt) or now) >= delayMs
end
Navigation._directRouteNoNetMotionForTests = directRouteNoNetMotion

-- A whole-goal native fallback can leave lastAttemptTo many tiles away. A
-- physical stall belongs to the first local step, which the next route search
-- can actually avoid. The same rule handles a failed one-tile recovery move.
function Navigation.stalledLocalStep(fromSquare, attemptedTo, goalSquare)
    local utility = U()
    if fromSquare == nil then return nil end
    local target = attemptedTo
    if target == nil or sameSquare(fromSquare, target) then target = goalSquare end
    if target == nil or sameSquare(fromSquare, target) then return nil end
    if adjacentStep(fromSquare, target) then return target end
    local fx, fy, fz = utility.position(fromSquare)
    local tx, ty = utility.position(target)
    if fx == nil or tx == nil then return nil end
    local stepX = tx > fx and 1 or (tx < fx and -1 or 0)
    local stepY = ty > fy and 1 or (ty < fy and -1 or 0)
    return utility.gridSquare(fx + stepX, fy + stepY, fz)
end

function Navigation._directStallNeedsNativeEdgeForTests(state, goalSquare, now,
        fromSquare, toSquare)
    return state.directStallNativeGoalKey == squareKey(goalSquare)
        and now <= (tonumber(state.directStallNativeUntil) or 0)
        and (state.directStallNativeEdgeKey == nil or fromSquare == nil
            or toSquare == nil
            or state.directStallNativeEdgeKey == edgeKey(fromSquare, toSquare))
end

local function recoverFromStuck(actor, state, goalSquare, movementMode, intent, now)
    local utility = U()
    local actorSquare = utility.squareOf(actor)
    local actorState = utility.movementStateBlocker(actor)
    if actorState then
        if state.actorStateName ~= actorState then
            state.actorStateName = actorState
            state.actorStateSince = now
            state.nextActorStateDiagnosticAt = 0
            state.nextActorStateRecoveryAt = 0
            state.actorStateRecoveryAttempts = 0
        end
        local elapsed = now - (state.actorStateSince or now)
        local grace = utility.config("navigationActorStateGraceMs") or 900
        local timeout = math.max(grace,
            utility.config("navigationActorStateTimeoutMs") or 12000)
        local recovery = "waiting_for_native_animation"
        local activelyRecovered = false
        -- A native locomotion state that outlives its edge otherwise loops
        -- waiting_for_native_animation -> actor_state_timeout forever:
        -- CollideWithWallState survives after its failed edge was discarded, and a
        -- non-local companion teleported mid-climb never finishes the climb, so
        -- isClimbing() stays true and it stands frozen at the obstacle (seen in
        -- playtests as a companion stuck for minutes after teleporting to follow).
        -- Cancel the stale movement owner and force a repath. Wall collisions clear
        -- quickly (short grace); a genuine fence/wall climb is longer, so only
        -- intervene for "climbing" after the full timeout, and blacklist the
        -- unfinished climb edge (temporary) so the repath routes around it instead
        -- of re-queuing the same stuck climb.
        local stuckThreshold = actorState == "climbing" and timeout or grace
        if (actorState == "wall_collision_state" or actorState == "bumped_state"
                or actorState == "climbing")
            and elapsed >= stuckThreshold
            and now >= (state.nextActorStateRecoveryAt or 0) then
            local cancelled = false
            if actorState == "climbing" then
                state.actorStateRecoveryAttempts =
                    (state.actorStateRecoveryAttempts or 0) + 1
                if SC.NativeActions
                    and type(SC.NativeActions.cancelStuckClimb) == "function" then
                    local ok, result = pcall(SC.NativeActions.cancelStuckClimb, actor)
                    cancelled = ok and result == true
                end
            else
                if SC.NativeActions and type(SC.NativeActions.stopDirect) == "function" then
                    local ok, result = pcall(SC.NativeActions.stopDirect, actor,
                        { preservePosture = true })
                    cancelled = ok and result == true
                else
                    cancelled = utility.stop(actor) == true
                end
            end
            state.nextActorStateRecoveryAt = now + grace
            if cancelled then
                if actorState == "climbing" and actorSquare and state.lastAttemptTo then
                    blacklistEdge(state, actorSquare, state.lastAttemptTo,
                        "actor_state", nil, now, "static_edge", "medium")
                end
                state.path = nil
                state.pathGoalSquare = nil
                state.pathSearch = nil
                state.pathIndex = 1
                state.nextRepathAt = 0
                state.lastProgressAt = now
                if actorState == "bumped_state" and actorSquare then
                    local waypoint = SC.Navigation._selectRecoveryWaypointForRequest(
                        actor, state, actorSquare, goalSquare, intent, now)
                    state.recoveryWaypointReason = waypoint and "bumped_state" or nil
                end
                activelyRecovered = true
                if actorState == "climbing" then
                    recovery = "cancelled_stuck_climb"
                elseif actorState == "bumped_state" then
                    recovery = "cancelled_stale_bump"
                else
                    recovery = "cancelled_stale_wall_collision"
                end
                recordBlocker(actor, state, "actor_state", nil, actorSquare,
                    actorState, recovery, now)
                state.nextActorStateDiagnosticAt = now + 2000
            elseif actorState == "climbing" then
                recovery = "stuck_climb_cancel_rejected"
                local maximum = math.max(1,
                    tonumber(utility.config("navigationRecoveryAttempts")) or 3)
                if state.actorStateRecoveryAttempts >= maximum then
                    state.stuckAttempts = maximum + 1
                    return true, false, beginTerminalEpisode(actor, state, actorSquare,
                        goalSquare, intent, {
                            type = "actor_state", square = actorSquare,
                            actorState = actorState,
                        }, now)
                end
            end
        elseif elapsed >= timeout then
            recovery = "actor_state_timeout"
        end
        if now >= (state.nextActorStateDiagnosticAt or 0) then
            recordBlocker(actor, state, "actor_state", nil, actorSquare,
                actorState, recovery, now)
            state.nextActorStateDiagnosticAt = now + 2000
        end
        if elapsed >= timeout and not activelyRecovered then
            return true, false, "actor_state_timeout:" .. tostring(actorState)
        end
        if activelyRecovered then return true, true, recovery end
        return true, true, "waiting_" .. tostring(actorState)
    end
    if state.actorStateName ~= nil then
        state.actorStateName = nil
        state.actorStateSince = nil
        state.nextActorStateRecoveryAt = nil
        state.nextActorStateDiagnosticAt = nil
        state.actorStateRecoveryAttempts = nil
        -- Clearing a native animation is genuine progress. Without this reset,
        -- the generic stuck timer can immediately fire in the same update.
        state.lastProgressAt = now
    end
    if state.pathSearch ~= nil then
        local searchAge, stalledFor = Navigation._routeTimeoutAges(state.pathSearch, now)
        local searchLease, hardLimit = pathSearchBounds(state.pathSearch)
        if searchAge >= 0 and stalledFor >= 0 and stalledFor <= searchLease
            and searchAge <= hardLimit then
            -- holdForPathSearch intentionally makes the actor idle. Planning is
            -- still live work, not evidence for collision recovery.
            return false, nil, nil
        end
        state.lastMovementReason = searchAge > hardLimit and "path_search_timeout:hard_limit"
            or "path_search_stalled:"
                .. tostring(state.pathSearchYieldReason or "unknown")
        -- An overdue or starved search is an exhausted budget, not a collision.
        -- The planner closes it and hands the route to the engine pathfinder.
        -- Treating it as stuck here cleared the search and started the same
        -- one again, so a companion far behind could stand still for minutes.
        return false, nil, nil
    end
    -- A stalled native threshold path deliberately falls back to a validated
    -- direct crossing for a short window. Do not let the generic stuck timer
    -- erase that fallback in the same request (or before it can move a capsule
    -- through the threshold).
    if state.openDoorDirectKey ~= nil
        and now <= (tonumber(state.openDoorDirectUntil) or 0) then
        return false, nil, nil
    end
    -- A pivot or a completed visual's claim window delays the movement input.
    -- A late next tick must get to dispatch the step before testing for a stall.
    if state.lastMovementReason == "turning_for_movement"
        or SC.Navigation._waitingForVisualResult(state.lastMovementReason) then
        clearDirectMotion(state)
        state.lastMovementReason = nil
        state.lastProgressAt = now
        return false, nil, nil
    end
    local attemptedFrom = state.lastAttemptFrom or actorSquare
    local attemptedTo = state.lastAttemptTo or goalSquare
    local nearbyDoor = nearbyOpenedDoor(state, actor, attemptedFrom, attemptedTo)
    local treeAwayX, treeAwayY = treeEscapeDirection(actorSquare, actor, goalSquare)
    local preview = classifyMovementBlocker(actor, state.lastAttemptFrom or actorSquare,
        state.lastAttemptTo or goalSquare, state.lastMovementReason)
    local telemetry = pathTelemetry(actor)
    local stuckDelay = utility.config("navigationStuckMs") or 2200
    if nearbyDoor or treeAwayX ~= nil or preview.type == "vehicle"
        or preview.type == "thumpable" or preview.type == "moved_object" then
        stuckDelay = math.min(stuckDelay,
            utility.config("navigationObstacleStuckMs") or 900)
    end
    if preview.dynamic == true then stuckDelay = math.min(stuckDelay, 750) end
    if preview.type == "stairs_or_slope" or telemetry.turningToObstacle == true
        or telemetry.pending == true then
        stuckDelay = math.max(stuckDelay,
            utility.config("navigationNativeTurnGraceMs") or 3200)
    end
    if directRouteNoNetMotion(actor, state, now,
            math.max(5000, stuckDelay * 2)) then
        state.nativeRecoveryDue = true
        state.lastMovementReason = "direct_route_no_net_motion"
        local localStep = Navigation.stalledLocalStep(actorSquare, attemptedTo, goalSquare)
        if localStep then
            attemptedFrom, attemptedTo = actorSquare, localStep
            state.lastAttemptFrom, state.lastAttemptTo = actorSquare, localStep
            preview = classifyMovementBlocker(actor, actorSquare, localStep,
                state.lastMovementReason)
            if preview.passageOnly ~= true and preview.dynamic ~= true then
                local stalledEdge = edgeKey(actorSquare, localStep)
                state.directStallNativeTriedEdges = state.directStallNativeTriedEdges or {}
                for rememberedEdge, attemptedAt in pairs(state.directStallNativeTriedEdges) do
                    if now - attemptedAt >= 120000 then
                        state.directStallNativeTriedEdges[rememberedEdge] = nil
                    end
                end
                local lastNativeTry = state.directStallNativeTriedEdges[stalledEdge]
                if lastNativeTry == nil or now - lastNativeTry >= 120000 then
                    -- A clear grid edge can still stop MoveForward at a floor
                    -- boundary. Give the engine one chance to steer the actor's
                    -- actual collision capsule across before excluding it.
                    state.directStallNativeTriedEdges[stalledEdge] = now
                    state.directStallNativeGoalKey = squareKey(goalSquare)
                    state.directStallNativeUntil = now + 90000
                    state.directStallNativeEdgeKey = stalledEdge
                else
                    -- A second stall on this edge is physical evidence even
                    -- after the native attempt. Retain it for a real detour.
                    blacklistEdge(state, actorSquare, localStep, preview.type,
                        preview.object, now, preview.evidenceClass,
                        preview.confidence, 120000)
                    state.verifiedPathAttemptKey = nil
                    state.directStallNativeEdgeKey = nil
                    state.directStallNativeGoalKey = nil
                end
            else
                -- A moving blocker or a door threshold can clear without a
                -- detour. Let the engine take the validated next edge.
                state.directStallNativeGoalKey = squareKey(goalSquare)
                state.directStallNativeUntil = now + 10000
            end
        else
            state.directStallNativeGoalKey = squareKey(goalSquare)
            state.directStallNativeUntil = now + 10000
        end
    end
    -- Give a known moving body a dispatch at the traffic deadlock deadline.
    -- Generic recovery runs earlier in this function than the crowd detour;
    -- clearing yieldSince here otherwise restarts the same wait indefinitely.
    -- The next request need not land within one frame of the deadline.
    if state.yieldBlocker and state.yieldSince and (state.yieldSquare or state.lastAttemptTo)
        and utility.sameSquare(state.yieldBlocker, state.yieldSquare or state.lastAttemptTo) then
        return false, nil, nil
    end
    if state.nativeRecoveryDue ~= true
        and now - (state.lastProgressAt or now) < stuckDelay then
        return false, nil, nil
    end
    state.nativeRecoveryDue = nil
    anchorRecovery(actor, state)
    state.stuckAttempts = (state.stuckAttempts or 0) + 1
    state.lastProgressAt = now
    clearMovementTransients(actor, state)
    state.path = nil
    state.pathGoalSquare = nil
    state.pathIndex = 1
    state.nextRepathAt = 0
    local maximum = utility.config("navigationRecoveryAttempts") or 3
    if state.stuckAttempts > maximum then
        state.recoveryWaypoint = nil
        state.recoveryWaypointExpires = nil
        state.recoveryWaypointReason = nil
        local terminalGoal = type(intent) == "table" and intent.requestedGoalSquare
            or goalSquare
        state.goalSquare = terminalGoal
        state.routeTargetSignature = routeTargetSignature(terminalGoal, intent)
        return true, false, beginTerminalEpisode(actor, state, actorSquare,
            terminalGoal, intent, preview, now)
    end
    local failedFrom = attemptedFrom
    local failedTo = attemptedTo
    local blocker = addBlockerEvidence(
        classifyMovementBlocker(actor, failedFrom, failedTo, state.lastMovementReason))
    local service, token = supervisedToken(intent)
    if service and token then
        if type(service.transition) == "function" then
            service.transition(token, "recovering", {
                blocker = blocker.type, attempt = state.stuckAttempts,
            })
        end
        if type(service.progress) == "function" then
            service.progress(token, "recovery:" .. tostring(state.stuckAttempts)
                .. ":" .. tostring(blocker.type), {
                    blocker = blocker.type, attempt = state.stuckAttempts,
                })
        end
    end
    local pendingNativeStallEdge = state.directStallNativeEdgeKey
        == edgeKey(failedFrom, failedTo)
        and now <= (tonumber(state.directStallNativeUntil) or 0)
    if blocker.type ~= "actor_state" and blocker.passageOnly ~= true
        and not pendingNativeStallEdge then
        blacklistEdge(state, failedFrom, failedTo, blocker.type, blocker.object, now,
            blocker.evidenceClass, blocker.confidence)
    end
    if state.stuckAttempts <= 1 then
        if nearbyDoor then
            state.recoveryDoorHoldUntil = now + stuckDelay
                + (utility.config("doorCloseDelayMs") or 700)
        end
        recordBlocker(actor, state, blocker.type, blocker.object, blocker.square,
            blocker.actorState, "stop_and_replan", now,
            nil, nil, failedFrom, failedTo)
        if not utility.stop(actor) then return true, false, "recovery_stop_rejected" end
        return true, true, "recovering_stop"
    end
    local x, y, z = utility.position(actorSquare)
    if x == nil then return true, false, "recovery_square_unavailable" end

    if nearbyDoor then
        state.recoveryDoorHoldUntil = now + stuckDelay
            + (utility.config("doorCloseDelayMs") or 700)
    end

    local forwardX, forwardY
    if treeAwayX ~= nil then
        forwardX, forwardY = treeAwayX, treeAwayY
    elseif nearbyDoor then
        local _, _, doorX, doorY = V().doorGeometry(nearbyDoor, actor)
        forwardX, forwardY = doorX, doorY
    else
        local gx, gy = utility.position(goalSquare)
        local dx, dy = (gx or x) - x, (gy or y) - y
        if math.abs(dx) >= math.abs(dy) then
            forwardX, forwardY = dx >= 0 and 1 or -1, 0
        else
            forwardX, forwardY = 0, dy >= 0 and 1 or -1
        end
    end
    local offsets
    if treeAwayX ~= nil then
        offsets = {
            { forwardX, forwardY }, { -forwardY, forwardX },
            { forwardY, -forwardX }, { -forwardX, -forwardY },
        }
    else
        offsets = {
            { -forwardY, forwardX }, { forwardY, -forwardX },
            { -forwardX, -forwardY }, { forwardX, forwardY },
        }
    end
    if treeAwayX == nil and utility.stableHash(utility.idOf(actor)) % 2 == 1 then
        offsets[1], offsets[2] = offsets[2], offsets[1]
    end
    local candidates, seen = {}, {}
    for _, offset in ipairs(offsets) do
        local square = utility.gridSquare(x + offset[1], y + offset[2], z)
        local key = square and squareKey(square) or nil
        if key and not seen[key] then
            seen[key] = true
            candidates[#candidates + 1] = square
        end
    end
    for _, square in ipairs(candidates) do
        local _, kind = barrierBetween(actorSquare, square)
        local passable = square and select(1, passableEdge(actorSquare, square, 1,
            { actor = actor, draggingBody = intent and intent.draggingBody == true,
                now = now, allowOccupiedGoal = true })) == true
        if square and kind == "open" and passable and utility.isSquareFree(square)
            and not utility.edgeBlocked(actorSquare, square)
            and not edgeBlacklistEntry(state.blockedEdges, actorSquare, square,
                now, actor, state.blockedEdgeCount, state)
            and not personalSpaceBlocker(actor, square, intent and intent.snapshot)
            and reserveStep(square, actor, state, intent or {}, now) then
            local accepted = utility.move(actor, "walk", {
                action = "collision_recovery",
                nextSquare = square,
                targetSquare = square,
                direction = directionBetween(actorSquare, square),
                direct = true,
                collisionValidated = true,
                doorwayRecovery = nearbyDoor ~= nil,
                treeRecovery = treeAwayX ~= nil,
                draggingBody = intent and intent.draggingBody == true,
                supervisorToken = intent and intent.supervisorToken,
            })
            if accepted then
                state.recoveryWaypoint = square
                state.recoveryWaypointExpires = now
                    + (utility.config("navigationRecoveryWaypointMs") or 5000)
                state.recoveryWaypointReason = "lateral_clearance"
                recordBlocker(actor, state, blocker.type, blocker.object, blocker.square,
                    blocker.actorState, "lateral_clearance", now,
                    nil, nil, failedFrom, failedTo)
                return true, true, "recovering_" .. tostring(blocker.type)
            end
            SC.NavTraffic.releaseStep(state, actor)
        end
    end
    local actorDistance = utility.distance(actor, goalSquare)
    if intent and intent.followRecovery and actorDistance >= (utility.config("followRecoveryDistance") or 42)
        and not utility.canSee(intent.player, actor) then
        local accepted = utility.move(actor, "jog", {
            action = "offscreen_safe_recovery",
            targetSquare = goalSquare,
            nextSquare = goalSquare,
            direction = directionBetween(actorSquare, goalSquare),
            requireLoaded = true,
            requireUnseen = true,
            lastResort = true,
            supervisorToken = intent and intent.supervisorToken,
        })
        if accepted then return true, true, "recovering_offscreen" end
    end
    recordBlocker(actor, state, blocker.type, blocker.object, blocker.square,
        blocker.actorState, "recovery_rejected", now,
        nil, nil, failedFrom, failedTo)
    return true, false, "recovery_action_rejected"
end
Navigation._recoverFromStuckForTests = recoverFromStuck

local function nativeVerificationFailure(reason)
    local text = string.lower(tostring(reason or ""))
    return string.find(text, "did not retain", 1, true) ~= nil
        or string.find(text, "did not become active", 1, true) ~= nil
        or string.find(text, "verification", 1, true) ~= nil
end

local function scheduleNativeRetry(state, goalSquare, reason, now)
    if not nativeVerificationFailure(reason) then return false end
    local key = squareKey(goalSquare)
    if state.nativeRetryGoalKey ~= key then
        state.nativeRetryGoalKey, state.nativeRetryCount = key, 0
    end
    if (state.nativeRetryCount or 0) >= 1 then return false end
    state.nativeRetryCount = (state.nativeRetryCount or 0) + 1
    state.nativeRetryAt = now + (U().config("navigationNativeRetryMs") or 500)
    return true
end

-- A completed visual retains its effect briefly so its owner can commit it.
-- No movement was attempted. Keep the same route and retry on the next turn.
function Navigation._waitingForVisualResult(reason)
    return type(reason) == "string" and (reason:find("^locomotion_protected_activity:result_pending:visual:")
        or reason:find("^visual_effect_pending:")) ~= nil
end
Navigation._scheduleNativeRetryForRequest = scheduleNativeRetry

Navigation.stairTransitionTarget = SC.StairTransition.target

local function requestMultiLevelPath(actor, state, sourceSquare, goalSquare,
        requestIntent, now, service, token)
    if not differentFloor(sourceSquare, goalSquare) then return nil end
    -- This runs before the planar planner's options exist, and it hands the
    -- whole vertical move either to a stock rope climb or to an opaque engine
    -- route. Corpse dragging cannot use it. Camp work may use it between
    -- designated areas or from a bounded lumber reach area to camp storage;
    -- the lease checks occupied squares as the native path moves.
    if type(requestIntent) == "table" then
        if requestIntent.draggingBody == true then
            return true, false, "path_blocked:cross_floor_dragging"
        end
        if requestIntent.workCampOnly == true and not (SC.BaseLife
            and type(SC.BaseLife.allowsFloorTransit) == "function"
            and SC.BaseLife.allowsFloorTransit(sourceSquare, goalSquare,
                requestIntent)) then
            return true, false, "path_blocked:cross_floor_work_area"
        end
    end
    local utility = U()
    -- PathFindBehavior2 can route toward stairs, but the stock sheet-rope
    -- transition is a character action rather than an ordinary path edge. If
    -- the companion is already standing on a valid rope square, hand the whole
    -- vertical move to the same native climb state a player uses.
    if requestIntent.workCampOnly ~= true
        and SC.Topology and type(SC.Topology.squareHasSheetRope) == "function"
        and SC.Topology.squareHasSheetRope(sourceSquare) then
        local _, _, sourceZ = utility.position(sourceSquare)
        local _, _, goalZ = utility.position(goalSquare)
        local down = tonumber(goalZ) < tonumber(sourceZ)
        local check = down and "canClimbDownSheetRope" or "canClimbSheetRope"
        local climbable, checked = utility.call(actor, check, sourceSquare)
        if checked and climbable == true then
            SC.NavTraffic.releaseStep(state, actor)
            releaseChoke(state, actor)
            state.path = nil
            state.pathGoalSquare = nil
            state.pathSearch = nil
            state.pathIndex = 1
            state.pathReason = "native_sheet_rope"
            requestIntent.action = down and "climb_down_sheet_rope" or "climb_sheet_rope"
            requestIntent.targetSquare = goalSquare
            requestIntent.nextSquare = goalSquare
            requestIntent.nativeAffordance = "sheet_rope"
            requestIntent.mode = "walk"
            requestIntent.weaponReady = false
            state.lastAttemptFrom, state.lastAttemptTo = sourceSquare, sourceSquare
            local moved, movementReason = utility.move(actor, "walk", requestIntent)
            state.lastMovementReason = movementReason
            if not moved and SC.Navigation._waitingForVisualResult(movementReason) then
                return true, true, "waiting_for_visual_result"
            end
            if moved then
                state.lastProgressAt = now
                SC.WorkRoutes.noteFirstMotion(actor, state, now, "native_sheet_rope")
                return true, true, down and "sheet_rope_descent"
                    or "sheet_rope_climb"
            end
            return true, false, movementReason or "sheet_rope_action_rejected"
        end
    end
    -- The native engine, also used by zombies' PathFindState, knows the actual
    -- oriented multi-tile stair geometry. The bounded Lua planner deliberately
    -- stays two-dimensional here: synthetic z edges selected false landings and
    -- caused approach/replan loops at basements, upper floors and attics.
    SC.NavTraffic.releaseStep(state, actor)
    releaseChoke(state, actor)
    state.path = nil
    state.pathGoalSquare = nil
    state.pathSearch = nil
    state.pathIndex = 1
    state.pathReason = "native_multi_level"
    requestIntent.targetSquare = goalSquare
    requestIntent.nextSquare = goalSquare
    requestIntent.enginePath = true
    requestIntent.multiLevelPath = true
    requestIntent.nativeAffordance = "multi_level"
    requestIntent.weaponReady = false
    state.lastAttemptFrom, state.lastAttemptTo = sourceSquare, goalSquare
    local moved, movementReason = utility.move(actor, requestIntent.mode, requestIntent)
    state.lastMovementReason = movementReason
    if not moved then
        if SC.Navigation._waitingForVisualResult(movementReason) then return true, true, "waiting_for_visual_result" end
        if scheduleNativeRetry(state, goalSquare, movementReason, now) then
            return true, true, "native_verification_retry"
        end
        Navigation.noteMultiLevelFailure(state, goalSquare, movementReason)
        rememberFailure(actor, state, sourceSquare, goalSquare,
            movementReason or "multi_level_path_rejected", now,
            "native_multi_level_replan")
        return true, false, "multi_level_path_rejected"
    end
    SC.WorkRoutes.noteFirstMotion(actor, state, now, "native_multi_level")
    if service and token then
        if token.phase == "recovering" and type(service.transition) == "function" then
            service.transition(token, "approaching", { strategy = "native_multi_level" })
        end
        if type(service.progress) == "function" then
            service.progress(token, "multi_level:" .. tostring(squareKey(sourceSquare))
                .. ">" .. tostring(squareKey(goalSquare)), {
                    strategy = "native_multi_level",
                })
        end
    end
    beginNativeLease(state, { goalSquare }, sourceSquare, goalSquare,
        goalSquare, now, "multi_level_goal", false,
        isMovingTargetIntent(requestIntent), "multi_level", actor, requestIntent)
    return true, true, "multi_level_path"
end
Navigation._requestMultiLevelPath = requestMultiLevelPath

function Navigation._maintainTraversalForRequest(actor, state, sourceSquare, now)
    local nativeTraversal = SC.NativeTraversalActions
    if nativeTraversal and type(nativeTraversal.poll) == "function" then
        local phase, traversalReason, traversal = nativeTraversal.poll(actor, now)
        if phase == "starting" or phase == "active" then
            state.lastProgressAt = now
            return true, true, traversalReason or "traversal_starting"
        elseif traversal and (phase == "failed" or phase == "completed"
            or phase == "cancelled") then
            if phase == "completed" and not traversal.effectOnly then
                local cleared, clearReason = SC.NavTraversal.clearTraversalExit(
                    actor, traversal, now, { record = recordMovement })
                if cleared == nil then
                    state.lastProgressAt = now
                    return true, true, clearReason or "clearing_traversal_exit"
                elseif cleared == false then
                    nativeTraversal.reset(actor)
                    SC.NavTraversal.release(traversal.object, actor)
                    rememberFailure(actor, state, traversal.fromSquare or sourceSquare,
                        traversal.toSquare or sourceSquare, clearReason, now,
                        "traversal_exit_replan")
                    return true, false, clearReason
                end
            end
            nativeTraversal.reset(actor)
            SC.NavTraversal.release(traversal.object, actor)
            if phase == "failed" then
                state.pendingInteraction = nil
                local utility = U()
                local blocked = traversal.action == "climb_wall" and utility.companionTallFenceBlock
                    and utility.companionTallFenceBlock(actor, now)
                rememberFailure(actor, state, traversal.fromSquare or sourceSquare,
                    traversal.toSquare or sourceSquare, blocked or traversalReason, now, "traversal_replan")
                return true, false, traversalReason
            elseif phase == "cancelled" then
                -- A queued window climb observed the window close before native
                -- entry. Keep the already-validated route and immediately let the
                -- current request choose open/smash/replan for the new portal state.
                state.pendingInteraction = nil
                state.nextRepathAt = 0
                state.lastProgressAt = now
                recordMovement(actor, "portal_state_changed", {
                    blocker = "window", status = traversalReason,
                    targetSquare = traversal.toSquare,
                })
            elseif traversal.effectOnly then
                -- Smashing a pane or removing glass changes the portal but
                -- does not translate the actor. Time spent in that native
                -- action is progress on this route, not evidence of a stuck
                -- MoveForward step. Give the retained edge its own movement
                -- window so it can climb the window just prepared.
                state.lastProgressAt = now
                state.firstMotionRequestedAt = now
            elseif not traversal.effectOnly then
                V().noteWindowCrossing(actor,traversal,now)
                -- The route was already validated across this affordance. Keep
                -- its remaining suffix so the actor walks on immediately instead
                -- of standing still for a second A-star search after every climb.
                state.nativeLease = nil
                state.lastAttemptFrom = traversal.fromSquare or sourceSquare
                state.lastAttemptTo = traversal.toSquare or sourceSquare
                state.lastProgressAt = now
                -- A completed crossing proves the actor can still climb, so the
                -- exhaustion escalation above starts counting again from zero.
                state.traversalFailures = 0
            end
        end
    end
    return false
end

-- Navigation is called directly by work, scavenging and downtime systems, so
-- it cannot rely on SCNativeActions.dispatch() to perform its usual posture
-- gate.  A live seated reader was handed directly to requestAny(), leaving the
-- engine in PlayerSitOnFurnitureState until every route timed out.  Make the
-- handoff once at the common path boundary and report it as accepted work so
-- callers retry on the next update instead of failing their whole activity.
function Navigation._readyForNavigation(actor)
    local native = SC.NativeActions
    if type(native) ~= "table" or type(native.seatingStatus) ~= "function"
        or type(native.leaveSeating) ~= "function" then return true end
    local statusOk, posture = pcall(native.seatingStatus, actor)
    if not statusOk or posture == nil or tostring(posture) == "standing" then return true end
    local leaveOk, left, reason = pcall(native.leaveSeating, actor)
    if not leaveOk then return false, false, "seating_release_error:" .. tostring(left) end
    reason = tostring(reason or "standing_from_" .. tostring(posture))
    if left == true or string.find(reason, "standing_from_", 1, true) == 1
        or reason == "ground_stand_requested" then
        return false, true, reason
    end
    return false, false, reason
end

-- A caller can ask for a complete verified route, but the ordinary request
-- loop remains the sole owner of movement, portals, recovery, and progress.
-- Keep route preparation outside request() to stay within Kahlua's upvalue
-- limit for that already large function.
function Navigation._pendingScavengeReceipt(intent)
    local receipt = type(intent) == "table" and intent.interactionRouteReceipt or nil
    if type(receipt) == "table" and receipt.expeditionScavenge == true and not receipt.used
        and intent.action == "move_to_scavenge" and intent.scavengeMissionId ~= nil then
        return receipt
    end
    return nil
end

function Navigation._rejectScavengeReceipt(receipt, reason)
    if not receipt.invalidated then
        receipt.invalidated, receipt.failure = true, reason
        SC.WorkRoutes.count("scavenge.interaction-route.rejected")
    end
    return false, "scavenge_route_invalidated"
end

function Navigation._interactionRouteRequested(intent, receipt, token)
    if receipt.expeditionScavenge ~= true then
        return SC.WorkRoutes.storageRouteRequested(intent)
    end
    return intent.action == "move_to_scavenge" and intent.scavengeMissionId ~= nil
        and intent.container ~= nil and intent.object ~= nil
        and intent.scavengeMissionId == receipt.scavengeMissionId
        and intent.container == receipt.container and intent.object == receipt.object
        and token ~= nil and token == receipt.boundToken and token == intent.supervisorToken
        and token.owner == "encounter" and token.action == "scavenge" and token.terminalAt == nil
        and intent.requireSameSquare == true and intent.workCampOnly ~= true
        and intent.stealthAvoidance ~= true and intent.urgent ~= true and intent.emergency ~= true
        and intent.survivalCritical ~= true and intent.draggingBody ~= true
        and intent.movingTarget ~= true and intent.followRecovery ~= true and intent.player == nil
end

function Navigation._installVerifiedReceiptPath(state, path, goal, now, reason, stealthAvoidance)
    state.path, state.pathGoalSquare, state.pathIndex = path, goal, 2
    state.pathIsPartial, state.pathFailure, state.pathSearchHolding = nil, nil, nil
    state.pathStealthAvoidance, state.pathEmergencyVegetation = stealthAvoidance, false
    state.pathReason, state.lastPlanDurationMs = reason, 0
    state.lastProgressAt, state.nextRepathAt = now, now + (U().config("navigationRepathMs") or 900)
end

function Navigation._adoptInteractionRoute(actor, state, sourceSquare, goalSquare, intent, now)
    local receipt = intent.interactionRouteReceipt
    if type(receipt) ~= "table" or receipt.used or receipt.invalidated
        or state.path ~= nil or state.pathSearch ~= nil or state.nativeLease ~= nil then return false end
    local function reject(reason)
        if receipt.expeditionScavenge == true then
            return Navigation._rejectScavengeReceipt(receipt, reason)
        end
        receipt.invalidated, receipt.failure = true, reason
        return false
    end
    local utility = U()
    local data, known = utility.call(actor, "getModData")
    local serial = known and type(data) == "table" and (tonumber(data.SC_CommandSerial) or 0) or nil
    local _, token = supervisedToken(intent)
    if not Navigation._interactionRouteRequested(intent, receipt, token)
        or actor ~= receipt.actor or receipt.ownerState ~= intent.interactionRouteOwner
        or receipt.object ~= intent.object or receipt.commandSerial ~= serial
        or now > (tonumber(receipt.expiresAt) or 0)
        or not sameSquare(sourceSquare, receipt.source)
        or not sameSquare(goalSquare, receipt.endpoint)
        or intent.supervisorToken ~= nil and token ~= intent.supervisorToken
        or receipt.boundToken ~= nil and receipt.boundToken ~= token then
        return reject("receipt_owner_changed")
    end
    if token and (token.actor ~= actor or token.terminalAt ~= nil) then
        return reject("receipt_token_changed")
    end
    if receipt.expeditionScavenge == true then
        if utility.squareOf(receipt.object) ~= receipt.objectSquare then
            return reject("receipt_object_moved")
        end
        local direct = false
        for _, square in ipairs(Navigation.interactionTargets(actor, receipt.object, {
            snapshot = intent.snapshot, requireDirectAccess = true, avoidDoorThreshold = true,
        })) do
            if square == receipt.endpoint then direct = true break end
        end
        if not direct then return reject("receipt_contact_changed") end
    end
    local candidates = intent.goalCandidates
    if type(candidates) == "table" then
        local found = false
        for _, candidate in ipairs(candidates) do
            if sameSquare(candidate, receipt.endpoint) then found = true break end
        end
        if not found then return reject("receipt_candidate_changed") end
    end
    local options = { actor = actor, blockedEdges = state.blockedEdges,
        blockedSquares = state.blockedSquares, routeMemory = state.routeMemory,
        now = now, allowHazards = false, vegetationScale = 1 }
    if intent.workCampOnly == true then
        options.squareAdmission = function(square)
            return Navigation._workSquareAdmitted(square, intent)
        end
    end
    local valid, reason = SC.WorkRoutes.validateReceiptPath(
        receipt.path, sourceSquare, goalSquare, options)
    if not valid then return reject(reason or "receipt_edge_changed") end
    receipt.used, receipt.boundToken = true, token
    Navigation._installVerifiedReceiptPath(state, receipt.path, goalSquare, now,
        "interaction_route_receipt", false)
    SC.WorkRoutes.count("navigation.interaction-route.reused")
    if receipt.expeditionScavenge == true then
        SC.WorkRoutes.count("scavenge.interaction-route.reused")
    end
    Navigation._resetRouteProjection(state)
    return true
end

-- The stalled return has already proved this exact path. Ordinary navigation
-- owns the individual steps, but a lost proof must go back to the pause instead
-- of replacing it with an unchecked engine route to the old waypoint.
function Navigation._adoptStalledReturnRoute(actor, state, source, goal, intent, now)
    local receipt = intent.stalledReturnReceipt
    local expedition = SC.ExpeditionPrototype
    if intent.action ~= "ordered_move" or not expedition or not expedition.stalledReturnReceiptFor
        or expedition.stalledReturnReceiptFor(actor, goal) ~= receipt then
        return false, "return_entry_owner_changed"
    end
    local shelter = receipt.shelterPause
    if shelter then
        if goal ~= receipt.destination then return false, "shelter_destination_changed" end
        local hazard, live = receipt.hazard, shelter.hazard
        if (hazard or live) and (not hazard or not live or hazard.x ~= live.x
            or hazard.y ~= live.y or hazard.radius ~= live.radius) then
            return false, "shelter_hazard_changed"
        end
    end
    if receipt.used then
        local lease = state.nativeLease
        local ownedStep = shelter ~= nil and lease ~= nil and lease.ultimateGoal == goal
            and lease.toSquare == receipt.path[state.pathIndex]
            and lease.fromSquare == receipt.path[state.pathIndex - 1]
        return state.path == receipt.path and state.pathGoalSquare == goal
            and (lease == nil or ownedStep), "return_entry_proof_lost"
    end
    if state.nativeLease or state.pathSearch or now > receipt.expiresAt or source ~= receipt.source then
        return false, "return_entry_proof_lost"
    end
    local route = SC.ExpeditionRoute
    if shelter then
        local room = U().call(goal, "getRoom")
        if room == nil or not U().isSquareFree(goal) then return false, "shelter_destination_changed" end
        -- The survey proved each edge with this step rule; check the same rule.
        if not route.escapeRouteAllowed(receipt.hazard, receipt.path) then
            return false, "shelter_route_crosses_hazard"
        end
    else
        local _, reason = route.stalledReturnPathKey(actor, goal, receipt.path, receipt.corridor)
        if reason then return false, reason end
        local observed, observationReason = route.returnEntryObserved(
            actor, receipt.path, intent.snapshot, now, receipt.threatLimit)
        if not observed then return false, observationReason end
    end
    local valid, why = SC.WorkRoutes.validateReceiptPath(receipt.path, source, goal, {
        actor = actor, blockedEdges = state.blockedEdges, blockedSquares = state.blockedSquares,
        routeMemory = state.routeMemory, now = now, allowHazards = false, vegetationScale = 1,
    })
    if not valid then return false, why or "return_entry_edge_changed" end
    receipt.used = true
    Navigation._installVerifiedReceiptPath(state, receipt.path, goal, now,
        shelter and "expedition_shelter_receipt" or "expedition_return_receipt", intent.stealthAvoidance == true)
    Navigation._resetRouteProjection(state)
    return true
end

function Navigation._seedVerifiedRoute(actor, state, sourceSquare, goalSquare,
        requestIntent, now)
    if state.path ~= nil or requestIntent.preferVerifiedPath ~= true
        or (requestIntent.multiGoalFallback == true
            and type(requestIntent.goalCandidates) == "table"
            and #requestIntent.goalCandidates > 1
            and requestIntent.verifiedSelectedGoal ~= true)
        or type(Navigation.findPath) ~= "function"
        or requestIntent.expeditionEntryPortal and not requestIntent.expeditionEntryFrom then return end
    local attemptKey = tostring(squareKey(sourceSquare)) .. ">"
        .. tostring(squareKey(goalSquare))
        .. (requestIntent.draggingBody == true and ":dragging_body" or "")
    if state.verifiedPathAttemptKey == attemptKey
        and not requestIntent.expeditionEntryPortal then return end
    state.verifiedPathAttemptKey = attemptKey
    local options = { actor = actor, nodeBudget = 900,
        draggingBody = requestIntent.draggingBody == true,
        blockedEdges = state.blockedEdges, blockedSquares = state.blockedSquares,
        routeMemory = state.routeMemory, now = now }
    local verified
    if requestIntent.expeditionEntryFrom and sameSquare(sourceSquare, requestIntent.expeditionEntryFrom)
        and adjacentStep(sourceSquare, goalSquare, true)
        and passableEdge(sourceSquare, goalSquare, 1, options) then
        -- Use the checked threshold from the actual exterior stand. A general
        -- route to the interior can send the actor back around to a locked door.
        verified = { sourceSquare, goalSquare }
    end
    if not verified and not requestIntent.expeditionEntryPortal then
        verified = Navigation.findPath(sourceSquare, goalSquare, options)
    end
    if type(verified) ~= "table" or #verified < 2
        or not sameSquare(verified[1], sourceSquare)
        or not sameSquare(verified[#verified], goalSquare) then return end
    local utility = U()
    state.path, state.pathGoalSquare = verified, goalSquare
    state.pathIndex = 2
    state.pathIsPartial = nil
    state.pathStealthAvoidance = requestIntent.stealthAvoidance
    state.pathSearch, state.pathSearchHolding = nil, nil
    state.pathFailure, state.pathReason = nil, "verified_route"
    state.nextRepathAt = now + (utility.config("navigationRepathMs") or 900)
    state.lastProgressAt = now
    Navigation._resetRouteProjection(state)
end

-- Keep the active Scavenge destination in Navigation, not in the slow work
-- selector. Decision can renew the same movement owner between its one-second
-- inventory/target decisions without selecting a new container or route.
function Navigation._rememberScavengeApproach(state, goalSquare, movementMode, intent)
    if intent.action ~= "move_to_scavenge" or intent.continuousApproach ~= true then
        state.scavengeSustain = nil
        return
    end
    state.scavengeSustain = {
        goal = goalSquare,
        mode = movementMode or intent.mode,
        intent = U().copyShallow(intent),
    }
end

function Navigation.sustainScavenge(actor, task, snapshot)
    local state = actor and states[actor]
    local retained = state and state.scavengeSustain
    if type(task) ~= "table" or task.phase ~= "approach"
        or type(retained) ~= "table" or retained.goal == nil
        or type(retained.intent) ~= "table"
        or retained.intent.object ~= task.owner
        or retained.intent.supervisorToken ~= task.supervisorToken then
        return false, "no_active_scavenge_route"
    end
    local intent = U().copyShallow(retained.intent)
    intent.snapshot = snapshot
    return Navigation.request(actor, retained.goal, retained.mode, intent)
end

-- The slow decision handlers choose work and targets. Navigation keeps the
-- exact request they issued so the ordinary decision beat can renew movement
-- without rerunning that work selection or changing the destination.
function Navigation.requestSerial(actor)
    local state = actor and states[actor]
    return state and (state.approachRequestSerial or 0) or 0
end

function Navigation.retainDecisionApproach(actor, kind, key, sinceSerial)
    local state = actor and states[actor]
    local request = state and state.lastApproachRequest
    if state then state.decisionApproach = nil end
    if not state or not request or request.arrived == true
        or request.serial <= (sinceSerial or 0)
        or not state.goalSquare or state.terminalGoalKey
        or state.goalAction ~= request.intent.action then return false end
    state.decisionApproach = {
        kind = kind, key = key, goal = request.goal,
        mode = request.mode, intent = request.intent,
    }
    return true
end

function Navigation.sustainDecisionApproach(actor, kind, key, snapshot)
    local state = actor and states[actor]
    local retained = state and state.decisionApproach
    if not retained or retained.kind ~= kind or retained.key ~= key
        or not retained.goal or not retained.intent then
        return false, "no_retained_approach"
    end
    if retained.intent.action == "move_to_scavenge" then
        return false, "scavenge_task_validation_required"
    end
    local intent = U().copyShallow(retained.intent)
    intent.snapshot = snapshot
    local accepted, reason = Navigation.request(actor, retained.goal,
        retained.mode, intent)
    if reason == "arrived" or state.terminalGoalKey then
        state.decisionApproach = nil
    end
    return accepted, reason
end

function Navigation._breakRestartedNativeLease(actor, state, now)
    if state.nativeRestartRecoveryDue ~= true then return false end
    state.nativeRestartRecoveryDue = nil
    state.nativeNoMotionSince, state.nativeNoMotionStarts = now, 0
    if state.nativeLease and state.nativeLease.affordance == "multi_level" then
        Navigation.noteMultiLevelFailure(state, state.nativeLease.ultimateGoal)
    end
    if state.nativeLease then clearMovementTransients(actor, state) end
    state.nativeRecoveryDue = true
    state.lastMovementReason = "native_path_restart_stalled"
    return true
end

function Navigation.noteMultiLevelFailure(state, goalSquare, reason)
    local transition = state.stairTransition and state.stairTransition.descent
    if transition then
        state.stairTransition.lastStalledTarget = transition.key
        return
    end
    local gx, gy, gz = U().position(goalSquare)
    if gx == nil then return end
    local prior = state.multiLevelFailedGoal
    if prior == nil or prior.z ~= math.floor(gz or 0)
        or (prior.x - gx)^2 + (prior.y - gy)^2 > 144 then
        state.multiLevelFailureCount = 0
    end
    state.multiLevelFailedGoal = { x = gx, y = gy, z = math.floor(gz or 0) }
    state.multiLevelFailureCount = (state.multiLevelFailureCount or 0) + 1
    -- An observed locked portal already proves that retrying the opaque
    -- engine route cannot work. Survey a stair approach through the ordinary
    -- portal-aware planner without waiting for a second identical collision.
    if reason == "path_blocked:door_locked" or type(reason)=="string" and reason:find("window_",1,true) then
        state.multiLevelFailureCount = math.max(2, state.multiLevelFailureCount)
    end
end

function Navigation.stairFallbackGoal(actor, state, goalSquare, now, intent)
    local gx, gy, gz = U().position(goalSquare)
    local _, _, az = U().position(actor)
    if gx == nil or az == nil then return goalSquare, false end
    if math.floor(az) == math.floor(gz or 0) then
        if state.stairTransition and state.stairTransition.descent then
            local crossing = SC.StairTransition.target(state.stairTransition,
                actor, { x = math.floor(gx), y = math.floor(gy),
                    z = math.floor(gz) }, now)
            local landing = crossing ~= nil and targetSquare(crossing) or nil
            if landing ~= nil and not sameSquare(landing, goalSquare) then
                return landing, true, "stair_fallback"
            end
        end
        state.multiLevelFailureCount = nil
        state.multiLevelFailedGoal = nil
        state.stairTransition = nil
        return goalSquare, false
    end
    local prior = state.multiLevelFailedGoal
    if prior and (prior.z ~= math.floor(gz or 0)
        or (prior.x - gx)^2 + (prior.y - gy)^2 > 144) then
        state.multiLevelFailureCount = nil
        state.stairTransition = nil
        return goalSquare, false
    end
    if (state.multiLevelFailureCount or 0) < 2 then
        return goalSquare, false
    end
    state.stairTransition = state.stairTransition or {}
    local point, reason = Navigation.stairTransitionTarget(
        state.stairTransition, actor,
        { x = math.floor(gx), y = math.floor(gy), z = math.floor(gz) }, now,
        -- A follower's stair approach has no expedition leg to report a
        -- stall, so the survey drops a stair whose leg stops closing.
        { legStallMs = U().config("navigationStairLegStallMs") or 20000 })
    if point == nil then
        -- A survey spans several requests. An escape or a rush cannot stand
        -- still for it: the engine's own cross-floor route keeps it moving
        -- while later requests finish the survey.
        if type(intent) == "table"
            and (intent.urgent == true or intent.survivalCritical == true) then
            return goalSquare, false
        end
        return nil, true, reason or "planning"
    end
    local selected = targetSquare(point)
    if selected == nil then return goalSquare, false end
    return selected, not sameSquare(selected, goalSquare), "stair_fallback"
end
Navigation._stairFallbackGoalForTests = Navigation.stairFallbackGoal

-- Finish a moving open-formation slot inside its reserved square. Native path
-- requests target the square centre and cannot make this final small advance.
function Navigation.moveFormationIntercept(actor, sourceSquare, goalSquare,
        intercept, intent, state, now)
    if not intercept or intent.stealthAvoidance == true
        or not sameSquare(sourceSquare, goalSquare) then return nil end
    local utility = U()
    local ax, ay, az = utility.position(actor)
    local ix, iy = tonumber(intercept.x), tonumber(intercept.y)
    if not ax or not ix or not iy then return nil end
    local clear, probed = utility.call(actor, "isCompanionMovementClear",
        ix, iy, az or 0)
    if not probed or clear ~= true
        or not actualOpenSegment(actor, ix, iy, az or 0, {
            actor = actor, now = now, directWalkOnly = true,
        }) then return nil end
    intent.dx, intent.dy = ix - ax, iy - ay
    intent.direct = true
    intent.collisionValidated = true
    intent.continuousFollow = true
    local moved, reason = utility.move(actor, intent.mode, intent)
    if not moved then return false, reason or "formation_intercept_rejected" end
    state.path, state.pathGoalSquare, state.pathSearch = nil, nil, nil
    state.goalSquare, state.goalAction = goalSquare, intent.action
    return true, "moving_formation_intercept"
end

function Navigation._advanceShelterCursor(state, sourceSquare)
    local path, cursor = state.path, state.pathIndex
    if state.nativeLease or sourceSquare == path[cursor] then return true end
    -- Walk momentum can carry the actor onto a later proved tile before a
    -- diagonal turn is consumed. Use physical square identity and keep
    -- doorways and other transitions on their normal movement leases.
    for index = cursor + 1, math.min(#path, cursor + 3) do
        if sourceSquare == path[index] then
            for step = cursor, index do
                local previous, following = path[step - 1], path[step]
                local _, edge = barrierBetween(previous, following)
                if (edge ~= "open" and edge ~= "diagonal")
                    or Navigation.edgeAffordance(previous, following) then return false end
            end
            state.pathIndex = index
            return true
        end
    end
    return true
end

function Navigation._ladderRequest(actor, target, intent)
    local ladder = SC.LadderNavigation
    if not ladder or not actor or intent and intent.ladderApproach then return end
    if ladder.status(actor) then
        local handled, reason = ladder.pulse(actor)
        if handled then return true, reason end
    end
    if not ladder.allowsIntent(intent) then return end
    local utility = U()
    if not utility or not utility.isValidActor(actor) then return end
    local source, wanted = utility.squareOf(actor), targetSquare(target)
    if not source or not wanted then return end
    local state = states[actor]
    if not differentFloor(source, wanted) then
        if state and state.ladderLeg then ladder.cancel(actor, "ladder_goal_changed") end
        return
    end
    if SC.BaseLife and SC.BaseLife.restriction
        and SC.BaseLife.restriction(utility.idOf(actor)) == "watch" and not intent.urgent then return end
    local goal = resolveFollowGoal(source, wanted, intent)
    if not goal or navigationOwnershipPermission(actor, intent) ~= true then return end
    if SC.BaseLife and SC.BaseLife.watchMovementPermitted
        and not SC.BaseLife.watchMovementPermitted(actor, goal, intent) then return end
    state = state or stateFor(actor)
    local accepted, reason = ladder.request(actor, state, source, goal,
        intent, utility.nowMs(), clearMovementTransients)
    if accepted ~= nil then state.lastMovementReason = reason end
    return accepted, reason
end

function Navigation.request(actor, target, movementMode, intent)
    local accepted, reason = Navigation._ladderRequest(actor, target, intent)
    if accepted ~= nil then return accepted, reason end
    return Navigation._requestOrdinary(actor, target, movementMode, intent)
end

function Navigation._requestOrdinary(actor, target, movementMode, intent)
    local utility = U()
    local trace = SC.Performance and SC.Performance.slowFollowTraceFor
        and SC.Performance.slowFollowTraceFor(actor)
    if trace then trace:mark("nav.validate_request") end
    if not utility or not utility.isValidActor(actor) then return false, "invalid_actor" end
    local sourceSquare = utility.squareOf(actor)
    local requestedGoalSquare = targetSquare(target)
    local scavengeReceipt = SC.Navigation._pendingScavengeReceipt(intent)
    if scavengeReceipt then
        local _, token = supervisedToken(intent)
        if scavengeReceipt.invalidated or not SC.Navigation._interactionRouteRequested(intent, scavengeReceipt, token)
            or scavengeReceipt.actor ~= actor or scavengeReceipt.ownerState ~= intent.interactionRouteOwner
            or utility.nowMs() > (tonumber(scavengeReceipt.expiresAt) or 0) then
            return SC.Navigation._rejectScavengeReceipt(scavengeReceipt, "receipt_owner_changed")
        end
        if not sameSquare(sourceSquare, scavengeReceipt.source)
            or not sameSquare(requestedGoalSquare, scavengeReceipt.endpoint) then
            return SC.Navigation._rejectScavengeReceipt(scavengeReceipt, "receipt_endpoint_changed")
        end
    end
    if not sourceSquare then return false, "invalid_source" end
    if SC.BaseLife and SC.BaseLife.restriction
        and SC.BaseLife.restriction(utility.idOf(actor)) == "watch"
        and not (intent and intent.urgent) then
        intent = utility.copyShallow(intent)
        intent.targetSquare = requestedGoalSquare
        intent.workCampOnly, intent.workReach = true, false
        intent.workIndoorOnly = SC.BaseLife.isOutdoorSquare(sourceSquare) == false
        intent.watchReturnInside = not intent.workIndoorOnly
        if intent.watchReturnInside then intent.workReach = true end
    end
    if trace then trace:mark("nav.resolve_goal") end
    local goalSquare, goalAdjusted = resolveFollowGoal(sourceSquare, requestedGoalSquare, intent)
    if not goalSquare then return false, "invalid_destination" end
    if SC.BaseLife and SC.BaseLife.watchMovementPermitted
        and not SC.BaseLife.watchMovementPermitted(actor, goalSquare, intent) then
        return false, "watch_indoor_duty"
    end
    if trace then trace:mark("nav.ownership") end
    local permitted, permissionReason = navigationOwnershipPermission(actor, intent)
    if permitted ~= true then return false, permissionReason end

    if trace then trace:mark("nav.stair_window_recovery") end
    local now = utility.nowMs()
    local state = stateFor(actor)
    local windowRecovery=SC.NavTraversal.windowRecoveryTarget(actor,requestedGoalSquare,intent,now)
    if windowRecovery then goalSquare,goalAdjusted=windowRecovery,true end
    local crossingAccepted, crossingReason =
        SC.Navigation._retainStairCrossingForRequest(
            actor, state, goalSquare, movementMode, intent, now)
    if crossingAccepted ~= nil then return crossingAccepted, crossingReason end
    if not (intent and intent.ladderApproach) then
        local stairGoal, stairAdjusted, stairReason =
            SC.Navigation.stairFallbackGoal(actor, state, goalSquare, now, intent)
        if stairGoal == nil then return true, stairReason or "planning_stair_transition" end
        goalSquare = stairGoal
        goalAdjusted = goalAdjusted == true or stairAdjusted == true
    end
    local previousApproach = state.lastApproachRequest
    state.approachRequestSerial = (state.approachRequestSerial or 0) + 1
    state.lastApproachRequest = {
        serial = state.approachRequestSerial,
        goal = requestedGoalSquare,
        mode = movementMode,
        intent = utility.copyShallow(intent),
    }
    if trace then trace:mark("nav.retained_traversal") end
    local traversalHandled, traversalAccepted, traversalReason =
        SC.Navigation._maintainTraversalForRequest(actor, state, sourceSquare, now)
    if traversalHandled then return traversalAccepted, traversalReason end
    local recoveryGoal = SC.Navigation._activeRecoveryWaypointForRequest(
        actor, state, now, intent)
    if recoveryGoal then
        goalSquare = recoveryGoal
        goalAdjusted = true
    end
    -- Long-range engine following can repeatedly aim through a locked bank
    -- shutter while a real doorway or window is around the building. Get out
    -- by a locally verified route first, then resume the distant follow goal.
    -- This also gives a sealed room an honest blocked result instead of
    -- submitting the same impossible engine path every few seconds.
    if not recoveryGoal then
        if trace then trace:mark("nav.follow_exit") end
        local exit, exitProblem = SC.Navigation._followExitForRequest(
            actor, state, sourceSquare, goalSquare, now, intent)
        if exit then goalSquare, goalAdjusted = exit, true end
        if exitProblem then
            state.pathReason = "follow_exit_blocked"
            state.lastMovementReason = "follow_no_reachable_exit"
            return false, exitProblem
        end
    end
    if trace then trace:mark("nav.prepare_route_intent") end
    SC.Navigation._markActorPassageForRequest(actor, state, now)
    state.trafficPriority = SC.NavTraffic.priority(intent)
    state.trafficAction = type(intent) == "table" and intent.action or "move"
    sweepBlockedEdges(state, now)
    observeSquare(state, sourceSquare)
    local requestIntent = utility.copyShallow(intent)
    requestIntent.windowGoal=windowRecovery or requestedGoalSquare
    requestIntent.windowJourneyGoal=requestedGoalSquare
    local multipleGoals = requestIntent.multiGoalFallback == true
        and type(requestIntent.goalCandidates) == "table"
        and #requestIntent.goalCandidates > 1 and not goalAdjusted
        and recoveryGoal == nil
    requestIntent.targetSquare = goalSquare
    requestIntent.requestedGoalSquare = requestedGoalSquare
    requestIntent.goalAdjustedForObstacle = goalAdjusted == true
    requestIntent.recoveryWaypoint = recoveryGoal ~= nil
    requestIntent.direction = directionBetween(sourceSquare, goalSquare)
    requestIntent.mode = movementMode or requestIntent.mode or "walk"
    requestIntent.stealthAvoidance = stealthAvoidanceRequested(
        actor, requestIntent.mode, requestIntent)
    SC.Navigation._rememberScavengeApproach(
        state, requestedGoalSquare, movementMode, requestIntent)
    if requestIntent.continuousApproach == true and SC.NativeActions
        and type(SC.NativeActions.lowerWeaponForNavigation) == "function" then
        local aiming, aimKnown = utility.call(actor, "isAiming")
        if aimKnown and aiming == true then
            local lowered, lowerReason =
                SC.NativeActions.lowerWeaponForNavigation(actor)
            if lowered ~= true then
                return false, "approach_weapon_lower_failed:"
                    .. tostring(lowerReason)
            end
            state.lastProgressAt = now
            return true, "lowering_weapon_for_approach"
        end
    end
    local requestedWorkRouteKey = SC.WorkRoutes.key(actor, goalSquare, requestIntent)
    local currentTokenSerial = tokenSerial(requestIntent)
    local currentTargetSignature = routeTargetSignature(goalSquare, requestIntent)
    local previousTokenSerial = state.actionTokenSerial
    local previousTargetSignature = state.routeTargetSignature
    state.stealthAvoidance = requestIntent.stealthAvoidance == true
    if trace then trace:mark("nav.old_doors") end
    closeOwnedDoors(actor, state, now, requestIntent.snapshot)
    if trace then trace:mark("nav.observe_progress") end
    local progressed = updateProgress(actor, state, now)
    local service, token = supervisedToken(requestIntent)
    if progressed and service and token then
        if token.phase == "recovering" and type(service.transition) == "function" then
            service.transition(token, "approaching", {
                square = squareKey(sourceSquare), resumed = true,
            })
        end
        if type(service.progress) == "function" then
            service.progress(token, "square:" .. tostring(squareKey(sourceSquare)), {
                target = squareKey(goalSquare),
            })
        end
    end

    if trace then trace:mark("nav.arrival_check") end
    local intercept = requestIntent.movingFormation == true
        and not goalAdjusted and type(requestIntent.interceptPosition) == "table"
        and requestIntent.interceptPosition or nil
    if intercept then
        local gx, gy = utility.position(goalSquare)
        local ix, iy = tonumber(intercept.x), tonumber(intercept.y)
        if not gx or not gy or not ix or not iy
            or math.floor(ix) ~= math.floor(gx)
            or math.floor(iy) ~= math.floor(gy) then intercept = nil end
    end
    -- A verified return leg is complete on its exact tile. The step cursor
    -- consumes that final node on entry, before the actor may reach its centre.
    local returnReceipt = requestIntent.stalledReturnReceipt
    local reachedGoal
    if returnReceipt then
        reachedGoal = returnReceipt.used and sourceSquare == goalSquare
            and utility.call(actor, "getCurrentSquare") == goalSquare
            and SC.Navigation._adoptStalledReturnRoute(actor, state,
                sourceSquare, goalSquare, requestIntent, now)
    else
        reachedGoal = utility.arrived(actor, intercept or goalSquare, {
            targetKind = intercept and "world" or "square",
            distance = tonumber(requestIntent.arrivalDistance)
                or (intercept and 0.35)
                or utility.config("navigationArrivalDistance") or 0.6,
        })
    end
    -- A centre-based radius can overlap an adjacent tile. Exact work positions
    -- (for example a dry fishing bank) must enter the effective goal tile too.
    if reachedGoal and requestIntent.requireSameSquare == true
        and not sameSquare(actor, goalSquare) then reachedGoal = false end
    -- The ordinary arrival radius includes a small vertical tolerance. On a
    -- staircase that can fire while the body is still above/below the landing,
    -- and stopDirect then makes the companion fall back down the stairs.
    if reachedGoal then
        local _, _, actorZ = utility.position(actor)
        local _, _, goalZ = utility.position(goalSquare)
        if actorZ == nil or goalZ == nil
            or math.abs(actorZ - math.floor(goalZ)) > 0.05 then
            reachedGoal = false
        end
    end
    if reachedGoal and state.nativeLease and state.nativeLease.affordance == "door"
        and not actorClearOfDoorway(actor, state.nativeLease) then reachedGoal = false end
    if reachedGoal then
        if state.lastApproachRequest then state.lastApproachRequest.arrived = true end
        state.nativeRestartRecoveryDue = nil
        state.nativeNoMotionX, state.nativeNoMotionY = nil, nil
        state.nativeNoMotionSince, state.nativeNoMotionStarts = nil, nil
        SC.Navigation._finalizeWorkRouteSuccess(state, requestedWorkRouteKey, now)
        state.goalSquare = goalSquare
        state.goalAction = requestIntent.action
        state.path = nil
        state.pathGoalSquare = nil
        state.pathIndex = 1
        state.finalizedWorkRoutePath = nil
        state.finalizedWorkRouteKey = nil
        state.arrivedAt = now
        SC.Navigation._resetRecoveryLadder(actor, state)
        state.actionTokenSerial = currentTokenSerial
        state.routeTargetSignature = currentTargetSignature
        state.workRouteKey = requestedWorkRouteKey
        state.activeWorkRoute = nil
        state.firstMotionRequestedAt = nil
        clearTerminalEpisode(actor, state, "arrived", now)
        clearMovementTransients(actor, state)
        if not utility.stop(actor) then return false, "arrival_stop_rejected" end
        if requestIntent.draggingBody ~= true
            and poorSight(actor, sourceSquare, goalSquare, nil, requestIntent) then
            local ready = utility.move(actor, "walk", {
                action = "ready_weapon", targetSquare = goalSquare,
                facingTarget = goalSquare, weaponReady = true,
                humanAnimationOnly = true,
                supervisorToken = requestIntent.supervisorToken,
            })
            if ready ~= true then return false, "arrival_ready_rejected" end
        end
        if service and token and type(service.progress) == "function" then
            service.progress(token, "arrived:" .. tostring(squareKey(goalSquare)), {
                target = squareKey(goalSquare),
            })
        end
        return true, "arrived"
    end

    if trace then trace:mark("nav.gait_and_goal_update") end
    local postureReady, postureAccepted, postureReason =
        SC.Navigation._readyForNavigation(actor)
    if postureReady ~= true then return postureAccepted == true, postureReason end

    -- The reserved formation square can already contain the follower while its
    -- predicted world point is still ahead. Finish that short in-tile distance
    -- with a checked vector; a native path to the tile centre would stop here.
    if intercept then
        local moved, reason = SC.Navigation.moveFormationIntercept(actor,
            sourceSquare, goalSquare, intercept, requestIntent, state, now)
        if moved ~= nil then return moved, reason end
    end

    local goalChanged = changedGoal(state, goalSquare)
    local ownershipChanged = previousTokenSerial ~= currentTokenSerial
        or (requestIntent.recoveryWaypoint ~= true
            and previousTargetSignature ~= nil
            and previousTargetSignature ~= currentTargetSignature)
    if goalChanged then
        local previousGoal = state.goalSquare
        local previousAction = tostring(state.goalAction or "")
        local requestedAction = tostring(requestIntent.action or "")
        local goalShift = previousGoal and utility.distance(previousGoal, goalSquare) or math.huge
        local retainPendingSearch = SC.Navigation._usefulPendingMovingSearchForRequest(
            actor, state, goalSquare, requestIntent, now)
        local materialGoalChange = ownershipChanged
            or (requestIntent.recoveryWaypoint ~= true
                and (previousGoal == nil
                    or previousAction ~= requestedAction
                    or (goalShift >= goalResetDistance(requestIntent)
                        and not retainPendingSearch)))
        if materialGoalChange and not ownershipChanged
            and SC.Navigation._tryRepairFollowGoalChange(
                actor, state, sourceSquare, goalSquare, requestIntent, previousApproach, now) then
            materialGoalChange = false
        end
        state.goalSquare = goalSquare
        state.goalAction = requestIntent.action
        if state.terminalGoalKey ~= nil and state.terminalGoalKey ~= squareKey(goalSquare)
            and (requestIntent.movingTarget == true or requestIntent.followRecovery == true
                or requestIntent.player ~= nil) then
            clearTerminalEpisode(actor, state, "moving_target_changed", now)
        end
        if materialGoalChange then
            clearMovementTransients(actor, state)
            state.path = nil
            state.pathGoalSquare = nil
            state.pathIndex = 1
            state.nextRepathAt = 0
            SC.Navigation._resetRecoveryLadder(actor, state, true)
            state.lastProgressAt = now
            state.firstMotionRequestedAt = now
            state.lastPlanDurationMs = nil
            state.workRouteKey = requestedWorkRouteKey
            state.activeWorkRoute = nil
            clearTerminalEpisode(actor, state, "route_owner_or_goal_changed", now)
        end
    elseif ownershipChanged then
        clearMovementTransients(actor, state)
        state.path = nil
        state.pathGoalSquare = nil
        state.pathIndex = 1
        state.nextRepathAt = 0
        state.firstMotionRequestedAt = now
        state.lastPlanDurationMs = nil
        state.workRouteKey = requestedWorkRouteKey
        state.activeWorkRoute = nil
        clearTerminalEpisode(actor, state, "route_owner_changed", now)
    end
    if state.workRouteKey ~= requestedWorkRouteKey then
        state.workRouteKey = requestedWorkRouteKey
        state.activeWorkRoute = nil
    end
    state.actionTokenSerial = currentTokenSerial
    state.routeTargetSignature = currentTargetSignature

    local doorBashHolding, doorBashStatus =
        SC.Navigation._maintainDoorBashForRequest(actor, state, now)
    if doorBashHolding ~= nil then return doorBashHolding, doorBashStatus end

    local terminal, terminalReason = terminalEpisodeActive(
        actor, state, sourceSquare, goalSquare, requestIntent, now)
    if terminal then
        return false, terminalReason
    end

    if now < (tonumber(state.nativeRetryAt) or 0) then
        return true, "native_verification_cooldown"
    end

    -- The locked-door memory only ever informed the Lua planner. The engine
    -- pathfinder never consulted it, and the locked-door detection lives in the
    -- native look-ahead -- so a door already recorded as shut was handed back to
    -- the engine, which routed through it again. One companion did that at one
    -- door ten times in fifteen minutes, against a ten-minute memory.
    if trace then trace:mark("nav.locked_room_check") end
    local knownLockedRoom = (not returnReceipt or not returnReceipt.shelterPause)
        and SC.Navigation.behindLockedDoor(actor, goalSquare, now)
        and state.nativeLease == nil
        and not (requestIntent.doorBashAsLastResort == true
            and SC.NativeActions and type(SC.NativeActions.doorBashTool) == "function"
            and SC.NativeActions.doorBashTool(actor) ~= nil)
    -- A remembered door can block one approach while another standing tile
    -- is reachable by an open entrance. Let the shared multi-goal search try.
    if multipleGoals then knownLockedRoom = false end
    if knownLockedRoom then
        -- A remembered door proves that edge is blocked, not that every
        -- entrance to the mission target's room is blocked. Expedition
        -- travel and following get a bounded detour search through other
        -- entrances before resting on room memory. Ordinary scavenging
        -- still skips the room.
        local detourActive = (requestIntent.followRecovery == true
                or requestIntent.doorBashAsLastResort == true
                or requestIntent.preferVerifiedPath == true)
            and (state.pathSearch ~= nil or state.path ~= nil
                or now >= (state.lockedRoomDetourRetryAt or 0))
        if not detourActive then
            rememberFailure(actor, state, sourceSquare, goalSquare,
                "path_blocked:door_locked", now, "locked_room_known")
            return false, "path_blocked:door_locked"
        end
        if state.pathSearch == nil and state.path == nil then
            state.lockedRoomDetourRetryAt = now + 30000
        end
    end
    if requestIntent.stalledReturnReceipt then
        local adopted, why = SC.Navigation._adoptStalledReturnRoute(
            actor, state, sourceSquare, goalSquare, requestIntent, now)
        if not adopted then return false, why end
    end
    SC.Navigation._breakRestartedNativeLease(actor, state, now)
    local failedMultiLevel = state.nativeLease ~= nil
        and state.nativeLease.affordance == "multi_level"
    if trace then trace:mark("nav.native_lease") end
    local leaseState, leaseStatus = maintainNativeLease(actor, state, goalSquare, now)
    if leaseState == "active" then return true, leaseStatus or "native_path_owned" end
    if leaseState == "failed" then
        if failedMultiLevel then
            SC.Navigation.noteMultiLevelFailure(state, goalSquare, leaseStatus)
            if leaseStatus == "path_blocked:door_locked"
                or tostring(leaseStatus):find("window_",1,true) then
                return true, "planning_stair_transition"
            end
        end
        local fromSquare = state.lastAttemptFrom or sourceSquare
        local toSquare = state.lastAttemptTo or goalSquare
        rememberFailure(actor, state, fromSquare, toSquare,
            leaseStatus or "native_path_failed", now, "native_edge_replan")
        -- Asking the engine again from a position the companion physically
        -- cannot leave will fail again. Once that has happened often enough
        -- with the companion not having moved at all, stop returning here and
        -- let the recovery ladder below do what it is for -- step aside, then
        -- escalate. Returning early is why a companion wedged in a chair
        -- replanned for twelve minutes without once trying to move sideways.
        if not SC.Navigation._noteNativeFailureStuck(actor, state, now) then
            return false, leaseStatus or "native_path_failed"
        end
        state.nativeRecoveryDue = true
        state.lastMovementReason = leaseStatus or "native_path_failed"
    elseif leaseState == "arrived" then
        SC.Navigation._clearNativeFailureStreak(state)
    end

    if not requestIntent.stalledReturnReceipt then
        local recovering, recoveryAccepted, recoveryStatus = recoverFromStuck(
            actor,
            state,
            goalSquare,
            movementMode,
            requestIntent,
            now
        )
        if recovering then
            return recoveryAccepted == true, recoveryStatus or "recovering"
        end

        local multiLevelHandled, multiLevelAccepted, multiLevelStatus =
            SC.Navigation._requestMultiLevelPath(
            actor, state, sourceSquare, goalSquare, requestIntent, now, service, token)
        if multiLevelHandled then return multiLevelAccepted, multiLevelStatus end
    end

    if trace then trace:mark("nav.reuse_or_repair_route") end
    local snapshot = requestIntent.snapshot
    local currentThreats = type(snapshot) == "table" and type(snapshot.stealthThreats) == "table"
        and #snapshot.stealthThreats
        or (type(snapshot) == "table" and type(snapshot.threats) == "table"
            and #snapshot.threats or 0)
    local rememberedThreat = type(snapshot) == "table"
        and type(snapshot.lastKnownDanger) == "table"
    local movingPathChanged = state.path and state.pathGoalSquare
        and isMovingTargetIntent(requestIntent)
        and not sameSquare(state.pathGoalSquare, goalSquare)
    local movingPathRepaired = movingPathChanged and tryRepairMovingPath(
        actor, state, sourceSquare, goalSquare, requestIntent, now)
    local pathGoalDrifted = state.path and state.pathGoalSquare
        and utility.distance(state.pathGoalSquare, goalSquare)
            >= goalResetDistance(requestIntent)
    if movingPathChanged and not movingPathRepaired and not pathGoalDrifted
        and utility.distance(actor, state.pathGoalSquare)
            <= goalResetDistance(requestIntent) + 0.75 then
        -- Near the old endpoint, a one-tile reversal/turn that cannot be safely
        -- appended is already material. Following the stale tail here creates the
        -- visible "one step back, one step forward" loop.
        pathGoalDrifted = true
    end
    if pathGoalDrifted then
        -- Follow targets commonly move by less than the reset threshold per AI
        -- update. Compare against the destination this route was actually built
        -- for so many small shifts cannot leave a companion following a stale
        -- path indefinitely.
        state.path = nil
        state.pathGoalSquare = nil
        state.pathSearch = nil
        state.pathIndex = 1
        state.nextRepathAt = 0
    elseif state.path and state.pathStealthAvoidance ~= requestIntent.stealthAvoidance then
        state.path = nil
        state.pathGoalSquare = nil
        state.pathSearch = nil
        state.pathIndex = 1
        state.nextRepathAt = 0
    elseif state.path and requestIntent.stealthAvoidance
        and (currentThreats > 0 or rememberedThreat)
        and now >= (state.nextStealthRepathAt or 0) then
        -- Moving zombies invalidate a previously safe corridor. A bounded refresh
        -- keeps stealth travel responsive without recomputing on every AI tick.
        state.path = nil
        state.pathGoalSquare = nil
        state.pathSearch = nil
        state.pathIndex = 1
        state.nextRepathAt = 0
    end

    if requestIntent.stalledReturnReceipt and state.path ~= requestIntent.stalledReturnReceipt.path then
        return false, "return_entry_proof_lost"
    end
    SC.Navigation._adoptInteractionRoute(actor, state, sourceSquare, goalSquare,
        requestIntent, now)
    if scavengeReceipt and not scavengeReceipt.used then
        -- The selector can try the next source without a second plan to this one.
        return SC.Navigation._rejectScavengeReceipt(scavengeReceipt, "receipt_not_adopted")
    end
    SC.Navigation._seedVerifiedRoute(actor, state, sourceSquare, goalSquare,
        requestIntent, now)
    if requestIntent.expeditionEntryPortal and requestIntent.expeditionEntryFrom
        and not state.path then return false, "site_entry_threshold_changed" end
    if not state.path and now >= (state.nextRepathAt or 0) then
        if trace then trace:mark("nav.plan_options") end
        local followRouting = Navigation._isFollowRouting(requestIntent)
        -- A moving formation goal values first response over route diversity. The
        -- old code waited for up to two optional alternatives after the primary
        -- route was already usable, adding several follow ticks of visible delay.
        local evaluateAlternatives = followRouting and not isMovingTargetIntent(requestIntent)
        local pathOptions = {
            actor = actor,
            action = requestIntent.action,
            urgent = requestIntent.urgent == true,
            emergency = requestIntent.emergency == true,
            survivalCritical = requestIntent.survivalCritical == true,
            snapshot = requestIntent.snapshot,
            blockedEdges = state.blockedEdges,
            blockedSquares = state.blockedSquares,
            routeMemory = state.routeMemory,
            now = now,
            vegetationScale = requestIntent.urgent == true
                and (utility.config("navigationEmergencyVegetationScale") or 0.2) or 1,
            -- Ordinary travel never enters active fire or a live trap. A
            -- survival-critical route may do so only at a deliberately large
            -- cost when topology finds no safe alternative.
            allowHazards = requestIntent.urgent == true,
        }
        if multipleGoals then pathOptions.goalSquares = requestIntent.goalCandidates end
        if requestIntent.expeditionEntryPortal then
            pathOptions.nodeBudget = 650
            pathOptions.squareAdmission = function(square)
                local _, _, floor = utility.position(square)
                local room, known = utility.call(square, "getRoom")
                return floor == 0 and known and room == nil
            end
        end
        if requestIntent.doorBashAsLastResort == true
            and requestIntent.draggingBody ~= true
            and SC.NativeActions
            and type(SC.NativeActions.doorBashTool) == "function" then
            if trace then trace:mark("nav.plan_bash_tool") end
            pathOptions.doorBashTool = SC.NativeActions.doorBashTool(actor)
            pathOptions.doorBashAsLastResort = pathOptions.doorBashTool ~= nil
            -- The normal incremental search may expire before exhausting a
            -- large outdoor component. A fully inspected nearby room with no
            -- ordinary entrance has already proved the last-resort case.
            if trace then trace:mark("nav.plan_sealed_room") end
            if state.pathSearch == nil
                and pathOptions.doorBashAsLastResort
                and SC.Navigation._sealedGoalRoomForBash(actor,
                    sourceSquare, goalSquare, pathOptions.doorBashTool) then
                pathOptions.allowDoorBash = true
                pathOptions.doorBashTargetRoom =
                    select(1, utility.call(goalSquare, "getRoom"))
            end
        end
        -- A companion dragging a body walks backwards through the stock
        -- grapple: no climbing, windows, stairs or slopes, doors only.
        if requestIntent.draggingBody == true then pathOptions.draggingBody = true end
        if requestIntent.workCampOnly == true then
            pathOptions.squareAdmission = function(square)
                return SC.Navigation._workSquareAdmitted(square, requestIntent)
            end
        end
        if requestIntent.homeCargoRoute == true and requestIntent.workCampOnly == true
            and requestIntent.workReach == true and (requestIntent.action == "move_to_base_storage"
                or requestIntent.action == "move_to_car_trunk") then
            pathOptions.homeCargoRoute = true
            pathOptions.nodeBudget = 1800
        end
        if requestIntent.stealthAvoidance then
            pathOptions.stealthAvoidance = true
            pathOptions.nodeBudget = utility.config("navigationStealthNodeBudget") or 320
            -- Score against a small refreshable overlay rather than the frozen
            -- request snapshot, so a threat that dies or leaves during this
            -- multi-frame search stops distorting the route (review 3.5).
            local overlay = buildStealthOverlay(requestIntent.snapshot)
            pathOptions.stealthOverlay = overlay
            pathOptions.squarePenalty = function(square)
                return stealthThreatPenalty(square, overlay)
            end
        end
        if trace then trace:mark("nav.plan_route_choice") end
        local stationaryRouting = SC.WorkRoutes.stationaryFastRouteRequested(requestIntent)
        if (followRouting or stationaryRouting or requestedWorkRouteKey ~= nil)
            and state.pathSearch == nil then
            local immediatePath, immediateReason, cachedEntry
            if requestIntent.formationMode == "trail"
                and type(requestIntent.followTrack) == "table" then
                if trace then trace:mark("nav.plan_follow_track") end
                immediatePath = SC.Navigation._followTrackRouteForRequest(
                    sourceSquare, goalSquare, requestIntent.followTrack, pathOptions)
                if immediatePath ~= nil then immediateReason = "player_track_route" end
            end
            if immediatePath == nil then
                if trace then trace:mark("nav.plan_fast_open_route") end
                if stationaryRouting then
                    pathOptions.maximumSteps = utility.config(
                        "navigationStationaryFastRouteMaximumSteps") or 24
                    SC.WorkRoutes.count("navigation.stationary-fast.lookups")
                end
                -- In a verified open-ground column, a moving teammate on a
                -- route square is traffic handled by tacticalStep, not a
                -- static reason to start a new A-star search every pulse.
                -- Keep ordinary routes and the planner's crowd costs intact.
                local columnFlow = requestIntent.formationMode == "open"
                    and requestIntent.formationShape == "column"
                local priorIgnoreLivingCrowds = pathOptions.ignoreLivingCrowds
                if columnFlow then pathOptions.ignoreLivingCrowds = true end
                immediatePath = SC.Navigation._fastOpenRouteForRequest(
                    sourceSquare, goalSquare, pathOptions)
                if columnFlow then
                    pathOptions.ignoreLivingCrowds = priorIgnoreLivingCrowds
                end
                if immediatePath ~= nil then
                    immediateReason = stationaryRouting
                        and "fast_stationary_route" or "fast_open_route"
                    if stationaryRouting then
                        SC.WorkRoutes.count("navigation.stationary-fast.hits")
                    end
                elseif stationaryRouting then
                    SC.WorkRoutes.count("navigation.stationary-fast.misses")
                end
            end
            if immediatePath == nil and requestedWorkRouteKey ~= nil then
                if trace then trace:mark("nav.plan_cached_work_route") end
                if multipleGoals and SC.WorkRoutes.storageRouteRequested(requestIntent) then
                    local endpoint, endpointKey
                    immediatePath, cachedEntry, endpoint, endpointKey = SC.WorkRoutes.lookupCandidates(
                        actor, sourceSquare, requestIntent.goalCandidates, requestIntent, pathOptions, now)
                    if immediatePath ~= nil then
                        goalSquare, requestedGoalSquare = endpoint, endpoint
                        requestIntent.targetSquare, requestIntent.requestedGoalSquare = endpoint, endpoint
                        state.goalSquare, state.multiGoalSelected = endpoint, endpoint
                        currentTargetSignature = routeTargetSignature(endpoint, requestIntent)
                        state.routeTargetSignature = currentTargetSignature
                        requestedWorkRouteKey = endpointKey
                        if state.lastApproachRequest then state.lastApproachRequest.goal = endpoint end
                    end
                elseif not multipleGoals then
                    immediatePath, cachedEntry = SC.WorkRoutes.lookup(
                        actor, sourceSquare, requestedWorkRouteKey, pathOptions, now)
                end
                if immediatePath ~= nil then immediateReason = "work_route_cache" end
            end
            if immediatePath ~= nil then
                if trace then trace:mark("nav.plan_install_route") end
                state.path = immediatePath
                state.pathDoorBashTool = nil
                state.pathFailure = nil
                state.pathGoalSquare = goalSquare
                state.pathStealthAvoidance = false
                state.pathEmergencyVegetation = false
                state.pathIndex = 2
                state.pathSearchHolding = nil
                state.pathReason = immediateReason
                state.activeWorkRoute = cachedEntry
                state.workRouteKey = requestedWorkRouteKey
                state.expandedNodes = 0
                state.lastPlanDurationMs = 0
                state.routeCandidateCount = 1
                state.routeSelectedIndex = 1
                state.routeSelectedScore = nil
                state.routeEvaluations = nil
                state.lastProgressAt = now
                state.nextRepathAt = now
                    + (utility.config("navigationRepathMs") or 900)
                state.routeReplanCount = (state.routeReplanCount or 0) + 1
                SC.Navigation._resetRouteProjection(state)
            end
        end
        -- Distant Follow, outdoor vehicle detours and engineRoute walks use
        -- the engine without spending a stationary Lua search first. The native
        -- lease below still owns live door, hazard, crowd and progress checks.
        if trace then trace:mark("nav.plan_engine_eligibility") end
        local longRangeEngine = not knownLockedRoom
            and not state.path and state.pathSearch == nil
            and SC.Navigation._followUsesEngine(requestIntent, sourceSquare, goalSquare,
                followRouting)
        if longRangeEngine then
            state.pathReason = "budget"
            state.pathFailure = {
                failureClass = "budget_exhausted", nativeFallbackAllowed = true, rejections = {},
            }
        end
        if not state.path and not longRangeEngine then
            if trace then trace:mark("nav.plan_prepare_search") end
            local planningGoal = goalSquare
        if state.pathSearch and state.pathSearch.route
            and tostring(state.pathSearch.route.startKey)
                == SC.Navigation._searchSourceIdentity(state, sourceSquare)
            and (utility.distance(state.pathSearch.route.goalSquare, goalSquare)
                    < goalResetDistance(requestIntent)
                or SC.Navigation._usefulPendingMovingSearchForRequest(
                    actor, state, goalSquare, requestIntent, now))
            and state.pathSearch.stealthAvoidance == (requestIntent.stealthAvoidance == true)
            and state.pathSearch.followRouting == (followRouting == true)
            and state.pathSearch.alternatives == (evaluateAlternatives == true) then
            planningGoal = state.pathSearch.route.goalSquare
        end
        -- Provisional advances and bounded crowd drift keep the original
        -- anchor. Ownership, goal and policy still participate in this key.
        local searchKey = SC.Navigation._searchSourceIdentity(state, sourceSquare) .. ">" .. tostring(squareKey(planningGoal))
            .. ":" .. tostring(requestIntent.stealthAvoidance == true)
            .. ":" .. tostring(followRouting == true)
            .. ":" .. tostring(evaluateAlternatives == true)
            .. (requestIntent.draggingBody == true and ":dragging_body" or "")
            .. (pathOptions.homeCargoRoute == true and ":home-cargo" or "")
        if not state.pathSearch or state.pathSearch.key ~= searchKey then
            state.provisionalAdvances = 0
            state.pathSearch = {
                key = searchKey,
                anchorKey = tostring(squareKey(sourceSquare)),
                route = newRouteSearchJob(sourceSquare, planningGoal, requestIntent.snapshot,
                    SC.Navigation._detourPathOptions(state, pathOptions,
                        sourceSquare, planningGoal),
                    evaluateAlternatives),
                startedAt = now,
                progressAt = now,
                activeStartedAt = followRouting and utility.activeNowMs() or nil,
                action = requestIntent.action,
                workCampOnly = requestIntent.workCampOnly == true,
                workReach = requestIntent.workReach == true,
                homeCargoRoute = pathOptions.homeCargoRoute == true,
                lastExpanded = 0,
                stealthAvoidance = requestIntent.stealthAvoidance == true,
                followRouting = followRouting == true,
                alternatives = evaluateAlternatives == true,
            }
            state.routeReplanCount = (state.routeReplanCount or 0) + 1
            state.pathSearchHolding = nil
            state.activeWorkRoute = nil
            SC.WorkRoutes.count("navigation.astar.started")
        end
        -- Only a frontier created with the actual camp admission may retain
        -- its longer trunk allowance. Reuse can revoke that proof, not grant
        -- it to an earlier ungated search through a later caller's flags.
        state.pathSearch.workCampOnly = state.pathSearch.workCampOnly == true
            and requestIntent.workCampOnly == true
        state.pathSearch.workReach = state.pathSearch.workReach == true
            and requestIntent.workReach == true
        -- Recheck on reuse as well: a later ordinary order cannot inherit a
        -- Home-only deadline from a retained frontier for these coordinates.
        state.pathSearch.homeFinalApproach = SC.Navigation._homeApproachSearchForRequest(
            actor, sourceSquare, requestedGoalSquare, goalSquare, requestIntent, planningGoal)
        -- A direct MoveForward pulse from the discarded route otherwise remains
        -- active while this Lua search yields. Acquire a stationary, posture-safe
        -- hold once per search; the first completed route can start immediately.
        -- An overdue search is closed as an exhausted budget so the engine
        -- pathfinder below may try the route (it sees a vehicle as a polygon,
        -- not as whole blocked tiles) instead of restarting the same search.
        if trace then trace:mark("nav.plan_hold_or_provisional_step") end
        local overdue = SC.Navigation._pathSearchOverdue(state.pathSearch, now)
        if not overdue then
            -- The discarded route's forward pulse is cancelled first and
            -- exactly once, which is what the hold is for; only a search that
            -- has already been quietened may start advancing. Without that
            -- order the stale vector and the new bearing would both be live
            -- on the frame the search begins.
            local quietened = state.pathSearchHolding == true
            local advanceX, advanceY, advanceSquare
            if quietened and not requestIntent.expeditionEntryPortal then
                advanceX, advanceY, advanceSquare = SC.Navigation._provisionalAdvance(
                    actor, state, planningGoal, requestIntent, now)
            end
            local advanced = false
            if advanceX ~= nil then
                advanced = utility.move(actor, requestIntent.mode or "walk", {
                    action = requestIntent.action,
                    dx = advanceX, dy = advanceY,
                    draggingBody = requestIntent.draggingBody,
                    continuousFollow = true,
                    continuousApproach = true,
                    continuousAimSquare = advanceSquare,
                    direct = true,
                    targetSquare = planningGoal,
                    snapshot = requestIntent.snapshot,
                    supervisorToken = requestIntent.supervisorToken,
                }) == true
            end
            if advanced then
                -- pathSearchHolding stays set: it records that this search's
                -- stale input was already cancelled, not that the actor is
                -- standing still. Clearing it would stop and start every pass.
                state.provisionalAdvances = (tonumber(state.provisionalAdvances) or 0) + 1
                state.provisionalMoving = true
                state.lastProgressAt = now
            else
                holdForPathSearch(actor, state)
            end
        end
        local requestedNodes = tonumber(pathOptions.nodeBudget)
            or utility.config("navigationNodeBudget") or 220
        local grantedNodes = requestedNodes
        local unitClaim
        if not overdue and SC.Performance and type(SC.Performance.claimUnits) == "function" then
            grantedNodes, unitClaim = SC.Performance.claimUnits(
                "navigation", requestedNodes, requestIntent.urgent == true, true)
        end
        if not overdue and grantedNodes <= 0 then
            if SC.Performance and type(SC.Performance.markYield) == "function" then
                SC.Performance.markYield("navigation", utility.idOf(actor), 0)
            end
            state.pathReason = "path_search_deferred"
            return true, "path_search_deferred"
        end
        if trace then trace:mark("nav.plan_search_slice") end
        local searchStarted = utility.nowMs()
        local searchStatus, path, reason, expanded, routeReport, usedNodes
        if overdue then
            state.pathSearch.route.failure = {
                failureClass = "budget_exhausted", nativeFallbackAllowed = true, rejections = {},
            }
            searchStatus, path, reason = "failed", nil, "budget"
            expanded, usedNodes = tonumber(state.pathSearch.lastExpanded) or 0, 0
        else
            searchStatus, path, reason, expanded, routeReport, usedNodes =
                resumeRouteSearch(state.pathSearch.route, grantedNodes)
        end
        if trace then trace:mark("nav.plan_publish_search") end
        local search = state.pathSearch
        local sliceProgress = SC.Navigation._noteSearchSliceProgress(search, expanded, usedNodes, now)
        if unitClaim and SC.Performance and type(SC.Performance.settleUnits) == "function" then
            -- Finishing pending edges or scoring a route can use zero new
            -- expansions while still doing real work. Charge one unit for that
            -- progress; the existing wall-clock slice and scheduler bound CPU.
            SC.Performance.settleUnits(unitClaim,
                math.max(tonumber(usedNodes) or 0, sliceProgress and 1 or 0))
        end
        if SC.Performance and type(SC.Performance.record) == "function" then
            SC.Performance.record("navigation", utility.idOf(actor),
                utility.nowMs() - searchStarted, usedNodes or 0, false)
        end
        SC.WorkRoutes.count("navigation.astar.nodes", tonumber(usedNodes) or 0)
        state.pathReason = reason
        state.pathSearchYieldReason = state.pathSearch.route.lastYieldReason
        state.expandedNodes = expanded
        if searchStatus == "pending" then
            SC.WorkRoutes.count("navigation.astar.yields")
            if SC.Performance and type(SC.Performance.markYield) == "function" then
                SC.Performance.markYield("navigation", utility.idOf(actor), usedNodes or 0)
            end
            if service and token and type(service.progress) == "function" then
                service.progress(token, "path_search:" .. tostring(expanded or 0), {
                    expanded = expanded, target = squareKey(planningGoal),
                })
            end
            return true, "path_searching"
        end

        local completedSearch = state.pathSearch and state.pathSearch.route or nil
        if requestIntent.expeditionEntryPortal and reason == "partial" then path = nil end
        state.lastSearchSliceBudgetMs = completedSearch and completedSearch.lastSliceBudgetMs
        state.lastSearchSliceBudgetReason = completedSearch and completedSearch.lastSliceBudgetReason
        local completedSearchStartedAt = state.pathSearch and state.pathSearch.startedAt or now
        state.pathSearch = nil
        state.pathSearchHolding = nil
        state.provisionalAdvances = 0
        state.lastProgressAt = now
        state.path = path
        state.pathDoorBashTool = path and completedSearch
            and completedSearch.pathOptions.allowDoorBash == true
            and completedSearch.pathOptions.doorBashTool or nil
        state.lastPlanDurationMs = math.max(0, now - completedSearchStartedAt)
        SC.WorkRoutes.count(path and "navigation.astar.completed"
            or "navigation.astar.failed")
        SC.Navigation._resetRouteProjection(state)
        -- `path and nil or fallback` always evaluates the fallback, because the
        -- middle operand is falsy: a successful route was recording a failure.
        if path ~= nil then
            state.pathFailure = nil
        else
            state.pathFailure = completedSearch and completedSearch.failure or {
                failureClass = reason == "budget" and "budget_exhausted" or "blocked_static",
                nativeFallbackAllowed = reason == "budget",
                rejections = {},
            }
        end
        -- The goal stays the real one: arriving at the end of a partial route
        -- is not arriving, so the next request plans the rest of the way.
        if reason == "budget" or reason == "partial" or reason == "unreachable" then
            SC.Navigation._noteBudgetFailure(state, planningGoal, now)
        elseif path ~= nil then
            SC.Navigation._clearBudgetFailures(state)
        end
        state.pathIsPartial = (path ~= nil and reason == "partial") or nil
        -- A multi-target search ends at the first reachable standing tile by
        -- walking cost. Make that endpoint the owned goal before the next
        -- requestAny pulse, or its old nearest-tile goal would discard the path.
        if path and not state.pathIsPartial and multipleGoals then
            local endpoint = path[#path]
            for _, candidate in ipairs(requestIntent.goalCandidates) do
                if sameSquare(endpoint, candidate) then
                    goalSquare = candidate
                    requestedGoalSquare = candidate
                    requestIntent.targetSquare = candidate
                    requestIntent.requestedGoalSquare = candidate
                    state.goalSquare = candidate
                    state.multiGoalSelected = candidate
                    currentTargetSignature = routeTargetSignature(candidate, requestIntent)
                    state.routeTargetSignature = currentTargetSignature
                    requestedWorkRouteKey = SC.WorkRoutes.key(actor, candidate,
                        requestIntent)
                    state.workRouteKey = requestedWorkRouteKey
                    if state.lastApproachRequest then
                        state.lastApproachRequest.goal = candidate
                    end
                    break
                end
            end
        end
        state.pathGoalSquare = path and planningGoal or nil
        if path and not state.pathIsPartial and multipleGoals then
            state.pathGoalSquare = goalSquare
        end
        state.pathStealthAvoidance = requestIntent.stealthAvoidance
        state.stealthRouteExposure = path and routeReport
            and routeReport.selectedDanger or nil
        state.nextStealthRepathAt = requestIntent.stealthAvoidance
            and now + (utility.config("navigationStealthRepathMs") or 1800) or nil
        state.pathEmergencyVegetation = requestIntent.urgent == true and routeReport
            and routeReport.selectedEmergencyVegetation == true
        state.pathIndex = path and 2 or 1
        state.routeCandidateCount = routeReport and routeReport.candidateCount or (path and 1 or 0)
        state.routeSelectedIndex = routeReport and routeReport.selectedOriginalIndex or 1
        state.routeSelectedScore = routeReport and routeReport.selectedScore or nil
        state.routeEvaluations = routeReport and routeReport.routes or nil
        state.nextRepathAt = now + (utility.config("navigationRepathMs") or 900)
        SC.Navigation._joinCompletedSearchPath(actor, state, sourceSquare,
            completedSearch, requestIntent, now)
        end
    end

    if trace then trace:mark("nav.project_and_check_step") end
    local nextSquare, afterSquare
    -- A projected turn can discard a proof while the actor is physically
    -- entering its next tile. Verified shelter progress follows real squares.
    if state.path and not (returnReceipt and returnReceipt.shelterPause) then
        SC.Navigation._correctRouteProjectionForTests(actor, state, sourceSquare, requestIntent, now)
    end
    if state.path then
        if returnReceipt and returnReceipt.shelterPause
            and not SC.Navigation._advanceShelterCursor(state, sourceSquare) then
            return false, "shelter_route_changed"
        end
        while state.pathIndex <= #state.path and sameSquare(sourceSquare, state.path[state.pathIndex]) do
            state.pathIndex = state.pathIndex + 1
            SC.Navigation._resetRouteProjection(state)
        end
        nextSquare = state.path[state.pathIndex]
        afterSquare = state.path[state.pathIndex + 1]
        if nextSquare and not adjacentStep(sourceSquare, nextSquare,
                requestIntent.draggingBody == true)
            and not (returnReceipt and returnReceipt.shelterPause)
            and tryReusePathSuffix(actor, state, sourceSquare, requestIntent, now) then
            while state.pathIndex <= #state.path
                and sameSquare(sourceSquare, state.path[state.pathIndex]) do
                state.pathIndex = state.pathIndex + 1
            end
            nextSquare = state.path[state.pathIndex]
            afterSquare = state.path[state.pathIndex + 1]
        end
        if nextSquare and not adjacentStep(sourceSquare, nextSquare,
                requestIntent.draggingBody == true) then
            -- A native local detour can move the actor off the Lua path while
            -- clearing a collision capsule. Discard that stale edge instead of
            -- issuing a non-adjacent manual step through world geometry.
            SC.NavTraffic.releaseStep(state, actor)
            state.path = nil
            state.pathGoalSquare = nil
            state.pathSearch = nil
            state.pathIndex = 1
            state.nextRepathAt = 0
            nextSquare, afterSquare = nil, nil
            requestIntent.pathSearchReason = "path_deviation"
        end
    end
    if returnReceipt and returnReceipt.shelterPause then
        if state.path ~= returnReceipt.path then return false, "shelter_route_changed" end
        if nextSquare then
            local x, y, z = utility.position(nextSquare)
            if x == nil or utility.gridSquare(x, y, z) ~= nextSquare then
                return false, "shelter_route_unloaded"
            end
            if sourceSquare ~= state.path[state.pathIndex - 1] then
                -- A diagonal walk can briefly touch the neighboring tile.
                -- Rejoin only over open ground, under the step rule the route
                -- was proved with: a leader escaping from inside the hazard
                -- may rejoin while still inside it, never moving back in.
                local _, edge = barrierBetween(sourceSquare, nextSquare)
                if edge ~= "open" and edge ~= "diagonal" then return false, "shelter_route_changed" end
                local path = { sourceSquare, nextSquare }
                -- Judge the drift off the route as well as the step back.
                if not SC.ExpeditionRoute.escapeRouteAllowed(returnReceipt.hazard,
                    { state.path[state.pathIndex - 1] or sourceSquare, sourceSquare, nextSquare },
                    state.path[1]) then
                    return false, "shelter_route_crosses_hazard"
                end
                local valid, reason = SC.WorkRoutes.validateReceiptPath(path, sourceSquare, nextSquare, {
                    actor = actor, blockedEdges = state.blockedEdges, blockedSquares = state.blockedSquares,
                    routeMemory = state.routeMemory, now = now, allowHazards = false, vegetationScale = 1,
                })
                if not valid then return false, reason or "shelter_route_changed" end
            end
        end
    end

    -- Cached coordinates remain candidates: the route service re-runs full
    -- topology and policy immediately before every retained edge.
    if nextSquare and state.activeWorkRoute then
        local stillPassable, changedReason = SC.WorkRoutes.validateNext(
            actor, state, sourceSquare, nextSquare, goalSquare, requestIntent, now)
        if stillPassable ~= true then
            SC.NavTraffic.releaseStep(state, actor)
            SC.Navigation._releaseChokeForRequest(state, actor)
            state.path, state.pathGoalSquare, state.pathSearch = nil, nil, nil
            state.pathIndex, state.nextRepathAt = 1, 0
            state.activeWorkRoute = nil
            state.pathSearchHolding = nil
            state.pathReason = "work_route_changed:"
                .. tostring(changedReason or "route_edge_changed")
            recordMovement(actor, "work_route_changed", {
                status = changedReason or "route_edge_changed",
                targetSquare = goalSquare, nextSquare = nextSquare,
            })
            if not holdForPathSearch(actor, state) then
                return false, "work_route_stop_rejected"
            end
            return true, "work_route_changed"
        end
    end
    if poorSight(actor, sourceSquare, nextSquare or goalSquare, afterSquare, requestIntent) then
        state.weaponReadyUntil = now + (utility.config("navigationWeaponReadyHoldMs") or 1200)
    end
    -- Continuous approaches cross several room edges without a tactical
    -- pause. Raising the weapon here puts a local-player companion into
    -- PlayerAimState; it can stop at a clear door and trigger an "unknown"
    -- stuck recovery. A threat decision takes ownership and aims separately.
    requestIntent.weaponReady = requestIntent.draggingBody ~= true
        and requestIntent.continuousApproach ~= true
        and not insideSecureBase(actor, requestIntent.snapshot)
        and now < (state.weaponReadyUntil or 0)
    if requestIntent.weaponReady and requestIntent.mode == "run" then requestIntent.mode = "walk" end

    local emergencyBushStep = requestIntent.urgent == true
        and (squareHasBush(sourceSquare) or squareHasBush(nextSquare))
    if emergencyBushStep then
        requestIntent.emergencyVegetation = true
        requestIntent.weaponReady = false
        requestIntent.mode = "walk"
    end

    if not nextSquare then
        if requestIntent.stalledReturnReceipt then return false, "return_entry_proof_lost" end
        if requestIntent.pathSearchReason == "path_deviation" then
            state.pathIsPartial, state.pathFailure = nil, nil
            if not holdForPathSearch(actor, state) then
                return false, "path_deviation_stop_rejected"
            end
            return true, "path_deviation_replan"
        end
        -- A partial route is a promise of more planning, not a destination.
        -- Walking to its end left the exhausted table in place, and the planning
        -- gate requires `not state.path`, so no new search could start and the
        -- request fell through to terminal handling -- reporting a perfectly
        -- reachable goal as blocked after the companion had done exactly what
        -- the partial route asked of it. Clear it and plan the rest from where
        -- it actually got to. A search that then gains nothing fails for real,
        -- which is what ends the sequence.
        if state.pathIsPartial == true then
            state.path, state.pathIndex = nil, 1
            state.pathIsPartial, state.pathGoalSquare = nil, nil
            state.pathFailure, state.nextRepathAt = nil, 0
            SC.Navigation._resetRouteProjection(state)
            recordMovement(actor, "partial_route_continues", {
                status = "partial",
                targetSquare = goalSquare,
                detail = state.pathReason,
            })
            return true, "partial_route_continues"
        end
        -- Native pathing is a deliberate fallback for an exhausted bounded
        -- search or an edge which specifically needs the engine. A proven
        -- static/policy failure must not become an opaque engine path.
        local failure = state.pathFailure
        local allowNative = not knownLockedRoom
            and not requestIntent.expeditionEntryPortal
            and requestIntent.workCampOnly ~= true and (state.pathReason == "budget"
            or sameSquare(sourceSquare, goalSquare)
            or (type(failure) == "table" and failure.nativeFallbackAllowed == true)
            or requestIntent.nativeAffordance ~= nil)
        if not allowNative then
            local failureClass = type(failure) == "table" and failure.failureClass
                or "blocked_static"
            state.nextRepathAt = now
                + (utility.config("navigationTerminalRetryMs") or 8000)
            recordMovement(actor, "path_terminal", {
                status = failureClass,
                targetSquare = goalSquare,
                detail = state.pathReason,
            })
            return false, "path_blocked:" .. tostring(failureClass)
        end
        requestIntent.action = requestIntent.action or "path"
        requestIntent.targetSquare = goalSquare
        requestIntent.enginePath = true
        requestIntent.pathSearchReason = state.pathReason
        requestIntent.nextSquare = goalSquare
        state.lastAttemptFrom, state.lastAttemptTo = sourceSquare, goalSquare
        if trace then trace:mark("nav.submit_native_path") end
        local moved, movementReason = utility.move(actor, requestIntent.mode, requestIntent)
        state.lastMovementReason = movementReason
        if not moved then
            if SC.Navigation._waitingForVisualResult(movementReason) then return true, "waiting_for_visual_result" end
            if SC.Navigation._scheduleNativeRetryForRequest(
                state, goalSquare, movementReason, now) then
                return true, "native_verification_retry"
            end
            rememberFailure(actor, state, sourceSquare, goalSquare,
                movementReason or "engine_path_rejected", now, "engine_replan")
            return false, "engine_path_rejected"
        end
        SC.WorkRoutes.noteFirstMotion(actor, state, now, "engine_path")
        if service and token then
            if token.phase == "recovering" and type(service.transition) == "function" then
                service.transition(token, "approaching", { strategy = "engine_path" })
            end
            if type(service.progress) == "function" then
                service.progress(token, "move:" .. tostring(squareKey(sourceSquare))
                    .. ">" .. tostring(squareKey(goalSquare)), {
                        strategy = "engine_path",
                    })
            end
        end
        beginNativeLease(state, { goalSquare }, sourceSquare, goalSquare,
            goalSquare, now, "engine_goal", false,
            isMovingTargetIntent(requestIntent), nil, actor, requestIntent)
        return true, "engine_path"
    end

    if trace then trace:mark("nav.validate_live_edge") end
    local barrier, kind = barrierBetween(sourceSquare, nextSquare)
    -- Recheck a retained edge against the hauling policy before any traversal
    -- action. A route cached before the grab, or a changed window/door, must
    -- never make a worker climb while holding a corpse.
    if requestIntent.draggingBody == true then
        local permitted, dragReason = SC.Navigation.dragEdgeAllowed(
            actor, sourceSquare, nextSquare, now)
        if permitted ~= true then
            rememberFailure(actor, state, sourceSquare, nextSquare,
                dragReason or "drag_edge_blocked", now, "drag_route_replan")
            return false, dragReason or "drag_edge_blocked"
        end
    end
    if requestIntent.workCampOnly == true
        and not SC.Navigation._workSquareAdmitted(nextSquare, requestIntent) then
        state.path, state.pathGoalSquare, state.pathSearch = nil, nil, nil
        return false, "work_path_outside_camp"
    end
    if kind == "open" then
        local edge = SC.Navigation.edgeAffordance(sourceSquare, nextSquare)
        if edge and edge.kind == "slope" then kind = "slope" end
    end
    if kind == "diagonal" then
        local diagonal = SC.Topology and type(SC.Topology.classifyEdge) == "function"
            and SC.Topology.classifyEdge(actor, sourceSquare, nextSquare, {
                blockedEdges = state.blockedEdges,
                blockedSquares = state.blockedSquares,
                routeMemory = state.routeMemory,
                now = now,
                allowHazards = requestIntent.urgent == true,
            }) or nil
        if not diagonal or diagonal.traversable ~= true
            or diagonal.affordance ~= "diagonal_open" then
            rememberFailure(actor, state, sourceSquare, nextSquare,
                "diagonal_corner", now, "map_replan")
            return false, "diagonal_corner"
        end
        -- Execution can use the ordinary normalized MoveForward vector once the
        -- topology service has proved the whole corner clear.
        barrier, kind = nil, "open"
        requestIntent.diagonalStep = true
    end
    local passageAccepted, passageStatus = SC.Navigation._ensureGroupPassageForRequest(
        actor, state, sourceSquare, nextSquare, kind, requestIntent, now)
    if passageAccepted ~= true then
        -- `x == false and false or true` always yields true, because the middle
        -- operand is itself false. The helper is deliberately tri-state -- true
        -- admits, nil is a successful hold, false means the stop could not be
        -- established -- and a genuine failure was being reported as accepted
        -- work. Same Lua pitfall as the pathFailure expression, different site.
        return passageAccepted ~= false,
            passageStatus or "holding_group_passage"
    end
    if kind == "door" then
        if not barrier then return false, "missing_door" end
        if SC.Topology.objectLocked(barrier) and not objectOpen(barrier)
            and not SC.Topology.actorCanUnlock(actor, barrier, sourceSquare)
            and state.pathDoorBashTool ~= nil then
            local started, status = SC.Navigation._beginDoorBashForRequest(
                actor, state, barrier, sourceSquare, now, requestIntent)
            if not started then
                rememberFailure(actor, state, sourceSquare, nextSquare,
                    status, now, "door_bash_replan")
                return false, status
            end
            return true, status
        end
        local canCross, status = handleDoor(actor, state, barrier, sourceSquare, nextSquare, now)
        if canCross == false then
            rememberFailure(actor, state, sourceSquare, nextSquare, status, now, "door_replan")
            return false, status
        elseif canCross == nil then
            return true, status
        end
    elseif kind == "window" then
        if not barrier then return false, "missing_window" end
        local canCross, status = handleWindow(actor, state, barrier, sourceSquare, nextSquare, now, requestIntent)
        if canCross == false then
            rememberFailure(actor, state, sourceSquare, nextSquare, status, now, "window_replan")
            return false, status
        end
        return true, status
    elseif kind == "window_frame" then
        if not barrier then return false, "missing_window_frame" end
        local canCross, status = handleWindowFrame(
            actor, barrier, sourceSquare, nextSquare, now, requestIntent)
        if canCross == false then
            rememberFailure(actor, state, sourceSquare, nextSquare, status, now, "window_frame_replan")
            return false, status
        end
        return true, status
    elseif kind == "blocked" or kind == "invalid" then
        rememberFailure(actor, state, sourceSquare, nextSquare, "edge_blocked", now, "map_replan")
        return false, "edge_blocked"
    end

    if kind == "fence" and utility.companionTallFenceBlock and SC.Topology
        and SC.Topology.fenceHeight and SC.Topology.fenceHeight(barrier, sourceSquare, nextSquare) == "tall" then
        local blocked = utility.companionTallFenceBlock(actor, now)
        if blocked then
            rememberFailure(actor, state, sourceSquare, nextSquare, blocked, now)
            return false, blocked
        end
    end

    local tacticalAccepted, tacticalStatus = tacticalStep(
        actor, state, sourceSquare, nextSquare, afterSquare, kind, requestIntent, now
    )
    if tacticalAccepted == false then return false, tacticalStatus end
    if tacticalAccepted == nil then return true, tacticalStatus end
    if kind == "door" or kind == "fence" then
        local aligned, alignmentStatus = alignDoorApproach(
            actor, sourceSquare, nextSquare, requestIntent, kind, state)
        if aligned == false then
            rememberFailure(actor, state, sourceSquare, nextSquare,
                alignmentStatus or (kind .. "_approach_rejected"), now,
                kind .. "_alignment_replan")
            return false, alignmentStatus or (kind .. "_approach_rejected")
        elseif aligned == nil then
            return true, alignmentStatus or ("aligning_" .. kind .. "_approach")
        end
    end
    if kind == "fence" then
        local climbed, climbStatus = SC.Navigation._handleFenceForRequest(
            actor, barrier, sourceSquare, nextSquare, requestIntent)
        if climbed ~= true then
            rememberFailure(actor, state, sourceSquare, nextSquare,
                climbStatus or "fence_climb_rejected", now, "fence_replan")
            return false, climbStatus or "fence_climb_rejected"
        end
        return true, climbStatus
    end
    configureTacticalRetreat(actor, sourceSquare, nextSquare, afterSquare, kind, requestIntent)

    if trace then trace:mark("nav.scan_crowd") end
    local blocker = (not requestIntent.urgent
            or requestIntent.action == "combat_approach")
        and personalSpaceBlocker(actor, nextSquare, requestIntent.snapshot) or nil
    local crowdChoke = kind == "door" or kind == "fence"
        or kind == "stairs" or kind == "slope"
    local blockerType = blocker and (utility.isCompanion(blocker)
        and "companion_crowd" or "player_crowd") or nil
    if not blocker then blocker, blockerType = utility.movingBlocker(nextSquare, actor, { swept = true }) end
    if blocker then
        if trace then trace:mark("nav.crowd_recovery") end
        if state.yieldBlocker ~= blocker or state.yieldSquare ~= nextSquare then
            state.yieldBlocker = blocker
            state.yieldSince = now
            state.yieldSquare, state.triedCrowdClearance = nextSquare, nil
            recordMovement(actor, "traffic_blocked", {
                blocker = blockerType, nextSquare = nextSquare,
                status = "blocked_by:" .. tostring(utility.idOf(blocker)),
            })
        end
        local waited = now - (state.yieldSince or now)
        local forced = state.forcedYieldFor
        local forcedActive = forced == blocker and not utility.isDead(forced)
            and utility.sameFloor(actor, forced)
            and utility.distanceSq(actor, forced) <= 9
        if forcedActive then
            state.yieldBlocker = forced
            if lateralYield(actor, state, sourceSquare, nextSquare, requestIntent, now) then
                recordMovement(actor, "forced_yield", {
                    status = "yielded_for:" .. tostring(utility.idOf(forced)),
                    nextSquare = nextSquare,
                })
                state.forcedYieldFor = nil
                return true, "yielding_to_higher_priority"
            end
            if not utility.stop(actor) then return false, "forced_yield_stop_rejected" end
            return true, "holding_forced_yield"
        elseif forced then
            state.forcedYieldFor = nil
        end
        local companionBlocker = utility.isCompanion(blocker)
        local ownRightOfWay = companionBlocker and hasRightOfWay(actor, requestIntent, blocker)
        if ownRightOfWay and SC.NavTraffic.pollYield(actor, now, requestIntent.snapshot) then
            if not utility.stop(actor) then return false, "traffic_priority_stop_rejected" end
            return true, "waiting_for_companion_clearance"
        end
        local yieldAfter = utility.config("navigationYieldMs") or 900
        if blockerType == "player_crowd" and waited >= yieldAfter
            and utility.sameSquare(blocker, nextSquare) then
            -- The route planner only charges a modest crowd cost, so it can
            -- repeatedly choose the shortest route through a player who is
            -- standing still. Temporarily exclude that tile and search for a
            -- real way around; the memory clears as soon as the player moves.
            SC.Navigation.rememberCrowdedSquare(state, blocker, nextSquare, now)
            state.path, state.pathGoalSquare, state.pathSearch = nil, nil, nil
            state.pathIndex, state.nextRepathAt = 1, 0
            if not utility.stop(actor) then return false, "player_crowd_stop_rejected" end
            return true, "rerouting_around_player"
        end
        -- In open terrain the moving actor first steps around silently. A spoken
        -- "move" request is appropriate only after that failed, while a true
        -- door/fence/stair choke may request clearance sooner.
        if ownRightOfWay and not crowdChoke and waited >= yieldAfter
            and lateralYield(actor, state, sourceSquare, nextSquare, requestIntent, now) then
            SC.Navigation.rememberCrowdedSquare(state, blocker, nextSquare, now)
            recordMovement(actor, "silent_lateral_avoidance", {
                blocker = blockerType, nextSquare = nextSquare,
                status = "avoided:" .. tostring(utility.idOf(blocker)),
            })
            return true, "yielding_personal_space"
        end
        local requestAfter = crowdChoke
            and (utility.config("navigationChokeCrowdRequestMs") or 350)
            or (utility.config("navigationCrowdRequestMs") or 1400)
        -- A delayed decision may first see this occupied square after the
        -- deadlock deadline. Give the priority worker one clearance attempt
        -- in that case, then fall back to the normal detour if it still fails.
        if ownRightOfWay and waited >= requestAfter and (not state.triedCrowdClearance
            or waited < (utility.config("navigationTrafficDeadlockMs") or 2200)) then
            state.triedCrowdClearance = true
            local otherState = stateFor(blocker)
            if otherState.forcedYieldFor ~= actor then
                local clearance = SC.Navigation._crowdClearanceSquareForRequest(blocker, actor, nextSquare,
                    requestIntent.snapshot, not crowdChoke)
                if clearance then
                    local session, started = SC.NavTraffic.beginYield(actor, blocker,
                        state, otherState, clearance, nextSquare, requestIntent, now, not crowdChoke)
                    if session and started and SC.Banter and type(SC.Banter.crowdYield) == "function" then
                        pcall(SC.Banter.crowdYield, actor, blocker, now)
                    end
                    recordMovement(actor, "yield_requested", {
                        status = "asked:" .. tostring(utility.idOf(blocker)),
                        nextSquare = nextSquare,
                    })
                    recordMovement(blocker, "yield_received", {
                        status = "requested_by:" .. tostring(utility.idOf(actor)),
                    })
                end
            end
            if not utility.stop(actor) then return false, "traffic_priority_stop_rejected" end
            return true, "waiting_for_companion_yield"
        end
        if waited >= yieldAfter
            and lateralYield(actor, state, sourceSquare, nextSquare, requestIntent, now) then
            SC.Navigation.rememberCrowdedSquare(state, blocker, nextSquare, now)
            blacklistEdge(state, sourceSquare, nextSquare, blockerType, blocker, now,
                "dynamic_square", "high")
            recordBlocker(actor, state, blockerType, blocker, nextSquare, nil,
                "lateral_yield", now, "dynamic_square", "high")
            return true, "yielding_personal_space"
        end
        if waited >= (utility.config("navigationTrafficDeadlockMs") or 2200)
            and SC.Navigation.rememberCrowdedSquare(state, blocker, nextSquare, now) then
            state.path, state.pathGoalSquare, state.pathSearch = nil, nil, nil
            state.pathIndex, state.nextRepathAt = 1, 0
            if not utility.stop(actor) then return false, "crowd_detour_stop_rejected" end
            return true, "rerouting_around_crowd"
        end
        if not utility.stop(actor) then return false, "personal_space_stop_rejected" end
        return true, "holding_personal_space"
    end
    if trace then trace:mark("nav.prepare_motion") end
    SC.NavTraffic.pollYield(actor, now, requestIntent.snapshot)
    if SC.Banter and type(SC.Banter.crowdYieldClear) == "function" then
        pcall(SC.Banter.crowdYieldClear, actor, now)
    end
    state.yieldSince = nil
    state.yieldBlocker = nil
    state.yieldSquare, state.triedCrowdClearance = nil, nil
    state.forcedYieldFor = nil
    if not requestIntent.urgent and not reserveStep(nextSquare, actor, state, requestIntent, now) then
        if not utility.stop(actor) then return false, "right_of_way_stop_rejected" end
        return true, "yielding_right_of_way"
    end

    requestIntent.action = requestIntent.action or "move"
    requestIntent.nextSquare = nextSquare
    requestIntent.direction = directionBetween(sourceSquare, nextSquare)
    requestIntent.path = state.path
    requestIntent.pathIndex = state.pathIndex
    local nextDistance = utility.distance(actor, nextSquare)
    if nextDistance <= (utility.config("navigationMicroDistance") or 1.45)
        and not utility.edgeBlocked(sourceSquare, nextSquare) and kind == "open" then
        requestIntent.direct = true
        requestIntent.collisionValidated = true
    else
        requestIntent.direct = false
    end
    if kind == "open" and (squareNearTree(sourceSquare) or squareNearTree(nextSquare)
        or squareNearVehicle(sourceSquare) or squareNearVehicle(nextSquare)) then
        -- Let Build 42's path behavior steer the collision capsule through the
        -- remaining clearance instead of manually pushing toward the tile centre.
        requestIntent.direct = false
        requestIntent.enginePath = true
        requestIntent.vegetationClearance = squareNearTree(sourceSquare)
            or squareNearTree(nextSquare)
        requestIntent.vehicleClearance = squareNearVehicle(sourceSquare)
            or squareNearVehicle(nextSquare)
    end
    if kind == "open" and SC.Navigation._directStallNeedsNativeEdgeForTests(
            state, goalSquare, now, sourceSquare, nextSquare) then
        requestIntent.direct = false
        requestIntent.enginePath = true
        requestIntent.directStallFallback = true
    end
    if kind == "open" and requestIntent.direct == true
        and requestIntent.enginePath ~= true then
        local aimX, aimY, aimSquare = SC.Navigation._continuousFollowVectorForRequest(
            actor, state, sourceSquare, requestIntent)
        if aimX ~= nil then
            requestIntent.dx, requestIntent.dy = aimX, aimY
            requestIntent.continuousFollow = true
            requestIntent.continuousAimSquare = aimSquare
        end
        -- Every ordinary step on open ground turns on the move, not only
        -- blended follow steps. A plain tile step used the 37-degree
        -- stop-and-turn, so a companion walking to a sink or a container
        -- stopped and turned at every bend of an indoor route. Doorways,
        -- windows, stairs and tactical moves keep their own alignment.
        requestIntent.continuousFollow = true
    end
    if now > (tonumber(state.openDoorDirectUntil) or 0) then
        state.openDoorDirectKey = nil
        state.openDoorDirectUntil = nil
    end
    local openDoorFallback = kind == "door" and objectOpen(barrier)
        and state.openDoorDirectKey == edgeKey(sourceSquare, nextSquare)
        and now <= (tonumber(state.openDoorDirectUntil) or 0)
    if openDoorFallback then
        requestIntent.direct = true
        requestIntent.collisionValidated = true
        requestIntent.openDoorFallback = true
        requestIntent.enginePath = nil
        requestIntent.nativeAffordance = nil
    elseif kind == "door" or kind == "stairs" or kind == "slope" or kind == "fence" then
        -- Once Lua has approved the affordance and any explicit door action,
        -- let PathFindBehavior2 own the complete collision capsule transition.
        -- Reclaiming it as a one-tile MoveForward step is what caused doorway,
        -- stair and fence oscillation in earlier playtests.
        requestIntent.direct = false
        requestIntent.enginePath = true
        requestIntent.nativeAffordance = kind
    end
    if emergencyBushStep then
        -- Build 42 owns collision, slowdown and bush animation for this edge.
        -- Tactical strafe resumes automatically after both squares are clear.
        requestIntent.direct = false
        requestIntent.enginePath = true
        requestIntent.vegetationClearance = true
    end
    if SC.BaseLife and SC.BaseLife.watchMovementPermitted
        and not SC.BaseLife.watchMovementPermitted(actor, nextSquare, requestIntent) then
        utility.stop(actor)
        return false, "watch_indoor_duty"
    end
    state.lastAttemptFrom, state.lastAttemptTo = sourceSquare, nextSquare
    if trace then trace:mark("nav.submit_step") end
    local moved, movementReason = utility.move(actor, requestIntent.mode, requestIntent)
    state.lastMovementReason = movementReason
    if requestIntent.enginePath ~= true then
        Navigation._noteDirectMotionCommand(state, now, moved, movementReason)
    end
    if not moved then
        if SC.Navigation._waitingForVisualResult(movementReason) then return true, "waiting_for_visual_result" end
        if requestIntent.enginePath == true
            and SC.Navigation._scheduleNativeRetryForRequest(
                state, nextSquare, movementReason, now) then
            return true, "native_verification_retry"
        end
        rememberFailure(actor, state, sourceSquare, nextSquare,
            movementReason or "movement_rejected", now, "direct_replan")
        return false, "movement_rejected"
    end
    SC.WorkRoutes.noteFirstMotion(actor, state, now, state.pathReason or "route_step")
    if service and token then
        if token.phase == "recovering" and type(service.transition) == "function" then
            service.transition(token, "approaching", { strategy = "route_step" })
        end
        if type(service.progress) == "function" then
            service.progress(token, "move:" .. tostring(squareKey(sourceSquare))
                .. ">" .. tostring(squareKey(nextSquare)), {
                    strategy = requestIntent.enginePath == true and "native_edge" or "direct",
                })
        end
    end
    if requestIntent.enginePath == true then
        if requestIntent.directStallFallback == true then
            state.directStallNativeGoalKey = nil
            state.directStallNativeUntil = nil
            state.directStallNativeEdgeKey = nil
        end
        beginNativeLease(state, { nextSquare }, sourceSquare, nextSquare,
            goalSquare, now, requestIntent.vegetationClearance
                and "vegetation_corridor"
                or requestIntent.vehicleClearance and "vehicle_corridor"
                or "native_edge", false,
            isMovingTargetIntent(requestIntent), requestIntent.nativeAffordance,
            actor, requestIntent)
        SC.NavTraffic.extendChoke(state, actor, state.nativeLease and state.nativeLease.expires)
    end
    return true, "moving"
end

local function approachScore(actor, square, options)
    local utility = U()
    local score = utility.distance(actor, square)
    local blocker = utility.movingBlocker(square, actor)
    if blocker then score = score + (utility.config("navigationCrowdPenalty") or 9) end
    -- A storage or water source on a room boundary can offer a standing tile
    -- in the next room. Euclidean distance then favours the tile across the
    -- wall even though the usable door is at the other end of the room.
    if type(options) == "table" and options.object ~= nil then
        local actorSquare = utility.squareOf(actor)
        local actorRoom = actorSquare and select(1, utility.call(actorSquare, "getRoom"))
        local goalRoom = select(1, utility.call(square, "getRoom"))
        if actorRoom ~= nil and goalRoom ~= nil and actorRoom ~= goalRoom then
            score = score + 6
        end
    end
    if type(options) == "table" and options.stealthAvoidance == true then
        score = score + stealthThreatPenalty(square, options.snapshot)
    end
    return score
end

local function directInteractionEdge(actor, square, centre)
    local object, kind = barrierBetween(square, centre)
    if kind == "open" then return true end
    -- An open door is clear line-of-contact. Closed doors, walls, windows and
    -- fences are traversal boundaries, not valid positions from which to use an
    -- object on the other side.
    return kind == "door" and object ~= nil and objectOpen(object) == true
end

-- A looter who stops on either side of a door holds up the whole squad. When
-- the object has another usable side, stand there instead. Keep doorway tiles
-- as a fallback for cramped rooms where they are the only real use position.
function Navigation.doorThresholdSquare(square)
    local utility = U()
    local x, y, z = utility.position(square)
    if x == nil then return false end
    for direction = 1, 4 do
        local dx = direction == 1 and -1 or direction == 2 and 1 or 0
        local dy = direction == 3 and -1 or direction == 4 and 1 or 0
        local neighbor = utility.gridSquare(x + dx, y + dy, z)
        if neighbor ~= nil then
            local _, kind = barrierBetween(square, neighbor)
            if kind == "door" then return true end
        end
    end
    return false
end

-- Return human-usable positions around a world object/square. Fixed world
-- interactions can request cardinal, line-of-contact candidates so a nearby
-- square across a wall is never mistaken for a usable side of the object.
function Navigation.interactionTargets(actor, objectOrSquare, options)
    local utility = U()
    options = type(options) == "table" and options or {}
    local centre = utility.interactionCentre(objectOrSquare)
    if centre == nil then return {} end
    local x, y, z = utility.position(centre)
    if x == nil then return {} end
    local candidates, seen = {}, {}
    local offsets = {
        { -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 },
        { -1, -1 }, { 1, -1 }, { -1, 1 }, { 1, 1 },
    }
    for _, offset in ipairs(offsets) do
        local square = utility.gridSquare(x + offset[1], y + offset[2], z)
        local key = square and squareKey(square) or nil
        local cardinal = math.abs(offset[1]) + math.abs(offset[2]) == 1
        local interactionEdgeClear = square ~= nil
            and (options.cardinalOnly ~= true or cardinal)
        if interactionEdgeClear and cardinal then
            if options.requireDirectAccess == true then
                interactionEdgeClear = directInteractionEdge(actor, square, centre)
            else
                interactionEdgeClear = not utility.edgeBlocked(square, centre)
            end
        elseif interactionEdgeClear and options.requireDirectAccess == true then
            -- A player can use a corner counter diagonally when both complete
            -- cardinal decompositions around that corner are open. Requiring
            -- all four legs prevents interaction through either adjacent wall.
            local horizontal = utility.gridSquare(x + offset[1], y, z)
            local vertical = utility.gridSquare(x, y + offset[2], z)
            interactionEdgeClear = horizontal ~= nil and vertical ~= nil
                and directInteractionEdge(actor, square, horizontal)
                and directInteractionEdge(actor, horizontal, centre)
                and directInteractionEdge(actor, square, vertical)
                and directInteractionEdge(actor, vertical, centre)
        end
        -- isSquareFree only tests a tile-wide blocker. Desks, chairs and bins
        -- leave it true while occupying the centre where the actor must stand.
        -- Keep the actor's own square so a companion already beside a source
        -- may still use it even if furniture later moved into the tile.
        if key and not seen[key] and interactionEdgeClear
            and utility.isSquareFree(square)
            and (utility.sameSquare(actor, square)
                or utility.squareOccupyingObject(square) == nil)
            and not utility.safehouseBlocker(square, actor) then
            seen[key] = true
            candidates[#candidates + 1] = square
        end
    end
    if #candidates == 0 and options.requireDirectAccess ~= true
        and utility.isSquareFree(centre)
        and (utility.sameSquare(actor, centre)
            or utility.squareOccupyingObject(centre) == nil)
        and not utility.safehouseBlocker(centre, actor) then
        candidates[1] = centre
    end
    table.sort(candidates, function(first, second)
        local firstScore, secondScore = approachScore(actor, first, options),
            approachScore(actor, second, options)
        if options.avoidDoorThreshold == true then
            if Navigation.doorThresholdSquare(first) then firstScore = firstScore + 6 end
            if Navigation.doorThresholdSquare(second) then secondScore = secondScore + 6 end
        end
        if firstScore == secondScore then return tostring(squareKey(first)) < tostring(squareKey(second)) end
        return firstScore < secondScore
    end)
    local maximum = math.max(1, tonumber(options.maximum) or 8)
    while #candidates > maximum do table.remove(candidates) end
    return candidates
end

-- Choose a usable world object by walking route, rather than by map distance
-- or storage scan order. This is a survey, not a movement request: a job keeps
-- its normal approach and transaction checks after a choice is made. Each job
-- owns its small, resumable survey in runtime state. Never persist the job or
-- its live IsoObject references. One ownerState holds exactly one survey and
-- a different choiceKey restarts it, so a caller that runs two surveys in the
-- same beat must give each its own owner table.
function Navigation._expireInteractionSurvey(survey, now, detail)
    survey.job, survey.bestReceipt = nil, nil
    survey.failedReason, survey.failureDetail = "unknown", detail
    survey.expiresAt = now + 2000
    return nil, "unknown"
end

function Navigation.selectInteraction(actor, ownerState, choiceKey, choices, options)
    local utility = U()
    if not utility.isValidActor(actor) or type(ownerState) ~= "table" then
        return nil, "invalid_actor"
    end
    options = type(options) == "table" and options or {}
    local expeditionScavenge = options.expeditionScavenge == true
    local performance = expeditionScavenge and SC.Performance or nil
    local origin = utility.squareOf(actor)
    local ox, oy, oz = utility.position(origin)
    if ox == nil then return nil, "invalid_source" end
    local rows, crossFloor = {}, {}
    for _, choice in ipairs(type(choices) == "table" and choices or {}) do
        local object = choice.object or choice.square
        local square = object and utility.squareOf(object) or nil
        local x, y, z = utility.position(square)
        if x ~= nil then
            local entry = {
                choice = choice, object = object, square = square,
                id = tostring(choice.id or object),
                tier = tonumber(choice.tier) or 1,
                distance = utility.distance(actor, square),
            }
            if math.floor(z) == math.floor(oz) then
                rows[#rows + 1] = entry
            else
                crossFloor[#crossFloor + 1] = entry
            end
        end
    end
    table.sort(rows, function(a, b)
        if a.tier ~= b.tier then return a.tier < b.tier end
        if a.distance ~= b.distance then return a.distance < b.distance end
        return a.id < b.id
    end)
    table.sort(crossFloor, function(a, b)
        if a.tier ~= b.tier then return a.tier < b.tier end
        if a.distance ~= b.distance then return a.distance < b.distance end
        return a.id < b.id
    end)
    local signature = {}
    for _, entry in ipairs(rows) do
        signature[#signature + 1] = entry.id .. "@" .. tostring(squareKey(entry.square))
            .. ":" .. tostring(entry.tier)
    end
    table.sort(signature)
    local identity = tostring(choiceKey or "interaction")
        .. (expeditionScavenge and ":expedition-scavenge" or "")
        .. ":" .. table.concat(signature, "|")
    local now = utility.nowMs()
    local survey = ownerState.navigationChoice
    if survey and survey.identity == identity and survey.choiceKey == choiceKey
        and now >= (survey.expiresAt or 0) and not survey.winnerId
        and not survey.failedReason then
        local hardLimit = survey.startedAt + 12000
        local idleLimit = survey.progressAt + 3000
        local advancing = expeditionScavenge and survey.job and origin == survey.origin
            and ((survey.lastProgressSerial or 0) > 0 or (survey.lastExpanded or 0) > 0)
        -- A live proof can need several small time slices under load. Keep
        -- that frontier while it advances from the same origin, within one
        -- absolute attempt window. Stalled and other surveys still expire.
        if advancing and now < hardLimit and now < idleLimit then
            survey.expiresAt = math.min(hardLimit, idleLimit)
            SC.WorkRoutes.count("scavenge.interaction-survey.extended")
        else
            return Navigation._expireInteractionSurvey(survey, now, "survey_deadline")
        end
    end
    if survey and (survey.identity ~= identity or survey.choiceKey ~= choiceKey
        or now >= (survey.expiresAt or 0)
        or expeditionScavenge and survey.winnerId and origin ~= survey.origin
        or survey.winnerId and ((ox - survey.originX) ^ 2
            + (oy - survey.originY) ^ 2 > 16)) then
        survey, ownerState.navigationChoice = nil, nil
    end
    if survey and survey.winnerId then
        for _, entry in ipairs(rows) do
            if entry.id == survey.winnerId then return entry.choice, "selected", survey.bestReceipt end
        end
        survey, ownerState.navigationChoice = nil, nil
    end
    if survey and survey.failedReason then return nil, survey.failedReason end
    if not survey then
        survey = {
            identity = identity, choiceKey = choiceKey, origin = origin,
            originX = ox, originY = oy, batch = 1,
            startedAt = now, progressAt = now,
            expiresAt = now + (expeditionScavenge and 3000 or 90000), order = {},
        }
        for index, entry in ipairs(rows) do survey.order[entry.id] = index end
        ownerState.navigationChoice = survey
    elseif survey.order then
        -- The actor can move while the survey is yielding. Keep batch indexes
        -- attached to the same objects even if their Euclidean order changes.
        table.sort(rows, function(a, b)
            return (survey.order[a.id] or math.huge)
                < (survey.order[b.id] or math.huge)
        end)
    end
    -- A survey from a substantially different position must not keep routing
    -- toward a choice that was optimal before the actor moved.
    if (survey.job or survey.bestId)
        and (expeditionScavenge and origin ~= survey.origin
            or (ox - survey.originX) ^ 2 + (oy - survey.originY) ^ 2 > 4) then
        survey.job, survey.batch = nil, 1
        survey.bestId, survey.bestCost, survey.bestTier = nil, nil, nil
        survey.bestCanBound, survey.hadUnknown = nil, nil
        survey.bestReceipt = nil
        survey.origin, survey.originX, survey.originY = origin, ox, oy
    end
    local maximum = math.max(1, math.min(expeditionScavenge and 4 or 12,
        math.floor(tonumber(options.maxChoices) or 8)))
    local function bestSettled(nextRow)
        return survey.bestId and (not nextRow or nextRow.tier > survey.bestTier
            or survey.bestCanBound and nextRow.distance - 3 >= survey.bestCost)
    end
    local function returnBest()
        survey.winnerId, survey.expiresAt = survey.bestId, now + 15000
        for _, entry in ipairs(rows) do
            if entry.id == survey.bestId then return entry.choice, "selected", survey.bestReceipt end
        end
        survey, ownerState.navigationChoice = nil, nil
        return nil, "no_candidates"
    end
    while true do
        local first = survey.batch
        local row = rows[first]
        if not survey.job then
            -- A reachable choice in the first Euclidean batch may require a
            -- long walk around a wall. Search later batches in the same tier
            -- while their straight-line lower bound can still beat it.
            if bestSettled(row) then return returnBest() end
            if not row then
                if #crossFloor > 0 then
                    -- The Lua survey is planar. Native 3D navigation must
                    -- verify this candidate; do not call it unreachable here.
                    return crossFloor[1].choice, "cross_floor_unverified"
                end
                survey.failedReason = survey.hadUnknown and "unknown"
                    or #rows > 0 and "unreachable" or "no_candidates"
                survey.expiresAt = now + (survey.hadUnknown and 2000 or 5000)
                return nil, survey.failedReason
            end
        end
        local quota = math.max(8, math.min(96, math.floor(tonumber(options.nodeQuota) or 48)))
        local claim, searchStarted
        if performance then
            -- Decision work can use the scheduler's wall budget before Search
            -- gets a turn. Allow one quota-backed survey slice across the crew
            -- per frame. The actor scheduler already staggers their turns.
            local frame = type(performance.frameId) == "function" and performance.frameId() or nil
            if frame ~= nil and frame == Navigation._lastScavengeSurveyFrame then return nil, "pending" end
            if type(performance.claimUnits) == "function" then
                quota, claim = performance.claimUnits("navigation", quota, false, true)
            end
            if quota <= 0 then
                if type(performance.markYield) == "function" then
                    performance.markYield("scavenge.interaction-survey", utility.idOf(actor), 0)
                end
                return nil, "pending"
            end
            Navigation._lastScavengeSurveyFrame = frame
            searchStarted = type(performance.preciseNowMs) == "function"
                and performance.preciseNowMs() or now
        end
        if not survey.job then
            local goals, owners = {}, {}
            local last = math.min(#rows, first + maximum - 1)
            local tier = row.tier
            for index = first, last do
                local entry = rows[index]
                if entry.tier ~= tier then last = index - 1 break end
                local targets = Navigation.interactionTargets(actor, entry.object, {
                    requireDirectAccess = options.requireDirectAccess ~= false,
                    snapshot = expeditionScavenge and options.snapshot or nil,
                    maximum = math.max(1, math.min(expeditionScavenge and 8 or 4,
                        math.floor(tonumber(options.targetsPerChoice) or 4))),
                    avoidDoorThreshold = true,
                })
                for _, target in ipairs(targets) do
                    local key = squareKey(target)
                    if key and not owners[key] then
                        goals[#goals + 1] = target
                        owners[key] = entry
                    end
                end
            end
            survey.batch = last + 1
            if #goals > 0 then
                survey.owners = owners
                survey.progressAt, survey.lastProgressSerial, survey.lastExpanded = now, 0, 0
                local navigationState = expeditionScavenge and states[actor] or nil
                survey.job = Navigation.beginPathSearch(survey.origin, goals[1],
                    options.snapshot, {
                        actor = actor, goalSquares = goals,
                        action = expeditionScavenge and "move_to_scavenge" or nil,
                        blockedEdges = navigationState and navigationState.blockedEdges,
                        blockedSquares = navigationState and navigationState.blockedSquares,
                        routeMemory = navigationState and navigationState.routeMemory,
                        now = expeditionScavenge and now or nil,
                        nodeBudget = math.max(300, math.min(2400,
                            math.floor(tonumber(options.nodeBudget) or 1200))),
                        alternatives = false,
                        draggingBody = options.draggingBody == true,
                        squareAdmission = options.workCampOnly == true
                            and function(square)
                                return Navigation._workSquareAdmitted(square, {
                                    workCampOnly = true,
                                    workReach = options.workReach == true,
                                })
                            end or nil,
                    })
                if expeditionScavenge then
                    SC.WorkRoutes.count("scavenge.interaction-survey.started")
                end
            end
        end
        if survey.job then
            if performance and type(performance.remainingBudgetMs) == "function" then
                local remainingTime = performance.remainingBudgetMs()
                if remainingTime ~= nil then
                    -- A one-millisecond slice can advance a short local proof
                    -- even after the frame's soft wall-time budget has elapsed.
                    survey.job.pathOptions.sliceBudgetMs = math.max(1, remainingTime)
                    if remainingTime < 1 then SC.WorkRoutes.count("scavenge.interaction-survey.micro-slices") end
                else
                    survey.job.pathOptions.sliceBudgetMs = nil
                end
            end
            local status, path, reason, expanded, _, used = Navigation.resumePathSearch(survey.job, quota)
            local serial = tonumber(survey.job.progressSerial) or 0
            local progressed = false
            if serial > (survey.lastProgressSerial or 0)
                or (tonumber(expanded) or 0) > (survey.lastExpanded or 0)
                or (tonumber(used) or 0) > 0 then
                progressed, survey.progressAt = true, now
            end
            if claim and type(performance.settleUnits) == "function" then
                performance.settleUnits(claim, math.max(tonumber(used) or 0, progressed and 1 or 0))
            end
            if performance and type(performance.record) == "function" then
                local finished = type(performance.preciseNowMs) == "function"
                    and performance.preciseNowMs() or utility.nowMs()
                performance.record("scavenge.interaction-survey", utility.idOf(actor),
                    finished - searchStarted, used or 0, status == "pending")
            end
            survey.lastProgressSerial = serial
            survey.lastExpanded = tonumber(expanded) or 0
            if status == "pending" then
                -- Node expansion alone misses resumable geometry/evaluation
                -- work. The route job's progress serial covers those phases.
                if now - (survey.progressAt or now) >= 15000 then
                    return Navigation._expireInteractionSurvey(survey, now, "survey_no_progress")
                end
                return nil, "pending"
            end
            local completedJob = survey.job
            survey.job = nil
            local endpoint = type(path) == "table" and path[#path] or nil
            local winner = endpoint and survey.owners[squareKey(endpoint)] or nil
            if status == "complete" and winner then
                local node = completedJob.search and completedJob.search.nodes
                    and completedJob.search.nodes[Navigation._pathNodeKey(endpoint)] or nil
                local routeCost = node and tonumber(tostring(node.g)) or nil
                local cost = routeCost or (type(path) == "table" and #path - 1)
                if cost and (not tonumber(options.maxRouteCost)
                    or cost <= tonumber(options.maxRouteCost))
                    and (not survey.bestCost or cost < survey.bestCost) then
                    survey.bestId, survey.bestCost = winner.id, cost
                    survey.bestTier = winner.tier
                    survey.bestCanBound = routeCost ~= nil
                    if options.retainRoute == true and type(path) == "table" and #path >= 2 and #path <= 192 then
                        local saved, known = utility.call(actor, "getModData")
                        local serial = known and type(saved) == "table" and (tonumber(saved.SC_CommandSerial) or 0)
                        local copy = {}
                        for index, square in ipairs(path) do copy[index] = square end
                        survey.bestReceipt = serial and {
                            actor = actor, ownerState = ownerState, object = winner.object,
                            choiceKey = choiceKey, choiceId = winner.id,
                            commandSerial = serial, source = path[1], endpoint = endpoint,
                            path = copy, expiresAt = now + 5000,
                            expeditionScavenge = expeditionScavenge or nil,
                            container = expeditionScavenge and winner.choice.container or nil,
                            objectSquare = expeditionScavenge and winner.square or nil,
                        } or nil
                    else survey.bestReceipt = nil end
                end
                if bestSettled(rows[survey.batch]) then return returnBest() end
            end
            if reason == "budget" or reason == "partial"
                or expeditionScavenge and completedJob.failure
                    and completedJob.failure.nativeFallbackAllowed == true then
                survey.hadUnknown = true
            end
        elseif claim and type(performance.settleUnits) == "function" then
            -- Checking the offered geometry did work even when it yielded no goals.
            performance.settleUnits(claim, 1)
        end
        -- Never start a second batch in the same decision tick. This keeps
        -- many workers from multiplying the frame's route-search cost.
        return nil, "pending"
    end
end

local function multiGoalKey(candidates, action)
    local keys = {}
    for _, square in ipairs(candidates or {}) do keys[#keys + 1] = squareKey(square) end
    table.sort(keys)
    return tostring(action or "approach") .. ":" .. table.concat(keys, "|")
end

-- Prefer interaction tiles no other companion is standing on or has chosen.
-- Build 42 never pushes player-type characters apart, so two companions sent
-- to the same container or work spot used to arrive on the same tile and stay
-- there overlapping. This is only a preference: when every tile is taken the
-- full list stays, so a crowded spot never fails a task outright.
function Navigation._preferUnclaimedGoals(actor, valid, snapshot)
    if type(valid) ~= "table" or #valid <= 1 then return valid end
    local utility = U()
    local taken = {}
    for other, otherState in pairs(states) do
        if other ~= actor and type(otherState) == "table"
            and utility.isValidActor(other) and not utility.isDead(other)
            and utility.sameFloor(other, actor) then
            local here = utility.squareOf(other)
            if here then taken[squareKey(here)] = true end
            local chosen = otherState.multiGoalSelected
            if chosen then taken[squareKey(chosen)] = true end
        end
    end
    local player = type(snapshot) == "table" and type(snapshot.player) == "table"
        and snapshot.player.actor or nil
    if player and player ~= actor and utility.isValidActor(player)
        and utility.sameFloor(player, actor) then
        local here = utility.squareOf(player)
        if here then taken[squareKey(here)] = true end
    end
    local preferred = {}
    for _, square in ipairs(valid) do
        if not taken[squareKey(square)] then preferred[#preferred + 1] = square end
    end
    if #preferred == 0 then return valid end
    return preferred
end

function Navigation.requestAny(actor, candidates, movementMode, intent)
    local utility = U()
    if not utility or not utility.isValidActor(actor) then return false, "invalid_actor" end
    intent = utility.copyShallow(intent)
    local permitted, permissionReason = navigationOwnershipPermission(actor, intent)
    if permitted ~= true then return false, permissionReason end
    local traversalHandled, traversalAccepted, traversalReason =
        SC.Navigation._maintainTraversalForRequest(actor, stateFor(actor),
            utility.squareOf(actor), utility.nowMs())
    if traversalHandled then return traversalAccepted, traversalReason end
    local service, token = supervisedToken(intent)
    local now = utility.nowMs()
    local scavengeReceipt = Navigation._pendingScavengeReceipt(intent)
    if scavengeReceipt and (scavengeReceipt.invalidated
        or not Navigation._interactionRouteRequested(intent, scavengeReceipt, token)
        or now > (tonumber(scavengeReceipt.expiresAt) or 0)) then
        return Navigation._rejectScavengeReceipt(scavengeReceipt, "receipt_owner_changed")
    end
    local valid, seen = {}, {}
    for _, candidate in ipairs(type(candidates) == "table" and candidates or {}) do
        local square = utility.squareOf(candidate) or candidate
        local key = square and squareKey(square) or nil
        local admitted = intent.workCampOnly ~= true
            or SC.Navigation._workSquareAdmitted(square, intent)
        if key and admitted and not seen[key] and utility.isSquareFree(square)
            and not utility.safehouseBlocker(square, actor) then
            seen[key] = true
            valid[#valid + 1] = square
        end
    end
    if #valid == 0 then
        if scavengeReceipt then
            return Navigation._rejectScavengeReceipt(scavengeReceipt, "receipt_candidate_changed")
        end
        return false, "no_interaction_targets"
    end
    -- Keep the candidate-set identity stable when another companion briefly
    -- occupies one of the standing tiles. The preference may change, but that
    -- must not discard a search already winding around a wall to this object.
    local allValid = valid
    local key = multiGoalKey(allValid, intent.action)
    local state = stateFor(actor)
    valid = Navigation._preferUnclaimedGoals(actor, valid, intent.snapshot)
    local arrival = tonumber(intent.arrivalDistance) or 0.85
    for _, square in ipairs(valid) do
        local arrived = intent.requireSameSquare == true
            and utility.sameSquare(actor, square)
            or intent.requireSameSquare ~= true and utility.arrived(actor, square, {
                targetKind = "square", distance = arrival,
            })
        if arrived then
            local existing = states[actor]
            if existing then
                local routeIntent = utility.copyShallow(intent)
                routeIntent.targetSquare = square
                local routeKey = SC.WorkRoutes.key(actor, square, routeIntent)
                if SC.Navigation._finalizeWorkRouteSuccess(existing, routeKey, now) then
                    existing.path, existing.pathGoalSquare = nil, nil
                    existing.pathIndex = 1
                    existing.activeWorkRoute = nil
                    existing.workRouteKey = routeKey
                    existing.arrivedAt = now
                    existing.finalizedWorkRoutePath = nil
                    existing.finalizedWorkRouteKey = nil
                end
                if existing.nativeLease and SC.NativeActions
                    and type(SC.NativeActions.stopDirect) == "function" then
                    pcall(SC.NativeActions.stopDirect, actor, { preservePosture = true })
                end
                existing.nativeLease = nil
                existing.multiGoalKey, existing.multiGoalSelected = nil, nil
            end
            if service and token and type(service.progress) == "function" then
                service.progress(token, "arrived:" .. tostring(squareKey(square)), {
                    target = squareKey(square), multiGoal = true,
                })
            end
            return true, "arrived", square
        end
    end

    local postureReady, postureAccepted, postureReason =
        SC.Navigation._readyForNavigation(actor)
    if postureReady ~= true then return postureAccepted == true, postureReason end

    table.sort(valid, function(first, second)
        local firstScore, secondScore = approachScore(actor, first, intent),
            approachScore(actor, second, intent)
        if firstScore == secondScore then return tostring(squareKey(first)) < tostring(squareKey(second)) end
        return firstScore < secondScore
    end)
    local currentTokenSerial = token and tonumber(token.serial) or nil
    -- A changed set of standing tiles keeps the engine route it already has
    -- when that route's tile is still on offer, and waits for a stair
    -- crossing to reach a floor otherwise, as a changed goal does
    -- (maintainNativeLease). Clearing the route on the top tread left the
    -- body on the stairs with only a stair recovery that could not start (a
    -- Gravekeeper walking down to a body it had put out of an upper window,
    -- 0.26.57 live).
    local crossing = state.nativeLease ~= nil and Navigation._betweenFloorHeights(actor)
    local tokenChanged = state.actionTokenSerial ~= currentTokenSerial
    local leaseGoal = retainedLeaseGoal(state, allValid, intent)
    local keep = state.nativeLease ~= nil
        and (crossing or (not tokenChanged and leaseGoal ~= nil))
    if tokenChanged or (state.multiGoalOwnerKey ~= nil and state.multiGoalOwnerKey ~= key) then
        if state.nativeLease and not keep then clearMovementTransients(actor, state) end
        state.multiGoalSelected = nil
        if keep and leaseGoal ~= nil then
            state.multiGoalKey, state.multiGoalSelected = key, leaseGoal
        end
    end
    state.multiGoalOwnerKey = key
    state.multiGoalFailures = state.multiGoalFailures or {}
    for failedKey, expiry in pairs(state.multiGoalFailures) do
        if expiry <= now then state.multiGoalFailures[failedKey] = nil end
    end

    -- A retained single-target or older nearest route still owns movement.
    -- Poll it before the nearest-path fast path can issue a replacement,
    -- especially when a changed candidate set arrives halfway down stairs.
    if state.nativeLease and (state.nativeLease.multiGoalKey == key or keep) then
        local nativeGoal = state.nativeLease.ultimateGoal or valid[1]
        local failedMultiLevel = state.nativeLease.affordance == "multi_level"
        local leaseState, leaseStatus = maintainNativeLease(actor, state,
            nativeGoal, now)
        if leaseState == "active" then return true, leaseStatus end
        if leaseState == "arrived" then return true, "arrived", leaseStatus end
        if leaseState == "failed" then
            state.nativeMultiUnavailableUntil = now + 5000
            if failedMultiLevel then
                SC.Navigation.noteMultiLevelFailure(state, nativeGoal, leaseStatus)
                if leaseStatus == "path_blocked:door_locked"
                    or tostring(leaseStatus):find("window_",1,true) then
                    return true, "planning_stair_transition"
                end
            end
            -- A locked door on the engine route is final for this approach;
            -- replanning only walks the same way again until the caller's
            -- approach timeout.
            if leaseStatus == "path_blocked:door_locked" then return false, leaseStatus end
        end
    elseif state.nativeLease and state.multiGoalKey ~= key and not keep then
        clearMovementTransients(actor, state)
    end

    if scavengeReceipt then
        for _, square in ipairs(valid) do
            if sameSquare(square, scavengeReceipt.endpoint)
                and not state.multiGoalFailures[squareKey(square)] then
                intent.multiGoalFallback, intent.goalCandidates = true, valid
                state.multiGoalKey, state.multiGoalSelected = key, square
                local accepted, reason = Navigation.request(actor, square,
                    movementMode or "walk", intent)
                if not accepted then state.multiGoalSelected = nil end
                return accepted, reason, accepted and square or nil
            end
        end
        return Navigation._rejectScavengeReceipt(scavengeReceipt, "receipt_candidate_changed")
    end

    -- An engine nearest path ends as soon as the body stands on a candidate
    -- tile, without the request's own arrival distance. From a candidate tile
    -- it would end at once and be issued again on every beat while the body
    -- stood still, so the single-target route below finishes the approach.
    local onCandidate = false
    for _, square in ipairs(valid) do
        if utility.sameSquare(actor, square) then onCandidate = true break end
    end
    if intent.preferVerifiedPath ~= true and not onCandidate
        and intent.workCampOnly ~= true and intent.cohortKey == nil
        and (intent.object == nil or intent.nativeNearest == true)
        and now >= (state.nativeMultiUnavailableUntil or 0) and SC.NativeActions
        and type(SC.NativeActions.pathToNearest) == "function" then
        local started, reason = SC.NativeActions.pathToNearest(actor, valid, movementMode or "walk")
        if started then
            state.actionTokenSerial = currentTokenSerial
            state.routeTargetSignature = routeTargetSignature(valid[1], intent)
            state.goalSquare, state.goalAction = valid[1], intent.action
            state.lastAttemptFrom, state.lastAttemptTo = utility.squareOf(actor), valid[1]
            beginNativeLease(state, valid, state.lastAttemptFrom, valid[1],
                valid[1], now, "nearest_interaction", true, false, nil,
                actor, intent)
            state.nativeLease.multiGoalKey = key
            if service and token then
                if type(service.transition) == "function" then
                    service.transition(token, "approaching", {
                        strategy = "nearest_interaction", candidates = #valid,
                    })
                end
                if type(service.progress) == "function" then
                    service.progress(token, "nearest_path_started:" .. key, {
                        candidates = #valid,
                    })
                end
            end
            return true, reason or "nearest_path_started"
        end
        state.nativeMultiUnavailableUntil = now + 5000
        state.nativeMultiFailure = reason
    end

    local lastReason = "no_reachable_interaction_target"
    if state.multiGoalKey == key and state.multiGoalSelected then
        table.sort(valid, function(first, second)
            if first == state.multiGoalSelected then return true end
            if second == state.multiGoalSelected then return false end
            return approachScore(actor, first, intent) < approachScore(actor, second, intent)
        end)
    end
    local receipt = intent.interactionRouteReceipt
    if SC.WorkRoutes.storageRouteRequested(intent) and type(receipt) == "table"
        and not receipt.used and not receipt.invalidated then
        for index, square in ipairs(valid) do
            if sameSquare(square, receipt.endpoint) then
                table.remove(valid, index)
                table.insert(valid, 1, square)
                break
            end
        end
    end
    for _, square in ipairs(valid) do
        local squareId = squareKey(square)
        if not state.multiGoalFailures[squareId] then
            intent.multiGoalFallback = true
            intent.goalCandidates = valid
            state.multiGoalKey, state.multiGoalSelected = key, square
            local accepted, reason = Navigation.request(actor, square,
                movementMode or "walk", intent)
            if accepted then return true, reason, state.multiGoalSelected or square end
            state.multiGoalFailures[squareId] = now
                + (utility.config("navigationRouteMemoryFailureMs") or 8000)
            if state.multiGoalSelected == square then state.multiGoalSelected = nil end
            lastReason = reason or lastReason
        end
    end
    return false, lastReason
end

-- Nothing in Build 42 pushes two player-type characters apart, so a companion
-- that ends up standing on another one -- or that the player walked onto --
-- stays there until one of them gets a new task. Decision reaches the crowd
-- yield only when the companion is free (not working, seated, reading or
-- fighting). A free companion that has stood overlapping a still body for a
-- moment steps to the nearest clear tile through the ordinary crowd-yield
-- move, so doors, hazards and furniture keep their usual rules. When both are
-- free the later id moves; a busy partner never gets here, so after a longer
-- wait the free one moves instead.
function Navigation._planUnstack(actor, snapshot, now)
    local utility = U()
    if not utility.isCompanion(actor) then return nil, "no_crowd_move" end
    snapshot = type(snapshot) == "table" and snapshot or {}
    if (tonumber(snapshot.immediateCount) or 0) > 0
        or (tonumber(snapshot.pressure) or 0) >= 1.5
        or snapshot.humanThreat ~= nil then return nil, "no_crowd_move" end
    if select(1, utility.call(actor, "getVehicle")) ~= nil then return nil, "no_crowd_move" end
    now = tonumber(now) or utility.nowMs()
    local state = stateFor(actor)
    local flowMs = tonumber(utility.config("navigationFlowMotionMs")) or 700
    if now - (tonumber(state.motionAt) or -math.huge) <= flowMs then
        state.stackWith, state.stackedSince = nil, nil
        return nil, "no_crowd_move"
    end
    local ax, ay, az = utility.position(actor)
    if ax == nil then return nil, "no_crowd_move" end
    local limit = tonumber(utility.config("companionStackDistance")) or 0.45
    local others = {}
    for _, ally in ipairs(type(snapshot.allies) == "table" and snapshot.allies or {}) do
        if type(ally) == "table" then others[#others + 1] = ally.actor end
    end
    if type(snapshot.player) == "table" then others[#others + 1] = snapshot.player.actor end
    local stacked
    for _, other in ipairs(others) do
        if other ~= nil and other ~= actor and not utility.isDead(other) then
            local ox, oy, oz = utility.position(other)
            local otherState = states[other]
            local otherMoving = otherState ~= nil
                and now - (tonumber(otherState.motionAt) or -math.huge) <= flowMs
            if ox ~= nil and math.floor(oz or 0) == math.floor(az or 0)
                and (ox - ax) ^ 2 + (oy - ay) ^ 2 < limit * limit
                and not otherMoving
                and select(1, utility.call(other, "getVehicle")) == nil then
                stacked = other
                break
            end
        end
    end
    if not stacked then
        state.stackWith, state.stackedSince = nil, nil
        return nil, "no_crowd_move"
    end
    if state.stackWith ~= stacked then
        state.stackWith, state.stackedSince = stacked, now
    end
    local hold = tonumber(utility.config("companionStackHoldMs")) or 1500
    local designated = not utility.isCompanion(stacked)
        or tostring(utility.idOf(actor)) > tostring(utility.idOf(stacked))
    if now - state.stackedSince < (designated and hold or hold * 3) then
        return nil, "stack_settling"
    end
    local cooldown = tonumber(utility.config("companionUnstackCooldownMs")) or 10000
    if now - (tonumber(state.lastUnstackAt) or -math.huge) < cooldown then
        return nil, "unstack_cooldown"
    end
    state.lastUnstackAt = now
    local square = crowdClearanceSquare(actor, stacked, utility.squareOf(stacked), snapshot)
    if not square then return nil, "unstack_no_clear_square" end
    state.stackWith, state.stackedSince = nil, nil
    state.crowdMove = {
        square = square, requestedBy = stacked, requestedAt = now,
        expiresAt = now + (utility.config("navigationCrowdMoveMs") or 6000),
        reason = "unstack",
    }
    recordMovement(actor, "unstack_started", {
        status = "stacked_with:" .. tostring(utility.idOf(stacked)),
        targetSquare = square,
    })
    return state.crowdMove, "unstack"
end

-- Decision calls this before ordinary idle/work selection. A companion that
-- was explicitly asked to clear a route walks to the reserved clearance tile
-- instead of merely freezing and hoping the requester sidesteps around them.
function Navigation._settleEndedCrowdYield(actor, state)
    local ended = state and state.endedCrowdYield
    if not ended then return false end
    if state.lastApproachRequest ~= ended.request
        or ended.request.crowdYieldSession ~= ended.session
        or state.goalAction ~= "crowd_yield_order" then
        state.endedCrowdYield = nil
        return false
    end
    -- A subsequent live clearance request can replace this route normally.
    if type(state.crowdMove) == "table" then return false end
    local service = actionSupervisor()
    local current = service and type(service.current) == "function" and service.current(actor) or nil
    local permitted = navigationOwnershipPermission(actor, {
        action = "crowd_yield_order", supervisorToken = ended.session.blockerToken,
    })
    if states[actor] ~= state or state.lastApproachRequest ~= ended.request then return true, "crowd_move_ended" end
    if permitted ~= true or current ~= nil and current ~= ended.session.blockerToken then
        return true, "crowd_move_cleanup_deferred"
    end
    Navigation.cancel(actor, "crowd_yield_" .. tostring(ended.session.endReason or "ended"))
    return true, "crowd_move_ended"
end

function Navigation.serviceCrowdYield(actor, snapshot)
    local utility = U()
    local state = actor and states[actor] or nil
    local ended, endedReason = Navigation._settleEndedCrowdYield(actor, state)
    if ended then return false, endedReason end
    local move = state and state.crowdMove or nil
    if type(move) ~= "table" then
        local planned, planReason = Navigation._planUnstack(actor, snapshot, utility.nowMs())
        if type(planned) ~= "table" then return false, planReason or "no_crowd_move" end
        state, move = states[actor], planned
    end
    local current = utility.nowMs()
    if move.yieldSession then
        local session, reason = SC.NavTraffic.pollYield(actor, current, snapshot)
        if not session then
            state.crowdMove, state.forcedYieldFor = nil, nil
            Navigation._settleEndedCrowdYield(actor, state)
            return false, "crowd_move_" .. tostring(reason or "ended")
        end
    end
    local yieldToken = move.yieldSession and move.yieldSession.blockerToken
    local permitted, permissionReason = navigationOwnershipPermission(actor, {
        action = "crowd_yield_order", supervisorToken = yieldToken,
    })
    if permitted ~= true then return false, permissionReason end
    if current > (tonumber(move.expiresAt) or 0)
        or not move.square or not move.requestedBy or utility.isDead(move.requestedBy)
        or not utility.sameFloor(actor, move.requestedBy)
        or utility.distanceSq(actor, move.requestedBy)
            > (move.reason == "corridor" and 256 or 16) then
        state.crowdMove, state.forcedYieldFor = nil, nil
        return false, "crowd_move_expired"
    end
    snapshot = type(snapshot) == "table" and snapshot or {}
    if (tonumber(snapshot.immediateCount) or 0) > 0
        or (tonumber(snapshot.pressure) or 0) >= 1.5
        or snapshot.humanThreat ~= nil then
        return false, "crowd_move_deferred_for_danger"
    end
    -- A 0.7-meter radius reaches into the contested square. Hold only once
    -- the yielding companion has actually stepped into the passing space.
    if utility.sameSquare(actor, move.square)
        and utility.arrived(actor, move.square, { targetKind = "square", distance = 0.7 }) then
        if move.yieldSession then
            move.yieldSession.clearanceReached = true
            local session = SC.NavTraffic.pollYield(actor, current, snapshot)
            if session then
                if not utility.stop(actor) then return false, "crowd_clearance_stop_rejected" end
                return true, "holding_clearance_for_passage"
            end
        end
        state.crowdMove, state.forcedYieldFor = nil, nil
        utility.stop(actor)
        recordMovement(actor, "yield_completed", {
            status = "cleared_for:" .. tostring(utility.idOf(move.requestedBy)),
            targetSquare = move.square,
        })
        return true, "crowd_path_cleared"
    end
    local previousRequest = state.lastApproachRequest
    local accepted, reason = Navigation.request(actor, move.square, "walk", {
        action = "crowd_yield_order", targetSquare = move.square,
        requireSameSquare = true, arrivalDistance = 0.7,
        snapshot = snapshot, continuousApproach = true,
        supervisorToken = yieldToken,
    })
    if move.yieldSession and states[actor] == state
        and state.lastApproachRequest ~= previousRequest and state.lastApproachRequest then
        state.lastApproachRequest.crowdYieldSession = move.yieldSession
    end
    return accepted == true, reason or "crowd_yield_pathing"
end

function Navigation.interact(actor, object, action, options)
    local utility = U()
    if not utility or not utility.isValidActor(actor) or not object then return false, "invalid_target" end
    local objectSquare = utility.squareOf(object)
    if not objectSquare or utility.distance(actor, objectSquare) > 1.75 then return false, "not_adjacent" end
    local now = utility.nowMs()
    local state = stateFor(actor)
    if action == "open_door" or action == "close_door" then
        local desiredOpen = action == "open_door"
        if objectOpen(object) == desiredOpen then return true, "already_set" end
        if desiredOpen and objectLocked(object)
            and not actorCanUnlock(actor, object, utility.squareOf(actor)) then
            return false, "locked_door"
        end
        if not V() or type(V().interactDoor) ~= "function" then
            return false, "traversal_unavailable"
        end
        local accepted, status, detail = V().interactDoor(actor, state, object, action,
            utility.squareOf(actor), objectSquare, now, traversalContext)
        if accepted == true and objectOpen(object) == desiredOpen
            and SC.BaseLife and type(SC.BaseLife.noteWorkAccessChanged) == "function" then
            pcall(SC.BaseLife.noteWorkAccessChanged, object)
        end
        return accepted, status, detail
    end
    if action == "open_curtain" or action == "close_curtain" then
        local desiredOpen = action == "open_curtain"
        local nextAllowed = curtainTimes[object] or 0
        if now < nextAllowed then return false, "curtain_cooldown" end
        if objectOpen(object) == desiredOpen then return true, "already_set" end
        if not V().reserve(object, actor, now) then return false, "reserved" end
        local result, toggled = utility.call(object, "ToggleDoor", actor)
        if not toggled or result == false or objectOpen(object) ~= desiredOpen then
            V().release(object, actor)
            return false, "curtain_failed"
        end
        curtainTimes[object] = now + (utility.config("curtainCooldownMs") or 6000)
        V().release(object, actor)
        return true, "done"
    end
    local accepted = utility.move(actor, options and options.mode or "walk", {
        action = action,
        object = object,
        targetSquare = objectSquare,
        direction = directionBetween(utility.squareOf(actor), objectSquare),
        interaction = true,
        options = options,
        supervisorToken = options and options.supervisorToken,
    })
    if not accepted then return false, "action_rejected" end
    return true, "delegated"
end

function Navigation.shouldRefreshExpeditionRegroup(actor, leader)
    -- Native pathfinding can start a climb without a managed traversal receipt.
    if U().movementStateBlocker(actor) ~= nil then return false end
    local state = states[actor]
    if not state or state.nativeLease and state.nativeLease.affordance == "stair_recovery" then
        return true
    end
    -- Ordinary Follow already services this regroup, including failed routes.
    -- Starting another request can replace its exact goal and recovery clock.
    local previous = state.lastApproachRequest
    local intent = previous and previous.intent
    return not (intent and intent.action == "regroup" and intent.player == leader)
end

function Navigation.ladderRetreatTarget(actor, snapshot)
    if SC.LadderNavigation then return SC.LadderNavigation.retreatTarget(actor, snapshot) end
end

function Navigation.cancel(actor, reason)
    local utility = U()
    if SC.LadderNavigation and SC.LadderNavigation.cancel(actor, reason) then
        return true, "ladder_finishing"
    end
    local state = actor and states[actor]
    T().cancel(actor, state, trafficContext)
    if not state then return false end
    if state.pendingDoorBash and SC.NativeActions then
        pcall(SC.NativeActions.cancelWork, actor, reason or "navigation_cancelled")
        V().release(state.pendingDoorBash.door, actor)
        state.pendingDoorBash = nil
    end
    V().releaseState(actor, state)
    V().releaseActor(actor)
    states[actor] = nil
    utility.stop(actor)
    return true, reason or "cancelled"
end

function Navigation.peek(actor)
    return actor and states[actor] or nil
end

-- Test seams for stuck recovery and traffic flow.
Navigation._recoverFromStuckForTests = recoverFromStuck
Navigation._personalSpaceBlockerForTests = personalSpaceBlocker
Navigation._stateForTests = stateFor
Navigation._nativePathDoorAheadForTests = nativePathDoorAhead
Navigation._maintainNativeLeaseForTests = maintainNativeLease
Navigation._lockedRoomsForTests = function() return lockedRooms end

function Navigation.status(actor)
    local state = actor and states[actor] or nil
    if not state then return { active = false, phase = "idle" } end
    local blocker = state.lastBlocker
    local current = U().nowMs()
    local ladder = state.ladderLeg
    return {
        active = ladder ~= nil or state.goalSquare ~= nil,
        phase = ladder and ladder.phase or state.terminalGoalKey and "failed"
            or (state.actorStateName and "waiting")
            or (state.stuckAttempts or 0) > 0 and "recovering"
            or state.nativeLease and "native_path"
            or state.pathSearch and "planning" or "moving",
        action = ladder and ladder.intent.action or state.goalAction,
        target = ladder and squareKey(ladder.goal) or squareKey(state.goalSquare),
        ladder = ladder and ladder.link.key or nil,
        actionTokenSerial = state.actionTokenSerial,
        stuckAttempts = state.stuckAttempts or 0,
        terminalReason = state.terminalReason,
        terminalRetryMs = state.terminalRetryAt
            and math.max(0, state.terminalRetryAt - current) or nil,
        blockerType = blocker and blocker.type or nil,
        blockerSquare = blocker and blocker.squareKey or nil,
        lastMovementReason = state.lastMovementReason,
        blockerEvidenceClass = blocker and blocker.evidenceClass or nil,
        blockerConfidence = blocker and blocker.confidence or nil,
        pathFailureClass = state.pathFailure and state.pathFailure.failureClass or nil,
        nativeFallbackAllowed = state.pathFailure
            and state.pathFailure.nativeFallbackAllowed == true or nil,
        pathReason = state.pathReason,
        pathSearchAgeMs = state.pathSearch and state.pathSearch.startedAt
            and math.max(0, current - state.pathSearch.startedAt) or nil,
        searchSliceBudgetMs = state.pathSearch and state.pathSearch.route
            and state.pathSearch.route.lastSliceBudgetMs
            or state.lastSearchSliceBudgetMs,
        searchSliceBudgetReason = state.pathSearch and state.pathSearch.route
            and state.pathSearch.route.lastSliceBudgetReason
            or state.lastSearchSliceBudgetReason,
        expandedNodes = state.expandedNodes or 0,
        lastPlanDurationMs = state.lastPlanDurationMs,
        lastFirstMotionMs = state.lastFirstMotionMs,
        lastFirstMotionStrategy = state.lastFirstMotionStrategy,
        workRouteCached = state.activeWorkRoute ~= nil,
        actorState = blocker and blocker.actorState or state.actorStateName,
        recoveryResult = blocker and blocker.recoveryResult or nil,
    }
end

-- A fire route may open an ordinary unlocked door, but may not climb barriers
-- or ask the engine to find a detour through an unverified square.
function Navigation.campFireEdge(actor, from, to)
    if not from or not to or not adjacentStep(from, to, false) then return false end
    local utility = U()
    local x, y, z = utility.position(to)
    if not x or utility.gridSquare(x, y, z) ~= to or not utility.sameFloor(from, to) then
        return false
    end
    local edge = SC.Topology.classifyEdge(actor, from, to, { allowHazards = false })
    if not edge or edge.traversable ~= true then return false end
    local affordance = edge.affordance
    if affordance ~= "open" and affordance ~= "diagonal_open" and affordance ~= "door" then
        return false
    end
    return true, edge
end

function Navigation.campFireStep(actor, from, to, token)
    local allowed, edge = Navigation.campFireEdge(actor, from, to)
    local utility = U()
    if not allowed then return false, "fire_route_cut_off" end
    if utility.movingBlocker(to, actor, { swept = true }) then
        utility.stop(actor)
        return true, "fire_waiting_for_clearance"
    end
    if edge.affordance == "door" and not objectOpen(edge.object) then
        utility.stop(actor)
        return Navigation.interact(actor, edge.object, "open_door")
    end
    local x, y, z = utility.position(to)
    local ax, ay = utility.position(actor)
    if not ax then return false, "fire_route_actor_unloaded" end
    return utility.move(actor, "walk", {
        action = "camp_fire_move", supervisorToken = token,
        dx = x + 0.5 - ax, dy = y + 0.5 - ay,
        targetPosition = { x = x + 0.5, y = y + 0.5, z = z },
        movementTarget = true, movementArrivalTolerance = 0.15,
        movementTargetTtlMs = 300, collisionValidated = true, continuousFollow = true,
    })
end

function Navigation.findPath(sourceSquare, destinationSquare, options)
    return boundedPath(sourceSquare, destinationSquare, options)
end

-- Shared resumable search for production movement, expedition leg surveys,
-- and focused tests. Callers own the returned job and advance it with a
-- bounded number of node expansions per frame.
-- Local admission probes need the same path as findPath, without searching
-- every node during a planner callback or taking ownership of actor movement.
function Navigation.beginBoundedPathSearch(sourceSquare, destinationSquare, options)
    return newBoundedPathJob(sourceSquare, destinationSquare, options)
end

function Navigation.resumeBoundedPathSearch(job, nodeQuota)
    return P().resume(job, nodeQuota)
end

function Navigation.verifyBoundedPathStart(path, options)
    for index = 2, math.min(#path, 5) do
        local x, y, z = U().position(path[index])
        if x == nil or U().gridSquare(x, y, z) ~= path[index]
            or not pathSearchAdapter.edge(path[index - 1], path[index], options) then return false end
    end
    return true
end

function Navigation.beginPathSearch(sourceSquare, destinationSquare, snapshot, options)
    options = type(options) == "table" and options or {}
    return newRouteSearchJob(sourceSquare, destinationSquare, snapshot, options,
        options.alternatives == true)
end

function Navigation.resumePathSearch(job, nodeQuota)
    return resumeRouteSearch(job, nodeQuota)
end

function Navigation.evaluateRoutes(sourceSquare, destinationSquare, snapshot, options)
    local pathOptions = U().copyShallow(options)
    if pathOptions.stealthAvoidance == true then
        pathOptions.nodeBudget = pathOptions.nodeBudget
            or U().config("navigationStealthNodeBudget") or 320
        pathOptions.squarePenalty = function(square)
            return stealthThreatPenalty(square, snapshot)
        end
    end
    local path, reason, expanded, report = chooseFollowRoute(
        sourceSquare, destinationSquare, snapshot, pathOptions)
    report = report or {
        candidateCount = path and 1 or 0,
        selectedOriginalIndex = path and 1 or nil,
        routes = {},
    }
    report.path = path
    report.reason = reason
    report.expandedNodes = expanded
    report.stealthAvoidance = pathOptions.stealthAvoidance == true
    report.stealthExposure = path and report.selectedDanger or nil
    report.emergencyVegetation = path
        and report.selectedEmergencyVegetation == true or false
    return report
end

-- Indoor encounters remain possible, but a native-safe floor is not enough:
-- a bank room behind locked shutters can have several walkable neighbours and
-- no usable route outside. Check only shortlisted spawn candidates, never
-- every square in the sampler. A missing room definition is not proof of an
-- indoor exit, so fail conservatively when the square cannot be classified.
function Navigation.spawnAccessible(square, actor)
    if square == nil then return false end
    local room, roomKnown = U().call(square, "getRoom")
    if not roomKnown then return false end
    if room == nil then return true end
    local path = boundedOutdoorPath(square, 1, actor)
    return type(path) == "table" and #path > 1
        and squareIsOutdoor(path[#path])
end

function Navigation.retreatTarget(actor, snapshot)
    local utility = U()
    if not utility or not utility.isValidActor(actor) then return nil, { source = "none", reason = "invalid_actor" } end
    local currentSquare = utility.squareOf(actor)
    local state = stateFor(actor)
    observeSquare(state, currentSquare)
    -- Senses has already ranked and live-validated these local topology nodes.
    -- In an indoor combat pulse, use one immediately rather than synchronously
    -- running the up-to-160-node outdoor Dijkstra (and possibly its vegetation
    -- retry) before the companion is allowed to move away from a bite.
    if currentSquare and not squareIsOutdoor(currentSquare)
        and type(snapshot) == "table" and type(snapshot.escapeSquares) == "table" then
        for _, candidate in ipairs(snapshot.escapeSquares) do
            if type(candidate) == "table" and candidate.square ~= nil
                and utility.isSquareFree(candidate.square) then
                return candidate.square, {
                    source = "validated_local_escape",
                    danger = tonumber(candidate.danger) or 0,
                    outdoors = candidate.outdoors == true,
                    distance = tonumber(candidate.distance),
                    traversalCost = tonumber(candidate.traversalCost),
                    snapshotTime = snapshot.time,
                    validated = true,
                }
            end
        end
    end
    local target, plan = chooseRememberedEgress(state, currentSquare, utility.nowMs(), snapshot, actor)
    if target then
        plan.snapshotTime = type(snapshot) == "table" and snapshot.time or nil
        return target, plan
    end
    return nil, plan
end

function Navigation.reset(actor)
    if actor then
        Navigation.cancel(actor, "reset")
    else
        states = setmetatable({}, { __mode = "k" })
        curtainTimes = setmetatable({}, { __mode = "k" })
        lockedRooms = {}
        Navigation._clearance = { facts = {}, order = {}, serial = 0, limit = 2048 }
        SC.WorkRoutes.reset()
        T().reset()
        V().reset()
        if SC.LadderNavigation then SC.LadderNavigation.reset() end
    end
end

return Navigation
