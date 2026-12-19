-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows
if not SC.GameplayUtil and type(require) == "function" then pcall(require, "SCGameplayUtil") end
if not SC.Call and type(require) == "function" then pcall(require, "SCCall") end

SC.Topology = SC.Topology or {}
local Topology = SC.Topology
local readBatch = nil
local scopedReadBatch = nil
local edgeFactsScratch = {}

-- A batch is a synchronous, read-only graph slice, never a saved path or a TTL
-- cache. The world is read again after returning/yielding, so a door toggle,
-- vehicle, construction change, or actor permission cannot survive into a later
-- movement decision as cached passability. Callers must not mutate the world
-- inside the callback; traversal execution always runs outside these batches.
local function newReadBatch(scoped)
    return { edges = {}, hazards = {}, traps = {}, trees = {}, occupying = {},
        terrain = not scoped and {} or nil, count = 0, hits = 0, scoped = scoped == true }
end

function Topology.withReadBatch(callback, ...)
    if readBatch then return callback(...) end
    local batch = scopedReadBatch or newReadBatch(false)
    readBatch = batch
    local results = SC.Call.pack(pcall(callback, ...))
    readBatch = nil
    Topology.lastBatch = { classifications = batch.count, hits = batch.hits }
    if not results[1] then error(results[2], 0) end
    return SC.Call.unpack(results, 2, results.n)
end

-- Resume existing graph reads across synchronous scoring phases. Only code
-- already using withReadBatch may use the shared facts. The owner discards the
-- slice before attempting a world action, even if that action is refused.
function Topology.newReadScope()
    local batch
    local function read(callback, ...)
        if readBatch or scopedReadBatch then return callback(...) end
        batch = batch or newReadBatch(true)
        scopedReadBatch = batch
        local results = SC.Call.pack(pcall(callback, ...))
        scopedReadBatch = nil
        if not results[1] then
            batch = nil
            error(results[2], 0)
        end
        return SC.Call.unpack(results, 2, results.n)
    end
    local function discard()
        batch = nil
    end
    return read, discard
end

-- Build 42.20.4 exposes many sprites, but they reduce to this finite set of
-- pathing conditions at the player-collision boundary.  Keeping the catalogue
-- next to the classifier makes additions auditable instead of accumulating as
-- unrelated stuck-recovery exceptions.  "native" means that Lua may choose the
-- edge, while the stock player/path state owns its animation and collision.
Topology.OBSTACLE_CATALOG = {
    { id = "unloaded_square", passage = "wait_for_chunk" },
    { id = "missing_floor", passage = "blocked" },
    { id = "solid_square", passage = "blocked" },
    { id = "solid_transparent", passage = "blocked" },
    { id = "cardinal_wall", passage = "blocked" },
    { id = "diagonal_corner", passage = "cardinal_detour" },
    { id = "open_door_or_gate", passage = "native" },
    { id = "closed_unlocked_door_or_gate", passage = "open_then_native" },
    { id = "key_locked_door_or_gate", passage = "unlock_then_native" },
    { id = "other_locked_door_or_gate", passage = "detour" },
    { id = "barricaded_door_or_gate", passage = "detour" },
    { id = "obstructed_door_or_gate", passage = "detour" },
    { id = "open_window", passage = "native_climb" },
    { id = "closed_unlocked_window", passage = "open_then_native_climb" },
    { id = "locked_window", passage = "inside_open_or_emergency_only" },
    { id = "smashed_window_with_glass", passage = "clear_then_native_climb" },
    { id = "smashed_window_clear", passage = "native_climb" },
    { id = "barricaded_window", passage = "detour" },
    { id = "invincible_window", passage = "detour" },
    { id = "empty_window_frame", passage = "native_climb" },
    { id = "low_fence", passage = "native_vault" },
    { id = "tall_hoppable_wall", passage = "native_climb_if_capable" },
    { id = "non_hoppable_wall_or_fence", passage = "detour" },
    { id = "stairs", passage = "native" },
    { id = "sloped_surface", passage = "native" },
    { id = "sheet_rope", passage = "native_climb" },
    { id = "water", passage = "blocked" },
    { id = "fire", passage = "avoid_or_emergency" },
    { id = "broken_glass", passage = "costly" },
    { id = "explosive_trap", passage = "avoid_or_emergency" },
    { id = "tree", passage = "detour" },
    { id = "bush", passage = "costly" },
    { id = "vehicle", passage = "detour_polygon" },
    { id = "full_square_object", passage = "detour" },
    { id = "thumpable_construction", passage = "detour" },
    { id = "pushable_object", passage = "detour" },
    { id = "living_actor", passage = "yield_or_detour" },
    { id = "safehouse_boundary", passage = "policy_block" },
}

local function U()
    return SC.GameplayUtil
end

local function occupyingFurniture(square)
    if readBatch then
        local cached = readBatch.occupying[square]
        if cached ~= nil then return cached end
    end
    local blocked = U().squareOccupyingObject(square) ~= nil
    if readBatch then readBatch.occupying[square] = blocked end
    return blocked
end

-- Reuse terrain observations only within one immediate read batch.
-- A resumed scoring scope continues to observe these facts as it did before.
local function terrainFacts(square)
    local terrain = readBatch and readBatch.terrain
    if not terrain or square == nil then return nil end
    local facts = terrain[square]
    if not facts then
        facts = {}
        terrain[square] = facts
    end
    return facts
end

local function rememberNativeSurface(square, stairs, slope)
    local facts = terrainFacts(square)
    if not facts then return end
    if facts.stairs == nil and type(stairs) == "boolean" then facts.stairs = stairs end
    if facts.slope == nil and type(slope) == "boolean" then facts.slope = slope end
end

local function nativeEdgeFacts(actor, fromSquare, toSquare)
    if readBatch == nil or type(_G) ~= "table" or not SC.Call then return nil end
    local bridge = rawget(_G, "SCBridge")
    if bridge == nil then return nil end
    local tracing = SC.Performance and type(SC.Performance.isTracing) == "function"
        and SC.Performance.isTracing() == true
    local scope = tracing and SC.Performance.beginScope("navigation.edge-native") or nil
    local called, filled = SC.Call.static(
        bridge, "fillEdgeFacts", actor, fromSquare, toSquare, edgeFactsScratch)
    if scope and SC.Performance and SC.Performance.endScope then
        SC.Performance.endScope(scope)
    end
    if not called or filled ~= true then return nil end
    -- The bridge collected the same HasStairs and hasSlopedSurface readings
    -- that the planar edge check will ask for. Keep their per-square results.
    if readBatch.terrain then
        rememberNativeSurface(fromSquare, edgeFactsScratch.stairsFrom, edgeFactsScratch.slopeFrom)
        rememberNativeSurface(toSquare, edgeFactsScratch.stairsTo, edgeFactsScratch.slopeTo)
    end
    return edgeFactsScratch
end

local function floorPosition(value)
    local x, y, z = U().position(value)
    if x == nil then return nil end
    return math.floor(x), math.floor(y), math.floor(z or 0)
end

local function callBoolean(value, methodName, ...)
    local result, ok = U().call(value, methodName, ...)
    return ok and result == true
end

local function enumValue(enumName, key)
    local root = type(_G) == "table" and rawget(_G, enumName) or nil
    if root == nil then return nil end
    local ok, value = pcall(function() return root[key] end)
    return ok and value or nil
end

local function squareHasFlag(square, flagName)
    if square == nil then return false end
    local flag = enumValue("IsoFlagType", flagName)
    if flag ~= nil then
        local value, ok = U().call(square, "has", flag)
        if ok then return value == true end
        local properties, propertiesOk = U().call(square, "getProperties")
        if propertiesOk and properties ~= nil then
            value, ok = U().call(properties, "has", flag)
            if ok then return value == true end
        end
    end
    local value, ok = U().call(square, "has", flagName)
    return ok and value == true
end

local function floorHasFlag(square, flagName)
    if square == nil then return false end
    local floor, floorOk = U().call(square, "getFloor")
    local flag = enumValue("IsoFlagType", flagName)
    if floorOk and floor ~= nil and flag ~= nil then
        local value, ok = U().call(floor, "hasProperty", flag)
        if ok then return value == true end
        local properties, propertiesOk = U().call(floor, "getProperties")
        if propertiesOk and properties ~= nil then
            value, ok = U().call(properties, "has", flag)
            if ok then return value == true end
        end
    end
    -- Headless fixtures and older/custom squares may expose only the aggregate
    -- flag. Production prefers the floor object above so a bridge built over
    -- water is not confused with the water tile it covers.
    return not floorOk and squareHasFlag(square, flagName)
end

function Topology.squareIsWater(square)
    local facts = terrainFacts(square)
    if facts and facts.water ~= nil then return facts.water end
    local water = floorHasFlag(square, "water")
    if facts then facts.water = water end
    return water
end

function Topology.squareHasSlope(square)
    local facts = terrainFacts(square)
    if facts and facts.slope ~= nil then return facts.slope end
    local slope = callBoolean(square, "hasSlopedSurface")
    if facts then facts.slope = slope end
    return slope
end

-- A tile is a tree if it carries the `tree` sprite property, whoever supplied
-- the tile. Tree-replacement mods ship their own sprites and need not produce
-- an IsoTree or an object named "tree"; the property is what makes the game
-- treat a tile as a tree at all, so it is the one signal that survives them.
local function spriteIsTree(object)
    local sprite, spriteOk = U().call(object, "getSprite")
    if not spriteOk or sprite == nil then return false end
    local properties, propertiesOk = U().call(sprite, "getProperties")
    if not propertiesOk or properties == nil then return false end
    local value, valueOk = U().call(properties, "Is", "tree")
    if valueOk and value == true then return true end
    value, valueOk = U().call(properties, "Val", "tree")
    return valueOk and value ~= nil and tostring(value) ~= ""
