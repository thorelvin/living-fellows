-- SPDX-License-Identifier: MIT

if type(require) == "function" then
    pcall(require, "SCCall")
    pcall(require, "SCConfig")
    pcall(require, "SCNativeList")
end

LivingFellows = LivingFellows or {}
local SC = LivingFellows

SC.GameplayUtil = SC.GameplayUtil or {}
local U = SC.GameplayUtil

-- Feature modules register during load. Keep the sorted lists on the utility
-- table so reloading this file does not forget the loaded producers.
U._featureHooks = U._featureHooks or {
    workOwnership = {}, containerChanged = {}, transferGuard = {}, sleepProbe = {},
}
local featureHooks = U._featureHooks
featureHooks.dropGuard = featureHooks.dropGuard or {}

local function registerFeatureHook(group, name, callback, order)
    local handlers = {}
    for _, entry in ipairs(featureHooks[group]) do
        if entry.name ~= name then handlers[#handlers + 1] = entry end
    end
    handlers[#handlers + 1] = { name = name, callback = callback, order = order or 0 }
    table.sort(handlers, function(first, second)
        if first.order ~= second.order then return first.order < second.order end
        return first.name < second.name
    end)
    featureHooks[group] = handlers
end

function U.onWorkOwnershipMutation(name, callback, order)
    registerFeatureHook("workOwnership", name, callback, order)
end

function U.onContainerChanged(name, callback, order)
    registerFeatureHook("containerChanged", name, callback, order)
end

function U.addTransferGuard(name, callback, order)
    registerFeatureHook("transferGuard", name, callback, order)
end

function U.addSleepProbe(name, callback, order)
    registerFeatureHook("sleepProbe", name, callback, order)
end

function U.registerDropGuard(name, callback)
    registerFeatureHook("dropGuard", name, callback)
end

local function notifyFeatureHooks(handlers, ...)
    for _, handler in ipairs(handlers) do pcall(handler.callback, ...) end
end

local function anyFeatureHook(handlers, value)
    for _, handler in ipairs(handlers) do
        if handler.callback(value) then return true end
    end
    return false
end

-- Gameplay code reads the canonical shared configuration. Keep this proxy
-- immutable and dynamic so development hot reloads retain one source of truth.
local readOnlyDefaults = {}
setmetatable(readOnlyDefaults, {
    __index = function(_, key)
        local config = SC.Config
        return type(config) == "table" and type(config._gameplayDefault) == "function"
            and config._gameplayDefault(key) or nil
    end,
    __newindex = function()
        error("LivingFellows gameplay defaults are immutable", 2)
    end,
    __metatable = false,
})
U.Defaults = readOnlyDefaults
local weakActorState = setmetatable({}, { __mode = "k" })
local circuitState = setmetatable({}, { __mode = "k" })
local globalCircuits = {}
local diagnostics = {}
-- A last-resort owner for an exact item whose native world removal succeeded
-- but whose destination and world reconstruction both rejected it. Kahlua does
-- not provide working weak tables, so records are removed explicitly as soon as
-- either a container or the world becomes the verified owner.
local pendingWorldRecoveryByItem = {}
local pendingWorldRecoveryByWorld = {}
local spatialReadBatch = nil
local nativeCallTracer = nil
local itemIdentitySerial = 0
local ITEM_IDENTITY_KEY = "LF_ItemStableId"

function U.setNativeCallTracer(callback)
    nativeCallTracer = type(callback) == "function" and callback or nil
    if SC.Call and type(SC.Call.setNativeCallTracer) == "function" then
        SC.Call.setNativeCallTracer(nativeCallTracer)
    end
    return nativeCallTracer ~= nil
end

function U.withSpatialReadBatch(callback, ...)
    if type(callback) ~= "function" then error("spatial read callback is required", 2) end
    if spatialReadBatch ~= nil then return callback(...) end
    spatialReadBatch = { positions = {}, squares = {} }
    local values = SC.Call.pack(pcall(callback, ...))
    spatialReadBatch = nil
    if values[1] ~= true then error(values[2], 0) end
    return SC.Call.unpack(values, 2, values.n)
end

function U.invalidateSpatial(value)
    if spatialReadBatch == nil or value == nil then return false end
    spatialReadBatch.positions[value] = nil
    spatialReadBatch.squares[value] = nil
    return true
end

function U.call(obj, methodName, ...)
    if SC.Call and type(SC.Call.value) == "function" then
        return SC.Call.value(obj, methodName, ...)
    end
    if nativeCallTracer ~= nil then nativeCallTracer(methodName) end
    if obj == nil then return nil, false end
    local okMethod, method = pcall(function() return obj[methodName] end)
    if not okMethod or type(method) ~= "function" then return nil, false end
    local ok, a, b, c, d = pcall(method, obj, ...)
    if not ok then
        if SC.Call and type(SC.Call.logEngineFailure) == "function" then
            SC.Call.logEngineFailure(methodName, a)
        end
        return nil, false, tostring(a)
    end
    return a, true, b, c, d
end

function U.hasMethod(obj, methodName)
    if obj == nil then return false end
    if SC.Call and type(SC.Call.resolve) == "function" then
        return SC.Call.resolve(obj, methodName) == true
    end
    local ok, value = pcall(function() return obj[methodName] end)
    return ok and type(value) == "function"
end

function U.nowMs()
    if type(getTimestampMs) == "function" then
        local ok, value = pcall(getTimestampMs)
        local numeric = ok and tonumber(value) or nil
        if numeric ~= nil then return numeric end
    end
    if type(getGameTime) == "function" then
        local ok, gameTime = pcall(getGameTime)
        if ok and gameTime then
            local age, ageOk = U.call(gameTime, "getWorldAgeHours")
            if ageOk and type(age) == "number" then return math.floor(age * 3600000) end
        end
    end
    return math.floor((os.clock and os.clock() or 0) * 1000)
end

-- Short physical actions can measure simulated play without counting an
-- overnight wall-clock gap while the stock game delivers no active ticks.
local activeClockAt, activeClockFrame, activeClockWallAt
function U.advanceActiveClock(frame)
    if frame ~= nil and frame == activeClockFrame then return end
    activeClockFrame = frame
    local wallAt = U.nowMs()
    local wallDelta = activeClockWallAt and wallAt - activeClockWallAt or 0
    activeClockWallAt = wallAt
    activeClockAt = activeClockAt or wallAt
    if type(isGamePaused) == "function" and isGamePaused() then return end
    local gameTime = type(getGameTime) == "function" and getGameTime() or nil
    local seconds, known = U.call(gameTime, "getRealworldSecondsSinceLastUpdate")
    local delta = known and tonumber(seconds)
    delta = delta and delta == delta and delta < math.huge and delta >= 0
        and delta * 1000 or wallDelta
    activeClockAt = activeClockAt + math.max(0, math.min(delta, 250))
end

function U.activeNowMs()
    return activeClockAt
end

-- For time the player should get in full: it stands still while the game is paused.
function U.playMs()
    return activeClockAt or U.nowMs()
end

function U.config(key)
    return SC.Config.get(key)
end

function U.clamp(value, low, high)
    if value < low then return low end
    if value > high then return high end
    return value
end

function U.copyShallow(source)
    local target = {}
    if type(source) == "table" then
        for key, value in pairs(source) do target[key] = value end
    end
    return target
end

function U.actorState(actor, suppliedRuntime)
    if type(suppliedRuntime) == "table" then return suppliedRuntime end
    if actor == nil then return {} end
    local state = weakActorState[actor]
    if not state then
        state = {}
        weakActorState[actor] = state
    end
    return state
end

function U.peekActorState(actor)
    return actor and weakActorState[actor] or nil
end

function U.clearActorState(actor)
    if actor then
        if type(U.releaseWorldRecoveryOwner) == "function" then
            U.releaseWorldRecoveryOwner(actor)
        end
        weakActorState[actor] = nil
        circuitState[actor] = nil
    else
        weakActorState = setmetatable({}, { __mode = "k" })
        circuitState = setmetatable({}, { __mode = "k" })
        globalCircuits = {}
        diagnostics = {}
        pendingWorldRecoveryByItem = {}
        pendingWorldRecoveryByWorld = {}
    end
end

function U.idOf(actor)
    if actor == nil then return nil end
    local registry = SC.Registry
    if registry and type(registry.idOf) == "function" then
        local registeredId = registry.idOf(actor)
        if registeredId ~= nil then return registeredId end
    end
    local modData, ok = U.call(actor, "getModData")
    if ok and type(modData) == "table" and type(modData.SC_Id) == "string" then
        return modData.SC_Id
    end
    local id, idOk = U.call(actor, "getOnlineID")
    if idOk and id ~= nil then return "runtime-" .. tostring(id) end
    return tostring(actor)
end

function U.stableHash(value)
    local textValue = tostring(value or "")
    local hash = 216613626
    for index = 1, #textValue do
        hash = (hash * 16777619 + string.byte(textValue, index)) % 2147483647
    end
    return hash
end

-- Native inventory ids are runtime identities: companion persistence recreates
-- items and therefore assigns fresh native ids.  Work receipts need an identity
-- which follows the exact item through that recreation, so keep a small
-- mod-owned token in item ModData (which SCPersistence already round-trips).
function U.itemStableId(item, create)
    if item == nil then return nil end
    local data = U.modData(item)
    if type(data) ~= "table" then return nil end
    local existing = data[ITEM_IDENTITY_KEY]
    if type(existing) == "string" and existing ~= "" then return existing end
    if create ~= true then return nil end
    itemIdentitySerial = itemIdentitySerial + 1
    local nativeId = select(1, U.call(item, "getID"))
    local token = "lf-item:" .. tostring(U.nowMs()) .. ":"
        .. tostring(itemIdentitySerial) .. ":"
        .. tostring(U.stableHash(tostring(item) .. ":" .. tostring(nativeId)))
    data[ITEM_IDENTITY_KEY] = token
    if data[ITEM_IDENTITY_KEY] ~= token then return nil end
    notifyFeatureHooks(featureHooks.workOwnership)
    return token
end

function U.isDue(actor, slot, intervalMs, now)
    if not actor or not slot or not intervalMs then return true end
    local runtime = U.actorState(actor)
    runtime.timers = runtime.timers or {}
    runtime.timerIntervals = runtime.timerIntervals or {}
    local current = now or U.nowMs()
    local due = runtime.timers[slot]
    if due == nil then
        local phase = U.stableHash(U.idOf(actor) .. ":" .. slot) % math.max(1, intervalMs)
        due = current - (current % intervalMs) + phase
        if due <= current then due = due + intervalMs end
        runtime.timers[slot] = due
        runtime.timerIntervals[slot] = intervalMs
        return false
    end
    local previousInterval = runtime.timerIntervals[slot]
    if previousInterval and intervalMs < previousInterval and due - current > intervalMs then
        due = current + intervalMs
        runtime.timers[slot] = due
    end
    runtime.timerIntervals[slot] = intervalMs
    if current < due then return false end
    runtime.timers[slot] = due + intervalMs
    if runtime.timers[slot] <= current then runtime.timers[slot] = current + intervalMs end
    return true
end

local function outputDiagnostic(textValue)
    if type(print) == "function" then print(textValue) end
end

function U.diagnostic(subsystem, actor, message)
    local actorId = U.idOf(actor) or "global"
    local key = tostring(subsystem) .. ":" .. tostring(actorId)
    local now = U.nowMs()
    local nextAllowed = diagnostics[key] or 0
    if now < nextAllowed then return end
    diagnostics[key] = now + (U.config("diagnosticCooldownMs"))
    outputDiagnostic("[LivingFellows/" .. tostring(subsystem) .. "] actor="
        .. tostring(actorId) .. " " .. tostring(message))
end

function U.safeSubsystem(subsystem, actor, callback, ...)
    -- Core scheduler/runtime and gameplay modules share one circuit state when
    -- diagnostics is loaded.  Keep the local implementation only as a narrow
    -- standalone-test fallback for this utility module.
    if SC.Diagnostics and type(SC.Diagnostics.guard) == "function" then
        local actorId = U.idOf(actor)
        if SC.Performance and type(SC.Performance.isTracing) == "function"
            and SC.Performance.isTracing() == true then
            local token = SC.Performance.beginScope(subsystem)
            local started = U.nowMs()
            local values = SC.Call.pack(pcall(
                SC.Diagnostics.guard, subsystem, actorId, callback, ...))
            SC.Performance.endScope(token)
            SC.Performance.record("subsystem." .. tostring(subsystem), actorId,
                U.nowMs() - started)
            if values[1] ~= true then error(values[2], 0) end
            return SC.Call.unpack(values, 2, values.n)
        end
        return SC.Diagnostics.guard(subsystem, actorId, callback, ...)
    end
    local now = U.nowMs()
    local bucket
    if actor then
        bucket = circuitState[actor]
        if not bucket then
            bucket = {}
            circuitState[actor] = bucket
        end
    else
        bucket = globalCircuits
    end
    local circuit = bucket[subsystem]
    if not circuit then
        circuit = { failures = 0, disabledUntil = 0 }
        bucket[subsystem] = circuit
    end
    if circuit.disabledUntil > now then return false, "disabled" end
    local ok, a, b, c = pcall(callback, ...)
    if ok then
        circuit.failures = 0
        return true, a, b, c
    end
    circuit.failures = circuit.failures + 1
    U.diagnostic(subsystem, actor, a)
    if circuit.failures >= (U.config("circuitBreakerErrors")) then
        circuit.disabledUntil = now + (U.config("circuitBreakerResetMs"))
        circuit.failures = 0
    end
    return false, a
end

function U.position(value)
    if value == nil then return nil end
    if type(value) == "table" and type(value.x) == "number" and type(value.y) == "number" then
        return value.x, value.y, value.z or 0
    end
    local cached = spatialReadBatch and spatialReadBatch.positions[value] or nil
    if cached ~= nil then
        if cached == false then return nil end
        return cached[1], cached[2], cached[3]
    end
    local x, xOk = U.call(value, "getX")
    local y, yOk = U.call(value, "getY")
    local z, zOk = U.call(value, "getZ")
    if xOk and yOk then
        local resolvedZ = zOk and z or 0
        if spatialReadBatch then spatialReadBatch.positions[value] = { x, y, resolvedZ } end
        return x, y, resolvedZ
    end
    if spatialReadBatch then spatialReadBatch.positions[value] = false end
    return nil
end

-- The square an interaction is measured against. A world object removed from
-- the map -- a container looted away, a door destroyed, a chunk unloaded --
-- keeps its Lua reference but loses its square, and Build 42's
-- IsoObject.getX() dereferences that square without checking it. Standing the
-- object in for its own square therefore threw inside the pcall that wraps the
-- read and still cost a full Java and Lua stack trace in the log for every
-- attempt. Only a value that is itself a square may stand in for one; an
-- object that has a square accessor and no square is nowhere.
function U.interactionCentre(objectOrSquare)
    if objectOrSquare == nil then return nil end
    local square = U.squareOf(objectOrSquare)
    if square ~= nil then return square end
    if U.hasMethod(objectOrSquare, "getSquare")
        or U.hasMethod(objectOrSquare, "getCurrentSquare") then
        return nil
    end
    return objectOrSquare
end

function U.squareOf(value)
    if value == nil then return nil end
    if type(value) == "table" and value.square ~= nil then return value.square end
    local cached = spatialReadBatch and spatialReadBatch.squares[value] or nil
    if cached ~= nil then return cached ~= false and cached or nil end
    if U.hasMethod(value, "getSquare") then
        local square, ok = U.call(value, "getSquare")
        if ok and square ~= nil then
            if spatialReadBatch then spatialReadBatch.squares[value] = square end
            return square
        end
    end
    if U.hasMethod(value, "getCurrentSquare") then
        local square, ok = U.call(value, "getCurrentSquare")
        if ok and square ~= nil then
            if spatialReadBatch then spatialReadBatch.squares[value] = square end
            return square
        end
    end
    -- Native passengers legitimately have no ordinary current square. Their
    -- vehicle square remains the loaded origin for senses and safety checks.
    if U.hasMethod(value, "getVehicle") then
        local vehicle, vehicleOk = U.call(value, "getVehicle")
        if vehicleOk and vehicle ~= nil then
            local square, squareOk = U.call(vehicle, "getSquare")
            if squareOk and square ~= nil then
                if spatialReadBatch then spatialReadBatch.squares[value] = square end
                return square
            end
        end
    end
    if U.hasMethod(value, "getX") and U.hasMethod(value, "isFree") then return value end
    if spatialReadBatch then spatialReadBatch.squares[value] = false end
    return nil
end

function U.distanceSq(a, b)
    local ax, ay, az = U.position(a)
    local bx, by, bz = U.position(b)
    if not ax or not bx then return math.huge end
    local dx, dy = ax - bx, ay - by
    local dz = (az or 0) - (bz or 0)
    return dx * dx + dy * dy + dz * dz * 9
end

function U.distance(a, b)
    local value = U.distanceSq(a, b)
    if value == math.huge then return value end
    return math.sqrt(value)
end

-- Square APIs expose the north-west tile corner while characters and explicit
-- world targets expose their collision-centre coordinates.  Keep that contract
-- in one place so arrival checks do not disagree at doors or stop half a tile
-- away from an exact world position.
function U.targetPosition(target, targetKind)
    local x, y, z = U.position(target)
    if x == nil then return nil end
    local kind = targetKind
    if kind == nil then
        local square = U.squareOf(target)
        kind = square == target and "square" or "world"
    end
    if kind == "square" then
        return math.floor(x) + 0.5, math.floor(y) + 0.5, math.floor(z or 0)
    end
    return x, y, z or 0
end

function U.arrived(actor, target, options)
    options = type(options) == "table" and options or {}
    local ax, ay, az = U.position(actor)
    local tx, ty, tz = U.targetPosition(target, options.targetKind)
    if ax == nil or tx == nil then return false, math.huge end
    local dx, dy, dz = ax - tx, ay - ty, (az or 0) - (tz or 0)
    local distance = math.sqrt(dx * dx + dy * dy + dz * dz * 9)
    return distance <= (tonumber(options.distance) or 0.6), distance
end

function U.cell()
    local cached = spatialReadBatch and spatialReadBatch.cell
    if cached ~= nil then return cached or nil end
    if type(getCell) == "function" then
        local ok, cell = pcall(getCell)
        if ok then
            if spatialReadBatch then spatialReadBatch.cell = cell or false end
            return cell
        end
    end
    if spatialReadBatch then spatialReadBatch.cell = false end
    return nil
end

function U.gridSquare(x, y, z)
    local cell = U.cell()
    if not cell then return nil end
    local square, ok = U.call(cell, "getGridSquare", math.floor(x), math.floor(y), math.floor(z or 0))
    if ok then return square end
    return nil
end

function U.loadedSquare(target)
    local square = U.squareOf(target)
    if square then return square end
    local x, y, z = U.position(target)
    if x then return U.gridSquare(x, y, z) end
    return nil
end

function U.listSize(list)
    return SC.NativeList.size(list)
end

function U.listGet(list, index)
    local value = SC.NativeList.get(list, index)
    return value
end

-- `offset` lets a caller walk a long list in bounded slices across several
-- passes instead of re-reading the same prefix forever.
function U.each(list, limit, callback, offset)
    local size = U.listSize(list)
    offset = math.max(0, math.floor(tonumber(offset) or 0))
    if offset >= size then return end
    local count = math.min(size - offset, limit or math.huge)
    for index = offset, offset + count - 1 do
        local value = U.listGet(list, index)
        if value ~= nil and callback(value, index) == false then break end
    end
end

function U.instanceOf(value, className)
    if value == nil then return false end
    if type(instanceof) == "function" then
        local ok, result = pcall(instanceof, value, className)
        if ok then return result == true end
    end
    if type(value) == "table" then
        return value.__class == className or value.className == className
    end
    return false
end

-- Project A-Life uses IsoZombie bodies for living NPCs. Its owned marker is
-- present on both server-created and client-mirrored shells; avoid allocating
-- mod data on ordinary zombies during the hot perception scan.
function U.isALifeNpc(value)
    if SC.role("externalNpcRecognition") then return SC.role("externalNpcRecognition").owns(value) end
    if value == nil then return false end
    local hasData, hasDataOk = U.call(value, "hasModData")
    if hasDataOk and hasData ~= true then return false end
    local data, dataOk = U.call(value, "getModData")
    if not dataOk and type(value) == "table" then
        data = value.modData or value.__modData
    end
    return type(data) == "table" and (data.ProjectALifeOwned == true
        or data.ProjectALifeActor == true)
end

-- A-Life owns the stance decision. Its combat phase alone is insufficient:
-- an NPC may be fighting zombies or another faction rather than our party.
function U.isALifeHostileToParty(shell, player, companion)
    if SC.role("externalNpcRecognition") and companion then
        return SC.role("externalNpcRecognition").relationship(shell, companion) == "hostile"
    end
    if not U.isALifeNpc(shell) or U.isGoneTarget(shell) then return false end
    local data, dataOk = U.call(shell, "getModData")
    if not dataOk and type(shell) == "table" then data = shell.modData or shell.__modData end
    local uid = type(data) == "table" and data.ProjectALifeUID or nil
    local alife = type(_G) == "table" and rawget(_G, "ProjectALife") or nil
    local registry = type(alife) == "table" and alife.ActorRegistry or nil
    local relations = type(alife) == "table" and alife.Relations or nil
    local record
    local lookup = type(registry) == "table"
        and (type(registry.peek) == "function" and registry.peek
            or registry.read) or nil
    if uid ~= nil and type(lookup) == "function" then
        local readOk, value = pcall(lookup, tostring(uid))
        if readOk and type(value) == "table" then
            record = value
            local shellGeneration = type(data) == "table"
                and tonumber(data.ProjectALifeGeneration) or nil
            local actorGeneration = tonumber(record.generation)
            if shellGeneration ~= nil and actorGeneration ~= nil
                and shellGeneration ~= actorGeneration then return false end
        end
    end
    local target, targetOk = U.call(shell, "getTarget")
    if targetOk and target ~= nil and (target == player or target == companion) then
        return true
    end
    if record == nil or player == nil or type(relations) ~= "table"
        or type(relations.hostileToPlayer) ~= "function" then return false end
    local stanceOk, hostile = pcall(relations.hostileToPlayer, record, player)
    return stanceOk and hostile == true
end

function U.isALifeHordeHeld(value)
    if value == nil then return false end
    local hasData, hasDataOk = U.call(value, "hasModData")
    if hasDataOk and hasData ~= true then return false end
    local data, dataOk = U.call(value, "getModData")
    if not dataOk and type(value) == "table" then
        data = value.modData or value.__modData
    end
    return type(data) == "table" and data.ALifeHold ~= nil
end

function U.isBanditsNpc(value)
    return SC.role("hostileNpcOwnership") ~= nil and SC.role("hostileNpcOwnership").owns(value) == true
end

function U.isStayWithMeNpc(value)
    return SC.role("externalFollowerOwnership") ~= nil and SC.role("externalFollowerOwnership").owns(value) == true
end

-- Another mod's NPC that an add-on defined (lf.npcs.define). The
-- owner leaves bodies of Stay With Me, A-Life and Bandits to them.
function U.isAddonNpc(value)
    local role = SC.role("addonNpcRecognition")
    return role ~= nil and role.owns(value) == true
end

function U.isExternalHuman(value)
    return U.isStayWithMeNpc(value) or U.isALifeNpc(value) or U.isBanditsNpc(value)
        or U.isAddonNpc(value)
end

function U.isZombie(value)
    if value == nil then return false end
    local zombie = U.instanceOf(value, "IsoZombie")
    if not zombie then
        local reported, ok = U.call(value, "isZombie")
        zombie = ok and reported == true
    end
    return zombie and not U.isExternalHuman(value)
end

function U.isDead(value)
    if value == nil then return true end
    local dead, ok = U.call(value, "isDead")
    if ok and dead == true then return true end
    -- A zombie can reach zero health one update before Build 42 publishes its
    -- terminal isDead flag. Treat that transition as dead as well so perception
    -- and combat cannot select the corpse for one more attack.
    local health, healthOk = U.call(value, "getHealth")
    if healthOk and type(health) == "number" and health <= 0 then return true end
    -- A corpse has no instance isDead (IsoDeadBody only has a static one) but
    -- still answers isZombie(); it is dead all the same.
    if not ok and U.instanceOf(value, "IsoDeadBody") then return true end
    return false
end

-- Build 42 turns a corpse that is being dragged back into a stand-in zombie
-- (isReanimatedForGrappleOnly) for the grapple animation. It is in the zombie
-- list, reports isDead() false and lies on the floor, so perception and combat
-- must treat it as the corpse it is.
function U.isCorpseProxy(value)
    if value == nil then return false end
    local grappleOnly, ok = U.call(value, "isReanimatedForGrappleOnly")
    if ok then return grappleOnly == true end
    return U.instanceOf(value, "IsoDeadBody")
end

-- A target that no longer counts: dead, a corpse or its dragged stand-in, or
-- an object that has left the world. Build 42 recycles a dead zombie's object
-- into a reuse pool and resets it to full health while its corpse lies where
-- it fell; a kept reference to it looks like a live zombie on the corpse and
-- drew endless swings at the body.
function U.isGoneTarget(value)
    if U.isDead(value) or U.isCorpseProxy(value) then return true end
    local exists, ok = U.call(value, "isExistInTheWorld")
    if not ok or exists ~= false then return false end
    -- An external human's owned zombie shell can report false while loaded.
    -- Check its local square membership, rather than querying the global zombie
    -- list for every candidate. The ordinary-zombie path keeps the native flag.
    if U.isExternalHuman(value) then
        local square = U.squareOf(value)
        local present = false
        U.squareMovingObjects(square, function(candidate)
            if candidate == value then present = true; return false end
        end, 64)
        if present then return false end
    end
    return true
end

function U.nativeHealth(value)
    if value == nil then return 0 end
    local body, bodyOk = U.call(value, "getBodyDamage")
    if bodyOk and body then
        local health, healthOk = U.call(body, "getHealth")
        if healthOk and type(health) == "number" then return health end
    end
    local health, healthOk = U.call(value, "getHealth")
    if healthOk and type(health) == "number" then return health end
    return 100
end

function U.isValidActor(actor)
    if actor == nil or U.isDead(actor) then return false end
    local square = U.squareOf(actor)
    return square ~= nil
end

function U.isCompanion(actor)
    local actorService = SC.Actor
    if type(actorService) ~= "table" or type(actorService.isCompanion) ~= "function" then return false end
    local ok, result = pcall(actorService.isCompanion, actor)
    if not ok then ok, result = pcall(actorService.isCompanion, actorService, actor) end
    return ok and result == true
end

function U.stop(actor)
    local actorService = SC.Actor
    if type(actorService) ~= "table" or type(actorService.stop) ~= "function" then return false end
    local ok, result = pcall(actorService.stop, actor)
    if not ok then ok, result = pcall(actorService.stop, actorService, actor) end
    return ok and result == true
end

function U.move(actor, mode, intent)
    local actorService = SC.Actor
    if type(actorService) ~= "table" or type(actorService.setMovement) ~= "function" then
        return false, "actor_executor_unavailable"
    end
    local safeIntent = type(intent) == "table" and intent or { action = intent }
    safeIntent.humanAnimationOnly = true
    local ok, result, reason = pcall(actorService.setMovement, actor, mode, safeIntent)
    if not ok then
        ok, result, reason = pcall(actorService.setMovement, actorService, actor, mode, safeIntent)
    end
    if not ok then return false, tostring(result) end
    return result == true, reason
end

function U.modData(value)
    local data, ok = U.call(value, "getModData")
    if ok and type(data) == "table" then return data end
    if type(value) == "table" then
        value.__modData = value.__modData or {}
        return value.__modData
    end
    return nil
end

function U.objectLabel(object)
    if object == nil then return "none" end
    -- Several Build 42 state-machine singletons are intentionally not exposed
    -- as ordinary Kahlua objects. Indexing one to probe getObjectName/getType/
    -- getName prints a full exception even inside pcall. Their stable tostring
    -- already contains the useful class name, so resolve it before any method
    -- lookup. This keeps blocker diagnostics safe during BumpedState.
    local rawLabel = tostring(object):gsub("[%c]", " ")
    local stateName = string.match(rawLabel, "([%w_$]+State)@")
    if stateName then return stateName end
    for _, methodName in ipairs({ "getObjectName", "getType", "getName" }) do
        local value, ok = U.call(object, methodName)
        if ok and value ~= nil and tostring(value) ~= "" then
            return tostring(value):gsub("[%c]", " ")
        end
    end
    if type(object) == "table" then
        return tostring(object.__class or object.className or object.type or "table")
    end
    return rawLabel
end

function U.squareStaticBlocker(square)
    if not square then return nil, "missing_square" end
    -- Vehicles occupy a polygon rather than an IsoObject slot. Build 42 exposes
    -- the overlapping vehicle through the square, so include it in the same
    -- passability test used by the Lua A* planner. Without this, routes are drawn
    -- through parked cars and only discover the collision after Rick reaches the
    -- bodywork.
    local vehicle, vehicleOk = U.call(square, "getVehicleContainer")
    if vehicleOk and vehicle ~= nil then return vehicle, "vehicle" end
    local solid, solidOk = U.call(square, "isSolid")
    if solidOk and solid then return square, "solid_square" end
    -- Glass walls and several modded collision tiles report transparent-solid
    -- without also reporting ordinary solid.  They are just as impassable to a
    -- player capsule and must not be left for the native mover to discover at
    -- the end of an otherwise-valid Lua route.
    local solidTrans, solidTransOk = U.call(square, "isSolidTrans")
    if solidTransOk and solidTrans then return square, "solid_transparent" end
    local found, kind
    U.squareObjects(square, function(object)
        local moved, movedOk = U.call(object, "isMovedThumpable")
        if movedOk and moved == true then
            found, kind = object, "moved_object"
            return false
        end
        local blockAll, blockOk = U.call(object, "isBlockAllTheSquare")
        local thumpable, thumpOk = U.call(object, "isThumpable")
        local stairs, stairsOk = U.call(object, "isStairsObject")
        if blockOk and blockAll == true and (not stairsOk or stairs ~= true) then
            -- Moveable furniture such as rubbish bins can block the whole square
            -- while explicitly reporting isThumpable() == false. Requiring a
            -- thumpable object here made A* route through the occupied tile and
            -- left the native collision capsule to discover it beside a car.
            found = object
            kind = ((thumpOk and thumpable == true)
                or U.instanceOf(object, "IsoThumpable"))
                and "full_square_thumpable" or "full_square_object"
            return false
        end
    end, 64)
    if found then return found, kind end
    local floor, floorOk = U.call(square, "TreatAsSolidFloor")
    if floorOk and not floor then return square, "missing_floor" end
    return nil, nil
end

-- The thing a companion is most likely wedged against on an otherwise free
-- tile. Chairs, flowerpots, bins and tables occupy part of a square, so none of
-- them is solid, moved-thumpable or block-all -- the tile reads free, a route is
-- planned into it, and the native capsule stops the companion halfway in. The
-- blocker was then recorded as "unknown" with no object at all, so nothing
-- downstream could learn or report anything. This names the culprit.
--
-- Navigation also uses this for actions that require a clear standing tile.
function U.squareOccupyingObject(square, ignoredObjects)
    if not square then return nil, nil end
    local found, label
    U.squareObjects(square, function(object)
        if type(ignoredObjects) == "table" and ignoredObjects[object] then return end
        if U.instanceOf(object, "IsoWorldInventoryObject") then return end
        -- Something a person can put a mug on is something a person walks into.
        local offset, offsetOk = U.call(object, "getSurfaceOffset")
        local container, containerOk = U.call(object, "getContainer")
        -- Build 42's stools can have collision geometry and a Surface sprite
        -- property while the IsoObject accessors above report empty.
        local sprite = select(1, U.call(object, "getSprite"))
        local properties = select(1, U.call(sprite, "getProperties"))
        local surface = select(1, U.call(properties, "get", "Surface"))
        if (offsetOk and (tonumber(offset) or 0) > 0)
            or (containerOk and container ~= nil)
            or (tonumber(surface) or 0) > 0 then
            found = object
            label = U.objectLabel(object)
            return false
        end
    end, 32)
    return found, label
end

-- Character bodies occupy a capsule, not their entire map tile. This is used
-- by execution traffic checks; planner crowd costs can remain conservative.
function U.bodyBlocksSegmentAt(ax, ay, ox, oy, toX, toY, clearance)
    if ax == nil or ox == nil or toX == nil or toY == nil then return true end
    local dx, dy = toX - ax, toY - ay
    local lengthSq = dx * dx + dy * dy
    local projection = lengthSq > 0.000001 and ((ox - ax) * dx + (oy - ay) * dy) / lengthSq or 0
    projection = math.max(0, math.min(1, projection))
    local nearX, nearY = ax + dx * projection, ay + dy * projection
    local radius = tonumber(clearance) or U.config("navigationBodyClearance")
    local distanceSq = (ox - nearX)^2 + (oy - nearY)^2
    local startDistanceSq = (ox - ax)^2 + (oy - ay)^2
    local endDistanceSq = (ox - toX)^2 + (oy - toY)^2
    -- A body already touching us must not forbid a step that cleanly separates.
    if startDistanceSq < radius * radius and projection <= 0.001
        and endDistanceSq > startDistanceSq + 0.01 then return false end
    return distanceSq < radius * radius
end

function U.bodyBlocksSegment(other, actor, toX, toY, clearance)
    if other == nil or other == actor or not U.sameFloor(other, actor) then return false end
    local ax, ay = U.position(actor)
    local ox, oy = U.position(other)
    return U.bodyBlocksSegmentAt(ax, ay, ox, oy, toX, toY, clearance)
end

function U.movingBlocker(square, actor, options)
    local found, kind
    U.squareMovingObjects(square, function(other)
        if other == actor then return end
        -- Build 42 briefly turns a dragged corpse into a grapple-only zombie.
        -- It follows the hauler and must not become traffic in its own route.
        if U.isCorpseProxy(other) then return end
        local collidable, collisionKnown = U.call(other, "isCollidable")
        if collisionKnown and collidable == false then return end
        -- Giblets, blood drops and particles are IsoMovingObjects too. Only
        -- physical pushables and living character bodies are traffic.
        local character = U.isZombie(other) or U.isExternalHuman(other) or U.isCompanion(other)
            or U.instanceOf(other, "IsoPlayer") or U.instanceOf(other, "IsoGameCharacter")
            or U.instanceOf(other, "IsoAnimal") or U.hasMethod(other, "getBodyDamage")
        if not character and not U.instanceOf(other, "IsoPushableObject") then return end
        if options and options.swept == true and actor then
            local tx, ty = U.position(square)
            tx, ty = options.toX or (tx and tx + 0.5), options.toY or (ty and ty + 0.5)
            if not U.bodyBlocksSegment(other, actor, tx, ty, options.clearance) then return end
        end
        if other ~= actor and U.instanceOf(other, "IsoPushableObject") then
            -- Wheelie bins and legacy pushables live in getMovingObjects(), not
            -- the square's IsoObject list. Companions have no authoritative
            -- player push action, so planning through them only creates a
            -- collision/replan loop.
            found, kind = other, "pushable_object"
            return false
        elseif other ~= actor and not U.isDead(other) then
            found = other
            if U.isZombie(other) then kind = "zombie_crowd"
            elseif U.isCompanion(other) then kind = "companion_crowd"
            elseif U.instanceOf(other, "IsoPlayer") then kind = "player_crowd"
            elseif U.instanceOf(other, "IsoAnimal") or U.hasMethod(other, "isAnimal") then
                local animal, ok = U.call(other, "isAnimal")
                kind = (not ok or animal == true) and "animal_crowd" or "actor_crowd"
            else kind = "actor_crowd" end
            if options and options.preferNonFriendly == true
                and (kind == "companion_crowd" or kind == "player_crowd") then
                return
            end
            return false
        end
    end, 24)
    return found, kind
end

function U.movementStateBlocker(actor)
    if not actor then return nil end
    -- Inspect the concrete state before the broad isBlockMovement flag. A
    -- native BumpedState sets that flag too; returning generic movement_locked
    -- hid the short collision owner and made navigation wait the full twelve-
    -- second animation timeout instead of releasing stale forward input.
    local checks = {
        { "isKnockedDown", "knocked_down" },
        { "isCompanionVerticalClimbProtected", "climbing" },
        { "isCompanionTraversalActive", "climbing" },
        { "isClimbing", "climbing" },
    }
    for _, check in ipairs(checks) do
        local value, ok = U.call(actor, check[1])
        if ok and value == true then return check[2] end
    end
    local current, currentOk = U.call(actor, "getCurrentState")
    if currentOk and current ~= nil then
        local name
        if type(getClassSimpleName) == "function" then
            local ok, value = pcall(getClassSimpleName, current)
            if ok then name = tostring(value) end
        end
        name = name or U.objectLabel(current)
        local lower = string.lower(name)
        if string.find(lower, "bumpedstate", 1, true)
            or string.find(lower, "bumpstate", 1, true) then
            return "bumped_state", current
        end
        if string.find(lower, "collidewithwall", 1, true) then return "wall_collision_state", current end
        if string.find(lower, "climb", 1, true) then return "climbing", current end
        if string.find(lower, "knock", 1, true) or string.find(lower, "getup", 1, true) then
            return "knocked_down", current
        end
        if string.find(lower, "playeronbedstate", 1, true)
            or string.find(lower, "sitonfurniture", 1, true) then
            -- Furniture posture is a known native owner.  Classifying it
            -- separately prevents navigation from treating a legitimate bed
            -- pose as an unknown collision and attempting lateral/stuck
            -- recovery through the furniture.  NativeActions leaves this
            -- posture before accepting a movement action.
            return "furniture_state", current
        end
        if string.find(lower, "playeractions", 1, true) then
            return "action_animation_state", current
        end
    end
    local blocked, blockedOk = U.call(actor, "isBlockMovement")
    if blockedOk and blocked == true then return "movement_locked" end
    local actions, actionsOk = U.call(actor, "getCharacterActions")
    if actionsOk and actions ~= nil then
        local size, sizeOk = U.call(actions, "size")
        if sizeOk and type(size) == "number" and size > 0 then
            return "unfinished_action", actions
        end
        if type(actions) == "table" and #actions > 0 then
            return "unfinished_action", actions[1]
        end
    end
    return nil
end

-- The game's own debug mode, which players can't turn on by accident.
function U.debugMode()
    return type(isDebugEnabled) == "function" and isDebugEnabled() == true
end

function U.safehouseBlocker(square, actor)
    local multiplayer = false
    if type(isClient) == "function" then
        local ok, value = pcall(isClient)
        multiplayer = ok and value == true
    end
    if not multiplayer and type(isServer) == "function" then
        local ok, value = pcall(isServer)
        multiplayer = ok and value == true
    end
    if not multiplayer or SafeHouse == nil then return false end
    local okMethod, method = pcall(function() return SafeHouse.isSafehouseAllowTrepass end)
    if not okMethod or type(method) ~= "function" then return false end
    local ok, allowed = pcall(method, square, actor)
    if not ok then ok, allowed = pcall(method, SafeHouse, square, actor) end
    return ok and allowed ~= true
end

function U.isSquareFree(square)
    if not square then return false end
    return U.squareStaticBlocker(square) == nil
end

-- An indoor corner can be clear at its centre yet have no way back out.
-- A companion can squeeze past a shelf diagonally, but the return route
-- needs a clear cardinal leg. Only reject proven static enclosures.
local exitOffsets = { { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 } }

function U.isBoxedInByFurniture(square)
    local topology = SC.Topology
    if not square or not topology or not topology.barrierBetween
        or not U.call(square, "getRoom") then return false end
    local x, y, z = U.position(square)
    if not x then return false end
    local furniture = false
    for _, offset in ipairs(exitOffsets) do
        local nextSquare = U.gridSquare(x + offset[1], y + offset[2], z)
        if not nextSquare then return false end
        if U.edgeBlocked(square, nextSquare) then
            -- Doors, windows and other traversals keep their ordinary policy.
            local _, kind = topology.barrierBetween(square, nextSquare)
            if kind ~= "blocked" then return false end
        elseif U.squareOccupyingObject(nextSquare) ~= nil then
            if U.call(nextSquare, "HasStairs") then return false end
            furniture = true
        elseif not U.call(nextSquare, "isSolid") and not U.call(nextSquare, "isSolidTrans") then
            return false
        end
    end
    return furniture and not (topology.squareHasStairs and topology.squareHasStairs(square))
end

-- Keep faction, encounter and restore placement in lockstep with the native
-- bridge's SCBridge.validSpawnSquare contract.  isSquareFree() is a movement
-- convenience check; it deliberately does not prove that a native actor may
-- be constructed on the square.
function U.isSafeSpawnSquare(square)
    if not square then return false, "square_unavailable" end
    local cell, cellOk = U.call(square, "getCell")
    if not cellOk or cell == nil then return false, "cell_unloaded" end
    local chunk, chunkOk = U.call(square, "getChunk")
    if not chunkOk or chunk == nil then return false, "chunk_unloaded" end
    local solid, solidOk = U.call(square, "isSolid")
    if not solidOk or solid == true then return false, "solid" end
    local transparentSolid, transparentOk = U.call(square, "isSolidTrans")
    if not transparentOk or transparentSolid == true then return false, "solid_transparent" end
    local floor, floorOk = U.call(square, "TreatAsSolidFloor")
    if not floorOk or floor ~= true then return false, "missing_floor" end
    local free, freeOk = U.call(square, "isFree", true)
    if not freeOk or free ~= true then return false, "occupied" end
    local safe, safeOk = U.call(square, "isSafeToSpawn")
    if not safeOk or safe ~= true then return false, "unsafe_to_spawn" end
    return true, "safe"
end

-- Native spawn safety does not reject partial furniture such as chairs and
-- tables. Authored actors who stand or sit on the ground need an empty floor
-- tile even when the native constructor would accept the square.
function U.isClearActorSpawnSquare(square)
    local safe, reason = U.isSafeSpawnSquare(square)
    if not safe then return false, reason end
    if U.squareOccupyingObject(square) ~= nil then
        return false, "furniture_occupied"
    end
    return true, "clear"
end

-- A saved floor-sitting encounter may load after furniture has been moved onto
-- its old post. Stand first, then ask normal navigation for nearby clear floor
-- in the same room; never reissue the ground pose through the chair.
local groundPoseRecoveryTarget = setmetatable({}, { __mode = "k" })
function U.ensureGroundPoseLocation(actor)
    local square = U.squareOf(actor)
    if not square then return false, "ground_pose_square_unloaded" end
    if U.squareOccupyingObject(square) == nil then
        groundPoseRecoveryTarget[actor] = nil
        return true, "clear"
    end
    if select(1, U.call(actor, "isSitOnGround")) == true then
        U.move(actor, "walk", { action = "stand_ground" })
        return false, "standing_from_obstructed_ground_pose"
    end
    local room, roomKnown = U.call(square, "getRoom")
    local x, y, z = U.position(square)
    if not roomKnown or x == nil or y == nil then
        return false, "ground_pose_room_unavailable"
    end
    x, y, z = math.floor(x), math.floor(y), math.floor(z or 0)
    local candidates, seen = {}, {}
    local function add(candidate)
        if not U.isClearActorSpawnSquare(candidate)
            or select(1, U.call(candidate, "getRoom")) ~= room then return end
        local cx, cy, cz = U.position(candidate)
        if cx == nil or cy == nil then return end
        local key = tostring(math.floor(cx)) .. ":" .. tostring(math.floor(cy))
            .. ":" .. tostring(math.floor(cz or 0))
        if seen[key] then return end
        seen[key] = true
        candidates[#candidates + 1] = candidate
    end
    local saved = groundPoseRecoveryTarget[actor]
    if saved then add(U.gridSquare(saved.x, saved.y, saved.z)) end
    for radius = 1, 4 do
        for dx = -radius, radius do
            for dy = -radius, radius do
                if math.max(math.abs(dx), math.abs(dy)) == radius then
                    add(U.gridSquare(x + dx, y + dy, z))
                end
            end
        end
    end
    local navigation = SC.Navigation
    if #candidates == 0 or type(navigation) ~= "table"
        or type(navigation.requestAny) ~= "function" then
        return false, "ground_pose_clear_floor_unavailable"
    end
    local moving, reason, selected = navigation.requestAny(actor, candidates, "walk", {
        action = "oddball_clear_ground_pose", requireSameSquare = true,
        arrivalDistance = 0.25,
    })
    if moving and selected then
        local tx, ty, tz = U.position(selected)
        if tx ~= nil and ty ~= nil then
            groundPoseRecoveryTarget[actor] = { x = math.floor(tx),
                y = math.floor(ty), z = math.floor(tz or 0) }
        end
    elseif not moving then
        groundPoseRecoveryTarget[actor] = nil
    end
    return false, moving and "moving_to_clear_ground_pose"
        or reason or "ground_pose_clearance_pending"
end

function U.edgeBlocked(fromSquare, toSquare)
    if not fromSquare or not toSquare then return true end
    local blocked, ok = U.call(fromSquare, "isBlockedTo", toSquare)
    if ok then return blocked == true end
    return false
end

-- Departure waits for a continuous off-screen interval. A new sighting
-- clears the timer and gives the observer a full two seconds again.
function U.unseenDepartureDelay(seen, priorMs, now)
    if seen then return nil, false end
    local since = priorMs or now
    return since, now - since >= 2000
end

function U.canSee(observer, target)
    if not observer or not target then return false end
    local observerSquare = U.squareOf(observer)
    local targetSquare = U.squareOf(target)
    if not observerSquare or not targetSquare then return false end
    local _, _, observerZ = U.position(observerSquare)
    local _, _, targetZ = U.position(targetSquare)
    if math.floor(observerZ or 0) ~= math.floor(targetZ or 0) then return false end

    local targetIsSquare = U.hasMethod(target, "isFree") and not U.hasMethod(target, "getSquare")
    if not targetIsSquare then
        local visible, ok = U.call(observer, "CanSee", target)
        return ok and visible == true
    end

    local los = LosUtil
    if los == nil then return false end
    local lineClear
    local okMethod, method = pcall(function() return los.lineClear end)
    if okMethod and type(method) == "function" then lineClear = method end
    if not lineClear then return false end
    local ox, oy, oz = U.position(observerSquare)
    local tx, ty, tz = U.position(targetSquare)
    local cell = U.cell()
    if not ox or not tx or not cell then return false end
    local ok, result = pcall(
        lineClear,
        cell,
        math.floor(ox), math.floor(oy), math.floor(oz or 0),
        math.floor(tx), math.floor(ty), math.floor(tz or 0),
        false
    )
    if not ok or result == nil then return false end
    local resultName = string.lower(tostring(result))
    if resultName == "clear" or string.match(resultName, "%.clear$") then return true end
    if string.find(resultName, "clearthroughopendoor", 1, true)
        or string.find(resultName, "clearthroughwindow", 1, true) then return true end
    return false
end

-- Call the native character sight check when the caller already has both
-- squares and their floors. Perception evaluates many contacts for one
-- observer, so rediscovering those facts inside canSee costs more than LOS.
function U.canSeeCharacter(observer, observerSquare, observerZ,
        target, targetSquare, targetZ)
    if observer == nil or target == nil or observerSquare == nil
        or targetSquare == nil then return false end
    if math.floor(observerZ or 0) ~= math.floor(targetZ or 0) then
        return false
    end
    local visible, ok = U.call(observer, "CanSee", target)
    return ok and visible == true
end

function U.characterStatValue(actor, statName, fallback)
    local stats, statsOk = U.call(actor, "getStats")
    if not statsOk or not stats then return fallback end
    local enumTable = CharacterStat
    if enumTable == nil then return fallback end
    local enumOk, enumValue = pcall(function() return enumTable[statName] end)
    if not enumOk or enumValue == nil then return fallback end
    local value, valueOk = U.call(stats, "get", enumValue)
    if valueOk and type(value) == "number" then return value end
    return fallback
end

function U.companionSeverelyExerted(actor)
    -- Build 42 enters the severe endurance moodle at one quarter stamina.
    return actor ~= nil and U.isCompanion(actor)
        and U.characterStatValue(actor, "ENDURANCE", 1) <= 0.25
end

function U.companionTallFenceBlock(actor, current)
    if U.companionSeverelyExerted(actor) then return "tall_fence_exhausted" end
    local traversal = SC.NativeTraversalActions
    if traversal and traversal.tallFenceRetryPending
        and traversal.tallFenceRetryPending(actor, current) then return "tall_fence_retry_wait" end
end

-- Build 42 exposes perks and moodles as enum-indexed APIs. Keep the enum
-- lookup and Java-call failure contained here so gameplay systems can use
-- genuine character capability without becoming brittle in headless tests or
-- during a game update where an enum is temporarily unavailable.
function U.perkLevel(actor, perkName, fallback)
    local perkTable = type(_G) == "table" and rawget(_G, "Perks") or nil
    if perkTable == nil then return fallback or 0 end
    local ok, perk = pcall(function() return perkTable[perkName] end)
    if not ok or perk == nil then return fallback or 0 end
    local value, valueOk = U.call(actor, "getPerkLevel", perk)
    if valueOk and type(value) == "number" then return value end
    return fallback or 0
end

function U.moodleLevel(actor, moodleName, fallback)
    local moodleTable = type(_G) == "table" and rawget(_G, "MoodleType") or nil
    if moodleTable == nil then return fallback or 0 end
    local ok, moodle = pcall(function() return moodleTable[moodleName] end)
    if not ok or moodle == nil then return fallback or 0 end
    local moodles, moodlesOk = U.call(actor, "getMoodles")
    if not moodlesOk or moodles == nil then return fallback or 0 end
    local value, valueOk = U.call(moodles, "getMoodleLevel", moodle)
    if valueOk and type(value) == "number" then return value end
    return fallback or 0
end

function U.sameFloor(a, b)
    local _, _, az = U.position(a)
    local _, _, bz = U.position(b)
    if az == nil or bz == nil then return false end
    return math.floor(az) == math.floor(bz)
end

function U.sameSquare(a, b)
    local ax, ay, az = U.position(a)
    local bx, by, bz = U.position(b)
    if ax == nil or bx == nil then return false end
    return math.floor(ax) == math.floor(bx)
        and math.floor(ay) == math.floor(by)
        and math.floor(az or 0) == math.floor(bz or 0)
end

-- Resolve whether an actor is standing on a genuine use position for a world
-- object.  Distance alone is not sufficient: the square immediately across a
-- wall is "near" a cabinet, sink or shelf but cannot touch it.  Navigation
-- owns the topology-aware interaction candidates, so every inventory user can
-- share the same fail-closed line-of-contact rule.
function U.directInteractionAccess(actor, objectOrSquare, options)
    local navigation = SC.Navigation
    if not actor or not objectOrSquare or type(navigation) ~= "table"
        or type(navigation.interactionTargets) ~= "function" then
        return false, {}, "navigation_unavailable"
    end
    options = type(options) == "table" and U.copyShallow(options) or {}
    options.requireDirectAccess = true
    local targets = navigation.interactionTargets(actor, objectOrSquare, options)
    if type(targets) ~= "table" then targets = {} end
    local centre = U.interactionCentre(objectOrSquare)
    if centre and U.sameSquare(actor, centre) then
        return true, targets, "at_interaction_target"
    end
    for _, target in ipairs(targets) do
        if U.sameSquare(actor, target) then
            return true, targets, "at_interaction_target"
        end
    end
    if #targets == 0 then return false, targets, "no_interaction_targets" end
    return false, targets, "approach_required"
end

function U.squareObjects(square, callback, limit)
    if not square then return end
    local objects, ok = U.call(square, "getObjects")
    if ok and objects then
        limit = limit or 48
        U.each(objects, limit, callback)
        return U.listSize(objects) < limit
    end
end

function U.squareSpecialObjects(square, callback, limit)
    if not square then return end
    local objects, ok = U.call(square, "getSpecialObjects")
    if ok then U.each(objects, limit or 48, callback) end
end

-- Room definition name of a square ("policestorage", "kitchen", ...), or nil
-- outdoors.
function U.roomName(square)
    if square == nil then return nil end
    local room, roomOk = U.call(square, "getRoom")
    if not roomOk or room == nil then return nil end
    local name
    local roomDef, definitionOk = U.call(room, "getRoomDef")
    if definitionOk and roomDef then name = select(1, U.call(roomDef, "getName")) end
    if name == nil then name = select(1, U.call(room, "getName")) end
    if name == nil and type(room) == "table" then name = room.name end
    return name ~= nil and tostring(name) or nil
end

function U.squareMovingObjects(square, callback, limit)
    if not square then return end
    local objects, ok = U.call(square, "getMovingObjects")
    if ok then U.each(objects, limit or 16, callback) end
end

function U.squareStaticMovingObjects(square, callback, limit)
    if not square then return end
    local objects, ok = U.call(square, "getStaticMovingObjects")
    if ok then U.each(objects, limit or 16, callback) end
end

function U.inventory(actor)
    local inventory, ok = U.call(actor, "getInventory")
    if ok then return inventory end
    return nil
end

function U.containedInventory(item)
    local nested, ok = U.call(item, "getItemContainer")
    if ok and (type(nested) == "userdata" or type(nested) == "table") then return nested, true end
    nested, ok = U.call(item, "getInventory")
    if ok and (type(nested) == "userdata" or type(nested) == "table") then return nested, true end
    return nil, false
end

function U.touchInventoryIndex(container)
    if container then notifyFeatureHooks(featureHooks.containerChanged, container) end
    local index = SC.InventoryIndex
    if index and type(index.touchContainer) == "function" then
        return index.touchContainer(container)
    end
    return false
end

function U.inventoryItems(inventory, limit)
    if inventory == nil then return {} end
    local items, ok = U.call(inventory, "getItems")
    if not ok then items = inventory.items or inventory end
    local result = {}
    U.each(items, limit or 80, function(item)
        result[#result + 1] = item
    end)
    return result
end

-- Build 42 inventories are not flat, and a fixed prefix is not a search: the
-- same first ninety root entries were re-read on every call, so a perfectly
-- usable weapon at position ninety-one did not exist as far as combat was
-- concerned, and ammunition for an equipped dry firearm could be ruled out the
-- same way. This walks the root list and bounded carried containers, including
-- a first-aid kit inside a backpack. Both item and container counts stay
-- bounded, so the answer is complete enough to be trusted without ever becoming
-- an unlimited tree walk.
function U.inventoryItemsDeep(inventory, limit, containerLimit)
    if inventory == nil then return {}, {} end
    limit = math.max(1, math.floor(tonumber(limit) or 240))
    containerLimit = math.max(0, math.floor(tonumber(containerLimit) or 12))
    local result = {}
    local containers, seen = {}, {}
    -- Loose items used to spend the whole budget before a single bag was
    -- opened, and the nested pass then found it had nothing left to spend. A
    -- companion carrying a hundred and twenty oddments in its pockets and its
    -- only working flashlight in its rucksack could not see the flashlight,
    -- ever -- the scan is stateless, so repeating it repeated the answer.
    -- Keep a quarter of the budget back for what is in the bags.
    local rootLimit = limit
    if containerLimit > 0 then rootLimit = math.max(1, limit - math.floor(limit / 4)) end
    local function scanRoot(cap)
        result, containers, seen = {}, {}, {}
        seen[inventory] = true
        for _, item in ipairs(U.inventoryItems(inventory, cap)) do
            result[#result + 1] = item
            if #containers < containerLimit then
                local nested, ok = U.containedInventory(item)
                if ok and nested ~= nil and not seen[nested] then
                    seen[nested] = true
                    containers[#containers + 1] = nested
                end
            end
        end
    end
    scanRoot(rootLimit)
    -- Nothing to hold any of it back for: spend the reserve on the root after
    -- all, so an ordinary bagless survivor sees exactly what it always did.
    if #containers == 0 and rootLimit < limit and #result >= rootLimit then
        scanRoot(limit)
    end
    for _, nested in ipairs(containers) do
        if #result >= limit then break end
        for _, item in ipairs(U.inventoryItems(nested, limit - #result)) do
            result[#result + 1] = item
            if #containers < containerLimit then
                local child, ok = U.containedInventory(item)
                if ok and not seen[child] then
                    seen[child] = true
                    containers[#containers + 1] = child
                end
            end
        end
    end
    return result, containers
end

function U.inventoryContains(inventory, item)
    if not inventory or not item then return false end
    local contains, containsOk = U.call(inventory, "contains", item)
    if containsOk then return contains == true end
    for _, value in ipairs(U.inventoryItems(inventory, 160)) do
        if value == item then return true end
    end
    return false
end

-- Exact identity proof for transactional code. Unlike inventoryContains this
-- preserves the third state (unavailable) and prefers ItemContainer.contains,
-- whose native scan is not capped by the ordinary AI inventory budget.
function U.containerContainsIdentity(container, item, fallbackLimit)
    if container == nil or item == nil then return nil end
    local contains, containsOk = U.call(container, "contains", item)
    if containsOk and type(contains) == "boolean" then return contains end
    local items, itemsOk = U.call(container, "getItems")
    if not itemsOk and type(container) == "table" then
        items, itemsOk = container.items, type(container.items) == "table"
    end
    if not itemsOk or items == nil then return nil end
    local count
    if type(items) == "table" then count = #items
    else
        local value, countOk = U.call(items, "size")
        if countOk then count = tonumber(value) end
    end
    local maximum = math.max(1, math.floor(tonumber(fallbackLimit) or 4096))
    if count == nil or count > maximum then return nil end
    for index = 0, count - 1 do
        local candidate, available
        if type(items) == "table" then candidate, available = items[index + 1], true
        elseif SC.NativeList then candidate, available = SC.NativeList.get(items, index)
        else candidate, available = U.call(items, "get", index) end
        if not available then return nil end
        if candidate == item then return true end
    end
    return false
end

function U.itemType(item)
    local fullType, ok = U.call(item, "getFullType")
    if ok and fullType then return tostring(fullType) end
    local itemType, typeOk = U.call(item, "getType")
    if typeOk and itemType then return tostring(itemType) end
    return type(item) == "table" and (item.fullType or item.type) or ""
end

function U.itemName(item)
    local name, ok = U.call(item, "getDisplayName")
    if ok and name then return tostring(name) end
    return U.itemType(item)
end

-- Head nouns that take "some": a water bottle is one bottle, but water,
-- duct tape and milk powder are not counted one by one.
local massItemWords = {
    water = true, rice = true, flour = true, bleach = true,
    ammunition = true, gasoline = true, gunpowder = true, fuel = true,
    milk = true, coffee = true, sugar = true, salt = true, soap = true,
    powder = true, vinegar = true, oil = true, sauce = true, tape = true,
    glue = true, thread = true, twine = true, wire = true, bread = true,
    cheese = true, butter = true, honey = true, pasta = true,
    money = true, cash = true, silver = true, gold = true,
}
-- Singular head nouns that happen to end in "s".
local singularHeadWords = {
    gas = true, bus = true, lens = true, canvas = true, thermos = true,
    atlas = true, cactus = true, chassis = true, octopus = true,
}
-- A model number or acronym is read letter by letter: "an M1911", "an SKS".
local vowelSoundLetters = {
    A = true, E = true, F = true, H = true, I = true, L = true,
    M = true, N = true, O = true, R = true, S = true, X = true,
}

local function acronymWord(word)
    return #word >= 2 and word:match("^[A-Z][A-Z%d%-]*[A-Z%d]$") ~= nil
end

function U.itemBareName(itemOrName)
    local name = type(itemOrName) == "string" and itemOrName
        or U.itemName(itemOrName)
    name = tostring(name or ""):gsub("%s*%b()$", "")
        :gsub("^%s+", ""):gsub("%s+$", "")
    if name == "" then return "something" end
    return (name:gsub("%S+", function(word)
        if acronymWord(word)
            or word:match("^[A-Z][%a]+['']s") then return word end
        return string.lower(word)
    end))
end

function U.itemPhrase(itemOrName, bare)
    local noun = U.itemBareName(itemOrName)
    if bare == true or noun == "something" then return noun end
    -- Countability belongs to the head noun: the last word, or the word
    -- before "of" in "box of nails".
    local headPhrase = noun:match("^(.-) of ") or noun
    local head = string.lower(headPhrase:match("([%a]+)[^%a]*$") or headPhrase)
    if massItemWords[head] == true
        or (head:match("s$") and not head:match("ss$")
            and not singularHeadWords[head]) then
        return "some " .. noun
    end
    local token = noun:match("^(%S+)") or noun
    if acronymWord(token) then
        return (vowelSoundLetters[token:sub(1, 1)] and "an " or "a ") .. noun
    end
    local first = string.lower(token:match("^([%a]+)") or token)
    if first:match("^hour") or first:match("^honest") then
        return "an " .. noun
    end
    if first:match("^uni") or first:match("^used")
        or first:match("^one") or first:match("^euro")
        or first:match("^uti") then
        return "a " .. noun
    end
    if first:match("^[aeiou]") then return "an " .. noun end
    return "a " .. noun
end

function U.itemWeight(item)
    if item == nil then return 0 end
    local value, ok = U.call(item, "getActualWeight")
    if not ok or type(value) ~= "number" then value, ok = U.call(item, "getWeight") end
    if not ok or type(value) ~= "number" then value, ok = U.call(item, "getUnequippedWeight") end
    value = ok and tonumber(value) or nil
    if value == nil or value ~= value or value < 0 then return 0 end
    return value
end

local function storageRule(container, method, expected, blocker, ...)
    local value, called = U.call(container, method, ...)
    if called and type(value) == "boolean" then
        if value == expected then return true end
        return false, blocker
    end
    -- Synthetic inventory models have no native lock or removal hook.
    if type(container) == "table" and container[method] == nil then return true end
    return false, "storage_access_unavailable"
end

function U.canRemoveFromContainer(container, actor, item, outer)
    if outer and outer ~= container then
        local unlocked, reason = storageRule(outer, "isLockedToCharacter", false,
            "source_storage_locked", actor)
        if not unlocked then return false, reason end
    end
    local unlocked, reason = storageRule(container, "isLockedToCharacter", false,
        "source_storage_locked", actor)
    if not unlocked then return false, reason end
    return storageRule(container, "isRemoveItemAllowed", true, "source_item_rejected", item)
end

-- Native container admission includes traits, item filters, nesting and seat
-- rules. Keep its answer authoritative; only diagnose a refusal afterward.
function U.containerHasRoom(container, actor, item)
    if container == nil or actor == nil or item == nil then
        return false, "capacity_context_missing"
    end
    local unlocked, lockReason = storageRule(container, "isLockedToCharacter", false,
        "destination_storage_locked", actor)
    if not unlocked then return false, lockReason end
    local allowed, called = U.call(container, "hasRoomFor", actor, item)
    if not called or type(allowed) ~= "boolean" then
        return false, "capacity_unavailable"
    end
    if allowed then return true end

    local function number(value)
        return type(value) == "number" and value == value
            and value >= 0 and value < math.huge and value or nil
    end
    local used = number(select(1, U.call(container, "getCapacityWeight")))
    local base = number(select(1, U.call(container, "getCapacity")))
    local effective = number(select(1, U.call(container, "getEffectiveCapacity", actor)))
    local free = number(select(1, U.call(container, "getFreeCapacity", actor)))
    local weight = number(select(1, U.call(item, "getUnequippedWeight")))
    -- The native free-capacity getter applies the game's weight rounding.
    if free == nil and used ~= nil and effective ~= nil then
        free = math.max(0, effective - math.floor(used * 100 + 0.5) / 100)
    end
    local detail = { used = used, baseCapacity = base, effectiveCapacity = effective,
        freeCapacity = free, itemWeight = weight, itemType = U.itemType(item) }
    local part = select(1, U.call(container, "getVehiclePart"))
    if part then detail.partId = select(1, U.call(part, "getId")) end
    if free == nil or weight == nil then
        return false, "capacity_unavailable", detail
    end
    if weight > free + 0.000001 then return false, "destination_full", detail end
    -- Enough direct space does not override a native filter, maximum item
    -- size, or an outer container limit. Do not call acceptance callbacks twice.
    return false, "destination_item_rejected", detail
end

-- Two scales describe a companion's load, and callers choose deliberately:
-- inventoryLoad is the physical one. Build 42's transfer checks compare
-- ItemContainer:getCapacityWeight() against getEffectiveCapacity(character),
-- the inventory's hard limit (normally 50). Use it for what may be picked up
-- or dropped and for short carries such as one log. carryLoad is the
-- Strength and condition limit behind the Heavy Load moodle.
function U.inventoryLoad(actor)
    local inventory = U.inventory(actor)
    if not inventory then return 0, 0, 0, nil end
    local weight, weightOk = U.call(inventory, "getCapacityWeight")
    local capacity, capacityOk = U.call(inventory, "getEffectiveCapacity", actor)
    if not capacityOk or type(capacity) ~= "number" or capacity <= 0 then
        capacity, capacityOk = U.call(actor, "getMaxWeight")
    end
    if not capacityOk or type(capacity) ~= "number" or capacity <= 0 then
        capacity, capacityOk = U.call(inventory, "getMaxWeight")
    end
    if not weightOk or type(weight) ~= "number" then
        weight = 0
        for _, item in ipairs(U.inventoryItems(inventory, U.config("logisticsInventoryItemBudget"))) do
            weight = weight + U.itemWeight(item)
        end
    end
    capacity = capacityOk and tonumber(capacity) or 0
    if capacity <= 0 then return weight, 0, 0, inventory end
    return weight, capacity, weight / capacity, inventory
end

-- The weight a companion carries before the game applies Heavy Load
-- (IsoGameCharacter.getMaxWeight, refreshed from Strength, condition and
-- carry traits). Plan routine trips and camp shelving against it; never use
-- it to refuse a short carry the inventory can physically hold. A character
-- whose limit falls to 0 through injury still reports the physical scale, so
-- callers never divide by zero.
function U.carryCapacity(actor, physical)
    local limit, limitOk = U.call(actor, "getMaxWeight")
    limit = limitOk and tonumber(limit) or nil
    return limit and limit > 0 and limit or physical
end

function U.carryLoad(actor)
    local weight, physical, physicalRatio, inventory = U.inventoryLoad(actor)
    local limit = U.carryCapacity(actor, physical)
    if limit == physical then return weight, limit, physicalRatio, inventory end
    return weight, limit, weight / limit, inventory
end

-- A two-handed task may relinquish a held bag before carrying its output.
-- Native bag weights include both the shell and its contents, so project the
-- exact lost equipped discount rather than treating that bag as empty space.
function U.projectedCarryLoad(actor, allowHeldBag)
    local weight, limit, ratio, inventory = U.carryLoad(actor)
    if allowHeldBag ~= false then return weight, limit, ratio, inventory, 0 end
    local primary = select(1, U.call(actor, "getPrimaryHandItem"))
    local secondary = select(1, U.call(actor, "getSecondaryHandItem"))
    local delta, seen = 0, {}
    for _, item in ipairs({ primary or false, secondary or false }) do
        if item and not seen[item] then
            seen[item] = true
            local nested = select(1, U.call(item, "getInventory"))
                or select(1, U.call(item, "getItemContainer"))
            if nested and U.inventoryContains(inventory, item)
                and select(1, U.call(actor, "isEquippedClothing", item)) ~= true then
                local equipped = select(1, U.call(item, "getEquippedWeight"))
                local unequipped = select(1, U.call(item, "getUnequippedWeight"))
                if type(equipped) ~= "number" or type(unequipped) ~= "number"
                    or equipped ~= equipped or unequipped ~= unequipped
                    or math.abs(equipped) == math.huge or math.abs(unequipped) == math.huge then
                    return nil, limit, nil, inventory, nil
                end
                delta = delta + math.max(0, unequipped - equipped)
            end
        end
    end
    local projected = type(weight) == "number" and weight + delta or nil
    return projected, limit, projected and limit and limit > 0 and projected / limit or nil, inventory, delta
end

local function normalizedTagName(value)
    if value == nil then return nil end
    local text = string.lower(tostring(value))
    local tail = string.match(text, "[^:%.]+$") or text
    return string.gsub(tail, "[^%w]", "")
end

function U.itemHasTag(item, tag)
    if item == nil or tag == nil then return false end

    -- Build 42.20.4 exposes InventoryItem.hasTag overloads that accept ItemTag,
    -- not a Lua string. A failed string overload can poison Kahlua's pooled
    -- MethodArguments and make later, unrelated calls fail in ReturnValues.put.
    -- Iterate the stable Set<ItemTag> API instead.
    local wanted = normalizedTagName(tag)
    local tags, tagsOk = U.call(item, "getTags")
    if tagsOk and tags ~= nil then
        local iterator, iteratorOk = U.call(tags, "iterator")
        if iteratorOk and iterator ~= nil then
            for _ = 1, 256 do
                local hasNext, hasNextOk = U.call(iterator, "hasNext")
                if not hasNextOk or hasNext ~= true then break end
                local itemTag, nextOk = U.call(iterator, "next")
                if not nextOk or itemTag == nil then break end
                local name, nameOk = U.call(itemTag, "getTranslationName")
                if (nameOk and normalizedTagName(name) == wanted)
                    or normalizedTagName(itemTag) == wanted then
                    return true
                end
            end
        end
        return false
    end

    -- Test fixtures and intentionally Lua-backed adapters may retain the old
    -- string helper. Never take this path for live Java userdata.
    if type(item) == "table" then
        local value, ok = U.call(item, "hasTag", tag)
        if ok then return value == true end
    end
    local lowered = string.lower(U.itemType(item))
    return string.find(lowered, string.lower(tostring(tag)), 1, true) ~= nil
end

function U.consumeItem(inventory, item)
    if not item then return false end
    local usesBefore, usesOk = U.call(item, "getUses")
    local used, useOk = U.call(item, "Use")
    if useOk then
        if used == false then return false end
        U.touchInventoryIndex(inventory)
        if inventory and not U.inventoryContains(inventory, item) then
            U.refreshContainerVisuals(inventory)
            return true
        end
        local usesAfter, afterOk = U.call(item, "getUses")
        if usesOk and afterOk and type(usesBefore) == "number" and type(usesAfter) == "number" then
            return usesAfter < usesBefore
        end
        return true
    end
    if inventory then
        local removed, removeOk = U.call(inventory, "Remove", item)
        if removeOk then
            local absent = removed ~= false and not U.inventoryContains(inventory, item)
            if absent then
                U.touchInventoryIndex(inventory)
                U.refreshContainerVisuals(inventory)
            end
            return absent
        end
    end
    if type(inventory) == "table" and type(inventory.items) == "table" then
        for index, value in ipairs(inventory.items) do
            if value == item then
                table.remove(inventory.items, index)
                U.touchInventoryIndex(inventory)
                return true
            end
        end
    end
    return false
end

function U.addItem(inventory, itemOrType)
    if inventory == nil then return nil, "inventory_unavailable" end
    local item, ok, failure = U.call(inventory, "AddItem", itemOrType)
    if ok and item ~= nil then
        U.touchInventoryIndex(inventory)
        return item
    end
    if ok then return nil, "add_item_returned_nil" end
    if type(inventory) == "table" then
        inventory.items = inventory.items or {}
        local value = type(itemOrType) == "table" and itemOrType or { type = itemOrType, fullType = itemOrType }
        inventory.items[#inventory.items + 1] = value
        U.touchInventoryIndex(inventory)
        return value
    end
    return nil, tostring(failure or "add_item_call_failed")
end

-- Companion transfers bypass ISInventoryTransferAction.perform. Refresh its visual
-- side effects only after the ownership transaction settles; neither a failed
-- overlay nor a UI callback can change the cargo receipt. `destination` is optional.
function U.refreshContainerVisuals(source, destination, pending)
    -- A synchronous haul may change the same shelf several times. Coalesce only
    -- its redraws; each item still gets its own verified ownership transaction.
    if type(pending) == "table" then
        if source then pending[source] = true end
        if destination then pending[destination] = true end
        return
    end
    local refreshed = {}
    for _, container in ipairs({ source, destination }) do
        U.call(container, "setDrawDirty", true)
        local parent = select(1, U.call(container, "getParent"))
        local bag = select(1, U.call(container, "getContainingItem"))
        if parent and not bag and not refreshed[parent]
            and not U.instanceOf(parent, "IsoGameCharacter") then
            refreshed[parent] = true
            -- ItemPicker is a Java class alias in the native game, so do not
            -- restrict it to a Lua table or change its installed binding.
            pcall(function() ItemPicker.updateOverlaySprite(parent) end)
        end
    end
    pcall(function()
        if type(ISInventoryPage) == "table" then ISInventoryPage.renderDirty = true end
    end)
end

-- Build 42 ItemContainer:Remove(InventoryItem) returns void.  The only safe
-- transaction receipt is therefore the exact item's membership before and
-- after each operation.  Keep this synchronous so no decision can observe the
-- item between removal and either destination verification or rollback.
function U.transferItemVerified(source, destination, item, pendingVisuals)
    if not source or not destination or not item then
        return false, "invalid_transfer"
    end
    if source == destination then return false, "same_container" end
    if not U.inventoryContains(source, item) then
        if U.inventoryContains(destination, item) then
            U.refreshContainerVisuals(source, destination, pendingVisuals)
            return true, "already_transferred", {
                item = item, itemType = U.itemType(item), itemName = U.itemName(item),
                source = source, destination = destination, idempotent = true,
            }
        end
        return false, "source_missing"
    end
    if U.inventoryContains(destination, item) then
        return false, "destination_already_contains_item"
    end

    local guards = featureHooks.transferGuard
    if anyFeatureHook(guards, source) or anyFeatureHook(guards, destination) then
        return false, "home_finish_busy"
    end

    local _, removeCalled = U.call(source, "Remove", item)
    local removed = removeCalled and not U.inventoryContains(source, item)
    if not removeCalled and type(source) == "table" and type(source.items) == "table" then
        for index, value in ipairs(source.items) do
            if value == item then
                table.remove(source.items, index)
                removed = not U.inventoryContains(source, item)
                break
            end
        end
    end
    if not removed then return false, "source_remove_failed" end
    U.touchInventoryIndex(source)

    U.addItem(destination, item)
    if U.inventoryContains(destination, item) and not U.inventoryContains(source, item) then
        U.refreshContainerVisuals(source, destination, pendingVisuals)
        return true, "transferred", {
            item = item, itemType = U.itemType(item), itemName = U.itemName(item),
            source = source, destination = destination, idempotent = false,
        }
    end

    -- A hostile or capacity-constrained destination may reject AddItem. Remove
    -- any partial destination reference before restoring the exact object.
    if U.inventoryContains(destination, item) then
        U.call(destination, "Remove", item)
        U.touchInventoryIndex(destination)
    end
    U.addItem(source, item)
    U.refreshContainerVisuals(source, destination, pendingVisuals)
    if U.inventoryContains(source, item) and not U.inventoryContains(destination, item) then
        return false, "destination_add_failed_rolled_back"
    end
    return false, "transfer_rollback_failed"
end

function U.transferItem(source, destination, item)
    return U.transferItemVerified(source, destination, item)
end

-- Resolve a failed link read before rolling back an exact cargo drop. The
-- engine can place the item and then fail to return the wrapper to Lua.
local function droppedWorldItem(square, item)
    local list = U.call(square, "getWorldObjects")
    local count = SC.NativeList.checkedSize(list)
    if not count or count > 4096 then return nil, false end
    for index = 0, count - 1 do
        local wrapper = SC.NativeList.get(list, index)
        local value = U.call(wrapper, "getItem")
        if not value then return nil, false end
        if value == item then return wrapper, true end
    end
    return nil, true
end

-- Transactional ground drop. The item is restored to its source if the world
-- object cannot be created, so load shedding can never silently delete gear.
function U.dropItem(source, square, item, xOffset, yOffset, zOffset, verifyWorld)
    if not source or not square or not item or not U.inventoryContains(source, item)
        or anyFeatureHook(featureHooks.dropGuard, item) then
        return false, "invalid_drop"
    end
    if anyFeatureHook(featureHooks.transferGuard, source) then
        return false, "home_finish_busy"
    end
    local removeResult, removeCalled = U.call(source, "Remove", item)
    local removed
    if verifyWorld then
        removed = U.containerContainsIdentity(source, item) == false
    else
        removed = removeCalled and removeResult ~= false and not U.inventoryContains(source, item)
    end
    if not removed then return false, "drop_remove_failed" end
    U.touchInventoryIndex(source)
    local addedItem, added = U.call(square, "AddWorldInventoryItem", item,
        tonumber(xOffset) or 0.5, tonumber(yOffset) or 0.5,
        tonumber(zOffset) or 0, false)
    local worldItem, linked = U.call(item, "getWorldItem")
    if not linked or worldItem == nil then
        -- Test doubles and older adapters may return the wrapper. Build 42
        -- returns the InventoryItem and exposes the wrapper through getWorldItem.
        if addedItem ~= item then worldItem = addedItem end
    end
    if verifyWorld and not worldItem then
        local inspected
        worldItem, inspected = droppedWorldItem(square, item)
        if not inspected then return false, "drop_world_unverified" end
    end
    if verifyWorld and worldItem then
        local present = U.worldItemPresent(square, worldItem)
        if present == true then return true, worldItem end
        -- The native call can mutate the tile before reporting failure.
        -- Only roll back once the exact wrapper is known to be absent.
        if present == nil then return false, "drop_world_unverified" end
        if linked then U.call(item, "setWorldItem", nil) end
    elseif added and addedItem ~= nil and worldItem ~= nil then
        return true, worldItem
    end
    U.addItem(source, item)
    return false, "drop_world_add_failed"
end

local function identityInList(list, target)
    if list == nil then return nil end
    local count
    if type(list) == "table" then
        count = #list
    else
        local value, readable = U.call(list, "size")
        if readable then count = tonumber(value) end
    end
    if count == nil or count > 4096 then return nil end
    count = math.max(0, math.floor(count))
    for index = 0, count - 1 do
        local value, available
        if SC.NativeList then value, available = SC.NativeList.get(list, index)
        elseif type(list) == "table" then value, available = list[index + 1], true end
        if not available then return nil end
        if value == target then return true end
    end
    return false
end

-- Returns true/false only when every exposed authoritative collection could be
-- read. nil means absence could not be proven and is never accepted as pickup.
local function worldItemPresent(square, worldItem)
    if not square or not worldItem then return nil end
    local canonical
    if U.hasMethod(square, "getWorldObjects") then
        local list, ok = U.call(square, "getWorldObjects")
        if ok then canonical = identityInList(list, worldItem) end
        if canonical == true then return true end
    end
    -- getObjects catches a partially detached wrapper, but getWorldObjects is
    -- the canonical ownership collection and is sufficient to prove absence.
    if U.hasMethod(square, "getObjects") then
        local list, ok = U.call(square, "getObjects")
        local result
        if ok then result = identityInList(list, worldItem) end
        if result == true then return true end
    end
    if canonical == false then return false end
    if type(square) == "table" and type(square.worldItems) == "table" then
        for _, candidate in ipairs(square.worldItems) do
            if candidate == worldItem then return true end
        end
        return false
    end
    return nil
end

U.worldItemPresent = worldItemPresent

local function forgetWorldRecovery(recordOrItem)
    local record = pendingWorldRecoveryByItem[recordOrItem]
        or pendingWorldRecoveryByWorld[recordOrItem]
    if record == nil and type(recordOrItem) == "table"
        and recordOrItem.item
        and pendingWorldRecoveryByItem[recordOrItem.item] == recordOrItem then
        record = recordOrItem
    end
    if type(record) ~= "table" then return false end
    if record.item then pendingWorldRecoveryByItem[record.item] = nil end
    if record.worldItem then pendingWorldRecoveryByWorld[record.worldItem] = nil end
    return true
end

local function rememberWorldRecovery(item, worldItem, square, source, destination, owner, reason)
    local record = pendingWorldRecoveryByItem[item]
        or pendingWorldRecoveryByWorld[worldItem] or {}
    forgetWorldRecovery(record)
    local x, y, z = U.position(square)
    record.item = item
    record.worldItem = worldItem
    record.x, record.y, record.z = x, y, z
    record.source = source
    record.destination = destination
    record.owner = owner or "managed_recovery"
    record.reason = tostring(reason or "world_recovery_pending")
    record.recordedAt = U.nowMs()
    pendingWorldRecoveryByItem[item] = record
    if worldItem then pendingWorldRecoveryByWorld[worldItem] = record end
    return record
end

function U.pendingWorldRecovery(value)
    return pendingWorldRecoveryByItem[value] or pendingWorldRecoveryByWorld[value]
end

function U.findPendingWorldRecovery(predicate)
    if type(predicate) ~= "function" then return nil end
    for _, record in pairs(pendingWorldRecoveryByItem) do
        local ok, matched = pcall(predicate, record.item, record)
        if ok and matched == true then return record end
    end
    return nil
end

function U.releaseWorldRecoveryOwner(actor)
    local inventory = actor and U.inventory(actor) or nil
    if not inventory then return 0 end
    local matches = {}
    for _, record in pairs(pendingWorldRecoveryByItem) do
        if record.source == inventory or record.destination == inventory then
            matches[#matches + 1] = record
        end
    end
    local released = 0
    for _, record in ipairs(matches) do
        if U.inventoryContains(inventory, record.item) then
            forgetWorldRecovery(record)
        else
            if record.source == inventory then record.source = nil end
            if record.destination == inventory then record.destination = nil end
            if record.owner == "source" or record.owner == "destination" then
                record.owner = "managed_recovery"
            end
        end
        released = released + 1
    end
    return released
end

local function recoverySquare(record)
    if not record then return nil end
    if record.x ~= nil then return U.gridSquare(record.x, record.y, record.z) end
    local square, ok = U.call(record.worldItem, "getSquare")
    return ok and square or nil
end

local function worldLink(item)
    local link, ok = U.call(item, "getWorldItem")
    if ok then return link, true end
    if type(item) == "table" then return item.worldItem, true end
    return nil, false
end

local function removeInventoryIdentity(container, item)
    if not container or not U.inventoryContains(container, item) then return true end
    U.call(container, "DoRemoveItem", item)
    if U.inventoryContains(container, item) then U.call(container, "Remove", item) end
    local removed = not U.inventoryContains(container, item)
    if removed then U.touchInventoryIndex(container) end
    return removed
end

local function addInventoryIdentity(container, item)
    if not container then return false end
    if U.inventoryContains(container, item) then return true end
    U.call(container, "DoAddItemBlind", item)
    if not U.inventoryContains(container, item) then U.addItem(container, item) end
    local added = U.inventoryContains(container, item)
    if added then U.touchInventoryIndex(container) end
    return added
end

local function restoreWorldOwnership(square, oldWorldItem, item, source, sourceHadItem,
        allowReconstruct)
    local present = worldItemPresent(square, oldWorldItem)
    local restoredWorld = present == true and oldWorldItem or nil
    if present == nil and allowReconstruct ~= true then
        if sourceHadItem and source then addInventoryIdentity(source, item) end
        return false, oldWorldItem
    end
    if not restoredWorld then
        U.call(item, "setWorldItem", nil)
        if type(item) == "table" then item.worldItem = nil end
        local addedItem, added = U.call(square, "AddWorldInventoryItem", item,
            tonumber(type(oldWorldItem) == "table" and oldWorldItem.xOffset) or 0.5,
            tonumber(type(oldWorldItem) == "table" and oldWorldItem.yOffset) or 0.5,
            tonumber(type(oldWorldItem) == "table" and oldWorldItem.zOffset) or 0, false)
        local linked = select(1, worldLink(item))
        restoredWorld = linked or (addedItem ~= item and addedItem or nil)
        if not added or addedItem == nil then restoredWorld = nil end
    end
    if sourceHadItem and source then addInventoryIdentity(source, item) end
    local linked, linkReadable = worldLink(item)
    local restoredPresent
    if restoredWorld then restoredPresent = worldItemPresent(square, restoredWorld) end
    local sourceRestored = not sourceHadItem or source and U.inventoryContains(source, item)
    return restoredPresent == true and linkReadable and linked == restoredWorld and sourceRestored,
        restoredWorld
end

local function resumeWorldRecovery(record, destination)
    if type(record) ~= "table" or not record.item then
        return false, "world_recovery_record_invalid", nil, false
    end
    local item, worldItem = record.item, record.worldItem
    destination = destination or record.destination
    local square = recoverySquare(record)
    local present
    if square and worldItem then present = worldItemPresent(square, worldItem) end
    if present == true then
        -- The world is once again the verified owner. Continue through the
        -- ordinary removal transaction using the original wrapper.
        record.owner, record.destination = "world", destination
        return nil, nil, nil, true
    end
    if present == nil then
        if destination and U.inventoryContains(destination, item) then
            record.owner = "destination"
        elseif record.source and U.inventoryContains(record.source, item) then
            record.owner = "source"
        else
            record.owner = "managed_recovery"
        end
        return false, "world_recovery_presence_unknown", {
            item = item, worldItem = worldItem, recovery = record,
            owner = record.owner,
        }, false
    end

    -- Absence is proven. Finish the interrupted detach before installing the
    -- exact item in a container; never manufacture a replacement object.
    U.call(worldItem, "setSquare", nil)
    U.call(item, "setWorldItem", nil)
    if type(item) == "table" then item.worldItem = nil end
    local linked, linkReadable = worldLink(item)
    local detachedSquare, squareReadable = U.call(worldItem, "getSquare")
    if not linkReadable or linked ~= nil or squareReadable and detachedSquare ~= nil then
        record.owner = "managed_recovery"
        return false, "world_recovery_detach_pending", {
            item = item, worldItem = worldItem, recovery = record,
            owner = record.owner,
        }, false
    end
    if destination and U.inventoryContains(destination, item) then
        forgetWorldRecovery(record)
        return true, "world_item_recovered_from_pending", {
            item = item, destination = destination, idempotent = true,
        }, false
    end
    if record.source and U.inventoryContains(record.source, item) then
        local transferred, reason, details = U.transferItemVerified(
            record.source, destination, item)
        if transferred then
            forgetWorldRecovery(record)
            return true, "world_item_recovered_from_pending", details, false
        end
        record.owner, record.reason = "source", tostring(reason)
        return false, "world_recovery_container_pending", {
            item = item, recovery = record, owner = record.owner,
        }, false
    end
    if destination and addInventoryIdentity(destination, item) then
        forgetWorldRecovery(record)
        return true, "world_item_recovered_from_pending", {
            item = item, destination = destination, idempotent = false,
        }, false
    end
    record.owner, record.destination = "managed_recovery", destination
    return false, "world_recovery_container_pending", {
        item = item, worldItem = worldItem, recovery = record,
        owner = record.owner,
    }, false
end

-- Transactional inverse of dropItem for one exact floor object. Build 42's
-- vanilla ISTransferAction removes the floor-container membership, transmits
-- and removes the IsoWorldInventoryObject, clears InventoryItem.worldItem, and
-- only then adds the same InventoryItem to its destination. Mirror that narrow
-- lifecycle here so autonomous rituals cannot duplicate a relic or silently
-- delete it when a destination rejects the add.
function U.takeWorldItemVerified(worldItem, destination, expectedItem)
    if not worldItem or not destination then return false, "invalid_world_pickup" end
    if anyFeatureHook(featureHooks.transferGuard, destination) then
        return false, "home_finish_busy"
    end
    local item, itemOk = U.call(worldItem, "getItem")
    if not itemOk or item == nil then
        item = type(worldItem) == "table" and worldItem.item or expectedItem
    end
    if item == nil or expectedItem ~= nil and item ~= expectedItem then
        return false, "world_item_identity_changed"
    end
    local pending = pendingWorldRecoveryByItem[item]
        or pendingWorldRecoveryByWorld[worldItem]
    if pending then
        item = pending.item or item
        worldItem = pending.worldItem or worldItem
        if expectedItem ~= nil and item ~= expectedItem then
            return false, "world_recovery_identity_changed"
        end
    end
    local square, squareOk = U.call(worldItem, "getSquare")
    if not squareOk or square == nil then
        square = pending and recoverySquare(pending)
            or type(worldItem) == "table" and worldItem.square or nil
    end
    local linkedWorld, linkReadable = worldLink(item)
    if pending then
        local recovered, reason, details, continue = resumeWorldRecovery(pending, destination)
        if continue ~= true then return recovered, reason, details end
        square = recoverySquare(pending) or square
        linkedWorld, linkReadable = worldLink(item)
    end
    if U.inventoryContains(destination, item) then
        local present
        if square then present = worldItemPresent(square, worldItem) end
        local wrapperDetached = square == nil and squareOk == true
        if (present == false or wrapperDetached)
            and linkReadable and linkedWorld == nil then
            forgetWorldRecovery(pending or item)
            return true, "already_recovered", { item = item, idempotent = true }
        end
        -- Preserve the world copy as the recovery owner if a prior partial call
        -- left both representations alive. A later retry can then start cleanly.
        if present == true or linkReadable and linkedWorld == worldItem then
            if not removeInventoryIdentity(destination, item) then
                return false, "world_item_ownership_conflict"
            end
            forgetWorldRecovery(pending or item)
            return false, "world_item_conflict_rolled_back"
        end
        -- Unknown is not absence. Keep the verified destination owner intact
        -- and retain reconciliation state instead of deleting the only copy.
        local recovery = rememberWorldRecovery(item, worldItem, square, nil,
            destination, "destination", "world_item_presence_unknown")
        return false, "world_item_presence_unknown_destination_preserved", {
            item = item, worldItem = worldItem, recovery = recovery,
            owner = "destination",
        }
    end
    if square == nil then
        local source = select(1, U.call(item, "getContainer"))
        if source and U.inventoryContains(source, item) and linkedWorld == nil then
            return U.transferItemVerified(source, destination, item)
        end
        return false, "world_item_square_unavailable"
    end

    local source, sourceOk = U.call(item, "getContainer")
    local sourceHadItem = sourceOk and source ~= nil and U.inventoryContains(source, item)
    if sourceHadItem and not removeInventoryIdentity(source, item) then
        return false, "world_source_remove_failed"
    end

    -- Mirror vanilla's floor pickup lifecycle, but treat every native return as
    -- an invocation receipt only. Membership and links are the postconditions.
    U.call(square, "transmitRemoveItemFromSquare", worldItem)
    U.call(square, "removeWorldObject", worldItem)
    U.call(worldItem, "removeFromWorld")
    U.call(worldItem, "removeFromSquare")
    local present = worldItemPresent(square, worldItem)
    if present ~= false then
        local restored, restoredWorld = restoreWorldOwnership(
            square, worldItem, item, source, sourceHadItem, false)
        local sourcePreserved = sourceHadItem and source
            and U.inventoryContains(source, item) or false
        local recovery
        if restored then
            forgetWorldRecovery(pending or item)
        else
            recovery = rememberWorldRecovery(item, restoredWorld or worldItem,
                square, source, destination, sourcePreserved and "source"
                    or "managed_recovery", "world_item_remove_rollback_failed")
        end
        return false, restored and "world_item_remove_failed_rolled_back"
            or "world_item_remove_rollback_failed", {
            item = item, worldItem = restoredWorld or worldItem,
            worldPresent = present, sourcePreserved = sourcePreserved,
            recovery = recovery, owner = recovery and recovery.owner or "world",
        }
    end
    U.call(worldItem, "setSquare", nil)
    U.call(item, "setWorldItem", nil)
    if type(item) == "table" then item.worldItem = nil end
    linkedWorld, linkReadable = worldLink(item)
    local detachedSquare = select(1, U.call(worldItem, "getSquare"))
    if not linkReadable or linkedWorld ~= nil or detachedSquare ~= nil then
        local restored, restoredWorld = restoreWorldOwnership(
            square, worldItem, item, source, sourceHadItem, true)
        local recovery
        if restored then
            forgetWorldRecovery(pending or item)
        else
            recovery = rememberWorldRecovery(item, restoredWorld or worldItem,
                square, source, destination, sourceHadItem and source
                    and U.inventoryContains(source, item) and "source"
                    or "managed_recovery", "world_item_detach_rollback_failed")
        end
        return false, restored and "world_item_detach_failed_rolled_back"
            or "world_item_detach_rollback_failed", {
            item = item, worldItem = restoredWorld or worldItem,
            recovery = recovery, owner = recovery and recovery.owner or "world",
        }
    end

    U.addItem(destination, item)
    if U.inventoryContains(destination, item)
        and worldItemPresent(square, worldItem) == false
        and select(1, worldLink(item)) == nil
        and (not source or source == destination or not U.inventoryContains(source, item)) then
        forgetWorldRecovery(pending or item)
        return true, "world_item_recovered", {
            item = item, worldItem = worldItem, square = square,
            sourceEmpty = not (source and U.inventoryContains(source, item)),
            destinationContains = true,
        }
    end

    removeInventoryIdentity(destination, item)
    local restored, restoredWorld = restoreWorldOwnership(
        square, worldItem, item, source, sourceHadItem, true)
    if restored then
        forgetWorldRecovery(pending or item)
        return false, "pickup_add_failed_rolled_back", {
            item = item, worldItem = restoredWorld, worldPresent = true,
        }
    end
    -- Even if a hostile world adapter rejects reconstruction, retain one exact
    -- container owner so the failure is explicit and the item is not deleted.
    local sourcePreserved = sourceHadItem and source and addInventoryIdentity(source, item)
    if not sourcePreserved and worldItemPresent(square, restoredWorld or worldItem) == false
        and select(1, worldLink(item)) == nil
        and addInventoryIdentity(destination, item) then
        forgetWorldRecovery(pending or item)
        return true, "world_item_recovered_after_rollback_rejection", {
            item = item, destination = destination, recoveryFallback = true,
        }
    end
    local recovery = rememberWorldRecovery(item, restoredWorld or worldItem,
        square, source, destination, sourcePreserved and "source"
            or "managed_recovery", "pickup_rollback_failed")
    return false, "pickup_rollback_failed", {
        item = item, worldItem = restoredWorld,
        sourcePreserved = sourcePreserved == true,
        recovery = recovery, owner = recovery.owner,
    }
end

function U.nameOf(actor)
    -- IsoPlayer's display name is an account/local-player label. Non-local
    -- companions can all inherit the same default (commonly "Bob"), even
    -- though their SurvivorDesc identities are distinct. Prefer that identity.
    local descriptor, descOk = U.call(actor, "getDescriptor")
    if descOk and descriptor then
        local first, firstOk = U.call(descriptor, "getForename")
        local last, lastOk = U.call(descriptor, "getSurname")
        local textName = ((firstOk and first) and tostring(first) or "") .. " " .. ((lastOk and last) and tostring(last) or "")
        textName = string.gsub(textName, "^%s+", "")
        textName = string.gsub(textName, "%s+$", "")
        if textName ~= "" then return textName end
    end
    local displayName, displayOk = U.call(actor, "getDisplayName")
    if displayOk and displayName and tostring(displayName) ~= "" then return tostring(displayName) end
    return "Survivor"
end

function U.speechDisplayMillis(textValue, requestedMillis)
    local line = tostring(textValue)
    -- The ventriloquist's very short opener yields to a reply on the same actor.
    if requestedMillis == 3000 and #line <= 48 then return requestedMillis end
    local minimum = U.config("dialogueDisplayMinMs")
    local maximum = math.max(minimum, U.config("dialogueDisplayMaxMs"))
    local base = U.config("dialogueDisplayBaseMs")
    local perCharacter = U.config("dialogueDisplayPerCharacterMs")
    return math.floor(math.max(minimum,
        math.min(maximum, base + #line * perCharacter)))
end

function U.isSleeping(actor)
    if actor == nil then return false end
    if select(1, U.call(actor, "isAsleep")) == true then return true end
    if select(1, U.call(actor, "isOnBed")) == true
        and select(1, U.call(actor, "getVariableString", "OnBedAnim")) == "Asleep" then
        return true
    end
    return anyFeatureHook(featureHooks.sleepProbe, actor)
end

function U.say(actor, textValue, requestedMillis)
    if actor == nil or textValue == nil then return false end
    if not U.isCompanion(actor) then return false end
    if U.isSleeping(actor) then return false end
    local line = tostring(textValue)
    local duration = U.speechDisplayMillis(line, requestedMillis)
    if U.hasMethod(actor, "emitCompanionSpeech") then
        local record = SC.Registry and SC.Registry.byId(SC.Registry.idOf(actor)) or nil
        local r, g, b = 1, 1, 1
        if SC.role("speechIdentity") then r, g, b = SC.role("speechIdentity").forRecord(record) end
        local accepted, ok = U.call(actor, "emitCompanionSpeech", line, r, g, b, duration)
        -- Rejection/exception may follow a partial native emission: never replay.
        return ok and accepted == true
    end
    if not U._speechColorsBridgeWarning then
        U._speechColorsBridgeWarning = true
        if SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
            SC.Diagnostics.report("speech", nil, "Speaker colours unavailable",
                "This native bridge uses white speech. Install the matching Lua/native build.")
        end
    end
    -- Owned native companions extend the newest actor-local line using a
    -- real-time clock. Older/test providers simply ignore this optional hook.
    U.call(actor, "setCompanionSpeechDisplayMillis", duration)
    -- IsoPlayer:Say routes through ChatManager's player branch. A non-local
    -- IsoPlayer can therefore inherit the local player's overhead bubble.
    -- Write to this character's own ChatElement first so both the text and its
    -- screen anchor stay on the companion actor.
    local _, actorChatOk = U.call(actor, "addLineChatElement", line)
    if actorChatOk then return true end
    -- A missing/broken ChatElement must not send a non-local IsoPlayer's line
    -- through ChatManager, which can place its bubble above the local player.
    if U.instanceOf(actor, "IsoPlayer") then return false end
    local _, ok = U.call(actor, "Say", line)
    if ok then return true end
    local _, lowerOk = U.call(actor, "say", line)
    return lowerOk
end

-- UI-category sounds obey the player's UI volume and never create an audible
-- world event for zombies. Callers use this only after the associated state
-- transition commits, so a rejected action retains only the ordinary button click.
local function playNativeUISound(manager, soundName)
    local ok, handle = pcall(function() return manager:playUISound(soundName) end)
    if not ok then return false end
    -- SoundManager returns zero when the event has no playable clip. Merely
    -- surviving pcall is therefore not proof that the user heard anything.
    local numeric = tonumber(handle)
    return numeric ~= nil and numeric ~= 0
end

function U.playUISound(soundName, fallbackSound)
    if type(soundName) ~= "string" or soundName == "" then return false end
    local ok, manager = pcall(function() return getSoundManager() end)
    if not ok or manager == nil then return false end
    if playNativeUISound(manager, soundName) then return true end
    if type(fallbackSound) == "string" and fallbackSound ~= ""
        and fallbackSound ~= soundName then
        return playNativeUISound(manager, fallbackSound)
    end
    return false
end

function U.text(key, fallback, ...)
    if type(getText) == "function" then
        local args = { ... }
        local ok, value = pcall(getText, key, unpack(args))
        if ok and value and value ~= key then return tostring(value) end
    end
    return fallback or key
end

function U.registryLiving(limit)
    local registry = SC.Registry
    if type(registry) ~= "table" or type(registry.living) ~= "function" then return {} end
    local ok, living = pcall(registry.living)
    if not ok then ok, living = pcall(registry.living, registry) end
    if not ok or living == nil then return {} end
    local result = {}
    -- `false` is the explicit uncapped form.  Most callers intentionally keep
    -- the configured companion cap, while roster builders must inspect the
    -- complete registry before filtering recruited followers.
    local maximum
    if limit == false then
        maximum = math.huge
    else
        maximum = limit or U.config("maxCompanions")
    end
    if type(living) == "table" and #living == 0 then
        for _, entry in pairs(living) do
            local actor = type(entry) == "table" and entry.actor or entry
            if actor then result[#result + 1] = actor end
            if #result >= maximum then break end
        end
    else
        U.each(living, maximum, function(entry)
            result[#result + 1] = type(entry) == "table" and entry.actor or entry
        end)
    end
    return result
end

function U.resolveActor(id)
    local registry = SC.Registry
    if type(registry) ~= "table" or type(registry.byId) ~= "function" then return nil, nil end
    local ok, entry = pcall(registry.byId, id)
    if not ok then ok, entry = pcall(registry.byId, registry, id) end
    if not ok or entry == nil then return nil, nil end
    -- Registry.byId returns a record even while its native actor is dormant.
    -- Never leak that record through the actor return slot.
    if type(entry) == "table" then
        if entry.actor ~= nil then return entry.actor, entry end
        -- Test/compatibility registries may return the actor directly. Native
        -- userdata never enters this branch; table-backed actors are still
        -- identifiable by their character surface.
        if type(entry.getSquare) == "function" or entry.__class ~= nil then
            return entry, nil
        end
        return nil, entry
    end
    return entry, nil
end

function U.squareKey(square)
    local x, y, z = U.position(square)
    if not x then return nil end
    return tostring(math.floor(x)) .. ":" .. tostring(math.floor(y)) .. ":" .. tostring(math.floor(z or 0))
end

function U.pointSegmentDistanceSq(point, startPoint, endPoint)
    local px, py, pz = U.position(point)
    local ax, ay, az = U.position(startPoint)
    local bx, by, bz = U.position(endPoint)
    if not px or not ax or not bx then return math.huge end
    if math.floor(az or 0) ~= math.floor(bz or 0)
        or math.floor(pz or 0) ~= math.floor(az or 0) then return math.huge end
    local dx, dy = bx - ax, by - ay
    local lengthSq = dx * dx + dy * dy
    if lengthSq <= 0.0001 then
        local qx, qy = px - ax, py - ay
        return qx * qx + qy * qy
    end
    local t = ((px - ax) * dx + (py - ay) * dy) / lengthSq
    t = U.clamp(t, 0, 1)
    local qx, qy = px - (ax + t * dx), py - (ay + t * dy)
    return qx * qx + qy * qy
end

function U.sortByScoreDescending(values)
    table.sort(values, function(a, b)
        if a.score == b.score then return tostring(a.kind or "") < tostring(b.kind or "") end
        return a.score > b.score
    end)
    return values
end

return U