end

local function probeSquareTree(square)
    -- HasTree() is authoritative only when it says yes. A modded tree that does
    -- not raise the square's own flag used to end the probe here, so every
    -- later check was unreachable and a modded forest read as open ground.
    local tree, observed = U().call(square, "HasTree")
    if observed and tree == true then return true end
    tree, observed = U().call(square, "getTree")
    if observed and tree ~= nil then return true end
    local found = false
    U().squareObjects(square, function(object)
        if U().instanceOf(object, "IsoTree") or spriteIsTree(object) then
            found = true
            return false
        end
        local name, nameOk = U().call(object, "getObjectName")
        if nameOk and string.lower(tostring(name or "")) == "tree" then
            found = true
            return false
        end
    end, 32)
    return found
end

-- The route search asks this for every neighbour of every expanded node, and
-- each of those neighbours asks again for its own eight-square tree clearance,
-- so one slice re-probed the same squares dozens of times. In woodland that
-- was the whole 2 ms slice budget, and a search that spends many frames
-- yielding is a companion standing still before it takes its first step.
-- Memoised for the batch only: a batch is one synchronous read of the world,
-- so this cannot carry a felled tree into a later movement decision.
function Topology.squareHasTree(square)
    if square == nil then return false end
    if readBatch then
        local cached = readBatch.trees[square]
        if cached ~= nil then
            readBatch.hits = readBatch.hits + 1
            return cached
        end
    end
    local found = probeSquareTree(square)
    if readBatch then readBatch.trees[square] = found end
    return found
end

function Topology.squareHasSheetRope(square)
    if square == nil then return false end
    local rope, ok = U().call(square, "getSheetRope")
    if ok then return rope ~= nil end
    if type(square) == "table" then return square.haveSheetRope == true end
    return false
end

local function squareHasExplosiveTrap(square)
    if readBatch then
        local cached = readBatch.traps[square]
        if cached ~= nil then return cached end
    end
    local found = false
    U().squareObjects(square, function(object)
        if U().instanceOf(object, "IsoTrap") then
            found = true
            return false
        end
    end, 64)
    if readBatch then readBatch.traps[square] = found end
    return found
end

function Topology.squareHazards(square)
    if readBatch and readBatch.hazards[square] then return readBatch.hazards[square] end
    local hazards = {}
    if square == nil then return hazards end
    if squareHasFlag(square, "burning") then hazards.fire = true end
    local fire, fireOk = U().call(square, "getFire")
    if fireOk and fire ~= nil then hazards.fire = true end
    local glass, glassOk = U().call(square, "getBrokenGlass")
    if glassOk and glass ~= nil then hazards.brokenGlass = true end
    U().squareObjects(square, function(object)
        if U().instanceOf(object, "IsoFire") then hazards.fire = true
        elseif U().instanceOf(object, "IsoBrokenGlass") then hazards.brokenGlass = true
        elseif U().instanceOf(object, "IsoTrap") then hazards.explosiveTrap = true end
    end, 64)
    if readBatch then
        readBatch.hazards[square] = hazards
        readBatch.traps[square] = hazards.explosiveTrap == true
    end
    return hazards
end

function Topology.objectOpen(object)
    if object == nil then return false end
    if callBoolean(object, "isDestroyed") then return true end
    local value, ok = U().call(object, "IsOpen")
    if ok then return value == true end
    value, ok = U().call(object, "isOpen")
    return ok and value == true
end

-- IsoDoor.ToggleDoorActual clears its ordinary lock when an IsoPlayer opens
-- from either interior room sharing the door, unless the sprite is forceLocked.
-- The planner passes its prospective approach square; traversal passes the
-- square the companion has actually reached. IsoThumpable doors do not use
-- this native inside rule.
function Topology.doorOpensFromInside(actor, object, fromSquare)
    if not U().instanceOf(actor, "IsoPlayer")
        or not U().instanceOf(object, "IsoDoor") then return false end
    if callBoolean(object, "isPermaLocked") or callBoolean(object, "isLockedByCode") then
        return false
    end
    local code, codeKnown = U().call(object, "getLockedByCode")
    if codeKnown and type(code) == "number" and code > 0 then return false end
    local side = fromSquare or U().squareOf(actor)
    local room, roomKnown = U().call(side, "getRoom")
    if not roomKnown or room == nil then return false end
    local properties, propertiesKnown = U().call(object, "getProperties")
    if not propertiesKnown or properties == nil then return false end
    local forceLocked, forceKnown = U().call(properties, "has", "forceLocked")
    if not forceKnown or forceLocked == true then return false end
    local data = U().modData(object)
    if type(data) == "table" and data.CustomLock == true then return false end
    local owner, ownerKnown = U().call(object, "getSquare")
    if not ownerKnown or owner == nil then return false end
    local ownerRoom = select(1, U().call(owner, "getRoom"))
    if room == ownerRoom then return true end
    local opposite, oppositeKnown = U().call(object, "getOppositeSquare")
    if not oppositeKnown then
        -- B42 supplies this as an interface default, which is not exposed on
        -- every Lua door surface. Its public edge orientation gives the same
        -- opposite square without depending on that optional method.
        local north, northKnown = U().call(object, "getNorth")
        local x, y, z = U().position(owner)
        if not northKnown or type(north) ~= "boolean" or x == nil then return false end
        opposite = U().gridSquare(math.floor(x) - (north and 0 or 1),
            math.floor(y) - (north and 1 or 0), math.floor(z or 0))
    end
    local oppositeRoom = select(1, U().call(opposite, "getRoom"))
    return room == oppositeRoom
end

local function garageOpensFromSide(actor, object, fromSquare)
    if not U().instanceOf(actor, "IsoPlayer")
        or not U().instanceOf(object, "IsoDoor") then return false end
    local sprite, spriteKnown = U().call(object, "getSprite")
    local properties, propertiesKnown
    if spriteKnown then properties, propertiesKnown = U().call(sprite, "getProperties")
    else properties, propertiesKnown = U().call(object, "getProperties") end
    if not propertiesKnown or properties == nil then return false end
    local garage, garageKnown = U().call(properties, "has", "GarageDoor")
    local interior, interiorKnown = U().call(properties, "has", "InteriorSide")
    local forced, forcedKnown = U().call(properties, "has", "forceLocked")
    if not garageKnown or garage ~= true or not interiorKnown
        or type(interior) ~= "boolean" or not forcedKnown or forced ~= false then return false end
    local data = U().modData(object)
    if type(data) == "table" and data.CustomLock == true then return false end
    local north, northKnown = U().call(object, "getNorth")
    local owner = select(1, U().call(object, "getSquare"))
    local x, y = U().position(owner)
    local ax, ay = U().position(fromSquare or actor)
    if not northKnown or type(north) ~= "boolean" or x == nil or ax == nil then return false end
    -- Native ToggleDoorActual's garage allowance is based on the physical
    -- side, including garages whose inside tiles have no room definition.
    local ownerSide = north and ay >= y or not north and ax >= x
    return interior and ownerSide or not interior and not ownerSide
end

function Topology.actorCanUnlock(actor, object, fromSquare)
    if actor == nil or object == nil then return false end
    if Topology.doorOpensFromInside(actor, object, fromSquare) then return true end
    if callBoolean(object, "isPermaLocked") or callBoolean(object, "isLockedByCode") then
        return false
    end
    local code, codeOk = U().call(object, "getLockedByCode")
    if codeOk and type(code) == "number" and code > 0 then return false end
    local keyId, keyOk = U().call(object, "getKeyId")
    if not keyOk or type(keyId) ~= "number" then return false end
    if keyId >= 0 then
        local key, hasKey = U().call(U().inventory(actor), "haveThisKeyId", keyId)
        return hasKey and key ~= nil and key ~= false
    end
    if callBoolean(object, "isLockedByKey") then return false end
    return garageOpensFromSide(actor, object, fromSquare)
end

function Topology.doorBashable(object, tool)
    if not U().instanceOf(object, "IsoDoor")
        or not U().instanceOf(tool, "HandWeapon")
        or callBoolean(tool, "isBroken") then return false end
    local index, indexKnown = U().call(object, "getObjectIndex")
    local health, healthKnown = U().call(object, "getHealth")
    return indexKnown and tonumber(index) ~= nil and tonumber(index) >= 0
        and healthKnown and tonumber(health) ~= nil and tonumber(health) > 0
end

function Topology.objectLocked(object)
    if object == nil then return false end
    local value, ok = U().call(object, "isLocked")
    if ok and value == true then return true end
    value, ok = U().call(object, "isPermaLocked")
    if ok and value == true then return true end
    for _, methodName in ipairs({ "isLockedByKey", "isLockedByPadlock", "isLockedByCode" }) do
        value, ok = U().call(object, methodName)
        if ok and value == true then return true end
    end
    value, ok = U().call(object, "getLockedByCode")
    if ok and type(value) == "number" and value > 0 then return true end
    local data = U().modData(object)
    return type(data) == "table" and data.CustomLock == true
end

function Topology.objectBarricaded(object)
    if object == nil then return false end
    local value, ok = U().call(object, "isBarricaded")
    if ok and value == true then return true end
    local barricade, barricadeOk = U().call(object, "getBarricadeForCharacter", nil)
    return barricadeOk and barricade ~= nil
end

function Topology.windowSmashed(object)
    return callBoolean(object, "isSmashed")
end

function Topology.windowGlassRemoved(object)
    return callBoolean(object, "isGlassRemoved")
end

function Topology.windowInvincible(object)
    return callBoolean(object, "isInvincible")
end

local function verifiedClimbability(object, actor)
    if object == nil then return false, false end
    local value, ok = U().call(object, "canClimbThrough", actor)
    if ok then return value == true, true end
    value, ok = U().call(object, "canClimbThrough", nil)
    if ok then return value == true, true end
    return false, false
end

function Topology.canClimbThrough(object, actor)
    return verifiedClimbability(object, actor)
end

-- A normal window latch stops opening from outside, not from the room side.
-- Permanent and custom locks remain authoritative on either side.
function Topology.windowProtected(object)
    if callBoolean(object, "isPermaLocked") then return true end
    local data = U().modData(object)
    if type(data) == "table" and data.CustomLock == true then return true end
    for _, method in ipairs({ "isLockedByKey", "isLockedByPadlock", "isLockedByCode" }) do
        if callBoolean(object, method) then return true end
    end
    local code = select(1, U().call(object, "getLockedByCode"))
    local properties = select(1, U().call(object, "getProperties"))
    return (tonumber(code) or 0) > 0 or callBoolean(properties, "has", "forceLocked")
end

function Topology.windowOpensFromSide(object, fromSquare)
    if object == nil or Topology.objectBarricaded(object)
        or Topology.windowInvincible(object) or Topology.windowProtected(object) then return false end
    if not Topology.objectLocked(object) then return true end
    local outside, known = U().call(fromSquare, "isOutside")
    if known then return outside == false end
    local room, roomKnown = U().call(fromSquare, "getRoom")
    return roomKnown and room ~= nil
end

function Topology.windowImmediateDanger(actor, intent)
    local now = U().nowMs()
    if SC.role("attackState") and type(SC.role("attackState").underAttack) == "function"
        and SC.role("attackState").underAttack(actor, now) == true then return true end
    local snapshot = type(intent) == "table" and intent.snapshot or nil
    if type(snapshot) ~= "table" then return false end
    local checked = 0
    for _, list in ipairs({
        snapshot.humanThreat and {snapshot.humanThreat} or {},
        type(snapshot.immediateAttackers)=="table" and snapshot.immediateAttackers
            or type(snapshot.immediate)=="table" and snapshot.immediate or {},
        type(snapshot.threats)=="table" and snapshot.threats or {} }) do
        for _, entry in ipairs(list) do
            checked = checked + 1
            if checked > 128 then return false end
            local target = type(entry) == "table" and entry.actor or entry
            local hostile = U().isZombie(target) == true
                or entry==snapshot.humanThreat or type(entry) == "table" and entry.hostile == true
            if target and hostile and U().squareOf(target)~=nil and not U().isDead(target)
                and U().distance(actor, target) <= 3.95
                and Topology.strikeBarrier(actor, target, "melee", nil, {}) ~= true then
                return true
            end
        end
    end
    return false
end

-- Local, side-aware admission. Elevated onward proof is retained by NavTraversal
-- and is required again at the final native action boundary.
function Topology.windowAdmission(actor, object, fromSquare, toSquare, intent)
    if object == nil or fromSquare == nil or toSquare == nil then return false, "window_geometry_unknown" end
    local fx, fy, fz = U().position(fromSquare)
    local tx, ty, tz = U().position(toSquare)
    if fx == nil or tx == nil or math.floor(fz or 0) ~= math.floor(tz or 0)
        or math.abs(fx - tx) + math.abs(fy - ty) ~= 1 then return false, "window_invalid_edge" end
    for _, square in ipairs({ fromSquare, toSquare }) do
        local floor, known = U().call(square, "TreatAsSolidFloor")
        if not known or floor ~= true then return false, "window_missing_landing" end
        if not U().isSquareFree(square)
            or (square==toSquare or (fz or 0)>0) and occupyingFurniture(square)
            or Topology.squareIsWater(square) then return false, "window_landing_blocked" end
        local hazards = Topology.squareHazards(square)
        if hazards.fire or hazards.explosiveTrap then return false, "window_landing_hazard" end
    end
    if Topology.objectBarricaded(object) then return false, "window_barricaded" end
    if select(1,U().movingBlocker(toSquare,actor))~=nil then return false,"window_landing_occupied" end
    if Topology.windowInvincible(object) and not Topology.objectOpen(object) then return false, "window_invincible" end
    if not Topology.objectOpen(object) and not Topology.windowSmashed(object)
        and Topology.windowProtected(object) then return false, "window_protected_lock" end
    if not Topology.objectOpen(object) and not Topology.windowSmashed(object)
        and not Topology.windowOpensFromSide(object, fromSquare)
        and not Topology.windowImmediateDanger(actor, intent) then
        return false, "window_smash_not_emergency"
    end
    return true
end

function Topology.objectStateSignature(object)
    if object == nil then return "none" end
    return table.concat({
        Topology.objectOpen(object) and "open" or "closed",
        Topology.objectLocked(object) and "locked" or "unlocked",
        Topology.objectBarricaded(object) and "barricaded" or "clear",
        Topology.windowSmashed(object) and "smashed" or "intact",
        Topology.windowGlassRemoved(object) and "glass-removed" or "glass-present",
    }, ":")
end

local function probeSquareStairs(square)
    if square == nil then return false end
    local value, ok = U().call(square, "HasStairs")
    if ok then return value == true end
    value, ok = U().call(square, "hasStairs")
    if ok then return value == true end
    local found = false
    U().squareObjects(square, function(object)
        local stairs, stairsOk = U().call(object, "isStairsObject")
        if stairsOk and stairs == true then found = true return false end
        local objectType, typeOk = U().call(object, "getType")
        if typeOk and string.find(string.lower(tostring(objectType or "")),
            "stairs", 1, true) then found = true return false end
    end, 24)
    return found
end

function Topology.squareHasStairs(square)
    local facts = terrainFacts(square)
    if facts and facts.stairs ~= nil then return facts.stairs end
    local stairs = probeSquareStairs(square)
    if facts then facts.stairs = stairs end
    return stairs
end

local function cardinalDirection(fromSquare, toSquare)
    local fx, fy = floorPosition(fromSquare)
    local tx, ty = floorPosition(toSquare)
    if fx == nil or tx == nil then return nil end
    local key
    if tx > fx and ty == fy then key = "E"
    elseif tx < fx and ty == fy then key = "W"
    elseif ty > fy and tx == fx then key = "S"
    elseif ty < fy and tx == fx then key = "N" end
    return key and enumValue("IsoDirections", key) or nil
end

local function edgeOwner(fromSquare, toSquare)
    local fx, fy = floorPosition(fromSquare)
    local tx, ty = floorPosition(toSquare)
    if fx == nil or tx == nil then return nil end
    local owner, north = fromSquare, nil
    if ty < fy then north = true
    elseif ty > fy then owner, north = toSquare, true
    elseif tx < fx then north = false
    elseif tx > fx then owner, north = toSquare, false
    else return nil end
    return owner, north
end

function Topology.fenceHeight(object, fromSquare, toSquare)
    local utility = U()
    local tall, tallKnown = utility.call(object, "isTallHoppable")
    if tall == true then return "tall" end
    local low, lowKnown = utility.call(object, "isHoppable")
    if low == true then return "low" end
    if object ~= nil and tallKnown and tall == false and lowKnown and low == false then
        return "blocked"
    end
    local wall = utility.call(fromSquare, "getWallHoppableTo", toSquare)
    if wall ~= nil then return "tall" end
    local lowEdge, lowEdgeKnown = utility.call(fromSquare, "isHoppableTo", toSquare)
    if lowEdge == true then return "low" end
    local direction = cardinalDirection(fromSquare, toSquare)
    local wallEdge, wallEdgeKnown = utility.call(fromSquare,
        "isPlayerAbleToHopWallTo", direction, toSquare)
    if wallEdge == true then return "tall" end
    if object ~= nil and (lowEdgeKnown or wallEdgeKnown) then return "blocked" end
end

-- Return the concrete boundary object and a topology kind. Only cardinal edges
-- are legal: allowing diagonal adjacency here lets escape/path probes cut across
-- the solid corner made by two walls or a wall and a locked door.
function Topology.barrierBetween(fromSquare, toSquare)
    if fromSquare == nil or toSquare == nil then return nil, "invalid" end
    local fx, fy, fz = floorPosition(fromSquare)
    local tx, ty, tz = floorPosition(toSquare)
    if fx == nil or tx == nil then return nil, "invalid" end
    local dx, dy = math.abs(tx - fx), math.abs(ty - fy)
    if fz ~= tz then
        if dx + dy > 1 then return nil, "invalid" end
        return nil, "stairs"
    end
    if dx + dy == 0 then return nil, "same" end
    if dx + dy ~= 1 then return nil, "diagonal" end
    local owner, north = edgeOwner(fromSquare, toSquare)
    if owner == nil then return nil, "invalid" end

    -- Concrete edge getters remain authoritative for opened/modded objects even
    -- when their collision-only predicates have already gone false.
    local window, windowOk = U().call(fromSquare, "getWindowTo", toSquare)
    if windowOk and window ~= nil then return window, "window" end
    window, windowOk = U().call(fromSquare, "getWindowThumpableTo", toSquare)
    if windowOk and window ~= nil then return window, "window" end
    local frame, frameOk = U().call(fromSquare, "getWindowFrameTo", toSquare)
    if frameOk and frame ~= nil then return frame, "window_frame" end

    -- getDoorTo() remains authoritative for an opened gate even when the
    -- collision-only isDoorTo() predicate has already gone false. Checking the
    -- concrete object first prevents an open gate from being mistaken for the
    -- adjacent hoppable fence segment.
    local door, doorOk = U().call(fromSquare, "getDoorTo", toSquare)
    if doorOk and door ~= nil then return door, "door" end
    -- Multi-tile garage doors and some modded gates are published on their
    -- owning edge without participating in getDoorTo()/isDoorTo(). These are
    -- still ordinary doors for pathing and use the same open/lock policy.
    local garage, garageOk = U().call(owner, "getGarageDoor", north)
    if garageOk and garage ~= nil then return garage, "door" end
    local contextual, contextualOk = U().call(owner, "getDoorOrWindow", north)
    if contextualOk and contextual ~= nil then
        local isWindow, windowObserved = U().call(contextual, "isWindow")
        if U().instanceOf(contextual, "IsoWindow")
            or windowObserved and isWindow == true then
            return contextual, "window"
        end
        local isDoor, doorObserved = U().call(contextual, "isDoor")
        if U().instanceOf(contextual, "IsoDoor")
            or doorObserved and isDoor == true then
            return contextual, "door"
        end
    end
    local doorTo, doorToOk = U().call(fromSquare, "isDoorTo", toSquare)
    if doorToOk and doorTo == true then
        door, doorOk = U().call(owner, "getDoor", north)
        return doorOk and door or nil, "door"
    end
    local windowTo, windowToOk = U().call(fromSquare, "isWindowTo", toSquare)
    if windowToOk and windowTo == true then
        window, windowOk = U().call(owner, "getWindow", north)
        if windowOk and window ~= nil then return window, "window" end
        window, windowOk = U().call(owner, "getThumpableWindow", north)
        if windowOk and window ~= nil then return window, "window" end
        frame, frameOk = U().call(owner, "getWindowFrame", north)
        if frameOk and frame ~= nil then return frame, "window_frame" end
        return nil, "window"
    end
    -- A player-built door, and several of Build 42's glass and sliding doors,
    -- are IsoThumpable with isDoor() rather than IsoDoor, and are published on
    -- the edge's owning square instead of through getDoorTo(). The wall probe
    -- deliberately skips anything that reports isDoor(), so a closed one was
    -- reported as neither a door nor a wall and the edge read as open floor --
    -- which is how a companion walked into a glass door at a run. Treat it as
    -- the door it is, so the ordinary open/locked policy applies.
    local thumpableDoor
    U().squareSpecialObjects(owner, function(object)
        if not U().instanceOf(object, "IsoThumpable") then return end
        local isDoor, doorKnown = U().call(object, "isDoor")
        if not doorKnown or isDoor ~= true then return end
        -- Only the object standing on this edge, not the one on the far side
        -- of the same square.
        local facing, facingKnown = U().call(object, "getNorth")
        if facingKnown and facing ~= nil and facing ~= north then return end
        thumpableDoor = object
        return false
    end, 32)
    if thumpableDoor ~= nil then return thumpableDoor, "door" end

    -- Player context handling checks concrete hoppable objects as well as the
    -- low-fence predicate. Tall sports/football fences may be exposed only by
    -- getWallHoppableTo(): requiring isHoppableTo() first makes the planner
    -- reject an edge that the player's E action can climb.
    local fence, fenceOk = U().call(fromSquare, "getHoppableThumpableTo", toSquare)
    if not fenceOk or fence == nil then
        fence, fenceOk = U().call(fromSquare, "getHoppableTo", toSquare)
    end
    if not fenceOk or fence == nil then
        fence, fenceOk = U().call(fromSquare, "getWallHoppableTo", toSquare)
    end
    if fenceOk and fence ~= nil then return fence, "fence" end
    local hoppable, hopOk = U().call(fromSquare, "isHoppableTo", toSquare)
    if hopOk and hoppable == true then return nil, "fence" end
    -- Do not invoke the broader player wall probe for ordinary open floor.
    -- This function runs for every cardinal A-star neighbor; the native probe
    -- is both substantially more expensive than isBlockedTo() and meaningful
    -- only when the normal movement edge is actually blocked.
    if not U().edgeBlocked(fromSquare, toSquare) then return nil, "open" end
    -- Build 42 has a square-local wall affordance which is safe to query while
    -- A-star evaluates a remote edge. Unlike actor:canClimbOverWall(), it does
    -- not accidentally test whatever happens to be in front of the companion.
    local direction = cardinalDirection(fromSquare, toSquare)
    local wallHoppable, wallHoppableOk = U().call(
        fromSquare, "isPlayerAbleToHopWallTo", direction, toSquare)
    if wallHoppableOk and wallHoppable == true then return nil, "fence" end
    return nil, "blocked"
end

local ordinaryBarrierBetween = Topology.barrierBetween

-- A visible zombie is not necessarily reachable by a swing. Build 42's hit
-- list checks the native LOS ray and a separate transparent-wall rule; its
-- shove list also rejects blocked windows. Keep this geometry in topology so
-- the combat planner and the final attack dispatcher ask the same question.
local function strikeLosBlocked(fromSquare, toSquare)
    local los = type(_G) == "table" and rawget(_G, "LosUtil") or nil
    local methodOk, lineClear = pcall(function() return los and los.lineClear end)
    local cell = U().cell()
    if not methodOk or type(lineClear) ~= "function" or cell == nil then return false end
    local fx, fy, fz = floorPosition(fromSquare)
    local tx, ty, tz = floorPosition(toSquare)
    local ok, result = pcall(lineClear, cell, fx, fy, fz, tx, ty, tz, false)
    if not ok or result == nil then return false end
    local name = string.lower(tostring(result))
    if name == "blocked" or string.match(name, "%.blocked$") then
        return true, "blocked_los"
    end
    if string.find(name, "clearthroughcloseddoor", 1, true) then
        return true, "closed_door"
    end
    return false
end

local function strikePiercesTransparentWall(actor, weapon, action)
    if action ~= "melee" and action ~= "attack_melee" or weapon == nil then
        return false
    end
    local pierces, known = U().call(weapon,
        "canAttackPierceTransparentWall", actor, weapon)
    return known and pierces == true
end

local function strikeEdgeBarrier(fromSquare, toSquare, canPierce, allowClosedWindow, readBarrier)
    local object, kind = (readBarrier or Topology.barrierBetween)(fromSquare, toSquare)
    -- The transparent-wall probe may still report an opened gate. The concrete
    -- edge object is authoritative for the door's current state.
    if kind == "door" and object ~= nil and Topology.objectOpen(object)
        and not Topology.objectBarricaded(object) then return false end
    if kind == "door" then
        return true, "closed_door"
    end
    if kind == "window" then
        if object ~= nil and not Topology.objectBarricaded(object)
            and (allowClosedWindow or Topology.objectOpen(object)
                or Topology.windowSmashed(object)) then
            return false
        end
        return true, "closed_window"
    end
    if kind == "fence" then
        -- isHoppableTo includes empty window frames. barrierBetween already
        -- classifies those first; for a real fence only the low vaultable edge
        -- permits a normal strike. Tall fences need the native piercing rule.
        if object ~= nil and callBoolean(object, "isTallHoppable") then
            return not canPierce(), "high_fence"
        end
        local low, lowKnown = U().call(object, "isHoppable")
        if lowKnown and low == true then return false end
        local hoppable, hopKnown = U().call(fromSquare, "isHoppableTo", toSquare)
        if hopKnown and hoppable == true then
            if object == nil or not lowKnown or low == true then return false end
        end
        return true, "fence"
    end
    if kind == "window_frame" or kind == "same" then return false end
    local transparent, known = U().call(fromSquare, "getTransparentWallTo", toSquare)
    if not known or transparent == nil then
        transparent = select(1, U().call(toSquare, "getTransparentWallTo", fromSquare))
    end
    if transparent ~= nil then
        return not canPierce(), "transparent_wall"
    end
    if kind == "blocked" then return true, "wall" end
    return false
end

-- Return true only for a physical strike blocker. The caller may then route
-- around it; the attack dispatcher uses the same result before DoAttack.
-- The short grid ray catches doors/windows/fences between a long weapon and a
-- zombie more than one tile away, including both legs of a diagonal corner.
function Topology.strikeBarrier(actor, target, action, weapon, options, readBarrier)
    options = type(options) == "table" and options or {}
    local fromSquare, toSquare = U().squareOf(actor), U().squareOf(target)
    if fromSquare == nil or toSquare == nil then return false end
    local fx, fy, fz = floorPosition(fromSquare)
    local tx, ty, tz = floorPosition(toSquare)
    if fx == nil or tx == nil then return false end
    if fz ~= tz then return true, "different_floor" end
    if fx == tx and fy == ty then return false end
    local directOpenDoor = math.abs(fx - tx) + math.abs(fy - ty) == 1
    if directOpenDoor then
        local door, kind = (readBarrier or Topology.barrierBetween)(fromSquare, toSquare)
        directOpenDoor = kind == "door" and door ~= nil
            and Topology.objectOpen(door) and not Topology.objectBarricaded(door)
    end
    local losBlocked, losReason = strikeLosBlocked(fromSquare, toSquare)
    -- LOS can lag a door opening. The bounded edge ray below rechecks every
    -- door; it still rejects a genuinely closed one farther down the swing.
    if losBlocked and not directOpenDoor and losReason ~= "closed_door" then
        return true, losReason
    end

    local pierces
    local function canPierce()
        if pierces == nil then
            pierces = strikePiercesTransparentWall(actor, weapon, action)
        end
        return pierces
    end
    local targetTransparent, targetKnown = U().call(target,
        "isTransparentWallTo", actor)
    if not directOpenDoor and targetKnown and targetTransparent == true
        and not canPierce() then
        return true, "transparent_wall"
    end

    local ax, ay = U().position(actor)
    local bx, by = U().position(target)
    ax, ay = ax or fx + 0.5, ay or fy + 0.5
    bx, by = bx or tx + 0.5, by or ty + 0.5
    -- Walk the grid from the tiles the two positions are in. A square
    -- reference can trail its position by a tile; a ray measured from one
    -- tile but stepped from another never reaches its target and would fail
    -- closed as "too long", dropping a strike that is plainly in reach.
    local startX, startY = math.floor(ax), math.floor(ay)
    local endX, endY = math.floor(bx), math.floor(by)
    if startX ~= fx or startY ~= fy then
        fromSquare = U().gridSquare(startX, startY, fz) or fromSquare
        fx, fy = startX, startY
    end
    if endX ~= tx or endY ~= ty then
        toSquare = U().gridSquare(endX, endY, tz) or toSquare
        tx, ty = endX, endY
    end
    if fx == tx and fy == ty then return false end
    local dx, dy = bx - ax, by - ay
    local stepX, stepY = dx >= 0 and 1 or -1, dy >= 0 and 1 or -1
    local deltaX = dx ~= 0 and 1 / math.abs(dx) or math.huge
    local deltaY = dy ~= 0 and 1 / math.abs(dy) or math.huge
    local crossX = dx ~= 0 and ((dx > 0 and fx + 1 or fx) - ax) / dx or math.huge
    local crossY = dy ~= 0 and ((dy > 0 and fy + 1 or fy) - ay) / dy or math.huge
    local x, y = fx, fy
    local function squareAt(sx, sy)
        if sx == fx and sy == fy then return fromSquare end
        if sx == tx and sy == ty then return toSquare end
        return U().gridSquare(sx, sy, fz)
    end
    local function edgeBlocked(x1, y1, x2, y2)
        local first, second = squareAt(x1, y1), squareAt(x2, y2)
        if first == nil or second == nil then return true, "unloaded_edge" end
        local windowStrike = options.allowClosedWindow == true
            and (action == "melee" or action == "attack_melee")
        return strikeEdgeBarrier(first, second, canPierce, windowStrike, readBarrier)
    end
    for _ = 1, 12 do
        if x == tx and y == ty then return false end
        if crossX < crossY - 0.000001 then
            local blocked, reason = edgeBlocked(x, y, x + stepX, y)
            if blocked then return true, reason end
            x, crossX = x + stepX, crossX + deltaX
        elseif crossY < crossX - 0.000001 then
            local blocked, reason = edgeBlocked(x, y, x, y + stepY)
            if blocked then return true, reason end
            y, crossY = y + stepY, crossY + deltaY
        else
            -- A ray exactly through a tile corner must not clip either wall.
            local legs = {
                { x, y, x + stepX, y }, { x, y, x, y + stepY },
                { x + stepX, y, x + stepX, y + stepY },
                { x, y + stepY, x + stepX, y + stepY },
            }
            for _, leg in ipairs(legs) do
                local blocked, reason = edgeBlocked(leg[1], leg[2], leg[3], leg[4])
                if blocked then return true, reason end
            end
            x, y = x + stepX, y + stepY
            crossX, crossY = crossX + deltaX, crossY + deltaY
        end
    end
    return true, "strike_ray_too_long"
end

local ordinaryStrikeBarrier = Topology.strikeBarrier

-- Share only directed boundary geometry for one synchronous visual slice.
-- Native LOS and the strike's weapon, window and object-state policy stay live.
function Topology.newStrikeBarrierReadScope()
    if Topology.barrierBetween ~= ordinaryBarrierBetween
        or Topology.strikeBarrier ~= ordinaryStrikeBarrier then return nil end
    local bySource, count, stock = {}, 0, true
    local function between(fromSquare, toSquare)
        stock = stock and Topology.barrierBetween == ordinaryBarrierBetween
        if not stock or fromSquare == nil or toSquare == nil then
            return Topology.barrierBetween(fromSquare, toSquare)
        end
        local destinations = bySource[fromSquare]
        local found = destinations and destinations[toSquare]
        if found then return found.object, found.kind end
        local object, kind = ordinaryBarrierBetween(fromSquare, toSquare)
        if count < 128 then
            if not destinations then
                destinations = {}
                bySource[fromSquare] = destinations
            end
            destinations[toSquare] = { object = object, kind = kind }
            count = count + 1
        end
        return object, kind
    end
    local function strike(actor, target, action, ...)
        local read = Topology.strikeBarrier
        if read ~= ordinaryStrikeBarrier then
            stock = false
            return read(actor, target, action, ...)
        end
        local weapon, options = ...
        return read(actor, target, action, weapon, options, between)
    end
    return { topology = Topology, between = between, strike = strike }
end

local function thumpableBlocker(actor, fromSquare, toSquare)
    local found, kind
    local function inspect(object, ownerSquare)
        local moved, movedOk = U().call(object, "isMovedThumpable")
        if ownerSquare == toSquare and movedOk and moved == true then
            found, kind = object, "moved_object" return false
        end
        local blockAll, blockOk = U().call(object, "isBlockAllTheSquare")
        if ownerSquare == toSquare and blockOk and blockAll == true then
            found, kind = object, "full_square_thumpable" return false
        end
        if not U().instanceOf(object, "IsoThumpable") then return end
        local door, doorOk = U().call(object, "isDoor")
        local window, windowOk = U().call(object, "isWindow")
        local pass, passOk = U().call(object, "isCanPassThrough")
        if (not doorOk or door ~= true) and (not windowOk or window ~= true)
            and (not passOk or pass ~= true) then
            local collides, collisionOk = U().call(
                object, "TestCollide", actor, fromSquare, toSquare)
            if collisionOk and collides == true then
                found, kind = object, "wall_thumpable" return false
            end
        end
    end
    U().squareSpecialObjects(fromSquare, function(object)
        return inspect(object, fromSquare)
    end, 48)
    if found == nil then
        U().squareSpecialObjects(toSquare, function(object)
            return inspect(object, toSquare)
        end, 48)
    end
    return found, kind
end

local function classifyEdge(actor, fromSquare, toSquare, options)
    options = type(options) == "table" and options or {}
    local result = {
        traversable = false, affordance = "invalid", reason = "invalid_edge",
        object = nil, static = true, dynamic = false,
        cost = math.huge, requiresNative = false,
        fromSquare = fromSquare, toSquare = toSquare,
    }
    if fromSquare == nil or toSquare == nil then return result end
    local fx, fy, fz = floorPosition(fromSquare)
    local tx, ty, tz = floorPosition(toSquare)
    if fx == nil or tx == nil then return result end
    local dx, dy = math.abs(tx - fx), math.abs(ty - fy)
    if fz == tz and dx == 1 and dy == 1 then
        -- Diagonal movement is safe only when the complete two-tile-wide corner
        -- is open. Requiring both possible cardinal decompositions prevents
        -- corner cutting through walls, doors, windows, fences, vehicles or
        -- occupied geometry while allowing a human-looking 45-degree stride in
        -- genuinely open space.
        local horizontal = U().gridSquare(tx, fy, fz)
        local vertical = U().gridSquare(fx, ty, fz)
        if horizontal == nil or vertical == nil then
            result.affordance, result.reason = "diagonal", "diagonal_corner"
            return result
        end
        local legs = {
            { fromSquare, horizontal }, { horizontal, toSquare },
            { fromSquare, vertical }, { vertical, toSquare },
        }
        local diagonalHazardCost = 0
        local diagonalHazards = {}
        for _, leg in ipairs(legs) do
            local edge = Topology.classifyEdge(actor, leg[1], leg[2], options)
            if edge.traversable ~= true or edge.affordance ~= "open" then
                result.affordance, result.reason = "diagonal", "diagonal_corner"
                return result
            end
            diagonalHazardCost = math.max(diagonalHazardCost,
                math.max(0, (tonumber(edge.cost) or 1) - 1))
            for hazard, present in pairs(edge.hazards or {}) do
                if present == true then diagonalHazards[hazard] = true end
            end
        end
        result.traversable = true
        result.affordance = "diagonal_open"
        result.reason = "traversable"
        result.cost = math.sqrt(2) + diagonalHazardCost
        result.hazards = diagonalHazards
        result.static = true
        return result
    end
    if fz == tz and dx + dy ~= 1 then
        result.affordance = dx + dy == 0
            and "same" or "diagonal"
        result.reason = result.affordance == "diagonal"
            and "diagonal_corner" or "same_square"
        return result
    end
    local nativeFacts = nativeEdgeFacts(actor, fromSquare, toSquare)
    -- Keep the floor-object water test authoritative: square.hasWater also sees
    -- water below bridges. The native helper still publishes its raw value for
    -- diagnostics and future game-version-specific validation.
    if Topology.squareIsWater(toSquare) then
        result.affordance, result.reason = "water", "water_terrain"
        return result
    end
    -- The stock player pathfinder rejects tree-occupied destinations even
    -- though the broad square-free probe can admit them. Treat the trunk cell
    -- as a detour and retain only the existing clearance cost for neighbours.
    if nativeFacts and nativeFacts.tree == true
        or not nativeFacts and Topology.squareHasTree(toSquare) then
        result.affordance, result.reason = "tree", "tree_occupied"
        return result
    end
    local hazards = nativeFacts and {
        fire = nativeFacts.fire == true,
        brokenGlass = nativeFacts.brokenGlass == true,
    } or Topology.squareHazards(toSquare)
    -- Explosive traps are policy-sensitive and not represented by a stable
    -- public square getter, so preserve the Lua object scan for that one fact.
    if nativeFacts and squareHasExplosiveTrap(toSquare) then
        hazards.explosiveTrap = true
    end
    result.hazards = hazards
    local hazardCost = 0
    if hazards.fire then
        if options.allowHazards ~= true then
            result.affordance, result.reason = "fire", "fire_hazard"
            return result
        end
        hazardCost = hazardCost
            + (U().config("navigationFireEmergencyPenalty"))
    end
    if hazards.explosiveTrap then
        if options.allowHazards ~= true then
            result.affordance, result.reason = "trap", "explosive_trap_hazard"
            return result
        end
        hazardCost = hazardCost
            + (U().config("navigationExplosiveTrapEmergencyPenalty"))
    end
    if hazards.brokenGlass then
        hazardCost = hazardCost
            + (U().config("navigationBrokenGlassPenalty"))
    end
    local vehicle, vehicleOk = nativeFacts and nativeFacts.vehicle, nativeFacts ~= nil
    if not nativeFacts then vehicle, vehicleOk = U().call(toSquare, "getVehicleContainer") end
    if vehicleOk and vehicle ~= nil then
        result.affordance, result.reason, result.object =
            "vehicle", "vehicle_footprint", vehicle
        return result
    end
    local squareFree = nativeFacts and nativeFacts.squareFree == true
        or not nativeFacts and U().isSquareFree(toSquare)
    if nativeFacts and not squareFree then
        -- The native isFree(true) fact includes living bodies. A teammate in
        -- front of a Follow column must remain dynamic traffic, not turn the
        -- road square into a permanent wall for both the open-route proof and
        -- the pathfinder. Recheck static geometry only when a teammate or the
        -- player explains the native failure. A zombie, a stranger, an animal,
        -- furniture and pushables stay blocked; a column-flow route ignores
        -- crowd cost, so treating a zombie as traffic planned a path through it.
        local occupant, kind = U().movingBlocker(toSquare, actor,
            { preferNonFriendly = true })
        if occupant ~= nil
            and (kind == "companion_crowd" or kind == "player_crowd")
            and U().isSquareFree(toSquare)
            and not occupyingFurniture(toSquare) then
            squareFree = true
        end
    end
    if not squareFree then
        result.affordance, result.reason = "blocked", "square_blocked"
        return result
    end
    -- isFree(true) can accept a tile occupied by a table or shelf even though
    -- the character capsule cannot cross its centre. The planner must use the
    -- same standing geometry as interaction placement or it repeatedly walks
    -- into furniture instead of taking a reachable route around it.
    if occupyingFurniture(toSquare) then
        result.affordance, result.reason = "blocked", "furniture_occupied"
        return result
    end
    if options.ignoreSafehouse ~= true and U().safehouseBlocker(toSquare, actor) then
        result.affordance, result.reason = "policy", "safehouse_boundary"
        return result
    end

    local object, kind
    if nativeFacts then
        object, kind = nativeFacts.barrierObject, tostring(nativeFacts.barrierKind or "invalid")
    else
        object, kind = Topology.barrierBetween(fromSquare, toSquare)
    end
    if kind == "open" and (nativeFacts and (nativeFacts.slopeFrom == true
        or nativeFacts.slopeTo == true) or not nativeFacts
        and (Topology.squareHasSlope(fromSquare) or Topology.squareHasSlope(toSquare))) then
        kind = "slope"
    end
    result.object, result.affordance = object, kind
    if kind == "invalid" or kind == "blocked" or kind == "diagonal" then
        result.reason = kind == "diagonal" and "diagonal_corner" or "blocked_edge"
        return result
    end
    local thumpable, thumpableKind
    if nativeFacts then
        thumpable, thumpableKind = nativeFacts.thumpableObject,
            nativeFacts.thumpableKind
    else
        thumpable, thumpableKind = thumpableBlocker(actor, fromSquare, toSquare)
    end
    -- A player-built hoppable IsoThumpable still reports collision. Once the
    -- edge getters have positively identified that exact object as a door,
    -- window or fence, its collision is the traversal affordance—not a second
    -- wall layered over it.
    local recognizedTraversalObject = thumpable ~= nil and object ~= nil
        and thumpable == object and (kind == "door" or kind == "window"
            or kind == "window_frame" or kind == "fence")
    if thumpable ~= nil and not recognizedTraversalObject then
        result.object, result.affordance, result.reason = thumpable,
            thumpableKind or "thumpable", thumpableKind or "thumpable_collision"
        return result
    end

    if kind == "open" then
        local nativeBlocked, nativeOk = nativeFacts and nativeFacts.nativeBlocked,
            nativeFacts ~= nil
        if not nativeFacts then
            nativeBlocked, nativeOk = U().call(fromSquare, "testPathFindAdjacent", actor,
                tx - fx, ty - fy, tz - fz)
        end
        if nativeOk and nativeBlocked == true then
            result.affordance, result.reason = "blocked", "native_directional_edge"
            return result
        end
    end

    if kind == "door" then
        if object == nil then result.reason = "door_object_missing" return result end
        if Topology.objectBarricaded(object) then
            result.reason = "door_barricaded" return result
        end
        local obstructed, obstructedOk = U().call(object, "isObstructed")
        if obstructedOk and obstructed == true then
            result.reason = "door_obstructed" return result
        end
        if Topology.objectLocked(object) and not Topology.objectOpen(object)
            and not Topology.actorCanUnlock(actor, object, fromSquare) then
            local targetRoom = options.doorBashTargetRoom
            local targetBoundary = targetRoom == nil
                or (select(1, U().call(toSquare, "getRoom")) == targetRoom
                    and select(1, U().call(fromSquare, "getRoom")) ~= targetRoom)
            if options.allowDoorBash == true and targetBoundary
                and Topology.doorBashable(object, options.doorBashTool) then
                result.bashDoor = true
                -- A sealed-room certificate has already ruled out every
                -- ordinary entry. Keep the real destructive work, but avoid
                -- expanding a county of cheaper A-star nodes first.
                result.cost = targetRoom and 3 or 45
                result.requiresNative = true
                result.traversable = true
                result.reason = "door_bash_required"
                return result
            end
            result.reason = "door_locked" return result
        end
        result.cost = Topology.objectOpen(object) and 1 or 2.2
        result.requiresNative = not Topology.objectOpen(object)
    elseif kind == "window" then
        if object == nil then result.reason = "window_object_missing" return result end
        if SC.NavTraversal and SC.NavTraversal.windowEdgeHeld(actor,object,fromSquare,options.now) then
            result.reason="window_cycle" return result
        end
        if options.forbiddenWindow == object then result.reason = "window_return_shortcut" return result end
        local admitted, why = Topology.windowAdmission(actor, object, fromSquare, toSquare, options)
        if not admitted then result.reason = why return result end
        if Topology.objectBarricaded(object) then result.reason = "window_barricaded" return result end
        if Topology.windowInvincible(object) and not Topology.objectOpen(object) then
            result.reason = "window_invincible" return result
        end
        local climbable, verified = verifiedClimbability(object, actor)
        if not verified then result.reason = "window_climbability_unknown" return result end
        -- Build 42's IsoWindow.canClimbThrough() returns false while an intact
        -- window is shut, even when opening or smashing it is the next native
        -- action. Keep only concrete, verified IsoWindows eligible for that
        -- preparation; after the state changes, recheck actual climbability.
        local intactClosed = not Topology.objectOpen(object)
            and not Topology.windowSmashed(object)
        local canPrepare = intactClosed and U().instanceOf(object, "IsoWindow")
        if not climbable and not canPrepare then
            result.reason = "window_not_climbable" return result
        end
        -- Preparing an intact window can end in broken glass. Prefer a
        -- reasonably nearby door even when crossing the window is shorter.
        result.cost = Topology.objectOpen(object) and 2.5
            or (Topology.windowSmashed(object) and 4 or 35)
        result.requiresNative = true
    elseif kind == "window_frame" then
        if object == nil then result.reason = "window_frame_blocked" return result end
        if SC.NavTraversal and SC.NavTraversal.windowEdgeHeld(actor,object,fromSquare,options.now) then
            result.reason="window_cycle" return result
        end
        if options.forbiddenWindow == object then result.reason = "window_return_shortcut" return result end
        local admitted, why = Topology.windowAdmission(actor, object, fromSquare, toSquare, options)
        if not admitted then result.reason = why return result end
        local climbable, verified = verifiedClimbability(object, actor)
        if not verified then result.reason = "window_frame_climbability_unknown" return result end
        if not climbable then result.reason = "window_frame_blocked" return result end
        result.cost, result.requiresNative = 2.5, true
    elseif kind == "fence" then
        local height = Topology.fenceHeight(object, fromSquare, toSquare)
        if height == "blocked" then
            result.reason = "fence_not_hoppable"
            return result
        end
        if height == "tall" then
            -- canClimbOverWall(direction) is relative to the actor's current
            -- square. Calling it while A-star evaluates a distant fence tests
            -- an unrelated edge. The actor's recovery applies to all tall fences.
            local blocked = U().companionTallFenceBlock
                and U().companionTallFenceBlock(actor, options.now)
            if blocked then
                result.reason, result.static, result.dynamic = blocked, false, true
                return result
            end
            -- Allow a short walk around the end of the fence, including the
            -- walk back on the other side. Tall climbs take time and stamina.
            result.cost = 16
        else
            result.cost = 2.5
        end
        result.requiresNative = true
    elseif kind == "stairs" then
        local hasStairs = nativeFacts and (nativeFacts.stairsFrom == true
            or nativeFacts.stairsTo == true) or not nativeFacts
            and (Topology.squareHasStairs(fromSquare) or Topology.squareHasStairs(toSquare))
        if not hasStairs then
            result.reason = "stairs_not_confirmed" return result
        end
        result.cost, result.requiresNative = 3, true
    elseif kind == "slope" then
        result.cost, result.requiresNative = 2, true
    else
        result.cost = 1
    end
    result.cost = result.cost + hazardCost
    result.traversable, result.reason = true, "traversable"
    result.static = not result.dynamic
    return result
end

local function classifyEdgeCached(actor, fromSquare, toSquare, options)
    if not readBatch or fromSquare == nil or toSquare == nil then
        return classifyEdge(actor, fromSquare, toSquare, options)
    end
    if readBatch.count >= 2048 then return classifyEdge(actor, fromSquare, toSquare, options) end
    options = type(options) == "table" and options or {}
    local policy = (options.allowHazards == true and "hazards:" or "safe:")
        .. (options.ignoreSafehouse == true and "public" or "permission")
        .. ":window:" .. tostring(options.forbiddenWindow) .. ":snapshot:" .. tostring(options.snapshot)
        .. (options.allowDoorBash == true
            and ":bash:" .. tostring(options.doorBashTool)
                .. ":room:" .. tostring(options.doorBashTargetRoom)
            or ":ordinary")
    local owner = actor or false
    local actors = readBatch.edges
    actors[owner] = actors[owner] or {}
    local origins = actors[owner]
    origins[fromSquare] = origins[fromSquare] or {}
    local destinations = origins[fromSquare]
    destinations[toSquare] = destinations[toSquare] or {}
    local policies = destinations[toSquare]
    if policies[policy] then
        readBatch.hits = readBatch.hits + 1
        return policies[policy]
    end
    local result = classifyEdge(actor, fromSquare, toSquare, options)
    if readBatch.count < 2048 then
        local kind = result.affordance
        -- Window cycles and tall-fence retries can expire between segment
        -- proofs. Keep those classifications live in a resumed read slice.
        if not readBatch.scoped or kind ~= "window" and kind ~= "window_frame"
            and kind ~= "fence" then
            policies[policy] = result
        end
        readBatch.count = readBatch.count + 1
    end
    return result
end

function Topology.classifyEdge(actor, fromSquare, toSquare, options)
    local performance = SC.Performance
    if not performance or type(performance.isTracing) ~= "function"
        or performance.isTracing() ~= true then
        return classifyEdgeCached(actor, fromSquare, toSquare, options)
    end
    local started = U().nowMs()
    local scope = performance.beginScope("navigation.edge-classification")
    local values = SC.Call.pack(pcall(
        classifyEdgeCached, actor, fromSquare, toSquare, options))
    performance.endScope(scope)
    performance.record("navigation.edge-classification", U().idOf(actor),
        U().nowMs() - started, 1, false)
    if values[1] ~= true then error(values[2], 0) end
    return SC.Call.unpack(values, 2, values.n)
end

local cardinalOffsets = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }

function Topology.localSignature(actor, origin)
    local x, y, z = floorPosition(origin)
    if x == nil then return "invalid" end
    local parts = { U().squareKey(origin) or (tostring(x) .. ":" .. tostring(y) .. ":" .. tostring(z)) }
    for _, offset in ipairs(cardinalOffsets) do
        local square = U().gridSquare(x + offset[1], y + offset[2], z)
        local edge = Topology.classifyEdge(actor, origin, square, {})
        parts[#parts + 1] = tostring(edge.affordance) .. ":" .. tostring(edge.reason)
            .. ":" .. Topology.objectStateSignature(edge.object)
    end
    return table.concat(parts, "|")
end

-- Bounded cardinal flood-fill used by combat escape planning. It returns only
-- squares that can be reached under the same edge policy as Navigation.
function Topology.newEscapeSearch(actor, origin, options)
    options = type(options) == "table" and options or {}
    local ox, oy, oz = floorPosition(origin)
    local job = {
        actor = actor, origin = origin, options = options,
        radius = math.max(1, math.floor(tonumber(options.radius) or 5)),
        nodeBudget = math.max(4, math.floor(tonumber(options.nodeBudget) or 64)),
        exitLimit = math.max(1, math.floor(tonumber(options.exitLimit) or 16)),
        queue = {}, head = 1, processed = 0, edgeChecks = 0,
        visited = {}, reachable = {}, exits = {}, portals = {}, portalSeen = {},
        originKey = U().squareKey(origin),
        complete = ox == nil,
    }
    if ox ~= nil then
        job.queue[1] = { square = origin, distance = 0, cost = 0, nextEdge = 1 }
        job.visited[job.originKey or tostring(origin)] = true
    end
    return job
end

function Topology.escapeSearchValid(job, deadline, clock)
    if type(job) ~= "table" then return false end
    clock = type(clock) == "function" and clock or U().nowMs
    local portals = job.portals or {}
    local index = math.max(1, math.floor(tonumber(job.validationIndex) or 1))
    local used = 0
    while index <= #portals do
        -- Portal verification is part of the same cooperative frame budget as
        -- edge expansion. Preserve its cursor rather than rescanning an
        -- expensive prefix whenever the deadline is reached.
        if deadline and used > 0 and clock() >= deadline then
            job.validationIndex = index
            return true, false, used
        end
        local portal = portals[index]
        local object = Topology.barrierBetween(portal.fromSquare, portal.toSquare)
        if object ~= portal.object
            or Topology.objectStateSignature(object) ~= portal.signature then
            job.validationIndex = 1
            return false, true, used + 1
        end
        index, used = index + 1, used + 1
    end
    job.validationIndex = 1
    return true, true, used
end

local function advanceEscapeSearch(job, edgeQuota, deadline, clock)
    local used = 0
    edgeQuota = math.max(1, math.floor(tonumber(edgeQuota) or 24))
    clock = type(clock) == "function" and clock or U().nowMs
    local valid, validationComplete, validationUsed =
        Topology.escapeSearchValid(job, deadline, clock)
    validationUsed = tonumber(validationUsed) or 0
    if not valid then
        job.complete, job.invalidated = true, true
        return {}, {}, { used = validationUsed, edgeUsed = 0,
            processed = job.processed, complete = true, invalidated = true }
    end
    if validationComplete ~= true or validationUsed >= edgeQuota then
        return job.reachable, job.exits, { used = validationUsed, edgeUsed = 0,
            processed = job.processed, edgeChecks = job.edgeChecks,
            complete = false, validationPending = true, originKey = job.originKey }
    end
    local edgeQuotaRemaining = edgeQuota - validationUsed
    while not job.complete and job.head <= #job.queue and used < edgeQuotaRemaining do
        -- Always establish the four immediate cardinal options on a fresh
        -- emergency. Deeper geometry yields without postponing close defense.
        if deadline and used > 0 and job.edgeChecks >= 4 and clock() >= deadline then break end
        local current = job.queue[job.head]
        job.processed = math.max(job.processed, job.head)
        if current.distance < job.radius and current.nextEdge <= #cardinalOffsets then
            local cx, cy, cz = floorPosition(current.square)
            local offset = cardinalOffsets[current.nextEdge]
            current.nextEdge = current.nextEdge + 1
            used, job.edgeChecks = used + 1, job.edgeChecks + 1
            if cx ~= nil then
                local square = U().gridSquare(cx + offset[1], cy + offset[2], cz)
                local key = square and U().squareKey(square) or nil
                if key and not job.visited[key] then
                    local edge = Topology.classifyEdge(job.actor, current.square, square, job.options)
                    if edge.traversable == true then
                        if edge.object and not job.portalSeen[edge.object] then
                            -- A continuation cannot retain an opening that was
                            -- closed/locked/removed between its bounded slices.
                            -- Limit recurring validation work, not the flood fill.
                            -- Dense door/fence layouts may contain more portals;
                            -- the selected route is always revalidated edge by
                            -- edge before use, so an untracked portal must not
                            -- truncate reachable escape space.
                            if #job.portals < 16 then
                                job.portalSeen[edge.object] = true
                                job.portals[#job.portals + 1] = {
                                    object = edge.object, fromSquare = current.square,
                                    toSquare = square,
                                    signature = Topology.objectStateSignature(edge.object),
                                }
                            else
                                job.portalValidationTruncated = true
                            end
                        end
                        -- A wall can reject one directed approach to a square
                        -- which remains reachable around the other side. Mark a
                        -- node visited only after an admissible edge reaches it.
                        job.visited[key] = true
                        local node = {
                            square = square,
                            x = cx + offset[1], y = cy + offset[2], z = cz,
                            parent = current,
                            fromSquare = current.square,
                            distance = current.distance + 1,
                            traversalCost = (tonumber(current.traversalCost)
                                or tonumber(current.cost) or 0)
                                + (tonumber(edge.cost) or 1),
                            requiresNative = edge.requiresNative == true,
                            via = edge, nextEdge = 1,
                        }
                        job.queue[#job.queue + 1] = node
                        job.reachable[#job.reachable + 1] = node
                        if edge.affordance ~= "open" and #job.exits < job.exitLimit then
                            job.exits[#job.exits + 1] = {
                                kind = edge.affordance, square = square,
                                fromSquare = current.square, object = edge.object,
                                distance = node.distance, requiresNative = edge.requiresNative,
                            }
                        end
                    end
                end
            end
        else
            job.head = job.head + 1
        end
        if #job.queue >= job.nodeBudget then job.complete = true end
    end
    if job.head > #job.queue then job.complete = true end
    return job.reachable, job.exits, {
        processed = job.processed, edgeChecks = job.edgeChecks,
        used = used + validationUsed, edgeUsed = used,
        complete = job.complete, originKey = job.originKey,
        portalValidationTruncated = job.portalValidationTruncated == true,
    }
end

function Topology.resumeEscapeSearch(job, edgeQuota, deadline, clock)
    return Topology.withReadBatch(advanceEscapeSearch, job, edgeQuota, deadline, clock)
end

function Topology.reachableEscapeSquares(actor, origin, options)
    local job = Topology.newEscapeSearch(actor, origin, options)
    local raw, exits, meta = Topology.resumeEscapeSearch(job, job.nodeBudget * 4)
    meta.signature = Topology.localSignature(actor, origin)
    return raw, exits, meta
end

-- A flood-fill continuation is only a planning cache. Before Senses exposes a
-- square as an actionable retreat destination, re-read every edge in that
-- node's parent chain without the batch memo. This catches a car, wall, door or
-- construction inserted after an earlier slice and gives one coherent
-- main-thread validation of the route actually selected for use.
function Topology.validateEscapeNode(actor, node, options)
    if type(node) ~= "table" or node.square == nil then return false, "invalid_node", 0 end
    local chain, cursor, guard = {}, node, 0
    while cursor and cursor.parent do
        guard = guard + 1
        if guard > 16 then return false, "parent_cycle", guard end
        chain[#chain + 1] = cursor
        cursor = cursor.parent
    end
    if #chain == 0 then return false, "no_route", 0 end
    local checked = 0
    for index = #chain, 1, -1 do
        local step = chain[index]
        local fromSquare = step.fromSquare
            or (step.parent and step.parent.square) or nil
        local edge = classifyEdge(actor, fromSquare, step.square, options)
        checked = checked + 1
        if edge.traversable ~= true then
            return false, edge.reason or "blocked", checked
        end
    end
    return true, "traversable", checked
end

local ladderFacings = {
    { "N", "ladderN", "LADDER_N", 0, -1 },
    { "S", "ladderS", "LADDER_S", 0, 1 },
    { "W", "ladderW", "LADDER_W", -1, 0 },
    { "E", "ladderE", "LADDER_E", 1, 0 },
}

local LADDER_MAX_LEVELS = 32

-- Discovery can reject the overwhelming majority of floor squares before it
-- reads any vertical geometry or asks a companion to validate a stock leg.
function Topology.ladderCandidate(square)
    return square ~= nil and (U().call(square, "getLadder") ~= nil
        or U().call(square, "getLadderUnder") ~= nil)
end

local function ladderFacing(object)
    local properties = U().call(object, "getProperties")
    if not properties then return nil end
    local match
    for _, row in ipairs(ladderFacings) do
        local property = enumValue("IsoPropertyType", row[3])
        if callBoolean(properties, "has", row[2])
            or property and callBoolean(properties, "has", property) then
            if match then return nil end
            match = row
        end
    end
    return match
end

local function ladderFloorUsable(square, actor)
    if not square or not callBoolean(square, "TreatAsSolidFloor") then return false end
    if U().squareStaticBlocker(square) or occupyingFurniture(square)
        or U().safehouseBlocker(square, actor) then return false end
    local hazards = Topology.squareHazards(square)
    return not hazards.fire and not hazards.explosiveTrap and not Topology.squareIsWater(square)
end

local function ladderRung(square, facing)
    if not square or callBoolean(square, "isSolidTrans")
        or callBoolean(square, "isSolid") then return nil end
    local rung = U().call(square, "getLadder")
    return rung and ladderFacing(rung) == facing and rung or nil
end

local function ladderTopEdgeClear(shaft, top, x, y)
    -- The engine may have no square object in loaded open air. Its climb state
    -- creates the air square on entry; planning must never do that itself.
    if not shaft then
        local bridge = rawget(_G, "SCBridge")
        if not bridge or not SC.Call then return false, "ladder_shaft_unavailable" end
        local called, status = SC.Call.static(bridge, "ladderAirExitStatus", top, x, y)
        if not called or status == "unknown" then return false, "ladder_shaft_unavailable" end
        return status == "clear", "ladder_landing_blocked"
    end
    if callBoolean(shaft, "isSolid") or callBoolean(shaft, "isSolidTrans") then
        return false, "ladder_landing_blocked"
    end
    local wall, observed = U().call(shaft, "isWallTo", top)
    if not observed then return false, "ladder_shaft_unavailable" end
    return wall ~= true or callBoolean(shaft, "isHoppableTo", top), "ladder_landing_blocked"
end

local function ladderHasWalkOff(top, actor, x, y, z)
    for _, offset in ipairs(ladderFacings) do
        local square = U().gridSquare(x + offset[4], y + offset[5], z)
        if ladderFloorUsable(square, actor) then
            local edge = Topology.classifyEdge(actor, top, square, { mode = "walk" })
            if edge.traversable == true then return true end
        end
    end
    return false
end

local function readLadderLink(square, actor)
    if not square or not actor then return nil, "ladder_endpoint_unavailable" end
    local sx, sy, sz = floorPosition(square)
    if sx == nil or U().gridSquare(sx, sy, sz) ~= square then
        return nil, "ladder_endpoint_unavailable"
    end
    local here = U().call(square, "getLadder")
    local fromTop = here == nil
    local rung = here or U().call(square, "getLadderUnder")
    if not rung then return nil, "ladder_not_found" end
    local facing = ladderFacing(rung)
    local rungSquare = U().call(rung, "getSquare")
    local x, y, z = floorPosition(rungSquare)
    if not facing or x == nil or U().gridSquare(x, y, z) ~= rungSquare then
        return nil, "ladder_shaft_unavailable"
    end
    local dx, dy = facing[4], facing[5]
    if fromTop and (sx ~= x + dx or sy ~= y + dy or sz ~= z + 1) then
        return nil, "ladder_shaft_changed"
    end

    local bottom, upObject, bottomZ
    for level = z, z - LADDER_MAX_LEVELS + 1, -1 do
        local candidate = U().gridSquare(x, y, level)
        local piece = ladderRung(candidate, facing)
        if not piece then return nil, "ladder_shaft_unavailable" end
        if callBoolean(candidate, "TreatAsSolidFloor") then
            bottom, upObject, bottomZ = candidate, piece, level
            break
        end
        if not fromTop then return nil, "ladder_endpoint_unavailable" end
    end
    if not bottom then return nil, "ladder_shaft_unavailable" end
    if not ladderFloorUsable(bottom, actor) then return nil, "ladder_landing_blocked" end
    if U().call(actor, "getClimbLadder", bottom) ~= upObject then
        return nil, "ladder_shaft_changed"
    end

    local top, downObject, topZ
    local previous = upObject
    for level = bottomZ + 1, bottomZ + LADDER_MAX_LEVELS do
        local shaft = U().gridSquare(x, y, level)
        if callBoolean(shaft, "isSolidFloor") or callBoolean(shaft, "TreatAsSolidFloor") then
            return nil, "ladder_ceiling_blocked"
        end
        if U().call(shaft, "getLadder") ~= nil then
            previous = ladderRung(shaft, facing)
            if not previous then return nil, "ladder_shaft_changed" end
        else
            local landing = U().gridSquare(x + dx, y + dy, level)
            if not landing then return nil, "ladder_landing_unavailable" end
            if not ladderFloorUsable(landing, actor) then return nil, "ladder_landing_blocked" end
            if U().call(landing, "getLadder") ~= nil
                or U().call(actor, "getClimbLadderDown", landing) ~= previous then
                return nil, "ladder_shaft_changed"
            end
            local clear, why = ladderTopEdgeClear(shaft, landing, x, y)
            if not clear then return nil, why end
            if not ladderHasWalkOff(landing, actor, x + dx, y + dy, level) then
                return nil, "ladder_landing_blocked"
            end
            top, downObject, topZ = landing, previous, level
            break
        end
    end
    if not top or (fromTop and top ~= square) or (not fromTop and bottom ~= square) then
        return nil, "ladder_shaft_changed"
    end
    return {
        key = table.concat({ "ladder", x, y, bottomZ, topZ, facing[1] }, ":"),
        bottom = bottom, top = top, x = x, y = y, dx = dx, dy = dy,
        bottomZ = bottomZ, topZ = topZ, facing = facing[1],
        upObject = upObject, downObject = downObject,
    }
end

function Topology.ladderLink(square, actor)
    return Topology.withReadBatch(readLadderLink, square, actor)
end

local function ladderReturnClear(link, actor)
    local x, y, z = floorPosition(actor)
    if x ~= link.x or y ~= link.y or z < link.bottomZ or z >= link.topZ then return false end
    if U().gridSquare(x, y, link.bottomZ) ~= link.bottom
        or not ladderFloorUsable(link.bottom, actor) then return false end
    for level = z, link.bottomZ, -1 do
        local square = U().gridSquare(x, y, level)
        local rung = U().call(square, "getLadder")
        local facing = ladderFacing(rung)
        if not facing or facing[1] ~= link.facing or not ladderRung(square, facing)
            or (level > link.bottomZ and callBoolean(square, "TreatAsSolidFloor"))
            or (level == link.bottomZ and rung ~= link.upObject) then
            return false
        end
    end
    return true
end

-- Return only along the unchanged shaft beneath an active ascent. A failed
-- top check does not by itself prove the original departure is still safe.
function Topology.ladderRetreatClear(link, actor)
    return type(link) == "table" and Topology.withReadBatch(ladderReturnClear, link, actor)
end


return Topology
